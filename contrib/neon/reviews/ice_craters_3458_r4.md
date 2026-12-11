# Neon Build Note: Issue #3458 Icy Moon Crater Rim and Shape Detail Lift (run 4)

Model: gemini-4-neon

- **Job:** issue #3458 run 4 (Neon build), remote branch `neon/issue-3458` (PR #3461), merged cleanly with `origin/main` (`54f6c151aa45e3b5b5129ceefaf067f9dd4ba5bf`) over run 3 (`cf23056189e953eb65dbc5b83c48caf075516583`) so PR #3461 stays 0 commits behind `main` and fast-forward on `origin/neon/issue-3458`.
- **Owner critique addressed:** Ryan inspected the native 4K RTX 5080 BEFORE vs AFTER crops from `BAKES3458R3B` (`cf230561`) and noted that while much better, some craters and edges still looked too basic and simple in shape.
- **Scope:** strictly `godot/world/world_planet.gd` (`BAKE_BODY` ice-only helpers `ice_ridge()`, `ice_warp()`, `craters_ice_tier()`, and `kind == 5` ice body). Preserves run 2's smooth central-difference `BOARD_SURFACE` relief normal path (`smooth_bump` gated exclusively to `look_kind == 3`), `SPHERE`, `ROCKY_SURFACE` (`R01`), `craters_r()`, `craters()`, and all non-ice planet kinds (`kind == 0..4`) with zero diff.
- **Cache key note (Artoo PR #3461 comment `7562821923`):** Because `bake_code()` concatenates `BAKE_HEAD + NOISE.NOISE + BAKE_BODY` and `world_bake.gd` `cache_key()` hashes the full shader string, procedural bake cache keys change relative to `main` (and relative to run 3 `cf230561`) when `BAKE_BODY` improves for ice worlds. This one-time cold rebake is expected; every non-ice planet and moon (`kind == 0..4`, `BAKE2` terran, `BAKE3` volcanic, `kind == 4` rocky/barren moons, and authored `R01` worlds) executes untouched code and produces bit-identical output pixels.
- **Per-frame runtime budget and cold bake speed:** Zero changes to `BOARD_SURFACE` or `SPHERE`, so steady per-frame GPU rendering cost stays at `+0` samples/pixel relative to runs 2 and 3 (`BAKES3458R2` passed `16/16` timed head rows inside `12.5 ms`, worst `10.47 ms`). Run 4 cold bake compute time on the RTX 5080 is unmeasured until the paired `BAKES3458R4` bench runs (the shared world-space fracture pack adds 10 noise calls per ice pixel and per-crater chipping adds samples, partly offset by cutting `ice_warp()` from 15 to 9 calls; `BAKES3458R4` will report isolated ice bake-worker time separately from first-control load).
- **RULEBOOK 6.9a check:** PASS. Changes touch only the GPU-baked planet/moon surface shader (`BAKE_BODY` `kind == 5` in `godot/world/world_planet.gd`), introducing no plain code shapes or battle VFX.
- **Next gate (PC GPU proof):** Board runs paired `BAKES3458R4` + Neon look on green checks so Ryan can inspect the lifted crater rims, broken terraces, fractured floors, and braided ejecta at native 4K on `BAKE5`, grey ice backdrop, and `kind == 5` moons before merging PR #3461.

## What Changed (`godot/world/world_planet.gd`)

1. **Replaced smooth low-order cartoon shapes with multi-scale fractured rim geometry:**
   - Dialed back `ice_warp()` from strong low-frequency potato/bean distortion (`scale * 2.8`, amplitude `0.042..0.048`) to a single tight rotated fracture warp (`OCT_ROT * d` at `scale * 4.8`, amplitude `0.020`) and reduced oblique eccentricity from `1.15:1` to `1.08:1`, eliminating smooth jellybean/teardrop small and medium craters.
   - Replaced run 3's strong smooth Chebyshev `k=4..6` star-polygon lobes (which read as smooth rounded pentagons/hexagons) with three seeded crustal fault-plane facets (`sqrt(dot^2 + 0.024)` straightish fractured sides meeting at crisp corners), concave scalloped wall-slump alcoves separated by protruding rocky spurs (`scallop_raw`), and crest-focused high-frequency serrated rim chipping (`ch_ridge` + precomputed domain-warped 3D ice-fracture ridges `ice_f`, rotated via `OCT_ROT` and domain-warped to prevent any cubic-lattice waffle lines).
   - Smoothly damped all angular shape terms to zero inside the floor center (`rad_env` over `[0.14, 0.48]`, `fine_env` over `[0.36, 0.78]`) and tapered local angular chipping past the rim crest (`1.0 - smoothstep(1.16, 1.58, u_raw)`), preventing both central pinwheels and straight radial accordion spokes on outer slopes.
   - Preserved strict `3x3x3` unique cell ownership (`ivec3(floor(cp * scale)) == ic`) in `dw` space with `cos(safe_r)` early culling and `safe_fade` over `[0.84, 1.0] * 0.94 / scale`, guaranteeing zero cell-boundary clipping slashes.

2. **Sharp asymmetric rim crests and serrated height modulation:**
   - Replaced the symmetric Gaussian donut rim (`exp(-uc^2)`) with a `C^infinity` sharp-crested asymmetric ridge (`exp(-sqrt(uc^2 + crest_s) + sqrt(crest_s))`) featuring a steep narrow inner scarp (`rim_in = mix(0.056, 0.15, age)`) and a wider outer slope (`rim_out = mix(0.24, 0.39, age)`), modulated by both uneven circumferential `rim_arc` (dipped in collapsed slump alcoves) and high-frequency fractured `rim_serr`.
   - Added subtle exposed bright water-ice frost along sharp fractured high crests and damped mirror-like ice gloss (`ocean`) on rough broken crater walls, crests, and ejecta while keeping resurfaced glacial plains glossy and clean.

3. **Discontinuous wall-slump terraces, inner-wall gullies, hummocky floors, and multi-knoll central peak clusters:**
   - Replaced run 3's uniform inner terrace ring (`u = 0.77`) with two staggered, patchy discontinuous angular slump-terrace benches (`u ~ 0.66` and `u ~ 0.83`, radially shifted and gated by 3D + angular block masks with asymmetric cliff-and-shelf profiles).
   - Added radial inner-wall chutes/spurs (`u` in `0.52..1.05`) and pure 3D world-space fractured ice-rubble hummock relief inside crater floors (`u < 0.76`).
   - Replaced the single isotropic Gaussian central uplift bump with a 3-knoll offset fractured peak cluster driven purely by 3D world-space fracture ridges (zero `u2` center singularity), plus discontinuous fractured inner peak-ring arcs (`u ~ 0.41`) on the largest Tier 0/1 icy basins.

4. **Organic braided radial ejecta lobes, secondary micro-pits, and basin stress micro-grooves:**
   - Replaced run 3's soft Gaussian ejecta halo with asymmetric, gently branching two-scale radial ejecta lobes (`u2_br`) and hummocky outer apron relief (`u` in `0.94..2.02`), scattered secondary-impact micro-pits, and sharper wispy bright frost streaks on fresh impacts (`age < 0.46`), keeping small Tier 2 pits free of artificial sunburst spokes.
   - Added subtle patchy concentric impact-stress micro-grooves (`u` in `1.08..1.82`) outside larger complex basins, gated cleanly inside `safe_fade`.

## Verification Run (Headless Only, PC_RUNNER_TEST=1, PC_GPU_MODE=none)

No GPU capture or PC queue job was run in this build step.

1. **Godot 4.7.2 headless GDScript parse check:**
   `Godot_v4.7.2-stable_win64_console.exe --headless --path godot --check-only --script res://world/world_planet.gd` -> exit `0`, zero errors.
2. **Godot 4.7.2 headless shader parse, gating, and compute-source check:**
   - `PASS: bake_code canvas shader parsed (9 uniforms)` (verified in-memory without the pre-existing `pass_id == 2` `return;` flagged by Godot 4.7.2's dummy canvas parser, which remains untouched in `world_planet.gd` to preserve `world_bake.gd` `PASS_SELECTOR`).
   - `PASS: BOARD_SURFACE parsed (29 uniforms, smooth_bump intact)`
   - `PASS: SPHERE parsed (16 uniforms)`
   - `PASS: BOARD_LOOKS smooth_bump gated exclusively to look_kind == 3`
   - `PASS: _compute_source(board=false) chars=40106 bytes=144`
   - `PASS: _compute_source(board=true) chars=39998 bytes=144`
   - `verify_3458_r4_shader: PASS (0 failures)` (exit `0`)
3. **Godot 4.7.2 headless world/planet/bake test suite:**
   - `res://world/test/planet_v2_check.gd` -> `planet_v2_check: PASS (0 failures)` (exit `0`)
   - `res://world/test/bake_service_check.gd` -> `PASS: bake_service_check` (exit `0`)
   - `res://world/test/bake_recovery_check.gd` -> `PASS: bake_recovery_check` (exit `0`)
   - `res://world/test/bake_cache_cap_check.gd` -> `PASS: bake cache cap (issue 1265)` (exit `0`)
   - `res://world/test/max_4k_cost_check.gd` -> `PASS: cheaper 4K Max (issue 1262)` (exit `0`)
   - `res://world/test/backdrop_clip_check.gd` -> `backdrop_clip_check: PASS` (exit `0`)
   - `res://world/test/bake_close_check.gd` -> `PASS: bake_close_check` (exit `0`)
   - `res://world/test/cloud_edge_check.gd` -> `cloud_edge_check: PASS` (exit `0`)
4. **CPU exact-shader verification (Python/NumPy replica of `BAKE_BODY` `kind == 5`, `BOARD_SURFACE`, and `SPHERE`):**
   - Visual side-by-side BEFORE (run 3 `cf230561`) vs AFTER (run 4) renders at 1:1 4K density (`BAKE5`, 2x close zoom, and `SPHERE` grey ice backdrop) confirmed removal of smooth pentagon/bean outlines, zero grid waffle, zero central pinwheel, zero outer spoke creases, broken terraces, rugged floors, multi-knoll peaks, and braided ejecta.
   - 100,000-sample tilted great-circle continuity check (`board_seed = 100.11`):
     - Tier 0 (`scale = 4.2`): `0` cliffs (`max_dh = 0.00423`, `max_dej = 0.00000`, `active_frac = 0.143`).
     - Tier 1 (`scale = 9.2`): `0` cliffs (`max_dh = 0.01766`, `max_dej = 0.00567`, `active_frac = 0.270`).
     - Tier 2 (`scale = 23.0`): `0` cliffs (`max_dh = 0.05462`, `max_dej = 0.02335`, `active_frac = 0.129`).
   - Full-globe (65,536-point Fibonacci sphere) relief headroom (`0.0` to `1.0`) and R420 Band 2 lit linear mean (`0.03` to `0.25`):
     - `BAKE5` board ice (seed `4217`): `relief` in `[0.101, 0.825]`, `lit_mean_lin = 0.1610`, `peak_srgb = 173.9/255`.
     - Grey ice backdrop (`kind == 5`, palette 14, `SPHERE` `light = 0.6`): `relief` in `[0.109, 0.843]`, `lit_mean_lin = 0.1499`, `peak_srgb = 163.1/255`.
     - `kind == 5` icy moon (`MOON_LOOKS[3]`, `SPHERE` `light = 0.6`): `relief` in `[0.122, 0.806]`, `lit_mean_lin = 0.1943`, `peak_srgb = 178.7/255`.
5. **Repo lint checks:**
   - `node contrib/opus/tools/check_em_dashes.js --cached` -> PASS (zero em dashes or en dashes in staged files).
   - `node contrib/opus/tools/doc_check_tests.js` -> PASS.
   - `node contrib/opus/tools/authored_fx_lint.js` -> PASS.

## What Still Needs Real GPU Proof

Headless checks and CPU exact-shader renders confirm clean shader parsing, compute-source generation, zero cell-boundary cliffs, unclipped relief headroom, and R420 Band 2 brightness, but real 4K Vulkan rendering, cold worker bake duration, motion stability, and 12.5 ms timing must be verified on the Board's paired `BAKES3458R4` run plus Neon look before Ryan's final sign-off.
