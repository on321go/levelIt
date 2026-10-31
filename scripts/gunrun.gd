class_name GunRun
extends Node3D
## Gun run: the line weapon. A jet comes in low along the strip the player
## dragged, chews a ~3 m wide track with its cannon, and climbs out. It never
## shoots the player (no player health); it *can* be shot down — every AA dome
## it is inside adds to a lock meter, so one dome is a near miss and a grid
## kills it. Main does the per-hit damage (`strafe` signal) and the crash
## (`downed`); this node only flies, fires and counts locks.

signal strafe(pos: Vector3, dir: Vector3)
signal downed(pos: Vector3)

const ENTRY := 48.0        # m before the strip start where the jet appears
const EXIT := 48.0
const ALT_HIGH := 14.0
const ALT_LOW := 6.0
const ALT_OUT := 18.0
const SPEED := 32.0
const HIT_SPACING := 1.2   # m of strip per cannon hit
const LOCK_RATE := 0.45    # lock per second per dome the jet is inside
const FLAK_T := 0.22

var a := Vector3.ZERO      # strip start (ground)
var b := Vector3.ZERO      # strip end (ground)
var is_dead := false

var _dir := Vector3.FORWARD
var _len := 0.0
var _s := 0.0              # signed distance along the line from `a`
var _next_hit := 0.0
var _lock := 0.0
var _flak_t := 0.0
var _loop: AudioStreamPlayer = null
var _done := false


static func launch(parent: Node, from: Vector3, to: Vector3) -> GunRun:
	var g := GunRun.new()
	g.a = Vector3(from.x, 0.0, from.z)
	g.b = Vector3(to.x, 0.0, to.z)
	g._dir = (g.b - g.a).normalized()
	g._len = g.a.distance_to(g.b)
	g._build()
	parent.add_child(g)
	g._s = -ENTRY
	g.global_position = g._pos_at(g._s)
	g.look_at(g.global_position + g._dir, Vector3.UP)
	g._loop = Sfx.attach_loop(g, "buzz", -6.0, 0.45)
	Sfx.play("whoosh", -2.0, 0.1)
	return g


func _build() -> void:
	var grey := Palette.mat(Color("8A9196"))
	var dark := Palette.mat(Palette.CHAR)
	var fus := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(1.1, 1.0, 7.0)
	fus.mesh = fm
	fus.material_override = grey
	add_child(fus)
	var nose := MeshInstance3D.new()
	var nm := BoxMesh.new()
	nm.size = Vector3(0.7, 0.7, 1.4)
	nose.mesh = nm
	nose.position.z = -4.1
	nose.material_override = dark
	add_child(nose)
	var canopy := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(0.7, 0.5, 1.6)
	canopy.mesh = cm
	canopy.position = Vector3(0, 0.7, -2.0)
	canopy.material_override = Palette.mat(Palette.GLASS)
	add_child(canopy)
	for sx: float in [-1.0, 1.0]:
		var wing := MeshInstance3D.new()
		var wm := BoxMesh.new()
		wm.size = Vector3(4.6, 0.14, 1.9)
		wing.mesh = wm
		wing.position = Vector3(sx * 2.7, -0.1, 0.5)
		wing.rotation.y = -sx * deg_to_rad(18.0)   # swept back
		wing.material_override = grey
		add_child(wing)
		var pod := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.7, 0.7, 2.0)
		pod.mesh = pm
		pod.position = Vector3(sx * 1.0, 0.75, 2.2)
		pod.material_override = dark
		add_child(pod)
		var tail := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.12, 1.5, 1.3)
		tail.mesh = tm
		tail.position = Vector3(sx * 1.6, 1.0, 3.1)
		tail.material_override = grey
		add_child(tail)
	var hstab := MeshInstance3D.new()
	var hm := BoxMesh.new()
	hm.size = Vector3(3.4, 0.12, 1.2)
	hstab.mesh = hm
	hstab.position = Vector3(0, 0.4, 3.1)
	hstab.material_override = grey
	add_child(hstab)


## Altitude profile: high on the way in, down to ALT_LOW over the strip,
## climbing out past the end.
func _pos_at(s: float) -> Vector3:
	var y: float
	if s < 0.0:
		y = lerpf(ALT_LOW, ALT_HIGH, clampf(-s / ENTRY, 0.0, 1.0))
	elif s <= _len:
		y = ALT_LOW
	else:
		y = lerpf(ALT_LOW, ALT_OUT, clampf((s - _len) / EXIT, 0.0, 1.0))
	return a + _dir * s + Vector3(0, y, 0)


func _process(dt: float) -> void:
	if _done:
		return
	var prev := global_position
	_s += SPEED * dt
	global_position = _pos_at(_s)
	var vel := global_position - prev
	if vel.length() > 0.001:
		look_at(global_position + vel, Vector3.UP)
	if _s > _len + EXIT:
		_finish()
		return
	# Cannon: one hit per HIT_SPACING metres of strip, under the nose.
	while _s >= _next_hit and _next_hit <= _len:
		var p := a + _dir * _next_hit
		strafe.emit(p, _dir)
		_tracer(p)
		_next_hit += HIT_SPACING
	# AA: every dome the jet is inside adds lock; a grid of them kills it.
	var inside := 0
	var shooters: Array[Node3D] = []
	for n in get_tree().get_nodes_in_group("aa"):
		var r := _dome_range(n)
		if r <= 0.0:
			continue
		var n3 := n as Node3D
		if n3.global_position.distance_to(global_position) < r:
			inside += 1
			shooters.append(n3)
	if inside > 0:
		_lock += LOCK_RATE * inside * dt
		_flak_t -= dt
		if _flak_t <= 0.0:
			_flak_t = FLAK_T
			for sh in shooters:
				_flak(sh.global_position + Vector3(0, 1.0, 0))
		if _lock >= 1.0:
			_shot_down()


func _dome_range(n: Node) -> float:
	if n is AaTurret:
		return 0.0 if (n as AaTurret).is_dead else AaTurret.RANGE
	if n is Gunship:
		return 0.0 if (n as Gunship).is_destroyed else Gunship.RANGE
	if n is Tank:
		return Tank.AA_RANGE
	return 0.0


func _tracer(to: Vector3) -> void:
	var from := global_position + Vector3(0, -0.5, 0) - _dir * 3.5
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.07, 0.07, from.distance_to(to))
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.85, 0.5)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	get_parent().add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.07, true, false, true).timeout.connect(m.queue_free)


func _flak(from: Vector3) -> void:
	var to := global_position + Vector3(randf_range(-1.5, 1.5), randf_range(-1.0, 1.0), randf_range(-1.5, 1.5))
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.06, 0.06, from.distance_to(to))
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.4, 0.3)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	get_parent().add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.08, true, false, true).timeout.connect(m.queue_free)
	Sfx.play("zap", -10.0, 0.15)


func _shot_down() -> void:
	if _done:
		return
	_done = true
	is_dead = true
	if _loop:
		_loop.stop()
	Sfx.play("pop", -2.0)
	ExplosionFX.spawn(get_parent(), global_position, 1.5)
	var crash := global_position + _dir * 14.0 + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3))
	crash.y = 0.0
	var tw := create_tween()
	tw.tween_property(self, "global_position", crash, 0.9).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.parallel().tween_property(self, "rotation", rotation + Vector3(randf_range(-2, 2), randf_range(-1, 1), randf_range(-4, 4)), 0.9)
	tw.tween_callback(func() -> void:
		downed.emit(crash)
		queue_free())


func _finish() -> void:
	_done = true
	if _loop:
		_loop.stop()
	queue_free()
