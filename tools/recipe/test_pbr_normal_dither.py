"""Pure-Python tests for Issue 5018 float-normal TPDF dithering and paint_stack float buffers."""
import ast, os, unittest
from pathlib import Path
from types import SimpleNamespace as NS
from unittest.mock import MagicMock
import numpy as np

HERE = Path(__file__).resolve().parent
EXPORT7 = HERE / 'export7.py'
PAINT_STACK = HERE.parent / 'blender' / 'kits' / 'shared' / 'paint_stack.py'


def _load_functions(path, names):
    tree = ast.parse(path.read_text(encoding='utf-8'))
    env = dict(os=os, np=np, bpy=MagicMock())
    defs = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in names]
    exec(compile(ast.Module(defs, []), str(path), 'exec'), env)
    return env, tree


class PbrNormalDitherTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.exp, cls.exp_tree = _load_functions(EXPORT7, {'quantize_normal_u8', 'dither_float_normals'})
        cls.ps, cls.ps_tree = _load_functions(PAINT_STACK, {'new_image', 'save'})
        cls.quantize = staticmethod(cls.exp['quantize_normal_u8'])

    def test_deterministic_output(self):
        buf = np.random.Generator(np.random.PCG64(42)).uniform(0.2, 0.8, (32, 32, 3)).astype(np.float32)
        a, b, c = self.quantize(buf, seed=7), self.quantize(buf, seed=7), self.quantize(buf, seed=8)
        self.assertEqual((a.dtype, a.shape), (np.uint8, buf.shape))
        np.testing.assert_array_equal(a, b)
        self.assertFalse(np.array_equal(a, c))

    def test_flat_normal_exactness_and_16bit_roundtrip(self):
        for val in (0.5, 32767.0 / 65535.0, 32768.0 / 65535.0):
            flat = np.broadcast_to(np.array([val, val, 1.0], dtype=np.float32), (32, 32, 3))
            self.assertTrue(np.all(self.quantize(flat, seed=3) == np.array([128, 128, 255], dtype=np.uint8)))

    def test_unbiased_ramp_and_eliminates_stair_step_banding(self):
        w, h = 512, 64
        nx = np.linspace(0.01, 0.04, w, dtype=np.float32)
        ny = np.full(w, -0.02, dtype=np.float32)
        nz = np.sqrt(1.0 - nx * nx - ny * ny)
        row = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
        ramp = np.broadcast_to(row[None, :, :], (h, w, 3)).copy()
        dithered = self.quantize(ramp, seed=0).astype(np.float64) / 255.0
        nearest = np.clip(np.floor(ramp * 255.0 + 0.5), 0.0, 255.0).astype(np.float64) / 255.0
        bias = np.abs((dithered - ramp).mean(axis=(0, 1)))
        self.assertTrue(np.all(bias < 0.05 / 255.0), f'bias too high: {bias * 255.0} LSB')
        dither_err = np.abs(dithered[:, :, 0].mean(axis=0) - ramp[0, :, 0]) * 255.0
        nearest_err = np.abs(nearest[:, :, 0].mean(axis=0) - ramp[0, :, 0]) * 255.0
        self.assertLess(dither_err.max(), 0.25)
        self.assertGreater(nearest_err.max(), 0.45)
        self.assertLess(dither_err.mean() * 4.0, nearest_err.mean())

    def test_sanitizes_nan_inf_and_out_of_range(self):
        arr = np.array([[[np.nan, 0.5, 1.0], [np.inf, -np.inf, 0.5], [-0.4, 1.7, 0.5], [0.0, 1.0, 0.5]]], np.float32)
        out = self.quantize(arr, seed=1)
        self.assertEqual(out.dtype, np.uint8)
        np.testing.assert_array_equal(out[0, 0], [128, 128, 255])
        np.testing.assert_array_equal(out[0, 1], [128, 128, 255])
        self.assertEqual((int(out[0, 2, 0]), int(out[0, 2, 1])), (0, 255))
        self.assertEqual((int(out[0, 3, 0]), int(out[0, 3, 1])), (0, 255))
        with self.assertRaises(ValueError):
            self.quantize(np.zeros((4, 4, 4), dtype=np.float32))

    def test_paint_stack_float_normal_and_export7_wiring(self):
        bpy_mock = self.ps['bpy']
        bpy_mock.data.images.get.return_value = None
        self.ps['new_image']('n_default', 64, colour=False)
        self.assertIs(bpy_mock.data.images.new.call_args.kwargs['float_buffer'], False)
        self.ps['new_image']('n_float', 64, colour=False, float_buffer=True)
        self.assertIs(bpy_mock.data.images.new.call_args.kwargs['float_buffer'], True)
        run_impl = next(n for n in self.ps_tree.body if isinstance(n, ast.FunctionDef) and n.name == '_run_impl')
        normal_calls = [n for n in ast.walk(run_impl)
                        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == 'new_image'
                        and any(k.arg == 'float_buffer' and isinstance(k.value, ast.Constant) and k.value.value is True for k in n.keywords)]
        self.assertEqual(len(normal_calls), 1)
        byte_im = MagicMock(is_float=False); self.ps['save'](byte_im, '/tmp', 'a_albedo'); byte_im.save.assert_called_once()
        float_im = MagicMock(is_float=True, colorspace_settings=NS(name='Non-Color'))
        writer = MagicMock(); bpy_mock.data.scenes.new.return_value = writer
        self.ps['save'](float_im, '/tmp', 'a_normal')
        self.assertEqual((writer.view_settings.view_transform, writer.render.image_settings.color_depth), ('Raw', '16'))
        float_im.save_render.assert_called_once(); float_im.reload.assert_called_once(); float_im.pack.assert_called_once()
        px = np.broadcast_to(np.array([0.5, 0.5, 1.0, 1.0], dtype=np.float32), (4, 4, 4)).ravel().copy()
        src_im = NS(name='cell_hull_normal', is_float=True, depth=48, size=[4, 4],
                    pixels=NS(foreach_get=lambda dst: dst.__setitem__(slice(None), px)))
        written = {}
        out_im = NS(colorspace_settings=NS(name='sRGB'), update=MagicMock(),
                    pixels=NS(foreach_set=lambda src: written.__setitem__('buf', np.array(src, copy=True))))
        self.exp['bpy'].data.images.get.return_value = None; self.exp['bpy'].data.images.new.return_value = out_im
        tex = NS(type='TEX_IMAGE', image=src_im)
        mat = NS(use_nodes=True, node_tree=NS(nodes=[tex, NS(type='NORMAL_MAP', inputs={'Color': NS(links=[NS(from_node=tex)])})]))
        self.assertIn('cell_hull_normal', self.exp['dither_float_normals']([mat], seed=0))
        self.assertIs(tex.image, out_im); self.assertEqual(out_im.colorspace_settings.name, 'Non-Color')
        np.testing.assert_allclose(written['buf'].reshape(4, 4, 4)[..., :3] * 255.0,
                                   np.broadcast_to([128.0, 128.0, 255.0], (4, 4, 3)), atol=1e-4)
        byte_tex = NS(type='TEX_IMAGE', image=NS(name='legacy_n', is_float=False, depth=24, size=[4, 4]))
        byte_mat = NS(use_nodes=True, node_tree=NS(nodes=[byte_tex, NS(type='NORMAL_MAP', inputs={'Color': NS(links=[NS(from_node=byte_tex)])})]))
        self.assertEqual(self.exp['dither_float_normals']([byte_mat], seed=0), {})
        dither_calls = [n.lineno for n in ast.walk(self.exp_tree)
                        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == 'dither_float_normals']
        gltf_calls = [n.lineno for n in ast.walk(self.exp_tree)
                      if isinstance(n, ast.Call) and ast.unparse(n.func) == 'bpy.ops.export_scene.gltf']
        self.assertTrue(len(dither_calls) == 1 and gltf_calls and dither_calls[0] < gltf_calls[0])


if __name__ == '__main__':
    unittest.main()
