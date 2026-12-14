# Issue 3956 proof renders of a built sheet blend (world units, +X bow, +Y port, +Z up).
# usage: blender -b X.blend -P shots.py -- OUT PREFIX VIEWS [RES] [SAMPLES]
# VIEWS is ';'-separated: side_s, side_p, top, below, q34, q34_aft, belly_q, or name=cx,cy,cz:dx,dy,dz:size
# (a close crop: orthographic, looking along d at the centre c, size world units across).
import bpy, sys, os, math
from mathutils import Vector
a = sys.argv[sys.argv.index('--') + 1:]
OUT, PFX, VIEWS = a[0], a[1], a[2].split(';')
RES = int(a[3]) if len(a) > 3 else 720
SAMP = int(a[4]) if len(a) > 4 else 24
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True; sc.cycles.device = 'CPU'
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 1.0
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.03, .032, .036, 1)
w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
for nm, rot, e, ang in (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.2, 8), ('rim', (60, 0, -95), 2.2, 3), ('under', (200, 0, 30), 0.8, 10)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
    o.rotation_euler = [math.radians(v) for v in rot]
# paint preview: every kit material takes its Chorus stack zone tone (tools/blender/kits/chorus/stack.py ZONES, GLOW), so a
# dark zone reads dark and a glow zone glows as the baked paint does; LIFT stands in for the battle light rig's gain
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'r209')); sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'kits'))
from chorus import stack  # noqa: E402
LIFT = 2.4
for m in bpy.data.materials:
    if not m.use_nodes or m.name not in stack.ZONES and m.name not in stack.GLOW:
        continue
    b = m.node_tree.nodes.get('Principled BSDF')
    if b is None:
        continue
    if m.name in stack.GLOW:
        rgb, st = stack.GLOW[m.name]
        b.inputs['Base Color'].default_value = (*[c * 0.25 for c in rgb], 1)
        b.inputs['Emission Color'].default_value = (*rgb, 1); b.inputs['Emission Strength'].default_value = st
        b.inputs['Roughness'].default_value = 0.3
    else:
        li, dk, rough = stack.ZONES[m.name]
        b.inputs['Base Color'].default_value = (*[min(1.0, (0.65 * l + 0.35 * d) * LIFT) for l, d in zip(li, dk)], 1)
        b.inputs['Emission Strength'].default_value = 0.0
        b.inputs['Roughness'].default_value = rough
    b.inputs['Metallic'].default_value = 0.0
ext = [o for o in sc.objects if o.type == 'MESH' and not o.get('inside') and not o.hide_render]
lo = Vector((1e9,) * 3); hi = Vector((-1e9,) * 3)
for o in ext:
    for c in o.bound_box:
        p = o.matrix_world @ Vector(c)
        lo = Vector(map(min, lo, p)); hi = Vector(map(max, hi, p))
ctr = (lo + hi) / 2; size = (hi - lo)
Lx = size.x * 1.08
Ls = max(size.x, 2.0 * size.z) * 1.08; Lt = max(size.x, 2.0 * size.y) * 1.08
PRESET = dict(
    side_s=(Vector((0, -1, 0)), Ls, 2.0), side_p=(Vector((0, 1, 0)), Ls, 2.0), top=(Vector((0, 0, 1)), Lt, 2.0),
    below=(Vector((0, 0, -1)), Lt, 2.0), q34=(Vector((0.75, -0.75, 0.55)), Lx * 0.92, 1.5),
    q34_aft=(Vector((-0.7, -0.75, 0.6)), Lx * 0.92, 1.5), belly_q=(Vector((0.35, -0.8, -0.55)), Lx * 0.92, 1.5))
for v in VIEWS:
    if '=' in v:
        nm, spec = v.split('=')
        p = spec.split(':'); c = Vector(tuple(map(float, p[0].split(',')))); d = Vector(tuple(map(float, p[1].split(',')))).normalized()
        sz = float(p[2]); aspect = 1.0
    else:
        nm = v; d, sz, aspect = PRESET[v]; d = d.normalized(); c = ctr
    cam = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, cam); sc.collection.objects.link(o)
    o.location = c + d * 60
    o.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    if abs(d.z) > 0.95:
        # steep views (top, below, a close crop from nearly straight above or below): look along -d at c, bow LEFT as the sheets
        # show (screen right is -X). Neon r1: the old fixed straight-up turn ignored a crop's lean, so 3938_C10_aftbelow
        # (d leaning aft and to starboard) looked past the ship at blank grey. For top and below this gives the same turn.
        f = -d
        r = Vector((-1, 0, 0)); r = (r - f * r.dot(f)).normalized()
        u = r.cross(f)
        from mathutils import Matrix
        o.rotation_euler = Matrix((r, u, -f)).transposed().to_euler()
    cam.type = 'ORTHO'; cam.ortho_scale = sz
    cam.clip_start = 0.1; cam.clip_end = 200; sc.camera = o
    sc.render.resolution_x = int(RES * aspect); sc.render.resolution_y = RES
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
