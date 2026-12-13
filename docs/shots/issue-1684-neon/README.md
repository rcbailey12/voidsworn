# Issue #1684 Run 2: Hullbreaker Unbaked GLB Weight Trim and Panel Relief Lift (CPU Proof)

Status: **RUN 2 - PROOF, NOT FINAL** (CPU/headless analysis and unbaked pilot proof only; zero Cycles bakes, zero GPU captures, zero installs to `build/godot`). Ready for GPU review pilot and Ryan R547 verdict ahead of the single Hullbreaker final faction bake under R565 (`#3245`).

![Hullbreakers Issue 1684 Run 2 CPU Proof](hullbreakers_1684_r2_cpu_proof.jpg)

## What changed (shared Hullbreaker kit only)

All edits live in `tools/blender/kits/hullbreakers/` (plus the refreshed A16 unbaked death-seam fixture), avoiding overlap with open PR `#3235` (`corsair_A19.py` / `identity.py`) and PR `#2969` (`interior_kit.py` / `export7.py`) so every Hullbreaker hull (`C13s_23`, `C14s_23`, `C15s_23`, `C16s_23`, `C19_51`, `corsair_KB1CC`, `corsair_KF1`) inherits the improvements cleanly when the combined tree bakes once under R565:

1. **Continuous weld beads with zero hidden internal end caps (`tools/blender/kits/hullbreakers/plating.py`):**
   - Baseline `patchwork()` created 3 to 12 separate capped 5-sided `HP.rod()` cylinders per welded plate edge (6,013 individual rods = 120,260 tris on `A18`; 6,500 rods = 130,000 tris on `A19`, half of which were completely invisible internal end-cap discs buried inside the adjacent segment).
   - Replaced with `_weld_bead(...)`: one continuous watertight 3-sided rippled weld ridge per welded edge, bedded into the bevelled lap slope with only 2 outer end caps. Keeps real geometric weld relief for Cycles AO/normal bakes while trimming ~94k to ~102k hidden/sub-pixel triangles per escort.
2. **Watertight 4-sided domed rivet/bolt studs and deeper physical bevels (`tools/blender/kits/hullbreakers/parts.py`):**
   - Replaced 24-triangle 6-sided capped `rod(..., 6)` rivet/bolt cylinders (including buried foot caps) on `plate_slab`, `launch_tube`, `bow_launcher`, `bay`, and `claw_arm` with `_rivet_stud(...)` (5 verts, 5 faces, 6 triangles, closed manifold solid, matching `craft.py`'s existing `_stud` pattern). Cuts `C19_51` rivets from 74,304 to 18,576 tris (-75%) with zero silhouette loss.
   - Lifted `plate_slab` default `bevel` from `0.25` to `0.42` for bolder real 3D beveled seam relief on every physical armour slab (R558, zero painted-on detail, zero added triangles).
   - Aligned hooded `launch_tube` lip bolts with the hood offset, fixing 4 pre-existing `contact_check` gaps on `C19_51`.
3. **Shared paint stack relief lift and R416 interior tint (`tools/blender/kits/hullbreakers/stack.py`):**
   - Lifted capital/escort `LAYERS`: `panel_relief` `0.80 -> 1.35`, `patch_seam` `0.0011 -> 0.0015`, `seam_dark` `0.85 -> 0.90`, `edge_radius` `0.0018 -> 0.0022`, `grain` `0.12 -> 0.14`, `bump_distance` `0.0008 -> 0.0014`, `bump_strength` `0.55 -> 0.72`; `TROPHY['seam']` `0.0013 -> 0.0016`; balanced `CONTRAST_PILOT` (`seam_relief_boost` `1.65 -> 1.20`, `seam_dark_boost` `1.10 -> 1.06`).
   - Added `hull_bump_distance(length_world)` scaling `1.20x` on battle-barges (`>= 21.0`) while leaving craft (`KB1CC` / `KF1`) at their accepted `CRAFT_SIZE` (`0.004 / 0.95`) values.
   - Lifted `INSIDE_TINT` from `0.18` to `0.55` per R416 (Refs #1741) so Hullbreaker interior girders, holds, and magazines retain richer baked contrast through breaches and wrecks.
4. **Refreshed A16 unbaked fixture (`godot/fx/test/fixtures/C19_51_unbaked.glb.gz` and `.sheet.txt`):**
   - Rebuilt via `python tools/recipe/sheet_fixture_hash.py --bake` (CPU unbaked export; gzipped fixture shrank 1,765,318 -> 1,191,663 bytes, -32.5%).

## Measured unbaked GLB byte sizes and Godot death-cut timing

Environment: isolated TEMP (`PC_RUNNER_TEST=1`, `PC_GPU_MODE=none`), Blender 4.5.14 LTS, Godot 4.7.2 console headless.

| Hull | Sheet | Plain Unbaked GLB Before | Plain Unbaked GLB After | Byte Delta | Export Tris Before -> After | Godot `cut_worker_ms` Before -> After |
|---|---|---:|---:|---:|---:|---:|
| `C13s_23` | `corsair_A18` | 12,858,992 B (12.263 MB) | 5,342,304 B (5.095 MB) | -7,516,688 B (-58.45%) | 181,988 -> 71,652 (-60.63%) | 1,501.0 -> 562.1 ms (-62.6%) |
| `C14s_23` | `corsair_A19` | 14,531,104 B (13.858 MB) | 6,324,560 B (6.032 MB) | -8,206,544 B (-56.48%) | 205,818 -> 84,778 (-58.81%) | 2,650.8 -> 627.5 ms (-76.3%) |
| `C19_51` | `corsair_A16` | 10,646,364 B (10.153 MB) | 7,267,600 B (6.931 MB) | -3,378,764 B (-31.74%) | 150,544 -> 91,456 (-39.25%) | 1,635.4 -> 1,039.6 ms (-36.4%) |

Other Hullbreaker hulls verified on unbaked export (`check_export.py unbaked=1` PASS on all): `C15s_23` (`corsair_A17`, 4.418 MB), `C16s_23` (`corsair_A20`, 7.042 MB), `corsair_KB1CC` (1.066 MB), `corsair_KF1` (1.135 MB).

## Per-part-kind triangle breakdown (stage 4 built blend)

- **`C13s_23` (`corsair_A18`)**: total 183,400 -> 73,064 tris. `hull:plates` 132,320 -> 38,256 (-94,064 hidden weld caps/sub-pixel segments); `hull:rivets` 20,928 -> 5,232 (-15,696); `part:claw_arm` 2,856 -> 2,280 (-576); `part:engine` 10,060 (unchanged); `part:gun` 1,752 (unchanged); Interior Kit V2 rooms 8,704 (100% untouched).
- **`C14s_23` (`corsair_A19`)**: total 208,670 -> 87,630 tris. `hull:plates` 142,972 -> 41,036 (-101,936); `hull:rivets` 22,080 -> 5,520 (-16,560); `part:claw_arm` 5,712 -> 4,560 (-1,152); `part:bow_launcher` 3,398 -> 2,534 (-864); `part:tube` 2,500 -> 1,888 (-612); `part:engine` 9,060 (unchanged); `part:gun` 3,532 (unchanged); Interior Kit V2 rooms 11,216 (100% untouched).
- **`C19_51` (`corsair_A16`)**: total 161,980 -> 102,892 tris. `hull:rivets` 74,304 -> 18,576 (-55,728); `part:bay` 3,664 -> 1,792 (-1,872); `part:tube` 5,392 -> 3,880 (-1,512); `hull:plates` 12,312 (unchanged slab count, bevel 0.25 -> 0.42); `part:engine` 20,696 (unchanged); `part:gun` 14,156 (unchanged); Interior Kit V2 rooms 13,216 (100% untouched).

## CPU verification summary

- `build.py fit`: `corsair_A18` PASS (0 clashes across all 11 categories), `corsair_A16` PASS (0 clashes), `corsair_A19` matches baseline main (`SENSOR: 6`, `corsair_A19.py` untouched to avoid PR `#3235` conflict).
- `audit.py`: `A18` PASS (`problems: []`), `A16` PASS (`problems: []`), `A19` matches baseline main (`I1 floats 0.11`, untouched).
- `check_export.py ... unbaked=1`: PASS on `A18`, `A19`, `A16`, `A17`, `A20`, `KB1CC`, `KF1`; `check_export_selftest.py` PASS.
- `contact_check.py`: 0 new failed joins on `A18`, `A19`, `A16` (and 7 pre-existing gaps fixed: A18 52->51, A19 85->83, A16 239->235); `contact_check_selftest.py` PASS.
- `authored_interiors_check.gd`: PASS (`failures=0`) on `A18` (15,048 interior tris), `A19` (21,236), `A16` (37,180).
- `death_seam_check.gd`: PASS (`failures=0`, `machines_split=0`, `inside_outside_hull=0`) on `A18`, `A19`, `A16`, and `--a16-fixture` (`DEATH_SEAM fixture record fresh`).
- `sheet_fixture_hash.py --check` + `sheet_fixture_hash_selftest.py` + `stack_cover_selftest.py hullbreakers` + `tri_report_selftest.py` + `detail_check_selftest.py` + `check_em_dashes.js --cached`: ALL PASS.

Method (RULEBOOK 5.14): build sheets `docs/ship_pipeline/build_sheets/corsair_A18/`, `corsair_A19/`, `corsair_A16/` built via `tools/blender/r209/sheet_hull.py` and exported unbaked via `tools/recipe/export7.py unbaked=1`; no game manifest install, no Cycles bake, no GPU capture; budget numbers reported above; no build sheet files changed. Refs #1684.
