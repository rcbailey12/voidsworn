import bpy, sys
from mathutils import Vector
a = sys.argv[sys.argv.index('--')+1:]
pat = a[0]
for o in bpy.data.objects:
    if o.type == 'MESH' and (pat == 'ALL' or pat in o.name):
        bb = [o.matrix_world @ Vector(b) for b in o.bound_box]
        print('OBJ', o.name, o.get('role'), o.get('grp'), [m.name for m in o.data.materials][:3], 'x %.4f..%.4f y %.4f..%.4f z %.4f..%.4f' % (min(v.x for v in bb), max(v.x for v in bb), min(v.y for v in bb), max(v.y for v in bb), min(v.z for v in bb), max(v.z for v in bb)), o.hide_render)
