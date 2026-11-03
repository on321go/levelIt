class_name Gunship
extends Heli
## Patrol gunship: AA in the sky. Orbits the compound at altitude with its own
## no-fly dome, locking and shooting down drones that enter it. Killable by a
## Hellfire that catches it on the orbit (lead the predictable circle), or by a
## sniper round during the window (Main._sniper_shot checks group "gunships").
## It never shoots the player — there is no player health.

const ALT := 9.0
const RADIUS := 16.0
const ANG_SPEED := 0.22          # rad/s → one lap ≈ 29 s
const RANGE := 11.0
const LOCK_TIME := 0.5
const KILL_SCORE := 1200

var centre := Vector3.ZERO
var leaving := false   # trench line: air support that flies off when its time is up
var _ang := 0.0
var _dome: MeshInstance3D
var _dome_mat: StandardMaterial3D
var _lock_target: Drone = null
var _lock_t := 0.0
var _pulse := 0.0
var _search: SpotLight3D = null   # searchlight on the compound after dark
var _search_t := 0.0


static func create_patrol(around: Vector3) -> Gunship:
	var g := Gunship.new()
	g.mass = 7.0
	g.hp = 1.2            # a Hellfire on the mark kills it, like a turret
	g.kill_score = KILL_SCORE
	g.centre = around
	g._build()
	g._build_gunship()
	g._ang = randf() * TAU
	g.position = g._orbit_pos(g._ang)
	return g


func _build_gunship() -> void:
	for m in _hull:
		m.material_override = Palette.mat(Palette.ARMY_PANTS)
	# Stub wings with rocket pods: reads as "armed" at a glance.
	for sx: float in [-1.0, 1.0]:
		var wing := MeshInstance3D.new()
		var wm := BoxMesh.new()
		wm.size = Vector3(1.4, 0.1, 0.5)
		wing.mesh = wm
		wing.position = Vector3(sx * 1.3, 0.85, 0.2)
		wing.material_override = Palette.mat(Palette.ARMY_PANTS)
		add_child(wing)
		var pod := MeshInstance3D.new()
		var pm := CylinderMesh.new()
		pm.top_radius = 0.22
		pm.bottom_radius = 0.22
		pm.height = 1.1
		pm.radial_segments = 8
		pod.mesh = pm
		pod.rotation.x = deg_to_rad(90.0)
		pod.position = Vector3(sx * 1.85, 0.7, 0.2)
		pod.material_override = Palette.mat(Palette.EMBER)
		add_child(pod)
	var stripe := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(1.65, 0.18, 2.6)
	stripe.mesh = sm
	stripe.position.y = 0.45
	stripe.material_override = Palette.mat(Palette.EMBER)
	add_child(stripe)

	_dome = MeshInstance3D.new()
	var dm := SphereMesh.new()
	dm.radius = RANGE
	dm.height = RANGE * 2.0
	dm.radial_segments = 24
	dm.rings = 12
	_dome.mesh = dm
	_dome_mat = StandardMaterial3D.new()
	_dome_mat.albedo_color = Color(0.9, 0.3, 0.25, 0.07)
	_dome_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_dome_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_dome_mat.cull_mode = BaseMaterial3D.CULL_FRONT
	_dome.material_override = _dome_mat
	_dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dome.position.y = 0.9
	add_child(_dome)
	_search = SpotLight3D.new()
	_search.light_color = Color(1.0, 0.97, 0.9)
	_search.light_energy = 5.0
	_search.spot_range = 26.0
	_search.spot_angle = 11.0
	_search.spot_attenuation = 0.6
	_search.shadow_enabled = false
	_search.visible = false
	add_child(_search)


func _ready() -> void:
	super()
	remove_from_group("heli")     # not the extraction bird
	add_to_group("gunships")
	add_to_group("aa")
	_loop = Sfx.attach_loop(self, "rotor", -16.0, 1.12)


func _orbit_pos(a: float) -> Vector3:
	return centre + Vector3(cos(a) * RADIUS, ALT, sin(a) * RADIUS)


## Where the body origin will be `t` seconds from now (orbit is deterministic).
## Blast falloff is measured from the origin, so the airburst is centred there.
func predict(t: float) -> Vector3:
	return _orbit_pos(_ang + ANG_SPEED * t)


## Air support done: break off, climb out, gone. Stops being AA at once.
func leave() -> void:
	if is_destroyed or leaving:
		return
	leaving = true
	remove_from_group("aa")
	_dome.visible = false
	var tw := create_tween()
	tw.tween_property(self, "global_position", global_position + Vector3(-60, 30, -60), 5.0).set_ease(Tween.EASE_IN)
	tw.tween_callback(queue_free)


func _physics_process(dt: float) -> void:
	if is_destroyed or leaving:
		return
	# Orbit: nose along the tangent, banked into the turn. Done here, not in
	# _process, so the kinematic body and Jolt agree (no ghost flicker).
	_ang += ANG_SPEED * dt
	var p := _orbit_pos(_ang)
	var ahead := _orbit_pos(_ang + 0.08)
	global_position = p
	look_at(Vector3(ahead.x, p.y, ahead.z), Vector3.UP)
	rotation.z = deg_to_rad(14.0)
	rotation.x = deg_to_rad(-6.0)
	_pulse = maxf(_pulse - dt * 2.0, 0.0)
	_dome_mat.albedo_color.a = 0.07 + _pulse * 0.25
	_update_searchlight(dt)
	if _lock_target and (not is_instance_valid(_lock_target) or _lock_target.is_dead \
			or _lock_target.global_position.distance_to(global_position) > RANGE):
		_lock_target = null
		_lock_t = 0.0
	if _lock_target == null:
		var best := RANGE
		for n in get_tree().get_nodes_in_group("drones"):
			var d := n as Drone
			if d == null or d.is_dead:
				continue
			var dist := d.global_position.distance_to(global_position)
			if dist < best:
				best = dist
				_lock_target = d
		_lock_t = 0.0
	if _lock_target:
		_lock_t += dt
		if _lock_t >= LOCK_TIME:
			_fire(_lock_target)
			_lock_target = null
			_lock_t = 0.0


## After dark the gunship sweeps a searchlight over the compound it guards —
## a tell for where the HVT is, in exchange for the extra night cover.
func _update_searchlight(dt: float) -> void:
	var nl := get_tree().get_first_node_in_group("night_lights") as NightLights
	var on := nl != null and nl.night
	_search.visible = on
	if not on:
		return
	_search_t += dt
	var aim := centre + Vector3(sin(_search_t * 0.7) * 5.0, 0.0, cos(_search_t * 0.9) * 5.0)
	_search.look_at(aim, Vector3.UP)


func _fire(d: Drone) -> void:
	_pulse = 1.0
	var from := global_position + Vector3(0, 0.6, 0)
	var to := d.global_position
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.06, 0.06, from.distance_to(to))
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.4, 0.3)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	get_parent().add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.1).timeout.connect(m.queue_free)
	Sfx.play("zap", -4.0)
	d.shoot_down()


func destroy(from: Vector3, power: float) -> void:
	if is_destroyed:
		return
	_dome.visible = false
	_search.visible = false
	remove_from_group("aa")
	super(from, power)
