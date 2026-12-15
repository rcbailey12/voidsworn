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
    'ithar_CD5': ({'O1': 1.12, 'O2': 1., 'O3': .92},
                 {'L1': (None, .78, .33, .25), 'L2': (None, -.78, .33, .25)}),
    'ithar_GP1': ({'O1': 1.42}, {'L1': (6.15, 1.72, 0, .25), 'L2': (6.15, -1.72, 0, .25)}),
    'ithar_GA1': ({'O1': 1.45}, {'L1': (6.95, 0, 0, .26)}),
}
TAU = 2 * math.pi
UP = Vector((0, 0, 1))
FORE = Vector((1, 0, 0))
# Tilt the cut of the mouth, not the fixed gun or its firing line. The
# upward-facing bevel exposes the petals to the overhead battle camera.
IRIS_RAKE = 2.20
IRIS_LEAVES = 7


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


def ribbon_fields(ob, across, along):
    for name, values in (('gw_across', across), ('gw_along', along)):
        ob.data.attributes.new(name, 'FLOAT', 'POINT').data.foreach_set('value', values)


def soft_flutes(a, count):
    return .065 * math.cos(count * a) + .016 * math.cos(2 * count * a)


def spline(points, steps):
    for i, (p, q) in enumerate(zip(points, points[1:])):
        m = (q - points[max(i - 1, 0)]) * .5
        n = (points[min(i + 2, len(points) - 1)] - p) * .5
        for j in range(steps):
            t = j / steps
            yield p.lerp(q, ease(t)) + t * (1 - t) * ((1 - t) * m - t * n)
    yield points[-1]


def tied_ribbon(centre, reach, throat, r, start, end):
    """One band, two loops and a lifted crossover, sewn between two openings in the shoulder."""
    # Measured aft from the old firing point. The wide silver-edged band
    # curves around the head, but never crosses the plane of its mouth.
    path = ((-.80, -.56, .39), (-.82, -1.18, .92),
            (-.20, -1.33, 1.14), (.23, -.73, 1.03), (-.22, 0, .72),
            (-.82, .76, .76), (-.41, 1.34, 1.10), (.22, 1.14, 1.41),
            (.23, .64, 1.70), (-.22, 0, 1.58), (-.68, -.34, .80))
    origin = Vector((centre.x + .18 * reach, centre.y, throat))
    points = list(spline([start] + [origin + r * Vector(v) for v in path] + [end], 7))
    cols = 32
    verts, across = [], []
    for i, p in enumerate(points):
        t = i / (len(points) - 1)
        tangent = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
        side = UP.cross(tangent).normalized()
        normal = tangent.cross(side)
        roll = .84 * math.sin(TAU * t - .30)
        side, normal = (side * math.cos(roll) + normal * math.sin(roll),
                        normal * math.cos(roll) - side * math.sin(roll))
        width = .33 + .14 * math.sin(math.pi * t)
        for j in range(cols):
            a = TAU * j / cols
            c, s = math.cos(a), math.sin(a)
            relief = .112 + soft_flutes(a, 8) * .17
            verts.append(p + r * (side * (width * c) + normal * (relief * s)))
            across.append(c)
    return verts, across, [i / (len(points) - 1) for i in range(len(points)) for _ in range(cols)]


def graft_edge(row, col, cols, size=(6, 10)):
    """Face indices for a tube patch, and its directed boundary in winding order."""
    hi, right = row + size[0], col + size[1]

    def ix(i, j):
        return i * cols + j % cols

    holes = {ix(i, j) for i in range(row, hi) for j in range(col, right)}
    rim = ([ix(row, j) for j in range(col, right)] + [ix(i, right) for i in range(row, hi)]
           + [ix(hi, j) for j in range(right, col, -1)] + [ix(i, col) for i in range(hi, row, -1)])
    return holes, rim


def align_edge(verts, rim, band):
    """Match a swept end ring to the shoulder opening without twisting the join."""
    return min((rim[i:] + rim[:i] for i in range(len(rim))),
               key=lambda ring: sum((verts[j] - p).length_squared for j, p in zip(ring, band)))


def _split_crest(K, hull, fid, pivot, centre, r):
    '''Fixed socket and rigid rotating glass. Nest the two circular
    lips instead of skinning a strip across the turn (it folds at 180 degrees).'''
    verts, faces, weights, finish, across, along = [], [], [], [], [], []

    def loft(rows, cols, point, turn, material):
        offset = len(verts)
        for i in range(rows):
            for j in range(cols):
                a = TAU*j/cols
                v = Vector(point(i, a, j))
                if turn:
                    v.x *= .87
                    v.z = -.41 + (v.z + .41)*.69
                verts.append(centre + r*v)
                weights.append(float(turn))
                across.append(math.cos(a))
                along.append(.5 + .055*v.x)
        # Each shell has its own caps. No triangle straddles the two bones.
        for k, face in enumerate(grid(rows, cols, True)):
            faces.append(tuple(offset+n for n in face))
            finish.append(material(*divmod(k, cols)))
        for i, order in ((0, reversed(range(cols))), (rows-1, range(cols))):
            faces.append(tuple(offset+i*cols+j for j in order))
            finish.append(material(max(0, i-1), 0))

    # Fade the socket tangent to the actual cane, then roll up to a
    # circular lip. Only the hidden part follows the ribbon's slope.
    land = []
    for j in range(64):
        a = TAU*j/64
        p = centre + r*Vector((-1.24*math.sin(a), .70*math.cos(a), 0))
        q, _ = hull.sample(p, UP, 4*r)
        if q is None:
            raise ValueError(f'{fid} has no ribbon under its socket')
        land.append((q - centre)/r)
    # Smooth the buried skirt over the narrow ridge under the centreline.
    for _ in range(5):
        land = [Vector((v.x, v.y, (land[j-1].z + 2*v.z + land[(j+1)%64].z)/4))
                for j, v in enumerate(land)]

    def socket(i, a, j):
        t = i/12
        q = land[j]
        lip = Vector((-.57*math.sin(a), .57*math.cos(a), -.30))
        v = q.lerp(lip, 1 - (1-t)**2)
        v.z = q.z - .095 + (lip.z - q.z + .095)*t*t
        return v

    loft(13, 64, socket, False, lambda i,j: int(i == 10))
    collar = [(.51,-.41), (.55,-.34), (.58,-.29), (.59,-.25), (.57,-.19), (.52,-.11), (.39,-.06)]
    loft(len(collar), 64, lambda i,a,j: (-collar[i][0]*math.sin(a)/.87, collar[i][0]*math.cos(a),
                                         collar[i][1]), True, lambda i,j: int(i in (1, 2)))

    # Draw both arms from one low teardrop. Each arm rolls away from
    # the stone and tapers back towards the optical axis at its point.
    # x, half-separation, height, width, thickness
    arc = [(-1.06,.0,-.16,.018,.014), (-.82,.04,-.12,.19,.105),
           (-.52,.135,-.045,.31,.19), (-.25,.29,.012,.31,.215),
           (.02,.43,.06,.24,.195), (.32,.48,.085,.18,.15),
           (.65,.44,.092,.13,.114), (.99,.35,.088,.086,.078),
           (1.28,.265,.076,.047,.046), (1.46,.215,.065,.014,.015)]
    path = list(spline([Vector(row[:3]) for row in arc], 4))
    sizes = list(spline([Vector((*row[3:], 0)) for row in arc], 4))
    for sign in (-1, 1):
        def arm(i, a, j):
            x, y, z = path[i]
            w, h, _ = sizes[i]
            flute = 1 + .046*math.cos(8*a)
            return x, sign*y+w*math.cos(a)*flute, z+h*math.sin(a)*flute
        loft(len(path), 32, arm, True, lambda i,j: int(j in (1, 14) or i == len(path)-5))

    # The hood shares the arm roots and their combed pearl finish. Roll
    # its front edge down at the sides, leaving the forward facet visible
    # under the brow. The closed return travels rigidly with the arms.
    hood = [(-.98,.05,-.105,.024), (-.76,.25,.004,.105),
            (-.43,.46,.107,.15), (-.10,.53,.185,.134),
            (.27,.52,.225,.112), (.58,.45,.221,.095),
            (.78,.37,.203,.065), (.91,.32,.173,.025)]
    spine = list(spline([Vector(row[:3]) for row in hood], 4))
    depth = list(spline([Vector((0, 0, row[3])) for row in hood], 4))

    def canopy(i, a, j):
        x, width, z = spine[i]
        v = math.cos(a)
        u = i/(len(spine)-1)
        z += depth[i].z*math.sin(a) - .139*v*v*math.sin(math.pi*u*.66)
        return x + .22*u**4*v*v, width*v, z

    loft(len(spine), 48, canopy, True, lambda i,j: int(j in (0, 23)))
    lens = [(.14,.05), (.37,.18), (.55,.205), (.70,.17), (.79,.115), (.83,.06)]
    loft(len(lens), 10, lambda i,a,j: (lens[i][0], lens[i][1]*math.cos(a+i*.24),
                                        -.01 + .68*lens[i][1]*math.sin(a+i*.24)),
         True, prism_finish)
    ob = mesh(K, fid, 'split_crest', verts, faces, pivot=pivot, weights=weights)
    ribbon_fields(ob, across, along)
    set_prism_materials(ob)
    for f, zone in zip(ob.data.polygons, finish):
        f.material_index = zone
        f.use_smooth = zone < 2
    pivot['gw_skin_contact'] = list(centre + r*Vector((.83*.87, 0, -.41 + .40*.69)))


def prism_finish(i, j):
    # Smoke behind alternating cool and warm cuts, with a silver girdle.
    if i == 0:
        return 1
    return (2, 3, 2, 4, 2, 1, 2, 5, 2, 3)[(j+3*i) % 10]


def set_prism_materials(ob):
    for zone in ('gw_silver', 'gw_smoke', 'gw_reflector', 'gw_prism_lens', 'gw_light'):
        ob.data.materials.append(bpy.data.materials[zone])


def tracking(K, hull, fid, size, pivot, muzzle, scale):
    """Grow the tracking optic out of a fixed pearl land."""
    centre = pivot.matrix_world.translation
    exit_ = Vector(muzzle['tip'])
    reach = (exit_.x - centre.x)
    if reach <= 0:
        raise ValueError(f'{fid}: expected a forward rest muzzle')
    r = max(.75 * reach, .25 * scale) * size
    pivot['gw_flex_mount'] = 'ribbon_knot'
    if K.code in ('ithar_CD5', 'ithar_GA1'):
        return _split_crest(K, hull, fid, pivot, centre, r)
    cols = 64
    # The Prism crown follows its transverse bridge.
    # Run 10: the Prism land fits the slim seat of the run 10 bridge ribbon.
    along, across = 1.05, 1.70
    azimuth = [TAU * j / cols for j in range(cols)]
    land = []
    for a in azimuth:
        p = centre + reach * Vector((-along * math.sin(a), across * math.cos(a), 0))
        q, _ = hull.sample(p, UP, max(1.2 * scale, 4.5 * reach))
        if q is None:
            # At the shoulder of the Prism bridge the glass drops into
            # the cleft. Pull the rim in along the bridge, never span air.
            for mul in (.85, .7, .55):
                q, _ = hull.sample(centre.lerp(p, mul), UP, max(1.2 * scale, 4.5 * reach))
                if q is not None:
                    break
        if q is None:
            raise ValueError(f'{K.code} {fid}: ribbon land has no crown at {tuple(p)}')
        land.append(q)
    # Remove one-vertex steps from sampling across ribbon edges. Keep the
    # rim itself inside the measured skin, without copying those steps up
    # through the visible shoulder. The broad shoulder takes the hull finish.
    smooth_z = [sum(land[(j + k) % cols].z * (7 - abs(k)) for k in range(-6, 7)) / 49
                for j in range(cols)]
    # The wing of the Prism bridge is flatter than the other hulls. Seat
    # the rim deeper there so the two surfaces cross instead of skimming.
    # Run 9: the Prism bridge is now a thin banked ribbon. Seat the rim a
    # little deeper than the other crowns, but inside that ribbon's depth.
    # Run 10: deeper on the Prism, so no dark collar shows under the knot head.
    inset = .36
    rim_z = [min(q.z, z) - r * inset for q, z in zip(land, smooth_z)]
    verts, weights = [], []
    # The turn is blended near the axis, where the rim moves least. Carry
    # the whole broad land at rest and keep the rolled crown at full weight.
    throat_z = min(exit_.z - .38 * r, sum(smooth_z) / cols + .37 * r)
    shoulder_rows, crown_rows = 21, 17
    for i in range(shoulder_rows):
        t = i / (shoulder_rows - 1)
        for j, a in enumerate(azimuth):
            c, sn = math.cos(a), math.sin(a)
            root = land[j].copy()
            root.z = rim_z[j]
            neck = Vector((centre.x - .69 * r * sn, centre.y + .80 * r * c, throat_z))
            v = root.lerp(neck, t)
            rise = t ** 1.55
            v.z = rim_z[j] * (1 - rise) + throat_z * rise
            verts.append(v)
            weights.append(ease((t - .46) / .54))
    for i in range(1, crown_rows + 1):
        t = i / crown_rows
        for a in azimuth:
            c, sn = math.cos(a), math.sin(a)
            neck = Vector((centre.x - .69 * r * sn, centre.y + .80 * r * c, throat_z))
            # A short almond-shaped head, cradled by the loops, with no long barrel.
            nose = exit_ + r * Vector((-.11 * c * c, .56 * c, .47 * sn))
            v = neck.lerp(nose, ease(t))
            v.z += .25 * r * math.sin(math.pi * t) * (.4 + .6 * sn)
            verts.append(v)
            weights.append(1.)
    lip = verts[-cols:]
    # The open-looking throat has real depth. Its returned pearl edge and
    # small silver eye are part of these same rings, with no second mesh.
    for depth, width in ((-.035, .94), (-.14, .80), (-.42, .62), (-.56, .32), (-.57, .045)):
        for v in lip:
            lateral = v - exit_
            verts.append(exit_ + Vector((lateral.x + r * depth, lateral.y * width, lateral.z * width)))
            weights.append(1.)
    rows = shoulder_rows + crown_rows
    n = rows + 5
    faces = grid(n, cols, True)
    faces += [tuple(reversed(range(cols))), tuple(range((n - 1) * cols, n * cols))]
    silver_start = (rows + 1) * cols
    silver_end = (n - 1) * cols
    # The two ends share their actual boundary vertices with the gun skin.
    # They cannot become separate shells in the contact map or peel when yawed.
    holes_a, a = graft_edge(shoulder_rows, cols // 2 - 5, cols)
    holes_b, b = graft_edge(shoulder_rows, -5, cols)
    sides = len(a)
    end_a, end_b = (sum((verts[i] for i in ring), Vector()) / sides for ring in (a, b))
    band, across, along = tied_ribbon(centre, reach, throat_z, r, end_a, end_b)
    pivot['gw_skin_contact'] = list(max(band, key=lambda v: v.z))
    seams = (align_edge(verts, a, band[:sides]), align_edge(verts, b[::-1], band[-sides:]))
    band_rows = len(band) // sides
    for edge, first, step in ((seams[0], 0, 1), (seams[1], band_rows - 1, -1)):
        for k in range(1, 5):
            for j, v in enumerate(edge):
                delta = verts[v] - band[first * sides + j]
                band[(first + k * step) * sides + j] += delta * (1. - ease(k / 5.))
    middle = band[sides:-sides]
    remap = seams[0] + list(range(len(verts), len(verts) + len(middle))) + seams[1]
    holes = holes_a | holes_b
    silver = {i - len(holes) for i in range(silver_start, silver_end)}
    faces = [f for i, f in enumerate(faces) if i not in holes]
    faces.extend(tuple(remap[i] for i in f) for f in grid(band_rows, sides, True))
    ribbon = mesh(K, fid, 'tied_ribbon_knot', verts + middle, faces, pivot=pivot,
                  weights=weights + [1.] * len(middle))
    ribbon_fields(ribbon, [math.cos(a) for _ in range(n) for a in azimuth] + across[sides:-sides],
                  [i / (n - 1) for i in range(n) for _ in azimuth] + along[sides:-sides])
    ribbon.data.materials.append(bpy.data.materials['gw_silver'])
    for face in ribbon.data.polygons:
        if face.index in silver:
            face.material_index = 1


def iris_leaves(pos, *, phase=0., lift=.39):
    """Seven solid pearl vanes. The flush face and its return morph together."""
    rows, cols = 18, 13
    cells = grid(rows, cols)
    count = rows * cols
    edge = ([*range(cols)] + [i * cols + cols - 1 for i in range(1, rows)] +
            [i for i in range(count - 2, count - cols - 1, -1)] +
            [i * cols for i in range(rows - 2, 0, -1)])
    verts, opened, faces = [], [], []
    for k in range(IRIS_LEAVES):
        offset = len(verts)
        for layer in (0., -.065):
            for i in range(rows):
                t = i / (rows - 1)
                for j in range(cols):
                    u = j / (cols - 1)
                    bevel = math.sin(math.pi * u) * math.sin(math.pi * t)
                    # Set narrow spiral seams flush into the lip. As the
                    # inner tips retract they separate into distinct leaves.
                    a = (k + .022 + .956 * u) * TAU / IRIS_LEAVES + .95 * (1. - t) ** 1.35
                    a += phase
                    depth = -.043 + .086 * bevel + layer
                    verts.append(pos(.01 + .995 * t, a, depth))
                    # Retract and lift the tips out of the cut plane. Their outer
                    # ends stay seated while the seven tapered tips stand apart.
                    inner = 1. - t
                    open_rad = .62 + .385 * t + .065 * inner ** 2 * (1. - math.sin(math.pi * u))
                    open_angle = a + (.20 + .24 * (1. - 2. * u)) * inner
                    opened.append(pos(open_rad, open_angle, depth + lift * inner ** 1.4))
        # The visible face points outward. The return and side walls close
        # the same leaf, rather than relying on double-sided material.
        faces.extend(tuple(offset + k for k in reversed(f)) for f in cells)
        faces.extend(tuple(offset + count + k for k in f) for f in cells)
        faces.extend((offset + a, offset + b, offset + count + b, offset + count + a)
                     for a, b in zip(edge, edge[1:] + edge[:1]))
    return verts, opened, faces, rows, cols


ROOT_HOLD = 0.88    # a ribbon vertex beside the barrel is drawn to this share of the barrel's radius there
ROOT_NEAR = (1.25, 1.9)   # full draw within the first barrel radii from the axis, none past the second
ROOT_LEAD = 1.5    # the draw eases in over this many barrel radii aft of the barrel's root
ROOT_FLOOR = 0.55  # run 12: where the land falls back near the axis, strips are held no deeper than this share of the widest reach
HEEL_LEAD = 0.8    # run 12: no point of a lance's land leads the land's middle by more than this many barrel radii
HEEL_EASE = 6      # run 12: the land's outline is eased over this many of the 72 columns either side (30 degrees)


def sink_into_root(K, shank, cols, p):
    """Run 11 (Neon r10 look: V-shaped ribbon scraps over the glass beside I16_11's lance root, a flat flap beside I8_37's
    lance 1, strands ending in needles short of the collar). The hull ribbons that run into the bow end inside or just
    beside the barrel's root, so their tips poked out of it. Every pearl ribbon and silver line vertex near the barrel is
    drawn in toward the lance's axis, under the barrel skin, easing in from aft: the strands run into the root and end
    inside it. Nothing beyond ROOT_NEAR moves."""
    rows = len(shank) // cols
    sta = []
    for i in range(rows):
        ring = shank[i * cols:(i + 1) * cols]
        x = sum(v.x for v in ring) / cols
        rad = max(math.hypot(v.y - p.y, v.z - p.z) for v in ring)
        sta.append((x, rad))
    sta.sort()
    x0, x1 = sta[0][0], sta[-1][0]

    def radius(x):
        if x <= x0:
            return sta[0][1]
        for (xa, ra), (xb, rb) in zip(sta, sta[1:]):
            if xa <= x <= xb:
                return ra + (rb - ra) * (x - xa) / max(xb - xa, 1e-9)
        return sta[-1][1]
    # Run 12 (Neon r11 look: tiny white splinters right above the back rim of I15_11's lance roots): the hold was a share of
    # the ring's widest reach, but the land is broad at the heel and narrow over the top, so a strip tip drawn to 0.88 of the
    # widest reach still stood out of the narrow top. Each vertex is held under the barrel skin in its own direction.
    rings = []
    for i in range(rows):
        ring = shank[i * cols:(i + 1) * cols]
        x = sum(v.x for v in ring) / cols
        rings.append((x, sorted((math.atan2(v.z - p.z, v.y - p.y), math.hypot(v.y - p.y, v.z - p.z)) for v in ring)))
    rings.sort(key=lambda r: r[0])

    def reach_at(ring, a):
        k = min(range(len(ring)), key=lambda j: abs(math.remainder(ring[j][0] - a, TAU)))
        return ring[k][1]

    def skin(x, a):
        if x <= rings[0][0]:
            return reach_at(rings[0][1], a)
        for (xa, ra), (xb, rb) in zip(rings, rings[1:]):
            if xa <= x <= xb:
                t = (x - xa) / max(xb - xa, 1e-9)
                return reach_at(ra, a) * (1. - t) + reach_at(rb, a) * t
        return reach_at(rings[-1][1], a)
    r0 = sta[0][1]
    lead = ROOT_LEAD * r0
    for ob in K.coll.objects:
        if ob.type != 'MESH' or not (ob.get('zone') == 'pearl ribbon' or ('ribbon' in ob.name and '_silver_' in ob.name)):
            continue
        mw = ob.matrix_world
        inv = mw.inverted()
        world = [mw @ v.co for v in ob.data.vertices]
        draw = []
        for w in world:
            if w.x < x0 - lead or w.x > x1:
                draw.append(0.)
                continue
            R = radius(w.x)
            d = math.hypot(w.y - p.y, w.z - p.z)
            near = ease((ROOT_NEAR[1] * R - d) / ((ROOT_NEAR[1] - ROOT_NEAR[0]) * R))
            draw.append(near * ease((w.x - (x0 - lead)) / lead))
        moved = False
        for v, w, k in zip(ob.data.vertices, world, draw):
            if k <= 0.:
                continue
            d = math.hypot(w.y - p.y, w.z - p.z)
            hold = ROOT_HOLD * max(skin(w.x, math.atan2(w.z - p.z, w.y - p.y)), ROOT_FLOOR * radius(w.x))
            if d <= hold or d < 1e-9:
                continue
            nd = d + (hold - d) * k
            w.y = p.y + (w.y - p.y) * nd / d
            w.z = p.z + (w.z - p.z) * nd / d
            v.co = inv @ w
            moved = True
        if moved:
            ob.data.update()


def _draw_carrier_canes(K, bow, r, verts, cols):
    """Run the actual twelve hull surfaces to the first silver ferrule.

    Work after fitting so the longer cane cannot advance the socket probe.
    Each row keeps its original strand coordinate across the entire taper.
    """
    join = 21
    start = bow.x - 1.85*r
    sheet_end = bow.x + (.40/.26)*r
    end = sum(v.x for v in verts[join*cols:(join+1)*cols])/cols
    # Recess the support beneath the continuous sleeve until its first ring.
    for j, v in enumerate(verts[:join*cols]):
        f = .68 + .32*ease((j//cols-18)/3)
        v.y = bow.y + f*(v.y-bow.y)
        v.z = bow.z + f*(v.z-bow.z)
    for ob in K.coll.objects:
        if not ob.name.startswith('ga1_ribbon_'):
            continue
        lane = int(ob.name.rsplit('_', 1)[1])
        mw = ob.matrix_world
        inv = mw.inverted()
        me = ob.data
        field = me.attributes['gw_across'].data
        for i, v in enumerate(me.vertices):
            w = mw @ v.co
            if w.x <= start:
                continue
            # The sheet's last station is 0.40 beyond the bow. Keep the
            # inner return beneath the visible face throughout the taper.
            t = min(1., (w.x-start)/(sheet_end-start))
            u = ease(t/.52)
            a = math.atan2(w.z-bow.z, w.y-bow.y)
            across = field[i].value
            target = (lane+.5 + .5*across)*TAU/12
            a += u*math.remainder(target-a, TAU)
            x = w.x + (end+.03*r-sheet_end)*t*t
            d = (x-start)/(end-start)
            radius = r*(.42 + 1.64*max(0., 1.-d)**1.46)
            radius += r*(.07*(1.-across*across) - .16*ease((t-.88)/.12))
            if i >= len(me.vertices)//2:
                radius -= .09*r
            rho = math.hypot(w.y-bow.y, w.z-bow.z)
            rho += u*(radius-rho)
            v.co = inv @ Vector((x, bow.y+rho*math.cos(a), bow.z+rho*math.sin(a)))
        me.update()


def lance(K, hull, fid, fit, scale):
    x, y, z, radius = fit
    r = scale * radius
    p = Vector((0 if x is None else x * scale, y * scale, z * scale))
    if x is None:
        p, _ = hull.sample(p, FORE, 1.)
        if p is None:
            raise ValueError(f'{K.code} {fid}: no bow skin along the original lance side')
        p = p.copy()
    # Roll the bow ribbon into a shank with free air around its muzzle.
    # Find the bow in the *whole* mouth footprint: on the Ark the mosaic
    # nose beyond the side socket hid part of the old muzzle in profile.
    bow = p
    cols = 72
    angles = [TAU * j / cols for j in range(cols)]
    front = bow.x
    for d in (0., .60, 1.22):
        for a in angles[::3]:
            q, _ = hull.sample(bow + r * d * Vector((0., math.cos(a), math.sin(a))), FORE, 12. * r)
            if q is not None:
                front = max(front, q.x)
    p = Vector((max(bow.x + 7.2 * r, front + 4.4 * r), bow.y, bow.z))

    drawn = K.code in ('ithar_CD5', 'ithar_GA1')

    def pos(rad, angle, depth):
        if drawn:
            # Keep the original iris exit and axis. Draw the throat down
            # to a small circular mouth instead of raking the cut forward.
            return p + .073 * r * Vector((depth, rad * math.cos(angle), rad * math.sin(angle)))
        z = rad * math.sin(angle)
        return p + r * Vector((depth - IRIS_RAKE * z, rad * math.cos(angle), z))

    roots = []
    for a in angles:
        # A broad flat pearl land narrows as it rolls. Pull the root into
        # the same bow skin even where the tip falls away at its corners.
        side = Vector((0., 1.84 * math.cos(a), 1.34 * math.sin(a)))
        # On the Ark keep the land in the last bow ribbon, clear of the
        # locked side breach behind it. Narrow the sweep, not the barrel.
        aft_limit = bow.x - (1.9 if K.code == 'ithar_CD5' else 8.) * r
        for mul in (1., .88, .76, .64, .52, .40, .28, .16, .04):
            q, _ = hull.sample(bow + r * side * mul, FORE, 8. * r)
            if q is not None and q.x - .65 * r >= aft_limit:
                break
        else:
            raise ValueError(f'{K.code} {fid}: fluted lance has no bow land at {a:.2f}')
        roots.append(q - FORE * (.65 * r))
    # Run 12 (Neon r11 look: a flat pale trapezoid flap on I8_37 lance 1's inner flank, over the glass): where the bow skin
    # beside the barrel lies far ahead of the rest of the land (the inner flank between the two Ark lances), its root
    # dragged the heel forward along the barrel as a flat fin. A land point may lead the land's middle by HEEL_LEAD barrel
    # radii at most; behind the bow skin it sits inside the hull.
    lead_x = sorted(q.x for q in roots)[len(roots) // 2] + HEEL_LEAD * r
    roots = [Vector((min(q.x, lead_x), q.y, q.z)) for q in roots]
    # Where the bow skin falls away aft of the land (aft_limit), the root fell back to a point near the barrel's axis, so the
    # land stepped from the broad heel to the axis within one column: a flat straight-edged flap. The land's outline (each
    # root's reach from the axis and its station along the barrel) is eased round the ring, HEEL_EASE columns either side.
    reach = [math.hypot(q.y - p.y, q.z - p.z) for q in roots]
    turn = [math.atan2(q.z - p.z, q.y - p.y) for q in roots]
    span = [math.cos(.5 * math.pi * k / (HEEL_EASE + 1)) ** 2 for k in range(-HEEL_EASE, HEEL_EASE + 1)]
    total = sum(span)

    def eased(vals, j):
        return sum(w * vals[(j + k - HEEL_EASE) % cols] for k, w in enumerate(span)) / total
    xs = [q.x for q in roots]
    roots = [Vector((eased(xs, j), p.y + eased(reach, j) * math.cos(turn[j]), p.z + eased(reach, j) * math.sin(turn[j])))
             for j in range(cols)]
    verts = []
    rows = 29
    for i in range(rows):
        t = i / (rows - 1)
        for a, root in zip(angles, roots):
            # The wide heel and lower flank merge into one tube early.
            # Carry the grooves along the exposed shank, not just the lip.
            c, s = math.cos(a), math.sin(a)
            flute = 1.64 * soft_flutes(a, 9)
            radius = 1.13 + flute - .10 * math.sin(math.pi * t) ** 2
            v = pos(radius, a, -.27)
            if drawn:
                radius = .27 + (1.03 + .35 * flute) * (1 - t) ** 1.35
                # Draw the last crystal out to the unchanged iris plane.
                if i >= 26:
                    radius = (.244, .16, .082)[i-26]
                v = p + r * Vector((-.02, radius * c, radius * s))
            merge = ease(t / .49)
            lateral = root.lerp(v, merge)
            lateral.x = root.x * (1. - t) + v.x * t
            lateral.y += r * .20 * c * math.sin(math.pi * merge)
            lateral.z -= r * .30 * max(-s, 0.) * math.sin(math.pi * merge)
            verts.append(lateral)
    # Round the flutes into the pearl lip. The returned rim leaves a real
    # pocket around the seven overlapping leaves, with no paint disc.
    lip_profile = ((1.10, -.095, 1.0), (1.065, -.015, .47), (1.01, 0., 0.),
                   (.97, -.065, 0.), (.91, -.45, 0.))
    verts.extend(pos(rad + weight * soft_flutes(a, 9), a, d) for rad, d, weight in lip_profile for a in angles)
    rows += len(lip_profile)
    if K.code == 'ithar_GA1':
        _draw_carrier_canes(K, bow, r, verts, cols)
    else:
        sink_into_root(K, verts[:29 * cols], cols, p)
    flare = mesh(K, fid, 'rolled_flute_barrel', verts, grid(rows, cols, True))
    if K.code == 'ithar_GA1':
        # Return the same twelve combed sections around the lance as on
        # the drive collar. A cosine across the entire shank produced one
        # broad, smooth stripe instead of the flutes on each entering cane.
        pitch = cols//12
        ribbon_fields(flare, [1.-2*abs(i%(2*pitch)-pitch)/pitch for i in range(rows*cols)],
                      [.94+.12*i/(rows-1) for i in range(rows) for a in angles])
    else:
        ribbon_fields(flare, [math.cos(a) for _ in range(rows) for a in angles],
                      [i / (rows - 1) for i in range(rows) for _ in angles])
    if drawn:
        set_prism_materials(flare)
        for face in flare.data.polygons:
            row, col = divmod(face.index, cols)
            if row in (21, 25, 28) or (10 < row < 26 and col % 12 == 0):
                face.material_index = 1
            elif row >= 26:
                # Four pearl claws taper down the faceted throat.
                edge = col % (cols // 4)
                if edge == 0:
                    face.material_index = 1
                elif edge > 28-row:
                    face.material_index = prism_finish(row-25, col*10//cols)
                    face.use_smooth = False
    # Keep the same barrel and shot line. Only the solid leaf assembly moves.
    verts, opened, faces, rows, cols = iris_leaves(pos)
    blades = mesh(K, fid, 'iris_blades', verts, faces)
    strands(blades, rows, cols)
    blades['gw_iris'] = fid
    delta = [b - a for a, b in zip(verts, opened)]
    blades.data.attributes.new('gw_iris_open', 'FLOAT_VECTOR', 'POINT').data.foreach_set(
        'vector', [c for v in delta for c in v])
    blades['gw_iris_exit'] = list(p)
    blades['contact_hosts'] = flare.name
    # A moulded pocket behind the iris, not a transparent paint insert.
    verts = [pos(rad, a, d) for rad, d in ((.93, -.40), (.83, -.83), (.42, -1.14), (.01, -1.21))
             for a in angles]
    well = mesh(K, fid, 'iris_well', verts, grid(4, len(angles), True), 'gw_silver')
    well['contact_hosts'] = flare.name


BRIDGE_SWEEP = 0.9
SEAT_SWEEP = 0.55   # run 12: the knot's bridge sweeps both arms aft from the knot (a chevron), never past it
ROOT_FLARE = 0.15   # run 12: each strap widens a little into its pod, like a fillet, not a crease
ROOT_SINK = 1.2     # run 12: past the cleft each strap's top sinks this many drum half-heights, so its end dives into the pod
END_ROUND = 0.14    # run 12: the last share of each strap's run closes to a rounded, buried tip (no flat T-bar cap)
LIGHT_NARROW = 0.5
LIGHT_TUCK = 0.3
LIGHT_RING = 6


def ribbon_bridge(ob, light, sway, seat=False):
    """Run 9: the Prism bridge as one banked pearl ribbon, not a drum between the pods.

    The station curve, the crown height under the knot and the buried ends
    stay where the sheet put them. Across the open cleft the strap thins to
    a ribbon's depth, broadens, sways in plan and banks like the hull
    ribbons, so no pylon stands between the pods. Its stored-light strip
    follows the new underside.

    Run 10 (Neon r9 look: chunky flaps and a blunt slab): the strap is a slim ribbon along its whole length. It tapers
    from its roots into a narrow waist over the cleft (fore and aft a little under half the old drum), is under half the
    drum's depth, and keeps its buried top line, so it grows out of the pods like the hull ribbons. With `seat` it swells
    only under the knot, just enough for the knot's land, so the knot sits inset in the ribbon.
    """
    me = ob.data
    n = 41
    row = len(me.vertices) // n
    if row * n != len(me.vertices):
        raise ValueError(f'{ob.name}: unexpected Prism bridge stations')
    stations = []
    for i in range(n):
        ring = [me.vertices[i * row + j].co for j in range(row)]
        xs, zs = [v.x for v in ring], [v.z for v in ring]
        stations.append((sum(v.y for v in ring) / row, (min(xs) + max(xs)) / 2, (max(xs) - min(xs)) / 2,
                         min(zs), max(zs)))
    half = max(abs(s[0]) for s in stations)
    cols = 48
    verts, across, along, bottoms = [], [], [], []
    for i, (y, cx, w0, bot0, top0) in enumerate(stations):
        u = y / half
        # 1 over the open cleft, 0 where the ends are buried in the pods.
        span = ease((.52 - abs(u)) / .26)
        h0 = (top0 - bot0) / 2
        h = h0 * (.46 - .16 * span)
        zc = top0 - h
        # Roots 0.56 of the drum, waist 0.40 over the cleft; the knot's seat 0.80 at the middle.
        hold = ease((.26 - abs(u)) / .16) if seat else 0.
        w = w0 * (.56 - .16 * span + .40 * hold * span)
        cx_old = cx
        # Run 11 (Neon r10 look): the strap crosses the cleft on a diagonal (BRIDGE_SWEEP drum half-widths of run at
        # its buried ends, the same hand as its sway), so it leaves each pod swept along the braid, not square to it.
        if seat:
            # Run 12 (Neon r11 look: the far half ran on past O1 as a pale hooked arm): the knot sits at the forward apex and
            # both arms sweep aft from it into their pods, so nothing of the strap reaches past the knot.
            cx -= SEAT_SWEEP * w0 * (math.sqrt(u * u + .05) - math.sqrt(.05))   # smooth under the knot
        else:
            cx += sway * BRIDGE_SWEEP * w0 * u
        # Run 12: the roots broaden into the pods (a fillet), and the buried ends close to a rounded tip.
        w *= 1. + ROOT_FLARE * (1. - span) ** 2
        zc -= ROOT_SINK * h0 * (1. - span)
        end = (abs(u) - (1. - END_ROUND)) / END_ROUND
        if end > 0.:
            tip = math.sqrt(max(1. - end * end, .04))
            zc += h * (1. - tip)
            w *= tip
            h *= tip
        cx += sway * .30 * w0 * math.sin(math.pi * u / .52) * span * (1. - hold)
        # Run 11: the seat under the knot stays level. Banked at full width beside the knot, one edge rose as a C lip.
        roll = sway * .34 * math.sin(math.pi * u / .52) * span * (1. - hold)
        cr, sr = math.cos(roll), math.sin(roll)
        low = top0
        for j in range(cols):
            a = TAU * j / cols
            px, pz = math.cos(a), math.sin(a)
            # A lens section with a soft fluted top, like the hull ribbons.
            dz = h * math.copysign(abs(pz) ** .55, pz)
            if pz > 0:
                dz += h * .16 * span * pz * pz * (.5 + .5 * math.cos(6 * math.pi * px))
            dx = w * px
            x, z = dx * cr - dz * sr, dx * sr + dz * cr
            verts.append((cx + x, y, zc + z))
            low = min(low, zc + z)
            across.append(px)
            along.append(i / (n - 1))
        # the strip runs along the middle of the banked underside (not its lowest edge, which banking turns outward)
        bottoms.append((y, zc - h * cr - bot0, cx_old, cx + h * sr, h, min(1., w / (.40 * w0), h / (.30 * h0))))
    faces = [(i * cols + j, (i + 1) * cols + j, (i + 1) * cols + (j + 1) % cols, i * cols + (j + 1) % cols)
             for i in range(n - 1) for j in range(cols)]
    faces += [tuple(range(cols)), tuple(reversed(range((n - 1) * cols, n * cols)))]
    new = bpy.data.meshes.new(me.name + '_ribbon')
    new.from_pydata(verts, [], faces)
    new.materials.append(me.materials[0])
    for p in new.polygons:
        p.use_smooth = p.index < len(faces) - 2
    new.update()
    # Keep the caps pointing out of the strap, as the old tube's were.
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(new)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(new)
    bm.free()
    ob.data = new
    bpy.data.meshes.remove(me)
    ribbon_fields(ob, across, along)
    if light is not None:
        # Run 11 (Neon r10 look: two purple slivers on the aft bridge's flanks): the strip follows the strap's sway and
        # sweep along the middle of its underside, narrowed and tucked up into the underside, so it shows only from below.
        vs = light.data.vertices
        ring = LIGHT_RING if len(vs) % LIGHT_RING == 0 else 1
        for r0 in range(0, len(vs), ring):
            pts = [vs[r0 + j].co.copy() for j in range(ring)]
            mid = sum(pts, Vector()) / ring
            k = min(range(n), key=lambda i: abs(bottoms[i][0] - mid.y))
            _, drop, _, under_x, h, size = bottoms[k]
            # the tube's centre on the middle of the underside, the tube LIGHT_NARROW of its old size, LIGHT_TUCK of the
            # strap's half depth up inside it: a glowing seam seen from below, never a sliver on the flank
            centre = Vector((under_x, mid.y, mid.z + drop + LIGHT_TUCK * h))
            for j, p in enumerate(pts):
                d = p - mid
                # run 12: the tube shrinks with the strap where it dives into a pod or closes to its tip (no pale tendril)
                vs[r0 + j].co = Vector((centre.x + d.x * LIGHT_NARROW * size, p.y, centre.z + d.z * LIGHT_NARROW * size))
        light.data.update()


def cut_prism(K, name, centre, radius, profile, group, *, amber=False):
    """Twist the facet rows through a silver seat. The last ring faces forward."""
    verts = []
    for i, (x, r) in enumerate(profile):
        for j in range(10):
            a = TAU * j / 10 + .24 * i
            verts.append(centre + radius * Vector((x, r * math.cos(a), r * math.sin(a))))
    faces = grid(len(profile), 10, True)
    faces += [tuple(reversed(range(10))), tuple(range(len(verts)-10, len(verts)))]
    ob = K._obj(name, verts, faces, 'gw_pearl', grp=group, role='mount')
    # Mixed materials on a single moving mesh go through the parts atlas.
    # Standalone glow slots fall back to pearl there, so store the three
    # coloured cuts directly on glass corners. No interpolation across facets.
    for zone in ('gw_silver', 'gw_smoke', 'gw_mosaic'):
        ob.data.materials.append(bpy.data.materials[zone])
    hot = (.98, .39, .04) if amber else (.53, .12, .98)
    colours = {3: (.24, .46, .80), 4: hot, 5: (.44, .97, .79)}
    ob.data.attributes.new('gw_blown', 'FLOAT', 'POINT').data.foreach_set('value', [1.] * len(verts))
    tint = ob.data.color_attributes.new('gw_tint', 'FLOAT_COLOR', 'CORNER')
    for face in ob.data.polygons:
        i, j = divmod(face.index, 10)
        cut = prism_finish(i, j) if i < len(profile)-1 else 5
        face.material_index = min(3, cut)
        if cut in colours:
            for loop in face.loop_indices:
                tint.data[loop].color = (*colours[cut], 1.)
    return ob


def crown_detail(K, fid, pivot):
    """A combed hood and inset cut stone ride the original rigid end of O1."""
    centre = pivot.matrix_world.translation
    focus = cut_prism(K, fid + '_focus', centre, 1.,
                      [(.112,.071), (.158,.089), (.232,.082), (.272,.078), (.301,.055), (.317,.027)], fid)
    # Follow the crown's rolled flutes, opening the brow over the silver bore.
    profile = [(-.335,.014,.045,.012), (-.25,.095,.081,.052), (-.10,.156,.115,.071),
               (.056,.174,.135,.060), (.20,.157,.138,.045), (.28,.131,.133,.031), (.32,.112,.12,.012)]
    path = list(spline([Vector(row[:3]) for row in profile], 5))
    depth = list(spline([Vector((0., 0., row[3])) for row in profile], 5))
    verts = []
    for i, (x, width, z) in enumerate(path):
        for j in range(48):
            a = j * TAU / 48
            v = math.cos(a)
            drop = width * v * v
            verts.append(centre + Vector((x + .29 * drop, width * v,
                                           z + depth[i].z * math.sin(a) - .78 * drop)))
    faces = grid(len(path), 48, True)
    faces += [tuple(reversed(range(48))), tuple(range(len(verts)-48, len(verts)))]
    hood = mesh(K, fid, 'brow', verts, faces)
    ribbon_fields(hood, [math.cos(i*TAU/48) for i in range(len(verts))],
                  [i//48/(len(path)-1) for i in range(len(verts))])
    hood.data.attributes.new('gw_smooth', 'FLOAT', 'POINT').data.foreach_set('value', [1.] * len(verts))
    hood.data.materials.append(bpy.data.materials['gw_silver'])
    for face in hood.data.polygons:
        face.material_index = int(face.index % 48 in (0, 23))
    for part in (hood, focus):
        world = part.matrix_world.copy()
        part.parent = pivot
        part.matrix_world = world
        part['machine'], part['part_kind'] = 1, 'gun'
        part['role'], part['turret'] = 'turn', 1
        part.data.attributes.new('gw_flex', 'FLOAT', 'POINT').data.foreach_set('value', [1.] * len(part.data.vertices))


def blown_crown(K, fid, pivot, scale):
    """Issue 2964 run 13: O1's crown is the top of the blown gather, cut level at its waist round the yaw axis (a surface
    of revolution there), so it turns about the pivot with the rim sliding on itself: no gap or twist at any aim. The rim
    ring is the fixed row of the flexing-root rig and the rest turns whole (a blend through the waist would pinch it)."""
    ob = K.coll.objects[f'{K.code}_{fid}_crown']
    cx, cy, zw, _ = ob['gw_waist']
    zw *= scale
    world = ob.matrix_world.copy()
    ob.parent = pivot
    ob.matrix_world = world
    w = [0. if abs((world @ v.co).z - zw) < 1e-5 else 1. for v in ob.data.vertices]
    ob.data.attributes.new('gw_flex', 'FLOAT', 'POINT').data.foreach_set('value', w)
    ob['machine'], ob['part_kind'], ob['grp'], ob['role'] = 1, 'gun', fid, 'mount'
    pivot['gw_flex_mount'] = 'R1B'
    top = max((world @ v.co for v in ob.data.vertices), key=lambda v: v.z)
    pivot['gw_skin_contact'] = list(top)


def blown_mouth(K, fid, scale):
    """Issue 2964 run 13: the bow canes draw into the lance and its rolled mouth in the gather itself; only the Iris (seven
    pearl leaves that part to fire) and its moulded well sit in the mouth, on the gather's own bevel."""
    mx, my, mz, rake, _, seat = K.gw_mouths[fid]
    p = Vector((mx, my, mz)) * scale
    r = seat * scale
    host = f'{K.code}_{"port" if my > 0 else "stbd"}_pane_hull'

    def pos(rad, angle, depth):
        z = rad * math.sin(angle)
        return p + r * Vector((depth - rake * z, rad * math.cos(angle), z))
    # The shallow Prism bevel needs less lift to keep the open blades
    # clear in broadside projection. Clock the seams away from the centre.
    pose = dict(phase=.10, lift=.26) if K.code == 'ithar_GP1' else {}
    verts, opened, faces, rows, cols = iris_leaves(pos, **pose)
    blades = mesh(K, fid, 'iris_blades', verts, faces)
    strands(blades, rows, cols)
    if K.code == 'ithar_GP1':
        # Inlay a silver spiral and a dark, diamond-shaped cut in each
        # petal. Use the existing faces so the inlay follows the morph.
        for zone in ('gw_silver', 'gw_smoke'):
            blades.data.materials.append(bpy.data.materials[zone])
        stride = len(faces) // IRIS_LEAVES
        for face in blades.data.polygons:
            i, j = divmod(face.index % stride, cols - 1)
            if i >= rows - 1:
                continue
            cut = abs(i - 11) + abs(j - 6)
            if j == 0 or cut == 2:
                face.material_index = 1
            elif cut < 2:
                face.material_index = 2
    blades['gw_iris'] = fid
    delta = [b - a for a, b in zip(verts, opened)]
    blades.data.attributes.new('gw_iris_open', 'FLOAT_VECTOR', 'POINT').data.foreach_set(
        'vector', [c for v in delta for c in v])
    blades['gw_iris_exit'] = list(p)
    blades['contact_hosts'] = host
    angles = [TAU * j / 72 for j in range(72)]
    verts = [pos(rad, a, d) for rad, d in ((.98, -.40), (.86, -.83), (.44, -1.14), (.01, -1.21)) for a in angles]
    well = mesh(K, fid, 'iris_well', verts, grid(4, len(angles), True), 'gw_silver')
    well['contact_hosts'] = host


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
    # The Prism's old crown trims frame the collar like brackets in the
    # battle view. Leave the structural bridge, bare pearl at the knot.
    brackets = {f'{K.code}_bridge_{end}_silver_{side}' for end in ('aft', 'fwd') for side in ('a', 'f')
               } if K.code == 'ithar_GP1' else set()
    # O1 uses the finished moving pieces already checked on the sheet.
    if K.code == 'ithar_GP1' and getattr(K, 'gw_blown', False):
        sockets = iris_fits.keys()
    for ob in list(K.coll.objects):
        if ob.type == 'MESH' and (ob.get('grp') in sockets or ob.name in brackets):
            bpy.data.objects.remove(ob, do_unlink=True)
    if getattr(K, 'gw_blown', False):
        bpy.context.view_layer.update()
        for fid in tracking_fits:
            blown_crown(K, fid, K.coll.objects[f'{fid}_turret'], scale)
        for fid in iris_fits:
            blown_mouth(K, fid, scale)
        return
    if K.code == 'ithar_GP1':
        # Run 9 (Neon r8 look, one-model rule): no pylons between the pods.
        for end, sway in (('aft', -1.), ('fwd', 1.)):
            name = f'{K.code}_bridge_{end}'
            ribbon_bridge(K.coll.objects[name], K.coll.objects.get(name + '_light'), sway, seat=end == 'fwd')
    bpy.context.view_layer.update()
    surfaces = [o for o in K.coll.objects if o.type == 'MESH' and
                (o.get('role') == 'hull' or o.get('zone') == 'pearl ribbon' or
                 'ribbon_' in o.name or '_leaf_' in o.name or o.name.endswith(('_bridge_fwd', '_bridge_aft')))
                and '_silver_' not in o.name]
    hull = Skin(surfaces)
    # Run 10: the Prism knot's land follows its own bridge ribbon only. Sampling the pods as well dropped its rim down
    # the pods' inner flanks and into the cleft, so the knot base read as wings and legs, not a knot set in the ribbon.
    seat = Skin([K.coll.objects[f'{K.code}_bridge_fwd']]) if K.code == 'ithar_GP1' else hull
    for fid, size in tracking_fits.items():
        tracking(K, seat, fid, size, K.coll.objects[f'{fid}_turret'], muzzles[fid], scale)
    for fid, design in iris_fits.items():
        lance(K, hull, fid, design, scale)
