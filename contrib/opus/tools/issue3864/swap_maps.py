# Issue 3864 run 2: measure another bake's maps (a Colab job's PNGs) over this blend's UVs and visibility, per group.
# The blend must come from the same pin (same geometry and UVs: the detail log's texel count matches).
# usage: blender -b JOB/CELL.blend -P swap_maps.py -- MAPS_DIR CELL [name|zone] [LOG_DETAIL]
# Loads MAPS_DIR/CELL_{hull,parts}_{albedo,orm,normal}.png into the blend's baked images, then runs detail_by_group.py.
# Stops if either albedo map is missing (never measures the CPU albedo by accident). Any other map not swapped is named on
# an UNSWAPPED line, so its channel is the blend's own bake. With LOG_DETAIL (Colab's log_detail.txt), the swapped whole-ship
# reading must match that log's normal / albedo / roughness numbers, or the run exits 1 after the table.
import os, re, sys, runpy, bpy
import numpy as np
a = sys.argv[sys.argv.index('--') + 1:]
maps, cell = a[0], a[1]
mode = a[2] if len(a) > 2 else 'name'
log = a[3] if len(a) > 3 else None
missing = [n for n in ('%s_hull_albedo' % cell, '%s_parts_albedo' % cell) if not os.path.exists(os.path.join(maps, n + '.png'))]
if missing:
    raise SystemExit('swap_maps: no %s in %s: refusing to measure the blend\'s own albedo' % (', '.join(missing), maps))
unswapped = []
for atlas in ('hull', 'parts'):
    for k in ('albedo', 'orm', 'normal'):
        name = '%s_%s_%s' % (cell, atlas, k)
        p = os.path.join(maps, name + '.png')
        im = bpy.data.images.get(name)
        if im is None or not os.path.exists(p):
            unswapped.append(name); continue
        new = bpy.data.images.load(p, check_existing=False)
        new.colorspace_settings.name = im.colorspace_settings.name
        if tuple(new.size) != tuple(im.size):
            new.scale(*im.size)
        px = np.empty(len(new.pixels), np.float32); new.pixels.foreach_get(px)
        im.pixels.foreach_set(px); im.update(); bpy.data.images.remove(new)
        print('SWAP', name, 'from', p)
print('UNSWAPPED (the blend\'s own bake):', ', '.join(unswapped) if unswapped else 'none')
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(here, '..', '..', '..', '..', 'tools', 'recipe')))
import detail_check as D
whole = D._atlas      # detail_by_group leaves D._atlas on its last group; the whole-ship check below needs the original
sys.argv = [os.path.join(here, 'detail_by_group.py'), '--', cell, mode]
runpy.run_path(sys.argv[0], run_name='__main__')
if log:
    D._atlas = whole
    m = re.search(r'normal relief ([\d.]+) deg.*?albedo contrast ([\d.]+).*?roughness spread ([\d.]+)', open(log).read())
    if not m:
        raise SystemExit('swap_maps: no detail reading in %s' % log)
    want = tuple(float(v) for v in m.groups())
    r = D.measure(None, cell)
    got = (round(r['normal'], 2), round(r['albedo'], 3), round(r['rough'], 3))
    ok = abs(got[0] - want[0]) <= 0.01 and abs(got[1] - want[1]) <= 0.001 and abs(got[2] - want[2]) <= 0.001
    print('MATCH' if ok else 'MISMATCH', 'swapped reading %.2f / %.3f / %.3f, log %.2f / %.3f / %.3f' % (got + want))
    if not ok:
        sys.exit(1)
