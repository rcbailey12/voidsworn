# Neon Pre-Look Review: Issue 3245 Colab Review Bake (Dec 13, 2026)

- **Eclipse (`deathless`):** FIX FIRST
- **Sunward Crusade (`voidsworn`):** FIX FIRST
- **The Chorus (`chorus`):** FIX FIRST
- **Station (`station_review_1213`):** HOLD (NO RENDERS: automated production checks PASS at `6ae8d52f`, zero `contact.png` or `bow_blink.gif` files in folder; visual verdict waits on cam 26/170 bench)

Model: gemini-4-neon
Stage: Blender paint-proof pre-look on verified Dec 13 Colab review bakes (`fleet_review_1213_b` PARTIAL 12/16 at `f185d7ff`, `fleet_review_1213_chorus` PASS 6/6 at `48a0f3db`, `station_review_1213` PASS 1/1 at `6ae8d52f`). Read-only audit; not installed in game; camera 26/170 Godot bench look and anchor overlay (`#2861`) follow when those renders land.

## Executive Summary

All 18 rendered ships passed automated `audit.json` (0 problems) and `*_check.json` (0 problems), and all 3 Eclipse variants read cleanly as their base hulls. Visually, none of the three ship factions passes the issue `#3245` "Every faction" bar or Ryan's bar (`docs/RYANS_BAR.md`) yet:

1. **The Chorus (`chorus`) has the sharpest blockers:** `chorus_C12` (`B19_11`) shows a hollow black front maw crossed by bright yellow geometric crosshair wireframe lines; `chorus_C13` (`B20_11`) has a stark black hole inside dorsal gland `W2` plus a smooth clay aft dome (`SB1`) with matchstick pins; `chorus_C14` (`B22_11`) reads like matte Play-Doh with 6-wedge clay citrus plugs, a raised clay coaster lip around the dorsal pores, and glued-on yellow-ringed belly buttons; `chorus_CS1BA2` has a glued-on straight dorsal dowel rod, striped clay-sausage side tubes, and tiny mechanical spoked wagon-wheels; and `C10`/`C11`/`C12`/`C13` leak yellow flecks from flank crevices alongside smooth untextured nose bands and glued-on ventral mushroom knobs.
2. **Eclipse (`deathless`) fails one-model cohesion and surface detail:** `deathless_E15` (`E15`) has completely smooth featureless matte-black clay bow cones (`below`), a clumsy peg-strut holding the floating ribbon, and a separate stern coil hoop (`side_s`); `E11` (`D22_23`) has turrets perched on narrow stalks (`side_s`); `E12`/`E13`/`E14` rely on stark painted-on white-lilac stripes/dashes and flat near-black undersides (`E13` has a flat tiled brick pattern across its underside wings); and `E14`/`E14_guard` clip the vertical bow wheel in `top`, `below`, `side_s` plus the entire front half of `E14_guard` in `bow_blink.gif`.
3. **Sunward Crusade (`voidsworn`) is closest to PASS (`S9O` is strong), but fails on three concrete items:** `voidsworn_S10` (`V16_37`) has a mismatched pale silver-grey striped bow pipe stuck onto its dark bronze prow; `voidsworn_S11` (`V15_37`) has a smooth matte-grey clay bow torpedo block sitting on a crisp riveted deck; `voidsworn_S8` (`V1b_r_23`) sits its main turrets on tall smooth blocky grey pedestals (with clipped `bow_blink.gif`); and all four hulls (`S8`, `S9O`, `S10`, `S11`) paint a flat white wing stencil straight across deck seams right next to their sculpted 3D brass crests. Note that `fleet_review_1213_b` is partial (12/16), missing `voidsworn_SB4`, `voidsworn_SF3`, `voidsworn_V17`, and `voidsworn_V18`.
4. **Station (`station_review_1213`) cannot be visually graded yet:** `station_review_1213/station/` contains `station_T2.glb`, `station_outpost.glb`, and passing production logs/JSONs, but zero rendered pictures (`contact.png` or `bow_blink.gif`).

---

## 1. Eclipse (`deathless`): FIX FIRST

Inputs checked (`fleet_review_1213_b`, `f185d7ff`, 8 of 8 Eclipse folders): `deathless_E11` (`D22_23`), `deathless_E12` (`D21_23`), `deathless_E12_turreted` (`d_harvester_t`), `deathless_E13` (`D9_23`), `deathless_E13_sentinel` (`d_scythe_s`), `deathless_E14` (`D20_23`), `deathless_E14_guard` (`d_jackal_h`), `deathless_E15` (`E15`).

### Variant Cohesion Check (Base Hull vs Variant)
- **`deathless_E12_turreted` (`d_harvester_t`) vs `deathless_E12` (`D21_23`): PASS (reads as base hull).** Identical dual-arc ringed hull; cleanly swaps the fixed bow barrel for a recessed bow turret mount (`top`, `hero`, `hero_s`, `side_s`, `below`; 4 guns to 3 guns, 128 to 117 parts).
- **`deathless_E13_sentinel` (`d_scythe_s`) vs `deathless_E13` (`D9_23`): PASS (reads as base hull, note visibility).** Identical 4-blade swept hull; adds 1 ventral turret near the stern (`below`, `side_s`; 1 gun to 2 guns, 55 to 65 parts). Zero pixels change in `hero`, `hero_s`, `top`, or `battle`, so from top/battle angles it is visually indistinguishable from base `E13`.
- **`deathless_E14_guard` (`d_jackal_h`) vs `deathless_E14` (`D20_23`): PASS on silhouette, FIX FIRST on `bow_blink.gif` framing.** Identical vertical-wheel hull with 1 added aft dorsal turret (`top`, `hero`, `hero_s`, `side_s`; 2 guns to 3 guns, 138 to 148 parts). However, `deathless_E14_guard/bow_blink.gif` clips the entire forward half and bow wheel off the left edge of the image.

### Per-Ship Findings (Eclipse)

| Ship (Code) | Views Flagged | Status | What Is Wrong | Evidence Crop |
| :--- | :--- | :--- | :--- | :--- |
| `deathless_E15` (`E15`) | `below`, `side_s`, `top`, `hero`, `bow_blink.gif` | FIX FIRST | Twin forward nose cones and central belly (`below`) are completely smooth, matte-black featureless clay cones with zero cut-in detail (R549). Floating twisted ribbon is propped onto the dorsal spine by a clumsy dark peg-strut, and a separate slanted hoop wraps the stern (`side_s`). Ribbon surface reads smooth purple-grey clay with bulbous smooth teardrop turret pods and bright painted white edge lines (`top`, `bow_blink.gif`, R558). | `eclipse_01_e15_cones_strut.png` |
| `deathless_E11` (`D22_23`) | `side_s`, `top`, `below`, `bow_blink.gif` | FIX FIRST | Two dorsal twin-barrel turrets sit perched atop narrow stalks on the cylindrical spine (`side_s`, `hero_s`), reading glued-on (R558). Hull reads heavily pinstriped in purple bands with a stark white oval spot on the midship dorsal deck (`top`) and near-black striped underside (`below`), drifting from the concept's crisp faceted armour plates and seated turrets (`bow_blink.gif`). | `eclipse_02_e11_e12_e13_surfaces.png` |
| `deathless_E12` (`D21_23`) & `deathless_E12_turreted` (`d_harvester_t`) | `hero`, `hero_s`, `top`, `below`, `side_s` | FIX FIRST | Outer ring walls carry stark painted-on white/lilac dashed stripes (`hero`, `hero_s`, `side_s`, R558). Central cage holds a stark bright white/lilac orb that clashes against the dark obsidian spine (`top`, `hero`, `below`), dorsal turrets read as smooth teardrops on the thin spine (`side_s`), and `below` arc undersides collapse to flat near-black. | `eclipse_02_e11_e12_e13_surfaces.png`, `eclipse_03_variants_and_e14_clip.png` |
| `deathless_E13` (`D9_23`) & `deathless_E13_sentinel` (`d_scythe_s`) | `below`, `top`, `side_s` | FIX FIRST | All four swept wing undersides (`below`) are flat matte near-black with a faint repetitive brick/tile texture and zero cut-in relief (R549, R558). Dorsal wings (`top`) show smeared purple-violet paint streaks and bright white edge bars. Stern turret (`side_s`) and `E13_sentinel` ventral turret (`below`) read as tiny tacked-on bumps, and the dorsal fin reads as a thin stuck-on tab (`side_s`). | `eclipse_02_e11_e12_e13_surfaces.png`, `eclipse_03_variants_and_e14_clip.png` |
| `deathless_E14` (`D20_23`) & `deathless_E14_guard` (`d_jackal_h`) | `top`, `below`, `side_s`, `hero`, `bow_blink.gif` | FIX FIRST | Contact camera clips the top and bottom of the forward vertical wheel off-frame in `top`, `below`, and `side_s` on both hulls, and `E14_guard/bow_blink.gif` clips the entire forward half off the left edge. Forward wheel carries bright painted white/lilac bar stripes (`hero`, `hero_s`), and the stern ring reads as a thin flat separate hoop tacked around the engine (`hero`, `side_s`). | `eclipse_03_variants_and_e14_clip.png` |

**Eclipse evidence crops (all `<= 720` px tall):**
- `contrib/neon/reviews/look_3245_colab_1213_r1/eclipse_01_e15_cones_strut.png` (`1521x720`)
- `contrib/neon/reviews/look_3245_colab_1213_r1/eclipse_02_e11_e12_e13_surfaces.png` (`2247x720`)
- `contrib/neon/reviews/look_3245_colab_1213_r1/eclipse_03_variants_and_e14_clip.png` (`2101x720`)

---

## 2. Sunward Crusade (`voidsworn`): FIX FIRST

Inputs checked (`fleet_review_1213_b`, `f185d7ff`, PARTIAL: 4 of 8 Sunward targets present; missing `voidsworn_SB4`, `voidsworn_SF3`, `voidsworn_V17`, `voidsworn_V18`): `voidsworn_S8` (`V1b_r_23`), `voidsworn_S9O` (`V14_23`), `voidsworn_S10` (`V16_37`), `voidsworn_S11` (`V15_37`).

Overall the forged dark-iron plating, warm bronze trim, glowing amber radiator stacks, and sculpted 3D deck sunburst crests are a major step up, with `voidsworn_S9O` (`V14_23`) reading strongest of the batch. Three specific geometry/material breaks plus one shared flat decal keep Sunward at `FIX FIRST`:

| Ship (Code) | Views Flagged | Status | What Is Wrong | Evidence Crop |
| :--- | :--- | :--- | :--- | :--- |
| `voidsworn_S10` (`V16_37`) | `bow_blink.gif`, `hero`, `hero_s`, `top`, `side_s`, `below` | FIX FIRST | Glued-on pale silver-grey striped cylinder jutting out of the dark forged bronze prow (`bow_blink.gif`, `hero`, `top`, `side_s`): wrong value, wrong colour temperature, and reads like an unblended pipe rather than the concept's hooded glowing bow maw (R558). Flat white wing decal painted across deck seams (`bow_blink.gif`, `top`). Four broadside guns per side poke out like thin pins in `below`. | `sunward_01_s10_bow_pipe_s11_torp_block.png`, `sunward_02_s8_pedestals_and_white_decals.png` |
| `voidsworn_S11` (`V15_37`) | `bow_blink.gif`, `hero`, `hero_s`, `top`, `side_s` | FIX FIRST | Twin forward bow torpedo housing is a smooth, soft-edged matte-grey clay/plastic block sitting on top of crisp riveted iron and brass deck plating (`bow_blink.gif`, `top`, `hero`), breaking material cohesion and fine-detail floor (R558, R549). Ochre/tan side deck panels read slightly flat/papery (`top`, `bow_blink.gif`), and a flat white wing stencil sits painted across deck seams right behind the torpedo block. | `sunward_01_s10_bow_pipe_s11_torp_block.png`, `sunward_02_s8_pedestals_and_white_decals.png` |
| `voidsworn_S8` (`V1b_r_23`) | `bow_blink.gif`, `side_s`, `top`, `below` | FIX FIRST | Main forward dorsal turrets sit on tall, blocky, smooth mid-grey pedestals that look softer and less forged than the riveted deck beneath them (`bow_blink.gif`, `side_s`, R558). `bow_blink.gif` clips both bow and stern off-frame and pairs against an older split-prong concept silhouette. Flat white wing decal painted on forward spine (`top`); 5 broadside guns per side stick out noticeably in `below`. | `sunward_02_s8_pedestals_and_white_decals.png` |
| `voidsworn_S9O` (`V14_23`) | `top`, `bow_blink.gif`, `below` | MINOR FLAG (strongest hull) | Best hull of the 4: crisp forged iron plating, seated turrets, sculpted 3D brass bow sunburst crest, clean radiator stacks. Only visual flag is the flat bright-white stencilled wing decal painted across panel seams right aft of the sculpted 3D crest (`bow_blink.gif`, `top`, R558), plus dark low-detail keel (`below`). | `sunward_02_s8_pedestals_and_white_decals.png` |

**Sunward evidence crops (all `<= 720` px tall):**
- `contrib/neon/reviews/look_3245_colab_1213_r1/sunward_01_s10_bow_pipe_s11_torp_block.png` (`1711x720`)
- `contrib/neon/reviews/look_3245_colab_1213_r1/sunward_02_s8_pedestals_and_white_decals.png` (`1266x720`)

---

## 3. The Chorus (`chorus`): FIX FIRST

Inputs checked (`fleet_review_1213_chorus`, `48a0f3db`, 6 of 6 Chorus folders): `chorus_C10` (`B16_23`), `chorus_C11` (`B21_11`), `chorus_C12` (`B19_11`), `chorus_C13` (`B20_11`), `chorus_C14` (`B22_11`), `chorus_CS1BA2` (`chorus_CS1BA2`).

Note on lighting vs geometry: Blender paint-proof studio lighting renders all six Chorus ships paler/drier than Godot's battle lighting. Every `FIX FIRST` item below is a genuine mesh, interior, UV/material-seam, or sculpted-clay defect visible independent of studio exposure:

| Ship (Code) | Views Flagged | Status | What Is Wrong | Evidence Crop |
| :--- | :--- | :--- | :--- | :--- |
| `chorus_C12` (`B19_11`) | `bow_blink.gif`, `hero`, `hero_s`, `top`, `below`, `side_s` | FIX FIRST (BLOCKER) | Inside the open toothed front maw (`bow_blink.gif`) is a pitch-black hollow crossed by crisp bright yellow geometric crosshair/spoke wireframe lines, shattering organic realism (R523, R209, R558). Stern exhaust shows straight yellow spokes radiating into stiff flat brown leaf-blades (`side_s`, `top`, `below`), and yellow flecks poke through flank crevices (`side_s`). | `chorus_01_c12_maw_wireframe_and_c13_w2_hole.png` |
| `chorus_C13` (`B20_11`) | `top`, `bow_blink.gif`, `hero`, `hero_s`, `side_s` | FIX FIRST (BLOCKER) | Middle dorsal gland `W2` shows a stark black hole inside its pale rim (`top`, R209). Aft dorsal dome `SB1` reads as a smooth matte-clay ball with uniform matchstick pin spines poked into it (`top`, `bow_blink.gif`, R558). Bulbous flank sacs sit as lumpy separate clay spheres with sharp dark creases and bright yellow flecks peeking out (`side_s`, `hero_s`). Chin clips off the bottom of `bow_blink.gif`. | `chorus_01_c12_maw_wireframe_and_c13_w2_hole.png` |
| `chorus_C14` (`B22_11`) | `bow_blink.gif`, `hero`, `hero_s`, `top`, `below`, `side_s` | FIX FIRST (BLOCKER) | Entire ship reads as sculpted matte Play-Doh clay: giant side ports are thick matte clay donuts stuffed with 6-slice clay star/citrus plugs separated by sharp dark creases (`bow_blink.gif`, `hero`, `side_s`, R523, R558); dorsal honeycomb pore patch is bordered by a thick raised clay rim like a pasted-on coaster (`top`, `bow_blink.gif`); smooth clay pillow brow; and `below` carries two neat rows of glued-on yellow-ringed buttons/studs instead of the concept's organic tendrils. | `chorus_02_c14_clay_donuts_and_belly_studs.png` |
| `chorus_CS1BA2` (`chorus_CS1BA2`) | `bow_blink.gif`, `hero`, `hero_s`, `top`, `below`, `side_s` | FIX FIRST (BLOCKER) | Smooth straight cylindrical dowel rod runs down the dorsal spine like a glued-on stick (`bow_blink.gif`, `top`, R558). Both flank sac rows read as rolled clay sausage tubes with flat smooth ochre/tan paint bands alternating with ribbed rings. Two tiny mechanical spoked wagon-wheels stick vertically out of the front of the flank rows (`bow_blink.gif`, `top`, `hero_s`). Far from the concept's organic continuous chitin and bone-keel silhouette. | `chorus_03_cs1ba2_rod_wheels_and_c10_c11_seams.png` |
| `chorus_C10` (`B16_23`) | `bow_blink.gif`, `hero`, `top`, `side_s`, `below` | FIX FIRST | Smooth glossy dark maroon-brown saddle patch sits on top of the twin nose barrels (`bow_blink.gif`, `top`), abruptly separated from the ribbed body by a thick braided rope-like collar seam (R558). Three small mushroom-shaped knobs on thin stalks stick straight down from the belly like glued-on suction feet (`side_s`, `below`), plus a yellow fleck in the flank seam (`side_s`). | `chorus_03_cs1ba2_rod_wheels_and_c10_c11_seams.png` |
| `chorus_C11` (`B21_11`) | `bow_blink.gif`, `hero`, `side_s`, `top` | FIX FIRST | Wide, completely smooth flat untextured clay collar wraps right behind the prow lip (`bow_blink.gif`, `hero`, `side_s`, R549, R558). Two bright yellow flecks leak out of the dark flank lobe creases (`side_s`, matching `C12`/`C13`). Stern carries a tacked-on small ribbed finlet and stiff straight wire bristles (`side_s`, `bow_blink.gif`). | `chorus_03_cs1ba2_rod_wheels_and_c10_c11_seams.png` |

**Chorus evidence crops (all `<= 720` px tall):**
- `contrib/neon/reviews/look_3245_colab_1213_r1/chorus_01_c12_maw_wireframe_and_c13_w2_hole.png` (`1773x720`)
- `contrib/neon/reviews/look_3245_colab_1213_r1/chorus_02_c14_clay_donuts_and_belly_studs.png` (`1087x720`)
- `contrib/neon/reviews/look_3245_colab_1213_r1/chorus_03_cs1ba2_rod_wheels_and_c10_c11_seams.png` (`2166x720`)

---

## 4. Station (`station_review_1213`): HOLD (NO RENDERS)

- **Folder checked:** `C:\Users\rcbai\Downloads\voidsworn_test\board\colab_1213\station_review_1213\station\` (`6ae8d52f`, 12 files total).
- **Missing visual evidence:** Zero rendered images (`contact.png`, `bow_blink.gif`, or preview PNGs) exist in `station_review_1213`. Only `station_T2.glb` (92.1 MB), `station_outpost.glb` (32.7 MB), and JSON/text logs are present.
- **Automated checks passed (`log_production_check.txt`):**
  - `T2 PRODUCTION CHECK PASS`: 806,172 triangles, 19 materials (dark slate and warm emission), 22 surfaces, lowest surface mean `737.43 texels/u` (cruiser mean `42.3`), all 5 fault gates rejected properly.
  - `OUTPOST PRODUCTION CHECK PASS`: 197,988 triangles, 18 materials, identical decoded RGB pixels with T2.
- **Export warning to watch once rendered:** Both `log_station_T2.txt` and `log_station_outpost.txt` log repeated glTF export warnings (`More than one shader node tex image used for a texture. The resulting glTF sampler will behave like the first shader node tex image.`) on `radiator_4_trim` and `core_01_liner`. Verify those surfaces in Godot cam 26/170 bench captures before signing off.

---

## 5. Issue #3245 "Every Faction" Gate Check

- **One model (R558):** FAIL across all three ship factions (`E15` strut/stern hoop/clay cones, `E11` perched turret stalks, `E12`/`E13`/`E14` painted white stripes; `S10` pale bow pipe, `S11` smooth grey clay torp block, `S8` blocky grey turret pedestals, flat white stencils on all 4 Sunward hulls; Chorus `C12` yellow maw wireframe, `C14` clay donuts/coaster lip/belly buttons, `CS1BA2` dowel rod and spoked wheels, `C10`/`C11` nose seams and belly knobs).
- **Weapons use hull finish and track without breaking skin or opening gaps:** FAIL on `S10` (mismatched pale silver bow pipe), `S11` (smooth clay bow torpedo housing), `S8` (smooth grey pedestals), `E11` (stalked turrets), `C12` (yellow geometric interior inside open maw), `C13` (black hole in `W2` gland), and `C14` (clay star-plugged donut ports). Tracking/firing motion waits on cam 26/170 Godot bench.
- **Armour grown or built into the body, down to the keel (R374):** FAIL on `E15` (smooth featureless dark clay cones on `below`), `E13` (flat tiled dark undersides), `E12` (flat near-black underside arcs), `C14` (glued-on yellow-ringed belly studs), `C10` (glued-on ventral mushroom knobs), and `CS1BA2` (clay-banded side tubes).
- **Anchor overlay (`#2861`, 0 markers off hull at cams 26/60/170):** Deferred to the Godot cam 26/170 bench look.
- **Ryan's bar card:** Answered below.

---

## Ryan's bar

### All visuals
1. FAIL: `chorus_C14` (matte Play-Doh donuts and coaster lip), `chorus_CS1BA2` (dowel rod, sausage tubes, wagon-wheels), `chorus_C12` (yellow wireframe inside open maw), `deathless_E15` (smooth dark clay bow cones), and `voidsworn_S11` (smooth clay torpedo block) break realistic, cinematic fidelity (R523).
4. FAIL: `chorus_C12` (`B19_11`) exposes a black hollow cavity with thin yellow geometric crosshair lines inside its front maw (`bow_blink.gif`), and `chorus_C13` (`B20_11`) shows a stark black hole inside dorsal gland `W2` (`top`) (R209).
5. PASS: Static rest-pose Blender paint-proof renders only; no hit or explosion frames appear in this pre-look (R186).
7. FAIL: Single-model cohesion breaks on all three ship factions via mismatched or glued-on assemblies (`S10` pale bow pipe, `S11` smooth clay torpedo block, `S8` smooth grey pedestals, flat white wing decals on `S8`-`S11`, `E11` stalked turrets, `E15` ribbon peg-strut and stern hoop, `E12`/`E13`/`E14` painted white stripes, `CS1BA2` straight rod and spoked wheels, `C14` clay donuts/coaster patch/belly studs, `C10` nose maroon saddle and ventral mushroom knobs, `C11` untextured nose collar, and yellow crevice bleed on `C10`-`C13`) (R558).
12. PASS: Relative ship silhouettes and proportions stay sensible across Eclipse, Sunward, and Chorus (`battle` framing scales cleanly; full hex-scale verification waits on Godot cam 26/170 bench) (R247).
14. FAIL: Close inspection in `bow_blink.gif` and `top`/`below`/`side_s` immediately exposes the `C12` yellow maw wireframe, `C13` `W2` black void and clay `SB1` dome, `C14` clay citrus plugs and belly buttons, `CS1BA2` dowel rod and wagon-wheels, `S10` pale bow pipe, `S11` clay torp block, `E15` smooth clay cones, and `E13` flat tiled undersides (R509).

### Ships
8. FAIL: Smooth clay/flat surfaces and painted-on stripes remain across all three factions (`E15` `below` cones, `E13` `below` tiled wings, `E12`/`E14` painted white ring bars, `S11` smooth bow torpedo block, `S8`-`S11` flat white wing stencil, `C11` untextured nose collar, `C14` matte clay lobes and donuts, `CS1BA2` flat ochre bands) (R549).
9. PASS: Eclipse (crescent/ring/blade/ribbon obsidian geometry), Sunward (forged iron/bronze hulls with amber radiator towers), and Chorus (organic carapace/gland/tail silhouettes) remain unmistakably distinct from one another (R151).
10. PASS: All three factions read as space-going void warships and bio-vessels rather than wet-navy ships (R185).
11. FAIL: While automated hardpoint checks pass (`0` problems) and all 3 Eclipse variants match their base hulls, weapon assemblies fail visual integration on `S10` (mismatched pale bow pipe), `S11` (smooth clay bow torpedo housing), `E11` (stalk-perched dorsal turrets), `C12` (broken yellow wireframe inside front maw), `C13` (black hole in `W2` dorsal gland), and `C14` (clay-plugged donut ports) (R241).

### Effects
n/a (static Blender paint-proof pre-look; effects checked in Godot battle captures).

### Sound and screens
n/a (static Blender paint-proof pre-look; no audio or UI captured).

---

## Provenance

- `C:\Users\rcbai\Downloads\voidsworn_test\board\colab_1213\fleet_review_1213_b` (`f185d7ff8d59367e70228766f6d87f72e0750a83`, `status: incomplete`, 12/16 completed; missing `voidsworn_SB4`, `voidsworn_SF3`, `voidsworn_V17`, `voidsworn_V18`).
- `C:\Users\rcbai\Downloads\voidsworn_test\board\colab_1213\fleet_review_1213_chorus` (`48a0f3dbe659e598e2cef581b2c78e46cfef93ae`, `status: complete`, 6/6 completed).
- `C:\Users\rcbai\Downloads\voidsworn_test\board\colab_1213\station_review_1213` (`6ae8d52fe34845789ac544c9a9fc632beb5abf72`, `status: complete`, 1/1 completed, GLBs and production logs only, 0 renders).
- Branch: `neon/issue-3245-look-1213` (from `main` `aedcd41b0`).
