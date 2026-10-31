class_name Building
extends Node3D
## Jenga logic. Tracks ground-floor pillars; lose half of them (or all but one
## ground wall) and every remaining chunk is released into physics.

signal collapsed
signal damaged

var chunks: Array[Chunk] = []
var ground_pillars_total := 0
var ground_pillars := 0
var is_collapsed := false
var half_extents := Vector2(3, 3)
var _damaged := false


func register(c: Chunk) -> void:
	chunks.append(c)
	c.building = self
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars_total += 1
		ground_pillars += 1


func notify_damage() -> void:
	if _damaged:
		return
	_damaged = true
	damaged.emit()


func on_chunk_lost(c: Chunk) -> void:
	chunks.erase(c)
	notify_damage()
	if is_collapsed:
		return
	if c.kind == Chunk.Kind.PILLAR and c.floor_idx == 0:
		ground_pillars -= 1
		if ground_pillars * 2 <= ground_pillars_total:
			collapse()
	elif c.kind == Chunk.Kind.WALL and c.floor_idx == 0:
		var walls := 0
		for x in chunks:
			if x.kind == Chunk.Kind.WALL and x.floor_idx == 0:
				walls += 1
		if walls <= 1:
			collapse()


func collapse() -> void:
	if is_collapsed:
		return
	is_collapsed = true
	for c in chunks:
		if is_instance_valid(c):
			c.release(Vector3(randf_range(-1, 1), 0.2, randf_range(-1, 1)) * c.mass * 0.8)
	Game.add(500, true, global_position + Vector3(0, 3, 0))
	Sfx.play("rumble", -2.0)
	collapsed.emit()
