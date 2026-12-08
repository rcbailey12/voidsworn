# Neon Look Review: Issue #3062 Battle Lighting Packet (run 4 / LIGHT3062R6B, da58dba4)

**Verdict: FIX FIRST**
Model: gemini-4-neon

- **Item:** Issue #3062 (battle lighting packet), run 4 (re-queued as `LIGHT3062R6B` on new tools after the earlier R6 attempt was stopped): hulk scorch floor fix and report FAIL gate over `1.5x`. Head `da58dba45305653b551eb9026f0d2e347f875abf` on `claude/project-thread-9dojgv` (stacked draft PR #3166 into PR #3089's branch `claude/project-thread-n0nthd`) vs control `main` `ccc4cc79f4885d5a322cde9189218695a53f3d36`, using `OPUS3062R3_LIGHT.bat` from `da58dba4`.
- **Relay packet:** **COMPLETE.** Relay branch `pc-out-3062r6b` (`rcbailey12/voidsworn-relay-2`) at `2b846a3487a67141a8807a538f17f513c9a62bb6`, folder `light_20261207_r6b_da58dba4`. `README_pc.md` confirms launch arg and `status.txt` slot checkout head both match `da58dba45305653b551eb9026f0d2e347f875abf`, `Expected files: summary.md. Missing: none. Pictures 296, md files 1. queue failed: False; done.txt: PASS`. `summary.md` reports `Verdict: COMPLETE. Hulk rows over 1.5x control: 0. Issue 3020 boxes at 3% or more: 0.` All 26 steps in `returns.txt` exited `rc=0`; `head/script_errors.txt` and `control/script_errors.txt` are empty; `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.
- **Prior review:** Read `contrib/neon/reviews/look_3062_light_r3.md` (`d2aae16b`, `FIX FIRST`) and compared against r4 relay pictures (`pc-out-3062r4` at `c67b073777c13737e2cfa10aafbc1b1f015807ad`, folder `light_20261207_r4_0342df83`).
- **Why FIX FIRST:** Check 1 (derelict black share `<= 1.5x`) and Check 2 (probe fill elevation) now **PASS** by wide margins, and all Check 4 lighting/deck/`#3020` checks hold with zero regressions. However, Check 3 (**FAIL, blocking**) shows that PR #3166's run 4 scorch floor clamp in `godot/assets/ships/a4_props.gd` overshoots to pure white `(1.0, 1.0, 1.0)` whenever a hull's base albedo is already at the `0.005` floor, **completely erasing the scorch pattern (zero darkening and zero hue shift)** on Hullbreaker (`HK_corsair`) and Sunward (`HK_voidsworn`) derelicts and washing out Meridian (`HK_hegemony`). In addition, `DECALS/1779_station_T2.png` (Check 4, non-blocking for default play since `DECALS` is opt-in off) still shows zero visible decal on the framed station cylinder.

## Check 1: Dark Derelicts at Camera 26 (r4 vs r6b, target `<= 1.5x` control)

**PASS (numerically).** All four cam-26 derelict boxes dropped from `1.74x..3.70x` in r4 down to `0.11x..0.32x` of control on `max RGB <= 4` share, and box/body `<= 3` pixel counts dropped to `0.06x..0.36x` of control (well inside the `1.5x` ceiling). Every box passes on pure-black share, though see Check 3 below for why the fix overshot and stripped the scorch.

| Row & box (cam 26, `1280x720`) | Control (`ccc4cc79`) `<=4` share (px) | r4 (`d2aae16b`) `<=4` share (px, ratio) | r6b (`da58dba4`) `<=4` share (px, ratio) | Box `<=3` px: ctrl / r4 / r6b (r6b ratio) | Above-caption body (`y<620`) `<=3` px: ctrl / r4 / r6b (r6b ratio) | Status (`<= 1.5x`) |
|---|---|---|---|---|---|---|
| `HK_corsair_new__c26` hulk `(280..850, 200..390)` | `7.24%` (`7,846/108,300`) | `17.10%` (`18,521/108,300`, `2.36x`) | **`0.83%`** (`896/108,300`, **`0.11x`**) | `5,636` / `11,741` / **`356`** (**`0.06x`**) | `6,967` / `14,223` / **`449`** (**`0.06x`**) | **PASS** |
| `HK_corsair_new__c26` aft `(265..560, 140..360)` | `12.70%` (`8,242/64,900`) | `22.05%` (`14,310/64,900`, `1.74x`) | **`1.57%`** (`1,019/64,900`, **`0.12x`**) | `6,344` / `10,223` / **`417`** (**`0.07x`**) | (same frame as above) | **PASS** |
| `HK_voidsworn_new__c26` hulk `(320..800, 220..340)` | `3.48%` (`2,002/57,600`) | `12.84%` (`7,398/57,600`, `3.70x`) | **`1.11%`** (`639/57,600`, **`0.32x`**) | `640` / `5,253` / **`94`** (**`0.15x`**) | `1,672` / `6,691` / **`116`** (**`0.07x`**) | **PASS** |
| `WF1_wreck_field_new__c26` left `(10..460, 180..380)` | `3.50%` (`3,153/90,000`) | `11.02%` (`9,917/90,000`, `3.15x`) | **`0.84%`** (`759/90,000`, **`0.24x`**) | `1,114` / `3,951` / **`134`** (**`0.12x`**) | `2,400` / `5,761` / **`864`** (**`0.36x`**) | **PASS** |

Additional tone stats inside the same boxes (control / r4 / r6b):
- `HK_corsair` hulk: `<= 12` `25.6% / 36.3% / 6.4%`, median luma `16.8 / 12.8 / 42.9`, `p5` `3.0 / 2.2 / 6.9`.
- `HK_corsair` aft: `<= 12` `30.6% / 39.0% / 10.0%`, median luma `13.7 / 11.6 / 37.2`, `p5` `2.1 / 2.2 / 5.5`.
- `HK_voidsworn` hulk: `<= 12` `26.3% / 42.2% / 15.3%`, median luma `35.0 / 22.8 / 36.6`, `p5` `4.2 / 2.2 / 6.0`.
- `WF1` left: `<= 12` `23.3% / 45.0% / 13.6%`, median luma `19.7 / 10.9 / 22.5`, `p5` `4.1 / 3.1 / 6.0`. (Top-right loose slab `(750..1020, 60..280)` is unchanged from r4 at `0.00% <= 4`, `med 43.5` vs `82.0` control.)

## Check 2: Probe Fill Directions Across Every Board Type (`head/probe.txt`)

**PASS.** Every board type keeps the fill at `+11.8 deg` above the board plane (`y = +0.204`) and the key at `+7.5 deg` above (`y = +0.130`). `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.

| Board type (`head/probe.txt`) | Key direction (`toward`) & elevation | Fill direction (`toward`) | Fill elevation (`asin(y)`) | Status |
|---|---|---|---|---|
| Dead-star board (`landmark deadstar`) | disc `(0.910, +0.130, -0.394)` (`+7.5 deg`); sky `(0.635, +0.130, 0.761)` (`+7.5 deg`) | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |
| Planet map (`landmark planet`) | `(-0.624, +0.130, 0.771)` (`+7.5 deg`) | `(+0.791, +0.204, -0.577)` | **`+11.8 deg`** | **PASS** |
| Open map, backdrop planet (`landmark planet`) | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `(-0.619, +0.204, -0.759)` | **`+11.8 deg`** | **PASS** |
| No landmark | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |

`LookFront` on the planet map reports `toward (0.000, +0.809, +0.588)` (`+54.0 deg`), `energy 0.552`, `spec 1.05`.

## Check 3: Hullbreaker and Sunward Hulk Scorch Survival (r4 vs r6b)

**FAIL (BLOCKING). Plain verdict: the burn pattern does NOT read as scorch at all. On both Hullbreaker and Sunward hulks, the scorch pattern is completely erased (not even a hue shift survives).**

![HK_corsair r4 vs r6b native crop](look_3062_light_r6b_crop_1.png)
![HK_voidsworn r4 vs r6b native crop](look_3062_light_r6b_crop_2.png)
![WF1 wreck field r4 vs r6b native crop](look_3062_light_r6b_crop_3.png)

- **Hullbreaker (`HK_corsair_new__c26.png`, box `(280..850, 200..390)` and aft `(265..560, 140..360)`, `look_3062_light_r6b_crop_1.png`):**
  - Visually, the entire Corsair hull reads as a **clean, unscorched, bright rusty-red and lavender-patched live ship with its lights switched off** (compare `HK_corsair_new__c26.png` against the live `12_C14s_23__c26.png`), with zero dark charred patches anywhere from nozzles to bow. Even at battle camera `c170` (`HK_corsair_new__c170.png` and `HK0_graveyard_new__c170.png`), all Corsair hulks pop bright rusty red against the graveyard instead of reading as charred wrecks.
  - Quantitatively, isolating the exact scorch-patch pixels lifted by `> 8` sRGB levels between r4 and r6b (`54,079 / 108,300` px = `49.9%` of the hulk box): inside those formerly charred patches, median luma jumped **`4.26x` above control** (`8.3` ctrl / `6.1` r4 -> **`35.2`** r6b; mean RGB `(18.4, 10.5, 9.3)` ctrl -> `(59.5, 34.5, 30.6)` r6b), matching the unburnt red paint's exact hue (`R/G = 1.72` burnt vs `1.69` unburnt; `R/B = 1.94` burnt vs `1.97` unburnt). On the aft box, burnt-patch median luma jumped **`4.01x` above control** (`7.5` ctrl / `5.8` r4 -> `30.0` r6b).
- **Sunward (`HK_voidsworn_new__c26.png`, box `(320..800, 220..340)`, `look_3062_light_r6b_crop_2.png`):**
  - Visually, the mottled dark charcoal burn patches that gave the Sunward wreck its burnt look in control and r4 are 100% gone, replaced by a completely uniform, flat dark olive-brown/bronze finish from engine bell to bow and up all four spires.
  - Quantitatively, inside the lifted scorch patches (`18,603 / 57,600` px = `32.3%` of the box), median luma jumped **`3.03x` above control** (`10.6` ctrl / `6.6` r4 -> **`32.0`** r6b). Comparing burnt patches against unburnt hull pixels in the same box (`31.1` r6b), **scorch contrast collapsed from `0.20` (control) and `0.21` (r4) to `1.03` (r6b)** (zero darkening), with identical RGB ratios (`burnt (36.1, 31.6, 29.0)` `R/G 1.14, R/B 1.24` vs `unburnt (34.3, 30.1, 27.5)` `R/G 1.14, R/B 1.25`: zero hue shift).
- **Wreck field (`WF1_wreck_field_new__c26.png`, box `(10..460, 180..380)`, `look_3062_light_r6b_crop_3.png`) and Meridian (`HK_hegemony_new__c26.png`, box `(350..950, 120..440)`):**
  - `WF1` cleanly eliminates the r4 black crush on the Sunward wreck behind the Meridian cruiser, but the Sunward hull has zero burn pattern and the Meridian cruiser's cool charcoal soot blotches are weakened. On `HK_hegemony_new__c26.png`, burnt-vs-unburnt scorch contrast weakened from `0.39` (control) / `0.27` (r4) to **`0.74`** (r6b).

## Problems and Round-4 Code Diagnosis

### 1. Blocking (Check 3): Hulk scorch floor clamp collapses `burn_dark()` to pure white `(1.0, 1.0, 1.0)`, erasing all scorch on Hullbreaker and Sunward hulks

- **Rows, cameras, frames, pixel boxes:**
  - `head/props/props/HK_corsair_new__c26.png`, cam `26`, hulk `(280..850, 200..390)` and aft `(265..560, 140..360)`; also visible at cam `170` on `HK_corsair_new__c170.png`, `HK0_graveyard_new__c170.png`, and top-right `(720..1160, 0..125)` of `HK_chorus_new__c26.png`.
  - `head/props/props/HK_voidsworn_new__c26.png`, cam `26`, hulk `(320..800, 220..340)`.
  - `head/props/props/WF1_wreck_field_new__c26.png`, cam `26`, left `(10..460, 180..380)` and `HK_hegemony_new__c26.png`, cam `26`, `(350..950, 120..440)`.
- **Root cause (file, function, lines, and values on PR #3166 head `da58dba4`):**
  1. In `godot/assets/ships/a4_props.gd`, `derelict()` (lines 755-763) dims Hullbreaker (`wreck_soot 0.7`, `scorch_col [0.09, 0.06, 0.045]`) and Sunward (`wreck_soot 0.55`, `scorch_col [0.10, 0.08, 0.07]`) paint to `effective_luma` `~0.0015..0.0049` linear, so `into_band(..., HULK_BAND)` (line 762, `HULK_BAND = Vector2(0.005, 0.045)`) clamps their unburnt base albedo right onto the floor `base_y = 0.005`.
  2. Line 786 then passes `min_mul = clampf(band.x / maxf(base_y, 1e-5), 0.0, 1.0)` into `burn_texture()`. Whenever `base_y <= 0.00526` (every floor-clamped Hullbreaker and Sunward hull material), `min_mul >= 0.9506`, and `burn_texture()` line 808 (`var step := ceilf(clampf(min_mul, 0.0, 1.0) * 20.0 - 1e-4) / 20.0`) rounds `step` up to **`1.00`**.
  3. In `burn_dark(sc, min_luma)` (lines 834-846), once `min_luma == 1.0`, clamping scaled channels to `1.0` leaves `y < 1.0` for any non-white color, and line 845 (`l = l.lerp(Color.WHITE, clampf((min_luma - y) / maxf(1.0 - y, 1e-6), 0.0, 1.0))`) evaluates `clampf((1.0 - y) / (1.0 - y), 0.0, 1.0) = 1.0`, returning **pure white `Color(1.0, 1.0, 1.0)`**. A multiplicative `detail_albedo` in `[0, 1]^3` cannot have linear luma `1.0` and retain any hue shift: pure white is the unique solution, so `g.colors` on line 816 becomes `[WHITE, WHITE, WHITE, WHITE]`, making `BLEND_MODE_MUL` a complete no-op.
- **Why the earlier fix and unit check did not catch it:**
  - The run 4 commit (`9dfde0ea4`) tried to enforce the same `0.005` floor on both unburnt base albedo (`into_band`) and post-scorch albedo (`base_y * burn_dark`), leaving zero luminance headroom (`0.005 / 0.005 = 1.0`) for a multiplicative burn texture. The author's comment on line 805 assumed `burn_dark()` would retain a hue shift at the floor, missing that the white-lerp on line 845 collapses any hue to `(1, 1, 1)` at `min_luma = 1.0`.
  - The new guard in `godot/assets/ships/test/station_size_check.gd` (`_hulk_checks()`, lines 374-388) only checks `effective_luma * linear_luma(ramp.colors[0]) >= HULK_BAND.x - 2e-4`, without asserting that `ramp.colors[0]` stayed darker than white.
- **Smallest change expected to fix it:**
  - In `godot/assets/ships/a4_props.gd`, keep unburnt hull base albedo at `HULK_BAND.x = 0.005` (so Hullbreaker does not brighten further) and give burnt scorch its own lower floor `const SCORCH_FLOOR := 0.0015` linear (~10x to 15x brighter than r4's `0.00012..0.00018`, enough to keep shadowed broadsides well inside `<= 1.5x` control: empirically `0.0015` linear maps to `~16..18/255` sRGB median in burnt zones vs `4/255` black threshold), while capping `min_mul` at `<= 0.35` so `burn_dark()` never approaches white:
    - Line 786: replace `clampf(band.x / maxf(base_y, 1e-5), 0.0, 1.0)` with `clampf(SCORCH_FLOOR / maxf(base_y, 1e-5), 0.0, 0.35)`. At `step = 0.30..0.35`, Corsair (`burn_dark` linear `y = 0.30..0.35`) and Sunward retain a real ~3:1 linear darkening (~1.7x-2x sRGB contrast) plus their warm charred soot hue, restoring the burnt-hulk look at both `c26` and `c170`.
  - In `godot/assets/ships/test/station_size_check.gd` (`_hulk_checks()`, lines 384-386), check both `y >= PROPS.SCORCH_FLOOR - 2e-4` and `PROPS.linear_luma(ramp.colors[0]) <= 0.40` so a scorch ramp can never silently collapse to white again. Re-run `derelict_floor_probe.gd` and `OPUS3062R3_LIGHT.bat` to verify both `<= 1.5x` black share and visible scorch contrast.

### 2. Failed Check 4 (non-blocking for default play since `DECALS` is opt-in off, still unfixed from r2/r3): `DECALS/1779_station_T2.png` still shows no decal on the camera-facing station cylinder

- **Row, camera, frame, pixel box:** `head/postfx/DECALS/1779_station_T2.png` (`1280x458`, `640x360` OFF left vs ON right at `y=0..360`), station cylinder box `(200..420, 75..235)`: pixel diff OFF vs ON is **`mean 0.0001`, `0/35,200` pixels `> 5`, `max 1`** (matching `head/decal_diff.txt`: `PANE_DIFF station_cylinder mean 0.000 over5 0/35200 max 1`). Expanding to `(170..470, 55..260)` gives `0/61,500` pixels `> 5` (`max 1`), and the entire central station cylinder and ring deck `(160..480, 60..240)` has `0` pixels `> 5`. (`head/postfx/DECALS/1779_asteroid.png` continues to pass with 3 visible scorch/plasma marks: `upper (180..300, 15..95)` `350 px > 5, max 132`; `left (20..160, 130..245)` `286 px > 5, max 37`; `center (180..380, 100..260)` `691 px > 5, max 164`.)
- **Root cause (file, function, lines, and values on PR #3166 head `da58dba4`):**
  - `godot/fx/terrain_scorch.gd`: `station()` (lines 74-105, filter on line 98 `(hit["normal"] as Vector3).y <= 0.3`) and `top_hit()` (lines 109-128, ray segment straight down from `b.end.y + 0.5` to `b.position.y - 0.5`). Every station decal is restricted to upward-facing horizontal roofs (`normal.y > 0.3`).
  - `godot/bench/battle_post_fx_bench.gd`: `_action_stills()` (line 251 `_frame(station.global_position, 64.0, 0.75)`), which frames the mid-height vertical wall of `station_T2`'s central cylinder drum (`normal.y ~ 0`), cropping the drum's top roof above `y = 0` of the viewport.
- **Why earlier fixes did not reach it:**
  - The r3 edit (`d2aae16b`) replaced per-mesh downward rays (which flipped back-face normals) with multi-mesh `top_hit()` requiring outward `normal.y > 0.3`, fixing hidden/back-face decals on roofs, but never added lateral wall rays or reframed the bench camera onto a roof/ring deck. Run 4 (`9dfde0ea4`, `da58dba45`) did not edit `terrain_scorch.gd` or `battle_post_fx_bench.gd`.
- **Smallest change expected to fix it:**
  - Either add a horizontal/radial inward ray pass in `godot/fx/terrain_scorch.gd` (`station()`, around lines 96-105) targeting the outer cylinder wall at `bounds.get_center().y` and accepting outward lateral hits (`absf((hit["normal"] as Vector3).y) <= 0.5`) so at least one scorch/plasma decal stamps on the station's visible drum wall, OR adjust `_frame(station.global_position, ...)` in `godot/bench/battle_post_fx_bench.gd` line 251 (and `pane_diff` box) to show a stamped horizontal roof/ring deck.

## Check 4: Regressions Check (Key Elevation, Dorsal Decks, `#3020` Boxes, Other Props, Highlights)

**PASS on all non-scorch items (zero regressions from r4; note `HK_hegemony` scorch washout and `DECALS/1779_station_T2.png` above).**

1. **Key elevation (`+7.5 deg` above plane):** Confirmed in `head/probe.txt` (`y = +0.130` on all four board types) and across all 8 `head/look_light/moments/*.png` frames.
2. **Dorsal decks on dead-star and planet rows (`head/look_light/moments/`, `960x589`):** All 8 frames are **pixel-identical to r4** (`0` pixels differing by `> 5`, `max diff 0`):
   - `l3062_ds_V16_37__c26.png`: dorsal deck `(435..525, 225..315)` `med 44.5` (`p5 24.6`, `0.00% <= 4`, `0.00% >= 250`) vs `49.9` (`p5 21.0`) control.
   - `l3062_ds_I15_11__c26.png`: starboard pod `(505..580, 230..315)` `med 141.2`, port pod `(400..470, 210..290)` `med 122.8` (`0.00% <= 4`, `0.00% >= 250`).
   - `l3062_pl_V16_37__c26.png`: deck `(435..525, 225..315)` `med 52.6` vs `53.0` control (`0.11% <= 4`, `0.00% >= 250`).
   - `l3062_pl_I15_11__c26.png`: starboard pod `med 177.8` vs `179.2` control (`0.06% >= 250`), port pod `med 108.6` vs `128.7` control (`p5 46.7`, `0.00% <= 4`).
   - Both `c170` dead-star and planet frames hold crisp silhouette separation (`<= 0.015% >= 250`, `0` pure-black pixels).
3. **Five `#3020` black boxes and `O1_37` turret (`head/fleet_c26/fleet/world/`, `1920x1080`):** Both frames are **pixel-identical to r4** (`0` pixels `> 5`, `max diff 0`), all five boxes far under `3%`:
   - `C14s_23_nozzle_cone`: **`0.34%`** (`7/2,035`) vs `14.05%` control
   - `C14s_23_fluted_nozzle_core`: **`0.58%`** (`7/1,200`) vs `20.42%` control
   - `O1_37_upper_left_overhang_fold`: **`0.08%`** (`18/22,800`) vs `9.11%` control
   - `O1_37_lower_right_metal_groove`: **`0.00%`** (`0/20,400`) vs `7.31%` control
   - `O1_37_upper_right_bay`: **`0.00%`** (`0/11,200`) vs `5.29%` control
   - `33_O1_37__c26.png` lower-right turret `(950..1450, 600..950)` `<= 3`: **`3,302 px` (`1.89%`)** vs `8,588 px` (`4.91%`) control.
4. **Stations and other props (`ST1..ST5`, `HH1`, `HK_hegemony`, `HK0`, `HK_deathless`, `HK_chorus`, `HK_ithar`):**
   - `ST1..ST5` (`c170` and `c26`): **pixel-identical to r4** (`0` pixels `> 5`, `max diff 0`); zero black pockets (`ST1` `0.01% <= 4`, `ST2` `0.00%`, `ST3` `0.00%`, `ST4` `0.02%`, `ST5` array `(200..520, 235..400)` `0.36% <= 4`), body `<= 3` stays `0.99x` to `1.26x` control.
   - `HH1_hole_19hex_new__c26`: box `(640..940, 220..360)` `<= 4` dropped from `7.35%` (r4) to **`0.15%`** (vs `6.15%` control) because the tucked Sunward hulk lost its scorch; body `<= 3` is `463` vs `1,226` control (`0.38x`).
   - `HK_hegemony_new__c26`: box `(350..950, 120..440)` `<= 4` dropped from `2.16%` (r4) to **`0.21%`** (vs `1.41%` control), body `<= 3` `106` vs `1,623` (`0.07x`), with softer scorch mottling as noted in Check 3.
   - `HK0_graveyard_new__c170`: field `(130..1240, 180..620)` `<= 4` `0.00%`, body `<= 3` `3,180` vs `3,180` (`1.00x`); visually the four Corsair hulks in the graveyard now stand out bright red due to Check 3.
   - `HK_deathless`, `HK_chorus`, `HK_ithar`: their own hulls are **pixel-identical to r4** (the only pixel diffs in `HK_chorus_new__c26` and `HK_deathless_new__c26` come from neighboring Corsair/Hegemony hulks peeking in at the frame corners); body `<= 3` stays `0.08x..1.02x` control.
5. **Blown highlights (`max RGB >= 250`):** Zero regressions vs r4 across all 27 `props` frames (`<= 0.005%`, `44 px` max on `HH1` identical to r4), all 8 `look_light` frames (`<= 0.015%`, identical to r4), and both `fleet_c26` frames (`0.000%` on `12_C14s_23`, `0.013%` / `264 px` specular glints on `33_O1_37`, identical to r4).

## Check 5: Anything New

- **Collateral graveyard impact from Check 3:** Because `burn_dark()` collapsed to white on Hullbreaker hulks, every Hullbreaker wreck in `HK_corsair_new__c170.png`, `HK0_graveyard_new__c170.png`, and the top-right corner `(720..1160, 0..125)` of `HK_chorus_new__c26.png` now reads bright red like a live ship rather than a burnt derelict. Fixing Check 3 fixes all of these together.
- **Minor capture note (non-blocking):** In `head/postfx/DECALS/1779_station_T2.png`, the `ROUND 1` banner fade and peripheral ships/debris (`x < 160` and `x > 480`) sit at slightly different animation frames between the OFF (left) and ON (right) panes; this does not affect the station cylinder measurement box `(200..420, 75..235)`.

## Ship Geometry and Reference-Image Check (Board Dec 8 rule)

- **Reference images:** Issue #3062 is a battle lighting and derelict-material packet (not a ship build PR) and **names no ship reference images** (no concept art, Ryan's picks, or forged ship sheets). Its visual baselines are control `main` (`ccc4cc79`) and run 3 (`d2aae16b`). `status.txt` confirms the same 49 installed hulls as control, and PR #3166 makes zero ship mesh edits.
- **Cam-26 turret-base, bow, and plate-edge check on ships visible in this packet (all geometry identical to control `ccc4cc79`):**
  - `12_C14s_23__c26.png` (`1920x1080`, Hullbreaker cruiser): aft turret base `(760..890, 445..520)` and forward turret base `(1015..1140, 445..525)` sit on solid armour deck pads (not vents, grates, or louvres); bow `(1200..1345, 470..640)` and hull flanks keep the existing installed patchwork geometry with no PR #3166 mesh change.
  - `l3062_pl_V16_37__c26.png` and `l3062_ds_V16_37__c26.png` (`960x589`, Sunward Vigil): gun mounts `(420..565, 225..345)` sit on solid dorsal/sponson armour pads (not vents or grates); bow `(325..405, 340..445)` and dorsal plate courses `(380..595, 165..380)` meet flush with no stacked bow plate boxes and no short-stopping armour courses.
  - `l3062_pl_I15_11__c26.png` and `l3062_ds_I15_11__c26.png` (`960x589`, Glasswright Prism): twin blown-glass hulls `(300..660, 145..445)` and bow tips `(295..465, 345..445)` have smooth continuous ribs with no turret-on-grate, stacked bow boxes, or short-stopping armour plates.
  - `33_O1_37__c26.png` (`1920x1080`, objective hull): turret/citadel `(950..1450, 600..950)` and upper deck `(200..1600, 200..700)` match control geometry verbatim.
- **Scope note for Ryan's bar groups below:** `Ships`, `Effects`, and `Sound and screens` are marked `n/a` because PR #3166 edits no ship geometry, this narrow `LIGHT3062R6B` run captures no weapon/explosion/wisp/shockwave effects (only lighting and opt-in terrain decals), and it touches no audio or UI.

## Ryan's bar

### All visuals

1. FAIL: Hullbreaker (`HK_corsair_new__c26`) and Sunward (`HK_voidsworn_new__c26`) derelicts lost all scorch and read as unscorched live red paint or flat bronze instead of realistic battle-charred wrecks; live ship landmark lighting (`look_light`, `fleet_c26`) passes.
4. PASS: Hulk plating, interiors, and shadowed broadsides read cleanly with zero black crush (`0.83%` to `1.57%` `<= 4`, `0.11x` to `0.32x` control).
5. PASS: No explosion or slice-in-half regression in this narrow lighting run; opt-in terrain scorch marks on `1779_asteroid.png` read cleanly as impact craters (note `1779_station_T2.png` still shows no decal on the framed cylinder).
7. FAIL: Erased scorch on `HK_corsair` and `HK_voidsworn` leaves uniform unburnt hull paint over dead wrecks, breaking visual cohesion; live hulls and stations pass.
12. PASS: Hex and model scale are unchanged from control across all cam-170 and cam-26 frames.
14. FAIL: At zoomed-in cam 26, `HK_corsair_new__c26` reads like an unlit live `C14s_23` and `HK_voidsworn_new__c26` reads as uniform flat bronze-grey with zero scorch mottling; live hulls (`C14s_23`, `O1_37`, `V16_37`, `I15_11`) and stations (`ST1` to `ST5`) pass.

### Ships

n/a

### Effects

n/a

### Sound and screens

n/a
