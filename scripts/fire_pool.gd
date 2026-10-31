class_name FirePool
extends Node3D
## Pooled flames for burning ground tiles, plus a factory for flames attached
## to chunks/barrels. Both are capped so a city-wide blaze can't drown a phone
## in particle systems.

const TILE_POOL := 48
const MAX_ATTACHED := 60

static var active_attached := 0
static var _mat: ParticleProcessMaterial = null
static var _draw: QuadMesh = null
static var _soft: GradientTexture2D = null


## Procedural soft round puff sprite shared by every particle system.
static func soft_sprite() -> GradientTexture2D:
	if _soft == null:
		_soft = GradientTexture2D.new()
		_soft.width = 64
		_soft.height = 64
		_soft.fill = GradientTexture2D.FILL_RADIAL
		_soft.fill_from = Vector2(0.5, 0.5)
		_soft.fill_to = Vector2(0.5, 0.0)
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		g.add_point(0.45, Color(1, 1, 1, 0.9))
		g.add_point(0.8, Color(1, 1, 1, 0.25))
		_soft.gradient = g
	return _soft

var _free: Array[GPUParticles3D] = []
var _used: Dictionary = {}


func _ready() -> void:
	add_to_group("fire_pool")
	for i in TILE_POOL:
		var p := FirePool.make_flame(1.0, false)
		p.emitting = false
		add_child(p)
		_free.append(p)


func claim(key: Variant, pos: Vector3) -> void:
	if _used.has(key) or _free.is_empty():
		return
	var p: GPUParticles3D = _free.pop_back()
	p.global_position = pos
	p.restart()
	p.emitting = true
	_used[key] = p


func release(key: Variant) -> void:
	if not _used.has(key):
		return
	var p: GPUParticles3D = _used[key]
	_used.erase(key)
	p.emitting = false
	_free.append(p)


static func make_flame(flame_scale: float = 1.0, counted := true) -> GPUParticles3D:
	if counted:
		if active_attached >= MAX_ATTACHED:
			return null
		active_attached += 1
	if _mat == null:
		_mat = ParticleProcessMaterial.new()
		_mat.direction = Vector3(0, 1, 0)
		_mat.spread = 12.0
		_mat.initial_velocity_min = 1.2
		_mat.initial_velocity_max = 2.2
		_mat.gravity = Vector3(0, 1.0, 0)
		_mat.scale_min = 0.5
		_mat.scale_max = 1.0
		_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		_mat.emission_sphere_radius = 0.35
		_mat.damping_min = 0.5
		_mat.damping_max = 1.0
		var grad := Gradient.new()
		grad.set_color(0, Color(1.0, 0.85, 0.3, 1.0))
		grad.set_color(1, Color(0.25, 0.22, 0.2, 0.0))
		grad.add_point(0.35, Color(1.0, 0.45, 0.12, 0.95))
		grad.add_point(0.7, Color(0.35, 0.3, 0.28, 0.5))
		var gt := GradientTexture1D.new()
		gt.gradient = grad
		_mat.color_ramp = gt
		var sc := Curve.new()
		sc.add_point(Vector2(0.0, 0.6))
		sc.add_point(Vector2(0.3, 1.0))
		sc.add_point(Vector2(1.0, 0.2))
		var ct := CurveTexture.new()
		ct.curve = sc
		_mat.scale_curve = ct
		_draw = QuadMesh.new()
		_draw.size = Vector2(0.9, 0.9)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.vertex_color_use_as_albedo = true
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.disable_receive_shadows = true
		m.albedo_texture = soft_sprite()
		_draw.material = m
	var p := GPUParticles3D.new()
	p.amount = 22
	p.lifetime = 1.0
	p.local_coords = true
	p.process_material = _mat
	p.draw_pass_1 = _draw
	p.scale = Vector3.ONE * flame_scale
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if counted:
		p.tree_exited.connect(_on_attached_gone)
	return p


static func _on_attached_gone() -> void:
	active_attached -= 1
