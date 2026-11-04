class_name Chunk
extends RigidBody3D
## One piece of a fracturable structure (pillar, wall, slab, roof) or a loose
## prop (fence rail, hedge, tree). Starts frozen as static geometry; released
## into Jolt when it's hit hard enough or its building fails. Can burn.

enum Kind { PILLAR, WALL, SLAB, ROOF, DECOR }

const FAST_BURN := 1.6   # thermite burn-through time
const DEBRIS_MASS := 2.0   # released pieces at least this heavy (tall buildings only) hurt what they hit
const DEBRIS_P_MIN := 10.0 # mass × speed below this is a bump, not a hit
static var debris_contacts := 0   # smoke diagnostics: contact reports from falling pieces
static var debris_hits := 0
static var debris_dmg := 0.0
static var debris_targets: Dictionary = {}   # Building → damage dealt (diagnostics)
static var debris_per_chunk: Dictionary = {}   # Chunk → [damage, hits] (diagnostics)
const DEBRIS_HITS := 4     # hits one piece can deal before it's spent

signal lost(chunk: Chunk)   # shattered or burnt through (owners other than Building listen)

var kind: Kind = Kind.WALL
var building: Building = null
var floor_idx := 0
var hp := 1.0
var flammable := true
var burning := false
var released := false

var _dead := false
var _burn_t := 0.0
var _spread_t := 0.0
var _check_t := 0.0
var _landed_fire := false
var _fast := false          # thermite: short burn, eager spread
var _flame: GPUParticles3D = null
var _fire_grid: FireGrid = null
var _home: Building = null   # the building this piece fell off (its own chunks are never debris targets)
var _hits_left := 0
var _prev_v := Vector3.ZERO   # velocity before the last step: contacts are reported after the solver has killed it


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	can_sleep = true
	add_to_group("chunks")
	_check_t = randf() * 0.5


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func release(impulse: Vector3 = Vector3.ZERO) -> void:
	if released:
		return
	released = true
	if building:
		building.show_chunk(self)   # back to its own meshes; the bake drops it
		if building.tall and mass >= DEBRIS_MASS:
			# Falling tower pieces damage the frozen chunks of *other* buildings
			# (2026-11-04, Downtown dominoes). Light pieces and low buildings don't.
			_home = building
			_hits_left = DEBRIS_HITS
			contact_monitor = true
			max_contacts_reported = 4
			body_entered.connect(_on_body_entered)
	freeze = false
	# Set velocities directly: an impulse applied in the unfreeze frame can be
	# swallowed by Jolt (same issue as Soldier.knock), and a swallowed impulse
	# also leaves the body unactivated, i.e. a whole collapse that never moves.
	if impulse != Vector3.ZERO:
		linear_velocity = impulse / maxf(mass, 0.1)
		angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * impulse.length() * 0.15 / maxf(mass, 0.1)
	else:
		linear_velocity = Vector3(0, -0.5, 0)
	sleeping = false
	Game.register_debris(self)
	get_tree().create_timer(9.0 + randf() * 4.0).timeout.connect(_fade_out)


func damage(amount: float, from: Vector3, power: float, debris := false) -> void:
	if _dead:
		return
	hp -= amount
	if hp <= 0.0:
		shatter(from, power, debris)


func shatter(from: Vector3, power: float, debris := false) -> void:
	if _dead:
		return
	_dead = true
	var dir := global_position - from
	dir.y = absf(dir.y) + 1.5
	release(dir.normalized() * power * mass * 3.0)
	if building:
		building.on_chunk_lost(self, from, debris)
		building = null


## A falling tower piece landed on something. If it's a frozen chunk of another
## building and we're moving with enough momentum, it takes damage (deferred:
## we're inside the physics step's contact report).
func _on_body_entered(body: Node) -> void:
	if _hits_left <= 0:
		return
	var o := body as Chunk
	if o == null or o.released or o.building == null or o.building == _home:
		return
	debris_contacts += 1
	var p := mass * maxf(_prev_v.length(), linear_velocity.length())
	if p < DEBRIS_P_MIN:
		return
	_hits_left -= 1
	var amount := clampf(p / 12.0, 0.6, 2.2)
	debris_hits += 1
	debris_dmg += amount
	debris_targets[o.building] = float(debris_targets.get(o.building, 0.0)) + amount
	var rec: Array = debris_per_chunk.get(o, [0.0, 0])
	rec[0] = float(rec[0]) + amount
	rec[1] = int(rec[1]) + 1
	debris_per_chunk[o] = rec
	o.call_deferred("damage", amount, global_position, 0.9, true)
	lost.emit(self)
	Game.add(10)


## `fast` is thermite: the piece burns through in a couple of seconds (and
## spreads at once) instead of smouldering for ten.
func ignite(fast := false) -> void:
	if burning:
		if fast and not _fast:
			_fast = true
			_burn_t = minf(_burn_t, FAST_BURN + randf() * 0.6)
			_spread_t = minf(_spread_t, 0.3)
		return
	if not flammable or _dead and released:
		return
	burning = true
	_fast = fast
	if building:
		building.show_chunk(self)   # charred piece draws itself from here on
		building.notify_damage()
	_burn_t = (FAST_BURN + randf() * 0.6) if fast else (10.0 + randf() * 6.0)
	_spread_t = 0.3 if fast else 2.0
	var mi := get_node_or_null("Mesh") as MeshInstance3D
	if mi:
		mi.material_override = Palette.mat(Palette.CHAR)
	_flame = FirePool.make_flame(0.8)
	if _flame:
		add_child(_flame)
		_flame.position = Vector3(0, 0.3, 0)
	Game.add(5)


func _physics_process(dt: float) -> void:
	if _hits_left > 0:
		_prev_v = linear_velocity
	if burning:
		_burn_t -= dt
		_spread_t -= dt
		if _spread_t <= 0.0:
			_spread_t = 0.4 if _fast else 3.2
			_spread_fire()
		if _burn_t <= 0.0:
			_burn_through()
			return
		if released and not _landed_fire and linear_velocity.length() < 0.6:
			_landed_fire = true
			var g := _grid()
			if g and randf() < 0.3:
				g.ignite(global_position, 0.8)
	elif not released and floor_idx == 0 and flammable:
		_check_t -= dt
		if _check_t <= 0.0:
			_check_t = 0.5
			var g := _grid()
			if g and g.is_burning_at(global_position):
				ignite()


func _spread_fire() -> void:
	# A thermite piece is a blowtorch for its short life: it lights neighbours
	# (which then burn at the normal slow rate) far more readily.
	var chance := 0.55 if _fast else 0.18
	if building:
		for c in building.chunks:
			if c != self and is_instance_valid(c) and not c.burning \
					and c.global_position.distance_to(global_position) < 2.6:
				if randf() < chance:
					c.ignite()
					break
	var g := _grid()
	if g and randf() < (0.5 if _fast else 0.1):
		g.ignite(global_position, 0.7)


func _burn_through() -> void:
	burning = false
	if _flame:
		_flame.emitting = false
	if _dead:
		return
	_dead = true
	release(Vector3.UP * mass * 1.5)
	if building:
		building.on_chunk_lost(self)
		building = null
	lost.emit(self)
	Game.add(10)


func _fade_out() -> void:
	if not is_inside_tree():
		return
	Game.unregister_debris(self)
	collision_layer = 0
	collision_mask = 0
	var mi := get_node_or_null("Mesh")
	var tw := create_tween()
	if mi:
		tw.tween_property(mi, "scale", Vector3.ONE * 0.01, 0.6)
	else:
		tw.tween_interval(0.1)
	tw.tween_callback(queue_free)
