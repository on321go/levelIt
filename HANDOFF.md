# Blow It Up — Handoff

> Living document. Update the **Status**, **Decisions** and **Next** sections at the end of every working session so a fresh conversation can pick up without re-deriving anything. Source of truth for design intent is `docs/` (the two original GDDs, now in the repo) plus this file; source of truth for behaviour is the code.

**Last updated:** 2026-10-31 (session 2) · **Project:** `~/blowitup` · **Engine:** Godot 4.7.2 stable, Jolt, Mobile renderer, portrait · **Target:** iOS (iPhone first; iPad enabled)

---

## 1. One-paragraph pitch

Top-down, flat-shaded low-poly "blow stuff up" sandbox in the Meadowvale City look. A seeded suburb full of fracturable houses, fuel depots, infantry and a fire brigade. The player is a special-ops controller with three tools — free Dart drones on recharging pips, Hellfire/Tomahawk strikes bought with Strike Tokens earned by causing destruction, and a bullet-time sniper shot that opens when a High-Value Target flees a damaged compound for a helicopter. AA turrets gate the drones; ordnance gates the AA; the sniper is the payoff. Chain multiplier, wildfire, cartoon ragdolls. Played on the go, one thumb, 3–5 minute runs.

## 2. Status (what works today)

Verified on a physical iPhone 2026-10-31 (squads + trucks included; perf fine). Core loop is fun; all systems below are in and tuned to a first pass.

| System | State | Notes |
|---|---|---|
| Camera / input | ✅ | Ortho 30°/45°, default size 90, pinch/wheel 14–160. Pan direction fixed (finger-follows). Trackpad magnify gesture unreliable in editor — low priority. |
| World gen | ✅ | 80 m, 10 m lots on road grid. House / grove / depot / meadow. One fire station (red roof, 4 engineers). `Main.HVT_COUNT` compounds per map (pinned to 3 while tuning; 0 = 40/40/20 roll for 1/2/3; `WorldGen.generate(..., hvt_count)`), each ≥ 2 cells from the others, unmarked (`WorldGen.MARK_COMPOUND` paints roofs white for debugging), each with its own reserved open-lot LZ, AA turret, helipad and escort. |
| Buildings | ✅ | `WorldGen._structure(spec)` builds every type from a spec dict (`HOUSE`, `WAREHOUSE`, `FACTORY`, `BUNKER`): 4 pillars + 4 walls + slab per floor, `_roof()` style prism/flat/saw/slab, chimney/smokestack, hp multiplier, yard dressing, civilians, barrels. Frozen `RigidBody3D` chunks; lose half ground pillars (or all but one wall) → full release. |
| Terrain | ✅ | `terrain.gd`: vertex-coloured heightmap `ArrayMesh` (0.75 m quads, flat facets, sRGB vertex colours) + `HeightMapShape3D`, 96 m (64 tiles). Craters by blast radius: drone scuff ≈0.2 m, Hellfire ≈0.55 m, Tomahawk ≈1.45 m; rim only on open ground (never in flattened lots/roads). Dips-only undulation (≤6 cm); lots/roads/LZ flattened; ramps to the −2.05 m outer plane past 42 m. Roads are terrain paint. Verified in editor 2026-10-30. |
| Fire | ✅ | Tile CA (64×64 @ 1.5 m) with wind; colours painted onto the terrain. Chunks poll their tile; burning chunks spread in-building and burn through; flung debris seeds fires. Tuned *down* once already (see Decisions). |
| Soldiers | ✅ | Civilians (`INFANTRY`, coloured shirts) wander/panic/ragdoll; engineers chase & extinguish fires; `MILITARY` (olive, helmet) are squad members. Slim/avg/big body types. Launch is deliberately cartoonish (velocity set directly, gravity 0.55 while airborne). Walkers follow terrain height. |
| Squads | ✅ | `squad.gd` + `cover.gd`. Tuning knobs are consts at the top of the file. Depot squads 4–6 at sandbags; up to 3 flagged **bases** (houses) with 10–15 men patrolling loops, each with an AA turret; 4-man escort at the compound. HOLD → ADVANCE toward a recent blast → FALLBACK (2 blasts/5 s near anchor; cover farther from blast, biased to compound) → SCATTER (no cover). ESCORT rings the HVT with 2 men on the camera side; a guard on the scope ray eats the round ("BODYGUARD"). Cover = sandbags, hedges, house corners, crater lips, truck flanks; dies with its chunk. Device-verified 2026-10-31. |
| Trucks | ✅ | `vehicle.gd` + `road_net.gd`. One per base, parked on the nearest road (its "motor pool", home) with a 6-man detachment. PARKED (unload, 8–40 s) → BOARDING → DRIVE along its **home road only** to a patrol point 14–22 m away → unload → drive home → repeat. Trucks sharing a road get opposite `patrol_dir`s (`WorldGen._assign_patrol_dirs`) so they never meet. `RoadNet.reach` is 30 m so routes stay in view. Moved in `_physics_process`. Blast within 12 m of a moving truck = stop & unload. Chassis lost → riders ejected, parts fly, fuel detonates like a barrel (+1 token, chains); that's the only way a truck leaves the map. Flanks are cover while parked. Knobs are consts at the top. Device-verified 2026-10-31. |
| Gunship | ✅ | `gunship.gd` (extends `Heli`). One per map, orbits the compound (r 16 m, 9 m up, ~29 s lap) with an 11 m AA dome (0.5 s lock, kills drones). In groups `gunships` + `aa`. Killed by: a strike whose tap lands on it — `Main._pick_gunship` retargets the missile to `predict(flight)` so it airbursts on the hull (hp 1.2, Hellfire kills) — or a sniper round within 0.9 m during the window ("GUNSHIP DOWN", 1200). Falls as a rigid body when dead. Device-verified 2026-10-31. |
| Recon | ✅ | `recon_drone.gd` + `recon.gd`. `RECON` is weapon 3 (button above NEW MAP); a tap spends a **drone pip** and launches a teal `ReconDrone` (extends `Drone`, group `drones` → AA/gunship kill it). It flies in from the camera edge, circles the tapped point at 7 m for 6 s pinging every 1.5 s; each ping = `Recon.pulse_at` with a 20 m radius (≈ a 4-house box): sweep ring + no-depth-test markers (HVT red diamond + "HVT", AA/gunship ember rings, barrels/trucks yellow dots, squads green dot + headcount at centroid), refreshed so movers track. Then it flies off. Device-verified 2026-10-31 ("perfect"). |
| Drones | ✅ | 3 pips, 4 s recharge, enter from camera-bottom edge, dive at 6 m, r 2.2 / p 0.75. Shot down inside AA domes. |
| Strikes | ✅ | Hellfire r 3.5 (1 token), Tomahawk r 7 (4 tokens). Tokens: 6 max, start 1, 1 per 1 200 pts, +1 per barrel. |
| AA turrets | ✅ | 14 m dome, 0.6 s lock. 60% of depots + always one at compound. 1.2 hp (Hellfire kills). |
| Mission ladder | 🧪 | Four tiers in `Mission.TIERS`: Suburbs ✅ · Industrial ✅ · **Downtown** (towers 3–5 floors, offices 2–3, shop rows — all curtain-wall glazing + rooftop AC — open-deck parking structures with cars, plazas, asphalt lots; ~900–1200 chunks, soldiers ~140) · **Military Base** (barracks, hangars with AA, HQ bunkers as the hardened compounds, watchtowers, HESCO walls along every road, AA on all depots, gravel yards, 4 bases, the **tank**; ~20 AA domes, soldiers ~110–130). Downtown and Military Base not yet in editor/device. Tap the tier label to jump. |
| Ladder plumbing | ✅ | `mission.gd`: `Mission.TIERS` data rows (name, recipe knobs: hvt_count/bases/depots/gunship/tankers/apc). `Main.tier` advances on a win (NEXT: INDUSTRIAL), replays on a loss (RETRY). HUD shows `SUBURBS 1 · seed`. Tier 1 **Suburbs** = the original recipe with 3 HVTs. Tier 2 **Industrial** = its own lot mix: warehouses (flat roof, parapet, high windows, bay door), factories (2 floors, saw-tooth glazed roof, smokestack, 1.3× hp), bunkers (concrete, slab roof, 2.6× hp — Tomahawk work — each hosting a fire team), container yards (stacked boxes = cover), tank farms (2 silos = 2.6× barrels, r ≈ 9 burst, 800 pts), 4 depots, concrete lots, a 3-tanker convoy, APCs on alternate bases. **Pipelines** (`pipeline.gd`, 2 per map along non-convoy road edges): pipe-segment Chunks with valve barrels every 6 segments + ends; any segment broken or burning starts a fire that races 1 segment / 0.35 s both ways, bursting pipes, lighting ground, blowing valves. City look and pipelines device-verified 2026-10-31. |
| Tank | 🧪 | `tank.gd` extends `Vehicle` (Kind.TANK). Patrols its road with a 15 m flak dome (group `aa`; turret tracks the lock). Chassis hp 2.4: two Hellfires or a Tomahawk; dies with a 5 m ammo cook-off (+token), 900 pts. **Rescue**: when any HVT is `STRANDED` (heli down) it routes to him, takes him aboard (`Hvt.ride_in`: hidden, follows the tank, sniper rounds read "ARMOURED — BOMB THE TANK"), then runs for the *far* end of its road and 14 m off the map → `escaped`. Kill it mid-run → `Hvt.ride_killed` → counts as a kill (+1000). Headless-verified both ways. |
| Vehicles | 🧪 | `Vehicle.Kind` TROOP / TANKER / APC share driving, cover, kinematic plumbing. **Tanker**: no squad, red cylinder tank, chassis hp 1.0 (a Dart kills it), fuel burst r 6 / power 1.5, 500 pts; `convoy` list → a blast near any member stops them all (fixed 10 s dwell keeps them in step). **APC**: chassis hp 1.5 (Hellfire-gated), 8-man squad, no fuel burst, 500 pts. Convoy verified headless (7 m spacing held moving and parked). |
| Multi-HVT | ✅ | `Main.hvts` array; `hvt` = the one the scope is on. HUD shows `HVT k/n` (+ fled count) under WRECKED. Mission ends when every HVT is killed or escaped; result = ALL TARGETS ELIMINATED / TARGETS k/n / ALL TARGETS ESCAPED (+ TARGETS line). A second HVT exposing during a window queues and opens 0.6 s after the first closes (or after bullet-time ends). One gunship per map over a random compound; squads bias to their nearest compound. Device-verified 2026-10-31 with 3 targets ("worked very well"). |
| HVT / sniper | ✅ | Compound damage → evacuate → heli called in (~5 s) → board → escape. Exposed → 25% time, scope cam with look-lag, 3 rounds, 0.75 m assist, 12 s window. **Finger aiming**: press → reticle jumps 150 px above the finger (`Main.AIM_LIFT`), drag moves it, release fires at the reticle (`Hud.set_crosshair/crosshair_pos`). **BOMBS** button (was SKIP) leaves the scope but keeps bullet-time for the rest of the window so you can switch weapons and bomb the runner (`_bullet_time`); ends with the window, the HVT's resolution, or a new exposure. Heli is shootable → HVT stranded. HVT blast-immune while sheltered (flushes instead). |
| Paid SCOPE | ✅ | `SCOPE ◆1` button (under RECON; NEW MAP moved to a flat dev button top-right). `Main.open_scope`: 1 token, 8 s bullet-time (`SCOPE_WINDOW`), 3 rounds, scope cam over the current view centre (`_scope_free`). Rounds (`_round_hits`): soldiers knocked, barrels/silos/valves lit ("FUSE LIT"), gunship killed, heli 0.7 dmg (3 rounds strand), chunks/vehicle parts chipped 0.35, AA turrets spark only. HVT counts only if `is_exposed`; an exposure mid-scope flips straight to the real 12 s window. BOMBS in a paid scope just exits (no slow-mo bombing for a token). **Sweep**: reticle in the outer 22% of the screen pans the view at up to 16 m/s real-time (`_sweep_scope`, `SCOPE_EDGE/SCOPE_SWEEP`), clamped to the map; the HVT window still tracks the target instead. The eyepiece vignette is a child of the reticle, so the scope circle follows the finger; forward sweep is boosted 2.4× to cancel the ~23° pitch foreshortening. First device pass: aiming good, static view felt wrong → sweep + moving eyepiece added. |
| Daily + best | 🧪 | `Game` persists `user://save.cfg` (ConfigFile): `best(key)` / `record(key, score)` with keys `tier:N` and `daily:YYYY-MM-DD`. `DAILY ☀` (top-right, under NEW MAP) toggles today's shared map: seed = `hash("blowitup:" + UTC date)`, label `DAILY 10-31 · SUBURBS`, HUD shows `BEST n` for the current key; result panel adds `BEST n` or `★ NEW BEST ★`. NEXT after a daily returns to the ladder. Headless-verified; not on device. |
| HUD layout | ✅ | Safe-area aware (`DisplayServer.get_display_safe_area()` → `top`, `_mb`); buttons 270×104 / 30 pt (`Hud.BTN_*`), RECON + NEW MAP stacked in a 200-wide column; token meter above the bar; right column is 640 wide and grows leftward (it used to spill off-screen when the tier label got long). Device-verified 2026-10-31. |
| Mission end | ✅ | TARGET ELIMINATED / HVT ESCAPED panel, score, wrecked %. NEXT MAP / KEEP WRECKING. |
| Audio | ✅ | 14 procedurally synthesised sounds in `sfx.gd`; no assets. |
| Feedback | ✅ | Floating `+N` Label3D pop-ups for ≥100-pt events, chain toasts, camera shake, perf readout top-right. Blast FX = soft-sprite fireball + lingering turbulent smoke column; the lasting ground mark is the terrain crater. |
| Export | ✅ | `export_presets.cfg` iOS preset (team QDDDA27M89, `com.josemv3.blowitup`). Export to `~/blowitup-ios/blowitup.ipa` → open `.xcodeproj` → Run. ETC2/ASTC import is on. |

## 3. Architecture (read this before touching code)

Everything is built in code; `scenes/main.tscn` is one `Node3D` with `main.gd`. No other scenes. Palette and materials are centralised; one `StandardMaterial3D` per colour.

```
scripts/
  palette.gd      autoload Palette — Meadowvale colours, material cache
  game.gd         autoload Game    — score, chain, tokens/meter, debris cap, pop-up signal, save.cfg bests, daily seed
  sfx.gd          autoload Sfx     — synthesised sounds; play() / attach_loop()
  main.gd         camera, day/night sun, touch input, weapons, explode(), sniper mode, pop-ups
  world_gen.gd    seeded city by recipe; _structure(spec)/_roof/_yard/_tank_farm/_grove/_depot/_convoy/_place_hvt
  building.gd     Jenga rule, damaged/collapsed signals, half_extents
  chunk.gd        frozen rigid piece: damage/shatter/ignite/burn-through/fade
  fire_grid.gd    ground tile cellular automaton; owns Terrain, paints it; crater(pos, r)
  terrain.gd      heightmap mesh + collider: set_tile_color/paint_rect/flatten_rect/crater/height_at
  fire_pool.gd    capped flame particles (pool for tiles, factory for attached)
  soldier.gd      civilian/engineer/military FSM; FORM/HOLD driven by Squad; mounted flag
  squad.gd        fire team FSM (HOLD/ADVANCE/FALLBACK/SCATTER/ESCORT/BOARDING/MOUNTED)
  cover.gd        CoverRegistry (group "cover"): points owned by a Chunk or free (crater lips)
  mission.gd      Mission.TIERS: data-only ladder rows; Mission.tier(i) clamps
  pipeline.gd     Pipeline: segment Chunks + valve Barrels; race fronts in _physics_process
  tank.gd         Tank extends Vehicle: flak dome + STRANDED-HVT rescue FSM (TO_ROAD/TO_HVT/BOARDING/EXIT)
  vehicle.gd      troop truck / tanker / APC (Kind): kinematic Chunk parts on a driving Node3D; in group "barrels"
  road_net.gd     RoadNet (RefCounted): road grid lines; snap() + Manhattan route() for trucks
  gunship.gd      Gunship extends Heli: compound orbit + airborne AA dome; predict(t) for strikes
  barrel.gd       fused fuel barrel → Main.explode via signal
  aa_turret.gd    no-fly dome, locks & kills drones
  drone.gd        Dart kamikaze flight + shoot_down()
  hvt.gd          HUNKER→EVACUATE→WAITING/STRANDED→DONE; exposed/escaped/killed
  helipad.gd      pad + call_in(); heli.gd is the flying/shootable chopper (kill_score, _hull for subclasses)
  explosion_fx.gd burst particles, flash, scorch disc
  recon_drone.gd  ReconDrone extends Drone: no dive; orbits the tap point and pings Recon.pulse_at
  recon.gd        Recon.pulse_at(world, pos, radius, show): sweep ring + through-roof markers, self-freeing
  hud.gd          all UI; scope overlay; result panel; perf readout; RECON button
```

**Key flows**
- Tap → `Main._fire_at` → weapon branch → `_missile` tween → `_impact` → `explode(pos, r, power)`. If the tap ray passes within 2.2 m of a gunship, the missile targets `Gunship.predict(flight)` instead of the ground point. `explode` with `pos.y > 2.5` is an **airburst**: no crater, no ground ignite.
- `explode` first calls `fire_grid.crater(pos, radius)` (terrain dig + dirt paint + fuel halved), then does one `intersect_shape` sphere, then dispatches by type: Chunk damage/impulse, Soldier knock, Hvt (flush or kill), Heli/AA damage, Barrel hit. Then panic ring and `fire_grid.ignite`.
- Anything that scores calls `Game.add(points, big, pos)`. `big=true` is the only thing that bumps the chain.
- Objects find the fire grid via group `"fire_grid"`; Main finds things via groups `buildings`, `barrels` (Barrel **and** Vehicle: both emit `detonated`), `soldiers`, `squads`, `vehicles`, `drones`, `aa`, `hvt`, `heli`, `gunships`; squads find cover via `cover`. `WorldGen.generate` returns `stats["roads"]` (RoadNet) and `stats["gunship"]`.
- `explode` → every Squad gets `on_blast` (suppression/attraction) and every Vehicle `on_blast` (stop & unload).
- `Chunk.lost` signal fires on shatter/burn-through for owners that aren't a Building (Vehicle chassis).
- `WorldGen.generate(world, rng, fg, size, mission: Dictionary)` reads its knobs from a `Mission.TIERS` row.
- `WorldGen.generate` returns `stats["hvts"]: Array[Hvt]` and `stats["compounds"]: Array[Vector3]` (no singular keys any more).
- New map = `Main._regenerate(seed)`: frees `world`, `Game.reset()`, rebuilds, reconnects signals.

**Conventions**
- GDScript strict inference is on: type anything coming out of an untyped Array/Dictionary (`var x: float = ...`).
- Never `queue_free` the world; `free()` it so group lookups in the same frame see the new one.
- Timers that must ignore slow-mo: `create_timer(t, true, false, true)`.
- **Move frozen-kinematic bodies in `_physics_process`, never `_process`.** Jolt moves a kinematic body toward its target over the step and Godot writes the server transform back onto the node each tick; set from `_process` the node flips between two positions — a see-through ghost that flickers too fast to screenshot (trucks, device 2026-10-31). Soldiers, trucks and the gunship all do this right; the extraction heli's tweens run in process and haven't shown it yet.
- Terrain edits (fire colours, craters, flattening) mark quads dirty; `Terrain._process` rewrites only those quads but re-uploads the whole surface (65k verts) once per frame, and swaps the collider's `map_data` (padded to an even sample count for Jolt). Anything placed at y=0 inside a lot is fine because lots are flattened; things placed in groves/meadows should sample `fg.height_at`.
- Mobile caps: `Game.DEBRIS_CAP` 170 bodies, `FirePool` 48 tile flames + 60 attached, pop-ups 24.

## 4. Decisions log (why things are the way they are)

- **Godot 3D + ortho camera, not 2D.** Meadowvale is a 2D canvas painter's-algorithm renderer; that fights physics debris. 3D flat-shaded with ortho camera gives the same look and real collapse.
- **Jenga via frozen rigid bodies**, not runtime fracture. Cheap on mobile; collapse = unfreeze.
- **Fire tuned down (SPREAD 0.2→0.09 etc.)** after one depot was eating half the map, and again 2026-10-30 at the chunk level (in-building spread 30%/2.5 s → 18%/3.2 s, landed debris ignites 50% → 30%, blast ignites 22% → 14%). Fire should be a tool you feed, not a free win.
- **People fly cartoonishly.** Impulse-after-unfreeze was being swallowed by Jolt; now velocity is set directly, with 0.55 gravity. Keep it unrealistic — it's the fun.
- **Hellfire costs tokens.** Free Hellfire made drones pointless. Drone = earn, Hellfire = spend, Tomahawk = splurge. This is the loop; protect it.
- **Blast query excludes the terrain.** Jolt returns one `intersect_shape` hit per heightfield *triangle*; a Tomahawk sphere covers ~550, which ate the 512 cap and randomly dropped chunks ("house survived a Tomahawk"). `q.exclude` the terrain body and outer plane; cap is 1024. Anything else that queries the ground must do the same.
- **Sun is static (late afternoon, `SUN_ELEV`/`SUN_YAW`) for now.** A moving sun re-grids the ortho shadow map every frame and the faceted terrain shimmers; hard shadows exposed acne instead. Day/night still drives colour/energy/sky. Shadow pass is a Next item.
- **Chunks release by setting velocity directly** (same Jolt impulse-swallow issue as soldiers).
- **Line-of-sight blocking in sniper mode is a feature.** A roof between scope and HVT means you should have levelled it. Don't "fix". The escape hatch is BOMBS: leave the scope, keep bullet-time, hit him with ordnance (Joey, 2026-10-31).
- **Heli flies in on demand** and is shootable; stranding the HVT is a valid outcome.
- **HVT sheltered = blast-proof** so the designed path (flush → snipe) isn't skipped by bombing the house.
- **Portrait** confirmed on device. Narrow but fine.
- **Smoke was blocky by omission, not style.** Now soft procedural sprites; still no texture files.
- **Terrain undulation is dips-only inside the play area** (never above 0) so everything that is placed at y=0 stays grounded without per-object height sampling; lots and roads are flattened outright. Rolling bumps live only in the fringe outside 40 m.
- **Roads are terrain paint, not geometry**, so strikes crater them. Dashes are still a floating MultiMesh (cosmetic).
- **Crater fuel is halved, not cleared**, so a blast still seeds fire the way it did before.
- **Military are green, civilians are shirts.** Readability: you need to find the army at a glance. Bases are flagged for the same reason.
- **Blasts attract squads, repeated blasts repel them.** Gives the player a lever: one strike pulls a squad into the open, two in quick succession pushes them toward the compound (where the sniper window is).
- **Vehicles must have a job in the earn/spend loop.** Truck = moving fuel + squad delivery. Planned: patrol gunship (AA in the sky, hunts drones; sniper can take it), fuel tanker (barrel on wheels, convoys chain), APC (armoured mobile cover, Hellfire-gated like AA), tank at the Military Base (shells the LZ so the heli can't land until it's dead). No vehicles that shoot the player — there's no player health.
- **AA areas = where the vehicles are.** Bases and depots carry AA so trucks are Hellfire targets, not free drone kills.
- **Trucks patrol out-and-back from home; they never leave the map except by dying** (Joey, device 2026-10-31). The first routing cut sent trucks to other bases / road far ends at ±34 m — off-screen at the default portrait zoom (~41 m visible width), so they read as "spawning off the map" and "stuck" while dwelling there, and as appearing/vanishing as they crossed the view edge. Patrol range 14–22 m, grid reach 30 m. `RoadNet` is Manhattan-via-intersections, nothing smarter, because the grid is at most 2×2 roads.
- **Gunship is a `Heli` subclass**, not a new body type: it reuses mesh, damage/destroy, debris registration and `explode`'s `b is Heli` branch. Only the orbit, dome and lock are new.
- **Ordnance reaches the gunship by tap-retargeting, not by a proximity fuse.** A ground-aimed Hellfire (r 3.5) can't touch 9 m, so tapping the gunship aims the missile at its predicted orbit point. Deterministic orbit → the lead is exact; the ground marker floats at the aim point as a "lead" indicator. Proximity fusing on every missile was considered and dropped (hidden behaviour, spoils ground shots that happen to pass under it).
- **One road per truck.** Roads are 4 m wide and trucks are kinematic, so two on one road pass through each other. Patrol points are taken along the home road only; trucks sharing a road patrol away from each other. `RoadNet.route` (intersection hops) is kept for convoys later.
- **Recon is a drone, not a button** (Joey, 2026-10-31). The first cut — a free full-map X-ray on a 12 s cooldown — worked but was overpowered: it removed the hunt. Now it costs a drone pip (recon vs. strike is a real choice), scans only ~20 m around the tap, and dies to AA like a Dart, so scanning the compound means dealing with the AA first. This is what lets the white-roof compound tell go away and multi-HVT work.
- **The compound is unmarked.** The white roof was a placeholder tell; recon drones are now how you find the HVT. Remaining soft tells are intentional reads, not bugs: a lone AA turret in a house yard (bases also have one, so it's ambiguous), a 4-man escort instead of a 10–15 garrison, and the helipad on the adjacent open lot.
- **HVT count lives in the mission tier** (3 for both tiers today). The earlier random 1–3 roll made a 1-target map look like a regression on device; a "random" mode can come back as its own tier if wanted.
- **Bigger maps = districts.** When the world grows (Next #10), treat each 80 m suburb-sized area as a district with roughly one HVT; a mission spans several districts. Agreed with Joey 2026-10-31.
- **Buildings are specs, not functions** (Joey, 2026-10-31: "Industrial wasn't very different"). Every tier's vocabulary is a `const` dict fed to `_structure`; a new building type is ~10 lines of data plus, at most, a new `_roof` style. Military Base will add barracks / hangar / watchtower specs the same way.
- **The tank is the HVT's armoured ride out, not an LZ-shelling gun** (changed 2026-10-31). An enemy tank denying its own extraction would help the player, and an HVT waiting at a pad is an endless window. As the ground extraction it closes the "strand him and walk away" loophole on the final tier and is Tomahawk-gated like the design wanted. Still never shoots the player.
- **Compound candidates can be a dedicated list** (`compound_lots`): Military Base puts HVTs in HQ bunkers (2.8× hp → Tomahawk to flush), everywhere else the first eligible structures.
- **Vehicle variants are `Vehicle.Kind`s, not subclasses** — except `Tank`, which has enough behaviour (rescue FSM, dome) to earn a subclass. Tanker and APC differ in mesh, hp, squad size and what happens on death; everything else (patrol, cover, convoy stop, kinematic movement) is shared, so one file.
- **Mission success = no HVT escaped.** Partial kills show as TARGETS k/n in amber; it still ends the run. Each HVT has its own LZ and heli so two evacuations can overlap; the scope handles one at a time and queues the other.
- **Pipelines are deliberately devastating** (Joey, device 2026-10-31). One hit races the line, chains every valve and levels a swath of the map. Kept on purpose: on bigger maps a pipeline is the "jackpot" district where destruction points come fast. Don't tune it down; balance it with placement (how many, where) instead.
- **Scope is an earned, paid ability, not free** (Joey, 2026-10-31). Free bullet-time + hitscan would out-earn drones and cheapen the HVT window; at a token it competes with Hellfire for the same budget and rewards precision (fuses, gunship, bodyguards) rather than mass kills. The HVT window stays free as the reward for the flush.
- **No art assets yet.** Everything procedural (meshes, sounds). Keep it that way until the design settles; it's what makes iteration this fast.

## 5. Known issues / tech debt

- Draw calls: every chunk is its own `MeshInstance3D`. Fine so far; if device fps dips, build one vertex-coloured `ArrayMesh` per building and swap to per-chunk meshes only on release.
- **Shadows:** with the sun moving, shadow edges crawl/flicker and roofs show acne stripes (hard filter) or wavy blur (soft). Parked by fixing the sun. Proper fix: fit `directional_shadow_max_distance` to the ortho frustum (it's 260 m), try `SHADOW_PARALLEL_2_SPLITS`, texel-snap the light, then re-enable sun motion in `_update_sun`.
- Hellfire may feel underpowered now that damage is consistent (Joey, 2026-10-30) — watch it; knobs are `_missile(p, 0.4, 3.5, 1.0, 0.25)` power and `c.damage(power * fall * 1.7, …)`.
- Terrain re-upload is a full-surface `add_surface_from_arrays` per dirty frame. During a big fire that's a few uploads/second; if the device readout dips, switch to `RenderingServer.mesh_surface_update_vertex_region` / `_attribute_region` on the dirty quad ranges.
- `CollisionShape3D` on the height map is non-uniformly scaled (q, 1, q). Jolt's HeightFieldShape supports it; the editor may show a config warning. If collision misbehaves, scale uniformly and divide `map_data` by q instead.
- Road dashes and the helipad are flat meshes at y≈0.03; a crater under them leaves them floating (cosmetic).
- Frozen chunks over a fresh crater float until the blast that dug it releases them (it almost always does).
- Trackpad `InputEventMagnifyGesture` not firing in editor runs. Wheel works. Unimportant on device.
- Fence/hedge props sometimes clip the LZ edge or a road corner.
- Engineers extinguish from any direction including through walls (no LOS).
- ~60–80 soldiers; device readout was fine 2026-10-31. If it ever dips, cap knocked ragdolls or lower base garrison size (`rng.randi_range(10, 15)` in `WorldGen.generate`).
- Truck boarding teleports stragglers in after 12 s (`Vehicle.BOARD_TIMEOUT`); fine at speed, visible if you stare.
- Escort ring faces the *current* camera; when the scope opens the ring re-faces within 0.3 s — the intended "level the guards first" play still works, but a very fast shot can beat the re-face.
- Mounted squad members are hidden + collision off; a truck destroyed mid-drive ejects them at the wreck, not along the path.
- Gunship airburst leaves the red aim disc floating in the air for the flight time (it's the lead marker; could be drawn as a ring). The sniper gunship check runs before the HVT check, so a gunship crossing the HVT line takes the round — intended ("it's in the way").
- Downtown is ~900–1200 chunks (Suburbs ~800). If the device readout dips there, the per-building merged-mesh item (top of this list) is the fix.
- Military Base: the tank parks on the road by the first HQ, which can coincide with a truck's motor pool. Tank rescue drives off-road for the last leg (kinematic; through fences). While riding, the HVT's `_bullet_time`/scope follow the tank.
- Industrial soldier count is ~145–170 (Suburbs 125–150) (3 escorts, 4 depots, APC squads of 8, civilians). Watch the device readout; the garrison/detachment sizes are the knobs.
- The tanker convoy owns the central x-road but trucks whose motor pool snaps to that road still patrol it, so a truck can meet the convoy. Fix if seen: exclude `roads.xs[0]` from truck parking in Industrial.
- Trucks still drive through debris and don't avoid the LZ. Two trucks on *perpendicular* roads can still cross at the shared intersection (brief overlap); only same-road overlap is prevented. Truck parts are flammable Chunks: a truck parked or driving over burning ground ignites and burns through (→ detonation) without a direct hit — intended chain, but if trucks seem to "vanish" on device, this is the suspect.
- After adding a new `class_name` file, run `./tools/godot --headless --path . --import` once or the headless check reports "Identifier not declared" (script-class cache).
- HUD sizes are tuned for 1170×2532 (iPhone 14/15 class) with canvas_items/expand; iPad gets a wider canvas and the bar simply centres. Check the bottom bar isn't clipped on a 16:9 editor window.
- `export_presets.cfg` icons are blank → Godot uses project icon with a warning. Need a real 1024² icon before TestFlight.

## 6. Next (ordered)

1. **Device pass on the paid SCOPE** (does 1 token / 8 s / 3 rounds feel right; is "FUSE LIT" the fun it should be), then **Downtown and Military Base** — Downtown: perf (chunks) and tower collapse feel; Military: HESCO readability, HQ bunker toughness (Tomahawk to flush), strand the heli and watch the tank rescue, kill the tank on the run (two Hellfires / Tomahawk). Tune `Tank.RESCUE_SPEED`, `AA_RANGE`.
2. **Shadow pass** — re-enable sun motion: fit `directional_shadow_max_distance` to the ortho frustum, try `SHADOW_PARALLEL_2_SPLITS`, texel-snap the light. See §5.
3. **Thermite drone** (burns through roofs) and **Howitzer salvo** (3-shell spread) as unlocks — both already described in GDD.
4. **Upgrades**: blast radius, pip recharge, extra sniper round; bought with run score.
5. **Replay cam** — on collapse or ×4 chain: 1.2 s slow-mo orbit, auto-skip on tap. Trailer material; deliberately deprioritised.
6. **Polish pass**: app icon, launch storyboard colour, haptics on big hits (`Input.vibrate_handheld`), music loop, settings (sound/haptics), pause.
7. **Perf pass** only if the device readout says so (see §5).
8. **Bigger maps + airport** (Joey, 2026-10-31; later). Much larger world than 80 m — needs streaming/chunked generation (per-cell lazy build, cull far cells), a bigger or tiled heightfield, FireGrid/Terrain sized accordingly, and camera bounds. First new biome built on it: **airport** — runway + taxiways as terrain paint (reuse `RoadNet` for taxi routes), hangars (big fracturable sheds), fuel bowsers (barrels on wheels), and **airplanes that taxi and take off** (new `vehicle.gd`-style mover with a climb phase; a plane on the runway is a fat fuel target, a plane in the air is a gunship-style airburst target). Design questions before starting: does the mission ladder (#3) absorb it as a tier, and does the draw-call/`DEBRIS_CAP` budget need the per-building merged-mesh work from §5 first.

## 7. How to run / ship

- Editor: F5. Mouse emulates touch; wheel zooms.
- **Pick a tier for testing:** tap the `SUBURBS 1 · seed … ▸` label top-right; it cycles tiers and regenerates. (Dev affordance; hide or move it before shipping.)
- Device: Project → Export → iOS → Export Project → `~/blowitup-ios/blowitup.ipa` → open `blowitup.xcodeproj` → Run. Free Apple ID builds expire in 7 days.
- Git: `main`, commits authored as Joey. No remote yet.
- **New `class_name` file?** Run `./tools/godot --headless --path . --import` once first (refreshes the script-class cache), then the check below.
- **Headless check from the agent shell** (Linux arm64 VM; `tools/godot` is the 4.7.2 Linux build, git-ignored — re-download from the Godot GitHub release if missing): `./tools/godot --headless --path . --quit-after 3 2>&1 | grep -i error`. Silent = every script parses and the map generates. Run it before saying "F5". (`--check-only --script` on one file gives false positives on autoloads.)

## 8. Session log

- **2026-10-31** — Device pass of squads/trucks passed (perf fine). Trucks now route the road grid between bases' motor pools (`road_net.gd`); squad/truck tuning knobs hoisted to const blocks, values unchanged pending play. Patrol gunship (`gunship.gd` extends `Heli`): compound orbit, airborne AA dome, killed by tap-targeted airburst strikes or a sniper round. `explode` learned airbursts. Device pass: gunship and troops good; cross-map truck routing felt wrong (trucks off-screen, "stuck", appearing/vanishing) → reworked to home ↔ nearby patrol point, reach 30 m. Second device pass: trucks ghost-flickered when moving (kinematic bodies driven from `_process`) and passed through each other → moved to `_physics_process`, one road per truck with opposite directions when shared; verified on device. Recon pulse added (`recon.gd`, RECON button) → judged overpowered on device → reworked as `ReconDrone` (pip cost, 20 m scan, AA-killable); verified on device. Bigger maps + airport with taxiing/taking-off planes added to Next as a later item. White compound roof dropped (debug const `MARK_COMPOUND`). Multi-HVT: 1–3 compounds per map with their own LZ/heli/escort, k/n HUD counter, mission ends when all resolved. Device: scope locked to the first HVT (fixed) and no way out of a blocked scope → SKIP became BOMBS (keeps bullet-time, frees the weapon bar). HVT count pinned at 3, then moved into the mission tier. Mission ladder scaffold (`mission.gd`, tier advance on win, HUD tier label) and Industrial's first content: tanker convoy + APC as `Vehicle.Kind`s. Mac link dropped once mid-edit; recovered clean. Industrial got its own city: `_house` refactored into spec-driven `_structure` + `_roof`; warehouse/factory/bunker specs, container yards, silo tank farms, concrete lots; tanker/silo toasts. Industrial look approved on device. Pipelines added (race-fire fuel lines with valve barrels); approved on device as a deliberate jackpot. Tier picker (tap the tier label) for testing. Downtown (towers/offices/shops/parking/plazas) and Military Base (barracks/hangars/HQ bunkers/watchtowers/HESCO/AA grid) tiers; the tank reinterpreted as the HVT's armoured ground extraction (rescue FSM, headless-verified both outcomes). Device feedback: "really starting to be fun". HUD made safe-area aware with bigger buttons and a right column that stays on screen; sniper reticle now rides the finger (drag to aim, release to fire). Paid SCOPE built (1 token, 8 s, 3 rounds, precision targets; NEW MAP demoted to a dev button top-right); edge-sweep and a reticle-following eyepiece added after device feedback; approved ("I love this"). Daily seed + best score (`user://save.cfg`).
- **2026-10-30 (late night)** — Squads (`squad.gd`, `cover.gd`): depot fire teams, 3 flagged bases with 10–15 green military patrolling, HVT escort that blocks sniper rounds; blasts attract/suppress. Troop trucks (`vehicle.gd`) ferrying detachments along roads, ejecting riders and detonating when killed; bases get AA. Vehicle roadmap (gunship → tanker/APC → tank) agreed and slotted into Next. Session closed with clean tree; nothing yet on device.
- **2026-10-30 (night)** — Terrain v2 built and verified in editor: heightmap ground + craters, FireGrid paints through it, roads as paint, lots flattened, soldiers/HVT follow ground, scorch disc removed. Shakedown fixed: clockwise winding, sRGB vertex colours, hip-height walker origin, blast query excluding the heightfield (the real cause of "buildings don't collapse"). Sun made static; fire tuned down at chunk level.
- **2026-10-30 (close)** — Replay cam deprioritised to #9. GDDs added to `docs/`. Session closed with clean tree.
- **2026-10-30 (late)** — Smoke pass (soft sprites, fireball + column). Squads, Terrain v2/craters added to plan after on-device feedback.
- **2026-10-30** — From empty project to playable on-device vertical slice: world gen, Jenga, fire, soldiers, drones, strikes, AA, HVT/sniper/heli, tokens, SFX, pop-ups, result panel, iOS export. Pan direction fixed. This doc created.
