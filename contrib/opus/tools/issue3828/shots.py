# usage: blender -b X.blend -P shots.py -- OUT PREFIX view1,view2  (views: maw, side_s, top, stern, below, hero_s, or name=x,y,z:tx,ty,tz:lens)
import bpy, sys, os, math
from mathutils import Vector
a = sys.argv[sys.argv.index('--') + 1:]
OUT, PFX, VIEWS = a[0], a[1], a[2].split(';')
RES = int(a[3]) if len(a) > 3 else 900
SAMP = int(a[4]) if len(a) > 4 else 24
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 1.6
w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs['Color'].default_value = (.035, .037, .042, 1)
for nm, rot, e, ang in (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.0, 8), ('rim', (60, 0, -95), 2.2, 3)):
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
    o.rotation_euler = [math.radians(v) for v in rot]
for o in sc.objects:
    if o.type == 'MESH' and o.get('role') == 'interior': o.hide_render = False
PRESET = dict(side_s=((0, -3, 0), (0, 0, 0), 'O1.2'), top=((0, 0, 3), (0, 0, 0), 'O1.2'), below=((0, 0, -3), (0, 0, 0), 'O1.2'),
              hero_s=((1.22, -1.62, .8), (0, 0, -.01), 50), side=((0, 3, 0), (0, 0, 0), 'O1.2'))
for v in VIEWS:
    if '=' in v:
        nm, spec = v.split('=')
        p = spec.split(':'); loc = tuple(map(float, p[0].split(','))); look = tuple(map(float, p[1].split(','))); lens = p[2]
    else:
        nm = v; loc, look, lens = PRESET[v]
    c = bpy.data.cameras.new(nm); o = bpy.data.objects.new(nm, c); sc.collection.objects.link(o)
    o.location = loc; d = Vector(look) - Vector(loc); o.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    if str(lens).startswith('O'): c.type = 'ORTHO'; c.ortho_scale = float(str(lens)[1:])
    else: c.lens = float(lens)
    if nm == 'top': o.rotation_euler = (0, 0, math.radians(180))
    if nm == 'below': o.rotation_euler = (math.radians(180), 0, 0)
    c.clip_start = .005; c.clip_end = 50; sc.camera = o
    wide = str(lens).startswith('O')
    sc.render.resolution_x = RES * 2 if wide else RES; sc.render.resolution_y = RES
    sc.render.filepath = os.path.join(OUT, f'{PFX}_{nm}.png'); bpy.ops.render.render(write_still=True)
    print('SHOT', sc.render.filepath, flush=True)
