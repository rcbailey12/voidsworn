# hegemony_H7: Picket frigate (Meridian Directorate Navy escort), build sheet

Meridian Directorate (hegemony) | class Frigate | version 5 (Picket v3 dart with the Meridian machined skin and intake), 2026-12-05 | blockout: Blender 4.5, Cycles CPU build-sheet proof; `build.py hegemony_H7 <out> render` rebuilds it from this file

Run 5 changes only Picket. The pictures already in this folder show the previous sheet. The new surface uses the Meridian kit approved on H10_23 at `86dfc36f`. The dark service recesses and bright cut edges are geometry. A Picket-only rolled-steel grain changes only the colour within the plate.

**Length 6.5 world units** (data.js h_picket (cls 'Frigate', 'Directorate picket'; the Godot rules table godot/rules/data/tables.json carries it); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5; game folder H7_23 (AI_HULLS hegemony|Frigate)). Frame: +X bow, +Y port, +Z up; station % from the prow tip; offset + port / - starboard; height from the hull datum (the hull centreline is z 0). Counts in this table outrank the pictures.

## Measured off the views

Weapon match (R241): **PASS**, 0 problems. [Full record](weapon_match.json).

| Slot | Weapon | Arc | Shots | Visible mounts (muzzles) |
|---:|---|---|---:|---|
| 0 | laser | F | 2 | bow (2) |
| 1 | flak | T | 3 | dorsal (3) |

| Check | Value |
|---|---|
| model length | 6.504 |
| length side | 6.55 |
| length top | 6.55 |
| length disagreement percent | 0.0 |
| beam top | 2.4 |
| beam bow | 2.45 |
| beam disagreement percent | 0.77 |
| height side | 1.225 |
| height bow | 1.2 |
| height disagreement percent | 0.38 |
| widest at station percent | 48.3 |
| hull beam | 2.3 |
| hull depth | 0.71 |
| L to B hull | 2.83 |
| L to H hull | 9.15 |
| outline iou percent | 93.0 |
| mass outline iou percent | 93.0 |
| PASS | True |

## Feature table (every gun, launcher, engine, dish, claw, chain and major fitting)

| ID | Fitting | Count | Station % | Offset | Height | Points | Game slot | Source | Note |
|---|---|---:|---:|---:|---:|---|---|---|---|
| bow | plasma cannon, twin casemate in the bow face (fixed) | 2 barrels | 4.8 | 0.00 | -0.04 | forward | F laser | picture | the Plasma cannon (laser F, 2 shots): two short bores in a lined recess in the blunt bow face |
| dorsal | picket lasers, triple turret | 3 barrels | 62.5 | 0.00 | 0.46 | forward, +5 elev | T flak | picture | the Picket lasers (flak T, 3 shots over 3 emitters) on the raised dorsal barbette |
| receiver | low swept sensor | 1 | 33.1 | 0.00 | 0.33 | - | - | picture | the one low sensor receiver, ahead of the barbette |
| drive0 | engine, rectangular nozzle 0.50 x 0.49 | 1 | 100.0 | -0.48 | -0.00 | exhaust aft | - | picture | rectangular nozzle pod seated in the stern |
| intake0 | louvre panel 0.3 x 0.5 | 1 | 86.2 | -0.48 | 0.37 | - | - | picture | drive feed louvre |
| transfer0 | square hatch 0.2 | 1 | 49.7 | -1.15 | -0.04 | - | - | picture | boarding door: the waist light breaks round it |
| cooler0_0 | louvre panel 0.2 x 0.3 | 1 | 84.2 | -0.53 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler0_1 | louvre panel 0.2 x 0.3 | 1 | 68.0 | -0.56 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler0_2 | louvre panel 0.2 x 0.3 | 1 | 49.7 | -0.56 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler0_3 | louvre panel 0.2 x 0.3 | 1 | 33.1 | -0.52 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler0_4 | louvre panel 0.2 x 0.3 | 1 | 17.4 | -0.40 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| Q1s | retro thruster, two rectangular nozzles | 1 | 0.5 | -0.40 | -0.04 | - | - | designed | retro thruster on the bow face beside the casemate (lore 3.4; the evasive burn) |
| Q2s | attitude thruster, two rectangular nozzles | 1 | 14.7 | -0.70 | 0.13 | - | - | designed | attitude thruster on the upper facet |
| Q3s | attitude thruster, two rectangular nozzles | 1 | 90.0 | -0.90 | 0.19 | - | - | designed | attitude thruster on the upper facet |
| LW0sf | module latch row (3 clamps) | 1 | 75.2 | -0.42 | 0.38 | - | - | picture | locks two hull modules together across the joint |
| LW0sa | module latch row (3 clamps) | 1 | 78.9 | -0.42 | 0.38 | - | - | picture | locks two hull modules together across the joint |
| LW1sf | module latch row (3 clamps) | 1 | 24.0 | -0.42 | 0.28 | - | - | picture | locks two hull modules together across the joint |
| LW1sa | module latch row (3 clamps) | 1 | 27.7 | -0.42 | 0.30 | - | - | picture | locks two hull modules together across the joint |
| drive1 | engine, rectangular nozzle 0.50 x 0.49 | 1 | 100.0 | 0.48 | -0.00 | exhaust aft | - | picture | rectangular nozzle pod seated in the stern |
| intake1 | louvre panel 0.3 x 0.5 | 1 | 86.2 | 0.48 | 0.37 | - | - | picture | drive feed louvre |
| transfer1 | square hatch 0.2 | 1 | 49.7 | 1.15 | -0.04 | - | - | picture | boarding door: the waist light breaks round it |
| cooler1_0 | louvre panel 0.2 x 0.3 | 1 | 84.2 | 0.53 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler1_1 | louvre panel 0.2 x 0.3 | 1 | 68.0 | 0.56 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler1_2 | louvre panel 0.2 x 0.3 | 1 | 49.7 | 0.56 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler1_3 | louvre panel 0.2 x 0.3 | 1 | 33.1 | 0.52 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| cooler1_4 | louvre panel 0.2 x 0.3 | 1 | 17.4 | 0.40 | -0.34 | - | - | picture | slatted cooler cassette on the belly |
| Q1p | retro thruster, two rectangular nozzles | 1 | 0.5 | 0.40 | -0.04 | - | - | designed | retro thruster on the bow face beside the casemate (lore 3.4; the evasive burn) |
| Q2p | attitude thruster, two rectangular nozzles | 1 | 14.7 | 0.70 | 0.13 | - | - | designed | attitude thruster on the upper facet |
| Q3p | attitude thruster, two rectangular nozzles | 1 | 90.0 | 0.90 | 0.19 | - | - | designed | attitude thruster on the upper facet |
| LW0pf | module latch row (3 clamps) | 1 | 75.2 | 0.42 | 0.38 | - | - | picture | locks two hull modules together across the joint |
| LW0pa | module latch row (3 clamps) | 1 | 78.9 | 0.42 | 0.38 | - | - | picture | locks two hull modules together across the joint |
| LW1pf | module latch row (3 clamps) | 1 | 24.0 | 0.42 | 0.28 | - | - | picture | locks two hull modules together across the joint |
| LW1pa | module latch row (3 clamps) | 1 | 27.7 | 0.42 | 0.30 | - | - | picture | locks two hull modules together across the joint |
| H1 | square hatch 0.3 | 1 | 12.4 | 0.00 | 0.22 | - | - | picture | deck hatch over the cannon room |
| H2 | square hatch 0.3 | 1 | 45.4 | 0.00 | 0.37 | - | - | picture | deck hatch to the control deck |
| H3 | square hatch 0.3 | 1 | 89.2 | 0.00 | 0.34 | - | - | picture | deck hatch to the drive room |

Totals: 2 gun mounts with 5 barrels; 0 launcher tubes; 2 engines; 0 intakes; 0 dishes; 0 claws; 0 chains.
No gun rests facing aft: every gun row above points forward or out to the side (yaw under 90 degrees).

## Colour zones (break stations from the side view; finish from the beauty)

| Zone | From % | To % | Where | Note |
|---|---:|---:|---|---|
| Navy grey and steel-blue trim | 100.0 | 0.1 | outer armour and panel edges |  |
| Implant blue | 94.5 | 0.5 | segmented flank race |  |
| no rust, no warm light, no asymmetry | 100.0 | 0.1 | factions.md Never |  |

## Major masses

| Mass | Station % | Offset range | Height range | Colour | Note |
|---|---|---|---|---|---|
| Hull: the three-module dart | 0.5 to 94.5 | -1.15 to 1.15 | -0.33 to 0.38 | chamfered pressure hull |  |
| Flak barbette plinth | 57.4 to 67.6 | -0.33 to 0.33 | 0.34 to 0.46 | recessed grey | the low faceted barbette the Picket lasers turn on |

## INSIDE (R98, R209): what each break reveals

Deck levels (height): 0 deck -0.14 (78% to 93%); 1 deck -0.14 (26% to 77%); 2 deck -0.14 (6% to 25%).

Bulkhead and frame stations: F1 90.0%, F2 77.1%, F3 60.8%, F4 43.1%, F5 25.9%, F6 11.4%.

| Space | Station % | Offset range | Height range | Note |
|---|---|---|---|---|
| drive-1 (engroom) | 82.2 to 87.7 | -0.66 to -0.46 | -0.13 to 0.07 |  |
| drive light-1 (hemerg) | 82.5 to 87.4 | -0.57 to -0.54 | 0.14 to 0.16 |  |
| drive1 (engroom) | 82.2 to 87.7 | 0.46 to 0.66 | -0.13 to 0.07 |  |
| drive light1 (hemerg) | 82.5 to 87.4 | 0.54 to 0.57 | 0.14 to 0.16 |  |
| reactor-1 (core) | 66.5 to 72.0 | -0.69 to -0.49 | -0.13 to 0.07 |  |
| reactor light-1 (hemerg) | 66.8 to 71.7 | -0.61 to -0.58 | 0.14 to 0.16 |  |
| reactor1 (core) | 66.5 to 72.0 | 0.49 to 0.69 | -0.13 to 0.07 |  |
| reactor light1 (hemerg) | 66.8 to 71.7 | 0.58 to 0.61 | 0.14 to 0.16 |  |
| control-1 (bridge) | 51.1 to 56.6 | -0.70 to -0.50 | -0.13 to 0.07 |  |
| control light-1 (hemerg) | 51.4 to 56.3 | -0.61 to -0.58 | 0.14 to 0.16 |  |
| control1 (bridge) | 51.1 to 56.6 | 0.50 to 0.70 | -0.13 to 0.07 |  |
| control light1 (hemerg) | 51.4 to 56.3 | 0.58 to 0.61 | 0.14 to 0.16 |  |
| sensors-1 (hcorr) | 36.0 to 41.6 | -0.67 to -0.47 | -0.13 to 0.07 |  |
| sensors light-1 (hemerg) | 36.3 to 41.3 | -0.59 to -0.56 | 0.14 to 0.16 |  |
| sensors1 (hcorr) | 36.0 to 41.6 | 0.47 to 0.67 | -0.13 to 0.07 |  |
| sensors light1 (hemerg) | 36.3 to 41.3 | 0.56 to 0.59 | 0.14 to 0.16 |  |
| capacitors-1 (magazine) | 18.4 to 23.9 | -0.56 to -0.36 | -0.13 to 0.07 |  |
| capacitors light-1 (hemerg) | 18.7 to 23.6 | -0.48 to -0.45 | 0.14 to 0.16 |  |
| capacitors1 (magazine) | 18.4 to 23.9 | 0.36 to 0.56 | -0.13 to 0.07 |  |
| capacitors light1 (hemerg) | 18.7 to 23.6 | 0.45 to 0.48 | 0.14 to 0.16 |  |
| feed-1 (hrack) | 8.5 to 14.1 | -0.46 to -0.26 | -0.13 to 0.07 |  |
| feed light-1 (hemerg) | 8.8 to 13.7 | -0.38 to -0.35 | 0.14 to 0.16 |  |
| feed1 (hrack) | 8.5 to 14.1 | 0.26 to 0.46 | -0.13 to 0.07 |  |
| feed light1 (hemerg) | 8.8 to 13.7 | 0.35 to 0.38 | 0.14 to 0.16 |  |

| Armour zone | Thickness (units) | Note |
|---|---:|---|
| belly | 0.04 | Flat sole, chamfered bilges and replaceable cooler cassettes. |

| Break line | Station % | What it opens |
|---|---|---|
| ring0 | 77.1 (seam wanders 76.6 to 77.5) | Navy module joint at an open transverse frame. |
| ring1 | 25.9 (seam wanders 25.4 to 26.3) | Navy module joint at an open transverse frame. |

Insides through the hull, hidden until a piece breaks: feed racks and capacitor banks forward, sensors, control and the reactor midships, the drive racks aft, a deck through each module, open frames, blue emergency strips on the racks. The Navy breaks in modules at its joints (factions.md).


Modeled interior (issue 1743): 379 pieces of machinery, ribs, girders and frames inside the rooms, decks and bulkheads (178 left out at the skin); box UVs for the hegemony interior trim maps, one tile per 0.36 units.


## Hard points (the contract of PR 530, tools/blender/kits/shared/hardpoints.py)

| Point | Station % | Offset | Height | Side | Section | Note |
|---|---:|---:|---:|---|---|---|
| hp_breach_0 | 77.1 | -1.12 | -0.05 | S | eng |  |
| hp_breach_1 | 25.9 | 0.96 | -0.05 | P | prow |  |
| hp_rcs_0 | -0.2 | -0.40 | -0.04 | S |  |  |
| hp_board_0 | 49.7 | -1.15 | -0.04 | S |  |  |
| hp_rcs_1 | -0.2 | 0.40 | -0.04 | P |  |  |
| hp_board_1 | 49.7 | 1.15 | -0.04 | P |  |  |
| hp_core | 69.2 | 0.00 | -0.04 |  |  |  |

## Fit check (RULEBOOK 5.15, R217 to R219)

Clashes left: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 175 objects, 36 parts, 89 close pairs, 219 rays, 2 guns, 12 sensor pairs, 1 turrets swept, 8 cones, 17 apertures, 0 lanes, 0 struts, 0 dress floats, {'panels': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 3}, 'plate': {'objects': 4, 'pieces': 4, 'crossings': 0, 'reported': 3}, 'fin': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 0}, 'vane': {'objects': 2, 'pieces': 6, 'crossings': 0, 'reported': 0}} cross kinds. Every clash found on the round 2 layout and how it was fixed: [fit_report.md](fit_report.md); picture: [fit_view.jpg](fit_view.jpg).

## Parts inventory (R218)

Written from the concept before modelling; ticked per blob-sweep cell (present, shaped, detailed) in [inventory.md](inventory.md); the nine cells beside the concept: [cells.jpg](cells.jpg); concept and blockout at the same camera: [side_by_side.jpg](side_by_side.jpg).

## Changed from the picture (R207)

- **The hull, its plate-line cuts, the nozzle pods, the belly coolers and covers, the light races and the joints are Astra's blind build (hegemony_H7A, PR 1745).** Ryan, Nov 23 2026 (R442): Astra's shape, engines, radiator grills and deep plate-line cutouts are better; R443 adopts the method.
- **The Opus fittings sit on that hull, placed on its structure: bow face plates round the mouth, retro thrusters at the face corners, attitude thrusters on the bevels, latch rows against the joint collars, deck hatches on the centreline and a raised barbette plinth.** Ryan, Nov 23 2026 (R442): he likes the extra plates, bumps, lights and accessories of the Opus build; every part has a job (R221).
- **Flat belly through all three modules.** Ryan, Nov 22 2026: flatten the speedboat keel into a space hull (rule 4.1).
- **The armour skin now carries the seams and counterbores itself, at or below the loft datum.** R540 and R551: three long deck courses taper with the dart, with cuts on the frame register rather than a patchwork of overlaid plates.
- **A blue-lit intake is milled into the bow above the fixed plasma casemate, with dark segment bands inset at the original break joints.** Carry the approved H10_23 family cues at frigate scale with the same kit finish, without changing the outline, cannon, or break paths.
- **Run 6 finish only.** The Picket deck uses the standard Meridian satin coat again. The kit brings out the already milled lips and recesses with its bare steel tone and geometry masks instead of adding a second grain layer. The collar bands, intake, outline, and internal build stay as in run 5.
- **Three visible flak emitters on a low eight-sided plinth.** designs.md: three emitters; the plinth lifts their firing plane over the receiver (R240).
- **No drone doors, window slits or deck louvres over the capacitors: Astra's light races and boarding doors carry the lights and the access.** Ryan, Nov 23 2026: the added Opus fittings read as a different colour and patched on at random; fewer, placed with intent (R442 follow-up).

## Designed here, not shown in the picture

- Stencil marks and the steel-blue trim tone are paint (the Hegemony stack), not modelled.
- Q1s (retro thruster, two rectangular nozzles): retro thruster on the bow face beside the casemate (lore 3.4; the evasive burn).
- Q2s (attitude thruster, two rectangular nozzles): attitude thruster on the upper facet.
- Q3s (attitude thruster, two rectangular nozzles): attitude thruster on the upper facet.
- Q1p (retro thruster, two rectangular nozzles): retro thruster on the bow face beside the casemate (lore 3.4; the evasive burn).
- Q2p (attitude thruster, two rectangular nozzles): attitude thruster on the upper facet.
- Q3p (attitude thruster, two rectangular nozzles): attitude thruster on the upper facet.
