# Issue 3155: a quick clay look at a Sunward hull straight from recipe stage 4 (no bake): grey clay, one low sun, Cycles CPU.
# env R209_SHIP=<ship json> <bpy python> clay_shot.py OUT.png [yaw pitch dist_mul focus_x share]  (focus share: 0 whole ship)
import os, sys, math
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
sys.path.insert(0, os.path.join(REPO, 'tools', 'blender', 'r209'))
for p in ('kits/shared', '../recipe', 'build_sheets'):
    sys.path.insert(0, os.path.normpath(os.path.join(REPO, 'tools', 'blender', p)))
import bpy
from mathutils import Vector
import sheet_hull as SH
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
OUT = argv[0]
yaw, pitch, dmul, fx, share = (float(a) for a in (argv[1:] + ['35', '32', '1.0', '0', '0'][len(argv) - 1:]))
SH.load_ship(); SH.build_geometry()
sc = bpy.context.scene
meshes = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior' and not o.get('inside')]
for o in sc.objects:
    if o.type == 'MESH' and o not in meshes:
        o.hide_render = True
clay = bpy.data.materials.new('clay'); clay.use_nodes = True
b = clay.node_tree.nodes['Principled BSDF']; b.inputs['Base Color'].default_value = (.42, .42, .42, 1); b.inputs['Roughness'].default_value = .6
for o in meshes:
    o.data.materials.clear(); o.data.materials.append(clay)
lo = Vector((min(v[i] for o in meshes for v in [o.matrix_world @ Vector(c) for c in o.bound_box]) for i in range(3)))
hi = Vector((max(v[i] for o in meshes for v in [o.matrix_world @ Vector(c) for c in o.bound_box]) for i in range(3)))
L = (hi - lo).length
c = (lo + hi) / 2
if share:
    c = Vector((fx, 0, c.z)); L = L * share
    print("FOCUS", c, L)
y, p = math.radians(yaw), math.radians(pitch)
d = Vector((math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)))
cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam)
cam.data.lens = 50; cam.location = c + d * L * 1.25 * dmul
cam.rotation_euler = (c - cam.location).to_track_quat('-Z', 'Y').to_euler(); sc.camera = cam
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN')); sc.collection.objects.link(sun)
sun.data.energy = 4.0; sun.data.angle = math.radians(2)
sun.rotation_euler = (math.radians(58), 0, math.radians(yaw + 60))
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs[0].default_value = (.05, .055, .06, 1); w.node_tree.nodes['Background'].inputs[1].default_value = .6
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 24; sc.cycles.use_denoising = False
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
sc.render.filepath = OUT
bpy.ops.render.render(write_still=True)
print('SHOT', OUT)
