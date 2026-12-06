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
