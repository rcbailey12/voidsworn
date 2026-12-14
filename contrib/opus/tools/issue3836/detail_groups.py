# Issue 3836: the detail check numbers per surface group of a painted Glasswright stage 5 blend (pearl ribbons, crest leaves,
# their silver edges, the mosaic core, each part), weighted as detail_check weights them.
# usage: blender -b JOB/CELL.blend -P detail_groups.py -- CELL
import os, sys, re, bpy
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..', 'tools', 'recipe')))
import detail_check as D
cell = sys.argv[-1]
orig = D._atlas
def grp(o):
    n = o.name
    if 'mosaic' in n: return 'mosaic_core'
    m = re.match(r'[a-z0-9]+_(ribbon|leaf)_\d+(_silver)?', n)
    if m: return m.group(1) + (m.group(2) or '')
    m = re.match(r'([A-Z]+\d*)_(mount|grown|silver)', n)
    if m: return 'part_' + m.group(1) + '_' + m.group(2)
    return 'other_' + re.sub(r'_\d+.*$', '', n)[:20]
_skin = D.skin_texels
_last = {}
def _cached(*a, **k):          # measure() calls skin_texels itself; keep its result for the weight line
    _last['t'] = _skin(*a, **k)
    return _last['t']
D.skin_texels = _cached
objs = [o for o in bpy.data.objects if o.type == 'MESH' and orig(o, cell)]
for g in sorted({grp(o) for o in objs}):
    D._atlas = lambda o, c, g=g: orig(o, c) if grp(o) == g else None
    try:
        _last.clear(); r = D.measure(None, cell)
        if r is None:
            raise ValueError('under the measure\'s texel minimum')
        w = sum(float(a.sum()) for a in _last['t'].values())
        print('GRP %-26s w=%.4f alb=%.3f lum=%s nrm=%.2f rough=%.3f' % (g, w, r['albedo'], r.get('lum', '-'), r['normal'], r['rough']))
    except Exception as e:
        print('GRP %-26s error %s' % (g, e))
D._atlas = orig
r = D.measure(None, cell); print('ALL alb=%.3f nrm=%.2f rough=%.3f texels=%d' % (r['albedo'], r['normal'], r['rough'], r['texels']))
