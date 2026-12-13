# Issue 3864: the detail check numbers per group over a painted stage 5 blend, grouped two ways:
# by object family (name with the ship code and trailing side/level/index stripped) and by paint zone (first material).
# usage: blender -b JOB/CELL.blend -P detail_by_group.py -- CELL [name|zone]
import os, sys, re, bpy
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..', 'tools', 'recipe')))
import detail_check as D
cell, mode = sys.argv[-2], sys.argv[-1]
orig = D._atlas


def fam(o):
    n = re.sub(r'^(hegemony_)?%s_' % cell, '', o.name)
    n = re.sub(r'\.\d+$', '', n)
    if '_panels_' in n: return n
    n = re.sub(r'_[ps]?[ul]?\d*$', '', n)
    return n[:22]


def zone(o):
    m = o.active_material
    return (m.get('paint_zone') or m.name) if m else '-'


grp = fam if mode == 'name' else zone
objs = [o for o in bpy.data.objects if o.type == 'MESH' and orig(o, cell)]
total = D.measure(None, cell)
print('ALL w=1 alb=%.3f nrm=%.2f rough=%.3f' % (total['albedo'], total['normal'], total['rough']))
tw = None
rows = []
for g in sorted({grp(o) for o in objs}):
    D._atlas = lambda o, c, g=g: orig(o, c) if grp(o) == g else None
    t = D.skin_texels(cell, D.REF)
    w = sum(float(a.sum()) for a in t.values())
    try:
        r = D.measure(None, cell)
    except Exception:
        r = None
    if r: rows.append((w, g, r))
W = sum(r[0] for r in rows) or 1
for w, g, r in sorted(rows, reverse=True):
    print('GRP %-24s share=%.3f alb=%.3f nrm=%.2f rough=%.3f lum=%s' % (g, w / W, r['albedo'], r['normal'], r['rough'], r.get('lum', '')))
