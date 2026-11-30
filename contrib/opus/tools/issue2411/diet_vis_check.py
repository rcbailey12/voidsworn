# Issue 2411: proves the shared diet (tools/blender/kits/shared/diet.py) deletes no face the battle camera can see. Opens a
# build blend (before the diet), lists the faces the diet would delete (dry run), then casts tri_report.py's battle-view rays
# on a grid of its own (40 percent finer than the diet's, every view turned 15 degrees and the tilts moved 5 degrees, so the
# diet's own guard rays are not reused) and counts deleted faces any ray hits.
# usage: blender -b CELL.blend -P diet_vis_check.py
import os, sys
import numpy as np
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'kits', 'shared')); sys.path.insert(0, os.path.join(REPO, 'tools', 'recipe'))
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree
import diet, tri_report as TR
kills = {}
diet.run(dry=True, kills=kills)
dg = bpy.context.evaluated_depsgraph_get()
V, T, tag = [], [], []
base = 0
for o in bpy.data.objects:
    if o.type != 'MESH' or o.hide_render:
        continue
    k = set(kills.get(o.name, ()))
    m = o.evaluated_get(dg).to_mesh(); m.calc_loop_triangles(); M = o.matrix_world
    V += [tuple(M @ v.co) for v in m.vertices]
    for lt in m.loop_triangles:
        T.append([base + i for i in lt.vertices]); tag.append(lt.polygon_index in k and not o.modifiers)
    base += len(m.vertices); o.evaluated_get(dg).to_mesh_clear()
V = np.array(V); T = np.array(T); tag = np.array(tag)
tree = BVHTree.FromPolygons([Vector(p) for p in V], T.tolist(), all_triangles=True)
L = float((V.max(0) - V.min(0))[0])
TR.CELL_PER_LEN = 1400; TR.ELEVATIONS = (17.0, 39.0, 65.0, 85.0); TR.AZIMUTHS = {17.0: 12, 39.0: 12, 65.0: 8, 85.0: 3}
_views = TR.views
TR.views = lambda: ((el, az + 15.0) for el, az in _views())
hits, best = TR.cast_all(V, T, L, lambda o, d: tree.ray_cast(Vector(o), Vector(d))[2])
seen = tag & (hits > 0)
cell = os.path.splitext(os.path.basename(bpy.data.filepath))[0]
print(f'DIET_VIS {cell} deleted_tris={int(tag.sum())} deleted_and_seen={int(seen.sum())} ray_hits_on_deleted={int(hits[tag].sum())} '
      f'all_ray_hits={int(hits.sum())}', flush=True)
if '--list' in sys.argv:
    names = []
    for o in bpy.data.objects:
        if o.type == 'MESH' and not o.hide_render:
            names += [o.name] * len(o.evaluated_get(dg).to_mesh().loop_triangles); o.evaluated_get(dg).to_mesh_clear()
    import collections
    c = collections.Counter(names[i] for i in np.nonzero(seen)[0])
    h = collections.Counter()
    for i in np.nonzero(seen)[0]: h[names[i]] += int(hits[i])
    print('SEEN_BY_OBJECT', h.most_common(15), c.most_common(15))
