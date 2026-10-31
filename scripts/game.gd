extends Node
## Autoload "Game". Score, chain multiplier, destruction meter, debris cap.
## Chain: only "big" events (soldier down, collapse, barrel, ...) bump the
## multiplier and refresh the window; debris points ride the current multiplier
## but can't keep a chain alive on their own.

signal score_changed(score: int, mult: int)
signal meter_changed(value: float, tokens: int)
signal chain_event(mult: int)
signal points_popped(points: int, pos: Vector3)

const CHAIN_WINDOW := 2.5
const MAX_MULT := 8
const METER_PER_POINT := 1.0 / 1200.0
const MAX_TOKENS := 6
const START_TOKENS := 1
const HELLFIRE_COST := 1
const TOMAHAWK_COST := 4
const HOWITZER_COST := 2
const GUNRUN_COST := 3
const DEBRIS_CAP := 170

var score := 0
var mult := 1
var meter := 0.0
var tokens := START_TOKENS

var _chain_t := 0.0
var _debris: Array[Node] = []

# ---------------------------------------------------------------- persistence
const SAVE_PATH := "user://save.cfg"
var _save := ConfigFile.new()


func _ready() -> void:
	_save.load(SAVE_PATH)   # missing file is fine: everything reads as 0


## Best score for a key ("tier:0", "daily:2026-10-31"). 0 if never played.
func best(key: String) -> int:
	return int(_save.get_value("best", key, 0))


## Record a finished run; true if it's a new best.
func record(key: String, s: int) -> bool:
	if s <= best(key):
		return false
	_save.set_value("best", key, s)
	_save.save(SAVE_PATH)
	return true


## Today's date (UTC) as the daily key, and a seed everyone shares for it.
static func daily_date() -> String:
	var d := Time.get_datetime_dict_from_system(true)
	return "%04d-%02d-%02d" % [int(d["year"]), int(d["month"]), int(d["day"])]


static func daily_seed(date: String) -> int:
	return int(hash("blowitup:" + date) & 0x7FFFFFFF)


func add(points: int, big := false, pos: Vector3 = Vector3.INF) -> void:
	if big:
		mult = mini(mult + 1, MAX_MULT) if _chain_t > 0.0 else 1
		_chain_t = CHAIN_WINDOW
		chain_event.emit(mult)
	var gained := points * mult
	score += gained
	_fill_meter(gained * METER_PER_POINT)
	score_changed.emit(score, mult)
	if pos != Vector3.INF and points >= 100:
		points_popped.emit(gained, pos)


func _fill_meter(amount: float) -> void:
	if tokens >= MAX_TOKENS:
		meter = 0.0
		meter_changed.emit(meter, tokens)
		return
	meter += amount
	while meter >= 1.0 and tokens < MAX_TOKENS:
		meter -= 1.0
		tokens += 1
	if tokens >= MAX_TOKENS:
		meter = 0.0
	meter_changed.emit(meter, tokens)


func add_tokens(n: int) -> void:
	tokens = mini(tokens + n, MAX_TOKENS)
	if tokens >= MAX_TOKENS:
		meter = 0.0
	meter_changed.emit(meter, tokens)


func spend_tokens(n: int) -> bool:
	if tokens < n:
		return false
	tokens -= n
	meter_changed.emit(meter, tokens)
	return true


func chain_fraction() -> float:
	return clampf(_chain_t / CHAIN_WINDOW, 0.0, 1.0)


func _process(dt: float) -> void:
	if _chain_t > 0.0:
		_chain_t -= dt
		if _chain_t <= 0.0:
			mult = 1
			score_changed.emit(score, mult)


func register_debris(n: Node) -> void:
	_debris.append(n)
	while _debris.size() > DEBRIS_CAP:
		var old: Node = _debris.pop_front()
		if is_instance_valid(old):
			old.queue_free()


func unregister_debris(n: Node) -> void:
	_debris.erase(n)


func reset() -> void:
	score = 0
	mult = 1
	meter = 0.0
	tokens = START_TOKENS
	_chain_t = 0.0
	_debris.clear()
	score_changed.emit(score, mult)
	meter_changed.emit(meter, tokens)
