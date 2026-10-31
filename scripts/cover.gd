class_name CoverRegistry
extends Node
## Cover points squads tether to. Each point belongs to a Chunk (sandbag, hedge,
## a house's ground pillar, …) and dies with it; crater-rim points have no
## owner and live until the map is rebuilt. Found via group "cover".

class CoverPoint:
	var pos := Vector3.ZERO
	var owner: Chunk = null
	var claims := 0
	var capacity := 1

	func alive() -> bool:
		if owner == null:
			return true
		return is_instance_valid(owner) and not owner.released

	func free_slot() -> bool:
		return alive() and claims < capacity


var points: Array[CoverPoint] = []
var _prune_t := 0.0


func _ready() -> void:
	add_to_group("cover")


func add(pos: Vector3, owner: Chunk = null, capacity := 1) -> CoverPoint:
	var p := CoverPoint.new()
	p.pos = pos
	p.owner = owner
	p.capacity = capacity
	points.append(p)
	return p


func remove(p: CoverPoint) -> void:
	points.erase(p)


## Best free point for `filter`: a Callable(point) -> float score, higher wins;
## return -INF to reject.
func best(filter: Callable) -> CoverPoint:
	var best_p: CoverPoint = null
	var best_s := -INF
	for p in points:
		if not p.free_slot():
			continue
		var s: float = filter.call(p)
		if s > best_s:
			best_s = s
			best_p = p
	return best_p


func nearest_free(from: Vector3, max_r: float) -> CoverPoint:
	return best(func(p: CoverPoint) -> float:
		var d := p.pos.distance_to(from)
		return -d if d <= max_r else -INF)


func _process(dt: float) -> void:
	_prune_t -= dt
	if _prune_t > 0.0:
		return
	_prune_t = 1.0
	var keep: Array[CoverPoint] = []
	for p in points:
		if p.alive():
			keep.append(p)
	points = keep
