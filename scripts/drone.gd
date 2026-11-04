class_name Drone
extends Node3D
## Dart kamikaze drone. Enters from the map edge at cruise altitude, flies
## straight at the target, then tips over and dives. Cheap, fast, small blast;
## great for lighting fuel and clipping pillars.

signal impact(pos: Vector3)

const CRUISE_ALT := 7.0          # the suburb default
## Flight ceiling for every drone on the current map: Main sets it from the
## tallest roof after generation (2026-11-04: on Downtown the fly-in at 7 m
## went straight through the towers, so a thermite pour was never seen).
static var cruise_alt := CRUISE_ALT
const SPEED := 26.0
const DIVE_DIST := 6.0

var target := Vector3.ZERO
var guided := false        # finger still down: follow `target` at altitude, don't dive yet
var _hold_ang := 0.0
var _rotors: Array[MeshInstance3D] = []
var _diving := false
var _done := false
var is_dead := false
var _loop: AudioStreamPlayer = null


static func launch(parent: Node, from_edge: Vector3, to: Vector3) -> Drone:
	var d := Drone.new()
	d.target = to
	d._build()
	d.add_to_group("drones")
	parent.add_child(d)
	d.global_position = from_edge + Vector3(0, cruise_alt, 0)
	d.look_at(Vector3(to.x, cruise_alt, to.z), Vector3.UP)
	d._loop = Sfx.attach_loop(d, "buzz", -14.0, randf_range(0.9, 1.15))
	Sfx.play("whoosh", -8.0)
	return d


func _build() -> void:
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.5, 0.18, 0.9)
	body.mesh = bm
	body.material_override = Palette.mat(Palette.GLASS)
	add_child(body)
	var nose := MeshInstance3D.new()
	var nm := BoxMesh.new()
	nm.size = Vector3(0.22, 0.12, 0.3)
	nose.mesh = nm
	nose.position.z = -0.55
	nose.material_override = Palette.mat(Palette.EMBER)
	add_child(nose)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var arm := MeshInstance3D.new()
			var am := BoxMesh.new()
			am.size = Vector3(0.7, 0.06, 0.06)
			arm.mesh = am
			arm.position = Vector3(sx * 0.35, 0.05, sz * 0.3)
			arm.rotation.y = sx * sz * deg_to_rad(35.0)
			arm.material_override = Palette.mat(Palette.CHAR)
			add_child(arm)
			var rotor := MeshInstance3D.new()
			var rm := CylinderMesh.new()
			rm.top_radius = 0.26
			rm.bottom_radius = 0.26
			rm.height = 0.02
			rm.radial_segments = 10
			rotor.mesh = rm
			rotor.position = Vector3(sx * 0.62, 0.1, sz * 0.52)
			var rmat := StandardMaterial3D.new()
			rmat.albedo_color = Color(0.9, 0.9, 0.9, 0.45)
			rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			rmat.roughness = 1.0
			rotor.material_override = rmat
			rotor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(rotor)
			_rotors.append(rotor)


func shoot_down() -> void:
	if _done or is_dead:
		return
	is_dead = true
	_done = true
	if _loop:
		_loop.stop()
	Sfx.play("pop", -4.0)
	ExplosionFX.spawn(get_parent(), global_position, 0.8)
	var tw := create_tween()
	var fall := global_position + Vector3(randf_range(-2, 2), -global_position.y, randf_range(-2, 2))
	tw.tween_property(self, "global_position", fall, 0.7).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.parallel().tween_property(self, "rotation", Vector3(randf_range(-3, 3), randf_range(-3, 3), randf_range(-3, 3)), 0.7)
	tw.tween_callback(queue_free)


func _process(dt: float) -> void:
	if _done:
		return
	for r in _rotors:
		r.rotation.y += dt * 60.0
	var flat := Vector3(target.x, global_position.y, target.z)
	var dist_flat := Vector2(target.x - global_position.x, target.z - global_position.z).length()
	if guided:
		# Steered: hold altitude and circle tight over the finger until release.
		_diving = false
		if dist_flat < 2.5:
			_hold_ang += dt * 2.2
			flat = Vector3(target.x, cruise_alt, target.z) + Vector3(cos(_hold_ang), 0, sin(_hold_ang)) * 2.0
	elif not _diving and dist_flat <= DIVE_DIST:
		_diving = true
	var aim := target if _diving else flat
	var dir := aim - global_position
	var dist := dir.length()
	if dist < 0.4:
		if guided:
			return   # circling on the finger: no impact until release
		_done = true
		impact.emit(target)
		queue_free()
		return
	dir /= dist
	var spd := SPEED
	if guided and dist_flat < 2.5:
		spd = 7.0   # loiter speed; the orbit point moves at ~4.4 m/s
	global_position += dir * minf(spd * dt, dist)
	var cur := -global_transform.basis.z
	var blended := cur.slerp(dir, minf(dt * 8.0, 1.0))
	look_at(global_position + blended, Vector3.UP)
