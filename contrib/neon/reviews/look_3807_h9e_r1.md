FIX FIRST
Model: gemini-4-neon

# Neon Look Review: PR #3817 Spineguard H9E Bow Trench (Run 1)

- **PR / Issue:** PR #3817, Refs #3807 (head `088f644d`, model `cdac4eca`, run 1, 2048 review bake, not installed)
- **Pictures checked (fetched from `088f644d:docs/shots/issue-3807/` into `%TEMP%\look3807`, never merged or committed):**
  - `3807r1_H9E_bow_sheet.jpg` (`3840x720`)
  - `3807r1_H9E_cam26_sheet.jpg` (`2560x720`)
  - `3807r1_H9E_cam170_sheet.jpg` (`2560x720`)
  - `3807r1_before_bow_full.jpg` (`1920x1080`)
  - `3807r1_after_bow_full.jpg` (`1920x1080`)
  - `3807r1_H8_bow_full.jpg` (`1920x1080`, H8_23 Cordon)
  - `3807r1_H10_bow_full.jpg` (`1920x1080`, H10_23 Dominion)
- **Provenance verified:** All seven provenance JSONs point to `cdac4eca37355b42c12dee152ff3aeabed07d041` with only the two shot scripts (`contrib/opus/tools/issue3807/bow_shot.gd`, `sheet.py`) dirty at capture time.

## Why FIX FIRST (2 blockers to fix before R547 sign-off and 4096 bake)

The core family bow change works well: the old protruding octagonal collar is gone, there is no protruding barrel, and the recessed ion trench plus roof window read cleanly alongside H8 Cordon and H10 Dominion at both cam 26 and cam 170. Two close-range defects on the new bow block still need one quick pass in `tools/blender/build_sheets/ships/hegemony_H9E.py`:

1. **Bare hull shoulder corner clips through the bow block's flank panels (`3807r1_after_bow_full.jpg`, `3807r1_H9E_bow_sheet.jpg`, `3807r1_H9E_cam26_sheet.jpg`).**
   - On the port flank of the bow block, right where the straight side turns into the forward chamfer, a continuous pale grey vertical band of the underlying `H9E_bow_block` mesh pokes straight through the dark panel column and cuts across its recessed wells and engraved seams (visible at 1:1 in `3807r1_after_bow_full.jpg`, in the `H9E AFTER` panel of `3807r1_H9E_bow_sheet.jpg`, and as a pale vertical stripe in `3807r1_H9E_cam26_sheet.jpg`).
   - Cause in `hegemony_H9E.py` (`bow()`): `plate_rings` splits `6.30..7.155` into four equal steps (`6.300, 6.514, 6.728, 6.941, 7.155`), skipping the authored hull corner at `BLOCK_SHOULDER = 6.86`. The panel strip between `6.728` and `6.941` bridges straight across the corner and sinks `0.0155 u` inside the hull at `x = 6.86`, letting the bare hull edge slice through the recessed seams.
   - Breaks **R540 / `ships.md`** (Meridian flush panels must follow the real facets and fit each course to its own face) and **Ryan's bar #7 (R558) / #14 (R509)**.
   - Fix: include `BLOCK_SHOULDER` (`6.86`) as an explicit station in `plate_rings` (or lay separate courses on `6.30..6.86` and `6.86..7.155`) so every panel course sits cleanly on its own facet.
   - Evidence: [crop_1_shoulder_clip.png](look_3807_h9e_r1/crop_1_shoulder_clip.png)

2. **Two large blank raised rectangular slabs stuck on the lower bow chin (`3807r1_after_bow_full.jpg`, `3807r1_H9E_bow_sheet.jpg`).**
   - Below the emitter trench mouth surround (`H9E_bowplate_1`), the lower chin carries two smooth, featureless rectangular blocks (`H9E_bowplate_4` and `H9E_bowplate_5`, each `0.58 x 0.42 u`, sticking `0.05 u` proud off the bow face with heavy perimeter shadows and zero milled detail, fasteners, seams, or vents).
   - Compare directly with `3807r1_H8_bow_full.jpg` (Cordon) and `3807r1_H10_bow_full.jpg` (Dominion): both keep the raised mouth-surround plates tight around the trench mouth and dress the rest of the blunt bow face with dark recessed sensor/vent grilles (plus torpedo ports on Cordon), never blank raised filler tiles.
   - Breaks **R540** ("flush panels with straight engraved seams, no bumps", "readable milled detail across Meridian plates") and **Ryan's bar #8 (R549) / #14 (R509)**.
   - Fix: remove the two proud blank chin slabs (`H9E_bowplate_4`, `H9E_bowplate_5`) and finish the lower bow chin with flush-cut Meridian seams and recessed dark louver/sensor grilles matching the bow-face hardware language on H8 Cordon and H10 Dominion.
   - Evidence: [crop_2_chin_blocks_vs_family.png](look_3807_h9e_r1/crop_2_chin_blocks_vs_family.png)

## Ruling Checks

- **R183 (1) (family bow, recessed trench like H8 Cordon and H10 Dominion): PASS on core trench and silhouette, minor family finish gap on the lower chin.**
  - Comparing `3807r1_after_bow_full.jpg` beside `3807r1_H8_bow_full.jpg` and `3807r1_H10_bow_full.jpg` in `3807r1_H9E_bow_sheet.jpg`: the blunt chamfered-octagon bow block, shared four-coil blue-lit `ion_trench` accelerator, broad blue lens, dark mouth trim frame, and open top roof window read immediately as the same Meridian Directorate Navy family.
  - At battle cameras (`3807r1_H9E_cam26_sheet.jpg` and `3807r1_H9E_cam170_sheet.jpg`), the glowing blue emitter shines cleanly through the open roof window where `BEFORE` (`3807r1_before_bow_full.jpg`) was a dead grey ring.
  - Replacing the two blank chin slabs with recessed Meridian grilles (blocker 2 above) will make the lower bow face match H8 and H10's machined bow hardware as well.
- **R540 (Meridian flush panels): FAIL.**
  - The flank panels on the straight and chamfered sections use the right Meridian flush-panel language, but fail on the two blockers above: the `x = 6.86` hull corner slices through the third flank panel column (`3807r1_after_bow_full.jpg`, `3807r1_H9E_cam26_sheet.jpg`), and the lower bow chin uses two blank proud rectangular slabs instead of flush engraved panels and recessed detail (`3807r1_after_bow_full.jpg`, `3807r1_H9E_bow_sheet.jpg`).
- **Never a protruding barrel: PASS.**
  - `3807r1_before_bow_full.jpg` vs `3807r1_after_bow_full.jpg`, `3807r1_H9E_cam26_sheet.jpg`, and `3807r1_H9E_cam170_sheet.jpg`: the old protruding octagonal collar and deep round bore are completely gone, and nothing protrudes past the blunt bow face beyond the thin `0.065 u` mouth trim frame (matching H8 and H10).

## Ryan's Bar (`docs/RYANS_BAR.md`)

Applicable groups: **All visuals** and **Ships** (`#5` damage/explosion, **Effects**, and **Sound and screens** do not apply to static intact ship look sheets).

### All visuals
- **1. Realistic and cinematic (R523): FAIL.** Strong silhouette and glowing trench read at cam 26 and cam 170 (`3807r1_H9E_cam26_sheet.jpg`, `3807r1_H9E_cam170_sheet.jpg`), but the `x = 6.86` hull-corner clipping crease and blank stuck-on chin blocks break realism up close (`3807r1_after_bow_full.jpg`).
- **4. No empty-looking husks (R209): PASS.** Solid armoured prow with recessed capacitor coils, emitter housing, and glowing blue lens visible through both mouth and roof window (`3807r1_after_bow_full.jpg`, `3807r1_H9E_cam26_sheet.jpg`).
- **7. Everything part of one cohesive model, not faked with paint (R558): FAIL.** The `H9E_bow_block` hull shoulder at `x = 6.86` clips out through its own `H9E_bow_panels` cladding in `3807r1_after_bow_full.jpg`, `3807r1_H9E_bow_sheet.jpg`, and `3807r1_H9E_cam26_sheet.jpg`.
- **12. Scale of model and hex (R247): PASS.** Cruiser length, beam, saddle, turrets, and 4-coil trench (`1.30 x 0.74 u`, sitting cleanly between H8 Cordon's 3-coil destroyer trench and H10 Dominion's 6-coil battleship trench) keep consistent fleet scale (`3807r1_H9E_bow_sheet.jpg`, `3807r1_H9E_cam26_sheet.jpg`, `3807r1_H9E_cam170_sheet.jpg`).
- **14. Zoom-in quality, not just battle camera (R509): FAIL.** Both the flank panel clipping seam and the two blank raised chin slabs stand out immediately in `3807r1_after_bow_full.jpg` and `3807r1_H9E_bow_sheet.jpg`.

### Ships
- **8. Cut-in seams, fine detail on every part (R549): FAIL.** The lower bow chin slabs (`H9E_bowplate_4`, `H9E_bowplate_5`) are smooth blank raised boxes with zero cut-in seams, fasteners, or recessed hardware (`3807r1_after_bow_full.jpg`).
- **9. Factions unique and distinct (R151): PASS.** Reads cleanly as Meridian Directorate Navy alongside Cordon and Dominion (`3807r1_H9E_bow_sheet.jpg`).
- **10. Warship, not naval (R185): PASS.** Heavy armoured space-warship prow with recessed spinal ion emitter (`3807r1_H9E_cam26_sheet.jpg`, `3807r1_after_bow_full.jpg`).
- **11. Weapons match actual in-game weapons (R241): PASS.** Single recessed forward ion emitter trench (`I1`, slot `F`) plus existing twin turbo turrets (`T1`, `T2`), aligned with the firing lane (`3807r1_H9E_cam26_sheet.jpg`, `3807r1_after_bow_full.jpg`).

## Keep in Run 2 (do not regress)

- Keep the blunt bow block proportions, continuous flat belly join with the saddle, and complete removal of the old octagonal collar.
- Keep the four-coil `hegemony_H10.ion_trench`, open roof window, and bright cam 26 / cam 170 blue emitter visibility (`3807r1_H9E_cam26_sheet.jpg`, `3807r1_H9E_cam170_sheet.jpg`).
- Keep the existing approved Spineguard saddle, capacitor hoops, turrets, nozzles, and paint stack untouched.

## Evidence Crops (`<= 720 px` tall)

![H9E r1 shoulder corner clipping flank panels](look_3807_h9e_r1/crop_1_shoulder_clip.png)

![H9E r1 blank raised chin slabs beside H8 Cordon and H10 Dominion](look_3807_h9e_r1/crop_2_chin_blocks_vs_family.png)
