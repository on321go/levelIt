class_name Squad
extends Node
## A fire team of 4–6 Soldiers tethered to cover. HOLD at the anchor; ADVANCE on
## foot toward a recent blast (blasts attract squads — more targets); FALLBACK
## when suppressed (two blasts in five seconds near the anchor) to cover farther
## from the blast and nearer the compound; SCATTER when there's no cover left.
## The compound squad switches to ESCORT when the HVT evacuates and rings him,
## two men on the scope-camera side so bodyguards eat sniper rounds.

enum State { HOLD, ADVANCE, FALLBACK, SCATTER, ESCORT, BOARDING, MOUNTED }

# --- tuning knobs -----------------------------------------------------------
const HOLD_TIME := Vector2(12.0, 25.0)      # between patrol legs / re-evaluations
const MOVE_HOLD := Vector2(15.0, 30.0)      # hold after an advance or fallback
const ADVANCE_RANGE := Vector2(4.0, 12.0)   # cover this far from the blast to advance to
const ADVANCE_LEASH := 35.0                 # never advance farther than this from the anchor
const ADVANCE_MEMORY := 30.0                # seconds a blast stays interesting
const SUPPRESS_R := 14.0                    # blasts this close to the anchor count
const SUPPRESS_N := 2                       # ...this many within SUPPRESS_WINDOW → fallback
const SUPPRESS_WINDOW := 5.0
const FALLBACK_LEASH := 30.0
const PATROL_RADIUS := Vector2(4.5, 7.0)
const SCATTER_TIME := 4.5
# Trench mode (the attack): take the objectives in order; advance once nothing
# has landed near the squad for MOMENTUM_T; two blasts in five seconds send it
# back one line.
const MOMENTUM_T := 10.0
const TRENCH_HOLD := Vector2(8.0, 14.0)
# ---------------------------------------------------------------------------

const RING: Array[Vector3] = [
	Vector3(1.0, 0, 0.9), Vector3(-1.0, 0, 0.9), Vector3(1.3, 0, -0.6),
	Vector3(-1.3, 0, -0.6), Vector3(0, 0, 1.4), Vector3(0, 0, -1.3),
]

var state: State = State.HOLD
var members: Array[Soldier] = []
var anchor := Vector3.ZERO
var compound := Vector3.ZERO
var escort_target: Hvt = null
var base := Vector3.INF          # patrol around this (base squads); INF = stay put
var vehicle: Vehicle = null      # transport, if any
var trench := false              # the attack: objectives drive the FSM instead of blasts/patrols
var objectives: Array[Vector3] = []   # anchors to take in order (toward the player)
var obj_i := 0                   # index of the *next* objective
var officer: Soldier = null      # trench: the leader; his death routs the squad and slows it after
var leaderless := false
var _last_near_t := -INF         # last blast within SUPPRESS_R of the anchor

var _claims: Dictionary = {}          # Soldier -> CoverRegistry.CoverPoint
var _blast_times: Array[float] = []
var _last_blast := Vector3.INF
var _last_blast_t := -INF
var _hold_t := 0.0
var _scatter_t := 0.0
var _escort_t := 0.0
var _cover: CoverRegistry = null
var _fire_t := 0.0
var _fire_grid: FireGrid = null


static func create(world: Node3D, cover: CoverRegistry, at: Vector3, n: int, compound_pos: Vector3) -> Squad:
	var s := Squad.new()
	s._cover = cover
	s.anchor = at
	s.compound = compound_pos
	s.add_to_group("squads")
	world.add_child(s)
	for i in n:
		var a := i * TAU / n
		var sol := Soldier.create(Soldier.Role.MILITARY, at + Vector3(cos(a), 0, sin(a)) * 2.4)
		sol.squad = s
		world.add_child(sol)
		s.members.append(sol)
	s._hold_t = randf_range(HOLD_TIME.x, HOLD_TIME.y)
	s._assign()
	return s


func _now() -> float:
	return Time.get_ticks_msec() * 0.001


func _alive() -> Array[Soldier]:
	var out: Array[Soldier] = []
	for m in members:
		if is_instance_valid(m) and not m.down:
			out.append(m)
	members = out
	return out


func _release_claims() -> void:
	for k in _claims:
		var p := _claims[k] as CoverRegistry.CoverPoint
		if p:
			p.claims = maxi(p.claims - 1, 0)
	_claims.clear()


## Give every living member a cover point near the anchor, or a ring slot.
func _assign() -> void:
	_release_claims()
	var i := 0
	for m in _alive():
		var p: CoverRegistry.CoverPoint = null
		if _cover:
			p = _cover.best(func(c: CoverRegistry.CoverPoint) -> float:
				var d := c.pos.distance_to(anchor)
				return -d if d <= 7.0 else -INF)
		var slot: Vector3
		if p:
			p.claims += 1
			_claims[m] = p
			slot = p.pos
		else:
			slot = anchor + _ring_slot(i)
		m.assign(slot, anchor)
		i += 1


## Spiral of standing slots for men without cover (big base squads).
func _ring_slot(i: int) -> Vector3:
	var a := i * 2.399963  # golden angle: no two men on the same bearing
	var r := 1.8 + 0.55 * sqrt(float(i))
	return Vector3(cos(a), 0, sin(a)) * r


# ---------------------------------------------------------------- transport

func all_within(pos: Vector3, r: float) -> bool:
	for m in _alive():
		var d := m.global_position - pos
		d.y = 0.0
		if d.length() > r:
			return false
	return true


## Unload around `pos`: men appear either side of the truck, then take cover.
func deploy_at(pos: Vector3, heading: Vector3) -> void:
	var right := Vector3(-heading.z, 0, heading.x)
	var i := 0
	for m in _alive():
		var side := 1.0 if i % 2 == 0 else -1.0
		@warning_ignore("integer_division")
		var along := float(i / 2) * 0.8 - 1.2
		m.set_mounted(false, pos + right * side * 1.5 + heading * along)
		i += 1
	anchor = pos
	state = State.HOLD
	_hold_t = randf_range(TRENCH_HOLD.x, TRENCH_HOLD.y) if trench else 999.0   # the truck decides when we move
	_assign()


## Run back to the truck.
func board(v: Vehicle) -> void:
	_release_claims()
	state = State.BOARDING
	var i := 0
	for m in _alive():
		m.assign(v.global_position + Vector3(randf_range(-0.6, 0.6), 0, randf_range(-0.6, 0.6)), Vector3.INF, true)
		i += 1


func mount_into(_v: Vehicle) -> void:
	_release_claims()
	state = State.MOUNTED
	for m in _alive():
		m.set_mounted(true)


## Truck destroyed with us inside: everyone out, the hard way.
func eject(from: Vector3) -> void:
	_release_claims()
	state = State.SCATTER
	_scatter_t = 4.0
	for m in _alive():
		var a := randf() * TAU
		m.set_mounted(false, from + Vector3(cos(a), 0, sin(a)) * 0.8)
		m.knock(Vector3(cos(a), 0, sin(a)) * randf_range(6.0, 10.0) + Vector3.UP * randf_range(8.0, 12.0))
	vehicle = null


## Called by Main.explode for every blast.
func on_blast(pos: Vector3, _radius: float) -> void:
	var t := _now()
	_last_blast = pos
	_last_blast_t = t
	if state in [State.ESCORT, State.MOUNTED, State.BOARDING]:
		return
	if pos.distance_to(anchor) > SUPPRESS_R:
		return
	_last_near_t = t
	_blast_times.append(t)
	while not _blast_times.is_empty() and t - _blast_times[0] > SUPPRESS_WINDOW:
		_blast_times.pop_front()
	if _blast_times.size() >= (1 if trench else SUPPRESS_N):   # in a trench, one near miss is enough: back to the last line
		_blast_times.clear()
		_fallback(pos)


func _fallback(from: Vector3) -> void:
	if trench:
		# Back one line (the first line holds: nowhere behind it but the base).
		if obj_i >= 2:
			obj_i -= 1
			anchor = objectives[obj_i - 1]
			state = State.FALLBACK
		_hold_t = randf_range(MOVE_HOLD.x, MOVE_HOLD.y)
		_assign()
		return
	var here := anchor.distance_to(from)
	var p: CoverRegistry.CoverPoint = null
	if _cover:
		p = _cover.best(func(c: CoverRegistry.CoverPoint) -> float:
			var d_blast := c.pos.distance_to(from)
			var d_anchor := c.pos.distance_to(anchor)
			if d_blast < here + 3.0 or d_anchor > FALLBACK_LEASH:
				return -INF
			return d_blast - 0.5 * c.pos.distance_to(compound))
	if p == null:
		_scatter(from)
		return
	anchor = p.pos
	state = State.FALLBACK
	_hold_t = randf_range(MOVE_HOLD.x, MOVE_HOLD.y)
	_assign()


func _scatter(from: Vector3) -> void:
	_release_claims()
	state = State.SCATTER
	_scatter_t = SCATTER_TIME
	for m in _alive():
		m.panic(from)


func _cover_burning() -> bool:
	if _fire_grid.is_burning_at(anchor):
		return true
	for k in _claims:
		var p := _claims[k] as CoverRegistry.CoverPoint
		if p and _fire_grid.is_burning_at(p.pos):
			return true
	return false


## Trench mode: one member becomes the officer (red cap). Dropping him routs the
## squad a trench and it advances at a crawl afterwards; a sniper round on him pays.
func promote_officer() -> void:
	var alive := _alive()
	if alive.is_empty():
		return
	officer = alive[randi() % alive.size()]
	officer.promote()


func _rout() -> void:
	var sniped := is_instance_valid(officer) and officer.sniped
	var at := officer.global_position if is_instance_valid(officer) else anchor
	officer = null
	leaderless = true
	_blast_times.clear()
	_last_near_t = _now()                 # momentum lost
	_fallback(anchor)
	_hold_t = randf_range(MOVE_HOLD.x, MOVE_HOLD.y) * 1.5
	var d := get_tree().get_first_node_in_group("director") as TrenchDirector
	if d:
		d.on_officer_killed(sniped, at)


## Trench mode: move up to the next objective (a trench line, then the berm).
func _take_next() -> void:
	if obj_i >= objectives.size():
		_hold_t = 999.0   # at the berm: the director points us at the next operative
		return
	anchor = objectives[obj_i]   # the trench itself: cover points sit along it
	obj_i += 1
	state = State.ADVANCE
	_hold_t = randf_range(TRENCH_HOLD.x, TRENCH_HOLD.y) * (1.6 if leaderless else 1.0)
	_assign()


## How far along the attack this squad is (0 = base, 1 = the berm).
func progress() -> float:
	if objectives.is_empty():
		return 0.0
	return clampf(float(obj_i - 1) / float(objectives.size() - 1), 0.0, 1.0) if obj_i > 0 else 0.0


## Base squads walk a loose loop around their building between holds.
func _patrol() -> void:
	var a := randf() * TAU
	anchor = base + Vector3(cos(a), 0, sin(a)) * randf_range(PATROL_RADIUS.x, PATROL_RADIUS.y)
	state = State.ADVANCE
	_assign()


func _advance_toward(pos: Vector3) -> void:
	var p: CoverRegistry.CoverPoint = null
	if _cover:
		p = _cover.best(func(c: CoverRegistry.CoverPoint) -> float:
			var d := c.pos.distance_to(pos)
			if d < ADVANCE_RANGE.x or d > ADVANCE_RANGE.y or c.pos.distance_to(anchor) > ADVANCE_LEASH:
				return -INF
			return -d)
	if p == null:
		return
	anchor = p.pos
	state = State.ADVANCE
	_hold_t = randf_range(MOVE_HOLD.x, MOVE_HOLD.y)
	_assign()


func _process(dt: float) -> void:
	var alive := _alive()
	if alive.is_empty():
		_release_claims()
		queue_free()
		return
	if escort_target and is_instance_valid(escort_target) and not escort_target.down \
			and escort_target.state in [Hvt.State.EVACUATE, Hvt.State.WAITING, Hvt.State.STRANDED]:
		if state != State.ESCORT:
			_release_claims()
			state = State.ESCORT
		_escort(dt, alive)
		return
	match state:
		State.MOUNTED, State.BOARDING:
			pass   # the Vehicle drives these
		State.ESCORT:
			# HVT resolved: hold where we stand.
			anchor = alive[0].global_position
			state = State.HOLD
			_hold_t = 999.0
			_assign()
		State.SCATTER:
			_scatter_t -= dt
			if _scatter_t <= 0.0:
				var p: CoverRegistry.CoverPoint = _cover.nearest_free(alive[0].global_position, 40.0) if _cover else null
				anchor = p.pos if p else alive[0].global_position
				state = State.HOLD
				_hold_t = randf_range(HOLD_TIME.x, HOLD_TIME.y)
				_assign()
		State.HOLD, State.ADVANCE, State.FALLBACK:
			_hold_t -= dt
			# Cover on fire (thermite's job): leave it — a trench back, or cover
			# away from the flames. Rate-limited; the panic is per man.
			_fire_t -= dt
			if _fire_t <= 0.0:
				_fire_t = 0.6
				if _fire_grid == null or not is_instance_valid(_fire_grid):
					_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
				if _fire_grid and _cover_burning():
					_fire_t = 4.0
					_fallback(anchor)
					return
			if trench:
				if officer and (not is_instance_valid(officer) or officer.down):
					_rout()
					return
				if _hold_t <= 0.0 and _now() - _last_near_t > MOMENTUM_T:
					_take_next()
				return
			if _hold_t <= 0.0:
				_hold_t = randf_range(HOLD_TIME.x, HOLD_TIME.y)
				if _now() - _last_blast_t < ADVANCE_MEMORY and _last_blast.distance_to(anchor) > 8.0:
					_advance_toward(_last_blast)
				elif base != Vector3.INF:
					_patrol()
			# Lost cover (chunk blown away) → re-seat on what's left.
			for m in alive:
				var p := _claims.get(m) as CoverRegistry.CoverPoint
				if p and not p.alive():
					_assign()
					break


func _escort(dt: float, alive: Array[Soldier]) -> void:
	_escort_t -= dt
	if _escort_t > 0.0:
		return
	_escort_t = 0.3
	var hp := escort_target.global_position
	# Face the ring toward whoever is looking: the scope camera when sniping,
	# else the main camera. Slots 0/1 sit on that side and block the shot.
	var cam := get_viewport().get_camera_3d()
	var toward := Vector3(0, 0, 1)
	if cam:
		toward = cam.global_position - hp
		toward.y = 0.0
		toward = toward.normalized() if toward.length() > 0.01 else Vector3(0, 0, 1)
	var basis := Basis(Vector3.UP, atan2(toward.x, toward.z))
	var i := 0
	for m in alive:
		var off := basis * RING[i % RING.size()]
		m.assign(hp + off, hp, true)
		i += 1
