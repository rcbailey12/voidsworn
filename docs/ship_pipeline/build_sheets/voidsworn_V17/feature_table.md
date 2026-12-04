# voidsworn_V17 | Bastion-class battleship | V17_37-B Hammer

Sunward Crusade (`voidsworn`), Battleship, rules hull `cathedral`. Written sheet v1, Dec 1 2026.

**Approved pick.** Ryan picked [Hammer, V17_37-B](../../../shots/issue-2483-codex/V17_37_V18_51_sunward_pick_sheet.jpg) on Dec 1 at 02:06 UTC. Keep the split blade nose, notched gun shoulders, aft fin row and heavy stern. The picture sets the shape, not the weapons.

**Route per part.** Use the [Sunward parts kit](../../../../tools/blender/kits/voidsworn/parts.py) first. Hand-build the faceted pressure hull, the keyed armour belts and the interior around the kit parts. No generated parts.

**Inside.** The [INSIDE](#inside) layout runs from the bow lance well through both manual gun galleries to the drive rooms. Breaks follow the galleries and the spire root.

**Paint stack.** [Sunward V2](../../../../tools/blender/kits/voidsworn/stack.py), `bake: stack`, in the [replaceable paint stage](#paint). Nothing in the geometry depends on the paint values.

**Budget.** Class length 21.0 world units, 4096 export band, lossless normal and ORM. Report triangles by hull, parts, inside and LOD, and report intact and broken surface and draw-call counts from the export. Measure the scene gate on the RTX 5080. No counts or timing claimed before geometry exists.

## Scale and massing

[HullTable](../../../../godot/render/hull_table.gd) fits the 21.0-unit model to 20.0 drawn units, or 1.15 hexes flat to flat (R491). Do not bake the display shrink into the model. Use the Blender sheet frame, +X bow, +Y port, +Z up. Station is percent of length aft from the prow, offsets and heights are world units, and ± means matched port and starboard. Bearings are from the bow.

These are written layout dimensions, not measurements from a render. The next build pass makes the same-scale true side, top, underside and bow-on views from one blockout, with a 5-unit bar. Keep the engine lips in side view and show the bells from aft. The feature counts below outrank the concept.

| Station % | Half-beam | Upper hull Z | Lower hull Z | Shape |
|---:|---:|---:|---:|---|
| 0 | 0.38 | 0.20 | -0.20 | Paired blade tips, dark lance throat between |
| 10 | 0.87 | 0.48 | -0.42 | Prow cheeks, deck edge starts 0.84 units aft of tips |
| 26 | 1.68 | 0.86 | -0.80 | Flared forward armour |
| 32.5 | 2.625 | 0.964 | -0.941 | Bow chamfer meets the straight gallery face |
| 38 | 2.68 | 1.05 | -1.05 | Forward gallery shoulder |
| 56 | 2.86 | 1.10 | -1.15 | Same gallery face, sweeping aft |
| 66.5 | 3.15 | 1.12 | -1.20 | Widest outer armour, 6.30 hull beam |
| 83 | 2.52 | 0.97 | -1.08 | Drive cowl shoulder |
| 94 | 2.05 | 0.82 | -0.88 | Bell collar face. Bells carry the outline to station 100 |

## Feature table

Weapon slots and shot counts are from [tables.json](../../../../godot/rules/data/tables.json), in zero-based order. The ten fixed broadside guns stay at ±90 degrees, with 0.76-unit barrels visible beyond their collars. Both turning flak mounts park level at zero bearing, parallel to the ship's axis.

| ID | Fitting | Count | Station % | Offset | Height | Points | Slot (shots) | Route | Seat and detail |
|---|---|---:|---|---|---|---|---|---|---|
| BP | Heavy sear flank battery, port | 5 | 35, 42, 49, 56, 63 | +2.605, +2.675, +2.745, +2.815, +2.885 | 0.10 | Port | 0 `hbattery P` (5) | kit | One fixed barrel per round casemate. Each square surround keys 0.045 units into the same flat gallery face. |
| BS | Heavy sear flank battery, starboard | 5 | 35, 42, 49, 56, 63 | -2.605, -2.675, -2.745, -2.815, -2.885 | 0.10 | Starboard | 1 `hbattery S` (5) | kit | Mirror BP, including its collar depth, cooling rings, fasteners and dark bore behind the lit throat. |
| LA | Oath lance | 1 | 8 | 0.00 | -0.02 | Forward | 2 `lance F` (1) | kit | One fixed spinal emitter recessed between the two cheeks. No long nose barrel. |
| FL | Spark flak twin mounts | 2 | 47 | ±1.35 | 1.12 | Forward at rest, all round by rules | 3 `flak T` (3) | kit | Low ring seats on the high shoulder crowns ahead of the fin row. Two muzzles per pivot. Keep both clear of the ridge and each other when traversing. |
| RAD | Slatted radiator spires | 5 | 69.5, 73, 77, 81, 85 | 0.00 | 1.15 at roots | Upright | - | kit | One forged cradle seated entirely aft of B2. Blade, raked, twin, stepped and blade profiles. Heights above root 0.80, 1.00, 1.20, 1.00, 0.80. Dark fins with ember visible between ribs, `glow='slats'`. |
| ENG | Deep armoured drive bells | 3 | 100 at exit | 0.00, ±1.42 | -0.10 | Aft | - | kit | Centre exit diameter 1.45, outer 1.24. Key each collar into the drive block. Nozzle lips and throats are visible. |
| CMD | Command slit clusters | 2 | 32 | ±0.445 | 1.10 | Outboard | - | kit | One larger ember pane behind a dark reveal and worked-iron frame on each side of the low spine blister. |
| VENT | Unlit heat louvre banks | 6 | 73, 80, 87 | ±1.55 | 0.90 | Outward and up | - | kit | Three per side over the reactor and drives. Recess ends into the support collar, not the fins. |
| RCS | Braking thrusters | 2 | 20 | ±1.13 | -0.36 | Forward | - | kit | Sunward nozzles set into the lower cheeks. Keep the throats deep and align to the hull axes. |
| BOARD | Armoured boarding hatches | 2 | 82 | ±2.47 | 0.04 | Outboard | - | kit | Recessed collars behind the gun galleries and clear of the drive bells. |
| HAT | Service hatches | 6 | 18, 41, 86 | ±0.62, ±0.78, ±0.83 | 0.59, 1.03, 0.89 | Up | - | kit | Three per side, set into their plate lands, with studs and readable stencil ticks. |
| LAMP | Hooded deck fittings, four with frost lenses | 18, 4 lit | Lit at 33 and 81 | Mirrored deck edge | On facet | Outboard | - | kit | Larger frost lenses mark the fore gallery and aft deck. The other fittings are unlit inspection detail. |

## Major masses

| Mass | Station % | Route | Shape and dressing |
|---|---|---|---|
| Split blade and pressure hull | 0 to 94 | hand-built | Faceted closed liner, sloped cheeks around the lance slot, no naval stem or keel. Carry the deck line through the shoulder notch. |
| Port and starboard gallery belts | 29.5 to 66 | hand-built | Recessed wall and deep upper and lower lips. A forged bow chamfer leads into the flat face at 32.5%, ahead of the first square surround. |
| Low spine and radiator cradle | 13 to 66 (spine), 68 to 87 (cradle) | hand-built | Armour the centreline trunk, taper at command, then key the aft cradle into the cross-frames. No bridge tower. |
| Drive block and belly armour | 70 to 94 (drive), 22 to 90 (belly) | hand-built | Three stepped engine seats. Layer the underside into two plate heights with recessed service panels and visible frame toes. |
| Riveted strakes and tapered rib buttresses | 4 to 94 | kit | R540 `forged_plates` uses long riveted strakes and tapered rib buttresses. Break the strakes at loft stations and around mounts. No raised square-panel grid. |

## INSIDE

Make a closed layered shell with a dark inner liner, real decks and keyed frames. The forward deck serves the lance and stores (8 to 27%). The upper deck carries command and fire control (30 to 66%). A lower gun deck joins both galleries but leaves a spine passage, magazine partitions, heat pipes and crew stations between the guns. Aft (70 to 94%), put the radiator feed headers above the reactor and drive couplings. Close each severed end with a torn frame, cut deck ends, machinery and short service runs. Show no room colours through intact openings.

Use Interior Kit V2 ribbed decks, arch frames, collared pipes and machinery on the Sunward interior trim. Start with 0.18-unit main skin and 0.32-unit gallery belts. Place frame pairs immediately inboard of the two transverse joints, plus intermediate frames behind the gun-bearing walls and around the drive collars.

| Break line | Station % | What parts separate and what they expose |
|---|---|---|
| B1 | 28 (steps around the lance buttress) | Bow piece and front of the gun compartment. Bow retains lance, charge racks and stores. Slip the buttress joint between the cap and gun-deck frame. |
| B2 | 67 (curved aft gallery bulkhead) | Midships piece and stern piece. The gallery ends expose deck frames and magazine transfer racks. The stern retains its own service deck, reactor and three bell saddles. No gun or bay crosses the break. |
| B3 | 31 to 65 (along) | Upper gun roof splits from lower gallery structure where the armour lips meet the deck. Leave each casemate entire on the lower piece. Cut frames, lining, piping and the short companionways at the same wandering joint. |
| B4 | 67.5 to 87 (along) | Spire row and its cradle snap off together. The upper piece retains the radiator manifolds and bracing, the lower piece the reactor and drive deck. The peel ends before the drive collars and does not cross B2. |

Three paired breach stations at 21, 51 and 88% on exposed iron along the broadside belt, one port and one starboard in each region. Move along the same bare belt to clear mounts if needed. Register six `hp_breach`, `hp_core` at mass centre, three `hp_eng` on bell axes, two `hp_rcs` and two `hp_board` at the actual openings. No bays for `cathedral`. Read muzzle slot indices from the rules in the build. Both flak pivots and their child muzzles follow the [hard point contract](../../HARDPOINTS.md).

## Paint

Keep all paint choices in stage 5. Use dark `siron` main plates, `siron2` for recessed galleries and stepped fields, worked `sworn` on bands, collars and bolts, dark liner at real openings, ember for the lance bore, spire crowns and cores, command windows and deep engine throats. Frost markings and the hull code stencil stay below the V2 6% frost cap. Use geometry-baked curvature, AO and wear masks, the stack trim sheet and decals. No projection, rust or blue light. Relief and battle lighting carry the contrast (R540, R545). Review against Vigil at cameras 170 and 26 and in close view without a hull-specific lift.

## Fit and review

Seat every brace at both ends on actual metal. Land the gallery web ends on the belt and the inner frames, cradle braces from socket to seated base plate, and drive ties from ring lugs to the block. Keep every plate, stud, lamp, louvre and collar linked back to the pressure hull through real overlaps or a seated contact chain. Lay out keep-outs before plating around gun rings, the lance, hatches and the radiator cradle. Run the fit check on each part and each connected mesh piece, including STRUT, DRESS and CROSS. Run weapon match before rendering, and show both gallery openings, the split bow and all the break faces at blockout review.

## Changed from the picture

- Lose the two large dorsal gun turrets. The heavy weapons are fixed in ten side ports on the notched shoulders. Keep only the smaller dorsal flak mounts called for by the rules.
- Turn the split bow opening into the one recessed Oath lance. Keep the tips visually separate and clear of the emitter.
- Give the spires thin chamfered fins, worked iron frames and recessed orange crowns, not tall bare glowing towers. Carry the Sunward strakes and fasteners down both flanks and across the underside.
- Extend both gallery faces and their armour lips into the bow with a ribbed, riveted chamfer. The forward pair sits on the same face as the rest of each row, with all ten stations, heights, headings and slots unchanged.

## Blender build adjustments

The [Blender design](../../../../tools/blender/build_sheets/ships/voidsworn_V17.py) keeps the weapon and main fitting counts. The tips still lead the outline, but the lance mouth sits at about station 5.5 and Z 0.39. This clears the blade edges across the forward firing arc. Its tapered collar seats in the pressure nose, which starts at station 9.12. The command windows are one larger opening per side, and deck louvres are unlit. The first service hatches moved to station 20 and nearer the centreline to clear the blade armour. Thin chamfered fins extend beyond the dark spire posts, with visible gaps and a caged orange heat crown on a bolted root frame.

The outer bell axes moved to offsets ±1.53 so the thick rolled lips do not touch or block adjacent exhaust cones. Both braking nozzles point forward and out from the lower bevel. The boarding hatches sit on keyed flank flanges. B3 is at Z 0.67 to keep every fixed gun whole, and the cradle braces are structural ties that can shear along B4. The breach points are staggered on bare armour around the three written stations. The midship pair moved to the lower bevel to clear the gun collars.

The [build manifest](manifest.json) records the fitting routes and break pieces. The [run 10 export manifest](export_manifest.json) lists the checked GLB and texture hashes. The [destruction record](V17_37_destruct_v2.json) lists five segments, four joints, eight joint faces and seven rooms. Stage 7 checked each of the three glow points against its actual bell opening. Installation in Ryan's game is not part of this job.

Run 10 measured 108,096 intact triangles in the Stage 7 GLB including the labelled skin, fittings and rooms. The studio LODs 0 through 3 had 102,810 / 85,530 / 41,775 / 13,302 triangles before the export adds the damage labels. The headless breakup check counted 15 intact surfaces and 28 broken surfaces across three pieces, with zero split machines or protruding rooms. Those are surface draw submissions before culling and shadow passes. The detail check measured 2.19 degrees of normal relief against the 1.44-degree floor.
