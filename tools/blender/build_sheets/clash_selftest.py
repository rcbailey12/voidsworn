"""CPU proof for the fit check's contact tests (issue 2460 round 3: Artoo and Astra asked for negative fixtures).
Run with Blender (or the bpy module):

  blender -b --python-exit-code 1 -P clash_selftest.py

Each case builds a tiny scene and checks the counts clash.run gives for DRESS, STRUT and CROSS. Exit code 1 on any miss.
"""
import os
import sys
import tempfile

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import clash  # noqa: E402


def box(lo, hi):
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    V = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return V, F


def join(*meshes):
    V, F = [], []
    for v, f in meshes:
        o = len(V); V += list(v); F += [tuple(i + o for i in q) for q in f]
    return V, F


class FakeK:
    def __init__(self):
        for o in list(bpy.data.objects):
            bpy.data.objects.remove(o)
        self.coll = bpy.data.collections.new('selftest')
        bpy.context.scene.collection.children.link(self.coll)
        self.features, self.fitdata, self.fixes, self.allow = [], [], [], []

    def obj(self, name, mesh, grp='hull', role=None, **props):
        me = bpy.data.meshes.new(name); me.from_pydata(mesh[0], [], mesh[1]); me.update()
        ob = bpy.data.objects.new(name, me); self.coll.objects.link(ob)
        ob['grp'] = grp; ob['role'] = role or ('hull' if grp == 'hull' else 'mount')
        for k, v in props.items():
            ob[k] = v
        return ob

    def hull(self):
        return self.obj('test_hull', box((-5, -1, -1), (5, 1, 1)))


def counts(K):
    out = tempfile.mkdtemp()
    return clash.run(K, out, 'selftest', 10.0, verbose=False)['counts']


CASES = []


def case(name, want):
    def deco(fn):
        CASES.append((name, fn, want))
        return fn
    return deco


@case('plate seated on the hull passes', dict(DRESS=0))
def _(K):
    K.hull(); K.obj('test_deck_plates_iron', box((-1, -0.5, 1.0), (1, 0.5, 1.05)))


@case('merged plates object: one slab seated, one 0.3 off (Astra 1)', dict(DRESS=1))
def _(K):
    K.hull(); K.obj('test_deck_plates_iron', join(box((-1, -0.5, 1.0), (1, 0.5, 1.05)), box((2, -0.5, 1.3), (3, 0.5, 1.35))))


@case('loose piece in the open corner of an L bracket of its own part (Artoo)', dict(DRESS=1))
def _(K):
    K.hull()
    K.obj('B1_mount_iron', join(box((0, -0.1, 1.0), (1.0, 0.1, 1.1)), box((0, -0.1, 1.0), (0.1, 0.1, 2.0))), grp='B1')
    K.obj('B1_body_lamp', box((0.6, -0.05, 1.6), (0.7, 0.05, 1.7)), grp='B1', role='body')


@case('gland sealed in a closed housing of its own part passes', dict(DRESS=0))
def _(K):
    K.hull()
    K.obj('G1_mount_flesh', box((0, -0.5, 1.0), (1.0, 0.5, 2.0)), grp='G1')
    K.obj('G1_mount_bile', box((0.4, -0.1, 1.4), (0.6, 0.1, 1.6)), grp='G1')


@case('strut with both ends in the hull passes', dict(STRUT=0))
def _(K):
    K.hull(); K.obj('S1_body_iron', box((-2, -0.05, 0.9), (2, 0.05, 1.0)), grp='S1')
    K.features.append(dict(id='S1', kind='strut', pos=(-2, 0, 0.95), end=(2, 0, 0.95)))


@case('strut with a free end fails', dict(STRUT=1))
def _(K):
    K.hull(); K.obj('S1_body_iron', box((-2, -0.05, 0.95), (2, 0.05, 1.05)), grp='S1')
    K.obj('S1_body_iron2', box((1.95, -0.05, 1.0), (2.05, 0.05, 3.0)), grp='S1')
    K.features.append(dict(id='S1', kind='strut', pos=(-2, 0, 1.0), end=(2, 0, 3.0)))


@case('a loose plate hung on the free end does not carry it (Astra 2)', dict(STRUT=1))
def _(K):
    K.hull(); K.obj('S1_body_iron', box((1.95, -0.05, 1.0), (2.05, 0.05, 3.0)), grp='S1')
    K.obj('test_loose_plates_iron', box((1.5, -0.5, 3.0), (2.5, 0.5, 3.05)))
    K.features.append(dict(id='S1', kind='strut', pos=(2, 0, 1.0), end=(2, 0, 3.0)))


@case('a ring carried only by two struts passes (E12\'s arc)', dict(STRUT=0, DRESS=0))
def _(K):
    K.hull(); K.obj('test_arc', box((-2, -0.5, 2.9), (2, 0.5, 3.1)))
    for i, x in enumerate((-1.5, 1.5)):
        K.obj('S%d_body_iron' % i, box((x - 0.05, -0.05, 0.9), (x + 0.05, 0.05, 3.0)), grp='S%d' % i)
        K.features.append(dict(id='S%d' % i, kind='strut', pos=(x, 0, 0.95), end=(x, 0, 3.0)))


@case('two blades passing through each other fail CROSS', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((0, -0.2, 0.95), (2, 0.2, 1.2)))


@case('a blade and its own layer are one unit', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_layer_a', box((-0.8, -0.3, 1.05), (0.8, 0.3, 1.15)))


@case('hull plating layers crossing are counted, not failed', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('test_deck_plates_iron', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_deck_plates_soot', box((0, -0.2, 0.95), (2, 0.2, 1.2)))


@case('rivets through a blade are off', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_a_rivets', box((0, -0.05, 0.95), (0.1, 0.05, 1.15)))


bad = 0
for name, fn, want in CASES:
    K = FakeK(); fn(K)
    got = counts(K)
    miss = {k: (got.get(k), v) for k, v in want.items() if got.get(k) != v}
    print('%s  %s%s' % ('PASS' if not miss else 'FAIL', name, '' if not miss else '  (got, want): %s' % miss))
    bad += bool(miss)
print('%d of %d cases pass' % (len(CASES) - bad, len(CASES)))
sys.exit(1 if bad else 0)
