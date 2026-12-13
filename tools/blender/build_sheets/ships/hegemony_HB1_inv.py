# hegemony_HB1 parts inventory (R218): every feature the concept shows, region by region, written BEFORE modelling, plus what the
# designer adds with its job (R221). Read from the HB2-B concept (Neon, issue 3907, Nano Banana 3; Ryan's pick Dec 13 2026 21:14 UTC):
# docs/ship_pipeline/build_sheets/hegemony_HB1/concept_HB2-B.png (one three-quarter view from above and to port of the bow) and its
# true-scale top-down row in hb2_compare_sheet.jpg (same folder). The concept has no underside and no side view. A craft is bold and
# simple: fine greeble reads as a shrunken capital ship, so the list is short and every line has a job.
# Fields: id, job (what the part does on the craft, R221), type (tools/blender/kits/hegemony/parts.py SUBPARTS), what, count,
# cells, reads (the sub-parts that make it read as that thing), src (picture or designed).
KIT = 'hegemony'
INVENTORY = [
    # ---------------- bow (point to 33 percent): the two rail bows, the open channel, the cassette's muzzles ----------------
    dict(id='rails', job='the craft\'s two bodies: each carries a drive, a reactor and the cassette\'s clamps; together they frame the bomb cassette',
         type='hull', what='two armoured rails, split: a flat inner wall to the channel, a flat deck, the outer flank in three stepped layers, a flat '
         'belly; each narrows to a blunt bevelled bow face and widens to the stern third, the stern corners cut', count=2,
         cells=['bow/top', 'bow/side', 'bow/below', 'mid/top', 'mid/side', 'mid/below', 'stern/top', 'stern/side', 'stern/below'],
         reads='the deck chamfer, the three flank layers, the belly chamfer, the bevelled bow face, the open channel between the rails', src='picture'),
    dict(id='rail_panels', job='the rails\' armour: flush machined panels in an even grid (two module sizes)', type='plate',
         what='flush panels over each rail\'s deck, flank layers and inner wall', count=1,
         cells=['bow/top', 'bow/side', 'mid/top', 'mid/side', 'stern/top', 'stern/side'], reads='flush slabs with machined chamfers and seam gaps', src='picture'),
    dict(id='belly_panels', job='the rails\' belly armour', type='plate', what='flush panels over each rail\'s flat belly', count=1,
         cells=['bow/below', 'mid/below', 'stern/below'], reads='flush slabs with machined chamfers and seam gaps', src='designed', note='the concept shows no underside'),
    dict(id='aim_slits', job='the bomb-aiming optics: the cassette fires where the craft points, so each rail looks forward out of its bow face', type='slit',
         what='one dark slit with a machined frame in each rail\'s bow face', count=2, cells=['bow/top', 'bow/side'],
         reads='a machined trim frame round a recessed dark pane', src='picture', note='the concept\'s dark recessed slot in each rail\'s bow face'),
    dict(id='bomb_cassette', job='the bombs (data.js bombs T, 2 shots): the wing\'s only weapon, two tubes fired one each pass', type='bomb_tube',
         what='a long dark modular cassette of two octagonal tubes clamped in the channel between the rails, muzzles a quarter back from the bows',
         count=1, cells=['bow/top', 'mid/top', 'mid/side', 'stern/top'],
         reads='two gunmetal tube sleeves on a spine, proud machined muzzle crowns, steel-blue collars, dark bores with a blue ring deep in each, the '
               'next bomb seated in each bore, a breech block (R221)', src='picture', note='the concept\'s clamped two-tube cassette'),
    # ---------------- midships (33 to 66 percent): the rail ridges, the clamps ----------------
    dict(id='rail_ridges', job='each rail\'s armoured spine: the raised run that carries power from the reactor forward to the clamps and the optics',
         type='spine', what='a low flat-topped ridge along each rail\'s deck, a sloped front face, running aft into the cross brace', count=2,
         cells=['bow/top', 'mid/top', 'mid/side'], reads='the flat top and its chamfers, the sloped front face, the side walls', src='picture',
         note='the concept\'s raised plate along each rail\'s top'),
    dict(id='clamps', job='the clamps that hold the cassette between the rails (nothing hangs loose, R185)', type='band',
         what='steel-blue clamp bands round the cassette, each with a pair of arms seated in the rails\' inner walls', count=4,
         cells=['bow/top', 'mid/top', 'mid/side', 'stern/top'], reads='a raised trim band round the tubes, two arms, their seats in the rail walls',
         src='picture', note='the concept\'s segmented clamps along the cassette'),
    dict(id='edging', job='the stepped plate edging: each rail\'s outer flank armour laid in three stepped layers (the HF1D family\'s edging)',
         type='rail', what='three stepped flank layers along each rail, flush and shallow', count=2, cells=['bow/side', 'mid/side', 'stern/side'],
         reads='the steps between layers, each layer\'s face, the blue line on the upper step', src='picture'),
    dict(id='blue_line', job='the faction\'s running light: the implant-blue line that pulses in time across the fleet (factions.md)', type='band',
         what='implant-blue strips along each rail\'s upper edging step and its ridge\'s outer foot, and two on the cross brace\'s front', count=1,
         cells=['bow/side', 'mid/side', 'mid/top', 'stern/side', 'stern/top'], reads='thin raised light strips', src='picture',
         note='the concept\'s blue strips along the rails and on the brace'),
    dict(id='module_bands', job='the joints between each rail\'s modules, where it gives way (factions.md: in modules)', type='band',
         what='three trim bands round each rail: forward, midships and at the stern', count=1, cells=['bow/top', 'mid/top', 'stern/top', 'mid/side'],
         reads='a raised trim band, its seam', src='designed', note='the concept\'s cross seams in the panel grid'),
    # ---------------- stern (66 to 100 percent): the cross brace, the pilot's module, the drives ----------------
    dict(id='cross_brace', job='the cross brace: the armoured bridge that ties the two rails together over the cassette near the stern', type='tier',
         what='a flat armoured bridge across both rails and the channel, a sloped front face, chamfered top edges', count=1, cells=['stern/top', 'mid/top', 'stern/side'],
         reads='its sloped front face, its flat roof, its ends over the rails', src='picture'),
    dict(id='pilot_module', job='the pilot\'s module: the raised block on the brace\'s centre that holds the pilot link and its sensor slit', type='tier',
         what='a raised block on the brace\'s centre, its sloped front face with one dark sensor slit', count=1, cells=['stern/top', 'mid/top'],
         reads='its sloped front, its roof, the slit in its front face', src='picture', note='the concept\'s raised centre block on the bridge'),
    dict(id='sensor_slit', job='the pilot\'s view out: no canopy (Ryan, R254), a slit in the pilot module\'s front face', type='slit',
         what='one dark sensor slit with a machined frame', count=1, cells=['stern/top', 'mid/top'], reads='a machined trim frame round a recessed pane', src='picture'),
    dict(id='brace_panels', job='the brace\'s armour', type='plate', what='flush panels over the brace\'s roof', count=1, cells=['stern/top'],
         reads='flush slabs with machined chamfers and seam gaps', src='picture'),
    dict(id='cradle', job='the keel tray under the cassette\'s aft half: it carries the breech and closes the rails\' frame below the brace', type='tier',
         what='a flat dark tray between the rails\' bellies from the brace aft to the stern', count=1, cells=['stern/below', 'mid/below'],
         reads='a flat plate seated in both rails\' inner walls', src='designed', note='the concept shows no underside; the brace alone would leave the frame open below'),
    dict(id='drives', job='drive (sp 5): one recessed rectangular nozzle block at the stern of each rail (the owner\'s rule for craft: nozzle clusters inside armoured blocks)',
         type='engine', what='a rectangular slit on each rail\'s stern face, two cells behind an upright guide vane, in an armoured pod', count=2,
         cells=['stern/top', 'stern/side'], reads='a machined lip, the tapering blue lining, the blue-white throat plate, the vane, the pod\'s walls and trim band', src='picture'),
]
STRUCTURE = {'bow/top': 4, 'bow/side': 3, 'mid/top': 5, 'mid/side': 4, 'stern/top': 5, 'stern/side': 4}
STRUCTURE_NOTE = ('HB2-B concept, by eye (one three-quarter view and the compare sheet\'s top-down row): bow, the two rail bows with their dark slots, the '
                  'open channel and the cassette\'s two muzzles; midships, the rails\' decks and ridges, the stepped edging, the clamped cassette; '
                  'stern, the cross brace with its raised centre block, the cassette\'s breech and the two rail nozzles')
LEFT_PLAIN = [
    'The panel grid\'s small seams and stencils: the Hegemony paint stack draws the fine seams; the sheet models the panels.',
    'Hatches, thrusters and lamps: below what the battle camera shows on a craft (about 30 to 90 px long), and the drives turn it; not built.',
    'The concept\'s dark machinery strip along each rail\'s lower flank: the stepped edging carries it as a recessed layer; the paint stack '
    'darkens it, no separate greeble.',
]
INV_NOTES = {}
