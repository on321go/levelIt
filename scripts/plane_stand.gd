class_name PlaneStand
extends Helipad
## The airport's extraction point: an apron stand with the HVT's jet already
## parked on it (reserved — traffic never uses it). `call_in` is instant (the
## plane is there, or already dead → stranded); boarding hands the HVT to the
## plane, which taxis out and takes off. He's gone when the plane is; killing
## it on the roll or in the climb kills him. The Helipad API (heli_ready /
## heli_alive / signals) is what Hvt talks to, so nothing there changes.

var airfield: Airfield = null


static func create_stand(pos: Vector3, af: Airfield) -> PlaneStand:
	var s := PlaneStand.new()
	s.position = pos
	s.airfield = af
	s._build_stand()
	return s


func _build_stand() -> void:
	# Lead-in line and a stop bar, like a real stand.
	for i in 2:
		var bar := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.3, 0.02, 4.0) if i == 0 else Vector3(3.0, 0.02, 0.3)
		bar.mesh = bm
		bar.position = Vector3(0, 0.05, 3.5) if i == 0 else Vector3(0, 0.05, 1.4)
		bar.material_override = Palette.mat(Color("E8C246"))
		bar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bar)


func call_in() -> void:
	if _called:
		return
	_called = true
	heli = airfield.plane_at(global_position) if airfield else null
	if heli == null or heli.is_destroyed:
		heli = null
		heli_destroyed.emit.call_deferred()
		return
	heli.destroyed.connect(func() -> void: heli_destroyed.emit())
	heli_landed.emit.call_deferred()


## Hvt boards: the plane takes him and leaves. Returns the plane (null = no ride).
func board_plane(h: Hvt) -> Airliner:
	if not heli_ready():
		return null
	var p := heli as Airliner
	p.passenger = h
	if airfield:
		airfield.depart_plane(p, true)
	return p


func lift_off() -> void:
	pass   # board_plane already sent it on its way
