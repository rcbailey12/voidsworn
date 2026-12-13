# Issue 3055 run 4

Fixes the repeat-battle VRAM climb, adds real memory growth checks to the soak report, and triages the cold start against main.

## 1. VRAM growth root causes and fixes

In EXE3055R8 (and earlier in R6C), VRAM rose by about 700 MB across battles 2 through 12 and flattened around battles 9 to 12 while CPU RAM stayed flat (4934 to 4898 MB). Four caches retained VRAM textures and vertex buffers across the rotating title backdrop (`showcase`, which cycles through all enemy factions, random maps, and fresh random seeds on every return to the title) and across multi-battle sessions:

1. `godot/fx/fx_hull.gd` (`_hull_geometry` and `_render_partitions`, `GEO_LIMIT = 32`): both static caches held strong references to ship `ArrayMesh`es (and duplicated exterior/interior room-partition meshes), pinning up to 32 ships' 4K `.ctex` PBR textures and vertex buffers in VRAM with almost zero CPU RAM cost. Both caches now validate source meshes through `WeakRef`s and `prune_dead()` drops retired entries on battle exit, stage park, and reset. Kept-stage repeat hulls stay resident via `_stage_models` and still hit both caches.
2. `godot/world/world_bake.gd`, `godot/world/world.gd`, `godot/world/world_planet.gd`, and `godot/render/board.gd`: `world_bake._textures` held up to 24 full-res 4K sky/planet/moon `ImageTexture`s in VRAM, and every random-seed `title_backdrop` (`showcase`) baked new 4K textures into both `_textures` and `_cache`. `world_bake._textures` is now LRU-capped at `TEXTURE_CACHE_MAX = 10` (enough for one active battle's sky, planet, moons, and R01 maps), and `title_backdrop` uses uncached `ImageTexture`s (`texture(img, false)`) and evicts its newly baked keys on exit so disposable backdrops leave VRAM immediately without evicting the real battle's cached maps.
3. `godot/render/board.gd` (`_terrain_keep`): previously unbounded and populated by `title_backdrop`, pinning `station_T2`, `O1_37`, faction hulk GLBs, and rock sets for the rest of the session as soon as a random backdrop rolled `station` or `hulk`. `_terrain_keep` is now LRU-capped at `TERRAIN_KEEP_LIMIT = 16`, and `title_backdrop` holds its terrain files in an instance-local list freed on exit.
4. `godot/fx/fx.gd` and `godot/fx/fx_ship.gd`: `stage_surface_stock` now keys by mesh instance ID with a `WeakRef` pruned on `park_encounter()`, `STAGE_TEMPLATE_LIMIT` is tightened to 128, and `release()` clears `stage_cut_stock`, `stage_surface_stock`, and `_shield_textures`.

Safe run 3 wins kept (zero edits to `godot/rules/`):
- `godot/world/world_living.gd`: shares `_shared_gas_lattice`, `_shared_fog_noise`, and `_shared_bolt_mats` across battles (all cleared in `clear_static()`) to avoid rebuilding 3D noise textures and storm bolt materials each battle.
- `godot/fx/fx_shield_cage.gd`: reuses the 6 authored shield textures through `fx._shield_textures`.

## 2. Cold start triage (headless vs `origin/main`)

Quick Battle seed 1001, storm board, 7 ships, `VS_BATTLE_STAGE=1`, headless `--sliced-load` (CPU work only; wreck-hulk prep and GPU pipeline compiles are not drawn headless):

| Metric (Cold battle 1, ms) | `origin/main` (`071b54d8`) | Base `b67e5ccb` | Run 4 head |
| --- | ---: | ---: | ---: |
| Click to first order | 6407.4 | 6818.5 | 5515.0 |
| Cover drop | 5029.5 | 5237.5 | 3851.0 |
| `effects` (`stage_in` + `prepare_hulls`) | 692.2 | 779.5 | - |
| `prep:cuts` / `prep:pieces` | 45.6 / 82.7 | 38.7 / 61.8 | - |
| Repeat battles 2-5 median | 2742.1 (b2) | 1470.7 (b2) | 1520.0 (1.49-1.56 s) |

Code diff audit of `a5afda25..b67e5ccb` and headless triage show no CPU regression on cold battle 1 (`prep:cuts` and `prep:pieces` were slightly faster on `b67e5ccb`). No speculative cold-start hack was added; the real check is the Board's pinned Windows exe comparison (`main` vs EXE3055R9) under comparable load.

## 3. Soak report (`tools/pc/jobs/stage_soak_report.js`)

- Reports `- Repeat speed:` and `- Memory:` as separate verdict lines.
- Enforces stated growth bounds over the repeats (after battle 1 to last row and peak over repeats): RAM `<= 250 MB` (`<= 350 MB` peak), VRAM `<= 250 MB` (`<= 350 MB` peak), textures `<= 250 MB`, plus `orphans == 0` and `stage_plates_shown == 0`.
- Verified by `tools/pc/jobs/stage_soak_report_selftest.js` (5 cases including an R8-like +713 MB VRAM failure where repeat speed passes and memory fails).

## 4. Headless checks run (Godot 4.7.2)

- `node tools/pc/jobs/stage_soak_report_selftest.js`: PASS (5 cases)
- `node contrib/opus/tools/gpu_statics_tests.js`: PASS (71 GPU-holding statics in 31 listed scripts cleared at quit)
- `node contrib/opus/tools/authored_fx_lint.js`: PASS (140 effects or audio source files)
- `--check-only` parse check on all 12 modified `.gd` scripts: PASS (0 errors)
- `battle_stage_3055_check.gd`: PASS
- `load_clock_3010_check.gd`: ok
- `session_cut_3038_check.gd`, `battle_cut_load_check.gd`, `shield_cache_check.gd`, `shield_cage_3061_check.gd`: 0 failures / PASS
- `wreck_hex_check.gd`, `threat_input_2170_check.gd`: 0 failures / PASS
- `planet_v2_check.gd`, `bake_service_check.gd`, `bake_cache_cap_check.gd`, `cloud_edge_check.gd`, `gas_depth_light_check.gd`: PASS
- End-to-end headless `quick:5` LoadClock + `stage_soak_report.js`: PASS (repeats 1.49-1.56 s, median 1.52 s; RAM 450.1 to 453.0 MB; nodes/resources/stager_keys flat)
- `godot/rules/` untouched (rules parity unchanged).

## Board GPU proof still to run

Queue EXE3055R9 on the packaged Windows exe (shared import, both pins logged per PR 3420) and run Neon look on cams 26/170 and combat frames.
