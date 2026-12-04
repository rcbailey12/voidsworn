# voidsworn_V18 | Hearth-class carrier | V18_51-G armoured cowl

Sunward Crusade (`voidsworn`), Carrier, rules hull `reliquary`. Written sheet v1, Dec 1 2026.

**Approved pick.** Ryan picked the [V18_51-D Gate-leaning hull](../../../shots/issue-2483-codex/V18_51_hearth_round2_pick_sheet.jpg) at 13:03 UTC (R507) and the [V18_51-G armoured cowl](../../../shots/issue-2483-codex/V18_51_hearth_round3_pick_sheet.jpg) at 14:38 UTC (R510), Dec 1. Keep the short shield nose, broad shoulders, two open flank bays on one flight-deck level, and one aft fin stack under armoured cheeks.

**Route per part.** Use the [Sunward parts kit](../../../../tools/blender/kits/voidsworn/parts.py) first. Hand-build the faceted hull, bay frames and floors, cowl cheeks and interior around kit fittings. No generated parts.

**Inside.** The [INSIDE](#inside) layout runs through the shield bow, the two flight galleries and the stern machinery. Give each bay its own framed floor and inner pressure wall.

**Paint stack.** [Sunward V2](../../../../tools/blender/kits/voidsworn/stack.py), `bake: stack`, in the [replaceable paint stage](#paint). Keep the value layout out of the geometry.

**Budget.** Class length 16.5 world units, 2048 export band, lossless normal and ORM. Report triangles by hull, parts, inside and LOD, plus intact and broken surface and draw-call counts. Measure the scene gate on the RTX 5080. No counts or timing claimed before geometry exists.

## Scale and massing

[HullTable](../../../../godot/render/hull_table.gd) fits the 16.5-unit model to 18.13 drawn units, or 1.05 hexes flat to flat (R491). Do not bake the display shrink into the model. Use the Blender sheet frame, +X bow, +Y port, +Z up. Station is percent of length aft from the prow, offsets and heights are world units, and ± means matched port and starboard. Bearings are from the bow.

These are written layout dimensions, not measurements from a render. The next build pass makes same-scale true side, top, underside and bow-on views from one blockout, with a 5-unit bar. Keep the engine lips in side view and show the bells from aft. The feature counts below outrank the concept.

| Station % | Half-beam | Upper hull Z | Lower hull Z | Shape |
|---:|---:|---:|---:|---|
| 0 | 0.50 | 0.24 | -0.20 | Short, clipped shield bow, not a gun notch |
| 8 | 1.31 | 0.58 | -0.43 | Mitered cheeks, deck edge starts 0.50 units aft of tip |
| 26 | 2.75 | 0.92 | -0.84 | Flare into the bay shoulder |
| 35 | 3.03 | 1.03 | -1.04 | Front bay portal frame |
| 65 | 3.22 | 1.09 | -1.13 | Widest hull, 6.44 beam at the rear bay shoulders |
| 72 | 2.87 | 1.04 | -1.06 | Shoulder turns into the drive block |
| 86 | 2.25 | 0.95 | -0.96 | Aft cowl and stern tapers |
| 94 | 1.83 | 0.82 | -0.81 | Bell collar face. Bells carry the outline to station 100 |

## Feature table

Weapon slots, shot counts and `hangar: 2` are from [tables.json](../../../../godot/rules/data/tables.json). The two dorsal weapon types are separate. Keep the four low mounts inboard of the bay roofs and ahead of the cowl. Use the kit's working traverse and child muzzles, and check clearance against the actual cowl, fittings and launch lanes.

| ID | Fitting | Count | Station % | Offset | Height | Points | Slot (shots) | Route | Seat and detail |
|---|---|---:|---|---|---|---|---|---|---|
| DT | Dorsal Sear turret | 2 | 29 | ±0.88 | 0.99 | Forward at rest, all round by rules | 0 `turret T` (2) | kit | Two low faceted domes with one focusing barrel each, a flush bolted ring and dark emitter bore. Seats keyed into the forward deck frame. |
| FL | Spark flak twin mounts | 2 | 51 | ±1.28 | 1.08 | Forward at rest, all round by rules | 1 `flak T` (3) | kit | Two shallow ring seats on the mid-deck shoulders. Two muzzles per pivot, not another Sear turret. Clear the dark bay lips and radiator cheeks. |
| BP | Port hangar mouth and flight deck | 1 | 50 (mouth spans 35 to 65) | +3.14 at mouth | -0.48 floor to +0.62 header | Port with slight forward lead | - | hand-built | Armoured frame, separate sill, sloped header, set-back liner, straight deck and guide lights. |
| BS | Starboard hangar mouth and flight deck | 1 | 50 (mouth spans 35 to 65) | -3.14 at mouth | -0.48 floor to +0.62 header | Starboard with slight forward lead | - | hand-built | Mirror BP at the same deck height. Keep 50% station clear for the launch point and its craft corridor. |
| RAD | Slatted radiator fin stack | 1 | 78 | 0.00 | 1.04 at root | Upright | - | kit | One linked core and dark ribs, `glow='slats'`. Top at 1.91, roughly 70% of the unscaled family tower height above its root. Ember reads between ribs at 34 degrees and from above. |
| COWL | Armoured cowl cheeks | 2 | 72 to 85 | ±0.54 at cheek seats | 1.06 to 1.78 | Along spine | - | hand-built | Pair on one keyed radiator cradle. Chamfer top edges away from the visible core. Leave an open slot, not two banks or a flush cap. Land braces between cheek lugs and the cradle. |
| ENG | Deep armoured drive bells | 3 | 100 at exit | 0.00, ±1.16 | -0.13 | Aft | - | kit | Centre exit diameter 1.20, outer 1.02. Outer collars seat on the aft block. Keep rings, dark lips and deep ember throats. |
| CMD | Flight control slit clusters | 2 | 22 | ±0.383 | 0.993 | Outboard | - | kit | One larger ember pane per side of the low command block, behind a dark reveal and worked-iron frame. |
| RCS | Braking thrusters | 2 | 18 | ±1.84 | -0.32 | Forward | - | kit | Recessed into lower forward shoulders. Seat on keyed collars, outside the bay launch lanes. |
| BOARD | Armoured boarding hatches | 2 | 76 | ±2.68 | -0.05 | Outboard | - | kit | Recessed in the aft flank past the rear sill. Keep the opening separate from the flight bays. |
| HAT | Service hatches | 6 | 23, 42, 88 | ±1.03, ±0.68, ±0.70 | On deck | Up | - | kit | Three per side on plate lands, clear of turret rings. Stud rims and stencil ticks match Vigil. |
| VENT | Unlit heat louvre banks | 4 | 74, 84 | ±1.41 | On deck facet | Outward and up | - | kit | Paired ventilation for bay recovery and drive cooling, with dark recess and windowsill-scale iron framing. |
| LAMP | Hooded deck fittings, four with frost lenses | 14, 4 lit | Lit at 34 and 66 | Mirrored deck edge | On facet | Outboard | - | kit | Larger frost lenses mark the ends of the bay. The other fittings are unlit inspection detail. |
| GUIDE | Recessed bay guide fittings, four lit endpoints | 10, 4 lit | Lit at 38 and 62 | ±2.70 on sill | -0.46 | Into the bay | - | kit | Only the two larger lane endpoints on each side glow ember. The other guides and the bay interior stay dark. |

## Major masses

| Mass | Station % | Route | Shape and dressing |
|---|---|---|---|
| Shield nose and pressure hull | 0 to 94 | hand-built | Short faceted shield wedge opens into broad shoulders. Closed pressure spine runs between the two bays, with a flat worked belly under the landing decks. |
| Port and starboard bay structures | 35 to 65 | hand-built | Each portal has stepped plating, stud rows, replaceable sill and header courses, side frames and seat flanges. Load paths run into the same transverse support frames as the deck. |
| Aft cowl foundation and drive block | 71 to 94 | hand-built | Low removable saddle for the radiator on the aft spine. Key the pair of cheeks into it. Leave three unobstructed aft bell seats. |
| Riveted strakes and tapered rib buttresses | 4 to 94 | kit | R540 `forged_plates` uses long riveted strakes and tapered rib buttresses. Follow the bay frames, cowl and underside around their folds, with no raised square-panel grid. |

## INSIDE

Build host frames and a full dark liner behind the outer plate, spanning the bow stores and flight control (8 to 25%), central pressure spine and flight galleries (29 to 69%), and the reactor and three drive trains (73 to 94%). Put the two clear launch decks at Z -0.48, a tram and fuel lines behind the inner bay walls, and a service deck and tied frames below. Add crew passages, stores and magazines for the dorsal weapons, separate from the flight floors. Show walls, racks and heat pipes on break faces without letting coloured interior surfaces bleed through either intact bay.

Use Interior Kit V2 ribbed decks, arch frames, collared pipes and machinery on the Sunward interior trim. Start with 0.16-unit main skin and 0.26-unit bay armour. Put full frames at both bay jambs and tied intermediate frames behind the liners, with no supports standing in the launch path.

| Break line | Station % | What parts separate and what they expose |
|---|---|---|
| B1 | 26 (offset around forward bay buttresses) | Bow with stores, flight control, steps and frames. Midships begins at the turret deck, leaving the ring mounts on one side of the joint. |
| B2 | 69 (keyed behind the aft bay jambs) | The midships flight galleries retain their frames and clear floors. The stern carries crew access, service deck and its own engine frames. Do not sever a bay, a dorsal mount or its pivot. |
| B3 | 30 to 67 (along) | The upper galleries and their armoured lintels peel lengthwise along the carrier's side-belt ledge. Flight floors remain below, with severed ribs and guide ducts. Route around weapon trays and above the mouth openings. |
| B4 | 71 to 86 (along) | The G cowl and its fin stack peel off together above the reactor sleeves. Tear the liner, cross-frames and heat headers at the same joint. Leave all bell mounts and the thrust deck below. |

Six `hp_breach` at paired stations 21, 56 and 83%, on the bare flank belt. Put the mid pair below the sill on solid armour, never in the opening. Register two `hp_bay` at the genuine mouths, one per hangar, with outward paths about 10 degrees toward the bow from the beam and no sill or gun sweep in the lane. Register `hp_core`, three `hp_eng` on the bell axes and two each of `hp_rcs` and `hp_board` at the actual openings. Use the [hard point contract](../../HARDPOINTS.md) for both dorsal weapon pivot groups and their child muzzles.

## Paint

Keep all paint choices in stage 5. Use dark `siron` main plates, `siron2` recessed fields, worked `sworn` bands, collars and cowl fasteners, and dark liner in the bays. Ember belongs in the cowl gap, deep throats, command windows and sparse guide points. Frost stencil the hull code and mark hatches under the V2 6% frost cap. Bake geometry curvature, AO and wear masks, then apply the stack trim sheet and decals, never the concept image. No rust or blue light. Relief and battle lighting carry the contrast (R540, R545). Review against Vigil at cameras 170 and 26 and close up without a hull-specific lift.

## Fit and review

Seat each bay brace and strut between actual frame metal and its matching pressure wall, deck edge or cowl flange. Never end a tie or pipe in open bay space. Keep each plate, bolt, header, sill, lamp, slat and guide point in a real chain of contact to the hull. Reserve bare seats and clear mouths before plating. Do not cross layer faces or count one connected fastener as proof that a whole batch is seated. Run STRUT, DRESS and CROSS on the build, plus weapon match, turret clearance and bay exit tests. At blockout review, show the two same-level dark rooms, the cowl gap from above, the lower hull and every break face.

## Changed from the picture

- Add the rules' dorsal Sear turrets and separate Spark flak. No Bastion casemates and no bow lance.
- Give the G cowl its own structural seats and keep a single visible central heat gap. Keep D's shoulders and paired open mouths.
- Fit strakes and ribs to the bay faces, line both mouths with seated frames and light only their endpoints. Leave room to see dark bay depth.

## Blender build adjustments

The [Blender design](../../../../tools/blender/build_sheets/ships/voidsworn_V18.py) keeps the D hull and G cowl. The flight floors, back walls and headers are faces of the pressure hull, with separate armoured lips and jambs. The larger guide endpoints sit just above the sloped sill. The command windows are one larger opening per side, and deck louvres are unlit. The radiator keeps its height but has wider, thin chamfered iron fins with visible gaps, a caged orange crown and a bolted root frame. The cheek braces are structural ties into the cradle.

The forward turret rings rose by 0.037 units after the fit check found a barrel sweeping into the plating. The outer bell axes moved to offsets ±1.26 to separate the rolled lips and clear the exhausts. The braking nozzles point forward and out from the lower bevel. Both boarding hatches sit on keyed flanges. The bay launch origins sit just above the outer sills instead of in the middle of the opening. The breach pairs are staggered around each written station to keep their side profiles apart. The midship pair is below the bay sill.

The [build manifest](manifest.json) records the fitting routes and break pieces. The [run 9 export manifest](export_manifest.json) lists the checked GLB and texture hashes. The [destruction record](V18_51_destruct_v2.json) lists five segments, four joints, eight joint faces and seven rooms. Stage 7 checked each of the three glow points against its actual bell opening. Installation in Ryan's game is not part of this job.

Run 9 measured 78,584 intact triangles in the Stage 7 GLB including the labelled skin, fittings and rooms. The studio LODs 0 through 3 had 73,780 / 57,576 / 27,371 / 9,342 triangles before the export adds the damage labels. The headless breakup check counted 20 intact surfaces and 36 broken surfaces across three pieces, with zero split machines or protruding rooms. Those are surface draw submissions before culling and shadow passes. The detail check measured 1.94 degrees of normal relief against the 1.44-degree floor.
