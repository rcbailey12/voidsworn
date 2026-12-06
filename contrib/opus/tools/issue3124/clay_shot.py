# Issue 3124: clay shots of a sheet ship's stage 4 geometry (the default kit build, no paint), for a before/after of a sheet
# change. Cycles CPU, grey clay, one low sun so panel edges and seams throw a line. Not the game look: geometry only.
# Usage: R209_SHIP=<ship json> <bpy python> clay_shot.py OUT_PREFIX [samples]
#   writes OUT_PREFIX_whole.png (a cam 26-like three-quarter from above) and OUT_PREFIX_close.png (deck and flank close up)
import os, sys, math
argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
OUT = argv[0]; SAMPLES = int(argv[1]) if len(argv) > 1 else 24
REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '..'))
for p in (os.path.join(REPO, 'tools', 'blender', 'r209'), os.path.join(REPO, 'tools', 'blender', 'kits', 'shared'),
          os.path.join(REPO, 'tools', 'blender', 'kits'), os.path.join(REPO, 'tools', 'recipe'),
          os.path.join(REPO, 'tools', 'blender', 'build_sheets')):
    sys.path.insert(0, p)
import bpy
from mathutils import Vector
import sheet_hull as SH
SH.build_geometry()
sc = bpy.context.scene
meshes = [o for o in sc.objects if o.type == 'MESH']
for o in meshes:
    if o.get('role') == 'interior' or o.get('inside'):
        o.hide_render = True
clay = bpy.data.materials.new('clay'); clay.use_nodes = True
b = clay.node_tree.nodes['Principled BSDF']; b.inputs['Base Color'].default_value = (.55, .55, .56, 1); b.inputs['Roughness'].default_value = .6
for o in meshes:
    o.data.materials.clear(); o.data.materials.append(clay)
lo = Vector((min(v[0] for o in meshes if not o.hide_render for v in o.bound_box), 0, 0))
pts = [o.matrix_world @ Vector(c) for o in meshes if not o.hide_render for c in o.bound_box]
mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
ctr = (mn + mx) / 2; L = (mx - mn).length
sun = bpy.data.lights.new('sun', 'SUN'); sun.energy = 4.0; sun.angle = math.radians(2)
so = bpy.data.objects.new('sun', sun); sc.collection.objects.link(so)
so.rotation_euler = (math.radians(62), 0, math.radians(35))
w = sc.world or bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.05, .055, .065, 1); w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = SAMPLES; sc.cycles.use_denoising = False
sc.render.resolution_x, sc.render.resolution_y = 1600, 900
cam = bpy.data.cameras.new('cam'); cam.lens = 50; co = bpy.data.objects.new('cam', cam); sc.collection.objects.link(co); sc.camera = co

def look(eye, at):
    co.location = eye; d = (at - eye).normalized(); co.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()

# cam 26-like: from above and off the beam, bow to the right
look(ctr + Vector((-.35, -.75, .62)).normalized() * L * 1.05, ctr)
sc.render.filepath = OUT + '_whole.png'; bpy.ops.render.render(write_still=True)
# close: the forward deck and flank at a third of the length
at = Vector((mx.x - (mx.x - mn.x) * .3, 0, mx.z * .7))
look(at + Vector((-.25, -.8, .55)).normalized() * L * .28, at)
sc.render.filepath = OUT + '_close.png'; bpy.ops.render.render(write_still=True)
print('clay_shot wrote', OUT + '_whole.png', OUT + '_close.png')
