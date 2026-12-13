# Issue 3829: close camera stills of a baked stage 5 blend under render.py's studio rig (the ship normalised to length 1).
# usage: blender -b CELL.blend -P close_shot.py -- OUT_DIR TAG name:lx,ly,lz:tx,ty,tz:lens [more shots] [--samples=N] [--clay]
#   (or name:dx,dy,dz:obj=OBJECT:lens to aim at an object's box centre from that offset)
import bpy, math, os, sys
from mathutils import Vector
a = sys.argv[sys.argv.index('--') + 1:]
OUT, TAG = a[0], a[1]
SAMPLES = int(next((x.split('=')[1] for x in a if x.startswith('--samples=')), 48))
CLAY = '--clay' in a
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = SAMPLES; sc.cycles.use_denoising = True
sc.view_settings.view_transform = 'AgX'; sc.view_settings.look = 'None'; sc.view_settings.exposure = 1.6
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True; bg = w.node_tree.nodes['Background']
bg.inputs['Color'].default_value = (.035, .037, .042, 1); bg.inputs['Strength'].default_value = 1.0
for ob in [o for o in sc.objects if o.type == 'LIGHT']:
    bpy.data.objects.remove(ob)
for nm, rot, e, ang in (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.0, 8), ('rim', (60, 0, -95), 2.2, 3)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L)
    sc.collection.objects.link(o); o.rotation_euler = [math.radians(v) for v in rot]
for o in sc.objects:
    if o.type == 'MESH' and o.get('role') == 'interior':
        o.hide_render = True
if CLAY and bpy.data.materials.get('clay'):
    bpy.context.view_layer.material_override = bpy.data.materials['clay']
sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = 1280, 720, 100
for spec in [x for x in a[2:] if not x.startswith('--')]:
    name, loc, look, lens = spec.split(':')
    if look.startswith('obj='):   # aim at a named object's box centre; loc is then an offset from it
        ob_ = bpy.data.objects[look[4:]]
        bb = [ob_.matrix_world @ Vector(v) for v in ob_.bound_box]
        look = sum(bb, Vector()) / 8
        loc = look + Vector([float(v) for v in loc.split(',')])
    else:
        loc = Vector([float(v) for v in loc.split(',')]); look = Vector([float(v) for v in look.split(',')])
    c = bpy.data.cameras.new(name); c.lens = float(lens); c.clip_start = .005; c.clip_end = 50
    o = bpy.data.objects.new(name, c); sc.collection.objects.link(o)
    o.location = loc; o.rotation_euler = (look - loc).to_track_quat('-Z', 'Y').to_euler()
    sc.camera = o
    sc.render.filepath = os.path.join(OUT, '%s_%s%s.png' % (TAG, name, '_clay' if CLAY else ''))
    bpy.ops.render.render(write_still=True)
    print('[3829] shot', sc.render.filepath, flush=True)
