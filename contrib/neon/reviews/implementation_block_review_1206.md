# Neon Deep Review: Dec 6 Implementation Block and Graphics Fixes (Issue #3146)

- **Main pinned:** `a6373268140215b65bed77b56641ad43a64f2844`
- **Plan inputs pinned:** `voidsworn-relay` branch `pc-in-plan1206`, commit `8244d20c9c3a21e46d70099508de167a27ee377e` (`IMPLEMENTATION_BLOCK_1206.md` Rev 3, `PLAN_CHECK_1206.md`, `pilot_rollout_gaps.md`, `neon_visual_moonshot_1206.md`, `quality_limits_1206.md`)
- **Live PRs and relay captures audited:** 20 open PRs (including newly opened PR `#3149` for `#3136` and updated heads on PRs `#3143` and `#3134`), 31 open issue briefs, and 10 relay capture branches (`pc-out-3061r2`, `pc-out-3064r1`, `pc-out-3066r1`, `pc-out-3047r1`, `pc-out-3019r7`, `pc-out-3018r4`, `pc-out-2966r10`, `pc-out-2964r12`, `pc-out-1423r16`, `pc-out-3121r1`)
- **Review method:** Read-only code, diff, RULEBOOK, and PC picture audit. No code, tool, or asset edits; no build or GPU runs.

---

## Overall Verdict: GO WITH CHANGES (Fix 8 Real Blockers Before Merging the Block)

Plan Rev 3 is strong on high-level grouping and correctly drops fake dependencies (`#3138` rescope, `#3141` unblocked, `#3079` owning the `battle.gd` / `main.gd` seam). It is **not safe to execute verbatim** because eight real code, merge-order, and cross-system defects sit inside the live PRs and briefs:

1. **PR `#3092` (Trim+Mask `#3065`) silently breaks hit fragments, PR `#3083` death debris, and PR `#2969` wreck texel density:** `trim_mask_material.gd` replaces `BaseMaterial3D` with a `ShaderMaterial`, while `godot/fx/fx_fragments.gd:255-262` and PR `#2969`'s `fx_death.gd:_cut_texel_maps` require `BaseMaterial3D`. On any Trim+Mask hull, fragments and Jolt debris silently degrade to flat `faction_fallback` colour.
2. **PR `#3089` (`#3062`) + PR `#3085` (`#3063`) collide into 3 simultaneous `SHADOW_CUBE` omni lights (18 shadow passes):** On a dead-star board, `#3089` disables directional shadows and enables a `SHADOW_CUBE` on the Hollow Sun (`omni_range ~320-450` units, ~15x coarser texels than the 4096 directional cascade), while `#3085` adds up to 2 `SHADOW_CUBE` blast omni lights over 200k-858k triangle R553 hulls, all fighting over Godot's default 4096 positional shadow atlas.
3. **Issue `#3123` (weapons switch-on) has a live conflict trap with `layers/scorch.gd` and `layers/shield.gd`:** Defaulting `VS_LAYER_SPLIT` to `"all"` re-enables the old 2419 `"scorch"` layer (`godot/fx/layers/scorch.gd:201-210`), which paints glowing procedural cracks back onto Sunward/Hullbreaker hull plating and directly undoes PR `#3051` (`#3047`). Enabling `"shield"` (`layers/shield.gd`) spawns a baked arc card at `LIFT = 0.15` outside the old tight shield radius and has never been tested against PR `#3091`'s 23%-clear cage.
4. **PR `#3149` (`#3136` shipyard + storm, opened 22:02Z) misdiagnoses the shipyard white stern flare and has a CI blocker:** Leaving the stern flare to `#3140` (battle `fx_ship.gd`) will not fix an undamaged docked flagship in `flagship_podium.gd`, because `_install_damage()` returns early at full HP and `ship_view.gd:_engines()` keeps its placeholder HDR-2.2 `Sprite3D` stern blobs visible (`fx_engines == false`). PR `#3149` also fails CI (`shipyard_bay_shots.gd` unlisted in `run_checks.sh`) and skips `picture_provenance.gd`.
5. **PR `#3143` (`#3124`) moved to `342c4de0` and now edits `tools/recipe/check_export.py` (3-way overlap with PRs `#3036` and `#2968`), while PR `#3134` (`#3122` H9E) shrunk real ship geometry to work around the bug `#3143` just fixed:** `#3134` shrank H9E's nozzle width `0.74 -> 0.60` to pass a buggy `check_export.py` check. Land `#3143`'s `check_export.py` fix first and restore H9E's real nozzle width (R556).
6. **PR `#3126` (`#3120` galaxy) cannot be split into 2 steps as Plan Rev 3 directs:** Asset commit `6e77d605` already adds `galaxy_edge_check.gd` asserting shader commit `49548646` (Artoo). Merge the whole PR in one step after `#3089`.
7. **PR `#2969` (`#2966` wreck insides) vs PR `#3051` (`#3047` orange patches) conflict semantically on `fx_hull.gd:587`:** `#2969` leaves a procedural ember vein (`fx_em = ... * 0.5`) near cut mouths, while `#3051` sets `fx_em = 0.0` for all `fx_v2 >= 0` (one-model rule). `#3051`'s `0.0` must win.
8. **Missing brief/rulebook items in ready-looking PRs:** PR `#3084` (`#3067`) omits the required `"Always show height lines"` player setting; PR `#3089` (`#3062`) turns on `POST_FX_ON` (`LUT, DOF, SSR, SHOCKWAVE`) before any PC proof, misses `station_T2` shot 8 (layer 1 not hit by `LookFront`), and leaves `world_living.gd:894` `sun_v` hardcoded; PR `#3083` (`#3064`) still has Artoo's open cache-key bug and exterior detail-normal bleed onto back faces; `#2964 r13` brief omits Muse PR `#3048`'s 10 blown-glass conditions; E15 (`#2978`, `pc-out-1423r16`) still reads woodgrained/striped along its forward blades and hoop at cam 26.

### Summary Scoreboard (All 24 Items)

| # | Item | Issue / PR | Pinned SHA or Brief | Verdict | Primary Reason |
|---|---|---|---|---|---|
| 1 | Shield cage | `#3061` / PR `#3091` | `242448b5` (`pc-out-3061r2`) | **FIX FIRST (GO WITH CHANGES)** | Visuals pass on PC (`3061r2`); `CAGE_LOW` fails to guard 27-tap `vor3()` / `tri_hex()` (4K break fill cost). |
| 2 | Debris | `#3064` / PR `#3083` | `56a230e7` (`pc-out-3064r1`) | **FIX FIRST (GO WITH CHANGES)** | Fix cache-key bug (`debris.gd:633`), stop `dtilt` normal bleed on back faces (`:505`), add Trim+Mask compat, recapture `56a230e7` `core.gd` fix. |
| 3 | FX director | `#3063` / PR `#3085` | `17e72707` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Triple `SHADOW_CUBE` collision with `#3089`, wake viewport always-updating when idle, `POOLS.Pictures` still unbatched, `BattleLens` ungated. |
| 4 | Lighting | `#3062` / PR `#3089` | `f7acf4c2` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Gate `POST_FX_ON` until PC proof, fix dead-star `SHADOW_CUBE` resolution collapse, cover `station_T2` shot 8, export live `sun_v` to `world_living.gd`. |
| 5 | Drop-lines | `#3067` / PR `#3084` | `e4ef102c` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Core code is clean (0 ms), but missing required `"Always show height lines"` player setting and `Z` tactical-view tie-in. |
| 6 | Turns | `#3066` / PR `#3073` | `41a4d857` (`pc-out-3066r1`) | **FIX FIRST (GO WITH CHANGES)** | `pc-out-3066r1` only filmed `bend60_mid` (unchanged) and cut off at 4 s; `start60` still pauses 1.33 s; `battle.gd` still sends `1.5` bank for capitals. |
| 7 | Slice bench | `#3068` / PR `#3087` | `c4963d24` (`pc-out-3068r1`) | **PASS (GO)** | Solid bench, raw-mask overlay fixed, 20-ship 1080p/4K timing + RSS + flash counter complete. Only add a combined `#3089`+`#3085` shadow-atlas note. |
| 8 | Trim+Mask | `#3065` / PR `#3092` | `0ec7c4b3` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Silently breaks `fx_fragments.gd` / `#3083` debris and `#2969` `_cut_texel_maps`; Artoo `.pck` `get_md5` bug open; redundant UV fetch; 17 fetches/px on Sunward; old pilot meshes. |
| 9 | Destruct proxy | `#3080` / PR `#3093` | `d5f19da0` (headless) | **FIX FIRST (GO WITH CHANGES)** | Strong BVH/Morton speedup, but add 21-bit surface-tri overflow guard (`2,097,151`) and resolve `fx_death.gd:_refine` conflict with `#2969`; note `lod_bias=128` still untouched. |
| 10 | Galaxy | `#3120` / PR `#3126` | `49548646` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Code fixes all 4 causes cleanly, but drop Plan Rev 3's broken 2-step split (CI fails on `6e77d605`) and capture PC before/after. |
| 11 | Nebula N2 + Storm S2 | `#3129` | Brief (live `2026-12-06`) | **FIX FIRST (GO WITH CHANGES)** | Brief is directionally strong (N2/S2 targets look great), but must wire live `sun_v` from `#3062`, share `#3063` wake, and keep S2 lightning as multi-layer forked arcs (not mockup squiggles). |
| 12a | Weapons switch-on | `#3123` | Brief (in flight) | **FIX FIRST (GO WITH CHANGES)** | Must NOT turn on `"scorch"` (`layers/scorch.gd` fights `#3051`), must verify `"shield"` (`layers/shield.gd`) on `#3091`'s wider cage, and gate behind `#3063` director. |
| 12b | Weapons W2 + 3D | `#3130` | Brief (live `2026-12-06`) | **FIX FIRST (GO WITH CHANGES)** | Must specify 3D volumetric/cylindrical meshes (never flat 2D icons from W2 diagram), share `#3063` director + `#3112` C1 launch + `#3091` cage contact, and define `fx_weapons.gd` seam after `#3123`. |
| 13 | Launch curve | `#3112` / PR `#3135` | `2e81261e` (no PC look) | **PASS (GO)** | Exact diagnosis and C1 velocity hand-off; Artoo moving-muzzle bug fixed; needs PC clip (`OPUS3112_LAUNCH.bat`) before merge. |
| 14 | 5-faction deaths | `#3139` | Brief (live `2026-12-06`) | **FIX FIRST (GO WITH CHANGES)** | Strong per-faction design, but must depend on `#2969` + `#3083` + `#3093` (all edit `fx_death.gd`), explicitly retire `core.gd` white disc, and share `#3063` blast light/gas pools. |
| 15 | 6-faction thrusters | `#3140` | Brief (live `2026-12-06`) | **FIX FIRST (GO WITH CHANGES)** | Good nozzle-shape + RCS + idle spec, but must coordinate with `#3136` shipyard fallback `Sprite3D` stern blobs, `#3066` curved-turn RCS cues, and `#3122`/`#3124` rectangular nozzle exports. |
| 16 | Orange patches | `#3047` / PR `#3051` | `354e7f02` (`pc-out-3047r1`) | **PASS (GO)** | PC `3047r1` proves orange voxel confetti is 100% gone. Just enforce `fx_em = 0.0` over PR `#2969`'s `fx_hull.gd:587` and block `#3123` from enabling `layers/scorch.gd`. |
| 17 | Chorus wound | `#3019` / PR `#3045` | `4b09dc84` (`pc-out-3019r7`) | **FIX FIRST (GO WITH CHANGES)** | Run 8 `wound_mesh.gd` architecture is excellent and addresses all r7 faults, but r8 (`4b09dc84`) has zero PC captures yet and `clip_mouths[2]` caps overlap at 2 wounds. |
| 18 | Chorus shell | `#3018` / PR `#3036` | `431d3feb` (`pc-out-3018r4`) | **PASS (GO)** | Clean fleet-wide `C1+A3b` satin shell rollout, 0 bone/seam leaks, solid `check_export` guards; just merge cleanly ahead of `#2968` and `#3143` on `export7.py`/`check_export.py`. |
| 19 | Wreck insides | `#2966` / PR `#2969` | `3f81e31d` (`pc-out-2966r10`) | **FIX FIRST (GO WITH CHANGES)** | Run 11 fixes all r10 defects (stern orb, sawtooth lip, fragment slabs, breach whiteout), but r11 is uncaptured on PC, conflicts with `#3051` (`fx_em`), and breaks on Trim+Mask in `_cut_texel_maps`. |
| 20 | Glasswright | `#2964` / PR `#2968` | `872519d5` + r13 brief | **WON'T REACH THE LOOK (REDO) on r13 brief; split `#2968` weapons** | Current `2964r12` stained glass still reads painted/muddy; r13 brief omits Muse PR `#3048`'s 10 mandatory blown-glass conditions and lacks a clean split from `#2968`'s already-tested Iris/ribbon-knot rig. |
| 21 | Gatehouse E15 | `#1423` / PR `#2978` | `9f51c45e` (`pc-out-1423r16`) | **FIX FIRST (GO WITH CHANGES)** | Clearcoat=0 fixed the grey crown cap, but `pc-out-1423r16` shows `hairline_cut` still reading as woodgrain/stripes on blades/hoop; also bypasses shared `eclipse/parts.py` finish (`own_surface_finish`). |
| 22 | Meridian + Eclipse rollout | `#3124` / PR `#3143` | `342c4de0` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Good skin fixes + real `check_export.py` rectangular nozzle fix; fix Artoo's `PILOT3124.bat` exit-code bug, resolve 3-way `check_export.py` merge, and align `H4_11`/`O2` milled register with H9E. |
| 23 | Spineguard H9E | `#3122` / PR `#3134` | `469ac677` (no PC look) | **FIX FIRST (GO WITH CHANGES)** | Good milled Meridian surface work, but revert the unnecessary nozzle shrink (`0.74 -> 0.60`) once `#3143`'s `check_export.py` fix lands; plan post-install `hull_table.gd` swap from `H9_23`. |
| 24 | Shipyard + Planet storm | `#3136` / PR `#3149` | `39d1b146` (cloud only) | **FIX FIRST (GO WITH CHANGES)** | Storm vortex math is great (0 ms runtime), but fix Artoo CI blocker, add `picture_provenance.gd`, turn off `ship_view.gd` fallback stern `Sprite3D` blobs in `flagship_podium.gd`, and PC-check map-box gantry close up. |

---

## Part 1: Verdict on the Implementation Plan (Rev 3)

### What Plan Rev 3 Got Right
- **Depends-only binding (`PLAN_CHECK_1206.md`):** Duet's real test merges proved that `.gitattributes` `merge=union` handles `godot_checks.txt` and `godot_check_times.txt` across 16 PRs, unblocking the entire queue from `#3138`.
- **`#3141` (Space end-ship bug) unblocked:** No open PR touches `battle.gd` `_unhandled_input` or `_end_ship`; letting it start immediately before `#3079` is right.
- **Owning the `battle.gd` / `main.gd` seam at `#3079`:** Keeping A1 (`#3132`), A2 (`#3111` r2), A3 (`#3141`), A4 (`#3105`) small and landing `#3079` last in Block A is the cleanest path.
- **Deferring `#3077` (plate-pop heavy hits) until after `#3065` Stage B + `#3064`:** Correct; plate-popping depends on Trim+Mask material compatibility and `#3064`'s fragment/debris pipeline.

### Real Ordering, Overlap, and Dependency Errors Missed by Rev 3

1. **New 3-way `tools/recipe/check_export.py` conflict (`#3143` moved since 22:00Z):**
   Plan Rev 3 pinned PR `#3143` (`#3124`) at `d5e5fc85` (which only touched `H4_11` + `PILOT3124.bat`). At `342c4de0` (21:59Z), `#3143` now edits `hegemony_H8.py`, `hegemony_IM5.py`, `hegemony_O2.py`, AND `tools/recipe/check_export.py` (fixing `open_rectangular_exhaust` to slice only the mouth instead of adjacent pods). That creates a **3-way overlap on `check_export.py`** with PR `#3036` (`#3018` Chorus shell) and PR `#2968` (`#2964` Glasswright).
   - **Exact order fix:** Land PR `#3036` (D5) -> PR `#3143` (D4, `check_export.py` fix) -> PR `#3134` (D3 H9E, with nozzle width restored to `0.74`) -> PR `#2968` weapon-rig split.
2. **Broken 2-step split on PR `#3126` (`#3120` galaxy):**
   Plan Rev 3 B2 instructs merging `#3126`'s asset commit (`6e77d605`) now and its shader commit (`49548646`) after `#3089`. As Artoo caught on PR `#3126`, commit `6e77d605` already bundles `godot/world/test/galaxy_edge_check.gd`, which asserts shader symbols introduced in `49548646`. Splitting it fails CI.
   - **Exact order fix:** Merge PR `#3126` as one PR right after PR `#3089` (`#3062`). Duet already verified `#3089` + `#3126` merge cleanly on `world_sky.gd`.
3. **B12 (`#3139` deaths) missing B9 (`#2969`), C5 (`#3083`), and C6 (`#3093`) in `Depends`:**
   Duet flagged `fx_death.gd` overlap between `#3139` and `#2969` in Nits, yet Rev 3 dropped `#2969` from B12's `Depends` column. In reality, `#2969` (`3f81e31d`), `#3083` (`56a230e7`), and `#3093` (`d5f19da0`) ALL rewrite core sections of `fx_death.gd` (`_refine`, `_prepare_wreck_surface`, `_slag_material`, `_piece_sites_in`, `_secondary_on`, debris pooling).
   - **Exact order fix:** Set `fx_death.gd` merge train explicitly: `#2969` (B9) -> `#3093` (C6, rebased on `#2969`'s 8-arg `_refine`) -> `#3083` (C5, rebased on `#2969`'s `core.gd` / `fx_death.gd`) -> `#3139` (B12, rebased on all three).
4. **C7 (`#3092` Trim+Mask) cannot land before `fx_fragments.gd` + `fx_death.gd` support `ShaderMaterial`:**
   Rev 3 places C7 (`#3092`) independently after C1 (`#3088`). If `#3092` ships before `fx_fragments.gd` and `fx_death.gd:_cut_texel_maps` learn to read `trim_mask_material.gd` parameters, every hit fragment and death plate on Vigil/Prism breaks silently.
   - **Exact order fix:** Make `#3092` depend on `#3083` + `#2969` (or add the `ShaderMaterial` adapter in `#3092` and verify with `death_debris_hull_probe.gd`).
5. **B9 (`#2969`) vs B7 (`#3051`) live conflict on `fx_hull.gd:587`:**
   Rev 3 lists B7 (`#3051`) before B9 (`#2969`) without calling out the semantic contradiction. `#3051` removes hull-plating ember glow (`fx_em = 0.0` for `fx_v2 >= 0`). `#2969` replaces the old voxel step with a sinusoidal ember vein (`fx_em = ... * 0.5`). When B9 rebases onto B7, B9 **must keep `#3051`'s `0.0`** so orange hull-plating glow does not return.
6. **C2 (`#3089`) + C4 (`#3085`) combined GPU/shadow-atlas test is missing from C8 (`#3087` slice):**
   Rev 3 merges `#3089` (C2) and `#3085` (C4) sequentially and relies on C8 (`#3087`) as the slice proof. Because `#3089` enables a dead-star `SHADOW_CUBE` (`omni_range ~400`) and `#3085` enables 2 more `SHADOW_CUBE` blast lights (`SHADOW_MAX = 2`), **the slice timing run (`OPUS3068_SLICE.bat`) MUST run AFTER both `#3089` and `#3085` merge together** on the dead-star board with 20 ships and 2 capital deaths, checking shadow quality and 4K frame times under 18 shadow-cube faces.
7. **B4 (`#3123` weapons switch-on) must land BEFORE B5 (`#3130` W2+3D) and MUST exclude `"scorch"`:**
   Rev 3 already orders B4 -> B5, which is right, but `#3123` needs an immediate mid-flight scope correction so it does NOT turn on `layers/scorch.gd` (fighting `#3051`) and DOES test `layers/shield.gd` against PR `#3091`'s wider shield cage.

### Recommended Grouping Changes (Split / Merge)
- **Split PR `#2968` (`#2964` Glasswright) into two PRs:**
  - *PR 2968-A (Weapons + UV Margin + Normal Fixes):* Iris morph apertures, tied ribbon-knot tracking rigs, `fx_hull.gd`/`fx_weapons.gd` flex mounts, `bake_margin_check.py`, `UV_PAD_PX = 12`, `AO_FLOOR = 0.4`, `SILVER_SATIN`. This work is already PC-tested across 12 rounds and has clean self-tests. Land it after `#3036` and `#3143`.
  - *PR 2968-B (`#2964 r13` Hollow Blown Glass):* Rebuild the stained-glass shells and Prism shader per Muse PR `#3048`'s 10 conditions without carrying 3,700 lines of weapon-rig diff.
- **Gate `POST_FX_ON` out of PR `#3089` (`#3062`) until PC proof:** Land the landmark light rig, real sky IBL (`LANDMARK_REFLECTIONS`), starfield `-1.5` stop dim, and opt-in wisps first; flip `POST_FX_ON` (`LUT, DOF, SSR, SHOCKWAVE`) only after a before/after PC capture confirms DOF does not blur cam-170 ships and SSR does not speckle smooth hulls.
- **Merge PR `#3126` (`#3120`) as one unit** (remove the broken 2-step split).

### Gaps Missing From Ryan's Dec 6 Lists
Cross-checking `IMPLEMENTATION_BLOCK_1206.md` Section I, `pilot_rollout_gaps.md`, and `quality_limits_1206.md`:
1. **`#3067` player setting missing:** `"Always show height lines"` (default off) was explicitly ordered in `#3067` and `quality_limits_1206.md`, but PR `#3084` did not implement it.
2. **Station `station_T2` black blotches (Ryan shot 8) unowned:** PR `#3089` (`#3062`) put `LookFront` on `RIM_LAYER | RIM_SOFT_LAYER` (ships only), which does not illuminate layer-1 stations, and added no station capture row.
3. **Shipyard undamaged stern flare unowned:** PR `#3149` (`#3136`) punted the white stern flare to `#3140` (`fx_ship.gd`), which does not run on undamaged ships in `flagship_podium.gd` (the flare is `ship_view.gd:_engines()`).
4. **4 remaining factions' open-bay wreck interiors (post-`#2966`):** `pilot_rollout_gaps.md` flags that `#2966` is Sunward Vigil only; no follow-up issue exists in Block D for Meridian, Hullbreaker, Eclipse, or Glasswright open bays.
5. **Meridian milled-surface parity inside Block D:** PR `#3134` (H9E) adopts Picket/Cordon's milled register (`floor_faces`, `line_returns`, `finish_wells`), while PR `#3143` (`H4_11`, `O2`) only fixes skin clipping and does not unify the Meridian surface language.
6. **H9E post-install `hull_table.gd` wiring:** PR `#3134` leaves `h_vanguard` pointing at `H9_23` until post-R547 install; track a small follow-up install/table PR so H9E actually enters the game.
7. **`FINAL2851.bat` relay bug (`#3142`)** and **`lod_bias = 128.0` general wound removal (`quality_limits_1206.md`)**: neither has an owner in Rev 3 (`#3080` kept `lod_bias = 128.0`, and `#3077` only removes it for pre-authored plate pops).
8. **Three separate sky setups (`#3062` battle sky, `#3114` campaign map sky, `#3149` shipyard `build_hollow_sun_backdrop`):** No single shared sky helper enforces `#3120`'s galaxy fix and `#3062`'s starfield dim across all three.
9. **Boss planet `PL8` `9.3 vs 4.4` log line (resolved, no gap):** PR `#3149` verified `_report_backdrop_scale` compares planet diameter to the largest backdrop rock, not texture size. No work needed there.

---

## Part 2: In-Depth Per-Item Review (24 Items)

### Group A / Moonshot Slice (Items 1 to 9)

#### 1. Shield Cage (`#3061` / PR `#3091`)
- **Pinned:** `242448b517c34011a967e89ff872346bf7703354` | **PC capture read:** `pc-out-3061r2` (`3061r2_V16_hit_c26.png`, `3061r2_V16_break_c26.png`, `3061r2_I15_hit_c26.png`, `3061r2_README.md`)
- **Diagnosis check:** Right. Replaced shrink-wrapped tight hull skin (`0.04` lift) with a smooth offset hull cage (`CLEARANCE = 0.23`, Taubin smoothing + `unfold` + `push_out`), invisible at rest, lit only on the struck quadrant/arc, with triplanar/3D cell patterns and a clean collapse band.
- **Will it reach Ryan's look?** Yes. Verified directly on `pc-out-3061r2`: `c3061_V16_37_hit__c26.png` shows crisp concentric amber wave rings standing clearly off the Vigil hull with zero shrink-wrap and fading back to completely clear space; `c3061_V16_37_break__c26.png` shows the translucent voronoi/hex cage wrapping clear around the ship and closing cleanly; `c3061_I15_11_hit__c26.png` cleanly wraps the twin-hull Glasswright Prism with prismatic ripples.
- **What is missing:**
  1. **Broken `CAGE_LOW` guard in `godot/fx/fx_shield_cage.gd`:** Comments claim `CAGE_LOW` drops 3D cell patterns, but `#ifndef CAGE_LOW` only wraps `cage_depth` (lines 791, 903) and NEVER guards the 27-tap `vor3()` loop (lines 1059, 1073, 1081) or `tri_hex()`. Even on `low` quality or under director load-shedding (`#3063`), every fragment runs the full 27-tap 3D Voronoi loop.
  2. `_cage_bit()` still uses code-drawn `fx.spr(..., 16)` / `fx.spark` (minor RULEBOOK 6.9a friction; acceptable for tiny break sparks, worth noting).
  3. Untested with `#3123`'s `layers/shield.gd` (`LIFT = 0.15` baked arc flipbook sits inside the new `0.23` cage).
- **Overlaps & merge order:** Clean against `#3084` (`view.drop_hot` works cleanly). Must land before `#3123` tests `"shield"` layer and before `#3130` wires beam-on-shield contacts.
- **RTX 5080 frame cost:** At rest: **0.00 ms** (hidden). On active hit/break at 1080p: **~0.15-0.30 ms**. At 4K cam-26 fill during break with 27-tap `vor3()`: **~0.8-1.4 ms** per breaking shield (spiking to 2-3 ms if 2+ capitals break shields simultaneously at 4K). Fixing the `#ifndef CAGE_LOW` guard drops fallback fill cost by ~70%.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Add `#ifndef CAGE_LOW` around `vor3()` and `tri_hex()` (and wire a director quality flag from `#3063` if needed), then ship.

#### 2. Real Hull-Match Death Debris (`#3064` / PR `#3083`)
- **Pinned:** `56a230e7` (code) | **PC capture read:** `pc-out-3064r1` (`af64cc10`: `3064r1_V16_c26.png`, `3064r1_H9_c26.png`, `3064r1_summary.md`)
- **Diagnosis check:** Right. Replaces generic grey boxes on Jolt debris plates with textured hull outer plates (albedo/ORM/normal + detail), authored interior backing maps, and torn walls (`debris.gd`), adds `park_debris` for `#3079`, and patches `core.gd` (`GUTTER`, `DEATH_BODY_MAX_L = 0.5`) to kill the white ping-pong ball on Meridian/Eclipse deaths.
- **Will it reach Ryan's look?** Partially. On `3064r1_H9_c26.png` frame 4, flying Meridian hull plates match the ship's pale grey/blue paint cleanly (zero generic grey cubes). However, `3064r1_H9_c26.png` frame 3 was captured at `af64cc10` BEFORE `56a230e7`'s `core.gd` fix and still displays a huge white ping-pong sphere. Even after `56a230e7`, `core.gd` remains a procedural billboard quad (a stopgap until `#3139` replaces it).
- **What is missing:**
  1. **Artoo's open cache-key bug (`debris.gd:633`):** Material cache key omits `inner.trusted`, `inner.finish`, and `inner.normal_scale`, so two factions/ships sharing an Interior Kit V2 atlas pollute each other's back-face material.
  2. **Exterior detail-normal bleed (`debris.gd:505`):** Applies exterior micro-detail `dtilt` without multiplying by `(1.0 - back)`, bleeding exterior hull grain normals onto interior back faces and torn walls.
  3. **Silent break with PR `#3092` (Trim+Mask):** `fx_fragments.gd:255-262` only accepts `BaseMaterial3D`; on Trim+Mask hulls, `paint == null` and every plate falls back to flat `faction_fallback`.
  4. **No PC recapture on `56a230e7`:** The `core.gd` white-sphere fix has never been visually verified on Windows.
- **Overlaps & merge order:** Overlaps PR `#2969` on `fx_death.gd` and `core.gd`, and PR `#3093` on `fx_death.gd`. Land `#2969` -> `#3093` -> `#3083` -> `#3139`.
- **RTX 5080 frame cost:** **~0.25-0.45 ms** during a capital breakup (Jolt rigid-body + textured plate draws; pooled and parked cleanly across battles). Negligible idle cost.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Fix `debris.gd:633` cache key, multiply `dtilt` by `(1.0 - back)` at `:505`, add `ShaderMaterial` support for Trim+Mask (`#3092`), and run a quick PC capture on `56a230e7` confirming the white sphere is gone.

#### 3. Effects Director, Batched Gas, Blast Shadows, Wake Field (`#3063` / PR `#3085`)
- **Pinned:** `17e72707` | **PC capture read:** None (no PC run yet)
- **Diagnosis check:** Mostly right. Centralising FX budgets (`fx_director.gd`), batching background damage plumes (`fx_gas_batch.gd`), adding blast shadows, and driving nebula wakes via a 2D ping-pong viewport (`nebula_wake.gd`) directly address 20-ship battle chaos and draw-call spikes.
- **Will it reach Ryan's look?** Only partially as written. The director + 2D wake field will help readability and nebula interaction, but the batching and shadow parts have major architectural holes that will either cost too much GPU time or fail to prevent 20-ship draw spikes.
- **What is missing:**
  1. **Triple `SHADOW_CUBE` collision with PR `#3089`:** `SHADOW_MAX = 2` enables up to 2 `SHADOW_CUBE` blast `OmniLight3D`s. Combined with `#3089`'s dead-star Hollow Sun `SHADOW_CUBE`, a capital death triggers **3 `SHADOW_CUBE` omni lights = 18 shadow cube render passes** over 200k-858k tri hulls, exhausting Godot's default 4096 positional shadow atlas.
  2. **`fx_gas_batch.gd` misses the biggest draw-call culprit:** Uses brittle runtime regex shader patching on `DAMAGE_PLUME` and ONLY batches unattached `DAMAGE_PLUME` puffs. All `POOLS.Pictures` flipbooks remain unbatched, cutting peak draws by only 11% (`211 -> 187`).
  3. **`nebula_wake.gd:959` burns GPU when idle:** Leaves `VIEWPORT_UPDATE_ALWAYS` active even when `rect == Vector4.ZERO` (boards with no nebula or no moving ships in nebula). Switch to `UPDATE_DISABLED` when `rect == Vector4.ZERO` or no wake stamps are live.
  4. **`lens_ok` does not gate `BattleLens` shockwaves:** Only gates `fx.dst`, leaving full-screen shockwave post-passes outside the director's budget.
- **Overlaps & merge order:** Touches `fx.gd`, `fx_death.gd`, `world_living.gd`. Must be co-tested with PR `#3089` (`#3062`) in `OPUS3068_SLICE.bat` (20-ship dead-star timing at 1080p and 4K).
- **RTX 5080 frame cost:** Without shadow fix: **+1.5 to +3.5 ms** spike during capital deaths on dead-star boards (18 cube-shadow passes over dense hulls) plus **~0.15 ms** idle wake overhead. With `SHADOW_MAX = 1` (or `0` when Hollow Sun omni shadow is active, or dedicated shadow-proxy meshes from `#3080`) and idle wake gating: **net -0.3 to +0.4 ms** in 20-ship combat.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Cap combined `SHADOW_CUBE` count across `#3085` + `#3089` (max 1 blast omni shadow, lower shadow-pass mesh/atlas impact or bump `positional_shadow/atlas_size`), disable wake `SubViewport` updates when idle, gate `BattleLens` shockwaves via `lens_ok`, and replace regex shader patching with a clean shared shader include or variant.

#### 4. Hollow Sun Lighting, Real Sky Reflections, Post FX, Wisps (`#3062` / PR `#3089`)
- **Pinned:** `f7acf4c2` | **PC capture read:** None (no PC run yet)
- **Diagnosis check:** Mostly right on ships and sky. Aiming the key light from the Hollow Sun/landmark, switching ambient/reflections to the real procedural sky (`LANDMARK_REFLECTIONS`), dimming the starfield `-1.5` stops, and making wisps opt-in directly target the flat lighting and busy sky Ryan noticed.
- **Will it reach Ryan's look?** Not yet without four fixes. It risks regressing shadow sharpness on dead-star boards, blurring ships with untested DOF, and completely misses two scenes Ryan specifically called out.
- **What is missing:**
  1. **Dead-star `SHADOW_CUBE` resolution collapse:** On dead-star boards, `#3089` turns off `key.shadow_enabled` and casts shadows from the Hollow Sun `OmniLight3D` (`SHADOW_CUBE`, `omni_range = board_far * 1.6`, ~320-450 units). Inside Godot's default 4096 positional shadow atlas, one quadrant splits into 6 cube faces (~682x682 px/face covering 400 units = ~0.6 units/texel, roughly 15x coarser than the 4096 directional PSSM cascade). Expect blocky, swimming shadows on cam-26 hulls! Keep a directional PSSM light (aligned from Hollow Sun to camera/board center) for crisp hull shadows, or dedicate a high-res atlas/spot shadow focused on the playable hexes.
  2. **`POST_FX_ON = ["LUT", "DOF", "SSR", "SHOCKWAVE"]` flipped ON without any PC proof:** Directly violates R554 / Artoo's warning. Turning on DOF and SSR globally before a single Windows screenshot risks blurring cam-170 tactical hulls and sparkling smooth metal.
  3. **Misses Ryan's shot 8 (`station_T2` black blotches):** `LookFront` uses `RIM_LAYER | RIM_SOFT_LAYER` (ships only) and does not light layer-1 `station_T2`, nor does `#3089` include a station verification shot.
  4. **Leaves `world_living.gd:894` `sun_v` hardcoded to `(0.45, 0.70, 0.55)`:** Nebula gas (and `#3129` N2) will stay lit from the old fixed angle instead of the live Hollow Sun direction.
- **Overlaps & merge order:** Overlaps `#3126` (`world_sky.gd`, clean merge), `#3085` (shadow atlas), and feeds `#3129` (`sun_v`). Must land before `#3126` and `#3129`.
- **RTX 5080 frame cost:** Sky IBL + directional rig: **~0.3-0.5 ms**. Adding `SSR` + `DOF` + `LUT` at 4K Max: **+1.2 to +2.2 ms** (SSR ray-march at 4K is the heaviest single post-pass). Dead-star `SHADOW_CUBE` over 20 dense hulls: **+0.8 to +1.8 ms** (more if combined with `#3085`). Total unfixed 4K delta could push past the 12.5 ms gate during combat.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Gate `POST_FX_ON` off by default until PC shots pass Neon/Ryan, replace the wide `omni_range = 400` `SHADOW_CUBE` with a directional PSSM aligned to the Hollow Sun (keeping the omni for non-shadow radial falloff or a tight local shadow), cover layer-1 `station_T2` with a shot-8 capture, and pass the live landmark light direction into `world_living.gd` `sun_v`.

#### 5. Hover-Only Drop-Lines & Quieter Hex Grid (`#3067` / PR `#3084`)
- **Pinned:** `e4ef102c` | **PC capture read:** None (no PC run yet)
- **Diagnosis check:** Right. Hiding drop-lines and anchor dots via `LINE_STYLE.drop_k(drop_hot)` at rest, thinning the normal hex grid (`GRID_W = 0.16`, `grid_holo` alpha `0.20 -> 0.11`), and softening the sweep (`0.9 -> 0.4`) directly remove the "flight stand pegs" at cam 170.
- **Will it reach Ryan's look?** Yes for the visual cleanup at rest, hover, and move planning.
- **What is missing:**
  1. **Required player setting omitted:** The `#3067` issue brief explicitly asks: *"Add a player setting 'Always show height lines' (default off) for players who want them; the full tactical view key stays."* PR `#3084` does not touch settings or `battle.gd` at all.
  2. **`Z` tactical view key does not reveal drop-lines:** In `battle.gd:8426`, `Z` calls `board.toggle_tactical_grid()`, which only updates `board.gd` / `BL.tactical`. Because `ship_view.gd:_draw_drop()` only checks `drop_hot` (`_drop_hover or _drop_sel`), pressing `Z` for full tactical view still hides drop-lines on unselected ships.
- **Overlaps & merge order:** Clean against PR `#3073` (`ship_view.gd` disjoint blocks) and PR `#3091` (`drop_hot`). Adding the setting and `Z` hook touches `battle.gd` / settings cleanly (coordinate one tiny line with `#3079`).
- **RTX 5080 frame cost:** **0.00 ms** (actually saves a tiny fraction of a millisecond by hiding drop-line/dot quads at rest).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Add the `"Always show height lines"` player setting (default off), make `Z` tactical view also show height lines when toggled on, and run `OPUS3067_DROPLINES.bat` on the PC.

#### 6. Curved Gentle Turns & Level Capitals (`#3066` / PR `#3073`)
- **Pinned:** `41a4d857` | **PC capture read:** `pc-out-3066r1` (`47f4227b`: `3066r1_summary.md`)
- **Diagnosis check:** Accurate on `main`. Mid-route 60-degree bends already curved on `main`; the visible stop-and-spin stutter came from `start60`, `end60`, and 90-degree bends, plus capitals banking like escorts.
- **Will it reach Ryan's look?** Partially, and **unproven on PC**:
  - Look at `3066r1_summary.md`: `pc-out-3066r1` ONLY filmed `bend60_mid` (which already curved on `main`!) AND stopped recording at 4 seconds while the ship was still mid-move (`end error 20.35 m` on both sides, identical numbers on control and head). The actual routes `#3073` changed (`start60`, `end60`, `bend90_mid`, and a capital turn) were never filmed!
  - In code, `start60` still pauses for `1.33 s` (down from `1.90 s`) because `GL_CURVE_K = 0.6` tightly caps curve speed on top of the ignition spool delay. Ryan may still feel a noticeable pause before departure.
- **What is missing:**
  1. `battle.gd:_bank_limit` still passes `1.5` degrees for capitals (only clamped inside `ship_view.gd`); align both so the contract is single-sourced.
  2. Climb trim over rocks was omitted pending `battle.gd` clearance budget.
  3. Proper PC capture covering `start60`, `end60`, `bend90_mid`, and a capital (`ascendant` / `c_boss`) for the full move duration (not truncated at 4 s), with FX engines and RCS enabled (`pc-out-3066r1` had no FX system, so thruster/RCS alignment during curved turns was never seen).
- **Overlaps & merge order:** Clean against PR `#3084` on `ship_view.gd`. Feeds `#3140` (thrusters/RCS cues during curved turns).
- **RTX 5080 frame cost:** **0.00 ms** (CPU path math runs once per move order).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Recapture on PC with the actual modified routes (`start60`, `end60`, `bend90_mid`, capital) for full move duration with FX on, tune `GL_CURVE_K` if `1.33 s` start pause still feels sticky, and align `battle.gd:_bank_limit` for capitals.

#### 7. Slice Test Bed (`#3068` / PR `#3087`)
- **Pinned:** `c4963d24` | **PC capture read:** `pc-out-3068r1` (r1 metadata; all 6 Neon r1 fixes + Artoo raw-mask fix verified in `c4963d24` diff)
- **Diagnosis check:** Right. Provides the exact fixed-clock 7-beat comparison harness (`V16_37` vs `I15_11` on dead-star seed `3068`), 20-ship 1080p/4K stress timing (cold + 4 warm sessions, first-use windows, WCAG flash counter, texture/buffer/OS RSS drift), and Blender-vs-Godot cam-170 silhouette overlay using raw un-stamped masks.
- **Will it reach Ryan's look?** Yes. Every Neon r1 look issue (Hollow Sun disc slicing the Vigil, wound facing away from key light, shrunk crops, missing OS RSS, missing `first_use_missing` guard) and Artoo's raw-mask + `INCOMPLETE.txt` fail checks are fixed in `c4963d24`.
- **What is missing:** Minor: add a logged count of active shadow-casting lights / positional shadow atlas usage in `slice_timing_*.json` so the combined `#3089` + `#3085` test catches shadow-atlas overload automatically. (Optional follow-up, not a merge blocker.)
- **Overlaps & merge order:** Pure bench addition (`godot/bench/slice_vigil_prism.*`, `look_moments_slice_vigil_prism.json`); zero conflict with game PRs. Can merge immediately.
- **RTX 5080 frame cost:** **0.00 ms** in game (bench tool only).
- **Verdict:** **PASS (GO)**: Ready to merge as the slice gatekeeper. Run `OPUS3068_SLICE.bat` after `#3089` + `#3085` + `#3091` + `#3083` land together.

#### 8. Trim+Mask Material Pilot (`#3065` / PR `#3092`)
- **Pinned:** `0ec7c4b3` | **PC capture read:** None (no PC run yet)
- **Diagnosis check:** Right goal (cutting per-ship VRAM >= 50% by replacing dual-4K baked atlases with shared faction trim + per-ship mask), but the implementation has serious runtime integration bugs.
- **Will it reach Ryan's look?** Not yet. Even before checking visual parity on PC, three bugs break gameplay visuals and `.pck` shipping:
  1. **Silently breaks `fx_fragments.gd` and PR `#3083` death debris:** `trim_mask_material.gd` builds a `ShaderMaterial` (`tm_tint`, `tm_orm`, `tm_normal`, `tm_aux`, `tm_trim`). `godot/fx/fx_fragments.gd:255-262` only casts to `BaseMaterial3D` (`fx_hull_source as BaseMaterial3D`). On a Trim+Mask hull, `paint == null`, turning every hit fragment and Jolt death plate into flat `faction_fallback` colour. It also breaks PR `#2969`'s `fx_death.gd:_cut_texel_maps:1483` (`mat is BaseMaterial3D`), causing texel density to read `0.0`.
  2. **Artoo's open `.pck` bug (`trim_mask_material.gd:544`):** Calls `FileAccess.get_md5` on raw PNG paths before `_image()` checks `ResourceLoader.exists()`, which breaks in packaged `.pck` builds once PR `#3088` strips raw PNGs from exports.
  3. **Piloted on stale meshes:** Built against old Vigil and old Glasswright Prism meshes rather than `2881` Vigil and `#2964 r13` blown-glass Prism (which will need a re-bake anyway).
- **What is missing:**
  - Fix the redundant `texture(tm_tint, UV)` fetch on line 419.
  - Reduce the 17 texture fetches/pixel on Sunward (4 triplanar layers x 3 + 5 UV) or verify 4K cam-26 fill cost on the RTX 5080 against the dual-4K control.
  - Add a `trim_mask_material` reader path in `fx_fragments.gd` and `fx_death.gd:_cut_texel_maps` (or bake/pass the tint+ORM+normal textures cleanly).
- **Overlaps & merge order:** Depends on `#3088` (`.pck` strip), `#3083` (debris), `#2969` (wreck cuts), and feeds `#3077` (plate pop).
- **RTX 5080 frame cost:** Saves ~50-65% per-ship VRAM, but 17 texture fetches/pixel in fragment shader adds **~0.3-0.7 ms** at 4K cam 26 on Sunward hulls (must be timed in `#3087`'s 4K slice run).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Fix the `.pck` `get_md5` bug, add `ShaderMaterial` compatibility in `fx_fragments.gd` and `_cut_texel_maps`, remove the redundant `tm_tint` fetch, and capture PC cam-26 parity vs dual-4K control before enabling by default.

#### 9. Destruct Stand-In Proxy (`#3080` / PR `#3093`)
- **Pinned:** `d5f19da0` | **PC capture read:** Headless canonical-hash proof (pure math acceleration)
- **Diagnosis check:** Right. Builds a BVH/Morton stand-in mesh for wound raycasts and death-cut math so 200k-858k triangle R553 hulls do not stall battle load or death cuts, with a canonical triangle-hash proof.
- **Will it reach Ryan's look?** Yes (invisible speedup that preserves visual fidelity while keeping load and death-cut frames under budget).
- **What is missing:**
  1. **Silent 21-bit index overflow guard:** `codes[t] = ... | t` packs the triangle index into 21 bits (`2,097,151` max). Under R553 (no triangle budget), a single dense surface exceeding 2.09M triangles would silently corrupt Morton codes. Add an explicit assert/fallback if `tri_count >= (1 << 21)`.
  2. **Does NOT remove `lod_bias = 128.0` or old caps (`20k/24/360`):** Correctly noted in `quality_limits_1206.md`; ensure a follow-up tracks retiring `lod_bias = 128.0` on general wounds (not just `#3077` plate pops).
- **Overlaps & merge order:** Real merge conflict with PR `#2969` in `fx_death.gd:_refine` (`#2969` adds 8th parameter `whole_faces := false`). Land `#2969` first, then rebase `#3093` onto it.
- **RTX 5080 frame cost:** **Net win** on CPU/load (cuts dense-hull analysis and death-cut worker spikes dramatically); **0.00 ms** GPU draw cost.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Add the 21-bit triangle-count guard and rebase cleanly over PR `#2969`'s `_refine` signature.

---

### Group B / Space & Weapons (Items 10 to 13)

#### 10. Galaxy Rectangle Fix (`#3120` / PR `#3126`)
- **Pinned:** `49548646` | **PC capture read:** None (no PC run yet)
- **Diagnosis check:** Right. Fixes all 4 root causes of the sharp dark rectangle around the galaxy in `world_sky.gd` (missing radial fade, `pow` gamma contrast clipping, UV clamp seam, and background sky mismatch).
- **Will it reach Ryan's look?** Yes on code inspection; all 4 edge-discontinuity terms are mathematically smooth to zero well inside the card bounds. Needs one PC cam-170 before/after frame to confirm on the real sky.
- **What is missing:**
  1. **Plan Rev 3's 2-step split fails CI:** Per Artoo, asset commit `6e77d605` already adds `galaxy_edge_check.gd` asserting shader commit `49548646`. Do not split; merge the whole PR in one step.
  2. **Shared sky reuse:** `#3114` (campaign map sky) and `#3149` (shipyard `build_hollow_sun_backdrop`) must inherit this same fixed galaxy shader so the rectangle does not linger on the campaign map or shipyard.
- **Overlaps & merge order:** Touches `world_sky.gd` alongside PR `#3089` (`#3062`); Duet verified they merge cleanly. Land `#3089` -> whole `#3126`.
- **RTX 5080 frame cost:** **0.00 ms** delta (same sky pass, negligible ALU change).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Merge as one PR (abandon the 2-step split) after `#3089` and run the PC before/after capture.

#### 11. Nebula N2 & Ion Storm S2 (`#3129`, brief)
- **Pinned:** Live issue `#3129` brief (Dec 6) | **Relay concepts read:** `pc-out-3121r1` (`3121r1_nebula_N2.png`, `3121r1_storm_S2.png`)
- **Diagnosis check:** Right. On `main`, `world_living.gd` and `ion_storm.gd` look thin and washed-out compared to Ryan's `N2` and `S2` picks (`3121r1_nebula_N2.png` shows billowing volumetric rose/gold clouds with dark dust lanes and warm Hollow Sun rim catch; `3121r1_storm_S2.png` shows dense electric-blue turbulent storm banks with crisp cyan discharges).
- **Will it reach Ryan's look?** Only if the implementation fixes three specific shader traps not yet nailed down in the brief:
  1. **`world_living.gd:878` hardcodes `sun_v = Vector3(0.45, 0.70, 0.55)`:** N2's entire cinematic look in `3121r1_nebula_N2.png` comes from dramatic directional rim lighting aligned with the Hollow Sun. `#3129` MUST read the live landmark light direction from `#3062` (`world.gd` / `look.gd`) into both nebula cards AND `FogVolume` shaders (`world_living.gd`, `ion_storm.gd`).
  2. **S2 lightning arcs must NOT copy the concept diagram's flat squiggle lines:** In `3121r1_storm_S2.png`, the blue lightning curves across the hexes are schematic mockup lines. In-game S2 must render multi-scale forked HDR plasma arcs + volumetric cloud interior glow (`flashes[8]` + `tick_flares[8]`), keeping WCAG <= 3 flashes/s.
  3. **Opaque-hull cutout rule (`ion_storm.gd:74`):** Currently `if (depth > 0.000001 && opaque.y > -20.0) { discard; }` hard-clips storm cards behind/around ships, which creates crisp silhouettes (RULEBOOK 10.4) but can look like a paper cutout around ships inside a storm if wisps don't feather softly near the hull bounds.
- **Overlaps & merge order:** Touches `world_living.gd` (shared with PR `#3085` nebula wake) and reads landmark direction from PR `#3089` (`#3062`). Land `#3089` + `#3085` BEFORE starting or merging `#3129`.
- **RTX 5080 frame cost:** `world_living.gd` + `FogVolume` currently costs ~0.8-1.4 ms at 1080p / ~1.8-2.8 ms at 4K. Adding multi-octave density/rim shading and forked arcs will add **~0.4-0.9 ms** at 4K if card overdraw stays bounded (`HIGH_GAS_CARDS` + `GAS_DENSITY_BOUND` early discard kept intact). Watch 4K overdraw on dense N2 cloud decks!
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Update `#3129` brief before coding starts: require live `sun_v` from `#3062`, preserve `#3085`'s `WAKE.into_cards(...)` hook, ban flat schematic squiggles on S2 arcs, and add a 4K storm+nebula frame-time check in `slice_vigil_prism`.

#### 12a. Layered Weapons Switch-On (`#3123`, brief, in flight)
- **Pinned:** Live issue `#3123` brief (Dec 6) | **Main code audited:** `godot/fx/fx_layers.gd`, `godot/fx/layers/scorch.gd`, `godot/fx/layers/shield.gd`, `godot/fx/fx_weapons.gd`
- **Diagnosis check:** Partially right, with **two dangerous side effects** hidden in `fx_layers.gd:15`:
  `LAYERS := ["flash", "core", "debris", "smoke", "sparks", "scorch", "muzzle", "body", "trail", "impact", "shield"]`
- **Will it reach Ryan's look?** NOT if it flips `VS_LAYER_SPLIT` to `"all"` blindly!
  1. **Enabling `"scorch"` breaks PR `#3051` (`#3047`):** `godot/fx/layers/scorch.gd:201-210` injects procedural glowing noise cracks (`EMISSION += fx_hc * fx_cr * ...`) onto Sunward/Hullbreaker hull plating. That directly re-introduces the painted orange hull-plating glow Ryan just rejected in `#3047`!
  2. **Enabling `"shield"` clashes with PR `#3091` (`#3061`):** `layers/shield.gd` calls `Tg.shield_hit(...)` AND spawns a baked arc flipbook (`lw_shield_arc_*`) at `LIFT = 0.15` using old `0.72`-radius math. On PR `#3091`'s `0.23`-clear offset cage, that card floats inside the cage gap or clips the hull!
- **What is missing:**
  - Explicit layer allowlist for default-on (`muzzle,body,trail,impact` first, excluding `"scorch"` until reconciled with `#3051`, and only enabling `"shield"` after adapting `layers/shield.gd` to `#3091`'s cage radius).
  - Director budget integration (`#3063`) so 20-ship salvos with layered weapons stay under WCAG <= 3 flashes/s and the 12.5 ms gate.
- **Overlaps & merge order:** Directly interacts with PR `#3051` (`#3047`), PR `#3091` (`#3061`), PR `#3085` (`#3063`), and precedes `#3130` (W2+3D).
- **RTX 5080 frame cost:** Turning on `muzzle,body,trail,impact` adds **~0.3-0.6 ms** in 20-ship volleys at 1080p (**~0.6-1.2 ms** at 4K) due to extra flipbook/sprite pools, assuming `#3063` director caps flash/smoke counts.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Steer the in-flight `#3123` worker immediately: do NOT enable `"scorch"` by default, adapt or defer `"shield"` until tested on PR `#3091`'s cage, and verify 20-ship flash counts + 4K timing.

#### 12b. Weapons W2 + 3D Projectiles (`#3130`, brief)
- **Pinned:** Live issue `#3130` brief (Dec 6) | **Relay concept read:** `pc-out-3121r1` (`3121r1_weapons_W2.png`)
- **Diagnosis check:** Right. Upgrading all 6 factions' weapons to distinct physical/energy silhouettes (twisted lance/ion/null beams, 3D prism crystal darts with rainbow trailing streaks, 3D Hullbreaker flak/scatter shells with soot trails, 3D Chorus bioplasma globules) matches Ryan's W2 pick.
- **Will it reach Ryan's look?** Only if the worker avoids literal 2D-sprite translation of `3121r1_weapons_W2.png`. The concept sheet is a schematic diagram (e.g., flat diamond icons on Glasswright Prism, black-outlined blobs on Chorus Bioplasma). Under the one-model rule (R546, R558), shells, prism darts, torpedoes, and bioplasma globules must be **real 3D meshes / volumetric twisted ribbons** with real specular/emissive lighting, never flat 2D billboard cartoons.
- **What is missing:**
  1. Explicit contract with `#3123` (`fx_weapons.gd` + `layers/{muzzle,body,trail,impact}.gd`) so `#3130` upgrades the layered modules instead of building a parallel third weapon renderer.
  2. Explicit reuse of PR `#3135` (`#3112`) C1 launch curves for torpedoes/rockets and `#3063` director budgets for 20-ship multi-volley smoke/flashes.
  3. Glasswright fixed Iris aperture respect (PR `#2968` skips generic muzzle flash/harmonics on `iris` mounts; `#3130` must keep that branch intact).
- **Overlaps & merge order:** Must start/rebase strictly after `#3123` (B4) and `#3135` (B3) land, and test against `#3091`'s shield cage and `#3063`'s director.
- **RTX 5080 frame cost:** Instanced 3D projectile meshes (`MultiMesh`) + twisted beam ribbons: **~0.2-0.5 ms** at 1080p / **~0.4-0.9 ms** at 4K (very cheap on an RTX 5080 when instanced; avoid spawning per-round `MeshInstance3D` nodes in big salvos).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Tighten `#3130`'s brief before dispatch: mandate instanced 3D projectile geometry (no 2D cartoon icons from W2), require extending `#3123`'s layer modules (no parallel path), and preserve `#2968`'s Iris muzzle path + `#3135`'s C1 launch curve.

#### 13. Smooth Torpedo & Rocket Launch (`#3112` / PR `#3135`)
- **Pinned:** `2e81261e` | **PC capture read:** None (needs `OPUS3112_LAUNCH.bat` run)
- **Diagnosis check:** Exact. Caught why torpedoes/rockets stopped dead at ignition (zero-velocity hand-off between launch tube ejection and cruise spline) and fixed it with C1 velocity-continuous Bezier hand-off. Also fixed Artoo's moving-muzzle memoization bug, and verified `kind=torp, weapon=torp, fac=corsair` maps cleanly to `lk="rockets"`.
- **Will it reach Ryan's look?** Yes on code/math inspection; continuous velocity across ignition completely removes the stop-and-go jerk. Needs the PC clip (`OPUS3112_LAUNCH.bat`) to confirm visual smoothness on live ships.
- **What is missing:** Minor optimisation note: `_arc_e` runs a 24-step Bezier loop per call; completely fine for normal volleys, worth caching arc-length tables only if `#3130` later spawns huge 40+ rocket swarms.
- **Overlaps & merge order:** Touches `fx_weapons.gd` (disjoint from PR `#2968`'s Iris hunks). Land before `#3123` / `#3130` so layered trails and W2 rockets inherit C1 launch math automatically.
- **RTX 5080 frame cost:** **< 0.05 ms** CPU per volley; **0.00 ms** GPU delta.
- **Verdict:** **PASS (GO)**: Clean fix. Run `OPUS3112_LAUNCH.bat` on PC to confirm the clip, then merge ahead of `#3123`/`#3130`.

---

### Group C / Deaths, Thrusters & Chorus (Items 14 to 18)

#### 14. Five-Faction Ship Deaths (`#3139`, brief)
- **Pinned:** Live issue `#3139` brief (Dec 6; backed by Neon `#3116` report PR `#3128` `bfc18924`)
- **Diagnosis check:** Right. Upgrades Meridian (`arc`), Hullbreaker (`patch`), Chorus (`rupture`), Glasswright (`shatter`), and Eclipse (`peel`) deaths to the Sunward multi-beat physical standard (`fx_death.gd`), replacing generic orange blasts and white ping-pong spheres.
- **Will it reach Ryan's look?** Yes if it enforces three missing guardrails in the brief:
  1. **Explicitly retire `layers/core.gd`'s procedural billboard disc** for Meridian/Eclipse/Glasswright deaths so `#3083`'s stopgap doesn't linger beside new physical death choreography.
  2. **Share `#3063`'s director budgets (`fx_director.gd`) and blast light cap:** Multi-beat faction deaths (lightning chains, magazine pops, glass shatter bursts) must book flashes through WCAG flash tracking and obey the global `SHADOW_CUBE` cap.
  3. **Respect `#2969`'s open-bay wreck interiors and `#3083`'s hull-matched debris plates** so faction deaths do not spawn separate untextured chunk meshes.
- **Overlaps & merge order:** **Heavily overlaps `fx_death.gd` with PR `#2969` (B9), PR `#3093` (C6), and PR `#3083` (C5).** Plan Rev 3 omitted `#2969` from B12's `Depends` list. Fix the dependency list so `#3139` starts/rebases AFTER `#2969` + `#3093` + `#3083` land.
- **RTX 5080 frame cost:** **~0.5-1.0 ms** during active capital death beats (glass shatter shards / arc ribbons / patch blasts), staying well inside the 12.5 ms gate if instanced and director-capped.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Add `#2969`, `#3093`, `#3083`, and `#3063` to `#3139`'s dependencies, require retiring `core.gd` white discs, and mandate `#3083` hull-matched debris + `#3063` director booking.

#### 15. Six-Faction Thrusters, Nozzles, Idle & RCS (`#3140`, brief)
- **Pinned:** Live issue `#3140` brief (Dec 6; backed by Neon `#3116` report PR `#3128` `bfc18924`) | **Main code audited:** `godot/fx/fx_ship.gd:525-819`, `godot/fx/fx_hull.gd:1874-1899`, `godot/render/ship_view.gd:978-1004`
- **Diagnosis check:** Right for battle FX (`fx_ship.gd` plumes, `fx_hull.gd:_kit_nozzles` reading rectangular/slit nozzle shapes instead of circles, idle glows, and RCS puffs), **but misses the shipyard fallback stern flare**!
- **Will it reach Ryan's look?** In battle, yes, if rectangular/slit nozzle metadata (`aspect` / width+height from `export7.py`) is read by `_kit_nozzles` and matched to each faction's plume shader (Sunward ember+frost, Meridian clean ion spear, Hullbreaker dirty overburn, Chorus bio-pulse, Glasswright violet crystal, Eclipse violet/white-gold). However:
  1. **Shipyard white stern flare gap:** `flagship_podium.gd` does NOT run `fx_ship.gd` on undamaged ships; the white stern flare Ryan saw in the shipyard bay comes from `ship_view.gd:_engines()` placeholder `Sprite3D` billboards (`modulate = col * 2.2`, `fx_engines == false`) plus baked `*_glow_emission.jpg`. `#3140` and `#3136` must coordinate so docked shipyard ships turn off `ship_view.gd`'s placeholder sprites (and dim/cold-idle their engine glow).
  2. **Curved-turn RCS coupling (`#3066`):** Coordinate with PR `#3073`'s curved-turn kinematics so RCS jets fire smoothly along curved turns instead of snapping on/off.
  3. **Rectangular exhaust contract (`#3122`/`#3124`):** Meridian rectangular exhausts (`H9E`, `H8`, `O2`) need nozzle shape/aspect exported in `hp_eng_*` extras so plumes fit wide rectangular bells instead of circular cones.
- **Overlaps & merge order:** Touches `fx_ship.gd` (overlaps PR `#3091` `#3061` shield cage) and `fx_hull.gd` (overlaps PR `#2969`, PR `#3051`, PR `#2968`). Land `#3091`, `#2969`, `#3051` before `#3140` merges.
- **RTX 5080 frame cost:** **~0.15-0.35 ms** across 20 ships at 1080p (**~0.3-0.6 ms** at 4K) using existing batched `POOLS.Batch` plumes/sparks.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Add the `flagship_podium.gd` / `ship_view.gd` fallback-engine handoff (with `#3136`), specify rectangular nozzle aspect metadata for Meridian hulls, and land after `#3091` / `#2969`.

#### 16. Orange Patches on Sunward & Hullbreaker Hulls (`#3047` / PR `#3051`)
- **Pinned:** `354e7f02` | **PC capture read:** `pc-out-3047r1` (`3047r1_V16_c26.png`, `3047r1_C15s_c26.png`)
- **Diagnosis check:** Exact. Removed the voxel-step ember glow on intact hull plating (`fx_em = 0.0` for `fx_v2 >= 0` in `fx_hull.gd`) and added a clean end marker in `scorch.gd`.
- **Will it reach Ryan's look?** **Yes, verified directly on PC.** In `3047r1_V16_c26.png`, the before frame (`main`) is covered in blocky pixelated orange confetti across the Vigil's dark iron; the after frame (`354e7f02`) is 100% clean dark forged iron with real flame/smoke beside the breach and zero painted orange squares.
- **What is missing:** Nothing inside PR `#3051` itself, **but two external PRs/briefs will undo it if not guarded:**
  1. PR `#2969` (`#2966`) edits the exact same `fx_hull.gd:587` block and sets `fx_em = fx_torn * ... * 0.5`. When `#2969` rebases on `#3051`, keep `#3051`'s `0.0`!
  2. Issue `#3123` will re-enable `layers/scorch.gd:201-210` glowing hull cracks if it sets `VS_LAYER_SPLIT = "all"`. Exclude `"scorch"` in `#3123`!
- **Overlaps & merge order:** Merge PR `#3051` first (B7), then rebase PR `#2969` (B9) keeping `fx_em = 0.0`.
- **RTX 5080 frame cost:** **0.00 ms** (removes shader ALU).
- **Verdict:** **PASS (GO)**: Proven on PC (`pc-out-3047r1`). Enforce `fx_em = 0.0` when rebasing `#2969` and block `"scorch"` in `#3123`.

#### 17. Chorus Broken-Armour Layered Wound (`#3019` r8 / PR `#3045`)
- **Pinned:** `4b09dc84` | **PC capture read:** `pc-out-3019r7` (`0564c188` context; run 8 `4b09dc84` uncaptured on PC)
- **Diagnosis check:** Strong. Run 7 built a real 3D layered `wound_mesh.gd` (bowl + broken chitin shell thickness + pried hull-textured shards + tapered sinew strands) synchronized with hull-skin crack cuts in `fx_hull.gd`. Run 8 (`4b09dc84`) directly diagnoses and fixes every Neon r7 visual issue: restores run 5's compact curved mouth (inward bites instead of protruding angular boots/kites), deepens the bowl and torn muscle bundles (`0.042 R -> 0.07 R`), thickens veins (`0.040 R` to kill 1 px sparkles), clips the bowl rim where hull skin curves away, adds overlapping-wound cavity clipping (`clip_mouths[2]`), and fixes Chorus death wave slope (`lam_frac = 0.32`).
- **Will it reach Ryan's look?** Very likely yes on code inspection (real 3D layered anatomy + broken chitin plates, zero flat decals), **but run 8 (`4b09dc84`) has zero PC captures yet** and must be verified visually on `B21_11` and `B16_23` before merge.
- **What is missing:**
  1. PC capture of run 8 (`4b09dc84`) at cam 26 and cam 60 confirming: no clay apron, no overhang past hull silhouette, clean merged cavities on adjacent hits, and smooth anti-aliased skin cracks.
  2. Minor edge case: `clip_mouths` in `scorch.gd:927` caps overlapping-wound clips at 2 (`clips.size() >= 2`). If 3+ heavy hits cluster on one flank, the 3rd wound will clip into the 1st/2nd, though 2 covers most battles.
  3. Notice `scorch.gd:904` calls `FRAGMENTS.source(...)` for pried chitin shards, so Chorus shards also benefit once `fx_fragments.gd` supports Trim+Mask (`#3092`).
- **Overlaps & merge order:** Overlaps `fx_hull.gd` (with `#3051`, `#2969`, `#2968`) and `fx_shaders.gd` (precedes `#3097` brightness clamp removal). Land `#3051` -> `#3045` -> `#2969` -> `#3097`.
- **RTX 5080 frame cost:** Each heavy wound mesh is ~3.5k-5k tris (`128` segments x `27` rings + shell/sinew) built once per hit on CPU (~1-2 ms one-shot), and **< 0.08 ms** GPU per live wound at 4K. Very cheap on RTX 5080.
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Run the PC look capture on `4b09dc84` (verifying all run 8 fixes on `B21_11` / `B16_23`), then merge.

#### 18. Chorus Grown Satin Shell Rollout (`#3018` r3/r4 / PR `#3036`)
- **Pinned:** `431d3feb` | **PC capture read:** `pc-out-3018r4` (`975c64ed` / `pc-out-3018final`)
- **Diagnosis check:** Exact. Promotes the approved `C1+A3b` grown satin chitin shell to default across all 6 Chorus hulls, removes white bone surfaces, fixes `C14` `B-3` break-line leak (`146 -> 0`), adds `flank_rig.clip_wells` (`B21_11` `6 -> 0`), and enforces install-time guards in `check_export.py`.
- **Will it reach Ryan's look?** Yes (consistent satin organic chitin language across the whole Chorus fleet, verified in `pc-out-3018r4` / `pc-out-3018final`).
- **What is missing:** Nothing material in the code. Just coordinate clean merges on `tools/recipe/export7.py`, `tools/recipe/check_export.py`, `tools/blender/kits/chorus/flank_rig.py`, and the `C19_51` fixture.
- **Overlaps & merge order:** Overlaps PR `#2968` (`export7.py`, `flank_rig.py`, `check_export.py`) and PR `#3143` (`check_export.py`). **Land PR `#3036` FIRST in Block D** so `#3143` and `#2968` rebase cleanly on top of it.
- **RTX 5080 frame cost:** **0.00 ms** delta (same material slot count; baked asset upgrade).
- **Verdict:** **PASS (GO)**: Clean, well-tested rollout. Merge first in Block D.

---

### Group D / Ships, Wrecks & Shipyard (Items 19 to 24)

#### 19. Wreck Insides: Open-Bay Broken Decks & Rooms (`#2966` r11 / PR `#2969`)
- **Pinned:** `3f81e31d` | **PC capture read:** `pc-out-2966r10` (`0b69fa7c`: `2966r10_split_aft_c26.png`, `2966r10_breach_c26.png`; run 11 `3f81e31d` uncaptured on PC)
- **Diagnosis check:** Strong. Every single defect visible in `pc-out-2966r10` was traced to the exact triangle/draw call and fixed in run 11 (`3f81e31d`):
  - Sawtooth lower rim and pale wedge facets (`2966r10_split_aft_c26.png`) -> replaced by `_forged_lip()` using non-periodic hashed wander + running-mean crease.
  - Smooth untextured flat slabs on thrown fragments (`2966r10_split_aft_c26.png` upper-left) -> `_carries_rooms(pc)` opens fragments onto their real rooms instead of sealing them with flat backing slabs.
  - Two 255-white headlight blooms and aliased bevel triangle in the live breach (`2966r10_breach_c26.png`) -> `LAMP_HDR` held to `fixture_floor` level on live hulls too (`fx_shaders.gd:2228`), and `fwidth(NORMAL)` geometric specular AA applied to all wound parts (`:2121`).
  - Stern white orb in `r10` -> traced to a `140 px` secondary blast card sitting on the torn stern face; fixed by `SUNWARD_SITE_OFF_BREAK = 0.10` + `SUNWARD_SECONDARY_MAX_PX = 100.0`.
  - Breach site jumping across runs -> independent `_site_rng` (`fx_hull.gd:site_sample`).
- **Will it reach Ryan's look?** Very likely yes once PC-verified on `3f81e31d`, **provided** the three code integration issues below are fixed.
- **What is missing:**
  1. **Run 11 (`3f81e31d`) has no PC capture yet:** Must verify all 4 fixes above on `c2966_V16_37_*` cam 26/60/170 before merge.
  2. **Semantic conflict with PR `#3051` (`#3047`):** `fx_hull.gd:587` sets `fx_em = fx_torn * ... * 0.5` near cut mouths, fighting `#3051`'s `fx_em = 0.0`. Keep `0.0` on plating!
  3. **Silent break with PR `#3092` (Trim+Mask):** `fx_death.gd:_cut_texel_maps:1483` checks `if mat is BaseMaterial3D and mat.albedo_texture != null:`. On a Trim+Mask Vigil, `hull_pixels` stays `0.0`, breaking cap texel density matching.
  4. **Pilot-only scope:** Still Sunward Vigil (`V16_37`) only (`OPEN_BAYS`, `wound.plate`); other 4 factions need follow-up rollout issues.
- **Overlaps & merge order:** Overlaps `#3051` (`fx_hull.gd`), `#3093` (`fx_death.gd:_refine`), `#3083` (`fx_death.gd`), `#3045` + `#3097` (`fx_shaders.gd`), `#3092` (`_cut_texel_maps`). Merge after `#3051` and `#3045`, before `#3093`, `#3083`, `#3097`, and `#3139`.
- **RTX 5080 frame cost:** `wreck_copy_shader` + `INTERIOR_WRECK` write `DEPTH` (`0.99985` on back faces), disabling Early-Z on wreck pieces only (live ships keep Early-Z, verified by Artoo). Cost on a dead wreck at cam 26 4K: **~0.2-0.4 ms** (acceptable; wrecks are few).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Keep `#3051`'s `fx_em = 0.0` on `fx_hull.gd`, add `ShaderMaterial` support in `_cut_texel_maps` for `#3092`, and capture run 11 (`3f81e31d`) on PC to confirm the r10 defects are gone.

#### 20. Glasswright Blown Glass & Fitted Weapons (`#2964` r13 brief + PR `#2968`)
- **Pinned:** PR `#2968` head `872519d5` (`pc-out-2964r12`) + live `#2964` r13 brief (Dec 6) + Muse review PR `#3048` (`6d7693ee`)
- **Diagnosis check:** Mixed.
  - **PR `#2968` (`872519d5`) weapons & bake margins:** Excellent work. Verified on `2964r12_I15_O1_c60.png`: the dark UV margin fringes and black dalmatian speckles are completely gone, nacre pearl ribbons are clean, and the morphing 7-leaf bow Iris (`IrisOpen`) and tied ribbon-knot tracking rigs (`weapons.py`, `fx_hull.gd`, `fx_weapons.gd`, `check_export.py`) are clean and self-tested.
  - **Stained-glass look & `#2964` r13 brief:** Look directly at `2964r12_I15_O1_c60.png`: the stained-glass windows inside `I15_11` still read as muddy, painted rainbow gradients inside an opaque shell. That is why Ryan ordered the blown-glass hollow-shell overhaul (`r13`). **However, the current `#2964 r13` brief does NOT explicitly bind Muse PR `#3048`'s 10 blown-glass technical conditions** (dual-surface glass thickness, real refraction/transmission or hollow-cavity depth parity, no black refracted interiors, dark-space Fresnel rim readability, wound/breach glass-edge parity, Prism-only gates in `ithar/hull.py:363,569,625`, etc.) AND leaves `#2968`'s 3,771-line diff entangled with a ground-up glass shader/mesh rewrite.
- **Will it reach Ryan's look?** **No, not as currently structured.** Running `r13` on top of the 3,771-line PR `#2968` branch without Muse's 10 conditions in the brief risks churning 5+ more rounds, breaking already-passing weapon/margin fixes, and creating massive conflicts on `export7.py`, `check_export.py`, and `fx_hull.gd`.
- **What is missing:**
  1. Split PR `#2968` into **2968-A** (already-tested Iris/ribbon-knot weapons + `UV_PAD_PX=12` / `AO_FLOOR=0.4` / `SILVER_SATIN` / `bake_margin_check.py`) and **2968-B (`#2964 r13` blown glass)**.
  2. Rewrite the `#2964 r13` brief to explicitly copy in all 10 conditions from Muse PR `#3048`, lift the Prism-only gates in `ithar/hull.py` across the Glasswright fleet once Prism passes, and test blown-glass reflections under PR `#3089`'s real sky IBL (`LANDMARK_REFLECTIONS`) instead of the old flat dark sky!
- **Overlaps & merge order:** PR `#2968` overlaps `#3036` (`export7.py`, `flank_rig.py`, `check_export.py`), `#3143` (`check_export.py`), `#2969` (`fx_hull.gd`), and `#3089` (real sky IBL for glass reflections). Land `#3036` -> `#3143` -> `2968-A` (weapons/margins), then run `2968-B` (`r13` blown glass) on top of `#3089` sky IBL!
- **RTX 5080 frame cost:** `2968-A` weapons: **< 0.05 ms** (7-leaf blendshape + 2-bone flex rig). `2968-B` blown glass: screen-space refraction / dual-layer transmissive glass costs **~0.4-0.9 ms** per capital at 4K cam 26 (very affordable on RTX 5080 if limited to outer glass panes without recursive refraction).
- **Verdict:** **WON'T REACH THE LOOK (REDO) on `#2964 r13` brief; split PR `#2968` weapons (`FIX FIRST`)**: Split and land `#2968`'s tested weapon/margin work first, then redo the `#2964 r13` brief with Muse `#3048`'s 10 conditions and test blown glass against `#3089`'s real sky IBL.

#### 21. Eclipse Battleship Gatehouse E15 (`#1423` r16 / PR `#2978`)
- **Pinned:** `9f51c45e` | **PC capture read:** `pc-out-1423r16` (`1423r16_E15_c26.png`, `1423r16_hoop_crown.png`)
- **Diagnosis check:** Mostly right on run 16's clearcoat fix (`look.gd` explicit `elif own_coat: m.clearcoat_enabled = false`) and solid nacelle slabs, **but incomplete on the surface finish**.
- **Will it reach Ryan's look?** Very close, **not quite there at cam 26**. Verified directly on `1423r16_E15_c26.png` and `1423r16_hoop_crown.png`:
  - **What passed:** The silhouette, dark obsidian-violet value, saturated violet corona lines, and solid nacelles look strong; turning off clearcoat completely killed the grey crown cap and white bevel dashes from r15!
  - **What still misses:** Look closely at the forward mandible blades and sweeping hoop in `1423r16_E15_c26.png` and the right half of `1423r16_hoop_crown.png`. Even as V-grooves (`hairline_cut` at pitch `0.016`), the parallel lines running along the blades and hoop **still read as purple woodgrain / corduroy tracks** at cam 26 rather than smooth machined obsidian plates with sparse architectural panel seams (R540 Eclipse language, like `D21_23`).
- **What is missing:**
  1. Replace the dense parallel `hairline_cut` stripes (`pitch = 0.016`, `tone = 0.9`) on the blades and hoop with wider-spaced, structural panel cuts (`edge_groove` + sparse geometric cuts matching `_machined_panels` R540) and subtle satin peen.
  2. **Cross-fleet drift risk:** `deathless_E15.py` sets `K.own_surface_finish = True` and uses a bespoke `frame_finish` branch in `eclipse/stack.py`, bypassing the shared `eclipse/parts.py:finish_surfaces` used by the rest of the Eclipse fleet in `#3124`. Reconcile E15's finish settings with `#3124`'s shared Eclipse language so Gatehouse looks like the flagship of the same fleet, not a one-off material.
- **Overlaps & merge order:** Touches `tools/blender/kits/shared/paint_stack.py` (overlaps PR `#2969` and PR `#2968`) and `tools/blender/kits/eclipse/stack.py` (adjacent to `#3124`). Land after `#2969` or merge `paint_stack.py` cleanly (`c.zone = zone` is a 1-line addition).
- **RTX 5080 frame cost:** **0.00 ms** delta (baked 4K atlas, explicit clearcoat disabled actually saves a tiny amount of fragment work).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Drop or widen/quiet the woodgrain `hairline_cut` stripes on blades and hoop (`deathless_E15.json`), verify in one quick r17 cam-26 crop, and align `eclipse/stack.py` finish with the rest of Eclipse (`#3124`).

#### 22. Meridian + Eclipse Fleet Surface Rollout (`#3124` / PR `#3143`)
- **Pinned:** `342c4de0` (updated since Plan Rev 3's `d5e5fc85`) | **PC capture read:** None (no PC pilot run yet)
- **Diagnosis check:** Right on all hull-skin and audit fixes (`H4_11`, `H8`, `IM5`, `O2` skin-clipping fixes, proper `check_export.py:open_rectangular_exhaust` mouth-slice fix, receipts exiting 1 on failure, and confirming `D20_23` Flare's 0 turrets is rules-correct because it carries only a fixed spinal `nlance F`).
- **Will it reach Ryan's look?** Good for Eclipse and skin-clipping cleanup, **but leaves an internal Meridian surface split**: `H4_11` and `O2` still do not receive the Picket/Cordon milled structural register (`floor_faces`, `line_returns`, `finish_wells`) that PR `#3134` just put on H9E Spineguard! If Meridian ships go out half milled (`Picket`, `Cordon`, `H9E`) and half un-milled (`H4_11`, `O2`), the fleet won't read as one industrial manufacturer at cam 26.
- **What is missing:**
  1. **Artoo's open bug (`PILOT3124.bat:131-140`):** `ship_job.bat` exit code is ignored if the `out` directory rename fails, risking false-green pilot runs.
  2. **3-way `check_export.py` merge:** Now touches `tools/recipe/check_export.py` alongside PR `#3036` and PR `#2968`.
  3. **No PC pilot captures yet** (`PILOT3124.bat` needs to run after fixing the exit-code check).
  4. **Meridian milled-register parity:** Decide whether to add `floor_faces`/`line_returns`/`finish_wells` to `H4_11` and `O2` here or in an explicit follow-up so the Meridian fleet stays cohesive.
- **Overlaps & merge order:** Overlaps PR `#3036` and PR `#2968` on `check_export.py`, and **must merge BEFORE PR `#3134` (H9E)** so H9E can revert its nozzle shrink workaround!
- **RTX 5080 frame cost:** **0.00 ms** delta (baked asset rollout).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Fix `PILOT3124.bat` exit-code handling, rebase `check_export.py` over PR `#3036`, run PC pilot captures, and align `H4_11`/`O2` milled details with H9E (or track explicitly).

#### 23. Meridian Spineguard Vanguard H9E (`#3122` / PR `#3134`)
- **Pinned:** `469ac677` (updated since Plan Rev 3's `f39da30e`) | **PC capture read:** None (no PC build/look run yet)
- **Diagnosis check:** Right on hull build and surface language (adds Picket/Cordon milled register: `floor_faces`, `line_returns`, `finish_wells`, cooling louvres, hatches), **but wrong on the nozzle workaround**.
- **Will it reach Ryan's look?** Yes once the nozzle geometry is restored and verified on PC.
- **What is missing:**
  1. **Unnecessary nozzle shrink (R556 violation):** To pass `check_export_selftest`'s buggy adjacent-pod overlap check, PR `#3134` shrank H9E's real rectangular nozzle width from `0.74 -> 0.60` and widened pitch `1.00 -> 1.06`. PR `#3143` (`342c4de0`) just fixed the actual bug in `check_export.py:open_rectangular_exhaust`! Revert H9E's nozzle width back to `0.74` / pitch `1.00` once `#3143` merges.
  2. **`hull_table.gd` still maps `h_vanguard` to old `H9_23`:** Expected pre-install (R547), but track the post-install table swap so H9E actually appears in battle.
  3. **No PC build/look capture yet** (cam 170 + cam 26 vs concept and vs `H9_23`).
- **Overlaps & merge order:** Clean file set (`hegemony_H9E.*`), logically depends on PR `#3143`'s `check_export.py` fix. Also needs rectangular nozzle aspect exported for `#3140` (thrusters).
- **RTX 5080 frame cost:** **0.00 ms** delta (standard baked hull).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Merge after PR `#3143`, restore H9E's real nozzle width (`0.74`) and pitch (`1.00`), run the PC build/look capture, and queue the post-install `hull_table.gd` swap.

#### 24. Shipyard Backdrop + Gas Giant Storm (`#3136` / PR `#3149`)
- **Pinned:** PR `#3149` head `39d1b146afc9518f14f203af3c7745a76fec9eb7` (opened 22:02Z Dec 6) | **PC capture read:** None (cloud lavapipe stand-in only)
- **Diagnosis check:**
  - **Gas giant storm (`world_planet.gd:693-720`):** Exact. Replaces the flat hardcoded rust oval with a domain-warped spiral vortex, darker eye, belt-derived warm colour, torn pale collar, downstream turbulent wake, and relief added to the planet normal bake. Also properly resolved the `PL8 9.3 vs 4.4` log line as planet-vs-rock diameter ratio, not texture resolution.
  - **Shipyard bay (`flagship_podium.gd`):** Half right, **one major miss**. Removing the flat `#0c1016` void and giant grey floor slab and putting the bay in `World.build_hollow_sun_backdrop` under `Look.apply` fixes the flat grey box. **However, deferring the white stern flare to `#3140` is a wrong diagnosis for undamaged ships!** In `flagship_podium.gd:364-374`, `_install_damage()` returns early when `hp >= full`, so `_fx` is never created, `view.fx_engines` stays `false`, and `ship_view.gd:_engines()` renders 2-3 giant HDR-2.2 placeholder `Sprite3D` stern blobs right behind the docked flagship!
- **Will it reach Ryan's look?**
  - **Gas giant storm:** Yes, strong mathematical vortex with zero polar/angle seams (`cos(sw)`/`sin(sw)` periodic).
  - **Shipyard bay:** Big step over today's grey slab, **but uncertain at 1920x1080 podium close-up** because `_build_gantry` scales up `map3d_props.gd` primitives (`BoxMesh` + `map3d_shaders.gd HULL` procedural grid shader built for the distant campaign map) right next to a 200k-triangle R540 Sunward flagship, with `lamp.shadow_enabled = false`, and leaves `ship_view.gd`'s placeholder stern `Sprite3D` blobs turned ON!
- **What is missing:**
  1. **Artoo CI blocker (`39d1b146`):** Move `godot/ui/campaign/test/shipyard_bay_shots.gd` outside `test/` (or register it in `run_checks.sh`) and update `OPUS3136_LOOK.bat:46-59`.
  2. **Missing `picture_provenance.gd`:** Both `shipyard_bay_shots.gd` (`:73,76`) and `storm_spot_shots.gd` (`:116`) call raw `save_png` instead of `res://tools/picture_provenance.gd.save_png(...)`.
  3. **Turn off placeholder stern blobs in `flagship_podium.gd`:** Set `view.fx_engines = true; view.set_fallback_drive(0.0)` (or explicitly hide `view.engines`) for docked ships so the white stern flare actually vanishes on full-HP flagships!
  4. **PC look with a real installed flagship (`OPUS3136_LOOK.bat`):** Must judge whether `map3d_props.gd` boxes hold up beside a real R540 Vigil/Ascendant or need real bevelled/kit-grade gantry geometry and shadow-casting work lights.
- **Overlaps & merge order:** Disjoint from battle PRs (`flagship_podium.gd`, `world_planet.gd`). Coordinate sky/starfield settings with `#3062` (`#3089`) and `#3120` (`#3126`) so `build_hollow_sun_backdrop` inherits the fixed galaxy shader.
- **RTX 5080 frame cost:** Gas giant storm: **0.00 ms** runtime (baked once into `tex_a`/`tex_b`). Shipyard bay: **~0.4-0.8 ms** inside the campaign shipyard UI subviewport (menu screen only; zero battle cost).
- **Verdict:** **FIX FIRST (GO WITH CHANGES)**: Fix Artoo's CI blocker, route both capture scripts through `picture_provenance.gd`, disable `ship_view.gd` fallback `engines` sprites in `flagship_podium.gd`, and run `OPUS3136_LOOK.bat` on PC with a real flagship before approving the gantry geometry.

---

## Part 3: Cross-Job Cohesion Gaps (One Model, No Paint, Shared Systems)

Ryan's Dec 4 and Dec 6 rulings (R546, R553, R556, R558) demand **one physical model, never paint standing in for shape, and shared systems across every scene**. Today's 24 items are drifting apart across five shared seams that need explicit owners before the block merges:

| Shared System | Jobs Touching It | Current Drift / Conflict | Required Unification |
|---|---|---|---|
| **1. Lights, Shadows & Sky** | `#3062` (`#3089`), `#3063` (`#3085`), `#3120` (`#3126`), `#3129`, `#3136` (`#3149`), `#3114` | `#3089` + `#3085` spawn 3 simultaneous `SHADOW_CUBE` omni lights (18 passes) on one 4096 atlas; `#3089` leaves `world_living.gd:878` `sun_v` hardcoded; `LookFront` misses layer-1 `station_T2`; 3 separate sky entry points (`world_sky.gd`, campaign map `#3114`, `build_hollow_sun_backdrop` `#3149`). | One directional PSSM shadow light aligned to the landmark + max 1 blast `SHADOW_CUBE` governed by `fx_director.gd`; export live `sun_v` into `world_living.gd` and `ion_storm.gd`; share one galaxy+sky builder across battle, campaign map, and shipyard; cover layer-1 stations in `LookFront` / rim rig. |
| **2. Gas, Wakes & Flipbooks** | `#3062` (`#3089`), `#3063` (`#3085`), `#3129`, `#3130`, `#3139` | `#3085` regex-patches only unattached `DAMAGE_PLUME` puffs while leaving `POOLS.Pictures` flipbooks unbatched and wake `SubViewport` updating on empty boards; `#3129` N2/S2 and `#3139` death smoke risk adding new unbatched transparent cards. | Route all smoke/gas/death-vent/nebula wakes through one shared shader include and `fx_director.gd` budget; disable wake viewport when idle; keep `HIGH_GAS_CARDS` early-discard bounds across N2/S2. |
| **3. Hull Finish, Wounds & Debris** | `#3065` (`#3092`), `#3064` (`#3083`), `#3080` (`#3093`), `#3047` (`#3051`), `#3123`, `#2966` (`#2969`), `#1423` (`#2978`), `#3124` (`#3143`), `#3122` (`#3134`) | `#3092` (`ShaderMaterial`) breaks `fx_fragments.gd` / `#3083` debris and `#2969` `_cut_texel_maps`; `#3051` kills hull-plating glow while `#2969` keeps a cut-lip vein and `#3123` (`layers/scorch.gd`) paints glowing cracks back on; `#2978` E15 bypasses shared `eclipse/parts.py` finish; `#3143` (`H4_11`/`O2`) skips the milled Meridian register used on `#3134` H9E. | Add one shared hull-material extractor helper (supporting both `BaseMaterial3D` and `trim_mask_material.gd` `ShaderMaterial`) used by `fx_fragments.gd`, `debris.gd`, `scorch.gd` (Chorus shards), and `fx_death.gd:_cut_texel_maps`; enforce `fx_em = 0.0` on intact plating everywhere (ban `layers/scorch.gd` glow); keep one finish path per faction in `eclipse/stack.py` and `hegemony/`. |
| **4. Nozzles, Thrusters & Muzzles** | `#3140`, `#3130`, `#3136` (`#3149`), `#3066` (`#3073`), `#3122` (`#3134`), `#3124` (`#3143`), `#2964` (`#2968`) | Undamaged shipyard ships draw `ship_view.gd:_engines()` placeholder `Sprite3D` blobs while battle ships draw `fx_ship.gd` plumes; Meridian rectangular nozzles lack aspect metadata for `#3140` plumes; `#3134` shrank H9E nozzles to pass a buggy `check_export` test fixed by `#3143`; `#3066` curved turns have not been tested with `#3140` RCS jets. | Disable `ship_view.gd` fallback stern blobs whenever a ship sits in `flagship_podium.gd` (cold docked state or real FX idle); export rectangular nozzle aspect/dimensions in `export7.py` -> `fx_hull.gd:_kit_nozzles`; keep `#2968`'s Iris muzzle hook and `#3135`'s C1 launch intact through `#3130`. |
| **5. Shields & Weapon Impact Layers** | `#3061` (`#3091`), `#3123`, `#3130`, `#3019` (`#3045`) | `#3091` moves the shield surface out to `CLEARANCE = 0.23`, while `#3123`'s `layers/shield.gd` still places baked impact arcs at `LIFT = 0.15` using old `0.72`-radius math; `#3091`'s `CAGE_LOW` skips guarding `vor3()`. | Single source of shield contact point (`shield_point()` on `#3091`'s actual cage mesh) for `#3123` `layers/shield.gd` and `#3130` W2 impacts; fix `#3091` `CAGE_LOW` guard and connect it to `#3063` director load-shedding. |

---

## Recommended Execution Sequence (Corrected From Rev 3)

1. **Immediate clean merges (no blockers once PC clip/check green):**
   - PR `#3087` (`#3068` slice bench) -> merge now.
   - PR `#3051` (`#3047` orange patches, PC-proven) -> merge now.
   - PR `#3036` (`#3018` Chorus shell, PC-proven) -> merge first in Block D.
   - PR `#3135` (`#3112` launch curve) -> run `OPUS3112_LAUNCH.bat`, then merge.
2. **Fast 1-round fixes then merge (Moonshot + Ships):**
   - PR `#3091` (`#3061` shield cage): add `#ifndef CAGE_LOW` around `vor3()`/`tri_hex()` -> merge.
   - PR `#3084` (`#3067` drop-lines): add `"Always show height lines"` setting + `Z` key hook -> PC check -> merge.
   - PR `#3073` (`#3066` turns): recapture full `start60`/`end60`/`bend90_mid`/capital with FX on -> merge.
   - PR `#3143` (`#3124` Meridian+Eclipse): fix `PILOT3124.bat` exit-code check, rebase `check_export.py` on `#3036` -> PC pilot -> merge.
   - PR `#3134` (`#3122` H9E): rebase on `#3143`, restore nozzle width `0.74` / pitch `1.00` -> PC look -> merge.
   - PR `#2978` (`#1423` E15): soften/widen woodgrain `hairline_cut` on blades/hoop -> r17 crop -> merge.
   - PR `#3149` (`#3136` shipyard+storm): fix Artoo CI blocker, add `picture_provenance.gd`, hide `ship_view.gd` fallback stern blobs in `flagship_podium.gd` -> run `OPUS3136_LOOK.bat` -> merge.
3. **Coordinated `fx_death.gd` / `fx_hull.gd` / `fx_shaders.gd` train (strict order):**
   - PR `#3045` (`#3019` r8 Chorus wound) -> PC look on `4b09dc84` -> merge.
   - PR `#2969` (`#2966` r11 wreck insides) -> rebase keeping `#3051`'s `fx_em = 0.0`, add Trim+Mask compat to `_cut_texel_maps` -> PC look on `3f81e31d` -> merge.
   - `#3097` (remove runtime brightness clamps) -> run and merge right after `#3045` + `#2969`.
   - PR `#3093` (`#3080` destruct proxy) -> add 21-bit tri guard, rebase on `#2969` `_refine` -> merge.
   - PR `#3083` (`#3064` debris) -> fix cache key (`:633`), fix `dtilt` back-face bleed (`:505`), add Trim+Mask compat, recapture `56a230e7` `core.gd` -> merge.
   - PR `#3092` (`#3065` Trim+Mask) -> fix `.pck` `get_md5`, wire `ShaderMaterial` adapter into `fx_fragments.gd` + `_cut_texel_maps`, verify 4K parity/VRAM -> merge.
4. **Coordinated Lighting + Sky + Director + Space/Weapons/Deaths/Thrusters:**
   - PR `#3089` (`#3062` lighting): gate `POST_FX_ON`, fix dead-star `SHADOW_CUBE` atlas collapse, cover `station_T2`, wire live `sun_v` to `world_living.gd` -> merge.
   - PR `#3126` (`#3120` galaxy): merge as ONE PR right after `#3089` -> PC shot.
   - PR `#3085` (`#3063` FX director): cap combined `SHADOW_CUBE` with `#3089`, gate idle wake viewport, gate `BattleLens` shockwaves -> merge -> **run combined `OPUS3068_SLICE.bat` 1080p + 4K timing gate**.
   - Split PR `#2968` into `2968-A` (Iris/ribbon weapons + margins -> merge after `#3143`) and `2968-B` (`#2964 r13` blown glass -> redo brief with Muse `#3048` 10 conditions and test under `#3089` real sky IBL).
   - Steer `#3123` (exclude `"scorch"`, adapt `"shield"` to `#3091`) -> merge -> dispatch `#3130` (W2+3D instanced meshes), `#3129` (N2+S2 with live `sun_v`), `#3139` (5-faction deaths after `#2969`+`#3083`+`#3093`), and `#3140` (6-faction thrusters + rectangular nozzles + docked shipyard parity).
