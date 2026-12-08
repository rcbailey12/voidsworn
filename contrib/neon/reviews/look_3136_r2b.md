# Neon Look Review: Issue #3136 Shipyard Preview Bay and Gas Giant Great Storm (r2b, f97d92e4)

Verdict: FIX FIRST
Model: gemini-4-neon

- **Item:** Issue #3136 run 2b (shipyard preview bay with real hulls, gas giant great storm, stern flare hide on docked ships), PR #3149 head `f97d92e40935f222afdb45d5c13f511ae75f0cfc` (branch `claude/project-thread-n55eg3`) vs control `main` `176e293a507008e5ba08637897f1fde479a0dcbb`. No local merge with PR #3166 (and no comparison against run 2's control).
- **Relay packet:** COMPLETE. `rcbailey12/voidsworn-relay-2`, branch `pc-out-3136r2b`, commit `3de2313b025b616b686664648375f65d1952f2d4`, folder `r2b_f97d92e4/out_20261207_172310_11118/`. `README_pc.md` reports `Bay crops: head 1, today 1. Missing: none. Pictures 16. queue failed: False.` `status.txt` reports `done PASS`, 49 installed hulls verified identical across `new` and `old` (`V16_37` Vigil-class cruiser, real installed hull on both sides), clean Godot `v4.7.2.stable` Forward+ RTX 5080 console logs, and matching `.provenance.json` sidecars for all 16 PNGs.
- **Pixel coordinate convention:** `(x0..x1, y0..y1)` in native image pixels from top-left (`611x749` on `SY-A_bay_head_real.png`, `1044x771` on `SY-A_bay_today_real.png`, `1920x1080` on `SY-A_screen_*_real.png` where the bay sits at `(654..1265, 218..967)` on `head` and `(350..1394, 196..967)` on `today`, and `1280x720` on all `storm_*` shots).

## Shots Checked (All 16 Pictures, Native Size, Head vs Today)

1. `look/head/SY-A_screen_head_real.png` vs `look/today/SY-A_screen_today_real.png` (`1920x1080`)
2. `look/head/SY-A_bay_head_real.png` (`611x749`) vs `look/today/SY-A_bay_today_real.png` (`1044x771`)
3. `look/head/storm_alt0_full_head.png` vs `look/today/storm_alt0_full_today.png` (`1280x720`)
4. `look/head/storm_alt0_close_head.png` vs `look/today/storm_alt0_close_today.png` (`1280x720`)
5. `look/head/storm_alt2_full_head.png` vs `look/today/storm_alt2_full_today.png` (`1280x720`)
6. `look/head/storm_alt2_close_head.png` vs `look/today/storm_alt2_close_today.png` (`1280x720`)
7. `look/head/storm_p0_full_head.png` vs `look/today/storm_p0_full_today.png` (`1280x720`)
8. `look/head/storm_p0_close_head.png` vs `look/today/storm_p0_close_today.png` (`1280x720`)

## Run 1 Items Check (One by One)

| item | r1 finding | r2b result | shot | pixel box |
| :--- | :--- | :--- | :--- | :--- |
| Lens smear gone | Off-screen 3D Hollow Sun lens quad created a starless black curtain and 3 diagonal grey smeared truss ribbons hanging from `y = 0` | **PASS.** 3D dead star removed in favor of sky Hollow Sun (`build_bay_sky()`); top border has `0.0%` black pixels (`mean RGB (68.9, 65.1, 65.2)` at `(520..611, 0..85)`), zero smeared ribbons, and a crisp sky Hollow Sun in the upper-right bay window. `world_shaders.gd` `LENS` also added `repeat_disable` on `depth_tex` and `suv` edge fade. | `SY-A_bay_head_real.png` (`SY-A_screen_head_real.png`) | `(0..611, 0..85)` top border clean; Hollow Sun at `(430..549, 70..154)` (screen `(654..1265, 218..303)`) |
| Gantry not cropped | Top rail, cross girders, roof plates, crane trolley, all lights, side frames, and control towers were cropped outside the viewport | **PASS on r2b `611x749` capture; MERGE-WITH-MAIN BLOCKER below.** Top rail, cross girders, 3 roof plates, 3 amber running lights, crane trolley + hoist, both side frames, and inner faces/windows of both towers are inside `611x749`. However, `main` `176e293a` (PR #3229 `01cdcc902`, shown in `SY-A_screen_today_real.png`) widened the bay to `1044x771`, which will re-crop the entire overhead gantry on merge (see Problem 2). | `SY-A_bay_head_real.png` vs `SY-A_screen_today_real.png` | Overhead `(0..611, 4..95)`, side frames `(18..593, 20..749)`, towers `(0..55, 70..425)` and `(555..611, 70..425)` |
| Cradle sits on the deck (not floating) | Bright-grey cradle (`medL 132.3`) floated below the hull on stub legs dangling over black void | **FAIL (BLOCKING).** Turntable top now touches the hull keel and is properly darkened (`medL 58.0` vs hull `medL 63.6`), **but the pedestal and front diagonal braces still float over empty sky**: the central pedestal ends in mid-air inside an open hole in the lattice floor (`22 px` of open blue sky directly beneath it), and both front diagonal brace struts extend outside the inner keel rails and terminate in empty air short of the front cross-truss (see Problem 1). | `SY-A_bay_head_real.png` (`SY-A_screen_head_real.png`) | Pedestal `(257..354, 493..551)` over empty sky gap `(257..354, 551..572)`; dangling front struts `(182..235, 492..573)` and `(376..429, 492..573)` (screen `(+654, +218)`) |
| Stars crisp (not fuzzy) | `93.72%` pure-black void dotted with `262` fuzzy white blobs up to `9x6` and `7x9` pixels wide | **PASS.** Baked `4096x2048` battle nebula (`0.0%` black `<= 4` pixels, deep blue-slate `medL 15.2..46.7`) with `ST-B` pinpoint stars and `px = deg_to_rad(_camera.fov) / 1080.0`. Across `59,674` clean open-sky pixels in 8 truss-free windows, zero fuzzy blobs remain: all 30 detected stars (`> bg + 3`) are crisp `1x1` to `2x2` px pinpoints (max area `4 px`, max peak contrast `+13.2 L`). | `SY-A_bay_head_real.png` | 8 clean open-sky windows from `(90..160, 95..175)` to `(236..372, 618..695)` |
| Damaged docked ship cold drives (r1 note 4, non-blocking) | `_install_damage()` did not zero G4 engine level on damaged docked ships | **PASS (code verified).** `_install_damage()` now calls `_fx.set_engine(_ship_key, 0.0)` at `flagship_podium.gd:469`. Capture still tests an undamaged `135/135` hull only. | `SY-A_bay_head_real.png` + code audit | Stern `(45..95, 315..415)` |
| Storm center pinch & `alt0` dark eye (r1 note 5, non-blocking) | Tiny `~10x6 px` polar dipole at vortex center on close shots; slightly dark eye on `alt0` | **UNCHANGED (non-blocking).** `world_planet.gd` was not edited between r1 and r2b; still a clean PASS on Check (4). | `storm_*_close_head.png` | Center pinch `(632..648, 354..366)`; `alt0` eye `(610..670, 340..380)` |

## Checklist Summary (Checks 1 to 5)

- **(1) Run 1 items:** **3 PASS, 1 FAIL.** Lens smear is gone, stars are crisp pinpoints on the baked battle nebula, and the gantry fits `611x749` (though merging with `main` will re-crop it at `1044x771`), **but the cradle pedestal and front diagonal struts still float in empty sky inside the lattice floor opening.**
- **(2) Shipyard bay (real hulls, scale/lighting, battle sky, clipping):** **PASS on hull, lighting, battle sky, and no hull clipping; FAIL on floating cradle and merge-with-main framing.** Real installed `V16_37` Vigil cruiser is cleanly framed (`x = 50..566`) with `Look.apply` battle lighting (spires no longer clipped to white: `maxRGB [217, 169, 156]` vs `[255, 255, 255]` in `today`), battle nebula sky + Hollow Sun behind, and zero hull/gantry 3D clipping (verified at 6x zoom: bow muzzle ends at `x = 566`, immediately left of the vertical post at `x = 567`).
- **(3) Docked ships show NO stern flare or engine glow bleeding through the gantry:** **PASS.** Both detached yellow-green engine billboards visible in `SY-A_bay_today_real.png` at `(95..180, 310..370)` (`maxRGB [255, 222, 235]`) are 100% gone in `SY-A_bay_head_real.png` at `(45..95, 315..415)`, with zero glow bleed anywhere around the stern or gantry, and `_install_damage()` now also sets `_fx.set_engine(_ship_key, 0.0)`.
- **(4) Great storm (visible, sized/placed, banded, soft-edged):** **PASS.** All 6 pairs (`alt0`, `alt2`, `p0`, `full` and `close`) replace `today`'s flat solid orange-rust oval blob with a well-placed, softly edged banded vortex with spiral lanes, pale collar, trailing wake eddies, and sun-lit relief shading, with zero branch-cut seam (`midline_dy 1.78..1.93` vs control `1.93..2.00`).
- **(5) Anything new that got worse vs today:** No new visual regressions introduced by PR #3149 on planets or hull lighting. Note that `SY-A_screen_head_real.png` shows the older pre-PR-#3229 shipyard layout (narrower `611x749` bay, visible `V16_37` code label, repeated `"Hull already full."` hints) solely because `f97d92e4` is 58 commits behind `main` `176e293a`; however, merging `f97d92e4` onto `main` `176e293a` will trigger Problem 2 below.

## Problems

### 1. Blocking (Check 1c & Check 2): Cradle pedestal and front diagonal braces still float over empty space in the slipway lattice

- **Shot:** `SY-A_bay_head_real.png` (`611x749`) and `SY-A_screen_head_real.png` (`1920x1080`).
- **Pixel box:**
  - Floating central pedestal base: `(257..354, 493..551)` in `SY-A_bay_head_real.png` (`(911..1008, 711..769)` in `SY-A_screen_head_real.png`), sitting directly above `22 px` of unbroken blue nebula sky at `(257..354, 551..572)` (`RGB ~(35, 48, 67)`, `L ~ 46.5`) before the front cross-truss at `y = 573..609`.
  - Dangling front diagonal brace tips: `(182..235, 492..573)` on the left and `(376..429, 492..573)` on the right (`(836..889, 710..791)` and `(1030..1083, 710..791)` on `SY-A_screen_head_real.png`). Both struts pass outward past the inner keel rails (`x = -0.9` and `+0.9`) and stop dead in open blue sky short of the front cross-truss (`z = 1.4`).
- **Likely cause:** `godot/ui/campaign/flagship_podium.gd`, `_build_gantry()` (lines 411 to 427):
  - Lines 412 to 415 place keel rails at `sx in [-side, -0.9, 0.9, side]` (`width 0.24`, inner rails spanning `|x| in [0.78, 1.02]`) and cross-trusses at `z in [back, -1.0, 1.4, 3.8]` (`width 0.22`, spanning `z in [-1.11, -0.89]` and `[1.29, 1.51]`), leaving a wide open `1.8 x 2.4` bay-unit hole centered on `(0, floor_y, 0)` with no deck structure underneath the cradle.
  - Line 423 places the tapered pedestal `props.cyl(0.32, table_y - floor_y, 0.5, 16)` at `(0, (table_y + floor_y) * 0.5, 0)` (bottom radius `0.5`), completely inside that empty hole.
  - Lines 424 to 426 place the 4 diagonal braces from `d * 1.0` to `d * 1.6` at 45 deg, so their bottom feet land at `(+-1.131, floor_y + 0.1, +-1.131)`, missing both the inner keel rails (`|x| = 0.9`) and the front cross-truss (`z = 1.4`).
- **Fix direction:** Put structural deck support directly under `(0, floor_y, 0)` (for example, a cross-truss at `z = 0.0` plus a plated turntable foundation pad spanning `x = -0.9..+0.9` between the keel rails, or a central keel spine truss at `x = 0.0`), and anchor the 4 diagonal brace feet directly onto the keel-rail / cross-truss intersections (`Vector3(+-0.9, floor_y + 0.1, -1.0)` and `Vector3(+-0.9, floor_y + 0.1, 1.4)`).

### 2. Blocking before merge (Check 1b & Check 2): Merging PR #3149 onto current `main` (`176e293a`) will immediately re-crop the overhead gantry, crane, and lights

- **Shot:** `SY-A_screen_today_real.png` (`1920x1080`, bay rect `(350..1394, 196..967)`, `1044x771`, `aspect 1.354`) vs `SY-A_screen_head_real.png` (`1920x1080`, bay rect `(654..1265, 218..967)`, `611x749`, `aspect 0.816`).
- **Pixel box:** Top of the bay viewport on `main` (`(350..1394, 196..320)` in `SY-A_screen_today_real.png`; top edge `y = 0` in `SY-A_bay_today_real.png`).
- **Likely cause:** `godot/ui/campaign/flagship_podium.gd`, `framing_distance()` (lines 337 to 349), `_frame()` (lines 352 to 358), and `_build_gantry()` (lines 390 to 396).
  - PR #3229 (`01cdcc902`, already on `main` `176e293a`) widened the shipyard bay column from `611x749` (`aspect 0.816`) to `1044x771` (`aspect 1.354`).
  - `_build_gantry()` explicitly sized the bay (`top = 3.1`, `floor_y = -1.7`, `side = 3.0`) for the old portrait aspect (`"sized to the bay's own portrait view (fov 30 at about 0.8 wide, pitch 18)"`).
  - Because `_camera.keep_aspect = Camera3D.KEEP_HEIGHT` and `framing_distance()` shrinks as `aspect` widens (from `13.65` bay units at `aspect 0.816` down to `8.55` bay units at `aspect 1.354`), merging `f97d92e4` into `main` `176e293a` projects `top_back (-3..3, 3.1, -3.6)` to `y = -145 px`, `top_front` to `y = -196 px`, and both tower beacons to `y = -131 px`, cropping the entire overhead gantry, roof plates, crane trolley, running lights, and floodlights back off the top of the frame.
- **Fix direction:** Merge `main` into the PR branch and adjust `_frame()` (or `framing_distance()` / `_build_gantry()` height & camera pull-back) so the overhead gantry rail, running lights, crane, and deck stay cleanly inside the `1044x771` landscape viewport as well as compact layouts, then re-capture on the merged head.

### 3. Non-blocking polish (Check 2): Crane trolley grazes the upper-left rim of the Hollow Sun

- **Shot:** `SY-A_bay_head_real.png` (`611x749`).
- **Pixel box:** Crane trolley `(405..469, 45..94)` and overhead cross-truss overlapping the top-left golden accretion arc of the Hollow Sun `(430..549, 70..154)` (shadow core `(467..507, 88..129)`).
- **Likely cause:** `godot/ui/campaign/flagship_podium.gd`, `_bay_sky()` (line 286, `sun_dir := (forward + right * 0.13 + up * 0.19).normalized()`) and `_build_gantry()` (line 437, crane trolley at `cx = 1.3`). Lowering `up` slightly (around `0.13` to `0.15`) or shifting `cx` slightly left frames the entire Hollow Sun cleanly inside the open upper-right bay window.

### 4. Non-blocking polish (Check 4): Tiny vortex-center singularity pinch on close storm shots, and dark eye on pale sage-green `alt0`

- **Shot:** `storm_alt0_close_head.png`, `storm_alt2_close_head.png`, `storm_p0_close_head.png` (`1280x720`).
- **Pixel box:** Center dipole pinch `(632..648, 354..366)` (`center_max_grad 5.92..6.07` vs `body_p99_grad 2.00..2.64`; invisible on `full` shots); `alt0` dark eye `(610..670, 340..380)` (`eye_medL 12.0`, `eye_minL 4.1`, `mean RGB (21.3, 11.2, 5.3)` vs `belt_medL 57.3`).
- **Likely cause:** `godot/world/world_planet.gd` (bake shader, lines 702 to 711): `lanes` and `storm_relief` are not damped to `0` as `sdw -> 0` (leaving a small `atan` singularity), and `deep = warm * vec3(0.62, 0.55, 0.52)` darkens `alt0`'s core strongly. Same minor note as r1; not a blocker.

## Note for Ryan

The gas giant storm, battle sky, crisp stars, and cold docked engines all look great now, and the top-edge smear is completely gone.
Hold the merge for one quick fix: the turntable pedestal and its front legs still hang over an open hole in the bay floor, and the bay camera needs to be updated for the wider shipyard screen already on main so the top gantry does not get cut off again.
