# Visual Sweep Review (Dec 6 2026)

Reviewed by: Neon (Gemini visual review)
Issue: #2982
Repo base checked: `main` `00cb28ce` (code cross-check on `codex/issue-2966` `3f28e1b7` for item 1)
Image source: `rcbailey12/voidsworn-relay` (`pc-out-*` branches listed per item)
Standards applied: Ryan's one-model rule (damage, materials, exterior, and fine detail come from real ship geometry, kit, and hull finish, never faked paint or separate shaders) and R551 (panels, seams, and tiling fit the hull shape with no odd gaps or sliver plates).

## Summary Verdicts

| # | Item | Relay Branches | Verdict | One-Line Read |
|---|------|----------------|---------|---------------|
| 1 | **2966 r4 Sunward interior pilot** (V16_37) | `pc-out-2966r4b`, `pc-out-2966r4` | **FIX FIRST** | Flat untextured constant core emission creates blocky orange patches; soft 1024 procedural trim and un-beveled boxes blur interior ridges; torn inner skin and breach teeth read as flat grey/white paper. |
| 2 | **2851 Sunward hull surfaces** (V16_37, V17_37) | `pc-out-2851r18`, `pc-out-2851r15` (`pc-out-2851r17` missing) | **FIX FIRST** | Hammer V17_37 control passes, but Vigil V16_37 (r15 and r18) violates R551 with large bald untiled aft and bow gaps and uses uniform square tiles instead of Hammer's forged strakes. |
| 3 | **2964 Glasswright weapons r7** (I8_37, I15_11, I16_11) | `pc-out-2964r7` | **FIX FIRST** | Dorsal black bake streaks and blue rib bleed-through remain on I8_37 (plus dorsal smudge on I16_11); I15_11 knot sits on a clunky bare cylinder; white-on-white Iris tips are unreadable at cam 26 and barely readable at cam 60. |
| 4 | **1412 Navy escorts r5** (H7_23 vs H8_23, H10_23) | `pc-out-1412r5` | **FIX FIRST** | Cordon H8_23 matches Meridian H10_23 cleanly, but Picket H7_23 has blotchy, concrete-like deck mottling, soft seams, weak UV coverage (0.432), and lacks the crisp blue bow glow. |
| 5 | **2908 Sunward break fireball** (r1, r2) | `pc-out-2908r1`, `pc-out-2908r2` | **FIX FIRST** | r1 is a muddy smoky cloud; r2 fixes initial core heat at +0.1 s but reads as a flat 2D swirling ribbon card and fades out almost completely by +0.3 s. |
| 6 | **1423 Eclipse battleship E15** (r8, r9) | `pc-out-1423r8`, `pc-out-1423r9` | **FIX FIRST** | Blocked with zero pictures: r8 failed ship bake/export, and r9 passed ship build but crashed `look_bench` with `no built hull file for deathless|Battleship`. |
| 7a | **2916 faction trims r2** (concept paint-overs) | `pc-out-2916r2` | **FIX FIRST** | Hegemony and Deathless directions are solid; Ithar's painted highlight glints and Corsair's flat repair patches break the one-model rule; Chorus pores are nearly invisible. |
| 7b | **2958 Chorus sac aim r3** (B21_11) | `pc-out-2958r3` | **PASS** | All three flank sacs slew smoothly across both travel limits, stay solidly seated in the hull, and launch acid thorns cleanly aligned with the aimed sac orifice. |

---

## 1. 2966 r4 Sunward Interior Pilot (Top Priority)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2966r4b` (`close_20261205_r4_3f28e1b7`, `codex/issue-2966` `3f28e1b7` vs installed `2866 r8` `79a9fb7d`, fov 10 cams 26 and 60: `split_fore`, `split_aft`, `breach` frames and before/after pairs) and `pc-out-2966r4` (`pilot_20261205_r4_3f28e1b7`, fov 20 death and breach stills and pairs).
- **What works:** Opening the split mouth (`open_bay = true`) and replacing solid room envelopes with real decks, passages, and bulkhead frames is the right structural direction. In `c2966_V16_37_breach__c26.png`, you can actually look past the breach rim into real interior depth.

### Specific problems (where in the frame)

1. **Plain, flat, blocky orange glow surfaces:**
   - `c2966_V16_37_split_aft__c26.png` and `c60.png` (top-center and top-left): exposed reactor/core cylinders read as bright, flat, unshaded orange squares peeking through dark containment blocks (a crude black-and-orange checkerboard with zero metallic texture, roughness, or heat gradient).
   - `c2966_V16_37_split_fore__c26.png` (bottom-right, around the torn starboard thruster nacelle): flat, unshaded solid orange-peach polygons glowing like flat paint.
   - `c2966_V16_37_split_fore__c60.png` and `d2966_V16_37__c26.png` (upper-right stern cavity): uniform amber-orange light and flat emission wash out the bare interior walls and floors, killing shadow and material contrast.
   - `c2966_V16_37_split_fore__c26.png` (center-right open split cavity) and `c2966_V16_37_breach__c26.png` (bottom-center breach hole): straight, flat parallel orange lines cross dull brown interior decks.
2. **Blurry, low-detail ribs and ridges:**
   - `c2966_V16_37_split_fore__c26.png` (center-right inside the open hull split): the ribbed interior floor, ceiling, and bulkhead ridges look soft, muddy, and blurred directly alongside the sharp, riveted exterior armor plates.
3. **Flat untextured grey/white torn rims and inner shell:**
   - `c2966_V16_37_split_fore__c26.png` (lower-left and center-bottom detached bow shards): large, smooth matte-grey flat triangles with jagged black holes and zero panel or rivet detail.
   - `c2966_V16_37_breach__c26.png` (bottom-center breach collar): bright, pale-grey/white faceted triangular teeth ring the breach opening, reading like folded paper rather than thick dark Sunward iron.

### Root causes (observed in pixels and verified in `3f28e1b7` / `main`)

1. **Flat constant core emission (OBSERVED):** In `tools/blender/kits/shared/interior_trim.py:268-269`, `trim_material()` writes a single uniform `Emission Color` (`ember_rgb`) at `Emission Strength = 4.0` (`tools/blender/kits/voidsworn/stack.py:507`, `godot/fx/faction_looks.json:11`) directly onto the Principled BSDF with no emission texture, normal modulation, or AO masking. Every exposed core face becomes a flat orange light bulb.
2. **Low-frequency procedural trim + grazing box-UV blur + un-beveled boxes (OBSERVED):** `interior_kit.py:34,745` box-projects `TILE = 0.055 * L` onto a single 1024x1024 procedural `panels` trim (`interior_trim.py:25,48-95`) with `panel = 8` (128 px per panel), soft 3.2 px seam ramps, Gaussian-blurred cavity AO (`_blur(h, 3.0)` and `_blur(h, 10.0)`), soft low-frequency grime (`_noise(1024, 20.5)`), and uniform 1D horizontal `strip` light lines (`every = 4`, `strength = 1.5`). At FOV 10 looking obliquely down the open hull throat, normal-mapped fake ribs and conduits blur out via mip/anisotropic filtering, while `open_room()` uses sharp, un-beveled `box()` primitives that lack crisp edge specular highlights.
3. **Pale, under-detailed cut edges and backing (OBSERVED):** In `godot/fx/fx_death.gd:282-291`, the `SLAG` shader drops `trim_weight` to `0.32` and `METALLIC` to `0.0` on `backing`, while `voidsworn` `wound.rim_metal` (`[0.62, 0.6, 0.58]`) and `interior.roles.cut_edge` (`[0.28, 0.255, 0.22]`) are far lighter than the dark exterior forged iron. Unbaked solidify inner-skin faces also expose smooth flat grey triangles when torn away.

### What a fix looks like

- **Break up core emission with real material and geometry detail:** Replace the constant `Emission Color` on `core` with a dedicated furnace/reactor emission map (dark structural containment bands, narrow recessed hot slits, molten core gradient modulated by AO and roughness) behind finer beveled containment cages, so exposed cores never read as flat orange blocks.
- **Sharpen interior ridges and kill the blur:** Increase interior trim resolution to 2048x2048 (or tighten `TILE` with higher-frequency panel seams, 1-2 px crisp grooves, and fine mechanical/rivet detail, removing the heavy Gaussian grime blur). Add real beveled 3D ribs, deck stiffeners, and localized recessed lamp housings instead of flat 1D painted orange `strip` lines.
- **Match cut edges and inner skin to Sunward iron:** Darken and roughen `cut_edge` and `rim_metal` toward dark forged iron with thin hot/bare specular edges (never bright pale-grey triangles), and give inner-shell / backing faces full metallic and normal-mapped iron finish so detached shards belong to the same hull as the exterior.

---

## 2. 2851 Sunward Hull Surfaces (r18, r15; r17 missing)

- **Verdict:** **FIX FIRST** (Hammer `V17_37` control **PASS**; Vigil `V16_37` r15 and r18 **FIX FIRST**; `pc-out-2851r17` **MISSING** on relay)
- **Sources checked:** `pc-out-2851r18` (`r2_20261205_063803`, `863777d0`: `V16_37_installed_r18_hammer_c26_full.png`, `V16_37_after_c26_full.png`, `V16_37_lowerflank_installed_over_r18_c26_full.png`, `V17_37_hammer_installed_over_r18_c26_full.png`, `07_V16_37.png` cam 170) and `pc-out-2851r15` (`r2_20261205_030824`, `185757d5`: `V16_37_installed_r15_hammer_c26_full.png`, `V17_37_hammer_installed_over_r15_c26_full.png`). `pc-out-2851r17` does not exist on `rcbailey12/voidsworn-relay`.

### Specific problems (where in the frame)

1. **Direct R551 violations (large bald untiled hull gaps) on Vigil `V16_37`:**
   - **Aft upper flank** (`V16_37_after_c26_full.png` left side, around the three vertical vents back to the engine bell): wide, smooth, completely bare clay-grey hull area. The midship tile grid stops abruptly left of the fourth frost lamp, leaving two isolated floating tiles near the vents.
   - **Bow taper cone** (`V16_37_after_c26_full.png` right side, forward of the three horizontal bow armor bars up to the ram collar): large smooth untiled grey wedge where the rectangular tile grid cuts off instead of tapering to fit the bow.
   - **Lower flank** (`V16_37_lowerflank_installed_over_r18_c26_full.png` bottom): switches abruptly from 3 to 4 oversized smooth pale plates aft of the guns, to tiny vertical ticks under the gun sponson, to mismatched small rectangles forward of the front gun.
   - **Dorsal spine hump and spire pedestal**: smooth, bare grey bands with almost no plating.
2. **Plate language mismatch vs target Hammer `V17_37`:**
   - In `V16_37_installed_r18_hammer_c26_full.png`, the installed Hammer (bottom) has long, heavy, continuous fore-to-aft forged strakes with strong plate-to-plate dark iron value steps, crisp recessed seams, and clean tapering into the bow.
   - Vigil r18 (middle) covers its midship flank with repetitive rows of small square/vertical-rectangle cushions ("bathroom tiles / keycaps") with shallow relief and uniform mid-grey tone. Visually, Vigil barely moved between r15 and r18.
3. **Hammer `V17_37` control (`V17_37_hammer_installed_over_r18_c26_full.png`):** Rebaked r18 Hammer preserves the installed Hammer's long forged strakes, value contrast, and bow taper cleanly.

### Likely cause

- Fixed-size rectangular tile stamping on `V16_37` rejects any tile that collides with a fitting (aft vents, frost lights, gun sponson, bow bars) or approaches the curved bow taper, leaving bald untiled faces (R551 failure). The Vigil sheet/kit pass also uses short square tile aspect ratios and shallow relief rather than Hammer's long longitudinal forged strakes trimmed cleanly to each hull bay and structural frame.

---

## 3. 2964 Glasswright Weapons r7

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2964r7` (`proof_20261205_r7_e934cfb6`, `codex/issue-2964` `e934cfb6` vs r6 `241894a1`: all `black_patch_pairs`, `I8_37_O1_rearseam_strip6.png`, `lance_iris` closed/open c60 stills for `I8_37` and `I15_11`, `cam26` midfire stills, `cam170/I8_37_battle__c170.png`).

### Specific problems (where in the frame)

1. **Dorsal black streaks, flecks, and blue rib bleed-through on `I8_37` (and dorsal smudge on `I16_11`):**
   - `black_patch_pairs/I8_37_O1_rest__c60_before_after.png` (right panel) and `I8_37_O1_rearseam_f071_before_after.png`: thick black bands still run along the dorsal pearl-white ribbons above and behind the O1 knot mount (top-center-right).
   - Middle-left white ribbon on `I8_37` r7 shows a new noisy stippled band of dark flecks running along the rib crest.
   - Upper-middle white rib right of center (above the blue glass cell) shows four sharp **jagged blue triangles** poking through the lower edge of the white rib.
   - `black_patch_pairs/I16_11_O1_rest__c60_before_after.png`: a wide black smudge band still crosses the dorsal white pearl spine around the O1 knot mount.
2. **`I15_11` knot base:**
   - `black_patch_pairs/I15_11_O1_rest__c60_before_after.png` and `I15_11_lance0_iris_closed__c60.png` (center, between twin hulls): the O1 knot rests on a stubby, plain, unblended cylindrical grey-beige stump sticking straight out of the hull bridge (with a second matching bare stump aft-left). It reads like a clay pipe jammed into the ship rather than a sculpted Glasswright pearl socket woven from the hull ribs.
3. **Iris readability:**
   - `lance_iris/I8_37_lance0_iris_closed__c60.png` vs `open`, and `I15_11_lance0_iris_closed__c60.png` vs `open`: even at `c60` fov 14, closed vs open is barely perceptible (a thin faint grey hairline inside a solid white spike). On `I8_37_lance0_iris_open__c60.png`, only the upper prong parts slightly and the thin pale beam starts slightly ahead of the muzzle.
   - `cam26/I8_37_iris_midfire__c26.png`, `I15_11_iris_midfire__c26.png`, and `cam170/I8_37_battle__c170.png`: the Iris mechanism is completely unreadable at combat zoom and battle distance.

### Likely cause

- **Black streaks/flecks and blue teeth:** Stage 5 Cycles bake ray-cage self-intersection, zero-hit black rays, and AO bleed where curved pearl ribbons sit too close to or slightly intersect the underlying glass shell, plus minor geometry interpenetration along the blue-cell rib edge.
- **`I15_11` knot base:** Simple un-sculpted cylinder primitive pedestal without a flared/woven organic calyx collar blending into the hull ribs.
- **Iris readability:** White-on-white identical albedo between the outer barrel shroud and iris petals, small petal travel angle, and no dark recessed aperture collar or glowing internal crystal focus core revealed when the petals open.

---

## 4. 1412 Navy Escorts r5 (Picket H7_23 vs Cordon H8_23 and Meridian H10_23)

- **Verdict:** **FIX FIRST** (Cordon `H8_23` holds up cleanly alongside Meridian `H10_23`; Picket `H7_23` fails deck and flank finish)
- **Sources checked:** `pc-out-1412r5` (`pilot_20261205_r5_b3f01167`, `codex/issue-1412` `b3f01167`: `H7_H8_H10_c26_samebox.png`, `H7_H8_H10_c170_samebox.png`, individual `H7_23`, `H8_23`, `H10_23` cam 26 crops, and `crops/detail_floor.json`).

### Specific problems (where in the frame)

1. **Blotchy, concrete-like deck mottling on Picket `H7_23`:**
   - `H7_23_c26_crop.png` and `H7_H8_H10_c26_samebox.png` (left panel, entire dorsal deck and starboard flank): instead of Meridian's clean, crisp architectural steel-grey panels seen on `H10_23` and `H8_23`, Picket's upper deck looks like dirty, mottled wet charcoal concrete with large low-frequency dark/light blotches smeared across the surface.
2. **Soft, washed-out panel seams and streaky flanks:**
   - Deck panel lines on `H7_23` are faint and drowned out by the blotchy grime noise. Along the starboard sloped flank, steel-blue accent tiles and armor plates look smeared and streaky compared to the crisp flush armor blocks on `H8_23` and `H10_23`.
3. **Missing signature Meridian blue bow glow:**
   - Both `H8_23` and `H10_23` read immediately as Meridian ships from their bright glowing blue bow bays; `H7_23`'s bow recess (lower-left tip) shows only dark grey/white louvers with almost no blue light, making it read darker and dirtier at both cam 26 and cam 170.

### Likely cause

- Low UV packing efficiency (`covered_share: 0.432` in `crops/detail_floor.json`, leaving more than half the texture atlas unused on a smaller hull) reduces effective texel density, while large low-frequency procedural grime/mottle noise was used to barely clear the `0.13` albedo detail floor (`measured: 0.1304`) instead of crisp modeled plate geometry, tight panel grooves, and clean per-plate value steps.

---

## 5. 2908 Sunward Break Fireball (r1 and r2)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2908r1` (`look_20261205_r1_d8257237`, `d8257237`) and `pc-out-2908r2` (`look_20261205_r2_fa28b2e1`, `fa28b2e1`), BEFORE (`3f28e1b7`) vs AFTER pairs for `V16_37` and `V17_37` at split `+0.1 s` and `+0.3 s`, cams 26 and 170.

### Specific problems (where in the frame)

1. **r1 (`pc-out-2908r1`) reads as a muddy, smoky gas cloud:**
   - `d2908_V16_37_t01__c26_before_after.png` and `t03__c26`: enlarged swirling peach-tan gas cloud lacks incandescent fire core and obscures the split with dull soft smoke.
2. **r2 (`pc-out-2908r2`) reads as a flat 2D swirling ribbon card at `+0.1 s`:**
   - `d2908_V16_37_t01__c26_before_after.png` and `d2908_V17_37_t01__c26_before_after.png` (right panels): initial white-hot core brightness is much better than r1 (and reads better at cam 170), but the blast silhouette has long, thin, S-shaped cream smoke tendrils curling out from a pinched center. The same distinctive pinwheel card shape repeats visibly across both Vigil and Hammer; on `V17_37`, the translucent beige card washes flatly across the midship deck while the bright center sits off-center near the upper port edge.
3. **r2 vanishes prematurely by `+0.3 s`:**
   - `d2908_V16_37_t03__c26_before_after.png` and `d2908_V17_37_t03__c26_before_after.png` (right panels): by `+0.3 s`, the fireball has almost completely disappeared, leaving only a faint brown ghost smudge instead of a billowing orange-ember expansion and hot roll-off. (On `V16_37` t03, the exposed split face also shows the same blocky flat-orange interior squares flagged in item 1.)

### Likely cause

- The Mantaflow flipbook card (`DEATH_FLIPBOOK`) has a strongly recognizable swirling-ribbon vortex silhouette rather than a dense, multi-lobed volumetric detonation, and r2's opacity/lifetime curve decays too steeply so the fireball dies before `+0.3 s`. Needs a fuller, billowing fireball flipbook (or layered core + outer rolling plume/ember burst with varied rotation) and a longer bright-to-ember decay envelope past `+0.3 s`.

---

## 6. 1423 Eclipse Battleship E15 (r8 and r9)

- **Verdict:** **FIX FIRST (BLOCKED: NO PICTURES PRODUCED)**
- **Sources checked:** `pc-out-1423r8` (`pilot_20261205_r8_7bcb0fe3` and `pilot_20261205_r8b_19ca9824`) and `pc-out-1423r9` (`pilot_20261205_r9_41156167`: `README.txt`, `pilot_result.txt`, `bench_status.txt`, `bench_after_bench.txt`, `ship_E15/detail_check.json`).

### Specific problems

- **Zero rendered images were produced in either branch** (`0 of 2 sheets`).
- **`pc-out-1423r8`:** `ship_E15` failed before export (albedo contrast `0.359` vs Eclipse `0.400` floor on r8; no new GLB written on r8b).
- **`pc-out-1423r9`:** `ship_E15` passed all seven recipe stages (`normal: 1.00`, `albedo: 0.408` vs `0.400` floor, `rough: 0.189`, `covered_share: 0.486`), but `look_bench` exited with code 3 before rendering:
  `[look_bench] LOOK_BENCH placeholder hull: no built hull file for deathless|Battleship`.

### Likely cause

- The pilot slot manifest merge (`merge1423.py`) or `ship_assets` lookup did not register `E15` under `deathless|Battleship` for `look_bench`. Fix the manifest/class wiring and re-run `look_bench` so E15 can be visually compared against concept `E15-E` and Zenith `D21_23`.

---

## 7. 2916 Faction Trims r2 and 2958 Chorus Sac Aim r3

### 7a. 2916 Faction Trims r2

- **Verdict:** **FIX FIRST** (concept paint-over direction check; labeled `concept paint-over, not in game`)
- **Sources checked:** `pc-out-2916r2` (`r2_eee38fbc`: all 5 `FS-*-sheet.jpg` and `FS-*-after-full.jpg` pairs).

#### Specific problems (where in the frame)

- **`FS-hegemony` (`H10_23`) and `FS-deathless` (`D21_23`):** Good, restrained direction. Meridian's blue-white window rows and subtle blue-steel seam inlays, and Eclipse's violet port rows and crisp band edge lines, add scale at cam 26 without cluttering cam 170. Ready to guide kit implementation.
- **`FS-ithar` (`I15_11`, `FS-ithar-after-full.jpg`):** Barely distinguishable from BEFORE, and the "soft glints at their joins" are painted white airbrush sparkle dots sitting on top of the pearl ribs. That violates the one-model rule: specular glints must come from real recessed metallic silver filigree/inlay channels catching scene light, never painted highlight spots.
- **`FS-chorus` (`B21_11`, `FS-chorus-sheet.jpg`):** Muted plum pores in ridge folds and plate-edge translucency are almost invisible even at cam 26 and completely invisible at cam 170.
- **`FS-corsair` (`C14s_23`, `FS-corsair-after-full.jpg`):** Dim red markers and small welded repair plates barely register against the busy hull and read as flat painted dots/stickers rather than modeled overlapping scrap plates with weld seams.

#### Likely cause

- Overly cautious 2D paint-over overlays, plus faking specular highlights (`ithar`) and welded patches (`corsair`) in 2D paint instead of specifying physical kit geometry and PBR roughness/metallic contrast.

### 7b. 2958 Chorus Sac Aim r3

- **Verdict:** **PASS**
- **Sources checked:** `pc-out-2958r3` (`clip_20261204_r3_26eb79bb`, `codex/issue-2958` `26eb79bb`, `B21_11` on private C1+A3b preview GLB: `first_limit.png`, `first_shot.png`, `second_limit.png`, `first_shot_c60_t1.533s_f046.png`, and sequence frames `f005`, `f046`, `f088`, `f090`, `f125`/`f130` at cams 26 and 60).

#### Assessment

- **What works:** All three flank sacs track cleanly from the right travel limit (`first_limit.png`, `f005`) to the left travel limit (`second_limit.png`, `f090`, `f125`). Every sac remains solidly seated in the hull flank throughout the sweep with no floating base, gap, or detachment. On both right-side (`first_shot.png`, `f046`) and left-side (`f088`, `f090`) shots, the acid thorn projectile launches straight along the aimed sac's orifice axis with a clean bile puff at the mouth.
- **Non-blocking notes:** The smooth glossy tan hull skin and hard shadow crease at the sac base belong to the unsegmented C1+A3b preview GLB (not the aim code), and should blend naturally on the final segmented Chorus hull bake.

---

## Not Checked

- `pc-out-2851r17`: branch does not exist on `rcbailey12/voidsworn-relay` (reported as missing).
- `pc-out-1423r8` and `pc-out-1423r9`: no rendered images exist because both runs failed before `look_bench` produced frames.
- `pc-out-2958r3`: no cam 170 capture was present in the branch (only cams 26 and 60).
- `pc-out-2916r2`: contains 2D concept paint-overs only, not baked in-game ships.
- Audio files and MP4 video playback were not checked (stills and frame sequences reviewed directly).
