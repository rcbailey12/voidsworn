# hegemony_H7 fit report (Picket v3 dart plated bow to stern, plates fitted to every fitting, dark framed collars; RULEBOOK 5.15 and 5.16, ships.md 2c, R217 to R219)

Made by `tools/blender/build_sheets/clash.py` on the built blockout (it runs inside every `build.py ... render` and on its own
with `build.py <code> <out> fit`). What it tests, on every part of every type:

1. **CLASH**: no part intersects another part; no non-mount piece (barrel, bell, blade, lid, slat, lens) sits inside the hull.
   Mount pieces (rings, collars, plates, saddles, sunk tubes) may sit into the hull, never into another part.
2. **MOUNT**: every part touches the hull through a mount piece.
3. **ARC**: every gun, at every bearing of its data.js slot arc (core.js inArc: F 60 degrees either side of the bow, P and S
   30 to 150 off the bow, T all round, 5 degree steps), has a clear line at an elevation it can reach (turrets 0 to 30, flak
   0 to 60, casemates -10 to +20), out to 60 percent of the ship's length.
3b. **SENSOR** (R240): no gun sits behind or aims through a dish, antenna or mast: the gun's whole firing volume (every
   bearing of its slot arc, every elevation it can reach, out to 60 percent of the ship's length) misses every sensor piece's
   box padded by the gun's calibre; firing just over a dish is not enough.
4. **SWEEP** (R219): every turret's turning pieces turned through every bearing of its arc touch nothing; no two turrets meet
   when both turn through their arcs.
5. **EXHAUST**: nothing in any engine or thruster exhaust cone.
6. **EXIT**: no launcher cell, tube mouth, dish beam, hatch, lamp, vent or slit is covered.
7. **LANE** (R221: parts must not look like they conflict): each rack has a firing lane forward of its cells (4 degree spread,
   to 80 percent of the ship's length) and a backblast aft (15 degree spread, 2.5 rack depths or 15 percent of the length);
   no gun may sit in either, resting or turned through its slot arc, even when no mesh touches.
8. **Turret reach** (the issue 560 lesson: deck dressing can pin a turret): each turret is turned from rest each way in 5 degree
   steps until something stops it; the table below gives the real reach and flags any under 60 degrees either way.

Turret marking for issue 560 (R219): each turret is an empty named `<id>_turret` at the ring centre (local +Z = the mount
normal), with custom properties `turret=1`, `slot`, `weapon`, `arc_lo`, `arc_hi`, `arc_deg` (bearings from the bow, + to port, as
core.js inArc), `rest_yaw`, `rest_pitch`; its turning meshes `<id>_turn_<material>` are its children (mesh in the pivot frame,
also `turret=1`); its fixed ring and bolt ring `<id>_mount_<material>` stay on the hull. Casemates are single fixed parts
(`turret=0`, `gun_fixed=1`).


## How Picket v3 dart plated bow to stern, plates fitted to every fitting, dark framed collars fixed them

| Clash (before) | Fix |
|---|---|
| Run 7: the bow deck, the ground round the intake, hatch H1, the receiver fin and the whole stern deck shredded into stepped tiles and crumbs or lay bare, because the plates were held back by padded circles round every fitting (the casemate and nozzle circles reached over the deck) | Run 8: the deck is cut into strips and frame stops that line up with the hatches, the barbette, the louvres, the doors and the intake; a plate is held back only where a fitting's own outer surface reaches it, never as a quarter cell; the plates are laid on the module's own loft (skin_mesh), and the receiver and latch rows sit on the plate tops |
| Run 7: every fourth plate was glossy trim metal (htrim) that reflected black space and fizzed on its bevels | Run 8: the small plates are the matte naval armour (hpanel), as on H10 |
| Run 7: the collar shoulders were broad blue-grey hull shade and read as pale painted stripes on the lit flank | Run 8: each joint is a dark groove with two framed steel trim collars proud of the skin either side, the H8 and H10 band |
| Run 7: the service wells were wide (0.055) and read as a row of pale blue tiles | Run 8: the kit's narrow slot (0.030), as on H10 |
| Run 7: the intake read as three thin stripes with a bright bus sliver on the port wall | Run 8: the field contacts fill the floor between the capacitor bands as one glowing pool; the wall bus bars are gone |
| Run 6: the deck read as mottled slate, one dissolved skin with no plate breaks for the finish to step between | Run 7: the deck, flanks and belly are real flush plates (HP.module_panels, the H8 and H10 register) on a plain skin; the Picket-only albedo pass is gone |
| Run 6: the bow intake was four flat blue quads that baked to grey slate, with a black notch at the aft corners of its carved well | Run 7: a lined well opened through the skin grid (no carve, no dissolve) holding a lens in a bezel, three capacitor bands and field contacts, lit and baked like the H8 and H10 trench lens |
| Run 6: the collar shoulders on bare bright metal flashed silver on the lit flank; the latch rows read as chunky studs | Run 7: the collar shoulders take the hull metal; the latch rows are low flush clamps |
| Run 6: the deck access pockets read as glazed blue tiles | Run 7: they are gone with the milled skin; the plate register carries milled service slots with dark floors and return walls, as on H8 |
| Run 4 panels lay almost on top of the midship deck, including the patch aft of the flak plinth | Remove the second deck layer. The continuous hull mesh now owns the plate caps, seams and counterbores. |

Run 8 passed the fit check, the stage 4 audit, the sheet contract, check_export and the death seam check in the cloud.

## The sheet as delivered (after)

Counts: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 215 objects, 36 parts, 208 close pairs, 219 rays, 2 guns, 12 sensor pairs, 1 turrets swept, 8 cones, 17 apertures, 0 lanes, 0 struts, 0 dress floats, {'plate': {'objects': 4, 'pieces': 4, 'crossings': 0, 'reported': 0}, 'fin': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 0}, 'vane': {'objects': 2, 'pieces': 6, 'crossings': 0, 'reported': 0}, 'panels': {'objects': 18, 'pieces': 401, 'crossings': 0, 'reported': 0}} cross kinds.

**Zero clashes left.** No clash is left in as intended.

| Turret | Slot | Arc (bearings) | Sweep steps clear | Rest | Reach to port | Stopped by | Reach to starboard | Stopped by | Under 60 |
|---|---|---|---:|---:|---:|---|---:|---|---|
| dorsal | T | -180 to 180 | 73 | 0 | all round | - | all round | - | no |

Reach is measured from the rest bearing, in degrees, turning toward port (bearings rising) and toward starboard; "all round" means nothing stops it within 180. Every turret clears its whole data.js slot arc (sweep steps above). Under 60 degrees either way: none.

Picture: [fit_view.jpg](fit_view.jpg) (top and side with arcs, sweep circles, exhaust cones and exits).
