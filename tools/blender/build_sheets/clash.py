# The fit check (issue 532 round 3; Ryan, Nov 11 2026, R217 and R218; RULEBOOK 5.15 and 5.16; ships.md 2c).
# Runs inside Blender on the built blockout (build.py calls run() after the build; `build.py <code> <out> fit` runs only this).
# Every part of every type gets the same tests:
#   1. CLASH    no part intersects another part; no non-mount piece of a part (barrel, bell, blade, lid) sits inside the hull.
#               Mount pieces (rings, collars, plates, saddles) may sit into the hull, never into another part.
#   2. MOUNT    every part touches the hull through a mount piece (or sits on another part where the sheet says so).
#   2b. STRUT   (issue 2460) every strut, pipe run and chain ends on metal at both ends: each end point inside a closed mesh
#               island of another piece or within 4 cm of a surface, on a hull mass (K.mass) or on a piece that reaches
#               the main hull through anything but this connector (a loose plate on a free end never carries it). MOUNT alone passed struts hanging in an open bay.
#   2c. DRESS   (RC7) every mesh island, dressing included, reaches the main hull through islands that touch (intersect or
#               within 5 cm, the MOUNT test's reach); both tolerances at most 0.5 percent of the ship's length.
#   2d. CROSS   (issue 2460 round 3) layered dressing never passes through itself: every mesh piece of a layered kind
#               (CROSS_ON: blades, fins, steps, layers...; on by default) and every K.no_cross unit must not cross the faces of
#               another; the hull plating layers (CROSS_REPORT) are counted only; kinds that wrap or pierce (CROSS_OFF) are off.
#   3. ARC      every gun, at every bearing of its data.js slot arc (core.js inArc: F 60 either side of the bow, P and S 30 to
#               150 off the bow, T all round), has a clear line at some elevation it can reach (deck and belly turrets 0 to 30
#               degrees off the mount plane, casemates -10 to +20), out to 60 percent of the ship's length. A hit inside the
#               gun's own reach means its barrels would strike that part when trained there.
#   3b. SWEEP  (R219: turret guns turn to face their target) every turret's turning pieces (housing, mantlet, breeches,
#               barrels; parented to its pivot at the ring centre) are turned through every bearing of its slot arc in
#               5 degree steps at their rest elevation and must not touch the hull, any part or any other turret's resting
#               pieces; and every pair of turrets, both turning through their arcs (10 degree steps), must never meet
#               (barrel against barrel, barrel against housing).
#   3c. SENSOR  (R240, Ryan Nov 13 2026: "guns right behind or facing satellite dishes and antennae") no gun sits behind or aims
#               through a sensor part (kinds dish, antenna, mast): the gun's whole firing volume (every bearing of its slot
#               arc, every elevation of its band, out to 60 percent of the ship's length) must miss the box of every sensor
#               piece, padded by the gun's calibre. Firing over a dish is not enough: the volume must be clear.
#   4. EXHAUST  nothing sits in an engine's (or thruster's) exhaust cone: 12 degrees half-angle, out to 2.5 bell diameters or
#               22 percent of the ship's length, whichever is longer (thrusters 20 degrees, 1.2 units).
#   5. EXIT     no launcher cell, tube mouth, dish beam, hatch, lamp, vent or slit is covered: rays out along its axis (launch
#               cells to 80 percent of the ship's length with a 4 degree spread) hit nothing.
#   6. LANE     (R221: parts must not look like they conflict) every launcher has a firing lane forward of its cells (4 degree
#               spread, to 80 percent of the ship's length) and a backblast aft of the rack (15 degree spread, 2.5 rack depths or
#               15 percent of the ship's length); no gun may sit in either, resting or turned through its slot arc, even when no
#               mesh touches.
#   Turret reach (the 560 lesson: deck dressing can pin a turret): each turret is turned from rest each way in 5 degree steps
#               until something stops it; the fit report lists the real reach and flags any under 60 degrees either way.
# Writes <out>/<code>_fit.json: every clash (check, parts, where), the arcs, cones and apertures for the fit view.
import json, math, os
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ARCS = {'F': (-60.0, 60.0), 'P': (30.0, 150.0), 'S': (-150.0, -30.0), 'T': (-180.0, 180.0), 'R': (120.0, 240.0)}
DRESS_TOL = 0.05                               # RC7: pieces this close touch (check 2c; the MOUNT test's reach)
TOL_K = 0.005                                  # both tolerances at most this fraction of the ship's length (craft)
CONNECTOR_KINDS = ('strut', 'pipe', 'chain')    # two-ended connectors whose both ends must sit on metal (check 2b)
CROSS_ON = {'layer', 'step', 'blade', 'feather', 'fin', 'vane', 'shade', 'scute', 'shingle', 'slab', 'scale', 'louvre', 'louver',
            'lappet', 'plate'}   # layered dressing kinds (check 2d): a crossing between two units fails
CROSS_REPORT = {'plates', 'panels'}   # the hull plating layers (K.finish): stacked and overlapped by design (R275, R292), so
                                      # their crossings are counted in the fit json, not failed (a fleet plating job of its own)
CROSS_OFF = {'rivet', 'fastener', 'strap', 'band', 'collar', 'stud', 'clamp', 'bolt', 'weld', 'seam', 'trim', 'corona', 'light',
             'glow', 'socket'}   # wrap, pierce or inlay by design: never tested
# names are matched by word, digits dropped, singular or plural, and inside compound words (lipstud, roofstep, bandseam)
STRUT_TOL = 0.04                               # issue 2460: a strut end must sit within this of hull metal (check 2b)
SENSOR_KINDS = ('dish', 'antenna', 'mast')     # R240: the part kinds no gun may sit behind or aim through (check 3c)


def _mesh(o, dg):
    e = o.evaluated_get(dg); me = e.to_mesh()
    mw = o.matrix_world
    V = [mw @ v.co for v in me.vertices]
    F = [tuple(p.vertices) for p in me.polygons]
    e.to_mesh_clear()
    return V, F


def run(K, out, code, length, verbose=True):
    dg = bpy.context.evaluated_depsgraph_get()
    objs = [o for o in K.coll.objects if o.type == 'MESH']
    rec = []
    allV, allF, owner = [], [], []
    for i, o in enumerate(objs):
        V, F = _mesh(o, dg)
        if not V or not F:
            continue
        lo = Vector((min(v.x for v in V), min(v.y for v in V), min(v.z for v in V)))
        hi = Vector((max(v.x for v in V), max(v.y for v in V), max(v.z for v in V)))
        r = dict(name=o.name, grp=o.get('grp', 'hull'), role=o.get('role', 'hull'), kind=o.get('part_kind', ''), V=V, F=F, lo=lo, hi=hi,
                 bvh=BVHTree.FromPolygons(V, F, epsilon=0.0))
        rec.append(r)
        o0 = len(allV); allV.extend(V)
        for f in F:
            allF.append(tuple(x + o0 for x in f)); owner.append(len(rec) - 1)
    ALL = BVHTree.FromPolygons(allV, allF, epsilon=0.0)
    allow = {frozenset((a, b)): why for a, b, why in K.allow}
    clashes = []
    seen = set()

    def add(check, a, b, where, detail, bearing=None):
        # one entry per (check, part, other part); ARC entries collect their blocked bearings into sectors
        key = (check, a, b)
        for c in clashes:
            if c['_key'] == key:
                if bearing is not None:
                    c['bearings'].append(bearing)
                c['n'] += 1
                return
        clashes.append(dict(_key=key, check=check, part=a, other=b, where=[round(c, 2) for c in where], detail=detail, n=1,
                            bearings=[bearing] if bearing is not None else []))

    # ---- 1. clash: object pairs from different groups whose meshes intersect
    n_pairs = 0
    for i in range(len(rec)):
        a = rec[i]
        for j in range(i + 1, len(rec)):
            b = rec[j]
            if a['grp'] == b['grp']:
                continue
            if a['grp'] == 'hull' and b['grp'] == 'hull':
                continue
            if any(a['lo'][k] > b['hi'][k] + 1e-4 or b['lo'][k] > a['hi'][k] + 1e-4 for k in range(3)):
                continue
            n_pairs += 1
            hull_pair = 'hull' in (a['grp'], b['grp'])
            part = b if a['grp'] == 'hull' else a
            if hull_pair and part['role'] == 'mount':
                continue
            if frozenset((a['grp'], b['grp'])) in allow:
                continue
            ov = a['bvh'].overlap(b['bvh'])
            if ov:
                p = sum((sum((a['V'][v] for v in a['F'][ov[0][0]]), Vector()) / len(a['F'][ov[0][0]]),), Vector())
                if hull_pair:
                    hob = a if part is b else b
                    add('CLASH', part['grp'], 'hull', p, '%s piece inside the hull or a hull mass (%s in %s)' % (part['role'], part['name'], hob['name']))
                else:
                    add('CLASH', a['grp'], b['grp'], p, 'parts intersect: %s and %s' % (a['name'], b['name']))

    # ---- 2. mount: every part group touches the hull with a mount piece
    groups = sorted({r['grp'] for r in rec if r['grp'] != 'hull'})
    hulls = [r for r in rec if r['grp'] == 'hull']
    for g in groups:
        mounts = [r for r in rec if r['grp'] == g and r['role'] == 'mount']
        ok = False
        for m in mounts:
            for h in hulls:
                if any(m['lo'][k] > h['hi'][k] + 0.05 or h['lo'][k] > m['hi'][k] + 0.05 for k in range(3)):
                    continue
                if m['bvh'].overlap(h['bvh']):
                    ok = True; break
                step = max(1, len(m['V']) // 400)
                for v in m['V'][::step]:
                    hit = h['bvh'].find_nearest(v)
                    if hit[0] is not None and hit[3] < 0.05:
                        ok = True; break
                if ok:
                    break
            if ok:
                break
        if not ok and not any(g in pr for pr in allow):
            c = mounts[0] if mounts else [r for r in rec if r['grp'] == g][0]
            add('MOUNT', g, 'hull', (c['lo'] + c['hi']) / 2, 'no mount piece touches the hull' if mounts else 'part has no mount piece')

    # ---- shared by 2b and 2c: mesh islands (connected face sets: one merged plates object holds hundreds of separate slabs),
    # which islands are closed (every edge on two faces), and the global face -> island map. Tolerances scale down on craft.
    tol_d = min(DRESS_TOL, TOL_K * length); tol_s = min(STRUT_TOL, TOL_K * length)
    isl = []                     # dict(r=rec index, faces, lo, hi, closed, V sample)
    gisl = []                    # global face (ALL) index -> island
    fisl = []                    # per rec: local face index -> island
    for ri, r in enumerate(rec):
        par_ = list(range(len(r['V'])))

        def fr(x):
            while par_[x] != x:
                par_[x] = par_[par_[x]]; x = par_[x]
            return x
        for f in r['F']:
            a0 = fr(f[0])
            for v in f[1:]:
                b0 = fr(v)
                if a0 != b0:
                    par_[b0] = a0
        fgroups = {}   # (Astra round 2: this once reused `groups`, the part list, and the report counted islands as parts)
        for fi, f in enumerate(r['F']):
            fgroups.setdefault(fr(f[0]), []).append(fi)
        loc = [0] * len(r['F'])
        for fs in fgroups.values():
            vs = sorted({v for fi in fs for v in r['F'][fi]})
            P_ = [r['V'][v] for v in vs]
            edges = {}
            for fi in fs:
                f = r['F'][fi]
                for k in range(len(f)):
                    e = (min(f[k], f[k - 1]), max(f[k], f[k - 1])); edges[e] = edges.get(e, 0) + 1
            n_ = len(isl)
            isl.append(dict(r=ri, faces=fs, lo=Vector([min(p[k] for p in P_) for k in range(3)]), hi=Vector([max(p[k] for p in P_) for k in range(3)]),
                            closed=all(c == 2 for c in edges.values()), S=P_[::max(1, len(P_) // 40)], bvh=None))
            for fi in fs:
                loc[fi] = n_
        fisl.append(loc); gisl.extend(loc)
        r['closed'] = all(isl[k]['closed'] for k in set(loc))

    def isl_bvh(k):
        if isl[k]['bvh'] is None:
            r = rec[isl[k]['r']]
            isl[k]['bvh'] = BVHTree.FromPolygons(r['V'], [r['F'][fi] for fi in isl[k]['faces']], epsilon=0.0)
        return isl[k]['bvh']

    def inside(bvh, q):
        """q inside a closed mesh: an odd number of crossings on at least two of three rays"""
        votes = 0
        for d in (Vector((0.31, 0.17, 1.0)), Vector((1.0, -0.23, 0.11)), Vector((-0.13, 1.0, -0.29))):
            d.normalize(); o = q.copy(); n = 0
            for _ in range(256):
                loc_, nrm, idx, dist = bvh.ray_cast(o, d)
                if loc_ is None:
                    break
                n += 1; o = loc_ + d * 1e-4
            votes += n % 2
        return votes >= 2

    # ---- 2b. two-ended connectors (issue 2460, Ryan's Nov 30 playtest: "support beams touching nothing"). MOUNT passes a
    # strut fixed at one end and hanging in an open bay at the other. Every strut, pipe run and chain (any faction: K.strut,
    # K.pipe, K.chain) must end on metal at both ends: the end point lies inside a closed mesh island of another piece, or the
    # end region (the point and the connector's own end ring or lug) comes within tol_s of another piece's surface (open
    # meshes, such as merged plates, count by distance only).
    # Astra (round 3): an end counts only on a piece that reaches the main hull through anything but this connector, so a loose
    # plate hung on a free strut end does not carry it (checked after the touch graph below)
    struts, pend = [], []
    conn_ids = {f['id'] for f in K.features if f.get('kind') in CONNECTOR_KINDS}
    for f in K.features:
        if f.get('kind') not in CONNECTOR_KINDS or f.get('end') is None:
            continue
        own = [v for r in rec if r['grp'] == f['id'] for v in r['V']]
        for tag, q in (('start', f['pos']), ('end', f['end'])):
            q = Vector(q); cand = {}
            # the end region: the connector's own vertices nearest this end (a pipe's end ring, a strut's end lug), plus the
            # end point itself; any of them on or within tol_s of another piece's surface counts
            dm = min(((v - q).length for v in own), default=0.0)
            region = [q] + [v for v in own if (v - q).length <= dm + 0.03]
            for p_ in region:
                for hit in ALL.find_nearest_range(p_, tol_s):
                    rr = rec[owner[hit[2]]]
                    k_ = gisl[hit[2]]
                    if rr['grp'] != f['id'] and hit[3] < cand.get(k_, 9e9):
                        cand[k_] = hit[3]
            for k, it in enumerate(isl):
                rr = rec[it['r']]
                if k in cand or not it['closed'] or rr['grp'] == f['id'] or any(q[c] < it['lo'][c] or q[c] > it['hi'][c] for c in range(3)):
                    continue
                if inside(isl_bvh(k), q):
                    cand[k] = 0.0
            pend.append((f, tag, q, cand))

    # ---- 2c. dressing (RC7, issue 2460 round 2: "every piece of every ship sits on something"). Dressing (plates, blades,
    # frames, pipes, tanks, lights laid as hull) counts as hull above, so nothing tested that it touches anything. Every mesh
    # island (a connected face set, so each slab of a merged plates object is its own piece) joins a touch graph: islands
    # whose faces intersect, or with a vertex within tol_d of the other's surface. Every island must reach the main hull
    # island through it. A part's island that touches nothing but lies wholly inside a closed island of the same part (a gland
    # sealed in its throat) belongs to it; an island in an open or concave housing does not.
    # 2d's layered kinds, read from what the kit names each piece. On by default, so a new ship is covered without a sheet asking.
    # A kit part's pieces keep their own names through batching (K.xunits: each face's component), so a lappet or a blade inside
    # a merged part object is still its own unit; a merged hull object without them counts each mesh piece as a unit. K.no_cross
    # ties pieces into one unit by hand (a blade and its own step); K.cross_ok opts a piece out.
    import re as _re

    def word_kind(w):
        """the layered kind one word of a piece's name names: 'off', 'report:<kind>', a CROSS_ON kind, or None"""
        w = _re.sub(r'\d+', '', w.lower())
        if not w:
            return None
        if w in CROSS_REPORT:
            return 'report:' + w
        stems = [w, w[:-1] if w.endswith('s') else w, w[:-2] if w.endswith('es') else w]
        for st in stems:
            if st in CROSS_OFF:
                return 'off'
        for st in stems:
            if st in CROSS_ON:
                return st
        for k_ in sorted(CROSS_OFF, key=len, reverse=True):
            if len(k_) >= 4 and any(st.endswith(k_) or st.startswith(k_) for st in stems):
                return 'off'
        for k_ in sorted(CROSS_ON, key=len, reverse=True):
            if len(k_) >= 4 and any(st.endswith(k_) or st.startswith(k_) for st in stems):
                return k_
        return None

    def paint_words(ms):
        """a piece's own paint (its material, and the words of a compound one: the silver of gw_silver): only these are dropped
        from its name, so a piece named shade2 painted mauve is still a shade (sol round 3)"""
        out = set()
        for m_ in ms:
            m_ = (m_ or '').lower()
            if m_:
                out.add(m_); out |= {w for w in m_.split('_') if len(w) >= 4}
        return out

    def words(name, paint):
        """a name's words without its own paint words. A paint word that also names a kind (shade2) is dropped only after an
        earlier kind word (breech1_plate_shade2 is a plate painted shade2; a piece named shade2 is a shade)"""
        out, kinded = [], False
        for w in _re.split(r'[_\s]+', name):
            if not w:
                continue
            k_ = word_kind(w)
            if w.lower() in paint and (k_ is None or kinded):
                continue
            kinded = kinded or bool(k_ and k_ != 'off')
            out.append(w)
        return out

    def name_kind(name, paint=()):
        ks = [word_kind(w) for w in words(name, paint)]
        if 'off' in ks:
            return None
        rep = [k_ for k_ in ks if k_ and k_.startswith('report:')]
        if rep:
            return rep[0][7:]
        on = [k_ for k_ in ks if k_]
        return on[0] if on else None

    def host_of(name, paint=()):
        """the piece a piece is laid on: a piece names its host first (blade3_step is laid on blade3, plate_00_layer1 on plate_00,
        layer0_plate on layer0), so the name is cut before its second layered-kind word. The kind stays in it, so blade3 and fin3
        are two pieces, and so are lappet0 and lappet2. Anything else is tied by hand: K.tie(object, host) or c['tie'] = host"""
        out, seen = [], 0
        for w in words(name, paint):
            k_ = word_kind(w)
            if k_ and k_ != 'off':
                seen += 1
                if seen > 1:
                    break
            out.append(w)
        return '_'.join(out) or name

    # The units, resolved once, up front, into explicit island records, failing closed (sol rounds 5 to 7).
    # A. The authored piece list comes from every mesh object in the collection, faceless ones included, before any geometry
    #    is dropped: each kit piece (K.xunits) is (object, piece index, paint), every other object is itself, a grown item
    #    is one piece. pid_str() is the one id used in receipts, error rows and CROSS lines.
    # B. Every authored declaration (a hand tie, a K.seat piece, a K.no_cross group) is checked against that full list: count
    #    the exact matches first, then require exactly one, with mesh at both ends; anything else is a CROSS error row and
    #    grants nothing. Ties that run in a circle are errors too.
    # C. An inferred tie (blade3_step on blade3, layer0_plate_violet on layer0_violet: the name without its own paint) needs
    #    exactly one candidate and never crosses a K.no_cross unit boundary; only a hand tie can.
    # D. A face's unit is (piece, mesh island). A tie is the record (laid piece, host piece, host island): the host island
    #    the laid piece's islands cross most, else the nearest. A laid piece may cross only its host island and, up the
    #    chain, its host's. A mount piece may cross its part's seat island (the one hull island nearest the placement point,
    #    K.seats) and the island of each K.seat that names it. The CROSS test reads only these records.
    xun = getattr(K, 'xunits', {})
    pieces = {}          # pid -> dict(grp, name, norm, tie, whole, mount, cand, paint, isl)
    xgroup = {}          # pid -> (set, unit) of a K.no_cross group
    fkind, fpid = [], []
    rindex = {r['name']: ri for ri, r in enumerate(rec)}

    def norm(name, paint):
        return '_'.join(words(name, paint)) or name

    def obj_paint(o):
        return paint_words(m_.name for m_ in o.data.materials if m_) if o is not None and o.type == 'MESH' else set()

    def pid_str(pid):
        if pid[0] == 'kit':
            return '%s/%d:%s[%s]' % (pid[1], pid[2], pieces[pid]['name'], pid[3])
        if pid[0] == 'item':
            return '%s/%s' % (pid[1], pid[2])
        return pid[1]

    def obj_piece(o, grp, p_, kind_ok):
        pid = ('obj', o.name)
        if pid not in pieces:
            pieces[pid] = dict(grp=grp, name=o.name, norm=norm(o.name, p_), tie=o.get('xtie'), whole=False, mount=False,
                               cand=kind_ok, paint=p_, isl=set())
        return pid

    kitpids = {}         # object name -> its kit piece ids, by index
    for o in K.coll.objects:
        if o.type != 'MESH':
            continue
        grp = o.get('grp', 'hull'); p_ = obj_paint(o)
        mount = o.get('role') == 'mount' and grp != 'hull'
        xu = xun.get(o.name)
        if o.get('nocross'):
            pid = obj_piece(o, grp, p_, True)
            xgroup[pid] = (str(o['nocross']), str(o.get('nocross_unit')))
            continue
        if xu is not None and not o.get('cross_ok'):
            names = xu[1]
            given = xu[2] if len(xu) > 2 else [''] * len(names)
            pm = xu[3] if len(xu) > 3 else [None] * len(names)
            ks = []
            for j, (g_, n, m_) in enumerate(zip(given, names, pm)):
                if g_ and g_[0] != '@':   # a grown row's item is one piece, whatever its islands
                    pid = ('item', grp, g_)
                    pieces.setdefault(pid, dict(grp=grp, name=g_, norm=None, tie=None, whole=True, mount=False, cand=False,
                                                paint=set(), isl=set()))
                else:
                    pid = ('kit', o.name, j, m_ or '')
                    pw = paint_words([m_])
                    pieces[pid] = dict(grp=grp, name=n, norm=norm(n, pw), tie=g_[1:] if g_ else None, whole=False,
                                       mount=mount, cand=g_ is not None, paint=pw, isl=set(), kind=None if g_ is None else name_kind(n, pw))
                ks.append(pid)
            kitpids[o.name] = ks
            continue
        kind_ok = grp == 'hull' and not o.name.startswith('in_') and not o.get('cross_ok') and name_kind(o.name, p_) is not None
        obj_piece(o, grp, p_, kind_ok)

    for ri, r in enumerate(rec):
        o = bpy.data.objects.get(r['name'])
        if o is None or o.get('cross_ok'):
            fkind.append(None); fpid.append(None); continue
        if o.get('nocross'):
            pid = ('obj', r['name']); pieces[pid]['isl'] |= set(fisl[ri])
            fkind.append('set:' + o['nocross']); fpid.append(pid); continue
        xu = xun.get(r['name'])
        if xu is not None and r['name'] in kitpids and len(xu[0]) == len(r['F']):
            ks = kitpids[r['name']]
            for fi, i in enumerate(xu[0]):
                pieces[ks[i]]['isl'].add(fisl[ri][fi])
            pm_ = xu[3] if len(xu) > 3 else [None] * len(ks)
            kc = [pieces[q].get('kind') if q[0] == 'kit' else name_kind(xu[1][i], paint_words([pm_[i]])) for i, q in enumerate(ks)]
            fkind.append([kc[i] for i in xu[0]]); fpid.append([ks[i] for i in xu[0]]); continue
        if r['grp'] != 'hull' or r['name'].startswith('in_'):
            fkind.append(None); fpid.append(None); continue
        p_ = obj_paint(o)
        k_ = name_kind(r['name'], p_)
        fkind.append(k_)
        if k_ is None:
            fpid.append(None); continue
        pid = obj_piece(o, 'hull', p_, True)
        pieces[pid]['isl'] |= set(fisl[ri])
        fpid.append(pid)

    def fk(ri, f):
        v = fkind[ri]
        return v[f] if isinstance(v, list) else v

    def fu(ri, f):
        v = fpid[ri]
        pid = v[f] if isinstance(v, list) else v
        return (pid, -1 if pieces[pid]['whole'] else fisl[ri][f])

    bypart = {}
    for pid, pc in pieces.items():
        if pid[0] != 'item':
            bypart.setdefault(pc['grp'], []).append(pid)

    def overlap_count(ia, ib):
        if isl[ia]['r'] == isl[ib]['r'] and ia == ib:
            return 0
        lo = Vector([max(isl[ia]['lo'][k], isl[ib]['lo'][k]) for k in range(3)]); hi = Vector([min(isl[ia]['hi'][k], isl[ib]['hi'][k]) for k in range(3)])
        if any(lo[k] > hi[k] + 1e-6 for k in range(3)):
            return 0
        return len(isl_bvh(ia).overlap(isl_bvh(ib)))

    def nearest(ia, ib):
        b = isl_bvh(ib)
        return min((h[3] for h in (b.find_nearest(p) for p in isl[ia]['S']) if h[0] is not None), default=1e9)

    def bad_decl(pid, what, why, at=None):
        add('CROSS', pid_str(pid) if isinstance(pid, tuple) else pid, what, at if at is not None else Vector(), 'invalid ' + why)

    def one_exact(cands, name):
        """B: count every exact match first (faceless ones too), then require exactly one, with mesh"""
        hit = [q for q in cands if pieces[q]['name'] == name]
        if len(hit) != 1:
            return None, '%s piece named %s' % ('no' if not hit else 'more than one', name)
        if not pieces[hit[0]]['isl']:
            return None, 'the piece named %s has no mesh' % name
        return hit[0], None

    # a K.no_cross member with no faces is a declaration that grants nothing: an error, never a silent drop
    for pid in sorted(xgroup, key=pid_str):
        if pieces[pid]['name'] not in rindex:   # rec holds every object with faces, a K.cross_ok one included
            bad_decl(pid, 'no_cross ' + xgroup[pid][0], 'no_cross: the member has no mesh')

    # 1. each laid piece's host piece
    tie_host = {}        # laid pid -> (host pid, how)
    for pid, pc in pieces.items():
        if pid[0] == 'item':
            continue
        if pc['tie']:
            q, err = one_exact(bypart.get(pc['grp'], ()), pc['tie'])   # the laid piece counts too: ambiguity first
            if err is None and q == pid:
                q, err = None, 'the piece names itself'
            if err is None and not pc['isl']:
                err = 'the laid piece has no mesh'
            if err:
                bad_decl(pid, 'tie ' + pc['tie'], 'tie: ' + err); continue
            tie_host[pid] = (q, 'hand')
            continue
        if not pc['cand'] or not pc['isl']:
            continue
        key = host_of(pc['name'], pc['paint'])
        if key == pc['norm']:
            continue
        hosts = [x for x in bypart.get(pc['grp'], ()) if x != pid and pieces[x]['cand'] and pieces[x]['norm'] == key]
        # C: an inferred tie needs exactly one candidate with mesh and never crosses a K.no_cross unit boundary
        if len(hosts) != 1 or not pieces[hosts[0]]['isl']:
            continue
        if (pid in xgroup or hosts[0] in xgroup) and xgroup.get(pid) != xgroup.get(hosts[0]):
            continue
        tie_host[pid] = (hosts[0], 'name')

    # 2. no cycles: every tie on a circle is an error and grants nothing
    on_cycle = set()
    for pid in tie_host:
        path, q = [], pid
        while q in tie_host and q not in path:
            path.append(q); q = tie_host[q][0]
        if q in path:
            on_cycle |= set(path[path.index(q):])
    for pid in sorted(on_cycle, key=pid_str):
        bad_decl(pid, 'tie ' + str(pieces[pid]['tie'] or pieces[tie_host[pid][0]]['name']), 'tie: its ties run in a circle back to it')
    for pid in on_cycle:
        del tie_host[pid]

    # 3. the host island: the one the laid piece's islands cross most, else the nearest
    tie_rec = {}         # laid pid -> (host pid, host island, how)
    ties_out = []
    for pid, (q, how) in sorted(tie_host.items(), key=lambda t: pid_str(t[0])):
        pc = pieces[pid]
        best = max((sum(overlap_count(li, hi) for li in pc['isl']), hi) for hi in pieces[q]['isl'])
        if best[0] == 0:
            best = min((min(nearest(li, hi) for li in pc['isl']), hi) for hi in pieces[q]['isl'])
        hi = best[1]
        tie_rec[pid] = (q, hi, how)
        hr = isl[hi]['r']
        ties_out.append(dict(laid=pc['name'], laid_id=pid_str(pid), host=pieces[q]['name'], host_id=pid_str(q),
                             host_object=rec[hr]['name'], host_island=sorted(set(fisl[hr])).index(hi), how=how))

    allow_isl = {}       # pid -> host islands it may cross (its host's, and up the chain; no cycles remain)
    for pid in tie_rec:
        s_, q = set(), pid
        while q in tie_rec:
            h, hi, _ = tie_rec[q]; s_.add(hi); q = h
        allow_isl[pid] = s_

    # seats: the part's own seat island for every mount piece, and each K.seat's island for the one piece its name resolves to
    hull_bvh = [(ri, r['bvh']) for ri, r in enumerate(rec) if r['grp'] == 'hull' and not r['name'].startswith('in_')]
    seat_isl = {}
    placed = getattr(K, 'seats', {})
    for fid_ in sorted(set(getattr(K, 'extra_seats', {})) - set(placed)):
        for ent in K.extra_seats[fid_]:
            bad_decl(fid_, 'seat on ' + ent[0], 'seat: part %s is not placed' % fid_)
    for fid_, q in placed.items():
        q = Vector(q)
        mounts_ = [pid for pid in bypart.get(fid_, ()) if pieces[pid]['mount']]
        hits = [(h[3], ri, h[2]) for ri, b in hull_bvh for h in [b.find_nearest(q)] if h[0] is not None]
        if hits:
            d_, ri0, fi0 = min(hits)
            for pid in mounts_:
                seat_isl[pid] = {fisl[ri0][fi0]}
        for ent in getattr(K, 'extra_seats', {}).get(fid_, ()):
            nm_, why_, covers = ent if len(ent) > 2 else (ent[0], ent[1], ())
            rj = rindex.get(nm_)
            h = rec[rj]['bvh'].find_nearest(q) if rj is not None else (None,)
            if h[0] is None:
                bad_decl(fid_, 'seat ' + nm_, 'seat: no hull object %s with mesh' % nm_, q); continue
            for c_ in covers:
                pid, err = one_exact(mounts_, c_)
                if err:
                    bad_decl(fid_, 'seat %s on %s' % (c_, nm_), 'seat: ' + err, q); continue
                seat_isl.setdefault(pid, set()).add(fisl[rj][h[2]])

    def ulabel(u):
        """a piece's full id, and which slab when it has several (the island's place in its object)"""
        pc = pieces[u[0]]
        if u[1] < 0 or len(pc['isl']) < 2:
            return pid_str(u[0])
        r_ = isl[u[1]]['r']
        return '%s#%d' % (pid_str(u[0]), sorted(set(fisl[r_])).index(u[1]))
    xpairs = {}   # (unit a, unit b) -> [face pairs, (object, face), kind a, kind b, object a, object b, unit of a, unit of b]

    def note_cross(ri, rj, ov):
        if fkind[ri] is None or fkind[rj] is None:
            return
        for fa, fb in ov:
            ka, kb = fk(ri, fa), fk(rj, fb)
            if not (ka and kb):
                continue
            ua, ub = fu(ri, fa), fu(rj, fb)
            if ua == ub or (ua[0] in xgroup and xgroup[ua[0]] == xgroup.get(ub[0])):
                continue
            ia, ib = fisl[ri][fa], fisl[rj][fb]
            if ib in allow_isl.get(ua[0], ()) or ia in allow_isl.get(ub[0], ()):
                continue
            if (rec[rj]['grp'] == 'hull' and ib in seat_isl.get(ua[0], ())) or (rec[ri]['grp'] == 'hull' and ia in seat_isl.get(ub[0], ())):
                continue
            key = tuple(sorted((ua, ub)))
            e = xpairs.get(key)
            if e is None:
                xpairs[key] = [1, (ri, fa), ka, kb, rec[ri]['name'], rec[rj]['name'], ua, ub]
            else:
                e[0] += 1
    par = list(range(len(isl)))

    def root(i):
        while par[i] != i:
            par[i] = par[par[i]]; i = par[i]
        return i

    edges = []

    def join(a, b):
        edges.append((a, b))
        a, b = root(a), root(b)
        if a != b:
            par[a] = b
    for ri, r in enumerate(rec):
        ov = r['bvh'].overlap(r['bvh'])
        for fa, fb in ov:
            join(fisl[ri][fa], fisl[ri][fb])
        note_cross(ri, ri, ov)
    order = sorted(range(len(rec)), key=lambda i: rec[i]['lo'].x)
    for ii, i in enumerate(order):
        a = rec[i]
        for j in order[ii + 1:]:
            b = rec[j]
            if b['lo'].x > a['hi'].x + tol_d:
                break
            if any(a['lo'][k] > b['hi'][k] + tol_d or b['lo'][k] > a['hi'][k] + tol_d for k in range(3)):
                continue
            ov = a['bvh'].overlap(b['bvh'])
            for fa, fb in ov:
                join(fisl[i][fa], fisl[j][fb])
            note_cross(i, j, ov)
    for k, it in enumerate(isl):
        for v in it['S']:
            for hit in ALL.find_nearest_range(v, tol_d):
                join(k, gisl[hit[2]])
    hull_isl = [k for k, it in enumerate(isl) if rec[it['r']]['grp'] == 'hull']
    bvol = lambda it: (it['hi'] - it['lo']).x * (it['hi'] - it['lo']).y * (it['hi'] - it['lo']).z
    main = max(hull_isl, key=lambda k: bvol(isl[k]), default=None)
    dress = []
    if main is not None:
        # sealed pieces: a floating cluster of one part's islands wholly inside a closed island of that part that reaches the hull
        clusters = {}
        for k in range(len(isl)):
            if root(k) != root(main):
                clusters.setdefault(root(k), []).append(k)
        for c, ks in list(clusters.items()):
            grps = {rec[isl[k]['r']]['grp'] for k in ks}
            if len(grps) != 1 or 'hull' in grps:
                continue
            g_ = grps.pop()
            pts = [v for k in ks for v in isl[k]['S']]
            for h, it in enumerate(isl):
                if rec[it['r']]['grp'] != g_ or not it['closed'] or root(h) != root(main):
                    continue
                if all(it['lo'][q] <= p[q] <= it['hi'][q] for p in pts for q in range(3)) and all(inside(isl_bvh(h), p) for p in pts):
                    join(c, h); del clusters[c]; break
        byobj = {}
        for c, ks in clusters.items():
            for k in ks:
                byobj.setdefault(isl[k]['r'], []).append(k)
        mroot = root(main)
        for ri, ks in sorted(byobj.items(), key=lambda kv: rec[kv[0]]['name']):
            r = rec[ri]
            lo = Vector([min(isl[k]['lo'][q] for k in ks) for q in range(3)]); hi = Vector([max(isl[k]['hi'][q] for k in ks) for q in range(3)])
            gap = None   # how far the floating pieces are from anything that reaches the hull
            for k in ks:
                for v in isl[k]['S']:
                    for hit in ALL.find_nearest_range(v, 0.6):
                        if root(gisl[hit[2]]) == mroot and (gap is None or hit[3] < gap[0]):
                            gap = (hit[3], rec[owner[hit[2]]]['name'])
            dress.append(dict(object=r['name'], islands=len(ks), lo=list(lo), hi=list(hi), gap=gap and round(gap[0], 3), near=gap and gap[1]))
            add('DRESS', r['grp'] if r['grp'] != 'hull' else r['name'], 'hull', (lo + hi) / 2,
                'floats: %d piece%s of %s touch nothing that reaches the hull (%s)' % (len(ks), '' if len(ks) == 1 else 's', r['name'],
                                                                                     'nearest %s, %.3f away' % (gap[1], gap[0]) if gap else 'nothing within 0.6'))

    # ---- 2b (continued): each connector end against the structure without connectors
    spar = list(range(len(isl)))

    def sroot(i):
        while spar[i] != i:
            spar[i] = spar[spar[i]]; i = spar[i]
        return i
    is_conn = [rec[it['r']]['grp'] in conn_ids for it in isl]
    for a_, b_ in edges:
        if not (is_conn[a_] or is_conn[b_]):
            ra_, rb_ = sroot(a_), sroot(b_)
            if ra_ != rb_:
                spar[ra_] = rb_
    smain = sroot(main) if main is not None else None
    # connectors may be the structure (E12's struts carry its open arc): an end passes on a piece that reaches the hull through
    # anything but the connector under test. Meta graph: structure components and connectors, linked where they touch.
    cgrp = [rec[it['r']]['grp'] if is_conn[k] else None for k, it in enumerate(isl)]
    meta = {}
    for a_, b_ in edges:
        na = ('c', cgrp[a_]) if is_conn[a_] else ('s', sroot(a_))
        nb = ('c', cgrp[b_]) if is_conn[b_] else ('s', sroot(b_))
        if na != nb:
            meta.setdefault(na, set()).add(nb); meta.setdefault(nb, set()).add(na)

    memo = {}

    def reaches(k, fid):
        start = ('c', cgrp[k]) if is_conn[k] else ('s', sroot(k))
        if start == ('c', fid) or smain is None:
            return False
        if (start, fid) in memo:
            return memo[(start, fid)]
        memo[(start, fid)] = r_ = walk(start, fid)
        return r_

    def walk(start, fid):
        seen, todo = {start}, [start]
        while todo:
            nd = todo.pop()
            if nd == ('s', smain):
                return True
            for nx in meta.get(nd, ()):
                if nx not in seen and nx != ('c', fid):
                    seen.add(nx); todo.append(nx)
        return False
    # a hull mass the sheet declared (K.mass: E12's arcs) is structure in its own right: its struts are its supports, and DRESS
    # still holds it to the hull through them; a loose plate is not a mass, so it never carries a free end
    massobj = {m_['obj'] for m_ in getattr(K, 'masses', [])}
    byf = {}
    for f, tag, q, cand in pend:
        on = sorted((d, k) for k, d in cand.items() if rec[isl[k]['r']]['name'] in massobj or reaches(k, f['id']))
        ok = bool(on)
        gap = None
        if not ok:
            # the gap to the nearest piece that reaches the hull (the connector's own mesh and loose pieces do not count)
            near = [h for h in ALL.find_nearest_range(q, 3.0) if rec[owner[h[2]]]['grp'] != f['id'] and reaches(gisl[h[2]], f['id'])]
            near = min(near, key=lambda h: h[3], default=None)
            gap = None if near is None else (near[3], rec[owner[near[2]]]['name'], tuple(round(c, 2) for c in near[0]))
        byf.setdefault(f['id'], (f, []))[1].append(dict(end=tag, at=[round(c, 3) for c in q], gap=round(on[0][0], 3) if ok else (gap and round(gap[0], 3)),
                                                     on=rec[isl[on[0][1]]['r']]['name'] if ok else None, ok=ok))
        if not ok:
            add('STRUT', f['id'], 'hull', q, '%s %s touches nothing that reaches the hull: nearest %s' % (
                f['kind'], tag, 'none' if gap is None else '%s, %.2f away at (%.2f, %.2f, %.2f)' % ((gap[1], gap[0]) + gap[2])))
    struts = [dict(id=k, kind=f['kind'], ends=e) for k, (f, e) in byf.items()]

    # ---- 2d. layered dressing (issue 2460 round 3, the root cause map: E11's overlapping stern blades touched, so DRESS passed
    # them, but they crossed). Layered dressing (CROSS_ON: blades, fins, steps, layers...) and every K.no_cross set is tested
    # by unit (see 2c: one per kit piece through batching, or per mesh piece); two units' faces must not cross. A crossing with the hull plating layers (CROSS_REPORT) is counted in
    # the fit json, not failed. Pieces that wrap or pierce by design (CROSS_OFF) and the interiors are off.
    crosses = []
    kinds = {}
    for ri in range(len(rec)):
        if fkind[ri] is None:
            continue
        per = {}
        for f in range(len(rec[ri]['F'])):
            k_ = fk(ri, f)
            if k_:
                per.setdefault(k_, set()).add(fu(ri, f))
        for k_, us in per.items():
            e = kinds.setdefault(k_, dict(objects=0, pieces=0, crossings=0, reported=0))
            e['objects'] += 1; e['pieces'] += len(us)
    for key, (n_, (ri, fa), ka, kb, na, nb, ua, ub) in sorted(xpairs.items()):
        p = sum((rec[ri]['V'][v] for v in rec[ri]['F'][fa]), Vector()) / len(rec[ri]['F'][fa])
        fail = ka not in CROSS_REPORT and kb not in CROSS_REPORT
        for k_ in {ka, kb}:
            kinds[k_]['crossings' if fail else 'reported'] += 1
        crosses.append(dict(kind=ka, other=kb, a=na, b=nb, units=[ulabel(ua), ulabel(ub)], faces=n_, at=[round(c, 3) for c in p], fails=fail))
        if fail:
            add('CROSS', '%s (%s)' % (na, ulabel(ua)), '%s (%s)' % (nb, ulabel(ub)), p,
                'layered %s and %s cross (%d face pairs)' % (ka, kb, n_))

    def cast(o, d, L, own):
        """first hit along a ray that is not the part itself: (distance, group, object name) or None"""
        o = Vector(o); d = Vector(d).normalized(); t0 = 0.0
        for _ in range(64):
            loc, nrm, idx, dist = ALL.ray_cast(o + d * t0, d, L - t0)
            if loc is None:
                return None
            r = rec[owner[idx]]
            if r['grp'] != own:
                return (t0 + dist, r['grp'], r['name'], loc)
            t0 += dist + 1e-4
            if t0 >= L:
                return None
        return None

    # ---- 3. arcs
    arcs = []
    env = 0.6 * length
    n_rays = 0
    for f in K.fitdata:
        if f['kind'] != 'gun':
            continue
        lo_, hi_ = ARCS.get(f['slot'] or 'T', (-180, 180))
        up = Vector(f['up']); piv = Vector(f['pivot'])
        bearings = []
        b = lo_
        while b <= hi_ + 1e-6:
            br = math.radians(b); hz = Vector((math.cos(br), math.sin(br), 0))
            clear_el = None; first = None
            for e in f['band']:
                er = math.radians(e)
                if f['mount'] in ('casemate', 'spinal'):
                    d = hz * math.cos(er) + Vector((0, 0, 1)) * math.sin(er)
                else:
                    d = hz * math.cos(er) + up * math.sin(er)
                n_rays += 1
                h = cast(piv, d, env, f['id'])
                if os.environ.get('CLASH_DEBUG') == '%s:%d' % (f['id'], b):
                    print('DEBUG', f['id'], b, e, h and (round(h[0], 2), h[2], tuple(round(c, 2) for c in h[3])))
                if h is None:
                    clear_el = e; break
                if first is None:
                    first = h
            bearings.append([round(b, 1), clear_el])
            if clear_el is None:
                what = 'barrels would strike %s' % first[1] if first[0] < f['reach'] else 'fire blocked by %s' % first[1]
                add('ARC', f['id'], first[1], first[3], '%s (slot %s): %s' % (what, f['slot'] or 'T', first[2]), bearing=b)
            b += 5.0
        arcs.append(dict(id=f['id'], pivot=list(piv), up=list(up), slot=f['slot'], mount=f['mount'], reach=f['reach'], bearings=bearings))

    # ---- 3c. sensor clearance (R240): the ARC test passes a gun that can fire OVER a dish; this one does not. Every gun's
    # firing volume (every bearing of its slot arc, every elevation of its band, out to 60 percent of the ship's length) is
    # measured against the box of every piece of every sensor part (dish, antenna, mast), padded by the gun's calibre; any
    # box point inside it is a SENSOR clash: the gun sits behind that sensor or aims through it.
    sens = [r for r in rec if r['kind'] in SENSOR_KINDS]
    n_sensor = 0
    for f in K.fitdata:
        if f['kind'] != 'gun' or not sens:
            continue
        lo_, hi_ = ARCS.get(f['slot'] or 'T', (-180, 180))
        piv = Vector(f['pivot'])
        up = Vector((0, 0, 1)) if f['mount'] in ('casemate', 'spinal') else Vector(f['up']).normalized()
        e_lo, e_hi = min(f['band']), max(f['band'])
        pad = f.get('cal', 0.1)
        for r in sens:
            if r['grp'] == f['id']:
                continue
            got = {}
            for i_ in range(5):
                for j_ in range(5):
                    for k_ in range(5):
                        p = Vector((r['lo'].x - pad + (r['hi'].x - r['lo'].x + 2 * pad) * i_ / 4,
                                    r['lo'].y - pad + (r['hi'].y - r['lo'].y + 2 * pad) * j_ / 4,
                                    r['lo'].z - pad + (r['hi'].z - r['lo'].z + 2 * pad) * k_ / 4))
                        rel = p - piv
                        h = rel - up * rel.dot(up)
                        if rel.length > env or h.length < 1e-6:
                            continue
                        b_ = math.degrees(math.atan2(h.y, h.x))
                        if (b_ - lo_) % 360.0 > (hi_ - lo_) + 1e-6:
                            continue
                        el = math.degrees(math.atan2(rel.dot(up), h.length))
                        if e_lo <= el <= e_hi:
                            bb = int(round(b_ / 5.0)) * 5
                            if bb not in got or rel.length < got[bb][0]:
                                got[bb] = (rel.length, p)
            n_sensor += 1
            if got:
                near = min(got.values(), key=lambda t: t[0])
                for bb in sorted(got):
                    add('SENSOR', f['id'], r['grp'], near[1], 'gun (slot %s) behind or aiming through sensor %s (%s), %.1f away' % (
                        f['slot'] or 'T', r['grp'], r['kind'], near[0]), bearing=bb)

    # ---- 3b. turret sweeps (R219)
    from mathutils import Matrix
    sweeps = []
    turrets = [f for f in K.fitdata if f['kind'] == 'gun' and f['mount'] not in ('casemate', 'spinal')]  # fixed guns do not turn
    for f in turrets:
        movers = [r for r in rec if r['grp'] == f['id'] and r['role'] == 'turn']
        if not movers:
            add('SWEEP', f['id'], f['id'], f['pivot'], 'turret has no turning pieces'); continue
        V0, F0 = [], []
        for r in movers:
            o = len(V0); V0 += r['V']; F0 += [tuple(x + o for x in fc) for fc in r['F']]
        up = Vector(f['up']).normalized(); ring = Vector(f['ring'])
        ry = math.radians(f['rest_yaw']); rest = Vector((math.cos(ry), math.sin(ry), 0))
        lo_, hi_ = ARCS.get(f['slot'] or 'T', (-180, 180))
        n_ok = 0; b = lo_
        while b <= hi_ + 1e-6:
            br = math.radians(b); bd = Vector((math.cos(br), math.sin(br), 0))
            phi = math.atan2(rest.cross(bd).dot(up), rest.dot(bd))
            R = Matrix.Rotation(phi, 3, up)
            Vb = [ring + R @ (v - ring) for v in V0]
            lo = Vector((min(v.x for v in Vb), min(v.y for v in Vb), min(v.z for v in Vb)))
            hi = Vector((max(v.x for v in Vb), max(v.y for v in Vb), max(v.z for v in Vb)))
            tb = BVHTree.FromPolygons(Vb, F0, epsilon=0.0)
            hit = None
            for r in rec:
                if r['grp'] == f['id'] or any(lo[k] > r['hi'][k] or r['lo'][k] > hi[k] for k in range(3)):
                    continue
                ov = tb.overlap(r['bvh'])
                if ov:
                    hit = r; break
            if hit:
                add('SWEEP', f['id'], hit['grp'], (hit['lo'] + hit['hi']) / 2, 'turning through its arc hits %s' % hit['name'], bearing=b)
            else:
                n_ok += 1
            b += 5.0
        reach = []
        for sgn in (1, -1):
            got = 0
            for k_ in range(1, 37):
                R = Matrix.Rotation(math.radians(5.0 * k_ * sgn), 3, up)
                Vb = [ring + R @ (v - ring) for v in V0]
                lo = Vector((min(v.x for v in Vb), min(v.y for v in Vb), min(v.z for v in Vb)))
                hi = Vector((max(v.x for v in Vb), max(v.y for v in Vb), max(v.z for v in Vb)))
                tb = BVHTree.FromPolygons(Vb, F0, epsilon=0.0)
                stop = None
                for r in rec:
                    if r['grp'] == f['id'] or any(lo[k] > r['hi'][k] or r['lo'][k] > hi[k] for k in range(3)):
                        continue
                    if tb.overlap(r['bvh']):
                        stop = r['name']; break
                if stop:
                    reach.append(dict(deg=got, stop=stop)); break
                got = 5 * k_
            else:
                reach.append(dict(deg=180, stop=None))
        sweeps.append(dict(id=f['id'], slot=f['slot'], arc=[lo_, hi_], clear_steps=n_ok, rest_yaw=f['rest_yaw'],
                           reach_port=reach[0], reach_stbd=reach[1]))

    def seg_dist(p1, q1, p2, q2):
        d1 = q1 - p1; d2 = q2 - p2; r = p1 - p2
        a = d1.dot(d1); e = d2.dot(d2); f_ = d2.dot(r)
        if a < 1e-9 and e < 1e-9:
            return (p1 - p2).length
        if a < 1e-9:
            s_ = 0.0; t_ = min(1, max(0, f_ / e))
        else:
            c = d1.dot(r)
            if e < 1e-9:
                t_ = 0.0; s_ = min(1, max(0, -c / a))
            else:
                b_ = d1.dot(d2); den = a * e - b_ * b_
                s_ = min(1, max(0, (b_ * f_ - c * e) / den)) if den > 1e-9 else 0.0
                t_ = (b_ * s_ + f_) / e
                if t_ < 0:
                    t_ = 0.0; s_ = min(1, max(0, -c / a))
                elif t_ > 1:
                    t_ = 1.0; s_ = min(1, max(0, (b_ - c) / a))
        return ((p1 + d1 * s_) - (p2 + d2 * t_)).length

    def barrels_at(f, b):
        up = Vector(f['up']).normalized(); ring = Vector(f['ring'])
        ry = math.radians(f['rest_yaw']); rest = Vector((math.cos(ry), math.sin(ry), 0))
        br = math.radians(b); bd = Vector((math.cos(br), math.sin(br), 0))
        R = Matrix.Rotation(math.atan2(rest.cross(bd).dot(up), rest.dot(bd)), 3, up)
        piv = Vector(f['pivot'])
        return [(ring + R @ (piv - ring), ring + R @ (Vector(m) - ring)) for m in f['muzzles']]

    def bearings(f, step=10.0):
        lo_, hi_ = ARCS.get(f['slot'] or 'T', (-180, 180)); out = []; b = lo_
        while b <= hi_ + 1e-6:
            out.append(b); b += step
        return out
    for i, A in enumerate(turrets):
        for B in turrets[i + 1:]:
            if (Vector(A['pivot']) - Vector(B['pivot'])).length > A['reach'] + B['reach'] + A['hous_r'] + B['hous_r']:
                continue
            met = None
            for X, Y in ((A, B), (B, A)):
                axis0 = Vector(Y['ring']); axis1 = Vector(Y['pivot']) + Vector(Y['up']) * Y['hous_r'] * 0.5
                for bx in bearings(X):
                    for p0, p1 in barrels_at(X, bx):
                        if seg_dist(p0 + (p1 - p0) * 0.25, p1, axis0, axis1) < Y['hous_r'] * 0.85 + X['cal']:
                            met = '%s barrels at bearing %d reach %s\'s housing' % (X['id'], bx, Y['id']); break
                    if met:
                        break
                if met:
                    break
            if not met:
                for ba in bearings(A):
                    for bb in bearings(B):
                        for a0, a1 in barrels_at(A, ba):
                            for b0, b1 in barrels_at(B, bb):
                                if seg_dist(a0 + (a1 - a0) * 0.3, a1, b0 + (b1 - b0) * 0.3, b1) < A['cal'] + B['cal']:
                                    met = 'barrels meet with %s at %d and %s at %d' % (A['id'], ba, B['id'], bb); break
                            if met:
                                break
                        if met:
                            break
                    if met:
                        break
            if met:
                add('SWEEP', A['id'], B['id'], (Vector(A['pivot']) + Vector(B['pivot'])) / 2, met)

    # ---- 4. exhaust cones (rays and every vertex of every other part)
    import numpy as np
    VA = np.array([tuple(v) for v in allV], dtype=float)
    vown = np.zeros(len(allV), dtype=int)
    k = 0
    for i, r in enumerate(rec):
        vown[k:k + len(r['V'])] = i; k += len(r['V'])
    grp_of = np.array([r['grp'] for r in rec])
    cones = []
    for f in K.fitdata:
        for c in f.get('cones', []):
            apex = Vector(c['apex']); d = Vector(c['dir']).normalized(); L = c['length']; ta = math.tan(math.radians(c['half']))
            u = d.orthogonal().normalized(); w = d.cross(u)
            rays = [(apex, d)]
            for i in range(12):
                a = 2 * math.pi * i / 12; e = u * math.cos(a) + w * math.sin(a)
                rays.append((apex + e * c['r0'] * 0.92, (d + e * ta).normalized()))
            for o, dd in rays:
                n_rays += 1
                h = cast(o, dd, L, f['id'])
                if h:
                    add('EXHAUST', f['id'], h[1], h[3], 'exhaust cone hits %s at %.1f behind the exit' % (h[2], h[0]))
            rel = VA - np.array(tuple(apex))
            ax = rel @ np.array(tuple(d))
            rad = np.linalg.norm(rel - np.outer(ax, np.array(tuple(d))), axis=1)
            inside = (ax > 0.02) & (ax < L) & (rad < c['r0'] + ax * ta) & (grp_of[vown] != f['id'])
            if inside.any():
                idx = np.where(inside)[0]
                gs = sorted(set(grp_of[vown[idx]]))
                for g in gs:
                    j = idx[grp_of[vown[idx]] == g][0]
                    add('EXHAUST', f['id'], str(g), Vector(VA[j]), 'part inside the exhaust cone: %s' % rec[vown[j]]['name'])
            cones.append(dict(id=f['id'], apex=list(apex), dir=list(d), r0=c['r0'], half=c['half'], length=L))

    # ---- 5. exits and apertures
    aps = []
    for f in K.fitdata:
        for a in f.get('apertures', []):
            o = Vector(a['pos']); d = Vector(a['dir']).normalized(); L = a['length']
            rays = [(o, d)]
            if a.get('cone'):
                u = d.orthogonal().normalized(); w = d.cross(u); ta = math.tan(math.radians(a['cone']))
                for e in (u, -u, w, -w):
                    rays.append((o + e * a.get('r', 0.0), (d + e * ta).normalized()))
            blocked = None
            for oo, dd in rays:
                n_rays += 1
                h = cast(oo, dd, L, f['id'])
                if h:
                    blocked = h; break
            if blocked:
                add('EXIT', f['id'], blocked[1], blocked[3], '%s covered by %s at %.1f' % (a['what'], blocked[2], blocked[0]))
            aps.append(dict(id=f['id'], kind=f['kind'], pos=list(o), dir=list(d), length=L, blocked=bool(blocked)))

    # ---- 6. firing lanes and backblast (R221)
    lanes = []
    guns = [f for f in K.fitdata if f['kind'] == 'gun']

    def in_lane(ln, p):
        rel = Vector(p) - Vector(ln['apex']); a_ = rel.dot(Vector(ln['dir']))
        if a_ <= 0 or a_ >= ln['length']:
            return False
        t_ = math.tan(math.radians(ln['half']))
        return abs(rel.dot(Vector(ln['u']))) < ln['hu'] + a_ * t_ and abs(rel.dot(Vector(ln['w']))) < ln['hw'] + a_ * t_
    for f in K.fitdata:
        for ln in f.get('lanes', []):
            lanes.append(dict(id=f['id'], **ln))
            for g in guns:
                if g['id'] == f['id']:
                    continue
                hit = None
                for r in rec:
                    if r['grp'] != g['id']:
                        continue
                    for v in r['V']:
                        if in_lane(ln, v):
                            hit = ('resting', v); break
                    if hit:
                        break
                if not hit and g['mount'] != 'casemate':
                    for bx in bearings(g, 5.0):
                        for p0, p1 in barrels_at(g, bx):
                            for t_ in (0.25, 0.5, 0.75, 1.0):
                                q = p0 + (p1 - p0) * t_
                                if in_lane(ln, q):
                                    hit = ('turned to bearing %d' % bx, q); break
                            if hit:
                                break
                        if hit:
                            break
                if hit:
                    add('LANE', g['id'], f['id'], hit[1], 'gun %s sits in %s\'s %s (%s)' % (g['id'], f['id'], ln['what'], hit[0]))

    for c in clashes:
        del c['_key']
        if c['bearings']:
            bs = sorted(c['bearings']); sec = [[bs[0], bs[0]]]
            for b_ in bs[1:]:
                if b_ - sec[-1][1] <= 5.01:
                    sec[-1][1] = b_
                else:
                    sec.append([b_, b_])
            c['detail'] += '; blocked bearings ' + ', '.join('%d to %d' % (a_, b_) if a_ != b_ else '%d' % a_ for a_, b_ in sec)
    res = dict(code=code, clashes=clashes, counts={c: sum(1 for x in clashes if x['check'] == c) for c in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SENSOR', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE')},
               tested=dict(objects=len(rec), parts=len(groups), close_pairs=n_pairs, rays=n_rays, guns=len(arcs), sensor_pairs=n_sensor, turrets_swept=len(sweeps), cones=len(cones), apertures=len(aps), lanes=len(lanes), struts=len(struts), dress_floats=len(dress), cross_kinds=kinds),
               arcs=arcs, struts=struts, dress=dress, crosses=crosses, sweeps=sweeps, cones=cones, apertures=aps, lanes=lanes, fixes=[list(x) for x in K.fixes], allowed=[list(x) for x in K.allow], seats=[[f_] + list(e_) for f_, v_ in getattr(K, 'extra_seats', {}).items() for e_ in v_], ties=ties_out)
    json.dump(res, open(os.path.join(out, code + '_fit.json'), 'w'), indent=1, default=lambda v: list(v) if hasattr(v, '__iter__') else str(v))
    if verbose:
        print('FIT', code, res['counts'], res['tested'])
        for c in clashes:
            print('  %-8s %-10s %-12s x%-3d %s' % (c['check'], c['part'], c['other'], c['n'], c['detail']))
    return res
