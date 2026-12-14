# Issue 3864 run 3: fixed-camera renders of a painted stage 5 blend (the recipe's 1.0-long frame) for before/after crops.
# Not the game camera: one sun, one fill, a dark world, Cycles (OptiX when present). Same cameras every run.
# usage: blender -b JOB/CELL.blend -P render_views.py -- OUT_PREFIX [SAMPLES]      writes OUT_PREFIX_<view>.png at 1280 x 720
import math, os, sys, bpy
from mathutils import Vector
a = sys.argv[sys.argv.index('--') + 1:]
out = a[0]; samples = int(a[1]) if len(a) > 1 else 48
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = samples; sc.cycles.use_denoising = True
sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = 1280, 720, 100
try:
    p = bpy.context.preferences.addons['cycles'].preferences
    for be in ('OPTIX', 'CUDA'):
        try:
            p.compute_device_type = be; p.refresh_devices()
        except Exception:
            continue
        if any(d.type == be for d in p.devices):
            for d in p.devices: d.use = d.type == be
            sc.cycles.device = 'GPU'; break
except Exception:
    pass
sc.view_settings.view_transform = 'Standard'
for o in list(bpy.data.objects):
    if o.type in ('LIGHT', 'CAMERA'):
        bpy.data.objects.remove(o)
w = bpy.data.worlds.new('rv'); w.use_nodes = True; w.node_tree.nodes['Background'].inputs[0].default_value = (0.05, 0.055, 0.065, 1)
w.node_tree.nodes['Background'].inputs[1].default_value = 1.0; sc.world = w
for o in bpy.data.objects:      # insides stay hidden, as in game
    if o.get('role') == 'interior':
        o.hide_render = True


def light(name, rot, e):
    d = bpy.data.lights.new(name, 'SUN'); d.energy = e; d.angle = math.radians(2)
    o = bpy.data.objects.new(name, d); sc.collection.objects.link(o); o.rotation_euler = [math.radians(v) for v in rot]


light('key', (50, 0, 35), 6.0); light('fill', (120, 0, 215), 1.5)
cd = bpy.data.cameras.new('rv'); cam = bpy.data.objects.new('rv', cd); sc.collection.objects.link(cam); sc.camera = cam
VIEWS = {   # name: (camera position, look-at, lens mm) in the 1.0-long frame (+X the lens, +Y port, +Z up)
    'hero': ((0.95, 0.85, 0.55), (0.0, 0.0, 0.0), 50),
    'dorsal': ((0.36, 0.30, 0.30), (0.02, 0.06, 0.05), 40),
    'below': ((0.30, 0.42, -0.30), (-0.05, 0.12, -0.02), 40),
    'flank': ((-0.12, 0.62, 0.02), (-0.12, 0.14, 0.0), 50),
    'lensblock': ((0.30, 0.30, 0.16), (0.16, 0.10, 0.06), 45),
}
for name, (pos, at, lens) in VIEWS.items():
    cam.location = Vector(pos); cd.lens = lens
    cam.rotation_euler = (Vector(at) - Vector(pos)).to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = os.path.abspath('%s_%s.png' % (out, name))
    bpy.ops.render.render(write_still=True)
    print('RENDERED', sc.render.filepath)
