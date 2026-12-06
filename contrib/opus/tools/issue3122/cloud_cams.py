# Cloud direction shots of painted stage 5 blends at the battle cameras (issue 3122).
# Not the game's renderer: Cycles CPU, one key sun and a dim fill, for a same-box family check before the PC pilot.
# usage: python cloud_cams.py OUT.png DIST LABEL BLEND:LENGTH [BLEND:LENGTH ...]
#   DIST: the battle camera distance in world units (26 or 170); the ships stand side by side, bows to +X, at game length.
import math
import sys

import bpy
from mathutils import Vector

out, dist, label = sys.argv[1], float(sys.argv[2]), sys.argv[3]
ships = [(a.rsplit(':', 1)[0], float(a.rsplit(':', 1)[1])) for a in sys.argv[4:]]

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.device = 'CPU'
scene.cycles.samples = 48
import os
scale = float(os.environ.get('CAM_SCALE', '1'))
scene.render.resolution_x, scene.render.resolution_y = int(1600 * scale), int(900 * scale)
scene.view_settings.view_transform = 'AgX'
world = bpy.data.worlds.new('w')
world.use_nodes = True
world.node_tree.nodes['Background'].inputs[0].default_value = (0.004, 0.005, 0.008, 1)
scene.world = world

cursor = 0.0
centres = []
for path, length in ships:
    with bpy.data.libraries.load(path, link=False) as (src, dst):
        dst.objects = list(src.objects)
    every = [o for o in dst.objects if o is not None and not o.hide_render and o.type in ('MESH', 'EMPTY')]
    group = [o for o in every if o.type == 'MESH']
    # The painted blend is normalised to length 1 (the build contract); scale it to the game length.
    # Turrets hang under empties, so only true roots move and scale.
    roots = [o for o in every if o.parent is None]
    for o in every:
        scene.collection.objects.link(o)
    for o in roots:
        o.location = o.location * length
        o.scale = o.scale * length
    bpy.context.view_layer.update()
    ys = [(o.matrix_world @ Vector(c)).y for o in group for c in o.bound_box]
    shift = cursor - min(ys)
    for o in roots:
        o.location.y += shift
    centres.append(shift + (min(ys) + max(ys)) / 2)
    cursor = shift + max(ys) + 1.5

mid = sum(centres) / len(centres)
# Godot battle camera: elevation about 34 degrees (look_bench), 45 degree fov, looking at the group centre.
elev = math.atan2(0.557, 0.83)
cam_data = bpy.data.cameras.new('cam')
cam_data.angle = math.radians(45)
cam = bpy.data.objects.new('cam', cam_data)
scene.collection.objects.link(cam)
target = Vector((0, mid, 0))
cam.location = target + Vector((math.cos(elev) * dist * 0.55, -math.cos(elev) * dist * 0.84, math.sin(elev) * dist))
cam.rotation_euler = (target - cam.location).to_track_quat('-Z', 'Y').to_euler()
scene.camera = cam

for name, energy, rot in (('key', 4.0, (math.radians(50), 0, math.radians(-35))),
                          ('fill', 0.6, (math.radians(-60), 0, math.radians(150)))):
    light = bpy.data.lights.new(name, 'SUN')
    light.energy = energy
    light.angle = math.radians(1.5)
    ob = bpy.data.objects.new(name, light)
    ob.rotation_euler = rot
    scene.collection.objects.link(ob)

scene.render.filepath = out
bpy.ops.render.render(write_still=True)
print('WROTE', out, label)
