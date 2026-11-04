class_name WorldGen
extends RefCounted
## Seeded suburb generator. Roads on a grid, 10 m lots, each lot rolls into a
## house (fractured into pillars/walls/slabs/roof), a grove, a fuel depot or a
## meadow. One house becomes the fire station and spawns the engineers.

const CELL := 10.0
const WORLD_STD := 80.0   # the standard map; recipes with `size` > 1 get a bigger square to fill
const MARK_COMPOUND := false   # debug: paint the compound roof white (recon is the real tell now)
const ROAD_W := 4.0
const FLOOR_H := 2.6
const PILLAR := 0.45
const WALL_T := 0.3


static var _compound_aa := true

static func generate(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, world_size: float, mission: Dictionary = {}) -> Dictionary:
	var hvt_count: int = mission.get("hvt_count", 1)
	var max_bases: int = mission.get("bases", 3)
	var max_depots: int = mission.get("depots", 3)
	var with_gunship: bool = mission.get("gunship", true)
	var with_tankers: bool = mission.get("tankers", false)
	var with_apc: bool = mission.get("apc", false)
	# Tutorial knobs: cap the number of built lots (the rest is meadow), and
	# strip the compound's AA / escort so the first maps teach one thing each.
	var max_houses: int = mission.get("houses", -1)
	_compound_aa = bool(mission.get("compound_aa", true))
	var with_escort: bool = mission.get("escort", true)
	var houses := 0
	var stats := {"buildings": 0, "soldiers": 0, "barrels": 0}
	var hvts: Array[Hvt] = []
	var compounds: Array[Vector3] = []
	stats["hvts"] = hvts
	stats["compounds"] = compounds
	var half := world_size * 0.5
	var cover := CoverRegistry.new()
	cover.name = "Cover"
	world.add_child(cover)
	stats["cover"] = cover
	var squad_lots: Array[Vector3] = []
	var house_lots: Array[Vector3] = []
	var compound_lots: Array[Vector3] = []   # preferred compounds (Military Base HQ bunkers)
	var post_lots: Array[Vector3] = []       # checkpoint posts (big base): 3-man squads

	var recipe: String = mission.get("recipe", "suburbs")
	var road_xs: Array[float] = [0.0]
	var road_zs: Array[float] = [0.0]
	if recipe == "trench":
		# A grid the attack zig-zags through (vehicles route via the crossings),
		# plus the one lane (x = half − 20) that gets through the berm.
		var g := roundf(half * 0.5 / 10.0) * 10.0   # grid pitch: 20 / 30 / 40 for 80 / 120 / 160 m
		road_xs = [-g, 0.0, g]
		road_zs = [-g, 0.0, g]
		if not is_equal_approx(g, half - 20.0):
			road_xs.append(half - 20.0)   # the lane into the operatives' corner
	elif recipe == "oilfield":
		road_xs = [0.0]   # the cross: four leases, and the roads are firebreaks
		road_zs = [0.0]
	elif recipe == "airport":
		# Airside (z > -14) is runway, taxiway and apron; landside gets one
		# service road along the terminal row. No x-road: it would run trucks
		# onto the runway. Big maps add a perimeter road along each long edge.
		road_xs = []
		road_zs = [-20.0]
		if half >= 70.0:
			road_zs.append(-(half - 10.0))
			road_zs.append(half - 10.0)
	else:
		if rng.randf() < 0.7:
			road_xs.append(20.0 if rng.randf() < 0.5 else -20.0)
		if rng.randf() < 0.7:
			road_zs.append(20.0 if rng.randf() < 0.5 else -20.0)
		if recipe == "military" and half >= 70.0:
			# Big base: the core roads run out to a ring road with checkpoints.
			for s: float in [-1.0, 1.0]:
				road_xs.append(s * (half - 10.0))
				road_zs.append(s * (half - 10.0))
	# Trench line: dirt tracks, not bright suburban roads (they fought the eye against the pale ground).
	var road_c := Color("B8AE98") if recipe == "trench" else Palette.ROAD
	var kerb_c := Palette.DIRT.lerp(Palette.LAND, 0.4) if recipe == "trench" else Palette.SIDEWALK
	for rx in road_xs:
		_road(world, fg, Vector3(rx, 0, 0), Vector3(ROAD_W, 0, world_size), true, road_c, kerb_c)
	for rz in road_zs:
		_road(world, fg, Vector3(0, 0, rz), Vector3(world_size, 0, ROAD_W), false, road_c, kerb_c)
	# Reach 30 keeps truck routes in view on the standard map; a big map's roads are the map.
	var roads := RoadNet.new(road_xs, road_zs, (half - 6.0) if world_size > WORLD_STD + 1.0 else minf(half - 6.0, 30.0))
	stats["roads"] = roads
	# Big military base: lamps light the walled core only (the approaches are dark).
	_lamps(world, roads, 44.0 if (recipe == "military" and half >= 70.0) else half, recipe == "military" and half >= 70.0)

	var cells: Array[Vector2] = []
	var c := -half + CELL * 0.5
	while c < half:
		var d := -half + CELL * 0.5
		while d < half:
			cells.append(Vector2(c, d))
			d += CELL
		c += CELL
	for i in range(cells.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := cells[i]
		cells[i] = cells[j]
		cells[j] = tmp

	var depots := 0
	var station_done := false
	var open_lots: Array[Vector3] = []
	var atc_done := false
	var fuel_farms := 0
	var plant_cells: Array[Vector3] = []   # 2×2 cells taken by the power plant (big airport)
	if recipe == "trench":
		_trench_field(world, rng, fg, cover, roads, half, stats, int(mission.get("pool", 90)), house_lots, open_lots)
	if recipe == "oilfield":
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				_oil_lease(world, rng, fg, cover, Vector3(sx * half * 0.5, 0, sz * half * 0.5), half * 0.5, stats,
						house_lots, squad_lots, open_lots, depots < max_depots)
				depots += 1
	if recipe == "airport":
		_airfield(world, rng, fg, stats, int(mission.get("planes", 4)), half)
		for sx: float in [-1.0, 1.0]:   # ramp crews on the apron
			squad_lots.append(Vector3(sx * 16.0, 0, Airfield.APRON_Z - 3.5))
		if half >= 70.0:
			var px := 50.0 if rng.randf() < 0.5 else -50.0
			var pc := Vector3(px, 0, -50.0)
			for dx: float in [-5.0, 5.0]:
				for dz: float in [-5.0, 5.0]:
					plant_cells.append(pc + Vector3(dx, 0, dz))
			_power_plant(world, rng, fg, cover, pc, stats)
			squad_lots.append(pc + Vector3(0, 0, 9.0))
	for cell in cells:
		var lot := _lot_center(Vector3(cell.x, 0, cell.y), road_xs, road_zs)
		var r := rng.randf()
		match recipe:
			"trench":
				continue   # built by _trench_field; the lot grid isn't used
			"oilfield":
				continue   # built lease by lease above; the lot grid isn't used
			"airport":
				if lot.z > -14.0 and lot.z < 20.0:
					continue   # airside: painted by _airfield
				if half >= 70.0 and absf(lot.z - Airfield.RUNWAY2_Z) < 8.0:
					continue   # second runway
				var taken := false
				for pcell in plant_cells:
					if pcell.distance_to(Vector3(cell.x, 0, cell.y)) < 0.5:
						taken = true
				if taken:
					continue
				if absf(lot.x) > 40.0 or lot.z < -40.0 or lot.z >= 20.0:
					# Outside the 80 m core (big maps): the border is industry and
					# hangars along the perimeter roads, the rest airfield fringe.
					var border := absf(lot.x) > half - 20.0 or absf(lot.z) > half - 20.0
					var kind := _border(world, rng, fg, cover, lot, stats, house_lots) if border \
							else _fringe(world, rng, fg, cover, lot, stats)
					if kind == "revetment" and rng.randf() < 0.5:
						squad_lots.append(lot)
					elif kind == "open" and rng.randf() < 0.08 and depots < max_depots:
						depots += 1
						_depot(world, rng, fg, cover, lot, stats, true)
						squad_lots.append(lot)
					continue
				if lot.z > -20.0:
					# Terminal row, airside of the service road: terminal sections in
					# the middle, hangars (with AA) at the ends.
					if absf(lot.x) < 20.0:
						_structure(world, rng, fg, cover, lot, TERMINAL, not station_done, stats)
						if station_done:
							house_lots.append(lot)
						station_done = true
					else:
						_structure(world, rng, fg, cover, lot, HANGAR, false, stats)
						house_lots.append(lot)   # base candidates
						squad_lots.append(lot)   # and a fire team at every hangar regardless
						if absf(lot.x) > 30.0:
							world.add_child(AaTurret.create(lot + Vector3(0, 0, CELL * 0.42)))
				elif not atc_done and absf(lot.x) < 20.0:
					atc_done = true
					_structure(world, rng, fg, cover, lot, ATC, false, stats)
				elif r < 0.30:
					_structure(world, rng, fg, cover, lot, OFFICE, false, stats)
					house_lots.append(lot)
				elif r < 0.42 and fuel_farms < 2:
					fuel_farms += 1
					_tank_farm(world, rng, fg, cover, lot, stats)
				elif r < 0.56 and depots < max_depots:
					depots += 1
					_depot(world, rng, fg, cover, lot, stats, true)
					squad_lots.append(lot)
				elif r < 0.66:
					_parking(world, rng, fg, cover, lot, stats)
				elif r < 0.74:
					_plaza(world, rng, fg, cover, lot, stats)
				else:
					open_lots.append(lot)   # LZ candidates: the airport needs a few
			"industrial":
				# Sheds and factories (compound/base candidates), bunkers with a
				# fire team, container yards, tank farms, depots, and bare concrete.
				if r < 0.30:
					_structure(world, rng, fg, cover, lot, WAREHOUSE, not station_done, stats)
					if station_done:
						house_lots.append(lot)
					station_done = true
				elif r < 0.48:
					_structure(world, rng, fg, cover, lot, FACTORY, false, stats)
					house_lots.append(lot)
				elif r < 0.53:
					_structure(world, rng, fg, cover, lot, BUNKER, false, stats)
					squad_lots.append(lot)
				elif r < 0.65:
					_yard(world, rng, fg, cover, lot)
				elif r < 0.74:
					_tank_farm(world, rng, fg, cover, lot, stats)
				elif r < 0.86 and depots < max_depots:
					depots += 1
					_depot(world, rng, fg, cover, lot, stats)
					squad_lots.append(lot)
				else:
					open_lots.append(lot)
			"military":
				# Barracks (bases), hangars (AA, fuel), HQ bunkers (the hardened
				# compounds), watchtowers, depots with AA, gravel yards.
				if half >= 70.0 and (absf(lot.x) > 40.0 or absf(lot.z) > 40.0):
					# Big base: outside the walled core it's the approaches — mini
					# sites along the long roads, scrub between.
					var kind := _mil_site(world, rng, fg, cover, lot, stats, depots < max_depots)
					if kind in ["tower", "depot"]:
						squad_lots.append(lot)
						if kind == "depot":
							depots += 1
					elif kind == "barracks":
						house_lots.append(lot)
					continue
				if r < 0.26:
					_structure(world, rng, fg, cover, lot, BARRACKS, not station_done, stats)
					if station_done:
						house_lots.append(lot)
					station_done = true
				elif r < 0.42:
					_structure(world, rng, fg, cover, lot, HANGAR, false, stats)
					world.add_child(AaTurret.create(lot + Vector3(CELL * 0.4, 0, -CELL * 0.4)))
				elif r < 0.52:
					_structure(world, rng, fg, cover, lot, HQ, false, stats)
					compound_lots.append(lot)
					house_lots.append(lot)
				elif r < 0.60:
					_watchtower(world, rng, fg, cover, lot, stats)
					squad_lots.append(lot)
				elif r < 0.74 and depots < max_depots:
					depots += 1
					_depot(world, rng, fg, cover, lot, stats, true)
					squad_lots.append(lot)
				else:
					open_lots.append(lot)
			"downtown":
				# Towers and offices (compound/base candidates), shop rows, parking
				# structures, a couple of fuel depots, plazas. Verticality is the point.
				# The core (2026-11-04): the middle 4×4 lots are mostly towers packed a
				# cell apart, so a toppling one lands on the next — the dominoes block.
				var core := absf(lot.x) < 22.0 and absf(lot.z) < 22.0
				if core and r < 0.68:
					_structure(world, rng, fg, cover, lot, TOWER, false, stats)
					house_lots.append(lot)
				elif core and r < 0.9:
					_structure(world, rng, fg, cover, lot, OFFICE, not station_done, stats)
					if station_done:
						house_lots.append(lot)
					station_done = true
				elif core:
					_plaza(world, rng, fg, cover, lot, stats)
				elif r < 0.08:
					_structure(world, rng, fg, cover, lot, TOWER, false, stats)
					house_lots.append(lot)
				elif r < 0.32:
					_structure(world, rng, fg, cover, lot, OFFICE, not station_done, stats)
					if station_done:
						house_lots.append(lot)
					station_done = true
				elif r < 0.50:
					_structure(world, rng, fg, cover, lot, SHOPS, false, stats)
				elif r < 0.58:
					_parking(world, rng, fg, cover, lot, stats)
				elif r < 0.66 and depots < max_depots:
					depots += 1
					_depot(world, rng, fg, cover, lot, stats)
					squad_lots.append(lot)
				elif r < 0.84:
					_plaza(world, rng, fg, cover, lot, stats)
				else:
					open_lots.append(lot)
			_:
				if max_houses >= 0 and houses >= max_houses and depots < max_depots and absf(lot.x) <= CELL * 1.6 and absf(lot.z) <= CELL * 1.6:
					# Tutorial: the depot (if the row wants one) goes in right after the houses.
					depots += 1
					_depot(world, rng, fg, cover, lot, stats)
					squad_lots.append(lot)
				elif max_houses >= 0 and (houses >= max_houses or absf(lot.x) > CELL * 1.6 or absf(lot.z) > CELL * 1.6):
					# Tutorial: a handful of houses around the centre, meadow beyond.
					if r < 0.5:
						_grove(world, rng, fg, lot, rng.randi_range(3, 6))
					else:
						open_lots.append(lot)
				elif (max_houses < 0 and r < 0.55) or (max_houses >= 0 and houses < max_houses and r < 0.9):
					houses += 1
					_house(world, rng, fg, cover, lot, not station_done, stats)
					if station_done:
						house_lots.append(lot)
					station_done = true
				elif r < 0.72:
					_grove(world, rng, fg, lot, rng.randi_range(5, 9))
				elif r < 0.84 and depots < max_depots:
					depots += 1
					_depot(world, rng, fg, cover, lot, stats)
					squad_lots.append(lot)
				else:
					open_lots.append(lot)
	# Compounds: hvt_count houses at least two cells apart, each with its own
	# landing zone (nearest unused open lot, not adjacent), kept clear.
	var lzs: Array[Vector3] = []
	var candidates: Array[Vector3] = compound_lots.duplicate()
	for lot in house_lots:
		if not lot in candidates:
			candidates.append(lot)
	# Airport: each compound's LZ is the apron stand nearest it (reserved, jet parked).
	for lot in candidates:
		if compounds.size() >= hvt_count or (recipe != "airport" and open_lots.size() <= lzs.size()):
			break
		var ok := true
		for c2 in compounds:
			if lot.distance_to(c2) < CELL * 2.0:
				ok = false
		if not ok:
			continue
		if recipe == "airport":
			var sp := (stats["airfield"] as Airfield).reserve_near(lot.x)
			if sp == Vector3.INF:
				break
			compounds.append(lot)
			lzs.append(sp)
			continue
		var lz := Vector3.INF
		var best := INF
		for ol in open_lots:
			if ol in lzs:
				continue
			var d := lot.distance_to(ol)
			if d >= CELL * 1.2 and d < best:
				best = d
				lz = ol
		if lz == Vector3.INF:
			for ol in open_lots:
				if not ol in lzs:
					lz = ol
					break
		if lz == Vector3.INF:
			break
		compounds.append(lot)
		lzs.append(lz)
	for lot in open_lots:
		if not lot in lzs:
			if recipe == "downtown":
				fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.ASPHALT)
			elif recipe == "airport":
				fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
			elif recipe == "military":
				fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
			elif recipe == "industrial":
				fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
				if rng.randf() < 0.4:
					_tree(world, rng, fg, lot + Vector3(rng.randf_range(-3.0, 3.0), 0, rng.randf_range(-3.0, 3.0)))
			else:
				_grove(world, rng, fg, lot, rng.randi_range(1, 3))
	for i in compounds.size():
		_place_hvt(world, rng, fg, stats, compounds[i], lzs[i], recipe == "airport")
	if with_gunship and not compounds.is_empty():
		# One patrol gunship per map, over a random compound.
		var gun := Gunship.create_patrol(compounds[rng.randi() % compounds.size()])
		world.add_child(gun)
		stats["gunship"] = gun
	# Squads: one per depot, tethered to the sandbags; one escort per compound.
	for lot in squad_lots:
		var sq := Squad.create(world, cover, lot, rng.randi_range(4, 6), _nearest(lot, compounds))
		stats["soldiers"] = int(stats["soldiers"]) + sq.members.size()
	# Bases: up to three houses (not the compound) each garrisoned by 10–15 men
	# who patrol around it. A flag marks the base.
	var bases := 0
	var trucks: Array[Vehicle] = []
	for lot in house_lots:
		if bases >= max_bases:
			break
		# Bases keep a cell and a half from a compound (the airport's landside is
		# too packed for that: adjacent is fine there).
		if lot in compounds or _nearest(lot, compounds).distance_to(lot) < (CELL * 0.9 if recipe == "airport" else CELL * 1.5):
			continue
		_flag(world, lot + Vector3(CELL * 0.42, 0, CELL * 0.42))
		var cpos := _nearest(lot, compounds)
		var bsq := Squad.create(world, cover, lot + Vector3(0, 0, CELL * 0.4), rng.randi_range(10, 15), cpos)
		bsq.base = lot
		stats["soldiers"] = int(stats["soldiers"]) + bsq.members.size()
		# Bases are AA areas: the turret covers the garrison and the motor pool.
		world.add_child(AaTurret.create(lot + Vector3(-CELL * 0.42, 0, -CELL * 0.42)))
		# Troop truck (or, in Industrial, every other base gets an APC) parked on
		# the nearest road (the motor pool), patrolling a detachment out along
		# the road grid and back.
		var ppos: Vector3 = roads.snap(lot)["pos"]
		var apc := with_apc and bases % 2 == 1
		var det := Squad.create(world, cover, ppos, 8 if apc else 6, cpos)
		stats["soldiers"] = int(stats["soldiers"]) + det.members.size()
		trucks.append(Vehicle.create(world, cover, ppos, roads, det, Vehicle.Kind.APC if apc else Vehicle.Kind.TROOP))
		bases += 1
	_assign_patrol_dirs(trucks, roads)
	if with_tankers:
		_convoy(world, cover, roads, 3)
	var n_pipes: int = mission.get("pipelines", 0)
	if n_pipes > 0:
		_pipelines(world, roads, n_pipes, stats)
	if bool(mission.get("hesco", false)):
		_hesco(world, cover, roads, 44.0 if half >= 70.0 else INF)   # big base: HESCO lines the core only
	if recipe == "military" and half >= 70.0:
		_checkpoints(world, rng, fg, cover, roads, half, stats, post_lots)
		for lot in post_lots:
			var sq := Squad.create(world, cover, lot, 3, _nearest(lot, compounds))
			stats["soldiers"] = int(stats["soldiers"]) + sq.members.size()
	if bool(mission.get("tank", false)) and not compounds.is_empty():
		# One tank, parked on the road by the first HQ: mobile AA, and the HVT's
		# armoured ride out if the heli goes down.
		var tp: Vector3 = roads.snap(compounds[0])["pos"]
		Tank.create_tank(world, cover, tp, roads)
	if with_escort:
		for h in hvts:
			var hp := h.compound.global_position
			var esc := Squad.create(world, cover, hp + Vector3(0, 0, 3.0), 4, hp)
			esc.escort_target = h
			stats["soldiers"] = int(stats["soldiers"]) + esc.members.size()
	# Perf: one merged mesh per standing building (see Building.bake).
	var t_bake := Time.get_ticks_msec()
	for n in world.get_tree().get_nodes_in_group("buildings"):
		var b := n as Building
		if b and Building.merge_enabled:
			b.bake()
	stats["bake_ms"] = Time.get_ticks_msec() - t_bake
	return stats


static func _nearest(p: Vector3, pts: Array[Vector3]) -> Vector3:
	var best := Vector3.ZERO
	var bd := INF
	for q in pts:
		var d := p.distance_to(q)
		if d < bd:
			bd = d
			best = q
	return best


## Fuel tanker convoy: n tankers nose-to-tail at one end of the central road,
## running to the other end and back, in step (same distance, fixed dwell).
static func _convoy(world: Node3D, cover: CoverRegistry, roads: RoadNet, n: int) -> void:
	# The first x-road, or (airport: no x-roads) the first z-road.
	var x_road := not roads.xs.is_empty()
	var line: float = roads.xs[0] if x_road else roads.zs[0]
	var tankers: Array[Vehicle] = []
	# Every tanker drives the same distance so the nose-to-tail spacing holds.
	var run := roads.reach * 2.0 - 6.0 - (n - 1) * 7.0
	for i in n:
		var along := -roads.reach + 3.0 + i * 7.0
		var park := Vector3(line, 0, along) if x_road else Vector3(along, 0, line)
		var v := Vehicle.create(world, cover, park, roads, null, Vehicle.Kind.TANKER)
		v.patrol_dir = 1
		v.patrol_range = Vector2(run, run)
		v._t = 12.0
		tankers.append(v)
	for v in tankers:
		v.convoy = tankers


## Watchtower: four tall legs and a cabin. A Building, so two legs gone drops it.
static func _watchtower(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
	var b := Building.new()
	b.position = lot
	b.half_extents = Vector2(1.4, 1.4)
	world.add_child(b)
	b.add_to_group("buildings")
	var h := 5.0
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			var leg := _chunk(b, Chunk.Kind.PILLAR, 0, Vector3(0.3, h, 0.3), Vector3(sx * 1.1, h * 0.5, sz * 1.1), Palette.TRUNK, 2.0, 0.7)
			leg.rotation = Vector3(-sz * 0.08, 0, sx * 0.08)
	_chunk(b, Chunk.Kind.SLAB, 0, Vector3(3.0, 0.25, 3.0), Vector3(0, h + 0.12, 0), Palette.TRUNK, 3.0, 1.0)
	_chunk(b, Chunk.Kind.WALL, 0, Vector3(3.0, 1.0, 0.15), Vector3(0, h + 0.75, 1.42), Palette.SANDBAG, 1.0, 0.6)
	_chunk(b, Chunk.Kind.WALL, 0, Vector3(3.0, 1.0, 0.15), Vector3(0, h + 0.75, -1.42), Palette.SANDBAG, 1.0, 0.6)
	_chunk(b, Chunk.Kind.ROOF, 0, Vector3(3.4, 0.2, 3.4), Vector3(0, h + 2.3, 0), Palette.ARMY_PANTS, 2.0, 0.8)
	stats["buildings"] = int(stats["buildings"]) + 1
	for k in 4:
		var a := k * TAU / 4.0 + 0.4
		var p := lot + Vector3(cos(a), 0.25, sin(a)) * 3.4
		var bag := _prop(world, Vector3(1.3, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false, -a)
		cover.add(lot + Vector3(cos(a), 0, sin(a)) * 2.6, bag)
	rng.randf()   # keep the seed stream in step with the other lot builders


## HESCO barriers along both edges of every road (gaps at the crossings): the
## base is walled in, and the walls are cover for whoever stands behind them.
## `extent`: how far from the centre the walls run (big base: the core only,
## and only the core roads — the ring road gets checkpoints instead).
static func _hesco(world: Node3D, cover: CoverRegistry, roads: RoadNet, extent := INF) -> void:
	var off := ROAD_W * 0.5 + 0.9
	var r := minf(roads.reach + 4.0, extent)
	var seg := 2.0
	var lines: Array[Array] = []
	for rx in roads.xs:
		if absf(rx) < extent:
			lines.append([true, rx])
	for rz in roads.zs:
		if absf(rz) < extent:
			lines.append([false, rz])
	for ln in lines:
		var x_road: bool = ln[0]
		var line: float = ln[1]
		for side: float in [-1.0, 1.0]:
			var t := -r
			while t < r:
				var p := Vector3(line + side * off, 0.45, t + seg * 0.5) if x_road else Vector3(t + seg * 0.5, 0.45, line + side * off)
				# Leave the crossings open.
				var at_cross := false
				var others: Array[float] = roads.zs if x_road else roads.xs
				for o in others:
					if absf((t + seg * 0.5) - o) < ROAD_W * 0.5 + 1.2:
						at_cross = true
				t += seg
				if at_cross:
					continue
				var box := _prop(world, Vector3(0.9, 0.9, seg * 0.96) if x_road else Vector3(seg * 0.96, 0.9, 0.9), p, Palette.SANDBAG.darkened(0.08), 3.0, 1.1, false)
				var inward := Vector3(side, 0, 0) if x_road else Vector3(0, 0, side)
				cover.add(p + inward * 0.9 + Vector3(0, -0.45, 0), box)


## Fuel pipelines along road edges (never the convoy's road), end to end.
static func _pipelines(world: Node3D, roads: RoadNet, n: int, stats: Dictionary) -> void:
	var lines: Array[Array] = []   # [x_road: bool, line: float]
	for i in range(1, roads.xs.size()):
		lines.append([true, roads.xs[i]])
	for rz in roads.zs:
		lines.append([false, rz])
	var off := ROAD_W * 0.5 + 0.95   # just past the sidewalk, inside the lot fringe
	var r := roads.reach + 4.0
	for k in mini(n, lines.size()):
		var x_road: bool = lines[k][0]
		var line: float = lines[k][1]
		var side := 1.0 if k % 2 == 0 else -1.0
		var a := Vector3(line + side * off, 0, -r) if x_road else Vector3(-r, 0, line + side * off)
		var b := Vector3(line + side * off, 0, r) if x_road else Vector3(r, 0, line + side * off)
		var toward := Vector3(-side, 0, 0) if x_road else Vector3(0, 0, -side)
		Pipeline.create(world, a, b, toward, stats)


## Trucks sharing a road patrol away from each other: the one with the lowest
## along-road coordinate goes negative, the highest positive, a middle one toward
## the larger gap. A truck alone on its road may go either way.
static func _assign_patrol_dirs(trucks: Array[Vehicle], roads: RoadNet) -> void:
	var by_road: Dictionary = {}   # "x:20.0" -> Array[Vehicle]
	for t in trucks:
		var sn := roads.snap(t.park_pos)
		var key := "%s:%s" % ["x" if bool(sn["x_road"]) else "z", str(sn["line"])]
		if not by_road.has(key):
			by_road[key] = [] as Array[Vehicle]
		(by_road[key] as Array[Vehicle]).append(t)
	for key in by_road:
		var group: Array[Vehicle] = by_road[key]
		if group.size() < 2:
			continue
		var x_road := (key as String).begins_with("x")
		group.sort_custom(func(a: Vehicle, b: Vehicle) -> bool:
			return (a.park_pos.z if x_road else a.park_pos.x) < (b.park_pos.z if x_road else b.park_pos.x))
		for i in group.size():
			var t := group[i]
			if i == 0:
				t.patrol_dir = -1
			elif i == group.size() - 1:
				t.patrol_dir = 1
			else:
				var c := t.park_pos.z if x_road else t.park_pos.x
				var lo := group[i - 1].park_pos.z if x_road else group[i - 1].park_pos.x
				var hi := group[i + 1].park_pos.z if x_road else group[i + 1].park_pos.x
				t.patrol_dir = 1 if hi - c > c - lo else -1


static func _lot_center(center: Vector3, road_xs: Array[float], road_zs: Array[float]) -> Vector3:
	var out := center
	var touch := CELL * 0.5 + ROAD_W * 0.5 + 0.5
	for rx in road_xs:
		if absf(center.x - rx) < touch:
			out.x += 1.2 * signf(center.x - rx)
	for rz in road_zs:
		if absf(center.z - rz) < touch:
			out.z += 1.2 * signf(center.z - rz)
	return out


static func _road(world: Node3D, fg: FireGrid, center: Vector3, size: Vector3, along_z: bool,
		road_c: Color = Palette.ROAD, kerb_c: Color = Palette.SIDEWALK) -> void:
	# Roads are painted onto the terrain (flattened), not a floating box, so a
	# strike on a road craters the road.
	var half := Vector2(size.x * 0.5, size.z * 0.5)
	fg.terrain.flatten_rect(center, half + Vector2(0.7, 0.7))
	fg.clear_fuel_rect(center, half + Vector2(0.7, 0.7), kerb_c)
	fg.terrain.paint_rect(center, half, road_c)

	var length := size.z if along_z else size.x
	var n := int(length / 3.0)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var dash := BoxMesh.new()
	dash.size = Vector3(0.14, 0.045, 1.2) if along_z else Vector3(1.2, 0.045, 0.14)
	dash.material = Palette.mat(Palette.DASH)
	mm.mesh = dash
	mm.instance_count = n
	for i in n:
		var t := -length * 0.5 + (i + 0.5) * 3.0
		var p := Vector3(0, 0.03, t) if along_z else Vector3(t, 0.03, 0)
		mm.set_instance_transform(i, Transform3D(Basis(), center + p))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mmi)


static func _chunk(b: Building, kind: Chunk.Kind, f: int, size: Vector3, pos: Vector3,
		color: Color, mass: float, hp: float) -> Chunk:
	var c := Chunk.new()
	c.kind = kind
	c.floor_idx = f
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
	b.register(c)
	b.add_child(c)
	return c


## Airside: runway along x at Airfield.RUNWAY_Z the full width of the map, a
## parallel taxiway, connectors, the apron with its stands, edge lights (night
## panes), and the Airfield node that runs the traffic. All terrain paint —
## strikes crater it. Sized from `half` (40 on an 80 m map, 80 on the 2×2).
static func _airfield(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, stats: Dictionary, parked: int, half: float) -> void:
	var af := Airfield.create(world, rng, parked, half)
	stats["airfield"] = af
	stats["barrels"] = int(stats["barrels"]) + af.planes.size()
	var far_rz: float = af.runways[af.runways.size() - 1]
	fg.terrain.flatten_rect(Vector3(0, 0, (Airfield.APRON_Z - 7.0 + far_rz + 7.0) * 0.5), Vector2(half, (far_rz + 7.0 - (Airfield.APRON_Z - 7.0)) * 0.5))
	var grey := Palette.SIDEWALK.darkened(0.08)
	fg.clear_fuel_rect(Vector3(0, 0, Airfield.APRON_Z), af.apron_half(), grey)
	fg.clear_fuel_rect(Vector3(0, 0, Airfield.TAXI_Z), Vector2(half, Airfield.TAXI_W * 0.5), grey)
	for lx in af.links:
		fg.clear_fuel_rect(Vector3(lx, 0, (Airfield.TAXI_Z + far_rz) * 0.5),
				Vector2(Airfield.TAXI_W * 0.5, (far_rz - Airfield.TAXI_Z) * 0.5), grey)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var dash := BoxMesh.new()
	dash.size = Vector3(2.4, 0.045, 0.3)
	dash.material = Palette.mat(Palette.FENCE)
	mm.mesh = dash
	var n := int(half * 2.0 / 6.0)
	mm.instance_count = (n + 12) * af.runways.size()
	var k0 := 0
	for rz in af.runways:
		fg.clear_fuel_rect(Vector3(0, 0, rz), Vector2(half, Airfield.RUNWAY_W * 0.5), Palette.ASPHALT)
		# Centreline dashes and threshold bars.
		for i in n:
			mm.set_instance_transform(k0 + i, Transform3D(Basis(), Vector3(-half + (i + 0.5) * 6.0, 0.03, rz)))
		for k in 12:   # six bars at each threshold
			var sx := -1.0 if k < 6 else 1.0
			var z := rz - 3.0 + (k % 6) * 1.2
			mm.set_instance_transform(k0 + n + k, Transform3D(Basis().scaled(Vector3(1.6, 1.0, 1.5)), Vector3(sx * (half - 5.0), 0.03, z)))
		k0 += n + 12
		# Edge lights: warm panes every 8 m, both edges (NightLights turns them on).
		var t := -half + 4.0
		while t < half - 2.0:
			for sz: float in [-1.0, 1.0]:
				var l := MeshInstance3D.new()
				var lb := BoxMesh.new()
				lb.size = Vector3(0.3, 0.3, 0.3)
				l.mesh = lb
				l.position = Vector3(t, 0.15, rz + sz * (Airfield.RUNWAY_W * 0.5 + 0.6))
				l.material_override = Palette.mat(Palette.GLASS)
				l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				world.add_child(l)
				NightLights.tag_window(l, false, true)
			t += 8.0
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(mmi)
	# Stand markings.
	for x in af.stand_xs:
		fg.terrain.paint_rect(Vector3(x, 0, Airfield.APRON_Z), Vector2(5.5, 5.0), Palette.ASPHALT)
	# Apron AA: the planes are Hellfire targets, not free drone kills.
	for sx: float in [-1.0, 1.0]:
		world.add_child(AaTurret.create(Vector3(sx * (half - 6.0), 0, Airfield.APRON_Z + 4.0)))


## The trench line. Diagonal: the enemy musters along the far edges (−x, −z —
## screen top), your three operatives are the near corner (+x, +z — screen
## bottom, where the drones come from). A road grid between them; one lane
## (x = half − 20) gets through your berm. Zig-zag routes of dug trenches lead
## from every muster point to that gap; every wave is delivered by truck or
## helicopter to the trench one past the front. TrenchDirector runs the attack.
## Sized from `half`: 40 = the trial (one muster, two routes); 80 = the real
## thing (three musters, four routes, four trucks).
static func _trench_field(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, roads: RoadNet,
		half: float, stats: Dictionary, pool: int, house_lots: Array[Vector3], open_lots: Array[Vector3]) -> void:
	var big := half >= 55.0
	var lane_x := half - 20.0
	var berm_sum := 2.0 * half - 26.0
	var gap := Vector3(lane_x, 0, berm_sum - lane_x)
	var corner := Vector3(half - 10.0, 0, half - 10.0)
	# No-man's-land: dirt, shell holes, dead trees — keep the corners clear.
	var k := int(half * half / 80.0)
	for i in k:
		var p := Vector3(rng.randf_range(-half + 6.0, half - 6.0), 0, rng.randf_range(-half + 6.0, half - 6.0))
		if p.x + p.z > berm_sum - 10.0 or p.x + p.z < -berm_sum + 10.0:
			continue
		fg.terrain.paint_rect(p, Vector2(rng.randf_range(2.5, 5.0), rng.randf_range(2.5, 5.0)), Palette.DIRT.lerp(Palette.LAND, rng.randf_range(0.1, 0.6)))
	for i in k / 2:
		var p := Vector3(rng.randf_range(-half + 8.0, half - 8.0), 0, rng.randf_range(-half + 8.0, half - 8.0))
		if absf(p.x + p.z) < berm_sum - 14.0:
			fg.crater(p, rng.randf_range(2.5, 4.5))
	for i in k / 3:
		var p := Vector3(rng.randf_range(-half + 6.0, half - 6.0), 0, rng.randf_range(-half + 6.0, half - 6.0))
		if absf(p.x + p.z) < berm_sum - 14.0:
			_tree(world, rng, fg, p)
	# Musters: the far corner, and on a big map one on each far edge.
	var musters: Array[Vector3] = [Vector3(-half + 10.0, 0, -half + 10.0)]
	if big:
		musters.append(Vector3(-half + 10.0, 0, 10.0))
		musters.append(Vector3(10.0, 0, -half + 10.0))
	# Routes: two from the corner (mirrored), one from each edge muster.
	var paths: Array = []
	var path_musters: Array[Vector3] = []
	for m in musters:
		var n_routes := 2 if m == musters[0] else 1
		for r in n_routes:
			var path := _zigzag(world, fg, cover, rng, roads, m, gap, r == 1)
			paths.append(path)
			path_musters.append(m)
	# Choke points: barrels at ~60% of the crossings.
	for cx in roads.xs:
		for cz in roads.zs:
			if rng.randf() < 0.6 and absf(cx + cz) < berm_sum - 14.0:
				world.add_child(Barrel.create(Vector3(cx + 3.2, 0, cz + 3.2)))
				stats["barrels"] = int(stats["barrels"]) + 1
	# Ruins along the routes: something to fall back into, something to blow up.
	for pth: Array[Vector3] in paths:
		for i in range(0, pth.size() - 1):
			if rng.randf() < 0.45:
				var a: Vector3 = pth[i]
				var side := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
				var lot := a + side * 11.0
				lot = Vector3(roundf(lot.x / 10.0) * 10.0 - 5.0, 0, roundf(lot.z / 10.0) * 10.0 - 5.0)
				if absf(lot.x) > half - 8.0 or absf(lot.z) > half - 8.0 or absf(lot.x + lot.z) > berm_sum - 16.0:
					continue
				if lot.distance_to(a) < 7.0:
					continue
				var on_road := false
				for rx in roads.xs:
					if absf(lot.x - rx) < 6.0:
						on_road = true
				for rz in roads.zs:
					if absf(lot.z - rz) < 6.0:
						on_road = true
				if on_road:
					continue
				_structure(world, rng, fg, cover, lot, RUIN if rng.randf() < 0.7 else BARRACKS, false, stats)
	# Enemy positions: a hamlet, AA and fuel at every muster, HESCO across the far corner;
	# the captain's HQ bunker (the HVT) at the main muster with his LZ behind it.
	var director := TrenchDirector.create(world, rng, cover, pool)
	director.paths = paths
	director.path_musters = path_musters
	director.roads = roads
	director.base_pos = musters[0]
	director.half = half
	for m in musters:
		var out := Vector3(m.x, 0, m.z).normalized()   # away from the centre
		var right := Vector3(-out.z, 0, out.x)
		_structure(world, rng, fg, cover, m - out * 2.0 + right * 9.0, BARRACKS, false, stats)
		_structure(world, rng, fg, cover, m - out * 2.0 - right * 9.0, WAREHOUSE if rng.randf() < 0.5 else BARRACKS, false, stats)
		world.add_child(AaTurret.create(m - out * 4.0))
		_tank_farm(world, rng, fg, cover, m + out * 6.0 + right * 9.0, stats)
	var hq := musters[0] + Vector3(-4.0, 0, -4.0)
	_structure(world, rng, fg, cover, hq, HQ, false, stats)
	house_lots.append(hq)
	var lz := musters[0] + Vector3(16.0, 0, 16.0)
	open_lots.append(lz)
	_diagonal_wall(world, cover, -berm_sum + 4.0, [Vector3(-half + 10.0, 0, -half + 24.0), Vector3(-half + 24.0, 0, -half + 10.0)],
			Palette.SANDBAG.darkened(0.08), 0.9, half)
	# Motor pools: trucks parked on the roads by each muster (the corner gets two, one an APC).
	var pools: Array = [[roads.snap(musters[0] + Vector3(0, 0, 8))["pos"], Vehicle.Kind.TROOP],
			[roads.snap(musters[0] + Vector3(8, 0, 0))["pos"], Vehicle.Kind.APC]]
	for i in range(1, musters.size()):
		pools.append([roads.snap(musters[i])["pos"], Vehicle.Kind.TROOP if i % 2 == 1 else Vehicle.Kind.APC])
	for e: Array in pools:
		var v := Vehicle.create(world, cover, e[0], roads, null, e[1])
		v.deliver = true
		v._t = 999.0
		director.trucks.append(v)
	# Your berm: a diagonal sandbag line across the near corner, open only at the lane.
	# The director lets close squads shoot it to pieces.
	director.berm = _diagonal_wall(world, cover, berm_sum, [gap], Palette.SANDBAG, 0.7, half)
	for s: float in [-1.0, 1.0]:
		var hp := gap + Vector3(s * 3.6, 0.45, -1.5)
		var box := _prop(world, Vector3(1.2, 0.9, 0.9), hp, Palette.SANDBAG.darkened(0.08), 3.0, 1.1, false)
		cover.add(hp + Vector3(0, -0.45, 1.2), box)
		director.berm.append(box)
	world.add_child(Barrel.create(gap + Vector3(0, 0, -3.5)))
	stats["barrels"] = int(stats["barrels"]) + 1
	# The operatives, together behind the berm.
	var names: Array[String] = ["SNIPER", "DRONE OP", "ORDNANCE"]
	var shirts: Array[Color] = [Color("4F5A4A"), Color("3F72E0"), Color("E8742F")]
	# Together, but a squad over the berm shouldn't reach all three at once (TAKE_R 4.5).
	var spots: Array[Vector3] = [corner + Vector3(-5, 0, 2), corner + Vector3(2, 0, -5), corner + Vector3(3, 0, 3)]
	fg.terrain.flatten_rect(corner, Vector2(7.0, 7.0))
	fg.clear_fuel_rect(corner, Vector2(6.5, 6.5), Palette.DIRT)
	for i in 3:
		var p := spots[i]
		var op := Soldier.create(Soldier.Role.MILITARY, p)
		op.hold_post = true
		world.add_child(op)
		for ch in op.get_node("Visual").get_children():
			var mi := ch as MeshInstance3D
			if mi and mi.material_override == Palette.mat(Palette.ARMY):
				mi.material_override = Palette.mat(shirts[i])
		var tag := Label3D.new()
		tag.text = names[i]
		tag.font_size = 40
		tag.pixel_size = 0.012
		tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		tag.no_depth_test = true
		tag.modulate = Color(1, 1, 1, 0.9)
		tag.outline_size = 10
		tag.position = Vector3(0, 2.3, 0)
		op.add_child(tag)
		director.operatives.append(op)
		director.op_names.append(names[i])
	director.berm.append(_prop(world, Vector3(2.2, 0.5, 0.5), corner + Vector3(-1, 0.25, -4.5), Palette.SANDBAG, 2.0, 0.9, false, -PI * 0.25))
	director.berm.append(_prop(world, Vector3(2.2, 0.5, 0.5), corner + Vector3(-4.5, 0.25, -1), Palette.SANDBAG, 2.0, 0.9, false, -PI * 0.25))
	director._berm_total = maxi(director.berm.size(), 1)
	director.goal = corner
	# Say where they are: a green ring under the corner and a label over it.
	var ring := MeshInstance3D.new()
	var rm := CylinderMesh.new()
	rm.top_radius = 7.5
	rm.bottom_radius = 7.5
	rm.height = 0.02
	rm.radial_segments = 40
	rm.rings = 1
	ring.mesh = rm
	var ringm := StandardMaterial3D.new()
	ringm.albedo_color = Color(0.25, 0.55, 1.0, 0.32)   # blue: green vanished into the grass
	ringm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ringm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = ringm
	ring.position = corner + Vector3(0, 0.06, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	world.add_child(ring)
	var lbl := Label3D.new()
	lbl.text = "YOUR OPERATIVES"
	lbl.font_size = 56
	lbl.pixel_size = 0.014
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.modulate = Color(0.6, 0.8, 1.0, 0.95)
	lbl.outline_size = 12
	lbl.position = corner + Vector3(0, 5.5, 0)
	world.add_child(lbl)
	stats["director"] = director


## A zig-zag of trenches from `from` to `to`: steps of 18–28 m alternating
## axes (`flip` picks which first), each trench nudged off the roads. Returns
## the anchors, ending with `to` itself.
static func _zigzag(world: Node3D, fg: FireGrid, cover: CoverRegistry, rng: RandomNumberGenerator, roads: RoadNet,
		from: Vector3, to: Vector3, flip: bool) -> Array[Vector3]:
	var path: Array[Vector3] = []
	var p := from
	var along_x := flip
	var guard := 0
	while p.distance_to(to) > 24.0 and guard < 12:
		guard += 1
		var step := rng.randf_range(18.0, 28.0)
		var q := p
		if along_x:
			q.x += signf(to.x - p.x) * minf(step, absf(to.x - p.x))
		else:
			q.z += signf(to.z - p.z) * minf(step, absf(to.z - p.z))
		# If that axis is spent, take the other.
		if q.distance_to(p) < 6.0:
			along_x = not along_x
			continue
		q = _off_roads(q, roads, along_x)
		# The trench lies across the direction of travel: along z if we stepped in x.
		_trench(world, fg, cover, q, not along_x)
		path.append(q)
		p = q
		along_x = not along_x
	path.append(to)
	return path


## Shift a trench centre so its 8 m length and lips stay off the 4 m roads.
static func _off_roads(q: Vector3, roads: RoadNet, stepped_x: bool) -> Vector3:
	var out := q
	# Trench runs along z when we stepped in x: keep its x off x-roads, and its ends off z-roads.
	var lines_a: Array[float] = []
	var lines_b: Array[float] = []
	if stepped_x:
		lines_a = roads.xs
		lines_b = roads.zs
	else:
		lines_a = roads.zs
		lines_b = roads.xs
	for l in lines_a:
		var c := out.x if stepped_x else out.z
		if absf(c - l) < 4.5:
			var shifted := l + 4.5 * (1.0 if c >= l else -1.0)
			if stepped_x:
				out.x = shifted
			else:
				out.z = shifted
	for l in lines_b:
		var c := out.z if stepped_x else out.x
		if absf(c - l) < 6.5:
			var shifted := l + 6.5 * (1.0 if c >= l else -1.0)
			if stepped_x:
				out.z = shifted
			else:
				out.x = shifted
	return out


## A dug trench segment: 8 m long, 1.3 m deep, sandbag lips, four free cover points.
static func _trench(world: Node3D, fg: FireGrid, cover: CoverRegistry, c: Vector3, along_x: bool) -> void:
	var half := Vector2(4.0, 1.1) if along_x else Vector2(1.1, 4.0)
	fg.terrain.dig_rect(c, half, 1.3)
	fg.clear_fuel_rect(c, half, Palette.DIRT.darkened(0.25))
	for s: float in [-1.0, 1.0]:
		var lip := c + (Vector3(0, 0.25, s * 1.5) if along_x else Vector3(s * 1.5, 0.25, 0))
		_prop(world, Vector3(8.0, 0.5, 0.5) if along_x else Vector3(0.5, 0.5, 8.0), lip, Palette.SANDBAG, 3.0, 1.1, false)
	for k in 4:
		var t := -3.0 + k * 2.0
		cover.add(c + (Vector3(t, -1.0, 0) if along_x else Vector3(0, -1.0, t)))


## Sandbag/HESCO wall along the diagonal x + z = `sum`, blocks every 1.6 m, open within 4.5 m of each gap.
static func _diagonal_wall(world: Node3D, cover: CoverRegistry, sum: float, gaps: Array[Vector3], color: Color, h: float, half: float) -> Array[Chunk]:
	var out: Array[Chunk] = []
	var t := -(half - 4.0)
	while t <= half - 4.0:
		var p := Vector3((sum * 0.5) + t, h * 0.5, (sum * 0.5) - t)
		t += 1.6
		if absf(p.x) > half - 2.0 or absf(p.z) > half - 2.0:
			continue
		var open := false
		for g in gaps:
			if g.distance_to(Vector3(p.x, 0, p.z)) < 4.5:
				open = true
		if open:
			continue
		var box := _prop(world, Vector3(2.0, h, 0.7), p, color, 3.0, 1.1, false, PI * 0.25)
		cover.add(Vector3(p.x, 0, p.z) + Vector3(0.8, 0, 0.8), box)
		out.append(box)
	return out


## One oil lease: a quadrant centred on `q` (`r` = half its side). Five
## pumpjack pads joined by one pipeline that ends at the tank battery (three
## silos in a bund, a flare beside it), a drilling rig with its site office
## (HVT compound candidate) and a cleared pad (LZ), a work camp (barracks +
## depot: the base), scrub, dirt and dead trees for the wildfire.
static func _oil_lease(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, q: Vector3, r: float,
		stats: Dictionary, house_lots: Array[Vector3], squad_lots: Array[Vector3], open_lots: Array[Vector3], with_depot: bool) -> void:
	var sx := signf(q.x)
	var sz := signf(q.z)
	# Scrub: dirt patches and a handful of dead trees.
	for i in 9:
		var p := q + Vector3(rng.randf_range(-r + 8.0, r - 8.0), 0, rng.randf_range(-r + 8.0, r - 8.0))
		fg.terrain.paint_rect(p, Vector2(rng.randf_range(3.0, 7.0), rng.randf_range(3.0, 7.0)), Palette.DIRT.lerp(Palette.LAND, rng.randf_range(0.2, 0.6)))
	for i in 7:
		var p := q + Vector3(rng.randf_range(-r + 6.0, r - 6.0), 0, rng.randf_range(-r + 6.0, r - 6.0))
		_tree(world, rng, fg, p)
	# Site office + derrick near the inner corner (toward the cross); LZ pad beside it.
	var office := Vector3(sx * 15.0, 0, sz * 15.0)   # a lot centre two cells in from the cross
	_structure(world, rng, fg, cover, office, OFFICE, false, stats)
	house_lots.append(office)
	_derrick(world, rng, fg, office + Vector3(sx * 11.0, 0, 0), stats)
	var lz := office + Vector3(0, 0, sz * 13.0)
	fg.terrain.flatten_rect(lz, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lz, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
	open_lots.append(lz)
	# Work camp toward the outer edge on the other axis: two barracks + a depot (AA).
	var camp := q + Vector3(sx * (r - 16.0), 0, -sz * (r - 14.0))
	_structure(world, rng, fg, cover, camp, BARRACKS, false, stats)
	_structure(world, rng, fg, cover, camp + Vector3(0, 0, sz * 10.0), BARRACKS, false, stats)
	house_lots.push_front(camp)   # bases take the camps first
	if with_depot:
		var dl := camp + Vector3(-sx * 10.0, 0, 0)
		_depot(world, rng, fg, cover, dl, stats, true)
		squad_lots.append(dl)
	# Tank battery in the outer corner, flare beside it.
	var battery := q + Vector3(sx * (r - 14.0), 0, sz * (r - 14.0))
	fg.terrain.flatten_rect(battery, Vector2(7.0, 7.0))
	fg.clear_fuel_rect(battery, Vector2(6.5, 6.5), Palette.SIDEWALK)
	for i in 3:
		world.add_child(Barrel.create(battery + Vector3((i - 1) * 3.4, 0, 0), 2.6))
		stats["barrels"] = int(stats["barrels"]) + 1
	for s: float in [-1.0, 1.0]:   # bund wall
		_prop(world, Vector3(13.0, 0.6, 0.4), battery + Vector3(0, 0.3, s * 5.6), Palette.SANDBAG, 3.0, 1.2, false)
		_prop(world, Vector3(0.4, 0.6, 11.0), battery + Vector3(s * 6.4, 0.3, 0), Palette.SANDBAG, 3.0, 1.2, false)
	_flare(world, battery + Vector3(-sx * 9.0, 0, sz * 2.0))
	# Pumpjack pads: five, spread over the lease's middle, away from the rest.
	var pads: Array[Vector3] = []
	var avoid: Array[Vector3] = [office, camp, camp + Vector3(0, 0, sz * 10.0), battery, lz, office + Vector3(sx * 11.0, 0, 0)]
	var tries := 0
	while pads.size() < 5 and tries < 80:
		tries += 1
		var p := q + Vector3(rng.randf_range(-r + 9.0, r - 9.0), 0, rng.randf_range(-r + 9.0, r - 9.0))
		var ok := true
		for a in avoid:
			if a.distance_to(p) < 12.0:
				ok = false
		for a in pads:
			if a.distance_to(p) < 12.0:
				ok = false
		if ok:
			pads.append(p)
	# Order the pads by angle around the lease centre so the pipeline doesn't cross itself.
	pads.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return atan2(a.z - q.z, a.x - q.x) < atan2(b.z - q.z, b.x - q.x))
	var path: Array[Vector3] = []
	for p in pads:
		fg.terrain.flatten_rect(p, Vector2(3.5, 3.5))
		fg.clear_fuel_rect(p, Vector2(3.2, 3.2), Palette.DIRT.darkened(0.1))
		var yaw := rng.randf() * TAU
		var base := _prop(world, Vector3(2.4, 0.3, 4.2), p + Vector3(0, 0.15, 0), Palette.SIDEWALK.darkened(0.1), 6.0, 1.6, false, yaw)
		Pumpjack.create(base, Vector3(0, 0.15, 0), 0.0, rng)
		world.add_child(Barrel.create(p + Vector3(cos(yaw) * 2.6, 0, -sin(yaw) * 2.6), 0.9))   # wellhead tank
		stats["barrels"] = int(stats["barrels"]) + 1
		path.append(p + Vector3(-cos(yaw) * 2.2, 0, sin(yaw) * 2.2))
	path.append(battery + Vector3(-sx * 7.5, 0, -sz * 7.5))
	if path.size() >= 2:
		Pipeline.create_path(world, path, Vector3.ZERO, stats)
	stats["leases"] = int(stats.get("leases", 0)) + 1


## Drilling rig: a 14 m lattice derrick (four legs + braces + crown) over a
## rig floor. A Building, so losing legs drops it.
static func _derrick(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, pos: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(pos, Vector2(4.5, 4.5))
	fg.clear_fuel_rect(pos, Vector2(4.2, 4.2), Palette.SIDEWALK.darkened(0.1))
	var b := Building.new()
	b.position = pos
	b.half_extents = Vector2(2.2, 2.2)
	world.add_child(b)
	b.add_to_group("buildings")
	var h := 14.0
	var steel := Palette.SCORCH
	_chunk(b, Chunk.Kind.SLAB, 0, Vector3(5.0, 0.5, 5.0), Vector3(0, 0.25, 0), Palette.SIDEWALK.darkened(0.2), 8.0, 2.0)   # rig floor
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var leg := _chunk(b, Chunk.Kind.PILLAR, 0, Vector3(0.3, h, 0.3), Vector3(sx * 1.6, h * 0.5 + 0.5, sz * 1.6), steel, 3.0, 0.9)
			leg.rotation = Vector3(-sz * 0.06, 0, sx * 0.06)
	for k in 3:   # braces
		var y := 3.5 + k * 3.5
		var w := 3.2 - k * 0.4
		_chunk(b, Chunk.Kind.WALL, 1, Vector3(w, 0.2, 0.2), Vector3(0, y, w * 0.5), steel, 1.0, 0.5)
		_chunk(b, Chunk.Kind.WALL, 1, Vector3(w, 0.2, 0.2), Vector3(0, y, -w * 0.5), steel, 1.0, 0.5)
		_chunk(b, Chunk.Kind.WALL, 1, Vector3(0.2, 0.2, w), Vector3(w * 0.5, y, 0), steel, 1.0, 0.5)
		_chunk(b, Chunk.Kind.WALL, 1, Vector3(0.2, 0.2, w), Vector3(-w * 0.5, y, 0), steel, 1.0, 0.5)
	_chunk(b, Chunk.Kind.ROOF, 1, Vector3(2.6, 0.4, 2.6), Vector3(0, h + 0.6, 0), Palette.BARREL, 3.0, 0.8)   # crown block
	_chunk(b, Chunk.Kind.DECOR, 0, Vector3(1.2, 2.2, 1.6), Vector3(0, 1.6, 3.2), Palette.ARMY_PANTS, 2.0, 0.8)   # doghouse
	stats["buildings"] = int(stats["buildings"]) + 1
	if rng.randf() < 0.5:
		world.add_child(Barrel.create(pos + Vector3(-3.4, 0, 2.6)))
		stats["barrels"] = int(stats["barrels"]) + 1


## Flare stack: a tall pipe with a flame on top. Steel, doesn't burn.
static func _flare(world: Node3D, pos: Vector3) -> void:
	var stack := _prop(world, Vector3(0.5, 9.0, 0.5), pos + Vector3(0, 4.5, 0), Palette.SCORCH, 4.0, 1.2, false)
	var tip := MeshInstance3D.new()
	var tm := BoxMesh.new()
	tm.size = Vector3(0.9, 0.5, 0.9)
	tip.mesh = tm
	tip.position = Vector3(0, 4.6, 0)
	tip.material_override = NightLights.lit_mat()
	stack.add_child(tip)
	var f := FirePool.make_flame(1.2)
	if f:
		stack.add_child(f)
		f.position = Vector3(0, 4.9, 0)


## Checkpoints on the big base's ring road (every ~40 m, not at the corners)
## and where each core road leaves the walls: sandbag walls either side, a
## barrier arm, a guard hut, HESCO, a 4-man post, sometimes AA.
static func _checkpoints(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, roads: RoadNet,
		half: float, stats: Dictionary, squad_lots: Array[Vector3]) -> void:
	var ring := half - 10.0
	var pts: Array[Array] = []   # [pos, along_x]
	for rx in roads.xs:
		if absf(rx) < 1.0:    # the main road's exits from the walls (the ±20 roads leave unguarded)
			for s: float in [-1.0, 1.0]:
				pts.append([Vector3(rx, 0, s * 48.0), false])
		elif absf(rx) < 40.0:
			continue
		else:                 # ring road (x = ±ring): one post per side, off the crossings
			pts.append([Vector3(rx, 0, signf(rx) * 30.0), false])
	for rz in roads.zs:
		if absf(rz) < 1.0:
			for s: float in [-1.0, 1.0]:
				pts.append([Vector3(s * 48.0, 0, rz), true])
		elif absf(rz) < 40.0:
			continue
		else:
			pts.append([Vector3(-signf(rz) * 30.0, 0, rz), true])
	for e in pts:
		var p: Vector3 = e[0]
		var along_x: bool = e[1]
		_checkpoint(world, rng, fg, cover, p, along_x, stats)
		squad_lots.append(p + (Vector3(0, 0, 4.5) if along_x else Vector3(4.5, 0, 0)))


static func _checkpoint(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, p: Vector3, along_x: bool, stats: Dictionary) -> void:
	var across := Vector3(0, 0, 1) if along_x else Vector3(1, 0, 0)   # perpendicular to the road
	var along := Vector3(1, 0, 0) if along_x else Vector3(0, 0, 1)
	var off := ROAD_W * 0.5 + 1.0
	fg.terrain.flatten_rect(p, Vector2(6.0, 6.0))
	fg.clear_fuel_rect(p, Vector2(5.5, 5.5), Palette.DIRT)
	for s: float in [-1.0, 1.0]:
		var w := p + across * (s * off) + Vector3(0, 0.3, 0)
		var bag := _prop(world, Vector3(3.0, 0.6, 0.6) if along_x else Vector3(0.6, 0.6, 3.0), w, Palette.SANDBAG, 2.5, 1.0, false)
		cover.add(w + across * (s * 0.9) + Vector3(0, -0.3, 0), bag)
		var hesco := p + across * (s * (off + 1.6)) + along * 3.2 + Vector3(0, 0.45, 0)
		var box := _prop(world, Vector3(2.0, 0.9, 0.9) if along_x else Vector3(0.9, 0.9, 2.0), hesco, Palette.SANDBAG.darkened(0.08), 3.0, 1.1, false)
		cover.add(hesco + across * (s * 0.9) + Vector3(0, -0.45, 0), box)
	# Barrier arm across half the road, striped by two props.
	var arm := p + across * 1.0 + Vector3(0, 0.9, 0)
	_prop(world, Vector3(0.12, 0.12, 2.4) if along_x else Vector3(2.4, 0.12, 0.12), arm, Palette.BARREL, 0.5, 0.3, false)
	_prop(world, Vector3(0.2, 0.9, 0.2), p + across * (off - 0.3) + Vector3(0, 0.45, 0), Palette.FENCE, 0.8, 0.4, false)
	# Guard hut on the near side, a fuel drum behind it.
	var hut := p + across * (off + 1.2) - along * 2.4 + Vector3(0, 1.1, 0)
	_prop(world, Vector3(2.2, 2.2, 2.2), hut, Palette.ARMY_PANTS, 4.0, 0.9, true)
	if rng.randf() < 0.6:
		world.add_child(Barrel.create(p + across * (off + 2.6) - along * 4.2))
		stats["barrels"] = int(stats["barrels"]) + 1
	if rng.randf() < 0.3:
		world.add_child(AaTurret.create(p + across * (-(off + 3.5)) + along * 3.0))


## A mini site on the big base's approaches.
static func _mil_site(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary, want_depot: bool) -> String:
	var r := rng.randf()
	if r < 0.015:
		_watchtower(world, rng, fg, cover, lot, stats)
		return "tower"
	if r < 0.05 and want_depot:
		_depot(world, rng, fg, cover, lot, stats, true)
		return "depot"
	if r < 0.08:
		_tank_farm(world, rng, fg, cover, lot, stats)
		return "fuel"
	if r < 0.12:
		_structure(world, rng, fg, cover, lot, BARRACKS, false, stats)
		return "barracks"
	if r < 0.16:
		# Ammo dump: a dirt pit of barrels inside a sandbag ring.
		fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
		fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
		for i in 6:
			world.add_child(Barrel.create(lot + Vector3((i % 3 - 1) * 1.6, 0, (i / 3 - 0.5) * 1.8), 1.1))
			stats["barrels"] = int(stats["barrels"]) + 1
		for k in 6:
			var a := k * TAU / 6.0
			var p := lot + Vector3(cos(a), 0.25, sin(a)) * 3.4
			var bag := _prop(world, Vector3(2.4, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false, -a)
			cover.add(lot + Vector3(cos(a), 0, sin(a)) * 2.6, bag)
		return "ammo"
	if r < 0.19:
		fg.terrain.flatten_rect(lot, Vector2(4.0, 4.0))
		var mast := _prop(world, Vector3(0.35, 7.0, 0.35), lot + Vector3(0, 3.5, 0), Palette.SCORCH, 3.0, 0.8, false)
		var dish := MeshInstance3D.new()
		var dm := BoxMesh.new()
		dm.size = Vector3(3.0, 1.6, 0.2)
		dish.mesh = dm
		dish.position = Vector3(0, 3.2, 0.3)
		dish.material_override = Palette.mat(Palette.FENCE)
		mast.add_child(dish)
		return "radar"
	if r < 0.55:
		fg.terrain.paint_rect(lot + Vector3(rng.randf_range(-1.5, 1.5), 0, rng.randf_range(-1.5, 1.5)),
				Vector2(rng.randf_range(3.0, 4.8), rng.randf_range(3.0, 4.8)), Palette.DIRT.lerp(Palette.LAND, 0.45))
		if rng.randf() < 0.3:
			_tree(world, rng, fg, lot + Vector3(rng.randf_range(-3.0, 3.0), 0, rng.randf_range(-3.0, 3.0)))
		return "scrub"
	return "open"


## The border of a big airport: hangars (some with AA), warehouses, factories
## and fuel farms along the perimeter roads; the rest fringe.
static func _border(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3,
		stats: Dictionary, house_lots: Array[Vector3]) -> String:
	var r := rng.randf()
	if r < 0.18:
		_structure(world, rng, fg, cover, lot, HANGAR, false, stats)
		house_lots.append(lot)
		if rng.randf() < 0.15:
			world.add_child(AaTurret.create(lot + Vector3(CELL * 0.4, 0, CELL * 0.4)))
		return "hangar"
	if r < 0.28:
		_structure(world, rng, fg, cover, lot, WAREHOUSE, false, stats)
		house_lots.append(lot)
		return "warehouse"
	if r < 0.34:
		_structure(world, rng, fg, cover, lot, FACTORY, false, stats)
		house_lots.append(lot)
		return "factory"
	if r < 0.39:
		_tank_farm(world, rng, fg, cover, lot, stats)
		return "fuel"
	return _fringe(world, rng, fg, cover, lot, stats)


## Power plant: a 20 × 20 m set piece built for one chain reaction — turbine
## hall (factory), a cooling tower that collapses as a building, two silos and
## a 3×3 transformer yard of oversized barrels. Hit anything and it all goes.
static func _power_plant(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, c: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(c, Vector2(CELL, CELL) * 0.99)
	fg.clear_fuel_rect(c, Vector2(CELL, CELL) * 0.96, Palette.SIDEWALK.darkened(0.05))
	# Turbine hall: a factory in the NW quarter.
	_structure(world, rng, fg, cover, c + Vector3(-5.0, 0, 5.0), FACTORY, false, stats)
	# Cooling tower: a ring of 10 tall curved-ish wall chunks + a lip. NE quarter.
	var b := Building.new()
	b.position = c + Vector3(5.0, 0, 5.0)
	b.half_extents = Vector2(3.6, 3.6)
	world.add_child(b)
	b.add_to_group("buildings")
	var n := 10
	var rad := 3.2
	var th := 9.0
	var tc := Color("C8C2B4")
	for i in n:
		var a := i * TAU / n
		var seg := _chunk(b, Chunk.Kind.PILLAR, 0, Vector3(2.1, th, 0.4), Vector3(cos(a) * rad, th * 0.5, sin(a) * rad), tc, 4.0, 1.3)
		seg.rotation.y = -a + PI * 0.5
	_chunk(b, Chunk.Kind.ROOF, 0, Vector3(rad * 2.0 + 0.8, 0.5, rad * 2.0 + 0.8), Vector3(0, th + 0.25, 0), tc.darkened(0.15), 6.0, 1.2)
	stats["buildings"] = int(stats["buildings"]) + 1
	# Silos: SW quarter.
	for sx: float in [-1.0, 1.0]:
		world.add_child(Barrel.create(c + Vector3(-5.0 + sx * 2.2, 0, -5.0), 2.6))
		stats["barrels"] = int(stats["barrels"]) + 1
	# Transformer yard: 3×3 oversized barrels behind a fence. SE quarter.
	for i in 3:
		for j in 3:
			world.add_child(Barrel.create(c + Vector3(5.0 + (i - 1) * 2.4, 0, -5.0 + (j - 1) * 2.4), 1.4))
			stats["barrels"] = int(stats["barrels"]) + 1
	_fence(world, c + Vector3(5.0, 0, -5.0), 4.4)
	# A stack on the hall.
	_prop(world, Vector3(1.2, 7.0, 1.2), c + Vector3(-8.0, 3.5, 8.0), Palette.SCORCH, 3.0, 1.0, false)
	# One AA turret: it's the kind of place that has one.
	world.add_child(AaTurret.create(c + Vector3(0, 0, 0)))


## Airfield fringe (the open ground of a big airport map): fields, the odd
## revetment with a fuelled jet-blast barrel, a radar mast, a remote depot.
static func _fringe(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> String:
	var r := rng.randf()
	if r < 0.045:
		fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
		fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
		for k in 3:   # sandbag U, open to the taxiway side
			var a := PI * 0.5 + (k - 1) * PI * 0.5
			var p := lot + Vector3(cos(a), 0.25, sin(a)) * 3.0
			var bag := _prop(world, Vector3(2.6, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false, -a)
			cover.add(lot + Vector3(cos(a), 0, sin(a)) * 2.2, bag)
		world.add_child(Barrel.create(lot + Vector3(0.8, 0, 0.6)))
		stats["barrels"] = int(stats["barrels"]) + 1
		return "revetment"
	if r < 0.075:
		fg.terrain.flatten_rect(lot, Vector2(4.0, 4.0))
		var mast := _prop(world, Vector3(0.35, 7.0, 0.35), lot + Vector3(0, 3.5, 0), Palette.SCORCH, 3.0, 0.8, false)
		var dish := MeshInstance3D.new()
		var dm := BoxMesh.new()
		dm.size = Vector3(3.0, 1.6, 0.2)
		dish.mesh = dm
		dish.position = Vector3(0, 3.2, 0.3)
		dish.material_override = Palette.mat(Palette.FENCE)
		mast.add_child(dish)
		return "radar"
	if r < 0.40:
		# Fields: a dirt patch (still fuel: stubble burns).
		fg.terrain.paint_rect(lot + Vector3(rng.randf_range(-1.5, 1.5), 0, rng.randf_range(-1.5, 1.5)),
				Vector2(rng.randf_range(3.0, 4.8), rng.randf_range(3.0, 4.8)), Palette.DIRT.lerp(Palette.LAND, 0.45))
		return "field"
	return "open"


## Street lamps along every road, alternating sides every LAMP_STEP metres,
## none at the crossings. The pole is a knockable prop; the head is a pane
## NightLights turns on after dark and off once the pole is down.
const LAMP_STEP := 12.0
const LAMP_OFF := ROAD_W * 0.5 + 0.45   # kerb side; inside the Military Base HESCO line

static func _lamps(world: Node3D, roads: RoadNet, half: float, core_only := false) -> void:
	var lines: Array[Array] = []
	for rx in roads.xs:
		if not core_only or absf(rx) < half:
			lines.append([true, rx])
	for rz in roads.zs:
		if not core_only or absf(rz) < half:
			lines.append([false, rz])
	for ln in lines:
		var x_road: bool = ln[0]
		var line: float = ln[1]
		var side := 1.0
		var t := -half + 6.0
		while t < half - 4.0:
			var others: Array[float] = roads.zs if x_road else roads.xs
			var at_cross := false
			for o in others:
				if absf(t - o) < ROAD_W * 0.5 + 2.0:
					at_cross = true
			if not at_cross:
				var p := Vector3(line + side * LAMP_OFF, 2.0, t) if x_road else Vector3(t, 2.0, line + side * LAMP_OFF)
				var pole := _prop(world, Vector3(0.14, 4.0, 0.14), p, Palette.SCORCH, 1.5, 0.5, false)
				var arm := MeshInstance3D.new()
				var am := BoxMesh.new()
				am.size = Vector3(1.0, 0.1, 0.1) if x_road else Vector3(0.1, 0.1, 1.0)
				arm.mesh = am
				arm.position = (Vector3(-side * 0.45, 1.95, 0) if x_road else Vector3(0, 1.95, -side * 0.45))
				arm.material_override = Palette.mat(Palette.SCORCH)
				pole.add_child(arm)
				var head := MeshInstance3D.new()
				var hm := BoxMesh.new()
				hm.size = Vector3(0.5, 0.16, 0.32) if x_road else Vector3(0.32, 0.16, 0.5)
				head.mesh = hm
				head.position = (Vector3(-side * 0.85, 1.88, 0) if x_road else Vector3(0, 1.88, -side * 0.85))
				head.material_override = Palette.mat(Palette.GLASS)
				head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				pole.add_child(head)
				NightLights.tag_window(head, true, true)
			side = -side
			t += LAMP_STEP


static func _prop(world: Node3D, size: Vector3, pos: Vector3, color: Color, mass: float, hp: float,
		flammable := true, rot_y := 0.0) -> Chunk:
	var c := Chunk.new()
	c.kind = Chunk.Kind.DECOR
	c.mass = mass
	c.hp = hp
	c.flammable = flammable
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
	c.rotation.y = rot_y
	world.add_child(c)
	return c


static func _windows(wall: Chunk, size: Vector3, side: int, along_x: bool, with_door: bool,
		high := false, door_only := false, band := false) -> void:
	var length := size.x if along_x else size.z
	var n := maxi(1, int(length / (1.2 if band else 1.8)))
	@warning_ignore("integer_division")
	var door_i := n / 2
	for i in n:
		var t := (i + 0.5) / float(n) - 0.5
		var is_door := with_door and i == door_i
		if door_only and not is_door:
			continue
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var s := Vector3(0.9, 2.0, 0.06) if is_door else (Vector3(0.9, 0.5, 0.06) if high else Vector3(0.7, 0.9, 0.06))
		if band and not is_door:
			s = Vector3(length / n - 0.25, size.y * 0.55, 0.06)   # curtain-wall glazing
		if is_door and high:
			s = Vector3(2.2, 2.4, 0.06)   # loading-bay door
		if not along_x:
			s = Vector3(s.z, s.y, s.x)
		bm.size = s
		mi.mesh = bm
		mi.material_override = Palette.mat(Palette.DOOR if is_door else Palette.GLASS)
		if not is_door:
			NightLights.tag_window(mi, band)
		var y := (-size.y * 0.5 + s.y * 0.5) if is_door else (size.y * 0.25 if high else (0.1 if band else 0.2))
		var off := (size.z * 0.5 + 0.03) if along_x else (size.x * 0.5 + 0.03)
		mi.position = Vector3(t * length, y, side * off) if along_x else Vector3(side * off, y, t * length)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		wall.add_child(mi)


## One structure spec per building type; _structure builds the Jenga frame
## (pillars + walls + slab per floor, roof, chimney) from it.
const HOUSE := {
	"w": Vector2(4.6, 6.4), "d": Vector2(3.8, 5.4), "floors2": 0.3, "floor_h": FLOOR_H,
	"roof": "prism", "windows": true, "chimney": "house", "hp": 1.0,
	"pillar": PILLAR, "wall_t": WALL_T, "yard": "mixed", "civ": Vector2i(1, 2), "barrels": 0.22,
}
const WAREHOUSE := {
	"w": Vector2(7.0, 8.4), "d": Vector2(4.6, 5.6), "floors2": 0.0, "floor_h": 3.4,
	"roof": "flat", "windows": "high", "chimney": "", "hp": 1.1,
	"pillar": 0.5, "wall_t": 0.3, "yard": "concrete", "civ": Vector2i(0, 2), "barrels": 0.45,
	"walls": [Color("8FA3AD"), Color("A9B4B8"), Color("6E7E88"), Color("C8C2B4")],
	"roofs": [Color("5E6A70"), Color("56656D"), Color("7B848A")],
}
const FACTORY := {
	"w": Vector2(6.0, 7.4), "d": Vector2(5.0, 6.2), "floors2": 1.0, "floor_h": 2.9,
	"roof": "saw", "windows": true, "chimney": "stack", "hp": 1.3,
	"pillar": 0.55, "wall_t": 0.35, "yard": "concrete", "civ": Vector2i(1, 2), "barrels": 0.35,
	"walls": [Color("B8513F"), Color("A0564A"), Color("9E9A90"), Color("B9AE9C")],
	"roofs": [Color("3F4A52"), Color("56656D")],
}
const TOWER := {
	"w": Vector2(4.8, 5.8), "d": Vector2(4.8, 5.8), "floors": Vector2i(4, 8), "floor_h": 2.8,   # 4–8 since 2026-11-04 (was 3–5)
	"roof": "flat", "windows": "band", "chimney": "ac", "hp": 1.4, "boiler": true,
	"pillar": 0.55, "wall_t": 0.3, "yard": "asphalt", "civ": Vector2i(0, 2), "barrels": 0.1,
	"walls": [Color("6E7E88"), Color("8FA3AD"), Color("C8C2B4"), Color("5E6A70")],
	"roofs": [Color("3F4A52"), Color("56656D")],
}
const OFFICE := {
	"w": Vector2(6.4, 7.8), "d": Vector2(4.8, 6.0), "floors": Vector2i(2, 3), "floor_h": 2.8,
	"roof": "flat", "windows": "band", "chimney": "ac", "hp": 1.2, "boiler": true,
	"pillar": 0.5, "wall_t": 0.3, "yard": "asphalt", "civ": Vector2i(1, 2), "barrels": 0.15,
	"walls": [Color("D9D4C0"), Color("B9AE9C"), Color("8FA3AD"), Color("E8E2D6")],
	"roofs": [Color("56656D"), Color("7B848A")],
}
const SHOPS := {
	"w": Vector2(7.6, 8.6), "d": Vector2(3.6, 4.4), "floors": Vector2i(1, 1), "floor_h": 2.9,
	"roof": "flat", "windows": "band", "chimney": "", "hp": 1.0,
	"pillar": 0.45, "wall_t": 0.3, "yard": "asphalt", "civ": Vector2i(1, 2), "barrels": 0.2,
	"walls": [Color("C9503F"), Color("E8A33A"), Color("3F6E91"), Color("6E8A4E"), Color("F4F1EA")],
	"roofs": [Color("5E5A55"), Color("56656D")],
}
const BARRACKS := {
	"w": Vector2(8.0, 8.8), "d": Vector2(3.6, 4.2), "floors": Vector2i(1, 1), "floor_h": 2.6,
	"roof": "prism", "windows": true, "chimney": "", "hp": 1.1,
	"pillar": 0.45, "wall_t": 0.3, "yard": "gravel", "civ": Vector2i(0, 0), "barrels": 0.15,
	"walls": [Color("8C8A6E"), Color("A9A58F"), Color("7E7D63")], "roofs": [Color("5E6A4E"), Color("6E7462")],
}
const HANGAR := {
	"w": Vector2(8.4, 9.0), "d": Vector2(5.8, 6.4), "floors": Vector2i(1, 1), "floor_h": 4.2,
	"roof": "prism", "windows": "high", "chimney": "", "hp": 1.2,
	"pillar": 0.6, "wall_t": 0.3, "yard": "gravel", "civ": Vector2i(0, 1), "barrels": 0.5,
	"walls": [Color("7F7D76"), Color("8E8C84"), Color("6E7462")], "roofs": [Color("5E5A55"), Color("56656D")],
}
const HQ := {
	"w": Vector2(6.6, 7.2), "d": Vector2(5.4, 6.0), "floors": Vector2i(1, 1), "floor_h": 2.4,
	"roof": "slab", "windows": false, "chimney": "", "hp": 2.8,
	"pillar": 1.0, "wall_t": 0.7, "yard": "gravel", "civ": Vector2i(0, 0), "barrels": 0.0,
	"walls": [Color("7F7D76"), Color("6E6C66")], "roofs": [Color("6A6862")],
}
const TERMINAL := {
	"w": Vector2(8.6, 9.2), "d": Vector2(5.0, 6.0), "floors": Vector2i(1, 2), "floor_h": 3.4,
	"roof": "flat", "windows": "band", "chimney": "ac", "hp": 1.3,
	"pillar": 0.55, "wall_t": 0.3, "yard": "concrete", "civ": Vector2i(1, 3), "barrels": 0.1,
	"walls": [Color("E8E2D6"), Color("D9D4C0"), Color("C8C2B4")], "roofs": [Color("7B848A"), Color("56656D")],
}
const ATC := {   # control tower: narrow, tall, glazed every floor
	"w": Vector2(3.4, 3.8), "d": Vector2(3.4, 3.8), "floors": Vector2i(4, 5), "floor_h": 2.6,
	"roof": "flat", "windows": "band", "chimney": "", "hp": 1.2,
	"pillar": 0.5, "wall_t": 0.3, "yard": "concrete", "civ": Vector2i(0, 1), "barrels": 0.0,
	"walls": [Color("E8E2D6"), Color("8FA3AD")], "roofs": [Color("3F4A52")],
}
const RUIN := {   # shelled farm building: cheap walls, nothing in the yard, a drum or two
	"w": Vector2(4.6, 6.4), "d": Vector2(3.8, 5.4), "floors2": 0.0, "floor_h": FLOOR_H,
	"roof": "flat", "windows": true, "chimney": "", "hp": 0.7,
	"pillar": PILLAR, "wall_t": WALL_T, "yard": "gravel", "civ": Vector2i(0, 0), "barrels": 0.35,
	"walls": [Color("B9AE9C"), Color("A9A58F"), Color("8C8A6E")], "roofs": [Color("5E5A55"), Color("6E7462")],
}
const BUNKER := {
	"w": Vector2(5.6, 6.4), "d": Vector2(4.6, 5.2), "floors2": 0.0, "floor_h": 2.2,
	"roof": "slab", "windows": false, "chimney": "", "hp": 2.6,
	"pillar": 0.9, "wall_t": 0.6, "yard": "concrete", "civ": Vector2i(0, 0), "barrels": 0.0,
	"walls": [Color("8E8C84"), Color("7F7D76")], "roofs": [Color("7A7872")],
}


static func _house(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3,
		station: bool, stats: Dictionary) -> void:
	_structure(world, rng, fg, cover, lot, HOUSE, station, stats)


static func _structure(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3,
		spec: Dictionary, station: bool, stats: Dictionary) -> void:
	var wr: Vector2 = spec["w"]
	var dr: Vector2 = spec["d"]
	var w := rng.randf_range(wr.x, wr.y)
	var d := rng.randf_range(dr.x, dr.y)
	if rng.randf() < 0.5:
		var t := w
		w = d
		d = t
	var floors := 2 if rng.randf() < float(spec.get("floors2", 0.0)) else 1
	if spec.has("floors"):
		var fr: Vector2i = spec["floors"]
		floors = rng.randi_range(fr.x, fr.y)
	var fh: float = spec["floor_h"]
	var pillar: float = spec["pillar"]
	var wall_t: float = spec["wall_t"]
	var hpm: float = spec["hp"]
	var walls: Array = spec.get("walls", Palette.WALLS)
	var roofs: Array = spec.get("roofs", Palette.ROOFS)
	var wall_c: Color = walls[rng.randi() % walls.size()]
	var roof_c: Color = Color("C9273A") if station else roofs[rng.randi() % roofs.size()]
	var roof_style: String = spec["roof"]
	var windows: Variant = spec["windows"]
	var plain_windows := windows is bool and bool(windows)
	var high_windows := windows is String and String(windows) == "high"
	var band_windows := windows is String and String(windows) == "band"

	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	if String(spec["yard"]) == "concrete":
		fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
	elif String(spec["yard"]) == "asphalt":
		fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.ASPHALT)
	elif String(spec["yard"]) == "gravel":
		fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.DIRT)
	var b := Building.new()
	b.position = lot
	b.half_extents = Vector2(w, d) * 0.5
	b.floors = floors
	b.floors_standing = floors
	b.tall = floors >= Building.TALL_FLOORS
	world.add_child(b)
	b.add_to_group("buildings")

	for f in floors:
		var y0 := f * fh
		var yc := y0 + fh * 0.5
		for sx in [-1, 1]:
			for sz in [-1, 1]:
				var pil := _chunk(b, Chunk.Kind.PILLAR, f, Vector3(pillar, fh, pillar),
					Vector3(sx * (w * 0.5 - pillar * 0.5), yc, sz * (d * 0.5 - pillar * 0.5)),
					wall_c.darkened(0.12), 3.0 * hpm, 1.0 * hpm)
				if f == 0:
					# Cover just outside each corner; dies with the pillar.
					cover.add(lot + Vector3(sx * (w * 0.5 + 0.7), 0, sz * (d * 0.5 + 0.7)), pil)
		for sz in [-1, 1]:
			var wsize := Vector3(w - 2 * pillar, fh, wall_t)
			var wall := _chunk(b, Chunk.Kind.WALL, f, wsize,
				Vector3(0, yc, sz * (d * 0.5 - wall_t * 0.5)), wall_c, 2.0 * hpm, 0.8 * hpm)
			var door: bool = f == 0 and sz == 1
			if plain_windows:
				_windows(wall, wsize, sz, true, door)
			elif high_windows:
				_windows(wall, wsize, sz, true, door, true)
			elif band_windows:
				_windows(wall, wsize, sz, true, door, false, false, true)
			elif door:
				_windows(wall, wsize, sz, true, true, false, true)   # door only
		for sx in [-1, 1]:
			var wsize := Vector3(wall_t, fh, d - 2 * pillar)
			var wall := _chunk(b, Chunk.Kind.WALL, f, wsize,
				Vector3(sx * (w * 0.5 - wall_t * 0.5), yc, 0), wall_c, 2.0 * hpm, 0.8 * hpm)
			if plain_windows:
				_windows(wall, wsize, sx, false, false)
			elif high_windows:
				_windows(wall, wsize, sx, false, false, true)
			elif band_windows:
				_windows(wall, wsize, sx, false, false, false, false, true)
		_chunk(b, Chunk.Kind.SLAB, f, Vector3(w, 0.3, d), Vector3(0, y0 + fh + 0.15, 0),
			wall_c.darkened(0.2), 5.0 * hpm, 1.3 * hpm)

	var top := floors * fh + 0.3
	var roof_h := _roof(b, roof_style, w, d, top, roof_c, floors - 1, hpm)
	match String(spec["chimney"]):
		"house":
			_chunk(b, Chunk.Kind.DECOR, floors - 1, Vector3(0.5, 1.3, 0.5),
				Vector3(w * 0.25, top + roof_h * 0.6 + 0.3, 0), Palette.TRUNK, 1.0, 0.5)
		"ac":
			_chunk(b, Chunk.Kind.DECOR, floors - 1, Vector3(1.2, 0.7, 1.0),
				Vector3(-w * 0.2, top + roof_h + 0.35, d * 0.15), Color("A9B4B8"), 1.2, 0.5)
		"stack":
			var st := _chunk(b, Chunk.Kind.DECOR, floors - 1, Vector3(1.1, 5.0, 1.1),
				Vector3(-w * 0.5 + 0.9, top + 2.5, d * 0.5 - 0.9), Color("8E8C84"), 3.0, 0.9)
			var smi := st.get_node("Mesh") as MeshInstance3D
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.45
			cyl.bottom_radius = 0.6
			cyl.height = 5.0
			cyl.radial_segments = 12
			smi.mesh = cyl
			var band := MeshInstance3D.new()
			var bm := CylinderMesh.new()
			bm.top_radius = 0.5
			bm.bottom_radius = 0.5
			bm.height = 0.4
			bm.radial_segments = 12
			band.mesh = bm
			band.position.y = 2.0
			band.material_override = Palette.mat(Palette.EMBER)
			st.add_child(band)
	stats["buildings"] = int(stats["buildings"]) + 1

	var yard := 4.6
	match String(spec["yard"]):
		"mixed":
			if rng.randf() < 0.7:
				_fence(world, lot, yard)
			else:
				_hedge(world, cover, lot, yard)
			for k in rng.randi_range(1, 2):
				var sx := -1.0 if rng.randf() < 0.5 else 1.0
				var sz := -1.0 if rng.randf() < 0.5 else 1.0
				_tree(world, rng, fg, lot + Vector3(sx * (yard - 0.9), 0, sz * (yard - 0.9)))
		"gravel":
			# Sandbag line on the road side: the garrison's firing position.
			for k in rng.randi_range(2, 4):
				var p := lot + Vector3(-2.4 + k * 1.4, 0.25, yard - 0.9)
				var bag := _prop(world, Vector3(1.3, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false)
				cover.add(p + Vector3(0, -0.25, -0.8), bag)
		"asphalt":
			# Street trees in planters at the road-side corners; planters are cover.
			for sx: float in [-1.0, 1.0]:
				var p := lot + Vector3(sx * (yard - 0.6), 0.25, yard - 0.6)
				var planter := _prop(world, Vector3(1.2, 0.5, 1.2), p, Palette.SIDEWALK, 2.0, 0.8, false)
				cover.add(p + Vector3(0, -0.25, -0.9), planter)
				_tree(world, rng, fg, p + Vector3(0, -0.25, 0))
		"concrete":
			# Pallet stacks along one side: cover for whoever works here.
			var sx := -1.0 if rng.randf() < 0.5 else 1.0
			for k in rng.randi_range(1, 3):
				var p := lot + Vector3(sx * (yard - 0.7), 0.45, -3.0 + k * 1.6)
				var crate := _prop(world, Vector3(1.0, 0.9, 1.0), p, Palette.TRUNK, 1.5, 0.6)
				cover.add(p + Vector3(-sx * 0.9, -0.45, 0), crate)

	var civ: Vector2i = spec["civ"]
	var count := 4 if station else rng.randi_range(civ.x, civ.y)
	for k in count:
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var pos := lot + Vector3(rng.randf_range(-w * 0.4, w * 0.4), 0, side * (d * 0.5 + 1.3))
		var sol := Soldier.create(Soldier.Role.ENGINEER if station else Soldier.Role.INFANTRY, pos)
		world.add_child(sol)
		stats["soldiers"] = int(stats["soldiers"]) + 1

	if bool(spec.get("boiler", false)):
		# Hidden fuel (2026-11-04, Downtown): a boiler in the ground floor that
		# the collapse lights — bringing a tower down pays a token after a beat.
		var boil := Barrel.create(lot + Vector3(-w * 0.2, 0, d * 0.15))
		boil.label = "BOILER"
		world.add_child(boil)
		b.boiler = boil
		stats["barrels"] = int(stats["barrels"]) + 1
	if rng.randf() < float(spec["barrels"]):
		var sx := -1.0 if rng.randf() < 0.5 else 1.0
		var base := lot + Vector3(sx * (w * 0.5 + 1.0), 0, -d * 0.5 + 0.6)
		for k in 2:
			world.add_child(Barrel.create(base + Vector3(0, 0, k * 0.95)))
			stats["barrels"] = int(stats["barrels"]) + 1


## Roof styles. Returns the roof height so chimneys can sit on it.
static func _roof(b: Building, style: String, w: float, d: float, top: float, c: Color, f: int, hpm: float) -> float:
	var roof := Chunk.new()
	roof.kind = Chunk.Kind.ROOF
	roof.floor_idx = f
	roof.mass = 4.0 * hpm
	roof.hp = 1.0 * hpm
	var roof_h := 1.5
	var col := CollisionShape3D.new()
	match style:
		"flat":
			roof_h = 0.35
			var bm := BoxMesh.new()
			bm.size = Vector3(w + 0.4, roof_h, d + 0.4)
			var mi := MeshInstance3D.new()
			mi.name = "Mesh"
			mi.mesh = bm
			mi.material_override = Palette.mat(c)
			roof.add_child(mi)
			for sz: float in [-1.0, 1.0]:   # parapet lips
				var lip := MeshInstance3D.new()
				var lm := BoxMesh.new()
				lm.size = Vector3(w + 0.4, 0.35, 0.2)
				lip.mesh = lm
				lip.position = Vector3(0, 0.3, sz * (d * 0.5 + 0.1))
				lip.material_override = Palette.mat(c.darkened(0.15))
				roof.add_child(lip)
			var bs := BoxShape3D.new()
			bs.size = bm.size
			col.shape = bs
		"slab":
			roof_h = 0.8
			var bm := BoxMesh.new()
			bm.size = Vector3(w + 0.8, roof_h, d + 0.8)
			var mi := MeshInstance3D.new()
			mi.name = "Mesh"
			mi.mesh = bm
			mi.material_override = Palette.mat(c)
			roof.add_child(mi)
			var bs := BoxShape3D.new()
			bs.size = bm.size
			col.shape = bs
			roof.mass = 9.0 * hpm
			roof.hp = 1.6 * hpm
		"saw":
			roof_h = 1.1
			var teeth := 3
			var tw := (w + 0.4) / teeth
			for i in teeth:
				var pm := PrismMesh.new()
				pm.size = Vector3(tw, roof_h, d + 0.4)
				pm.left_to_right = 0.15
				var mi := MeshInstance3D.new()
				if i == 0:
					mi.name = "Mesh"
				mi.mesh = pm
				mi.position.x = -(w + 0.4) * 0.5 + tw * (i + 0.5)
				mi.material_override = Palette.mat(c)
				roof.add_child(mi)
				var g := MeshInstance3D.new()   # glazing on the steep face
				var gb := BoxMesh.new()
				gb.size = Vector3(0.06, roof_h * 0.7, d)
				g.mesh = gb
				g.position = Vector3(mi.position.x - tw * 0.5 + tw * 0.15 + 0.08, -roof_h * 0.1, 0)
				g.material_override = Palette.mat(Palette.WATER)
				g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				roof.add_child(g)
			var bs := BoxShape3D.new()
			bs.size = Vector3(w + 0.4, roof_h, d + 0.4)
			col.shape = bs
		_:
			var pm := PrismMesh.new()
			pm.size = Vector3(w + 0.6, roof_h, d + 0.6)
			pm.left_to_right = 0.5
			var mi := MeshInstance3D.new()
			mi.name = "Mesh"
			mi.mesh = pm
			mi.material_override = Palette.mat(c)
			roof.add_child(mi)
			col.shape = pm.create_convex_shape()
	roof.add_child(col)
	roof.position = Vector3(0, top + roof_h * 0.5, 0)
	b.register(roof)
	b.add_child(roof)
	return roof_h


## Parking structure: two open decks on six pillars, cars on the ground floor.
## No walls, so the Jenga rule is pillars only; collapses in one piece.
static func _parking(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.ASPHALT)
	var w := 8.0
	var d := 6.0
	var fh := 2.4
	var b := Building.new()
	b.position = lot
	b.half_extents = Vector2(w, d) * 0.5
	world.add_child(b)
	b.add_to_group("buildings")
	var c := Color("A9A58F")
	for f in 2:
		var yc := f * fh + fh * 0.5
		for sx in [-1, 0, 1]:
			for sz in [-1, 1]:
				var pil := _chunk(b, Chunk.Kind.PILLAR, f, Vector3(0.5, fh, 0.5),
					Vector3(sx * (w * 0.5 - 0.3), yc, sz * (d * 0.5 - 0.3)), c.darkened(0.15), 3.0, 1.0)
				if f == 0 and sx != 0:
					cover.add(lot + Vector3(sx * (w * 0.5 + 0.7), 0, sz * (d * 0.5 + 0.7)), pil)
		_chunk(b, Chunk.Kind.SLAB, f, Vector3(w, 0.35, d), Vector3(0, f * fh + fh + 0.17, 0), c, 7.0, 1.4)
		for sz: float in [-1.0, 1.0]:   # deck parapets
			_chunk(b, Chunk.Kind.DECOR, f, Vector3(w, 0.5, 0.15), Vector3(0, f * fh + fh + 0.6, sz * (d * 0.5 - 0.08)), c.darkened(0.1), 1.0, 0.5)
	stats["buildings"] = int(stats["buildings"]) + 1
	var cols: Array[Color] = [Color("3F6E91"), Color("C9503F"), Color("E8E2D6"), Color("E8A33A"), Color("3A3330")]
	for i in rng.randi_range(2, 4):
		var p := lot + Vector3(-2.6 + i * 1.7, 0.4, rng.randf_range(-1.2, 1.2))
		_prop(world, Vector3(1.4, 0.8, 3.2), p, cols[rng.randi() % cols.size()], 2.5, 0.7)
		# Every car is a small tank of fuel (2026-11-04): a hit on the deck chains
		# across it. No token — a parking structure would be a token mine.
		var tank := Barrel.create(Vector3(p.x, 0, p.z), 0.6)
		tank.label = "CAR"
		tank.pays_token = false
		world.add_child(tank)
		stats["barrels"] = int(stats["barrels"]) + 1
	for k in rng.randi_range(0, 1):
		var pos := lot + Vector3(rng.randf_range(-3.0, 3.0), 0, d * 0.5 + 1.3)
		world.add_child(Soldier.create(Soldier.Role.INFANTRY, pos))
		stats["soldiers"] = int(stats["soldiers"]) + 1


## Downtown plaza: paved, a few planters and benches, people milling.
static func _plaza(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
	for i in rng.randi_range(2, 3):
		var a := rng.randf() * TAU
		var p := lot + Vector3(cos(a), 0, sin(a)) * rng.randf_range(1.5, 3.4)
		var planter := _prop(world, Vector3(1.2, 0.5, 1.2), p + Vector3(0, 0.25, 0), Palette.SIDEWALK, 2.0, 0.8, false)
		cover.add(p + Vector3(-cos(a), 0, -sin(a)) * 0.9, planter)
		_tree(world, rng, fg, p)
	for k in rng.randi_range(0, 2):
		var pos := lot + Vector3(rng.randf_range(-3.5, 3.5), 0, rng.randf_range(-3.5, 3.5))
		world.add_child(Soldier.create(Soldier.Role.INFANTRY, pos))
		stats["soldiers"] = int(stats["soldiers"]) + 1


## Shipping-container yard: stacked boxes, every one a cover point.
static func _yard(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
	var cols: Array[Color] = [Color("3F6E91"), Color("C9503F"), Color("6E7462"), Color("E8A33A"), Color("56656D")]
	for i in rng.randi_range(3, 5):
		var p := lot + Vector3(rng.randf_range(-3.2, 3.2), 0, -3.0 + i * 1.5)
		var stack := 2 if rng.randf() < 0.4 else 1
		for k in stack:
			var box := _prop(world, Vector3(2.4, 1.1, 1.2), p + Vector3(0, 0.55 + k * 1.1, 0),
				cols[rng.randi() % cols.size()], 4.0, 1.2, false)
			if k == 0:
				cover.add(p + Vector3(0, 0, -0.95), box)
				cover.add(p + Vector3(0, 0, 0.95), box)


## Tank farm: two silos (jumbo barrels) behind a sandbag berm. Chains hard.
static func _tank_farm(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	fg.clear_fuel_rect(lot, Vector2(CELL, CELL) * 0.46, Palette.SIDEWALK)
	for sx: float in [-1.0, 1.0]:
		world.add_child(Barrel.create(lot + Vector3(sx * 2.2, 0, 0.6), 2.6))
		stats["barrels"] = int(stats["barrels"]) + 1
	for i in rng.randi_range(4, 5):
		var p := lot + Vector3(-3.0 + i * 1.5, 0.25, -3.6)
		var bag := _prop(world, Vector3(1.3, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false)
		cover.add(p + Vector3(0, -0.25, -0.8), bag)


static func _fence(world: Node3D, lot: Vector3, yard: float) -> void:
	var h := 0.7
	var seg := yard * 0.98
	for s in [-1.0, 1.0]:
		for half in [-1.0, 1.0]:
			_prop(world, Vector3(seg, h, 0.1), lot + Vector3(half * seg * 0.5, h * 0.5, s * yard), Palette.FENCE, 0.6, 0.4)
			_prop(world, Vector3(0.1, h, seg), lot + Vector3(s * yard, h * 0.5, half * seg * 0.5), Palette.FENCE, 0.6, 0.4)


static func _flag(world: Node3D, pos: Vector3) -> void:
	var pole := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.05
	cm.bottom_radius = 0.06
	cm.height = 3.2
	cm.radial_segments = 6
	pole.mesh = cm
	pole.material_override = Palette.mat(Palette.FENCE)
	pole.position = pos + Vector3(0, 1.6, 0)
	world.add_child(pole)
	var flag := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.1, 0.7, 0.04)
	flag.mesh = bm
	flag.material_override = Palette.mat(Palette.ARMY)
	flag.position = pos + Vector3(0.6, 2.8, 0)
	world.add_child(flag)


static func _hedge(world: Node3D, cover: CoverRegistry, lot: Vector3, yard: float) -> void:
	var h := 0.8
	var seg := yard * 0.98
	for s in [-1.0, 1.0]:
		for half in [-1.0, 1.0]:
			var a := _prop(world, Vector3(seg, h, 0.6), lot + Vector3(half * seg * 0.5, h * 0.5, s * yard), Palette.HEDGE, 1.0, 0.5)
			var b := _prop(world, Vector3(0.6, h, seg), lot + Vector3(s * yard, h * 0.5, half * seg * 0.5), Palette.HEDGE, 1.0, 0.5)
			# Inside face of each hedge segment.
			cover.add(lot + Vector3(half * seg * 0.5, 0, s * (yard - 0.9)), a)
			cover.add(lot + Vector3(s * (yard - 0.9), 0, half * seg * 0.5), b)


static func _tree(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, pos: Vector3) -> void:
	var c := Chunk.new()
	c.kind = Chunk.Kind.DECOR
	c.mass = 1.5
	c.hp = 0.6
	var pine := rng.randf() < 0.4
	var h := rng.randf_range(2.2, 3.6)
	var trunk := MeshInstance3D.new()
	trunk.name = "Trunk"
	var tm := CylinderMesh.new()
	tm.top_radius = 0.1
	tm.bottom_radius = 0.14
	tm.height = h * 0.45
	tm.radial_segments = 6
	trunk.mesh = tm
	trunk.position.y = h * 0.225
	trunk.material_override = Palette.mat(Palette.TRUNK)
	c.add_child(trunk)
	var canopy := MeshInstance3D.new()
	canopy.name = "Mesh"
	if pine:
		var cm := CylinderMesh.new()
		cm.top_radius = 0.0
		cm.bottom_radius = 0.9
		cm.height = h * 0.75
		cm.radial_segments = 7
		canopy.mesh = cm
		canopy.position.y = h * 0.45 + h * 0.375 - 0.2
	else:
		var sm := SphereMesh.new()
		var r := rng.randf_range(0.9, 1.3)
		sm.radius = r
		sm.height = r * 2.0
		sm.radial_segments = 10
		sm.rings = 5
		canopy.mesh = sm
		canopy.position.y = h * 0.45 + r * 0.8
	var autumn := rng.randf() < 0.25
	canopy.material_override = Palette.mat(Palette.pick(Palette.TREE_AUTUMN if autumn else Palette.TREE_GREEN, rng))
	c.add_child(canopy)
	var cs := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.35
	shape.height = h
	cs.shape = shape
	cs.position.y = h * 0.5
	c.add_child(cs)
	pos.y = fg.height_at(pos)
	c.position = pos
	c.add_to_group("trees")
	world.add_child(c)


static func _grove(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, lot: Vector3, n: int) -> void:
	for i in n:
		_tree(world, rng, fg, lot + Vector3(rng.randf_range(-4.0, 4.0), 0, rng.randf_range(-4.0, 4.0)))


static func _depot(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary, always_aa := false) -> void:
	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	var n := rng.randi_range(4, 6)
	for i in n:
		@warning_ignore("integer_division")
		var row := i / 3
		var col := i % 3
		world.add_child(Barrel.create(lot + Vector3((col - 1) * 0.95, 0, (row - 0.5) * 0.95)))
		stats["barrels"] = int(stats["barrels"]) + 1
	for i in 8:
		var a := i * TAU / 8.0
		var p := lot + Vector3(cos(a), 0.25, sin(a)) * 3.2
		var bag := _prop(world, Vector3(1.3, 0.5, 0.55), p, Palette.SANDBAG, 2.0, 0.9, false, -a)
		# Cover on the inside of the sandbag ring; the squad lives here.
		cover.add(lot + Vector3(cos(a), 0, sin(a)) * 2.4, bag)
	if always_aa or rng.randf() < 0.6:
		var ang := rng.randf() * TAU
		world.add_child(AaTurret.create(lot + Vector3(cos(ang), 0, sin(ang)) * 4.6))


static func _place_hvt(world: Node3D, _rng: RandomNumberGenerator, fg: FireGrid, stats: Dictionary, lot: Vector3, lz: Vector3, by_plane := false) -> void:
	if not by_plane:
		fg.terrain.flatten_rect(lz, Vector2(CELL, CELL) * 0.49)
	var compound: Building = null
	for n in world.get_tree().get_nodes_in_group("buildings"):
		var b := n as Building
		if b and b.position.distance_to(lot) < 0.5:
			compound = b
			break
	if compound == null:
		return
	# Debug tell only: the player is meant to find the compound with recon drones.
	if MARK_COMPOUND:
		for c in compound.chunks:
			if c.kind == Chunk.Kind.ROOF:
				var mi := c.get_node_or_null("Mesh") as MeshInstance3D
				if mi:
					mi.material_override = Palette.mat(Color("ECEBEE"))
	# Compound AA: one turret in a yard corner so drones can't flush the HVT for free.
	if _compound_aa:
		var cx := -1.0 if lot.x > 0.0 else 1.0
		var cz := -1.0 if lot.z > 0.0 else 1.0
		world.add_child(AaTurret.create(lot + Vector3(cx * 3.6, 0, cz * 3.6)))
	var pad: Helipad = PlaneStand.create_stand(lz, stats["airfield"] as Airfield) if by_plane else Helipad.create(lz)
	world.add_child(pad)
	var hvt := Hvt.create(lot, compound, pad)
	world.add_child(hvt)
	(stats["hvts"] as Array[Hvt]).append(hvt)
