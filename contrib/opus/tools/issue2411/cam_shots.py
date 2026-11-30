# Issue 2411: camera 170 and camera 26 stills of a built blend, for the before and after triangle diet pictures. The game
# camera (godot/render/camera_rig.gd): 45 degree vertical lens at 1080p, b 0.98 rad from straight up (34 degrees above the
# board), orbit radius 170 (home) or 26 (closest). Each still is cropped round the ship at the game's own pixel scale, so the
# ship is as many pixels long as in the game. Cycles CPU, the build's own (unbaked) materials, one sun and a grey sky.
# usage: blender -b CELL.blend -P cam_shots.py -- OUT_PREFIX LENGTH_WORLD [azimuth_deg]
import bpy, math, sys
from mathutils import Vector
a = sys.argv[sys.argv.index('--') + 1:]; out = a[0]; Lw = float(a[1]); az = math.radians(float(a[2]) if len(a) > 2 else 120.0)
sc = bpy.context.scene
for o in list(sc.objects):
    if o.type in ('CAMERA', 'LIGHT'):
        bpy.data.objects.remove(o)
for c in bpy.data.collections:
    if c.name.endswith('_inside'):
        c.hide_render = True
meshes = [o for o in sc.objects if o.type == 'MESH' and not o.hide_render]
pts = [o.matrix_world @ Vector(b) for o in meshes for b in o.bound_box]
lo = Vector([min(p[i] for p in pts) for i in range(3)]); hi = Vector([max(p[i] for p in pts) for i in range(3)])
ctr = (lo + hi) / 2; s = (hi.x - lo.x) / Lw                     # model units per game unit
el = math.pi / 2 - 0.98
sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN')); sc.collection.objects.link(sun)
sun.data.energy = 3.0; sun.rotation_euler = (math.radians(40), 0, math.radians(30))
w = sc.world or bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
w.node_tree.nodes['Background'].inputs[0].default_value = (0.05, 0.055, 0.06, 1); w.node_tree.nodes['Background'].inputs[1].default_value = 1.0
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 24; sc.cycles.use_denoising = False
sc.render.film_transparent = False; sc.view_settings.view_transform = 'Standard'
px26 = Lw / (2 * 26.0 * math.tan(math.radians(22.5))) * 1080    # the ship's length in pixels at camera 26
w26 = max(720, int(px26 * 1.25) // 8 * 8)
for r, wpx, hpx, tag in ((170.0, 360, 200, 'c170'), (26.0, w26, 420 if w26 <= 720 else 480, 'c26')):
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
    d = Vector((math.cos(el) * math.cos(az), math.cos(el) * math.sin(az), math.sin(el)))
    cam.location = ctr + d * r * s
    cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    cam.data.sensor_fit = 'VERTICAL'; cam.data.angle = 2 * math.atan(hpx / 1080 * math.tan(math.radians(22.5)))
    cam.data.clip_end = r * s * 4
    sc.render.resolution_x, sc.render.resolution_y = wpx, hpx; sc.render.resolution_percentage = 100
    sc.render.filepath = f'{out}_{tag}.png'; bpy.ops.render.render(write_still=True)
    bpy.data.objects.remove(cam)
print('[shots] done', out, flush=True)
