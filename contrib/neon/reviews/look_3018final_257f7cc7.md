# Neon Look Review: Issue #3018 Final Bake (B21_11, 257f7cc7)

**Verdict: FIX FIRST**

Do not install this bake into `build\godot`. It did **not** build the approved run 2 `C1+A3b` grown satin Chorus shell (`pc-out-3018r2` `c47c2738`). Because `C1+A3b` is still gated behind `R209_LOOK_VARIANT` and was never promoted to the Chorus kit default in PR #3025 (`77f2c509c`), `ship_job.bat` built and exported the old pre-2894 `C0` stock geometry and stock paint stack, rendered through PR #3025's no-clearcoat `godot/render/look.gd`.

- **Issue:** #3018 (Chorus shell: satin fibrous chitin and clean sac mouths; Ryan's R547 "Roll it out" OK at 10:18Z Dec 6 after run 2 `pc-out-3018r2` `c47c2738` Neon PASS)
- **Relay source:** `rcbailey12/voidsworn-relay` branch `pc-out-3018final`, commit `257f7cc7a40e1df628f3f34594180ee97b9bb9b5`, folder `3018final_20261206_1136_414b0fef`
- **Revisions and stage:** Final bake of `chorus_C11` (`B21_11`), NOT installed, built from `main` `414b0fef03f9d65dc6d23e057cc2a9c999b695c8` (includes PR #3025 merged as `77f2c509c`). Export `B21_11.glb` sha256 `aeb2dc191827f22cf621300c31ba6b4358f792654f7996cbbb44a0d9a5fb8467` (cache verified, 18 files match).
- **Images inspected at native resolution (plus 1:1, 2x, and 3x nearest crops):**
  - `final_bake_c26_c170/final_B21_11__c26.png` (1920x1178, cam 26 rest pose, frontier lighting, `ship_look_v2: true`)
  - `final_bake_c26_c170/final_B21_11__c170.png` (1920x1178, cam 170 rest pose, frontier lighting)
  - `ship_B21_11/hero/B21_11_hero_front.jpg` (1920x1080, stage 7 hero front)
  - `ship_B21_11/hero/B21_11_hero_rear.jpg` (1920x1080, stage 7 hero rear)
- **Cross-checked against approved reference:** `pc-out-3018r2` `c47c2738` (`pair_20261206_r2b_e98ec8c8/shots/` and `anchors/B21_11_preview_anchors.png`).

## Standing Tests and Issue Visibility

- **Is the requested change visible?** **No** (for the ship model and paint stack). The approved run 2 `C1+A3b` continuous warm-brown fibrous satin carapace, fused dorsal chitin crest, grown flank sacs with recessed orifices, and ringed chitin bow dome are completely absent. The ship rendered here is the old `C0` segmented grey-beige armadillo hull with stark white dorsal bone spikes, bolted-on flank pods in glowing orange sockets, blotchy pink-red bow flesh, and bright yellow slotted bow mouth grilles. Only the Godot-side clearcoat drop from `godot/render/look.gd` took effect on top of that old `C0` bake.
- **One-model rule:** **FAILS.** Separate white bone dorsal spines sit in collar sockets inside a recessed channel, separate cap-armoured flank sacs plug into glowing orange body sockets under overhanging skirt lips, and an abrupt collar step separates the pink fleshy bow dome from the grey banded midbody.
- **R551 (panels, seams, tiling):** **FAILS.** Hard rectangular collar strap and stepped edge at the starboard bow-to-band junction, bright orange glowing socket seams around every flank sac and along the dorsal groove, and repeating segmented armadillo bands across the hull.
- **R523 (realistic and cinematic, no painted faction colour bands):** **FAILS** on realism and visual cohesion. No painted faction colour bands appear, but stark bright-white dorsal bone spikes, cartoon-yellow slotted bow mouth grates, bright orange socket rings, and the stark pink-flesh-to-grey-band material split break realism and contradict Ryan's Dec 3/Dec 4 Chorus rulings ("no white bone or bright green-yellow ichor", "armour grown into the body", no "tiger stripey" banding).
- **Damage, explosions, and R529 (brief flame then gas, no straight-line sparks):** Not applicable to these intact rest-pose captures (no damage states, weapons fire, or explosions appear in this relay bundle).
- **Blur, texture filtering, z-fighting, flat emission:**
  - **Flat emission:** **FAILS.** Bright, flat yellow-orange stepped/slotted emission fills both bow mouths (`final_B21_11__c26.png`, `final_B21_11__c170.png`), and bright orange-amber emissive rings outline all flank sac sockets and the dorsal spine groove (`B21_11_hero_rear.jpg`, `B21_11_hero_front.jpg`).
  - **Z-fighting:** None observed across the four stills.
  - **Blur and texture filtering:** No Godot mip-blur or filtering bug. Surface texels match the production 2048 map size (`target 2048`), visibly softer on the bow dome and mandible barbs at cam 26 than run 2's 4096 pilot maps.

---

## Problems (Where in Frame and Likely Cause)

### 1. Approved `C1+A3b` grown satin shell and paint stack never ran; bake exported old `C0` stock geometry and paint (BLOCKING)

- **Where in the frame:**
  - `final_bake_c26_c170/final_B21_11__c26.png` (entire hull, center frame), `final_bake_c26_c170/final_B21_11__c170.png` (center hull, confirmed at 3x nearest), `ship_B21_11/hero/B21_11_hero_front.jpg`, and `ship_B21_11/hero/B21_11_hero_rear.jpg`.
  - Compared directly against `pc-out-3018r2` (`c47c2738`), every visual feature of run 2's approved `C1+A3b` ship is missing: warm umber directional fibrous satin chitin is replaced by pale grey-tan banded plates; the fused dark-chitin spine crest is replaced by eight bright white bone spikes in dark sockets; the grown hull-skin flank sacs are replaced by separate cap-armoured pods; and the ringed brown chitin bow dome with recessed tan glands is replaced by a mottled pink fleshy snout with yellow spoked grilles.
  - The bake receipts confirm `C0` ran: `ship_B21_11/log_export_check.txt` line 6 and `ship_B21_11/B21_11_export.json` lines 24-25 report `turrets: 0 written (none)` (`turret_triangles: 0`, `turrets: []`), whereas `C1+A3b` exports the 6 grown `flank_sac_skin` moving turrets and 43 markers. `ship_B21_11/detail_check.json` measures `normal 6.76 deg, albedo 0.087, rough 0.200` (vs run 2 `C1+A3b`'s `normal 9.66 deg, albedo 0.055, rough 0.097`).
- **Likely cause:**
  - The relay `README.txt` assumed PR #3025 (`77f2c509c`) made the satin stack the Chorus kit default, but PR #3025 never flipped the Chorus default (unlike Glasswright `G3s` in `tools/blender/kits/ithar/stack.py:531-536` and `tools/recipe/stack_cover_selftest.py:55-58`).
  - On `main` `414b0fef`:
    1. `tools/blender/kits/chorus/stack.py:378-384` (`_look_variant()`) returns `''` whenever `R209_LOOK_VARIANT` is unset, so `surface_layers()` (lines 603-606) runs old `_base_layers` instead of `_satin_scutes` and `glow_material()` (lines 621-627) keeps unattenuated `C0` `GLOW` colours/powers.
    2. `tools/blender/kits/chorus/plates.py:403-412` (`sac_caps`) and `634-639` (`armadillo_bands`) only invoke `chorus.armour_variants` / `grown_body.py` when `R209_LOOK_VARIANT == 'C1+A3b'` (and only when `K.code == 'chorus_C11'`).
    3. `tools/blender/kits/chorus/armour_variants.py:17-26` (`preview_variant()`) and `tools/blender/kits/chorus/stack.py:390-398` still require `R209_LOOK_VARIANT`, `R209_SHIP=chorus_C11.json`, and a private preview `R209_PAINT_ROOT` (`require_preview(root)`).
    4. `tools/recipe/stack_cover_selftest.py` verifies `ithar` defaults to `G3s` (line 58) but has no default check for `chorus`.
  - Running `ship_job.bat` with `R209_LOOK_VARIANT` unset therefore silently built `C0`. Before rebaking `B21_11` and the rest of the Chorus fleet, land a small PR that promotes the approved satin stack (and `C1+A3b` grown shell where applicable, plus a `stack_cover_selftest.py` guard for `chorus`) so production `ship_job.bat` runs cannot silently fall back to `C0`. Note: `armour_variants.py` and `grown_body.py` are currently hard-coded to `chorus_C11`, so the rollout PR also needs to define the default path for the other Chorus ships (satin paint + attenuated glow across all Chorus hulls, and whether other Chorus hulls keep their existing geometry or gain grown shells).

### 2. Stark white bone dorsal spikes, bolted-on flank pods, and harsh bow collar seam fail one-model and R551 (BLOCKING, downstream of #1)

- **Where in the frame:**
  - **Dorsal spikes:** `final_B21_11__c26.png` (upper-center ridge), `B21_11_hero_front.jpg` (upper-center), `B21_11_hero_rear.jpg` (upper-center), and even at battle range in `final_B21_11__c170.png` (bright white ticks along the back). Eight bright ivory-white spikes protrude from collared sockets along a separate dorsal groove (`OLD_SPINE`).
  - **Flank sac joins:** `B21_11_hero_rear.jpg` (lower center, all three flank sacs) and `B21_11_hero_front.jpg` (lower-left sacs). Separate banded pods sit inside dark gaps ringed by orange glow beneath overhanging armour edges instead of growing smoothly from the hull skin.
  - **Bow collar seam and fleshy bow snout:** `final_B21_11__c26.png` (lower-left bow dome and lower-center-right starboard cheek collar) and `B21_11_hero_front.jpg` (lower-right bow junction). A blocky pink-tan rectangular seam strap and hard plate step cut across the blotchy pink-red bow hide, with a thin orange rim line tracing the collar; the upper-left dark side of the bow snout also shows wet specular mottling against the chalky grey-tan bands behind it.
- **Likely cause:** All of these come directly from building the unreplaced `C0` geometry (`plates.py` `armadillo_bands` and `sac_caps`, `OLD_SPINE`, old bow mandibles) and old `C0` paint (`stack.py` `_base_layers`) instead of `C1+A3b` (`armour_variants.py`, `grown_body.py`, `_satin_scutes`).

### 3. Flat bright-yellow bow mouth grates and orange emissive socket seams (BLOCKING, downstream of #1)

- **Where in the frame:**
  - `final_B21_11__c26.png` (lower-left, inside both bow mouths) and `final_B21_11__c170.png` (center ship bow, 3x nearest): flat, unshaded bright yellow-gold stepped/slotted emission fills both bow openings, reading like bright cartoon eyes at cam 170.
  - `B21_11_hero_rear.jpg` (lower flank sac roots and dorsal groove) and `B21_11_hero_front.jpg` (flank sac roots and dorsal channel): saturated orange-amber glow outlines the seams between pods and carapace.
- **Likely cause:** With `_look_variant()` returning `''`, `tools/blender/kits/chorus/stack.py:621-627` (`glow_material`) skipped the attenuated glow values and exported the bright stock `C0` `GLOW` emissions, while `plates.py` kept the old `C0` bow mouth grates and sac socket seams.

### 4. Missing anchor overlay verification and 2048 vs 4096 map-size check needed on the real `C1+A3b` final bake (NON-BLOCKING NOTE)

- **Where in the bundle / frame:**
  - The `README.txt` checklist asks to confirm markers on the hull, but `pc-out-3018final` contains no `anchor_overlay` screenshot (and `C0` exported `0` turrets, so the 6 flank-sac turret markers from issue #3018 run 2 could not be exercised).
  - `ship_B21_11/log_export_check.txt` line 8 confirms production maps are `2048x2048` (`target 2048`), whereas the approved run 2 pilot (`pc-out-3018r2`) baked at `4096x4096`.
- **Likely cause:** Standard `ship_job.bat` targets `2048` maps and does not render `anchor_overlay.gd`. Once `C1+A3b` is wired as the default and rebaked through `ship_job.bat`, include a quick anchor overlay check (confirming 43 of 43 markers on the hull) and re-verify that `_satin_scutes` directional fibres hold up cleanly at `2048x2048` without aliasing or turning muddy at cam 26.

---

## What Works

- **Pre-install verification gate worked as intended:** `build\godot` was not overwritten, `after_cache_check.txt` verified all 18 rebuilt cache files match sha256 `aeb2dc191827...`, `look_bench` ran with `0` late shaders and `0` warnings, `install_readback` passed (`nodes=22`), and authored interiors passed (`85072` tris, 11 of 11 rooms with trim maps). Catching the unwired default before install prevented shipping a regression.
- **Godot-side Chorus clearcoat removal (`godot/render/look.gd`) is active:** Even on the unintended `C0` mesh, the shadow flank in `final_B21_11__c26.png` and `B21_11_hero_rear.jpg` has no cool blue-white latex clearcoat blobs or wet-plastic streaks across the carapace plates, confirming PR #3025's `authored_coat: 0.0` and `SSR_HULLS` removal reached the renderer cleanly.
- **Aft tendrils, engine filaments, and scene rendering:** The aft mane tendrils and soft green engine filaments (`final_B21_11__c26.png`, `B21_11_hero_front.jpg`, `B21_11_hero_rear.jpg`) render cleanly with no z-fighting or haloing, and the frontier skybox, planet terminator, and asteroids are crisp.
