class_name ExplosionFX
extends Node3D
## One-shot blast visuals: smoke/fire burst, a flash light, and a scorch disc
## that stays on the ground for a while.

static var _fire_mat: ParticleProcessMaterial = null
static var _smoke_mat: ParticleProcessMaterial = null
static var _draw: QuadMesh = null


static func spawn(parent: Node, pos: Vector3, radius: float) -> void:
	var fx := ExplosionFX.new()
	parent.add_child(fx)
	fx.global_position = pos
	fx._build(radius)


static func _ensure_mats() -> void:
	if _draw != null:
		return
	_draw = QuadMesh.new()
	_draw.size = Vector2(1.0, 1.0)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.disable_receive_shadows = true
	m.albedo_texture = FirePool.soft_sprite()
	_draw.material = m

	# Fireball: fast, bright, short.
	_fire_mat = ParticleProcessMaterial.new()
	_fire_mat.direction = Vector3(0, 1, 0)
	_fire_mat.spread = 180.0
	_fire_mat.initial_velocity_min = 3.0
	_fire_mat.initial_velocity_max = 7.0
	_fire_mat.gravity = Vector3(0, 1.5, 0)
	_fire_mat.damping_min = 4.0
	_fire_mat.damping_max = 6.0
	_fire_mat.scale_min = 0.9
	_fire_mat.scale_max = 1.8
	_fire_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	_fire_mat.emission_sphere_radius = 0.5
	var fg := Gradient.new()
	fg.set_color(0, Color(1.0, 0.95, 0.7, 1.0))
	fg.set_color(1, Color(0.6, 0.2, 0.05, 0.0))
	fg.add_point(0.2, Color(1.0, 0.6, 0.15, 1.0))
	fg.add_point(0.6, Color(0.9, 0.3, 0.08, 0.6))
	var fgt := GradientTexture1D.new()
	fgt.gradient = fg
	_fire_mat.color_ramp = fgt
	var fsc := Curve.new()
	fsc.add_point(Vector2(0.0, 0.5))
	fsc.add_point(Vector2(0.3, 1.0))
	fsc.add_point(Vector2(1.0, 1.4))
	var fct := CurveTexture.new()
	fct.curve = fsc
	_fire_mat.scale_curve = fct

	# Smoke column: slow, dark, rises and spreads, lingers.
	_smoke_mat = ParticleProcessMaterial.new()
	_smoke_mat.direction = Vector3(0, 1, 0)
	_smoke_mat.spread = 35.0
	_smoke_mat.initial_velocity_min = 1.2
	_smoke_mat.initial_velocity_max = 2.8
	_smoke_mat.gravity = Vector3(0, 0.9, 0)
	_smoke_mat.damping_min = 0.6
	_smoke_mat.damping_max = 1.2
	_smoke_mat.scale_min = 1.2
	_smoke_mat.scale_max = 2.2
	_smoke_mat.angular_velocity_min = -30.0
	_smoke_mat.angular_velocity_max = 30.0
	_smoke_mat.turbulence_enabled = true
	_smoke_mat.turbulence_noise_strength = 0.6
	_smoke_mat.turbulence_noise_scale = 3.0
	_smoke_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	_smoke_mat.emission_sphere_radius = 0.8
	var sg := Gradient.new()
	sg.set_color(0, Color(0.45, 0.4, 0.38, 0.0))
	sg.set_color(1, Color(0.3, 0.3, 0.32, 0.0))
	sg.add_point(0.08, Color(0.35, 0.32, 0.3, 0.85))
	sg.add_point(0.5, Color(0.42, 0.42, 0.44, 0.6))
	var sgt := GradientTexture1D.new()
	sgt.gradient = sg
	_smoke_mat.color_ramp = sgt
	var ssc := Curve.new()
	ssc.add_point(Vector2(0.0, 0.6))
	ssc.add_point(Vector2(0.4, 1.3))
	ssc.add_point(Vector2(1.0, 2.0))
	var sct := CurveTexture.new()
	sct.curve = ssc
	_smoke_mat.scale_curve = sct


func _build(radius: float) -> void:
	ExplosionFX._ensure_mats()
	var k := radius * 0.4

	var fire := GPUParticles3D.new()
	fire.amount = int(clampf(radius * 7.0, 16.0, 48.0))
	fire.lifetime = 0.8
	fire.one_shot = true
	fire.explosiveness = 1.0
	fire.local_coords = true
	fire.process_material = _fire_mat
	fire.draw_pass_1 = _draw
	fire.scale = Vector3.ONE * k
	fire.position.y = 0.5
	fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fire.emitting = true
	add_child(fire)

	var smoke := GPUParticles3D.new()
	smoke.amount = int(clampf(radius * 6.0, 14.0, 40.0))
	smoke.lifetime = 4.0 + radius * 0.5
	smoke.one_shot = true
	smoke.explosiveness = 0.7
	smoke.local_coords = true
	smoke.process_material = _smoke_mat
	smoke.draw_pass_1 = _draw
	smoke.scale = Vector3.ONE * k
	smoke.position.y = 0.8
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	smoke.emitting = true
	add_child(smoke)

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
	get_tree().create_timer(1.5).timeout.connect(fire.queue_free)
	get_tree().create_timer(smoke.lifetime + 1.0).timeout.connect(smoke.queue_free)
	get_tree().create_timer(45.0).timeout.connect(queue_free)
