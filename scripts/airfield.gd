class_name Airfield
extends Node3D
## The airport's airside: runway + taxiway + apron geometry (terrain paint done
## by WorldGen._airfield from these numbers), the stands, and the traffic —
## parked airliners (fuel targets), random departures, arrivals that land and
## taxi to a free stand, and flyovers passing over at cruise height. Relays
## every plane's `detonated` (group "barrels" → Main.explode, +1 token).
## Sized from the map: the runway runs the full width, connectors every ~45 m,
## a stand every 16 m along the apron (`half` = world_size / 2).

signal detonated(pos: Vector3, radius: float, power: float)

const RUNWAY_Z := 14.0
const RUNWAY2_Z := 50.0     # second, parallel runway on big maps (half ≥ 70)
const RUNWAY_W := 10.0
const TAXI_Z := 2.0
const TAXI_W := 5.0
const APRON_Z := -7.0       # stand row
const APRON_D := 5.5        # apron half depth
const STAND_STEP := 16.0
const DEPART_T := Vector2(16.0, 30.0)   # seconds between departures
const ARRIVE_T := Vector2(20.0, 34.0)
const CRUISE_T := Vector2(18.0, 32.0)
const MAX_PLANES := 7                    # parked + moving, flyovers excluded

var half := 40.0
var runways: Array[float] = [RUNWAY_Z]   # runway centrelines (z); traffic picks one per movement
var links: Array[float] = []             # connector x positions (taxiway ↔ runways)
var stand_xs: Array[float] = []
var planes: Array[Airliner] = []
var reserved: Array[float] = []          # the HVTs' stands (jet parked; traffic never touches them)
var _stands_taken: Dictionary = {}       # stand x → Airliner
var _depart_t := 12.0
var _arrive_t := 26.0
var _cruise_t := 9.0
var _rng := RandomNumberGenerator.new()


## `parked` airliners fill random stands (traffic and fuel targets); HVT
## stands are reserved afterwards with `reserve_near`.
static func create(world: Node3D, rng: RandomNumberGenerator, parked: int, world_half := 40.0) -> Airfield:
	var a := Airfield.new()
	a.name = "Airfield"
	a._rng.seed = rng.randi()
	a.half = world_half
	if world_half >= 70.0:
		a.runways.append(RUNWAY2_Z)
	a.add_to_group("barrels")
	a.add_to_group("airfield")
	world.add_child(a)
	# Connectors: one near each end, then every ~45 m between.
	var n_links := maxi(2, int(round(world_half * 2.0 / 45.0)) + 1)
	for i in n_links:
		a.links.append(lerpf(-(world_half - 9.0), world_half - 9.0, float(i) / float(n_links - 1)))
	# Stands: every STAND_STEP m, keeping clear of the end connectors.
	var x := -(world_half - 24.0)
	while x <= world_half - 24.0 + 0.01:
		a.stand_xs.append(x)
		x += STAND_STEP
	var xs: Array[float] = []
	xs.assign(a.stand_xs)
	for i in range(xs.size() - 1, 0, -1):   # seeded shuffle: the layout is part of the map
		var j := rng.randi_range(0, i)
		var tmp: float = xs[i]
		xs[i] = xs[j]
		xs[j] = tmp
	for sx in xs:
		if parked <= 0:
			break
		a._spawn_parked(sx)
		parked -= 1
	return a


func apron_half() -> Vector2:
	return Vector2(half - 4.0, APRON_D)


func stand_pos(x: float) -> Vector3:
	return Vector3(x, 0.0, APRON_Z)


func is_reserved(x: float) -> bool:
	for rx in reserved:
		if is_equal_approx(rx, x):
			return true
	return false


## Reserve the stand nearest `x` for an HVT (parking a jet there if it's empty).
## Returns the stand position.
func reserve_near(x: float) -> Vector3:
	var best := INF
	var bd := INF
	for sx in stand_xs:
		if is_reserved(sx):
			continue
		var d := absf(sx - x)
		if d < bd:
			bd = d
			best = sx
	if best == INF:
		return Vector3.INF
	reserved.append(best)
	var p: Variant = _stands_taken.get(best)
	if p == null or not is_instance_valid(p):
		_spawn_parked(best)
	return stand_pos(best)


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
	xs.assign(stand_xs)
	xs.shuffle()
	for x in xs:
		if is_reserved(x):
			continue
		var p: Variant = _stands_taken.get(x)
		if p == null or not is_instance_valid(p):
			return x
	return INF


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


## Taxi route from a stand out to a runway's threshold (west end, roll east).
func depart_route(from_x: float, rz: float = RUNWAY_Z) -> Array[Vector3]:
	var lx := links[0]
	return [Vector3(from_x, 0, TAXI_Z), Vector3(lx, 0, TAXI_Z), Vector3(lx, 0, rz), Vector3(-half + 6.0, 0, rz)]


## Taxi route from wherever a landing stopped rolling (x, on runway rz) to a
## stand: the next connector east, down to the taxiway, along, and in.
func arrive_route_from(x: float, to_x: float, rz: float = RUNWAY_Z) -> Array[Vector3]:
	var lx := links[links.size() - 1]
	for l in links:
		if l >= x + 4.0:
			lx = l
			break
	return [Vector3(lx, 0, rz), Vector3(lx, 0, TAXI_Z), Vector3(to_x, 0, TAXI_Z), stand_pos(to_x)]


func _busy(rz: float) -> bool:
	for p in planes:
		if is_instance_valid(p) and p.state != Airliner.State.PARKED and p.state != Airliner.State.CRUISE \
				and p.state != Airliner.State.GONE and is_equal_approx(p.runway_z, rz):
			return true
	return false


## A runway with nothing moving on it (or INF).
func _free_runway() -> float:
	var rs: Array[float] = []
	rs.assign(runways)
	rs.shuffle()
	for rz in rs:
		if not _busy(rz):
			return rz
	return INF


## `force`: a reserved (HVT) jet leaves only when its stand sends it.
func depart_plane(p: Airliner, force := false) -> void:
	if p.state != Airliner.State.PARKED:
		return
	if not force and is_reserved(p.global_position.x):
		return
	for x: float in _stands_taken.keys():
		if _stands_taken[x] == p:
			_stands_taken.erase(x)
	var rz := _free_runway()
	if rz == INF:
		rz = runways[0]   # an HVT jet goes anyway
	p.runway_z = rz
	p.depart(depart_route(p.global_position.x, rz), Vector3(1, 0, 0))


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
		if _free_runway() != INF:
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
		var rz := _free_runway()
		if x != INF and rz != INF and planes.size() < MAX_PLANES:
			var p := _new_plane()
			_stands_taken[x] = p
			p.runway_z = rz
			p.arrive(Vector3(-half - 70.0, Airliner.CRUISE_H, rz), Vector3(-half + 8.0, 0, rz), Vector3(1, 0, 0), stand_pos(x))
	if _cruise_t <= 0.0:
		_cruise_t = _rng.randf_range(CRUISE_T.x, CRUISE_T.y)
		var z := _rng.randf_range(-half * 0.7, half * 0.7)
		var dir := 1.0 if _rng.randf() < 0.5 else -1.0
		var p := _new_plane()
		p.cruise(Vector3(-dir * (half + 40.0), 0, z), Vector3(dir * (half + 40.0), 0, z + _rng.randf_range(-20.0, 20.0)))
