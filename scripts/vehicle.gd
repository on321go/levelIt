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
## TROOP: canvas-back truck with a 6-man detachment, fuel tank pops (+1 token).
## TANKER: no squad, big fuel burst; runs in a convoy that stops together.
## APC: armoured (Hellfire-gated), 8 men, no fuel burst; its flanks are cover.
enum Kind { TROOP, TANKER, APC, TANK }   # TANK is built by tank.gd (subclass)

# --- tuning knobs -----------------------------------------------------------
const SPEED := 6.5
const BOARD_TIMEOUT := 12.0
const FIRST_DWELL := Vector2(8.0, 20.0)     # parked at spawn before the first run
const STOP_DWELL := Vector2(20.0, 40.0)     # parked at a destination
const BLAST_DWELL := Vector2(15.0, 25.0)    # parked after a blast forced a stop
const BLAST_STOP_R := 12.0                  # a blast this close stops a moving truck
const PATROL_RANGE := Vector2(14.0, 22.0)   # how far from home a patrol point may be
const TANKER_DWELL := 10.0                  # fixed so a convoy stays in step
const WAYPOINT_R := 0.3
# ---------------------------------------------------------------------------

var state: State = State.PARKED
var kind: Kind = Kind.TROOP
var convoy: Array[Vehicle] = []  # tankers: mates that stop when any of us is shot at
var patrol_range := PATROL_RANGE
var squad: Squad = null
var park_pos := Vector3.ZERO
var roads: RoadNet = null
var patrol_dir := 0              # -1 / +1 along the home road; 0 = either way (set by WorldGen)
var deliver := false             # trench mode: carry a squad to drop_pos, let it go, come home, wait for the next
var drop_pos := Vector3.INF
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


static func create(world: Node3D, cover: CoverRegistry, park: Vector3, net: RoadNet, sq: Squad, k: Kind = Kind.TROOP) -> Vehicle:
	var v := Vehicle.new()
	v.kind = k
	v._cover = cover
	v.park_pos = park
	v.roads = net
	v.squad = sq
	v.position = park
	v.add_to_group("barrels")   # Main connects `detonated` for everything in this group
	v.add_to_group("vehicles")
	world.add_child(v)
	match k:
		Kind.TANKER:
			v._build_tanker()
			v._add_headlights(-2.3, 0.75, 0.6)
		Kind.APC:
			v._build_apc()
			v._add_headlights(-2.1, 0.8, 0.7)
		_:
			v._build()
			v._add_headlights(-1.9, 0.75, 0.6)
	v._face(v._patrol_point() - park)
	v.state = State.PARKED
	v._t = randf_range(FIRST_DWELL.x, FIRST_DWELL.y)
	if sq:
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


## Headlights: two lenses on the chassis (fly with it when it's killed) and one
## SpotLight3D on the vehicle, on only while driving after dark. The Mobile
## renderer lights a mesh with at most 8 spots, and the terrain is one mesh,
## so at most MAX_SPOTS vehicles have a live beam at once; the rest just show
## lit lenses.
const MAX_SPOTS := 6
static var _spots_on := 0
var _lamp: SpotLight3D = null
var _lenses: Array[MeshInstance3D] = []
var _beam := false
var _rolling := false   # subclasses moving outside State.DRIVE (tank rescue) set this

func _add_headlights(front_z: float, y: float, half_w: float) -> void:
	for sx: float in [-1.0, 1.0]:
		var lens := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.28, 0.16, 0.06)
		lens.mesh = lm
		lens.position = Vector3(sx * half_w, y - _chassis.position.y, front_z - 0.02)
		lens.material_override = Palette.mat(Palette.GLASS)
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_chassis.add_child(lens)
		_lenses.append(lens)
	_lamp = SpotLight3D.new()
	_lamp.light_color = Color(1.0, 0.94, 0.78)
	_lamp.light_energy = 3.0
	_lamp.spot_range = 15.0
	_lamp.spot_angle = 30.0
	_lamp.spot_attenuation = 0.8
	_lamp.shadow_enabled = false
	_lamp.position = Vector3(0, y + 0.1, front_z)
	_lamp.rotation_degrees = Vector3(-9.0, 0.0, 0.0)   # -Z is forward; tip the beam at the road
	_lamp.visible = false
	add_child(_lamp)


func _exit_tree() -> void:
	if _beam:
		_beam = false
		_spots_on -= 1


func _update_headlights() -> void:
	if _lamp == null:
		return
	var nl := get_tree().get_first_node_in_group("night_lights") as NightLights
	var want := nl != null and nl.night and not _dead and (state == State.DRIVE or _rolling)
	if want == _beam:
		return
	if want and _spots_on >= MAX_SPOTS:
		# No beam budget: lit lenses only.
		for l in _lenses:
			l.material_override = NightLights.lit_mat(true)
		return
	_beam = want
	_spots_on += 1 if want else -1
	_lamp.visible = want
	for l in _lenses:
		l.material_override = NightLights.lit_mat(true) if want else Palette.mat(Palette.GLASS)


func _build() -> void:
	# Forward is -Z (Godot convention), matching _face().
	_chassis = _part(Vector3(1.7, 0.45, 3.8), Vector3(0, 0.6, 0), Palette.ARMY_PANTS, 6.0, 1.3)
	_chassis.lost.connect(_on_chassis_lost)
	_wheels(_chassis, [-1.25, 1.25])
	var cab := _part(Vector3(1.6, 0.95, 1.3), Vector3(0, 1.3, -1.15), Palette.ARMY, 3.0, 0.8)
	var glass := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(1.3, 0.4, 0.06)
	glass.mesh = gb
	glass.position = Vector3(0, 0.15, -0.68)
	glass.material_override = Palette.mat(Palette.GLASS)
	cab.add_child(glass)
	_part(Vector3(1.6, 1.0, 2.2), Vector3(0, 1.33, 0.7), Palette.HELMET, 2.5, 0.6)


func _wheels(parent: Node3D, zs: Array[float], y := -0.22) -> void:
	for sx: float in [-1.0, 1.0]:
		for sz in zs:
			var w := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.38
			cm.bottom_radius = 0.38
			cm.height = 0.3
			cm.radial_segments = 10
			w.mesh = cm
			w.rotation_degrees = Vector3(0, 0, 90)
			w.position = Vector3(sx * 0.85, y, sz)
			w.material_override = Palette.mat(Palette.GLASS)
			parent.add_child(w)


func _build_tanker() -> void:
	_chassis = _part(Vector3(1.7, 0.4, 4.6), Vector3(0, 0.55, 0), Palette.SCORCH, 6.0, 1.0)
	_chassis.lost.connect(_on_chassis_lost)
	_wheels(_chassis, [-1.7, 0.3, 1.5])
	var cab := _part(Vector3(1.6, 0.95, 1.2), Vector3(0, 1.25, -1.7), Palette.BARREL_BAND, 3.0, 0.8)
	var glass := MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(1.3, 0.4, 0.06)
	glass.mesh = gb
	glass.position = Vector3(0, 0.15, -0.63)
	glass.material_override = Palette.mat(Palette.GLASS)
	cab.add_child(glass)
	# The tank itself: a Chunk so it's hittable, dressed as a cylinder.
	var tank := _part(Vector3(1.5, 1.4, 2.9), Vector3(0, 1.45, 0.55), Palette.BARREL, 4.0, 0.7)
	var mi := tank.get_node("Mesh") as MeshInstance3D
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.75
	cyl.bottom_radius = 0.75
	cyl.height = 2.9
	cyl.radial_segments = 14
	mi.mesh = cyl
	mi.rotation_degrees = Vector3(90, 0, 0)
	for z: float in [-0.9, 0.9]:
		var band := MeshInstance3D.new()
		var bm := CylinderMesh.new()
		bm.top_radius = 0.78
		bm.bottom_radius = 0.78
		bm.height = 0.18
		bm.radial_segments = 14
		band.mesh = bm
		band.rotation_degrees = Vector3(90, 0, 0)
		band.position = Vector3(0, 0, z)
		band.material_override = Palette.mat(Palette.BARREL_BAND)
		tank.add_child(band)


func _build_apc() -> void:
	# Low armoured hull; tougher than a truck (a Dart can't crack the chassis).
	_chassis = _part(Vector3(2.0, 0.6, 4.2), Vector3(0, 0.65, 0), Palette.ARMY_PANTS, 9.0, 1.5)
	_chassis.lost.connect(_on_chassis_lost)
	_wheels(_chassis, [-1.5, -0.5, 0.5, 1.5], -0.25)
	var hull := _part(Vector3(1.8, 0.8, 3.4), Vector3(0, 1.35, 0.1), Palette.ARMY, 5.0, 1.2)
	var slit := MeshInstance3D.new()
	var sb := BoxMesh.new()
	sb.size = Vector3(1.2, 0.14, 0.06)
	slit.mesh = sb
	slit.position = Vector3(0, 0.2, -1.73)
	slit.material_override = Palette.mat(Palette.GLASS)
	hull.add_child(slit)
	var turret := _part(Vector3(0.9, 0.45, 0.9), Vector3(0, 1.98, -0.3), Palette.HELMET, 1.5, 0.8)
	var gun := MeshInstance3D.new()
	var gm := BoxMesh.new()
	gm.size = Vector3(0.12, 0.12, 1.4)
	gun.mesh = gm
	gun.position = Vector3(0.2, 0.05, -0.9)
	gun.material_override = Palette.mat(Palette.CHAR)
	turret.add_child(gun)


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


## A blast near a moving truck: stop and unload. A convoy stops together.
func on_blast(pos: Vector3) -> void:
	if _dead or state != State.DRIVE:
		return
	var near := pos.distance_to(global_position) < BLAST_STOP_R
	if not near:
		for v in convoy:
			if is_instance_valid(v) and not v._dead and pos.distance_to(v.global_position) < BLAST_STOP_R:
				near = true
				break
	if near:
		_unload(randf_range(BLAST_DWELL.x, BLAST_DWELL.y))


func _unload(hold: float) -> void:
	state = State.PARKED
	_t = TANKER_DWELL if kind == Kind.TANKER else hold
	if squad and is_instance_valid(squad):
		squad.deploy_at(global_position, _heading)
		if deliver:
			# Delivered: the squad is on its own from here; we turn round.
			squad.vehicle = null
			squad = null
			_t = 2.0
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
		return park_pos + Vector3(0, 0, patrol_range.y)
	var sn := roads.snap(park_pos)
	var x_road: bool = sn["x_road"]
	var along := park_pos.z if x_road else park_pos.x
	var dir := float(patrol_dir)
	if patrol_dir == 0:
		dir = 1.0 if randf() < 0.5 else -1.0
		if absf(along + dir * patrol_range.x) > roads.reach:
			dir = -dir
	var dist := randf_range(patrol_range.x, patrol_range.y)
	var to := clampf(along + dir * dist, -roads.reach, roads.reach)
	return Vector3(park_pos.x, 0, to) if x_road else Vector3(to, 0, park_pos.z)


## Out on patrol → home; at home → a new patrol point (or the drop point).
func _pick_destination() -> Vector3:
	if global_position.distance_to(park_pos) > 3.0:
		return park_pos
	if deliver and drop_pos != Vector3.INF:
		return drop_pos
	return _patrol_point()


func at_home() -> bool:
	return state == State.PARKED and global_position.distance_to(park_pos) < 3.0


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
	_update_headlights()
	var squad_ok := squad != null and is_instance_valid(squad)
	match state:
		State.PARKED:
			_t -= dt
			if _t <= 0.0:
				if squad_ok:
					_board()
				elif deliver and global_position.distance_to(park_pos) < 3.0:
					_t = 1.0   # home and empty: wait for the director to hand us a squad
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
	_update_headlights()
	for l in _lenses:
		if is_instance_valid(l):
			l.material_override = Palette.mat(Palette.GLASS)
	_remove_flank_cover()
	if squad and is_instance_valid(squad):
		squad.eject(global_position)
	for c in _parts:
		if is_instance_valid(c) and not c.released:
			c.shatter(global_position + Vector3(0, -0.5, 0), 1.2 if kind != Kind.APC else 0.8)
	var score := 400
	match kind:
		Kind.TANKER, Kind.APC: score = 500
		Kind.TANK: score = 900
	Game.add(score, true, global_position + Vector3(0, 1.5, 0))
	if kind != Kind.APC:
		# Fuel (or, for the tank, ammo) a beat later, so the chassis is already flying.
		var r := 6.0 if kind == Kind.TANKER else (5.0 if kind == Kind.TANK else 4.0)
		var pw := 1.5 if kind == Kind.TANKER else (1.3 if kind == Kind.TANK else 1.2)
		get_tree().create_timer(0.3, true, false, true).timeout.connect(func() -> void:
			if is_inside_tree():
				detonated.emit(global_position + Vector3(0, 0.4, 0), r, pw))
	get_tree().create_timer(16.0).timeout.connect(queue_free)
