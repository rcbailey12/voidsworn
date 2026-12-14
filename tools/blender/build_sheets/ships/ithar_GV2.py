"""ithar_GV2: the Starling Shard, the Glasswright fighter wing craft (data.js fighter: cls 'Squadron', guns T; hp 20, sp 7).

Issue 1373 (R362, R370). Built to Ryan's Nov 16 pick V2d ("perfect"; contrib/muse/design/glasswright_family_2026_11/fighter.md):
two broad ribbons twisted tightly round a small double-lobed dart, the stained-glass skin unbroken from nose to stern, one
small warm pearl of light at the waist where the ribbons cross, a tiny cut lens at the nose for the shard gun, and a short
streamer of rigid glass at the stern. The Nov 20 Needle (ithar_GF1) was built without that pick; this sheet replaces it and
reuses its machinery (the shared Glasswright kit: pearl ribbons, silver edges, the glowing mosaic, cut stones). The kit look is
opaque pearl and lit mosaic (R337), so the concept's clear glass reads as pearl here. R254/R259 (no canopy, nothing jet-like) and
V2d's stained-glass canopy are reconciled by building no canopy at all: the pilot sits sealed inside the fore lobe under the
unbroken ribbon skin, so nothing reads as a cockpit bubble. Size 1.6 (scale.md Squadron row), +X bow.
  blender -b -P tools/blender/build_sheets/build.py -- ithar_GV2 OUT render
"""
import importlib.util
import math
from pathlib import Path

_spec = importlib.util.spec_from_file_location('ithar_GF1_for_GV2', Path(__file__).with_name('ithar_GF1.py'))
F = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(F)

CODE = 'ithar_GV2'
NAME = 'The Starling Shard, the Glasswright fighter wing craft (Ryan\'s V2d pick)'
FACTION = F.FACTION
CLASS = F.CLASS
LENGTH = 1.6   # a plain number: stage 6 reads it without running the sheet (ship.py sheet_length)
GAME = F.GAME
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/fighter_starling_v2d.webp'
CONCEPT_SHEET = BEAUTY
SHEET = dict(F.SHEET, version=1, round='first sheet (Ryan\'s Nov 16 V2d pick)', date='2026-11-20',
             blend_where='built in the issue 1373 cloud thread (Blender 4.5 bpy wheel, Cycles CPU); `build.py ithar_GV2 <out> render` rebuilds it from this file',
             before='V2d concept', before_note='The Starling Shard as Ryan picked it on Nov 16, built from the Glasswright kit.')
CAMERA = F.CAMERA
U = F.U
TAU = F.TAU

# ---------------- the double-lobed dart: a small rear lobe, a pinched waist, the big fore lobe, a needle nose ----------------
F.CODE = CODE
F.X0, F.X1 = U(-0.31), U(0.43)        # the body; the stern streamers run on to -0.5, the nose needle to +0.5
F.HW, F.HH = 0.150 * LENGTH, 0.130 * LENGTH
REAR, FORE = (0.24, 0.12, 0.58), (0.64, 0.17, 1.0)   # (centre, width, height) of the two lobes along the body (0 stern, 1 bow)
WAIST_T = 0.43


def env(t):
    e = REAR[2] * math.exp(-((t - REAR[0]) / REAR[1]) ** 2) + FORE[2] * math.exp(-((t - FORE[0]) / FORE[1]) ** 2)
    if t < 0.12:
        e = max(e, 0.16 * (1 - t / 0.12) + e * t / 0.12)   # a small round stern cap for the drive stone
    return min(1.0, e)


def core(x, a, inset=0.0):
    """the dart: two lobes on one axis. a: 0 port beam, pi/2 top"""
    t = (x - F.X0) / (F.X1 - F.X0)
    if t < 0.0 or t > 1.0:
        return (min(F.X1, max(F.X0, x)), 0.0, 0.0)
    e = env(t)
    w = max(0.0, F.HW * e - inset)
    h = max(0.0, F.HH * e - inset)
    return (x, w * math.cos(a), h * math.sin(a))


F.core = core
# R431 (Ryan Nov 24: the craft should use "the same approach as the big ships"): the big ships' I8_37 shell from the kit
# (hull.i8_field, hull.i8_shell), fine long ribbons spiralling with chunkier swells riding them; width set by the kit gate
F.I8 = dict(leaves=6, width=1.3, seed=5)
F.MOSAIC_GRID = (110, 64)    # four gaps of four thin streaks each (kit MIX 'streaks', Ryan Nov 20 7:48 PM CT)
F.CORE_NOTE = 'a small double-lobed dart: a rear lobe, a pinched waist, a big fore lobe and a needle nose (V2d)'
F.STONES = [(0.0, 'c')]
F.STONE_RING = (0.0, 0.0)
F.STONE_X = -0.31 - 0.004
F.STONE_R = 0.012
F.ROOMS = [('pilot', 'crew', 0.12, 0.26, 0.03, 0.03, 0.04, 'the pilot in the fore lobe, the canopy section fused shut (V2d)'),
           ('light_core', 'core', -0.06, 0.02, 0.015, 0.015, 0.015, 'the warm pearl of light at the waist where the ribbons cross'),
           ('drive_well', 'engroom', -0.26, -0.16, 0.025, 0.02, 0.02, 'the light well behind the stern stone')]
F.BREAK_X = -0.05
F.CORE_PT = 0.10


def point_optic(K):
    """The dart turns a small crystal in the tip of its drawn pearl nose."""
    part = F.own_part('gun')
    tube = F.gw_kit('hull').tube_mesh
    # Bury the root inside the fore lobe. Six rounded flutes pick up the
    # converging pearl ribbons and run down to the pair of silver collars.
    profile = [(-.124, .007), (-.111, .009), (-.098, .0096), (-.084, .009),
               (-.061, .0076), (-.032, .0064), (-.018, .006), (-.009, .005)]
    verts, faces = tube([(U(x), 0., 0.) for x, _ in profile], [U(r) for _, r in profile], 48)
    for j, (x, y, z) in enumerate(verts):
        flute = 1 + .095 * math.cos(j * math.tau / 8) * (1 - (j // 48) / (len(profile)-1))
        verts[j] = (x, y * flute, z * flute)
    part.add('sleeve', 'mount', 'gw_pearl', (verts, faces))
    for i, (x, r) in enumerate(((-.025, .006), (-.012, .005))):
        rim = [(U(x), U(r)*math.cos(a*math.tau/32), U(r)*math.sin(a*math.tau/32)) for a in range(32)]
        part.add('collar%d' % i, 'mount', 'gw_silver', tube(rim, [U(.0014)]*32, 10, closed=True, reference=(1, 0, 0)))
    # The entire cut point turns together. A slow twist offsets successive
    # rings of facets and keeps the four tapering claws on the same skin.
    cut = [(-.011, .0045), (-.008, .0054), (-.005, .0058), (.001, .0052),
           (.006, .0037), (.010, .0019), (.012, .0005)]
    verts, faces = tube([(U(x), 0., 0.) for x, _ in cut], [U(r) for _, r in cut], 16)
    for j, (x, y, z) in enumerate(verts):
        course, side = divmod(j, 16)
        a = course*.16 + (.14 if course % 2 else 0.)
        flare = 1.19 if side % 4 == 0 and course < 5 else 1.
        verts[j] = (x, flare*(y*math.cos(a) - z*math.sin(a)), flare*(y*math.sin(a) + z*math.cos(a)))
    cuts = []
    for a, b, c, d in faces[:-2]:
        cuts.extend([(a, b, d), (b, c, d)])
    part.add('prism', 'turn', 'gw_pearl', (verts, cuts + faces[-2:]))
    part.fit = dict(pivot=('p', (0, 0, 0)), reach=U(.012), radius=U(.012),
                    muzzles=[('p', (U(.012), 0, 0))], aim=('d', (1, 0, 0)))
    K.gun('G1', (U(.488), 0., 0.), 0., cal=U(.004), blen=U(.012), barrels=3, slot='T',
          weapon='guns', part=part, inv=['gun_optic'], band=(0, 10, 20, 30, 45),
          note='Three pulses from the turning faceted prism in the point of the dart.')
    focus = K.coll.objects['G1_turn_gw_pearl']
    optics = F.gw_kit('weapons')
    optics.set_prism_materials(focus)
    for face in focus.data.polygons:
        row, col = divmod(face.index // 2, 16)
        if row == 0 or row >= len(cut)-1:
            face.material_index = 1
        elif col % 4 in (0, 3) and row < 4:
            face.material_index = int(col % 4 == 3 or row == 3)
        else:
            face.material_index = optics.prism_finish(row, col + 2*(face.index % 2))
        face.use_smooth = False
    K.features[-1]['what'] = 'nose prism, interceptor guns'
    K.built[-1].update(detailed=True, subs=['pearl sleeve', 'silver collars', 'turning crystal'])


def build(K):
    from mathutils import Vector
    import kit
    F.body(K)
    # Keep the dart's small seat and exit. Sink its two facets into a
    # rolled silver lip, leaving the sibling craft's stone untouched.
    ex, radius = U(F.STONE_X), U(F.STONE_R)
    for ob in K.coll.objects:
        if ob.name in ('Ec_stone', 'Ec_core'):
            ob.data.materials[0] = kit.mat('gw_crystal' if ob.name == 'Ec_stone' else 'gw_white_core')
            for vertex in ob.data.vertices:
                vertex.co.x = ex + (vertex.co.x - ex) * .75
    ring = [(ex - .24 * radius, .78 * radius * math.cos(j * math.tau / 40),
             .78 * radius * math.sin(j * math.tau / 40)) for j in range(41)]
    lip = K._obj('Ec_lip', *F.tube_mesh(ring, [.20 * radius] * len(ring), 10),
                 'gw_silver', smooth=True, grp='Ec')
    lip['part_kind'] = 'engine'
    lip['machine'] = 1
    for feature in K.features:
        if feature['id'] == 'Ec':
            feature['what'] = 'silver-set white drive stone'
    # A shallow pearl lining behind the small stern stone seals the waist.
    F.gw_kit('rooms').end_lining(K, core, F.X0 + U(0.09), U(0.002), 64,
                                 'stern_inner_pearl', depth=U(0.012), zone='gw_pearl')
    point_optic(K)
    # ---------------- the warm pearl of light at the waist, where the ribbons cross ----------------
    xw = F.X0 + (F.X1 - F.X0) * WAIST_T
    zw = core(xw, math.pi / 2)[2]
    K._obj(CODE + '_waist_pearl', *F.ellipsoid((xw, 0.0, zw), (U(0.012), U(0.012), U(0.010)), 16, 8), 'gw_gem_amber', smooth=True, grp='hull')
    # ---------------- the stern streamer: three fine rods of rigid glass trailing from the stern lobe ----------------
    for k, (ang, spread) in enumerate(((0.4, 0.035), (2.5, 0.045), (4.6, 0.03))):
        x_start = F.X0 + U(0.05)
        r0 = core(x_start, ang)
        pts = []
        for i in range(13):
            s = i / 12
            x = x_start + (U(-0.5) - x_start) * s
            rad = max(U(0.022), math.hypot(r0[1], r0[2]) * 0.8) + U(spread) * s ** 1.4
            wob = 0.25 * math.sin(math.pi * s * 1.5 + k)
            pts.append((x, rad * math.cos(ang + wob), rad * math.sin(ang + wob)))
        K._obj('%s_streamer_%d' % (CODE, k), *F.tube_mesh(pts, [U(0.004) * (1 - 0.7 * i / 12) for i in range(13)], 6), 'gw_pearl', smooth=True, grp='hull')
    F.gw_kit('identity').apply_ribbons(K, K.coll.objects[CODE + '_mosaic_core'])
    K.colour('a warm amber pearl of light at the waist; pearl nose needle and stern streamers', U(0.5), U(-0.5), 'V2d')
    K.change('Built to Ryan\'s V2d pick: four ribbons (two pairs) wound tightly round a double-lobed dart, a warm pearl of light at the waist, a lens at the nose, a glass streamer at the stern',
             'Ryan, Nov 16 2026: V2d "perfect" (fighter.md); the Nov 20 Needle missed that pick (dropped-work audit)')
    K.change('The concept\'s clear glass reads as opaque pearl over the lit mosaic', 'R337: the Glasswright kit look is opaque reflective pearl and glowing mosaic, nothing see-through')
