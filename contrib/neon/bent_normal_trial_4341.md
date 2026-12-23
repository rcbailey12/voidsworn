# Issue 4341: Godot 4.5+ Bent Normal Maps 2-Hull Trial Playbook

Refs #4341, Refs #4255.

## Goal

Validate native Godot 4.5+ tangent-space bent normal maps (`bent_normal_enabled` / `bent_normal_texture` on `StandardMaterial3D` and `BENT_NORMAL_MAP` in `godot/fx/fx_hull.gd`) on two gritty matte destroyer hulls before deciding whether to roll bent normals out across Sunward Crusade and Ashfall Hullbreakers:

- **Sunward Crusade:** `V15_37` (Harrow-class destroyer, recipe `tools/recipe/ships/voidsworn_S11.json`)
- **Ashfall Hullbreakers:** `C14s_23` (Mauler gutship destroyer, recipe `tools/recipe/ships/corsair_A19.json`)

## What Landed in This PR

1. `godot/render/look_bent_normal.gd`: Stateless optional loader that finds sibling `*_bent_normal.png` maps beside `*_orm.png`, `*_parts_orm.png`, `*_ao.png`, or `*_normal.png` via `ResourceLoader.exists(..., "Texture2D")` (PCK-safe, zero `No loader found` errors when absent) and binds them onto `StandardMaterial3D` / `ORMMaterial3D`. Supports `VS_BENT_NORMALS=0` for instant A/B comparison without moving files.
2. `godot/fx/fx_hull.gd`: Dedicated `exterior_bent_normal_code(see_through)` variant that wires `hull_has_bent_normal`, `hull_bent_normal`, and `BENT_NORMAL_MAP` (resetting to flat `vec3(0.5, 0.5, 1.0)` on interior back faces). All 51 existing hulls without bent normals keep bit-identical `EXTERIOR`, `exterior_alpha_code()`, and `_damage_code()` shaders so `BENT_NORMAL_MAP_USED` is never triggered unexpectedly and existing shader bank hashes stay intact.
3. `tools/recipe/bent_normal_bake.py`: Reproducible Blender 4.5.14 Cycles CPU bake helper that writes OpenGL tangent-space (`+X right, +Y up, +Z out`) `*_bent_normal.png` and `*_parts_bent_normal.png` maps plus a JSON quality report. Refuses to write inside `build\godot` unless `--allow-in-place` is passed explicitly.
4. `godot/fx/test/bent_normal_4341_check.gd`: Headless regression check (registered in `godot/tools/ci/godot_checks.txt`).

## Step 1: CPU Bake the 2 Trial Hulls (Safe Alongside Playtesting)

Run in PowerShell 5.1 from repo root. Defaults to `--device CPU`, so RTX 5080 stays untouched. Output lands in a private staging folder (`%USERPROFILE%\Downloads\voidsworn_test\bent_normal_trial\`), never modifying `build\godot`:

```powershell
$B = "$env:USERPROFILE\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe"
$SHIPS = "$env:USERPROFILE\Downloads\voidsworn_test\build\godot\assets\ships"
$TRIAL = "$env:USERPROFILE\Downloads\voidsworn_test\bent_normal_trial"

# 1. Sunward V15_37 (Harrow destroyer)
& $B -b --python-exit-code 1 -P tools\recipe\bent_normal_bake.py -- `
    --input "$SHIPS\V15_37\V15_37.glb" `
    --out "$TRIAL\V15_37" `
    --samples 64 --res 2048 --device CPU

# 2. Hullbreaker C14s_23 (Mauler destroyer)
& $B -b --python-exit-code 1 -P tools\recipe\bent_normal_bake.py -- `
    --input "$SHIPS\C14s_23\C14s_23.glb" `
    --out "$TRIAL\C14s_23" `
    --samples 64 --res 2048 --device CPU
```

Check each `<CODE>_bent_normal_report.json` before moving to `look_bench`:
- `coverage_pct` matches UV atlas usage (typically 35% to 75%).
- `fallback_texels` is low (< 5% of valid texels; deep closed cavities only).
- `mean_tilt_deg` sits around 10 to 30 degrees (non-zero cavity steering, not flat 0 deg and not noisy > 50 deg).

## Step 2: Wire Trial Maps Into a Private `look_bench` Copy (Never Mutate `build\godot`)

Once the RTX 5080 GPU window is open (and `gpu_go.txt` permits):
1. Copy `build\godot\assets\ships\V15_37` and `C14s_23` into a private `LB_FRESH=1` ship directory and copy the four baked PNGs (`V15_37_bent_normal.png`, `V15_37_parts_bent_normal.png`, `C14s_23_bent_normal.png`, `C14s_23_parts_bent_normal.png`) alongside their `*_orm.png` files.
2. Import the four PNGs as lossless Non-Color normal textures (or bind via `LOOK_BENT_NORMAL.apply_tree()` in a trial hook once #4337 finishes `look.gd` and wires `LOOK_BENT_NORMAL.apply(m)` in `_hull_apply`).
3. Run paired `look_bench` captures on `V15_37` and `C14s_23` at cameras `26, 60, 170`:
   - **Control (OFF):** `VS_BENT_NORMALS=0`
   - **Treatment (ON):** `VS_BENT_NORMALS=1` (default)

Example `look_bench` invocation against a private fresh checkout (wait for GPU slot and follow `docs/playbooks/pc_harness.md`):

```bat
set LB_FRESH=1
set LB_ARGS=--part fleet --fleet-skies world,boneyard --fleet-cams 26,60,170 --fleet-codes V15_37,C14s_23
set VS_BENT_NORMALS=0
set LB_RUN_NAME=bn4341_off
call tools\pc\jobs\look_bench.bat HEAD none

set VS_BENT_NORMALS=1
set LB_RUN_NAME=bn4341_on
call tools\pc\jobs\look_bench.bat HEAD none
```

Also capture a first-damage pair (intact frame vs 1-hit damaged frame at camera 26) to prove zero specular pop when `fx_hull.gd` swaps from intact `StandardMaterial3D` to `damage_material()`.

## Step 3: AO Floor Interaction Check (Opus Watch-Item)

`godot/render/look.gd` currently applies `V2["ao_floor"] = 0.4` via `ao_texture_channel` so deep hull recesses never crush to `#000000` (issue 3020 r5). In Godot 4.5+, bent-normal specular occlusion reads BOTH `AO` (cone aperture) and `BENT_NORMAL_MAP` (cone axis):

- **Check A (default `ao_floor = 0.4`):** Verify whether deep armor ribs and gun bays on `V15_37` and `C14s_23` lose fake sky sheen while keeping readable shadow-side shape (> 0% pure black crush).
- **Check B (optional tune test `ao_floor = 0.25` via `LOOK.tune`):** If `ao_floor = 0.4` leaves the specular cone too wide and dulls the bent-normal benefit, run one extra `look_bench` pass at `ao_floor = 0.25` and compare black-box share (`black_box_share.gd`) side by side. Keep the higher floor if any shadow pocket crushes to `#000000`.

## Ryan Evaluation Checklist (Before Promoting Past 2-Hull Trial)

Present side-by-side crops (max 720 px tall + full-size 1:1 close crops of armor recesses, turret bases, and engine ribs):
1. Do deep plating recesses on `V15_37` and `C14s_23` read noticeably more grounded and matte, with less fake sky glare?
2. Does first hull damage at camera 26 show zero visual pop on intact plating outside the wound?
3. Do shadow-side pockets stay clear of `#000000` crush under `ao_floor = 0.4`?
4. Is the VRAM / PCK footprint acceptable for a broader faction bake (2048 px BC5/RGTC = ~2.7 MiB VRAM per atlas vs 4096 px = ~10.7 MiB)?
5. If approved for fleet rollout: wire `LOOK_BENT_NORMAL.apply(m)` into `look.gd:_hull_apply()` (after #4337 lands) and register `exterior_bent_normal_code(false/true)` in `build_assets.gd` shader bank + `fx.gd:_warm_hull_adapters()`.
