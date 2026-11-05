class_name ThermiteDrone
extends Drone
## Thermite drone. Same airframe as a Dart, orange; costs a pip, dies to AA.
## It doesn't dive: it holds station above the tap for DRIP_TIME seconds and
## rains burning thermite. Each droplet fast-ignites whatever it lands on (a
## roof chunk, a truck, the ground) via `drip` → Main._on_thermite_drip. The
## hover is the price: it sits inside any AA dome for the whole pour.

signal drip(pos: Vector3, hit: Object)

const DRIP_TIME := 3.0        # 2026-11-04: was 5 — less time parked in the dome, same payload
const DRIP_T := 0.17
const DRIP_SPREAD := 1.6
const HOVER_CLEAR := 3.5      # metres above the roof / ground under the drone
const DROP_SPEED := 9.0

var _arrived := false
var _pour_t := 0.0
var _drip_t := 0.0
var _leaving := false
var _exit := Vector3.ZERO
var _hover_y := CRUISE_ALT   # the pour height is from the roof, never the map ceiling
var _wob := 0.0
var _drops: Array[Dictionary] = []   # {"m": MeshInstance3D, "p": Vector3}


static func launch_thermite(parent: Node, from_edge: Vector3, to: Vector3) -> ThermiteDrone:
	var d := ThermiteDrone.new()
	d.target = to
	d._build()
	d._recolour()
	d.add_to_group("drones")
	parent.add_child(d)
	d.global_position = from_edge + Vector3(0, cruise_alt, 0)
	d._exit = from_edge + Vector3(0, cruise_alt + 4.0, 0)
	d.look_at(Vector3(to.x, cruise_alt, to.z), Vector3.UP)
	d._loop = Sfx.attach_loop(d, "buzz", -14.0, randf_range(0.8, 1.0))
	Sfx.play("whoosh", -8.0)
	return d


func _recolour() -> void:
	for c in get_children():
		var mi := c as MeshInstance3D
		if mi and mi.mesh is BoxMesh:
			mi.material_override = Palette.mat(Palette.FIRE)


func shoot_down() -> void:
	_clear_drops()
	super()


func _exit_tree() -> void:
	_clear_drops()


func _clear_drops() -> void:
	for d in _drops:
		var m: MeshInstance3D = d["m"]
		if is_instance_valid(m):
			m.queue_free()
	_drops.clear()


func _process(dt: float) -> void:
	_step_drops(dt)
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
		if Vector2(aim.x - global_position.x, aim.z - global_position.z).length() < 0.6:
			_arrived = true
			_hover_y = maxf(CRUISE_ALT, _surface_y() + HOVER_CLEAR)   # drop from the ceiling to just over the roof
			_drip_t = 0.2
	else:
		var settled := global_position.y < _hover_y + 0.8   # still dropping from the ceiling: no pour yet
		if settled:
			_pour_t += dt
			_drip_t -= dt
		if settled and _drip_t <= 0.0:
			_drip_t = DRIP_T
			_spawn_drop()
		if _pour_t >= DRIP_TIME:
			_leaving = true
		_wob += dt * 1.7
		aim = Vector3(target.x, _hover_y, target.z) + Vector3(cos(_wob), 0, sin(_wob * 1.3)) * 0.5
	var dir := aim - global_position
	var dist := dir.length()
	if dist < 0.02:
		return
	dir /= dist
	var spd := SPEED if (not _arrived or _leaving or global_position.y > _hover_y + 0.8) else 4.0
	global_position += dir * minf(spd * dt, dist)
	if not _arrived or _leaving:
		var cur := -global_transform.basis.z
		look_at(global_position + cur.slerp(dir, minf(dt * 6.0, 1.0)), Vector3.UP)
	else:
		rotation.x = lerpf(rotation.x, 0.0, minf(dt * 3.0, 1.0))
		rotation.z = lerpf(rotation.z, 0.0, minf(dt * 3.0, 1.0))


## Height of the first solid thing under the target (a roof, or the ground).
func _surface_y() -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(target.x, 40.0, target.z), Vector3(target.x, -3.0, target.z))
	var r := get_world_3d().direct_space_state.intersect_ray(q)
	if r.has("position"):
		return (r["position"] as Vector3).y
	return 0.0


func _spawn_drop() -> void:
	var m := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.16
	sm.height = 0.32
	sm.radial_segments = 6
	sm.rings = 3
	m.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.75, 0.3)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.45, 0.1)
	mat.emission_energy_multiplier = 2.5
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_parent().add_child(m)
	var a := randf() * TAU
	var p := global_position + Vector3(cos(a), -0.2, sin(a)) * randf_range(0.0, DRIP_SPREAD)
	m.global_position = p
	_drops.append({"m": m, "p": p})


## Droplets fall straight down; the first thing each one touches is what burns.
func _step_drops(dt: float) -> void:
	if _drops.is_empty():
		return
	var space := get_world_3d().direct_space_state
	var keep: Array[Dictionary] = []
	for d in _drops:
		var m: MeshInstance3D = d["m"]
		var prev: Vector3 = d["p"]
		var next := prev + Vector3(0, -DROP_SPEED * dt, 0)
		var q := PhysicsRayQueryParameters3D.create(prev, next)
		var r := space.intersect_ray(q)
		if r.has("position") or next.y < -2.0:
			var at: Vector3 = r["position"] if r.has("position") else next
			drip.emit(at, r.get("collider"))
			m.queue_free()
			continue
		m.global_position = next
		d["p"] = next
		keep.append(d)
	_drops = keep
