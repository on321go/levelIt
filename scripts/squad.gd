class_name Squad
extends Node
## A fire team of 4–6 Soldiers tethered to cover. HOLD at the anchor; ADVANCE on
## foot toward a recent blast (blasts attract squads — more targets); FALLBACK
## when suppressed (two blasts in five seconds near the anchor) to cover farther
## from the blast and nearer the compound; SCATTER when there's no cover left.
## The compound squad switches to ESCORT when the HVT evacuates and rings him,
## two men on the scope-camera side so bodyguards eat sniper rounds.

enum State { HOLD, ADVANCE, FALLBACK, SCATTER, ESCORT }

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

var _claims: Dictionary = {}          # Soldier -> CoverRegistry.CoverPoint
var _blast_times: Array[float] = []
var _last_blast := Vector3.INF
var _last_blast_t := -INF
var _hold_t := 0.0
var _scatter_t := 0.0
var _escort_t := 0.0
var _cover: CoverRegistry = null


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
	s._hold_t = randf_range(12.0, 25.0)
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


## Called by Main.explode for every blast.
func on_blast(pos: Vector3, _radius: float) -> void:
	var t := _now()
	_last_blast = pos
	_last_blast_t = t
	if state == State.ESCORT:
		return
	if pos.distance_to(anchor) > 14.0:
		return
	_blast_times.append(t)
	while not _blast_times.is_empty() and t - _blast_times[0] > 5.0:
		_blast_times.pop_front()
	if _blast_times.size() >= 2:
		_blast_times.clear()
		_fallback(pos)


func _fallback(from: Vector3) -> void:
	var here := anchor.distance_to(from)
	var p: CoverRegistry.CoverPoint = null
	if _cover:
		p = _cover.best(func(c: CoverRegistry.CoverPoint) -> float:
			var d_blast := c.pos.distance_to(from)
			var d_anchor := c.pos.distance_to(anchor)
			if d_blast < here + 3.0 or d_anchor > 30.0:
				return -INF
			return d_blast - 0.5 * c.pos.distance_to(compound))
	if p == null:
		_scatter(from)
		return
	anchor = p.pos
	state = State.FALLBACK
	_hold_t = randf_range(15.0, 30.0)
	_assign()


func _scatter(from: Vector3) -> void:
	_release_claims()
	state = State.SCATTER
	_scatter_t = 4.5
	for m in _alive():
		m.panic(from)


## Base squads walk a loose loop around their building between holds.
func _patrol() -> void:
	var a := randf() * TAU
	anchor = base + Vector3(cos(a), 0, sin(a)) * randf_range(4.5, 7.0)
	state = State.ADVANCE
	_assign()


func _advance_toward(pos: Vector3) -> void:
	var p: CoverRegistry.CoverPoint = null
	if _cover:
		p = _cover.best(func(c: CoverRegistry.CoverPoint) -> float:
			var d := c.pos.distance_to(pos)
			if d < 4.0 or d > 12.0 or c.pos.distance_to(anchor) > 35.0:
				return -INF
			return -d)
	if p == null:
		return
	anchor = p.pos
	state = State.ADVANCE
	_hold_t = randf_range(15.0, 30.0)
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
				_hold_t = randf_range(12.0, 25.0)
				_assign()
		State.HOLD, State.ADVANCE, State.FALLBACK:
			_hold_t -= dt
			if _hold_t <= 0.0:
				_hold_t = randf_range(12.0, 25.0)
				if _now() - _last_blast_t < 30.0 and _last_blast.distance_to(anchor) > 8.0:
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
