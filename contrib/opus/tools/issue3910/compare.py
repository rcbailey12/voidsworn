# Issue 3910 helper (cloud thread only, not a standing check): the Meridian bomber HB1 (HB2-B) beside the fighter HF1D at true craft
# scale, from their painted stage 5 blends (tools/blender/r209/bake_sheet.py output; each is normalized to length 1, the game fits
# every wing craft to one unit length, godot/render/squadron_wing.gd). Renders, with the bpy module:
#   python compare.py OUT_DIR BOMBER.blend FIGHTER.blend "label text"
# OUT_DIR gets top.png, side.png, threequarter.png, battle_<px>.png and the composed sheet hb1_vs_hf1d.jpg (rows under 720 px).
# Light: look.gd KEY_DIR as the key, a fifth as fill (contrib/opus/tools/issue769/game_view.py); the battle rows use the game's battle
# camera angle (camera_rig.gd: 33.9 degrees above the board), orthographic at the craft's pixel length (82, 50 and 30 px long).
import sys, os, math
import bpy
from mathutils import Vector, Matrix

args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else sys.argv[1:]
OUT, A, B = args[0], args[1], args[2]
LABEL = args[3] if len(args) > 3 else ''
os.makedirs(OUT, exist_ok=True)
L = 1.6   # both craft at their sheet length (CLS_LEN Squadron)
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def load(path, tag):
    with bpy.data.libraries.load(path, link=False) as (src, dst):
        dst.objects = list(src.objects)
    coll = bpy.data.collections.new(tag)
    sc.collection.children.link(coll)
    root = bpy.data.objects.new(tag + '_root', None)
    coll.objects.link(root)
    kept = []
    for o in dst.objects:
        if o is None or o.type not in ('MESH', 'EMPTY'):
            continue
        if o.get('role') == 'interior' or o.get('inside') or o.hide_render or o.name.startswith('in_'):
            continue
        coll.objects.link(o)
        kept.append(o)
    for o in kept:
        if o.parent is None or o.parent not in kept:
            mw = o.matrix_world.copy()
            o.parent = root
            o.matrix_world = mw
    root.scale = (L, L, L)
    return root, kept


rb, kb = load(A, 'HB1')
rf, kf = load(B, 'HF1D')


def bbox(objs):
    bpy.context.view_layer.update()
    lo = Vector((1e9,) * 3); hi = Vector((-1e9,) * 3)
    for o in objs:
        if o.type != 'MESH':
            continue
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            lo = Vector(map(min, lo, w)); hi = Vector(map(max, hi, w))
    return lo, hi


def place(root, objs, at):
    """move a craft so its box centre sits at `at`"""
    root.location = (0, 0, 0)
    lo, hi = bbox(objs)
    c = (lo + hi) / 2
    root.location = Vector(at) - c
    return bbox(objs)


world = bpy.data.worlds.new('w'); sc.world = world; world.use_nodes = True
world.node_tree.nodes['Background'].inputs[0].default_value = (0.012, 0.012, 0.016, 1)


def sun(name, frm, e):
    l = bpy.data.lights.new(name, 'SUN'); l.energy = e; l.angle = math.radians(3)
    ob = bpy.data.objects.new(name, l); sc.collection.objects.link(ob)
    ob.rotation_euler = Vector(frm).normalized().to_track_quat('Z', 'Y').to_euler()


sun('key', (0.45, -0.55, 0.70), 5.0)
sun('fill', (-0.45, 0.55, 0.3), 0.8)
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.use_denoising = False
sc.view_settings.view_transform = 'Standard'
cam = bpy.data.cameras.new('cam'); co = bpy.data.objects.new('cam', cam); sc.collection.objects.link(co); sc.camera = co
cam.clip_end = 1000


def axes(right, up):
    r = Vector(right).normalized(); u = Vector(up).normalized(); z = r.cross(u)
    return Matrix((r, u, z)).transposed().to_4x4()


def shoot(name, res, samples=32):
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.cycles.samples = samples
    sc.render.filepath = os.path.join(OUT, name)
    bpy.ops.render.render(write_still=True)
    return sc.render.filepath


# ---- top: bow up, the fighter left (port), the bomber right ----
place(rf, kf, (0, 0.78, 0)); place(rb, kb, (0, -0.78, 0))
lo, hi = bbox(kf + kb)
cam.type = 'ORTHO'; cam.sensor_fit = 'HORIZONTAL'
W_TOP = (hi.y - lo.y) * 1.12
co.matrix_world = Matrix.Translation(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, 20)) @ axes((0, -1, 0), (1, 0, 0))
cam.ortho_scale = W_TOP
px_top = 1300
shoot('top.png', (px_top, int(px_top * (hi.x - lo.x) * 1.12 / W_TOP)))
scale_top = px_top / W_TOP   # px per world unit

# ---- side: from starboard, bow right; fighter above, bomber below ----
place(rf, kf, (0, 0, 0.16)); place(rb, kb, (0, 0, -0.16))
lo, hi = bbox(kf + kb)
W_SIDE = (hi.x - lo.x) * 1.12
co.matrix_world = Matrix.Translation(((lo.x + hi.x) / 2, -20, (lo.z + hi.z) / 2)) @ axes((1, 0, 0), (0, 0, 1))
cam.ortho_scale = W_SIDE
shoot('side.png', (1300, int(1300 * (hi.z - lo.z) * 1.35 / W_SIDE)))
scale_side = 1300 / W_SIDE

# ---- three-quarter: from ahead, to port and above, both in one perspective frame (the fighter on the left of the frame) ----
place(rf, kf, (0, -0.78, 0)); place(rb, kb, (0, 0.78, 0))
cam.type = 'PERSP'; cam.lens = 95; cam.sensor_fit = 'HORIZONTAL'
tgt = Vector((0, 0, 0)); d = Vector((1.0, 0.75, 0.85)).normalized() * 9.6
co.location = tgt + d
co.rotation_euler = (tgt - co.location).to_track_quat('-Z', 'Y').to_euler()
shoot('threequarter.png', (1300, 720))

# ---- battle camera size: 33.9 degrees above the board, bow to the screen's right, fighter left, bomber right ----
el = math.radians(90 - math.degrees(0.98))
cam.type = 'ORTHO'
for px in (82, 50, 30):
    s = 2   # rendered at twice the size, then halved (the game's MSAA stands in)
    ppu = px / L * s
    Wpx, Hpx = int(px * 4.2) * s, int(px * 1.6) * s
    # both bows along +x (the screen's right), side by side on the board's x
    place(rf, kf, (-1.25 * L, 0, 0)); place(rb, kb, (1.25 * L, 0, 0))
    co.matrix_world = Matrix.Translation((0, -50 * math.cos(el), 50 * math.sin(el))) @ axes((1, 0, 0), (0, math.sin(el), math.cos(el)))
    cam.ortho_scale = Wpx / ppu
    shoot('battle_%d.png' % px, (Wpx, Hpx), samples=48)

# ---- compose ----
from PIL import Image, ImageDraw, ImageFont
F = lambda n: ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', n)
INK = (228, 234, 244); DIM = (150, 160, 175); BG = (14, 16, 21)


def row(title, im, max_h=700, extra=None):
    if im.height > max_h:
        im = im.resize((int(im.width * max_h / im.height), max_h), Image.LANCZOS)
    c = Image.new('RGB', (1340, im.height + 46), BG)
    c.paste(im, ((1340 - im.width) // 2, 40))
    d = ImageDraw.Draw(c)
    d.text((14, 8), title, fill=INK, font=F(22))
    if extra:
        extra(d, c, im)
    return c


def bar(scale):
    def draw(d, c, im):
        x0, y0 = 30, c.height - 22
        d.line((x0, y0, x0 + int(0.5 * scale * im.width / 1300), y0), fill=(110, 170, 255), width=4)
        d.text((x0 + int(0.5 * scale * im.width / 1300) + 10, y0 - 12), '0.5 unit (craft length 1.6)', fill=DIM, font=F(16))
    return draw


rows = []
top = Image.open(os.path.join(OUT, 'top.png')).convert('RGB')
rows.append(row('Top-down, true craft scale: HF1D fighter (left) | HB1 bomber, HB2-B (right)', top, extra=bar(scale_top)))
tq = Image.open(os.path.join(OUT, 'threequarter.png')).convert('RGB')
rows.append(row('Three-quarter, one camera from ahead and above: HF1D fighter (left) | HB1 bomber (right, a little nearer)', tq))
sd = Image.open(os.path.join(OUT, 'side.png')).convert('RGB')
rows.append(row('Side, true craft scale, from starboard: HF1D fighter (top) | HB1 bomber (bottom)', sd, extra=bar(scale_side)))
# battle row: real pixel size, and the same frame blown up 3x (nearest) so each pixel shows
bt = Image.new('RGB', (1340, 520), BG)
d = ImageDraw.Draw(bt)
d.text((14, 8), 'Battle camera angle (33.9 degrees above the board), craft 82, 50 and 30 px long: real size (left), blown up 2x / 3x (right)',
       fill=INK, font=F(20))
y = 46
for px in (82, 50, 30):
    im = Image.open(os.path.join(OUT, 'battle_%d.png' % px)).convert('RGB')
    im = im.resize((im.width // 2, im.height // 2), Image.LANCZOS)
    bt.paste(im, (30, y))
    k = 2 if px > 60 else 3
    big = im.resize((im.width * k, im.height * k), Image.NEAREST)
    if big.height > 150:
        big = big.crop((0, (big.height - 150) // 2, big.width, (big.height - 150) // 2 + 150))
    bt.paste(big, (380, y))
    d.text((30, y + im.height + 2), '%d px' % px, fill=DIM, font=F(16))
    y += max(im.height, big.height) + 26
bt = bt.crop((0, 0, 1340, y + 4))
rows.append(bt)
H = sum(r.height for r in rows) + 60
sheet = Image.new('RGB', (1340, H), BG)
d = ImageDraw.Draw(sheet)
d.text((14, 12), 'hegemony_HB1 v2 (HB2-B twin-rail carrier) beside hegemony_HF1D', fill=INK, font=F(26))
d.text((14, 42), LABEL, fill=DIM, font=F(16))
y = 60
for r in rows:
    sheet.paste(r, (0, y)); y += r.height
sheet.save(os.path.join(OUT, 'hb1_vs_hf1d.jpg'), quality=90)
print('COMPARE written', os.path.join(OUT, 'hb1_vs_hf1d.jpg'), sheet.size)
