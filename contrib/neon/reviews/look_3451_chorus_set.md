# Neon Look Review: Issue 3451 Run 1 Chorus Satin Rollout Set (B16_23, B19_11, B20_11)

Verdict: FIX FIRST
Model: gemini-4-neon

- Set verdict: **FIX FIRST**
- `B16_23` (`chorus_C10`, flagship): **PASS**
- `B19_11` (`chorus_C12`, frigate): **FIX FIRST**
- `B20_11` (`chorus_C13`, destroyer): **FIX FIRST**

## Scope, Provenance, and Reference Basis

- **Item:** Issue #3451 run 1 (Chorus satin rollout run 2 to the rest of the Chorus fleet, PR #3459 on `neon/issue-3451` at `86fd50f4`, including the Board's lateral flank-recess fix; review bakes, NOT installed).
  - `B16_23` (`chorus_C10`, flagship): `glb` sha256 `b171b0e1924d9cf5631aaf749838807d2db3a7516923c354a995dcb19a71e2b1` (detail check PASS: normal 8.69 deg, albedo 0.069, rough 0.137).
  - `B19_11` (`chorus_C12`, frigate): `glb` sha256 `ed499cdb17928eed3671e5ee72416d36dbcc71e6b7120dd3ab5a7a12caf86b3d` (detail check PASS: normal 7.34 deg, albedo 0.077, rough 0.178).
  - `B20_11` (`chorus_C13`, destroyer): `glb` sha256 `806396b52044835471c6f74bec5754566e3b92a7a140a62146341e83a8a3d5a8` (detail check PASS: normal 8.10 deg, albedo 0.072, rough 0.175).
- **Approved installed reference:** `B21_11` (`chorus_C11`, cruiser) from `rcbailey12/voidsworn-relay-2` branch `pc-out-3018installed` at `a56da8d6` (`installed_20261209_0018_6f191008/`: `B21_11_b/d/q/s/t.jpg`, `1920x1080`). PC CPU drift check at `86fd50f4` confirmed 0 diffs on installed `B21_11` (102/102 objects) and `B22_11` (316/316 objects).
- **Run 3 ship-job shots:** `pc-out-chorusroll3-set` at `fba0d698` (`set_20261209_0538/`: `B16_23/`, `B19_11/`, `B20_11/`, all 10 shots each `b/d/q/s/t/u`, `chorus_battle`, `chorus_battle_near`, `hero_front`, `hero_rear` at `1920x1080`, plus `flank_chorus_C10/C12/C13.txt`).
- **Cam 26 and cam 170 MATCH stills:** `pc-out-chorusroll3-stills` at `ada31814` (`stills_20261209_0537_916f9d84/review_bake_c26_c170/`: all 6 stills `roll_B16_23/B19_11/B20_11__c26/c170.png` at `1920x1178`, all 6 listed `MATCH` in `stills_glb.txt` against the exact `86fd50f4` GLB sha256s; note the header comment in `stills_glb.txt` says `06917c3b`, while all 6 hashes match the `86fd50f4` export hashes verbatim). `bench_after.json` reports `warnings: []` and `late_shaders_after_warmup: 0`.
- **Per-ship packs checked:** `pc-out-chorusroll3-B16_23` (`435bb484`), `pc-out-chorusroll3-B19_11` (`0e555d13`), `pc-out-chorusroll3-B20_11` (`7843d992`); all export checks, authored interior checks, death-seam checks, and GPU readbacks passed.
- **Prior baseline compared against:** `contrib/neon/reviews/look_3018_chorus_set.md` at `30787636` (`neon/issue-3018-chorusset-look`).
- **Reference images mapped against (concept art and approved installed satin baseline):**
  - Approved installed satin baseline: `B21_11` (`chorus_C11`, cruiser), `pc-out-3018installed` `a56da8d6` (`B21_11_b/d/q/s/t.jpg`), plus concept `contrib/muse/design/concept_round8b_2026_11/chorus_C11_beauty.jpg`.
  - `B16_23` (`chorus_C10`, flagship) concept art (`tools/blender/build_sheets/ships/chorus_C10.py`): `contrib/muse/design/concept_round8b_2026_11/chorus_C10_beauty.jpg` and `chorus_C10_sheet.jpg`.
  - `B19_11` (`chorus_C12`, frigate) concept art (`tools/blender/build_sheets/ships/chorus_C12.py`): `contrib/muse/design/class_family_chorus_2026_11/chorus_C12_drone_spawn_v10.jpg` and `chorus_C12_drone_spawn_sheet_v2.jpg`.
  - `B20_11` (`chorus_C13`, destroyer) concept art (`tools/blender/build_sheets/ships/chorus_C13.py`): `contrib/muse/design/class_family_chorus_2026_11/chorus_C13_spitter_v7.jpg` and `chorus_C13_spitter_sheet_v1.jpg`.
- **Saved native-size (1:1) evidence crops (`<= 720 px` tall, labelled with ship, run, and stage):**
  - `contrib/neon/reviews/look_3451_chorus_set_crop_1.png`: `chorus_C10_beauty.jpg` (concept ref) and `B21_11_d` (approved installed ref) beside `B16_23_d` and `roll_B16_23__c26` (all r1 shell/scute/crown/flank fixes verified).
  - `contrib/neon/reviews/look_3451_chorus_set_crop_2.png`: `B16_23_q` and `B16_23_hero_front` fitting joins (`M2`, `head_folds`, `pores_head`, `scar0` PASS) plus non-blocking `B16_23_q` scute-lip specular note.
  - `contrib/neon/reviews/look_3451_chorus_set_crop_3.png`: `chorus_C12_drone_spawn_v10.jpg` (concept ref) beside `B19_11_d` (`T1` knot skybox pinholes FIXED) and `B19_11_q`/`B19_11_s` fitting joins (`M1`, `S1`/`S2` PASS).
  - `contrib/neon/reviews/look_3451_chorus_set_crop_4.png`: `B19_11_b` FAIL blockers (persistent white tail veil glare + new 255 belly specular hotspot) and `roll_B19_11__c26`.
  - `contrib/neon/reviews/look_3451_chorus_set_crop_5.png`: `chorus_C13_spitter_v7.jpg` (concept ref) beside `B20_11` FAIL blockers (`B20_11_d` W2 pitch-black crater pit, `B20_11_t` dark veil bake blocks, `B20_11_b` persistent white tail veil glare).
  - `contrib/neon/reviews/look_3451_chorus_set_crop_6.png`: `B20_11_d` and `B20_11_s` fitting joins (`knolls`, `S1`/`S2` PASS) and `roll_B20_11__c26` (`W2` black pit + joins).

## RULEBOOK 6.9a and Dec 8 Added Ship Rules

- **RULEBOOK 6.9a (no plain code shapes without authored texture, flipbook, or mesh): PASS.** All rollout captures are rest-pose ship stills (`impacts: []`) with no weapon fire, impacts, shields, or explosions. The only visible space effect is the Chorus idle stern exhaust in `hero_front`, `hero_rear`, and cam 26/170 (`godot/fx/fx_ship.gd` `_build_engines`, `plume_style = 3`), which samples the authored `kit_flow` texture (`godot/fx/fx_shaders.gd:1541-1542`). No plain code shapes were introduced.
- **Dec 8 Added Rule A (no turret or gun mount on a vent, grate, or louvre field): PASS** on all three ships (`B16_23`, `B19_11`, `B20_11`).
  - **`B16_23` (`chorus_C10`):** Dorsal tendril crown `T1` (`roll_B16_23__c26.png` `(855, 445)-(960, 515)`, `B16_23_d.jpg` `(765, 430)-(925, 520)`, `B16_23_t.jpg` `(845, 430)-(975, 555)`), ventral spore glands `G1..G3` (`B16_23_u.jpg` `(650, 495)-(765, 575)`, `(910, 495)-(1010, 575)`, `(1190, 485)-(1285, 560)`; `B16_23_b.jpg` `(740, 625)-(825, 720)`, `(925, 590)-(1010, 670)`, `(1125, 505)-(1225, 595)`), and fixed bow mouths `M1`/`M2` (`roll_B16_23__c26.png` `(240, 720)-(820, 1080)`, `B16_23_q.jpg` `(340, 510)-(820, 950)`) all sit on solid hull surfaces.
  - **`B19_11` (`chorus_C12`):** Dorsal tendril knot `T1` (`roll_B19_11__c26.png` `(895, 390)-(1045, 480)`, `B19_11_d.jpg` `(590, 0)-(1550, 570)`) and fixed prow knoll `M1` (`roll_B19_11__c26.png` `(765, 545)-(900, 675)`, `B19_11_q.jpg` `(360, 450)-(900, 970)`) sit on solid hull surfaces.
  - **`B20_11` (`chorus_C13`):** Fixed bow spine gland `W1` (`roll_B20_11__c26.png` `(705, 680)-(830, 800)`, `B20_11_q.jpg` `(390, 690)-(620, 920)`) and fixed dorsal spine glands `W2`, `W3` (`roll_B20_11__c26.png` `(845, 455)-(945, 555)`, `(895, 370)-(990, 445)`; `B20_11_d.jpg` `(240, 260)-(620, 560)`, `(800, 0)-(1185, 240)`) sit on solid hull surfaces.
- **Dec 8 Added Rule B (no bow or edge with stacked, overlapping, or jutting plate boxes): PASS** on all three ships.
  - **`B16_23`:** R1 FAIL (the jutting pale grey-ivory `flank_fold` ribbon flange and bolted dark square siphon patches) is **FIXED**: `chorus_C10.py:385-397` now sinks `flank_fold` into a broad rounded carapace welt (`roll_B16_23__c26.png` `(850, 320)-(1220, 930)`, `B16_23_d.jpg` `(610, 340)-(1610, 940)`, `B16_23_s.jpg` `(520, 480)-(1440, 570)`), bow edges `(240, 720)-(820, 1080)` are clean organic folds, and `Q1`/`Q2` siphons (`B16_23_s.jpg` `(490, 610)-(555, 650)`, `B16_23_hero_rear.jpg` `(455, 595)-(535, 645)`) blend flush into the hull.
  - **`B19_11`:** Organic prow (`roll_B19_11__c26.png` `(765, 545)-(900, 675)`) and edges (`B19_11_s.jpg` `(460, 350)-(1260, 720)`) carry no stacked or jutting plate boxes.
  - **`B20_11`:** Organic bow (`roll_B20_11__c26.png` `(705, 680)-(830, 800)`) and edges (`B20_11_s.jpg` `(420, 360)-(1350, 780)`) carry no stacked or jutting plate boxes.
- **Dec 8 Added Rule C (no armour plate or plate course stopping short before meeting the next part flush): PASS** on all three ships.
  - **`B16_23`:** R1 bow `x=9.6` cutoff (`roll_B16_23__c26.png` `(350, 740)-(690, 960)`, `B16_23_t.jpg` `(415, 360)-(470, 650)`, `B16_23_hero_front.jpg` `(1545, 555)-(1710, 915)`) is **FIXED**: carapace runs flush to bow folds, stern, `T1` crown, `B1..B3` brood sacs, and `G1..G3` belly glands.
  - **`B19_11`:** R1 bow `x=2.15` cutoff (`roll_B19_11__c26.png` `(825, 550)-(900, 625)`, `B19_11_t.jpg` `(410, 400)-(470, 610)`) and `S1..S3` charcoal collar gaps (`B19_11_s.jpg` `(510, 540)-(865, 700)`) are **FIXED**: carapace meets `M1`, `T1`, `S1..S3`, and `R1`/`R2` flush.
  - **`B20_11`:** R1 bow `x=3.75` and stern `x=-2.35` cutoffs (`roll_B20_11__c26.png` `(745, 675)-(835, 775)`, `(1035, 415)-(1090, 470)`) and `S1..S4` collar bands (`B20_11_s.jpg` `(510, 520)-(1350, 800)`) are **FIXED**: carapace runs flush to bow, stern, `W1..W3`, `SB1`, `knolls`, `S1..S4`, and `H1..H3`.

## Reference Image Mapping (Turret Bases, Bow, and Plate Edges)

All cam 26 boxes use native `1920x1178` coordinates (`roll_*__c26.png`); ship-job shot boxes (`b/d/q/s/t/u/hero`) use native `1920x1080` coordinates. Concept reference panels sit directly beside capture crops in `look_3451_chorus_set_crop_1.png`, `crop_3.png`, and `crop_5.png`.

| Ship & Feature | Reference Crop (Beside Capture) | Capture Crop & Pixel Box | Dec 8 Rule Check | Match vs Departure from Reference |
| --- | --- | --- | --- | --- |
| **`B16_23` turret bases (`T1` crown, `G1..G3` belly glands, `B1..B3` brood sacs)** | `crop_1.png` panel 1 (`chorus_C10_beauty.jpg`) & panel 2 (`B21_11_d`) | `crop_1.png` panels 3-4: `T1` cam 26 `(855, 445)-(960, 515)`, `d` `(765, 430)-(925, 520)`; `G1..G3` `u` `(650, 495)-(1285, 575)`; `B1..B3` cam 26 `(890, 720)-(1040, 970)`, `u` `(635, 365)-(1230, 705)` | Rule A PASS; Rule C PASS | Matches concept and `B21_11`: dorsal tendril crown grows out of the ridged satin carapace with worn dark horn barbs, and brood/belly sacs match the unified satin hull hide. |
| **`B16_23` bow (`M1`/`M2` twin mouths, `head_folds`, `pores_head`, `scar0`)** | `crop_1.png` panel 1 (`chorus_C10_beauty.jpg`) | `crop_1.png` panel 4 & `crop_2.png` panels 1-2: cam 26 `(240, 720)-(820, 1080)`; `q` `(340, 510)-(820, 950)`; `hero_front` `(1440, 520)-(1900, 960)` | Rule B PASS; Rule C PASS | Matches concept's seamless organic lip-to-cheek folds in unified satin chitin with flush joins; mouth interiors stay deep dark recessed throats per Ryan Dec 3 / issue 3451 rather than flat bright orange planes. |
| **`B16_23` plate edges & lateral flank fold** | `crop_1.png` panel 1 (`chorus_C10_beauty.jpg`) & panel 2 (`B21_11_d`) | `crop_1.png` panels 3-4 & `crop_2.png` panel 3: cam 26 `(850, 320)-(1220, 930)`; `d` `(610, 340)-(1610, 940)`; `s` `(520, 480)-(1440, 570)`; `q` `(720, 460)-(1080, 620)` | Rule B PASS; Rule C PASS | Matches concept's continuous flank hide welt and `B21_11`'s overlapping satin scute rhythm; minor non-blocking departure on `B16_23_q` `(720, 460)-(1080, 620)` where `0.20` wet roughness catches sharper white grazing highlights than `B21_11_q`. |
| **`B19_11` turret/weapon bases (`T1` dorsal knot, `S1..S3` flank domes, `R1`/`R2` sacs)** | `crop_3.png` panel 1 (`chorus_C12_drone_spawn_v10.jpg`); `crop_1.png` panel 2 (`B21_11_d`) | `crop_3.png` panels 2-4 & `crop_4.png` panels 2-3: `T1` cam 26 `(895, 390)-(1045, 480)`, `d` `(780, 130)-(1320, 650)`; `S1..S3` `s` `(460, 350)-(960, 870)`; `R1`/`R2` `b` `(710, 710)-(1175, 880)`, hotspot `(970, 660)-(1080, 740)` | Rule A PASS; Rule C PASS | `T1` knot (skybox pinholes closed) and `S1..S3` flank domes now blend continuously into the hull like the concept; **departs from `B21_11` and concept** in `B19_11_b` `(970, 660)-(1080, 740)` where `0.20` AO-driven roughness creates a pure-white `255, 254, 251` specular hotspot between belly and sac `R2`. |
| **`B19_11` bow (`M1` prow knoll), plate edges & stern veils** | `crop_3.png` panel 1 (`chorus_C12_drone_spawn_v10.jpg`); `crop_1.png` panel 2 (`B21_11_d`) | `crop_3.png` panel 3 & `crop_4.png` panel 1: cam 26 bow `(765, 545)-(900, 675)`; `q` `(360, 450)-(900, 970)`; `s` shoulder `(500, 460)-(620, 540)`; `b` tail veil `(1470, 520)-(1740, 740)` | Rule B PASS; Rule C PASS | Bow transition and ridged satin carapace now match concept and `B21_11`; **departs sharply from concept** on the ventral tail veil `B19_11_b` `(1470, 520)-(1740, 740)` which still flashes a stark silver-white specular sheet (`max 198, 181, 174`) instead of dark warm translucent membrane. |
| **`B20_11` weapon bases (`W1..W3` spine glands, `SB1` spine bed, `S1..S4` flank sacs, `knolls`)** | `crop_5.png` panel 1 (`chorus_C13_spitter_v7.jpg`); `crop_1.png` panel 2 (`B21_11_d`) | `crop_5.png` panel 2 & `crop_6.png` panels 1-3: `W1` cam 26 `(705, 680)-(830, 800)`; `W2`/`W3` cam 26 `(845, 455)-(990, 555)`, pit `(860, 475)-(925, 525)`, `d` pit `(340, 320)-(470, 450)`; `knolls` & `S1..S4` `d` `(1220, 320)-(1700, 780)`, `s` `(420, 360)-(960, 820)` | Rule A PASS; Rule C PASS | `knolls`, `S1..S4` flank sacs, `H1..H3` belly sacs, and gland rims now match concept and `B21_11` in unified satin chitin with flush joins; **departs sharply from concept** inside `W2`/`W3` bores (`B20_11_d` `(340, 320)-(470, 450)` `5,110` px `< 5` RGB) where coplanar duplicate faces bake a flat pitch-black void instead of an organic folded throat. |
| **`B20_11` bow, stern, plate edges & tail veils** | `crop_5.png` panel 1 (`chorus_C13_spitter_v7.jpg`); `crop_1.png` panel 2 (`B21_11_d`) | `crop_5.png` panels 3-4 & `crop_6.png` panel 3: cam 26 bow `(745, 675)-(835, 775)`, stern `(1035, 415)-(1090, 470)`; `t` veil blocks `(1440, 320)-(1740, 600)`; `b` veil glare `(1540, 470)-(1760, 610)` | Rule B PASS; Rule C PASS | Bow and stern carapace now run flush with rhythmic scutes matching concept and `B21_11`; **departs sharply from concept** on the tail veils, where `B20_11_t` `(1440, 320)-(1740, 600)` bakes hard dark rectangular blocks/seams and `B20_11_b` `(1540, 470)-(1760, 610)` still flashes stark white glare (`max 192, 174, 170`). |

## Fitting Joins Audit (Board 04:21Z `86fd50f4` Lateral Flank Shift)

Inspected at native 1:1 and 3x/4x close-crops against `flank_chorus_C10/C12/C13.txt`:

| Ship & Joins Checked | `86fd50f4` Shift (`flank_chorus_*.txt`) | Close-Crop Evidence & Pixel Boxes | Join Verdict |
| --- | --- | --- | --- |
| **`B16_23` (`chorus_C10`): `head_folds`, `pores_head`, `scar0`, `M2` mount** | Band `|dY|` max `0.00339`, median `0.00022`; 669 verts newly entered fitting (up to `0.00341` inside `head_folds_s`, `0.00205` `pores_head`, `0.00169` `scar0`, `0.00167` `M2_mount_carapace`). | `B16_23_q.jpg` `(340, 510)-(820, 950)`, `B16_23_hero_front.jpg` `(1440, 520)-(1900, 960)`, `B16_23_t.jpg` `(320, 330)-(700, 690)`, `roll_B16_23__c26.png` `(240, 720)-(820, 1080)`; `look_3451_chorus_set_crop_2.png` panels 1-2. | **PASS** (all flush; no open seam, dark gap, or hull poking through) |
| **`B19_11` (`chorus_C12`): `M1` bow, `S1`/`S2` flank mounts** | Band `|dY|` max `0.00665`, median `0.00042`; 46 verts newly entered fitting (`M1_mount_tissue/flesh`, `S1p/s`, `S2p/s` up to `0.00433` move). | `B19_11_q.jpg` `(360, 450)-(900, 970)`, `B19_11_s.jpg` `(460, 350)-(960, 870)`, `B19_11_u.jpg` `(460, 240)-(1280, 820)`, `roll_B19_11__c26.png` `(740, 380)-(1140, 740)`; `look_3451_chorus_set_crop_3.png` panels 3-4. | **PASS** (all flush; no open seam, dark gap, or hull poking through) |
| **`B20_11` (`chorus_C13`): `knolls` (up to `0.012`), `S1` mounts** | Band `|dY|` max `0.00594`, median `0.00035`; 314 verts newly entered fitting (`knolls_flesh/flesh2` up to `0.01093`, `S1s_mount_flesh` up to `0.01224`). | `B20_11_d.jpg` `(1220, 320)-(1700, 780)`, `B20_11_s.jpg` `(420, 360)-(960, 820)`, `B20_11_q.jpg` `(340, 560)-(1200, 960)`, `B20_11_u.jpg` `(420, 220)-(1440, 840)`, `roll_B20_11__c26.png` `(690, 340)-(1190, 800)`; `look_3451_chorus_set_crop_6.png` panels 1-3. | **PASS** (all flush; curved ridge over aft knoll in `B20_11_d` is authored `parts.py:663-668` `roll0..2` skin fold, not a gap; zero open seams or poking hull) |

## Fleet-Wide Summary of Shared Causes (Fixed vs Open/New)

1. **FIXED across all 3 ships: unified satin chitin palette (`stack.py:_satin_scutes`, `SATIN_ORGAN_ZONES`), full-span flush carapace (`armour_variants.py:grow`), and restored dorsal + lateral scute rhythm (`armour_variants.py:fleet_scutes` + `86fd50f4` `shift[1]`).** Lit hull colour and value now match installed `B21_11` across the fleet: `B21_11_t` lit mean `(117.5, 83.0, 59.9)` lum `90.7` vs `B16_23_t` `(106.7, 75.3, 58.9)` lum `82.8`, `B19_11_t` `(116.2, 83.9, 65.3)` lum `91.5`, and `B20_11_t` `(124.6, 90.8, 70.2)` lum `98.5`; battle-near lit values sit tightly together (`B16_23` lum `93.2`, `B19_11` `97.7`, `B20_11` `101.8`).
2. **STILL OPEN + NEW ARTIFACT on `B19_11` and `B20_11`: ventral tail veil white glare + baked veil blocks (`stack.py:52, 560-572`, `parts.py:932-986`, `godot/render/look.gd:208, 606-609`).** Moving `'membrane'` into `ZONES` and baking it into the `parts` atlas did NOT stop the cupped underside veils from flashing stark silver-white in `B19_11_b` (`max 198, 181, 174`) and `B20_11_b` (`max 192, 174, 170`), because `stack.py:571` lets `c.ao` drop veil roughness back down to `0.60` under strong underside specular + `look.gd:208` `back: [0.30, 0.10, 0.08]`. Worse, baking the ultra-thin `th = 0.008` double-sided veil sheet pierced by thicker `membranew` rib tubes (`parts.py:953-986`) through `paint_stack.py:694-708` (`only_local=False` AO) introduced sharp dark polygonal/rectangular bake blocks and black edge seams on `B20_11`'s wide (`veil=3.0`) tail veils (`B20_11_t/s/b`).
3. **NEW on `B19_11` (and milder on `B16_23_q` / `B20_11_s`): overly glossy `0.20` AO-driven wet roughness (`stack.py:573-610`).** Unlike locked `B21_11` (`_satin_scutes_locked`, `dry` base `0.66`, wet roughness `0.36`, `scute_damp` only without `c.ao`), PR #3459's `_satin_scutes` drops `dry` base to `0.48`, drops wet roughness to `0.20`, and mixes `c.ao` (`ao_wet`) into `wet`. That turns occluded belly crevices into near-mirror reflectors (`B19_11_b` `(970, 660)-(1080, 740)` pure-white `255, 254, 251` blowout) and adds choppy white grazing streaks on steep scute folds (`B16_23_q`, `B19_11_s`, `B20_11_s`).
4. **STILL OPEN on `B20_11`: pitch-black dorsal gland craters (`parts.py:458`, `stack.py:551-559`).** `parts.py:458` adds coplanar opposite-winding faces `[tuple(reversed(f)) for f in BF] + list(BF)` on identical vertices `BV`, so Cycles AO self-hits at distance `0` (`c.ao = 0.0`, `occ = 0.0`), crushing `stack.py:556`'s dark `0.011..0.026` albedo to pure `0, 0, 0` black (`5,110` px `< 5` RGB in `B20_11_d`).

---

## Ship 1: `B16_23` (`chorus_C10`, Flagship) - Verdict: PASS

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_crop_1.png` and `look_3451_chorus_set_crop_2.png`.

### Status of R1 Set-Look Findings on `B16_23`

1. **Dry bark shell and missing ridged armour rhythm:** **FIXED.** Rhythmic transverse scute plates with wet satin troughs wrap continuously over dorsal back and flanks (`B16_23_d/t/s`, `hero_front/rear`, `roll_B16_23__c26`).
2. **Hard straight bow collar seam (`x=9.6`) and raw pink/olive head mismatch (Rule C):** **FIXED.** Full-span carapace and unified satin chitin on `head_folds` and `M1`/`M2` roots/lips (`B16_23_q/t`, `hero_front`, `c26`).
3. **Uncapped dark olive-grey brood sacs, bolted belly spore glands, dark square siphon patches:** **FIXED.** All `B1..B3` brood sacs, `G1..G3` spore glands, and `Q1`/`Q2` siphons read as grown satin chitin (`B16_23_b/u/s`, `hero_rear`, `c26`).
4. **Dorsal tendril crown bolted disc mount and bone-white barb tips:** **FIXED.** `T1` mount blends into the dorsal carapace and barb tips sit in dark worn umber horn (`B16_23_d`, `c26`).
5. **Pale grey-ivory lateral `flank_fold` ribbon flange with seam glare (Rule B):** **FIXED.** Sunk rounded carapace welt; `0` pixels `> 180` RGB in `B16_23_d` `(950, 580)-(1220, 720)` and `B16_23_s` `(1050, 490)-(1220, 565)` (down from 37 white seam pixels up to `255, 252, 255` in r1).
6. **Flat bright yellow-orange bow mouth glow:** **FIXED.** `M1`/`M2` read as deep dark recessed organic throats (`B16_23_q`, `roll_B16_23__c170`).

### Shot-by-Shot Comparison Table (`B16_23` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B16_23` (Run 3, `86fd50f4`) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (2) ridges, (3) grown mounts, (5) no veil glare | Deep wet satin umber shell, organically grown flank sacs, clean stern filaments. | Unified warm dark satin chitin across belly, transverse scutes, `B1..B3` brood sacs, and `G1..G3` belly glands; thin tail membrane strips show `0` px `> 180` RGB (`max 179, 172, 176`). | **PASS** |
| `d` (close detail) | (1) wet chitin vs bark, (2) ridge rhythm, (3) dorsal mount, (7) seams | Silky directional satin chitin with wet dark red-umber valleys and fused spines. | Crisp rhythmic transverse scutes with wet satin valleys matching `B21_11`; `T1` tendril crown and dark umber barbs grow cleanly from the back; `flank_fold` welt is flush (`0` glare px). | **PASS** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) bow mouths, (4) flush bow, (7) joins | Seamless satin chitin bow dome into twin ringed mouths with dark recessed throats. | Seamless warm satin bow, flush `head_folds`, `pores_head`, `scar0`, and `M2` mount joins, deep dark recessed throats. Non-blocking note: steep forward scute troughs `(720, 460)-(1080, 620)` catch sharper white grazing highlights (`max 253, 244, 248`, 19 px `lum > 200`) than `B21_11_q` due to `stack.py:609`'s `0.20` wet roughness. | **PASS** |
| `s` (side profile) | (2) lateral flank scutes, (3) mounts/siphons, (4) flush ends, (7) seams | Unified dark satin flank with smooth scute waves and grown sacs. | Restored lateral flank scutes read cleanly across the beam; sunk `flank_fold` welt, `B1..B3` sacs, and `Q1`/`Q2` siphons read as one grown hull with no glare or seams. | **PASS** |
| `t` (top plan) | (1) wet chitin, (2) ridge rhythm, (4) flush ends, (6) colour/value | Warm dark umber (`lit mean 117.5, 83.0, 59.9`, lum `90.7`) with curved scute ribs. | Warm dark umber (`lit mean 106.7, 75.3, 58.9`, lum `82.8`) with continuous transverse scutes from head folds to stern and no straight collar cutoff. | **PASS** |
| `u` (underside plan) | (3) weapons and mounts grown from hull | (Judged against `B21_11_b` grown sacs) | `B1..B3` brood sacs, `G1..G3` spore glands, and ventral siphons all match the satin chitin hull and seat cleanly into the banded belly. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting & fitting joins | (Judged against `B21_11` satin finish) | Rich wet satin chitin with clear scute ribs, flush `head_folds`/`pores_head`/`scar0` joins (`hero_front`), unified warm stern and siphons (`hero_rear`), subtle authored exhaust flow. | **PASS** |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber mass. | `chorus_battle_near` (`lit mean 121.1, 85.1, 61.7`, lum `93.2`) reads as a cohesive dark satin umber flagship matching `B21_11` with clear scute bands and grown sacs. | **PASS** |
| `roll_B16_23__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin with rhythmic scutes and grown mounts. | `lit mean (124.4, 87.2, 63.6)` lum `95.6`; silky ridged satin chitin across back and flanks, flush bow folds and mouths, unified `T1` crown and sacs, no seams, stretched texels, or black faces. | **PASS** |
| `roll_B16_23__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Bio-titan flagship silhouette (`(874, 463)-(1037, 630)`) reads immediately as Chorus with twin dark bow mouths, dorsal crown, sacs, and stern tendrils. | **PASS** |

### `B16_23` Non-Blocking Polish Note

- **Sharper wet-trough grazing highlights on bow-quarter view:** `B16_23_q.jpg` `(720, 460)-(1080, 620)` (`max 253, 244, 248`, `61` px `lum > 180`, `19` px `lum > 200`; `look_3451_chorus_set_crop_2.png` panel 3). Likely cause: `tools/blender/kits/chorus/stack.py:573-610` (`_satin_scutes` `zone == 'carapace'` wet roughness `0.20` vs `B21_11`'s `0.36` at line 509). Fixing that shared wet roughness floor for `B19_11`'s belly blowout will soften `B16_23_q` automatically.

---

## Ship 2: `B19_11` (`chorus_C12`, Frigate) - Verdict: FIX FIRST

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_crop_3.png` and `look_3451_chorus_set_crop_4.png`.

### Status of R1 Set-Look Findings on `B19_11`

1. **Dry fuzzy/hairy hull shell with zero dorsal/flank ridged armour rhythm:** **FIXED.** Clear transverse scutes and warm wet satin chitin across back and flanks (`B19_11_d/t/q/s`, `hero_front/rear`, `roll_B19_11__c26`).
2. **Hard stepped bow collar seam (`x=2.15`) and raw reddish-grey prow sleeve (Rule C):** **FIXED.** Carapace runs flush to the prow, and `M1` plus its spines sit in the unified warm satin chitin palette (`B19_11_q/s/t`, `c26`).
3. **Cold olive-grey dorsal tendril mound seam AND open skybox pinholes:** **FIXED.** `parts.py:748-752` (`root` + `rootc` core) closed every skybox pinhole (`0` px `> 180` RGB in `B19_11_d` `(1180, 320)-(1340, 430)`, `max 95, 66, 53`), and `T1` matches the warm satin chitin hull.
4. **Bolted-on dark charcoal crinkled rings around 6 flank domes and uncapped purple-grey belly sacs:** **FIXED.** Extended `grow_sac_chitin` + `mount_flesh2` carapace blend removes the grey gasket rings; `R1`/`R2` hanging sacs match the hull (`B19_11_s/u/b`, `c26`).
5. **Stark white specular glare band on ventral tail veil:** **STILL OPEN (FAIL).** Still present across the lower underside veil in `B19_11_b.jpg` `(1470, 520)-(1740, 740)`.
6. **NEW: Blinding pure-white specular hotspot on occluded belly/sac crevice:** **NEW (FAIL).** `B19_11_b.jpg` `(970, 660)-(1080, 740)` (`max 255, 254, 251`), plus harsh shoulder grazing glare on `B19_11_s.jpg` `(500, 460)-(620, 540)`.

### Shot-by-Shot Comparison Table (`B19_11` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B19_11` (Run 3, `86fd50f4`) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (3) grown mounts, (5) no veil glare, (7) seams | Deep wet satin umber shell, organically grown sacs, clean stern filaments. | Hanging sacs `R1`/`R2` and flank domes now match hull cleanly, BUT **(a) stark silver-white glare patch remains across the lower ventral tail veil** `(1470, 520)-(1740, 740)` (`max 198, 181, 174`, `429` px `lum > 150`), and **(b) blinding pure-white specular blowout sits in the belly/sac crevice** `(970, 660)-(1080, 740)` (`max 255, 254, 251`, `56` px `lum > 200`). | **FAIL** |
| `d` (close detail) | (1) wet chitin, (2) ridge rhythm, (3) dorsal knot, (7) pinholes | Crisp satin fibrous chitin with wet dark creases and fused blades. | Warm wet satin chitin with clear scute ribs; `T1` dorsal mound matches the hull and all skybox pinholes are closed (`max 95, 66, 53` in old pinhole box). | **PASS** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) `M1` & `S1` joins, (4) flush bow | Seamless chitin bow dome into twin ringed mouths; smooth grown sacs. | Continuous ridged satin hull meeting `M1` prow knoll and `S1` flank dome flush with zero collar cutoff or gap; spines darkened to worn umber horn. | **PASS** |
| `s` (side profile) | (2) lateral scutes, (3) `S1`/`S2` joins, (4) flush bow, (7) glare | Continuous undulating scutes and seamlessly blended flank sacs. | `M1`, `S1`/`S2`/`S3` flank domes, dorsal knot, and hanging sacs all seat flush in unified satin chitin; note a bright white specular patch on the upper shoulder `(500, 460)-(620, 540)` (`max 255, 237, 230`, `39` px `lum > 180`) from `stack.py:609`'s `0.20` wet roughness. | **PASS** (shoulder glare tied to `b` fix) |
| `t` (top plan) | (1) wet chitin, (2) ridge rhythm, (4) flush bow, (6) colour/value | Warm dark umber (`lit mean 117.5, 83.0, 59.9`, lum `90.7`). | Near-exact value match (`lit mean 116.2, 83.9, 65.3`, lum `91.5`) with clear transverse scutes, flush bow transition, unified warm dorsal knot, and warm brown dorsal veils. | **PASS** |
| `u` (underside plan) | (3) flank dome collars & belly sacs | (Judged against `B21_11_b` grown sacs) | Rhythmic ventral scutes, matching satin chitin across all 6 flank domes and `R1`/`R2` hanging sacs with zero grey gasket collars or join gaps. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting | (Judged against `B21_11` reference) | Cohesive warm satin chitin frigate with clear scutes, seamless bow/knot/sacs, and dark umber veils from hero angles. | **PASS** |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber hull. | `chorus_battle_near` (`lit mean 124.7, 90.0, 66.6`, lum `97.7`) reads cleanly in the same warm satin chitin family as `B21_11` and `B16_23`. | **PASS** |
| `roll_B19_11__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin with grown mounts and clean seams. | `lit mean (114.6, 79.1, 56.9)` lum `87.2`; clear transverse scutes, flush `M1` bow and `S1`/`S2` mounts, solid warm dorsal knot with zero pinholes, no black faces or stretched texels. | **PASS** |
| `roll_B19_11__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Compact prow-maw + draped-tendril + tail-veil frigate silhouette (`(934, 511)-(991, 566)`) reads crisply at cam 170. | **PASS** |

### `B19_11` Open and New Problems List

1. **Stark white specular glare patch on ventral tail veil (r1 finding #5 STILL OPEN)**
   - **Pictures & pixel boxes:** `B19_11_b.jpg` `(1470, 520)-(1740, 740)` (`max 198, 181, 174`, `p95 128, 112, 105`, `429` px `lum > 150`); `look_3451_chorus_set_crop_4.png` panel 1.
   - **Likely cause:** `tools/blender/kits/chorus/stack.py:52, 560-572` (`_satin_scutes` `zone == 'membrane'` drives roughness down to `0.60` via `c.ao` at line 571, so the cupped self-occluded underside of `tools/blender/kits/chorus/parts.py:932-975` `engine_bell` `trail='veil'` still reflects a broad white-silver specular sheet under `b.jpg`'s underside light + `godot/render/look.gd:208, 606-609` `back: [0.30, 0.10, 0.08]`). Keep `membrane` uniformly matte (`rough >= 0.88-0.95`, never lowered by `c.ao`) and check underside normal/backlight response so curved veils cannot flash white.
2. **Blinding pure-white specular hotspot on occluded belly/sac crevice and upper shoulder (NEW)**
   - **Pictures & pixel boxes:** `B19_11_b.jpg` `(970, 660)-(1080, 740)` (`max 255, 254, 251`, `56` px `lum > 200`, `65` px `> 180` between belly and hanging sac `R2`); `B19_11_s.jpg` `(500, 460)-(620, 540)` (`max 255, 237, 230`, `39` px `lum > 180`, `8` px `> 200`); `look_3451_chorus_set_crop_4.png` panel 2.
   - **Likely cause:** `tools/blender/kits/chorus/stack.py:573-610` (`_satin_scutes` `zone == 'carapace'` mixes `ao_wet = ramp(c.ao, .74, .30)` into `wet` at line 576 and lowers open-face `dry` to `0.48` and wet roughness to `0.20` at lines 606-609, turning occluded under-belly folds into mirror-like hotspots; locked `B21_11` in `_satin_scutes_locked` lines 505-513 keeps `dry` base `0.66`, wet roughness `0.36`, and uses `scute_damp` without `c.ao`).

---

## Ship 3: `B20_11` (`chorus_C13`, Destroyer) - Verdict: FIX FIRST

Evidence crops: `contrib/neon/reviews/look_3451_chorus_set_crop_5.png` and `look_3451_chorus_set_crop_6.png`.

### Status of R1 Set-Look Findings on `B20_11`

1. **Dry fuzzy/hairy hull shell with zero dorsal/flank ridged armour rhythm and pale flat value:** **FIXED.** Clear transverse scutes across dorsal back and flanks in unified warm dark-umber satin chitin (`B20_11_d/t/q/s`, `hero_front/rear`, `roll_B20_11__c26`).
2. **Cold olive-grey pasted dorsal spine glands (`W1..W3`), spine bed (`SB1`), and 6 shoulder knolls:** **FIXED.** All glands, spine bed, spines, and knolls sit in the unified warm satin chitin palette (`B20_11_d/q/s`, `c26`).
3. **Pitch-black untextured crater cavities inside dorsal spine glands (`W2`, `W3`):** **STILL OPEN (FAIL).** `B20_11_d.jpg` `(340, 320)-(470, 450)` still has `5,110` px `< 5` RGB (`7,553` px `< 10` RGB), plus dead-black holes in `B20_11_t` and `roll_B20_11__c26`.
4. **Hard bow (`x=3.75`) and stern (`x=-2.35`) cutoff seams, bolted grey flank-sac collar bands, and uncapped hanging belly sacs (Rule C):** **FIXED.** Full-span flush carapace to bow and stern, unified flank-sac roots (`S1..S4`), and unified hanging belly sacs (`H1..H3`) (`B20_11_t/q/s/u/b`, `c26`).
5. **Stark white specular glare patch on ventral tail veil:** **STILL OPEN (FAIL).** Still present on the lower underside tail veil in `B20_11_b.jpg` `(1540, 470)-(1760, 610)`.
6. **NEW: Dark polygonal/rectangular bake blocks and black hairline seam lines on tail veils:** **NEW (FAIL).** Visible across the sunlit tail veils in `B20_11_t.jpg` `(1440, 320)-(1740, 600)`, `B20_11_s.jpg` `(1450, 560)-(1740, 740)`, and `B20_11_b.jpg` `(1480, 360)-(1680, 520)`.

### Shot-by-Shot Comparison Table (`B20_11` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B20_11` (Run 3, `86fd50f4`) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (3) grown mounts, (5) no veil glare, (7) seams | Continuous satin chitin across belly and flank sacs, clean stern. | Belly, `S1..S4` flank sacs, `H1..H3` hanging sacs, and stern now read as one unified satin hull, BUT **stark silver-white glare patch remains on the lower ventral tail veil** `(1540, 470)-(1760, 610)` (`max 192, 174, 170`, `182` px `lum > 150`), and dark rectangular bake blocks appear on the upper veil `(1480, 360)-(1680, 520)`. | **FAIL** |
| `d` (close detail) | (1) wet chitin, (2) ridges, (3) dorsal glands & knoll join, (7) black faces | Crisp directional satin chitin with wet dark crevices and welded spikes. | Shell, scutes, `W2`/`W3`/`SB1` rims, spines, and aft shoulder knoll join `(1220, 320)-(1700, 780)` all match cleanly and sit flush, BUT **`W2` crater interior is still a pitch-black untextured void** `(340, 320)-(470, 450)` (`5,110` px `< 5` RGB, `7,553` px `< 10` RGB). | **FAIL** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) `W1` & knoll & `S1` joins, (4) flush bow | Seamless chitin bow dome and flank sacs. | Flush continuous bow carapace into `W1` (whose sunlit inner wall reads warm brown), matching knolls and `S1` flank sac with zero collar seam or join gap; `W2` crater still reads black at `(750, 380)-(840, 440)`. | **PASS** (except `W2` black bore) |
| `s` (side profile) | (2) lateral scutes, (3) `knolls` & `S1..S4` joins, (4) flush ends, (7) seams | Smooth unified dark satin flank. | Restored lateral flank scutes, flush `knolls` and `S1..S4` joins, no grey collar bands or stern cap step; dark polygonal bake blocks show on the lower tail veil `(1450, 560)-(1740, 740)` and a bright shoulder specular highlight sits at `(540, 400)-(660, 480)` (`max 229, 220, 211`). | **FAIL** (tail veil blocks) |
| `t` (top plan) | (1) wet chitin, (2) ridges, (4) flush ends, (6) value, (7) black faces/seams | Warm dark umber (`lit mean 117.5, 83.0, 59.9`, lum `90.7`). | Hull colour/value matches fleet (`lit mean 124.6, 90.8, 70.2`, lum `98.5`) with flush bow/stern and clear scutes, BUT **`W2` crater is pitch black** `(640, 430)-(740, 530)` (`1,085` px `< 5` RGB) AND **tail veils show crisp dark rectangular bake blocks and black mesh-edge seams** `(1440, 320)-(1740, 600)`. | **FAIL** |
| `u` (underside plan) | (3) flank sac & hanging sac joins | (Judged against `B21_11_b` grown sacs) | Rhythmic ventral scutes, unified warm satin chitin across `S1..S4` and `H1..H3` with zero grey gasket rings and zero open join gaps. | **PASS** |
| `hero_front` / `hero_rear` | (1)-(5), (7) hero game lighting | (Judged against `B21_11` reference) | Strong cohesive warm satin hull, scutes, knolls, and flank sacs; `W2` and `W3` bores still drop to dead black and veil dark blocks remain visible at the stern. | **FAIL** (`W2`/`W3` black pits) |
| `chorus_battle` / `chorus_battle_near` | (6) colour/value fleet cohesion with `B21_11` | Deep warm satin umber. | `chorus_battle_near` (`lit mean 129.9, 93.9, 69.3`, lum `101.8`) reads cohesively in the same warm satin chitin fleet palette as `B21_11`, `B16_23`, and `B19_11` (all olive-grey knoll/collar spots gone). | **PASS** |
| `roll_B20_11__c26` | (1)-(7) game cam 26 close inspection | Wet satin chitin, grown mounts, no black faces. | `lit mean (129.4, 92.7, 68.2)` lum `100.9`; cohesive satin chitin shell, scutes, bow, knolls, and `S1..S4` joins, BUT **`W2` crater pit remains pitch black at cam 26** `(860, 475)-(925, 525)` (`159` px `< 5` RGB, `470` px `< 10` RGB). | **FAIL** |
| `roll_B20_11__c170` | (7) silhouette at battle camera 170 | Distinct Chorus silhouette. | Chunky bio-destroyer silhouette (`(928, 503)-(999, 572)`) with dorsal vents, flank sacs, and tail veils reads cleanly as Chorus at cam 170. | **PASS** |

### `B20_11` Open and New Problems List

1. **Pitch-black untextured crater cavities inside dorsal spine glands `W2` and `W3` (r1 finding #3 STILL OPEN)**
   - **Pictures & pixel boxes:** `B20_11_d.jpg` `(340, 320)-(470, 450)` (`5,110` px `< 5` RGB, `7,553` px `< 10` RGB); `B20_11_t.jpg` `(640, 430)-(740, 530)` (`1,085` px `< 5` RGB) and `(950, 355)-(1045, 445)` (`565` px `< 10` RGB); `roll_B20_11__c26.png` `(860, 475)-(925, 525)` (`159` px `< 5` RGB); `look_3451_chorus_set_crop_5.png` panel 2 and `crop_6.png` panel 3.
   - **Likely cause:** `tools/blender/kits/chorus/parts.py:454-458` (`spinal`, `style='gland'`) builds `crater` with exact coplanar duplicate faces of opposite winding (`[tuple(reversed(f)) for f in BF] + list(BF)`) on identical vertices `BV`. During Cycles AO baking (`tools/blender/kits/shared/paint_stack.py:700-701`), rays hit the coincident back-face at distance `0`, baking `c.ao = 0.0` (`occ = 0.0` in ORM) across the entire bore and crushing `tools/blender/kits/chorus/stack.py:551-559` (`_satin_scutes` `zone == 'pit'`, linear albedo `0.011..0.026`) to pure `0, 0, 0` black. Fix by using single-sided inward-facing geometry (only the visible inward winding) in `parts.py:458` and lifting the pit throat's visible upper-wall value/AO floor so it reads as a deep dark organic bore with interior folds, never a `0, 0, 0` cutout.
2. **Dark polygonal/rectangular bake blocks and black mesh-edge seam lines on tail veils (NEW)**
   - **Pictures & pixel boxes:** `B20_11_t.jpg` `(1440, 320)-(1740, 600)`; `B20_11_s.jpg` `(1450, 560)-(1740, 740)`; `B20_11_b.jpg` `(1480, 360)-(1680, 520)`; `look_3451_chorus_set_crop_5.png` panel 3.
   - **Likely cause:** Moving `'membrane'` into the baked `parts` atlas (`tools/blender/kits/chorus/stack.py:52, 560-572`) bakes `paint_stack.py:694-708` (`only_local=False` AO) onto `tools/blender/kits/chorus/parts.py:932-986` (`engine_bell` `trail='veil'`), where `B20_11`'s wide cupped veil (`chorus_C13.py:188`, `veil=3.0`) has a thin `th = 0.008` double-sided sheet pierced by thicker `membranew` tubes (`rad = r_exit * 0.06` at line 986) and UV seam splits across the fold. The embedded ribs and opposing veil faces self-shadow into hard geometric dark blocks in the parts atlas.
3. **Stark white specular glare patch on ventral tail veil (r1 finding #5 STILL OPEN)**
   - **Pictures & pixel boxes:** `B20_11_b.jpg` `(1540, 470)-(1760, 610)` (`max 192, 174, 170`, `182` px `lum > 150`); `look_3451_chorus_set_crop_5.png` panel 4.
   - **Likely cause:** Same `tools/blender/kits/chorus/stack.py:560-572` (`zone == 'membrane'` dropping roughness to `0.60` via `c.ao`) + `parts.py:932-975` cupped underside + `godot/render/look.gd:208, 606-609` (`chorus` backlight/rim reflection). Also note the bright shoulder specular patch in `B20_11_s.jpg` `(540, 400)-(660, 480)` (`max 229, 220, 211`, `191` px `lum > 180`, `50` px `> 200`) from `stack.py:609`'s `0.20` wet roughness floor.

---

## Ryan's bar

### All visuals
1. FAIL: `B16_23` reaches `B21_11`'s cinematic wet satin chitin finish, but `B19_11` (`B19_11_b` white tail veil glare and `255` belly specular hotspot) and `B20_11` (`B20_11_d/t/c26` pitch-black gland voids, `B20_11_t/s` dark polygonal veil bake blocks, and `B20_11_b` white veil glare) fall short of the realistic cinematic bar (R523).
4. PASS: No empty looking husks; all three ships keep authored geometry and verified interior rooms (R209).
5. PASS: Rest-pose rollout stills only; authored death seams pass export checks on all three ships (R186).
7. PASS: All three ships now read as cohesive grown models in one unified warm dark-umber satin chitin palette with flush bow/stern carapace and flush fitting joins (Rule B and Rule C now PASS across the set) (R558).
12. PASS: Class scale and silhouettes (`B16_23` flagship, `B19_11` frigate, `B20_11` destroyer) read cleanly at battle camera cam 170 and match `B21_11`'s value range in `chorus_battle_near` (R247).
14. FAIL: Close-range zoom inspection fails on `B19_11` (`B19_11_b` white tail veil glare and pure-white belly specular blowout) and `B20_11` (`B20_11_d`/`c26` pitch-black `W2`/`W3` crater pits, `B20_11_t`/`s` dark rectangular veil bake blocks, and `B20_11_b` white tail veil glare) (R509).

### Ships
8. PASS: Cut-in transverse dorsal and lateral flank scutes now carry cleanly across `B16_23`, `B19_11`, and `B20_11`, running flush to bow and stern ends and meeting every inspected fitting join cleanly (R549).
9. PASS: All three hulls remain unmistakably unique organic Chorus warships distinct from every other faction (R151).
10. PASS: None of the three hulls reads as a naval ship (R185).
11. PASS: Weapons, mounts, dorsal knots/crowns, brood sacs, flank domes, knolls, and siphons all sit in the unified satin chitin palette and read as grown from the hull with verified hard points (R241).

### Effects
n/a

### Sound and screens
n/a

## Note for the Board

Huge leap forward from run 1: **`B16_23` (`chorus_C10`) is PASS**, every single Dec 8 Rule B/Rule C cutoff and collar defect across all three ships is fixed, and **every `86fd50f4` lateral flank fitting join passes cleanly** with zero open seams or poking hull verts (`B16_23` `head_folds`/`pores_head`/`scar0`/`M2`; `B19_11` `M1`/`S1`/`S2`; `B20_11` `knolls`/`S1`). No lateral-shift gating fix is needed.

Do not install `B19_11` or `B20_11` yet; three small, targeted fixes in PR #3459 will close the remaining blockers cleanly while leaving `B21_11` and `B22_11` locked at 0 drift:
1. **`stack.py:573-610` (`_satin_scutes`, `zone == 'carapace'`):** Remove `c.ao` (`ao_wet`) from `wet` (use authored `scute_damp` only, matching `_satin_scutes_locked`) and raise the wet roughness floor from `0.20` toward `0.32-0.36` (and `dry` base from `0.48` toward `0.58-0.62`). This kills `B19_11_b`'s `255` belly blowout and softens the shoulder/scute-lip grazing hotspots on `B19_11_s`, `B20_11_s`, and `B16_23_q`.
2. **`stack.py:560-572` + `parts.py:932-986` (`membrane` tail veils on `B19_11`/`B20_11`):** Keep `membrane` uniformly matte (`rough` `0.90-0.96`, no `c.ao` drop to `0.60`, and check underside backlight/specular so `B19_11_b` and `B20_11_b` cannot flash white), and stop `membranew` tubes / thin `th = 0.008` opposing veil faces from self-shadowing into dark rectangular blocks on `B20_11_t/s/b` during parts-atlas AO baking.
3. **`parts.py:458` + `stack.py:551-559` (`B20_11` `W2`/`W3` gland craters):** Remove the coplanar duplicate reversed faces `[tuple(reversed(f)) for f in BF]` in `parts.py:458` (keep only the visible inward-facing bore faces so Cycles AO does not self-hit at distance 0 to `0.0`), and ensure the pit interior carries subtle warm dark-umber fold detail above `RGB 10` instead of a `5,110`-pixel `0, 0, 0` cutout.
