"""Prove decimate_hull_glb.py (issue 4043 pass 3B) on a synthetic ship glb, in a temporary folder only.

  python tools/recipe/decimate_hull_glb_selftest.py                                                 (pure checks, CI)
  blender -b --factory-startup --python-exit-code 1 -P tools/recipe/decimate_hull_glb_selftest.py  (pure + end to end)

Exit 0 when every case behaves; SKIP and exit 0 when numpy is not installed. The ship: a closed capped cylinder hull (flat
caps, so a hard normal crease and three UV islands) over the cap, a small parts primitive, an open interior tube (two rims
that meet other primitives), a morph-target iris mesh, a skinned turret mesh, hard point and turret nodes with extras, a
voidsworn_destruct v1 block, sibling maps and .import files, and one ../shared_inside/ map.

Pure cases (no Blender: plain Python runs them all):
  reader      a short file, a wrong magic, a wrong length, a misaligned or unknown chunk, BIN first, an external buffer
  plan        only the hull is picked; parts, iris, turret and interior stay; --inside-ratio picks the interior
  refuse      destruct v2, a geometry extension, a stray image URI (whole file); TEXCOORD_2, a node skin, morph targets,
              shared accessor, shared view, interleaved view, sparse, non-float UV (that primitive, reported)
  pipeline    decimate_file with a numpy stand-in decimator: verify passes, siblings and the shared map are hash-checked
              copies, the source is untouched, no temp file is left, the CLI --verify-only and --dry-run work
  paths       in place, inside the source, a non-empty --out, inside a Godot project, nothing over the cap, a differing
              shared map already at the destination (never overwritten), Blender missing         each must FAIL
  verify      a coarser hull and interior written by rebuild() pass; then each mutation must FAIL for its own reason:
              a renamed hard point, a changed URI, edited destruct extras, skin matrix bytes, parts, iris or turret data,
              the hull pushed out, a repeated index, an index out of range, a NaN, a long normal, a min/max that lies,
              a UV past its old bounds, a vertex no triangle uses, a moved rim point, a hole that opens new rim edges, a retyped accessor, a
              retargeted buffer view, a destruct v2 source
End-to-end cases (under Blender only): the hull collapses to the cap and stays closed with flat cap normals, no triangle
spans two UV islands, COLOR_1 is interpolated, mesh.validate and the two-way deviation pass, --inside-ratio halves the
interior with both rims kept bit for bit, and plain-Python --verify-only accepts Blender's output.
"""
import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile

try:
    import numpy as np
except ImportError:
    print('SKIP decimate_hull_glb selftest: numpy is not installed here (CI and Blender have it)')
    sys.exit(0)

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import decimate_hull_glb as D  # noqa: E402

TOOL = HERE / 'decimate_hull_glb.py'
SHARED = 'shared_inside_glass_0a1b2c3d_base.jpg'
FAILS, COUNT = [], [0]


def check(ok, what):
    COUNT[0] += 1
    print(('  ok   ' if ok else '  FAIL ') + what)
    if not ok:
        FAILS.append(what)


def expect_fail(name, fn, word):
    try:
        fn()
    except D.CheckFailed as e:
        check(word in str(e), f'{name}: refused for its own reason ({e})')
        return
    check(False, f'{name}: was accepted')


# ------------------------------------------------------------------------------------------------ the synthetic ship

def cylinder(rings=120, segs=180, r=0.2, h=1.0, caps=True):
    """A capped cylinder along x, split the way an exporter splits it: side and caps have their own vertices."""
    P, N, UV, I = [], [], [], []
    a = np.linspace(0, 2 * np.pi, segs + 1)[:-1]
    for x in np.linspace(-h / 2, h / 2, rings + 1):     # side: one UV island, the seam column duplicated
        for k in range(segs + 1):
            t = a[k % segs]
            P.append((x, r * np.cos(t), r * np.sin(t)))
            N.append((0, np.cos(t), np.sin(t)))
            UV.append((k / segs * 0.5, (x + h / 2) / h))
    for i in range(rings):
        for k in range(segs):
            v0 = i * (segs + 1) + k
            I += [v0, v0 + segs + 1, v0 + 1, v0 + 1, v0 + segs + 1, v0 + segs + 2]
    for side, x in ((-1, -h / 2), (1, h / 2)) if caps else ():   # caps: rings of a fan, flat normal, own UV island
        c0, cr = len(P), 30
        for j in range(cr + 1):
            rr = r * j / cr
            for k in range(segs):
                P.append((x, rr * np.cos(a[k]), rr * np.sin(a[k])))
                N.append((side, 0, 0))
                UV.append((0.55 + (0.2 if side > 0 else 0) + 0.09 * rr / r * np.cos(a[k]), 0.5 + 0.45 * rr / r * np.sin(a[k])))
        for j in range(cr):
            for k in range(segs):
                v0, v1 = c0 + j * segs + k, c0 + j * segs + (k + 1) % segs
                for t3 in ([v0, v0 + segs, v1], [v1, v0 + segs, v1 + segs]):
                    I += (t3 if side > 0 else t3[::-1])
    P, N, UV, I = np.array(P, np.float32), np.array(N, np.float32), np.array(UV, np.float32), np.array(I, np.uint32)
    T = I.reshape(-1, 3)      # the cap's centre ring sits on the axis: drop its zero-area triangles
    area = np.linalg.norm(np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]]), axis=1)
    return P, N, UV, T[area > 1e-12].ravel().astype(np.uint32)


class Writer:
    def __init__(self):
        self.blob, self.views, self.accs = bytearray(), [], []

    def add(self, arr, ctype, kind, normalized=False, minmax=False):
        arr = np.ascontiguousarray(arr)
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


def ship_prim(w, P, N, UV, I, mat, cvar=False):
    c1 = np.full((len(P), 4), 65535, np.uint16)
    if cvar:
        c1[:, 0] = (np.clip(P[:, 0] + 0.5, 0, 1) * 60000).astype(np.uint16)
    return {'attributes': {'POSITION': w.add(P, 5126, 'VEC3', minmax=True), 'NORMAL': w.add(N, 5126, 'VEC3'),
                           'TEXCOORD_0': w.add(UV, 5126, 'VEC2'),
                           'COLOR_0': w.add(np.full((len(P), 4), 255, np.uint8), 5121, 'VEC4', True),
                           'COLOR_1': w.add(c1, 5123, 'VEC4', True)},
            'indices': w.add(I.reshape(-1, 1), 5125, 'SCALAR'), 'material': mat}


def small_prim(w, x, extra=None, targets=False):
    P = np.array([[x, 0.21, 0], [x + 0.02, 0.21, 0], [x, 0.21, 0.02]], np.float32)
    p = {'attributes': {'POSITION': w.add(P, 5126, 'VEC3', minmax=True),
                        'NORMAL': w.add(np.tile(np.float32([0, 1, 0]), (3, 1)), 5126, 'VEC3'),
                        'TEXCOORD_0': w.add(np.float32([[.1, .1], [.2, .1], [.1, .2]]), 5126, 'VEC2')},
         'indices': w.add(np.uint16([[0], [1], [2]]), 5123, 'SCALAR'), 'material': 0}
    for k, (arr, ct) in (extra or {}).items():
        p['attributes'][k] = w.add(arr, ct, 'VEC4')
    if targets:
        p['targets'] = [{'POSITION': w.add(np.tile(np.float32([0, .005, 0]), (3, 1)), 5126, 'VEC3', minmax=True)}]
    return p


BOX_I = np.array([0, 1, 3, 0, 3, 2, 4, 6, 7, 4, 7, 5, 0, 4, 5, 0, 5, 1, 2, 3, 7, 2, 7, 6, 0, 2, 6, 0, 6, 4, 1, 5, 7, 1, 7, 3], np.uint32)


def make_ship():
    """(js, blob) of the synthetic ship. Mesh 0 prims: 0 parts, 1 hull, 2 interior tube; mesh 1 iris; mesh 2 turret."""
    w = Writer()
    box_P = np.array([[x, y, z] for x in (-.05, .05) for y in (.19, .25) for z in (-.05, .05)], np.float32)
    box = (box_P, np.tile(np.float32([0, 1, 0]), (8, 1)), np.zeros((8, 2), np.float32), BOX_I)
    prims = [ship_prim(w, *box, 0), ship_prim(w, *cylinder(), 1, cvar=True),
             ship_prim(w, *cylinder(rings=40, segs=60, r=0.12, h=0.6, caps=False), 2)]
    iris = small_prim(w, 0.3, targets=True)
    turret = small_prim(w, 0.1, {'JOINTS_0': (np.zeros((3, 4), np.uint8), 5121),
                                 'WEIGHTS_0': (np.tile(np.float32([1, 0, 0, 0]), (3, 1)), 5126)})
    ibm = w.add(np.eye(4, dtype=np.float32).reshape(1, 16), 5126, 'MAT4')
    vd = {'version': 1, 'seams': [{'p': [-0.3, 0, 0], 'n': [1, 0, 0]}], 'interior_materials': ['T01_inside_0'],
          'machines': [{'name': 'E1', 'kind': 'engine', 'lo': [-.45, -.04, -.15], 'hi': [-.39, .04, -.08]}],
          'interior_kit': 3, 'wreck_skin_ratio': 0.4, 'interior_map_means': {'T01_inside_0_base.jpg': [0.5, 0.5, 0.5]}}
    js = {'asset': {'version': '2.0', 'generator': 'selftest', 'extras': {'ship': 'test'}},
          'extensionsUsed': ['KHR_materials_emissive_strength'],
          'scene': 0, 'scenes': [{'nodes': [4], 'extras': {'r209_hp': [1, 2, 3]}}],
          'nodes': [{'name': 'hp_core', 'translation': [0.1, 0, 0], 'extras': {'kind': 'core'}},
                    {'name': 'turret_0', 'children': [2], 'rotation': [0, 0.7071068, 0, 0.7071068],
                     'extras': {'kind': 'turret', 'arc_lo': -90}},
                    {'name': 'turret_0_turn', 'mesh': 2, 'skin': 0},
                    {'name': 'iris_L1', 'mesh': 1, 'extras': {'gw_iris': 'L1'}},
                    {'name': 'T01', 'mesh': 0, 'children': [0, 1, 3], 'extras': {'voidsworn_destruct': vd}}],
          'skins': [{'name': 'turret_0_rig', 'joints': [1], 'inverseBindMatrices': ibm}],
          'materials': [{'name': 'T01_parts'}, {'name': 'T01_hull', 'normalTexture': {'index': 0}},
                        {'name': 'T01_inside_0', 'extras': {'ps_inside': 1},
                         'pbrMetallicRoughness': {'baseColorTexture': {'index': 1}}, 'emissiveTexture': {'index': 2}}],
          'meshes': [{'name': 'T01', 'primitives': prims}, {'name': 'L1_iris_blades', 'primitives': [iris]},
                     {'name': 'turret_0_turn', 'primitives': [turret]}],
          'textures': [{'source': 0}, {'source': 1}, {'source': 2}],
          'images': [{'uri': 'T01_normal.png'}, {'uri': 'T01_inside_0_base.jpg'}, {'uri': '../shared_inside/' + SHARED}],
          'accessors': w.accs, 'bufferViews': w.views, 'buffers': [{'byteLength': len(w.blob)}]}
    return js, bytes(w.blob)


def write_ship(folder, js=None, blob=None):
    if js is None:
        js, blob = make_ship()
    folder.mkdir(parents=True)
    (folder / 'T01.glb').write_bytes(D.glb_bytes(js, blob))
    (folder / 'T01_normal.png').write_bytes(b'\x89PNG fake normal map ' * 50)
    (folder / 'T01_inside_0_base.jpg').write_bytes(b'\xff\xd8 fake jpg ' * 50)
    (folder / 'T01.glb.import').write_text('[remap]\nuid="uid://selftest"\n', encoding='utf-8')
    (folder / 'T01_check.json').write_text('{"triangles": 0}', encoding='utf-8')
    shared = folder.parent / 'shared_inside'
    shared.mkdir(exist_ok=True)
    (shared / SHARED).write_bytes(b'\xff\xd8 shared interior map ' * 40)
    return folder / 'T01.glb'


def identity(up, tris, uv, floats, target, pinned):
    """A stand-in decimator in plain numpy: hands the welded mesh back unchanged, so the pipeline runs without Blender."""
    return up, tris.ravel(), {**uv, **floats}, len(tris), 1.0


def slots(js, mi, pi):
    p = js['meshes'][mi]['primitives'][pi]
    return p, list(p['attributes'].values()) + [p['indices']]


def coarse(js, blob):
    """The ship with its hull and interior rebuilt coarser in their own slots: what a good decimation looks like."""
    new = {}
    for pi, (P, N, UV, I) in ((1, cylinder(rings=30, segs=60)), (2, cylinder(rings=10, segs=60, r=0.12, h=0.6, caps=False))):
        p = js['meshes'][0]['primitives'][pi]
        a = p['attributes']
        c1 = np.full((len(P), 4), 65535, np.uint16)
        if pi == 1:
            c1[:, 0] = (np.clip(P[:, 0] + 0.5, 0, 1) * 60000).astype(np.uint16)
        new.update({a['POSITION']: P, a['NORMAL']: N, a['TEXCOORD_0']: UV, a['COLOR_0']: np.full((len(P), 4), 255, np.uint8),
                    a['COLOR_1']: c1, p['indices']: I.reshape(-1, 1)})
    return D.rebuild(js, blob, new)


def make_single_hull_glb(P, N, UV, I, name='T02_hull'):
    """Minimal valid glb with one hull primitive (used for targeted topology, crease and deviation tests)."""
    w = Writer()
    P = np.asarray(P, np.float32)
    N = np.asarray(N, np.float32)
    UV = np.asarray(UV, np.float32)
    I = np.asarray(I, np.uint32)
    prim = {'attributes': {'POSITION': w.add(P, 5126, 'VEC3', minmax=True),
                           'NORMAL': w.add(N, 5126, 'VEC3'),
                           'TEXCOORD_0': w.add(UV, 5126, 'VEC2')},
            'indices': w.add(I.reshape(-1, 1), 5125, 'SCALAR'), 'material': 0}
    js = {'asset': {'version': '2.0', 'generator': 'selftest'},
          'scene': 0, 'scenes': [{'nodes': [0]}],
          'nodes': [{'name': 'T02', 'mesh': 0}],
          'materials': [{'name': name}],
          'meshes': [{'name': 'T02', 'primitives': [prim]}],
          'accessors': w.accs, 'bufferViews': w.views, 'buffers': [{'byteLength': len(w.blob)}]}
    return js, bytes(w.blob)


def opposite_nz_crease_mesh(ny=20, nt=10):
    """Two angled half-planes meeting at a ridge along x=z=0 with normals (0.6, 0, +0.8) and (0.6, 0, -0.8).

    nx and ny are identical across the crease; only nz flips sign. UVs are continuous across the ridge so only the
    3-component normal key keeps the crease from collapsing.
    """
    P, N, UV, I = [], [], [], []
    ys = np.linspace(-0.5, 0.5, ny + 1)
    ts = np.linspace(0.0, 0.4, nt + 1)
    for sign in (1.0, -1.0):
        base = len(P)
        for iy, y in enumerate(ys):
            for it, t in enumerate(ts):
                P.append((-0.8 * t, y, sign * 0.6 * t))
                N.append((0.6, 0.0, sign * 0.8))
                UV.append((t / 0.4, (y + 0.5)))
        for iy in range(ny):
            for it in range(nt):
                v0 = base + iy * (nt + 1) + it
                v1 = v0 + 1
                v2 = v0 + (nt + 1)
                v3 = v2 + 1
                if sign > 0:
                    I += [v0, v2, v1, v1, v2, v3]
                else:
                    I += [v0, v1, v2, v1, v3, v2]
    return np.array(P, np.float32), np.array(N, np.float32), np.array(UV, np.float32), np.array(I, np.uint32)


def make_junction_pair():
    """Two single-hull glbs identical on the outer box, where an inner 3-face junction (c=3) drops to a 1-face rim (c=1)."""
    # Outer closed box sets bbox and UV bounds; all its edges have c == 2.
    box_P = np.array([[x, y, z] for x in (-1.0, 1.0) for y in (-1.0, 1.0) for z in (-1.0, 1.0)], np.float32)
    box_N = box_P / np.linalg.norm(box_P, axis=1, keepdims=True)
    box_UV = np.column_stack(((box_P[:, 0] + 1.0) * 0.5, (box_P[:, 1] + 1.0) * 0.5)).astype(np.float32)
    # Inner triangle ABC plus upper cap (apex D) and lower cap (apex E), strictly inside the box.
    # In src: edges AB, BC, CA each have incidence 3 (non-manifold); AD, BD, CD, AE, BE, CE each have incidence 2.
    # In dst: removing both caps leaves only triangle ABC, so AB, BC, CA drop from c=3 to c=1 (open rims),
    # while the set of c!=2 edges {AB, BC, CA}, pinned points {A, B, C}, bbox and UV bounds stay identical.
    A, B, C = [0.0, 0.0, 0.0], [0.4, 0.0, 0.0], [0.0, 0.4, 0.0]
    D_pt, E_pt = [0.1, 0.1, 0.3], [0.1, 0.1, -0.3]
    in_src_P = np.array([A, B, C, D_pt, E_pt], np.float32)
    in_src_N = np.tile(np.float32([0, 0, 1]), (5, 1))
    in_src_UV = np.full((5, 2), 0.5, np.float32)
    o = len(box_P)
    in_src_I = np.array([
        o + 0, o + 1, o + 2,
        o + 0, o + 1, o + 3, o + 1, o + 2, o + 3, o + 2, o + 0, o + 3,
        o + 0, o + 2, o + 4, o + 2, o + 1, o + 4, o + 1, o + 0, o + 4,
    ], np.uint32)
    js0, b0 = make_single_hull_glb(
        np.r_[box_P, in_src_P], np.r_[box_N, in_src_N], np.r_[box_UV, in_src_UV], np.r_[BOX_I, in_src_I])
    in_dst_P = np.array([A, B, C], np.float32)
    in_dst_N = np.tile(np.float32([0, 0, 1]), (3, 1))
    in_dst_UV = np.full((3, 2), 0.5, np.float32)
    in_dst_I = np.array([o + 0, o + 1, o + 2], np.uint32)
    p = js0['meshes'][0]['primitives'][0]
    a = p['attributes']
    js1, b1 = D.rebuild(js0, b0, {
        a['POSITION']: np.r_[box_P, in_dst_P],
        a['NORMAL']: np.r_[box_N, in_dst_N],
        a['TEXCOORD_0']: np.r_[box_UV, in_dst_UV],
        p['indices']: np.r_[BOX_I, in_dst_I].reshape(-1, 1),
    })
    return (js0, b0), (js1, b1)


def make_folded_quad_pair():
    """Astra's folded quad: identical 4 vertices, flipped diagonal (0.0 vertex deviation, 35.36% center shift)."""
    P = np.array([[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 1.0]], np.float32)
    N = np.tile(np.float32([0.0, 0.0, 1.0]), (4, 1))
    UV = np.array([[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0]], np.float32)
    I_a = np.array([0, 1, 2, 0, 2, 3], np.uint32)
    I_b = np.array([0, 1, 3, 1, 2, 3], np.uint32)
    js_a, b_a = make_single_hull_glb(P, N, UV, I_a)
    p = js_a['meshes'][0]['primitives'][0]
    js_b, b_b = D.rebuild(js_a, b_a, {p['indices']: I_b.reshape(-1, 1)})
    return (js_a, b_a), (js_b, b_b), P, I_a.reshape(-1, 3), I_b.reshape(-1, 3)


# ------------------------------------------------------------------------------------------------ pure cases

def reader_cases(tmp):
    js, blob = make_ship()
    good = D.glb_bytes(js, blob)
    n = len(good) - 12
    jlen = int.from_bytes(good[12:16], 'little')
    bin_at = 20 + jlen
    cases = {
        'short': (good[:16], 'too short'),
        'magic': (b'glTX' + good[4:], 'not a glTF 2'),
        'length': (good[:8] + (len(good) + 4).to_bytes(4, 'little') + good[12:], 'does not match'),
        'misaligned': (good[:12] + (jlen - 2).to_bytes(4, 'little') + good[16:], 'misaligned'),
        'bin_first': (good[:12] + good[bin_at:] + good[12:bin_at], 'unexpected chunk'),
        'unknown_chunk': (good + (4).to_bytes(4, 'little') + b'XTRA' + b'\0' * 4, 'does not match'),
    }
    extra = good + (4).to_bytes(4, 'little') + b'XTRA' + b'\0' * 4
    cases['unknown_chunk'] = (extra[:8] + len(extra).to_bytes(4, 'little') + extra[12:], 'unexpected chunk')
    j2 = copy.deepcopy(js)
    j2['buffers'][0]['uri'] = 'T01.bin'
    cases['external_buffer'] = (D.glb_bytes(j2, blob), 'one embedded buffer')
    for name, (data, word) in cases.items():
        f = tmp / f'reader_{name}.glb'
        f.write_bytes(data)
        expect_fail(f'reader {name}', lambda f=f: D.read_glb(f), word)
    assert n > 0
    f = tmp / 'reader_good.glb'
    f.write_bytes(good)
    j, b = D.read_glb(f)
    check(j == js and b == blob, 'reader: the good glb reads back exactly')


def plan_cases():
    js, blob = make_ship()
    hull_tris = D.tri_count(js, js['meshes'][0]['primitives'][1])
    rows = {(r['mesh'], r['prim']): r for r in D.plan(js, 6000)}
    check([k for k, r in rows.items() if r['target_tris']] == [(0, 1)] and rows[(0, 1)]['target_tris'] == int(6000 * D.CAP_FILL),
          f'plan: only the hull is picked ({hull_tris} -> {rows[(0, 1)]["target_tris"]})')
    check(rows[(0, 0)]['role'] == 'other' and rows[(0, 2)]['role'] == 'interior' and rows[(1, 0)]['role'] == 'other',
          'plan: parts are other, the tube is interior (from voidsworn_destruct.interior_materials)')
    rows2 = {(r['mesh'], r['prim']): r for r in D.plan(js, 6000, inside_ratio=0.5)}
    check(rows2[(0, 2)]['target_tris'] == 2400, f'plan: --inside-ratio 0.5 picks the interior ({rows2[(0, 2)]["target_tris"]})')
    check(not D.plan(js, hull_tris)[1]['target_tris'], 'plan: a hull at the cap is kept')

    def variant(edit):
        j = copy.deepcopy(js)
        edit(j)
        return j

    def skip_of(j):
        return {(r['mesh'], r['prim']): r for r in D.plan(j, 6000)}[(0, 1)]['skip']

    hull = js['meshes'][0]['primitives'][1]
    for name, edit, word in [
        ('destruct_v2', lambda j: j['nodes'][4]['extras']['voidsworn_destruct'].update(v2={'ranges': []}), 'voidsworn_destruct v2'),
        ('draco', lambda j: j['extensionsUsed'].append('KHR_draco_mesh_compression'), 'geometry extension'),
        ('meshopt_khr', lambda j: j['extensionsUsed'].append('KHR_meshopt_compression'), 'geometry extension'),
        ('meshopt_ext', lambda j: j['extensionsUsed'].append('EXT_meshopt_compression'), 'geometry extension'),
        ('stray_uri', lambda j: j['images'][0].update(uri='../other/T01_normal.png'), 'unusable image'),
        ('embedded_image', lambda j: j['images'][0].update(bufferView=0), 'unusable image'),
    ]:
        expect_fail(f'refuse {name}', lambda j=variant(edit): D.plan(j, 6000), word)
    for bad_cap in (0, 1, 4):
        expect_fail(f'tiny_hull_cap_{bad_cap}', lambda c=bad_cap: D.plan(js, c), 'at least')
    for name, edit, word in [
        ('texcoord_2', lambda j: j['meshes'][0]['primitives'][1]['attributes'].update(TEXCOORD_2=hull['attributes']['TEXCOORD_0']),
         'TEXCOORD_2'),
        ('node_skin', lambda j: j['nodes'][4].update(skin=0), 'is skinned'),
        ('morph', lambda j: j['meshes'][0]['primitives'][1].update(targets=[{'POSITION': hull['attributes']['NORMAL']}]), 'morph'),
        ('shared_accessor', lambda j: j['meshes'][0]['primitives'][2].update(indices=hull['indices']), 'shares an accessor'),
        ('shared_view', lambda j: j['accessors'].append(dict(j['accessors'][hull['attributes']['NORMAL']])), 'shares a buffer view'),
        ('interleaved', lambda j: j['bufferViews'][j['accessors'][hull['attributes']['POSITION']]['bufferView']].update(byteStride=12),
         'interleaved'),
        ('sparse', lambda j: j['accessors'][hull['attributes']['NORMAL']].update(
            sparse={'count': 1, 'indices': {'bufferView': 0, 'componentType': 5125}, 'values': {'bufferView': 0}}), 'sparse'),
        ('uv_ushort', lambda j: j['accessors'][hull['attributes']['TEXCOORD_0']].update(componentType=5123, normalized=True),
         'not float VEC2'),
        ('tangent', lambda j: j['meshes'][0]['primitives'][1]['attributes'].update(TANGENT=hull['attributes']['COLOR_0']), 'TANGENT'),
    ]:
        s = skip_of(variant(edit))
        check(word in s, f'skip {name}: hull reported, not picked ({s})')


def pipeline_cases(tmp):
    src = write_ship(tmp / 'ships' / 'T01')
    before = {f: f.read_bytes() for f in src.parent.parent.rglob('*') if f.is_file()}
    out = tmp / 'stage' / 'T01'
    rep = D.decimate_file(src, out, 6000, log=lambda *_: None, decimator=identity)
    check(rep['rewritten'] == [(0, 1)] and rep['frozen_json_identical'], 'pipeline: the stand-in run verifies, hull rewritten')
    check(rep['blender_checks'].startswith('skipped'), 'pipeline: the Blender-only checks say they were skipped')
    check(all(f.read_bytes() == b for f, b in before.items()), 'pipeline: the source folder and shared_inside are untouched')
    names = sorted(p.name for p in out.iterdir())
    check(names == sorted(['T01.glb', 'T01.glb.import', 'T01_check.json', 'T01_inside_0_base.jpg', 'T01_normal.png',
                           'decimate_report.json']), f'pipeline: the staging folder holds the glb, every sibling and the report')
    check((tmp / 'stage' / 'shared_inside' / SHARED).read_bytes() == (tmp / 'ships' / 'shared_inside' / SHARED).read_bytes(),
          'pipeline: the ../shared_inside/ map is copied beside the staging folder, byte for byte')
    check(not [p for p in (tmp / 'stage').rglob('*.tmp')], 'pipeline: no temp file is left behind')
    js0, _ = D.read_glb(src)
    js1, _ = D.read_glb(out / 'T01.glb')
    check(D._diff(D._strip(js0), D._strip(js1)) == '', 'pipeline: nodes, extras, materials, skins and image URIs identical')
    on_disk = json.loads((out / 'decimate_report.json').read_text(encoding='utf-8'))
    check(on_disk['decimated'][0]['material'] == 'T01_hull' and len(on_disk['copied_unchanged']) == 5,
          'pipeline: the report names the hull and the five copied files')

    def cli(*args):
        return subprocess.run([sys.executable, str(TOOL), *map(str, args)], capture_output=True, text=True, timeout=300)
    r = cli('--verify-only', src, out / 'T01.glb')
    check(r.returncode == 0 and 'verify PASS' in r.stdout, f'cli: --verify-only passes the staged output (exit {r.returncode})')
    r = cli(src, '--dry-run', '--hull-cap', 6000)
    plan = json.loads(r.stdout) if r.returncode == 0 else {}
    check(plan.get('decimate') == 1, f'cli: --dry-run plans one primitive (exit {r.returncode})')
    r = cli(src, '--dry-run')
    check(r.returncode == 2 and 'RULEBOOK 3.9' in r.stderr, 'cli: no --hull-cap is a usage error naming RULEBOOK 3.9')
    r = cli(src, '--dry-run', '--hull-cap', 1)
    check(r.returncode == 2 and 'at least' in r.stderr, 'cli: tiny --hull-cap 1 is rejected cleanly')
    (out / 'T01_normal.png').write_bytes(b'changed')
    r = cli('--verify-only', src, out / 'T01.glb')
    check(r.returncode == 1 and 'FAIL' in r.stdout, f'cli: --verify-only fails a changed sibling map (exit {r.returncode})')
    r = cli('--verify-only', src, src.parent / 'T01_normal.png')
    check(r.returncode == 1, 'cli: --verify-only fails a file that is not a glb')

    def run(out_dir, cap=6000, decimator=identity, report=None):
        return lambda: D.decimate_file(src, out_dir, cap, report=report, log=lambda *_: None, decimator=decimator)
    expect_fail('in_place', run(src.parent), 'never writes in place')
    expect_fail('inside_source', run(src.parent / 'staged'), 'never writes in place')
    expect_fail('not_empty', run(out), 'new or empty')
    (tmp / 'game').mkdir()
    (tmp / 'game' / 'project.godot').write_text('; fake\n', encoding='utf-8')
    expect_fail('godot_project', run(tmp / 'game' / 'assets' / 'T01'), 'Godot project')
    expect_fail('nothing_over_cap', run(tmp / 'stage3' / 'T01', cap=10 ** 6), 'nothing to decimate')
    (tmp / 'stage2' / 'shared_inside').mkdir(parents=True)
    (tmp / 'stage2' / 'shared_inside' / SHARED).write_bytes(b'someone else\'s map')
    expect_fail('shared_overwrite', run(tmp / 'stage2' / 'T01'), 'refusing to overwrite')
    check((tmp / 'stage2' / 'shared_inside' / SHARED).read_bytes() == b'someone else\'s map',
          'shared_overwrite: the existing different map is left as it was')
    check(not (tmp / 'stage2' / 'T01').exists(), 'shared_overwrite: output folder not created when destination fails')

    # Defect 1 regressions: --report and ../shared_inside/ destination & Godot-project guards (all checked before writing)
    expect_fail('report_to_source_glb', run(tmp / 'rep_bad1' / 'T01', report=src), 'collides')
    check(not (tmp / 'rep_bad1' / 'T01').exists() and src.read_bytes() == before[src],
          'report_to_source_glb: source glb untouched and nothing written')
    expect_fail('report_in_source_dir', run(tmp / 'rep_bad2' / 'T01', report=src.parent / 'rep.json'), 'collides')
    check(not (src.parent / 'rep.json').exists() and not (tmp / 'rep_bad2' / 'T01').exists(),
          'report_in_source_dir: source dir untouched and nothing written')
    expect_fail('report_in_godot', run(tmp / 'rep_bad3' / 'T01', report=tmp / 'game' / 'rep.json'), 'Godot project')
    check(not (tmp / 'game' / 'rep.json').exists() and not (tmp / 'rep_bad3' / 'T01').exists(),
          'report_in_godot: Godot project untouched and nothing written')
    existing_rep = tmp / 'existing_report.json'
    existing_rep.write_text('keep', encoding='utf-8')
    expect_fail('report_overwrite', run(tmp / 'rep_bad4' / 'T01', report=existing_rep), 'refusing to overwrite')
    check(existing_rep.read_text(encoding='utf-8') == 'keep' and not (tmp / 'rep_bad4' / 'T01').exists(),
          'report_overwrite: existing report untouched and nothing written')
    expect_fail('report_to_out_glb', run(tmp / 'rep_bad5' / 'T01', report=tmp / 'rep_bad5' / 'T01' / 'T01.glb'), 'collides')
    expect_fail('report_to_sibling', run(tmp / 'rep_bad6' / 'T01', report=tmp / 'rep_bad6' / 'T01' / 'T01_normal.png'), 'collides')
    check(not (tmp / 'rep_bad6' / 'T01').exists(), 'report_to_sibling: nothing written before guard')
    (tmp / 'work_gp' / 'shared_inside').mkdir(parents=True)
    (tmp / 'work_gp' / 'shared_inside' / 'project.godot').write_text('; fake shared godot\n', encoding='utf-8')
    expect_fail('shared_inside_godot', run(tmp / 'work_gp' / 'T01'), 'Godot project')
    check(not (tmp / 'work_gp' / 'T01').exists() and not (tmp / 'work_gp' / 'shared_inside' / SHARED).exists(),
          'shared_inside_godot: output and Godot shared_inside untouched')
    expect_fail('shared_inside_source_collision', run(src.parent.parent / 'T01_sibling_out'), 'collides with source input')
    check(not (src.parent.parent / 'T01_sibling_out').exists(), 'shared_inside_source_collision: nothing written')
    custom_rep = tmp / 'custom_reports' / 'T01_rep.json'
    rep_custom = D.decimate_file(src, tmp / 'stage_custom' / 'T01', 6000, report=custom_rep, log=lambda *_: None, decimator=identity)
    check(custom_rep.is_file() and json.loads(custom_rep.read_text(encoding='utf-8'))['rewritten'] == [[0, 1]]
          and rep_custom['frozen_json_identical'], 'pipeline: valid custom --report outside --out succeeds')
    check(all(f.read_bytes() == b for f, b in before.items()), 'pipeline: source folder and shared_inside still untouched')

    # Defect 3 regression (pure Python): opposite nz crease (0.6, 0, +0.8) vs (0.6, 0, -0.8) never collapses
    c_js, c_blob = make_single_hull_glb(*opposite_nz_crease_mesh(ny=8, nt=4))
    c_prim = c_js['meshes'][0]['primitives'][0]
    c_new, _ = D.decimate_prim(c_js, c_blob, c_prim, 100, identity)
    c_N = c_new[c_prim['attributes']['NORMAL']]
    c_P = c_new[c_prim['attributes']['POSITION']]
    c_T = c_new[c_prim['indices']].ravel().reshape(-1, 3)
    z_pos = c_P[c_T].mean(axis=1)[:, 2] > 0
    z_neg = c_P[c_T].mean(axis=1)[:, 2] < 0
    check(z_pos.any() and z_neg.any()
          and float(c_N[c_T[z_pos]][..., 2].min()) > 0.79
          and float(c_N[c_T[z_neg]][..., 2].max()) < -0.79,
          'crease pure: opposite nz normals (0.6, 0, +0.8) and (0.6, 0, -0.8) stay unmerged')

    if D.bpy is None:
        expect_fail('no_blender', run(tmp / 'stage4' / 'T01', decimator=None), 'needs Blender')


def verify_cases():
    js0, b0 = make_ship()
    js1, b1 = coarse(js0, b0)
    res = D.verify(js0, b0, js1, b1, blender=False)
    check(res['rewritten'] == [(0, 1), (0, 2)], f'verify: a coarser hull and interior pass ({res["rewritten"]})')
    h = res['health_after']['0:2']
    check(h['pinned_points'] == 120 and h['pinned_lost'] == 0 and h['open_edges'] == 120,
          f'verify: the coarse tube keeps both rims ({h["pinned_points"]} points, {h["open_edges"]} open edges)')
    hull, hull_slots = slots(js1, 0, 1)
    tube, _ = slots(js1, 0, 2)

    def at(j, ai, k=0):
        a = j['accessors'][ai]
        return j['bufferViews'][a['bufferView']]['byteOffset'] + a.get('byteOffset', 0) + k

    def tampered(edit, src=(js0, b0)):
        j, b = copy.deepcopy(js1), bytearray(b1)
        edit(j, b)
        return lambda: D.verify(src[0], src[1], j, bytes(b), blender=False)

    def put(b, off, arr):
        b[off:off + arr.nbytes] = arr.tobytes()

    def push_hull(j, b):
        ai = hull['attributes']['POSITION']
        n = j['accessors'][ai]['count']
        P = np.frombuffer(bytes(b[at(j, ai):at(j, ai) + n * 12]), np.float32).reshape(-1, 3) * np.float32(1.02)
        put(b, at(j, ai), P)
        j['accessors'][ai]['min'], j['accessors'][ai]['max'] = P.min(axis=0).tolist(), P.max(axis=0).tolist()

    def hole(j, b):
        ai = tube['indices']                       # move the last triangle over a mid-tube one: every vertex stays used
        n = j['accessors'][ai]['count']
        put(b, at(j, ai, 610 * 12), np.frombuffer(bytes(b[at(j, ai, (n - 3) * 4):at(j, ai, n * 4)]), np.uint32))
        j['accessors'][ai]['count'] = n - 3

    def rim_point(j, b):
        ai = tube['attributes']['POSITION']
        n = j['accessors'][ai]['count']
        P = np.frombuffer(bytes(b[at(j, ai):at(j, ai) + n * 12]), np.float32).reshape(-1, 3)
        k = 1                                      # on the x = -0.3 rim, off the duplicated UV seam column
        assert P[k, 0] == P[:, 0].min()
        put(b, at(j, ai, k * 12 + 4), np.float32([P[k, 1] * 0.99]))

    ibm_view = js1['accessors'][js1['skins'][0]['inverseBindMatrices']]['bufferView']
    cases = [
        ('node_renamed', lambda j, b: j['nodes'][0].update(name='hp_core_x'), 'outside accessors'),
        ('uri_changed', lambda j, b: j['images'][0].update(uri='T01_normal_x.png'), 'outside accessors'),
        ('extras_changed', lambda j, b: j['nodes'][4]['extras']['voidsworn_destruct']['seams'][0].update(p=[-0.2, 0, 0]),
         'outside accessors'),
        ('skin_matrix', lambda j, b: b.__setitem__(j['bufferViews'][ibm_view]['byteOffset'] + 1, 0x41), 'data changed'),
        ('parts_data', lambda j, b: b.__setitem__(at(j, slots(j, 0, 0)[1][0], 1), 0x41), 'not a hull or interior'),
        ('iris_data', lambda j, b: b.__setitem__(at(j, slots(j, 1, 0)[1][0], 1), 0x41), 'morph targets'),
        ('turret_data', lambda j, b: b.__setitem__(at(j, slots(j, 2, 0)[1][0], 1), 0x41), 'is skinned'),
        ('hull_moved', push_hull, 'bounding box moved'),
        ('repeated_index', lambda j, b: put(b, at(j, hull['indices'], 4), np.frombuffer(bytes(b[at(j, hull['indices']):
                                                                                                 at(j, hull['indices']) + 4]), np.uint32)),
         'repeated_index_tris'),
        ('index_range', lambda j, b: put(b, at(j, hull['indices']), np.uint32([10 ** 7])), 'index_out_of_range'),
        ('nan', lambda j, b: put(b, at(j, hull['attributes']['NORMAL']), np.float32([np.nan])), 'nonfinite'),
        ('long_normal', lambda j, b: put(b, at(j, hull['attributes']['NORMAL']), np.float32([2, 0, 0])), 'bad_normals'),
        ('minmax_lie', lambda j, b: j['accessors'][hull['attributes']['POSITION']]['max'].__setitem__(1, 0.2001), 'minmax_wrong'),
        ('uv_overshoot', lambda j, b: put(b, at(j, hull['attributes']['TEXCOORD_0']), np.float32([1.5])), 'old bounds'),
        ('uv_all_zero', lambda j, b: put(b, at(j, hull['attributes']['TEXCOORD_0']),
                                         np.zeros((j['accessors'][hull['attributes']['TEXCOORD_0']]['count'], 2), np.float32)),
         'UV span collapsed'),
        ('uv_constant', lambda j, b: put(b, at(j, hull['attributes']['TEXCOORD_0']),
                                         np.full((j['accessors'][hull['attributes']['TEXCOORD_0']]['count'], 2), [0.25, 0.5], np.float32)),
         'UV span collapsed'),
        ('rim_moved', rim_point, 'rim or junction points moved'),
        ('rim_hole', hole, 'open or non-manifold edges changed'),
        ('accessor_retyped', lambda j, b: j['accessors'][hull['attributes']['NORMAL']].update(normalized=True), 'accessor'),
        ('view_retargeted', lambda j, b: j['bufferViews'][0].update(target=34962), 'buffer view 0 changed'),
        # Defect 5 regressions: glTF 2.0 alignment, undersized view, padding overrun, attribute count mismatch
        ('accessor_undersized_view', lambda j, b: j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']].update(
            byteLength=j['accessors'][hull['attributes']['NORMAL']]['count'] * 12 - 4), 'runs past its buffer view'),
        ('accessor_offset_overrun', lambda j, b: j['accessors'][hull['attributes']['NORMAL']].update(byteOffset=12),
         'runs past its buffer view'),
        ('accessor_misaligned_offset', lambda j, b: (
            j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']].update(
                byteLength=j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']]['byteLength'] + 4),
            j['accessors'][hull['attributes']['NORMAL']].update(byteOffset=2),
            b.extend(b'\0' * 4),
            j['buffers'][0].update(byteLength=len(b)),
        ), 'misaligned'),
        ('accessor_misaligned_view', lambda j, b: (
            j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']].update(
                byteOffset=j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']]['byteOffset'] + 2),
            b.extend(b'\0' * 4),
            j['buffers'][0].update(byteLength=len(b)),
        ), 'misaligned'),
        ('accessor_misaligned_cancelled', lambda j, b: (
            j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']].update(
                byteOffset=j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']]['byteOffset'] + 2,
                byteLength=j['bufferViews'][j['accessors'][hull['attributes']['NORMAL']]['bufferView']]['byteLength'] + 4),
            j['accessors'][hull['attributes']['NORMAL']].update(byteOffset=2),
            b.extend(b'\0' * 8),
            j['buffers'][0].update(byteLength=len(b)),
        ), 'misaligned'),
        ('attr_count_mismatch', lambda j, b: j['accessors'][hull['attributes']['NORMAL']].update(
            count=j['accessors'][hull['attributes']['POSITION']]['count'] - 1), 'does not match POSITION count'),
    ]
    for name, edit, word in cases:
        expect_fail(name, tampered(edit), word)
    # Defect 5 regression: bufferView reading into trailing BIN padding past buffers[0].byteLength
    pad_j = copy.deepcopy(js1)
    pad_b = bytes(b1) + b'\0\0'
    last_vi = max(range(len(pad_j['bufferViews'])),
                  key=lambda i: pad_j['bufferViews'][i]['byteOffset'] + pad_j['bufferViews'][i]['byteLength'])
    pad_j['buffers'][0]['byteLength'] = len(b1)
    pad_j['bufferViews'][last_vi]['byteLength'] += 2
    expect_fail('padding_overrun', lambda: D.view_bytes(pad_j, pad_b, last_vi), 'not inside the buffer')
    expect_fail('decimate_attr_mismatch', lambda: D.decimate_prim(
        (lambda j: (j['accessors'][j['meshes'][0]['primitives'][1]['attributes']['NORMAL']].update(count=10), j)[1])(copy.deepcopy(js0)),
        b0, js0['meshes'][0]['primitives'][1], 1000, identity), 'does not match POSITION count')

    # Defect 4 regression: 3-face non-manifold junction dropping to 1-face open rim MUST FAIL
    (j_src, b_src), (j_dst, b_dst) = make_junction_pair()
    expect_fail('junction_3_to_1_rim', lambda: D.verify(j_src, b_src, j_dst, b_dst, blender=False), 'incidence changed')

    # Defect 6 regression (pure Python): folded quad diagonal flip caught by face-sampled deviation
    _, _, fq_P, fq_Ta, fq_Tb = make_folded_quad_pair()
    fq_span = float((fq_P.max(axis=0) - fq_P.min(axis=0)).max())
    d_ab = D.deviation(fq_P, fq_Ta, fq_P, fq_Tb)
    d_ba = D.deviation(fq_P, fq_Tb, fq_P, fq_Ta)
    check(float(np.percentile(d_ab, 99) / fq_span) > 0.25 and float(np.percentile(d_ba, 99) / fq_span) > 0.25,
          f'folded_quad pure: diagonal flip caught both ways (p99 {np.percentile(d_ab, 99) / fq_span:.3f}, '
          f'{np.percentile(d_ba, 99) / fq_span:.3f} of span; max {d_ab.max() / fq_span:.4f})')
    p0, _ = slots(js0, 0, 1)
    extra = {ai: (lambda arr: np.r_[arr, arr[:1]])(D.read_accessor(js1, b1, ai)) for ai in p0['attributes'].values()}
    j3, b3 = D.rebuild(js1, b1, extra)                  # one more copy of vertex 0 that no triangle uses
    expect_fail('unused_vertex', lambda: D.verify(js0, b0, j3, b3, blender=False), 'unused_verts')
    v2 = copy.deepcopy(js0)
    v2['nodes'][4]['extras']['voidsworn_destruct']['v2'] = {'ranges': []}
    expect_fail('v2_source', lambda: D.verify(v2, b0, js1, b1, blender=False), 'voidsworn_destruct v2')
    return js0, b0


# ------------------------------------------------------------------------------------------------ end to end (Blender)

def blender_cases(tmp):
    src = write_ship(tmp / 'ships' / 'T01')
    before = {f: f.read_bytes() for f in src.parent.parent.rglob('*') if f.is_file()}
    cap = 6000
    out = tmp / 'out' / 'T01'
    rep = D.decimate_file(src, out, cap)
    js0, b0 = D.read_glb(src)
    js1, b1 = D.read_glb(out / 'T01.glb')
    rows = {(r['mesh'], r['prim']): r for r in rep['primitives']}
    check(cap * 0.8 < rows[(0, 1)]['tris_after'] <= cap,
          f'e2e: hull {rows[(0, 1)]["tris_before"]} -> {rows[(0, 1)]["tris_after"]} tris (cap {cap})')
    check(all(r['tris_after'] == r['tris_before'] for k, r in rows.items() if k != (0, 1)), 'e2e: every other primitive keeps its count')
    check(rep['blender_checks'] == 'run', 'e2e: mesh.validate and the two-way deviation ran')
    h = rep['health_after']['0:1']
    check(h['open_edges'] == 0 and h['nonmanifold_edges'] == 0, f'e2e: the hull stays closed ({h["open_edges"]} open edges)')
    dev = max(h['source_to_out']['p99_frac'], h['out_to_source']['p99_frac'])
    check(dev <= D.DEV_TOL, f'e2e: surface deviation p99 {dev:.5f} of the ship, both ways')
    check(all(f.read_bytes() == b for f, b in before.items()), 'e2e: the source folder and shared_inside are untouched')
    check(all(js0['accessors'][i] == js1['accessors'][i] and np.array_equal(D.read_accessor(js0, b0, i), D.read_accessor(js1, b1, i))
              for mi, pi in ((0, 0), (1, 0), (2, 0)) for i in slots(js0, mi, pi)[1]), 'e2e: parts, iris and turret data byte identical')
    p = js1['meshes'][0]['primitives'][1]
    P = D.read_accessor(js1, b1, p['attributes']['POSITION']).astype(np.float64)
    N = D.read_accessor(js1, b1, p['attributes']['NORMAL']).astype(np.float64)
    T = D.read_accessor(js1, b1, p['indices']).ravel().reshape(-1, 3)
    fn = np.cross(P[T[:, 1]] - P[T[:, 0]], P[T[:, 2]] - P[T[:, 0]])
    fn /= np.linalg.norm(fn, axis=1, keepdims=True)
    capf, side = np.abs(fn[:, 0]) > 0.999, np.abs(fn[:, 0]) < 0.2
    cap_dots = np.abs(N[T[capf]][..., 0]).min() if capf.any() else 0
    check(capf.sum() > 50 and cap_dots > 0.99, f'e2e: cap corners keep flat normals (min |n.x| {cap_dots:.4f})')
    side_dots = np.abs(N[T[side]][..., 0]).max() if side.any() else 1
    check(side_dots < 0.2, f'e2e: side corners never take the cap normal (max |n.x| {side_dots:.4f})')
    u = D.read_accessor(js1, b1, p['attributes']['TEXCOORD_0']).astype(np.float64)[T][..., 0]
    mixed = int(((u.min(axis=1) < 0.5) & (u.max(axis=1) > 0.55)).sum())
    check(mixed == 0, f'e2e: no triangle spans the side and cap UV islands ({mixed})')
    c1 = D.read_accessor(js1, b1, p['attributes']['COLOR_1']).astype(np.float64)
    err = float(np.abs(c1[:, 0] - np.clip(P[:, 0] + 0.5, 0, 1) * 60000).max())
    check(err < 700, f'e2e: COLOR_1 interpolated (max error {err:.0f})')
    res = D.verify_files(src, out / 'T01.glb')
    check(res['rewritten'] == [(0, 1)] and res['siblings_checked'] == 5, 'e2e: verify_files under Blender passes')
    r = subprocess.run([sys.executable, str(TOOL), '--verify-only', str(src), str(out / 'T01.glb')],
                       capture_output=True, text=True, timeout=600)
    check(r.returncode == 0 and 'verify PASS' in r.stdout, f'e2e: plain-Python --verify-only accepts Blender\'s output (exit {r.returncode})')

    rep2 = D.decimate_file(src, tmp / 'out2' / 'T01', cap, inside_ratio=0.5)
    r2 = {(r['mesh'], r['prim']): r for r in rep2['primitives']}
    check(r2[(0, 2)]['tris_after'] <= 4800 * 0.52, f'e2e interiors: 4800 -> {r2[(0, 2)]["tris_after"]} tris at 0.5')
    hi = rep2['health_after']['0:2']
    check(hi['pinned_points'] == 120 and hi['pinned_lost'] == 0 and hi['open_edges'] == 120,
          f'e2e interiors: both rims kept ({hi["pinned_points"]} points, {hi["pinned_lost"]} lost, {hi["open_edges"]} open edges)')

    # Defect 3 regression (Blender e2e): opposite nz normals (0.6, 0, +0.8) vs (0.6, 0, -0.8) survive Blender decimation
    cr_js, cr_blob = make_single_hull_glb(*opposite_nz_crease_mesh(ny=20, nt=10))
    cr_dir = tmp / 'crease_src' / 'T02'
    cr_dir.mkdir(parents=True)
    cr_src = cr_dir / 'T02.glb'
    cr_src.write_bytes(D.glb_bytes(cr_js, cr_blob))
    cr_out = tmp / 'crease_out' / 'T02'
    cr_rep = D.decimate_file(cr_src, cr_out, 200)
    cr_js1, cr_blob1 = D.read_glb(cr_out / 'T02.glb')
    cr_p = cr_js1['meshes'][0]['primitives'][0]
    cr_P = D.read_accessor(cr_js1, cr_blob1, cr_p['attributes']['POSITION']).astype(np.float64)
    cr_N = D.read_accessor(cr_js1, cr_blob1, cr_p['attributes']['NORMAL']).astype(np.float64)
    cr_T = D.read_accessor(cr_js1, cr_blob1, cr_p['indices']).ravel().reshape(-1, 3)
    z_pos = cr_P[cr_T].mean(axis=1)[:, 2] > 0
    z_neg = cr_P[cr_T].mean(axis=1)[:, 2] < 0
    check(cr_rep['tris_after'] <= 200 and z_pos.any() and z_neg.any()
          and float(cr_N[cr_T[z_pos]][..., 2].min()) > 0.79
          and float(cr_N[cr_T[z_neg]][..., 2].max()) < -0.79,
          f'e2e crease nz: {cr_rep["tris_before"]} -> {cr_rep["tris_after"]} tris, '
          f'min +nz={cr_N[cr_T[z_pos]][..., 2].min():.4f}, max -nz={cr_N[cr_T[z_neg]][..., 2].max():.4f}')

    # Defect 6 regression (Blender e2e): folded quad diagonal flip MUST FAIL verify(..., blender=True)
    (fq_ja, fq_ba), (fq_jb, fq_bb), fq_P, fq_Ta, fq_Tb = make_folded_quad_pair()
    expect_fail('e2e_folded_quad', lambda: D.verify(fq_ja, fq_ba, fq_jb, fq_bb, blender=True), 'surface deviation')
    pts = D.surface_samples(fq_P, fq_Ta)
    d_bvh = D.deviation(fq_P, fq_Ta, fq_P, fq_Tb)
    d_np = D._point_to_tris_dist(pts, fq_P.astype(np.float64), fq_Tb.astype(np.int64))
    check(float(np.abs(d_bvh - d_np).max()) < 1e-5,
          f'e2e folded_quad: BVH and pure-numpy point-to-triangle distances agree (max diff {np.abs(d_bvh - d_np).max():.2e})')


def main():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for name, fn in (('reader', lambda: reader_cases(tmp)), ('plan', plan_cases), ('pipeline', lambda: pipeline_cases(tmp / 'p')),
                         ('verify', verify_cases)):
            print(f'{name}:')
            fn()
        if D.bpy is not None:
            print('end to end (Blender):')
            blender_cases(tmp / 'e2e')
            where = 'pure and end-to-end Blender cases'
        else:
            where = 'pure cases; end-to-end decimation needs Blender: blender -b --factory-startup --python-exit-code 1 -P ' \
                    'tools/recipe/decimate_hull_glb_selftest.py'
    if FAILS:
        print(f'FAIL decimate_hull_glb selftest: {len(FAILS)} of {COUNT[0]} checks failed')
        return 1
    print(f'PASS decimate_hull_glb selftest: {COUNT[0]} checks ({where})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
