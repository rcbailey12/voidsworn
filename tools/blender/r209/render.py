
# Issue 889: stamp every newly rendered picture at its save step.
from pathlib import Path as _PicturePath
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, str(next(p for p in _PicturePath(__file__).resolve().parents if (p / 'tools/picture_provenance.py').is_file()) / 'tools'))
from picture_provenance import stamp_file as _stamp_picture

# Issue 209 round 1: the same cameras, lights and exposure for every cell.
# usage: blender -b CELL.blend -P render.py -- OUT_DIR CELL [--preview]
# Views (bow on the left in all of them, like the concept; round 4 adds 'concept', the concept's own fitted camera):
#   hero   concept angle (front-port, above), paint and clay        side/top/below  orthographic, paint and clay (cut in thirds for the 9 cells)
#   battle the game's battle camera and light (build_sheets/battle_view.py, as paint_sheet cam170), paint      break  the four break pieces pulled apart
import os, sys, math, json
import bpy, bmesh
from mathutils import Vector, Matrix
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from cycles_devices import configure_cycles_device
a = sys.argv[sys.argv.index('--') + 1:]
OUT, CELL = a[0], a[1]; PREVIEW = '--preview' in a
ONLY = next((x.split('=', 1)[1].split(',') for x in a if x.startswith('--views=')), None)
# round 6: --light=concept is a second rig for the paint compare only: one high key and a weak fill, like the concept painting's own
# light (top-lit decks, dark sides); files get a _cl suffix. The studio rig stays the default for every other sheet.
LIGHT = next((x.split('=', 1)[1] for x in a if x.startswith('--light=')), 'studio')
os.makedirs(OUT, exist_ok=True)
sc = bpy.context.scene

def setup():
    sc.render.engine = 'CYCLES'; cy = sc.cycles
    if not PREVIEW:
        configure_cycles_device(sc)
    cy.samples = 24 if PREVIEW else 96; cy.use_denoising = True
    sc.view_settings.view_transform = 'AgX'; sc.view_settings.look = 'None'; sc.view_settings.exposure = 1.6 if LIGHT == 'studio' else .75
    w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True; bg = w.node_tree.nodes['Background']
    bg.inputs['Color'].default_value = (.035, .037, .042, 1); bg.inputs['Strength'].default_value = 1.0
    rig = (('key', (50, 0, 140), 4.0, 2), ('fill', (115, 0, -40), 1.0, 8), ('rim', (60, 0, -95), 2.2, 3)) if LIGHT == 'studio' else \
          (('key', (28, 0, 165), 4.2, 3), ('fill', (100, 0, 60), .7, 10), ('rim', (65, 0, -95), 1.0, 3))
    for nm, rot, e, ang in rig:
        L = bpy.data.lights.new(nm, 'SUN'); L.energy = e; L.angle = math.radians(ang); o = bpy.data.objects.new(nm, L); sc.collection.objects.link(o)
        o.rotation_euler = [math.radians(v) for v in rot]
    sc.render.film_transparent = False

def cam(name, loc, look, ortho=None, lens=50, res=(1600, 900)):
    c = bpy.data.cameras.new(name); o = bpy.data.objects.new(name, c); sc.collection.objects.link(o)
    o.location = loc; d = Vector(look) - Vector(loc); o.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    if ortho: c.type = 'ORTHO'; c.ortho_scale = ortho
    else: c.lens = lens
    c.clip_start = .01; c.clip_end = 50
    sc.camera = o; sc.render.resolution_x, sc.render.resolution_y = res; sc.render.resolution_percentage = 50 if PREVIEW else 100
    return o

def shot(name):
    sfx = '' if LIGHT == 'studio' else '_cl'
    sc.render.filepath = os.path.join(OUT, f'{CELL}_{name}{sfx}.png'); bpy.ops.render.render(write_still=True); _stamp_picture(sc.render.filepath, 'paint proof', new_render=True); print('[209] shot', name, flush=True)

def clay(on):
    vl = bpy.context.view_layer; vl.material_override = bpy.data.materials.get('clay') if on else None

def ups(v, up):  # camera with an explicit up vector (top and below views keep the bow on the left)
    pass

def ship_points():  # world positions of every rendered mesh vertex (modifiers applied), for the framing check below
    import numpy as np
    dg = bpy.context.evaluated_depsgraph_get(); pts = []
    for ob in sc.objects:
        if ob.type != 'MESH' or ob.hide_render: continue
        me = ob.evaluated_get(dg).to_mesh()
        if me and len(me.vertices):
            co = np.empty(len(me.vertices) * 3, dtype=np.float32); me.vertices.foreach_get('co', co)
            co = co.reshape(-1, 3) @ np.array(ob.matrix_world.to_3x3()).T + np.array(ob.matrix_world.translation)
            pts.append(co)
        ob.evaluated_get(dg).to_mesh_clear()
    return np.concatenate(pts) if pts else np.zeros((0, 3))

def fit_frame(o, pts, margin=1.04):
    # Issue 3830: the fixed cameras were sized for a ship of length 1 that is about 0.5 tall and wide, so tall or wide ships
    # (E14's bow wheel, S8, C13) ran off the frame. Frame from the ship's full bounds: widen an orthographic camera, or pull a
    # perspective one back along its own line of sight, only as far as the whole ship needs (plus a 4 % border). A ship that
    # already fits keeps the old camera exactly, so pictures of every other ship do not change.
    import numpy as np
    if not len(pts): return
    bpy.context.view_layer.update()
    m = np.array(o.matrix_world.inverted()); p = pts @ m[:3, :3].T + m[:3, 3]
    rx, ry = sc.render.resolution_x, sc.render.resolution_y; aspect = rx / ry
    if o.data.type == 'ORTHO':
        need = max(2 * np.abs(p[:, 0]).max(), 2 * np.abs(p[:, 1]).max() * aspect) * margin
        if need > o.data.ortho_scale:
            print('[209] frame %s: ortho %.3f -> %.3f to hold the whole ship' % (o.name, o.data.ortho_scale, need), flush=True)
            o.data.ortho_scale = float(need)
        return
    tw = o.data.sensor_width / 2 / o.data.lens / margin; th = tw / aspect
    depth = -p[:, 2]
    back = max(0.0, float((np.abs(p[:, 0]) / tw - depth).max()), float((np.abs(p[:, 1]) / th - depth).max()))
    if back > 1e-4:
        ax = o.matrix_world.to_3x3() @ Vector((0, 0, 1))      # the camera looks down its own -Z: move along +Z (away)
        o.location = o.location + ax * back
        print('[209] frame %s: pulled back %.3f to hold the whole ship' % (o.name, back), flush=True)

setup()
target = Vector((0, 0, -.01))
views = [('hero', dict(loc=(1.22, 1.62, .80), look=target, lens=50, res=(1600, 900))),
         ('side', dict(loc=(0, 3, -.01), look=(0, 0, -.01), ortho=1.2, res=(2400, 1200))),
         ('top', dict(loc=(0, 0, 3), look=(0, 0, 0), ortho=1.2, res=(2400, 1200))),
         ('below', dict(loc=(0, 0, -3), look=(0, 0, 0), ortho=1.2, res=(2400, 1200)))]
# round 4: the concept's own camera (fitted to the concept image by silhouette4.py; 1024 px square like the concept), so the render
# lies pixel for pixel over the concept
CAMJ = next((x.split('=', 1)[1] for x in a if x.startswith('--cam=')),
            os.path.join(HERE, '..', '..', '..', 'docs', 'shots', 'ship_pipeline', 'route209', 'round4', 'concept_camera.json'))
def concept_cam(name='concept'):
    p = json.load(open(CAMJ))['camera']; az, el = math.radians(p['az']), math.radians(p['el'])
    t = Vector(p.get('target', (0, 0, -.01))); d = Vector((math.cos(el) * math.cos(az), math.cos(el) * math.sin(az), math.sin(el)))
    o = cam(name, t + d * p['dist'], t, lens=p['focal'] / 1024 * 36, res=(1024, 1024))
    o.rotation_euler = (o.rotation_euler.to_matrix() @ Matrix.Rotation(math.radians(p['roll']), 3, 'Z')).to_euler()
    o.data.sensor_fit = 'HORIZONTAL'; o.data.sensor_width = 36
    o.data.shift_x = -(p['cx'] - 512) / 1024; o.data.shift_y = (p['cy'] - 512) / 1024
    return o
if os.path.exists(CAMJ): views = [('concept', None)] + views
# round 7 (R160: paint is judged on the far side too): the starboard side, on request only (--views=side_s,hero_s), so older runs
# keep their file set. Bow on the right in side_s (the camera is not mirrored).
if ONLY and 'side_s' in ONLY: views.append(('side_s', dict(loc=(0, -3, -.01), look=(0, 0, -.01), ortho=1.2, res=(2400, 1200))))
if ONLY and 'hero_s' in ONLY: views.append(('hero_s', dict(loc=(1.22, -1.62, .80), look=target, lens=50, res=(1600, 900))))
PTS = ship_points()
for nm, kw in views:
    if ONLY and nm not in ONLY: continue
    o = concept_cam() if nm == 'concept' else cam(nm, **kw)
    if nm == 'top': o.rotation_euler = (0, 0, math.radians(180))       # looking down, bow (+x) on the left
    if nm == 'below': o.rotation_euler = (math.radians(180), 0, 0)    # looking up, bow on the left
    if nm != 'concept': fit_frame(o, PTS)                               # issue 3830: whole ship in frame (the concept camera stays fitted)
    for cl in (False, True):
        clay(cl); shot(nm + ('_clay' if cl else ''))
clay(False)
# battle (issue 3078, R554 parity): the game's own battle camera and V2 light from build_sheets/battle_view.py, the same view as
# paint_sheet.py's cam170: radius 170, fov 45, pitch b 0.98, the hull at its drawn length (hull_table.gd), the middle 640 x 360
# of a 1920 x 1080 screen at true pixel size, and the faction's V2 diffuse lift. It replaces the 55 degree orthographic shot
# under the studio light (rounds 4 to 8), which showed ships unlike the game. Godot look_bench c170 still approves a look.
if not ONLY or 'battle' in ONLY:
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'build_sheets')); import battle_view
    Lw, cls, fac = battle_view.scene_ship(sc)
    if not Lw: print('[209] battle: the blend has no r209_length_world; drawn as class length 1', flush=True); Lw = 1.0
    hidden = [o for o in sc.objects if o.type == 'MESH' and o.get('role') == 'interior' and not o.hide_render]
    for o in hidden: o.hide_render = True
    o = battle_view.add_camera(sc, Lw, cls, 'battle'); battle_view.add_light(sc, o, fac)
    lift = battle_view.faction_lift(fac); battle_view.lift_albedo(sc, lift)
    print('[209] battle: faction %s, V2 diffuse lift %.2f' % (fac or 'unknown', lift), flush=True)
    shot('battle')
    battle_view.lift_albedo(sc, 1.0)
    for o in hidden: o.hide_render = False
    for ob in [ob for ob in sc.objects if ob.type == 'LIGHT']: bpy.data.objects.remove(ob)
    setup()   # the studio light back for the break views
if ONLY and 'break' not in ONLY:
    print('[209] RENDER DONE', CELL, flush=True); sys.exit(0)

# break view: join everything, cut along the break lines and pull the four pieces apart
import common as C
for ob in [ob for ob in sc.objects if ob.type == 'MESH']:
    bpy.context.view_layer.objects.active = ob
    for m in list(ob.modifiers):
        try: bpy.ops.object.modifier_apply(modifier=m.name)
        except Exception: ob.modifiers.remove(m)
meshes = [ob for ob in sc.objects if ob.type == 'MESH' and not ob.hide_render]
bpy.ops.object.select_all(action='DESELECT')
for ob in meshes: ob.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]; bpy.ops.object.transform_apply(location=True, rotation=True, scale=True); bpy.ops.object.join()
whole = bpy.context.view_layer.objects.active
TL = list(sc['r209_t_lines']) if 'r209_t_lines' in sc else C.T_LINES; LL = list(sc['r209_l_line']) if 'r209_l_line' in sc else C.L_LINE
T1, T2 = max(TL), min(TL); zL = LL[0]
pieces = [('bow', [((T1, 0, 0), (1, 0, 0))], (.16, 0, 0)), ('aft', [((T2, 0, 0), (-1, 0, 0))], (-.16, 0, 0)),
          ('midup', [((T1, 0, 0), (-1, 0, 0)), ((T2, 0, 0), (1, 0, 0)), ((0, 0, zL), (0, 0, 1))], (0, 0, .06)),
          ('midlo', [((T1, 0, 0), (-1, 0, 0)), ((T2, 0, 0), (1, 0, 0)), ((0, 0, zL), (0, 0, -1))], (0, 0, -.06))]
for nm, planes, off in pieces:
    bm = bmesh.new(); bm.from_mesh(whole.data)
    for co, no in planes:
        g = bm.verts[:] + bm.edges[:] + bm.faces[:]
        bmesh.ops.bisect_plane(bm, geom=g, plane_co=co, plane_no=no, clear_inner=True)
    bmesh.ops.translate(bm, verts=bm.verts, vec=off)
    me = bpy.data.meshes.new(nm); bm.to_mesh(me); bm.free()
    for m in whole.data.materials: me.materials.append(m)
    ob = bpy.data.objects.new(nm, me); sc.collection.objects.link(ob)
whole.hide_render = True
o = cam('brk', (1.10, 1.95, .80), target, lens=45, res=(1600, 900)); shot('break')      # from the bow quarter: the aft faces of each cut
o = cam('brk2', (-1.10, 1.95, .80), target, lens=45, res=(1600, 900)); shot('break2')   # from the stern quarter: the forward faces
print('[209] RENDER DONE', CELL, flush=True)
