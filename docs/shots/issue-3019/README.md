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
