# Neon Look Review: Issue #3066 Ship Turns and Movement Clips (r5, d225afc8)

Verdict: PASS
Model: gemini-4-neon

- **Item:** Issue #3066 (R554, gentle turns flown as curves, capitals level), PR #3073 head `d225afc8` (`claude/project-thread-to6j8j`) vs merge-base control `main` `22d54397`.
- **Relay checked:** `rcbailey12/voidsworn-relay-2` branch `pc-out-3066r5` at `6922259ad4e9395750902695da53366ec26e8265`, folder `turns_20261207_r5_d225afc8/` (`summary.md`: `COMPLETE`, 9 routes x 2 cams, 18 side-by-side MP4s, 54 stills, 285 frames each, 0 frame errors, 0 script errors, byte-identical `head_ships_identity.txt` and `control_ships_identity.txt`).
- **Comparison checked:** Run 4 clips on `rcbailey12/voidsworn-relay` branch `pc-out-3066r4` at `757fd0497a629596d6aeb1af4419aa4280e85591` (`turns_20261207_r4_8fe50eec/`) and r4 review `contrib/neon/reviews/look_3066_turns_r4.md` (FIX FIRST).
- **Capture setup:** Battle board hex grid + Hollow Sun world + `fx_ship` drive plumes and RCS jets, fixed 60 Hz clock drawn at 30 fps (`f_0014` is `t = 0.00 s` at order; `f_0015` is `t = 0.03 s`), cams `170` and `26`, `CONTROL 22d54397` left vs `HEAD d225afc8` right. Exact peak-error timestamps below were cross-checked against 60 Hz headless traces of `d225afc8` and `22d54397` whose motion digests match `head/clip.txt` and `control/clip.txt` bit-for-bit on all 9 routes.

## Summary by Route (Control 22d54397 vs Head d225afc8)

- **Start delay:** `still_start` from `summary.md` (seconds within 0.05 hex of start after order) and cam 26 first visible hex-grid translation (`trans`, after `f_0014` at `t = 0.00 s`).
- **Peak heading error:** reports both nose overshoot / wrong-way swing (`swing_back`, degrees turned against the move's net turn) and peak course-off-nose slip (`slip` at speed > 25% of peak) with exact time on `HEAD d225afc8`.
- **`still_end`:** seconds within 0.05 hex of the destination hex before the move finishes (`control` vs `head`), plus `turn_after_stop` where nonzero.

| Route | Cam | Start delay (control vs head) | Peak heading error (head) | still_end (control vs head) | Verdict | Note |
|---|---|---|---|---|---|---|
| `start60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `1.00 s` (`trans 1.70 s` vs `0.40 s`) | `0.00 deg` overshoot/swing-back; peak slip `-1.37 deg` at `t = 2.23 s` | `0.52 s` vs `0.52 s` (`after_stop 0.00 s`) | PASS | r4's `+8 deg` clockwise overshoot and exhaust hook at `t = 1.80..2.40 s` are completely gone. Drive lights at `t = 0.20 s` (`f_0020`), hull arcs smoothly onto `-60.00 deg` by `t = 1.60 s` and holds dead steady through settle (`dur 4.48 s` vs `5.18 s`, `end_err 0.0000`). |
| `end60` (`V16_37`, changed) | 170, 26 | `0.77 s` vs `0.77 s` (`trans 0.40 s` vs `0.40 s`) | `0.00 deg` overshoot/swing-back; peak slip `+2.84 deg` at `t = 2.53 s` | `1.62 s` vs `0.87 s` (`after_stop 1.18 s` vs `0.45 s`) | PASS | r4's `-8 deg` wrong-way port swing at `t = 2.60..3.00 s` and `1.23 s` end-hex crawl are gone. Nose holds `0.00 deg` through the `+2.84 deg` outward drift (`0.092 hex` peak offset at `t = 2.82 s`), then arcs clockwise into the last hex while braking (`11.7 deg` left at stop vs `~54 deg` control / `~30 deg` r4), finishing `0.75 s` faster than control (`4.22 s` vs `4.97 s`) and `0.96 s` faster than r4. |
| `both60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `1.00 s` (`trans 1.73 s` vs `0.53 s`) | `0.00 deg` overshoot/swing-back; peak slip `+2.59 deg` at `t = 1.92 s` | `1.78 s` vs `0.87 s` (`after_stop 1.35 s` vs `0.45 s`) | PASS | Both r4 S-wiggle artifacts (`+8 deg` opening overshoot and `-8 deg` closing wrong-way swing) are gone. Opening arc locks onto `-60.00 deg` at `t = 1.60 s`; closing arc turns smoothly `-60.00 -> -120.00 deg` during deceleration (`11.7 deg` left at stop), finishing `1.60 s` faster than control (`4.17 s` vs `5.77 s`) and `0.85 s` faster than r4. |
| `one_hex60` (`V16_37`, changed) | 170, 26 | `2.08 s` vs `1.00 s` (`trans 1.80 s` vs `0.53 s`) | `0.00 deg` overshoot/swing-back; peak slip `-3.16 deg` at `t = 1.92 s` | `0.52 s` vs `0.52 s` (`after_stop 0.00 s`) | PASS | r4's `+8 deg` overshoot at `t = 1.60..2.40 s` is completely gone. Immediate curved launch (`drive` lit at `t = 0.20 s`), locks onto `-60.00 deg` at `t = 1.60 s` and settles cleanly `0.70 s` faster than control (`3.10 s` vs `3.80 s`). The `-3.16 deg` lateral take-up reads smoothly on both cams. |
| `bend90` (`V16_37`, changed) | 170, 26 | `1.50 s` vs `0.78 s` (`trans 1.23 s` vs `0.50 s`) | `0.00 deg` turn overshoot (`44.13 deg` planned opening slip-weave at `t = 1.40 s` vs control `43.61 deg` at `t = 2.03 s`); peak slip `-3.99 deg` at `t = 1.18 s` | `0.48 s` vs `0.52 s` (`after_stop 0.00 s`) | PASS | Start pause cut further (`0.78 s` vs r4 `0.88 s`, control `1.50 s`). Smooth curved departure through `t = 0.80..1.40 s`, continuous 90-degree port bend at `t = 3.80..5.00 s` with `5.50 deg` port bank and no corner stop, settling cleanly at `dur = 6.88 s` (control `7.03 s`). Pre-existing ~0.4 s post-stop nozzle decay still matches control. |
| `bend60_mid_bb` (`V17_37`, changed) | 170, 26 | `1.00 s` vs `1.00 s` (`trans 0.30 s` vs `0.33 s`) | `0.00 deg` overshoot/swing-back; peak slip `+2.77 deg` at `t = 3.28 s` (same as control) | `0.67 s` vs `0.67 s` (`after_stop 0.00 s`) | PASS | Weighty mid-route 60-degree bend with triple golden plumes and stern RCS, holds strictly level `0.00 deg` bank (R554 / RULEBOOK 7.5) vs `0.60 deg` on control (`t = 3.00..4.00 s`), clean settle at `6.47 s`. |
| `bend60_mid` (`V16_37`, ref) | 170, 26 | `0.77 s` vs `0.77 s` (`trans 0.40 s` vs `0.43 s`) | `0.00 deg` overshoot/swing-back; peak slip `+2.43 deg` at `t = 1.52 s` (identical to control) | `0.52 s` vs `0.52 s` (`after_stop 0.00 s`) | PASS | Bit-identical motion digest `3cf4a7a9cf05`, `dur 4.50 s`, `bank 5.50 deg`; mean MP4 pixel diff `1.07` (c170) / `1.82` (c26) across all 285 frames. Unchanged. |
| `bend120` (`V16_37`, ref) | 170, 26 | `0.60 s` vs `0.60 s` (`trans 0.37 s` vs `0.33 s`) | `0.00 deg` overshoot/swing-back; peak slip `+0.21 deg` at `t = 5.23 s` (identical to control) | `0.43 s` vs `0.43 s` (`after_stop 0.00 s`) | PASS | Bit-identical motion digest `a260cf2cad2f`, `dur 7.03 s`, `bank 0.00 deg`, stops and pivots cleanly at the 120-degree corner; mean MP4 pixel diff `1.05` (c170) / `1.73` (c26). Unchanged. |
| `reverse` (`V16_37`, ref) | 170, 26 | `0.65 s` vs `0.65 s` (`trans 0.37 s` vs `0.37 s`) | `180.00 deg` reversal pivot / `-178.00 deg` retro slip at `t = 2.05 s` (identical to control) | `4.13 s` vs `4.13 s` (`after_stop 3.67 s` both) | PASS | Bit-identical motion digest `1f3263a4ca29`, `dur 7.03 s`, `bank 0.00 deg`, stops and reverses in place cleanly; mean MP4 pixel diff `1.01` (c170) / `1.99` (c26). Unchanged. |

## Five-Point Check (r5)

1. **No overshoot, counter-steer, or wrong-way swing on `start60`, `end60`, `both60`, `one_hex60`:**
   - **PASS.** Decoupling the end-turn heading from the cubic Hermite tangent (`godot/render/ship_view.gd`: `_gl_nose()`, `_gl_build_offset()`, `_ease_flat()`) completely eliminated every r4 S-wiggle.
   - All four routes report `swing_back = 0.00 deg` (zero overshoot past target heading, zero wrong-way swing, zero counter-steer):
     - `start60`: monotonic `0.00 -> -60.00 deg` (`t = 0.00..1.60 s`), peak course-off-nose slip `-1.37 deg` at `t = 2.23 s`.
     - `end60`: holds `0.00 deg` through `t = 2.60 s`, then monotonic `0.00 -> -60.00 deg` (`t = 2.62..4.17 s`), peak slip `+2.84 deg` at `t = 2.53 s`.
     - `both60`: monotonic `0.00 -> -60.00 deg` (`t = 0.00..1.60 s`), holds `-60.00 deg`, then monotonic `-60.00 -> -120.00 deg` (`t = 2.57..4.12 s`), peak slip `+2.59 deg` at `t = 1.92 s`.
     - `one_hex60`: monotonic `0.00 -> -60.00 deg` (`t = 0.00..1.60 s`), peak slip `-3.16 deg` at `t = 1.92 s`.
   - Direct r4-vs-r5 cam 26 frame comparisons confirm the visible `+8 deg` clockwise hull cocking and exhaust ribbon hook (`start60`, `both60`, `one_hex60`, `f_0068..f_0086`, `t = 1.80..2.40 s`) and the `-8 deg` wrong-way port bow tilt and opposing RCS jets (`end60`, `both60`, `f_0092..f_0104`, `t = 2.60..3.00 s`) are completely gone.

2. **No end creep (`still_end`):**
   - **PASS.** `end60` (`still_end = 0.87 s` vs control `1.62 s` and r4 `1.23 s`) and `both60` (`still_end = 0.87 s` vs control `1.78 s` and r4 `1.10 s`) now fly almost the entire 60-degree closing turn while decelerating into the last hex. Only `11.7 deg` of final alignment remains when hull speed drops under 2% of peak (`turn_after_stop = 0.45 s` vs `1.18 s` / `1.35 s` on control), reading as a brief, weighty settle into the hex rather than crawling or pivoting in place.
   - `start60` (`0.52 s`), `one_hex60` (`0.52 s`), `bend90` (`0.52 s` vs control `0.48 s`), and `bend60_mid_bb` (`0.67 s`) match control's crisp stop with `turn_after_stop = 0.00 s`. Every route ends with `end_err = 0.0000`, `yaw_err = 0.00000`, and zero post-stop drift across the full 9 s window.

3. **Start pause stays gone:**
   - **PASS.** On `start60`, `both60`, and `one_hex60`, `still_start` drops from `2.08 s` (control, drive dark while pivoting) to `1.00 s` (head; r4 `0.95 s`), with main plumes lit at `t = 0.20 s` (`f_0020`) and visible cam 26 hex-grid translation starting at `t = 0.40..0.53 s` (vs `1.70..1.80 s` on control). On `bend90`, `still_start` improves further to `0.78 s` (vs r4 `0.88 s`, control `1.50 s`, `trans 0.50 s` vs `1.23 s`). Straight-start routes remain unchanged (`end60` `0.77 s`, `bend60_mid_bb` `1.00 s`, `bend60_mid` `0.77 s`, `bend120` `0.60 s`, `reverse` `0.65 s`).

4. **`bend90` and `bend60_mid_bb` still pass; references `bend60_mid`, `bend120`, and `reverse` are unchanged:**
   - **PASS.** `bend90` launches cleanly into its diagonal slip-weave (`t = 0.20..1.60 s`, peak slip `-3.99 deg` at `t = 1.18 s`, inside the 5 deg bound and visually smooth on both cams), rounds the 90-degree port corner continuously (`t = 3.80..5.00 s`, `5.50 deg` port bank, no stop), and finishes cleanly at `6.88 s`. `bend60_mid_bb` (`V17_37`) holds `0.00 deg` bank through its 60-degree bend (vs `0.60 deg` on control). All three references (`bend60_mid`, `bend120`, `reverse`) have bit-identical motion digests to `main 22d54397` and visually indistinguishable frames across both cameras.

5. **`end60` outward drift (~2.8 deg) readability:**
   - **Accepted; reads smoothly on both cameras.** Peak course-off-nose drift is `+2.84 deg` at `t = 2.53 s`, shifting the hull laterally by at most `0.092 hex` (`-1.598` world units) at `t = 2.82 s` before curving smoothly back onto the destination hex center (`end_err = 0.0000`).
   - At the battle camera (`cam 170`, `f_0080` at `t = 2.20 s`, `f_0098` at `t = 2.80 s`), the drift is practically invisible: the hull stays cleanly centered in the hex lane and its golden exhaust trails stream straight aft into the starboard turn.
   - At close-up (`cam 26`, `f_0068..f_0092`, `t = 1.80..2.60 s`), the slight port-side offset reads naturally as taking a gentle wide line to set up the closing starboard turn, with zero crabbing, zero wrong-way bow tilt, and zero plume hook.

## Problems Found

None blocking on head `d225afc8`.

### Non-regression notes (not blocking PR #3073)
- **Pre-existing post-stop nozzle glow on `bend90` (same as r4, present on `main 22d54397`):**
  - **Route / camera / time:** `bend90`, cams `26` and `170`, for ~0.4 s immediately after stop (`t = 6.88..7.35 s` on head, `t = 7.03..7.60 s` on control; visible in `f_0225..f_0242`).
  - **Likely cause:** `godot/render/ship_view.gd` `_step_motion()` clears `drive_cold = false` as soon as `path_dur <= 0.0` while `godot/fx/fx_ship.gd` `_moving` holds `0.40 s` of decay (`fx_ship.gd:743-747`), and `bend90` finishes with its stern nozzles aimed toward the camera. Present identically on control and head.
- **Minor stale comment in PR diff:** `godot/render/ship_view.gd` (comment above `GL_CURVE_MAX`, lines 1957-1960) still mentions `Hermite curves inside the start and end hexes` from runs 1 to 4 even though run 5 replaced them with `_gl_build_offset()` / `_ease_flat()`. Cosmetic only; does not affect motion or rendering.
