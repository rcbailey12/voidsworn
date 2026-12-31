# C16s_23 | 3A | The Iron Den. +X bow, +Y port, +Z up, in carrier sheet units.
# The live kit owns the mounts and the game records. Fixed steel, rotating guns,
# wreck frames and service lights all come from one audited hull station grid.
import importlib.util
import json
from pathlib import Path

CODE = 'corsair_A20'
NAME = 'Hullbreaker hulk-carrier (the Den)'
FACTION = 'Ashfall Hullbreakers (corsair)'
CLASS = 'Carrier'
LENGTH = 16.5
GAME = "data.js c_hulk (cls 'Carrier'); length from godot/render/hull_table.gd CLS_LEN['Carrier'] = 16.5"
BEAUTY = 'contrib/muse/design/class_family_corsair_2026_11/corsair_A20_beauty.jpg'
CONCEPT_SHEET = 'contrib/muse/design/class_family_corsair_2026_11/corsair_A20_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(180, 30, 1800, 520), largest=True, flip=False), side=dict(box=(120, 530, 1850, 830), largest=True, flip=False))
CROPS = [('bow (the bow block, intakes, port shoulder)', (40, 520, 980, 1240)), ('the bow face and the port hangar mouth', (820, 560, 1440, 1060)),
         ('stern (the bell row and the aft deck)', (1060, 60, 1920, 620))]
SHEET = dict(version=4, round='3A Iron Den', date='2026-12-30',
             blend='C16s_23', before='C16s_23', before_note='Live A20 before the Iron Den sculpt')
HYBRID_FILES = (
    'c16_hybrid/hull.npz',
    'c16_hybrid/fittings.npz',
    'c16_hybrid/interior.npz',
    'c16_hybrid/install.py',
    'c16_hybrid/surface.py',
    'c16_hybrid/c16_contract.json',
)
HB = 3.2            # the body's half-beam (issue 651: was 2.75; broadened toward the beauty's slab, the length stays the class length)
DECK, BELLY = 1.0, -1.05
# the two hangar mouths in the bow face (issue 668, R239), one either side of the bow block: each a recess from the face X_MF back
# to its back wall at X_MB, between the core (half-beam HC, wider than the bow block) and an outer cheek CHEEK thick
HC = 1.72            # the core's half-beam between the mouths (the bow block is 1.62: the mouth rims need the step)
X_MF, X_MB = 5.7, 2.7  # the mouths' face and back wall: 3.0 deep, 2.7 to the inner blast door
LINER = 0.3          # the dark liner slab on the back wall
MZ0, MZ1 = -0.92, 0.8                                   # mouth floor and ceiling: 0.84 of the face's height (issue 651's taller mouths)
CHEEK = {1: 0.12, -1: 0.16}                             # the outer wall of each mouth (port thin, starboard under its bricks)
MOUTHS = [('H1', 1), ('H2', -1)]                        # (id, side): H1 the port mouth (the fighter noses out), H2 starboard
HULL = [
    (5.75, HC - 0.1, HC - 0.1, BELLY + 0.15, DECK - 0.1, 0.12, 0.25),
    (5.5, HC, HC, BELLY, DECK, 0.12, 0.28),
    (X_MB + 0.02, HC, HC, BELLY, DECK, 0.12, 0.28),
    (X_MB - 0.02, HB, HB, BELLY, DECK, 0.72, 0.52),
    (1.65, HB, HB - 0.06, BELLY, DECK, 0.82, 0.58),
    (0.55, HB - 0.3, HB - 0.22, BELLY, DECK, 0.7, 0.48),
    (-1.65, HB - 0.3, HB - 0.22, BELLY, DECK, 0.7, 0.48),
    (-2.95, HB, HB - 0.06, BELLY, DECK, 0.92, 0.62),
    (-4.8, HB - 0.08, HB, BELLY, DECK, 0.86, 0.56),
    (-6.8, HB, HB, BELLY, DECK, 0.35, 0.48),
    (-7.2, HB - 0.12, HB - 0.12, BELLY, DECK, 0.58, 0.5),
    (-7.45, HB - 0.35, HB - 0.35, BELLY + 0.1, DECK - 0.08, 0.45, 0.4),
]
ENG = [('E1', -2.1, 0.46, 0.38, ''), ('E2', -1.06, 0.42, 0.33, ''), ('E3', 0.02, 0.44, 0.47, 'the largest'),
       ('E4', 1.1, 0.4, 0.35, 'in a violet Eclipse trophy housing'), ('E5', 2.12, 0.48, 0.4, '')]   # (id, y, z, r, note)
THR = [(6.6, 1.61, -0.6), (6.6, -1.61, -0.6), (-6.55, HB, -0.1), (-6.55, -HB, -0.1)]


def build(K):
    import kit as _k
    root = Path(__file__).resolve().parent
    spec = importlib.util.spec_from_file_location('c16_hybrid_install', root / HYBRID_FILES[3])
    steel = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(steel)
    manifest = json.loads((root / HYBRID_FILES[5]).read_bytes())
    nodes = {n['name']: n for n in manifest['nodes']}
    def anchor(name):
        return tuple(r[3] for r in nodes[name]['matrix'][:3])

    K.hull_sections = HULL
    thrusters = [anchor('hp_rcs_%d' % i) for i in range(4)]
    K.gun('T1', (3.6, -0.7, DECK + 1.05), 0, 6, barrels=2, cal=0.1, blen=1.35, size=1.0, slot='T', weapon='turret', inv='turrets',
          note='fore dorsal turret on a barbette on the fore deck tier, all round, firing over the dishes')
    K.gun('T2', (-4.9, 0.1, DECK + 0.92), 0, 6, barrels=2, cal=0.095, blen=1.3, size=0.95, slot='T', weapon='turret', inv='turrets', variant=1,
          note='aft dorsal turret on a barbette on the aft deck tier, all round, firing over the antenna (designs.md\'s deck gun aft)')
    # ---------------- engines: five mismatched bells in a row along the top of the stern ----------------
    for (fid, y, z, r, note) in ENG:
        K.engine(fid, (-8.23, y, z), r, 0.75, bell=1.1, rings=3 if r > 0.33 else 2, body_r=r * 1.08, nose='flat', inv='engines', src='picture',
                 note=('stern bell, ' + note) if note else 'stern bell')
    for i, (x, y, z) in enumerate(thrusters):
        K.thruster('Q%d' % (i + 1), (x, y, z), (0, 1 if y > 0 else -1, 0), r=0.28, inv='thrusters', note='bow' if x > 0 else 'stern')

    for hid, side in MOUTHS:
        idx = 0 if side > 0 else 1
        K.features.append(dict(id=hid, kind='hangar', what='Forward square flight bay', count=1,
                               pos=anchor('hp_bay_%d' % idx), aim=(0., 0.), src='picture',
                               note='Framed opening, fighter, blast door and launch rails', inv=['hangars']))
    # Author the same compartments as the current A20. The build replaces
    # construction markers with closed, individually furnished rooms.
    # ---- colour zones ----
    K.colour('soot and weathered plate', 8.25, -8.25, 'whole hull')
    K.colour('pale Hegemony trophy plates', -0.3, -2.5, 'starboard wall and the aft deck')
    K.colour('violet Eclipse plate', 4.6, 3.6, 'fore deck; the violet bell housing at the stern')
    K.colour('dried-blood red patch', 0.0, -1.2, 'deck over the hangars')
    K.colour('bare iron', X_MF, X_MB, 'the outer walls of the two bow mouths')

    # ---------- INSIDE: two hangar deck levels behind the mouths, kennels, loot holds in the bow, machinery aft ----------
    # each deck in two lengths, the core between the mouths and the full-beam body behind them (a deck loft samples three
    # stations, so one deck across the step at the back wall would reach into the mouths)
    K.deck('lower', -0.12, -6.9, X_MB - 0.1, inset=0.3, t=0.08)
    K.deck('upper', 0.42, -6.9, X_MB - 0.1, inset=0.35, t=0.08)
    K.deck('lower_fore', -0.12, X_MB + 0.1, 5.4, inset=0.3, t=0.08)
    K.deck('upper_fore', 0.42, X_MB + 0.1, 5.4, inset=0.35, t=0.08)
    for i, x in enumerate((5.3, 3.3, 0.55, -1.75, -4.35, -6.2)):
        K.bulkhead('F%d' % i, x, inset=0.2, t=0.08)
    for (hid, side) in MOUTHS:
        y0_, y1_ = sorted((side * 0.25, side * (HB - 0.4)))
        K.room('%s_hangar_lower' % hid, 'hangar', 0.7, 2.05, y0_, y1_, -0.75, -0.2, note='lower hangar deck behind the %s mouth: half-built fighters on scavenged frames' % hid)
        K.room('%s_hangar_upper' % hid, 'hangar', 0.7, 2.05, y0_, y1_, -0.04, 0.4, note='upper hangar deck behind the %s mouth: bombers and spares' % hid)
    K.room('loot_hold_fore', 'hold', 5.4, 5.8, -1.25, 1.25, -0.75, 0.6, note='crosswise salvage locker behind the intake wells, clear of both dark bores (R244)')
    K.room('loot_hold_body', 'hold', 3.45, 5.2, -(HC - 0.35), HC - 0.35, -0.75, -0.2, note='loot hold in the core between the mouths')
    K.room('kennel_deck', 'crew', 3.45, 5.2, -(HC - 0.35), HC - 0.35, -0.04, 0.6, note='kennel deck for the boarding crews, in the core between the mouths')
    K.room('turret_magazine_fore', 'magazine', 2.95, 4.25, -(HC - 0.35), -0.1, 0.55, 0.82, note='under the fore turret')
    K.room('core', 'core', -1.5, 0.4, -2.2, 0.6, -0.75, -0.2, note='reactor core (hp_core), between the hangar decks')
    K.room('crew_decks', 'crew', -1.5, 0.4, -2.2, 0.6, -0.04, 0.6, note='crew decks over the core')
    K.room('turret_magazine_aft', 'magazine', -5.6, -4.65, -0.6, 0.8, 0.55, 0.82, note='under the aft turret')
    K.room('machinery', 'machinery', -5.9, -4.65, -2.7, 2.7, -0.75, 0.3, note='machinery aft')
    K.room('engine_room', 'engroom', -7.05, -6.35, -2.7, 2.7, -0.75, 0.6, note='engine room and the bell feeds')
    K.armour('bow block', 0.25, 'the intake face')
    K.armour('starboard wall', 0.22, 'the closed wall and its bricks')
    K.armour('hangar blocks', 0.12, 'thin round the two bow mouths: the bay frames tear open first (designs.md)')
    K.armour('deck', 0.12, 'the salvage tiers over it')
    K.armour('engine end', 0.15, '')
    # R226 (RULEBOOK 5.17): every seam kinks round the machines near it. B-1 (fore weld, issue 668: moved aft to the mouths'
    # back wall) runs between the spare bell and the fore turret T1, so the bow, both mouths and their craft go as one piece;
    # B-2 parts the body behind the hangar decks, through the core; B-3 (aft weld) runs between the aft turret T2 and the
    # stern machines
    K.break_line('B-1', 2.27, 'the fore weld behind the mouths: the bow block and both hangar mouths tear away with the dishes, the grabbers and the craft, opening the loot holds and the hangar decks',
                 path=[(2.3, 4.9), (2.3, 3.49), (2.2, 2.0), (2.35, 1.0), (2.18, 0.2), (2.32, -0.6), (2.2, -1.5), (2.36, -2.3), (2.25, -3.49), (2.25, -4.9)])
    K.break_line('B-2', -0.55, 'the body parts behind the hangar decks, through the core: the bay side tears first and the hangar decks spill (designs.md)',
                 path=[(-0.5, 4.9), (-0.5, 3.49), (-0.65, 2.33), (-0.45, 1.16), (-0.7, 0.23), (-0.48, -0.7), (-0.68, -1.75), (-0.5, -2.68), (-0.62, -3.49), (-0.62, -4.9)])
    K.break_line('B-3', -4.0, 'the aft weld: the stern, the bell row and the aft turret tear away, opening the machinery and the engine room',
                 path=[(-3.9, 4.9), (-3.9, 3.49), (-4.05, 2.33), (-3.88, 1.28), (-4.08, 0.35), (-3.9, -0.58), (-4.1, -1.63), (-3.92, -2.68), (-4.05, -3.49), (-4.05, -4.9)])
    # issue 633 recipe (as C10 and C11, issue 623): each seam path runs straight on past the flanks to 4.2 off the axis; a path
    # that stopped at 3.0, inside the widest parts (3.1), tore the starboard rooms apart from their plating in the death check.
    # issue 651: the slab broadened (HB 2.75 to 3.2), so every path's y is stretched by the same 3.2 / 2.75 (the kinks keep
    # their place against the flanks and the machines that moved out with them) and runs on to 4.9; at round 2's y the last
    # kinks (3.0) fell inside the broadened flanks and the death check found 2 liner triangles outside their piece
    K.inside.append(dict(kind='note', name='insides', note='Full interiors through the hull (R215), hidden until a piece breaks. The bay side tears open first, then the hull parts at the fore and aft welds: bow, hangar sections and stern, never halves (designs.md, R186).'))
    K.point('core', 'hp_core', (-0.55, -0.7, -0.45))

    for i, (sec, side) in enumerate([('prow','port'),('prow','stbd'),('mid','port'),('mid','stbd'),
                                    ('mid','stbd'),('eng','port'),('eng','stbd')]):
        name = 'hp_breach_%d' % i
        K.point('breach', name, anchor(name), side=side, section=sec)
    # The pod origin was projected to the skin on the live export, while
    # the four nozzle exits remained at their own world positions.
    source = json.loads(manifest['scene_extras']['r209_points'])
    old = {p['name']:p for p in source if p['kind']=='rcs'}
    units = manifest['sheet_units_per_ship_length']
    for i, pod in enumerate(f for f in K.features if f.get('kind')=='thruster'):
        previous = old['hp_rcs_%d' % i]
        pod['mouths'] = [tuple(c*units for c in point) for point in previous['mouths']]
        pod['mouth_dirs'] = [tuple(d) for d in previous['mouth_dirs']]
    K.rcs_from_thrusters()
    for i, side in enumerate(('port','stbd')):
        name = 'hp_board_%d' % i
        K.point('board', name, anchor(name), side=side)
        name = 'hp_bay_%d' % i
        K.point('bay', name, anchor(name), side=side, dir=(1,0,0), note='Flight deck at the lip')
    K.change('Iron Den, pick 3A', 'Twin launch portals, armored intake block, framed salvage well and five caged drives on a common thrust beam.')
    K.change('Four reaction jet quads', 'Each stands on a continuous facet with its nozzles aligned to the live puff directions.')
    steel.install(K, _k, HYBRID_FILES[:3])
