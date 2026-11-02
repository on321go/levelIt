class_name Pumpjack
extends Node3D
## Oil-field pumpjack: a nodding walking beam on an A-frame over a wellhead.
## Cosmetic motion in _process (no physics). Sits on a prop Chunk base, so a
## blast flings the whole thing, still nodding.

var _beam: Node3D
var _phase := 0.0
var _rate := 1.0


static func create(parent: Node3D, pos: Vector3, yaw: float, rng: RandomNumberGenerator) -> Pumpjack:
	var p := Pumpjack.new()
	p.position = pos
	p.rotation.y = yaw
	p._phase = rng.randf() * TAU
	p._rate = rng.randf_range(0.7, 1.1)
	p._build()
	parent.add_child(p)
	return p


func _build() -> void:
	var steel := Palette.mat(Palette.SCORCH)
	var red := Palette.mat(Palette.BARREL)
	# A-frame (samson post)
	for sx: float in [-1.0, 1.0]:
		var leg := _box(Vector3(0.18, 2.6, 0.18), Vector3(sx * 0.5, 1.3, 0.0), steel)
		leg.rotation.z = -sx * 0.22
	# Beam pivot at the top of the post; the beam nods about it.
	_beam = Node3D.new()
	_beam.position = Vector3(0, 2.55, 0)
	add_child(_beam)
	_box(Vector3(0.22, 0.28, 3.6), Vector3(0, 0, 0), red, _beam)             # walking beam
	_box(Vector3(0.7, 0.9, 0.3), Vector3(0, -0.35, -1.9), red, _beam)         # horsehead
	_box(Vector3(0.6, 0.6, 0.6), Vector3(0, -0.2, 1.75), steel, _beam)        # counterweight
	_box(Vector3(0.12, 1.4, 0.12), Vector3(0, -1.05, -1.9), steel, _beam)     # polished rod
	_box(Vector3(0.5, 0.5, 0.5), Vector3(0, 0.25, -1.9), steel)               # wellhead
	_box(Vector3(1.4, 0.5, 0.9), Vector3(0, 0.25, 1.4), steel)                # motor housing


func _box(size: Vector3, pos: Vector3, m: Material, parent: Node3D = null) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.material_override = m
	(parent if parent else self).add_child(mi)
	return mi


func _process(dt: float) -> void:
	_phase += dt * _rate
	_beam.rotation.x = sin(_phase) * 0.2
