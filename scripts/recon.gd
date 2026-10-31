class_name Recon
extends Node3D
## Recon marker layer: a sweep ring races across the ground from `centre` out to
## `radius`, and every target of interest inside it wears an unshaded marker
## drawn with no depth test, so it reads through roofs and smoke. Pure
## information: where the HVT, the AA, the fuel and the squads are, so you can
## plan the Heavy -> Drone -> Sniper order. Fired by ReconDrone pings.

const SWEEP_TIME := 0.5
const FADE_TIME := 0.4
const C_SWEEP := Color("5FA8B8")

const C_HVT := Color("E8473A")
const C_AA := Color("FF8A2A")
const C_FUEL := Color("E8C246")
const C_SQUAD := Color("7ED37E")

var show_time := 1.2
var centre := Vector3.ZERO
var radius := 20.0

var _marks: Array[Node3D] = []
var _mats: Array[StandardMaterial3D] = []
var _t := 0.0


static func pulse_at(world: Node, at: Vector3, r: float, show: float) -> Recon:
	var rc := Recon.new()
	rc.centre = at
	rc.radius = r
	rc.show_time = show
	world.add_child(rc)
	rc._sweep(at)
	rc._mark_all()
	Sfx.play("lock", -10.0, 0.0)
	return rc


func _in_range(p: Vector3) -> bool:
	return Vector2(p.x - centre.x, p.z - centre.z).length() <= radius


func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.render_priority = 20
	_mats.append(m)
	return m


func _sweep(focus: Vector3) -> void:
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.92
	tm.outer_radius = 1.0
	tm.rings = 48
	tm.ring_segments = 6
	ring.mesh = tm
	var m := _mat(Color(C_SWEEP, 0.8))
	ring.material_override = m
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = Vector3(focus.x, 0.3, focus.z)
	ring.scale = Vector3.ONE * 0.5
	add_child(ring)
	var tw := create_tween()
	tw.tween_property(ring, "scale", Vector3.ONE * radius, SWEEP_TIME).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.parallel().tween_property(m, "albedo_color:a", 0.0, SWEEP_TIME).set_ease(Tween.EASE_IN)
	tw.tween_callback(ring.queue_free)


func _dot(at: Vector3, c: Color, size: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = size
	sm.height = size * 2.0
	sm.radial_segments = 10
	sm.rings = 5
	mi.mesh = sm
	mi.material_override = _mat(c)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	add_child(mi)
	_marks.append(mi)
	return mi


func _ring(at: Vector3, c: Color, radius: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = radius * 0.8
	tm.outer_radius = radius
	tm.rings = 32
	tm.ring_segments = 6
	mi.mesh = tm
	mi.material_override = _mat(c)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	add_child(mi)
	_marks.append(mi)
	return mi


func _tag(at: Vector3, text: String, c: Color) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = 48
	l.pixel_size = 0.012
	l.modulate = c
	l.outline_modulate = Color(0, 0, 0, 0.8)
	l.outline_size = 10
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.render_priority = 21
	l.position = at
	add_child(l)
	_marks.append(l)


func _mark_all() -> void:
	var tree := get_tree()
	for n in tree.get_nodes_in_group("hvt"):
		var h := n as Hvt
		if h and not h.down and _in_range(h.global_position):
			var d := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3.ONE * 0.8
			d.mesh = bm
			d.material_override = _mat(C_HVT)
			d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			d.position = h.global_position + Vector3(0, 2.6, 0)
			d.rotation_degrees = Vector3(45, 0, 45)   # a diamond, not another dot
			add_child(d)
			_marks.append(d)
			_tag(h.global_position + Vector3(0, 3.8, 0), "HVT", C_HVT)
	for n in tree.get_nodes_in_group("aa"):
		var n3 := n as Node3D
		if n3 == null:
			continue
		if n3 is AaTurret and (n3 as AaTurret).is_dead:
			continue
		if n3 is Heli and (n3 as Heli).is_destroyed:
			continue
		if not _in_range(n3.global_position):
			continue
		_ring(n3.global_position + Vector3(0, 2.2, 0), C_AA, 1.3)
	for n in tree.get_nodes_in_group("barrels"):
		var n3 := n as Node3D
		if n3 == null or not _in_range(n3.global_position):
			continue
		if n3 is Vehicle:
			_dot(n3.global_position + Vector3(0, 2.4, 0), C_FUEL, 0.45)
		elif n3 is Barrel:
			_dot(n3.global_position + Vector3(0, 1.6, 0), C_FUEL, 0.32)
	for n in tree.get_nodes_in_group("squads"):
		var s := n as Squad
		if s == null:
			continue
		var c := Vector3.ZERO
		var k := 0
		for m in s.members:
			if is_instance_valid(m) and not m.down and not m.mounted and _in_range(m.global_position):
				c += m.global_position
				k += 1
		if k == 0:
			continue
		c /= float(k)
		_dot(c + Vector3(0, 2.2, 0), C_SQUAD, 0.3)
		_tag(c + Vector3(0, 3.0, 0), str(k), C_SQUAD)


func _process(dt: float) -> void:
	_t += dt
	var a := 1.0
	if _t > show_time:
		a = clampf(1.0 - (_t - show_time) / FADE_TIME, 0.0, 1.0)
	var pulse := 1.0 + 0.12 * sin(_t * 9.0)
	for m in _marks:
		if m is MeshInstance3D:
			m.scale = Vector3.ONE * pulse
		elif m is Label3D:
			(m as Label3D).modulate.a = a
	for mat in _mats:
		if mat.albedo_color.a > 0.0 and _t > show_time:
			mat.albedo_color.a = minf(mat.albedo_color.a, a)
	if _t > show_time + FADE_TIME:
		queue_free()
