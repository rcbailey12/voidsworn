# Neon Look Review: Issue #1423 Run 17 E15 Gatehouse Painted Pilot (PR #2978, 95bdfebe)

Verdict: FIX FIRST
Model: gemini-4-neon

## Scope and Capture Basis

- **Item:** Issue #1423 run 17 (`d_totality`, E15 Eclipse Totality Gatehouse painted pilot, not installed), PR #2978 (`codex/issue-1423`) head `95bdfebee737e2235df2b768f4a28ae4053a142b` vs run 16 `9f51c45e` and installed Zenith `D21_23`.
- **Relay:** `rcbailey12/voidsworn-relay-2`, branch `pc-out-1423r17` (`a48f1fc3e75526f8fcab2e412deb29af17f40bba`). Note: `pilot_20261207_r17_95bdfebe` failed preflight and `pilot_20261208_r17b_95bdfebe` failed look bench; `pilot_20261208_r17c_95bdfebe` (`PILOTS1423R8 PASS`) holds the complete frames, crops, `r16_vs_r17` pairs, and stage logs for `95bdfebe`.
- **Inspected at native size:** `frames/e1423_E15__c26.png` (`1920x1178`), `frames/e1423_E15__c170.png` (`1920x1178`), `frames/z1423_D21_23__c26.png`, `frames/z1423_D21_23__c170.png`, `crops/E15_c26_crop.png` (`1400x800`, offset `260,140`), `crops/E15_c170_crop.png` (`800x500`, offset `560,290`), `crops/E15_concept_D21_23_c26.png`, `crops/E15_concept_D21_23_c170.png`, `r16_vs_r17/e1423_E15__c26_r16_vs_r17.png`, `r16_vs_r17/e1423_E15__c170_r16_vs_r17.png`, `r16_vs_r17/e1423_E15__c26_hoop_crown_fullsize_r16_vs_r17.png`, plus `crops/detail_floor.json`, `ship_E15/audit.json`, `ship_E15/density.json`, and `ship_E15/log_standing_lights.txt`.
- **Reference images named by issue #1423, #3162, and PR #2978:**
  - Picked concept (Ryan Dec 5): `docs/shots/issue-1423-codex/E15-E_full.png` (TOP, SIDE, THREE-QUARTER).
  - Approved Eclipse trims (Ryan Dec 5, #2916): `origin/codex/issue-2916:docs/shots/issue-2916-codex/FS-deathless-after-full.jpg`.
  - Installed Eclipse benchmark: Zenith `D21_23` (`frames/z1423_D21_23__c26.png`, `frames/z1423_D21_23__c170.png`, `crops/E15_concept_D21_23_c26.png`).
  - Prior approved pilot pass: E15 run 16 `9f51c45e` (`r16_vs_r17/e1423_E15__c26_r16_vs_r17.png`, `_c170_r16_vs_r17.png`).
- **Saved native-size crops (reference beside capture):** `look_1423r17_95bdfebe_crop_1.png` (bow & mandibles), `look_1423r17_95bdfebe_crop_2.png` (turret bases, midship plate edges, Archive pod, ports), `look_1423r17_95bdfebe_crop_3.png` (cam 170 battle distance + stern plate edges).

Run 17 makes major geometric strides over run 16 (real mandible breaks and capacitor covers, canted stepped hoop plates, Archive pod and slit, spine collars, dark bells, and no more chalk-pink wireframe seams), **but it cannot ship as-is**. Two run 16 keepers regressed badly (`shade2` leopard camo across the hull, and the cam 170 bright grey hoop crown cap and white mandible bevel dashes returning alongside a blinding cam 26 crown specular bar), the guard hoop ports read as a dashed white road line instead of #2916 violet ports, and under the Dec 8 added rules the Archive pod and hoop/turret edges still read as disjointed/unfaired against `E15-E_full.png`.

---

## RULEBOOK 6.9a and Dec 8 Added Ship Rules

- **RULEBOOK 6.9a (authored effects, no plain code shapes):** **PASS (no PR FX).** PR #2978 changes ship geometry and paint only (`deathless_E15.py`, `deathless_E15.json`, `eclipse/stack.py`). The intact `look_bench` stills show only the shared idle engine exhaust ribbons (`godot/fx/fx_ship.gd` + `fx_shaders.gd` `RIBBON` sampling authored `kit_flow`), matching installed Zenith `D21_23`.
- **Dec 8 Added Rule A (no turret or gun mount on a vent, grate, or louvre field):** **PASS.** Every gun mount (`TP` `(775, 435)-(845, 495)`, `TS` `(845, 472)-(905, 535)`, `G1` `(1080, 495)-(1145, 565)`, bow fixed `AP`/`AS` `(1270, 525)-(1475, 650)`) sits on solid armor or solid bearing cylinders. The lone louvered vent (`Heat_sink`, `(785, 595)-(812, 610)`) sits low on the aft spine flank, clear of all turrets.
- **Dec 8 Added Rule B (no bow or edge with stacked, overlapping, or jutting plate boxes):** **FAIL (on midship/crown edges; bow blades PASS).** The bow mandibles (`(1150, 495)-(1500, 665)`) are continuous lofted skins with zero stacked or jutting bow plate boxes. However, on the hoop crown edge `Turret blister P` (`(782, 472)-(838, 492)`) juts as an unfaired sharp-edged pancake cylinder whose aft lip (`(792, 483)-(799, 489)`) overhangs the curved hoop above a seam break, and on the lower spine edge `Archive_baffle` (`(835, 610)-(862, 636)`) juts past the belly silhouette instead of sitting flush inside a hull pocket.
- **Dec 8 Added Rule C (no armour plate or plate course stopping short before meeting the next part flush):** **FAIL.** `Archive pod` (`(728, 540)-(912, 615)`) stops short mid-bay at `s = 15.2` (leaving a bare orphan strip before `Spine collar 1` at `s = 16.4`), terminates halfway down the spine flank (`a0..a1 = 0..0.5`, `(735, 606)-(885, 622)`) leaving an exposed lower ledge above `Archive_baffle`/`Heat_sink`, and tapers into a glare bump under the hoop (`(860, 570)-(895, 602)`). The guard hoop's `HOOP_CHANNEL` cuts straight under `TS`'s bare cylinder (`(855, 514)-(892, 530)`), and the 4 `E15_hoop_port` dashes (`(885, 535)-(985, 605)`) stop arbitrarily mid-panel without meeting the canted hoop breaks. In addition, the sharp contrast between smooth `violet` plates and black-camo `shade2` plates makes the hull plating read as disjointed patches rather than one cohesive system.

## Ryan's bar

### All visuals
1. FAIL: Heavy black-on-purple camo blotches on `shade2` plates and bright white specular slashes on the hoop crown break the realistic and cinematic bar (R523).
4. PASS: No empty husks; `AUTHORED_INTERIORS failures=0` (`40,407` interior tris) and `DEATH_SEAM failures=0` (R209).
5. PASS: Intact idle `look_bench` stills only (no combat hit or explosion frames in this hull pilot); death-seam breakup verification passes (`DEATH_SEAM failures=0`, 13 pieces, `28,300` interior tris; live hit/explosion feel judged on battle captures) (R186).
7. FAIL: `brush: 4.2` + `trace: 1.4` splashes heavy procedural camo over `shade2` to clear the albedo floor, while `Turret blister P`, `Archive pod`, `Archive_baffle`, and bare `aftP/S` pipe trusses feel disjointed rather than faired as one cohesive model (R558).
12. PASS: Ship proportions, collars, covers, and breaks read at battleship scale beside Zenith `D21_23` (R247).
14. FAIL: Cam 26 zoom exposes glaring leopard-spot noise on every `shade2` plate, a pure-white specular bar on the crown, an overhanging pancake disc under `TP`, and a blurry glare smudge at the Archive pod taper (R509).

### Ships
8. FAIL: Cut seams are good, but `density.json` flags 7 part types (`strut`, `gun`, `spinal`, `engine`, `corewin`, `vent`, `thruster`) below the noise-inflated hull (`0.30` paint detail share; r16 had 0 flags), and `Archive pod` / `E15_hoop_port` edges stop short mid-bay / mid-panel (R549).
9. PASS: Monolithic canted-hoop silhouette and violet-obsidian palette sit cleanly in the Eclipse family beside Zenith `D21_23` (R151).
10. PASS: Reads as a monolithic space warship, not a naval ship (R185).
11. PASS: All 5 guns match game weapons (`audit.json` 0 guns into ship, `export_check` PASS) (R241).

### Effects
n/a

### Sound and screens
n/a

## Reference Image Mapping (Turret Bases, Bow, and Plate Edges)

All cam 26 capture boxes below are in full `1920x1178` `frames/e1423_E15__c26.png` coordinates (subtract `260, 140` for `crops/E15_c26_crop.png`). Reference crops sit directly beside the native cam 26 captures in `look_1423r17_95bdfebe_crop_1.png` to `_crop_3.png`.

| Feature | Reference Crop (Beside Capture) | Capture Crop & Pixel Box (`e1423_E15__c26.png`) | Dec 8 Rule Check | Where Run 17 Departs from Reference |
| --- | --- | --- | --- | --- |
| **Turret base `TP` (port hoop gun)** | `crop_2.png` top-left & top-mid: `E15-E_full.png` 3/4 & Side (flipped) | `crop_2.png` bottom-right: `(775, 435)-(845, 495)`, blister `(782, 472)-(838, 492)` | Rule A PASS (solid armor); **Rule B FAIL** (jutting overhanging disc lip `(792, 483)-(799, 489)`) | Concept shows a recessed sculpted teardrop barbette flowing smoothly into the hoop. Run 17 uses a thin flat pancake cylinder (`Turret blister P`) with an overhanging left lip straddling a hoop break and a pure-white specular right rim (`L = 221.7`). |
| **Turret base `TS` (stbd hoop gun)** | `crop_2.png` top-left & top-mid: `E15-E_full.png` 3/4 & Side (flipped) | `crop_2.png` bottom-right: `(845, 472)-(905, 535)`, base `(855, 514)-(892, 530)` | Rule A PASS (solid armor); **Rule C FAIL** (`HOOP_CHANNEL` cuts straight into/under base) | Concept has matching symmetric teardrop barbettes on both hoop guns. Run 17 omits `TS`'s blister completely (`Faired bearing S` bare drum) and runs the recessed middle channel groove directly into its base. |
| **Turret base `G1` (forward spine spire)** | `crop_2.png` top-mid: `E15-E_full.png` Side (flipped) | `crop_2.png` bottom-right: `(1080, 495)-(1145, 565)`, blister `(1082, 520)-(1132, 558)` | Rule A PASS (solid deck); Rule B/C PASS (seated flush) | Closer to concept's dorsal boss, but `Spire blister` is a wider flat circular washer disc cutting across the crest etch line rather than the concept's compact dome, with a bright rim glint at `(1089, 527)-(1101, 531)`. |
| **Bow mandibles & `AP`/`AS` emitters** | `crop_1.png` left: `E15-E_full.png` 3/4 bow (flipped) | `crop_1.png` right: bow `(1150, 495)-(1500, 665)`, covers `(1235, 588)-(1305, 622)`, jaw throat `(1310, 622)-(1465, 652)` | Rule A PASS; Rule B PASS (continuous lofted skins, zero stacked bow plate boxes); Rule C PASS on cut wraps | Concept has smooth unbroken anodized curved blades and clearly visible circular `AP`/`AS` muzzles in the open jaw throats. Run 17's 3 hard transverse seam breaks + 2 rectangular covers read blockier, the jaw throats are nearly black with no readable lens ring, and `shade2` leopard camo destroys the smooth gradient. |
| **Midship plate edges: Archive pod & belly fittings** | `crop_2.png` top-mid: `E15-E_full.png` Side (flipped) | `crop_2.png` bottom-right: pod `(728, 540)-(912, 615)`, lower ledge `(735, 606)-(885, 622)`, taper spot `(860, 570)-(895, 602)`, `Archive_baffle` `(835, 610)-(862, 636)` | **Rule B FAIL** (`Archive_baffle` juts off lower edge); **Rule C FAIL** (`Archive pod` stops short mid-bay and mid-flank) | Concept's Archive pod is a smooth pill fairing integrated seamlessly into the aft arch with a saturated violet-white slit. Run 17's pod stops short at `s = 15.2` (orphan gap before `Spine collar 1`), ends abruptly halfway down the flank, throws a pale glare smudge at the hoop crossing, and leaves `Archive_baffle` jutting past the belly. |
| **Guard hoop band, ports & aft roots** | `crop_2.png` top-mid & top-right: `E15-E_full.png` Side + `#2916 FS-deathless-after-full.jpg` | `crop_2.png` bottom-right: ports `(885, 535)-(985, 605)`, crown channel `(810, 505)-(860, 525)`, aft truss `(728, 500)-(778, 568)` | **Rule C FAIL** (unframed ports stop mid-panel in open channel; bare truss root) | Concept has continuous sculpted armored hoop roots fairing into the spine (no open pipe truss `aftP/S`), and `#2916 FS-deathless` uses compact deeply saturated violet port dots in dark bezels. Run 17 has a dashed white highway-stripe groove, an open pipe truss, and `shade2` camo on alternating plates. |
| **Stern plate edges: drive collar, nacelles, bells** | `crop_3.png` bottom-left: `E15-E_full.png` 3/4 stern (flipped) | `crop_3.png` bottom-right: collar `(530, 498)-(665, 650)`, nacelles `(440, 505)-(625, 645)`, bells `(415, 505)-(480, 640)` | Rule B/C PASS (closed flush ring, continuous proud nacelle slabs, flush `Spine collar 1`) | Strong match to concept: dark obsidian bells let the crisp eclipse exit rings pop, chalk wireframe is gone, and plates meet flush. Only the `shade2` camo on the aft spine bay (`(670, 550)-(735, 625)`) and collar `shade2` panels breaks cohesion. |

---

## Problems (Ordered by Severity)

### 1. FIX FIRST (Blocker, run 16 "no camo" regression + Board speckle flag): Heavy black-and-purple leopard camo across every `shade2` panel
- **Camera / Frame:** Cam 26 (`e1423_E15__c26.png`, `E15_c26_crop.png`) and cam 170 (`e1423_E15__c170.png`, `E15_c170_crop.png`).
- **Pixel boxes (1920x1178 full frame; subtract `260, 140` for `E15_c26_crop.png`):**
  - Lower mandible middle `shade2` bay: `(1310, 585)-(1415, 635)` (measurement box `(1325, 595)-(1395, 622)`).
  - Upper mandible `shade2` bay and cheeks: `(1160, 505)-(1415, 565)`.
  - Forward spine `shade2` flank: `(1020, 550)-(1145, 600)`.
  - Aft spine and Archive pod `shade2` flanks: `(680, 540)-(880, 620)`.
  - Guard hoop `shade2` flank panel: `(885, 535)-(990, 610)` and shadowed crown grain `(745, 462)-(835, 495)`.
- **Crops:** `look_1423r17_95bdfebe_crop_1.png`, `look_1423r17_95bdfebe_crop_2.png`.
- **What is wrong:** Every `shade2` plate on the hull is covered in coarse, high-contrast black-and-purple mottling (8 to 15 screen pixels per blob at cam 26) that reads as camouflage fabric or dirty granite, directly contrasting with the clean smooth satin `violet` plates right beside them. On the lower mandible middle bay `(1325, 595)-(1395, 622)`, near-black pixels (`L < 15`) jumped 47x from `0.2%` in r16 to `9.4%` in r17, vertical pixel gradient `dy` more than doubled (`4.58` to `9.50`), and high-frequency standard deviation rose from `8.45` to `11.87`. Right next door on the `violet` cover bay `(1245, 600)-(1295, 622)`, where `brush` was cut to `1.0`, the surface is clean satin (`dx = 2.19`, `hf_std = 6.62`). The noise blast also maxed out `density.json` hull `paint_detail_share` at `0.30` and triggered 7 part `paint_flags` (up from 0 in r16).
- **Likely cause:** `tools/recipe/ships/deathless_E15.json` (`eclipse_finish`: `grain_around: 600`, `grain_along: 120`, `brush: 4.2`, `trace: 1.4`, `trace_band: [0.56, 0.7]`, `peen: [900, 0.5, 0.05]`, with `zone_finish.violet.brush: 1.0` only), evaluated in `tools/blender/kits/eclipse/stack.py:frame_finish()`. Because `brush` multiplies `[-0.5, +0.5]` by `4.2`, dark noise troughs evaluate to `1 - 2.1 = 0.0` (pure black) and bright peaks to `3.1x`, while `trace: 1.4` feeds `FRAME_COAT_LAYERS['seam_dark'] = 0.95` to punch extra black blotches from the same stretched Perlin noise. Since `ps_frame` is in ship lengths, `600 x 120` creates macro blobs instead of microscopic brushing.
- **Fix:** Drop `brush` to `0.4` to `0.8` and `trace` to `0.15` to `0.25` across all zones (including `shade2`, `shade`, and `gunv`) and soften `peen` tone (`<= 0.18`) so `shade2` reads as smooth anodized metal like `violet` and `E15-E_full.png`. See Speckle Judgement below for the `detail_check.py` albedo floor path.

### 2. FIX FIRST (Blocker, run 16 cam 170 regression): Bright grey hoop crown cap, white mandible bevel dashes, cam 26 white crown specular slash, and Archive pod taper glare spot
- **Camera / Frame:** Cam 170 (`e1423_E15__c170.png`, `E15_c170_crop.png`) and cam 26 (`e1423_E15__c26.png`, `E15_c26_crop.png`).
- **Pixel boxes (1920x1178 full frame; subtract `560, 290` for `E15_c170_crop.png` and `260, 140` for `E15_c26_crop.png`):**
  - Cam 170 guard hoop crown: `(925, 526)-(972, 545)` (crop `(365, 236)-(412, 255)`).
  - Cam 170 bow mandible bevels: `(990, 530)-(1025, 560)` (crop `(430, 240)-(465, 270)`).
  - Cam 26 hoop crown middle channel and `Turret blister P` rim: `(760, 465)-(860, 520)` (channel bar `(810, 505)-(860, 525)`, blister lip `(795, 476)-(835, 490)`).
  - Cam 26 and cam 170 Archive pod forward taper glare smudge: cam 26 `(860, 570)-(895, 602)`, cam 170 `(945, 544)-(955, 552)`.
- **Crops:** `look_1423r17_95bdfebe_crop_2.png`, `look_1423r17_95bdfebe_crop_3.png`.
- **What is wrong:** Both cam 170 specular bugs that run 16 fixed have returned:
  - **Cam 170 crown cap:** Run 16 held `max L = 120.7` (`2` px `>= 110`, `0` px `>= 140`). Run 17 blows back out into a bright cool-grey cap (`RGB 150..162, 158..169, 170..181`, `L = 145.6..168.4`, **`31` px `>= 110`**, **`10` px `>= 145`**).
  - **Cam 170 mandible bevels:** Run 16 held `0` px `>= 110` (`max L = 98.5`). Run 17 shows bright cool-white dashes along the upper mandible ridge (`RGB 129..145, 135..150, 151..170`, `L = 120.6..149.8`, **`10` px `>= 110`**).
  - **Cam 26 crown slash and blister rim:** A blinding pure-white specular bar runs along the hoop middle channel beside `TS` (`RGB 213..218, 217..222, 225..229`, `L = 216..222`, `69` px `>= 160` vs `0` in r16) and a pure-white specular crescent sits on `Turret blister P`'s bevel (`L = 221.7`).
  - **Archive pod forward taper smudge:** Right where the Archive pod meets the guard hoop aft edge, a fuzzy pale glare spot (`RGB 183, 166, 205`, `L = 172.4` at cam 26) reads as a bright grey-white dot at cam 170 (`L = 120.8`) and looks like an unintended smudge or floating light leak.
- **Likely cause:** Even though `extras.coat = 0.0` remains active in `godot/render/look.gd:_pbr_channels()`, `tools/recipe/ships/deathless_E15.json` dropped `violet` roughness to `0.28` (`metal 0.42`), `shade2` roughness to `0.30` (`metal 0.32`), `layers.coat_roughness` from `0.15` to `0.06`, and `layers.bare_roughness` from `0.45` to `0.28` (applied after `rough_floor` in `tools/blender/kits/shared/paint_stack.py`). Combined with the newly cut sharp bevels and steps in `tools/blender/build_sheets/ships/deathless_E15.py` (`band()` `HOOP_CHANNEL = 0.016`, `HOOP_STEP = 0.012`, `blade_around`, flat-rimmed `Turret blister P` in `build()`, and the smoothstep nose ramp `T = 0.45` in `archive_pod()`), the baked PBR roughness itself now reflects harsh near-white sun/rim glare.
- **Fix:** Raise `layers.bare_roughness` back to `0.38` to `0.42`, raise `violet` and `shade2` roughness on the hoop crown and mandible bevels (e.g. `0.36` to `0.40`, `metal <= 0.32`, or a `zone_finish` / roughness lift on the hoop crown) so curved tops roll softly like the concept without grey-white blowout, soften the sharp `HOOP_CHANNEL` lip across the crown (where no ports sit anyway), and flatten or recess the `archive_pod()` forward taper shoulder so it does not throw a round glare spot at the hoop crossing.

### 3. FIX FIRST (Major #3162 trim/light defect): Guard hoop ports read as a dashed white highway line, and light-map / #2916 trim pass is incomplete
- **Camera / Frame:** Cam 26 (`e1423_E15__c26.png`, `E15_c26_crop.png`).
- **Pixel box (1920x1178 full frame):** Hoop flank port row `(885, 535)-(985, 605)` (crop `(625, 395)-(725, 465)`); Archive slit `(748, 574)-(865, 588)`.
- **Crop:** `look_1423r17_95bdfebe_crop_2.png`.
- **What is wrong:** The 4 `E15_hoop_port` strips sit end-to-end inside a continuous narrow groove (`HOOP_CHANNEL = 0.016`) with no individual bezels and emit desaturated pale lavender-white (`RGB 182..186, 164..169, 202..206`, saturation `36..38`), making the guard hoop flank look like a **dashed white road divider (`- - - -`)**. Meanwhile `ship_E15/log_standing_lights.txt` still reports `no window or trim lights are declared (the paint has no light map yet)`, the forward spine bridge port row (`s = 6.2..9.4`, #3162 4.3 item 3) is absent, and smoked glass (`sglass`) was skipped. The Archive slit sits in the right spot and anchors the aft window well, though its core is also slightly bleached (`RGB 187, 170, 207`) rather than richer violet-white framed in deep `death.rim` violet.
- **Likely cause:** `tools/blender/build_sheets/ships/deathless_E15.py:hoop_ports()` builds 4 thin long strips (`w = 0.036`) in an unbroken channel with no per-port dark dividers/bezels, and `tools/blender/kits/eclipse/stack.py:corona()` + `deathless_E15.json` (`corona.rim_mix: 0.85`, `PORT_GAIN = 0.50`) still washes out the small panes toward grey-white under Godot tone mapping.
- **Fix:** Give each hoop port a real dark bevelled bezel recess (separate rectangular port frames, not a continuous lane groove), shift `hoop_ports` colour deeper into saturated Eclipse violet (`death.rim` `[0.60, 0.30, 1.00]`, tighter width/aspect so they read as battleship observation ports like `FS-deathless`, not dashed road stripes), and stop `HOOP_CHANNEL` from cutting across the empty dorsal crown (which also eliminates the crown's white specular slash in Problem 2).

### 4. FIX FIRST (Dec 8 added ship rules + concept reference departures): Disjointed Archive pod edges, overhanging `Turret blister P` pancake, jutting `Archive_baffle`, and exposed `aftP/S` hoop truss
- **Camera / Frame:** Cam 26 (`e1423_E15__c26.png`, `E15_c26_crop.png`).
- **Pixel boxes (1920x1178 full frame):**
  - `Turret blister P` overhanging lip: `(782, 472)-(838, 492)` (overhang `(792, 483)-(799, 489)`).
  - `TS` bare drum over `HOOP_CHANNEL`: `(855, 514)-(892, 530)`.
  - `Archive pod` short-stopping aft edge and lower flank ledge: `(728, 540)-(912, 615)` (lower ledge `(735, 606)-(885, 622)`, aft gap to `Spine collar 1` `(695, 540)-(735, 615)`).
  - `Archive_baffle` jutting below belly line: `(835, 610)-(862, 636)`.
  - Exposed `aftP/S` pipe truss root vs concept sculpted arch root: `(728, 500)-(778, 568)`.
- **Crop:** `look_1423r17_95bdfebe_crop_2.png`.
- **What is wrong:** Against `E15-E_full.png` and the Dec 8 added rules, four edge/termination joins feel tacked-on instead of one cohesive armour system: (a) `Turret blister P` is a flat circular pancake disc whose aft edge overhangs the curved hoop above a seam break, while `TS` has no blister and straddles the middle channel groove; (b) `Archive pod` stops short mid-bay at `s = 15.2` (leaving a narrow bare bay before `Spine collar 1`) and terminates halfway down the flank (`a0..a1 = 0..0.5`), leaving an exposed horizontal ledge right above `Archive_baffle`/`Heat_sink`; (c) `Archive_baffle` juts below the lower spine silhouette instead of seating inside a recessed pocket; and (d) the aft hoop root `aftP/S` remains an open triangular pipe truss poking out of the spine/pod rather than `E15-E_full.png`'s continuous sculpted root fairing.
- **Likely cause:** `tools/blender/build_sheets/ships/deathless_E15.py`: `build()` (`K.cyl('Turret blister P', ...)`, `K.corewin('Archive_baffle...', ...)`, `mount_strut(..., 'aft' + letter, ...)`) and `archive_pod()` (`ARCHIVE_POD = (11.7, 15.2, .12, .45)`, `a0, a1 = 0.0, 0.5`).
- **Fix:** Fair `Turret blister P` (and a sweep-safe recessed collar/blister for `TS`) flush into the hoop curvature with no overhanging disc lip; terminate `Archive pod` cleanly into adjacent structural collars/breaks and wrap/blend its lower flank flush into the spine waterline course; recess `Archive_baffle` into a bevelled spine pocket; and add bevelled armored root shoes around `aftP/S` and `foreP/S` junctions.

### 5. Minor (non-blocking polish)
- **4096 detail floor margin (`crops/detail_floor.json`):** PC 4096 bake measured `normal 1.06 deg` (down from `1.54 deg` in r16, below the brief's `>= 1.5 deg` aim), `albedo 0.407` (barely over `0.400`, below `>= 0.43` aim), `rough 0.169` (up from `0.136`, good).

---

## Speckle Judgement (Board Flag)

- **Is it visible at cams 26 and 170?** **Yes, glaringly at cam 26 and noticeably at cam 170.** At cam 26 it is not a faint shadow effect; it covers every lit and shadowed `shade2` armor plate across the mandibles, spine flanks, Archive pod flanks, guard hoop flanks, and drive collar in bold black-on-purple blotches (8 to 15 px wide), plus gritty micro-speckle across the shadowed crown (`(745, 462)-(835, 495)`). At cam 170 (`look_1423r17_95bdfebe_crop_3.png`), the blotches minify to noisy dark mottling/stipple across the mandibles and hoop flanks, visibly muddier than the adjacent smooth `violet` panels and run 16.
- **Does it read as surface texture or as noise or sparkle?** **Noise and camouflage, not satin metal.** On `shade2` panels it reads as coarse purple-and-black leopard camo / mottled fabric (returning run 14's rejected camo look); on the shadowed hoop crown it reads as dusty dark sand grain.
- **Acceptable to ship or FIX FIRST?** **FIX FIRST.** It fails Ryan's bar #1, #7, and #14, regresses run 16's "no camo" keeper, and triggers 7 `paint_flags` in `density.json`.
- **Likely cause and clean fix:** Caused by `tools/recipe/ships/deathless_E15.json` (`brush: 4.2`, `trace: 1.4`, `grain_around: 600`, `grain_along: 120`, `peen: [900, 0.5, 0.05]`) in `tools/blender/kits/eclipse/stack.py:frame_finish()`, tuned purely to brute-force `tools/recipe/detail_check.py`'s Eclipse `albedo >= 0.400` floor (which was calibrated on `E11`'s dense open machinery at `0.502`, whereas E15's picked concept `E15-E_full.png` is sleek smooth satin armor). **Clean fix:** drop `brush` to `0.4` to `0.8` and `trace` to `0.15` to `0.25` across all zones so `shade2` matches the clean satin `violet` plates already working in run 17, and either ask Ryan for a dated `surface_detail.opt_out` on E15's `albedo` floor (matching PR #2978's own recommendation) or earn the albedo contrast from real dark recessed mechanical pockets/louvers rather than procedural surface noise.

---

## Run 16 and #3162 Comparison (vs Run 16 and Zenith D21_23)

- **Etched grooves / corduroy:** Run 16's longitudinal corduroy stripes are cleanly gone (no woodgrain lines remain), **but** `shade2` traded corduroy for worse black-on-purple camo blotches.
- **Per-material coat / cam 170 specular:** `extras.coat = 0.0` stayed wired, **but** lowering baked roughness (`0.28..0.30`) and `bare_roughness` (`0.28`) brought back both the cam 170 grey crown cap and the white mandible bevel dashes.
- **Proud nacelle slabs:** **Held cleanly** (zero black z-fighting strips; solid slabs read cleanly beside the drive collar).
- **Continuous violet hoop rim at cam 170:** **Held cleanly** (unbroken violet edge curve across the hoop).
- **Vs installed Zenith `D21_23` (`E15_concept_D21_23_c26.png`, `_c170.png`):** Run 17's multi-tier violet/shade2/shade palette and real structural breaks close much of the "unfinished purple clay" gap from run 16; once the `shade2` camo blotches, crown/bevel specular glare, and road-dash hoop ports are fixed, E15 will stand naturally beside Zenith as one Eclipse fleet.

---

## What Is Good

- **Real plate architecture and value ladder (`deathless_E15.py`):** The three transverse mandible breaks, stepped cheek ledges, and deepened capacitor service covers (`COVER_GROOVE = 0.036`, `COVER_FACE = 0.016`) transform the forward third of the ship from a blank clay cone into convincing battleship armor.
- **Smooth satin `violet` plates (`zone_finish.violet.brush = 1.0`):** Every `violet` surface (mandible tips, cover bays, spine deck, Archive pod cap, spine collars, upper hoop plates, drive collar violet plates) proves the multi-tone satin anodized Eclipse material works cleanly when `brush` is not cranked to `4.2`.
- **Chalk-pink wireframe outlines are gone (`look_1423r17_95bdfebe_crop_3.png`):** Dropping frame/plate wear to `0.35` / `0.28` completely eliminated run 16's pale-lavender CAD wireframe birdcage on the drive collar, nacelles, and spine seams.
- **Stern upgrade (collar, nacelles, obsidian bells):** The stepped drive collar, proud nacelle slabs (no black strips), and darkened obsidian engine bells (`med L 45.9` vs `64.3` in r16) make the twin white-violet exit eclipse rings pop cleanly against dark aft metal at both cam 26 and cam 170.
- **Archive Vault pod, spine collars, and canted hoop geometry:** The dorsal-aft Archive pod with its horizontal slit inside the aft hoop window matches `E15-E_full.png`'s central focal anchor, the two bevelled spine collars break up the long aft tube, and the canted stepped guard hoop plates follow the concept's diagonal armor facets.
- **Pipeline checks clean:** `PILOTS1423R8 PASS`, `audit.json` PASS (`0` problems, `0` guns into ship), `log_export_check.txt` PASS, `log_death_seam.txt` `0` failures (`13` pieces), `log_interiors.txt` `0` failures (`40,407` tris), and `D21_23` Zenith untouched in the same bench.
