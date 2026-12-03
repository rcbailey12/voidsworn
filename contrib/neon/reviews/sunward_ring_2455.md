# Diagnosis and Fix: Sunward Death Front Ring Blocky Square Cut-Outs (Issue 2455)

**Answer (lead finding):** The blocky square cut-outs around the Sunward death front ring are **not** depth clipping, a half-res buffer, a nearest-sampled mask, a screen-space/clustered tile artefact, or a `VS_LAYER_SPLIT` interaction. They are an **NVIDIA RTX 5080 SPIR-V/SASS compiler CSE rounding bug in the shared FX 2D value noise `vnoise(vec2 p)`** at `godot/fx/fx_shaders.gd:42-47` (called through `fbm()` at lines `48-53` by `RING_DEATH_FRONT` at lines `1200-1206`). It is the exact same RTX 5080 lattice-corner bug previously fixed in world noise (`godot/world/world_shaders.gd:11-12,26-34`, issue 1939), which had never been ported to `godot/fx/fx_shaders.gd`.

**Smallest fix at the shared source:** Convert the floored lattice coordinate `i` to `ivec2 ic = ivec2(i);` and sum the corner offsets in whole integers (`ic + ivec2(1, 0)`, etc.) before converting to `vec2` in `vnoise(vec2 p)` (`godot/fx/fx_shaders.gd:42-47`), with a regression guard in `godot/fx/test/faction_death_style_check.gd`. Every clean lattice cell keeps exact mathematical identity (other factions' rings do not change, Glasswrights still have none), and zero issue-2419 layered-effects files are touched.

- **Seat:** Neon (Gemini 4 Neon High, T3 Code)
- **Branch:** `neon/issue-2455` (base `main` at `bfe9d3dba`)
- **Engine / GPU verified:** Godot `4.7.2.stable.official.ed1daf0bf`, Vulkan `1.4.351` Forward+, NVIDIA GeForce RTX 5080

---

## 1. Exact Cause (Code Line and Compiler Mechanism)

In `godot/fx/fx_shaders.gd:41-53`:

```glsl
float h21(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}
float fbm(vec2 p) {
	float a = 0.5;
	float s = 0.0;
	for (int k = 0; k < 4; k++) { s += a * vnoise(p); p = p * 2.03 + vec2(1.7, 9.2); a *= 0.5; }
	return s;
}
```

And in `RING` (`godot/fx/fx_shaders.gd:1200-1206`):

```glsl
	} else if (k == RING_DEATH_FRONT) {
		float n = fbm(p * 4.5 + vec2(seed * 8.0, t * 1.8));
		float ragged = (r - mix(0.77, 0.94, n)) / mix(0.07, 0.13, t);
		float envelope = smoothstep(0.03, 0.38, t) * (1.0 - smoothstep(0.45, 1.0, t));
		// A slow, bounded colour wash, not a second flash. Premultiplied so the front cannot go HDR.
		alpha = min(0.18, exp(-ragged * ragged) * smoothstep(0.28, 0.70, n) * vCol.a * envelope);
		base = clamp(vCol.rgb, 0.0, 1.0);
```

### What happens on the RTX 5080

1. Because `h21()` is inlined four times inside `vnoise()`, NVIDIA's Vulkan shader compiler applies distributive common-subexpression elimination (CSE) across the four lattice corners: instead of computing `(i + vec2(1.0, 0.0)) * vec2(123.34, 456.21)`, it computes `base = i * vec2(123.34, 456.21)` once and evaluates the offset corners as `base + vec2(123.34, 0.0)` and `base + vec2(0.0, 456.21)`.
2. In IEEE-754 float32, `(i * c) + c` rounds twice (after multiply and after add) and differs by 1 ULP from `(i + 1.0) * c` at specific integer coordinates. For example:
   - `i.x = 5` (`i.x + 1 = 6`): `6.0 * 123.34 = 740.04` (`0x4439028f`) vs `(5.0 * 123.34) + 123.34 = 740.0399` (`0x4439028e`), a `6.1e-5` difference.
   - `i.y = -3` (`i.y + 1 = -2`): `-2.0 * 456.21 = -912.42` (`0xc4641ae1`) vs `(-3.0 * 456.21) + 456.21 = -912.42004` (`0xc4641ae2`), a `6.1e-5` difference.
3. Inside `h21`, `p += dot(p, p + 45.32); return fract(p.x * p.y);` has a local derivative around `46 * 92 ~= 4,200x`. That 1-ULP error is amplified directly into a `0.12` to `0.66+` hash jump (and wraps `fract()` across `0.0 <-> 1.0` at larger octave integers where `|i|` reaches `~40`).
4. When `p` crosses a broken integer lattice line, the left cell evaluates `h21(i + (1, 0))` via `(i * c) + c`, while the right cell evaluates `h21(i_next)` via `i_next * c`. The shared corner disagrees on the two sides of the cell boundary, slicing a razor-sharp horizontal or vertical step across the entire cell.
5. `fbm()` runs 4 octaves (`scale = 4.5, 9.135, 18.544, 37.644`), and `RING_DEATH_FRONT` passes `n` through both `smoothstep(0.28, 0.70, n)` and `exp(-ragged * ragged)`. A hash jump on any octave drops `alpha` straight from `0.18` to `0.00` in 1 pixel, producing nested blocky rectangular cut-outs at all four octave scales.

---

## 2. Evidence That Proves the Cause and Rules Out Every Alternative

### A. Existing PC captures (`opus2438ring`, `opus2438occl`) vs cloud Lavapipe renders

- **Lavapipe vs RTX 5080 on byte-identical shader code:** `git diff 0b6b7f7ce9f2..3479d92f -- godot/fx/fx_shaders.gd` is empty. Yet `contrib/opus/experiments/layer_split_fx/before/ls_sunward_death__c26__today.mp4` and `ls_glass_death__c26__today.mp4` (frame 60, Lavapipe CPU Vulkan) are 100% smooth with zero squares, while `opus2438ring` (`3479d92f` and `62e28e8f`, RTX 5080 Vulkan) shows sharp rectangular tiles on both Sunward and pre-drop Glasswright rings.
- **Tiles are locked to ring UV `p`, not screen tiles or depth:**
  - In `opus2438ring` Sunward c26 (`R ~= 865 px` at `f060`), the strongest vertical cliffs (`x = 1334, 1402, 1463` at `f060`, center `cx ~= 960`) expand outward to `x = 1366, 1439, 1504` at `f064`: radial expansion factors `406/374 = 1.0856`, `479/442 = 1.0837`, `544/503 = 1.0815`, matching the ring quad's expansion exactly.
  - Between `c26` and `c170` (`R ~= 119 px`), the square tiles scale down proportionally by ~7.3x with the ring quad's screen radius.
  - Between Sunward (`opus2438ring/out_new/sunward`) and pre-drop Glasswright (`opus2438ring/out_old/glass`, no smoke), both rings exhibit the exact same multi-octave tile spacings (~192 px, ~95 px, ~47 px at c26), shifted to different pixel positions because `ring_seed` differs.
  - This rules out depth/soft-particle sampling, half/quarter-res buffers, screen-space or clustered lighting tiles, occlusion by another mesh/smoke layer, and `VS_LAYER_SPLIT` (all captures ran with `VS_LAYER_SPLIT` off).
- **Why the 2438 card slide (`62e28e8f`) changed nothing and why `opus2438occl` showed tiles over the nearer ship:**
  - Sliding the card toward the camera did not alter `vUv` (`p`) or `vnoise()`, so the blocky cut-outs were unchanged (mean diff 0.78).
  - `opus2438occl` was captured at commit `457eb902`, whose parent is `62e28e8f` (before `80a1d48c` reverted the 3-ring-size camera slide). Because that slide was still active at `457eb902`, the ring card sat closer to the camera than the nearer Directorate cruiser (`20` units ahead) and drew its blocky `vnoise` tiles over the nearer hull in `f060` and `f064`.

### B. Direct RTX 5080 GPU reproduction and bit-exact proof

Tested directly on this PC's NVIDIA GeForce RTX 5080 (Godot 4.7.2 Forward+, Vulkan 1.4.351, isolated throwaway profile):

1. **Single-octave `vnoise(p * 4.5 + vec2(3.2, 0.9))` (`512x512`):**
   - **Before (`godot/fx/fx_shaders.gd:46`, float `i + vec2(...)`):**
     - `max_dx = 0.8941`, `max_dy = 0.8353`, `405` horizontal cliff pixels and `485` vertical cliff pixels (`> 0.06/px`).
     - Seams occur at pixel `x = 414` (`q.x = 6.0`, i.e., `i.x = 5`) and pixel `y = 90` (`q.y = -2.0`, i.e., `i.y = -3`). Every other cell in the `9x9` lattice matches exact `vnoise` to `0.00`.
     - Comparing the rendered RTX 5080 PNG against a Python float32 simulation of the CSE model `(i * c) + c` gives a maximum error of **`0.00308`** (< 1 LSB of 8-bit color) across all 262,144 pixels.
     - Testing non-mutating parameter `h21(vec2 pin)` produces the exact same `0.8941` seam, ruling out parameter mutation.
   - **After (`ivec2 ic = ivec2(i);` whole-number corners):**
     - `max_dx = 0.0275`, `max_dy = 0.0275`, **`0` horizontal jumps and `0` vertical jumps**.
     - Matches exact mathematical float32 `vnoise` to **`0.00307`** (< 1 LSB) across all 262,144 pixels.

2. **Full verbatim `SH.RING` (`RING_DEATH_FRONT`, `768x768`, MSAA 4x, Sunward `light = [1.0, 0.8, 0.55]`, `alpha = 0.26`, `life = 0.64`) across 15 cases (5 seeds x 3 timestamps `t = 0.25, 0.50, 0.72`):**
   - Measured strictly inside the ring disc (`r <= 0.96 * radius_px`):
   - **Before:** Every single case of the 15 had severe interior square cliffs (`max_step` from `0.2941` to `0.4549` per pixel).
   - **After (`ivec2`):** Worst interior `max_step` across all 15 cases dropped from **`0.4549` to `0.0706`** (smooth 4th-octave gradient only; zero square cut-outs anywhere in any of the 15 renders).

---

## 3. Proposed Fix and Shared-File Ownership Notes

- **Changed files on `neon/issue-2455`:**
  1. `godot/fx/fx_shaders.gd` (lines 42-49): sum `vnoise()` lattice corner offsets in `ivec2` before converting to `vec2`, matching `godot/world/world_shaders.gd:11-12` (issue 1939).
  2. `godot/fx/test/faction_death_style_check.gd` (lines 73-76): add a regression guard asserting `SH.COMMON` uses `ivec2 ic = ivec2(i);` and never `h21(i + vec2(`.
  3. `contrib/neon/reviews/sunward_ring_2455.md` (this diagnosis).
- **Shared-file note for Board merge ordering (issue 2419):**
  - `godot/fx/fx_shaders.gd` is shared with the layered-effects path (`godot/fx/layers/scorch.gd` patches `SH.HOLE` and `SH.MARK` via string targets far below `COMMON`, and `core.gd`/`smoke.gd`/`sparks.gd` prepend `SH.COMMON`). No file under `godot/fx/layers/` or `godot/fx/fx_death.gd` was edited here, so there is no merge conflict with issue 2419.
- **Impact on other factions and effects:**
  - `vec2(ivec2(i) + ivec2(dx, dy))` is mathematically identical to `i + vec2(dx, dy)` for all `|i| < 2^23`. Other factions' rings (and all other `vnoise`/`fbm` effects in `fx_shaders.gd`) keep their exact look while also shedding the RTX 5080 lattice seams. Glasswrights remain ringless (R487).
- **Follow-up note for issue 2419 / Board (not changed here to respect file ownership):**
  - Four other shaders still hash float-summed lattice corners and carry the same RTX 5080 CSE risk:
    - `godot/fx/layers/debris.gd:31-35` (`eh(i + vec3(...))`, owned by issue 2419)
    - `godot/fx/layers/scorch.gd:89-95` (`burnt_hash(i + vec3(...))`, owned by issue 2419)
    - `godot/fx/layers/core.gd:73-79` (`h21(i + g + seed * 7.0)`, owned by issue 2419)
    - `godot/world/world_planet.gd:1033` (`n1`: `h1(i + 1.0)`)

---

## 4. Verification Status

- Direct RTX 5080 Vulkan 1.4.351 shader verification passed (15/15 real-parameter Sunward `RING_DEATH_FRONT` cases clean, worst interior step down from `0.4549` to `0.0706`; single-octave `vnoise` 0 jumps, max diff vs exact math `0.00307`).
- Headless Godot checks passed locally on `neon/issue-2455`: `load_all.gd` (582 scripts, 19 scenes, 0 failed), `faction_death_style_check.gd` (with `VS_LAYER_SPLIT` off and `all`, 0 failures), `fx_kind_registry_check.gd`, `hit_recipe_check.gd` (0 failures), and `flash_area_check.gd` (0 failures).
- Standing checks passed locally: `shader_pow_2092.js`, `check_em_dashes.js`, and `fleet_list.js --check-page`.
- Full PC `look_bench` confirmation (`godot/bench/look_moments_ring_2438.json`: `ls_sunward_death` and `ls_sunward_death_occluded` at cameras 26 and 170) should run through the PC GPU queue once CI is green (RULEBOOK 3.4, 3.12).
