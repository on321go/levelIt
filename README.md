# Level It — vertical slice (working title was "Blow It Up"; the App Store name was taken, 2026-11-05)

Godot 4.7 · Mobile renderer · Jolt. Everything is built in code; `scenes/main.tscn`
is one `Node3D` with `main.gd` on it.

## Controls
- **Tap** ground: strike with the selected weapon
- **Drag**: pan · **Pinch / wheel**: zoom
- **HELLFIRE**: r 3.5, 0.9 s cooldown
- **TOMAHAWK**: r 7, needs a full Destruction Meter (fills from score; barrels add +40%)
- **NEW MAP**: regenerates from a fresh seed (seed shown top-right)

## Scripts
| file | role |
|---|---|
| `palette.gd` (autoload) | Meadowvale colours + one cached material per colour |
| `game.gd` (autoload) | score, chain multiplier (big events only), meter, debris cap |
| `main.gd` | ortho camera, day/night sun, touch input, missiles, `explode()` |
| `world_gen.gd` | seeded suburb: roads, lots → house / grove / depot / meadow |
| `building.gd` | Jenga rule: lose half the ground pillars (or all but one wall) → release all chunks |
| `chunk.gd` | frozen RigidBody3D piece; `damage` / `shatter` / `ignite` / burn-through |
| `fire_grid.gd` | ground tiles as a cellular automaton (fuel, wind, spread); also the visible ground MultiMesh |
| `fire_pool.gd` | capped flame particle pool/factory |
| `soldier.gd` | kinematic FSM (wander / panic / work / ragdoll); engineers extinguish |
| `barrel.gd` | fused fuel barrel, chains via `Main.explode` |
| `explosion_fx.gd` | burst particles, flash, scorch disc |
| `hud.gd` | score / chain / meter / weapon buttons |

## Tuning knobs
- Spread speed: `FireGrid.SPREAD`, `BURN_RATE`, `TICK`
- Collapse threshold: `Building.on_chunk_lost`
- Blast falloff: `Main.explode` (`power * fall * 1.7` vs chunk `hp`)
- Body cap: `Game.DEBRIS_CAP`; flame caps in `FirePool`

## Next
- Vertex-colour ArrayMesh per building (cut draw calls)
- Drone operative (battery pips) + Sniper dive (HVT evacuation)
- Replay cam on collapse / ×3 chain
- Daily seed
