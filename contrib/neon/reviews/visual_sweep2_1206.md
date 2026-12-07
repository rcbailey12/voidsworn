# Visual Sweep 2 Review (Dec 6 2026)

Reviewed by: Neon (Gemini visual review)
Issue: #2996
Repo base checked: `main` `a73379ab2`
Image source: `rcbailey12/voidsworn-relay` (`pc-out-*` branches listed per item, inspected at native 1:1 pixels)
Standards applied:
- **One-model rule:** Damage, material, exterior, fine detail, and weapons come from the ship's own geometry, kit, and hull finish, never a separate paint layer or shader standing in for shape.
- **R551:** Panels, seams, and tiling fit the hull shape with no odd gaps, untiled strips, or sliver plates.
- **R523:** Realistic, cinematic value and material finish, no painted faction colour bands.
- **R529:** Brief initial flame on explosions or torpedo vents, then vapour/gas, no persistent flame cores (with Ryan's Dec 6 note that Sunward break fire may linger longer); never straight-line sparks; Chorus never shows lime glowing balls (R506).

Overlap note: Per Board dispatch (Dec 6 01:22Z), exact relay branches already assigned to `neon/issue-2982` Round 2 (`pc-out-2908r3`, `pc-out-2886cap`, `pc-out-2866r8close`, `pc-out-cohesion1204`, `pc-out-2924r6`, `pc-out-2486r7`) are not re-reviewed here and are listed below as `reviewed in neon/issue-2982 Round 2`. Newer branches (`pc-out-2894r10cmp`, `pc-out-2914r4`) and all non-overlapping items are reviewed in full below.

## Summary Verdicts

| # | Item | Relay Branch(es) | Verdict | One-Model Rule | One-Line Read |
|---|------|------------------|---------|----------------|---------------|
| 1 | **Chorus shell and grown sacs (2894)** | `pc-out-2894r10cmp` (`pc-out-2894r9cmp` for history) | **FIX FIRST** | Passes on sac/shell merge | Grown sacs and orifices fix r4's bolted-on spheres and r9's closed lumps, but r10 washes out r4's fibrous chitin grain into blotchy wax, leaves jagged V/N specular normal pinches next to sac mouths, and keeps glossy plastic/blue-white shadow sheen. |
| 2 | **Glasswright lattice crossbar (2914)** | `pc-out-2914r4` | **FIX FIRST** | Partial break (rear bar + bow spikes) | Lattice bridge replaces r4's flat purple disc, but upper-right stern ribs overhang as lumpy blobby nubs, two dark pinholes sit under the bridge gem, the rear bar mismatches the bone-white lattice, and the twin bow spikes remain flat matte lavender plastic. |
| 3 | **Sunward Hammer and Hearth capitals (2483)** | `pc-out-2483r10`, `pc-out-2483install` | **FIX FIRST** | Passes hull/guns; fails R551 + flat stickers | Strong forged-iron silhouettes and broadside guns, but both hulls carry white MS-Paint-like zigzag squiggles on the midship deck, sunburst decals clipped in half by the dorsal ridge, flat pure-white discs and flat solid orange emission bars, and R551 bow-edge/hangar-roof panel tiling mismatches. |
| 4a | **Neutral station (2486)** | `pc-out-2486r7` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 4b | **Shipyard (2924)** | `pc-out-2924r6` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 5 | **Chorus deaths and effects (2827)** | `pc-out-2827r9` | **FIX FIRST** | **BREAKS one-model** | Heavy bioplasma hit wound on `B16_23` is a coarse, flat-shaded low-poly brown crumpled-paper lump stuck onto the outside of the carapace; both heavy hit and capital split rupture effects are far too faint to read at cam 60/26. |
| 6 | **Ship contrast under battle light (2569)** | `pc-out-2569r7` | **FIX FIRST** | Passes (R523 clean) | Lit-side material readability improves sharply across Eclipse, Sunward, Meridian, and Corsair with no colour bands, but harsh low-angle shadows crush `O1_37` station (diff 16.90), Meridian turret wells, and Corsair stern/superstructure to solid `#000000` black and leave sooty charcoal blotches on shaded Glasswright ceramic. |
| 7a | **Interiors 2866 r8** | `pc-out-2866r8close` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 7b | **Seam vents / cut caps (2886)** | `pc-out-2886cap` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 8a | **Glasswright and Chorus look variants (2878)** | `pc-out-2878r3` | **FIX FIRST** | Partial break (pre-2894/2914 parts) | `C1+A3b` and `G3s` are the clear winners, but raking light (`key90`) exposes coarse stucco/concrete pitting on `G3` and blotchy bump on `G3s`, Glasswright still has the flat purple crossbar disc and lavender bow spikes, and Chorus retains glazed-plastic nose speculars, a hard nose seam, and flat orange mouth grilles. |
| 8b | **Faction cohesion sheet** | `pc-out-cohesion1204` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 9a | **2908 r3 fireball** | `pc-out-2908r3` | **Reviewed in `neon/issue-2982` Round 2** | See 2982 Round 2 | Exact branch covered in `neon/issue-2982` Round 2 (no newer relay branch). |
| 9b | **1423 r9 (E15 Gatehouse pilot)** | `pc-out-1423r9` | **FIX FIRST (no images relayed)** | Unverifiable (0 sheets) | Ship build and `detail_floor.json` passed (albedo 0.408 vs 0.400 floor), but both `r9` (`exit 3`) and `r9b` failed at look bench (`0 of 2 sheets`), leaving zero images to inspect. |
| 9c | **Pending relays (`2964r8`, `1412r6`, `2851r17b`, `2966r5`)** | `pc-out-2964r8`, `pc-out-1412r6`, `pc-out-2851r17b`, `pc-out-2966r5` | **Not yet relayed** | N/A | Checked live on `rcbailey12/voidsworn-relay`; none of these four branches exist yet (newest remain `2964r7`, `1412r5`, `2851r18`, `2966r4b` from Sweep 1). |

---

## Detailed Reviews

### 1. Chorus shell and grown sacs (2894)

- **Relay branches inspected:** `pc-out-2894r10cmp` (`cmp_20261204_r4_r10`, `B21_11` `C1+A3b`, r4 `80c15921` vs r10 `f239f9ae`, review bake) and `pc-out-2894r9cmp` (`cmp_20261204_r4_r9`, r9 `033818af` for history).
- **Verdict:** **FIX FIRST**
- **One-model rule:** **Passes on sac/shell geometry integration.** Compared to r4 (where sacs read as bolted-on eyeballs collared by grey coiled pipes and the nose had a hard vertical split) and r9 (where sacs were grown from the shell but had smooth, closed blister tips with no openings), r10 grows continuous hull-skin sacs with recessed dark orifices and replaces the stern bulbous caps with organic skin folds around the tentacles.
- **What is wrong and where in the frame:**
  1. **Washed-out, blotchy clay/wax surface replaces r4's crisp fibrous chitin grain** (`B21_11_S1s_r4_r10.png` right panel across the entire upper flank and nose; `B21_11_S2s_r4_r10.png` and `B21_11_shell_starboard_r4_r10.png` right panels). In r4 (left), directional fibrous chitin striations gave the shell crisp micro-relief. In r10 (right), that fine grain collapses into blurry, low-frequency tan-brown mottling that reads like melted wax or wet potato skin.
  2. **Sharp zig-zag / V-shaped specular normal pinches right beside every sac orifice** (`B21_11_S1s_r4_r10.png` right panel lower-left and lower-center sac tips; `B21_11_S2s_r4_r10.png` right panel all three sac tips; `B21_11_S3s_r4_r10.png` right panel middle and aft sacs). Bright white `\/` and `N`-shaped specular kinks appear immediately adjacent to each dark opening.
  3. **Overly glossy, wet-plastic specular highlights and blue-white shadow blobs** (`B21_11_S1s_r4_r10.png` far-right nose highlight bar; `B21_11_shell_starboard_r4_r10.png` glossy white glints on lower sac bulges; `B21_11_shell_port_r4_r10.png` right panel where the pitch-black shadow flank shows shiny cool blue-white latex-like specular hot spots on the rib humps).
  4. **Thin dark diagonal crease across the bow at battle distance** (`B21_11_cam170_whole_hull_r4_r10.png` right panel, mid-bow running diagonally from upper-right to lower-center), and the twin bow mouths lose r4's ringed anatomical rim detail and look smooth/sunk.
- **Likely cause:** In `tools/blender/kits/chorus/armour_variants.py` (`flank_relief` / `scute_sac_skin` / `scute_sac_mouth`), the vertex displacement that pinches the sac orifice creates uneven pole/edge topology and sharp normal discontinuities around the mouth rim, while the baked normal/albedo pass blurs out r4's directional chitin fibers and sets roughness too low (wet glaze), amplifying every mesh pinch and turning shadow-side highlights into plastic/latex sheen.
- **What a fix looks like:** Subdivide or smooth-retopologize the sac-orifice rim rings so vertex normals transition cleanly without V/N specular kinks; restore directional fibrous chitin micro-relief in the albedo and normal maps; raise base carapace roughness from wet-glazed plastic to satin/dry chitin (keeping glossy wetness only inside deep creases or sac mouths); check the bow UV/remesh seam visible at cam 170.

---

### 2. Glasswright lattice crossbar (2914)

- **Relay branch inspected:** `pc-out-2914r4` (`out_20261204_r4_58642893`, `I15_11` `G3s` lattice, before `80c15921` vs after `58642893`, variant bake; contact check passed with 0 failed joins).
- **Verdict:** **FIX FIRST**
- **One-model rule:** **Partial break.** The forward central bridge now grows ribs around a faceted crystal instead of sitting as a flat purple disc on a bare cylinder, which moves toward one-model. However, the rear crossbar still reads as a separate dull-grey smooth tube mismatched to the crisp bone-white hull lattice, and the twin bow spikes still read as flat pastel-lavender painted cones rather than integrated Glasswright ceramic/crystal geometry.
- **What is wrong and where in the frame:**
  1. **Lumpy, overhanging lattice nubs protruding past the stern tip** (`shots/I15_11_lattice_c26.png` right panel upper-right stern tip of the starboard nacelle; confirmed full-frame in `frames/after_intact_I15_11__c26.png` upper-right and visible even at battle distance in `shots/I15_11_lattice_c170.png` right panel upper-right). Where BEFORE smoothly hugged the rounded hull tip, AFTER lets three thick white rib ends jut out into space like dripping candle wax or lumpy knuckles.
  2. **Dark clipping pinholes / lumpy collar on the central crossbar bridge** (`shots/I15_11_lattice_c26.png` right panel center, immediately in front of / below the faceted purple center gem). Two dark circular/oval pits sit directly on the front face of the white crossbar hub where the rib collar pinches unevenly.
  3. **Rear crossbar material/shape mismatch** (`shots/I15_11_lattice_c26.png` right panel upper-center between the two hulls). The aft connecting bar remains a thick dull warm-grey cylinder with a visible dark step where it enters the bright bone-white hull lattice.
  4. **Flat matte pastel-lavender bow spikes** (`frames/after_intact_I15_11__c26.png` lower-left bow of both hulls). Both forward spikes have unshaded flat lavender base cones (`#c98bf0`) with thin white/green candy-cane spirals that read as plastic toys instead of faceted crystal or woven pearl.
  5. **Chunky, uneven rib junctions along the inner port edge** (`shots/I15_11_lattice_c26.png` right panel upper-middle of the left nacelle), where lattice ribs thicken and bulge irregularly.
- **Likely cause:** In `tools/blender/kits/ithar/hull.py` (`_prism_crossbar` and lattice rib generation), the bevelled rib extrusion/offset is not clipped/tapered cleanly to the nacelle stern envelope (causing the overhanging stern nubs), and the forward bridge rib merge pinches into dark AO/self-intersection cavities under the crystal socket. The rear crossbar and bow spikes remain on legacy base geometry/material slots.
- **What a fix looks like:** Taper and clamp the nacelle lattice ribs cleanly inside the stern hull profile so the upper-right silhouette stays sleek; clean up the forward crossbar hub topology to remove the two dark pits under the gem; give the rear crossbar the same crisp woven bone-white lattice finish as the forward bridge; replace the flat pastel-lavender bow cones with shaded faceted crystal/pearl geometry matching the rest of the hull.

---

### 3. Sunward Hammer and Hearth capitals (2483)

- **Relay branches inspected:** `pc-out-2483r10` (`out_20261204_2483r10_ccd48c4a`, hero front/rear shots and build sheets for `V17_37` Bastion Hammer and `V18_51` Hearth G) and `pc-out-2483install` (`out`, installed in game at `ba405ce2`, cams 26/50/170 and close/battle shots).
- **Verdict:** **FIX FIRST**
- **One-model rule and R551:** Silhouettes, riveted dark forged-iron finish, stern engine bells, `V17_37`'s five collared broadside cannons, and `V18_51`'s recessed hangar bay all look cinematic and obey one-model well. **However, both ships fail R551 panel continuity in key zones and carry flat decal/emission defects** that break realism at close/cam-26 inspection.
- **What is wrong and where in the frame:**
  1. **Unexplained white zigzag squiggle marks on the midship dorsal decks of both capitals** (`pc-out-2483install/out/shots/V17_37_d.jpg` center-top and center-bottom of the planked midship deck; `V18_51_d.jpg` upper-center and lower-center of the midship deck; also visible in `V17_37_cam26.jpg` and `V18_51_cam26.jpg`). Pairings of pale white hand-drawn-looking `w`/`s` squiggles sit symmetrically across the dark iron slats, reading like stray paint strokes or broken decal artifacts.
  2. **Sunward sunburst emblem clipped in half by dorsal hull geometry on both ships** (`V18_51_d.jpg` left-center between the twin forward turrets, where the raised forward armor ridge slices right through the sunburst; `V17_37_d.jpg` lower-left bow, where the tapered dorsal spine partially overlaps and cuts off the sunburst stencil).
  3. **Flat pure-white circular discs and flat solid orange/cream emission rectangles** (`V17_37_d.jpg` and `V18_51_d.jpg` pure `#ffffff` flat discs in port/starboard shoulder sockets; `V17_37_d.jpg` top-right radiator spire caps glowing solid flat peach-orange; `V18_51_d.jpg` top-right aft bridge orange slits, left-side turret bustle orange strips, and lower-left solid flat cream/amber bevel bars). Without internal louver shading, rim falloff, or glass lens depth, they read like unshaded stickers glued onto dark iron.
  4. **R551 panel tiling mismatches and oblique edge slicing:**
     - On `V18_51_cam26.jpg` and `V18_51_d.jpg` (lower-right above the hangar opening), huge smooth horizontal rectangular plates sit directly beside narrow transverse dorsal deck slats with a jarring scale jump and wide blank margins; on the curved forward bow (`V18_51_cam26.jpg` right side), longitudinal strips slice obliquely into irregular sliver wedges at the hull edge.
     - On `V17_37_cam26.jpg` (upper-right bow bevel ahead of the forward broadside gun), a bright pale-grey metallic plate strip with a row of circular holes stops abruptly at a hard polygon seam; on `V17_37_d.jpg` (mid-left shoulder), small square plates butt awkwardly against diagonal hull bevels leaving sliver triangles.
- **Likely cause:** Frost decal placement (`tools/blender/kits/voidsworn/stack.py`) stamps the sunburst and small pale deck markings in UV/projection space without checking occlusion against raised dorsal spine/ridge geometry, and `tools/blender/kits/voidsworn/parts.py:49` (`embar` emission at 1.2 plus flat frost-white light discs) drives uniform unmodulated emission on radiator caps, turret bustles, and circular running lights. Panel UV/plate sizing on the bow bevels and `V18_51` hangar roof uses mismatched grid scales rather than face-fitted tapered plates (R551).
- **What a fix looks like:** Remove or replace the white zigzag squiggles on the midship deck; move the sunburst emblems onto clear unobstructed bow plates so dorsal ridges never chop them in half; replace flat white circular discs with recessed physical lenses/bezels and add dark slatted/heat-gradient modulation to the orange radiator caps and glacis bars; align `V18_51` hangar-roof panel scale to the adjacent deck and taper bow-edge plates cleanly to the hull outline per R551.

---

### 4. Neutral station (2486) and Shipyard (2924)

- **Relay branches:** `pc-out-2486r7`, `pc-out-2924r6`.
- **Verdict:** **Reviewed in `neon/issue-2982` Round 2** (no newer branches exist on `rcbailey12/voidsworn-relay`; skipped here per overlap instructions).

---

### 5. Chorus deaths and effects (2827)

- **Relay branch inspected:** `pc-out-2827r9` (`out_20261203_2827r9_9530c63b`, `B16_23` heavy bioplasma hit and capital death at cam 60 and cam 26, `9530c63b`).
- **Verdict:** **FIX FIRST**
- **One-model rule:** **BREAKS the one-model rule.** On `B16_23` heavy hit, the wound is a separate coarse, flat-shaded polygonal rock/paper clump pasted on top of the hull skin rather than real damage cut into the ship's own carapace geometry.
- **What is wrong and where in the frame:**
  1. **Coarse, flat-shaded low-poly brown crumpled-paper lump stuck onto the hull** (`moments/B16_23__chorus_capital_heavy_hit__c26__peak.png` and `settle.png`, dead center of the ship below the dorsal tentacle tuft, spanning the lateral ridge; also glaring in `labelled_sheets/moments/chorus_capital_heavy_hit.jpg`). Hard flat-shaded brown triangles protrude outward from the segmented chitin with zero organic micro-detail, zero normal continuity, and zero recessed wound depth. It reads like a low-poly brown rock/cardboard patch glued onto the exterior.
  2. **Heavy bioplasma hit has almost no readable impact effect** (`B16_23__chorus_capital_heavy_hit__c26__peak.png` center of wound; `labelled_sheets/moments/chorus_capital_heavy_hit.jpg` cam 60 and cam 26). Even at peak (`t+1.154 s`), the only visible VFX is a tiny dull olive smudge inside the brown lump (`mean RGB [57.1, 37.0, 28.6]`). At cam 60 you barely see an impact at all, just the sudden appearance of the brown patch.
  3. **Capital death split lacks rupture spectacle/burst** (`labelled_sheets/moments/chorus_capital_death.jpg` and native frames from `moments/chorus_capital_death__c26.png`, `peak t+2.283 s` and `settle t+3.600 s`). While the clean midship split exposing dark fleshy interior chambers avoids forbidden lime glowing balls (good per R506), the actual break moment (`peak`) shows only a faint wispy green smear inside the gap and two thin reddish streaks to the right, with no convincing pressurized rupture burst, ichor/spore cloud, or chitin shard scatter. The outer chitin edges at the split also look abruptly sliced along a flat plane.
- **Likely cause:** Verified in `godot/fx/layers/rupture.gd:187-195` (`# Refs #2827`): the `GASH` shader displaces vertices outward along `+Z` (`VERTEX.z += tip * relief`) via a coarse procedural radial `contact_profile` on a separate `wound_lip` overlay patch without recomputing smooth displaced normals, turning the wound into a protruding, faceted flat-shaded lump. Meanwhile, `ICHOR` alpha/pigment and rupture burst scale are tuned far too dark and sparse against deep space to read at battle or close-up distance.
- **What a fix looks like:** Replace the protruding flat-shaded `wound_lip` overlay lump with recessed breach/wound geometry cut cleanly into the hull skin (or smooth-normal-mapped organic torn chitin that blends into the ship's own carapace finish); boost the initial heavy-hit and capital-rupture pressurized mist, wet ichor plume, and organic chitin splinter burst (keeping dark organic palettes, no lime glowing balls, brief initial rupture beat then dissipating cloud per R529/R506).

---

### 6. Ship contrast under battle light (2569)

- **Relay branch inspected:** `pc-out-2569r7` (`587e60b1_vs_3d2d2bdc`, 6 faction pilots at cam 26 and cam 170, 6 fleet sky sheets, `d_cruiser` and `p_crit` moments; 74 of 300 stills over tolerance, max diff 16.90 on `O1_37`).
- **Verdict:** **FIX FIRST**
- **One-model rule and R523:** **Passes.** No painted faction colour bands appear anywhere (fully complies with R523). On lit faces, the battle lighting shift genuinely elevates material and panel readability across Eclipse (`D21_23_c26.png`), Sunward (`V16_37_c26.png`), Meridian (`H10_23_c26.png`), and Corsair (`C14s_23_c26.png`), making dark armor details read clearly and cinematically.
- **What is wrong and where in the frame:**
  1. **Solid pitch-black shadow crushing on neutral station `O1_37`** (`fleet_world.jpg` and `fleet_nebula.jpg`, bottom-left `O1_37 obj station`, `diff 16.90`). The entire shadow hemisphere of the station drops to pure `#000000` black with a harsh, jagged terminator line, wiping out all surface detail that was softly readable in `Before 587e60b1`.
  2. **Pitch-black voids inside Meridian recesses and Corsair stern/superstructure** (`pilots/H10_23_c26.png` right panel: turret wells and central aft engine trough crush to pure black; `fleet_world.jpg` `H4_11` `diff 4.62`; `pilots/C14s_23_c26.png` right panel: middle engine nozzle and deep hull slots crush to `#000000`; `fleet_world.jpg` `C19_51` `diff 5.71`).
  3. **Charcoal/soot-like dark shadow blotches on shaded Glasswright ceramic** (`pilots/I15_11_c26.png` right panel, across both crossbar struts, the upper-inner edge of the near nacelle, and the top ridge of the far nacelle). While taming `Before`'s washed-out specular bloom on `I15_11` is a win, the shadow faces of the white porcelain lattice now look dirty and charred.
- **Likely cause:** Verified in `godot/render/look.gd:27,438,469-478`: the V2 battle lighting shifts `V2_KEY_DIR` to a low grazing side angle (`Vector3(-0.70, -0.13, -0.70)`), tightens `shadow_normal_bias` / `shadow_bias` for crisp contact shadows, and drops ambient/fill balance relative to key energy, while `READ["ithar"]` also disables rim light (`rim_light: 0.0`). Together, cast shadows and unlit recesses lack enough cool fill/ambient floor to keep dark geometry readable.
- **What a fix looks like:** Keep the improved V2 directional key angle and lit-side contrast, but lift the cool ambient/fill floor (and slightly soften shadow normal bias or shadow opacity on broad station/hull geometry) so `O1_37`, Meridian turret wells, and Corsair engine bays retain subtle shadow detail instead of clipping to `#000000`, and ensure Glasswright shaded white ceramic falls off to clean cool pearl-grey rather than charcoal soot.

---

### 7. Interiors 2866 r8 and Seam vents / cut caps (2886)

- **Relay branches:** `pc-out-2866r8close`, `pc-out-2886cap`.
- **Verdict:** **Reviewed in `neon/issue-2982` Round 2** (no newer branches exist on `rcbailey12/voidsworn-relay`; skipped here per overlap instructions).

---

### 8. Glasswright and Chorus look variants (2878) and Faction cohesion sheet

#### 8a. Glasswright and Chorus look variants (2878)

- **Relay branch inspected:** `pc-out-2878r3` (`out_20261203_armourR3c_2d0c41e2/sheets/B21_11_armour_variants.png` and `out_20261203_colourR3c_2d0c41e2/sheets/{B21_11_finalists,I15_11_finalists,I15_11_finalists_key90}.png`, inspected via native 1:1 panel crops).
- **Verdict:** **FIX FIRST**
- **One-model rule:** **Partial break (on pre-2894/2914 base parts).** `C1+A3b` (Chorus) moves strongly toward one-model by growing dorsal spines directly out of the shell rather than sticking white teeth onto it, and `G3s` (Glasswright) is the cleanest pearl direction. However, both finalist sheets still show material/geometry flaws that carry into downstream work if not fixed.
- **What is wrong and where in the frame:**
  1. **Coarse pitted stucco/concrete noise on Glasswright `G3` under raking light, with lingering blotchy bump on `G3s`** (`I15_11_finalists_key90.png` right third: `G3` left panel is covered in rough hammered-concrete dimples across both nacelles; `G3s` right panel smooths much of it into satin pearl, but uneven mottled bump patches still show along the top ridges and stern cap).
  2. **Glasswright flat purple crossbar disc and flat lavender bow spikes** (`I15_11_finalists.png` and `I15_11_finalists_key90.png`, center bridge and lower-left bows of all variants). The center bridge tops a grey cylinder with an unshaded flat purple circle (later reworked in 2914, though 2914 r4 still needs cleanup), and the bow spikes stay bright pastel-lavender even when `key90` plunges their collars into near-black shadow.
  3. **Chorus `C1+A3b` glazed-plastic nose speculars, horizontal nose crease, and flat orange mouth grilles** (`B21_11_finalists.png` rightmost panel `C1+A3b`, lower-center bow and twin mouths). A shiny glazed specular band wraps the smooth un-ribbed nose dome right behind a sharp horizontal crease separating wrinkled nose skin from smooth shell; inside both twin bow openings sit bright, flat unshaded orange bars behind black slats; flank sacs remain separate collared spheres (later addressed in 2894).
- **Likely cause:** High-frequency bump/normal noise strength on `G3` pearl ceramic exaggerates under grazing light (`key +90 deg`), while `G3s` retains lower-frequency procedural bump patches; `C1+A3b`'s low roughness on the wet-chitin nose cap creates plastic specular bands and the bow mouth interiors use flat constant emission.
- **What a fix looks like:** Lock `G3s` (not `G3`) as the Glasswright pearl baseline and remove the remaining coarse blotchy normal patches under raking light; lower Chorus `C1+A3b` specular gloss on broad carapace plates so it reads as organic chitin rather than wet varnish, and recess/modulate the flat orange mouth grilles.

#### 8b. Faction cohesion sheet

- **Relay branch:** `pc-out-cohesion1204`.
- **Verdict:** **Reviewed in `neon/issue-2982` Round 2** (no newer branch exists on `rcbailey12/voidsworn-relay`; skipped here per overlap instructions).

---

### 9. New in the last hours

#### 9a. 2908 r3 fireball

- **Relay branch:** `pc-out-2908r3`.
- **Verdict:** **Reviewed in `neon/issue-2982` Round 2** (no newer branch exists on `rcbailey12/voidsworn-relay`; skipped here per overlap instructions).

#### 9b. 1423 r9 (E15 Gatehouse pilot)

- **Relay branch inspected:** `pc-out-1423r9` (`pilot_20261205_r9_41156167` and bench-only rerun `pilot_20261206_r9b_41156167`, `codex/issue-1423` `41156167`).
- **Verdict:** **FIX FIRST (no images relayed)**
- **One-model rule:** **Cannot verify (zero rendered pictures).**
- **What is wrong and where:** While `ship_E15` completed all 7 recipe stages and passed `crops/detail_floor.json` (measured albedo contrast `0.408` vs Eclipse floor `0.400`, normal relief `1.00 deg` vs `0.88`, roughness spread `0.189` vs `0.110`), the look bench failed in both runs (`pilot_20261205_r9` exited with `step after look bench exit 3`; `pilot_20261206_r9b` logged `queue failed: True` and stopped after cache verification with `0 of 2 sheets`). No cam 26 or cam 170 images exist anywhere in `pc-out-1423r9`.
- **Likely cause:** Look bench failure during the E15 capture step (`after look bench exit 3` on r9; incomplete run on r9b).
- **What a fix looks like:** Fix the E15 look-bench capture failure and relay native cam 26 and cam 170 crops + concept comparison sheets before signing off 1423.

#### 9c. Pending branches not yet relayed

Checked live against `https://github.com/rcbailey12/voidsworn-relay` immediately before pushing this report:
- `pc-out-2964r8`: **not yet relayed** (newest on remote is `pc-out-2964r7`, covered in Sweep 1).
- `pc-out-1412r6`: **not yet relayed** (newest on remote is `pc-out-1412r5`, covered in Sweep 1).
- `pc-out-2851r17b`: **not yet relayed** (newest on remote is `pc-out-2851r18`, covered in Sweep 1).
- `pc-out-2966r5`: **not yet relayed** (newest on remote is `pc-out-2966r4b`, covered in Sweep 1).
