# Triangle diet: where the triangles go, and the shared cut (issue 2411, Wave 2 prep; issue 1684)

**Verdict.** The weight is in the two factions' own part kits, not the shared kit. The shared kit now carries one safe cut,
the buried-face diet, which takes C14s_23 from 232k to 166k triangles (glb 24.7 MB to 17.8 MB) and I15_11 from 883k to 749k
(38.9 MB to 33.7 MB) with no change to anything the battle camera can see. The rest of the diet is a list of faction-kit cuts
for the Wave 1 stack jobs (issue 2409 owns the ithar and hullbreakers kit files), below.

Read at: main 6f70d359 plus branch opus/issue-2411. All numbers are cloud Blender 4.5 (pip bpy 4.5.4) builds of the build
sheets, the glbs are cloud stage 7 exports at 1024 maps (glb size is geometry only: the maps are written beside it). Godot
4.7.2 headless ran the death seam checks. Model and effort: Claude Opus 5.5, default effort.

## How it was measured

`tools/recipe/tri_report.py` (new, with `tools/recipe/test/tri_report_selftest.py`) opens a built blend and sorts every
triangle by part kind and by what the camera can see. Rays are cast from the camera rig's whole tilt range (12, 34, 60 and
87 degrees above the board, all the way round the ship) at the camera 26 pixel size, so "never seen" holds at the closest zoom.

| label | meaning | waste? |
|---|---|---|
| visible | a battle view ray hits it | no |
| buried | never hit, and another surface sits within 1 percent of the length straight in front of it | yes, if nothing shows it broken |
| wall | never hit, faces into the ship (inner face of a thick hull or pane: shows on a wreck, RULEBOOK 5.4) | no |
| belly | never hit, faces open space (underside: worked belly 4.1, wrecks turn over) | no |
| tiny | never hit and smaller than one camera 26 pixel: over-divided | partly |
| insides | Interior Kit V2 and every inside object (RULEBOOK 5.4) | no, kept |

Plus duplicate faces (two objects with a face in the same place) and slivers (visible faces under a quarter of a camera 26
pixel). "Tris per px" is visible triangles per camera 170 pixel of that kind: above about 10 the camera cannot show them.

Run it: `blender -b JOB/build/CELL.blend -P tools/recipe/tri_report.py -- OUT_DIR` (about 1 minute for an escort, 5 for I15_11).

## Per hull (full tables: [triangle_diet_2411/](triangle_diet_2411/))

| hull | sheet | triangles | visible | buried | wall | belly | tiny | insides | biggest kinds |
|---|---|---:|---:|---:|---:|---:|---:|---:|---|
| C13s_23 | corsair_A18 | 192,848 | 43,557 | 47,126 | 9,270 | 4,893 | 79,298 | 8,704 | plates 141k, rivets 22k, engines 10k |
| C14s_23 | corsair_A19 | 230,458 | 49,425 | 53,483 | 9,154 | 5,324 | 101,856 | 11,216 | plates 162k, rivets 26k, engines 9k |
| C15s_23 | corsair_A17 | 93,884 | 42,316 | 21,256 | 12,365 | 4,319 | 5,632 | 7,996 | rivets 27k, engines 18k, guns 11k |
| C16s_23 | corsair_A20 | 237,262 | 56,599 | 44,987 | 12,267 | 7,654 | 103,135 | 12,620 | plates 151k, rivets 24k, engines 19k |
| C19_51 | corsair_A16 | 164,356 | 65,925 | 15,110 | 9,268 | 1,974 | 58,863 | 13,216 | rivets 76k, engines 21k, guns 14k |
| I15_11 | ithar_GP1 | 883,186 | 175,821 | 475,282 | 120,916 | 29,001 | 37,086 | 45,080 | leaves 201k, ribbons 201k, silver tubes 185k, panes 174k |
| I16_11 | ithar_GA1 | 502,572 | 121,983 | 245,453 | 86,975 | 17,316 | 8,053 | 22,792 | mosaic 154k, ribbons 100k, silver 85k, leaves 84k |

What it says:
- **Insides are not the problem.** Interior Kit V2 is 4 to 9 percent of every hull. Nothing here cuts them.
- **Hullbreakers: plates and rivets are 74 to 85 percent of C13s, C14s and C16s** (C15s_23 and C19_51 carry few plates). About 13,000 plate slabs per escort at 12
  triangles each, plus weld beads. Half the plate triangles are too small to see even at camera 26 (thin side walls), a
  quarter are buried (the plate's sunk underside). Modelled rivets run 80 to 250 triangles per camera 170 pixel and on most
  hulls two thirds are smaller than a camera 26 pixel, while the paint stack already bakes rivets into the normal map.
- **Glasswrights: the woven ribbons, leaves and their silver tubes are two thirds of I15_11.** 60 to 77 percent of their
  triangles are never seen: the undersides of 48 ribbons and leaves (8,368 triangles each) pressed onto the panes, and silver
  tubes at 106 triangles per camera 170 pixel. The pane hull's 70k "wall" triangles are its smoked inner lining (R427): kept.
- **Duplicates and slivers are noise** (under 350 per hull). Over-divided bevels show up as "tiny", not slivers.

## The shared cut: `tools/blender/kits/shared/diet.py`

Deletes an outside face only when both hold:
1. its front side lies inside another object's closed skin (odd crossings of that object's faces along all six axes, tested
   at the face centre and its three or four corners), so nothing shows it intact or broken; and
2. no battle view ray reaches it (the report's views at the camera 26 pixel size) as a second guard, because coincident skins
   fool the crossing count (C14s_23's RC1 slab: 96 faces kept by this guard; I15_11: 111).

Never touched: insides, the inner faces of thick hulls and panes, the underside, turret turn pieces and door lobes (they
move), objects with a live modifier. Kept faces keep their shading: on smooth objects their corner normals are set back as
custom normals (without that, I15_11's ribbon edges shaded a little differently at camera 26).

It runs in stage 5 (`tools/blender/r209/bake_sheet.py`, right after the sheet is built, before the paint) for ships whose
recipe json says `"diet": 1`. The two pilots (`corsair_A19.json`, C14s_23, and `ithar_GP1.json`, I15_11) are held at `"diet": 0`
after review (PR 2424); issue 2425 fixed both blockers: the game's death cut now caps only loops the cut made (a tear
edge borders two pieces, a rim the mesh already had borders one, `godot/fx/test/cut_rim_2425_check.gd`), and the cover test
requires one common solid (`common_cover`, Artoo). They go to `"diet": 1` in the PC job that re-exports them, times
their cut and takes the look_bench pictures (issue 2425). The A16 death seam fixture (`godot/fx/test/fixtures`) does not opt in, so its record holds;
turning the diet on for C19_51 means rebaking that fixture (Board).

## Before and after (cloud quick builds)

| | C14s_23 before | C14s_23 after | I15_11 before | I15_11 after |
|---|---:|---:|---:|---:|
| glb triangles | 231,954 | 165,999 (-28%) | 883,186 | 748,600 (-15%) |
| glb size (geometry, 1024 maps beside it) | 24.7 MB | 17.8 MB | 38.9 MB | 33.7 MB |
| visible triangles (tri_report) | 49,425 | 49,424 | 175,821 | 175,821 |
| detail check (1024 bake, today's floors) | PASS 1.62 / 0.304 / 0.146 | PASS 1.90 / 0.289 / 0.140 | PASS 6.98 / 0.034 / 0.087 | PASS 7.21 / 0.035 / 0.089 |
| check_export | PASS | PASS | PASS | PASS |
| death seam (Godot 4.7.2) | failures=0 | failures=0 | failures=0 | failures=0 |

Detail numbers are normal relief (deg) / albedo contrast / roughness spread; floors Hullbreakers 1.26 / 0.160 / 0.070,
Glasswrights 0.47 / 0.020 / 0.010. No floor was touched.

**No visible loss.** Shape-only stills (stage 4 build, the build's own colours, Cycles, same camera and seed) at camera 170 and
camera 26, the game's lens and tilt, cropped round the ship at the game's pixel scale:
- C14s_23: 0 pixels changed at camera 170, 0 at camera 26.
  [camera 170](triangle_diet_2411/geo_C14s_23_c170_pair.jpg), [camera 26](triangle_diet_2411/geo_C14s_23_c26_pair.jpg)
- I15_11: 18 pixels at camera 170, 795 of 434k at camera 26, all single specular sparkle pixels on the silver ribbons (median
  change 12 of 255; a zoomed crop shows no shape change).
  [camera 170](triangle_diet_2411/geo_I15_11_c170_pair.jpg), [camera 26](triangle_diet_2411/geo_I15_11_c26_pair.jpg)
- An independent ray check (`contrib/opus/tools/issue2411/diet_vis_check.py`: 40 percent finer grid, views turned 15 degrees,
  other tilts) finds 18 deleted triangles of 66k on C14s_23 hit by 23 of 13.8 million rays, and 94 of 135k on I15_11 hit by 162
  of 15 million rays: edge-on grazes, below one pixel, which is why the stills show nothing.
- Painted stills ([C14s_23 camera 26](triangle_diet_2411/C14s_23_c26_painted_pair.jpg),
  [I15_11 camera 26](triangle_diet_2411/I15_11_c26_painted_pair.jpg), and the camera 170 pairs beside them) differ in the paint
  grain everywhere, because the atlas is packed again with fewer faces and the procedural paint lands on new texels. Same look,
  new grain: what any rebake does. Judge the shape on the shape-only pairs.

## Faction-kit cuts for the Wave 1 stack jobs (not made here; 2409 owns these files)

Biggest first, with what the report says each is worth. Each needs its own camera 26 look, because these do change what a
close look can see.

**Hullbreakers (`tools/blender/kits/hullbreakers/`)**
1. Modelled rivets (`parts.plate_slab` rivets, `rod(..., 6)` with both caps; `plating.py` rivets_share): 22k to 76k per hull,
   80 to 250 triangles per camera 170 pixel, two thirds below a camera 26 pixel on every hull but C15s_23; the stack already bakes rivets
   (`stack.py` rivets=1). Drop modelled rivets below a size and let the bake carry them, or 4 sides and no foot cap. Worth
   about 15k to 60k per hull (C19_51 the most).
2. Plate side walls (`plate_slab`: a 6-face box per plate, about 13,000 plates per escort): about 65k to 80k "tiny" triangles
   per escort are side walls thinner than a camera 26 pixel. A plate thinner than a pixel at camera 26 could drop its side
   walls (the lap edge reads from the normal bake), or the plater could lay fewer, larger plates. Worth 40k to 70k per escort.
3. Weld beads (`plating.py`: `HP.rod(qa, qb, rr, 5)` per segment, capped at both ends, up to 12 segments per edge): every inner
   cap sits inside the next segment of the same object (the shared diet keeps same-object faces). One continuous tube per edge,
   no inner caps, would halve the bead triangles.
4. Hullbreaker parts (engines 9k to 21k, launchers and tubes at 17 to 85 triangles per camera 170 pixel): their own `revolve`
   segment counts (`parts.py` keeps its own copy of geom) are 16 to 24 round on parts a few pixels wide at camera 170.

**Glasswrights (`tools/blender/kits/ithar/hull.py`)**
1. Ribbons and leaves (`gw.Ribbon`, 8,368 triangles each, 48 on I15_11): 60 to 77 percent never seen; their undersides face the
   pane through a hair gap (so the shared diet cannot prove them buried). Build them as a top shell with a short skirt, no
   underside. Worth about 200k on I15_11 and 90k on I16_11.
2. Silver tubes (`tube_mesh(..., 6)` along every ribbon edge): 185k on I15_11 at 106 triangles per camera 170 pixel, two thirds
   buried. Fewer points along each tube (the points follow the ribbon's own sampling) and only the exposed half. Worth about
   120k on I15_11.
3. The pane hull (`mosaic_core` nu=200, nv=128 per side, 87k each) carries the smoked lining on its inner face (R427, kept).
   The inner face could be sampled at half the outer's density, since it shows only on cuts. Worth about 35k per side.
4. Glasswright guns (35k on I15_11 at 69 triangles per camera 170 pixel).

Together these would take the escorts to roughly 80k to 120k triangles and I15_11 to roughly 350k to 400k (estimates from the
report, not built).

## Also found

- **The C14s_23 sheet did not build on main.** Godot's table gives c_reaver `scatter T`, the sheet still had guns S4 and S5 on
  arc S, so `contract.slot_map` refused it. Fixed here (two lines, `slot='T'`); the 2409 thread hit the same and left its copy
  uncommitted.
- C19_51's 76k rivets are the single biggest cut in the Hullbreaker family.
- The plan's "I15_11 36.7 MB, I16_11 20.4 MB" are the installed glbs; the cloud export of today's GP1 sheet is 38.9 MB.

## Not done here

No rebake or publish, no PC job, no game files, no floor changed. The PC pilot bakes for C14s_23 and I15_11 pick up the diet
from their recipe json. A solo GPU frame-time run of the 1645 layout (plan, 1684 done-when) is still for the Board to queue.
