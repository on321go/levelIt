class_name Airliner
extends Heli
## Airliner. On the ground a fat fuel target (explodes like a tanker: +1 token,
## chains barrels and the next plane over); in the air an airburst target you
## tap like the gunship. A `Heli` so `explode`, the scope and the HVT escape
## plumbing already understand it. Kinematic; moved in `_physics_process`
## along waypoints the `Airfield` hands it (taxi → roll → climb, or approach →
## roll-out → taxi to a stand). Rolling over a real crater (Hellfire or
## bigger) is a crash; burning ground under it cooks it off.

signal detonated(pos: Vector3, radius: float, power: float)   # relayed by Airfield to Main
signal away                                                    # left the map under its own power

enum State { PARKED, TAXI, ROLL, CLIMB, CRUISE, APPROACH, ROLLOUT, GONE }

const LEN := 9.0
const SPAN := 9.5
const TAXI_SPEED := 10.0
const ROTATE_SPEED := 30.0     # m/s on the roll at which it lifts
const ROLL_ACCEL := 9.0
const BRAKE := 7.0
const CLIMB_RATE := 5.0
const CRUISE_H := 16.0
const CRATER_DEPTH := 0.25     # ground this far below grade under the nose = crash
const BURST_R := 7.0
const BURST_P := 1.6

var state := State.PARKED
var airfield: Node3D = null
var stand := Vector3.INF       # the stand this plane owns (taken on arrival, freed on departure/death)
var passenger: Hvt = null      # stage C: the HVT aboard
var runway_z := 14.0           # the runway this movement uses (Airfield serialises per runway)
var _wps: Array[Vector3] = []  # taxi waypoints
var _vel := Vector3.ZERO
var _speed := 0.0
var _heading := Vector3(0, 0, -1)
var _roll_dir := Vector3(1, 0, 0)
var _roll_end := 0.0           # x (along _roll_dir) where a landing roll-out must have stopped
var _boomed := false
var _parts: Array[MeshInstance3D] = []   # every box of the airframe: shattered into chunks on destroy
var _fire_t := 0.0
var _fire_grid: FireGrid = null


static func create_plane(stripe: Color) -> Airliner:
	var p := Airliner.new()
	p.mass = 12.0
	p.hp = 1.8   # a clean Hellfire kills it; a Dart alone does not
	p.kill_score = 1200
	p._build_plane(stripe)
	return p


func _build_plane(stripe: Color) -> void:
	var y := 1.3
	var col := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.2, 2.4, LEN)
	col.shape = bs
	col.position = Vector3(0, y, 0)
	add_child(col)
	var white := Palette.mat(Palette.FENCE)
	var body := _box(Vector3(1.7, 1.7, LEN - 2.2), Vector3(0, y, 0.6), white)
	_hull.append(body)
	var nose := _box(Vector3(1.3, 1.3, 1.6), Vector3(0, y - 0.1, -LEN * 0.5 + 0.7), white)
	_hull.append(nose)
	_box(Vector3(1.2, 0.5, 0.7), Vector3(0, y + 0.45, -LEN * 0.5 + 1.3), Palette.mat(Palette.WATER))   # cockpit
	_box(Vector3(1.75, 0.3, LEN - 2.6), Vector3(0, y + 0.1, 0.6), Palette.mat(stripe))              # cheat line
	for sx: float in [-1.0, 1.0]:
		var wing := _box(Vector3(SPAN * 0.5, 0.16, 2.2), Vector3(sx * SPAN * 0.27, y - 0.45, 0.9), white)
		wing.rotation.y = -sx * deg_to_rad(22.0)
		var eng := _box(Vector3(0.95, 0.95, 1.9), Vector3(sx * 2.5, y - 0.95, 0.4), Palette.mat(Palette.SCORCH))
		var fan := _box(Vector3(0.8, 0.8, 0.06), Vector3(0, 0, -0.98), Palette.mat(Palette.GLASS), eng)
		if sx < 0.0:
			_rotor = fan
		else:
			_tail_rotor = fan
		_box(Vector3(1.6, 0.12, 1.0), Vector3(sx * 1.4, y + 0.3, LEN * 0.5 - 0.9), white)   # tailplane
		var gear := _box(Vector3(0.25, 0.9, 0.5), Vector3(sx * 1.1, 0.45, 0.6), Palette.mat(Palette.SCORCH))
		gear.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_box(Vector3(0.18, 2.0, 1.6), Vector3(0, y + 1.2, LEN * 0.5 - 1.0), Palette.mat(stripe))   # fin
	_box(Vector3(0.22, 0.9, 0.4), Vector3(0, 0.45, -LEN * 0.5 + 1.4), Palette.mat(Palette.SCORCH))   # nose gear
	for sx: float in [-1.0, 1.0]:   # cabin window band: cool-white at night
		var band := _box(Vector3(0.05, 0.3, LEN - 3.4), Vector3(sx * 0.87, y + 0.35, 0.6), Palette.mat(Palette.GLASS))
		band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		NightLights.tag_window(band, true, true)


func _box(size: Vector3, pos: Vector3, m: Material, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = m
	(parent if parent else self).add_child(mi)
	if parent == null and size.x * size.y * size.z > 0.2:
		_parts.append(mi)
	return mi


func _ready() -> void:
	super()
	add_to_group("planes")


func _process(dt: float) -> void:
	if is_destroyed:
		return
	var spin := dt * (_spin if state != State.PARKED else 2.0)
	_rotor.rotation.z += spin
	_tail_rotor.rotation.z -= spin


## Where the plane will be in `t` seconds (missiles lead it, like the gunship).
func predict(t: float) -> Vector3:
	return global_position + _vel * t


func airborne() -> bool:
	return state in [State.CLIMB, State.CRUISE, State.APPROACH] and global_position.y > 2.5


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


# ---------------------------------------------------------------- orders

## Sit on a stand, nose along `facing`.
func park_at(pos: Vector3, facing: Vector3) -> void:
	state = State.PARKED
	stand = pos
	global_position = pos
	_heading = facing.normalized()
	_face()
	_vel = Vector3.ZERO
	_speed = 0.0
	ready_to_board = true   # stage C: an HVT can board a parked plane


## Taxi along `wps`, then roll along `roll_dir` from the last waypoint and climb out.
func depart(wps: Array[Vector3], roll_dir: Vector3) -> void:
	if is_destroyed or state != State.PARKED:
		return
	ready_to_board = false
	stand = Vector3.INF
	_wps = wps.duplicate()
	_roll_dir = roll_dir.normalized()
	state = State.TAXI
	_spin = 40.0
	_loop = Sfx.attach_loop(self, "buzz", -12.0, 0.35)


## Appear at `from` in the air, touch down heading `roll_dir` at `touchdown`,
## roll out, then taxi to `stand_pos` (the Airfield routes it from wherever
## the roll-out ends).
func arrive(from: Vector3, touchdown: Vector3, roll_dir: Vector3, stand_pos: Vector3) -> void:
	global_position = from
	_roll_dir = roll_dir.normalized()
	_heading = _roll_dir
	_face()
	_wps = [touchdown]
	stand = stand_pos
	_speed = ROTATE_SPEED * 0.9
	state = State.APPROACH
	_spin = 40.0
	_loop = Sfx.attach_loop(self, "buzz", -12.0, 0.35)


## Straight flyover at cruise height from `from` to `to`, then gone.
func cruise(from: Vector3, to: Vector3) -> void:
	global_position = Vector3(from.x, CRUISE_H, from.z)
	_wps = [Vector3(to.x, CRUISE_H, to.z)]
	_heading = (to - from).normalized()
	_face()
	_speed = 18.0
	state = State.CRUISE
	_spin = 40.0


# Heli API used by Helipad / Hvt (stage C): a stand is a pad.
func fly_in(_from: Vector3, _pad: Vector3) -> void:
	pass   # planes are called in by the Airfield (arrive); see PlaneStand


func lift_off() -> void:
	if airfield and airfield.has_method("depart_plane"):
		airfield.call("depart_plane", self)


# ---------------------------------------------------------------- motion

func _physics_process(dt: float) -> void:
	if passenger and is_instance_valid(passenger) and not is_destroyed:
		passenger.global_position = global_position + Vector3(0, 1.3, 0)
	if is_destroyed:
		return
	match state:
		State.PARKED:
			_fire_t -= dt
			if _fire_t <= 0.0:
				_fire_t = 0.5
				var g := _grid()
				if g and g.is_burning_at(global_position):
					destroy(global_position + Vector3(0, -1, 0), 0.6)
		State.TAXI:
			_follow(dt, TAXI_SPEED)
			_ground_check()
			if _wps.is_empty() and state == State.TAXI:
				if stand != Vector3.INF:
					# Taxi-in ends at the stand.
					park_at(stand, _heading)
					_loop_fade()
				else:
					_heading = _roll_dir
					_face()
					_speed = TAXI_SPEED
					state = State.ROLL
		State.ROLL:
			_speed = minf(_speed + ROLL_ACCEL * dt, ROTATE_SPEED + 4.0)
			_advance(dt, _roll_dir * _speed)
			_ground_check()
			if _speed >= ROTATE_SPEED:
				state = State.CLIMB
				_loop_fade()
		State.CLIMB:
			_speed = minf(_speed + 3.0 * dt, 34.0)
			var v := _roll_dir * _speed + Vector3(0, CLIMB_RATE, 0)
			_advance(dt, v)
			rotation.x = lerpf(rotation.x, deg_to_rad(-12.0), dt * 2.0)
			if _off_map(28.0):
				_gone()
		State.CRUISE:
			_follow(dt, _speed)
			if _wps.is_empty() or _off_map(48.0):
				_gone()
		State.APPROACH:
			if _wps.is_empty():
				state = State.ROLLOUT
				global_position.y = 0.0
				rotation.x = 0.0
				Sfx.play("thud", -6.0)
				return
			var tgt := _wps[0]
			var to := tgt - global_position
			var flat := Vector3(to.x, 0, to.z)
			var step := _speed * dt
			if flat.length() <= step:
				global_position = tgt
				_wps.pop_front()
			else:
				var dir := flat.normalized()
				var dy := to.y / maxf(flat.length() / _speed, 0.01)   # descend to arrive at the threshold
				_advance(dt, dir * _speed + Vector3(0, dy, 0))
				rotation.x = deg_to_rad(4.0)
		State.ROLLOUT:
			_speed = maxf(_speed - BRAKE * dt, 0.0)
			_advance(dt, _roll_dir * _speed)
			_ground_check()
			if _speed <= TAXI_SPEED:
				_wps = []
				if airfield and airfield.has_method("arrive_route_from") and stand != Vector3.INF:
					_wps = airfield.call("arrive_route_from", global_position.x, stand.x, runway_z)
				state = State.TAXI if not _wps.is_empty() else State.PARKED
				if state == State.PARKED:
					park_at(global_position, _heading)
			elif _off_map(0.0):
				_gone()
		State.GONE:
			pass


func _follow(dt: float, speed: float) -> void:
	if _wps.is_empty():
		return
	var tgt := _wps[0]
	var to := tgt - global_position
	to.y = 0.0
	var step := speed * dt
	if to.length() <= step:
		global_position = Vector3(tgt.x, global_position.y, tgt.z)
		_wps.pop_front()
		return
	var dir := to.normalized()
	_heading = _heading.slerp(dir, minf(dt * 3.0, 1.0)).normalized()
	_face()
	_advance(dt, dir * speed)


func _advance(dt: float, v: Vector3) -> void:
	_vel = v
	global_position += v * dt
	if v.length() > 0.1 and state != State.APPROACH:
		var h := Vector3(v.x, 0, v.z)
		if h.length() > 0.1:
			_heading = h.normalized()
			_face()


func _face() -> void:
	look_at(global_position + _heading, Vector3.UP)


func _off_map(margin: float) -> bool:
	var half: float = (airfield.get("half") if airfield else 40.0) + margin
	return absf(global_position.x) > half or absf(global_position.z) > half


func _gone() -> void:
	state = State.GONE
	away.emit()
	if passenger and is_instance_valid(passenger):
		passenger.ride_escaped()
		passenger = null
	if airfield and airfield.has_method("plane_gone"):
		airfield.call("plane_gone", self)
	queue_free()


## Rolling or taxiing over a real crater: nose-over.
func _ground_check() -> void:
	var g := _grid()
	if g == null:
		return
	var nose := global_position + _heading * (LEN * 0.5)
	if g.height_at(nose) < -CRATER_DEPTH:
		Game.add(300, true, global_position + Vector3(0, 2, 0))
		destroy(global_position - _heading * 2.0 + Vector3(0, -1.5, 0), 1.0)
	elif g.is_burning_at(global_position):
		destroy(global_position + Vector3(0, -1, 0), 0.6)


func _loop_fade() -> void:
	if _loop:
		_loop.queue_free()
		_loop = null


# ---------------------------------------------------------------- death

## Comes apart: the fuel goes up where it is (an airburst if it was flying),
## the airframe splits into flung, burning pieces, and the wing tanks go a
## beat later. The intact body is hidden at once and freed after the booms.
func destroy(from: Vector3, power: float) -> void:
	if is_destroyed:
		return
	var had_passenger := passenger
	super.destroy(from, power)
	state = State.GONE
	_loop_fade()
	if airfield and airfield.has_method("plane_lost"):
		airfield.call("plane_lost", self)
	if had_passenger and is_instance_valid(had_passenger):
		had_passenger.ride_killed(global_position)
		passenger = null
	_shatter(from, power)
	_boom()
	for k in 2:   # wing tanks
		var wing := global_transform * Vector3((-1.0 if k == 0 else 1.0) * 3.2, 0.9, 0.9)
		get_tree().create_timer(0.35 + k * 0.4, false, false, true).timeout.connect(func() -> void:
			if is_inside_tree():
				detonated.emit(wing, 4.2, 1.0))
	visible = false
	collision_layer = 0
	collision_mask = 0
	Game.unregister_debris(self)
	get_tree().create_timer(1.6, false, false, true).timeout.connect(queue_free)


## Every airframe box becomes a loose Chunk at its own transform, thrown away
## from the hit; about half of them burn.
func _shatter(from: Vector3, power: float) -> void:
	var world := get_parent()
	for mi in _parts:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var size: Vector3 = (mi.mesh as BoxMesh).size
		var c := Chunk.new()
		c.kind = Chunk.Kind.DECOR
		c.mass = clampf(size.x * size.y * size.z * 0.6, 0.4, 6.0)
		c.hp = 0.5
		c.flammable = true
		var m := MeshInstance3D.new()
		m.name = "Mesh"
		m.mesh = mi.mesh
		m.material_override = mi.material_override
		c.add_child(m)
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = size
		cs.shape = bs
		c.add_child(cs)
		world.add_child(c)
		c.global_transform = mi.global_transform
		var dir := c.global_position - from
		dir.y = absf(dir.y) + 1.8
		c.release(dir.normalized() * (3.0 + power * 3.0) * c.mass + Vector3(randf_range(-1, 1), randf_range(0.5, 2.0), randf_range(-1, 1)) * c.mass)
		if randf() < 0.5:
			c.ignite()


## The fuel goes up where the plane is.
func _boom() -> void:
	if _boomed or not is_inside_tree():
		return
	_boomed = true
	detonated.emit(global_position + Vector3(0, 0.6, 0), BURST_R, BURST_P)
