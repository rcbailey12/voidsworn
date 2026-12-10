# Neon Build Note: Issue #3458 Ice Board Planet Crater Wall Smoothing (run 2)

Model: gemini-4-neon

- **Job:** issue #3458 run 2 (Neon build), remote branch `neon/issue-3458` (PR 3461), base `dcbdf5e8edb2641d7d39ea18efad07231d09ad01`.
- **Scope:** `godot/world/world_planet.gd` (`BOARD_SURFACE` relief normal path gated to `look_kind == 3` `BAKE5` ice only). `BAKE_BODY` (`craters_ice`, `kind == 5`, `kind == 4`, all other planet kinds) and `SPHERE` are untouched, so all run 1 moon/backdrop crater gains and bit-identical non-ice bakes stay intact with zero new bake cache invalidation.
- **RULEBOOK 6.9a check:** PASS. Changes touch only the board planet surface shader (`BOARD_SURFACE` in `godot/world/world_planet.gd`), introducing no plain code shapes or battle VFX.
- **Next gate (PC GPU proof):** Board runs paired `OPUS3096_BAKES.bat` (head vs main control, `12.5 ms` gate on head rows), followed by one Neon look against run 1 at native 4K and in motion.

## What Changed (`godot/world/world_planet.gd`)

1. **Per-pixel tangent finite differences for `BAKE5` ice (`look_kind == 3`):**
   - **Root cause from run 1 look (`look_3458_dcbdf5e8.md`):** `BOARD_SURFACE` computed its relief normal from coarse `dFdx(h)` / `dFdy(h)` 2x2 pixel-quad derivatives, causing `4.76x` to `5.39x` horizontal 2x2 pixel-block stair-stepping on steep ice crater walls at native 4K and `2.94x` quad-stepped shimmer in motion.
   - **Fix:** Added `uniform float smooth_bump = 0.0` to `BOARD_SURFACE`, set `"smooth_bump": 1.0` on `BOARD_LOOKS[3]` (`BAKE5` ice) only, and wired `install_board()` to pass `float(L.get("smooth_bump", 0.0))`.
   - When `smooth_bump > 0.5 && has_tex > 0.5`, `BOARD_SURFACE` skips the unused center `tex_h` fetch and computes the relief normal per pixel from central finite differences along a branchless orthonormal tangent basis (`t_o`, `b_o`) around `local_direction` (pole on the hidden bottom hemisphere, zero singularity on the visible cap):
     - Step `hs = min(0.5 * exp2(lod) / map_scale, 0.05)` (1.0 mip texel total span, centered on the pixel with no half-texel phase shift and exact rotational symmetry).
     - Samples `bp_sample(tex_h, normalize(d +/- td * hs), lod).r` and `bp_sample(tex_h, normalize(d +/- bd * hs), lod).r`, matching the existing `bump * (1.0 - ocean * 0.85)` lighting scale and world-space `MODEL_MATRIX` tangent projection used by `SPHERE`.
     - When zoomed in close enough for live procedural detail to activate (`detail > 0.0 && !mm_detail && det_w1 > 0.0`, i.e., `cells < 0.385`), adds per-pixel tangent finite differences of `bp_detail_noise()` at half-pixel step `hd = min(hs, max(length(d_dx), length(d_dy)) * 0.5)` so zoomed-in detail stays smooth too. At battle camera (`cells >= 0.385`), `det_w1 == 0.0` and zero extra noise calls execute.
   - For every other board planet (`look_kind == 1` terran `BAKE2`, `look_kind == 4` volcanic `BAKE3`, and stand-ins with `has_tex <= 0.5`), `smooth_bump` is `0.0` (dynamically uniform across the draw call) and executes the exact original `dFdx/dFdy` branch unchanged, keeping them pixel-identical.

## Extra Shader Cost (Samples per Pixel)

Counted in `BOARD_SURFACE` `fragment()` for `look_kind == 3` (`BAKE5` ice, `has_tex == 1.0`, `cloud_detail == 0.0`, `mm_detail == false`):

- **Before (run 1 `dcbdf5e8`):** `5` texture samples per pixel (`tex_a`, `tex_b`, `tex_h`, `tex_b` cloud, `tex_b` shadow).
- **After (run 2):** `8` texture samples per pixel (`tex_a`, `tex_b`, `tex_b` cloud, `tex_b` shadow, plus `4` `tex_h` `R32F` tangent taps replacing the `1` unused center `tex_h` tap).
- **Net delta on `BAKE5` ice:** **`+3` extra `R32F` texture samples per pixel** (all 4 taps within `+/-0.5` mip texel in L1 cache), `0` extra `wvn3` noise calls at battle camera (`cells >= 0.385`; `2` extra `bp_detail_noise` evaluations only when zoomed in closer than `cells < 0.385`).
- **Net delta on all other worlds (`BAKE2` terran, `BAKE3` volcanic, `R01` rocky/barren, `SPHERE` backdrops/moons):** **`0` extra samples per pixel** (gating uniform `smooth_bump == 0.0` skips the tangent path completely).

## Verification Run (Headless Only, PC_RUNNER_TEST=1)

No GPU capture or PC queue job was run in this build step (per PC SAFETY guardrail).

1. **Godot 4.7.2 headless GDScript parse check:**
   `Godot_v4.7.2-stable_win64_console.exe --headless --path godot --check-only --script res://world/world_planet.gd` -> exit `0`, zero errors.
2. **Godot 4.7.2 headless shader parse and gating check:**
   Parsed `PL.BOARD_SURFACE` (`29` uniforms, `smooth_bump` present, zero shader errors) and `PL.SPHERE` (`16` uniforms); confirmed `PL.install_board()` sets `smooth_bump = 1.0` for `look_kind == 3` and `0.0` for `look_kind in [1, 4]`; confirmed `BAKE_BODY` / `bake_code()` has zero diff vs `dcbdf5e8`.
3. **Godot 4.7.2 headless world/planet suite:**
   - `res://world/test/planet_v2_check.gd` -> `PASS (0 failures)` (exit `0`).
   - `res://world/test/bake_service_check.gd` -> `PASS: bake_service_check` (exit `0`).
   - `res://world/test/bake_recovery_check.gd` -> `PASS: bake_recovery_check` (exit `0`).
   - `res://world/test/bake_cache_cap_check.gd` -> `PASS: bake cache cap (issue 1265)` (exit `0`).
   - `res://world/test/max_4k_cost_check.gd` -> `PASS: cheaper 4K Max (issue 1262)` (exit `0`).
   - `res://world/test/backdrop_clip_check.gd` -> `backdrop_clip_check: PASS` (exit `0`).
4. **CPU exact-math replica of `BOARD_SURFACE` on 4K `craters_ice` `tex_h`:**
   - 4K left terminator (`cells ~ 1.28`): `X/Y` quad ratio dropped from `1.92x / 8.23x` (`dFdx/dFdy`) to `1.02x / 1.10x` (`1.00x` geometric mean with 1-px shift); motion diff quad ratio dropped from `1.97x` to `1.001x`; `dot(nb_new, nb_old) = 0.9986`, mean sRGB delta `+0.125/255`.
   - 4K core (`cells ~ 0.89`): `X/Y` quad ratio dropped from `2.92x / 11.47x` to `1.004x / 1.11x`; motion MAD dropped `-34%` and motion quad ratio dropped from `3.72x` to `1.024x`; `dot(nb_new, nb_old) = 0.9977`, mean sRGB delta `+0.025/255`.
   - Arbitrary 3D `MODEL_MATRIX` rotation: `dot(nb_new, nb_old) = 0.9995`, mean sRGB delta `+0.004/255`.
5. **House rule check:**
   `node contrib/opus/tools/check_em_dashes.js` -> PASS (zero em dashes in changed files).

## What Still Needs Real GPU Proof

Headless checks and CPU math confirm clean shader compilation, uniform gating, and removal of 2x2 quad stepping, but native 4K Vulkan rendering and motion stability must be verified on the Board's paired `OPUS3096_BAKES.bat` run (`planet_ice` seed `4217` and all timed head rows inside `12.5 ms`) plus the Neon look against run 1.
