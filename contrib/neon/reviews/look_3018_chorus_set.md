# Neon Look Review: Issue 3018 Chorus Satin Rollout Set (B16_23, B19_11, B20_11)

Verdict: FIX FIRST
Model: gemini-4-neon

- Set verdict: **FIX FIRST**
- `B16_23` (`chorus_C10`, flagship): **FIX FIRST**
- `B19_11` (`chorus_C12`, frigate): **FIX FIRST**
- `B20_11` (`chorus_C13`, destroyer): **FIX FIRST**

## Scope, Provenance, and Reference Basis

- **Item:** Issue #3018 Chorus satin shell + ridged armour rollout (review bakes, NOT installed) to flagship `B16_23` (`chorus_C10`, baked at `c66d1277`, `glb` sha256 `1fcc1fe7ac2f27ee7496e7ca6c427219b53353f1b713359448a126ac526f52d3`), frigate `B19_11` (`chorus_C12`, baked at `4c8169ff`, `glb` sha256 `e2801171139ce543394ed4bc7188a5cbf6a3598538d7c4abcb99b76f17932aa6`), and destroyer `B20_11` (`chorus_C13`, baked at `4c8169ff`, `glb` sha256 `06a47ac83cffec54042a10cba55365e3500b116ebe166adee57e28a5da2d2d3d`).
- **Relays inspected at native resolution and 2x zoom (`rcbailey12/voidsworn-relay-2`):**
  - Reference (approved and installed): `pc-out-3018installed` at `a56da8d6` (`installed_20261209_0018_6f191008/`: `B21_11_b/d/q/s/t.jpg`, `1920x1080`).
  - Rollout ship-job shots: `pc-out-chorusroll-set` at `88bf64f8` (`set_20261209_0242/`: `B16_23\`, `B19_11\`, `B20_11\`, all 10 shots each: `b/d/q/s/t/u`, `chorus_battle`, `chorus_battle_near`, `hero_front`, `hero_rear`, `1920x1080`). Note: each `chorus_battle.jpg` and `chorus_battle_near.jpg` frames that rollout ship solo on the battle camera rather than all four Chorus hulls in one shot, so fleet cohesion is judged by comparing all three rollout battle shots and `t/s/q/b` angles side by side against installed `B21_11`.
  - Cam 26 and cam 170 MATCH stills: `pc-out-chorusroll-stills` at `1b24f471`, strictly using MATCH entries verified in `stills_glb.txt`: `stills_20261209_0125_916f9d84\review_bake_c26_c170\roll_B16_23__c26/c170.png` and `stills_20261209_0241_916f9d84\review_bake_c26_c170\roll_B19_11__c26/c170.png`, `roll_B20_11__c26/c170.png` (`1920x1178`). `old_installed_not_rollout\` was ignored. Both `bench_after.json` receipts report `warnings: []` and `late_shaders_after_warmup: 0`.
- **Saved side-by-side evidence crops (`<= 720 px` height):**
  - `contrib/neon/reviews/look_3018_chorus_set_crop_1_B16_23.png` (`B21_11_d` 2x vs `B16_23_d` 2x, `roll_B16_23__c26` 1:1, `B16_23_u` 1:1).
  - `contrib/neon/reviews/look_3018_chorus_set_crop_2_B19_11.png` (`B21_11_d` 2x vs `B19_11_d` 2x shell/knot + dorsal pinhole, `roll_B19_11__c26` 2x, `B19_11_b` 1:1 tail glare).
  - `contrib/neon/reviews/look_3018_chorus_set_crop_3_B20_11.png` (`B21_11_d` 2x vs `B20_11_d` 2x gland/pit, `roll_B20_11__c26` 2x dorsal + bow/flanks, `B20_11_b` 1:1 stern cap + tail glare).
  - `contrib/neon/reviews/look_3018_chorus_set_crop_4_fleet_c170.png` (`B21_11_t` beside `B16_23`/`B19_11`/`B20_11` `chorus_battle_near` 2x, plus cam 170 2x silhouettes).

## RULEBOOK 6.9a Check

- **RULEBOOK 6.9a (authored effects, no plain code shapes): PASS.** All rollout captures are rest-pose ship stills (`impacts: []`) with no weapon fire, hits, shields, or explosions. The only visible space effect is the faint Chorus idle stern exhaust in `hero_front`, `hero_rear`, and cam 26/170 (`godot/fx/fx_ship.gd` `_build_engines`, `plume_style = 3`), which samples the authored `kit_flow` flow texture (`godot/fx/fx_shaders.gd:1541-1542`). No plain code shapes were introduced.

## Summary of Shared Root Causes Across All Three Rollout Ships

Comparing the three rollout ships against installed `B21_11` (and `B22_11`) at native size and 2x zoom shows that the rollout applied `armour_variants.py` + `stack.py` mechanically to `chorus_C10`, `chorus_C12`, and `chorus_C13` without adapting their parts or shell geometry the way `chorus_C11` (`grown_body.py`) and `chorus_C14` (`'carapace' if grown else 'flesh'`) were adapted:

1. **Non-carapace organs, mounts, collars, and hull ends stay in the old muddy olive-grey / raw-pink `GROWN` palette (`tools/blender/kits/chorus/stack.py:184-198, 455-538`, Stage 5 bake):** In `_satin_scutes`, only `zone == 'carapace'` gets the warm dark-umber fibrous chitin palette; `flesh`, `flesh2`, `hide`, and `tissue` keep `grown_flesh()` olive-grey colour (`(.112, .085, .046)` + olive `MOTTLE` + pale `PAD` + red `VEIN_RED`) and only swap roughness. Worse, `zone == 'chitin'` bypasses the `bone` darkening block (`stack.py:520-532`) and stays pale ivory (`(.20, .155, .085)`), leaving bone-white tendril barb tips and pale flank-fold edges on `B16_23`.
2. **Hard straight shell cutoff seams at `span` boundaries (`tools/blender/kits/chorus/armour_variants.py:357-358`, Stage 4 parts/kit):** For every hull except `chorus_C11` and `chorus_C14`, polygons outside `span` skip the `carapace` assignment (`if not (c11 or carrier) and max(...) < .05: continue`), slicing a sharp collar line across the bow of `B16_23` (`x=9.6`), bow of `B19_11` (`x=2.15`), and both bow (`x=3.75`) and stern (`x=-2.35`) of `B20_11`.
3. **Dry bark / fuzzy fur shell with missing ridged armour rhythm (`tools/blender/kits/chorus/armour_variants.py:69-70, 290-314` and `tools/blender/kits/chorus/stack.py:465-516`, Stages 4 and 5):** `grown_scutes` zeroes `flank` on the dorsal crown (`sin(th) > 0.91`), `shift` displaces only along `Z`, and dense `body_keepouts` (`flank_fold`, dorsal glands/knolls/tendril knot, flank sacs) zero `clearance` across most of the hull. That erases transverse scute ridge rhythm and zeroes `scute_damp`, locking sunlit dorsal/upper-flank carapace at matte dry roughness (`0.66-0.88`). Combined with stretched longitudinal fibres (`stretch=(.07, 1, 1)`), `B16_23` reads as dry tree bark and `B19_11`/`B20_11` read as dry fuzzy felt/wood rather than wet satin chitin.
4. **Ventral tail veil white glare (`tools/blender/kits/chorus/stack.py:638-645` and `parts.py:929-976`, Stage 4/5):** Plain glTF factor material `chorus_light_membrane` (`Roughness 0.6`, no baked normal/roughness map) catches a blinding near-white specular band (max RGB `226-227`) across the cupped underside veils on `B19_11_b` and `B20_11_b`.

---

## Ship 1: `B16_23` (`chorus_C10`, Flagship) - Verdict: FIX FIRST

Evidence crop: `contrib/neon/reviews/look_3018_chorus_set_crop_1_B16_23.png` and `look_3018_chorus_set_crop_4_fleet_c170.png`.

### Shot-by-Shot Comparison Table (`B16_23` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B16_23` (Rollout) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (2) ridged armour, (3) grown mounts, (4) value | Continuous dark satin chitin across belly and all 6 grown flank sacs, clear curved scute lips. | Six smooth dark charcoal-olive spheres (`B1..B3`) hanging on pinched necks + three dark amber-striped belly spore glands (`G1..G3`) bolted onto dark brown bark body; separate grey flank fold strip. | **FAIL** |
| `d` (close detail) | (1) wet chitin vs bark, (2) ridge rhythm, (3) dorsal mount, (5) seams | Silky directional fibrous chitin with soft satin highlights, wet dark red-umber valleys, horn blades welded cleanly into chitin ridge. | Coarse splintered dry tree-bark furrows (`(150, 350)-(950, 720)`), zero transverse scutes; dorsal tendril crown sits on a dark grey-purple disc (`(765, 430)-(925, 520)`) with bone-white barb tips (`max 223, 206, 181`); bright blue-white specular/seam kink under flank fold (`(990, 615)-(1185, 705)`, `max 205, 209, 218`). | **FAIL** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) bow mouths, (5) seams | Seamless satin chitin bow dome rolling directly into ringed twin mouths with deep recessed dim amber throats. | Bark body terminates abruptly at a pale greenish-grey/pink-red wormy head collar (`(450, 560)-(760, 760)`); bow mouths show bright flat yellow-orange glow planes (`(370, 810)-(560, 910)`); white seam kink under flank fold (`(1015, 520)-(1130, 615)`). | **FAIL** |
| `s` (side profile) | (2) ridge rhythm, (3) mounts/siphons, (4) value, (5) seams | Unified dark satin silhouette with smooth organic flank-sac swells and continuous scute rhythm. | Pale olive-grey ribbon strip (`flank_fold`) cuts straight across side with 37 bright-white seam pixels (`(1080, 505)-(1185, 550)`, `max 255, 252, 255`); smooth dark grey spheres hang below; dark bolted-on square siphon patches (`(490, 610)-(555, 650)`). | **FAIL** |
| `t` (top plan) | (1) wet chitin, (2) ridge rhythm, (4) colour/value, (5) seams | Rich warm dark-umber (`mean 112.1, 77.1, 54.6`, lum `85.0`) with deep wet troughs and clear aft-swept scute ribs. | Flat dry driftwood/bark log with longitudinal grooves and zero transverse scutes (`(420, 330)-(1480, 680)`); razor-straight collar seam at bow (`(415, 360)-(470, 650)`); pale grey wavy flank edges along both sides. | **FAIL** |
| `u` (underside plan) | (3) weapons and mounts grown from hull | (No `u` in ref; judged against `B21_11_b` grown sacs) | Six uncapped dark olive-grey spheres with hard rectangular birth-slit slots (`(635, 365)-(1230, 705)`), three centreline pipe-like spore glands (`(650, 495)-(1285, 575)`), and a dark square bolted siphon patch (`(490, 370)-(550, 420)`). | **FAIL** |
| `hero_front` / `hero_rear` | (1)-(5) close hero inspection in game lighting | (Judged against `B21_11_d`/`q`/`s`) | Confirms dry pitted wood-bark grain across entire back, hard straight bow collar step (`hero_front (1545, 555)-(1710, 915)`), bone-white crown tips, pale grey flank ribbon with seam glint, grey spheres below, dark square aft siphon patch (`hero_rear (455, 595)-(535, 645)`). | **FAIL** |
| `chorus_battle` / `chorus_battle_near` | (4) colour/value fleet cohesion with `B21_11` | `B21_11` reads deep dark satin umber with unified mass. | `chorus_battle_near` (`(720, 356)-(1199, 503)`, `mean 116.4, 85.9, 65.0`, lum `92.7`) reads as a pale dry bark log with pale grey flank stripe, hanging grey balls, and pinkish bow mass, clashing with `B21_11`. | **FAIL** |
| `roll_B16_23__c26` | (1)-(5) game cam 26 inspection | (Judged against `B21_11` satin wet chitin) | Dorsal hull (`(640, 550)-(960, 850)`, `mean 119.7, 82.0, 58.6`) reads as dry splintered bark with zero scute rhythm; abrupt bow seam (`(350, 740)-(690, 960)`) into raw pink-red worms; pale olive-grey flank ribbon and spheres (`(900, 820)-(1040, 970)`, `mean 123.7, 100.2, 84.6`, 6,788 cold-olive px); white barb tips (`(720, 290)-(1150, 480)`). | **FAIL** |
| `roll_B16_23__c170` | (6) silhouette at battle camera 170 | Distinct Chorus cruiser silhouette. | Bio-titan silhouette (`(874, 463)-(1037, 630)`, 6,808 px) reads clearly as Chorus flagship at cam 170 (twin bow mouths, crown, sacs, tail tendrils), though bright flat amber mouth discs and bark stripes remain visible. | **PASS** |

### `B16_23` Problems List

1. **Dry bark/driftwood shell and missing ridged armour rhythm**
   - **Pictures & pixel boxes:** `roll_B16_23__c26.png` `(520, 260)-(1150, 880)`; `B16_23_d.jpg` `(150, 350)-(950, 720)`; `B16_23_t.jpg` `(420, 330)-(1480, 680)`; `look_3018_chorus_set_crop_1_B16_23.png` panels 2-3.
   - **Likely cause:** `tools/blender/build_sheets/ships/chorus_C10.py:82, 270` (`flesh_relief` longitudinal furrows left active under shell) + `tools/blender/kits/chorus/armour_variants.py:69-70, 290-314` (`flank` fades to 0 on flat dorsal back, `keep=('flank_fold', ...)` blocks flanks, zeroing both transverse scute ridges and `scute_damp` wetness, Stage 4) + `tools/blender/kits/chorus/stack.py:467-516` (longitudinal fibres + dry roughness floor `0.66-0.88`, Stage 5).
2. **Hard straight bow collar seam and raw pink/olive head mismatch**
   - **Pictures & pixel boxes:** `roll_B16_23__c26.png` `(350, 740)-(690, 960)` and `(420, 840)-(640, 1020)`; `B16_23_hero_front.jpg` `(1545, 555)-(1710, 915)`; `B16_23_t.jpg` `(415, 360)-(470, 650)`; `look_3018_chorus_set_crop_1_B16_23.png` panel 3.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:357-358` (stops `carapace` at `span=(9.6, -8.6)`, Stage 4) + `tools/blender/build_sheets/ships/chorus_C10.py:395` (`head_folds` assigned `flesh`/`flesh2` instead of `carapace`, Stage 4) + `tools/blender/kits/chorus/stack.py:186-190, 533-537` (leaves non-carapace zones in old olive/red `grown_flesh`, Stage 5).
3. **Uncapped dark olive-grey brood sacs, bolted belly spore glands, and dark square siphon patches**
   - **Pictures & pixel boxes:** `B16_23_u.jpg` `(635, 365)-(1230, 705)` (brood sacs), `(650, 495)-(1285, 575)` (spore glands), `(490, 370)-(550, 420)` (siphon); `B16_23_s.jpg` `(490, 610)-(555, 650)`; `roll_B16_23__c26.png` `(890, 720)-(1040, 970)`; `look_3018_chorus_set_crop_1_B16_23.png` panels 3-4.
   - **Likely cause:** `tools/blender/build_sheets/ships/chorus_C10.py:310-337, 465` (no `grow_sac_chitin` / `carapace` transition on brood sacs `B1..B3`, spore glands `G1..G3`, or siphons `Q1..Q2`, Stage 4) + `tools/blender/kits/chorus/parts.py:1029, 1065` (`flesh` zone, Stage 4) + `stack.py:533-537` (Stage 5).
4. **Dorsal tendril crown bolted disc mount and bone-white barb tips**
   - **Pictures & pixel boxes:** `B16_23_d.jpg` `(765, 430)-(925, 520)` (dark disc) and `(630, 410)-(1140, 600)` (white barb tips, `max 223, 206, 181`); `roll_B16_23__c26.png` `(720, 290)-(1150, 480)`; `look_3018_chorus_set_crop_1_B16_23.png` panel 2.
   - **Likely cause:** `tools/blender/kits/chorus/parts.py:725` (`barb*` uses zone `'chitin'`, Stage 4) + `tools/blender/kits/chorus/stack.py:197, 520-532` (`_satin_scutes` darkens `'bone'` but skips `'chitin'`, leaving pale ivory `(.20, .155, .085)`, Stage 5) + `chorus_C10.py:307` (`T1_mount_flesh` disc left in `flesh`, Stage 4).
5. **Pale grey-ivory lateral flank fold ribbon with bright specular/seam glitches**
   - **Pictures & pixel boxes:** `B16_23_d.jpg` `(990, 615)-(1185, 705)` (`max 205, 209, 218`); `B16_23_q.jpg` `(1015, 520)-(1130, 615)`; `B16_23_s.jpg` `(1080, 505)-(1185, 550)` (37 bright-white px up to `255, 252, 255`); `roll_B16_23__c26.png` `(850, 320)-(1220, 930)`.
   - **Likely cause:** `tools/blender/build_sheets/ships/chorus_C10.py:375-376` (`flank_fold` in `flesh2` and `flank_fold_edge` in pale `'chitin'` intersecting the hull at a sharp crease, Stage 4) + `stack.py:520-537` (Stage 5).
6. **Flat bright yellow-orange bow mouth glow**
   - **Pictures & pixel boxes:** `B16_23_q.jpg` `(370, 810)-(560, 910)`; `roll_B16_23__c170.png` `(874, 575)-(932, 625)`.
   - **Likely cause:** `tools/blender/build_sheets/ships/chorus_C10.py:229` (`M1`/`M2` broad exposed gland faces) + `tools/blender/kits/chorus/stack.py:631-632` (`maw_amber` emissive factor `0.72` on wide open throat plane, Stage 5).

---

## Ship 2: `B19_11` (`chorus_C12`, Frigate) - Verdict: FIX FIRST

Evidence crop: `contrib/neon/reviews/look_3018_chorus_set_crop_2_B19_11.png` and `look_3018_chorus_set_crop_4_fleet_c170.png`.

### Shot-by-Shot Comparison Table (`B19_11` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B19_11` (Rollout) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (3) grown mounts, (5) seams/glare | Deep wet satin umber shell, organically grown flank sacs, clean stern filaments. | Smooth matte dark purple-grey hanging sacs (`(710, 710)-(1175, 880)`); dark charcoal turret rings around flank domes (`(920, 370)-(1060, 510)`); **huge stark white specular patch on lower tail veil** (`(1470, 525)-(1730, 740)`, 786 bright-white px, `max 227, 219, 216`); yellow-orange flat tendril end caps (`(800, 620)-(830, 650)`). | **FAIL** |
| `d` (close detail) | (1) wet chitin vs dry bark/felt, (2) ridge rhythm, (3) dorsal knot, (5) pinholes | Crisp satin fibrous chitin with wet dark creases and fused crest blades. | Dry fuzzy/hairy bark-like grain (`(0, 350)-(720, 950)`) with zero scute ridges; cold olive-grey dorsal tendril mound sits on top with a hard seam (`(590, 0)-(1550, 570)`); **open skybox pinholes inside dorsal knot** (`(1220, 345)-(1285, 395)`, 39 bright blue-white px `max 228, 232, 238`, and `(840, 385)-(895, 415)`). | **FAIL** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) bow gun & flank domes, (5) seams | Seamless chitin bow dome into twin ringed mouths; smooth grown flank sacs. | Smooth dry furry cone (`(610, 420)-(1120, 740)`) with zero scute rhythm; abrupt stepped reddish-grey bow sleeve (`(305, 665)-(685, 980)`) ringed with pale teeth; thick dark charcoal crinkled collars bolted around flank domes (`(830, 660)-(1190, 870)`). | **FAIL** |
| `s` (side profile) | (2) ridge rhythm, (3) flank domes & knot, (5) seams | Continuous undulating scutes and seamlessly blended flank sacs. | Straight bow cutoff seam (`(400, 450)-(465, 675)`); all three flank domes sit inside thick dark charcoal-grey rubber-like gasket collars (`(510, 540)-(865, 700)`, `(1115, 535)-(1265, 675)`); dark grey dorsal lump and hanging balls mismatch hull. | **FAIL** |
| `t` (top plan) | (1) wet chitin, (2) ridge rhythm, (4) value, (5) seams | Dark satin ridged back with curved overlapping scutes. | Unridged pale fuzzy tan cone (`(420, 350)-(900, 690)`) with sharp bow collar line (`(410, 400)-(470, 610)`) and mismatched dark olive-grey dorsal tendril knot (`(780, 310)-(1310, 720)`). | **FAIL** |
| `u` (underside plan) | (3) ventral sacs & flank dome collars | (Judged against `B21_11_b` grown sacs) | Only faint belly ridges (`(430, 500)-(1050, 750)`); thick dark charcoal crinkled rings around every flank dome (`(530, 260)-(1230, 770)`); smooth dark purple-brown hanging sacs (`(715, 430)-(1145, 760)`). | **FAIL** |
| `hero_front` / `hero_rear` | (1)-(5) close hero inspection in game lighting | (Judged against `B21_11` reference) | Confirms pale dry fuzzy hull, hard bow sleeve cutoff (`hero_front (1120, 520)-(1220, 635)`), grey-olive dorsal knot, dark flank dome rings, and pale ventral veil patch on `hero_rear (735, 520)-(835, 580)`. | **FAIL** |
| `chorus_battle` / `chorus_battle_near` | (4) colour/value fleet cohesion with `B21_11` | Deep dark satin umber hull. | `chorus_battle_near` (`(878, 388)-(1039, 462)`, `mean 118.3, 90.3, 70.2`, lum `96.4`) reads too pale/chalky tan with a grey-olive dorsal cap and dark red bow sleeve, breaking fleet unity with `B21_11`. | **FAIL** |
| `roll_B19_11__c26` | (1)-(5) game cam 26 inspection | Satin wet chitin with grown mounts. | Dry furry tan cone (`(860, 460)-(1000, 570)`) with zero scute ridges; hard bow collar seam (`(825, 550)-(900, 625)`) + pale teeth (`(765, 545)-(880, 675)`); olive-grey dorsal knot (`(900, 405)-(1030, 470)`, 1,214 cold-olive px) with visible white pinhole slit (`(950, 425)-(962, 445)`); bolted crinkled grey rings around flank domes (`(925, 535)-(1045, 635)`). | **FAIL** |
| `roll_B19_11__c170` | (6) silhouette at battle camera 170 | Distinct Chorus silhouette. | Compact frigate silhouette (`(934, 511)-(991, 566)`, 1,147 px) reads clearly as a Chorus prow-maw + draped-tendril + tail-veil frigate at cam 170. | **PASS** |

### `B19_11` Problems List

1. **Dry fuzzy/hairy hull shell with zero dorsal/flank ridged armour rhythm**
   - **Pictures & pixel boxes:** `B19_11_d.jpg` `(0, 350)-(720, 950)`; `B19_11_t.jpg` `(420, 350)-(900, 690)`; `roll_B19_11__c26.png` `(860, 460)-(1000, 570)`; `look_3018_chorus_set_crop_2_B19_11.png` panels 2 and 4.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:69-70, 222-230, 290-314` (`flank = 0` on crown, `Z`-only shift, small `s = 0.28` hull choked by `body_keepouts`, zeroing scute depth and `scute_damp`, Stage 4) + `tools/blender/kits/chorus/stack.py:465-516` (dry `0.66-0.88` roughness floor with no dorsal wetness, Stage 5).
2. **Hard stepped bow collar seam and raw reddish-grey prow sleeve**
   - **Pictures & pixel boxes:** `roll_B19_11__c26.png` `(765, 545)-(900, 675)`; `B19_11_t.jpg` `(410, 400)-(470, 610)`; `B19_11_q.jpg` `(305, 665)-(685, 980)`; `look_3018_chorus_set_crop_2_B19_11.png` panel 4.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:357-358` (stops `carapace` cleanly at `span=(2.15, -1.85)`, Stage 4) + `tools/blender/build_sheets/ships/chorus_C12.py:101-104` (`M1` prow knoll in `'tissue'`/`'flesh'` + pale `'bone'` hooks, Stage 4) + `stack.py:521-537` (Stage 5).
3. **Cold olive-grey dorsal tendril mound seam AND open skybox pinholes through the knot**
   - **Pictures & pixel boxes:** `B19_11_d.jpg` `(590, 0)-(1550, 570)` (mound seam), `(1220, 345)-(1285, 395)` (39 skybox-blue/white pinhole px, `max 228, 232, 238`), `(840, 385)-(895, 415)` (`max 195, 185, 186`); `roll_B19_11__c26.png` `(900, 405)-(1030, 470)` and pinhole slit `(950, 425)-(962, 445)`; `look_3018_chorus_set_crop_2_B19_11.png` panels 2-4.
   - **Likely cause:** `tools/blender/kits/chorus/parts.py:748-759` (`drape` root blob and `knot*` tubes sit in `flesh`/`flesh2` with open gaps between cords/root, Stage 4) + `chorus_C12.py:138-141` (Stage 4) + `stack.py:533-537` (Stage 5).
4. **Bolted-on dark charcoal crinkled rings around all 6 flank domes and uncapped purple-grey belly sacs**
   - **Pictures & pixel boxes:** `B19_11_s.jpg` `(510, 540)-(865, 700)`, `(1115, 535)-(1265, 675)`; `roll_B19_11__c26.png` `(925, 535)-(1045, 635)`; `B19_11_b.jpg` `(710, 710)-(1175, 880)`; `look_3018_chorus_set_crop_2_B19_11.png` panel 4.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:444-483` (`grow_sac_chitin` only paints `S*_mount_flesh` crown above `axial >= 0.28 * r`, leaving `parts.py:1067-1076` `rootf`/`root0..` collars in dark olive `flesh`/`flesh2`, Stage 4) + `chorus_C12.py:157-164` (`R1`/`R2` hanging sacs left uncapped, Stage 4).
5. **Stark white specular glare band on ventral tail veil**
   - **Pictures & pixel boxes:** `B19_11_b.jpg` `(1470, 525)-(1730, 740)` (786 bright-white px, `p95 183, 175, 168`, `max 227, 219, 216`); `look_3018_chorus_set_crop_2_B19_11.png` panel 5.
   - **Likely cause:** `tools/blender/kits/chorus/stack.py:638-645` (`glow_material('membrane')` exports a plain glTF factor with uniform `Roughness 0.6` and no baked texture, catching harsh white grazing glare on cupped `parts.py:929-976` `veil` sheets, Stage 5).

---

## Ship 3: `B20_11` (`chorus_C13`, Destroyer) - Verdict: FIX FIRST

Evidence crop: `contrib/neon/reviews/look_3018_chorus_set_crop_3_B20_11.png` and `look_3018_chorus_set_crop_4_fleet_c170.png`.

### Shot-by-Shot Comparison Table (`B20_11` vs `B21_11`)

| Shot | What to Check | `B21_11` (Reference) | `B20_11` (Rollout) | Verdict |
| --- | --- | --- | --- | --- |
| `b` (belly/underside) | (1) wet chitin, (3) grown mounts, (5) seams/glare | Continuous satin chitin across belly and flank sacs. | Thick dark grey-green collar bands ring every flank sac (`(540, 340)-(1240, 680)`); dark slate stern cap bolted onto tail (`(1255, 350)-(1420, 570)`); uncapped dark grey hanging sacs (`(680, 710)-(1220, 825)`); **stark white glare patch on ventral tail veil** (`(1535, 445)-(1740, 610)`, 103 bright-white px, `max 226, 215, 215`). | **FAIL** |
| `d` (close detail) | (1) wet chitin vs dry fur, (2) ridge rhythm, (3) dorsal glands, (5) black faces | Crisp directional satin chitin with wet dark crevices and welded horn spikes. | Dry fuzzy wood-grain hide with pale patchy mottling (`(520, 120)-(1480, 760)`), zero scute ridges; all three dorsal pods (`W2`, `W3`, `SB1`) sit as cold olive-grey hemispheres plugged into the brown hull (`(240, 260)-(620, 560)`, `(800, 0)-(1185, 240)`, `(1180, 0)-(1520, 230)`) with nail-like pale pins; **pitch-black untextured crater hole** (`(345, 325)-(465, 445)`, 4,794 px `< 5` RGB); pasted grey shoulder knoll (`(1350, 460)-(1570, 700)`). | **FAIL** |
| `q` (bow quarter) | (1) wet chitin, (2) ridges, (3) bow/dorsal/flank organs, (5) seams | Seamless chitin dome and flank sacs. | Unridged dry fuzzy tan hull; sharp circular bow seam into a pale olive-grey nose cap (`(390, 690)-(620, 920)`); cold olive-grey dorsal craters and spine bed; pale grey shoulder blobs (`(745, 650)-(880, 760)`); thick dark grey collar bands around flank sacs (`(910, 560)-(1290, 820)`). | **FAIL** |
| `s` (side profile) | (2) ridge rhythm, (3) flank sacs & knolls, (5) seams | Smooth unified dark satin flank. | Zero flank scutes; every flank sac sits behind a wide dark grey-green collar band (`(510, 520)-(1350, 800)`); smooth grey-olive shoulder knolls pasted on mid-flank (`(490, 490)-(590, 595)`, `(1070, 440)-(1215, 575)`); bolted grey bow siphon (`(385, 555)-(465, 630)`) and dark grey stern collar (`(1350, 450)-(1460, 630)`). | **FAIL** |
| `t` (top plan) | (1) wet chitin, (2) ridge rhythm, (4) value, (5) seams | Rich warm dark umber (`mean 112.1, 77.1, 54.6`) with rhythmic scute ribs. | Unridged pale fuzzy tan hull (`(350, 310)-(1350, 710)`); sharp cutoff seams at bow (`(330, 415)-(385, 600)`) and stern (`(1330, 405)-(1430, 610)`); three grey-green dorsal pods with pitch-black bores (`(590, 380)-(790, 560)`, `(920, 320)-(1110, 510)`). | **FAIL** |
| `u` (underside plan) | (3) flank sac collars & hanging sacs | (Judged against `B21_11_b` grown sacs) | Only weak belly ripples (`(400, 560)-(1050, 720)`); wide dark grey collar rings wrap every flank sac (`(510, 240)-(1370, 830)`); three smooth dark grey-brown hanging belly sacs (`(600, 450)-(1300, 730)`). | **FAIL** |
| `hero_front` / `hero_rear` | (1)-(5) close hero inspection in game lighting | (Judged against `B21_11` reference) | Confirms pale dry fuzzy hull, grey-green pasted shoulder knolls, bolted grey dorsal glands and bow cap, thick grey flank-sac bands, dark grey stern collar, and square aft siphon patch (`hero_rear (770, 570)-(840, 650)`). | **FAIL** |
| `chorus_battle` / `chorus_battle_near` | (4) colour/value fleet cohesion with `B21_11` | Rich dark satin umber. | `chorus_battle_near` (`(840, 376)-(1074, 469)`, `mean 123.1, 93.0, 71.0`, lum `99.5`) reads as the palest, flattest hull in the set, spotted with olive-grey knolls, grey dorsal pods, and grey sac bands that clash with `B21_11`. | **FAIL** |
| `roll_B20_11__c26` | (1)-(5) game cam 26 inspection | Satin wet chitin, grown mounts, clean seams. | Dry fuzzy tan body (`(820, 510)-(1000, 620)`) with zero scute ridges; pale olive-grey bow cap seam (`(705, 680)-(830, 800)`, `mean 104.7, 79.0, 58.6`, 1,101 cold-olive px), olive-grey shoulder knolls (`(875, 650)-(940, 710)`, `mean 138.7, 108.7, 81.2`, 1,244 cold-olive px), olive-grey dorsal glands/spine bed (`(845, 455)-(945, 555)`, `(895, 370)-(1045, 450)`) with pitch-black hole (`(868, 482)-(920, 522)`), thick grey flank-sac bands (`(950, 535)-(1130, 710)`), and dark stern cap seam (`(1035, 415)-(1090, 470)`). | **FAIL** |
| `roll_B20_11__c170` | (6) silhouette at battle camera 170 | Distinct Chorus silhouette. | Chunky bio-destroyer silhouette (`(928, 503)-(999, 572)`, 2,125 px) with dorsal spine vents, bulbous flank sacs, and tail veils reads clearly as Chorus at cam 170 (though grey knoll/bow spots remain faintly visible). | **PASS** |

### `B20_11` Problems List

1. **Dry fuzzy/hairy hull shell with zero dorsal/flank ridged armour rhythm and pale flat value**
   - **Pictures & pixel boxes:** `B20_11_d.jpg` `(520, 120)-(1480, 760)`; `B20_11_t.jpg` `(350, 310)-(1350, 710)`; `roll_B20_11__c26.png` `(790, 430)-(1080, 660)`; `chorus_battle_near.jpg` `(840, 376)-(1074, 469)` (lum `99.5`); `look_3018_chorus_set_crop_3_B20_11.png` panels 3-4.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:69-70, 290-314` (`flank = 0` on crown, `Z`-only shift, dense `body_keepouts` around glands/knolls/sacs zeroing scute depth and `scute_damp`, Stage 4) + `tools/blender/kits/chorus/stack.py:465-516` (dry roughness floor `0.66-0.88`, Stage 5).
2. **Cold olive-grey pasted dorsal spine glands (`W1..W3`), spine bed (`SB1`), and 6 shoulder knolls (`knolls_flesh`)**
   - **Pictures & pixel boxes:** `B20_11_d.jpg` `(240, 260)-(620, 560)`, `(800, 0)-(1185, 240)`, `(1180, 0)-(1520, 230)`, `(1350, 460)-(1570, 700)`; `roll_B20_11__c26.png` `(705, 680)-(830, 800)`, `(845, 455)-(945, 555)`, `(895, 370)-(1045, 450)`, `(875, 650)-(940, 710)` (`mean 138.7, 108.7, 81.2`); `look_3018_chorus_set_crop_3_B20_11.png` panels 2-4.
   - **Likely cause:** `tools/blender/build_sheets/ships/chorus_C13.py:110-134` (`W1..W3`, `SB1`, and `knolls` all stay in `flesh`/`flesh2` rather than `carapace` as `chorus_C14.py` did, Stage 4) + `tools/blender/kits/chorus/parts.py:441, 661, 688` (Stage 4) + `stack.py:186-190, 533-537` (Stage 5).
3. **Pitch-black untextured crater cavities inside dorsal spine glands (`W2`, `W3`)**
   - **Pictures & pixel boxes:** `B20_11_d.jpg` `(345, 325)-(465, 445)` (4,794 px `< 5` RGB, `0,0,0` floor); `B20_11_t.jpg` `(590, 380)-(790, 560)`, `(920, 320)-(1110, 510)`; `roll_B20_11__c26.png` `(868, 482)-(920, 522)`; `look_3018_chorus_set_crop_3_B20_11.png` panel 2.
   - **Likely cause:** `tools/blender/kits/chorus/parts.py:458` (`crater` uses zone `'pit'`, Stage 4) + `tools/blender/kits/chorus/stack.py:194, 457` (`_satin_scutes` returns early on `'pit'`, leaving near-zero albedo `(.004, .002, .001)` with zero inner detail, Stage 5).
4. **Hard bow (`x=3.75`) and stern (`x=-2.35`) cutoff seams, bolted grey flank-sac collar bands, and uncapped hanging belly sacs**
   - **Pictures & pixel boxes:** `roll_B20_11__c26.png` `(745, 675)-(835, 775)` (bow seam), `(1035, 415)-(1090, 470)` (stern seam), `(950, 535)-(1130, 710)` (flank-sac collar bands); `B20_11_s.jpg` `(510, 520)-(1350, 800)`, `(1350, 450)-(1460, 630)`; `B20_11_u.jpg` `(510, 240)-(1370, 830)`; `look_3018_chorus_set_crop_3_B20_11.png` panels 4-5.
   - **Likely cause:** `tools/blender/kits/chorus/armour_variants.py:357-358` (stops `carapace` at `span=(3.75, -2.35)`, Stage 4) + `armour_variants.py:469` (`grow_sac_chitin` skips `rootf`/`root0..` collars below `axial < 0.28 * r`, Stage 4) + `chorus_C13.py:149-157` (`H1..H3` left uncapped, Stage 4).
5. **Stark white specular glare patch on ventral tail veil**
   - **Pictures & pixel boxes:** `B20_11_b.jpg` `(1535, 445)-(1740, 610)` (103 bright-white px, `max 226, 215, 215`); `look_3018_chorus_set_crop_3_B20_11.png` panel 5.
   - **Likely cause:** `tools/blender/kits/chorus/stack.py:638-645` (`glow_material('membrane')` plain glTF factor on cupped `parts.py:929-976` `veil` sheets, Stage 5).

---

## Ryan's bar

### All visuals
1. FAIL: None of the three rollout hulls matches `B21_11`'s cinematic satin wet-chitin finish; `B16_23` reads as dry splintered tree bark and `B19_11`/`B20_11` read as dry fuzzy felt dotted with olive-grey clay blobs (R523).
4. PASS: No empty looking husks; all three ships retain authored geometry and interiors from the Chorus sheets (R209).
5. PASS: No split-death captures are in this rest-only rollout set; rest hulls keep their authored break structure cleanly (R186).
7. FAIL: None of the three ships reads as one cohesive grown model; sharp bow/stern `span` collar seams, olive-grey pasted organs/knolls/flank-sac collars, dark square siphon patches, and pale ivory flank/barb strips visibly break each hull into mismatched bolted-on pieces (R558).
12. PASS: Scale and class silhouettes (`B16_23` flagship, `B19_11` frigate, `B20_11` destroyer) read cleanly at battle camera cam 170 (R247).
14. FAIL: Zoomed cam 26 and `d`/`b` inspection fails on all three ships (dry bark/fur shell, missing ridged armour, hard collar seams, `B19_11` dorsal knot skybox pinholes, `B16_23` flank-fold seam glare and white barb tips, `B20_11` pitch-black gland craters, `B19_11`/`B20_11` white ventral tail-veil glare) (R509).

### Ships
8. FAIL: Cut-in ridged armour plates do not carry across `B16_23`, `B19_11`, or `B20_11`, and the `carapace` shell stops abruptly at straight bow/stern `span` cutoffs instead of flowing into fine detail across every organ and mount (R549).
9. PASS: All three hulls remain unmistakably unique organic Chorus warships distinct from every metal/glass faction (R151).
10. PASS: None of the three hulls reads as a naval ship (R185).
11. FAIL: While hard-point counts match game slots, weapons and mounts do not read as grown from the hull (`B16_23` dark grey brood spheres, belly spore pipes, and bolted crown disc; `B19_11` stepped bow sleeve, olive-grey tendril lump, and dark charcoal flank-dome collars; `B20_11` olive-grey gland domes, pasted shoulder knolls, and thick grey flank-sac rings) (R241).

### Effects
n/a

### Sound and screens
n/a

## Note for the Board

All three rollout ships (`B16_23`, `B19_11`, `B20_11`) are **FIX FIRST** and should not be installed yet.
The core gap is shared across all three: `B21_11` and `B22_11` look cohesive because their organs, collars, and bow/flank transitions were explicitly brought into the warm-umber satin `carapace` shell (`grown_body.py` on `C11`, `'carapace' if grown` on `C14`), whereas `C10`, `C12`, and `C13` still drop every non-loft organ and every hull end outside `span` back into the old muddy olive-grey/raw-red `grown_flesh` palette (plus pale ivory `'chitin'` on `B16_23` barbs and flank-fold edges), while `armour_variants.py` zeroes both transverse scute depth and `scute_damp` wetness across their sunlit dorsal backs. Fixing those four shared kit/sheet causes (`armour_variants.py` span cutoff + dorsal scute/damp relief, `stack.py` harmonizing `flesh`/`flesh2`/`tissue`/`chitin` + `pit` + `membrane` veil glare under `C1+A3b`, and per-sheet organ/collar blending in `chorus_C10/C12/C13.py` plus closing `B19_11`'s dorsal knot gap) will bring all three into one cohesive satin Chorus fleet with `B21_11`.
