class_name NightLights
extends Node
## Night lighting that costs no lights: window panes (group "windows", tagged
## by WorldGen._windows) swap to an unshaded warm material after dark, house
## by house, and go dark again when their wall is released, burning, or the
## building has collapsed — so destruction still reads at night. Owned by
## Main (survives map regeneration); re-applied after each generate.

const ON_BELOW := 0.5     # Main's `lit` hysteresis
const OFF_ABOVE := 0.72
const OCCUPANCY := 0.7    # fraction of panes that light at all
const STAGGER := 4.0      # seconds over which the suburb comes on

static var _lit_mat: StandardMaterial3D = null
static var _lit_mat_cool: StandardMaterial3D = null

var night := false
var _lit := 1.0

# Fire glow: a pool of GLOW_LIGHTS omni lights parked on the biggest fire
# clusters (burning tiles + burning chunks, binned at GLOW_BIN m), refreshed
# every GLOW_T s, flickering in between. Omni lights are capped at 8 per mesh
# on Mobile and the terrain is one mesh, so the pool stays small and leaves
# room for blast flashes.
const GLOW_LIGHTS := 4
const GLOW_BIN := 6.0
const GLOW_T := 0.6
var _glow: Array[OmniLight3D] = []
var _glow_target: Array[float] = []
var _glow_t := 0.0


func _ready() -> void:
	add_to_group("night_lights")
	for i in GLOW_LIGHTS:
		var l := OmniLight3D.new()
		l.light_color = Color(1.0, 0.55, 0.2)
		l.omni_range = 9.0
		l.omni_attenuation = 1.4
		l.light_energy = 0.0
		l.shadow_enabled = false
		l.visible = false
		get_parent().add_child.call_deferred(l)
		_glow.append(l)
		_glow_target.append(0.0)
var _sweep_t := 0.0
var _pending: Array[Dictionary] = []   # {"mi": MeshInstance3D, "t": float}


static func lit_mat(cool := false) -> StandardMaterial3D:
	if _lit_mat == null:
		_lit_mat = StandardMaterial3D.new()
		_lit_mat.albedo_color = Color(1.0, 0.86, 0.58)
		_lit_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_lit_mat_cool = StandardMaterial3D.new()
		_lit_mat_cool.albedo_color = Color(0.82, 0.92, 1.0)
		_lit_mat_cool.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return _lit_mat_cool if cool else _lit_mat


## Called by WorldGen for every pane. `cool` = office/curtain-wall glazing;
## `always` = street lamps and the like, never dark by occupancy.
static func tag_window(mi: MeshInstance3D, cool := false, always := false) -> void:
	mi.add_to_group("windows")
	mi.set_meta("cool", cool)
	mi.set_meta("occupied", always or randf() < OCCUPANCY)


func update(lit: float) -> void:
	_lit = lit
	if night and lit > OFF_ABOVE:
		set_night(false)
	elif not night and lit < ON_BELOW:
		set_night(true)


func set_night(on: bool) -> void:
	night = on
	_pending.clear()
	var per_wall: Dictionary = {}   # wall instance id → stagger delay
	for n in get_tree().get_nodes_in_group("windows"):
		var mi := n as MeshInstance3D
		if mi == null:
			continue
		if not on:
			mi.material_override = Palette.mat(Palette.GLASS)
			_touch(mi)
			continue
		if not bool(mi.get_meta("occupied", true)) or not _pane_ok(mi):
			continue
		var wall := mi.get_parent()
		var key := wall.get_instance_id() if wall else 0
		if not per_wall.has(key):
			per_wall[key] = randf() * STAGGER
		_pending.append({"mi": mi, "t": float(per_wall[key])})


func _process(dt: float) -> void:
	_glow_t -= dt
	if _glow_t <= 0.0:
		_glow_t = GLOW_T
		_place_glow()
	for i in _glow.size():
		var l := _glow[i]
		if not l.visible:
			continue
		var tgt := _glow_target[i] * (1.0 - _lit * 0.75) * randf_range(0.8, 1.15)
		l.light_energy = lerpf(l.light_energy, tgt, minf(dt * 9.0, 1.0))
	if not _pending.is_empty():
		var keep: Array[Dictionary] = []
		for p in _pending:
			var t: float = p["t"] - dt
			var mi: MeshInstance3D = p["mi"]
			if not is_instance_valid(mi):
				continue
			if t <= 0.0:
				if _pane_ok(mi):
					mi.material_override = lit_mat(bool(mi.get_meta("cool", false)))
					_touch(mi)
			else:
				keep.append({"mi": mi, "t": t})
		_pending = keep
	if not night:
		return
	_sweep_t -= dt
	if _sweep_t > 0.0:
		return
	_sweep_t = 0.5
	for n in get_tree().get_nodes_in_group("windows"):
		var mi := n as MeshInstance3D
		if mi and mi.material_override != Palette.mat(Palette.GLASS) and not _pane_ok(mi):
			mi.material_override = Palette.mat(Palette.GLASS)
			_touch(mi)


## A pane baked into its building's merged mesh is drawn from the bake, so the
## bake has to be rebuilt to show the new material (coalesced per frame).
static func _touch(mi: MeshInstance3D) -> void:
	var c := mi.get_parent() as Chunk
	if c and c.building:
		c.building.mark_dirty()


## A pane stays lit only while its wall is intact and its building standing.
static func _pane_ok(mi: MeshInstance3D) -> bool:
	var c := mi.get_parent() as Chunk
	if c == null:
		return false
	if c.released or c.burning:
		return false
	if c.building and c.building.is_collapsed:
		return false
	return true


## Bin every burning thing into GLOW_BIN cells and park the lights on the
## heaviest cells, brightness by how much is burning there.
func _place_glow() -> void:
	var fg := get_tree().get_first_node_in_group("fire_grid") as FireGrid
	if fg == null or not is_instance_valid(fg):
		for l in _glow:
			l.visible = false
		return
	var bins: Dictionary = {}   # Vector2i → [count, sum_pos]
	for k in fg.burning_set.keys():
		var c := fg._center_of(int(k))
		_bin(bins, c, 1.0)
	for n in get_tree().get_nodes_in_group("chunks"):
		var ch := n as Chunk
		if ch and ch.burning:
			_bin(bins, ch.global_position, 1.6)   # a burning wall is brighter than a tile of grass
	var ranked: Array[Vector2i] = []
	for key: Vector2i in bins.keys():
		ranked.append(key)
	ranked.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return float(bins[a][0]) > float(bins[b][0]))
	for i in _glow.size():
		var l := _glow[i]
		if i < ranked.size():
			var e: Array = bins[ranked[i]]
			var w := float(e[0])
			var p: Vector3 = (e[1] as Vector3) / w
			if not l.visible:
				l.global_position = p + Vector3(0, 2.2, 0)
				l.light_energy = 0.0
			else:
				l.global_position = l.global_position.lerp(p + Vector3(0, 2.2, 0), 0.5)
			l.visible = true
			_glow_target[i] = clampf(0.8 + w * 0.35, 0.8, 4.0)
		else:
			l.visible = false
			_glow_target[i] = 0.0


static func _bin(bins: Dictionary, p: Vector3, w: float) -> void:
	var key := Vector2i(int(floor(p.x / GLOW_BIN)), int(floor(p.z / GLOW_BIN)))
	if bins.has(key):
		var e: Array = bins[key]
		e[0] = float(e[0]) + w
		e[1] = (e[1] as Vector3) + p * w
	else:
		bins[key] = [w, p * w]
