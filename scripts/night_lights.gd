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


func _ready() -> void:
	add_to_group("night_lights")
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
			continue
		if not bool(mi.get_meta("occupied", true)) or not _pane_ok(mi):
			continue
		var wall := mi.get_parent()
		var key := wall.get_instance_id() if wall else 0
		if not per_wall.has(key):
			per_wall[key] = randf() * STAGGER
		_pending.append({"mi": mi, "t": float(per_wall[key])})


func _process(dt: float) -> void:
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
