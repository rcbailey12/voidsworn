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
        self.xunits, self.masses, self.seats, self.extra_seats = {}, [], {}, {}

    def obj(self, name, mesh, grp='hull', role=None, **props):
        me = bpy.data.meshes.new(name); me.from_pydata(mesh[0], [], mesh[1]); me.update()
        ob = bpy.data.objects.new(name, me); self.coll.objects.link(ob)
        ob['grp'] = grp; ob['role'] = role or ('hull' if grp == 'hull' else 'mount')
        for k, v in props.items():
            ob[k] = v
        return ob

    def batched(self, name, pieces, grp='hull', units=None, paints=None, **kw):
        """several kit pieces merged into one object, the way K.emit and K.grown_hull batch them, with each face's piece kept"""
        V, F, ids = [], [], []
        for i, (_, m) in enumerate(pieces):
            o = len(V); V += list(m[0]); F += [tuple(j + o for j in q) for q in m[1]]; ids += [i] * len(m[1])
        ob = self.obj(name, (V, F), grp=grp, **kw)
        self.xunits[name] = (ids, [n for n, _ in pieces], units or [''] * len(pieces), paints or [None] * len(pieces))
        return ob

    def hull(self):
        return self.obj('test_hull', box((-5, -1, -1), (5, 1, 1)))


def counts(K):
    """the check counts, plus the tie receipts as TIES: [(laid, host, host object, host island)]"""
    out = tempfile.mkdtemp()
    res = clash.run(K, out, 'selftest', 10.0, verbose=False)
    return dict(res['counts'], TIES=sorted((t['laid'], t['host'], t['host_object'], t['host_island']) for t in res['ties']),
                FAILS=sorted('%s | %s' % (c['part'], c['other']) for c in res['clashes'] if c['check'] == 'CROSS'))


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
    K.obj('test_blade_a_layer', box((-0.8, -0.3, 1.05), (0.8, 0.3, 1.15)))


@case('a layer that does not name its blade is its own unit', dict(CROSS=1))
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


# Astra round 2 on 6d81e6f2: the kind names are read by word, and kit pieces keep their unit through batching.
@case('crossing shingles fail (plural and singular names)', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('test_roof_shingles_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_roof_shingle_b', box((0, -0.2, 0.95), (2, 0.2, 1.2)))


@case('welds of two blades are off, even crossing', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('blade_a_welds', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('blade_b_welds', box((0, -0.2, 0.95), (2, 0.2, 1.2)))


@case('two blades batched in one hull object crossing fail', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('test_blade_row', join(box((-1, -0.5, 1.0), (1, 0.5, 1.1)), box((0, -0.2, 0.95), (2, 0.2, 1.2))))


@case('two lappets of one part batched by material crossing fail (C10 maw)', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('M1_mount_flesh', box((-1, -0.6, 1.0), (1, 0.6, 1.5)), grp='M1')
    K.batched('M1_body_flesh', [('lip_lappet0', box((-0.5, -0.5, 1.5), (0.5, 0.5, 1.6))),
                                ('lip_lappet2', box((0, -0.2, 1.45), (0.8, 0.2, 1.7)))], grp='M1', role='body')


@case('a blade and its own step batched in one part pass', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('B1_mount_bone', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='B1')
    K.batched('B1_body_bone', [('blade3', box((-0.5, -0.5, 1.2), (0.5, 0.5, 1.3))),
                               ('blade3_step', box((0, -0.2, 1.25), (0.8, 0.2, 1.4)))], grp='B1', role='body')


@case('a grown row: each item is one unit, its own pieces may cross, neighbours may not', dict(CROSS=1))
def _(K):
    K.hull()
    K.batched('test_spines_bone', [('blade', box((-1, -0.5, 1.0), (-0.2, 0.5, 1.1))), ('collar', box((-0.8, -0.2, 0.95), (-0.4, 0.2, 1.2))),
                                   ('blade', box((0, -0.5, 1.0), (0.8, 0.5, 1.1))), ('blade', box((0.5, -0.2, 0.95), (1.2, 0.2, 1.2)))],
              units=['row#0', 'row#0', 'row#1', 'row#2'])



@case('a part mount seated into a hull blade passes (the seat is MOUNT and CLASH business)', dict(CROSS=0))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0, -0.2, 1.05), (0.4, 0.2, 1.2)))], grp='G1')
    K.seats['G1'] = (0.2, 0, 1.1)


@case('a part mount cutting through a hull blade that is not its seat fails (sol round 3)', dict(CROSS=1))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2)))], grp='G1')
    K.seats['G1'] = (0.8, 0, 1.1)


@case('a kit piece named like a paint (shade2, painted mauve) is still a shade (sol round 3)', dict(CROSS=1))
def _(K):
    bpy.data.materials.get('shade2') or bpy.data.materials.new('shade2')
    K.hull()
    K.obj('N1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='N1')
    K.batched('N1_body_mauve', [('shade1', box((-0.5, -0.5, 1.2), (0.5, 0.5, 1.3))), ('shade2', box((0, -0.2, 1.25), (0.8, 0.2, 1.4)))],
              grp='N1', role='body', paints=['mauve', 'mauve'])


@case('two slabs merged into one kit piece before batching still fail when they cross (sol round 3)', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('housing_plate_violet', join(box((-0.5, -0.5, 1.2), (0.5, 0.5, 1.3)), box((0, -0.2, 1.25), (0.8, 0.2, 1.4))))],
              grp='P1', role='body', paints=['violet'])


@case('slabs merged into one piece and laid on their sleeve pass where they only meet the sleeve', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', box((-0.9, -0.5, 1.2), (0.9, 0.5, 1.3))),
                                 ('layer0_plate_violet', join(box((-0.8, -0.4, 1.28), (-0.1, 0.4, 1.35)), box((0.1, -0.4, 1.28), (0.8, 0.4, 1.35))))],
              grp='P1', role='body', paints=['violet', 'violet'])



@case('two kinds sharing a number in one part are two units (Artoo: blade3 and fin3)', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('B1_mount_bone', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='B1')
    K.batched('B1_body_bone', [('blade3', box((-0.5, -0.5, 1.2), (0.5, 0.5, 1.3))),
                               ('fin3', box((0, -0.2, 1.25), (0.8, 0.2, 1.4)))], grp='B1', role='body')



@case('a layer tied to its blade by hand (K.tie) is one unit', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('test_blade_crest', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_layer_crest', box((-0.8, -0.3, 1.05), (0.8, 0.3, 1.15)), xtie='test_blade_crest')



@case('a step laid on a layer laid on a plate may reach the plate (E14)', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('test_plate_00', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_plate_00_layer1', box((-0.8, -0.4, 1.1), (0.8, 0.4, 1.2)))
    K.obj('test_plate_00_layer2', box((-0.5, -0.3, 1.05), (0.5, 0.3, 1.3)), xtie='test_plate_00_layer1')



@case('a mount seated on one slab of a merged hull object cutting a second slab of it fails (Artoo on 1b6f49cd)', dict(CROSS=1))
def _(K):
    K.hull(); K.obj('test_blade_row', join(box((-1, -0.5, 1.0), (1, 0.5, 1.1)), box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1))))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2)))], grp='G1')
    K.seats['G1'] = (0.8, 0, 1.1)



@case('a mount seated on one slab cutting a close neighbour slab of the same object fails (sol on ec469165)', dict(CROSS=1))
def _(K):
    K.hull(); K.obj('test_blade_row', join(box((-1, -0.5, 1.0), (0.80, 0.5, 1.1)), box((0.82, -0.5, 1.0), (2.5, 0.5, 1.1))))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2)))], grp='G1')
    K.seats['G1'] = (0.79, 0, 1.1)


@case('a step laid on one slab of a split sleeve and running into the other slab fails (sol on ec469165)', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', join(box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)), box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3)))),
                                 ('layer0_step', box((-0.6, -0.2, 1.25), (0.5, 0.2, 1.4)))],
              grp='P1', role='body', paints=['violet', 'violet'])


@case('a host named with its paint (layer0_violet) still carries the plates laid on it (sol on ec469165)', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0_violet', box((-0.9, -0.5, 1.2), (0.9, 0.5, 1.3))),
                                 ('layer0_plate_violet', join(box((-0.8, -0.4, 1.28), (-0.1, 0.4, 1.35)), box((0.1, -0.4, 1.28), (0.8, 0.4, 1.35))))],
              grp='P1', role='body', paints=['violet', 'violet'])



@case('a through-mount with its second seat named by hand (K.seat) passes there and only there', dict(CROSS=1))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.obj('test_blade_c', box((3.0, -0.5, 1.0), (4.0, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (3.5, 0.2, 1.2)))], grp='G1')
    K.seats['G1'] = (0.8, 0, 1.1); K.extra_seats['G1'] = [('test_blade_b', 'runs through it', ['plate'])]



# sol on 4305dc86: ties and seats are island records resolved once; these four cases pin the rules.
@case('an exact hand tie to layer0_violet does not let the step cut layer0_iron', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0_violet', box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)))], grp='P1', role='body', paints=['violet'])
    K.batched('P1_body_iron', [('layer0_iron', box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3))),
                               ('step', box((-0.6, -0.2, 1.25), (0.5, 0.2, 1.4)))],
              grp='P1', role='body', paints=['iron', 'iron'], units=['', '@layer0_violet'])


@case('an exact hand tie finds its host in another paint batch of the part', dict(CROSS=0))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0_violet', box((-0.9, -0.5, 1.2), (0.9, 0.5, 1.3)))], grp='P1', role='body', paints=['violet'])
    K.batched('P1_body_iron', [('step', box((-0.6, -0.2, 1.25), (0.5, 0.2, 1.4)))],
              grp='P1', role='body', paints=['iron'], units=['@layer0_violet'])


@case('two islands of one step may not take two slabs of its host', dict(CROSS=1))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', join(box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)), box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3)))),
                                 ('layer0_step', join(box((-0.6, -0.2, 1.25), (-0.3, 0.2, 1.4)), box((0.3, -0.2, 1.25), (0.6, 0.2, 1.4))))],
              grp='P1', role='body', paints=['violet', 'violet'])


@case('a named through-seat covers only the mount pieces it names', dict(CROSS=1))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2))), ('plate2', box((1.9, -0.3, 1.05), (2.2, 0.3, 1.2)))], grp='G1')
    K.seats['G1'] = (0.8, 0, 1.1); K.extra_seats['G1'] = [('test_blade_b', 'runs through it', ['plate'])]



# Artoo on c7e452db: the receipt names the host island, and a hand tie must name exactly one piece.
def split_sleeve(K, step):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', join(box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)), box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3)))),
                                 ('layer0_step', step)], grp='P1', role='body', paints=['violet', 'violet'])


@case('a step on the first slab of a split sleeve: receipt names island 0', dict(CROSS=0, TIES=[('layer0_step', 'layer0', 'P1_body_violet', 0)]))
def _(K):
    split_sleeve(K, box((-0.6, -0.2, 1.25), (-0.3, 0.2, 1.4)))


@case('a step on the second slab of a split sleeve: receipt names island 1', dict(CROSS=0, TIES=[('layer0_step', 'layer0', 'P1_body_violet', 1)]))
def _(K):
    split_sleeve(K, box((0.3, -0.2, 1.25), (0.6, 0.2, 1.4)))


@case('a hand tie that names two pieces of the part is an error, not a guess', dict(CROSS=1, TIES=[]))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)))], grp='P1', role='body', paints=['violet'])
    K.batched('P1_body_iron', [('layer0', box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3))),
                               ('cap', box((-2.0, -0.2, 2.0), (-1.8, 0.2, 2.2)))], grp='P1', role='body', paints=['iron', 'iron'], units=['', '@layer0'])



# sol run 6 on c7e452db: cycles, repeated seat names, faceless hosts and manual groups; each asserts what fails.
@case('a tie cycle (the sleeve tied back to its step) is rejected and the cuts show', dict(TIES=[], FAILS=[
        'P1_body_violet (P1_body_violet/0:layer0[violet]#1) | P1_body_violet (P1_body_violet/1:layer0_step[violet])',
        'P1_body_violet (P1_body_violet/1:layer0_step[violet]) | P1_body_violet (P1_body_violet/0:layer0[violet]#0)',
        'P1_body_violet/0:layer0[violet] | tie layer0_step', 'P1_body_violet/1:layer0_step[violet] | tie layer0']))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', join(box((-0.9, -0.5, 1.2), (-0.05, 0.5, 1.3)), box((0.05, -0.5, 1.2), (0.9, 0.5, 1.3)))),
                                 ('layer0_step', box((-0.6, -0.2, 1.25), (0.5, 0.2, 1.4)))],
              grp='P1', role='body', paints=['violet', 'violet'], units=['@layer0_step', '@layer0'])


@case('a K.seat naming a piece name two paint batches share is rejected; both plates cut', dict(FAILS=[
        'G1 | seat plate on test_blade_b', 'G1_mount_iron (G1_mount_iron/0:plate[iron]) | test_blade_b (test_blade_b)',
        'test_blade_b (test_blade_b) | G1_mount_violet (G1_mount_violet/0:plate[violet])']))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2)))], grp='G1', paints=['iron'])
    K.batched('G1_mount_violet', [('plate', box((1.9, -0.3, 1.05), (2.2, 0.3, 1.2)))], grp='G1', paints=['violet'])
    K.seats['G1'] = (0.8, 0, 1.1); K.extra_seats['G1'] = [('test_blade_b', 'runs through it', ['plate'])]


@case('a hand tie to a piece with no faces is reported, not a crash', dict(TIES=[], FAILS=['P1_body_violet/1:layer0_step[violet] | tie layer0']))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_violet', [('layer0', ([], [])), ('layer0_step', box((-0.6, -0.2, 1.25), (0.5, 0.2, 1.4)))],
              grp='P1', role='body', paints=['violet', 'violet'], units=['', '@layer0'])


@case('a hand tie to a feather of a K.no_cross group finds it (E11 pattern)', dict(CROSS=0, TIES=[('test_step_a', 'E11_feather_0_0', 'E11_feather_0_0', 0)]))
def _(K):
    K.hull()
    K.obj('E11_feather_0_0', box((-1, -0.5, 1.0), (1, 0.5, 1.1)), nocross='feathers', nocross_unit='0')
    K.obj('E11_feather_0_1', box((1.2, -0.5, 1.0), (2, 0.5, 1.1)), nocross='feathers', nocross_unit='1')
    K.obj('test_step_a', box((-0.5, -0.2, 1.05), (0.5, 0.2, 1.2)), xtie='E11_feather_0_0')


# sol run 7 on 1d7f0a11: fail closed. Inferred ties never cross a K.no_cross unit; every declaration is checked against the
# full piece list, faceless pieces included; one id (object, piece, paint) everywhere.
@case('a feather and its step in two K.no_cross units crossing fail: an inferred tie never crosses a unit (sol run 7)', dict(CROSS=1, TIES=[]))
def _(K):
    K.hull()
    K.obj('E11_feather0', box((-1, -0.5, 1.0), (1, 0.5, 1.1)), nocross='feathers', nocross_unit='0')
    K.obj('E11_feather0_step', box((0, -0.2, 0.95), (2, 0.2, 1.2)), nocross='feathers', nocross_unit='1')


@case('a K.seat piece name with a faceless twin in another paint batch is an error, and the cut shows (sol run 7)', dict(FAILS=[
        'G1 | seat plate on test_blade_b', 'G1_mount_iron (G1_mount_iron/0:plate[iron]) | test_blade_b (test_blade_b)']))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.batched('G1_mount_iron', [('plate', box((0.6, -0.2, 1.05), (1.8, 0.2, 1.2)))], grp='G1', paints=['iron'])
    K.batched('G1_mount_violet', [('plate', ([], []))], grp='G1', paints=['violet'])
    K.seats['G1'] = (0.8, 0, 1.1); K.extra_seats['G1'] = [('test_blade_b', 'runs through it', ['plate'])]


@case('a faceless object with a hand tie and a tied kit piece alone in an empty batch are both errors (sol run 7)', dict(TIES=[], FAILS=[
        'P1_body_violet/0:layer0_step[violet] | tie layer0', 'test_step_a | tie test_blade_a']))
def _(K):
    K.hull(); K.obj('test_blade_a', box((-1, -0.5, 1.0), (1, 0.5, 1.1)))
    K.obj('test_step_a', ([], []), xtie='test_blade_a')
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_iron', [('layer0', box((-0.9, -0.5, 1.2), (0.9, 0.5, 1.3)))], grp='P1', role='body', paints=['iron'])
    K.batched('P1_body_violet', [('layer0_step', ([], []))], grp='P1', role='body', paints=['violet'], units=['@layer0'])


@case('an object and a kit piece of one name keep two ids; two ambiguous ties in two batches are two rows (sol run 7)', dict(TIES=[], FAILS=[
        'P1_body_iron/0:cap[iron] | tie plate', 'P1_body_violet/0:cap[violet] | tie plate', 'cap | tie plate']))
def _(K):
    K.hull()
    K.batched('P1_mount_iron', [('plate', box((-1, -0.6, 1.0), (0, 0.6, 1.2)))], grp='P1', paints=['iron'])
    K.batched('P1_mount_violet', [('plate', box((0, -0.6, 1.0), (1, 0.6, 1.2)))], grp='P1', paints=['violet'])
    K.batched('P1_body_iron', [('cap', box((-3, -0.2, 2.0), (-2.5, 0.2, 2.2)))], grp='P1', role='body', paints=['iron'], units=['@plate'])
    K.batched('P1_body_violet', [('cap', box((2.5, -0.2, 2.0), (3, 0.2, 2.2)))], grp='P1', role='body', paints=['violet'], units=['@plate'])
    K.obj('cap', box((-0.2, -0.2, 3.0), (0.2, 0.2, 3.2)), grp='P1', role='body', xtie='plate')


# sol run 8 on 83ef27f6
@case('a hand tie to plate with plates in two paints is an error even when one of them is the laid piece (sol run 8)', dict(TIES=[], FAILS=[
        'P1_body_iron (P1_body_iron/0:plate[iron]) | P1_body_violet (P1_body_violet/0:plate[violet])',
        'P1_body_iron/0:plate[iron] | tie plate']))
def _(K):
    K.hull()
    K.obj('P1_mount_iron', box((-1, -0.6, 1.0), (1, 0.6, 1.2)), grp='P1')
    K.batched('P1_body_iron', [('plate', box((-0.9, -0.5, 1.2), (0.3, 0.5, 1.3)))], grp='P1', role='body', paints=['iron'], units=['@plate'])
    K.batched('P1_body_violet', [('plate', box((0, -0.2, 1.15), (0.9, 0.2, 1.4)))], grp='P1', role='body', paints=['violet'])


@case('a K.seat for a part that is not placed is an error (sol run 8)', dict(FAILS=['A2 | seat on test_blade_b']))
def _(K):
    K.hull(); K.obj('test_blade_b', box((1.5, -0.5, 1.0), (2.5, 0.5, 1.1)))
    K.extra_seats['A2'] = [('test_blade_b', 'runs through it', ['plate'])]


@case('a K.no_cross member with no faces is an error (sol run 8)', dict(FAILS=['E11_feather_0_1 | no_cross feathers']))
def _(K):
    K.hull()
    K.obj('E11_feather_0_0', box((-1, -0.5, 1.0), (1, 0.5, 1.1)), nocross='feathers', nocross_unit='0')
    K.obj('E11_feather_0_1', ([], []), nocross='feathers', nocross_unit='1')


# sol run 9 on 0ca7e147
@case('a meshed K.cross_ok member of a K.no_cross group is not an error; a faceless one is (sol run 9)', dict(CROSS=1, FAILS=[
        'E11_feather_0_2 | no_cross feathers']))
def _(K):
    K.hull()
    K.obj('E11_feather_0_0', box((-1, -0.5, 1.0), (1, 0.5, 1.1)), nocross='feathers', nocross_unit='0')
    K.obj('E11_feather_0_1', box((0, -0.2, 0.95), (2, 0.2, 1.2)), nocross='feathers', nocross_unit='1', cross_ok='inlay by design')
    K.obj('E11_feather_0_2', ([], []), nocross='feathers', nocross_unit='2')


bad = 0
for name, fn, want in CASES:
    K = FakeK(); fn(K)
    got = counts(K)
    miss = {k: (got.get(k), v) for k, v in want.items() if got.get(k) != v}
    print('%s  %s%s' % ('PASS' if not miss else 'FAIL', name, '' if not miss else '  (got, want): %s' % miss))
    bad += bool(miss)
print('%d of %d cases pass' % (len(CASES) - bad, len(CASES)))
sys.exit(1 if bad else 0)
