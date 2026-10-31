class_name ThermiteDrone
extends Drone
## Thermite drone. Same airframe and flight as a Dart, orange body; it costs a
## pip and dies to AA the same way. The difference is the payload: instead of
## a blast it impacts the first thing on its dive (a roof, usually) and burns
## through it in one go, lighting what's inside and the ground beneath. Tiny
## damage, reliable fire — the fire-feeding tool. Main._on_thermite_impact
## does the work; this file only adds the dive-contact test.


static func launch_thermite(parent: Node, from_edge: Vector3, to: Vector3) -> ThermiteDrone:
	var d := ThermiteDrone.new()
	d.target = to
	d._build()
	d._recolour()
	d.add_to_group("drones")
	parent.add_child(d)
	d.global_position = from_edge + Vector3(0, CRUISE_ALT, 0)
	d.look_at(Vector3(to.x, CRUISE_ALT, to.z), Vector3.UP)
	d._loop = Sfx.attach_loop(d, "buzz", -14.0, randf_range(0.8, 1.0))
	Sfx.play("whoosh", -8.0)
	return d


func _recolour() -> void:
	for c in get_children():
		var mi := c as MeshInstance3D
		if mi and mi.mesh is BoxMesh:
			mi.material_override = Palette.mat(Palette.FIRE)


func _process(dt: float) -> void:
	if _done:
		return
	var prev := global_position
	super(dt)
	if _done or not _diving:
		return
	# On the dive, contact with anything solid is the impact (a Dart flies on
	# to its ground point and relies on the blast radius to reach the roof).
	var q := PhysicsRayQueryParameters3D.create(prev, global_position)
	var r := get_world_3d().direct_space_state.intersect_ray(q)
	if r.has("collider") and r["collider"] is Node3D:
		_done = true
		impact.emit(r["position"])
		queue_free()
