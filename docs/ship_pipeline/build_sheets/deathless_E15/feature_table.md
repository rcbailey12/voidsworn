# E15 Totality | Gatehouse build sheet

Eclipse (`deathless`) battleship, rules hull `d_totality`. Sheet v5, Dec 5 2026. Refs #1423.
Ryan picked [E15-E Gatehouse](../../../shots/issue-1423-codex/E15-E_full.png) on the Dec 5 02:29 UTC card.
**Stage: painted pilot for review only.** Asset code `E15`. No install.
Keep `unreleased: true`.
[Blender model](../../../../tools/blender/build_sheets/ships/deathless_E15.py) |
[Recipe settings](../../../../tools/recipe/ships/deathless_E15.json) |
[Build manifest](manifest.json) |
[Original v3 planning plate](../../../shots/issue-1423-codex/E15_Gatehouse_blockout.png)

## Form and scale

The authored length is 21.00 world units from the Godot Battleship class, not the concept or rules `size: 1.0`.
The built model measures 21.028 including engine lips. Its side and overhead orthographics both measure 21.075 at
40 pixels per unit. Station runs aft from the bow. In the Blender frame +X is bow, +Y is port and +Z is up.

The paired mandibles narrow toward nearly parallel tips and leave two open faces for the recessed Corona lenses.
The guard is one closed, canted wrap. Its edges at s 5.86 and 15.40 enclose 45.4% of the 21-unit hull, and it spans
5.00 units across against the 3.34-unit spine. The 24-degree starting section sweeps up to a crest, then drops into
the aft roots. The smaller tilted collar spans 4.32 units across. Both open engine lips sit behind it.

## Route per part

All fittings in the feature table use the [Eclipse parts kit](../../../../tools/blender/kits/eclipse/parts.py).
The hull, mandible lips, bearing fairings and both bands are hand-built. The guard's four struts and the drive yoke
use the kit strut form with machined rail ends. The twin bells use the kit flare with cut ring seats. Both details
are opt-in for E15 and leave the mounting points and apertures where they were. No generated geometry ships.
The artwork is only an outline and grime reference.

## Feature table (every gun, launcher, engine, dish, claw, chain and major fitting)

| ID | Fitting | Count | Station % | Offset | Height | Points | Game slot | Source | Note |
|---|---|---:|---:|---:|---:|---|---|---|---|
| foreP | truss strut, 1.5 long | 1 | 37.6 | 0.94 | -0.18 | - | - | designed |  |
| aftP | truss strut, 1.1 long | 1 | 69.9 | 0.94 | 0.25 | - | - | designed |  |
| YokeP | truss strut, 0.5 long | 1 | 85.1 | 0.46 | -0.62 | - | - | designed |  |
| foreS | truss strut, 1.0 long | 1 | 37.6 | -0.94 | -0.18 | - | - | designed |  |
| aftS | truss strut, 1.0 long | 1 | 69.9 | -0.94 | 0.25 | - | - | designed |  |
| YokeS | truss strut, 0.5 long | 1 | 85.1 | -0.46 | -0.62 | - | - | designed |  |
| TP | null cannon, single turret | 1 barrel | 59.9 | 2.18 | 0.74 | forward | T gauss | picture | Fixed flared saddle, single tracking rail pair |
| TS | null cannon, single turret | 1 barrel | 57.3 | -1.61 | 2.56 | forward | T gauss | picture | Fixed flared saddle, single tracking rail pair |
| AP | spinal arc emitter (fixed) | 1 barrel | 16.9 | 1.05 | 0.00 | forward | F doom | picture | Fixed lens behind open cheeks |
| AS | spinal arc emitter (fixed) | 1 barrel | 16.9 | -1.05 | 0.00 | forward | F doom | picture | Fixed lens behind open cheeks |
| G1 | null spire, twin turret | 2 barrels | 35.7 | 0.00 | 1.03 | forward | T gsentry | picture |  |
| E0 | engine, bell 1.5 across | 1 | 99.9 | 1.30 | 0.00 | exhaust aft | - | picture |  |
| E1 | engine, bell 1.5 across | 1 | 99.9 | -1.30 | 0.00 | exhaust aft | - | picture |  |
| Archive | caged core of trapped light, 1.1 across | 1 | 60.6 | 0.00 | -0.02 | - | - | picture |  |
| Archive_baffle0 | core port, hexagonal, 0.4 across | 1 | 61.3 | 1.23 | -0.40 | - | - | picture |  |
| Heat_sink0 | louvre panel 0.5 x 0.2 | 1 | 80.6 | 1.39 | 0.10 | - | - | picture |  |
| Service_dock0 | square hatch 0.3 | 1 | 73.9 | 1.29 | -0.38 | - | - | picture |  |
| Brake0 | attitude thruster quad | 1 | 22.6 | 2.26 | -0.27 | - | - | designed |  |
| Archive_baffle1 | core port, hexagonal, 0.4 across | 1 | 61.3 | -1.23 | -0.40 | - | - | picture |  |
| Heat_sink1 | louvre panel 0.5 x 0.2 | 1 | 80.6 | -1.39 | 0.10 | - | - | picture |  |
| Service_dock1 | square hatch 0.3 | 1 | 73.9 | -1.29 | -0.38 | - | - | picture |  |
| Brake1 | attitude thruster quad | 1 | 22.6 | -2.26 | -0.27 | - | - | designed |  |

Totals: 5 gun mounts with 6 barrels; 0 launcher tubes; 2 engines; 0 intakes; 0 dishes; 0 claws; 0 chains.
No gun rests facing aft: every gun row above points forward or out to the side (yaw under 90 degrees).

## Major masses

| Mass | Station % | Offset range | Height range | Colour | Note |
|---|---|---|---|---|---|
| Hull pressure spine | 11.9 to 93.7 | -1.67 to 1.67 | -0.85 to 0.92 | machined armour |  |
| P bow shade | 0.0 to 33.3 | 0.22 to 2.34 | 0.03 to 0.86 | machined armour |  |
| P bow sole | 0.0 to 33.3 | 0.22 to 2.34 | -0.86 to -0.03 | machined armour |  |
| S bow shade | 0.0 to 33.3 | -2.34 to -0.22 | 0.03 to 0.86 | machined armour |  |
| S bow sole | 0.0 to 33.3 | -2.34 to -0.22 | -0.86 to -0.03 | machined armour |  |
| Guard hoop | 27.9 to 73.2 | -2.50 to 2.50 | -1.58 to 2.34 | stepped satin and dusk violet plates | run 17: eight canted breaks, mirrored, a middle port channel |
| Drive collar | 82.8 to 91.7 | -2.16 to 2.16 | -1.25 to 1.25 | stepped satin and dusk violet plates | run 17: six real breaks, every second plate a step down |
| Archive pod | 55.7 to 72.4 | upper half of the spine | to 0.12 over it | satin violet, dusk violet cap | run 17: recessed slit groove each flank, two transverse breaks |
| Spine collars | 44.1 to 45.4, 77.5 to 78.7 | round the spine | 0.10 proud | dusk violet | run 17: bevelled frame collars clear of B-1, B-2 and the pod |

## Hard points and fit

Read from [Godot's rules table](../../../../godot/rules/data/tables.json), with port first for paired weapons.

| Slot | Mount | Weapon and arc | Muzzles and facing |
|---|---|---|---|
| 0 | TP | gauss T | `hp_w0_gauss_T_0`, tracks with the port turret |
| 1 | TS | gauss T | `hp_w1_gauss_T_0`, tracks with the starboard turret |
| 2 | AP | doom F | `hp_w2_doom_F_0`, fixed at the port lens |
| 3 | AS | doom F | `hp_w3_doom_F_0`, fixed at the starboard lens |
| 4 | G1 | gsentry T | `hp_w4_gsentry_T_0` and `hp_w4_gsentry_T_1`, track with the spire |

All five mounts rest forward. The two `hp_eng` point aft through the two exits. The `hp_core` lies at the center.
The paired brake and boarding points are on the fitting flanks. The six breach points are split across bow, guard and
stern. The aft pair is staggered across the collar and drive approach so both stay clear of fittings and each other.
The fit report has zero mount, clearance, weapon traverse, lane and exhaust findings. The port breech flange seats
in the upper cheek. The two lenses and both horn crowns clear the opening. No rules arcs were changed.

## INSIDE

The shell has a .18-unit pressure skin, tapered cheek liners up to .22, and a .28-unit guard section. The shared Eclipse
interior kit dresses the enclosed capacitor galleries, the Archive vault, the bridge and the twin drive galleries.
Seven bulkhead stations and two service decks carry modeled machinery and frames. The Archive reactor stays inside
the pressure shell. Its two baffles sit clear of the guard returns. The shared interior trim atlas uses albedo, normal,
ORM and local emission. The Godot geometry break check found no split machine, no interior outside the ship and
interior wall, floor and frame detail across all three main pieces.

| Break line | Station % | What it opens |
|---|---|---|
| B-1 | 30.4 (seam wanders 29.0 to 31.9) | Cheek armour tears behind the paired emitters |
| B-2 | 75.1 (seam wanders 73.9 to 76.0) | Archive aft frame and drive tubes tear together |
| Guard peels | 33.8 to 71.8 (along) | Curved side courses peel away between the roots |

## Paint stack

The run 9 pilot uses the Eclipse stack and follows the approved #2851 run 13 surface language. The hoop, collar and
mandible plates are a step lighter than the pressure spine. The dark metal belongs to the cut floors and the lighter
honed metal to the sloping cut walls. Neither extends onto the faces as painted lines. The cuts keep their run 7 depth
and follow the curve, tapering with the thin mandible tips. The fine etch settings and game palette are unchanged.
The ship carries no projected concept paint. The class calls for 4096 maps, calibrated Eclipse AO and Godot import LODs
on the final asset.

Run 16 (issue 1423): the etched lines are real V grooves in the baked relief, a third of run 15's painted width, with
only the cut floor darkened; a machined border groove runs inset along every plate crease; the hoop crown's cuts are
shallower. E15 bakes its own clearcoat (none) into its material extras, so the game's faction coat no longer draws a grey
crown cap and white bevel dashes over the baked roughness. The 24-sided nacelle plates are real slabs standing proud of
the drum, not skins 0.0004 over it. Settings: `eclipse_finish` in tools/recipe/ships/deathless_E15.json.

Run 17 (issue 1423, from Neon's review #3162, contrib/neon/reviews/gatehouse_exterior_material_1207.md on neon/issue-3162; Ryan
Dec 7: it looks unfinished next to the concept). The value ladder is carried by real plates, each change of tier at a real cut:
- Spine: a lighter dusk violet deck between the deck-edge courses, satin violet flanks, a near-black heat-shield belly below the
  waterline courses (now real recessed courses). Two bevelled dusk violet frame collars (s 9.4 and 16.4).
- Mandibles: three transverse armour breaks (s 1.6, 3.8, 5.6) and a stepped cheek ledge each side of the crown cap; the crown cap
  alternates dusk violet and satin violet plate by plate, the inner jaw is the heat shield; two service covers over the capacitor
  banks. Every cover now sits in a 0.036 groove and a 0.016 step (the old 0.009 dents vanished at cam 26).
- Guard hoop: eight canted armour breaks lean across the band (a twentieth of a turn edge to edge), mirrored port to starboard;
  every second plate is a 0.012 step down; a recessed middle channel holds a row of four violet ports on each flank (#2916
  FS-deathless port rows). Drive collar: six real breaks, stepped plates.
- Archive pod (the concept's aft focal point): a chamfered armoured fairing over the upper spine from s 11.7 to 15.2 with a
  dusk violet cap and a recessed groove down each flank holding a thin violet-white slit (corona gain 0.85).
- An armoured violet blister under the port hoop gun, tilted to the band; the starboard gun keeps its flared saddle, since any
  blister there blocks its barrel's sweep down the hoop's slope. A stepped violet blister under the spire.
- Finish: no engraved hairlines (no corduroy). The chalk outline on every crease came from the metal frames' own edge wear in
  the frame coat (gunv 1.42, steel 1.40); it drops to 0.35, the plates' to 0.28, bare edges satin (0.28). The colour's fine
  detail is a satin brushing in short fine dashes along each part (a quarter as strong on the dusk violet plates, where it read
  as woodgrain), a sub-texel peen with almost no relief and a dark machined border groove along every crease. Zones: shade
  rough 0.38 metal 0.18, shade2 0.30 and 0.32, violet 0.28 and 0.42, gunv 0.31 and 0.84, no clearcoat; the bells take the
  near-black shade. Lights are the kit's own corona strips (the hoop rims, engine exits, lens lips, the port rows and the
  Archive slits); the Eclipse stack declares no painted running lamps (stack.py RUNNING_LIGHTS).

## Counts and review (R553: reported, never a budget)

The run 9 pilot exports 107,822 triangles including the three tracking meshes, up from 101,678 in run 7. The authored
interior is unchanged at 23,712 triangles. These are geometry counts, not measured frame time or draw calls.

| Detail measure | Run 8 PC bake | Run 9 4096 CPU bake | Eclipse floor |
|---|---:|---:|---:|
| Normal relief | 1.25 degrees | 1.00 degrees | 0.88 |
| Albedo contrast | 0.359 | 0.409 | 0.400 |
| Roughness spread | 0.125 | 0.189 | 0.110 |

Run 9 uses the same silhouette and the run 8 shape reference. Stage 5 found no exposed room colours or bare surfaces.
In the 4096 bake the engine triangle and edge densities are 0.82 and 0.99 times the hull's. Strut triangle density is
1.07 times the hull's, up from 0.52. The check reports no paint or mesh under-density flags. The Board captures the R547
views at cameras 26 and 170 before any install or final rebake.

## Changed from the picture

- The 45%-length guard closes into the ship fore and aft. Its broad upper arch replaces the flat diagonal of the v3 blockout.
- The paired mandibles keep the nose split. The breech flange seats in the cheek, not in the firing lane.
- The canted shoulders carry raised bearings so the cannons can turn without moving through the guard. The archive baffles
  moved forward and the dock pair aft to stay clear of the returns. The aft breach pair is staggered to clear the drive fittings.
- A separate short collar leaves the twin bell openings visible. The pressure shell carries an authored liner and enclosed
  trusses, galleries and machinery all the way through.
