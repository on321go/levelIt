class_name Terrain
extends Node3D
## Vertex-coloured heightmap ground. One ArrayMesh with 4 unique vertices per
## quad (so colour and normal stay flat per facet) plus a HeightMapShape3D
## collider, both rebuilt from `heights`. Heights sit at SUB× the fire-tile
## resolution; colours are per quad. FireGrid owns one of these and paints it;
## blasts dig craters into it. Edits mark quads dirty and are flushed once per
## frame (mesh re-upload + collider map_data swap).

const SUB := 2                # height samples per fire tile edge
const FLOOR := -1.9           # deepest any vertex goes (outer plane sits just below)
const EDGE_DROP := -2.0       # terrain ramps down to this at the outer edge
const DIP := 0.06             # base undulation inside the play area (dips only; flat facets make more read as noise)

var tiles := 0                # fire tiles per side
var tile := 1.5
var qn := 0                   # quads per side
var nv := 0                   # height samples per side
var q := 0.75                 # quad size (m)
var origin := Vector3.ZERO    # world position of height sample (0, 0)
var play_half := 42.0         # flat-ish play area; beyond it the ground ramps down

var heights := PackedFloat32Array()
var base := PackedFloat32Array()   # height before any crater, for depth caps
var locked := PackedByteArray()    # 1 = flattened (lot/road): craters may dig here but never raise a rim
var _qcol := PackedColorArray()
var _verts := PackedVector3Array()
var _norms := PackedVector3Array()
var _cols := PackedColorArray()
var _idx := PackedInt32Array()
var body: StaticBody3D = null   # exclude from blast queries: a sphere vs heightfield returns one hit per triangle
var _mesh: ArrayMesh
var _shape: HeightMapShape3D
var _dirty: Dictionary = {}
var _dirty_all := false
var _shape_dirty := false


func setup(n: int, t: float, rng: RandomNumberGenerator, play: float) -> void:
	tiles = n
	tile = t
	play_half = play
	qn = n * SUB
	nv = qn + 1
	q = t / float(SUB)
	origin = Vector3(-qn * q * 0.5, 0.0, -qn * q * 0.5)
	heights.resize(nv * nv)
	base.resize(nv * nv)
	locked.resize(nv * nv)
	locked.fill(0)
	_qcol.resize(qn * qn)
	_qcol.fill(Palette.GRASS)

	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 0.025
	var bumps := FastNoiseLite.new()
	bumps.seed = rng.randi()
	bumps.frequency = 0.09
	var edge := qn * q * 0.5
	for hz in nv:
		for hx in nv:
			var wx := origin.x + hx * q
			var wz := origin.z + hz * q
			var m := maxf(absf(wx), absf(wz))
			var h := -DIP * clampf(noise.get_noise_2d(wx, wz) * 0.5 + 0.5, 0.0, 1.0)
			# Outside the play area: bigger rolling bumps, then a ramp down to the outer plane.
			var fb := smoothstep(play_half - 2.0, play_half + 3.0, m)
			h += bumps.get_noise_2d(wx, wz) * 0.25 * fb
			h = lerpf(h, EDGE_DROP, smoothstep(play_half, edge, m))
			heights[hz * nv + hx] = h
	base = heights.duplicate()


## Builds mesh + collider from the current heights/colours. Call once after
## the owner has painted its base colours.
func build() -> void:
	var count := qn * qn
	_verts.resize(count * 4)
	_norms.resize(count * 4)
	_cols.resize(count * 4)
	_idx.resize(count * 6)
	for qi in count:
		var v := qi * 4
		var ii := qi * 6
		# Godot front faces wind clockwise (seen from above here: a, d, c / a, b, d).
		_idx[ii] = v
		_idx[ii + 1] = v + 3
		_idx[ii + 2] = v + 2
		_idx[ii + 3] = v
		_idx[ii + 4] = v + 1
		_idx[ii + 5] = v + 3
		_write_quad(qi)

	_mesh = ArrayMesh.new()
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = _mesh
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true  # palette colours are sRGB; without this the ground washes out
	m.roughness = 1.0
	m.metallic_specular = 0.0
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

	body = StaticBody3D.new()
	body.name = "Body"
	var cs := CollisionShape3D.new()
	_shape = HeightMapShape3D.new()
	_shape.map_width = _shape_n()
	_shape.map_depth = _shape_n()
	_shape.map_data = _shape_data()
	cs.shape = _shape
	# Height map cells are 1 unit; scale to quad size. The shape is centred on
	# its node, so shift it to put sample (0, 0) on `origin` (padding included).
	cs.scale = Vector3(q, 1.0, q)
	var c := (_shape_n() - 1) * 0.5 * q
	cs.position = Vector3(origin.x + c, 0.0, origin.z + c)
	body.add_child(cs)
	add_child(body)
	_dirty.clear()
	_upload()


func _process(_dt: float) -> void:
	if _dirty_all or not _dirty.is_empty() or _shape_dirty:
		flush()


func flush() -> void:
	if _mesh == null:
		return
	if _dirty_all:
		for qi in qn * qn:
			_write_quad(qi)
	else:
		for qi: int in _dirty:
			_write_quad(qi)
	if _dirty_all or not _dirty.is_empty():
		_upload()
	if _shape_dirty and _shape:
		_shape.map_data = _shape_data()
	_dirty.clear()
	_dirty_all = false
	_shape_dirty = false


## Jolt wants an even sample count; nv is odd (quads + 1), so the collider
## gets one duplicated row and column of padding.
func _shape_n() -> int:
	return nv + (nv % 2)


func _shape_data() -> PackedFloat32Array:
	var w := _shape_n()
	if w == nv:
		return heights
	var out := PackedFloat32Array()
	for hz in nv:
		var row := heights.slice(hz * nv, hz * nv + nv)
		row.append(row[nv - 1])
		out.append_array(row)
	out.append_array(out.slice((nv - 1) * w, nv * w))
	return out


func _upload() -> void:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _verts
	arrays[Mesh.ARRAY_NORMAL] = _norms
	arrays[Mesh.ARRAY_COLOR] = _cols
	arrays[Mesh.ARRAY_INDEX] = _idx
	_mesh.clear_surfaces()
	_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


func _write_quad(qi: int) -> void:
	var qx := qi % qn
	@warning_ignore("integer_division")
	var qz := qi / qn
	var i00 := qz * nv + qx
	var x0 := origin.x + qx * q
	var z0 := origin.z + qz * q
	var a := Vector3(x0, heights[i00], z0)
	var b := Vector3(x0 + q, heights[i00 + 1], z0)
	var c := Vector3(x0, heights[i00 + nv], z0 + q)
	var d := Vector3(x0 + q, heights[i00 + nv + 1], z0 + q)
	var n := (c - b).cross(d - a).normalized()
	var v := qi * 4
	_verts[v] = a
	_verts[v + 1] = b
	_verts[v + 2] = c
	_verts[v + 3] = d
	var col := _qcol[qi]
	for k in 4:
		_norms[v + k] = n
		_cols[v + k] = col


# ---------------------------------------------------------------- queries

func height_at(p: Vector3) -> float:
	var fx := (p.x - origin.x) / q
	var fz := (p.z - origin.z) / q
	var hx := clampi(int(floor(fx)), 0, nv - 2)
	var hz := clampi(int(floor(fz)), 0, nv - 2)
	var tx := clampf(fx - hx, 0.0, 1.0)
	var tz := clampf(fz - hz, 0.0, 1.0)
	var i := hz * nv + hx
	var h0 := lerpf(heights[i], heights[i + 1], tx)
	var h1 := lerpf(heights[i + nv], heights[i + nv + 1], tx)
	return lerpf(h0, h1, tz)


func _quad_index_at(p: Vector3) -> int:
	var qx := int(floor((p.x - origin.x) / q))
	var qz := int(floor((p.z - origin.z) / q))
	if qx < 0 or qz < 0 or qx >= qn or qz >= qn:
		return -1
	return qz * qn + qx


func _mark_vertex(hx: int, hz: int) -> void:
	# A height sample touches up to four quads.
	for dz in [-1, 0]:
		var qz: int = hz + dz
		if qz < 0 or qz >= qn:
			continue
		for dx in [-1, 0]:
			var qx: int = hx + dx
			if qx < 0 or qx >= qn:
				continue
			_dirty[qz * qn + qx] = true


# ---------------------------------------------------------------- painting

## Colour the SUB×SUB quads under fire tile (tx, tz).
func set_tile_color(tx: int, tz: int, c: Color) -> void:
	for dz in SUB:
		var qz := tz * SUB + dz
		for dx in SUB:
			var qi := qz * qn + tx * SUB + dx
			_qcol[qi] = c
			_dirty[qi] = true


## Colour every quad whose centre lies in the axis-aligned rect.
func paint_rect(center: Vector3, half: Vector2, c: Color) -> void:
	var qx0 := clampi(int(floor((center.x - half.x - origin.x) / q)), 0, qn - 1)
	var qx1 := clampi(int(floor((center.x + half.x - origin.x) / q)), 0, qn - 1)
	var qz0 := clampi(int(floor((center.z - half.y - origin.z) / q)), 0, qn - 1)
	var qz1 := clampi(int(floor((center.z + half.y - origin.z) / q)), 0, qn - 1)
	for qz in range(qz0, qz1 + 1):
		var cz := origin.z + (qz + 0.5) * q
		if absf(cz - center.z) > half.y:
			continue
		for qx in range(qx0, qx1 + 1):
			var cx := origin.x + (qx + 0.5) * q
			if absf(cx - center.x) > half.x:
				continue
			var qi := qz * qn + qx
			_qcol[qi] = c
			_dirty[qi] = true


## Set every height sample within the rect to `h` (lots, roads, the LZ) and
## lock it so craters there stay rimless.
func flatten_rect(center: Vector3, half: Vector2, h: float = 0.0) -> void:
	var hx0 := clampi(int(ceil((center.x - half.x - origin.x) / q)), 0, nv - 1)
	var hx1 := clampi(int(floor((center.x + half.x - origin.x) / q)), 0, nv - 1)
	var hz0 := clampi(int(ceil((center.z - half.y - origin.z) / q)), 0, nv - 1)
	var hz1 := clampi(int(floor((center.z + half.y - origin.z) / q)), 0, nv - 1)
	for hz in range(hz0, hz1 + 1):
		for hx in range(hx0, hx1 + 1):
			var i := hz * nv + hx
			heights[i] = h
			base[i] = h
			locked[i] = 1
			_mark_vertex(hx, hz)
	_shape_dirty = true


## Dig a bowl of `depth` and radius `r` with a raised rim of `rim_h`, and
## paint the ground dirt/char by distance. Repeated hits deepen up to a cap.
func crater(pos: Vector3, r: float, depth: float, rim_h: float) -> void:
	var reach := r * 1.35
	var hx0 := clampi(int(floor((pos.x - reach - origin.x) / q)), 0, nv - 1)
	var hx1 := clampi(int(ceil((pos.x + reach - origin.x) / q)), 0, nv - 1)
	var hz0 := clampi(int(floor((pos.z - reach - origin.z) / q)), 0, nv - 1)
	var hz1 := clampi(int(ceil((pos.z + reach - origin.z) / q)), 0, nv - 1)
	var scuff := depth < 0.3
	for hz in range(hz0, hz1 + 1):
		var wz := origin.z + hz * q
		for hx in range(hx0, hx1 + 1):
			var wx := origin.x + hx * q
			var d := Vector2(wx - pos.x, wz - pos.z).length() / r
			if d > 1.35:
				continue
			var i := hz * nv + hx
			var bowl := 0.0
			if d < 1.0:
				var s := 1.0 - d * d
				bowl = depth * s * s
			var rim := 0.0
			# No rim on flattened ground: a raised rim under a frozen chunk wedges it
			# in the heightfield when it's released, and the building never falls.
			if rim_h > 0.0 and d > 0.6 and locked[i] == 0:
				var e := (d - 1.0) / 0.2
				rim = rim_h * exp(-e * e)
			var h := heights[i] - bowl + rim
			# Never undo an earlier, bigger crater; cap how deep repeat hits go.
			var lo := minf(heights[i], base[i] - depth * 1.6)
			var hi := maxf(heights[i], base[i] + (0.0 if locked[i] == 1 else rim_h * 1.4))
			heights[i] = maxf(clampf(h, lo, hi), FLOOR)
			_mark_vertex(hx, hz)
	_shape_dirty = true

	# Colour: char in the bowl, dirt on the rim, blended out past it.
	var qx0 := clampi(int(floor((pos.x - reach - origin.x) / q)), 0, qn - 1)
	var qx1 := clampi(int(floor((pos.x + reach - origin.x) / q)), 0, qn - 1)
	var qz0 := clampi(int(floor((pos.z - reach - origin.z) / q)), 0, qn - 1)
	var qz1 := clampi(int(floor((pos.z + reach - origin.z) / q)), 0, qn - 1)
	var char_c := Palette.CHAR.lerp(Palette.DIRT, 0.3)
	for qz in range(qz0, qz1 + 1):
		var cz := origin.z + (qz + 0.5) * q
		for qx in range(qx0, qx1 + 1):
			var cx := origin.x + (qx + 0.5) * q
			var d := Vector2(cx - pos.x, cz - pos.z).length() / r
			if d > 1.3:
				continue
			var qi := qz * qn + qx
			var cur := _qcol[qi]
			var c: Color
			if scuff:
				c = cur.lerp(Palette.SCORCH, clampf(0.65 * (1.1 - d), 0.0, 0.65))
			elif d < 0.5:
				c = char_c
			elif d < 0.85:
				c = char_c.lerp(Palette.DIRT, (d - 0.5) / 0.35).darkened(0.08)
			else:
				c = cur.lerp(Palette.DIRT, clampf((1.3 - d) / 0.45, 0.0, 1.0))
			_qcol[qi] = c
			_dirty[qi] = true
