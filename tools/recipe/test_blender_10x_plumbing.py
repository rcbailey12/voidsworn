"""CPU-only Stage 1A tests. Run with python -m unittest discover -s tools/recipe."""
import ast, os, sys, tempfile, time, unittest
from collections import defaultdict
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import MagicMock, patch
import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import pad_gutters_selftest as fixture
from decimate_hull_glb import read_glb


def functions(path):
    tree = ast.parse((HERE / path).read_text(encoding='utf-8'))
    env = dict(os=os, np=np, time=time, bpy=MagicMock(), math_=MagicMock())
    wanted = {'apply_weighted_normals', 'bevel_normal', '_zone_outputs', 'parts_emissive',
              'bake_copy', 'bake_self_light', 'bake', 'atlas_emission_slot', 'pad_atlases'}
    defs = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in wanted]
    exec(compile(ast.Module(defs, []), path, 'exec'), env)
    return env, tree


class Plumbing(unittest.TestCase):
    def setUp(self):
        self.ps, self.tree = functions('../blender/kits/shared/paint_stack.py')

    def test_bake_tangents(self):
        run = next(n for n in self.tree.body if isinstance(n, ast.FunctionDef) and n.name == '_run_impl')
        groups = next(n for n in run.body if isinstance(n, ast.For) and ast.unparse(n.target) == '(group, objs, R)')
        # A direct statement in the hull/parts loop runs even with self-light and bevel disabled.
        statements = [ast.unparse(n) for n in groups.body]
        copy = next(i for i, s in enumerate(statements) if s.startswith('J = bake_copy('))
        bake = next(i for i, s in enumerate(statements) if 'bake(J,' in s)
        self.assertIn('triangulate_for_tangents(J)', statements[copy + 1:bake])

    def test_stripped_modifiers(self):
        self.ps['INFO'] = {}
        hull, clean = MagicMock(), MagicMock()
        hull.name, clean.name = 'hull', 'clean'
        types = ['WEIGHTED_NORMAL', 'SOLIDIFY', 'BEVEL']
        copy = hull.copy.return_value
        copy.modifiers = [NS(type=t) for t in types]
        clean.copy.return_value.modifiers = []
        self.ps['bake_copy']([hull, clean], 'bake')
        self.assertEqual(copy.modifiers, [])
        self.assertEqual(self.ps['INFO'].get('stripped_modifiers'), {'hull': types})

    def test_normals_opt_in(self):
        kit, tree = functions('../blender/build_sheets/kit.py')
        for fn in ast.walk(tree):
            if isinstance(fn, ast.FunctionDef) and fn.name in ('_obj', 'loft', 'hull'):
                defaults = dict(zip(reversed([a.arg for a in fn.args.args]), reversed(fn.args.defaults)))
                self.assertIs(ast.literal_eval(defaults['smooth']), False)
        obj = MagicMock(data=MagicMock(users=1))
        kit['apply_weighted_normals'](obj, 77, False, False)
        mod = obj.modifiers.new.return_value
        self.assertEqual(obj.modifiers.new.call_args.args[1], 'WEIGHTED_NORMAL')
        self.assertEqual((mod.weight, mod.keep_sharp, mod.use_face_influence), (77, False, False))
        kit['bpy'].ops.object.modifier_apply.assert_called_once_with(modifier=mod.name)

    def test_bevel_chain(self):
        ps = self.ps
        for flag, env, enabled in [(False, '0', False), (True, '0', True), (False, '1', True), (dict(radius=.003), '', True)]:
            nodes = defaultdict(lambda: NS(inputs=defaultdict(MagicMock), outputs=defaultdict(MagicMock)))
            ps.update(node=lambda nt, kind, **kw: nodes[kind], atlas_colour=MagicMock())
            stack = NS(BEVEL_NORMAL=flag, LAYERS=dict(bump_distance=.1, bump_strength=.5, edge_radius=.002), ZONES={'z': {}})
            ctx, bs = MagicMock(), MagicMock()
            with patch.dict(os.environ, R209_BEVEL_NORMAL=env, R209_STAGE1='1'):
                ps['_zone_outputs']({}, bs, ctx, stack, 'z', 'P', object(), object(), .1, .2, object())
            bump = nodes['ShaderNodeBump']
            link = ctx.nt.links.new.assert_any_call
            link(bump.outputs['Normal'], bs.inputs['Normal'])
            self.assertEqual('ShaderNodeBevel' in nodes, enabled)
            if enabled:
                edge = nodes['ShaderNodeBevel']
                link(edge.outputs['Normal'], bump.inputs['Normal'])
                self.assertEqual(edge.inputs['Radius'].default_value, .003 if isinstance(flag, dict) else .002)
            link(nodes['ShaderNodeNormalMap'].outputs['Normal'], (edge if enabled else bump).inputs['Normal'])

    def test_self_light(self):
        enabled = self.ps['parts_emissive']
        self.assertFalse(enabled(NS(EMISSIVE_ATLAS=True)))
        self.assertTrue(enabled(NS(PARTS_EMISSIVE_ATLAS=True)))
        lamps = (dict(position=(.1, 0, 0), color=(1, .3, .1), energy=.001),)
        self.assertTrue(enabled(NS(EMISSIVE_ATLAS=True, SELF_LIGHTS=lamps)))
        bpy = self.ps['bpy']
        world = bpy.context.scene.world
        settings = bpy.context.scene.render.bake
        settings.margin, settings.margin_type = 4, 'ADJACENT_FACES'
        bpy.ops.object.bake.side_effect = RuntimeError('abort')
        with self.assertRaisesRegex(RuntimeError, 'abort'):
            self.ps['bake_self_light'](MagicMock(), [], None, lamps, [], 8)
        bpy.ops.object.bake.assert_called_once_with(type='COMBINED', pass_filter={'DIRECT', 'INDIRECT', 'DIFFUSE', 'EMIT'})
        self.assertIs(bpy.context.scene.world, world)
        self.assertEqual((settings.margin, settings.margin_type), (4, 'ADJACENT_FACES'))
        bpy.data.lights.remove.assert_called_once()
        bpy.data.objects.remove.assert_called_once()

    def test_export(self):
        export, tree = functions('export7.py')
        options = next(n for n in tree.body if isinstance(n, ast.Assign) and getattr(n.targets[0], 'id', '') == 'mesh_options')
        for unbaked in (True, False):
            settings = eval(compile(ast.Expression(options.value), 'export7.py', 'eval'), dict(UNBAKED=unbaked))
            self.assertIs(settings['export_tangents'], not unbaked)
        self.assertEqual(export['atlas_emission_slot']({'T_emission': 64}, 'T'), 'emission')
        sizes = dict(T_emission=128, T_parts_emission=128)
        self.assertEqual(export['atlas_emission_slot'](sizes, 'T'), 'emissive')
        self.assertEqual(sizes, dict(T_emissive=128, T_parts_emissive=128))
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / 'T'
            files = dict(fixture.FILES, emission='T_parts_emissive.png')
            original = fixture.ship(folder, files=files)
            doc, blob = read_glb(folder / 'T.glb')
            doc['materials'][0]['name'] = 'T_parts'
            export['pad_atlases'](doc, blob, folder, 'T')
            for role in ('base', 'orm', 'emission'):
                with Image.open(folder / files[role]) as im:
                    pixels = np.asarray(im)
                np.testing.assert_array_equal(pixels[fixture.inside()], original[role][fixture.inside()])
                np.testing.assert_array_equal(pixels[20, 40], original[role][20, 39])

    def test_recipe(self):
        bat = (HERE / '5_paint_bake.bat').read_text()
        self.assertLess(bat.index('goto baked'), bat.index('if not "%R209_BENT_NORMAL%"=="1" goto bent_done'))
        self.assertLess(bat.index('bent_normal_bake.py'), bat.index('\n:baked'))
        self.assertIn('--input "%JOB%\\%CELL%.blend" --out "%JOB%" --code "%CODE%" --device CPU', bat)


if __name__ == '__main__':
    unittest.main()
