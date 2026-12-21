"""Unit tests for stage 7 texture map size policy (R411, R555, R592; no Blender)."""

import ast
import json
from pathlib import Path
import sys
import types
import unittest

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'blender/kits/shared')]

import export_map_policy as EMP
import gamedata


class _FakePixels:
    def __init__(self, width, height):
        self.length = width * height * 4
        self.gets = 0
        self.sets = 0

    def foreach_get(self, buf):
        if len(buf) != self.length:
            raise AssertionError(f'expected buffer len {self.length}, got {len(buf)}')
        self.gets += 1

    def foreach_set(self, buf):
        if len(buf) != self.length:
            raise AssertionError(f'expected buffer len {self.length}, got {len(buf)}')
        self.sets += 1


class _FakeImage:
    def __init__(self, name, width, height, colorspace='sRGB'):
        self.name = name
        self.size = [width, height]
        self.colorspace_settings = types.SimpleNamespace(name=colorspace)
        self.pixels = _FakePixels(width, height)
        self.scale_calls = []
        self.updates = 0

    def scale(self, width, height):
        self.scale_calls.append((width, height))
        self.size = [width, height]
        self.pixels = _FakePixels(width, height)

    def update(self):
        self.updates += 1


def _fake_link(image, node_type='TEX_IMAGE'):
    return types.SimpleNamespace(from_node=types.SimpleNamespace(type=node_type, image=image))


class _FakeMaterial:
    def __init__(self, name, nodes=None, use_nodes=True, props=None):
        self.name = name
        self.use_nodes = use_nodes
        self.node_tree = types.SimpleNamespace(nodes=nodes) if use_nodes else None
        self._props = dict(props or {})

    def get(self, key, default=None):
        return self._props.get(key, default)


def _fake_atlas_material(name, base_img, orm_img, normal_img=None, emission_img=None):
    bs = types.SimpleNamespace(
        type='BSDF_PRINCIPLED',
        inputs={
            'Base Color': types.SimpleNamespace(links=[_fake_link(base_img)]),
            'Emission Color': types.SimpleNamespace(links=[_fake_link(emission_img)] if emission_img else []),
        },
    )
    sep = types.SimpleNamespace(
        type='SEPARATE_COLOR',
        inputs=[types.SimpleNamespace(links=[_fake_link(orm_img)])],
        outputs=[types.SimpleNamespace()],
    )
    grp = types.SimpleNamespace(type='GROUP')
    nodes = [bs, sep, grp]
    if normal_img is not None:
        nodes.append(
            types.SimpleNamespace(
                type='NORMAL_MAP',
                inputs={'Color': types.SimpleNamespace(links=[_fake_link(normal_img)])},
            )
        )
    return _FakeMaterial(name, nodes=nodes, use_nodes=True, props={'p3_textured': 1})


def _fake_glow_material(name, emission_img=None, use_nodes=True):
    if not use_nodes:
        return _FakeMaterial(name, nodes=None, use_nodes=False)
    bs = types.SimpleNamespace(
        type='BSDF_PRINCIPLED',
        inputs={
            'Emission Color': types.SimpleNamespace(links=[_fake_link(emission_img)] if emission_img else []),
        },
    )
    return _FakeMaterial(name, nodes=[bs], use_nodes=True)


def _exec_export7_material_block(cls, kw, hull_size, parts_size, glow_sizes):
    """Execute the actual resize_atlas + baked material/glow block from export7.py on mocks."""
    source = (HERE / 'export7.py').read_text(encoding='utf-8')
    tree = ast.parse(source)
    resize_fn_node = next(
        n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == 'resize_atlas'
    )
    unbaked_if = next(
        n for n in tree.body
        if isinstance(n, ast.If) and isinstance(n.test, ast.Name) and n.test.id == 'UNBAKED'
    )

    hull_base = _FakeImage('hull_base', hull_size, hull_size, 'sRGB')
    hull_orm = _FakeImage('hull_orm', hull_size, hull_size, 'Non-Color')
    parts_base = _FakeImage('parts_base', parts_size, parts_size, 'sRGB')
    parts_orm = _FakeImage('parts_orm', parts_size, parts_size, 'Non-Color')
    hull_mat = _fake_atlas_material('hull_mat', hull_base, hull_orm)
    parts_mat = _fake_atlas_material('parts_mat', parts_base, parts_orm)

    glow_imgs = []
    glow_mats = []
    for idx, spec in enumerate(glow_sizes):
        if spec is None:
            glow_mats.append(_fake_glow_material('p3_glow' if idx == 0 else f'p3_glow_{idx}', None))
            continue
        w, h = spec if isinstance(spec, tuple) else (spec, spec)
        img = _FakeImage(f'glow_em_{idx}', w, h, 'sRGB')
        glow_imgs.append(img)
        glow_mats.append(_fake_glow_material('p3_glow' if idx == 0 else f'p3_glow_{idx}', img))

    hull_obj = types.SimpleNamespace(data=types.SimpleNamespace(materials=[hull_mat]))
    part_obj = types.SimpleNamespace(data=types.SimpleNamespace(materials=[parts_mat]))
    slots = [types.SimpleNamespace(material=m) for m in [hull_mat, parts_mat, *glow_mats]]
    joined = types.SimpleNamespace(material_slots=slots)

    policy = EMP.resolve_map_policy(cls, None, kw)
    fake_np = types.SimpleNamespace(empty=lambda n, dtype=None: [0.0] * n, float32=float)
    ns = {
        'np': fake_np,
        'export_map_policy': EMP,
        'MAP_POLICY': policy,
        'MAPS': policy.maps,
        'RESIZE_DOWN': policy.resize_down,
        'MAP_SIZES': {},
        'UNBAKED': False,
        'J': joined,
        'hull_src': [hull_obj],
        'part_src': [part_obj],
        'CODE': 'SF3',
        'die': lambda msg: (_ for _ in ()).throw(RuntimeError(msg)),
        'occlusion_group': lambda: None,
    }
    mod = ast.Module(body=[resize_fn_node, unbaked_if], type_ignores=[])
    ast.fix_missing_locations(mod)
    exec(compile(mod, str(HERE / 'export7.py'), 'exec'), ns)
    return {
        'policy': policy,
        'map_sizes': ns['MAP_SIZES'],
        'hull_base': hull_base,
        'hull_orm': hull_orm,
        'parts_base': parts_base,
        'parts_orm': parts_orm,
        'glow_imgs': glow_imgs,
        'glow_mats': glow_mats,
    }


class ExportMapPolicyTests(unittest.TestCase):
    def test_squadron_defaults_to_1024_with_resize_down(self):
        policy = EMP.resolve_map_policy('Squadron', None, {})
        self.assertEqual(policy.maps, 1024)
        self.assertTrue(policy.resize_down)
        self.assertIn('R592', policy.why)
        self.assertIn('1.6', policy.why)

    def test_squadron_caps_at_1024_even_with_custom_length(self):
        for length in (1.6, 8.0, 22.0):
            with self.subTest(length=length):
                policy = EMP.resolve_map_policy('Squadron', length, {})
                self.assertEqual((policy.maps, policy.resize_down), (1024, True))
                self.assertIn('R592', policy.why)

    def test_length_world_zero_is_preserved_in_log_reason(self):
        squad = EMP.resolve_map_policy('Squadron', 0.0, {})
        self.assertEqual((squad.maps, squad.resize_down), (1024, True))
        self.assertIn('length 0.0', squad.why)
        cruiser = EMP.resolve_map_policy('Cruiser', 0.0, {})
        self.assertEqual((cruiser.maps, cruiser.resize_down), (1024, False))
        self.assertIn('length 0.0', cruiser.why)

    def test_all_nine_squadron_ship_jsons_use_r592_cap(self):
        squadron_recipes = []
        for path in sorted((HERE / 'ships').glob('*.json')):
            if path.name == '_template.json':
                continue
            ship = json.loads(path.read_text(encoding='utf-8'))
            game_ship = ship.get('game_ship')
            if not game_ship:
                continue
            cls = gamedata.ship_attr(game_ship, 'cls', default='Cruiser')
            if cls == 'Squadron':
                squadron_recipes.append(path.name)
                policy = EMP.resolve_map_policy(cls, ship.get('length_world'), {})
                self.assertEqual(policy.maps, 1024, path.name)
                self.assertTrue(policy.resize_down, path.name)
                self.assertIn('R592', policy.why, path.name)
        self.assertEqual(len(squadron_recipes), 9, f'expected 9 strike craft recipes, found {squadron_recipes}')

    def test_explicit_maps_override_wins_for_squadron_and_warships(self):
        for cls, raw, want in (
            ('Squadron', '2048', 2048),
            ('Squadron', '512', 512),
            ('Squadron', 4096, 4096),
            ('Frigate', '1024', 1024),
            ('Cruiser', '2048', 2048),
            ('Battleship', '2048', 2048),
        ):
            with self.subTest(cls=cls, raw=raw):
                policy = EMP.resolve_map_policy(cls, None, {'maps': raw})
                self.assertEqual(policy.maps, want)
                self.assertTrue(policy.resize_down)
                self.assertIn(f'maps={want}', policy.why)
                self.assertNotIn('R592', policy.why)

    def test_warship_classes_keep_r555_floor_only_behavior(self):
        cases = (
            ('Frigate', None, 2048),
            ('Destroyer', None, 2048),
            ('Cruiser', None, 2048),
            ('Carrier', None, 2048),
            ('transport', None, 2048),
            ('beacon', None, 2048),
            ('Battleship', None, 4096),
            ('Battle-barge', None, 4096),
            ('Ark', None, 4096),
            ('Dreadnought', None, 4096),
            ('Super-dreadnought', None, 4096),
            ('Bio-titan', None, 4096),
            ('Tomb-ark', None, 4096),
            ('station', None, 4096),
            ('Boss', 28.0, 4096),
            ('Cruiser', 21.0, 4096),
        )
        for cls, length, want in cases:
            with self.subTest(cls=cls, length=length):
                policy = EMP.resolve_map_policy(cls, length, {})
                self.assertEqual(policy.maps, want)
                self.assertFalse(policy.resize_down)
                self.assertIn('R555', policy.why)

    def test_invalid_inputs_fail_loudly(self):
        for bad in (None, [1024], '0', '-1024', 'abc', True, False):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    EMP.resolve_map_policy('Squadron', None, {'maps': bad})
        with self.assertRaises(ValueError):
            EMP.resolve_map_policy('Corvette', None, {})

    def test_capped_dimensions_and_dedup_glow_helper(self):
        self.assertEqual(EMP.capped_dimensions((2048, 2048), 1024, True), (1024, 1024))
        self.assertEqual(EMP.capped_dimensions((2048, 1024), 1024, True), (1024, 512))
        self.assertIsNone(EMP.capped_dimensions((512, 512), 1024, True))
        self.assertIsNone(EMP.capped_dimensions((2048, 2048), 1024, False))

        shared = _FakeImage('shared_glow', 2048, 2048)
        m1 = _fake_glow_material('p3_glow', shared)
        m2 = _fake_glow_material('p3_glow_hull', shared)
        flat = _fake_glow_material('p3_glow_flat', None)
        no_nodes = _fake_glow_material('p3_glow_plain', None, use_nodes=False)
        calls = []
        policy = EMP.resolve_map_policy('Squadron', None, {})
        EMP.apply_map_cap(
            (('emission', EMP.material_emission_image(m)) for m in (m1, m2, flat, no_nodes)),
            policy,
            lambda im, role, target: (calls.append((im.name, role, target)), im.scale(*target)),
        )
        self.assertEqual(calls, [('shared_glow', 'emission', (1024, 1024))])
        self.assertEqual(shared.size, [1024, 1024])

    def test_export7_glow_cap_and_floor_exclusion(self):
        # Default Squadron (R592): 4096 atlases and 2048 glow shrink to 1024; glow stays outside MAP_SIZES.
        res = _exec_export7_material_block('Squadron', {}, 4096, 4096, [2048])
        self.assertEqual(res['hull_base'].size, [1024, 1024])
        self.assertEqual(res['parts_base'].size, [1024, 1024])
        self.assertEqual(res['glow_imgs'][0].size, [1024, 1024])
        self.assertEqual(res['glow_imgs'][0].colorspace_settings.name, 'sRGB')
        self.assertEqual(res['glow_imgs'][0].updates, 1)
        self.assertEqual(res['glow_imgs'][0].pixels.sets, 1)
        self.assertEqual(res['glow_mats'][0].name, 'SF3_glow')
        self.assertEqual(
            res['map_sizes'],
            {'SF3_base': 1024, 'SF3_orm': 1024, 'SF3_parts_base': 1024, 'SF3_parts_orm': 1024},
        )

        # Explicit maps=512 override shrinks oversized 2048 glow to 512 too.
        res_512 = _exec_export7_material_block('Squadron', {'maps': '512'}, 4096, 4096, [2048])
        self.assertEqual(res_512['hull_base'].size, [512, 512])
        self.assertEqual(res_512['glow_imgs'][0].size, [512, 512])

        # Smaller glow (512 px) is NEVER upscaled under default Squadron (1024) and never fails hull/parts floor.
        res_small = _exec_export7_material_block('Squadron', {}, 4096, 4096, [512])
        self.assertEqual(res_small['glow_imgs'][0].size, [512, 512])
        self.assertEqual(res_small['glow_imgs'][0].scale_calls, [])
        self.assertEqual(min(res_small['map_sizes'].values()), 1024)

        # Non-square oversized glow shrinks aspect-preservingly.
        res_rect = _exec_export7_material_block('Squadron', {}, 4096, 4096, [(2048, 1024)])
        self.assertEqual(res_rect['glow_imgs'][0].size, [1024, 512])

        # Warship default (RESIZE_DOWN=False) keeps both 4096 atlases and 2048 glow untouched.
        res_ship = _exec_export7_material_block('Cruiser', {}, 4096, 4096, [2048])
        self.assertEqual(res_ship['hull_base'].size, [4096, 4096])
        self.assertEqual(res_ship['parts_base'].size, [4096, 4096])
        self.assertEqual(res_ship['glow_imgs'][0].size, [2048, 2048])
        self.assertEqual(res_ship['glow_imgs'][0].scale_calls, [])

        # Flat glow material without a TEX_IMAGE passes cleanly.
        res_flat = _exec_export7_material_block('Squadron', {}, 4096, 4096, [None])
        self.assertEqual(res_flat['glow_mats'][0].name, 'SF3_glow')

    def test_export7_delegates_policy_with_kw_and_glow_cap(self):
        tree = ast.parse((HERE / 'export7.py').read_text(encoding='utf-8'))
        imported = any(
            isinstance(node, ast.Import) and any(a.name == 'export_map_policy' for a in node.names)
            for node in ast.walk(tree)
        )
        resolve_calls = [
            node for node in ast.walk(tree)
            if isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == 'resolve_map_policy'
        ]
        cap_calls = [
            node for node in ast.walk(tree)
            if isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == 'apply_map_cap'
        ]
        self.assertTrue(imported, 'export7.py must import export_map_policy')
        self.assertEqual(len(resolve_calls), 1, 'export7.py must call resolve_map_policy once')
        self.assertGreaterEqual(len(resolve_calls[0].args), 3, 'resolve_map_policy must receive kw')
        kw_arg = resolve_calls[0].args[2]
        self.assertTrue(isinstance(kw_arg, ast.Name) and kw_arg.id == 'kw', 'export7.py must forward kw')
        self.assertGreaterEqual(len(cap_calls), 2, 'export7.py must cap both atlases and separate glow maps')


if __name__ == '__main__':
    unittest.main()
