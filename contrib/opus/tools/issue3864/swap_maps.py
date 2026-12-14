# Issue 3864 run 2: measure another bake's maps (a Colab job's PNGs) over this blend's UVs and visibility, per group.
# The blend must come from the same pin (same geometry and UVs: the detail log's texel count matches).
# usage: blender -b JOB/CELL.blend -P swap_maps.py -- MAPS_DIR CELL [name|zone]
# Loads MAPS_DIR/CELL_{hull,parts}_{albedo,orm,normal}.png into the blend's baked images, then runs detail_by_group.py.
import os, sys, runpy, bpy
import numpy as np
a = sys.argv[sys.argv.index('--') + 1:]
maps, cell, mode = a[0], a[1], (a[2] if len(a) > 2 else 'name')
for atlas in ('hull', 'parts'):
    for k in ('albedo', 'orm', 'normal'):
        name = '%s_%s_%s' % (cell, atlas, k)
        p = os.path.join(maps, name + '.png')
        im = bpy.data.images.get(name)
        if im is None or not os.path.exists(p):
            print('SWAP skip', name, 'image' if im is None else 'file', 'missing'); continue
        new = bpy.data.images.load(p, check_existing=False)
        new.colorspace_settings.name = im.colorspace_settings.name
        if tuple(new.size) != tuple(im.size):
            new.scale(*im.size)
        px = np.empty(len(new.pixels), np.float32); new.pixels.foreach_get(px)
        im.pixels.foreach_set(px); im.update(); bpy.data.images.remove(new)
        print('SWAP', name, 'from', p)
here = os.path.dirname(os.path.abspath(__file__))
sys.argv = [os.path.join(here, 'detail_by_group.py'), '--', cell, mode]
runpy.run_path(sys.argv[0], run_name='__main__')
