# The neutral paint stack: the station, the shipyard and their wrecks (issues 2486 and 2924 run 7). A faction stack like the six
# ship stacks, run by the same shared machinery (tools/blender/kits/shared/paint_stack.py run(): masks baked from the prop's own
# geometry, per-plate value steps, rivet rows on real plate edges, scuffs, grime and runoff in real recesses, edge wear to bare
# metal, decals placed by ray cast, baked to unique hull and parts atlases). Board, Dec 4 2026 run 7 brief (Ryan 20:12 UTC: "one
# model, not faked with paint"): the station and yard wear the ships' own hull finish, at the same scale, in a neutral metal
# darker than bone that sits between the factions. No tiled trim swatch stands in for the finish any more.
#
# Sizes are in reference ship lengths. shared/prop_finish.py scales a prop by 1 / REF_LENGTH before the bake, so a rivet, a
# scuff or a grime streak on the yard has the world size it has on a Sunward battleship (V17_37, 37 world units), and the
# yard and the ship beside it read at one scale (R362).
#
# R549 (ships.md section 0 item 18): paint never draws a structural line with no geometry under it. This stack draws no panel
# grid: plates are the modelled pieces (each mesh island takes its own value step), seams are their real gaps (baked occlusion),
# and the painted rivet rows sit only in the band along real plate edges (the bevel mask).
import os, sys, json, math
import numpy as np
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
SHARED = os.path.normpath(os.path.join(HERE, '..', 'shared'))
if SHARED not in sys.path: sys.path.insert(0, SHARED)
from paint_colors import lin, lin_raw

FACTION = 'neutral'
REF_LENGTH = 37.0        # world units per stack length: the Sunward battleship V17_37, the yard's comparison hull
AUTHORED_LOOK = True     # the game shows these maps as baked (look.gd authored_look), like every rebuilt ship
# Issue 2924 r7c: the normal map carries the rounding of the kit's real modelled edges (plates, laps, welds, recess lips) at
# the stack's own edge radius, so 4096 atlases keep relief from the geometry, never from added noise.
EDGE_ROUND = .0018
AUTHORED_EXTRAS = dict(rim=.10, rim_tint=.16, ao_light=.45)
SOFT_RIM = True

# ------------------------------------------------------------------------------------------------------------ colours
# (dark, light) sRGB show-tones: the tone a face shows at the battle camera, face-on to the key. A neutral worked steel: warm
# grey, well darker than the old pale bone yard (run 6), between Sunward black iron (about 100 at its stepped light end) and the
# Meridian steel-blue (about 84,93,110 stepped), with no hue of either. Families step in value only (R237).
CONCEPT = dict(
    plate=((58, 56, 53), (124, 120, 114)),        # the main plating
    plate_dark=((46, 45, 42), (104, 101, 96)),   # a darker cast plate family (deck plates, armour laps)
    frame=((50, 49, 46), (112, 109, 103)),       # structural members: posts, beams, trusses
    worked=((62, 61, 58), (132, 129, 123)),    # bare worked steel: fasteners, rails, pipe, fittings (finish, not paint, differs)
    recess=((14, 14, 13), (40, 39, 36)),        # recessed fields, liners, port frames
    wear=((150, 147, 141), (176, 172, 165)),   # dulled bright steel at worn edges (a wear tone, never a plate tone)
    grime=((12, 11, 10), (24, 22, 20)),        # soot and grime in real recesses
    hazard=((112, 78, 24), (150, 108, 36)),    # worn amber hazard paint (a marking, small panels only)
    stencil=((178, 174, 164), (204, 200, 190)),  # off-white stencil ink (decals)
    scorch=((14, 12, 11), (34, 30, 27)),       # the wreck's burnt plating, from the wound contract below
    heat=((44, 30, 22), (70, 48, 34)),         # heat-tinted steel behind a burn
)
CAP = (142, 138, 131)    # no plate is ever brighter than this; worn edges may reach the wear tones


def pair(k):
    lo, hi = CONCEPT[k]
    return lin(lo), lin(hi)


CAP_LIN = lin(CAP)
BARE = lin(CONCEPT['wear'][1])
GRIME = lin(CONCEPT['grime'][0])
RUST = RUST_DARK = GRIME     # never rust: every zone's rust is 0

# ------------------------------------------------------------------------------------------------------------ the layers
SCALE = 1.0
LAYERS = dict(
    ao_short=.004, ao_long=.025, edge_radius=.0018, edge_gain=24.0,
    side_dark=.14, grain_scale=300.0, mottle_scale=36.0, grain=.15,
    rough=.42, metal=.45, wear=1.0, grime=.50, ao_dark=.88, red_tone=0.0,
    parts_ao_dark=.80, recess_streaks=1.2,
    rough_floor=.18, bare_roughness=.16, rough_grain=.18, coat_roughness=.30,
    cavity_roughness=.30, scuff_roughness=.38, mottle_range=.10, plate_tone_range=.20,
    colour_grain=0.0,
    cavity_pow=1.5, wear_lo=.24, wear_hi=.50,
    scuff=.32, scuff_size=.050,
    rivets=1, rivet_pitch=.011, rivet_band=(.0012, .0040),      # the rows sit in the band along real plate edges
    parts_patchwork=1.0,
    trim_size=dict(stripes=.030), trim_aspect=dict(stripes=1.0),
    streak_scale=4.0, streak_stretch=60.0, rust_blot=26.0,
    # grime gathers low and in sheltered places; there is no engine on a yard, so no soot toward a stern
    grime_z=(-.20, -.06), soot_x=(-9.0, -8.9), soot_aft=0.0,
    wear_scale=50.0, wear_patch=3.0, bump_distance=.0010, bump_strength=.55, panel_relief=0.0,
)


def hull_bump_distance(length_world):
    return LAYERS['bump_distance'] * 1.2


_Z = dict(
    nplate=dict(rust=0, grime=.50, patchwork=1.0, rough=.38, metal=.40, wear=1.05),
    nplate2=dict(rust=0, grime=.60, patchwork=1.0, rough=.60, metal=.30, wear=.80),
    nframe=dict(rust=0, grime=.55, patchwork=1.0, rough=.34, metal=.50, wear=1.15, handling_wear=.30),
    nworked=dict(rust=0, grime=.40, patchwork=1.0, rough=.20, metal=.88, wear=1.30, handling_wear=.50, rivets=0),
    ndark=dict(rust=0, grime=.25, patchwork=0, rough=.86, metal=.10, wear=.10, scuff=.05, rivets=0),
    nhazard=dict(rust=0, grime=.50, patchwork=1.0, rough=.58, metal=.20, wear=1.40, trim=('stripes',), trim_amount=.95),
)
_BASE = dict(nplate='plate', nplate2='plate_dark', nframe='frame', nworked='worked', ndark='recess', nhazard='hazard')
ZONES = dict(_Z)
for _k, _z in ZONES.items():
    lo, hi = pair(_BASE[_k])
    _z['lo'] = tuple(min(a, c) for a, c in zip(lo, CAP_LIN)); _z['hi'] = tuple(min(a, c) for a, c in zip(hi, CAP_LIN))
ZONE_BY_KIND = {}
FALLBACK = 'nplate'
MODULE_TONES = dict(body=1.0, cast=.92, machinery=1.04)
HULL_FAMILIES = ('body', 'cast')
PART_FAMILIES = dict(machinery='machinery')
SURFACE_DUTIES = dict(nplate='panel', nplate2='panel', nframe='band', nworked='edge', ndark='recess', nhazard='panel')

# The kits' zone names (hegemony_station/parts.py and neutral_shipyard/layout.py) to the stack's zones.
KIT_ZONES = dict(
    plate='nplate', lap='nplate', access='nplate', frost='nplate', stencil='nplate',
    plate2='nplate2', deck='nplate2', rack='nplate2',
    frame='nframe', trim='nframe', edge='nframe', port_frame='ndark',
    weld='nworked', fastener='nworked', bare_metal='nworked', pipe='nworked', plant='nworked',
    recess='ndark', liner='ndark',
    hazard='nhazard',
    # Burnt kit parts are plain metal here: their darkening comes only from the wound contract's burn
    # (prop_finish.set_scorch, faction_looks.json "_neutral"), never from a scorch paint zone (R402, R416).
    scorch='nplate2', scar='nworked', oxide='nplate2', heated_steel='nworked',
)
# The zones a kit puts on its big plated surfaces go on the hull atlas; frames and fittings on the parts atlas.
HULL_ZONES = frozenset(('nplate', 'nplate2', 'nhazard'))


def authored_panel_mesh(obj):
    """every piece the kits build is a modelled plate or member: each mesh island is one real plate"""
    return True


def panel_nodes(c, col, amount, families=None, cells=None):
    """R549: no painted seam. Each modelled plate (mesh island) takes its own value step; the real gaps between plates are dark
    from the baked short occlusion, and nothing is drawn where the model has no joint."""
    from paint_stack import node, math_, mulc, ramp
    nt = c.nt
    island = c.geo.outputs['Random Per Island']
    c.plate_rand = island
    # two-sided step around the zone tone: some plates a cast darker, some a little brighter (no plate above the cap)
    step = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', island, .55), LAYERS['plate_tone_range'] * 2)
    col = mulc(nt, col, math_(nt, 'ADD', 1.0, step))
    # the real seams and seats: short occlusion darkens the gaps between modelled plates a step further
    gap = math_(nt, 'MULTIPLY', ramp(nt, c.ao, .985, .80), .42)
    col = mulc(nt, col, math_(nt, 'SUBTRACT', 1, gap))
    return col, None


# ------------------------------------------------------------------------------------------------------------ the wound contract
def wound():
    """the neutral metal wound (godot/fx/faction_looks.json "_neutral"): the same fields the game's MARK and wreck shaders read"""
    d = json.load(open(os.path.join(REPO, 'godot', 'fx', 'faction_looks.json'), encoding='utf-8'))
    return d['_neutral']['wound']


# ------------------------------------------------------------------------------------------------------------ lights
GLOW = ('glass_dark', 'glass_warm', 'glass_cold', 'lamp_cold', 'lamp_work', 'lamp_red', 'lamp_amber', 'lamp_task', 'glow', 'lens')
GLOW_HULL = ()
RUNNING_LIGHTS = None


def glow_material(zone, hull=False):
    """the kits' own lens and lamp materials stay: the kit built them with the light's colour and strength"""
    m = bpy.data.materials.get(zone)
    if m is None:
        m = bpy.data.materials.new(zone); m.use_nodes = True
        b = m.node_tree.nodes['Principled BSDF']
        b.inputs['Base Color'].default_value = (.03, .03, .03, 1); b.inputs['Emission Color'].default_value = (.9, .8, .6, 1)
        b.inputs['Emission Strength'].default_value = .5
    m['ps_glow'] = 1; m['rim_soft'] = 1
    return m


# ------------------------------------------------------------------------------------------------------------ insides
INSIDE = lin(CONCEPT['recess'][1])


def inside_material(room, trim=False):
    m = bpy.data.materials.new(f'ps_inside_{room}'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = (*INSIDE, 1); b.inputs['Roughness'].default_value = .85; b.inputs['Metallic'].default_value = .2
    m['ps_inside'] = 1
    return m


# ------------------------------------------------------------------------------------------------------------ decals
# Off-white stencils and worn amber marks, the yard's handling paint: bay numbers, lift and hatch stencils, clearance ticks,
# docking chevrons. Placed by the shared ray cast on the prop's own plates (x is the station along the long axis from +x to -x).
DECAL_CELLS = 3      # 0 bay number, 1 lift stencil, 2 clearance ticks, 3 docking chevrons, 4 service stencil, 5 hazard bracket
DECALS = [
    dict(name='bay number', cell=0, face='side', x=(.30, .34, .26, .40), z=(.30, .80), w=.050, h=.024, alpha=.86, min_facing=.85, min_room=.55),
    dict(name='bay number aft', cell=0, face='side', x=(.70, .66, .74, .62), z=(.30, .80), w=.050, h=.024, alpha=.86, min_facing=.85, min_room=.55),
    dict(name='lift stencil', cell=1, face='side', x=(.50, .46, .54, .42, .58), z=(.20, .70), w=.026, h=.010, alpha=.80, min_facing=.85, min_room=.55),
    dict(name='clearance ticks', cell=2, face='top', x=(.20, .25, .30, .35), y=(.10, .14, .18, -.10, -.14), w=.040, h=.006, alpha=.80, min_facing=.85, min_room=.5),
    dict(name='docking chevrons', cell=3, face='top', x=(.50, .45, .55, .60, .40), y=(0.0, .02, -.02, .05, -.05), w=.040, h=.026, alpha=.82, min_facing=.85, min_room=.55),
    dict(name='service stencil', cell=4, face='side', x=(.15, .20, .80, .85), z=(.25, .75), w=.024, h=.010, alpha=.78, min_facing=.85, min_room=.55),
    dict(name='hazard bracket', cell=5, face='top', x=(.75, .80, .70, .65), y=(.08, -.08, .12, -.12), w=.030, h=.020, alpha=.80, min_facing=.85, min_room=.5),
]


def _srgb(lin_rgb):
    c = np.clip(np.asarray(lin_rgb, np.float64), 0, 1)
    return np.where(c <= .0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - .055)


def decal_atlas(res=1536, code=None):
    """RGBA 0..1, row 0 at the top; drawn here (own work, CC0): worn stencils, never fresh paint"""
    sys.path.insert(0, os.path.join(HERE, '..', 'voidsworn'))
    c = res // DECAL_CELLS; A = np.zeros((res, res, 4), np.float32)
    rng = np.random.default_rng(2924)
    ink = _srgb(lin(CONCEPT['stencil'][1])); amber = _srgb(lin(CONCEPT['hazard'][1]))
    y, x = np.mgrid[0:c, 0:c]; u = x / c; v = y / c

    def put(cell, mask, col):
        cx, cy = cell % DECAL_CELLS, cell // DECAL_CELLS; sl = (slice(cy * c, cy * c + c), slice(cx * c, cx * c + c))
        a = A[sl]; m = mask.astype(np.float32) * (0.80 + 0.20 * rng.random(mask.shape))
        a[..., :3] = np.where(m[..., None] > 0, col, a[..., :3]); a[..., 3] = np.maximum(a[..., 3], m)

    def digit(ch, x0, w, y0, h, t):
        seg = {'0': 'abcdef', '1': 'bc', '2': 'abged', '3': 'abgcd', '4': 'fgbc', '5': 'afgcd', '6': 'afgedc', '7': 'abc',
               '8': 'abcdefg', '9': 'abcdfg'}
        m = np.zeros(u.shape, bool); x1 = x0 + w; y1 = y0 + h; ym = y0 + h / 2
        def hb(yy): return (np.abs(v - yy) < t / 2) & (u > x0 + t * .3) & (u < x1 - t * .3) & (np.abs(u - (x0 + w / 2)) > t * .35)
        def vb(xx, ya, yb): return (np.abs(u - xx) < t / 2) & (v > ya + t * .3) & (v < yb - t * .3) & (np.abs(v - (ya + yb) / 2) > t * .35)
        s = dict(a=lambda: hb(y0 + t / 2), g=lambda: hb(ym), d=lambda: hb(y1 - t / 2), f=lambda: vb(x0 + t / 2, y0, ym),
                 b=lambda: vb(x1 - t / 2, y0, ym), e=lambda: vb(x0 + t / 2, ym, y1), c=lambda: vb(x1 - t / 2, ym, y1))
        for k in seg[ch]: m |= s[k]()
        return m
    # 0 bay number: two stencil digits in a frame
    num = digit('0', .16, .30, .14, .62, .085) | digit('4', .54, .30, .14, .62, .085)
    num |= (np.abs(v - .88) < .025) & (np.abs(u - .5) < .42)
    put(0, num, ink)
    # 1 lift stencil: two lines of stencil blocks and a boxed arrow
    st = np.zeros((c, c), bool)
    for y0, n in ((.25, 6), (.55, 4)):
        xx = .06
        for k in range(n):
            wb = .05 + .06 * rng.random(); st |= (u > xx) & (u < xx + wb) & (np.abs(v - y0) < .08) & (np.mod((u - xx) * 60, 1.0) < .8)
            xx += wb + .025
    st |= (np.abs(u - .82) < .11) & (np.abs(v - .40) < .22) & ~((np.abs(u - .82) < .08) & (np.abs(v - .40) < .18))
    put(1, st, ink)
    # 2 clearance ticks: a dashed line with a tick every third dash
    tk = (np.abs(v - .5) < .10) & (np.mod(u * 7, 1.0) < .62)
    tk |= (np.abs(np.mod(u * 7 / 3, 1.0) - .1) < .03) & (np.abs(v - .5) < .38)
    put(2, tk, ink)
    # 3 docking chevrons, amber
    ch = np.zeros((c, c), bool)
    for k in range(3):
        x0 = .22 + k * .26; ch |= (np.abs(np.abs(u - x0) * 1.1 - (.70 - v)) < .05) & (v > .28) & (v < .72) & (np.abs(u - x0) < .17)
    put(3, ch, amber)
    # 4 service stencil: a short word-shaped block line and an underline
    sv = np.zeros((c, c), bool); xx = .08
    for k in range(5):
        wb = .08 + .05 * rng.random(); sv |= (u > xx) & (u < xx + wb) & (np.abs(v - .42) < .12) & (np.mod((u - xx) * 50, 1.0) < .78); xx += wb + .03
    sv |= (np.abs(v - .72) < .03) & (u > .08) & (u < .90)
    put(4, sv, ink)
    # 5 hazard bracket, amber: an L-shaped corner band with diagonal stripes
    hz = ((u < .22) | (v > .78)) & (np.mod((u + v) * 6, 1.0) < .5)
    put(5, hz, amber)
    holes = np.kron(rng.random((res // 16, res // 16)) < .14, np.ones((16, 16))) > 0
    A[..., 3] *= np.where(holes, .30, 1.0)
    return A


# ------------------------------------------------------------------------------------------------------------ the trim sheet
def _tile_noise(n, k, rng):
    g = rng.random((k, k)); up = np.kron(g, np.ones((n // k, n // k)))
    for _ in range(3): up = (up + np.roll(up, 1, 0) + np.roll(up, -1, 0) + np.roll(up, 1, 1) + np.roll(up, -1, 1)) / 5
    return (up - up.min()) / (up.max() - up.min() + 1e-9)


def trim_sheet():
    """drawn here (own work, CC0): domed rivet heads with a dark seat ring, handling scuffs, and worn hazard stripes"""
    rng = np.random.default_rng(2924)
    T = {}
    n = 128; y, x = np.mgrid[0:n, 0:n]; r = np.hypot(x - n / 2, y - n / 2) / (n * .15)
    dome = np.clip(1 - r * r, 0, 1); ring = np.clip(1 - np.abs(r - 1.12) * 3.5, 0, 1)
    a = np.clip(dome + ring * .45, 0, 1); col = np.stack([.30 + .30 * dome] * 3, -1) * (1 - ring[..., None] * .6)
    T['rivets'] = np.dstack([col, a])
    n = 512; m = np.zeros((n, n), np.float32)
    for _ in range(170):
        L = rng.uniform(12, 120); th = rng.normal(0, .25) + (math.pi / 2 if rng.random() < .25 else 0)
        x0, y0 = rng.uniform(0, n, 2); s = rng.uniform(.3, .85)
        for t in np.linspace(0, 1, int(L)):
            xi = int(x0 + math.cos(th) * L * t) % n; yi = int(y0 + math.sin(th) * L * t) % n
            m[yi, xi] = max(m[yi, xi], s); m[yi, (xi + 1) % n] = max(m[yi, (xi + 1) % n], s * .5)
    m = np.maximum(m, (_tile_noise(n, 64, rng) > .93) * .35)
    T['scuffs'] = np.dstack([np.stack([np.full((n, n), .6)] * 3, -1), m])
    n = 256; y, x = np.mgrid[0:n, 0:n]
    band = np.mod((x + y) / n * 4, 1.0) < .5
    dark = np.array(_srgb(lin(CONCEPT['recess'][1])), np.float32); amber = np.array(_srgb(lin(CONCEPT['hazard'][1])), np.float32)
    col = np.where(band[..., None], amber, dark) * (0.85 + 0.15 * _tile_noise(n, 32, rng))[..., None]
    T['stripes'] = np.dstack([col, np.ones((n, n), np.float32)])
    return T


def _sheet_image(rows, width=512):
    out = []
    for k, a in rows.items():
        h, w = a.shape[:2]; reps = int(math.ceil(width / w)); out.append(np.tile(a, (1, reps, 1))[:, :width])
    return np.concatenate(out, 0)


def write_textures(folder, rows, decals):
    import struct, zlib

    def png(path, a):
        a = (np.clip(a, 0, 1) * 255).astype(np.uint8); h, w = a.shape[:2]
        raw = b''.join(b'\x00' + a[i].tobytes() for i in range(h))
        def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
        open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
    png(os.path.join(folder, 'neutral_trim.png'), _sheet_image(rows))
    png(os.path.join(folder, 'neutral_decals.png'), decals)
    src = 'own work, drawn by tools/blender/kits/neutral/stack.py and dedicated CC0 (no downloaded asset)'
    return [dict(file='neutral_trim.png', source=src, licence='CC0', used='trim sheet: rivets, scuffs, hazard stripes'),
            dict(file='neutral_decals.png', source=src, licence='CC0', used='decal atlas: bay numbers, stencils, ticks, chevrons')]
