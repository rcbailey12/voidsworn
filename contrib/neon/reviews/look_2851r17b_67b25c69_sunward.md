# Sunward Hull Surface Look Review (Issue #2851, Run 17b)

Verdict: IMPROVE PLAN READY

Do not install run 17 (`7f6a09a1`) as built. Run 17 solved two real problems (R551 keepout gaps on the flanks and fake painted diagonal seams on the spine and upper hull), and its Hammer control (`V17_37`) matched the installed ship (`mean_abs_diff = 0.0001`), so the bench is trustworthy. However, run 17 stretched the Vigil (`V16_37`) flank into giant bare rectangles, dropped visual edge density by ~20%, and pushed baked albedo contrast down to `0.231` against the `0.230` floor. The ordered plan in section 3 keeps run 17's clean R551 geometry foundation and moves Sunward past both run 17 and the installed Vigil toward an upgraded Hammer-grade look.

- Relay item: `rcbailey12/voidsworn-relay`, branch `pc-out-2851r17b`, commit `67b25c69`, folder `r2_20261206_004457` (pilot source `7f6a09a1`, NOT installed).
- Frames inspected at native size: `out/sheets/V16_37_2851r17b_before_after.png`, `out/frames/before|after/fleet/frontier/07_V16_37__c26.png`, `08_V17_37__c26.png`, `07_V16_37.png`, `08_V17_37.png`, and `out/frames/before|after/moments/{h2851,d2851}_V16_37__c26.png` and `__c170.png` (`V17_37` had no moments frames in this bundle, only fleet stills as the unchanged control).

## Standing Tests and Technical Flags

- **ONE model (real geometry, no paint faking shape)**:
  - Installed Vigil (`before/07_V16_37__c26.png`) **fails** on the spine block under the five spires, the dorsal ridge, the aft upper flank around the three reactor vents and lamps, and the bow cheek housing, where dark diagonal baked seam lines cross flat faces with no geometry step under them. Its dense mid/lower flank slats are real geometry (pre-`ba405ce23` `forged_plates` on 0.25-unit rings), which is why they catch crisp shadows, though they read as repetitive short slats rather than long strakes.
  - Run 17 Vigil (`after/07_V16_37__c26.png`) **passes** ONE model on the flank seams (`vigil_panel_nodes` returns `None` for painted seams and sets `rivets=0`), but its modelled rivets (`r <= 0.010` world units) and stitch welds (`r = 0.0055`) vanish below pixel size at cam 26, leaving broad blank plate faces.
  - Installed Hammer (`before|after/08_V17_37__c26.png`) builds its primary deck, flank, blade, lip, and cradle courses as real modelled strakes, tapered cross-ribs, and `sworn` rivet studs (`forged_plates`), though `main`'s `stack.py` `panel_nodes` still adds subtle lengthwise rolled-normal lines (`rolled = laid_line * 0.55`) and painted rivets on exposed non-plate shell strips.
- **R551 (tiling fits the hull, no odd gaps)**:
  - Installed Vigil **fails** around keepouts on the aft upper flank (visible bare hull patches around the three vertical reactor vents `V1p` to `V3p` and stern thruster `Q2p` where plates dropped out) and around the forward cheek vents (`C1p` to `C3p`).
  - Run 17 Vigil **fixes** those flank keepout holes and tapers plates cleanly to the bow collar (`_fitted_courses` cuts local aperture pockets instead of dropping cells) and removes the 0.03-unit forward spine sliver. One R551 bare band remains: the deck-edge chamfer (`faces [1, 12]`) between the dorsal ridge/deck slats and the top flank strake is unplated, reading in run 17 as a smooth blank bar once painted seams were removed.
- **Realistic and cinematic, no painted faction colour bands (R523)**:
  - R523 passes on all frames (neutral forged iron, soot, and worn bright metal only; frost decals under cap).
  - Cinematically, installed Hammer reads as heavy dark forged iron (`lum_mean = 50.0` flank, `43.6` deck); installed Vigil reads busy and industrial but slightly dusty warm-grey (`lum_mean = 63.8` flank); run 17 Vigil reads flat, light-grey, and clay/plastic-like on the flanks (`lum_mean = 68.0`, `p10 = 28.5`).
- **Flat emission (2 flags on Vigil)**:
  1. **Radiator spire caps** (`before` and `after` `07_V16_37__c26.png`, upper-left spires `R1`, `R4`, `R5`): broad solid-orange flat emissive trapezoids face the camera because `voidsworn_S10.py` calls `HP.radiator(..., glow='slats')` without Hammer's `open_fins=True`.
  2. **Frost running lamps** (`before` and `after` `07_V16_37__c26.png`, upper-left row of four bright white circles along the aft flank): flat unshaded pure-white dots (`p3_frost`, `FROST_PEAK = 0.72`), and Vigil lights all 7 stations per side instead of Hammer's restrained 2 of 9.
- **Blur and texture filtering (2 flags)**:
  1. Run 17 Vigil's smooth flank plates and spine block side (`after/07_V16_37__c26.png`, left-to-mid upper hull) show soft, milky mid-grey shading from `grain=0.62` at `grain_scale=395` in `for_ship('V16_37')`, while mip/AA filtering erases the tiny modelled rivets and stitch welds at cam 26.
  2. Tiny frost hatch stencils between broadside guns 2 and 3 (`after/07_V16_37__c26.png`, lower midship, `w=0.016, h=0.006`) read as blurry white pixel smears at cam 26.
- **Z-fighting and damage moments**:
  - Zero z-fighting observed on `V16_37` or `V17_37` at cam 26 or cam 170, or on `V16_37` hit (`h2851_V16_37__c26.png`) and death (`d2851_V16_37__c26.png`) frames.
  - Wounds V2 and death splits cut cleanly on both sides with no strake poking through the cut wall. In `after/moments/h2851_V16_37__c26.png` (panel 3, post-hit), the smooth blank flank plates next to the jagged wound look emptier and less believable than the detailed installed flank.

---

## (1) Why the Installed Vigil Reads Better Than Run 17 at Cam 26

Measured on the mid/lower flank band (`x = 640..1180, y = 520..610` in `07_V16_37__c26.png`): installed Vigil holds `lum_mean = 63.8`, `p10 = 23.4`, `grad_mean = 18.32`, `grad_p90 = 43.44`; run 17 shifts to `lum_mean = 68.0`, `p10 = 28.5`, `grad_mean = 14.74` (-19.5% edge density), `grad_p90 = 37.57`. Stage 5 detail check confirms the drop: run 17 Vigil sits at normal relief `1.90 deg` and albedo contrast `0.231` (0.001 above the `0.230` floor), vs Hammer's `2.19 deg` and `0.261`.

- **Detail density**: Installed Vigil packs crisp micro-relief across four zones that went empty in run 17:
  - *Mid-flank above the gun deck* (`before/07_V16_37__c26.png`, center horizontal band above the four broadside guns): dense vertical raised courses and shadow pockets read immediately even at cam 170 (`07_V16_37.png`), whereas run 17 replaces that entire span with two long blank horizontal bars.
  - *Stern flank below the three reactor vents* (left third, between the lower engine collar and gun 4): installed Vigil carries stacked lower-flank courses and dark shadow seams; run 17 shows wide empty rectangular slabs with a single small recessed vent box.
  - *Lower flank below and between the four broadside guns* (bottom center): installed Vigil breaks the curving belly shoulder with tight stepped slats; run 17 smooths it into long featureless strips.
  - *Bow taper ahead of gun 1 and under the cheek housing* (right third, ahead of the upper gun lip): installed Vigil has layered diagonal/triangular plates and small raised pad clusters; run 17 has bare tapered planks with one small recessed circle.
- **Plate scale**: Installed Vigil broke the hull every `0.25` to `0.56` world units (loft ring spacing `x / 4`), giving dozens of readable structural intervals along the 14.5-unit cruiser. Run 17 set `size=(0.30, 2.25)` across only six wide bay frames (`flank_frames = (-6.45, -4.4, -2.95, -0.2, 2.95, 5.2, 6.3)`), yielding unbroken 1.5-to-2.8-unit flat plates (wider than a quarter of the hull height) with empty centers.
- **Value variation**: Installed Vigil gets real dark pockets (`p10 = 23.4`) from tight gaps between alternating `siron` and `siron2` plates and heavier recess occlusion. Run 17 lifted mean flank luminance (`63.8 -> 68.0`), compressed per-island tone variation in `vigil_panel_nodes` to `span = 0.08` (+/-4%), and lost the darker `siron2` contrast on the mid-flank and spine block side (under the five spires), making the hull read monochrome dusty grey.
- **Edge wear**: Installed Vigil catches crisp bright iron glints along hundreds of short bevelled plate tops, rib steps, and bow facet edges. Run 17 has far fewer real geometric edges on the flanks, and `vigil_panel_nodes` caps edge wear to `0.26 * amount` on `ramp(edge, 0.18, 0.65)`, leaving long strake faces dull and matte while only major hull knuckles catch specular light.
- **Greebles and secondary furniture**: Installed Vigil's flank reads busy because of staggered reinforcing strips (`step_every=5`), dense vertical rib cadence, and raised square/rectangular fittings near the forward cheek housing and gun line. Run 17's `_fitted_courses` omits cross-ribs entirely and inserts at most one shallow recessed vent or round hatch per middle bay (`depth = 0.014` world units, `height_scale = 0.34` / `0.12`), plus sub-pixel rivets and stitch welds that cannot be resolved at cam 26.

---

## (2) How the Vigil Compares to the Installed Hammer (`08_V17_37__c26.png`)

The Hammer control (`before` vs `after` `08_V17_37__c26.png` and `08_V17_37.png`) is identical (`mean_abs_diff = 0.0001`), confirming the installed Hammer target is intact.

- **Plate language and proportion (why Hammer beats both Vigils)**: Installed Hammer uses medium-long horizontal forged strakes (`pitch=(0.30, 0.72)` on `skin_courses`, `(0.23, 0.68)` on blades, crown/sill lips, cradle, and lower belt) broken across 17 hull `STATIONS`. It avoids both installed Vigil's tiny repetitive vertical "zipper/waffle" slats and run 17 Vigil's empty 2.25-unit slabs. Every Hammer strake reads as forged armor running with the hull without leaving blank expanses.
- **Transverse cross-ribs (R540 buttresses)**: Hammer's `forged_plates` (`tools/blender/kits/voidsworn/parts.py`, `step_every=5`) builds tapered cross-ribs rising `1.5x` above plate height across the strake courses. At cam 26, these ribs create strong cross-hull shadow bars across Hammer's upper deck and flank courses (`08_V17_37__c26.png`, center deck and aft shoulder). Run 17 Vigil removed cross-ribs from its flank completely.
- **Forged-iron value and contrast**: Hammer sits much darker and heavier (`lum_mean = 43.6` deck, `50.0` flank; `p10 = 13.6` / `21.1`; baked albedo contrast `0.261`, normal relief `2.19 deg`) than either Vigil (`lum_mean = 63.8` / `68.0`; run 17 albedo contrast `0.231`). Hammer pairs dark `siron2` recessed armor strips (clearly visible along the mid-flank strip above the five broadside casemates and flanking the central spine) against lighter forged `siron` strakes and crisp specular bevels.
- **Readable rivets and edge structure**: Hammer's rivet rows (`rr = 0.018` plus exposed-strip rivets on narrow unplated bevels) read as crisp metallic pin-dots along the aft flank strake edges and bow blades. Run 17 Vigil's `0.010` studs disappear.
- **Architectural discipline on spires and lamps**: Hammer uses `open_fins=True` on its five radiator spires (`voidsworn_capital.py`), framing the ember glow inside dark iron fin edges with no flat orange top stickers; adds diagonal forged cradle braces (`CRADLEP1..3`) tying the radiator cradle to the deck; and lights only 2 of 9 deck lamp stations (`lit_stations=(33, 81)`), avoiding Vigil's bright row of four flat white dots along the aft flank.
- **Cruiser-vs-battleship takeaway**: Hammer is 21.0u long with a wide flat deck that carries much of its cam 26 read; Vigil is 14.5u long with a taller flank-to-deck view from cam 26. Vigil should inherit Hammer's strake-and-rib plate language, darker forged-iron value range, and crisp bevel/rivet read, scaled to a tighter cruiser flank rhythm so it keeps the energetic, detailed feel Ryan liked on the installed Vigil.

---

## (3) Concrete, Ordered Improvement Plan for Sunward

Execute in this order so geometry creates the density and shadows first, then shading amplifies only real geometry (ONE model clean, R551 clean, R523 clean).

1. **Shorten flank strake pitch and add structural bay stations (fix bare-slab scale)**
   - Replace run 17's 1.5-to-2.8-unit flank slabs with cruiser-scaled Hammer strakes: ~0.85 to 1.25 world units long by 0.22 to 0.26 wide (3 to 4 stacked courses on upper/lower flank facets, 2 courses on the gun band), with half-course staggered butt joints between adjacent lanes so courses never align into a square grid.
   - *Lever*: `tools/blender/build_sheets/ships/voidsworn_S10.py` (`flank_frames`: add intermediate structural stations aligned to bulkheads and gun ports every ~1.2 to 1.5u; tighten `size=(0.30, 2.25)` to `size=(0.24, 1.05)`) and `tools/blender/kits/voidsworn/parts.py` (`_fitted_courses`: add explicit per-course butt-joint stagger offset).

2. **Add real tapered cross-ribs / buttresses across the fitted strake courses (restore R540 depth and vertical rhythm)**
   - Port Hammer's tapered cross-rib heels (`rib_rise` ~ `1.5x` plate thickness) into `_fitted_courses` at structural frame intervals and every 2 to 3 strakes, plus short forged stiffener ribs along the spine block side and upper gun-deck shoulder. This brings back the busy vertical catch-lights that made installed Vigil read dense, without returning to tiny brick slats.
   - *Lever*: `tools/blender/kits/voidsworn/parts.py` (`_fitted_courses`: add tapered cross-rib geometry matching `forged_plates` lines 264 to 273, controlled by `step_every`, plus raised bolted lap-straps at transverse bay joints).

3. **Scale up modelled rivet studs, course lap steps, and bevel depth so they resolve cleanly at cam 26**
   - Increase flank/deck modelled rivet radius from `<= 0.010` to `0.016-0.019` world units in bright worked iron (`sworn`) at tighter spacing (`0.18-0.22`u along course edges). Deepen alternating course lap step (`0.005 * unit` -> `0.010-0.014`u) and groove/bevel widths (`seam` ~ `0.010`, `bevel` ~ `0.014`) so real AO shadows and key-light glints carve every strake. Either thicken stitch welds (`0.007 * unit` -> `0.011-0.013`u) or swap them for readable bolted lap clamps. Target Stage 5 normal relief `>= 2.15 deg` (matching Hammer's `2.19 deg`).
   - *Lever*: `tools/blender/kits/voidsworn/parts.py` (`_fitted_courses`: `rise`, `h` step, `seam`, `bevel`, rivet `radius`, `count_rivets` divisor `.31 -> .20`, weld `rod` radius) and `tools/blender/build_sheets/ships/voidsworn_S10.py` (`PL['thick']`, `unit`).

4. **Match Hammer's darker forged-iron value, deliberate dark/light course banding, and crisp real-edge wear**
   - Remove run 17's milky `grain=0.62` override that softened flat faces into grey haze; keep clean satin forged iron (`grain = 0.0` to `0.12`). Assign deliberate structural `siron` vs darker `siron2` course bands (darker recessed courses under the deck chamfer, in the gun gallery band, and along the stern lower shoulder, paired with brighter forged `siron` primary strakes). Widen per-island value spread (`span = 0.08 -> 0.16-0.20`), deepen real-seam AO grime (`0.46 -> 0.65`), and sharpen real-bevel edge wear (`0.26 -> 0.45` strictly on real geometry edges via `c.edge`, never painted fake seams). Target flank `lum_mean` ~ `50-56` and Stage 5 albedo contrast `0.255-0.270` (matching Hammer's `0.261`, well above the `0.230` floor).
   - *Lever*: `tools/blender/kits/voidsworn/stack.py` (`for_ship` / `vigil_panel_nodes` -> folded into main Sunward stack once validated: `grain`, `span`, `cavity` grime mix, `lip` edge-wear gain) and `tools/blender/kits/voidsworn/parts.py` (`_fitted_courses` `mat` assignment by course band rather than weak uniform alternation).

5. **Expand real secondary mechanical greebles and recessed service bays on the flanks**
   - Upgrade `_fitted_courses` from 1 shallow fitting per middle bay to varied, purposeful mechanical clusters on the stern flank (below the three reactor vents), lower flank (under and between the gun ports), and bow flank: deeper recessed heat louvres (`depth = 0.030-0.040`u with dark unlit backs or subtle recessed ember), proud dogged pressure hatches, bolted inspection covers, and low-profile external conduit/pipe runs tucked along the upper/lower gun-lip junctions. Add forged diagonal cradle braces on Vigil's spine block (matching Hammer's `CRADLE*` ties). Keep all exterior relief within Wounds V2 cut clearance.
   - *Lever*: `tools/blender/kits/voidsworn/parts.py` (`_fitted_courses` service-bay generator: deeper `depth`, higher `height_scale`, multiple fitting slots per bay; add a low-profile hull conduit/clamp helper) and `tools/blender/build_sheets/ships/voidsworn_S10.py` (spine-block cradle braces and explicit stern/bow flank service fittings).

6. **Plate the bare deck-edge and chine chamfers and rebuild the spine block side with real courses**
   - Add narrow fitted armor strips (or riveted rub-strakes) along the currently unplated deck-edge chamfer (`faces [1, 12]`) and chine chamfer (`faces [5, 8]`) so no smooth blank bar separates the deck slats from the upper flank. Plate the spine block side (`S10_spine`) and dorsal ridge (`S10_trunk`) with tight fitted courses and vertical rib brackets instead of installed Vigil's painted diagonals or run 17's soft flat side wall.
   - *Lever*: `tools/blender/build_sheets/ships/voidsworn_S10.py` (`plate_jobs`: add fitted chamfer jobs for `faces=[1, 12]` and `[5, 8]`, and switch `spine` / `ridge` to fitted strakes with vertical stiffeners).

7. **Fix both flat-emission flags on Vigil (Hammer-style open-fin spires and restrained frost lamps)**
   - Pass `open_fins=True` to Vigil's five radiator spires so dark iron fins frame the ember heat core and eliminate the flat solid-orange cap trapezoids on `R1`, `R4`, and `R5`. Cut Vigil's lit frost running lamps from 7 per side down to 2 or 3 key navigation points (converting the remaining housings to unlit dark inspection fittings like Hammer), and deepen the lamp hood/bezel lip so lit points do not read as flat white stickers.
   - *Lever*: `tools/blender/build_sheets/ships/voidsworn_S10.py` (line 313: `open_fins=True` on `HP.radiator(...)`; lines 348 to 350: adopt Hammer's `lit_stations` split from `voidsworn_capital.py` lines 161 to 169) and `tools/blender/kits/voidsworn/parts.py` (`lamp()` bezel/hood depth).

8. **Clean up blurry tiny flank stencils and promote the upgraded path to the shared Sunward kit**
   - Remove or enlarge the blurry micro `hatch stencils` (`w=0.016, h=0.006`) between the broadside guns, keeping crisp bow hull numbers and deck ticks. Move the improved fitted-strake, rib, and shading rules out of `for_ship('V16_37')` into the shared Sunward kit (`parts.py` and `stack.py`) parameterized by hull length, and extend `surface_language_selftest.py` with a maximum bare-plate area and minimum readable-rivet/rib check so R551 can never again be satisfied by giant empty slabs. Keep `V17_37` Hammer control passing beside the rebuilt `V16_37`.
   - *Lever*: `tools/blender/kits/voidsworn/stack.py` (`DECALS`, retire `for_ship('V16_37')` fork), `tools/blender/kits/voidsworn/parts.py` (shared hull-length scaling), and `tools/blender/kits/shared/surface_language_selftest.py` (bare-plate area cap + rib/rivet density assertion).

---

## (4) What in Run 17 Is Worth Keeping

- **`_fitted_courses` hull-fitted projection and aperture pockets (`tools/blender/kits/voidsworn/parts.py` + `surface_layout.py`)**: Keep this geometry engine. It genuinely fixed R551 on the Vigil flanks, tapering strakes cleanly into the bow spearhead and wrapping continuously around the three aft reactor vents (`V1p` to `V3p`) and gallery slits (`G*`) via local aperture cuts instead of leaving ragged keepout holes.
- **No fake painted seams (`ONE model` clean shading)**: Keep removing painted diagonal seams from `panel_nodes` on plated hulls. The fix for bare flanks is tighter real geometry (steps 1 to 3 and 5 above), not bringing back painted lines.
- **Spine block 0.03-unit forward sliver fix (`voidsworn_S10.py`, `sp[:1] + sp[2:]`)**: Clean R551 fix that merges the tiny command-window land into the first course.
- **Aligned stern thruster `Q2p` orientation**: Inherited from `main`'s thruster roll fix in this rebake; `Q2p` now sits horizontally aligned with the strake courses on the upper stern flank instead of installed Vigil's 45-degree tilt.
- **Clean damage-cut integration**: Fitted flank strakes in `h2851_V16_37__c26.png` and `d2851_V16_37__c26.png` cut and split cleanly with Wounds V2 and Stage 7 breakup with zero protruding slivers or z-fighting.
- **R551 gap/sliver `audit` hook and Hammer `V17_37` control discipline**: Keep the `audit` instrumentation in `forged_plates` / `surface_language_selftest.py` (augmented with a max bare-plate area bar) and keep rebaking `V17_37` as a regression control.
