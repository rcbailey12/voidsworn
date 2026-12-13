# Shipyard Preview Bay Kits (Issue #3648, refs #3598, #3296, #3245, #2910)

Authored Blender parts for the 4 distinct zero-G SY-A orbital shipyard bays wired in `godot/ui/campaign/flagship_podium.gd`:

1. **Industrial Steel (`godot/assets/shipyard/shipyard_bay_kit.glb`, 15 parts):** serves Sunward Crusade (`voidsworn`, warm forge amber/bronze key and rim), Meridian Directorate (`hegemony`, crisp slate-steel / cool ice-blue precision lighting and beacons), and Ashfall Hullbreakers (`corsair`, smoky oxidized rust / hot salvage-orange lighting and beacons). Built by `build_bay_kit.py` + `parts.py` in Sunward Run 3B finish (`tools/blender/kits/voidsworn/stack.py` via `tools/blender/kits/shared/paint_stack.py`).
2. **Organic Growth Cradle (`godot/assets/shipyard/shipyard_bay_chorus.glb`, 12 parts):** serves the Chorus (`chorus`). Curved segmented organic chitin cradle ribs, sweeping overhead organic arches, calcified reef spines, cartilaginous root hubs, tiered brooding columns, rear nutrient incubator ridge, overhead carapace fronds, sinuous nutrient feeder tendrils, lower bio-polyp mooring blossoms, cantilevered sinew ligaments, hooded bioluminescent amber-olive spore-vein lanterns, and dorsal tending cilia (`parts_chorus.py`, metal=0.0, zero steel girders, zero Tyranid gore horror, zero neon green).
3. **Obsidian Monolith Dock (`godot/assets/shipyard/shipyard_bay_eclipse.glb`, 12 parts):** serves Eclipse (`deathless`). Sharp dark faceted obsidian phase-lock ring arcs, suspended overhead phase-bridge halos, hexagonal framing monolith bars, hovering octahedral grav-anchor nodes, towering beveled basalt/obsidian monolith pillars, floating zero-G grav-pylons, rear Archive telemetry monolith vault, cantilevered sunshade heat-shield baffles, segmented phase-lock emitter lances, overhead phase-calibrator crown, faceted pyramid alignment beacons, and collimated cold-violet inspection projectors (`parts_eclipse.py`, zero human steel walkways/trusses, zero green).
4. **Prism Kiln (`godot/assets/shipyard/shipyard_bay_glasswright.glb`, 13 parts):** serves the Glasswrights (`ithar`). Sculpted Venetian blown-glass kiln arches with seamlessly inset gold and cyan stained prism coves, curved overhead blown-glass vault bridges, twisted prism-lattice alignment ribs, optical astrolabe lens nodes, fluted kiln furnace spires, rear arched stained-glass refraction gallery, overhead pearl-nacre reflector vaults, braided spun crystalline filament tethers, cantilevered tuning-fork prism kiln pylons, double-arch blown-glass cantilever canes, overhead astrolabe kiln crown, cut-crystal refraction beacons, and sculptural hooded optical lamps (`parts_glasswright.py`, opaque pearl/prism shaders with `Transmission=0`, zero human industrial metal girders).

Zero gravity-based cradle plates, floor pedestals, or planetary winch/hook cranes exist in any bay: every docked ship floats free in open zero-G space with >= 0.20 bay units swept clearance across 360-degree dreadnought yaw at narrow and widescreen aspects.

## Industrial Steel Parts (15 meshes under `shipyard_bay_kit`)

- `bay_truss_unit`: modular flanged space-truss girder bay (length 1.0 along Godot `-Z`, cross-section `0.26 x 0.26`) with L-angle chords, X-bracing, gussets, splice collars, bolts, utility conduit, and aged-bronze clamp collars.
- `bay_truss_joint`: bolted forged structural intersection node block (`0.34` cube with 6 socket collars, aged-bronze band, dark bolt recesses, and corner studs).
- `bay_keel_rail`: orbital drydock mag-carriage perimeter spine rail girder (length 1.0 along Godot `-Z`, `0.26 x 0.26`) with twin worked-steel guide rails, bronze induction busbar, sleeper ties, and open diagonal side webs.
- `bay_walkway_panel`: perimeter zero-G mag-track service gantry panel (`1.0 x 0.09 x 1.0`) with bronze tether rails, beveled curbs, tread ribs, underside stiffening beams, and tie-down cleats (placed only on outer perimeter flanks and rear gallery, never across the open lower bay void).
- `bay_control_tower`: multi-tiered plated orbital drydock control tower (`0.68 x 4.0 x 0.88`) with cantilevered armored operations cab, Sunward Run 3B 6-part deeply recessed cathedral-foundry multi-tone smoked-glass viewports (`p3_sun_window`), `VS.vent` heat louvers, `VS.hatch` base access door, inward mounting bracket, power trunk, bronze/gold architectural accents, and rooftop sensor penthouse.
- `bay_service_module`: 5-bay horizontal zero-G telemetry and maintenance gallery (`3.42 x 0.52 x 0.58`) with transverse forged-iron ribs, aged-bronze band straps, 3 Run 3B recessed cathedral-foundry multi-tone viewports (`p3_sun_window`), `VS.vent` louvers, coolant manifolds, and rear gantry clamps.
- `bay_roof_plate`: layered beveled overhead radiation/micrometeorite baffle canopy (`1.06 x 0.14 x 0.96`) with box-beam stiffeners, bronze lip strakes, gantry claws, exhaust baffle slats, and rivet rows.
- `bay_welder_gantry`: zero-G overhead rail-mounted robotic orbital welder and hull-scanner rig (replaces gravity crane trolley, dangling cables, and pulley hook) with wrap-around locking truss bogies, aged-bronze rotary servo turret, rigid twin-link articulated manipulator boom, optical scanner pod, and dual splayed plasma-welder nozzles.
- `bay_umbilical_arm`: zero-G articulated rail-mounted umbilical and fuel/power servicing boom (anchored at origin, unit reach `1.0` along Godot `-Z`) with wrap-around truss clamp saddle, bronze manifold drums, 2-stage articulated truss arm, twin ribbed flexible conduits, hydraulic pitch actuators, and a 4-petal magnetic docking coupler head.
- `bay_mooring_pylon`: zero-G lower perimeter magnetic mooring and alignment pylon (replaces gravity turntable platter, pedestal, deck pad, and cradle struts) with bolted octagonal base, rear hydraulic dampers, twin aged-bronze electromagnetic field coils, burnished-gold alignment fins, recessed emitter slits, and a shoulder-mounted caged amber diagnostic marker lamp.
- `bay_outrigger_arm`: cantilevered lower space-truss outrigger bracket (anchored at origin, unit reach `1.0` along Godot `-Z`) with rail clamp collar, angled lower compression knee-brace, X-web bracing, bronze tie collar, and bolted octagonal pylon mounting pad.
- `bay_orbital_brace`: heavy diagonal corner space-frame truss gusset (length `1.0` along Godot `-Z`) with flanged chords, recessed dark web core, stiffener ribs, and bolted aged-bronze splice collars.
- `bay_beacon_amber`: caged forged amber orbital running light fixture for the top back rail.
- `bay_beacon_red`: tall stanchion caged crimson warning beacon for the control tower rooftops.
- `bay_floodlight`: swiveled armored work floodlight with bronze yoke arms, heat-sink fins, glare hood shroud, and warm-white emitter lens aimed along Godot `-Z`.

## Finish and Export (Sunward Run 3B Parity, #2910)

- Six seamless PBR tile sets (`bay_frame`, `bay_plate`, `bay_dark`, `bay_trim`, `bay_bronze`, `bay_gold`) are baked through `tools/blender/kits/shared/paint_stack.py` from `tools/blender/kits/voidsworn/stack.py` (`for_ship('V18_51')` hammered-iron & forged bronze/gold zones), layered with authentic seamless hammered forged-iron grain, brushed bronze/gold patina, and continuous micro-roughness/AO wear (zero texture-only hatches, louvres, seams, or rivets per R549; all structural seams and fasteners live in `parts.py`). Normal and packed ORM maps export strictly as lossless 512x512 PNG (`image/png`, RULEBOOK 3.14) via `export_image_format='AUTO'`, alongside 1024x1024 JPEG albedo tiles and a lossless 512x512 PNG window atlas.
- Recessed control-tower and gallery viewports use a 512x512 4x4 multi-tone emission atlas (`bay_window_atlas.png`) baked directly through `voidsworn/stack.py` `sun_window_nodes()` (`SUN_WINDOW_RAMP` and `SUN_WINDOW_GLASS`, peak linear emission `<= 0.70`, zero blue-over-green), exported on `p3_sun_window` with `hull_surface = 1` and `ps_glow = 1` so `godot/render/look.gd` preserves its smoked obsidian-bronze glass reflections and 3-tier warmth variation without bloom blowout.
- Every structural solid receives world-scale box UVs (`TILE_WORLD = 1.25`) and 9-ray 3D BVH cavity AO + bevel edge wear in `COLOR_0` (`bay_wear`); viewport glass panes keep explicit per-pane atlas UVs.

## Rebuild Commands (CPU)

Full tile + window atlas bake and GLB export (CPU):
```powershell
$env:PC_RUNNER_TEST='1'; $env:PC_GPU_MODE='none'
& 'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- `
  --cpu --tiles-out $env:TEMP\shipyard_tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
```

Rebuild Industrial Steel meshes reusing baked tiles (CPU):
```powershell
$env:PC_RUNNER_TEST='1'; $env:PC_GPU_MODE='none'
& 'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_bay_kit.py -- `
  --cpu --tiles-out $env:TEMP\shipyard_tiles --reuse-tiles --out godot/assets/shipyard/shipyard_bay_kit.glb
```

## Non-Industrial Faction Bays (Chorus, Eclipse, Glasswrights)

Built by `tools/blender/kits/shipyard_bay/build_faction_bays.py` (`parts_chorus.py`, `parts_eclipse.py`, `parts_glasswright.py`):

- Each bay synthesizes 6 torus-periodic seamless PBR material zones (1024x1024 JPEG albedo + 512x512 lossless PNG ORM + 512x512 lossless PNG normal) plus lossless 256x256 PNG emissive maps calibrated from `tools/blender/kits/{chorus,eclipse,ithar}/stack.py`, with zero texture-only construction seams, hatches, or rivets (R549 / R558).
- Every GLB export runs `build_bay_kit.verify_glb_image_formats()` to verify binary PNG magic bytes (`0x89 50 4E 47 0D 0A 1A 0A`) and `image/png` MIME on 100% of normal, ORM, and emissive maps (RULEBOOK 3.14).
- All `.glb.import` sidecars pin `gltf/embedded_image_handling=2` so Godot keeps embedded textures inside the imported scene without extracting loose image files into `godot/assets/shipyard/`.

Full bake and export of all 3 non-industrial bays (CPU):
```powershell
$env:PC_RUNNER_TEST='1'; $env:PC_GPU_MODE='none'
& 'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_faction_bays.py -- `
  --cpu --bay all --tiles-out $env:TEMP\shipyard_faction_tiles --out-dir godot/assets/shipyard
```

Rebuild one faction bay (`chorus`, `eclipse`, or `glasswright`) with optional Cycles inspection render (CPU):
```powershell
$env:PC_RUNNER_TEST='1'; $env:PC_GPU_MODE='none'
& 'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe' `
  -b --python-exit-code 1 -P tools/blender/kits/shipyard_bay/build_faction_bays.py -- `
  --cpu --bay chorus --tiles-out $env:TEMP\shipyard_faction_tiles --reuse-tiles `
  --out-dir godot/assets/shipyard --preview $env:TEMP\shipyard_faction_previews
```
