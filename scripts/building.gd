class_name Building
extends Node3D
## Jenga logic. Tracks ground-floor pillars; lose half of them (or all but one
## ground wall) and every remaining chunk is released into physics.

signal collapsed
signal damaged

var chunks: Array[Chunk] = []
var ground_pillars_total := 0
var ground_pillars := 0
var is_collapsed := false
var half_extents := Vector2(3, 3)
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
	c.building = self
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars_total += 1
		ground_pillars += 1


func notify_damage() -> void:
	if _damaged:
		return
	_damaged = true
	damaged.emit()


func on_chunk_lost(c: Chunk) -> void:
	chunks.erase(c)
	_pieces.erase(c)
	notify_damage()
	if is_collapsed:
		return
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars -= 1
		if ground_pillars * 2 <= ground_pillars_total:
			collapse()
	elif c.kind == Chunk.Kind.WALL and c.floor_idx == 0:
		var walls := 0
		for x in chunks:
			if x.kind == Chunk.Kind.WALL and x.floor_idx == 0:
				walls += 1
		if walls <= 1:
			collapse()


func collapse() -> void:
	if is_collapsed:
		return
	is_collapsed = true
	for c in chunks:
		if is_instance_valid(c):
			c.release(Vector3(randf_range(-1, 1), 0.2, randf_range(-1, 1)) * c.mass * 0.8)
	Game.add(500, true, global_position + Vector3(0, 3, 0))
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
