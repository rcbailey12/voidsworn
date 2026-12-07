# E15 Gatehouse Exterior Textures, Material, and Detail Review (1423 Run 17 Input)

Refs #3162, #1423, #2916.

**Bottom line (lead with the pick):**
Ryan's read on 1423 run 16 (`E15_concept_D21_23_c26.png` and `_c170.png`) is right: run 16 cleaned up the technical bugs (no camo, real V-cut grooves, no cam 170 grey crown cap, no black nacelle strips), yet **the Gatehouse still reads as an unfinished dark purple clay blockout outlined in chalk pink**, both beside the picked concept `E15-E_full.png` and beside the installed Zenith cruiser `D21_23`. Tuning noise or darkening hairlines again will not fix it. Run 16 fails because:
1. **Material collapse:** E15 uses only the two darkest near-identical armor tones (`shade` and `shade2`) plus a nerfed matte `gunv` (`rough 0.52, metal 0.62`, `coat 0.0`, `bare_roughness 0.45`), leaving `65.9%` of the hull trapped in a flat chalky midrange (interior plate IQR `10.8` to `13.7` luminance units vs Zenith's `39.2` to `43.4`).
2. **Wireframe chalk outlines:** `FRAME_COAT_LAYERS` (`wear=1.25`) multiplied by `CONTRAST_PILOT` (`wear_boost=1.45`, `edge_glint=0.50`, `macro_edge_gain=22.0`) paints thick pale-lavender lines around every sharp seam and rib, making the aft spine, collar, and nacelles read like an untextured CAD wireframe instead of machined obsidian-violet alloy.
3. **Procedural woodgrain standing in for missing armor plating:** Mandibles (`along_seams=()`, `covers=()`) and the hoop flank have almost no real geometric panel architecture, relying on `hairline_cut` (`pitch 0.016`, `tone 0.9`, `floor 1.0`) corduroy pinstripes to barely clear the 4096 albedo floor (`0.412` vs `0.400`).
4. **Zero hull lights and missing concept focal anchor:** `log_standing_lights.txt` reports no light map, the concept's prominent aft-spine **Archive Vault pod with horizontal violet glow slit** is missing, and the approved #2916 `FS-deathless` Eclipse trim pass (recessed violet port rows, flush smoked-glass inlays, subtle stepped seam edge light) is absent.

**Pick on #2916 Eclipse trims:** **YES, build and ride the approved #2916 `FS-deathless` Eclipse trim primitives on 1423 run 17.** Ryan already approved `FS-deathless` on Dec 5 ("Build those three": violet port rows, faint edge light, smoked glass in the existing bands). Building them as real reusable kit geometry in `tools/blender/kits/eclipse/parts.py` + `stack.py` for E15 now gives Gatehouse its missing Eclipse light and material contrast while unblocking 2916 run 3 for `D21_23` with zero duplicated work.

---

## 1. Visual and Code Diagnosis (Cam 26, Cam 170, `eclipse/stack.py`, `deathless_E15.py`)

Inspected at native resolution from relay `pc-out-1423r16` (`61c07474aa2385ba5ced1b90b7967f82709442a4`, code `codex/issue-1423` at `9f51c45e`), `docs/shots/issue-1423-codex/E15-E_full.png`, and `origin/codex/issue-2916:docs/shots/issue-2916-codex/FS-deathless-after-full.jpg`:
- `crops/E15_concept_D21_23_c26.png`, `crops/E15_concept_D21_23_c170.png`
- `crops/E15_c26_crop.png`, `crops/D21_23_c26_crop.png`, `crops/E15_c170_crop.png`, `crops/D21_23_c170_crop.png`
- `r15_vs_r16/e1423_E15__c26_r15_vs_r16.png`, `r15_vs_r16/e1423_E15__c170_r15_vs_r16.png`, `r15_vs_r16/e1423_E15__c26_hoop_crown_fullsize_r15_vs_r16.png`

Diagnostic crops saved beside this report:
- `gatehouse_exterior_material_1207_crop_zones.png` (native 1:1 cam 26 with all 7 zones annotated)
- `gatehouse_exterior_material_1207_crop_vs_concept_zenith.png` (native 1:1 E15 fore/aft vs Concept `E15-E_full.png` vs Zenith `D21_23`)
- `gatehouse_exterior_material_1207_crop_c170_and_2916.png` (cam 170 battle distance E15 vs Zenith + approved #2916 `FS-deathless` reference)

### 1.1 Measured Value & Contrast Collapse (Why E15 Looks Flat Next to Zenith and Concept)

| Surface / View (native pixels) | Median L | IQR (`p75-p25`) | `p05` / `p95` | Share `>= L70` | Visual read |
| --- | ---: | ---: | ---: | ---: | --- |
| **E15 r16 whole hull (cam 26)** | 36.0 | 18.4 | 13.6 / 117.4 | 17.1% | Flat dark matte body; high `p95` comes from chalk edge outlines + corona strips |
| E15 lower mandible interior | 30.5 | **11.8** | 11.1 / 45.7 | 1.8% | Single-value purple clay with dark woodgrain lines |
| E15 aft spine bay interior | 39.1 | **10.8** | 26.4 / 94.5 | 4.9% | Blank cylinder between bright wireframe seam rings (`p95=114.3` on seam) |
| **Zenith `D21_23` whole hull (cam 26)** | 57.1 | 44.2 | 13.4 / 138.1 | **40.2%** | 3 to 4 distinct value tiers, gleaming satin collars, dark recessed bays, bright core |
| Zenith upper arc plate | 63.0 | **39.2** | 20.3 / 141.5 | 42.1% | Dense machined hardware + crisp dark-vs-violet material contrast |
| Zenith stern block | 42.6 | **41.3** | 15.5 / 109.4 | 28.4% | Stepped chamfered panels, dark recesses, bright collar transitions |
| **Concept `E15-E_full` (3/4 view)** | 28.8 | 26.1 | 11.3 / 82.8 | 7.8% | Deep obsidian shadow (`34.4% < L22`) + smooth satin anodized roll-off + Archive glow slit |
| **E15 r16 battle distance (cam 170)** | 37.0 | 23.2 | 17.1 / 80.7 | **9.2%** | Dark matte purple silhouette; only hoop rim and engine exit rings read |
| **Zenith `D21_23` battle distance (cam 170)** | 51.8 | 30.1 | 23.9 / 98.4 | **22.9%** | Clear multi-tone structure, bright spine/core anchor, rich ring contrast |

### 1.2 Exact Code Causes in `deathless_E15.py`, `deathless_E15.json`, and `eclipse/stack.py`

1. **The hull uses only 2 of the 8 Eclipse surface zones (`deathless_E15.py` lines 405 to 425):**
   - Mandibles: `('shade2',)` only (zero contrast between upper cowl, outer cheek blade, weapon throat, and bevel ledges).
   - Guard hoop: `('gunv',)` only (one flat coat around the entire 360-degree band).
   - Drive collar: `('shade',)` only.
   - Spine: `('shade2', 'shade')`, whose lit targets in `CONCEPT` (`stack.py:128-129`) are `(23, 17, 34)` and `(18, 15, 26)` (barely 5 sRGB steps apart).
   - `violet` `(40, 29, 62)`, `mauve` `(38, 28, 44)`, `lilac` `(58, 49, 68)`, `gunmetal` `(38, 38, 47)`, and `steel` `(44, 40, 52)` are **unused on every primary hull skin**, and `SHOULDER = False` (`deathless_E15.py:154`) turns off machined steel seam shoulders too.
2. **Every sheen channel was flattened to chalky matte to cure run 14/15's specular spikes (`deathless_E15.json` + `stack.py:201-218`):**
   - Setting `"frame": true` forces E15 onto `FRAME_COAT_ZONES` (`shade rough 0.49`, `shade2 rough 0.43`) plus `FRAME_COAT_LAYERS` (`rough_grain 0.10`, `coat_roughness 0.15`), pushing actual baked plate roughness to `0.55 to 0.70`.
   - `deathless_E15.json` further overrides `gunv` from Eclipse's satin metal (`metal 0.88, rough 0.27`) down to `metal 0.62, rough 0.52`, sets `bare_roughness: 0.45` (normally `0.22`), and sets `extras: {"coat": 0.0}`.
   - Result: keeping `coat: 0.0` (which fixed the cam 170 grey crown cap!) is right, **but stripping all metallic/roughness separation out of the baked ORM killed the satin anodized specular roll-off that makes the concept `E15-E_full.png` look like sculpted metal instead of primer**.
3. **Over-amplified `c.edge` wear draws a uniform chalk-pink wireframe over every crease (`stack.py:91-94, 202` + `paint_stack.py:603-617`):**
   - `FRAME_COAT_LAYERS['wear'] = 1.25` multiplied by `CONTRAST_PILOT['wear_boost'] = 1.45` (`1.81` effective!) plus `edge_glint = 0.50`, `macro_edge_gain = 22.0`, and `BARE = lin((124, 112, 144))` boosted by `SAT = 2.6` floods every `38 deg` sharp cut edge with bright pale-lavender paint. Because `bare_roughness` was raised to `0.45`, those edges do not glint dynamically with light angle; they read as flat opaque chalk lines baked onto every seam.
4. **Runs 13 to 16 stripped surface structure and replaced it with procedural stripes to pass the `0.400` albedo floor (`deathless_E15.py:389` + `deathless_E15.json`):**
   - `K.own_surface_finish = True` skips `eclipse/machining.py` (which cuts real recessed access covers, fastener seats, and stepped register grooves on other Eclipse hulls).
   - `SHIP_FINISH.get('frame')` skips `authored_albedo()` (`stack.py:282`) and disables real panel-to-panel value stepping.
   - To keep `detail_check.py` above `albedo 0.400` (it landed at `0.412`, +0.012 margin), `deathless_E15.json` relies on `hairline: [0.016, 0.0022]` with `hairline_cut: {tone: 0.9, floor: 1.0}` (90% darkened full-width black pinstripes every `0.336 u`), `peen: [450, 0.7, 0.1]`, and `edge_groove: [0.0025, 0.0065, 0.9, 0.45]`. That is why the mandibles and hoop show dark parallel woodgrain/corduroy lines instead of machined plate architecture.
5. **No light map and almost no emissive accents (`deathless_E15.json` `"lights": {}`, `stack.py:720` `RUNNING_LIGHTS = None`):**
   - Outside the hoop rims and engine exit lips, E15 is completely dark. The lone `Archive_baffle0/1` (`0.19 u` at `z = -0.40`) is buried near the belly and invisible at cam 170; the concept's central aft Archive pod slit is missing; and none of #2916's approved recessed violet port rows exist.

---

## 2. Per-Zone Audit: Why Each Zone Reads Unfinished (vs Concept `E15-E_full.png` & Zenith `D21_23`)

### Zone 1: Mandibles (`P/S bow shade`, `P/S bow sole`, `AP`/`AS` Corona lenses, `s = 0..7.0`)
- **What reads unfinished now:** Literally the blankest third of the ship (`IQR = 11.8` lower, `13.7` upper). Built with `along_seams = ()`, `covers = ()`, and a single material `('shade2',)` (`deathless_E15.py:412`). Covered in wavy longitudinal `hairline_cut` woodgrain stripes running from tip to root, wrapped by a chalk-pink `c.edge` outline along the outer blade lip. The recessed bow Corona emitter mouths are dim muddy hollows, and the `E15_corona_lens_lip` (`0.55` gain) reads as a faint pale crease rather than an optical weapon aperture.
- **vs Concept `E15-E_full.png`:** The concept's mandibles are crisp, sculpted obsidian-violet blades with a clean **stepped upper cheek armor cap** separated from the lower/inner jaw by a sweeping contoured chamfer that catches a smooth satin specular gradient (dark plum shadow in the inner trough rolling cleanly to soft violet along the crown ridge). You clearly see the recessed circular Corona lens emitter rings inside deep dark throats, and zero corduroy striping.
- **vs Zenith `D21_23`:** Zenith's bow emitter housing and forward arcs break every span into distinct stepped collar bands, dark recessed mechanical pockets, and contrasting `shade`/`violet`/`gunv` plates. E15's mandibles have a battleship's surface area (`~30%` of hull length) with fighter-level zero panel articulation.

### Zone 2: Guard Hoop Flanks (`Guard hoop`, `foreP/S`, `aftP/S` struts, `s = 6.5..15.5`)
- **What reads unfinished now:** The hero silhouette element reads as a flat dark-grey-purple matte ribbon (`gunv` nerfed to `rough 0.52, metal 0.62`) streaked lengthwise with parallel corduroy grooves (`hairline` + `brush 0.7`) and crossed only by 6 microscopic `0.003` radial `ETCH` hairlines that vanish behind the chalky `edge_groove` borders. The two recessed `corona` courses work well now (continuous violet at cam 170), but the wide `2.64 u` armor band between them is completely unarticulated.
- **vs Concept `E15-E_full.png`:** Look closely at the TOP, SIDE, and THREE-QUARTER views of `E15-E_full.png`: the guard hoop has **bold diagonal/canted armor facet breaks** sweeping across the band width (not longitudinal pinstripes!), subtle panel-to-panel value shifts across its curved plates, deep satin metallic roll-off over its curvature, and clean dark recessed undersides with smooth structural roots fairing into the spine (whereas E15's `fore`/`aft` open truss struts stick out abruptly against a blank flank).
- **vs Zenith `D21_23`:** Zenith's ring arcs are the gold standard for Eclipse surface density: alternating dark obsidian `shade` bays, proud machined `gunv` structural ribs/clamps (`_arc_fittings`), contrasting `violet`/`mauve` bevelled caps, and recessed interior equipment. While Gatehouse's hoop should stay sleeker and more monolithic than Zenith's open-bay ring (true to `E15-E_full.png` and R540), it still needs real stepped segment armor plates, flush smoked-glass sensor channels, and recessed port bays along the band.

### Zone 3: Hoop Crown & Turret Mounts (`Guard hoop` dorsal crest, `Faired bearing P/S`, `TP`/`TS`)
- **What reads unfinished now:** Run 16 rightly eliminated the cam 170 grey cap (`coat 0.0`), leaving the crown clean of specular blow-out, **but now the crown is a completely featureless, dead-flat dark matte ribbon**. Worse, `Faired bearing P` and `S` (`deathless_E15.py:444`) are plain tapered cylinders (`K.cyl`) poking straight out of the smooth band with zero mounting collar, zero armored blister fairing, zero recessed recoil housing, and zero dorsal service strip linking the two turret stations.
- **vs Concept `E15-E_full.png`:** In the concept's TOP and THREE-QUARTER views, the two hoop cannons emerge from **sculpted, recessed teardrop/oval armored blisters** integrated seamlessly into the thickness of the hoop band, surrounded by contoured panel seams that flow around the turret bases.
- **vs Zenith `D21_23`:** Zenith's turret mounts sit on distinct multi-tiered machined bases with contrasting `violet`/`mauve` collars, stepped bearing rings, and dark recessed housing seams that anchor the gun to the hull.

### Zone 4: Central Pressure Spine (`Hull pressure spine`, `G1` spire, `Archive_baffle`, `Service_dock`, `Heat_sink`, `s = 2.5..19.7`)
- **What reads unfinished now:** The worst offender for "unfinished blockout". Measured interior bay IQR is just **`10.8`** (`med 39.1`), divided into huge blank cylinders by only 3 transverse cuts (`0.36, 0.55, 0.74`) and outlined by glaring chalk-pink `c.edge` wear (`p95 = 114.3` right along the seam lines!). The 4 `spine_covers` are only `0.009 u` recessed and disappear completely at cam 26. The three tiny exterior props (`Archive_baffle`, `Service_dock`, `Heat_sink`) sit like three lonely stickers glued onto a bare pipe. The `G1` Null Spire sits on a single plain cylinder (`Spire footing`) with no stepped collar or deck fairing.
- **vs Concept `E15-E_full.png`:** Look at the aft hoop opening (`s = 11.5..16.0`) in ALL THREE views of `E15-E_full.png`: the concept features a **sculpted dorsal-lateral Archive Vault pod / stepped dorsal fairing** running cleanly down the spine through the aft arch, carrying a **razor-thin horizontal violet-white glow slit** along its flank! Forward of the hoop (`s = 5.5..9.5`), the spine steps cleanly into the mandrel yoke with bevelled axial channels and a sleek faired command/spire blister. None of that sculpted architectural layering exists on run 16 E15.
- **vs Zenith `D21_23`:** Zenith's spine alternates tight `shade2` beams, raised `violet` structural collars, stepped faceted stern bulkheads, contrasting `mauve` deck caps, and the luminous central core. E15's spine has zero structural collars (`E12_collar` equivalents) and zero material rhythm along `17.2 u` of length.

### Zone 5: Drive Collar (`Drive collar`, `YokeP/S`, `s = 18.35`)
- **What reads unfinished now:** A single-material (`shade`) oval donut ring (`deathless_E15.py:424`) with two wide recessed edge courses (`0.12, 0.88`) and 6 tiny hairline notches, completely wrapped in thick bright chalk-pink `c.edge` lines on every inner and outer bevel (`p95 = 113.2`). It looks like a low-poly wireframe torus clamped over the engines rather than a precision-machined battleship drive yoke.
- **vs Concept `E15-E_full.png`:** The concept's drive collar is a **monolithic, heavy chamfered dark-violet shroud ring** with smooth satin sheen rolling over its top shoulder, clean dark inner throat shadow framing the nacelles, and crisp architectural integration into the spine and drive tubes (no bright chalk outlines tracing every face edge).
- **vs Zenith `D21_23`:** Zenith's stern block and engine mount bulkheads combine dark `shade` housings with stepped `violet`/`gunv` machined bands and dark louvered thermal vents so the stern reads as dense heavy engineering, not a hollow hoop.

### Zone 6: Engine Nacelles (`E0`/`E1` housings, `rib0..n`, `collar`, `s = 17.5..20.2`)
- **What reads unfinished now:** Run 16's proud solid slabs (`solid=0.018` in `parts.py`) eliminated the black z-fighting strips cleanly, **which is a keeper**. However, because run 15 changed E15's `machined=True` nacelle slabs to a single uniform zone `('shade2',)` (`parts.py:165`), and `c.edge` chalk wear traces every single 24-sided longitudinal stave edge plus every circumferential `rib` and `vane`, the nacelles read like a **pale-pink wireframe birdcage** (`med 53.9`, `9.9% > L100`, brighter than the armor body!).
- **vs Concept `E15-E_full.png`:** In the concept, the twin nacelle drums are **deep, sleek dark-violet ribbed machine housings** recessed cleanly inside the drive collar, darker and tighter in value than the satin collar shoulder above them, so the crisp white-violet engine exit rings pop dramatically against dark aft metal.
- **vs Zenith `D21_23`:** Zenith's engine cluster contrasts dark matte `bell` housings against metallic `gunv`/`mauve` mount collars without white wireframe halos along every facet edge.

### Zone 7: Drive Bells & Exit Rings (`E0`/`E1` bells, `bellring`, `E15_corona_exit0/1`, `s = 20.2..21.0`)
- **What reads unfinished now:** The bell exteriors are washed pale grey-violet (`med 56.8`, the brightest non-glow metal on the entire ship!) because `bell` uses `CONCEPT['gunv']` (`hi 36,32,44`) with `wear=0.6` (`* 1.45` boost) + `edge_glint=0.50` lighting up every machined ring groove and radial `vane` edge into pale chalk. Meanwhile the outer `E15_corona_exit` strip sits cleanly on the rolled lip, but the interior eclipse shade disc and inner corona ring lose contrast against the overly pale bell exterior.
- **vs Concept `E15-E_full.png`:** The concept's engine bells are **very dark obsidian-gunmetal tapered cones** (`L ~15 to 28`) so the **razor-crisp bright violet-white corona ring at the lip** reads like a true astronomical eclipse ring at both cam 26 and cam 170.

---

## 3. Target Eclipse Material, Value, and Roughness Ladder (Fixing `eclipse/stack.py` & `deathless_E15.json`)

To make E15 read as finished Eclipse aerospace metallurgy (matching `E15-E_full.png` and standing shoulder-to-shoulder with `D21_23`, **without** bringing back run 14/15's grey cam 170 crown cap or white bevel dashes), restore genuine PBR material separation in `deathless_E15.json` + `eclipse/stack.py` (scoped cleanly to E15 or via reusable `eclipse_finish` / kit roles):

| Material Role | Zone(s) on E15 | Target Albedo Value (lit sRGB) | Metal | Roughness (baked) | Visual job (zero paint faking shape) |
| --- | --- | --- | ---: | ---: | --- |
| **1. Deep Obsidian Heat-Shield** | `shade` (primary outer armor bays, inner jaw throats, drive bells) | Near-black violet `(9, 7, 15)` to `(20, 16, 30)` | `0.18` | `0.36 to 0.42` | Deep dark anchor that gives dramatic form shadow (`25% to 35% < L22`, matching concept) |
| **2. Satin Anodized Armor** | `shade2` (mandible upper cheeks, spine main plates, hoop inner liner) | Deep satin violet `(14, 10, 22)` to `(30, 22, 46)` | `0.32` | `0.28 to 0.34` | Primary curved armor skin with smooth anodized specular roll-off (no chalky `0.55+` primer) |
| **3. Dusk Violet Machined Trim** | `violet` & `mauve` (stepped spine collars, canted hoop accent plates, turret blister fairings, Archive pod cowl, mandible cheek caps) | Mid dusk violet `(24, 17, 40)` to `(48, 36, 70)` | `0.42` | `0.26 to 0.32` | **Currently missing on E15!** Creates the 3rd value tier Zenith has so macro structure reads at cam 170 |
| **4. Dark Machined Alloy / Frames** | `gunv` & `steel` (guard hoop structural frame, turret bearings, recessed seam shoulders, drive collar clamps, nacelle ribs, thruster housings) | Cool violet-gunmetal `(18, 16, 24)` to `(42, 37, 52)` | `0.84` | `0.26 to 0.33` (crown `gunv` capped at `0.34`, `coat 0.0`) | Crisp metallic specular sheen on structural hardware without cam 170 clearcoat blow-out |
| **5. Flush Smoked Glass Inlay (#2916)** | NEW `sglass` zone (recessed band strips on guard hoop, mandible sensor slits, Archive pod viewing strip) | Deep obsidian glass `(4, 3, 8)` to `(9, 6, 15)` | `0.06` | `0.08 to 0.14` | **Approved #2916 `FS-deathless` material!** Sleek dark reflective contrast inlaid flush inside real recessed channels; boosts roughness spread naturally |
| **6. Deep Machined Recess** | `dark` (cut seam floors, recessed vent throats, jaw weapon troughs, nacelle shadow grooves) | Near-black `(4, 3, 6)` to `(8, 6, 11)` | `0.05` | `0.85 to 0.92` | Crisp dark separation under overhangs and inside real cut seams (high roughness keeps grooves truly dark) |

### Fixing the Two Shader Saboteurs in `eclipse/stack.py` / `deathless_E15.json`
1. **Kill the wireframe chalk outline (`c.edge` wear):**
   - Drop E15's effective `wear` from `1.25 * 1.45 = 1.81` down to **`0.22 to 0.30`** (`layers.wear = 0.28`, `contrast.wear_boost = 0.85`, `contrast.edge_glint = 0.14`, `contrast.seam_lip_glint = 0.06`), and tint E15's worn edge highlight to a tighter cool violet-silver (lower luminance than `CONCEPT['bare'][1] = (124, 112, 144)` or lower mix cap `0.35`) with **`bare_roughness = 0.28`** (not `0.45` chalk!).
   - Keep `edge_groove` narrow and dark-only (subtle `0.35` tone, `0.25` relief, inset `0.0018..0.0038`) so seams read as precision milled recesses, never chalk piping.
   - Re-enable `SHOULDER = True` selectively on deep `BAND` courses only (using dark machined `gunv`, not bright `steel` chalk), so deep panel steps catch subtle directional key light on one wall while staying dark in shadow.
2. **Retire the corduroy pinstripes (`hairline_cut`) and coarse `peen`:**
   - Replace the 15-stripe `hairline: [0.016, 0.0022]` + `tone: 0.9, floor: 1.0` woodgrain with a **quiet anisotropic micro-brushed satin finish** (`brush: 0.22`, `trace: 0.15`, `trace_relief: 0.18`, `peen: [520, 0.18, 0.04]`, `hairline: None` or ultra-sparse `0.055` pitch with `tone: 0.20, relief: 0.28, floor: 0.30`).
   - Earn the `detail_check.py` floor (**target `albedo >= 0.44`, `normal >= 1.55 deg`, `rough >= 0.16`**) from **real panel zone contrast (`shade` vs `shade2` vs `violet`/`mauve` vs `gunv` vs `sglass` vs `dark`), real recessed geometry (`eclipse/machining.py`-style access covers, louver pockets, stepped collars, recessed port frames), and clean AO in real crevices**, NOT uniform procedural stripes!
   - **Keep `extras: {"coat": 0.0}`** on E15's armor and hoop materials (preserving run 16's clean cam 170 crown and bevel fix!). Use `sglass` (`rough 0.10`) only inside recessed narrow glass channels where specular glints read as intentional dark glass rather than a grey crown cap.

---

## 4. Eclipse Lighting Plan & #2916 Trim Recommendation

### 4.1 Should the #2916 Eclipse Trims (`FS-deathless`) Ride on Run 17?
**Yes. Ride them on 1423 run 17 as real kit geometry.**
- Ryan approved `FS-deathless` on Dec 5 2026 01:52 UTC ("Build those three": *"violet port rows, faint edge light, smoked glass in the existing bands"*, from `docs/shots/issue-2916-codex/FS-deathless-after-full.jpg`).
- E15 has zero window/trim lights today (`log_standing_lights.txt`: `"no window or trim lights are declared"`), which is a huge reason it reads dead and unfinished at both cam 26 and cam 170 compared to Zenith and the concept.
- Building three compact, reusable Eclipse kit primitives in `tools/blender/kits/eclipse/parts.py` (`port_row`, `glass_inlay`, `edge_slit`) and one material zone (`sglass`) in `eclipse/stack.py` serves E15 immediately in run 17 AND gives #2916 run 3 the exact real-geometry building blocks needed for `D21_23` without violating the one-model rule (every port, bezel, glass channel, and recessed emissive strip is real 3D geometry baked into the shared glow/hull atlases, never painted stickers).

### 4.2 Eclipse Light Language Rules (Strict Lore & R243 / R523 / #2916 Guardrails)
- **Palette (from `godot/fx/faction_looks.json` `deathless`):**
  - Primary hull ports, Archive slit, and recessed seam edge lights: **deep cool-violet to violet-white** (`death.rim = [0.60, 0.30, 1.00]` grading up toward `damage_glow = [0.72, 0.50, 1.00]` only at slit cores).
  - Engine exit corona rings: pale violet with subtle white-gold hot arcs (`engine = [0.70, 0.52, 1.00]`, `accent = [1.00, 0.84, 0.50]`).
  - **Strictly forbidden:** zero green anywhere, zero red/orange/amber running lights (those belong to Hullbreakers/Sunward), zero bright round portholes, zero glow pooled inside open structural hollows or rib cages, and zero white-tape over-bloom.
- **Scale & Battle-Camera Rule (`standing.py check_lights`):** Every declared port row or slit light must sit in a real bevelled `gunv`/`dark` bezel, stay recessed below the armor plane, register in `lights.json` (`>= 2.0 px` on a 70 px ship for featured slits, or grouped port rows whose combined read holds cleanly at cam 170 without clutter), and mirror port/starboard.

### 4.3 Exact Light Placements on E15 Gatehouse

| Location on E15 | Geometry & Eclipse Light Type | Colour & Gain | Read at Cam 26 / Cam 170 |
| --- | --- | --- | --- |
| **1. Aft Spine Archive Vault Pod (`s = 12.2..15.2`, port & stbd flanks + dorsal crest)** | **Concept hero light (`E15-E_full.png`):** Sculpted tapered Archive pod recessed into the aft hoop window, carrying a **razor-thin horizontal baffled violet-white slit** (`~2.4 u` long, `0.055 u` tall, recessed inside a dark `gunv` brow bezel) | Core `damage_glow` `[0.72, 0.50, 1.00]` edged by `death.rim` `[0.60, 0.30, 1.00]`, `corona_gain = 0.85` | Anchors the mid-aft silhouette at **both cam 26 and cam 170** (replaces Zenith's glowing core as Gatehouse's central focal point!) |
| **2. Guard Hoop Machined Band (`s = 7.5..14.0`, port & stbd outer flanks)** | **#2916 `FS-deathless` port rows + faint edge light:** Two short recessed **rows of 4 to 5 narrow rectangular violet observation/sensor ports** seated inside flush `sglass` inlay channels flanking each canted diagonal seam break, plus **subtle recessed violet edge light** tucked along the inner step of the two mid-band diagonal transitions (`corona_gain = 0.45`) | Saturated `death.rim` `[0.60, 0.30, 1.00]`, recessed behind `0.015 u` bevelled lip (no bloom wash) | Crisp battleship scale cues at cam 26; quiet violet pulse rhythm at cam 170 without competing with the continuous outer hoop corona rim |
| **3. Forward Spine / Bridge Shoulder (`s = 6.2..9.4`, port & stbd upper flank)** | **#2916 `FS-deathless` recessed port row:** One clean horizontal row of **5 narrow recessed violet bridge/archive ports** set into a flush `sglass` collar strip forward of the guard hoop root (aligning with the modeled `bridge` room at `s = 6.5..11.1`) | `death.rim` `[0.60, 0.30, 1.00]`, `corona_gain = 0.55` | Connects exterior lights honestly to the modeled interior (`bridge` room, one-model rule!) and breaks up the empty forward spine |
| **4. Mandible Inner Jaw Throats & Emitter Rings (`s = 1.6..4.8`, `AP`/`AS`)** | Keep the thin outer `E15_corona_lens_lip` (`0.50` gain), AND upgrade the recessed **Corona arc emitter lens ring** (`AP`/`AS`) with a crisper recessed circular violet focus ring visible down the open jaw notch (matching `E15-E_full.png` 3/4 and top views) | Deep violet `death.rim` with bright violet-white inner focus ring | Gives the bow jaws unmistakable armed menace at cam 26 and a clean forward accent at cam 170 |
| **5. Existing Hoop Corona Rims & Engine Exit Rings (KEEP)** | Keep run 16's continuous recessed `E15_corona_hoop_fore/aft` (`HOOP_CORONA_GAIN = 0.70`) and rolled-lip `E15_corona_exit0/1`, paired with darker obsidian engine bells so the exit rings pop cleanly | Unchanged (`rim_mix 0.85` violet) | Preserves run 15/16's proven unbroken cam 170 violet curve |

---

## 5. Ranked, Concrete Fix List for 1423 Run 17 (One-Model Rule)

Ordered strictly by visual impact per build effort. Every item must be built as **real 3D geometry, real material-zone assignment, or real baked PBR channel calibration** (zero painted fake panels, zero noise camo, zero regression of run 16 passes).

### Rank 1 (P0 - Highest Impact): Rebuild the Value Structure, Material Palette, and Kill Wireframe Chalk Edges (`deathless_E15.py`, `deathless_E15.json`, `eclipse/stack.py`)
- **What changes:**
  1. Assign real multi-tier Eclipse material zones across the hull skins instead of `shade`/`shade2`-only:
     - **Mandibles:** outer cheek armor caps in `shade2` (satin violet), stepped inner jaw/throat wall and lower sole in `shade` (near-black), forward emitter shroud collar and dorsal cheek trim band in `violet`/`mauve`, structural jaw hinge root in `gunv`.
     - **Guard hoop:** primary swept armor panels alternating `shade2` and `violet` across the diagonal canted breaks, outer edge channels and inner liner in `shade`, recessed turret blisters and structural frame rails in `gunv`, inlaid sensor tracks in new `sglass` (`rough 0.10`).
     - **Spine:** alternate `shade` recessed bays, `shade2` main armor skins, proud `violet`/`mauve` structural frame collars (like Zenith's `E12_collar`), and `gunv` machinery housings.
     - **Drive collar & nacelles:** drive collar in stepped `shade2` outer armor + `violet` chamfered center rib + `gunv` clamp shoes; nacelle proud slabs alternating `shade` (dark) and `shade2` (deep violet) with `gunv` rings and dark matte `bell` cones (`CONCEPT['shade']` base, not bright `gunv`).
  2. Restore satin anodized roughness separation in `deathless_E15.json`:
     - `shade` (`rough 0.38, metal 0.18`), `shade2` (`rough 0.30, metal 0.32`), `violet`/`mauve` (`rough 0.28, metal 0.42`), `gunv` (`rough 0.32, metal 0.82` on hull/hoop, keeping `extras: {"coat": 0.0}` so cam 170 crown never flashes grey!).
     - Cut `rough_grain` to `0.04` and `coat_roughness` to `0.06` so plates read as precision-machined satin alloy rather than chalky primer.
  3. Kill the chalk-pink wireframe edge outlines:
     - Lower E15 `layers.wear` to `0.28`, `contrast.wear_boost` to `0.85`, `contrast.edge_glint` to `0.14`, `contrast.seam_lip_glint` to `0.06`, and restore `bare_roughness: 0.28` (dark cool metallic edge highlight, never flat opaque pink piping).
- **Done when:** Cam 26 interior plate IQR rises from `10.8 to 13.7` to `25 to 38`, chalk-pink outlines disappear from spine/collar/nacelle seams, and curved mandibles/hoop show smooth anodized specular roll-off like `E15-E_full.png` with zero cam 170 grey crown cap.

### Rank 2 (P0): Replace Procedural Corduroy Striping with Real Mandible & Hoop Armor Architecture (`deathless_E15.py`)
- **What changes:**
  1. **Turn off corduroy `hairline_cut` (`pitch 0.016, tone 0.9, floor 1.0`) and heavy `peen [450, 0.7, 0.1]`** in `deathless_E15.json`. Keep only ultra-subtle anisotropic brushed satin (`brush 0.22`, `trace 0.15`, `peen [520, 0.18, 0.04]`).
  2. **Mandibles (real geometry, R549/R551):**
     - Add **3 curved transverse armor breaks** along `BOW` (`s = 1.6, 3.8, 5.6`) that follow the mandible's tapering cross-section, separating nose blade tip, emitter cheek bay, and heavy root shroud into distinct stepped plates (`shade2` vs `violet` vs `shade`).
     - Cut a **sweeping stepped upper cheek bevel ledge** (matching the crisp contour line running along each jaw in `E15-E_full.png`), plus **2 flush recessed capacitor service covers** (`cover_cut` deepened to `0.035 u` with crisp `dark` floor and `gunv` chamfer wall, placed directly over the modeled `capacitor_bank` rooms at `s = 3.6..6.1`) and **recessed louvered thermal exhaust slots** aft of each Corona arc emitter (`s = 4.6..5.8`).
  3. **Guard Hoop (real geometry matching `E15-E_full.png`):**
     - Replace the 6 tiny orthogonal `hoop_seams` with **bold canted/diagonal armor panel breaks** sweeping cleanly across the band width (authored in `guard(theta, across)` by offsetting `theta` linearly with `across`, so the seams match the diagonal chamfer lines visible in TOP, SIDE, and 3/4 views of `E15-E_full.png`!).
     - Cut **stepped armor courses** (`0.018 u` real thickness steps between alternating `shade2` and `violet` band plates) plus **2 recessed expansion/sensor bays per flank** housing flush `sglass` inlay strips (`#2916`).
- **Done when:** Zero woodgrain or corduroy lines remain on mandibles or hoop at cam 26; mandibles and hoop read as precision multi-piece battleship armor following the exact concept contour lines.

### Rank 3 (P0): Build the Missing Aft Archive Pod, Spine Collars, and Real Spine Detail (`deathless_E15.py`)
- **What changes:**
  1. **Add the concept's signature aft Archive Vault fairing pod (`s = 11.4..15.8`):** A sculpted, chamfered dorsal-lateral housing hugging the upper/side pressure spine inside the aft hoop opening (`violet`/`shade2` armor over `gunv` frame), housing the horizontal baffled violet-white Archive light slit (`~2.4 u` long) seen clearly in all three views of `E15-E_full.png`, plus stepped aft cooling louvers over the `archive_vault` room.
  2. **Add 4 proud machined spine frame collars** (matching Zenith's `E12_collar` grammar, `0.09 to 0.14 u` proud bevelled `violet`/`gunv` rings at `s = 6.3, 9.8, 13.6, 16.4`, carefully honoring break lines `B-1` at `6.40` and `B-2` at `15.80` so no machine crosses a seam!) to break the bare 17-unit tube into architectural bays.
  3. **Upgrade spine surface hardware & covers:** Deepen `spine_covers` from invisible `0.009 u` dents to crisp `0.032 u` recessed service bays with `gunv` perimeter frames and flush fastener recesses; add recessed axial conduit channels along the dorsal/lateral spine shoulders (`s = 5.5..11.2`) and enlarge/re-seat `Archive_baffle`, `Heat_sink`, and `Service_dock` inside recessed bevelled armor pockets (not floating stickers glued onto a cylinder).
  4. **Replace the bare `Spire footing` cylinder (`G1`)** with a stepped, bevelled teardrop dorsal blister fairing (`violet` cap over `gunv` bearing ring) flowing smoothly into the forward spine.
- **Done when:** The spine reads as a dense, collared Eclipse battleship core with the concept's unmistakable aft Archive pod slit, never a blank purple pipe.

### Rank 4 (P1): Build and Wire Approved #2916 `FS-deathless` Lights & Smoked Glass (`eclipse/parts.py`, `eclipse/stack.py`, `deathless_E15.py`, `deathless_E15.json`)
- **What changes:**
  1. Add three reusable real-geometry kit helpers in `tools/blender/kits/eclipse/parts.py`:
     - `port_row(n, w, h, pitch, depth)`: recessed bevelled `gunv`/`dark` bezel with flush recessed `corona` violet slit panes (`corona_gain = 0.50 to 0.60`, individual port frames, never flat painted dots).
     - `glass_inlay(ring_pts, w, depth)`: recessed dark bezel channel holding a flush `sglass` strip (`metal 0.06, rough 0.10`) seated `0.008 u` below the armor face.
     - `archive_slit(length, h, depth)`: baffled horizontal viewport bezel for the Archive Vault pod (`corona_gain = 0.85`).
  2. Place lights per Section 4.3 (Aft Archive pod slit, 2x port rows + `sglass` inlays per hoop flank, 1x forward bridge port row per spine flank, subtle recessed step edge-light on the two mid-hoop diagonal transitions, and sharpened inner Corona arc lens rings in the jaw throats).
  3. Export measured light sizes into `lights.json` so `standing.py check_lights` verifies real pixel visibility (`>= 2.0 px` on 70 px ship) instead of skipping with `"no light map yet"`.
- **Done when:** E15 has crisp, lore-faithful violet Eclipse lights visible at both cam 26 and cam 170 (matching `FS-deathless` and `E15-E_full.png`), zero green/red/amber bleed, and `standing.py check_lights` passes with declared lights.

### Rank 5 (P1): Sculpt Turret Blisters on the Hoop Crown & Dress the Hoop-to-Spine Roots (`deathless_E15.py`)
- **What changes:**
  1. Replace the bare cylindrical `Faired bearing P/S` posts (`deathless_E15.py:444`) with **sculpted, teardrop-profile armored turret blisters** (`violet`/`gunv` multi-tiered saddles with beveled bearing collars and recessed maintenance hatches) integrated smoothly into the hoop thickness, matching `E15-E_full.png`'s TOP and 3/4 views while keeping `TP`/`TS` traverse clear.
  2. Add a **recessed dorsal telemetry/tie channel** running across the hoop crown between `TP` and `TS` (`dark` groove + `sglass` inlay + stepped `shade2`/`violet` crown armor cap), giving the crown rich detail at cam 26 while staying matte-controlled (`coat 0.0`) at cam 170.
  3. Dress the `foreP/S` and `aftP/S` truss strut junctions with **bevelled armored root shoes/gussets** (`gunv`/`shade2`) where the struts meet both the spine and the hoop underside so the joins look engineered rather than poked in.
- **Done when:** The crown and turret seats read as integrated battleship barbettes like the concept, with zero floating cylinders and zero cam 170 grey cap regression.

### Rank 6 (P2): Upgrade Drive Collar, Nacelle Value Rhythm, and Dark Obsidian Engine Bells (`deathless_E15.py`, `eclipse/parts.py`)
- **What changes:**
  1. **Drive collar:** Break the single `shade` donut into stepped armor courses (`shade2` main curved outer bands, proud `violet` central structural ridge, `dark` recessed edge channels, and 4 sculpted `gunv` radial clamp shoes where the collar locks onto the nacelles and `YokeP/S` struts). Add small recessed thermal louver pockets on the collar flanks.
  2. **Nacelles (keep run 16's `solid=0.018` proud slabs!):** Restore two-tone architectural contrast on `machined=True` nacelle slabs (`('shade', 'shade2')` alternating long bays, NOT the old thin-pinstripe 3-tone pattern, with `gunv` ribs and `violet` forward mount collar) and tame `c.edge` wear on the 24-sided staves so the wireframe birdcage look disappears.
  3. **Drive bells:** Darken the `bell` exterior zone base from bright `gunv` `(36,32,44)` down to dark obsidian-gunmetal (`shade`/`shade2` value range `(18,15,26)`, `rough 0.42`, `metal 0.30`, `wear 0.20`) so the twin bright violet-white `E15_corona_exit` rings pop sharply like an eclipse rim at both cam 26 and cam 170.
- **Done when:** Stern assembly reads as dark, heavy, precision-machined propulsion framing crisp glowing eclipse rings, matching `E15-E_full.png`.

### Rank 7 (P2): Verify Detail Floor Margin & Guardrails (Stage 5 + Cam 26 / Cam 170)
- **Target stage 5 4096 detail floor (`detail_check.py`):**
  - `albedo contrast`: raise from `0.412` (barely passing `0.400`) to **`>= 0.44`** (issue #1423 target `>= 0.43`), earned from multi-zone value contrast (`shade` vs `shade2` vs `violet`/`mauve` vs `gunv` vs `sglass` vs `dark`) and real geometric AO, never noise camo or woodgrain pinstripes.
  - `normal relief`: hold **`>= 1.50 deg`** (floor `0.88`), earned from real cut panel shoulders, recessed service bays, bevelled collars, louvers, and subtle micro-machining.
  - `roughness spread`: raise from `0.136` (floor `0.110`) to **`>= 0.165`**, earned from real material separation (`0.10` smoked glass vs `0.28` satin anodized alloy vs `0.38` matte heat-shield vs `0.88` dark recesses).
- **Non-negotiable run 16 keepers (must NOT regress):**
  - Zero Perlin/peen camo blotches.
  - Continuous unbroken violet hoop rim lines at cam 170.
  - Zero cam 170 grey crown cap (`extras: {"coat": 0.0}` preserved) and zero pure-white mandible bevel dashes.
  - Solid proud nacelle slabs (`solid=0.018`), zero black z-fighting strips.
  - `audit.json` `PASS` (0 problems, 0 guns into ship, break lines respected).

---

## 6. Diagnostic Crops

- `contrib/neon/reviews/gatehouse_exterior_material_1207_crop_zones.png` (1140x444, native 1:1 cam 26 with all 7 surface zones annotated)
- `contrib/neon/reviews/gatehouse_exterior_material_1207_crop_vs_concept_zenith.png` (1316x680, native 1:1 E15 fore/aft vs Concept `E15-E_full.png` vs Zenith `D21_23`)
- `contrib/neon/reviews/gatehouse_exterior_material_1207_crop_c170_and_2916.png` (1200x640, cam 170 battle distance E15 vs Zenith + approved #2916 `FS-deathless` reference)
