# hegemony_H7 fit report (Picket v3 dart with the Meridian machined skin and intake; RULEBOOK 5.15 and 5.16, ships.md 2c, R217 to R219)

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

## Run 4 Picket, checked (before)

The same dart and fittings, with a separate layer of panels over the hull. Counts: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0.

| Check | Part | Against | Hits | What |
|---|---|---|---:|---|

## How Picket v3 dart with the Meridian machined skin and intake fixed them

| Clash (before) | Fix |
|---|---|
| Run 4 panels lay almost on top of the midship deck, including the patch aft of the flak plinth | Remove the second deck layer. The continuous hull mesh now owns the plate caps, seams and counterbores. |

The fit check missed the layered deck in run 4. A downward ray probe around the deck aft of the flak plinth hit both the deck and panel surfaces in 11,370 of 24,111 samples. At the closest hit the surfaces were only 0.000514 world units apart. Run 5 has one exterior deck surface under the same probe. This removes the overlapping panel layer. The Board pilot still needs to check the checker artifact at camera 26.

## The sheet as delivered (after)

Counts: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 175 objects, 36 parts, 89 close pairs, 219 rays, 2 guns, 12 sensor pairs, 1 turrets swept, 8 cones, 17 apertures, 0 lanes, 0 struts, 0 dress floats, {'panels': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 3}, 'plate': {'objects': 4, 'pieces': 4, 'crossings': 0, 'reported': 3}, 'fin': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 0}, 'vane': {'objects': 2, 'pieces': 6, 'crossings': 0, 'reported': 0}} cross kinds.

**Zero clashes left.** No clash is left in as intended.

The extent, fitting positions, break paths and authored room records match run 4. The new skin filters more of the automatically generated ribs near the plating. The authored decks, frames, rooms and emergency light positions are unchanged.

The 2048 CPU paint proof passed the detail floor (2.44 degrees of relief, 0.133 albedo contrast, 0.174 roughness spread) with no exposed interior or bare surface pixels. Its painted export passed `check_export` with 14 hard points, 24 rooms, 3 segments, 2 joints and 4 legal joint combinations. The LOD0 budget is 52,896 triangles including the turret. This is a local proof, not a Board pilot or an install.

| Turret | Slot | Arc (bearings) | Sweep steps clear | Rest | Reach to port | Stopped by | Reach to starboard | Stopped by | Under 60 |
|---|---|---|---:|---:|---:|---|---:|---|---|
| dorsal | T | -180 to 180 | 73 | 0 | all round | - | all round | - | no |

Reach is measured from the rest bearing, in degrees, turning toward port (bearings rising) and toward starboard; "all round" means nothing stops it within 180. Every turret clears its whole data.js slot arc (sweep steps above). Under 60 degrees either way: none.

The [previous fit picture](fit_view.jpg) records the unchanged mounts. Rebuild the run 5 overlay from the sheet before judging the new exterior.
