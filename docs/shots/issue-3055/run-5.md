# Issue 3055 run 5

Explains and fixes the EXE3055R9 CPU RAM peak before battle 11 (+573.1 MB) and snapshots ship assets once per proof in `OPUS3055_EXE.bat` so candidate and control runs consume identical ship bytes.

## 1. RAM peak diagnosis (EXE3055R9 at `4a67c78b`)

From `opus3055exe\out_20261209_065022_25432\exe\exe.md`, `exe_soak.jsonl`, and `exe_console.txt`:

- **Where the peak landed:** Row 11 (`before_battle: 11`), on the title screen after battle 10 and before battle 11 (`4,191.6 MB` Windows working set, `+573.1 MB` above the post-battle-1 baseline `3,618.5 MB`, bound `<= 350 MB`). Rows 4 through 9 also climbed `+353.8` to `+509.5 MB` over baseline before falling to `3,822.6 MB` at row 10, spiking to `4,191.6 MB` at row 11, then dropping `-278.5 MB` to `3,913.1 MB` at row 12 and `3,810.2 MB` (`+191.7 MB`) at row 13.
- **What did NOT hold it:**
  - Not two battles alive at once or an unfreed previous battle: at every soak row 2-13, `main.battle` was null, `retire_pending()` was false, `[main] battle stage parked: 417 nodes freed in 1 slices` finished in 14.6-20.8 ms, `stage_nodes` stayed flat at `230`, and `orphans` stayed `0`.
  - Not kept-stage caches or cut caches: `stage_models = 5`, `stage_shield_poses = 7`, `stage_damage_templates = 104`, `stage_power_templates = 76`, `stage_debris_stock = 3`, `stager_keys = 50 -> 51`, `world_bake_textures = 7`, `terrain_keep = 8`, `hull_room_partitions = 5`, and `stage_cut_hits = 7` on every repeat battle 2-12.
  - Not a node, resource, or VRAM leak: at row 11, `nodes = 798`, `objects = 6,158`, `resources = 1,664`, `vram_mb = 2,501.0`, `tex_mb = 1,680.4`, and `backdrop_nodes = 534` were all lower than the row 2 baseline (`1,214 / 7,030 / 1,932 / 3,226.2 / 2,369.7 / 950`).
- **What actually held it (real CPU RAM holds in `world_bake.gd`, `world.gd`, and `world_planet.gd` plus a concurrent PNG save / load spike):**
  1. **Evicted `title_backdrop` bakes stayed pinned in `world_bake._unsaved`:** Every return to the title builds a new random-seed `title_backdrop` showcase (`main.gd:702-703`) that bakes 4 to 7 procedural 4096x2048 / 2048x1024 maps (and on `"planet"` maps, a 3-map 4096x2048 board planet = 128 MB of CPU `Image` buffers with mipmaps). Run 4 evicted those keys from `_cache` and `_textures` on exit (which kept VRAM flat / falling `-813.8 MB`), **but `world_bake.gd` still queued every `title_backdrop` bake into `_unsaved` for deferred disk saving, and `evict_memory(key)` never dropped `key` from `_unsaved`**. Because a 4K PNG save takes 2.8-3.8 s on the single bake worker (and pauses while `battle_loading` is active), `_unsaved` backed up to 12-16 full 4K/2K `Image` entries simultaneously: up to **341 MB of already-evicted dead `title_backdrop` images** (**533 MB** total in `_unsaved`, **704 MB** combined `_cache + _unsaved` at row 4; **661 MB** at rows 7-8; **512 MB** at row 11), and thrashed the 500 MB disk cache 9 times (`627 -> 498 MB`). Between row 11 and row 12, finishing 4 deferred saves (`e1ae7f23`, `bc61e400`, `5a55fd26`, and 128 MB board planet `b850cc30` = **256 MB**) directly preceded RAM dropping **-278.5 MB** (`4,191.6 -> 3,913.1 MB`).
  2. **Ephemeral `title_backdrop` CPU `Image`s stayed in `world_bake._cache` until exit:** Even though `title_backdrop` uploaded textures uncached (`BAKER.texture(img, false)`), the 171-256 MB of CPU `Image` buffers remained in `_cache` for the whole title visit alongside Battle 1's 171 MB. In addition, `world_planet.gd:install_rocky` did not pass `ephemeral`, so any title backdrop rolling a rocky planet would pin 427 MB of 8K R01 maps.
  3. **Overlapping transient spike at row 11 (~125,443 ms):** Right during `_soak_row(10)`, `title 11` (`ithar`, `"planet"` map `BAKE3, look 4`) had just baked the 128 MB 3-map board planet `b850cc30`, loaded a 43 MB 4K sky + 4 moons (213 MB in `_cache`), streamed 5 Ithar `.scn` hulls (`waiting on hull files and workers 2,375 ms`), and the bake worker was mid-`save_png` on `e1ae7f23` (`save_began: 123,804 ms`, `save: 3,700 ms`, finished at `127,504 ms`) while holding 3 dead 4K images (128 MB) from title 10 in `_unsaved`.

## 2. Fixes applied (no change to rules, battle results, visuals, or the 350 MB bound)

- `godot/world/world_bake.gd`:
  - Added optional `persist := true` to `request_bake()` and `request_board_maps()` (upgraded to `true` if a persistent request collides with an in-flight ephemeral job). When `persist == false`, `_mip_result()` skips queuing `result["save"]` into `_unsaved`.
  - Updated `evict_memory(key)` to also remove any pending `_unsaved` entry for `key` under `_mutex`, so evicted keys never remain pinned in CPU RAM.
  - Added `cached_image_count()` and `unsaved_count()` counters for soak diagnostics.
- `godot/world/world.gd` and `godot/world/world_planet.gd`:
  - `title_backdrop` sky, backdrop planet, and board planet requests now pass `persist = false` (`not title_backdrop` / `not ephemeral`) and immediately evict their ephemeral CPU `Image` keys from `world_bake._cache` right after GPU upload (`BAKER.texture(..., false)`), while keeping `_ephemeral_bakes` as a fallback for interrupted loads.
  - `install_rocky()` now honors `opts["ephemeral"]` so a random rocky title backdrop uses uncached GPU textures and evicts newly loaded 8K R01 CPU images after upload.
  - Real battles keep `persist = true` and cached textures/images unchanged, preserving 1.1-1.2 s repeat battle loads and identical visuals.
- `godot/world/test/backdrop_clip_check.gd`: updated `StubBaker.request_bake()` with optional `_persist := true`.
- `godot/main/load_clock_drive.gd` and `tools/pc/jobs/stage_soak_report.js`: log `world_bake_images` and `world_bake_unsaved` in each soak row; memory bounds stay strictly at `<= 250 MB` growth and `<= 350 MB` peak.
- `godot/main/test/battle_stage_3055_check.gd`: added checks covering `persist=false` skipping `_unsaved`, `persist=true` queuing saves, and `evict_memory()` dropping both `_cache` and `_unsaved`.

## 3. Matched ship asset snapshot (`tools/pc/jobs/OPUS3055_EXE.bat`)

Addresses Artoo PR 3386 comment 7553003440:

- Added `tools/pc/jobs/exe3055_ships_snapshot.ps1` (actions `snapshot`, `hash`, `verify`, `cleanup`) and self-test `tools/pc/jobs/exe3055_ships_snapshot_selftest.js`.
- Updated `tools/pc/jobs/OPUS3055_EXE.bat` to accept `<candidate 40-char commit> [control 40-char commit]`:
  - Snapshots `gen\` and `assets\ships\` once per proof into `%TEMP%\voidsworn-ships-snap-%OJ_LEAF%` (or hashes a pre-frozen `OPUS3055_SHIPS_SNAPSHOT`), verifies the snapshot manifest stamps against copied glbs (failing closed on a mid-copy publish), and writes the shared SHA256 manifest (`# snapshot_sha256=...` plus every file's SHA256 and byte size) to `ships_snapshot_hashes.txt` and each side's output folder.
  - Sets `LB_SHIPS` to that frozen snapshot before calling `call "%HEAD%" ships` on candidate (`exe\`, 12-battle `--packaged` soak) and optional control (`control\`, default 2-battle cold comparison via `OPUS3055_CONTROL_BATTLES`), verifies both sides' `*_ships_copied.txt` match the snapshot and share identical glb hashes, and removes the temp snapshot folder before `tail`.

## 4. Headless checks run (Godot 4.7.2, `PC_RUNNER_TEST=1`)

- `node tools/pc/jobs/stage_soak_report_selftest.js`: PASS (5 cases)
- `node tools/pc/jobs/exe3055_ships_snapshot_selftest.js`: PASS (5 cases)
- `node contrib/opus/tools/gpu_statics_tests.js`: PASS (71 GPU-holding statics in 31 listed scripts cleared at quit)
- `node contrib/opus/tools/authored_fx_lint.js`: PASS (140 effects or audio source files)
- `node contrib/opus/tools/check_em_dashes.js`: PASS (no em dashes)
- Godot `--headless --check-only` on all 6 modified `.gd` scripts: PASS (0 errors)
- `battle_stage_3055_check.gd`: PASS
- `backdrop_clip_check.gd`: PASS
- `bake_service_check.gd`: PASS
- `bake_cache_cap_check.gd`: PASS
- `planet_v2_check.gd`: PASS (0 failures)
- `bake_close_check.gd`: PASS
- `bake_recovery_check.gd`: PASS
- `load_clock_3010_check.gd`: ok
- Headless `quick:5` LoadClock + `stage_soak_report.js`: PASS (repeats 1.43-1.51 s, median 1.47 s; RAM 446.0 to 447.2 MB, +1.2 MB, peak +1.2 MB; nodes/resources/stager_keys flat)
- `godot/rules/` untouched.
