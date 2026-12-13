# Neon Build Note: Issue #3458 Natural Irregular Icy Craters and Tectonic Fractures (run 3)

Model: gemini-4-neon

- **Job:** issue #3458 run 3 (Neon build), remote branch `neon/issue-3458` (PR #3461), base `origin/neon/issue-3458` (`9a3c1bc2b20dcc1587e00fd41d96fd277f8694a9`).
- **Scope:** `godot/world/world_planet.gd` (`BAKE_BODY` `kind == 5` ice body and ice-only crater helpers `ice_warp()` / `craters_ice_tier()`). Run 2's smooth central-difference `BOARD_SURFACE` relief normal path (`smooth_bump` gated to `look_kind == 3`), `SPHERE`, `ROCKY_SURFACE` (`R01`), `craters_r()`, `craters()`, and all non-ice planet kinds (`kind == 0..4`) are completely untouched.
- **Cache key note (Artoo PR #3461 comment `7562821923`):** Because `bake_code()` concatenates `BAKE_HEAD + NOISE.NOISE + BAKE_BODY` and `world_bake.gd` `cache_key()` hashes the full shader string, procedural bake cache keys change relative to `main` (and relative to run 2 `9a3c1bc2`) when `BAKE_BODY` improves for ice worlds. This one-time cold rebake is expected; every non-ice planet and moon (`kind == 0..4`, `BAKE2` terran, `BAKE3` volcanic, `kind == 4` rocky/barren moons, and authored `R01` worlds) executes untouched code and produces bit-identical output pixels.
- **Per-frame runtime budget:** Zero changes to `BOARD_SURFACE` or `SPHERE`, so per-frame GPU rendering cost is identical (`+0` samples/pixel) to run 2 (`9a3c1bc2`, which passed `BAKES3458R2` with `16/16` timed head rows inside `12.5 ms`, worst `10.47 ms`). All new crater and fracture math runs once inside the cold worker compute bake for `kind == 5`.
- **RULEBOOK 6.9a check:** PASS. Changes touch only the GPU-baked planet/moon surface shader (`BAKE_BODY` `kind == 5` in `godot/world/world_planet.gd`), introducing no plain code shapes or battle VFX.
- **Next gate (PC GPU proof):** Board runs `BAKES3458R3` + `look3458r3` on green checks so Ryan can inspect the natural irregular craters on `BAKE5` (seed `4217`), grey ice backdrop, and `kind == 5` moons before merging PR #3461.

## What Changed (`godot/world/world_planet.gd`)

1. **Irregular, non-circular rims (`ice_warp()` + `craters_ice_tier()`, gated to `kind == 5`):**
   - Replaced uniform circular `craters_ice()` with a smooth pre-lookup spherical domain warp (`ice_warp()`, two octaves on basins/medium craters, one octave on micro-impacts to stay crisp on 2K moons), mild per-crater oblique eccentricity (`1.0` to `1.15:1` aspect ratio with seeded azimuth), and C-infinity Chebyshev angular harmonics (`k = 2..6`, zero `atan` branch cut) so rims read as subtly polygonal, scalloped, and slumped rather than compass-drawn circles.
   - Added circumferential rim-height modulation (`rim_arc` in `[0.24, 1.32]`, widening rim profiles on lower arcs) so one side of a rim stays crisp and sunlit while another arc reads slumped or partially collapsed.
   - Preserved the exact `3x3x3` integer-corner unique-cell ownership (`ivec3(floor(cp * scale)) == ic`) in warped direction `dw` with early dot-product culling (`dot(dw, cp) <= cos(0.94 / scale)`) and smooth boundary taper (`safe_fade` over `[0.84, 1.0] * 0.94 / scale`), guaranteeing zero cell-boundary clipping slashes.

2. **Power-law size hierarchy, age variation, clustering, and smooth glacial plains:**
   - Replaced the uniform two-scale polka-dot field with three geological tiers spanning ~30:1 in crater diameter:
     - **Tier 0 (`scale = 4.2`, `dens_max = 0.22`):** rare large ancient relaxed basins with flatter terraced floors, softened eroded rims, and subtle central uplift domes.
     - **Tier 1 (`scale = 9.2`, `dens_max = 0.48`):** power-law skewed medium craters (`s_raw * (0.30 + 0.70 * s_raw)`) across mixed geological ages (`0.0` fresh/crisp to `1.0` ancient/softened), with asymmetric bright frosty ejecta aprons and wispy streaks on the freshest young impacts (`age < 0.38`), strictly faded inside `safe_r`.
     - **Tier 2 (`scale = 23.0`, `dens_max = 0.56`):** power-law skewed (`s_raw * s_raw`) small fresh micro-impacts strongly grouped into regional impact clusters.
   - Added smooth resurfaced glacial plains (`plains = smoothstep(0.57, 0.71, fb(q * 1.45 + 47.0, 4))`) alongside existing chaos-ice patches. Regional density suppression and impact clustering are evaluated strictly at each crater's own centre `cp` (never per pixel `d`), so plains and cluster borders never slice a crater in half.

3. **Sinuous tectonic ice fractures / grooves crossing older crater rims (chronostratigraphy):**
   - Added domain-warped icy rift troughs and raised double-ridge frost shoulders (`rv1`, `rv2` zero-crossings of warped fBm modulated by an independent belt envelope `rift_env` so contours form open sweeping planetary fault arcs rather than closed loops), sculpted purely through relief normals with subtle frosty ice tints (keeping Ryan's Nov 23 palette and avoiding dark painted crack lines).
   - Split crater output into older (`cr_old`) and young fresh (`cr_young`) layers so resurfacing plains and tectonic ice fractures attenuate and slice cleanly across older softened rims (`cr_old_mod`), while young fresh impacts punch cleanly over older fractures (`rift_h * (1.0 - young_mask * 0.85)`).
   - Added fine icy hummock relief (`crust_h`) on ancient cratered highlands (smoothed out on glacial plains), a `0.56` relief baseline, and smooth C1 compression (`cr_sum / (1.0 + abs(cr_sum) * 0.20)`) so deep overlapping crater-in-basin floors never hard-clamp at `0.0`.

## Verification Run (Headless Only, PC_RUNNER_TEST=1, PC_GPU_MODE=none)

No GPU capture or PC queue job was run in this build step.

1. **Godot 4.7.2 headless GDScript parse check:**
   `Godot_v4.7.2-stable_win64_console.exe --headless --path godot --check-only --script res://world/world_planet.gd` -> exit `0`, zero errors.
2. **Godot 4.7.2 headless shader parse, gating, and compute-source check:**
   - `PASS: bake_code canvas shader parsed (9 uniforms)` (zero errors in `ice_warp`, `craters_ice_tier`, and `kind == 5`; note Godot 4.7.2's dummy canvas parser flags the pre-existing `return;` at `pass_id == 2`, left untouched to preserve `world_bake.gd` `PASS_SELECTOR`).
   - `PASS: BOARD_SURFACE parsed (29 uniforms, smooth_bump intact)`
   - `PASS: SPHERE parsed (16 uniforms)`
   - `PASS: BOARD_LOOKS smooth_bump gated exclusively to look_kind == 3`
   - `PASS: _compute_source(board=false) chars=31662 bytes=144`
   - `PASS: _compute_source(board=true) chars=31554 bytes=144`
   - `verify_3458_r3_shader: PASS (0 failures)`
3. **Godot 4.7.2 headless world/planet test suite:**
   - `res://world/test/planet_v2_check.gd` -> `planet_v2_check: PASS (0 failures)` (exit `0`)
   - `res://world/test/bake_service_check.gd` -> `PASS: bake_service_check` (exit `0`)
   - `res://world/test/bake_recovery_check.gd` -> `PASS: bake_recovery_check` (exit `0`)
   - `res://world/test/bake_cache_cap_check.gd` -> `PASS: bake cache cap (issue 1265)` (exit `0`)
   - `res://world/test/max_4k_cost_check.gd` -> `PASS: cheaper 4K Max (issue 1262)` (exit `0`)
   - `res://world/test/backdrop_clip_check.gd` -> `backdrop_clip_check: PASS` (exit `0`)
   - `res://world/test/bake_close_check.gd` -> `PASS: bake_close_check` (exit `0`)
   - `res://world/test/cloud_edge_check.gd` -> `cloud_edge_check: PASS` (exit `0`)
4. **CPU exact-shader verification (Python/NumPy replica of `BAKE_BODY` `kind == 5`, `BOARD_SURFACE`, and `SPHERE`):**
   - 100,000-sample tilted great-circle continuity check (`board_seed = 100.1100`):
     - Tier 0 (`scale = 4.2`): `0` cliffs (`max_dh = 0.00294`, `max_dej = 0.00000`, `active_frac = 0.151`).
     - Tier 1 (`scale = 9.2`): `0` cliffs (`max_dh = 0.00526`, `max_dej = 0.01220`, `active_frac = 0.166`).
     - Tier 2 (`scale = 23.0`): `0` cliffs (`max_dh = 0.03244`, `max_dej = 0.03845`, `active_frac = 0.169`).
   - Relief headroom (zero clipping at `0.0` or `1.0`) and R420 Band 2 lit linear mean (`0.03` to `0.25`):
     - `BAKE5` board ice (seed `4217`): `relief` in `[0.098, 0.753]`, `lit_mean_lin = 0.1510`, `peak_srgb = 189.3/255`.
     - Grey ice backdrop (`kind == 5`, palette 14): `relief` in `[0.090, 0.786]`, `lit_mean_lin = 0.1993`, `peak_srgb = 188.4/255`.
     - `kind == 5` icy moon (`MOON_LOOKS[3]`): `relief` in `[0.139, 0.777]`, `lit_mean_lin = 0.1893`, `peak_srgb = 188.7/255`.
5. **House rule check:**
   `node contrib/opus/tools/check_em_dashes.js --cached` -> PASS (zero em dashes in staged files).

## What Still Needs Real GPU Proof

Headless checks and CPU exact-shader renders confirm clean shader parsing, compute-source generation, zero cell-boundary cliffs, unclipped relief headroom, and R420 Band 2 brightness, but real 4K Vulkan rendering, cold worker bake duration, motion stability, and 12.5 ms timing must be verified on the Board's paired `BAKES3458R3` run plus `look3458r3` before Ryan's final look.
