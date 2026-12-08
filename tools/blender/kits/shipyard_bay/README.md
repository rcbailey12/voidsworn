# Shipyard Preview Bay Kit (Issue #3296, R362)

Authored Blender parts for the SY-A shipyard repair bay (`godot/ui/campaign/flagship_podium.gd`), built in the ship part kits' hull finish (`tools/blender/kits/voidsworn/stack.py` through `tools/blender/kits/shared/paint_stack.py`) and exported to `godot/assets/shipyard/shipyard_bay_kit.glb`.

## Parts (17 meshes under `shipyard_bay_kit`)

- `bay_truss_unit`: modular flanged lattice girder bay (length 1.0 along Godot `-Z`, cross-section `0.26 x 0.26`) with L-angle chords, X-bracing, gussets, splice collars, bolts, and utility conduit.
- `bay_truss_joint`: bolted forged structural intersection node block (`0.34` cube with 6 socket collars and corner studs).
- `bay_keel_rail`: heavy slipway keel track girder (length 1.0 along Godot `-Z`, `0.26 x 0.26`) with twin worked-steel top skid rails, central lock channel, sleeper ties, and open diagonal side webs.
- `bay_walkway_panel`: ribbed anti-slip drydock catwalk decking (`1.0 x 0.09 x 1.0`) with beveled curbs, tread ribs, underside stiffening beams, and tie-down cleats.
- `bay_deck_pad`: armored foundation plinth under the cradle (`2.08 x 0.18 x 1.88`, top at `y = 0`) with bolted central pedestal collar, 4 corner clevis anchor pads at `(+-0.90, +-0.75)`, radial ribs, and forged inspection hatches.
- `bay_turntable`: geared ship cradle turntable (outer radius `1.35`) with 32-tooth slew ring, 8 radial forged keel chocks, underside strut lugs, and 4 caged amber rim marker lamps.
- `bay_pedestal`: tapered fluted cradle column (unit height 1.0 along Godot `+Y`) with bolted flange rings, 8 buttress ribs, and 4 hydraulic umbilical conduits.
- `bay_strut`: hydraulic diagonal cradle brace (length 1.0 along Godot `-Z`) with octagonal barrel, packing gland, machined piston rod, and clevis end knuckles.
- `bay_control_tower`: multi-tiered plated control tower (`0.68 x 4.0 x 0.88`) with cantilevered armored operations cab, recessed Sunward `VS.slit` lit observation windows, `VS.vent` heat louvers, `VS.hatch` base access door, power trunk, and rooftop penthouse.
- `bay_service_module`: 5-bay horizontal maintenance gallery (`3.42 x 0.52 x 0.58`) with transverse ribs, `VS.slit` lit gallery windows, `VS.vent` louvers, coolant pipes, and gantry clamps.
- `bay_roof_plate`: layered beveled overhead armor canopy (`1.06 x 0.14 x 0.96`) with box-beam stiffeners, gantry claw clamps, exhaust baffle slats, and rivet rows.
- `bay_crane_trolley`: overhead bridge crane carriage (`0.50 x 0.32 x 1.36`) with rail bogie wheels, foundry-bronze winch cowl (`sbronze`), grooved winch drum, drive motors, louvers, and front amber lamp.
- `bay_hoist_cable`: twin braided steel hoist lines with intermediate equalizer spreader blocks (unit length 1.0 along Godot `+Y`).
- `bay_crane_hook`: armored sheave pulley block with foundry-bronze cheek plates, twin grooved sheaves, swivel collar, and 4 forged docking grapple talons.
- `bay_beacon_amber`: caged forged amber running light fixture for the top back rail.
- `bay_beacon_red`: tall stanchion caged red warning beacon for the control tower rooftops.
- `bay_floodlight`: swiveled armored work floodlight with mounting yoke, heat-sink fins, glare hood shroud, and warm-white emitter lens aimed along Godot `-Z`.

## Finish and Export

- Repeating 1024x1024 PBR tiles (`bay_frame`, `bay_plate`, `bay_cradle`, `bay_trim`, `bay_dark`, `bay_crane`) are baked through `tools/blender/kits/shared/paint_stack.py` from `tools/blender/kits/voidsworn/stack.py`, then layered with seamless forged seams, rivets, brushed wear, and soot streaks (own work, CC0).
- Every solid part receives world-scale box UVs (`TILE_WORLD = 1.25`) and per-vertex BVH cavity AO + bevel edge wear in `COLOR_0` (`bay_wear`).
- Structural materials stamp `authored_look = 1`, `rim_soft = True`, `ao_light = 0.5` so `godot/render/look.gd` `Look.hull(mat, "voidsworn", true)` applies the ship finish and soft rim light.

## Rebuild Commands (via `tmo.bat`)

Bake tiles + export GLB (GPU):
```powershell
$env:PC_GPU_MODE='shared'; $env:PC_GPU_RAM_GB='4'; $env:PC_GPU_VRAM_GB='4'
& 'C:\Users\rcbai\Downloads\voidsworn_test\tools_live\4cbd3ac76977\pc\tmo.bat' 600 `
  'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- `
  --tiles-out <scratch_dir>\tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
```

Rebuild meshes reusing baked tiles (CPU):
```powershell
$env:PC_GPU_MODE='none'
& 'C:\Users\rcbai\Downloads\voidsworn_test\tools_live\4cbd3ac76977\pc\tmo.bat' 300 `
  'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- `
  --tiles-out <scratch_dir>\tiles --reuse-tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
```
