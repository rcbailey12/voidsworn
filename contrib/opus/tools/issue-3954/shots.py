# Issue 3954 proof renders (Cycles on the GPU) of a Hullbreaker blend, in the sheet's world units (+X bow, +Y port, +Z up).
# Works on a baked stage 5 blend (its own baked materials) and, with PREVIEW=1, on an unbaked sheet build (flat zone tones,
# iteration only). Coordinates are given in sheet world units; a blend normalised to length 1 is scaled by LENGTH.
# usage: blender -b X.blend -P shots.py -- OUT PREFIX LENGTH VIEWS [RES] [SAMPLES]
# VIEWS ';'-separated name=cx,cy,cz:dx,dy,dz:size[:persp_deg] (d points from the centre toward the camera; size = ortho
# width in world units, or with persp_deg a perspective camera at distance size)
import bpy, sys, os, math
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.join(_os.environ.get('REPO_ROOT', _os.getcwd()), 'tools', 'blender', 'r209'))
from cycles_devices import configure_cycles_device
from mathutils import Vector, Matrix
a = sys.argv[sys.argv.index('--') + 1:]
OUT, PFX, LENGTH, VIEWS = a[0], a[1], float(a[2]), [v for v in a[3].split(';') if v]
RES = int(a[4]) if len(a) > 4 else 720
SAMP = int(a[5]) if len(a) > 5 else 32
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True; configure_cycles_device(sc)  # OptiX on the RTX 5080 (Board, Dec 14 2026)
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 0.0
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.02, .021, .026, 1)
w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
for o in [o for o in sc.objects if o.type in ('LIGHT', 'CAMERA')]:
    bpy.data.objects.remove(o)
for nm, rot, e, ang in (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.0, 8), ('rim', (60, 0, -95), 2.0, 3), ('under', (200, 0, 30), 0.6, 10)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
    o.rotation_euler = [math.radians(v) for v in rot]
if os.environ.get('PREVIEW'):
    TONE = dict(soot=(.05, .042, .038, .7), soot2=(.035, .03, .028, .75), iron=(.09, .075, .065, .45), steel=(.14, .13, .12, .35),
                rust=(.30, .06, .03, .7), blood=(.2, .03, .025, .7), pale=(.32, .30, .28, .6), violet=(.12, .06, .25, .6),
                dark=(.015, .013, .012, .8), dish=(.35, .33, .31, .5), warhead=(.25, .05, .03, .5))
    for m in bpy.data.materials:
        if not m.use_nodes: continue
        b = m.node_tree.nodes.get('Principled BSDF')
        if b is None: continue
        nm = m.name.split('.')[0]
        if nm in ('light', 'glow', 'ember', 'lamp') or nm.startswith('slit'):
            b.inputs['Base Color'].default_value = (.02, .005, .004, 1)
            b.inputs['Emission Color'].default_value = (.55, .02, .01, 1); b.inputs['Emission Strength'].default_value = 1.4
        else:
            t = TONE.get(nm, (.08, .07, .06, .6))
            b.inputs['Base Color'].default_value = (*t[:3], 1); b.inputs['Roughness'].default_value = t[3]
            b.inputs['Metallic'].default_value = .3 if nm in ('iron', 'steel') else 0.0
mesh = [o for o in sc.objects if o.type == 'MESH' and not o.get('inside')]
xs = [(o.matrix_world @ Vector(c)).x for o in mesh for c in o.bound_box]
k = 1.0 / LENGTH if (max(xs) - min(xs)) < 2.0 else 1.0       # a stage 5 blend is normalised to length 1
for v in VIEWS:
    nm, spec = v.split('=')
    p = spec.split(':'); c = Vector(tuple(map(float, p[0].split(',')))) * k; d = Vector(tuple(map(float, p[1].split(',')))).normalized()
    sz = float(p[2]) * k; persp = float(p[3]) if len(p) > 3 else 0.0
    cam = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, cam); sc.collection.objects.link(o)
    o.location = c + d * (sz if persp else 60 * k)
    f = -d; r = f.cross(Vector((0, 0, 1)))
    if r.length < 1e-3: r = Vector((-1, 0, 0))
    r.normalize(); u = r.cross(f)
    o.rotation_euler = Matrix((r, u, -f)).transposed().to_euler()
    if persp:
        cam.type = 'PERSP'; cam.angle = math.radians(persp)
    else:
        cam.type = 'ORTHO'; cam.ortho_scale = sz
    cam.clip_start = 0.001; cam.clip_end = 200; sc.camera = o
    sc.render.resolution_x = RES; sc.render.resolution_y = RES
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
