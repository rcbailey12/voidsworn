# hegemony_H8: Cordon destroyer (Meridian Directorate Navy escort), build sheet

Meridian Directorate (hegemony) | class Destroyer | version 2 (35 percent anvil with the approved Meridian surface (R540)), 2026-12-05 | blockout: Blender 4.5, Cycles CPU build-sheet proof; `build.py hegemony_H8 <out> render` rebuilds it from this file

**Length 9.5 world units** (data.js h_interdictor (cls 'Destroyer', 'Cordon destroyer'; the Godot rules table godot/rules/data/tables.json carries it); length from godot/render/hull_table.gd CLS_LEN['Destroyer'] = 9.5; game folder H8_23 (AI_HULLS hegemony|Destroyer)). Frame: +X bow, +Y port, +Z up; station % from the prow tip; offset + port / - starboard; height from the hull datum (the hull centreline is z 0). Counts in this table outrank the pictures.

## Measured off the views

Weapon match (R241): **PASS**, 0 problems. [Full record](weapon_match.json).

| Slot | Weapon | Arc | Shots | Visible mounts (muzzles) |
|---:|---|---|---:|---|
| 0 | ion | F | 1 | I1 (1) |
| 1 | turbo | T | 2 | T1 (2) |

| Check | Value |
|---|---|
| model length | 9.5 |
| length side | 9.55 |
| length top | 9.55 |
| length disagreement percent | 0.0 |
| beam top | 3.4 |
| beam bow | 3.4 |
| beam disagreement percent | 0.0 |
| height side | 2.075 |
| height bow | 2.075 |
| height disagreement percent | 0.0 |
| widest at station percent | 11.5 |
| hull beam | 3.2 |
| hull depth | 1.45 |
| L to B hull | 2.97 |
| L to H hull | 6.55 |
| prow overhang | 0.07 |
| outline iou percent | 85.0 |
| mass outline iou percent | 85.0 |
| PASS | True |

## Feature table (every gun, launcher, engine, dish, claw, chain and major fitting)

| ID | Fitting | Count | Station % | Offset | Height | Points | Game slot | Source | Note |
|---|---|---:|---:|---:|---:|---|---|---|---|
| I1 | ion cannon, stepped accelerator and blue emitter (fixed) | 1 barrel | 10.7 | 0.00 | -0.05 | forward | F ion | designed | R287, R289: broad blue emitter lens at the back, nested capacitor rings, inner glow and a framed muzzle lip, all inside the bow face |
| T1 | plasma lance, twin turret | 2 barrels | 23.9 | 0.00 | 0.84 | forward | T turbo | picture | the Plasma lance (turbo T, 2 shots over 2 barrels, one each volley): one low turret on the centreline, on the ion block's aft deck over the step |
| A1 | sensor fin, 0.24 tall, 0.9 long | 1 | 46.0 | 0.00 | 0.40 | - | - | picture | the one low sensor fin, on the aft body below the lance's firing plane (designs.md: aft of the step so it clears the arc; R240) |
| E1 | engine, rectangular nozzle 0.68 x 0.56 | 1 | 100.0 | 0.45 | -0.10 | exhaust aft | - | picture | port nozzle pod: a rectangular nozzle, blue-white throat, on the transom |
| E2 | engine, rectangular nozzle 0.68 x 0.56 | 1 | 100.0 | -0.45 | -0.10 | exhaust aft | - | picture | starboard nozzle pod: a rectangular nozzle, blue-white throat, on the transom |
| Q1p0 | retro thruster, two rectangular nozzles | 1 | 0.7 | 0.88 | 0.42 | - | - | designed | retro thruster on the bow face corner (lore 3.4: backing off is cheap) |
| Q1p1 | retro thruster, two rectangular nozzles | 1 | 0.7 | 0.88 | -0.42 | - | - | designed | retro thruster on the bow face corner (lore 3.4: backing off is cheap) |
| Q2p | attitude thruster, two rectangular nozzles | 1 | 16.0 | 1.50 | 0.42 | - | - | designed | bow attitude thruster on the upper facet |
| Q3p | attitude thruster, two rectangular nozzles | 1 | 88.1 | 0.89 | 0.20 | - | - | designed | stern attitude thruster on the upper facet |
| D1p | flush drone doors 0.55 x 0.2 | 1 | 82.3 | 0.91 | 0.21 | - | - | picture | the faction's small drone bay: flush armoured doors on the aft body's upper facet (designs.md); no hangar in the rules, so no craft fly |
| W1p | vision slit 0.3 x 0.06 | 1 | 13.4 | 1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W2p | vision slit 0.3 x 0.06 | 1 | 17.6 | 1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W3p | vision slit 0.3 x 0.06 | 1 | 27.6 | 1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W4p | vision slit 0.3 x 0.06 | 1 | 32.3 | 1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| V1p | louvre panel 0.2 x 0.4 | 1 | 14.1 | 0.87 | 0.75 | - | - | picture | heat louvre over the ion capacitors |
| V2p | louvre panel 0.2 x 0.4 | 1 | 29.0 | 0.99 | 0.75 | - | - | picture | heat louvre over the reactor |
| V3p | louvre panel 0.2 x 0.5 | 1 | 59.0 | 0.42 | 0.40 | - | - | picture | heat louvre over the crew decks |
| V4p | louvre panel 0.2 x 0.5 | 1 | 85.0 | 0.42 | 0.40 | - | - | picture | heat louvre over the engine room |
| LApf | module latch row (3 clamps) | 1 | 66.8 | 0.45 | 0.43 | - | - | picture | locks two aft body modules together across the band |
| LApa | module latch row (3 clamps) | 1 | 73.2 | 0.45 | 0.43 | - | - | picture | locks two aft body modules together across the band |
| H50p | square hatch 0.4 | 1 | 32.9 | 1.54 | -0.45 | - | - | picture | flank hatch on the lower facet: stores to the lower deck |
| H51p | square hatch 0.4 | 1 | 87.6 | 0.92 | -0.37 | - | - | picture | flank hatch on the lower facet: stores to the lower deck |
| Q1s0 | retro thruster, two rectangular nozzles | 1 | 0.7 | -0.88 | 0.42 | - | - | designed | retro thruster on the bow face corner (lore 3.4: backing off is cheap) |
| Q1s1 | retro thruster, two rectangular nozzles | 1 | 0.7 | -0.88 | -0.42 | - | - | designed | retro thruster on the bow face corner (lore 3.4: backing off is cheap) |
| Q2s | attitude thruster, two rectangular nozzles | 1 | 16.0 | -1.50 | 0.42 | - | - | designed | bow attitude thruster on the upper facet |
| Q3s | attitude thruster, two rectangular nozzles | 1 | 88.1 | -0.89 | 0.20 | - | - | designed | stern attitude thruster on the upper facet |
| D1s | flush drone doors 0.55 x 0.2 | 1 | 82.3 | -0.91 | 0.21 | - | - | picture | the faction's small drone bay: flush armoured doors on the aft body's upper facet (designs.md); no hangar in the rules, so no craft fly |
| W1s | vision slit 0.3 x 0.06 | 1 | 13.4 | -1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W2s | vision slit 0.3 x 0.06 | 1 | 17.6 | -1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W3s | vision slit 0.3 x 0.06 | 1 | 27.6 | -1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| W4s | vision slit 0.3 x 0.06 | 1 | 32.3 | -1.61 | -0.07 | - | - | picture | blue-white window of the block's crew decks, between the blue lines |
| V1s | louvre panel 0.2 x 0.4 | 1 | 14.1 | -0.87 | 0.75 | - | - | picture | heat louvre over the ion capacitors |
| V2s | louvre panel 0.2 x 0.4 | 1 | 29.0 | -0.99 | 0.75 | - | - | picture | heat louvre over the reactor |
| V3s | louvre panel 0.2 x 0.5 | 1 | 59.0 | -0.42 | 0.40 | - | - | picture | heat louvre over the crew decks |
| V4s | louvre panel 0.2 x 0.5 | 1 | 85.0 | -0.42 | 0.40 | - | - | picture | heat louvre over the engine room |
| LAsf | module latch row (3 clamps) | 1 | 66.8 | -0.45 | 0.43 | - | - | picture | locks two aft body modules together across the band |
| LAsa | module latch row (3 clamps) | 1 | 73.2 | -0.45 | 0.43 | - | - | picture | locks two aft body modules together across the band |
| H50s | square hatch 0.4 | 1 | 32.9 | -1.54 | -0.45 | - | - | picture | flank hatch on the lower facet: stores to the lower deck |
| H51s | square hatch 0.4 | 1 | 87.6 | -0.92 | -0.37 | - | - | picture | flank hatch on the lower facet: stores to the lower deck |
| H1 | square hatch 0.3 | 1 | 12.7 | 0.00 | 0.75 | - | - | picture | deck hatch over the ion capacitor room |
| H2 | square hatch 0.3 | 1 | 82.3 | 0.00 | 0.40 | - | - | picture | deck hatch to the aft crew decks |
| H3 | square hatch 0.3 | 1 | 90.2 | 0.00 | 0.40 | - | - | picture | deck hatch to the engine room |
| H4 | square hatch 0.5 | 1 | 29.7 | 0.00 | -0.76 | - | - | picture | belly hatch on the armour step: the reactor's service hatch |
| H6 | square hatch 0.4 | 1 | 66.5 | 0.00 | -0.62 | - | - | picture | aft belly hatch: stores |

Totals: 2 gun mounts with 3 barrels; 0 launcher tubes; 2 engines; 0 intakes; 0 dishes; 0 claws; 0 chains.
No gun rests facing aft: every gun row above points forward or out to the side (yaw under 90 degrees).

## Colour zones (break stations from the side view; finish from the beauty)

| Zone | From % | To % | Where | Note |
|---|---:|---:|---|---|
| pale grey module plate, steel-blue trim (paint stage) | 0.7 | 95.8 | whole hull |  |
| implant-blue light strips (the blue line), blue-white nozzles and windows | 0.7 | 95.8 | the flank bands, the stern |  |
| no rust, no warm light, no asymmetry | 0.7 | 95.8 | factions.md Never |  |

## Major masses

| Mass | Station % | Offset range | Height range | Colour | Note |
|---|---|---|---|---|---|
| Hull: the ion block | 10.7 to 35.0 | -1.60 to 1.60 | -0.70 to 0.75 | pale grey module plate | the deep forward block: slab sides at the full beam, a flat deck, chamfered deck edges, upper facets, the tall flank band in two tiers, lower facets, a flat belly; its aft face is the step |
| Hull: the aft body | 35.0 to 95.8 | -0.95 to 0.95 | -0.62 to 0.40 | pale grey module plate | one narrower hull, sides parallel to a flat transom, the same faceted section with one flank band |
| Bow face round the ion trench | 0.7 to 10.7 | -1.58 to 1.58 | -0.70 to 0.75 | pale grey module plate | the blunt bow face (never a ship's stem): the block's facets run to it, the trench recessed in its middle |
| Lance terrace | 18.4 to 29.4 | -0.52 to 0.52 | 0.73 to 0.84 | pale grey machined plate |  |
| Belly armour step | 6.5 to 34.2 | -0.95 to 0.95 | -0.76 to -0.67 | recessed grey | a second armour layer under the ion block (a worked belly, R185 (5)) |

## INSIDE (R98, R209): what each break reveals

Deck levels (height): main deck 0.12 (12% to 20%); main deck 0.12 (23% to 34%); main deck -0.10 (38% to 68%); engine deck -0.10 (72% to 93%).

Bulkhead and frame stations: F1 16.0%, F2 25.0%, F3 33.4%, F4a 40.7%, F4b 63.4%, F5 87.6%.

| Space | Station % | Offset range | Height range | Note |
|---|---|---|---|---|
| ion capacitors (machinery) | 11.8 to 20.2 | -0.90 to 0.90 | -0.50 to 0.06 | the ion cannon's capacitor banks and field drivers behind the trench |
| fwd corridor (hcorr) | 11.8 to 20.2 | -1.23 to 1.23 | 0.18 to 0.50 | white corridors of the forward crew deck |
| command (bridge) | 23.4 to 27.1 | -0.90 to 0.90 | 0.18 to 0.52 | the command deck: the Registry link room |
| lance room (magazine) | 27.3 to 33.7 | -0.75 to 0.75 | 0.18 to 0.50 | the lance capacitor room |
| reactor (core) | 23.9 to 33.6 | -0.70 to 0.70 | -0.49 to 0.06 | the reactor (hp_core) feeds the trench and lance |
| rack 0 p (hrack) | 23.9 to 28.0 | 0.78 to 1.31 | -0.42 to 0.04 | paired equipment racks beside the reactor |
| rack 0 s (hrack) | 23.9 to 28.0 | -1.31 to -0.78 | -0.42 to 0.04 | paired equipment racks beside the reactor |
| rack 1 p (hrack) | 29.0 to 33.1 | 0.78 to 1.31 | -0.42 to 0.04 | paired equipment racks beside the reactor |
| rack 1 s (hrack) | 29.0 to 33.1 | -1.31 to -0.78 | -0.42 to 0.04 | paired equipment racks beside the reactor |
| emerg mid (hemerg) | 23.4 to 33.9 | -0.08 to 0.08 | 0.50 to 0.53 | the blue emergency light strip along the corridor ceiling |
| aft crew (hcorr) | 37.8 to 68.4 | -0.61 to 0.61 | -0.05 to 0.20 | crew decks and corridors in the aft body, white, numbered |
| aft stores (machinery) | 37.8 to 68.4 | -0.65 to 0.65 | -0.42 to -0.15 | coolant and fuel plant under the crew deck |
| engine room (engroom) | 71.6 to 93.2 | -0.61 to 0.61 | -0.42 to 0.20 | the engine room: the feeds to the two nozzle pods |

| Armour zone | Thickness (units) | Note |
|---|---:|---|
| deck and facets | 0.12 | machined plate in modules, flush panels over it |
| bow face | 0.30 | the blunt bow round the trench, the thickest plate |
| step face | 0.20 | the block's aft face |
| belly and armour step | 0.15 |  |

| Break line | Station % | What it opens |
|---|---|---|
| B-1 | 35.0 (seam wanders 34.4 to 35.8) | the ion block tears from the aft body at the step, the trench, the reactor and the lance with it |
| B-2 | 70.0 (seam wanders 69.3 to 70.8) | the stern module falls away at the second bulkhead ring, the nozzles and the engine room with it |

Full interiors throughout the hull (R215), hidden until a piece breaks: the ion capacitors, white corridors with blue emergency light, the command deck, the lance room, the reactor and racks of identical equipment, the aft crew decks, the engine room. The Hegemony breaks in modules at the bulkhead rings (factions.md).


Modeled interior (issue 1743): 590 pieces of machinery, ribs, girders and frames inside the rooms, decks and bulkheads (19 left out at the skin); box UVs for the hegemony interior trim maps, one tile per 0.52 units.


## Hard points (the contract of PR 530, tools/blender/kits/shared/hardpoints.py)

| Point | Station % | Offset | Height | Side | Section | Note |
|---|---:|---:|---:|---|---|---|
| hp_core | 29.1 | 0.00 | -0.25 |  |  |  |
| hp_breach_0 | 21.8 | 1.67 | 0.08 | port | prow | on a module joint |
| hp_breach_1 | 36.3 | -1.02 | 0.08 | stbd | mid | on a module joint |
| hp_breach_2 | 70.0 | 1.02 | 0.08 | port | eng | on a module joint |
| hp_rcs_0 | -0.5 | 0.88 | 0.42 | port |  |  |
| hp_board_0 | 63.4 | 1.01 | 0.00 | port |  |  |
| hp_rcs_1 | -0.5 | -0.88 | 0.42 | stbd |  |  |
| hp_board_1 | 63.4 | -1.01 | 0.00 | stbd |  |  |

## Fit check (RULEBOOK 5.15, R217 to R219)

Clashes left: CLASH 0, MOUNT 0, STRUT 0, DRESS 0, CROSS 0, ARC 0, SENSOR 0, SWEEP 0, EXHAUST 0, EXIT 0, LANE 0. Tested: 223 objects, 44 parts, 252 close pairs, 255 rays, 2 guns, 12 sensor pairs, 1 turrets swept, 10 cones, 27 apertures, 1 lanes, 0 struts, 0 dress floats, {'plate': {'objects': 6, 'pieces': 6, 'crossings': 0, 'reported': 0}, 'fin': {'objects': 1, 'pieces': 1, 'crossings': 0, 'reported': 0}, 'vane': {'objects': 2, 'pieces': 6, 'crossings': 0, 'reported': 0}, 'panels': {'objects': 17, 'pieces': 1247, 'crossings': 0, 'reported': 0}} cross kinds. Every clash found on the round 2 layout and how it was fixed: [fit_report.md](fit_report.md); picture: [fit_view.jpg](fit_view.jpg).

## Parts inventory (R218)

Written from the concept before modelling; ticked per blob-sweep cell (present, shaped, detailed) in [inventory.md](inventory.md); the nine cells beside the concept: [cells.jpg](cells.jpg); concept and blockout at the same camera: [side_by_side.jpg](side_by_side.jpg).

## Changed from the picture (R207)

- **The same transverse station steps both beam and deck at 35 percent from the bow. The aft break is at 70 percent..** Use the approved anvil feature table over the salvaged draft and picture proportions..
- **The transom sits inside the 9.5 length, which includes both nozzles and the retro fittings..** The assembled ship and its two orthographic views share the Godot destroyer class length..
- **One centreline turret stays above and ahead of the step, with one low sensor aft of it..** The high deck keeps the turret clear of the step and the fin out of its firing plane (R240)..
- **The close-up reference supplies recessed service patterns and blue-grey trim, not its split tail or extra guns..** Use concept_round5_2026_11/hegemony_H8_sheet.jpg for the finish, and the approved anvil table for the masses and weapon count..
- **The ion trench is the Dominion's accelerator at 1.1 by 0.6: three stepped capacitor rings, a broad blue lens block at the back, an inner glow and a muzzle lip, its roof opened within the bow module.** designs.md: three stepped capacitor rings, a blue lens, an inset lip; R287 and R289: the same accelerator on every Navy trench, the roof window so the lens reads at the whole-ship camera.
- **Two nozzle pods on the transom; the top view's third and fourth pods and the side view's ventral fin are not built.** designs.md: two pods govern, the extra pods and the ventral fin are picture slips; rule 4.1: no keel fin.
- **The block's tall flank band carries two blue lines with the crew deck windows between them (the concept's two rows); the aft body carries one.** the side view and the beauty draw two rows on the block; factions.md: a line of blue light.
- **Flush drone doors on the aft body's upper facets, one a side, are kept with no craft: the rules give the Cordon no hangar.** designs.md: flush flank doors only, the faction's small drone bays; nothing launches from them in the game.
- **Four retro thrusters on the bow face corners (the concept's four small blocks), attitude thrusters on the facets, louvres, hatches, module latch rows and a belly armour step added.** a ship in space needs thrusters and access (lore 3.4); every part has a job (R221); a worked belly (R185 (5)).
- **Run the shared H10_23 machined cell register over the real facets on the bow, deck, flanks and worked belly..** R540 and approved 86dfc36f: flush lips, cut slots and hardware seats, ending at bands and fittings. The step carries the forward break..
- **Smaller replaceable plates use the same bare steel-blue finish as the joint collars..** The real plate register gets a readable value step without painted edges or a new palette..
- **Full armour cells carry wider recessed service slots with dark milled floors and return walls..** Bring the anvil's small access features into view without turning any of the flush plates into bumps..

## Designed here, not shown in the picture

- Stencil marks and the steel-blue trim tone are paint (the Hegemony stack), not modelled.
- I1 (ion cannon, stepped accelerator and blue emitter (fixed)): R287, R289: broad blue emitter lens at the back, nested capacitor rings, inner glow and a framed muzzle lip, all inside the bow face.
- Q1p0 (retro thruster, two rectangular nozzles): retro thruster on the bow face corner (lore 3.4: backing off is cheap).
- Q1p1 (retro thruster, two rectangular nozzles): retro thruster on the bow face corner (lore 3.4: backing off is cheap).
- Q2p (attitude thruster, two rectangular nozzles): bow attitude thruster on the upper facet.
- Q3p (attitude thruster, two rectangular nozzles): stern attitude thruster on the upper facet.
- Q1s0 (retro thruster, two rectangular nozzles): retro thruster on the bow face corner (lore 3.4: backing off is cheap).
- Q1s1 (retro thruster, two rectangular nozzles): retro thruster on the bow face corner (lore 3.4: backing off is cheap).
- Q2s (attitude thruster, two rectangular nozzles): bow attitude thruster on the upper facet.
- Q3s (attitude thruster, two rectangular nozzles): stern attitude thruster on the upper facet.
