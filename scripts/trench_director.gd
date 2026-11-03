class_name TrenchDirector
extends Node
## The attack on the trench line. A finite pool of infantry feeds out of the
## base in the far corner, every wave delivered — by truck down the road grid
## or by helicopter — to the trench one past the lead squad, and works a
## zig-zag of dug trenches (`paths`) toward the operatives in the near corner
## (Squad.trench). Every so often a gunship comes in and orbits the front for
## a while (AA over the attack). Reports the front, the reserves, operatives
## lost, and the end: `held` (pool spent, field clear) / `breached` (last
## operative taken).

signal held
signal breached
signal operative_lost(name: String)
signal officer_killed(sniped: bool, pos: Vector3)

const WAVE_T := Vector2(11.0, 16.0)     # seconds between waves
const FIRST_WAVE := 6.0
const SQUAD_N := Vector2i(5, 7)
const TAKE_R := 4.5                     # an enemy this close to an operative takes him
const HELI_EVERY := 3                   # every Nth wave comes by helicopter
const GUNSHIP_T := Vector2(40.0, 60.0)  # seconds between air support visits
const GUNSHIP_STAY := 26.0
const FOOT_CHANCE := 0.5                # a wave also sends a squad on foot from another muster
const FIRE_RANGE := 26.0                # squads this close to the berm shoot at it
const FIRE_T := 1.4                     # seconds between volleys per squad
const TAKE_R_MAX := 9.0                 # the reach grows as the berm is shot away

var reserves := 90
var captain_down := false               # the HVT is dead: waves slow, no more air support
var berm: Array[Chunk] = []             # the operatives' sandbags (shot at from close range)
var _berm_total := 1
var take_r := TAKE_R
var _fire_t := 0.0
var paths: Array = []                   # Array[Array[Vector3]]: trench anchors muster → berm gap, one per route
var path_musters: Array[Vector3] = []   # where each route's squads muster (far corner / far edges)
var base_pos := Vector3(-30, 0, -30)    # the main muster (front meter's zero)
var half := 40.0
var operatives: Array[Soldier] = []
var goal := Vector3.ZERO                # the operatives' corner (a position: taken operatives get freed)
var op_names: Array[String] = []
var trucks: Array[Vehicle] = []
var cover: CoverRegistry = null
var roads: RoadNet = null
var world: Node3D = null
var waves := 0
var lost := 0
var officers_down := 0
var officers_sniped := 0
var gunship: Gunship = null
var _wave_t := FIRST_WAVE
var _gun_t := 30.0
var _gun_stay := 0.0
var _check_t := 0.0
var _rng := RandomNumberGenerator.new()
var _done := false


static func create(w: Node3D, rng: RandomNumberGenerator, cov: CoverRegistry, pool: int) -> TrenchDirector:
	var d := TrenchDirector.new()
	d.name = "TrenchDirector"
	d.world = w
	d.cover = cov
	d.reserves = pool
	d._rng.seed = rng.randi()
	d.add_to_group("director")
	w.add_child(d)
	return d


func _spawn_squad(at: Vector3, n: int, path: Array[Vector3], from_i := 0) -> Squad:
	var sq := Squad.create(world, cover, at, n, goal)
	sq.trench = true
	sq.objectives = path.duplicate()
	sq.obj_i = from_i
	sq._hold_t = _rng.randf_range(2.0, 5.0)
	sq.promote_officer()
	reserves = maxi(reserves - n, 0)
	return sq


## Index of the objective the lead squad has reached (0 = none yet).
func _front_index() -> int:
	var best := 0
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench:
			best = maxi(best, s.obj_i)
	return best


func _wave() -> void:
	if reserves <= 0 or paths.is_empty():
		return
	waves += 1
	# Flood the roads: sometimes a second squad walks in from another muster.
	if _rng.randf() < FOOT_CHANCE and reserves > 8:
		var pj := _rng.randi() % paths.size()
		var pth: Array[Vector3] = paths[pj]
		var mj: Vector3 = path_musters[pj] if pj < path_musters.size() else base_pos
		_spawn_squad(mj + Vector3(_rng.randf_range(-4.0, 4.0), 0, _rng.randf_range(-4.0, 4.0)), mini(_rng.randi_range(SQUAD_N.x, SQUAD_N.y), reserves), pth, 0)
	var pi := _rng.randi() % paths.size()
	var path: Array[Vector3] = paths[pi]
	var muster: Vector3 = path_musters[pi] if pi < path_musters.size() else base_pos
	var drop_i := clampi(_front_index(), 0, path.size() - 2)   # one trench past the lead, never the berm
	var n := mini(_rng.randi_range(SQUAD_N.x, SQUAD_N.y), reserves)
	if waves % HELI_EVERY == 0:
		# Helicopter: squad musters, rides in from beyond that edge, jumps out by the trench.
		var sq := _spawn_squad(muster, n, path, drop_i)
		sq.mount_into(null)
		var h := Transport.create_transport(sq)
		world.add_child(h)
		var pad := path[drop_i] + Vector3(_rng.randf_range(-5.0, 5.0), 0, _rng.randf_range(-5.0, 5.0))
		var fg := get_tree().get_first_node_in_group("fire_grid") as FireGrid
		if fg:
			pad.y = fg.height_at(pad) + 0.05
		var out := Vector3(muster.x, 0, muster.z).normalized()
		h.fly_in(Vector3(muster.x, 0, muster.z) + out * 50.0 + Vector3(0, 30, 0), pad)
		return
	# Truck: the free one nearest this route's muster.
	var best: Vehicle = null
	for v in trucks:
		if is_instance_valid(v) and not v._dead and v.at_home() and (v.squad == null or not is_instance_valid(v.squad)):
			if best == null or v.park_pos.distance_to(muster) < best.park_pos.distance_to(muster):
				best = v
	if best:
		var v := best
		var cap := 8 if v.kind == Vehicle.Kind.APC else 6
		var sq := _spawn_squad(v.park_pos + Vector3(2.0, 0, 2.0), mini(cap, reserves), path, drop_i)
		sq.vehicle = v
		v.squad = sq
		v.drop_pos = roads.snap(path[drop_i])["pos"] if roads else path[drop_i]
		v._t = 1.5
		return
	# No ride free: they walk.
	_spawn_squad(muster + Vector3(_rng.randf_range(-4.0, 4.0), 0, _rng.randf_range(-4.0, 4.0)), n, path, 0)


## 0 = nothing past the base, 1 = at the operatives (by distance along the diagonal).
func front() -> float:
	var total := base_pos.distance_to(goal)
	var best := 0.0
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post and not s.mounted:
			best = maxf(best, clampf(1.0 - s.global_position.distance_to(goal) / total, 0.0, 1.0))
	return best


func attackers_alive() -> int:
	var k := 0
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post:
			k += 1
	return k


func _riding() -> bool:
	for v in trucks:
		if is_instance_valid(v) and v.squad != null and is_instance_valid(v.squad):
			return true
	for n in get_tree().get_nodes_in_group("transports"):
		var t := n as Transport
		if t and not t.is_destroyed and t.squad != null and is_instance_valid(t.squad):
			return true
	return false


## Squads near the berm shoot it: tracers, and the sandbags take damage until
## they fly. Every bag lost widens the reach at which the operatives can be taken.
func _shoot_berm() -> void:
	var alive: Array[Chunk] = []
	for c in berm:
		if is_instance_valid(c) and not c.released:
			alive.append(c)
	take_r = lerpf(TAKE_R, TAKE_R_MAX, 1.0 - float(alive.size()) / float(_berm_total))
	if alive.is_empty():
		return
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s == null or not s.trench or s.state == Squad.State.MOUNTED or s.state == Squad.State.BOARDING:
			continue
		if s.anchor.distance_to(goal) > FIRE_RANGE:
			continue
		var shooters := s._alive()
		if shooters.is_empty():
			continue
		var who: Soldier = shooters[_rng.randi() % shooters.size()]
		var target: Chunk = alive[0]   # the squad works on the bag nearest its position
		for c in alive:
			if c.global_position.distance_to(s.anchor) < target.global_position.distance_to(s.anchor):
				target = c
		_tracer(who.global_position + Vector3(0, 1.0, 0), target.global_position + Vector3(_rng.randf_range(-0.6, 0.6), 0.3, _rng.randf_range(-0.6, 0.6)))
		target.damage(0.4, who.global_position, 0.5)


static var _threat_mat: StandardMaterial3D = null

func _threat_disc() -> MeshInstance3D:
	if _threat_mat == null:
		_threat_mat = StandardMaterial3D.new()
		_threat_mat.albedo_color = Color(0.95, 0.2, 0.15, 0.55)
		_threat_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_threat_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var d := MeshInstance3D.new()
	d.name = "Threat"
	var cm := CylinderMesh.new()
	cm.top_radius = 0.85
	cm.bottom_radius = 0.85
	cm.height = 0.02
	cm.radial_segments = 16
	cm.rings = 1
	d.mesh = cm
	d.material_override = _threat_mat
	d.position = Vector3(0, -0.42, 0)   # the soldier's origin sits at the hips
	d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	d.top_level = false
	return d


func _tracer(from: Vector3, to: Vector3) -> void:
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.05, from.distance_to(to))
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.85, 0.5)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	world.add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.07, true, false, true).timeout.connect(m.queue_free)
	Sfx.play("crack", -18.0, 0.2)


## A squad's officer went down (Squad._rout): it falls back a line and crawls after.
func on_officer_killed(sniped: bool, pos: Vector3) -> void:
	officers_down += 1
	if sniped:
		officers_sniped += 1
	officer_killed.emit(sniped, pos)


## The captain is dead: the attack loses its head — waves come at half pace, no more air support.
func on_captain_killed() -> void:
	captain_down = true


## Where the fight is: the lead squad's anchor (or the base).
func _front_pos() -> Vector3:
	var best: Squad = null
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench and (best == null or s.obj_i > best.obj_i):
			best = s
	return best.anchor if best else base_pos


func _process(dt: float) -> void:
	if _done:
		return
	_wave_t -= dt
	if _wave_t <= 0.0:
		_wave_t = _rng.randf_range(WAVE_T.x, WAVE_T.y) * (1.8 if captain_down else 1.0)
		_wave()
	_fire_t -= dt
	if _fire_t <= 0.0:
		_fire_t = FIRE_T
		_shoot_berm()
	# Air support: a gunship orbits the front for a while, then leaves.
	if gunship and is_instance_valid(gunship) and not gunship.is_destroyed and not gunship.leaving:
		_gun_stay -= dt
		if _gun_stay <= 0.0:
			gunship.leave()
	else:
		_gun_t -= dt
		if _gun_t <= 0.0 and reserves > 0 and not captain_down:
			_gun_t = _rng.randf_range(GUNSHIP_T.x, GUNSHIP_T.y)
			_gun_stay = GUNSHIP_STAY
			gunship = Gunship.create_patrol(_front_pos())
			world.add_child(gunship)
	_check_t -= dt
	if _check_t > 0.0:
		return
	_check_t = 0.4
	# Threat marks: a red disc under every attacker close enough to be shooting at the corner.
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s == null or s.role != Soldier.Role.MILITARY or s.hold_post:
			continue
		var near := not s.down and not s.mounted and s.global_position.distance_to(goal) < FIRE_RANGE
		var disc := s.get_node_or_null("Threat") as MeshInstance3D
		if near and disc == null:
			disc = _threat_disc()
			s.add_child(disc)
		elif disc:
			disc.visible = near
	# Operatives: an attacker in reach takes one.
	for i in operatives.size():
		var op := operatives[i]
		if op == null or not is_instance_valid(op) or op.down:
			continue
		for n in get_tree().get_nodes_in_group("soldiers"):
			var s := n as Soldier
			if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post and not s.mounted \
					and s.global_position.distance_to(op.global_position) < take_r:
				var away := op.global_position - s.global_position
				away.y = 0.0
				op.knock(away.normalized() * 6.0 + Vector3.UP * 7.0)
				lost += 1
				operative_lost.emit(op_names[i])
				break
	var standing_ops: Array[Soldier] = []
	for op in operatives:
		if op and is_instance_valid(op) and not op.down:
			standing_ops.append(op)
	if standing_ops.is_empty():
		_done = true
		breached.emit()
		return
	# Squads over the berm go for the nearest man still standing.
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench and s.obj_i >= s.objectives.size() and s._hold_t > 100.0 and s.state != Squad.State.SCATTER:
			var best: Soldier = standing_ops[0]
			for op in standing_ops:
				if op.global_position.distance_to(s.anchor) < best.global_position.distance_to(s.anchor):
					best = op
			s.anchor = best.global_position + Vector3(_rng.randf_range(-2.0, 2.0), 0, -2.5)
			s.state = Squad.State.ADVANCE
			s._hold_t = 8.0
			s._assign()
	if reserves <= 0 and attackers_alive() == 0 and not _riding():
		_done = true
		held.emit()
