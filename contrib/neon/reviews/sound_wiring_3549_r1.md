# Sound Wiring and Mix Priority Audit (Issue 3549, Run 1)

**Verdict: PASS with two live fixes and new headless gate coverage.**
Audited on `origin/main` at `54f6c151aa` against the authoritative live baseline: `contrib/opus/sound/wiring_waveh_live.json`, `waveh_picks_ryan_1202.json`, merged PR #2744 reroll 4 picks, `wiring_wavei.json` + `keepers_j1.json` (PR #3178), `keepers_3125_r3.json` (PR #3131), `#2485` music stems (`godot/music/stem_pairs.json`), and `#3115` stings (`godot/music/music.json`). Per Artoo's #3549 review, `waveh_picks_ryan_1201.json` was NOT used alone, and zero approved live takes were replaced or regressed.

## Ryan's Bar (Sound)

- **Line 2 (R492, mastered sound files, no code-synthesized cues):** PASS. Zero of 103 live cues resolve to synth at runtime; retired `res://audio/synth/ambient_bed.ogg` is unreferenced and never loaded.
- **Line 6 (R188, clean space feel):** PASS. `battle_sfx` applies a 35 Hz HPF and 2.6:1 compressor without pumping music, `engines` and `ambient` stay dry (no reverb mud), and `ambient` sits 10.1 dB below weapons/engines and ducks further on heavy blasts.
- **Line 13 (R493, loudness scales by weapon weight and effect):** PASS after fix. Rebuilding missing `take_gain_db` trims on `shield_break:voidsworn` and `shield_break:hegemony` restores calibrated loudness above capital fire on all 85 WeaponMix routes (`weapon_loudness.js` PASS, 0 failures, worst error 2.2 dB, highest peak -1.1 dBTP).

## Gaps Found and Fixed

1. **Missing `take_gain_db` calibration on Sunward and Meridian Directorate shield breaks (`godot/audio/cues.json`):**
   - Commit `0ab34b1ea5` (Issue 3125 run 3, PR #3131) added `shield_break:voidsworn` (`shield_break_sunward_3125r2_t3.ogg`) and `shield_break:hegemony` (`shield_break_meridian_3125r2_t2.ogg`) via `wire_3125.py` without rebuilding `take_gain_db`.
   - Before fix: `node godot/audio/test/weapon_loudness.js` failed (`shield_break:voidsworn has stale weight bands`), and `sfx.gd::_mixed_layers()` silently fell back to raw `_layers()` (losing +2.7 to +3.9 dB break gain above capital fire, losing `boom_small_metal` body on bands 2 to 5, and dropping 4-take reprise rotation).
   - Fix: Ran `node godot/audio/test/weapon_loudness.js --write-mix` (+16 lines in `godot/audio/cues.json`, zero edits to any existing calibrated row).
2. **Stale ambient explosion duck after `stop_all()` (`godot/audio/sfx.gd`):**
   - `sfx.gd::stop_all()` reset `_duck_db`, `_quiet_db`, and `death_beat(false)` but left `_ambient_duck` and `_ambient_duck_until` uncleared, leaving the `ambient` bus ducked at -24.08 dB for up to 0.5 s after a battle ended or reset right after `boom_l`.
   - Fix: Reset `_ambient_duck` and `_ambient_duck_until` in `stop_all()` and restore the `ambient` bus level when `not silent`.
3. **Uncovered Wave I / J1, Issue 3125, #2485 bus init order, and heavy-fire priority paths (`godot/audio/test/wave_hi_mix_check.gd`, registered in `godot/tools/ci/godot_checks.txt`):**
   - `gate3_check.gd` was kept intact (not duplicated or weakened). The new headless check covers all uncovered routes and locks in the Dec 2 / PR #2744 baseline, all 23 Wave I / J1 routes, all 5 Issue 3125 routes, `take_gain_db` completeness across all `WeaponMix` variants, all 12 faction/craft engine loops + 4 weapon body families, all 17 `#2485` music stems + 3 `#3115` stings under `main.gd` Music-before-Sfx startup order, and full 12-bus priority / ducking / 34-voice saturation behavior.

## Inventory Audit Summary

| Area | Audited State | Result |
| --- | --- | --- |
| Wave H live (`wiring_waveh_live.json`) | 88 rows, 91 files (63 Dec 1 + 1 reassigned Chorus shield t4 + 25 Dec 2 + 2 PR #2744 reroll 4). Chorus ship/craft `t4`, Eclipse `chunk_cool` reroll 4 `t4`, Hullbreaker `death_powerdown` reroll 4 `t3` all live. | PASS (0 missing) |
| Wave I / Sound J1 (`wiring_wavei.json`, `keepers_j1.json`, PR #3178) | All 23 routes wired (8 Chorus deaths, 8 Glasswright deaths, additive `board_grapple:chorus`, `hit_heavy` base debris at 0.35 s / 0.92 rate, `lance_charge:deathless.nlance`, 4-take `wreck:deathless`, `hit_heavy:deathless`, `ACID_SIZZLE` blend C, `SHIELD_SPUTTER` r4 t2). Zero old pack/synth layers left on those routes. | PASS (23/23 wired) |
| Issue 3125 (`keepers_3125_r3.json`, PR #3131) | All 5 routes wired (`shield_break` voidsworn/hegemony/corsair, `death_vent:corsair`, `evt_asteroid_scrape` + `battle.gd::_scrape_points`). Missing `take_gain_db` on voidsworn/hegemony fixed in this PR. | PASS after fix |
| 6-faction ship & craft engines | All 6 ship loops (`voidsworn`, `hegemony`, `corsair`, `ithar`, `chorus`, `deathless`), all 6 `craft.<fac>` loops, and fallback `ship_engine_loop` open valid looping mono Oggs on `engines` bus (`max=24`, outside 34-voice one-shot pool). | PASS (12/12 + base) |
| Weapon body families | `boom_small_metal` (metal factions), `weapon_body_organic_waveh` (Chorus), `weapon_body_crystal_waveh` (Glasswright), `weapon_body_obsidian_waveh` (Eclipse) open valid Oggs and attach on bands 2 to 5. | PASS (4/4) |
| Music `#2485` & `#3115` | 40/40 tracks on disk (0 missing, 0 unreferenced): 6 faction pairs + boss pair (14 aligned calm/full stems), 3 sector map loops (`map_s1_2485` to `map_s3_2485`), 3 ElevenLabs stings (`-5.0 dB` overrides), 20 legacy title/preview/fallback tracks. | PASS (40/40) |
| Four-take floor | 85/85 WeaponMix routes reach 4 non-repeating effective takes via `TAKE_REPRISE_RATES` + `take_gain_db`. Raw mastered files remain 1 to 4 per approved picks (no unpicked takes padded in). Order/event cues (9 routes, 1 raw take) and UI cues (22 routes, 1 to 2 raw takes) use pitch jitter only. | PASS (with note) |
| Retired synth & ambient bed | `res://audio/synth/ambient_bed.ogg` unreferenced and unloaded; `ambient_start()` plays `battle_ambient_bed_waveh_t4.ogg` + `amb_bridge_bed_0.ogg`. 0/103 cues play synth at runtime. | PASS |
| Bus layout & priority | No `godot/default_bus_layout.tres`; all 12 buses built dynamically by `sfx.gd::_buses()` and `music_player.gd::_bus()`. At defaults (`vol=0.8`, `effects=1.0`, `tactical=1.0`, `music=0.7`), `weapons`/`impacts`/`engines` net `-1.19 dB` vs `music` `-8.06 dB` (`+6.87 dB` bus lead, matching Issue 3118's +5 LU combat target) and `ambient` `-11.29 dB` (`+10.10 dB` lead). All 12 engine loops survive full 34-voice heavy-fire saturation; pri >= 2 shield breaks and blasts evict pri-0 cooling/vent voices first. | PASS |

## Non-Blocking Follow-Up Notes (Not Changed Here)

- **Unused legacy files on disk (held under RULEBOOK 3.3):** 15 base weapon/sting cues in `cues.json` still list 40 fallback synth `.ogg` files loaded into `catalog_synth` (never selected because every cue has sampled layers and zero `"syn"` layers), 97 `.ogg` files sit unreferenced in `godot/audio/synth/`, 1 unindexed clip (`ambient_0.ogg`) sits in `godot/audio/clips/`, and 46 retired pack clip sets stay in `clips/index.json` (note `godot/tools/ci/test/runtime_imports_check.gd` explicitly loads `boomBig_0.ogg`). Removing them should be a separate clean-up job with Ryan's deletion OK.
- **Music-off battle-end fallback stings:** Music-on wins/losses play the Issue 3115 ElevenLabs orchestral stings (`music_player.gd`); music-off fallback cues `sting_win`/`sting_loss` in `cues.json` still reference `victory_0.ogg` and `enemyTurn_0.ogg` on the `ui` bus.
- **Windows playtest listening check:** Headless verification proves asset integrity, routing, calibration math, bus graph, ducking, and voice priority, but cannot substitute for human listening on the packaged Windows exe (`tools/pc/mix_capture.bat`).
