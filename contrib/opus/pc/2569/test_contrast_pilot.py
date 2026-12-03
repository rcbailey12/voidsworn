"""Regression tests for R523 Option A contrast_pilot fixes (PR 2668, Refs #2651).

Run with Blender headless on the CPU:
  blender -b --python-exit-code 1 -P contrib/opus/pc/2569/test_contrast_pilot.py --
"""

import importlib.util
import json
import os
import runpy
import shutil
import sys
import tempfile
import unittest
import uuid
from contextlib import contextmanager
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[4]
KITS = ROOT / 'tools' / 'blender' / 'kits'
SHARED = KITS / 'shared'
R209 = ROOT / 'tools' / 'blender' / 'r209'
SHIPS = ROOT / 'tools' / 'recipe' / 'ships'
RECIPE = SHIPS.parent

for p in (SHARED, R209, RECIPE, Path(__file__).resolve().parent):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

import contrast_pilot as cp  # noqa: E402

FACTIONS = ('voidsworn', 'hegemony', 'eclipse', 'hullbreakers', 'ithar', 'chorus')
PILOTS = {
    'voidsworn_S10': 'S10',
    'hegemony_H10': 'H10',
    'deathless_E12': 'E12',
    'corsair_A19': 'A19',
    'ithar_GP1': 'GP1',
    'chorus_C13': 'C13',
}


@contextmanager
def scratch():
    # Inherit the runner scratch ACL. Python's mkdtemp uses a private ACL on Windows.
    root = Path(tempfile.gettempdir()).resolve()
    folder = root / f'contrast-test-{uuid.uuid4().hex}'
    folder.mkdir()
    try:
        yield folder
    finally:
        if folder.resolve().parent == root:
            shutil.rmtree(folder)


def load_stack(faction):
    key = f'_test_stack_{faction}'
    if key in sys.modules:
        return sys.modules[key]
    spec = importlib.util.spec_from_file_location(key, KITS / faction / 'stack.py')
    mod = importlib.util.module_from_spec(spec)
    sys.modules[key] = mod
    spec.loader.exec_module(mod)
    return mod


class EnvGuard:
    """Restore the paint environment and contrast_pilot state after each test."""

    def __init__(self, ship=None, variant=None, preview=True):
        self.ship = ship
        self.variant = variant
        self.preview = preview
        self._old = {}

    def __enter__(self):
        for k in ('R209_SHIP', 'R209_PAINT_VARIANT', 'R209_CONTRAST_PREVIEW_ROOT'):
            self._old[k] = os.environ.get(k)
        if self.preview:
            os.environ['R209_CONTRAST_PREVIEW_ROOT'] = tempfile.gettempdir()
        else:
            os.environ.pop('R209_CONTRAST_PREVIEW_ROOT', None)
        if self.ship is None:
            os.environ.pop('R209_SHIP', None)
        else:
            os.environ['R209_SHIP'] = str(self.ship)
        if self.variant is None:
            os.environ.pop('R209_PAINT_VARIANT', None)
        else:
            os.environ['R209_PAINT_VARIANT'] = self.variant
        cp.reset()
        return self

    def __exit__(self, *_):
        cp.reset()
        for k, v in self._old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


class TestCloudProof(unittest.TestCase):
    def test_values_use_geometry_masks_and_shared_opaque_pixels(self):
        import numpy as np
        from cloud_direction import value_blocks

        option = np.repeat(np.array([[10] * 4 + [35] * 4 + [80] * 4], np.uint8), 12, axis=0)
        control = np.full_like(option, 40)
        opaque = np.ones(option.shape, bool)
        opaque[0, 0] = False
        regions = np.zeros((*option.shape, 3), np.uint8)
        regions[:, :4] = (255, 120, 25)
        regions[-1, 0] = (255, 120, 220)  # a lit shoulder, not recess shadow
        regions[:, 4:] = (255, 255, 220)

        def rgb(values):
            return np.repeat(values[..., None], 3, axis=-1)

        result = value_blocks(rgb(control), rgb(option), opaque, regions)
        self.assertAlmostEqual(result['bow_over_mid'], 45, places=3)
        self.assertAlmostEqual(result['armour_over_recess'], 47.5, places=3)
        self.assertEqual(result['pixels']['ship'], 143)
        self.assertEqual(result['pixels']['recess'], 46)
        self.assertEqual(result['control']['ship'], 40)

    def test_cloud_sheet_crops_without_shrinking_and_keeps_source_commit(self):
        from PIL import Image
        from review import CLOUD, cloud_sheets
        from picture_provenance import save_picture, text_lines, verify

        revision = dict(source_commit='1' * 40, source_dirty=True, source_diff_sha256='2' * 64, stage=CLOUD)
        with scratch() as root:
            for side in ('control', 'contrast_a'):
                folder = root / 'frames' / 'D21_23' / side
                for view, size in [('170', (100, 30)), ('26', (710, 190)), ('hero', (560, 200))]:
                    im = Image.new('RGBA', (size[0] + 20, size[1] + 130))
                    im.paste('#f16010', (10, 10, 10 + size[0], 10 + size[1]))
                    save_picture(im, folder / f'{view}.png', CLOUD, sources=[dict(sources=[revision],
                                 picture_name='fixture', date='2026-12-03T00:00:00Z', image_sha256='3' * 64,
                                 **revision)])
            out = root / 'shots'
            cloud_sheets(root / 'frames', out, ('D21_23',))
            paths = list(out.glob('*.png'))
            self.assertEqual(len(paths), 2)
            expected_widths = (100 * 3, 710, 560)
            widths = []
            for path in paths:
                rec = verify(path)
                self.assertEqual(rec['source_commit'], revision['source_commit'])
                self.assertEqual(rec['source_diff_sha256'], revision['source_diff_sha256'])
                self.assertIn('111111111111 + local edits', ' '.join(text_lines(rec)))
                self.assertNotIn('22222222', ' '.join(text_lines(rec)))
                with Image.open(path) as im:
                    self.assertLessEqual(im.height, 720)
                    for y in range(im.height):
                        xs = [x for x in range(im.width // 2) if im.getpixel((x, y)) == (241, 96, 16)]
                        if xs and len(xs) not in widths:
                            widths.append(len(xs))
            self.assertCountEqual(widths, expected_widths)


class TestContrastPilotGains(unittest.TestCase):
    """R523 layout must separate three armour masses without changing hue."""

    def test_all_stacks_have_three_distinct_neutral_values_and_a_bow_finish(self):
        for fac in FACTIONS:
            stack = load_stack(fac)
            profile = stack.CONTRAST_PILOT
            gains = profile['gains']
            steps = profile['steps']
            self.assertEqual((len(gains), len(steps)), (3, 2), fac)
            for g in gains:
                self.assertIsInstance(g, (int, float), f'{fac}: gain {g!r} must be a neutral scalar')
                self.assertNotIsInstance(g, bool, f'{fac}: gain {g!r} must not be bool')
                self.assertGreater(g, 0.0, f'{fac}: gain {g!r} must be positive')
            self.assertGreater(profile['shelter'], 0.0, fac)
            self.assertLess(profile['shelter'], 1.0, fac)
            self.assertNotEqual(gains[0], gains[1], fac)
            self.assertLess(max(gains[:2]), gains[2], fac)
            self.assertLess(steps[0][1], steps[1][0], fac)
            self.assertGreater(profile['bow_value'], 0, fac)
            self.assertGreater(profile['bow_polish'], 0, fac)

    def test_prepare_rejects_rgb_tuple_gains(self):
        class BadStack:
            __name__ = 'bad_stack'
            CONTRAST_PILOT = dict(
                armour=('a',),
                steps=((-.2, .2),),
                gains=((.52, .52, .56), (1.92, 1.92, 2.04)),
            )

        with EnvGuard(ship=SHIPS / 'voidsworn_S10.json', variant='contrast_a'):
            with self.assertRaises(ValueError):
                cp.prepare(BadStack, 'S10')


class TestContrastPilotGating(unittest.TestCase):
    """R526: Option A is opt-in for the six pilot recipes; unset keeps the old finish."""

    def test_unset_flag_keeps_old_finish_on_all_46_recipes_including_pilots(self):
        recipes = sorted(p for p in SHIPS.glob('*.json') if not p.name.startswith('_'))
        self.assertGreaterEqual(len(recipes), 40)
        for p in recipes:
            data = json.loads(p.read_text(encoding='utf-8'))
            cell = data.get('cell')
            want_pilot = p.stem in PILOTS
            with EnvGuard(ship=p, variant=None):
                self.assertEqual(cp.is_pilot(cell), want_pilot, f'{p.stem} ({cell})')
                self.assertEqual(cp.variant(cell), '', f'{p.stem} ({cell}): unset must keep old finish')
                self.assertFalse(cp.active(cell), f'{p.stem} ({cell}): unset must not activate A')
                self.assertEqual(cp.report_variant(cell), '', f'{p.stem} ({cell}): unset report_variant')

    def test_explicit_contrast_a_activates_six_pilots_and_rejects_non_pilots(self):
        recipes = sorted(p for p in SHIPS.glob('*.json') if not p.name.startswith('_'))
        for p in recipes:
            data = json.loads(p.read_text(encoding='utf-8'))
            cell = data.get('cell')
            with EnvGuard(ship=p, variant='contrast_a'):
                if p.stem in PILOTS:
                    self.assertEqual(cp.variant(cell), 'contrast_a', f'{p.stem} ({cell})')
                    self.assertTrue(cp.active(cell), f'{p.stem} ({cell})')
                    self.assertEqual(cp.report_variant(cell), 'contrast_a', f'{p.stem} ({cell})')
                else:
                    with self.assertRaises(ValueError, msg=f'non-pilot {p.stem} with contrast_a must raise'):
                        cp.variant(cell)

    def test_inherited_flag_without_preview_context_is_rejected(self):
        with (EnvGuard(ship=SHIPS / 'voidsworn_S10.json', variant='contrast_a', preview=False),
              patch.dict(os.environ, R209_PAINT_ROOT=tempfile.gettempdir())):
            with self.assertRaisesRegex(ValueError, 'preview'):
                cp.variant('S10')

    def test_recipe_must_be_readable_with_exact_cell_and_sheet(self):
        cases = (None, '{', '[]', '{"sheet": "voidsworn_S10"}', '{"cell": "S10"}',
                 '{"cell": "S10", "sheet": null}', '{"cell": "s10", "sheet": "voidsworn_S10"}',
                 '{"cell": "S10", "sheet": "voidsworn_s10"}')
        with scratch() as tmp:
            for idx, contents in enumerate(cases):
                with self.subTest(contents=contents):
                    recipe = tmp / str(idx) / 'voidsworn_S10.json'
                    if contents is not None:
                        recipe.parent.mkdir()
                        recipe.write_text(contents, encoding='utf-8')
                    with EnvGuard(ship=recipe, variant='contrast_a'):
                        with self.assertRaisesRegex(ValueError, 'recipe|cell|sheet'):
                            cp.variant('S10')

    def test_non_pilot_recipe_with_pilot_cli_cell_is_rejected(self):
        for ship_name, bad_cell in (('corsair_A16.json', 'S10'), ('deathless_E12_turreted.json', 'E12')):
            for var in (None, 'control', 'contrast_a'):
                with EnvGuard(ship=SHIPS / ship_name, variant=var):
                    with self.assertRaises(ValueError, msg=f'{ship_name} cell={bad_cell!r} var={var!r} must raise'):
                        cp.is_pilot(bad_cell)
                    with self.assertRaises(ValueError, msg=f'{ship_name} prepare cell={bad_cell!r} var={var!r} must raise'):
                        cp.prepare(load_stack('hullbreakers'), bad_cell)

    def test_pilot_recipe_with_mismatched_cli_cell_is_rejected(self):
        for var in (None, 'control', 'contrast_a'):
            with EnvGuard(ship=SHIPS / 'voidsworn_S10.json', variant=var):
                with self.assertRaises(ValueError):
                    cp.is_pilot('A16')
                with self.assertRaises(ValueError):
                    cp.prepare(load_stack('voidsworn'), 'H10')

    def test_bare_pilot_cell_without_recipe_does_not_activate(self):
        with EnvGuard(ship=None, variant=None):
            self.assertFalse(cp.is_pilot('S10'))
            self.assertEqual(cp.variant('S10'), '')
            self.assertFalse(cp.active('S10'))
        with EnvGuard(ship=None, variant='contrast_a'):
            with self.assertRaises(ValueError):
                cp.variant('S10')

    def test_control_accepted_and_contrast_b_rejected(self):
        for ship_name, cell in (('voidsworn_S10.json', 'S10'), ('corsair_A16.json', 'A16')):
            with EnvGuard(ship=SHIPS / ship_name, variant='control'):
                self.assertFalse(cp.active(cell))
                self.assertEqual(cp.variant(cell), '')
                self.assertEqual(cp.report_variant(cell), 'control')
            with EnvGuard(ship=SHIPS / ship_name, variant='contrast_b'):
                with self.assertRaises(ValueError, msg=f'{ship_name} contrast_b must raise'):
                    cp.variant(cell)

    def test_recipe_cache_reads_once_per_path(self):
        """Board 1289ac32 cache: repeated calls for one recipe path do not reopen the JSON."""
        reads = 0
        orig = cp._read_recipe

        def counting_read(ship):
            nonlocal reads
            reads += 1
            return orig(ship)

        cp._RECIPE_CACHE.clear()
        cp._read_recipe = counting_read
        try:
            with EnvGuard(ship=SHIPS / 'ithar_GP1.json', variant='contrast_a'):
                for _ in range(10):
                    self.assertTrue(cp.active())
            self.assertEqual(reads, 1, f'expected 1 recipe JSON read, got {reads}')
        finally:
            cp._read_recipe = orig
            cp._RECIPE_CACHE.clear()

    def test_prepared_bake_does_not_stat_for_each_lookup(self):
        ship = SHIPS / 'ithar_GP1.json'
        real_stat = Path.stat
        stack = load_stack('ithar')
        with EnvGuard(ship=ship, variant='contrast_a'), patch.object(Path, 'stat', autospec=True) as stat:
            # Preview-root resolution can also stat. Count only reads of the recipe mtime.
            stat.side_effect = real_stat
            cp.prepare(stack, 'GP1')
            for _ in range(10):
                self.assertTrue(cp.active())
                self.assertEqual(cp.report_variant('GP1'), 'contrast_a')
            self.assertEqual(sum(call.args[0] == ship for call in stat.call_args_list), 1)

    def test_ithar_contrast_leaves_follows_recipe_gating(self):
        spec = importlib.util.spec_from_file_location('_test_ithar_parts', KITS / 'ithar' / 'parts.py')
        parts = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(parts)
        with EnvGuard(ship=SHIPS / 'ithar_GP1.json', variant=None):
            self.assertFalse(parts.contrast_leaves())
        with EnvGuard(ship=SHIPS / 'ithar_GP1.json', variant='contrast_a'):
            self.assertTrue(parts.contrast_leaves())
        with EnvGuard(ship=SHIPS / 'ithar_GP1.json', variant='control'):
            self.assertFalse(parts.contrast_leaves())
        with EnvGuard(ship=SHIPS / 'ithar_CD5.json', variant=None):
            self.assertFalse(parts.contrast_leaves())
        with EnvGuard(ship=SHIPS / 'ithar_CD5.json', variant='contrast_a'):
            with self.assertRaises(ValueError):
                parts.contrast_leaves()

    def test_review_labels_do_not_call_option_a_default(self):
        spec = importlib.util.spec_from_file_location('_test_review', ROOT / 'contrib/opus/pc/2569/review.py')
        review = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(review)
        for label in (review.SIDES['contrast_a'], review.PC_SIDES['contrast_a']):
            self.assertNotIn('default', label.lower(), f'R526: label must not claim A is default: {label!r}')


class TestPreviewExport(unittest.TestCase):
    def test_preview_keeps_bake_and_conversion_paths_inside_its_root(self):
        import paint_guard

        with scratch() as tmp, EnvGuard(ship=SHIPS / 'voidsworn_S10.json', variant='contrast_a'):
            root = tmp / 'preview'
            with patch.dict(os.environ, R209_CONTRAST_PREVIEW_ROOT=str(root)):
                job = root / 'paint'
                blend = job / 'S10.blend'
                paint_guard.check_bake(job, 'S10', 'bake_sheet.py')
                with self.assertRaisesRegex(ValueError, 'outside'):
                    paint_guard.check_bake(tmp / 'game-paint', 'S10', 'bake_sheet.py')
                scene = {cp.BLEND_VARIANT: 'contrast_a'}
                self.assertEqual(paint_guard.export_variant(blend, scene, root / 'glb', preview=True), 'contrast_a')
                with self.assertRaisesRegex(ValueError, 'outside'):
                    paint_guard.export_variant(blend, scene, tmp / 'game-export', preview=True)

    def test_game_export_refuses_recorded_a_even_with_flag_unset(self):
        import bpy

        with scratch() as tmp, EnvGuard(preview=False):
            recipe = SHIPS / 'voidsworn_S10.json'
            for marker in ('report', 'scene'):
                with self.subTest(marker=marker):
                    blend = tmp / f'{marker}.blend'
                    out = tmp / f'export-{marker}'
                    bpy.ops.wm.read_factory_settings(use_empty=True)
                    if marker == 'report':
                        blend.with_suffix('.json').write_text('{"paint":{"paint_variant":"contrast_a"}}', encoding='utf-8')
                    else:
                        with EnvGuard(ship=recipe, variant='contrast_a'):
                            cp.prepare(load_stack('voidsworn'), 'S10')
                    bpy.ops.wm.save_as_mainfile(filepath=str(blend))
                    bpy.ops.wm.open_mainfile(filepath=str(blend))
                    script = RECIPE / 'export7.py'
                    with patch.object(sys, 'argv', [str(script), '--', str(recipe), str(out)]):
                        with self.assertRaises(SystemExit) as stop:
                            runpy.run_path(str(script), run_name='__main__')
                    self.assertNotEqual(stop.exception.code, 0)
                    self.assertIn('contrast_a', (out / 'export_status.txt').read_text(encoding='utf-8'))
                    self.assertFalse(list(out.glob('*.glb')))

    def test_installer_refuses_recorded_a_before_snapshot(self):
        import manifest_merge

        with scratch() as job, EnvGuard(preview=False):
            (job / 'project.godot').touch()
            (job / 'S10.json').write_text('{"paint":{"paint_variant":"contrast_a"}}', encoding='utf-8')
            with patch.object(manifest_merge, 'export_snapshot', side_effect=AssertionError('reached snapshot')):
                with self.assertRaisesRegex(ValueError, 'contrast_a'):
                    manifest_merge.install_export(job / 'export', job, 'V16_37', 'unused', job,
                                                  SHIPS / 'voidsworn_S10.json')


class TestBlenderSurfaceAndSeams(unittest.TestCase):
    """Points 1, 3a, 3b verified directly in Blender node graphs and CPU emit bake."""

    @classmethod
    def setUpClass(cls):
        import bpy
        cls.bpy = bpy

    def _eval_socket_at_points(self, mat, socket, points, rgb=False):
        """Bake a material socket onto tiny UV quads placed at world `points`."""
        import numpy as np
        bpy = self.bpy
        nt = mat.node_tree
        out_node = next(n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL')
        em = nt.nodes.new('ShaderNodeEmission')
        if isinstance(socket, (int, float)):
            em.inputs['Color'].default_value = (float(socket), float(socket), float(socket), 1.0)
        else:
            nt.links.new(socket, em.inputs['Color'])
        nt.links.new(em.outputs[0], out_node.inputs[0])

        img = bpy.data.images.new('_eval_bake', 32, 32, alpha=False, float_buffer=True)
        img.colorspace_settings.name = 'Non-Color'
        tex = nt.nodes.new('ShaderNodeTexImage')
        tex.image = img
        nt.nodes.active = tex

        sc = bpy.context.scene
        sc.render.engine = 'CYCLES'
        sc.cycles.device = 'CPU'
        sc.cycles.samples = 1
        sc.cycles.use_denoising = False
        sc.render.bake.margin = 0
        sc.render.bake.use_clear = True

        results = []
        for idx, (x, y, z) in enumerate(points):
            me = bpy.data.meshes.new(f'_probe_{idx}')
            h = 1e-4
            me.from_pydata([
                (x - h, y - h, z), (x + h, y - h, z),
                (x + h, y + h, z), (x - h, y + h, z),
            ], [], [(0, 1, 2, 3)])
            uv = me.uv_layers.new(name='UVMap')
            for loop, co in zip(uv.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
                loop.uv = co
            me.materials.append(mat)
            ob = bpy.data.objects.new(f'_probe_{idx}', me)
            sc.collection.objects.link(ob)
            bpy.ops.object.select_all(action='DESELECT')
            ob.select_set(True)
            bpy.context.view_layer.objects.active = ob
            bpy.ops.object.bake(type='EMIT')
            px = np.empty(len(img.pixels), dtype=np.float32)
            img.pixels.foreach_get(px)
            px = px.reshape(32, 32, 4)
            results.append(tuple(float(v) for v in px[16, 16, :3]) if rgb else float(px[16, 16, 0]))
            bpy.data.objects.remove(ob, do_unlink=True)
            bpy.data.meshes.remove(me)
        bpy.data.images.remove(img)
        return results

    def test_zone_gains_preserve_exact_hue_ratio_in_blender(self):
        """Point 1: colour() multiplies R, G, B identically across stern, mid, and bow."""
        import paint_stack as PS
        bpy = self.bpy
        # Stay beneath atlas headroom to measure the configured gains as well as hue ratios.
        base_rgb = (.012, .018, .030)
        for fac, ship_file, cell, zone in (
            ('eclipse', 'deathless_E12.json', 'E12', 'shade'),
            ('chorus', 'chorus_C13.json', 'C13', 'carapace'),
            ('ithar', 'ithar_GP1.json', 'GP1', 'gw_pearl'),
        ):
            S = load_stack(fac)
            with EnvGuard(ship=SHIPS / ship_file, variant='contrast_a'):
                cp.prepare(S, cell)
                bpy.ops.wm.read_factory_settings(use_empty=True)
                m = bpy.data.materials.new(f'ps_{zone}_H')
                m.use_nodes = True
                nt = m.node_tree
                nt.nodes.clear()
                nt.nodes.new('ShaderNodeOutputMaterial')
                masks = PS.new_image('m', 4, colour=False)
                c = PS.Ctx(nt, masks, S.SCALE)
                val_node = nt.nodes.new('ShaderNodeValue')
                val_node.outputs[0].default_value = 0.5
                c.plate_rand = val_node.outputs[0]
                ao = nt.nodes.new('ShaderNodeValue')
                ao.outputs[0].default_value = 1.0
                c.ao = ao.outputs[0]
                c.aol = ao.outputs[0]
                rgb_in = nt.nodes.new('ShaderNodeRGB')
                rgb_in.outputs[0].default_value = (*base_rgb, 1.0)
                col_out = cp.colour(c, S, zone, 'H', rgb_in.outputs[0])
                samples = self._eval_socket_at_points(
                    m, col_out, [(-0.40, 0.0, 0.0), (0.0, 0.0, 0.0), (0.27, 0.0, 0.0), (0.46, 0.0, 0.0)], rgb=True
                )
                lift = S.CONTRAST_PILOT.get('exposed_value', 0.0)
                weights = (1, S.CONTRAST_PILOT.get('waist_crown', 1.0), 1)
                gains = [g + lift * w for g, w in zip(S.CONTRAST_PILOT['gains'], weights)]
                for (r, g, b), expected_g in zip(samples, gains):
                    self.assertAlmostEqual(r / g, base_rgb[0] / base_rgb[1], places=3, msg=f'{fac} R/G hue shifted')
                    self.assertAlmostEqual(b / g, base_rgb[2] / base_rgb[1], places=3, msg=f'{fac} B/G hue shifted')
                    self.assertAlmostEqual(g / base_rgb[1], expected_g, places=3, msg=f'{fac} gain mismatch')
                self.assertGreater(samples[3][1], samples[2][1], f'{fac}: exposed nose did not lift')

    def test_glasswright_and_chorus_keep_no_wear_finish(self):
        """R523: Glasswright and Chorus keep zero metal wear and no shared metal keys."""
        for fac in ('ithar', 'chorus'):
            profile = load_stack(fac).CONTRAST_PILOT
            for key in ('wear_boost', 'edge_glint', 'plate_metal', 'seam_lip_glint'):
                self.assertEqual(profile.get(key, 0.0), 0.0, f'{fac}: unexpected {key} in CONTRAST_PILOT')

    def test_directorate_metallic_stays_inside_ships_md_ranges(self):
        """Point 3a: satin .10-.16 and bare titanium .85-.92 must never be exceeded."""
        import paint_stack as PS
        bpy = self.bpy
        H = load_stack('hegemony')
        bounds = {
            'hgrey': (0.10, 0.16),
            'hpanel': (0.10, 0.16),
            'htrim': (0.85, 0.92),
        }
        with EnvGuard(ship=SHIPS / 'hegemony_H10.json', variant='contrast_a'):
            cp.prepare(H, 'H10')
            for zone, (lo, hi) in bounds.items():
                base_m = H.ZONES[zone]['metal']
                for pr_val in (0.0, 0.5, 1.0):
                    bpy.ops.wm.read_factory_settings(use_empty=True)
                    m = bpy.data.materials.new(f'ps_{zone}_H')
                    m.use_nodes = True
                    nt = m.node_tree
                    nt.nodes.clear()
                    nt.nodes.new('ShaderNodeOutputMaterial')
                    masks = PS.new_image('m', 4, colour=False)
                    c = PS.Ctx(nt, masks, H.SCALE)
                    val_node = nt.nodes.new('ShaderNodeValue')
                    val_node.outputs[0].default_value = pr_val
                    c.plate_rand = val_node.outputs[0]
                    _, metal_sock = cp.surface(c, H, zone, 'H', 0.35, base_m)
                    val = self._eval_socket_at_points(m, metal_sock, [(0.0, 0.0, 0.0)])[0]
                    self.assertGreaterEqual(
                        val, lo - 1e-4,
                        f'hegemony {zone} (base {base_m}) plate_rand={pr_val}: metal={val:.4f} < {lo}',
                    )
                    self.assertLessEqual(
                        val, hi + 1e-4,
                        f'hegemony {zone} (base {base_m}) plate_rand={pr_val}: metal={val:.4f} > {hi}',
                    )

    def test_other_metal_stacks_stay_inside_pbr_split(self):
        """Point 3a: eclipse, hullbreakers, and voidsworn also keep their two-sided PBR bands."""
        import paint_stack as PS
        bpy = self.bpy
        checks = [
            ('eclipse', 'deathless_E12.json', 'E12', {
                'shade': (0.15, 0.35), 'shade2': (0.15, 0.35),
                'violet': (0.15, 0.35), 'mauve': (0.15, 0.35), 'lilac': (0.15, 0.35),
            }),
            ('hullbreakers', 'corsair_A19.json', 'A19', {
                'soot': (0.02, 0.10), 'rust': (0.02, 0.10), 'blood': (0.02, 0.10),
                'iron': (0.80, 0.95), 'slit_frame': (0.80, 0.95),
            }),
            ('voidsworn', 'voidsworn_S10.json', 'S10', {
                'siron': (0.50, 0.68), 'sworn': (0.84, 0.95),
            }),
        ]
        for fac, ship_file, cell, zone_bounds in checks:
            S = load_stack(fac)
            with EnvGuard(ship=SHIPS / ship_file, variant='contrast_a'):
                cp.prepare(S, cell)
                for zone, (lo, hi) in zone_bounds.items():
                    base_m = S.ZONES[zone]['metal']
                    group = 'H' if zone in S.CONTRAST_PILOT['armour'] else 'P'
                    for pr_val in (0.0, 0.5, 1.0):
                        bpy.ops.wm.read_factory_settings(use_empty=True)
                        m = bpy.data.materials.new(f'ps_{zone}_{group}')
                        m.use_nodes = True
                        nt = m.node_tree
                        nt.nodes.clear()
                        nt.nodes.new('ShaderNodeOutputMaterial')
                        masks = PS.new_image('m', 4, colour=False)
                        c = PS.Ctx(nt, masks, S.SCALE)
                        val_node = nt.nodes.new('ShaderNodeValue')
                        val_node.outputs[0].default_value = pr_val
                        c.plate_rand = val_node.outputs[0]
                        _, metal_sock = cp.surface(c, S, zone, group, 0.35, base_m)
                        val = self._eval_socket_at_points(m, metal_sock, [(0.0, 0.0, 0.0)])[0]
                        self.assertGreaterEqual(
                            val, lo - 1e-4,
                            f'{fac} {zone} (base {base_m}) pr={pr_val}: metal={val:.4f} < {lo}',
                        )
                        self.assertLessEqual(
                            val, hi + 1e-4,
                            f'{fac} {zone} (base {base_m}) pr={pr_val}: metal={val:.4f} > {hi}',
                        )

    def test_hegemony_seam_lip_zero_inside_structural_band(self):
        """Point 3b: c.seam_lip must not draw removed grid joints inside a structural band."""
        import paint_stack as PS
        bpy = self.bpy
        H = load_stack('hegemony')
        bpy.ops.wm.read_factory_settings(use_empty=True)

        # Place a _bandseam_ box spanning x in [0.060, 0.080], covering the x=0.070 grid line.
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.070, 0.0, 0.0))
        band = bpy.context.active_object
        band.scale = (0.020, 0.20, 0.20)
        bpy.ops.object.transform_apply(scale=True)
        band.name = 'H10_bandseam_0'
        band['role'] = 'hull'
        band.hide_render = True
        H._BANDS = None

        m = bpy.data.materials.new('ps_hgrey_H')
        m.use_nodes = True
        nt = m.node_tree
        nt.nodes.clear()
        nt.nodes.new('ShaderNodeOutputMaterial')
        masks = PS.new_image('m', 4, colour=False)
        c = PS.Ctx(nt, masks, H.SCALE)
        col = nt.nodes.new('ShaderNodeRGB').outputs[0]
        H.panel_nodes(c, col, 1.0)

        sw = H.LAYERS['patch_seam']
        # Peak of grid seam lip sits at d = 1.65 * patch_seam from an x grid line (multiple of 0.070).
        # Probe 1: inside structural band B (x=0.070 + 1.65*sw), where grid seam was masked out.
        # Probe 2: outside band B (x=0.140 + 1.65*sw), on a surviving plating grid seam.
        in_band = (0.070 + 1.65 * sw, 0.015, 0.015)
        out_band = (0.140 + 1.65 * sw, 0.015, 0.015)
        lip_in, lip_out = self._eval_socket_at_points(m, c.seam_lip, [in_band, out_band])
        self.assertLess(lip_in, 0.01, f'c.seam_lip drew removed grid joint inside band B: {lip_in:.4f}')
        self.assertGreater(lip_out, 0.50, f'c.seam_lip missing on surviving plating joint: {lip_out:.4f}')


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    unittest.main(argv=[__file__, *argv], verbosity=2)
