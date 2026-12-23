# Issue 4341: Godot 4.5+ Bent Normal Maps 2-Hull Trial Playbook

Refs #4341, Refs #4255.

## Goal

Validate native Godot 4.5+ tangent-space bent normal maps (`bent_normal_enabled` / `bent_normal_texture` on `StandardMaterial3D` and `BENT_NORMAL_MAP` in `godot/fx/fx_hull.gd`) on two gritty matte destroyer hulls before deciding whether to roll bent normals out across Sunward Crusade and Ashfall Hullbreakers:

- **Sunward Crusade:** `V15_37` (Harrow-class destroyer, recipe `tools/recipe/ships/voidsworn_S11.json`)
- **Ashfall Hullbreakers:** `C14s_23` (Mauler gutship destroyer, recipe `tools/recipe/ships/corsair_A19.json`)

## What Landed in This PR

1. `godot/render/look_bent_normal.gd` + `godot/render/ship_view.gd`: Stateless optional loader wired directly into `ShipView._look_some()` before hull look/damage preparation. Resolves bent normal maps for BOTH shipped pooled `.scn` hulls (`res://gen/tex/<hash>_c.res` via `(hull_code, material_name)` after stripping Blender `.001`/`.002` turret suffixes) AND unpooled `*_orm.png` fixtures. Checks `VS_BENT_NORMAL_DIR`, `res://assets/ships/<code>/`, `res://assets/ships/bent_normals/`, and `res://gen/ships/<code>/` via `ResourceLoader.exists(..., "Texture2D")` (PCK-safe, zero `No loader found` errors when absent). Supports `VS_BENT_NORMALS=0` for instant A/B comparison and logs `[bent_normal] <code>: bound <N> material(s)` whenever maps bind.
2. `godot/fx/fx_hull.gd`: Dedicated `exterior_bent_normal_code(see_through)` variant wiring `hull_has_bent_normal`, `hull_bent_normal`, and `BENT_NORMAL_MAP` (resetting to flat `vec3(0.5, 0.5, 1.0)` on interior back faces). All 51 existing hulls without bent normals keep bit-identical `EXTERIOR`, `exterior_alpha_code()`, and `_damage_code()` shaders so `BENT_NORMAL_MAP_USED` never activates unexpectedly.
3. `godot/render/build_assets.gd` + `godot/render/test/shader_bank_manifest.txt`: Registers both opaque and alpha bent-normal exterior adapters plus all damaged, wreck, cold-wreck, and power-down derivatives in the pre-baked Vulkan shader bank (`236` total labels, `0` bank misses).
4. `tools/recipe/bent_normal_bake.py`: Reproducible Blender 4.5.14 Cycles CPU bake helper that strips Blender `.001`/`.002` duplicate suffixes (so `C14s_23_parts.001` turrets are baked with the parts atlas), validates `--code` as a safe filename stem (`^[A-Za-z0-9_]+$`), checks all resolved destination paths against `build\godot` unless `--allow-in-place` is explicit, and writes OpenGL tangent-space (`+X right, +Y up, +Z out`) `*_bent_normal.png` / `*_parts_bent_normal.png` maps plus a JSON quality and material-audit report.
5. `godot/fx/test/bent_normal_4341_check.gd`: Headless regression check (registered in `godot/tools/ci/godot_checks.txt`).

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
- `material_audit.unmatched_code_materials` is empty (`[]`), and `material_audit.parts` includes `C14s_23_parts.001` on `C14s_23`.
- `coverage_pct` matches UV atlas usage (typically 35% to 75%).
- `fallback_pct` (texels whose exterior geometry is buried behind overlapping plates/turrets and sees zero sky rays) is expected to be high on dense multi-layered ships (~50% to 75% on `V15_37` and `C14s_23`, verified by raw GLB raycasts); confirm `sky_visible_texels > 0` and that open exterior plating is baked cleanly rather than flat fallback.
- `mean_tilt_deg` over sky-visible texels sits around 10 to 35 degrees (non-zero cavity steering, not flat 0 deg and not noisy > 55 deg).

## Step 2: Run Paired `look_bench` Captures (Never Mutate `build\godot`)

Once the RTX 5080 GPU window is open (and `gpu_go.txt` permits; follow `docs/playbooks/pc.md`):

### Option A: Fast External Staging Trial (No `build\godot` Copy Required)
Point `VS_BENT_NORMAL_DIR` at `%USERPROFILE%\Downloads\voidsworn_test\bent_normal_trial` so `ShipView._look_some()` loads the baked PNGs directly for `V15_37` and `C14s_23` without touching `build\godot`:

```bat
set LB_FRESH=1
set LB_ARGS=--part fleet --fleet-skies world,boneyard --fleet-cams 26,60,170 --fleet-codes V15_37,C14s_23
set VS_BENT_NORMAL_DIR=%USERPROFILE%\Downloads\voidsworn_test\bent_normal_trial

set VS_BENT_NORMALS=0
set LB_RUN_NAME=bn4341_off
call tools\pc\jobs\look_bench.bat HEAD none

set VS_BENT_NORMALS=1
set LB_RUN_NAME=bn4341_on
call tools\pc\jobs\look_bench.bat HEAD none
```

### Option B: Imported Compressed Texture Trial (For Final Mipmap & VRAM Parity)
External `Image.load_from_file()` PNGs have no BC5/RGTC mipmaps; before final sign-off, copy the four PNGs into a private `LB_FRESH=1` checkout beside `V15_37_orm.png` / `C14s_23_orm.png` and import them with the exact normal-map settings used by `V15_37_normal.png` (never default headless import, which sets `mipmaps/generate=false` and shimmers):
- `compress/mode=2` (VRAM Compressed / BC5 normal map)
- `mipmaps/generate=true`
- `compress/normal_map=1` (Enable tangent-space RG normal compression)
- `process/hdr_as_srgb=false` (Non-Color linear data)

**Mandatory Bind Verification on Every ON Run:**
Confirm the `look_bench` log prints BOTH lines on the ON run (and neither line on the OFF run), and verify all expected exterior surface roles and material IDs bind cleanly (so an empty bind or skipped turret material can never masquerade as a valid A/B result):
- `[bent_normal] V15_37: bound 2 material(s)` (`V15_37_hull` and `V15_37_parts`)
- `[bent_normal] C14s_23: bound 3 material(s)` on split-turret exports (`C14s_23_hull`, `C14s_23_parts`, and `C14s_23_parts.001`), or `bound 2 material(s)` when parts share one material instance; glow and interior materials stay unbound.

Also capture a first-damage pair (intact frame vs 1-hit damaged frame at camera 26) to prove zero specular pop when `fx_hull.gd` swaps from intact `StandardMaterial3D` to `damage_material()`.

## Step 3: AO Floor Interaction Check (Opus Watch-Item)

`godot/render/look.gd` currently applies `V2["ao_floor"] = 0.4` via `ao_texture_channel` so deep hull recesses never crush to `#000000` (issue 3020 r5). In Godot 4.5+, bent-normal specular occlusion reads BOTH `AO` (cone aperture) and `BENT_NORMAL_MAP` (cone axis):

- **Check A (default `ao_floor = 0.4`):** Verify whether deep armor ribs and gun bays on `V15_37` and `C14s_23` lose fake sky sheen while keeping readable shadow-side shape (> 0% pure black crush).
- **Check B (optional tune test `ao_floor = 0.25` via `LOOK.tune`):** If `ao_floor = 0.4` leaves the specular cone too wide and dulls the bent-normal benefit, run one extra `look_bench` pass at `ao_floor = 0.25` and compare black-box share (`black_box_share.gd`) side by side. Keep the higher floor if any shadow pocket crushes to `#000000`.

## Ryan Evaluation Checklist (Before Promoting Past 2-Hull Trial)

Present side-by-side crops (max 720 px tall + full-size 1:1 close crops of armor recesses, turret bases, and engine ribs):
1. Do deep plating recesses and turret bases on `V15_37` and `C14s_23` read noticeably more grounded and matte, with less fake sky glare?
2. Does first hull damage at camera 26 show zero visual pop on intact plating outside the wound?
3. Do shadow-side pockets stay clear of `#000000` crush under `ao_floor = 0.4`?
4. Is the VRAM / PCK footprint acceptable for a broader faction bake (2048 px BC5/RGTC = ~2.7 MiB VRAM per atlas vs 4096 px = ~10.7 MiB)?
5. If approved for fleet rollout: keep `ShipView` wiring or fold bent-normal binding into offline `build_assets.gd` V4 ship bakes, and ship imported BC5 mipmapped `*_bent_normal.png` maps for approved factions.
