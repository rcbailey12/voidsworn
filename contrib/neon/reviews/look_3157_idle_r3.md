# Neon Look Review: Issue #3157 Ship Idle Motion (r3, 980654cb)

**Verdict: FIX FIRST**

## Capture Status: COMPLETE

- **Item:** Issue #3157 (ship idle motion, R474 redo), PR #3158 head `980654cb` (branch `claude/project-thread-hrrhu9`).
- **Relay checked:** `rcbailey12/voidsworn-relay`, branch `pc-out-3157r3`, commit `0ab6e3ef54480e0eff44be6ce4d65e8ce9d49bdd`, folder `idle_20261207_r3_980654cb/`.
- **Completeness:** **COMPLETE.** All 24 clips (6 hulls x off/on x cams 170 and 26) rendered cleanly at 300 frames each (`10.0 s` at `30 fps`, `1920x1080`) with `0` frame errors and `0` script errors (`script_errors.txt` is 0 bytes).
  - `README_pc.md`: `Expected files: summary.md. Missing: none. Pictures 240, md files 1. queue failed: False.`
  - `summary.md`: `Verdict: COMPLETE`. All 12 side-by-side off-vs-on mp4s (`compare/*_c170.mp4`, `compare/*_c26.mp4`), all 12 on-only mp4s (`compare/*_c170_on.mp4`, `compare/*_c26_on.mp4`), all 36 beat stills (`compare/stills/*_t2/t5/t8.jpg`), and all 240 relayed raw clip PNGs (every 30th frame `f_0000`..`f_0270`) are present.

## Per-Hull Summary (Off vs On)

| Hull | Faction | Reads at 170 | One-model | Roll within 7.5 | Note |
|---|---|---|---|---|---|
| `H10_23` | Meridian Directorate (`hegemony`) | no | yes | yes | Zero roll confirmed (`0.00 deg`). Clean flank jet (`t=1.63 s`) and tight mast/flank strobes at cam 26, with no floating dots. Too subtle at cam 170 (`move 1.23`, `6.2% L`, ~7 to 9 px shift; only 4 brief `0.13 s` jets, two hidden under the belly on `lift(+)`; mast strobe is a ~3 px speck). |
| `V17_37` | Sunward Crusade (`voidsworn`) | yes | no | yes | Zero roll confirmed (`0.00 deg`). Heavy drift (`1.71`, `8.5% L`) and side/couple puffs read well at cam 170. Fails one-model at cam 26: dorsal `lift(-)` jets (`t=5.73 s`) shoot straight up out of the smooth bow ridge and stern chimneys with no nozzles (`rcs hp 3 ray 5`), and amber beacons look like fixtureless glow stickers on flat armor (`t=2.17 s`, `5.00 s`). |
| `C16s_23` | Ashfall Hullbreakers (`corsair`) | yes | no | yes | Zero roll confirmed (`0.00 deg`). Drift (`1.88`, `10.4% L`, upper edge of station keeping) and orange trim jets read clearly at cam 170. Fails one-model at cam 26: dorsal `lift(-)` jets (`t=1.63 s`) shoot bright flames straight up out of the flat armored top deck right beside both twin turrets (`rcs hp 6 ray 8`, no nozzles). |
| `I16_11` | Glasswrights (`ithar`) | yes | no | yes | Zero roll confirmed (`0.00 deg`). Figure-of-eight float (`1.56`, `8.6% L`) reads against the hex grid at cam 170, though the 10 `glint` jets nearly vanish against the bright glass hull. Minor one-model issue: `rcs hp 4 ray 10` surface-ray fallback, and the `bow` running light (`t=0.97 s`) sits as a fuzzy pale orb slightly protruding off the needle spire tip. |
| `D22_23` | Eclipse (`deathless`) | yes | no | yes | Zero roll confirmed (`0.00 deg`). Reads at cam 170 for the wrong reason: a shader bug (`spow` clamping negative values in `RCS_JET` kind 3) turns every null-ripple trim jet into a giant solid lavender disc (~250 to 370 px wide at cam 26, visible as huge purple blobs even at cam 170), and the `3.12`-unit `null_pulse` billboard rings float off both flanks into empty space. |
| `B22_11` | Chorus (`chorus`) | yes | no | yes | Zero roll confirmed (`0.00 deg`). Heave/drift/pitch (`1.42`, `7.8% L`) plus `1.2%` breath reads at cam 170. Fails one-model: a green `flank_glow` billboard orb floats visibly in empty space off the starboard side beside the forward pod (`t=1.27 s`, `5.00 s`, `6.03 s`, `10.00 s`), and a dorsal `lift(-)` green plume erupts straight up out of the top carapace next to the dorsal turret (`t=10.00 s`, `rcs hp 8 ray 2`). |

## RULEBOOK 7.5 Check (r1 vs r3)

- **RULEBOOK 7.5 (`.claude/rules/godot-battle.md:132-135`):**
  > "7.5 **Bank only while flying a curved leg.** Frigates and destroyers bank 6 to 14 degrees, cruisers 4 to 6, and capitals stay level (R554). Gentle bends are flown as one curve with no stop at the corner, the thrusters pushing the stern round, over the same hexes with the same end facing and result; sharp reversals still pivot (R554, Ryan Dec 6 2026). A pivot, slide or straight run does not bank. Reduce motion removes bank and nod."
- **Capital roll fix verified (r1 vs r3):**
  - In **r1** (`b6e2c0da`, PR #3168), the PC run failed (`INCOMPLETE`, 0 frames) and the code + cloud headless 20 s numbers (`e4accf98`) gave capitals non-zero roll of `0.36` to `2.76 deg` (`0.9` to `2.8 deg` on the five `L ~ 18..20` hulls; combined `turn_deg` `1.28` to `4.79 deg`).
  - In **r3** (`980654cb`), `godot/render/ship_view.gd` `_step_motion()` sets `_sway_level = 1` for `cls in ALT_BAND.PLANE or cls == "Carrier"` (covering `Battleship`, `Carrier`, and `Tomb-ark`) and passes `level = true` to `godot/fx/fx_idle.gd` `sway()`, which returns `"roll": 0.0`. Visual inspection at cam 26 confirms all six capitals stay completely level in roll, and every `summary.md` `turn_deg` matches the zero-roll pitch+yaw span to `0.01 deg`.
  - Note: `idle_clip_3157.gd` and `summary.md` still log combined `turn_deg` and 3D `move` rather than separate `roll_deg`, `pitch_deg`, `yaw_deg`, and `heave`. The table below quotes `summary.md` verbatim alongside the exact r1 vs r3 roll, pitch, yaw, and heave breakdown for the 10 s clip window (`t = 4.0..14.0 s`, `BOB_SEED = 3.0`, actual `L` from `clip.txt`).

| Hull | L | r1 cloud `turn_deg` (r1 peak roll) | r3 `summary.md` off (move, turn, jets) | r3 `summary.md` on (move, %L, turn, jets) | r3 roll | r3 pitch peak (10 s span) | r3 sway heave peak (total Y span w/ bob) |
|---|---|---|---|---|---|---|---|
| `H10_23` | `20.00` | `2.42 deg` (`0.90..1.27 deg`) | `0.46, 0.00 deg, 2` | `1.23 (6.2%), 1.44 deg, 4` | `0.00 deg` | `0.51 deg` (`1.01 deg`) | `0.44` / `2.2% L` (`1.15`) |
| `V17_37` | `20.00` | `2.17 deg` (`1.17..1.65 deg`) | `0.46, 0.00 deg, 2` | `1.71 (8.5%), 1.67 deg, 6` | `0.00 deg` | `0.82 deg` (`1.64 deg`) | `0.60` / `3.0% L` (`1.55`) |
| `C16s_23` | `18.13` | `4.79 deg` (`1.79..2.76 deg`) | `0.46, 0.00 deg, 2` | `1.88 (10.4%), 2.69 deg, 10` | `0.00 deg` | `0.97 deg` (`1.93 deg`) | `0.61` / `3.4% L` (`0.94`) |
| `I16_11` | `18.13` | `3.73 deg` (`1.62..2.49 deg`) | `0.46, 0.00 deg, 2` | `1.56 (8.6%), 1.53 deg, 10` | `0.00 deg` | `0.69 deg` (`1.29 deg`) | `0.63` / `3.5% L` (`1.09`) |
| `D22_23` | `34.64` | `1.28 deg` (`0.36 deg`) | `0.46, 0.00 deg, 2` | `2.32 (6.7%), 0.57 deg, 8` | `0.00 deg` | `0.22 deg` (`0.45 deg`) | `1.04` / `3.0% L` (`2.07`) |
| `B22_11` | `18.13` | `3.48 deg` (`1.34..2.06 deg`) | `0.46, 0.00 deg, 2` | `1.42 (7.8%), 2.50 deg, 6` | `0.00 deg` | `1.24 deg` (`2.49 deg`) | `0.65` / `3.6% L` (`1.30`) |

## Cam 26 Stability Check

- No hull jitter, specular shimmer, mesh clipping, or lights sliding across hull plating were observed at cam 26 on any of the six ships. Running lights (`_dmg_root` parented to `_ref_mi` in `fx_ship.gd`) and RCS trim jets (`_puffs_step` updating `global_position` from `_jet_motion()` every frame in `ship_view.gd`) stay locked to the swaying hull transform.
- What breaks at cam 26 is the one-model attachment and visual fidelity of the Eclipse RCS shader, the floating billboard running lights, and the nozzle-less dorsal `lift` jets detailed below.

## Problems Found

### 1. Blocking: Eclipse `D22_23` RCS trim jets draw as giant solid lavender discs instead of thin hollow rings
- **Hull:** `D22_23` (Eclipse)
- **Camera:** `26` and `170`
- **Time:** `t = 0.67 s` (`f_0019` / `f_0020`), `t = 2.10 s` (`f_0062`), `t = 6.60 s` (`f_0197`), `t = 8.57 s` (`f_0256`)
- **Pixel box (1920x1080):**
  - Cam 26 `f_0197` (`t = 6.60 s`, side pair): aft disc `[560, 250, 759, 539]`, fore disc `[630, 400, 999, 789]` (up to ~370 px wide)
  - Cam 26 `f_0256` (`t = 8.57 s`, dorsal lift pair): aft disc `[618, 186, 859, 339]`, fore disc `[980, 410, 1245, 599]`
  - Cam 170 `f_0020` (`t = 0.67 s`): bow disc `[940, 510, 1039, 609]`
  - Cam 170 `f_0197` (`t = 6.60 s`): flank discs `[900, 494, 1011, 579]`
- **Details:** Every time `D22_23` fires an idle trim burst (8 jets in 10 s), two huge filled circular pale-lavender discs expand over the hull, reading like translucent soap bubbles rather than precision null ripples. Because `D22_23` is `L = 34.64`, `w_tip` reaches ~2.6 world units and `rad` grows to ~4.9 world units (almost 10 world units diameter, a third of the ship's length), dominating both cam 26 and cam 170.
- **Likely cause:** `godot/fx/fx_shaders.gd` `RCS_JET` (`kind == 3`, lines 1723 to 1724) computes `exp(-spow((r - 0.78) / 0.08, 2.0))` and `exp(-spow((r - 0.56) / 0.05, 2.0))`, where `spow(b, e)` (line 29) is `pow(max(b, 0.0), e)`. For every pixel inside the ring (`r < 0.78`), `(r - 0.78)` is negative, clamps to `0.0`, and evaluates to `exp(0) = 1.0`, filling the entire circle solid instead of drawing thin rings (`d * d` should be used instead of `spow(d, 2.0)`). Amplified on PR #3158 by raising idle `jet_len` from `0.55x` to `0.8x` in `godot/render/ship_view.gd` `_puff()` (line 3068) and firing 8 idle bursts in 10 s via `_sway_trims()`.

### 2. Blocking: Floating detached running-light billboards (one-model violation)
- **Hull:** `B22_11` (Chorus), `D22_23` (Eclipse); milder on `V17_37` (Sunward) and `I16_11` (Glasswrights)
- **Camera:** `26` (and visible as protruding edge dots on `D22_23` and `B22_11` at cam `170`)
- **Time & Pixel box (1920x1080):**
  - `B22_11` cam 26: `t = 1.27 s` (`f_0037`) `[584, 452, 661, 657]`, `t = 5.00 s` (`chorus_c26_t5.jpg`), `t = 6.03 s` (`f_0180`) `[694, 542, 735, 603]`, `t = 10.00 s` (`f_0299`) `[642, 534, 683, 595]`: glowing green veined orb floating visibly in dark empty space outside the starboard flank rim beside the forward pod.
  - `D22_23` cam 26: `t = 0.67 s` (`f_0019`) port ring `[970, 440, 1093, 559]`, stbd ring `[800, 500, 929, 633]`; `t = 5.00 s` (`deathless_c26_t5.jpg`); `t = 6.60 s` (`f_0197`) port ring `[950, 368, 1055, 479]`: two flat purple bullseye rings sticking out into empty space off both flanks of the central spine.
  - `V17_37` cam 26: `t = 2.17 s` (`f_0064`) `[808, 542, 849, 577]` (and `t = 4.13 s` `f_0123`, `t = 5.00 s` `voidsworn_c26_t5.jpg`): soft orange circular billboard hovering over featureless dark armor plating with no lamp housing.
  - `I16_11` cam 26: `t = 0.97 s` (`f_0028`) `[1180, 600, 1260, 683]`: fuzzy pale cyan orb protruding off the sharp bow needle tip.
- **Details:** Placing camera-facing billboard sprites by bounding-box side/extremity rays and lifting them outward along `normal * s1 * 0.2` with a `3.0x` Layer 1 halo (`3.12` world units on `D22_23`, `1.74` world units on `B22_11`) causes running lights on curved or recessed hulls to float visibly off the silhouette or read as pasted-on dots rather than parts of the hull model.
- **Likely cause:** `godot/fx/fx_idle.gd` `_light_spot()`, `rows()` (`pos = sp[j]["p"] + normal * s1 * 0.2`), and `build()` (Layer 1 halo `s0 * 2.6, s1 * 3.0`), plus `godot/fx/fx_shaders.gd` `IDLE_MOTION` camera-facing billboard expansion.

### 3. Blocking: Dorsal `lift` trim jets fire straight up out of flat decks, turrets, and carapace with no nozzles
- **Hull:** `C16s_23` (Ashfall Hullbreakers), `V17_37` (Sunward Crusade), `B22_11` (Chorus), `D22_23` (Eclipse)
- **Camera:** `26` (also visible at cam `170` on `C16s_23` `f_0049`)
- **Time & Pixel box (1920x1080):**
  - `C16s_23` cam 26 `t = 1.63 s` (`f_0048`): aft flame cone shooting straight up out of the armored deck behind the aft turret `[750, 83, 859, 209]`; fore flame cone shooting straight up out of the deck right beside the forward twin turret `[1050, 370, 1166, 489]`.
  - `V17_37` cam 26 `t = 5.73 s` (`f_0171`): aft white plume erupting up out of the stern cathedral chimneys `[720, 140, 827, 329]`; fore plume erupting straight up out of the smooth bow dorsal ridge `[1041, 513, 1169, 686]`.
  - `B22_11` cam 26 `t = 10.00 s` (`f_0299`): vertical green plume erupting straight up out of the dorsal carapace next to the top turret `[1100, 134, 1191, 271]`.
  - `D22_23` cam 26 `t = 8.57 s` (`f_0256`): dorsal discs on the upper spine `[618, 186, 859, 339]` and `[980, 410, 1245, 599]`.
- **Details:** `clip.txt` logs `[attach] hp_rcs on <hull>: no authored point fits this request; using the surface ray` for all six capitals (`H10_23` `hp 2 ray 4`, `V17_37` `hp 3 ray 5`, `C16s_23` `hp 6 ray 8`, `I16_11` `hp 4 ray 10`, `D22_23` `hp 6 ray 2`, `B22_11` `hp 8 ray 2`). Because the hulls lack dorsal/ventral authored `hp_rcs` nozzles, calling `_jets("lift", ...)` during station keeping falls back to vertical rays hitting random top decks and superstructures, making jets look like hull leaks or deck fires rather than thruster nozzles.
- **Likely cause:** `godot/render/ship_view.gd` `_sway_trims()` (line 1045 of PR diff: axis `1` calls `_jets("lift", signf(now), k)`) combined with `godot/fx/fx_hull.gd` `jet()` falling back to `surface(through, out)` when no authored `hp_rcs` point faces `+y` or `-y`. Restricting idle station-keeping trims to lateral `side` and `couple` jets (or authored `hp_rcs` points only, skipping ray fallbacks for dorsal/ventral idle trims) would eliminate deck-erupting jets.

### 4. Tuning: Meridian `H10_23` barely reads at cam 170, and Glasswrights `I16_11` trim glints are nearly invisible
- **Hull:** `H10_23` (Meridian Directorate), `I16_11` (Glasswrights)
- **Camera:** `170` (and `26` for `I16_11` glints)
- **Time:** Full `0.00 s` to `10.00 s` clip window (`H10_23` side jet at `t = 1.63 s` `f_0048` `[584, 330, 653, 409]`, mast strobe at `t = 4.60 s` `f_0137` `[930, 420, 1077, 489]`; `I16_11` side glint at `t = 9.60 s` `f_0287`)
- **Pixel box (1920x1080):** `H10_23` ship footprint at cam 170 sits near `[885, 455, 1035, 625]`; max excursion is only ~7 to 9 px over 10 s.
- **Details:** `H10_23` has the smallest drift (`1.23`, `6.2% L`), only 4 jets in 10 s (each lasting only `0.13 s` = 4 frames due to `thrust_profile.gd` `life: 0.6`, and two of the four fire downward underneath the hull), so OFF vs ON at cam 170 is very hard to spot. On `I16_11`, the hull sway reads against the hex grid, but its `glint` RCS trim jets (`life = 0.16 * 1.4 = 0.22 s`) are so faint against the colorful stained-glass plating that none of the 10 fired jets read at cam 170.
- **Likely cause:** `godot/fx/fx_idle.gd` `SWAY["hegemony"]` (`drift: 0.035`, `trim: 0.55`) and `godot/fx/thrust_profile.gd` `TABLE["hegemony"]["life"] = 0.6` / `TABLE["ithar"]["style"] = "glint"`.

### 5. Reminder (non-blocking for this clip pass, required before default flip): Unswayed neighbour clearance and per-axis logging
- **Hull:** All 6 (largest drift share `C16s_23` at `10.4% L`)
- **Details:** As already noted on PR #3158, `godot/scenes/battle/battle.gd` `_hull_obstacles()` uses the unswayed rest pose while the drawn hull wanders up to `10.4% L` (`1.88` world units on `C16s_23`, `2.32` on `D22_23`), and `godot/bench/idle_clip_3157.gd` does not yet log separate `roll_deg`, `pitch_deg`, `yaw_deg`, and `heave` columns in `summary.md`. Both should land before `VS_IDLE_MOTION` defaults on.

## Note for Ryan

All 24 ship clips came back cleanly and every capital now stays completely flat with zero roll, fixing the roll issue from run 1. Before we turn idle motion on, we need three visual fixes: Eclipse's thruster ripples are drawing as huge solid purple circles because of a shader bug, glowing running lights float off the sides of the Chorus and Eclipse ships, and upward trim jets shoot straight through the top decks of four ships where there are no thruster nozzles.
