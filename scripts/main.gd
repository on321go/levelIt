extends Node3D
## Blow It Up — vertical slice.
## Orthographic 30°/45° camera over a seeded suburb. Tap to strike, drag to
## pan, pinch (or wheel) to zoom. Everything is built in code; main.tscn is
## just this script on a Node3D.

enum Weapon { HELLFIRE, TOMAHAWK, DRONE, RECON, ROVER, GUN_RUN, THERMITE }

const DRONE_PIPS := 3
const DRONE_RECHARGE := 4.0
const ROVER_R := 5.0             # ground drone blast: between Hellfire and Tomahawk
const ROVER_POWER := 1.4
## Where rovers enter. "camera": the road nearest the bottom of the view, so
## every run crosses the map (the gauntlet; current). "nearest": the map edge
## nearest the tap, so routes are short and vary with the target. Joey is
## undecided (2026-11-01) — flip and play.
const ROVER_ENTRY := "camera"
var roads: RoadNet = null
const GUNRUN_MIN := 6.0          # shortest strip that fires (m)
const GUNRUN_MAX := 30.0         # longer drags are cut here
const GUNRUN_R := 1.5            # cannon hit radius (strip ≈ 3 m wide)
var _gunrun_hits := 0

const WORLD := 80.0     # the standard map; `world_size` is the live play-area size (tier `size` × WORLD)
const OUTER_Y := -2.05  # outer plane; Terrain.EDGE_DROP sits just above it
const PITCH := 30.0
const YAW := 45.0
const CAM_DIST := 120.0
const DAY_LENGTH := 180.0
const SUN_ELEV := 30.0   # elevation when SUN_MOTION is off (late afternoon)
const SUN_YAW := 125.0
# Shadow pass (HANDOFF §5). SUN_MOTION swings the sun over the day
# (elevation from the day curve, clamped to SUN_ELEV_MIN; yaw ±SUN_YAW_SWING
# around SUN_YAW). SUN_STEP > 0 quantises the angles so the shadow map
# re-grids in discrete hops instead of crawling every frame (0 = continuous).
const SUN_MOTION := true
const SUN_ELEV_MIN := 14.0
const SUN_YAW_SWING := 35.0
const SUN_STEP := 0.0
const SHADOW_SPLITS := true    # 2 blended PSSM splits instead of one orthogonal map
const DAY_SKY := Color("E2DAC8")
const NIGHT_SKY := Color("2C3347")
const DAY_AMB := Color(1.0, 0.97, 0.9)
const NIGHT_AMB := Color(0.38, 0.45, 0.72)

var cam_rig: Node3D
var cam: Camera3D
var sun: DirectionalLight3D
var env: Environment
var hud: Hud
var world: Node3D
var fire_grid: FireGrid
var fire_pool: FirePool
var night: NightLights
var _outer_ground: StaticBody3D

var rng := RandomNumberGenerator.new()
var seed_value := 0
var world_size := WORLD  # play-area side in metres for the current map (from the tier's `size`)
var buildings_total := 0
var buildings_down := 0
var toppled := 0            # collapses caused by another building's debris (dominoes)
const THERMITE_HOT_T := 12.0   # seconds a thermite-lit tile spreads at the hot rate

var weapon: Weapon = Weapon.DRONE   # new games start on the free weapon
var cooldown := 0.0
var cooldown_total := 1.0
var cam_size := 90.0
var shake := 0.0
var drone_pips := DRONE_PIPS
var _pip_t := 0.0

const SNIPER_ROUNDS := 3
const SNIPER_TIME_SCALE := 0.25
var scope_cam: Camera3D
var sniper_active := false
var sniper_rounds := SNIPER_ROUNDS
var hvt: Hvt = null              # the HVT the scope is on (or the last one)
var hvts: Array[Hvt] = []
var tier := Mission.first_real()  # index into Mission.TIERS; NEXT MAP after a win advances it
var _bake_ms := 0   # last map's merged-mesh bake time (perf readout for the smoke test)
var _stats: Dictionary = {}   # last WorldGen.generate stats
var mode := ""                # tier row `mode`: "" (find the HVTs) or "trench" (hold the line)
var director: TrenchDirector = null
var _front_t := 0.0
var _hints_shown: Array[String] = []
var daily := false               # today's shared seed; best score kept per date
# Journey: PLAY is one run through the tiers — each sector its own 80 m map,
# score/tokens/boosts carried across, a travel beat between them. A target
# escaping ends the run (JOURNEY_ENDS_ON_ESCAPE off = move out anyway).
const JOURNEY_ENDS_ON_ESCAPE := true
var journey := false             # this run is a journey (not a daily, not a tutorial)
var sector := 1                  # 1-based sector count within the run
var sector_base := 0             # Game.score when this sector started; sector score = mission_score - this
var _travelling := false         # camera is between sectors: input off
var _last_success := false
var hvt_killed := 0
var hvt_escaped := 0
var _sniper_queue: Array[Hvt] = []
var _bullet_time := false        # scope closed by BOMBS, slow-mo kept for the rest of the window
var _scope_look := Vector3.ZERO
var _scope_offset := Vector3.ZERO
var _sniper_closing := false
var _sniper_t := 0.0
var _mission_over := false
const SNIPER_WINDOW := 12.0
const SCOPE_WINDOW := 8.0        # paid scope (no HVT): shorter, and BOMBS just exits
const SCOPE_COST := 1
var _scope_free := false         # scope opened by the SCOPE button, not an exposure
var _scope_centre := Vector3.ZERO
const SCOPE_EDGE := 0.22         # reticle in the outer fraction of the screen sweeps the view
const SCOPE_SWEEP := 16.0        # m/s (real time) at the very edge
var time_of_day := 0.32

var _touches: Dictionary = {}
const AIM_LIFT := 150.0          # reticle sits this far above the finger so the thumb doesn't hide it
var _aiming := false
var _press_pos := Vector2.ZERO
var _lining := false            # gun run: a strafe line is being dragged
const HOLD_T := 0.35             # hold a drone weapon this long to launch it guided
var _press_ms := 0
var _guiding: Drone = null       # drone currently steered by the finger
var _guide_ring: MeshInstance3D = null
var title_mode := true          # title screen up: input blocked by the HUD, camera drifts
var _drift_t := 0.0
var _moved := false
var _pinch_d := 0.0


func _ready() -> void:
	randomize()
	_setup_environment()
	_setup_camera()
	_setup_ground()
	night = NightLights.new()
	add_child(night)
	hud = Hud.new()
	add_child(hud)
	hud.weapon_selected.connect(_on_weapon_selected)
	hud.new_map_requested.connect(_on_new_map)
	hud.merge_toggle_requested.connect(func() -> void:
		Building.merge_enabled = not Building.merge_enabled
		_regenerate(seed_value)
		hud._refresh_settings())
	hud.skip_requested.connect(skip_sniper)
	Game.points_popped.connect(_on_points_popped)
	hud.next_map_requested.connect(_on_next_map)
	hud.scope_requested.connect(open_scope)
	hud.pause_requested.connect(func(on: bool) -> void:
		# Scope timers are pause-aware (process_always=false, ignore_time_scale=true),
		# so pausing under the scope or in bullet-time is fine.
		get_tree().paused = on
		if on:
			_aiming = false
			_lining = false
			if _guiding != null:
				_release_guide()
			hud.clear_strike_line()
		hud.show_pause(on))
	hud.name_entered.connect(_on_name_entered)
	hud.howto_requested.connect(func(on: bool) -> void:
		get_tree().paused = on)
	hud.play_requested.connect(func() -> void:
		if not Game.setting("howto_seen", false):
			hud.show_howto(true))
	hud.upgrade_requested.connect(func(key: String) -> void:
		if Game.buy_upgrade(key):
			Sfx.play("ding", -4.0)
		else:
			hud.toast("NEED MORE BANK", Color("E8473A")))
	hud.boost_requested.connect(func(key: String) -> void:
		if Game.buy_boost(key):
			Sfx.play("ding", -4.0)
			hud.toast("%s" % String(Game.BOOSTS[key]["name"]), Color("E8C246"))
			if key == "rampage":
				# Straight into it: close the menus, select the Tomahawk.
				hud.show_pause(false)
				get_tree().paused = false
				hud.close_shop()
				weapon = Weapon.TOMAHAWK
				hud.set_weapon(weapon)
				Sfx.play("sting")
		else:
			hud.toast("NEED MORE SCORE", Color("E8473A")))
	hud.daily_requested.connect(func() -> void:
		daily = not daily
		if daily and Mission.is_tutorial(tier):
			tier = Mission.first_real()
		_regenerate(Game.daily_seed(Game.daily_date()) if daily else randi()))
	hud.tier_cycle_requested.connect(func() -> void:
		tier = (tier + 1) % Mission.count()
		_regenerate(randi()))
	hud.play_requested.connect(func() -> void:
		title_mode = false
		hud.show_title(false)
		_hint("start"))
	hud.tutorial_requested.connect(func() -> void:
		daily = false
		tier = 0
		_regenerate(randi()))
	hud.title_requested.connect(func() -> void:
		_settle_run()
		title_mode = true
		if sniper_active:
			_exit_sniper()
		_end_bullet_time()
		hud.hide_result()
		hud.show_title(true))
	hud.set_weapon(weapon)
	if OS.has_environment("BIU_TIER"):   # headless: pick a tier (index into Mission.TIERS)
		tier = clampi(int(OS.get_environment("BIU_TIER")), 0, Mission.count() - 1)
	_regenerate(int(OS.get_environment("BIU_SEED")) if OS.has_environment("BIU_SEED") else randi())
	hud.show_title(true)
	if OS.has_environment("BIU_SMOKE"):
		_smoke_test()


## Headless smoke test (BIU_SMOKE=1 ./tools/godot --headless --path .): fires
## each scripted weapon at a real building and prints the fallout, then quits.
func _smoke_test() -> void:
	title_mode = false
	hud.show_title(false)
	if String(Mission.tier(tier).get("recipe", "")) == "airport":
		await _smoke_airport()
		get_tree().quit()
		return
	if String(Mission.tier(tier).get("recipe", "")) == "oilfield":
		await _smoke_oilfield()
		get_tree().quit()
		return
	if mode == "trench":
		await _smoke_trench()
		get_tree().quit()
		return
	if String(Mission.tier(tier).get("recipe", "")) == "downtown":
		await _smoke_dominoes()
		if OS.has_environment("BIU_QUICK"):   # just the dominoes step (seed comparisons)
			get_tree().quit()
			return
	var tgt := Vector3.ZERO
	for n in get_tree().get_nodes_in_group("buildings"):
		if n is Building and (n as Building).chunks.size() > 10:
			tgt = (n as Node3D).global_position
			break
	print("[smoke] target ", tgt, " buildings ", buildings_total, " drone ceiling ", snappedf(Drone.cruise_alt, 0.1))
	print("[smoke] load: ", _load_line())
	var bs0 := _bake_stats()
	print("[smoke] bake: ", bs0["baked"], " of ", bs0["buildings"], " buildings baked, ", bs0["hidden"], "/", bs0["chunks"],
			" chunks in bakes (", bs0["meshes"], " mesh instances replaced), ", bs0["verts"], " verts, lit surfaces ", bs0["lit"], ", bake took ", _bake_ms, " ms")
	var t0 := Game.score
	# Tiled terrain: seams continuous, and a crater touches only its tiles.
	var ter := fire_grid.terrain
	var seam_ok := true
	for ti in ter.tn * ter.tn:
		if ti % ter.tn == ter.tn - 1:
			continue
		var a := ter._shape_data(ti)
		var b := ter._shape_data(ti + 1)
		var w := ter._shape_n()
		for hz in Terrain.TILE_Q + 1:
			if not is_equal_approx(a[hz * w + Terrain.TILE_Q], b[hz * w]):
				seam_ok = false
	ter.flush()   # world gen's paint is still pending; measure the crater alone
	fire_grid.crater(tgt + Vector3(4, 0, 0), 7.0)
	print("[smoke] terrain: world ", world_size, " m, ", fire_grid.size, " fire tiles, ", ter.tn, "x", ter.tn, " terrain tiles, seams ok ", seam_ok,
			", tomahawk crater dirties ", ter._dirty.size(), " quads in ", ter._shape_dirty.size(), " tiles")
	await get_tree().create_timer(0.5).timeout
	for n in get_tree().get_nodes_in_group("aa"):   # measure the payloads, not the map's AA
		if n is AaTurret:
			(n as AaTurret).destroy(tgt, 0.1)
		elif n is Gunship:
			(n as Gunship).destroy(tgt, 0.1)
	var th := ThermiteDrone.launch_thermite(self, _edge_point_toward(tgt), tgt)
	th.drip.connect(_on_thermite_drip)
	await get_tree().create_timer(9.0).timeout
	print("[smoke] thermite drips landed: ", _drips)
	var burning := 0
	for c in get_tree().get_nodes_in_group("chunks"):
		if (c as Chunk).burning:
			burning += 1
	var burning_hidden := 0
	for c in get_tree().get_nodes_in_group("chunks"):
		if (c as Chunk).burning and not (c as Chunk).visible:
			burning_hidden += 1
	print("[smoke] burning chunks after thermite: ", burning, " (still hidden in a bake: ", burning_hidden, ")")
	await _smoke_thermite2()
	var glows := 0
	for l in night._glow:
		if l.visible:
			glows += 1
	print("[smoke] fire glow lights on: ", glows, " (burning tiles ", fire_grid.burning_set.size(), ")")
	# Guided Dart: launches at once, holds over the target while guided, dives on release.
	weapon = Weapon.DRONE
	drone_pips = 3
	var gd := _launch_drone(tgt + Vector3(10, 0, 0))
	gd.guided = true
	var gd_hit := [false]
	gd.impact.connect(func(_p: Vector3) -> void: gd_hit[0] = true)
	await get_tree().create_timer(3.5).timeout
	var held: bool = is_instance_valid(gd) and not bool(gd_hit[0])
	var hy := gd.global_position.y if is_instance_valid(gd) else -1.0
	if is_instance_valid(gd):
		gd.target = tgt + Vector3(4, 0, 4)
		await get_tree().create_timer(1.0).timeout
		gd.guided = false
	await get_tree().create_timer(2.5).timeout
	print("[smoke] guided dart: held ", held, " at y ", hy, " then dived ", gd_hit[0])
	Game.add_tokens(6)
	_rover(tgt + Vector3(10, 0, 0))
	var rv := get_tree().get_nodes_in_group("rovers")
	var rover: Rover = rv[0] as Rover if not rv.is_empty() else null
	var rover_end := ["none"]
	if rover:
		rover.detonated.connect(func(_p: Vector3) -> void: rover_end[0] = "detonated")
		rover.destroyed.connect(func(_p: Vector3) -> void: rover_end[0] = "destroyed")
	var waited := 0.0
	while rover_end[0] == "none" and waited < 15.0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	print("[smoke] rover: ", rover_end[0], " after ", waited, "s, launched ", rover != null, " score ", Game.score - t0, " down ", buildings_down)
	# Tomahawk on the target: the collapse must drop the whole building out of its bake.
	var down0 := buildings_down
	explode(tgt + Vector3(0, 0.5, 0), 7.0, 1.0)
	await get_tree().create_timer(1.0).timeout
	var bs1 := _bake_stats()
	var loose := 0
	for c in get_tree().get_nodes_in_group("chunks"):
		if (c as Chunk).released:
			loose += 1
	print("[smoke] tomahawk at ", tgt, ": released chunks ", loose, " score ", Game.score - t0)
	await get_tree().create_timer(3.0).timeout
	var tall_n := 0
	for b in get_tree().get_nodes_in_group("buildings"):
		if (b as Building).tall:
			tall_n += 1
	print("[smoke] dominoes: tall buildings ", tall_n, ", collapsed after the tomahawk ", buildings_down - down0, " of which toppled by debris ", toppled, " (ceiling ", snappedf(Drone.cruise_alt, 0.1), ")")
	print("[smoke] bake after tomahawk: collapsed ", buildings_down - down0, ", ", bs1["baked"], " baked, ", bs1["hidden"], "/", bs1["chunks"],
			" chunks in bakes, collapsed-but-still-baked ", bs1["stale"], ", released-but-hidden ", bs1["released_hidden"])
	var g := GunRun.launch(self, tgt + Vector3(-14, 0, 10), tgt + Vector3(14, 0, 10))
	g.strafe.connect(_strafe_hit)
	g.downed.connect(_on_gunrun_downed)
	await get_tree().create_timer(6.0).timeout
	print("[smoke] after gun run: hits ", _gunrun_hits, " score ", Game.score - t0, " down ", buildings_down, " jet alive ", is_instance_valid(g))
	Game.score += 100000   # a real run keeps ~150K; the smoke map earns far less
	var sc := Game.score
	var ok_b := Game.buy_boost("radius")
	var ok_r := Game.buy_boost("rampage")
	print("[smoke] rampage bought ", ok_r, " active ", Game.rampage(), " left ", Game.rampage_t)
	var lv := Game.level("pips")
	Game.add_bank(int(Game.UPGRADES["pips"]["costs"][lv]) if lv < Game.max_level("pips") else 0)
	var ok_u := Game.buy_upgrade("pips")
	print("[smoke] shop: boost ", ok_b, " score ", sc, "->", Game.score, " blast x", Game.blast_mult(),
			" upgrade ", ok_u, " pips lvl ", lv, "->", Game.level("pips"), " recharge x", Game.pip_recharge_mult(), " bank ", Game.bank())
	Game._save.set_value("garage", "pips", lv)   # leave the dev save as we found it
	Game._save.save(Game.SAVE_PATH)
	hud.show_shop("garage")
	hud.show_shop("boost")
	hud.close_shop()
	# Mission end flow: pretend every HVT died, check settle / panel / exit button.
	var bank0 := Game.bank()
	hvt_killed = hvts.size()
	_check_mission_end()
	await get_tree().create_timer(2.6).timeout
	var panel := hud._result.visible
	hud.hide_result()
	print("[smoke] mission end: panel ", panel, " continue '", hud._btn_continue.text, "' visible ", hud._btn_continue.visible,
			" banked ", Game.bank() - bank0, " (score ", Game.score, ")")
	var entry := hud._entry.visible
	hud._entry.visible = false
	hud.name_entered.emit("JOE")
	var mine := 0
	for k: String in [_score_key(), "all"]:
		for e: Dictionary in Game.board(k):
			if int(e["id"]) == Game.run_id:
				mine += 1
	Game.score += 777
	_settle_run()
	var locked := false
	for e: Dictionary in Game.board("all"):
		if int(e["id"]) == Game.run_id and int(e["score"]) == mission_score:
			locked = true
	print("[smoke] boards: entry shown ", entry, " entries ", mine, " entry locked at mission score ", locked, " (", mission_score, " vs live ", Game.score, ")")
	hud.show_boards("all")
	hud._boards.visible = false
	for k: String in [_score_key(), "all"]:   # dev save: drop this run's entries
		var b := Game.board(k)
		b = b.filter(func(e: Dictionary) -> bool: return int(e["id"]) != Game.run_id)
		Game._save.set_value("boards", k, b)
	Game._save.set_value("garage", "bank", bank0)   # dev save: undo the bank
	Game._save.save(Game.SAVE_PATH)
	# Journey: MOVE OUT carries the run into the next sector behind a travel beat.
	var j_tier := tier
	var j_score := Game.score
	var j_tokens := Game.tokens
	var j_bank := Game.bank()
	var j_mode := _journey_mode()
	_on_next_map()
	await get_tree().create_timer(0.3).timeout
	var mid_travel := _travelling
	await get_tree().create_timer(2.6).timeout
	print("[smoke] journey: mode '", j_mode, "' tier ", j_tier, "->", tier, " sector ", sector, " score ", j_score, "->", Game.score,
			" tokens ", j_tokens, "->", Game.tokens, " travelling ", mid_travel, "->", _travelling, " label '", hud._seed.text.substr(0, 20),
			"' settled ", _settled, " base ", sector_base, " banked on exit ", Game.bank() - j_bank)
	await get_tree().create_timer(2.0).timeout
	print("[smoke] load after move-out (sector 2, tier ", tier, "): ", _load_line())
	_on_next_map()   # not cleared: a fresh journey from the first tier
	await get_tree().create_timer(2.0).timeout
	print("[smoke] load after a fresh map (tier ", tier, "): ", _load_line())
	Game._save.set_value("garage", "bank", bank0)
	Game._save.save(Game.SAVE_PATH)
	hud.pause_requested.emit(true)
	var paused := get_tree().paused
	hud.pause_requested.emit(false)
	var h0 := Game.setting("haptics")
	Game.set_setting("haptics", not h0)
	var flipped := Game.setting("haptics") != h0
	Game.set_setting("haptics", h0)
	print("[smoke] pause ", paused, "->", get_tree().paused, " settings flip ", flipped, " music playing ", Sfx._music.playing)
	for t in 3:   # tutorial maps: small, 1 HVT, AA/escort per the row
		tier = t
		_regenerate(1000 + t)
		var aa := 0
		var sold := get_tree().get_nodes_in_group("soldiers").size()
		for n in get_tree().get_nodes_in_group("aa"):
			if n is AaTurret:
				aa += 1
		print("[smoke] tutorial ", t + 1, ": buildings ", buildings_total, " hvts ", hvts.size(), " aa ", aa, " soldiers ", sold,
				" weapon ", weapon, " hint '", hud._hint.text.substr(0, 30), "'")
	tier = Mission.first_real()
	_regenerate(randi())
	time_of_day = 0.02   # midnight
	await get_tree().create_timer(NightLights.STAGGER + 0.5).timeout
	var lit_n := 0
	var panes := 0
	for w in get_tree().get_nodes_in_group("windows"):
		panes += 1
		if (w as MeshInstance3D).material_override != Palette.mat(Palette.GLASS):
			lit_n += 1
	var beams := 0
	for i in 30:   # wait for a truck to roll
		beams = 0
		for v in get_tree().get_nodes_in_group("vehicles"):
			if (v as Vehicle)._beam:
				beams += 1
		if beams > 0:
			break
		await get_tree().create_timer(1.0).timeout
	print("[smoke] night: ", lit_n, " of ", panes, " panes lit, ", beams, " headlight beams, spots ", Vehicle._spots_on)
	await get_tree().process_frame
	var bs2 := _bake_stats()
	print("[smoke] bake at night: ", bs2["lit"], " of ", bs2["baked"], " bakes carry a lit-pane surface (dirty ", bs2["dirty"], ")")
	get_tree().quit()


## BIU_TIER=9 BIU_SMOKE=1: the trench line — waves advance, blasts push back, breach and hold.
func _smoke_trench() -> void:
	var d := director
	print("[smoke] trench: director ", d != null, " routes ", d.paths.size() if d else -1, " reserves ", d.reserves if d else -1,
			" operatives ", d.operatives.size() if d else -1, " trucks ", d.trucks.size() if d else -1, " berm bags ", d.berm.size() if d else -1,
			" captain ", hvts.size(), " buildings ", buildings_total, " load: ", _load_line())
	if d == null:
		return
	# 1. Waves come, the front creeps toward the corner.
	var samples: Array[String] = []
	for i in 12:
		await get_tree().create_timer(5.0).timeout
		samples.append("%d%%/%d" % [int(round(d.front() * 100.0)), d.attackers_alive()])
	var in_cover := 0
	var men := 0
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench:
			for m in s._alive():
				men += 1
				if s._claims.has(m):
					in_cover += 1
	print("[smoke] trench advance (front%/attackers every 5 s): ", samples, " waves ", d.waves, " reserves ", d.reserves,
			" men with a cover claim ", in_cover, "/", men)
	# 2. Suppression: one Hellfire near the lead squad sends it back a trench.
	var lead: Squad = null
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench and s.state != Squad.State.MOUNTED and (lead == null or s.obj_i > lead.obj_i):
			lead = s
	var before := lead.obj_i if lead else -1
	if lead:
		explode(lead.anchor + Vector3(2, 0.5, 0), 3.5, 1.0)
	await get_tree().create_timer(2.0).timeout
	print("[smoke] trench suppression: lead squad trench ", before, "->", (lead.obj_i if (lead and is_instance_valid(lead)) else -1),
			" state ", (lead.state if (lead and is_instance_valid(lead)) else -1), " (FALLBACK 2)")
	# 2b. The officer: every squad has one; a sniper round on him routs the squad
	# (back a line, long hold, slow afterwards) and pays a token back.
	var osq: Squad = null
	for n in get_tree().get_nodes_in_group("squads"):
		var s := n as Squad
		if s and s.trench and s.officer and is_instance_valid(s.officer) and not s.officer.down \
				and s.state != Squad.State.MOUNTED and s.state != Squad.State.BOARDING and s.obj_i >= 2:
			osq = s
			break
	var o_before := osq.obj_i if osq else -1
	var tok0 := Game.tokens
	if osq:
		_round_hits(osq.officer, Vector3(1, -0.5, 0).normalized(), osq.officer.global_position)
	await get_tree().create_timer(0.6).timeout
	print("[smoke] trench officer: squad found ", osq != null, " trench ", o_before, "->", (osq.obj_i if (osq and is_instance_valid(osq)) else -1),
			" leaderless ", (osq.leaderless if (osq and is_instance_valid(osq)) else false), " director officers down/sniped ",
			d.officers_down, "/", d.officers_sniped, " tokens ", tok0, "->", Game.tokens, " (expect +1)")
	# 3. A helicopter wave: musters, flies in, lands, unloads, leaves.
	d.waves = TrenchDirector.HELI_EVERY - 1
	d._wave_t = 0.0
	await get_tree().create_timer(0.5).timeout
	var heli: Transport = null
	for n in get_tree().get_nodes_in_group("transports"):
		heli = n as Transport
	var had_squad := heli != null and heli.squad != null
	for i in 20:
		await get_tree().create_timer(0.5).timeout
		if heli == null or not is_instance_valid(heli) or heli.squad == null:
			break
	print("[smoke] trench heli: spawned ", heli != null, " carried a squad ", had_squad, " unloaded ", heli != null and (not is_instance_valid(heli) or heli.squad == null))
	# 4. Air support: a gunship comes in over the front, then leaves.
	d._gun_t = 0.0
	await get_tree().create_timer(0.5).timeout
	var g := d.gunship
	var came := g != null and is_instance_valid(g)
	d._gun_stay = 0.5
	await get_tree().create_timer(6.5).timeout
	print("[smoke] trench gunship: came ", came, " gone after its stay ", not is_instance_valid(g))
	# 4b. The berm gets shot: a squad parked within range chews the sandbags; the reach grows.
	var bags0 := 0
	for c in d.berm:
		if is_instance_valid(c) and not c.released:
			bags0 += 1
	var shooters := Squad.create(world, cover_registry(), d.goal + Vector3(-14, 0, -14), 6, Vector3.ZERO)
	shooters.trench = true
	shooters.objectives = [shooters.anchor]
	shooters.obj_i = 1
	shooters._hold_t = 999.0
	await get_tree().create_timer(10.0).timeout
	var bags1 := 0
	for c in d.berm:
		if is_instance_valid(c) and not c.released:
			bags1 += 1
	print("[smoke] trench berm fire: bags ", bags0, "->", bags1, " take reach ", TrenchDirector.TAKE_R, "->", snappedf(d.take_r, 0.01))
	for m in shooters.members:
		if is_instance_valid(m):
			m.knock(Vector3.UP * 5.0)
	# 4c. The captain: kill him, the waves slow and the air support stops.
	var cap_ok := false
	if not hvts.is_empty():
		hvts[0].kill(Vector3.UP * 8.0)
		await get_tree().create_timer(0.3).timeout
		cap_ok = d.captain_down
	print("[smoke] trench captain: present ", not hvts.is_empty(), " killed → attack falters ", cap_ok)
	# 5. Breach: clear the field first (the advance may have reached the corner by now), then a squad on the operatives.
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.hold_post and not s.down:
			s.knock(Vector3.UP * 5.0)
	await get_tree().create_timer(0.5).timeout
	var lost0 := d.lost
	var sq := Squad.create(world, cover_registry(), d.goal + Vector3(-2.0, 0, 0), 4, Vector3.ZERO)
	await get_tree().create_timer(1.5).timeout
	print("[smoke] trench breach: operatives lost ", lost0, "->", d.lost, " mission over ", _mission_over)
	for m in sq.members:
		if is_instance_valid(m):
			m.knock(Vector3.UP * 5.0)
	# 6. Hold: spend the reserves and clear the field.
	d.reserves = 0
	for n in get_tree().get_nodes_in_group("soldiers"):
		var s := n as Soldier
		if s and s.role == Soldier.Role.MILITARY and not s.hold_post and not s.down:
			s.knock(Vector3.UP * 5.0)
	for v in d.trucks:
		if is_instance_valid(v) and v.squad and is_instance_valid(v.squad):
			v.squad.eject(v.global_position)
			v.squad = null
	for n in get_tree().get_nodes_in_group("transports"):
		var t := n as Transport
		if t and t.squad and is_instance_valid(t.squad):
			t.squad.eject(t.global_position)
			t.squad = null
	await get_tree().create_timer(1.5).timeout
	print("[smoke] trench hold: attackers ", d.attackers_alive(), " mission over ", _mission_over, " success ", _last_success,
			" continue '", hud._btn_continue.text, "'")
	print("[smoke] trench done: ", _load_line())


## Downtown: a Tomahawk on a tall building with a tall neighbour must topple it
## into the neighbour and bring that one down too (debris damage).
func _smoke_dominoes() -> void:
	var talls: Array[Building] = []
	for n in get_tree().get_nodes_in_group("buildings"):
		var b := n as Building
		if b and b.tall:
			talls.append(b)
	var a: Building = null
	var nb: Building = null
	var best := INF
	for x in talls:
		for y in talls:
			if x != y and x.floors >= 4 and y.floors >= 4:
				var dd := x.global_position.distance_to(y.global_position)
				if dd < best:
					best = dd
					a = x
					nb = y
	if a == null:
		print("[smoke] dominoes: no tall pair")
		return
	var dir := (nb.global_position - a.global_position).normalized()
	var had_boiler := a.boiler != null and is_instance_valid(a.boiler)
	var tok_before := Game.tokens
	var down0 := buildings_down
	var t0 := Game.score
	explode(a.global_position - dir * 1.0 + Vector3(0, 0.5, 0), 7.0, 1.0)   # just off-centre on the far side: lean toward the neighbour
	var hits := 0
	for i in 10:
		await get_tree().create_timer(0.5).timeout
		for c in get_tree().get_nodes_in_group("chunks"):
			var ch := c as Chunk
			if ch and ch.released and ch._home != null and ch._hits_left < Chunk.DEBRIS_HITS:
				hits += 1
		if nb.is_collapsed:
			break
	var spent := 0
	for c in get_tree().get_nodes_in_group("chunks"):
		var ch := c as Chunk
		if ch and ch.released and ch._home != null and ch._hits_left < Chunk.DEBRIS_HITS:
			spent += 1
	var spread: Array[String] = []
	for k in Chunk.debris_targets:
		if not is_instance_valid(k):
			continue
		var tb := k as Building
		if tb:
			spread.append("%s%df@%.0fm:%.1f" % ["NB " if tb == nb else "", tb.floors, tb.global_position.distance_to(a.global_position), float(Chunk.debris_targets[k])])
	print("[smoke] dominoes spread: ", spread)
	print("[smoke] dominoes fuel: first tower had a boiler ", had_boiler, " blown by the collapse ", had_boiler and not is_instance_valid(a.boiler), " tokens ", tok_before, "->", Game.tokens)
	print("[smoke] dominoes: tall ", talls.size(), " pair ", a.floors, "f/", nb.floors, "f at ", snappedf(best, 0.1), " m: first down ", a.is_collapsed,
			" neighbour down ", nb.is_collapsed, " by debris ", nb.by_debris, " collapses ", buildings_down - down0, " toppled ", toppled,
			" pieces that hit something ", spent, " contacts ", Chunk.debris_contacts, " hits ", Chunk.debris_hits, " dmg ", snappedf(Chunk.debris_dmg, 0.1), " neighbour floors standing ", nb.floors_standing, "/", nb.floors, " chunks left ", nb.chunks.size(), "/", nb.chunks_total, " score +", Game.score - t0)


## Thermite 2 (2026-11-04): hot ground fire vs ordinary, soldiers catch and
## drop, a squad leaves burning cover.
func _smoke_thermite2() -> void:
	# Two grassy spots with fuel, far apart: one lit hot, one lit plain.
	var spots: Array[Vector3] = []
	for x in range(-36, 37, 6):
		for z in range(-36, 37, 6):
			var p := Vector3(x, 0, z)
			var i := fire_grid.index_at(p)
			if i >= 0 and fire_grid.fuel[i] > 0.8 and not fire_grid.is_burning_near(p, 12.0):
				var ok := true
				for q in spots:
					if q.distance_to(p) < 30.0:
						ok = false
				if ok:
					spots.append(p)
			if spots.size() >= 2:
				break
		if spots.size() >= 2:
			break
	var hot_n := -1
	var plain_n := -1
	if spots.size() >= 2:
		fire_grid.ignite_hot(spots[0], 2.0, THERMITE_HOT_T)   # ≈ a pour's footprint
		fire_grid.ignite(spots[1], 2.0)
		await get_tree().create_timer(8.0).timeout
		hot_n = 0
		plain_n = 0
		for i in fire_grid.burning_set:
			var c: Vector3 = fire_grid._center_of(i)
			if c.distance_to(spots[0]) < 12.0:
				hot_n += 1
			elif c.distance_to(spots[1]) < 12.0:
				plain_n += 1
	print("[smoke] thermite hot fire: spots ", spots.size(), " burning tiles after 8 s — hot ", hot_n, " vs plain ", plain_n, " (hot tiles now ", fire_grid.hot_tiles(), ")")
	# Soldiers: a drip on each of four men → they run burning, then drop.
	var at := spots[0] + Vector3(0, 0, 14) if spots.size() > 0 else Vector3(30, 0, 30)
	var men: Array[Soldier] = []
	for k in 4:
		var sol := Soldier.create(Soldier.Role.INFANTRY, at + Vector3(k * 0.8, 0, 0))
		world.add_child(sol)
		men.append(sol)
	await get_tree().create_timer(0.2).timeout
	for sol in men:
		_on_thermite_drip(sol.global_position, sol)
	var ablaze := 0
	for sol in men:
		if sol.ablaze > 0.0:
			ablaze += 1
	await get_tree().create_timer(3.0).timeout
	var cooked := 0
	for sol in men:
		if is_instance_valid(sol) and sol.down:
			cooked += 1
	print("[smoke] thermite soldiers: 4 dripped on → ablaze ", ablaze, ", down after 3 s ", cooked)
	# Squad: burning cover evicts it.
	var sq_at := spots[1] + Vector3(0, 0, 14) if spots.size() > 1 else at + Vector3(0, 0, 8)   # away from the hot spot's spread
	var sq := Squad.create(world, cover_registry(), sq_at, 4, Vector3.ZERO)
	await get_tree().create_timer(0.3).timeout
	var a0 := sq.anchor
	fire_grid.ignite_hot(a0, 2.5, THERMITE_HOT_T)
	await get_tree().create_timer(1.5).timeout
	var alive := is_instance_valid(sq)
	print("[smoke] thermite squad: anchor lit → moved ", alive and sq.anchor.distance_to(a0) > 1.0, " state ", (sq.state if alive else -1), " (FALLBACK 2 / SCATTER 3)")
	for sol in men:
		if is_instance_valid(sol) and not sol.down:
			sol.knock(Vector3.UP * 5.0)
	if alive:
		for m in sq.members:
			if is_instance_valid(m) and not m.down:
				m.knock(Vector3.UP * 5.0)
	# Gas main: a building that burns down explodes a beat later.
	var victim: Building = null
	for n in get_tree().get_nodes_in_group("buildings"):
		var b := n as Building
		if b and not b.is_collapsed and not b.tall and b.chunks.size() > 10 and b.chunks.size() < 40:
			victim = b
			break
	var gas_ok := false
	if victim:
		for c in victim.chunks:
			if c.floor_idx == 0:
				c.ignite(true)
		var tok := Game.tokens
		var t_wait := 0.0
		while t_wait < 12.0 and not victim.is_collapsed:
			await get_tree().create_timer(0.5).timeout
			t_wait += 0.5
		var by_fire := victim.is_collapsed and victim.by_fire
		var s0 := Game.score
		await get_tree().create_timer(3.0).timeout
		gas_ok = by_fire and Game.score - s0 >= 400
		print("[smoke] gas main: burnt building collapsed ", victim.is_collapsed, " after ", t_wait, " s, by fire ", by_fire, ", score after the collapse +", Game.score - s0, " tokens ", tok, "->", Game.tokens, " (main blew: ", gas_ok, ")")
	else:
		print("[smoke] gas main: no victim")


func cover_registry() -> CoverRegistry:
	return get_tree().get_first_node_in_group("cover") as CoverRegistry


## BIU_TIER=7 BIU_SMOKE=1: the oil field — four isolated leases, one race per pipeline.
func _smoke_oilfield() -> void:
	var pipes: Array[Pipeline] = []
	for n in world.get_children():
		if n is Pipeline:
			pipes.append(n)
	var jacks := 0
	var silos := 0
	for n in get_tree().get_nodes_in_group("barrels"):
		if n is Barrel and (n as Barrel)._scale >= 2.5:
			silos += 1
	jacks = _count_class(world, "Pumpjack")
	print("[smoke] oilfield: leases ", _stats.get("leases", 0), " pipelines ", pipes.size(), " segments ", pipes.map(func(p: Pipeline) -> int: return p._segs.size()),
			" pumpjacks ", jacks, " silos ", silos, " hvts ", hvts.size(), " aa ", get_tree().get_nodes_in_group("aa").size(), " load: ", _load_line())
	if pipes.is_empty():
		return
	for n in get_tree().get_nodes_in_group("aa"):
		if n is AaTurret:
			(n as AaTurret).destroy(Vector3.ZERO, 0.1)
		elif n is Gunship:
			(n as Gunship).destroy(Vector3.ZERO, 0.1)
	await get_tree().create_timer(0.5).timeout
	# Break one segment in the middle of the first pipeline: the race must stay on that lease.
	var p0 := pipes[0]
	var mid: Chunk = p0._segs[p0._segs.size() / 2]
	var tok0 := Game.tokens
	Game.tokens = 0
	mid.damage(2.0, mid.global_position + Vector3(0, -1, 0), 0.8)
	await get_tree().create_timer(14.0).timeout
	var lit: Array[int] = []
	for p in pipes:
		lit.append(p._lit.size())
	var others := 0
	for i in range(1, pipes.size()):
		others += lit[i]
	print("[smoke] oilfield race: lit per pipeline ", lit, " (first ", p0._segs.size(), " segs) other leases lit ", others,
			" tokens 0->", Game.tokens, " burning tiles ", fire_grid.burning_set.size())
	print("[smoke] oilfield done: ", _load_line())


func _count_class(n: Node, _cls: String) -> int:
	var k := 1 if n is Pumpjack else 0
	for c in n.get_children():
		k += _count_class(c, _cls)
	return k


## BIU_TIER=8 BIU_SMOKE=1: the airport's traffic and fuel targets.
func _smoke_airport() -> void:
	var af := _stats.get("airfield") as Airfield
	print("[smoke] airport: airfield ", af != null, " planes ", af.planes.size() if af else -1, " stands taken ", af._stands_taken.size() if af else -1,
			" aa ", get_tree().get_nodes_in_group("aa").size(), " hvts ", hvts.size(), " load: ", _load_line())
	if af == null:
		return
	for n in get_tree().get_nodes_in_group("aa"):   # measure the payloads, not the map's AA
		if n is AaTurret:
			(n as AaTurret).destroy(Vector3.ZERO, 0.1)
		elif n is Gunship:
			(n as Gunship).destroy(Vector3.ZERO, 0.1)
	await get_tree().create_timer(0.5).timeout
	# 1. Departure: taxi → roll → climb → gone.
	var first: Airliner = af.any_parked()
	var p0 := first.global_position
	af.depart_plane(first)
	var states: Array[int] = []
	for i in 32:
		await get_tree().create_timer(1.0).timeout
		if not is_instance_valid(first):
			states.append(-1)
			break
		if states.is_empty() or states[states.size() - 1] != first.state:
			states.append(first.state)
			print("[smoke]   departure t=", i + 1, " state ", first.state, " at ", first.global_position)
	print("[smoke] departure: states ", states, " (TAXI 1 ROLL 2 CLIMB 3, -1 = freed) moved ", not is_instance_valid(first) or first.global_position.distance_to(p0) > 20.0)
	# 4. Arrival lands and parks on a free stand.
	var before := af.planes.size()
	af._arrive_t = 0.0
	af._depart_t = 999.0
	var arrived := false
	var arr: Airliner = null
	for i in 24:
		await get_tree().create_timer(1.0).timeout
		if arr == null:
			for q in af.planes:
				if is_instance_valid(q) and q.state == Airliner.State.APPROACH:
					arr = q
		if arr and is_instance_valid(arr):
			print("[smoke]   arrival t=", i + 1, " state ", arr.state, " at ", arr.global_position, " wps ", arr._wps.size())
		if arr and is_instance_valid(arr) and arr.state == Airliner.State.PARKED:
			arrived = true
			break
	print("[smoke] arrival: spawned ", arr != null, " parked ", arrived, " at ", arr.global_position if (arr and is_instance_valid(arr)) else Vector3.INF,
			" planes ", before, "->", af.planes.size())
	# 7. (runs first, on a clean runway) The second HVT gets away: escaped once the jet is off the map.
	if hvts.size() >= 2:
		var h1 := hvts[1]
		var stand1 := h1.helipad as PlaneStand
		var jet1 := stand1.airfield.plane_at(stand1.global_position) if stand1 else null
		var e0 := hvt_escaped
		var k1 := hvt_killed
		print("[smoke] hvt by jet: second: state ", h1.state, " down ", h1.down, " jet ", jet1 != null, " jet alive ", (not jet1.is_destroyed) if jet1 else false)
		h1.evacuate()
		var away := false
		var boarded1 := false
		for i in 90:
			await get_tree().create_timer(0.5).timeout
			if is_instance_valid(h1) and h1.riding != null:
				boarded1 = true
			if hvt_escaped > e0 or hvt_killed > k1:
				away = hvt_escaped > e0
				break
		print("[smoke] hvt by jet: second boarded ", boarded1, " escaped ", away, " escaped count ", e0, "->", hvt_escaped, " killed ", k1, "->", hvt_killed,
				" valid ", is_instance_valid(h1))
	# 6. HVT escape by jet: flush him, he boards the reserved plane; kill it on the roll → HVT DOWN.
	if hvts.size() >= 2:
		var h0 := hvts[0]
		var stand0 := h0.helipad as PlaneStand
		var jet0 := stand0.airfield.plane_at(stand0.global_position) if stand0 else null
		h0.evacuate()
		var boarded := false
		for i in 40:
			await get_tree().create_timer(0.5).timeout
			if h0.riding != null:
				boarded = true
				break
		var k0 := hvt_killed
		var jet_state := -1
		if boarded and jet0 and is_instance_valid(jet0):
			for i in 30:   # wait for the roll
				await get_tree().create_timer(0.5).timeout
				if jet0.state == Airliner.State.ROLL:
					break
			jet_state = jet0.state
			explode(jet0.global_position + Vector3(0, 0.5, 0), 3.5, 1.0)
			await get_tree().create_timer(0.8).timeout
		print("[smoke] hvt by jet: stand ", stand0 != null, " jet ", jet0 != null, " boarded ", boarded, " jet state at hit ", jet_state,
				" (ROLL 2) jet destroyed ", (jet0.is_destroyed if (jet0 and is_instance_valid(jet0)) else false), " hvt killed ", k0, "->", hvt_killed,
				" down ", h0.down)
	# 2. Hellfire on a parked airliner: dies, fuel goes up (+1 token via Airfield.detonated).
	Game.tokens = 0
	var tok0 := Game.tokens
	var parked: Airliner = af.any_parked()
	if parked == null:   # only HVT jets left: take one that isn't the first two HVTs'
		for q in af.planes:
			if is_instance_valid(q) and q.state == Airliner.State.PARKED and not q.is_destroyed:
				var mine := false
				for k in mini(2, hvts.size()):
					if hvts[k].helipad.global_position.distance_to(q.global_position) < 2.5:
						mine = true
				if not mine:
					parked = q
					break
	var pp := parked.global_position
	explode(pp + Vector3(1.0, 0.5, 0), 3.5, 1.0)
	await get_tree().create_timer(1.2).timeout
	print("[smoke] parked airliner hit: destroyed ", parked.is_destroyed, " boomed ", parked._boomed, " tokens ", tok0, "->", Game.tokens,
			" crater under it ", fire_grid.height_at(pp) < -0.2)
	# 3. Crater on the runway, then a departure rolls into it.
	for rz in af.runways:   # both runways: the departure picks either
		fire_grid.crater(Vector3(-10.0, 0, rz), 7.0)
	await get_tree().process_frame
	var runner: Airliner = af.any_parked()
	if runner == null:   # both HVTs are resolved by now: any parked jet will do
		for q in af.planes:
			if is_instance_valid(q) and q.state == Airliner.State.PARKED and not q.is_destroyed:
				runner = q
				break
	Game.tokens = 0
	var tok1 := Game.tokens
	if runner:
		af.depart_plane(runner, true)   # the spare HVT jet is fine for this
	var crashed := false
	for i in 16:
		await get_tree().create_timer(1.0).timeout
		if runner == null or not is_instance_valid(runner) or runner.is_destroyed:
			crashed = runner != null and (not is_instance_valid(runner) or runner.is_destroyed)
			break
	print("[smoke] runway crater: departing plane crashed ", crashed, " tokens ", tok1, "->", Game.tokens)
	# 5. Flyover: appears at cruise height, an airburst drops it, the wreck detonates where it lands.
	af._cruise_t = 0.0
	await get_tree().create_timer(1.5).timeout
	var fly: Airliner = null
	for q in af.planes:
		if is_instance_valid(q) and q.state == Airliner.State.CRUISE:
			fly = q
	Game.tokens = 0
	var tok2 := Game.tokens
	var air_ok := fly != null and fly.airborne()
	if fly:
		explode(fly.predict(0.0), 3.5, 1.0)
	var landed_boom := false
	for i in 8:
		await get_tree().create_timer(0.5).timeout
		if fly and is_instance_valid(fly) and fly._boomed:
			landed_boom = true
			break
	print("[smoke] flyover: airborne ", air_ok, " destroyed ", fly.is_destroyed if (fly and is_instance_valid(fly)) else false,
			" wreck boomed on landing ", landed_boom, " tokens ", tok2, "->", Game.tokens)
	print("[smoke] airport done: ", _load_line())


func _load_line() -> String:
	var main_kids := get_child_count()
	var chunks := get_tree().get_nodes_in_group("chunks").size()
	var kinds: Dictionary = {}
	for c in get_children():
		var k := c.get_class()
		kinds[k] = int(kinds.get(k, 0)) + 1
	return "nodes %d orphans %d main-children %d %s chunks %d (prop chunks %d) soldiers %d visible meshes %d particles %d lights %d tweens %d" % [
		get_tree().get_node_count(), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)), main_kids, str(kinds), chunks,
		_prop_chunks(), get_tree().get_nodes_in_group("soldiers").size(), _visible_meshes(get_tree().root),
		_count_type(get_tree().root, "GPUParticles3D"), _count_type(get_tree().root, "Light3D"), get_tree().get_processed_tweens().size()]


func _prop_chunks() -> int:
	var k := 0
	for c in get_tree().get_nodes_in_group("chunks"):
		if (c as Chunk).building == null:
			k += 1
	return k


func _visible_meshes(n: Node) -> int:
	var k := 0
	if n is MeshInstance3D and (n as MeshInstance3D).is_visible_in_tree():
		k = 1
	elif n is MultiMeshInstance3D and (n as MultiMeshInstance3D).is_visible_in_tree():
		k = 1
	for c in n.get_children():
		k += _visible_meshes(c)
	return k


func _count_type(n: Node, cls: String) -> int:
	var k := 1 if n.is_class(cls) else 0
	for c in n.get_children():
		k += _count_type(c, cls)
	return k


func _bake_stats() -> Dictionary:
	var r := {"buildings": 0, "baked": 0, "chunks": 0, "hidden": 0, "verts": 0, "lit": 0, "stale": 0, "released_hidden": 0, "dirty": 0, "meshes": 0}
	for n in get_tree().get_nodes_in_group("buildings"):
		var b := n as Building
		if b == null:
			continue
		r["buildings"] = int(r["buildings"]) + 1
		r["chunks"] = int(r["chunks"]) + b.chunks.size()
		r["hidden"] = int(r["hidden"]) + b.baked_count()
		if b._bake_dirty:
			r["dirty"] = int(r["dirty"]) + 1
		for c in b.chunks:
			if not is_instance_valid(c):
				continue
			if c.released and not c.visible:
				r["released_hidden"] = int(r["released_hidden"]) + 1
			r["meshes"] = int(r["meshes"]) + c.find_children("*", "MeshInstance3D", true, false).size()
		if b._baked and b._baked.visible:
			r["baked"] = int(r["baked"]) + 1
			if b.is_collapsed:
				r["stale"] = int(r["stale"]) + 1
			var am := b._baked.mesh as ArrayMesh
			if am.get_surface_count() > 1:
				r["lit"] = int(r["lit"]) + 1
			for si in am.get_surface_count():
				r["verts"] = int(r["verts"]) + am.surface_get_array_len(si)
	return r


# ---------------------------------------------------------------- setup

func _setup_environment() -> void:
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = DAY_AMB
	env.ambient_light_energy = 0.55
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	if SHADOW_SPLITS:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_split_1 = 0.55
		sun.directional_shadow_blend_splits = true
	else:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_fade_start = 1.0
	sun.directional_shadow_max_distance = _shadow_distance()
	sun.light_energy = 1.2
	sun.rotation_degrees = Vector3(-SUN_ELEV, SUN_YAW, 0.0)
	sun.shadow_blur = 0.6
	sun.shadow_bias = 0.1
	sun.shadow_normal_bias = 2.0
	add_child(sun)


func _setup_camera() -> void:
	cam_rig = Node3D.new()
	cam_rig.rotation_degrees = Vector3(-PITCH, YAW, 0)
	add_child(cam_rig)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = cam_size
	cam.near = 0.5
	cam.far = 400.0
	cam.position = Vector3(0, 0, CAM_DIST)
	cam_rig.add_child(cam)
	cam.current = true
	scope_cam = Camera3D.new()
	scope_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	scope_cam.fov = 14.0
	scope_cam.near = 0.5
	scope_cam.far = 600.0
	add_child(scope_cam)


func _setup_ground() -> void:
	# Outer plane below the terrain heightmap (which ramps down to meet it);
	# also the safety net for debris flung off the map.
	var ground := StaticBody3D.new()
	_outer_ground = ground
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(400, 2, 400)
	cs.shape = bs
	cs.position.y = OUTER_Y - 1.0
	ground.add_child(cs)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	mi.mesh = pm
	mi.material_override = Palette.mat(Palette.LAND.darkened(0.08))
	mi.position.y = OUTER_Y
	ground.add_child(mi)
	add_child(ground)


## `keep_run`: the next sector of a journey — the run (score, tokens, boosts,
## bank ledger) carries over; otherwise a fresh run.
func _regenerate(new_seed: int, keep_run := false) -> void:
	if world:
		world.free()
	if keep_run:
		Game.next_sector()
		sector += 1
	else:
		Game.reset()
		sector = 1
		_settled = 0
	sector_base = Game.score
	journey = not daily and not Mission.is_tutorial(tier)
	seed_value = new_seed
	rng.seed = new_seed
	world = Node3D.new()
	add_child(world)
	fire_pool = FirePool.new()
	world.add_child(fire_pool)
	fire_grid = FireGrid.new()
	world.add_child(fire_grid)
	fire_grid.fire_pool = fire_pool
	var m := Mission.tier(tier)
	var size := float(m.get("size", 1))
	if OS.has_environment("BIU_SIZE"):   # headless: force the map size
		size = clampf(float(OS.get_environment("BIU_SIZE")), 1.0, 4.0)
	if Mission.is_tutorial(tier):
		size = 1.0
	world_size = WORLD * size
	# 80 m → 64 tiles = 96 m: play area + ramp to the outer plane; tiled in 24 m terrain tiles.
	fire_grid.setup(FireGrid.tiles_for(world_size), 1.5, rng, world_size * 0.5 + FireGrid.PLAY_MARGIN)
	fire_grid.ignited.connect(_on_tile_ignited)

	var stats: Dictionary = WorldGen.generate(world, rng, fire_grid, world_size, m)
	_stats = stats
	buildings_total = int(stats["buildings"])
	_bake_ms = int(stats.get("bake_ms", 0))
	buildings_down = 0
	toppled = 0
	Chunk.debris_contacts = 0
	Chunk.debris_hits = 0
	Chunk.debris_dmg = 0.0
	Chunk.debris_targets.clear()
	var top_y := 0.0   # tallest roof on the map → the drones' flight ceiling
	for b in get_tree().get_nodes_in_group("buildings"):
		if b is Building:
			b.collapsed.connect(_on_building_collapsed.bind(b as Building))
			b.sheared.connect(func(f: int, value: int) -> void:
				shake = maxf(shake, 0.5)
				Game.haptic(45)
				hud.toast("TOP SHEARED  +%d" % value, Color("FF9500")))
			for c in (b as Building).chunks:
				top_y = maxf(top_y, c.global_position.y + 1.0)
	Drone.cruise_alt = maxf(Drone.CRUISE_ALT, top_y + 3.0)
	for bar in get_tree().get_nodes_in_group("barrels"):   # Barrel, Vehicle, Airfield (planes relay through it)
		if bar is Barrel:
			var brl := bar as Barrel
			brl.detonated.connect(func(p: Vector3, r: float, pw: float) -> void: _on_barrel(p, r, pw, brl.label, brl.pays_token))
		elif bar.has_signal("detonated"):
			bar.detonated.connect(_on_barrel)
	hvts = stats["hvts"]
	roads = stats["roads"]
	mode = String(m.get("mode", ""))
	director = stats.get("director") as TrenchDirector
	if director:
		director.held.connect(func() -> void: _end_mission(true))
		director.breached.connect(func() -> void: _end_mission(false))
		director.operative_lost.connect(func(who: String) -> void:
			hud.toast("%s DOWN" % who, Color("E8473A"))
			Sfx.play("sting")
			Game.haptic(90)
			shake = maxf(shake, 0.6))
		director.officer_killed.connect(func(sniped: bool, pos: Vector3) -> void:
			# The officer is the scope's target in the finale: a round on him pays
			# a token back (the scope cost one); a bomb kill just routs the squad.
			if sniped:
				Game.add(800, true, pos + Vector3(0, 1, 0))
				Game.add_tokens(1)
				hud.toast("OFFICER SNIPED  +1 TOKEN — SQUAD ROUTS", Color("E8473A"))
				Sfx.play("sting")
			else:
				Game.add(300, true, pos + Vector3(0, 1, 0))
				hud.toast("OFFICER DOWN — SQUAD ROUTS", Color("E8A33A"))
			_hint("officer"))
		hud.set_front(0.0, director.reserves, 0)
		for h in hvts:   # the captain: his death takes the head off the attack
			h.killed.connect(func(_h: Hvt) -> void:
				director.on_captain_killed()
				hud.toast("CAPTAIN DOWN — THE ATTACK FALTERS", Color("E8C246")))
	hvt = hvts[0] if not hvts.is_empty() else null
	hvt_killed = 0
	hvt_escaped = 0
	_sniper_queue.clear()
	for h in hvts:
		h.exposed.connect(_on_hvt_exposed)
		h.escaped.connect(_on_hvt_escaped)
		h.killed.connect(_on_hvt_killed)
	hud.set_hvts(0, 0, hvts.size())
	_mission_over = false
	_last_success = false
	mission_score = 0
	hud.set_mission_score(0)
	hud.set_continue("")
	hud.hide_result()
	if sniper_active:
		_exit_sniper()
	_end_bullet_time()
	hud.set_seed(seed_value, String(m["name"]), 0 if Mission.is_tutorial(tier) else tier - Mission.first_real() + 1,
			Game.daily_date() if daily else "", sector if journey else 0)
	_hints_shown.clear()
	hud.set_hint("")
	if m.has("weapon"):
		weapon = Weapon[String(m["weapon"])]
		hud.set_weapon(weapon)
	elif not keep_run:   # a new game starts on the Dart; a sector change keeps your pick
		weapon = Weapon.DRONE
		hud.set_weapon(weapon)
	_hint("start")
	Game.best_for_label = Game.best(_score_key())
	hud.set_best(Game.best_for_label)
	if title_mode:
		hud.show_title(true)   # refresh the subtitle for the new map / daily
	hud.set_wreckage(0.0)
	cam_rig.position = Vector3.ZERO
	cam_size = 90.0
	drone_pips = DRONE_PIPS
	_pip_t = 0.0
	hud.set_drone_pips(drone_pips, 0.0)
	night.set_night(night.night)   # new panes, same time of day
	Vehicle._spots_on = 0


# ---------------------------------------------------------------- frame

func _process(dt: float) -> void:
	if cooldown > 0.0:
		cooldown = maxf(cooldown - dt, 0.0)
		hud.set_cooldown(cooldown / cooldown_total)
	if drone_pips < DRONE_PIPS:
		var recharge := DRONE_RECHARGE * Game.pip_recharge_mult()
		_pip_t += dt
		if _pip_t >= recharge:
			_pip_t -= recharge
			drone_pips += 1
		hud.set_drone_pips(drone_pips, _pip_t / recharge)
	shake = maxf(shake - dt * 1.6, 0.0)
	if director and is_instance_valid(director):
		_front_t -= dt
		if _front_t <= 0.0:
			_front_t = 0.5
			hud.set_front(director.front(), director.reserves, director.lost)
	if _touches.size() == 1 and not _moved and _guiding == null and not sniper_active and not title_mode \
			and weapon in [Weapon.DRONE, Weapon.THERMITE, Weapon.RECON] \
			and Time.get_ticks_msec() - _press_ms >= int(HOLD_T * 1000.0):
		_start_guide(_press_pos)
	if Game.rampage_t > 0.0:
		Game.rampage_t = maxf(Game.rampage_t - dt / maxf(Engine.time_scale, 0.01), 0.0)
		hud.set_rampage(Game.rampage_t)
		if Game.rampage_t <= 0.0:
			hud.toast("RAMPAGE OVER", Color("E8A33A"))
			hud.set_weapon(weapon)
	if Mission.is_tutorial(tier) and not "aa_down" in _hints_shown and "start" in _hints_shown:
		var live := false
		for n in get_tree().get_nodes_in_group("aa"):
			if n is AaTurret and not (n as AaTurret).is_dead:
				live = true
				break
		if not live and Mission.tier(tier).get("hints", {}).has("aa_down"):
			_hint("aa_down")
	if title_mode:
		# Slow drift over the map as the title backdrop.
		_drift_t += dt
		var lim := world_size * 0.25
		cam_rig.position = Vector3(sin(_drift_t * 0.09) * lim, 0.0, cos(_drift_t * 0.07) * lim)
		cam_size = 70.0
	cam.size = lerpf(cam.size, cam_size, minf(dt * 10.0, 1.0))
	cam.position = Vector3(0, 0, CAM_DIST) + Vector3(randf_range(-1, 1), randf_range(-1, 1), 0) * shake
	time_of_day = fmod(time_of_day + dt / DAY_LENGTH, 1.0)
	_update_sun()
	if _bullet_time:
		_sniper_t += dt / maxf(Engine.time_scale, 0.01)
		if _sniper_t >= SNIPER_WINDOW or hvt == null or not is_instance_valid(hvt) or hvt.down:
			_end_bullet_time()
	if sniper_active and _scope_free:
		var rdt := dt / maxf(Engine.time_scale, 0.01)
		_sniper_t += rdt
		if _sniper_t >= SCOPE_WINDOW and not _sniper_closing:
			hud.toast("SCOPE CLOSED", Color("E8A33A"))
			_close_sniper_after(0.1)
		if _aiming:
			_sweep_scope(rdt)
		scope_cam.global_position = scope_cam.global_position.lerp(_scope_centre + _scope_offset, minf(rdt * 4.0, 1.0))
		_scope_look = _scope_look.lerp(_scope_centre, minf(rdt * 2.2, 1.0))
		scope_cam.look_at(_scope_look, Vector3.UP)
	elif sniper_active and hvt and is_instance_valid(hvt):
		var rdt := dt / maxf(Engine.time_scale, 0.01)
		_sniper_t += rdt
		if _sniper_t >= SNIPER_WINDOW and not _sniper_closing:
			hud.toast("WINDOW CLOSED", Color("E8A33A"))
			_close_sniper_after(0.1)
		var tgt := hvt.global_position + Vector3(0, 0.4, 0)
		scope_cam.global_position = scope_cam.global_position.lerp(tgt + _scope_offset, minf(rdt * 4.0, 1.0))
		_scope_look = _scope_look.lerp(tgt, minf(rdt * 2.2, 1.0))
		scope_cam.look_at(_scope_look, Vector3.UP)


## Shadow map depth range fitted to what the ortho camera can see: the ground
## sits CAM_DIST from the rig, the near/far screen edges ±size·cos(pitch)/2
## along the view axis, plus a margin for the outer plane. The old fixed 260
## wasted a third of the depth precision at the default zoom.
func _shadow_distance() -> float:
	return CAM_DIST + cam_size * 0.5 * cos(deg_to_rad(PITCH)) + 24.0


func _update_sun() -> void:
	var day := 0.5 - 0.5 * cos(time_of_day * TAU)
	var elev := lerpf(-12.0, 62.0, day)
	var lit := clampf(elev / 20.0, 0.0, 1.0)
	if SUN_MOTION:
		var e := maxf(elev, SUN_ELEV_MIN)
		var yaw := SUN_YAW + sin(time_of_day * TAU) * SUN_YAW_SWING
		if SUN_STEP > 0.0:
			e = snappedf(e, SUN_STEP)
			yaw = snappedf(yaw, SUN_STEP)
		sun.rotation_degrees = Vector3(-e, yaw, 0.0)
	sun.directional_shadow_max_distance = _shadow_distance()
	sun.light_energy = lerpf(0.0, 1.3, lit)
	sun.shadow_enabled = elev > 3.0
	sun.light_color = Color(1.0, 0.82, 0.62).lerp(Color(1.0, 0.98, 0.93), clampf((elev - 10.0) / 40.0, 0.0, 1.0))
	env.ambient_light_color = NIGHT_AMB.lerp(DAY_AMB, lit)
	env.ambient_light_energy = lerpf(0.75, 0.55, lit)
	env.background_color = NIGHT_SKY.lerp(DAY_SKY, lit)
	night.update(lit)


# ---------------------------------------------------------------- input

func _unhandled_input(e: InputEvent) -> void:
	if _travelling:
		return
	if e is InputEventScreenTouch:
		if e.pressed:
			_touches[e.index] = e.position
			if _touches.size() == 1:
				_press_pos = e.position
				_press_ms = Time.get_ticks_msec()
				_moved = false
				if sniper_active and not _sniper_closing:
					# Scope: the reticle jumps to the finger and rides it until release.
					_aiming = true
					hud.set_crosshair(e.position + Vector2(0, -AIM_LIFT))
			else:
				_moved = true
				_lining = false
				if _guiding != null:
					_release_guide()
				hud.clear_strike_line()
				_pinch_d = _pinch_distance()
		else:
			_touches.erase(e.index)
			if e.index == 0 and _touches.is_empty():
				if sniper_active:
					if _aiming:
						_sniper_shot(hud.crosshair_pos())
				elif _guiding != null:
					_release_guide()
				elif _lining:
					_fire_gun_run(_press_pos, e.position)
				elif not _moved:
					_fire_at(e.position)
			_aiming = false
			_lining = false
			if _guiding != null:
				_release_guide()
			hud.clear_strike_line()
			if _touches.size() < 2:
				_pinch_d = 0.0
	elif e is InputEventScreenDrag:
		_touches[e.index] = e.position
		if _touches.size() == 1:
			if (e.position - _press_pos).length() > 14.0:
				_moved = true
			if sniper_active:
				if _aiming:
					hud.set_crosshair(e.position + Vector2(0, -AIM_LIFT))
			elif _guiding != null:
				_steer_guide(e.position)
			elif weapon == Weapon.GUN_RUN and not _mission_over:
				# One finger draws the strafe line instead of panning.
				if _moved:
					_lining = true
					hud.set_strike_line(_press_pos, e.position, _line_ok(_press_pos, e.position))
			elif _moved:
				_pan(e.relative)
		else:
			var d := _pinch_distance()
			if _pinch_d > 0.0 and d > 0.0:
				cam_size = clampf(cam_size * _pinch_d / d, 14.0, 160.0)
			_pinch_d = d
	elif e is InputEventMagnifyGesture:
		cam_size = clampf(cam_size / e.factor, 14.0, 160.0)
	elif e is InputEventMouseButton and e.pressed:
		if e.button_index == MOUSE_BUTTON_WHEEL_UP:
			cam_size = clampf(cam_size * 0.9, 14.0, 160.0)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cam_size = clampf(cam_size / 0.9, 14.0, 160.0)


func _pinch_distance() -> float:
	if _touches.size() < 2:
		return 0.0
	var pts: Array = _touches.values()
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	return a.distance_to(b)


func _pan(rel: Vector2) -> void:
	var vp_h := float(get_viewport().get_visible_rect().size.y)
	var upp := cam_size / vp_h
	var right := cam.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var move := (-rel.x * right + rel.y * fwd / sin(deg_to_rad(PITCH))) * upp
	var p := cam_rig.position + move
	var lim := world_size * 0.6
	cam_rig.position = Vector3(clampf(p.x, -lim, lim), 0.0, clampf(p.z, -lim, lim))


func _ground_point(screen: Vector2) -> Vector3:
	var o := cam.project_ray_origin(screen)
	var d := cam.project_ray_normal(screen)
	if absf(d.y) < 0.0001:
		return Vector3.INF
	var t := -o.y / d.y
	if t < 0.0:
		return Vector3.INF
	return o + d * t


# ---------------------------------------------------------------- strikes

func _on_weapon_selected(i: int) -> void:
	weapon = i as Weapon
	hud.set_weapon(i)


func _on_new_map() -> void:
	_regenerate(randi())


## Result panel / continue button. Journey: a cleared sector moves out to the
## next tier with the run intact; a finished or lost journey starts a new one
## from the first real tier. Daily: one map, NEXT drops back to the ladder.
## Tutorials climb (T3 → SUBURBS starts a journey).
func _on_next_map() -> void:
	if _travelling:
		return
	_settle_run()
	if daily:
		daily = false
	elif journey:
		if _journey_continues() and tier + 1 < Mission.count():
			_move_out()
			return
		tier = Mission.first_real()
	elif _last_success:
		tier = mini(tier + 1, Mission.count() - 1)
	_regenerate(randi())


func _journey_continues() -> bool:
	return _last_success or not JOURNEY_ENDS_ON_ESCAPE


## The travel beat: the camera flies east the whole way — out over the old
## sector, through a short haze (under which the next sector is built and the
## rig is moved back west by the same distance), and in over the new one. One
## direction, no stop: the ortho view's ground footprint is ~180 m deep, so a
## visible swap would read as a halt. Input is off until the camera settles.
const TRAVEL_D := 60.0     # m flown each side of the swap
const TRAVEL_T := 1.0      # s each side
const TRAVEL_FADE := 0.35  # s of haze either side of the swap

func _move_out() -> void:
	_travelling = true
	hud.set_continue("")
	hud.hide_result()
	if sniper_active:
		_exit_sniper()
	_end_bullet_time()
	var next_name := String(Mission.tier(tier + 1)["name"])
	hud.toast("MOVING OUT  →  %s" % next_name, Color("2FAF8E"))
	Sfx.play("sting")
	var tw := create_tween()
	tw.tween_property(cam_rig, "position", cam_rig.position + Vector3(TRAVEL_D, 0, 0), TRAVEL_T).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_SINE)
	get_tree().create_timer(TRAVEL_T - TRAVEL_FADE, false, false, true).timeout.connect(func() -> void:
		hud.fade_to(1.0, TRAVEL_FADE))
	await tw.finished
	tier += 1
	_regenerate(randi(), true)              # resets the rig to the new sector's centre…
	cam_rig.position = Vector3(-TRAVEL_D, 0, 0)   # …so keep flying east into it
	var tw2 := create_tween()
	tw2.tween_property(cam_rig, "position", Vector3.ZERO, TRAVEL_T).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_SINE)
	hud.fade_to(0.0, TRAVEL_FADE)
	await tw2.finished
	_travelling = false


## Bank and record whatever the run has earned so far beyond what's already
## been settled. Called at mission end and again when leaving the map, so a
## scorched-earth stay after the last HVT still counts.
var _settled := 0
var mission_score := 0   # score at the moment the last HVT resolved: what BEST and the boards see

func _settle_run() -> void:
	if not _mission_over:
		return
	# Everything banks (the garage rewards the scorched-earth stay); only the
	# mission score counts for BEST and the boards (Joey, 2026-11-01: be
	# strategic and destructive *before* the last HVT is dead).
	var delta := Game.score - _settled
	if delta > 0:
		Game.add_bank(delta)
		_settled = Game.score
	var key := _score_key()
	if Game.record(key, _sector_score()):
		hud.set_best(Game.best(key))


## What the tier/daily board sees: this map's own points (a journey carries
## earlier sectors' score in `mission_score`; the all-time board takes that).
func _sector_score() -> int:
	return mission_score - sector_base


## Arcade name entry when the run makes a board (its tier/daily, or all-time).
func _maybe_enter_name() -> void:
	if Mission.is_tutorial(tier) and not daily:
		return
	var key := _score_key()
	var on_key := Game.qualifies(key, _sector_score()) and not Game.has_entry(key)
	var on_all := Game.qualifies("all", mission_score) and not Game.has_entry("all")
	if Game.has_entry("all"):
		Game.update_run("all", mission_score)   # a journey already on the board: raise its run total
	if not (on_key or on_all):
		return
	var where := ("DAILY " + Game.daily_date().substr(5)) if daily else String(Mission.tier(tier)["name"])
	hud.show_entry("%s   ·   %s" % [where, _fmt_score(_sector_score() if on_key else mission_score)])


func _fmt_score(n: int) -> String:
	var t := str(n)
	var out := ""
	while t.length() > 3:
		out = "," + t.substr(t.length() - 3) + out
		t = t.substr(0, t.length() - 3)
	return t + out


func _on_name_entered(name: String) -> void:
	var key := _score_key()
	var r := Game.submit(key, name, _sector_score(), hvt_killed, hvts.size(),
		("DAILY" if daily else String(Mission.tier(tier)["name"])), mission_score)
	var rank := int(r["rank"])
	var all := int(r["all"])
	if rank > 0 or all > 0:
		var msg := ""
		if rank > 0:
			msg = "#%d %s" % [rank, ("TODAY" if daily else String(Mission.tier(tier)["name"]))]
		if all > 0:
			msg += ("   ·   " if msg != "" else "") + "#%d ALL-TIME" % all
		hud.toast(msg, Color("E8C246"))
		Sfx.play("ding", -2.0)


## Tutorial hints: data in the tier row, shown once per map on the named event.
func _hint(ev: String) -> void:
	var m := Mission.tier(tier)
	if not m.has("hints") or ev in _hints_shown or title_mode:
		return
	var hints: Dictionary = m["hints"]
	if not hints.has(ev):
		return
	_hints_shown.append(ev)
	hud.set_hint(String(hints[ev]))


func _score_key() -> String:
	return ("daily:" + Game.daily_date()) if daily else ("tier:%d" % tier)


func _fire_at(screen: Vector2) -> void:
	var p := _ground_point(screen)
	if p == Vector3.INF:
		return
	if weapon in [Weapon.DRONE, Weapon.RECON, Weapon.THERMITE]:
		_launch_drone(p)
		return
	if weapon == Weapon.GUN_RUN:
		hud.toast("DRAG A LINE", Color("E8A33A"))
		return
	if cooldown > 0.0:
		return
	# Tapping the patrol gunship (or an airliner in the air) aims the strike at
	# where it will be when the missile arrives: an airburst, the only way
	# ordnance reaches it.
	var gun := _pick_air(screen)
	match weapon:
		Weapon.HELLFIRE:
			if not Game.spend_tokens(Game.HELLFIRE_COST):
				hud.toast("NEED 1 TOKEN", Color("E8473A"))
				return
			cooldown_total = 0.9
			cooldown = cooldown_total
			_missile(_lead(gun, 0.4, p), 0.4, 3.5 * Game.blast_mult(), 1.0, 0.25)
		Weapon.TOMAHAWK:
			if not Game.rampage() and not Game.spend_tokens(Game.TOMAHAWK_COST):
				hud.toast("NEED %d TOKENS" % Game.TOMAHAWK_COST, Color("E8473A"))
				return
			cooldown_total = 0.7 if Game.rampage() else 1.6
			cooldown = cooldown_total
			_missile(_lead(gun, 1.3, p), 1.3, 7.0 * Game.blast_mult(), 1.9, 0.5)
		Weapon.ROVER:
			if not Game.spend_tokens(Game.ROVER_COST):
				hud.toast("NEED %d TOKENS" % Game.ROVER_COST, Color("E8473A"))
				return
			cooldown_total = 2.0
			cooldown = cooldown_total
			_rover(p)


## Spend a pip and launch whichever drone is selected. Returns null if no pip.
func _launch_drone(p: Vector3) -> Drone:
	if drone_pips <= 0:
		hud.toast("RECHARGING", Color("7EC3D6"))
		return null
	drone_pips -= 1
	hud.set_drone_pips(drone_pips, _pip_t / (DRONE_RECHARGE * Game.pip_recharge_mult()))
	match weapon:
		Weapon.RECON:
			# Costs a pip: recon vs. strike is a real choice. Dies to AA like a Dart.
			var r := ReconDrone.launch_recon(self, _edge_point_toward(p), p)
			_hint("recon")
			return r
		Weapon.THERMITE:
			var t := ThermiteDrone.launch_thermite(self, _edge_point_toward(p), p)
			t.drip.connect(_on_thermite_drip)
			return t
	var d := Drone.launch(self, _edge_point_toward(p), p)
	d.impact.connect(_on_drone_impact)
	return d


## Hold-to-guide: the drone launches at once and follows the finger at altitude;
## release commits it (Dart dives, thermite hovers, recon orbits where you left it).
func _start_guide(screen: Vector2) -> void:
	var p := _ground_point(screen)
	if p == Vector3.INF:
		return
	_moved = true   # the release must not fire a second, unguided drone
	var d := _launch_drone(p)
	if d == null:
		return
	d.guided = true
	_guiding = d
	_guide_ring = _ring_marker(p, 2.2)
	Sfx.play("lock", -8.0)


func _steer_guide(screen: Vector2) -> void:
	if _guiding == null or not is_instance_valid(_guiding):
		_release_guide()
		return
	var p := _ground_point(screen)
	if p == Vector3.INF:
		return
	_guiding.target = p
	if _guide_ring:
		_guide_ring.position = p + Vector3(0, 0.08, 0)


func _release_guide() -> void:
	if _guiding != null and is_instance_valid(_guiding):
		_guiding.guided = false
	_guiding = null
	if _guide_ring:
		_guide_ring.queue_free()
		_guide_ring = null


## The airborne thing under the tap, if any: the gunship or a flying airliner.
func _pick_air(screen: Vector2) -> Heli:
	var o := cam.project_ray_origin(screen)
	var d := cam.project_ray_normal(screen)
	var best: Heli = null
	var best_t := INF
	for grp: String in ["gunships", "planes"]:
		for n in get_tree().get_nodes_in_group(grp):
			var h := n as Heli
			if h == null or h.is_destroyed:
				continue
			if h is Airliner and not (h as Airliner).airborne():
				continue
			var hp := h.global_position + Vector3(0, 0.9, 0)
			var t := (hp - o).dot(d)
			var r := 2.2 if h is Gunship else 4.5   # an airliner is a bigger target
			if t > 0.0 and t < best_t and (o + d * t).distance_to(hp) < r:
				best = h
				best_t = t
	return best


func _lead(h: Heli, flight: float, fallback: Vector3) -> Vector3:
	if h == null:
		return fallback
	return h.call("predict", flight)


func _edge_point_toward(p: Vector3) -> Vector3:
	# Drones come in from the camera's bottom edge so the player sees the whole run.
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var edge := world_size * 0.5 + 12.0
	return Vector3(p.x, 0.0, p.z) - fwd * edge + Vector3(randf_range(-6, 6), 0, randf_range(-6, 6))


func _line_ok(sa: Vector2, sb: Vector2) -> bool:
	var pa := _ground_point(sa)
	var pb := _ground_point(sb)
	return pa != Vector3.INF and pb != Vector3.INF and pa.distance_to(pb) >= GUNRUN_MIN


## Line weapon: the jet strafes from the press point toward the release point.
func _fire_gun_run(sa: Vector2, sb: Vector2) -> void:
	var pa := _ground_point(sa)
	var pb := _ground_point(sb)
	if pa == Vector3.INF or pb == Vector3.INF:
		return
	if pa.distance_to(pb) < GUNRUN_MIN:
		hud.toast("DRAG A LONGER LINE", Color("E8A33A"))
		return
	if cooldown > 0.0:
		return
	if not Game.spend_tokens(Game.GUNRUN_COST):
		hud.toast("NEED %d TOKENS" % Game.GUNRUN_COST, Color("E8473A"))
		return
	if pa.distance_to(pb) > GUNRUN_MAX:
		pb = pa + (pb - pa).normalized() * GUNRUN_MAX
	cooldown_total = 3.0
	cooldown = cooldown_total
	_gunrun_hits = 0
	var g := GunRun.launch(self, pa, pb)
	g.strafe.connect(_strafe_hit)
	g.downed.connect(_on_gunrun_downed)
	hud.toast("GUN RUN INBOUND", Color("E8A33A"))


## One cannon hit. Finds the first thing under the aim point (a roof or the
## ground), then chips what's within GUNRUN_R: shreds vehicles, AA and
## soldiers, scars the ground, nicks buildings — a line, not a crater.
func _strafe_hit(aim: Vector3, dir: Vector3) -> void:
	if world == null:
		return
	_gunrun_hits += 1
	var space := get_world_3d().direct_space_state
	var rq := PhysicsRayQueryParameters3D.create(aim + Vector3(0, 30.0, 0), aim + Vector3(0, -3.0, 0))
	var rr := space.intersect_ray(rq)
	var pos := aim
	if rr.has("position"):
		pos = rr["position"]
	if _gunrun_hits % 2 == 0:   # 14 SFX voices: don't let the cannon recycle a boom
		Sfx.play("crack", -11.0, 0.2)
	if _gunrun_hits % 3 == 1:
		ExplosionFX.spawn(self, pos, 0.8)
	if pos.y <= 2.5:
		fire_grid.crater(pos, 1.0)
	var q := PhysicsShapeQueryParameters3D.new()
	var sh := SphereShape3D.new()
	sh.radius = GUNRUN_R
	q.shape = sh
	q.transform = Transform3D(Basis(), pos)
	q.collide_with_areas = false
	q.exclude = [fire_grid.terrain.body.get_rid(), _outer_ground.get_rid()]
	var flat := dir
	flat.y = 0.0
	flat = flat.normalized()
	for h in space.intersect_shape(q, 256):
		var b: Object = h["collider"]
		if not (b is Node3D):
			continue
		var bp: Vector3 = (b as Node3D).global_position
		var fall := clampf(1.0 - bp.distance_to(pos) / (GUNRUN_R * 1.6), 0.25, 1.0)
		if b is Chunk:
			var c := b as Chunk
			if c.released:
				c.apply_central_impulse((flat + Vector3.UP * 0.6).normalized() * c.mass * 4.0)
			elif c.get_parent() is Vehicle:
				c.damage(1.5 * fall, pos - flat, 0.6)   # 30 mm vs. thin skin
			else:
				c.damage(0.9 * fall, pos - flat, 0.5)
		elif b is Soldier:
			if not (b as Soldier).down:
				(b as Soldier).knock(flat * 8.0 + Vector3.UP * 7.0 + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)))
		elif b is Heli:
			(b as Heli).damage(1.0, pos, 0.6)
		elif b is AaTurret:
			(b as AaTurret).damage(0.5, pos, 0.5)
		elif b is Hvt:
			var hv := b as Hvt
			if hv.is_sheltered():
				hv.evacuate()
			elif not hv.down and hv.riding == null:
				hv.kill(flat * 12.0 + Vector3.UP * 8.0)
				Game.add(1000, true, bp + Vector3(0, 1, 0))
				Sfx.play("sting")
				hud.toast("HVT DOWN", Color("E8473A"))
		elif b is Barrel:
			(b as Barrel).hit()
		elif b is RigidBody3D and not (b as RigidBody3D).freeze:
			(b as RigidBody3D).apply_central_impulse(flat * 3.0)
	# The gunship orbits at 9 m, above the ground query: a strip under it still hits.
	for n in get_tree().get_nodes_in_group("gunships"):
		var gs := n as Gunship
		if gs and not gs.is_destroyed:
			var gp := gs.global_position
			if Vector2(gp.x - pos.x, gp.z - pos.z).length() < 2.5:
				gs.damage(1.0, pos, 0.6)
	for n in get_tree().get_nodes_in_group("soldiers"):
		var sol := n as Soldier
		if sol and not sol.down and sol.global_position.distance_to(pos) < 4.5:
			sol.panic(pos)


func _on_gunrun_downed(pos: Vector3) -> void:
	hud.toast("GUN RUN DOWN", Color("E8473A"))
	explode(pos, 3.0, 1.0)


func _on_drone_impact(pos: Vector3) -> void:
	explode(pos, 2.2 * Game.blast_mult(), 0.75)


## One thermite droplet landed. Whatever it touched burns fast and spreads
## (Chunk.ignite(fast)); fuses light; bare ground catches. Concrete
## (non-flammable chunks) shrugs it off. Deliberately not `explode`.
var _drips := 0

func _on_thermite_drip(pos: Vector3, hit: Object) -> void:
	if world == null:
		return
	_drips += 1
	if _drips % 4 == 1:
		Sfx.play("pop", -14.0, 0.2)
	if hit is Chunk:
		var c := hit as Chunk
		var fresh := c.flammable and not c.burning and not c.released
		c.ignite(true)
		if fresh and _drips % 3 == 1:
			hud.toast("BURN THROUGH", Color("FF8A2A"))
	elif hit is Barrel:
		(hit as Barrel).light(0.4)
		hud.toast("FUSE LIT", Color("E8742F"))
	elif hit is Soldier:
		var sol := hit as Soldier
		if not sol.down and sol.ablaze <= 0.0:
			sol.catch_fire(pos)
			hud.toast("COOKED", Color("FF8A2A"))
		fire_grid.ignite_hot(pos, 0.6, THERMITE_HOT_T)
	elif hit is AaTurret or hit is Heli:
		Sfx.play("zap", -12.0)   # armour: sparks
	else:
		# Thermite's ground fire is the hot one: extra fuel, eager spread for a while.
		fire_grid.ignite_hot(pos, 1.1, THERMITE_HOT_T)
	ExplosionFX.spawn(self, pos, 0.5 if _drips % 2 == 0 else 0.3)   # white-hot sparks on every droplet


## Ground drone: enters on the road nearest the camera-bottom edge, drives the
## grid to the road point nearest the tap, then straight across to it.
func _rover(p: Vector3) -> void:
	var entry := _edge_point_toward(p)
	if ROVER_ENTRY == "nearest":
		# Nearest map edge to the tap: push the tap point out to the boundary
		# along its dominant axis, then snap to the road grid there.
		var half := world_size * 0.5 + 4.0
		entry = Vector3(signf(p.x) * half, 0.0, p.z) if absf(p.x) > absf(p.z) else Vector3(p.x, 0.0, signf(p.z) * half)
	var start: Vector3 = roads.snap(entry)["pos"] if roads else entry
	var near_tap: Vector3 = roads.snap(p)["pos"] if roads else p
	var wps: Array[Vector3] = roads.route(start, near_tap) if roads else []
	var r := Rover.launch(self, start, wps, p)
	var ring := _ring_marker(p, ROVER_R * 0.5)
	r.detonated.connect(func(at: Vector3) -> void:
		ring.queue_free()
		hud.toast("ROVER", Color("E8742F"))
		explode(at, ROVER_R * Game.blast_mult(), ROVER_POWER))
	r.destroyed.connect(func(at: Vector3) -> void:
		ring.queue_free()
		hud.toast("ROVER LOST", Color("E8A33A"))
		explode(at, 2.5, 0.8))
	Sfx.play("whoosh", -10.0, 0.2)


func _ring_marker(at: Vector3, radius: float) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = radius - 0.25
	tm.outer_radius = radius
	tm.rings = 48
	tm.ring_segments = 4
	ring.mesh = tm
	var mm := StandardMaterial3D.new()
	mm.albedo_color = Color(0.9, 0.25, 0.2, 0.45)
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring.material_override = mm
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = at + Vector3(0, 0.08, 0)
	add_child(ring)
	return ring


func _missile(target: Vector3, flight: float, radius: float, power: float, girth: float, show_marker := true) -> void:
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(girth, girth, girth * 5.0)
	m.mesh = bm
	m.material_override = Palette.mat(Palette.GLASS)
	add_child(m)
	var start := target + Vector3(18.0, 40.0, 18.0)
	m.look_at_from_position(start, target, Vector3.UP)

	var marker := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = 0.02
	cm.radial_segments = 32
	cm.rings = 1
	marker.mesh = cm
	var mm := StandardMaterial3D.new()
	mm.albedo_color = Color(0.9, 0.25, 0.2, 0.3)
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker.material_override = mm
	marker.position = target + Vector3(0, 0.05, 0)
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.visible = show_marker
	add_child(marker)

	var tw := create_tween()
	tw.tween_property(m, "global_position", target, flight).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.tween_callback(_impact.bind(m, marker, target, radius, power))


func _impact(missile: Node, marker: Node, pos: Vector3, radius: float, power: float) -> void:
	missile.queue_free()
	marker.queue_free()
	explode(pos, radius, power)


func explode(pos: Vector3, radius: float, power: float) -> void:
	_hint("blast")
	ExplosionFX.spawn(self, pos, radius)
	var airburst := pos.y > 2.5
	if not airburst:
		fire_grid.crater(pos, radius)
	Sfx.play("boom_big" if radius >= 5.0 else "boom", 0.0 if radius >= 5.0 else -3.0, 0.15)
	shake = maxf(shake, radius * 0.07)
	Game.haptic(60 if radius >= 5.0 else (30 if radius >= 3.0 else 12))

	var space := get_world_3d().direct_space_state
	var q := PhysicsShapeQueryParameters3D.new()
	var s := SphereShape3D.new()
	s.radius = radius
	q.shape = s
	q.transform = Transform3D(Basis(), pos)
	q.collide_with_areas = false
	# The heightfield reports a hit per overlapping triangle (hundreds for a
	# Tomahawk) and would eat the result cap, dropping chunks at random.
	q.exclude = [fire_grid.terrain.body.get_rid(), _outer_ground.get_rid()]
	for h in space.intersect_shape(q, 1024):
		var b: Object = h["collider"]
		if not (b is Node3D):
			continue
		var bp: Vector3 = (b as Node3D).global_position
		# Plateau falloff (2026-11-01): near-full damage through the inner two
		# thirds, tailing off only at the rim. Linear falloff made every blast a
		# point weapon — a Hellfire 2 m off did half damage and nothing fell.
		var k := bp.distance_to(pos) / radius
		var fall := clampf(1.0 - k * k, 0.0, 1.0)
		if b is Chunk:
			var c := b as Chunk
			if fall > 0.55 and randf() < 0.14:
				c.ignite()
			if c.released:
				var dir := bp - pos
				dir.y += radius * 0.4
				c.apply_central_impulse(dir.normalized() * power * fall * c.mass * 5.0)
			else:
				c.damage(power * fall * 1.7, pos, power * 4.0)
		elif b is Soldier:
			var dir := bp - pos
			dir.y = 0.0
			if dir.length() < 0.2:
				dir = Vector3(randf_range(-1, 1), 0, randf_range(-1, 1))
			dir = dir.normalized()
			# Cartoon launch: strong outward shove plus a big vertical kick.
			var v := (10.0 + 14.0 * fall) * power
			(b as Soldier).knock(dir * v + Vector3.UP * v * 0.8)
		elif b is Heli:
			# A clean Hellfire (power 1.0) kills a landed heli (hp 2.0): stranding
			# him is worth one token. Rim hits still take two.
			(b as Heli).damage(power * fall * 2.1, pos, power)
		elif b is AaTurret:
			(b as AaTurret).damage(power * fall * 1.5, pos, power)
		elif b is Hvt:
			if (b as Hvt).is_sheltered():
				(b as Hvt).evacuate()
				continue
			var hd := bp - pos
			hd.y = 0.0
			hd = hd.normalized() if hd.length() > 0.2 else Vector3(1, 0, 0)
			var hv := (10.0 + 14.0 * fall) * power
			(b as Hvt).kill(hd * hv + Vector3.UP * hv * 0.8)
			Game.add(1000, true, bp + Vector3(0, 1, 0))
			Sfx.play("sting")
			hud.toast("HVT DOWN", Color("E8473A"))
		elif b is Barrel:
			(b as Barrel).hit()
		elif b is RigidBody3D and not (b as RigidBody3D).freeze:
			(b as RigidBody3D).apply_central_impulse((bp - pos).normalized() * power * fall * 4.0)

	for n in get_tree().get_nodes_in_group("soldiers"):
		var sol := n as Soldier
		if sol == null or sol.down:
			continue
		var d := sol.global_position.distance_to(pos)
		if d >= radius and d < radius * 2.8:
			sol.panic(pos)
	for n in get_tree().get_nodes_in_group("squads"):
		(n as Squad).on_blast(pos, radius)
	for n in get_tree().get_nodes_in_group("vehicles"):
		(n as Vehicle).on_blast(pos)

	if not airburst:
		fire_grid.ignite(pos, radius * 0.35)


# ---------------------------------------------------------------- events

func _on_barrel(pos: Vector3, radius: float, power: float, label := "", pays := true) -> void:
	# Name the big ones so a tanker or silo going up reads as the event it is.
	var what := label if label != "" else ("SILO" if radius >= 8.0 else ("AIRLINER" if radius >= 6.5 else ("TANKER" if radius >= 6.0 else "KABOOM")))
	if pays:
		Game.add_tokens(1)
		Sfx.play("ding", -4.0, 0.0)
		hud.toast("%s  +1 TOKEN" % what, Color("E8742F"))
	else:
		hud.toast(what, Color("E8742F"))
	explode(pos, radius, power)


func _on_building_collapsed(b: Building) -> void:
	buildings_down += 1
	shake = maxf(shake, 0.5 if not b.tall else 0.8)
	Game.haptic(45 if not b.tall else 70)
	if b.by_fire and (b.boiler == null or not is_instance_valid(b.boiler)):
		# Burnt down: the fire finds the gas main a beat after it goes (Joey,
		# 2026-11-04 — a burnt building shouldn't just fade). Towers' boilers
		# already do this; everything else gets the main.
		var at := b.global_position + Vector3(0, 0.4, 0)
		get_tree().create_timer(randf_range(1.2, 2.4), false, false, true).timeout.connect(func() -> void:
			if world == null or not is_inside_tree():
				return
			Game.add(400, true, at + Vector3(0, 1, 0))
			Game.add_tokens(1)
			Sfx.play("ding", -4.0, 0.0)
			hud.toast("GAS MAIN  +1 TOKEN", Color("E8742F"))
			explode(at, 4.5, 1.3))
	if b.by_debris:
		toppled += 1
		hud.toast("TOPPLED!  +%d" % int(b.collapse_value() * float(b.floors_standing) / float(b.floors)), Color("FF9500"))
	elif b.tall:
		hud.toast("TOWER DOWN  +%d" % int(b.collapse_value() * float(b.floors_standing) / float(b.floors)), Color("FF9500"))
	else:
		hud.toast("COLLAPSE!")
	hud.set_wreckage(float(buildings_down) / maxf(float(buildings_total), 1.0))
	if _mission_over and buildings_down >= buildings_total:
		# Nothing left to wreck: say so and point at the exit.
		_settle_run()
		var key := _score_key()
		get_tree().create_timer(1.6, false, false, true).timeout.connect(func() -> void:
			hud.show_result(_last_success, mission_score, 1.0, hvt_killed, hvts.size(),
				"" if daily else (String(Mission.tier(tier + 1)["name"]) if tier + 1 < Mission.count() else ""),
				Game.best(key), false, true, Game.score, _journey_mode(), sector, _sector_score())
			_maybe_enter_name())


func _on_tile_ignited(pos: Vector3) -> void:
	for n in get_tree().get_nodes_in_group("soldiers"):
		var sol := n as Soldier
		if sol and not sol.down and sol.role == Soldier.Role.INFANTRY \
				and sol.global_position.distance_to(pos) < 3.0:
			sol.panic(pos)


# ---------------------------------------------------------------- sniper

func _on_hvt_exposed(h: Hvt) -> void:
	if h.down:
		return
	if sniper_active and not _scope_free:   # (not during bullet time: a fresh target reopens the scope)
		# Another window is open; this one gets its turn when that closes.
		if h != hvt and not h in _sniper_queue:
			_sniper_queue.append(h)
		return
	_enter_sniper(h)   # a paid scope upgrades to the real window on the spot
	_hint("exposed")


func _on_hvt_escaped(h: Hvt) -> void:
	hvt_escaped += 1
	hud.toast("HVT ESCAPED", Color("E8473A"))
	hud.set_hvts(hvt_killed, hvt_escaped, hvts.size())
	if sniper_active and h == hvt:
		_exit_sniper()
	elif _bullet_time and h == hvt:
		_end_bullet_time()
	_check_mission_end()


func _on_hvt_killed(h: Hvt) -> void:
	hvt_killed += 1
	_hint("killed")
	hud.set_hvts(hvt_killed, hvt_escaped, hvts.size())
	if _bullet_time and h == hvt:
		_end_bullet_time()
	_check_mission_end()


## The mission ends once every HVT is resolved; success = none got away.
func _check_mission_end() -> void:
	if mode == "trench":
		return   # the TrenchDirector ends this one (held / breached)
	if _mission_over or hvt_killed + hvt_escaped < hvts.size():
		return
	_end_mission(hvt_escaped == 0)


func _end_mission(success: bool) -> void:
	if _mission_over:
		return
	_mission_over = true
	_last_success = success
	mission_score = Game.score
	hud.set_mission_score(mission_score)
	var wreck := float(buildings_down) / maxf(float(buildings_total), 1.0)
	var key := _score_key()
	var new_best := Game.record(key, _sector_score())
	var best := Game.best(key)
	_settle_run()   # kept score goes to the garage bank
	hud.set_best(best)
	var next_name := "" if daily else (String(Mission.tier(tier + 1)["name"]) if tier + 1 < Mission.count() else "")
	var jm := _journey_mode()
	if jm == "next":
		hud.set_continue("MOVE OUT: %s ▶" % next_name)
	elif jm != "":
		hud.set_continue("NEW JOURNEY ▶")
	else:
		hud.set_continue(("NEXT: %s ▶" % next_name) if (_last_success and next_name != "") else ("NEXT MAP ▶" if _last_success else "RETRY ▶"))
	var title := ""
	if mode == "trench":
		title = "LINE HELD" if success else "LINE BREACHED"
		hud.toast(title, Color("2FAF8E") if success else Color("E8473A"))
	get_tree().create_timer(2.2, false, false, true).timeout.connect(func() -> void:
		hud.show_result(success, mission_score, wreck, hvt_killed, hvts.size(), next_name, best, new_best,
			false, 0, jm, sector, _sector_score(), title)
		_maybe_enter_name())


## "" outside a journey; else "next" (cleared, more sectors), "done" (cleared
## the last sector) or "over" (the run ended here).
func _journey_mode() -> String:
	if not journey:
		return ""
	if not _journey_continues():
		return "over"
	return "next" if tier + 1 < Mission.count() else "done"


## Reticle near a screen edge pans the scope that way, like sweeping a real one.
func _sweep_scope(rdt: float) -> void:
	var vp := get_viewport().get_visible_rect().size
	var n := hud.crosshair_pos() / vp * 2.0 - Vector2.ONE   # -1..1
	var push := Vector2.ZERO
	for i in 2:
		var a := absf(n[i])
		if a > 1.0 - SCOPE_EDGE:
			push[i] = signf(n[i]) * clampf((a - (1.0 - SCOPE_EDGE)) / SCOPE_EDGE, 0.0, 1.0)
	if push == Vector2.ZERO:
		return
	var right := scope_cam.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var fwd := -scope_cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	# Screen up = further into the scene. The scope pitches only ~23°, so a
	# metre forward is foreshortened on screen; boost it so both axes feel equal.
	var v := (right * push.x - fwd * push.y * 2.4) * SCOPE_SWEEP * rdt
	_scope_centre += v
	var lim := world_size * 0.5
	_scope_centre.x = clampf(_scope_centre.x, -lim, lim)
	_scope_centre.z = clampf(_scope_centre.z, -lim, lim)


## Paid scope: bullet-time over the current view, no HVT required.
func open_scope() -> void:
	if sniper_active or _mission_over or world == null:
		return
	if not Game.spend_tokens(SCOPE_COST):
		hud.toast("NEED 1 TOKEN", Color("E8473A"))
		return
	var centre := _ground_point(get_viewport().get_visible_rect().size * 0.5)
	if centre == Vector3.INF:
		centre = cam_rig.global_position
	_scope_centre = centre + Vector3(0, 0.4, 0)
	_scope_free = true
	sniper_active = true
	_aiming = false
	_bullet_time = false
	_sniper_closing = false
	_sniper_t = 0.0
	sniper_rounds = SNIPER_ROUNDS + Game.extra_rounds()
	Engine.time_scale = SNIPER_TIME_SCALE
	Sfx.duck(true)
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	_scope_offset = -fwd * 26.0 + Vector3.UP * 11.0
	scope_cam.global_transform = cam.global_transform
	_scope_look = _scope_centre + fwd * 3.0
	scope_cam.current = true
	Sfx.play("lock")
	hud.show_scope(true)
	hud.set_rounds(sniper_rounds)
	hud.toast("SCOPE", Color("7EC3D6"))


func _enter_sniper(h: Hvt) -> void:
	hvt = h
	_scope_free = false
	sniper_active = true
	_aiming = false
	_bullet_time = false
	_sniper_closing = false
	_sniper_t = 0.0
	sniper_rounds = SNIPER_ROUNDS + Game.extra_rounds()
	Engine.time_scale = SNIPER_TIME_SCALE
	Sfx.duck(true)
	# Scope sits behind-and-above relative to the current isometric view.
	var fwd := -cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	_scope_offset = -fwd * 26.0 + Vector3.UP * 11.0
	var tgt := h.global_position + Vector3(0, 0.4, 0)
	scope_cam.global_transform = cam.global_transform
	_scope_look = tgt + fwd * 3.0
	scope_cam.current = true
	Sfx.play("lock")
	hud.show_scope(true)
	hud.set_rounds(sniper_rounds)
	hud.toast("TARGET EXPOSED", Color("7EC3D6"))


## Leave the scope. With `keep_slowmo` (the BOMBS button) bullet-time stays on
## for what's left of the window so ordnance can finish the job instead.
func _exit_sniper(keep_slowmo := false) -> void:
	sniper_active = false
	cam.current = true
	hud.show_scope(false)
	if _scope_free:
		# No slow-mo bombing for a token: the paid scope just ends.
		_scope_free = false
		keep_slowmo = false
	if keep_slowmo and hvt and is_instance_valid(hvt) and not hvt.down and _sniper_t < SNIPER_WINDOW:
		_bullet_time = true
		hud.toast("BULLET TIME — BOMB HIM", Color("E8A33A"))
		return
	Engine.time_scale = 1.0
	Sfx.duck(false)
	_drain_sniper_queue()


func _end_bullet_time() -> void:
	if not _bullet_time:
		return
	_bullet_time = false
	Engine.time_scale = 1.0
	Sfx.duck(false)
	_drain_sniper_queue()


## A second HVT exposed itself while the scope was busy: open on him next.
func _drain_sniper_queue() -> void:
	while not _sniper_queue.is_empty():
		var nxt: Hvt = _sniper_queue.pop_front()
		if is_instance_valid(nxt) and not nxt.down and nxt.is_exposed \
				and nxt.state in [Hvt.State.EVACUATE, Hvt.State.WAITING, Hvt.State.STRANDED]:
			get_tree().create_timer(0.6, false, false, true).timeout.connect(func() -> void:
				if not sniper_active and is_instance_valid(nxt) and not nxt.down:
					_enter_sniper(nxt))
			break


func _close_sniper_after(delay: float) -> void:
	if _sniper_closing:
		return
	_sniper_closing = true
	get_tree().create_timer(delay, false, false, true).timeout.connect(_exit_sniper)


func skip_sniper() -> void:
	if sniper_active:
		_exit_sniper(true)


func _sniper_shot(screen: Vector2) -> void:
	if not sniper_active or _sniper_closing or sniper_rounds <= 0:
		return
	sniper_rounds -= 1
	hud.set_rounds(sniper_rounds)
	var o := scope_cam.project_ray_origin(screen)
	var d := scope_cam.project_ray_normal(screen)
	var hit_pos := Vector3.INF
	var hit := false
	var guard: Soldier = null
	var armoured := false
	var gunship: Gunship = null
	# The patrol gunship is a legitimate target for the window: a round that
	# passes within 0.9 m of its hull takes it down.
	for n in get_tree().get_nodes_in_group("gunships"):
		var g := n as Gunship
		if g == null or g.is_destroyed:
			continue
		var gp := g.global_position + Vector3(0, 0.9, 0)
		var gt := (gp - o).dot(d)
		if gt > 0.0 and (o + d * gt).distance_to(gp) < 0.9:
			gunship = g
			hit_pos = gp
			break
	if gunship == null and hvt and is_instance_valid(hvt) and not hvt.down and hvt.is_exposed:
		var tp := hvt.global_position + Vector3(0, 0.3, 0)
		var t := (tp - o).dot(d)
		var closest := o + d * t
		if t > 0.0 and closest.distance_to(tp) < 0.75:
			# A bodyguard standing on the line takes the round instead.
			var lq := PhysicsRayQueryParameters3D.create(o, tp)
			lq.exclude = [hvt.get_rid()]
			var lr := get_world_3d().direct_space_state.intersect_ray(lq)
			if hvt.riding != null:
				armoured = true
				hit_pos = tp
			elif lr.has("collider") and lr["collider"] is Soldier and not (lr["collider"] as Soldier).down:
				guard = lr["collider"] as Soldier
				hit_pos = lr["position"]
			else:
				hit = true
				hit_pos = tp
	var struck: Object = null
	if not hit and gunship == null:
		var q := PhysicsRayQueryParameters3D.create(o, o + d * 400.0)
		var res := get_world_3d().direct_space_state.intersect_ray(q)
		if res.has("position"):
			hit_pos = res["position"]
			struck = res["collider"]
		elif absf(d.y) > 0.0001:
			hit_pos = o + d * (-o.y / d.y)
	_tracer(o, hit_pos)
	Sfx.play("crack", 0.0, 0.1)
	shake = maxf(shake, 0.25)
	Game.haptic(20)
	if gunship:
		gunship.destroy(o, 1.2)
		hud.toast("GUNSHIP DOWN", Color("E8742F"))
		if sniper_rounds <= 0:
			hud.toast("OUT OF ROUNDS", Color("E8A33A"))
			_close_sniper_after(0.8)
	elif armoured:
		ExplosionFX.spawn(self, hit_pos, 0.5)
		hud.toast("ARMOURED — BOMB THE TANK" if hvt.riding is Vehicle else "HE'S ABOARD — BRING IT DOWN", Color("E8A33A"))
		if sniper_rounds <= 0:
			hud.toast("OUT OF ROUNDS", Color("E8A33A"))
			_close_sniper_after(0.8)
	elif guard:
		var gd := d
		gd.y = 0.0
		guard.knock(gd.normalized() * 9.0 + Vector3.UP * 7.0)
		hud.toast("BODYGUARD", Color("E8A33A"))
		if sniper_rounds <= 0:
			hud.toast("OUT OF ROUNDS", Color("E8A33A"))
			_close_sniper_after(0.8)
	elif hit:
		var dir := d
		dir.y = 0.0
		dir = dir.normalized()
		hvt.kill(dir * 14.0 + Vector3.UP * 9.0)
		# A sniper kill is worth four times a bomb kill, plus two tokens: the
		# designed path (flush → snipe) pays; bombing him is the fallback.
		Game.add(4000, true, hit_pos + Vector3(0, 1, 0))
		Game.add_tokens(2)
		Sfx.play("sting")
		Game.haptic(90)
		hud.toast("SNIPED  +2 TOKENS", Color("E8473A"))
		_close_sniper_after(1.6)
	else:
		if hit_pos != Vector3.INF:
			ExplosionFX.spawn(self, hit_pos, 0.5)
		_round_hits(struck, d, hit_pos)
		if sniper_rounds <= 0:
			hud.toast("OUT OF ROUNDS", Color("E8A33A"))
			_close_sniper_after(0.8)


## What a round does to whatever it struck that isn't the HVT. Precision pays:
## fuses, the gunship and bodyguards; it chips armour and never kills AA.
func _round_hits(b: Object, d: Vector3, at: Vector3) -> void:
	if b == null:
		return
	var flat := d
	flat.y = 0.0
	flat = flat.normalized()
	if b is Soldier:
		if not (b as Soldier).down:
			(b as Soldier).sniped = true
			(b as Soldier).knock(flat * 9.0 + Vector3.UP * 7.0)
	elif b is Barrel:
		(b as Barrel).light(0.3)
		hud.toast("FUSE LIT", Color("E8742F"))
	elif b is Heli:
		(b as Heli).damage(0.7, at - flat * 2.0, 0.6)
	elif b is Chunk:
		(b as Chunk).damage(0.35, at - flat * 2.0, 0.5)
	elif b is AaTurret:
		Sfx.play("zap", -10.0)   # armoured: sparks only
	elif b is RigidBody3D and not (b as RigidBody3D).freeze:
		(b as RigidBody3D).apply_central_impulse(flat * 3.0)


func _tracer(from: Vector3, to: Vector3) -> void:
	if to == Vector3.INF:
		return
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var length := from.distance_to(to)
	bm.size = Vector3(0.05, 0.05, length)
	m.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.9, 0.6)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.material_override = mat
	add_child(m)
	m.look_at_from_position((from + to) * 0.5, to, Vector3.UP)
	get_tree().create_timer(0.12, true, false, true).timeout.connect(m.queue_free)


# ---------------------------------------------------------------- popups

var _popups := 0

func _on_points_popped(points: int, pos: Vector3) -> void:
	if _popups >= 24:
		return
	_popups += 1
	var l := Label3D.new()
	l.text = "+%d" % points
	l.font_size = 96 if points >= 1000 else (72 if points >= 300 else 56)
	l.pixel_size = 0.02
	l.modulate = Color("F2D872") if points < 1000 else Color("E8473A")
	l.outline_modulate = Color(0, 0, 0, 0.8)
	l.outline_size = 14
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.fixed_size = false
	add_child(l)
	l.global_position = pos + Vector3(0, 1.2, 0)
	var tw := create_tween()
	tw.tween_property(l, "global_position", pos + Vector3(0, 4.5, 0), 1.1).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 1.1).set_ease(Tween.EASE_IN)
	tw.tween_callback(_popup_done.bind(l))


func _popup_done(l: Node) -> void:
	_popups -= 1
	l.queue_free()
