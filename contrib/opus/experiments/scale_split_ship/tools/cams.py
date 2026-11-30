"""Issue 2418 scale-split experiment: the render loop every agent uses. Opens a baked V16_37 blend (run_variant.sh) and renders
the 2410 quick_cams views under the same game key and fill light (contrib/opus/tools/issue2410/quick_cams.py, copied rig):
camera 170 (the middle 640 x 360 of the screen at true pixels) and camera 26 (the whole 1920 x 1080 screen), plus close views
per part family at the same 34 degree pitch, nearer than camera 26 (a part check, not a game camera).
usage: V/bin/python cams.py CELL.blend OUT_DIR VIEWS [samples=16] [views=extra.json]
  VIEWS: comma list of view names, or a family name (form, guns, engines, windows, seams, markings, all)"""
import json, math, os, re, sys
from pathlib import Path
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[5]
import bpy
from mathutils import Vector

blend, OUT, VIEWS = sys.argv[1:4]
kw = dict(x.split('=', 1) for x in sys.argv[4:] if '=' in x)
SAMP = int(kw.get('samples', 16))
bpy.ops.wm.open_mainfile(filepath=blend)
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene
look = (ROOT / 'godot' / 'render' / 'look.gd').read_text(encoding='utf-8')
LIFT = float(re.search(r'"voidsworn":\s*\{[^}]*"lift":\s*([0-9.]+)', look).group(1))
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
for m in bpy.data.materials:      # the look.gd READ lift on maps that are not authored (none on the Sunward stack since 2410)
    if not m.get('p3_textured') or not m.use_nodes or m.get('authored_look') == 1: continue
    nt = m.node_tree; bs = nt.nodes.get('Principled BSDF')
    if bs is None or not bs.inputs['Base Color'].links: continue
    src = bs.inputs['Base Color'].links[0].from_socket
    mul = nt.nodes.new('ShaderNodeMix'); mul.data_type = 'RGBA'; mul.blend_type = 'MULTIPLY'; mul.inputs[0].default_value = 1
    nt.links.new(src, mul.inputs[6]); mul.inputs[7].default_value = (LIFT, LIFT, LIFT, 1); nt.links.new(mul.outputs[2], bs.inputs['Base Color'])
for o in sc.objects:
    if o.type == 'MESH' and o.get('role') == 'interior': o.hide_render = True
Lw = float(sc.get('r209_length_world', 0) or 0) or 1.0


def centre(prefix):
    pts = [o.matrix_world @ Vector(c) for o in sc.objects if o.type == 'MESH' and o.name.split('_')[0] == prefix for c in o.bound_box]
    return Vector([(min(p[i] for p in pts) + max(p[i] for p in pts)) / 2 for i in range(3)])


# (target: a part prefix or an (x, y, z) in the recipe frame, distance in game units, side: -1 starboard / +1 port / 0 above,
#  pitch from vertical in radians, yaw offset along the hull in radians)
B = 0.98
V = dict(
    gun_casemate=('S2', 2.2, -1, B, 0.0), gun_battery=('S3', 4.5, -1, B, 0.35), gun_lance=('L1', 4.0, -1, B, 0.6),
    eng_bells=('E2', 3.2, -1, 1.2, -1.0), eng_spires=('R3', 4.0, -1, B, 0.2), eng_thruster=('Q2s', 1.6, -1, B, 0.3),
    win_gallery=('G1s', 1.6, -1, 1.2, 0.2), win_bridge=('W2', 1.4, -1, 1.15, 1.1), win_lamps=('L5s', 1.4, -1, B, 0.3),
    seam_deck=((0.06, 0.0, 0.06), 3.0, 0, 0.35, 0.0), seam_flank=((0.08, -0.1, 0.0), 2.6, -1, B, 0.0),
    seam_hatch=('HB1', 1.4, -1, 0.7, 0.4), seam_belly=((0.05, 0.0, -0.08), 3.0, -1, 2.4, 0.0),
    mark_number=((0.27, -0.1, 0.02), 2.4, -1, 1.2, 0.0), mark_deck=((0.0, -0.11, 0.01), 2.4, -1, 1.2, 0.0),
    mark_spine=((0.15, 0.0, 0.07), 3.0, 0, 0.45, 0.0),
)
if 'views' in kw:     # an agent's own extra views: a json {name: [target prefix or [x, y, z], dist, side, pitch, yaw]}
    V.update({k: (v[0] if isinstance(v[0], str) else tuple(v[0]), *v[1:]) for k, v in json.load(open(kw['views'])).items()})
FAM = dict(form=[], guns=['gun_casemate', 'gun_battery', 'gun_lance'], engines=['eng_bells', 'eng_spires', 'eng_thruster'],
           windows=['win_gallery', 'win_bridge', 'win_lamps'], seams=['seam_deck', 'seam_flank', 'seam_hatch', 'seam_belly'],
           markings=['mark_number', 'mark_deck', 'mark_spine'])
FAM['all'] = [v for k in ('guns', 'engines', 'windows', 'seams', 'markings') for v in FAM[k]]
names = ['cam170', 'cam26'] + (FAM[VIEWS] if VIEWS in FAM else [v for v in VIEWS.split(',') if v not in ('cam170', 'cam26')])
if VIEWS not in FAM and 'cam170' not in VIEWS.split(','): names.remove('cam170')
if VIEWS not in FAM and 'cam26' not in VIEWS.split(','): names.remove('cam26')
shots = {}
for name in names:
    if name in ('cam170', 'cam26'):
        tgt = Vector(); dist = (170.0 if name == 'cam170' else 26.0) / Lw; pitch = B; side = -1; yaw = 0.0
        res = (640, 360) if name == 'cam170' else (1920, 1080)
    else:
        t, dg, side, pitch, yaw = V[name]; tgt = centre(t) if isinstance(t, str) else Vector(t); dist = dg / Lw; res = (1280, 720)
    if side == 0:
        off = Vector((-math.sin(pitch) * dist, 0, math.cos(pitch) * dist))
    else:
        off = Vector((math.sin(yaw) * math.sin(pitch) * dist, side * math.cos(yaw) * math.sin(pitch) * dist, math.cos(pitch) * dist))
    c = bpy.data.cameras.new(name); o2 = bpy.data.objects.new(name, c); sc.collection.objects.link(o2)
    o2.location = tgt + off; o2.rotation_euler = (tgt - o2.location).to_track_quat('-Z', 'Y').to_euler()
    c.sensor_fit = 'VERTICAL'
    c.angle_y = 2 * math.atan(math.tan(math.radians(22.5)) * (360 / 1080 if name == 'cam170' else 1.0))
    c.clip_start = min(.005, dist * .05); c.clip_end = dist * 3 + 2
    sc.camera = o2; sc.render.resolution_x, sc.render.resolution_y = res; sc.render.resolution_percentage = 100
    p = os.path.join(OUT, name + '.png'); sc.render.filepath = p; bpy.ops.render.render(write_still=True)
    shots[name] = p; print('[2418] shot', name, flush=True)
json.dump(dict(shots=shots, samples=SAMP), open(os.path.join(OUT, 'cams.json'), 'w'), indent=1)
