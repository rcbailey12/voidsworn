"""Issue 4908: check_export.py refuses a surface that would draw NaN in the game (no Blender, no ship folder; needs numpy).

A face with no area can leave a tangent parallel to its normal. The game's light then has no third axis, writes NaN, and glow
spreads it into a white flash. The first class asks the two functions, the second runs the whole check on a real .glb file.
usage: python test_check_export_tangent_nan.py
"""
import contextlib
import io
import json
from pathlib import Path
import struct
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'blender/kits/shared')]

import numpy as np

import check_export as CE
import contract_selftest as CS

SQUARE = np.array([[0, 0, 0], [.1, 0, 0], [.1, 0, .1], [0, 0, .1]], np.float32)
FACES = np.array([[0, 1, 2], [0, 2, 3]])
UP = np.tile(np.array([0, 1, 0], np.float32), (4, 1))
ALONG = np.tile(np.array([1, 0, 0, 1], np.float32), (4, 1))


def changed(rows, at, value):
    out = rows.copy()
    out[at] = value
    return out


class Frames(unittest.TestCase):
    def faults(self, pos=SQUARE, idx=FACES, normal=UP, tangent=ALONG):
        faces, verts = CE.frame_faults(pos, idx, normal, tangent)
        return faces.tolist(), verts.tolist()

    def test_a_sound_surface_has_no_fault(self):
        self.assertEqual(self.faults(), ([], []))
        self.assertEqual(self.faults(tangent=changed(ALONG, (slice(None), 3), -1)), ([], []))
        self.assertEqual(CE.frame_report('hull', SQUARE, FACES, UP, ALONG), ([], []))

    def test_parallel_frames_either_way_round(self):
        for sign in (1, -1):
            with self.subTest(sign=sign):
                self.assertEqual(self.faults(tangent=changed(ALONG, 2, [0, sign, 0, 1])), ([], [2]))

    def test_the_angle_limit(self):
        for sine, bad in ((0, 1), (1e-5, 1), (9e-4, 1), (1.2e-3, 0), (.1, 0), (1, 0)):
            with self.subTest(sine=sine):
                lean = [sine, (1 - sine * sine) ** .5, 0, 1]
                self.assertEqual(self.faults(tangent=changed(ALONG, 1, lean)), ([], [1] * bad))

    def test_length_does_not_hide_or_fake_an_angle(self):
        self.assertEqual(self.faults(normal=UP * 40, tangent=changed(ALONG, 1, [.02, 40, 0, 1])), ([], [1]))
        self.assertEqual(self.faults(normal=UP * .9, tangent=ALONG * np.float32([.9, .9, .9, 1])), ([], []))

    def test_short_or_unreadable_vectors(self):
        cases = dict(zero_normal=(changed(UP, 3, 0), ALONG), short_normal=(UP * .1, ALONG),
                     zero_tangent=(UP, changed(ALONG, 3, [0, 0, 0, 1])), short_tangent=(UP, changed(ALONG, 3, [.1, 0, 0, 1])),
                     no_side=(UP, changed(ALONG, 3, [1, 0, 0, 0])))
        for bad in (np.nan, np.inf, -np.inf):
            for part in range(4):
                cases[f'tangent_{bad}_{part}'] = (UP, changed(ALONG, (3, part), bad))
                if part < 3: cases[f'normal_{bad}_{part}'] = (changed(UP, (3, part), bad), ALONG)
        for name, (normal, tangent) in cases.items():
            with self.subTest(name):
                faces, verts = self.faults(normal=normal, tangent=tangent)
                self.assertEqual(faces, [])
                self.assertIn(3, verts)

    def test_a_vertex_no_face_uses_does_not_count(self):
        self.assertEqual(self.faults(idx=FACES[:1], tangent=changed(ALONG, 3, [0, 1, 0, 1])), ([], []))

    def test_faces_with_no_area(self):
        cases = dict(repeated_index=(SQUARE, [0, 2, 2]), same_place=(changed(SQUARE, 3, SQUARE[2]), [0, 2, 3]),
                     one_line=(changed(SQUARE, 3, [.05, 0, 0]), [0, 1, 3]), unreadable=(changed(SQUARE, 3, np.nan), [0, 2, 3]))
        for name, (pos, face) in cases.items():
            with self.subTest(name):
                self.assertEqual(self.faults(pos=pos, idx=np.array([[0, 1, 2], face]))[0], [1])

    def test_a_tiny_sound_face_passes(self):
        self.assertEqual(self.faults(pos=SQUARE * np.float32(1e-3)), ([], []))

    def test_only_a_surface_with_its_own_tangents_is_refused(self):
        flat = np.array([[0, 1, 2], [0, 2, 2]])
        probs, notes = CE.frame_report('hull', SQUARE, flat, UP, ALONG)
        self.assertEqual((len(probs), notes), (1, []))
        self.assertIn('hull: 1 of 2 faces have no area', probs[0])
        probs, notes = CE.frame_report('hull', SQUARE, flat, UP)
        self.assertEqual((probs, len(notes)), ([], 1))
        self.assertTrue(notes[0].startswith('WARNING: hull: 1 of 2 faces have no area'))


class WholeCheck(unittest.TestCase):
    """The contract fixture ship with flat shaded surfaces that carry normals and tangents, read back from its .glb."""

    def run_check(self, spoil=None, surface='_hull', tangents=True):
        ship = json.loads(Path(CS.SHIPJ).read_text(encoding='utf-8'))
        with tempfile.TemporaryDirectory(prefix='tangent-nan-') as folder:
            code = CS.build(ship, folder)
            path = Path(folder, code + '.glb')
            g, blob = CE.read_glb(str(path))
            blob = bytearray(blob)

            def store(rows):
                rows = np.asarray(rows, np.float32)
                g['bufferViews'].append(dict(buffer=0, byteOffset=len(blob), byteLength=rows.nbytes))
                g['accessors'].append(dict(bufferView=len(g['bufferViews']) - 1, componentType=5126, count=len(rows),
                                           type=f'VEC{rows.shape[1]}', min=rows.min(0).tolist(), max=rows.max(0).tolist()))
                blob.extend(rows.tobytes())
                return len(g['accessors']) - 1

            for pr in (pr for mesh in g['meshes'] for pr in mesh['primitives']):
                pos = CE.accessor(g, blob, pr['attributes']['POSITION'])[CE.accessor(g, blob, pr['indices']).ravel()]
                pos = np.concatenate((pos, pos[-3:]))      # a spare face on top of the last one, to spoil without opening a hole
                a, b, c = pos[::3], pos[1::3], pos[2::3]
                unit = lambda v: v / np.linalg.norm(v, axis=1)[:, None]
                normal = np.repeat(unit(np.cross(b - a, c - a)), 3, axis=0)
                tangent = np.column_stack((np.repeat(unit(b - a), 3, axis=0), np.ones(len(pos))))
                if spoil and g['materials'][pr['material']]['name'] == code + surface: spoil(pos, normal, tangent)
                pr['attributes'] = dict(POSITION=store(pos), NORMAL=store(normal))
                if tangents: pr['attributes']['TANGENT'] = store(tangent)
                del pr['indices']
            g['buffers'][0]['byteLength'] = len(blob)
            js = json.dumps(g).encode()
            js += b' ' * (-len(js) % 4)
            path.write_bytes(struct.pack('<4sII', b'glTF', 2, 28 + len(js) + len(blob)) + struct.pack('<I4s', len(js), b'JSON') + js
                             + struct.pack('<I4s', len(blob), b'BIN\0') + bytes(blob))
            argv, out = sys.argv, io.StringIO()
            sys.argv = ['check_export.py', CS.SHIPJ, folder, 'unbaked=1']
            try:
                with contextlib.redirect_stdout(out), self.assertRaises(SystemExit) as ended:
                    CE.main()
            finally:
                sys.argv = argv
        lines = out.getvalue().splitlines()
        return ended.exception.code, [line for line in lines if 'PROBLEM' in line], [line for line in lines if 'issue 4908' in line]

    @staticmethod
    def collapse(pos, normal, tangent):
        pos[-1] = pos[-2]

    @staticmethod
    def line_up(pos, normal, tangent):
        tangent[-1, :3] = normal[-1]

    def test_a_clean_export_passes_without_a_word(self):
        for tangents in (True, False):
            with self.subTest(tangents=tangents):
                self.assertEqual(self.run_check(tangents=tangents), (0, [], []))

    def test_each_outward_surface_is_refused_for_its_own_fault(self):
        for surface in ('_hull', '_parts'):
            for spoil, words in ((self.collapse, 'faces have no area'), (self.line_up, 'vertices have no tangent frame')):
                with self.subTest(surface=surface, words=words):
                    code, probs, lines = self.run_check(spoil, surface)
                    self.assertEqual((code, len(probs)), (1, len(lines)))
                    self.assertTrue(probs and all(surface + ': ' in line and words in line for line in probs), probs)

    def test_rooms_are_not_outward(self):
        for spoil in (self.collapse, self.line_up):
            self.assertEqual(self.run_check(spoil, '_inside_0'), (0, [], []))

    def test_an_export_without_tangents_is_warned(self):
        code, probs, lines = self.run_check(self.collapse, tangents=False)
        self.assertEqual((code, probs, len(lines)), (0, [], 1))
        self.assertIn('WARNING: ', lines[0])


if __name__ == '__main__':
    unittest.main(verbosity=2, warnings='ignore')      # the check leaves its small files for Python to close
