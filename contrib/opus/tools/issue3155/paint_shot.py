# Issue 3155: a cloud shot of a painted stage 5 blend (the paint bake, not the installed game): one warm key sun, a cool
# fill, a dark sky, Cycles CPU. Same camera arguments as clay_shot.py, so a clay and a paint shot line up:
#   python paint_shot.py BLEND OUT yaw pitch dist_mul focus_x share [samples]
# The stage 5 blend is normalised to length about 1 (bow at +x) and has no lights; interiors are hidden.
import math, sys
import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
BLEND, OUT = argv[0], argv[1]
yaw, pitch, dmul, fx, share, samples = (float(a) for a in (argv[2:] + ['35', '32', '1.0', '0', '0', '32'][len(argv) - 2:]))
bpy.ops.wm.open_mainfile(filepath=BLEND)
sc = bpy.context.scene
meshes = []
for o in sc.objects:
    if o.type != 'MESH':
        continue
    if o.get('role') == 'interior' or o.get('inside') or 'interior' in o.name.lower():
        o.hide_render = True
    elif not o.hide_render:
        meshes.append(o)
pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
lo = Vector([min(p[i] for p in pts) for i in range(3)])
hi = Vector([max(p[i] for p in pts) for i in range(3)])
L = (hi - lo).length
c = (lo + hi) / 2
if share:
    c = Vector((fx, 0, c.z)); L = L * share
y, p = math.radians(yaw), math.radians(pitch)
d = Vector((math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)))
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam)
cam.data.lens = 50; cam.data.clip_start = L * .001; cam.location = c + d * L * 1.25 * dmul
cam.rotation_euler = (c - cam.location).to_track_quat('-Z', 'Y').to_euler(); sc.camera = cam
for nm, e, rot, col in (('key', 7.0, (58, 0, yaw + 60), (1., .93, .82)), ('fill', .6, (120, 0, yaw - 120), (.7, .8, 1.))):
    s = bpy.data.objects.new(nm, bpy.data.lights.new(nm, 'SUN')); sc.collection.objects.link(s)
    s.data.energy = e; s.data.color = col; s.data.angle = math.radians(2)
    s.rotation_euler = tuple(math.radians(a) for a in rot)
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs[0].default_value = (.03, .04, .06, 1); w.node_tree.nodes['Background'].inputs[1].default_value = .5
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = int(samples); sc.cycles.use_denoising = False
sc.view_settings.view_transform = 'AgX' if 'AgX' in [i.identifier for i in sc.view_settings.bl_rna.properties['view_transform'].enum_items] else 'Filmic'
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print('SHOT', OUT)
