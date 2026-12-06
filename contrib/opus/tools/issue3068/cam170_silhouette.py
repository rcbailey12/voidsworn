# Issue 3068 (Neon gate 2, R554): the slice hulls' length at the battle camera, Blender against Godot.
#   blender -b --factory-startup --python-exit-code 1 -P cam170_silhouette.py -- SIL_DIR SHIPS_DIR [COMMIT]
# SIL_DIR holds godot/bench/slice_vigil_prism.gd --part silhouette's output (silhouette_godot.json and one white-on-black
# <CODE>_godot_c170.png per hull, the middle 640 x 360 of the game's 1920 x 1080 frame). For each hull this renders the
# installed glb (SHIPS_DIR/<CODE>/<CODE>.glb, the file the game loads) white on black with paint_sheet.py's cam170
# camera (tools/blender/build_sheets/paint_sheet.py: distance 170 / drawn length model units, pitch 0.98 from straight
# down, vertical fov 45 cut to 360 of 1080 rows; the drawn length from board_size.py, the game's size law read, never
# copied), then writes <CODE>_cam170_overlay.png (Blender red, Godot cyan, both white where they agree; the extents
# as thin lines) and silhouette_c170.json / .md with both lengths in pixels. Within 3 percent is Neon's bar, a target
# to measure: the script exits 0 whenever it measured, 1 only when it could not.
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


def extent(mask):
    """the columns and rows holding any pixel over half white; mask is rows x cols, row 0 at the top"""
    ys, xs = np.nonzero(mask > 0.5)
    if xs.size == 0:
        return dict(x0=0, y0=0, x1=-1, y1=-1, w=0, h=0)
    return dict(x0=int(xs.min()), y0=int(ys.min()), x1=int(xs.max()), y1=int(ys.max()),
                w=int(xs.max() - xs.min() + 1), h=int(ys.max() - ys.min() + 1))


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


def overlay(bm, gm, eb, eg, out_png):
    rgb = np.zeros((H, W, 3), dtype=np.float32)
    rgb[..., 0] = (bm > 0.5) * 1.0
    rgb[..., 1] = (gm > 0.5) * 0.9
    rgb[..., 2] = (gm > 0.5) * 0.9
    for e, col in ((eb, (1.0, 0.25, 0.25)), (eg, (0.25, 0.95, 0.95))):
        if e['w'] > 0:
            for x in (e['x0'], e['x1']):
                rgb[:, x, :] = np.maximum(rgb[:, x, :] * 0.5, np.array(col, dtype=np.float32) * 0.8)
    img = bpy.data.images.new('overlay', W, H, alpha=True)
    rgba = np.concatenate([rgb, np.ones((H, W, 1), dtype=np.float32)], axis=2)[::-1]
    img.pixels[:] = rgba.ravel()
    img.filepath_raw = out_png
    img.file_format = 'PNG'
    img.save()
    bpy.data.images.remove(img)


def main():
    gj = json.load(open(os.path.join(SIL, 'silhouette_godot.json'), encoding='utf-8'))
    rows, bad = [], []
    for s in gj.get('ships', []):
        code, cls = s['code'], s.get('cls', '')
        glb = os.path.join(SHIPS, code, code + '.glb')
        gmask = os.path.join(SIL, s['mask'])
        if not os.path.isfile(glb) or not os.path.isfile(gmask):
            bad.append('%s: missing %s' % (code, glb if not os.path.isfile(glb) else gmask)); continue
        drawn = board_size.drawn_length(float(s['class_length']), cls)
        bpng = os.path.join(SIL, '%s_blender_cam170.png' % code)
        info = blender_mask(glb, drawn, bpng)
        if info is None or not os.path.isfile(bpng):
            bad.append('%s: Blender drew nothing' % code); continue
        bm, gm = load_mask(bpng), load_mask(gmask)
        eb, eg = extent(bm), extent(gm)
        if eb['w'] == 0 or eg['w'] == 0:
            bad.append('%s: an empty silhouette (Blender %d px, Godot %d px)' % (code, eb['w'], eg['w'])); continue
        overlay(bm, gm, eb, eg, os.path.join(SIL, '%s_cam170_overlay.png' % code))
        pct = (eb['w'] - eg['w']) / float(eg['w']) * 100.0
        rows.append(dict(code=code, cls=cls, class_length=s['class_length'], drawn_blender=round(drawn, 4),
                         drawn_godot=s.get('drawn_length'), blender_px=eb['w'], godot_px=eg['w'], diff_pct=round(pct, 2),
                         blender_h_px=eb['h'], godot_h_px=eg['h'], within_bar=abs(pct) <= BAR_PCT,
                         overlay='%s_cam170_overlay.png' % code, blender=info))
        print('[cam170] %s: Blender %d px, Godot %d px long (%+.2f%%)' % (code, eb['w'], eg['w'], pct))
    rep = dict(commit=COMMIT, bar_pct=BAR_PCT, blender=bpy.app.version_string, ships=rows, problems=bad,
               about='Neon gate 2: Blender cam170 silhouette length within 3 percent of Godot c170. A target to measure.')
    json.dump(rep, open(os.path.join(SIL, 'silhouette_c170.json'), 'w', encoding='utf-8'), indent=1)
    md = ['# Camera 170 silhouette length, Blender vs Godot (issue 3068), commit %s' % COMMIT[:12], '',
          'Blender %s renders the installed glb with paint_sheet.py cam170; Godot draws the built ship view at camera 170. '
          'Both are the middle 640 x 360 of a 1920 x 1080 frame, never scaled. Bar: within %.0f%% (Neon gate 2), a target.'
          % (bpy.app.version_string, BAR_PCT), '',
          '| Hull | Class | Drawn length (Blender rule / Godot) | Blender px | Godot px | Difference | Within 3% |', '|---|---|---|---|---|---|---|']
    for r in rows:
        md.append('| %s | %s | %.2f / %s | %d | %d | %+.2f%% | %s |' % (r['code'], r['cls'], r['drawn_blender'], r['drawn_godot'],
                  r['blender_px'], r['godot_px'], r['diff_pct'], 'yes' if r['within_bar'] else 'no'))
    if bad:
        md += ['', 'Not measured: ' + '; '.join(bad)]
    md += ['', 'Overlays: <CODE>_cam170_overlay.png (red Blender, cyan Godot, white both; lines at each length\'s ends).']
    open(os.path.join(SIL, 'silhouette_c170.md'), 'w', encoding='utf-8').write('\n'.join(md) + '\n')
    return 0 if rows and not bad else 1


sys.exit(main())
