"""Issue 3752: prove check_export.open_bore can fail. Plain Python with numpy, no Blender, no ship folder.

A made-up torpedo bore along +X (exit plane at the origin: a rolled lip, a straight bore and a closed back) must pass, and each
broken copy must fail for its own reason:
  open        the bore as built                                              must PASS
  plugged     a disc across the bore half way down the seated round          must FAIL (the drawn torpedo meets faces)
  covered     one triangle with its three corners on the lip, across the     must FAIL (faces, not vertices: no vertex lies
              mouth                                                                 inside the opening)
  blocked     a disc across the launch path in front of the bore             must FAIL (the drawn torpedo meets faces)
  too_small   the recorded radius halved                                     must FAIL (the mouth wall is not at R to 1.25 R)
  too_big     the recorded radius doubled                                    must FAIL (a face inside the recorded radius)
  in_front    the point moved 2 R out in front of the mouth                  must FAIL (the lip does not reach the exit plane)
  no_back     the closed back taken off                                      must FAIL (no throat upstream)
  long_face   a round whose long tapered face runs between two vertex rings,  must FAIL (the envelope holds faces, not vertices)
              built through body_envelope, against a hoop at radius 0.002
It also loads the real Chorus torpedo body (godot/fx/munition_bodies/chorus_torp.glb) at Destroyer scale and checks that only a
fixed forward torpedo can use the bore branch.
Run:  python tools/recipe/open_bore_selftest.py
"""
import os
import sys
import unittest

try:
    import numpy as np
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import check_export as C
except ImportError as e:     # CI installs numpy and Pillow (tools/ci/requirements.txt); a bare Python skips, as destruct_v2_selftest.py
    print('SKIP open_bore_selftest: %s' % e)
    sys.exit(0)

R = 0.01                 # the recorded bore radius (ship frame)
WALL = 1.12 * R          # the bore's inner wall
LIP = 1.45 * R           # the rolled lip's crest on the exit plane
TOL = 0.012
N = 48


def ring(a, r):
    t = np.linspace(0, 2 * np.pi, N, endpoint=False)
    return np.stack([np.full(N, a), r * np.cos(t), r * np.sin(t)], axis=1)


def band(p, q):
    """triangles joining two rings of N points"""
    out = []
    for i in range(N):
        j = (i + 1) % N
        out += [(p[i], p[j], q[j]), (p[i], q[j], q[i])]
    return out


def disc(a, r):
    c = np.array([a, 0., 0.]); e = ring(a, r)
    return [(c, e[i], e[(i + 1) % N]) for i in range(N)]


def bore(back=True):
    """the lip rolls from the outer skin over the crest at the exit plane into the bore wall, which runs back 6 R to a closed back"""
    profile = [(-.6 * R, 1.9 * R), (-.1 * R, 1.7 * R), (0., LIP), (-.15 * R, 1.25 * R), (-.6 * R, WALL), (-6 * R, WALL)]
    tris = []
    for (a0, r0), (a1, r1) in zip(profile, profile[1:]):
        tris += band(ring(a0, r0), ring(a1, r1))
    if back:
        tris += disc(-6 * R, WALL)
    return np.array(tris, float)


BODY = dict(x0=-2.5 * R, step=.1 * R, env=np.full(50, .95 * R), slide=20 * R, radius=.95 * R, glb='made-up round')


def run(T, p=(0., 0., 0.), r=R):
    return C.open_bore(np.array(p, float), (1., 0., 0.), r, T, TOL, BODY, 30 * R)


class OpenBore(unittest.TestCase):
    def check(self, res, ok, reason=''):
        print('%s %s' % ('PASS' if res['ok'] == ok and reason in res['why'] else 'FAIL', res['why'] or 'open bore'))
        self.assertEqual(res['ok'], ok, res)
        self.assertIn(reason, res['why'])

    def test_open(self):
        res = run(bore())
        self.check(res, True)
        self.assertEqual(res['mouth_sectors'], 12)
        self.assertEqual(res['lip_sectors'], 12)

    def test_plugged(self):
        self.check(run(np.concatenate([bore(), disc(-1.2 * R, .6 * R)])), False, 'drawn torpedo')

    def test_covered(self):
        e = ring(0., LIP)
        lid = np.array([[e[0], e[N // 3], e[2 * N // 3]]])
        res = run(np.concatenate([bore(), lid]))
        q = lid.reshape(-1, 3)
        self.assertTrue(np.all(np.hypot(q[:, 1], q[:, 2]) > R), 'every corner of the lid sits outside the opening')
        self.check(res, False, 'drawn torpedo')
        self.assertIn('inside the recorded radius', res['why'])

    def test_blocked(self):
        self.check(run(np.concatenate([bore(), disc(8 * R, 1.5 * R)])), False, 'drawn torpedo')

    def test_too_small(self):
        self.check(run(bore(), r=R / 2), False, 'mouth wall')

    def test_too_big(self):
        self.check(run(bore(), r=2 * R), False, 'inside the recorded radius')

    def test_in_front(self):
        self.check(run(bore(), p=(2 * R, 0, 0)), False, 'lip reaches the exit plane')

    def test_no_back(self):
        self.check(run(bore(back=False)), False, 'no throat')

    def test_long_face_body(self):
        # Artoo on PR 3754: a round whose long tapered face runs between two rings of vertices (radius 0.001 at axial -0.05,
        # 0.0095 at +0.01). Built through body_envelope, the envelope must hold the face (0.00383 at -0.03), not only the
        # vertices (0.001), and a ship face at radius 0.002 there, behind the mouth, must fail the launch.
        k = 8; t = np.linspace(0, 2 * np.pi, k, endpoint=False)
        V = np.array([(-.05, .001 * np.cos(a), .001 * np.sin(a)) for a in t] + [(.01, .0095 * np.cos(a), .0095 * np.sin(a)) for a in t] +
                     [(-.05, 0, 0), (.01, 0, 0)])
        F = np.array([f for i in range(k) for f in ((i, (i + 1) % k, k + (i + 1) % k), (i, k + (i + 1) % k, k + i),
                                                     (2 * k, (i + 1) % k, i), (2 * k + 1, k + i, k + (i + 1) % k))])
        env = C.body_envelope(V, F, .001)
        at = int((-.03 - env['x0']) / env['step'])
        print('%s long-face envelope at axial -0.03: %.5f (face 0.00383)' % ('PASS' if env['env'][at] >= .00383 else 'FAIL', env['env'][at]))
        self.assertGreaterEqual(env['env'][at], .00383)
        body = dict(env, slide=20 * R, glb='long-face round')
        hoop = np.array(band(ring(-.0305, .002), ring(-.0295, .002)))
        res = C.open_bore(np.zeros(3), (1., 0., 0.), R, np.concatenate([bore(), hoop]), TOL, body, 30 * R)
        self.check(res, False, 'drawn torpedo')
        self.check(C.open_bore(np.zeros(3), (1., 0., 0.), R, bore(), TOL, body, 30 * R), True)

    def test_chorus_body(self):
        body = C.torpedo_body('chorus', 'Destroyer', 1.0)
        self.assertIsNotNone(body)
        print('PASS chorus_torp.glb at Destroyer scale: radius %.5f, slide %.4f, cap %s' % (body['radius'], body['slide'], body['cap']))
        self.assertGreater(body['radius'], 0)
        self.assertGreater(body['slide'], 0)
        self.assertIsNone(C.torpedo_body('no_such_faction', 'Destroyer', 1.0))

    def test_only_fixed_forward_torpedo(self):
        ex = dict(launch_along_bore=True)
        self.assertTrue(C.bore_launch('hp_w2_torp_F_0', ex, None))
        self.assertFalse(C.bore_launch('hp_w2_torp_F_0', {}, None))
        self.assertFalse(C.bore_launch('hp_w1_bioplasma_F_0', ex, None))
        self.assertFalse(C.bore_launch('hp_w2_torp_T_0', ex, None))
        self.assertFalse(C.bore_launch('hp_w2_torp_F_0', ex, 7))


if __name__ == '__main__':
    unittest.main(verbosity=1)
