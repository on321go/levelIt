class_name ExplosionFX
extends Node3D
## One-shot blast visuals: smoke/fire burst, a flash light, and a scorch disc
## that stays on the ground for a while.

static var _mat: ParticleProcessMaterial = null
static var _draw: QuadMesh = null


static func spawn(parent: Node, pos: Vector3, radius: float) -> void:
	var fx := ExplosionFX.new()
	parent.add_child(fx)
	fx.global_position = pos
	fx._build(radius)


func _build(radius: float) -> void:
	if _mat == null:
		_mat = ParticleProcessMaterial.new()
		_mat.direction = Vector3(0, 1, 0)
		_mat.spread = 180.0
		_mat.initial_velocity_min = 2.0
		_mat.initial_velocity_max = 5.5
		_mat.gravity = Vector3(0, 1.2, 0)
		_mat.damping_min = 2.0
		_mat.damping_max = 3.5
		_mat.scale_min = 0.8
		_mat.scale_max = 1.6
		_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		_mat.emission_sphere_radius = 0.6
		var grad := Gradient.new()
		grad.set_color(0, Color(1.0, 0.9, 0.5, 1.0))
		grad.set_color(1, Color(0.3, 0.28, 0.27, 0.0))
		grad.add_point(0.15, Color(1.0, 0.5, 0.15, 1.0))
		grad.add_point(0.45, Color(0.35, 0.32, 0.3, 0.85))
		var gt := GradientTexture1D.new()
		gt.gradient = grad
		_mat.color_ramp = gt
		var sc := Curve.new()
		sc.add_point(Vector2(0.0, 0.4))
		sc.add_point(Vector2(0.4, 1.0))
		sc.add_point(Vector2(1.0, 1.3))
		var ct := CurveTexture.new()
		ct.curve = sc
		_mat.scale_curve = ct
		_draw = QuadMesh.new()
		_draw.size = Vector2(1.0, 1.0)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.vertex_color_use_as_albedo = true
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.disable_receive_shadows = true
		_draw.material = m

	var p := GPUParticles3D.new()
	p.amount = int(clampf(radius * 9.0, 20.0, 70.0))
	p.lifetime = 1.8
	p.one_shot = true
	p.explosiveness = 0.95
	p.local_coords = true
	p.process_material = _mat
	p.draw_pass_1 = _draw
	p.scale = Vector3.ONE * radius * 0.45
	p.position.y = 0.5
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emitting = true
	add_child(p)

	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.75, 0.4)
	l.light_energy = 6.0
	l.omni_range = radius * 3.0
	l.position.y = 1.0
	add_child(l)

	var disc := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius * 0.6
	cm.bottom_radius = radius * 0.6
	cm.height = 0.03
	cm.radial_segments = 24
	cm.rings = 1
	disc.mesh = cm
	disc.material_override = Palette.mat(Palette.SCORCH)
	disc.position.y = 0.03
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(disc)

	var tw := create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.35)
	tw.tween_callback(l.queue_free)
	get_tree().create_timer(2.5).timeout.connect(p.queue_free)
	get_tree().create_timer(45.0).timeout.connect(queue_free)
