"""Issue 2410 cloud quick bake proof: a stage 5 painted blend (tools/blender/r209/bake_sheet.py) at the battle camera (170) and
the closest camera (26), under the game's key and fill light (the paint_sheet.py rig), with the faction's look.gd READ lift put
on every map that is not authored (as godot/render/look.gd does), interiors hidden. A sandbox preview of the pixel size: the
real pilot sheet is the PC look bench with the V2 Godot look (tools/recipe/pilot_sheet.py).
usage: V/bin/python quick_cams.py CELL.blend OUT_DIR FACTION [samples=24] [close=x,y,z] [close_dist=4]
  close: a point in the recipe frame (the ship one unit long) for a third, close look at the same pitch (cue check, not a game
  camera); close_dist its distance in game units"""
import json, math, os, re, sys
from pathlib import Path
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
import bpy
from mathutils import Vector
from picture_provenance import stamp_file

blend, OUT, FAC = sys.argv[1:4]
kw = dict(x.split('=', 1) for x in sys.argv[4:] if '=' in x)
SAMP = int(kw.get('samples', 24))
bpy.ops.wm.open_mainfile(filepath=blend)
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
look = (ROOT / 'godot' / 'render' / 'look.gd').read_text(encoding='utf-8')
LIFT = float(re.search(r'"%s":\s*\{[^}]*"lift":\s*([0-9.]+)' % FAC, look).group(1))
sc.render.engine = 'CYCLES'; sc.cycles.samples = SAMP; sc.cycles.use_denoising = True
sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = 0.0
w = bpy.data.worlds.new('game'); sc.world = w; w.use_nodes = True; bg = w.node_tree.nodes['Background']
bg.inputs['Color'].default_value = (.86 * .5, .9 * .5, 1.0 * .5, 1)
lp = w.node_tree.nodes.new('ShaderNodeLightPath'); mx = w.node_tree.nodes.new('ShaderNodeMixShader')
bk = w.node_tree.nodes.new('ShaderNodeBackground'); bk.inputs['Color'].default_value = (.004, .004, .005, 1)
out = w.node_tree.nodes['World Output']
w.node_tree.links.new(lp.outputs['Is Camera Ray'], mx.inputs[0]); w.node_tree.links.new(bg.outputs[0], mx.inputs[1])
w.node_tree.links.new(bk.outputs[0], mx.inputs[2])
gl = w.node_tree.nodes.new('ShaderNodeMixShader'); w.node_tree.links.new(lp.outputs['Is Glossy Ray'], gl.inputs[0])
w.node_tree.links.new(mx.outputs[0], gl.inputs[1]); w.node_tree.links.new(bk.outputs[0], gl.inputs[2]); w.node_tree.links.new(gl.outputs[0], out.inputs[0])
for o in [o for o in sc.objects if o.type == 'LIGHT']: bpy.data.objects.remove(o)
for nm, dg, col, e in (('key', (-.45, -.70, -.55), (1, .96, .90), 2.0), ('fill', (.6, -.2, .75), (.55, .65, .85), .5)):
    d = Vector((dg[0], -dg[2], dg[1])).normalized()
    L = bpy.data.lights.new(nm, 'SUN'); L.energy = e * math.pi; L.color = col; L.angle = math.radians(1.5)
    o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o); o.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
lifted = []
for m in bpy.data.materials:
    if not m.get('p3_textured') or not m.use_nodes or m.get('authored_look') == 1: continue
    nt = m.node_tree; bs = nt.nodes.get('Principled BSDF')
    if bs is None or not bs.inputs['Base Color'].links: continue
    src = bs.inputs['Base Color'].links[0].from_socket
    mul = nt.nodes.new('ShaderNodeMix'); mul.data_type = 'RGBA'; mul.blend_type = 'MULTIPLY'; mul.inputs[0].default_value = 1
    nt.links.new(src, mul.inputs[6]); mul.inputs[7].default_value = (LIFT, LIFT, LIFT, 1); nt.links.new(mul.outputs[2], bs.inputs['Base Color'])
    lifted.append(m.name)
for o in sc.objects:
    if o.type == 'MESH' and o.get('role') == 'interior': o.hide_render = True
Lw = float(sc.get('r209_length_world', 0) or 0) or 1.0
shots = {}
views = [('cam170', 170.0, (640, 360), Vector()), ('cam26', 26.0, (1920, 1080), Vector())]
if 'close' in kw:
    views.append(('close', float(kw.get('close_dist', 4)), (1280, 720), Vector([float(v) for v in kw['close'].split(',')])))
for name, dist_g, res, tgt in views:
    b_ = 0.98; dist = dist_g / Lw
    c = bpy.data.cameras.new(name); o2 = bpy.data.objects.new(name, c); sc.collection.objects.link(o2)
    o2.location = tgt + Vector((0, -math.sin(b_) * dist, math.cos(b_) * dist)); o2.rotation_euler = (tgt - o2.location).to_track_quat('-Z', 'Y').to_euler()
    # camera_rig.gd fov 45 vertical on a 1920 x 1080 screen; cam170 is its middle 640 x 360 at true pixels, cam26 the whole
    # screen at true pixels
    c.sensor_fit = 'VERTICAL'
    c.angle_y = 2 * math.atan(math.tan(math.radians(22.5)) * (360 / 1080 if name == 'cam170' else 1.0))
    c.clip_start = min(.01, dist * .05); c.clip_end = dist * 3 + 2
    sc.camera = o2; sc.render.resolution_x, sc.render.resolution_y = res; sc.render.resolution_percentage = 100
    p = os.path.join(OUT, name + '.png'); sc.render.filepath = p; bpy.ops.render.render(write_still=True)
    stamp_file(p, 'paint proof', new_render=True); shots[name] = p; print('[2410] shot', name, flush=True)
json.dump(dict(shots=shots, lift=LIFT, lifted=lifted, samples=SAMP, length_world=Lw), open(os.path.join(OUT, 'quick_cams.json'), 'w'), indent=1)
