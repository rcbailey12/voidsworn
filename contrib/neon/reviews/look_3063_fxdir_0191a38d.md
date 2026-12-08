RULEBOOK 6.9a check: PASS (zero new code-drawn visible shapes in PR #3085; the Board accepted the scoped `godot/world/nebula_wake.gd` `_field` ShaderMaterial exclusion for the offscreen 128x128 wake lookup texture read by existing nebula shaders, and both `fx_gas_batch.gd` and `fx_flipbook_batch.gd` draw from authored `DAMAGE_PLUME` and weapon flipbook atlases).

# Neon Look Review: Issue #3063 Effects Director, Batched Gas/Flipbooks, and Blast Shadows (PR #3085 `0191a38d`)

Verdict: FIX FIRST
Model: gemini-4-neon

Commit reviewed: PR #3085 (`neon/issue-3063` / `claude/project-thread-vz867j`) at `0191a38d016dd3035301572673987c9ad5928e6e` vs control `main` `3187a41df069dc11cf540a0f51f620c26981621e`.
Relay evidence: `rcbailey12/voidsworn-relay-2`, branch `pc-out-3063fxdir` at `8f9e65612dc43d7a33c0dcc3ed3ef7602ac65963`, folder `fxdir_20261208_2007_0191a38d` (`README_pc.md`: `queue failed: False; done.txt: PASS; summary.md: True (INCOMPLETE: False); pictures 20`; `summary.md`: `Verdict: COMPLETE`, same installed fleet across sides, 0 late shaders, 0 script errors).
Sides compared: `head` (director on, blast shadows on), `head_off` (`VS_FX_DIRECTOR=off`), `head_noshadow` (`VS_FX_BLAST_SHADOWS=off`), and `control` (`main` `3187a41d`).

## Note for Ryan

The key battle shots stay untouched and crisp, and there are no new code-drawn shapes, so the director itself is safe visually. However, blast shadows are not ready yet: the death test pictures missed the flash window so no shadow was actually photographed, and in the 20-ship timing test blast shadows triggered during ordinary torpedo fire and more than doubled worst-case frame hitches.

## Comparison Crops (Native 1:1, under 720 px tall)

- ![Crop 1: Key shot parity at cam 26 (V16_37 on I15_11: battery, lance, shield break; control vs head)](look_3063_fxdir_crop_1.png)
- ![Crop 2: Missed core-flash and blast-shadow window on fx3063_death__c26 (I15_11; control vs head)](look_3063_fxdir_crop_2.png)
- ![Crop 3: 20-ship scene_base.png 1:1 enemy-fleet crop across control, head, head_off, and head_noshadow](look_3063_fxdir_crop_3.png)

## Detailed Checks (1) to (6)

### (1) Key shot never thinned at cams 170 and 26: PASS

All 8 `look_bench` strips (`V16_37` Vigil attacking `I15_11` Prism on `frontier`, `head` vs `control`, native `384x216` rendered cells in `y = 0..215`, excluding the provenance footer in `y >= 235`) match `control` pixel-for-pixel within 1 LSB, proving zero director thinning on the active attacker, target, or line of fire:

| side comparison | camera | picture | rendered pixel box | mean diff | max diff | px > 0 | verdict |
|---|---|---|---|---|---|---|---|
| `head` vs `control` | `170` | `look/moments/fx3063_battery_hull__c170.png` (3 cells) | `(0..1151, 0..215)` | `0.000000` | `0` | `0` | PASS |
| `head` vs `control` | `26` | `look/moments/fx3063_battery_hull__c26.png` (3 cells) | `(0..1151, 0..215)` | `0.000003` | `1` | `2` | PASS |
| `head` vs `control` | `170` | `look/moments/fx3063_lance_hull__c170.png` (2 cells) | `(0..767, 0..215)` | `0.000042` | `1` | `21` | PASS |
| `head` vs `control` | `26` | `look/moments/fx3063_lance_hull__c26.png` (2 cells) | `(0..767, 0..215)` | `0.000004` | `1` | `2` | PASS |
| `head` vs `control` | `170` | `look/moments/fx3063_shield_break__c170.png` (2 cells) | `(0..767, 0..215)` | `0.000000` | `0` | `0` | PASS |
| `head` vs `control` | `26` | `look/moments/fx3063_shield_break__c26.png` (2 cells) | `(0..767, 0..215)` | `0.000000` | `0` | `0` | PASS |
| `head` vs `control` | `170` | `look/moments/fx3063_death__c170.png` (4 cells) | `(0..1535, 0..215)` | `0.000000` | `0` | `0` | PASS (key) |
| `head` vs `control` | `26` | `look/moments/fx3063_death__c26.png` (4 cells) | `(0..1535, 0..215)` | `0.000001` | `1` | `1` | PASS (key) |

Visual check at native size (`look_3063_fxdir_crop_1.png`): `I15_11` battery sparks and gas plume `(115..275, 20..195)` in cell 1, lance contact glow and vapor `(120..255, 25..165)` in cell 1, and iridescent Glasswright shield-break bevels `(40..330, 15..205)` in cell 1 are completely preserved on `head`.

### (2) No visible popping or missing effects where the director thins background ships: PASS (single-frame capture caveat)

- **Side, camera, picture, pixel boxes:** `head/gate/scene_base.png` vs `head_off/gate/scene_base.png` and `control/gate/scene_base.png` (`engagement` battle camera, `1920x1080`, 20 ships). Player fleet region `(220..840, 350..710)`, mid-battle region `(780..1400, 320..660)`, enemy fleet region `(1190..1690, 335..645)` (shown at 1:1 in `look_3063_fxdir_crop_3.png`).
- **Numbers:** In `scene_gate.json` `particle_storage` (`base` across 3 sessions), the director thinned sparks (`stk` emitted) from `1136 / 957 / 1577` (`head_off`) to `760 / 706 / 974` (`head`, `-33% / -26% / -38%`) and heat distortion (`dst` emitted) from `47 / 846 / 831` (`head_off`) to `39 / 156 / 128` (`head`, `-82% / -85%` in sessions 2 and 3).
- **Visual and code read:** In `head/gate/scene_base.png`, background ships across both fleets keep normal weapon muzzle flashes `(460..580, 500..530)`, projectiles and trails `(860..1450, 420..660)`, spinal beam fire `(430..1330, 365..390)`, and hull plumes with no dead or stripped background ships. In code (`godot/fx/fx_director.gd` `keep()`, `thin_at()`, `light_k()`, `godot/fx/fx.gd` `spark()` and `_update_lights()`), thinning is birth-only using deterministic error-diffusion (`_acc`) with eased pressure (`EASE_S = 0.5 s`), so live effects never pop out mid-flight.
- **Evidence caveat:** `scene_base.png` is one unsynchronized wall-clock still per side (`base[0]` ended at `12.96 s` on `head`, `13.65 s` on `head_off`, `13.26 s` on `control`), so temporal popping cannot be inspected directly in a motion strip; running `scene_gate.gd --still` (deterministic clock) on a follow-up check would close that gap.

### (3) Blast shadows read as real shadows from the one or two biggest blasts, with no flicker: FAIL (FIX FIRST)

Three concrete defects block sign-off on blast shadows (R555):

1. **Zero visual capture of any blast shadow in the entire 20-picture packet:**
   - **Side, camera, picture, pixel box:** `head/look/moments/fx3063_death__c170.png` `(0..1535, 0..215)` and `head/look/moments/fx3063_death__c26.png` `(0..1535, 0..215)` vs `control` (`look_3063_fxdir_crop_2.png`), plus `head/gate/scene_base.png` (`1920x1080`).
   - **Numbers:** `head` vs `control` image diff is `mean 0.000000, max 0` at cam 170 and `mean 0.000001, max 1/255` at cam 26. Zero cells show the core flash or any shadow change. `scene_gate` saves no `deaths` still and no shadowed-frame still.
   - **Likely cause (file and function):** `godot/bench/look_moments_3063.json` row `fx3063_death` samples `["event", 0.0]`, `["split", -0.03]` (`t = 1.35 s`), `["split", 0.15]` (`t = 1.533 s`), and `["split", 1.0]` (`t = 2.383 s`). In `godot/fx/fx_death.gd` `DeathTimeline._init` (line 106) and death scheduling (line 6674), a non-Sunward cruiser (`I15_11` Glasswright Prism) has `core_delay = 0.28 s` after `split` (`t = 1.66 s`), and `_core_flash_inner` (`godot/fx/fx_death.gd:7062, 7143`) spawns the `CORE_LIGHT_REACH["cruiser"] = 35.0` shadow light for only `0.20..0.22 s` (`t = 1.66..1.88 s`). Cell 2 (`split + 0.15 s`) is `0.13 s` before the core flash begins, and cell 3 (`split + 1.0 s`) is `0.50 s` after it ends. Fix the capture window to include `split + 0.30 s` (and/or capture a shadowed death frame in a multi-ship scene with neighbouring hulls/rocks so cast shadows and flicker stability can be verified visually).

2. **Blast shadows trigger on ordinary weapon hits during no-death `base` and `res_2160` runs:**
   - **Side, mode, numbers:** `head/gate/scene_gate.json` records `478` shadow frames in `base` (`65 / 294 / 119` across 3 sessions of 720 frames, `22.1%` of all frames, `shadows_p99 = 1 / 2 / 2`) and `476` shadow frames in `res_2160` (`82 / 267 / 127`, `22.0%` of frames, `shadows_p99 = 2 / 2 / 2`), even though neither mode has any ship deaths (`deaths` had `594` shadow frames: `149 / 254 / 191`).
   - **Likely cause (file and function):** `godot/fx/fx_director.gd` `shadow_score()` (lines 320-326) qualifies any decaying light (`shape 0` or `3`) with `reach >= SHADOW_MIN_REACH (20.0)` and `peak * reach >= SHADOW_MIN_SCORE (150.0)`. Although its comment says `(death cores, novas), never a hit`, `godot/fx/fx_weapons.gd` (lines 120, 3808, 4273) passes `peak = HULL_LIGHT (7.9)` and `reach = TORP_LIGHT_REACH (36.0)` on torpedo/ordnance hits (`score = 284.4 >= 150.0`), and `godot/bench/scene_gate.gd` `LOOKS` (lines 82, 84, 86) fires torpedoes and startorps throughout `base` and `res_2160`. Raise the threshold or add an explicit `blast_shadow` flag on `fx.light()` so only true death cores and novas (not ordinary torpedo hits) claim cube-shadow slots.

3. **Blast shadows ignore the 12.5 ms frame gate and stay on at 2 slots while real frame time is 18.74 to 20.90 ms:**
   - **Side, mode, numbers:** `head` median `frame_ms` is `18.74 ms` (`base`), `20.90 ms` (`deaths`), and `19.32 ms` (`res_2160`), with `frame_p99` spiking to `82.89 / 129.21 / 88.60 ms`, yet `head` still granted up to `2` simultaneous shadow slots (`shadows_p99 = 2`) across `476..594` frames per mode.
   - **Likely cause (file and function):** `godot/fx/fx_director.gd` `_measure()` (lines 212-222) sets `frame_ms` from `maxf(viewport_get_measured_render_time_cpu(rid), viewport_get_measured_render_time_gpu(rid))` (`3.1..5.5 ms` on RTX 5080) and ignores actual wall-clock frame delta (`real_delta * 1000.0`, already passed into `fx_director.step(fx, real)` on line 152) and `Performance.TIME_PROCESS` (`38..88 ms`). Because `director.frame_ms` stays under `SHADOW_ROOM_MS (10.0 ms)`, `shadow_slots()` (lines 296-301) always returns `SHADOW_MAX (2)` and `strain` stays `0.0` even when real frames blow past `FRAME_GATE_MS (12.5 ms)`.

### (4) Batched flipbooks and gas match unbatched control (atlas, tint, timing): PASS (with visual caveat)

- **Side, camera, picture, pixel box:** `head/gate/scene_base.png` vs `control/gate/scene_base.png` and `head_off/gate/scene_base.png` (`engagement`, `1920x1080`), regions `(220..840, 350..710)`, `(780..1400, 320..660)`, `(1190..1690, 335..645)` (`look_3063_fxdir_crop_3.png`).
- **Visual and code check:** Background muzzle/impact flipbooks, plasma/battery plumes, and nebula clouds around moving ships show consistent warm/cool weapon tints, soft feathered edges, and natural nebula density with zero clipping squares, inverted tints, frozen frames, or wake-box seams. Code audit of `godot/fx/fx_gas_batch.gd` (`batched_code`, `emit`), `godot/fx/fx_flipbook_batch.gd` (`batched_code`, `emit`), `godot/fx/fx_instance_shader.gd` (`make`), and `godot/world/nebula_wake.gd` (`field_shader`, `glsl`) confirms exact uniform-to-instance mapping against `fx_shaders.gd` `DAMAGE_PLUME` and `fx_weapons.gd` `_weapon_shader` (backed by PR #3085's lavapipe parity check: max diff `0` for flipbooks, `1/255` for gas).
- **Caveat:** Because `look_moments_3063.json` only captures the key shot (which intentionally stays unbatched) and `scene_base.png` is unsynchronized in wall-clock time across sides, exact side-by-side frame parity of batched background gas and flipbooks on RTX 5080 is verified by code + single-frame visual inspection rather than a synchronized pair.

### (5) `scene_gate` timing numbers in `summary.md`: FAIL (FIX FIRST)

Medians across 3 solo-GPU sessions per mode (`summary.md` and `*/gate/scene_gate.json`, 20 ships, RTX 5080, 0 late shaders on all arms):

| side | mode | GPU med (p99) ms | render CPU med ms | `proc` med (p99) ms | frame med ms | frame p99 ms | vis draws | shadow draws p99 | shadow frames |
|---|---|---|---|---|---|---|---|---|---|
| `control` (`3187a41d`) | `base` | `3.05` (`3.94`) | `3.39` | `25.28` (`44.37`) | `17.52` | `30.28` | `606` | `231` | `0` |
| `head` (director + shadows) | `base` | `3.18` (`4.13`) | `3.26` | `44.69` (`162.17`) | `18.74` | `82.89` | `605` | `418` | `478` |
| `head_off` (`DIRECTOR=off`) | `base` | `3.17` (`3.99`) | `2.98` | `82.08` (`252.73`) | `19.79` | `137.94` | `634` | `231` | `0` |
| `head_noshadow` (`SHADOWS=off`) | `base` | `3.14` (`3.47`) | `2.95` | `28.82` (`82.64`) | `19.26` | `37.03` | `601` | `231` | `0` |
| `control` (`3187a41d`) | `deaths` | `3.19` (`4.10`) | `3.62` | `38.98` (`62.71`) | `19.44` | `55.19` | `648` | `339` | `0` |
| `head` (director + shadows) | `deaths` | `3.28` (`4.29`) | `3.46` | `66.30` (`270.07`) | `20.90` | `129.21` | `648` | `581` | `594` |
| `head_off` (`DIRECTOR=off`) | `deaths` | `3.22` (`4.04`) | `3.29` | `70.75` (`413.76`) | `18.89` | `154.26` | `665` | `338` | `0` |
| `head_noshadow` (`SHADOWS=off`) | `deaths` | `3.14` (`3.53`) | `3.16` | `37.30` (`82.45`) | `18.89` | `60.18` | `644` | `341` | `0` |
| `control` (`3187a41d`) | `res_2160` (4K) | `5.22` (`6.07`) | `3.27` | `24.20` (`42.81`) | `16.13` | `26.63` | `640` | `231` | `0` |
| `head` (director + shadows) | `res_2160` (4K) | `5.31` (`6.29`) | `3.22` | `51.01` (`218.60`) | `19.32` | `88.60` | `643` | `431` | `476` |
| `head_off` (`DIRECTOR=off`) | `res_2160` (4K) | `5.34` (`7.13`) | `3.10` | `60.39` (`278.69`) | `19.97` | `207.39` | `627` | `231` | `0` |
| `head_noshadow` (`SHADOWS=off`) | `res_2160` (4K) | `5.10` (`6.02`) | `2.80` | `41.56` (`150.90`) | `17.37` | `56.01` | `643` | `231` | `0` |

Key findings from the timing numbers:

- **`head` vs `control` (net regression on every mode):** `head` is slower than `control` on GPU median (`+0.13 / +0.09 / +0.09 ms`), frame median (`+1.22 / +1.46 / +3.19 ms`), and severely worse on frame p99 (`+52.61 ms` / `2.74x` in `base`, `+74.02 ms` / `2.34x` in `deaths`, `+61.97 ms` / `3.33x` in `res_2160`), with visible draw calls essentially flat (`606 -> 605`, `648 -> 648`, `640 -> 643`).
- **Director saving (`head` vs `head_off`):** Relative to `head_off`, `head` saves `1.05 ms` frame median and `55.05 ms` frame p99 in `base` (`-29` visible draws), costs `+2.01 ms` frame median while saving `25.05 ms` p99 in `deaths` (`-17` visible draws), and saves `0.65 ms` frame median and `118.79 ms` p99 in `res_2160` (`+16` visible draws). Without shadows (`head_noshadow` vs `control`), the director + wake field do improve render-thread CPU (`-0.44 / -0.46 / -0.47 ms`) and GPU p99 (`-0.47 / -0.57 / -0.05 ms`), proving the thinning/batching GPU-side work helps.
- **Blast shadow cost (`head` vs `head_noshadow`):** Blast shadows add `+0.36 / +0.37 / +0.30 ms` GPU median on shadowed frames (`3.51` vs `3.15`, `3.57` vs `3.20`, `5.57` vs `5.27 ms`), `+0.66 / +0.76 / +0.27 ms` GPU p99, `+40 MB` texture VRAM (`2392` vs `2352 MB`), `+187` to `+383` shadow draw calls at p99 (`dc_sh_p99` up to `542 / 724 / 538` across sessions), and a severe **`+45.86 ms` (`base`, `2.24x`), `+69.03 ms` (`deaths`, `2.15x`), and `+32.59 ms` (`res_2160`, `1.58x`) frame p99 regression**.
- **Unexplained `head_off` and `proc` p99 spikes vs `control`:** Even with `VS_FX_DIRECTOR=off` and `0` shadow frames, `head_off` hit `frame_p99 = 137.94 / 154.26 / 207.39 ms` (`res_2160[2]` `405.62 ms`, `proc_p99 = 712.02 ms`) vs `control` `30.28 / 55.19 / 26.63 ms`, and `head_noshadow` still had `res_2160` `frame_p99 = 56.01 ms` (`2.10x` `control`). Two likely causes to check before re-running timing:
  1. Code still active under `VS_FX_DIRECTOR=off`: `godot/world/nebula_wake.gd` `_field()` / `apply()` (extra 256x128 HDR 2D viewport + `RenderingServer.material_set_param` per frame), `godot/fx/fx.gd` `setup()` / `step()` (`gas_batch.flush` scanning 512 slots every frame and `director.step` running even when `director.enabled == false`), and `godot/fx/fx.gd` `_update_lights()` toggling `l.shadow_enabled` and `SHADOW_CUBE` group membership dynamically on pooled `OmniLight3D`s.
  2. Host CPU/RAM contention during the `head_off` and `head_noshadow` windows (`head_off/gate.txt` lines 8-21 show host free RAM dropping to `3.50-5.77 GiB` before admit, and `head_noshadow` `base[0]` `build_ms` spiked to `130,565 ms` vs `52,000 ms` on `control`). Re-run `scene_gate` with `--trace` on `base` and `deaths` after fixing the blast-shadow gate and torpedo filter so we know whether the `proc` spikes are code or host noise.

### (6) Anything new (shimmer, aliasing, blown highlights, code-drawn shapes): PASS

- **Side, camera, picture, pixel boxes:** All 8 `head/look/moments/*.png` strips (`cams 170 and 26`) and `head/gate/scene_base.png`, `head_off/gate/scene_base.png`, `head_noshadow/gate/scene_base.png` (`1920x1080`).
- **Findings:** Zero new code-drawn visible shapes (RULEBOOK 6.9a PASS), zero new shimmer, aliasing, black boxes, sprite-edge seams, or nebula wake clipping borders. The bright white flare on the top-right enemy ship in `head/gate/scene_base.png` `(1295..1365, 355..410)` and `head_noshadow/gate/scene_base.png` `(1260..1345, 355..430)` is an existing spinal/lance hit flash caught mid-impact on those wall-clock frames, not a new highlight artifact.

## Ship Hull Check (Dec 8 06:20Z Board Rule)

- **Scope and reference images:** Issue #3063 and PR #3085 (`0191a38d`) are an effects-only PR with zero ship mesh, hull texture, or hardpoint edits (`### Ships` stays `n/a` under Ryan's bar). Neither issue #3063 nor PR #3085 names any ship reference images (only `neon_visual_moonshot_1206.md` sections 3, 5, 7, 8, 9 and `fx_graphics_overlap_map_1206.md`; no concept art, Ryan picks, or forged ship sheets), so no reference-to-capture ship table applies.
- **Cam 26 audit of the installed ship visible in this packet (`I15_11` Glasswright Prism):** All four `look_moments_3063.json` rows use `"focus": "target"`, framing `I15_11` at cam 26 (`V16_37` is the off-camera attacker). Checked on `head/look/moments/fx3063_death__c26.png` cell 0 (`384x216`, `t = 0.0`, undamaged hull; matches `control` `3187a41d` at `mean 0.000000, max 0`):
  - **Turret / gun mount base:** Central bridge mount `turret_0 (O1)` `(158..188, 96..118)` seats on the solid curved cross-spar bridge `(148..196, 98..126)` with no vent, grate, or louvre field under the mount (PASS).
  - **Bows and edges:** Port bow spire and collar `(64..104, 148..188)` and starboard bow spire and collar `(134..174, 176..215)` seat flush onto the tapered twin hulls with no stacked, overlapping, or jutting plate boxes (PASS).
  - **Armour plates and courses:** Port hull lattice ribs `(86..234, 38..162)`, starboard hull lattice ribs `(152..288, 52..196)`, forward bridge spar `(148..196, 98..126)`, and aft bridge spar `(200..244, 58..82)` run continuously and meet the bow collars and stern caps flush with no short-stopping or disjointed plate courses (PASS).

## Ryan's bar

### All visuals

1. PASS: Ships and battle scenes stay realistic and cinematic across all captured frames at cams 170, 26, and 20-ship engagement.
4. PASS: Hull exteriors and broken interiors stay solid with zero empty-husk regression (`I15_11` breakup matches control pixel-for-pixel).
5. FAIL: The `fx3063_death` capture missed `I15_11`'s core flash (`split + 0.28 s`), leaving zero visual proof of R555 blast shadows on major explosions, while `scene_gate` triggers blast shadows on ordinary torpedo hits (`478` frames in `base`) and more than doubles frame p99 hitches.
7. PASS: One-model rule holds cleanly with zero painted-on or overlay fake shapes introduced.
12. PASS: Ship, weapon, plume, and debris scales match hex and hull proportions across all captured cameras.
14. PASS: At cam 26 close-up, key shot effects on `I15_11` (battery, lance, shield break, breakup) preserve full authored detail with zero director thinning (`max diff <= 1/255`).

### Ships

n/a

### Effects

2. PASS: RULEBOOK 6.9a clean; zero new code-drawn visible shapes (Board accepted the `nebula_wake.gd` `_field` offscreen data texture exclusion, and batched gas/flipbooks reuse authored atlases).
3. PASS: Damage, hit, and death effects keep authored flipbooks, plumes, and fragments with zero added straight-line sparks.
6. FAIL: Blast shadows (R555) are visually unproven (missed core flash window in `fx3063_death` and zero death/shadow stills in `scene_gate`), fire on ordinary torpedo hits in no-death runs (`478` frames in `base`), and add `+33` to `+69 ms` frame p99 stutter (`82.89 / 129.21 / 88.60 ms` vs control `30.28 / 55.19 / 26.63 ms`) because `fx_director.gd:_measure()` ignores wall-clock frame time past the 12.5 ms gate.

### Sound and screens

n/a
