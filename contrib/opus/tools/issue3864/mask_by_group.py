# Issue 3864 run 3: the mask bake per group (R short AO, G edges, B long AO), over the detail check's visible skin.
# For each object family: its visible-area share, the weighted mean of each mask channel, and the R channel's local
# contrast (the same 7-texel measure detail_check uses for albedo, without the divide). Two runs of this on blends baked
# on the CPU and on the OptiX GPU (same machine, same UVs) show where the GPU bake loses contact shading.
# usage: blender -b JOB/CELL.blend -P mask_by_group.py -- CELL [MAPS_DIR]
#   MAPS_DIR: read CELL_{hull,parts}_masks.png from there instead of the blend's own job folder (the blend's folder by default)
import os, sys, re, bpy
import numpy as np
from PIL import Image
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(here, '..', '..', '..', '..', 'tools', 'recipe')))
import detail_check as D
a = sys.argv[sys.argv.index('--') + 1:]
cell = a[0]
maps = a[1] if len(a) > 1 else os.path.dirname(bpy.data.filepath)
orig = D._atlas
M = {}
for atlas in ('hull', 'parts'):
    p = os.path.join(maps, '%s_%s_masks.png' % (cell, atlas))
    if os.path.exists(p):
        M[atlas] = D._to_ref(Image.open(p))
print('masks from', maps, sorted(M))


def fam(o):
    n = re.sub(r'^(hegemony_)?%s_' % cell, '', o.name)
    n = re.sub(r'\.\d+$', '', n)
    if '_panels_' in n:
        return n
    n = re.sub(r'_[ps]?[ul]?\d*$', '', n)
    return n[:22]


def stats(t):
    w_all, acc = 0.0, np.zeros(4)
    for atlas, wt in t.items():
        if atlas not in M:
            continue
        m = M[atlas]; r = m[..., 0]
        loc = np.abs(r - D._box(r, 3))
        sel = wt > 0
        w = wt[sel]
        acc += np.array([(m[..., 0][sel] * w).sum(), (m[..., 1][sel] * w).sum(), (m[..., 2][sel] * w).sum(), (loc[sel] * w).sum()])
        w_all += w.sum()
    return w_all, (acc / w_all if w_all else acc)


objs = [o for o in bpy.data.objects if o.type == 'MESH' and orig(o, cell)]
W, s = stats(D.skin_texels(cell, D.REF))
print('ALL  R=%.3f G=%.3f B=%.3f Rloc=%.4f' % tuple(s))
rows = []
for g in sorted({fam(o) for o in objs}):
    D._atlas = lambda o, c, g=g: orig(o, c) if fam(o) == g else None
    w, s = stats(D.skin_texels(cell, D.REF))
    if w:
        rows.append((w / W, g, s))
for w, g, s in sorted(rows, key=lambda r: -r[0]):
    print('GRP %-26s share=%.3f R=%.3f G=%.3f B=%.3f Rloc=%.4f' % ((g, w) + tuple(s)))
