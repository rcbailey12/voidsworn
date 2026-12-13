# hegemony_HB1: Twin-rail carrier bomber (Hegemony Navy bomber wing craft), build sheet

Hegemony Navy (hegemony) | class Squadron | version 2 (HB2-B rebuild (issue 3910): its own shape, the twin-rail carrier), 2026-12-13 | blockout: built in the issue 3910 cloud thread (Blender 4.5 bpy wheel, Cycles CPU); `build.py hegemony_HB1 <out> render` rebuilds it from this file

**Length 1.6 world units** (data.js bomber (cls 'Squadron', the Hegemony wing: hegemony sq 'bomber'); length from godot/render/hull_table.gd CLS_LEN['Squadron'] = 1.6 (the game fits every wing craft to one unit length, godot/render/squadron_wing.gd; docs/playbooks/scale.md)). Frame: +X bow, +Y port, +Z up; station % from the prow tip; offset + port / - starboard; height from the hull datum (the hull centreline is z 0). Counts in this table outrank the pictures.

## Measured off the views

Weapon match (R241): **PASS**, 0 problems. [Full record](weapon_match.json).

| Slot | Weapon | Arc | Shots | Visible mounts (muzzles) |
|---:|---|---|---:|---|
| 0 | bombs | T | 2 | BT (2) |

| Check | Value |
|---|---|
| model length | 1.604 |
| length side | 1.608 |
| length top | 1.608 |
| length disagreement percent | 0.0 |
| beam top | 1.045 |
| beam bow | 1.045 |
| beam disagreement percent | 0.0 |
| height side | 0.203 |
| height bow | 0.203 |
| height disagreement percent | 0.0 |
| widest at station percent | 86.9 |
| hull beam | 0.35 |
| hull depth | 0.15 |
| L to B hull | 4.57 |
| L to H hull | 10.67 |
| prow overhang | 0.01 |
| outline iou percent | 88.4 |
| mass outline iou percent | 88.5 |
| PASS | True |

## Feature table (every gun, launcher, engine, dish, claw, chain and major fitting)

| ID | Fitting | Count | Station % | Offset | Height | Points | Game slot | Source | Note |
|---|---|---:|---:|---:|---:|---|---|---|---|
| BT | rocket rack, 1 by 2 cells | 2 tubes | 28.4 | 0.00 | 0.00 | forward | T bombs | picture | the bomb payload (data.js bombs T, 2 shots): a long dark cassette of two octagonal tubes clamped in the channel between the rails, muzzles a quarter back from the bows, fixed forward; the craft turns onto its target |
| W2 | bomb-aiming slit 0.051 x 0.016 | 1 | 0.4 | 0.21 | 0.01 | - | - | picture | the bomb-aiming optics in the port rail's bow face: dark glass in a machined frame (the concept's dark bow slot) |
| W3 | bomb-aiming slit 0.051 x 0.016 | 1 | 0.4 | -0.21 | 0.01 | - | - | picture | the bomb-aiming optics in the starboard rail's bow face: dark glass in a machined frame (the concept's dark bow slot) |
| W1 | sensor slit 0.064 x 0.009 | 1 | 67.9 | 0.00 | 0.12 | - | - | picture | the pilot's sensor slit in the pilot module's sloped front face, over the brace: dark glass, no canopy |
| E1 | drive, rectangular slit 0.18 x 0.04, two cells | 1 | 99.9 | 0.31 | 0.01 | exhaust aft | - | picture | the port drive: one recessed ion-blue slit on the rail's stern face, two cells behind an upright guide vane (the faction's flat row of rectangular nozzles), in an armoured pod |
| E2 | drive, rectangular slit 0.18 x 0.04, two cells | 1 | 99.9 | -0.31 | 0.01 | exhaust aft | - | picture | the starboard drive: one recessed ion-blue slit on the rail's stern face, two cells behind an upright guide vane (the faction's flat row of rectangular nozzles), in an armoured pod |

Totals: 0 gun mounts with 0 barrels; 2 launcher tubes; 2 engines; 0 intakes; 0 dishes; 0 claws; 0 chains.
No gun rests facing aft: every gun row above points forward or out to the side (yaw under 90 degrees).

## Colour zones (break stations from the side view; finish from the beauty)

| Zone | From % | To % | Where | Note |
|---|---:|---:|---|---|
| pale grey module plate, steel-blue trim on the bands, the clamps and the edging (paint stage) | 0.4 | 100.0 | both rails, the brace |  |
| dark gunmetal: the bomb cassette and the keel tray, so the split reads from above | 28.4 | 95.7 | the channel |  |
| implant-blue light: the edging line, the ridges' feet, the brace front, the cassette's bore rings, the drive slits | 10.4 | 100.0 | the blue line |  |
| no warm light, no rust, no canopy glass; the slits stay dark | 0.4 | 100.0 | factions.md Never; Ryan R254; the HF1D family |  |

## Major masses

| Mass | Station % | Offset range | Height range | Colour | Note |
|---|---|---|---|---|---|
| Hull: the port rail | 0.5 to 95.7 | 0.17 to 0.52 | -0.07 to 0.08 | pale grey module plate | one armoured rail: a flat inner wall to the channel, a flat deck, the outer flank in three stepped layers, a flat belly; a blunt bevelled bow face, widest in the stern third, the stern corners cut |
| Hull: the starboard rail | 0.5 to 95.7 | -0.52 to -0.17 | -0.07 to 0.08 | pale grey module plate | one armoured rail: a flat inner wall to the channel, a flat deck, the outer flank in three stepped layers, a flat belly; a blunt bevelled bow face, widest in the stern third, the stern corners cut |
| The port rail ridge | 20.4 to 66.8 | 0.22 to 0.31 | 0.06 to 0.09 | pale grey module plate | the low flat-topped ridge along the rail's deck, a sloped front face, running aft into the cross brace |
| The starboard rail ridge | 20.4 to 66.8 | -0.31 to -0.22 | 0.06 to 0.09 | pale grey module plate | the low flat-topped ridge along the rail's deck, a sloped front face, running aft into the cross brace |
| The cross brace | 65.3 to 83.7 | -0.47 to 0.47 | 0.06 to 0.11 | pale grey module plate | the flat armoured bridge across both rails and the channel near the stern: a sloped front face, chamfered top edges; it ties the rails together over the cassette |
| The pilot module | 66.3 to 82.7 | -0.10 to 0.10 | 0.10 to 0.13 | pale grey module plate | the raised block on the brace's centre that holds the pilot link; its sloped front face carries the sensor slit |
| The keel tray | 62.3 to 95.7 | -0.17 to 0.17 | -0.06 to -0.05 | recessed dark field | a flat dark tray seated in both rails' inner walls from the brace aft to the stern: it carries the cassette's breech and closes the frame below the brace |

## INSIDE (R98, R209): what each break reveals

Deck levels (height): .

Bulkhead and frame stations: .

| Space | Station % | Offset range | Height range | Note |
|---|---|---|---|---|
| feed p (magazine) | 30.4 to 43.3 | 0.18 to 0.37 | -0.05 to 0.06 | the cassette's feed and arming cells in the port rail, behind its clamps |
| reactor p (core) | 58.3 to 76.2 | 0.18 to 0.46 | -0.05 to 0.06 | the port drive reactor, white-lit |
| drive p (engroom) | 84.2 to 93.2 | 0.18 to 0.45 | -0.05 to 0.06 | the port drive room and the slit's feed |
| feed s (magazine) | 30.4 to 43.3 | -0.37 to -0.18 | -0.05 to 0.06 | the cassette's feed and arming cells in the starboard rail, behind its clamps |
| reactor s (core) | 58.3 to 76.2 | -0.46 to -0.18 | -0.05 to 0.06 | the starboard drive reactor, white-lit |
| drive s (engroom) | 84.2 to 93.2 | -0.45 to -0.18 | -0.05 to 0.06 | the starboard drive room and the slit's feed |
| pilot (crew) | 69.8 to 81.7 | -0.08 to 0.08 | 0.07 to 0.12 | the pilot's cell in the brace under the pilot module, behind the sensor slit (a linked crew of one, lore 3) |

| Armour zone | Thickness (units) | Note |
|---|---:|---|
| rails | 0.01 | machined plate over both rails |
| cross brace | 0.01 | over the pilot's cell and the cassette's breech |

| Break line | Station % | What it opens |
|---|---|---|
| B-1 | 55.3 (seam wanders 23.9 to 55.9) | the craft parts at its mid module bands, kinked forward of the bomb cassette across the channel (Hegemony: in modules; only for the recipe's records: the game never breaks a craft) |

A craft: the game shows its death as a spark and hides it (godot/fx/fx_death.gd _wing_death); nothing breaks open. These few rooms are here because the build contract needs an inside (tools/blender/build_sheets/contract.py); they cost few triangles.


Modeled interior (issue 1743): 1278 pieces of machinery, ribs, girders and frames inside the rooms, decks and bulkheads (0 left out at the skin); box UVs for the hegemony interior trim maps, one tile per 0.09 units.


## Hard points (the contract of PR 530, tools/blender/kits/shared/hardpoints.py)

| Point | Station % | Offset | Height | Side | Section | Note |
|---|---:|---:|---:|---|---|---|
| hp_core | 75.3 | 0.00 | 0.08 |  |  |  |

## Fit check (RULEBOOK 5.15, R217 to R219)

Clashes left: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 82 objects, 6 parts, 36 close pairs, 39 rays, 0 guns, 0 sensor pairs, 0 turrets swept, 2 cones, 5 apertures, 2 lanes, 0 struts, 0 dress floats, {'vane': {'objects': 2, 'pieces': 2, 'crossings': 0, 'reported': 0}, 'panels': {'objects': 16, 'pieces': 1092, 'crossings': 0, 'reported': 0}} cross kinds. Every clash found on the round 2 layout and how it was fixed: [fit_report.md](fit_report.md); picture: [fit_view.jpg](fit_view.jpg).

## Parts inventory (R218)

Written from the concept before modelling; ticked per blob-sweep cell (present, shaped, detailed) in [inventory.md](inventory.md); the nine cells beside the concept: [cells.jpg](cells.jpg); concept and blockout at the same camera: [side_by_side.jpg](side_by_side.jpg).

## Changed from the picture (R207)

- **Length 1.6 (CLS_LEN Squadron), not the concept's 1.75; the same frame as the fighter.** the game fits every wing craft to one unit length by its x extent (godot/render/squadron_wing.gd _make_craft) and scale.md gives fighter and bomber one length; the bomber reads apart by its split outline and its width, not its length.
- **About 25 percent narrower than the concept: 0.65 of its length wide (1.04 at length 1.6), not 0.86.** Board call (issue 3910): it stays a wing craft beside the 0.41-wide fighter; the narrowing comes out of the rails, and the channel keeps the concept's share of the length (0.21) so the dark split still reads at about 50 px.
- **The cassette is fixed forward: two tubes clamped in the channel, muzzles a quarter back from the bows, the breech under the brace.** data.js bombs T, 2 shots: the craft turns onto its target on a bombing pass (weapon_match FITS bombs: a bomb_tube on a launcher); two tubes, one bomb each, as the concept shows.
- **Four steel-blue clamps hold the cassette, each a band round both tubes with two arms seated in the rails' inner walls; the third sits under the brace, the fourth at the breech.** the concept's segmented clamps; nothing hangs loose (R185), the cassette is visibly held by both rails.
- **A dark keel tray joins the rails' bellies from the brace aft to the stern.** the concept shows no underside; the brace alone leaves the frame open below the stern; dark so the channel still reads dark from above and below the bow stays open.
- **Each rail's bow face carries a dark bomb-aiming slit in a machined frame.** the concept's dark recessed slot in each bow face; the cassette fires where the craft points, so the optics look forward; dark glass like the family's other slits.
- **The raised centre block on the brace is the pilot module, with one dark sensor slit in its sloped front face.** the concept's centre block; no canopy (R254); the family keeps its slits dark.
- **Each rail carries a low flat-topped ridge along its deck into the brace.** the concept's raised plate along each rail's top; it carries power from the reactors forward and gives the deck a second level.
- **Each drive is one rectangular slit split by a guide vane into two cells, in an armoured pod on the rail's stern face.** factions.md: a flat row of rectangular blue-white nozzles; the owner's rule for craft: nozzle clusters inside armoured blocks.
- **Three module bands cross each rail (forward, midships, stern); the craft gives way at the midships bands (B-1), the seam kinked forward of the cassette across the channel so the cassette rides whole with the aft piece (R226).** factions.md: the Hegemony breaks in modules, at the bands; the paint stack keys its module band on every *_bandseam_* joint.
- **No hatches, lamps, thrusters, drone bays or antennas.** below what the battle camera shows on a craft; the drives turn the craft; bold and simple.
- **A small inside: feed cells, reactors and drive rooms in the rails, the pilot's cell in the brace; one seam (B-1).** the game shows a craft's death as a spark and hides it (fx_death.gd _wing_death), so nothing breaks open; the build contract needs an inside and a seam.
- **Its own design file: HB1 no longer builds on HF1D's wedge.** Ryan, Dec 13: the fighter and the old bomber read the same; HF1D is unchanged, the two share only the kit, the stepped edging and the blue line.

## Designed here, not shown in the picture

