class_name Tank
extends Vehicle
## Main battle tank: the Military Base's armoured ground extraction. Patrols its
## road like a truck with a flak dome (mobile AA). When an HVT is STRANDED (heli
## down), it drives to him, takes him aboard and runs for the map edge — so on
## the final tier, stranding the HVT isn't a win until the tank is dead too.
## Chassis hp 2.4: two Hellfires or one Tomahawk. Killing it with the HVT aboard
## kills the HVT. Never shoots the player — there's no player health.

enum Rescue { NONE, TO_ROAD, TO_HVT, BOARDING, EXIT }

const AA_RANGE := 15.0
const LOCK_TIME := 0.7
const RESCUE_SPEED := 7.5

var _rescue: Hvt = null
var _phase: Rescue = Rescue.NONE
var _hvt_t := 0.0
var _turret: Chunk = null
var _dome: MeshInstance3D
var _dome_mat: StandardMaterial3D
var _lock_target: Drone = null
var _lock_t := 0.0
var _pulse := 0.0


static func create_tank(world: Node3D, cover: CoverRegistry, park: Vector3, net: RoadNet) -> Tank:
	var v := Tank.new()
	v.kind = Kind.TANK
	v._cover = cover
	v.park_pos = park
	v.roads = net
	v.position = park
	v.add_to_group("barrels")
	v.add_to_group("vehicles")
	v.add_to_group("aa")
	world.add_child(v)
	v._build_tank()
	v._add_headlights(-2.3, 0.95, 0.8)
	v._face(v._patrol_point() - park)
	v.state = State.PARKED
	v._t = randf_range(FIRST_DWELL.x, FIRST_DWELL.y)
	v._add_flank_cover()
	return v


func _build_tank() -> void:
	_chassis = _part(Vector3(2.4, 0.7, 4.6), Vector3(0, 0.7, 0), Palette.ARMY_PANTS, 14.0, 2.4)
	_chassis.lost.connect(_on_chassis_lost)
	for sx: float in [-1.0, 1.0]:
		var track := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.6, 0.6, 4.8)
		track.mesh = tm
		track.position = Vector3(sx * 1.25, -0.25, 0)
		track.material_override = Palette.mat(Palette.CHAR)
		_chassis.add_child(track)
	_turret = _part(Vector3(1.7, 0.6, 2.0), Vector3(0, 1.4, 0.1), Palette.ARMY, 5.0, 1.3)
	var gun := MeshInstance3D.new()
	var gm := CylinderMesh.new()
	gm.top_radius = 0.1
	gm.bottom_radius = 0.13
	gm.height = 3.2
	gm.radial_segments = 8
	gun.mesh = gm
	gun.rotation_degrees = Vector3(90, 0, 0)
	gun.position = Vector3(0, 0.05, -2.4)
	gun.material_override = Palette.mat(Palette.CHAR)
	_turret.add_child(gun)
	var hatch := MeshInstance3D.new()
	var hm := CylinderMesh.new()
	hm.top_radius = 0.3
	hm.bottom_radius = 0.3
	hm.height = 0.2
	hm.radial_segments = 10
	hatch.mesh = hm
	hatch.position = Vector3(0.3, 0.4, 0.4)
	hatch.material_override = Palette.mat(Palette.HELMET)
	_turret.add_child(hatch)
	# Flak dome: same read as every other no-fly zone.
	_dome = MeshInstance3D.new()
	var dm := SphereMesh.new()
	dm.radius = AA_RANGE
	dm.height = AA_RANGE * 2.0
	dm.radial_segments = 24
	dm.rings = 12
	_dome.mesh = dm
	_dome_mat = StandardMaterial3D.new()
	_dome_mat.albedo_color = Color(0.9, 0.3, 0.25, 0.07)
	_dome_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dome_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_dome_mat.cull_mode = BaseMaterial3D.CULL_FRONT
	_dome.material_override = _dome_mat
	_dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dome.position.y = 1.0
	add_child(_dome)


## A blast doesn't stop a rescue run.
func on_blast(pos: Vector3) -> void:
	if _phase != Rescue.NONE:
		return
	super(pos)


func _physics_process(dt: float) -> void:
	_rolling = _phase in [Rescue.TO_ROAD, Rescue.TO_HVT, Rescue.EXIT]
	_update_headlights()
	if _dead:
		return
	_aa(dt)
	if _phase == Rescue.NONE:
		_look_for_stranded()
		if _phase == Rescue.NONE:
			super(dt)
			return
	match _phase:
		Rescue.TO_ROAD, Rescue.TO_HVT:
			if _rescue == null or not is_instance_valid(_rescue) or _rescue.down:
				_abort()
				return
			if _phase == Rescue.TO_HVT:
				_target = _rescue.global_position
			if _drive(dt):
				if _phase == Rescue.TO_ROAD:
					if _route.is_empty():
						_phase = Rescue.TO_HVT
					else:
						_target = _route.pop_front()
						_face(_target - global_position)
				else:
					_phase = Rescue.BOARDING
					_hvt_t = 1.2
					_rescue.ride_in(self)
		Rescue.BOARDING:
			_hvt_t -= dt
			if _hvt_t <= 0.0:
				_phase = Rescue.EXIT
				var exit := _road_exit()
				var away := exit - global_position
				away.y = 0.0
				_route = roads.route(global_position, exit) if roads else [exit] as Array[Vector3]
				_route.append(exit + away.normalized() * 14.0)   # off the edge of the map
				_target = _route.pop_front()
				_face(_target - global_position)
		Rescue.EXIT:
			if _drive(dt):
				if _route.is_empty():
					if _rescue and is_instance_valid(_rescue):
						_rescue.ride_escaped()
					_rescue = null
					_phase = Rescue.NONE
					queue_free()
				else:
					_target = _route.pop_front()
					_face(_target - global_position)
	if _rescue and is_instance_valid(_rescue) and _rescue.riding == self:
		_rescue.global_position = global_position + Vector3(0, 1.3, 0)


func _look_for_stranded() -> void:
	for n in get_tree().get_nodes_in_group("hvt"):
		var h := n as Hvt
		if h and not h.down and h.riding == null and h.state == Hvt.State.STRANDED:
			_rescue = h
			_phase = Rescue.TO_ROAD
			_remove_flank_cover()
			if squad and is_instance_valid(squad):
				squad.mount_into(self)
			var near: Vector3 = roads.snap(h.global_position)["pos"] if roads else h.global_position
			_route = roads.route(global_position, near) if roads else [near] as Array[Vector3]
			if _route.is_empty():
				_route.append(near)
			_target = _route.pop_front()
			_face(_target - global_position)
			return


## Far end of whichever road we're on — the *far* side, so the run crosses the
## map and the player gets a real window to stop it.
func _road_exit() -> Vector3:
	if roads == null:
		return global_position + Vector3(0, 0, 30.0)
	var sn := roads.snap(global_position)
	var p: Vector3 = sn["pos"]
	if bool(sn["x_road"]):
		p.z = -roads.reach if global_position.z >= 0.0 else roads.reach
	else:
		p.x = -roads.reach if global_position.x >= 0.0 else roads.reach
	return p


func _abort() -> void:
	_rescue = null
	_phase = Rescue.NONE
	_unload(randf_range(STOP_DWELL.x, STOP_DWELL.y))


## Kinematic step toward _target; true on arrival.
func _drive(dt: float) -> bool:
	var d := _target - global_position
	d.y = 0.0
	var dist := d.length()
	if dist < 0.5:
		return true
	_face(d)
	global_position += d / dist * minf(RESCUE_SPEED * dt, dist)
	var g := _grid()
	if g:
		global_position.y = g.height_at(global_position)
	return false


func _aa(dt: float) -> void:
	_pulse = maxf(_pulse - dt * 2.0, 0.0)
	_dome_mat.albedo_color.a = 0.07 + _pulse * 0.25
	if _lock_target and (not is_instance_valid(_lock_target) or _lock_target.is_dead \
			or _lock_target.global_position.distance_to(global_position) > AA_RANGE):
		_lock_target = null
		_lock_t = 0.0
	if _lock_target == null:
		var best := AA_RANGE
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
		if is_instance_valid(_turret):
			var to := _lock_target.global_position - _turret.global_position
			to.y = 0.0
			if to.length() > 0.1:
				_turret.rotation.y = atan2(-to.x, -to.z) - rotation.y
		_lock_t += dt
		if _lock_t >= LOCK_TIME:
			_pulse = 1.0
			var from := global_position + Vector3(0, 1.6, 0)
			var m := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.06, 0.06, from.distance_to(_lock_target.global_position))
			m.mesh = bm
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color(1.0, 0.4, 0.3)
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.material_override = mat
			get_parent().add_child(m)
			m.look_at_from_position((from + _lock_target.global_position) * 0.5, _lock_target.global_position, Vector3.UP)
			get_tree().create_timer(0.1).timeout.connect(m.queue_free)
			Sfx.play("zap", -4.0)
			_lock_target.shoot_down()
			_lock_target = null
			_lock_t = 0.0


func _on_chassis_lost(c: Chunk) -> void:
	if _dead:
		return
	_dome.visible = false
	remove_from_group("aa")
	if _rescue and is_instance_valid(_rescue) and _rescue.riding == self:
		var h := _rescue
		_rescue = null
		h.ride_killed(global_position + Vector3(0, 1.5, 0))
	super(c)
