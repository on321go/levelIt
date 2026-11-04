class_name ReconDrone
extends Drone
## Recon drone. Flies in like a Dart but doesn't dive: it circles the tapped
## point at cruise altitude and pings every PING_T seconds, marking what's
## within SCAN_R (about a four-house box) through roofs. It's in group
## "drones", so AA domes and the gunship kill it like any other drone —
## scanning near the compound means dealing with the AA first.

const SCAN_R := 20.0
const SCAN_TIME := 6.0
const PING_T := 1.5
const ORBIT_R := 3.0
const ORBIT_SPEED := 1.4

var _arrived := false
var _scan_t := 0.0
var _ping_t := 0.0
var _ang := 0.0
var _leaving := false
var _exit := Vector3.ZERO


static func launch_recon(parent: Node, from_edge: Vector3, to: Vector3) -> ReconDrone:
	var d := ReconDrone.new()
	d.target = to
	d._build()
	d._recolour()
	d.add_to_group("drones")
	parent.add_child(d)
	d.global_position = from_edge + Vector3(0, cruise_alt, 0)
	d._exit = from_edge + Vector3(0, cruise_alt + 4.0, 0)
	d.look_at(Vector3(to.x, cruise_alt, to.z), Vector3.UP)
	d._loop = Sfx.attach_loop(d, "buzz", -16.0, 1.3)
	Sfx.play("whoosh", -10.0)
	return d


func _recolour() -> void:
	for c in get_children():
		var mi := c as MeshInstance3D
		if mi and mi.mesh is BoxMesh:
			mi.material_override = Palette.mat(Recon.C_SWEEP)


func _process(dt: float) -> void:
	if _done:
		return
	for r in _rotors:
		r.rotation.y += dt * 60.0
	var aim: Vector3
	if _leaving:
		aim = _exit
		if global_position.distance_to(aim) < 1.0:
			_done = true
			queue_free()
			return
	elif not _arrived:
		aim = Vector3(target.x, cruise_alt, target.z)
		if global_position.distance_to(aim) < ORBIT_R + 0.5:
			_arrived = true
			_ping_t = 0.0
	else:
		_scan_t += dt
		_ping_t -= dt
		if _ping_t <= 0.0:
			_ping_t = PING_T
			Recon.pulse_at(get_parent(), Vector3(target.x, 0, target.z), SCAN_R, PING_T * 0.8)
		if _scan_t >= SCAN_TIME:
			_leaving = true
		_ang += ORBIT_SPEED * dt
		aim = Vector3(target.x, cruise_alt, target.z) + Vector3(cos(_ang), 0, sin(_ang)) * ORBIT_R
	var dir := aim - global_position
	var dist := dir.length()
	if dist < 0.05:
		return
	dir /= dist
	var spd := SPEED if not _arrived or _leaving else ORBIT_R * ORBIT_SPEED * 1.6
	global_position += dir * minf(spd * dt, dist)
	var cur := -global_transform.basis.z
	var blended := cur.slerp(dir, minf(dt * 6.0, 1.0))
	look_at(global_position + blended, Vector3.UP)
