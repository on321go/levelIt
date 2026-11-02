class_name Hvt
extends RigidBody3D
## High-value target. Paces inside the compound until it takes damage or
## catches fire, then sprints for the helipad. Stepping outside the building's
## footprint fires `exposed`, which opens the sniper window.

signal exposed(hvt: Hvt)
signal escaped(hvt: Hvt)
signal killed(hvt: Hvt)

enum State { HUNKER, EVACUATE, WAITING, STRANDED, DONE }

const WALK := 1.2
const RUN := 5.2

var state: State = State.HUNKER
var compound: Building = null
var extraction: Vector3 = Vector3.ZERO
var helipad: Helipad = null
var down := false
var riding: Node3D = null        # aboard the tank or a jet: hidden, armoured, position driven by it
var is_exposed := false

var _target := Vector3.ZERO
var _t := 0.0
var _visual: Node3D = null
var _fire_grid: FireGrid = null


static func create(pos: Vector3, b: Building, pad: Helipad) -> Hvt:
	var h := Hvt.new()
	h.compound = b
	h.helipad = pad
	h.extraction = pad.global_position
	h.mass = 0.5
	h.linear_damp = 0.0
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.14
	cap.height = 0.9
	col.shape = cap
	h.add_child(col)

	var vis := Node3D.new()
	vis.name = "Visual"
	h.add_child(vis)
	var body := MeshInstance3D.new()
	var bm := CapsuleMesh.new()
	bm.radius = 0.13
	bm.height = 0.72
	body.mesh = bm
	body.position.y = -0.08
	body.material_override = Palette.mat(Color("F6F3EC"))
	vis.add_child(body)
	var legs := MeshInstance3D.new()
	var lm := CapsuleMesh.new()
	lm.radius = 0.12
	lm.height = 0.4
	legs.mesh = lm
	legs.position.y = -0.3
	legs.material_override = Palette.mat(Color("F6F3EC"))
	vis.add_child(legs)
	var head := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.14
	hm.height = 0.28
	head.mesh = hm
	head.position.y = 0.4
	head.material_override = Palette.mat(Palette.SKIN)
	vis.add_child(head)
	var beret := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.15
	cm.bottom_radius = 0.12
	cm.height = 0.08
	beret.mesh = cm
	beret.position = Vector3(0.03, 0.52, 0)
	beret.rotation.z = deg_to_rad(-12.0)
	beret.material_override = Palette.mat(Palette.EMBER)
	vis.add_child(beret)
	h.position = pos + Vector3(0, 0.46, 0)
	return h


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	add_to_group("hvt")
	_visual = get_node("Visual")
	_pick_pace()
	if compound:
		compound.damaged.connect(evacuate)


func _pick_pace() -> void:
	var he := compound.half_extents * 0.55 if compound else Vector2(1.5, 1.5)
	var c := compound.global_position if compound else global_position
	_target = Vector3(c.x + randf_range(-he.x, he.x), global_position.y, c.z + randf_range(-he.y, he.y))
	_t = randf_range(1.5, 3.5)


func evacuate() -> void:
	if state != State.HUNKER or down:
		return
	state = State.EVACUATE
	_target = Vector3(extraction.x, global_position.y, extraction.z)
	if helipad:
		helipad.call_in()
		helipad.heli_landed.connect(_on_heli_landed)
		helipad.heli_destroyed.connect(_on_heli_destroyed)


func is_sheltered() -> bool:
	return state == State.HUNKER and compound != null and not compound.is_collapsed


func _on_heli_landed() -> void:
	if state == State.WAITING:
		_board()


func _on_heli_destroyed() -> void:
	if state in [State.EVACUATE, State.WAITING]:
		state = State.STRANDED
		_t = 0.0


func _board() -> void:
	state = State.DONE
	visible = false
	collision_layer = 0
	if helipad and helipad.has_method("board_plane"):
		# Airport: he's aboard a jet that still has to taxi, roll and climb —
		# escaped only once it's away (Airliner → ride_escaped / ride_killed).
		var plane: Airliner = helipad.call("board_plane", self)
		if plane:
			riding = plane
			collision_mask = 0
			return
	if helipad:
		helipad.lift_off()
	escaped.emit(self)


## Taken aboard an armoured vehicle (Tank rescue). Still "exposed" for the
## scope, but rounds hit armour; ordnance has to kill the vehicle.
func ride_in(v: Node3D) -> void:
	riding = v
	_visual.visible = false
	collision_layer = 0
	collision_mask = 0


## The vehicle made it off the map with him.
func ride_escaped() -> void:
	if down:
		return
	state = State.DONE
	escaped.emit(self)


## The vehicle died with him aboard.
func ride_killed(at: Vector3) -> void:
	riding = null
	visible = true
	_visual.visible = true
	collision_layer = 1
	collision_mask = 1
	global_position = at
	var a := randf() * TAU
	kill(Vector3(cos(a), 0, sin(a)) * 8.0 + Vector3.UP * 10.0)
	Game.add(1000, true, at)


func kill(impulse: Vector3) -> void:
	if down:
		return
	down = true
	state = State.DONE
	freeze = false
	sleeping = false
	gravity_scale = 0.5
	linear_velocity = impulse
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 14.0
	Game.register_debris(self)
	killed.emit(self)
	get_tree().create_timer(14.0).timeout.connect(_fade_out)


func _physics_process(dt: float) -> void:
	if down or state == State.DONE or riding != null:
		return
	match state:
		State.HUNKER:
			_t -= dt
			_step(dt, WALK)
			if _t <= 0.0 or _flat_dist(_target) < 0.2:
				_pick_pace()
		State.EVACUATE:
			_step(dt, RUN)
			if not is_exposed and compound and _outside_compound():
				is_exposed = true
				exposed.emit(self)
			if _flat_dist(_target) < 1.2:
				if helipad and helipad.heli_ready():
					_board()
				elif helipad and helipad.heli_alive():
					state = State.WAITING
					_t = 0.0
				else:
					state = State.STRANDED
					_t = 0.0
		State.WAITING, State.STRANDED:
			# Cower on the pad: short nervous shuffles, still exposed.
			_t -= dt
			if _t <= 0.0:
				var c := Vector3(extraction.x, global_position.y, extraction.z)
				_target = c + Vector3(randf_range(-1.5, 1.5), 0, randf_range(-1.5, 1.5))
				_t = randf_range(0.6, 1.4)
			_step(dt, RUN * 0.6)
			if state == State.WAITING and helipad and helipad.heli_ready():
				_board()


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func _outside_compound() -> bool:
	var d := global_position - compound.global_position
	var he := compound.half_extents + Vector2(0.6, 0.6)
	return absf(d.x) > he.x or absf(d.z) > he.y


func _flat_dist(p: Vector3) -> float:
	var d := p - global_position
	d.y = 0.0
	return d.length()


func _step(dt: float, speed: float) -> void:
	var d := _target - global_position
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
