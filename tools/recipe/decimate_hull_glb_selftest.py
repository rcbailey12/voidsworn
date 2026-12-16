"""Prove decimate_hull_glb.py (issue 4043 pass 3B) on a synthetic ship glb, in a temporary folder only.

  blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb_selftest.py

The ship: a closed capped cylinder hull (flat caps, so a hard normal crease and three UV islands) over the cap, a small parts
primitive under it, an interior primitive over it, hard point and turret nodes with extras, a voidsworn_destruct block and
external image files beside the glb. Cases:
  pass           decimates only the hull to the cap; every other accessor, node, extra, material and image URI is
                 identical; siblings are byte copies; the hull stays closed; cap corners keep their flat normals
  interiors      --inside-ratio 0.5 also halves the interior primitive (it stays untouched by default) and keeps
                 every rim point of its open tube bit for bit (rims meet other primitives)
  in_place       --out the source folder                                     must FAIL (never writes in place)
  node_renamed   a hard point renamed in the output                          must FAIL (JSON changed outside accessors)
  uri_changed    an image URI changed                                        must FAIL (JSON changed outside accessors)
  extras_changed voidsworn_destruct edited                                   must FAIL (JSON changed outside accessors)
  parts_data     one byte of the untouched parts primitive's positions       must FAIL (accessor data changed)
  hull_moved     the decimated hull pushed out 2 percent                     must FAIL (bounding box moved)
  degenerate     one hull triangle collapsed to a repeated index             must FAIL (repeated_index_tris)
  rim_moved      one rim point of the halved interior nudged inward           must FAIL (rim or junction points moved)
"""
import copy
import hashlib
import json
from pathlib import Path
import sys
import tempfile

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import decimate_hull_glb as D  # noqa: E402

FAILS = []


def check(ok, what):
    print(('  ok   ' if ok else '  FAIL ') + what)
    if not ok:
        FAILS.append(what)


def cylinder(rings=120, segs=180, r=0.2, h=1.0, caps=True):
    """A closed capped cylinder along x, split the way an exporter splits it: side and caps have their own vertices."""
    P, N, UV, I = [], [], [], []
    a = np.linspace(0, 2 * np.pi, segs + 1)[:-1]
    xs = np.linspace(-h / 2, h / 2, rings + 1)
    base = 0
    for x in xs:                                        # side: one UV island, the seam column duplicated
        for k in range(segs + 1):
            t = a[k % segs]
            P.append((x, r * np.cos(t), r * np.sin(t)))
            N.append((0, np.cos(t), np.sin(t)))
            UV.append((k / segs * 0.5, (x + h / 2) / h))
    for i in range(rings):
        for k in range(segs):
            v0 = base + i * (segs + 1) + k
            v1, v2, v3 = v0 + 1, v0 + segs + 1, v0 + segs + 2
            I += [v0, v2, v1, v1, v2, v3]
    for side, x in ((-1, -h / 2), (1, h / 2)) if caps else ():   # caps: a fan of rings, flat normal, own UV island
        c0 = len(P)
        cr = 30
        for j in range(cr + 1):
            rr = r * j / cr
            for k in range(segs):
                t = a[k]
                P.append((x, rr * np.cos(t), rr * np.sin(t)))
                N.append((side, 0, 0))
                UV.append((0.55 + (0.2 if side > 0 else 0) + 0.09 * rr / r * np.cos(t),
                           0.5 + 0.45 * rr / r * np.sin(t)))
        for j in range(cr):
            for k in range(segs):
                k1 = (k + 1) % segs
                v0, v1 = c0 + j * segs + k, c0 + j * segs + k1
                v2, v3 = v0 + segs, v1 + segs
                for t3 in ([v0, v2, v1], [v1, v2, v3]):
                    I += (t3 if side > 0 else t3[::-1])
    # the cap's centre ring sits on the axis: its zero-area triangles are dropped, the rest weld to one centre point
    P, N, UV, I = np.array(P, np.float32), np.array(N, np.float32), np.array(UV, np.float32), np.array(I, np.uint32)
    T = I.reshape(-1, 3)
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1)
    return P, N, UV, T[area > 1e-12].ravel().astype(np.uint32)


class Writer:
    def __init__(self):
        self.blob, self.views, self.accs = bytearray(), [], []

    def add(self, arr, ctype, kind, normalized=False, minmax=False):
        self.blob += b'\0' * (-len(self.blob) % 4)
        self.views.append({'buffer': 0, 'byteOffset': len(self.blob), 'byteLength': arr.nbytes})
        self.blob += arr.tobytes()
        a = {'bufferView': len(self.views) - 1, 'componentType': ctype, 'count': len(arr), 'type': kind}
        if normalized:
            a['normalized'] = True
        if minmax:
            a['min'], a['max'] = arr.min(axis=0).tolist(), arr.max(axis=0).tolist()
        self.accs.append(a)
        return len(self.accs) - 1


def prim(w, P, N, UV, I, mat, cvar=False):
    c1 = np.full((len(P), 4), 65535, np.uint16)
    if cvar:
        c1[:, 0] = (np.clip((P[:, 0] + 0.5), 0, 1) * 60000).astype(np.uint16)
    return {'attributes': {'POSITION': w.add(P, 5126, 'VEC3', minmax=True), 'NORMAL': w.add(N, 5126, 'VEC3'),
                           'TEXCOORD_0': w.add(UV, 5126, 'VEC2'),
                           'COLOR_0': w.add(np.full((len(P), 4), 255, np.uint8), 5121, 'VEC4', True),
                           'COLOR_1': w.add(c1, 5123, 'VEC4', True)},
            'indices': w.add(I.reshape(-1, 1), 5125, 'SCALAR'), 'material': mat}


def make_ship(folder):
    w = Writer()
    hull = cylinder()
    box_P = np.array([[x, y, z] for x in (-.05, .05) for y in (.19, .25) for z in (-.05, .05)], np.float32)
    box_I = np.array([0, 1, 3, 0, 3, 2, 4, 6, 7, 4, 7, 5, 0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3], np.uint32)
    box = (box_P, np.tile(np.float32([0, 1, 0]), (8, 1)), np.zeros((8, 2), np.float32), box_I)
    inner = cylinder(rings=40, segs=60, r=0.12, h=0.6, caps=False)   # an open room tube: two rims
    prims = [prim(w, *box, 0), prim(w, *hull, 1, cvar=True), prim(w, *inner, 2)]
    js = {'asset': {'version': '2.0', 'generator': 'selftest', 'extras': {'ship': 'test'}},
          'extensionsUsed': ['KHR_materials_emissive_strength'],
          'scene': 0, 'scenes': [{'nodes': [0, 1, 2], 'extras': {'r209_hp': [1, 2, 3]}}],
          'nodes': [{'name': 'hp_core', 'translation': [0.1, 0, 0], 'extras': {'kind': 'core'}},
                    {'name': 'turret_0', 'rotation': [0, 0.7071068, 0, 0.7071068], 'extras': {'kind': 'turret', 'arc_lo': -90}},
                    {'name': 'T01', 'mesh': 0, 'extras': {'voidsworn_destruct': {'version': 2, 'seams': [[0.1, 0.2]],
                                                                                    'interior_map_means': {'T01_inside_0_base.jpg': [0.5, 0.5, 0.5]}}}}],
          'materials': [{'name': 'T01_parts'}, {'name': 'T01_hull', 'normalTexture': {'index': 0}},
                        {'name': 'T01_inside_0', 'pbrMetallicRoughness': {'baseColorTexture': {'index': 1}}}],
          'meshes': [{'name': 'T01', 'primitives': prims}],
          'textures': [{'source': 0}, {'source': 1}],
          'images': [{'uri': 'T01_normal.png'}, {'uri': 'T01_inside_0_base.jpg'}],
          'accessors': w.accs, 'bufferViews': w.views, 'buffers': [{'byteLength': len(w.blob)}]}
    folder.mkdir(parents=True)
    (folder / 'T01.glb').write_bytes(D.glb_bytes(js, bytes(w.blob)))
    (folder / 'T01_normal.png').write_bytes(b'\x89PNG fake normal map ' * 50)
    (folder / 'T01_inside_0_base.jpg').write_bytes(b'\xff\xd8 fake jpg ' * 50)
    (folder / 'T01.glb.import').write_text('[remap]\n', encoding='utf-8')
    return len(hull[3]) // 3, len(inner[3]) // 3


def expect_fail(name, fn, word):
    try:
        fn()
    except D.CheckFailed as e:
        check(word in str(e), f'{name}: refused for its own reason ({e})')
        return
    check(False, f'{name}: was accepted')


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        src = tmp / 'ships' / 'T01'
        hull_tris, inner_tris = make_ship(src)
        print(f'synthetic ship: hull {hull_tris} tris, interior {inner_tris} tris')
        src_bytes = {f.name: f.read_bytes() for f in src.iterdir()}
        cap = 6000
        rep = D.decimate_file(src / 'T01.glb', tmp / 'out' / 'T01', hull_cap=cap, report=str(tmp / 'rep.json'))
        out = tmp / 'out' / 'T01'
        js0, b0 = D.read_glb(src / 'T01.glb')
        js1, b1 = D.read_glb(out / 'T01.glb')
        rows = {(r['mesh'], r['prim']): r for r in rep['primitives']}
        check(rows[(0, 1)]['tris_after'] <= cap and rows[(0, 1)]['tris_after'] > cap * 0.8,
              f'pass: hull {hull_tris} -> {rows[(0, 1)]["tris_after"]} tris (cap {cap})')
        check(rows[(0, 0)]['tris_after'] == rows[(0, 0)]['tris_before'] and rows[(0, 2)]['tris_after'] == inner_tris,
              'pass: parts and interior primitives keep their triangle counts')
        check(D._diff(D._strip(js0), D._strip(js1)) == '', 'pass: nodes, extras, materials, images and meshes identical')
        check([im['uri'] for im in js1['images']] == ['T01_normal.png', 'T01_inside_0_base.jpg'], 'pass: image URIs unchanged')
        same = all(np.array_equal(D.read_accessor(js0, b0, i), D.read_accessor(js1, b1, i))
                   for i in list(js0['meshes'][0]['primitives'][0]['attributes'].values()) + [js0['meshes'][0]['primitives'][0]['indices']])
        check(same, 'pass: parts primitive data byte identical')
        check(all((out / n).read_bytes() == b for n, b in src_bytes.items() if n != 'T01.glb'), 'pass: siblings copied unchanged')
        check(all((src / n).read_bytes() == b for n, b in src_bytes.items()), 'pass: source folder untouched')
        h = rep['health_after']['0:1']
        check(h['open_edges'] == 0, f'pass: hull stays closed (open edges {h["open_edges"]})')
        check(h['bbox_delta_frac'] < 0.005, f'pass: hull bounding box delta {h["bbox_delta_frac"]:.5f}')
        check(rep['out'].endswith('T01.glb') and (out / 'T01.glb').stat().st_size < (src / 'T01.glb').stat().st_size,
              'pass: output glb is smaller')
        p = js1['meshes'][0]['primitives'][1]
        P = D.read_accessor(js1, b1, p['attributes']['POSITION']).astype(np.float64)
        N = D.read_accessor(js1, b1, p['attributes']['NORMAL']).astype(np.float64)
        T = D.read_accessor(js1, b1, p['indices']).ravel().reshape(-1, 3)
        fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
        fn /= np.linalg.norm(fn, axis=1, keepdims=True)
        capf = np.abs(fn[:, 0]) > 0.999
        cap_dots = np.abs(N[T[capf]][..., 0]).min() if capf.any() else 0
        check(capf.sum() > 50 and cap_dots > 0.99, f'pass: cap corners keep flat normals (min |n.x| {cap_dots:.4f})')
        side = np.abs(fn[:, 0]) < 0.2
        side_dots = np.abs(N[T[side]][..., 0]).max() if side.any() else 1
        check(side_dots < 0.2, f'pass: side corners never take the cap normal (max |n.x| {side_dots:.4f})')
        UV = D.read_accessor(js1, b1, p['attributes']['TEXCOORD_0']).astype(np.float64)
        u = UV[T][..., 0]
        mixed = ((u.min(axis=1) < 0.5) & (u.max(axis=1) > 0.55)).sum()
        check(mixed == 0, f'pass: no triangle spans the side and cap UV islands ({mixed})')
        c1 = D.read_accessor(js1, b1, p['attributes']['COLOR_1']).astype(np.float64)
        want = np.clip(P[:, 0] + 0.5, 0, 1) * 60000
        check(np.abs(c1[:, 0] - want).max() < 700, f'pass: COLOR_1 interpolated (max error {np.abs(c1[:, 0] - want).max():.0f})')

        rep2 = D.decimate_file(src / 'T01.glb', tmp / 'out2' / 'T01', hull_cap=cap, inside_ratio=0.5)
        r2 = {(r['mesh'], r['prim']): r for r in rep2['primitives']}
        check(r2[(0, 2)]['tris_after'] <= inner_tris * 0.52, f'interiors: {inner_tris} -> {r2[(0, 2)]["tris_after"]} tris at 0.5')
        hi = rep2['health_after']['0:2']
        check(hi['pinned_points'] == 120 and hi['pinned_lost'] == 0 and hi['open_edges'] == 120,
              f'interiors: both rims kept ({hi["pinned_points"]} points, {hi["pinned_lost"]} lost, {hi["open_edges"]} open edges)')

        expect_fail('in_place', lambda: D.decimate_file(src / 'T01.glb', src, hull_cap=cap), 'never writes in place')
        replaced = set(p['attributes'].values()) | {p['indices']}
        before = {(0, 1): D.prim_health(js0, b0, js0['meshes'][0]['primitives'][1])}

        def tampered(edit):
            j, b = copy.deepcopy(js1), bytearray(b1)
            edit(j, b)
            return lambda: D.verify(js0, b0, j, bytes(b), replaced, [(0, 1)], before)
        expect_fail('node_renamed', tampered(lambda j, b: j['nodes'][0].update(name='hp_core_x')), 'outside accessors')
        expect_fail('uri_changed', tampered(lambda j, b: j['images'][0].update(uri='T01_normal_x.png')), 'outside accessors')
        expect_fail('extras_changed', tampered(lambda j, b: j['nodes'][2]['extras']['voidsworn_destruct'].update(version=3)),
                    'outside accessors')

        def poke_parts(j, b):
            v = j['bufferViews'][j['accessors'][j['meshes'][0]['primitives'][0]['attributes']['POSITION']]['bufferView']]
            b[v['byteOffset'] + 1] ^= 0x40
        expect_fail('parts_data', tampered(poke_parts), 'data changed')

        def push_hull(j, b):
            ai = p['attributes']['POSITION']
            v = j['bufferViews'][j['accessors'][ai]['bufferView']]
            arr = np.frombuffer(bytes(b[v['byteOffset']:v['byteOffset'] + v['byteLength']]), np.float32).reshape(-1, 3) * 1.02
            b[v['byteOffset']:v['byteOffset'] + v['byteLength']] = arr.astype(np.float32).tobytes()
            j['accessors'][ai]['min'], j['accessors'][ai]['max'] = arr.min(axis=0).tolist(), arr.max(axis=0).tolist()
        expect_fail('hull_moved', tampered(push_hull), 'bounding box moved')

        def collapse(j, b):
            v = j['bufferViews'][j['accessors'][p['indices']]['bufferView']]
            b[v['byteOffset'] + 4:v['byteOffset'] + 8] = b[v['byteOffset']:v['byteOffset'] + 4]
        expect_fail('degenerate', tampered(collapse), 'repeated_index_tris')

        js2, b2 = D.read_glb(tmp / 'out2' / 'T01' / 'T01.glb')
        q = js2['meshes'][0]['primitives'][2]
        Q = D.read_accessor(js2, b2, q['attributes']['POSITION'])
        k = int(np.argmin(Q[:, 0]))                      # a point on the x = -0.3 rim
        v = js2['bufferViews'][js2['accessors'][q['attributes']['POSITION']]['bufferView']]
        b2n = bytearray(b2)
        off = v['byteOffset'] + k * 12 + 4
        b2n[off:off + 4] = np.float32(Q[k, 1] * 0.99).tobytes()
        rep_all = set(q['attributes'].values()) | {q['indices']} | replaced
        expect_fail('rim_moved', lambda: D.verify(js0, b0, js2, bytes(b2n), rep_all, [(0, 2)]), 'rim or junction points moved')
    print('decimate_hull_glb selftest: ' + ('PASS' if not FAILS else f'FAIL ({len(FAILS)})'))
    sys.exit(1 if FAILS else 0)


if __name__ == '__main__':
    main()
