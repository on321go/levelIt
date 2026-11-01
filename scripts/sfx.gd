extends Node
## Autoload "Sfx". Every sound is synthesised at startup into an
## AudioStreamWAV, so there are no assets to source and the whole kit is a
## few hundred lines. Non-positional: the camera is 120 m away, so 3D
## attenuation would just make everything quiet.

const RATE := 22050
const VOICES := 14

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _rng := RandomNumberGenerator.new()
var _music: AudioStreamPlayer = null
var _ducked := false
const MUSIC_DB := -14.0
const MUSIC_DUCK_DB := -26.0


func _ready() -> void:
	_streams["boom"] = _make(_boom(1.1, 0.35))
	_streams["boom_big"] = _make(_boom(2.2, 0.9))
	_streams["pop"] = _make(_boom(0.35, 0.08))
	_streams["crack"] = _make(_crack())
	_streams["thud"] = _make(_thud())
	_streams["fuse"] = _make(_fuse())
	_streams["zap"] = _make(_zap())
	_streams["ding"] = _make(_chirp(880.0, 1320.0, 0.18))
	_streams["lock"] = _make(_chirp(420.0, 640.0, 0.35))
	_streams["sting"] = _make(_sting())
	_streams["rumble"] = _make(_rumble())
	_streams["whoosh"] = _make(_whoosh())
	_streams["buzz"] = _make(_buzz(), true)
	_streams["rotor"] = _make(_rotor(), true)
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_players.append(p)
	# Music: an 8 s procedural bed (pad + pulse + sparse arpeggio) looped;
	# keeps playing through pause, ducks under the scope. Toggled by Settings.
	_music = AudioStreamPlayer.new()
	_music.bus = "Master"
	var t0 := Time.get_ticks_msec()
	_music.stream = _make(_music_loop(), true)
	if OS.has_environment("BIU_SMOKE"):
		print("[smoke] music synth ms: ", Time.get_ticks_msec() - t0)
	_music.volume_db = MUSIC_DB
	_music.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_music)
	call_deferred("_music_apply")


## Fire-and-forget. pitch_jitter randomises playback speed a little so
## repeated hits don't sound like a sample.
func play(name: String, volume_db := 0.0, pitch_jitter := 0.08) -> void:
	if not _streams.has(name) or not Game.setting("sound"):
		return
	var p := _players[_next]
	_next = (_next + 1) % VOICES
	p.stream = _streams[name]
	p.volume_db = volume_db
	p.pitch_scale = 1.0 + _rng.randf_range(-pitch_jitter, pitch_jitter)
	p.play()


## Looping sound owned by a node (drone buzz, heli rotor). Freed with it.
func attach_loop(owner: Node, name: String, volume_db := -8.0, pitch := 1.0) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.stream = _streams.get(name)
	p.volume_db = volume_db if Game.setting("sound") else -80.0
	p.pitch_scale = pitch
	owner.add_child(p)
	p.play()
	return p


## Re-read the music setting (Settings panel calls this via Game.settings_changed).
func _music_apply() -> void:
	if _music == null:
		return
	if Game.setting("music"):
		if not _music.playing:
			_music.play()
	else:
		_music.stop()
	if not Game.settings_changed.is_connected(_music_apply):
		Game.settings_changed.connect(_music_apply)


## Scope / bullet-time: pull the bed back so the sting and crack carry.
func duck(on: bool) -> void:
	if _music == null or on == _ducked:
		return
	_ducked = on
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_property(_music, "volume_db", MUSIC_DUCK_DB if on else MUSIC_DB, 0.4)


# ---------------------------------------------------------------- synthesis

## 8 s at 120 bpm: a two-chord minor pad (Am → Fmaj7 feel), a soft kick on
## the beat, a filtered tick off it, and a sparse pentatonic arpeggio chosen
## by a fixed seed so the loop is the same every launch.
func _music_loop() -> PackedFloat32Array:
	var dur := 8.0
	var b := _buf(dur)
	var n := b.size()
	var beat := 0.5
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	# Arpeggio events: (time, freq, length)
	var pent: Array[float] = [440.0, 523.25, 587.33, 659.25, 783.99, 880.0]
	var notes: Array[Array] = []
	for k in 32:
		if rng.randf() < 0.42:
			notes.append([k * beat * 0.5, pent[rng.randi_range(0, pent.size() - 1)], 0.35 + rng.randf() * 0.4])
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var bar := int(t / (beat * 4.0))
		var root := 110.0 if bar % 2 == 0 else 87.31
		var third := root * (1.1892 if bar % 2 == 0 else 1.2599)   # minor / major third
		var fifth := root * 1.4983
		var lfo := 0.6 + 0.4 * sin(TAU * 0.11 * t)
		var pad := (sin(TAU * root * t) + 0.7 * sin(TAU * third * t) + 0.6 * sin(TAU * fifth * t) \
				+ 0.5 * sin(TAU * root * 0.5 * t)) * 0.11 * lfo
		# Bar boundaries: short crossfade so the chord change doesn't click.
		var bt := fmod(t, beat * 4.0)
		var xf := minf(bt / 0.03, 1.0) * minf((beat * 4.0 - bt) / 0.03, 1.0)
		pad *= xf
		var tb := fmod(t, beat)
		var kick := sin(TAU * (48.0 + 60.0 * exp(-tb * 30.0)) * tb) * exp(-tb * 9.0) * 0.5
		var off := fmod(t + beat * 0.5, beat)
		lp += (rng.randf_range(-1.0, 1.0) - lp) * 0.35
		var tick := lp * exp(-off * 60.0) * 0.25
		var arp := 0.0
		for nt in notes:
			var st: float = nt[0]
			if t >= st and t < st + float(nt[2]):
				var a := t - st
				arp += sin(TAU * float(nt[1]) * a) * exp(-a * 5.0) * 0.14
		# Loop seam: fade the arpeggio tails out at the end.
		var tail := minf((dur - t) / 0.05, 1.0)
		b[i] = pad + kick + tick + arp * tail
	return b


func _make(samples: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var s := AudioStreamWAV.new()
	s.format = AudioStreamWAV.FORMAT_16_BITS
	s.mix_rate = RATE
	s.stereo = false
	var data := PackedByteArray()
	data.resize(samples.size() * 2)
	for i in samples.size():
		var v := int(clampf(samples[i], -1.0, 1.0) * 32767.0)
		data.encode_s16(i * 2, v)
	s.data = data
	if loop:
		s.loop_mode = AudioStreamWAV.LOOP_FORWARD
		s.loop_begin = 0
		s.loop_end = samples.size()
	return s


func _buf(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(seconds * RATE))
	return b


## Low-passed noise with an exponential tail and a sub thump underneath.
func _boom(seconds: float, sub_weight: float) -> PackedFloat32Array:
	var b := _buf(seconds)
	var n := b.size()
	var lp := 0.0
	var alpha := 0.08
	for i in n:
		var t := float(i) / RATE
		var env := exp(-t * (4.5 / seconds))
		var noise := _rng.randf_range(-1.0, 1.0)
		lp += (noise - lp) * alpha
		alpha = maxf(0.02, alpha * 0.9997)
		var sub := sin(TAU * (55.0 - 25.0 * t) * t) * exp(-t * 6.0) * sub_weight
		b[i] = (lp * 1.6 + sub) * env
	# fast attack click
	for i in mini(40, n):
		b[i] += (1.0 - float(i) / 40.0) * 0.6
	return b


func _crack() -> PackedFloat32Array:
	var b := _buf(0.5)
	for i in b.size():
		var t := float(i) / RATE
		var env := exp(-t * 28.0) + 0.25 * exp(-t * 6.0)
		b[i] = _rng.randf_range(-1.0, 1.0) * env * 0.9
	return b


func _thud() -> PackedFloat32Array:
	var b := _buf(0.3)
	for i in b.size():
		var t := float(i) / RATE
		b[i] = sin(TAU * (90.0 - 60.0 * t) * t) * exp(-t * 14.0) * 0.9
	return b


func _fuse() -> PackedFloat32Array:
	var b := _buf(1.5)
	var hp := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var noise := _rng.randf_range(-1.0, 1.0)
		hp += (noise - hp) * 0.6
		var sizzle := (noise - hp) * (0.6 + 0.4 * sin(TAU * 11.0 * t))
		b[i] = sizzle * 0.5 * (0.6 + 0.4 * minf(t * 3.0, 1.0))
	return b


func _zap() -> PackedFloat32Array:
	var b := _buf(0.25)
	for i in b.size():
		var t := float(i) / RATE
		var f := 1800.0 * exp(-t * 9.0) + 120.0
		var sq := 1.0 if fmod(f * t, 1.0) < 0.5 else -1.0
		b[i] = sq * exp(-t * 12.0) * 0.5
	return b


func _chirp(f0: float, f1: float, seconds: float) -> PackedFloat32Array:
	var b := _buf(seconds)
	var phase := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var k := t / seconds
		var f := lerpf(f0, f1, k)
		phase += TAU * f / RATE
		var env := sin(PI * k)
		b[i] = (sin(phase) + 0.3 * sin(phase * 2.0)) * env * 0.5
	return b


func _sting() -> PackedFloat32Array:
	var b := _buf(0.9)
	var notes := [220.0, 277.0, 330.0, 440.0]
	for i in b.size():
		var t := float(i) / RATE
		var idx := mini(int(t / 0.12), notes.size() - 1)
		var f: float = notes[idx]
		var env := exp(-(t - idx * 0.12) * 9.0)
		b[i] = (sin(TAU * f * t) + 0.4 * sin(TAU * f * 2.0 * t)) * env * 0.45
	return b


func _rumble() -> PackedFloat32Array:
	var b := _buf(2.0)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var env := minf(t * 6.0, 1.0) * exp(-t * 2.2)
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.03
		b[i] = (lp * 3.0 + 0.3 * sin(TAU * 38.0 * t)) * env
	return b


func _whoosh() -> PackedFloat32Array:
	var b := _buf(0.6)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var k := t / 0.6
		var env := sin(PI * k)
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * (0.05 + 0.5 * k)
		b[i] = lp * env * 0.8
	return b


func _buzz() -> PackedFloat32Array:
	var b := _buf(0.5)
	var n := b.size()
	for i in n:
		var t := float(i) / RATE
		var saw := fmod(t * 170.0, 1.0) * 2.0 - 1.0
		var saw2 := fmod(t * 172.0, 1.0) * 2.0 - 1.0
		b[i] = (saw + saw2) * 0.18 + _rng.randf_range(-0.05, 0.05)
	return b


func _rotor() -> PackedFloat32Array:
	var b := _buf(0.5)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / RATE
		var chop := pow(0.5 + 0.5 * sin(TAU * 12.0 * t), 3.0)
		lp += (_rng.randf_range(-1.0, 1.0) - lp) * 0.08
		b[i] = lp * chop * 1.2 + 0.1 * sin(TAU * 52.0 * t)
	return b
