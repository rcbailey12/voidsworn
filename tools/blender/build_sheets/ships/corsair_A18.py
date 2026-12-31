# C13s_23 | Ashfall Raider | 4C. All eight rooms and the B-1 cut follow the live A18.
import importlib.util
import json
from pathlib import Path
CODE = 'corsair_A18'
NAME = 'Hullbreaker raider (the Sniffer)'
FACTION = 'Ashfall Hullbreakers (corsair)'
CLASS = 'Frigate'
LENGTH = 6.5
GAME = "data.js c_raider (cls 'Frigate'); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5"
BEAUTY = 'contrib/muse/design/class_family_corsair_2026_11/corsair_A18_beauty.jpg'
CONCEPT_SHEET = 'contrib/muse/design/class_family_corsair_2026_11/corsair_A18_sheet.jpg'
# the true views on the family sheet (x0, y0, x1, y1): top view on the first row, side view on the second, bow on the left
CONCEPT_VIEWS = dict(top=dict(box=(250, 30, 1650, 480), largest=True, flip=False), side=dict(box=(240, 490, 1750, 830), largest=True, flip=False))
CROPS = [('bow (wedge, face, chin, grabbers)', (60, 380, 1000, 1220)), ('midships (spine and flank)', (500, 120, 1400, 900)),
         ('stern (engine block and drums)', (1050, 40, 1920, 640))]

SHEET = dict(version=4, round='4C', date='2026-12-31', blend='C13s_23',
             before='C13s_23', before_note='Live Ashfall raider before the 4C hybrid build')
HYBRID_FILES = (
    'c13_hybrid/hull.npz',
    'c13_hybrid/fittings.npz',
    'c13_hybrid/interior.npz',
    'c13_hybrid/install.py',
    'c13_hybrid/surface.py',
    'c13_hybrid/c13_contract.json',
)
WIDEN = 0.18
HULL = [
    (3.1, 0.48, 0.48, -0.28, 0.22, 0.13, 0.11),
    (2.5, 0.72, 0.72, -0.46, 0.36, 0.17, 0.15),
    (1.5, 0.78 + WIDEN, 0.78 + WIDEN, -0.55, 0.45, 0.18, 0.16),
    (0.4, 0.84 + WIDEN, 0.84 + WIDEN, -0.55, 0.46, 0.18, 0.16),
    (-1.3, 0.8 + WIDEN, 0.8 + WIDEN, -0.53, 0.45, 0.17, 0.15),
    (-2.25, 0.74 + WIDEN, 0.74 + WIDEN, -0.53, 0.45, 0.16, 0.15),
    (-2.78, 0.65 + WIDEN, 0.65 + WIDEN, -0.46, 0.4, 0.14, 0.14),
]
THR = [(0.62, -0.36, 1), (0.62, -0.36, -1), (-1.3, -0.37, 1), (-1.3, -0.37, -1)]     # attitude thrusters (x, z, side)
LAMPS = [(2.2, 1), (-0.35, 1), (-1.65, 1), (-0.35, -1), (-1.65, -1)]                 # running lights low on the flanks (x, side)
ENG = ((1, 1.28, 0.3, -3.2, 'port drum, the larger'), (-1, -1.19, 0.245, -3.17, 'starboard drum'))

def build(K):
    import kit as _k
    root = Path(__file__).resolve().parent
    spec = importlib.util.spec_from_file_location('c13_hybrid_install', root / HYBRID_FILES[3])
    steel = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(steel)
    manifest = json.loads((root / HYBRID_FILES[5]).read_bytes())
    nodes = {n['name']: n for n in manifest['nodes']}

    def anchor(name):
        return tuple(row[3] * .5 for row in nodes[name]['matrix'][:3])

    K.hull_sections = HULL
    # Let the kit register and parent the working parts and declare the ship systems.
    K.gun('T1', (0.45, 0.02, 1.06), 0, 6, barrels=2, cal=0.052, blen=0.74, size=0.52, slot='T', weapon='autocannon', inv='autocannon',
          note='twin autocannon turret on a barbette on the spine\'s gun block, all round (data.js c_raider\'s only weapon)')

    # ---------------- engines: the overburn drums on short pylons at the stern quarters (port larger, as the picture), a small centre bell ----------------
    for side, y, r, ex, nm in ENG:
        K.engine('E%d' % (1 if side > 0 else 2), (ex, y, 0.0), r, 1.0, bell=1.12, rings=3, body_r=r * 1.12, nose='flat', inv='engines',
                 src='picture', note='%s: the overburn engine' % nm)
    K.engine('E3', (-3.15, 0.0, -0.09), 0.17, 0.45, bell=1.1, rings=2, body_r=0.19, nose='flat', inv='engines', src='picture', note='small centre bell under the block')
    for i, (x, z, side) in enumerate(THR):
        K.thruster('Q%d' % (i + 1), anchor('hp_rcs_%d' % i), (0, side, 0), r=0.13, inv='thrusters', note='bow' if x > 0 else 'stern')

    for ident, kind, pos, inv in [
        ('D1', 'dish', (2.12, -.37, .62), 'ear'),
        ('J1', 'claw_arm', (2.2, .34, -.72), 'grabbers'),
        ('J2', 'claw_arm', (2.2, -.34, -.72), 'grabbers'),
        ('AN1', 'antenna', (-1.33, -.2, .61), 'antenna'),
    ]:
        K.features.append(dict(id=ident, kind=kind, what=inv, count=1, pos=pos, aim=None, src='picture', note='4C', inv=[inv]))
    # ---- colour zones ----
    K.colour('soot and weathered plate', 3.3, -3.2, 'whole hull')
    K.colour('bare iron sponson', 2.42, 1.22, 'starboard bow shoulder')
    K.colour('pale Hegemony trophy plate', 0.2, -0.8, 'port flank')
    K.colour('violet Eclipse plate', 1.15, 0.85, 'port foredeck')
    K.colour('dried-blood red patch', -1.35, -1.9, 'aft spine roof')

    # ---------- INSIDE: one deck, as designs.md ----------
    K.deck('main', -0.16, -2.5, 2.25, inset=0.18, t=0.05)
    for i, x in enumerate((2.3, 1.38, -0.25, -1.55, -2.45)):
        K.bulkhead('F%d' % i, x, inset=0.12, t=0.05)
    K.room('sensor_room', 'bridge', 1.55, 2.3, -0.3, 0.3, -0.11, 0.21, note='the listening room under the dish: plotters and the dish feed')
    K.room('grabber_rams', 'machinery', 1.6, 2.2, -0.29, 0.29, -0.39, -0.22, note='rams and winches for the chin grabbers')
    K.room('kennel_nook', 'crew', 0.45, 0.95, -0.48, 0.48, -0.44, -0.22, note='boarding crew kennel')
    K.room('loot_hold', 'hold', -0.15, 0.3, -0.39, 0.39, -0.44, -0.22, note='a loot hold the size of a closet (designs.md)')
    K.room('ready_magazine', 'magazine', 0.3, 0.68, -0.25, 0.25, -0.11, 0.3, note='autocannon belts under the turret')
    K.room('crew_space', 'crew', -1.4, -0.4, -0.43, 0.43, -0.11, 0.3, note='crew bunks and galley, scavenged frames')
    K.room('core', 'core', -1.45, -0.5, -0.39, 0.39, -0.44, -0.22, note='reactor core (hp_core)')
    K.room('engine_room', 'engroom', -2.4, -1.65, -0.48, 0.48, -0.44, 0.26, note='engine room and the overburn feeds to the drums')
    K.armour('wedge bow (forward of 1.6)', 0.12, 'face plate and the sponson\'s front')
    K.armour('flank bricks', 0.08, 'bolted bricks over the flank')
    K.armour('spine', 0.06, '')
    K.armour('belly', 0.07, 'the flat belly, the band stepping in')
    K.armour('engine end', 0.05, 'thinnest: the raider trades armour for speed')
    # R226 (RULEBOOK 5.17): the seam behind the sensor head kinks round every machine: the dish D1 rides with the head, the
    # bow thrusters Q1 and Q2 and the autocannon T1 with the body
    K.break_line('B-1', 1.12, 'behind the sensor head: the head tears away as one ragged piece with the dish still on it (designs.md), '
                 'opening the listening room and the grabber rams',
                 path=[(1.18, 1.3), (1.05, 0.88), (1.16, 0.4), (1.0, -0.05), (1.14, -0.5), (1.04, -0.88), (1.15, -1.3)])
    K.inside.append(dict(kind='note', name='insides', note='Full interiors through the hull (R215), hidden until a piece breaks. Patch plates tear first; the hull parts at the weld behind the head, ragged (R186).'))
    K.point('core', 'hp_core', (-1.0, 0, -0.33))

    for i, (section, side) in enumerate((('prow', 'port'), ('mid', 'stbd'), ('eng', 'port'))):
        name = 'hp_breach_%d' % i
        K.point('breach', name, anchor(name), side=side, section=section)
    # Preserve the independent directions and mouth offsets of the splayed live jets.
    points = json.loads(manifest['scene_extras']['r209_points'])
    for i, jet in enumerate(f for f in K.features if f['kind'] == 'thruster'):
        previous = next(p for p in points if p['name'] == 'hp_rcs_%d' % i)
        jet['mouths'] = [tuple(c * manifest['sheet_units_per_ship_length'] * .5 for c in m) for m in previous['mouths']]
        jet['mouth_dirs'] = [tuple(d) for d in previous['mouth_dirs']]
    K.rcs_from_thrusters()
    for i, side in enumerate(('port', 'stbd')):
        name = 'hp_board_%d' % i
        K.point('board', name, anchor(name), side=side)
    K.change('Ashfall 4C', 'Opus curved boarding claws, open ram scoop and lattice stern drums fused with Astra chunky bolted roof ERA slabs and crisp armored crenellated turret collar.')
    K.change('Four recessed jet wells', 'Full-bay bolted octagonal RCS pockets mirrored port and starboard with live splayed mouth directions and wrapped hull-bend miters.')
    steel.install(K, _k, HYBRID_FILES[:3])
