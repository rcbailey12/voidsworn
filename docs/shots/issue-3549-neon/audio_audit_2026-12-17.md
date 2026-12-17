# Issue 3549 Audio Wiring and Mix Priority Audit (Playtest 4 Main `8c6d0ef8a4`)

Audited `origin/main` at `8c6d0ef8a41a06f99ce71f0f94af8d2273a15ac2` (Godot 4.7.2 headless, Windows) against the full approved sound baseline: `contrib/opus/sound/waveh_picks_ryan_1201.json`, `waveh_picks_ryan_1202.json`, `wiring_waveh_live.json`, `wiring_waveh_reroll4.json`, `wiring_wavei.json`, `keepers_j1.json`, `keepers_3125_r3.json`, `godot/music/stem_pairs.json`, and `godot/music/music.json`.

Prior merged PRs (#3558, #3687, #3965) already wired the baseline assets and registered `godot/audio/test/wave_hi_mix_check.gd` in `godot/tools/ci/godot_checks.txt`. This pass re-verified every pick and route on current Playtest 4 `main`, closed three remaining runtime cleanup and prefetch-isolation gaps in `godot/audio/sfx.gd`, and extended `godot/audio/test/wave_hi_mix_check.gd` to lock them in.

## What Was Already Wired on `8c6d0ef8a4`

- **Wave H (91 approved files across 88 rows):** All 63 Dec 1 picks, 25 Dec 2 picks, 2 fourth-reroll picks (`chunk_cool_eclipse_waveh_reroll4_t4.ogg`, `death_powerdown_hullbreaker_waveh_reroll4_t3.ogg`), and both shield reassignments (`shield_hit_sunward_waveh` using `shield_hit_chorus_waveh_t1.ogg`, `shield_hit_glasswright_waveh` using `shield_hit_chorus_waveh_t4.ogg`; no shield routes for Chorus or Eclipse) exist on disk, index in `godot/audio/clips/index.json`, decode above -80 dBFS, and resolve on live routes.
- **Wave I / Sound J1 (27 active files across 23 routes) and Issue 3125 (5 routes):** All 23 J1 routes (Chorus and Glasswright death sets, additive `board_grapple:chorus`, `hit_heavy` base debris r4 t2, `lance_charge:deathless.nlance`, 4-take `wreck:deathless`, `hit_heavy:deathless`, `ACID_SIZZLE` blend C, `SHIELD_SPUTTER` r4 t2) and all 5 Issue 3125 routes (`shield_break` Sunward/Meridian Directorate/Ashfall Hullbreakers, `death_vent:corsair`, `evt_asteroid_scrape`) resolve cleanly. All 120 Wave H/I/J1/3125 `.ogg` files on disk in `godot/audio/clips/` are indexed and referenced by a live cue, variant, or `WeaponMix` body set (zero stranded staged takes).
- **Zero synth fallbacks:** Across all 103 live cues (100 in `godot/audio/cues.json` plus 3 built-in constants in `godot/audio/sfx.gd`) and all 131 variants, zero branches carry non-empty `synth` arrays or `syn` layers. Retired `res://audio/synth/ambient_bed.ogg` has zero references in `cues.json` or `clips/index.json` and is never loaded; `ambient_start()` plays `battle_ambient_bed_waveh_t4.ogg` and `amb_bridge_bed_0.ogg`.
- **Six-faction engines and weapon bodies:** All 6 ship engine loops (`voidsworn`, `hegemony`, `corsair`, `ithar`, `chorus`, `deathless`) and all 6 light-craft loops (`craft.<faction>`) decode as 12 distinct looping mono streams on the dry `engines` bus (`max = 24`, separate from the 34-voice one-shot pool). All 4 weapon body families (`boom_small_metal`, `weapon_body_organic_waveh`, `weapon_body_crystal_waveh`, `weapon_body_obsidian_waveh`) open valid streams and attach on heavy bands 2 to 5.
- **Four-take floor:** All 85 calibrated `WeaponMix` combat/hit/shield routes meet the 4-take floor in `take_gain_db` (`weapon_loudness.js` PASS: 347 takes across 85 routes, 1972 pairs, 0 failures, worst error 2.2 dB, highest peak -1.1 dBTP). All 24 UI and order base cues remain at their 1 to 2 approved recordings (16 single-take, 8 two-take); no unapproved recordings were fabricated.
- **Music #2485 and stings #3115:** All 40 tracks in `godot/music/tracks/` are referenced and present (zero missing, zero unreferenced): 6 faction calm/full pairs plus boss pair (14 aligned looping stems), 3 sector map loops (`map_s1_2485` to `map_s3_2485`), and 3 battle-end stings with -5.0 dB gain overrides.
- **12-bus priority graph:** `Master` carries only the -1.0 dB hard limiter; `music -> music_duck -> Master` avoids battle compressor pumping; `battle_sfx` runs 35 Hz HPF plus -14 dB / 2.6:1 compressor; `engines` and `ambient` stay dry. At defaults (`vol=0.8`, `effects=1.0`, `tactical=1.0`, `music=0.7`), `weapons` and `engines` sit +6.87 dB over `music` and +10.10 dB over `ambient`. Under full 34-voice saturation, all 12 ship and craft engines stay playing and priority >= 2 alerts/explosions evict priority-0 cooling voices first.

## Fixes Landed in This Pass

1. **Prevented `"replace": true` variants from leaking base layers during late prefetch (`godot/audio/sfx.gd::_layers`):**
   - Previously, `if bool(vd.get("replace", false)) and not vl.is_empty(): return vl` fell through to the base cue's layers whenever a replace variant's clip was still pending on a worker thread. That allowed Chorus, Glasswright, and Eclipse death/impact/shield-break cues to leak steel base layers and allowed faction ship/craft engines to leak the generic `ship_engine_loop` base clip while also spending the cue cooldown.
   - Changed to `if bool(vd.get("replace", false)): return vl`, keeping pending replace variants quiet (and returning their cooldown) until their own approved clips finish reading. The 3 additive (`replace: false`) variants (`board_grapple:chorus`, `death_crack:corsair`, `death_crack:deathless`) are unaffected.
2. **Bound bed fade-in tweens to their player nodes and stopped beds immediately on `stop_all(false)` (`godot/audio/sfx.gd::_start_bridge`, `terrain_bed`, `stop_all`):**
   - Switched `create_tween()` to `_amb.create_tween()` and `player.create_tween()` so freeing a bed automatically tears down its 4 to 5 s fade-in tween instead of leaving it bound to `Sfx`.
   - Cleared `_late_beds` in `stop_all()` and called `player.stop()` before `player.queue_free()` on active `_terrain_beds` players so terrain and opening beds silence immediately on battle reset.
3. **Extended registered gate `godot/audio/test/wave_hi_mix_check.gd`:**
   - Added `_check_late_replace_variants` (proves 5 representative replace variants across engines, deaths, heavy hits, and shield breaks never leak base layers while pending, return cooldown, and play their approved stream once collected).
   - Added `_check_disk_staged_coverage` (scans `res://audio/clips/` on disk so every Wave H/I/J1/3125 `.ogg` file must be indexed and wired live, and verifies zero references to `ambient_bed.ogg` in `cues.json` and `clips/index.json`).
   - Added explicit Wave H shield reassignment assertions (`voidsworn` -> Chorus t1, `ithar` -> Chorus t4, no `chorus`/`deathless` shield routes) and immediate `stop_all()` bed-stop assertions.

## Ryan's Bar (Sound)

- **Line 2 (R492, mastered sound files, no code-synthesized cues):** PASS (headless verified: 466 decoded takes across 279 sets, 0/103 cues using synth, `ambient_bed.ogg` unreferenced and unloaded).
- **Line 6 (R188, clean space feel):** PASS on bus architecture and headless mix capture (Master post-limiter peak -1.00 dBFS, dry engines/ambient, 35 Hz HPF, +10.1 dB ambient clearance); final perceived feel still requires human listening on the packaged Windows `.exe` (`tools/pc/mix_capture.bat`).
- **Line 13 (R493, loudness scales by weapon weight and effect):** PASS (`weapon_loudness.js` 0 failures across 85 calibrated routes; headless live capture peaks: engines -17.62 dBFS, weapons -18.26 dBFS, UI -19.65 dBFS, music -2.08 dBFS, death +2.82 dBFS float bus, Master -1.00 dBFS).

## Verification Matrix (Godot 4.7.2 Headless + Node 22)

- `--check-only`: `godot/audio/sfx.gd` (exit 0), `godot/audio/test/wave_hi_mix_check.gd` (exit 0).
- Before `sfx.gd` fix, extended `wave_hi_mix_check.gd` failed with 21 assertions (`EXIT=1`), reproducing both replace-variant base leaks and non-immediate `stop_all()` terrain-bed stop.
- After `sfx.gd` fix, 17 of 17 Godot headless checks passed (`exit=0`, zero `SCRIPT ERROR` lines):
  `audio_check`, `wave_hi_mix_check`, `gate3_check`, `mix_2034_check`, `sound_weight_check`, `salvo_check`, `faction_death_check`, `battle_sfx_cache_check`, `sfx_parse_once_2161_check`, `smoke_lifetime_check`, `music_check`, `campaign_music_1482_check`, `prefetch_wait_check`, `runtime_imports_check`, `volley_voice_check`, `hit_timing_check`, `showcase_quiet_check`.
- Standing Node checks: `weapon_loudness.js`, `check_em_dashes_tests.js`, `check_em_dashes.js`, `doc_check_tests.js`, `fast_selection_test.js`, `select_checks.js --self-test`, `naming_lint_game.js`, `retired_names_lint.js`, and `git diff --check` all PASS.
