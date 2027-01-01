# The ship recipe

GPU launches use `tools/pc/tmo.bat`: Blender and TRELLIS take one of two shared slots; stage 6's frame-time bench takes
solo automatically and releases straight after that run (R276). A solo waiter blocks new GPU work until both slots empty.
Every claim still waits for `gpu_go.txt` to say `GPU cleared`. Lane C stays code only. For a new timing script set
`PC_GPU_MODE=solo` before its tmo call. Never launch a GPU executable directly or claim a slot for the whole recipe.

Ryan, Nov 9 2026 (FINDINGS R150, R151): turn issue 209 rounds 1 to 5 into a repeatable recipe now, prove it on Ab5 (the C15s
Hullbreaker cruiser), then redo the concepts and run every ship through it. Parts are not one shared kit: every faction has its own
parts kit with its own shape language; only invisible plumbing is shared.

Every stage is one double-click file in `tools\recipe\` on Ryan's PC (it runs from Opus's clone or any clone of the repo). Each
asks for the ship id once (the concept's file name, for example `C15s_23`), writes into
`Downloads\voidsworn_test\recipe\<ship>\`, and ends with a plain PASS, FAIL or "done" line. Nothing is deleted. Heavy steps run on
the 5080; all tools are free and local.

**The method this recipe runs (binding; docs/playbooks/ships.md section 0 has each rule with its source, and section 2c the parts inventory, one detail level, the fit check and the massing check of R217 and R218):** active ship builds use procedural pure-NumPy/Blender Phase 1 build sheets that pass the concept sheet standard (R203); hand-built and kit parts, AI parts only through a reviewed
faction part library (R96 Q5); mandatory Stage-2 TRELLIS.2 AI shape-reference tracing is retired (never tracing `%B0%` and never shipping it), though the current `tools/recipe/3_trace_hull.bat` runner still requires Stage 2's `%B0%` GLB (`tools/recipe/2_shape_ref.bat`) before stage 3 starts for camera, slice and outline reference in stages 3 and 4 (`5_paint_bake.bat` requires `%B0%` only on non-sheet runs); paint from masks baked
from the ship's own geometry plus trim sheets and decals, colours sampled from the concept, the concept never projected
(R96 Q1); breakable by design with insides built through the whole hull (hidden until a piece breaks), rim bands and a dark inner
liner, ships blown apart unevenly by the faction's rule, never sliced (R98, R99 Q1, R186, R215); costs reported, never capped, against the measured scene gate
(R111). Each build writes docs/ship_pipeline/build_sheets/SHIP/manifest.json (part, route, kit id or library entry), and
run_all_checks compares it with the build sheet (R214).

**Must already be on the PC before the first run** (the recipe does not install these): Blender 4.5.14 at
`Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\`, Godot 4.7.2 (the console build) at
`Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe`, and, for stage 2 (`2_shape_ref.bat`, still needed before running `3_trace_hull.bat`), the TRELLIS.2 venv at
`Downloads\trellis2\code\venv\`. Pillow and scipy go into Blender's own python on the first run of any stage (`env.bat`, before
stage 1 writes the concept).

**Every stage stops on its own failure** (Muse's check of round 6, condition 4; R158): each step's output or its own success line in
its log is checked, the stage prints `Stage N FAILED: ...` with the log to read, and exits non-zero. No stage prints "done" after a
failed step. Stage 2 fails when the shape reference (`%B0%`) is still missing; the current `3_trace_hull.bat` wrapper still refuses to start without `%B0%` even on sheet ships (used as camera/slice/outline reference in stages 3 and 4, never traced), while `5_paint_bake.bat` refuses to start without `%B0%` only on non-sheet runs; stage 4 fails when
the build is not written, when the audit lists any problem or any part across a break line, or when the audit's self-test lets a
broken build through; stages 3 and 4 report the outline overlap and never stop on it (stage 4 still makes the clay close-ups first, so the
shape can be judged); stage 6 fails when the LOD export or the Godot bench does not finish; stage 7 as below. Set
`RECIPE_NOPAUSE=1` to run any stage from a queue job without the key press at the end.

**env.bat reads the ship file with `for /f` lines whose whole command is wrapped in one more pair of quotes** (issue 587
finding 1, issue 592): cmd strips the first and last quote of a quoted command, so without the extra pair the python path and
the script path broke apart and HULL, CELL and CODE came back empty on the PC. Every launcher that reads the ship file this way
(env.bat and stages 3, 4 and 5) keeps the extra quotes.

| Stage | File | What it does | Output | Time on the PC |
|---|---|---|---|---|
| 1. Concept in | `1_concept_in.bat` | reads the concept the ship json names (`concept`; a new ship without a json: `docs\ship_pipeline\concepts\<ship>.webp`, then starts the json from the template and asks the faction), writes it square with its outline as alpha (`ship.py concept`: its own alpha, else the build sheets' rule: luminance over 28, closed, holes filled, the largest shape) | `concept.png` | seconds |
| 2. Legacy shape reference | `2_shape_ref.bat` | Mandatory Stage-2 TRELLIS.2 AI shape-reference tracing is retired in favor of procedural pure-NumPy/Blender Phase 1 build sheets (never tracing `%B0%` and never shipping it). However, the current `3_trace_hull.bat` wrapper still requires `%B0%` to exist before stage 3 starts even for sheet ships, for camera, slice and stage-4 outline reference (`b0.npz`), and non-sheet stage 5 runs also require it. TRELLIS.2 turns the concept into one whole-hull mesh using the concept squared with no cut-out when the concept has no alpha (`ship.py concept ... raw`) so TRELLIS.2 removes the background itself | `bakeoff\<ship>_trellis.glb` | 2 to 4 min |
| 3. Build-sheet hull and outline overlap | `3_trace_hull.bat` | active ship builds use procedural pure-NumPy/Blender Phase 1 build sheets and are never traced or tuned (below), though this wrapper still requires `%B0%` from stage 2 before starting and dumps/slices `b0.npz` for camera fit and stage-4 `outline_battle.py` reference (`ref=b0.npz`). For historical non-sheet hulls only: tunes the hull module's numbers (`tune5.py`). Scores the outline at the concept's own camera, then the outline per third and the inner edge check (`outline_thirds.py`; `standing.py outline`). The overlap is reported against the ship json `outline_gate` and `outline_third_slack`; it is not a pass bar (RULEBOOK 5.8) | `sil\sil_<cell>.png`, `sil\outline_thirds.json`, the reported overlap | seconds (sheet) or 10 to 25 min (legacy tune) |
| 4. Faction parts kit | `4_parts_kit.bat` | builds the hull with the faction kit's parts at the ship's sockets, audits it (`audit.py`: nothing floats, nothing crosses the build's own break lines, no gun aimed backward or into the ship against its mount normal), proves the audit can fail (`audit_selftest.py`: six broken copies refused, each for its own reason, a build with no longitudinal seam not refused for that alone, and on a build that marks part kinds a machine moved onto a seam refused and a structure part not); for a ship built from a build sheet it first proves the build contract (`sheet_contract_selftest.py`, below), re-scores the outline overlap and the per-third and inner edge checks with the parts on, scores the outline from the second camera (`outline_battle.py`: the game battle camera at r 170 and the studio battle camera, against the B0 shape reference), renders clay close-ups at the concept camera | `build\<cell>.blend`, `audit.json`, `sil\outline_thirds.json`, `sil\outline_battle.json`, `clay\` | about 5 min |
| 5. Paint bake | `5_paint_bake.bat` | `"bake": "stack"` (a ship built from a build sheet, A16 the first; issue 601): the faction kit's paint stack, `bake_sheet.py` (below, "The paint stack for sheet ships"); a faction whose kit has no stack yet goes the `"none"` way and the stage says so. `"bake": "none"`: nothing is baked, stage 4's build goes on unpainted and stage 7 writes an unbaked test export. Otherwise the bake script named by the ship json's `bake` (`bakeAb6.py` for C15s_23; it builds whichever hull module `hull` names, so any ship whose hull module follows `armA5` to `armA7` uses it; a ship with its own bake names it there): the faction paint and the shape reference's grime baked to atlases (hull albedo, ORM, detail normal; parts albedo, ORM), renders at the concept camera (studio and concept light), the fixed views (top and below, the underside still) and the far side (starboard, `side_s`, on request in `render.py`), weapon close-ups, the concept and model blink sheet (`blink.py`), then the standing paint, licence and light checks | `<cell>.blend`, maps, `r\`, `close\`, `bow_blink.gif` | 30 to 40 min |
| 6. LOD | `6_lod.bat` | an analysis product (issue 592): the hand LOD chain (lod0 to lod3 sharing one set of atlases, small parts drop out by size; the reduced levels are cleaned of the zero-area faces the decimate leaves, so they import whole) and the Godot cost bench (twenty copies, 1080p and 3D at 4K) at the ship's own class length (`length=` from the ship json, or its build sheet). The game ships stage 7's export and loads no hand LOD chain (the game's importer makes Godot's own mesh LODs at import, R411, issue 1678); lod0 is that same geometry, so the bench's lod0 numbers are the shipped mesh's in the studio scene. The binding cost is the #207 scene gate on the installed ship (RULEBOOK 3.9). Costs are reported, never capped (R111) | `glb\<cell>.glb`, `godot\` | about 3 min |
| 7. Game export | `7_export.bat` | runs every standing ship check (`standing.py all`), then writes the game's ship folder from the baked ship and the ship json, with no hand steps: the ship glb with a node per hard point, the 2048 map set and `manifest_entry.json` with the point counts. Then reads the glb back and checks it: FAIL when any required point is missing (a weapon slot, an engine, a hangar mouth, the core, the braking and boarding origins), the breach count for the class and faction is wrong, a hard point is off the mesh, or the manifest entry disagrees. Then proves the check can fail (every broken copy must be refused, each for its own reason). Details below and in `HARDPOINTS.md` | `recipe\<ship>\export\<code>\` | about a minute |

Ryan's review rounds sit after stage 3 (shape), after stage 5 (weapons and paint, the close-up and paint sheets) and after
stage 6 (cost). Opus builds the sheets from the stage outputs (`tools/blender/r209/sheets7pc.py` since round 7: the battle camera
first, then paint region by region, the bow with the outline per third and the inner edge check from `outline_thirds.py`, the far
side, weapons, overview and the firing capture).

## Ships built from a build sheet (issue 592; RULEBOOK 0.9, R225)

An approved build sheet (ships.md step D) is the ship's design: its masses, part builders, mounts, seams, insides, hard points
and class length are decided there once, and the recipe reads them; it never keeps a second copy. The ship json names the sheet
(`"sheet": "corsair_A16"`, the design file `tools/blender/build_sheets/ships/<sheet>.py`) and the hull module `sheet_hull`
(`tools/blender/r209/sheet_hull.py`), and carries only the game ids, the concept and the recipe settings: no parts list, no
`length_world`, no tune. Worked example: `tools/recipe/ships/corsair_A16.json`.

How the sheet feeds stages 2 and 3 without losing its design: mandatory Stage-2 TRELLIS.2 AI shape-reference tracing is retired
in favor of procedural pure-NumPy/Blender Phase 1 build sheets (the sheet is the hull and never traces `%B0%`, and `%B0%` is
never shipped). However, the current `tools/recipe/3_trace_hull.bat` wrapper still unconditionally requires `%B0%` from stage 2
(`tools/recipe/2_shape_ref.bat`) before stage 3 starts even for sheet ships: stage 3 dumps and slices `%B0%` into `b0.npz` so
stage 3 can fit the concept camera when the json has none (the sheet's own beauty camera is in another format) and stage 4
(`4_parts_kit.bat`) can pass `ref=%JOB%\b0.npz` to `outline_battle.py`. Stage 3 does not trace or tune the sheet: it skips
`tune5.py`, builds the sheet hull through `sheet_hull` and reports its outline overlap, so stages 4 and 5 find the same records
as for any ship. Only stage 5 (`5_paint_bake.bat`) skips the `%B0%` requirement on sheet runs (requiring `%B0%` only for
non-sheet ships). Every stage that builds (stage 3's outline dump, stage 4) builds through `sheet_hull`, so they all see the
same ship.

The build contract (`tools/blender/build_sheets/contract.py`) turns the built sheet scene, in place, into the scene the recipe
reads, one authority per datum:

| Datum | The sheet writes it | The recipe reads it |
|---|---|---|
| units | world units, the design origin | length one: every mesh scaled by one over the model's length (the outside's x extent), same origin |
| class length | the design file's `LENGTH` | scene `r209_length_world` (export7, the manifest entry); `ship.py get length_world` reads the sheet too (stage 6) |
| hull thickness | the hull loft's solidify modifier `shell` | the same modifier, named `skin`, thickness scaled |
| insides | `inside=True` objects (decks, bulkheads, rooms) | role `interior`, visible to the render and the export |
| hull and parts | role `hull` (masses, plates); any other role is a part; one object per part and material, sharing `grp` | export7 joins role `hull` as the hull surface; the audit holds a part by its `grp` |
| seams | `K.break_line`: kind `trans` at x with its plan path of (x, y); kind `long` along a path of (x, z), as many as the sheet needs, each inside one compartment (issue 618: E11 peels its dorsal tiers and its crescent layers) | `r209_t_lines` (x), `r209_t_paths` (the plan paths, read by the audit and written into the GLB seams); `r209_l_lines` = one [mean z, min x, max x] per longitudinal seam (the audit tests every one, the export writes every one), and `r209_l_line` = the first, or [], for the older one-seam readers; a longitudinal seam whose span runs across a transverse seam is refused by name |
| part kinds | each part's objects: `part_kind` and `machine`, from the faction kit's `MACHINES` | unchanged: the stage 4 audit (R226) |
| guns and launchers | the kit's fit records: muzzles, barrel aim, bore, mount normal, the slot letter and weapon (a fixed spinal weapon too: its aim and bore, issue 618) | `r209_hp` muzzles, slot = the Godot slot index of that weapon and arc; a weapon and arc the Godot rules table lists more than once (Eclipse `gauss T` twice) deals the sheet's mounts of it over those slots in build order (the first mounts to the first slot), refused by name when there are fewer mounts than slots or no slot (`contract.slot_map`); `r209_guns` |
| turrets | pivots `<id>_turret` with their turning meshes as children (R219) | the same hierarchy; the pivot's slot becomes the Godot slot index |
| engines | `K.engine`: the bell exit centre and its radius | `r209_hp` engines: aft, at the open bell's centre (stage 7's bell check) |
| core, breach, rcs, board, bay | `K.point` rows (a bay with its launch `dir`) | `r209_points` and `r209_hp` bays. Export7 uses the build's points instead of placing its own: each side point goes onto the hull side within 0.04 of where the sheet put it (a breach anchor also 0.03 clear of every part), and how far each moved is in the export json; the breach count must still be the class and faction count |

`tools/recipe/sheet_contract_selftest.py` (stage 4, every sheet ship) rebuilds the sheet and proves each row: the outside is one
length long, the length, seams, muzzles and slots, turret pivots, engines, insides and hull thickness are the sheet's, and a
ship whose weapon list lacks a sheet weapon, or a longitudinal seam across a transverse seam, is refused by name; every
longitudinal seam reaches `r209_l_lines` at its own height and span, and every Godot weapon slot has muzzles of its own. A sheet ship
is painted by its faction kit's paint stack (`"bake": "stack"`, below), or carries `"bake": "none"` until its kit has one;
`bakeAb6.py` refuses a sheet hull rather than add C15s's break structure to it.

### Visible weapons match the rules (issue 676, R241)

`tools/blender/build_sheets/weapon_match.py` runs before any sheet render or recipe conversion. It reads the ship's slots
and each weapon's kind and shots from `godot/rules/data/tables.json`. It rejects missing or extra weapon parts, incompatible weapon kinds,
muzzles away from their own weapon mesh, wrong facing or turret arcs, and turning parts outside their turret node.
Multiple mounts may share a slot when their kind, mount, barrels and size match and every mount fires on every volley
with the game's rotating muzzle order. This implements Ryan's R241 refinement allowing cohesive shared batteries.
The contract uses these same registered muzzles for `hp_w<slot>`; `sheet_contract_selftest.py` proves their positions and
slots survive conversion. Stage 7 still reads back the GLB and checks its hard points and turret hierarchy.

Run `build.py -- <sheet> <out> match` inside Blender to check one ship without rendering. Every build writes
`<sheet>_weapon_match.json`; publishing carries its slot/mount table as `weapon_match.json`. The plain Python
`weapon_match_selftest.py` plants faults for each rule; `run_all_checks.js` runs it through `weapon_match_tests.js`.
For CPU-only review renders on Windows set `SHEET_DEVICE=CPU` before running `build.py`. An unpainted sandbox proof
uses the stage 4 build unchanged at stage 5, exports the stage 6 LOD chain, then runs the stage 7 unbaked export and
readback/self-test. It does not replace the faction's queued paint bake or the measured scene gate.

Every review picture is stamped at its save step by `tools/picture_provenance.py` (Godot uses
`godot/tools/picture_provenance.gd`): its name, full source commit in the `.provenance.json` sidecar, short revision on the
picture, working-change digest when needed, stage (`sheet built`, `paint proof`, `installed in game`, or `cloud direction check`) and UTC date.
The stage 6 LOD studio preview is `paint proof`; only captures of the installed game say `installed in game`. Every save
names its stage (issue 1567: no default); a Godot capture passes `capture_stage()`, which says `cloud direction check`
for the compatibility renderer, a software GPU (cloud lavapipe) or any placeholder hull.
Sheet helpers read stamped inputs and keep their source revisions, including both sides of a comparison; they refuse
unstamped captures rather than relabel old files. The sidecar preserves the corner pixels hidden by the strip, so sheet
measurements use `open_picture`/`Review.open` and retain their original alpha and dimensions. Keep each review picture and
its sidecar in the PR and link by relative repo path. The PC runners can copy linked, stamped files from the run's `shots`
folder and rewrite those links; before committing they refuse PC/web picture links, missing stamps, altered pictures, and
picture/sidecar pairs absent from the staged PR tree. Rerun a capture with its source revision to replace missing evidence.

## The paint stack for sheet ships (issue 601; ships.md section 0 item 2)

**Authored look and AO light (R411, RULEBOOK 5.18).** A faction's stack moves to `authored_look = 1` in its material extras,
calibrated to the single battle light rig, the next time that faction is baked or repainted; from then look.gd's READ lift no
longer touches those hulls, so the stack's own colours must hold the faction's brightness band at camera 170. The game sets
`ao_light_affect` on every hull from the faction's READ `ao_light` (issue 1679), so the stack's baked cavity and seam AO in
the ORM map shows under the key light: do not paint extra darkening into albedo to fake it.

The method is R96 Q1, binding: procedural materials driven by masks baked from the ship's own geometry, plus a trim sheet and
decals; colours may be sampled from the concept; the concept picture is never projected onto the ship; only CC0 textures (RULEBOOK 5.13: the
Hullbreaker trim sheet and decals are own work, drawn by the stack and dedicated CC0). It is written once per faction kit and every sheet ship of that faction uses it (R218; RULEBOOK 0.9,
R225: one home per fact):

| Fact | Its one home | Read by |
|---|---|---|
| where each colour zone sits on the ship | the build sheet: each object's material is its zone (soot, soot2, rust, iron, blood, pale, violet, lilac, steel, dark, dish, warhead, brass; glow, ember, light glow) | the stack, per object |
| module families and surface duties, including panel, structural band, edge metal, machinery and recess | `tools/blender/kits/<kit>/stack.py` `MODULE_TONES`, `HULL_FAMILIES`, `PART_FAMILIES` and `SURFACE_DUTIES` | `kits/shared/paint_stack.py` |
| each zone's finish: concept palette, rust, grime, wear, scuffs, rivets, roughness and metal | the faction stack's `CONCEPT` and `ZONES` (`sample_concept()` repeats the colour sampling) | the shared stack |
| the layers' sizes in ship lengths (mask reach, rivet pitch, scuff tile, rust streaks) | the faction stack's `LAYERS` | the shared stack |
| the trim sheet and the decal art | drawn by the faction stack (`trim_sheet()`, `decal_atlas()`), written to the job's `textures\` with a licence line each (CC0, own work) | the shared stack; `standing.py licences` |
| where decals go | rules in the faction stack's `DECALS` (station along the ship, height band, face, size), placed on each ship's own surfaces by ray cast | the shared stack (`place_decals`, reported in `CELL.json`) |
| glow colours (engine throat and bell lining, running lights) | `godot/fx/faction_looks.json` (the game's own: `engine`, `accent`) | the faction stack's `glow_material` |
| paint light gain, the battle-lift reader and colour conversion (`LIGHT_GAIN`, `battle_lift`, `lin`, `lin_raw`) | `tools/blender/kits/shared/paint_colors.py`; palettes, lift compensation and hue boosts stay in each faction stack | all four faction stacks |
| the battle albedo lift (R227) | the game (`godot/render/look.gd`); the paint is not lifted | `paint_sheet.py` applies it only to preview the game's read |

`tools/blender/r209/bake_sheet.py` (env.bat sets `BAKE` to it when the ship json says `"stack"` and the kit has `stack.py`):
1. builds the sheet through `sheet_hull` and the build contract, the same ship stage 4 audited;
2. unwraps two atlases (hull, parts; smart projection and a tight pack: a sheet hull is many thousand small islands);
3. bakes the masks per atlas from the ship's own geometry into `CELL_hull_masks.png` and `CELL_parts_masks.png`: R ambient
   occlusion at a short reach (cavities), G convex edges (bevel normal against the face normal, occluded corners removed),
   B ambient occlusion at a long reach (grime). The hull is baked with the parts in place and the parts with the hull in place;
4. builds one procedural material per (zone, atlas). R318 picks a family for the module first. Hull modules follow the sheet's
   joints, and fittings take one family across the whole authored assembly, including mounts and turning pieces. The sheet's
   zones identify surface duties within that family. Each stack sets the small value step sampled in ship space. Strong lilac
   and metal accents follow their authored bands. Hullbreaker shell armour changes colour across irregular repair and trophy
   seams. The ship-frame panel pattern belongs to the hull atlas. The Navy's modelled slabs use their own gaps and take a
   single tone per connected plate, within 8 percent in linear value. Bands use their authored joints. Fittings use the joints,
   bevels and clearances built into each piece.
   Fine grain, trim-sheet scuffs and any fastener rows repeat at the same scale on the hull and fittings (R224). Hegemony and
   Hullbreaker coats use a wider satin roughness range on clean surfaces, with rougher sheltered faces and directional
   residue below overhangs. The coating, fine grain and scuff layer all contribute to the roughness map. Broken wear follows
   the convex edge mask, and handling scuffs polish exposed collars and similar fittings. Both expose lighter, smoother,
   more metallic material over the paint. Hullbreaker oxidation and soot stay rough and the rust and trophy colours follow
   their own masks;
5. bakes albedo, ORM and a detail normal for both atlases. The normal uses the same layer height for hull panels and fittings,
   so wide fittings carry repeated surface relief. `export7.py` identifies atlases by mesh role and checks that the sheet
   export binds both normal maps and uses the same packed ORM image for occlusion, roughness and metal on each atlas.
   The battle sky provides environment reflections, and the battle key and fill supply the direct specular response.
   The bake keeps glow, ember and light as their own emissive
   surfaces; the insides keep the sheet's own materials;
   For a ship with a large normal input, the normal bake connects the existing bump normal to a simple surface and restores the original links in
   `finally`. A20's normal input alone still exceeds Cycles' SVM stack (issue 726 run 3). Run 4 tried CPU OSL first: its
   4096-pixel control baked, but a retry crashed in Windows LLVM. The retained route bakes the existing labelled patchwork
   height term per large trophy material to a Raw, single-channel 16-bit PNG, reloads it as Non-Color, then samples it on the same
   UVs for one combined normal pass. Only the stack with the trophy layer opts in (`ps_height_bake`);
   other factions keep their original path regardless of graph size. The 800 reachable-node budget selects this route; it is not a shader
   validity test. Other height detail (rivets, wear, scuffs, decals) stays procedural. Smaller materials keep their original
   normal inputs. A ship with no large input keeps the original full-surface bake, including Eclipse. Inactive materials
   target a disposable image during each height pass, so no material's padding can
   overwrite a neighbour's normal. The original image targets, surface and height links, and clear setting are restored
   even on failure. Heights stay in TEMP; their paths, bit depths and times are recorded in the ship's paint report.
   Albedo, ORM, faction stacks and Cycles device/shading settings are unchanged.
   Stage 5 rejects compile errors, including `out of SVM stack space`, even if Blender exits zero and writes its completion
   marker. Never install a bake that failed this guard. The repeatable OSL, height and restoration diagnostics are in
   `contrib/codex/issue726/`; the five-ship PC route is `tools/pc/jobs/HB_PAINT_726.bat`.
   Sheet-ship stage 5 selects concept, hero, side, top, below and battle views explicitly. The battle view is the game's own
   battle camera and V2 light (`tools/blender/build_sheets/battle_view.py`: camera_rig.gd fov 45, pitch 0.98, radius 170, the
   hull at its hull_table.gd drawn length, look.gd V2 key, fill, ambient and LookRim), the same view as `paint_sheet.py`
   `cam170=1`; the 55 degree orthographic studio battle shot is retired (issue 3078). It does not carry the battle's sky
   reflections or a seeded Hollow Sun direction, so Godot look_bench c170 still approves a look. The old four-piece break preview
   assumes a longitudinal cut and cannot represent these authored seam layouts; the installed interior and death-seam
   checks prove their actual breaks. All three paint render calls still have to finish, each with its own exit-code check
   and `RENDER DONE` marker in `log_render.txt`, `log_render_concept.txt` and `log_render_far.txt`. The issue 726 helper
   checks one completion in each log. Every Blender call, including the surface check and close-ups, rejects positive
   and negative nonzero exits; Python exceptions also fail the call. `tools/recipe/stage5_fail_selftest.js` proves the
   guards and the helper's log reader with fake executables and TEMP fixtures, without a Blender run.
6. gives every inside the faction's dark liner (`inside_material`: one material per room, the liner's dark with a faint tint, the
   core keeps its light), so an inside seen through an opening or a gap never shows a sheet room colour (R99 Q1). Insides the
   Interior Kit V2 built (issue 1743: every one carries `interior_kit = 2` and its box UVs) take `inside_material(zone,
   trim=True)` instead (R420): each zone takes its role's colour from the faction's `interior` table in
   `godot/fx/faction_looks.json` and its trim set from the stack through
   `interior_trim.role_material()` (`tools/blender/kits/shared/interior_trim.py`), never the kit's zone colour or light, inside
   the shared wall and emission guides, which warn and never fail (R555), the core alone keeping a constant light; the paint report records
   `interior_kit`. Stage 7 writes one set per trim style as `<CODE>_inside_<style>_<key>_base`, `_orm`, `_normal` and
   `_emission`, records `voidsworn_destruct.interior_kit` and each interior map's measured mean (`interior_map_means`);
   check_export.py holds a V2 export to them (docs/playbooks/ships.md 2b);
7. measures R224 (`tools/recipe/density.py`): per part type, triangles and edge features per square unit, texels per square
   unit and paint detail (the share of the surface as busy as the hull's busiest 30 percent), each against the hull; a part type
   under 0.75 of the hull is flagged in `density.json` and printed by stage 5 (reported, not a pass bar).
The job's `textures\` holds the trim sheet and the decal atlas and `licences.json` their lines, so the licence check now
reads real entries. Running lights (R228 item 4: visible as small red points at battle size; brightness, not size, carries the read): the faction
stack's `RUNNING_LIGHTS` rule builds small round deep-red lamps (0.0115 of the ship's length, #c41e14, emissive under the game's
0.8 glow threshold) in iron bezels on the hull, never on or right beside a machine (a row per flank at the sheet's lamp height, deck-edge points; clear of parts, decals
and the breach, braking and boarding points; each bezel bridges the plate steps under it); their size and count go into the
job's `lights.json` as point lights, which `standing.py lights` reports without holding them to the 2 px floor of painted window
and trim lights. Plate patchwork, seams and brick rust (R228) are the faction stack's `PATCH_FAMILIES`,
`patch_cell` and `CONCEPT`. The patchwork is never even or ordered (R240): the shared `_grid` warps the cell sizes along every
axis, lays rows in bands whose edges step every few columns, shifts every column and strip by its own amount and splits a share
of the cells once more; the faction stack sets how much (`patch_warp`, `patch_band`, `patch_split` in `LAYERS`; zero for all
three gives the old even grid). Over that patchwork the Hullbreaker stack lays its trophy patches (issue 726, R252: big like
the A20 concept; R274: dark grey salvaged metal, never white): `TROPHY` in `kits/hullbreakers/stack.py`, through the shared `panel_nodes` hook. `panel_nodes` runs the shared patchwork
first on the ordinary hull zones. A zone with its own `trophy_share` (the sheet's `pale` zone) takes the trophy layer over its
base finish. An uneven grid at trophy plate size (`cell`, about 0.13 by 0.085 ship lengths) supplies the trophy seams. Neighbouring
seam cells share a repair register within the authored shell section. Trophy clusters take dark grey salvaged metal or violet
Eclipse plate (`families`, sampled from the KB1C-C and A20 concepts). Machinery takes a quieter finish and deep bay walls use
their dark recess zone. The sheet's `pale` zone is the trophy layer (R252, dark grey under R274). It keeps its own
dark grey with no dark plate families over it, and the trophy layer covers about 65 percent of it (`trophy_share`), a third of
that in violet, so a sheet-placed pale patch reads as weathered dark grey metal or violet. The game's rim light
(`godot/render/look_rim.gd`, issue 362, specular x8) flared white on the stack's surfaces at the close
cameras (PC run out3): they carry real roughness, which the old flat-colour hulls did not. The stack marks its textured and engine
glow materials `rim_soft` (glTF material extras); `look.gd` puts such surfaces on their own layer, lit by a second rim light with
`RIM soft` (0.25) of the specular. Every other hull keeps the full rim light, pixel for pixel (sandbox probe
`godot/tools/probes/rim_soft_probe.gd` (a hand-run probe with arguments, kept outside the test folders the checks list covers): A16 white pixels 46 to 5 at camera b and 28 to 0 at q, outline at camera 170 37.0 to 35.3;
an old hull 0 pixels changed). Engine glow is the game's (R228): the export's `hp_eng` points with their bell radius drive the
game's engine effect (`godot/fx/fx_hull.gd` reads them as the nozzles), beside the sheet's throat and bell lining, which the
stack gives one emissive surface with the plug cone, with its own map (`bake_engine_glow`: the hot core on the axis, the plug
hottest, to deep red at the wall, hot spots, soot streaks and the lining dark toward the lip;
R308: one colour, strength, core reach and normalized pattern shared by every engine on a ship,
scaled to bell size, as ships.md section 0 specifies; written by stage 7 as `<code>_glow_emission.jpg`).

Kinds and zones a new sheet ship may bring (issue 651, A18 to A20; each is a kit rule, never a ship rule):
- a flank hangar mouth (part kind `hangar`) reads as a dark, deep bay (R240, replacing issue 651's warning stripes): its rim
  and torn teeth are worn iron with no stripes (`ZONE_BY_KIND[('hangar', 'iron')]` = `iron_edge`), everything inside it (rails,
  beams, ribs, inner door) is the dark zone, and its few deck lamps are the glow zone `lamp` (warm amber `LAMP_RGB`, under the
  glow threshold, material `p3_lamp`, counted as glow by the surface check);
- a parked craft (kind `craft`) is painted by its sheet zones like any part; its nozzle `ember` joins the engine glow surface;
- a cold engine (kind `engine` whose group has no glow or ember, A20's spare bell on the deck) keeps its throat dark: only a
  lit engine's plug cone joins the glow (`shared/paint_stack.py`, `run`);
- a sheet zone the stack has no colour for falls back to soot; give it a `CONCEPT` sample, a `ZONES` entry and a `_BASE`
  line in the faction stack. When the first beauty (A16's) has too few pixels of it, sample it from the beauty of the ship
  that brings it and write the method beside the sample (the zone `lilac`, the Eclipse trophy plate, from A20's beauty).
Before a ship is set to `"bake": "stack"`, list its (kind, zone) pairs against the ones the stack already paints
(each built object's `part_kind` and first material; A18 brought none, A19 a new kind (`bow_launcher`) whose zones the stack already paints, A20 the four above).

Stage 5 then runs the surface check (`tools/recipe/surface_check.py`, issue 601, after Ryan saw "a white square near the back
and another white square underneath" on the first PC run): the six standard views drawn flat by surface class, and it fails on
any pixel of an inside room colour or of a surface with no stack material seen from outside, naming the objects that show
(`surface\surface_check.json`). On A16 before the liner: 6,844 pixels, from rooms that reach through the hull (gun deck, warlord
hall, shell magazines, bridge, engine room); after: 0. The rooms poking out are the sheet's geometry to fix; the liner keeps them
dark meanwhile.
Its class rule lives in `tools/recipe/surface_rule.py` (issue 2431): the shared bake marks every glow material it hands out
`ps_glow`, so a new glow zone of any faction reads as glow whatever its name. Before the bake, stage 5 runs
`tools/recipe/stack_cover_selftest.py` (seconds, `log_stack_cover.txt`): every faction stack's glow zones against that rule,
and every zone the Hullbreaker slit builder makes against the Hullbreaker stack. A kit that adds a new material zone adds it to
its stack and to that selftest. The C14s_23 pilot failed its surface check only after its whole bake because the slit lenses
(`p3_slit_a` to `c`) were painted but unmarked.

Pictures: `tools/blender/build_sheets/paint_sheet.py` renders the painted blend at the sheet's concept camera and the four flat
views (and bow on, stern on, every bell stern-on zoomed and the biggest bell up close) under the game's light with the battle lift,
and measures the bow, midships and stern windows on its own camera; `paint_compare.py` lays them beside the concept (each
compare crop holds the same third of the ship on both sides) (and the game's camera 170
and 60 shots, `a4_shots.gd` set `cams`) as pictures for Ryan. The PC run for A16 is `tools/pc/jobs/A16_RUN_601.bat`; for both Hullbreaker sheet ships (A16, A17) `tools/pc/jobs/PAINT_RUN_601.bat`.

**Finish on existing Navy A4 exports (issue 1016).** For a Navy ship with a single published A4 atlas, run Blender in the PC
watchdog with `-b --python-exit-code 1 -P tools/blender/kits/shared/paint_stack.py --` followed by the Navy `stack.py`,
the installed GLB and a temporary output folder. The original atlas supplies the livery and the seams. The bake uses the
same convex wear, cavity, scuff and satin roughness layers as the Navy sheet ships, and adds fine relief over the existing
normal. `LEGACY_ALBEDO_BLEND` tempers the coat where the old atlas already has painted shadows. Each new map uses the
original map's dimensions and UVs. Encode base and ORM at JPEG quality 90 and normal at 95 for the legacy A4 bundle, and
keep its GLBs and emission. Verify the hashes, import and refresh the ship cache in the review build, and run the install
readback and paint lint on the packaged ship.

**The Eclipse stack (issue 642; ships.md section 0 item 2, "The Eclipse paint").** `tools/blender/kits/eclipse/stack.py` paints E11
and E12 (and every later Eclipse sheet ship) on the same shared machinery. What is the faction's own, and where it lives:
- the battle lift is in the colours: every `CONCEPT` tone is the tone the plate must show in the game, and `lin()` divides it
  by the light gain and by the Eclipse lift read from `godot/render/look.gd` (2.2, R227; its one home, never copied), with the
  hue held (`SAT`: AgX and the warm key take the colour out of dark tones), so the ship reads dark violet-black at the lift and
  never lavender or grey. Unpainted, E11 and E12 rendered glowing white in the game;
- the plate tones are sampled from both concepts (E11 and E12 `_beauty.jpg`, `sample_concept()`), the lightness held to the
  concepts' lower half (E11's lit plates are the lavender grey Ryan ruled out); no rust, no soot; flush fasteners and fine
  machining scratches in the trim sheet; worn edges a dulled pale violet; black seams; a roughness floor of 0.50;
- light (pass 2, after Ryan's "that green looks so plain and stark, just like neon paint", Nov 13): every light of the ship
  shares one emission map (`CODE_glow_emission.jpg`): `ENGINE_GLOW` names the
  engine ring (zone `corona`, part kind `engine`) and `extra_zones` (`corona`, `ecore`, `lens` on any part, the hull's rim line
  too); the shared `bake_engine_glow` asks the stack's `glow_vertex` for the other lights' inputs (the place across a rim strip,
  a core's distance from its centre, `ps_kind`) and draws them all with the stack's `engine_glow_nodes`. The corona line: thin
  at rest, brighter arcs, dimmer stretches and a few short breaks along it, a soft falloff to its edges, cold green-white
  hottest and deeper green dim. Round 3 raises its brightness to read at camera 170. The core and lens: green with a small
  green-white centre.
  The engine ring: pale light in the game's Eclipse engine colour (`faction_looks.json` deathless `engine`, paled, a touch of
  its `accent`) with hot spots and dim gaps shared by every engine on one ship (R308), round the black shade disc; no flame. The map is half the
  atlas size (`res_frac`). Round 3 (R243): the same thin rim strip emits more light over a broader soft profile so it reads
  at camera 170; the core is bright green across its face, white-hot only within its central 0.18 radius. Because the light
  map also carries the hull's own rim line, `GLOW_HULL` gives only that trim its own copied material, marked `hull_surface`.
  Engine rings, core, lens and part-mounted corona use the unmarked material with the same image. `check_export.py` exempts
  only marked root primitives; sharing the image is never an exemption. Its selftest duplicates one hull triangle beside an
  anchor: a marked trim material passes, the same unmarked part material fails. Removing the real rim marker also fails;
- surface (R243 and R318): dark seams that read at camera 170, brighter worn edges and a finish per duty (matte shades,
  satin body, worked-metal machines). `panel_nodes` draws the aligned lattice and periodic half-size columns. Its recessed
  joints carry shallow relief (`panel_relief`) in the normal map. Related plates and fittings share an assembly tone. Lilac
  and bright metal belong to the sheet's bands and rims. The satin coat varies with fine scuffs, convex edges expose smoother
  violet metal, and long-reach occlusion gathers rough grime around recesses and under overhangs;
- running lights: none added (`RUNNING_LIGHTS = None`, the builder's call, on each sheet): the corona line, the core, the
  engine rings and the sheet's corona strip lights are the Eclipse's only lights; no `lights.json` is written;
- decals: the eclipse sigil, a line of archive glyphs (each ship's own, seeded by its game code), band ticks, all a dulled
  paler violet; the liner is a dark violet-black, the core keeps its light.

The four Eclipse ships in the game manifest use the A4 meshes. For a paint-only rebuild, point the shared stack's Blender
entry point at `kits/eclipse/stack.py`, the manifest-matched A4 GLB beside its original JPEGs, and an empty output folder.
Pass those three paths after `--` and run Blender through the PC GPU watchdog. The intact mesh supplies the short and long
occlusion and convex-edge masks. The bake reads the original UVs, relief and livery. It softens the fine ridges in the A4
normal map and narrows the value range of ordinary violet plates around one base. The darker seams and the stronger
livery bands retain their separation. It leaves
the hidden breach and ram skins out of the mask bake and begins each new map with the old texels for areas used only on damaged
ships. The game bundle uses the new base, ORM and normal maps at their original resolutions, with the original model,
damage, wreck and emissive files. Check the LOD preview at the ship's class length, verify bundle hashes, then import and
refresh the ship cache in the isolated game before reading the finished ship back.

The shared changes are hooks whose defaults keep the Hullbreaker path as it was (A16 baked on main and on this branch: the
same maps, byte for byte): `ENGINE_GLOW` `zones`, `kind`, `disc`, `base` and a stack's own `engine_glow_nodes`; a glow
material a stack marks `ps_glow` counts as glow in the surface check and is left out of the density measure; a glow zone a stack lists in `GLOW_HULL` that the sheet lays on
the hull itself (the Eclipse corona line on a shade rim) gets its own material marked `hull_surface`, which `check_export.py`
counts as hull trim, not a part, when it measures breach clearance (the first sandbox export of E11 failed 3 breach anchors
0.011 to 0.023 from the rim line beside them; the unpainted export, where the line was part of the hull surface, passed); `paint_sheet.py`
renders a close view of each glow a stack marks `ps_close` on the object or its material (the corona line on a shade rim, the core), and with `cam170=1` the ship at the battle camera's pixel size and the game's V2 battle light (battle_view.py, shared with stage 5's battle shot since issue 3078: fov 45, distance 170, pitch 0.98, the drawn length; the middle 640 x 360 of a 1920 x 1080 screen) and takes `sky_spec=0`
(the battle reflects its near-black sky, so the preview's ambient lights the diffuse colour and not a grey sheen; the
Hullbreaker pictures keep the default); `paint_compare.py` takes `stack=` and `issue=` for its captions and adds the close
picture. Round 3's PC run is `tools/pc/jobs/E11_E12_PAINT_642d.bat` (queue `q_paint_642d.bat`): one cmd per ship, failures stop
the job, headless errors fail even on a zero exit, and two scene gate runs after both installs (keep the second). The Board
queues it. `tools/pc/jobs/eclipse_642d_proof.py REPO NEW_TEMP_DIR` is the CPU-only Blender 4.5 proof; it also compares A16's ten
PNG maps/textures against main f1424dd6 byte for byte, checks the fixture record and renders game-light camera 60/170 previews.
The CPU proof exports the LOD chain; its GPU cost bench, scene gate and actual in-game captures belong to the Board run.
Run 642c is the prior painted proof; 642 and 642b crashed in stage 5 on the PC's Blender 4.5, see the next line.
A stack that writes mesh attributes (the Eclipse `glow_vertex`) adds every attribute first and only then takes a handle and
writes (`foreach_set`): adding an attribute moves the mesh's attribute storage, so a handle taken before it points at freed
memory. Blender 5.3 survived that; Blender 4.5, the PC's, crashed later in the bake (EXCEPTION_ACCESS_VIOLATION in the
depsgraph). Prove a stack change on Blender 4.5 before the PC run.

**The Sunward stack (issue 756; the direction contrib/muse/design/paint_direction_2026_11/sunward.md, approved by Ryan at the
swatch review, Nov 14 2026).** `tools/blender/kits/voidsworn/stack.py` paints S8 (the Daybreak flagship) and every later Sunward
sheet ship. Issue 1036 sets the Sunward parameters for [the shared satin finish](../shots/ship_finish_1118/README.md).

- Sunward uses the colours sampled from S8 in sunward.md (black iron `#191615` to `#525151`, recessed shade `#080807` to `#3b3532`,
  two plate-family casts inside that band, and worked iron for the rims and bands). `lin()` divides each by the light gain
  and the Sunward battle lift read from `godot/render/look.gd`. Carbon soot (`#080807`) collects in recesses and streaks
  below overhangs. `ZONE_BY_KIND` sets the grime amount for gun ports, spire roots, and bells. Every zone is rust-free;
- Body plates take a satin coat. Worked rims and bands are smoother, and recesses stay rough. The convex wear mask
  exposes smoother, brighter dulled iron on raised edges, and handling scuffs polish worked fittings. The `WEAR_STEP` and
  `IRON_STEP` settings keep the worn iron above the paint tones. `ZONES` and `LAYERS` hold the finish settings;
- The iron family follows the module and its surface duties (R243, sunward.md 1). Authored forged plates take
  one tone per connected plate, with a small step within the same iron family. Their seams and rivets come from the modeled
  gaps and edges. On exposed shell fields, `panel_nodes` draws the existing ordered arrowhead plates and rivet rows, with
  small rectangles on faces turned fore or aft and occasional over-plates at deck edges. Fittings use their built joints and
  bevels. `patch_warp`, `patch_band` and `patch_split` stay at zero;
- light (sunward.md 5): every value is the brightest linear channel of the emission times its strength, held under the game's
  0.8 glow threshold: bell throats 0.75 (the shared throat drawing in the game's Sunward engine colour), spire fins 0.78 at the
  tip (deep `#a94911` at the root to hot `#fcab3b` at the tip, hottest at the column, cooling out along each fin, cast as
  upright bars with dark gaps, each spire and fin its own), gun bores and lenses 0.66, the command deck's window slits 0.62, the
  heat louvres 0.45, the frost running points 0.72 (the game's accent with its blue held to its green: the faction never shows
  blue light). The throats, linings, spire fins and bores share one emission map (`ENGINE_GLOW` `extra_zones` `embar`,
  `glow_vertex`, `engine_glow_nodes`); the slits, louvres and frost points are flat lights (`p3_window`, `p3_vent`,
  `p3_frost`, never named `p3_glow`, which export7 keeps for the map's surface), all marked `ps_glow`. The frost points are the
  sheet's own lamps on the blade's edge: `RUNNING_LIGHTS` is None and no `lights.json` is written;
- decals (sunward.md 4): frost-white markings only (`#e7f4ff`), never a plate family: a spine line,
  deck row numbers on each broadside, heat-shed marks beside the spire roots; worn, and edge wear runs over them (the half-sun
  insignia is no decal: issue 3829 models it as raised bronze on its own deck plate, `kits/voidsworn/warm_shell.py` `_sun_plaque`);
  about `FROST_CAP` 0.06 of any visible face (R555: a warning line over it, never a fail);
- the liner is sunward.md's dark warm liner; the reactor core keeps its ember light.

The six installed Sunward ships use the [A4 ship definitions](../../tools/blender/a4/ships.py). The S8 sheet has the same
game code as the installed Daybreak. Its prow, hull and fittings are a separate design. For an A4 repaint (issue 1036), use
the same legacy atlas entry point as Eclipse, with `kits/voidsworn/stack.py` and the manifest-matched installed files.
The original plates, rivets and livery supply the albedo. Connected pieces get small iron tone steps. The intact geometry
supplies the convex wear and recessed soot masks. The emissive atlas, hard points and the intact, damage and wreck meshes
are copied byte for byte. Package the new base, ORM and normal JPEGs at their original dimensions, then refresh the ship
cache in an isolated Godot build and check the manifest and installed readback. [Sunward review](../shots/ship_finish_sunward/README.md)
The builder's checks (sunward.md 6) are `contrib/opus/tools/issue756/audits.py`: the emissive audit (the stack's
`emissive_audit()`: the map's brightest pixel and every flat light, against 0.8, and no blue over green), the frost coverage on
the flat views against the cap, the lift hue test and the hull median at the battle camera. Sandbox previews:
`contrib/opus/tools/issue756/preview.py` (paint_sheet.py's views plus the battle camera at 34 degrees, the game's true pixel
size, the spires close and the broadside) and `pictures.py`; pictures in `docs/ship_pipeline/build_sheets/voidsworn_S8/paint/`.
`paint_sheet.py`'s own `cam170` places its camera 56 degrees above the board (its sine and cosine are swapped against
`camera_rig.gd`, which puts the battle camera 34 degrees above it); the Sunward pictures use their own camera, and the shared
script is left for the Board.

**The Hegemony stack (issue 780; the direction contrib/muse/design/paint_direction_2026_11/hegemony.md, approved by Ryan at the
swatch review, Nov 14 2026).** `tools/blender/kits/hegemony/stack.py` paints H10 (the Dominion dreadnought), IM5 (the Iron
Mandate) and every later Hegemony sheet ship on the same shared machinery, with no change to it (the Eclipse, Hullbreaker and
Sunward stacks and `kits/shared` untouched). What is the faction's own, and where it lives:
- colours: hegemony.md's pairs sampled from H10 (the steel-blue grey hull `#141c2a` to `#48505e`, recessed `#0b101c` to
  `#212b3b`, trim `#2b394d` to `#626d7d`, nozzle housings, a cold dark liner); `lin()` divides each by the light gain and by the
  Hegemony battle lift read from `godot/render/look.gd` (0.4, never copied) and holds the steel-blue with a small hue boost
  (`SAT` 1.3, as the Eclipse's `SAT`: AgX and the warm key grey the blue out). The steel family changes at authored module
  bands. Fittings use close steel-blue steps by duty. The base tones start near the pairs' light end (`TONE_AT` 1.0, the
  R256 lesson), then move one step toward the cap
  (R262, Ryan's "Fix engines, lighten a step", the S8 method of R258: `stepped()`, each tone's brightest channel x to
  cap x (x / cap) ** `PLATE_STEP`, the others scaled with it, so the hue and the family order hold). The value cap: no plate shows brighter than `#626d7d`; wear and scuffs go toward the cap itself (`BARE`), never
  past it. Fittings use a gentler cavity and seam shadow in their base colour. Their ORM and normal maps carry the local depth.
  Rust 0 in every zone; roughness floor .52; grime body .30, recessed .45, trim .20, nozzle housings .30 (the engine and
  thruster plates take the nozzle zone by `ZONE_BY_KIND`);
- surface order (R243, hegemony.md 1): `panel_nodes` draws one plain even grid anchored to the ship (no stagger, warp or split;
  the beam measured from the centreline, so port and starboard mirror), `patch_big` on the body modules (zone `hgrey`) and
  `patch_small` on the small module plates, the recessed fields and every part. `patch_warp`, `patch_band` and `patch_split`
  are 0 with the R243 comment (the even grid is the lore; never warp it). The sheets model the grid as flush slabs
  (`module_panels`), so on the plated zones the painted seams are faint (`grid_seam` .35).
  The module band: every hull object named `*_bandseam_*` (with the `*_band_*` trim rings beside it) is a joint; there the
  joint between the two rings is seam all across (0.08 world: .0038 ship lengths on H10, .0026 on IM5, against hegemony.md's
  "about three times patch_seam", .0048), a one-sided seam 1.5 patch_seam wide (`band_seam` / 2) runs where each ring meets the
  plating, so the rings stay clean trim, the seams reach `band_dark` .96, the short occlusion deepens the recess and grime
  gathers to .40; over-plates (`patch_over`, share .05) sit only beside the bands. A sheet with no band stops the stack. No rivets
  (flush fasteners);
- light (hegemony.md 5): every value is the brightest linear channel of the emission times its strength, under the game's 0.8
  threshold, and no Hegemony light has red over blue (never warm): the blue line's strips 0.74 (the game's Hegemony engine
  colour; the game pulses them), the nozzle throats and linings 0.76 on one emission map (the shared throat drawing, the dim end
  falling off red first, identical nozzles: no hue shift; the lining lit almost to the lip, the throat brightest; since R262 the
  kit's engine_bell trim bands are open rings, so the throat and vanes show), lenses and bores 0.65 (the sensor fin tip's value), window slits
  0.60, thruster walls 0.50. The strips on the hull are hull trim (`GLOW_HULL`, `p3_hblue_hull`, marked `hull_surface`);
  `RUNNING_LIGHTS` is None (the strips are the running lights) and no `lights.json` is written;
- decals (hegemony.md 4): low-contrast stencils in the cap tone, never ornament: the hull number (the sheet cell) on each
  flank, module index bars on each flank, corner ticks as a plus and minus y pair on the deck, a registry plate on the
  centreline; edge wear runs over them;
- the liner is hegemony.md's cold dark liner; the core and the emergency strips keep their light, in blue.
The builder's checks (hegemony.md 6) are `contrib/opus/tools/issue780/audits.py`: the emissive audit (the stack's
`emissive_audit()`: under 0.8, no red over blue), the value cap on both baked atlases, the lift hue test, the hull median at
the battle cameras against the concept's, and the decal mirror check. The shared wear and scuff noise is not mirrored (it would
need a shared change). Sandbox previews: `contrib/opus/tools/issue780/preview.py` (paint_sheet.py's views with `cam170`, the
sheet's battle camera, a module band close and the port flank) and `pictures.py`; pictures in
`docs/ship_pipeline/build_sheets/hegemony_H10/paint/` and `hegemony_IM5/paint/`.


### Station T2 production adapter (issue 975 run 3)

`tools/recipe/station_paint.bat` reads the station route in `tools/recipe/stations/station_T2.json`.
The approved kit supplies the layout and insides. Stages 5 to 7 use the private Hegemony stack configured by
`hegemony_station/production_finish.py`: one base family per complete module, darker structural bands, lighter edge
metal and only +/-1.5 percent variation per connected plate. Disable the inherited scavenged-plate patchwork on this
station stack. Blue and warm accents identify modules, never isolated random plates. Fleet stacks are separate work.
Every station material, including liner, glass, marker lenses and battery bezels, must export non-flat albedo, roughness
and normal maps. UVs follow cylindrical modules or physical face dimensions. Wear reads real bevels, cavities, seams,
vents and damaged-side exposure. Loose damage sheets have thickness, jagged bent edges, a continuous root and frame
ribs; intact loose fittings get attachment feet. The production check compares both builds and permits only those source
meshes to change, preserving the bounds and inside geometry. It samples each module in the actual GLB and rejects absent
maps, flat maps or flat module albedo; its three planted faults must fail. Preserve the full-detail density and station-map
12.5 ms gate. Capture twice, keep the second pass, and compare the same five cameras with run 2 plus the tall tower and
top deck, at native 1080p close pixels and no more than 720 pixels high. All captures use the GPU watchdog.

## What a ship needs (the per-ship data)

`tools/recipe/ships/<ship>.json` (C15s_23 is the worked example):

- `faction`: picks the kit, `tools/blender/kits/<faction>/` (see `tools/blender/kits/README.md`);
- `hull`: the hull module, a Python file that builds the hull blocks; `tune`: its tuned numbers (written by stage 3);
- `concept_camera`: the camera fitted to the concept (stage 3 fits one when this is empty);
- `outline_gate`: 0.90 and `outline_third_slack`: 5.0, the context the reported outline overlap is printed against (not a pass bar, RULEBOOK 5.8);
- `bake`: the stage 5 bake: `stack` (a sheet ship: its faction kit's paint stack), `none` (unpainted), or a bake script
  (`bakeAb6.py`, the traced hulls);
- `lights`: the window and trim lights the bake writes, each in pixels across on a 70 px ship (for example
  `{"windows": 2.5, "trim": 2.0}`); empty while the paint has no light map. `light_min_px`: 2.0, the smallest a light may be;
- `game_ship` and `game_code`: the ship's id in the Godot rules table and the folder name in `godot/assets/ships` (stage 7); `length_world`:
  its class length;
- `parts`: the sockets, one per weapon or marking: `part` (a kit part), `seat` (`flank`: find the hull side at x and z; `top`:
  find the deck at x and y), `pos`, `aim`, `size`, `pair` (adds the exact starboard mirror), `variant` and `variant_s` (each
  twin's own salvage detail), `extra` (the part's own numbers: barrel length, drum count, rack height).

Socket positions and sizes are measured off the concept through the fitted camera: pick the weapon's pixel in the concept, cast it
onto a plane at a plausible height, read x, y and z (round 6 README, section 1, has the C15s numbers and the method). Then the
outline is read by eye: a part that pokes outside the concept's outline at the concept camera costs overlap, so sizes settle
where the weapons read like the concept and the reported overlap is read for what it says (RULEBOOK 5.8); the guns are
never bent to raise it (5.10).

## What the stage 4 audit proves, and what it does not

- **Floating:** every part intersects the hull or another part (BVH overlap: faces that cross), or has a sampled vertex within
  0.002 of the hull. A part resting exactly on another part without crossing its faces is not excused. A part intersecting only
  another part is excused, so a chain of parts can hang off one that meets the hull; the test does not prove that each part sits on its own mount (that is the
  placement rule, checked by eye on the clay close-ups).
- **Break lines:** the build's own (`common.set_break`, or the build sheet contract, writes them into the blend as `r209_t_lines`
  and `r209_l_line`). Transverse seams are required: with none in the blend, or the list empty, the audit fails. The
  longitudinal seam is optional, as in the export format (issue 592): `r209_l_line` missing or `[]` means the build has none, and
  a present one must be `[z, x0, x1]` with x0 below x1. The audit never falls back to an older hull's lines.
- **A part is its objects together:** a build sheet writes one object per part and material, all carrying the part's `grp`; a
  part is held when any of its objects meets the hull or another part (issue 592).
- **Machines never cross a seam; structure may (R226, RULEBOOK 5.17).** Each part's objects carry `part_kind` and `machine`,
  stamped by the sheet kit from the faction kit's `MACHINES` (`tools/blender/kits/<kit>/parts.py`). A machine (gun, turret,
  casemate, launcher, engine, thruster, claw, sensor mast) across a seam fails the audit; its footprint is all its objects but
  turning meshes, which ride the turret's ring. Structure across a seam is listed in `structure_across_seams`, not failed. A
  seam with a plan path (`r209_t_paths`, from the sheet's `K.break_line(..., path=)`) is tested along the path, so a seam can
  kink round a machine. A build with no kind marks holds every part to the machine rule, as before.
- **Guns:** each gun carries its aim and its mount's outward normal (`plumbing.register_gun`, kept by the hull module in
  `r209_guns`). A gun aimed backward (x below -0.05) or into the ship (aim against the mount normal) is a problem; when any gun lacks
  its normal the audit fails (it names the guns), because the into-the-ship test could not run for them (Muse check of PR 341,
  condition 1).

## Stage 7: the game export (issue 209 round 7; FINDINGS R155, R156)

**Map size by band, a floor for warships and a 1024 cap for Squadron strike craft (R411, R555, R592; RULEBOOK 5.18; issues 1680, 3069, 4286).** Stage 5 bakes at 4096 by default; a ship may bake larger (`bake_res` in its json), since warship band sizes are minimums (R555). Each ship's length
band sets its SMALLEST map size: 4096 for length 21 and up (flagships, battleships), 2048 for 6.5 to 16.5 (cruisers,
carriers, destroyers, frigates), 1024 for strike craft (1.6); a length between bands takes the lower one. The length is
the blend's `r209_length_world` or the ship json's `length_world`, else the class length (`hardpoints.CLASS_LENGTH`, kept equal to hull_table.gd CLS_LEN by
contract_tables_selftest.py); `export7.py` picks it via `export_map_policy.py` with no per-ship flag and logs `[export7] maps N (...)`. Since R555
(Ryan, Dec 6 2026: bands are minimums, never ceilings) stage 7 keeps the bake's own size for warships, so a 4096 cruiser bake exports
at 4096. Under R592 (Ryan, Dec 21 2026, #4286, Refs #4255), `Squadron` strike craft default to a 1024 px cap with resize-down enabled across hull, parts and separate engine-glow emission maps (never upscaling smaller glows). `EXPORT_MAPS=N` before `7_export.bat` (or `maps=N` to export7.py) overrides either default and resizes every map down to N for a test, and the
log says so (issue 1680). Maps are never upscaled: the export report keeps the floor (`maps_target`) apart from what was
written (`maps`, the smallest hull or parts atlas, and `maps_measured`), and `check_export.py` reads each written map's real
size and fails a hull or parts map under the floor, so a re-export from an older, smaller bake is never counted as done
(Artoo on PR 1724; its selftest case `maps_undersized`); a map over the floor passes with a note (`maps_oversized`).
Rebake that ship at stage 5 first. A trim+mask pilot ship (issue 3065, R554: the ship json sets `"trim_mask": true`) is
checked instead for the trim sheet and mask its export report lists under `"trim_mask": {"sheet": [...], "mask": [...]}`
(each named by the glb, present and readable; no size floor), selftest cases `trim_mask` and `trim_mask_none`. The export also carries `hp_rcs` and
`hp_board` on every destroyer and larger.

The recipe writes the hard points as a required output, and the effects are built to that contract (outside audit pass 1,
finding 6: today the effects guess gun positions from the hull's box and read only the engine points). The contract itself,
every point type, its axes and the smallest required set per class, is `docs/ship_pipeline/HARDPOINTS.md`; the one count
table is `tools/blender/kits/shared/hardpoints.py` and both the writer and the checker read it.

What the ship json adds for it: `game_ship` (the ship's id in the Godot rules table; its weapon list is the slot order), `game_code` (the
folder name in `godot/assets/ships`), `length_world`, and on each weapon socket a `slot` (and `slot_s` for the starboard mirror):
the 0-based weapon slot its muzzles fire for. A socket with no slot gets no hard point.

What it writes (`tools/recipe/export7.py`), in the game's frame (+X bow, +Y up, -Z port):

| Output | What |
|---|---|
| `<code>.glb` | one ship node, one mesh with exterior surfaces (`<code>_hull`, `<code>_parts`, `<code>_glow`) plus authored interior surfaces, and an empty child node per hard point. The maps are outside the glb, by relative URI, as the A4 ships have them |
| `hp_w<slot>_<weapon>_<arc>_<n>` | one per weapon muzzle: the barrel tips the kit registers while it builds (`plumbing.register_gun`), so a hard point is always on a real barrel. Node -Z along the barrel, +Y away from the hull. The weapon and arc are read from the Godot rules table, never typed. Extras: kind, size, arc, arc_deg, slot, weapon, radius, socket |
| `hp_eng_<n>` | one per engine exit (the hull module registers them): -Z out of the bell, `extras.radius` |
| `hp_bay_<n>` | one per hangar mouth the hull module registers (`plumbing.register_bay`): -Z the launch direction, `extras.hangar` |
| `hp_breach_<n>` | the breach anchors for the hull's class and faction (one table, never a constant): spread over prow, mid and eng, sides balanced, each at least 0.03 from every part; +Y the outward normal. Placement follows the faction sheet (for example the Hullbreakers uneven, the Sunward broadside deck line) |
| `hp_core` | the hull's centre of mass |
| `hp_rcs_<n>` | two braking puff origins, one port and one starboard on the forward half: -Z the braking thrust, `extras.side` |
| `hp_board_<n>` | two boarding origins, one port and one starboard on the mid hull: -Z out toward the target, `extras.side` |
| `turret_<n>` | issue 560 (RULEBOOK 6.17): one per turret the kit marks, a child of the ship node at the ring centre: +Y the turning axis, -Z the rest aim. Its turning mesh `turret_<n>_turn` and its muzzles (`hp_w`, with `extras.turret`) hang under it; the ring stays in the ship mesh. Extras: kind, id, socket, slot, weapon, arc_lo, arc_hi, rest_yaw, rest_pitch (docs/ship_pipeline/HARDPOINTS.md "Turrets") |
| `<code>_base.jpg`, `_orm.jpg`, `_normal.jpg` | the hull atlas at 2048 |
| `<code>_parts_base.jpg`, `<code>_parts_orm.jpg`, `<code>_parts_normal.jpg` | the sheet parts atlas at 2048 |
| `manifest_entry.json` | the ship's manifest entry: class, band, length and the point counts (gun, engine, bay, breach, core, rcs, board) |
| `<code>_export.json`, `<code>_check.json` | every hard point, the weapon slots, triangles, every file with size and sha256; the check's result |

The check (`tools/recipe/check_export.py`, plain Python) reads the written glb the way the game will. It fails the export when: a
weapon slot has no hard point, or a weapon hard point names a slot, weapon or arc the Godot rules table does not have; a required point is
missing (a weapon point for every slot, `hp_core`, `hp_eng`, one `hp_rcs` and one `hp_board` on each side, and `hp_bay` when the Godot rules table gives the
ship a hangar); the breach count is not the class and faction count, the anchors do not cover the sections the count needs, or the
sides are more than one apart; a hard point is more than 0.012 of the ship's length off the mesh (the length is the x extent of the
glb's mesh box, so the limit scales with the ship; `hp_core` must be inside the hull's box). An engine point is the centre of
its bell's exit, and an open bell has no mesh there: an engine point over the limit passes only when the authored bell is there
(`open_bell`, issues 592, 967): mesh on its exit plane (within the smaller of the mesh limit and 0.25 of `extras.radius`
along the axis) at 0.7 to 1.15 of `extras.radius` from the axis in at least 10 of 12 sectors round it, a throat upstream
(mesh inside 0.9 of the radius within two radii forward), and
nothing in the exhaust path (no mesh inside 0.6 of the radius within two radii aft). A fixed forward torpedo point marked `launch_along_bore` sits in its open bore's mouth the same way: over the limit it passes only as the centre of an open bore (`open_bore`, issue 3752), proven by faces, never vertices alone: the mouth's narrowest wall at 1 to 1.25 of `extras.radius` all round, the lip on the exit plane, a closed back, and the faction's drawn torpedo (`godot/fx/munition_bodies/<faction>_torp.glb` at battle scale) seated on the point and slid out along the bore past the ship's box meeting no face (`open_bore_selftest.py`). The limit is not loosened for any point; a weapon rests aimed backward, a port
mount sits to starboard or the other way round, a forward weapon does not point forward, an engine does not point aft; a weapon
point lacks one of the eight extras in the table above or its extras slot, weapon or arc disagree with its name; a breach anchor
is closer than 0.03 (ship frame, `export7.BREACH_CLEAR`) to a part surface, or +Y is not its outward normal; the manifest entry is
missing or its counts disagree; a map the glb names is not in the folder; a turret the kit marks (a ship json part `turret`, or
one the blend marked, which the export records in `asset.extras.turrets_marked`) has no `turret_<n>` node of its own, or its
muzzles hang on the ship node (the export merged it), or a turret node lacks its turning mesh, a muzzle, an extra, sits off the
mesh, rests aimed aft or rests outside its own arc. Every point is read through the node tree, so a turret's muzzle is checked
where the turret puts it. `check_export_selftest.py` then breaks copies of the real
export (a slot's points removed, a point moved 0.05 of the ship's length off the hull, a gun turned aft, a port point mirrored to
starboard (a port weapon point, or on a ship with no port arc its port boarding origin, issue 618), `hp_core` removed, a weapon's `extras.socket` removed, an engine, rcs and board origin removed, a breach anchor removed,
a breach anchor moved onto a muzzle, a breach anchor turned to face in; on an export with turrets, the turrets folded back into
the ship mesh and the turning meshes taken away; for each open bell identified by a fresh check, that engine's radius doubled and its point
moved half a radius down its exhaust) and the check must refuse every copy, each for its own reason. `contract_selftest.py` proves the same check on the round 7 ship (C15s_23) in the sandbox, with its real Godot weapon
list and the 5 anchors the cruiser of the Hullbreakers gets from the table. An `unbaked=1` test export names its surfaces
`<code>_hull` and `<code>_parts` too, so the clearance is measured in the sandbox as on a baked ship.

**Turrets (issue 560; RULEBOOK 6.17, Ryan R219).** A turret gun turns to face its target in the game; a casemate or broadside
battery stays fixed. The blend says which guns turn in one of two ways (tools/blender/kits/shared/turrets.py): the kit puts an
empty `<id>_turret` at the ring centre (local +Z the turning axis, local +X the rest aim; properties turret=1, slot, weapon,
arc_lo, arc_hi, rest_yaw, rest_pitch) with the turning meshes as its children (the build-sheet kit does this while it builds), or
the kit lists its turning pieces in `TURRET_TURN` in its kit.py and stage 7 marks each turret socket in memory before it reads the
scene (the recipe Hullbreaker kit; the blend on disk is never changed). Stage 7 then joins each turret's turning meshes into
`turret_<n>_turn` under `turret_<n>` and hangs that turret's muzzles under it; everything else is joined into the ship mesh as
before. A kit that marks no turret exports exactly as before. The turret test ship (`tools/recipe/turret_fixture.py`, a small
test hull with the recipe kit's own turret parts, exported by this script with `unbaked=1`) is the game check's fixture
(`godot/render/test/fixtures/T560_fx/`, `godot/render/test/turret_check.gd`).

Stage 7 never copies into the game on its own (the build's ship folder is shared). Set `INSTALL_TO` to a Godot project folder to
install a checked export there. Stage 7 checks and hashes a snapshot of the GLB, its named maps and the manifest entry. It locks
the target project, stages and verifies the new files, and saves the old ship folder and cache files under `.stage7-replaced-*`
in that project. It rebuilds the cache for that ship, replaces `assets/ships/manifest.json` atomically, and checks the installed
hashes. `render/test/installed_ship_check.gd CODE` verifies the cache and the hard points and turrets that ShipView loads.
An install or readback failure restores the old ship, manifest and cache. `tools/recipe/manifest_merge_selftest.py` exercises
the install and rollback in a temporary project.
The ship cache builder reads the image files beside the GLB directly, even when the editor has an imported image with the
same path. An editor import can pair an old atlas with the new hull's UVs and leave black patches across its plating (issue 1082).
`render/test/install_refresh_check.gd` proves the route headless in user:// (an old hull with
damage and wreck, then a new one installed over it, plus a planted stale texture).
Squadron exports keep the design sheet's exterior and hard points. The build sheet's test rooms and seams stay in the blend because
wing deaths use the small-craft effect. Stage 7 requires an authored engine exit for the ribbon and writes `wing_role` on painted
exports. `SquadronWing` uses that role and the faction id from the asset manifest to find its cached scene. Give each craft its
own `game_code`, even when two craft use the same rules template. Installed readback exercises the faction wing through `ShipView`.
An off-surface squadron bomb outlet passes when its exported radius matches a round rim around its exit point, with a bore behind
it and a clear path ahead. The export self-test doubles the radius and moves the outlet to prove the check rejects both faults.
The Navy craft kit records the mouth width and height of its rectangular exhaust. Stage 7 reads those dimensions to verify the
four rim corners, recessed throat and clear exhaust at the authored exit plane. The export self-test moves the exit and doubles
each dimension separately to prove the check rejects each fault.
The target's install check also needs `tools/ci/check_guard.gd`, even when the playable build otherwise omits CI tools.
The issue 726 paint helper supplies that file only when missing and verifies its copied hash before installation.
It also backs up and refreshes the test-only `a4_shots.gd` and its scene in the playable build, so the requested camera 170
capture cannot silently fall back to an older harness's close views. Gameplay scripts are retained.

### Authored insides and weak seams (issue 557)

Stage 7 keeps every visible, non-proxy `role=interior` object and applies the hull's `skin` solidify modifier. It never
replaces an authored room with a flat cap. A build without interior geometry or authored seams fails export and readback.
The original materials, including interior paint, are retained; the inner skin gets a separate dark material. Interior
surfaces share the ship mesh and stay behind its opaque exterior until damage or separation exposes them. They still cost
triangles, surfaces, memory and renderer work: occlusion is not a promise of zero frame cost. Measure the #207 scene.

**The version 1 format** is the ship node's GLB `extras.voidsworn_destruct` dictionary. It contains `version: 1`,
`interior_materials: [material name, ...]`, and `seams: [{p: [x,y,z], n: [x,y,z]}, ...]`, all in the GLB ship frame.
Transverse seams have normal `[1,0,0]`; one built from a sheet also carries `path`, its plan path as `[x, z]` points in the
GLB ship frame (R226: it kinks round machines; the game's death cut follows it, issue 600). `machines: [{name, kind, lo,
hi}, ...]` gives each machine part's box (its fixed objects, the build's `machine` stamp, grouped by `grp`; a turret's
turning mesh is its own node), so a death rides each machine whole with one piece. An optional longitudinal seam has normal `[0,1,0]` and `span: [x0,x1]`, identifying
the transverse compartment it weakens; it is one level plane at its height, so a sheet sets that height clear of every machine
in its span (R226). A ship may carry several, one per compartment it peels (issue 618; `fx_death.gd` weakens the compartment
each span's middle sits in). Positions are points, normals are unit vectors. The writer converts Blender Z up
to glTF Y up once. Its inputs are the build's scene `r209_t_lines` and `r209_l_lines` (or the one `r209_l_line` of an older build); no default joints are supplied.
`interior_materials` names actual nonempty surfaces, including `<code>_inside_skin` for the retained inner liner.
The reader `fx_hull.gd` transforms seams into the hull analysis frame, accounting for ship scale, and recognises those
materials before the damage and fracture fallback. A GLB extra was chosen so installing the ship also installs its seams
and insides, without a sidecar that can go missing or old fixed chunks that would replace the current explosion.

`fx_death.gd` uses those seams as weak joints, with waves, kink, missing bite, chips, scorch and faction matter retained.
The number of main pieces follows the supplied structure; legacy ships without the extra keep the #167 fallback.
Authored rooms keep their geometry through wounds and death; `fx_breach.gd` removes the shell at the wound and keeps its
torn edge, without laying its generic cavity floor and frames over the authored room. Old hulls still get those floors.
An inner liner by itself fails readback: the export must also contain real room surfaces. The optional
`authored_interiors_check.gd -- --legacy-cache` PC check verifies every installed older asset keeps the legacy reader
and its original outside triangles.

Prove the written asset with `fx/test/authored_interiors_check.gd -- EXPORT/CODE.glb` in headless Godot, and compare the
same installed ship at camera 170 and 60 with `fx/test/authored_interiors_probe.gd -- AUTHORED LEGACY MOVED SHOTS` on the GPU.
`tools/recipe/interiors_export_probe.py` repeats the three exports from one baked blend (`variant=authored`, `legacy`,
`moved`); `moved` shifts the first transverse joint by 0.10 ship units in Blender before export. Optional `fixture=1` adds
six clearly named machinery marker boxes between Ab8's decks for the pipeline test, identically before each export;
these are test geometry, not production ship art. The legacy comparison
pins the exporter at commit `902388eb2fa3582bd26531be3e3ec38d8d01dfd0` (optional `baseline=REV` override). The capture probe
saves an installed scene and loads it through ShipView, then calls the production damage and death paths. Keep the raw
stills and record triangles, surfaces/draw calls and the #207 frame median and 4K GPU cost beside them. The only cost gate
is RULEBOOK 3.9. `check_export_selftest.py` proves that removing interior primitives or seams from a valid export fails.

**Not written yet (exactly what is left of the A4 set):**

1. `<code>_wreck.glb`: no fixed chunk file is needed for new recipe ships. The runtime fractures their exported shell and
   authored interiors near their exported weak seams, with the current irregular explosion. Older ship assets still load.
2. `<code>_damage.glb` and the `skin_<n>` hull patches in the ship glb: the breach holes and per-weapon damage. The `hp_breach`
   anchors (one per section and side, the class and faction count) are already there for it.
3. `<code>_emissive.jpg`: the glow is its own surface with an emissive factor; a sheet ship's engine glow carries its own map,
   `<code>_glow_emission.jpg` (issue 601); muzzles and lamps stay flat emissive.
4. One surface: the A4 ships have one mesh surface and one map set; a recipe ship has two atlases (hull, parts), so three surfaces.
   Merging them into one atlas is a bake-stage change (stage 5), not an export change.
5. `ships.json` rows in `godot/assets/ships` (the manifest entry is written by stage 7), and the R116 scene gate with the ship in
   a real battle.
6. The effects reading the points (the attach point service of audit finding 6): today the game still fires from its guessed side
   mounts and its box corners, so gun smoke does not start at the barrels, wings launch from the box centre, braking puffs sit on
   box corners and boarding picks its own point. The contract `HARDPOINTS.md` states the reader rules; that service is its own job.

## Standing checks every ship keeps (issue 363)

These are not one-off sheets. Every stage writes them into the job folder and stage 7 refuses to export a ship without them
(`tools/recipe/standing.py all`):

| Check | Where it runs | What it proves |
|---|---|---|
| outline per third, inner edge | stages 3 and 4 (`outline_thirds.py`) | the outline overlap for bow, midship and stern separately, reported against the gate and `outline_third_slack` (not a pass bar, RULEBOOK 5.8), and every third has the inner edge distances (median px and share within 6 px), so a wrong third cannot hide in the whole-ship average |
| outline from the second camera | stage 4 (`outline_battle.py`) | the same overlap per third at the game's battle camera (r 170) and the studio battle camera, against the B0 shape reference; this is the angle the player uses, not the concept camera |
| blink sheet | stage 5 (`blink.py`) | `bow_blink.gif`: the concept and the model at the fitted concept camera, alternating, so the bow can be flipped in front of Ryan |
| paint sides | stage 5 (`render.py`: concept, `below`, `side_s`) | the concept side, the underside and the far (starboard) side stills all exist; paint is judged on all three, not only the side the concept shows |
| texture licences | stage 5 (`standing.py licences`) | every downloaded texture under the job's `textures/` has its own line in `licences.json`: file, source, licence (CC0, CC-BY, CC-BY-SA, public domain or own work) and what it is used for |
| light sizes | stages 5 and 7 (`standing.py lights`) | every window and trim light declared in the ship json's `lights`, and every light a paint stack measured into the job's `lights.json` (issue 601), is at least `light_min_px` (2.0) pixels across on a 70 px ship at the battle camera; point lights (`"point": true`, R228 item 4: running lamps read by brightness) are reported, not held to that floor; with no lights it passes |

Round 7 delivered the first four as one-off scripts and sheets (`outline_thirds.py`, `sheets7pc.py`'s `bow_blink.gif` and
`far_side.jpg`); round 8 added the second camera (`outline_battle.py`). This job makes all of them standing stages and adds
the licence and light size checks. A ship's job folder therefore always holds `sil/outline_thirds.json`,
`sil/outline_battle.json`, `bow_blink.gif`, the paint side stills and `licences.json` (when textures are used).

The two new checks need the painter to record what it did. A bake that downloads a texture puts a copy (or a same-named
placeholder) in the job's `textures/` folder and writes `licences.json` with one entry per file: `file`, `source` (a URL or
"own work"), `licence` (CC0, CC-BY, CC-BY-SA, public domain or own work) and `used` (what the texture is for). A bake that
writes window or trim lights puts their size in pixels across on a 70 px ship into the ship json's `lights` block, for
example `{"windows": 2.5, "trim": 2.0}`. Empty `lights` means the paint has no such lights yet, not that the rule is waived.

## What is generic now and what is not yet

| Generic (any concept, any faction) | Per ship today | Next |
|---|---|---|
| stages 1, 2, 5, 6, 7; the outline overlap report and the standing checks (per third, inner edge, second camera, paint sides, blink sheet, licences, light sizes); the fitted concept camera; the shared plumbing (sockets, seating, scale rules, audit, tags, the muzzle, engine and bay registry); the hard point contract and its one count table (`kits/shared/hardpoints.py`); bake, LOD chain, cost bench; the game export, its hard points and its check | the hull module's block table (C15s: raised forward deck, deckhouse and tower tiers, hump, aft body, stern block, sponsons, modules, cargo blocks; `armA5.py`); the sockets in the ship json | a block table as data in the ship json, so a new hull needs no Python; the wreck and damage glbs and the scene gate (stage 7, list above) |
| the Hullbreaker kit and paint (`kits/hullbreakers/`); the paint stack for sheet ships (`kits/shared/paint_stack.py`, the Hullbreakers' `kits/hullbreakers/stack.py`, the Eclipse's `kits/eclipse/stack.py`, the Sunward's `kits/voidsworn/stack.py`, the Hegemony's `kits/hegemony/stack.py`) | | a kit per faction: Glasswrights, Eclipse, Chorus, each with its own shape language and paint |

The section fits in stage 3 (`b0trace.py`) are generic; turning them into the hull module's knot table was a hand step in round 5
(smoothed and squared up), and the block table is a design step: which blocks the concept has. That is the one creative step left
in the recipe, and the next change makes it data.

## The worked example: C15s_23, Ab8 (issue 209 rounds 6 to 8)

- Ship file: `tools/recipe/ships/C15s_23.json`; hull module `armA7` (round 5's traced hull with round 7's bow pass, plus the
  kit; `armA6` is the same ship before the bow pass); tune `tools/blender/r209/tune5_P.json`; concept camera
  `docs/shots/ship_pipeline/route209/round4/concept_camera.json`; game ship `c_marauder`, game code `C15s_23`.
- Kit: `tools/blender/kits/hullbreakers/kit.py` and `paint.py`.
- Reports and sheets: `docs/shots/ship_pipeline/route209/round6/README.md`, `docs/shots/ship_pipeline/route209/round7/README.md`.
- The outline overlap after round 7 reads 89.7 percent (scored from the PC glb; the game export 89.6), under the 90 point it
  was once scored against: the bow pass cost 0.3 against Ab6's 90.0. Per third (`outline_thirds.py`, audit pass 2 finding 13):
  bow 90.3 (Ab6 91.0), midship 90.7, stern 85.1. The old gate exited on that low whole number; it is now reported, and R156 puts
  the bow's look ahead of the score.
- Round 8 (`docs/shots/ship_pipeline/route209/round8/README.md`): hull module `armA8` (the bow third fitted by
  `tools/blender/r209/fit8.py` to the concept outline and its traced near deck edge, numbers in `fit8_bow.json`). Outline after
  round 8: bow third 91.5, midship 90.6, stern 85.0 (the per-third floor at gate 90 and slack 5 is 85.0), whole 90.3 (over the
  90 gate), bow inner edges within 6 px 46.4 percent. Second camera (`outline_battle.json`): game camera bow 85.2, midship 90.9,
  stern 85.8, whole 87.7; studio camera bow 74.6, midship 90.7, stern 89.2, whole 86.0 (against B0, not the concept).
- The round 7 game export has 28 hard points: 18 gun muzzles (its 4 weapon slots), 3 engines, 6 breach anchors and 1 core. Under
  the contract the ship gets 5 breach anchors (Cruiser, 4 from the class table, +1 for the Hullbreakers) plus 2 braking origins and
  2 boarding origins, so a PC re-export (stage 7) is needed before this ship matches the contract; this job did not run one.
- Stage 5 lesson (round 8): thin plates and edge-on bevels can bake from the wrong side. A bevelled deck lip that `smart_project`
  unwraps as one island seen edge-on, or a thin plate whose top and underside share texels, takes the underside's paint (the
  belly) on the top. Build deck lips with square edges, turn inside-out plates outward, and give downward faces high on the ship
  their region's band in `paint.py`. Check the bow deck in the concept-rig render after every bake.
- Stage 5 paint check: `tools/blender/r209/preview7.py ... light=game` renders under the game's key, fill and ambient, so a colour
  that goes pink or salmon in the game shows up in the sandbox before a PC bake. Confirm in the game capture.
- `shape_ref_yaw` 22.0 is the C15s_23 value (its shape reference turned into the ship frame); a new ship measures its own.
