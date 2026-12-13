# Plate run ends (issue 3155, Ryan Dec 8 2026 on the Hammer pilot: the plating "cuts off early or before it's supposed to be
# flush with other parts, so it feels incomplete and disjointed rather than a cohesive armor plate system"; the Chorus armour
# had the same fault before). Any faction: a plate run must end flush against the next plate, a fitting, a trim or the hull's
# own edge, never a short way off it with a strip of bare hull showing between.
# How: every hull mass the build sheet names (kit.py mass() tags it 'mass') is sampled on its faces; a sample is covered when
# a short ray out along the face normal meets any other piece (a plate, a band, a trim, a fitting or another mass) within
# reach. A bare sample is a short end when no cover stands within JOINT (a plain butt joint between two plates is a seam,
# not a gap) and the cover within GAP round it, on the same surface, does not all lie to one side of it (beside one
# straight plate edge it does; between two run ends it does not). Short-end samples are grouped into clusters; the check
# lists them with their area and position. It reads the scene only and changes nothing.
# Used by recipe stage 4's audit (tools/recipe/audit.py: a printed warning over LIMIT and the clusters in audit.json; R555
# look checks warn, never fail). Self-test: plate_ends_selftest.py.
import math
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.kdtree import KDTree

# all as shares of the ship's length (the sheet's scale or the stage 4 blend's, normalised to length 1)
STEP = 1 / 450     # sample spacing
JOINT = 1 / 600    # a bare sample this close to cover is a seam, a butt joint or a chine gap
GAP = 1 / 38       # cover on both sides within this: catches wider short-ended pockets while leaving 0.08 deliberate bands clean
REACH = 1 / 180    # how far out a covering piece may stand (plates, bands, seats, fitting feet)
OPEN = math.radians(150)   # the widest empty arc of cover round a short-end sample
LIMIT = 0.004      # warn when the short-end area is over this share of the sampled mass area


def _tris(ob):
    me = ob.data
    M = ob.matrix_world
    R = M.to_3x3().inverted().transposed()
    me.calc_loop_triangles()
    V = [M @ v.co for v in me.vertices]
    for t in me.loop_triangles:
        a, b, c = (V[i] for i in t.vertices)
        n = (R @ t.normal).normalized()
        yield a, b, c, n


def _samples(a, b, c, step):
    """points spread evenly over a triangle, about one per step squared (stratified, deterministic)"""
    ab, ac = b - a, c - a
    area = ab.cross(ac).length / 2
    if area < 1e-12:
        return []
    k = max(1, int(round(area / (step * step))))
    out = []
    g = (math.sqrt(5) - 1) / 2
    for i in range(k):
        u, v = (i + .5) / k, (i * g) % 1.
        su = math.sqrt(u)
        out.append(a + ab * (su * (1 - v)) + ac * (su * v))
    return out, area


def check(objects, length=None, step=STEP, joint=JOINT, gap=GAP, reach=REACH, debug=None):
    """objects: the scene's mesh objects. Returns dict(samples, bare, short, area, short_area, share, clusters=[...])."""
    meshes = [o for o in objects if o.type == 'MESH' and not o.get('inside') and o.get('role') not in ('interior', 'glow')]
    masses = [o for o in meshes if o.get('mass')]
    if not masses:
        return dict(samples=0, bare=0, short=0, area=0., short_area=0., share=0., clusters=[], note='no masses tagged')
    if length is None:
        xs = [(o.matrix_world @ Vector(c)).x for o in meshes for c in o.bound_box]
        length = max(xs) - min(xs)
    step, joint, gap, reach = step * length, joint * length, gap * length, reach * length
    # one tree over every piece; a hit on the sampled mass itself (its far side, a fold) is passed through
    V, F, owner = [], [], []
    for k, o in enumerate(meshes):
        o.data.calc_loop_triangles()
        M = o.matrix_world
        base = len(V)
        V.extend(M @ v.co for v in o.data.vertices)
        for t in o.data.loop_triangles:
            F.append(tuple(base + i for i in t.vertices))
            owner.append(k)
    tree = BVHTree.FromPolygons(V, F, all_triangles=True)
    pts = []   # (point, normal, covered, weight)
    for o in masses:
        me_k = meshes.index(o)
        for a, b, c, n in _tris(o):
            res = _samples(a, b, c, step)
            if not res:
                continue
            ss, area = res
            w = area / max(1, len(ss))
            for p in ss:
                org, left, cov = p + n * 1e-5 * length, reach * 6.0, False
                traveled = 0.0
                while left > 0:
                    hit, hn, fi, d = tree.ray_cast(org, n, left)
                    if hit is None:
                        break
                    traveled += d
                    if owner[fi] != me_k:
                        # only the first other piece the ray meets decides. Within reach: covered by plating or a
                        # fitting. Beyond reach: covered only when that first hit leaves a solid from inside
                        # (hn.dot(n) > 0.1: the sample is buried in lower_belt, trunk or a cradle). Entering a piece
                        # that stands clear is not cover, so the ray never counts the far side of a standing-off part.
                        cov = traveled <= reach or (hn is not None and hn.dot(n) > 0.1)
                        break
                    org, left = hit + n * 1e-5 * length, left - d - 1e-5 * length
                pts.append((p, n, cov, w))
    cov_pts = [p for p in pts if p[2]]
    kd = KDTree(max(1, len(cov_pts)))
    for i, p in enumerate(cov_pts):
        kd.insert(p[0], i)
    kd.balance()
    short = []
    for p, n, c, w in pts:
        if c or not cov_pts:
            continue
        near = kd.find(p)
        if near[2] is None or near[2] < joint:
            continue
        # cover across the gap: the cover round the sample (on this surface, within GAP) must not all lie to one side of
        # it. Beside one straight plate edge every cover direction falls in one half-plane (the widest empty arc is over
        # 180 degrees); between two run ends the cover stands on both sides and no empty arc reaches OPEN.
        ang = []
        u = n.orthogonal().normalized()
        v_ = n.cross(u)
        for q, i, d in kd.find_range(p, gap):
            t = q - p
            # cover on this same surface only: not a mass's far side, a face round a chine, or hull under another mass
            if cov_pts[i][1].dot(n) < .8 or abs(t.dot(n)) > 2 * joint + .15 * t.length:
                continue
            a, b = t.dot(u), t.dot(v_)
            if a * a + b * b > joint * joint:
                ang.append(math.atan2(b, a))
        if len(ang) < 2:
            continue
        ang.sort()
        widest = max([ang[k + 1] - ang[k] for k in range(len(ang) - 1)] + [ang[0] + 2 * math.pi - ang[-1]])
        across = widest < OPEN
        if across:
            short.append((p, w))
    # clusters: short samples within two steps of each other
    clusters = []
    if short:
        kd2 = KDTree(len(short))
        for i, (p, _) in enumerate(short):
            kd2.insert(p, i)
        kd2.balance()
        seen = [False] * len(short)
        for i in range(len(short)):
            if seen[i]:
                continue
            stack, members = [i], []
            seen[i] = True
            while stack:
                j = stack.pop()
                members.append(j)
                for _, k, _ in kd2.find_range(short[j][0], step * 2.2):
                    if not seen[k]:
                        seen[k] = True
                        stack.append(k)
            area = sum(short[j][1] for j in members)
            cen = sum((short[j][0] for j in members), Vector()) / len(members)
            clusters.append(dict(at=[round(v / length, 4) for v in cen], area=area / length ** 2, samples=len(members)))
        clusters.sort(key=lambda c: -c['area'])
    total = sum(p[3] for p in pts)
    ba = sum(p[3] for p in pts if not p[2])
    sa = sum(w for _, w in short)
    if debug is not None:
        debug['short'] = [tuple(p) for p, _ in short]
        debug['bare'] = [tuple(p[0]) for p in pts if not p[2]]
    return dict(samples=len(pts), bare=sum(1 for p in pts if not p[2]), short=len(short), area=total / length ** 2,
                short_area=sa / length ** 2, share=(sa / total) if total else 0.,
                bare_share=(ba / total) if total else 0., clusters=clusters)
