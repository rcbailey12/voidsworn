# Look Review: Issue #2851 Run 20 (pc-out-2851r20 at eeb274ff / 368be31)

Verdict: PASS

Refs #2851.

**Item reviewed:** Relay branch `pc-out-2851r20` in `rcbailey12/voidsworn-relay` at `eeb274ff` (six r19-vs-r20 pairs at cam 26 plus `mouth_check.txt`), `55d5d89` (`r2_20261206_052728` installed-vs-r20 main sheet, native frames, 12 anchor sheets, and Blender/Godot ship proofs), and `368be31` (`note_20261206_r20_mouths/README.md`).
**Source pin and stage:** `codex/issue-2851` at `6adf058d9d680f87d79f6321176251d3f22fe748` (code at `f394b690`), stages `4_parts_kit 5_paint_bake 6_lod 7_export` rebaked for `V16_37` (Sunward Vigil, `voidsworn_S10`) and `V17_37` (Sunward Hammer control, `voidsworn_V17`). Pre-merge pilot capture, not installed.
**Change visibility:** Yes. Every fix asked for by issue #2851 run 20 is clearly visible at native size across the installed-vs-r20 main sheet (`V16_37_2851r20_before_after.png`), the r19-vs-r20 cam 26 pair (`frontier_07_V16_37__c26_r19_vs_r20.png`), the native cam 26 and 170 stills (`07_V16_37__c26.png`, `07_V16_37.png`), the Blender shaded and clay proofs (`S10_side.png`, `S10_side_clay.png`, `S10_top.png`, `S10_top_clay.png`, `S10_below.png`, `S10_below_clay.png`, `S10_concept_cl.png`), and the Godot hero shots (`V16_37_hero_front.jpg`, `V16_37_hero_rear.jpg`, `V16_37_d.jpg`). All R551 plating gaps from run 19 are closed with real 3D kit geometry, and the Vigil now sits right beside Hammer as a smaller sibling from the same foundry.

## Problems (Non-Blocking Notes Only; Zero Blocking Hull Problems)

No blocking hull, material, R551, anchor, or control-regression problems remain on `V16_37` for issue #2851 run 20. The items below are bench/scope observations and minor polish notes recorded against the standing tests:

### 1. Bench capture note: four mount-mouth pairs excluded, and they still frame `H9_23` (not `V16_37`)
- **Where in the frame:** All four `mouths/pairs/V16_37_mouth_side{A,B}_frontquarter__c{26,60}_before_after.png` sheets (mean diff `0.02` in `mouth_check.txt`).
- **Likely cause:** Per `note_20261206_r20_mouths/README.md`, these four pairs are excluded from this verdict. Looking at `V16_37_mouth_sideA_frontquarter__c26_before_after.png` at native size, the ship shown from behind the stern has two bright cyan-white circular engine glows, a flat stepped dorsal hull with zero cathedral radiator spires, and Meridian rectangular panel lines. That is still the Meridian target cruiser (`H9_23`), not the Sunward Vigil (`V16_37`), which explains why installed vs r20 differs by only `0.02` even though Vigil's dorsal deck and aft flank changed substantially. Future 2851 mouth-row bench runs should fix the camera target ship selection in addition to lowering elevation and tightening FOV.

### 2. Pre-existing renderer FX at pin `6adf058d` (out of scope for #2851 run 20; tracked in #2908)
- **Where in the frame:**
  - `frames/after/moments/h2851_V16_37__c170.png` (panel 2) and `h2851_V16_37__c26.png` (panel 2): heavy-hit impact sparks still streak outward as straight radial lines, failing Ryan's "never straight-line sparks" standing test.
  - `frames/after/moments/d2851_V16_37__c26.png` (panel 3) and `d2851_V16_37__c170.png` (panel 3): the break fire remains the pre-2908 hazy pale-orange glow with low dark-soot contrast.
- **Likely cause:** Renderer pin `6adf058d` predates the #2908 FX work; both effects appear identically in the `before` frames and are explicitly out of scope for #2851 run 20. Noted here to keep standing-test reporting complete.

### 3. Minor underside bow specular glint and unplated cheek endcap (non-blocking)
- **Where in the frame:**
  - Lower forward bow underside in `ships/V16_37/shots/V16_37_b.jpg`: a bright white specular glint still catches the grazing key light, though strake seams and rivet texture now visibly break up the surface (unlike r19's blank smooth ramp).
  - Aft sloped tail cap of the paired capacitor cheek housings (`S10_cheek_p`, `S10_cheek_s`) behind louvre `C3` in `S10_side.png` and `S10_top.png`: the short angled tail cap stays plain chamfered `siron2` rather than plated.
- **Likely cause:** Direct grazing specular angle on the curved bow underside in the `V16_37_b` lighting rig, and cheek plating stopping ahead of the short tapered tail cap. Neither creates an R551 gap or harms the camera 170/26 battle read.

### 4. Unrebuilt probe pilots in anchor sheets (expected, not in run 20 scope)
- **Where in the frame:** `anchors/after_H10_23_anchors.png` and `anchors/after_C14s_23_anchors.png` still carry their pre-existing off-hull anchor counts because run 20 rebaked `V16_37` and `V17_37` only.

---

## What Works

- **All six run 20 Vigil fixes landed cleanly in real 3D geometry:**
  1. **Continuous strakes under bolt-on fittings (R551):** `S10_top.png`, `S10_top_clay.png`, `V16_37_d.jpg`, and `S10_side_clay.png` confirm full edge-to-edge riveted strake courses running beneath hatches `H1..H4`, hoist `HB1`, spine tie braces, the two lit frost lamps, and all dark inspection fittings (which now sit cleanly on top of the strakes via `+ PLATE_RISE`). Only true recesses (`V1..V3` reactor vents, `Q1`/`Q2` thrusters, and the four Sear battery collars per side) cut tight framed split bays, leaving zero bare craters.
  2. **Aft upper flank and stern bevel fully plated:** In `frontier_07_V16_37__c26_r19_vs_r20.png`, `07_V16_37__c26.png`, `S10_side.png`, `S10_side_s.png`, and `V16_37_hero_rear.jpg`, continuous riveted strakes now fill the entire aft upper flank (`x = -2.9` to `-6.45`) between `V1`, `V2`, `V3`, past `Q2`, right up to the riveted engine collar. The aft broadside bevel ahead of the engine ring is fully plated with no orphan square plate.
  3. **Broadside casemate wall and gun lips fully plated:** In `S10_side.png`, `S10_side_clay.png`, `S10_side_s.png`, `S10_hero.png`, and `07_V16_37__c26.png`, every bay between all four Sear ports (around `G1`, center bay, around `G2`), forward of port 1, and aft around the circular collared boarding hatch `hp_board` is tiled with tight horizontal strakes. Both `S10_lip_upper` and `S10_lip_lower` carry riveted strakes across their top, outer edge, and underside (confirmed in `S10_below_clay.png`).
  4. **Two-course spine block walls:** `S10_side.png`, `S10_side_clay.png`, `S10_concept_cl.png`, and `V16_37_d.jpg` show two crisp horizontal riveted strake courses running along both side walls of `S10_spine` under the five cathedral spires, with broader strakes on top.
  5. **Cohesive plate read, prouder rivets, staggered ribs, cheek skirts, and belly ramps:** Comparing `07_V16_37__c26.png` side by side with Hammer (`08_V17_37__c26.png`), toning down the bright bevel halo and deepening cavity grime lets alternating `siron` and `siron2` strakes interlock with heavy forged-iron authority instead of reading as isolated pale plaques. Rivet rows catch highlights cleanly at camera 26. The stacked bow cross-rib column at `x = +3.2` is gone (ribs stagger across lanes). Both paired capacitor cheek housings wear bolted `siron2` skirts along both long hull seams (`S10_top.png`, `S10_concept_cl.png`). `S10_belly` forward and aft ramps are tiled with tapering strakes (`S10_below.png`, `S10_below_clay.png`).
  6. **R551 regression guard in place:** `tools/blender/kits/shared/surface_language_selftest.py` (at `f394b690`) now measures per-facet fitting-drop area share (fails above 40%) and longest bare run (fails above 0.8 u), and asserts all four gun lips and the two-course spine wall plating.
- **One-model fidelity and render cleanliness:** Every strake, bevel, lap, cross-rib, rivet stud, skirt, collar, hatch, and brace is real 3D mesh geometry verified in clay proofs (`S10_side_clay.png`, `S10_top_clay.png`, `S10_below_clay.png`, `S10_hero_clay.png`). No painted seams or faction colour bands (R523), no z-fighting, no texture blur or filtering artifacts, and no flat unshaded emission.
- **Clean battle scaling, damage, and anchors:** `07_V16_37.png` (cam 170) and `07_V16_37__c26.png` (cam 26) read crisply with zero aliasing or clutter. `after_V16_37_anchors.png` confirms **0 of 51 markers off the hull** (18 exported light fixtures, keeping Hammer's 2-lit-lamps-per-side discipline). `V16_37_check.json` passes with 0 problems (78,754 triangles; 25,460 authored interior triangles across 10 rooms), `detail_check.json` passes all three floors (normal 1.69 deg, albedo 0.331, rough 0.189), and `surface_check.json` reports `bare: 0`, `room: 0`. The death break (`d2851_V16_37__c26.png`) splits cleanly midships with dark R420 interiors visible and zero exterior plates poking through wounds or cut walls.
- **Controls untouched:** Hammer (`V17_37`) before vs after at camera 26 (`08_V17_37__c26.png`, excluding caption) has a mean absolute pixel difference of `0.00001 / 255` (max diff `1 / 255`), and `H10_23` and `D21_23` remain completely untouched (`frontier_03_H10_23__c26_r19_vs_r20.png`, `frontier_28_D21_23__c26_r19_vs_r20.png`).
