# Neon Look Review: Issue #3066 Ship Turns and Movement Clips (r4, 8fe50eec)

Verdict: FIX FIRST

- **Item:** Issue #3066 (R554, gentle turns flown as curves, capitals level), PR #3073 head `8fe50eec` (`claude/project-thread-to6j8j`) vs merge-base control `main` `22d54397`.
- **Relay checked:** `rcbailey12/voidsworn-relay` branch `pc-out-3066r4` at `757fd0497a629596d6aeb1af4419aa4280e85591`, folder `turns_20261207_r4_8fe50eec/` (`summary.md`: `COMPLETE`, 9 routes x 2 cams, 285 frames each, 0 frame errors, identical installed fleets `V16_37` and `V17_37` on both sides).
- **Capture setup:** Battle board hex grid + Hollow Sun world + `fx_ship` drive plumes and RCS jets, fixed 60 Hz clock drawn at 30 fps (`f_0014` is `t = 0.00 s` at order; `f_0015` is `t = 0.03 s`), cams `170` and `26`, `CONTROL 22d54397` left vs `HEAD 8fe50eec` right.
- **Earlier review checked:** `contrib/neon/reviews/look_3066r1_e48b631b.md` (commit `bfc27e8213`, r1 FIX FIRST). All r1 capture blockers are resolved here: real battle board + Hollow Sun lighting + `fx_ship` nozzles, all 6 changed routes + 3 references filmed past full settle, deterministic `bob_seed`, stamped side/route/cam/time labels, even dimensions.

## Summary by Route (Control 22d54397 vs Head 8fe50eec)

Start delay reports `still_start` from `summary.md` (seconds within 0.05 hex of start after order) and cam 26 first visible hex-grid translation (`trans`, after `f_0014` at `t = 0.00 s`).

| Route | Cam | Start delay (control vs head) | Verdict | Note |
|---|---|---|---|---|
| `start60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `0.95 s` (`trans 1.23 s` vs `0.43 s`) | FIX FIRST | Opening pause gone: drive lights at `t = 0.20 s` (`f_0020`), nose leads cleanly `0.00..1.40 s`, clean settle (`dur 4.67 s` vs `5.18 s`, `end_err 0.0000`). However, hull visibly overshoots `+60 deg` by ~8 deg clockwise at `t = 1.80..2.40 s` (`f_0068..f_0086`, cam 26) and counter-steers back onto the run. |
| `end60` (`V16_37`, changed) | 170, 26 | `0.77 s` vs `0.77 s` (`trans 0.50 s` vs `0.47 s`) | FIX FIRST | Straight start matches control cleanly. Entering the last hex, hull swings ~8 deg counter-clockwise (port, wrong way) at `t = 2.60..3.00 s` (`f_0092..f_0104`, cam 26), then crawls inside 0.05 hex of destination for `still_end = 1.23 s` (`t = 3.95..5.18 s`, `f_0133..f_0169`), finishing `0.21 s` slower than control (`5.18 s` vs `4.97 s`). |
| `both60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `0.95 s` (`trans 1.30 s` vs `0.53 s`) | FIX FIRST | Opening pause gone and `0.75 s` faster overall (`5.02 s` vs `5.77 s`), clean settle. Shows both end-curve Hermite artifacts at cam 26: ~8 deg clockwise opening overshoot at `t = 1.80..2.40 s` (`f_0068..f_0086`), ~6 to 8 deg wrong-way port counter-swing at `t = 2.60..2.90 s` (`f_0092..f_0101`), and `1.10 s` end-hex creep (`t = 3.92..5.02 s`, `f_0132..f_0165`). |
| `one_hex60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `0.95 s` (`trans 1.27 s` vs `0.53 s`) | FIX FIRST | Opening pause gone, drive lights at `t = 0.20 s`, `0.62 s` faster (`3.18 s` vs `3.80 s`), clean settle (`still_end 0.52 s` both sides). Same ~8 deg clockwise overshoot and swing-back at `t = 1.60..2.40 s` (`f_0062..f_0086`, cam 26). |
| `bend90` (`V16_37`, changed) | 170, 26 | `1.50 s` vs `0.88 s` (`trans 0.57 s` vs `0.50 s`) | PASS | Opening pause cut cleanly (`drive` lit by `t = 0.30 s` vs dark until `1.40 s` on control); 90-degree corner rounded continuously at `t = 3.60..5.10 s` (`f_0122..f_0167`) with smooth `5.50 deg` port bank in and out and no corner stop. Clean settle at `t = 7.03 s` (see non-regression note below on pre-existing `t = 7.03..7.60 s` nozzle glow on both sides). |
| `bend60_mid_bb` (`V17_37`, changed) | 170, 26 | `1.00 s` vs `1.00 s` (`trans 0.57 s` vs `0.63 s`) | PASS | Straight start, weighty mid-move 60-degree curve with triple plumes and stern RCS, stays completely level at `0.00 deg` bank (R554 / RULEBOOK 7.5) vs `0.60 deg` on control (`f_0110..f_0134`, `t = 3.20..4.00 s`), clean settle at `t = 6.47 s`. |
| `bend60_mid` (`V16_37`, ref) | 170, 26 | `0.77 s` vs `0.77 s` (`trans 0.47 s` vs `0.50 s`) | PASS | Reference matches `main`: identical motion digest `3cf4a7a9cf05`, `dur 4.50 s`, `bank 5.50 deg`, mean pixel diff `1.04` (c170) / `1.49` (c26) across all 285 frames. No regression. |
| `bend120` (`V16_37`, ref) | 170, 26 | `0.60 s` vs `0.60 s` (`trans 0.40 s` vs `0.37 s`) | PASS | Reference matches `main`: identical motion digest `a260cf2cad2f`, `dur 7.03 s`, `bank 0.00 deg`, still stops and pivots cleanly at the 120-degree corner, mean pixel diff `1.01` (c170) / `1.45` (c26). No regression. |
| `reverse` (`V16_37`, ref) | 170, 26 | `0.65 s` vs `0.65 s` (`trans 0.43 s` vs `0.43 s`) | PASS | Reference matches `main`: identical motion digest `1f3263a4ca29`, `dur 7.03 s`, `still_end 4.13 s`, `bank 0.00 deg`, still stops and reverses in place cleanly, mean pixel diff `0.95` (c170) / `1.69` (c26). No regression. |

## Four-Criteria Check

1. **Weight, nose leads, bank, no snap/pop/slide/overshoot:**
   - **What works:** Opening burns on `start60`, `both60`, `one_hex60`, and `bend90` feel heavy and natural at takeoff (`t = 0.00..1.40 s`): the drive lights by `t = 0.20..0.30 s`, RCS jets push the stern round, the nose leads the turn with zero sideways skid, and curved golden plumes stream cleanly behind the stern. `bend90` banks smoothly in and out (`5.50 deg`) through the 90-degree bend, and `bend60_mid_bb` (`V17_37`) holds `0.00 deg` bank cleanly. Zero frame-to-frame snaps or pops.
   - **What fails:** The single-hex cubic Hermite end curves introduce an ~8 deg S-curve wiggle/overshoot: a `+7.99 deg` clockwise overshoot and counter-steer on `start60`, `both60`, and `one_hex60` (`t = 1.60..2.40 s`), and a `-7.99 deg` wrong-way port counter-swing before turning starboard on `end60` (`t = 2.60..3.00 s`) and `both60` (`t = 2.60..2.90 s`).
2. **Start pause gone:**
   - **PASS on all opening-turn routes.** On `start60`, `both60`, and `one_hex60`, `still_start` drops from `2.08 s` (control, engine bells dark while pivoting in place) to `0.95 s` (head, drive lit by `t = 0.20 s`, hull visibly translating by `t = 0.43..0.53 s`), within `0.18 s` of a straight cruiser start (`0.77 s`). On `bend90`, `still_start` drops from `1.50 s` to `0.88 s`. Straight-start routes (`end60`, `bend60_mid`, `bend60_mid_bb`, `bend120`, `reverse`) stay unchanged.
3. **Clean end settle:**
   - **Position/facing accuracy PASS, closing pace FIX FIRST on `end60`/`both60`.** Every route finishes at exact `end_err = 0.0000` and `yaw_err = 0.00000` with zero post-stop drift or second correction (`f_0170..f_0284`). However, `end60` (`still_end = 1.23 s`, `dur = 5.18 s` vs control `4.97 s`) and `both60` (`still_end = 1.10 s`) still spend over a second crawling within `0.05` hex of the destination hex rotating the last ~30 deg nearly in place.
4. **References did not get worse:**
   - **PASS.** `bend60_mid`, `bend120`, and `reverse` produce bit-for-bit identical motion digests on control and head and visually indistinguishable frames across both cameras.

## Problems Found

### 1. Blocking: `end60` and `both60` closing turn swings ~8 deg the wrong way (port) then stalls for `1.23 s` / `1.10 s` at the end hex
- **Route:** `end60` (primary), `both60` (closing leg)
- **Camera:** `26` (clearly visible on hull silhouette and RCS jets); `170` (visible end stall, subtler counter-swing)
- **Time:**
  - `end60`: wrong-way port counter-swing `t = 2.60..3.00 s` (`f_0092..f_0104`), near-stationary end-hex rotation `t = 3.95..5.18 s` (`f_0133..f_0169`, `still_end = 1.23 s`, finishing `0.21 s` later than control's `4.97 s`).
  - `both60`: wrong-way port counter-swing `t = 2.60..2.90 s` (`f_0092..f_0101`), near-stationary end-hex rotation `t = 3.92..5.02 s` (`f_0132..f_0165`, `still_end = 1.10 s`).
- **Details:** On `end60_c26`, `f_0098` (`t = 2.80 s`) and `f_0104` (`t = 3.00 s`) show HEAD's bow tilting upward-right (~8 deg counter-clockwise / port) away from the clockwise turn while CONTROL stays straight east (`0 deg`). Only in the final third of the last hex does HEAD turn clockwise (`f_0116..f_0128`), arriving inside `0.05` hex of the destination center by `f_0134` (`t = 4.00 s`) with only ~30 deg of the 60 deg turn completed. HEAD then rotates the remaining ~30 deg nearly in place through `f_0169` (`t = 5.18 s`), trailing CONTROL (`f_0163`, `t = 4.97 s`).
- **Likely cause:** `godot/render/ship_view.gd` `prepare_glide()` (`curve_end` sets `run["weave_ends"][n_pts - 1] = Vector3(cos(la), 0, -sin(la)) * GL_CURVE_K` with `GL_CURVE_K = 0.6`, and caps speed along the high-curvature tail with `fk = 1.0` instead of an authored nose-leads spin) and `_gl_nose()` / `_gl_curve_nose()` (for `dist > gl_cv1`, locks the ship's nose strictly to the cubic Hermite tangent). A cubic Hermite from `(0,0)` with enter tangent `(1,0)` to `(1,0)` with leave tangent `0.6 * (cos 60, sin 60)` has tangent angle `-7.99 deg` (port) at `u = 0.33`, stays negative through `u = 0.67`, and packs the remaining 30 deg of turn into `u = 0.90..1.00` right where braking speed approaches zero.

### 2. Blocking: `start60`, `both60`, and `one_hex60` overshoot the 60-degree run heading by ~8 deg clockwise and swing back
- **Route:** `start60`, `both60`, `one_hex60`
- **Camera:** `26` (clearly visible comparing hull angle vs control and curved exhaust hook); `170` (faint trail hook)
- **Time:** `start60` and `both60`: `t = 1.80..2.40 s` (`f_0068..f_0086`); `one_hex60`: `t = 1.60..2.40 s` (`f_0062..f_0086`).
- **Details:** After a very smooth, immediate curved departure (`t = 0.00..1.40 s`), V16_37's heading passes the `+60 deg` diagonal run axis and visibly cocks steeper clockwise (~`68 deg`) at `f_0074` (`t = 2.00 s`) and `f_0080` (`t = 2.20 s`), then counter-steers back counter-clockwise onto `+60 deg` by `f_0086..f_0092` (`t = 2.40..2.60 s`), leaving a visible hook in the stern exhaust ribbons.
- **Likely cause:** `godot/render/ship_view.gd` `prepare_glide()` (`curve_start` sets `run["weave_ends"][0] = Vector3(cos(cur_yaw), 0, -sin(cur_yaw)) * GL_CURVE_K`, whose cubic Hermite tangent peaks at `+67.99 deg` at `u = 0.67`, a `+7.99 deg` overshoot past the `+60 deg` chord) combined with `_gl_nose()` (`dist < gl_cv0` branch: `var ahead := angle_difference(yaw, _gl_tan_yaw(dist)) * signf(gl_cv0_d); return yaw + maxf(ahead, 0.0) * signf(gl_cv0_d)`), which actively pulls the hull's nose past `+60 deg` to chase that tangent overshoot and then swings it back.

### Non-regression note (pre-existing on `main 22d54397`, not blocking PR #3073)
- **Route:** `bend90`, cams `26` and `170`, `t = 7.03..7.60 s` (`f_0225..f_0242`, peak `f_0236` at `t = 7.40 s`).
- **Details:** Immediately after `bend90` stops at `dur = 7.03 s`, both main engine bells briefly brighten and emit short trails for ~0.4 s before settling to dim idle. Quantitative pixel check confirms this happens on **both** control (`2318` bright px at `f_0236`) and head (`2634` bright px at `f_0236`), because `ship_view.gd` `_step_motion()` clears `drive_cold = false` as soon as `path_dur <= 0.0` while `fx_ship.gd` `_moving` still holds `0.40 s` of decay (`fx_ship.gd:743-747`), and `bend90` finishes facing northeast with its stern nozzles aimed toward the camera. Pre-existing on `main`, not a PR #3073 regression.

## Direct Answer on `end60`

**First, `1.23 s` is `end60`'s end hold (`still_end`), not a start hold.** `end60` (`["A", "A", "A", "T"]`) starts straight ahead with zero start-pause problem: on `end60_c26`, `f_0014` (`t = 0.00 s`) issues the order, `f_0020` (`t = 0.20 s`) flares the main nozzles, `f_0026` (`t = 0.40 s`) shows full drive plumes pulling forward, `f_0028` (`t = 0.47 s`) begins visible hex-grid translation, and `f_0037` (`t = 0.77 s`) crosses 0.05 hex identically on control and head (`still_start = 0.77 s`, matching `bend60_mid`).

**Yes, `end60`'s closing turn needs the nose-leads fix (and so does `both60`'s closing turn).** The `1.23 s` figure is `still_end` (`t = 3.95..5.18 s`, frames `f_0133..f_0169`), caused because PR #3073 only applied the authored nose-leads spin (`GL_START_FREE`, `gl_turns` leading the course) to `curve_start`, leaving `curve_end` on pure Hermite tangent-following (`_gl_curve_nose` + `kap[j]` speed cap). On `end60_c26`:
- `f_0092`, `f_0098`, `f_0104` (`t = 2.60, 2.80, 3.00 s`): HEAD swings ~8 deg counter-clockwise (port, wrong way) following the cubic Hermite's `-7.99 deg` bulge at `u = 0.33`, while CONTROL stays straight (`0 deg`).
- `f_0116`, `f_0122`, `f_0128` (`t = 3.40, 3.60, 3.80 s`): HEAD only begins curving clockwise in the final third of the last hex.
- `f_0134` (`t = 4.00 s`) through `f_0169` (`t = 5.18 s`): HEAD is already within `0.05` hex of the destination center with only ~30 deg of its 60 deg turn done, and crawls almost stationary for `1.23 s` rotating the rest of the way (`f_0140`, `f_0146`, `f_0152`, `f_0158`, `f_0164`, `f_0170`), finishing at `5.18 s` (`0.21 s` slower than CONTROL's `4.97 s` at `f_0163`).

Decoupling the closing turn's nose from the Hermite tangent so the authored closing spin leads cleanly into the final facing during deceleration (mirroring the opening nose-leads fix, and clamping/replacing the S-bulging single-hex Hermite tangents at both ends) will remove both the wrong-way counter-swing and the `1.23 s` end-hex stall, as well as the `+8 deg` opening overshoot on `start60`, `both60`, and `one_hex60`.
