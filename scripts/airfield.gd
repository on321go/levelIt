class_name Airfield
extends Node3D
## The airport's airside: runway + taxiway + apron geometry (terrain paint done
## by WorldGen._airfield from these constants), the stands, and the traffic —
## parked airliners (fuel targets), random departures, arrivals that land and
## taxi to a free stand, and flyovers passing over at cruise height. Relays
## every plane's `detonated` (group "barrels" → Main.explode, +1 token).

signal detonated(pos: Vector3, radius: float, power: float)

const RUNWAY_Z := 14.0
const RUNWAY_W := 10.0
const TAXI_Z := 2.0
const TAXI_W := 5.0
const LINK_X := 31.0        # connectors runway ↔ taxiway at ±LINK_X
const APRON_Z := -7.0       # stand row
const APRON_HALF := Vector2(36.0, 5.5)
const STAND_XS: Array[float] = [-24.0, -8.0, 8.0, 24.0]
const HALF := 40.0
const DEPART_T := Vector2(16.0, 30.0)   # seconds between departures
const ARRIVE_T := Vector2(20.0, 34.0)
const CRUISE_T := Vector2(18.0, 32.0)
const MAX_PLANES := 5                    # parked + moving, flyovers excluded

var planes: Array[Airliner] = []
var _stands_taken: Dictionary = {}       # stand x → Airliner
var _depart_t := 12.0
var _arrive_t := 26.0
var _cruise_t := 9.0
var _rng := RandomNumberGenerator.new()
var reserved: Array[float] = []          # the HVTs' stands (jet parked from the start; traffic never touches them)


## `reserve` stands get an HVT jet each (WorldGen hands them out as LZs);
## `parked` more airliners fill the rest for traffic and as fuel targets.
static func create(world: Node3D, rng: RandomNumberGenerator, parked: int, reserve := 0) -> Airfield:
	var a := Airfield.new()
	a.name = "Airfield"
	a._rng.seed = rng.randi()
	a.add_to_group("barrels")
	a.add_to_group("airfield")
	world.add_child(a)
	var xs: Array[float] = []
	xs.assign(STAND_XS)
	var r := rng   # seeded order: which stands are the HVTs' is part of the map
	for i in range(xs.size() - 1, 0, -1):
		var j := r.randi_range(0, i)
		var tmp: float = xs[i]
		xs[i] = xs[j]
		xs[j] = tmp
	for x in xs:
		if a.reserved.size() < reserve:
			a.reserved.append(x)
			a._spawn_parked(x)
		elif parked > 0:
			a._spawn_parked(x)
			parked -= 1
	return a


func is_reserved(x: float) -> bool:
	for rx in reserved:
		if is_equal_approx(rx, x):
			return true
	return false


## A parked airliner that isn't an HVT's jet (traffic / smoke test).
func any_parked() -> Airliner:
	for p in planes:
		if is_instance_valid(p) and p.state == Airliner.State.PARKED and not p.is_destroyed and not is_reserved(p.global_position.x):
			return p
	return null


## The plane parked on the stand at `pos`, if any.
func plane_at(pos: Vector3) -> Airliner:
	for p in planes:
		if is_instance_valid(p) and p.state == Airliner.State.PARKED and p.global_position.distance_to(pos) < 2.5:
			return p
	return null


func stand_pos(x: float) -> Vector3:
	return Vector3(x, 0.0, APRON_Z)


func _new_plane() -> Airliner:
	var p := Airliner.create_plane(Palette.pick(Palette.SHIRTS, _rng))
	p.airfield = self
	p.detonated.connect(func(pos: Vector3, r: float, pw: float) -> void: detonated.emit(pos, r, pw))
	planes.append(p)
	get_parent().add_child(p)
	return p


func _spawn_parked(x: float) -> Airliner:
	var p := _new_plane()
	p.park_at(stand_pos(x), Vector3(0, 0, 1))   # nose to the taxiway
	_stands_taken[x] = p
	return p


func free_stand() -> float:
	var xs: Array[float] = []
	xs.assign(STAND_XS)
	xs.shuffle()
	for x in xs:
		if is_reserved(x):
			continue
		var p: Variant = _stands_taken.get(x)
		if p == null or not is_instance_valid(p):
			return x
	return INF


## Taxi route from a stand out to the runway threshold (west end, roll east).
func depart_route(from_x: float) -> Array[Vector3]:
	return [Vector3(from_x, 0, TAXI_Z), Vector3(-LINK_X, 0, TAXI_Z), Vector3(-LINK_X, 0, RUNWAY_Z), Vector3(-HALF + 6.0, 0, RUNWAY_Z)]


## Taxi route from the east end of the runway back to a stand.
func arrive_route(to_x: float) -> Array[Vector3]:
	return [Vector3(LINK_X, 0, RUNWAY_Z), Vector3(LINK_X, 0, TAXI_Z), Vector3(to_x, 0, TAXI_Z), stand_pos(to_x)]


## `force`: a reserved (HVT) jet leaves only when its stand sends it.
func depart_plane(p: Airliner, force := false) -> void:
	if p.state != Airliner.State.PARKED:
		return
	if not force and is_reserved(p.global_position.x):
		return
	for x: float in _stands_taken.keys():
		if _stands_taken[x] == p:
			_stands_taken.erase(x)
	p.depart(depart_route(p.global_position.x), Vector3(1, 0, 0))


func plane_gone(p: Airliner) -> void:
	planes.erase(p)


func plane_lost(p: Airliner) -> void:
	planes.erase(p)
	for x: float in _stands_taken.keys():
		if _stands_taken[x] == p:
			_stands_taken.erase(x)


func _moving() -> int:
	var k := 0
	for p in planes:
		if is_instance_valid(p) and p.state != Airliner.State.PARKED and p.state != Airliner.State.CRUISE:
			k += 1
	return k


func _process(dt: float) -> void:
	_depart_t -= dt
	_arrive_t -= dt
	_cruise_t -= dt
	if _depart_t <= 0.0:
		_depart_t = _rng.randf_range(DEPART_T.x, DEPART_T.y)
		if _moving() == 0:
			var parked: Array[Airliner] = []
			for p in planes:
				if is_instance_valid(p) and p.state == Airliner.State.PARKED and p.passenger == null \
						and not is_reserved(p.global_position.x):
					parked.append(p)
			if not parked.is_empty():
				depart_plane(parked[_rng.randi() % parked.size()])
	if _arrive_t <= 0.0:
		_arrive_t = _rng.randf_range(ARRIVE_T.x, ARRIVE_T.y)
		var x := free_stand()
		if x != INF and _moving() == 0 and planes.size() < MAX_PLANES:
			var p := _new_plane()
			_stands_taken[x] = p
			p.arrive(Vector3(-HALF - 70.0, Airliner.CRUISE_H, RUNWAY_Z), Vector3(-HALF + 8.0, 0, RUNWAY_Z), Vector3(1, 0, 0), arrive_route(x), stand_pos(x))
	if _cruise_t <= 0.0:
		_cruise_t = _rng.randf_range(CRUISE_T.x, CRUISE_T.y)
		var z := _rng.randf_range(-HALF * 0.7, HALF * 0.7)
		var dir := 1.0 if _rng.randf() < 0.5 else -1.0
		var p := _new_plane()
		p.cruise(Vector3(-dir * (HALF + 40.0), 0, z), Vector3(dir * (HALF + 40.0), 0, z + _rng.randf_range(-20.0, 20.0)))
