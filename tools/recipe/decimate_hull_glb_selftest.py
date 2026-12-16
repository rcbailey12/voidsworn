"""Selftest for tools/recipe/decimate_hull_glb.py.

Core tests run in plain Python (no Blender, no installed ship folders).
If Blender is available (via BLENDER_BIN or default test path), also runs a
full end-to-end Blender decimation test on a synthetic multi-mesh GLB.
"""
import copy
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import decimate_hull_glb as D  # noqa: E402

TOOL = HERE / 'decimate_hull_glb.py'
DEFAULT_BLENDER = Path(r'C:\Users\rcbai\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\blender.exe')


def _make_grid_mesh(nx, ny, z_bump=0.08, x_span=1.0, y_span=0.4, uv_seam_x=None):
    """Build a triangulated surface with optional UV seam and sharp ridge."""
    xs = np.linspace(-x_span * 0.5, x_span * 0.5, nx + 1, dtype=np.float32)
    ys = np.linspace(-y_span * 0.5, y_span * 0.5, ny + 1, dtype=np.float32)
    verts = []
    nrms = []
    uvs = []
    c0s = []
    c1s = []
    tris = []

    def height(x, y):
        return float(z_bump * np.cos(x * np.pi) * (1.0 - 2.0 * abs(y) / max(y_span, 1e-6)))

    def add_corner(x, y, side_flag=0):
        z = height(x, y)
        # Sharp ridge along y == 0
        ny_dir = 0.45 if (side_flag >= 0) else -0.45
        nx_dir = float(z_bump * np.pi * np.sin(x * np.pi))
        n = np.array([nx_dir, ny_dir, 1.0], dtype=np.float32)
        n /= np.linalg.norm(n)
        u = float((x + x_span * 0.5) / x_span)
        v = float((y + y_span * 0.5) / y_span)
        if uv_seam_x is not None and side_flag < 0:
            u = 0.05 + 0.40 * u
        elif uv_seam_x is not None:
            u = 0.55 + 0.40 * u
        verts.append([x, z, y])
        nrms.append(n.tolist())
        uvs.append([u, v])
        c0s.append([255, 255, 255, 255])
        c1s.append([int(round(u * 65535)), int(round(v * 65535)), 32768, 65535])
        return len(verts) - 1

    mid_j = ny // 2
    for j in range(ny):
        side = -1 if j < mid_j else 1
        for i in range(nx):
            x0, x1 = float(xs[i]), float(xs[i + 1])
            y0, y1 = float(ys[j]), float(ys[j + 1])
            a = add_corner(x0, y0, side)
            b = add_corner(x1, y0, side)
            c = add_corner(x1, y1, side)
            d = add_corner(x0, y1, side)
            tris.append([a, b, c])
            tris.append([a, c, d])

    return (
        np.array(verts, dtype=np.float32),
        np.array(nrms, dtype=np.float32),
        np.array(uvs, dtype=np.float32),
        np.array(c0s, dtype=np.uint8),
        np.array(c1s, dtype=np.uint16),
        np.array(tris, dtype=np.uint32).ravel(),
    )


def build_synthetic_ship(folder, code='T15_01', hull_grid=(16, 12), inside_grid=(10, 8), add_v2=False):
    """Create a realistic Voidsworn-style GLB + external sibling textures in folder."""
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    tex_files = {
        f'{code}_base.jpg': b'\xff\xd8\xff\xe0synthetic-hull-base',
        f'{code}_normal.png': b'\x89PNG\r\n\x1a\nsynthetic-hull-normal',
        f'{code}_orm.png': b'\x89PNG\r\n\x1a\nsynthetic-hull-orm',
        f'{code}_parts_base.jpg': b'\xff\xd8\xff\xe0synthetic-parts-base',
        f'{code}_inside_glass_a1b2c3d4_base.jpg': b'\xff\xd8\xff\xe0synthetic-inside-base',
    }
    for name, payload in tex_files.items():
        (folder / name).write_bytes(payload)

    bvs = []
    accs = []
    bin_parts = []
    bin_len = 0

    def push_acc(arr, comp_type, gtype, target=None, normalized=False, minmax=False):
        nonlocal bin_len
        arr = np.ascontiguousarray(arr)
        pad = (-bin_len) % 4
        if pad:
            bin_parts.append(b'\x00' * pad)
            bin_len += pad
        off = bin_len
        raw = arr.tobytes()
        bin_parts.append(raw)
        bin_len += len(raw)
        bv = dict(buffer=0, byteOffset=off, byteLength=len(raw))
        if target is not None:
            bv['target'] = target
        bvi = len(bvs)
        bvs.append(bv)
        acc = dict(bufferView=bvi, componentType=comp_type, count=int(len(arr)), type=gtype)
        if normalized:
            acc['normalized'] = True
        if minmax:
            acc['min'] = [float(x) for x in arr.min(axis=0)]
            acc['max'] = [float(x) for x in arr.max(axis=0)]
        ai = len(accs)
        accs.append(acc)
        return ai

    # Mesh 0: iris blades with morph target (must stay untouched).
    iris_pos = np.array([[0.48, 0.0, -0.10], [0.50, 0.01, -0.10], [0.49, 0.0, -0.12]], dtype=np.float32)
    iris_nrm = np.array([[0.0, 1.0, 0.0]] * 3, dtype=np.float32)
    iris_uv = np.array([[0.1, 0.1], [0.2, 0.1], [0.15, 0.2]], dtype=np.float32)
    iris_morph = np.array([[0.0, 0.005, 0.0], [0.0, 0.005, 0.0], [0.0, 0.005, 0.0]], dtype=np.float32)
    iris_idx = np.array([0, 1, 2], dtype=np.uint16)
    mesh0 = dict(
        name='L1_iris_blades.001',
        extras=dict(targetNames=['IrisOpen']),
        primitives=[dict(
            material=0,
            attributes=dict(
                POSITION=push_acc(iris_pos, 5126, 'VEC3', D.ARRAY_BUFFER, minmax=True),
                NORMAL=push_acc(iris_nrm, 5126, 'VEC3', D.ARRAY_BUFFER),
                TEXCOORD_0=push_acc(iris_uv, 5126, 'VEC2', D.ARRAY_BUFFER),
            ),
            indices=push_acc(iris_idx, 5123, 'SCALAR', D.ELEMENT_ARRAY_BUFFER),
            targets=[dict(POSITION=push_acc(iris_morph, 5126, 'VEC3', D.ARRAY_BUFFER, minmax=True))],
        )],
    )

    # Mesh 1: skinned turret mesh (must stay untouched).
    tur_pos = np.array([[0.12, 0.08, -0.01], [0.18, 0.08, 0.0], [0.12, 0.08, 0.01]], dtype=np.float32)
    tur_nrm = np.array([[0.0, 1.0, 0.0]] * 3, dtype=np.float32)
    tur_uv = np.array([[0.3, 0.3], [0.4, 0.3], [0.35, 0.4]], dtype=np.float32)
    tur_j = np.array([[0, 0, 0, 0]] * 3, dtype=np.uint8)
    tur_w = np.array([[1.0, 0.0, 0.0, 0.0]] * 3, dtype=np.float32)
    tur_idx = np.array([0, 1, 2], dtype=np.uint16)
    mesh1 = dict(
        name='turret_0_turn',
        primitives=[dict(
            material=0,
            attributes=dict(
                POSITION=push_acc(tur_pos, 5126, 'VEC3', D.ARRAY_BUFFER, minmax=True),
                NORMAL=push_acc(tur_nrm, 5126, 'VEC3', D.ARRAY_BUFFER),
                TEXCOORD_0=push_acc(tur_uv, 5126, 'VEC2', D.ARRAY_BUFFER),
                JOINTS_0=push_acc(tur_j, 5121, 'VEC4', D.ARRAY_BUFFER),
                WEIGHTS_0=push_acc(tur_w, 5126, 'VEC4', D.ARRAY_BUFFER),
            ),
            indices=push_acc(tur_idx, 5123, 'SCALAR', D.ELEMENT_ARRAY_BUFFER),
        )],
    )

    # Mesh 2: main ship mesh with parts, exterior hull, large inside, small inside.
    parts_p, parts_n, parts_u, parts_c0, parts_c1, parts_i = _make_grid_mesh(2, 2, z_bump=0.02, x_span=0.3, y_span=0.1)
    hull_p, hull_n, hull_u, hull_c0, hull_c1, hull_i = _make_grid_mesh(
        hull_grid[0], hull_grid[1], z_bump=0.08, x_span=1.0, y_span=0.4, uv_seam_x=0.0
    )
    in0_p, in0_n, in0_u, in0_c0, in0_c1, in0_i = _make_grid_mesh(
        inside_grid[0], inside_grid[1], z_bump=0.04, x_span=0.7, y_span=0.3
    )
    in1_p, in1_n, in1_u, in1_c0, in1_c1, in1_i = _make_grid_mesh(2, 2, z_bump=0.01, x_span=0.5, y_span=0.2)

    def make_ship_prim(mat_idx, p, n, u, c0, c1, ix):
        return dict(
            material=mat_idx,
            attributes=dict(
                POSITION=push_acc(p, 5126, 'VEC3', D.ARRAY_BUFFER, minmax=True),
                NORMAL=push_acc(n, 5126, 'VEC3', D.ARRAY_BUFFER),
                TEXCOORD_0=push_acc(u, 5126, 'VEC2', D.ARRAY_BUFFER),
                COLOR_0=push_acc(c0, 5121, 'VEC4', D.ARRAY_BUFFER, normalized=True),
                COLOR_1=push_acc(c1, 5123, 'VEC4', D.ARRAY_BUFFER, normalized=True),
            ),
            indices=push_acc(ix, 5125, 'SCALAR', D.ELEMENT_ARRAY_BUFFER),
        )

    mesh2 = dict(
        name=code,
        primitives=[
            make_ship_prim(0, parts_p, parts_n, parts_u, parts_c0, parts_c1, parts_i),
            make_ship_prim(1, hull_p, hull_n, hull_u, hull_c0, hull_c1, hull_i),
            make_ship_prim(2, in0_p, in0_n, in0_u, in0_c0, in0_c1, in0_i),
            make_ship_prim(3, in1_p, in1_n, in1_u, in1_c0, in1_c1, in1_i),
        ],
    )

    ibm = np.stack([np.eye(4, dtype=np.float32), np.eye(4, dtype=np.float32)], axis=0).reshape(2, 16)
    ibm_acc = push_acc(ibm, 5126, 'MAT4')

    pad_end = (-bin_len) % 4
    if pad_end:
        bin_parts.append(b'\x00' * pad_end)
    blob = b''.join(bin_parts)

    vd = dict(
        version=1,
        seams=[dict(p=[-0.3, 0.0, 0.0], n=[1, 0, 0])],
        interior_materials=[f'{code}_inside_0', f'{code}_inside_1'],
        machines=[dict(name='E1', kind='engine', lo=[-0.45, -0.04, -0.15], hi=[-0.39, 0.04, -0.08])],
        interior_kit=3,
        interior_map_means={f'{code}_inside_glass_a1b2c3d4_base.jpg': [0.31, 0.32, 0.33]},
    )
    if add_v2:
        vd['v2'] = dict(segments=[dict(id=0)], joints=[], joint_faces=[], rooms=[], legal=[])

    doc = dict(
        asset=dict(version='2.0', generator='selftest', extras=dict(recipe='selftest', ship='test_ship', game_ship='i_song')),
        extensionsUsed=['KHR_materials_emissive_strength'],
        scene=0,
        scenes=[dict(name='Scene', nodes=[5], extras=dict(r209_length_world=14.5))],
        nodes=[
            dict(name='hp_w0_pulsar_F_0', translation=[0.5, 0.0, -0.11], rotation=[0.0, 0.0, 0.0, 1.0],
                 extras=dict(kind='gun', slot=0, weapon='pulsar', arc='F')),
            dict(name='iris_L1', mesh=0, extras=dict(gw_iris='L1')),
            dict(name='RibbonSkinAnchor', translation=[0.12, 0.08, 0.0]),
            dict(name='turret_0_turn', mesh=1, skin=0),
            dict(name='turret_0', children=[2, 3], translation=[0.15, 0.08, 0.0], extras=dict(kind='turret', slot=2)),
            dict(name=code, mesh=2, children=[0, 1, 4],
                 extras=dict(length_world=14.5, cls='Cruiser', voidsworn_destruct=vd)),
        ],
        skins=[dict(name='turret_0_rig', joints=[2], inverseBindMatrices=ibm_acc)],
        materials=[
            dict(name=f'{code}_parts', doubleSided=True, pbrMetallicRoughness=dict(baseColorTexture=dict(index=3))),
            dict(
                name=f'{code}_hull',
                doubleSided=True,
                extras=dict(p3_textured=1, authored_look=1),
                normalTexture=dict(index=1),
                occlusionTexture=dict(index=2),
                pbrMetallicRoughness=dict(baseColorTexture=dict(index=0), metallicRoughnessTexture=dict(index=2)),
            ),
            dict(
                name=f'{code}_inside_0',
                doubleSided=True,
                extras=dict(ps_inside=1, interior_role='glass_strut'),
                pbrMetallicRoughness=dict(baseColorTexture=dict(index=4)),
            ),
            dict(
                name=f'{code}_inside_1',
                doubleSided=True,
                extras=dict(ps_inside=1, interior_role='glass'),
                pbrMetallicRoughness=dict(baseColorFactor=[0.3, 0.3, 0.3, 1.0]),
            ),
        ],
        textures=[dict(source=i) for i in range(5)],
        images=[
            dict(uri=f'{code}_base.jpg', name=f'{code}_base', mimeType='image/jpeg'),
            dict(uri=f'{code}_normal.png', name=f'{code}_normal', mimeType='image/png'),
            dict(uri=f'{code}_orm.png', name=f'{code}_orm', mimeType='image/png'),
            dict(uri=f'{code}_parts_base.jpg', name=f'{code}_parts_base', mimeType='image/jpeg'),
            dict(uri=f'{code}_inside_glass_a1b2c3d4_base.jpg', name=f'{code}_inside_glass_a1b2c3d4_base', mimeType='image/jpeg'),
        ],
        meshes=[mesh0, mesh1, mesh2],
        accessors=accs,
        bufferViews=bvs,
        buffers=[dict(byteLength=len(blob))],
    )
    glb_path = folder / f'{code}.glb'
    D.write_glb_strict(glb_path, doc, blob)
    return glb_path


class DecimateHullGlbTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def test_plan_classification_hull_only_and_inside_cap(self):
        src = build_synthetic_ship(self.root / 'src', hull_grid=(16, 12), inside_grid=(10, 8))
        doc, _ = D.read_glb_strict(src)
        # hull = 16*12*2 = 384 tris; inside_0 = 10*8*2 = 160 tris; inside_1 = 8 tris.
        entries, targets = D.plan_decimation(doc, hull_cap=120, inside_cap=0)
        self.assertEqual(targets, {(2, 1): 120})
        by_key = {(e['mesh_idx'], e['prim_idx']): e for e in entries}
        self.assertEqual(by_key[(0, 0)]['skip_reason'], 'morph_targets')
        self.assertEqual(by_key[(1, 0)]['skip_reason'], 'skinned')
        self.assertEqual(by_key[(2, 0)]['role'], 'other')
        self.assertEqual(by_key[(2, 1)]['role'], 'hull')
        self.assertEqual(by_key[(2, 2)]['role'], 'interior')
        self.assertFalse(by_key[(2, 2)]['will_decimate'])

        # With --inside-cap 80 and inside_min_tris 20, inside_0 trims while tiny inside_1 stays intact.
        _, targets2 = D.plan_decimation(doc, hull_cap=120, inside_cap=80, inside_min_tris=20)
        self.assertIn((2, 1), targets2)
        self.assertIn((2, 2), targets2)
        self.assertNotIn((2, 3), targets2)
        self.assertEqual(targets2[(2, 2)], 72)

    def test_refuses_in_place_output(self):
        src = build_synthetic_ship(self.root / 'src')
        with self.assertRaisesRegex(ValueError, 'refusing in-place'):
            D.decimate_glb(src, src.parent, hull_cap=999999)

    def test_refuses_destruct_v2(self):
        src = build_synthetic_ship(self.root / 'src_v2', add_v2=True)
        doc, _ = D.read_glb_strict(src)
        with self.assertRaisesRegex(ValueError, 'voidsworn_destruct.v2'):
            D.plan_decimation(doc, hull_cap=100)

    def test_repack_preserves_everything_and_verifies(self):
        src = build_synthetic_ship(self.root / 'src', hull_grid=(16, 12), inside_grid=(10, 8))
        out_dir = self.root / 'out'
        orig_doc, orig_blob = D.read_glb_strict(src)

        # Replace hull primitive (2, 1) with a coarser 8x6 grid covering the exact same domain.
        hp, hn, hu, hc0, hc1, hi = _make_grid_mesh(8, 6, z_bump=0.08, x_span=1.0, y_span=0.4, uv_seam_x=0.0)
        attrs = dict(POSITION=hp, NORMAL=hn, TEXCOORD_0=hu, COLOR_0=hc0, COLOR_1=hc1)
        metas = dict(
            POSITION=dict(componentType=5126, type='VEC3', normalized=False),
            NORMAL=dict(componentType=5126, type='VEC3', normalized=False),
            TEXCOORD_0=dict(componentType=5126, type='VEC2', normalized=False),
            COLOR_0=dict(componentType=5121, type='VEC4', normalized=True),
            COLOR_1=dict(componentType=5123, type='VEC4', normalized=True),
        )
        new_doc, new_blob = D.repack_glb_with_primitives(
            orig_doc, orig_blob, {(2, 1): (attrs, metas, hi.astype(np.uint16))}
        )
        out_glb = out_dir / src.name
        D.write_glb_strict(out_glb, new_doc, new_blob)
        D.copy_external_textures(new_doc, src.parent, out_dir)

        verdict = D.verify_decimated_glb(src, out_glb)
        self.assertTrue(verdict['ok'], verdict['errors'])
        self.assertEqual(verdict['textures_verified'], 5)
        self.assertLess(verdict['out_glb_bytes'], verdict['orig_glb_bytes'])
        self.assertLess(verdict['ship_aabb_delta_pct'], 0.01)

        # CLI --verify-only and --dry-run work cleanly in plain Python.
        r_dry = subprocess.run([sys.executable, str(TOOL), str(src), '--dry-run', '--hull-cap', '120'],
                               text=True, capture_output=True)
        self.assertEqual(r_dry.returncode, 0, r_dry.stderr)
        self.assertEqual(json.loads(r_dry.stdout)['mode'], 'dry-run')

        r_ver = subprocess.run([sys.executable, str(TOOL), '--verify-only', str(src), str(out_glb)],
                               text=True, capture_output=True)
        self.assertEqual(r_ver.returncode, 0, r_ver.stderr)
        self.assertTrue(json.loads(r_ver.stdout)['ok'])

    def test_verification_catches_mutations(self):
        src = build_synthetic_ship(self.root / 'src', hull_grid=(10, 8), inside_grid=(6, 4))
        out_dir = self.root / 'out_bad'
        doc, blob = D.read_glb_strict(src)
        D.copy_external_textures(doc, src.parent, out_dir)

        # 1. Mutated image URI -> fail.
        bad_doc = copy.deepcopy(doc)
        bad_doc['images'][0]['uri'] = 'RENAMED.jpg'
        p1 = out_dir / 'T15_01.glb'
        D.write_glb_strict(p1, bad_doc, blob)
        v1 = D.verify_decimated_glb(src, p1, check_textures=False)
        self.assertFalse(v1['ok'])
        self.assertTrue(any('images' in e for e in v1['errors']))

        # 2. Mutated voidsworn_destruct -> fail.
        bad_doc = copy.deepcopy(doc)
        bad_doc['nodes'][5]['extras']['voidsworn_destruct']['interior_map_means']['changed'] = [0, 0, 0]
        D.write_glb_strict(p1, bad_doc, blob)
        v2 = D.verify_decimated_glb(src, p1, check_textures=False)
        self.assertFalse(v2['ok'])
        self.assertTrue(any('nodes' in e for e in v2['errors']))

        # 3. Corrupted sibling texture -> fail.
        D.write_glb_strict(p1, doc, blob)
        (out_dir / 'T15_01_base.jpg').write_bytes(b'corrupted')
        v3 = D.verify_decimated_glb(src, p1, check_textures=True)
        self.assertFalse(v3['ok'])
        self.assertTrue(any('SHA-256' in e for e in v3['errors']))

        # 4. AABB drift > 0.5% -> fail.
        hp, hn, hu, hc0, hc1, hi = _make_grid_mesh(6, 4, z_bump=0.08, x_span=1.08, y_span=0.4, uv_seam_x=0.0)
        attrs = dict(POSITION=hp, NORMAL=hn, TEXCOORD_0=hu, COLOR_0=hc0, COLOR_1=hc1)
        metas = dict(
            POSITION=dict(componentType=5126, type='VEC3', normalized=False),
            NORMAL=dict(componentType=5126, type='VEC3', normalized=False),
            TEXCOORD_0=dict(componentType=5126, type='VEC2', normalized=False),
            COLOR_0=dict(componentType=5121, type='VEC4', normalized=True),
            COLOR_1=dict(componentType=5123, type='VEC4', normalized=True),
        )
        drifted_doc, drifted_blob = D.repack_glb_with_primitives(
            doc, blob, {(2, 1): (attrs, metas, hi.astype(np.uint16))}
        )
        D.write_glb_strict(p1, drifted_doc, drifted_blob)
        v4 = D.verify_decimated_glb(src, p1, check_textures=False)
        self.assertFalse(v4['ok'])
        self.assertTrue(any('AABB delta' in e for e in v4['errors']))

    def test_blender_end_to_end_if_available(self):
        blender = os.environ.get('BLENDER_BIN')
        if not blender and DEFAULT_BLENDER.is_file():
            blender = str(DEFAULT_BLENDER)
        if not blender or not Path(blender).is_file():
            self.skipTest('Blender binary not available')

        src = build_synthetic_ship(self.root / 'src_blend', hull_grid=(24, 18), inside_grid=(14, 10))
        out_dir = self.root / 'out_blend'
        report = self.root / 'report.json'
        # Source hull = 24*18*2 = 864 tris -> decimate to 260 tris; inside intact.
        proc = subprocess.run(
            [
                blender, '--background', '--factory-startup', '--python-exit-code', '1', '-P', str(TOOL), '--',
                str(src), '--out', str(out_dir), '--hull-cap', '260', '--report', str(report),
            ],
            text=True,
            capture_output=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + '\n' + proc.stderr)
        data = json.loads(report.read_text(encoding='utf-8'))
        self.assertTrue(data['ok'], data['errors'])
        hull_row = [r for r in data['primitives'] if r['mat_name'] == 'T15_01_hull'][0]
        self.assertEqual(hull_row['orig_tris'], 864)
        self.assertLessEqual(hull_row['new_tris'], 280)
        self.assertGreaterEqual(hull_row['new_tris'], 200)
        self.assertEqual(hull_row['degen_tris'], 0)
        self.assertEqual(hull_row['bad_normals'], 0)
        self.assertLess(hull_row['aabb_delta_pct'], 0.5)
        self.assertEqual(data['textures_verified'], 5)
        # Verify source files untouched.
        self.assertEqual(
            hashlib.sha256((src.parent / 'T15_01_base.jpg').read_bytes()).hexdigest(),
            hashlib.sha256((out_dir / 'T15_01_base.jpg').read_bytes()).hexdigest(),
        )


if __name__ == '__main__':
    unittest.main()
