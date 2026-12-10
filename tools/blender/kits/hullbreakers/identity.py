# Ashfall Hullbreakers (corsair) identity supplement FS-corsair (issue 2916 run 3).
# Ryan, Dec 5 2026 01:52 UTC, on the run 2 paint-over sheets (project files board/1205/2916r2/): "Build those three"; the
# Hullbreakers' FS-corsair is "dim red markers, scraped edges, small welded repair plates". Ryan, Dec 4 12:44 UTC: a supplement
# of small repeated functional detail on the existing surface, never a motif (no scoop, teeth or brace), never paint (one-model
# rule, Dec 4 20:12 UTC). Their Never list bans bright light, so every marker lens is the stack's dull red salvage lamp
# (slit_b in stack.py SLITS, under its brightness cap), never the brighter running light.
# What this kit file gives a Hullbreaker sheet, placed by ray casts on the finished ship (after every plate, part, trophy patch
# and salvaged slit stands, as plating.place_slits does), so any Hullbreaker hull can take it without hand placement:
#   markers     small mismatched marker lamps: an iron housing, a dull red lens, a hood on some, scattered over the flanks
#   scrapes     scraped bare-metal edges (zone iron_edge): short ragged runs of worn metal along the hull's long edges, laid
#               on whatever stands outermost there (a plate's edge, the skin), broken where the surface steps
#   repairs     small welded repair plates (iron, steel or pale salvage) laid crooked over the plating, a weld bead round each
# Each detail is a hull object (it tears with its piece), kept clear of the breach, RCS and boarding points and of every part,
# and dropped where anything covers it. The sheet passes only its long edges for the scrapes and the counts it wants.
import math
import os
import random
from types import MethodType
from mathutils import Vector

# sizes in world units at the Hullbreaker destroyer scale (A19 is 9.5 long)
MARKER = dict(r=(0.030, 0.046), hood=0.55, lens='slit_b', most=12, spacing=0.7)
SCRAPE = dict(w=(0.012, 0.022), t=0.006, run=(0.25, 0.75), step=0.05, jump=0.018, most=16)
REPAIR = dict(size=(0.12, 0.26), t=(0.012, 0.02), bead=0.012, bead_t=0.008, most=12, spacing=0.55,
              mats=('iron', 'steel', 'pale', 'iron', 'rust'))
CLEAR_POINTS = 0.05      # ship lengths from a breach, RCS or boarding point, as the salvaged slits keep (stack.py SLITS)


def _mat(name):
    """review materials for the zones the shared sheet kit's MATS table lacks (the bake repaints them by name)"""
    import bpy
    if bpy.data.materials.get(name) is not None or name in ('iron', 'steel', 'pale', 'rust', 'dark'):
        return
    if name.startswith('slit_'):
        import importlib.util
        sp = importlib.util.spec_from_file_location('hullbreakers_plating_fs', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'plating.py'))
        m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
        m._slit_mat(name)
        return
    m = bpy.data.materials.new(name); m.use_nodes = True; b = m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value = (.20, .19, .18, 1); b.inputs['Metallic'].default_value = .9
    b.inputs['Roughness'].default_value = .3
    m.diffuse_color = (.20, .19, .18, 1)


def install(K, plan):
    """run the pass on this sheet instance after the kit's own finish (plates, salvaged slits); plan: dict(edges=[(x0, x1,
    at(x) -> (point on the edge, outward normal))], seed=int, and optional counts markers, scrapes, repairs)"""
    base_finish = K.finish

    def finish(self):
        base_finish()
        place(self, plan)
    K.finish = MethodType(finish, K)


def _frame(n, dorsal=False):
    n = Vector(n).normalized()
    u = Vector((1, 0, 0)) - n * n.x
    if u.length < 0.2:
        u = Vector((0, 0, 1)) - n * n.z
        if dorsal:
            v = u.normalized()
            return n, v.cross(n), v
    u.normalize()
    v = n.cross(u)
    if dorsal and v.z < 0:
        # Flip both axes so the footprint and outward face winding stay the same.
        return n, -u, -v
    return n, u, v


def _box(c, n, u, v, w, h, d0, d1, shrink=0.0):
    V = []
    for (k, d) in ((0.0, d0), (shrink, d1)):
        for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            V.append(tuple(c + u * (a * (w / 2 - k)) + v * (b * (h / 2 - k)) + n * d))
    return V, [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]


def _cyl(c, n, u, v, r, d0, d1, k=10, r1=None):
    r1 = r if r1 is None else r1
    V = []
    for rr, d in ((r, d0), (r1, d1)):
        for i in range(k):
            a = 2 * math.pi * i / k
            V.append(tuple(c + (u * math.cos(a) + v * math.sin(a)) * rr + n * d))
    F = [tuple(range(k))[::-1], tuple(range(k, 2 * k))] + [(i, (i + 1) % k, k + (i + 1) % k, k + i) for i in range(k)]
    return V, F


class _Acc:
    def __init__(self):
        self.b = {}

    def add(self, m, VF):
        V, F = VF; bv, bf = self.b.setdefault(m, ([], [])); o = len(bv); bv.extend(V); bf.extend(tuple(x + o for x in q) for q in F)


def place(K, plan):
    import bpy
    for o in [o for o in bpy.data.objects if o.name.startswith('hull_fs_')]:   # finish may run twice (plating.place_slits)
        bpy.data.objects.remove(o, do_unlink=True)
    bpy.context.view_layer.update(); sc = bpy.context.scene; dg = bpy.context.evaluated_depsgraph_get()
    rng = random.Random(plan.get('seed', 2916))
    L = K.length
    pts = [Vector(p['pos']) for p in getattr(K, 'points', []) if p['kind'] in ('breach', 'rcs', 'board')]
    lo = Vector([min(v[i] for o in K.coll.objects if o.type == 'MESH' for v in [o.matrix_world @ Vector(c) for c in o.bound_box]) for i in range(3)])
    hi = Vector([max(v[i] for o in K.coll.objects if o.type == 'MESH' for v in [o.matrix_world @ Vector(c) for c in o.bound_box]) for i in range(3)])

    def hit(origin, d):
        ok, loc, nrm, _, ob, _ = sc.ray_cast(dg, origin, d, distance=50.0)
        return (loc, nrm, ob) if ok else (None, None, None)

    def open_spot(c, n, u, v, w, h):
        """the spot is the outermost surface over its whole footprint and nothing stands over it"""
        for a, b in ((0, 0), (-1, -1), (1, -1), (1, 1), (-1, 1)):
            q = c + u * (a * w / 2) + v * (b * h / 2)
            loc, nrm, ob = hit(q + n * 1.5, -n)
            if loc is None or ob is None or ob.get('role') != 'hull' or ob.get('inside') or (loc - q).dot(n) > 0.012 or (loc - q).dot(n) < -0.02:
                return False
        return True

    def clear_of_points(c, r):
        return all((c - p).length > CLEAR_POINTS * L + r for p in pts)

    def candidates(kind):
        out = []
        for i in range(240):
            x = lo.x + (hi.x - lo.x) * (0.06 + 0.88 * (i + rng.random()) / 240)
            if kind == 'side':
                s = rng.choice((1, -1)); z = lo.z + (hi.z - lo.z) * rng.uniform(0.12, 0.88)
                loc, nrm, ob = hit(Vector((x, s * (abs(hi.y) + abs(lo.y) + 2), z)), Vector((0, -s, 0)))
                want = abs(nrm.y) > 0.75 if nrm is not None else False
            else:
                y = rng.uniform(lo.y * 0.7, hi.y * 0.7)
                loc, nrm, ob = hit(Vector((x, y, hi.z + 2)), Vector((0, 0, -1)))
                want = nrm.z > 0.75 if nrm is not None else False
            if loc is None or not want or ob is None or ob.get('role') != 'hull' or ob.get('inside') or ob.name.startswith('hull_slits_'):
                continue
            out.append((loc.copy(), nrm.normalized()))
        rng.shuffle(out)
        return out

    acc = _Acc(); kept = []
    # ---- dim red markers: flanks only (a lamp on the deck would light the turrets' crews)
    n_mark = 0
    for c, n in candidates('side'):
        if n_mark >= plan.get('markers', MARKER['most']):
            break
        r = rng.uniform(*MARKER['r'])
        if any((c - k).length < MARKER['spacing'] for k in kept) or not clear_of_points(c, r * 2):
            continue
        n, u, v = _frame(n, dorsal=True)
        if not open_spot(c, n, u, v, r * 3.2, r * 3.2):
            continue
        kept.append(c)
        acc.add('iron', _cyl(c, n, u, v, r * 1.45, -0.004, r * 0.55, 10, r * 1.3))          # the squat housing
        acc.add(MARKER['lens'], _cyl(c + n * (r * 0.5), n, u, v, r * 1.05, 0.0, r * 0.45, 10, r * 0.55))   # the dull red lens
        if rng.random() < MARKER['hood']:
            # Sink the rear of the brow into the wider collar, above the lens.
            acc.add('steel', _box(c + v * (r * 1.25), n, u, v, r * 3.0, r * 0.35, r * 0.1, r * 1.45))
        n_mark += 1
    # ---- small welded repair plates, crooked over the plating (flanks and deck)
    n_rep = 0; rkept = []
    for c, n in candidates('side') + candidates('top'):
        if n_rep >= plan.get('repairs', REPAIR['most']):
            break
        w, h = rng.uniform(*REPAIR['size']), rng.uniform(*REPAIR['size']) * 0.75
        if any((c - k).length < REPAIR['spacing'] for k in rkept + kept) or not clear_of_points(c, max(w, h)):
            continue
        n, u, v = _frame(n)
        a = math.radians(rng.uniform(-14, 14)); u, v = u * math.cos(a) + v * math.sin(a), v * math.cos(a) - u * math.sin(a)
        if not open_spot(c, n, u, v, w + 0.03, h + 0.03):
            continue
        rkept.append(c)
        t = rng.uniform(*REPAIR['t'])
        acc.add(rng.choice(REPAIR['mats']), _box(c, n, u, v, w, h, -0.003, t, shrink=t * 0.35))
        bw, bt = REPAIR['bead'], REPAIR['bead_t']
        for sgn in (-1, 1):            # the weld bead round the plate: four lumpy runs at its foot
            acc.add('steel', _box(c + v * (sgn * (h / 2 + bw * 0.2)), n, u, v, w + bw * 1.4, bw, -0.002, bt, shrink=bw * 0.3))
            acc.add('steel', _box(c + u * (sgn * (w / 2 + bw * 0.2)), n, u, v, bw, h + bw * 0.4, -0.002, bt, shrink=bw * 0.3))
        n_rep += 1
    # ---- scraped edges along the sheet's long edges, on whatever is outermost there
    n_scr = 0
    edges = list(plan.get('edges', ()))
    for _ in range(200):
        if n_scr >= plan.get('scrapes', SCRAPE['most']) or not edges:
            break
        x0, x1, at = rng.choice(edges)
        ln = rng.uniform(*SCRAPE['run']); xs = rng.uniform(x0, max(x0, x1 - ln))
        run, prev = [], None
        x = xs
        while x <= xs + ln:
            p, n = at(x)
            p, n = Vector(p), Vector(n).normalized()
            loc, nrm, ob = hit(p + n * 1.0, -n)
            if loc is None or ob is None or ob.get('role') != 'hull' or ob.name.startswith('hull_fs_') or (prev is not None and abs((loc - prev).dot(n)) > SCRAPE['jump']):
                break
            run.append((loc.copy(), n)); prev = loc
            x += SCRAPE['step']
        if len(run) < 4 or not all(clear_of_points(q, 0.05) for q, _ in run):
            continue
        w = rng.uniform(*SCRAPE['w']); V, F = [], []
        for i, (q, n) in enumerate(run):
            d = Vector((1, 0, 0)); side = d.cross(n).normalized()
            ww = w * (0.55 + 0.45 * math.sin(math.pi * i / (len(run) - 1)))      # ragged: thin at both ends
            jit = side * rng.uniform(-0.25, 0.25) * w
            for o in (q - side * ww / 2 + jit - n * 0.002, q + side * ww / 2 + jit - n * 0.002,
                      q + side * ww / 2 + jit + n * SCRAPE['t'], q - side * ww / 2 + jit + n * SCRAPE['t']):
                V.append(tuple(o))
        for i in range(len(run) - 1):
            for j in range(4):
                a_, b_ = i * 4 + j, i * 4 + (j + 1) % 4
                F.append((a_, b_, b_ + 4, a_ + 4))
        F.append((3, 2, 1, 0)); o = (len(run) - 1) * 4; F.append((o, o + 1, o + 2, o + 3))
        acc.add('iron_edge', (V, F))
        n_scr += 1
    for m, (V, F) in acc.b.items():
        if V:
            _mat(m)
            K._obj('hull_fs_%s' % m, V, F, m, grp='hull')
    K.fs_report = dict(markers=n_mark, repairs=n_rep, scrapes=n_scr)
    for iid, kind, subs, ok in (('fs_markers', 'lamp', ['housing', 'hood', 'lens'], n_mark), ('fs_repairs', 'patch', ['slab', 'lift', 'weld'], n_rep),
                                ('fs_scrapes', 'rib', ['rib'], n_scr)):
        K.built[:] = [b for b in K.built if b.get('id') != iid]
        if ok:
            K.built.append(dict(id=iid, kind=kind, inv=[iid], shaped=True, detailed=True, subs=subs))
    print('[2916] FS-corsair', K.fs_report, flush=True)
