class_name Soldier
extends RigidBody3D
## Low-poly figure with a tiny FSM. Kinematic-frozen while alive (we move it by
## hand), real rigid body once knocked (ragdoll). Engineers chase fires and put
## them out; infantry wander, panic away from blasts, and bail if they stand on
## a burning tile.

enum Role { INFANTRY, ENGINEER }
enum State { IDLE, WANDER, PANIC, WORK, RAGDOLL }

const WALK := 2.0
const RUN := 4.6

var role: Role = Role.INFANTRY
var state: State = State.IDLE
var home := Vector3.ZERO
var target := Vector3.ZERO
var speed := WALK
var down := false

var _t := 0.0
var _fire_check := 0.0
var _fire_grid: FireGrid = null
var _visual: Node3D = null


static func create(r: Role, pos: Vector3) -> Soldier:
	var s := Soldier.new()
	s.role = r
	s.mass = 0.5
	s.linear_damp = 0.0
	s.angular_damp = 0.3
	# Body types: mostly slim, some average, the occasional big guy.
	var roll := randf()
	var girth := 0.11 if roll < 0.55 else (0.15 if roll < 0.85 else 0.22)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = maxf(girth, 0.14)
	cap.height = 0.9
	col.shape = cap
	s.add_child(col)

	var vis := Node3D.new()
	vis.name = "Visual"
	s.add_child(vis)
	var body := MeshInstance3D.new()
	var bm := CapsuleMesh.new()
	bm.radius = girth
	bm.height = 0.72
	body.mesh = bm
	body.position.y = -0.08
	var shirt: Color = Palette.ENGINEER if r == Role.ENGINEER else Palette.SHIRTS[randi() % Palette.SHIRTS.size()]
	body.material_override = Palette.mat(shirt)
	vis.add_child(body)
	var legs := MeshInstance3D.new()
	var lm := CapsuleMesh.new()
	lm.radius = girth * 0.95
	lm.height = 0.4
	legs.mesh = lm
	legs.position.y = -0.3
	legs.material_override = Palette.mat(Palette.PANTS[randi() % Palette.PANTS.size()])
	vis.add_child(legs)
	var head := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.14
	hm.height = 0.28
	head.mesh = hm
	head.position.y = 0.4
	head.material_override = Palette.mat(Palette.SKIN)
	vis.add_child(head)
	if r == Role.ENGINEER:
		var hat := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.1
		cm.bottom_radius = 0.18
		cm.height = 0.1
		hat.mesh = cm
		hat.position.y = 0.52
		hat.material_override = Palette.mat(Palette.ENGINEER)
		vis.add_child(hat)
	s.position = pos + Vector3(0, 0.46, 0)
	return s


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	add_to_group("soldiers")
	home = global_position
	_visual = get_node("Visual")
	_fire_check = randf() * 0.5
	_pick_wander()


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func _pick_wander() -> void:
	target = home + Vector3(randf_range(-3.5, 3.5), 0, randf_range(-3.5, 3.5))
	target.y = global_position.y
	speed = WALK
	state = State.WANDER
	_t = randf_range(2.0, 5.0)


func panic(from: Vector3) -> void:
	if down:
		return
	var d := global_position - from
	d.y = 0.0
	if d.length() < 0.1:
		d = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
	target = global_position + d.normalized() * randf_range(6.0, 9.0)
	state = State.PANIC
	speed = RUN
	_t = randf_range(3.0, 5.0)


func knock(impulse: Vector3) -> void:
	if down:
		return
	down = true
	state = State.RAGDOLL
	freeze = false
	sleeping = false
	gravity_scale = 0.55  # hang time: they should arc, not drop
	# Set velocity directly: an impulse applied the same frame a body unfreezes
	# can get swallowed, which is why people were barely moving.
	linear_velocity = impulse
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 12.0
	Game.add(100, true, global_position)
	Sfx.play("thud", -6.0, 0.25)
	Game.register_debris(self)
	get_tree().create_timer(10.0 + randf() * 3.0).timeout.connect(_fade_out)


func _physics_process(dt: float) -> void:
	if down:
		return
	_t -= dt
	_fire_check -= dt
	if _fire_check <= 0.0:
		_fire_check = 0.5
		var g := _grid()
		if g and role == Role.INFANTRY and g.is_burning_at(global_position):
			knock(Vector3(randf_range(-3, 3), 9.0, randf_range(-3, 3)))
			return
	match state:
		State.IDLE:
			if _t <= 0.0:
				_pick_wander()
			_look_for_work()
		State.WANDER:
			_step(dt)
			if _t <= 0.0 or _flat_dist(target) < 0.3:
				state = State.IDLE
				_t = randf_range(1.0, 3.0)
			_look_for_work()
		State.PANIC:
			_step(dt)
			if _t <= 0.0 or _flat_dist(target) < 0.3:
				_pick_wander()
		State.WORK:
			var g := _grid()
			if g == null:
				_pick_wander()
				return
			if _flat_dist(target) > 1.6:
				_step(dt)
			else:
				g.extinguish(target, 2.2, dt)
				if not g.is_burning_near(target, 1.2):
					_t = 0.0
			if _t <= 0.0:
				var f := g.nearest_fire(global_position, 18.0)
				if f == Vector3.INF:
					_pick_wander()
				else:
					target = f
					_t = 2.0


func _look_for_work() -> void:
	if role != Role.ENGINEER:
		return
	var g := _grid()
	if g == null:
		return
	var f := g.nearest_fire(global_position, 18.0)
	if f != Vector3.INF:
		target = f
		state = State.WORK
		speed = RUN
		_t = 2.0


func _flat_dist(p: Vector3) -> float:
	var d := p - global_position
	d.y = 0.0
	return d.length()


func _step(dt: float) -> void:
	var d := target - global_position
	d.y = 0.0
	var dist := d.length()
	if dist < 0.02:
		return
	global_position += d / dist * minf(speed * dt, dist)
	var g := _grid()
	if g:
		global_position.y = g.height_at(global_position) + 0.46  # origin sits at the hips
	_visual.rotation.y = atan2(-d.x, -d.z)
	_visual.position.y = absf(sin(Time.get_ticks_msec() * 0.012 * (speed / WALK))) * 0.06


func _fade_out() -> void:
	if not is_inside_tree():
		return
	Game.unregister_debris(self)
	collision_layer = 0
	collision_mask = 0
	var tw := create_tween()
	tw.tween_property(_visual, "scale", Vector3.ONE * 0.01, 0.5)
	tw.tween_callback(queue_free)
