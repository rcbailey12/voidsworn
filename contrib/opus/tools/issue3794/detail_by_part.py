# Issue 3794: the detail check numbers per part group (plates, bare hull, each part) over a painted stage 5 blend.
# usage: blender -b JOB/CELL.blend -P detail_by_part.py -- CELL
import os, sys, re, bpy, numpy as np
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..', 'tools', 'recipe')))
import detail_check as D
cell = sys.argv[-1]
orig = D._atlas
def grp(o):
    n = re.sub(r'^(SB4|SF3|voidsworn_SB4|voidsworn_SF3)_', '', o.name)
    for k in ('plates','rivets','ridge','belt'):
        if k in n: return k
    if n.endswith('hull'): return 'hull'
    m = re.match(r'([A-Z]+\d*[ps]?)_(mount|body|\w+?)_', n)
    if m: return m.group(1)[:2] + '_' + m.group(2)
    return 'x_' + n[:14]
groups = sorted({grp(o) for o in bpy.data.objects if o.type=='MESH' and orig(o, cell)})
tot = {}
for g in groups:
    D._atlas = lambda o, c, g=g: orig(o, c) if grp(o)==g else None
    t = D.skin_texels(cell, D.REF)
    w = sum(float(a.sum()) for a in t.values())
    try: r = D.measure(None, cell)
    except Exception as e: r = None
    if r: print('GRP %-16s w=%.4f alb=%.3f nrm=%.2f rough=%.3f' % (g, w, r['albedo'], r['normal'], r['rough']))
