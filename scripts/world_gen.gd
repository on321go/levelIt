class_name WorldGen
extends RefCounted
## Seeded suburb generator. Roads on a grid, 10 m lots, each lot rolls into a
## house (fractured into pillars/walls/slabs/roof), a grove, a fuel depot or a
## meadow. One house becomes the fire station and spawns the engineers.

const CELL := 10.0
const MARK_COMPOUND := false   # debug: paint the compound roof white (recon is the real tell now)
const ROAD_W := 4.0
const FLOOR_H := 2.6
const PILLAR := 0.45
const WALL_T := 0.3


static func generate(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, world_size: float, mission: Dictionary = {}) -> Dictionary:
	var hvt_count: int = mission.get("hvt_count", 1)
	var max_bases: int = mission.get("bases", 3)
	var max_depots: int = mission.get("depots", 3)
	var with_gunship: bool = mission.get("gunship", true)
	var with_tankers: bool = mission.get("tankers", false)
	var with_apc: bool = mission.get("apc", false)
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

	var road_xs: Array[float] = [0.0]
	var road_zs: Array[float] = [0.0]
	if rng.randf() < 0.7:
		road_xs.append(20.0 if rng.randf() < 0.5 else -20.0)
	if rng.randf() < 0.7:
		road_zs.append(20.0 if rng.randf() < 0.5 else -20.0)
	for rx in road_xs:
		_road(world, fg, Vector3(rx, 0, 0), Vector3(ROAD_W, 0, world_size), true)
	for rz in road_zs:
		_road(world, fg, Vector3(0, 0, rz), Vector3(world_size, 0, ROAD_W), false)
	var roads := RoadNet.new(road_xs, road_zs, minf(half - 6.0, 30.0))
	stats["roads"] = roads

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
	for cell in cells:
		var lot := _lot_center(Vector3(cell.x, 0, cell.y), road_xs, road_zs)
		var r := rng.randf()
		if r < 0.55:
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
	for lot in house_lots:
		if compounds.size() >= hvt_count or open_lots.size() <= lzs.size():
			break
		var ok := true
		for c2 in compounds:
			if lot.distance_to(c2) < CELL * 2.0:
				ok = false
		if not ok:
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
			_grove(world, rng, fg, lot, rng.randi_range(1, 3))
	for i in compounds.size():
		_place_hvt(world, rng, fg, stats, compounds[i], lzs[i])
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
		if lot in compounds or _nearest(lot, compounds).distance_to(lot) < CELL * 1.5:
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
	for h in hvts:
		var hp := h.compound.global_position
		var esc := Squad.create(world, cover, hp + Vector3(0, 0, 3.0), 4, hp)
		esc.escort_target = h
		stats["soldiers"] = int(stats["soldiers"]) + esc.members.size()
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
	var line: float = roads.xs[0]
	var tankers: Array[Vehicle] = []
	# Every tanker drives the same distance so the nose-to-tail spacing holds.
	var run := roads.reach * 2.0 - 6.0 - (n - 1) * 7.0
	for i in n:
		var park := Vector3(line, 0, -roads.reach + 3.0 + i * 7.0)
		var v := Vehicle.create(world, cover, park, roads, null, Vehicle.Kind.TANKER)
		v.patrol_dir = 1
		v.patrol_range = Vector2(run, run)
		v._t = 12.0
		tankers.append(v)
	for v in tankers:
		v.convoy = tankers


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


static func _road(world: Node3D, fg: FireGrid, center: Vector3, size: Vector3, along_z: bool) -> void:
	# Roads are painted onto the terrain (flattened), not a floating box, so a
	# strike on a road craters the road.
	var half := Vector2(size.x * 0.5, size.z * 0.5)
	fg.terrain.flatten_rect(center, half + Vector2(0.7, 0.7))
	fg.clear_fuel_rect(center, half + Vector2(0.7, 0.7), Palette.SIDEWALK)
	fg.terrain.paint_rect(center, half, Palette.ROAD)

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


static func _windows(wall: Chunk, size: Vector3, side: int, along_x: bool, with_door: bool) -> void:
	var length := size.x if along_x else size.z
	var n := maxi(1, int(length / 1.8))
	@warning_ignore("integer_division")
	var door_i := n / 2
	for i in n:
		var t := (i + 0.5) / float(n) - 0.5
		var is_door := with_door and i == door_i
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var s := Vector3(0.9, 2.0, 0.06) if is_door else Vector3(0.7, 0.9, 0.06)
		if not along_x:
			s = Vector3(s.z, s.y, s.x)
		bm.size = s
		mi.mesh = bm
		mi.material_override = Palette.mat(Palette.DOOR if is_door else Palette.GLASS)
		var y := (-size.y * 0.5 + 1.0) if is_door else 0.2
		var off := (size.z * 0.5 + 0.03) if along_x else (size.x * 0.5 + 0.03)
		mi.position = Vector3(t * length, y, side * off) if along_x else Vector3(side * off, y, t * length)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		wall.add_child(mi)


static func _house(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3,
		station: bool, stats: Dictionary) -> void:
	var w := rng.randf_range(4.6, 6.4)
	var d := rng.randf_range(3.8, 5.4)
	if rng.randf() < 0.5:
		var t := w
		w = d
		d = t
	var floors := 2 if rng.randf() < 0.3 else 1
	var wall_c: Color = Palette.pick(Palette.WALLS, rng)
	var roof_c: Color = Color("C9273A") if station else Palette.pick(Palette.ROOFS, rng)

	fg.terrain.flatten_rect(lot, Vector2(CELL, CELL) * 0.49)
	var b := Building.new()
	b.position = lot
	b.half_extents = Vector2(w, d) * 0.5
	world.add_child(b)
	b.add_to_group("buildings")

	for f in floors:
		var y0 := f * FLOOR_H
		var yc := y0 + FLOOR_H * 0.5
		for sx in [-1, 1]:
			for sz in [-1, 1]:
				var pil := _chunk(b, Chunk.Kind.PILLAR, f, Vector3(PILLAR, FLOOR_H, PILLAR),
					Vector3(sx * (w * 0.5 - PILLAR * 0.5), yc, sz * (d * 0.5 - PILLAR * 0.5)),
					wall_c.darkened(0.12), 3.0, 1.0)
				if f == 0:
					# Cover just outside each corner; dies with the pillar.
					cover.add(lot + Vector3(sx * (w * 0.5 + 0.7), 0, sz * (d * 0.5 + 0.7)), pil)
		for sz in [-1, 1]:
			var wsize := Vector3(w - 2 * PILLAR, FLOOR_H, WALL_T)
			var wall := _chunk(b, Chunk.Kind.WALL, f, wsize,
				Vector3(0, yc, sz * (d * 0.5 - WALL_T * 0.5)), wall_c, 2.0, 0.8)
			_windows(wall, wsize, sz, true, f == 0 and sz == 1)
		for sx in [-1, 1]:
			var wsize := Vector3(WALL_T, FLOOR_H, d - 2 * PILLAR)
			var wall := _chunk(b, Chunk.Kind.WALL, f, wsize,
				Vector3(sx * (w * 0.5 - WALL_T * 0.5), yc, 0), wall_c, 2.0, 0.8)
			_windows(wall, wsize, sx, false, false)
		_chunk(b, Chunk.Kind.SLAB, f, Vector3(w, 0.3, d), Vector3(0, y0 + FLOOR_H + 0.15, 0),
			wall_c.darkened(0.2), 5.0, 1.3)

	var roof_h := 1.5
	var roof := Chunk.new()
	roof.kind = Chunk.Kind.ROOF
	roof.floor_idx = floors - 1
	roof.mass = 4.0
	roof.hp = 1.0
	var pm := PrismMesh.new()
	pm.size = Vector3(w + 0.6, roof_h, d + 0.6)
	pm.left_to_right = 0.5
	var rmi := MeshInstance3D.new()
	rmi.name = "Mesh"
	rmi.mesh = pm
	rmi.material_override = Palette.mat(roof_c)
	roof.add_child(rmi)
	var rcs := CollisionShape3D.new()
	rcs.shape = pm.create_convex_shape()
	roof.add_child(rcs)
	roof.position = Vector3(0, floors * FLOOR_H + 0.3 + roof_h * 0.5, 0)
	b.register(roof)
	b.add_child(roof)
	_chunk(b, Chunk.Kind.DECOR, floors - 1, Vector3(0.5, 1.3, 0.5),
		Vector3(w * 0.25, floors * FLOOR_H + 0.3 + roof_h * 0.6 + 0.3, 0), Palette.TRUNK, 1.0, 0.5)
	stats["buildings"] = int(stats["buildings"]) + 1

	var yard := 4.6
	if rng.randf() < 0.7:
		_fence(world, lot, yard)
	else:
		_hedge(world, cover, lot, yard)
	for k in rng.randi_range(1, 2):
		var sx := -1.0 if rng.randf() < 0.5 else 1.0
		var sz := -1.0 if rng.randf() < 0.5 else 1.0
		_tree(world, rng, fg, lot + Vector3(sx * (yard - 0.9), 0, sz * (yard - 0.9)))

	var count := 4 if station else rng.randi_range(1, 2)
	for k in count:
		var side := -1.0 if rng.randf() < 0.5 else 1.0
		var pos := lot + Vector3(rng.randf_range(-w * 0.4, w * 0.4), 0, side * (d * 0.5 + 1.3))
		var s := Soldier.create(Soldier.Role.ENGINEER if station else Soldier.Role.INFANTRY, pos)
		world.add_child(s)
		stats["soldiers"] = int(stats["soldiers"]) + 1

	if rng.randf() < 0.22:
		var sx := -1.0 if rng.randf() < 0.5 else 1.0
		var base := lot + Vector3(sx * (w * 0.5 + 1.0), 0, -d * 0.5 + 0.6)
		for k in 2:
			world.add_child(Barrel.create(base + Vector3(0, 0, k * 0.95)))
			stats["barrels"] = int(stats["barrels"]) + 1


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


static func _depot(world: Node3D, rng: RandomNumberGenerator, fg: FireGrid, cover: CoverRegistry, lot: Vector3, stats: Dictionary) -> void:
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
	if rng.randf() < 0.6:
		var ang := rng.randf() * TAU
		world.add_child(AaTurret.create(lot + Vector3(cos(ang), 0, sin(ang)) * 4.6))


static func _place_hvt(world: Node3D, _rng: RandomNumberGenerator, fg: FireGrid, stats: Dictionary, lot: Vector3, lz: Vector3) -> void:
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
	var cx := -1.0 if lot.x > 0.0 else 1.0
	var cz := -1.0 if lot.z > 0.0 else 1.0
	world.add_child(AaTurret.create(lot + Vector3(cx * 3.6, 0, cz * 3.6)))
	var pad := Helipad.create(lz)
	world.add_child(pad)
	var hvt := Hvt.create(lot, compound, pad)
	world.add_child(hvt)
	(stats["hvts"] as Array[Hvt]).append(hvt)
