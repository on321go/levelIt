class_name Helipad
extends Node3D
## Extraction point: painted pad, empty until the HVT runs. `call_in` summons
## the helicopter from off-map.

signal heli_landed
signal heli_destroyed

var heli: Heli = null
var _called := false


static func create(pos: Vector3) -> Helipad:
	var h := Helipad.new()
	h.position = pos
	h._build()
	return h


func _build() -> void:
	var pad := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 3.2
	pm.bottom_radius = 3.2
	pm.height = 0.05
	pm.radial_segments = 28
	pm.rings = 1
	pad.mesh = pm
	pad.material_override = Palette.mat(Color("8C8378"))
	pad.position.y = 0.03
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pad)
	for i in 3:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.35, 0.02, 2.2) if i < 2 else Vector3(1.6, 0.02, 0.35)
		bar.mesh = bm
		bar.position = Vector3(-0.8 + 1.6 * i, 0.07, 0) if i < 2 else Vector3(0, 0.07, 0)
		bar.material_override = Palette.mat(Palette.FENCE)
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bar)


func call_in() -> void:
	if _called:
		return
	_called = true
	heli = Heli.create()
	get_parent().add_child(heli)
	var from := global_position + Vector3(55.0, 30.0, 55.0)
	heli.fly_in(from, global_position + Vector3(0, 0.05, 0))
	heli.landed.connect(func() -> void: heli_landed.emit())
	heli.destroyed.connect(func() -> void: heli_destroyed.emit())


func heli_ready() -> bool:
	return heli != null and is_instance_valid(heli) and heli.ready_to_board


func heli_alive() -> bool:
	return heli != null and is_instance_valid(heli) and not heli.is_destroyed


func lift_off() -> void:
	if heli_alive():
		heli.lift_off()
