# Look Review: Issue #1412 Final Bake and Install (Picket H7_23 and Cordon H8_23)

- **Item:** relay branch `pc-out-1412final`, relay commit `da667623` (`1412final_20261206_1136_414b0fef`)
- **Issue / revision / stage:** issue #1412, final bake and install from `main` `414b0fef03f9d65dc6d23e057cc2a9c999b695c8` (PR 2975 merged), published into `build\godot` with `publish_ship.bat` (`H7_23` GLB `bdb6d616...`, `H8_23` GLB `f55d94a5...`, both matching `before_cache_check.txt` and `receipt.json` across all 12 listed files).
- **Images inspected at native pixels (all 24 relayed stills):**
  - Installed `look_bench` cams 26 and 170 (`installed_c26_c170/`): `final_H7_23__c26.png`, `final_H7_23__c170.png`, `final_H8_23__c26.png`, `final_H8_23__c170.png` (and verified pixel-by-pixel against approved pilots `pc-out-1412r8` `cfee9f91` for `H7_23` and `pc-out-1412r5` `76944239` for `H8_23`).
  - Ship job hero renders (`ship_H7_23/hero/`, `ship_H8_23/hero/`): `H7_23_hero_front.jpg`, `H7_23_hero_rear.jpg`, `H8_23_hero_front.jpg`, `H8_23_hero_rear.jpg`.
  - Installed `a4shots` close and battle stills (`publish_H7_23/shots/`, `publish_H8_23/shots/`): `_q.jpg`, `_t.jpg`, `_s.jpg`, `_u.jpg`, `_b.jpg`, `_d.jpg`, `hegemony_battle.jpg`, and `hegemony_battle_near.jpg` for both ships.

**Verdict: PASS**

## Is the requested change visible?

Yes. Both escorts requested in issue #1412 are baked, installed, and verified live in the game cache with zero install regressions:

1. **Installed Picket `H7_23` matches the approved Run 8 pilot (`15a22506`, `pc-out-1412r8` `cfee9f91`):** Comparing `installed_c26_c170/final_H7_23__c26.png` and `final_H7_23__c170.png` directly against `pc-out-1412r8` yields `mean diff = 0.000` (`max channel delta = 2/255` at cam 26, `0/255` inside the ship box at cam 170). All five Run 8 fixes are clearly visible: continuous flush armor plates conforming bow-to-stern across the tapered dart loft, no black glossy deck plates, dark charcoal double-framed break collars, narrow flank service wells, and the recessed cyan-blue bow ion intake with no stray port bus-bar sliver. `H7_23_u.jpg` and `H7_23_b.jpg` also confirm Ryan's flat worked belly (no curved speedboat keel) with 10 flush slatted cooler cassettes and twin rectangular blue-lit stern engine nozzles.
2. **Installed Cordon `H8_23` matches its approved build (`b3f01167`, `pc-out-1412r5` `76944239`):** Comparing `installed_c26_c170/final_H8_23__c26.png` and `final_H8_23__c170.png` directly against `pc-out-1412r5` yields `mean diff = 0.000` (`max channel delta = 4/255` at cam 26, `0/255` inside the ship box at cam 170). The anvil bow with its 35 percent step, three-ring recessed blue-lit ion trench visible through the open roof window, centreline twin-barrel plasma lance turret, dark collars, and twin stern nozzles match identically.
3. **No install defects:** `before_cache_check.txt`, `publish_H7_23/result.txt` (`INSTALL READBACK PASS code=H7_23 nodes=16`), and `publish_H8_23/result.txt` (`INSTALL READBACK PASS code=H8_23 nodes=15`) confirm exact GLB/cache parity. No missing parts, wrong maps, untextured or black faces, z-fighting, or cache mismatches appear in any angle.

## Problems (minor, non-blocking observations only)

No blocking visual defects or install regressions were found. Three minor non-blocking notes visible in the close `a4shots` studio stills (all inherited from the approved Meridian kit/sheets, not introduced by the final bake or install):

1. **Flat white readout on flank `hblue` light-race strips and `hwin` windows in close studio lighting (minor, non-blocking)**
   - **Where in the frame:** Along the waist light-race strip in `publish_H7_23/shots/H7_23_s.jpg`, `H7_23_q.jpg`, and shadowed flank of `H7_23_b.jpg`; along the double bow and single aft flank strips, crew-deck windows, and aft side grid in `publish_H8_23/shots/H8_23_s.jpg`, `H8_23_q.jpg`, `H8_23_b.jpg`, and `H8_23_d.jpg`.
   - **Likely cause:** `tools/blender/kits/hegemony/stack.py` assigns flat unmapped emission (`GLOW_FLAT['hblue']` at `STRIP_PEAK = 0.74`, `hwin` at `WINDOW_PEAK = 0.60`), which pushes to bright pale icy-white (`RGB ~208 to 246`) under the closer, darker-background `a4shots` studio rig. Under real in-game `look_bench` lighting (`final_H7_23__c26.png`, `final_H8_23__c26.png`) and hero renders, these strips sit cleanly in the approved Meridian family register matching `H10_23`.

2. **Dark `htrim` checkerboard patches on Cordon's underside panel grid (minor, non-blocking)**
   - **Where in the frame:** Center bow anvil belly and two transverse belly rows on the aft body in `publish_H8_23/shots/H8_23_u.jpg` (also faintly visible on the underside in `H8_23_b.jpg`).
   - **Likely cause:** `tools/blender/build_sheets/ships/hegemony_H8.py` passes `mats=('hgrey', 'htrim')` to `HP.module_panels` (unlike `H7_23` Run 8 and `H10_23` which use `('hgrey', 'hpanel')`). This is unchanged from Ryan's approved `b3f01167` Cordon build and is hidden from normal battle camera angles (`c26` and `c170`).

3. **Isolated 1-pixel grazing specular glints on a few sunward deck plate bevel lips (minor, non-blocking)**
   - **Where in the frame:** Forward midship transverse panel seams in `publish_H7_23/shots/H7_23_d.jpg` and `installed_c26_c170/final_H7_23__c26.png`, plus a tight specular catch along the sunlit dorsal bevel edge of `H8_23_s.jpg` and `H8_23_b.jpg`.
   - **Likely cause:** Grazing-angle directional sun reflection off crisp 3D beveled panel edges, consistent with Run 8 and approved `H10_23`.

## Standing checks summary

- **ONE model:** Pass. Hull armor plates, bevelled seams, collars, clamps, recessed ion intakes/trench, casemate/turret hardware, hatches, vents, and belly coolers all read from real geometry, kit parts, and baked surface maps on both ships.
- **R551 (panels, seams, gaps):** Pass. `H7_23` plates conform cleanly around the tapered dart loft, bow intake, hatches, sensor fin, barbette, and stern deck with no crumbs or hull gaps; `H8_23` anvil and aft-spine plates seat cleanly with no seam gaps across break collars.
- **Realistic and cinematic / R523 (no painted faction colour bands):** Pass. Both ships carry matte gunmetal/slate naval plating with dark charcoal structural break collars and no painted faction colour stripes, matching `H10_23` as one Meridian Directorate family.
- **R529 (damage, explosions, fire, sparks):** Not shown in this relay pack (at-rest installed `look_bench`, hero, and `a4shots` stills only; export checks confirm destruct v2 interiors and break seams pass on both ships: `H7_23` 3 segments, 2 joints, 24 rooms, 13,873 interior triangles, 50,438 labelled triangles; `H8_23` 3 segments, 2 joints, 13 rooms, 14,464 interior triangles, 66,196 labelled triangles).
- **Blur / texture filtering:** Clean. All 2048x2048 hull and parts maps stay crisp even in the macro detail shots (`H7_23_d.jpg`, `H8_23_d.jpg`), and both detail checks pass (`H7_23`: normal `2.00 deg >= 1.34`, albedo `0.154 >= 0.130`, rough `0.176 >= 0.140`, `739,833` texels; `H8_23`: normal `1.99 deg >= 1.34`, albedo `0.135 >= 0.130`, rough `0.165 >= 0.140`, `787,894` texels).
- **Z-fighting:** None observed across all 24 images.
- **Flat emission:** Bow ion intakes/trench and twin rectangular stern nozzles use rich graded cyan-blue emission maps behind dark capacitor bars and nozzle vanes; only the narrow flank `hblue` strips and `hwin` windows use flat unmapped emission (flagged above as minor, non-blocking in studio `a4shots`).

## What works

- **Exact pilot-to-install fidelity:** Both installed ships reproduce their Ryan-approved pilot renders (`H7_23` r8 `15a22506`, `H8_23` r5 `b3f01167`) with `0.000` mean pixel difference at cams 26 and 170 and exact SHA-256 GLB cache parity.
- **Cohesive Meridian escort family:** Side by side in the installed captures, Picket `H7_23` (sleek tapered dart frigate with recessed 4-bar bow intake and 3-barrel dorsal flak turret) and Cordon `H8_23` (heavy anvil destroyer with open-roof three-ring ion trench and twin-barrel plasma lance turret) share identical material values, dark double-framed break collars, machined detail density, and twin blue-lit rectangular engine pods.
- **Clean underside and macro geometry:** The newly visible `a4shots` close-ups (`_d`, `_u`, `_b`, `_t`) confirm solid 360-degree workmanship, including Picket's flat worked belly with 10 recessed cooler cassettes, clean turret barbettes and barrels, and crisp brushed-metal micro-grain with no holes, floating fittings, or broken normals.
