# Ship recipe, stage 7: prove the destruct v2 payload and its check (issue 2404) without Blender or the PC. It builds the
# contract selftest's small ship (tools/recipe/contract_selftest.py: the real C15s_23 ship json and its Godot weapon list), gives
# it a finely cut box hull, a liner, two rooms, a machine and two transverse seams, writes v2 into it with the same code stage 7
# runs (destruct_v2.apply), and runs check_export.py on each copy:
#   v1_only        the ship as today, switch off, no v2                          must PASS (checked exactly as before)
#   good_v2        v2 written, switch on                                          must PASS
#   missing_label  one surface's segment label (TEXCOORD_2) taken off            must FAIL (no segment label)
#   mixed_label    one vertex of one triangle relabelled                          must FAIL (mixes two segment labels)
#   unpaired_joint one joint face node removed from the glb and the payload       must FAIL (unpaired)
#   room_outside   a room box moved past the bow                                  must FAIL (outside the hull)
#   machine_split  the machine's triangles relabelled to another segment          must FAIL (machine is split)
#   drop_joint     joint 0 dropped whole (both faces, their nodes and its pair)   must FAIL (segments meet, joint does not list them)
#   bad_legal      the bow segment's extent shrunk: listed combinations break      must FAIL (legal list disagrees with the rule)
#                  the 3-piece / 0.15 L rule
#   switch_no_v2   the switch on, no v2 in the export                             must FAIL (switch and payload disagree)
#   v2_no_switch   v2 in the export, the switch off                               must FAIL (switch and payload disagree)
# It also checks the payload itself: three segments bow first, two joints with one pair each, all four joint combinations
# legal, the machine and both rooms owned by the right segment, and a level (longitudinal) seam splitting only inside its span.
# usage: python destruct_v2_selftest.py        (exit 0 when every case behaves; SKIP and exit 0 when numpy is not installed)
import os, sys, json, struct, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
try:
    import numpy as np
except ImportError:
    print('SKIP destruct v2 selftest: numpy is not installed here (check_export.py needs it; CI and stage 7 have it)'); sys.exit(0)
import contract_selftest as CS, check_export as CE, destruct_v2 as D2

SHIPJ = os.path.join(HERE, 'ships', 'C15s_23.json')
SEAMS = [dict(p=[.15, 0, 0], n=[1, 0, 0]), dict(p=[-.2, 0, 0], n=[1, 0, 0], path=[[-.22, -.25], [-.18, .25]])]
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


def main():
    ship = json.load(open(SHIPJ)); tmp = tempfile.mkdtemp(prefix='destruct-v2-selftest-'); bad = 0
    def say(ok, what, txt=''):
        nonlocal bad
        bad += not ok; print(('ok  ' if ok else 'WRONG'), what)
        if not ok and txt: print(txt)
    try:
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
        say(rc == 0 and 'destruct v2: 3 segments' in txt, 'good_v2: v2 written, the switch on, passes', txt)
        segs = v2['segments']
        say(len(segs) == 3 and segs[0]['x'][1] > segs[1]['x'][1] > segs[2]['x'][1], 'three segments, bow first')
        say([j['pairs'] for j in v2['joints']] == [[[0, 1]], [[1, 2]]], f'two joints, one pair each ({[j["pairs"] for j in v2["joints"]]})')
        say(sorted(map(tuple, v2['legal'])) == [(), (0,), (0, 1), (1,)], f'all four joint combinations legal ({v2["legal"]})')
        say(len(v2['joint_faces']) == 4, f'four joint faces, two per joint ({len(v2["joint_faces"])})')
        say(v2['owners']['machines'] == {'gun_deck': 1}, f'the machine rides with the middle piece ({v2["owners"]["machines"]})')
        rr = {r['name']: (r['role'], r['segment']) for r in v2['rooms']}
        say(rr == {'mag_fwd': ('magazine', 0), 'core': ('core', 1)}, f'rooms: kind, role and segment ({rr})')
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
        def split_machine(g, blob):
            # relabel every triangle inside the machine box (the part surface) to segment 0, keeping ranges consistent
            pr = g['meshes'][g['nodes'][0]['mesh']]['primitives'][1]; a = g['accessors'][pr['attributes']['TEXCOORD_2']]
            o = g['bufferViews'][a['bufferView']].get('byteOffset', 0) + a.get('byteOffset', 0); b = bytearray(blob)
            for k in range(a['count']): struct.pack_into('<f', b, o + 8 * k, 0.0)
            for r in root_con(g)['v2']['ranges']:
                if r['surface'] == code + '_parts': n = sum(c for _, _, c in r['ranges']); r['ranges'] = [[0, 0, n]]
            return bytes(b)
        def drop_joint(g, blob):
            # joint 0 dropped whole: both its faces, their nodes and its pair (Artoo on aef411dd)
            v2 = root_con(g)['v2']; gone = [f for f in v2['joint_faces'] if f['joint'] == 0]
            v2['joint_faces'] = [f for f in v2['joint_faces'] if f['joint'] != 0]; v2['joints'][0]['pairs'] = []
            for f in gone:
                i = next(i for i, n in enumerate(g['nodes']) if n.get('name') == f['node'])
                g['nodes'][0]['children'].remove(i); g['nodes'][i] = dict(name='x_removed')
        def bad_legal(g, blob):
            # the bow segment's recorded extent shrunk under MIN_PIECE: opening joint 0 alone is no longer legal, yet still listed
            seg0 = root_con(g)['v2']['segments'][0]; seg0['x'] = [seg0['x'][1] - .05, seg0['x'][1]]
        def no_v2(g, blob): root_con(g).pop('v2')
        case('missing_label', sj_on, drop_label, 'have no segment label')
        case('mixed_label', sj_on, mix_label, 'mix two segment labels')
        case('unpaired_joint', sj_on, unpair, 'is unpaired')
        case('room_outside', sj_on, room_out, 'outside the hull')
        case('machine_split', sj_on, split_machine, 'is split')
        case('drop_joint', sj_on, drop_joint, 'but the joint does not list them')
        case('bad_legal', sj_on, bad_legal, 'disagrees with the rule')
        case('switch_no_v2', sj_on, no_v2, 'has no voidsworn_destruct.v2')
        case('v2_no_switch', sj_off, lambda g, b: None, 'does not switch it on')
        print('PASS destruct v2: the payload and its check are proved on the fixture ship' if not bad else f'FAIL {bad} case(s) did not behave')
        return 0 if not bad else 1
    finally:
        if bad: print('Scratch retained:', tmp)
        else: shutil.rmtree(tmp, ignore_errors=True)


if __name__ == '__main__':
    sys.exit(main())
