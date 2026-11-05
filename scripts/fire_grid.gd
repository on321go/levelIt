class_name FireGrid
extends Node3D
## Ground as a cellular automaton. Each tile has fuel; burning tiles consume it
## and spread to 4-neighbours with a wind bias. Tile colours are painted onto
## the terrain, so grass → fire → char is just a colour write. Buildings, trees and barrels poll `is_burning_at` on their
## own tile; burning debris that lands calls `ignite`. The visible ground is
## the owned `Terrain` heightmap; every colour write goes through it, and
## blasts call `crater` to dig into it.

signal ignited(pos: Vector3)

const TICK := 0.4
const SPREAD := 0.09
# Thermite fire (2026-11-04, retuned the same night — Joey: a lawn pour was
# taking out several buildings): a tight pool that burns long, not a wildfire.
# Hot tiles spread barely faster than ordinary fire, pass nothing on, and carry
# a lot of extra fuel so they stay lit (and keep cooking infantry) ~3× as long.
const SPREAD_HOT := 0.06    # below SPREAD 0.09: the long burn must not turn into area
const HOT_FUEL := 1.7       # extra fuel a thermite droplet pours into its tile (cap 2.5)
const HOT_INHERIT := 0.0    # a tile lit by a hot tile is an ordinary fire
const BURN_RATE := 0.1
const PLAY_MARGIN := 2.0  # play_half = world/2 + this; beyond it the terrain ramps down to the outer plane
const RAMP := 6.0         # metres of ramp outside the play area before the terrain edge
const NEIGHBOURS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]

var size := 40
var tile := 1.5
var play_half := 42.0
var origin := Vector3.ZERO
var wind := Vector2(0.7, 0.3)
var fuel := PackedFloat32Array()
var heat := PackedFloat32Array()
var burning := PackedByteArray()
var burnt := PackedByteArray()
var base_color := PackedColorArray()
var hot := PackedFloat32Array()   # seconds of hot (eager, long) burn left per tile; 0 = ordinary fire
var burning_set: Dictionary = {}
var tiles_burnt := 0
var fire_pool: FirePool = null
var terrain: Terrain = null

var _acc := 0.0


## Fire tiles per side for a `world_size` m play area: play + ramp, rounded up
## to whole terrain tiles (Terrain.TILE_Q quads = 16 fire tiles). 80 m → 64.
static func tiles_for(world_size: float, t := 1.5) -> int:
	@warning_ignore("integer_division")
	var per := Terrain.TILE_Q / Terrain.SUB
	var want := ceili((world_size + 2.0 * (PLAY_MARGIN + RAMP)) / t)
	return ceili(float(want) / per) * per


func setup(n: int, t: float, rng: RandomNumberGenerator, play := 42.0) -> void:
	add_to_group("fire_grid")
	size = n
	tile = t
	play_half = play
	origin = Vector3(-n * t * 0.5, 0.0, -n * t * 0.5)
	wind = Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() * rng.randf_range(0.3, 0.9)
	var count := n * n
	fuel.resize(count)
	heat.resize(count)
	burning.resize(count)
	burnt.resize(count)
	base_color.resize(count)
	hot.resize(count)
	hot.fill(0.0)
	burning.fill(0)
	burnt.fill(0)

	var noise := FastNoiseLite.new()
	noise.seed = rng.randi()
	noise.frequency = 0.07
	var noise2 := FastNoiseLite.new()
	noise2.seed = rng.randi()
	noise2.frequency = 0.035

	terrain = Terrain.new()
	terrain.name = "Terrain"
	add_child(terrain)
	terrain.setup(n, t, rng, play_half)

	for i in count:
		var x := i % n
		@warning_ignore("integer_division")
		var z := i / n
		var g := clampf(noise.get_noise_2d(x, z) * 0.5 + 0.5, 0.0, 1.0)
		var c := Palette.GRASS.lerp(Palette.GRASS_D, g)
		var f := 0.55 + 0.45 * g
		if noise2.get_noise_2d(x, z) > 0.28:
			c = Palette.LAND.lerp(Palette.DIRT, g * 0.5)
			f = 1.0
		base_color[i] = c
		fuel[i] = f
		heat[i] = 0.0
		terrain.set_tile_color(x, z, c)
	terrain.build()


func tile_center(x: int, z: int) -> Vector3:
	return origin + Vector3((x + 0.5) * tile, 0.0, (z + 0.5) * tile)


func _center_of(i: int) -> Vector3:
	@warning_ignore("integer_division")
	return tile_center(i % size, i / size)


func index_at(p: Vector3) -> int:
	var x := int(floor((p.x - origin.x) / tile))
	var z := int(floor((p.z - origin.z) / tile))
	if x < 0 or z < 0 or x >= size or z >= size:
		return -1
	return z * size + x


func clear_fuel_rect(center: Vector3, half: Vector2, color: Color) -> void:
	for i in size * size:
		var c := _center_of(i)
		if absf(c.x - center.x) <= half.x and absf(c.z - center.z) <= half.y:
			fuel[i] = 0.0
			base_color[i] = color
	terrain.paint_rect(center, half, color)


func _paint(i: int, c: Color) -> void:
	@warning_ignore("integer_division")
	terrain.set_tile_color(i % size, i / size, c)


func height_at(p: Vector3) -> float:
	return terrain.height_at(p)


## Blast of radius `blast_r` hit the ground: dig a crater sized by intensity
## (drone scuff → Hellfire bowl → Tomahawk pit with a rim) and turn the tiles
## underneath to dirt. Fuel is halved, not cleared, so blasts still seed fire.
func crater(p: Vector3, blast_r: float) -> void:
	var r := blast_r * 0.72
	var depth := clampf(0.26 * blast_r - 0.38, 0.08, 1.6)
	var rim := depth * 0.25 if depth >= 0.3 else 0.0
	terrain.crater(p, r, depth, rim)
	if depth < 0.3:
		return
	# A real crater is cover: four points around its lip.
	var cover := get_tree().get_first_node_in_group("cover") as CoverRegistry
	if cover:
		for k in 4:
			var a := k * TAU / 4.0 + 0.4
			cover.add(p + Vector3(cos(a), 0, sin(a)) * (r * 1.05))
	var r2 := r * r * 0.8
	var x0 := clampi(int(floor((p.x - origin.x - r) / tile)), 0, size - 1)
	var x1 := clampi(int(floor((p.x - origin.x + r) / tile)), 0, size - 1)
	var z0 := clampi(int(floor((p.z - origin.z - r) / tile)), 0, size - 1)
	var z1 := clampi(int(floor((p.z - origin.z + r) / tile)), 0, size - 1)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var c := tile_center(x, z)
			var dx := c.x - p.x
			var dz := c.z - p.z
			if dx * dx + dz * dz <= r2:
				var i := z * size + x
				base_color[i] = Palette.DIRT.darkened(0.1)
				fuel[i] = minf(fuel[i], 0.5)


func add_fuel(p: Vector3, amt: float) -> void:
	var i := index_at(p)
	if i >= 0 and burnt[i] == 0:
		fuel[i] = minf(fuel[i] + amt, 2.5)


func is_burning_at(p: Vector3) -> bool:
	var i := index_at(p)
	return i >= 0 and burning[i] == 1


func is_burning_near(p: Vector3, r: float) -> bool:
	for i in burning_set:
		if _center_of(i).distance_to(p) <= r:
			return true
	return false


func nearest_fire(p: Vector3, max_r: float) -> Vector3:
	var best := Vector3.INF
	var bd := max_r
	for i in burning_set:
		var c := _center_of(i)
		var d := c.distance_to(p)
		if d < bd:
			bd = d
			best = c
	return best


func ignite(p: Vector3, radius: float) -> void:
	var r2 := radius * radius
	var x0 := clampi(int(floor((p.x - origin.x - radius) / tile)), 0, size - 1)
	var x1 := clampi(int(floor((p.x - origin.x + radius) / tile)), 0, size - 1)
	var z0 := clampi(int(floor((p.z - origin.z - radius) / tile)), 0, size - 1)
	var z1 := clampi(int(floor((p.z - origin.z + radius) / tile)), 0, size - 1)
	var at := index_at(p)   # the tile under p always counts (a small radius can miss every centre at a tile corner)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var c := tile_center(x, z)
			var dx := c.x - p.x
			var dz := c.z - p.z
			if dx * dx + dz * dz <= r2 or z * size + x == at:
				_light(z * size + x)


## Thermite: pour fuel in and light it hot — spreads eagerly for `seconds`,
## then settles to the tuned-down rate. The one fire the player feeds on purpose.
func ignite_hot(p: Vector3, radius: float, seconds: float) -> void:
	var r2 := radius * radius
	var x0 := clampi(int(floor((p.x - origin.x - radius) / tile)), 0, size - 1)
	var x1 := clampi(int(floor((p.x - origin.x + radius) / tile)), 0, size - 1)
	var z0 := clampi(int(floor((p.z - origin.z - radius) / tile)), 0, size - 1)
	var z1 := clampi(int(floor((p.z - origin.z + radius) / tile)), 0, size - 1)
	var at := index_at(p)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var c := tile_center(x, z)
			var dx := c.x - p.x
			var dz := c.z - p.z
			var i := z * size + x
			if dx * dx + dz * dz <= r2 or i == at:
				if burnt[i] == 0:
					fuel[i] = minf(fuel[i] + HOT_FUEL, 2.5)
					hot[i] = maxf(hot[i], seconds)
				_light(i)


func hot_tiles() -> int:
	var k := 0
	for i in burning_set:
		if hot[i] > 0.0:
			k += 1
	return k


func extinguish(p: Vector3, r: float, dt: float) -> void:
	var out: Array[int] = []
	for i in burning_set:
		if _center_of(i).distance_to(p) <= r:
			heat[i] -= dt * 0.7
			if heat[i] <= 0.0:
				out.append(i)
	for i in out:
		_put_out(i, false)


func _light(i: int) -> void:
	if burning[i] == 1 or burnt[i] == 1 or fuel[i] < 0.08:
		return
	burning[i] = 1
	heat[i] = 1.0
	burning_set[i] = true
	_paint(i, Palette.FIRE)
	var c := _center_of(i)
	c.y = terrain.height_at(c)
	if fire_pool:
		fire_pool.claim(i, c + Vector3(0, 0.1, 0))
	Game.add(5)
	ignited.emit(c)


func _put_out(i: int, consumed: bool) -> void:
	burning[i] = 0
	hot[i] = 0.0
	burning_set.erase(i)
	if fire_pool:
		fire_pool.release(i)
	if consumed:
		burnt[i] = 1
		tiles_burnt += 1
		fuel[i] = 0.0
		_paint(i, Palette.CHAR.lerp(Palette.DIRT, 0.35))
	else:
		fuel[i] *= 0.35
		_paint(i, base_color[i].darkened(0.3))


func _process(dt: float) -> void:
	if burning_set.is_empty():
		return
	_acc += dt
	while _acc >= TICK:
		_acc -= TICK
		_tick()


func _tick() -> void:
	var to_light: Array[int] = []
	var to_out: Array[int] = []
	var hot_from: Dictionary = {}   # tile → the hot time it inherits
	for i in burning_set:
		fuel[i] -= BURN_RATE
		if fuel[i] <= 0.0:
			to_out.append(i)
			continue
		var is_hot := hot[i] > 0.0
		if is_hot:
			hot[i] = maxf(hot[i] - TICK, 0.0)
		var rate := SPREAD_HOT if is_hot else SPREAD
		var x: int = i % size
		@warning_ignore("integer_division")
		var z: int = i / size
		for n: Vector2i in NEIGHBOURS:
			var nx: int = x + n.x
			var nz: int = z + n.y
			if nx < 0 or nz < 0 or nx >= size or nz >= size:
				continue
			var j := nz * size + nx
			if burning[j] == 1 or burnt[j] == 1 or fuel[j] < 0.08:
				continue
			var bias: float = 1.0 + (float(n.x) * wind.x + float(n.y) * wind.y) * 0.7
			if randf() < rate * bias * fuel[j]:
				to_light.append(j)
				if is_hot:
					hot_from[j] = maxf(float(hot_from.get(j, 0.0)), hot[i] * HOT_INHERIT)
	for i in to_out:
		_put_out(i, true)
	for j in to_light:
		if hot_from.has(j):
			hot[j] = maxf(hot[j], float(hot_from[j]))
		_light(j)
