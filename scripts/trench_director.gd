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

const WAVE_T := Vector2(14.0, 20.0)     # seconds between waves
const FIRST_WAVE := 6.0
const SQUAD_N := Vector2i(4, 6)
const TAKE_R := 4.5                     # an enemy this close to an operative takes him
const HELI_EVERY := 3                   # every Nth wave comes by helicopter
const GUNSHIP_T := Vector2(40.0, 60.0)  # seconds between air support visits
const GUNSHIP_STAY := 26.0

var reserves := 90
var paths: Array = []                   # Array[Array[Vector3]]: trench anchors muster → berm gap, one per route
var path_musters: Array[Vector3] = []   # where each route's squads muster (far corner / far edges)
var base_pos := Vector3(-30, 0, -30)    # the main muster (front meter's zero)
var half := 40.0
var operatives: Array[Soldier] = []
var op_names: Array[String] = []
var trucks: Array[Vehicle] = []
var cover: CoverRegistry = null
var roads: RoadNet = null
var world: Node3D = null
var waves := 0
var lost := 0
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
	var sq := Squad.create(world, cover, at, n, operatives[0].global_position if not operatives.is_empty() else Vector3.ZERO)
	sq.trench = true
	sq.objectives = path.duplicate()
	sq.obj_i = from_i
	sq._hold_t = _rng.randf_range(2.0, 5.0)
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
	if operatives.is_empty():
		return 0.0
	var goal := operatives[0].global_position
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
		_wave_t = _rng.randf_range(WAVE_T.x, WAVE_T.y)
		_wave()
	# Air support: a gunship orbits the front for a while, then leaves.
	if gunship and is_instance_valid(gunship) and not gunship.is_destroyed and not gunship.leaving:
		_gun_stay -= dt
		if _gun_stay <= 0.0:
			gunship.leave()
	else:
		_gun_t -= dt
		if _gun_t <= 0.0 and reserves > 0:
			_gun_t = _rng.randf_range(GUNSHIP_T.x, GUNSHIP_T.y)
			_gun_stay = GUNSHIP_STAY
			gunship = Gunship.create_patrol(_front_pos())
			world.add_child(gunship)
	_check_t -= dt
	if _check_t > 0.0:
		return
	_check_t = 0.4
	# Operatives: an attacker in reach takes one.
	for i in operatives.size():
		var op := operatives[i]
		if op == null or not is_instance_valid(op) or op.down:
			continue
		for n in get_tree().get_nodes_in_group("soldiers"):
			var s := n as Soldier
			if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post and not s.mounted \
					and s.global_position.distance_to(op.global_position) < TAKE_R:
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
