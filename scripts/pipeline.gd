class_name Pipeline
extends Node3D
## Fuel pipeline along a road edge: a run of pipe segments (DECOR Chunks on stub
## supports) with valve barrels along it and at both ends. Break or ignite any
## segment and the fire races down the line in both directions, lighting the
## ground it crosses and blowing every valve it reaches. Chains with everything.

const SEG_LEN := 2.4
const RACE_T := 0.35          # seconds per segment
const VALVE_EVERY := 6        # segments between valve barrels

var _segs: Array[Chunk] = []
var _valves: Dictionary = {}  # seg index -> Barrel
var _lit: Dictionary = {}     # seg index -> true once the race has handled it
var _front: Array[Array] = [] # [index, dir] race fronts
var _race_t := 0.0


## `toward_road`: unit vector from the pipe toward the road centre (valves go there).
static func create(world: Node3D, from: Vector3, to: Vector3, toward_road: Vector3, stats: Dictionary) -> Pipeline:
	var p := Pipeline.new()
	world.add_child(p)
	p._build(from, to, toward_road, stats)
	return p


func _build(from: Vector3, to: Vector3, toward_road: Vector3, stats: Dictionary) -> void:
	var dir := to - from
	dir.y = 0.0
	var length := dir.length()
	dir = dir.normalized()
	var n := maxi(2, int(length / SEG_LEN))
	var yaw := atan2(-dir.x, -dir.z)
	for i in n:
		var c := from + dir * (SEG_LEN * (i + 0.5))
		var seg := Chunk.new()
		seg.kind = Chunk.Kind.DECOR
		seg.mass = 1.5
		seg.hp = 0.5
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		var cm := CylinderMesh.new()
		cm.top_radius = 0.26
		cm.bottom_radius = 0.26
		cm.height = SEG_LEN * 0.98
		cm.radial_segments = 10
		mi.mesh = cm
		mi.rotation_degrees = Vector3(90, 0, 0)
		mi.material_override = Palette.mat(Palette.SCORCH)
		seg.add_child(mi)
		var cs := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = Vector3(0.52, 0.52, SEG_LEN * 0.98)
		cs.shape = bs
		seg.add_child(cs)
		var leg := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.14, 0.4, 0.14)
		leg.mesh = lm
		leg.position.y = -0.4
		leg.material_override = Palette.mat(Palette.CHAR)
		seg.add_child(leg)
		seg.position = c + Vector3(0, 0.6, 0)
		seg.rotation.y = yaw
		add_child(seg)
		seg.lost.connect(_on_seg_lost.bind(i))
		_segs.append(seg)
		if i % VALVE_EVERY == 0 or i == n - 1:
			var b := Barrel.create(c + toward_road * 0.85)   # valve on the sidewalk
			get_parent().add_child(b)
			_valves[i] = b
			stats["barrels"] = int(stats["barrels"]) + 1
			var wheel := MeshInstance3D.new()   # valve handwheel on the pipe
			var wm := TorusMesh.new()
			wm.inner_radius = 0.18
			wm.outer_radius = 0.3
			wm.rings = 10
			wm.ring_segments = 6
			wheel.mesh = wm
			wheel.position.y = 0.45
			wheel.material_override = Palette.mat(Palette.EMBER)
			seg.add_child(wheel)


func _on_seg_lost(_c: Chunk, i: int) -> void:
	_start(i)


func _start(i: int) -> void:
	if _lit.has(i):
		return
	_lit[i] = true
	_front.append([i - 1, -1])
	_front.append([i + 1, 1])
	Sfx.play("fuse", -6.0)


func _physics_process(dt: float) -> void:
	# Any segment that catches on its own (blast ignite, ground fire) starts a race.
	if _front.is_empty():
		for i in _segs.size():
			var s := _segs[i]
			if is_instance_valid(s) and s.burning and not _lit.has(i):
				_start(i)
				break
		return
	_race_t -= dt
	if _race_t > 0.0:
		return
	_race_t = RACE_T
	var next: Array[Array] = []
	for f in _front:
		var i: int = f[0]
		var d: int = f[1]
		if i < 0 or i >= _segs.size():
			continue
		_lit[i] = true
		var s := _segs[i]
		if is_instance_valid(s):
			s.ignite()
			if randf() < 0.5:
				s.damage(1.0, s.global_position + Vector3(0, -1.0, 0), 0.6)   # bursts: pipe flies
		var v: Variant = _valves.get(i)
		if v != null and is_instance_valid(v):
			(v as Barrel).light(0.2)
		next.append([i + d, d])
	_front = next
