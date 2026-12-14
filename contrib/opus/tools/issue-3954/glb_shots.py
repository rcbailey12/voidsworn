# Issue 3954 proof renders of an exported ship GLB (the game asset: baked base, ORM, normal and glow emission maps), Cycles on the GPU.
# BEFORE is the production fixed_1213_corsair5 GLB (86c761ac, the bake Neon and Ryan reviewed); AFTER is this branch's
# preflight export (bake_sheet 4096, 4 samples, export7). Both go through the same glTF import, lights and cameras.
# usage: blender -b --factory-startup -P glb_shots.py -- SHIP.glb OUT PREFIX LENGTH VIEWS [RES] [SAMPLES]
# (the GLB is normalised to length 1; LENGTH scales it back to the sheet's world units)
# VIEWS ';'-separated name=cx,cy,cz:dx,dy,dz:size[:persp_deg] in sheet world units (+X bow, +Y port, +Z up); d points from the
# centre toward the camera; size = ortho width, or with persp_deg the camera distance. RES may be WxH.
import bpy, sys, os, math
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.join(_os.environ.get('REPO_ROOT', _os.getcwd()), 'tools', 'blender', 'r209'))
from cycles_devices import configure_cycles_device
from mathutils import Vector, Matrix
a = sys.argv[sys.argv.index('--') + 1:]
GLB, OUT, PFX, LENGTH, VIEWS = a[0], a[1], a[2], float(a[3]), [v for v in a[4].split(';') if v]
RES = a[5] if len(a) > 5 else '720'
RW, RH = (map(int, RES.split('x')) if 'x' in RES else (int(RES), int(RES)))
SAMP = int(a[6]) if len(a) > 6 else 48
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=GLB)
for o in [o for o in bpy.data.objects if o.parent is None]:
    o.scale = o.scale * LENGTH; o.location = o.location * LENGTH
bpy.context.view_layer.update()
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True; configure_cycles_device(sc)  # OptiX on the RTX 5080 (Board, Dec 14 2026)
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 0.0
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.012, .012, .018, 1)
w.node_tree.nodes['Background'].inputs['Strength'].default_value = 1.0
# one fixed rig for every shot: a warm key from above port-aft, a cool fill, a rim and a faint under light
for nm, rot, e, ang, col in (('key', (50, 0, 140), 4.5, 2, (1, .96, .9)), ('fill', (115, 0, -40), 1.0, 8, (.8, .85, 1)),
                             ('rim', (60, 0, -95), 2.0, 3, (1, 1, 1)), ('under', (200, 0, 30), 0.5, 10, (1, 1, 1))):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); L.color = col
    o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o); o.rotation_euler = [math.radians(v) for v in rot]
for v in VIEWS:
    nm, spec = v.split('=')
    p = spec.split(':'); c = Vector(tuple(map(float, p[0].split(',')))); d = Vector(tuple(map(float, p[1].split(',')))).normalized()
    sz = float(p[2]); persp = float(p[3]) if len(p) > 3 else 0.0
    cam = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, cam); sc.collection.objects.link(o)
    o.location = c + d * (sz if persp else 80)
    f = -d; r = f.cross(Vector((0, 0, 1)))
    if r.length < 1e-3: r = Vector((-1, 0, 0))
    r.normalize(); u = r.cross(f)
    o.rotation_euler = Matrix((r, u, -f)).transposed().to_euler()
    if persp:
        cam.type = 'PERSP'; cam.angle = math.radians(persp)
    else:
        cam.type = 'ORTHO'; cam.ortho_scale = sz
    cam.clip_start = 0.01; cam.clip_end = 300; sc.camera = o
    sc.render.resolution_x = RW; sc.render.resolution_y = RH
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
