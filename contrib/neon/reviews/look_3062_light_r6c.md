# Neon Look Review: Issue #3062 Battle Lighting Packet (run 5 / LIGHT3062R6C, 6f730a2d)

**Verdict: PASS**
Model: gemini-4-neon

- **Item:** Issue #3062 (battle lighting packet) with the run 5 hulk scorch clamp fix (`neon/issue-3062-r5`, fast-forwarded into PR #3166). Head `6f730a2d4dfc63469ec9ed02be905cbf9b2462ae` on `claude/project-thread-9dojgv` vs control `main` `f571a1f41f0f3f0a890ea396e626e710d476ffd4`, using `OPUS3062R3_LIGHT.bat` from `6f730a2d`.
- **Relay packet:** **COMPLETE.** Relay branch `pc-out-3062r6c` (`rcbailey12/voidsworn-relay-2`) at `2a33a57894af4661a6d0bea31087354aba4a685d`, folder `light_20261208_r6c_6f730a2d`. `README_pc.md` confirms launch arg and `status.txt` slot checkout head both match `6f730a2d4dfc63469ec9ed02be905cbf9b2462ae` (`matches the pin: True`), `Expected files: summary.md. Missing: none. Pictures 296, md files 1. queue failed: False; done.txt: PASS`. `summary.md` reports `Verdict: COMPLETE. Hulk rows over 1.5x control: 0. Issue 3020 boxes at 3% or more: 0.` All 25 steps in `returns.txt` exited `rc=0`; `head/script_errors.txt` and `control/script_errors.txt` are empty; `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.
- **Prior review:** Read `contrib/neon/reviews/look_3062_light_r6b.md` (PR #3346, `da58dba4`, `FIX FIRST`) and compared native-size frames against the `r6b` relay packet (`pc-out-3062r6b` at `2b846a3487a67141a8807a538f17f513c9a62bb6`, folder `light_20261207_r6b_da58dba4`).
- **RULEBOOK 6.9a check:** **PASS.** No plain untextured code-shape visual effect (untextured sphere, quad, or particle blob) appears anywhere in the 296 captured frames; all visible ship, station, derelict, plume, and asteroid-decal surfaces use authored meshes/textures (hex board lines are board drawing under 6.9a).
- **Why PASS:** The run 5 clamp fix (`BURNT_BASE_FLOOR = 0.008`, `SCORCH_FLOOR = 0.0024`, `SCORCH_MAX_MUL = 0.35` in `godot/assets/ships/a4_props.gd`) resolves the `r6b` white-scorch blocker cleanly. All three burnt-metal hulks (`HK_corsair`, `HK_voidsworn`, `HK_hegemony`) now read as darkened, hue-shifted scorch on the plating with zero white/washed-out scorch, Check 1 stays well under `1.5x` control on every derelict row (`0.05x` to `0.97x` on `<= 4`, `0.04x` to `0.55x` on `<= 3`) with no scorch crushed to solid black on shadowed broadsides, `probe.txt` holds `+11.8 deg` fill elevation across all four board types, and all lighting, dorsal-deck, `#3020` box, station, and highlight checks hold with zero regressions. Note that opt-in `DECALS/1779_station_T2.png` (off by default in battle) remains unchanged with no visible mark on the framed cylinder and is tracked below as a non-blocking follow-up with file/function diagnosis.

## (A) Hulk Scorch Reads (r6b vs r6c at native size)

**PASS.** All three burnt-metal derelicts read plainly as darkened, hue-shifted scorch on the plating, with zero white or washed-out scorch anywhere.

![HK_corsair r6b vs r6c native crop](look_3062_light_r6c_crop_1.png)
![HK_voidsworn r6b vs r6c native crop](look_3062_light_r6c_crop_2.png)
![HK_hegemony r6b vs r6c native crop](look_3062_light_r6c_crop_3.png)

- **`HK_corsair` (`HK_corsair_new__c26.png`, `look_3062_light_r6c_crop_1.png`): YES.**
  - Visually, the r6b clean live-red hull is gone: warm burnt-umber and mahogany scorch bands now mottle the aft hull under the radar dish `(360..480, 210..330)`, the midship scrap plates between both funnels `(540..660, 215..325)`, the darkened bow nose plates `(800..900, 310..375)`, and the forward lower flank `(660..810, 265..365)`, while unburnt rusty-red and tan plates remain clearly brighter and every seam/rivet reads cleanly inside the burn.
  - Quantitatively in the hulk box `(280..850, 200..390)`: `39,585/108,300` px (`36.6%`) darkened by `> 5` luma vs r6b. Inside scorched zones, median luma dropped from `44.7` (r6b) to **`28.8`** (r6c) with warm soot hue shift (`mean RGB (54.6, 24.9, 18.2)`, `R/G = 2.19`, `R/B = 3.00`, `B/G = 0.73`), contrasting clearly against unburnt plating at `med 53.9` (`mean RGB (84.6, 48.5, 43.2)`, `R/G = 1.74`, `R/B = 1.96`, `B/G = 0.89`; scorch-to-unburnt contrast restored from `0.96` in r6b to **`0.53`**). The aft box `(265..560, 140..360)` shows the same restoration (`med 28.6` burnt vs `51.6` unburnt, `R/B = 3.11` vs `2.16`). No white or washed-out scorch anywhere.
- **`HK_voidsworn` (`HK_voidsworn_new__c26.png`, `look_3062_light_r6c_crop_2.png`): YES.**
  - Visually, the r6b flat uniform bronze-grey hull is replaced by clear mottled warm-charcoal burn patches along the engine collar, aft and midship flanks, bow armor, and all four cathedral spires, while unburnt bronze-grey deck sections stay distinctly lighter and all panel ribs, vents, and porthole frames remain readable.
  - Quantitatively in the hulk box `(320..800, 220..340)`: `15,880/57,600` px (`27.6%`) darkened by `> 5` luma vs r6b. Inside scorched zones, median luma dropped from `32.8` (r6b) to **`21.3`** (r6c) with warm soot shift (`mean RGB (27.0, 20.7, 17.7)`, `R/G = 1.30`, `R/B = 1.53`, `B/G = 0.85`), vs unburnt plating at `med 40.1` (`mean RGB (43.3, 38.2, 35.1)`, `R/G = 1.13`, `R/B = 1.23`, `B/G = 0.92`; scorch-to-unburnt contrast restored from `1.06` in r6b to **`0.53`**). No white or washed-out scorch anywhere.
- **`HK_hegemony` (`HK_hegemony_new__c26.png`, `look_3062_light_r6c_crop_3.png`): YES.**
  - Visually, the softened r6b plating regains crisp, darkened cool blue-charcoal scorch blotches across the mid-forward barrel and aft citadel block, cleanly separated from lighter steel-grey unburnt armor courses while keeping panel grooves readable.
  - Quantitatively in `(350..950, 120..440)`: `20,223/192,000` px (`10.5%`) darkened by `> 5` luma vs r6b. Inside scorched zones, median luma dropped from `22.1` (r6b) to **`13.8`** (r6c) with cool soot hue (`mean RGB (13.3, 16.1, 21.9)`, `B/G = 1.36`, `R/B = 0.61`, matching control's `B/G = 1.36`), vs unburnt plating at `med 26.0` (`mean RGB (26.0, 29.2, 36.3)`, `B/G = 1.24`, `R/B = 0.72`; contrast **`0.53`**). No white or washed-out scorch anywhere.

## (B) Check 1: Dark Derelicts at Camera 26 and Shadowed-Broadside Check (r6b vs r6c, target `<= 1.5x` control)

**PASS.** Every derelict row stays below `1.0x` control (well inside the `1.5x` limit) on both `max RGB <= 4` share and `<= 3` pixel counts (box and full above-caption body `y < 620`).

| Row & box (cam 26, `1280x720`) | Control (`f571a1f4`) `<=4` share (px) | r6b (`da58dba4`) `<=4` share (px, ratio) | r6c (`6f730a2d`) `<=4` share (px, ratio) | Box `<=3` px: ctrl / r6b / r6c (r6c ratio) | Body (`y<620`) `<=3` px: ctrl / r6b / r6c (r6c ratio) | Status (`<= 1.5x`) |
|---|---|---|---|---|---|---|
| `HK_corsair_new__c26` hulk `(280..850, 200..390)` | `7.25%` (`7,850/108,300`) | `0.83%` (`896/108,300`, `0.11x`) | **`1.30%`** (`1,403/108,300`, **`0.18x`**) | `5,639` / `356` / **`555`** (**`0.10x`**) | `6,971` / `449` / **`702`** (**`0.10x`**) | **PASS** |
| `HK_corsair_new__c26` aft `(265..560, 140..360)` | `12.70%` (`8,244/64,900`) | `1.57%` (`1,019/64,900`, `0.12x`) | **`2.34%`** (`1,521/64,900`, **`0.18x`**) | `6,347` / `417` / **`642`** (**`0.10x`**) | (same frame as above) | **PASS** |
| `HK_voidsworn_new__c26` hulk `(320..800, 220..340)` | `3.48%` (`2,006/57,600`) | `1.11%` (`639/57,600`, `0.32x`) | **`3.36%`** (`1,938/57,600`, **`0.97x`**) | `643` / `94` / **`355`** (**`0.55x`**) | `1,675` / `116` / **`389`** (**`0.23x`**) | **PASS** |
| `WF1_wreck_field_new__c26` left `(10..460, 180..380)` | `3.51%` (`3,159/90,000`) | `0.84%` (`759/90,000`, `0.24x`) | **`2.05%`** (`1,845/90,000`, **`0.58x`**) | `1,126` / `134` / **`486`** (**`0.43x`**) | `2,415` / `864` / **`1,340`** (**`0.55x`**) | **PASS** |
| `HK_hegemony_new__c26` hulk `(350..950, 120..440)` | `1.41%` (`2,704/192,000`) | `0.21%` (`409/192,000`, `0.15x`) | **`0.58%`** (`1,109/192,000`, **`0.41x`**) | `1,266` / `80` / **`275`** (**`0.22x`**) | `1,628` / `106` / **`321`** (**`0.20x`**) | **PASS** |
| `HH1_hole_19hex_new__c26` tucked `(640..940, 220..360)` | `6.15%` (`2,583/42,000`) | `0.15%` (`62/42,000`, `0.02x`) | **`0.31%`** (`130/42,000`, **`0.05x`**) | `766` / `5` / **`29`** (**`0.04x`**) | `1,227` / `463` / **`488`** (**`0.40x`**) | **PASS** |

Additional tone stats inside the boxes (control / r6b / r6c):
- `HK_corsair` hulk: `<= 12` `25.6% / 6.4% / 10.3%`, median luma `16.8 / 42.9 / 36.1`, `p5` `3.0 / 6.9 / 4.9`.
- `HK_corsair` aft: `<= 12` `30.6% / 10.0% / 14.9%`, median luma `13.7 / 37.2 / 31.8`, `p5` `2.1 / 5.5 / 4.3`.
- `HK_voidsworn` hulk: `<= 12` `26.3% / 15.3% / 17.8%`, median luma `35.0 / 36.6 / 33.6`, `p5` `4.2 / 6.0 / 4.2`.
- `WF1` left: `<= 12` `23.3% / 13.6% / 21.8%`, median luma `19.7 / 22.5 / 18.3`, `p5` `4.1 / 6.0 / 4.4`.
- `HK_hegemony` hulk: `<= 12` `4.8% / 5.6% / 9.0%`, median luma `47.6 / 44.8 / 45.3`, `p5` `7.9 / 8.2 / 6.1`.

**Shadowed-broadside pure-black pocket inspection: PASS (no scorch crushed to solid black anywhere).**
- Across all six derelict boxes, **zero new `#000000` or `<= 1` pixels** exist anywhere (`0` pixels at `0` or `1` in `HK_corsair`, `HK_voidsworn`, `WF1`, `HK_hegemony`, and `HH1`).
- On `HK_corsair` (`(265..850, 140..390)`), `8,455` control `<= 4` pixels are cleared; the only small `new <= 4` slivers (`550` px total, `193` at `<= 3`) sit inside the recessed aft nozzle lip `(270..295, 270..305)` (already `med 4` in r6b due to the `+11.8 deg` fill angle), with zero scorch crush on the hull broadside.
- On `HK_voidsworn` (`(320..800, 220..340)`), r6c clears `1,615` upper-deck control `<= 4` pixels while `1,547` pixels along the shadowed lower overhang crease `(368..621, 248..313)` step down by 1-2 sRGB levels from `med 6` (control) / `med 5` (r6b) to `med 4` (`min 3`, `0` pixels `<= 1`, `1` pixel at `2`, largest `<= 3` connected component only `25` px vs `66` px in control). At native size and 3x zoom, every broadside panel frame, rib, and porthole outline stays readable with no solid black void.
- On `WF1` (`(10..460, 180..380)`), r6c clears `2,635` control `<= 4` pixels across the Sunward lower flank and Meridian overlap; the narrow shadow trough right under the Sunward spire plinths `(10..99, 274..285)` drops by 1-2 levels from `med 5` (r6b) to `maxC = 3..4` (`0` pixels `<= 1`, `13` at `2`), leaving the spire ribs and lower hull panels cleanly readable without crushing scorch to black.
- On `HK_hegemony` and `HH1`, `1,966` and `2,472` control `<= 4` pixels are cleared respectively, with only isolated 1-2 px recess slits (`26` and `1` `new <= 3` px).

## (C) Landmark Probe (`head/probe.txt`): Fill Direction Never Below Board Plane

**PASS.** Every board type keeps the fill at `+11.8 deg` above the board plane (`y = +0.204`) and the key at `+7.5 deg` above (`y = +0.130`). `head/probe.txt` reports `landmark light probe: PASS (0 failures)`.

| Board type (`head/probe.txt`) | Key direction (`toward`) & elevation | Fill direction (`toward`) | Fill elevation (`asin(y)`) | Status |
|---|---|---|---|---|
| Dead-star board (`landmark deadstar`) | disc `(0.910, +0.130, -0.394)` (`+7.5 deg`); sky `(0.635, +0.130, 0.761)` (`+7.5 deg`) | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |
| Planet map (`landmark planet`) | `(-0.624, +0.130, 0.771)` (`+7.5 deg`) | `(+0.791, +0.204, -0.577)` | **`+11.8 deg`** | **PASS** |
| Open map, backdrop planet (`landmark planet`) | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `(-0.619, +0.204, -0.759)` | **`+11.8 deg`** | **PASS** |
| No landmark | `(0.976, +0.130, 0.175)` (`+7.5 deg`) | `(-0.612, +0.204, -0.764)` | **`+11.8 deg`** | **PASS** |

`LookFront` on the planet map reports `toward (0.000, +0.809, +0.588)` (`+54.0 deg`), `energy 0.552`, `spec 1.05`.

## (D) Regressions Check and `DECALS station_T2` Status

**PASS on all battle lighting, dorsal decks, `#3020` boxes, stations, other props, and highlights (zero regressions).**

1. **Key light (`+7.5 deg` above plane):** Confirmed across all four board types in `head/probe.txt` (`y = +0.130`) and all eight `head/look_light/moments/*.png` stills.
2. **Dorsal decks on dead-star and planet rows (`head/look_light/moments/`, `960x589`):**
   - `l3062_ds_V16_37__c26.png`: dorsal deck `(435..525, 225..315)` `med 44.3` vs `49.7` control (`0.00% <= 4`, `0.000% >= 250`).
   - `l3062_ds_I15_11__c26.png`: starboard pod `(505..580, 230..315)` `med 141.2` vs `179.5` control, port pod `(400..470, 210..290)` `med 122.8` vs `130.1` control (`0.00% <= 4`, `0.000% >= 250`).
   - `l3062_pl_V16_37__c26.png`: deck `(435..525, 225..315)` `med 52.6` vs `53.0` control (`0.11% <= 4`, `0.000% >= 250`; pixel-identical to r6b, `0` px `> 5`).
   - `l3062_pl_I15_11__c26.png`: starboard pod `med 177.8` vs `179.2` control (`0.063% >= 250`), port pod `med 108.6` vs `128.7` control (`0.00% <= 4`; pixel-identical to r6b, `0` px `> 5`).
   - All four `c170` stills keep clean silhouette readability (`<= 0.001% >= 250`, `0` pure-black pixels).
3. **Five `#3020` black boxes and `O1_37` turret (`head/fleet_c26/fleet/world/`, `1920x1080`):** All five boxes stay far below `3%`:
   - `C14s_23_nozzle_cone`: **`0.34%`** (`7/2,035`) vs `14.05%` (`286/2,035`) control.
   - `C14s_23_fluted_nozzle_core`: **`0.58%`** (`7/1,200`) vs `20.42%` (`245/1,200`) control.
   - `O1_37_upper_left_overhang_fold`: **`0.08%`** (`19/22,800`) vs `9.17%` (`2,091/22,800`) control.
   - `O1_37_lower_right_metal_groove`: **`0.00%`** (`0/20,400`) vs `7.32%` (`1,493/20,400`) control.
   - `O1_37_upper_right_bay`: **`0.00%`** (`0/11,200`) vs `5.29%` (`593/11,200`) control.
   - `33_O1_37__c26.png` lower-right turret `(950..1450, 600..950)` `<= 3`: **`3,313 px` (`1.89%`)** vs `8,591 px` (`4.91%`) control.
4. **Stations and other props (`ST1` to `ST5`, `HH1`, `HK0`, `HK_deathless`, `HK_chorus`, `HK_ithar`):**
   - `ST1` to `ST5` (`c170` and `c26`): **pixel-identical to r6b** (`0` pixels `> 5`, `max diff 1`), zero black pockets (`ST5` array `(200..520, 235..400)` `0.37% <= 4`, `med 25.9` vs `21.7` control), body `<= 3` `0.99x` to `1.26x` control.
   - `HH1_hole_19hex_new__c26`: tucked Sunward hulk `(640..940, 220..360)` now shows restored scorch mottling while staying at `0.31% <= 4` (`0.05x` control), body `<= 3` `488` vs `1,227` (`0.40x`).
   - `HK0_graveyard_new__c170`: field `(130..1240, 180..620)` `<= 4` `0.00%`, body `<= 3` `3,180` vs `3,180` (`1.00x`); the four Corsair hulks across the graveyard now read as darkened burnt derelicts instead of bright live-red ships.
   - `HK_deathless`, `HK_chorus`, `HK_ithar`: own hulls are clean and unchanged from r6b (`HK_ithar_new__c26` `1` px `> 5`; `HK_chorus_new__c26` and `HK_deathless_new__c26` diffs come solely from neighboring Corsair/Hegemony hulks regaining scorch at the frame edges); body `<= 3` stays `0.15x` to `1.02x` control.
5. **Blown highlights (`max RGB >= 250`):** Zero regressions anywhere across all 27 `props` frames (`<= 0.0084%`, max `73` px specular glint on `HK_chorus` ring and `44` px on `HH1`), all 8 `look_light` frames (`<= 0.0031%`, max `16` px), and both `fleet_c26` frames (`3` px / `0.0001%` on `12_C14s_23`, `264` px / `0.0131%` specular glints on `33_O1_37`, identical to r6b).
6. **`DECALS station_T2` status (unchanged non-blocking opt-in follow-up):**
   - **Frame and box:** `head/postfx/DECALS/1779_station_T2.png` (`1280x458`, OFF left `640x360` vs ON right `640x360`), station cylinder box `(200..420, 75..235)`: **`mean 0.0000`, `0/35,200` pixels `> 5`, `max 0`** (matching `head/decal_diff.txt` and `summary.md`: `NO visible mark`). Expanded box `(160..480, 55..260)` is also `0/65,600` pixels `> 5` (`max 1`). `head/postfx/DECALS/1779_asteroid.png` continues to pass with 3 visible scorch/plasma marks (`upper (180..300, 15..95)` `163 px > 5, max 70`; `left (20..160, 130..245)` `286 px > 5, max 37`; `center (180..380, 100..260)` `691 px > 5, max 164`).
   - **Why non-blocking here:** `VS_BATTLE_DECALS` stays opt-in off by default (`head/probe.txt` line 81: `ok: DECALS is opt in, and =1 turns it on`) and run 5 only targeted the hulk scorch clamp.
   - **Diagnosis on PR #3166 (`6f730a2d`) and smallest fix (when DECALS is promoted):**
     - `godot/fx/terrain_scorch.gd`: `station()` (lines 89-105, filter `(hit["normal"] as Vector3).y <= 0.3` on line 98) and `top_hit()` (lines 109-128) cast straight down and accept only upward-facing horizontal roofs (`normal.y > 0.3`).
     - `godot/bench/battle_post_fx_bench.gd`: `_action_stills()` (line 251 `_frame(station.global_position, 64.0, 0.75)`) frames the mid-height vertical drum wall (`normal.y ~ 0`), cropping the stamped roof above `y = 0`.
     - Smallest fix: either add a radial horizontal inward ray pass in `godot/fx/terrain_scorch.gd` (`station()`, lines 96-105) accepting outward lateral drum-wall hits (`absf((hit["normal"] as Vector3).y) <= 0.5`), or raise/tilt `_frame(station.global_position, ...)` in `godot/bench/battle_post_fx_bench.gd` line 251 (and the `pane_diff` box) onto a stamped horizontal roof/ring deck.

## (E) Anything New

- **Graveyard consistency restored:** Fixing the r6b white-clamp overshoot automatically resolved the r6b collateral bright-red Corsair wrecks in `HK_corsair_new__c170.png`, `HK0_graveyard_new__c170.png`, and top-right `(720..1160, 0..125)` of `HK_chorus_new__c26.png`.
- **Main-baseline backdrop delta between r6b and r6c (not a PR #3166 regression):** Comparing r6c (`6f730a2d` vs control `f571a1f4`) against r6b (`da58dba4` vs control `ccc4cc79`), the dead-star accretion-disc streak/glow (`l3062_ds_*`) and backdrop planet position/texture (`12_C14s_23__c26`, `33_O1_37__c26` `y=0..233`) moved identically on both head and control due to changes landed on `main` between `ccc4cc79` and `f571a1f4`; ship lighting and `#3020` boxes are unaffected.
- **Minor capture note (non-blocking):** `head/postfx/DECALS/1779_station_T2.png` still has peripheral ships and `ROUND 1` banner fade at slightly different frames between OFF (left) and ON (right), outside the station cylinder box `(200..420, 75..235)`.

## Ship Geometry and Reference-Image Check (Board Dec 8 rule)

- **Reference images:** Issue #3062 and PR #3166 name **no ship reference images** (no concept art, Ryan's picks, or forged ship sheets). Issue #3062 is a battle lighting and derelict-material packet (not a ship build PR); its visual baselines are control `main` (`f571a1f4`) and `r6b` (`da58dba4`). `status.txt` confirms the same 49 installed hulls as control, and PR #3166 makes zero ship mesh edits.
- **Cam-26 turret-base, bow, and plate-edge check on every ship visible in this packet (all three Dec 8 ship-geometry rules PASS; all geometry identical to control `f571a1f4`):**
  - `12_C14s_23__c26.png` (`1920x1080`, Hullbreaker cruiser): aft turret base `(760..890, 445..520)` and forward turret base `(1015..1140, 445..525)` sit on solid armour deck pads (not vents, grates, or louvres); bow `(1200..1345, 470..640)` and flanks `(600..1240, 460..610)` keep the installed patchwork geometry with no stacked bow plate boxes and no short-stopping armour courses.
  - `l3062_pl_V16_37__c26.png` and `l3062_ds_V16_37__c26.png` (`960x589`, Sunward Vigil): gun mounts `(420..565, 225..345)` sit on solid dorsal/sponson armour pads (not vents, grates, or louvres); bow `(325..405, 340..445)` and dorsal armour plate courses `(380..595, 165..380)` meet flush with no stacked/overlapping/jutting bow boxes and no short-stopping plate courses.
  - `l3062_pl_I15_11__c26.png` and `l3062_ds_I15_11__c26.png` (`960x589`, Glasswright Prism): twin blown-glass hulls `(300..660, 145..445)` and bow tips `(295..465, 345..445)` have smooth continuous ribs meeting flush with no turret-on-grate, no stacked bow boxes, and no short-stopping armour courses.
  - `33_O1_37__c26.png` (`1920x1080`, objective hull): turret/citadel `(950..1450, 600..950)` and upper deck `(200..1600, 200..700)` match control geometry verbatim with no turret-on-grate, stacked bow boxes, or short-stopping plates.
  - `HK_corsair_new__c26.png` (`1280x720`, Hullbreaker derelict): aft turret base `(475..575, 180..255)` and forward turret base `(695..805, 225..305)` sit on solid armour pads; bow `(825..975, 285..410)` and flanks `(320..850, 200..390)` match installed `C14s_23` geometry verbatim.
  - `HK_voidsworn_new__c26.png` (`1280x720`, Sunward derelict): dorsal gun mounts `(630..735, 225..275)` sit on solid deck pads; bow `(780..945, 305..375)` and hull plate courses `(320..800, 220..340)` meet flush with no stacked bow boxes or short-stopping courses.
  - `HK_hegemony_new__c26.png` (`1280x720`, Meridian derelict): bow `(310..465, 375..525)` and hull plating `(350..950, 120..440)` meet flush with no turret-on-grate, stacked bow boxes, or short-stopping courses.
  - `ST1_teaching_3hex_new__c26.png` (`1280x720`, foreground Meridian warship): dorsal turret bases `(745..855, 420..480)` and `(920..985, 415..475)` sit on solid armour pads; bow `(640..760, 435..545)` and dorsal armour courses `(740..1280, 385..545)` meet flush with no stacked bow boxes or short-stopping courses.
- **Scope note for Ryan's bar:** `Ships`, `Effects`, and `Sound and screens` are marked `n/a` because PR #3166 edits no ship meshes, this `LIGHT3062R6C` run captures no weapon/explosion/wisp/shockwave effects (only battle lighting and opt-in terrain decals), and it touches no audio or UI.

## Ryan's bar

### All visuals

1. PASS: Battle lighting on live hulls (`look_light`, `fleet_c26`) and battle-charred derelicts (`HK_corsair`, `HK_voidsworn`, `HK_hegemony`, `WF1`, `HK0`) reads realistically and cinematically with darkened, hue-shifted scorch restored and zero white washout.
4. PASS: Hulk plating, interiors, recessed bays (`#3020` boxes `0.00%` to `0.58%`), and shadowed derelict broadsides (`0.31%` to `3.36%` `<= 4`, `0.05x` to `0.97x` control) read cleanly with no black crush.
5. PASS: No explosion or slice-in-half regression in this lighting run; opt-in asteroid scorch/plasma decals (`1779_asteroid.png`) read cleanly as impact marks (opt-in `1779_station_T2.png` remains a non-blocking follow-up while `DECALS` is off by default).
7. PASS: Restored warm/cool faction scorch on `HK_corsair`, `HK_voidsworn`, and `HK_hegemony` integrates cohesively with the hull plating, seams, and graveyard lighting; live hulls and `ST1` to `ST5` stations hold together cleanly.
12. PASS: Hex and model scale match control across all cam-170 and cam-26 frames.
14. PASS: At zoomed-in cam 26, `HK_corsair_new__c26`, `HK_voidsworn_new__c26`, and `HK_hegemony_new__c26` hold crisp panel detail and readable darkened, hue-shifted scorch without black crush; live hulls (`C14s_23`, `O1_37`, `V16_37`, `I15_11`) and stations (`ST1` to `ST5`) hold full close-up detail.

### Ships

n/a

### Effects

n/a

### Sound and screens

n/a
