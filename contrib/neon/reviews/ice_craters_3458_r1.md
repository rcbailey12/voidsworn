# Neon Build Note: Issue #3458 Ice World Crater Depth and Slash Fix (run 1)

Model: gemini-4-neon

- **Job:** issue #3458 run 1 (Neon build), remote branch `neon/issue-3458`, base `claude/project-thread-5786rw` (`c8d50f9ed6183662b927053721951352df12fda3`).
- **Scope:** `godot/world/world_planet.gd` (`BAKE_BODY` `kind == 5` ice body only). No other planet kind, bake size, galaxy, or sun file is changed.
- **RULEBOOK 6.9a check:** PASS. Changes touch only the GPU-baked planet/moon surface shader (`world_planet.gd`), introducing no plain code shapes or battle VFX.
- **Next gate (PC GPU proof):** Board queues `tools/pc/jobs/OPUS3096_BAKES.bat <head sha> c8d50f9ed6183662b927053721951352df12fda3` (relay `pc-out-3458`), followed by a Neon look on the real 4K captures and before/after crops for Ryan.

## What Changed (`godot/world/world_planet.gd`)

1. **Slash marks eliminated via `craters_ice()` (gated to `kind == 5`):**
   - **Root cause:** In `craters_r()`, searching only the 2x2x2 neighbourhood around `floor(p - 0.5)` while normalizing off-sphere cell centres (`cp = normalize(c + 0.25 + 0.5 * rand3)`) shifts projected crater centres `cp * scale` by up to ~1.0 cell along the grid axes, landing right beside or outside the cell's 2x2x2 visibility box `[c - 0.5, c + 1.5]`. Combined with the outer rim tail extending to `~1.5 * r` (`0.72 / scale`), craters were sliced off cleanly at `p_i = k + 0.5` grid planes, creating the vertical and triangular slashes seen on `crop_2.png` of `look_3096r3_9479eda0`.
   - **Fix:** Added `craters_ice(vec3 d, float scale, float dens, float off)` searching the 3x3x3 neighbourhood around `ivec3(floor(d * scale))` with integer `ivec3` sums (preserving the issue 1939 RTX 5080 hash-seam guard). Each crater is emitted only from the unique cell containing its sphere-projected centre (`ivec3(floor(cp * scale)) == ic`), guaranteeing a full `1.0 / scale` margin on every axis. With `r <= 0.48 / scale` and the rim tapered smoothly to zero by `u = 1.60` (`1.0 - smoothstep(1.30, 1.60, u)`), maximum reach is `0.768 / scale < 1.0 / scale`, so no crater can ever touch a cell boundary.
   - **Why gated to `kind == 5`:** Modifying shared `craters_r()` would change crater placement and rim cutoffs on `kind == 4` barren moons and `kind == 3` volcanic pits. Leaving `craters_r()` and `craters()` completely untouched guarantees `kind == 4` moons and every other planet kind remain bit-for-bit pixel-identical to the base.

2. **Real ice crater depth at two scales, normal-driven lighting (R558 one model):**
   - Replaced `cr = craters(d, 10.0, 0.25) * 0.3` (which delivered only `+/-0.036` relief swing, ~9 levels in 8-bit `tex_b.b`) with two scales: `cr = craters_ice(d, 10.0, 0.30, 0.0) * 0.92 + craters_ice(d, 26.0, 0.26, 17.3) * 0.46`.
   - Raised crater relief contribution to `cr * 0.42` (matching `kind == 4` barren crater relief scale after 3096 r3) with a steeper dish bowl (`-(1.0 - u * u * sqrt(u)) * 0.62`, avoiding `pow(0.0, y)` edge cases) and a crisp raised rim (`0.32`, width `0.16`) plus subtle central peaks (`0.22`) on large bowls.
   - Reduced crater albedo coupling from `cr * 0.2` (which painted flat grey rings onto a near-flat height map) to `cr * 0.08`, so bright frosted floors stay clean while sunlit rims and night-side inner walls shade directly from the baked relief normal in `SPHERE` and `BOARD_SURFACE`.
   - Kept the Nov 23 ice palette, wide older-ice bands, blue-grey chaos blocks, fine fractures, and glossy `ocean` sheen unchanged.
   - Zero per-frame shader changes (`SPHERE` and `BOARD_SURFACE` are untouched); `craters_ice()` runs once during the cold worker bake only, so runtime battle frame time and GPU ms remain unaffected.

## Verification Run (Headless Only, PC_RUNNER_TEST=1)

No GPU capture or PC queue job was run in this build step (per PC SAFETY guardrail). Headless and CPU math checks run in this worktree:

1. **Godot 4.7.2 headless GDScript parse check:**
   `Godot_v4.7.2-stable_win64_console.exe --headless --path godot --check-only --script res://world/world_planet.gd` -> exit `0`, zero errors.
2. **Godot 4.7.2 headless shader parse and compute-source check:**
   Parsed full `PL.bake_code()` (all `9` uniforms parsed cleanly with zero shader errors in `craters_ice` or `kind == 5`), and verified `world_bake.gd _compute_source()` for both single-pass backdrop (`board=false`, `22,153` chars, `144` uniform bytes) and 3-pass board (`board=true`, `22,045` chars, `144` uniform bytes) -> `verify_shader: PASS (0 failures)`.
3. **Godot 4.7.2 headless world suite:**
   - `res://world/test/planet_v2_check.gd` -> `PASS (0 failures)` (exit `0`).
   - `res://world/test/bake_service_check.gd` -> `PASS` (exit `0`).
   - `res://world/test/bake_recovery_check.gd` -> `PASS` (exit `0`).
   - `res://world/test/bake_cache_cap_check.gd` -> `PASS` (exit `0`).
   - `res://world/test/max_4k_cost_check.gd` -> `PASS` (exit `0`).
4. **CPU exact-math verification (Python/NumPy replica of `BAKE_BODY`, `SPHERE`, `BOARD_SURFACE`):**
   - Cell-boundary discontinuity check across `50,000` samples on a tilted great circle (`dt = 0.000126 rad`):
     - Old `craters_r`: `12` cliff jumps (`max = 0.59261`) at `scale = 10.0`; `11` cliff jumps (`max = 0.48032`) at `scale = 26.0`.
     - New `craters_ice`: **`0` cliff jumps** (`max = 0.01724` at `scale = 10.0`, `0.04491` at `scale = 26.0`, both strictly below continuous rim slope).
   - Angular density uniformity across `0.5 rad` cones (`scale = 10.0`, `total = 490`, expected `30.0`): axis `35`, edge `32`, diagonal `30`.
   - Relief range and brightness headroom (`kind == 5`): `relief` stays inside `[0.067, 0.785]` (zero clipping at `0.0` or `1.0`), lit linear mean stays inside R420 Band 2 (`0.1502` backdrop vs `0.1508` base; `0.1245` board vs `0.1259` base; `0.1924` moon vs `0.1931` base), and peak sRGB stays at `163-201/255` (zero blown highlights).

## What Still Needs Real GPU Proof

Headless checks and CPU math confirm shader validity, zero boundary discontinuities, relief headroom, and unchanged `kind == 4` code paths, but real 4K Vulkan rendering must be judged on the Board's paired `OPUS3096_BAKES.bat` capture (`planet_ice` seed `4217`, `belt` grey ice backdrop, and `kind == 5` moons) at cam 26 and native 4K crops, plus confirming all timed head rows stay inside `12.5 ms`.
