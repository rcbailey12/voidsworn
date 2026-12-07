# Issue 3020 r1: battle light shadow floor

Code commit: 6a451f26 (branch claude/project-thread-wrnux4, base main d0d82bd9).

## What changed (godot/render/look.gd, V2 only)

| Value | Main (R545 first numbers) | 3020 r1 |
| --- | --- | --- |
| ambient share of key 6.9 | 0.00362 (energy 0.025) | 0.04 (energy 0.276) |
| fill share of key 6.9 | 0.00681 (energy 0.047) | 0.032 (energy 0.221) |
| shade floor (ambient + fill) / key | about 1 percent | about 7 percent (old pre-R545 look: 35 percent) |
| key shadow_blur | 1.0 (Godot default) | 1.6 |

Key direction, key energy, rim, per-faction READ numbers, sky and fog are unchanged. The fill keeps its fog budget
(its fog energy is still scaled back to KEY_ENERGY x FILL_SHARE); ambient does not inject into fog. No paint, no hue,
no per-ship values (R523, R545).

## Cloud direction check (not the PC look)

`3020r1_shadow_floor_cloud_6a451f26.png`: lavapipe Forward+, stand-in shapes (sphere for the O1_37 station, a slab
with a turret well, a Corsair-coloured block with slots, a Glasswright pearl capsule) drawn with the real LOOK.apply
lights and LOOK.hull materials, no baked hulls and no sky lobes. Probe: godot/render/test/shadow_floor_probe.gd. Full
numbers: `probe_stats_6a451f26.txt`. Mean luminance out of 255:

| Stand-in (shadow quarter view) | Darkest third, main | Darkest third, r1 | Lit top tenth, main | Lit top tenth, r1 |
| --- | ---: | ---: | ---: | ---: |
| Station sphere | 4.6 | 38.3 | 155.6 | 159.2 |
| Meridian turret well | 2.9 | 28.9 | 162.2 | 164.9 |
| Corsair slots | 0.8 (9.1 % pure black) | 10.8 (0 %) | 154.9 | 156.6 |
| Glasswright pearl | 7.2 | 49.2 | 101.9 | 115.2 |

Lit sides move under 4 levels except the pearl's lit tenth on the shadow view, which picks up the fill.
The jagged cast-shadow edge on the sphere is still visible in the cloud render (shadow map resolution in a 20 unit scene
under lavapipe); blur 1.6 softens it a little. The PC look decides whether O1_37's terminator is clean.

## PC look for the Board to queue (pc-out-3020r1)

Same set as pc-out-2569r7 (587e60b1_vs_3d2d2bdc), now main vs this branch head:
- pilots V16_37, H10_23, D21_23, C14s_23, I15_11, B20_11 at cameras 26 and 170 (world sky);
- fleet sheets on all six skies (world, nebula, deep, frontier, boneyard, storm), which carry O1_37, H4_11, C19_51;
- moments d_cruiser and p_crit.
Pass: no #000000 shadow areas on O1_37, Meridian turret wells or the Corsair stern; Glasswright shade cool pearl-grey,
not charred; lit-side contrast kept; empty sky within 2 levels of main. Then a Neon look.

# Issue 3020 r2: shadowed metal, SSAO, grazing terminator

Code commit: 78d27d0a (branch claude/project-thread-g2ws45, on run 1's bdcc6d40). Answers Neon's look on run 1
(contrib/neon/reviews/look_3020r1_d0a40287.md, FIX FIRST but close). Flat ambient and fill stay at run 1's numbers.

## What changed

| Value | Run 1 | Run 2 | Why |
| --- | --- | --- | --- |
| cool specular shade floor (sky reflections, side turned away from the sun) | none | linear (0.10, 0.13, 0.17) | metal takes almost no diffuse ambient, so run 1 left the Corsair nozzle 24 % #000000; this lifts shadowed metal through its reflection and leaves the lit side alone |
| SSAO intensity, detail (Max) | 1.6, 0.5 | 1.0, 0.2 | SSAO over the baked AO crushed deep recesses; the detail pass drew the wormy mottling on O1_37's shadowed rock |
| key shadow normal bias, depth bias | 0.22, 0.06 | 0.4, 0.08 | the sawtooth terminator under the grazing key; still a fifth of the old 2.0, so contact shadows stay on the decks |
| key cascade blend | off | on | one shadow edge where a broad hull crosses a cascade split |
| look bench shadow reach | fixed 600 | the game's own reach (LOOK.shadow_reach, camera distance plus the 30 x 22 board's half diagonal) | the battle already does this each frame; the bench drew shadows up to twice as coarse as the game |

All V2 only: with V2 off, the sky floor is zero and SSAO, bias and cascades are as before (render/test/ship_look_v2_check.gd).
Files: render/look.gd, world/world_sky.gd (fleet_shade_floor), world/world.gd and scenes/battle/battle.gd (pass it to
the sky), bench/look_bench.gd (shadow reach).

## Cloud direction check (not the PC look)

`3020r2_shadow_floor_cloud_78d27d0a.png`: the run 1 probe plus the game's sky reflection lobes and an open engine bell
(metal 0.85) seen from behind. Numbers: `probe_stats_78d27d0a.txt`. Mean luminance out of 255:

| Stand-in | Darkest third main / r1 / r2 | Lit top tenth main / r1 / r2 |
| --- | --- | --- |
| nozzle bell, looking in | 19.4 / 27.3 / 46.0 | 36.1 / 49.2 / 65.5 (the bell's brightest is its shaded inside) |
| nozzle bell, shadow quarter | 0.7 (41 % pure black) / 5.3 / 7.0 | 88.2 / 93.4 / 95.5 |
| Corsair slots, shadow quarter | 1.3 / 13.0 / 18.1 | 143.8 / 146.7 / 151.3 |
| station sphere, shadow quarter | 5.3 / 39.9 / 41.9 | 151.4 / 156.6 / 159.6 |

Lavapipe's SSAO barely moves these stand-ins (rows with only the SSAO change matched run 1 to within 2 levels), and they
have no baked AO, so the SSAO and terminator parts are judged only on the PC. The bell's lit rim moves about 2 levels;
the slots' lit tenth moves 4.6, the most of any lit number.

## PC look for the Board to queue (pc-out-3020r2)

Same set as pc-out-3020r1, main vs this head: six pilots at cams 26 and 170, fleet sheets on all six skies (O1_37,
H4_11, C19_51), moments d_cruiser and p_crit, full-size crops 33_O1_37, 03_H10_23, 12_C14s_23, 23_I15_11. Sky stat may be
skipped until issue 3031. Pass: no pure-black nozzle cone on C14s_23, no #000000 pockets under O1_37's overhang or in its
lower bay, a clean ridge terminator, no AO mottling, lit contrast as run 1. Note for the comparison: main's bench still
draws shadows at reach 600, so part of any terminator change in the after column is the bench now matching the game.

# Issue 3020 r3: the last black pockets (baked AO floor, sky smoothstep)

Code commit: c1455e40 (branch claude/project-thread-hktgfj, on run 2's 32f6b507). Answers Neon's look on run 2
(contrib/neon/reviews/look_3020r2_fb32cd63.md, FIX FIRST). Lights, SSAO, bias and the specular shade floor stay at run 2.

## Cause

Godot 4 multiplies the ambient light and the sky reflections by a material's AO texture at full strength
(ao_light_affect only sets the AO's share of the direct light). The repo's O1_37 AO map bakes 0 under 0.7 % of its
surface (2 % under 0.1) and C14s_23's under 3.2 % (6 % under 0.1), sampled by area on hulls_hi. A pixel with AO 0 that
the key does not reach gets no ambient and no sky reflection at all, so no flat floor (run 1) or specular floor (run 2)
could lift those pockets or the nozzle cone. Separately, run 2's sky shade floor used smoothstep(0.1, -0.5, x): edges
reversed, undefined in SPIR-V. Lavapipe computes it as the formula (the same as the fix), so the cloud probe could never
show that part; on the RTX 5080 it may have returned 0.

## What changed

| Value | Run 2 | Run 3 |
| --- | --- | --- |
| baked AO texture floor (V2 "ao_floor") | none (AO 0 kills ambient and reflections) | 0.3: AO = 0.3 + 0.7 x map |
| sky shade floor ramp (world_sky.gd) | smoothstep(0.1, -0.5, sun_side), undefined | 1.0 - smoothstep(-0.5, 0.1, sun_side) |

How: LOOK.ao_floor folds the floor into the material's AO channel mask (Godot reads AO as dot(texture, mask); the
mask's alpha weight is the floor, alpha is 1 on these RGB maps), so there is no texture copy and no cost. It runs in
LOOK.hull for every hull and station (V2 only), fx_hull.gd's damaged hull shader keeps it, and the old O1_37 fallback in
board.gd takes it. ORMMaterial3D and AO-in-alpha materials are left alone. render/test/ship_look_v2_check.gd checks the
mask (off: unchanged; on: floored; damaged: kept) and that every smoothstep in the sky reflections has its edges in order.

## Cloud direction check (not the PC look)

The probe now also draws the real hulls_hi O1_37 and C14s_23 meshes with their own baked AO maps (render/build_assets.gd's
material: vertex cavity as albedo, AO in red, normal map). Sheets: `3020r3_O1_37_cloud_c1455e40.png`,
`3020r3_C14s_23_cloud_c1455e40.png` (left run 2, right run 3). Numbers: `probe_stats_c1455e40.txt`. Out of 255:

| Real mesh, view | Pure black run 2 / r3 | Darkest third run 2 / r3 | Lit top tenth run 2 / r3 |
| --- | --- | --- | --- |
| O1_37, view 3 | 0.0 % / 0.0 % | 36.2 / 37.9 | 186.5 / 187.7 |
| O1_37, view 4 | 0.0 % / 0.0 % | 41.4 / 42.8 | 172.8 / 173.6 |
| C14s_23 stern, view 5 | 0.5 % / 0.0 % | 8.6 / 9.9 | 141.5 / 142.1 |
| C14s_23 stern, view 6 | 0.2 % / 0.0 % | 7.9 / 9.5 | 74.7 / 75.8 |

The cloud does not reproduce the PC's 24 % black nozzle cone or O1_37's 12 to 20 % pockets: the PC draws the painted
A4 glbs, not hulls_hi, under the real battle sky, and lavapipe hides the smoothstep bug. What the probe shows is the
mechanism: the last pure-black pixels on the real meshes are the AO-0 ones, and the floor clears them while the lit
tenth moves about 1 level. The PC look decides.

## PC look for the Board to queue (pc-out-3020r3)

Same set as pc-out-3020r2, main vs this head (offline pilot sheets allowed): six pilots at cams 26 and 170, fleet sheets
on all six skies, moments d_cruiser and p_crit, full-size crops 33_O1_37, 03_H10_23, 12_C14s_23, 23_I15_11, with the
pocket boxes from Neon's run 2 review re-measured. Pass: the C14s_23 middle nozzle cone and O1_37's overhang, bays and
strut underside out of #000000 (still the darkest parts of each hull), lit contrast as run 2. O1_37's ridge sawteeth
and slope mottling are asset properties (Neon, run 2) and not judged here.

# Issue 3020 r4: the AO floor reaches the drawn hull (code f4f716f9, base c238242f + main)

## Why run 3 changed nothing on the PC

Neon's run 3 look (contrib/neon/reviews/look_3020r3_6b963ecc.md) was right, and the cloud now reproduces it.
ShipView draws `LOOK.fitted()`'s copy of each hull material (ship_view.gd `_detail_fit`), not the `LOOK.hull()` result.
`fitted()` made that copy with a bare `duplicate()`, which rebuilds the AO channel mask from the plain enum and drops
`ao_floor()`'s RenderingServer mask, while the copied `look_ao_floor` meta still said "floored". Every V2 hull with a
detail layer (all six factions) lost the floor. Run 3's checks and probe read the `hull()` material, so they passed.

## What changed

- `render/look.gd`: `hull_copy()` is the one way to copy a hull material after `hull()`: it re-applies the floor on the
  copy when the source had it. `fitted()` uses it. `ao_floor()` stamps `look_ao_floor_id` (the material's own instance
  id) and `ao_floor_held()` tells a floored material from a copy that only kept the meta, on any renderer.
- Same leak, other copies: `a4_props.gd derelict()` (hulk finish copies) and `fx_weapons.gd _dark_nozzle()` (the dark
  nozzle copy a launch shot swaps in) now use `hull_copy()`. `a4_props.gd _o1()` (the A4 O1_37, only on the
  VS_1767_OLD path) gives its AO surfaces floored copies; its old look is otherwise unchanged.
- No number changed: `ao_floor` stays 0.3, `world_sky.gd`'s smoothstep fix stays (it changed 0 px on the PC, not counted).

## Checks (cloud, Godot 4.7.2)

- `ship_look_v2_check.gd`: new assertions that the fitted copy holds the floor itself (own id, and the mask on a real
  renderer), that a bare `duplicate()` is caught, and that `hull_copy()` keeps it. On c238242f's look.gd it fails
  (`fitted hull copy holds the AO floor itself (id 0, mask <null>)`); on f4f716f9 it passes.
- `shadow_floor_probe.gd` (lavapipe): real meshes now go through `LOOK.hull()` then `LOOK.fitted()`, and the probe exits 1
  when a fitted copy lacks the mask. On c238242f's look.gd: exit 1, mask `(1, 0, 0, 0)` where `(0.7, 0, 0, 0.3)` is wanted,
  and its numbers equal the no-floor run 2 row exactly (the PC's "pixel-identical" finding). On f4f716f9: exit 0.
  Numbers: `probe_stats_c238242f_fitted.txt`, `probe_stats_f4f716f9.txt`. Sheet: `3020r4_fitted_floor_cloud_f4f716f9.jpg`.

| Real mesh, view (via fitted) | Pure black r3 / r4 | Darkest third r3 / r4 | Lit top tenth r3 / r4 |
| --- | --- | --- | --- |
| O1_37, view 3 | 0.0 % / 0.0 % | 34.4 / 36.1 | 182.7 / 183.9 |
| O1_37, view 4 | 0.0 % / 0.0 % | 39.5 / 40.9 | 169.4 / 170.2 |
| C14s_23 stern, view 5 | 0.7 % / 0.0 % | 7.4 / 8.7 | 136.5 / 137.2 |
| C14s_23 stern, view 6 | 0.1 % / 0.0 % | 7.0 / 8.4 | 74.4 / 75.7 |

Lavapipe still does not show the PC's black pockets (different meshes and sky), so this is direction only.

## PC look for the Board to queue (pc-out-3020r4, LOOK3020R4)

Same set and pocket boxes as pc-out-3020r3, main vs this head. Pass: the C14s_23 middle nozzle cone and O1_37's
overhang, bays and strut underside out of #000000 and still the darkest parts of each hull; the six faction pilots and
fleet sheets show no washed-out recesses now that the 0.3 floor really reaches every hull (first time on the PC); lit
contrast as run 3. If the nozzle cone is still black with the floor live, the next step is easing `fr_trough`'s cut
of `fleet_shade_floor` in world_sky.gd, not more flat ambient.

# Issue 3020 r5: the sky floor straight up, the last O1_37 pockets (code 15e9ac63, base 9749e39b)

Answers Neon's run 4 look (contrib/neon/reviews/look_3020r4_2ef82f93.md on neon/issue-3020-look-r4-2ef82f93-partial,
FIX FIRST). Lights, SSAO, bias and the run 4 AO plumbing are unchanged.

## Cause (checked in source)

Neon's numbers hold. world_sky.gd gated `fleet_shade_floor` by `1 - smoothstep(-0.5, 0.1, sun_side)`. The V2 sun sits
at +0.13 straight up, so the gate is exactly 0 at the zenith, and also 0 on every reflection that leans the least bit
sunward. Summed over the whole sky cubemap, the floor was 0 on about five eighths of all directions, and the darkest
radiance anywhere was 0.0012 straight up and 0.0023 on the band square to the sun at the bench pitch, against 0.15 on
the far side. Easing `fr_trough` alone could not change that, because the gate multiplies it by 0.

## What changed

| Value | Run 4 | Run 5 | Why |
| --- | --- | --- | --- |
| sky shade floor share (world_sky.gd `fleet_shade_min`, cubemap pass only) | 0 where sun_side >= 0.1 and straight up | at least 0.4 in every direction | the darkest sky reflection rises from 0.0012 to 0.051 (linear); the far side and the sun side lobes stay as they were |
| baked AO floor (look.gd V2 `ao_floor`) | 0.3 | 0.4 | the O1_37 overhang fold and upper-right bay are rock and bay walls, not only metal; 0.3 showed no washed-out recess on any faction, and it only moves texels the map bakes dark |

`fleet_shade_min` scales `fleet_shade_floor`, which is zero with V2 off, and the visible sky pass never draws the
reflection gradient, so what the sky shows is unchanged (Ryan's approved sky). The lower sky gets the same share: under
the bench pitch (polar 0.98) walls facing the camera reflect the lower sky at the same angle, gated the same way.

Which O1_37 pockets each part should lift (to be confirmed on the PC): the lower-right groove (dark metal) and the
metal walls of the upper-right bay by the sky floor; the overhang fold (deck in the overhang's cast shadow plus the
crease) by both; the bay's deep interior by the AO floor. No change to the model: the black is lighting and AO, and the
geometry reads well once lifted (Neon kept the ridge and mottling as asset notes).

## Checks (cloud, Godot 4.7.2)

- `ship_look_v2_check.gd`: new assertion that the sky floor keeps 0.35 to 0.5 of itself in every direction. Fails on
  9749e39b (no `fleet_shade_min`), passes on 15e9ac63. `sky_r512_check.gd` passes (sky shader isolation and cubemap rules).
- `shadow_floor_probe.gd`: a dark metal ball wholly in the cast shadow of a block, seen at the look bench's pitch (view
  7), reflects every direction of the cubemap, so it shows the zenith hole directly. A "run4" row puts the share back to 0.
  Numbers: `probe_stats_15e9ac63.txt`. Sheet: `3020r5_sky_floor_cloud_15e9ac63.jpg` (x3 brightness, left run 4, right run 5).

| Stand-in, view | Darkest third run 4 / r5 | Lit top tenth run 4 / r5 |
| --- | --- | --- |
| metal ball in cast shadow, view 7 | 7.6 / 12.1 (darkest 5 % of its top quarter 5.1 / 9.9) | 44.7 / 45.4 |
| nozzle bell, shadow quarter, view 1 | 7.0 / 11.8 | 95.5 / 97.5 |
| Corsair slots, shadow quarter, view 1 | 18.1 / 18.6 | 151.3 / 151.6 |
| O1_37 real mesh, view 3 | 36.1 / 38.8 | 183.9 / 184.7 |
| C14s_23 real mesh, stern view 6 | 8.4 / 9.6 | 75.7 / 78.4 |

Lit tenths move under 3 levels everywhere. Lavapipe never drew the PC's pure black (other meshes, no A4 paint, its own
SSAO), so this is direction only. The probe's mask tints are now 28 apart, so all eight parts are measured.

## PC look for the Board to queue (pc-out-3020r5, LOOK3020R5)

Same set and pocket boxes as pc-out-3020r4, main vs this head: six pilots at cams 26 and 170, fleet sheets on all six
skies, moments d_cruiser and p_crit, full-size crops 33_O1_37, 03_H10_23, 12_C14s_23, 23_I15_11, with Neon's run 4 boxes
re-measured (C14s_23 nozzle cone 75..112 x 150..205 and fluted core 78..108 x 158..198; O1_37 overhang fold 450..690 x
415..510, lower-right groove 1260..1380 x 680..850, upper-right bay 1490..1630 x 360..440). Pass: each under about 3 %
pure black and still the darkest part of its hull, no washed-out recess on any faction, empty sky within 2 levels of main.
