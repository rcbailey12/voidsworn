# Hullbreaker patchwork geometry, issue 875 (Ryan R289).
# A16/A17 establish the character: mixed sizes, real thickness and stacked laps.
# The issue 633 courses and the shallow craft slabs lost that character.
import math
import os
import importlib.util
from types import MethodType
from mathutils import Vector

_SLITS = None


def slit_rule():
    """the salvaged slit rule (SLITS), from its one home in the faction's paint stack (loaded by file path: another kit's
    module may already be imported under the same name)"""
    global _SLITS
    if _SLITS is None:
        p = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'stack.py')
        sp = importlib.util.spec_from_file_location('hullbreakers_stack_slits', p)
        m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m)
        _SLITS = m.SLITS
    return _SLITS


def _slab(c, n, u, v, w0, h0, w1, h1, d0, d1):
    """a bevelled block on a surface frame (n out, u along, v up): its base w0 by h0 at depth d0, its top w1 by h1 at d1"""
    V = []
    for (w, h, d) in ((w0, h0, d0), (w1, h1, d1)):
        for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            V.append(tuple(c + u * (a * w / 2) + v * (b * h / 2) + n * d))
    F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return V, F


def salvaged_slit(c, n, u, v, L, H, f, d, lit):
    """one salvaged slit (issue 2409, R472): a framed housing of four bevelled bars, a dark back wall sunk in it, a narrow lens
    set deep in the recess and a small brow plate over it. Returns {material: (verts, faces)}."""
    out = {}

    def add(k, VF):
        V, F = VF; bv, bf = out.setdefault(k, ([], [])); o = len(bv); bv.extend(V); bf.extend(tuple(x + o for x in q) for q in F)
    bev = f * .35
    for sgn in (-1, 1):       # the long bars above and below, the short bars at the ends: each bevelled (narrower on top)
        add('slit_frame', _slab(c + v * (sgn * (H + f) / 2), n, u, v, L + 2 * f, f, L + 2 * f - 2 * bev, f - bev, -.004, d))
        add('slit_frame', _slab(c + u * (sgn * (L + f) / 2), n, u, v, f, H, f - bev, H, -.004, d))
    add('dark', _slab(c, n, u, v, L, H, L, H, -.004, d * .18))                             # the recess's dark back wall
    add(lit or 'dark', _slab(c, n, u, v, L * .86, H * .42, L * .84, H * .38, d * .18, d * .34))     # the lens, deep in it
    add('slit_frame', _slab(c + v * (H / 2 + f * 1.1) + n * d, n, u, v, L + 2.6 * f, f * 1.2, L + 2.2 * f, f * .8, -.002, d * .55))
    return out


def _slit_mat(name):
    """the sheet's review material for a slit zone (the bake repaints it: slit_frame is a stack zone, slit_a to c are glows)"""
    import bpy
    if bpy.data.materials.get(name) is not None or name == 'dark':
        return
    SR = slit_rule(); m = bpy.data.materials.new(name); m.use_nodes = True; b = m.node_tree.nodes.get('Principled BSDF')
    if name in SR['tints']:
        rgb = tuple((c / 255.0) ** 2.2 for c in SR['tints'][name][0])
        b.inputs['Base Color'].default_value = (*[x * .05 for x in rgb], 1)
        b.inputs['Emission Color'].default_value = (*rgb, 1); b.inputs['Emission Strength'].default_value = SR['tints'][name][1]
        m.diffuse_color = (*rgb, 1)
    else:
        b.inputs['Base Color'].default_value = (.10, .10, .105, 1); b.inputs['Metallic'].default_value = .8
        m.diffuse_color = (.10, .10, .105, 1)


def install(K, HP):
    """Select this plater on one sheet instance, without changing the shared kit. Its finish also places the salvaged slits."""
    K._plates = MethodType(lambda self, name, rings, spec: patchwork(self, HP, name, rings, spec), K)
    base_finish = K.finish

    def finish(self):
        base_finish()
        place_slits(self)
    K.finish = MethodType(finish, K)


def place_slits(K):
    """Build the salvaged slit candidates the plater kept, once every plate, part and trophy patch stands (issue 2409): a slit
    whose face is covered by anything (a later plate's lap, a trophy patch, a part) is dropped, never built under the skin, and
    at most SLITS['most'] are kept, in the plater's own random order. Each kept slit is one group of hull objects."""
    import bpy
    SR = slit_rule(); cands = getattr(K, '_slit_cands', [])
    if not cands:
        return
    # finish may run twice (A19 calls it itself, then places its breach points, then variants.build calls it again): each
    # call takes the last call's slits away and places them again against the ship as it stands now, points included
    for o in [o for o in bpy.data.objects if o.name.startswith('hull_slits_')]:
        bpy.data.objects.remove(o, do_unlink=True)
    import random
    cands = list(cands); random.Random(2409).shuffle(cands)      # spread over the ship, not the first faces plated
    bpy.context.view_layer.update(); sc = bpy.context.scene; dg = bpy.context.evaluated_depsgraph_get()
    kept, buckets = [], {}
    for (name, top, n, u, v, L, H, f, d, lit) in cands:
        if len(kept) >= SR['most']:
            break
        if any((top - k).length < SR['spacing'] for k in kept):
            continue
        # clear of the sheet's breach, RCS and boarding points, as the running lights are (the export check wants every part
        # well off a breach anchor): SR['clear_points'] of the ship's length from the slit's nearest edge
        if any((top - Vector(p['pos'])).length < SR['clear_points'] * K.length + L / 2 + f
               for p in getattr(K, 'points', []) if p['kind'] in ('breach', 'rcs', 'board')):
            continue
        clear = True
        for a, b in ((0, 0), (-1, -1), (1, -1), (1, 1), (-1, 1), (0, 1.6), (-.5, 0), (.5, 0)):
            q = top + u * (a * (L / 2 + f)) + v * (b * (H / 2 + f)) + n * .0015
            hit = sc.ray_cast(dg, q, n, distance=3.0)
            if hit[0]:
                clear = False; break
        if not clear:
            continue
        kept.append(top)
        for k_s, (V_s, F_s) in salvaged_slit(top, n, u, v, L, H, f, d, lit).items():
            sb = buckets.setdefault(k_s, ([], [])); o_s = len(sb[0]); sb[0].extend(V_s)
            sb[1].extend(tuple(x + o_s for x in q) for q in F_s)
    for k, (V, Fc) in buckets.items():
        if V:
            _slit_mat(k)
            K._obj('hull_slits_%s' % k, V, Fc, k, grp='hull')
    K.slit_report = dict(candidates=len(cands), kept=len(kept), lit={k: len(v[0]) // 8 for k, v in buckets.items() if k in SR['tints']})
    print('[2409] salvaged slits', K.slit_report, flush=True)


def _weld_bead(va, vb, mid, nrm, t, rr, steps):
    """Continuous 3-sided rippled weld ridge along one lap edge (no hidden internal segment caps).

    Issue 1684: replaces per-segment capped 5-sided HP.rod() cylinders (120k+ hidden cap and
    sub-pixel triangles per escort) with one watertight triangular ridge bedded into the
    bevelled lap edge so normal/AO bakes keep crisp welded seams at ~1/6th the triangles.
    """
    tang = vb - va
    if tang.length < 1e-9 or rr <= 0:
        return [], []
    tang = tang.normalized()
    side = nrm.cross(tang)
    if side.length < 1e-9:
        side = tang.orthogonal()
    side = side.normalized()
    # Pull the bead inward along the bevelled lap edge so it beds cleanly into the slab's 0.42 bevel.
    edge_mid = (va + vb) * 0.5
    inward = mid - edge_mid
    inward = inward - nrm * inward.dot(nrm)
    if inward.length > 1e-9:
        inward = inward.normalized() * min(t * 0.30, inward.length * 0.28)
    else:
        inward = Vector((0, 0, 0))
    V, F = [], []
    for j_ in range(steps + 1):
        p = va.lerp(vb, .05 + .9 * j_ / steps) + inward + nrm * (t * .88 + rr * .40 * math.sin(j_ * 2.4))
        V.append(tuple(p + nrm * (rr * 1.15)))
        V.append(tuple(p + side * rr - nrm * (rr * 1.10)))
        V.append(tuple(p - side * rr - nrm * (rr * 1.10)))
    for j_ in range(steps):
        o0, o1 = j_ * 3, (j_ + 1) * 3
        for k in range(3):
            k2 = (k + 1) % 3
            F.append((o0 + k, o0 + k2, o1 + k2, o1 + k))
    F.append((0, 2, 1))
    last = steps * 3
    F.append((last, last + 1, last + 2))
    return V, F


def _quad_dist(c, q):
    """the distance from point c to the plate quad q (two triangles), issue 3825"""
    from mathutils.geometry import closest_point_on_tri
    return min((closest_point_on_tri(c, q[0], q[1], q[2]) - c).length, (closest_point_on_tri(c, q[0], q[2], q[3]) - c).length)


def patchwork(K, HP, name, rings, spec):
    """Lay mixed-size, skewed, overlapping slabs across each face, with welded laps.

    Opted into by the four issue 875 sheets. The shared sheet kit, A16 and A17
    keep their existing builders. Material weights and paint settings stay put.
    """
    import random
    from mathutils import Vector
    rnd = random.Random(spec.get('seed', 1))
    lo, hi = spec['size']; tlo, thi = spec['thick']
    lo, hi = lo * 0.6, hi * 1.6
    g = min(spec.get('gap', lo * .03), lo * .035, tlo * .25)
    mats = spec['mats']; names = list(mats); wts = [mats[k] for k in names]
    fit = spec.get('fit_keepouts', False)   # issue 3825: test each plate's footprint, not its centre plus a reach
    n = len(rings[0]); R = [[Vector(v) for v in r] for r in rings]
    cen = [sum(r, Vector()) / n for r in R]
    buckets = {k: ([], []) for k in names}
    srnd = random.Random(spec.get('seed', 1) * 7919 + 2409)
    RV, RF = [], []
    kept = 0
    stats = dict(name=name, areas=[], angles=[], welded_edges=0, stacked=0, kept=0)
    for j in spec.get('faces', range(n)):
        A = [r[j] for r in R]; B = [r[(j + 1) % n] for r in R]
        mids = [(a + b) / 2 for a, b in zip(A, B)]
        S = [0.0]
        for p0, p1 in zip(mids, mids[1:]):
            S.append(S[-1] + (p1 - p0).length)
        L = S[-1]
        W = [(b - a).length for a, b in zip(A, B)]
        if L < lo * 0.5 or max(W) < lo * 0.45:
            continue

        def at(s):
            # the ring interval and fraction at arc length s
            s = max(0.0, min(L, s))
            for i in range(len(S) - 1):
                if s <= S[i + 1] or i == len(S) - 2:
                    f = (s - S[i]) / max(S[i + 1] - S[i], 1e-9)
                    return i, max(0.0, min(1.0, f))

        def P(s, v):
            i, f = at(s)
            return A[i].lerp(A[i + 1], f).lerp(B[i].lerp(B[i + 1], f), v)

        def width(s):
            i, f = at(s)
            return W[i] + (W[i + 1] - W[i]) * f

        def normal(s):
            i, f = at(s)
            nrm = (B[i] - A[i]).cross(A[i + 1] - A[i])
            if nrm.length < 1e-9:
                nrm = (B[i + 1] - A[i + 1]).cross(A[i + 1] - A[i])
            nrm.normalize()
            if nrm.dot((A[i] + B[i + 1]) / 2 - (cen[i] + cen[i + 1]) / 2) < 0:
                nrm = -nrm
            return nrm
        # the guillotine: split the longer side of a cell at a random point until it is under its own drawn size
        cells, todo = [], [(0.0, L, 0.0, 1.0)]
        while todo:
            s0, s1, v0, v1 = todo.pop()
            ds = s1 - s0; dw = (v1 - v0) * max(width((s0 + s1) / 2), 1e-6); m = rnd.uniform(lo, hi)
            if max(ds, dw) <= m:
                cells.append((s0, s1, v0, v1)); continue
            f = rnd.uniform(0.3, 0.7)
            if min(ds, dw) < lo * 0.5 and max(ds, dw) < hi * 1.4:
                cells.append((s0, s1, v0, v1)); continue   # no slivers: a narrow cell stays one long plate
            if ds * rnd.uniform(0.8, 1.25) >= dw:
                sm = s0 + ds * f; todo += [(s0, sm, v0, v1), (sm, s1, v0, v1)]
            else:
                vm = v0 + (v1 - v0) * f; todo += [(s0, s1, v0, vm), (s0, s1, vm, v1)]
        rank = list(range(len(cells))); rnd.shuffle(rank)
        # the colours by shuffled quota from the weights, so each face carries the sheet's mix and no seed runs dark
        tot = sum(wts); quota = []
        for k_, w_k in zip(names, wts):
            quota += [k_] * int(round(len(cells) * w_k / tot))
        while len(quota) < len(cells):
            quota.append(rnd.choices(names, wts)[0])
        rnd.shuffle(quota)
        tally = dict(cells=len(cells), kept=0, keepout=0, skip=0)
        dt = (thi - tlo) / max(1, len(cells))
        for c_i, (s0, s1, v0, v1) in enumerate(cells):
            r_skip, r_turn, r_hard, r_stack, r_riv = rnd.random(), rnd.uniform(-1, 1), rnd.random(), rnd.random(), rnd.random()
            k = quota[c_i]; grow = rnd.uniform(1.0, 1.14)
            jit = [(rnd.uniform(-1, 1), rnd.uniform(-1, 1)) for _ in range(4)]
            sc, vc = (s0 + s1) / 2, (v0 + v1) / 2
            w_ = width(sc)
            if r_skip < spec.get('skip', 0.08) or w_ < 1e-6:
                tally['skip'] += 1; continue
            hs = max(0.0, (s1 - s0) / 2 * grow - g); hw = max(0.0, (v1 - v0) * w_ / 2 * grow - g)
            if hs < g or hw < g:
                continue
            pc = P(sc, vc)
            # a plate near a mount shrinks off it before it is dropped (big plates would otherwise clear wide rings round every mount)
            ang = math.radians(spec.get('turn', 12) * r_turn * (2.6 if r_hard < spec.get('hard', 0.35) else 1.0))
            ca, sa = math.cos(ang), math.sin(ang)

            def corners(hs, hw):
                # the turned, jittered plate's four corners on the face
                out = []
                for (qs, qw), (js, jw) in zip(((-hs, -hw), (hs, -hw), (hs, hw), (-hs, hw)), jit):
                    qs += js * hs * 0.18; qw += jw * hw * 0.18
                    rs_, rw_ = qs * ca - qw * sa, qs * sa + qw * ca
                    ss = min(L - g, max(g, sc + rs_)); vv = min(1.0 - g / w_, max(g / w_, vc + rw_ / w_))
                    out.append(P(ss, vv))
                return out
            for _ in range(3):
                if fit:
                    # issue 3825: the plate's own footprint against each keep-out sphere, so a plate on a face the mount
                    # never reaches (the shoulder's belly under a bomb barrel or a hoist bay) stays, and none still lies under
                    # a mount. A slab and its second layer rise off the face along its normal: a sphere in front of the face
                    # keeps that height clear too; one behind it (the mount on the far side of the skin) only the gap.
                    q = corners(hs, hw); nq = normal(sc)
                    if not any(_quad_dist(c, q) < r + g + (2 * thi if (c - pc).dot(nq) > 0 else 0.0) for c, r in K.keepouts):
                        break
                else:
                    # Bound the whole turned slab and its second layer. The old
                    # craft plater tested only the short half-width, letting a long
                    # corner reach under a locker or dish after rotation.
                    reach = 1.25 * math.hypot(hs, hw) + 2 * thi
                    if not any((pc - c).length < r + reach for c, r in K.keepouts):
                        break
                hs, hw = hs * 0.6, hw * 0.6
            else:
                tally['keepout'] += 1; continue
            if hs < g or hw < g or hs * hw < lo * lo * .15:
                tally['keepout'] += 1; continue
            bot = corners(hs, hw)
            nrm = normal(sc)
            t = tlo + rank[c_i] * dt
            riv = r_riv < spec.get('rivets_share', 0.15)
            rr = min(spec.get('rivet_r', .035), t * .3, min(hs, hw) * .1)
            (V, F), (rv, rf) = HP.plate_slab(bot, nrm, t, rivets=riv, rr=rr)
            bv, bf = buckets[k]; o = len(bv); bv.extend(V); bf.extend([tuple(x + o for x in f) for f in F])
            if riv:
                o = len(RV); RV.extend(rv); RF.extend([tuple(x + o for x in f) for f in rf])
            kept += 1; tally['kept'] += 1; tally[k] = tally.get(k, 0) + 1
            stats['areas'].append(.5 * ((bot[1] - bot[0]).cross(bot[2] - bot[0]).length
                                       + (bot[2] - bot[0]).cross(bot[3] - bot[0]).length))
            stats['angles'].append(math.degrees(ang))
            # Rippling metal along the lap joins the slab to the skin below.
            # Continuous 3-sided weld ridge (no internal end caps): real geometry
            # so the normal/occlusion bake sees the weld without sub-pixel cap waste.
            for edge in range(4):
                if rnd.random() > .55:
                    continue
                va, vb = bot[edge], bot[(edge + 1) % 4]
                edge_len = (vb - va).length
                rr = min(t * .20, edge_len * .038)
                if rr <= 0:
                    continue
                steps = max(2, min(5, int(edge_len / max(t * 4, 1e-6))))
                plate_mid = sum(bot, Vector()) / 4
                vv_, ff_ = _weld_bead(va, vb, plate_mid, nrm, t, rr, steps)
                if vv_:
                    bv_, bf_ = buckets.get('iron', buckets[k]); off_ = len(bv_)
                    bv_.extend(vv_); bf_.extend(tuple(v + off_ for v in f) for f in ff_)
                    stats['welded_edges'] += 1
            # Wave 1 scale cue (issue 2409, R472): now and then a flank plate carries a salvaged slit. Its own random stream, so
            # the plates themselves come out exactly as before.
            SR = slit_rule()
            if r_stack >= spec.get('stack', 0.45) and abs(nrm.z) < SR['flank_nz']:
                if srnd.random() < SR['share']:
                    Ls = srnd.uniform(*SR['length']); Hs = srnd.uniform(*SR['height']); fs = srnd.uniform(*SR['frame'])
                    ds = srnd.uniform(*SR['depth'])
                    if Ls + 2.6 * fs < 1.8 * hs and Hs + 4 * fs < 1.7 * hw:
                        ua = (bot[1] - bot[0]); ua = (ua - nrm * ua.dot(nrm)).normalized()
                        ta = math.radians(srnd.uniform(-SR['tilt'], SR['tilt']))
                        va = nrm.cross(ua).normalized()
                        ua, va = ua * math.cos(ta) + va * math.sin(ta), va * math.cos(ta) - ua * math.sin(ta)
                        if va.z < 0: va = -va; ua = -ua
                        top = sum(bot, Vector()) / 4 + nrm * t + ua * srnd.uniform(-.2, .2) * hs
                        tints = sorted(SR['tints'])
                        lit = None if srnd.random() < SR['dead'] else tints[srnd.randrange(len(tints))]
                        # a candidate only: K.finish places it once the whole ship stands (place_slits), if nothing covers it
                        K._slit_cands = getattr(K, '_slit_cands', []) + [(name, top, nrm, ua, va, Ls, Hs, fs, ds, lit)]
                        stats['slit_candidates'] = stats.get('slit_candidates', 0) + 1
            if r_stack < spec.get('stack', 0.45):
                stats['stacked'] += 1
                # a smaller patch bolted over part of this plate, a second thickness step
                fu, fv = rnd.uniform(0.3, 0.55), rnd.uniform(0.3, 0.6)
                cu, cv = rnd.uniform(-0.5 + fu / 2, 0.5 - fu / 2), rnd.uniform(-0.5 + fv / 2, 0.5 - fv / 2)
                q = [bot[0].lerp(bot[1], 0.5 + cu + du).lerp(bot[3].lerp(bot[2], 0.5 + cu + du), 0.5 + cv + dv) + nrm * t
                     for du, dv in ((-fu / 2, -fv / 2), (fu / 2, -fv / 2), (fu / 2, fv / 2), (-fu / 2, fv / 2))]
                (V, F), _ = HP.plate_slab(q, nrm, tlo * 0.8, rivets=False)
                k2 = quota[(c_i + 7) % len(quota)]; bv, bf = buckets[k2]; o = len(bv); bv.extend(V); bf.extend([tuple(x + o for x in f) for f in F])
    for k, (V, Fc) in buckets.items():
        if V:
            K._obj('%s_plates_%s' % (name, k), V, Fc, k, grp='hull')
    if RV:
        K._obj('%s_rivets' % name, RV, RF, 'iron', grp='hull')
    for iid in ([spec['inv']] if isinstance(spec.get('inv'), str) else spec.get('inv', [])):
        K.built.append(dict(id=name + '_plates', kind='plate', inv=[iid], shaped=True, detailed=kept > 0, subs=['slab', 'step', 'bevel', 'rivet']))
    stats['kept'] = kept
    K.patchwork_report = getattr(K, 'patchwork_report', []) + [stats]
    return kept

