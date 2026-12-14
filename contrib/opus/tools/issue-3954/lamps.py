# Issue 3954: list a built sheet's running lamp lenses (part_kind lamp, zone light) in world units, to aim the proof crops.
# usage: blender -b CELL.blend -P lamps.py -- LENGTH
import bpy, sys
from mathutils import Vector
L = float(sys.argv[sys.argv.index('--') + 1])
for o in sorted(bpy.data.objects, key=lambda o: o.name):
    if o.type == 'MESH' and o.get('part_kind') == 'lamp' and o.data.materials and o.data.materials[0].name.startswith('light'):
        c = sum((o.matrix_world @ v.co for v in o.data.vertices), Vector()) / len(o.data.vertices)
        print('LAMP', o.get('grp'), tuple(round(x * L, 2) for x in c))
