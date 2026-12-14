# Issue 3955 proof renders of a built Meridian sheet blend (world units, +X bow, +Y port, +Z up), CPU Cycles only.
# usage: blender -b X.blend -P shots.py -- OUT PREFIX VIEWS [RES] [SAMPLES]
# VIEWS is ';'-separated: q34, top, side_p, or name=cx,cy,cz:dx,dy,dz:size (an orthographic close crop looking along -d at c,
# size world units across). The sheet's own blockout materials are kept (the ion trench sets its own emissive blues), so
# before and after read in the same light.
import bpy, sys, os, math
from mathutils import Vector, Matrix
a = sys.argv[sys.argv.index('--') + 1:]
OUT, PFX, VIEWS = a[0], a[1], [v for v in a[2].split(';') if v]
RES = int(a[3]) if len(a) > 3 else 720
SAMP = int(a[4]) if len(a) > 4 else 24
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True; sc.cycles.device = 'CPU'
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 0.6
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.03, .032, .036, 1)
w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
for o in list(sc.objects):
    if o.type in ('LIGHT', 'CAMERA'):
        bpy.data.objects.remove(o, do_unlink=True)
for nm, rot, e, ang in (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.2, 8), ('rim', (60, 0, -95), 2.2, 3), ('under', (200, 0, 30), 0.8, 10)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
    o.rotation_euler = [math.radians(v) for v in rot]
# insides never render in a proof of the outside
for o in sc.objects:
    if o.type == 'MESH' and (o.get('inside') or o.get('grp') in ('inside', 'interior')):
        o.hide_render = True
ext = [o for o in sc.objects if o.type == 'MESH' and not o.hide_render]
lo = Vector((1e9,) * 3); hi = Vector((-1e9,) * 3)
for o in ext:
    for c in o.bound_box:
        p = o.matrix_world @ Vector(c)
        lo = Vector(map(min, lo, p)); hi = Vector(map(max, hi, p))
ctr = (lo + hi) / 2; size = (hi - lo)
Lx = size.x * 1.08
PRESET = dict(top=(Vector((0, 0, 1)), max(size.x, 2.0 * size.y) * 1.08), side_p=(Vector((0, 1, 0)), max(size.x, 2.0 * size.z) * 1.08),
              q34=(Vector((0.75, 0.75, 0.55)), Lx * 0.92))
for v in VIEWS:
    if '=' in v:
        nm, spec = v.split('=')
        p = spec.split(':'); c = Vector(tuple(map(float, p[0].split(',')))); d = Vector(tuple(map(float, p[1].split(',')))).normalized()
        sz = float(p[2])
    else:
        nm = v; d, sz = PRESET[v]; d = d.normalized(); c = ctr
    cam = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, cam); sc.collection.objects.link(o)
    o.location = c + d * 60
    o.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    if abs(d.z) > 0.95:
        f = -d   # nearly straight down: bow LEFT as the sheets show it
        r = Vector((-1, 0, 0)); r = (r - f * r.dot(f)).normalized()
        u = r.cross(f)
        o.rotation_euler = Matrix((r, u, -f)).transposed().to_euler()
    cam.type = 'ORTHO'; cam.ortho_scale = sz
    cam.clip_start = 0.1; cam.clip_end = 200; sc.camera = o
    sc.render.resolution_x = RES; sc.render.resolution_y = RES
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
