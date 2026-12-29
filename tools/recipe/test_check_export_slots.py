"""Stage 7 regression tests using only in-memory glTF nodes and the real rules."""
import ast
import json
from pathlib import Path
import sys
import unittest

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'blender/kits/shared')]
import export_slots
import gamedata
import hardpoints as H


class Ship:
    def __init__(self, recipe):
        ship = json.loads((HERE / 'ships' / (recipe + '.json')).read_text(encoding='utf-8'))
        self.key = ship['game_ship']
        self.nodes = [dict(name=ship['game_code'], children=[])]
        self.g = dict(nodes=self.nodes, asset=dict(extras=dict(game_ship=self.key)))

    def add(self, name, parent=0, **extras):
        index = len(self.nodes)
        self.nodes[parent]['children'].append(index)
        self.nodes.append(dict(name=name, children=[], extras=extras))
        return index

    def exit(self, slot, weapon, arc, turret=None, number=0):
        ex = dict(kind='gun', slot=slot, weapon=weapon, arc=arc, size='S',
                  arc_deg=dict(T=135, F=30, S=60, P=60)[arc], radius=.01, socket='mount')
        if turret is not None:
            ex['turret'] = int(self.nodes[turret]['name'].split('_')[1])
        return self.add(f'hp_w{slot}_{weapon}_{arc}_{number}', turret or 0, **ex)

    def turret(self, index, slot, weapon, arc='T'):
        lo, hi = H.turret_arc(arc)
        t = self.add(f'turret_{index}', kind='turret', slot=slot, weapon=weapon, arc_lo=lo, arc_hi=hi)
        self.exit(slot, weapon, arc, t)
        return self.nodes[t]['extras']

    def problems(self):
        w = gamedata.weapons(self.key)
        req = H.required_points(w, gamedata.ship_attr(self.key, 'cls'), gamedata.ship_attr(self.key, 'fac'),
                                gamedata.ship_attr(self.key, 'hangar', default=0))
        return export_slots.check(self.g, 0, self.key, w, req)[0]


class ExportSlots(unittest.TestCase):
    def test_all_recipe_ids_resolve(self):
        for file in (HERE / 'ships').glob('*.json'):
            if file.name == '_template.json':
                continue
            with self.subTest(recipe=file.name):
                ship = Ship(file.stem)
                self.assertTrue(ship.nodes[0]['name'])
                self.assertIsInstance(gamedata.weapons(ship.key), list)
                if gamedata.ship_attr(ship.key, 'base'):
                    self.assertEqual(ship.key, ship.nodes[0]['name'])

    def test_destroyers_need_their_own_torpedo_exit(self):
        h8 = Ship('hegemony_H8')
        h8.exit(0, 'ion', 'F')
        h8.turret(0, 1, 'turbo')
        c13 = Ship('chorus_C13')
        c13.exit(0, 'bioplasma', 'T')
        c13.exit(1, 'bioplasma', 'F')
        e14 = Ship('deathless_E14')
        e14.exit(0, 'nlance', 'F')
        for ship, slot in ((h8, 2), (c13, 2), (e14, 1)):
            with self.subTest(ship=ship.key):
                self.assertEqual(ship.problems(), [f'weapon slot {slot} (torp F) has no hard point'])
                ship.exit(slot, 'torp', 'F')
                self.assertEqual(ship.problems(), [])

    def test_guard_uses_variant_slots(self):
        ship = Ship('deathless_E14_guard')
        self.assertEqual(ship.key, 'd_jackal_h')
        ship.exit(0, 'nlance', 'F')
        ship.turret(0, 1, 'gsentry')
        errors = '\n'.join(ship.problems())
        self.assertIn('turret_0: extras.weapon', errors)
        self.assertIn('hp_w1_gsentry_T_0: Godot has torp F', errors)
        self.assertIn('weapon slot 1 (torp F)', errors)
        self.assertIn('weapon slot 2 (gsentry T)', errors)

    def test_guard_parent_alone_can_be_wrong(self):
        ship = Ship('deathless_E14_guard')
        ship.exit(0, 'nlance', 'F')
        ship.exit(1, 'torp', 'F')
        pivot = ship.turret(0, 2, 'gsentry')
        self.assertEqual(ship.problems(), [])
        for slot in (1, -1, 3, '2', 2.0, None):
            with self.subTest(slot=slot):
                pivot['slot'] = slot
                self.assertIn('turret_0', '\n'.join(ship.problems()))

    def test_stale_arc_tag_and_stale_sweep(self):
        ship = Ship('corsair_A19')
        ship.exit(0, 'torp', 'F')
        pivot = ship.turret(0, 1, 'scatter', 'S')
        self.assertIn('hp_w1_scatter_S_0: Godot has scatter T', '\n'.join(ship.problems()))
        muzzle = ship.nodes[-1]
        muzzle['name'] = 'hp_w1_scatter_T_0'
        self.assertIn('extras.arc is', '\n'.join(ship.problems()))
        muzzle['extras'].update(arc='T', arc_deg=135)
        self.assertIn('turret_0: extras.arc_lo', '\n'.join(ship.problems()))
        pivot.update(arc_lo=-180, arc_hi=180)
        self.assertEqual(ship.problems(), [])

    def test_cruiser_needs_both_moving_slots_and_bay(self):
        ship = Ship('hegemony_H9E')
        ship.exit(2, 'ion', 'F')
        first = ship.turret(0, 0, 'turbo')
        ship.turret(1, 1, 'turbo')
        self.assertIn('hp_bay', '\n'.join(ship.problems()))
        ship.add('hp_bay_0', kind='bay', hangar=1)
        self.assertEqual(ship.problems(), [])
        first['slot'] = 1
        self.assertIn('turret_0 owns slot 1, not slot 0', '\n'.join(ship.problems()))
        first['slot'] = 0
        ship.nodes[-1]['name'] = 'hp_bay_bad'
        self.assertIn('no hp_bay', '\n'.join(ship.problems()))

    def test_cruiser_with_no_moving_groups(self):
        ship = Ship('hegemony_H9E')
        ship.exit(0, 'turbo', 'T')
        ship.exit(1, 'turbo', 'T')
        ship.exit(2, 'ion', 'F')
        errors = '\n'.join(ship.problems())
        self.assertEqual(errors.count('needs a moving turret parent'), 2)
        self.assertIn('no hp_bay', errors)

    def test_wrong_index_or_id_even_with_all_exits_present(self):
        ship = Ship('deathless_E14')
        ship.exit(0, 'nlance', 'F')
        ship.exit(1, 'torp', 'F')
        ship.exit(2, 'torp', 'F')
        ship.exit(1, 'htorp', 'F')
        errors = '\n'.join(ship.problems())
        self.assertIn('no weapon in slot 2', errors)
        self.assertIn('hp_w1_htorp_F_0: Godot has torp F', errors)

    def test_wrong_hull_or_ambiguous_ownership(self):
        ship = Ship('corsair_A20')
        ship.turret(0, 0, 'turret')
        ship.turret(1, 1, 'turret')
        ship.add('hp_bay_0', kind='bay', hangar=2)
        self.assertEqual(ship.problems(), [])
        ship.g['asset']['extras']['game_ship'] = 'c_marauder'
        ship.nodes[3]['name'] = 'turret_0'
        ship.nodes[3]['children'].append(2)
        errors = '\n'.join(ship.problems())
        self.assertIn('differs from recipe', errors)
        self.assertIn('duplicate turret index', errors)
        self.assertIn('more than one parent', errors)

    def test_traverse_stop_is_only_for_the_fixture(self):
        for recipe in ('_turret_fixture', 'C15s_23'):
            ship = Ship(recipe)
            ship.exit(0, 'scatter', 'P')
            ship.exit(1, 'scatter', 'S')
            ship.exit(2, 'torp', 'F')
            pivot = ship.turret(0, 3, 'flak')
            pivot.update(id='turA', arc_lo=-120, arc_hi=120)
            if recipe == '_turret_fixture':
                self.assertEqual(ship.problems(), [])
            else:
                self.assertIn('extras.arc_lo', '\n'.join(ship.problems()))

    def test_craft_and_organic_exceptions(self):
        for recipe, weapon in (('hegemony_HB1', 'bombs'), ('chorus_CS1BA2', 'sporeb')):
            ship = Ship(recipe)
            ship.exit(0, weapon, 'T')
            self.assertEqual(ship.problems(), [])
        drone = Ship('chorus_C12')
        drone.exit(0, 'bioplasma', 'F')
        drone.exit(1, 'tendril', 'T')
        self.assertEqual(drone.problems(), [])
        fighter = Ship('hegemony_HF1D')
        fighter.exit(0, 'guns', 'T')
        self.assertIn('moving turret', '\n'.join(fighter.problems()))

    def test_skin_mouth_owns_slot_and_identifies_parent(self):
        ship = Ship('chorus_C11')
        ship.exit(1, 'tendril', 'F')
        ship.exit(2, 'bioplasma', 'F')
        t = ship.add('turret_0', kind='turret', skin_bone='SacAim', flank_seat=1)
        m = ship.exit(0, 'tendril', 'T', t)
        self.assertEqual(ship.problems(), [])
        ship.nodes[m]['extras']['turret'] = 1
        self.assertIn('extras.turret', '\n'.join(ship.problems()))

    def test_objectives_and_station_have_no_roster_slots(self):
        for recipe in ('hegemony_O2', 'hegemony_O3'):
            self.assertEqual(Ship(recipe).problems(), [])
        station = dict(nodes=[dict(name='O1_37')])
        req = H.required_points([], 'station', 'hegemony')
        self.assertEqual(export_slots.check(station, 0, None, [], req), ([], {}))

    def test_zero_hangar_hull_rejects_orphan_hp_bay(self):
        # H10_23 (h_dominion) has hangar=0 in tables.json; exporting hp_bay_0 must fail Stage 7.
        ship = Ship('hegemony_H10')
        ship.turret(0, 0, 'hturbo', 'F')
        ship.turret(1, 1, 'hturbo', 'F')
        ship.exit(2, 'ion', 'F')
        ship.turret(2, 3, 'flak', 'T')
        self.assertEqual(ship.problems(), [])
        ship.add('hp_bay_0', kind='bay', hangar=0)
        errors = '\n'.join(ship.problems())
        self.assertIn('has no hangar', errors)
        self.assertIn('hp_bay_<n>', errors)
        # Shared variant h_vanguard_g (hangar=0) must also reject inherited hp_bay nodes.
        vg_w = gamedata.weapons('h_vanguard_g')
        vg_req = H.required_points(vg_w, gamedata.ship_attr('h_vanguard_g', 'cls'),
                                   gamedata.ship_attr('h_vanguard_g', 'fac'),
                                   gamedata.ship_attr('h_vanguard_g', 'hangar', default=0))
        self.assertEqual(vg_req['bay'], 0)
        vg = Ship('hegemony_H9E')
        vg.nodes[0]['name'] = 'h_vanguard_g'
        vg.g['asset']['extras']['game_ship'] = 'h_vanguard_g'
        vg.turret(0, 0, 'turbo', 'T')
        vg.turret(1, 1, 'turbo', 'T')
        vg.turret(2, 2, 'turbo', 'T')
        vg.exit(3, 'ion', 'F')
        self.assertEqual(export_slots.check(vg.g, 0, 'h_vanguard_g', vg_w, vg_req)[0], [])
        vg.add('hp_bay_0', kind='bay', hangar=1)
        vg.add('hp_bay_1', kind='bay', hangar=1)
        vg_errors = '\n'.join(export_slots.check(vg.g, 0, 'h_vanguard_g', vg_w, vg_req)[0])
        self.assertIn('has no hangar', vg_errors)
        self.assertIn('2 hp_bay_<n>', vg_errors)

    def test_hegemony_h10_and_zero_hangar_sheets_have_no_orphan_bay(self):
        # H10_23 (h_dominion) has hangar=0; build sheet, parity baseline, and Stage 7 must agree.
        self.assertEqual(gamedata.ship_attr('h_dominion', 'hangar', default=0), 0)
        ship = Ship('hegemony_H10')
        ship.turret(0, 0, 'hturbo', 'F')
        ship.turret(1, 1, 'hturbo', 'F')
        ship.exit(2, 'ion', 'F')
        ship.turret(2, 3, 'flak', 'T')
        self.assertEqual(ship.problems(), [])
        ship.add('hp_bay_0', kind='bay', hangar=0)
        self.assertEqual(ship.problems(), ['h_dominion has no hangar (hangar 0) but exports 1 hp_bay_<n> node(s)'])

        sheets_dir = HERE.parent / 'blender/build_sheets/ships'
        checked = set()
        for recipe_file in sorted((HERE / 'ships').glob('*.json')):
            if recipe_file.stem.startswith('_'):
                continue
            recipe = json.loads(recipe_file.read_text(encoding='utf-8'))
            sheet, game_ship = recipe.get('sheet'), recipe.get('game_ship')
            if not sheet or not game_ship or gamedata.ship_attr(game_ship, 'base'):
                continue
            if int(gamedata.ship_attr(game_ship, 'hangar', default=0) or 0) != 0:
                continue
            checked.add(sheet)
            tree = ast.parse((sheets_dir / f'{sheet}.py').read_text(encoding='utf-8-sig'))
            bay_lines = []
            for node in ast.walk(tree):
                if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) and node.func.attr == 'point':
                    kind = node.args[0] if node.args else next((kw.value for kw in node.keywords if kw.arg == 'kind'), None)
                    if isinstance(kind, ast.Constant) and kind.value == 'bay':
                        bay_lines.append(node.lineno)
            self.assertEqual(bay_lines, [], f'{sheet}.py ({game_ship}, hangar=0) still emits K.point("bay", ...) at {bay_lines}')
        self.assertIn('hegemony_H10', checked)

        selftest_tree = ast.parse((HERE.parent / 'blender/kits/hegemony/identity_selftest.py').read_text(encoding='utf-8'))
        parity = next(
            ast.literal_eval(node.value)
            for node in selftest_tree.body
            if isinstance(node, ast.Assign)
            and any(isinstance(t, ast.Name) and t.id == 'ORIGIN_MAIN_PARITY' for t in node.targets)
        )
        self.assertEqual(parity['hegemony_H10']['r209_hp']['bays'], [])


if __name__ == '__main__':
    unittest.main()
