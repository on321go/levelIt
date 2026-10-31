class_name Heli
extends RigidBody3D
## Extraction helicopter. Flies in when called, sits on the pad, lifts off once
## the HVT boards. A frozen rigid body while intact, so ordnance can knock it
## out of the sky (or off the pad), stranding the HVT.

signal landed
signal destroyed

var hp := 2.0
var kill_score := 800
var ready_to_board := false
var is_destroyed := false

var _rotor: MeshInstance3D
var _tail_rotor: MeshInstance3D
var _hull: Array[MeshInstance3D] = []   # body + tail, for recolouring subclasses
var _spin := 40.0
var _tw: Tween
var _loop: AudioStreamPlayer = null


static func create() -> Heli:
	var h := Heli.new()
	h.mass = 6.0
	h._build()
	return h


func _build() -> void:
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(1.8, 1.8, 6.0)
	col.shape = bs
	col.position = Vector3(0, 1.0, 1.0)
	add_child(col)

	var body := MeshInstance3D.new()
	var bb := BoxMesh.new()
	bb.size = Vector3(1.6, 1.3, 3.2)
	body.mesh = bb
	body.position.y = 0.9
	body.material_override = Palette.mat(Palette.CHAR)
	add_child(body)
	_hull.append(body)
	var glass := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(1.4, 0.7, 0.6)
	glass.mesh = gb
	glass.position = Vector3(0, 1.1, -1.5)
	glass.material_override = Palette.mat(Palette.WATER)
	add_child(glass)
	var tail := MeshInstance3D.new()
	var tb := BoxMesh.new()
	tb.size = Vector3(0.35, 0.4, 3.0)
	tail.mesh = tb
	tail.position = Vector3(0, 1.1, 3.0)
	tail.material_override = Palette.mat(Palette.CHAR)
	add_child(tail)
	_hull.append(tail)
	for sx: float in [-1.0, 1.0]:
		var skid := MeshInstance3D.new()
		var sb := BoxMesh.new()
		sb.size = Vector3(0.1, 0.1, 3.0)
		skid.mesh = sb
		skid.position = Vector3(sx * 0.7, 0.05, 0)
		skid.material_override = Palette.mat(Palette.SCORCH)
		add_child(skid)
	_rotor = MeshInstance3D.new()
	var rm := BoxMesh.new()
	rm.size = Vector3(0.25, 0.05, 7.0)
	_rotor.mesh = rm
	_rotor.position.y = 1.75
	_rotor.material_override = Palette.mat(Palette.SCORCH)
	add_child(_rotor)
	_tail_rotor = MeshInstance3D.new()
	var trm := BoxMesh.new()
	trm.size = Vector3(0.04, 1.2, 0.15)
	_tail_rotor.mesh = trm
	_tail_rotor.position = Vector3(0.25, 1.3, 4.4)
	_tail_rotor.material_override = Palette.mat(Palette.SCORCH)
	add_child(_tail_rotor)


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	add_to_group("heli")


func _process(dt: float) -> void:
	if is_destroyed:
		return
	_rotor.rotation.y += dt * _spin
	_tail_rotor.rotation.x += dt * _spin * 2.0


func fly_in(from: Vector3, pad: Vector3) -> void:
	_loop = Sfx.attach_loop(self, "rotor", -10.0)
	global_position = from
	look_at(Vector3(pad.x, from.y, pad.z), Vector3.UP)
	rotation.x = deg_to_rad(-10.0)
	_tw = create_tween()
	var hover := pad + Vector3(0, 7.0, 0)
	_tw.tween_property(self, "global_position", hover, 3.2).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	_tw.parallel().tween_property(self, "rotation:x", 0.0, 3.2)
	_tw.tween_property(self, "global_position", pad, 1.6).set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_SINE)
	_tw.tween_callback(_on_landed)


func _on_landed() -> void:
	if is_destroyed:
		return
	_spin = 8.0
	ready_to_board = true
	landed.emit()


func lift_off() -> void:
	if is_destroyed:
		return
	ready_to_board = false
	_spin = 40.0
	_tw = create_tween()
	_tw.tween_property(self, "position:y", position.y + 6.0, 2.0).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	_tw.parallel().tween_property(self, "rotation:x", deg_to_rad(-12.0), 2.0)
	_tw.tween_property(self, "global_position", global_position + Vector3(-70, 35, -70), 4.5).set_ease(Tween.EASE_IN)
	_tw.tween_callback(queue_free)


func damage(amount: float, from: Vector3, power: float) -> void:
	if is_destroyed:
		return
	hp -= amount
	if hp <= 0.0:
		destroy(from, power)


func destroy(from: Vector3, power: float) -> void:
	if is_destroyed:
		return
	is_destroyed = true
	ready_to_board = false
	if _tw and _tw.is_valid():
		_tw.kill()
	freeze = false
	sleeping = false
	var dir := global_position - from
	dir.y = absf(dir.y) + 2.0
	linear_velocity = dir.normalized() * power * 6.0
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 5.0
	_rotor.visible = false
	_tail_rotor.visible = false
	var f := FirePool.make_flame(1.6)
	if f:
		add_child(f)
		f.position.y = 1.4
	Game.add(kill_score, true, global_position + Vector3(0, 2, 0))
	Sfx.play("boom_big", -2.0)
	if _loop:
		_loop.queue_free()
		_loop = null
	Game.register_debris(self)
	destroyed.emit()
	get_tree().create_timer(14.0).timeout.connect(_fade_out)


func _fade_out() -> void:
	if not is_inside_tree():
		return
	Game.unregister_debris(self)
	collision_layer = 0
	collision_mask = 0
	var tw := create_tween()
	tw.tween_property(self, "position:y", position.y - 3.0, 1.0)
	tw.tween_callback(queue_free)
