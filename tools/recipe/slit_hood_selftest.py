"""Issue 2429: the Sunward window's brow hood sits over the window and its sill under it, on every Sunward ship.

The kit builds the slit with the block axis out of the hull and then turns it into the part frame (local +Z out, local +X up the
hull, the frame build_sheets/kit.py _surface_part gives every surface part). The turn used to take "up" to -X, so the brow hung
under the window. This places a gallery slit and a bridge slit the way the sheets do (a side wall, a forward face) and checks
the brow is above the glass and the sill below it in the world, and that the turn is a rotation (no mirrored faces).

Run with the bpy venv's python (it needs mathutils):  python tools/recipe/slit_hood_selftest.py
"""
import importlib.util
import os
import sys

import bpy  # noqa: F401  (the pip bpy module brings mathutils with it)
from mathutils import Vector  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
KITS = os.path.normpath(os.path.join(HERE, '..', 'blender', 'kits'))


def load(name):
    sp = importlib.util.spec_from_file_location('parts_' + name, os.path.join(KITS, name, 'parts.py'))
    m = importlib.util.module_from_spec(sp)
    sp.loader.exec_module(m)
    return m


VS = load('voidsworn')
sys.path.insert(0, os.path.join(KITS, 'shared'))
import geom  # noqa: E402

fails = 0


def world_z(part, M, name):
    zs = [(M @ v).z for c in part.comps if c['name'] == name for v in c['verts']]
    return sum(zs) / len(zs)


# (what, normal, up hint): the sheets' gallery slits sit on the side walls, the bridge slits on a forward face; the up hint is
# the one kit.py slit() passes
for what, n, u, (w, h) in (('gallery slit, port wall', (0, 1, 0), (0, 0, 1), (0.14, 0.045)),
                           ('gallery slit, starboard wall', (0, -1, 0), (0, 0, 1), (0.14, 0.045)),
                           ('bridge slit, forward face', (1, 0, 0), (0, 0, 1), (0.1, 0.04)),
                           ('one-pane slit, side wall', (0, 1, 0), (0, 0, 1), (0.05, 0.04))):
    p = VS.slit(w, h)
    M = geom.frame((0, 0, 0), Vector(u), Vector(n))
    glass = sum(world_z(p, M, c['name']) for c in p.comps if c['name'].startswith('glass')) / sum(1 for c in p.comps if c['name'].startswith('glass'))
    brow, sill = world_z(p, M, 'brow'), world_z(p, M, 'sill')
    ok = brow > glass > sill
    print('%s %s: brow %.4f, glass %.4f, sill %.4f' % ('PASS' if ok else 'FAIL', what, brow, glass, sill))
    fails += 0 if ok else 1

# the turn is a rotation: a face of the brow points out of the hull (+Z) on the outside face the block's +X end had
p = VS.slit(0.14, 0.045)
out = [c for c in p.comps if c['name'] == 'frame'][0]
zmax = max(v.z for v in out['verts'])
ok = zmax > 0 and min(v.z for v in out['verts']) < 0.0
print('%s the frame stands out of the hull (local z from %.3f to %.3f)' % ('PASS' if ok else 'FAIL', min(v.z for v in out['verts']), zmax))
fails += 0 if ok else 1
# a mirror turns every face inside out: the brow's signed volume keeps the sign a plain block has (faces wound outward)
def vol(comp):
    v, t = comp['verts'], 0.0
    for f in comp['faces']:
        for k in range(1, len(f) - 1):
            t += v[f[0]].dot(v[f[k]].cross(v[f[k + 1]])) / 6.0
    return t


ref = vol(dict(zip(('verts', 'faces'), ([Vector(q) for q in geom.block(0, 1, 1, 1)[0]], geom.block(0, 1, 1, 1)[1]))))
brow = [c for c in p.comps if c['name'] == 'brow'][0]
ok = vol(brow) * ref > 0
print('%s the turn is a rotation, not a mirror (brow volume %+.2e, plain block %+.2e)' % ('PASS' if ok else 'FAIL', vol(brow), ref))
fails += 0 if ok else 1
print('slit hood selftest: %s' % ('PASS' if fails == 0 else 'FAILED %d' % fails))
sys.exit(1 if fails else 0)
