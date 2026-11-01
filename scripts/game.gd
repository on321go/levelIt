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

# ---------------------------------------------------------------- upgrades
## Permanent tiers are bought in the Garage from the BANK (kept score, banked
## at every mission end). Boosts are bought mid-run from the live score and
## last the run; spending lowers the score that posts as BEST and banks.
## Scaled to real runs (Joey, 2026-11-01: a full Suburbs clear keeps ~140–160K,
## a scorched-earth stay ~200K+): a tier costs roughly half a run to two runs.
const UPGRADES: Dictionary = {
	"radius": {"name": "BLAST RADIUS", "per": "+10% radius per tier", "costs": [60000, 150000, 300000]},
	"pips": {"name": "PIP RECHARGE", "per": "15% faster per tier", "costs": [50000, 120000, 250000]},
	"rounds": {"name": "SNIPER ROUNDS", "per": "+1 round per tier", "costs": [80000, 200000]},
}
const BOOSTS: Dictionary = {
	"radius": {"name": "BIG BOOM", "desc": "+15% blast radius this run", "cost": 25000},
	"pips": {"name": "OVERCLOCK", "desc": "pips recharge 25% faster this run", "cost": 20000},
	"rounds": {"name": "SPARE ROUND", "desc": "+1 sniper round this run", "cost": 20000},
	"rampage": {"name": "RAMPAGE", "desc": "20 seconds of free Tomahawks, right now", "cost": 50000},
}
const RAMPAGE_TIME := 20.0
var rampage_t := 0.0          # seconds of free Tomahawks left (counts down in Main)
signal rampage_started
signal upgrades_changed
var boosts: Dictionary = {}   # key → true, this run only
var best_for_label := 0        # Main keeps this at the current key's best (title screen reads it)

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


# ---------------------------------------------------------------- settings
signal settings_changed

func setting(key: String, default := true) -> bool:
	return bool(_save.get_value("settings", key, default))


func set_setting(key: String, on: bool) -> void:
	_save.set_value("settings", key, on)
	_save.save(SAVE_PATH)
	settings_changed.emit()


## Haptic tap for the big moments; a no-op on desktop and when turned off.
func haptic(ms: int) -> void:
	if setting("haptics"):
		Input.vibrate_handheld(ms)


func bank() -> int:
	return int(_save.get_value("garage", "bank", 0))


func add_bank(n: int) -> void:
	if n <= 0:
		return
	_save.set_value("garage", "bank", bank() + n)
	_save.save(SAVE_PATH)
	upgrades_changed.emit()


func level(key: String) -> int:
	return int(_save.get_value("garage", key, 0))


func max_level(key: String) -> int:
	return (UPGRADES[key]["costs"] as Array).size()


## Cost of the next tier, or -1 when maxed.
func upgrade_cost(key: String) -> int:
	var l := level(key)
	var costs: Array = UPGRADES[key]["costs"]
	return int(costs[l]) if l < costs.size() else -1


func buy_upgrade(key: String) -> bool:
	var cost := upgrade_cost(key)
	if cost < 0 or bank() < cost:
		return false
	_save.set_value("garage", "bank", bank() - cost)
	_save.set_value("garage", key, level(key) + 1)
	_save.save(SAVE_PATH)
	upgrades_changed.emit()
	return true


## Mid-run: pay with live score (BEST is what you keep).
func buy_boost(key: String) -> bool:
	var cost := int(BOOSTS[key]["cost"])
	if key == "rampage":
		if rampage_t > 0.0 or score < cost:
			return false
		score -= cost
		rampage_t = RAMPAGE_TIME
		score_changed.emit(score, mult)
		upgrades_changed.emit()
		rampage_started.emit()
		return true
	if boosts.has(key) or score < cost:
		return false
	score -= cost
	boosts[key] = true
	score_changed.emit(score, mult)
	upgrades_changed.emit()
	return true


func rampage() -> bool:
	return rampage_t > 0.0


func blast_mult() -> float:
	return 1.0 + 0.1 * level("radius") + (0.15 if boosts.has("radius") else 0.0)


func pip_recharge_mult() -> float:
	return (1.0 - 0.15 * level("pips")) * (0.75 if boosts.has("pips") else 1.0)


func extra_rounds() -> int:
	return level("rounds") + (1 if boosts.has("rounds") else 0)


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
	boosts.clear()
	rampage_t = 0.0
	score_changed.emit(score, mult)
	meter_changed.emit(meter, tokens)
