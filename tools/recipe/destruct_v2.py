# Ship recipe, stage 7: the destruct v2 payload (issue 2404; contract/opus/plans/ship_exteriors_plan.md section 11.2, Wave 0
# item 5). Plain Python with numpy, no Blender: stage 7 (export7.py) calls apply() on the glTF it has just written, and the
# selftest (destruct_v2_selftest.py) calls it on a small fixture, so the same code is proved in the cloud and on the PC.
#
# Pre-labelled, not pre-cut: the ship stays one mesh. apply() reads today's v1 seams (voidsworn_destruct.seams) and writes,
# beside them, voidsworn_destruct.v2 (version 2). v1 stays exactly as it is, so a game that
# does not know v2 yet breaks the ship the old way.
#   segment labels  every triangle of the ship mesh gets the segment its centre falls in (one side bit per seam), except
#                   that part-surface triangles inside a machine's box all take the segment of its box centre (RULEBOOK 5.17:
#                   a machine rides whole; hull plating and insides inside the box still tear at the seam).
#                   A vertex used by two segments is split in two, so the label is per vertex: TEXCOORD_2 = (segment, 0),
#                   which Godot 4.7 imports as CUSTOM0 (checked on 4.7.2) and Wounds V2 can carry through its rebuild. Each
#                   surface's triangles are also sorted by segment, and v2.ranges gives [segment, first triangle, count].
#   joint faces     one hidden child node per joint side, joint_<j>_s<a>_s<b> (owned by segment a, facing segment b): the
#                   torn wall between the outer skin and the dark liner along that joint's label edge, a strip from each
#                   edge point to its nearest liner point (clamped to WALL_MIN..WALL_MAX of the length). Hidden with
#                   KHR_node_visibility (Godot 4.7 imports it as visible = false), material <CODE>_joint, no maps: the game
#                   draws it with the interior triplanar shader. Every side has a partner with the same points and the
#                   opposite facing.
#   room boxes      each room the build sheet placed (in_<name>, its kind from its zone material) with its box in the ship
#                   frame, a role (magazine, core, engine, crew, hangar or other) and the segment its centre is in.
#   owners          which segment owns each machine box, live turret node and door node.
#   legal           every combination of open joints (none, one, both...) that leaves at most three main pieces, each at least
#                   MIN_PIECE of the ship's length (fx_death.gd BREAKUP_MIN), so a death never makes a piece it cannot show.
# Frame: the GLB ship frame (x bow, y up, z across: Blender's y port is GLB -z). A transverse seam's path is [x, z] points.
import json, re
import numpy as np

VERSION = 2
LABEL_ATTR = 'TEXCOORD_2'          # (segment, 0) per vertex; Godot: ARRAY_CUSTOM0, red channel
MIN_PIECE = 0.15                   # of the ship's length: fx_death.gd BREAKUP_MIN
MAX_PIECES = 3                     # Ryan's "break up a bit more into 3 pieces" (R469)
WALL_MIN, WALL_MAX, WALL_DEFAULT = .004, .04, .012   # joint face depth, of the ship's length, when no liner is near
MACHINE_EPS = 1e-5
# Build sheet zone materials, not individual room names. Chorus weapon glands are magazines,
# heart vats are cores, brood chambers launch wings, and ganglia do the work of a bridge.
ROOM_ROLE = dict(magazine='magazine', gland='magazine', core='core', ecore='core', vat='core',
                 engroom='engine', crew='crew', bridge='crew', darkdeck='crew', archive='crew',
                 gallery='crew', hcorr='crew', ganglion='crew', hangar='hangar', brood='hangar',
                 armour='other', hold='other', machinery='other', hrack='other', hemerg='other',
                 gut='other', organ='other')
# Some sheets use machinery trim for a room with a more specific job.
MACHINERY_ROOM_ROLE = dict(ion_capacitors='magazine', lance_capacitors='magazine', capacitor_bank='magazine',
                           cannon_room='magazine', ion_feed='magazine', shell_hoist='magazine',
                           charge_store='magazine', gw_machinery='magazine',
                           capacitors='core', relay_core='core', coolant='core',
                           drive_plant='engine', rail_stores='engine', aft_stores='engine',
                           fuel='engine', phase_coils='engine', shade_machinery='engine', plenum='engine',
                           fire_control='crew', ballast_fwd='other', conduit_aft='other', conduit_fore='other',
                           conduits='other', repair_bay='other', tube_ducts='other', claw_machinery='other',
                           jaw_machinery='other', grabber_rams='other', machinery='other')


def machinery_room_key(name):
    name = re.sub(r'\.\d+$', '', name)
    # The Glasswright kit names its stored-light racks for a side, section and bay.
    if re.fullmatch(r'gw_machinery[ps]?(?:_[a-zA-Z0-9]+)*_\d+', name):
        return 'gw_machinery'
    return re.sub(r'_[ps]$', '', name)


def room_role(kind, name=''):
    kind = re.sub(r'\.\d+$', '', str(kind))
    if kind == 'machinery':
        return MACHINERY_ROOM_ROLE.get(machinery_room_key(name), 'other')
    return ROOM_ROLE.get(kind, 'other')

CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NC = dict(SCALAR=1, VEC2=2, VEC3=3, VEC4=4, MAT4=16)


def read(g, blob, i):
    a = g['accessors'][i]; bv = g['bufferViews'][a['bufferView']]; dt = np.dtype(CT[a['componentType']]).newbyteorder('<')
    nc = NC[a['type']]; o = bv.get('byteOffset', 0) + a.get('byteOffset', 0); stride = bv.get('byteStride') or dt.itemsize * nc
    if stride == dt.itemsize * nc:
        return np.frombuffer(blob, dt, a['count'] * nc, o).reshape(a['count'], nc).copy()
    return np.stack([np.frombuffer(blob, dt, nc, o + k * stride) for k in range(a['count'])])


class Writer:
    """appends tightly packed accessors to the glTF's one buffer"""
    def __init__(self, g, blob):
        self.g = g; self.blob = bytearray(blob)

    def add(self, arr, ctype, typ, target=None, minmax=False):
        arr = np.ascontiguousarray(arr, dtype=CT[ctype]); self.blob += b'\0' * (-len(self.blob) % 4)
        view = dict(buffer=0, byteOffset=len(self.blob), byteLength=arr.nbytes)
        if target: view['target'] = target
        self.blob += arr.astype(np.dtype(CT[ctype]).newbyteorder('<')).tobytes()
        self.g['bufferViews'].append(view)
        acc = dict(bufferView=len(self.g['bufferViews']) - 1, componentType=ctype, count=int(arr.shape[0]), type=typ)
        if minmax:
            acc['min'] = [float(v) for v in arr.reshape(arr.shape[0], -1).min(0)]; acc['max'] = [float(v) for v in arr.reshape(arr.shape[0], -1).max(0)]
        self.g['accessors'].append(acc)
        return len(self.g['accessors']) - 1


def compact(g, blob):
    """drop the accessors and buffer views nothing uses any more, and their bytes"""
    used_acc = set()
    for m in g.get('meshes', []):
        for pr in m['primitives']:
            used_acc.update(pr['attributes'].values())
            if 'indices' in pr: used_acc.add(pr['indices'])
            for t in pr.get('targets', []): used_acc.update(t.values())
    for s in g.get('skins', []):
        if 'inverseBindMatrices' in s: used_acc.add(s['inverseBindMatrices'])
    for an in g.get('animations', []):
        for sm in an.get('samplers', []): used_acc.update((sm['input'], sm['output']))
    amap = {}; accs = []
    for i, a in enumerate(g.get('accessors', [])):
        if i in used_acc: amap[i] = len(accs); accs.append(a)
    used_views = {a['bufferView'] for a in accs if 'bufferView' in a} | {im['bufferView'] for im in g.get('images', []) if 'bufferView' in im}
    vmap = {}; views = []; out = bytearray()
    for i, v in enumerate(g.get('bufferViews', [])):
        if i not in used_views: continue
        out += b'\0' * (-len(out) % 4); o = v.get('byteOffset', 0)
        nv = dict(v, byteOffset=len(out)); out += blob[o:o + v['byteLength']]
        vmap[i] = len(views); views.append(nv)
    for a in accs:
        if 'bufferView' in a: a['bufferView'] = vmap[a['bufferView']]
    for im in g.get('images', []):
        if 'bufferView' in im: im['bufferView'] = vmap[im['bufferView']]
    g['accessors'] = accs; g['bufferViews'] = views
    def re_acc(d):
        for k, v in list(d.items()): d[k] = amap[v]
    for m in g.get('meshes', []):
        for pr in m['primitives']:
            re_acc(pr['attributes'])
            if 'indices' in pr: pr['indices'] = amap[pr['indices']]
            for t in pr.get('targets', []): re_acc(t)
    for s in g.get('skins', []):
        if 'inverseBindMatrices' in s: s['inverseBindMatrices'] = amap[s['inverseBindMatrices']]
    for an in g.get('animations', []):
        for sm in an.get('samplers', []): sm['input'] = amap[sm['input']]; sm['output'] = amap[sm['output']]
    out += b'\0' * (-len(out) % 4)
    if g.get('buffers'): g['buffers'][0]['byteLength'] = len(out)
    return bytes(out)


# ------------------------------------------------------------------------------------------------------------ the seams
def seam_x(seam, z):
    """a transverse seam's x at each z across the beam (its path when it kinks, else its plane)"""
    path = seam.get('path')
    if not path: return np.full(np.shape(z), float(seam['p'][0]))
    pts = sorted((float(px), float(pz)) for px, pz in path)
    pz = np.array([p[1] for p in pts]); px = np.array([p[0] for p in pts]); o = np.argsort(pz)
    return np.interp(z, pz[o], px[o])


def signature(points, seams):
    """one side bit per seam for each point (N x 3, GLB frame): transverse, 1 on the bow side; longitudinal (a level deck
    split over its span), 1 above it inside the span and 0 everywhere else"""
    P = np.asarray(points, float).reshape(-1, 3); bits = np.zeros((len(P), len(seams)), np.int8)
    for j, s in enumerate(seams):
        if 'span' in s:
            x0, x1 = map(float, s['span'])
            bits[:, j] = (P[:, 0] >= x0) & (P[:, 0] <= x1) & (P[:, 1] > float(s['p'][1]))
        else:
            bits[:, j] = P[:, 0] > seam_x(s, P[:, 2])
    return bits


def tri_bits(T, seams):
    """each triangle's side bits (T: N x 3 x 3) from its corners, once the seams have cut it: the corners that are not on a
    seam vote, so a kinked path poking into a big plate between its corners never relabels it; a triangle with every
    corner on the seam takes its centre's side"""
    n = len(T); V = T.reshape(-1, 3); vb = signature(V, seams).reshape(n, 3, -1).astype(np.int64)
    on = np.zeros(vb.shape, bool)
    for j, s in enumerate(seams):
        if 'span' in s:
            y0 = float(s['p'][1]); x0, x1 = map(float, s['span'])
            o = (np.abs(V[:, 1] - y0) < CUT_EPS) | (np.abs(V[:, 0] - x0) < CUT_EPS) | (np.abs(V[:, 0] - x1) < CUT_EPS)
        else:
            o = np.abs(V[:, 0] - seam_x(s, V[:, 2])) < CUT_EPS
        on[:, :, j] = o.reshape(n, 3)
    known = (~on).sum(1); ones = (vb * ~on).sum(1)
    cb = signature(T.mean(1), seams).astype(np.int64)
    return np.where(known > 0, (2 * ones > known) | ((2 * ones == known) & (cb == 1)), cb).astype(np.int8)


def joint_of_pairs(bits):
    """(a, b) -> joint for every pair of segments whose side bits differ in exactly one seam (bits: one row per segment)"""
    out = {}
    for a in range(len(bits)):
        for b in range(a + 1, len(bits)):
            diff = [j for j in range(len(bits[a])) if bits[a][j] != bits[b][j]]
            if len(diff) == 1: out[(a, b)] = diff[0]
    return out


def touching_pairs(edge_segs):
    """the segment pairs that share a label edge"""
    return {tuple(sorted(s)) for s in edge_segs.values() if len(s) == 2}


def legal_sets(nseams, nseg, pair_joint, touching, xr, length):
    """every set of open joints that leaves at most MAX_PIECES pieces, each at least MIN_PIECE of the length (xr: each
    segment's [x min, x max]); segments across a closed joint stay one body"""
    legal = []
    for mask in range(1 << nseams):
        opened = [j for j in range(nseams) if mask >> j & 1]
        parent = list(range(nseg))
        def find(x):
            while parent[x] != x: parent[x] = parent[parent[x]]; x = parent[x]
            return x
        for (a, b), j in pair_joint.items():
            if j not in opened and (a, b) in touching: parent[find(a)] = find(b)
        pieces = {}
        for s in range(nseg): pieces.setdefault(find(s), []).append(s)
        if len(pieces) > MAX_PIECES: continue
        if any(max(xr[s][1] for s in ps) - min(xr[s][0] for s in ps) < MIN_PIECE * length for ps in pieces.values()): continue
        legal.append(opened)
    return legal


def kind_of(seam): return 'longitudinal' if 'span' in seam else 'transverse'


def seam_functions(seam):
    """(level, applies) pairs whose sign change is the seam: x - path(z) for a transverse seam; for a level seam its height
    (where a triangle reaches into its span) and its span ends (where a triangle reaches above it)"""
    if 'span' in seam:
        y0 = float(seam['p'][1]); x0, x1 = map(float, seam['span'])
        in_span = lambda T: ((T[:, :, 0] >= x0) & (T[:, :, 0] <= x1)).any(1)
        above = lambda T: (T[:, :, 1] > y0).any(1)
        return ((lambda P: P[:, 1] - y0, in_span), (lambda P: P[:, 0] - x0, above), (lambda P: P[:, 0] - x1, above))
    return ((lambda P: P[:, 0] - seam_x(seam, P[:, 2]), lambda T: np.ones(len(T), bool)),)


CUT_EPS = 1e-6      # of the ship frame: a point this close to a seam is on it


def cut(p, I, held, fa):
    """split each triangle a seam level f crosses (a point on each side, CUT_EPS clear) along f = 0. New points sit on the
    edges (shared by both triangles of an edge) with every attribute interpolated. Returns (indices, held, triangles cut)."""
    f, applies = fa
    P = p['P']; d = f(P); sg = np.where(d > CUT_EPS, 1, np.where(d < -CUT_EPS, -1, 0))
    ts = sg[I]
    mixed = (ts == 1).any(1) & (ts == -1).any(1) & ~held
    if mixed.any(): mixed &= applies(P[I])
    if not mixed.any(): return I, held, 0
    new_pts = {}; extra = []
    def mid(a, b):
        key = (min(a, b), max(a, b))
        if key not in new_pts:
            da, db = d[a], d[b]; t = float(np.clip(da / (da - db), 0, 1))
            new_pts[key] = len(P) + len(extra); extra.append((a, b, t))
        return new_pts[key]
    out = [I[~mixed]]; hk = [held[~mixed]]; tris = []
    for a, b, c in I[mixed]:
        sa, sb, sc = sg[a], sg[b], sg[c]
        if 0 in (sa, sb, sc):                      # one point on the seam: cut the opposite edge only
            z, u, v = (a, b, c) if sa == 0 else (b, c, a) if sb == 0 else (c, a, b)
            q = mid(u, v); tris += [(z, u, q), (z, q, v)]
        else:
            k, k1, k2 = (a, b, c) if sb == sc else (b, c, a) if sa == sc else (c, a, b)   # k is the lone point
            p1, p2 = mid(k, k1), mid(k, k2)
            tris += [(k, p1, p2), (p1, k1, k2), (p1, k2, p2)]
    out.append(np.array(tris, np.int64)); hk.append(np.zeros(len(tris), bool))
    ea = np.array([e[0] for e in extra]); eb = np.array([e[1] for e in extra]); et = np.array([e[2] for e in extra])[:, None]
    for name, (arr, acc) in p['A'].items():
        v = arr[ea] * (1 - et) + arr[eb] * et
        if name == 'NORMAL': v /= np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-12)
        p['A'][name] = (np.concatenate([arr, v]), acc)
    p['P'] = p['A']['POSITION'][0]
    return np.concatenate(out), np.concatenate(hk), int(mixed.sum())


# ------------------------------------------------------------------------------------------------------------ apply
def apply(g, blob, code, rooms=(), length=None):
    """write voidsworn_destruct.v2 into the glTF g (blob its binary chunk) for the ship node named code. rooms: the build's
    room boxes, [{name, kind, lo, hi}] in the GLB frame. Returns (blob, payload); g is changed in place."""
    nodes = g['nodes']; root = next(i for i, n in enumerate(nodes) if n.get('name') == code)
    ex = nodes[root].setdefault('extras', {}); con = ex.get('voidsworn_destruct')
    if not con or con.get('version') != 1 or not con.get('seams'): raise ValueError('destruct v2 needs the v1 seams record')
    seams = con['seams']; machines = con.get('machines', [])
    mesh = g['meshes'][nodes[root]['mesh']]; mats = g.get('materials', [])
    mname = lambda pr: mats[pr['material']].get('name', '') if 'material' in pr else ''
    prims = []
    for pr in mesh['primitives']:
        if pr.get('mode', 4) != 4: raise ValueError('destruct v2 labels triangle surfaces only')
        P = read(g, blob, pr['attributes']['POSITION']).astype(np.float64)
        I = read(g, blob, pr['indices']).reshape(-1, 3).astype(np.int64) if 'indices' in pr else np.arange(len(P)).reshape(-1, 3)
        A = {k: (read(g, blob, a).astype(np.float64), g['accessors'][a]) for k, a in pr['attributes'].items()}
        prims.append(dict(pr=pr, P=P, I=I, A=A, name=mname(pr)))
    allp = np.concatenate([p['P'] for p in prims]); lo, hi = allp.min(0), allp.max(0)
    L = float(length or (hi[0] - lo[0]))
    inside = set(con.get('interior_materials') or [])
    mbox = [(np.array(m['lo'], float), np.array(m['hi'], float)) for m in machines]

    # cut every triangle a seam crosses along the seam (plan 11.2 item 2: split cleanly at the joints), so no plate reaches
    # into the next piece; a machine's part triangles stay whole (they ride with one piece)
    cut_new = 0
    for p in prims:
        held = np.zeros(len(p['I']), bool)
        if p['name'] != code + '_hull' and p['name'] not in inside:
            T = p['P'][p['I']]
            for a, b in mbox: held |= np.all((T >= a - MACHINE_EPS) & (T <= b + MACHINE_EPS), axis=(1, 2))
        n0 = len(p['I'])
        for sm in seams:
            for fa in seam_functions(sm):
                for _ in range(2):                 # a kinked path can leave a sliver for one more pass
                    p['I'], held, n = cut(p, p['I'], held, fa)
                    if not n: break
        cut_new += len(p['I']) - n0

    # each triangle's side bits; machine triangles take their box centre's
    mbits = [signature([(a + b) / 2], seams)[0] for a, b in mbox]
    for p in prims:
        T = p['P'][p['I']]; p['bits'] = tri_bits(T, seams)
        if p['name'] == code + '_hull' or p['name'] in inside: continue      # only part surfaces hold machines; plating and
        for (a, b), mb in zip(mbox, mbits):                                   # insides inside a machine's box still tear
            in_box = np.all((T >= a - MACHINE_EPS) & (T <= b + MACHINE_EPS), axis=(1, 2))   # never reuse the name `inside`:
            p['bits'][in_box] = mb                                                               # it is the interior set (8b1155bb)
    # the segment table: every signature the mesh uses, bow first
    sigs = {}
    for p in prims:
        for t, b in zip(p['P'][p['I']].mean(1), map(tuple, p['bits'])):
            s = sigs.setdefault(b, [0.0, 0])
            s[0] += t[0]; s[1] += 1
    order = sorted(sigs, key=lambda b: (-sigs[b][0] / sigs[b][1], b))
    seg_of = {b: k for k, b in enumerate(order)}
    def seg(points):
        return [seg_of.get(tuple(b), -1) for b in signature(points, seams)]
    for p in prims: p['seg'] = np.array([seg_of[tuple(b)] for b in p['bits']], np.int64)

    # the label edges, on positions welded across the exporter's own vertex splits, before anything moves
    weld = {}
    def wid(P):
        return np.array([weld.setdefault(k, len(weld)) for k in map(tuple, np.round(P, 6))], np.int64)
    edge_segs = {}; hull_edge_segs = {}      # the joint faces follow the hull's own label edges, not a machine's foot on it
    for p in prims:
        W = wid(p['P']); p['W'] = W
        for k in range(3):
            a, b = W[p['I'][:, k]], W[p['I'][:, (k + 1) % 3]]
            for e0, e1, s in zip(np.minimum(a, b), np.maximum(a, b), p['seg']):
                edge_segs.setdefault((int(e0), int(e1)), set()).add(int(s))
                if p['name'] == code + '_hull': hull_edge_segs.setdefault((int(e0), int(e1)), set()).add(int(s))
    nseg = len(order)
    pair_joint = joint_of_pairs(order)
    touching = touching_pairs(edge_segs)
    joints = [dict(id=j, seam=j, kind=kind_of(s), pairs=[list(ab) for ab, jj in sorted(pair_joint.items()) if jj == j and ab in touching])
              for j, s in enumerate(seams)]

    # joint faces: the wall strip along each label edge of the outer skin, pushed in to the liner
    hull = next((p for p in prims if p['name'] == code + '_hull'), None)
    liner = next((p for p in prims if p['name'] == code + '_inside_skin'), None)
    W = Writer(g, blob)
    jmat = next((i for i, m in enumerate(mats) if m.get('name') == code + '_joint'), None)
    face_nodes = []
    if hull is not None:
        if jmat is None:
            mats.append(dict(name=code + '_joint', extras=dict(joint_face=1), doubleSided=False)); jmat = len(mats) - 1
            g['materials'] = mats
        N = hull['A']['NORMAL'][0].copy() if 'NORMAL' in hull['A'] else None
        if N is None:
            N = np.zeros_like(hull['P']); T = hull['P'][hull['I']]; fn = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0])
            for k in range(3): np.add.at(N, hull['I'][:, k], fn)
        N = N / np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
        LP = liner['P'] if liner is not None else None
        def inward(pts, nrm):
            """each wall point's inner end: toward the nearest liner point (the wall's own depth, so the face never leaves
            the hull), at most WALL_MAX of the length; with no liner, WALL_DEFAULT in along the skin's normal"""
            if LP is None or not len(LP): return pts - nrm * WALL_DEFAULT * L
            q = np.empty_like(pts)
            for k in range(0, len(pts), 32):
                dd = ((pts[k:k + 32, None, :] - LP[None, :, :]) ** 2).sum(-1); q[k:k + 32] = LP[dd.argmin(1)]
            v = q - pts; dist = np.linalg.norm(v, axis=1, keepdims=True)
            step = np.clip(dist, WALL_MIN * L, WALL_MAX * L)
            return pts + v / np.maximum(dist, 1e-12) * step
        # the hull's edges that bound two segments, each with its two vertices (one copy of each welded point)
        H = hull
        rep = {}
        for v, w in enumerate(H['W']): rep.setdefault(int(w), v)
        strips = {}
        for k in range(3):
            a, b = H['I'][:, k], H['I'][:, (k + 1) % 3]
            for va, vb in zip(a, b):
                key = (min(int(H['W'][va]), int(H['W'][vb])), max(int(H['W'][va]), int(H['W'][vb])))
                ss = hull_edge_segs.get(key, set())
                if len(ss) != 2: continue
                s0, s1 = sorted(ss)
                if (s0, s1) not in pair_joint: continue
                strips.setdefault((s0, s1), set()).add(key)
        for (s0, s1), keys in sorted(strips.items()):
            j = pair_joint[(s0, s1)]; n = np.array(seams[j]['n'], float)
            e = np.array(sorted(keys)); ia = np.array([rep[int(w)] for w in e[:, 0]]); ib = np.array([rep[int(w)] for w in e[:, 1]])
            A, B = H['P'][ia], H['P'][ib]; na, nb = N[ia], N[ib]
            A2, B2 = inward(A, na), inward(B, nb)
            quads = np.stack([A, B, B2, A, B2, A2], 1)                      # two triangles per label edge
            tri = quads.reshape(-1, 3, 3)
            # The runtime slag shader reads red as the material band and green as rim heat.
            # Outer vertices carry the bright lip. The wall recedes into a cold, sooted liner.
            bands = np.tile(np.array([[.24, 1, 1], [.24, 1, 1], [.72, 0, 1],
                                      [.24, 1, 1], [.72, 0, 1], [.72, 0, 1]], np.float32), (len(A), 1, 1)).reshape(-1, 3, 3)
            # owner s with its bit 0 on this seam faces along +n; the bit-1 owner faces -n
            for own, oth in ((s0, s1), (s1, s0)):
                want = 1.0 if order[own][j] == 0 else -1.0
                t = tri.copy(); fn = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
                flip = (fn @ n) * want < 0; t[flip] = t[flip][:, ::-1]
                colors = bands.copy(); colors[flip] = colors[flip][:, ::-1]
                fn = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]); fn /= np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
                pos = t.reshape(-1, 3).astype(np.float32); nrm = np.repeat(fn, 3, 0).astype(np.float32)
                lab = np.zeros((len(pos), 2), np.float32); lab[:, 0] = own
                attrs = dict(POSITION=W.add(pos, 5126, 'VEC3', 34962, minmax=True), NORMAL=W.add(nrm, 5126, 'VEC3', 34962),
                             COLOR_0=W.add(colors.reshape(-1, 3), 5126, 'VEC3', 34962),
                             **{LABEL_ATTR: W.add(lab, 5126, 'VEC2', 34962)})
                g['meshes'].append(dict(name=f'joint_{j}_s{own}_s{oth}', primitives=[dict(attributes=attrs, material=jmat)]))
                name = f'joint_{j}_s{own}_s{oth}'
                nodes.append(dict(name=name, mesh=len(g['meshes']) - 1, extensions=dict(KHR_node_visibility=dict(visible=False)),
                                  extras=dict(kind='joint_face', joint=j, segment=own, other=oth, hidden=1, cast_shadow=0)))
                nodes[root].setdefault('children', []).append(len(nodes) - 1)
                face_nodes.append(dict(node=name, joint=j, segment=own, other=oth, triangles=len(t)))
        if face_nodes:
            for key in ('extensionsUsed',):
                lst = g.setdefault(key, [])
                if 'KHR_node_visibility' not in lst: lst.append('KHR_node_visibility')

    # split the vertices two segments share, sort each surface's triangles by segment, write the label
    ranges = []
    for p in prims:
        pr = p['pr']; order_t = np.argsort(p['seg'], kind='stable'); I = p['I'][order_t]; S = p['seg'][order_t]
        keys = np.stack([I.reshape(-1), np.repeat(S, 3)], 1)
        uniq, inv = np.unique(keys, axis=0, return_inverse=True)
        src_v = uniq[:, 0]; lab = np.zeros((len(uniq), 2), np.float32); lab[:, 0] = uniq[:, 1]
        for name, (arr, a) in p['A'].items():
            arr = arr[src_v]
            if a.get('normalized') and a['componentType'] != 5126:
                arr = np.round(arr).clip(np.iinfo(CT[a['componentType']]).min, np.iinfo(CT[a['componentType']]).max)
            elif a['componentType'] != 5126: arr = np.round(arr)
            pr['attributes'][name] = W.add(arr, a['componentType'], a['type'], 34962, minmax=(name == 'POSITION'))
            if a.get('normalized'): g['accessors'][pr['attributes'][name]]['normalized'] = True
        pr['attributes'][LABEL_ATTR] = W.add(lab, 5126, 'VEC2', 34962)
        idx = inv.reshape(-1).astype(np.uint32)
        pr['indices'] = W.add(idx, 5125 if len(uniq) > 65535 else 5123, 'SCALAR', 34963)
        rr = []; t0 = 0
        for s in range(nseg):
            c = int((S == s).sum())
            if c: rr.append([s, t0, c]); t0 += c
        ranges.append(dict(surface=p['name'], ranges=rr))
        p['S'] = S; p['T'] = p['P'][I]

    # the segment table
    seg_rows = []
    third = (hi[0] - lo[0]) / 3
    allT = np.concatenate([p['T'] for p in prims]); allS = np.concatenate([p['S'] for p in prims])
    area = np.linalg.norm(np.cross(allT[:, 1] - allT[:, 0], allT[:, 2] - allT[:, 0]), axis=1) * .5; total = max(area.sum(), 1e-12)
    for s in range(nseg):
        m = allS == s; C = allT[m].mean(1); X = allT[m].reshape(-1, 3)
        secs = [nm for nm, a, b in (('prow', lo[0] + 2 * third, hi[0] + 1), ('mid', lo[0] + third, lo[0] + 2 * third), ('eng', lo[0] - 1, lo[0] + third))
                if ((C[:, 0] >= a) & (C[:, 0] < b)).any()]
        side = 'P' if (C[:, 2] < 0).all() else 'S' if (C[:, 2] > 0).all() else 'PS'
        seg_rows.append(dict(id=s, bits=[int(v) for v in order[s]], sections=secs, side=side, mass=round(float(area[m].sum() / total), 5),
                             triangles=int(m.sum()), x=[round(float(X[:, 0].min()), 5), round(float(X[:, 0].max()), 5)]))

    # legal joint combinations
    legal = legal_sets(len(seams), nseg, pair_joint, touching, [r['x'] for r in seg_rows], hi[0] - lo[0])

    # owners and rooms
    def centre(a, b): return [(np.array(a, float) + np.array(b, float)) / 2]
    owners = dict(machines={m['name']: seg(centre(m['lo'], m['hi']))[0] for m in machines})
    W_m = _world(g)
    for pre in ('turret', 'door'):
        owners[pre + 's'] = {n['name']: seg([W_m[i][:3, 3]])[0] for i, n in enumerate(nodes)
                             if re.fullmatch(pre + r'_\d+', str(n.get('name', '')))}
    room_rows = []
    for r in rooms:
        a, b = np.array(r['lo'], float), np.array(r['hi'], float)
        corners = np.array([[x, y, z] for x in (a[0], b[0]) for y in (a[1], b[1]) for z in (a[2], b[2])])
        kind = re.sub(r'\.\d+$', '', str(r['kind']))
        room_rows.append(dict(name=r['name'], kind=kind, role=room_role(kind, r['name']), lo=[round(float(v), 6) for v in a],
                              hi=[round(float(v), 6) for v in b], segment=seg(centre(a, b))[0], spans=sorted({s for s in seg(corners) if s >= 0})))

    payload = dict(version=VERSION, label=dict(attribute=LABEL_ATTR, channel=0, godot='CUSTOM0.r'), min_piece=MIN_PIECE, max_pieces=MAX_PIECES,
                   cut_triangles=int(cut_new),
                   segments=seg_rows, joints=joints, legal=legal, ranges=ranges, joint_faces=face_nodes, rooms=room_rows, owners=owners)
    con['v2'] = payload
    blob = compact(g, bytes(W.blob))
    return blob, payload


def _world(g):
    nodes = g['nodes']; parent = {}
    for i, n in enumerate(nodes):
        for c in n.get('children', []): parent[c] = i
    out = {}
    def m(n):
        if 'matrix' in n: return np.array(n['matrix'], float).reshape(4, 4).T
        x, y, z, w = n.get('rotation', (0, 0, 0, 1)); t = n.get('translation', (0, 0, 0)); s = n.get('scale', (1, 1, 1))
        R = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                      [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                      [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
        M = np.eye(4); M[:3, :3] = R * np.array(s, float)[None, :]; M[:3, 3] = t; return M
    def w(i):
        if i not in out: out[i] = (w(parent[i]) if i in parent else np.eye(4)) @ m(nodes[i])
        return out[i]
    for i in range(len(nodes)): w(i)
    return out


def _triangle_bounds(T):
    """Keep each axis contiguous for the repeated centre and corner probes on one hull."""
    lo, hi = np.empty((2, 3, len(T)), dtype=T.dtype)
    # Work on blocks so all six extrema can reuse the same triangle data in cache.
    block = 8192
    for start in range(0, len(T), block):
        rows = slice(start, start + block)
        for axis, (a, b, c) in enumerate(T[rows].transpose(2, 1, 0)):
            lo[axis, rows] = np.minimum(np.minimum(a, b), c)
            hi[axis, rows] = np.maximum(np.maximum(a, b), c)
    return lo, hi


def unenclosed(T, p, bounds=None):
    """the axis directions (of +x, -x, +y, -y, +z, -z) in which a ray from p meets no triangle of T (N x 3 x 3)"""
    lo, hi = _triangle_bounds(T) if bounds is None else bounds
    spans = [(lo[i] <= p[i]) & (p[i] <= hi[i]) for i in range(3)]
    out = []
    for ax in range(3):
        u, v = [k for k in range(3) if k != ax]
        # Keep projected edges and vertices. Only the final distance test is strict.
        candidates = np.flatnonzero(spans[u] & spans[v])
        A, B, C = T[candidates].transpose(1, 0, 2)
        d = (B[:, u] - A[:, u]) * (C[:, v] - A[:, v]) - (C[:, u] - A[:, u]) * (B[:, v] - A[:, v])
        ok = np.abs(d) > 1e-14; dd = np.where(ok, d, 1)
        w1 = ((p[u] - A[:, u]) * (C[:, v] - A[:, v]) - (C[:, u] - A[:, u]) * (p[v] - A[:, v])) / dd
        w2 = ((B[:, u] - A[:, u]) * (p[v] - A[:, v]) - (p[u] - A[:, u]) * (B[:, v] - A[:, v])) / dd
        hit = ok & (w1 >= 0) & (w2 >= 0) & (w1 + w2 <= 1)
        at = A[hit, ax] + w1[hit] * (B[hit, ax] - A[hit, ax]) + w2[hit] * (C[hit, ax] - A[hit, ax])
        for sgn, nm in ((1, '+'), (-1, '-')):
            if not ((at - p[ax]) * sgn > 0).any(): out.append(nm + 'xyz'[ax])
    return out


def sidecar(payload, code):
    """the committed per-ship record (plan 11.2 item 6): joints, segments, rooms and owners, without the index ranges"""
    return json.dumps(dict(code=code, **{k: v for k, v in payload.items() if k != 'ranges'}), indent=1)


# ------------------------------------------------------------------------------------------------------------ check
def validate(g, blob, code, switch):
    """check_export.py's v2 half: (problems, notes). switch is the ship json's destruct_v2 (the per-ship switch, off by
    default). A ship without v2 and with the switch off is today's v1 ship: nothing here applies to it."""
    probs, notes = [], []
    nodes = g['nodes']; root = next(i for i, n in enumerate(nodes) if n.get('name') == code)
    con = (nodes[root].get('extras') or {}).get('voidsworn_destruct') or {}; v2 = con.get('v2')
    if v2 is None:
        if switch: probs.append('destruct v2: the ship json switches v2 on (destruct_v2) but the export has no voidsworn_destruct.v2')
        return probs, notes
    if not switch: probs.append('destruct v2: the export carries voidsworn_destruct.v2 but the ship json does not switch it on')
    if v2.get('version') != VERSION: probs.append(f'destruct v2: version {v2.get("version")!r}, expected {VERSION}'); return probs, notes
    if con.get('version') != 1 or not con.get('seams'): probs.append('destruct v2: the v1 seams record it is built on is missing')
    segs = v2.get('segments') or []; nseg = len(segs)
    if not nseg or [s.get('id') for s in segs] != list(range(nseg)): probs.append('destruct v2: segment ids are not 0 to n-1'); return probs, notes
    if abs(sum(float(s.get('mass', 0)) for s in segs) - 1) > .01: probs.append('destruct v2: segment masses do not add up to 1')
    attr = (v2.get('label') or {}).get('attribute', LABEL_ATTR)
    mats = g.get('materials', [])
    # labels: every vertex of every ship mesh triangle, one segment per triangle, ranges agreeing
    mesh = g['meshes'][nodes[root]['mesh']]; rng = {r.get('surface'): r.get('ranges') for r in v2.get('ranges', [])}
    tri_total = 0; unlabelled = 0; mixed = 0; bad_id = 0; range_bad = []
    seg_tris = {}; seg_parts = {}; weld = {}; edge_segs = {}; labelled = []
    for pr in mesh['primitives']:
        name = mats[pr['material']].get('name', '') if 'material' in pr else ''
        P = read(g, blob, pr['attributes']['POSITION']).astype(np.float64)
        I = read(g, blob, pr['indices']).reshape(-1, 3).astype(np.int64) if 'indices' in pr else np.arange(len(P)).reshape(-1, 3)
        tri_total += len(I)
        if attr not in pr['attributes']: unlabelled += len(I); continue
        lab = read(g, blob, pr['attributes'][attr])[:, 0]
        if len(lab) != len(P): unlabelled += len(I); continue
        tl = lab[I]
        bad_id += int(((tl < 0) | (tl > nseg - 1) | (np.abs(tl - np.round(tl)) > 1e-4)).any(1).sum())
        mixed += int((np.abs(tl - tl[:, :1]) > 1e-4).any(1).sum())
        ts = np.round(tl[:, 0]).astype(np.int64)
        Wd = np.array([weld.setdefault(k, len(weld)) for k in map(tuple, np.round(P, 6))], np.int64)
        for k in range(3):
            ea, eb = Wd[I[:, k]], Wd[I[:, (k + 1) % 3]]
            for e0, e1, sv in zip(np.minimum(ea, eb), np.maximum(ea, eb), ts):
                edge_segs.setdefault((int(e0), int(e1)), set()).add(int(sv))
        labelled.append((P[I], ts, name))
        for s in range(nseg):
            seg_tris.setdefault(s, []).append(P[I[ts == s]])
            if name != code + '_hull' and name not in set(con.get('interior_materials') or []): seg_parts.setdefault(s, []).append(P[I[ts == s]])
        rr = rng.get(name)
        if rr is None: range_bad.append(f'{name}: no ranges'); continue
        t0 = 0
        for s, first, count in rr:
            if first != t0 or count <= 0 or not (ts[first:first + count] == s).all(): range_bad.append(f'{name}: range {s} {first} {count} disagrees with the labels'); break
            t0 += count
        else:
            if t0 != len(I): range_bad.append(f'{name}: ranges cover {t0} of {len(I)} triangles')
    if unlabelled: probs.append(f'destruct v2: {unlabelled} of {tri_total} ship mesh triangles have no segment label ({attr})')
    if bad_id: probs.append(f'destruct v2: {bad_id} triangles carry a label that is not a segment id')
    if mixed: probs.append(f'destruct v2: {mixed} triangles mix two segment labels (a vertex two segments share must be split)')
    for r in range_bad: probs.append('destruct v2: index ranges ' + r)
    for s in range(nseg):
        if not seg_tris.get(s) or not sum(len(t) for t in seg_tris[s]): probs.append(f'destruct v2: segment {s} has no triangles')
    # machines ride whole (RULEBOOK 5.17): every part-surface triangle inside a machine box carries its owner's label
    owners = v2.get('owners') or {}
    for m in con.get('machines', []):
        own = (owners.get('machines') or {}).get(m['name'])
        if own is None or not 0 <= own < nseg: probs.append(f'destruct v2: machine {m["name"]} has no owner segment'); continue
        a, b = np.array(m['lo'], float) - MACHINE_EPS, np.array(m['hi'], float) + MACHINE_EPS
        for s, ts in seg_parts.items():
            if s == own: continue
            for T in ts:
                if len(T) and np.all((T >= a) & (T <= b), axis=(1, 2)).any():
                    probs.append(f'destruct v2: machine {m["name"]} is split: some of it is labelled segment {s}, its owner is {own}'); break
    for pre in ('turrets', 'doors'):
        for nm, own in (owners.get(pre) or {}).items():
            if not 0 <= own < nseg: probs.append(f'destruct v2: {nm} has no owner segment')
    # joint faces pair up
    by_name = {n.get('name'): (i, n) for i, n in enumerate(nodes)}; kids = set(nodes[root].get('children', []))
    faces = v2.get('joint_faces') or []; listed = {}
    for f in faces:
        hit = by_name.get(f.get('node'))
        if hit is None: probs.append(f'destruct v2: joint face {f.get("node")} is listed but not in the glb'); continue
        i, n = hit; ex = n.get('extras') or {}
        if i not in kids: probs.append(f'destruct v2: joint face {f["node"]} is not a child of the ship node')
        if ((n.get('extensions') or {}).get('KHR_node_visibility') or {}).get('visible', True): probs.append(f'destruct v2: joint face {f["node"]} is not hidden')
        if (ex.get('joint'), ex.get('segment'), ex.get('other')) != (f.get('joint'), f.get('segment'), f.get('other')):
            probs.append(f'destruct v2: joint face {f["node"]} extras disagree with the payload')
        listed[(f.get('joint'), f.get('segment'), f.get('other'))] = (f['node'], n)
    for n in nodes:
        if (n.get('extras') or {}).get('kind') == 'joint_face' and n.get('name') not in {f.get('node') for f in faces}:
            probs.append(f'destruct v2: joint face {n.get("name")} is in the glb but not in the payload')
    def geo(n):
        pr = g['meshes'][n['mesh']]['primitives'][0]; P = read(g, blob, pr['attributes']['POSITION']).astype(np.float64)
        I = read(g, blob, pr['indices']).reshape(-1, 3) if 'indices' in pr else np.arange(len(P)).reshape(-1, 3)
        T = P[I]; fn = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]); return T, fn
    seams = con.get('seams') or []
    for (j, s, o), (nm, n) in listed.items():
        part = listed.get((j, o, s))
        if part is None: probs.append(f'destruct v2: joint face {nm} is unpaired (no face for segment {o} across joint {j})'); continue
        if 'mesh' not in n or 'mesh' not in part[1]: probs.append(f'destruct v2: joint face {nm} has no mesh'); continue
        Ta, fa = geo(n); Tb, fb = geo(part[1])
        if len(Ta) != len(Tb) or not len(Ta): probs.append(f'destruct v2: joint faces {nm} and {part[0]} do not match'); continue
        ka = np.unique(np.round(Ta.reshape(-1, 3), 5), axis=0); kb = np.unique(np.round(Tb.reshape(-1, 3), 5), axis=0)
        if ka.shape != kb.shape or not np.allclose(ka, kb, atol=1e-5): probs.append(f'destruct v2: joint faces {nm} and {part[0]} do not cover the same wall')
        if j < len(seams):
            nv = np.array(seams[j]['n'], float)
            if np.sign((fa @ nv).sum()) == np.sign((fb @ nv).sum()): probs.append(f'destruct v2: joint faces {nm} and {part[0]} face the same way')
    # Artoo on PR 2407: the joints, their face pairs and the legal sets are derived again from the v1 seams and the labelled
    # mesh, never taken from the payload's own lists, so a joint dropped whole (faces, pair and all) still fails
    bits = [list(sg.get('bits') or []) for sg in segs]
    legal = v2.get('legal')
    if any(len(b) != len(seams) for b in bits) or len({tuple(b) for b in bits}) != nseg:
        probs.append('destruct v2: segment side bits do not match the v1 seams')
    elif not unlabelled and not bad_id:
        # the labels sit on their segment's side of every seam (a machine's part triangles may ride across)
        wrong = 0
        for T, ts, name in labelled:
            tb = tri_bits(T, seams); want = np.array(bits, np.int8)[ts]
            off = (tb != want).any(1)
            if off.any() and name != code + '_hull' and name not in set(con.get('interior_materials') or []):
                held = np.zeros(len(T), bool)
                for m in con.get('machines', []):
                    a, b = np.array(m['lo'], float) - MACHINE_EPS, np.array(m['hi'], float) + MACHINE_EPS
                    held |= np.all((T >= a) & (T <= b), axis=(1, 2))
                off &= ~held
            wrong += int(off.sum())
        if wrong: probs.append(f'destruct v2: {wrong} triangles are labelled with a segment on the other side of a seam')
        pair_joint = joint_of_pairs(bits); touching = touching_pairs(edge_segs)
        want_pairs = {j: sorted([list(ab) for ab, jj in pair_joint.items() if jj == j and ab in touching]) for j in range(len(seams))}
        got = {jt.get('id'): sorted(jt.get('pairs') or []) for jt in v2.get('joints') or []}
        for j in range(len(seams)):
            if got.get(j) != want_pairs[j]:
                probs.append(f'destruct v2: joint {j} (v1 seam {j}) should part segments {want_pairs[j]}, the payload lists {got.get(j)}')
            for a, b in want_pairs[j]:
                if (j, a, b) not in listed or (j, b, a) not in listed:
                    probs.append(f'destruct v2: joint {j} between segments {a} and {b} has no joint face pair')
        xr = []
        for s in range(nseg):
            X = np.concatenate([t.reshape(-1, 3) for t in seg_tris.get(s, []) if len(t)] or [np.zeros((1, 3))])
            xr.append([float(X[:, 0].min()), float(X[:, 0].max())])
        allx = np.concatenate([t.reshape(-1, 3)[:, 0] for t, _, _ in labelled])
        want_legal = {tuple(c) for c in legal_sets(len(seams), nseg, pair_joint, touching, xr, float(allx.max() - allx.min()))}
        got_legal = {tuple(c) for c in legal} if isinstance(legal, list) else set()
        if () not in got_legal: probs.append('destruct v2: the legal joint list does not include "no joint open"')
        extra = sorted(got_legal - want_legal); miss = sorted(want_legal - got_legal)
        if extra: probs.append(f'destruct v2: the legal list allows {[list(c) for c in extra]}, which leave more than {MAX_PIECES} pieces or a piece under {MIN_PIECE} of the length')
        if miss: probs.append(f'destruct v2: the legal list misses {[list(c) for c in miss]}')
    # rooms sit inside the hull
    hull = next((pr for pr in mesh['primitives'] if 'material' in pr and mats[pr['material']].get('name') == code + '_hull'), None)
    HP = read(g, blob, hull['attributes']['POSITION']).astype(np.float64) if hull else None
    if hull is not None:
        HI = read(g, blob, hull['indices']).reshape(-1, 3).astype(np.int64) if 'indices' in hull else np.arange(len(HP)).reshape(-1, 3)
        HT = HP[HI]
        bounds = _triangle_bounds(HT)
    rooms = v2.get('rooms') or []
    if not rooms: probs.append('destruct v2: no room boxes (a death needs to know what each piece holds)')
    if HP is not None:
        hlo, hhi = HP.min(0), HP.max(0); Lx = hhi[0] - hlo[0]; tol = .01 * Lx
        for r in rooms:
            a, b = np.array(r.get('lo', [0] * 3), float), np.array(r.get('hi', [0] * 3), float)
            if not (a < b).all() or not r.get('kind') or not 0 <= int(r.get('segment', -1)) < nseg:
                probs.append(f'destruct v2: room {r.get("name")} is malformed (box, kind or segment)'); continue
            want_role = room_role(r['kind'], r.get('name', ''))
            if r.get('role') != want_role:
                probs.append(f'destruct v2: room {r["name"]} says role {r.get("role")}, expected {want_role} for {r["kind"]}')
            c = (a + b) / 2
            # Artoo on PR 2407: ownership is recomputed from the box and the seams, so a room stamped with another valid
            # segment (a magazine on the wrong wreck piece) fails here, before any game reader trusts it
            if seams and all('bits' in sg for sg in segs):
                sig_id = {tuple(int(v) for v in sg['bits']): int(sg['id']) for sg in segs}
                corners = np.array([[x, y, z] for x in (a[0], b[0]) for y in (a[1], b[1]) for z in (a[2], b[2])])
                want_seg = sig_id.get(tuple(int(v) for v in signature([c], seams)[0]), -1)
                want_spans = sorted({sig_id.get(tuple(int(v) for v in bb), -1) for bb in signature(corners, seams)} - {-1})
                if int(r.get('segment', -1)) != want_seg:
                    probs.append(f'destruct v2: room {r["name"]} says segment {r.get("segment")}, but its centre lies in segment {want_seg}')
                if sorted(int(v) for v in (r.get('spans') or [])) != want_spans:
                    probs.append(f'destruct v2: room {r["name"]} spans {r.get("spans")}, but its corners lie in {want_spans}')
            if (a < hlo - tol).any() or (b > hhi + tol).any(): probs.append(f'destruct v2: room {r["name"]} reaches outside the hull\'s box'); continue
            # Artoo on PR 2407: the room's volume against the real shell, not a box: its centre and its corners (pulled 5
            # percent in, as a room touches the liner) must each see the hull's own skin along all six axis rays, so a room
            # under an opening or past a taper fails
            pts = [c] + [c + .95 * (np.array(q) - c) for q in ((x, y, z) for x in (a[0], b[0]) for y in (a[1], b[1]) for z in (a[2], b[2]))]
            open_dirs = [d for q in pts for d in unenclosed(HT, q, bounds)]
            if open_dirs: probs.append(f'destruct v2: room {r["name"]} sits outside the hull: {len(open_dirs)} of its 54 rays from centre and corners reach open space ({open_dirs[0]})')
    notes.append(f'destruct v2: {nseg} segments, {len(v2.get("joints") or [])} joints, {len(faces)} joint faces, {len(rooms)} rooms, '
                 f'{len(legal or [])} legal joint combinations, {tri_total} labelled triangles')
    return probs, notes
