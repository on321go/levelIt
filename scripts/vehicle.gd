class_name Vehicle
extends Node3D
## Troop truck. Frozen-kinematic Chunks (chassis, cab, canopy) on a Node3D that
## patrols from its base's motor pool along its *home road only*: drives to a
## nearby point on that road, unloads its squad for a while, drives home,
## unloads again. WorldGen gives trucks sharing a road opposite directions so
## they never meet. A blast near a moving truck makes it stop and unload. It
## stays on the map until destroyed. Moved in _physics_process: a kinematic
## body moved from _process flickers between the node's and Jolt's transforms. Killing the chassis ejects the squad and blows the fuel tank
## (emits `detonated` like a barrel → Main.explode, +1 token).

signal detonated(pos: Vector3, radius: float, power: float)

enum State { PARKED, BOARDING, DRIVE }

# --- tuning knobs -----------------------------------------------------------
const SPEED := 6.5
const BOARD_TIMEOUT := 12.0
const FIRST_DWELL := Vector2(8.0, 20.0)     # parked at spawn before the first run
const STOP_DWELL := Vector2(20.0, 40.0)     # parked at a destination
const BLAST_DWELL := Vector2(15.0, 25.0)    # parked after a blast forced a stop
const BLAST_STOP_R := 12.0                  # a blast this close stops a moving truck
const PATROL_RANGE := Vector2(14.0, 22.0)   # how far from home a patrol point may be
const WAYPOINT_R := 0.3
# ---------------------------------------------------------------------------

var state: State = State.PARKED
var squad: Squad = null
var park_pos := Vector3.ZERO
var roads: RoadNet = null
var patrol_dir := 0              # -1 / +1 along the home road; 0 = either way (set by WorldGen)
var _route: Array[Vector3] = []
var _target := Vector3.ZERO
var _heading := Vector3(0, 0, 1)
var _t := 0.0
var _dead := false
var _chassis: Chunk = null
var _parts: Array[Chunk] = []
var _flank_cover: Array[CoverRegistry.CoverPoint] = []
var _cover: CoverRegistry = null
var _fire_grid: FireGrid = null


static func create(world: Node3D, cover: CoverRegistry, park: Vector3, net: RoadNet, sq: Squad) -> Vehicle:
	var v := Vehicle.new()
	v._cover = cover
	v.park_pos = park
	v.roads = net
	v.squad = sq
	v.position = park
	v.add_to_group("barrels")   # Main connects `detonated` for everything in this group
	v.add_to_group("vehicles")
	world.add_child(v)
	v._build()
	v._face(v._patrol_point() - park)
	v.state = State.PARKED
	v._t = randf_range(FIRST_DWELL.x, FIRST_DWELL.y)
	sq.vehicle = v
	sq.deploy_at(v.global_position, v._heading)
	v._add_flank_cover()
	return v


func _part(size: Vector3, pos: Vector3, color: Color, mass: float, hp: float) -> Chunk:
	var c := Chunk.new()
	c.kind = Chunk.Kind.DECOR
	c.mass = mass
	c.hp = hp
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = Palette.mat(color)
	c.add_child(mi)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	c.add_child(cs)
	c.position = pos
	add_child(c)
	c.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC   # it moves with us
	_parts.append(c)
	return c


func _build() -> void:
	# Forward is -Z (Godot convention), matching _face().
	_chassis = _part(Vector3(1.7, 0.45, 3.8), Vector3(0, 0.6, 0), Palette.ARMY_PANTS, 6.0, 1.3)
	_chassis.lost.connect(_on_chassis_lost)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.25, 1.25]:
			var w := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.38
			cm.bottom_radius = 0.38
			cm.height = 0.3
			cm.radial_segments = 10
			w.mesh = cm
			w.rotation_degrees = Vector3(0, 0, 90)
			w.position = Vector3(sx * 0.85, -0.22, sz)
			w.material_override = Palette.mat(Palette.GLASS)
			_chassis.add_child(w)
	var cab := _part(Vector3(1.6, 0.95, 1.3), Vector3(0, 1.3, -1.15), Palette.ARMY, 3.0, 0.8)
	var glass := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(1.3, 0.4, 0.06)
	glass.mesh = gb
	glass.position = Vector3(0, 0.15, -0.68)
	glass.material_override = Palette.mat(Palette.GLASS)
	cab.add_child(glass)
	_part(Vector3(1.6, 1.0, 2.2), Vector3(0, 1.33, 0.7), Palette.HELMET, 2.5, 0.6)


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func _face(dir: Vector3) -> void:
	dir.y = 0.0
	if dir.length() < 0.01:
		return
	_heading = dir.normalized()
	rotation.y = atan2(-_heading.x, -_heading.z)


func _add_flank_cover() -> void:
	_remove_flank_cover()
	if _cover == null or _chassis == null:
		return
	var right := Vector3(-_heading.z, 0, _heading.x)
	for s: float in [-1.0, 1.0]:
		for f: float in [-1.0, 1.0]:
			var p := global_position + right * (s * 1.6) + _heading * (f * 1.0)
			_flank_cover.append(_cover.add(p, _chassis))


func _remove_flank_cover() -> void:
	if _cover:
		for p in _flank_cover:
			_cover.remove(p)
	_flank_cover.clear()


## A blast near a moving truck: stop and unload.
func on_blast(pos: Vector3) -> void:
	if _dead or state != State.DRIVE:
		return
	if pos.distance_to(global_position) < BLAST_STOP_R:
		_unload(randf_range(BLAST_DWELL.x, BLAST_DWELL.y))


func _unload(hold: float) -> void:
	state = State.PARKED
	_t = hold
	if squad and is_instance_valid(squad):
		squad.deploy_at(global_position, _heading)
	_add_flank_cover()


func _board() -> void:
	state = State.BOARDING
	_t = BOARD_TIMEOUT
	_remove_flank_cover()
	if squad and is_instance_valid(squad):
		squad.board(self)


## A point PATROL_RANGE along the home road, in patrol_dir (or whichever way has room).
func _patrol_point() -> Vector3:
	if roads == null:
		return park_pos + Vector3(0, 0, PATROL_RANGE.y)
	var sn := roads.snap(park_pos)
	var x_road: bool = sn["x_road"]
	var along := park_pos.z if x_road else park_pos.x
	var dir := float(patrol_dir)
	if patrol_dir == 0:
		dir = 1.0 if randf() < 0.5 else -1.0
		if absf(along + dir * PATROL_RANGE.x) > roads.reach:
			dir = -dir
	var dist := randf_range(PATROL_RANGE.x, PATROL_RANGE.y)
	var to := clampf(along + dir * dist, -roads.reach, roads.reach)
	return Vector3(park_pos.x, 0, to) if x_road else Vector3(to, 0, park_pos.z)


## Out on patrol → home; at home → a new patrol point.
func _pick_destination() -> Vector3:
	if global_position.distance_to(park_pos) > 3.0:
		return park_pos
	return _patrol_point()


func _depart() -> void:
	if squad and is_instance_valid(squad):
		squad.mount_into(self)
	state = State.DRIVE
	var dest := _pick_destination()
	_route = roads.route(global_position, dest) if roads else [dest] as Array[Vector3]
	if _route.is_empty():
		_route.append(dest)
	_next_leg()


func _next_leg() -> void:
	_target = _route.pop_front()
	_face(_target - global_position)


func _physics_process(dt: float) -> void:
	if _dead:
		return
	var squad_ok := squad != null and is_instance_valid(squad)
	match state:
		State.PARKED:
			_t -= dt
			if _t <= 0.0:
				if squad_ok:
					_board()
				else:
					_depart()
		State.BOARDING:
			_t -= dt
			if not squad_ok or squad.all_within(global_position, 1.8) or _t <= 0.0:
				_depart()
		State.DRIVE:
			var d := _target - global_position
			d.y = 0.0
			var dist := d.length()
			if dist < WAYPOINT_R:
				if _route.is_empty():
					_unload(randf_range(STOP_DWELL.x, STOP_DWELL.y))
				else:
					_next_leg()
				return
			global_position += d / dist * minf(SPEED * dt, dist)
			var g := _grid()
			if g:
				global_position.y = g.height_at(global_position)


func _on_chassis_lost(_c: Chunk) -> void:
	if _dead:
		return
	_dead = true
	_remove_flank_cover()
	if squad and is_instance_valid(squad):
		squad.eject(global_position)
	for c in _parts:
		if is_instance_valid(c) and not c.released:
			c.shatter(global_position + Vector3(0, -0.5, 0), 1.2)
	Game.add(400, true, global_position + Vector3(0, 1.5, 0))
	# Fuel tank: a beat later, so the chassis is already flying.
	get_tree().create_timer(0.3, true, false, true).timeout.connect(func() -> void:
		if is_inside_tree():
			detonated.emit(global_position + Vector3(0, 0.4, 0), 4.0, 1.2))
	get_tree().create_timer(16.0).timeout.connect(queue_free)
