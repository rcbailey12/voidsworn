# Neon Look Review: Issue #3458 Icy Moon and Planet Craters (run 1, dcbdf5e8)

Verdict: FIX FIRST
Model: gemini-4-neon

- **Item:** issue #3458 run 1 (Neon build on `neon/issue-3458` at `dcbdf5e8edb2641d7d39ea18efad07231d09ad01`) vs control `main` (`66f40591f581b121b102e502431b71208f60d8ec`), paired `OPUS3096_BAKES.bat`.
- **RULEBOOK 6.9a check:** PASS. No visible effect in any captured frame is a plain code shape (no untextured spheres, quads or particles without authored textures, flipbooks or meshes). `dcbdf5e8` edits only the GPU-baked `kind == 5` planet/moon shader in `godot/world/world_planet.gd` and adds a build note in `contrib/neon/reviews/ice_craters_3458_r1.md`.
- **Relay and completeness:** branch `pc-out-3458` in `rcbailey12/voidsworn-relay-2` at `0e3b17859dfb8c83389a4af8e9b733f63416b8ca`, folder `bakes_20261209_dcbdf5e8`. `README_pc.md` reports `all the pin: True`, `Missing: none`, `done.txt: PASS`, `gate_over.txt: none`, `50/50` native `3840x2160` 4K captures (`25` per side) with `50/50` matching clean `.provenance.json` receipts (`0` mismatches, `source_dirty: false`).
- **Lead summary:** The baked `kind == 5` crater recipe (`craters_ice()` in `godot/world/world_planet.gd:664-691`) is a clear win on every `SPHERE`-rendered icy body: the grey ice backdrop planet (`memory_belt_battle_1/2`) and both `kind == 5` ice moons (`perf_belt`, `perf_planet_terran`) now show realistic, silky-smooth multi-scale bowls with bright sunlit rims, shadowed night-side inner walls, zero straight-edge slashes, identical ice palette/bands/chaos/sheen, and `0.0 / 0` bit-identical bakes on every `kind == 4` rocky moon and non-ice body. **However, one visual defect blocks merge (FIX FIRST):** on the centerpiece `BAKE5` ice board planet (`perf_planet_ice`, `memory_planet_ice_battle_1/2`), `BOARD_SURFACE` (`godot/world/world_planet.gd:557-565`) computes its relief normal from coarse `dFdx(h)` / `dFdy(h)` 2x2 pixel-quad derivatives. Now that `craters_ice()` puts real steep crater walls into `tex_h`, every dark crater wall and small rim on `BAKE5` breaks into chunky 2x2 pixel stair-steps (`X inter/intra` quad ratio `4.764x` on `perf_planet_ice`, `5.387x` on `memory_planet_ice_battle_1`, vs `1.001x` on `SPHERE`) that are visible at 1:1 native 4K, blatant at 2x zoom, and shimmer across moving frames (`|frame_1 - frame_0|` MAD jumped `4.77x` with `2.939x` X quad-stepping). Replacing the `tex_h` normal gradient on `BAKE5` with per-pixel tangent finite differences (gated to `look_kind == 3` ice so `BAKE2`/`BAKE3` stay pixel-identical) fixes this cleanly with no change to `bake_code()` or cache keys.

## Before/After Crops Saved (labelled control `66f40591` vs head `dcbdf5e8`)

1. `contrib/neon/reviews/look_3458_dcbdf5e8_crop_1.png` (`1086x453`, native 1:1): Grey ice backdrop planet (`memory_belt_battle_1.png`, `(0..540, 235..660)`). Shows flat soap bubbles and vertical slashes on control replaced by smooth, deeply carved multi-scale craters on head (`SPHERE`, `1.001x` quad ratio).
2. `contrib/neon/reviews/look_3458_dcbdf5e8_crop_2.png` (`1406x708`, native 1:1): `BAKE5` ice board planet core (`perf_planet_ice/warm/frame_0.png`, `(1560..2260, 500..1180)`). Shows real multi-scale bowls on head, plus the 2x2 pixel stair-stepping visible at 1:1 along the left and upper-left shadowed crater walls.
3. `contrib/neon/reviews/look_3458_dcbdf5e8_crop_3.png` (`1126x708`, top 1:1 + bottom 2x): `BAKE5` upper-left terminator (`perf_planet_ice/warm/frame_0.png`, top `(1430..1990, 370..770)` 1:1 showing the horizontal straight-edge slash on control gone on head; bottom `(1540..1820, 760..885)` 2x crop clearly exposing the FIX FIRST `4.76x` 2x2 `dFdx/dFdy` pixel blocks on head).
4. `contrib/neon/reviews/look_3458_dcbdf5e8_crop_4.png` (`1058x569`, 1:1 + 2x): Top and middle rows show both `kind == 5` ice moons (`perf_belt` `(680..940, 0..115)` and `perf_planet_terran` `(2415..2675, 0..115)`) at 1:1 and 2x zoom with crisp terminator craters; bottom row shows `kind == 4` rocky moons (`perf_planet_rocky` `(3510..3770, 0..140)` and `memory_planet_ice_battle_1` `(1460..1720, 0..140)`) at 1:1 confirming unchanged rocky craters.

---

## Answers to Checklist Items 1 to 6

### 1. Icy moons and icy backdrop planet: real bowls with lit rims and shadowed inner walls

**Status: PASS on `SPHERE` bodies (grey ice backdrop + both `kind == 5` moons); FIX FIRST on `BAKE5` board planet (`BOARD_SURFACE` 2x2 quad stair-stepping).**

- **Belt row grey ice backdrop (`memory_belt_battle_1.png` and `memory_belt_battle_2.png`, `control` vs `head`, interior box `(0..540, 235..660)` avoiding top-left HUD, full box `(0..560, 0..670)`, `crop_1.png`):**
  - On `control`, craters read as faint flat grey rings (`lap4 = 1.981` on `battle_1`, `1.973` on `battle_2`).
  - On `head`, craters read as crisp, realistic bowls across two scales with bright sunlit rims, shadowed inner walls on the night-side half, and subtle central peaks inside the largest basins (`lap4 = 4.566` on `battle_1`, **`+130.4%`**; `4.525` on `battle_2`, **`+129.4%`**; `mad = 2.374 / 2.466`, `max = 89 / 91`). Because `SPHERE` uses per-pixel tangent finite differences (`world_planet.gd:970-989`), rims are completely smooth (`X inter/intra = 1.001x`, `Y = 0.976x`).
- **`kind == 5` icy moons (`crop_4.png`):**
  - `perf_belt/warm/frame_0.png` `(680..940, 0..115)`: `control` is an almost featureless smooth disc (`lap4 = 3.973`); `head` reveals clear multi-scale bowls and shadowed rims along the terminator (`lap4 = 4.924`, **`+24.0%`**, `mad = 2.837`, `max = 37`).
  - `perf_planet_terran/warm/frame_0.png` `(2420..2670, 0..105)`: `control` is smooth (`lap4 = 2.659`); `head` shows crisp terminator craters of varied sizes (`lap4 = 3.769`, **`+41.7%`**, `mad = 0.474`, `max = 30`).
- **`BAKE5` ice board planet, seed `4217` (`perf_planet_ice/warm/frame_0.png` and `memory_planet_ice_battle_1.png`, core `(1560..2260, 500..1188)`, full `(1410..2410, 360..1380)`, upper-left terminator `(1430..2000, 370..820)`, `crop_2.png` and `crop_3.png`):**
  - Crater depth and multi-scale variety are dramatically better than `control`'s blurry painted rings: `perf_planet_ice` core `lap4` rose from `4.452` to `10.017` (`+125.0%`, `mad = 5.014`); `memory_planet_ice_battle_1` core `lap4` rose from `3.930` to `9.082` (`+131.1%`, `mad = 4.644`).
  - **FIX FIRST defect on `BAKE5`:** Unlike `SPHERE`, `BOARD_SURFACE` computes relief shading from coarse `dFdx(h)` / `dFdy(h)` derivatives, which forces every steep crater wall on `BAKE5` into chunky 2x2 pixel blocks visible at native 1:1 4K (`crop_2.png`) and unmistakable at 2x zoom (`crop_3.png`). Detailed numbers and root cause are in Item 5 ("Anything new") and "Likely cause" below.

### 2. No vertical or triangular slash marks or straight crater edges anywhere

**Status: PASS.**

- **Grey ice backdrop (`memory_belt_battle_1.png`, `(0..540, 235..660)`, `crop_1.png`):** The vertical straight-edge clipping slashes visible on `control` near `(55..195, 360..540)` (the exact `look_3096r3_9479eda0` `crop_2` finding) are completely gone on `head`.
- **`BAKE5` ice board (`perf_planet_ice/warm/frame_0.png`, `(1430..1990, 370..770)`, `crop_3.png` top):** The horizontal D-shaped sliced crater (`control`, center-right above the hex grid around `(1740..1800, 520..560)`) and smaller clipped crescent chips are completely gone on `head`; every crater closes smoothly into a full circle.
- **Full-sphere raw baked relief inspection (`tex_b.b`):** Visual inspection of the baked `4096x2048` grey ice relief (`out_head/memory_belt_bakes/6d4eca013041...png` vs `out_control/.../113a6ce2ea57...png`) and `2048x1024` ice moon relief (`out_head/perf_belt/bakes/f5aafaddd50b...png` vs `out_control/.../10301add59b0...png`) confirms dozens of D-shaped and triangular clipped craters on `control` are replaced by 100% intact circular bowls with smooth tapered rims across the full sphere on `head`. Relief dynamic range expanded cleanly from `[83..146]` (`std = 6.66`) to `[0..204]` (`std = 16.93`) on 4K and `[86..144]` (`std = 7.32`) to `[8..208]` (`std = 17.38`) on 2K with zero straight edges.

### 3. Ice look kept: same colours, bands, chaos blocks and sheen

**Status: PASS.**

- **Raw baked `tex_a` (`kind == 5`) comparisons:**
  - `4K` grey ice backdrop (`86ccef53d5f5` head vs `fa8ed9e0e27a` control): mean RGB `(196.01, 204.96, 213.25)` vs `(196.12, 205.08, 213.36)` (delta `<= 0.12/255` per channel). On crater-free ground pixels (`|d_relief| == 0`, `53.5%` of the map), albedo `mad = 0.0203/255` (`0.18% > 1`), proving glacial plains, wide older-ice bands, and blue-grey chaos blocks are unchanged. The glossy sheen mask (`tex_a.a` = `ocean`) is **bit-for-bit identical** (`max_diff = 0`, mean `107.40` vs `107.40`).
  - `2K` ice moon (`cbe18ccd7f11` head vs `e69cfb2bad3d` control): mean RGB `(186.91, 197.41, 209.28)` vs `(187.03, 197.54, 209.41)`; crater-free ground albedo `mad = 0.0186/255`; glossy sheen mask (`tex_a.a`) **bit-for-bit identical** (`max_diff = 0`, mean `104.48` vs `104.48`).
- **Rendered frame colour preservation:**
  - Grey ice backdrop (`memory_belt_battle_1.png`, `(0..540, 235..660)`): mean RGB `(72.9, 71.9, 72.4)` head vs `(72.9, 71.9, 72.5)` control; std `(53.6, 54.7, 54.4)` vs `(53.6, 54.7, 54.4)` (identical to `0.1/255`). Blue-grey chaos patches at `(45..180, 320..410)` and `(200..300, 520..590)` sit in the exact same places with the same tone (`crop_1.png`).
  - `BAKE5` ice board (`perf_planet_ice/warm/frame_0.png`, `(1560..2260, 500..1188)`): mean RGB `(105.5, 116.4, 127.1)` head vs `(107.2, 118.2, 129.0)` control (expected `-1.8/255` mean dip from deep dark shadowed crater interiors, keeping the exact cool blue-grey glacial hue and bands).

### 4. Rocky `kind == 4` moons and every other body pixel-identical to control

**Status: PASS.**

- **Raw baked texture proof (every non-ice bake PNG across all 7 bake folders):**
  Every single non-ice world bake (`4096x2048` gas giant, `4096x2048` sky, and all `2048x1024` `kind == 4` rocky moons) is **100% bit-for-bit identical** between control and head (`ch_mad = [0.0, 0.0, 0.0, 0.0]`, `ch_max = [0, 0, 0, 0]`):
  - `perf_belt/bakes` (`5` non-ice files): gas giant `tex_a` (`f771c170d3fe` vs `6cc41879fb6f`), gas giant `tex_b` (`5b771c7f617b` vs `a2f30ed3da6a`), sky (`75da952319ae` vs `75da952319ae`), `kind == 4` moon `tex_a` (`cbe183185930` vs `e03022f18f9b`), `kind == 4` moon `tex_b` (`831835d7615e` vs `b843bdba4b15`) -> all `0.0 / 0`.
  - `perf_planet_{rocky,terran,ice,volcanic}/bakes`: sky + `kind == 4` moon `tex_a`/`tex_b` -> all `0.0 / 0`.
  - `memory_planet_ice_bakes`: sky (`63533ab014bc`) + BOTH `kind == 4` moons (`315b5e5b63c9`, `a0be66b8ea1f`, `d43143242ad6`, `df72b4fbbe8c` vs `786f23563cd6`, `dc5a7b14a8eb`, `826ea6f795a9`, `ef519e3ba2f6`) -> all `0.0 / 0`.
  - `memory_belt_bakes`: sky (`63533ab014bc`) -> `0.0 / 0`.
- **Rendered 4K screenshot diffs on non-ice bodies (note on `TIME` phase):**
  Because `SPHERE` spins backdrops by `TIME * spin` (`world_planet.gd:950`), `ROCKY_SURFACE`/`BOARD_SURFACE` drift clouds by `TIME * cloud_rate`, and background nebula/asteroids animate continuously, control vs head `perf_*` frames captured with `1.1-6.7 s` differences in `battle_load_ms` show small phase-shift diffs despite identical textures:
  - `P1 Galaxy` (`memory_belt_battle_1_galaxy.png` and `memory_planet_ice_battle_1_galaxy.png`, `(1650..2190, 915..1245)`): `mad = 0.0000`, `max = 0`, `>0: 0.00%` (strictly pixel-identical).
  - `kind == 4` rocky moon (`memory_planet_ice_battle_1.png`, `(1460..1720, 0..110)`): box `mad = 0.0272` (`>2: 0.01%`), disc-only `mad = 0.1759`, `max = 2` (`0.00% > 2`), `lap4 = 5.392` vs `5.395` (`-0.1%`). `battle_2`: box `mad = 0.0605`, `max = 5`.
  - `kind == 4` rocky moons on `perf_*` (`frame_0.png`):
    - `perf_planet_rocky` `(3510..3770, 0..140)`: `mad = 0.3708` (`lap4 = 5.959` vs `5.959`, `+0.0%`; load delta `+3.99 s`).
    - `perf_planet_volcanic` `(3190..3460, 0..140)`: `mad = 0.4363` (`lap4 = 2.536` vs `2.504`, `+1.3%`; load delta `+4.65 s`).
    - `perf_planet_ice` `(3200..3470, 0..110)`: `mad = 0.1591` (`lap4 = 2.609` vs `2.611`, `-0.1%`; load delta `-4.53 s`).
    - `perf_planet_terran` `(1870..2090, 0..65)`: `mad = 0.142` (`lap4 = 4.127` vs `4.120`, `+0.2%`; load delta `+1.10 s`).
  - `BAKE3` volcanic board (`perf_planet_volcanic/warm/frame_0.png`): clean asteroid-free ground `(1750..2150, 950..1280)` `mad = 0.0182`, `max = 5` (`0.11% > 2`); full planet diffmap is pure black except for orbiting asteroids and `ROUND 1` fade banner (`lap4 = 7.253` vs `7.269`, `-0.2%`).
  - `R01` rocky board (`perf_planet_rocky/warm/frame_0.png`): diffmap is pure black across all ground (`lap4 = 13.032` vs `12.977`, `+0.4%`), differing only on drifting `r01_cloud` wisps and asteroids (`+3.99 s` load delta).
  - `BAKE2` terran board (`perf_planet_terran/warm/frame_0.png`): diffmap is pure black on open ground/sea, differing only on animated clouds (`+1.10 s` load delta; `lap4 = 7.905` vs `7.922`, `-0.2%`).
  - Gas giant backdrop (`perf_belt/warm/frame_0.png`, `(1860..3360, 0..620)`): identical `4K` bake PNGs (`0.0 / 0`), screen `mad = 1.086` (`rings (1900..2400, 250..560)` `mad = 0.688`) solely from `-6.71 s` `TIME * spin` load delta.

### 5. Timed rows (12.5 ms gate), `lanes.txt`, and anything new (aliasing, shimmer, blown highlights)

**Timing status: PASS (`16/16` head rows and `16/16` control rows inside `12.5 ms`).**

| Row | Stage / Run | Control frame med/p50 (ms) | Head frame med/p50 (ms) | Control GPU med (ms) | Head GPU med (ms) | Gate (12.5 ms) | `lanes.txt` (ctrl / head CPU load, 4 codex procs on all steps) |
| --- | --- | ---: | ---: | ---: | ---: | --- | --- |
| `perf belt` | `cold` | 5.50 | 5.97 | 4.12 | 4.12 | PASS | 48% / 26% |
| `perf belt` | `warm` | 4.96 | 4.55 | 4.13 | 4.14 | PASS | 39% / 28% |
| `perf planet_rocky` | `cold` | 9.03 | 8.33 | 4.22 | 4.15 | PASS | 62% / 65% |
| `perf planet_rocky` | `warm` | 7.88 | 7.56 | 4.19 | 4.17 | PASS | 45% / 56% |
| `perf planet_terran` | `cold` | 7.56 | 5.94 | 3.56 | 3.55 | PASS | 65% / 22% |
| `perf planet_terran` | `warm` | 5.44 | 5.56 | 3.55 | 3.55 | PASS | 27% / 17% |
| `perf planet_ice` | `cold` | 5.74 | 5.68 | 3.68 | 3.69 | PASS | 23% / 28% |
| `perf planet_ice` | `warm` | 6.16 | 6.23 | 3.68 | 3.68 | PASS | 17% / 23% |
| `perf planet_volcanic` | `cold` | 5.07 | 4.43 | 3.22 | 3.23 | PASS | 23% / 20% |
| `perf planet_volcanic` | `warm` | 4.48 | 3.97 | 3.23 | 3.22 | PASS | 21% / 69% |
| `memory belt` | `map` | 5.24 (p95 10.00) | 6.73 (p95 10.80) | n/a | n/a | PASS | 37% / 63% |
| `memory belt` | `battle_1` | 7.52 (p95 11.62) | 7.16 (p95 10.84) | n/a | n/a | PASS | (same run) |
| `memory belt` | `battle_2` | 7.66 (p95 11.37) | 6.35 (p95 8.57) | n/a | n/a | PASS | (same run) |
| `memory planet_ice` | `map` | 5.23 (p95 8.16) | 5.53 (p95 9.04) | n/a | n/a | PASS | 53% / 54% |
| `memory planet_ice` | `battle_1` | 7.84 (p95 11.94) | 8.55 (p95 11.34) | n/a | n/a | PASS | (same run) |
| `memory planet_ice` | `battle_2` | 9.16 (p95 12.58) | 11.29 (p95 15.80) | n/a | n/a | PASS | (same run) |

- **GPU cost:** Flat across every row (`-0.07` to `+0.01 ms` GPU median delta; `planet_ice` warm is `3.68 ms` head vs `3.68 ms` control).
- **`lanes.txt`:** `4` Codex processes were running before every single one of the `24` timed steps (`02:09:26` to `02:39:21`), with CPU load `17%` to `69%` (mean `39.3%` control, `39.2%` head). All `24` steps ran `gpu=solo` via the watchdog and exited `0`.
- **Warm cache hits and logs:** `0` rebakes across all `10/10` warm perf runs (`rebakes_warm.txt` empty), `unsaved at exit: 0` on all `20/20` perf runs, `0` errors in all `20` perf logs, and identical pre-existing `200` `Parameter "material" is null` lines in all `4` memory logs.

**Anything new (aliasing, shimmer, blown highlights):**

- **FIX FIRST - 2x2 pixel quad aliasing and temporal shimmer on `BAKE5` (`perf_planet_ice` and `memory_planet_ice_battle_1/2`, `crop_2.png` and `crop_3.png`):**
  - Measuring adjacent pixel luminance steps inside 2x2 quads (intra-quad `(2k, 2k+1)`) vs across quad boundaries (inter-quad `(2k+1, 2k+2)`):
    - `Grey ice backdrop (SPHERE)` `memory_belt_battle_1.png` `(60..380, 300..600)`: `head` X `inter/intra = 1.001x` (`2.130 / 2.128`), Y `0.976x` (`2.336 / 2.394`) -> **zero quad stepping**.
    - `BAKE5` `perf_planet_ice/warm/frame_0.png` left-terminator `(1560..1820, 760..1020)`: `control` X `1.410x` (`1.366 / 0.969`) -> `head` X **`4.764x`** (`8.127 / 1.706`), Y `1.213x`.
    - `BAKE5` `memory_planet_ice_battle_1.png` left-terminator `(1560..1820, 760..1020)`: `control` X `1.438x` -> `head` X **`5.387x`** (`7.236 / 1.343`).
    - `BAKE5` `perf_planet_ice/warm/frame_0.png` top-mid `(1800..2100, 420..640)`: `head` X `2.397x`, Y **`2.928x`** (`6.417 / 2.192`).
    - `BAKE5` `perf_planet_ice/warm/frame_0.png` lit-center `(1900..2200, 800..1060)`: `head` X **`2.786x`** (`2.673 / 0.960`), Y `1.744x`.
  - **Temporal shimmer (`frame_0 -> frame_1 -> frame_2` on `perf_planet_ice/warm/`):** On `BAKE5` core `(1560..2260, 500..1188)`, inter-frame MAD rose from `0.949 / 0.959` (`control`) to `2.669 / 2.715` (`head`); on the left-terminator patch `(1560..1820, 760..1020)`, inter-frame MAD jumped `4.77x` (`0.792 / 0.830` control -> `3.775 / 3.780` head), and the frame-difference image `|frame_1 - frame_0|` itself exhibits **`2.939x` X quad-stepping** (`4.324 / 1.471`, vs `1.182x` on control), confirming the 2x2 derivative blocks visibly pop across quad boundaries as the camera moves. (Note: `R01` `3.797x` and `BAKE3` `3.138x` share `dFdx/dFdy` too, but busy dark rock/ash noise masks it there; on bright, clean glacial ice with sharp circular black crater shadows directly under the player's fleet, the 2x2 Lego staircase stands out immediately at 1:1 4K and 2x crops.)
- **No blown highlights (PASS):**
  - Grey ice backdrop interior `(0..540, 235..660)`: `>=250` rate `0.000%` head vs `0.000%` control (`max = 195 / 195`, `p99 = 164 / 164`).
  - `BAKE5` core `memory_planet_ice_battle_1.png` `(1560..2260, 500..1188)`: `>=250` rate `0.000%` head vs `0.000%` control (`max = 251 / 251`, `p99 = 162` vs `164`). `perf_planet_ice/warm/frame_0.png` core: `0.001%` vs `0.000%` (single-digit specular pixels on foreground asteroids, `p99 = 213 / 213`).
  - Both `kind == 5` ice moons: `0.000%` `>=250` (`perf_belt` `max = 150 / 150`, `p99 = 128 / 128`).

### 6. One-time first-load cost (`first_load_3458.txt`, Board / Artoo on PR 3461)

**Status: ACCEPTABLE.**

Because `world_bake.gd:cache_key()` (`godot/world/world_bake.gd:140-145`) hashes the full `bake_code()` string, merging a `world_planet.gd` bake-shader change invalidates the disk cache for every procedural world once on its first load after the update. Per `first_load_3458.txt` (seconds):

| Row | Head cold load | Head warm load | Head one-time extra | Control cold load | Control warm load | Control one-time extra | Head bakes (n / sum / span) | Control bakes (n / sum / span) | Head vs Control cold |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- | --- | ---: |
| `belt` | 47.64 s | 38.75 s | +8.89 s | 42.92 s | 45.46 s | -2.54 s | 7 / 7.45 s / 2.59 s | 7 / 7.22 s / 2.51 s | +4.71 s |
| `planet_ice` | 38.83 s | 38.28 s | +0.55 s | 42.43 s | 42.81 s | -0.37 s | 6 / 10.05 s / 3.77 s | 6 / 9.68 s / 3.62 s | -3.61 s |
| `planet_rocky` | 51.03 s | 46.60 s | +4.43 s | 46.34 s | 42.61 s | +3.74 s | 5 / 14.42 s / 2.43 s | 5 / 13.79 s / 2.20 s | +4.69 s |
| `planet_terran` | 40.78 s | 40.08 s | +0.70 s | 45.28 s | 38.98 s | +6.30 s | 6 / 12.68 s / 4.66 s | 6 / 13.13 s / 4.96 s | -4.50 s |
| `planet_volcanic` | 38.17 s | 42.82 s | -4.65 s | 38.87 s | 38.18 s | +0.69 s | 6 / 9.71 s / 3.59 s | 6 / 8.62 s / 3.51 s | -0.70 s |
| **Total (5 rows, 10 distinct textures)** | **216.45 s** | **206.53 s** | **+9.92 s** | **215.84 s** | **208.04 s** | **+7.82 s** | **30 / 54.31 s / 17.05 s** | **30 / 52.44 s / 16.80 s** | **+0.61 s** |

- **One-time extra seconds:** Across all 5 distinct worlds (`10` distinct world textures), total `cold - warm` load extra is **`9.92 s`** on head (`7.82 s` on control; noise-bounded because bakes run concurrently on the worker thread during asset load). The direct wall-clock worker bake span across all 5 rows is **`17.05 s`** on head vs `16.80 s` on control (`+0.25 s` total difference, `2.43-4.66 s` per world). On `planet_ice` specifically, head cold load was `38.83 s` vs `38.28 s` warm (`+0.55 s` one-time extra, `3.77 s` worker bake span vs `3.62 s` control, `+0.15 s` for the new `3x3x3` two-scale `craters_ice()`).
- **Acceptable?** **Yes.** Paying `~2.4-4.7 s` of background worker bake span once per distinct world on first visit after an art update (and `0` rebakes on every subsequent load) is well within normal update cost, and the new `craters_ice()` shader itself adds only `+0.15 s` on `planet_ice` (`+0.25 s` across all 5 rows). Fixing `BOARD_SURFACE` for `BAKE5` before this PR merges will not trigger any extra cache invalidation because `BOARD_SURFACE` is not hashed in `cache_key()`.

---

## Likely Cause for Each Problem (File and Function)

1. **`BAKE5` 2x2 pixel quad stair-stepping and temporal shimmer on steep crater walls (FIX FIRST):**
   - **File and function:** `godot/world/world_planet.gd`, `BOARD_SURFACE` shader `fragment()` (lines `556-565`).
   - **Cause:** `vec3 grad = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);` evaluates coarse hardware 2x2 pixel-quad derivatives of `h`. All 4 pixels in each 2x2 quad share the same `dFdx(h)` / `dFdy(h)` slope, producing `4.76x-5.39x` horizontal and `2.93x` vertical quad-boundary jumps wherever `craters_ice()` creates steep dark crater walls against bright smooth ice, and `2.94x` quad-popping shimmer during camera motion.
   - **Recommended fix for run 2:** Compute the `tex_h` relief slope per pixel using tangent-plane finite differences (sampling `bp_sample(tex_h, d_tx, lod).r` and `bp_sample(tex_h, d_ty, lod).r` along orthonormal object-space tangents at 1-texel step `1.0 / map_scale`, matching `SPHERE` `world_planet.gd:970-989`, or symmetric central differences), gated to `look_kind == 3` (`BAKE5` ice in `BOARD_LOOKS`) via a uniform (e.g., `smooth_bump = 1.0`) so `BAKE2` terran and `BAKE3` volcanic remain 100% pixel-identical to `main`. Keep `craters_ice()` in `BAKE_BODY` as-is (its baked 4K/2K height maps and `SPHERE` rendering are already clean).

---

## What Is Good

- **`SPHERE` icy bodies look photographic:** The grey ice backdrop planet (`memory_belt_battle_1/2`, `crop_1.png`) and both `kind == 5` icy moons (`perf_belt`, `perf_planet_terran`, `crop_4.png`) completely eliminate the old flat soap-bubble look, delivering realistic multi-scale bowls with bright sunlit rims, deep shadowed night-side inner walls, subtle central peaks, and smooth anti-aliased rims (`1.001x` quad ratio).
- **Zero slash marks anywhere:** `craters_ice()`'s 3x3x3 cell search with unique sphere-projected owner cell completely removes every vertical, horizontal, and triangular cell-clipping slash on both rendered shots and full-sphere raw baked relief maps.
- **Ice recipe faithfully preserved:** Glacial pale blue-grey colours (`<= 0.12/255` raw albedo mean shift), wide older-ice bands, blue-grey chaos blocks, and the glossy `ocean` sheen mask (`0` diff bit-for-bit) are untouched.
- **Zero collateral drift on other bodies:** Every non-ice bake PNG (sky, gas giant, all `kind == 4` rocky moons) is bit-for-bit `0.0 / 0` identical to control, and `P1 Galaxy` renders `0.0000 / 0` identical.
- **Clean performance and cache receipt:** `16/16` head rows well inside the `12.5 ms` gate (`3.97-11.29 ms`), flat GPU median (`-0.07` to `+0.01 ms`), `0/10` warm rebakes, `0` unsaved bakes at exit, and negligible `+0.25 s` cold bake span overhead across all 5 rows.

---

## Ryan's bar

### All visuals

1. FAIL: While the `SPHERE` grey ice backdrop and `kind == 5` moons look realistic and cinematic, the centerpiece `BAKE5` ice board planet shows visible 2x2 pixel-block stair-stepping on shadowed crater walls and rims at native 4K (`4.76x-5.39x` quad ratio) and shimmers in motion (`2.94x` quad-stepped frame diff).
4. PASS: No hollow husks or broken ship meshes appear in any of the `50` 4K captures; ship rendering is unchanged from `main`.
5. PASS: No death/slice artifacts; captures are Round 1 start frames and this PR does not alter damage or death rendering.
7. PASS: Ice crater shading is driven by real baked height relief and normals rather than flat painted rings; the `SPHERE` backdrop and moons demonstrate clean one-model cohesion.
12. PASS: Board planet (`BAKE5` seed `4217`), backdrop planets, moons, and ship-to-hex scale read cleanly with no overlap or framing breakage.
14. FAIL: On close 2x inspection (`look_3458_dcbdf5e8_crop_3.png`), `BAKE5`'s `BOARD_SURFACE` `dFdx/dFdy` 2x2 pixel blocks break every small and medium crater wall into chunky pixel-art staircases.

### Ships

n/a

### Effects

n/a

### Sound and screens

n/a
