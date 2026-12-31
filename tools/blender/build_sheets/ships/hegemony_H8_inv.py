# hegemony_H8 parts inventory (R218) for the approved Wave 4B hybrid: every feature the ship shows, region by region, each with
# its job (R221). The ship keeps the approved anvil of docs/ship_pipeline/build_sheets/hegemony_H8/concept_*.jpg.
# Fields: id, job, type (tools/blender/kits/hegemony/parts.py SUBPARTS), what, count, cells, reads, src (picture or designed).
KIT = 'hegemony'
ALL_TOP = ['bow/top', 'mid/top', 'stern/top']
ALL_SIDE = ['bow/side', 'mid/side', 'stern/side']
INVENTORY = [
    # ---------------- the hull masses ----------------
    dict(id='ion_block', job='the deep forward block: it carries the ion cannon, its capacitors, the command deck and the lance turret', type='hull',
         what='slab sides at the full beam, a flat deck, chamfered edges and an open service channel along each flank', count=1,
         cells=['bow/top', 'bow/side', 'mid/top', 'mid/side'], reads='facets and chamfers round a vertical band (R244)', src='picture'),
    dict(id='bow_face', job='the blunt armoured bow round the ion bay', type='hull', what='two hammerhead cheeks, a brow, a sill and a framed muzzle', count=1,
         cells=['bow/top', 'bow/side'], reads='the facets of the block run to an upright face', src='picture'),
    dict(id='step', job='the hard step between the ion block and the drive hull', type='hull', what='the aft face of the block, framed and ribbed', count=1,
         cells=['mid/top', 'mid/side'], reads='a flat transverse face with chamfered edges', src='picture'),
    dict(id='aft_body', job='crew decks, plant rooms and the drives', type='hull', what='one narrower hull with an open plant gallery on each flank', count=1,
         cells=['mid/top', 'mid/side', 'stern/top', 'stern/side'], reads='facets round a gallery with working plant in it', src='picture'),
    dict(id='bridge', job='the command post, with a clear view over the lance', type='hull', what='a stepped bridge with a sloped face and five bands of windows', count=1,
         cells=['mid/top', 'mid/side'], reads='two clean steps, a brow and framed glass', src='designed'),
    dict(id='module_bands', job='the rings between hull modules: the hull gives way here, and the breach points sit on them', type='band',
         what='armoured rings on the block and on the drive hull', count=1, cells=ALL_TOP + ALL_SIDE, reads='a proud ring between two lower steps', src='picture'),
    dict(id='blue_line', job='the implant-blue running lights (factions.md)', type='band', what='blue strips in lamp frames along the channels and galleries', count=1,
         cells=ALL_SIDE, reads='a framed strip that glows', src='picture'),
    dict(id='reactive_armour', job='armour that spends itself on the first hit, where shots land most', type='plate',
         what='capped blocks in grooved pockets on the shoulders, bilges, flanks and bow cheeks', count=1, cells=ALL_SIDE + ['bow/top'],
         reads='each block stands in its own groove, held by lugs and keys', src='designed'),
    dict(id='deck_panels', job='deck armour in two module sizes', type='plate', what='flush deck plates with fine leaves', count=1, cells=ALL_TOP,
         reads='machined plates with open seams', src='picture'),
    dict(id='flank_panels', job='side armour on the facets', type='plate', what='flush plates on the upper and lower facets', count=1, cells=ALL_SIDE,
         reads='machined plates with open seams', src='picture'),
    dict(id='belly_panels', job='belly armour', type='plate', what='flush plates, a keel beam and service hatches', count=1, cells=['bow/side', 'mid/side'],
         reads='machined plates with open seams', src='designed'),
    # ---------------- weapons (godot/rules/data/tables.json h_interdictor: ion F, turbo T, torp F) ----------------
    dict(id='ion_trench', job='the ion cannon (ion F, 1 shot): strips shields head on', type='ion_trench', what='four finned coils round one emitter tube in an open bay', count=1,
         cells=['bow/top', 'bow/side'], reads='coils, crowns, fins, coolant lines, rails and a lit lens in the breech', src='picture'),
    dict(id='lance', job='the plasma lance (turbo T, 2 shots): one low turret on the centreline', type='gun', what='one low twin turret on a geared race', count=1,
         cells=['mid/top'], reads='a race inside its deck pad, a faceted house, cheeks, a bustle, a mantlet and two coil barrels', src='picture'),
    dict(id='torpedo_tubes', job='the module torpedo (torp F, 1 shot)', type='bow_launcher', what='one tube in each bow cheek, fired as one launcher', count=1,
         cells=['bow/side'], reads='an open bore, a collar and four locks', src='designed'),
    dict(id='pulse_emitter', job='the ion pulse, the ship\'s ability (ionpulse)', type='capbank', what='a ring emitter in a deck well behind the bridge', count=1,
         cells=['mid/top'], reads='two coil rings, eight cells and a lit ring', src='designed'),
    # ---------------- sensing, the drives ----------------
    dict(id='sensor_fin', job='the ship\'s sensors, aft of the step so they clear the lance\'s fire', type='antenna', what='a low swept fin on the bridge', count=1,
         cells=['mid/top', 'mid/side'], reads='a trunk, a blade and two sensor panels', src='picture'),
    dict(id='engines', job='the main drives: two rectangular blue-white nozzles in one flat row', type='engine', what='two shuttered drives in armoured shrouds', count=2,
         cells=['stern/top', 'stern/side'], reads='a thick shroud, a lit throat, five shutters on two posts', src='picture'),
    dict(id='thrusters', job='four retro quads on the bow corners, four attitude quads on the facets', type='thruster', what='four round nozzles on an armoured pad', count=8,
         cells=['bow/side', 'stern/side'], reads='a bolted pad, four open nozzles, two brows', src='picture'),
    # ---------------- fittings ----------------
    dict(id='galleries', job='open plant: coolant runs, tanks, valves and capacitor banks a crew can reach', type='fitting', what='two channels in the block, two galleries in the drive hull',
         count=4, cells=ALL_SIDE, reads='pipes, tanks, cabinets and valves between ribs', src='designed'),
    dict(id='boarding_doors', job='the two boarding points', type='hatch', what='a framed door on each flank', count=2, cells=['mid/side'],
         reads='a frame, a lid, hinges and a dog', src='designed'),
    dict(id='vents', job='heat louvres over the capacitors, the reactor and the engine room', type='vent', what='slat banks on the deck, flank, bridge, brow and drive hoods', count=8,
         cells=ALL_TOP, reads='a frame and straight slats over a dark recess', src='picture'),
    dict(id='windows', job='the bridge windows (lore 3.3)', type='slit', what='five framed window bands', count=5, cells=['mid/top', 'mid/side'],
         reads='a frame with posts round a recessed pane', src='designed'),
    dict(id='hatches', job='crew and stores access', type='hatch', what='framed hatches on the shoulders, flanks, brow and keel', count=17,
         cells=['bow/top', 'mid/top', 'stern/top', 'mid/side'], reads='a frame, a lid, hinges and a dog', src='picture'),
]
LEFT_PLAIN = [
    'The two rings and the wide plates round each thruster quad stay smooth, so the busy areas have somewhere to rest against.',
    'The drone doors of the first sheet are gone: the rules give the Cordon no hangar.',
    'Stencil marks are paint, not modelled (the Hegemony stack).',
]
STRUCTURE = {'bow/top': 2, 'bow/side': 2, 'mid/top': 4, 'mid/side': 3, 'stern/top': 2, 'stern/side': 3}
STRUCTURE_NOTE = 'Wave 4B hybrid: bow, the ion block and its open bay; midships, the lance turret, the step, the bridge; stern, the drive hull and the two shrouded drives'
