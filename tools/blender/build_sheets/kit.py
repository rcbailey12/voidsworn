# Build sheet blockout kit (issue 532). Runs inside Blender (4.5 on Ryan's PC, or the bpy module).
# One design per ship: the ship file (ships/<code>.py) calls these helpers for every mass and fitting and records every
# fitting in the feature table. The renders, the feature table, the INSIDE section, the fit check and the inventory ticks
# all come from this one model, so they agree by construction.
# Round 3 (R217, R218): every fitting is a real part shape from the Hullbreakers kit (tools/blender/kits/hullbreakers/
# parts.py), the same builders the real build uses; every object carries its part id (grp) and role ('mount' may sit into
# the hull, everything else must stay clear) for the fit check (clash.py); every part carries the inventory ids it fills.
# Hull plates carry thickness steps, bevels and rivets, and are cleared under every mount so parts sit on bare deck.
# Frame: +X bow, +Y port, +Z up (Blender). Station 0 percent is the prow tip (the most forward point of the model).
import math, os, sys
import bpy
import bmesh
from mathutils import Vector, Matrix

_KITS = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'kits'))


def _load_kit(name):
    """the faction's own part kit (RULEBOOK 4.5): tools/blender/kits/<name>/parts.py"""
    import importlib.util
    sp = importlib.util.spec_from_file_location('parts_' + name, os.path.join(_KITS, name, 'parts.py'))
    m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
    return m


HP = _load_kit('hullbreakers')
KIT_NAME = 'hullbreakers'


def use_kit(name):
    """switch every helper below to a faction's kit (ships/<code>.py sets KIT; the Hullbreakers are the default)"""
    global HP, KIT_NAME
    HP = _load_kit(name); KIT_NAME = name
    return HP

MATS = {
    # name: (rgb, emission strength). Colour zones are schematic: the beauty picture gives the finish.
    'soot': ((0.055, 0.050, 0.048), 0),      # soot black hull plate
    'rust': ((0.22, 0.09, 0.055), 0),        # rust plate
    'soot2': ((0.032, 0.030, 0.029), 0),     # darker soot plate
    'iron': ((0.10, 0.10, 0.105), 0),        # bare iron plate
    'blood': ((0.33, 0.05, 0.05), 0),        # dried-blood red band
    'violet': ((0.28, 0.12, 0.45), 0),       # violet Eclipse trophy plate
    'pale': ((0.36, 0.37, 0.38), 0),         # pale Hegemony grey trophy plate
    'steel': ((0.20, 0.20, 0.21), 0),        # gun metal and machinery
    'dark': ((0.012, 0.011, 0.011), 0),      # bores, throats, apertures, recesses
    'sglass': ((0.013, 0.008, 0.024), 0),     # backed smoked window inlays, no transparency pass
    'dish': ((0.25, 0.235, 0.215), 0),       # dish faces: rusted grey, never a white disc (Board on PR 611)
    'glow': ((1.0, 0.25, 0.08), 8),          # engine throat glow
    'ember': ((0.9, 0.22, 0.06), 1.6),       # engine bell lining
    'light': ((1.0, 0.1, 0.05), 3),          # running lights
    'lamp': ((1.0, 0.55, 0.22), 2),          # warm deck lights inside a hangar mouth (R240)
    'warhead': ((0.42, 0.12, 0.06), 0),      # rocket noses
    'brass': ((0.42, 0.30, 0.12), 0),        # salvaged rocket noses
    # inside (cutaway only)
    'deck': ((0.42, 0.40, 0.36), 0),
    'frame': ((0.30, 0.29, 0.27), 0),
    'core': ((1.0, 0.75, 0.2), 4),
    'engroom': ((0.85, 0.42, 0.12), 0),
    'magazine': ((0.75, 0.10, 0.08), 0),
    'machinery': ((0.35, 0.42, 0.45), 0),
    'hangar': ((0.25, 0.35, 0.55), 0),
    'crew': ((0.40, 0.45, 0.30), 0),
    'hold': ((0.45, 0.32, 0.18), 0),
    'bridge': ((0.60, 0.55, 0.25), 0),
    'armour': ((0.16, 0.15, 0.14), 0),
    # Eclipse (issue 532, E11 and E12; factions.md: dark violet-black plates, the green-white corona line, a small bright
    # core; R201: keep the Eclipse purple; R204: colour is fixed in the build). Schematic zones; the paint stage finishes them.
    'shade': ((0.018, 0.012, 0.026), 0),     # violet-black shade plate
    'shade2': ((0.032, 0.02, 0.05), 0),      # deep violet plate
    'mauve': ((0.115, 0.06, 0.135), 0),        # dusty mauve plate (the concept's lit plates)
    'violet': ((0.07, 0.034, 0.105), 0),      # Eclipse violet plate
    'lilac': ((0.15, 0.115, 0.165), 0),        # pale grey-mauve plate (the weathered patches)
    'gunv': ((0.045, 0.038, 0.055), 0),        # violet gunmetal: barrels, frames, machinery
    'corona': ((0.2, 1.0, 0.35), 0.7),        # the thin green-white corona line on every shade rim
    'ecore': ((0.2, 1.0, 0.3), 1.4),         # the trapped light core
    'lens': ((0.15, 1.0, 0.28), 1.2),          # the corona arc emitter lens
    'archive': ((0.30, 0.55, 0.42), 0),      # inside: archive vaults
    'darkdeck': ((0.20, 0.18, 0.24), 0),     # inside: dark decks
    # The Chorus (issue 623, C10 and C11; lore 5.3 and factions.md: dark olive flesh, ochre bone and chitin, bile yellow-green
    # light from inside; R204: colour is fixed in the build, not in the concept, which came out grey with amber light).
    'flesh': ((0.068, 0.056, 0.029), 0),     # dark olive flesh
    'flesh2': ((0.042, 0.035, 0.019), 0),    # darker olive-brown flesh (folds, creases)
    'vein': ((0.075, 0.085, 0.022), 0.12),   # veins: raised, a faint bile light in them
    'hide': ((0.092, 0.080, 0.045), 0),      # callused olive hide (the pads)
    'scar': ((0.17, 0.125, 0.07), 0),        # pale regrowing scar tissue (ochre-brown, never red)
    'chitin': ((0.25, 0.15, 0.045), 0),      # ochre chitin
    'bone': ((0.55, 0.45, 0.27), 0),         # pale ochre bone
    'tissue': ((0.13, 0.075, 0.035), 0),     # raw transition tissue (sphincters, lips, the wound along the spine)
    'maw': ((0.022, 0.014, 0.008), 0),       # wet dark throats and slits
    'pore': ((0.012, 0.010, 0.005), 0),      # pore pits
    'pit': ((0.010, 0.007, 0.004), 0),       # dark open holes (gland vents, sac pores): matte, so no light flares off them
    'membrane': ((0.22, 0.19, 0.06), 0.25),  # vent membranes and filaments, lit faintly by the vent
    'veilroot': ((0.45, 0.68, 0.06), 1.0),  # the Chorus veils' glowing roots and ribs (R341 round 3)
    'bile': ((0.55, 0.85, 0.08), 3.0),       # bile yellow-green light (glands, vents, glow windows)
    'bilewet': ((0.10, 0.14, 0.025), 0.35),  # dim bile in veins and pores
    # Chorus insides (cutaway only): flesh, bone and organs (R98, R209)
    'organ': ((0.30, 0.20, 0.07), 0),
    'gut': ((0.24, 0.13, 0.06), 0),
    'gland': ((0.42, 0.55, 0.07), 0.6),
    'brood': ((0.36, 0.33, 0.10), 0),
    'vat': ((0.55, 0.85, 0.10), 2.0),
    'ganglion': ((0.50, 0.42, 0.24), 0),
    'septum': ((0.20, 0.17, 0.08), 0),
    'bonefr': ((0.52, 0.43, 0.24), 0),
}
ARCS = {'F': (-60.0, 60.0), 'P': (30.0, 150.0), 'S': (-150.0, -30.0), 'T': (-180.0, 180.0), 'R': (120.0, 240.0)}  # core.js inArc


def mat(name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    rgb, em = MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value = (*rgb, 1)
    b.inputs['Roughness'].default_value = 0.7
    b.inputs['Metallic'].default_value = 0.3 if name in ('steel', 'pale', 'dish', 'iron', 'brass', 'gunv') else 0.1
    if em:
        b.inputs['Emission Color'].default_value = (*rgb, 1)
        b.inputs['Emission Strength'].default_value = em
    m.diffuse_color = (*rgb, 1)
    return m


def apply_weighted_normals(obj, weight=50, keep_sharp=True, face_influence=True):
    """Opt in before painting. Bake copies drop modifiers, so store the result on the mesh."""
    if obj.data.users > 1:
        obj.data = obj.data.copy()
    mesh = obj.data
    for face in mesh.polygons:
        face.use_smooth = True
    if keep_sharp:
        sharp = [e.index for e in mesh.edges if e.use_edge_sharp]
        mesh.set_sharp_from_angle(angle=math.radians(60))
        for i in sharp:
            mesh.edges[i].use_edge_sharp = True
    mod = obj.modifiers.new('Plate normals', 'WEIGHTED_NORMAL')
    mod.weight, mod.keep_sharp, mod.use_face_influence = weight, keep_sharp, face_influence
    obj.modifiers.move(len(obj.modifiers) - 1, 0)
    with bpy.context.temp_override(object=obj, active_object=obj):
        bpy.ops.object.modifier_apply(modifier=mod.name)
    return obj


def _octa(hwp, hws, zb, zt, ct, cb, yo=0.0):
    w = (hwp + hws) * 0.49
    ct = max(0.0, min(ct, (zt - zb) * 0.49, w))
    cb = max(0.0, min(cb, (zt - zb) * 0.49, w))
    return [(yo + hwp, zt - ct), (yo + hwp - ct, zt), (yo - hws + ct, zt), (yo - hws, zt - ct),
            (yo - hws, zb + cb), (yo - hws + cb, zb), (yo + hwp - cb, zb), (yo + hwp, zb + cb)]


P_TOP, P_BOT = 3.5, 2.3  # the rounded section's exponents: the deck shoulder and the flanks and belly (2 is an ellipse)


def _round_sec(hwp, hws, zb, zt, yo=0.0, n=24, p_top=None, p_bot=None):
    """a rounded wedge section (round 3c): a superellipse, flatter on top (p_top) and round in the flanks and belly (p_bot)"""
    p_top = P_TOP if p_top is None else p_top; p_bot = P_BOT if p_bot is None else p_bot
    zc = (zb + zt) / 2; hz = (zt - zb) / 2
    pts = []
    for i in range(n):
        t = 2 * math.pi * i / n
        c, s_ = math.cos(t), math.sin(t)
        p = p_top if s_ >= 0 else p_bot
        y = (hwp if c >= 0 else hws) * math.copysign(abs(c) ** (2.0 / p), c)
        z = zc + hz * math.copysign(abs(s_) ** (2.0 / p), s_)
        pts.append((yo + y, z))
    return pts


def sec_at(sections, x):
    """interpolate a loft section list at station x (sections sorted bow first, x descending)"""
    s = sorted(sections, key=lambda r: -r[0])
    if x >= s[0][0]:
        return list(s[0])
    if x <= s[-1][0]:
        return list(s[-1])
    for a, b in zip(s, s[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0])
            return [a[i] + (b[i] - a[i]) * t for i in range(len(a))]


class Kit:
    def __init__(self, code, length):
        self.code = code
        self.length = length
        self.game_ship = None  # set by variants.build; old direct sheet builds keep the base
        self.variant = ''
        self.features = []      # feature table rows
        self.masses = []        # major masses
        self.inside = []        # inside rows (decks, bulkheads, spaces, armour, breaks)
        self.points = []        # hard points (core, breach, rcs, board, bay)
        self.changes = []       # changed from the picture
        self.tbd = []           # still open
        self.built = []         # every part built: id, kind, inv ids, shaped, detailed (the inventory ticks)
        self.fitdata = []       # arcs, exhaust cones and apertures for the fit check
        self.keepouts = []      # (centre, radius): no hull plate under a mount
        self.keepout_fit = {}   # keepouts index: a mount's fitted box (centre, 0, half length, half reach), plate_clear
        self.keepout_turret = set()   # keepouts indices of turret mounts (a pivot): a round forged seat, plate_seats
        self.keepout_hole = {}   # keepouts index: (half length, half reach) of the whole part round its mount centre, plate_seats
        self.keepout_normal = {}   # keepouts index: outward mount normal, so a stern engine never cuts a hull flank
        self.xunits = {}        # object name -> (face's piece index, piece names, piece ties, piece paints): clash.py CROSS units
        self.seats = {}         # part id -> the point the part was placed at: clash.py CROSS exempts only the hull piece there
        self.extra_seats = {}   # part id -> hull objects a through-mount is also seated in (K.seat)
        self.allow = []         # (grp a, grp b, why): touching on purpose (a part mounted on another part)
        self.fixes = []         # (clash, how it was fixed): the fit report's second column
        self._pending = []
        self.hull_sections = None
        self.grp = 'hull'
        self.coll = bpy.data.collections.new(code)
        bpy.context.scene.collection.children.link(self.coll)
        self.cin = bpy.data.collections.new(code + '_inside')
        bpy.context.scene.collection.children.link(self.cin)

    # ---------- raw mesh ----------
    def _obj(self, name, verts, faces, m, inside=False, smooth=False, grp=None, role=None, *, recalc_normals=True):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(v) for v in verts], [], faces)
        me.validate()
        me.update()
        ob = bpy.data.objects.new(name, me)
        (self.cin if inside else self.coll).objects.link(ob)
        ob.data.materials.append(mat(m))
        if smooth:
            for p in me.polygons:
                p.use_smooth = True
        ob['inside'] = inside
        ob['grp'] = grp or self.grp
        ob['role'] = role or ('hull' if (grp or self.grp) == 'hull' else 'mount')
        # Open inlay islands have no volume to tell Blender which side is out.
        if recalc_normals:
            bm = bmesh.new(); bm.from_mesh(ob.data); bmesh.ops.recalc_face_normals(bm, faces=bm.faces); bm.to_mesh(ob.data); bm.free()
        return ob

    def wob(self, x, t):
        """the grown hull's unevenness (issue 623): a smooth radial swell at station x and section angle t (radians), 0 when the
        hull has none; the hull loft and hpt both use it, so grown detail laid with hpt sits on the swollen skin"""
        w = getattr(self, 'wobble', None)
        if not w:
            return 0.0
        a, sd = w
        fn = getattr(self, 'wob_fn', None)   # issue 1291: a sheet's own swellings and folds grown into the skin, on top
        return (fn(x, t) if fn else 0.0) + a * (0.55 * math.sin(0.55 * x + 1.7 * t + sd) + 0.3 * math.sin(1.3 * x - 2.2 * t + 2.1 * sd) + 0.25 * math.sin(2.1 * x + 3.1 * t + 0.7 * sd)
                    + 0.2 * math.cos(0.9 * x - 1.0 * t))

    def loft(self, name, sections, m, inside=False, shell=0.0, ytilt=None, plates=None, grp=None, rounded=False, pexp=None, n=None, smooth=False, wobble=False):
        """sections: (x, hw_port, hw_stbd, z_bottom, z_top, chamfer_top, chamfer_bottom[, y_offset]) bow first.
        rounded: a rounded wedge section instead of the octagon (round 3c), the chamfers ignored"""
        rings = []
        for s in sections:
            x, hwp, hws, zb, zt, ct, cb = s[:7]
            yo = s[7] if len(s) > 7 else 0.0
            ring = _round_sec(hwp, hws, zb, zt, yo, n=n or 24, p_top=(pexp or (None, None))[0], p_bot=(pexp or (None, None))[1]) if rounded else _octa(hwp, hws, zb, zt, ct, cb, yo)
            if wobble and rounded:
                zc_ = (zb + zt) / 2; nn_ = len(ring); rr_ = []
                for i_, (y, z) in enumerate(ring):
                    t_ = 2 * math.pi * i_ / nn_; d_ = self.wob(x, t_); l_ = math.hypot(y - yo, z - zc_) or 1.0
                    rr_.append((y + (y - yo) / l_ * d_, z + (z - zc_) / l_ * d_))
                ring = rr_
            rings.append([(x, y, z) for (y, z) in ring])
        verts = [v for r in rings for v in r]
        n = len(rings[0])
        faces = []
        for i in range(len(rings) - 1):
            for j in range(n):
                a, b = i * n + j, i * n + (j + 1) % n
                faces.append((a, b, b + n, a + n))
        faces.append(tuple(range(n))[::-1])
        faces.append(tuple(range((len(rings) - 1) * n, len(rings) * n)))
        ob = self._obj(name, verts, faces, m, inside, grp=grp, smooth=smooth)
        if plates:
            self._pending.append((name, rings, plates))
        if shell:
            mod = ob.modifiers.new('shell', 'SOLIDIFY'); mod.thickness = shell; mod.offset = -1; mod.use_rim = True
        return ob

    def _plates(self, name, rings, spec):
        """armour slabs over the loft faces: plates of mixed size and thickness with bevelled edges and corner rivets, a
        second smaller slab stacked on some (a thickness step), a few in trophy colours; none under a mount (keep-outs).
        spec: dict(seed, size=(lo, hi), thick=(lo, hi), skip, stack, mats={mat: weight}, faces=[0..7], inv='inventory id')
        courses=True lays the plates in courses instead (_plates_courses, opt-in)"""
        if KIT_NAME == 'eclipse':
            return HP.lay_panels(self, name, rings, spec.get('faces', range(len(rings[0]))),
                                 spec.get('inv'), size=spec.get('size', (.3, .4)),
                                 mats=tuple(spec.get('mats', ('shade2', 'violet'))))
        if KIT_NAME == 'voidsworn':
            # issue 3155: forged scale (lames, lapped courses, clean bands) is the Sunward default for every loft
            out, (rv, rf), count = HP.forged_scale(
                rings, spec.get('faces', range(len(rings[0]))), spec.get('size', (.3, .5)),
                spec.get('thick', (.02, .03)), spec.get('mats', {'siron': 1, 'siron2': 1}),
                seed=spec.get('seed', 1), unit=spec.get('unit', HP.SCALE_UNIT), clear=self.plate_clear(),
                seats=self.plate_seats())
            for mat, (v, f) in out.items():
                if f:
                    self._obj(f'{name}_plates_{mat}', v, f, mat, grp='hull')
            if rv:
                self._obj(f'{name}_rivets', rv, rf, 'sworn', grp='hull')
            inv = spec.get('inv', ())
            for iid in ([inv] if isinstance(inv, str) else inv):
                self.built.append(dict(id=name + '_plates', kind='plate', inv=[iid], shaped=True,
                                       detailed=count > 0, subs=['slab', 'step', 'bevel', 'rivet']))
            return
        if KIT_NAME == 'hegemony':
            out, count = HP.module_panels(rings, spec.get('faces', range(len(rings[0]))),
                                          keep=lambda p, reach: any(
                                              (p - q).length < r + reach for q, r in self.keepouts))
            for mat, (v, f) in out.items():
                if f:
                    self._obj(f'{name}_panels_{mat}', v, f, mat, grp='hull', recalc_normals=False)
            inv = spec.get('inv', ())
            for iid in ([inv] if isinstance(inv, str) else inv):
                self.built.append(dict(id=name + '_panels', kind='plate', inv=[iid], shaped=True,
                                       detailed=count > 0, subs=['panel', 'seam', 'module']))
            return
        if spec.get('courses'):
            return self._plates_courses(name, rings, spec)
        import random
        rnd = random.Random(spec.get('seed', 1))
        if spec.get('stride', 1) > 1:
            # plate over every k-th section (closely spaced lofts such as the Eclipse crescent's layers); keep the last
            k_ = spec['stride']; rings = rings[::k_] + ([rings[-1]] if (len(rings) - 1) % k_ else [])
        lo, hi = spec.get('size', (0.9, 2.2)); tlo, thi = spec.get('thick', (0.05, 0.2))
        mats = spec.get('mats', {'soot': 6, 'rust': 2, 'steel': 1})
        names = list(mats); wts = [mats[k] for k in names]
        n = len(rings[0])
        faces_ok = spec.get('faces', list(range(n)))
        buckets = {k: ([], []) for k in names}
        RV, RF = [], []
        cen = [Vector(map(lambda *c: sum(c) / n, *r)) for r in rings]
        kept = 0
        for i in range(len(rings) - 1):
            for j in faces_ok:
                A, B = Vector(rings[i][j]), Vector(rings[i][(j + 1) % n])
                D_, C = Vector(rings[i + 1][j]), Vector(rings[i + 1][(j + 1) % n])
                flen = (D_ - A).length; fw = (B - A).length
                if flen < 0.3 or fw < 0.2:
                    continue
                nrm = (B - A).cross(D_ - A)
                if nrm.length < 1e-6:
                    continue
                nrm.normalize()
                if nrm.dot((A + C) / 2 - (cen[i] + cen[i + 1]) / 2) < 0:
                    nrm = -nrm
                us = [0.0]
                while us[-1] < 1.0:
                    us.append(min(1.0, us[-1] + rnd.uniform(lo, hi) / flen))
                ncross = max(1, min(3, int(fw / 1.4 + rnd.random())))
                for a0, a1 in zip(us, us[1:]):
                    vs = sorted([0.0, 1.0] + [rnd.uniform(0.25, 0.75) for _ in range(ncross - 1)])
                    for b0, b1 in zip(vs, vs[1:]):
                        r_skip = rnd.random(); t = rnd.uniform(tlo, thi); k = rnd.choices(names, wts)[0]
                        r_stack = rnd.random(); fu = rnd.uniform(0.15, 0.5); fv = rnd.uniform(0.15, 0.5); t2 = rnd.uniform(tlo, thi)
                        if r_skip < spec.get('skip', 0.2):
                            continue
                        g = 0.04

                        def Pq(u, v):
                            return A.lerp(D_, u).lerp(B.lerp(C, u), v)
                        u0, u1 = a0 + g / flen, a1 - g / flen; v0, v1 = b0 + g / fw, b1 - g / fw
                        if u1 <= u0 or v1 <= v0:
                            continue
                        if spec.get('keep3d'):
                            # opt-in (Eclipse sheets): a plate is cleared only when its own patch comes within a keep-out's
                            # radius, not the whole band across a narrow face
                            pc = Pq((u0 + u1) / 2, (v0 + v1) / 2); hd = 0.5 * ((u1 - u0) * flen + (v1 - v0) * fw)
                            if any((pc - c).length < r + hd * 0.7 for c, r in self.keepouts):
                                continue
                        elif self._kept_out(A, D_ - A, B - A, nrm, u0, u1, v0, v1, flen, fw):
                            continue
                        bot = [Pq(u0, v0), Pq(u1, v0), Pq(u1, v1), Pq(u0, v1)]
                        (V, F), (rv, rf) = HP.plate_slab(bot, nrm, t, rivets=spec.get('rivets', True))
                        bv, bf = buckets[k]; o = len(bv); bv.extend(V); bf.extend([tuple(x + o for x in f) for f in F])
                        o = len(RV); RV.extend(rv); RF.extend([tuple(x + o for x in f) for f in rf])
                        kept += 1
                        if r_stack < spec.get('stack', 0.3):
                            cu, cv = (u0 + u1) / 2, (v0 + v1) / 2
                            hu, hv = fu * (u1 - u0) / 2, fv * (v1 - v0) / 2 + 0.1 * (v1 - v0)
                            b2 = [Pq(cu - hu, cv - hv) + nrm * t, Pq(cu + hu, cv - hv) + nrm * t, Pq(cu + hu, cv + hv) + nrm * t, Pq(cu - hu, cv + hv) + nrm * t]
                            (V, F), (rv, rf) = HP.plate_slab(b2, nrm, t2, rivets=False)
                            o = len(bv); bv.extend(V); bf.extend([tuple(x + o for x in f) for f in F])
        for k, (V, Fc) in buckets.items():
            if V:
                self._obj('%s_plates_%s' % (name, k), V, Fc, k, grp='hull')
        if RV:
            self._obj('%s_rivets' % name, RV, RF, spec.get('rivet_mat', 'iron'), grp='hull')
        if spec.get('inv'):
            for iid in ([spec['inv']] if isinstance(spec['inv'], str) else spec['inv']):
                self.built.append(dict(id=name + '_plates', kind='plate', inv=[iid], shaped=True, detailed=kept > 0 and spec.get('rivets', True),
                                       subs=spec.get('subs', ['slab', 'step', 'bevel', 'rivet'])))

    def _plates_courses(self, name, rings, spec):
        """scrap brick in courses (issue 633; the Board on round 1: "lay plates in courses at the hull's plate size so every
        face reads as stacked scrap, and make the top faces stepped, not flat lids"; R196, R197). Opt-in (courses=True); the
        default plating above is unchanged. On every face the plates run in courses across it, each course split along its
        length at its own joints (a brick bond, at the hull's plate size in world units both ways, never a count per face, as
        issue 618's rule for kit parts); a share of the joints is bridged by a patch plate laid over both neighbours (plates
        over plates), a share of plates carries a smaller offset patch, and upward faces are terraced: the plates stand in
        slabs of one, two or three steps (step: units per step), set by a coarse grid in world space so neighbouring faces
        agree. Rivets on a share of plates only (rivets: the share), so the hull's density per square unit stays near the
        default plating's; rivet_r sizes the rivet heads to the hull (default the kit's 0.035). Keep-outs as keep3d."""
        import random
        rnd = random.Random(spec.get('seed', 1))
        lo, hi = spec.get('size', (0.9, 2.2)); tlo, thi = spec.get('thick', (0.05, 0.2))
        step = spec.get('step', thi * 1.1); over = spec.get('over', 0.3); stack = spec.get('stack', 0.3)
        rshare = spec.get('rivets_share', 0.35); skip = spec.get('skip', 0.08); g = spec.get('gap', 0.035)
        mats = spec.get('mats', {'soot': 6, 'rust': 2, 'steel': 1})
        names = list(mats); wts = [mats[k] for k in names]
        n = len(rings[0])
        faces_ok = spec.get('faces', list(range(n)))
        buckets = {k: ([], []) for k in names}
        RV, RF = [], []
        cen = [Vector(map(lambda *c: sum(c) / n, *r)) for r in rings]
        cell = hi * spec.get('terrace', 1.7)
        seed = spec.get('seed', 1)
        kept = 0

        def level(p, up):
            # the terrace level at a world point: a coarse grid, the same on every face that shares it
            if up < 0.55:
                return 0
            k = (int(math.floor(p.x / cell)) * 73856093) ^ (int(math.floor(p.y / cell)) * 19349663) ^ (seed * 83492791)
            return (0, 1, 1, 2, 0, 2, 1, 3)[k % 8]

        def slab(bot, nrm, t, mat, riv):
            nonlocal kept
            (V, F), (rv, rf) = HP.plate_slab(bot, nrm, t, rivets=riv, rr=spec.get('rivet_r', 0.035))
            bv, bf = buckets[mat]; o = len(bv); bv.extend(V); bf.extend([tuple(x + o for x in f) for f in F])
            if riv:
                o = len(RV); RV.extend(rv); RF.extend([tuple(x + o for x in f) for f in rf])
            kept += 1

        def cuts(total, lo_, hi_):
            # split a length into pieces of the plate size; a short remainder joins the last piece
            out = [0.0]
            while out[-1] < total - 1e-6:
                out.append(min(total, out[-1] + rnd.uniform(lo_, hi_)))
            if len(out) > 2 and out[-1] - out[-2] < lo_ * 0.45:
                out.pop(-2)
            return out

        for i in range(len(rings) - 1):
            for j in faces_ok:
                A, B = Vector(rings[i][j]), Vector(rings[i][(j + 1) % n])
                D_, C = Vector(rings[i + 1][j]), Vector(rings[i + 1][(j + 1) % n])
                flen = (D_ - A).length; fw = (B - A).length
                if flen < min(0.3, lo * 0.9) or fw < min(0.2, lo * 0.6):
                    continue
                nrm = (B - A).cross(D_ - A)
                if nrm.length < 1e-6:
                    continue
                nrm.normalize()
                if nrm.dot((A + C) / 2 - (cen[i] + cen[i + 1]) / 2) < 0:
                    nrm = -nrm

                def Pq(u, v):
                    return A.lerp(D_, u).lerp(B.lerp(C, u), v)
                vs = cuts(fw, lo * 0.75, hi * 0.8)
                for b0, b1 in zip(vs, vs[1:]):
                    us = cuts(flen, lo, hi)
                    row = []
                    for a0, a1 in zip(us, us[1:]):
                        u0, u1 = (a0 + g) / flen, (a1 - g) / flen; v0, v1 = (b0 + g) / fw, (b1 - g) / fw
                        if u1 <= u0 or v1 <= v0:
                            row.append(None); continue
                        pc = Pq((u0 + u1) / 2, (v0 + v1) / 2); hd = 0.5 * ((u1 - u0) * flen + (v1 - v0) * fw)
                        if rnd.random() < skip or any((pc - c).length < r + hd * 0.7 for c, r in self.keepouts):
                            row.append(None); continue
                        t = rnd.uniform(tlo, thi) + level(pc, nrm.z) * step
                        slab([Pq(u0, v0), Pq(u1, v0), Pq(u1, v1), Pq(u0, v1)], nrm, t, rnd.choices(names, wts)[0], rnd.random() < rshare)
                        row.append((u0, u1, v0, v1, t))
                        if rnd.random() < stack:
                            # a smaller patch off-centre on this plate, a second thickness step
                            fu, fv = rnd.uniform(0.3, 0.6), rnd.uniform(0.35, 0.7)
                            cu = u0 + (u1 - u0) * rnd.uniform(fu / 2, 1 - fu / 2); cv = v0 + (v1 - v0) * rnd.uniform(fv / 2, 1 - fv / 2)
                            hu, hv = fu * (u1 - u0) / 2, fv * (v1 - v0) / 2
                            slab([Pq(cu - hu, cv - hv) + nrm * t, Pq(cu + hu, cv - hv) + nrm * t, Pq(cu + hu, cv + hv) + nrm * t, Pq(cu - hu, cv + hv) + nrm * t],
                                 nrm, rnd.uniform(tlo, thi) * 0.8, rnd.choices(names, wts)[0], False)
                    for p0, p1 in zip(row, row[1:]):
                        # a patch over the joint between two neighbours (plates over plates)
                        if p0 is None or p1 is None or rnd.random() >= over:
                            continue
                        js = (p0[1] + p1[0]) / 2; w_ = min(p0[1] - p0[0], p1[1] - p1[0]) * rnd.uniform(0.3, 0.55)
                        va, vb = max(p0[2], p1[2]), min(p0[3], p1[3])
                        if vb - va < 0.02:
                            continue
                        fv = rnd.uniform(0.45, 0.85); cv = (va + vb) / 2 + (vb - va) * (1 - fv) * rnd.uniform(-0.5, 0.5)
                        hv = (vb - va) * fv / 2; z0 = max(p0[4], p1[4])
                        if any((Pq(js, cv) - c).length < r + w_ * flen * 0.7 for c, r in self.keepouts):
                            continue
                        slab([Pq(js - w_, cv - hv) + nrm * z0, Pq(js + w_, cv - hv) + nrm * z0, Pq(js + w_, cv + hv) + nrm * z0, Pq(js - w_, cv + hv) + nrm * z0],
                             nrm, rnd.uniform(tlo, thi) * 0.7, rnd.choices(names, wts)[0], rnd.random() < rshare)
        for k, (V, Fc) in buckets.items():
            if V:
                self._obj('%s_plates_%s' % (name, k), V, Fc, k, grp='hull')
        if RV:
            self._obj('%s_rivets' % name, RV, RF, 'iron', grp='hull')
        if spec.get('inv'):
            for iid in ([spec['inv']] if isinstance(spec['inv'], str) else spec['inv']):
                self.built.append(dict(id=name + '_plates', kind='plate', inv=[iid], shaped=True, detailed=kept > 0,
                                       subs=['slab', 'step', 'bevel', 'rivet']))

    def _kept_out(self, A, du, dv, nrm, u0, u1, v0, v1, flen, fw):
        """True when a plate (the face patch u0..u1, v0..v1) comes within a keep-out's radius of its centre"""
        for c, r in self.keepouts:
            d = c - A
            if abs(d.dot(nrm)) > r + 0.6:
                continue
            # parametric position of the keep-out centre on the face (du, dv are not quite orthogonal: solve the 2 x 2)
            a11, a12, a22 = du.dot(du), du.dot(dv), dv.dot(dv)
            b1, b2 = d.dot(du), d.dot(dv)
            det = a11 * a22 - a12 * a12
            if abs(det) < 1e-9:
                continue
            u = (b1 * a22 - b2 * a12) / det; v = (a11 * b2 - a12 * b1) / det
            if u0 - r / flen <= u <= u1 + r / flen and v0 - r / fw <= v <= v1 + r / fw:
                return True
        return False

    def loft_rings(self, name, rings, m, plates=None, inside=False, grp=None, cap=True):
        """a solid through explicit section rings (lists of world points, the same count each, in order along the
        mass): the crescent's layers and the ring arcs. plates: as loft (faces = indices into a ring's edges)"""
        verts = [tuple(v) for r in rings for v in r]
        n = len(rings[0])
        faces = []
        for i in range(len(rings) - 1):
            for j in range(n):
                a, b = i * n + j, i * n + (j + 1) % n
                faces.append((a, b, b + n, a + n))
        if cap:
            faces.append(tuple(range(n))[::-1]); faces.append(tuple(range((len(rings) - 1) * n, len(rings) * n)))
        ob = self._obj(name, verts, faces, m, inside, grp=grp)
        if plates:
            self._pending.append((name, [[tuple(v) for v in r] for r in rings], plates))
        return ob

    def strip(self, name, pts, w=0.05, t=0.04, normals=None, m='corona', grp=None):
        """a thin raised strip along a polyline (the corona line on a shade rim): w wide across, t proud along normals"""
        V, F = [], []
        pts = [Vector(p) for p in pts]
        for i, p in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            nrm = Vector(normals[i]) if normals else Vector((0, 0, 1))
            side = d.cross(nrm).normalized()
            for q in (p - side * w / 2, p + side * w / 2, p + side * w / 2 + nrm * t, p - side * w / 2 + nrm * t):
                V.append(tuple(q))
        for i in range(len(pts) - 1):
            for j in range(4):
                a, b = i * 4 + j, i * 4 + (j + 1) % 4
                F.append((a, b, b + 4, a + 4))
        F.append((3, 2, 1, 0)); o = (len(pts) - 1) * 4; F.append((o, o + 1, o + 2, o + 3))
        return self._obj(name, V, F, m, grp=grp)

    def finish(self):
        """build the deferred hull plates, now that every mount has claimed its keep-out"""
        for name, rings, spec in self._pending:
            self._plates(name, rings, spec)
        self._pending = []
        if KIT_NAME == 'eclipse':
            HP.finish_surfaces(self)
        if finish_exterior := getattr(HP, 'finish_exterior', None):
            finish_exterior(self)
        # Interior Kit V2 (issue 1743, R416 Layer 3, RULEBOOK 5.4): the modeled interior around every inside the sheet built,
        # box-projected UVs for the faction's shared interior trim maps, and the V2 mark the export records
        if any(o.type == 'MESH' for o in self.cin.objects) and not getattr(self, 'interior_kit_off', False):
            import importlib.util
            sp = importlib.util.spec_from_file_location('interior_kit', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'interior_kit.py'))
            ik = importlib.util.module_from_spec(sp); sp.loader.exec_module(ik)
            s_ = ik.dress(self, KIT_NAME)
            self.interior_summary = s_
            self.inside.append(dict(kind='note', name='interior kit v2', note='Modeled interior (issue 1743): %d pieces of machinery, ribs, '
                                    'girders and frames inside the rooms, decks and bulkheads (%d left out at the skin); box UVs for the %s '
                                    'interior trim maps, one tile per %.2f units.' % (s_['pieces'], s_['dropped_outside'], s_['faction'], s_['tile'])))

    def box(self, name, x0, x1, y0, y1, z0, z1, m, ch=0.0, inside=False, taper=0.0, plates=None, grp=None):
        """axis box from x0 (aft) to x1 (fore), y0 (stbd) to y1 (port); taper shrinks the fore end"""
        hw = (y1 - y0) / 2; yo = (y1 + y0) / 2
        secs = [(x1, hw - taper, hw - taper, z0, z1 - taper * 0.5, ch, ch * 0.5, yo), (x0, hw, hw, z0, z1, ch, ch * 0.5, yo)]
        return self.loft(name, secs, m, inside, plates=plates, grp=grp)

    def cyl(self, name, p0, p1, r0, m, r1=None, n=16, inside=False, cap=True, grp=None):
        p0, p1 = Vector(p0), Vector(p1)
        r1 = r0 if r1 is None else r1
        ax = (p1 - p0).normalized()
        u = ax.orthogonal().normalized(); w = ax.cross(u)
        verts = []
        for (p, r) in ((p0, r0), (p1, r1)):
            for i in range(n):
                a = 2 * math.pi * i / n
                verts.append(p + (u * math.cos(a) + w * math.sin(a)) * r)
        faces = [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
        if cap:
            faces.append(tuple(range(n))[::-1]); faces.append(tuple(range(n, 2 * n)))
        return self._obj(name, verts, faces, m, inside, smooth=True, grp=grp)

    # ---------- surface helpers ----------
    def hull(self, sections, m='soot', shell=0.25, plates=None, rounded=False, pexp=None, n=None, smooth=False, wobble=None):
        """pexp: (deck exponent, flank and belly exponent) of the rounded section for this hull (default P_TOP, P_BOT);
        n: points round each section (24 by default); smooth: smooth shading (grown hulls, issue 623)"""
        self.hull_sections = sections
        self.hull_rounded = rounded
        self.p_top, self.p_bot = pexp or (P_TOP, P_BOT)
        self.wobble = wobble   # (amplitude, seed): the grown hull's unevenness, no flat faces and no straight lines (issue 623)
        return self.loft(self.code + '_hull', sections, m, shell=shell, plates=plates, rounded=rounded, pexp=pexp, n=n, smooth=smooth, wobble=bool(wobble))

    def open_hull(self, pos, axis, r, reach=1.5, keep_grp=None, depth=0.0):
        """cut the hull open where an organ's opening goes into the body (Ryan, Nov 21 2026, C14 run H: "There are no actual
        holes, it's just caps"): faces whose centre lies within r of the opening's axis and within reach of pos along it are
        removed from the hull and from every other outside mesh there (armour bands, hull detail), so the organ's own bore
        shows through instead of skin or a plate closing it like a cap. The hull's shell (solidify, rim on) walls the cut.
        keep_grp: the organ's own group, left whole. depth: how far the organ's bore runs in below pos; inside rooms are cut
        clear of the bore down to it, so no room shows down an open mouth (the game draws them on an intact hull). Call it
        after the armour and the inside rooms. Returns the number of faces removed."""
        import bmesh
        p0 = Vector(pos); ax = Vector(axis).normalized(); n = 0
        for ob in [o for o in list(self.coll.objects) + list(self.cin.objects) if o.type == 'MESH' and (keep_grp is None or o.get('grp') != keep_grp)]:
            inside = bool(ob.get('inside'))
            if inside and not depth:
                continue
            lo = -(depth + 1.0) if inside else -reach
            # rooms are cleared wider than the cut: a room corner beside the hole would see out through it and read as
            # outside its plating in the death seam check (C14 run I: 18 such triangles)
            rr = r * 1.6 if inside else r
            mw = ob.matrix_world
            bm = bmesh.new(); bm.from_mesh(ob.data)
            kill = []
            for f in bm.faces:
                # any corner in the opening: a band or a shell sliver half in the bore would show as a shard down the hole
                for v in f.verts:
                    d = mw @ v.co - p0
                    along = d.dot(ax)
                    if lo < along < reach and (d - ax * along).length < rr:
                        kill.append(f)
                        break
            if kill:
                bmesh.ops.delete(bm, geom=kill, context='FACES')
                bm.to_mesh(ob.data); ob.data.update(); n += len(kill)
                ob['open_cut'] = 1   # export7: the solidify rim round the cut takes the outside material
            bm.free()
        return n

    def hpt(self, x, th, out=0.0):
        """a point on the rounded hull at station x and section angle th (radians: 0 = port beam, pi/2 = the top, -pi/2 the
        belly), pushed `out` along the outward normal: (point, normal). For laying grown detail on the hull (issue 623)."""
        def at(x_, t_):
            s_ = sec_at(self.hull_sections, x_)
            c, sn = math.cos(t_), math.sin(t_)
            p = self.p_top if sn >= 0 else self.p_bot
            hw = s_[1] if c >= 0 else s_[2]
            zc = (s_[3] + s_[4]) / 2; hz = (s_[4] - s_[3]) / 2
            return Vector((x_, hw * math.copysign(abs(c) ** (2.0 / p), c), zc + hz * math.copysign(abs(sn) ** (2.0 / p), sn)))
        p0 = at(x, th)
        tx = at(x + 0.02, th) - at(x - 0.02, th); tt = at(x, th + 0.01) - at(x, th - 0.01)
        nrm = tt.cross(tx)
        if nrm.length < 1e-9:
            nrm = Vector((0, math.cos(th), math.sin(th)))
        nrm.normalize()
        s_ = sec_at(self.hull_sections, x)
        if nrm.dot(p0 - Vector((x, 0, (s_[3] + s_[4]) / 2))) < 0:
            nrm = -nrm
        if getattr(self, 'wobble', None):
            zc0 = (s_[3] + s_[4]) / 2; rd = Vector((0, p0.y, p0.z - zc0))
            if rd.length > 1e-9:
                p0 = p0 + rd.normalized() * self.wob(x, th % (2 * math.pi))
        return p0 + nrm * out, nrm

    def surf(self, x, side, z):
        """the hull's flank surface y at station x and height z (rounded or octagonal section), signed by side"""
        s = sec_at(self.hull_sections, x)
        hw = s[1] if side > 0 else s[2]
        zb, zt = s[3], s[4]
        if getattr(self, 'hull_rounded', False):
            zc = (zb + zt) / 2; hz = (zt - zb) / 2
            u = max(-1.0, min(1.0, (z - zc) / hz)); p = getattr(self, 'p_top', P_TOP) if u >= 0 else getattr(self, 'p_bot', P_BOT)
            sn = abs(u) ** (p / 2.0); cs = max(0.0, 1 - sn * sn) ** 0.5
            return side * hw * cs ** (2.0 / p)
        return side * hw

    def band(self, name, xs, zb, zt, out, m, plates=None, k=5):
        """an armour belt that follows the hull's curve (round 3c): at each station the hull's flank between zb and zt on both
        sides, pushed out by `out` along the surface normal; the ring closes across the inside of the hull"""
        rings = []
        for x in xs:
            port = []; stbd = []
            for i in range(k):
                z = zt - (zt - zb) * i / (k - 1)
                for side, lst in ((1, port), (-1, stbd)):
                    n = self.surf_n(x, side, z)
                    lst.append((x, self.surf(x, side, z) + n[1] * out, z + n[2] * out))
            rings.append(port + stbd[::-1])
        n = len(rings[0])
        verts = [v for r in rings for v in r]
        faces = []
        for i in range(len(rings) - 1):
            for j in range(n):
                a, b = i * n + j, i * n + (j + 1) % n
                faces.append((a, b, b + n, a + n))
        faces.append(tuple(range(n))[::-1]); faces.append(tuple(range((len(rings) - 1) * n, len(rings) * n)))
        ob = self._obj(name, verts, faces, m)
        if plates:
            # plates only on the outer faces (the port run, then the starboard run), never across the inside
            outer = list(range(0, k - 1)) + list(range(k, 2 * k - 1))
            self._pending.append((name, rings, dict(plates, faces=outer)))
        return ob

    def surf_n(self, x, side, z):
        """outward normal of the hull flank at (x, z) on one side (from the section's curve)"""
        y1, y2 = self.surf(x, side, z - 0.05), self.surf(x, side, z + 0.05)
        n = Vector((0, side * 0.1, -side * (y2 - y1)))
        return tuple(n.normalized())

    def deck_z(self, x, y):
        """the hull's top at station x and offset y (the rounded section's deck curve)"""
        s = sec_at(self.hull_sections, x)
        hw = s[1] if y >= 0 else s[2]; zb, zt = s[3], s[4]
        if not getattr(self, 'hull_rounded', False):
            return zt
        zc = (zb + zt) / 2; hz = (zt - zb) / 2
        f = min(1.0, abs(y) / hw); pt = getattr(self, 'p_top', P_TOP)
        return zc + hz * max(0.0, 1 - f ** pt) ** (1 / pt)

    def top_z(self, x, sections=None):
        s = sec_at(sections or self.hull_sections, x)
        return s[4]

    def side_y(self, x, side, z=None, sections=None):
        s = sec_at(sections or self.hull_sections, x)
        hw = s[1] if side > 0 else s[2]
        yo = s[7] if len(s) > 7 else 0.0
        return yo + side * hw

    # ---------- parts from the faction kit ----------
    def plate_clear(self):
        """the keep-outs for the Sunward forged cladding (issue 3155 run 2): each mount's fitted box where emit recorded one,
        the plain (centre, radius) otherwise. Other users of keepouts keep the round form. A turret's ring is cut round (its
        box's larger half), so the round seat plate_seats lays under it covers the whole cut (issue 3155, Ryan Dec 8)."""
        out = []
        for i, k in enumerate(self.keepouts):
            f = self.keepout_fit.get(i)
            if f is not None and i in self.keepout_turret:
                out.append((f[0], max(f[2], f[3])))
            elif f is not None:
                nrm = self.keepout_normal.get(i)
                out.append(f + (nrm,) if nrm is not None else f)
            else:
                out.append(k)
        return out

    def plate_seats(self):
        """issue 3155 (Ryan Dec 8 2026, Hammer pilot: turrets on "a grate or vent", plates that "cut off early"): the edge
        pieces the Sunward forged cladding lays round each fitted mount it is cut round, (centre, half length, half reach,
        solid): solid for a turret (a round forged seat under its ring), else a riveted coaming (parts.py fitting_seat)."""
        return [(f[0], f[2], f[3], i in self.keepout_turret) + tuple(self.keepout_hole.get(i, (f[2], f[3])))
                for i, f in sorted(self.keepout_fit.items())]

    def emit(self, fid, part, M, inv=(), keep=True, keep_r=None, pivot=None):
        """place a kit part: transform it, write one object per (role, material), register it for the inventory ticks
        and its mount footprint as a plate keep-out"""
        part.transform(M)
        self.seats[fid] = tuple(M.translation)
        groups = {}
        names = []
        doors = []
        xs = {}
        for c in part.comps:
            if c['role'] == 'door':
                doors.append(c)
                names.append(c['name'])
                continue
            key = (c['role'], c['mat'])
            V, F = groups.setdefault(key, ([], []))
            o = len(V); V.extend(c['verts']); F.extend([tuple(x + o for x in f) for f in c['faces']])
            names.append(c['name'])
            # a piece the kit marks c['cross_ok'] (it wraps or pierces by design, the kit says why) is no crossing unit
            xi, xn, xu, xm = xs.setdefault(key, ([], [], [], []))
            xi.extend([len(xn)] * len(c['faces'])); xn.append(c['name']); xu.append(None if c.get('cross_ok') else ('@' + c['tie'] if c.get('tie') else ''))
            xm.append(c['mat'])
        piv = None
        if pivot is not None:
            # R219: a turret's turning pieces hang from a pivot empty at the ring centre (local +Z = the mount normal),
            # their mesh in the pivot's own frame, so the game can turn the pivot about its up axis
            piv = bpy.data.objects.new(fid + '_turret', None)
            self.coll.objects.link(piv)
            piv.empty_display_type = 'ARROWS'; piv.empty_display_size = 0.6
            piv.matrix_world = M
            for k_, v_ in pivot.items():
                piv[k_] = v_
            Minv = M.inverted()
        for (role, m), (V, F) in groups.items():
            if role == 'turn' and piv is not None:
                ob = self._obj('%s_%s_%s' % (fid, role, m), [Minv @ v for v in V], F, m, grp=fid, role=role, smooth=getattr(HP, 'SMOOTH', False))
                ob.parent = piv
                ob['turret'] = 1
            else:
                ob = self._obj('%s_%s_%s' % (fid, role, m), V, F, m, grp=fid, role=role, smooth=getattr(HP, 'SMOOTH', False))
                if part.kind == 'gun':
                    ob['turret'] = 1 if pivot is not None else 0
                    if pivot is None:
                        ob['gun_fixed'] = 1
            self.xunits[ob.name] = xs[(role, m)]
        R3 = M.to_3x3()
        for c in doors:
            # issue 1543: a door lobe is its own object (it turns on its hinge in the game), a body part of its organ, with its
            # hinge point, turning axis (a negative turn opens it), the door's centre and the way out, all in world space;
            # export7.py hangs it on a door_<n>_lobe_<k> node (HARDPOINTS.md "Doors")
            k_ = int(''.join(ch for ch in c['name'] if ch.isdigit()) or 0)
            ob = self._obj('%s_door_%d' % (fid, k_), c['verts'], c['faces'], c['mat'], grp=fid, role='body', smooth=getattr(HP, 'SMOOTH', False))
            ob['door_lobe'] = 1; ob['door'] = fid; ob['door_k'] = k_
            ob['door_hinge'] = list(M @ Vector(c['hinge'])); ob['door_axis'] = list((R3 @ Vector(c['axis'])).normalized())
            ob['door_centre'] = list(M @ Vector(c['centre'])); ob['door_out'] = list((R3 @ Vector((0, 0, 1))).normalized())
            # the lobe's own vertices where these points were written: the stages after the sheet move and scale the whole ship
            # into the export frame, so export7 fits that move from these to the lobe's vertices then and carries the hinge with it
            ob['door_src'] = [float(x) for v in c['verts'] for x in v]
        for ob in [o for o in self.coll.objects if o.get('grp') == fid and o.type == 'MESH']:
            # R226: the part's kind and whether it is a machine, from the faction kit (parts.py MACHINES); the audit reads them
            ob['part_kind'] = part.kind; ob['machine'] = int(part.kind in getattr(HP, 'MACHINES', ()))
        if keep:
            mv = [v for c in part.comps if c['role'] == 'mount' for v in c['verts']]
            if mv:
                o = M.translation
                r = keep_r or min(2.5, max((v - o).length for v in mv) * 1.05)
                self.keepouts.append((Vector(o), r))
                if not keep_r:
                    # issue 3155 run 2: the mount's own footprint for the forged cladding (plate_clear): a box along the ship
                    # (half length) by the reach across it, so a long low mount (S11's torpedo casemate: a 1.1 sphere over the
                    # whole bow) no longer leaves the deck and facets round it bare
                    wv = [Vector(v) for v in mv]   # part.transform(M) already placed them
                    lo = Vector([min(v[i] for v in wv) for i in range(3)])
                    hi = Vector([max(v[i] for v in wv) for i in range(3)])
                    c = (lo + hi) / 2
                    # issue 3155 run 4: record the mount normal so stern engines (-X) never cut flank/deck plating,
                    # and measure keepout_hole in the mount plane so protruding gun barrels or tall spires never
                    # inflate a coaming's hole past its own facet
                    mount_nrm = Vector((-1., 0., 0.)) if part.kind == 'engine' else M.to_3x3().col[2].normalized()
                    hv = max(Vector((0, v.y - c.y, v.z - c.z)).length for v in wv)
                    idx_k = len(self.keepouts) - 1
                    self.keepout_fit[idx_k] = (c, 0., (hi.x - lo.x) / 2 * 1.05, hv * 1.05)
                    if part.kind == 'engine':
                        self.keepout_normal[idx_k] = mount_nrm
                    # issue 3155: the whole part's reach round that centre in the mount plane, so a coaming's hole clears every piece of it
                    av = [Vector(v) for cc in part.comps for v in cc['verts']]
                    flat_av = [(v - c) - mount_nrm * (v - c).dot(mount_nrm) for v in av]
                    self.keepout_hole[idx_k] = (
                        max(abs(d.x) for d in flat_av) * 1.05, max(math.hypot(d.y, d.z) for d in flat_av) * 1.05)
                    if pivot is not None:
                        self.keepout_turret.add(idx_k)
        inv = [inv] if isinstance(inv, str) else list(inv)
        typ = getattr(part, 'type', part.kind)   # a kit may name a part's own type (Eclipse weapons, R221); default its kind
        self.built.append(dict(id=fid, kind=part.kind, type=typ, inv=inv, shaped=True, detailed=HP.detail_ok(typ, names),
                               subs=sorted({n.rstrip('0123456789').split('_')[-1] for n in names})))
        return part

    def mark(self, iid, kind, subs, fid=None):
        """register hull shaping (type hull, tier, rib, pylon) for the inventory: subs are the sub-parts actually built"""
        need = HP.SUBPARTS.get(kind, [])
        self.built.append(dict(id=fid or iid, kind=kind, inv=[iid], shaped=True, detailed=all(s in subs for s in need), subs=list(subs)))

    @staticmethod
    def aim_vec(yaw, pitch):
        y, p = math.radians(yaw), math.radians(pitch)
        return Vector((math.cos(y) * math.cos(p), math.sin(y) * math.cos(p), math.sin(p)))

    def gun(self, fid, pos, yaw, pitch=0.0, barrels=1, cal=0.12, blen=2.0, mount='turret', normal=(0, 0, 1),
            slot='', weapon='', src='picture', note='', size=1.0, inv=(), variant=0, band=None, kw=None, fixed=False, part=None):
        """a gun from the kit. turret: on a deck (normal +Z) or the belly (-Z), rest aim yaw, barrels elevated pitch.
        casemate: on a flank (normal +-Y), the ball in the sponson's outer face, barrels trained yaw (from the bow)."""
        assert -100 < yaw < 100, fid + ' would aim aft'
        p = Vector(pos); nrm = Vector(normal).normalized()
        import inspect
        wk = {'weapon': weapon} if 'weapon' in inspect.signature(HP.gun).parameters else {}   # R221: a kit that builds each weapon its own way
        wk.update(kw or {})   # a kit's own options (the Chorus tendril count, the mane; issue 623)
        if abs(nrm.z) > 0.5:
            fwd = Vector((math.cos(math.radians(yaw)), math.sin(math.radians(yaw)), 0))
            part = part if part is not None else HP.gun(barrels, cal, blen, size, 'turret', pitch=pitch, variant=variant, **wk)
            M = HP.frame(p, fwd, nrm)
            kind = 'belly turret' if nrm.z < 0 else 'turret'
        else:
            # train: the angle from the flank normal toward the bow
            aim = self.aim_vec(yaw, pitch)
            train = math.degrees(math.acos(max(-1, min(1, aim.dot(nrm)))))
            part = part if part is not None else HP.gun(barrels, cal, blen, size, 'casemate', pitch=90 - train, variant=variant, **wk)
            M = HP.frame(p, Vector((1, 0, 0)), nrm)
            kind = 'casemate'
        lo_, hi_ = ARCS.get(slot or 'T', (-180.0, 180.0))
        pv = None
        if fixed:
            kind = 'fixed organ'   # a weapon that does not turn on a mount (the Chorus mane, issue 623): never marked as a turret
        if kind not in ('casemate', 'fixed organ'):
            pv = dict(turret=1, slot=slot or 'T', weapon=weapon, arc_lo=lo_, arc_hi=hi_, arc_deg=hi_ - lo_, rest_yaw=float(yaw),
                      rest_pitch=float(pitch), turns_about='local +Z (the mount normal)', arc_frame='bearing from the bow, + to port (core.js inArc)')
        part = self.emit(fid, part, M, inv, pivot=pv)
        fd = part.fit
        piv = fd['pivot'][1] if kind != 'casemate' else fd['trunnion'][1]
        if fixed:
            for ob in self.coll.objects:
                if ob.get('grp') == fid and ob.get('role') != 'mount':
                    ob['gun_fixed'] = 1; ob['turret'] = 0
        self.fitdata.append(dict(id=fid, kind='gun', slot=slot, pivot=tuple(piv), up=tuple(nrm), mount='spinal' if fixed else kind, ring=tuple(p), rest_yaw=yaw,
                                 reach=fd['reach'], band=band or ((0, 10, 20, 30, 45, 60) if weapon in ('flak', 'spores') else (0, 10, 20, 30) if kind not in ('casemate', 'fixed organ') else (-10, 0, 10, 20)),
                                 muzzles=[tuple(m[1]) for m in fd['muzzles']], cal=cal * 1.55, hous_r=fd['radius'], rest_pitch=pitch,
                                 aim=tuple(fd['aim'][1]), bore=cal / 2))   # aim, bore: the barrel axis and radius the recipe's hard points read
        wn = getattr(HP, 'WEAPONS', {}).get(weapon, {}).get('name')
        what = '%s %s' % ({1: 'single', 2: 'twin', 3: 'triple'}.get(barrels, str(barrels)), kind)
        if hasattr(HP, 'gun_what'):
            what = HP.gun_what(part, kind)   # a kit that names its own organs (the Chorus, issue 623)
        self.features.append(dict(id=fid, kind='gun', what=('%s, %s' % (wn.lower(), what)) if wn else what,
                                  count=barrels, pos=tuple(p), aim=(yaw, pitch), slot=slot, weapon=weapon, src=src, note=note,
                                  muzzle=[tuple(m[1]) for m in fd['muzzles']], normal=tuple(nrm), inv=list(inv) if not isinstance(inv, str) else [inv]))

    def launcher(self, fid, pos, rows, cols, cell=0.44, depth=2.0, yaw=0.0, pitch=8.0, slot='', weapon='', src='picture', note='',
                 inv=(), variant=0):
        """a rocket rack from the kit on its ring at pos (deck), cells facing yaw, raised pitch"""
        p = Vector(pos)
        part = HP.rocket_rack(rows, cols, cell, depth, variant=variant)
        # the box pitches up about the yoke: rotate the non-mount comps about the trunnion line
        piv = Vector((-depth * 0.48, 0, 0.35 * cell + 0.25 * cell))
        R = Matrix.Translation(piv) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y') @ Matrix.Translation(-piv)
        for c in part.comps:
            if c['role'] != 'mount':
                c['verts'] = [R @ v for v in c['verts']]
        for e in part.fit['exits']:
            e['pos'] = ('p', R @ e['pos'][1]); e['axis'] = ('d', (R.to_3x3() @ e['axis'][1]).normalized())
        M = HP.frame(p, Vector((math.cos(math.radians(yaw)), math.sin(math.radians(yaw)), 0)), (0, 0, 1))
        part = self.emit(fid, part, M, inv)
        ex = [dict(pos=tuple(e['pos'][1]), axis=tuple(e['axis'][1]), r=e['radius']) for e in part.fit['exits']]
        # R221: the firing lane forward of the cells and the backblast aft of the rack, as boxes that widen with distance;
        # a gun inside either (resting or turned through its arc) is a LANE clash in clash.py even when no mesh touches
        dv = sum((Vector(e['axis']) for e in ex), Vector()).normalized()
        cv = sum((Vector(e['pos']) for e in ex), Vector()) / len(ex)
        uv = Vector((0, 0, 1)).cross(dv).normalized(); wv = dv.cross(uv).normalized()
        hu = max(abs((Vector(e['pos']) - cv).dot(uv)) + e['r'] for e in ex) + 0.1
        hw = max(abs((Vector(e['pos']) - cv).dot(wv)) + e['r'] for e in ex) + 0.1
        lane = dict(apex=tuple(cv), dir=tuple(dv), u=tuple(uv), w=tuple(wv), hu=hu, hw=hw, half=4.0, length=self.length * 0.8, what='firing lane')
        blast = dict(apex=tuple(cv - dv * depth), dir=tuple(-dv), u=tuple(uv), w=tuple(wv), hu=hu, hw=hw, half=15.0,
                     length=max(2.5 * depth, 0.15 * self.length), what='backblast')
        self.fitdata.append(dict(id=fid, kind='launcher', slot=slot, lanes=[lane, blast],
                                 apertures=[dict(pos=e['pos'], dir=e['axis'], r=e['r'], length=self.length * 0.8, cone=4.0, what='launch cell') for e in ex]))
        self.features.append(dict(id=fid, kind='launcher', what='rocket rack, %d by %d cells' % (rows, cols), count=rows * cols,
                                  pos=tuple(p), aim=(yaw, pitch), slot=slot, weapon=weapon, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def engine(self, fid, pos, r, length, bell=1.25, src='picture', note='', inv=(), nose='dome', body_r=None, rings=3, kw=None):
        """an engine from the kit: pos is the centre of the bell exit; the housing runs forward `length`; exhaust aft"""
        p = Vector(pos)
        rex = r * bell
        part = HP.engine_bell(rex, length, bell_len=rex * 1.1, body_r=body_r or r, rings=rings, nose=nose, **(kw or {}))
        part = self.emit(fid, part, HP.frame(p, (1, 0, 0), (0, 0, 1)), inv)
        rad = part.fit['radius']
        self.fitdata.append(dict(id=fid, kind='engine', cones=[dict(apex=tuple(p), dir=(-1, 0, 0), r0=rad, half=12.0,
                                                                    length=max(2.5 * 2 * rad, 0.22 * self.length))]))
        feature = dict(id=fid, kind='engine', what=(getattr(HP, 'ENGINE_WHAT', 'engine, bell %.1f across') % (2 * rad)), count=1,
                       pos=tuple(p), aim=(180.0, 0.0), src=src, note=note, exit=tuple(p), radius=rad, inv=[inv] if isinstance(inv, str) else list(inv))
        if ((kw or {}).get('craft') or part.fit.get('rectangular_exit')) and 'w' in part.fit and 'h' in part.fit:
            feature['aperture'] = [part.fit['w'], part.fit['h']]
        if 'shape' in part.fit:
            feature['shape'] = str(part.fit['shape'])
        elif feature.get('aperture'):
            feature['shape'] = 'rect'
        for key in ('width', 'height', 'aspect', 'recess', 'inner_r'):
            if key in part.fit:
                feature[key] = float(part.fit[key])
        self.features.append(feature)

    def tube(self, fid, pos, r, depth, hood=0.0, grille=False, src='picture', note='', inv=(), what='front tube', bands=2, yaw=0.0, pitch=0.0):
        """a launch tube or scoop from the kit, mouth at pos, facing yaw/pitch"""
        p = Vector(pos)
        part = HP.launch_tube(r, depth, hood=hood, grille=grille, bands=bands)
        part = self.emit(fid, part, HP.frame(p, self.aim_vec(yaw, pitch), (0, 0, 1)), inv, keep_r=r * 1.4)
        self.fitdata.append(dict(id=fid, kind='tube', apertures=[dict(pos=tuple(p + self.aim_vec(yaw, pitch) * r * 0.1), dir=tuple(self.aim_vec(yaw, pitch)),
                                                                      length=self.length * 0.5, cone=6.0, what='mouth', r=r * 0.8)]))
        self.features.append(dict(id=fid, kind='intake', what='%s, %.1f across, %.1f deep' % (what, 2 * r, depth), count=1,
                                  pos=tuple(p), aim=(yaw, pitch), src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def dish(self, fid, pos, r, yaw=0.0, pitch=15.0, src='picture', note='', inv=(), post=0.9):
        p = Vector(pos)
        part = HP.dish(r, post=post)
        # tilt the bowl (everything above the base) by pitch about the yoke
        h = r * post
        R = Matrix.Translation((0, 0, h)) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y') @ Matrix.Translation((0, 0, -h))
        for c in part.comps:
            if c['name'] not in ('base', 'post'):
                c['verts'] = [R @ v for v in c['verts']]
        part = self.emit(fid, part, HP.frame(p, (math.cos(math.radians(yaw)), math.sin(math.radians(yaw)), 0), (0, 0, 1)), inv)
        d = self.aim_vec(yaw, pitch)
        self.fitdata.append(dict(id=fid, kind='dish', apertures=[dict(pos=tuple(p + Vector((0, 0, h)) + d * r * 0.9), dir=tuple(d), length=3.0,
                                                                      cone=8.0, what='dish beam', r=r * 0.5)]))
        self.features.append(dict(id=fid, kind='dish', what='listening dish, %.1f across' % (2 * r), count=1,
                                  pos=tuple(p), aim=(yaw, pitch), src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def claw(self, fid, hinge, pts, w=0.45, src='picture', note='', name='boarding claw', inv=(), fingers=3, housing=None):
        """a claw or grapple from the kit: hinge drum at `hinge` (axis across the ship), segments through pts (world);
        housing (x0, x1, y0, y1, z0, z1): the armoured box the hinge sits in, part of the claw's mount"""
        h = Vector(hinge)
        if housing:
            self.box(fid + '_housing', *housing, 'steel', ch=0.12, grp=fid).__setitem__('role', 'mount')
        part = HP.claw(w * 0.5, [Vector(q) - h for q in pts], w=w, fingers=fingers)
        part = self.emit(fid, part, Matrix.Translation(h), inv, keep_r=w)
        self.features.append(dict(id=fid, kind='claw', what='%s, %d segments, %d fingers' % (name, len(pts), fingers), count=1,
                                  pos=tuple(h), aim=(0.0, -60.0), src=src, note=note, tip=tuple(part.fit['tip'][1]), inv=[inv] if isinstance(inv, str) else list(inv)))

    def claw_arm(self, fid, shoulder, pts, w=0.42, hook=1.0, fork=0.45, src='picture', note='', inv=(), housing=None):
        """an articulated grabber arm from the kit (R229): shoulder hinge at `shoulder` (axis across the ship), knuckles
        through pts (world), a forked pincer at the last point curling toward hook (+1 down, -1 up). housing (x0, x1, y0,
        y1, z0, z1): the armoured box the shoulder bracket bolts into, part of the arm's mount"""
        h = Vector(shoulder)
        if housing:
            self.box(fid + '_housing', *housing, 'steel', ch=0.08, grp=fid).__setitem__('role', 'mount')
        part = HP.claw_arm([Vector(q) - h for q in pts], w=w, hook=hook, fork=fork)
        part = self.emit(fid, part, Matrix.Translation(h), inv, keep_r=w)
        self.features.append(dict(id=fid, kind='claw', what='grabber arm, %d segments, knuckles, rams, forked pincer' % len(pts), count=1,
                                  pos=tuple(h), aim=(0.0, 0.0), src=src, note=note, tip=tuple(part.fit['tip'][1]), inv=[inv] if isinstance(inv, str) else list(inv)))

    def prong(self, fid, root, length, width=0.4, thick=0.12, hook=0.35, yaw=0.0, droop=0.0, joints=2, src='picture', note='', inv=(),
              housing=None):
        """a long flat jaw prong from the kit, hinged at root, reaching forward (yaw toward port +)"""
        h = Vector(root)
        if housing:
            self.box(fid + '_housing', *housing, 'steel', ch=0.08, grp=fid)
        part = HP.prong(length, width, thick, hook=hook, joints=joints, droop=droop)
        part = self.emit(fid, part, HP.frame(h, self.aim_vec(yaw, 0), (0, 0, 1)), inv, keep_r=width)
        self.features.append(dict(id=fid, kind='claw', what='jaw prong, %.1f long, hooked tip' % length, count=1, pos=tuple(h), aim=(yaw, 0.0),
                                  src=src, note=note, tip=tuple(part.fit['tip'][1]), inv=[inv] if isinstance(inv, str) else list(inv)))

    def chain(self, fid, pts, r=0.045, src='picture', note='', inv=(), link=0.3):
        part = HP.chain(pts, link=link, r=r)
        self.emit(fid, part, Matrix.Identity(4), inv, keep=False)
        self.features.append(dict(id=fid, kind='chain', what='lashing chain, taut between lugs', count=1,
                                  pos=tuple(Vector(pts[0])), end=tuple(Vector(pts[-1])), aim=None, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def thruster(self, fid, pos, normal, src='designed', note='', inv=(), r=0.35):
        p = Vector(pos); n = Vector(normal).normalized()
        # issue 2460 round 2 (Ryan's Nov 30 playtest, the Archive-ship's "diagonal pieces stuck on"): the quad's roll came from
        # n.orthogonal(), an arbitrary direction, so on a slanted face it sat at 45 degrees to every hull line. Round 3 (Astra,
        # Neon): its long axis d runs along the ship (ship +X laid on the face), or across the beam (ship +Y) on a face that
        # looks fore or aft; each kit says which local axis is its thruster's long one (THRUSTER_LONG, 'y' unless it says 'x':
        # the Chorus siphon's collar is long in x).
        d = Vector((1.0, 0.0, 0.0)) - n * n.x
        if d.length < 0.3:
            d = Vector((0.0, 1.0, 0.0)) - n * n.y
        d.normalize()
        g = d if getattr(HP, 'THRUSTER_LONG', 'y') == 'x' else d.cross(n)
        part = self.emit(fid, HP.thruster(r), HP.frame(p, g.normalized(), n), inv)
        self.fitdata.append(dict(id=fid, kind='thruster', cones=[dict(apex=tuple(p + n * 0.3 * r / 0.35), dir=tuple(n), r0=0.25 * r / 0.35, half=20.0,
                                                                  length=1.2 * max(0.6, r / 0.35))]))
        feat = dict(id=fid, kind='thruster', what='attitude thruster quad', count=1, pos=tuple(p),
                    aim=None, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv))
        mouths = [tuple(m[1]) for m in part.fit.get('mouths', [])]
        if mouths:
            feat['mouths'] = mouths
            out_fit = part.fit.get('out')
            feat['mouth_dir'] = tuple(out_fit[1]) if out_fit else tuple(n)
            mouth_dirs = [tuple(md[1]) for md in part.fit.get('mouth_dirs', [])]
            if len(mouth_dirs) == len(mouths):
                feat['mouth_dirs'] = mouth_dirs
            if 'bore_radius' in part.fit:
                feat['bore_radius'] = float(part.fit['bore_radius'])
        self.features.append(feat)
        return feat

    def _surface_part(self, fid, part, pos, normal, up_hint, inv, what, kind, src, note, aperture=0.0, keep=True):
        p = Vector(pos); n = Vector(normal).normalized()
        u = Vector(up_hint)
        # local +Z = the surface normal; local +X lies along up_hint projected into the surface
        part = self.emit(fid, part, HP.frame(p, u - n * u.dot(n) if (u - n * u.dot(n)).length > 1e-4 else n.orthogonal(), n) @
                         Matrix.Rotation(0, 4, 'Z'), inv, keep=keep)
        if aperture:
            self.fitdata.append(dict(id=fid, kind=kind, apertures=[dict(pos=tuple(p + n * 0.12), dir=tuple(n), length=aperture, cone=0.0, what=kind)]))
        self.features.append(dict(id=fid, kind=kind, what=what, count=1, pos=tuple(p), aim=None, src=src, note=note,
                                  inv=[inv] if isinstance(inv, str) else list(inv)))
        return part

    def hatch(self, fid, pos, normal, w, h=None, round_=False, inv=(), src='picture', note='', up=(1, 0, 0)):
        return self._surface_part(fid, HP.hatch(w, h or w, round_=round_), pos, normal, up, inv,
                                  '%s hatch %.1f' % ('round' if round_ else 'square', w), 'hatch', src, note, aperture=0.6)

    def hatchbox(self, fid, pos, w, l, h, fins=0, yaw=0.0, inv=(), src='picture', note=''):
        p = Vector(pos)
        part = self.emit(fid, HP.hatchbox(w, l, h, fins), HP.frame(p, (math.cos(math.radians(yaw)), math.sin(math.radians(yaw)), 0), (0, 0, 1)), inv)
        self.features.append(dict(id=fid, kind='hatchbox', what='framed deck box %.1f x %.1f%s' % (l, w, ', %d armour fins' % fins if fins else ''),
                                  count=1, pos=tuple(p), aim=None, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def vent(self, fid, pos, normal, w, h, slats=5, inv=(), src='picture', note=''):
        return self._surface_part(fid, HP.vent(w, h, slats), pos, normal, (0, 0, 1) if abs(Vector(normal).z) < 0.7 else (1, 0, 0), inv,
                                  'louvre panel %.1f x %.1f' % (w, h), 'vent', src, note, aperture=0.4)

    def lamp(self, fid, pos, normal, inv=(), src='picture', note='', up=None):
        return self._surface_part(fid, HP.lamp(0.08), pos, normal, up or ((0, 0, 1) if abs(Vector(normal).z) < 0.7 else (1, 0, 0)), inv,
                                  'running light', 'lamp', src, note, aperture=0.35)

    def slit(self, fid, pos, normal, w, h, inv=(), src='picture', note=''):
        return self._surface_part(fid, HP.slit(w, h), pos, normal, (0, 0, 1) if abs(Vector(normal).z) < 0.7 else (1, 0, 0), inv,
                                  'vision slit %.1f x %.2f' % (w, h), 'slit', src, note, aperture=0.5)

    def bay(self, fid, pos, w, l, inv=(), src='designed', note=''):
        return self._surface_part(fid, HP.bay(w, l), pos, (0, 0, -1), (1, 0, 0), inv, 'ventral launch bay %.1f x %.1f' % (l, w), 'bay', src, note,
                                  aperture=2.0)

    def antenna(self, fid, pos, h, whips=3, inv=(), src='picture', note=''):
        p = Vector(pos)
        self.emit(fid, HP.antenna(h, whips), HP.frame(p, (1, 0, 0), (0, 0, 1)), inv)
        self.features.append(dict(id=fid, kind='antenna', what='antenna array, %.1f tall, %d whips' % (h, whips), count=1, pos=tuple(p), aim=None,
                                  src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def pipe(self, fid, pts, r=0.07, inv=(), src='picture', note='', **kw):
        self.emit(fid, HP.pipe(pts, r, **kw), Matrix.Identity(4), inv, keep=False)
        self.features.append(dict(id=fid, kind='pipe', what='pipe run, %.2f bore' % (2 * r), count=1, pos=tuple(Vector(pts[0])),
                                  end=tuple(Vector(pts[-1])), aim=None, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def rib(self, fid, pts, w=0.14, t=0.1, inv=(), m='iron'):
        """a raised frame rib along the hull (a run of flat bars through pts, standing t proud)"""
        V, F = [], []
        for a, b in zip(pts, pts[1:]):
            vv, ff = HP.rod(Vector(a), Vector(b), w * 0.5, 4)
            o = len(V); V += vv; F += [tuple(x + o for x in f) for f in ff]
        self._obj(fid, V, F, m, grp='hull')
        for a, b in zip(pts, pts[1:]):
            for k in range(4):
                self.keepouts.append((Vector(a).lerp(Vector(b), (k + 0.5) / 4), 0.45))
        if inv:
            self.mark(inv, 'rib', ['rib'], fid=fid)

    def patch(self, fid, pos, normal, w, h, ang=0.0, lift=0.12, t=0.06, m='iron', inv=()):
        """a torn patch plate: crooked, one corner lifted, riveted"""
        p = Vector(pos); n = Vector(normal).normalized()
        u = n.orthogonal().normalized() if abs(n.z) > 0.7 else Vector((0, 0, 1)).cross(n).normalized()
        v = n.cross(u).normalized()
        c, s = math.cos(ang), math.sin(ang); u, v = u * c + v * s, v * c - u * s
        bot = [p - u * w / 2 - v * h / 2, p + u * w / 2 - v * h / 2, p + u * w / 2 + v * h / 2, p - u * w / 2 + v * h / 2]
        (V, F), (RV, RF) = HP.plate_slab(bot, n, t, lift=lift, rivets=True, rr=0.03)
        self._obj(fid + '_slab', V, F, m, grp='hull'); self._obj(fid + '_rivets', RV, RF, 'iron', grp='hull')
        self.keepouts.append((p.copy(), min(w, h) / 2))   # issue 2460 round 3 (Neon): no hull plate pierces the patch from under it
        if inv:
            self.built.append(dict(id=fid, kind='patch', inv=[inv], shaped=True, detailed=lift > 0, subs=['slab', 'lift', 'rivet']))

    def spinal(self, fid, root, length, r=0.55, slot='F', weapon='doom', src='picture', note='', inv=(), aim=None, band=None, **kw):
        """a fixed weapon, by default forward along the ship's axis (the Eclipse corona arc projector): root on the hull face, +X.
        aim: another fixed direction for the organ (issue 1154: the Chorus spitter's dorsal spine glands face up, a weapon the
        game fires all round, arc T); band: the elevations the fit check tries from its mouth. Both default to the old values."""
        p = Vector(root)
        part = HP.spinal(length, r, **kw)
        av = Vector(aim or (1.0, 0.0, 0.0)).normalized()
        upv = Vector((0.0, 0.0, 1.0)) if abs(av.z) < 0.9 else Vector((-1.0, 0.0, 0.0))
        part = self.emit(fid, part, HP.frame(p, av, upv), inv, keep=False)
        fd = part.fit
        for ob in self.coll.objects:
            if ob.get('grp') == fid and ob.get('role') != 'mount':
                ob['gun_fixed'] = 1; ob['turret'] = 0
        # R221: the fixed weapon's firing lane, forward of its muzzle along the axis (4 degree spread, to 80 percent of the length):
        # a gun resting in it, or turned into it through its arc, is a LANE clash in clash.py, as for a launcher
        mz = Vector(fd.get('lane_from', fd['muzzles'][0])[1]); hr = fd['radius']   # a kit may start the lane at the mouth (Chorus throats, issue 623)
        lu = upv.cross(av).normalized(); lw = av.cross(lu).normalized()
        lane = dict(apex=tuple(mz), dir=tuple(av), u=tuple(lu), w=tuple(lw), hu=hr, hw=hr, half=4.0, length=self.length * 0.8,
                    what='firing lane')
        self.fitdata.append(dict(id=fid, kind='gun', slot=slot, pivot=tuple(fd['pivot'][1]), up=(0, 0, 1), mount='spinal', ring=tuple(p),
                                 rest_yaw=0.0, reach=fd['reach'], band=tuple(band or (-10, 0, 10, 20)), muzzles=[tuple(m[1]) for m in fd['muzzles']],
                                 cal=r, hous_r=fd['radius'], rest_pitch=0.0, lanes=[lane],
                                 aim=tuple(fd['aim'][1]), bore=fd.get('bore', r)))   # aim, bore: what the recipe's hard points read (issue 618)
        wn_ = getattr(HP, 'WEAPONS', {}).get(weapon, {}).get('name')
        what_ = ('%s, %s (fixed)' % (wn_.lower(), getattr(part, 'type', 'organ'))) if getattr(part, 'type', '') == 'throat' and wn_ else \
            'spinal %s (fixed)' % ('arc emitter' if getattr(part, 'type', '') == 'corona_arc' else 'projector')
        self.features.append(dict(id=fid, kind='gun', what=what_, count=1, pos=tuple(p), aim=(round(math.degrees(math.atan2(av.y, av.x)), 1), round(math.degrees(math.asin(max(-1.0, min(1.0, av.z)))), 1)), slot=slot,
                                  weapon=weapon, src=src, note=note, muzzle=[tuple(m[1]) for m in fd['muzzles']], normal=(1, 0, 0) if aim is None else tuple(av),
                                  fixed=True, inv=[inv] if isinstance(inv, str) else list(inv)))

    def core(self, fid, centre, r, src='picture', note='', inv=(), part=None):
        p = Vector(centre)
        part = self.emit(fid, part if part is not None else HP.core_cage(r), HP.frame(p, (1, 0, 0), (0, 0, 1)), inv, keep=False)
        self.features.append(dict(id=fid, kind='core', what='caged core of trapped light, %.1f across' % (2 * r), count=1, pos=tuple(p), aim=None,
                                  src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def strut(self, fid, a, b, w=0.22, r=0.035, up=(0, 0, 1), src='designed', note='', inv=()):
        part = self.emit(fid, HP.strut(a, b, w, r, up), Matrix.Identity(4), inv, keep=False)
        self.features.append(dict(id=fid, kind='strut', what='truss strut, %.1f long' % (Vector(b) - Vector(a)).length, count=1, pos=tuple(a),
                                  end=tuple(b), aim=None, src=src, note=note, inv=[inv] if isinstance(inv, str) else list(inv)))

    def corewin(self, fid, pos, normal, r, inv=(), src='picture', note=''):
        return self._surface_part(fid, HP.corewin(r), pos, normal, (1, 0, 0), inv, 'core port, hexagonal, %.1f across' % (2 * r), 'corewin',
                                  src, note, aperture=0.5)

    # ---------- grown parts and insides (the Chorus, issue 623) ----------
    def organ(self, fid, part, pos, normal, fwd=(1, 0, 0), inv=(), what='', kind=None, src='picture', note='', aperture=None, keep_r=None):
        """place a grown part from the faction kit (a sac, brood sac, blade or scute): local +Z along normal, local +X along fwd
        (projected into the surface). aperture: (length, cone) for an opening along the part's own fit exit (a brood sac's birth
        slit); the fit check keeps it clear (EXIT)."""
        p = Vector(pos); n = Vector(normal).normalized(); u = Vector(fwd)
        u = u - n * u.dot(n)
        if u.length < 1e-4:
            u = n.orthogonal()
        part = self.emit(fid, part, HP.frame(p, u, n), inv, keep_r=keep_r)
        if aperture and 'exit' in part.fit:
            self.fitdata.append(dict(id=fid, kind=part.kind, apertures=[dict(pos=tuple(part.fit['exit'][1] + part.fit['axis'][1] * 0.05), dir=tuple(part.fit['axis'][1]),
                                                                           length=aperture[0], cone=aperture[1], what='birth slit', r=part.fit['radius'] * 0.3)]))
        self.features.append(dict(id=fid, kind=kind or part.kind, what=what or part.kind, count=1, pos=tuple(p), aim=None, src=src, note=note,
                                  inv=[inv] if isinstance(inv, str) else list(inv)))
        return part

    def hull_detail(self, name, vf, m, inv=None, kind=None, subs=None):
        """grown surface detail laid on the hull itself (ridges, veins, pores, scars, folds): part of the hull, not a part"""
        V, F = vf
        if not V:
            return None
        ob = self._obj(name, V, F, m, grp='hull', smooth=getattr(HP, 'SMOOTH', False))
        if inv:
            self.built.append(dict(id=name, kind=kind or 'hull', type=kind or 'hull', inv=[inv], shaped=True,
                                   detailed=all(s_ in (subs or []) for s_ in HP.SUBPARTS.get(kind or 'hull', [])), subs=list(subs or [])))
        return ob

    def grown_hull(self, name, items, inv=None, kind=None):
        """kit parts grown into the hull itself (a row of chitin scutes, bone blades): items = [(part, matrix)], merged by
        material into hull objects (structure: they tear with the hull, R226); registered for the inventory as one built item"""
        groups = {}; names = []; xs = {}
        for k_, (part, M) in enumerate(items):
            part.transform(M)
            for c in part.comps:
                V, F = groups.setdefault(c['mat'], ([], []))
                o = len(V); V.extend(c['verts']); F.extend([tuple(x + o for x in f) for f in c['faces']])
                names.append(c['name'])
                # each item (one scute, one blade with its own steps) stays one crossing unit through the merge
                xi, xn, xu, xm = xs.setdefault(c['mat'], ([], [], [], []))
                xi.extend([len(xn)] * len(c['faces'])); xn.append(c['name']); xu.append(None if c.get('cross_ok') else '%s#%d' % (name, k_))
                xm.append(c['mat'])
        for m, (V, F) in groups.items():
            ob = self._obj('%s_%s' % (name, m), V, F, m, grp='hull', smooth=getattr(HP, 'SMOOTH', False))
            self.xunits[ob.name] = xs[m]
        if inv:
            typ = kind or (items[0][0].kind if items else 'hull')
            self.built.append(dict(id=name, kind=typ, type=typ, inv=[inv], shaped=True, detailed=HP.detail_ok(typ, names),
                                   subs=sorted({n.rstrip('0123456789').split('_')[-1] for n in names})))

    def organ_room(self, name, kind, centre, radii, note='', seed=0, n=(22, 12)):
        """a grown organ or chamber inside the hull (a lumpy ellipsoid, never a box that reaches the skin)"""
        V, F = HP.blob(*radii, centre=centre, nu=n[0], nv=n[1], seed=seed, amp=0.1)
        # issue 1291: a room that reaches the skin shows through it in game (C13's lime "disc" was the fore gland's spine sac
        # pushing out of the hull beside the knoll). Shrink the room about its centre until every vertex sits inside the hull's
        # skin with a margin.
        k_ = self._room_fit(V, centre)
        moved_ = 0
        while k_ < 0.7 and moved_ < 8 and getattr(self, 'hull_sections', None):
            # a room centred at or past the skin: pull it in toward the section's middle before shrinking it
            s_ = sec_at(self.hull_sections, centre[0]); zc_ = (s_[3] + s_[4]) / 2
            nc = (centre[0], centre[1] * 0.85, zc_ + (centre[2] - zc_) * 0.85)
            V = [tuple(v[i] + nc[i] - centre[i] for i in range(3)) for v in V]
            centre = nc; moved_ += 1
            k_ = self._room_fit(V, centre)
        if moved_:
            print('[inside] %s: moved in to (%.2f, %.2f, %.2f)' % ((name,) + tuple(centre)))
        if k_ < 1.0:
            V = [tuple(centre[i] + (v[i] - centre[i]) * k_ for i in range(3)) for v in V]
            radii = tuple(r_ * k_ for r_ in radii)
            print('[inside] %s: shrunk to %d%% to stay inside the hull' % (name, round(k_ * 100)))
        self._obj('in_' + name, V, F, kind, inside=True, smooth=True)
        c = centre; r = radii
        self.inside.append(dict(kind='space', name=name, mat=kind, x=(c[0] - r[0], c[0] + r[0]), y=(c[1] - r[1], c[1] + r[1]), z=(c[2] - r[2], c[2] + r[2]), note=note))

    def _room_fit(self, V, centre, margin=0.05):
        """the scale (<= 1) about centre that keeps every vertex of V inside the hull's skin by margin: a ray from the hull
        section's middle out through each vertex finds the outer skin (issue 1291). 1.0 when there is no hull yet."""
        hob = bpy.data.objects.get(self.code + '_hull')
        if hob is None or not getattr(self, 'hull_sections', None):
            return 1.0
        from mathutils.bvhtree import BVHTree
        dg = bpy.context.evaluated_depsgraph_get()
        tree = BVHTree.FromObject(hob, dg)
        mw = hob.matrix_world; mi = mw.inverted()
        cen = Vector(centre); k = 1.0
        for v in V:
            v = Vector(v)
            s_ = sec_at(self.hull_sections, v.x)
            o = Vector((v.x, 0.0, (s_[3] + s_[4]) / 2))
            d = v - o
            if d.length < 1e-6:
                continue
            # the outer skin: the last wall along the ray (the shell's inner wall hides nothing, the skin does)
            lo_ = mi @ o; ld = (mi.to_3x3() @ d).normalized(); far = None
            for _ in range(8):
                hit = tree.ray_cast(lo_, ld)
                if hit[0] is None:
                    break
                far = hit[0]; lo_ = hit[0] + ld * 1e-4
            if far is None:
                continue
            wall = (mw @ far - o).length - margin
            if d.length > wall:
                # the scale about the room's centre that brings this vertex back to the wall (along the room's own ray)
                dv = v - cen
                lo, hi = 0.0, 1.0
                for _ in range(20):
                    mid = (lo + hi) / 2
                    if ((cen + dv * mid) - o).length <= wall:
                        lo = mid
                    else:
                        hi = mid
                k = min(k, lo)
        return max(0.4, k)

    def hoop(self, name, x, inset=0.3, w=0.14, t=0.12, kind='bonefr'):
        """a bone frame hoop inside the rounded hull at station x: a ring following the hull's section, inset from the skin"""
        s_ = sec_at(self.hull_sections, x)
        ring_o = _round_sec(s_[1] - inset, s_[2] - inset, s_[3] + inset, s_[4] - inset, 0.0, 32, self.p_top, self.p_bot)
        ring_i = _round_sec(s_[1] - inset - t, s_[2] - inset - t, s_[3] + inset + t, s_[4] - inset - t, 0.0, 32, self.p_top, self.p_bot)
        V = []
        for dx in (w / 2, -w / 2):
            V += [(x + dx, y, z) for (y, z) in ring_o] + [(x + dx, y, z) for (y, z) in ring_i]
        nn = 32; F = []
        for k in range(nn):
            a, b = k, (k + 1) % nn
            F += [(a, b, 2 * nn + b, 2 * nn + a), (nn + b, nn + a, 3 * nn + a, 3 * nn + b), (a, nn + a, nn + b, b), (2 * nn + b, 3 * nn + b, 3 * nn + a, 2 * nn + a)]
        self._obj('in_bh_' + name, V, F, kind, inside=True)
        self.inside.append(dict(kind='bulkhead', name=name, x=x))

    def septum(self, name, z, x0, x1, inset=0.35, t=0.07, kind='septum'):
        """a grown membrane shelf (the Chorus deck) at height z, from x0 (fore) to x1 (aft), following the rounded hull's inside"""
        secs = []
        for x in [x0 + (x1 - x0) * i / 6 for i in range(7)]:
            hw = abs(self.surf(x, 1, z)) - inset
            secs.append((x, max(hw, 0.2), max(hw, 0.2), z - t / 2, z + t / 2, 0, 0))
        self.loft('in_deck_' + name, secs, kind, inside=True, rounded=True, pexp=(6.0, 6.0))
        self.inside.append(dict(kind='deck', name=name, z=z, x=(x1, x0)))

    def no_cross(self, ob, group, unit):
        """issue 2460 round 3 (the fit check's CROSS test): ob is one of a layered set (group: shingled blades, stacked fins) whose
        units never pass through each other; one unit's pieces (a blade and its own step) may. Layered kinds named by what they
        are (plates, panels, blades, fins, steps) are tested without this; use it to tie pieces into one unit."""
        ob['nocross'] = group; ob['nocross_unit'] = unit
        return ob

    def seat(self, fid, ob_name, why, pieces):
        """issue 2460 (sol on ec469165, 4305dc86): a through-mount's other seat. The named mount pieces of part fid (their kit
        piece names) are seated in hull object ob_name too (its island nearest the placement point), so the fit check's CROSS
        test does not count those pairs; no other piece of the part is covered. Say why"""
        self.extra_seats.setdefault(fid, []).append((ob_name, why, list(pieces)))

    def tie(self, ob, host):
        """issue 2460 round 4 (Artoo): tie a layered piece to the piece it is laid on (host: that object's name) when its own
        name does not start with the host's; the fit check's CROSS test then treats them as one unit. A kit piece does the
        same with p.comps[-1]['tie'] = host piece name"""
        ob['xtie'] = host
        return ob

    def cross_ok(self, ob, why):
        """issue 2460 round 3: opt one piece out of the fit check's CROSS test (it wraps or pierces by design); say why"""
        ob['cross_ok'] = 1
        self.allow.append((ob.name, 'CROSS', why))
        return ob

    def allow_touch(self, a, b, why):
        self.allow.append((a, b, why))

    def fix(self, clash, how):
        self.fixes.append((clash, how))

    def fitting(self, fid, what, pos, aim=None, src='picture', note='', kind='fitting', inv=()):
        self.features.append(dict(id=fid, kind=kind, what=what, count=1, pos=tuple(pos), aim=aim, src=src, note=note,
                                  inv=[inv] if isinstance(inv, str) else list(inv)))

    def mass(self, name, ob, role, src='picture', note=''):
        self.masses.append(dict(name=name, obj=ob.name, role=role, src=src, note=note))
        ob['mass'] = 1   # issue 3155: the hull's own masses, the surfaces tools/recipe/plate_ends.py checks for short plate runs
        return ob

    # ---------- inside ----------
    def room(self, name, kind, x0, x1, y0, y1, z0, z1, note=''):
        self.box('in_' + name, x0, x1, y0, y1, z0, z1, kind, inside=True, ch=0.05)
        self.inside.append(dict(kind='space', name=name, mat=kind, x=(x0, x1), y=(y0, y1), z=(z0, z1), note=note))

    def deck(self, name, z, x0, x1, inset=0.35, t=0.08):
        secs = []
        for x in (x1, (x0 + x1) / 2, x0):
            s = sec_at(self.hull_sections, x)
            hwp = s[1] - inset; hws = s[2] - inset
            if z > s[4] - s[5]:
                k = s[5] - (s[4] - z); hwp -= k; hws -= k
            if z < s[3] + s[6]:
                k = s[6] - (z - s[3]); hwp -= k; hws -= k
            yo = s[7] if len(s) > 7 else 0.0
            secs.append((x, max(hwp, 0.2), max(hws, 0.2), z - t / 2, z + t / 2, 0, 0, yo))
        self.loft('in_deck_' + name, secs, 'deck', inside=True)
        self.inside.append(dict(kind='deck', name=name, z=z, x=(x0, x1)))

    def deck_box(self, name, z, x0, x1, hw, t=0.08):
        self.box('in_deck_' + name, x0, x1, -hw, hw, z - t / 2, z + t / 2, 'deck', inside=True)
        self.inside.append(dict(kind='deck', name=name, z=z, x=(x0, x1)))

    def bulkhead(self, name, x, inset=0.3, t=0.1, zmax=None):
        s = sec_at(self.hull_sections, x)
        zt = s[4] - inset if zmax is None else zmax
        sec = (x, s[1] - inset, s[2] - inset, s[3] + inset, zt, max(s[5] - inset * 0.5, 0), max(s[6] - inset * 0.5, 0), s[7] if len(s) > 7 else 0)
        a = list(sec); a[0] = x + t / 2; b = list(sec); b[0] = x - t / 2
        self.loft('in_bh_' + name, [tuple(a), tuple(b)], 'frame', inside=True)
        self.inside.append(dict(kind='bulkhead', name=name, x=x))

    def armour(self, zone, thick, note=''):
        self.inside.append(dict(kind='armour', name=zone, t=thick, note=note))

    def break_line(self, name, x, note='', path=None, kind='trans'):
        """path: the seam as (x, z) points from deck to belly, uneven along the patch plates (R186: never a straight cut)"""
        self.inside.append(dict(kind='break', name=name, x=x, note=note, path=path, orient=kind))

    def point(self, kind, name, pos, side='', section='', note='', dir=None, mouths=None, mouth_dir=None, mouth_dirs=None, radius=None):
        """a hard point the sheet places (core, breach, rcs, board, bay); dir: a bay's launch direction (the recipe reads it,
        tools/blender/build_sheets/contract.py)"""
        row = dict(kind=kind, name=name, pos=tuple(pos), side=side, section=section, note=note, dir=tuple(dir) if dir else None)
        if mouths:
            row['mouths'] = [tuple(m) for m in mouths]
        if mouth_dir:
            row['mouth_dir'] = tuple(mouth_dir)
        if mouth_dirs:
            row['mouth_dirs'] = [tuple(d) for d in mouth_dirs]
        if radius is not None:
            row['radius'] = float(radius)
        self.points.append(row)

    def rcs_from_thrusters(self):
        """Register one hp_rcs_<n> hard point per modeled K.thruster(...) pod with exact mouths, mouth_dir, mouth_dirs, and radius (issue 3140)."""
        idx = sum(1 for p in self.points if p.get('kind') == 'rcs')
        for f in self.features:
            if f.get('kind') != 'thruster':
                continue
            pos = tuple(f['pos'])
            side = 'port' if pos[1] >= 0.0 else 'stbd'
            self.point('rcs', 'hp_rcs_%d' % idx, pos, side=side,
                       mouths=f.get('mouths'), mouth_dir=f.get('mouth_dir'),
                       mouth_dirs=f.get('mouth_dirs'), radius=f.get('bore_radius'))
            idx += 1

    def colour(self, name, x0, x1, where, note=''):
        self.inside.append(dict(kind='colour', name=name, x=(x0, x1), where=where, note=note))

    def change(self, what, why):
        self.changes.append((what, why))

    def open_item(self, what):
        self.tbd.append(what)
