# Neon Look Review: Issue #3120 Galaxy Box Edge (PR #3126, c0428b53)

Verdict: PASS
Model: gemini-4-neon

Refs #3120. Report only (no game, tool, or asset edits).
PR reviewed: #3126 head `c0428b53` (`claude/project-thread-r7xt38`) vs merge base `main` `27eb7e2d`.
PC relay inspected: `rcbailey12/voidsworn-relay-2` branch `pc-out-3120r1` (`7c2e37fd`), folder `look_20261206_r1_c0428b53` (**c0428b53 PC look, not installed**).
Size choice sheet inspected: `rcbailey12/voidsworn-relay` branch `pc-in-3120size` (`e975857`), file `in/3120r1_galaxy_size_choice_before_A_B.jpg` (cloud lavapipe preview, not installed).

The PC crops verdict is **PASS** on the box-edge and blend fix itself: PR #3126 completely removes the glowing rectangle and corners seen on `main` `27eb7e2d`, with clean elliptical falloff into gas and stars and zero fleet-sheet regression. The remaining items below are a size recommendation (**Pick B: 12 to 14 degrees** once Ryan chooses on the A/B sheet) and capture-framing / coverage gaps in the test script and relay, not defects in the sky shader or baked galaxy plates.

---

## Problems and Capture Gaps Found

### 1. Galaxy reads too small to register as a landmark at battle camera 170 (size tuning, not an edge defect)
- **Picture:** `galaxy_crops/head/deep_head_c170.png`, `galaxy_crops/head/deep_head_c170_crop.png` (c0428b53 PC look, not installed); `in/3120r1_galaxy_size_choice_before_A_B.jpg` panel A (cloud preview, not installed).
- **Region / Camera:** `deep`, camera `170` (`2560x1440`, FOV 45 deg).
- **Pixel box:** Bright spiral body `x=[341..471], y=[180..255]` (`130x75 px`) in `deep_head_c170_crop.png` (`x=[1630..1760], y=[180..255]` in full `2560x1440`, 5.1% of screen width); soft outer arms fit inside `x=[315..485], y=[165..265]` (`~170x100 px`, roughly one single hex cell across at cam 170).
- **Likely cause (file and function on the PR):** Double shrink between `godot/world/sky/gen_sky_assets.py` (`build_p1_galaxy()`, raising `FRAME_SCALE` from `0.55` to `0.82` with squared elliptical fade `FADE_START = 0.30, FADE_END = 0.90`, shrinking the visible spiral to ~67% of the plate) and `godot/world/world_sky.gd` (`GALAXY_WIDTH_MIN_DEG = 7.0`, `GALAXY_WIDTH_MAX_DEG = 9.5`, read in `place_landmarks()`, shrinking the plate itself to ~52% of `15.6..17.6 deg`). Together they cut the visible spiral diameter to ~35% of control. Updating to **Pick B (12 to 14 deg)** only requires raising `GALAXY_WIDTH_MIN_DEG`/`GALAXY_WIDTH_MAX_DEG` in `godot/world/world_sky.gd` and matching the range check in `godot/world/test/galaxy_edge_check.gd` (`_run()`).

### 2. Dead-star capture pushes more than 80% of the galaxy off the top edge of the frame (capture script framing)
- **Picture:** `galaxy_crops/head/deadstar_head_c170.png`, `galaxy_crops/head/deadstar_head_c170_crop.png`, `galaxy_crops/head/deadstar_head_c170_crop_x8.png` (c0428b53 PC look, not installed).
- **Region / Camera:** `deadstar`, camera `170` (`2560x1440`).
- **Pixel box:** Only a clipped sliver of the bottom spiral arm appears at the top edge `x=[485..615], y=[0..45]` in `deadstar_head_c170_crop.png` (`x=[1774..1904], y=[0..45]` in full `2560x1440`); the dead-star lensing shell occupies `x=[1400..2200], y=[120..360]` right over the requested galaxy screen point `(1689.6, 216.0)`.
- **Likely cause (file and function on the PR):** `godot/world/galaxy_edge_shots.gd` (`_run()`, hardcoded `var at := Vector2(0.66, 0.15)` with `--at` not parsed on `c0428b53`). That screen target sits behind the 3D dead-star lensing shell, which refracts the smaller `4.45 deg` half-width galaxy above `y = 0`. (On control `deadstar_control_c170_crop.png`, the old `8.56 deg` half-width galaxy was huge enough to spill into both `x=[420..800], y=[0..220]` and `x=[220..520], y=[190..320]`; all of that boxy spillover is gone on head, and the visible top sliver fades cleanly, but the full dead-star perimeter is not inside the frame. Note: the worker already reported fixing `--at` and `_save()` error handling in local unpushed commit `a7b05156`.)

### 3. Relay coverage gaps: third board type, cam 26 fleet sheets, and galaxy behind visible ships (capture harness gaps, not shader bugs)
- **Picture:** `fleet_sheets/fleet_{deep,frontier,nebula,boneyard,world,storm}.jpg` and `galaxy_crops/head/*.png` (c0428b53 PC look, not installed).
- **Region / Camera:** `frontier`, `nebula`, `boneyard`, `world`, `storm`, `deep` at camera `170` (no camera `26` sheets present in `fleet_sheets/`).
- **Pixel box:** Full `2436x3256` fleet sheets (`216` ship cells across 6 skies, `diffs.json` max MAD `0.016/255`, mean `0.000/255`).
- **Likely cause (file and function):**
  1. `godot/bench/look_bench.gd` (`_fleet_part()`) files non-170 `--fleet-cams` radii under `part = "fleet_cam"`, which the stock sheet composer ignores, so `fleet_sheets/` contains `cam 170` only.
  2. In `look_bench`, the seeded galaxy bearing sits outside the tight ship cells (hence `0.000` diff between `27eb7e2d` and `c0428b53`), while `godot/world/galaxy_edge_shots.gd` (`_run()`) hides all ships (`for v in b.views.values(): v.visible = false`) and only captures `deep` and `deadstar`. Consequently, this relay verifies zero fleet/sky regression across 6 skies, but does not include a third galaxy-visible board type or a ships-on frame with the galaxy directly behind hulls.

---

## Detailed Check Results (Head `c0428b53` vs Control `27eb7e2d`, Native Size)

### 1. Box Edge Check (`c0428b53 PC look, not installed`)
- **Deep (`deep_control_c170_crop.png` vs `deep_head_c170_crop.png`, plus `_crop_x8.png`):** **PASS.**
  - On control `27eb7e2d`, a large tilted glowing rectangle spans `x=[150..643], y=[0..417]` in `deep_control_c170_crop.png` (`x=[1439..1932], y=[0..417]` full frame), with obvious straight boundaries on the lower-right (`x=[570..640], y=[250..417]`), upper-left (`x=[150..270], y=[0..220]`), and lower-left (`x=[150..570], y=[220..417]`) and four visible corners.
  - On head `c0428b53`, inside the full `270x135 px` plate envelope around peak `(400, 216)` (`x=[265..535], y=[148..284]`), **no straight edge, corner, or rectangular falloff is visible** at x1, x2.5, x3, x8, or in Sobel gradient inspection. All gradients outside the spiral arms belong strictly to organic sky gas and stars.
  - Note on `deep_head_c170_crop_x8.png`: multiplying the deep-region nebula gas (sRGB ~35 to 55/255) by 8 clips the central nebula swath (`x=[150..650], y=[0..480]`) to solid white in both control and head; inspecting x2.5 and x3 stretches alongside Sobel edges confirms zero hidden edge or box contour inside that region.
- **Deadstar (`deadstar_control_c170_crop.png` vs `deadstar_head_c170_crop.png`, plus `_crop_x8.png`):** **PASS on visible pixels (framing clipped).**
  - Control's boxy spillover across `x=[420..800], y=[0..220]` and `x=[220..520], y=[190..320]` is completely gone.
  - Head's visible lower arm sliver at `x=[485..615], y=[0..45]` shows soft organic dust and arm falloff with zero straight edge or corner, though >80% of the galaxy is refracted above `y = 0` by the dead-star lensing shell (Problem 2 above).

### 2. Blend Check
- **Deep (`deep_head_c170.png`, `deep_head_c170_crop.png`):** **PASS.** The galaxy sits naturally inside the dark indigo/plum gas and behind the foreground ST-B star field (pinpoint stars sit cleanly over the galaxy arms and outskirts at crop `(457, 198)`, `(377, 152)`, `(406, 267)`). Radial mean brightness around `(400, 216)` falls smoothly and monotonically (`115.3` in `r=0..30 px`, `69.6` in `30..60`, `49.9` in `60..90`, `44.6` in `90..120`, `40.8` in `120..150`, `36.7` in `150..180`, matching background `35.8` in `180..220`). No halo ring, no seam, no banding, and no flat patch. Shrinking `galaxy_support_radius` also removes control's oversized `fore_dust` darkening patches outside the plate (`x=[510..660], y=[0..150]` and `x=[400..560], y=[380..480]` in `deep_control_c170_crop.png`).
- **Deadstar and third board type:** Only the bottom sliver (`x=[485..615], y=[0..45]`) is visible on `deadstar` (soft warm-rust blend, no seam or halo), and no third galaxy-visible board type is present in this relay (Problems 2 and 3). Because `world_sky.gd` runs the exact same linear elliptical galaxy shader on all regions without per-region edge branches, shader risk is very low, but the next PC pass (after Ryan's A/B size pick and `a7b05156`) should grab one unclipped `deadstar` shot (`--at 0.25,0.14`) plus one brighter sky (`frontier` or `nebula`).

### 3. Ships-On Check (`fleet_sheets/`, `c0428b53 PC look, not installed`)
- **Result:** **PASS (zero regression at cam 170; cam 26 and galaxy-behind-hull framing not in relay).**
- Across all 6 sheets (`fleet_deep.jpg`, `fleet_frontier.jpg`, `fleet_nebula.jpg`, `fleet_boneyard.jpg`, `fleet_world.jpg`, `fleet_storm.jpg`; 36 ships x 6 skies = 216 stills at cam 170), `diffs.json` reports mean MAD `0.000/255` and max MAD `0.016/255` (`I14_23` and `D9_23` on `fleet frontier`), well below the `2.00` tolerance. Every faction's hulls, silhouettes, lighting, and reflections read cleanly with zero sky shift.
- Because the fixed galaxy drops the lifted outer rectangle and keeps peak brightness (~205/255) confined to the small ivory bulge while arms sit at ~85 to 130/255, it is strictly quieter behind hulls than `main` `27eb7e2d` and will not fight ship readability.

### 4. Size Call (`gal_half_w_deg`)
- **Quoted JSON values (`galaxy_crops/`):**
  - Control (`27eb7e2d`, `deep_control_c170.json` and `deadstar_control_c170.json`): `gal_half_w_deg = 8.56165027618408` deg (full plate width `17.12 deg`, ~520 px at 1440p FOV 45).
  - Head (`c0428b53`, `deep_head_c170.json` and `deadstar_head_c170.json`): `gal_half_w_deg = 4.45206212997437` deg (full plate width `8.90 deg`, ~270 px plate; bright visible spiral ~130 px = `4.3 deg`, soft arms ~170 px = `5.6 deg`).
- **Size call:** **Too small at camera 170.** Because `gen_sky_assets.py` reframed the disc from `0.55` to `0.82` with a squared elliptical fade while `world_sky.gd` simultaneously halved the plate width from `15.6..17.6 deg` to `7.0..9.5 deg`, the visible spiral shrank to about one single hex wide (~35% of its old linear width). At cam 170 it reads as a faint minor smudge instead of a hero spiral landmark. Raising the plate width to **12 to 14 degrees** compensates for the `0.82` reframing so the visible spiral lands back in the ~6.5 to 8.5 degree sweet spot (~2 hexes across) while keeping the entire soft fade inside the plate.

### 5. Size Choice Picture (`in/3120r1_galaxy_size_choice_before_A_B.jpg`, `pc-in-3120size` `e975857`)
- **Size pick: B (12 to 14 degrees).**
- **Reasons:**
  1. **Matches Ryan's Dec 3 brief at battle distance:** On the top whole-frame cam 170 row, **A (7 to 9.5 deg)** barely fills one hex cell and vanishes easily against the hex grid and asteroids, whereas **B (12 to 14 deg)** spans roughly two hexes, stays clearly smaller and calmer than BEFORE (`15.6..17.6 deg` at `0.55` scale, ~4+ hexes), and reads immediately as a prominent, detailed spiral galaxy.
  2. **Preserves 100% of the box-edge fix:** Inspecting panel B's full-size close crop at x1 and stretched x3 shows the exact same soft elliptical falloff into gas and stars with zero straight edge, corner, or halo, because the edge fix lives in the `0.82` plate and linear elliptical shader rather than the angular size.
  3. **Minimal, low-risk change:** Switching PR #3126 from A to B only edits `GALAXY_WIDTH_MIN_DEG` / `GALAXY_WIDTH_MAX_DEG` in `godot/world/world_sky.gd` and the width assertion in `godot/world/test/galaxy_edge_check.gd`, with no texture rebake needed.

---

## Note for Ryan

The rectangular box around the galaxy is completely gone and the spiral now blends smoothly into the background gas and stars with no impact on the ships.
At normal battle zoom the current build (A) shrank the galaxy a bit too small (about one hex wide), so I recommend **B (12 to 14 degrees)** so it stays smaller than before while still reading clearly as a spiral galaxy.
