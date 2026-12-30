# GAME: b_razor
# chorus_C11: the bladeback, the Chorus cruiser (class Cruiser, 14.5 world units). Issue 623, the Chorus build sheets.
# Accepted picture: contrib/muse/design/concept_round8b_2026_11/chorus_C11_beauty.jpg and _sheet.jpg (R204).
# Godot b_razor (Chorus bladeback): tendril T, tendril F, bioplasma F. Frenzy, regen 6, no shields.
# Designer of record: Opus (R205, R207). The concept guides; it is not traced. Built and judged from the WHOLE pictures first (R229).
# Measured off the round 8b sheet's true views (bow LEFT; side 90.3 px a unit, plan 89.5; the throats' rims to the stern nodes
# 12.85 units, the filaments trail on to the full 14.5): the body 5.2 wide and 4.4 deep, blunt at the bow where two throats
# 2.2 across sit side by side, widest at 40 percent, tapering hard from 70 percent; three domed sacs a side, 1.9 across, on
# the flanks below the shoulder; the bone blade row down the centre of the back from 27 to 90 percent; hull length to beam 2.5,
# length to height 2.9 (C10 is 5.2 and 6.5: two classes).
# +X bow, +Y port, +Z up. Throat rims x = +7.25, vent mouths x = -5.6, filament tips about x = -7.25.
import math

CODE = 'chorus_C11'
NAME = 'The bladeback (Chorus cruiser)'
FACTION = 'The Chorus (chorus)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME = "data.js b_razor (cls 'Cruiser'); length from godot/render/hull_table.gd CLS_LEN['Cruiser'] = 14.5"
BEAUTY = 'contrib/muse/design/concept_round8b_2026_11/chorus_C11_beauty.jpg'
KIT = 'chorus'
CONCEPT_SHEET = 'contrib/muse/design/concept_round8b_2026_11/chorus_C11_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(100, 40, 1730, 665), largest=True, flip=False), side=dict(box=(110, 730, 1740, 1250), largest=True, flip=False))
CROPS = [('bow (the two throats)', (100, 650, 1000, 1250)), ('midships (blades and sacs)', (480, 250, 1380, 1050)), ('stern (mane and vents)', (1050, 0, 1920, 750))]
SHEET = dict(version=4, round='the recipe (issue 623)', date='2026-11-13', blend='opus623\\chorus_C11',
             before='First full layout', before_note='The first complete C11 layout with the Chorus kit, run through the check before any fix.')


# Wave 4A B21-HYBRID. Coordinates in sheet units. The mesh generator also runs outside Blender.
from functools import lru_cache
from collections import namedtuple
import json
try:
    import numpy as np
    from numpy import cos, sin, pi, exp, sqrt
except ModuleNotFoundError:
    np = None
    from math import cos, sin, pi, exp, sqrt

_arr = np.array if np is not None else tuple
THROAT_WEAPONS = ('tendril', 'bioplasma')
CODES = {'b_razor': 'B21_11'}
SACS = (2.54, -.14, -2.66)
L = 14.5
X, Y, Z = np.eye(3) if np is not None else ((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0))
TAU = 2 * math.pi


def require(test, reason):
    if not test:
        raise ValueError(reason)


def normalize(x):
    return x / np.maximum(np.linalg.norm(x, axis=-1, keepdims=True), 1.e-14)


def from_game(v):
    return np.asarray(v)[..., [0, 2, 1]] * [L, -L, L]


def game(v):
    return np.asarray(v)[..., [0, 2, 1]] * [1., 1., -1.] / L


def rot(n):
    x, y, z, w = n.get("rotation", [0, 0, 0, 1])
    m = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + 2 * (w*m + m@m)


# The rig points are independent of the installed GLB and the bake work area.
NODE = {'hp_board_0': {'extras': {'kind': 'board', 'side': 'P', 'radius': 0.0}, 'name': 'hp_board_0', 'translation': [0.054843634366989136, 0.017475200816988945, -0.1874094307422638]}, 'hp_board_1': {'extras': {'kind': 'board', 'side': 'S', 'radius': 0.0}, 'name': 'hp_board_1', 'rotation': [0, -1, 0, 4.371138828673793e-08], 'translation': [0.054843634366989136, 0.02078869752585888, 0.21382379531860352]}, 'hp_breach_0': {'extras': {'kind': 'breach', 'radius': 0.0, 'section': 'prow', 'side': 'P', 'clear': 0.1712}, 'name': 'hp_breach_0', 'rotation': [-0.4984246492385864, -0.501579999923706, 0.49841511249542236, 0.5015703439712524], 'translation': [0.27572014927864075, 0.016349243000149727, -0.19707903265953064]}, 'hp_breach_1': {'extras': {'kind': 'breach', 'radius': 0.0, 'section': 'mid', 'side': 'S', 'clear': 0.3414}, 'name': 'hp_breach_1', 'rotation': [0.6633126139640808, -0.24498245120048523, -0.6633126139640808, 0.24498243629932404], 'translation': [0.08936060965061188, -0.12272360920906067, 0.1557905673980713]}, 'hp_breach_2': {'extras': {'kind': 'breach', 'radius': 0.0, 'section': 'mid', 'side': 'P', 'clear': 0.2349}, 'name': 'hp_breach_2', 'rotation': [-0.6478261947631836, -0.2834097743034363, 0.6478263139724731, 0.28340986371040344], 'translation': [-0.09684563428163528, -0.09619968384504318, -0.11622616648674011]}, 'hp_breach_3': {'extras': {'kind': 'breach', 'radius': 0.0, 'section': 'eng', 'side': 'S', 'clear': 0.0922}, 'name': 'hp_breach_3', 'rotation': [0.6229158639907837, -0.3346278667449951, -0.6229159235954285, 0.33462783694267273], 'translation': [-0.2899233102798462, -0.03898027911782265, 0.05889022350311279]}, 'hp_core': {'extras': {'kind': 'core'}, 'name': 'hp_core', 'translation': [0.04135160893201828, -0.003445967333391309, 0]}, 'hp_eng_0': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E1', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_0', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, 0.019297417253255844, -0.035811543464660645]}, 'hp_eng_1': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E6', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_1', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, -0.016540642827749252, -0.035811543464660645]}, 'hp_eng_2': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E2', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_2', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, 0.03721644729375839, 0]}, 'hp_eng_3': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E5', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_3', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, -0.0344596728682518, 0]}, 'hp_eng_4': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E3', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_4', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, 0.019297417253255844, 0.035811543464660645]}, 'hp_eng_5': {'extras': {'kind': 'engine', 'radius': 0.012302103159491273, 'engine': 'E4', 'shape': 'vent', 'width': 0.023433, 'height': 0.023433, 'aspect': 1.0, 'recess': 0.006444, 'inner_r': 0.005624}, 'name': 'hp_eng_5', 'rotation': [0, 0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.3859483301639557, -0.016540642827749252, 0.035811543464660645]}, 'hp_rcs_0': {'extras': {'kind': 'rcs', 'side': 'P', 'radius': 0.004135, 'mouths': [[0.002362, -0.006305, -0.004503]], 'mouth_dir': [-0.743741, -0.657262, -0.121888]}, 'name': 'hp_rcs_0', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [0.30999767780303955, -0.09427086263895035, -0.17157143354415894]}, 'hp_rcs_1': {'extras': {'kind': 'rcs', 'side': 'P', 'radius': 0.003791, 'mouths': [[-0.002427, 0.002196, 0.00312]], 'mouth_dir': [-0.901003, 0.249702, 0.354742]}, 'name': 'hp_rcs_1', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.2714979648590088, 0.020488876849412918, -0.07989144325256348]}, 'hp_rcs_2': {'extras': {'kind': 'rcs', 'side': 'S', 'radius': 0.004135, 'mouths': [[-0.001025, -0.006305, 0.005497]], 'mouth_dir': [0.743741, -0.657262, -0.121888]}, 'name': 'hp_rcs_2', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [0.3199976682662964, -0.0928024873137474, 0.167688250541687]}, 'hp_rcs_3': {'extras': {'kind': 'rcs', 'side': 'S', 'radius': 0.003791, 'mouths': [[0.002382, 0.002196, 0.00312]], 'mouth_dir': [0.901003, 0.249702, 0.354742]}, 'name': 'hp_rcs_3', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [-0.2714979648590088, 0.020266935229301453, 0.07899284362792969]}, 'hp_w1_tendril_F_0': {'extras': {'kind': 'gun', 'size': 'S', 'arc': 'F', 'arc_deg': 30, 'slot': 1, 'weapon': 'tendril', 'radius': 0.03955970427757977, 'socket': 'M1'}, 'name': 'hp_w1_tendril_F_0', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [0.43482789397239685, -0.019297417253255844, -0.08408160507678986]}, 'hp_w2_bioplasma_F_0': {'extras': {'kind': 'gun', 'size': 'S', 'arc': 'F', 'arc_deg': 30, 'slot': 2, 'weapon': 'bioplasma', 'radius': 0.03955970427757977, 'socket': 'M2'}, 'name': 'hp_w2_bioplasma_F_0', 'rotation': [0, -0.7071067094802856, 0, 0.7071068286895752], 'translation': [0.43482789397239685, -0.019297417253255844, 0.08408160507678986]}, 'hp_w0_tendril_T_0': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.017867645777243812, 'socket': 'flank_sac_seat_1', 'turret': 0}, 'name': 'hp_w0_tendril_T_0', 'rotation': [-0.2540079355239868, 0, 0, 0.9672022461891174], 'translation': [-0.004037037491798401, -0.02465951442718506, -0.04494386911392212]}, 'turret_0': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_1', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 1, 'skin_contact': [-0.024958699941635132, -0.049002036452293396, -0.061836957931518555], 'skin_normal': [-0.023500042036175728, -0.47228220105171204, -0.8811340928077698]}, 'name': 'turret_0', 'translation': [0.17517447471618652, -0.06559201329946518, -0.1846107393503189]}, 'hp_w0_tendril_T_1': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.017792779596500483, 'socket': 'flank_sac_seat_2', 'turret': 1}, 'name': 'hp_w0_tendril_T_1', 'rotation': [-0.2540079355239868, 0, 0, 0.9672022461891174], 'translation': [0.004038234241306782, -0.024462394416332245, -0.04460601508617401]}, 'turret_1': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_2', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 2, 'skin_contact': [0.02497950755059719, -0.04801584780216217, -0.06116245687007904], 'skin_normal': [0.050485726445913315, -0.5105524659156799, -0.858363151550293]}, 'name': 'turret_1', 'rotation': [0, -1, 0, 4.371138828673793e-08], 'translation': [0.17517447471618652, -0.06407514959573746, 0.18029837310314178]}, 'hp_w0_tendril_T_2': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.02176759644640117, 'socket': 'flank_sac_seat_3', 'turret': 2}, 'name': 'hp_w0_tendril_T_2', 'rotation': [-0.24548621475696564, 0, 0, 0.9694001078605652], 'translation': [-0.012182841077446938, -0.0290202796459198, -0.041718482971191406]}, 'turret_2': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_3', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 3, 'skin_contact': [-0.03459580987691879, -0.04725026339292526, -0.057622894644737244], 'skin_normal': [0.10774615406990051, -0.3802930414676666, -0.9185684323310852]}, 'name': 'turret_2', 'translation': [-0.009303798899054527, -0.05263049155473709, -0.14867614209651947]}, 'hp_w0_tendril_T_3': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.02146578012505361, 'socket': 'flank_sac_seat_4', 'turret': 3}, 'name': 'hp_w0_tendril_T_3', 'rotation': [-0.24548621475696564, 0, 0, 0.9694001078605652], 'translation': [0.013696976937353611, -0.02256609871983528, -0.05122381076216698]}, 'turret_3': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_4', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 4, 'skin_contact': [0.03450397402048111, -0.048636484891176224, -0.056241583079099655], 'skin_normal': [0.041290294378995895, -0.3445146679878235, -0.9378724694252014]}, 'name': 'turret_3', 'rotation': [0, -1, 0, 4.371138828673793e-08], 'translation': [-0.009303798899054527, -0.053885962814092636, 0.1522298902273178]}, 'hp_w0_tendril_T_4': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.018983886647406557, 'socket': 'flank_sac_seat_5', 'turret': 4}, 'name': 'hp_w0_tendril_T_4', 'rotation': [-0.22913815081119537, 0, 0, 0.9733939170837402], 'translation': [-0.013191759586334229, -0.02093154937028885, -0.047798655927181244]}, 'turret_4': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_5', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 5, 'skin_contact': [-0.0394819974899292, -0.047707777470350266, -0.055689357221126556], 'skin_normal': [-0.2658143639564514, -0.41640010476112366, -0.8694559931755066]}, 'name': 'turret_4', 'translation': [-0.1828961819410324, -0.03536040708422661, -0.09981109946966171]}, 'hp_w0_tendril_T_5': {'extras': {'kind': 'gun', 'size': 'M', 'arc': 'T', 'arc_deg': 135, 'slot': 0, 'weapon': 'tendril', 'radius': 0.022413753299115317, 'socket': 'flank_sac_seat_6', 'turret': 5}, 'name': 'hp_w0_tendril_T_5', 'rotation': [-0.22913815081119537, 0, 0, 0.9733939170837402], 'translation': [0.013308627530932426, -0.020420238375663757, -0.04758600518107414]}, 'turret_5': {'extras': {'kind': 'turret', 'id': 'flank_sac_seat_6', 'skin_bone': 'SacAim', 'skin_anchor': 'SacSkinAnchor', 'skin_yaw': 32.0, 'flank_seat': 6, 'skin_contact': [0.018278852105140686, -0.0499323233962059, -0.0629320740699768], 'skin_normal': [0.7807616591453552, 0.10649625957012177, -0.6156864762306213]}, 'name': 'turret_5', 'rotation': [0, -1, 0, 4.371138828673793e-08], 'translation': [-0.1828961819410324, -0.036561958491802216, 0.10301430523395538]}}
LO = _arr([-7.173454865813255, -3.780516266822815, -2.618706949055195])
HI = _arr([7.32654470205307, 3.848588988184929, 3.4789710119366646])
BLADES = [(3.74, 0.6, 0.34), (2.88, 0.92, 0.46), (1.86, 1.215, 0.56), (0.72, 1.06, 0.5), (-0.36, 0.82, 0.42), (-1.36, 0.56, 0.32)]


def pos(name):
    return from_game(NODE[name]["translation"])


def muzzle(i):
    node = NODE["turret_%d" % i]
    pt = NODE["hp_w0_tendril_T_%d" % i]
    return pos(node["name"]) + from_game(rot(node) @ pt["translation"])


def angles(n):
    return np.arange(n)*TAU/n


def path(a, b, c, d, count):
    t = np.linspace(0, 1, count)[:, None]
    return (1-t)**3*a + 3*t*(1-t)**2*b + 3*t*t*(1-t)*c + t**3*d


Part = namedtuple('Part', 'name v f uv zone group')


@lru_cache(None)
def grid(m, n, closed):
    # Each band wraps in section angle. A closed profile wraps along the
    # path as well. Open paths get two single-pole fans, never zero rings.
    j, k = np.indices((m if closed else m-1, n))
    a, b = j*n+k, j*n+(k+1)%n
    c, d = (b+n)%(m*n), (a+n)%(m*n)
    f = np.stack((a,b,c,a,c,d), -1).reshape(-1,3)
    u, v = k/n, j/(m if closed else m-1)
    h = 1/(m if closed else m-1)
    uv = np.stack((u,v,u+1/n,v,u+1/n,v+h,u,v,u+1/n,v+h,u,v+h), -1).reshape(-1,3,2)
    if not closed:
        s = np.arange(n)
        t = (s+1)%n
        pole = np.full(n,m*n)
        caps = [np.stack((pole,t,s),1), np.stack((pole+1,s+n*(m-1),t+n*(m-1)),1)]
        ring = np.c_[cos(angles(n)), sin(angles(n))]*.48+.5
        ring = np.vstack([ring,[.5,.5]])
        uv = np.vstack([uv,ring[np.stack((s*0+n,t,s),1)],ring[np.stack((s*0+n,s,t),1)]])
        f = np.vstack([f]+caps)
    return f, uv


class Model:
    def __init__(self, tpl):
        self.tpl = tpl
        self.code = CODES[tpl]
        self.parts = []
        self.zone = "shell"
        self.group = "body"
        self.rooms = []
        self.pivots = []
        self.stalker = False
        self.base = tpl == "b_razor"

    def surface(self, name, rings, closed=False, ends=None, invert=False):
        v = np.asarray(rings, float)
        m, n, _ = v.shape
        f, uv = grid(m, n, closed)
        if not closed:
            tips = v[[0,-1]].mean(axis=1) if ends is None else np.array(ends)
            v = np.vstack([v.reshape(-1,3), tips])
        else:
            v = v.reshape(-1,3)
        a, b, c = v[f].transpose(1,0,2)
        vol = np.sum(np.cross(b-a, c-a)*(a-v.mean(0)))
        if (vol < 0) != invert:
            f, uv = f[:,::-1], uv[:,::-1]
        self.parts.append(Part(name, v, f, uv, self.zone, self.group))
        return v

    def strand(self, name, centers, r, n=9, ref=None, flat=1., ripple=0.):
        p = np.asarray(centers)
        t = normalize(np.gradient(p,axis=0))
        if ref is None:
            ref = np.eye(3)[np.argmin(np.max(abs(t),axis=0))]
        u = normalize(np.cross(t,ref))
        v = np.cross(t,u)
        a = angles(n)[None,:,None]
        radius = np.broadcast_to(r,(len(t),))[:,None,None]
        radius = radius*(1+ripple*cos(3*a+.65*np.arange(len(t))[:,None,None]))
        return self.surface(name, p[:,None,:]+radius*(cos(a)*u[:,None,:]+flat*sin(a)*v[:,None,:]))

    def spire(self, name, points, r, n=9, steps=8, tip=.14, **kw):
        p = path(*points,steps)
        q = np.linspace(0,1,steps)
        return self.strand(name,p,r*(tip+(1-tip)*(1-q**1.45)),n,**kw)

    def bulb(self, name, p, dims, n=16, m=11, lobes=4, warp=.04, axes=None):
        a = angles(n)[None,:]
        b = np.linspace(-pi/2,pi/2,m+2)[1:-1,None]
        r = cos(b)*(1+warp*cos(lobes*a+1.6*b)*cos(b))
        rings = np.stack([np.broadcast_to(sin(b),r.shape), r*cos(a), r*sin(a)],-1)*dims
        axis = np.eye(3) if axes is None else np.array(axes)
        return self.surface(name,p+rings@axis,ends=[p-dims[0]*axis[0],p+dims[0]*axis[0]])

    def throat(self,name,p,axis,ref,profile,n=32,oval=1.,lobes=7,depth=.04,closed=False):
        # A continuous revolved wall curls over the lip and returns down the bore.
        u = normalize(np.cross(axis,ref))
        v = np.cross(axis,u)
        d, r = np.array(profile).T
        a = angles(n)[None,:,None]
        fold = 1+depth*cos(lobes*a+d[:,None,None]*2.4)+depth*.6*sin(3*a)
        return self.surface(name,p+d[:,None,None]*axis+r[:,None,None]*fold*(cos(a)*u+oval*sin(a)*v),closed)

    def build(self):
        shell(self)
        face(self)
        sacs(self)
        propulsion(self)
        landmarks(self)
        chambers(self)
        finish(self)
        return self


# A broad, slightly crooked forebrain and a compressed tail. Angle zero at
# the dorsal seam. Ribs, tendons and overlapping scutes share this host.
stations = _arr([
    [-5.45,.49,.46,-.42],[-5.18,.72,.68,-.62],[-4.5,.94,.90,-.79],
    [-3.2,1.42,1.27,-1.17],[-1.4,1.98,1.63,-1.60],[.4,2.48,2.00,-1.98],
    [2,2.76,2.23,-2.19],[3.4,2.83,2.29,-2.28],[4.6,2.79,2.25,-2.23],
    [5.68,2.51,1.89,-2.03],[6.05,2.22,1.54,-1.78],[6.19,1.87,1.27,-1.55]])


def skin(x, a, out=0., stalk=False):
    x,a,out = np.broadcast_arrays(x,a,out)
    w,z,b = [np.interp(x,stations[:,0],v) for v in stations.T[1:]]
    if stalk:
        b = b+.39*exp(-((x-3.15)/2.65)**2)
    ripple = (.026*sin(4*a+x*.83)+.018*sin(9*a-1.5*x)+.015*cos(12*a+x*3.1)
              +.045*cos(6.2*x+1.6*cos(3*a))+.020*sin(15*x+7*a))
    fold = .08*np.cos(4*a-.1*sin(2*x))**6
    s = out + (ripple+fold)*np.clip((x+5.35)*1.3,0,1)
    return np.stack([x,(w+s)*sin(a),(z+b)*.5+((z-b)*.5+s)*cos(a)],-1)


def host(m,x,a,h=0.):
    return skin(x,a,h,m.stalker)


def plate(m, name, x, pitch, a0, a1, sweep, h, s, cuts=17, sides=16):
    # An oblique osteoderm with a rolled heel and a hooked, fluted leading edge.
    # Across the shell the skirt broadens before drawing to a sharp tip.
    t = np.linspace(0,1,cuts)[:,None]
    q = angles(sides)[None,:]
    w = (.22+.78*sin(pi*(.09+.90*t))**.6)
    thick = h*(.33+.67*w)
    c = x+sweep*(.15*t+1.1*t**2)-.13*sin(pi*t)
    a = s*(a0+(a1-a0)*t+.026*sin(pi*t)*cos(q))
    xx = c+pitch*.56*w*cos(q)
    crown = sin(q)
    hh = .018 + thick*(crown*(.94-.28*cos(q))-.16*cos(q)+.10*cos(q*5+t*1.7))
    rings = host(m,xx,a,hh)
    mid = rings.mean(1)
    m.surface(name,rings,ends=[mid[0]+.44*(mid[0]-mid[1]),mid[-1]+.43*(mid[-1]-mid[-2])])
    # Raised cartilage runs from deep in the leading shoulder to the trailing cusp.
    t = t.ravel()
    spine = host(m,(c-.25*w*pitch).ravel(),s*(a0+(a1-a0)*t),(.008+thick*.99).ravel())
    m.strand(name+".keel",spine, .065*(.38+.62*sin(pi*t)**.6),7,ref=X,flat=.85)


def shell(m):
    m.surface("mantle", host(m,np.linspace(-5.45,6.19,80)[:,None],angles(84)[None,:]))
    xs = [5.40,4.38,3.27,2.12,.94,-.28,-1.53,-2.68,-3.72,-4.59]
    for s in (-1,1):
        for i,x in enumerate(xs):
            pitch = [1.08,1.2,1.27,1.27,1.33,1.32,1.25,1.16,1.,.86][i]
            h = .186+.085*sin(pi*(i+.5)/10)
            plate(m,"scapula.%d"%i,x,pitch,.024,1.42+.1*cos(i*2),-.74 if i<9 else -.34,h,s,16,16)
            plate(m,"costal.%d"%i,x+.15,pitch*.95,1.12,1.87,-.8 if i<9 else -.32,h*.84,s,11,12)
            plate(m,"sternite.%d"%i,x-.26,pitch,pi-.012,2.05,.49,h*.96,s,13,12)
        # Opus lames. Alternate the row phase, grow a rib down the centre and
        # expose the pointed aft lip. Each heel sinks into its Astra scapula.
        for j,x in enumerate(xs[1:9]):
            for k in range(4 if j<6 else 3):
                t = np.linspace(0.,1.,9)[:,None]
                a = angles(12)[None,:]
                phi = .24+.276*k+.099*(j%2)
                width = (.082+.085*sin(pi*t)**.65)*(1.-.67*t**4)
                xx = x+.94-1.40*t-.19*k-.17*sin(pi*t)+.17*(1-abs(cos(a))**1.7)*t**3
                angle = s*(phi+.054*t+width*cos(a))
                ribs = .06*np.exp(-((cos(a)/.26)**2))+.019*cos(6*a+j)
                lift = .053+.29*t**.85+(.09+.066*sin(pi*t))*sin(a)+ribs*t
                m.surface("scapula.lame",host(m,xx,angle,lift))
        # Recessed nerve seam, root buttresses and knife-like shoulder spurs.
        t = np.linspace(0,1,55)
        m.strand("dorsal.flexor",host(m,5.69-10.43*t,s*(.109+.04*sin(13*t)),.17),
                 .037+.092*sin(pi*t)**.64,10,ref=Z,flat=.82,ripple=.05)
        for j,x in enumerate([5.33,4.19,3.03,1.89,.69,-.55,-1.78,-2.94,-3.98]):
            t = np.linspace(0,1,11)
            g = .49+.56*sin(pi*(j+1)/10)
            start = host(m,x,s*.75,.04)
            top = host(m,x-1.02*g,s*.92,.56*g)
            m.spire("sickle", [start,start+Z*.31+Y*s*.24,top+.39*X-Z*.06,top],
                    .19*g,12,11,tip=.115,ref=Y*s+Z,flat=1.21,ripple=.12)
            for k in (0,1):
                ps = host(m,x+.22-.98*t-.24*k,s*(.32+.86*t+.065*k),.06+.17*sin(pi*t))
                m.strand("adductor",ps,.024+.048*sin(pi*t),7,ref=X,flat=.8)
        # Lower return bands, visible even directly underneath.
        for k in range(3):
            t = np.linspace(0,1,42)
            a = s*(2.57+.184*k+.07*sin(3*pi*t+k))
            m.strand("ventral.ligament",host(m,5.93-10.9*t,a,.12+.045*sin(5*t)),
                     .033+.05*sin(pi*t),8,ref=Z,flat=1.16,ripple=.12)
    # Opus blade stations. Loft the broken trailing edge and keep the leading edge clean.
    for i,(x,h,w) in enumerate(BLADES):
        x = np.linspace(-5.45,6.19,80)[[65,52,46,39,28,22][i]]
        z = host(m,x,0.)[2]
        t = np.linspace(.025,1.,16)[:,None]
        a = angles(12)[None,:]
        k = [-.6,0,.10,.28,.55,.82,.95,1.02]
        ch = np.interp(t,k,[1.25,1.10,.94,.72,.46,.24,.12,.04])*min(.36,w)
        tk = np.interp(t,k,[.24,.165,.118,.088,.062,.038,.024,.010])*(.72+.32*h)
        torn = .13*sin(15.3*t+i)*np.clip(t*4,0,1)*(cos(a)<0)
        fl = 1-.30*sin(pi*(1.6*cos(a)+.15*i))**2*np.clip((1-t)/.6,0,1)
        peak = HI[2] if i==2 else min(HI[2]-.035,z+h+.13)
        rings = np.stack([x-.6*h*np.maximum(0,t)**1.5-.02*h+ch*cos(a)*(1+torn),
                          tk*sin(a)*fl+.018*sin(4*t+i),
                          z+.20+(peak-z-.20)*t+0*a],-1)
        rings[:,:,2] += max(0.,m.parts[0].v.reshape(-1,3)[:80*84].reshape(80,84,3)[[65,52,46,39,28,22][i]-2:[65,52,46,39,28,22][i]+3,[-1,0,1],2].max()+.10-rings[0,0,2])*(1-t)
        m.surface("blade.%02d"%i,rings)
        for s in (-1,1):
            for j in (-1,1):
                p = host(m,x+j*w,s*.29,.014)
                tip = np.array([x+j*.28*w,0.,z+.04+.18*h])
                m.spire("root.flange",[p,p+.18*Z,tip+s*.21*Y,tip],.105,7,7,ref=X,flat=.76)
    # A tucked, swept grappling mane, descending into the propulsive fan.
    for i in range(-3,4):
        p = host(m,-2.48-.13*abs(i),i*.109,.08)
        tip = [-5.2+.12*abs(i),i*.17,1.14+.12*cos(i)]
        m.spire("mane",[p,p-.96*X+.65*Z,[-4.45,.23*i,1.12],tip],.132,9,15,ref=Z,flat=1.35)


def face(m):
    for s in (-1,1):
        tag = "M1" if s==1 else "M2"
        m.group = tag
        p = pos("hp_w1_tendril_F_0" if s==1 else "hp_w2_bioplasma_F_0")
        # Two swept lips. Their aft flanges grow through the forehead and
        # curl into the recessed gland. The centre never uses a pinched pole.
        a = angles(76)[None,:]
        d,r = np.array([[-.69,.68],[-.67,1.16],[-.49,1.35],[-.22,1.38],[.12,1.29],
                        [.38,1.18],[.58,1.12],[.69,1.13],[.76,1.08],[.80,1.01],
                        [.77,.94],[.70,.87],[.58,.85],[.36,.77],[.28,.73],[.19,.68],
                        [.16,.60],[.045,.51],[-.02,.46],[-.08,.31],[-.09,.13]]).T[:,:,None]
        rings = np.stack([p[0]+d+.074*cos(3*a+d*2)+.044*cos(8*a-d*3)+.085*sin(a),
                          p[1]+r*(1+.047*cos(5*a)+.026*cos(22*a+d*4))*cos(a),
                          p[2]+1.08*r*(1+.054*sin(7*a-d*3)+.015*cos(21*a))*sin(a)],-1)
        rings[:,:,0] += (HI[0]-(.018 if s<0 else 0)-rings[:,:,0].max())*np.clip(d/.65,0,1)
        m.surface("jaw."+tag,rings)
        m.bulb("gland."+tag,p-X*.198,[.198,.48,.46],30,13,8,.108)
        for j in range(15):
            a = TAU*(j+.12)/15
            v = Y*cos(a)+Z*sin(a)*1.08
            start = p+.51*X+.91*v
            tip = p+X*(.62+.065*sin(4*a))+(.615-.115*cos(3*a)**4)*v
            m.spire("fang",[start,start+.19*X-.08*v,tip+.10*X,tip],
                    .102+.021*cos(3*a),9,7,tip=.19,ref=Z*cos(a)-Y*sin(a),flat=.82)
        for i in range(6):
            a = i*.426+.28
            start = p+.62*X+1.105*(s*Y*cos(a)+Z*sin(a))
            tip = host(m,4.67+.34*cos(a*3),s*(1.47-.47*sin(a)+.12*i),.13)
            m.spire("cheek.fold",[start,start-.49*X+.31*Z+.45*s*Y,tip+.95*X+.29*Z,tip],
                    .164-.012*i,9,12,tip=.29,ref=Z,flat=.87,ripple=.08)
        m.group = "body"
        # A patch of recessed hexagonal lacunae at the muscular brow.
        for j, count in enumerate([4,5,4]):
            for k in range(count):
                x = 5.64-.224*k-.105*(j%2)
                a = s*(.54+.094*j-.055*k)
                axis = normalize(Y*sin(a)+Z*cos(a)+X*.33)
                center = host(m,x,a,.18+.05*cos(k+.8*j))
                m.throat("brow.pore",center,axis,X,[(-.121,.13),(-.02,.137),(.05,.108),(.08,.079),
                         (.06,.059),(-.032,.043),(-.068,.023)],10,depth=.085)
    # A split cutting beak between the throat roots.
    for s in (-1,1):
        m.spire("palatine",[[5.55,s*.77,1.54],[6.7,s*.58,1.66],
                             [7.15,s*.13,1.12],[7.24,s*.055,.41]],.283,13,14,
                tip=.16,ref=Y,flat=.67,ripple=.13)
        m.spire("mandible",[[5.55,s*.89,-1.72],[6.42,s*.58,-2.1],
                              [7.29,s*.15,-1.35],[7.23,s*.096,-.76]],.231,11,13,
                tip=.16,ref=Y,flat=.68,ripple=.095)


def sacs(m):
    for i in range(6):
        s = 1 if i%2==0 else -1
        center, peg = pos("turret_%d"%i), muzzle(i)
        axis = normalize(peg-center)
        u = normalize(np.cross(axis,X))
        v = np.cross(axis,u)
        # A single rolled sac skin with nine flutes, an annular lip and a
        # returning wall rising to the nerve at the exact active muzzle.
        m.group = "sac%d"%i
        a = angles(36)[None,:,None]
        d,r = np.array([[-.48,.56],[-.29,.85],[-.13,.968],[.0,.985],[.11,.93],
                        [.23,.84],[.34,.75],[.45,.68],[.54,.61],[.63,.54],
                        [.73,.46],[.79,.38],[.80,.327],[.77,.27],[.71,.228],
                        [.61,.193],[.53,.165],[.52,.127],[.59,.109],
                        [np.linalg.norm(peg-center)-.02,.075]]).T[:,:,None,None]
        phi = a+.28*d
        flutes = 1+(.069*cos(9*phi)+.023*cos(18*phi)+.032*cos(3*a+d*2))*np.clip(r*2,0,1)
        rings = center+d*axis+r*flutes*(.97*cos(a)*u+1.06*sin(a)*v)
        m.surface("sphincter",rings,ends=[rings[0].mean(0),peg])
        m.group = "body"
        for k in (-1,1):
            t = np.linspace(0,1,19)
            ps = host(m,center[0]+1.38-2.8*t,s*(1.935+k*(.19+.48*sin(t*pi))),.11+.09*sin(t*pi))
            m.strand("sac.tendon",ps,.046+.115*sin(pi*t)**.69,10,ref=Y,flat=.93,ripple=.07)


def propulsion(m):
    for i in range(6):
        node = NODE["hp_eng_%d"%i]
        m.group = node["extras"]["engine"]
        p = from_game(node["translation"])
        axis = normalize(p-.019*Z-p[0]*X)
        side = np.cross(X,axis)
        m.throat("vent",p,-X,axis,[(-.69,.15),(-.44,.30),(-.235,.318),(-.109,.283),(-.025,.255),
                 (.014,.22),(.013,.178),(-.017,.152),(-.083,.123),(-.109,.075),(-.125,.038)],
                 32,lobes=6,depth=.061)
        for j in (-1,0,1):
            # A comb of vanes sprouts outside the pulse jets, splayed radially.
            p0 = p+.14*X+.22*axis+.136*j*side
            tip = p.copy()
            tip[0] = LO[0]+.078*abs(j)+.038*i
            tip += axis*(.98+.19*cos(i*2+j))+.29*j*side
            q = path(p0,p0-.84*X+.14*axis,tip+.49*X-.60*axis+.12*side,tip,16)
            t = np.linspace(0,1,len(q))
            r = .014+.076*(1-t)+.047*sin(pi*t)**2
            m.strand("veil",q,r,9,ref=side,flat=.48 if j else .83,ripple=.08)
            if i==0 and j==0:
                ps = m.parts[-1].v
                ps[:,0] += (LO[0]-ps[:,0].min())*np.clip((p[0]-ps[:,0])/1.4,0,1)
        m.group = "body"
        start = p+.06*X+.205*axis
        tip = p+1.84*X+.81*axis
        m.spire("drive.flexor",[tip,tip-.93*X-.04*axis,start+.61*X+.19*axis,start],.154,
                10,15,tip=.56,ref=side,flat=1.1,ripple=.07)
    for i in range(4):
        n = NODE["hp_rcs_%d"%i]
        p = from_game(n["translation"])+from_game(rot(n)@n["extras"]["mouths"][0])
        axis = normalize(from_game(rot(n)@n["extras"]["mouth_dir"]))
        # Six-lobed chitin socket, recessed shoulder, standing lip and return bore.
        m.throat("siphon",p,axis,X,[(-.43,.11),(-.29,.233),(-.15,.241),(-.101,.229),
                 (-.072,.207),(-.069,.167),(-.043,.157),(-.022,.148),(-.008,.122),
                 (.025,.114),(.038,.096),(.036,.073),(.0,.065),(-.072,.054),(-.091,.031)],
                 30,lobes=6,depth=.078)


def landmarks(m):
    # Radial, fibrous tear pads and paired boarding valves knit the new
    # carapace to the existing asymmetric hard points.
    for i in range(6):
        n = NODE["hp_breach_%d"%i if i<4 else "hp_board_%d"%(i-4)]
        p = from_game(n["translation"])
        axis = normalize(p-p[0]*X)
        profile = [(-.68,.19),(-.48,.385),(-.285,.42),(-.127,.316),(-.067,.242),
                   (-.032,.209),(.0,.177),(.018,.135),(-.044,.106),(-.068,.036)]
        m.throat("vulnus" if i<4 else "boarding.valve",p,axis,X,profile,24,1.34,6,.079)
    if not m.stalker:
        # Armoured belly seam. The foremost keel scale owns the lower bound.
        for j,x in enumerate([4.43,3.35,2.23,1.03,-.16,-1.32,-2.44,-3.48]):
            p = host(m,x,pi,.14)
            h = .295 if j==1 else .204
            vv = m.bulb("keel",p,[.76,.31,h],16,13,4,.084)
            if j==1 or vv[:,2].min() < LO[2]:
                vv[:,2] = p[2]+(vv[:,2]-p[2])*((p[2]-LO[2]-(0 if j==1 else .043))/(p[2]-vv[:,2].min()))


def chambers(m):
    # The thin liner faces inward. The body remains closed behind each
    # weapon. The interior display can remove the cover without plane cuts.
    m.zone = "skin"
    m.surface("peritoneum",host(m,np.linspace(-5.18,5.83,46)[:,None],angles(50)[None,:],-.195),invert=True)
    m.zone = "bonefr"
    for i,x in enumerate([5.45,4.7,3.9,2.3,1.2,.1,-1.6,-2.6,-3.6,-4.6]):
        a = angles(40)[:,None]
        w = .099 if i<8 else .069
        q = angles(8)[None,:]
        xx = x+.055*cos(3*a+i)+w*cos(q)
        m.surface("F%d"%i,host(m,xx,a,-.343+w*sin(q)),closed=True)
        for s in (-1,1):
            t = np.linspace(0,1,13)
            xx = x+.28*sin(t*4+i*.3)
            m.strand("intercostal",host(m,xx,s*(.27+2.61*t),-.465),.062+.026*sin(t*pi),8,ref=X,flat=.74)
    m.zone = "septum"
    for j,z in enumerate((-.94,.725)):
        xs = np.linspace(-3.00 if not j else -3.46,5.37,35)
        a = angles(16)[None,:]
        w = np.interp(xs,stations[:,0],stations[:,1])-.39
        b = np.interp(xs,stations[:,0],stations[:,2 if j else 3])
        w *= np.sqrt(np.maximum(.032,1-(z/(abs(b)-.20))**2))
        y = w[:,None]*cos(a)
        grid_z = z+.12*sin(a)+.075*cos(3*xs[:,None]+y*1.6)
        rings = np.stack([np.broadcast_to(xs[:,None],y.shape),y,grid_z],-1)
        m.surface("septa",rings,ends=[rings[0].mean(0)-.15*X,rings[-1].mean(0)+.28*X])
    # Each organ has a lobed outer sac, three embracing bones, a collecting
    # duct and a cluster of seven deep, tapered brood cells on its cut face.
    def room(name, zone, p, size, phase):
        m.zone, m.group = zone, name
        m.rooms.append(name)
        p, size = np.array(p),np.array(size)
        m.bulb(name,p,size,18,12,5,.108)
        for j in range(3):
            a = angles(16)[:,None]
            q = angles(6)[None,:]
            k = (j-1)*.43
            r = sqrt(1-k*k)*(.92+.062*cos(a*5+phase))+.093*cos(q)
            rings = np.stack([k+.105*sin(q)+.11*cos(2*a+phase),r*cos(a),r*sin(a)],-1)
            m.zone = "bonefr"
            m.surface(name+".strut",p+size*rings,True)
        m.zone = "tissue"
        for j in range(7):
            a = j*TAU/6+phase
            delta = 0 if j==6 else .413
            dx,dz = delta*cos(a), delta*sin(a)
            anchor = p+size*np.array([dx,-sqrt(1-delta**2)*.94,dz])
            cell = min(size[0],size[2])*.192
            m.throat(name+".crypt",anchor,-Y,Z,np.array([(-.53,1.06),(.31,1.),(.64,.82),(.53,.61),(-.19,.48)])*cell,
                     8,oval=1.1,lobes=3,depth=.06)
        m.zone = "vein"
        t = np.linspace(0,1,17)
        m.strand(name+".duct",p+size*np.c_[2*t-1,.25*sin(7*t),.92*sin(pi*t)**.83],.054,8,ref=Y)
    for s, suffix in ((1,"p"),(-1,"s")):
        room("bile_gland_"+suffix,"gland",[5.,s,-.15],[.65,.5,.5],s)
        for i,x in enumerate([2.54,-.14,-2.66]):
            room("bile_store_%d%s"%(i+1,suffix),"gland",[x,s*(1.25-.2*i),-.4],[.55-.05*i,.42,.38],i+s)
        room("regrowth_"+suffix,"organ",[-2.7,s*.79,.48],[.5,.33,.29],s+.8)
    for i,(name,zone,center,size) in enumerate([
        ("ganglion","ganglion",[4.1,0,1.],[.55,.45,.35]),
        ("ram_muscle","organ",[1.8,0,1.30],[2.3,.5,.32]),
        ("heart_vat","vat",pos("hp_core"),[.95,.75,.65]),
        ("gut_fore","gut",[2.8,0,-.92],[1.5,.85,.49]),
        ("gut_aft","gut",[-1.6,0,-.7],[1.2,.8,.45]),
        ("mane_muscle","organ",[-2.2,0,.83],[.85,.4,.24]),
        ("pulse_bladder","engroom",[-4.35,0,0],[.65,.55,.45])]):
        room(name,zone,center,size,i)
    m.zone,m.group = "vein","vascular"
    for s in (-1,1):
        for j in range(4):
            t = np.linspace(0,1,31)
            p = host(m,5.38-10.16*t,s*(.48+.617*j+.19*sin(11*t+j)), -.48-.05*sin(j+t*20))
            m.strand("aorta",p,.049+.049*sin(pi*t)**.7,7,ref=Z,ripple=.079)


TEARS = [(-4.77,-3.16,.22),(4.28,5.53,-.43)]

def finish(m):
    weld_blades(m)
    # Duct each paired gland down to the lower septum.
    m.zone,m.group = 'vein','vascular'
    for i,x in enumerate(SACS):
        for side in (-1,1):
            start=np.array([x,side*(1.25-.2*i),-.53])
            end=np.array([x+.17,side*(.96-.17*i),-1.01])
            m.strand("bile.duct",path(start,start-.25*Z,end+.15*X,end,8),.082,9)
    # Ease the plate heels into each socket and clear the two aft RCS bores.
    for i in range(6):
        c = pos('turret_%d'%i)
        d = normalize(muzzle(i)-c)
        for p in m.parts:
            if p.zone!='shell' or p.group.startswith('sac') or p.name=='mantle':
                continue
            v=p.v
            z=(v-c)@d
            r=np.linalg.norm(v-c-z[:,None]*d,axis=1)
            q=np.clip((1.34-r)/.40,0,1)*np.clip((z+.70)/.38,0,1)
            v-=.68*q[:,None]*np.maximum(z-.095,0)[:,None]*d
    for i in range(4):
        n=NODE['hp_rcs_%d'%i]
        o=from_game(n['translation'])+from_game(rot(n)@n['extras']['mouths'][0])
        d=normalize(from_game(rot(n)@n['extras']['mouth_dir']))
        for p in m.parts:
            if p.zone!='shell' or p.name=='siphon':continue
            z=(p.v-o)@d
            r=np.linalg.norm(p.v-o-z[:,None]*d,axis=1)
            if i in (1,3):
                f=np.clip((.67-r)/.40,0,1)*np.clip((1.-z)/.4,0,1)
                p.v[:]-=(f*.74*np.maximum(z+.17,0))[:,None]*d
            # Retreat the shoulder over the entire aperture. Preserve the
            # plate thickness by translating both sides of its local rim.
            if p.name not in ('mantle','costal.9'):
                t=np.clip((.62-r)/.32,0,1)
                recess=(.103 if i in (0,2) else .065)*t*t*(3-2*t)
                p.v[:]-=(recess*np.clip((.8-abs(z))/.25,0,1))[:,None]*d

SAC_N = 36
RIM = 6

def skin_weights(p,vertices,i):
    # Mirror flank_rig.separate: nearest projected rim vertex and cubic ease.
    c = pos('turret_%d'%i)
    d = normalize(muzzle(i)-c)
    rim = p.v[SAC_N*RIM:SAC_N*(RIM+1)]
    def dist(v):
        a = v[:,None,:]-rim
        return np.linalg.norm(a-(a@d)[:,:,None]*d,axis=2).min(1)
    reach=dist(p.v[SAC_N*RIM:]).max()
    t=np.clip((dist(vertices)/reach-.06)/.84,0,1)
    return np.where((vertices-c)@d<.33,0.,t*t*(3.-2.*t))

def build(K):
    """Kit entry. The split at the fixed rim is deferred to export7."""
    import bpy
    import kit
    import interior_kit, sys
    if kit._KITS not in sys.path:
        sys.path.append(kit._KITS)
    from chorus import plates
    kit.MATS.update(plates.MATERIALS)
    kit.MATS.update(maw_amber=((0.99, 0.53, 0.11), 1.5),
                    maw_amber_wet=((0.64, 0.25, 0.038), 0.51))
    from collections import defaultdict
    m = Model('b_razor').build()
    K.hull_sections = [(x,w,w,b,t) for x,w,t,b in stations[::-1]]
    K.hull_rounded = True
    K.p_top, K.p_bot, K.wobble = 2.,1.9,None
    # The authored hoops, septa and crypts replace automatic room dressing.
    K.interior_kit_off = True
    def split_part(part,mask):
        parts=[]
        for sel in (~mask,mask):
            sf=part.f[sel]
            used,remap=np.unique(sf.ravel(),return_inverse=True)
            parts.append(part._replace(v=part.v[used],f=remap.reshape(-1,3),uv=part.uv[sel]))
        return parts
    buckets = defaultdict(list)
    for p in m.parts:
        inside = p.zone!='shell'
        group = 'hull'
        mat = 'flesh'
        if inside:
            mat = 'organ' if p.zone=='skin' else p.zone
            group = p.zone
        elif p.group.startswith('sac') or p.name=='mantle':
            mat='carapace'
        elif p.name=='siphon':
            mat='carapace_joint'
        elif p.name=='mane':
            group='T1'
            mat='carapace'
        elif p.group.startswith(('M','E')):
            group = p.group
            if p.name=='vent':
                require(len(p.v)==11*32+2,'vent profile')
                outer,bore=split_part(p,(p.f>=7*32).all(axis=1))
                buckets[group,'tissue',False].append(outer)
                buckets[group,'bile',False].append(bore)
                continue
            if p.name.startswith('gland.'):
                mat = 'maw_amber'
            else:
                mat = 'bone' if p.name=='fang' else 'tissue'
        elif p.name.startswith(('scapula','costal','sternite','sickle','blade','keel','root.')):
            mat = 'carapace_joint'
        elif p.name not in ('mantle','costal.9'):
            mat = 'hide'
        buckets[group,mat,inside].append(p)
    def field(mesh,name,values,integer=False):
        a = mesh.attributes.new(name,'INT' if integer else 'FLOAT','POINT')
        a.data.foreach_set('value',np.array(values,dtype='i' if integer else 'f'))
    for (group,mat,inside),parts in buckets.items():
        offsets=np.cumsum([0]+[len(p.v) for p in parts[:-1]])
        v=np.vstack([p.v for p in parts])
        f=np.vstack([p.f+k for p,k in zip(parts,offsets)])
        role = 'interior' if inside else 'hull' if group in ('hull','T1') else 'mount'
        name=CODE+'_hull' if group=='hull' and mat=='carapace' else group+'_'+mat
        ob=K._obj(name,v.tolist(),f.tolist(),mat,inside=inside,smooth=True,grp=group,role=role,recalc_normals=False)
        me=ob.data
        require(len(me.vertices)==len(v) and len(me.polygons)==len(f) and not me.validate(clean_customdata=False),name)
        if inside:
            interior_kit.box_uv(ob,interior_kit.TILE*L)
            ob['interior_kit']=3
            ob['wreck_skin_ratio']=.195/L
            K.inside.append(dict(kind='note',name=group,note='Modeled organ tissue, hoops, lining and ducts'))
            continue
        if group!='hull':
            ob['machine']=1
            ob['part_kind']='engine' if group.startswith('E') else 'gun'
        if group in ('hull','T1'):
            K.mass(name,ob,'Layered chitin' if mat in ('carapace','carapace_joint') else 'Living mantle and flank muscles')
        region=np.zeros(len(v),int)
        mouth=np.zeros(len(v))
        body=name==CODE+'_hull'
        if body:
            require(parts[0].name=='mantle' and len(parts)==7,'C11 loft')
            ob['grown_shell']='C1+A3b'
            # The closed carapace already has an authored inner membrane.
            # Only open cut edges should acquire wall geometry.
            wall=ob.modifiers.new(name='skin',type='SOLIDIFY')
            wall.thickness=.15
            wall.offset=-1.
            wall.use_rim=True
            wall.use_rim_only=True
            tags=np.zeros(len(v),int)
            tags[:len(m.blade_ids)]=m.blade_ids
            field(me,'dorsal_spine_id',tags,True)
            for i,(p,k) in enumerate(zip(parts[1:],offsets[1:])):
                require(p.group=='sac%d'%i,'sac ordering')
                region[k+SAC_N*RIM:k+len(p.v)-2]=i+1
                region[k+len(p.v)-1]=i+1
                mouth[k+SAC_N*16:k+SAC_N*17]=.50
                mouth[k+len(p.v)-1]=1.
                seat=bpy.data.objects.new('flank_sac_seat_%d'%(i+1),None)
                K.coll.objects.link(seat)
                c=pos('turret_%d'%i)
                seat.location=tuple(c)
                seat['flank_sac']=i+1
                seat['flank_normal']=normalize(muzzle(i)-c).tolist()
            field(me,'flank_sac_region',region,True)
        plate=float(mat in ('carapace','carapace_joint','bone'))
        x,y,z=v.T
        bands=.5+.5*cos(5.32*x+.62*y+.71*z)
        if body:
            plate=np.clip((z+.20)*1.5,0.,1.)*(region==0)
        masks=dict(tone=.28+.38*plate+.09*bands,progress=(x-LO[0])/L,ridge=plate*bands,
                   damp=.36+.12*(1.-plate),sac_skin=(region>0),sac_mouth=mouth,plate=plate,
                   seam=(1.-plate)*bands**2,pore=np.maximum(mouth,float(mat=='hide')*bands),bio=.42*mouth)
        for key,val in masks.items():
            field(me,'scute_'+key,np.broadcast_to(val,(len(v),)))
        for material in me.materials:
            shader=material.node_tree.nodes.get('Principled BSDF')
            shader.inputs['Metallic'].default_value=0.
            if mat not in ('maw_amber','bile'):
                shader.inputs['Emission Strength'].default_value=0.
    K.mark('body','hull',['ridge','fold','pore'])
    K.mark('hide','plate',['pad','pore'])
    for fid,slot,weapon,muzzles in [
            ('T1','T','tendril',[p.v[-1] for p in m.parts if p.name=='mane'][:6]),
            ('M1','F','tendril',[pos('hp_w1_tendril_F_0')]),
            ('M2','F','bioplasma',[pos('hp_w2_bioplasma_F_0')])]:
        # The six temporary slot-0 crest ties are replaced by fitted SacAim mouths at export.
        sac=slot=='T'
        typ='tendril' if sac else 'throat'
        tips=[tuple(p) for p in muzzles]
        p=tips[0]
        r=.15 if sac else .52
        K.features.append(dict(id=fid,kind='gun',what=typ,count=len(tips),pos=p,aim=(0,0),slot=slot,
                               weapon=weapon,src='picture',note='B21-HYBRID',muzzle=tips,normal=(1,0,0),fixed=True,inv=[typ]))
        K.fitdata.append(dict(id=fid,kind='gun',slot=slot,pivot=p,up=(0,0,1),mount='spinal',ring=p,rest_yaw=0.,
                              reach=.8,band=(0,),muzzles=tips,cal=r,hous_r=r,rest_pitch=0.,lanes=[],aim=(1,0,0),bore=r))
        K.built.append(dict(id=fid,kind='gun',type=typ,inv=[typ],shaped=True,detailed=True,subs=['lip','gland','muscle']))
    for name,n in NODE.items():
        if not name.startswith('hp_') or name.startswith('hp_w'):continue
        ex=n['extras']
        p=pos(name)
        if ex['kind']=='engine':
            fid=ex['engine']
            r=L*ex['radius']
            dims={k:ex[k]*L for k in ('width','height','inner_r','recess')}
            K.features.append(dict(id=fid,kind='engine',what='pulse vent',count=1,pos=tuple(p),exit=tuple(p),radius=r,
                                   aim=(180,0),src='picture',note='Veiled pulse vent',shape='vent',aspect=ex['aspect'],inv=['vents'],**dims))
            K.fitdata.append(dict(id=fid,kind='engine',cones=[dict(apex=tuple(p),dir=(-1,0,0),r0=r,half=12,length=3.19)]))
            K.built.append(dict(id=fid,kind='engine',inv=['vents'],shaped=True,detailed=True,subs=['vent','veil','muscle']))
            continue
        kw={}
        if ex['kind']=='rcs':
            kw.update(mouths=[tuple(p+from_game(rot(n)@q)) for q in ex['mouths']],
                      mouth_dir=tuple(normalize(from_game(rot(n)@ex['mouth_dir']))),radius=ex['radius']*L)
        K.point(ex['kind'],name,p,side=ex.get('side',''),section=ex.get('section',''),**kw)
    K.armour('Chitin and muscle',.195,'Overlapping pointed scutes above the inner membrane')
    K.break_line('B-1',3.,'Forebrain',path=[(3.3,6.),(3.3,2.6),(2.7,1.4),(3.25,.3),(2.75,-.8),(3.2,-1.7),(2.8,-2.6),(2.8,-6.)])
    K.break_line('B-2',-.6,'Heart',path=[(-.3,6.),(-.3,2.5),(-.85,1.4),(-.45,.2),(-.9,-.9),(-.35,-2.5),(-.35,-6.)])
    for j,(a,b,h) in enumerate(TEARS):
        K.break_line('D%d'%j,(a+b)/2,'Local membrane split',path=[(a,h),(b,h)],kind='long')
    K.colour('Satin olive chitin, dark muscle seams',7.33,-7.18,'Entire ship')
    K.change('B21-HYBRID','Twin Astra maws and segmented mantle with staggered Opus lames and six dorsal blades')
    bpy.context.view_layer.update()
    body=K.coll.objects[CODE+'_hull']
    require(body.get('grown_shell')=='C1+A3b' and body.data.attributes.get('flank_sac_region') is not None,'missing carapace')
    print('[3018] %s %s armour | %d welded blades, six fluted sac regions'%(CODE,body['grown_shell'],len(BLADES)),flush=True)


def weld_blades(m):
    """Replace six dorsal 4 by 2 patches with continuous swept shell strips."""
    host=m.parts[0]
    blades=[p for p in m.parts if p.name.startswith('blade.')]
    n=84
    stations_x=[65,52,46,39,28,22]
    keep=np.ones(len(host.f),bool)
    vertices=[host.v]
    labels=[np.zeros(len(host.v),int)]
    faces=[]
    uvs=[]
    for index,(j,blade) in enumerate(zip(stations_x,blades)):
        for x in range(j-2,j+2):
            for a in (-1,0):
                k=2*(x*n+a%n)
                keep[k:k+2]=False
        border=[(2,0),(2,1),(1,1),(0,1),(-1,1),(-2,1),(-2,0),(-2,-1),(-1,-1),(0,-1),(1,-1),(2,-1)]
        root=np.array([(j+dx)*n+dy%n for dx,dy in border])
        ids=np.arange(len(blade.v))+sum(map(len,vertices))
        vertices.append(blade.v)
        labels.append(np.full(len(blade.v),index+1))
        strip,chart=grid(2,12,False)
        faces.append(np.r_[root,ids[:12]][strip[:24]])
        uvs.append(chart[:24])
        # Drop the bottom fan. The barrel and distal fan share the new rim.
        mask=~(blade.f==len(blade.v)-2).any(1)
        faces.append(ids[blade.f[mask]])
        uvs.append(blade.uv[mask])
    f=np.vstack([host.f[keep]]+faces)
    used,remap=np.unique(f.ravel(),return_inverse=True)
    m.blade_ids=np.concatenate(labels)[used]
    m.parts[0]=host._replace(v=np.vstack(vertices)[used],f=remap.reshape(-1,3),uv=np.vstack([host.uv[keep]]+uvs))
    m.parts=[p for p in m.parts if not p.name.startswith('blade.')]
