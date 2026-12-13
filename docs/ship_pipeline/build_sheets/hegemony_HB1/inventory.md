# hegemony_HB1 parts inventory (R218)

Written from the concept before modelling, region by region (bow, midships, stern; top, side, below). Each line names the
kit part type (tools/blender/kits/hegemony/parts.py), how many, the blob-sweep cells it shows in, and the sub-parts that
make it read as that thing, and its job: what it does on the ship (R221: a part with no job is cut). Source:
`tools/blender/build_sheets/ships/hegemony_HB1_inv.py`.

| ID | Job | Type | What | Count | Cells | Reads as (sub-parts) | Source |
|---|---|---|---|---:|---|---|---|
| rails | the craft's two bodies: each carries a drive, a reactor and the cassette's clamps; together they frame the bomb cassette | hull | two armoured rails, split: a flat inner wall to the channel, a flat deck, the outer flank in three stepped layers, a flat belly; each narrows to a blunt bevelled bow face and widens to the stern third, the stern corners cut | 2 | bow/top, bow/side, bow/below, mid/top, mid/side, mid/below, stern/top, stern/side, stern/below | the deck chamfer, the three flank layers, the belly chamfer, the bevelled bow face, the open channel between the rails | picture |
| rail_panels | the rails' armour: flush machined panels in an even grid (two module sizes) | plate | flush panels over each rail's deck, flank layers and inner wall | 1 | bow/top, bow/side, mid/top, mid/side, stern/top, stern/side | flush slabs with machined chamfers and seam gaps | picture |
| belly_panels | the rails' belly armour | plate | flush panels over each rail's flat belly (the concept shows no underside) | 1 | bow/below, mid/below, stern/below | flush slabs with machined chamfers and seam gaps | designed |
| aim_slits | the bomb-aiming optics: the cassette fires where the craft points, so each rail looks forward out of its bow face | slit | one dark slit with a machined frame in each rail's bow face (the concept's dark recessed slot in each rail's bow face) | 2 | bow/top, bow/side | a machined trim frame round a recessed dark pane | picture |
| bomb_cassette | the bombs (data.js bombs T, 2 shots): the wing's only weapon, two tubes fired one each pass | bomb_tube | a long dark modular cassette of two octagonal tubes clamped in the channel between the rails, muzzles a quarter back from the bows (the concept's clamped two-tube cassette) | 1 | bow/top, mid/top, mid/side, stern/top | two gunmetal tube sleeves on a spine, proud machined muzzle crowns, steel-blue collars, dark bores with a blue ring deep in each, the next bomb seated in each bore, a breech block (R221) | picture |
| rail_ridges | each rail's armoured spine: the raised run that carries power from the reactor forward to the clamps and the optics | spine | a low flat-topped ridge along each rail's deck, a sloped front face, running aft into the cross brace (the concept's raised plate along each rail's top) | 2 | bow/top, mid/top, mid/side | the flat top and its chamfers, the sloped front face, the side walls | picture |
| clamps | the clamps that hold the cassette between the rails (nothing hangs loose, R185) | band | steel-blue clamp bands round the cassette, each with a pair of arms seated in the rails' inner walls (the concept's segmented clamps along the cassette) | 4 | bow/top, mid/top, mid/side, stern/top | a raised trim band round the tubes, two arms, their seats in the rail walls | picture |
| edging | the stepped plate edging: each rail's outer flank armour laid in three stepped layers (the HF1D family's edging) | rail | three stepped flank layers along each rail, flush and shallow | 2 | bow/side, mid/side, stern/side | the steps between layers, each layer's face, the blue line on the upper step | picture |
| blue_line | the faction's running light: the implant-blue line that pulses in time across the fleet (factions.md) | band | implant-blue strips along each rail's upper edging step and its ridge's outer foot, and two on the cross brace's front (the concept's blue strips along the rails and on the brace) | 1 | bow/side, mid/side, mid/top, stern/side, stern/top | thin raised light strips | picture |
| module_bands | the joints between each rail's modules, where it gives way (factions.md: in modules) | band | three trim bands round each rail: forward, midships and at the stern (the concept's cross seams in the panel grid) | 1 | bow/top, mid/top, stern/top, mid/side | a raised trim band, its seam | designed |
| cross_brace | the cross brace: the armoured bridge that ties the two rails together over the cassette near the stern | tier | a flat armoured bridge across both rails and the channel, a sloped front face, chamfered top edges | 1 | stern/top, mid/top, stern/side | its sloped front face, its flat roof, its ends over the rails | picture |
| pilot_module | the pilot's module: the raised block on the brace's centre that holds the pilot link and its sensor slit | tier | a raised block on the brace's centre, its sloped front face with one dark sensor slit (the concept's raised centre block on the bridge) | 1 | stern/top, mid/top | its sloped front, its roof, the slit in its front face | picture |
| sensor_slit | the pilot's view out: no canopy (Ryan, R254), a slit in the pilot module's front face | slit | one dark sensor slit with a machined frame | 1 | stern/top, mid/top | a machined trim frame round a recessed pane | picture |
| brace_panels | the brace's armour | plate | flush panels over the brace's roof | 1 | stern/top | flush slabs with machined chamfers and seam gaps | picture |
| cradle | the keel tray under the cassette's aft half: it carries the breech and closes the rails' frame below the brace | tier | a flat dark tray between the rails' bellies from the brace aft to the stern (the concept shows no underside; the brace alone would leave the frame open below) | 1 | stern/below, mid/below | a flat plate seated in both rails' inner walls | designed |
| drives | drive (sp 5): one recessed rectangular nozzle block at the stern of each rail (the owner's rule for craft: nozzle clusters inside armoured blocks) | engine | a rectangular slit on each rail's stern face, two cells behind an upright guide vane, in an armoured pod | 2 | stern/top, stern/side | a machined lip, the tapering blue lining, the blue-white throat plate, the vane, the pod's walls and trim band | picture |

Kit sub-parts per type (what DETAILED checks):

- band: band, seam, strip
- bomb_tube: housing, frame, collar, bore, ring, back, warhead
- engine: housing, lip, lining, throat, vane, band
- hull: facet, step, chamfer
- plate: panel, seam, module
- rail: facet, step, strip
- slit: frame, glass
- spine: (hull shaping, checked by eye on the side-by-side)
- tier: face, roof, opening

Left as surface, and why:

- The panel grid's small seams and stencils: the Hegemony paint stack draws the fine seams; the sheet models the panels.
- Hatches, thrusters and lamps: below what the battle camera shows on a craft (about 30 to 90 px long), and the drives turn it; not built.
- The concept's dark machinery strip along each rail's lower flank: the stepped edging carries it as a recessed layer; the paint stack darkens it, no separate greeble.

## Every built part has a job (R221)

Built kit parts: 31; parts whose inventory id names no line with a job: 0.

## Per cell: present, shaped, detailed (from the model, hegemony_HB1_model.json)

Y = yes, n = no. Counts are parts built with this inventory id against the count the concept shows.

### bow/top

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| aim_slits | one dark slit with a machined frame in each rail's bow face | 2 / 2 | Y | Y | Y |
| bomb_cassette | a long dark modular cassette of two octagonal tubes clamped in the cha | 1 / 1 | Y | Y | Y |
| rail_ridges | a low flat-topped ridge along each rail's deck, a sloped front face, r | 2 / 2 | Y | Y | Y |
| clamps | steel-blue clamp bands round the cassette, each with a pair of arms se | 4 / 4 | Y | Y | Y |
| module_bands | three trim bands round each rail: forward, midships and at the stern | 1 / 1 | Y | Y | Y |

### bow/side

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| aim_slits | one dark slit with a machined frame in each rail's bow face | 2 / 2 | Y | Y | Y |
| edging | three stepped flank layers along each rail, flush and shallow | 2 / 2 | Y | Y | Y |
| blue_line | implant-blue strips along each rail's upper edging step and its ridge' | 1 / 1 | Y | Y | Y |

### bow/below

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| belly_panels | flush panels over each rail's flat belly | 2 / 1 | Y | Y | Y |

### mid/top

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| bomb_cassette | a long dark modular cassette of two octagonal tubes clamped in the cha | 1 / 1 | Y | Y | Y |
| rail_ridges | a low flat-topped ridge along each rail's deck, a sloped front face, r | 2 / 2 | Y | Y | Y |
| clamps | steel-blue clamp bands round the cassette, each with a pair of arms se | 4 / 4 | Y | Y | Y |
| blue_line | implant-blue strips along each rail's upper edging step and its ridge' | 1 / 1 | Y | Y | Y |
| module_bands | three trim bands round each rail: forward, midships and at the stern | 1 / 1 | Y | Y | Y |
| cross_brace | a flat armoured bridge across both rails and the channel, a sloped fro | 1 / 1 | Y | Y | Y |
| pilot_module | a raised block on the brace's centre, its sloped front face with one d | 1 / 1 | Y | Y | Y |
| sensor_slit | one dark sensor slit with a machined frame | 1 / 1 | Y | Y | Y |

### mid/side

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| bomb_cassette | a long dark modular cassette of two octagonal tubes clamped in the cha | 1 / 1 | Y | Y | Y |
| rail_ridges | a low flat-topped ridge along each rail's deck, a sloped front face, r | 2 / 2 | Y | Y | Y |
| clamps | steel-blue clamp bands round the cassette, each with a pair of arms se | 4 / 4 | Y | Y | Y |
| edging | three stepped flank layers along each rail, flush and shallow | 2 / 2 | Y | Y | Y |
| blue_line | implant-blue strips along each rail's upper edging step and its ridge' | 1 / 1 | Y | Y | Y |
| module_bands | three trim bands round each rail: forward, midships and at the stern | 1 / 1 | Y | Y | Y |

### mid/below

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| belly_panels | flush panels over each rail's flat belly | 2 / 1 | Y | Y | Y |
| cradle | a flat dark tray between the rails' bellies from the brace aft to the  | 1 / 1 | Y | Y | Y |

### stern/top

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| bomb_cassette | a long dark modular cassette of two octagonal tubes clamped in the cha | 1 / 1 | Y | Y | Y |
| clamps | steel-blue clamp bands round the cassette, each with a pair of arms se | 4 / 4 | Y | Y | Y |
| blue_line | implant-blue strips along each rail's upper edging step and its ridge' | 1 / 1 | Y | Y | Y |
| module_bands | three trim bands round each rail: forward, midships and at the stern | 1 / 1 | Y | Y | Y |
| cross_brace | a flat armoured bridge across both rails and the channel, a sloped fro | 1 / 1 | Y | Y | Y |
| pilot_module | a raised block on the brace's centre, its sloped front face with one d | 1 / 1 | Y | Y | Y |
| sensor_slit | one dark sensor slit with a machined frame | 1 / 1 | Y | Y | Y |
| brace_panels | flush panels over the brace's roof | 2 / 1 | Y | Y | Y |
| drives | a rectangular slit on each rail's stern face, two cells behind an upri | 2 / 2 | Y | Y | Y |

### stern/side

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| rail_panels | flush panels over each rail's deck, flank layers and inner wall | 6 / 1 | Y | Y | Y |
| edging | three stepped flank layers along each rail, flush and shallow | 2 / 2 | Y | Y | Y |
| blue_line | implant-blue strips along each rail's upper edging step and its ridge' | 1 / 1 | Y | Y | Y |
| cross_brace | a flat armoured bridge across both rails and the channel, a sloped fro | 1 / 1 | Y | Y | Y |
| drives | a rectangular slit on each rail's stern face, two cells behind an upri | 2 / 2 | Y | Y | Y |

### stern/below

| ID | What | Built / listed | Present | Shaped | Detailed |
|---|---|---|---|---|---|
| rails | two armoured rails, split: a flat inner wall to the channel, a flat de | 2 / 2 | Y | Y | Y |
| belly_panels | flush panels over each rail's flat belly | 2 / 1 | Y | Y | Y |
| cradle | a flat dark tray between the rails' bellies from the brace aft to the  | 1 / 1 | Y | Y | Y |


## Structure per cell: distinct masses (blocks, tiers, belts), concept against build

Concept counts read off the concept sheet by eye (HB2-B concept, by eye (one three-quarter view and the compare sheet's top-down row): bow, the two rail bows with their dark slots, the open channel and the cassette's two muzzles; midships, the rails' decks and ridges, the stepped edging, the clamped cassette; stern, the cross brace with its raised centre block, the cassette's breech and the two rail nozzles); build counts are the model's registered masses whose station range overlaps the third (below: masses reaching within 0.8 of the belly).

| Cell | Concept | Build | Build masses |
|---|---:|---:|---|
| bow/top | 4 | 4 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge |
| bow/side | 3 | 2 | Hull: the port rail; The port rail ridge |
| bow/below | no view | 4 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge |
| mid/top | 5 | 7 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge; The cross brace; The pilot module; The keel tray |
| mid/side | 4 | 5 | Hull: the port rail; The port rail ridge; The cross brace; The pilot module; The keel tray |
| mid/below | no view | 7 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge; The cross brace; The pilot module; The keel tray |
| stern/top | 5 | 7 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge; The cross brace; The pilot module; The keel tray |
| stern/side | 4 | 5 | Hull: the port rail; The port rail ridge; The cross brace; The pilot module; The keel tray |
| stern/below | no view | 7 | Hull: the port rail; Hull: the starboard rail; The port rail ridge; The starboard rail ridge; The cross brace; The pilot module; The keel tray |

## Proportions: length to beam and length to height, concept against build (the Board on round 3)

Measured the same way on both: the concept sheet's top and side views and the blockout's top and side renders, bow left. Envelope: the whole outline. Hull: length over the median beam or height across the middle 60 percent of the length (dishes, guns and antennas sticking out at a few stations do not count).

| | Envelope L:B | Envelope L:H | Hull L:B | Hull L:H |
|---|---:|---:|---:|---:|
| concept | 1.66 | 1.66 | 2.01 | 2.01 |
| build | 1.54 | 7.97 | 1.67 | 10.34 |

Lines not present, shaped and detailed without a reason: 0.
