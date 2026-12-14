# Issue 3955: one hash of a built sheet blend's geometry (every mesh object's name, material and vertex positions rounded to
# 1e-5, its modifiers' names), to prove a ship that only imports ion_trench from hegemony_H10 (H8, IM5) builds the same.
# usage: blender -b X.blend -P geo_hash.py
import bpy, hashlib
h = hashlib.sha256()
n = 0
for o in sorted((o for o in bpy.data.objects if o.type == 'MESH'), key=lambda o: o.name):
    h.update(o.name.encode())
    h.update(','.join(m.name for m in o.data.materials if m).encode())
    h.update(','.join(md.name for md in o.modifiers).encode())
    mw = o.matrix_world
    for v in o.data.vertices:
        p = mw @ v.co
        h.update(('%.5f %.5f %.5f;' % tuple(p)).encode())
    n += 1
print('GEOHASH', n, h.hexdigest())
