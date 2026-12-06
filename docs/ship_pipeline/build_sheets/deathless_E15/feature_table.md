# E15 Totality | Gatehouse build sheet

Eclipse (`deathless`) battleship, rules hull `d_totality`. Sheet v3, Dec 5 2026. Refs #1423.
Ryan picked [E15-E Gatehouse](../../../shots/issue-1423-codex/E15-E_full.png) on the Dec 5 2026 02:29 UTC decision card.
**Stage: build-sheet blockout, not built.** No asset code assigned, no recipe run, no install. Keep `unreleased: true`.

[Top, side and front beside E15-E](../../../shots/issue-1423-codex/E15_Gatehouse_blockout.png) |
[V1 fit and cutaway for interior layout only](../../../shots/issue-1423-codex/E15_Gatehouse_fit_inside.png)

The v1 fit plate is retained for the compartment layout. Use the v3 plate and table for the bow, hoop and collar.

## Form and scale

- **Length 21.00 world units**, the Battleship class length in `godot/render/hull_table.gd`. That is the authored length, not a
  measurement from the concept or a change to rules `size: 1.0`. The battle read is about 1.15 hexes under R491.
- Station `s` runs aft from the bow tip, in world units. Game frame `X = 10.50 - s`, `Y` up, `Z` across, negative toward port.
  Side is true port beam, bow left. Top is directly overhead, bow up, port left. Both use one scale with a 5-unit bar.
  Front is bow-on, underside is orthographic and the concept three-quarter is for shape, not measurement.
- Two slim curved mandibles run nearly parallel down the nose, with tips that turn in and leave a 0.70-unit split.
  Their upper and lower lips frame each recessed Corona lens without bridging the split or covering the fixed bore.
- The guard wraps the pressure spine from **s 5.90 to 15.35**, or **45% of the 21-unit hull**. From above, the long oval
  narrows into the spine at both ends. From the side, one broad band rises from low forward to a rounded crest and sweeps
  down into the aft roots. From the bow, the hoop is an ellipse canted **24°**, high on starboard. Keep the open windows
  around the spine. The smaller drive collar and the twin bells behind it are unchanged.
- **Beam 5.00** at the midship guard, about 1.50 times the 3.33-unit spine beam over the local guard shoulder lands.
  The narrower pressure spine itself is unchanged. The nose overhang is **0.55**
  from the tip to the upper deck edge. The belly has a shallow armored service flat, no keel fin.
- Use the side for longitudinal placement and elevation, the top for beam and offset. The feature table wins on count.
  The revised guard is one schematic volume across the v3 views. They establish form and planned fit, not measured kit-mesh clearance.

## Route per part

Kit means the existing [Eclipse parts](../../../../tools/blender/kits/eclipse/parts.py), with the Zenith E12 as the assembly
reference. Hand-built means sheet-specific mass or fit work in the future build, not a kit fork. No generated part ships.

| Part and route | Count | Center station / span from bow | Centerline offset, height and facing | Fit and subparts |
|---|---:|---|---|---|
| Hand-built curved mandibles | 2 | 3.15 (15%), s 0 to 7.00 | Tips Z ±0.35; roots sweep out to maximum outer edges Z ±2.35; facing +X | Taper the paired tips inward. Upper and lower lips leave an open bore around each recessed emitter, with a thick fixed mount at the root. Do not join the tips. |
| Hand-built pressure spine and armor sole | 1 | 10.35 (49%), s 2.50 to 19.70 | Z 0; low oval shoulders, width 2.10 at the waist; forward +X | Spine runs through both hoops and stays distinct between the guard roots. Low dorsal bridge at s 8.4 (40%); shallow ventral service flat. Blend deck edge into the mandible roots. |
| Hand-built guard hoop with kit strut forms | 1 + 4 struts | 10.63 (51%) envelope center, outer s 5.90 to 15.35 | Start the bow section at radii 2.50 across Z and 1.74 in Y, roll it 24° about the spine at Y +0.38, and scale across Z to a 5.00-unit beam. With `u = (Y - 0.38) / 1.89` on that datum, the belt center runs at `s = 9.70 + 1.98*u + 0.25*u²`. Crown the upper face and ease it down into the aft returns. | Broad beveled belt, 2.46 to 2.80 wide along s and 0.28 thick radially. Two forward roots begin at s 5.90. Two aft returns sweep down from the crest near s 12.0 and reach the spine at s 15.35. Keep the recessed liner and side windows. |
| Hand-built drive collar and socket yoke | 1 | 18.35 (87%) center plane, s 17.40 to 19.30 | `s = 18.35 + 0.50*Y` at mid-surface; outer radii Y 1.25, Z 2.16; inner radii Y 1.09, Z 2.01; axial width 0.65 | Narrow separate band on the aft yoke, 4.32 units across against the guard's 5.00. Twin bells stand proud of it and exit at s 21.00. Check collar clearance on the actual housings. |
| Kit `gun(weapon='gauss')`, hand-built saddles | 2 | 10.55 (50%) pivot | Z ±2.12; Y +1.10 port, +1.87 starboard; rest +X | One rail pair per Null cannon. Low shade, accelerator collars, rails and shock ring above the outer shoulder. Move the saddles in with the narrower guard and seat each to the canted shoulder. Fixed gaiter follows the hoop skin around the whole traverse. |
| Kit `spinal(kind='arc')`, cheek sockets | 2 | 3.25 (15%) mount | Z ±1.05, Y 0; fixed +X | Corona arc lenses recessed at the open bow notches. Keep the horn crown and lens, not a cannon barrel. Shorten the enclosing cheek lip as needed for the actual kit firing lane. |
| Kit `gun(weapon='gsentry')` | 1 | 7.50 (36%) pivot | Z 0, Y +1.07; rest +X | Low Null spire on the central upper land on the forward spine. Seat, banded post, crescent head and two needle rails. |
| Kit `engine_bell` | 2 | 19.20 (91%) bodies, exits s 21.00 | Z ±1.30, Y 0; aft -X; radius 0.71 | Ribbed housing, vanes, open throats and thin pale-violet exit rings. No solid plug at the exit, no flames. |
| Kit `reactor_core`, `corewin`, `vent`, `hatch` | 1 core, 2 slits, 2 vents, 2 hatches | core s 12.75 (61%); slits s 14.20 (68%); vents s 16.10 (77%); hatches s 14.70 (70%) | Core Z 0; slit, vent and hatch pairs follow the local flank | Armored Archive cage, thin baffled side slits, recessed drive cooling and flush service hatches. No exposed ball or added lamp strip. |
| Kit `thruster`; hand-built boarding sockets | 2 of each | RCS s 4.90 (23%); boarding s 14.70 (70%) | Paired on the local flank; RCS points +X, boarding outboard | Cut real openings, keep the hull skin closed around each socket and put the anchor at the actual opening. |

## Hard points and fit

Use the [hard-point contract](../../HARDPOINTS.md). Take slot number, weapon and arc directly from
[`tables.json`](../../../../godot/rules/data/tables.json). Register the paired mounts port first in build order.
The coordinates below are design stations, not export offsets. Put each point on its actual muzzle or opening after fit.

| Godot slot | Mount | Planned muzzle (s, Y, Z) | Hard point and rest axes |
|---:|---|---|---|
| 0 | Port Null cannon | (8.95, +1.24, -2.12) | `hp_w0_gauss_T_0`, child of port turret; -Z along +X in the ship frame at rest |
| 1 | Starboard Null cannon | (8.95, +2.01, +2.12) | `hp_w1_gauss_T_0`, child of starboard turret; same rest direction |
| 2 | Port Corona arc | (2.40, 0, -1.05) | `hp_w2_doom_F_0`, at the lens; fixed +X |
| 3 | Starboard Corona arc | (2.40, 0, +1.05) | `hp_w3_doom_F_0`, at the lens; fixed +X |
| 4 | Central Null spire | (7.03, +1.48, ±0.04) | `hp_w4_gsentry_T_0` and `hp_w4_gsentry_T_1`, one per needle, both children of the spire turret and both aimed forward. |

- Two `hp_eng` at s 21.00, exits along -X and local up along ship +Y. One `hp_core` at planned mass center
  s 10.50, Y 0, Z 0, identity frame. No bay or shield surface.
- Two `hp_rcs` at the s 4.90 sockets and two `hp_board` at the s 14.70 hatches, port then starboard for each.
  Up is ship +Y. The boarding axes point away from their respective flanks.
- Exactly six `hp_breach`: paired port/starboard on the exposed cheek shade bands at s 4.0 (prow), guard lower shoulder bands
  near s 10.0 (mid), and drive-collar bands about s 18.2 (eng). Seat to the actual skin with outward +Y and fore-aft tangent -Z.
  Keep each at least 0.03 ship units clear of all part surfaces under the contract.
- **Blockout fit read:** the two Corona centers have straight parallel lines between the mandible lips, the Null cannon rest
  lines are outboard of the cheeks, the spire is between the fixed lanes, and the bells exit behind the small collar.
  In the build, check full emitter horns and bore clearance, actual turret traverse and elevation against both hoops,
  and both exhaust cones. Keep the fixed collar and turret foot attached to the same armor piece and the turning skin
  nested in its saddle throughout. Measure with stage 4, not from the diagram. Do not narrow a rules arc to cure a bad fit.

## Inside

Armor is real thickness, not a single shell. Start with a 0.22-unit cheek skin, 0.18-unit spine skin and a 0.12-unit dark
inner liner under the shade bands. Each hoop has a closed beveled lip and curved internal ribs. Route the load and feed lines
through the four guard roots and the aft yoke into the spine. No exposed room faces in intact views.

| Region | Authored interior through the full length | Failure order |
|---|---|---|
| s 0 to 7.00, split bow | Two capped emitter galleries around fixed capacitors, finned service racks, ribbed decks, arched bulkheads and feed conduits through each cheek root. | Outer cheek bands peel off their curved joins first. An irregular relief path around s 6.2 to 7.0 passes behind both emitter housings and ahead of the spire; no machine is split. |
| s 7.00 to 15.80, bridge and Archive | Dark ribbed galleries above and below the Archive cage, framed vault bays on either side and curved inner ribs reaching the hoop backs. Deep baffles block the windows from reading as gaping holes. | Guard shade peels in curved band segments between its roots. Turrets and saddles ride each shoulder whole. Archive walls and galleries tear with the pressure shell rather than staying as flat panels. |
| s 15.80 to 21.00, drive | Two ribbed turbine galleries, real bore walls, service decks on both sides of the enclosed central feed, arched bulkheads and collar liner. | Kink the aft break between s 15.5 and 16.3 ahead of the turbine bodies and aft of the hatch pair. Collar bands then peel along their curves; each bell and exit ring stays with its housing. |

Use the existing Eclipse modeled interior kit and shared interior trim atlas (albedo, normal, ORM and local emission at the
Archive). Run lining, decks and frames to each end. The cutaway plate is a layout check. At build, show each authored break
open, and prove zero inside pixels escaping the intact shell. Rag the inside and outside along the same seam. Keep optional
peel paths inside their compartments rather than crossing a transverse seam.

## Paint stack

`tools/blender/kits/eclipse/stack.py`, recipe `"bake": "stack"`. Match D21_23 as approved on the #2851 run 13 pilot
(`86dfc36f`, Ryan's Dec 5 00:18 UTC pick). R540 means **smooth machined violet-black bands and thin etched lines**. Give
band boundaries and etched edges shallow modeled cuts or steps. No raised rectangular tiles and no paint or normal map in
place of a structural seam. Carry the same finish onto the turret shades, bell lips and sockets. Keep the bright, narrow
violet-white rim intermittent and the core light behind the slit baffles. No green, pooled glow, large glowing windows or flames.

Use geometry masks for shade face, band edge, metal, liner and restricted emission. Use the Eclipse trim for fine machining
and flush fasteners, and the Eclipse sigil, archive glyphs and ticks sparingly as decals. No concept projection. Use the existing
authored look and faction light colors. Plan 4096 maps by class, calibrated AO and Godot import LODs at build.
The checked-out stack is the integration starting point, not a claim that #2851 run 13's exact pilot revision is already merged.

## Budget and next build proof

Planning estimate only, not a limit (R553): **65k to 95k triangles** at LOD0 (32k to 45k skin, hoops and seats, 17k to 24k external kit and
fittings, 16k to 26k authored interiors). Allow **9 to 14 surfaces and roughly 9 to 14 main-pass draws** for one intact visible
hull at LOD0, excluding shadow and FX passes. Report the actual triangles, draw calls and surfaces after the build, plus
triangles and edge features per area for hull and parts (parts at least the hull's, R555). R111 binds on the measured RTX 5080 scene gate,
not the estimates. No ms result or export manifest exists yet.

Next build run: take the approved concept as the stage 2 outline and grime reference only. Build the sheet through the
contract, then report outline overlap, weapon match, fit, stage 4 audit, surface and stage 7 checks. Show all nine blob cells
and the R547 views at cameras 26 and 170 beside the approved concept before any final bake or publish.

## Changed from the picture

- The v3 guard is a long oval over 45% of the hull. Its broader arched belt replaces the flat diagonal of v2, with four
  tapered load paths returning to the spine. The shoulder saddles follow the narrower guard and its front cant.
- Tapered the mandibles toward their close, separate tips rather than flaring them. Kept the two Corona lenses recessed
  between the lips and the collar narrower than the guard, short of the twin engine exits.
- Replaced round concept weapon barrels with the Eclipse kit's rail and emitter shapes. Kept weapon count and intent, and
  made each cannon foot or emitter mount part of the surrounding metal rather than a separate silhouette.
- Opened the two drive throats past the collar, added the belly plate, inset service hatches and two braking sockets. These are
  explicit fit and section decisions where the concept left the stern or underside unclear.
- Added hull thickness, real band breaks and the through-hull interior. The approved cant, small aft collar, close-set mandibles
  and violet Eclipse family finish stay.
