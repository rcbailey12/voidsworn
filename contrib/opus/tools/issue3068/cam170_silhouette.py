# Issue 3068 (Neon gate 2, R554): the slice hulls' length at the battle camera, Blender against Godot.
#   blender -b --factory-startup --python-exit-code 1 -P cam170_silhouette.py -- SIL_DIR SHIPS_DIR [COMMIT]
# SIL_DIR holds godot/bench/slice_vigil_prism.gd --part silhouette's output (silhouette_godot.json naming each hull's
# code, class and class length). For each hull this renders the installed glb (SHIPS_DIR/<CODE>/<CODE>.glb, the file the
# game loads) white on black with paint_sheet.py's cam170 camera (tools/blender/build_sheets/paint_sheet.py: distance
# 170 / drawn length model units, pitch 0.98 from straight down, vertical fov 45 cut to 360 of 1080 rows; the drawn
# length from board_size.py, the game's size law read, never copied) and writes <CODE>_blender_cam170.mask (raw bytes,
# one a pixel, 255 lit, rows top first: the same format as Godot's) and silhouette_blender.json. Nothing here is a
# review picture: slice_vigil_prism.gd --part silhouette_overlay measures both masks and writes the stamped overlay and
# the lengths (Artoo on dd96ca70: never measure a stamped picture). Exit 0 when every hull rendered, 1 otherwise.
import bpy, json, math, os, sys
import numpy as np
from mathutils import Vector

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
if len(argv) < 2:
    print('usage: blender -b -P cam170_silhouette.py -- SIL_DIR SHIPS_DIR [COMMIT]'); sys.exit(1)
SIL, SHIPS = argv[0], argv[1]
COMMIT = argv[2] if len(argv) > 2 else ''
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools', 'blender', 'build_sheets'))
import board_size  # noqa: E402

W, H = 640, 360
PITCH = 0.98
BAR_PCT = 3.0


def load_mask(path):
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape(h, w, img.channels)
    bpy.data.images.remove(img)
    lum = px[..., :3].mean(axis=2)
    return lum[::-1]   # Blender keeps the bottom row first


def blender_mask(glb, drawn, out_png):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    bpy.ops.import_scene.gltf(filepath=glb)
    meshes = [o for o in sc.objects if o.type == 'MESH']
    if not meshes:
        return None
    dg = bpy.context.evaluated_depsgraph_get()
    pts = []
    for o in meshes:
        ev = o.evaluated_get(dg)
        pts += [ev.matrix_world @ v.co for v in ev.data.vertices]
    lo = np.min(np.array(pts), axis=0)
    hi = np.max(np.array(pts), axis=0)
    ctr = (lo + hi) / 2.0
    size = hi - lo
    # broadside: the long axis across the screen (the glb's bow is +X; a ship stored the other way is turned)
    root = bpy.data.objects.new('slice_root', None)
    sc.collection.objects.link(root)
    for o in list(sc.objects):
        if o.parent is None and o is not root:
            o.parent = root
    root.location = (-ctr[0], -ctr[1], -ctr[2])
    if size[1] > size[0]:
        root.rotation_euler = (0.0, 0.0, math.pi / 2.0)
        root.location = (ctr[1], -ctr[0], -ctr[2])
    # white emission on black, Cycles on the CPU (no GPU or display needed; 16 samples a pixel, coverage over a half)
    white = bpy.data.materials.new('white')
    white.use_nodes = True
    nt = white.node_tree
    nt.nodes.clear()
    em = nt.nodes.new('ShaderNodeEmission')
    em.inputs['Color'].default_value = (1.0, 1.0, 1.0, 1.0)
    em.inputs['Strength'].default_value = 1.0
    mo = nt.nodes.new('ShaderNodeOutputMaterial')
    nt.links.new(em.outputs['Emission'], mo.inputs['Surface'])
    for o in meshes:
        o.data.materials.clear()
        o.data.materials.append(white)
    # paint_sheet.py cam170: 170 / drawn length model units off (the recipe model is length one), pitch measured from
    # straight down as camera_rig.gd's _cb
    dist = 170.0 / drawn
    c = bpy.data.cameras.new('cam170')
    cam = bpy.data.objects.new('cam170', c)
    sc.collection.objects.link(cam)
    cam.location = (0.0, -math.sin(PITCH) * dist, math.cos(PITCH) * dist)
    cam.rotation_euler = (-Vector(cam.location)).to_track_quat('-Z', 'Y').to_euler()
    c.sensor_fit = 'VERTICAL'
    c.angle_y = 2 * math.atan(math.tan(math.radians(22.5)) * 360 / 1080)
    c.clip_start = .001
    c.clip_end = dist * 3
    sc.camera = cam
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 16
    sc.cycles.use_denoising = False
    sc.cycles.pixel_filter_type = 'BOX'
    sc.cycles.filter_width = 1.0
    sc.cycles.seed = 3068
    if sc.world is None:
        sc.world = bpy.data.worlds.new('black')
    sc.world.use_nodes = False
    sc.world.color = (0.0, 0.0, 0.0)
    sc.view_settings.view_transform = 'Standard'
    sc.render.film_transparent = False
    sc.render.resolution_x, sc.render.resolution_y, sc.render.resolution_percentage = W, H, 100
    sc.render.image_settings.file_format = 'PNG'
    sc.render.image_settings.color_mode = 'RGB'
    sc.render.filepath = out_png
    bpy.ops.render.render(write_still=True)
    return dict(dist_model_units=dist, model_size=[float(v) for v in size], meshes=len(meshes))


def main():
    import tempfile
    gj = json.load(open(os.path.join(SIL, 'silhouette_godot.json'), encoding='utf-8'))
    ships, bad = [], []
    tmp = tempfile.mkdtemp(prefix='cam170_')
    for s in gj.get('ships', []):
        code, cls = s['code'], s.get('cls', '')
        glb = os.path.join(SHIPS, code, code + '.glb')
        if not os.path.isfile(glb):
            bad.append('%s: no %s' % (code, glb)); continue
        drawn = board_size.drawn_length(float(s['class_length']), cls)
        render = os.path.join(tmp, code + '.png')
        info = blender_mask(glb, drawn, render)
        if info is None or not os.path.isfile(render):
            bad.append('%s: Blender drew nothing' % code); continue
        m = load_mask(render)
        if m.shape != (H, W):
            bad.append('%s: render is %s, not %dx%d' % (code, str(m.shape), W, H)); continue
        name = '%s_blender_cam170.mask' % code
        ((m > 0.5).astype(np.uint8) * 255).tofile(os.path.join(SIL, name))
        os.remove(render)
        ships.append(dict(code=code, cls=cls, class_length=s['class_length'], drawn_length=round(drawn, 4), mask=name, **info))
        print('[cam170] %s: rendered at drawn length %.3f' % (code, drawn))
    os.rmdir(tmp) if not os.listdir(tmp) else None
    json.dump(dict(commit=COMMIT, bar_pct=BAR_PCT, blender=bpy.app.version_string, ships=ships, problems=bad,
                   mask_format='raw bytes, one a pixel (255 lit, 0 empty), rows top first, %dx%d' % (W, H)),
              open(os.path.join(SIL, 'silhouette_blender.json'), 'w', encoding='utf-8'), indent=1)
    return 0 if ships and not bad else 1


sys.exit(main())
