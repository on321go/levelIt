class_name AaTurret
extends RigidBody3D
## Anti-air team. Projects a no-fly dome: a drone inside it is locked for a
## moment, then shot down. Only ordnance can kill the turret, which forces the
## Heavy -> Drone ordering the design calls for.

const RANGE := 14.0
const LOCK_TIME := 0.6

var hp := 1.2
var is_dead := false

var _dish: Node3D
var _dome: MeshInstance3D
var _lock_target: Drone = null
var _lock_t := 0.0
var _dome_mat: StandardMaterial3D
var _pulse := 0.0


static func create(pos: Vector3) -> AaTurret:
	var t := AaTurret.new()
	t.mass = 3.0
	t._build()
	t.position = pos
	return t


func _build() -> void:
	var col := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = 0.8
	cs.height = 1.8
	col.shape = cs
	col.position.y = 0.9
	add_child(col)

	for i in 3:
		var leg := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.12, 1.4, 0.12)
		leg.mesh = lm
		var a := i * TAU / 3.0
		leg.position = Vector3(cos(a) * 0.5, 0.65, sin(a) * 0.5)
		leg.rotation = Vector3(sin(a) * 0.35, 0, -cos(a) * 0.35)
		leg.material_override = Palette.mat(Palette.CHAR)
		add_child(leg)
	var hub := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = 0.35
	hm.bottom_radius = 0.35
	hm.height = 0.3
	hub.mesh = hm
	hub.position.y = 1.35
	hub.material_override = Palette.mat(Palette.SCORCH)
	add_child(hub)

	_dish = Node3D.new()
	_dish.position.y = 1.6
	add_child(_dish)
	var dish := MeshInstance3D.new()
	var dm := CylinderMesh.new()
	dm.top_radius = 0.75
	dm.bottom_radius = 0.3
	dm.height = 0.25
	dm.radial_segments = 12
	dish.mesh = dm
	dish.rotation.x = deg_to_rad(-60.0)
	dish.material_override = Palette.mat(Palette.FENCE)
	_dish.add_child(dish)
	var barrel := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.12, 0.12, 1.3)
	barrel.mesh = bm
	barrel.position = Vector3(0, 0.15, -0.5)
	barrel.material_override = Palette.mat(Palette.EMBER)
	_dish.add_child(barrel)

	_dome = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = RANGE
	sm.height = RANGE * 2.0
	sm.radial_segments = 24
	sm.rings = 12
	_dome.mesh = sm
	_dome_mat = StandardMaterial3D.new()
	_dome_mat.albedo_color = Color(0.9, 0.3, 0.25, 0.07)
	_dome_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dome_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_dome_mat.cull_mode = BaseMaterial3D.CULL_FRONT
	_dome_mat.no_depth_test = false
	_dome.material_override = _dome_mat
	_dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dome.position.y = 0.0
	add_child(_dome)


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	add_to_group("aa")


func _physics_process(dt: float) -> void:
	if is_dead:
		return
	_pulse = maxf(_pulse - dt * 2.0, 0.0)
	_dome_mat.albedo_color.a = 0.07 + _pulse * 0.25
	_dish.rotation.y += dt * 0.8

	if _lock_target and (not is_instance_valid(_lock_target) or _lock_target.global_position.distance_to(global_position) > RANGE):
		_lock_target = null
		_lock_t = 0.0
	if _lock_target == null:
		var best := RANGE
		for n in get_tree().get_nodes_in_group("drones"):
			var d := n as Drone
			if d == null or d.is_dead:
				continue
			var dist := d.global_position.distance_to(global_position)
			if dist < best:
				best = dist
				_lock_target = d
		_lock_t = 0.0
	if _lock_target:
		var to := _lock_target.global_position - _dish.global_position
		if to.length() > 0.1:
			_dish.look_at(_lock_target.global_position, Vector3.UP)
		_lock_t += dt
		if _lock_t >= LOCK_TIME:
			_fire(_lock_target)
			_lock_target = null
			_lock_t = 0.0


func _fire(d: Drone) -> void:
	_pulse = 1.0
	var from := _dish.global_position + Vector3(0, 0.15, 0)
	var to := d.global_position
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
	get_tree().create_timer(0.1).timeout.connect(m.queue_free)
	Sfx.play("zap", -4.0)
	d.shoot_down()


func damage(amount: float, from: Vector3, power: float) -> void:
	if is_dead:
		return
	hp -= amount
	if hp <= 0.0:
		destroy(from, power)


func destroy(from: Vector3, power: float) -> void:
	if is_dead:
		return
	is_dead = true
	_dome.visible = false
	freeze = false
	sleeping = false
	var dir := global_position - from
	dir.y = absf(dir.y) + 1.5
	linear_velocity = dir.normalized() * power * 5.0
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 6.0
	var f := FirePool.make_flame(1.0)
	if f:
		add_child(f)
		f.position.y = 1.2
	Game.add(400, true, global_position + Vector3(0, 1.5, 0))
	Game.register_debris(self)
	get_tree().create_timer(12.0).timeout.connect(_fade_out)


func _fade_out() -> void:
	if not is_inside_tree():
		return
	Game.unregister_debris(self)
	collision_layer = 0
	collision_mask = 0
	var tw := create_tween()
	tw.tween_property(self, "position:y", position.y - 3.0, 1.0)
	tw.tween_callback(queue_free)
