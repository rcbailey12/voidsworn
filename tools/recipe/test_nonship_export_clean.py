"""Issue 4964: every station, bay, map prop and wreck exporter cleans its GLB (pure Python + NumPy, no Blender).
Each exporter's own export function runs against a stub bpy whose glTF exporter writes a GLB with planted faults."""
import ast, contextlib, io, json, re, shutil, struct, sys, tempfile, types, unittest
from pathlib import Path
from unittest.mock import MagicMock, patch
import numpy as np

HERE = Path(__file__).resolve().parent; BLENDER = HERE.parent / 'blender'; sys.path.insert(0, str(HERE))
import destruct_v2 as D2, gltf_frame_clean as GFC

PNG = b'\x89PNG\r\n\x1a\n' + bytes(range(9))
FULL, KEPT = 5, 3  # triangles per node before and after
corners = lambda gap: [[-1, -1, 0], [0, -1, 0], [0, 0, 0], [-1, 0, 0], [0, gap, 0]]  # corners 2 and 4 share one place, or sit gap apart


def dirty(path, names, gap=0, scale=1):
    """Per node: a rigged, painted surface (two good faces, one collapsed) and one with no UVs, tangents or material (one and one)."""
    g = dict(asset=dict(version='2.0'), scene=0, scenes=[dict(nodes=[0])], materials=[dict(name='paint')], accessors=[], bufferViews=[],
             meshes=[], buffers=[{}], nodes=[dict(name='root', scale=[scale] * 3, extras=dict(kit='k', joints_json='{"core": [1]}'), children=[1])])
    W = D2.Writer(g, b''); f4 = lambda rows, kind: W.add(np.array(rows, 'f4'), 5126, kind, minmax=kind == 'VEC3')
    g['nodes'].append(dict(name='pivot', translation=[0, 2, 0], rotation=[0, 0, .6, .8], children=[]))
    pos = corners(gap)
    for i, name in enumerate(names):
        paint = W.add(np.arange(20).reshape(5, 4) * 3000 + i, 5123, 'VEC4'); g['accessors'][paint]['normalized'] = True
        skin = dict(POSITION=f4(pos, 'VEC3'), NORMAL=f4([[0, 0, 1]] * 5, 'VEC3'), COLOR_0=paint, TEXCOORD_0=f4(np.arange(10).reshape(5, 2) / 9, 'VEC2'),
                    TANGENT=f4([[1, 0, 0, 1], [0, 0, 1, 1], [np.nan, 0, 0, 1], [0, 0, 0, 0], [0, 1, 0, -1]], 'VEC4'), _T2_MODULE=f4([[7]] * 5, 'SCALAR'),
                    JOINTS_0=W.add(np.zeros((5, 4)), 5121, 'VEC4'), WEIGHTS_0=f4([[1, 0, 0, 0]] * 5, 'VEC4'))
        bare = dict(POSITION=f4(np.array(pos)[[0, 1, 2, 2, 3, 4]], 'VEC3'), NORMAL=f4([[0, 0, 1]] * 6, 'VEC3'), COLOR_0=f4(np.arange(24).reshape(6, 4) / 23, 'VEC4'))
        g['meshes'].append(dict(primitives=[dict(attributes=skin, material=0, indices=W.add([0, 1, 2, 2, 4, 3, 0, 2, 3], 5123, 'SCALAR')), dict(attributes=bare)]))
        g['nodes'][1]['children'].append(len(g['nodes'])); g['nodes'].append(dict(name=name, mesh=i, skin=0, extras=dict(module='m%d' % i, debris_rate=.2)))
    g['skins'] = [dict(joints=[1], inverseBindMatrices=f4([np.eye(4).ravel()], 'MAT4'))]
    g['animations'] = [dict(channels=[dict(sampler=0, target=dict(node=1, path='rotation'))], samplers=[dict(input=f4([[0], [1]], 'SCALAR'), output=f4([[0, 0, 0, 1], [0, 0, 1, 0]], 'VEC4'))])]
    W.blob += PNG; g['bufferViews'].append(dict(buffer=0, byteOffset=len(W.blob) - len(PNG), byteLength=len(PNG))); g['images'] = [dict(name='t', mimeType='image/png', bufferView=len(g['bufferViews']) - 1)]
    W.blob += b'\0' * (-len(W.blob) % 4); g['buffers'][0]['byteLength'] = len(W.blob); js = json.dumps(g).encode(); js += b' ' * (-len(js) % 4)
    Path(path).write_bytes(struct.pack('<4sIII4s', b'glTF', 2, 28 + len(js) + len(W.blob), len(js), b'JSON') + js + struct.pack('<I4s', len(W.blob), b'BIN\0') + W.blob)


def read(path):
    d = Path(path).read_bytes(); n = struct.unpack_from('<I', d, 12)[0]; assert struct.unpack_from('<I', d, 8)[0] == len(d); return json.loads(d[20:20 + n]), d[28 + n:]


def exporter(rel, names, base=BLENDER, **stubs):
    """Run the real file up to its last function, so nothing builds. Its imports and the clean_glb it binds are the real ones."""
    bpy = MagicMock(); bpy.ops.export_scene.gltf.side_effect = lambda filepath, **_: (dirty(filepath, names), {'FINISHED'})[1]
    path = base / rel; tree = ast.parse(path.read_text(encoding='utf-8')); last = max(i for i, n in enumerate(tree.body) if isinstance(n, ast.FunctionDef))
    mod = types.ModuleType(path.stem); mod.__file__ = str(path); blender = {m: MagicMock() for m in ('bmesh', 'mathutils', 'mathutils.bvhtree', 'mathutils.geometry')}
    with patch.dict(sys.modules, dict(blender, bpy=bpy)), patch.object(sys, 'path', [str(path.parent), *(p for p in sys.path if Path(p) != HERE)]), patch.object(sys, 'argv', ['x']):
        for m in ('gltf_frame_clean', 'destruct_v2'): sys.modules.pop(m)  # the exporter must find them by its own path line
        exec(compile(ast.Module(tree.body[:last + 1], []), str(path), 'exec'), mod.__dict__)
    vars(mod).update(stubs); return mod, bpy


class NonShipExport(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup); self.out = Path(self.tmp.name)
        quiet = contextlib.redirect_stdout(io.StringIO()); quiet.__enter__(); self.addCleanup(quiet.__exit__, None, None, None)

    def cleaned(self, name, nodes):
        g, _ = read(self.out / name); self.assertEqual(GFC._tris(g), {n: KEPT for n in nodes}); return g

    def test_clean_glb_fixes_faults_and_keeps_the_rest(self):
        p = self.out / 'a.glb'; dirty(p, ['a', 'b']); g0, b0 = read(p); self.assertEqual(GFC.clean_glb(p), {'a': 2, 'b': 2}); g, b = read(p)
        self.assertEqual([g[k] for k in ('nodes', 'materials', 'scenes')], [g0[k] for k in ('nodes', 'materials', 'scenes')])
        for m0, m in zip(g0['meshes'], g['meshes']):
            for q0, q, keep in zip(m0['primitives'], m['primitives'], ([0, 1, 2, 0, 2, 3], [0, 1, 2])):
                self.assertEqual((q0['attributes'].keys(), q0.get('material')), (q['attributes'].keys(), q.get('material')))
                at = D2.read(g, b, q['indices']).ravel() if 'indices' in q else np.arange(3); self.assertEqual(at.tolist(), keep)
                for k, i in q['attributes'].items():
                    v = D2.read(g, b, i)[at]
                    if k != 'TANGENT': self.assertEqual(v.tobytes(), D2.read(g0, b0, q0['attributes'][k])[keep].tobytes(), k); continue
                    self.assertTrue(np.allclose(np.linalg.norm(v[:, :3], axis=1), 1) and np.allclose(v[:, 2], 0) and np.isin(v[:, 3], (-1, 1)).all())
        for take in (lambda d: d['skins'][0]['inverseBindMatrices'], lambda d: d['animations'][0]['samplers'][0]['input'], lambda d: d['animations'][0]['samplers'][0]['output']):
            self.assertEqual(D2.read(g, b, take(g)).tobytes(), D2.read(g0, b0, take(g0)).tobytes())
        v = g['bufferViews'][g['images'][0]['bufferView']]; self.assertEqual(b[v['byteOffset']:v['byteOffset'] + v['byteLength']], PNG)
        raw, when = p.read_bytes(), p.stat().st_mtime_ns; self.assertFalse(GFC.clean_glb(p)); self.assertEqual((p.read_bytes(), p.stat().st_mtime_ns), (raw, when))
        for bad in (b'', raw[:16] + b'XXXX' + raw[20:]): p.write_bytes(bad); self.assertRaises(ValueError, GFC.clean_glb, p)

    def test_station_and_outpost_match_their_reports(self):
        move = MagicMock(); objs = [types.SimpleNamespace(parent=p, data=MagicMock(), select_set=MagicMock()) for p in (move, None)]
        for ob in objs: ob.copy = lambda ob=ob: ob
        rows = {'core|trim|False': dict(collapsed=2), 'arm|edge|False': dict(collapsed=0), 'arm|edge|False|moving': dict(collapsed=2)}
        wrong = dict(rows, **{'core|trim|False': dict(collapsed=4), 'arm|edge|False|moving': dict(collapsed=0)})  # the same total, in the wrong mesh
        mod, bpy = exporter('kits/hegemony_station/production.py', ['T2_structure', 'T2_moving_mesh']); bpy.context.scene.render.fps = 24
        mod.export_station(MagicMock(), move, objs, self.out, rows); self.cleaned('station_T2_review.glb', ['T2_structure', 'T2_moving_mesh'])
        self.assertEqual((self.out / 'station_T2.glb').read_bytes(), (self.out / 'station_T2_review.glb').read_bytes())
        self.assertRaises(RuntimeError, mod.export_station, MagicMock(), move, objs, self.out, wrong)
        mod, _ = exporter('kits/hegemony_station/outpost_production.py', ['outpost_structure']); mod.export(MagicMock(), move, objs, self.out, dict(a=rows['core|trim|False']))
        self.cleaned('station_outpost.glb', ['outpost_structure']); self.assertRaises(RuntimeError, mod.export, MagicMock(), move, objs, self.out, dict(a=dict(collapsed=3)))

    def test_station_report_keeps_source_and_cleaned_counts_apart(self):
        mod, _ = exporter('kits/hegemony_station/production.py', []); row = lambda n, lost, inside: dict(triangles=n, collapsed=lost, inside=inside)
        rows = lambda: {'core|rack|True': row(9, 2, True), 'arm|edge|False': row(6, 1, False), 'core|trim|False': row(4, 0, False)}
        after = dict(rows(), extra=row(5, 1, False)); changed, allowed = ['arm|edge|False'], {'arm|edge|False'}
        self.assertEqual(mod.count_clean(rows(), rows(), after, changed, allowed), dict(triangles=20, inside_triangles=7, baseline_inside_triangles=7, before_clean=dict(triangles=24, inside_triangles=9)))
        self.assertEqual(([r['triangles'] for r in after.values()], sorted(changed), allowed), ([7, 5, 4, 4], ['arm|edge|False', 'core|rack|True'], {'arm|edge|False', 'core|rack|True'}))

    def test_report_and_cleaner_agree_on_a_sliver_at_the_limit(self):
        class Data(list): foreach_get = lambda self, _, out: out.__setitem__(slice(None), np.ravel(self))
        mod, _ = exporter('kits/hegemony_station/production.py', []); p = self.out / 's.glb'; gap = 9.09e-13  # under 1e-12 as built, over it at the outpost's scale
        mesh = MagicMock(vertices=Data(corners(gap)), loop_triangles=Data([[0, 1, 2], [2, 4, 3], [0, 2, 3], [0, 1, 2], [2, 3, 4]])); ob = MagicMock(parent=None); ob.evaluated_get.return_value.to_mesh.return_value = mesh
        ob.__getitem__.side_effect = dict(module='core', zone='trim', inside=False).get
        for scale, lost in ((1, 2), (1.34, 0)):
            dirty(p, ['T2_structure'], gap, scale); rows = mod.signature([ob], scale); self.assertEqual([r['collapsed'] for r in rows.values()], [lost])
            mod.clean_export(p, rows); self.assertEqual(GFC._tris(read(p)[0]), {'T2_structure': FULL - lost})

    def test_debris_is_cleaned_from_every_layout_that_builds_it(self):
        kit = 'kits/hegemony_station/debris.py'; layouts = [BLENDER]
        for job in ('publish_station.ps1', 'colab_review_bench.ps1'):  # only the recipe files that job really unpacks
            pin = self.out / job; bundled = re.findall(r'tools/recipe/\w+\.py', (HERE.parent / 'pc/jobs' / job).read_text(encoding='utf-8')); layouts.append(pin / 'tools/blender')
            for f in ('tools/blender/' + kit, *bundled): (pin / f).parent.mkdir(parents=True, exist_ok=True); shutil.copyfile(HERE.parents[1] / f, pin / f)
        for base in layouts:
            mod, _ = exporter(kit, [], base); p = self.out / 'd.glb'; dirty(p, ['T2_a', 'T2_b']); rows = [dict(name=n, triangles=FULL) for n in ('T2_a', 'T2_b')]
            mod.clean_export(p, rows); self.cleaned('d.glb', ['T2_a', 'T2_b']); self.assertEqual([r['triangles'] for r in rows], [KEPT, KEPT])
        src = Path(mod.__file__).read_text(encoding='utf-8'); order = [src.index(s) for s in ('export_scene.gltf(', "clean_export(args.out/'station_T2_debris.glb'", 'report = dict(', 'frame_clean=True,')]; self.assertEqual(order, sorted(order))

    def test_bays_props_and_wrecks(self):
        bay, _ = exporter('kits/shipyard_bay/build_bay_kit.py', ['rail', 'tower']); stats = dict(rail=dict(tris=FULL), tower=dict(tris=FULL))
        bay.export_glb(MagicMock(), {}, self.out / 'kit.glb', stats); self.cleaned('kit.glb', stats); self.assertEqual(stats, dict(rail=dict(tris=KEPT), tower=dict(tris=KEPT)))
        part = MagicMock(); part.data.loop_triangles = range(FULL); part.data.vertices = range(4); part.data.materials = []
        fac, _ = exporter('kits/shipyard_bay/build_faction_bays.py', ['arch'], **{k: MagicMock(return_value=part) for k in ('_load_faction_images', '_build_faction_materials', '_create_part_object', '_bake_faction_uv_and_wear')})
        fac.BAY_CONFIGS['chorus']['parts_mod'] = MagicMock(BUILDERS=dict(arch=MagicMock())); made = fac.build_faction_bay('chorus', self.out, self.out / 'chorus.glb', reuse_tiles=True)
        self.cleaned('chorus.glb', ['arch']); self.assertEqual((made['total_tris'], made['parts']['arch']['tris'], made['bytes']), (KEPT, KEPT, (self.out / 'chorus.glb').stat().st_size))
        prop, _ = exporter('kits/map_props/build.py', ['gate'], DEST=self.out); prop.export('gate', list, 90, .5); self.cleaned('gate.glb', ['gate'])
        wreck, bpy = exporter('wreck_kit.py', ['bell'], OUT=str(self.out), kit=MagicMock(), audit_parts=MagicMock()); obj = wreck.kit.finish.return_value; obj.data.loop_triangles = range(FULL); obj.data.vertices = [MagicMock()]
        back = MagicMock(type='MESH'); bpy.context.scene.objects = [back]; bpy.ops.import_scene.gltf.side_effect = lambda filepath: setattr(back.data, 'loop_triangles', range(sum(GFC._tris(read(filepath)[0]).values())))
        self.assertEqual(wreck.export('bell', MagicMock())['triangles'], KEPT); self.cleaned('bell.glb', ['bell'])


if __name__ == '__main__': unittest.main(verbosity=2, warnings='ignore')
