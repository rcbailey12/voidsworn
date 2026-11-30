"""Issue 2418: outside triangle counts of a baked blend, hull against parts (interiors left out).
usage: V/bin/python tris.py CELL.blend"""
import sys, json
import bpy
bpy.ops.wm.open_mainfile(filepath=sys.argv[1])
c = dict(hull=0, parts=0)
for o in bpy.context.scene.objects:
    if o.type != 'MESH' or o.get('role') == 'interior': continue
    n = sum(len(p.vertices) - 2 for p in o.data.polygons)
    c['hull' if o.get('role') == 'hull' else 'parts'] += n
c['total'] = c['hull'] + c['parts']; print('[tris]', json.dumps(c))
