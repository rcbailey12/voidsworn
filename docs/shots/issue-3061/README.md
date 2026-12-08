# Issue 3061 run 1: shield cage (R554)

`3061r1_cage_cloud_c26_d1e36b94.jpg`: cloud stand-in at camera 26 (hulls exported unbaked in the cloud from their build
sheets, plain paint, no sky or battle lights, lavapipe Forward+ through render/look.gd), made with
`contrib/opus/tools/issue3061/cage_render.gd`. Rows: Vigil today (VS_SHIELD_LOOK=fitted), Vigil cage, Prism cage,
Meridian colours on the Vigil hull. Columns: rest, a hit on a full shield, a hit on a weak shield (8 percent left), the
collapse at +0.45 s and +0.95 s. A direction check only: the PC look_bench sheet (cam 170 and 26, control beside it) is
the done-when.

Shape numbers (`godot/fx/test/shield_cage_3061_check.gd -- --glb V16_37.glb --glb I15_11.glb`, cloud exports at
d1e36b94; clearance as a share of the hull's smaller cross span, face angle between neighbouring faces):

| Hull | Shell | Clearance min / p5 / median / max | Face angle p99 / p99.9 | Sampled corners reading outside |
|---|---|---|---|---|
| V16_37 | today (fitted) | 0.013 / 0.046 / 0.072 / 0.452 | 50.3 / 78.9 deg | 200 |
| V16_37 | cage | 0.133 / 0.176 / 0.214 / 0.532 | 14.5 / 23.6 deg | 1 |
| I15_11 | today (fitted) | 0.004 / 0.045 / 0.070 / 0.677 | 70.1 / 102.2 deg | 262 |
| I15_11 | cage | 0.154 / 0.199 / 0.219 / 0.752 | 15.4 / 27.4 deg | 1 |

The largest clearances are where the cage bridges between spires or fins rather than dipping into each gap. The one
corner per hull that reads outside is a ray parity count, which inner pockets of a real hull can confuse.
