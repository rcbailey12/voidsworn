"""H4_11 Imperium 4B. The assembly and game contract use the same ship coordinates.
The geometry file stores closed solids with local indices. No Blender modifiers generate detail.
"""
import math
from pathlib import Path
try:
    import numpy as np
except ImportError:
    np = None

CODE = 'hegemony_IM5'
NAME = 'Imperium, Meridian Directorate flagship'
FACTION = 'Meridian Directorate (hegemony)'
CLASS = 'Super-dreadnought'
LENGTH = 31.0
GAME = "data.js h_boss (cls 'Super-dreadnought', boss)"
KIT = 'hegemony'
SHELL = .25
BEAUTY = 'contrib/muse/design/iron_mandate_2026_11/round_2/IM5.jpg'
CONCEPT_SHEET = 'docs/ship_pipeline/build_sheets/hegemony_IM5/concept_IM5_top_bow_left.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(2, 37, 718, 345), largest=True, flip=False))
CROPS = [('Ion trench', (60,380,560,700)), ('Citadel', (300,120,800,470)), ('Stern', (560,30,1060,330))]
HYBRID_FILES = ('h4_hybrid/imperium.npz',)
HULL = [(15.5, 2.65, 2.65, -1.26, 1.4, 0.6200000000000001, 0.52),
 (14.5, 2.98, 2.98, -1.37, 1.47, 0.6600000000000001, 0.6000000000000001),
 (13.22, 3.34, 3.34, -1.46, 1.54, 0.69, 0.6699999999999999),
 (12.22, 3.98, 3.98, -1.56, 1.62, 0.7429999999999999, 0.7200000000000001),
 (10.98, 3.98, 3.98, -1.59, 1.62, 0.7429999999999999, 0.7500000000000001),
 (10.2, 4.13, 4.13, -1.66, 1.65, 0.7799999999999998, 0.8099999999999999),
 (8.42, 4.53, 4.53, -1.83, 1.71, 0.8200000000000003, 0.93),
 (6.4, 4.96, 4.96, -2.0, 1.76, 0.8099999999999996, 1.04),
 (3.52, 5.43, 5.43, -2.0, 1.8, 0.8199999999999994, 1.0),
 (1.2, 5.74, 5.74, -2.0, 1.8, 0.8300000000000001, 1.0),
 (-0.6, 6.14, 6.14, -2.0, 1.8, 1.0339999999999998, 1.0),
 (-1.32, 6.31, 6.31, -2.0, 1.38, 0.7699999999999996, 1.0),
 (-5.48, 6.31, 6.31, -2.0, 1.38, 0.7699999999999996, 1.0),
 (-6.4, 6.17, 6.17, -2.0, 1.8, 0.8300000000000001, 1.0),
 (-9.0, 5.94, 5.94, -2.0, 1.8, 0.8200000000000003, 1.0),
 (-11.4, 5.697, 5.697, -2.0, 1.8, 0.7869999999999999, 1.0),
 (-12.23, 5.722, 5.722, -2.0, 1.83, 0.742, 1.0),
 (-13.57, 5.722, 5.722, -2.0, 1.83, 0.742, 1.0),
 (-14.2, 5.25, 5.25, -1.96, 1.77, 0.7199999999999998, 0.9099999999999999),
 (-15.45, 4.78, 4.78, -1.55, 1.22, 0.47000000000000064, 0.3900000000000001)]
BANDS = (-11.4, -6.4, -0.6, 1.2, 6.4, 10.2)
TURNS = {'turret_0_turn': 'F1', 'turret_1_turn': 'HP', 'turret_2_turn': 'HS', 'turret_3_turn': 'T1'}
GUNS = {'I1': {'aim': [1.0, 0.0, 0.0],
        'up': [0, 0, 1],
        'tips': [[14.4750004, 0.0, -0.3]],
        'bore': 0.22499999999999995,
        'weapon': 'ion',
        'slot': 'F',
        'pivot': [14.4750004, 0.0, -0.3],
        'yaw': 0.0,
        'pitch': 0.0},
 'HP': {'aim': [0.5, 0.8660253882408142, 0.0],
        'up': [0.0, 0.0, 1.0],
        'tips': [[-2.2634792, 5.7335114, 1.65968], [-2.6575208, 5.9610114, 1.65968]],
        'bore': 0.06499999999999999,
        'weapon': 'hturbo',
        'slot': 'P',
        'pivot': [-3.4000001, 4.2199999, 1.3799999],
        'yaw': 60.0,
        'pitch': 0.0,
        'lo': 30.0,
        'hi': 150.0},
 'HS': {'aim': [0.5, -0.8660253882408142, 0.0],
        'up': [0.0, 0.0, 1.0],
        'tips': [[-2.6575208, -5.9610114, 1.65968], [-2.2634792, -5.7335114, 1.65968]],
        'bore': 0.06499999999999999,
        'weapon': 'hturbo',
        'slot': 'S',
        'pivot': [-3.4000001, -4.2199999, 1.3799999],
        'yaw': -60.0,
        'pitch': 0.0,
        'lo': -150.0,
        'hi': -30.0},
 'T1': {'aim': [1.0, 0.0, 0.0],
        'up': [0.0, 0.0, 1.0],
        'tips': [[-1.9630001, -0.175, 2.03104], [-1.9630001, 0.175, 2.03104]],
        'bore': 0.049999999999999996,
        'weapon': 'turbo',
        'slot': 'T',
        'pivot': [-3.4000001, 0.0, 1.7999999],
        'yaw': 0.0,
        'pitch': 0.0,
        'lo': -180.0,
        'hi': 180.0},
 'F1': {'aim': [0.9848077297210693, 0.0, 0.1736481487751007],
        'up': [0.0, 0.0, 1.0],
        'tips': [[-8.2796831, -0.0975, 2.082159], [-8.2796831, 0.0975, 2.082159]],
        'bore': 0.032499999999999994,
        'weapon': 'flak',
        'slot': 'T',
        'pivot': [-8.9999995, 0.0, 1.7999999],
        'yaw': 0.0,
        'pitch': 10.0,
        'lo': -180.0,
        'hi': 180.0}}
ENGINES = [{'name': 'E1',
  'pos': [-15.5, 3.75, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725},
 {'name': 'E2',
  'pos': [-15.5, 2.25, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725},
 {'name': 'E3',
  'pos': [-15.5, 0.75, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725},
 {'name': 'E4',
  'pos': [-15.5, -0.75, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725},
 {'name': 'E5',
  'pos': [-15.5, -2.25, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725},
 {'name': 'E6',
  'pos': [-15.5, -3.75, -0.25],
  'dir': [-1.0, 0.0, 0.0],
  'radius': 0.70125,
  'aperture': [1.1, 1.45],
  'shape': 'rect',
  'width': 1.1,
  'height': 1.45,
  'recess': 0.42284,
  'inner_r': 0.3025,
  'aspect': 0.7586206896551725}]
POINTS = [{'kind': 'core', 'name': 'hp_core', 'pos': [-3.4, 0.0, -1.0], 'side': '', 'section': ''},
 {'kind': 'breach', 'name': 'hp_breach_0', 'pos': [10.2, 4.164, 0.0221053], 'side': 'port', 'section': 'prow'},
 {'kind': 'breach', 'name': 'hp_breach_1', 'pos': [10.2, -4.164, 0.0221053], 'side': 'stbd', 'section': 'prow'},
 {'kind': 'breach', 'name': 'hp_breach_2', 'pos': [6.4, 5.038, 0.0021053], 'side': 'port', 'section': 'prow'},
 {'kind': 'breach', 'name': 'hp_breach_3', 'pos': [1.2, -5.7814286, 0.0], 'side': 'stbd', 'section': 'mid'},
 {'kind': 'breach', 'name': 'hp_breach_4', 'pos': [1.2, 5.7814286, 0.0], 'side': 'port', 'section': 'mid'},
 {'kind': 'breach', 'name': 'hp_breach_5', 'pos': [-0.6, -6.2057143, 0.0], 'side': 'stbd', 'section': 'mid'},
 {'kind': 'breach', 'name': 'hp_breach_6', 'pos': [-6.4, 6.23, 0.0], 'side': 'port', 'section': 'eng'},
 {'kind': 'breach', 'name': 'hp_breach_7', 'pos': [-11.4, -5.7236364, 0.0], 'side': 'stbd', 'section': 'eng'},
 {'kind': 'rcs',
  'name': 'hp_rcs_0',
  'pos': [15.5, 2.05, -0.35],
  'side': 'port',
  'section': '',
  'mouths': [[15.6800003, 2.05, -0.233], [15.6800003, 2.05, -0.467]],
  'mouth_dir': [1.0, 0.0, 0.0],
  'radius': 0.078},
 {'kind': 'rcs',
  'name': 'hp_rcs_1',
  'pos': [11.6000004, 3.4216666, 0.8947735],
  'side': 'port',
  'section': '',
  'mouths': [[11.6000004, 3.6219511, 0.8888803], [11.6000004, 3.5083628, 1.0754179]],
  'mouth_dir': [0.0, 0.8541096448898315, 0.5200929045677185],
  'radius': 0.07279999999999999},
 {'kind': 'rcs',
  'name': 'hp_rcs_2',
  'pos': [-12.8999996, 5.1189132, 1.08],
  'side': 'port',
  'section': '',
  'mouths': [[-12.8999996, 5.3184323, 1.0615414], [-12.8999996, 5.2167821, 1.2548437]],
  'mouth_dir': [0.0, 0.8850836753845215, 0.46543195843696594],
  'radius': 0.07279999999999999},
 {'kind': 'rcs',
  'name': 'hp_rcs_3',
  'pos': [15.5, -2.05, -0.35],
  'side': 'stbd',
  'section': '',
  'mouths': [[15.6800003, -2.05, -0.233], [15.6800003, -2.05, -0.467]],
  'mouth_dir': [1.0, 0.0, 0.0],
  'radius': 0.078},
 {'kind': 'rcs',
  'name': 'hp_rcs_4',
  'pos': [11.6000004, -3.4216666, 0.8947735],
  'side': 'stbd',
  'section': '',
  'mouths': [[11.6000004, -3.5083628, 1.0754179], [11.6000004, -3.6219511, 0.8888803]],
  'mouth_dir': [0.0, -0.8541096448898315, 0.5200929045677185],
  'radius': 0.07279999999999999},
 {'kind': 'rcs',
  'name': 'hp_rcs_5',
  'pos': [-12.8999996, -5.1189132, 1.08],
  'side': 'stbd',
  'section': '',
  'mouths': [[-12.8999996, -5.2167821, 1.2548437], [-12.8999996, -5.3184323, 1.0615414]],
  'mouth_dir': [0.0, -0.8850836753845215, 0.46543195843696594],
  'radius': 0.07279999999999999},
 {'kind': 'board', 'name': 'hp_board_0', 'pos': [-2.4, 6.35, -0.25], 'side': 'port', 'section': ''},
 {'kind': 'board', 'name': 'hp_board_1', 'pos': [-2.4, -6.35, -0.25], 'side': 'stbd', 'section': ''}]
PATHS = [[[-11.4, 8.0],
  [-11.4, 5.6],
  [-11.3, 3.8],
  [-11.5, 2.0],
  [-11.32, 0.2],
  [-11.5, -1.6],
  [-11.3, -3.6],
  [-11.4, -5.6],
  [-11.4, -8.0]],
 [[-6.4, 8.0],
  [-6.4, 6.0],
  [-6.28, 4.4],
  [-6.52, 2.6],
  [-6.3, 0.8],
  [-6.5, -1.0],
  [-6.3, -2.8],
  [-6.5, -4.4],
  [-6.4, -6.0],
  [-6.4, -8.0]],
 [[1.2, 8.0], [1.2, 5.8], [1.32, 4.0], [1.08, 2.2], [1.3, 0.4], [1.1, -1.6], [1.28, -3.6], [1.2, -5.8], [1.2, -8.0]],
 [[10.2, 8.0], [10.2, 4.2], [10.32, 2.6], [10.08, 1.0], [10.3, -0.6], [10.1, -2.2], [10.2, -4.2], [10.2, -8.0]]]
ROOMS = [('ion_capacitors', 'machinery', (10.5, 12.75), (-1.3, 1.3), (-0.75, 0.6)),
 ('bow_corridor_p', 'hcorr', (10.5, 12.6), (1.99, 2.808), (0.75, 1.05)),
 ('bow_corridor_s', 'hcorr', (10.5, 12.6), (-2.808, -1.99), (0.75, 1.05)),
 ('fwd_crew_p', 'hcorr', (6.6, 9.8), (2.032, 3.441), (0.8, 1.2)),
 ('fwd_crew_s', 'hcorr', (6.6, 9.8), (-3.441, -2.032), (0.8, 1.2)),
 ('fwd_crew2_p', 'hcorr', (1.6, 6.2), (2.032, 4.033), (0.8, 1.3)),
 ('fwd_crew2_s', 'hcorr', (1.6, 6.2), (-4.033, -2.032), (0.8, 1.3)),
 ('command', 'bridge', (3.8, 6.2), (-2.2, 2.2), (-0.85, -0.3)),
 ('rack_0', 'hrack', (9.34, 9.7), (-2.6, 2.6), (-0.85, -0.25)),
 ('rack_1', 'hrack', (8.84, 9.2), (-2.6, 2.6), (-0.85, -0.25)),
 ('rack_2', 'hrack', (8.34, 8.7), (-2.6, 2.6), (-0.85, -0.25)),
 ('rack_3', 'hrack', (7.839999999999999, 8.2), (-2.6, 2.6), (-0.85, -0.25)),
 ('rack_4', 'hrack', (7.339999999999999, 7.699999999999999), (-2.6, 2.6), (-0.85, -0.25)),
 ('rack_5', 'hrack', (6.839999999999999, 7.199999999999999), (-2.6, 2.6), (-0.85, -0.25)),
 ('ion_feed', 'machinery', (1.6, 3.4), (-2.4, 2.4), (-0.85, -0.3)),
 ('fwd_stores', 'hold', (1.6, 7.6), (-3.0, 3.0), (-1.55, -1.1)),
 ('emerg_fwd_p', 'hemerg', (1.8, 9.6), (2.065, 3.47), (1.15, 1.2)),
 ('emerg_fwd_s', 'hemerg', (1.8, 9.6), (-3.47, -2.065), (1.15, 1.2)),
 ('reactor', 'core', (-5.7, -1.1), (-1.6, 1.6), (-1.6, -0.3)),
 ('lance_rooms_p', 'magazine', (-4.8, -2.0), (2.9, 5.452), (0.3, 0.95)),
 ('lance_rooms_s', 'magazine', (-4.8, -2.0), (-5.452, -2.9), (0.3, 0.95)),
 ('mid_crew_p', 'hcorr', (-1.2, 0.9), (2.038, 4.573), (0.8, 1.3)),
 ('mid_crew_s', 'hcorr', (-1.2, 0.9), (-4.573, -2.038), (0.8, 1.3)),
 ('mid_racks', 'hrack', (-0.9, 0.9), (-2.6, 2.6), (-0.85, -0.25)),
 ('turbo_feed', 'magazine', (-5.9, -5.0), (-2.0, 2.0), (-0.85, -0.25)),
 ('emerg_mid_p', 'hemerg', (-1.15, 0.8), (2.079, 4.611), (1.25, 1.3)),
 ('emerg_mid_s', 'hemerg', (-1.15, 0.8), (-4.611, -2.079), (1.25, 1.3)),
 ('aft_crew_p', 'hcorr', (-11.0, -6.7), (2.038, 4.73), (0.8, 1.3)),
 ('aft_crew_s', 'hcorr', (-11.0, -6.7), (-4.73, -2.038), (0.8, 1.3)),
 ('drive_plant', 'machinery', (-11.0, -6.7), (-2.8, 2.8), (-1.6, -0.3)),
 ('picket_store_p', 'magazine', (-9.7, -8.3), (2.4, 5.274), (0.15, 0.6)),
 ('picket_store_s', 'magazine', (-9.7, -8.3), (-5.274, -2.4), (0.15, 0.6)),
 ('emerg_aft_p', 'hemerg', (-11.0, -6.8), (2.039, 4.741), (1.25, 1.3)),
 ('emerg_aft_s', 'hemerg', (-11.0, -6.8), (-4.741, -2.039), (1.25, 1.3)),
 ('engine_room', 'engroom', (-14.0, -12.65), (-4.0, 4.0), (-1.55, 1.05)),
 ('engine_room_fwd', 'engroom', (-12.5, -11.75), (-3.6, 3.6), (-1.55, -0.3)),
 ('bridge_corr_stern', 'hcorr', (-9.7, -8.3), (-1.5, 1.5), (1.38, 1.47)),
 ('bridge_corr_mid', 'hcorr', (-4.3, -2.4999999999999996), (-1.5, 1.5), (1.38, 1.47)),
 ('bridge_corr_bow', 'hcorr', (3.9000000000000004, 4.9), (-1.5, 1.5), (1.38, 1.47))]
INTERIOR = ['deck', 'deck', 'frame', 'machinery', 'hemerg', 'hcorr', 'bridge', 'hrack', 'hold', 'core', 'magazine', 'engroom']
PALETTE = {'wall': [0.08, 0.085, 0.095],
 'deck': [0.07, 0.075, 0.083],
 'frame': [0.065, 0.07, 0.078],
 'machinery': [0.085, 0.088, 0.096],
 'core': [0.07, 0.075, 0.083],
 'trim': [0.105, 0.117, 0.145],
 'cut_edge': [0.29, 0.32, 0.39],
 'scorched': [0.033, 0.042, 0.062]}
INVENTORY = {'hull': 1,
 'bow_face': 1,
 'bridges': 1,
 'module_bands': 1,
 'blue_line': 1,
 'deck_panels': 1,
 'canyon_panels': 1,
 'flank_panels': 1,
 'belly_panels': 1,
 'lances': 2,
 'bridge_lance': 1,
 'pickets': 1,
 'ion_trench': 1,
 'sensor_fin': 1,
 'engines': 6,
 'thrusters': 6,
 'capbanks': 2,
 'exchangers': 4,
 'trunks': 10,
 'coolant_lines': 14,
 'latches': 24,
 'vents': 8,
 'windows': 24,
 'hatches': 9,
 'lift_heads': 1}

INSIDE_ROLE = dict(wall='wall', deck='deck', frame='frame', machinery='machinery', hemerg='wall', hcorr='wall',
                   bridge='wall', hrack='machinery', hold='wall', core='core', magazine='machinery',
                   engroom='machinery', directorate_lens='wall')
GLOW = {'locking bar':'hblue', 'ion lens':'hlens', 'gallery pane':'hwin', 'control pane':'hwin',
        'combustion plate':'hnozzle', 'engine refractory':'hlining', 'optical bar':'hlens'}
MATS = {}
for zone, names in {
    'hgrey2':'ERA socket|ERA cartridge|inset|pressure hull|RCS bed|RCS cutout|RCS bay seat|retro back|retro backing|canyon floor|radiator back|inner parapet|trench reveal|pit floor',
    'hpanel':'ERA strike|forged plate|belt guard|leaf rib|shutter|belly armor|turret cheek|control gallery|armored hatch',
    'htrim':'ERA shear key|wrapped miter|prow collar|stern transom frame|bridge abutment|ERA dog|ERA striker ridge|RCS cleat|rail|induction band|command crest|pit sill|trench collar|compressor band|ridge cap|sight hood|crane lattice',
    'hmetal':'ERA fastener|flange bolt|gun tube|drive stator|ring gear|bearing|return piston|latch|coil yoke|pipe cleat|engine collar|crane hook|service union|service main',
    'hgunmetal':'RCS bore|barbette|turntable|mantlet|breech|ion bore|sump|engine baffle|engine throat|radiator vane|crane tie|crane knee|mast knee|sill lock|recoil slide|hoist rope|recoil jacket',
    'hbevel':'RCS stepped well|bow escutcheon|pit access rim|gallery chamfer|catwalk|parapet rail',
    'hinlay':'canyon inlay|grid rail|belt gunwale|focus rail|leaf rib',
}.items():
    MATS.update(dict.fromkeys(names.split('|'), zone))
MATS.update(GLOW)


def classify(tag, owner, inside, p, index):
    mat = MATS.get(tag,'hgrey')
    if inside >= 0:
        mat = 'directorate_lens' if tag == 'service lens' else INTERIOR[inside]
        member = ('rib_%04d' % index if tag == 'transverse frame' else
                  'lighting' if tag.startswith('lamp ') or tag == 'service lens' else mat)
        return 'IM5_inside_'+member+'_'+mat, mat, 'interior', 'interior', member
    if tag in ('module band','clamp land'):
        i = int(np.argmin(abs(np.array(BANDS)-p[0])))
        seam = tag == 'module band'
        return ('IM5_bandseam_' if seam else 'IM5_band_')+str(i), 'hgrey2' if seam else 'htrim','hull','hull','band'
    if tag == 'pressure hull':
        return CODE+'_hull', 'hgrey', 'hull', 'hull', 'hull'
    grp, role, kind = 'hull','hull','hull'
    if owner in TURNS:
        grp, role, kind = TURNS[owner], 'turn', 'gun'
    elif tag in ('barbette','bearing','ring gear'):
        grp = min(TURNS.values(), key=lambda k:np.linalg.norm(p-GUNS[k]['pivot']))
        role, kind = 'mount','gun'
    elif tag in ('ion bore','ion lens','ion armature','ion back','coil yoke','ion jaw','ion guide wall'):
        grp, role, kind = 'I1','mount','spinal'
    elif tag in ('armored nacelle','engine collar','engine throat','engine refractory','engine baffle','combustion plate','drive stator','nozzle heel'):
        grp = min(ENGINES,key=lambda e:abs(p[1]-e['pos'][1]))['name']
        role, kind = 'mount','engine'
    elif tag in ('RCS bore','RCS injector','RCS stepped well','RCS bed','RCS cleat','retro shoe','retro brow','retro back'):
        grp = min((r for r in POINTS if r['kind']=='rcs'),key=lambda r:np.linalg.norm(p-r['pos']))['name'].replace('hp_rcs_', 'Q')
        role, kind = 'mount','thruster'
    elif tag in ('mast','mast bed','scan face','scan bar','antenna','mast strut'):
        grp,role,kind='A1','mount','antenna'
    elif tag.startswith('crane ') or tag=='hoist rope':
        grp,role,kind='cranes','mount','fitting'
    return 'IM5_'+grp+'_'+role+'_'+mat, mat, grp, role, kind


def read_hybrid():
    with np.load(Path(__file__).resolve().parent/HYBRID_FILES[0], allow_pickle=False) as d:
        V,T,nv,nt,tags,owners,rooms = (d[k] for k in ('V','T','nv','nt','tag','owner','room'))
    vi,ti = np.cumsum(nv)-nv,np.cumsum(nt)-nt
    p = .5*(np.minimum.reduceat(V,vi,axis=0)+np.maximum.reduceat(V,vi,axis=0))
    groups = {}
    for i,tag in enumerate(tags):
        key=classify(str(tag),str(owners[i]),int(rooms[i]),p[i],i)
        groups.setdefault(key,[]).append(i)
    for key,ids in groups.items():
        v = np.vstack([V[vi[i]:vi[i]+nv[i]] for i in ids])
        t = np.vstack([T[ti[i]:ti[i]+nt[i]].astype(np.int32)+int(offset)
                       for i,offset in zip(ids,np.cumsum(nv[ids])-nv[ids])])
        yield (*key,v,t)


def records(K):
    import kit
    def part(fid,kind,inv,typ=None):
        typ = typ or kind
        K.built.append(dict(id=fid,kind=kind,type=typ,inv=[inv],shaped=True,detailed=True,subs=kit.HP.SUBPARTS.get(typ,[typ])))
    for fid,g in GUNS.items():
        fixed = fid=='I1'
        inv = dict(HP='lances',HS='lances',I1='ion_trench',T1='bridge_lance',F1='pickets')[fid]
        p = tuple(g['pivot'])
        size = dict(HP=.86,HS=.86,I1=1.3,T1=.63,F1=.47)[fid]
        K.features.append(dict(id=fid,kind='gun',what=g['weapon'],count=len(g['tips']),pos=p,aim=(g['yaw'],g['pitch']),
                               slot=g['slot'],weapon=g['weapon'],src='designed',note='Fixed trench' if fixed else 'Geared turret',
                               muzzle=g['tips'],normal=g['aim'] if fixed else g['up'],fixed=fixed,inv=[inv]))
        K.fitdata.append(dict(id=fid,kind='gun',mount='spinal' if fixed else 'turret',muzzles=g['tips'],slot=g['slot'],
                              pivot=p,up=g['up'],ring=p,aim=g['aim'],bore=g['bore'],cal=2*g['bore'],hous_r=size,
                              reach=max(math.dist(p,m) for m in g['tips']),rest_yaw=g['yaw'],rest_pitch=g['pitch'],band=(0,10,20,30)))
        part(fid,'spinal' if fixed else 'gun',inv,'ion_trench' if fixed else 'gun')
    for e in ENGINES:
        fid=e['name']
        K.fitdata.append(dict(id=fid,kind='engine',cones=[dict(apex=e['pos'],dir=e['dir'],r0=e['radius'],half=12.,length=.22*LENGTH)]))
        K.features.append(dict(e,id=fid,kind='engine',what='Armored drive',count=1,aim=(180.,0.),exit=e['pos'],
                               src='designed',note='Flush collar with internal stators',inv=['engines']))
        part(fid,'engine','engines')
    for row in POINTS:
        K.point(**row)
        if row['kind']=='rcs':
            fid=row['name'].replace('hp_rcs_', 'Q')
            K.features.append(dict(row,id=fid,kind='thruster',what='Recessed attitude jets',count=1,aim=None,
                                   src='designed',note='Twin mouths inside a stepped louver bank',inv=['thrusters'],bore_radius=row['radius']))
            K.fitdata.append(dict(id=fid,kind='thruster',cones=[dict(apex=p,dir=row['mouth_dir'],r0=row['radius'],half=20.,length=.72) for p in row['mouths']]))
            part(fid,'thruster','thrusters')
    part('A1','antenna','sensor_fin')
    kinds=dict(module_bands='band',blue_line='band',capbanks='capbank',exchangers='vent',latches='latch',vents='vent',
               windows='slit',hatches='hatch',trunks='rail',coolant_lines='rail',lift_heads='fitting')
    assigned={b['inv'][0] for b in K.built}
    for inv,count in INVENTORY.items():
        if inv in assigned: continue
        for j in range(count):
            part(inv+'_%d'%j,kinds.get(inv,'plate' if inv.endswith('panels') else 'hull'),inv)
    K.open_room_boxes=[]
    for name,kind,x,y,z in ROOMS:
        K.inside.append(dict(kind='space',name=name,mat=kind,x=x,y=y,z=z,note=''))
        K.open_room_boxes.append(dict(name=name,kind=kind,lo=[x[0],y[0],z[0]],hi=[x[1],y[1],z[1]]))
    for i,path in enumerate(PATHS):
        K.break_line('B-%d'%(i+1),path[0][0],'Transverse pressure joint',path=path)
    K.armour('hull',SHELL,'Closed pressure hull beneath the armor')
    K.colour('Pale naval plate with steel blue rails',15.5,-15.5,'Hull and ridges')
    K.change('Imperium 4B','Paired fortress ridges with mitered collars, recessed armor and six enclosed drives.')


def build(K):
    import bpy,kit
    from mathutils import Matrix
    K.hull_sections=list(HULL)
    K.hull_rounded=False
    K.interior_kit_off=True
    for k,v in kit.HP.MATS.items(): kit.MATS.setdefault(k,v)
    for k,role in INSIDE_ROLE.items(): kit.MATS.setdefault(k,(PALETTE[role],0))
    pivots={}
    for fid in sorted(TURNS.values()):
        g=GUNS[fid]
        pivot=bpy.data.objects.new(fid+'_turret',None)
        K.coll.objects.link(pivot)
        yaw=math.radians(g['yaw'])
        c,s=math.cos(yaw),math.sin(yaw)
        rot=np.array([[c,-s,0],[s,c,0],[0,0,1]])
        m=np.eye(4)
        m[:3,:3],m[:3,3]=rot,g['pivot']
        pivot.matrix_world=Matrix(m.tolist())
        pivots[fid]=(pivot,rot)
        for k,v in dict(turret=1,slot=g['slot'],weapon=g['weapon'],arc_lo=g['lo'],arc_hi=g['hi'],
                        arc_deg=g['hi']-g['lo'],rest_yaw=g['yaw'],rest_pitch=g['pitch'],
                        turns_about='local +Z (the mount normal)',arc_frame='bearing from the bow, + to port').items():
            pivot[k]=v
    for name,mat,grp,role,kind,V,T in read_hybrid():
        inside=role=='interior'
        at=V if role!='turn' else (V.astype(float)-GUNS[grp]['pivot'])@pivots[grp][1]
        faces=T
        if mat=='directorate_lens':
            faces=T.reshape(-1,6)[:,[0,1,2,5]]
            uv=np.tile([[0,0],[1,0],[1,1],[0,1]],(len(faces),1))
        else:
            tri=V[T].astype(float)
            ax=np.argmax(abs(np.cross(tri[:,1]-tri[:,0],tri[:,2]-tri[:,0])),axis=1)
            uv=np.take_along_axis(tri,(ax[:,None,None]+[1,2])%3,axis=2)/(LENGTH*.055)
        ob=K._obj(name,at.tolist(),faces.tolist(),mat,inside=inside,grp=grp,role=role,smooth=False,recalc_normals=False)
        me=ob.data
        if len(me.vertices)!=len(V) or len(me.polygons)!=len(faces) or len(me.loops)!=faces.size:
            raise ValueError('Unexpected mesh repair '+name)
        me.uv_layers.new(name='UVMap').data.foreach_set('uv',uv.astype(np.float32).ravel())
        if inside:
            ob['interior_kit'],ob['wreck_skin_ratio']=3,SHELL/LENGTH
            if kind.startswith('rib_'): ob['bay_member'],ob['dress_of']='frame',kind
            if kind=='lighting': ob['dress_of']='switchgear'
            m=me.materials[0]
            m['interior_role'],m['interior_zone']=INSIDE_ROLE[mat],mat
            color=(*PALETTE[INSIDE_ROLE[mat]],1)
            m.diffuse_color=color
            bs=m.node_tree.nodes['Principled BSDF'].inputs
            bs['Base Color'].default_value=color
            bs['Metallic'].default_value=.52
            bs['Roughness'].default_value=.62
            if mat=='directorate_lens':
                bs['Emission Color'].default_value=(.38,.66,1.,1.)
                bs['Emission Strength'].default_value=.55
            continue
        if role!='hull':
            ob['part_kind'],ob['machine']=kind,int(kind in ('gun','spinal','engine','thruster','antenna'))
        if role=='turn': ob.parent=pivots[grp][0]
        if kind=='gun': ob['turret']=1
        if kind=='spinal': ob['gun_fixed'],ob['turret']=1,0
        if name==CODE+'_hull':
            skin=ob.modifiers.new('skin','SOLIDIFY')
            skin.thickness,skin.offset,skin.use_rim,skin.use_rim_only=SHELL,-1.,True,True
            K.mass('Imperium pressure hull',ob,'Armored twin ridges')
    records(K)
    bpy.context.view_layer.update()


INV_NOTES = {}
