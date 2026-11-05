class_name Soldier
extends RigidBody3D
## Low-poly figure with a tiny FSM. Kinematic-frozen while alive (we move it by
## hand), real rigid body once knocked (ragdoll). Engineers chase fires and put
## them out; infantry wander, panic away from blasts, and bail if they stand on
## a burning tile. Squad members are told where to stand by their Squad
## (FORM → HOLD, crouched at cover) and go back to it after a panic.

enum Role { INFANTRY, ENGINEER, MILITARY }  # INFANTRY = civilians in shirts; MILITARY = squads in green
enum State { IDLE, WANDER, PANIC, WORK, RAGDOLL, FORM, HOLD }

const WALK := 2.0
const RUN := 4.6

var role: Role = Role.INFANTRY
var state: State = State.IDLE
var home := Vector3.ZERO
var target := Vector3.ZERO
var speed := WALK
var down := false
var squad: Squad = null          # set by Squad.create; drives FORM/HOLD
var hold_post := false           # trench line operatives: stand where placed, never wander
var mounted := false             # riding in a Vehicle: hidden, no collision, no FSM
var officer := false             # trench line: the squad's leader (red cap); dropping him routs the squad
var sniped := false              # the round that dropped him was a sniper round (scope/HVT window)
var _face_from := Vector3.INF    # at cover: face away from this point
var _slot := Vector3.INF

var _t := 0.0
var _fire_check := 0.0
var ablaze := 0.0            # seconds left running on fire before he drops (thermite / burning ground)
var _ablaze_fx: Node3D = null
var _trail_t := 0.0
var _fire_grid: FireGrid = null
var _visual: Node3D = null


static func create(r: Role, pos: Vector3) -> Soldier:
	var s := Soldier.new()
	s.role = r
	s.mass = 0.5
	s.linear_damp = 0.0
	s.angular_damp = 0.3
	# Body types: mostly slim, some average, the occasional big guy.
	var roll := randf()
	var girth := 0.11 if roll < 0.55 else (0.15 if roll < 0.85 else 0.22)
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = maxf(girth, 0.14)
	cap.height = 0.9
	col.shape = cap
	s.add_child(col)

	var vis := Node3D.new()
	vis.name = "Visual"
	s.add_child(vis)
	var body := MeshInstance3D.new()
	var bm := CapsuleMesh.new()
	bm.radius = girth
	bm.height = 0.72
	body.mesh = bm
	body.position.y = -0.08
	var shirt: Color = Palette.SHIRTS[randi() % Palette.SHIRTS.size()]
	if r == Role.ENGINEER:
		shirt = Palette.ENGINEER
	elif r == Role.MILITARY:
		shirt = Palette.ARMY
	body.material_override = Palette.mat(shirt)
	vis.add_child(body)
	var legs := MeshInstance3D.new()
	var lm := CapsuleMesh.new()
	lm.radius = girth * 0.95
	lm.height = 0.4
	legs.mesh = lm
	legs.position.y = -0.3
	legs.material_override = Palette.mat(Palette.ARMY_PANTS if r == Role.MILITARY else Palette.PANTS[randi() % Palette.PANTS.size()])
	vis.add_child(legs)
	var head := MeshInstance3D.new()
	var hm := SphereMesh.new()
	hm.radius = 0.14
	hm.height = 0.28
	head.mesh = hm
	head.position.y = 0.4
	head.material_override = Palette.mat(Palette.SKIN)
	vis.add_child(head)
	if r == Role.ENGINEER:
		var hat := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.1
		cm.bottom_radius = 0.18
		cm.height = 0.1
		hat.mesh = cm
		hat.position.y = 0.52
		hat.material_override = Palette.mat(Palette.ENGINEER)
		vis.add_child(hat)
	elif r == Role.MILITARY:
		var helmet := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.165
		sm.height = 0.2
		sm.is_hemisphere = true
		sm.radial_segments = 10
		sm.rings = 4
		helmet.mesh = sm
		helmet.position.y = 0.42
		helmet.material_override = Palette.mat(Palette.HELMET)
		vis.add_child(helmet)
	s.position = pos + Vector3(0, 0.46, 0)
	return s


func _ready() -> void:
	freeze = true
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	add_to_group("soldiers")
	home = global_position
	_visual = get_node("Visual")
	_fire_check = randf() * 0.5
	_pick_wander()


func _grid() -> FireGrid:
	if _fire_grid == null or not is_instance_valid(_fire_grid):
		_fire_grid = get_tree().get_first_node_in_group("fire_grid") as FireGrid
	return _fire_grid


func set_mounted(on: bool, at: Vector3 = Vector3.INF) -> void:
	mounted = on
	visible = not on
	collision_layer = 0 if on else 1
	collision_mask = 0 if on else 1
	if not on and at != Vector3.INF:
		global_position = Vector3(at.x, global_position.y, at.z)
		var g := _grid()
		if g:
			global_position.y = g.height_at(global_position) + 0.46
		state = State.HOLD
		_visual.position.y = 0.0


## Squad order: go stand at `slot`, then crouch facing away from `face_from`.
func assign(slot: Vector3, face_from: Vector3, run := false) -> void:
	if down:
		return
	_slot = Vector3(slot.x, global_position.y, slot.z)
	target = _slot
	_face_from = face_from
	speed = RUN if run else WALK
	if state != State.PANIC:
		state = State.FORM
		_t = 12.0


func _pick_wander() -> void:
	if squad:
		if _slot != Vector3.INF:
			target = _slot
		state = State.FORM
		_t = 12.0
		return
	target = home + Vector3(randf_range(-3.5, 3.5), 0, randf_range(-3.5, 3.5))
	target.y = global_position.y
	speed = WALK
	state = State.WANDER
	_t = randf_range(2.0, 5.0)


## Thermite / burning ground: he runs burning for a moment, lighting the ground
## he crosses, then goes down (the cartoon launch). Engineers are fireproof.
func catch_fire(from: Vector3) -> void:
	if down or mounted or ablaze > 0.0 or role == Role.ENGINEER:
		return
	ablaze = randf_range(1.2, 2.2)
	if hold_post:
		ablaze = 0.6   # an operative doesn't run; he just goes
	panic(from)
	_ablaze_fx = FirePool.make_flame(0.55, false)
	if _ablaze_fx:
		add_child(_ablaze_fx)
		_ablaze_fx.position = Vector3(0, 0.2, 0)
	Sfx.play("pop", -10.0, 0.3)


func panic(from: Vector3) -> void:
	if down:
		return
	var d := global_position - from
	d.y = 0.0
	if d.length() < 0.1:
		d = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
	target = global_position + d.normalized() * randf_range(6.0, 9.0)
	state = State.PANIC
	speed = RUN
	_t = randf_range(3.0, 5.0)


## Trench line: make this man the squad's officer — a red peaked cap in place of
## the helmet and a tag, so he reads at a glance in the scope and from above.
func promote() -> void:
	officer = true
	var vis := get_node("Visual") as Node3D
	for ch in vis.get_children():
		var mi := ch as MeshInstance3D
		if mi and mi.material_override == Palette.mat(Palette.HELMET):
			mi.queue_free()
	var cap := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.15
	cm.bottom_radius = 0.15
	cm.height = 0.1
	cm.radial_segments = 10
	cm.rings = 1
	cap.mesh = cm
	cap.position.y = 0.5
	cap.material_override = Palette.mat(Color("C8302A"))
	vis.add_child(cap)
	var brim := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.32, 0.03, 0.36)
	brim.mesh = bm
	brim.position.y = 0.455
	brim.material_override = Palette.mat(Color("1E1A18"))
	vis.add_child(brim)
	var tag := Label3D.new()
	tag.name = "Tag"
	tag.text = "OFFICER"
	tag.font_size = 32
	tag.pixel_size = 0.012
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.no_depth_test = true
	tag.modulate = Color(1.0, 0.35, 0.3, 0.9)
	tag.outline_size = 8
	tag.position = Vector3(0, 1.6, 0)
	add_child(tag)


func knock(impulse: Vector3) -> void:
	if down:
		return
	if mounted:
		set_mounted(false, global_position)
	down = true
	state = State.RAGDOLL
	if _ablaze_fx:
		_ablaze_fx.emitting = false
		_ablaze_fx.queue_free()
		_ablaze_fx = null
	ablaze = 0.0
	var tag := get_node_or_null("Tag")
	if tag:
		tag.queue_free()
	freeze = false
	sleeping = false
	gravity_scale = 0.55  # hang time: they should arc, not drop
	# Set velocity directly: an impulse applied the same frame a body unfreezes
	# can get swallowed, which is why people were barely moving.
	linear_velocity = impulse
	angular_velocity = Vector3(randf_range(-1, 1), randf_range(-1, 1), randf_range(-1, 1)) * 12.0
	Game.add(100, true, global_position)
	Sfx.play("thud", -6.0, 0.25)
	Game.register_debris(self)
	get_tree().create_timer(10.0 + randf() * 3.0).timeout.connect(_fade_out)


func _physics_process(dt: float) -> void:
	if down or mounted or hold_post:
		return
	_t -= dt
	if ablaze > 0.0:
		ablaze -= dt
		_trail_t -= dt
		var g := _grid()
		if g and _trail_t <= 0.0:
			_trail_t = 0.5
			g.ignite(global_position, 0.1)   # footprints: just the tile under him, ordinary fire
		if ablaze <= 0.0:
			if _ablaze_fx:
				_ablaze_fx.emitting = false
				_ablaze_fx.queue_free()
				_ablaze_fx = null
			Game.add(150, true, global_position)   # "cooked": on top of the knock's 100
			knock(Vector3(randf_range(-3, 3), 9.0, randf_range(-3, 3)))
			return
	_fire_check -= dt
	if _fire_check <= 0.0:
		_fire_check = 0.5
		var g := _grid()
		if g and role != Role.ENGINEER and ablaze <= 0.0 and g.is_burning_at(global_position):
			catch_fire(g.nearest_fire(global_position, 3.0) if g.nearest_fire(global_position, 3.0) != Vector3.INF else global_position)
	match state:
		State.IDLE:
			if _t <= 0.0:
				_pick_wander()
			_look_for_work()
		State.WANDER:
			_step(dt)
			if _t <= 0.0 or _flat_dist(target) < 0.3:
				state = State.IDLE
				_t = randf_range(1.0, 3.0)
			_look_for_work()
		State.PANIC:
			_step(dt)
			if _t <= 0.0 or _flat_dist(target) < 0.3:
				_pick_wander()
		State.FORM:
			_step(dt)
			if _flat_dist(target) < 0.25 or _t <= 0.0:
				state = State.HOLD
				_visual.position.y = -0.14  # crouch behind cover
				if _face_from != Vector3.INF:
					var away := global_position - _face_from
					if away.length() > 0.2:
						_visual.rotation.y = atan2(-away.x, -away.z)
		State.HOLD:
			if _flat_dist(target) > 0.6:
				state = State.FORM
				_t = 12.0
		State.WORK:
			var g := _grid()
			if g == null:
				_pick_wander()
				return
			if _flat_dist(target) > 1.6:
				_step(dt)
			else:
				g.extinguish(target, 2.2, dt)
				if not g.is_burning_near(target, 1.2):
					_t = 0.0
			if _t <= 0.0:
				var f := g.nearest_fire(global_position, 18.0)
				if f == Vector3.INF:
					_pick_wander()
				else:
					target = f
					_t = 2.0


func _look_for_work() -> void:
	if role != Role.ENGINEER:
		return
	var g := _grid()
	if g == null:
		return
	var f := g.nearest_fire(global_position, 18.0)
	if f != Vector3.INF:
		target = f
		state = State.WORK
		speed = RUN
		_t = 2.0


func _flat_dist(p: Vector3) -> float:
	var d := p - global_position
	d.y = 0.0
	return d.length()


func _step(dt: float) -> void:
	var d := target - global_position
	d.y = 0.0
	var dist := d.length()
	if dist < 0.02:
		return
	global_position += d / dist * minf(speed * dt, dist)
	var g := _grid()
	if g:
		global_position.y = g.height_at(global_position) + 0.46  # origin sits at the hips
	_visual.rotation.y = atan2(-d.x, -d.z)
	_visual.position.y = absf(sin(Time.get_ticks_msec() * 0.012 * (speed / WALK))) * 0.06


func _fade_out() -> void:
	if not is_inside_tree():
		return
	Game.unregister_debris(self)
	collision_layer = 0
	collision_mask = 0
	var tw := create_tween()
	tw.tween_property(_visual, "scale", Vector3.ONE * 0.01, 0.5)
	tw.tween_callback(queue_free)
