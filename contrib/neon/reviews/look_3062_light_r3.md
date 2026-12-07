# Neon Look Review: Issue #3062 Battle Lighting Packet (r3 / LIGHT3062R4, d2aae16b)

**Verdict: FIX FIRST**

- **Item:** Issue #3062 (battle lighting packet), run 3 narrow re-look (executed as `LIGHT3062R4` after R3 hit solo GPU-wait timeouts), head `d2aae16b` on `claude/project-thread-9dojgv` (stacked draft PR #3166 into PR #3089's branch `claude/project-thread-n0nthd`) vs control `main` `ccc4cc79`, using `OPUS3062R3_LIGHT.bat` from PR #3166 tip `0342df83`. No gas wisps or timing steps in this narrow run.
- **Relay packet:** **COMPLETE.** Relay branch `pc-out-3062r4` (`rcbailey12/voidsworn-relay-2`) at `c67b073777c13737e2cfa10aafbc1b1f015807ad`, folder `light_20261207_r4_0342df83`. `README_pc.md` reports `Expected files: summary.md. Missing: none. Pictures 296, md files 1. queue failed: False; done.txt: PASS`; `summary.md` reports `Verdict: COMPLETE` and `Bench failures: None logged`; all 25 steps in `returns.txt` exited `rc=0`; `head/script_errors.txt` and `control/script_errors.txt` are both empty; `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.
- **Prior review:** Read `contrib/neon/reviews/look_3062_light_r2.md` (`f39cd4bb`, verdict `FIX FIRST`) on `neon/issue-3062-light-r2-look`.
- **Pixel coordinate convention:** `(x0..x1, y0..y1)` is in native image pixels from top-left (`1280x720` with `1280x670` above-caption body on `props`, `960x589` with `960x540` body on `look_light`, `1920x1080` on `fleet_c26`, `1280x458` with two `640x360` OFF/ON panes at `y=0..360` on `postfx`).

## Check 1: Run 2 Dark-Derelict Blockers at Camera 26 (r2 vs r3, target `<= 1.5x` control)

All four r2 hulk boxes **still FAIL** the `1.5x` ceiling against control (`1.74x` to `3.70x` on `max RGB <= 4` share; `2.04x` to `4.00x` on above-caption body `<= 3` pixel count). `HK_corsair` barely moved (`-0.13 pp`), `HK_voidsworn` got slightly worse (`+0.28 pp`), and `WF1` closed less than a third of its gap (`13.85% -> 11.02%`).

| Row & box (cam 26, `1280x720`) | Control (`ccc4cc79`) `<=4` share (px) | r2 (`f39cd4bb`) `<=4` share (ratio) | r3 (`d2aae16b`) `<=4` share (px, ratio) | Box `<=3` px: r3 vs ctrl (ratio) | Body `<=3` px: ctrl / r2 / r3 (r3 ratio) | Status (`<= 1.5x`) |
|---|---|---|---|---|---|---|
| `HK_corsair_new__c26` hulk `(280..850, 200..390)` | `7.24%` (`7,846/108,300`) | `17.23%` (`2.38x`) | **`17.10%`** (`18,521/108,300`, **`2.36x`**) | `11,741` vs `5,636` (`2.08x`) | `6,967` / `14,146` (`2.03x`) / **`14,223`** (**`2.04x`**) | **FAIL** |
| `HK_corsair_new__c26` aft `(265..560, 140..360)` | `12.70%` (`8,242/64,900`) | `22.25%` (`1.75x`) | **`22.05%`** (`14,310/64,900`, **`1.74x`**) | `10,223` vs `6,344` (`1.61x`) | (same frame as above) | **FAIL** |
| `HK_voidsworn_new__c26` hulk `(320..800, 220..340)` | `3.48%` (`2,002/57,600`) | `12.56%` (`3.61x`) | **`12.84%`** (`7,398/57,600`, **`3.70x`**) | `5,253` vs `640` (`8.21x`) | `1,672` / `6,685` (`4.00x`) / **`6,691`** (**`4.00x`**) | **FAIL** |
| `WF1_wreck_field_new__c26` left `(10..460, 180..380)` | `3.50%` (`3,153/90,000`) | `13.85%` (`3.95x`) | **`11.02%`** (`9,917/90,000`, **`3.15x`**) | `3,951` vs `1,114` (`3.55x`) | `2,400` / `8,122` (`3.38x`) / **`5,761`** (**`2.40x`**) | **FAIL** |

*(Note: `summary.md` reports `HK_voidsworn_hulk` ratio as `3.69x` from rounded percentages `12.84 / 3.48`; exact pixel ratio `7,398 / 2,002` is `3.70x`.)*

## Check 2: Probe Fill Directions Across Every Board Type (`head/probe.txt`)

**PASS.** The r2 planet-fill blocker is fixed: every board type now places the fill at `+11.8 deg` above the board plane (`y = +0.204`), and every key stays at `+7.5 deg` above (`y = +0.130`). `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.

| Board type (`head/probe.txt`) | Key direction (`toward`) & elevation | r2 fill elevation | r3 fill direction (`toward`) | r3 fill elevation | Status |
|---|---|---|---|---|---|
| Dead-star board (`landmark deadstar`) | disc `(0.910, +0.130, -0.394)` (`+7.5 deg`); sky `(0.635, +0.130, 0.761)` (`+7.5 deg`) | `+11.8 deg` | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |
| Planet map (`landmark planet`) | `(-0.624, +0.130, 0.771)` (`+7.5 deg`) | `-15.0 deg` (FAIL) | `(+0.791, +0.204, -0.577)` | **`+11.8 deg`** | **PASS (FIXED)** |
| Open map, backdrop planet (`landmark planet`) | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `-14.8 deg` (FAIL) | `(-0.619, +0.204, -0.759)` | **`+11.8 deg`** | **PASS (FIXED)** |
| No landmark | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `+11.8 deg` | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |

`LookFront` on the planet map reports `toward (0.000, +0.809, +0.588)` (`+54.0 deg`), `energy 0.552`, `spec 1.05`.

## Problems (FIX FIRST)

### 1. Blocking (Check 1): Three dark derelict rows at cam 26 still crush shadowed broadsides to pure black (`1.74x` to `3.70x` control)

- **Rows, cameras, frames, and pixel boxes (`head/props/props/` vs `control/props/props/`, `1280x720`):**
  - `HK_corsair_new__c26.png`, cam `26`, step `168`, hulk box `(280..850, 200..390)` and aft hull `(265..560, 140..360)`: `<= 4` sits at **`17.10%`** (`18,521 px`, **`2.36x`** control `7.24%`) in the hulk box and **`22.05%`** (`14,310 px`, **`1.74x`** control `12.70%`) in the aft hull box; `<= 12` is `36.3%` vs `25.6%` (`med 12.8` vs `16.8`); body `<= 3` is `14,223` vs `6,967` (`2.04x`). Visually the aft third and lower shadowed side of the Corsair hulk still collapse into a black band with lost plating.
  - `HK_voidsworn_new__c26.png`, cam `26`, step `184`, hulk box `(320..800, 220..340)`: `<= 4` sits at **`12.84%`** (`7,398 px`, **`3.70x`** control `3.48%`, worse than r2's `12.56%`); box `<= 3` is `5,253` vs `640` (`8.21x`); `<= 12` is `42.2%` vs `26.3%` (`med 22.8` vs `35.0`); body `<= 3` is `6,691` vs `1,672` (`4.00x`). Visually the Sunward mid-hull broadside still reads as a near-black bar compared with control's readable grey plating.
  - `WF1_wreck_field_new__c26.png`, cam `26`, step `216`, left hulk box `(10..460, 180..380)`: `<= 4` sits at **`11.02%`** (`9,917 px`, **`3.15x`** control `3.50%`); box `<= 3` is `3,951` vs `1,114` (`3.55x`); `<= 12` is `45.0%` vs `23.3%` (`med 10.9` vs `19.7`); body `<= 3` is `5,761` vs `2,400` (`2.40x`). Visually the Sunward hulk behind the diagonal Meridian wreck and the Meridian wreck's shadowed lower flank still lose panel detail into black; the top-right loose wreck slab `(750..1020, 60..280)` sits at `med 43.5` vs `82.0` on control (`0.00% <= 4`).
- **Likely cause (file and function on PR #3166):**
  1. **PR #3166's r3 `FRONT` tweak held specular flat while only raising diffuse, which has near-zero effect on burnt soot materials:** In `godot/render/look.gd` (`FRONT`, line 102) and `godot/render/look_rim.gd` (`_configure_front()`, line 61), PR #3166 raised `FRONT.share` from `0.06` to `0.08` (`energy 0.414 -> 0.552`) while cutting `FRONT.spec` from `1.4` to `1.05`, deliberately keeping `share * spec = 0.084` constant. However, in `godot/assets/ships/a4_props.gd` (`derelict()`, lines 709 to 786, and `burn_texture()`, lines 798 to 811), `corsair` (`wreck_soot 0.7`, `scorch_col [0.09, 0.06, 0.045]`) and `voidsworn` (`wreck_soot 0.55`, `scorch_col [0.10, 0.08, 0.07]`) clamp base albedo into `HULK_BAND = (0.005, 0.045)` linear and then multiply `detail_albedo` (`BLEND_MODE_MUL`, `dark = sc * 2.5`, linear `~0.012..0.05`) over 59% to 65% of the UV sheet. On those scorched patches, linear diffuse reflectance `(albedo * detail * (1 - metallic))` drops to `~0.0001..0.002`, so `+0.138` diffuse energy adds less than `1/255` sRGB (explaining why `HK_corsair` moved only `-0.13 pp` and `HK_voidsworn` did not improve at all). The r1 -> r2 jump (`30.4% -> 17.23%` and `27.5% -> 12.56%`) came from `LookFront` **specular** (`F0 ~ 0.016..0.15`), which r3 left completely unchanged.
  2. **Key bearing shift on `frontier` turns these three flanks into full self-shadow:** In `godot/bench/look_bench.gd` (`_world()`, line 439), passing `"key_light": _bench_key()` aims the key at `frontier`'s sky Hollow Sun instead of `control`'s fixed `V2_KEY_DIR`, putting the camera-facing broadsides of `HK_corsair`, `HK_voidsworn`, and `WF1` in full shadow. Because `LookFront` is the only camera-side light hitting those faces (and moving the planet fill from `-15 deg` to `+11.8 deg` lifted `WF1`'s upward-tilted pieces together with the newly added `"wreck_bit"` meta in `godot/render/look_rim.gd` `FRONT_PROP_METAS` line 155, while slightly reducing fill on `HK_voidsworn`'s downward-angled flank), closing the remaining gap without blowing out live hulls needs either a dedicated `LOOK.FRONT_LAYER`-only fill boost (separate from `RIM_LAYER`/`RIM_SOFT_LAYER` live hulls) with higher specular/energy, or a higher `FRONT.spec` tested against `C14s_23`/`O1_37`/`I15_11` (all currently `<= 0.06% >= 250`).

### 2. Failed Check 4 (non-blocking for default play since `DECALS` is opt-in off, still unfixed for r3 target): `DECALS/1779_station_T2.png` still shows no decal on the camera-facing station cylinder

- **Row, camera, frame, and pixel box:** `head/postfx/DECALS/1779_station_T2.png` (`1280x458`, `640x360` OFF left vs ON right at `y=0..360`), station cylinder box `(200..420, 75..235)`: pixel diff between OFF and ON is **`mean 0.0004`, `0/35,200` pixels `> 5`, `max 1`** (matching `head/decal_diff.txt`: `PANE_DIFF station_cylinder mean 0.001 over5 0/35200 max 1`). Expanding to the entire visible station region `(170..470, 55..260)` also gives **`0` pixels `> 5`, `max 3`, `mean 0.0041`**. (Note: `head/postfx/DECALS/1779_asteroid.png` still reads cleanly with three visible scorch/plasma marks: `upper_rock (180..300, 15..95)` `278 px > 5, max 70`; `left_rock (20..160, 130..245)` `286 px > 5, max 37`; `center_rock (180..380, 100..260)` `691 px > 5, max 164`.)
- **Likely cause (file and function on PR #3166):** In `godot/fx/terrain_scorch.gd` (`station()`, lines 74 to 105, and `top_hit()`, lines 109 to 127), every sample ray casts straight down (`-Vector3.UP`) and rejects any hit whose outward normal has `(hit["normal"] as Vector3).y <= 0.3` (horizontal top roofs only). In `godot/bench/battle_post_fx_bench.gd` (`_action_stills()`, line 142), `_frame(station.global_position, 64.0, 0.75)` frames the mid-height vertical wall of `station_T2`'s central cylinder drum (`normal.y ~ 0`), with the drum's top roof cropped off above `y=0` of the viewport. Because `station()` only stamps horizontal top faces, all three decals land off-frame on the upper roof or on roofs outside the framed cylinder, never on the camera-facing vertical cylinder wall. Fixing it requires either casting lateral/side rays onto the outer cylinder wall in `terrain_scorch.gd` (`station()`) or framing a top deck surface in `battle_post_fx_bench.gd` (`_action_stills()`).

## Check 3: Key Elevation and Run 2 Passes (No Regressions)

**PASS.** Every r2 pass held or improved, with zero new black pockets and zero blown highlights (`max RGB >= 250`).

1. **Key elevation (`+7.5 deg` above plane):** Confirmed in `head/probe.txt` across all four board types (`y = +0.130`) and visually across all 8 `head/look_light/moments/*.png` frames.
2. **Dorsal decks on dead-star and planet rows (`head/look_light/moments/` vs `control/look_light/moments/`, `960x589`):**
   - `l3062_ds_V16_37__c26.png`: dorsal deck `(435..525, 225..315)` `med 44.5` (`p5 24.6`, `0.00% <= 4`, `0.00% >= 250`) vs `49.9` (`p5 21.0`) control (up slightly from `43.7` in r2); clean golden-amber dorsal lighting and soft spire shadows.
   - `l3062_ds_I15_11__c26.png`: starboard pod `(505..580, 230..315)` `med 141.2`, port pod `(400..470, 210..290)` `med 122.8` (`0.00% <= 4`, `0.00% >= 250`), matching r2 cleanly with soft bridge cast shadow.
   - `l3062_ds_V16_37__c170.png` and `l3062_ds_I15_11__c170.png`: crisp silhouette separation against the disc (`V16_37` tight hull `71.7` vs `74.9` ctrl; `I15_11` body `97.1` vs `99.2` ctrl; `0.00% <= 4`).
   - `l3062_pl_V16_37__c26.png`: deck `med 52.6` vs `53.0` ctrl (`0.11% <= 4`, `0.00% >= 250`).
   - `l3062_pl_I15_11__c26.png`: starboard pod `med 177.8` vs `179.2` ctrl (`0.06% >= 250`), shadowed port pod `med 108.6` vs `128.7` ctrl (`p5 46.7`, `0.00% <= 4`, up slightly from `107.0` in r2).
3. **Five `#3020` black boxes and `O1_37` turret (`head/fleet_c26/fleet/world/`, `1920x1080`):**
   - All five `#3020` boxes improved further below `3%` (`head/black_boxes_*.txt`):
     - `C14s_23_nozzle_cone`: **`0.34%`** (`7/2,035`) vs `14.05%` control (`0.59%` in r2)
     - `C14s_23_fluted_nozzle_core`: **`0.58%`** (`7/1,200`) vs `20.42%` control (`1.00%` in r2)
     - `O1_37_upper_left_overhang_fold`: **`0.08%`** (`18/22,800`) vs `9.11%` control (`0.10%` in r2)
     - `O1_37_lower_right_metal_groove`: **`0.00%`** (`0/20,400`) vs `7.31%` control
     - `O1_37_upper_right_bay`: **`0.00%`** (`0/11,200`) vs `5.29%` control
   - `33_O1_37__c26.png` lower-right turret `(950..1450, 600..950)` `<= 3` improved further to **`3,302 px` (`1.89%`)** vs `6,564 px` in r2 and `8,588 px` (`4.91%`) on control (whole frame `28,140` vs `46,130` control).
4. **Non-blocker props (`ST1..ST5`, `HH1`, `HK_hegemony`, `HK0`, `HK_deathless`, `HK_chorus`, `HK_ithar` at cams `170` and `26`):**
   - `ST1..ST5` cam 26: zero black pockets (`ST1` `0.07% <= 4`, `ST2` `0.00%`, `ST3` `0.10%`, `ST4` arm `0.00%`, `ST4` dock `0.00%` / `p5 18.0` vs `9.5` ctrl, `ST5` array `(200..520, 235..400)` `0.36% <= 4` down from `0.48%` in r2, `ST5` left hull `0.20%`); body `<= 3` stays `0.99x` to `1.26x` control.
   - `HH1_hole_19hex_new__c26`: box `(640..940, 220..360)` `<= 4` `7.35%` vs `6.15%` ctrl (`1.20x`), body `<= 3` `1,095` vs `1,226` (`0.89x`, improved from `1,473` in r2).
   - `HK_hegemony_new__c26`: box `(350..950, 120..440)` `<= 4` `2.16%` vs `1.41%` ctrl (down from `2.46%` in r2), body `<= 3` `1,484` vs `1,623` (`0.91x`).
   - `HK0_graveyard_new__c170`: field `(130..1240, 180..620)` `<= 4` `0.00%`, body `<= 3` `3,180` vs `3,180` (`1.00x`).
   - `HK_deathless`, `HK_chorus`, `HK_ithar` at cam 26: body `<= 3` `0.51x`, `0.50x`, `1.02x` control. Every prop row at cam `170` stays `1.00x` to `1.01x` control.
5. **Blown highlights (`max RGB >= 250`):** `0.000%` to `0.009%` across all 27 `props` frames, `0.000%` to `0.015%` across all 8 `look_light` frames, and `0.000%` on both `fleet_c26` frames (`12_C14s_23`, `33_O1_37`).

## Check 5: Anything New

- No new visual regressions in `look_light`, `props`, `fleet_c26`, or `postfx/DECALS`.
- Minor bookkeeping notes (non-blocking):
  - `summary.md` line 5 still prints `Everything ran with PC_GPU_MODE=solo` from `tools/pc/jobs/light_3062r3_report.js`, whereas `LIGHT3062R4` ran with shared GPU claims (`head/props.txt`: `GPU: acquired shared claim`) since run 3 drops timing.
  - On `postfx/DECALS/1779_station_T2.png` and `1779_asteroid.png`, the ON (right) pane triggers the Admiral Roderic Vex hail toast `(10..190, 48..92)` while the OFF (left) pane does not, so full-pane diffs must exclude HUD regions (as `pane_diff.gd` already does on the cylinder box).
