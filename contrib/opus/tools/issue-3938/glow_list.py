# Issue 3938: list every outside object carrying a glow zone ('bile', 'bilewet', 'veilroot') in a built sheet blend, with
# its face count and lowest point. usage: blender -b X.blend -P glow_list.py
import bpy
for o in sorted(bpy.data.objects, key=lambda o: o.name):
    if o.type != 'MESH' or o.get('inside'):
        continue
    mats = {m.name for m in o.data.materials if m}
    g = mats & {'bile', 'bilewet', 'veilroot'}
    if g:
        zs = [(o.matrix_world @ v.co).z for v in o.data.vertices]
        print('GLOW %-28s %-10s faces %5d  min_z %.2f' % (o.name, ','.join(sorted(g)), len(o.data.polygons), min(zs)))
