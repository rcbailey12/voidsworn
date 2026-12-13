# Issue #3323 Run 1 Evidence (6.9a Sweep Items 15 and 16)

Branch: `neon/issue-3323`
Base: `main` (`5256a41ba6d35768ced87ef430b7ee936a14f7fa`, merged `origin/main` `1d45dbb3f` via `21deb6aac` including PR #3322 per-shape lint)
Model: `gemini-4-neon`

## Summary of Changes

1. **Item 15: Shield cage/bubble surface, hit ripples, ion arcs, regen, and clean collapse (`godot/fx/fx_shield_cage.gd`, `godot/fx/fx_shaders.gd`, `godot/fx/fx_ship.gd`)**
   - Retired all procedural pattern, Voronoi, hex, fbm, and analytic ring/line generators (`vor3`, `tri_fbm`, `hex2`, `hexcell`, `vnoise` fragment shapes, analytic ripple rings, analytic ion arcs, and analytic regen bands) from both `CAGE.SHADER` and the `VS_SHIELD_LOOK=fitted` control shader `SH.SHIELD`.
   - Kept the hull-fitted shield cage mesh (`fx_shield_cage.gd`), single-shield material design (no 4-facing split), struck-side lighting, low-shield tighter/hotter ripple curve, Glasswright dispersion knee/ceiling, and the approved 1.225 s (`COLLAPSE_CLOSE`) clean collapse timing.
   - Authored six Blender 4.5 LTS Cycles textures/flipbooks via `tools/blender/vfx/bake_shields.py` and `tools/blender/vfx/pack_shields.py` (all run through `tmo.bat` on CPU):
     - `godot/fx/atlases/shields/shield_sunward_surface.png` (512x512 seamless RGBA: filigree lattice, cracked masonry seams, panel ID, shimmer).
     - `godot/fx/atlases/shields/shield_meridian_surface.png` (512x512 seamless RGBA: beveled hex grid, crisp hex fracture lines, cell ID, shimmer).
     - `godot/fx/atlases/shields/shield_hullbreaker_surface.png` (512x512 seamless RGBA: welded patch plates, ragged weld fracture lines, plate ID, flicker).
     - `godot/fx/atlases/shields/shield_glasswright_surface.png` (512x512 seamless RGBA: blown-glass Voronoi facets, sharp facet fracture ridges, shard ID, prismatic glint).
     - `godot/fx/atlases/shields/shield_ripple_atlas.png` (1024x1024 4x4 16-frame RGBA flipbook: R = 3-ring expanding concentric ripple wave, G = soft hit splash wash, B = crisp contact starburst, A = ring sparklets).
     - `godot/fx/atlases/shields/shield_events_atlas.png` (1024x1024 4x4 16-frame RGBA flipbook: R = branching ion-lock lightning arcs, G = crackling arc corona, B = undulating regen/collapse wave ribbon, A = breach knot burst).
   - Bound all three authored atlases in `CAGE.material(fx, style)`, `CAGE.fitted_material(fx, style)`, `fx_ship.gd:shield_warm_material`, and `fx_ship.gd:_build_shield`, allocating the fallback `SphereMesh` only when `skin == null`.

2. **Item 16: Shield impacts, ion forks, shield grazes, break sparks, glints, flashes, and shock (`godot/fx/fx_weapons.gd`, `godot/fx/layers/shield.gd`, `godot/fx/fx_ship.gd`)**
   - Replaced legacy untextured shield sprites (kind 13/0/16), straight-line shield sparks (`_throw_sparks` / `stk` kind 8), `DOOM_LIGHTNING` shield ribbons (kind 6), and code shield distortion rings (`fx.dst`) across `_shield_impact`, `_shield_crackle`, `_shield_graze`, `layers/shield.gd:impact`, `shield_break`, `_break_shear`, `_break_collapse`, `_cage_break_bits`, `_cage_bit`, and `_shield_flash`.
   - Reused existing authored Blender flipbooks on disk (`lw_shield_arc_torp`, `lw_shield_arc_shell`, `lw_shield_arc_gauss`, `lw_shield_arc_star`, `lw_impact_threads_macro`, `lw_impact_threads_rockets`, `lw_impact_glints`, `lw_muzzle_pop`) and authored two new 16-frame 1024x1024 Cycles flipbooks in `tools/blender/vfx/weapon_layers/shield.py`:
     - `godot/fx/atlases/weapons/lw_shield_break_hex/` (tumbling 3D beveled hex tiles for Meridian shield collapse).
     - `godot/fx/atlases/weapons/lw_shield_break_ring/` (radial 3D energy shatter ring for breaking torpedo shock and collapse waves).
   - Preserved the exact shield contact tint (`SH.shield_contact_color`), flash-area budget booking, hero reserve, pixel floor, and reduce-flashing soft fallback.

3. **Allowlist, Regression Checks, and Look Bench Rows**
   - Removed all 5 replaced shield entries (`fx_shaders.gd:SHIELD`, `fx_shield_cage.gd:material`, `fx_shield_cage.gd:SHADER`, `fx_ship.gd:shield_warm_material`, `fx_ship.gd:_build_shield`) from `contrib/opus/tools/authored_fx_allow.json`.
   - Added `godot/fx/test/authored_shields_3323_check.gd` (registered in `godot/tools/ci/godot_checks.txt`) covering all four shielded factions plus `VS_SHIELD_LOOK=fitted`.
   - Added `godot/bench/look_moments_3323.json` (17 rows at cam 170 and cam 26: shield hit, ion arc, regen sweep, and 1.225 s clean collapse for Sunward `V16_37`, Meridian `H9_23`, Hullbreaker `C15s_23`, and Glasswright `I15_11`, plus Meridian ion beam shield impact).

## Baked Asset Visual Inspection (Blender Pass)

- Faction surface and fracture atlas overview (760 x 700, <= 720 px tall): `contrib/neon/evidence/issue_3323_shields_sheet.png`
- Full-size 256 x 256 1:1 flipbook frame crops (1120 x 620, <= 720 px tall): `contrib/neon/evidence/issue_3323_shields_crops.png`

First bake pass caught double-edge seam loops on shared Voronoi/patch boundaries in `shield_sunward_surface.png` and `shield_hullbreaker_surface.png`, tight ripple ring spacing, and empty frame 0 / low peak alpha (121) on `lw_shield_break_hex` and `lw_shield_break_ring`. Edge traversal was canonicalized, ripple ring delays widened, and break flipbook phase/emission adjusted; re-baked and re-inspected to verify clean single-line cracks, separated concentric ripples, and 16/16 populated frames (`max_alpha = 255`).

## Ryan's Bar Review (Pre-Capture Audit; In-Game Look Bench Pending PC GPU Queue)

In-game cam 26 and cam 170 `look_bench` sheets (`godot/bench/look_moments_3323.json`) are queued on the PC GPU queue after push (no local GPU capture run before push). Each applicable line from `docs/RYANS_BAR.md` is audited below against the Blender bake sheets, shader/FX implementation, and headless checks, with in-game visual sign-off marked pending the staged PC capture:

### All visuals
- 1 (realistic and cinematic): PENDING PC look_bench capture (Blender Cycles surface, ripple, ion, regen, hex-shard, and shatter-ring bakes inspected and crisp at 1:1 crop).
- 4 (no empty looking husks): PASS (no hull geometry altered; shield cage remains clear at rest and lights only on the struck hemisphere).
- 5 (hits and collapses feel weighty, not sliced in half): PENDING PC look_bench capture (1.225 s clean collapse, breach knot, shatter ring, and faction break bits preserved and verified in headless checks).
- 7 (cohesive, not faked with paint): PASS (hull-fitted shield cage samples seamless triplanar faction surface and fracture atlases baked from 3D Blender geometry).
- 12 (scale matches model and hex): PASS (cage clearance, hit spread caps, and weapon ladder pixel floors unchanged; `shield_cage_3061_check.gd` and `hit_recipe_check.gd` pass).
- 14 (holds up zoomed in at cam 26 as well as cam 170): PENDING PC look_bench capture (`look_moments_3323.json` covers both cam 170 and cam 26 for all four shielded factions; 256x256 1:1 crops verified sharp).

### Effects
- 2 (remove code-generated visuals, use Blender assets; RULEBOOK 6.9a): PASS (all 5 shield allowlist entries removed; `authored_fx_lint.js --all` passes; zero code-drawn shield surfaces, ripples, cracks, arcs, straight-line sparks, or distortion rings remain).
- 3 (high quality damage/break effects, no random straight-line sparks): PASS (`_throw_sparks` and `stk` kind 8 removed from shield breaking impacts and grazes; replaced with authored Blender `lw_impact_threads_*`, `lw_impact_glints`, `lw_shield_break_hex`, `lw_shield_break_ring`, and `lw_shield_arc_*`).
- 6 (clean, weighty, reads like space): PENDING PC look_bench capture (dark-space emissive additive flipbooks and single-hemisphere cage ripples verified in headless checks and dark-background Blender crops).

## Verification

- `node contrib/opus/tools/authored_fx_lint.js --all`: PASS (139 effects or audio source files, per-shape allowlist after PR #3322 with all 5 shield entries removed)
- Em-dash / en-dash check across all modified and new files: CLEAN (0 matches)
- Headless Godot tests (Godot 4.7.2 console, zero shader compilation errors, zero script errors):
  - `res://fx/test/authored_shields_3323_check.gd` (`VS_LAYER_SPLIT=""` and `VS_LAYER_SPLIT="all"`): PASS
  - `res://fx/test/shield_cage_3061_check.gd`: PASS
  - `res://fx/test/shield_ripple_collapse_2048_check.gd`: PASS
  - `res://fx/test/shield_flash_booking.gd`: PASS
  - `res://fx/test/shield_cache_check.gd`: PASS
  - `res://fx/test/layered_beam_check.gd`: PASS
  - `res://fx/test/weapon_layer_atlas_check.gd`: PASS (37 kinds, 0 failures)
  - `res://fx/test/hit_recipe_check.gd` (`VS_LAYER_SPLIT=""` and `VS_LAYER_SPLIT="all"`): PASS (0 failures)
  - `res://fx/test/status_fx_check.gd`: PASS (0 failures)
  - `res://fx/test/wave_1a_check.gd`: PASS
  - `res://fx/test/weapon_layers_check.gd`: PASS
  - `res://fx/test/flash_area_check.gd`: PASS (0 failures)
  - `res://scenes/battle/test/shield_overlap_check.gd`: PASS
  - `res://scenes/battle/test/shield_handoff_check.gd`: PASS
  - `res://fx/test/shared_spark_check.gd`: PASS (223 checks, 0 failures)
  - `res://main/test/startup_close_check.gd`: PASS (0 failures, 0 leaked ObjectDB instances)

## Run 2 Fixes (Addressing `look_3323_r1.md` on PR #3341 and Artoo on `4d2c3607`)

Merged `origin/main` (`8ddaffd19`) into `neon/issue-3323` and resolved all six FIX FIRST items:

1. **Break opening disc (`+0.10 s`) and closing medallion (`+1.30 s`):** Added additive emissive flipbook helper `layers/shield.gd:draw_emissive` (`blend_add`, zero grey smoke, saturated faction tint without neutral white bleaching, exact `extent` without 1.45x bloat, pooled `free_picture` teardown). Sized `_shield_flash` (`2.4 * k` opening / `2.2 * k` closing) and `break_shock` (`2.8 * k`, `0.20 s`, pure faction `sc`) to the contact and tightened closing knot fade to finish cleanly right after 1.225 s.
2. **Shell-surface ripple projection and Meridian hex crispness:** Replaced planar `(dot(rel, t1), dot(rel, t2))` ripple projection in `fx_shield_cage.gd` and `fx_shaders.gd` with isotropic 3D shell-distance projection `rdir * (d / rscale)` so bow hits wrap curved flanks without stalling into sleeves or milky balloons; lowered splash `patch` (`0.45 -> 0.10`), tightened ring crest falloff (`pow(rp.r, 1.35)`), sharpened triplanar weights (`pow(abs(n), 8.0)`), raised Meridian `s_freq` (`0.088 -> 0.165`) with dominant-axis hex lines, lifted Glasswright hit iridescence (`0.55`), and added additive dwell contact refresh for ion beams (`H9_23_ion_beam`).
3. **Softly feathered regen veil:** Re-baked `shield_events_atlas.png` B channel in Blender 4.5 LTS with a wide Gaussian-ramped seamless veil (`B_left_edge = 1`, `B_qtr = 94`, `B_mid = 221`) plus Layer Weight soft crests; widened regen sweep in `fx_shield_cage.gd` (`3.2 -> 1.25`) with smooth edge and time feathering.
4. **Isotropic upper-flank ion-lock arcs:** Re-baked bolder jagged branching lightning in `shield_events_atlas.png` R/G (`mat_soft_tube` sheath) and projected it in 1:1 isotropic hull-unit coordinates on the upper dorsal flank (`iax = snorm(vec3(cos(a), 0.55, sin(a)))`, `wpx * 26.0` floor) with bright white-blue core so arcs read crisply at both cam 26 and cam 170 on Meridian and Glasswright.
5. **Mid-collapse faction character:** Re-baked `lw_shield_break_hex` with tiles already separated from frame 0 (`rad0 = 0.46..0.84`, `f00_center_max_alpha = 78`) and shaded additively (eliminating the `+0.45 s` Meridian white orb); switched Glasswright collapse `ridge` input to sharp dominant-axis `dom.g` (`s_freq = 0.095`, saturated prism dispersion); restored bold glowing stuttering cobbled patch-plate fill (`plate_fill` + `dom.g` seams) on Hullbreaker holding cells ahead of `pdie`.
6. **Flash-area booking contract (RULEBOOK 6.2, Artoo on `4d2c3607`):** Routed `fx_weapons.gd:_shield_crackle` through `BOOK.fit_row` + `BOOK.draw_flash` (`life = 0.34 s` booked and drawn, pixel floor scaled by `1.45 * lit`) and extended `godot/fx/test/shield_flash_booking.gd` to assert booked disc and lifetime coverage for both torpedo and ordinary shell contacts.

Updated 1:1 Blender inspection sheet: `contrib/neon/evidence/issue_3323_shields_crops.png`.

## Run 3 Fixes (Ion Arcs Only, Addressing `look_3323_r2.md` on PR #3348)

Merged `origin/main` (`f571a1f41`) into `neon/issue-3323` and kept all five Run 2 fixes untouched (additive break flashes/rings, 3D shell ripple projection, feathered regen veil, mid-collapse faction identity, and `_shield_crackle` flash booking). Refined only the ion-lock arc bake and shader projection:

1. **Fine branching Blender ion arc bake (`tools/blender/vfx/bake_shields.py`, `godot/fx/atlases/shields/shield_events_atlas.png` R/G only):** Replaced the coarse 8-segment thick-tube X-cross with a 32-segment fine high-voltage leader, a split companion branch loop, 7 acute-angle branching tendrils, and 2 satellite spark crackles at ~3x slimmer radii (`ion_main = 0.018`, `ion_sub = 0.012`, `ion_f = 0.010`, `ion_sh_m = 0.050`, `ion_sh_s = 0.034`, `ion_sh_f = 0.026`). Pass B (regen veil) and Pass A (breach knot burst) are bit-for-bit unchanged vs Run 2.
2. **Contact-sized shell projection and thin cam 170 flicker (`godot/fx/fx_shield_cage.gd`, `godot/fx/fx_shaders.gd`):** Tightened `iscale` to a hand-span contact patch (`clamp(min(rad.x * 0.34, max(rad.y, rad.z) * 0.95), 1.8, 4.4)` with compact `wpx * 13.0` cam 170 floor instead of `wpx * 26.0`), gated by both ellipsoid direction and surface normal (`dot(nl, iax)`) plus radial falloff so bolts hug the facing flank without overhanging `C15s_23` or smearing across `I15_11`'s twin-hull gap. Replaced cross-fading `flip4` with crisp single-frame stepping (`floor(iu * 16.0)`) to eliminate double-exposure X-ghosts, dialed cam 26 gain down (`1.35` core / `0.42` sheath), and added a sub-pixel 5-tap filter for `far_i > 0.05` so thin filaments stay continuously readable as a crisp flicker at cam 170 without bloating into stencils.

Updated 1:1 Blender inspection sheet (646 px tall, <= 720 px): `contrib/neon/evidence/issue_3323_shields_crops.png`.
