# Issue 3953: list a baked Sunward blend's light surfaces: every material whose name starts p3_ and is a light (p3_glow, the
# flat lights p3_vent, p3_sun_tip, p3_bore, p3_window, p3_frost), the objects on each, and the furnace beds (ps_kind 4) on the
# map. A flat p3_vent or p3_sun_tip left on any object is a flat single-note light (the issue's failure).
# usage: blender -b X.blend -P glow_report.py
import bpy
import numpy as np
from collections import defaultdict

by = defaultdict(list)
kinds = defaultdict(lambda: defaultdict(int))
for o in bpy.data.objects:
    if o.type != 'MESH' or not o.data.materials:
        continue
    for m in o.data.materials:
        if m is None or not m.name.startswith('p3_') or not m.get('ps_glow'):
            continue
        by[m.name].append(o.name)
        a = o.data.attributes.get('ps_kind')
        if a is not None and len(a.data):
            v = np.zeros(len(a.data), np.float32); a.data.foreach_get('value', v)
            kinds[m.name][int(round(float(v.max())))] += 1
for name in sorted(by):
    print('LIGHT %-16s %4d objects  ps_kind %s  e.g. %s' % (name, len(by[name]), dict(kinds[name]), ', '.join(sorted(by[name])[:6])))
flat = sorted(o for n in ('p3_vent', 'p3_sun_tip') for o in by.get(n, []))
print('FLAT_VENT_OR_TIP', len(flat), flat[:12])
