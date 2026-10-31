class_name RoadNet
extends RefCounted
## The suburb's road grid: a few x-roads (constant x, running along z) and
## z-roads (constant z, running along x), all crossing. Routes are Manhattan
## paths via intersections; trucks follow the waypoints.

var xs: Array[float] = []
var zs: Array[float] = []
var reach := 34.0        # how far along a road a route may go


func _init(road_xs: Array[float], road_zs: Array[float], r: float) -> void:
	xs = road_xs
	zs = road_zs
	reach = r


## Nearest road centre-line point to `p`. Result: {"pos", "x_road": bool, "line": float}.
func snap(p: Vector3) -> Dictionary:
	var best_d := INF
	var out := {"pos": Vector3.ZERO, "x_road": true, "line": 0.0}
	for rx in xs:
		var d := absf(p.x - rx)
		if d < best_d:
			best_d = d
			out = {"pos": Vector3(rx, 0, clampf(p.z, -reach, reach)), "x_road": true, "line": rx}
	for rz in zs:
		var d := absf(p.z - rz)
		if d < best_d:
			best_d = d
			out = {"pos": Vector3(clampf(p.x, -reach, reach), 0, rz), "x_road": false, "line": rz}
	return out


## Waypoints from `from` to `to` (both on roads), excluding `from`, ending at `to`.
func route(from: Vector3, to: Vector3) -> Array[Vector3]:
	var a := snap(from)
	var b := snap(to)
	var a_x: bool = a["x_road"]
	var b_x: bool = b["x_road"]
	var a_line: float = a["line"]
	var b_line: float = b["line"]
	var pts: Array[Vector3] = []
	if a_x == b_x and is_equal_approx(a_line, b_line):
		pts.append(to)                                   # same road: straight run
	elif a_x != b_x:
		# Perpendicular roads cross exactly once.
		pts.append(Vector3(a_line, 0, b_line) if a_x else Vector3(b_line, 0, a_line))
		pts.append(to)
	else:
		# Parallel roads: hop across on the cross road nearest the midpoint.
		var cross: Array[float] = zs if a_x else xs
		if cross.is_empty():
			pts.append(to)
		else:
			var mid := (from + to) * 0.5
			var best: float = cross[0]
			for c in cross:
				var m := mid.z if a_x else mid.x
				if absf(c - m) < absf(best - m):
					best = c
			if a_x:
				pts.append(Vector3(a_line, 0, best))
				pts.append(Vector3(b_line, 0, best))
			else:
				pts.append(Vector3(best, 0, a_line))
				pts.append(Vector3(best, 0, b_line))
			pts.append(to)
	# Drop zero-length legs.
	var out: Array[Vector3] = []
	var prev := from
	for p in pts:
		if p.distance_to(prev) > 0.5:
			out.append(p)
			prev = p
	return out
