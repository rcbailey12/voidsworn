# Neon Look Review: Issue #3120 Galaxy Medium Size and Ships-On Check (PR #3126, run 2b, a6072a6e)

Verdict: PASS
Model: gemini-4-neon

Refs #3120. Report only (no game, tool, or asset edits).
PR reviewed: #3126 head `a6072a6e` (`claude/project-thread-r7xt38`, 12 to 14 deg medium galaxy picked by Ryan Dec 7 15:49 UTC) vs `main` `24545aea` (capture script copied from PR head).
PC relay inspected: `rcbailey12/voidsworn-relay-2` branch `pc-out-3120r2c` (`c5e394d6bbc12e95eb3c73c7e4ee7dbb919aff22`), folder `look_20261207_r2b_a6072a6e` (**a6072a6e PC look, not installed**), all 72 PNGs (3 boards x 2 cameras x ships hidden/shown x full/crop/x8, new vs old) plus JSON metadata and logs.

Summary: **PASS.** Raising the plate width from run 1's 7.0 to 9.5 deg to Ryan's medium 12.0 to 14.0 deg (`gal_half_w_deg = 6.7616 deg`, full plate `13.52 deg` vs `main` `17.12 deg`) hits the right visual weight on all three boards at both cameras while keeping 100% of run 1's clean elliptical falloff. There is no rectangle, straight boundary, seam, or clipped corner at x1, x3, or x8 anywhere (including through the dead-star gravitational lensing shell). With real built hulls on screen (`res://gen/ships/V16_37.scn` plus fleet escorts), the galaxy sits cleanly behind the hex grid and hulls without washing out hull silhouettes, and nothing else in the sky got worse. `out_new/galaxy_edge_check.txt` reported `PASS` (outer 3% ring peak `0.0000` at 2048, 1024, and 512; halo rings `0.2688 / 0.0889 / 0.0063` at 2048).

---

## Per-Board and Per-Camera Results (`out_new` a6072a6e vs `out_old` 24545aea)

| board | cam | size read | edge | behind-hull | verdict | note |
| --- | --- | --- | --- | --- | --- | --- |
| deep | 170 | Medium (13.52 deg plate; ~2 hexes across, ~230 px bright spiral, ~327 px soft arms on 1440p; neither tiny nor dominating) | Clean (no box, straight cut, corner, or seam at x1/x3/x8; monotonic radial decay `123.5 -> 79.2 -> 60.2 -> 49.9 -> 44.5` into ~45 bg) | Clean (`V16_37` and upper escort silhouettes stay crisp; galaxy stays readable behind teal ring without `out_old`'s 4-hex milky wash) | PASS | Clear win over `out_old`'s glowing tilted rectangle and run 1's 1-hex smudge. |
| deep | 26 | Medium (13.52 deg plate; well-scaled backdrop detail at close zoom) | Clean (no box, corner, or seam at x1/x8; fades smoothly into dark violet-indigo gas and ST-B stars) | Clean (spiral sits softly behind hex vertex between `V16_37` and upper escort; no haze colliding into hull plating unlike `out_old`) | PASS | Non-sky hex-grid/asteroid diffs come only from PR branch base lag behind `main`. |
| frontier | 170 | Medium (13.52 deg plate; ~2 hexes across, ~304 px bright body; sits clear of the upper-left moon) | Clean (no box, corner, or seam at x1/x3/x8; monotonic decay `120.3 -> 78.1 -> 62.9 -> 55.2 -> 50.8 -> 43.0`; `out_old`'s lower-right hard corner is gone) | Clean (dark Sunward hulls read sharp against frontier dust; spiral remains legible between hulls without muddying the top ship's bow) | PASS | Far-sky MAD vs `out_old` is `0.000/255`; moon and nebula dust untouched. |
| frontier | 26 | Medium (13.52 deg plate; balanced beside the moon and foreground asteroids) | Clean (smooth elliptical blend into blue-grey dust and dark rose pocket at x1/x8; zero straight edge) | Clean (crisp hulls and bright orange dorsal stacks on `V16_37`; spiral stays calm between hulls instead of `out_old`'s large milky haze touching the top hull) | PASS | Far-sky MAD vs `out_old` is `0.001/255`; zero sky regression. |
| deadstar | 170 | Medium (13.52 deg plate; fully inside frame at `--at 0.25,0.14`, clear of the lensing shell; ~291 px bright span) | Clean (pure soft oval falloff into black void and warm rust dust even in `deadstar_new_c170_crop_x8.png`; monotonic decay `91.5 -> 47.6 -> 30.3 -> 20.1 -> 15.3`) | Clean (spiral sits neatly above `V16_37` behind hex lines; all three ships keep sharp silhouettes and `out_old`'s wide grey smudge is gone) | PASS | Fixes run 1's top-edge clipping; accretion disc and lensing shell unchanged. |
| deadstar | 26 | Medium (13.52 deg plate; complete spiral visible in upper-left of `deadstar_new_c26.png` after lensing) | Clean (inspected native 2560x1440 full frame and x3 crop around lensed position: smooth soft fade into dark gas, zero box edge vs `out_old`'s smeared slab) | Clean (galaxy sits softly above `V16_37` dorsal stacks behind hex vertex; hull plating and upper-left escort read razor-sharp) | PASS | Auto-crop `deadstar_new_c26_crop.png` misses most of the lensed spiral (capture-script framing note below, not a shader bug). |

---

## Problems and Non-Blocking Notes

No blocking problems found in the galaxy texture bake, sky shader, sizing, ships-on readability, or sky fidelity. Two minor non-blocking notes on the capture/comparison setup:

### 1. Dead-star cam 26 auto-crop misses the gravitationally lensed galaxy center (capture script only, not a sky defect)
- **Board / Camera:** `deadstar`, camera `26` (ships hidden).
- **Picture:** `out_new/deadstar_new_c26_crop.png` and `out_new/deadstar_new_c26_crop_x8.png` (compare full frame `out_new/deadstar_new_c26.png`).
- **Observed:** On `deadstar` at cam 26, the dead-star gravitational lensing shell refracts the galaxy from its unlensed ray `(640, 201.6)` down-and-left to roughly `(180, 360)` in `out_new/deadstar_new_c26.png`. Because the crop box is centered on `(640, 201.6)`, `deadstar_new_c26_crop.png` catches only the rightmost outer arm tip in its lower-left corner. Direct inspection of the full `2560x1440` frame `out_new/deadstar_new_c26.png` (at x1 and x3 stretch) confirms the full lensed spiral is intact inside the upper-left quadrant with clean elliptical falloff and zero box edge.
- **Likely cause:** `godot/world/galaxy_edge_shots.gd` (`_shot()`) computes the crop center from the unlensed ray `b.cam.unproject_position(b.cam.global_position + gal_dir * 100.0)` without accounting for screen-space displacement through the dead-star lensing shell.

### 2. Unrelated non-sky board differences between `out_new` and `out_old` (branch base lag, not a sky defect)
- **Board / Camera:** `deep` cams `170` and `26`, `frontier` cam `170`.
- **Picture:** `out_new/deep_new_c170.png` vs `out_old/deep_old_c170.png`, `out_new/deep_new_c26.png` vs `out_old/deep_old_c26.png`, `out_new/frontier_new_c170.png` vs `out_old/frontier_old_c170.png`.
- **Observed:** The hex grid selection ring and close-zoom hex fade (plus one foreground asteroid on `deep_old_c26.png`) differ between `out_new` and `out_old`.
- **Likely cause:** PR #3126 head `a6072a6e` is 120 commits behind `main` `24545aea`, where unrelated hex-grid and board-prop changes landed after PR #3126 branched. Sky pixels outside the galaxy are identical (`frontier` far-sky MAD `0.000/255` at cam 170 and `0.001/255` at cam 26).

---

## Checks Verification

- `out_new/galaxy_edge_check.txt`: **PASS** (no failure to quote). Reported values:
  - `p1_galaxy_2048.png`: outer 3% ring peak `0.0000`, halo rings `0.2688 0.0889 0.0063`
  - `p1_galaxy_1024.png`: outer 3% ring peak `0.0000`, halo rings `0.2706 0.0894 0.0063`
  - `p1_galaxy_512.png`: outer 3% ring peak `0.0000`, halo rings `0.2694 0.0905 0.0062`
- JSON metadata (`out_new/*_new_*.json` vs `out_old/*_old_*.json`):
  - `out_new`: `gal_half_w_deg = 6.76164960861206` (`13.523 deg` full plate width, inside 12 to 14 deg) across all 12 captures; all 6 `_ships` captures verified built hull `hull_res = "res://gen/ships/V16_37.scn"`.
  - `out_old`: `gal_half_w_deg = 8.56165027618408` (`17.123 deg` full plate width) across all 12 captures; matching `V16_37.scn` ships framing.
- Provenance receipts (`*.provenance.json`): `out_new` pinned cleanly to `a6072a6ecb093e5b5f0c423dc66c81e779a3d474` (`source_dirty: false`); `out_old` pinned to `24545aea488fdfe1e06b891de77837ac28382d21` with only `godot/world/galaxy_edge_shots.gd` copied from new.

---

## Note for Ryan

The medium galaxy (12 to 14 degrees) looks right at both battle zoom and close-up across deep space, frontier, and dead-star skies: no box edges or seams remain, the spiral reads clearly as a landmark without dominating the sky, and ships stay crisp in front of it. Ready for your final look before merge.
