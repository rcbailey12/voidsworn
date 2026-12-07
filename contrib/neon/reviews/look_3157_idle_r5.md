# Neon Look Review: Issue #3157 Ship Idle Motion (r4 + r5, bff44856 / 86016908)

**Verdict: FIX FIRST**

## Capture Status and r4 vs r5 PR Head Diff

- **Item:** Issue #3157 (ship idle motion, R474 redo), PR #3158 head `86016908` (branch `claude/project-thread-hrrhu9`).
- **Relays checked (read together as one fleet):**
  - **r4** (Meridian, Sunward, Hullbreakers, Glasswrights): `rcbailey12/voidsworn-relay`, branch `pc-out-3157r4`, commit `b2efed92646b9b87759f6ff3cb8f9eb6b93a2a06`, folder `idle_20261207_r4_bff44856/` (head `bff44856`). Timed out at `3600 s` during `deathless_off_c170` (`queue failed: True`, exit `124`), skipping `idle_3157_report.js`: all 16 clips for `hegemony`, `voidsworn`, `corsair`, and `ithar` finished `300` frames with `errors=0` in `clip.txt`, but there is **no `summary.md`, no `compare/*.mp4`, and no `compare/stills/*`**. Only every 30th raw PNG (`f_0000`..`f_0270`, 1 Hz) was relayed.
  - **r5** (Eclipse, Chorus, and Eclipse `D21_23` control): `rcbailey12/voidsworn-relay-2`, branch `pc-out-3157r5`, commit `df180f2c7e8d12c85b4729aca543bbfbe818b4c8`, folder `idle_20261207_r5_86016908/` (head `86016908`). **COMPLETE** (`queue failed: False`, `script_errors.txt` 0 bytes): `summary.md`, all 4 off-vs-on mp4s, all 4 on-only mp4s, all 12 beat stills, both 360-frame `control_eclipse_turn_c170/c26.mp4` clips, and 104 relayed raw PNGs are present.
- **Does anything that matters differ between `bff44856` (r4) and `86016908` (r5)?**
  - **In game/fx code: No.** `git diff bff44856..86016908 -- godot/` is empty (0 files changed). The only PR commit between them (`860169089`) edits `tools/pc/jobs/OPUS3157_IDLE.bat` (adds `JW_CONTINUE` and per-stage clip ceiling) plus an `origin/main` merge (balance sim report and PC queue/helper scripts). All sway, shader, lamp, and trim logic is identical across r4 and r5.
  - **In reviewable evidence: Yes.** Because r4 missed `JW_CONTINUE`, four factions lack mp4s and beat stills; their short `0.13` to `0.35 s` trim puffs fall between the 1.0 s relayed raw frames and could not be inspected in motion.

## Five r3 FIX FIRST Items (Fleet Summary and Per-Faction Table)

One line per r3 item across all six factions:
1. **r3 #1 Eclipse lavender disc RCS shader (`RCS_JET` kind 3):** **fixed** on `D22_23` (idle ON, cams 26/170, `t=2.00 s` `f_0059` and `t=6.47 s` `f_0193`, `4` trims, hollow double rings with clear centers) and on `D21_23` control (idle OFF, cams 26/170, `t=1.27/2.40/4.20/5.20 s`, 360 frames); N/A on the other 5 factions.
2. **r3 #2 Floating detached running lights (one-model rule):** **better visually / worse coverage (incomplete)**; zero floating orbs or stickers remain on any hull (`B22_11` `lamps=28` clean at cams 26/170 `t=0..10 s`; `C16s_23` `lamps=91` seated on hull housings in r4 `f_0000..f_0270`), but `H10_23`, `V17_37`, `I16_11`, and `D22_23` now report `lamps=0` (running lights vanished completely on 4 of 6 capitals).
3. **r3 #3 Dorsal `lift` trim jets through flat decks/carapace:** **fixed on dorsal plumes, worse on trim completeness**; `lift` trims removed and `_jets_hp_only` active (`D22_23` `hp 4 ray 0` clean at `t=8.57 s`; `B22_11` `hp 6 ray 0` clean at `t=10.00 s`; `H10_23` `hp 6 ray 0`), but `V17_37` (`trims=2/4`), `C16s_23` (`trims=4/8`), and `I16_11` (`trims=2/4`) now drop 50% of their lateral/yaw trims (and lack r4 mp4s to verify the remaining puffs in motion).
4. **r3 #4 Cam 170 readability (`H10_23` sway, `I16_11` glint trims):** **better on `H10_23` sway, unchanged/worse on `I16_11` trims**; `H10_23` sway rose from `1.23 (6.2% L)` to `1.748 (8.74% L)` (`heave 1.210`, ~15 to 22 px shift at cam 170 between `t=1.03 s` and `5.03 s`), while `I16_11` kept `1.560 (8.60% L)` with unchanged faint `glint` profile and dropped from `10` jets in r3 to `trims=2` and `lamps=0`.
5. **r3 #5 Clearance reach and per-axis logging:** **fixed** in code (`IDLE.reach()` rotated 3-axis box in `bff44856`, wired into `battle.gd` `_flight_half`; `roll_deg`, `pitch_deg`, `yaw_deg`, `heave`, `trims`, `lamps` logged in `clip.txt` and `summary.md`), with one minor measurement bug: `idle_clip_3157.gd` logs `0.01` to `0.03 deg` relative-Euler roll on four capitals despite `0.00 deg` world roll.

### Per-Faction Table (r4 `bff44856` + r5 `86016908`)

| Faction (Hull, Run) | r3 #1 Eclipse RCS discs | r3 #2 Floating lights / one-model | r3 #3 Dorsal lift jets / nozzles | r3 #4 Cam 170 readability | r3 #5 Clearance & per-axis log |
|---|---|---|---|---|---|
| Meridian (`H10_23`, r4) | N/A | **worse coverage** (`lamps=0`, lost mast/flank strobe; no floating dots at c26 `f_0000..f_0270`) | **fixed** (`jets=4, trims=4`, `rcs hp 6 ray 0`; no r4 mp4 for motion) | **better** on sway (`move 1.23 -> 1.748`, `8.74% L`, `heave 1.210`, ~22 px shift at c170 `f_0030` vs `f_0150`), **worse** on lights (`lamps=0`) | **fixed** (`roll=0.01` artifact, `pitch=0.83`, `yaw=1.44`, `heave=1.210`; no `summary.md` due to r4 timeout) |
| Sunward (`V17_37`, r4) | N/A | **better** visually, **worse** coverage (`lamps=0`; r3 armor sticker at c26 `t=5.00 s` gone, no beacons left) | **fixed** on dorsal plumes (`lift` removed), **worse** on count (`jets=4, trims=2`, `hp 2 ray 2`, 50% dropped; no r4 mp4) | **unchanged** on sway (`1.706`, `8.53% L`, `heave 1.554`), **worse** on cues (`trims=2, lamps=0`) | **fixed** (`roll=0.01` artifact, `pitch=1.64`, `yaw=0.61`, `heave=1.554`; no `summary.md`) |
| Hullbreakers (`C16s_23`, r4) | N/A | **fixed** (`lamps=91` seated on flank/bow housings at c26 `t=1.03/3.03/5.03/7.03 s`; no floating dots) | **fixed** on dorsal plumes (`lift` removed), **worse** on count (`jets=8, trims=4`, `hp 6 ray 6`, 50% dropped; no r4 mp4) | **unchanged** on sway (`1.882`, `10.38% L`, `heave 0.758`), fewer jets (`10 -> 4` trims) | **fixed** (`roll=0.00`, `pitch=1.06`, `yaw=2.69`, `heave=0.758`; no `summary.md`) |
| Glasswrights (`I16_11`, r4) | N/A | **better** visually, **worse** coverage (`lamps=0`; r3 bow orb at c26 `t=0.97 s` gone, no prism chase left) | **fixed** on dorsal plumes (`lift` removed), **worse** on count (`jets=4, trims=2`, `hp 4 ray 2`, 50% dropped; no r4 mp4) | **unchanged / worse** (`1.560`, `8.60% L`; `glint` profile unchanged, trims down `10 -> 2`, `lamps=0`) | **fixed** (`roll=0.02` artifact, `pitch=1.29`, `yaw=1.53`, `heave=0.771`; no `summary.md`) |
| Eclipse (`D22_23`, r5) | **fixed** (hollow rings at c26 `t=2.00 s` `f_0059` & `t=6.47 s` `f_0193`, c170 `t=6.43 s` `f_0192`; 0 discs) | **better** visually, **worse** coverage (`lamps=0`; r3 floating purple bullseyes at c26 `t=0.67/5.00/6.60 s` gone) | **fixed** (`jets=4, trims=4`, `rcs hp 4 ray 0`; dorsal discs at `t=8.57 s` gone across all 300 frames) | **better** (reads cleanly via hollow side rings + `2.317` / `6.69% L` sway, `heave 2.072`, without giant purple blobs) | **fixed** (`roll=0.00`, `pitch=0.44`, `yaw=0.37`, `heave=2.072`, `summary.md` COMPLETE) |
| Chorus (`B22_11`, r5) | N/A | **fixed** (`lamps=28` on `chorus_light_bile`; 300-frame scan confirms 0 floating dots at c26/c170) | **fixed** (`jets=4, trims=4`, `rcs hp 6 ray 0`; clean flank bile puffs at `t=1.30 s` `f_0038`, dorsal plume at `t=10.00 s` gone) | **better** (clean sway `1.419` / `7.83% L` + `1.2%` breath + flank puff visible at c170 `t=1.30 s` `[910, 493, 1014, 555]`) | **fixed** (`roll=0.03` artifact, `pitch=2.36`, `yaw=1.37`, `heave=1.072`, `summary.md` COMPLETE) |

## Control Row: Eclipse `D21_23` Turn and Sidestep (Idle OFF, r5)

| Clip | Status | Frames / Errors | RCS Source (`clip.txt`) | Visual Check (Cam 26 and Cam 170) |
|---|---|---|---|---|
| `control_eclipse_turn_c170.mp4` & `control_eclipse_turn_c26.mp4` (`D21_23`, idle OFF) | **PASS** | `360` / `0` (`done=true`) | `rcs hp 37 ray 59` | **Zero solid lavender discs** in all 360 frames at both cams. Starboard turn (`t=1.27 s` `f_0037`), sidestep (`t=2.40 s` `f_0071`), retro brake (`t=4.20 s` `f_0125` c26 / `t=4.37 s` `f_0130` c170), and settle (`t=5.20 s` `f_0155`) all render thin, concentric hollow violet-white null-ripple rings with clear dark centers. The shared `RCS_JET` kind-3 fix reads right in normal flight. |

## Chorus Idle Motion Check (Cams 170 and 26, r5)

- **One-model rule:** **PASS.** All idle motion on `B22_11` comes directly from the ship hull itself: swimming heave, drift, pitch, and yaw (`move=1.419`, `7.83% L`, `pitch=2.36 deg`, `yaw=1.37 deg`, `heave=1.072`), subtle `1.2%` body breath, and soft yellow-green bile trim puffs (`jets=4, trims=4`, `rcs hp 6 ray 0`) venting cleanly from the authored port flank pod at `t=1.30 s` (`f_0038`: cam 26 `[586, 420, 675, 625]`, subtly readable at cam 170 `[910, 493, 1014, 555]`).
- **Floating dots:** **None.** Every frame of `chorus_c26_on.mp4` and `chorus_c170_on.mp4` was scanned (specifically checking the r3 orb box `[560, 400, 720, 680]` and the dorsal carapace at `t=10.00 s` `f_0299`): only frames `f_0033`..`f_0041` (`t=1.13`..`1.40 s`, the flank trim puff) show green pixels outside the rim. The r3 floating starboard orb and dorsal carapace plume are completely gone; all `28` `chorus_light_bile` fixtures stay tightly on the hull.

## Lamps and Trims Audit (All Six Capitals)

| Hull | Faction | Run | `jets` (attempted) | `trims` (authored `hp_rcs`) | `rcs` log (`clip.txt` ON) | `lamps` | Flag |
|---|---|---|---|---|---|---|---|
| `H10_23` | Meridian Directorate | r4 | `4` | `4` | `hp 6 ray 0` | **`0`** | **`lamps=0`** |
| `V17_37` | Sunward Crusade | r4 | `4` | **`2`** (50% dropped) | `hp 2 ray 2` | **`0`** | **`lamps=0`, low trims** |
| `C16s_23` | Ashfall Hullbreakers | r4 | `8` | **`4`** (50% dropped) | `hp 6 ray 6` | `91` | **low trims (50% dropped)** |
| `I16_11` | Glasswrights | r4 | `4` | **`2`** (50% dropped) | `hp 4 ray 2` | **`0`** | **`lamps=0`, low trims** |
| `D22_23` | Eclipse | r5 | `4` | `4` | `hp 4 ray 0` | **`0`** | **`lamps=0`** (note: Eclipse kit sets `RUNNING_LIGHTS = None`) |
| `B22_11` | Chorus | r5 | `4` | `4` | `hp 6 ray 0` | `28` | clean |

- **Hulls with `lamps=0` (4 of 6):** `H10_23` (`0`), `V17_37` (`0`), `I16_11` (`0`), `D22_23` (`0`).
- **Hulls with low / dropped trims (3 of 6):** `V17_37` (`trims=2` of `4` jets, `hp 2 ray 2`), `I16_11` (`trims=2` of `4` jets, `hp 4 ray 2`), `C16s_23` (`trims=4` of `8` jets, `hp 6 ray 6`).

## RULEBOOK 7.5 Capital Zero-Roll Check

- **Result:** **PASS** (all six capitals stay visually level in roll at cam 26 and mathematically at `0.00 deg` world roll).
- In `godot/render/ship_view.gd` `_step_motion()` and `godot/fx/fx_idle.gd` `sway()`, `_sway_level = 1` forces `"roll": 0.0` for all six capital classes (`Battleship`, `Carrier`, `Tomb-ark`).
- **Why `clip.txt` / `summary.md` show `0.01` to `0.03 deg` roll:** `H10_23` (`0.01`), `V17_37` (`0.01`), `C16s_23` (`0.00`), `I16_11` (`0.02`), `D22_23` (`0.00`), `B22_11` (`0.03`). This is a measurement artifact in `godot/bench/idle_clip_3157.gd` `_park()` (lines 266-270): it decomposes the relative basis `start_xf.basis.inverse() * xf.basis` in `EULER_ORDER_YZX` where `start_xf` (at `t=4.0 s`) already has non-zero pitch, producing an artificial `~sin(pitch0) * sin(delta_yaw)` roll cross-term (`~0.03 deg` on `B22_11`). Measuring world roll directly from `xf.basis` against level gives `0.00 deg`.

## Problems Found

### 1. Blocking: Four of six capitals have `lamps=0` (no running lights)
- **Hull:** `H10_23` (Meridian), `V17_37` (Sunward), `I16_11` (Glasswrights), `D22_23` (Eclipse)
- **Camera:** `26` and `170`
- **Time:** Full `0.00 s` to `10.00 s` clip window (`f_0000`..`f_0270` in r4; `f_0000`..`f_0299` in r5)
- **Pixel box (1920x1080):** Ship hull footprints at cam 26 (`H10_23` `[640, 260, 1410, 910]`, `V17_37` `[650, 280, 1300, 910]`, `I16_11` `[670, 210, 1260, 720]`, `D22_23` `[610, 190, 1810, 1079]`) and cam 170 (`[875, 445, 1055, 645]`): zero idle running lights draw on any of these four ships.
- **Details:** Switching running lights to authored lamp fixtures fixed the floating-orb bug but left 4 of 6 factions completely dark (`lamps=0`), losing Meridian's `nav_strobe`, Sunward's `furnace_beacons`, Glasswrights' `prism_chase`, and Eclipse's `null_pulse`.
- **Likely cause:** `godot/fx/fx_idle.gd` `LAMP_MATERIALS` (line 184) and `lamp_points()` (lines 195-236), called from `godot/fx/fx_ship.gd` `_idle_refresh()` (line 392). `LAMP_MATERIALS` only checks `["p3_light", "chorus_light_bile"]` plus `lamp_*`/`*_body_light`/`part_kind=="lamp"` nodes. In the ship kits, Meridian uses `p3_hblue`/`p3_hlens`/`p3_hwin` (`tools/blender/kits/hegemony/stack.py:362-364`), Sunward uses `p3_window`/`p3_frost` (`tools/blender/kits/voidsworn/stack.py:418-421`), Glasswrights uses `ithar_glow_*` (`tools/blender/kits/ithar/stack.py:791`), and Eclipse explicitly sets `RUNNING_LIGHTS = None` with baked `CODE_glow` strips (`tools/blender/kits/eclipse/stack.py:495`). Decide whether Eclipse stays lamp-free by faction design and match the actual emissive fixture surfaces on Meridian, Sunward, and Glasswrights.

### 2. Blocking: Three of six capitals drop 50% of station-keeping trim jets (`trims=2/4` or `4/8`)
- **Hull:** `V17_37` (Sunward), `C16s_23` (Hullbreakers), `I16_11` (Glasswrights)
- **Camera:** `26` and `170`
- **Time:** Full `0.00 s` to `10.00 s` clip window (`clip.txt` ON counts: `V17_37` `jets=4, trims=2`; `C16s_23` `jets=8, trims=4`; `I16_11` `jets=4, trims=2`)
- **Pixel box (1920x1080):** Ship hull footprints at cam 26 (`V17_37` `[650, 280, 1300, 910]`, `C16s_23` `[610, 165, 1410, 810]`, `I16_11` `[670, 210, 1260, 720]`).
- **Details:** Every lateral `_side_puffs` or yaw `_couple_puffs` burst requests two nozzles (one fore at `+0.4 L`, one aft at `-0.4 L`). On `V17_37`, `C16s_23`, and `I16_11`, authored `hp_rcs` points exist on only one end of `core.x`, so half of every pair falls back to a surface ray (`rcs hp 2 ray 2`, `hp 6 ray 6`, `hp 4 ray 2`) and is discarded by `_jets_hp_only`. That reduces `V17_37` and `I16_11` to just 2 single asymmetric puffs in 10 s (instead of balanced pairs/couples) and cuts `C16s_23` in half.
- **Likely cause:** `godot/render/ship_view.gd` `_sway_trims()` (lines 3239-3262), `jet_aims()` (lines 2850-2862), `_jet_analysed_point()` (lines 2975-2980), and `_puff()` (lines 3061-3069) interacting with `godot/fx/fx_hull.gd` `jet()` (lines 355-363: `signf(p.x - core.x) != signf(near.x - core.x)` rejects authored `hp_rcs` on the other end of the hull). Either author fore+aft `hp_rcs` pairs on those hulls or allow idle `_jets_hp_only` to pick the nearest authored lateral `hp_rcs` on the requested side (or skip unbalanced couples).

### 3. Blocking (capture completeness): r4 timed out before producing mp4s, stills, or `summary.md` for four factions
- **Hull:** `H10_23` (Meridian), `V17_37` (Sunward), `C16s_23` (Hullbreakers), `I16_11` (Glasswrights)
- **Camera:** `170` and `26`
- **Time:** `0.00 s` to `10.00 s` (only every 30th frame `f_0000`..`f_0270` relayed; zero mp4s or beat stills)
- **Pixel box (1920x1080):** Full frame `[0, 0, 1919, 1079]` (missing `compare/*_c170.mp4`, `compare/*_c26.mp4`, `compare/stills/*`, `summary.md`).
- **Details:** Because trim puffs last only `0.13` to `0.35 s` (`4` to `10` frames), 1 Hz strided frames cannot visually verify lateral trim puffs or `C16s_23`'s lamp sputter in motion, and Ryan has no off-vs-on videos for 4 of the 6 factions.
- **Likely cause:** `tools/pc/jobs/OPUS3157_IDLE.bat` at r4 head `bff44856` omitted `JW_CONTINUE` before the watchdog. Already fixed at `86016908`; rerun the four missing factions (`hegemony+voidsworn+corsair+ithar`) as staged jobs after fixing Problems 1 and 2.

### 4. Non-blocking: `I16_11` faint `glint` trims unchanged, and `idle_clip_3157.gd` `0.01` to `0.03 deg` relative-Euler roll readout
- **Hull:** `I16_11` (Glasswrights) for `glint` trims; `H10_23` (`0.01`), `V17_37` (`0.01`), `I16_11` (`0.02`), `B22_11` (`0.03`) for `roll_deg` readout.
- **Camera:** `170` and `26`
- **Time:** `0.00 s` to `10.00 s`
- **Pixel box (1920x1080):** `I16_11` footprint at cam 170 `[910, 465, 1020, 560]`; `clip.txt` / `summary.md` telemetry column.
- **Likely cause:** `godot/fx/thrust_profile.gd` `TABLE["ithar"]` (`style: "glint"`, unchanged since r3) and `godot/bench/idle_clip_3157.gd` `_park()` (lines 266-272: `rel = start_xf.basis.orthonormalized().inverse() * xf.basis.orthonormalized()` mixes starting pitch with yaw change into `e.x`; measure world roll from `xf.basis` against level instead).

## Note for Ryan

Eclipse and Chorus now look clean: Eclipse's thruster rings are crisp hollow circles (both idle and during turns), Chorus has zero floating dots, and every capital stays completely flat with zero roll. We still need one more fix before handing you the full fleet clips because four ships lost their running lights (`lamps=0`), three ships dropped half their trim puffs, and the first four factions timed out before saving their side-by-side videos.
