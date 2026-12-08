"""Controls for plate_ends.py (issue 3155). Run with Blender -b -P and --python-exit-code 1, or the pip bpy module.

A flat hull mass 1.0 long carries two plates along it. Flush: the plates butt together (a seam) and run to the mass ends,
so nothing is short. Short: the same plates stop 0.012 apart, leaving a strip of bare hull between two plate ends, which
the check must find as one cluster near x 0. Far: the plates stop 0.08 apart (wider than GAP): that is a deliberate bare
band, not a run that stopped short, so it stays clean.
Standoff: the short strip again, with a separate piece standing clear above it (past REACH): the strip is still bare in the
picture, so it must still be found (a ray that passes into and out of a standing-off piece is not cover). Buried: the short
strip sits inside another solid mass, so no one can see it and it stays clean (issue 3155 run 3).
"""
import sys
from pathlib import Path

import bpy

sys.path.insert(0, str(Path(__file__).resolve().parent))
import plate_ends as PE


def box(name, lo, hi, mass=False):
    V = [(x, y, z) for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])]
    F = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    me = bpy.data.meshes.new(name)
    me.from_pydata(V, [], F)
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    if mass:
        ob['mass'] = 1
    return ob


def scene(gap, extra=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    objs = [box('hull', (-.5, -.1, -.05), (.5, .1, 0.), mass=True)]
    h = gap / 2
    objs.append(box('plate_fore', (h, -.1, 0.), (.5, .1, .004)))
    objs.append(box('plate_aft', (-.5, -.1, 0.), (-h, .1, .004)))
    if extra == 'standoff':
        objs.append(box('standoff', (-.03, -.1, .02), (.03, .1, .03)))
    elif extra == 'buried':
        objs.append(box('buried', (-.03, -.1, -.01), (.03, .1, .02)))
    return objs


fails = []
for name, gap, want, extra in (('flush', 0., False, None), ('short', .012, True, None), ('far', .08, False, None),
                               ('standoff', .012, True, 'standoff'), ('buried', .012, False, 'buried')):
    r = PE.check(scene(gap, extra), length=1.)
    got = r['short_area'] > 0
    near = any(abs(c['at'][0]) < .02 for c in r['clusters'])
    ok = got == want and (near or not want)
    print('%s %s gap %.3f short_area %.5f clusters %d' % ('PASS' if ok else 'FAIL', name, gap, r['short_area'],
                                                          len(r['clusters'])))
    if not ok:
        fails.append(name)
if fails:
    raise SystemExit('plate_ends selftest failed: ' + ', '.join(fails))
print('PASS plate_ends selftest')
