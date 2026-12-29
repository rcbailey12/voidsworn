"""Issue 4918: Stage 7 glTF frame hygiene tests (pure Python + NumPy, no Blender)."""
import ast, contextlib, io, json, sys, tempfile, unittest
from pathlib import Path
from unittest.mock import MagicMock
import numpy as np

HERE = Path(__file__).resolve().parent; SHARED = HERE.parent / 'blender/kits/shared'; sys.path[:0] = [str(HERE), str(SHARED)]
import check_export as CE, contract_selftest as CS, destruct_v2 as D2, destruct_v2_selftest as D2T, gltf_frame_clean as GFC
from test_nonship_export_clean import NonShipExport  # noqa: F401  look_warnings_selftest.py loads this module, so CI runs those cases too (issue 4964)
SHIP = str(HERE / 'ships/C15s_23.json')

def _check(shipj, d):
    argv, out = sys.argv, io.StringIO(); sys.argv = ['check_export.py', shipj, str(d), 'unbaked=1']
    try:
        with contextlib.redirect_stdout(out), unittest.TestCase().assertRaises(SystemExit) as ex: CE.main()
    finally: sys.argv = argv
    txt = out.getvalue(); return ex.exception.code, [l for l in txt.splitlines() if 'PROBLEM' in l], txt
_doc = lambda: dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[0])], nodes=[], meshes=[], materials=[dict(name='ext'), dict(name='in_0')], accessors=[], bufferViews=[], buffers=[dict(byteLength=0)])

class FrameCleanUnit(unittest.TestCase):
    def test_weld_random_corner_streams_against_byte_keys(self):
        rng = np.random.default_rng(4926)
        for _ in range(64):
            g = _doc()
            writer = D2.Writer(g, b'')
            n = int(rng.integers(3, 64)) * 3
            # Repeated positions with different segment labels, in arbitrary draw order.
            pos = rng.integers(-1, 2, (n, 3)).astype('f4')
            labels = np.column_stack((rng.integers(0, 4, n), np.zeros(n))).astype('f4')
            pos[-1], labels[-1] = pos[0], labels[0]
            idx = rng.permutation(n)
            fields = {'POSITION': writer.add(pos, 5126, 'VEC3', minmax=True),
                      D2.LABEL_ATTR: writer.add(labels, 5126, 'VEC2')}
            pr = dict(attributes=fields, indices=writer.add(idx, 5123, 'SCALAR'))
            g['meshes'].append(dict(primitives=[pr]))
            buf, removed = GFC.weld_exact_vertices(g, bytes(writer.blob), 'test')
            keys = [p.tobytes() + s.tobytes() for p, s in zip(pos, labels)]
            self.assertEqual(removed, n - len(set(keys)))
            got = GFC._view(g, buf, pr['indices']).ravel()
            for key, ref in [('POSITION', pos), (D2.LABEL_ATTR, labels)]:
                self.assertEqual(GFC._view(g, buf, fields[key])[got].tobytes(), ref[idx].tobytes())

    def test_exact_weld_preserves_every_indexed_corner_and_a16(self):
        g = _doc()
        W = D2.Writer(g, b'')
        streams = dict(POSITION=[0, 0, 0], NORMAL=[0, 0, 1], TANGENT=[1, 0, 0, 1],
                       TEXCOORD_0=[0, 0], COLOR_0=[255, 255, 255, 0], CUSTOM0=[0, 0],
                       _MASK=[1], MORPH=[0, 0, 0])
        streams[D2.LABEL_ATTR] = [1, 0]
        n = len(streams) + 4
        at = {}
        for i, (key, row) in enumerate(streams.items()):
            a = np.tile(row, (n, 1)).astype(np.float32)
            if key == 'POSITION':
                a[1, 0], a[2, 1] = 1, 1
            if key == 'NORMAL':
                a[i + 4] = [0, 1, 0]
            elif key == 'TANGENT':
                a[i + 4, 3] = -1
            else:
                a[i + 4, 0] = 1e-8 if key == 'POSITION' else 2
            if key == '_MASK':
                at[key] = W.add(a.ravel(), 5126, 'SCALAR', 34962)
            else:
                at[key] = W.add(a, 5121 if key == 'COLOR_0' else 5126, 'VEC' + str(len(row)), 34962, key == 'POSITION')
        g['accessors'][at['COLOR_0']]['normalized'] = True
        idx = np.array([[k, 1, 2] for k in [0, *range(3, n)]], np.uint16).ravel()
        pr = dict(attributes=at, targets=[dict(POSITION=at.pop('MORPH'))],
                  indices=W.add(idx, 5123, 'SCALAR', 34963))
        g['meshes'].append(dict(primitives=[pr]))
        def corners(blob):
            ix = GFC._view(g, blob, pr['indices']).ravel()
            return [GFC._view(g, blob, k)[ix].tobytes() for k in (*at.values(), pr['targets'][0]['POSITION'])]
        original = bytes(W.blob)
        before = corners(original)
        self.assertEqual(GFC.weld_exact_vertices(g, original, 'C19_51'), (original, 0))
        welded, count = GFC.weld_exact_vertices(g, original, 'test')
        self.assertEqual((count, corners(welded)), (1, before))
        self.assertTrue(g['accessors'][at['COLOR_0']]['normalized'])
        self.assertEqual(GFC.weld_exact_vertices(g, welded, 'test'), (welded, 0))

    def test_thresholds_pole_safe_repair_exact_w_and_empty_mesh_reject(self):
        self.assertEqual((GFC.FACE_AREA_MIN, GFC.FRAME_SIN_MIN, GFC.FRAME_LEN_MIN), (CE.FACE_AREA_MIN, CE.FRAME_SIN_MIN, CE.FRAME_LEN_MIN))
        g = _doc(); W = D2.Writer(g, b'')
        pos = np.array([[0,0,0],[.2,0,0],[.2,.2,0],[0,.2,0],[0,0,.2],[.2,0,.2],[0,.2,.2],[.2,.2,.2]], np.float32)
        nrm = np.array([[1,0,0],[-1,0,0],[0,1,0],[0,1,0],[0,1,0],[0,1,0],[0,0,0],[0,1,0]], np.float32)
        tan = np.array([[0,0,0,1],[0,0,0,-1],[0,1,0,1],[.2,.05,0,0],[np.nan,0,0,np.nan],[np.inf,0,0,-np.inf],[1,0,0,.9999945],[1,0,0,-1]], np.float32)
        idx = np.array([[0,1,2],[2,3,4],[4,5,6],[5,6,7],[0,1,1]], np.uint16)
        pr = dict(material=0, indices=W.add(idx.ravel(), 5123, 'SCALAR', 34963), attributes=dict(POSITION=W.add(pos, 5126, 'VEC3', 34962, minmax=True), NORMAL=W.add(nrm, 5126, 'VEC3', 34962), TANGENT=W.add(tan, 5126, 'VEC4', 34962)))
        g['meshes'].append(dict(primitives=[pr])); g['nodes'].append(dict(name='hull', mesh=0)); valid_bytes = tan[7].tobytes()
        blob, st = GFC.clean_gltf_frames(g, bytes(W.blob)); self.assertEqual((st['collapsed_dropped'], st['primitives_touched']), (1, 1)); self.assertGreaterEqual(st['tangents_repaired'], 7)
        nt, nn, ni = CE.accessor(g, blob, pr['attributes']['TANGENT']), CE.accessor(g, blob, pr['attributes']['NORMAL']), CE.accessor(g, blob, pr['indices']).reshape(-1, 3)
        self.assertEqual((len(ni), len(blob) % 4, tuple(a.tolist() for a in CE.frame_faults(pos, ni, nn, nt))), (4, 0, ([], [])))
        self.assertTrue(all(bv['byteOffset'] % 4 == 0 for bv in g['bufferViews']) and np.isin(nt[:, 3], (-1.0, 1.0)).all())
        for k, w in ((0, 1.0), (1, -1.0)): self.assertTrue(abs(float(np.dot(nn[k], nt[k, :3]))) < 1e-6 and abs(float(np.linalg.norm(nt[k, :3])) - 1.0) < 1e-5 and float(nt[k, 3]) == w)
        np.testing.assert_allclose(nt[3], [1, 0, 0, 1], atol=1e-5); self.assertEqual((float(nt[4, 3]), float(nt[5, 3]), float(nt[6, 3]), nt[7].tobytes()), (1.0, 1.0, 1.0, valid_bytes))
        self.assertEqual(GFC.clean_gltf_frames(g, blob), (blob, dict(collapsed_dropped=0, tangents_repaired=0, primitives_touched=0)))
        g0 = _doc(); W0 = D2.Writer(g0, b''); g0['meshes'].append(dict(primitives=[dict(material=0, attributes=dict(POSITION=W0.add(np.array([[0,0,0],[0,0,0],[.1,0,0]], np.float32), 5126, 'VEC3', 34962, minmax=True)))])); g0['nodes'].append(dict(name='skin_0', mesh=0))
        with self.assertRaisesRegex(ValueError, 'skin_0'): GFC.clean_gltf_frames(g0, bytes(W0.blob))

    def test_interleaved_stride_non_indexed_targets_and_multi_primitive(self):
        g = _doc(); g['nodes'].append(dict(name='ship', mesh=0, extras=dict(voidsworn_destruct=dict(interior_materials=['in_0']))))
        verts = np.zeros((4, 10), '<f4'); verts[:, :3] = [[0,0,0],[.2,0,0],[.2,0,.2],[0,0,.2]]; verts[:, 3:6] = [[0,1,0],[1,0,0],[0,1,0],[0,1,0]]; verts[:, 6:] = [[1,0,0,1],[0,0,0,-1],[1,0,0,1],[1,0,0,1]]
        blob = bytearray(b'\xaa' * 16 + verts.tobytes()); idx_raw = np.array([0,1,2,0,2,3,0,2,2], '<u2').tobytes()
        g['bufferViews'] += [dict(buffer=0, byteOffset=16, byteLength=verts.nbytes, byteStride=40, target=34962), dict(buffer=0, byteOffset=len(blob), byteLength=len(idx_raw), target=34963)]; blob += idx_raw
        g['accessors'] += [dict(bufferView=0, byteOffset=o, componentType=5126, count=4, type=t) for o, t in ((0, 'VEC3'), (12, 'VEC3'), (24, 'VEC4'))] + [dict(bufferView=1, componentType=5123, count=9, type='SCALAR')]
        p0 = dict(material=0, attributes=dict(POSITION=0, NORMAL=1, TANGENT=2), indices=3); W = D2.Writer(g, bytes(blob))
        p_ni = np.array([[0,0,0],[.3,0,0],[0,0,.3],[1,0,0],[1,0,0],[2,0,0]], np.float32); t_ni = np.array([[1,0,0,1],[0,0,0,0],[1,0,0,1],[0,0,0,0],[0,0,0,0],[0,0,0,0]], np.float32); d_ni = np.array([[0,.1,0],[0,.2,0],[0,.3,0],[9,9,9],[9,9,9],[9,9,9]], np.float32)
        p1 = dict(material=0, attributes=dict(POSITION=W.add(p_ni, 5126, 'VEC3', 34962, minmax=True), TANGENT=W.add(t_ni, 5126, 'VEC4', 34962)), targets=[dict(POSITION=W.add(d_ni, 5126, 'VEC3', 34962))])
        p2 = dict(material=1, attributes=dict(POSITION=W.add(p_ni, 5126, 'VEC3', 34962), TANGENT=W.add(t_ni, 5126, 'VEC4', 34962)))
        g['meshes'].append(dict(primitives=[p0, p1, p2])); g['buffers'][0]['byteLength'] = len(W.blob); out, st = GFC.clean_gltf_frames(g, bytes(W.blob))
        self.assertEqual((st, CE.accessor(g, out, p0['attributes']['TANGENT'])[0].tobytes(), CE.accessor(g, out, p0['indices']).size), (dict(collapsed_dropped=2, tangents_repaired=2, primitives_touched=2), verts[0, 6:].tobytes(), 6))
        np.testing.assert_allclose(CE.accessor(g, out, p0['attributes']['POSITION']), verts[:, :3]); self.assertTrue('indices' not in p1 and len(CE.accessor(g, out, p1['attributes']['POSITION'])) == 3)
        np.testing.assert_allclose(CE.accessor(g, out, p1['targets'][0]['POSITION']), d_ni[:3])
        self.assertEqual(tuple(a.tolist() for a in CE.frame_faults(CE.accessor(g, out, p1['attributes']['POSITION']), np.arange(3).reshape(1, 3), None, CE.accessor(g, out, p1['attributes']['TANGENT']))), ([], []))
        self.assertEqual((CE.accessor(g, out, p2['attributes']['POSITION']).tobytes(), CE.accessor(g, out, p2['attributes']['TANGENT']).tobytes()), (p_ni.tobytes(), t_ni.tobytes()))

    def test_check_export_fail_before_pass_after_iris_skin_nan_and_joint_face(self):
        ship = json.loads(Path(SHIP).read_text(encoding='utf-8'))
        for indexed in (True, False):
            with self.subTest(indexed=indexed), tempfile.TemporaryDirectory(prefix='gfc-ce-') as d:
                code = CS.build(ship, d); g, blob = CE.read_glb(str(Path(d, code + '.glb'))); W = D2.Writer(g, blob); g['materials'].append(dict(name=code + '_joint')); joint_orig = None
                for name, mat, kind in (('iris_L2', '_parts', None), ('skin_0', '_hull', None), ('joint_0_s0_s1', '_joint', 'joint_face')):
                    shape = dict(g['meshes'][0]['primitives'][1], material=[m['name'] for m in g['materials']].index(code + mat))
                    g['nodes'][0]['children'].append(len(g['nodes'])); g['nodes'].append(dict(name=name, mesh=len(g['meshes']), extras=dict(kind=kind) if kind else {})); g['meshes'].append(dict(primitives=[shape]))
                for n in g['nodes']:
                    for pr in (g['meshes'][n['mesh']]['primitives'] if 'mesh' in n else ()):
                        pos = D2.read(g, blob, pr['attributes']['POSITION'])[D2.read(g, blob, pr['indices']).ravel()]; pos = np.concatenate((pos, pos[-3:])); pos[-1] = pos[-2]
                        a, b, c = pos[:-3:3], pos[1:-3:3], pos[2:-3:3]; u = lambda v: v / np.linalg.norm(v, axis=1)[:, None]
                        nrm = np.concatenate((np.repeat(u(np.cross(b - a, c - a)), 3, 0), np.tile([1, 0, 0], (3, 1)))).astype(np.float32)
                        tan = np.column_stack((np.concatenate((np.repeat(u(b - a), 3, 0), np.zeros((3, 3)))), np.ones(len(pos)))).astype(np.float32)
                        nrm[0] = [1, 0, 0]; tan[0] = [0, 0, 0, 1]; tan[1, :3] = nrm[1]; tan[-1] = np.nan
                        pr['attributes'] = dict(POSITION=W.add(pos, 5126, 'VEC3', 34962, minmax=True), NORMAL=W.add(nrm, 5126, 'VEC3', 34962), TANGENT=W.add(tan, 5126, 'VEC4', 34962))
                        if indexed: pr['indices'] = W.add(np.arange(len(pos), dtype=np.uint32), 5125, 'SCALAR', 34963)
                        else: pr.pop('indices', None)
                        if n['name'] == 'iris_L2': pr['targets'] = [dict(POSITION=W.add(np.zeros_like(pos), 5126, 'VEC3', 34962))]
                        if n['name'] == 'joint_0_s0_s1': joint_orig = (pos.tobytes(), tan.tobytes())
                blob = D2.compact(g, bytes(W.blob)); D2T.put(d, code, g, blob); rc0, probs0, _ = _check(SHIP, d)
                self.assertEqual(rc0, 1); self.assertTrue(any('iris_L2' in p for p in probs0) and any('skin_0' in p for p in probs0))
                blob, st = GFC.clean_gltf_frames(g, blob); D2T.put(d, code, g, blob); self.assertEqual(_check(SHIP, d)[:2], (0, [])); self.assertGreaterEqual(st['collapsed_dropped'], 4)
                spr = g['meshes'][next(n for n in g['nodes'] if n.get('name') == 'skin_0')['mesh']]['primitives'][0]; self.assertTrue(np.isfinite(CE.accessor(g, blob, spr['attributes']['TANGENT'])).all())
                jpr = g['meshes'][next(n for n in g['nodes'] if n.get('name') == 'joint_0_s0_s1')['mesh']]['primitives'][0]
                self.assertEqual((CE.accessor(g, blob, jpr['attributes']['POSITION']).tobytes(), CE.accessor(g, blob, jpr['attributes']['TANGENT']).tobytes()), joint_orig)

    def test_destruct_v2_pipeline_fixes_seam_cuts_interiors_and_exact_w(self):
        ship = json.loads(Path(SHIP).read_text(encoding='utf-8'))
        for same_sign_in in (False, True):
            with self.subTest(same_sign_in=same_sign_in), tempfile.TemporaryDirectory(prefix='gfc-v2-') as d:
                code = CS.build(ship, d); g, blob = D2T.build(d, code); W = D2.Writer(g, blob)
                for pr in g['meshes'][g['nodes'][0]['mesh']]['primitives']:
                    pos = D2.read(g, blob, pr['attributes']['POSITION']); idx = D2.read(g, blob, pr['indices']).reshape(-1, 3)
                    if 'NORMAL' in pr['attributes']: nrm = D2.read(g, blob, pr['attributes']['NORMAL'])
                    else:
                        nrm = np.zeros_like(pos); fn = np.cross(pos[idx[:, 1]] - pos[idx[:, 0]], pos[idx[:, 2]] - pos[idx[:, 0]])
                        for k in range(3): np.add.at(nrm, idx[:, k], fn)
                        nrm /= np.maximum(np.linalg.norm(nrm, axis=1, keepdims=True), 1e-12); pr['attributes']['NORMAL'] = W.add(nrm, 5126, 'VEC3', 34962)
                    t0 = np.cross(np.where((np.abs(nrm[:, 1]) < 0.9)[:, None], [0., 1., 0.], [1., 0., 0.]), nrm); t0 /= np.maximum(np.linalg.norm(t0, axis=1, keepdims=True), 1e-12)
                    mat = g['materials'][pr['material']]['name']
                    if same_sign_in and mat == code + '_inside_skin':  # same w=+1 with 8-deg rotation across x=0.15
                        ang = np.radians(8.0); t_rot = t0 * np.cos(ang) + np.cross(nrm, t0) * np.sin(ang)
                        tan = np.column_stack((np.where((pos[:, 0] > 0.15)[:, None], t_rot, t0), np.ones(len(pos)))).astype(np.float32)
                    else:
                        sgn = np.where(pos[:, 0] > 0.15, 1., -1.)[:, None]; tan = np.column_stack((t0 * sgn, sgn[:, 0])).astype(np.float32)
                    if mat == code + '_hull':
                        bv = len(pos); pos = np.vstack((pos, np.array([[0.1500011, 0.08, 0.0], [-0.25, 0.08, 0.0], [-0.25, 0.08, 0.1]], np.float32)))
                        nrm = np.vstack((nrm, np.tile([0, 1, 0], (3, 1)).astype(np.float32))); tan = np.vstack((tan, np.array([[1,0,0,1],[-1,0,0,-1],[-1,0,0,-1]], np.float32)))
                        idx = np.vstack((idx, [[bv, bv + 1, bv + 2], [0, 0, 1]]))
                        pr['attributes']['POSITION'] = W.add(pos, 5126, 'VEC3', 34962, minmax=True); pr['attributes']['NORMAL'] = W.add(nrm, 5126, 'VEC3', 34962); pr['indices'] = W.add(idx.ravel().astype(np.uint32), 5125, 'SCALAR', 34963)
                    pr['attributes']['TANGENT'] = W.add(tan, 5126, 'VEC4', 34962)
                blob, st1 = GFC.clean_gltf_frames(g, D2.compact(g, bytes(W.blob))); self.assertEqual(st1['collapsed_dropped'], 1)
                blob, v2 = D2.apply(g, blob, code, D2T.ROOMS); self.assertGreater(v2['cut_triangles'], 0)
                interiors = set(g['nodes'][0]['extras']['voidsworn_destruct']['interior_materials']); root_prims = g['meshes'][g['nodes'][0]['mesh']]['primitives']
                in_prims = [pr for pr in root_prims if g['materials'][pr['material']]['name'] in interiors]; in_tris = [CE.accessor(g, blob, pr['indices']).size for pr in in_prims]
                skin_t = CE.accessor(g, blob, next(pr for pr in in_prims if g['materials'][pr['material']]['name'] == code + '_inside_skin')['attributes']['TANGENT'])
                if same_sign_in: self.assertTrue(np.isin(skin_t[:, 3], (-1.0, 1.0)).all() and not np.allclose(np.linalg.norm(skin_t[:, :3], axis=1), 1.0, atol=1e-4))
                else: self.assertFalse(np.isin(skin_t[:, 3], (-1.0, 1.0)).all())
                sj = Path(d, 'on.json'); sj.write_text(json.dumps(dict(ship, destruct_v2=True)), encoding='utf-8'); D2T.put(d, code, g, blob)
                rc_mid, probs_mid, _ = _check(str(sj), d); self.assertEqual(rc_mid, 1); self.assertTrue(any('issue 4908' in p for p in probs_mid))
                blob, st2 = GFC.clean_gltf_frames(g, blob, repair_interior_tangents=True); self.assertTrue(st2['collapsed_dropped'] > 0 and st2['tangents_repaired'] > 0)
                self.assertEqual([CE.accessor(g, blob, pr['indices']).size for pr in in_prims], in_tris)
                for pr in root_prims: t = CE.accessor(g, blob, pr['attributes']['TANGENT']); self.assertTrue(np.isfinite(t).all() and np.isin(t[:, 3], (-1.0, 1.0)).all() and np.allclose(np.linalg.norm(t[:, :3], axis=1), 1.0, atol=1e-4))
                blob, _ = GFC.weld_exact_vertices(g, blob, code)
                D2T.put(d, code, g, blob); self.assertEqual(_check(str(sj), d)[:2], (0, []))

    def test_paint_stack_triangulate_skips_clean_and_preserves_normals(self):
        fn = next(n for n in ast.parse((SHARED / 'paint_stack.py').read_text(encoding='utf-8')).body if isinstance(n, ast.FunctionDef) and n.name == 'triangulate_for_tangents')
        bm_m = MagicMock(); bm_inst = bm_m.new.return_value; env = dict(bpy=MagicMock(), bmesh=bm_m, np=np); exec(compile(ast.Module([fn], []), 'paint_stack.py', 'exec'), env)
        def mk(verts, faces, normals, sk=None):
            co, lv, cn, nf = np.asarray(verts, np.float32).ravel(), np.asarray(faces, np.int32).ravel(), np.asarray(normals, np.float32).ravel(), len(faces)
            fg = lambda src: (lambda prop, out: out.__setitem__(slice(None), src[prop])); me = MagicMock(shape_keys=sk, has_custom_normals=True); me.polygons.__iter__.return_value = iter([])
            me.vertices.__len__.return_value, me.polygons.__len__.return_value, me.loops.__len__.return_value = len(verts), nf, len(lv)
            for col, prop, val in ((me.vertices, 'co', co), (me.loops, 'vertex_index', lv), (me.corner_normals, 'vector', cn)): col.foreach_get.side_effect = fg({prop: val})
            me.polygons.foreach_get.side_effect = fg(dict(loop_total=np.full(nf, 3, np.int32), loop_start=np.arange(0, nf * 3, 3, np.int32))); obj = MagicMock(data=me); obj.matrix_world.to_3x3.return_value = np.eye(3); return obj, me
        env['triangulate_for_tangents'](mk([[0,0,0],[1,0,0],[0,1,0]], [[0,1,2]], [[0,0,1]] * 3)[0]); bm_m.new.assert_not_called()
        env['triangulate_for_tangents'](mk([[0,0,0],[1,0,0],[0,1,0]], [[0,1,2],[0,1,1]], [[0,0,1]] * 6, sk=MagicMock())[0]); bm_m.new.assert_not_called()
        dirty, dme = mk([[0,0,0],[1,0,0],[0,1,0]], [[0,1,2],[0,1,1]], [[0,.6,.8]] * 3 + [[1,0,0]] * 3); bm_inst.faces.__getitem__.side_effect = ['f0', 'f1'].__getitem__; bm_inst.to_mesh.side_effect = lambda m: setattr(m.loops.__len__, 'return_value', 3)
        env['triangulate_for_tangents'](dirty); bm_m.ops.delete.assert_called_once_with(bm_inst, geom=['f1'], context='FACES_ONLY'); np.testing.assert_allclose(dme.normals_split_custom_set.call_args.args[0], [[0, .6, .8]] * 3, atol=1e-6)

if __name__ == '__main__': unittest.main(verbosity=2, warnings='ignore')
