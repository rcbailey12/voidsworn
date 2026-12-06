# Issue 3078 (R554 Blender and Godot parity, Neon review 3070 item 3): the one Blender battle view. paint_sheet.py's cam170
# and tools/blender/r209/render.py's battle shot both come from here, so neither can drift from the other or from the game.
#   camera  godot/render/camera_rig.gd: vertical fov, home pitch b (from straight down) and home radius, bow to screen right,
#           the hull at its drawn length on the board (board_size.py, from hull_table.gd), the middle 640 x 360 of a
#           1920 x 1080 screen, never scaled
#   light   godot/render/look.gd Ship Look V2 (on by default, R426): the key at V2_KEY_DIR (the calibrated key of scenes
#           with no Hollow Sun), its specular share, the fill, the flat ambient and the LookRim back light that follows the
#           camera (look_rim.gd), all read from look.gd, never copied (R490). The battle's sky reflections (world.gd) and
#           a seeded Hollow Sun direction are not here: Godot look_bench c170 stays the picture that approves a look.
# The numbers and the projection are plain Python (contrib/opus/tools/battle_view_selftest.py runs them without Blender);
# only add_camera, add_light and lift_albedo need bpy. Both previews also take the same albedo lift: the faction's V2 diffuse
# lift (faction_lift), whatever lift a sheet's other views use.
#   python3 tools/blender/build_sheets/battle_view.py 9.5 Destroyer   -> the camera and the hull's length in screen pixels
import json, math, os, re, sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import board_size

ROOT = board_size.ROOT
SCREEN = (1920, 1080)   # the screen the game is judged at (RULEBOOK 1.2 captures, a4_shots.gd)
CROP = (640, 360)       # the middle of it, at true pixel size
LIFT_NODE = 'albedo_lift'


def _text(path):
    return (ROOT / path).read_text(encoding='utf8')


def _num(text, pattern, path):
    m = re.search(pattern, text)
    if not m:
        raise ValueError(f'{path}: no match for {pattern}')
    return float(m[1])


def game_camera():
    """camera_rig.gd: the vertical field of view (degrees), the home pitch b (radians from straight down) and home radius"""
    p = 'godot/render/camera_rig.gd'; t = _text(p)
    return dict(fov=_num(t, r'\n\tfov = ([0-9.]+)', p), b=_num(t, r'\nvar home_b := ([0-9.]+)', p),
                r=_num(t, r'\nvar home_r := ([0-9.]+)', p))


def camera_numbers(length, cls='', radius=None):
    """The battle camera for a recipe model one unit long whose ship has class length `length` and class `cls`.
    Blender frame: z up, bow +x, camera on the -y side; Godot (x, y, z) is Blender (x, -z, y) (camera_rig.gd _set_pose at
    a = -PI/2 puts the camera at (0, r cos b, r sin b))."""
    g = game_camera(); r = float(radius or g['r']); drawn = board_size.drawn_length(float(length), cls)
    dist = r / drawn                     # model units: the model is one unit long and the game draws it `drawn` long
    b = g['b']
    angle_y = 2 * math.atan(math.tan(math.radians(g['fov']) / 2) * CROP[1] / SCREEN[1])
    return dict(drawn=drawn, dist=dist, b=b, fov=g['fov'], radius=r, angle_y=angle_y, res=CROP,
                location=(0.0, -math.sin(b) * dist, math.cos(b) * dist))


def _sub(a, b): return tuple(x - y for x, y in zip(a, b))
def _dot(a, b): return sum(x * y for x, y in zip(a, b))
def _cross(a, b): return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
def _unit(a): n = math.sqrt(_dot(a, a)); return tuple(x / n for x in a)


def basis(cam):
    """forward, right, up of a camera at cam['location'] looking at the origin with z up"""
    f = _unit(_sub((0, 0, 0), cam['location'])); r = _unit(_cross(f, (0, 0, 1))); u = _cross(r, f)
    return f, r, u


def project(cam, point):
    """pixel (x, y) of a model point in the crop, a pinhole with cam['angle_y'] across the crop height"""
    f, r, u = basis(cam); d = _sub(point, cam['location']); z = _dot(d, f)
    k = cam['res'][1] / 2 / math.tan(cam['angle_y'] / 2)
    return cam['res'][0] / 2 + k * _dot(d, r) / z, cam['res'][1] / 2 - k * _dot(d, u) / z


def hull_px(cam, half=0.5):
    """the on-screen length in pixels of the model's bow to stern line (x from -half to +half)"""
    a, b = project(cam, (-half, 0, 0)), project(cam, (half, 0, 0))
    return math.hypot(a[0] - b[0], a[1] - b[1])


def game_px(length, cls=''):
    """the same length from the game's own rule (camera_rig.gd: half the window height spans tan(fov / 2) * distance), for a
    hull lying across the screen at the camera's target"""
    g = game_camera(); drawn = board_size.drawn_length(float(length), cls)
    return drawn * (SCREEN[1] / 2) / (math.tan(math.radians(g['fov']) / 2) * g['r'])


def look_numbers():
    """look.gd: the V2 key, fill, ambient and rim, with the directions and colours (Godot frame)"""
    p = 'godot/render/look.gd'; t = _text(p)
    vec = lambda name: tuple(float(x) for x in re.search(r'const %s := (?:Vector3|Color)\(([^)]*)\)' % name, t)[1].split(','))
    v2 = t[t.index('const V2 := {'):]
    rim = t[t.index('const RIM := {'):].split('\n', 1)[0]
    n = lambda src, key: _num(src, r'"%s": ([0-9.]+)' % key, p)
    read = {}
    for fac, vals in re.findall(r'"(\w+)": \[([0-9., ]+)\]', v2[v2.index('"read"'):v2.index('"pearl_glow_cap"')]):
        read[fac] = [float(x) for x in vals.split(',')]
    return dict(key_dir=vec('V2_KEY_DIR'), key_col=vec('KEY_COL'), fill_dir=vec('FILL_DIR'), fill_col=vec('FILL_COL'),
                key=n(v2, 'key'), key_spec=n(v2, 'key_spec'), fill=n(v2, 'fill'), ambient=n(v2, 'ambient'),
                ambient_col=tuple(float(x) for x in re.search(r'ambient_light_color = Color\(([^)]*)\)', t)[1].split(',')),
                rim=n(v2, 'rim_energy'), rim_spec=n(v2, 'rim_spec'), rim_alpha=n(rim, 'alpha'),
                rim_col=tuple(float(x) for x in re.search(r'"color": Color\(([^)]*)\)', rim)[1].split(',')), read=read)


def scene_ship(sc):
    """(class length, class, faction) of the ship in a stage 5 blend, from the build contract's scene properties"""
    Lw = float(sc.get('r209_length_world', 0) or 0); game = str(sc.get('r209_game_ship', '') or ''); cls = fac = ''
    if game:
        try:
            sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), 'recipe')); import gamedata
            cls = str(gamedata.ship_attr(game, 'cls', default='') or ''); fac = str(gamedata.ship_attr(game, 'fac', default='') or '')
        except Exception as e:
            print('battle view: no class for %s (%s); size curve only' % (game, e))
    return Lw, cls, fac


def add_camera(sc, length, cls='', name='battle'):
    """a Blender camera object for the battle view, made the scene camera at 640 x 360"""
    import bpy
    from mathutils import Vector
    n = camera_numbers(length, cls)
    c = bpy.data.cameras.new(name); o = bpy.data.objects.new(name, c); sc.collection.objects.link(o)
    o.location = Vector(n['location']); o.rotation_euler = (-o.location).to_track_quat('-Z', 'Y').to_euler()
    c.type = 'PERSP'; c.sensor_fit = 'VERTICAL'; c.angle_y = n['angle_y']; c.clip_start = .01; c.clip_end = n['dist'] * 3
    sc.camera = o; sc.render.resolution_x, sc.render.resolution_y = n['res']; sc.render.resolution_percentage = 100
    print('battle view: class length %.2f (%s) draws %.2f world units; camera %.3f model units off at pitch %.2f, fov %.0f; '
          'hull %.1f px long on a 1920 x 1080 screen' % (length, cls or 'no class', n['drawn'], n['dist'], n['b'], n['fov'],
                                                          hull_px(n)), flush=True)
    return o


def _sun(sc, name, travel, col, energy, diffuse=True, glossy=True, shadow=True):
    import bpy
    from mathutils import Vector
    L = bpy.data.lights.new(name, 'SUN'); L.energy = energy * math.pi; L.color = col[:3]; L.angle = math.radians(1.5)
    L.use_shadow = shadow
    o = bpy.data.objects.new(name, L); sc.collection.objects.link(o)
    o.rotation_euler = Vector(travel).normalized().to_track_quat('-Z', 'Y').to_euler()
    o.visible_diffuse = diffuse; o.visible_transmission = diffuse; o.visible_glossy = glossy
    return o


def add_light(sc, cam_obj, faction=''):
    """replace the scene's lights and world with the game's V2 battle light for this camera. A Godot light of energy E lights
    a white diffuse face to E; a Blender sun needs E * pi. Godot's light_specular share is a second, glossy-only sun. The
    Glasswright pearl takes no rim light (look_rim.gd look_rim_none, R545)."""
    import bpy
    from mathutils import Vector
    L = look_numbers(); g2b = lambda v: (v[0], -v[2], v[1])
    for o in [o for o in sc.objects if o.type == 'LIGHT']: bpy.data.objects.remove(o)
    sc.view_settings.view_transform = 'AgX'; sc.view_settings.look = 'None'; sc.view_settings.exposure = 0.0
    sc.render.film_transparent = False
    w = bpy.data.worlds.new('battle'); sc.world = w; w.use_nodes = True; nt = w.node_tree
    amb = nt.nodes['Background']; amb.inputs['Color'].default_value = tuple(c * L['ambient'] * L['key'] for c in L['ambient_col'][:3]) + (1,)
    amb.inputs['Strength'].default_value = 1.0
    # the flat ambient lights diffuse only; the camera and glossy rays see the dead-star sky, near black
    dark = nt.nodes.new('ShaderNodeBackground'); dark.inputs['Color'].default_value = (.004, .004, .005, 1)
    lp = nt.nodes.new('ShaderNodeLightPath'); m1 = nt.nodes.new('ShaderNodeMixShader'); m2 = nt.nodes.new('ShaderNodeMixShader')
    nt.links.new(lp.outputs['Is Camera Ray'], m1.inputs[0]); nt.links.new(amb.outputs[0], m1.inputs[1]); nt.links.new(dark.outputs[0], m1.inputs[2])
    nt.links.new(lp.outputs['Is Glossy Ray'], m2.inputs[0]); nt.links.new(m1.outputs[0], m2.inputs[1]); nt.links.new(dark.outputs[0], m2.inputs[2])
    nt.links.new(m2.outputs[0], nt.nodes['World Output'].inputs[0])
    key = g2b(L['key_dir'])
    _sun(sc, 'key', key, L['key_col'], L['key'], glossy=False)
    _sun(sc, 'key_spec', key, L['key_col'], L['key'] * L['key_spec'], diffuse=False)
    _sun(sc, 'fill', g2b(L['fill_dir']), L['fill_col'], L['fill'] * L['key'], shadow=False)
    if faction == 'ithar':
        return
    # LookRim (look_rim.gd _follow): from the camera's line of sight tipped up by alpha about its right axis, shining back
    # toward the camera; light_specular is its spec share
    mw = cam_obj.matrix_world; f = -Vector(mw.col[2][:3]).normalized(); r = Vector(mw.col[0][:3]).normalized()
    a = math.radians(L['rim_alpha']); to_light = (f * math.cos(a) + r.cross(f) * math.sin(a)).normalized()
    _sun(sc, 'rim', tuple(-to_light), L['rim_col'], L['rim'], glossy=False, shadow=False)
    _sun(sc, 'rim_spec', tuple(-to_light), L['rim_col'], L['rim'] * L['rim_spec'], diffuse=False, shadow=False)


def faction_lift(faction):
    """the game's diffuse lift for a faction's hull (look.gd V2 read[0]); 1.0 for an unknown faction"""
    return float(look_numbers()['read'].get(faction, [1.0])[0])


def lift_albedo(sc, k):
    """multiply every baked hull and parts base colour (materials marked p3_textured) by k in linear light, as the game
    does. One node per material, named LIFT_NODE: calling it again sets the new factor, so paint_sheet's sheet lift and the
    battle view's faction lift can never stack, and lift_albedo(sc, 1.0) puts the paint back."""
    import bpy
    n = 0
    for m in bpy.data.materials:
        if not m.get('p3_textured') or not m.use_nodes: continue
        nt = m.node_tree; mul = nt.nodes.get(LIFT_NODE)
        if mul is None:
            bs = nt.nodes.get('Principled BSDF')
            if bs is None or not bs.inputs['Base Color'].links: continue
            src = bs.inputs['Base Color'].links[0].from_socket
            mul = nt.nodes.new('ShaderNodeMix'); mul.name = LIFT_NODE; mul.data_type = 'RGBA'; mul.blend_type = 'MULTIPLY'
            mul.inputs[0].default_value = 1; nt.links.new(src, mul.inputs[6]); nt.links.new(mul.outputs[2], bs.inputs['Base Color'])
        mul.inputs[7].default_value = (k, k, k, 1); n += 1
    return n


if __name__ == '__main__':
    n = camera_numbers(float(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else '')
    print(json.dumps(dict(n, hull_px=round(hull_px(n), 2), game_px=round(game_px(float(sys.argv[1]), sys.argv[2] if len(sys.argv) > 2 else ''), 2)), indent=1))
