"""Refs #4844. Run with stock Python and numpy. No Blender, render or bake."""
import json
import os
import sys
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import numpy as np


class Vector(np.ndarray):
    """The mathutils operations used by Capital.body, the facet chart and the lap sweep."""
    def __new__(cls, coords=(0, 0, 0)):
        return np.array(coords, float).view(cls)

    x = property(lambda v: v[0])
    y = property(lambda v: v[1])
    z = property(lambda v: v[2])
    length = property(np.linalg.norm)

    def cross(self, other):
        return Vector(np.cross(self, other))

    def lerp(self, other, t):
        return self + (other - self) * t

    def normalize(self):
        self /= self.length

    def normalized(self):
        return self / self.length

    def negate(self):
        self *= -1


KITS = Path(__file__).resolve().parents[1]
scene = {}
stubs = dict(bpy=SimpleNamespace(context=SimpleNamespace(scene=scene)), kit=MagicMock(),
             mathutils=SimpleNamespace(Vector=Vector, Matrix=MagicMock()))
with patch.dict(sys.modules, stubs), patch.object(sys, 'path', [str(KITS), str(KITS.parent / 'build_sheets'), *sys.path]):
    from voidsworn import parts, stack as sun
    from hullbreakers import stack as ash
    from ships import voidsworn_V17 as hammer


def build(stage):
    # Keep the real loft rings and stations, skipping unrelated fittings and Blender objects.
    kit = MagicMock(code=hammer.CODE, length=hammer.LENGTH)
    hull = hammer.Capital(kit, hammer.STATIONS, .18)
    ship = MagicMock(K=kit, HP=parts, x=hull.x, dims=hull.dims, body=hull.body)
    with patch.dict(os.environ, R209_STAGE1=stage), patch.object(hammer, 'Capital', return_value=ship):
        hammer.build(kit)
    return ship


class Stage1(unittest.TestCase):
    def test_hammer_rivets(self):
        rings = [[(x, 1, 0), (x, -1, 0), (x, -1, -1), (x, 1, -1)] for x in (4, 0)]

        def studs(kit):
            with patch.object(parts, '_dome6', return_value=([], [])) as dome:
                _, _, laid = kit.forged_scale(rings, (0, 1), bands=(2.,))
            return laid, [call.args[2] for call in dome.call_args_list]

        original, before = studs(parts)
        pilot, after = studs(build('1').HP)
        self.assertEqual(original, pilot)
        self.assertTrue(0 < len(after) < len(before) * .4)
        self.assertLess(max(after), min(before) * .5)
        self.assertEqual((original, before), studs(build('0').HP))
        self.assertEqual((original, before), studs(parts))

    def test_crew_scale_clusters(self):
        build('0').window_pair.assert_called_once()
        calls = build('1').K._surface_part.call_args_list
        self.assertEqual(len(calls), 10)
        self.assertIn('glow', sun.FURNACE_ZONES)
        self.assertIn('glow', sun.ENGINE_GLOW['extra_zones'])
        self.assertTrue(all(b < g < r < sun.THRESHOLD for _, (r, g, b) in sun.FURNACE_RAMP))
        patterns, sides = set(), set()
        for call in calls:
            fid, part, position, normal = call.args[:4]
            sides.add((fid[:3], np.sign(position.y)))
            self.assertGreater(normal.y * position.y, 0)
            self.assertTrue(parts.detail_ok('slit', [c['name'] for c in part.comps]))
            panes = [np.array(c['verts']) for c in part.comps if c['mat'] == 'glow']
            self.assertGreaterEqual(len(panes), 3)
            brow = max(v.z for c in part.comps if 'brow' in c['name'] for v in c['verts'])
            for pane in panes:
                self.assertAlmostEqual(np.ptp(pane[:, 0]), .03)
                self.assertLess(pane[:, 2].max(), brow)
            centres = sorted((p[:, 1].mean(), p[:, 0].mean()) for p in panes)
            self.assertGreater(np.ptp([y for _, y in centres]), .01)
            self.assertGreater(np.ptp(np.diff([x for x, _ in centres])), .02)
            patterns.add(tuple(centres))
        self.assertGreaterEqual(len(patterns), 3)
        self.assertEqual(sides, {(kind, s) for kind in ('CMD', 'GAL', 'HEA') for s in (-1, 1)})

    def test_local_self_light(self):
        flags = ('BEVEL_NORMAL', 'EMISSIVE_ATLAS', 'PARTS_EMISSIVE_ATLAS', 'SELF_LIGHTS')
        with patch.dict(os.environ, R209_STAGE1='1'):
            pilot = sun.for_ship('V17_37')
            self.assertTrue(all(getattr(pilot, flag, False) for flag in flags))
            for code in ('V16_37', 'V18_51', 'voidsworn_SF3'):
                other = sun.for_ship(code)
                self.assertFalse(any(getattr(other, flag, False) for flag in flags))
        with patch.dict(os.environ, R209_STAGE1='0'):
            self.assertFalse(any(getattr(sun.for_ship('V17_37'), f, False) for f in flags))
        self.assertEqual(len(pilot.SELF_LIGHTS), 13)
        for light in pilot.SELF_LIGHTS:
            r, g, b = light['color']
            self.assertTrue(0 < b < g < r <= 1)
            self.assertTrue(0 < light['energy'] <= .001)
            self.assertTrue(0 < light['radius'] < light['cutoff'] < .03)
        for call in build('1').K._surface_part.call_args_list:
            _, _, p, n = call.args[:4]
            def reaches(light):
                d = Vector(light['position']) * hammer.LENGTH - p
                return d.dot(n) > 0 and d.length < min(.24, light['cutoff'] * hammer.LENGTH)
            self.assertTrue(any(map(reaches, pilot.SELF_LIGHTS)))
        throats = [Vector(src['position']) * hammer.LENGTH for src in pilot.SELF_LIGHTS if src['position'][0] < -.45]
        self.assertEqual(sorted(round(p.y, 2) for p in throats), [-1.53, 0, 1.53])
        self.assertTrue(all(-10.2 < p.x < -9.95 and .1 < p.z < .23 for p in throats))

    def test_only_the_a16_barge_gets_the_quiet_finish(self):
        recipe = json.loads((KITS.parents[1] / 'recipe/ships/corsair_A16.json').read_text(encoding='utf-8'))
        self.assertEqual((recipe['game_code'], recipe['sheet']), ('C19_51', 'corsair_A16'))

        def finish(sheet, stage):
            with patch.dict(scene, r209_sheet=sheet), patch.dict(os.environ, R209_STAGE1=stage):
                ash.configure_size(26.)
            return (ash.CONTRAST_PILOT['wear_boost'], ash.CONTRAST_PILOT['edge_glint'],
                    ash.LAYERS['grain_scale'], ash.LAYERS['grain'], ash.LAYERS['wear'])

        old = (1.68, .68, 260., .14, 1.25)
        self.assertEqual(finish('corsair_A16', '0'), old)
        colours = {k: (v['lo'], v['hi'], v['metal']) for k, v in ash.ZONES.items()}
        self.assertEqual(finish('corsair_A16', '1'), (.65, .18, 120., .04, .55))
        self.assertTrue(ash.BEVEL_NORMAL)
        for name, zone in ash.ZONES.items():
            self.assertLessEqual(zone.get('wear', ash.LAYERS['wear']), .55)
            self.assertEqual(colours[name], (zone['lo'], zone['hi'], zone['metal']))
        for key in ('panel_relief', 'seam_dark', 'ao_dark', 'grime'):
            self.assertEqual(ash.LAYERS[key], ash._SHIP_LAYERS[key])
        self.assertEqual(finish('corsair_A19', '1'), old)
        self.assertFalse(ash.BEVEL_NORMAL)
        self.assertEqual(finish('corsair_A16', '0'), old)
        self.assertEqual(ash.ZONES['iron']['wear'], 1.25)


if __name__ == '__main__':
    unittest.main()
