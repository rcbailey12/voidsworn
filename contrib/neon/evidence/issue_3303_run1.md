# Issue #3303 Run 1 Evidence (6.9a Sweep Items 17, 7, and 8)

Branch: `neon/issue-3303`
Base: `main` (`a6a168e05c41eef759b28028fa1c911e75332741`)
Model: `gemini-4-neon`

## Summary of Changes

1. **Item 17 (`godot/fx/layers/core.gd:death_body`) and Item 7 (`godot/fx/layers/core.gd:hit_body`)**
   - Retired the procedural `CORE_BODY` billboard shader (no `fbm`, `vnoise`, or `cell3` shapes remain in `core.gd`).
   - Replaced it with the authored flipbook shader `CORE_FLIPBOOK`, sampling 4x4 Blender-baked `_color.png`, `_flow.png`, and `_thickness.png` atlases with optical-flow frame blending and thickness-derived normals.
   - Baked four new authored 16-frame 1024x1024 core atlases in Blender 4.5 LTS via `tools/blender/vfx/bake_cores.py` and `tools/blender/vfx/pack_cores.py`:
     - `godot/fx/atlases/cores/core_hullbreaker/` (Mantaflow BOTH, 64 res, 32 sim frames -> 16 atlas frames, RTX 5080 Cycles): asymmetric fiery slag burst for Ashfall Hullbreakers.
     - `godot/fx/atlases/cores/core_eclipse/` (Cycles 3D displaced collapsing core with 18 inward-snapping filaments, no flame, RTX 5080 Cycles): crisp void collapse for Eclipse (`deathless`).
     - `godot/fx/atlases/cores/core_wing/` (Mantaflow BOTH, 64 res, 32 sim frames -> 16 atlas frames, RTX 5080 Cycles): fast compact asymmetric burst for wing deaths.
     - `godot/fx/atlases/cores/core_station/` (Mantaflow BOTH, 64 res, 32 sim frames -> 16 atlas frames, 4 staggered asymmetric chambers, CPU Cycles): large multi-chamber industrial blowout for station falls and capital secondary blasts.
   - Reused existing authored atlases on disk for the remaining paths:
     - Glasswright (`ithar`): `godot/fx/atlases/layer_pilots/lw_core_glasswright_death/`
     - Sunward (`voidsworn`) and staged hits: `godot/fx/atlases/layer_pilots/lw_core_sunward_heavy_hit/`
     - Meridian (`hegemony`): existing `godot/fx/atlases/death/{small,cruiser,capital}/flash_*` (no second Meridian bake, leaving Meridian's Option B bake to issue #3139 / PR #3204).
   - Preserved `is_core_mat`, `warm_mats` preloading, `pic_key = "core_body"`, `shared_death_sources_check.gd` uniforms/color guard, and `fx_death_spawn_tests.js` call-chain wiring.

2. **Item 8 (`godot/fx/layers/flash.gd` and contact pop callers)**
   - Removed the untextured `SPR_DEATH_CORE` (kind 24, 56 px floor) sprite emitter from `flash.gd:_dress` and replaced it with the authored `lw_flash_sunward_heavy_hit` flipbook via `PILOT.draw`.
   - Added `flash.gd:contact_pop(...)` rendering the authored Blender `lw_muzzle_pop` flipbook via `BOOK.draw`, with optional flash-budget booking.
   - Swapped untextured SPRITE kind 0 and kind 13 contact pops to `flash.gd:contact_pop`:
     - `godot/fx/fx_weapons.gd` (`_impact_at` kind 0 pop and `_crit` kind 13 pop)
     - `godot/fx/fx_death.gd` (single 1-line call-site edit in `_arc_strike_inner`, keeping shared-file footprint minimal)
     - `godot/fx/fx_acid_thorn.gd` (`impact` kind 0 pop, booked)
     - `godot/fx/fx_ship.gd` (`_shield_flash` booked kind 0 pop)
   - Added `lw_muzzle_pop` to `godot/fx/fx.gd:warmup` and switched `fx.gd` from `CORE_BODY` string comparison to `shared_core.is_core_mat(...)`.

3. **Lint Allowlist and Regression Checks**
   - Removed all three `godot/fx/layers/core.gd` entries (`CORE_BODY`, `_material`, `_body`) from `contrib/opus/tools/authored_fx_allow.json`.
   - Added `godot/fx/test/authored_cores_3303_check.gd` verifying both `VS_LAYER_SPLIT=""` and `VS_LAYER_SPLIT="all"` draw zero `CORE_BODY` billboards, bind authored PNG core atlases for every faction, wing, and station, draw authored `lw_muzzle_pop` on weapon/acid/shield/arc pops, and emit zero untextured SPRITE kind 0 or kind 24 pops.
   - Added `godot/bench/look_moments_3303.json` for cam 170 and cam 26 look_bench comparison capture covering Meridian, Hullbreaker, Eclipse, Glasswright, wing death, and shield contact pop.

## Baked Core Visual Inspection

- Overview sheet (<= 720 px tall, dark background): `contrib/neon/evidence/issue_3303_cores_sheet.png` (1440 x 406)
- Full-size 256x256 1:1 peak-frame crops (<= 720 px tall, dark background): `contrib/neon/evidence/issue_3303_cores_crops.png` (1104 x 612)

First `core_station` bake (3 chamber emitters) showed an accidental heart-like symmetry on frames 1-6; `bake_cores.py` was updated to a 4-chamber asymmetric layout, re-simulated, re-rendered, repacked, and re-inspected on dark background to confirm an asymmetric multi-chamber industrial blowout.

## Verification

- `node contrib/opus/tools/authored_fx_lint.js --all`: PASS (44 FX source files)
- `node contrib/opus/tools/fx_death_spawn_tests.js --wiring-only`: PASS
- `godot --headless --path godot --import`: EXIT 0 (all 12 `.import` files under `godot/fx/atlases/cores/` clean; unrelated tracked `.import` churn reverted)
- Headless Godot tests:
  - `res://fx/test/authored_cores_3303_check.gd` (`VS_LAYER_SPLIT=""` and `VS_LAYER_SPLIT="all"`): PASS
  - `res://fx/test/shared_death_sources_check.gd`: PASS
  - `res://fx/test/faction_death_style_check.gd` (`VS_LAYER_SPLIT=""`): PASS (note: under `VS_LAYER_SPLIT="all"`, Chorus cruiser spawns 14 pre-existing pressurized-mist gas cards from `layers/debris.gd:411`, issue 3019, untouched by this branch)
  - `res://fx/test/hit_recipe_check.gd` (`VS_LAYER_SPLIT=""` and `VS_LAYER_SPLIT="all"`): PASS
  - `res://fx/test/weapon_layer_atlas_check.gd`: PASS
  - `res://fx/test/battle_frame_2336_check.gd`: PASS
  - `res://fx/test/flash_area_check.gd`: PASS
  - `res://fx/test/shield_flash_booking.gd`: PASS
  - `res://fx/test/acid_thorn_check.gd`: PASS
- Em-dash / en-dash scan across all modified and new text files: 0 matches.
- Look_bench cam 26 and cam 170 before-vs-after capture sheets: pending PC GPU queue staged capture after push (never run locally by Neon).

## Follow-Up Round (Artoo on PR #3314, Dec 8 2026)

- Added explicit `station := false` flag through `core.gd:death_body` -> `core.gd:hit_body` -> `core.gd:_atlas_kind`, passed as `true` from `fx_death.gd:station_fall` (line 4515).
- `station` now wins first in `_atlas_kind` over faction and glass style, while non-station shipless capital blasts (`src == null`, `station == false`) keep their faction core instead of falling into `core_station`.
- Expanded `godot/fx/test/authored_cores_3303_check.gd` to test `station_fall` as Corsair, Eclipse (`deathless`), and Glasswright (`ithar`) (all selecting `core_station`), plus non-station shipless capital blasts (confirming none picks `core_station`).
- Added `"do": "station_fall"` support to `godot/bench/look_bench.gd` and a `c3303_station_fall` row at cams 170 and 26 to `godot/bench/look_moments_3303.json`.

## Run 2 Visual Fixes (PR #3332 `look_3303_r1.md`, Dec 8 2026)

1. **Volumetric `CORE_FLIPBOOK` heat, AgX fire grade, and soft alpha (`godot/fx/layers/core.gd`):**
   - Dropped unpremultiplied `lum * 0.85` saturation and `sqrt(baked_heat)` compression; heat now comes from volumetric optical depth (`thick.r`) and density-weighted heat (`thick.b * gas.a`) normalized by per-atlas `atlas_grade`.
   - Added AgX-safe `flame_grade()` (pulling green `^2.4`, blue `^3.4`, rolling red smoothly at `cap = 1.08` on broad lobes and `2.25` only in the tight top-depth heart `> 0.84`) and passed each faction's real `death.rim` color into `PILOT.fire_ramp`, restoring warm orange-amber fire with red-orange ember fringes instead of flat cream/brown cutouts.
   - Replaced the `smoothstep(0.02, 0.42, gas.a)` hard alpha edge with soft power-curve coverage `pow(gas.a * grade.y, 1.35)` weighted by heat so outer lobes feather organically into space and late embers fade translucently.
2. **Meridian core (`death/*/cool` cells 6..14):** Switched `meridian_small`, `meridian_cruiser`, and `meridian_capital` away from `death/*/flash` circular shock-ring cells `0..3` to billowing volumetric `death/*/cool` cells `6..14` with Directorate cool steel-blue `GUTTER` shading (no white-out).
3. **Eclipse `GUTTER` mode:** Deep saturated violet/indigo outer tendrils (`pow(norm_mid, 3.0)` -> `pow(norm_mid, 1.8) * 1.18`) with a small faction-tinted collapsing knot and soft translucent alpha instead of flat 205-222 grey-white paint.
4. **Station fall (`station == true`):** Forced warm industrial `FLAME` mode (`LOOK.core(LOOK.FALLBACK)`, `metal_fire = true`) regardless of holder faction (Eclipse/Glasswright stations no longer run in `GUTTER`/`GLASS`), and capped station blowout extent to `22.0 * beat` so cam 26 frames the blowout around the tower instead of filling the viewport.
5. **Glasswright death core (`godot/fx/layers/pilot.gd`):** Added `glass_core` uniform for `PILOT.GLASS` `"core"` cropping `lw_core_glasswright_death` to its actual authored burst `(0.36, 0.34, 0.31, 0.31)` across active cells `1..4` (instead of uncropped 16-frame playback hitting empty black cells 5..15), shaded with opalescent cyan-pearl stored light and drawn-cane prism dispersion while keeping `pilot_kind` and `pilot_origin` intact for `pilot_layer_checks`.
6. **Scope boundary:** Left `_shield_crackle` (kind 13) untouched for issue #3323 (PR #3330).


