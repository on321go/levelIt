class_name Rover
extends Node3D
## Ground drone: the ◆2 weapon with the shape nobody else has — *ground*. A
## slow tracked car bomb that drives the roads and then across the lot to the
## tap and detonates big. No AA dome can touch it; its counter is the inverse
## of the air game: military squads and armour engage it when it rolls past
## (troops take ~1.5 s in a group, an APC or tank faster), and burning ground
## cooks it. Main does the blasts (`detonated` / `destroyed`).

signal detonated(pos: Vector3)
signal destroyed(pos: Vector3)

const SPEED := 14.0           # doubled on device feedback (2026-11-01)
const TROOP_RANGE := 7.0
const ARMOUR_RANGE := 12.0
const TROOP_RATE := 0.1       # lock/s per soldier in range (4 men ≈ 2.5 s: a drive-by survives, a stop does not)
const ARMOUR_RATE := 0.8      # lock/s per APC / tank in range
const FLAK_T := 0.22
const BURN_T := 1.0           # seconds on burning ground before it cooks off

var target := Vector3.ZERO
var _route: Array[Vector3] = []
var _lock := 0.0
var _flak_t := 0.0
var _burn := 0.0
var _done := false
var _light: MeshInstance3D
var _light_t := 0.0
var _grid: FireGrid = null
var _loop: AudioStreamPlayer = null


static func launch(parent: Node, start: Vector3, waypoints: Array[Vector3], to: Vector3) -> Rover:
	var r := Rover.new()
	r.target = Vector3(to.x, 0.0, to.z)
	r._route = waypoints.duplicate()
	r._route.append(r.target)
	r._build()
	r.add_to_group("rovers")
	parent.add_child(r)
	r.global_position = Vector3(start.x, 0.0, start.z)
	if not r._route.is_empty():
		r._face(r._route[0])
	r._loop = Sfx.attach_loop(r, "buzz", -12.0, 0.55)
	return r


func _build() -> void:
	var hull := MeshInstance3D.new()
	var hm := BoxMesh.new()
	hm.size = Vector3(0.85, 0.4, 1.35)
	hull.mesh = hm
	hull.position.y = 0.4
	hull.material_override = Palette.mat(Palette.ARMY_PANTS)
	add_child(hull)
	for sx: float in [-1.0, 1.0]:
		var track := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.26, 0.34, 1.5)
		track.mesh = tm
		track.position = Vector3(sx * 0.52, 0.2, 0.0)
		track.material_override = Palette.mat(Palette.CHAR)
		add_child(track)
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.56, 0.3, 0.65)
	box.mesh = bm
	box.position = Vector3(0, 0.74, 0.15)
	box.material_override = Palette.mat(Palette.BARREL)   # the payload, red
	add_child(box)
	var mast := MeshInstance3D.new()
	var mm := BoxMesh.new()
	mm.size = Vector3(0.04, 0.9, 0.04)
	mast.mesh = mm
	mast.position = Vector3(-0.3, 1.0, -0.45)
	mast.material_override = Palette.mat(Palette.CHAR)
	add_child(mast)
	_light = MeshInstance3D.new()
	var lm := SphereMesh.new()
	lm.radius = 0.11
	lm.height = 0.22
	lm.radial_segments = 8
	lm.rings = 4
	_light.mesh = lm
	_light.position = Vector3(0, 0.98, 0.15)
	_light.material_override = NightLights.lit_mat(false)
	add_child(_light)


func _face(p: Vector3) -> void:
	var d := p - global_position
	d.y = 0.0
	if d.length() > 0.05:
		look_at(global_position + d, Vector3.UP)


func _physics_process(dt: float) -> void:
	if _done:
		return
	_light_t += dt
	_light.visible = fmod(_light_t, 0.6) < 0.3
	# Drive the route; the last leg is straight across whatever is in the way.
	if _route.is_empty():
		_finish()
		return
	var wp := _route[0]
	var d := wp - global_position
	d.y = 0.0
	var dist := d.length()
	if dist < 0.6:
		_route.pop_front()
		if _route.is_empty():
			_finish()
		else:
			_face(_route[0])
		return
	global_position += d / dist * minf(SPEED * dt, dist)
	if _grid == null or not is_instance_valid(_grid):
		_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	if _grid:
		global_position.y = _grid.height_at(global_position)
		if _grid.is_burning_at(global_position):
			_burn += dt
			if _burn >= BURN_T:
				if OS.has_environment("BIU_SMOKE"):
					print("[smoke] rover cooked by fire at ", global_position)
				_die()
				return
	# Threats: anyone green with a rifle, and anything armoured.
	var rate := 0.0
	var shooters: Array[Vector3] = []
	for n in get_tree().get_nodes_in_group("soldiers"):
		var sol := n as Soldier
		if sol and not sol.down and sol.role == Soldier.Role.MILITARY \
				and sol.global_position.distance_to(global_position) < TROOP_RANGE:
			rate += TROOP_RATE
			if shooters.size() < 4:
				shooters.append(sol.global_position + Vector3(0, 1.0, 0))
	for n in get_tree().get_nodes_in_group("vehicles"):
		var v := n as Vehicle
		if v and not v._dead and v.kind in [Vehicle.Kind.APC, Vehicle.Kind.TANK] \
				and v.global_position.distance_to(global_position) < ARMOUR_RANGE:
			rate += ARMOUR_RATE
			shooters.append(v.global_position + Vector3(0, 1.2, 0))
	if rate > 0.0:
		_lock += rate * dt
		_flak_t -= dt
		if _flak_t <= 0.0:
			_flak_t = FLAK_T
			for sp in shooters:
				_tracer(sp)
		if _lock >= 1.0:
			if OS.has_environment("BIU_SMOKE"):
				print("[smoke] rover shot, shooters ", shooters.size(), " at ", global_position)
			_die()


func _tracer(from: Vector3) -> void:
	var to := global_position + Vector3(randf_range(-0.6, 0.6), 0.7, randf_range(-0.6, 0.6))
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.05, from.distance_to(to))
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.85, 0.5)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	get_parent().add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.07, true, false, true).timeout.connect(m.queue_free)
	Sfx.play("crack", -16.0, 0.2)


func _finish() -> void:
	if _done:
		return
	_done = true
	if _loop:
		_loop.stop()
	detonated.emit(global_position + Vector3(0, 0.5, 0))
	queue_free()


func _die() -> void:
	if _done:
		return
	_done = true
	if _loop:
		_loop.stop()
	destroyed.emit(global_position + Vector3(0, 0.5, 0))
	queue_free()
