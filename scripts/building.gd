class_name Building
extends Node3D
## Jenga logic. Tracks ground-floor pillars; lose half of them (or all but one
## ground wall) and every remaining chunk is released into physics.

signal collapsed
signal damaged
signal sheared(from_floor: int, value: int)   # the floors from `from_floor` up came off

const TOPPLE_V := 11.0        # lateral speed of the top of a tall building as it goes (m/s)
const TALL_FLOORS := 3        # from here up a building topples and its debris hurts neighbours

var chunks: Array[Chunk] = []
var chunks_total := 0
var ground_pillars_total := 0
var ground_pillars := 0
var is_collapsed := false
var half_extents := Vector2(3, 3)
var floors := 1               # set by WorldGen._structure
var tall := false             # floors >= TALL_FLOORS (WorldGen sets it)
var by_debris := false        # this collapse was caused by another building's falling pieces
var by_fire := false          # ...or by a piece burning through: the fire reaches the gas main
var floors_standing := 1      # after a shear, how many floors are left
var boiler: Barrel = null     # hidden fuel in the ground floor; the collapse lights it (towers/offices)
var _floor_n: Dictionary = {}       # floor → structural chunks standing (pillars, walls, slab)
var _floor_total: Dictionary = {}   # floor → built
var _damaged := false

# Merged mesh (perf): every frozen chunk's geometry is baked into one
# vertex-coloured ArrayMesh on this node (surface 0 shaded; surface 1 the
# unshaded night-lit panes, when any). The chunks' own MeshInstances stay hidden
# until a chunk is released or ignited; then that chunk shows itself and the
# bake is rebuilt without it on the next frame (one rebuild per frame however
# many chunks drop at once). Pieces are cached in building-local space, already
# de-indexed, so a rebuild is pure array concatenation. One draw call per
# standing building instead of one per box.
static var merge_enabled := true   # dev toggle (☰ → MERGE) for the on-device A/B
static var _bake_mats: Array[StandardMaterial3D] = [null, null]
var baked := false
var _baked: MeshInstance3D = null
var _pieces: Dictionary = {}   # Chunk → Array[Dictionary] {"v","n": PackedVector3Array, "mi": MeshInstance3D}
var _bake_dirty := false


func _ready() -> void:
	set_process(false)


func register(c: Chunk) -> void:
	chunks.append(c)
	chunks_total += 1
	c.building = self
	if c.kind != Chunk.Kind.DECOR:
		_floor_n[c.floor_idx] = int(_floor_n.get(c.floor_idx, 0)) + 1
		_floor_total[c.floor_idx] = int(_floor_total.get(c.floor_idx, 0)) + 1
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars_total += 1
		ground_pillars += 1


func notify_damage() -> void:
	if _damaged:
		return
	_damaged = true
	damaged.emit()


## `from` is where the hit came from (the collapse leans away from it);
## `debris` = the piece was shattered by another building's falling chunk.
func on_chunk_lost(c: Chunk, from: Vector3 = Vector3.INF, debris := false, fire := false) -> void:
	chunks.erase(c)
	_pieces.erase(c)
	notify_damage()
	if is_collapsed:
		return
	if c.kind != Chunk.Kind.DECOR:
		_floor_n[c.floor_idx] = int(_floor_n.get(c.floor_idx, 0)) - 1
	if fire:
		by_fire = true   # whatever drops it now, the fire got there first
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars -= 1
		if ground_pillars * 2 <= ground_pillars_total:
			collapse(from, debris)
			return
	elif c.floor_idx > 0 and c.kind != Chunk.Kind.DECOR:
		# Upper floor: lose a third of its structure (pillars, walls, slab) and
		# everything above shears off (2026-11-04). A roof hit on a tower takes
		# its top; a neighbour's debris chewing floor 4 drops floors 4+ as new debris.
		var f := c.floor_idx
		if int(_floor_n.get(f, 0)) * 3 <= int(_floor_total.get(f, 0)) * 2 and f < floors_standing:   # a third of the floor gone
			shear(f, from, debris)
			return
	elif c.kind == Chunk.Kind.WALL and c.floor_idx == 0:
		var walls := 0
		for x in chunks:
			if x.kind == Chunk.Kind.WALL and x.floor_idx == 0:
				walls += 1
		if walls <= 1:
			collapse(from, debris)
			return
	# A building that has lost half of itself (any floors) goes too — this is
	# what lets a toppling tower take the next one with it: its debris chews the
	# neighbour's upper floors, which the ground-floor rules never see.
	if chunks.size() * 2 <= chunks_total:
		collapse(from, debris)


## Score: 500 for anything, plus a height bonus that makes the tallest tower
## the prize (2026-11-04, Downtown: 200 × (floors − 1)²).
func collapse_value() -> int:
	return 500 + 200 * (floors - 1) * (floors - 1)


## Lean away from `from` (random if unknown); zero for low buildings.
func _lean(from: Vector3) -> Vector3:
	if not tall:
		return Vector3.ZERO
	var lean := Vector3.ZERO
	if from != Vector3.INF:
		lean = global_position - from
		lean.y = 0.0
	if lean.length() < 0.3:
		var a := randf() * TAU
		lean = Vector3(cos(a), 0, sin(a))
	return lean.normalized()


## Drop the floors from `f` up. What's left stands (and can shear again lower
## down, or collapse); the half-rule re-baselines on the remainder.
func shear(f: int, from: Vector3 = Vector3.INF, debris := false) -> void:
	if is_collapsed or f <= 0 or f >= floors_standing:
		return
	var lean := _lean(from)
	var top := 1.0
	var going: Array[Chunk] = []
	for c in chunks:
		if is_instance_valid(c) and c.floor_idx >= f:
			going.append(c)
			top = maxf(top, c.position.y)
	var base := f * (top / maxf(float(floors_standing), 1.0))
	for c in going:
		var imp := Vector3(randf_range(-1, 1), 0.3, randf_range(-1, 1)) * c.mass * 0.8
		imp += lean * TOPPLE_V * clampf((c.position.y - base) / maxf(top - base, 1.0), 0.15, 1.0) * c.mass
		c.release(imp)
		chunks.erase(c)
		_pieces.erase(c)
		c.building = null
	var value := int(collapse_value() * float(floors_standing - f) / float(floors))
	floors_standing = f
	chunks_total = chunks.size()
	_bake_dirty = true
	set_process(true)
	Game.add(value, true, global_position + Vector3(0, top, 0))
	Sfx.play("rumble", -4.0)
	sheared.emit(f, value)


func collapse(from: Vector3 = Vector3.INF, debris := false) -> void:
	if is_collapsed:
		return
	is_collapsed = true
	by_debris = debris
	# Tall buildings topple: the top gets a lateral velocity away from the hit
	# (random if unknown), scaled by height, so it falls like a tree into the
	# street — and, with debris damage, into the neighbour.
	var lean := _lean(from)
	var height := 1.0
	if tall:
		for c in chunks:
			if is_instance_valid(c):
				height = maxf(height, c.position.y)
	for c in chunks:
		if is_instance_valid(c):
			var imp := Vector3(randf_range(-1, 1), 0.2, randf_range(-1, 1)) * c.mass * 0.8
			if tall:
				imp += lean * TOPPLE_V * clampf(c.position.y / height, 0.45, 1.0) * c.mass   # the whole upper body goes sideways, not just the top
			c.release(imp)
	if boiler and is_instance_valid(boiler):
		boiler.light(0.8 + randf() * 0.6)   # the boom under the rubble
	# A sheared tower already paid for the floors it lost.
	Game.add(int(collapse_value() * float(floors_standing) / float(floors)), true, global_position + Vector3(0, 3, 0))
	Sfx.play("rumble", -2.0)
	collapsed.emit()


# ---------------------------------------------------------------- merged mesh

static func bake_mat(unshaded: bool) -> StandardMaterial3D:
	var i := 1 if unshaded else 0
	if _bake_mats[i] == null:
		var m := StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true   # palette colours are sRGB (same as the terrain)
		m.roughness = 1.0
		m.metallic_specular = 0.0
		if unshaded:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_bake_mats[i] = m
	return _bake_mats[i]


## Call once the structure is complete (WorldGen does, at the end of generate).
func bake() -> void:
	_pieces.clear()
	for c in chunks:
		if not is_instance_valid(c) or c.released or c.burning:
			continue
		var list: Array[Dictionary] = []
		_collect(c, c, c.transform, list)
		_pieces[c] = list
		c.visible = false
	if _baked == null:
		_baked = MeshInstance3D.new()
		_baked.name = "Baked"
		_baked.mesh = ArrayMesh.new()
		add_child(_baked)
	baked = true
	_rebake()


## A chunk that is released or ignited draws itself again from here on.
func show_chunk(c: Chunk) -> void:
	if not baked or c.visible:
		return
	c.visible = true
	mark_dirty()


## Something a baked piece reads at rebuild time changed (a pane's material).
func mark_dirty() -> void:
	if not baked or _bake_dirty:
		return
	_bake_dirty = true
	set_process(true)


func _process(_dt: float) -> void:
	set_process(false)
	if _bake_dirty:
		_rebake()


func _collect(n: Node, c: Chunk, xf: Transform3D, out: Array[Dictionary]) -> void:
	var mi := n as MeshInstance3D
	if mi and mi.mesh and mi.mesh.get_surface_count() > 0:
		var arrays := mi.mesh.surface_get_arrays(0)
		var sv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var sn: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		if sn.size() != sv.size():
			sn.resize(sv.size())
			sn.fill(Vector3.UP)
		var si: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var v := PackedVector3Array()
		var nn := PackedVector3Array()
		if si.is_empty():
			v = sv
			nn = sn
		else:
			v.resize(si.size())
			nn.resize(si.size())
			for k in si.size():
				v[k] = sv[si[k]]
				nn[k] = sn[si[k]]
		# Rotation + translation only (nothing is scaled while frozen), so the
		# basis carries normals as-is.
		out.append({"v": xf * v, "n": Transform3D(xf.basis, Vector3.ZERO) * nn, "mi": mi})
	for ch in n.get_children():
		var n3 := ch as Node3D
		if n3 == null or n3 is GPUParticles3D:
			continue
		_collect(n3, c, xf * n3.transform, out)


func _rebake() -> void:
	_bake_dirty = false
	if _baked == null:
		return
	var am := _baked.mesh as ArrayMesh
	am.clear_surfaces()
	var v: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	var n: Array[PackedVector3Array] = [PackedVector3Array(), PackedVector3Array()]
	var col: Array[PackedColorArray] = [PackedColorArray(), PackedColorArray()]
	for c in chunks:
		if not is_instance_valid(c) or c.visible or not _pieces.has(c):
			continue
		var list: Array[Dictionary] = _pieces[c]
		for p in list:
			var mi: MeshInstance3D = p["mi"]
			if not is_instance_valid(mi):
				continue
			var m := mi.material_override as StandardMaterial3D
			if m == null:
				m = mi.mesh.surface_get_material(0) as StandardMaterial3D
			var tint := m.albedo_color if m else Color.WHITE
			var s := 1 if (m and m.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED) else 0
			var pv: PackedVector3Array = p["v"]
			v[s].append_array(pv)
			n[s].append_array(p["n"])
			var pc := PackedColorArray()
			pc.resize(pv.size())
			pc.fill(tint)
			col[s].append_array(pc)
	for s in 2:
		if v[s].is_empty():
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = v[s]
		arrays[Mesh.ARRAY_NORMAL] = n[s]
		arrays[Mesh.ARRAY_COLOR] = col[s]
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		am.surface_set_material(am.get_surface_count() - 1, bake_mat(s == 1))
	_baked.visible = am.get_surface_count() > 0


## Debug/smoke: how many chunks are currently drawn by the bake.
func baked_count() -> int:
	var k := 0
	for c in chunks:
		if is_instance_valid(c) and not c.visible:
			k += 1
	return k
