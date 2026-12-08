# Neon Look Review: Issue #3157 Ship Idle Motion (r1, b6e2c0da)

**Verdict: FIX FIRST**

## Capture Status: INCOMPLETE

- **Item:** Issue #3157 (ship idle motion, R474 redo), PR #3158 head `b6e2c0da` (branch `claude/project-thread-hrrhu9`).
- **Relay checked:** `rcbailey12/voidsworn-relay`, branch `pc-out-3157r1`, commit `d3cba511e860543d519326258047f97c66c0e22f`, folder `idle_20261206_r1_b6e2c0da/`.
- **Completeness:** **INCOMPLETE.** `summary.md` is missing and no visual evidence was produced.
  - `README_pc.md` reports: `Expected files: summary.md. Missing: summary.md. Pictures 0, md files 0.` and `queue failed: True`.
  - The relay folder contains only 8 harness text logs (`README_pc.md`, `done.txt`, `preflight.txt`, `real_options_after.txt`, `real_options_before.txt`, `relay_branch.txt`, `slot.txt`, `status.txt`). There is no `summary.md`, no `clip.txt`, no `clips/` frames, and no `compare/` mp4s or stills.
  - `status.txt` (lines 20 to 39) shows `OPUS3157_IDLE.bat` failed during `slot checkout new` (`ships copy`) at `2026-12-07T02:35:07.258Z` before Godot ever launched: `Seed-SlotShipPayloads` at `tools/pc/jobs/slot_payloads.ps1:372` (`tools_live\e0e68b58dcc1\pc\jobs\slot_payloads.ps1:372`) threw an unhandled `IOException` because `C:\Users\rcbai\Downloads\voidsworn_test\slots\shared_payloads\.lock` was held by another process. `idle_clip_3157.gd` and `idle_3157_report.js` never ran.
  - Because zero frames, stills, or clips exist for any hull at camera 170 or camera 26, no visual pass can be given.

## Per-Hull Summary (Off vs On)

| Hull | Faction | Reads at 170 | One-model | Roll within 7.5 | Note |
|---|---|---|---|---|---|
| `H10_23` | Meridian Directorate (`hegemony`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code (`fx_idle.gd` `SWAY`) applies non-zero capital roll (`2.0 deg` base; `0.90 deg` at `CAPITAL_K=0.45`, up to `1.27 deg` at `L=20`) in violation of RULEBOOK 7.5. |
| `V17_37` | Sunward Crusade (`voidsworn`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code applies non-zero capital roll (`2.6 deg` base; `1.17 deg` at `0.45`, up to `1.65 deg` at `L=20`) in violation of RULEBOOK 7.5. |
| `C16s_23` | Ashfall Hullbreakers (`corsair`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code applies rough capital roll (`3.2 deg` base, `rough=0.6`, up to `1.79 deg` at `0.45` and `2.76 deg` at `L=18`) in violation of RULEBOOK 7.5; cloud headless `move_share` also reached `11.9%`. |
| `I16_11` | Glasswrights (`ithar`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code applies non-zero capital roll (`3.6 deg` base; `1.62 deg` at `0.45`, up to `2.48 deg` at `L=18.2`) in violation of RULEBOOK 7.5. |
| `D22_23` | Eclipse (`deathless`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code applies non-zero capital roll (`0.8 deg` base; `0.36 deg` at `L>=26`) in violation of RULEBOOK 7.5. |
| `B22_11` | Chorus (`chorus`) | no | no | no | Capture INCOMPLETE (0 frames/clips, no `summary.md`). Code applies non-zero capital roll (`2.8 deg` base, `rough=0.15`, up to `1.34 deg` at `0.45` and `2.06 deg` at `L=18`) plus `1.2%` hull breath in violation of RULEBOOK 7.5. |

## RULEBOOK 7.5 Check (Quoted Limits vs Measured Numbers)

- **RULEBOOK 7.5 (`.claude/rules/godot-battle.md:132-135`):**
  > "7.5 **Bank only while flying a curved leg.** Frigates and destroyers bank 6 to 14 degrees, cruisers 4 to 6, and capitals stay level (R554). Gentle bends are flown as one curve with no stop at the corner, the thrusters pushing the stern round, over the same hexes with the same end facing and result; sharp reversals still pivot (R554, Ryan Dec 6 2026). A pivot, slide or straight run does not bank. Reduce motion removes bank and nod."
- **Measured numbers from `summary.md`:** **Missing (INCOMPLETE).** `summary.md` was never generated because the PC job crashed during slot ship payload seeding before Godot started.
- **Reference numbers from PR #3158 (cloud headless 20 s run on placeholder blocks at `e4accf98`, plus `SWAY` parameters on `b6e2c0da`):**
  - `H10_23` (Meridian): off `0.49` move, `0.00 deg`, `4` jets; on `1.50 (7.5% L)` move, `2.42 deg` total turn, `12` jets. `SWAY` roll `2.0 deg`, pitch `0.8 deg`, heave `2.2% L`.
  - `V17_37` (Sunward): off `0.49` move, `0.00 deg`, `4` jets; on `1.70 (8.5% L)` move, `2.17 deg` total turn, `10` jets. `SWAY` roll `2.6 deg`, pitch `1.3 deg`, heave `3.0% L`.
  - `C16s_23` (Hullbreakers): off `0.49` move, `0.00 deg`, `4` jets; on `2.15 (11.9% L)` move, `4.79 deg` total turn, `18` jets. `SWAY` roll `3.2 deg` (`rough 0.6`), pitch `1.4 deg`, heave `3.0% L`.
  - `I16_11` (Glasswrights): off `0.49` move, `0.00 deg`, `4` jets; on `1.62 (8.9% L)` move, `3.73 deg` total turn, `18` jets. `SWAY` roll `3.6 deg`, pitch `1.0 deg`, heave `3.5% L`.
  - `D22_23` (Eclipse): off `0.49` move, `0.00 deg`, `4` jets; on `2.31 (6.7% L)` move, `1.28 deg` total turn, `10` jets. `SWAY` roll `0.8 deg`, pitch `0.5 deg`, heave `3.0% L`.
  - `B22_11` (Chorus): off `0.49` move, `0.00 deg`, `4` jets; on `1.75 (9.7% L)` move, `3.48 deg` total turn, `12` jets. `SWAY` roll `2.8 deg` (`rough 0.15`), pitch `1.8 deg`, heave `3.5% L`, breath `1.2%`.
- **Note on `SIZE_BIG` scaling:** `fx_idle.gd` `sway()` computes `big = clampf((length - 8.0) / (26.0 - 8.0), 0.0, 1.0)` and `ang_k = lerpf(1.0, 0.45, big)`. Because five of the six capitals have `L` around `18..20` (only `D22_23` exceeds `26`), those five receive `ang_k = 0.63..0.69` rather than `0.45`, making their roll larger than the PR body's "about 1 to 2 degrees" note (`C16s_23` up to `2.76 deg` roll, `I16_11` up to `2.48 deg` roll).

## Problems Found

### 1. Blocking: PC clip capture failed before Godot started (0 frames, 0 clips, missing `summary.md`)
- **Hull:** All 6 (`H10_23`, `V17_37`, `C16s_23`, `I16_11`, `D22_23`, `B22_11`)
- **Camera:** `170` and `26`
- **Time:** N/A (job aborted before frame 0, `t = 0.00 s` never captured)
- **Pixel box:** N/A (0 images in relay `idle_20261206_r1_b6e2c0da/`)
- **Details:** `OPUS3157_IDLE.bat` failed during `slot checkout new` (`ships copy`) with `IOException` opening `C:\Users\rcbai\Downloads\voidsworn_test\slots\shared_payloads\.lock` while another process held the lock (`status.txt:24-39`). Neither `idle_clip_3157.gd` nor `idle_3157_report.js` executed, so none of the four visual checks (cam 170 readability, one-model visual attachment of jets and running lights on real hulls, measured PC numbers in `summary.md`, or cam 26 clipping/jitter/shimmer) could be checked.
- **Likely cause:** `tools/pc/jobs/slot_payloads.ps1` function `Seed-SlotShipPayloads` (line 372) calls `[IO.File]::Open((Assert-PayloadPath $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None')` without the `try / catch [IO.IOException]` guard (or retry/wait loop) that `Seed-SlotImports` (lines 348 to 349) has right above it. Re-queuing `OPUS3157_IDLE.bat` after guarding/retrying the `.lock` open (or when no other slot touches `shared_payloads\.lock`) is required to obtain real clips.

### 2. Blocking (pending Ryan's pick on RULEBOOK 7.5): Capitals roll at rest and exceed the PR's stated `CAPITAL_K` scaling
- **Hull:** All 6 (`H10_23`, `V17_37`, `C16s_23`, `I16_11`, `D22_23`, `B22_11`), largest on `C16s_23` and `I16_11`
- **Camera:** `170` and `26` (code audit; visual clips missing)
- **Time:** Continuous at rest (`t = 0.00 s` to `10.00 s` after the 3 s fade-in)
- **Pixel box:** N/A (0 images in relay)
- **Details:** RULEBOOK 7.5 states "Bank only while flying a curved leg... capitals stay level (R554)... A pivot, slide or straight run does not bank." PR #3158 rolls every capital continuously while parked at rest, and because `SIZE_BIG = 26.0` is longer than five of the six capitals (`L ~ 18..20`), those five capitals get `ang_k ~ 0.63..0.69` instead of `CAPITAL_K = 0.45` (putting peak roll up to `2.76 deg` on `C16s_23` and `2.48 deg` on `I16_11`). PR #3158 already notes this as Open Question #1 for Ryan (keep idle roll vs drift and yaw only).
- **Likely cause:** `godot/fx/fx_idle.gd` `SWAY` table, `SIZE_BIG` / `CAPITAL_K` constants, and `sway()`, applied to `hull.transform` via `Basis(Vector3.RIGHT, bank + float(sw["roll"]) * m)` in `godot/render/ship_view.gd` `_step_motion()`.

### 3. Unverified visual risk (must be checked once r2 clips land): Running lights as lifted 10 px code billboard sprites and missing per-axis metrics in `summary.md`
- **Hull:** All 6 (`H10_23`, `V17_37`, `C16s_23`, `I16_11`, `D22_23`, `B22_11`)
- **Camera:** `170` and `26`
- **Time:** Full `0.00 s` to `10.00 s` clip window once captured
- **Pixel box:** N/A (0 images in relay)
- **Details:**
  1. In code, `_dmg_root` attaches to `_ref_mi` under `hull` (`godot/fx/fx_ship.gd` `_attach()` and `setup()`) and `_puffs_step()` updates RCS jets from `_jet_motion()` every frame (`godot/render/ship_view.gd`), so lights and jets share the hull transform without frame lag. However, running lights remain code-drawn billboard quads lifted `normal * s1 * 0.2` off raycast plating hits with a `10 px` screen-size floor (`godot/fx/fx_shaders.gd` `IDLE_MOTION` vertex shader) and a `2.6x..3.0x` Layer 1 halo (`godot/fx/fx_idle.gd` `rows()` and `build()`). On real V2 hulls with thin masts, spires, or recessed flanks, they must be inspected at cam 170 and cam 26 to verify they do not look like floating detached dots (and PR #3158 Open Question #2 flags them against RULEBOOK 6.9a).
  2. `godot/bench/idle_clip_3157.gd` `_park()` logs only combined `move` and quaternion `turn_deg`, not separate `roll_deg`, `pitch_deg`, `yaw_deg`, and `heave`. Adding per-axis maxes to the `IDLE3157` log line and `tools/pc/jobs/idle_3157_report.js` would let `summary.md` directly prove RULEBOOK 7.5 roll/pitch/heave numbers on the r2 run.
- **Likely cause:** `godot/fx/fx_idle.gd` `_light_spot()`, `rows()`, `build()`; `godot/fx/fx_shaders.gd` `IDLE_MOTION`; `godot/bench/idle_clip_3157.gd` `_park()`; `tools/pc/jobs/idle_3157_report.js`.

## Note for Ryan

The PC clip run crashed during checkout on a shared file lock before Godot ever opened, so zero pictures or videos came back to review. Once the lock retry is fixed and the clips re-run, we can judge all six ships and get your call on whether parked capitals should gently roll or stay completely level.
