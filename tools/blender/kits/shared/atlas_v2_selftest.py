"""atlas_v2.py (issue 4404): every step on small planted shapes, then the mistakes it exists to prevent.

  python tools/blender/kits/shared/atlas_v2_selftest.py          stock Python with numpy; no GPU
The rows that need Blender run in a second process when there is one (BLENDER, PATH or Ryan's PC) or in this one with a
pip-installed bpy, on the CPU, and say so when they were skipped. Nothing outside a temporary folder is written.
"""
import ast
import contextlib
import hashlib
import importlib.util
import io
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import types
import unittest
from unittest.mock import MagicMock, patch

import numpy as np

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
RECIPE, KITS = ROOT / 'tools/recipe', HERE.parent
for folder in (ROOT / 'tools/colab', ROOT / 'tools/blender/r209', RECIPE, HERE):
    sys.path.insert(0, str(folder))
import atlas_v2 as A  # noqa: E402

LIBRARY = json.loads((ROOT / 'godot/assets/ships/micro/micro_libs.json').read_text(encoding='utf-8'))['factions']
KIT_OF = dict(sunward='voidsworn', hullbreakers='hullbreakers', meridian='hegemony', glasswrights='ithar', chorus='chorus',
              eclipse='eclipse')
RES = 1024


# ------------------------------------------------------------------------------------------------------- fixtures
def load_stack(kit):
    """A kit's stack.py on a stock Python: stand-ins for Blender's modules, and no R209_ or GW_ finish switched in."""
    env = {k: v for k, v in os.environ.items() if not k.startswith(('R209_', 'GW_'))}
    stand_ins = {name: MagicMock() for name in ('bpy', 'bmesh', 'mathutils', 'paint3')}
    with patch.dict(os.environ, env, clear=True), patch.object(sys, 'path', [str(HERE), str(KITS), *sys.path]), \
            contextlib.redirect_stdout(io.StringIO()), patch.dict(sys.modules, stand_ins):
        spec = importlib.util.spec_from_file_location(f'av2_{kit}', KITS / kit / 'stack.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    return module


def zones_of(S):
    return set(S.ZONES) | set(getattr(S, 'ZONE_BY_KIND', {}).values()) | {S.FALLBACK}


def ring(n, r, z, turn=0.):
    a = np.arange(n) * 2 * math.pi / n + turn
    return np.stack((r * np.cos(a), r * np.sin(a), np.full(n, z)), axis=1)


def bands(low, high, n):
    return [(low + k, low + (k + 1) % n, high + (k + 1) % n, high + k) for k in range(n)]


def bolt(n=6, r=.004, h=.003, foot=True):
    """A flat-topped head: a ring on the plate, a ring at the top, its cap, and a foot in the plate."""
    faces = bands(0, n, n) + [tuple(range(n, 2 * n))]
    return np.concatenate((ring(n, r, 0), ring(n, .9 * r, h))), faces + ([tuple(range(n))[::-1]] if foot else [])


def rivet(n=8, r=.003, h=.002):
    co = np.concatenate((ring(n, r, 0), ring(n, .7 * r, .7 * h), [(0, 0, h)]))
    return co, bands(0, n, n) + [(n + k, n + (k + 1) % n, 2 * n) for k in range(n)]


def bead(k=6, w=.004, step=.01):
    """Three-cornered sections (top, one side, the other) along x, with both end caps."""
    co = np.array([p for i in range(k) for p in ((i * step, 0, w * .8), (i * step, w / 2, 0), (i * step, -w / 2, 0))])
    side = [(3 * i + a, 3 * i + b, 3 * i + 3 + b, 3 * i + 3 + a) for i in range(k - 1) for a, b in ((0, 1), (1, 2), (2, 0))]
    return co, [f[::-1] for f in side] + [(0, 1, 2), (3 * k - 1, 3 * k - 2, 3 * k - 3)]


BOX = np.array([(x, y, z) for z in (0, 1) for y in (0, 1) for x in (0, 1)], float)
BOX_FACES = [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)]


def sheet(xs, heights=None):
    """Quads in a row along x (1 unit deep in y), each its own island laid flat with a gap: a plate and its slivers."""
    z = heights or [0] * len(xs)
    xyz = [(x, y, h) for x, h in zip(xs, z) for y in (0, 1)]
    vert, uv, at = [], [], 0.
    for i in range(len(xs) - 1):
        wide = math.hypot(xs[i + 1] - xs[i], z[i + 1] - z[i])
        vert += [2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1]
        uv += [(at, 0), (at + wide, 0), (at + wide, 1), (at, 1)]
        at += wide + .05
    return vert, xyz, np.array(uv)


def net_of(xs, heights=None, scale=.3, kind=None):
    vert, xyz, uv = sheet(xs, heights)
    return A.Net([4] * (len(xs) - 1), vert, xyz, uv * scale + .01, kind)


def overlap_px(net, res=RES):
    return A.raster(net.uv[net.tri], net.face[net.tri[:, 0]], (res, res))[1]


# ------------------------------------------------------------------------------------------------------- the pure rules
class MicroTables(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.stacks = {f: load_stack(kit) for f, kit in KIT_OF.items()}

    def test_every_zone_of_every_stack_is_mapped_as_the_library_says(self):
        self.assertEqual(set(KIT_OF), set(LIBRARY) - {'shared'})
        for faction, S in self.stacks.items():
            with self.subTest(faction):
                self.assertEqual(A.micro_faults(S.MICRO_BY_ZONE, zones_of(S), S.GLOW, LIBRARY[faction]), [])
                self.assertEqual({z: A.micro_slot(z, S) for z in S.GLOW}, LIBRARY[faction]['lights'])
                self.assertLessEqual({A.micro_slot(z, S) for z in zones_of(S)}, {0, 1, 2, 3})

    def test_a_stack_made_for_one_ship_keeps_the_table(self):
        recipes = [json.loads(p.read_text(encoding='utf-8')) for p in sorted((RECIPE / 'ships').glob('*.json'))]
        opted = [r for r in recipes if r.get('atlas')]
        self.assertGreaterEqual(len(opted), 10)
        for recipe in opted:
            faction = next(f for f, kit in KIT_OF.items() if kit == {'deathless': 'eclipse', 'corsair': 'hullbreakers'}.get(
                recipe['faction'], recipe['faction']))
            S = self.stacks[faction]
            own = S.for_ship(recipe.get('game_code')) if hasattr(S, 'for_ship') else None
            with self.subTest(recipe['ship']):
                self.assertEqual(recipe['atlas'], 2)
                self.assertLessEqual(zones_of(own or S) | set((own or S).GLOW), set((own or S).MICRO_BY_ZONE))

    def test_planted_a_missing_zone_a_wrong_slot_and_a_stranger_are_named(self):
        S, lib = self.stacks['meridian'], LIBRARY['meridian']
        zone = sorted(S.ZONES)[0]
        for table, word in (({z: s for z, s in S.MICRO_BY_ZONE.items() if z != zone}, 'unmapped zone'),
                            ({**S.MICRO_BY_ZONE, zone: (S.MICRO_BY_ZONE[zone] + 1) % 4}, 'the library says'),
                            ({**S.MICRO_BY_ZONE, 'driftwood': 0}, 'is not a zone')):
            self.assertTrue(any(word in f for f in A.micro_faults(table, zones_of(S), S.GLOW, lib)), word)

    def test_a_light_and_an_unknown_zone_keep_the_legacy_grain(self):
        S = types.SimpleNamespace(MICRO_BY_ZONE={'hull': 0, 'dark': 3, 'glow': None})
        self.assertEqual([A.micro_byte(A.micro_slot(z, S)) for z in ('hull', 'dark', 'glow', 'driftwood')], [16, 112, 255, 255])

    def test_the_alpha_byte_is_the_middle_of_the_band_the_shader_reads(self):
        self.assertEqual([A.micro_byte(s) for s in (0, 1, 2, 3, 4, None)], [16, 48, 80, 112, 144, 255])
        for slot in range(5):
            for off in (-15, 0, 15):
                self.assertEqual((A.micro_byte(slot) + off) // 32, slot)
        self.assertEqual(A.LEGACY // 32, 7)
        for bad in (5, -1, 2.5):
            with self.assertRaises(ValueError):
                A.micro_byte(bad)


class Colours(unittest.TestCase):
    """What COLOR_0 of an exported primitive may hold."""
    slots = {0, 3, 4, None}

    def rgba(self, *alpha, rgb=255):
        return np.array([(rgb, rgb, rgb, a) for a in alpha])

    def test_good_colours_pass(self):
        self.assertEqual(A.colour_faults(self.rgba(16, 112, 144, 255), True, self.slots), [])
        self.assertEqual(A.colour_faults(self.rgba(255, 255), False, self.slots), [])

    def test_planted_black_on_a_glow_or_a_room(self):
        self.assertTrue(A.colour_faults(self.rgba(0, 0, rgb=0), False, self.slots))
        self.assertTrue(A.colour_faults(self.rgba(255, 255, rgb=0), False, self.slots))
        self.assertTrue(A.colour_faults(self.rgba(16, 16), False, self.slots), 'a room must not read a micro slot either')

    def test_planted_white_written_over_micro_id(self):
        self.assertTrue(any('lost' in f for f in A.colour_faults(self.rgba(255, 255, 255), True, self.slots)))
        self.assertTrue(A.colour_faults(self.rgba(16, 90), True, self.slots), 'nor a byte between two slots')


class Fasteners(unittest.TestCase):
    def shape(self, made, length=1., **more):
        return A.fastener(*made, length, **more)

    def test_each_shape_is_told_apart(self):
        for want, made in (('dome', rivet()), ('hex', bolt(6)), ('slot', bolt(8)), ('slot', bolt(5)), ('weld', bead())):
            got = self.shape(made)
            self.assertIsNotNone(got, want)
            self.assertEqual(got['shape'], want)
            self.assertLessEqual(max(np.abs(q).max() for q, h in zip(got['uv'], got['hidden']) if not h), 1 + 1e-9, 'inside its cell')

    def test_plain_ship_parts_are_not_fasteners(self):
        spike = rivet(h=.03)
        for name, made in (('box', (BOX * .004, BOX_FACES)), ('big bolt', (bolt()[0] * 3, bolt()[1])), ('spike', spike),
                           ('squashed bolt', (bolt()[0] * [1, .6, 1], bolt()[1])), ('scrambled bead', (np.roll(bead()[0], 3, axis=0), bead()[1]))):
            self.assertIsNone(self.shape(made), name)

    def test_every_size_of_a_shape_lands_on_the_same_cell(self):
        for make in (rivet, lambda r=.003: bolt(6, r)):
            small, large = (self.shape(make(r=r)) for r in (.002, .0035))
            reach = [max(np.linalg.norm(q, axis=1).max() for q in s['uv']) for s in (small, large)]
            np.testing.assert_allclose(reach, 1, atol=1e-9)

    def test_an_upright_wall_keeps_texels_and_the_foot_is_never_painted(self):
        co, faces = bolt(6, foot=True)
        got = self.shape((co, faces))
        area = [abs(sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(q, np.roll(q, -1, axis=0)))) / 2 for q in got['uv']]
        self.assertGreater(min(area[:6]), .1, 'a wall seen from above would fold to a line')
        self.assertEqual(got['hidden'], [False] * 7 + [True])

    def test_a_turned_or_mirrored_stud_reads_the_same(self):
        c, s = math.cos(1.1), math.sin(1.1)
        turn = np.array([(c, 0, s), (0, 1, 0), (-s, 0, c)])
        for flip in (1, -1):
            co, faces = bolt(6, .003)
            faces = faces if flip == 1 else [f[::-1] for f in faces]
            self.assertEqual(self.shape(((co * [flip, 1, 1]) @ turn.T + 5, faces), out=turn[:, 2])['shape'], 'hex')

    def test_the_strip_is_four_cells_of_48_with_16_between(self):
        self.assertEqual(A.STRIP_PX, (240, 48))
        for turned in (False, True):
            cells = np.array(list(A.strip_cells(RES, (100, 200), turned).values())) * RES
            run, still = (1, 0) if turned else (0, 1)
            np.testing.assert_allclose(np.diff(cells[:, run]), 64)
            np.testing.assert_allclose(cells[0], (124, 224))
            np.testing.assert_allclose(np.ptp(cells[:, still]), 0)


class Islands(unittest.TestCase):
    plate = (0, 1, 1.004, 1.008)            # one plate and two slivers of 0.004 beside it

    def test_slivers_unfold_onto_their_plate(self):
        net = net_of(self.plate)
        self.assertEqual(len(set(net.islands())), 3)
        self.assertLess(net.widths(net.islands(), RES)[1:].max(), A.SLIVER)
        made = A.merge_slivers(net, RES)
        self.assertEqual((made['slivers'], made['merged'], made['islands']), (2, 2, 1))
        self.assertEqual(len(set(net.islands())), 1, 'joined to the last bit, as Blender reads an island')
        self.assertEqual(overlap_px(net), 0)

    def test_a_rolled_edge_is_laid_flat_at_its_real_size(self):
        net = net_of((0, 1, 1, 1.004), (0, 0, .004, .004))      # up the plate's edge, then away from it
        A.merge_slivers(net, RES)
        self.assertEqual(len(set(net.islands())), 1)
        size = abs(net.areas())
        np.testing.assert_allclose(size / size[0], (1, .004, .004), rtol=1e-6)
        self.assertEqual(overlap_px(net), 0)

    def test_the_longest_shared_side_wins(self):
        # a sliver with a 1.0 side on plate 0 and a 0.02 side on plate 2
        xyz = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (1.02, 0, 0), (1.02, 1, 0), (1, -1, 0), (1.02, -1, 0), (1.5, -1, 0), (1.5, 0, 0)]
        vert = [0, 1, 2, 3, 1, 4, 5, 2, 6, 8, 9, 4, 1]
        uv = np.array([xyz[v][:2] for v in vert], float) * .2 + .3
        uv[4:8] += (.3, 0)
        uv[8:] += (0, -.01)
        net = A.Net([4, 4, 5], vert, xyz, uv)
        A.merge_slivers(net, 200)
        island = net.islands()
        self.assertEqual(island[1], island[0])
        self.assertNotEqual(island[1], island[2])

    def test_a_sliver_with_no_room_stays_where_it_is(self):
        net = net_of(self.plate)
        other = A.Net([4, 4], [0, 2, 3, 1, 2, 4, 5, 3], sheet((0, 1, 1.004))[1], net.uv[:8])
        # the plate's own island already covers the place where the sliver would unfold
        wide = A.Net([4, 4, 4], [0, 2, 3, 1, 2, 4, 5, 3, 1, 7, 6, 0], other.xyz.tolist() + [(0, 0, 1), (0, 1, 1)],
                     np.concatenate((other.uv, [other.uv[3], other.uv[3] + (.6, 0), other.uv[0] + (.6, 0), other.uv[0]])))
        self.assertEqual(wide.islands()[2], wide.islands()[0])
        for res in (RES, RES * 1e-5):       # planted: a pack that left next to no pixels must not loosen the overlap test
            self.assertEqual(A.merge_slivers(wide, res)['merged'], 0, res)

    def test_no_face_is_stretched_past_the_limit(self):
        for pull, joins in ((1.2, True), (1.3, False)):
            net = net_of((0, 1, 1.004))
            net.uv[:4] = net.uv[0] + (net.uv[:4] - net.uv[0]) * (1, pull)       # the plate's side is drawn that much too long
            net.uv[:4, 0] = net.uv[0, 0] + (net.uv[:4, 0] - net.uv[0, 0]) / pull
            self.assertEqual(A.merge_slivers(net, RES)['merged'], int(joins), pull)

    def test_a_visible_face_never_drops_to_the_wreck_density(self):
        for kinds, joined in (((1, 0), 0), ((0, 1), 1)):
            net = net_of((0, 1, 1.004), kind=np.array(kinds))
            for f in np.nonzero(net.kind)[0]:
                net.uv[4 * f:4 * f + 4] *= A.BREAK_SCALE
            made = A.merge_slivers(net, RES, {1: A.BREAK_SCALE})
            self.assertEqual(made['merged'], joined, kinds)
            if joined:
                self.assertEqual(net.kind.tolist(), [0, 0], 'a break-only sliver takes its neighbour\'s density')

    def test_a_pack_that_left_no_pixels_still_joins_by_shape(self):
        # hegemony_IM5: the gutters of 53,000 islands overfill the atlas, so its first pack left next to nothing of each
        net = net_of(self.plate)
        self.assertEqual(A.merge_slivers(net, RES * 1e-5)['islands'], 1)
        np.testing.assert_allclose(abs(net.areas()), np.array((1, .004, .004)) * .09, rtol=1e-6)
        self.assertEqual(overlap_px(net), 0)

    def test_a_folded_face_becomes_its_own_island(self):
        net = net_of((0, 1, 1.5))
        net.uv[4:] = net.uv[[1, 0, 3, 2]] * (1, 1)          # the second face lies back over the first
        net.uv[[5, 6]] = net.uv[[1, 2]] - (.1, 0)
        net.uv[[4, 7]] = net.uv[[1, 2]]
        island = net.islands()
        self.assertEqual(len(set(island)), 1)
        self.assertGreater(overlap_px(net), 0)
        self.assertEqual(A.split_folds(net, island, RES), 1)
        A._apart(net, island)
        self.assertEqual(len(set(net.islands())), 2)

    def test_spreading_many_islands_keeps_their_pixels(self):
        n = 5000
        vert = np.arange(4 * n)
        corner = np.array([(0, 0), (1, 0), (1, 1), (0, 1)]) * .003
        uv = np.concatenate([corner + .0001 * k % .9 for k in range(n)])
        uv[:4] = np.array([(0, 0), (1, 0), (1, 1), (0, 1)]) * .9          # and one that fills the atlas
        net = A.Net([4] * n, vert, np.zeros((4 * n, 3)), uv.copy())
        A._apart(net, np.arange(n))
        kept = np.float32(net.uv).astype(float).reshape(n, 4, 2)
        moved = (kept - kept[:, :1]) - (uv - np.repeat(uv[::4], 4, axis=0)).reshape(n, 4, 2)
        self.assertLess(abs(moved).max() * 4096, .1, 'a tenth of a pixel, once the mesh rounds it to 32 bits')
        lo, hi = kept.min(axis=1), kept.max(axis=1)
        self.assertEqual(len(np.unique(np.floor(lo + 1e-6), axis=0)), n, 'one spot each')
        self.assertTrue((hi - np.floor(lo + 1e-6) < 1.001).all())

    def test_the_gap_is_measured_in_whole_pixels(self):
        def squares(gap):
            box = np.array([(0, 0), (40, 0), (40, 30), (0, 0), (40, 30), (0, 30)], float).reshape(2, 3, 2)
            return np.concatenate((box + 20, box + (60 + gap, 25))) / 256, [0, 0, 1, 1]
        for gap in (16, 9, 0):
            labels, shared = A.raster(*squares(gap), (256, 256))
            self.assertEqual((A.nearest_gap(labels), shared), (gap, 0))
            self.assertAlmostEqual(int((labels >= 0).sum()), 2400, delta=24)
        self.assertAlmostEqual(A.raster(*squares(-10), (256, 256))[1], 10 * 25, delta=5, msg='planted: two islands that share pixels are counted')
        self.assertIsNone(A.nearest_gap(np.zeros((8, 8), int)))


class TrialBakes(unittest.TestCase):
    def test_a_trial_bake_gets_the_real_layout(self):
        for sizes, want in (((512, 1024), [4096, 4096]), ((4096, 2048), [4096, 2048]), ((8192, 4096), [8192, 4096])):
            seen = []
            with patch.object(A, '_length', lambda objs: 1.), patch.object(A, '_meshes', list), patch.object(A, 'break_faces', lambda *a: {}), \
                    patch.object(A, '_atlas', lambda objs, res, *a: seen.append(res) or {}), contextlib.redirect_stdout(io.StringIO()):
                A.layout(None, [], [], *sizes, diet=False)
            self.assertEqual(seen, want)


class SharedCell(unittest.TestCase):
    """Thirty rivets on one cell: what reaches the [0, 1] square that the bake paints."""

    def setUp(self):
        made = A.fastener(*rivet(), 1.)
        cell = np.array(A.strip_cells(256)['dome'])
        one = [cell + q * (A.CELL / 2 - .5) / 256 for q in made['uv']]
        self.uv = np.concatenate([q for _ in range(30) for q in one])
        self.total = np.array([len(q) for _ in range(30) for q in one])
        self.face = np.repeat(np.arange(len(self.total)), self.total)
        self.flags = np.where(np.arange(len(self.total)) < len(one), A.PAINTED, A.PARKED)
        self.one = len(one)

    def painted(self, uv):
        net = A.Net(self.total, np.arange(len(uv)), np.zeros((len(uv), 3)), uv)
        labels, shared = A.raster(net.uv[net.tri], net.face[net.tri[:, 0]], (256, 256))
        return set(np.unique(labels).tolist()) - {-1}, shared

    def test_only_the_first_stud_paints(self):
        uv = A.parked(self.uv, self.flags, self.face)
        faces, shared = self.painted(uv)
        self.assertEqual((faces, shared), (set(range(self.one)), 0))
        np.testing.assert_allclose(uv[self.flags[self.face] == A.PARKED] - self.uv[self.flags[self.face] == A.PARKED],
                                   np.tile((A.PARK, 0), (int((self.flags[self.face] == A.PARKED).sum()), 1)))
        self.assertTrue((A.parked(uv, self.flags, self.face) == uv).all(), 'twice is once')

    def test_planted_a_copy_left_on_the_cell_is_caught(self):
        faces, shared = self.painted(self.uv)
        self.assertGreater(shared, 0)
        self.assertFalse(faces <= set(range(self.one)))


class SurfaceGate(unittest.TestCase):
    """Planted: four hundred rivets on one cell must not hide a hull's real slivers from surface_gate.py."""

    def test_the_strip_does_not_dilute_real_slivers(self):
        try:
            import surface_gate
        except ImportError as error:
            self.skipTest(f'surface_gate.py needs {error.name}')

        def quad(x, y, w, h):
            return [[(x, y), (x + w, y), (x + w, y + h)], [(x, y), (x + w, y + h), (x, y + h)]]
        slivers = np.array([t for k in range(24) for t in quad(10 + 20 * k, 10, 2, 300)], float)
        studs = np.array([t for _ in range(400) for t in quad(600, 600, 47, 47)], float)
        uv = np.concatenate((slivers, studs))
        pos = np.random.default_rng(4404).random((len(uv), 3, 3))
        for k in range(0, len(uv), 2):              # the two halves of a quad share their diagonal
            pos[k + 1, 0], pos[k + 1, 1] = pos[k, 0], pos[k, 2]
        a, b = uv[:, 1] - uv[:, 0], uv[:, 2] - uv[:, 0]
        area = abs(a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]) / 2
        strip = np.arange(len(uv)) >= len(slivers)
        aware, blind = surface_gate.islands(pos, uv, area, strip), surface_gate.islands(pos, uv, area)
        self.assertEqual((aware['slivers'], blind['slivers']), (24, 24))
        self.assertGreater(aware['sliver_area_pct'], 80)
        self.assertLess(blind['sliver_area_pct'], 10, 'what the gate read before it knew the strip')
        self.assertEqual(aware['strip_copies'], 399)
        self.assertEqual((surface_gate.STRIP_SLOT, surface_gate.STRIP_CELL), (A.STRIP_SLOT, A.CELL))


class ReviewedEdits(unittest.TestCase):
    """stale_bakes.py: the edits of this issue leave every ship without "atlas": 2 as it was baked, and nothing else does."""

    def setUp(self):
        import stale_bakes
        self.SB = stale_bakes
        self.texts = dict(old='X = 1\n', new='X = 1\nif v2: Y = 2\n')
        self.key = ('tools/blender/kits/shared/paint_stack.py', *(hashlib.sha256(t.encode()).hexdigest() for t in self.texts.values()))

    def reviewed(self, recipe, path=None, new=None):
        show = {('pin', self.key[0]): self.texts['old'], ('new', self.key[0]): new or self.texts['new'],
                ('new', 'tools/recipe/ships/s.json'): json.dumps(recipe)}
        with patch.object(self.SB, 'show', lambda rev, p: show.get((rev, p))), \
                patch.object(self.SB, 'REVIEWED_KIT_EDITS', {self.key}):
            return self.SB.reviewed_kit_edit('s', 'pin', 'new', path or self.key[0])

    def test_planted_a_ship_that_did_not_opt_in_is_not_rebaked(self):
        self.assertTrue(self.reviewed({}))
        self.assertTrue(self.reviewed({'atlas': 1}))
        self.assertFalse(self.reviewed({'atlas': 2}), 'an opted ship is baked again')

    def test_planted_a_file_edited_after_the_review_is_not_accepted(self):
        self.assertFalse(self.reviewed({}, new=self.texts['new'] + '#\n'))
        self.assertFalse(self.reviewed({}, path='tools/blender/kits/shared/other.py'))

    def test_the_rows_are_whole_digests_of_the_coordinated_edit(self):
        rows = self.SB.REVIEWED_KIT_EDITS
        for path, old, new in rows:
            self.assertRegex(old, '^[0-9a-f]{64}$')
            self.assertRegex(new, '^[0-9a-f]{64}$')
            self.assertNotEqual(old, new)
            self.assertTrue((ROOT / path).is_file(), path)
        want = {'tools/blender/kits/shared/paint_stack.py', 'tools/blender/r209/bake_sheet.py', 'tools/recipe/export7.py'}
        want |= {f'tools/blender/kits/{kit}/stack.py' for kit in KIT_OF.values()}
        self.assertLessEqual(want, {path for path, _, _ in rows})


# ------------------------------------------------------------------------------------------------------- in Blender
def blender_exe():
    pc = Path.home() / 'Downloads/voidsworn_test/blender'
    named = os.environ.get('BLENDER')
    found = [named] if named else [shutil.which('blender')] + [str(p) for p in sorted(pc.glob('blender-*/blender.exe'))]
    return next((f for f in found if f and Path(f).is_file()), None)


def have_bpy():
    return importlib.util.find_spec('bpy') is not None


class InBlender(unittest.TestCase):
    def test_the_blender_rows(self):
        if have_bpy():
            self.skipTest('they run in this process')
        exe = blender_exe()
        if not exe:
            self.skipTest('no Blender here; the rows above need none')
        run = subprocess.run([exe, '-b', '--factory-startup', '-t', '2', '--python-exit-code', '1', '--python', __file__, '--', '--inside'],
                             capture_output=True, text=True, errors='replace', timeout=600)
        said = run.stdout + run.stderr
        self.assertEqual(run.returncode, 0, said[-6000:])
        self.assertIn('ATLAS_V2 BLENDER ROWS PASS', said, said[-6000:])


SIZE = 2048
STACK = types.SimpleNamespace(ZONES={'plate': 1, 'trim': 1, 'dark': 1}, FALLBACK='dark', GLOW={}, ZONE_BY_KIND={('gun', 'plate'): 'trim'},
                              MICRO_BY_ZONE={'plate': 0, 'trim': 2, 'dark': 3})


def export_helpers(names, **given):
    """The real functions of export7.py, which runs a whole export when it is imported."""
    top = ast.parse((RECIPE / 'export7.py').read_text(encoding='utf-8'))
    picked = [n for n in top.body if isinstance(n, ast.FunctionDef) and n.name in names
              or isinstance(n, ast.Assign) and getattr(n.targets[0], 'id', '') in names]
    space = dict(np=np, **given)
    exec(compile(ast.Module(picked, []), 'export7.py', 'exec'), space)
    if set(names) - set(space):
        raise AssertionError(f'export7.py lost {sorted(set(names) - set(space))}')
    return space


def read_glb(path):
    data = Path(path).read_bytes()
    n = struct.unpack_from('<I', data, 12)[0]
    doc, blob = json.loads(data[20:20 + n]), data[28 + n:]

    def array(i):
        a = doc['accessors'][i]
        v = doc['bufferViews'][a['bufferView']]
        kind = {5126: '<f4', 5123: '<u2', 5121: 'u1', 5125: '<u4'}[a['componentType']]
        wide = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[a['type']]
        got = np.frombuffer(blob, kind, a['count'] * wide, v.get('byteOffset', 0) + a.get('byteOffset', 0)).reshape(-1, wide)
        return np.round(got / np.iinfo(got.dtype).max * 255).astype(int) if a.get('normalized') else got
    return {doc['materials'][p['material']]['name']: (array(p['attributes']['COLOR_0']) if 'COLOR_0' in p['attributes'] else None,
                                                      doc['materials'][p['material']])
            for mesh in doc['meshes'] for p in mesh['primitives']}


def blender_rows():
    import bpy

    class Rows(unittest.TestCase):
        @classmethod
        def setUpClass(cls):
            cls.tmp = tempfile.TemporaryDirectory()
            cls.laid_out = None         # one layout serves every row: most of its half minute is Blender's packer
            bpy.ops.wm.read_factory_settings(use_empty=True)
            H, P = cls('ship').ship()
            with contextlib.redirect_stdout(io.StringIO()):
                cls.report = A.layout(STACK, H, P, SIZE, SIZE, diet=False)
            cls.laid_out = str(Path(cls.tmp.name) / 'laid.blend')
            bpy.ops.wm.save_as_mainfile(filepath=cls.laid_out)

        @classmethod
        def tearDownClass(cls):
            cls.tmp.cleanup()

        def laid(self):
            bpy.ops.wm.open_mainfile(filepath=self.laid_out)
            return [bpy.data.objects[n] for n in ('hull', 'sealed', 'gone')], [bpy.data.objects['gun']], self.report

        def thing(self, name, made, *zones, index=None, at=(0, 0, 0), scale=1., **props):
            co, faces = made
            me = bpy.data.meshes.new(name)
            me.from_pydata([tuple(p) for p in np.asarray(co, float) * scale + at], [], faces)
            for z in zones:
                me.materials.append(bpy.data.materials.get(z) or bpy.data.materials.new(z))
            if index is not None:
                me.polygons.foreach_set('material_index', index)
            o = bpy.data.objects.new(name, me)
            bpy.context.scene.collection.objects.link(o)
            for k, v in props.items():
                o[k] = v
            bpy.context.view_layer.update()
            return o

        def many(self, parts):
            co, faces, base = [], [], 0
            for (c, f), at in parts:
                co.append(np.asarray(c, float) + at)
                faces += [tuple(base + v for v in q) for q in f]
                base += len(c)
            return np.concatenate(co), faces

        def ship(self):
            """A 1 unit hull box with studs on its deck and slivers round its rim, a box sealed inside it, a mesh the diet
            emptied, and a gun."""
            deck = [(rivet(), (.03 + .03 * i, .05, .15 - .0015 * (5 < i < 11))) for i in range(12)] + [(bolt(6, .003), (.03 + .03 * i, .1, .15)) for i in range(6)]
            deck += [(bolt(8, .003), (.3, .1, .15)), (bead(), (.1, .16, .15))]
            rim = [(BOX * (.35, .0008, .02), (.02, .02 + .12 * k, .15)) for k in range(3)]
            roof = ([(0, 0, 0), (.2, 0, 0), (.2, .06, 0), (0, .06, 0)], [(0, 1, 2, 3)]), (.01, .02, .16)       # over the first six rivets
            hull = [roof, ((BOX * (.4, .3, .15), BOX_FACES), (0, 0, 0))] + [((c, BOX_FACES), at) for c, at in rim] + deck
            # a few big islands among a few small ones take Blender's packer minutes: this many small plates take it a second
            plate = [(0, 0, 0), (.02, 0, 0), (.02, .015, 0), (0, .015, 0)], [(0, 1, 2, 3)]
            loose = [(plate, (.03 * (k % 30), .02 * (k // 30), .5)) for k in range(1500)]
            H = [self.thing('hull', self.many(hull + loose), 'plate'), self.thing('sealed', (BOX * (.2, .1, .05), BOX_FACES), 'dark', at=(.1, .1, .05)),
                 self.thing('gone', (np.zeros((0, 3)), []), 'plate')]
            gun = [((BOX * .05, BOX_FACES), (.3, .1, .2))] + [(plate, (.03 * (k % 30), .02 * (k // 30), .6)) for k in range(1500)]
            P = [self.thing('gun', self.many(gun), 'plate', part_kind='gun')]
            return H, P

        def test_the_layout_on_a_small_ship(self):
            H, P, rep = self.laid()
            hull = rep['hull']
            self.assertEqual(hull['fasteners'], dict(dome=12, hex=6, slot=1, weld=1))
            self.assertEqual(hull['overlap_px'], 0)
            self.assertGreaterEqual(min(rep[k]['gap_px'] for k in ('hull', 'parts')), A.GUTTER)
            self.assertGreaterEqual(hull['break_faces'], 6, 'the sealed box')
            self.assertGreaterEqual(hull['merged'], 3)
            self.assertIsNone(rep['diet'])
            for o in H + P:             # the emptied mesh too: paint_stack reads a UV layer from every object
                uv = A._get(o.data.uv_layers.active.data, 'uv', np.float32, 2)
                self.assertTrue(((uv >= 0) & (uv <= 1)).all(), o.name)
            # every copy of a shape on its own cell, on whole pixels
            me, cells = H[0].data, A.strip_cells(SIZE, hull['strip']['px'], hull['strip']['turned'])
            on = np.repeat(A._flags(me) > 0, A._get(me.polygons, 'loop_total', np.int64))
            uv = A._get(me.uv_layers.active.data, 'uv', np.float32, 2)[on]
            near = np.min([abs(uv - c).max(axis=1) for c in cells.values()], axis=0)
            self.assertLessEqual(near.max() * SIZE, A.CELL / 2)
            # a sealed face keeps less paint, and is still there
            density = [math.sqrt(abs(n.areas()).sum() / sum(p.area for p in o.data.polygons)) for o in H[:2]
                       for n in [A._net([o], {o.name: np.zeros(len(o.data.polygons), np.int64)})[0]]]
            self.assertLess(density[1] / density[0], .55)
            self.assertEqual(len(H[1].data.polygons), 6)

        def test_the_painted_stud_stands_in_the_open(self):
            H, _, _ = self.laid()
            me = H[0].data
            rivets = [p.center.x for p, f in zip(me.polygons, A._flags(me)) if f == A.PAINTED and .04 < p.center.y < .06]
            self.assertTrue(rivets)
            self.assertGreater(min(rivets), .35, 'six stand under a roof and five are sunk to the tip: all wear the last one\'s light')

        def bake(self, park):
            """Bake the hull's own colour: green, and red on every stud that shares a cell without being the painted one."""
            H, _, _ = self.laid()
            J = H[0].copy()
            J.data = H[0].data.copy()
            bpy.context.scene.collection.objects.link(J)
            for o in H:
                o.hide_render = True
            if park:
                A.park_copies(J)
            image = bpy.data.images.new('cell', SIZE, SIZE, float_buffer=True)
            J.data.materials.clear()
            for colour in ((0, 1, 0, 1), (1, 0, 0, 1)):
                m = bpy.data.materials.new('flat')
                m.use_nodes = True
                m.node_tree.nodes.clear()
                shine, out, tex = (m.node_tree.nodes.new(k) for k in ('ShaderNodeEmission', 'ShaderNodeOutputMaterial', 'ShaderNodeTexImage'))
                shine.inputs['Color'].default_value = colour
                tex.image = image
                m.node_tree.nodes.active = tex
                m.node_tree.links.new(shine.outputs[0], out.inputs['Surface'])
                J.data.materials.append(m)
            J.data.polygons.foreach_set('material_index', (A._flags(J.data) == A.PARKED).astype(np.int32))
            scene = bpy.context.scene
            scene.render.engine, scene.cycles.device, scene.cycles.samples = 'CYCLES', 'CPU', 1
            bpy.ops.object.select_all(action='DESELECT')
            J.select_set(True)
            bpy.context.view_layer.objects.active = J
            bpy.ops.object.bake(type='EMIT', margin=0, use_clear=True)
            px = np.empty(SIZE * SIZE * 4, np.float32)
            image.pixels.foreach_get(px)
            px = px.reshape(-1, 4)
            return int((px[:, 0] > .5).sum()), int((px[:, 1] > .5).sum())

        def test_a_real_bake_paints_no_parked_stud(self):
            red, green = self.bake(True)
            self.assertEqual(red, 0)
            self.assertGreater(green, 1000)

        def test_planted_an_unparked_stud_paints_over_the_cell(self):
            self.assertGreater(self.bake(False)[0], 100)

        def test_micro_id_reads_each_faces_zone(self):
            H, P, _ = self.laid()
            self.assertEqual(set(A.write_micro_id(STACK, H)), {16, 112, 144})
            self.assertEqual(A.write_micro_id(STACK, P), {80: 1506}, 'the part kind outranks the material')
            at = H[0].data.color_attributes[A.MICRO]
            self.assertEqual((at.domain, at.data_type), ('CORNER', 'BYTE_COLOR'))

        def joined(self, fill=None, wipe=False, micro=True, only_paint=True):
            """The hull, a glow and a room joined and written as export7.py does it; {material: (COLOR_0, material json)}."""
            H, P, _ = self.laid()
            A.write_micro_id(STACK, H)
            paint = bpy.data.materials.new('ship_hull')
            paint['micro_lib'] = 1
            for o in H:
                o.data.materials.clear()
                o.data.materials.append(paint)
                o.data.polygons.foreach_set('material_index', np.zeros(len(o.data.polygons), np.int32))
            extra = [self.thing('lamp', (BOX * .05, BOX_FACES), 'glow', at=(.5, .5, .2)), self.thing('room', (BOX * .1, BOX_FACES), 'room')]
            E = export_helpers(('MICRO', 'white_micro_id', 'micro_id_on_paint', 'COLOURS'), ship=dict(atlas=2 if micro else None))
            liner = bpy.data.materials.new('liner')
            H[1].data.materials.append(liner)           # the thickness modifier's inner skin keeps the hull's own corners
            H[1].data.polygons.foreach_set('material_index', np.ones(6, np.int32))
            for o in H + extra:
                if not micro and o.data.color_attributes.get(A.MICRO):
                    o.data.color_attributes.remove(o.data.color_attributes[A.MICRO])
                had = o.data.color_attributes.get(A.MICRO)
                E['white_micro_id'](o.data)
                if wipe or (fill is not None and not had):      # planted: white over what the paint stored, or black beside it
                    value = np.full(4 * len(o.data.loops), 1. if wipe else fill, np.float32)
                    o.data.color_attributes[A.MICRO].data.foreach_set('color', value)
            bpy.ops.object.select_all(action='DESELECT')
            for o in H + extra:
                o.select_set(True)
            bpy.context.view_layer.objects.active = H[0]
            bpy.ops.object.join()
            if only_paint:
                E['micro_id_on_paint'](H[0].data)
            path = str(Path(self.tmp.name) / 'ship.glb')
            with contextlib.redirect_stdout(io.StringIO()):
                bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_extras=True, **E['COLOURS'])
            return read_glb(path)

        def faults(self, got):
            return {name: A.colour_faults(rgba, bool(m.get('extras', {}).get('micro_lib')), {0, 3, 4, None}) for name, (rgba, m) in got.items()}

        def test_the_export_carries_every_slot_and_plain_white_elsewhere(self):
            got = self.joined()
            self.assertEqual(set(got), {'ship_hull', 'glow', 'room', 'liner'})
            self.assertEqual({k: v for k, v in self.faults(got).items() if v}, {})
            self.assertEqual(set(got['ship_hull'][0][:, 3].tolist()), {16, 144})

        def test_planted_black_glow_and_rooms(self):
            bad = self.faults(self.joined(fill=0, only_paint=False))
            self.assertTrue(bad['glow'] and bad['room'], bad)
            self.assertTrue(bad['liner'], 'and the inner skin the thickness modifier made still reads the hull\'s slot')
            self.assertFalse(any(self.faults(self.joined(fill=0)).values()), 'micro_id_on_paint() puts all three right')

        def test_planted_white_over_micro_id(self):
            self.assertTrue(any('lost' in f for f in self.faults(self.joined(wipe=True))['ship_hull']))

        def test_a_ship_that_did_not_opt_in_gets_no_colour(self):
            self.assertEqual({k: v[0] for k, v in self.joined(micro=False).items() if v[0] is not None}, {})

    return Rows


class ChartMergeAndPacker(unittest.TestCase):
    """Bundle B2 pure-NumPy chart-merge, uniform rect packer, and authored_uv pass-through checks."""

    def test_beveled_strip_merges_and_packs_cleanly(self):
        # Two smooth-creased plates (20 deg bend) plus a separate sharp plate
        xyz = np.array([
            [0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0],
            [1.93969262, 0.0, 0.34202014], [1.93969262, 1.0, 0.34202014],
            [3.0, 0.0, 0.0], [4.0, 0.0, 0.0], [4.0, 1.0, 0.0], [3.0, 1.0, 0.0],
        ], dtype=np.float64)
        tris = np.array([
            [0, 1, 2], [0, 2, 3],
            [1, 4, 5], [1, 5, 2],
            [6, 7, 8], [6, 8, 9],
        ], dtype=np.int64)
        res = A.pack_uv_charts(xyz, tris, tex_size=1024, gutter_px=16, angle_deg=45.0, verify_raster=True)
        tel = res['telemetry']
        self.assertEqual(tel['island_count'], 2)
        self.assertEqual(tel['overlap_count'], 0)
        self.assertEqual(tel['raster_overlap_px'], 0)
        self.assertGreaterEqual(tel['min_gutter_px'], 16.0)
        self.assertGreaterEqual(tel['raster_gap_px'], 16)
        self.assertLess(tel['texel_density_ratio_max_min'], 1.01)
        self.assertTrue(np.isfinite(res['uv']).all())
        self.assertTrue(((res['uv'] > 0.0) & (res['uv'] < 1.0)).all())

    def test_authored_uv_passthrough_preserves_exact_coordinates(self):
        xyz = np.array([[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]], dtype=np.float64)
        tris = np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int64)
        authored = np.array([
            [0.10, 0.20], [0.60, 0.20], [0.60, 0.70],
            [0.10, 0.20], [0.60, 0.70], [0.10, 0.70],
        ], dtype=np.float32)
        res = A.pack_uv_charts(
            xyz, tris, tex_size=1024, authored_uv=authored, authored_mode='passthrough', preserve_authored_uv=True
        )
        np.testing.assert_array_equal(res['uv'], authored)
        self.assertEqual(res['telemetry']['island_count'], 1)
        self.assertEqual(res['telemetry']['overlap_count'], 0)


if __name__ == '__main__':
    inside = '--inside' in sys.argv
    suite, load = unittest.TestSuite(), unittest.defaultTestLoader.loadTestsFromTestCase
    if not inside:
        for case in (MicroTables, Colours, Fasteners, Islands, TrialBakes, SharedCell, SurfaceGate, ReviewedEdits, ChartMergeAndPacker, InBlender):
            suite.addTests(load(case))
    if inside or have_bpy():
        suite.addTests(load(blender_rows()))
    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2).run(suite)
    if inside and result.wasSuccessful():
        print('ATLAS_V2 BLENDER ROWS PASS')
    sys.stdout.flush()
    if not result.wasSuccessful():
        raise SystemExit(1)
