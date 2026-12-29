# Ship recipe, stage 7: prove the destruct v2 payload and its check (issue 2404) without Blender or the PC. It builds the
# contract selftest's small ship (tools/recipe/contract_selftest.py: the real C15s_23 ship json and its Godot weapon list), gives
# it a finely cut box hull, a liner, two rooms, a machine and three transverse seams, writes v2 into it with the same code stage 7
# runs (destruct_v2.apply), and runs check_export.py on each copy:
#   v1_only        the ship as today, switch off, no v2                          must PASS (checked exactly as before)
#   good_v2        v2 written, switch on                                          must PASS
#   missing_label  one surface's segment label (TEXCOORD_2) taken off            must FAIL (no segment label)
#   mixed_label    one vertex of one triangle relabelled                          must FAIL (mixes two segment labels)
#   unpaired_joint one joint face node removed from the glb and the payload       must FAIL (unpaired)
#   room_outside   a room box moved past the bow                                  must FAIL (outside the hull)
#   machine_split  the machine's triangles relabelled to another segment          must FAIL (machine is split)
#   joint_dropped  a whole joint removed: both faces and its pair (Artoo)         must FAIL (joint re-derived from the seams)
#   legal_disallowed a joint set that leaves a sliver piece listed as legal         must FAIL (legal sets re-derived)
#   limits_lowered the same set listed, with the payload's min_piece, max_pieces    must FAIL (the check uses its own fixed
#                  and segment extents changed to allow it                          limits and the labelled triangles' extents)
#   room_under_hole a room inside the hull's box under a hole cut in the deck      must FAIL (a ray from it reaches open space)
#   switch_no_v2   the switch on, no v2 in the export                             must FAIL (switch and payload disagree)
#   v2_no_switch   v2 in the export, the switch off                               must FAIL (switch and payload disagree)
# It also checks the payload itself: four segments bow first, three joints with one pair each, the four joint sets that
# never open the bow sliver legal, the machine and both rooms owned by the right segment, and a level (longitudinal) seam splitting only inside its span.
# usage: python destruct_v2_selftest.py        (exit 0 when every case behaves; SKIP and exit 0 when numpy is not installed)
import ast, gzip, os, sys, json, struct, shutil, tempfile, subprocess
from pathlib import Path
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
try:
    import numpy as np
except ImportError:
    print('SKIP destruct v2 selftest: numpy is not installed here (check_export.py needs it; CI and stage 7 have it)'); sys.exit(0)
import contract_selftest as CS, check_export as CE, destruct_v2 as D2

SHIPJ = os.path.join(HERE, 'ships', 'C15s_23.json')
SEAMS = [dict(p=[.15, 0, 0], n=[1, 0, 0]), dict(p=[-.2, 0, 0], n=[1, 0, 0], path=[[-.22, -.25], [-.18, .25]]),
         dict(p=[.42, 0, 0], n=[1, 0, 0])]      # the third leaves a bow sliver under 0.15 of the length: opening it is never legal
ROOMS = [dict(name='mag_fwd', kind='magazine', lo=[.25, -.05, -.1], hi=[.4, .05, .1]),
         dict(name='core', kind='core.001', lo=[-.1, -.05, -.08], hi=[.05, .05, .08])]


def grid_box(x0, x1, y0, y1, z0, z1, n=(20, 4, 8), inward=False):
    """a closed box cut into near-square quads, faces out (in when inward)"""
    V, F = [], []
    def face(o, u, v, nu, nv):
        base = len(V)
        for i in range(nu + 1):
            for j in range(nv + 1): V.append([o[k] + u[k] * i / nu + v[k] * j / nv for k in range(3)])
        for i in range(nu):
            for j in range(nv):
                a = base + i * (nv + 1) + j; b = a + nv + 1
                F.extend([(a, b, b + 1), (a, b + 1, a + 1)] if not inward else [(a, b + 1, b), (a, a + 1, b + 1)])
    dx, dy, dz = x1 - x0, y1 - y0, z1 - z0; nx, ny, nz = n
    face([x0, y0, z0], [dx, 0, 0], [0, 0, dz], nx, nz)        # bottom (-y)
    face([x0, y1, z0], [0, 0, dz], [dx, 0, 0], nz, nx)        # top (+y)
    face([x0, y0, z0], [0, dy, 0], [dx, 0, 0], ny, nx)        # -z side
    face([x0, y0, z1], [dx, 0, 0], [0, dy, 0], nx, ny)        # +z side
    face([x0, y0, z0], [0, 0, dz], [0, dy, 0], nz, ny)        # stern (-x)
    face([x1, y0, z0], [0, dy, 0], [0, 0, dz], ny, nz)        # bow (+x)
    # each face's winding above is outward for a right-handed frame; the check needs no particular winding, the strip
    # orientation is set from the seam normal
    return V, F


def brute_unenclosed(T, p):
    """Original six rays, with no bounding box filter."""
    A, B, C = T[:, 0], T[:, 1], T[:, 2]
    out = []
    for ax, name in enumerate('xyz'):
        u, v = [k for k in range(3) if k != ax]
        bu, bv = B[:, u] - A[:, u], B[:, v] - A[:, v]
        cu, cv = C[:, u] - A[:, u], C[:, v] - A[:, v]
        pu, pv = p[u] - A[:, u], p[v] - A[:, v]
        d = bu * cv - cu * bv
        ok = np.abs(d) > 1e-14
        dd = np.where(ok, d, 1)
        w1, w2 = (pu * cv - cu * pv) / dd, (bu * pv - pu * bv) / dd
        hit = ok & (w1 >= 0) & (w2 >= 0) & (w1 + w2 <= 1)
        at = A[hit, ax] + w1[hit] * (B[hit, ax] - A[hit, ax]) + w2[hit] * (C[hit, ax] - A[hit, ax])
        if not (at > p[ax]).any(): out.append('+' + name)
        if not (at < p[ax]).any(): out.append('-' + name)
    return out


def enclosure_checks(say):
    vertices, faces = grid_box(-1, 1, -1, 1, -1, 1, (2, 2, 2))
    box = np.array(vertices)[np.array(faces)]
    opened = box[~(box[:, :, 1] == 1).all(axis=1)]
    points = [(0, 0, 0), (.3, 0, -.1), (1, 0, 0), (1, 1, 0), (-1, 1, 1), (0, 2, 0)]
    for name, triangles in [('closed', box), ('open', opened), ('degenerate', np.zeros((1, 3, 3))), ('empty', box[:0])]:
        for p in points:
            want = brute_unenclosed(triangles, p)
            got = D2.unenclosed(triangles, p)
            if want != got:
                say(False, f'{name} at {p}: expected {want}, got {got}')
                break
        else:
            say(True, f'{name} hull matches brute force at interior, face, edge, corner and outside points')

    # Short local triangles, like a tessellated hull. Include both hits and misses.
    rng = np.random.default_rng(4884)
    dense = rng.uniform(-1, 1, (150_000, 1, 3)) + rng.uniform(-.004, .004, (150_000, 3, 3))
    probes = rng.uniform(-.9, .9, (9, 3))

    class _CountedTriangles:
        def __init__(self, arr):
            self._arr = arr
            self.tested = 0
            self.dtype = arr.dtype
            self.shape = arr.shape

        def __len__(self):
            return len(self._arr)

        def __getitem__(self, idx):
            sub = self._arr[idx]
            self.tested += len(sub)
            return sub

    bounds = D2._triangle_bounds(dense)
    lo, hi = bounds
    say(lo.shape == (3, len(dense)) and hi.shape == (3, len(dense))
        and lo.flags['C_CONTIGUOUS'] and hi.flags['C_CONTIGUOUS']
        and np.array_equal(lo, dense.min(axis=1).T) and np.array_equal(hi, dense.max(axis=1).T),
        'triangle bounds are contiguous per-axis extrema')

    wants = [brute_unenclosed(dense, p) for p in probes]
    counted = _CountedTriangles(dense)
    bounds_calls = 0
    orig_bounds = D2._triangle_bounds

    def _counting_bounds(T):
        nonlocal bounds_calls
        bounds_calls += 1
        return orig_bounds(T)

    D2._triangle_bounds = _counting_bounds
    try:
        shared_ok = True
        hit_probes = 0
        miss_probes = 0
        for p, want in zip(probes, wants):
            got = D2.unenclosed(counted, p, bounds)
            if want != got:
                say(False, f'dense rays at {p}: expected {want}, got {got} with shared bounds')
                shared_ok = False
                break
            hit_probes += len(got) < 6
            miss_probes += len(got) == 6
        if shared_ok:
            say(hit_probes > 0 and miss_probes > 0,
                f'dense rays match brute force with shared bounds ({hit_probes} hit, {miss_probes} miss probes)')
        say(bounds_calls == 0, f'shared bounds reused without recomputation ({bounds_calls} rebuilds)')
        fresh_ok = all(want == D2.unenclosed(dense, p) for p, want in zip(probes, wants))
        say(fresh_ok and bounds_calls == len(probes),
            f'fresh bounds match brute force across all {len(probes)} probes ({bounds_calls} builds)')
    finally:
        D2._triangle_bounds = orig_bounds

    brute_evals = len(probes) * 3 * len(dense)
    say(0 < counted.tested * 1000 < brute_evals,
        f'dense enclosure culls candidates ({counted.tested} tested vs {brute_evals} brute-force evals)')


def build(d, code):
    """the contract selftest ship with a cut-up hull, a liner, rooms and a machine; returns (g, blob)"""
    g, blob = CE.read_glb(os.path.join(d, code + '.glb'))
    nodes = g['nodes']; con = nodes[0]['extras']['voidsworn_destruct']
    con['seams'] = SEAMS
    con['interior_materials'] = [code + '_inside_0', code + '_inside_skin', code + '_inside_1']
    con['machines'] = [dict(name='gun_deck', kind='casemate', lo=[-.10, .14, -.08], hi=[.10, .16, .08])]
    mats = g['materials']; mats += [dict(name=code + '_inside_skin'), dict(name=code + '_inside_1')]
    W = D2.Writer(g, blob)
    mesh = g['meshes'][nodes[0]['mesh']]
    def prim(V, F, mat):
        V = np.array(V, np.float32); F = np.array(F, np.uint32).reshape(-1)
        nrm = np.zeros_like(V); T = V[F.reshape(-1, 3)]; fn = np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0])
        for k in range(3): np.add.at(nrm, F.reshape(-1, 3)[:, k], fn)
        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-12)
        return dict(attributes=dict(POSITION=W.add(V, 5126, 'VEC3', 34962, minmax=True), NORMAL=W.add(nrm, 5126, 'VEC3', 34962)),
                    indices=W.add(F, 5125, 'SCALAR', 34963), material=mat)
    hv, hf = grid_box(-.5, .5, -.08, .08, -.25, .25)
    lv, lf = grid_box(-.485, .485, -.065, .065, -.235, .235, inward=True)
    rv, rf = CS.box(*[v for ab in zip(ROOMS[0]['lo'], ROOMS[0]['hi']) for v in ab])
    mesh['primitives'][0] = prim(hv, hf, 0)
    mesh['primitives'].append(prim(lv, lf, len(mats) - 2))
    mesh['primitives'].append(prim(rv, rf, len(mats) - 1))
    return g, D2.compact(g, bytes(W.blob))


def put(d, code, g, blob):
    js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4); blob = blob + b'\0' * (-len(blob) % 4)
    g['buffers'][0]['byteLength'] = len(blob); js = json.dumps(g, separators=(',', ':')).encode(); js += b' ' * (-len(js) % 4)
    with open(os.path.join(d, code + '.glb'), 'wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 12 + 8 + len(js) + 8 + len(blob)))
        f.write(struct.pack('<I4s', len(js), b'JSON')); f.write(js); f.write(struct.pack('<I4s', len(blob), b'BIN\0')); f.write(blob)


def check(shipj, d):
    r = subprocess.run([sys.executable, os.path.join(HERE, 'check_export.py'), shipj, d, 'unbaked=1'], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def godot_fixture(dest):
    """Synthetic cloud fixture, built with the same pure exporter as stage 7."""
    with tempfile.TemporaryDirectory(prefix='destruct-v2-godot-') as d:
        code = CS.build(json.load(open(SHIPJ)), d)
        g, blob = build(d, code)
        blob, _ = D2.apply(g, blob, code, ROOMS)
        put(d, code, g, blob)
        raw = Path(d, code + '.glb').read_bytes()
        Path(dest).write_bytes(gzip.compress(raw, mtime=0))


def sheet_rooms():
    """Audit literal kinds and machinery names in every sheet, including recipes using room helpers."""
    blender = Path(HERE).parents[0] / 'blender'
    paths = sorted((blender / 'build_sheets' / 'ships').rglob('*.py'))
    paths += [blender / 'kits' / 'ithar' / 'rooms.py']
    kinds, machinery = set(), set()
    for path in paths:
        for n in ast.walk(ast.parse(path.read_text(encoding='utf-8-sig'))):
            if isinstance(n, ast.Call):
                fn = n.func.attr if isinstance(n.func, ast.Attribute) else n.func.id if isinstance(n.func, ast.Name) else ''
                if fn not in ('room', 'place', 'craft_room') and not fn.endswith('_room'):
                    continue
                if fn == 'craft_room':
                    args = n.args[2:]
                else:
                    args = n.args
                named = {kw.arg: kw.value for kw in n.keywords}
                kind_arg = args[1] if len(args) >= 2 else named.get('kind')
                if not isinstance(kind_arg, ast.Constant) or not isinstance(kind_arg.value, str):
                    continue
                kind = kind_arg.value
                kinds.add(kind)
                if kind != 'machinery':
                    continue
                name = args[0] if args else named.get('name', named.get('nm'))
                if isinstance(name, ast.Constant) and isinstance(name.value, str):
                    machinery.add(name.value)
                elif (isinstance(name, ast.BinOp) and isinstance(name.op, ast.Add)
                      and isinstance(name.left, ast.Constant) and str(name.left.value).endswith('_')
                      and isinstance(name.right, ast.Name) and name.right.id == 'suffix'):
                    machinery.update(name.left.value + side for side in ('p', 's'))
                else:
                    raise ValueError(f'{path.name}:{n.lineno}: machinery room name needs an explicit audit')
    return kinds, machinery


def main():
    ship = json.load(open(SHIPJ)); tmp = tempfile.mkdtemp(prefix='destruct-v2-selftest-'); bad = 0
    def say(ok, what, txt=''):
        nonlocal bad
        bad += not ok; print(('ok  ' if ok else 'WRONG'), what)
        if not ok and txt: print(txt)
    try:
        enclosure_checks(say)
        special = dict(gland='magazine', vat='core', brood='hangar', ganglion='crew', gallery='crew',
                       hcorr='crew', archive='crew', engroom='engine', magazine='magazine')
        say(all(D2.room_role(kind + '.001') == role for kind, role in special.items()),
            'faction role aliases keep their duties after Blender numeric suffixes')
        roles = dict(ion_capacitors='magazine', rail_stores_s='engine', grabber_rams='other', fuel='engine',
                     cannon_room='magazine', relay_core='core', ion_feed='magazine', phase_coils='engine',
                     shell_hoist_p='magazine', gw_machineryp_01='magazine', gw_machinery_bow_01='magazine')
        say(all(D2.room_role('machinery', name + '.001') == role for name, role in roles.items()),
            'machinery trim keeps the room duty after side tags and Blender numeric suffixes')
        kinds, machinery = sheet_rooms()
        missing = kinds - D2.ROOM_ROLE.keys()
        say(not missing, 'every authored room kind has an explicit role or an intentional other (%s)' % sorted(missing))
        missing = {name for name in machinery if D2.machinery_room_key(name) not in D2.MACHINERY_ROOM_ROLE}
        say(not missing, 'all %d machinery names in the sheets are classified (%s)' % (len(machinery), sorted(missing)))
        # the seam signature on its own: a level seam splits only inside its span
        lv = dict(p=[0, .02, 0], n=[0, 1, 0], span=[-.1, .3])
        b = D2.signature([[0, .05, 0], [0, -.05, 0], [.4, .05, 0]], [lv])[:, 0].tolist()
        say(b == [1, 0, 0], f'a level seam marks above its span only ({b})')
        k = D2.signature([[-.21, 0, -.25], [-.19, 0, -.25], [-.21, 0, .25], [-.19, 0, .25]], [SEAMS[1]])[:, 0].tolist()
        say(k == [1, 1, 0, 0], f'a kinked seam follows its path across the beam ({k})')

        base = os.path.join(tmp, 'base'); os.makedirs(base); code = CS.build(ship, base)
        g, blob = build(base, code); put(base, code, g, blob)
        off = dict(ship); off.pop('destruct_v2', None); on = dict(ship, destruct_v2=True)
        sj_off = os.path.join(tmp, 'ship_off.json'); sj_on = os.path.join(tmp, 'ship_on.json')
        json.dump(off, open(sj_off, 'w')); json.dump(on, open(sj_on, 'w'))
        rc, txt = check(sj_off, base)
        say(rc == 0 and 'destruct v2:' not in txt, 'v1_only: a v1 ship with the switch off passes, no v2 lines', txt)

        good = os.path.join(tmp, 'good'); shutil.copytree(base, good)
        g, blob = CE.read_glb(os.path.join(good, code + '.glb'))
        blob, v2 = D2.apply(g, blob, code, ROOMS); put(good, code, g, blob)
        rc, txt = check(sj_on, good)
        say(rc == 0 and 'destruct v2: 4 segments' in txt, 'good_v2: v2 written, the switch on, passes', txt)
        segs = v2['segments']
        say(len(segs) == 4 and all(segs[k]['x'][1] > segs[k + 1]['x'][1] for k in range(3)), 'four segments, bow first')
        say([j['pairs'] for j in v2['joints']] == [[[1, 2]], [[2, 3]], [[0, 1]]], f'three joints, one pair each ({[j["pairs"] for j in v2["joints"]]})')
        say(sorted(map(tuple, v2['legal'])) == [(), (0,), (0, 1), (1,)], f'four legal joint sets, none opening the sliver joint ({v2["legal"]})')
        say(len(v2['joint_faces']) == 6, f'six joint faces, two per joint ({len(v2["joint_faces"])})')
        nodes = {n['name']: n for n in g['nodes']}
        for face in v2['joint_faces']:
            mesh = nodes[face['node']]['mesh']
            bands = D2.read(g, blob, g['meshes'][mesh]['primitives'][0]['attributes']['COLOR_0'])
            say(set(bands[:, 1]) == {0.0, 1.0}, f'{face["node"]} has a hot rim and a cold inner edge')
        say(v2['owners']['machines'] == {'gun_deck': 2}, f'the machine rides with the middle piece ({v2["owners"]["machines"]})')
        rr = {r['name']: (r['role'], r['segment']) for r in v2['rooms']}
        say(rr == {'mag_fwd': ('magazine', 1), 'core': ('core', 2)}, f'rooms: kind, role and segment ({rr})')
        say(abs(sum(s['mass'] for s in segs) - 1) < 1e-3, 'masses add up to 1')
        say(all(n.startswith(('turret_', 'door_')) for n in {**v2['owners']['turrets'], **v2['owners']['doors']}), 'turret owners recorded')

        def case(name, shipj, mutate, want):
            d = os.path.join(tmp, name); shutil.copytree(good, d)
            g, blob = CE.read_glb(os.path.join(d, code + '.glb')); blob = mutate(g, blob) or blob; put(d, code, g, blob)
            rc, txt = check(shipj, d)
            say(rc != 0 and want in txt, f'{name}: the check refused it ({want!r})', txt)
        def root_con(g): return g['nodes'][0]['extras']['voidsworn_destruct']
        def drop_label(g, blob): g['meshes'][g['nodes'][0]['mesh']]['primitives'][1]['attributes'].pop('TEXCOORD_2')
        def mix_label(g, blob):
            pr = g['meshes'][g['nodes'][0]['mesh']]['primitives'][0]; a = g['accessors'][pr['attributes']['TEXCOORD_2']]
            I = D2.read(g, blob, pr['indices']).reshape(-1)
            o = g['bufferViews'][a['bufferView']].get('byteOffset', 0) + a.get('byteOffset', 0) + 8 * int(I[0])
            b = bytearray(blob); old = struct.unpack_from('<f', b, o)[0]; struct.pack_into('<f', b, o, 2.0 if old != 2.0 else 0.0); return bytes(b)
        def unpair(g, blob):
            con = root_con(g); f = con['v2']['joint_faces'].pop(0)
            i = next(i for i, n in enumerate(g['nodes']) if n.get('name') == f['node'])
            g['nodes'][0]['children'].remove(i); g['nodes'][i] = dict(name='x_removed')
        def room_out(g, blob):
            r = root_con(g)['v2']['rooms'][0]; r['lo'] = [.6, -.05, -.1]; r['hi'] = [.7, .05, .1]
        def room_role_lost(g, blob):
            root_con(g)['v2']['rooms'][0]['role'] = 'other'
        def split_machine(g, blob):
            # relabel every triangle inside the machine box (the part surface) to segment 0, keeping ranges consistent
            pr = g['meshes'][g['nodes'][0]['mesh']]['primitives'][1]; a = g['accessors'][pr['attributes']['TEXCOORD_2']]
            o = g['bufferViews'][a['bufferView']].get('byteOffset', 0) + a.get('byteOffset', 0); b = bytearray(blob)
            for k in range(a['count']): struct.pack_into('<f', b, o + 8 * k, 0.0)
            for r in root_con(g)['v2']['ranges']:
                if r['surface'] == code + '_parts': n = sum(c for _, _, c in r['ranges']); r['ranges'] = [[0, 0, n]]
            return bytes(b)
        def drop_joint(g, blob):     # Artoo on PR 2407: a whole joint gone, both faces and its pair, the payload consistent
            v2 = root_con(g)['v2']
            for f in [f for f in v2['joint_faces'] if f['joint'] == 0]:
                v2['joint_faces'].remove(f); i = next(i for i, n in enumerate(g['nodes']) if n.get('name') == f['node'])
                g['nodes'][0]['children'].remove(i); g['nodes'][i] = dict(name='x_removed')
            v2['joints'][0]['pairs'] = []
        def bad_legal(g, blob): root_con(g)['v2']['legal'].append([2])      # opens the bow sliver
        def lowered_limits(g, blob):      # Artoo on 8b1155bb: the payload lowers its own limits and stretches its extents too
            v2 = root_con(g)['v2']; v2['legal'].append([2]); v2['min_piece'] = 0.01; v2['max_pieces'] = 9
            for sg in v2['segments']: sg['x'] = [-1.0, 1.0]
        def room_open(g, blob):       # Artoo on PR 2407: a room inside the hull's box, under a hole cut in the deck above it
            r = root_con(g)['v2']['rooms'][0]; a, b = np.array(r['lo']), np.array(r['hi'])
            pr = g['meshes'][g['nodes'][0]['mesh']]['primitives'][0]
            P = D2.read(g, blob, pr['attributes']['POSITION']); I = D2.read(g, blob, pr['indices']).reshape(-1, 3); T = P[I]
            C = T.mean(1); hole = (C[:, 1] > .079) & (C[:, 0] > a[0] - .05) & (C[:, 0] < b[0] + .05) & (C[:, 2] > a[2] - .05) & (C[:, 2] < b[2] + .05)
            keep = I[~hole].reshape(-1).astype(np.uint32); W = D2.Writer(g, blob)
            pr['indices'] = W.add(keep, 5125, 'SCALAR', 34963)
            for rg in root_con(g)['v2']['ranges']:      # the ranges follow, so the hole is the only problem
                if rg['surface'] == code + '_hull':
                    ts = np.round(D2.read(g, blob, pr['attributes']['TEXCOORD_2'])[:, 0][keep.reshape(-1, 3)[:, 0]]).astype(int)
                    rg['ranges'] = []; t0 = 0
                    for sv in range(4):
                        n = int((ts == sv).sum())
                        if n: rg['ranges'].append([sv, t0, n]); t0 += n
                    order = np.argsort(ts, kind='stable'); pr['indices'] = W.add(keep.reshape(-1, 3)[order].reshape(-1), 5125, 'SCALAR', 34963)
            return D2.compact(g, bytes(W.blob))
        def room_wrong_seg(g, blob):  # Artoo on PR 2407: another valid segment stamped on a room, the box unmoved
            v2 = root_con(g)['v2']; r = v2['rooms'][0]; r['segment'] = (int(r['segment']) + 1) % len(v2['segments'])
        def room_wrong_spans(g, blob):
            v2 = root_con(g)['v2']; r = v2['rooms'][0]; r['spans'] = sorted(set(r.get('spans') or []) | {(int(r['segment']) + 1) % len(v2['segments'])})
        def no_v2(g, blob): root_con(g).pop('v2')
        case('missing_label', sj_on, drop_label, 'have no segment label')
        case('mixed_label', sj_on, mix_label, 'mix two segment labels')
        case('unpaired_joint', sj_on, unpair, 'is unpaired')
        case('room_outside', sj_on, room_out, 'outside the hull')
        case('room_role_lost', sj_on, room_role_lost, 'expected magazine for magazine')
        case('machine_split', sj_on, split_machine, 'is split')
        case('joint_dropped', sj_on, drop_joint, 'joint 0 (v1 seam 0) should part segments')
        case('legal_disallowed', sj_on, bad_legal, 'the legal list allows [[2]]')
        case('limits_lowered', sj_on, lowered_limits, 'the legal list allows [[2]]')
        case('room_under_hole', sj_on, room_open, 'reach open space')
        case('room_wrong_segment', sj_on, room_wrong_seg, 'but its centre lies in segment')
        case('room_wrong_spans', sj_on, room_wrong_spans, 'but its corners lie in')
        case('switch_no_v2', sj_on, no_v2, 'has no voidsworn_destruct.v2')
        case('v2_no_switch', sj_off, lambda g, b: None, 'does not switch it on')
        print('PASS destruct v2: the payload and its check are proved on the fixture ship' if not bad else f'FAIL {bad} case(s) did not behave')
        return 0 if not bad else 1
    finally:
        if bad: print('Scratch retained:', tmp)
        else: shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--godot-fixture':
        godot_fixture(sys.argv[2])
    else:
        sys.exit(main())
