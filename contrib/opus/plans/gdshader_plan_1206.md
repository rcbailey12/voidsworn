# Real shader files for the export baker (issue 3081, Neon perf Bet A step 2 plan)

Written Dec 6 2026 on main 22d54397 by the issue 3081 Opus worker. Plan only: nothing here is converted yet. Step 2 starts
after the graphics slice lands, and the Board dispatches it (issue 3081 body; map
/mnt/project-files/board/1206/fx_graphics_overlap_map_1206.md). Owners below come from the open PRs' file lists on Dec 6
16:00 UTC; recheck them when step 2 is dispatched.

## 1. Why

- `godot/export_presets.cfg` has `shader_baker/enabled=true`, but the repo has 0 `.gdshader` files. Every game shader is
  a GDScript string compiled at run time, so the baker has nothing to bake (Neon, checked by the Board on fcbca24c).
- About 100 shader sources live as strings in 26 files (count of `shader_type` lines, bench and test scripts left out).
  Many are then patched at run time (defines, `String.replace`, `RegEx` and `_inject`), so the number of distinct
  compiled shaders in a battle is higher than the number of sources. Neon counted about 98.
- Unverified (docs site blocked from this cloud session): the Godot 4.5+ shader baker works on shader and material
  resources that are in the exported package. A code string built at run time is never seen by it. Wave 0 below proves
  this on our build before anything big moves.

## 2. Target shape

- One folder, `godot/shaders/`, with a subfolder per area: `fx/`, `hull/`, `world/`, `board/`, `map/`.
- One `.gdshaderinc` per shader family holds the body. Each variant the game really draws is a small `.gdshader` that
  sets its `#define` lines and includes the body. The baker sees every variant as its own file. Variants that differ
  only by `render_mode` (cull, fog) must be separate files, because render_mode cannot be a uniform.
- Hull: two static uber-shaders as Neon suggests, `hull/exterior.gdshader` and `hull/interior.gdshader`, each with
  `#define` variants for damage, fixed wreck, fog off, power-down, strain and glass pigment. These replace
  `fx_hull.gd _damage_code()` (regex patching of the painted material's code) and the power-down patches in
  `fx_death.gd`. Per-ship differences stay in uniforms, as `_exterior()` already does.
- `render/shader_keep.gd` stays the one runtime door: `ShaderKeep.of(code)` gains a twin `ShaderKeep.file(path)` that
  loads the resource. Constants keep their names (`const SPRITE := preload("res://shaders/fx/sprite.gdshader")`) so the
  checks that read shader text switch from `SH.X` to `SH.X.code` with no other change.
- Runtime string patching that remains after the move is a bug to report: `fx/fx_hull.gd note_late()` and the load
  bench's `SKEEP.seen` already name any shader built during play.

## 3. Inventory: every shader source, how it is built, who owns the file now

"Keep" = built through `render/shader_keep.gd` (one Shader per code for the session). "New" = a bare `Shader.new()`.
"Patched" = the code is changed at run time before compiling. Owners are open PRs (issue in brackets) that edit the file.

| File | Sources | How built | Owner now | Wave |
|---|---|---|---|---|
| fx/fx_shaders.gd | 23: DEATH_FLIPBOOK, DAMAGE_PLUME, DEATH_PARTICLES, SPRITE, IDLE_MOTION, STREAK, ORDNANCE_CORONA, RING, RIBBON, RCS_JET, TRAIL, CRAFT_TRAIL, SHARD, HIT_FRAGMENT, SHIELD, HOLE, MARK, INTERIOR, MELT_GLOW, TEAR, DISTORT, ECLIPSE_ARC, NULL_SLUG | fx.gd `_mat()` (keep via fx_hull `shared_shader`), defines SOFT and COMPAT prepended; scorch layer `patch_fx()` when on | PR 3045 (3019), PR 2969 (2966) | 2 |
| fx/fx.gd | `_mat()` keeper, no own source | Patched: defines + scorch | PR 3049 (3038), 2969, 2968 (2964), 3079 (3055), 3083 (3064); next 3063 | 2 |
| fx/fx_hull.gd | EXTERIOR (+ exterior_alpha), damage code | Patched: `_damage_code()` RegEx cull swap, `_inject()` into vertex and fragment, fog_disabled, fixed_wreck, scorch `hull_inside` | PR 3045, 3051 (3047), 3021 (3020), 2969, 2968 | 3 |
| fx/fx_death.gd | SLAG; power-down code | Patched: `SH.patch` power-down, strain, glass pigment (line ~4470) | PR 3045, 3049, 2969, 3079, 3083 | 3 |
| fx/fx_weapons.gd | DRIVE, STAR_BODY; weapon flipbook and body shaders | Patched: `_weapon_shader()`, `_weapon_body_shader()` build from DEATH_FLIPBOOK with `SH.patch` | PR 3021, 2968, 3079 | 2 |
| fx/fx_breach.gd | none (uses HOLE, MARK) | via fx.mat | 3045, 2969; Bet D 3080 hooks | 2 |
| fx/layers/rupture.gd | CHITIN, SURFACE (+ SECTION text injected into hull damage) | Patched into hull | PR 3045 | 3 |
| fx/layers/scorch.gd | patch text only | Patches fx and hull code | PR 3045, 3051 | 2 and 3 |
| fx/layers/debris.gd, pilot.gd | PLATE_SHADER, SEAM_TELL | keep via `shared_shader` | PR 3083 (3064) | 2 |
| fx/layers/core.gd, sparks.gd | CORE_BODY, SHADER | keep | none | 1 |
| fx/fx_special.gd | GHOST | keep | none | 1 |
| render/board.gd | FILL_SHADER, RING_SHADER, OUTLINE_SHADER (+ fill variants at line ~513) | keep | PR 3021, 3079, 3084 (3067) | 4 |
| render/line_style.gd | SHADER, QUAD_SHADER, MARK_SHADER, DOT_SHADER | keep | PR 3084 (3067) | 4 |
| render/ship_view.gd | none (RCS_JET from fx_shaders) | keep | PR 3073 (3066), 3084, 2968 | 2 |
| render/plan_ghost.gd | DEPTH_SHADER, LOOK_SHADER | keep | none | 1 |
| render/squadron_craft.gd, squadron_wing.gd | SKIN, CRAFT_TRAIL | keep | none | 1 |
| render/fx_conduit.gd | SHADER | keep | none | 1 |
| world/world.gd | TAIL, WISP, UNDERLAY, CLOUD, DUST (+ planet SPHERE/ATMO/RING and Hollow Sun disc, haze, lens via other files) | keep; CLOUD patched with `%NOISE%` | PR 3021; next 3062 | 4 |
| world/world_sky.gd | BAKE_HEAD (canvas bake), PANORAMA_SKY, SKY_HEADER + parts | keep; sky code assembled from parts | PR 3021; next 3062 | 4 |
| world/sky/hollow_sun_shader.gd | disc, haze, lens wrappers round world_shaders.gd DISC, DISC_HAZE, LENS | keep, assembled | none open (sky area: 3062 next) | 4 |
| world/world_shaders.gd | DISC, DISC_HAZE, LENS, ROCK | keep | none | 1 (ROCK), 4 (Sun parts) |
| world/world_living.gd | FOG, GAS, BOLT, BOLT_FLIP, DUST, WELL, INFALL, WRECK | keep; gas and fog built from parts (lines ~872, ~944); WRECK patched with `%NOISE%` | 3062 (no PR yet), then 3063 wake markers | 4 |
| world/ion_storm.gd | CARDS, FOG | keep | 3062 | 4 |
| world/nebula_hulls.gd | fog_disabled copy of ANY hull source | Patched: `replace("shader_type spatial;", ... fog_disabled)` | none open (3062 area) | 3 (becomes a hull variant) |
| world/blocker_visuals.gd | WRECK_SHADER with TIME frozen | Patched | none | 4 |
| world/world_planet.gd | ROCKY_SURFACE, ROCKY_CLOUDS, BOARD_SURFACE, BAKE_HEAD, SPHERE, ATMO, RING | keep via `shader()` | none | 1 (Bet C may delete the bake heads) |
| world/world_rocks.gd | ROCK_SHADER | keep | none | 1 |
| world/world_bake.gd | canvas bake code | New, patched (strips the header, line ~1053) | none | skip: Bet C deletes runtime bakes |
| ui/campaign/map3d_shaders.gd | 26: SKY, INFALL, STARPTS, NEB_SHEET, GLOW, PLANET, ATMO, ROCK, ORBIT, LANE, LANE_FLAT, RING, CLOUD, HALO, TERR, BH_DISC, BH_FRONT, BH_LENS, BH_SHADOW, HULL, SOLAR, RADIATOR, ROCK_HI, CLOUDS, BH_LENSED, THREAT (+ map_sky, dead_hull, briefing_world, hollow_rock builders) | New: `map3d_system.gd _sh()` per System, not kept (Neon: 14 identical dead_hull compiles in a boneyard) | none on these three files; PR 3079 (Bet B) edits map3d.gd | 1 |
| ui/campaign/map3d.gd, map3d_props.gd, map3d_system.gd | users of the above | New | PR 3079 on map3d.gd | 1 (after 3079) |
| bench/anchor_overlay.gd, world/planet_v2_shots.gd, world/shader_math_shots.gd, main/test_loading.gd | bench, look-dev and loading-screen helpers | New | none | skip: not on the player's path (main/test_loading.gd: check at wave 1 whether the shipped loading screen uses it) |

## 4. Order (each wave is one Opus worker job; the Board dispatches)

0. **Prove the baker on our build (any time, no owned file touched).** One free family, `render/plan_ghost.gd` (two
   small shaders), moves to `shaders/board/plan_ghost_*.gdshader`. PC: export with `g2_export.bat`, confirm the baked
   shader is in the .pck (export log and `--check-export`), and run the 3049/3055 load clock on the packaged exe with
   the load bench's shader watch on, before and after. Also record the full list of distinct shader codes one
   24-ship battle builds (`SKEEP.seen`): that list is the variant list for waves 2 and 3.
   Abandon Bet A's shader half if the packaged build shows no fewer first-use shader stalls for the moved family
   (Neon's bar: at least 3x fewer cold stalls once waves 1 to 3 are in).
1. **Free files (no open PR):** world_rocks, world_planet (not the bake heads), world_shaders ROCK, fx_special,
   fx/layers core and sparks, squadron craft and wing, fx_conduit, and the campaign map shaders (after PR 3079 lands, so
   Bet B's map3d.gd edit is not fought). The map shaders also stop compiling once per System.
2. **Effects shaders (after the lighting and wound lane 3021, 3045, 3051; wrecks 2969; Glasswright 2968; debris 3064;
   load 3049, 3055 and 3063 merged):** fx_shaders.gd families with SOFT and COMPAT as `#define` wrapper files, the weapon
   flipbook and body shaders as their own files instead of `SH.patch` chains, layer shaders (debris, pilot), and the
   scorch layer's `patch_fx` as a define. Shield: 3061 puts its new shield shader in its own file (overlap map); that file moves to `shaders/fx/` here.
3. **Hull uber-shaders (after wave 2 and after Bet D 3080 lands its hooks in fx_breach and fx_death):** exterior and
   interior with damage, fixed wreck, fog off, power-down, strain and glass pigment variants; nebula_hulls' fog copy and
   rupture's injected section become defines. Retire `_damage_code()`, `_inject()` for shaders and the power-down
   patches. This is the riskiest wave: it must be pixel-matched (look bench cam 26 and 170, every faction intact,
   wounded and dying; Neon look first, then Ryan's picture), and measured (Neon's bar: no more than 0.5 ms added to the
   4K scene_gate GPU median).
4. **World, board and lines (after 3062, 3063 and 3067 land):** world.gd, world_sky.gd and the Hollow Sun parts,
   world_living.gd and ion_storm.gd (keep the WAKE markers that nebula_wake_check.gd reads), board.gd, line_style.gd,
   blocker_visuals.gd.

After wave 4, any `Shader.new()` or `ShaderKeep.of(code)` left in game code (not bench) is either listed here with a
reason or moved. A check that fails on a new runtime shader string can come then, if the Board wants one; not before.

## 5. What each wave must show

- The same pictures: look bench before and after at cam 26 and 170 for what the wave moved, labelled with revision and
  stage (sheet built, installed in game).
- The package: `g2_export.bat` green (`--check-export` OK, 2-battle smoke 0 errors) and the export log's `pck bytes`
  line.
- The win: the packaged load clock and the load bench's late-shader names, before and after, on the same seed.
- Checks that read shader text keep passing (they move from `SH.X` to `SH.X.code`).

## 6. Not in this plan

- Battle-ready hull bundles (pre-baked looks, fx_hull analysis, shields, cuts): Bet A's other half, its own issue.
- World packs (Bet C) and the world bake shaders.
- Other dead files Neon listed for the package (gen/damage scenes it thinks unused, rebake s1/s2 atlases, old rock GLBs,
  portrait alts and sheets): not proven unused here; each needs its own load-path proof like issue 3081 step 1.
