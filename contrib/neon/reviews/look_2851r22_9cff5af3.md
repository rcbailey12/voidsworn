# Neon Look Review: Issue #2851 Run 22 (Vigil V16_37, Direction A Forged Scale with Lapped Citadel Courses)

Refs #2851.

**Verdict: PASS**

Reviewed at native resolution from relay branch `pc-out-2851r22` (`rcbailey12/voidsworn-relay`, relay commit `9cff5af3`, folder `r2_20261206_164720`), built from `codex/issue-2851` at `63233070` (`V16_37.glb` sha256 `95387392bdb7`). Inspected all 5 compare files (`V16_37_2851r22_installed_r21_r22_hammer.png` and the 4 close crops: bow collar, midship scale and clinker, mid flank, stern collar), `sheets/V16_37_2851r22_before_after.png`, native `07_V16_37__c26.png` and `07_V16_37.png`, Hammer control `08_V17_37__c26.png` and `08_V17_37.png` (before vs after), `after_V16_37_anchors.png`, hit and death moments (`h2851_V16_37__c26/c170.png`, `d2851_V16_37__c26/c170.png`), Godot hero/turnaround/LOD shots (`V16_37_hero_front/rear.jpg`, `V16_37_q/s/t/u/b.jpg`, `voidsworn_battle_near.jpg`, `S10_hand_d1.2/d3.1/d8.25/d17.4.png`), and Blender clay + paint proofs (`S10_hero/side/top/below.png`, `S10_concept_cl.png`, `S10_*_clay.png`).

**Is the requested change visible?** Yes. All five items in the Run 22 brief are visibly landed and resolved at native pixels. Run 21's single-row `>>>>>` chevron ribbon and silver zipper glare are replaced across the midship citadel by broad 3-course longitudinal clinker strakes with merged `siron` lips and readable proud rivets, while tapered chevron lames remain on the narrowing bow spearhead and stern quarter. At cam 170, the diagonal hash is gone and the widened, darkened collars and three station bands read cleanly as macro breaks. Ready for Ryan's R547 look.

---

## Run 22 Checklist (Items 1 to 5)

1. **Midship clinker strakes, bow/stern tapered lames, merged lips, spine/casemate match: PASS.**
   - `compare/V16_37_c26_midship_scale_clinker_installed_r21_r22.png`, `compare/V16_37_c26_mid_flank_installed_r21_r22.png`, `S10_side_clay.png`, and `S10_below_clay.png` confirm that the midship upper flank, lower flank, and belly now carry 3 staggered longitudinal clinker strake courses between the three station bands, transitioning into tapered chevron lames at the narrowing bow spearhead and stern quarter.
   - The harsh bright `sworn` zipper-lip glare from run 21 is gone; chamfered lips are merged into the plate geometry in `siron` with restrained edge wear.
   - `S10_lip_upper` and `S10_lip_lower` (casemate shelves above and below the 4 Sear broadsides) and `S10_spine` sides now carry matching stepped clinker/ribbed geometry and rivets instead of bare flat rectangles (`S10_top_clay.png`, `V16_37_c26_midship_scale_clinker_installed_r21_r22.png`).
2. **Cam 170 readability and macro breaks: PASS.**
   - In `07_V16_37.png` and the bottom row of `compare/V16_37_2851r22_installed_r21_r22_hammer.png`, run 21's noisy diagonal chevron hash is eliminated. Longitudinal strakes hold crisp horizontal lines at battle distance, and the widened/deepened bow collar, stern collar, and three midship station bands with darker `siron2` recess borders read immediately as clean dark vertical macro breaks, matching installed Hammer's clarity while keeping a distinct Sunward silhouette and finish.
3. **Aft vent bay, bow cheek pad, BOARD0/1 pad, and decals: PASS.**
   - **Aft vent bay (`V1..V3`, `Q2`):** `compare/V16_37_c26_stern_collar_installed_r21_r22.png` and `S10_side_clay.png` show fitted, riveted horizontal clinker strakes cleanly framing the three vent grilles and twin amber `Q2` housing instead of run 21's bare flat slabs.
   - **Bow cheek pad and hull number `16`:** `compare/V16_37_c26_bow_collar_installed_r21_r22.png` and `S10_side.png` show a clean riveted cheek collar pad forward of the bow collar (no chopped half-chevrons), with the white hull number `16` sitting flat and unbroken on the calm cheek panel.
   - **`BOARD0/1` seating:** `compare/V16_37_c26_stern_collar_installed_r21_r22.png` and `S10_side_clay.png` show the circular boarding hatch seated flush inside a squared recessed collar pad with zero gap or chevron collision.
   - **Heat-shed decal:** `compare/V16_37_c26_midship_scale_clinker_installed_r21_r22.png` and `S10_top.png` show the white wavy heat-shed decal moved off the flank step onto the calm flat upper-deck panel beside the forward end of the spire superstructure.
4. **Triangles (no budget cut, R553) and readable proud rivets: PASS.**
   - `ships/V16_37/export/V16_37_check.json` and `V16_37_export.json` report **107,994 exterior triangles** (`52,520` hull + `55,474` part surfaces) plus **25,460 authored interior triangles** (`19.1%` of the ship across 11 surfaces; interior UVs on 10 of 10 room surfaces; trim maps on 10 of 10 room materials) = **133,454 total LOD0 triangles**. No triangle cut was made.
   - In all four cam 26 close crops (`bow_collar`, `midship_scale_clinker`, `mid_flank`, `stern_collar`), the proud rivets along the bow/stern collars, station bands, clinker lap seams, bow cheek frame, and aft vent strakes read clearly as crisp specular pinheads at native cam 26 instead of vanishing into sub-pixel noise.
5. **Warm oil-rubbed bronze and hammered `siron` normal relief: PASS.**
   - `sbronze` stays strictly confined to Sear port bezels (`S10_portbezel_*`) and spire roots (`S10_spirecollar_*`) with zero bleed elsewhere, and now reads with a restrained, warm oil-rubbed foundry bronze tone (never bright gold) in `S10_side.png`, `S10_hero.png`, and the midship/stern crops.
   - Hammered/rolled micro-normal breakup on `siron` raises `ships/V16_37/recipe/detail_check.json` normal relief from `1.444 deg` in run 21 to **1.83 deg** (`1.825 deg`, floor `1.44`, `+0.39 deg` headroom), with albedo contrast `0.272` (floor `0.230`) and roughness spread `0.193` (floor `0.120`).

---

## Minor Non-Blocking Notes (Not Blocking PASS)

1. **Dorsal spine Sunward starburst stencil crosses the forward station band rib.**
   - **Where in the frame:** `ships/V16_37/recipe/r/S10_top.png` and `S10_concept_cl.png`, center-left along the dorsal spine ridge right where the forward station band meets `S10_spine`.
   - **Likely cause:** The top-down spine decal projection sits directly on the forward station-band transverse rib rather than centered inside a calm dorsal spine bay. It is barely visible at cam 26 (`07_V16_37__c26.png`), so it does not block sign-off; nudging it fore or aft onto a flat spine bay in a later polish pass will make top-down proofs completely spotless.
2. **Bench `mouths/` framing note (pre-existing, unrelated to `V16_37`).**
   - **Where in the frame:** `out/mouths/after_V16_37_mouth_sideA_frontquarter__c26.png` and `sideB_frontquarter__c26.png` still show the Meridian target ship `H9_23` rather than `V16_37` due to the slot bench camera target patch (`out/mouths/README.txt`). Does not affect any `V16_37` fleet still, hero shot, crop, or moment capture.

---

## What Works (Standing Tests Verified)

- **One-model rule (real 3D geometry):** Clay proofs (`S10_hero_clay.png`, `S10_side_clay.png`, `S10_top_clay.png`, `S10_below_clay.png`) verify that every clinker strake course, tapered bow/stern chevron lame, widened collar, recessed station band, `BOARD0/1` recessed pad, bow cheek pad, aft vent strake, spine rib, and proud rivet row is real 3D mesh geometry, with zero painted panel lines or normal-map fakery standing in for shape. `surface_check.json` confirms `0` bare and `0` room pixels across all 6 views.
- **R551 fit and seams:** All strakes, collars, station bands, casemate shelves, vent bay frames, and recessed pads sit flush and tight to the hull with no floating plates, clipping, or odd gaps across top, side, underside (`V16_37_u.jpg`), and three-quarter hero angles (`V16_37_hero_front.jpg`, `V16_37_hero_rear.jpg`).
- **R523 realistic and cinematic finish:** Hammered dark gunmetal iron (`siron`), darker recessed band iron (`siron2`), restrained oil-rubbed foundry bronze strictly on Sear bezels and spire roots, and zero painted faction colour bands. No Chorus organic/ribbed echo.
- **Damage, wounds, and death splits (R529 and Sunward lingering break fire):** `h2851_V16_37__c26.png`, `h2851_V16_37__c170.png`, `d2851_V16_37__c26.png`, and `d2851_V16_37__c170.png` show clean wounds cut directly through the clinker hull and a dramatic multi-piece death split along authored seams, with zero straight-line sparks, zero floating exterior plates, warm lingering Sunward break fire transitioning to volumetric smoke/gas plumes, and cleanly revealed dark authored interiors (`25,460` tris, R420 dark palette).
- **No blur, texture filtering artifacts, z-fighting, or flat emission:** `2048x2048` lossless normal/ORM maps hold sharp detail at cam 26 and clean macro readability at cam 170; LOD handoffs (`S10_hand_d1.2.png` through `S10_hand_d17.4.png`) stay smooth without popping or z-fighting; spire louver glow and engine plumes read with volumetric/layered depth rather than flat emission.
- **Hammer control (`08_V17_37`) unchanged:** `frames/before/fleet/frontier/08_V17_37__c26.png` vs `after/08_V17_37__c26.png` and `before/08_V17_37.png` vs `after/08_V17_37.png` are visually identical (timestamp only).
- **Hard points and silhouette intact:** `after_V16_37_anchors.png` reports **0 of 51 markers off the hull** (`V16_37_check.json` `ok: true`, `problems: []`), with all 4 Sear broadsides per side, bow Oath lance, 5 ember radiator spires, and twin engine nozzles unobstructed.
