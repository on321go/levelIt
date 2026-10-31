class_name Barrel
extends RigidBody3D
## Fuel barrel. Blast damage or a burning tile lights the fuse; detonation is
## handed to Main (which owns `explode`) so barrels chain into each other.

signal detonated(pos: Vector3, radius: float, power: float)

var fuse := -1.0
var _blown := false
var _check_t := 0.0
var _fire_grid: FireGrid = null


static func create(pos: Vector3) -> Barrel:
	var b := Barrel.new()
	b.mass = 2.0
	var col := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = 0.42
	cs.height = 1.0
	col.shape = cs
	b.add_child(col)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.42
	cm.bottom_radius = 0.42
	cm.height = 1.0
	cm.radial_segments = 14
	mi.mesh = cm
	mi.material_override = Palette.mat(Palette.BARREL)
	b.add_child(mi)
	var band := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.44
	bm.bottom_radius = 0.44
	bm.height = 0.12
	bm.radial_segments = 14
	band.mesh = bm
	band.material_override = Palette.mat(Palette.BARREL_BAND)
	band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.add_child(band)
	b.position = pos + Vector3(0, 0.5, 0)
	return b


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	add_to_group("barrels")
	_check_t = randf() * 0.5


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func light(delay: float) -> void:
	if _blown or fuse >= 0.0:
		return
	fuse = delay
	Sfx.play("fuse", -10.0)
	var f := FirePool.make_flame(0.6)
	if f:
		add_child(f)
		f.position.y = 0.6


func hit() -> void:
	light(randf_range(0.15, 0.5))


func _physics_process(dt: float) -> void:
	if _blown:
		return
	if fuse >= 0.0:
		fuse -= dt
		if fuse <= 0.0:
			_detonate()
		return
	_check_t -= dt
	if _check_t <= 0.0:
		_check_t = 0.5
		var g := _grid()
		if g and g.is_burning_at(global_position):
			light(1.5)


func _detonate() -> void:
	_blown = true
	Game.add(300, true, global_position)
	detonated.emit(global_position, 5.5, 1.5)
	queue_free()
