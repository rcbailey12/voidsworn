# Glasswright weapons

## Run 13, the Prism as one blown-glass gather (Direction B "Drawn cane")

Ryan picked Direction B on Dec 6 ("the whole ship should look like blown glass grown out of the body, never glued on");
Neon 3037 sections 2 and 3 and the Muse 3043 review (PR 3048) set the build. The Prism I15_11 is the pilot; I8_37 and
I16_11 follow once it passes the Neon look and Ryan's OK (R547).

**Construction (`kits/ithar/blown_body.py`, `build_sheets/ships/ithar_GP1.py` BLOWN).** Each pod, both bridge arches, the
O1 swan neck and the two cane lances are one signed-distance gather joined with smooth fillets and meshed in one pass
(surface nets, projected and relaxed), then split into named objects only for export. Eleven drawn canes per pod are swells
of that one wall: they spiral in opposite hands on the two pods, swell and thin out of step, and pull together into the
fluted lance with no nose plug; the Iris sits in the lance's raked mouth (`weapons.blown_mouth`). Between the canes the wall
rolls inward in meniscus coves 0.12 deep onto the marbled core: each cove runs one deep-to-hot glass colour that melts into
the next along the pod, with broad molten currents and a few swirled veins (no Voronoi crackle, no leading lines; `gw_blown`
opens them in `stack.py`). The bridges are pulled arches drawn out of both pods. O1's R1B head sits on a swan neck drawn from
the forward bridge; the crown is cut level at the waist on an exact circle round the yaw axis, so it turns rigidly over the
flexing neck (`weapons.blown_crown`, gw_flex 0 on the rim, `shared/flex_root.py` at export).

**Muse 3043 conditions inside Direction B, folded in:** 1 wall, not straps (one manifold, the core is the wall rolled in);
2 core share 0.28 to 0.36 (seen 0.296 top, 0.304 side, 0.286 battle; `CANE_FILL` 0.55); 3 recess band 0.08 to 0.14 (0.12);
6 the neck reads as a weapon mount (R1B barrel kept, bore lined silver); 7 the G3s etch stays on the canes; 8 the AO floor
holds 0.4 under the cores; 9 the Voronoi crackle is gone. Not in this run: 5 (radial grain on the collar) and the
destruction cut-cap pattern.

**Cloud pilot (4096, four samples):** bake margin PASS (hull pad 8, parts 12, AO min 102, 0 black); detail check PASS
(normal relief 2.54 deg, albedo contrast 0.104, roughness spread 0.068); contact check PASS (51 pieces, 71 joins, 0 failed);
check_export PASS; death seam 0 failures. Triangles 2,521,670 (run 12: 579,536; report only, no budget, R553); the glb is
104 MB and the cloud death cut worker took 21.8 s (run 12: 4.0 s), so this hull wants the destruct proxy before it ships.
Guns, the O1 turret and the engines match #2894; the board, breach and RCS marks are re-placed on the new skin.
The private pilot is on voidsworn-relay-2 `pc-in-2964r13` with `pilots_sha256.txt` (run JOIN_BLENDS.bat: the blend and glb
are split); bench rows [moments-r13.json](moments-r13.json) add cams 26 and 170, O1 at full aim and the lance roots.

**Also in this run:** R555 refraction is allowed: `layered_beam_check.gd` now checks that Glasswright dispersion and shimmer
emit light, and `godot_checks.txt` drops "no Glasswright refraction". PR 2968's `shared/flex_root.py` stays: it is the
Chorus flank rig's bind moved to a shared file, which export7 now calls for the Glasswright flexing roots too
(`chorus/flank_rig.py` calls it unchanged apart from the modifier name).

**Run 14 (Neon build, Neon r13e FIX FIRST on cove lips):** `blown_body.Pod` now models each cane as a smooth elliptical
SDF rod fused to its neighbours (`fuse` 0.085) and joined to the recessed jewel core floor with a rolled meniscus fillet
(`meniscus` 0.024), instead of a sharp `(1 - u^2)^0.275` vertical cliff. `cut_contour` splits the mesh along the smooth
unit-gradient SDF contour `abs(d_core) - smin(d_canes, d_bridges, 0.12) = -0.006` (`LIP_MARGIN`, tucked onto the flat
cove floor past the rolled meniscus base), resolves any saddle quads and stamps a `gw_cove` face tag so `materials()`
matches the cut with zero straddling faces. Overhanging cane lip walls stay 100% pearl (`depth == 0` mosaic faces: 0),
grazing cove lips read as smooth rolled glass edges with no sawtooth teeth, and narrowing coves taper flush to a glass
point instead of cutting off at a straight `SLIVER` `x = const` wall. `hp_breach_0..2` and `hp_rcs_0..1` re-placed on
the smooth cane skin in `prism_hardpoints_2894.json` (weapon, turret, engine, core and board frames unchanged from #2894).
CPU checks in TEMP (unbaked export, 2,468,043 triangles): `blown_lips_selftest`, `stack_cover_selftest -- ithar`,
`contact_check_selftest`, `prism_hardpoints_selftest`, `weapon_hardpoints_selftest --iris-geometry`, stage 4 `audit`,
`contact_check` (51 pieces, 71 joins, 0 failed) and Godot `death_seam_check` (0 failures, 4 machines, 0 split, 0 inside
outside hull) all PASS.

**Run 13e (Ryan Dec 8 16:41 UTC card: "Smooth combed canes everywhere"):** the etched pearl's dashes and ripple read as
pits on the drawn canes, so `ithar_GP1.COMBED` sets `gw_smooth` 1 on every cane, bridge and the crown (the lance finish of
run 13d: no silver lines, ripple or prism etching), matching the Dir B concept; the cove glass keeps a quarter of its
hammering (`stack.py`, gw_blown), which had glinted as white specks. Cloud pilot (4096, four samples): margin PASS, detail
PASS (relief 1.28 deg, floor 0.47; albedo 0.136; roughness 0.052), contact PASS, check_export PASS, hard points PASS, death
seam 0 failures (cut worker 30.9 s this run). Ryan Dec 8 16:43 UTC: 4096 is a floor (R555), not a cap; the final bake goes
at 8192 on the PC. Pilot on voidsworn-relay-2 `pc-in-2964r13e`.

**Run 13d (Neon look_2964_r13c FIX FIRST):** the pod canes took their sway sign from the unwrapped cane index, so on an
odd cane count (11) one cane swayed two ways either side of atan2's +-pi wrap and tore the canes into a dark zipper along
that meridian; `Canes._cane` now reads sign and phase from the wrapped index. The drawn lance (new `gw_smooth` attribute,
1 from just behind `lance_from`) drops the silver lines, poured ripple and prism etching in `stack.py`, so the barrel reads
as smooth combed satin glass instead of pitted dashes (clay renders proved the geometry itself was smooth). Coves narrower
than 0.06 rad stay pearl (`SLIVER`), so a near-closed cove no longer bakes a stepped glass line. Three skin marks moved
with the wrap fix (hp_board_1, hp_breach_0, hp_rcs_1, re-placed in the fixture). Cloud pilot (4096, four samples): bake
margin PASS (AO min 102, 0 black), detail PASS (relief 2.51 deg, albedo 0.136, roughness 0.066), contact PASS (51 pieces,
71 joins, 0 failed), check_export PASS, hard points PASS, death seam 0 failures (cut worker 19.4 s), 2,637,357 triangles,
glass share 0.297 top, 0.315 side, 0.302 battle. Pilot on voidsworn-relay-2 `pc-in-2964r13d`.

**Run 13c (Neon look_2964_r13b FIX FIRST, Ryan Dec 8 03:12 UTC "too bright ... giant color blocks"):** each cove's core
is now swirled smoked glass: amber, violet, green and blue fold through each other on a warped noise drawn out along the canes
(`ithar_GP1.marble`), deep tones sunk toward smoke, the hot heart held low and the colour darkening toward every pearl lip.
The net is cut along the cover 0.30 line before the material split (`blown_body.cut_contour`), so cove lips follow a smooth
curve instead of stepping face by face. Shading normals come from the field gradient (`blown_body.field_normals`), not the
quad net, which removes the cell-scale pitting on the lance barrels; the lance flutes fade over the last 0.14 before the lip,
so the Iris lip is one round. The O1 full-aim bench rows sample `release` +0.00 s. Cloud pilot (4096, four samples): bake
margin PASS (pad 8, AO min 102, 0 black), detail PASS (relief 2.53 deg, albedo 0.126, roughness 0.068), contact PASS (51
pieces, 71 joins, 0 failed), check_export PASS, hard points PASS, death seam 0 failures (cut worker 20.0 s). 2,669,821
triangles. Pilot on voidsworn-relay-2 `pc-in-2964r13c`.

## Run 12, clean silver edges, eased lance lands, Prism bridges that stop at the knot

Neon's run 11 look (`neon/issue-2964-look-r11-af03f89b-partial`, look_2964r11_af03f89b.md) was FIX FIRST on four points.

**I8_37 edge speckle (`kits/ithar/stack.py`).** A cloud render of the run 11 export under a 7.5 degree key with the
material channels split shows the speckled band is the silver edge lines: their twist noise swung roughness from 0 to 0.45
at full metal, so beside the near-black sky the line read as mirror-black blots next to grey ones, with or without ship
shadows. The silver now keeps one satin roughness (`SILVER_SATIN` 0.30, twist spread 0.06; the contrast pilot keeps its own)
and 0.30 of its detail normal (`SILVER_GRAIN`). The pearl grain also fades to `CROWN_GRAIN` where the shading normal leans
12 to 30 degrees off the true face (`LEAN_FADE`: the leaned walls and lips run 11 rounded). ![I8_37](I8_37_r12_silver_edges_before_after.jpg)

**Self-shadow.** Rendering the run 11 export from four key headings, the remaining dark bands are cast by the hull's own
shapes: the stacked dorsal ribbons over the ones below them, the dorsal crest, and the O1 knot (a 7.5 degree key throws a
shadow about 7.6 times the caster's height). They are expected cast shadows for the 3020 shade floor (PR 3021) to lift;
no part here throws a thin long sliver that geometry should drop. On I15_11 the bridges now stand lower past the cleft, so
their shadows across the pods are shorter.

**I15_11 bridges (`kits/ithar/weapons.py` ribbon_bridge).** The knot's bridge sweeps both arms aft from the knot
(`SEAT_SWEEP` 0.55, smooth under it), so nothing of it reaches past O1. Past the cleft every strap sinks into its pods
(`ROOT_SINK` 1.2 drum half-heights), widens a little into them (`ROOT_FLARE` 0.15) and closes to a rounded buried tip
(`END_ROUND`), so the aft bridge no longer lands on the far pod as a flat T-bar. The stored-light tube shrinks with the strap
where it dives. ![I15_11](I15_11_r12_bridges_before_after.jpg)

**Lance roots (`weapons.lance`, `sink_into_root`).** I8_37's flap was the land stepping from its broad heel to a point near
the barrel's axis within one column, where the bow skin falls away aft (the fallback root). The land outline is now eased
round the ring (`HEEL_EASE` 6 columns either side) and no land point leads the land's middle by more than 0.8 barrel radii
(`HEEL_LEAD`). Barrel faces over 2e-5 square units within 0.04 of a lance root, stage 4 geometry: I8_37 15 (largest
6.1e-5) to 0; I15_11 about the same (largest 2.1e-5 to 2.2e-5); I16_11 none before or after. I15_11's splinters were strip tips held at 0.88 of the
ring's widest reach, outside the narrow top of the land: each vertex is now held under the barrel skin in its own direction
(no deeper than `ROOT_FLOOR` 0.55 of the widest reach). ![roots](lance_roots_r12_before_after.jpg)

Cloud pilots (4096, four samples):

| Pilot | Hull pad | Parts pad | AO min on islands | Black on islands / ring | Albedo contrast (r11) | Normal relief (r11) | Death seam |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| I8_37 | 11 | 12 | 102 | 0 / 0 | 0.028 (0.028) | 2.47 deg (2.78) | 0 failures |
| I16_11 | 8 | 12 | 102 | 0 / 0 | 0.022 (0.022) | 2.21 deg (2.50) | 0 failures |
| I15_11 | 10 | 12 | 102 | 0 / 0 | 0.030 (0.030) | 1.80 deg (2.04) | 0 failures |

The detail floors are 0.020 albedo contrast and 0.47 degrees normal relief; the relief drops a little because the silver
lines and leaned walls carry less grain.

check_export passes on all three, death seam 0 failures on all three. weapon_hardpoints_selftest passes on I8_37; on I16_11
it reports hp_breach_2 and hp_breach_3 moved, the same on the run 11 pilot, so not from this run. Not changed here: the O1
turret's grey puff and flat hexagon rings (weapon effects, R529), I16_11's lilac drive cone and hangar teeth (base hull), and
the I16_11 pane colour step (pane colour attribute). The private pilots are on voidsworn-relay `pc-in-2964r12` with
`pilots_sha256.txt`; bench rows [moments-r12.json](moments-r12.json) repeat run 11's frames.

## Run 11, banked crowns, nacre pearl, swept Prism bridges

Neon's run 10 look (`neon/issue-2964-look-r10-af9c6b58-partial`, look_2964r10_af9c6b58.md) found the dorsal bands still on
I8_37 and I16_11 with ship shadows off: smoothing the normals left the upward crowns facing up past the 7.5 degree key, so a
few degrees of roll or grain put them on the terminator. Nothing here depends on the shade floor of issue 3020.

**Dorsal bands (every upward pearl ribbon, `kits/ithar/hull.py`).** `crown_normals` banks each crown toward the ship's up in
its shading normals: tilts under 22 degrees keep 0.15 of their angle (so at most 3.3 degrees, under the key's 7.5 from any
heading), fading back to the surface's own normal by 72 degrees, where the shoulder turns over and the terminator belongs.
It runs inside `relax_ribbon_normals` and is relaxed four more passes over the grid so the bank fades smoothly, not per
triangle. The wall corners lean halfway to the face they close (a rounded lip, not a hard black line). The mesh does not
move. Share of upward ribbon corners (within 45 degrees of up) that a 7.5 degree key leaves dark, averaged over eight
headings (stage 4 geometry, cloud):

| Ship | Run 10 | Run 11 |
| --- | ---: | ---: |
| I8_37 Ark | 0.349 | 0.103 |
| I16_11 Aperture | 0.343 | 0.093 |

What remains is the 22 to 72 degree shoulders, the real terminator.
![I8_37](I8_37_r11_dorsal_crowns_before_after.jpg) ![I16_11](I16_11_r11_dorsal_crowns_before_after.jpg)
(cloud Cycles clay under a 7.5 degree key with ship shadows off, not the game; the PC stills decide.)

**Terminator grain (`kits/ithar/stack.py` bump_strength, `kits/shared/paint_stack.py`).** A stack may now give the detail
normal a strength socket. On the Glasswright pearl and lance it keeps 0.25 of its strength where the shading normal is
within 15 degrees of up, full again by 45, so the prism etching and ripple no longer flip crown texels past the key.

**I16_11 pearl (`stack.NACRE`, colour only).** The satin shell and lance roots carry nacre streaks along each strand (fine
noise in strand space), a little more tone between neighbouring strands, and a cool silver edge line. The 0.020 floor
is unchanged. Cloud pilots (4096, four samples):

| Pilot | Hull pad | Parts pad | AO min on islands | Black on islands / ring | Albedo contrast (r10) | Normal relief | Death seam |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| I8_37 | 11 | 12 | 102 | 0 / 0 | 0.028 (0.023) | 2.78 deg | 0 failures |
| I16_11 | 8 | 12 | 102 | 0 / 0 | **0.022 (0.018), PASS** | 2.50 deg | 0 failures |
| I15_11 | 10 | 12 | 102 | 0 / 0 | 0.030 (0.023) | 2.04 deg | 0 failures |

check_export passes on all three.

**I15_11 bridges (`kits/ithar/weapons.py` ribbon_bridge).** Each strap crosses the cleft on a diagonal (`BRIDGE_SWEEP` 0.9
drum half-widths at its buried ends, the hand of its sway), so it leaves the pods swept along the braid. The seat under the
O1 knot no longer banks (its full-width banked edge was the C lip). The stored-light tube follows the strap's sway and
sweep along the middle of its underside, half its old size and tucked 0.3 of the strap's half depth into it: seen from
below only. ![bridges](I15_11_r11_bridges_before_after.jpg)

**Carry-overs.** `sink_into_root` draws every pearl ribbon and silver line vertex within 1.9 barrel radii of a lance root in
under the barrel skin, easing in from 1.5 radii aft, so ribbon tips no longer poke out of the root as V scraps or flaps
(I16_11, I8_37 lance 1). The non-Prism knots seat their land 0.30 deep (was 0.23) and rise on a concave curve (`KNOT_FLARE`
1.8), so I8_37's O1 flares out of the ribbon instead of standing on an oval puck. Not fixed here: the colour step on
I16_11's green pane beside the lance root (pane colour attribute, not this run's geometry), and the O1 turret's grey puff
and flat hexagon rings (weapon effects, R529, out of this hull job).

The private pilots are on voidsworn-relay `pc-in-2964r11` with `pilots_sha256.txt`; bench rows
[moments-r11.json](moments-r11.json) repeat run 10's frames.

## Run 10, smooth ribbon normals, true 8 texel margins, slim Prism bridges

Neon's run 9 look (`neon/issue-2964-look-r9-ead82b10-partial`) proved the dorsal bands and sawtooth were not shadows: the
pearl ribbons' shading normals crossed the terminator of the 7.5 degree battle key. This run fixes the normals at the
source, makes the margins real, and slims the Prism's bridges. Nothing here depends on the shade floor of issue 3020.

**Dorsal bands and sawtooth (I8_37, I16_11, I15_11, every Glasswright ribbon).** Two causes in `kits/ithar/hull.py`:
- `thick_shell` gave each ribbon side walls at a right angle and shaded them smooth with the face, so every edge row's
  normal leaned up to 45 degrees toward the wall: a dark line down each ribbon edge, and a sawtooth where a quad's two
  triangles split across it. Each wall now meets its faces at sharp edges.
- The ribbons are sampled analytic surfaces; where a lift, seat or clamp turns fast the quads fold and the normals jump
  from row to row. `relax_ribbon_normals` shades each ribbon's face and back from relaxed grid normals (eight passes,
  held within 60 degrees of the surface's own), as custom normals the GLB carries. The geometry does not move.

Shading-normal steps over 30 degrees between neighbouring corners on the pearl ribbons (stage 4 geometry, cloud):

| Ship | Run 9 | Run 10 |
| --- | ---: | ---: |
| I8_37 Ark | 34,362 | 1,871 |
| I16_11 Aperture | 31,914 | 2,368 |
| I15_11 Prism | 48,714 | 59 |

![I8_37 dorsal](I8_37_r10_dorsal_normals_before_after.jpg) ![I16_11 behind O1](I16_11_r10_dorsal_normals_before_after.jpg)
(cloud Cycles clay under a 7.5 degree key with ship shadows off, not the game; the PC stills decide.)

**Margins (I16_11 failed at 6 texels).** The Glasswright stack packs with `UV_PAD_PX` 12 and keeps checking for 8. The
padded bakes extend each island's own edge texels into the margin (`margin_type` EXTEND): the default adjacent-faces
margin had faded 43 percent of I16_11's hull ORM below the occlusion floor, toward black, which the mips read back onto the
pearl edges. The ORM's occlusion now holds the stack's 0.4 floor as well as the masks (`paint_stack.py`).

| Pilot | Hull pad | Parts pad | AO min on islands | Black on islands / ring | Hull share | Albedo contrast |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| I8_37 | 11 | 12 | 102 | 0 / 0 | 0.139 | 0.023 |
| I16_11 | 8 | 12 | 102 | 0 / 0 | 0.128 | **0.018 (floor 0.020)** |
| I15_11 | 10 | 12 | 102 | 0 / 0 | 0.113 | 0.023 |

**Open: the detail floor on I16_11.** Run 9 measured albedo contrast 0.042 on all three. About half of that was the dark
margin fringe this run removes, so I16_11 now reads 0.018 against the Glasswright floor 0.020 and its detail check
FAILs; the other two pass at 0.023. Lifting it needs a small pearl colour variation in the stack (a look call) or Ryan's
dated opt-out. Not changed here.

**I15_11 bridges.** `ribbon_bridge` keeps each bridge's buried top line and station curve, but the strap is now a slim
ribbon its whole length: roots 0.56 of the old drum fore and aft, a 0.40 waist over the cleft, under half its depth,
banked and swayed. The forward one swells to 0.80 only under the knot. The knot's land follows that bridge ribbon alone
(sampling the pods too ran its rim down their flanks into wings and legs) and sits 0.36 of its radius into it (was 0.30).
![bridges](I15_11_r10_bridges_before_after.jpg) (cloud Cycles clay preview, not the game.)

The private pilots are on voidsworn-relay `pc-in-2964r10` with `pilots_sha256.txt`; bench rows
[moments-r10.json](moments-r10.json) repeat run 9's frames. All three pass bake_margin_check (--pad 8), check_export and
the death seam (0 failures). `prism_hardpoints_selftest.py` reports hp_breach_0 and hp_breach_1 differing from #2894 on
the run 9 pilot too, so that is not from this run. Keep everything else: Iris petals and front stills, barrels, knots,
tracking, muzzle fire.

## Run 9, padded atlases, AO floor, ribbon bridges and the shadow diagnosis rows

Run 8's proof split the dorsal artifacts into two causes. This run fixes the baked one at its source, rebuilds the
Prism's bridges, and writes the shadow diagnosis rows for the PC.

**Baked stipple (I8_37, I16_11 and every Glasswright bake).** The ithar stack now pads every UV island by 8 texels of
the bake size on each side (`UV_PAD_PX`), bakes an 8 texel margin, fills every albedo and ORM texel the bake left
unwritten from the baked texels around it (`fill_unbaked` in `tools/blender/kits/shared/paint_stack.py`: the whole gap and
the slivers too thin to own a texel), and floors the baked AO at 0.4 (`AO_FLOOR`). Other factions are unchanged: each
knob is opt-in by stack. `tools/recipe/bake_margin_check.py` reads a stage 5 bake and counts pure black albedo texels
and AO 0 texels on the islands and in the two texels around them, plus the narrowest island padding.

Cloud bake of the Ark (`ithar_CD5`) at 4096 with four CPU samples, same sheet and stack, run 8 code against run 9:

| Hull atlas | Island share | Black albedo on islands / ring | AO 0 on islands / ring | Narrowest pad |
| --- | ---: | ---: | ---: | ---: |
| Run 8 (c6fe3599) | 0.249 | 1,073 / 2,462 | 430,352 / 321,562 | 0 |
| Run 9 | 0.170 | 0 / 0 | 0 / 0 | 7 |

The parts atlas goes from 9 black and 643,916 AO 0 texels to 0 and 0 (share 0.50 to 0.38). Low AO (under 60 of 255) on
the hull islands' edge texels falls from 671,364 to 318. The cost is texel share: the hull islands keep about two thirds
of their old area. ![ORM AO](I8_37_r9_orm_ao_before_after.png) (the islands repack, so the two crops are not the same
spot.) The AO 0 texels darkened ambient light fully and direct light by the Glasswright `ao_light` share, so some of the
dorsal darkness may go with them; the PC stills decide.

**Dorsal bands and streaks.** Not changed in this run. A Godot 4.7.2 Forward+ test scene (lavapipe) of thin closed
ribbons under the V2 key biases rendered the same with double-sided and single-sided materials, so back-face casting
is not the cause there and single-sided export was dropped. [moments-r9.json](moments-r9.json) carries the four
diagnosis rows run 8 asked for, for all three capitals at the run 8 framing: `_no_ship_shadows` (a), `_high_bias` (b),
`_front_face_shadows` (c) and `_normals` (d), beside each plain `_O1_rest` row, plus the ten front Iris rows and the
rear-seam clip. Capture them on the run 9 pilots (and on run 8 if its cache is still there). The material-level fix
waits on which probe clears the bands.

**I15_11 mounts.** The two Prism bridges were short oval drums between the pods, so from the side both read as pylons,
the aft one as a bare stump. `ribbon_bridge` in `tools/blender/kits/ithar/weapons.py` keeps each bridge's station curve,
crown height and buried ends, and across the open cleft thins it to a ribbon's depth, broadens it, sways it in plan and
banks it like the hull ribbons (the two bridges sway opposite ways), with a soft fluted top and the hull's strand
fields. The stored-light strip follows the new underside. The O1 knot's land now seats 0.30 of its radius into that
ribbon (was 0.64 into the drum). ![bridges](I15_11_r9_bridge_before_after.png) (cloud Cycles clay-light preview, not
the game.)

Keep everything else from run 8: Iris petals and front stills, barrels, knots, tracking, muzzle fire, no-puff.

## Run 8, ridge clearance and front Iris views

The Ark's lowered ribbon shoulders let the separately triangulated mosaic pane intersect the visible pearl.
The run 7 contact export now fails a focused pane-crossing test on rails 2 through 5. The new outer shoulders
clear the pane and bridge its narrow crown. The silver along those four rails is laid into the existing ribbon
faces rather than crossing the shoulder on separate tubes. Returns still seat below the pane. On the Prism,
the aft bridge's old width grew with angle, so the profile doubled back at the lip. The new shallow lens
rounds into the return without that overhang and keeps the crown at the knot.

Use [moments-r8.json](moments-r8.json) with the private pilot cache. Capture the two O1 rest rows and their
four variants on **run 7** first, with the run 8 bench script. Run 7 is the control asset, not the new
geometry. The variants turn off only the attacker's shadow casting, raise the bench key's two biases,
substitute front-face-only shadow casters without changing the visible materials, or show the viewport
normal buffer. Compare these at the same cam 60 frame before assigning the black band or streaks to
shadows. The mesh checks establish the intersections and the overhanging lip, not the cause of every dark pixel.

Load the run 8 cache and repeat the two unchanged O1 rest rows for the pairs. Keep each side view and
capture the ten `_front` rows on run 8. The front view keys from the fitted lance socket and the bench
checks the actual `IrisOpen` weight at capture. This includes both slots on I15_11 and I8_37 and slot 0 on I16_11.
Save the cam 26 and 170 approval views separately before any install (R547).

The two rebuilt pilots use the original pearl stack and the existing [Ark build sheet](../../ship_pipeline/build_sheets/ithar_CD5/)
and [Prism build sheet](../../ship_pipeline/build_sheets/ithar_GP1/). Both passed the stage 5 detail and
six-view surface checks. The Ark passed 154 joins and the Prism passed 223, including the weapon sweeps.
The private manifests record 430,948 triangles and 86.08 MiB for the Ark and 593,780 triangles and 48.13 MiB for
the Prism, with the turning meshes and sibling maps counted. I16_11 and the Starling retain their checked run 7 exports.

## Run 7, Iris proof in Godot and lower ribbon shoulders

The run 6 GLBs already have `iris_L1` and `iris_L2` on I8_37 and I15_11, and `iris_L1` on
I16_11. Their `IrisOpen` shapes survive the production game-cache build. The cache test sees visible
opaque MeshInstance3Ds at normal scale. In the Ark's run 6 cam 60 stills the closed seams are faint
and the dark opening is visible at release, but the much larger hex draws the eye. This is not an
export dropping the leaves. On all five run 6 lances two of eight centre rays still hit petals in
the open Godot mesh. All five revised exports clear all eight, with eight hits when shut.

The frame is the `RING_HARMONIC` FX pool. The Iris charge ring draws it before release and the
Pulsar's travelling harmonics draw it at release. The fixed Iris skips both. Its own small glint,
beam, impact, and no-puff behavior stay. Tracking Pulsars keep their original effects. The bevel
faces farther up, the closed leaves have deeper spiral seams, and the open tips lift and separate.

The Ark keeps the run 6 integrated crests. The upper shoulders now roll down into the mosaic
earlier, the adjacent widths stop before each other, and the separate side leaves sink into the
field before their exposed shoulders can cross the long rails. The long rails have inset trim,
with the grazing edge of rail 5 inlaid directly in the pearl. On the Prism, the aft bridge crown
widens to a shallow lens and its return stays below the pearl edge. The hull paint and lights do
not change.

For the Board capture, pass [the cam 60 rows](moments-r7.json) to the look bench with `--moments`
and the private pilot cache. The rows repeat the run 6 `I8_37_O1_rest` and `I15_11_O1_rest` framing
and add the missing I15_11 L2 pair.
The aperture rows capture all five lances before the shot and at release. Compare the two rest
rows to run 6 at the same frame, and keep the original cam 26 and 170 review before installation.

Use the existing four build sheets linked below. The capital pilots use the same 4096 px pearl
stack with four CPU samples. The Starling's checked run 6 export is unchanged. The manifest and
check receipts are beside each private GLB.

| Pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I8_37 | 414,132 | 86.25 MiB | 3.20 degrees | 0.075 | 0.068 |
| I15_11 | 583,144 | 48.27 MiB | 2.54 degrees | 0.085 | 0.067 |
| I16_11 | 495,548 | 44.82 MiB | 2.86 degrees | 0.069 | 0.068 |
| ithar_GV2 | 147,700 | 13.15 MiB | 3.41 degrees | 0.022 | 0.088 |

## Run 6, dorsal ribbon diagnosis, solid Iris and pearl knot lands

The Ark's high separate leaf ribbons and crossing rail faces cast the dorsal bands in the grazing key.
The matched cam 60 CPU geometry probe retained the bands with the tracking mounts hidden and with AO
off. Turning off directional shadows removed the bands. The RGB normals show the raised edges and
returns. The stage 7 contact triangles found a nearly coplanar lap between long ribbons 4 and 5 as well
as runs of intersecting ribbon faces. These are geometry probes, not Godot look-bench captures.

The Ark sheet still supplies its existing ribbon paths. The kit now grows the upper leaves as broad
crests in the rails, divides the converging widths, and seats the silver inside the tapered pearl.
The low tail supporting the fixed starboard breach stays in the same place. On the Prism, the dark
edges were on the old silver rails and bridge shoulders, not a missing material. Both bridges now
have a single convex pearl land and no separate silver rails. The fitted knot and its skinned root
remain. None of these changes lifts albedo, alters the battle light or changes the pearl stack.

The five fixed lance ends keep the long flutes and carry seven closed-shell pearl petals. The cut
faces the overhead camera without turning the fitted lance. The opening is cut in the petal geometry,
separate from the hex flash. The game still opens it on the original clock and uses the same muzzle
fire without the smoke puff.

Use the same four build sheets linked below. The private pilot manifest beside each GLB records the
budget and required points. The receipt files beside it record the paint and contact checks. To test
the diagnosed lap, run `ark_ridge_selftest.py` under Blender on the contact-tagged Ark GLB. It fails
on run 5 and checks for both crossings in the dorsal crown and near-coplanar laps in the wider band.
Use `weapon_hardpoints_selftest.py --iris-geometry` on the pilot folders to check the solid leaf shells,
material sharing and open and shut clearances.

| Pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I8_37 | 416,288 | 87.00 MiB | 3.12 degrees | 0.078 | 0.067 |
| I15_11 | 583,144 | 47.77 MiB | 2.53 degrees | 0.085 | 0.066 |
| I16_11 | 495,548 | 45.14 MiB | 2.86 degrees | 0.069 | 0.068 |
| ithar_GV2 | 147,700 | 13.15 MiB | 3.41 degrees | 0.022 | 0.088 |

The three capital pilots use the existing 4096 px stack with four CPU samples. The unchanged
Starling retains its run 5 bake. The painted exports passed the surface and detail checks, stage 7
validation and the contact sweep with no new failed joins. All five closed apertures are 0.8 percent of
the shank width and open to 36.7 percent. The fitted frames and the A16 fixture record still match.
Use `board/issue-2964/pilots-r6/pilots_sha256.txt` for the Board's cam 26 and 170 review. Do not install
the private pilots before Ryan sees those views.

## Run 5, longer flutes and a visible Iris

Use the existing Prism, Ark, Aperture and Starling sheets linked below. The pearl paint stack and installed assets
are unchanged. The lance heel rolls into a longer grooved shank that clears the bow. The mouth is cut upward to show
the seven moving leaves from above. The fixed socket and shot direction do not tilt. The Prism's forward bridge is one
convex pearl crown instead of two raised shoulders. Capital knots have fuller loops and the Starling keeps its compact
knot. All six mounts keep their skinned roots and their own firing origins. The fixed lance still charges, fires and
hits on the same clock. The Iris replaces the large gathering flare with a charge ring and a glint sized to the leaf
mesh, without bringing back the muzzle puff or changing the beam and impact.

The matched run 4 cam 60 probe separated the old black patches from the finish. Turning off screen-space AO left the
patches. Turning off the directional key's shadows removed them. The hull casts the broad dorsal bands and the knot
adds its local shadow. Raising the key shortened both without changing the paint. This probe is a diagnosis, not
signoff on a different battle light.

Use `weapon_hardpoints_selftest.py --iris-geometry` to check the shipped triangle winding, upward-facing mouth and
open and closed aperture sizes. The run 4 Ark fails the upward-facing mouth check. Use `--run4-before` with the run 4
pilot directory to check that each visual exit moved only along its old firing line.

The private `board/issue-2964/pilots-r5` folder holds the exports, their check receipts and
`pilots_sha256.txt`. Use these files for the Board's cam 26 and 170 review before any install (R547).

| Pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I15_11 | 586,468 | 46.25 MiB | 2.34 degrees | 0.084 | 0.066 |
| I8_37 | 489,048 | 84.33 MiB | 2.89 degrees | 0.095 | 0.066 |
| I16_11 | 502,040 | 43.92 MiB | 2.75 degrees | 0.069 | 0.067 |
| ithar_GV2 | 158,336 | 13.15 MiB | 3.41 degrees | 0.022 | 0.088 |

The detail floors stay at 0.47 degrees, 0.020 colour contrast and 0.010 roughness spread. The Starling is
close to its colour floor. The sheets, fitted frames and pearl stack are unchanged.

## Run 4, tied knots and fluted bow lances

Review the private `board/issue-2964/pilots-r4` exports. Do not install them. The Board takes cam 26 and 170 views from
these exact GLBs and sibling maps before any final rebake or install (R547).

| Pilot | Tracking ribbon knots | Fixed rolled flutes with an Iris | Export triangles | GLB and maps |
| --- | --- | --- | ---: | ---: |
| I15_11 Prism | O1 | L1, L2 | 574,424 | 46.34 MiB |
| I8_37 Ark | O1, O2, O3 | L1, L2 | 455,732 | 84.57 MiB |
| I16_11 Aperture | O1 | L1 | 490,700 | 43.70 MiB |
| ithar_GV2 Starling | G1 | None | 147,700 | 13.15 MiB |

Use the existing build sheets and pearl stack linked below. No sheet, fitted frame, or installed asset changed. The kit
grafts both ends of each tied ribbon into the moving gun skin and seats its zero-weight rim on the hull ribbon. On the
Prism the forward bridge retains its pearl structure but loses the old bracket-like trim and collar shoulders. The lance
barrel grows from the bow and carries the seven-leaf Iris at its lip. Its visual exit moves straight forward on the old
firing line. The fixed markers and no-puff fire behavior stay as before.

Each pilot includes its `manifest_entry.json`, export report, stage 5 detail and surface logs, and contact report. Check
the fitted frames and firing lines with `weapon_hardpoints_selftest.py --run4-before` against the run 2 pilot folder. Use
`check_export.py`, `contact_check.py --weapon-sweep`, and `res://fx/test/glasswright_weapon_check.gd` for export, seating
and fire checks. The review sheets show the new painted pilots in Blender, beside run 2 game stills for the three capital
O1 mounts. They are not the Board's game-camera signoff.

All four pilots passed stage 4 audit, stage 5 surface and detail checks, stage 7 export checks, and the contact sweep at
rest and both ways through the turret arc. The detail floors stayed at 0.47 degrees, 0.020 colour contrast and 0.010
roughness spread. The sweep found no new failed joins and reports nine inherited joins separately. All 53 stock fitted
frames match exactly. The A16 fixture hash still matches without a refresh.

## Run 2, grown tracking mounts

The private run 2 exports are in `board/issue-2964/pilots-r2`. Use these GLBs and their sibling maps for the Board's
cam 26, 60 and 170 review. Do not use the run 1 pilots or install the new ones before Ryan's OK (R547).

Use the [Prism](../../ship_pipeline/build_sheets/ithar_GP1/README.md), [Ark](../../ship_pipeline/build_sheets/ithar_CD5/README.md),
[Aperture](../../ship_pipeline/build_sheets/ithar_GA1/README.md) and [Starling](../../../tools/blender/build_sheets/ships/ithar_GV2.py)
build sheets with the existing stage 5 pearl stack and stage 7 export. The sheets and hard-point table are unchanged.
The kit tapers each mount into the local ribbon instead of lifting it on a bracket. The Ark's main gun has five shallow
lengthwise flutes with a rounded lip, and the buds use one folded hood with a lower return. No parts were added to the
non-weapon lenses. The five bow Irises are unchanged in the bake and now fire without the muzzle puff.

| Private pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I15_11 | 573,988 | 45.54 MiB | 2.34 degrees | 0.089 | 0.067 |
| I8_37 | 465,320 | 81.55 MiB | 2.90 degrees | 0.098 | 0.066 |
| I16_11 | 492,744 | 42.89 MiB | 2.71 degrees | 0.069 | 0.067 |
| ithar_GV2 | 153,200 | 11.94 MiB | 4.86 degrees | 0.034 | 0.108 |

All 53 fitted frames match stock. All four pilots passed the stage 4 audit, stage 5 surface and detail checks, and stage 7
export checks. The detail floors remain 0.47 degrees, 0.020 and 0.010. Gun paint density remains below the hull average and is
reported in `density.json`. See each pilot's `manifest_entry.json`, export report and check logs for the full receipts.

The contact sweeps found no new failed joins at rest, halfway through the turn or at either end of travel. They report
one Ark and eight Aperture joins separately after comparing against weapons-off stock geometry. The Godot check passed
all six tracking mounts and the five bow Irises. It tests the fitted firing origins, jammed mounts, the Starling while
flying, and 60 consecutive steps across the rear bearing on the assembled Ark O1. The private fixed-camera clip in the
Board's `shots` folder shows that turn from the painted export.

## Run 1, first pilot set

Refs #2964. Private pilots only. No installed hulls change in this run.

| Hull | Bow Iris | Rolled flutes | Folded buds |
| --- | --- | --- | --- |
| I8_37 Ark | L1, L2 | O1 | O2, O3 |
| I15_11 Prism | L1, L2 | | O1 |
| I16_11 Aperture | L1 | | O1 |
| GV2 Starling | | | G1 |

The three Needle domes are removed. Lancet shards and Star torpedo, Sliver shards and the bomber tube stay as fitted.
The Ark's drive lenses and the Aperture's hangar lenses are not weapon parts.

## Method

Use the [Prism sheet](../../ship_pipeline/build_sheets/ithar_GP1/README.md),
[Ark sheet](../../ship_pipeline/build_sheets/ithar_CD5/README.md) and
[Aperture sheet](../../ship_pipeline/build_sheets/ithar_GA1/README.md) as the starting hulls. The issue 2959 hard-point
table replaces only their weapon geometry. The existing sheets and their historical renders are unchanged.

The new rims seat on the original pearl surface, the blades retract into the bow, and the flash uses the in-skin exit.
The old socket frames and ship fit envelope stay fixed. The tracking mounts use the stock pearl and silver paint,
one aim joint and a fixed root. Their FX muzzle follows the joint without moving the authoring marker.
The pilot's stage 7 `manifest_entry.json` and export report beside each GLB record the costs and point counts.
The stage 5 detail floors stay at 0.47 degrees normal relief, 0.020 colour contrast and 0.010 roughness spread.

| Private pilot | Triangles including mounts | GLB and maps | Normal relief | Colour contrast | Roughness spread |
| --- | ---: | ---: | ---: | ---: | ---: |
| I15_11 | 572,324 | 45.27 MiB | 2.33 degrees | 0.089 | 0.067 |
| I8_37 | 460,328 | 81.39 MiB | 2.88 degrees | 0.098 | 0.065 |
| I16_11 | 491,080 | 42.89 MiB | 2.70 degrees | 0.069 | 0.067 |

The gun paint-density advisory still reads below the hull average. It does not waive a detail floor. The cam review
should check that the folds and flutes carry the same striation and sheen as their neighbours.

## Review gate

The checked exports and receipts are in the PC Board folder `board/issue-2964/pilots`. The four weapon exports retained
all 53 fitted frames. The mount sweeps found no gaps at rest, at mid-travel, or at either arc limit. The stock comparison
accounts for one inherited Ark ribbon join and eight inherited Aperture joins around its hangar trim and parked craft.

Check the private GLBs with `check_export.py`, `weapon_hardpoints_selftest.py`,
`contact_check.py --weapon-sweep`, and `res://fx/test/glasswright_weapon_check.gd`. For the Ark or Aperture, pass
the corresponding untouched stage 7 GLB to `contact_check.py --baseline` to distinguish existing joins from new ones.
The comparison retains any failure where the contact geometry changed or new faces became fringed.

After the checks and review, the Board loads these exact GLBs and their sibling maps into a private game cache
and captures cam 26 and 170. The pictures must identify I15_11, I8_37 and I16_11 and retain capture provenance.
Ryan's OK goes in the issue before any final rebake or install (R547).
