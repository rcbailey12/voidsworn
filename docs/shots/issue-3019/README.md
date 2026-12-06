# Issue 3019 run 7: the Chorus heavy wound

Stage: cloud direction check only (stand-in capsule hull, lavapipe Forward+). Not the real B16_23 or B21_11, not the PC
look. The PC look is LOOK3019R7 with contrib/opus/pc/3019/capture_rows_r7.json (three heavy hits per row, 1920x960 crops at
camera 26).

What run 7 changes (all geometry plus the hull finish, no painted stand-ins):
- The wound is one mesh built per hit (godot/fx/layers/wound_mesh.gd): a broken plate edge with real thickness (a stepped
  fracture face, chipped, on the same outline the hull shader cuts), a few lifted or sunk shards painted with the hull's own
  maps, cracks cut as V grooves that stop at steps, and a stepped inside: fibre shelf, torn muscle bundles, a wet membrane
  floor with raised veins and small sacs.
- Sinew strands sag, bow, taper and root into the muscle; snapped ones end in a point.
- The rim no longer sits proud of the skin: the skirt tucks under it, so nothing pokes through intact carapace.
- No pale bulge: tissue colour is capped dark umber and the old white rim speckle (crazing in fx_hull) is gone.
- The hull shader's armour edge and crack gaps use the same functions as the mesh, so the hole and the plate edge meet.

Pictures:
- 3019r7_cloud_probe_close_grazing_r6_vs_r7.jpg, 3019r7_cloud_probe_hull_wound2_r6_vs_r7.jpg: run 6 vs run 7.
- 3019r7_cloud_probe_m1_close_full.jpg, 3019r7_cloud_probe_m4_grazing_full.jpg: full-size crops of run 7.

## Run 7 added scope: Chorus tear waves hold the death seam check

Main's PR 3023 gave Chorus joints deeper tear waves with a fine fourth octave (fx_death.gd, `_waves(r, L, L * 0.022, 4)`).
Each octave's slope is amp times TAU over its wavelength, so that fourth octave made the tear about four times as steep as a
plain joint's: a liner a few hundredths of the length inside the plating landed on the other side of the tear. Run 7 keeps
the depth and doubles the wavelengths, three octaves (`_waves(r, L, L * 0.022, 3, 0.32)`), so the tear is no steeper than a
plain joint's.

Death seam check, inside triangles outside their piece (cloud, main fcbca24c merged with PR 3036's branch 975c64ed, unbaked
exports at 1024, the check's own kill):

| Hull | Run 1 waves | Run 7 waves |
|---|---|---|
| B16_23 (C10) | 0 | 0 |
| B21_11 (C11) | 1 | 0 |
| B19_11 (C12) | 0 | 0 |
| B20_11 (C13) | 6 | 0 |
| B22_11 (C14) | 18 | 0 |
| CS1BA2 | 0 (no breakup) | 0 (no breakup) |

A16 fixture death seam check on main plus this change: PASS (failures=0). The Chorus split edges now tear in broader,
equally deep tongues; Neon should see a Chorus death before rollout.

# Issue 3019 run 8: keep run 7's layers, fix Neon's five problems

Stage: cloud direction check only (stand-in capsule hull, lavapipe Forward+), run 7 (0564c188) vs run 8. Not B16_23 or
B21_11 and not the PC look. The PC look is tools/pc/jobs/OPUS3019_LOOK8.bat (LOOK3019R8, pc-out-3019r8) with
contrib/opus/pc/3019/capture_rows_r8.json: run 5 (main) vs run 7 vs run 8, cams 60 and 26, 1920x960 review crops and a
run 5 | run 7 | run 8 close crop round every wound (wound_crops/).

What run 8 changes (Ryan Dec 6 16:54: "Keep r7's layers, fix them"; Neon look r7 on pc-out-3019r7 7adf9c85):
1. Depth, not a clay patch: a narrow fibre shelf, then a muscle wall that drops fast to a deep, nearly flat membrane
   floor (1.1 bowl depths, the skin cut floor follows). Deeper torn muscle bundles, darker and duller tissue that darkens
   with depth, stronger cavity shadow, and the wet sheen comes on by depth, so there is no hard glossy disc. The floor
   closes with a zigzag across a small inner ring, not one centre vertex (no star hub). Veins are wider and softer.
2. Run 5's silhouette: the broken outline is run 5's curved lobed mouth less small inward bites and a fine jag, never
   bigger (a check walks 720 angles). The rim and upper wall are drawn only where a ray found the skin, so nothing hangs
   past the hull's silhouette, and where a rib was cut away the plate's fracture face runs down to the bowl.
3. Lips, cracks, shards: no darkened top band; a band of the hull's own paint runs just under the skin cut, so the
   cut's pixel steps show hull, not a black seam; the broken top bevels down and in, so the thickness reads from every
   side. A crack under about a pixel wide is shaded, not cut, and every crack is a shaded chipped bevel, not ink. Shards
   are bigger, follow the skin under them and carry the hull paint; pried ones stand proud of the skin.
4. B21_11's pod: the hull's inside seen through a heavy wound stays dark (no pale bulge), and the skin round the lip
   loses its sheen at grazing view (no white speckle). Overlapping heavy wounds are one cavity: the younger wound's rim,
   shell, cracks and sinew give way inside the older mouth, and the older clears its shell inside the younger. The
   B21_11 row aims every shot at the flank facing the attacker, so its three hits land on three broadside sites.
5. Sinew is never thinner than about 1.6 px on screen and roots well down the muscle wall, clear of the lip cracks.
No brightness cap (Ryan's limits list removes them): run 7's luminance cap is gone; the colours are dark on their own.

Pictures (each left run 7, right run 8):
- 3019r8_cloud_probe_m1_close_r7_vs_r8.jpg, 3019r8_cloud_probe_m2_close_r7_vs_r8.jpg: close on two wounds.
- 3019r8_cloud_probe_m4_grazing_r7_vs_r8.jpg: grazing view (lip thickness on the far side).
- 3019r8_cloud_probe_m0_hull_r7_vs_r8.jpg: the whole stand-in hull with three wounds.
- 3019r8_cloud_probe_overlap.jpg: run 8 only, two heavy hits half a mouth apart merged into one cavity.
