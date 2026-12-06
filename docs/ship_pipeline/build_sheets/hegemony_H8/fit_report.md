# hegemony_H8 fit report (35 percent anvil with the approved Meridian surface (R540); RULEBOOK 5.15 and 5.16, ships.md 2c, R217 to R219)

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


## How 35 percent anvil with the approved Meridian surface (R540) fixed them

| Clash (before) | Fix |
|---|---|
| Nozzle pods E1 and E2: their inner walls inside the aft body, then inside the transom frame | the exits moved to 0.4 aft of the transom; the housings still sit in the stern block |
| The shorter transom brought the engine housings into the aft thruster mounts, and the aft latch row touched the crew louvre | move the thrusters and crew louvres forward onto clear skin |
| The small nozzle openings put their exit markers too far from the deep guide vanes | Run the kit vanes closer to the mouth, still recessed behind the open lip and clear of the exhaust. |
| Windows W1 inside the bow frame, where the block tapers in plan | the forward windows moved aft to 3.55 and 3.15, where the sides run parallel |
| Forward fittings shared the new turret seat near the step | move the louvres to the deck edges, move the hatch forward, keep latches at the aft break and seat the compact lance on a low machined terrace |
| Aft latch row LA against the deck hatch H2 | H2 aft to 3.0 |
| The aft deck took no panels and the block deck few: the deck fittings' keep-outs covered the narrow decks | a tighter keep-out margin and a finer deck grid (0.28); the aft louvre pair over the drive feeds left out |
| The aft latch rows' clamps inside the new deck panels | the aft latch rows set 0.03 proud, on the panels |

The table above is every finding, in the order the check made them.

## The sheet as delivered (after)

Counts: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 223 objects, 44 parts, 252 close pairs, 255 rays, 2 guns, 12 sensor pairs, 1 turrets swept, 10 cones, 27 apertures, 1 lanes, 0 struts, 0 dress floats, {'plate': {'objects': 6, 'pieces': 6, 'crossings': 0, 'reported': 0}, 'fin': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 0}, 'vane': {'objects': 2, 'pieces': 6, 'crossings': 0, 'reported': 0}, 'panels': {'objects': 17, 'pieces': 1247, 'crossings': 0, 'reported': 0}} cross kinds.

**Zero clashes left.** No clash is left in as intended.

| Turret | Slot | Arc (bearings) | Sweep steps clear | Rest | Reach to port | Stopped by | Reach to starboard | Stopped by | Under 60 |
|---|---|---|---:|---:|---:|---|---:|---|---|
| T1 | T | -180 to 180 | 73 | 0 | all round | - | all round | - | no |

Reach is measured from the rest bearing, in degrees, turning toward port (bearings rising) and toward starboard; "all round" means nothing stops it within 180. Every turret clears its whole data.js slot arc (sweep steps above). Under 60 degrees either way: none.

Picture: [fit_view.jpg](fit_view.jpg) (top and side with arcs, sweep circles, exhaust cones and exits).
