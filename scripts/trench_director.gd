class_name TrenchDirector
extends Node
## The attack on the trench line. A finite pool of infantry feeds out of the
## base at the top of the map in waves — foot squads and truck/APC deliveries
## down the lanes — each squad working the trench lines toward the operatives'
## berm (Squad.trench). Reports the front (how far down the lead squad is),
## the reserves, operatives lost, and the end: `held` when the pool is spent
## and the field is clear, `breached` when the last operative is taken.

signal held
signal breached
signal operative_lost(name: String)

const WAVE_T := Vector2(13.0, 19.0)     # seconds between waves
const FIRST_WAVE := 5.0
const SQUAD_N := Vector2i(4, 6)
const TAKE_R := 4.5                     # an enemy this close to an operative takes him
const DELIVERY_EVERY := 2               # every Nth wave rides a truck/APC if one is home

var reserves := 90
var lines: Array[float] = []            # trench line z, top (enemy) → bottom
var lanes: Array[float] = []            # road x
var base_z := 64.0
var berm_z := -70.0
var operatives: Array[Soldier] = []
var op_names: Array[String] = []
var trucks: Array[Vehicle] = []
var cover: CoverRegistry = null
var world: Node3D = null
var waves := 0
var lost := 0
var _wave_t := FIRST_WAVE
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


## Objectives for a squad advancing down lane `x`: every trench line, then the berm.
func _objectives(x: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	for z in lines:
		out.append(Vector3(x + _rng.randf_range(-6.0, 6.0), 0, z))
	out.append(Vector3(x + _rng.randf_range(-4.0, 4.0), 0, berm_z + 3.0))
	return out


func _spawn_squad(at: Vector3, n: int, lane_x: float, from_line := 0) -> Squad:
	var sq := Squad.create(world, cover, at, n, Vector3(0, 0, berm_z))
	sq.trench = true
	sq.objectives = _objectives(lane_x)
	sq.obj_i = from_line
	sq._hold_t = _rng.randf_range(2.0, 5.0)
	reserves = maxi(reserves - n, 0)
	return sq


func _wave() -> void:
	if reserves <= 0:
		return
	waves += 1
	var n := mini(_rng.randi_range(SQUAD_N.x, SQUAD_N.y), reserves)
	var lane: float = lanes[_rng.randi() % lanes.size()]
	if waves % DELIVERY_EVERY == 0:
		for v in trucks:
			if is_instance_valid(v) and not v._dead and v.at_home() and (v.squad == null or not is_instance_valid(v.squad)):
				# Ride: the squad mounts at the motor pool, the truck drops it at the
				# current front on its lane (one line past the lead squad's line).
				var vx := v.park_pos.x
				var front_i := _front_line_index()
				var drop_z: float = lines[mini(front_i, lines.size() - 1)]
				var cap := 8 if v.kind == Vehicle.Kind.APC else 6
				var sq := _spawn_squad(v.park_pos + Vector3(2.0, 0, 2.0), mini(cap, reserves), vx, mini(front_i, lines.size() - 1))
				sq.vehicle = v
				v.squad = sq
				v.drop_pos = Vector3(vx, 0, drop_z + 4.0)
				v._t = 1.5
				return
	_spawn_squad(Vector3(lane + _rng.randf_range(-8.0, 8.0), 0, base_z), n, lane)


## Index of the line the lead squad has reached (0 = none yet).
func _front_line_index() -> int:
	var best := 0
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench:
			best = maxi(best, s.obj_i)
	return best


## 0 = nothing past the base, 1 = at the berm.
func front() -> float:
	var best := 0.0
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post and not s.mounted:
			best = maxf(best, clampf((base_z - s.global_position.z) / (base_z - berm_z), 0.0, 1.0))
	return best


func attackers_alive() -> int:
	var k := 0
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.down and not s.hold_post:
			k += 1
	return k


func _process(dt: float) -> void:
	if _done:
		return
	_wave_t -= dt
	if _wave_t <= 0.0:
		_wave_t = _rng.randf_range(WAVE_T.x, WAVE_T.y)
		_wave()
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
	var standing := 0
	var standing_ops: Array[Soldier] = []
	for op in operatives:
		if op and is_instance_valid(op) and not op.down:
			standing += 1
			standing_ops.append(op)
	# Squads over the berm go for the nearest man still standing.
	if standing > 0:
		for n in get_tree().get_nodes_in_group("squads"):
			var s := n as Squad
			if s and s.trench and s.obj_i >= s.objectives.size() and s._hold_t > 100.0 and s.state != Squad.State.SCATTER:
				var best: Soldier = standing_ops[0]
				for op in standing_ops:
					if op.global_position.distance_to(s.anchor) < best.global_position.distance_to(s.anchor):
						best = op
				s.anchor = best.global_position + Vector3(_rng.randf_range(-2.0, 2.0), 0, 2.5)
				s.state = Squad.State.ADVANCE
				s._hold_t = 8.0
				s._assign()
	if standing == 0:
		_done = true
		breached.emit()
		return
	if reserves <= 0 and attackers_alive() == 0:
		var riding := false
		for v in trucks:
			if is_instance_valid(v) and v.squad != null and is_instance_valid(v.squad):
				riding = true
		if not riding:
			_done = true
			held.emit()
