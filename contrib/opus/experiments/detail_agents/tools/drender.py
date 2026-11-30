# Issue 2437 (R486): the detail agents' fixed views, rendered in cloud Blender (pip bpy 4.5, Cycles CPU) from a blend made by
# dbuild.py. Every view is the same for "before" and "after", so a pair compares like with like.
# usage: V/bin/python drender.py <blend> <outdir> <family> <revision label> [samples=24]
#   family: guns | engines | windows | seams | insides | wrecks | fittings | game | all
# Writes <code>_<family>_<view>.jpg, each 1280 x 720 with a caption bar naming the ship code, the view, the revision and the
# stage (cloud direction check, blockout materials: not painted, not in the game). "game" renders the battle camera at
# distance 170 (true pixels and 2x) and 26, at the game's 45 degree vertical field of view and 34 degree pitch
# (godot/render/camera_rig.gd), from the port beam.
import sys, os, json, math
import bpy
from mathutils import Vector, Matrix

args = [a for a in sys.argv[1:] if '=' not in a]
opts = dict(a.split('=', 1) for a in sys.argv[1:] if '=' in a)
BLEND, OUT, FAMILY, REV = args[0], args[1], args[2], args[3]
SAMPLES = int(opts.get('samples', 24))
os.makedirs(OUT, exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=BLEND)
sc = bpy.context.scene
CODE = os.path.splitext(os.path.basename(BLEND))[0]
MODEL = json.load(open(os.path.join(os.path.dirname(BLEND), CODE + '_model.json')))
KIND = {p['id']: p['kind'] for p in MODEL['parts']}
L = float(MODEL['length'])
for o in list(sc.objects):
    if o.type in ('CAMERA', 'LIGHT'):
        bpy.data.objects.remove(o, do_unlink=True)
COLL = bpy.data.collections[CODE] if CODE in bpy.data.collections else None
CIN = bpy.data.collections.get(CODE + '_inside')
OUTSIDE = [o for o in (COLL.all_objects if COLL else []) if o.type == 'MESH']
INSIDE = [o for o in (CIN.all_objects if CIN else []) if o.type == 'MESH']

# ---------------------------------------------------------------- light: one fixed rig for every view (not the game rig)
world = bpy.data.worlds.new('w'); sc.world = world; world.use_nodes = True
world.node_tree.nodes['Background'].inputs[0].default_value = (0.03, 0.032, 0.04, 1)
world.node_tree.nodes['Background'].inputs[1].default_value = 1.0


def sun(name, frm, strength, angle=3.0, color=(1, 1, 1)):
    l = bpy.data.lights.new(name, 'SUN'); l.energy = strength; l.angle = math.radians(angle); l.color = color
    o = bpy.data.objects.new(name, l); sc.collection.objects.link(o)
    o.rotation_euler = Vector(frm).normalized().to_track_quat('Z', 'Y').to_euler()


sun('key', (0.5, 0.55, 0.67), 3.6, color=(1.0, 0.97, 0.92))
sun('fill', (-0.6, -0.7, -0.2), 0.45, angle=20, color=(0.85, 0.9, 1.0))
sun('rim', (-0.8, 0.2, 0.55), 1.2, angle=8)
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = SAMPLES; sc.cycles.use_denoising = True
sc.render.film_transparent = False
sc.view_settings.view_transform = 'Standard'
sc.render.image_settings.file_format = 'PNG'; sc.render.image_settings.color_mode = 'RGB'


def objs_of(kinds):
    return [o for o in OUTSIDE if KIND.get(o.get('grp')) in kinds]


def bbox(obs):
    lo = Vector((1e9,) * 3); hi = Vector((-1e9,) * 3)
    for o in obs:
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            lo = Vector(map(min, lo, w)); hi = Vector(map(max, hi, w))
    return lo, hi


def look(az, el, dist, target, vfov=None, mm=50.0, roll=0.0):
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.cos(e) * math.cos(a), math.cos(e) * math.sin(a), math.sin(e)))
    loc = Vector(target) + d * dist
    c = bpy.data.cameras.new('c'); o = bpy.data.objects.new('c', c); sc.collection.objects.link(o)
    o.location = loc
    o.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    if vfov:
        c.sensor_fit = 'VERTICAL'; c.angle_y = math.radians(vfov)
    else:
        c.lens = mm; c.sensor_width = 36; c.sensor_fit = 'HORIZONTAL'
    c.clip_start, c.clip_end = 0.02, 1000
    return o


def shot(cam, name, res=(1280, 680), inside=False, outside=True, keep=None):
    if 'only' in opts and name not in opts['only'].split(','):
        return None   # only=<view,...>: render just those views (guns agent round 2)
    sc.camera = cam
    sc.render.resolution_x, sc.render.resolution_y = res; sc.render.resolution_percentage = 100
    for o in INSIDE:
        o.hide_render = not inside
    for o in OUTSIDE:
        o.hide_render = (not outside) if keep is None else (o not in keep)
    p = os.path.join(OUT, '_raw_%s_%s.png' % (CODE, name))
    sc.render.filepath = p
    bpy.ops.render.render(write_still=True)
    return p


def caption(raw, name, view, extra=''):
    from PIL import Image, ImageDraw
    if raw is None:
        return None
    im = Image.open(raw).convert('RGB')
    W = im.width
    bar = Image.new('RGB', (W, 40), (14, 15, 18)); d = ImageDraw.Draw(bar)
    d.text((10, 5), '%s  |  %s  |  %s' % (CODE, view, REV), fill=(235, 236, 240))
    d.text((10, 22), 'stage: cloud direction check, blockout materials (not painted, not in game)%s' % (('  |  ' + extra) if extra else ''), fill=(165, 170, 178))
    out = Image.new('RGB', (W, im.height + 40)); out.paste(bar, (0, 0)); out.paste(im, (0, 40))
    if out.height > 720:
        out = out.resize((int(out.width * 720 / out.height), 720), Image.LANCZOS)
    path = os.path.join(OUT, '%s_%s_%s.jpg' % (CODE, FAMILY if FAMILY != 'all' else view.split(':')[0], name))
    out.save(path, quality=92); os.remove(raw)
    print('WROTE', path)
    return path


def frame(obs, az, el, pad=1.6, mm=50.0):
    lo, hi = bbox(obs); c = (lo + hi) / 2; r = max((hi - lo).length / 2, 0.15)
    return look(az, el, r * pad * 50.0 / mm * 2.0, c, mm=mm)


def port_first(obs, key=lambda o: 0):
    return [o for o in obs if (o.matrix_world @ Vector(o.bound_box[0])).y > -0.05]


def group(obs, gid):
    return [o for o in obs if o.get('grp') == gid]


def guns():
    out = []
    g = objs_of({'gun'})
    ids = sorted({o.get('grp') for o in port_first(g)})
    if ids:
        mid = ids[len(ids) // 2]
        out.append(caption(shot(frame(group(g, mid), 55, 22, pad=1.5), 'battery_close'), 'battery_close', 'guns: one broadside mount, port bow quarter'))
        out.append(caption(shot(frame(port_first(g), 80, 28, pad=0.62), 'battery_row'), 'battery_row', 'guns: the port battery row'))
    t = objs_of({'turret'})
    if t:
        tid = sorted({o.get('grp') for o in t})[0]
        out.append(caption(shot(frame(group(t, tid), 40, 30, pad=1.6), 'turret_close'), 'turret_close', 'guns: one turret'))
    s = objs_of({'spinal'})
    if s:
        lo, hi = bbox(s); tip = Vector((hi.x, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2))
        out.append(caption(shot(look(30, 18, L * 0.16, tip - Vector((L * 0.04, 0, 0))), 'lance_close'), 'lance_close', 'guns: the spinal lance at the bow'))
    # guns agent round 2 (issue 2437): the torpedo tubes (kind bow_launcher), close from the port bow above, and the same tubes
    # cropped out of the battle camera at 26 (the game's 45 degree field, 34 degree pitch, port beam, 1920x1080)
    tp = objs_of({'bow_launcher'})
    if tp:
        out.append(caption(shot(frame(tp, 35, 30, pad=1.7), 'torpedo_close'), 'torpedo_close', 'guns: the torpedo tubes, port bow quarter from above'))
        from PIL import Image
        from bpy_extras.object_utils import world_to_camera_view
        lo, hi = bbox(OUTSIDE); c = (lo + hi) / 2
        cam = look(90, 34, 26, c, vfov=45.0)
        raw = shot(cam, 'torpedo_cam26', res=(1920, 1080))
        if raw is None:
            return out
        im = Image.open(raw).convert('RGB'); os.remove(raw)
        tl, th = bbox(tp)
        pts = [world_to_camera_view(sc, cam, Vector((x, y, z))) for x in (tl.x, th.x) for y in (tl.y, th.y) for z in (tl.z, th.z)]
        cx = sum(p.x for p in pts) / 8 * 1920; cy = (1 - sum(p.y for p in pts) / 8) * 1080
        w = max(320, (max(p.x for p in pts) - min(p.x for p in pts)) * 1920 * 3.0); h = w * 680 / 1280
        box = (int(cx - w / 2), int(cy - h / 2), int(cx + w / 2), int(cy + h / 2))
        raw2 = os.path.join(OUT, '_raw_tcam26.png'); im.crop(box).resize((1280, 680), Image.LANCZOS).save(raw2)
        out.append(caption(raw2, 'torpedo_cam26', 'guns: the torpedo tubes in the game camera at 26 (crop of 1920x1080, enlarged)'))
    return out


def engines():
    e = objs_of({'engine'}); out = []
    if e:
        out.append(caption(shot(frame(e, 155, 18, pad=1.25), 'engines_aft'), 'engines_aft', 'engines: aft three-quarter'))
        out.append(caption(shot(frame(e, 180, 6, pad=1.15), 'engines_throat'), 'engines_throat', 'engines: straight aft, into the bells'))
    q = objs_of({'thruster'})
    if q:
        out.append(caption(shot(frame(port_first(q)[:3] or q[:3], 70, 20, pad=2.5), 'thruster_close'), 'thruster_close', 'engines: manoeuvring thrusters'))
    return out


def windows():
    out = []
    w = objs_of({'slit'}); lp = objs_of({'lamp'})
    if w:
        pw = port_first(w) or w
        out.append(caption(shot(frame(pw, 75, 16, pad=1.0), 'slits_side'), 'slits_side', 'windows: port slits (bridge and galleries)'))
        gid = sorted({o.get('grp') for o in pw})[0]
        out.append(caption(shot(frame(group(w, gid), 70, 20, pad=3.5), 'slit_close'), 'slit_close', 'windows: one slit, close'))
    if lp:
        out.append(caption(shot(frame(port_first(lp) or lp, 70, 30, pad=0.9), 'lamps_side'), 'lamps_side', 'windows: running lights, port'))
        # windows agent (issue 2437): one lamp close, and the lift head with its nearest hatch, so the family's own detail shows
        lgid = sorted({o.get('grp') for o in (port_first(lp) or lp)})[0]
        out.append(caption(shot(frame(group(lp, lgid), 70, 30, pad=6.0), 'lamp_close'), 'lamp_close', 'windows: one running light, close'))
    hb = objs_of({'hatchbox'}); ht = objs_of({'hatch'})
    if hb or ht:
        tgt = group(hb, sorted({o.get('grp') for o in hb})[0]) if hb else []
        if ht:   # the hatch nearest the lift head (or the first hatch when the hull has no lift head)
            c0 = sum(((o.matrix_world @ Vector(o.bound_box[0])) for o in tgt), Vector()) / max(len(tgt), 1) if tgt else None
            hg = sorted({o.get('grp') for o in ht}, key=lambda g: ((group(ht, g)[0].matrix_world @ Vector(group(ht, g)[0].bound_box[0])) - c0).length if c0 is not None else 0)[0]
            tgt = tgt + group(ht, hg)
        out.append(caption(shot(frame(tgt, 60, 38, pad=1.5), 'hatch_close'), 'hatch_close', 'windows: lift head and deck hatch, close'))
    return out


def seams():
    lo, hi = bbox(OUTSIDE); c = (lo + hi) / 2
    out = [caption(shot(look(72, 18, L * 0.28, Vector((c.x + L * 0.05, hi.y * 0.8, c.z))), 'flank_close'), 'flank_close', 'seams: midships port flank, close'),
           caption(shot(look(40, 52, L * 0.3, Vector((c.x + L * 0.12, hi.y * 0.2, hi.z * 0.6))), 'deck_close'), 'deck_close', 'seams: forward deck from above'),
           caption(shot(look(-110, -28, L * 0.3, Vector((c.x - L * 0.05, lo.y * 0.4, lo.z * 0.8))), 'belly_close'), 'belly_close', 'seams: belly, starboard aft quarter')]
    return out


def insides():
    import subprocess
    here = os.path.dirname(os.path.abspath(__file__))
    cut = os.path.join(here, '..', '..', '..', '..', '..', 'tools', 'blender', 'build_sheets', 'cutaway.py')
    tmp = os.path.join(OUT, '_cut_' + CODE); os.makedirs(tmp, exist_ok=True)
    subprocess.run([sys.executable, cut, BLEND, tmp, CODE + ' insides ' + REV, 'views=section,plan,close', 'sheet=0', 'samples=%d' % SAMPLES], check=True)
    out = []
    from PIL import Image
    for v in ('close', 'section', 'plan'):
        p = os.path.join(tmp, '%s_cut_%s.png' % (CODE, v))
        if os.path.exists(p):
            im = Image.open(p).convert('RGB'); im.thumbnail((1280, 680)); raw = os.path.join(OUT, '_raw_cut_%s.png' % v); im.save(raw)
            out.append(caption(raw, 'cut_' + v, 'insides: cutaway %s' % v))
    return out


def wrecks():
    """an approximate break preview: every mesh (outside and inside) evaluated and cut by the plane at each transverse break
    line's x (the game's own cut follows the authored ragged path; this shows what the cut face exposes), the pieces pulled
    apart along x, the bow piece's open face seen from aft and port."""
    breaks = [b for b in MODEL['inside'] if b.get('kind') == 'break' and b.get('orient', 'trans') == 'trans' and b.get('x') not in (None, 0.0)]
    if not breaks:
        breaks = [b for b in MODEL['inside'] if b.get('kind') == 'break']
    out = []
    import bmesh
    dg = bpy.context.evaluated_depsgraph_get()
    srcs = OUTSIDE + INSIDE
    for bi, b in enumerate(breaks[:2]):
        x = float(b['x']); path = b.get('path')
        made = []
        for o in srcs:
            e = o.evaluated_get(dg)
            try:
                me = bpy.data.meshes.new_from_object(e, depsgraph=dg)
            except Exception:
                continue
            me.transform(o.matrix_world)
            for side in (1, -1):
                bm = bmesh.new(); bm.from_mesh(me)
                geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
                bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(x, 0, 0), plane_no=(side, 0, 0), clear_inner=True)
                if not bm.faces:
                    bm.free(); continue
                m2 = bpy.data.meshes.new('wk'); bm.to_mesh(m2); bm.free()
                for mat in me.materials:
                    m2.materials.append(mat)
                ob = bpy.data.objects.new('wk', m2); sc.collection.objects.link(ob)
                ob.location.x = 0.0 if side > 0 else -L * 0.09
                if side < 0:
                    ob.rotation_euler = (0.0, math.radians(-4), math.radians(5))
                made.append(ob)
            bpy.data.meshes.remove(me)
        for o in srcs:
            o.hide_render = True
        cam = look(200, 22, L * 0.24, Vector((x - L * 0.01, 0, 0)))
        sc.camera = cam; sc.render.resolution_x, sc.render.resolution_y = (1280, 680)
        raw = os.path.join(OUT, '_raw_wreck_%d.png' % bi); sc.render.filepath = raw
        bpy.ops.render.render(write_still=True)
        out.append(caption(raw, 'break_%s' % b['name'], 'wrecks: break %s at x %.2f, forward piece face' % (b['name'], x), 'plane cut preview, the game cuts the ragged path'))
        cam2 = look(150, 30, L * 0.75, Vector((x - L * 0.05, 0, 0)))
        sc.camera = cam2; raw = os.path.join(OUT, '_raw_wreck2_%d.png' % bi); sc.render.filepath = raw
        bpy.ops.render.render(write_still=True)
        out.append(caption(raw, 'pieces_%s' % b['name'], 'wrecks: both pieces at break %s' % b['name'], 'plane cut preview'))
        for ob in made:
            bpy.data.objects.remove(ob, do_unlink=True)
        for o in OUTSIDE:
            o.hide_render = False
    return out


def fittings():
    """the fittings agent (issue 2437): the radiator spire line from port above, one spire close (its fins, posts and cap),
    that spire's root socket close, and the whole ship from a top three-quarter (the silhouette must stay as approved)"""
    r = objs_of({'radiator'}); out = []
    if not r:
        return out
    out.append(caption(shot(frame(r, 70, 30, pad=1.0), 'spires_row'), 'spires_row', 'fittings: the spire line, port above'))
    ids = sorted({o.get('grp') for o in r})
    mid = group(r, ids[len(ids) // 2])
    lo, hi = bbox(mid); c = (lo + hi) / 2; ht = hi.z - lo.z
    out.append(caption(shot(look(60, 22, ht * 1.55, c), 'spire_close'), 'spire_close', 'fittings: the middle spire of the line, port bow quarter'))
    out.append(caption(shot(look(75, 9, ht * 0.85, Vector((c.x, c.y, lo.z + ht * 0.2))), 'root_close'), 'root_close', 'fittings: its root socket, gussets and the lowest fins'))
    out.append(caption(shot(look(60, 30, ht * 0.8, Vector((c.x, c.y, hi.z - ht * 0.12))), 'cap_close'), 'cap_close', 'fittings: its forged cap and the top fins'))
    lo, hi = bbox(OUTSIDE); c = (lo + hi) / 2
    out.append(caption(shot(look(125, 42, L * 1.55, c), 'top34'), 'top34', 'fittings: the whole ship, top three-quarter from port aft'))
    return out


def game():
    from PIL import Image, ImageDraw
    lo, hi = bbox(OUTSIDE); c = (lo + hi) / 2
    out = []
    for dist in (170, 26):
        cam = look(90, 34, dist, c, vfov=45.0)
        raw = shot(cam, 'cam%d' % dist, res=(1920, 1080))
        im = Image.open(raw).convert('RGB'); os.remove(raw)
        if dist == 170:
            mid = im.crop((640, 360, 1280, 720))
            big = im.crop((800, 450, 1120, 630)).resize((640, 360), Image.NEAREST)
            sheet = Image.new('RGB', (1280, 360)); sheet.paste(mid, (0, 0)); sheet.paste(big, (640, 0))
            raw2 = os.path.join(OUT, '_raw_c170.png'); sheet.save(raw2)
            out.append(caption(raw2, 'cam170', 'game camera 170: true pixels (left, middle 640x360 of 1920x1080), 2x (right)'))
        else:
            raw2 = os.path.join(OUT, '_raw_c26.png'); im.resize((1280, 720), Image.LANCZOS).crop((0, 20, 1280, 700)).save(raw2)
            out.append(caption(raw2, 'cam26', 'game camera 26 (1920x1080 scaled to 1280 wide)'))
    return out


FAM = dict(guns=guns, engines=engines, windows=windows, seams=seams, insides=insides, wrecks=wrecks, fittings=fittings, game=game)
made = []
for f in (FAM if FAMILY == 'all' else [FAMILY]):
    made += FAM[f]()
json.dump(made, open(os.path.join(OUT, '%s_%s_views.json' % (CODE, FAMILY)), 'w'), indent=1)
print('DRENDER DONE', len(made))
