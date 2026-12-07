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
- **Sources checked:**
  - `pc-out-2966r4b` (`close_20261205_r4_3f28e1b7`, `codex/issue-2966` `3f28e1b7` vs installed `2866 r8` `79a9fb7d`, fov 10 cams 26 and 60: `split_fore`, `split_aft`, `breach` frames and before/after pairs, plus 1:1 native-pixel crops of the `1920x1178` `c2966_V16_37_split_fore__c26.png` render).
  - `pc-out-2966r4` (`pilot_20261205_r4_3f28e1b7`, fov 20 death and breach stills and pairs).
  - Ryan's phone screenshot (`ryan_screenshot_2966_V16_37_split_fore_c26.png`, `864x1923`, showing the `c2966_V16_37_split_fore__c26.png` AFTER half scaled to roughly `864x530`, about 45 percent linear scale).
- **Render vs phone scaling verdict:** **The blur and flat orange are in the native 1920x1178 render itself, not just phone scaling.** Phone downscaling softens the thin orange trim stripes slightly, but 1:1 native crops of the full-resolution relay PNG show every single defect Ryan called out (blurry interior ridges and lines, plain flat peach-orange glow patches, and flat untextured broken bow faces with black triangular z-fighting).
- **What works:** Opening the split mouth (`open_bay = true`) and replacing solid room envelopes with real decks, passages, and bulkhead frames is the right structural direction. In `c2966_V16_37_breach__c26.png`, you can actually look past the breach rim into real interior depth.

### Specific problems (where in the frame, confirmed at 1:1 native pixels)

1. **Lower-middle exposed interior (orange-lit ribs and open bay, `c2966_V16_37_split_fore__c26.png`):**
   - **Blurry orange lines and ridges:** At 1:1 pixels, the parallel orange-tan lines running down the open bay floor and ceiling are softly feathered 1D painted stripes (`interior_trim.py` `strip` emission) sitting on flat planes with zero lamp housings or beveled geometry, reading as blurry highlighter strokes.
   - **Soft, muddy, low-contrast deck and wall plating:** Right next to the crisp riveted dark iron exterior hull (upper left of the bay), the interior deck panels and warm brown-orange lower-right floor squares have soft blurred seams and almost no micro-surface roughness or metal grain.
   - **Pale untextured flaps and breach teeth:** A bright, completely flat pale-grey vertical bulkhead flap juts out at the bottom of the open bay, and jagged flat-shaded pale-grey triangular teeth ring the upper split edge and the breach hole (`c2966_V16_37_breach__c26.png`).
2. **Lower-right orange glow (`c2966_V16_37_split_fore__c26.png` bottom-right, plus `split_aft` top-center/left and `split_fore__c60` upper-right):**
   - At 1:1 pixels around the detached lower-right broadside gun mount and lower flank, a hard-edged, jagged, completely flat peach-orange patch (`#f8b672` blown-out tone) wraps directly over the gun barrel and torn mount with stair-stepped edges, zero texture, zero metallic shading, and zero molten gradient.
   - In `c2966_V16_37_split_aft__c26.png` (top-center and top-left), exposed reactor/core cylinders read as giant flat unshaded orange squares between dark containment blocks. In `split_fore__c60.png` (upper-right stern cavity), uniform amber light washes out bare interior box walls.
3. **Broken bow section at lower left (`c2966_V16_37_split_fore__c26.png` lower-left):**
   - At 1:1 pixels, the torn bow face is made of large, smooth, flat-shaded dark grey low-poly triangles with sawtooth edges and zero armor plating or normal relief.
   - Across the middle of that broken bow piece, a flat light-grey interior plate (showing faint straight `strip` lines) is **z-fighting / coplanar-clipping against pitch-black faces right behind it**, punching jagged black triangular cutouts straight through the wall.

### Root causes (observed in pixels and verified in `3f28e1b7` / `main`)

1. **Missing anisotropic filtering in the `INTERIOR` shader (OBSERVED, primary blur cause):** In `godot/fx/fx_shaders.gd:3324-3330`, `base_tex`, `base_em_tex`, `base_normal`, and `base_orm` omit `filter_linear_mipmap_anisotropic` (unlike `SLAG` in `godot/fx/fx_death.gd:173-174`, which has it). In Godot 4, samplers without that hint fall back to isotropic trilinear mipmapping, which severely blurs textures and normal maps viewed at oblique grazing angles down the open hull throat.
2. **Low-frequency procedural trim + shader contrast flattening + un-beveled boxes (OBSERVED):** `interior_kit.py:34,745` box-projects `TILE = 0.055 * L` over a 1024x1024 procedural `panels` trim (`interior_trim.py:25,48-95`) with `panel = 8` (128 px per panel), soft 3.2 px seam ramps, Gaussian-blurred cavity AO (`_blur(h, 3.0)` and `_blur(h, 10.0)`), low-frequency grime (`_noise(1024, 20.5)`), and feathered 1D `strip` light lines (`every = 4`, `strength = 1.5`). Then `godot/fx/fx_shaders.gd:3503-3507` clamps and flattens exposed interior albedo contrast (`relief = 0.22` walls, `0.52` decks/frames) against a flat `section_colour` base, while `open_room()` builds un-beveled `box()` primitives with no crisp edge highlights.
3. **Flat constant core emission and unmodulated cut-heat glow (OBSERVED):** `tools/blender/kits/shared/interior_trim.py:268-269` wires a uniform untextured `Emission Color` (`ember_rgb`) at `Emission Strength = 4.0` (`tools/blender/kits/voidsworn/stack.py:507`, `godot/fx/faction_looks.json:11`) directly to `core`, while cut/hit emission (`godot/fx/fx_shaders.gd:2138`, `fx_death.gd:277`) clips high-heat zones into flat desaturated peach-orange polygons with hard edges over the detached gun/hull mount.
4. **Coplanar inner-shell z-fighting and pale cut edges (OBSERVED):** On the lower-left broken bow, the interior wall/liner sits coplanar with dark hull/backing geometry (causing black triangular cutouts), while `SLAG` drops `trim_weight` to `0.32` and `METALLIC` to `0.0` on `backing` (`fx_death.gd:282-291`) and `voidsworn` `wound.rim_metal` (`[0.62, 0.6, 0.58]`) and `cut_edge` (`[0.28, 0.255, 0.22]`) sit far too bright for dark forged iron.

### What a fix looks like

- **Add `filter_linear_mipmap_anisotropic` to all four samplers in `godot/fx/fx_shaders.gd:3324-3330`** (`base_tex`, `base_em_tex`, `base_normal`, `base_orm`) and stop over-flattening exposed interior albedo contrast in `fx_shaders.gd:3503-3507`.
- **Replace soft 1024 trim and 1D painted `strip` lines with crisp detail:** Move interior trim to 2048x2048 (sharp 1-2 px grooves, crisp bolts/grilles, remove heavy Gaussian grime blur), add real beveled 3D ribs and recessed physical light housings instead of feathered 1D orange stripes.
- **Texture and modulate all orange glow surfaces:** Replace constant `core` emission with a dark-ribbed furnace/slit emission map modulated by AO and roughness, and soften/texture the cut-edge heat mask so it never paints a hard-edged flat peach-orange blob over detached guns or hull mounts.
- **Fix broken-bow z-fighting and dark iron rims:** Separate or cull overlapping inner-liner faces against the solidify shell to eliminate the black triangular cutouts on the broken bow, give inner backing full forged-iron metallic/normal relief, and darken `cut_edge` and `rim_metal` to match Sunward iron.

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

---

## Round 2 (Dec 6 2026 Follow-Up)

Added per follow-up request on #2982 (newest branches first). Same standards: Ryan's one-model rule and R551.

### Round 2 Summary Verdicts

| # | Relay Branch | Issue / Stage | Verdict | One-Line Read |
|---|--------------|---------------|---------|---------------|
| R2-1 | `pc-out-2908r3` | 2908 r3 (`a1d76b0b`, Sunward break fireball) | **FIX FIRST** | Nearly identical to r2: `+0.1 s` still shows the wispy swirling ribbon card and `+0.3 s` still vanishes completely at cam 26 and cam 170. |
| R2-2 | `pc-out-2886cap` | 2886 (`main` `0705d557`, 6-faction hit/wound/death) | **FIX FIRST** | Giant smooth featureless white/violet circular airbrush orbs swallow Hegemony and Deathless deaths; Corsair has a flat orange oval; Chorus death stays intact without rupturing. |
| R2-3 | `pc-out-2866r8close` | 2866 r8 (`79a9fb7d` vs r3, 5-faction interior close-ups) | **FIX FIRST** | Removes r3's fake wallpaper grids but leaves flat untextured putty-grey/tan cardboard caps across H10, V16, and D21, plus hollow flat-grey tubes and pixelated exterior tear checkers on I15. |
| R2-4 | `pc-out-cohesion1204` | Dec 4 cohesion pilot sheet (`sheet_20261204_2358_r13`) | **FIX FIRST** | Clear value/material break between weathered metal ships vs chalk-white clay station/shipyard (`2924 r6`) and smooth unsegmented Chorus `C1+A3b` shell, plus orb deaths and missing S2 hit cell. |
| R2-5 | `pc-out-2924r6` | 2924 r6 (`ba5de4dc`, neutral shipyard S2/S2w and station T2) | **FIX FIRST** | Clean geometry and anchors, but bright unweathered chalk-white clay surfaces clash beside V17_37 and H10_23, and `station_T2_broken` shadow faces crush to near-black. |
| R2-6 | `pc-out-2914r3` | 2914 r3 (`3b7b4ed8`, I15_11 G3s lattice proof) | **FIX FIRST** | Blocked with zero pictures: `proof_log.txt` failed pre-render check (`need G3s at the pinned #2894 tip and current descendant, with new geometry and unchanged fitted points`). |
| R2-7 | `pc-out-2894r7cmp` | 2894 r4 vs r7 (`cmp_20261204_r4_r7`, Chorus comparison) | **FIX FIRST** | Blocked with zero pictures and no README: `C1+A3b/stage5` paint bake exited with status 1 before rendering. |
| R2-8 | `pc-out-2910r2` | 2910 r2 (`8006a3ae`, Sunward V16/V17/V18 review bake) | **FIX FIRST** | Regresses Hammer V17_37 and Hearth V18_51 from clean forged strakes into noisy waffle-iron grating with an oversized orange spiky sunburst ornament bolted on the deck; V16_37 keeps R551 gaps. |
| R2-9 | `pc-out-2486r7` | 2486 r7 (`eb41d829`, neutral station T2/outpost/broken) | **FIX FIRST** | Same unweathered matte-clay material problem as 2924 r6, plus faceted circular rings, sharp polygonal shard artifacts poking out of `station_outpost`'s lower wall, and crushed black damage shadows. |

---

### R2-1. `pc-out-2908r3` (2908 r3 Sunward Break Fireball)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2908r3/look_20261205_r2_a1d76b0b` (`README.txt`, `codex/issue-2908` `a1d76b0b` vs `3f28e1b7`, `V16_37` and `V17_37` `+0.1 s` and `+0.3 s` pairs at cams 26 and 170).
- **What is wrong and where in the frame:**
  - Visually virtually unchanged from `2908 r2`. At `+0.1 s` (`d2908_V16_37_t01__c26_before_after.png`, `V17_37_t01__c26`), the core flash is bright, but the same wispy cream S-curve swirling ribbon card silhouette repeats across both ships and washes flatly across `V17_37`'s deck.
  - At `+0.3 s` (`d2908_V16_37_t03__c26_before_after.png`, `V17_37_t03__c26`, `V16_37_t03__c170`), the fireball has still vanished almost completely, leaving only a faint brown smudge in space.
- **Likely cause:** The `a1d76b0b` revision did not fix the active opacity/lifetime drop-off on the Sunward split fireball flipbook path, so late frames still decay to near-zero before `+0.3 s`.

### R2-2. `pc-out-2886cap` (2886 6-Faction Hit, Wound, and Death Capture)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2886cap/cap_20261205_0705d557` (`README.txt`, `main` `0705d557`, all 6 `sheets/<faction>_hit_death_c26.png`).
- **What is wrong and where in the frame:**
  - **Hegemony (`hegemony_hit_death_c26.png`, panels 4-5) and Deathless (`deathless_hit_death_c26.png`, panel 4):** Death splits are swallowed by massive, completely smooth, featureless circular white / white-violet airbrush orbs (Gaussian cotton balls with zero arc filaments, volumetric structure, or texture; panel 5 of Hegemony shows two smaller matching white ping-pong orbs).
  - **Corsair (`corsair_hit_death_c26.png`, panel 4) and Sunward (`voidsworn_hit_death_c26.png`, panels 2 and 4):** Corsair death shows a smooth, featureless orange radial oval; Sunward hit shows a soft Gaussian orange-red glow blob, and death shows the muddy swirling cloud.
  - **Chorus (`chorus_hit_death_c26.png`, panels 4-5):** The cruiser does not visibly rupture or break apart on death, remaining one intact hull with only tiny pale yellow-green dust specks near the flank.
  - **Ithar (`ithar_hit_death_c26.png`):** Cleanest of the six; crystal hull shatters cleanly into prismatic chunks without a smooth Gaussian orb.
- **Likely cause:** Oversized smooth radial flash/glow cards dominating death and hit beats on metal/Eclipse factions (violating volumetric and one-model visual discipline), and under-triggered split/rupture geometry on the Chorus cruiser death.

### R2-3. `pc-out-2866r8close` (2866 r8 Interior Close-Ups vs r3)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2866r8close/close_20261204_r8_79a9fb7d` (`README.txt`, `79a9fb7d` vs r3 `519a8d2f`, all 5 `pairs/*_2866r8_interior_closeup_before_after.png` at cam 26 fov 20, split `+2.0 s`).
- **What is wrong and where in the frame:**
  - Removing r3's fake painted grid wallpaper on cross-sections was the right step, but r8 leaves **flat, smooth, untextured cardboard cut faces**: `H10_23` (upper-right twin stern pods and lower-right hull break are uniform flat putty-grey slabs), `V16_37` (flat yellow-tan stern box, flat smooth grey sawtooth bow, blocky flat orange core squares at bottom-right), and `D21_23` (smooth dark-grey flat caps and clay-grey floating debris lumps).
  - **`I15_11` (Glasswrights):** Broken twin hulls (bottom-left and center-right) open into hollow dark tubes containing jagged flat-grey/white untextured polygons, while the torn exterior collar (right side) shows pixelated orange-and-purple checkerboard squares.
  - **`C14s_23` (Hullbreakers):** Camera framing shows mostly intact exterior plating with 4 pitch-black unlit debris silhouettes floating at left.
- **Likely cause:** Turning off procedural cross-section wallpaper without modeled interiors (`2966`) or crisp textured normal/roughness cap detail exposes raw low-poly `SLAG` cap polygons and unshaded debris pieces.

### R2-4. `pc-out-cohesion1204` (Dec 4 Cross-Faction Cohesion Pilot Sheet)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-cohesion1204/sheet_20261204_2358_r13` (`README.txt` and `cohesion1204_sheet.png`).
- **What is wrong and where in the frame:**
  - **Cross-asset material break:** Rows 1-3 (`V16_37`, `D21_23`, `H10_23` from 2851 r13) share a grounded weathered PBR finish, while rows 6-7 (`Station T2` and `Shipyard S2` from `2924 r6`) stand out as bright chalk-white clay renders with pitch-black shadows, and row 4 (`B21_11` Chorus `C1+A3b`) reads as a smooth, glossy, unsegmented tan shell lacking organic ridge detail.
  - **Damage and coverage gaps:** `D21_23` and `H10_23` wrecks (right column, rows 2-3) show giant circular glow orbs; `I15_11` wreck (row 5 right) exposes flat light-grey circular end-caps; `V16_37` intact (row 1 left) shows the R551 untiled aft/bow gaps; `Shipyard S2 hit` cell is missing (`not rendered`).
- **Likely cause:** Mismatched albedo/roughness weathering targets between neutral structures (`2924`), the smooth `C1+A3b` Chorus shell, and the metal ship kits, plus the radial glow-orb death FX seen in `2886cap`.

### R2-5. `pc-out-2924r6` (2924 r6 Neutral Shipyard S2/S2w and Station T2 Pilot)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2924r6/out_20261204_r6_ba5de4dc` (`README.txt`, `2924r6_ba5de4dc_pilot_bake_not_installed.png`) and `pc-out-2924r6/station_20261204_r6_ba5de4dc` (`README.txt`, `station_T2_compare_26.png`, `station_T2_cam26_native.png`, `station_T2_broken_cam26_native.png`).
- **What is wrong and where in the frame:**
  - **Unweathered chalk-white clay finish:** In `2924r6_ba5de4dc_pilot_bake_not_installed.png` (top-right `CAM 26 S2 work bay` directly above `V17_37` and `H10_23`) and `station_T2_compare_26.png` / `station_T2_cam26_native.png`, the neutral `S2` shipyard and `station_T2` read like untextured white/cream clay renders beside the dark weathered steel of the ships. Lit walkways and cylindrical wall panels blow out to flat matte chalk-white with uniform black grid lines and almost no metal grime, roughness breakup, or tonal panel steps.
  - **Crushed dark side and flat wreck cuts:** `station_T2_broken_cam26_native.png` and the `station_T2` bearing-ring crops crush the shaded side to near-pure pitch black, while `S2w` (row 2 right) shows flat smooth orange-brown cut triangles inside bright white girders.
- **Likely cause:** Neutral structure paint stack base albedo is far too bright and uniform with weak metallic/roughness variation and weathering, combined with high-contrast shadow falloff and no subtle local fill/window life on dark faces.

### R2-6. `pc-out-2914r3` (2914 r3 Glasswright I15_11 G3s Lattice Proof)

- **Verdict:** **FIX FIRST (BLOCKED: NO PICTURES PRODUCED)**
- **Sources checked:** `pc-out-2914r3/out_20261204_r3_3b7b4ed8` (`README.txt`, `proof_log.txt`).
- **What is wrong:** Zero rendered images exist in the branch. `proof_log.txt` ends with:
  `FAILED glasswright-proof: need G3s at the pinned #2894 tip and current descendant, with new geometry and unchanged fitted points`.
- **Likely cause:** The proof gate aborted before rendering because the `3b7b4ed8` branch did not meet the required `#2894` tip ancestry or unchanged fitted-point check.

### R2-7. `pc-out-2894r7cmp` (2894 r4 vs r7 Chorus Look Comparison)

- **Verdict:** **FIX FIRST (BLOCKED: NO PICTURES PRODUCED)**
- **Sources checked:** `pc-out-2894r7cmp/cmp_20261204_r4_r7` (`status.txt`, `bake_log.txt`). No README or image files exist in the branch.
- **What is wrong:** Zero rendered images were produced. `bake_log.txt` shows `C0` finished stage 5 and preview, then `C1+A3b/stage5` failed (`5_paint_bake.bat` exited with status 1).
- **Likely cause:** Stage 5 Blender paint bake failure on the `C1+A3b` Chorus variant stopped the comparison run before any renders were captured.

### R2-8. `pc-out-2910r2` (2910 r2 Sunward Kit Review Bake: V16_37, V17_37, V18_51)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2910r2/r2_sheets` (`README.txt`, `V16_37_2910r2_review_bake_before_after.png`, `V17_37_2910r2_review_bake_before_after.png`, `V18_51_2910r2_review_bake_before_after.png`) and `out_20261204_r2_extra/README.txt`.
- **What is wrong and where in the frame:**
  - **Oversized orange spiky sunburst boss on dorsal decks:** On `V17_37` (center dorsal spine, glaring orange splotch even at cam 170), `V18_51` (center of flight deck), and tucked behind `V16_37`'s spires, a large protruding bronze/orange star ornament reads like a bolted-on trophy badge rather than Sunward forged armor (and clashes with the restrained frost-white decal crest language).
  - **Noisy waffle-iron rib grating regresses Hammer and Hearth:** Comparing BEFORE (left) vs AFTER (right) on `V17_37` and `V18_51`, the clean, heavy forged longitudinal strakes of the installed hulls are overwritten by a busy, high-contrast silver-grey grid of repetitive ribs and frames that breaks silhouette calm at both cam 26 and cam 170.
  - **`V16_37` R551 gaps and missing metadata:** Vigil AFTER still leaves bare untiled areas near the aft vents and bow taper, and `out_20261204_r2_extra/README.txt` reports `queue failed: True` with missing anchor counts.
- **Likely cause:** Kit-wide Sunward surface pass added an overly dense high-contrast rib/frame overlay plus a 3D orange sunburst ornament, overwriting Hammer and Hearth's proven forged strake plating.

### R2-9. `pc-out-2486r7` (2486 r7 Neutral Station T2, Outpost, and Broken Pilot)

- **Verdict:** **FIX FIRST**
- **Sources checked:** `pc-out-2486r7/out_20261204_r7_eb41d829` (`README.txt`, `shots/station_T2_compare_26.png`, `station_T2_cam26_native.png`, `station_outpost_cam26_native.png`, `station_T2_damage.png`).
- **What is wrong and where in the frame:**
  - **Untextured matte-clay material finish:** Slightly lower albedo than `2924 r6`, but `station_T2_cam26_native.png` and `station_outpost_cam26_native.png` still read as flat matte grey clay/plastic with uniform dark black panel lines, zero weathered steel grime, and zero metallic roughness variation.
  - **Geometry artifacts on `station_outpost_cam26_native.png`:** Two sharp, jagged flat-grey polygonal shard/fan artifacts poke awkwardly out of the lower-middle drum gallery wall (lower center-left and lower center-right), and the top circular collar shows visible low-poly segment faceting.
  - **Crushed shadows in `station_T2_damage.png`:** The shaded half of the drum crushes to pitch black with flat bright door frames floating on black, and the tan cylindrical tank on the left looks smooth and plastic.
- **Likely cause:** Same unweathered flat base paint stack as `2924 r6` (lacking metal grime, edge wear, and roughness spread), plus stray/mismatched hull-cut or trim shard geometry on `station_outpost` and insufficient polygon count on large curved station collars.

### Round 2 Not Checked

- `pc-out-2914r3` and `pc-out-2894r7cmp`: no rendered images exist in either branch due to pre-render proof/bake failures.
- `pc-out-2924r6` / `pc-out-cohesion1204`: `Shipyard S2 hit` was not rendered by any existing route.
- `pc-out-2886cap`: raw `c60` and `c170` stills were spot-checked alongside all 6 `c26` hit/death sheets; no audio or video clips checked.
