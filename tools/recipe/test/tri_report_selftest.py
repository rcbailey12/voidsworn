# Self-test for tools/recipe/tri_report.py (issue 2411): the part kinds, the labels, duplicate faces, slivers and the ray
# visibility on a small fixture, with a plain numpy ray caster in place of Blender's BVH. Python 3, numpy only.
# usage: python3 tools/recipe/test/tri_report_selftest.py   (prints PASS or FAIL lines, exit 1 on any FAIL)
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
import tri_report as TR  # noqa: E402

bad = []


def check(name, ok, detail=''):
    print(('PASS ' if ok else 'FAIL ') + name + (f': {detail}' if detail and not ok else ''))
    if not ok:
        bad.append(name)


# part kinds
check('kind from part_kind', TR.kind_of('E1_body_steel', {'part_kind': 'engine', 'role': 'body'}, 'A19') == 'part:engine')
check('kind of hull plates', TR.kind_of('A19_lowband_plates_iron', {'role': 'hull'}, 'A19') == 'hull:plates')
check('kind of ship-named plates', TR.kind_of('corsair_A19_hull_plates_soot2', {'role': 'hull'}, 'A19') == 'hull:plates')
check('kind of rivets', TR.kind_of('A19_spade_rivets', {'role': 'hull'}, 'A19') == 'hull:rivets')
check('kind of a numbered ribbon', TR.kind_of('stbd_ribbon_9', {'role': 'hull'}, 'GP1') == 'hull:ribbon')
check('kind of a side-lettered silver tube', TR.kind_of('port_ribbon_0_silver_p', {'role': 'hull'}, 'GP1') == 'hull:silver')
check('kind of a pane hull', TR.kind_of('ithar_GP1_stbd_pane_hull', {'role': 'hull'}, 'GP1') == 'hull:pane')
check('kind of an inside room', TR.kind_of('in_v2_deck_upper_frame', {'inside': True, 'role': 'interior', 'dress_of': 'in_deck_upper'}, 'A19')
      == 'inside:deck_upper')

# labels
lab = TR.classify([False] * 5 + [True], [3, 0, 0, 0, 0, 0], [5.0, 5.0, 5.0, 5.0, 0.2, 5.0],
                  [np.inf, 0.001, 0.5, np.inf, 0.0, 0.0], 10.0)
check('labels', list(lab) == ['visible', 'buried', 'wall', 'belly', 'tiny', 'inside'], str(list(lab)))

# duplicate faces: the same face on two objects is marked once; the same face twice in one object, or a face a little off, is not
cent = np.array([[0, 0, 0], [0, 0, 0], [1, 0, 0], [1, 0, 0], [2, 0, 0], [2, 0, 0.1]], float)
nrm = np.array([[0, 0, 1]] * 6, float); area = np.ones(6); obj = np.array([0, 1, 2, 2, 3, 4])
d = TR.duplicates(cent, nrm, area, obj, 10.0)
check('duplicate faces', list(d) == [False, True, False, False, False, False], str(list(d)))

# slivers: only visible faces under a quarter of a ray cell
cellw = 10.0 / TR.CELL_PER_LEN
s = TR.slivers(np.array(['visible', 'visible', 'hidden'], dtype=object), [0.1 * cellw ** 2, 2 * cellw ** 2, 0.01 * cellw ** 2], 10.0)
check('slivers', list(s) == [True, False, False], str(list(s)))


# ray visibility on a fixture: an outer box (10 x 2 x 2) with an inner box hidden inside it and a plate glued on top
def box(c, h):
    c = np.asarray(c, float); h = np.asarray(h, float)
    V = np.array([[x, y, z] for x in (-1, 1) for y in (-1, 1) for z in (-1, 1)], float) * h + c
    F = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    T = [(a, b, cc) for (a, b, cc, dd) in F] + [(a, cc, dd) for (a, b, cc, dd) in F]
    return V, np.array(T, np.int64)


parts = [box((0, 0, 0), (5, 1, 1)), box((0, 0, 0), (2, .5, .5))]
V = np.concatenate([p[0] for p in parts]); T = np.concatenate([parts[0][1], parts[1][1] + 8])
A = V[T[:, 0]]; E1 = V[T[:, 1]] - A; E2 = V[T[:, 2]] - A


def cast(o, d):
    """Moller-Trumbore over every triangle, nearest hit"""
    o = np.asarray(o, float); d = np.asarray(d, float)
    p = np.cross(d, E2); det = np.einsum('ij,ij->i', E1, p); ok = np.abs(det) > 1e-12
    inv = np.where(ok, 1 / np.where(ok, det, 1), 0); s = o - A
    u = np.einsum('ij,ij->i', s, p) * inv; q = np.cross(s, E1); v = (q @ d) * inv; t = np.einsum('ij,ij->i', E2, q) * inv
    hit = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 1e-9)
    if not hit.any():
        return None
    t = np.where(hit, t, np.inf); return int(np.argmin(t))


old = TR.CELL_PER_LEN, dict(TR.AZIMUTHS)
TR.CELL_PER_LEN = 40; TR.AZIMUTHS.update({12.0: 4, 34.0: 4, 60.0: 2, 87.0: 1})
hits, best = TR.cast_all(V, T, 10.0, cast)
TR.CELL_PER_LEN, _ = old[0], TR.AZIMUTHS.update(old[1])
outer, inner = hits[:12], hits[12:]
check('inner box hidden from every battle view', int(inner.sum()) == 0, str(inner.tolist()))
check('outer box top and sides seen', int((outer > 0).sum()) >= 8, str(outer.tolist()))
check('outer box bottom never seen (the camera stays above the board)', int(outer[[4, 10]].sum()) == 0,
      str(outer.tolist()))

hits170 = TR.cast_camera170(V, T, 9.5, cast)
check('camera 170 sees the outer shell, not the interior', int(hits170[:12].sum()) > 0 and int(hits170[12:].sum()) == 0)
check('camera 170 uses physical length', TR.cast_camera170(V, T, 19.0, cast).sum() > 3 * hits170.sum())
cam = TR.camera170_report(['hull:shell'] * 12 + ['inside:deck'] * 12, [False] * 12 + [True] * 12, hits170)
check('camera 170 accounts for protected interiors', cam['kinds']['inside:deck'] == dict(tris=12, visible=0, unseen=12, inside=12))
check('camera 170 counts visible and unseen once', cam['total']['visible'] + cam['total']['unseen'] == cam['total']['tris'] == 24)
check('camera 170 markdown distinguishes hidden from protected', 'protected interior triangles' in TR.camera170_markdown('FX', cam))

# the summary adds up
labels = TR.classify(np.zeros(len(T), bool), hits, best)
kinds = ['hull:shell'] * 12 + ['hull:core'] * 12
rep = TR.summarise('FX', kinds, labels, np.zeros(len(T), bool), np.zeros(len(T), bool),
                   [dict(name='outer', kind='hull:shell', tris=12, buried=0, sliver=0)], hits)
t = rep['total']
check('summary totals add up', t['tris'] == sum(t[k] for k in TR.LABELS) == 24, str(t))
check('summary buried kind', rep['kinds']['hull:core']['buried'] == 12, str(rep['kinds']['hull:core']))
check('markdown renders', '| hull:core |' in TR.markdown(rep))

# issue 2425 (Artoo on PR 2424): the diet deletes a face only when ONE solid holds every test point in front of it
sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'blender', 'kits', 'shared')))
import diet as DIET  # noqa: E402

six = lambda d: [dict(d) for _ in range(6)]  # noqa: E731
check('diet: one solid along all six axes covers', DIET.covering(six({3: 1})) == {3})
check('diet: an even count does not cover', DIET.covering(six({3: 2})) == set())
check('diet: a lost ray does not cover', DIET.covering(six({3: 1})[:5] + [None]) == set())
check('diet: the same solid under every point buries the face', bool(DIET.common_cover([{3}, {3, 4}, {3}, {3}, {3}])))
# split cover: plate 3 holds the centre and two corners, plate 4 the other two; no one plate holds the face
check('diet: split cover keeps the face', DIET.common_cover([{3}, {3}, {3}, {4}, {4}]) == set())
check('diet: split cover through covering() keeps the face',
      DIET.common_cover([DIET.covering(six({3: 1, 4: 2})), DIET.covering(six({4: 1}))]) == set())

print('tri_report selftest: ' + ('PASS' if not bad else 'FAIL ' + ', '.join(bad)))
sys.exit(1 if bad else 0)
