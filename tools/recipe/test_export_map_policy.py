"""Unit tests for stage 7 texture map size policy (R411, R555, R592; no Blender)."""

import ast
import json
from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'blender/kits/shared')]

import export_map_policy as EMP
import gamedata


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
        for bad in ('0', '-1024', 'abc', True, False):
            with self.subTest(bad=bad):
                with self.assertRaises(ValueError):
                    EMP.resolve_map_policy('Squadron', None, {'maps': bad})
        with self.assertRaises(ValueError):
            EMP.resolve_map_policy('Corvette', None, {})

    def test_export7_delegates_to_resolve_map_policy(self):
        tree = ast.parse((HERE / 'export7.py').read_text(encoding='utf-8'))
        imported = any(
            isinstance(node, ast.Import) and any(a.name == 'export_map_policy' for a in node.names)
            for node in ast.walk(tree)
        )
        called = any(
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == 'resolve_map_policy'
            for node in ast.walk(tree)
        )
        self.assertTrue(imported, 'export7.py must import export_map_policy')
        self.assertTrue(called, 'export7.py must call export_map_policy.resolve_map_policy')


if __name__ == '__main__':
    unittest.main()
