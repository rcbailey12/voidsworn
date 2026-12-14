# Issue 3953 proof renders of a BAKED Sunward blend (stage 5 bake_sheet output: the hull, parts and p3_glow emission maps as
# the export ships them; no material is overridden, so what renders is what export7 writes). Cycles on the GPU (OptiX via
# tools/blender/r209/cycles_devices.py, CPU when no card), AgX, a fixed sun rig.
# usage: blender -b X.blend -P shots.py -- OUT PREFIX VIEWS [RES] [SAMPLES]
# VIEWS ';'-separated:
#   side_p, top, q34, battle             whole-ship orthographic views (battle: the game camera's 34 degrees on the port beam)
#   name=cx,cy,cz:dx,dy,dz:size          a close crop: orthographic, looking along -d at c, size world units across
#   name=@PREFIX[,PREFIX..]:dx,dy,dz:k   a close crop round the objects whose names start with PREFIX (their joint box), k times
#                                        the box's largest side across (the same framing before and after the change)
import bpy, sys, os, math
from mathutils import Vector, Matrix
a = sys.argv[sys.argv.index('--') + 1:]
OUT, PFX, VIEWS = a[0], a[1], [v for v in a[2].split(';') if v]
RES = int(a[3]) if len(a) > 3 else 720
SAMP = int(a[4]) if len(a) > 4 else 32
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..', 'tools', 'blender', 'r209'))
from cycles_devices import configure_cycles_device
configure_cycles_device(sc)
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 0.6
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.012, .012, .018, 1)
w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
for o in [o for o in sc.objects if o.type == 'LIGHT']:
    bpy.data.objects.remove(o)
for nm, rot, e, ang in (('key', (50, 0, 140), 3.2, 2), ('fill', (115, 0, -40), 0.7, 8), ('rim', (60, 0, -95), 1.6, 3), ('under', (200, 0, 30), 0.5, 10)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
    o.rotation_euler = [math.radians(v) for v in rot]
ext = [o for o in sc.objects if o.type == 'MESH' and not o.get('inside') and not o.hide_render and not o.name.endswith('_bake')]
for o in sc.objects:
    if o.type == 'MESH' and o.get('inside'):
        o.hide_render = True


def box(objs):
    lo = Vector((1e9,) * 3); hi = Vector((-1e9,) * 3)
    for o in objs:
        for c in o.bound_box:
            p = o.matrix_world @ Vector(c)
            lo = Vector(map(min, lo, p)); hi = Vector(map(max, hi, p))
    return lo, hi


lo, hi = box(ext)
ctr = (lo + hi) / 2; size = hi - lo
Lx = size.x * 1.08
el = math.radians(34)
PRESET = dict(side_p=(Vector((0, 1, 0)), max(size.x, 2.0 * size.z) * 1.08, 2.0), top=(Vector((0, 0, 1)), max(size.x, 2.0 * size.y) * 1.08, 2.0),
              q34=(Vector((0.75, 0.75, 0.55)), Lx * 0.92, 1.5), battle=(Vector((0, math.cos(el), math.sin(el))), Lx, 1.78))
for v in VIEWS:
    aspect = 1.0
    if '=' in v:
        nm, spec = v.split('=')
        p = spec.split(':'); d = Vector(tuple(map(float, p[1].split(',')))).normalized()
        if p[0].startswith('@'):
            pre = tuple(p[0][1:].split(','))
            sel = [o for o in ext if o.name.startswith(pre)]
            if not sel:
                print('NO OBJECTS for', v, flush=True); continue
            blo, bhi = box(sel); c = (blo + bhi) / 2; sz = max(bhi - blo) * float(p[2])
        else:
            c = Vector(tuple(map(float, p[0].split(',')))); sz = float(p[2])
    else:
        nm = v; d, sz, aspect = PRESET[v]; d = d.normalized(); c = ctr
    cam = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, cam); sc.collection.objects.link(o)
    o.location = c + d * 60
    f = -d
    up = Vector((0, 0, 1)) if abs(d.z) < 0.95 else Vector((-1, 0, 0)) * (1 if d.z > 0 else -1)
    r = f.cross(up).normalized(); u = r.cross(f)
    o.rotation_euler = Matrix((r, u, -f)).transposed().to_euler()
    cam.type = 'ORTHO'; cam.ortho_scale = sz
    cam.clip_start = 0.1; cam.clip_end = 200; sc.camera = o
    sc.render.resolution_x = int(RES * aspect); sc.render.resolution_y = RES
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
