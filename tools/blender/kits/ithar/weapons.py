"""The #2959 fitted weapon pass, after the sheet has registered its stock sockets.

The finish comes from the existing pearl and silver zones. All mesh coordinates
below are in the normalized sheet frame, including the original turret pivots.
"""
import json
import math

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


# Sheet names, not variant game ids. Other installed Glasswright weapons stay put.
FITS = {
    'ithar_CD5': ({'O1': 'R1B', 'O2': 'R2B', 'O3': 'R2B'},
                 {'L1': (None, .78, .33, .25), 'L2': (None, -.78, .33, .25)}),
    'ithar_GP1': ({'O1': 'R2B'}, {'L1': (6.15, 1.72, 0, .25), 'L2': (6.15, -1.72, 0, .25)}),
    'ithar_GA1': ({'O1': 'R2B'}, {'L1': (6.95, 0, 0, .21)}),
    'ithar_GV2': ({'G1': 'R2B'}, {}),
}
TAU = 2 * math.pi
UP = Vector((0, 0, 1))
FORE = Vector((1, 0, 0))


def ease(t):
    t = max(0., min(1., t))
    return t * t * (3. - 2. * t)


def grid(rows, cols, wrap=False):
    return [(i * cols + j, i * cols + (j + 1) % cols,
             (i + 1) * cols + (j + 1) % cols, (i + 1) * cols + j)
            for i in range(rows - 1) for j in range(cols if wrap else cols - 1)]


def mesh(K, fid, name, verts, faces, zone='gw_pearl', pivot=None, weights=None):
    ob = K._obj(f'{fid}_{name}', verts, faces, zone, smooth=True, grp=fid, role='mount')
    ob['machine'], ob['part_kind'] = 1, 'gun'
    if pivot is not None:
        world = ob.matrix_world.copy()
        ob.parent = pivot
        ob.matrix_world = world
    if weights is not None:
        ob.data.attributes.new('gw_flex', 'FLOAT', 'POINT').data.foreach_set('value', weights)
    return ob


class Skin:
    def __init__(self, objects):
        deps = bpy.context.evaluated_depsgraph_get()
        self.trees = [(ob, BVHTree.FromObject(ob, deps)) for ob in objects]

    def sample(self, p, axis, reach):
        origin = p + axis * reach
        hits = []
        for ob, tree in self.trees:
            inv = ob.matrix_world.inverted()
            q, n, _, _ = tree.ray_cast(inv @ origin, (inv.to_3x3() @ -axis).normalized())
            if q is not None:
                q = ob.matrix_world @ q
                if (q - p).dot(axis) >= -reach:
                    hits.append((q.dot(axis), q, ob))
        return max(hits, key=lambda h: h[0])[1:] if hits else (None, None)


def strands(ob, rows, cols):
    layers = len(ob.data.vertices) // (rows * cols)
    for name, values in (
        ('gw_across', [2 * j / (cols - 1) - 1 for _ in range(rows) for j in range(cols)]),
        ('gw_along', [i / (rows - 1) for i in range(rows) for _ in range(cols)]),
    ):
        ob.data.attributes.new(name, 'FLOAT', 'POINT').data.foreach_set('value', layers * values)


def tracking(K, hull, fid, style, pivot, muzzle, scale):
    """Roll a broad strip and its neighbour up from the real crown.

    The first two rows are buried at the sampled skin and have no moving
    weight. The broad rows ease into the rigid terminal flutes or folded lip.
    """
    centre = pivot.matrix_world.translation
    exit_ = Vector(muzzle['tip'])
    reach = (exit_.x - centre.x)
    if reach <= 0:
        raise ValueError(f'{fid}: expected a forward rest muzzle')
    r = reach * (.49 if style == 'R1B' else .56)
    pivot['gw_flex_mount'] = style
    rows, cols = 25, 64
    verts, weights = [], []
    rear = 1.20 if K.code == 'ithar_GP1' else 2.8
    for i in range(rows):
        t = i / (rows - 1)
        w = ease((t - .16) / .54)
        rise = ease((t - .08) / .87)
        for j in range(cols):
            a = TAU * j / cols
            c, sn = math.cos(a), math.sin(a)
            # The aft half is the broad ribbon. The forward half follows
            # the neighbouring land and becomes the lower return lip.
            root = centre + Vector((reach * (-.35 - (.52 + .48 * (1 - t)) * (rear if sn >= 0 else .84) * sn),
                                    reach * (1.44 - .37 * t) * c, 0))
            sample, _ = hull.sample(root, UP, max(1.2 * scale, 4.5 * reach))
            if sample is None:
                raise ValueError(f'{K.code} {fid}: ribbon root has no crown at {tuple(root)}')
            root.z = sample.z - r * (.32 - .10 * c * c)
            if style == 'R1B':
                flute = 1. + .10 * math.cos(16 * a)
                nose = exit_ + Vector((-reach * (1 - t) * 2.05, r * flute * c, r * flute * sn))
            else:
                # The shared corners give the bud an almond mouth. Its
                # overhanging hood is wider than the flatter lower petal.
                nose = exit_ + Vector((reach * (-2.05 * (1 - t) - .25 * c * c - .075 * sn),
                                       r * (1.27 + .16 * sn) * c,
                                       r * sn * (.96 if sn >= 0 else .56)))
            verts.append(root.lerp(nose, rise))
            weights.append(w)
    lip = verts[-cols:]
    crown = max((v for v, w in zip(verts, weights) if w == 1.), key=lambda v: v.z)
    pivot['gw_skin_contact'] = list(crown)
    # The open-looking throat has real depth. Its returned pearl edge and
    # small silver eye are part of these same rings, with no second mesh.
    for depth, width in ((-.045, .91), (-.17, .78), (-.48, .64), (-.64, .37), (-.66, .045)):
        for v in lip:
            lateral = v - exit_
            verts.append(exit_ + Vector((lateral.x + r * depth, lateral.y * width, lateral.z * width)))
            weights.append(1.)
    n = rows + 5
    faces = grid(n, cols, True)
    faces += [tuple(reversed(range(cols))), tuple(range((n - 1) * cols, n * cols))]
    ribbon = mesh(K, fid, 'grown_ribbon', verts, faces, pivot=pivot, weights=weights)
    strands(ribbon, n, cols)
    ribbon.data.materials.append(bpy.data.materials['gw_silver'])
    for face in ribbon.data.polygons:
        if (rows + 1) * cols <= face.index < (n - 1) * cols:
            face.material_index = 1


def iris(K, hull, fid, fit, scale):
    x, y, z, radius = fit
    r = scale * radius
    p = Vector((0 if x is None else x * scale, y * scale, z * scale))
    if x is None:
        p, _ = hull.sample(p, FORE, 1.)
        if p is None:
            raise ValueError(f'{K.code} {fid}: no bow skin along the original lance side')
        p = p.copy()
    # The fixed flare occupies the outer ring. Blades close at nearly the
    # same profile and retract radially AND inward, into the existing nose.
    def pos(rad, angle, depth):
        return p + Vector((depth * r, r * rad * math.cos(angle), r * rad * math.sin(angle)))

    rim = []
    for i in range(64):
        a = TAU * i / 64
        q = pos(1., a, 0)
        skin, hit = hull.sample(q, FORE, 2.6 * r)
        rim.append(max(-.8, min(0., (skin.x - p.x) / r)) if hit is not None else -.24)
    profile = ((1.24, -.72), (1.14, -.25), (1., 0.), (.93, -.08), (.84, -.45), (.79, -.78))
    verts = [pos(rad, TAU * j / 64, depth + rim[j]) for rad, depth in profile for j in range(64)]
    flare = mesh(K, fid, 'iris_lip', verts, grid(len(profile), 64, True))
    strands(flare, len(profile), 64)
    # Keep the cup and lip static. Only the seven overlapping leaves morph.
    verts, opened, faces = [], [], []
    rows, cols = 18, 11
    for k in range(7):
        offset = len(verts)
        for i in range(rows):
            t = i / (rows - 1)
            rad = .037 + .946 * t
            for j in range(cols):
                u = j / (cols - 1)
                a = (k + .98 * u) * TAU / 7 + (1 - t) ** 1.5 * 1.56
                ix = (a % TAU) / TAU * len(rim)
                j0 = int(ix) % len(rim)
                land = rim[j0] * (1 - ix % 1) + rim[(j0 + 1) % len(rim)] * (ix % 1)
                relief = -.12 + .115 * math.sin(math.pi * u) * math.sin(math.pi * t) + land * ease(t)
                verts.append(pos(rad, a, relief))
                opened.append(pos(.58 + .403 * t, a + .16 * (1 - t), relief - .38 * (1 - t)))
        faces.extend(tuple(offset + k for k in f) for f in grid(rows, cols))
    blades = mesh(K, fid, 'iris_blades', verts, faces)
    strands(blades, rows, cols)
    blades['gw_iris'] = fid
    delta = [b - a for a, b in zip(verts, opened)]
    blades.data.attributes.new('gw_iris_open', 'FLOAT_VECTOR', 'POINT').data.foreach_set(
        'vector', [c for v in delta for c in v])
    blades['gw_iris_exit'] = list(p)
    blades['contact_hosts'] = flare.name
    # A moulded pocket behind the iris, not a transparent paint insert.
    verts = [pos(rad, TAU * j / 64, d) for rad, d in ((.87, -.38), (.73, -.90), (.38, -1.22), (.01, -1.25))
             for j in range(64)]
    mesh(K, fid, 'iris_well', verts, grid(4, 64, True), 'gw_silver')
    # Move the static backing inward only within the flare. The aperture keeps
    # its opening when the blades retract, without cutting triangles at runtime.
    cut, fade = (.86, .30) if x is None else (.98, .35)
    for ob, _ in hull.trees:
        for v in ob.data.vertices:
            q = v.co - p
            span = math.hypot(q.y, q.z) / r
            if span < cut and -.50 * r < q.x < 1.9 * r:
                v.co.x -= 1.25 * r * ease((cut - span) / fade) * ease((q.x / r + .50) / .50)
        ob.data.update()


def fit(K, scene):
    if K.code not in FITS:
        return
    tracking_fits, iris_fits = FITS[K.code]
    sockets = tracking_fits.keys() | iris_fits.keys()
    scale = float(scene['r209_scale'])
    muzzles = {m['socket']: m for m in json.loads(scene['r209_hp'])['muzzles']}
    if not sockets <= muzzles.keys():
        raise ValueError(f'{K.code}: missing picked weapon sockets {sockets - muzzles.keys()}')
    if iris_fits:
        # Removing decorative lance tips must not make the game refit the
        # entire hull to a new scale or move the other sockets in board units.
        corners = [o.matrix_world @ Vector(c) for o in K.coll.objects if o.type == 'MESH'
                   for c in o.bound_box]
        scene['gw_fit_bounds'] = [min(v.x for v in corners), min(v.z for v in corners), -max(v.y for v in corners),
                                  max(v.x for v in corners), max(v.z for v in corners), -min(v.y for v in corners)]
    for ob in list(K.coll.objects):
        if ob.type == 'MESH' and ob.get('grp') in sockets:
            bpy.data.objects.remove(ob, do_unlink=True)
    bpy.context.view_layer.update()
    surfaces = [o for o in K.coll.objects if o.type == 'MESH' and
                (o.get('role') == 'hull' or o.get('zone') == 'pearl ribbon' or
                 'ribbon_' in o.name or '_leaf_' in o.name or o.name.endswith(('_bridge_fwd', '_bridge_aft')))
                and '_silver_' not in o.name]
    hull = Skin(surfaces)
    for fid, style in tracking_fits.items():
        tracking(K, hull, fid, style, K.coll.objects[f'{fid}_turret'], muzzles[fid], scale)
    for fid, design in iris_fits.items():
        iris(K, hull, fid, design, scale)
