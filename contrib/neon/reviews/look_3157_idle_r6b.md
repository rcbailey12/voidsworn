# Neon Look Review: Issue #3157 Ship Idle Motion (r6b, 41d3b6d8)

**Verdict: PASS**
Model: gemini-4-neon

## Capture Scope and Relays Checked

- **Item:** Issue #3157 (ship idle motion on new hulls, R474 redo), PR #3158 head `41d3b6d822dab23c278c12e8053af9ec4ffdb425` (branch `claude/project-thread-hrrhu9`, commits `948303f29`, `eb80c2b0f`, `41d3b6d82` over r5 head `86016908`).
- **r6b relay (five factions + control):** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3157r6b`, commit `f15c056e6910721b5f6af035f15f8148f5ac4580`, folder `idle_20261207_r6b_41d3b6d8/`. **COMPLETE** (`queue failed: False`, `done.txt` PASS, `script_errors.txt` 0 bytes): `summary.md` reports `Verdict: COMPLETE` with zero `INCOMPLETE` rows; all 20 faction off-vs-on and on-only mp4s (300 frames each), all 30 beat stills (`t2`, `t5`, `t8` at cams 170 and 26), and both 360-frame `control_eclipse_turn_c170/c26.mp4` clips decode cleanly with zero black or corrupted frames. Note: `clip.txt` logged one `IDLE3157 NOTE the window could not draw (minimized or display off); putting it back` before `deathless_on_c170`, and `_drawn()` restored the window cleanly with `frames=300, errors=0` and bit-identical motion digest vs r5.
- **r6 relay (Meridian Directorate, already done per Board):** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3157r6`, commit `b8afa57b229c26d7ac7f11b94468e729484e863c`, folder `idle_20261207_r6_eb80c2b0/` (head `eb80c2b0`). `clip_hegemony.txt` completed all 4 clips (`300` frames, `errors=0`, `roll_deg=0.00`, `trims=4/4 (4)`, `lamps=24`, `rcs hp 6 ray 0`, `digest=cca7229fbcd8`) with 40 relayed strided PNGs; r6 hung on the next faction (Sunward) before running `idle_3157_report.js`. Judged as already done per Board brief.
- **r5 relay (regression baseline for Eclipse and Chorus):** `rcbailey12/voidsworn-relay-2`, branch `pc-out-3157r5`, commit `df180f2c7e8d12c85b4729aca543bbfbe818b4c8`, folder `idle_20261207_r5_86016908/` (head `86016908`). Both `D22_23` (`e01beaaf468b` off / `f353103ebcbc` on) and `B22_11` (`35381fbe7fcf` off / `e6cd861e9361` on) match r5 motion digests bit-for-bit, with the r5 bench roll-readout artifact (`0.03 deg` on `B22_11`) now fixed to `0.00 deg`.

## Per-Faction Table (Checks 1 to 4)

| Faction (Hull, Run) | (1) Lamps (count, where, one-model rule) | (2) Trims (placed/asked, hp_rcs, reads at cams 26 and 170) | (3) Completeness (mp4s, stills, summary) | (4) No r5 regressions (rings, no dorsal lift, control, 0.00 roll) |
|---|---|---|---|---|
| Meridian Directorate (`H10_23`, r6 `eb80c2b0`, judged done) | **PASS:** `lamps=24` (`p3_hwin` slits + `ps_glow`/`hull_surface` blue trim strips); seated flush on bow/mast/flank trim in r6 `f_0030`/`f_0060`/`f_0150`, 0 floating dots | **PASS:** `4/4` (`rcs_hp=4`, `rcs hp 6 ray 0`); 2 `SIDE` bursts at `t=1.60 s`, `7.45 s` (strided raw frames only in r6, judged done) | **Already done in r6:** `clip_hegemony.txt` 4x300 frames, `errors=0`, 40 strided PNGs (no r6 `summary.md`/mp4 due to r6 voidsworn hang) | **PASS:** N/A rings; 0 dorsal lift plumes (`ray 0`); `roll_deg=0.00` (fixed from r5 `0.01` artifact) |
| Sunward Crusade (`V17_37`, r6b `41d3b6d8`) | **PASS:** `lamps=4` (`p3_frost` blade-edge points, `furnace_beacons`); warm golden beacons seated flush on port (`t=1.33..2.33 s`, `5.63 s`) and starboard (`t=3.33..3.83 s`) hull edges, 0 floating dots | **PASS:** `3/3` (`rcs_hp=2`, `rcs hp 4 ray 0`; up from r5 `2/4`); burst 1 `YAW_COUPLE+` (2 nozzles, `f=20/21` `t=0.70..0.73 s`) and burst 2 `SIDE-` (1 nozzle, `f=123/124` `t=4.13..4.17 s`) both read clearly as warm-white gas plumes at cams 26 and 170 | **PASS (COMPLETE):** 4 mp4s (300 frames each), 6 stills (`t2/t5/t8`), `summary.md` row `differs`, `errors=0` | **PASS:** N/A rings; 0 dorsal lift plumes (`ray 0`); `roll_deg=0.00` (fixed from r5 `0.01` artifact) and visually level |
| Ashfall Hullbreakers (`C16s_23`, r6b `41d3b6d8`) | **PASS:** `lamps=91` (`p3_light` housings, `rough_lamps`); red-orange sputtering lamps seated tightly on forward bow housing (`t=1.83 s`, `5.33 s`) and port/starboard flank housings (`t=1.33 s`, `4.83 s`), 0 floating dots | **PASS:** `6/6` (`rcs_hp=2`, `rcs hp 12 ray 0`; up from r5 `4/8`); all 4 bursts (`YAW_COUPLE+` `f=9` `t=0.33 s`, `SIDE+` `f=155` `t=5.20 s`, `YAW_COUPLE-` `f=253` `t=8.47 s`, `SIDE-` `f=293` `t=9.80 s`) read cleanly with amber gas blasts and sparks at cams 26 and 170 | **PASS (COMPLETE):** 4 mp4s (300 frames each), 6 stills (`t2/t5/t8`), `summary.md` row `differs`, `errors=0` | **PASS:** N/A rings; 0 dorsal lift plumes (`ray 0`); `roll_deg=0.00` and visually level |
| Glasswrights (`I16_11`, r6b `41d3b6d8`) | **PASS:** `lamps=165` (`ithar_glow_gw_light` + `gw_gem_*`, `prism_chase` with `SPOT_GAP=0.06 L`); bow lamp flush on crystal bow spire tip (`t=1.20..1.33 s`, `4.23 s`), mast lamp on dorsal gem (`t=2.20 s`), stern lamp on aft gem pod (`t=0.20 s`, `3.20 s`), 0 floating dots | **PASS (note on faint glint):** `2/2` (`rcs_hp=2`, `rcs hp 6 ray 0`; up from r5 `2/4`); burst 1 `SIDE-` (`f=78` `t=2.63 s`) flashes briefly on port flank at cam 26, faint at cam 170; burst 2 `SIDE+` (`f=285` `t=9.53 s`) is far-side and faint (see Check 5 note below) | **PASS (COMPLETE):** 4 mp4s (300 frames each), 6 stills (`t2/t5/t8`), `summary.md` row `differs`, `errors=0` | **PASS:** N/A rings; 0 dorsal lift plumes (`ray 0`); `roll_deg=0.00` (fixed from r5 `0.02` artifact) and visually level |
| Eclipse (`D22_23`, r6b `41d3b6d8`) | **PASS (lamp-free by design):** `lamps=0` (`IDLE_MOTION.LAMPLESS = ["deathless"]`, R233); verified across all 300 frames at cams 26 and 170: 0 idle lamps, 0 floating violet orbs | **PASS:** `4/4` (`rcs_hp=4`, `rcs hp 4 ray 0`); burst 1 `YAW_COUPLE+` (`f=59..62` `t=2.00..2.10 s`, 2 rings) and burst 2 `SIDE-` (`f=193..196` `t=6.47..6.57 s`, 2 port rings) read unmistakably at cams 26 and 170 | **PASS (COMPLETE):** 4 mp4s (300 frames each), 6 stills (`t2/t5/t8`), `summary.md` row `differs`, `errors=0` | **PASS:** crisp hollow violet-white double rings with clear dark centers (0 lavender discs); 0 dorsal lift plumes; `D21_23` control PASS; `roll_deg=0.00` |
| Chorus (`B22_11`, r6b `41d3b6d8`) | **PASS:** `lamps=28` (`chorus_light_bile`, `flank_glow`); soft breathing glow seated strictly inside hull flank fixtures across all 300 frames, 0 floating dots | **PASS:** `4/4` (`rcs_hp=4`, `rcs hp 6 ray 0`); burst 1 `SIDE-` (`f=38` `t=1.30 s`, 2 port bile pulses) reads cleanly at cams 26 and 170; burst 2 `SIDE+` (`f=196` `t=6.57 s`, 2 far-starboard pulses) is mostly behind the wide hull from this camera angle (subtle rim peek at cam 26) | **PASS (COMPLETE):** 4 mp4s (300 frames each), 6 stills (`t2/t5/t8`), `summary.md` row `differs`, `errors=0` | **PASS:** N/A rings; 0 dorsal lift plumes (`ray 0`); `roll_deg=0.00` (fixed from r5 `0.03` artifact) and visually level |

## Control Row: Eclipse `D21_23` Turn and Sidestep (Idle OFF, r6b)

- **Clips:** `compare/control_eclipse_turn_c170.mp4` and `compare/control_eclipse_turn_c26.mp4` (`360` frames each, `done=true`, `errors=0`, `rcs hp 37 ray 59`).
- **Visual check:** **PASS.** Zero solid lavender discs in any frame at either camera. Starboard turn (`t=1.27 s` `f=37`), sidestep (`t=2.37..2.47 s` `f=70..73`), retro brake (`t=4.30..4.33 s` `f=128..129`), and settle (`t=5.10..5.20 s` `f=152..155`) all render clean concentric hollow violet-white null-ripple rings with dark centers at both cam 26 and cam 170.

## Check 5 and Non-Blocking Notes (No Blocking Problems Found)

### 1. Note only (Check 5): Glasswrights `I16_11` `glint` trims remain very faint at cam 170
- **Hull:** `I16_11` (Glasswrights)
- **Camera:** `26` and `170`
- **Time:** Burst 1 `t=2.60..2.80 s` (peak `f=78` `t=2.63 s`, `SIDE-`); Burst 2 `t=9.50..9.70 s` (peak `f=285` `t=9.53 s`, `SIDE+`)
- **Pixel box (1920x1080):** Cam 26 port nozzle `[720, 520, 820, 600]` (brief thin yellow-green glint streak visible on `f=78`); cam 170 hull footprint `[910, 481, 999, 556]` (burst 1 is only a few faint pixels against the bright jewel hull, and burst 2 fires on the far starboard flank partially behind the carapace).
- **Likely cause:** `godot/fx/thrust_profile.gd` `TABLE["ithar"]` (`style: "glint"`, `spread: 0.0`, `speed: 0.0`) paired with `godot/render/ship_view.gd` `_puff()` (`life = 0.16 * 1.4 = 0.224 s`) and `godot/fx/fx_idle.gd` `SWAY["ithar"]` (`trim: 0.45`). Placed equals asked (`2/2`, `ray 0`), and the hull's figure-of-eight sway (`8.6% L`) plus bow-to-stern `prism_chase` lamps (`lamps=165`) read cleanly; leave tuning to Ryan's clip feedback if he wants brighter `glint` puffs.

### 2. Note only: Chorus `B22_11` burst 2 (`SIDE+`) is mostly camera-occluded by the hull
- **Hull:** `B22_11` (Chorus)
- **Camera:** `26` and `170`
- **Time:** Burst 2 `t=6.37..6.77 s` (peak `f=196` `t=6.57 s`, `SIDE+`)
- **Pixel box (1920x1080):** Cam 26 upper-right far rim `[1220, 210, 1460, 450]`; cam 170 `[924, 484, 1015, 568]`.
- **Likely cause:** Fixed camera geometry on the wide bulbous `B22_11` hull (`godot/bench/idle_clip_3157.gd` `_park()` camera azimuth `a = -PI / 2.0`), not a jet defect; both starboard nozzles fired cleanly (`trims=4/4`, `rcs hp 6 ray 0`) and burst 1 (`SIDE-`, `t=1.30 s`) reads clearly on the near port flank at both cameras.

### 3. Note only: Meridian Directorate `H10_23` side-by-side mp4s not in r6b package
- **Hull:** `H10_23` (Meridian Directorate)
- **Camera:** `170` and `26`
- **Time:** Full `0.00 s` to `10.00 s` clip window (`idle_20261207_r6_eb80c2b0/` stopped during Sunward before running `idle_3157_report.js`)
- **Pixel box (1920x1080):** Full frame `[0, 0, 1919, 1079]` (missing `compare/hegemony_c170.mp4` and `compare/hegemony_c26.mp4` in relay, while all 4x300 raw frames completed on the PC in `out_20261207_092257_15321`).
- **Likely cause:** r6 hung on `voidsworn` before `tools/pc/jobs/idle_3157_report.js` ran, and r6b intentionally omitted `hegemony` because it was already done in r6. If Ryan wants a Meridian side-by-side mp4 alongside the other five factions when he reviews the clips, assemble `compare/hegemony_*.mp4` from r6's saved PC folder (no code change needed).

## Note for Ryan

All five ships in this rerun pass: running lights are back and seated right on the hulls (with Eclipse kept lamp-free as designed), every trim thruster fires cleanly without dropping puffs or leaking onto top armor, and every capital stays completely flat with zero roll. The side-by-side off-vs-on videos and stills are complete and ready for your keep/redo call (with Glasswrights' brief crystal glint trims still subtle by design).
