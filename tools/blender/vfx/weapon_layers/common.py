"""Shared helpers for the issue 2436 weapon layer recipes (R492, RULEBOOK 6.9a).

Every visible layer piece is an authored Blender bake: a Mantaflow gas, a particle spray of real curved threads, a
mesh shell, or a branching arc, rendered into 16 frames that pack_weapons.py turns into the same colour, flow and
thickness atlases the runtime already reads (fx_weapons._weapon_gas). A recipe file under this folder holds:

  KINDS = {'lw_<layer>_<piece>': dict(..., custom=True), ...}   # custom=False kinds are Mantaflow gas (bake_weapons.py)
  def bake(kind, cfg, out, args, render_device) -> dict        # only for custom kinds

Rules the bakes keep (RULEBOOK 6.4, 6.9a): white or near-white emission (the runtime tints with the faction weapon
colour from faction_looks.json, so no faction colour is baked in), no straight-line sparks (every thread curves), the
frames read from the centre of the tile outwards along +Y (the runtime turns +Y onto the shot axis or the surface
normal), and a cell stays inside its tile.
"""
import math, random
import bpy
from mathutils import Vector

FRAMES = 16


def scene(frames=32):
    sc = bpy.context.scene
    sc.frame_start = 1; sc.frame_end = frames; sc.render.fps = 30; sc.gravity = (0, 0, 0)
    return sc


def setup_render(sc, args, render_device, ortho=4.0, ambient=0.0):
    """Cycles, transparent film, one ortho camera looking down -Z at the XY plane. Returns the device names."""
    sc.render.engine = 'CYCLES'; sc.cycles.samples = args.samples; sc.cycles.use_denoising = True
    names = render_device(sc)
    sc.render.resolution_x = args.tile; sc.render.resolution_y = args.tile; sc.render.resolution_percentage = 100
    sc.render.film_transparent = True; sc.render.image_settings.file_format = 'PNG'
    sc.render.image_settings.color_mode = 'RGBA'; sc.render.image_settings.color_depth = '8'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    w = bpy.data.worlds.new('dark'); w.use_nodes = True
    w.node_tree.nodes['Background'].inputs[0].default_value = (.10, .075, .15, 1)
    w.node_tree.nodes['Background'].inputs[1].default_value = ambient
    sc.world = w
    camd = bpy.data.cameras.new('ortho'); camd.type = 'ORTHO'; camd.ortho_scale = ortho
    cam = bpy.data.objects.new('camera', camd); sc.collection.objects.link(cam); cam.location = (0, 0, 8); sc.camera = cam
    return names


def emissive(name, color=(1, 1, 1, 1), strength=6.0, alpha=1.0):
    """A material that only glows (no faction colour: the runtime tints it). Alpha follows the emission so the
    thickness channel reads the glow."""
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial'); em = nt.nodes.new('ShaderNodeEmission')
    em.inputs['Color'].default_value = color; em.inputs['Strength'].default_value = strength
    if alpha < 1.0:
        mix = nt.nodes.new('ShaderNodeMixShader'); tr = nt.nodes.new('ShaderNodeBsdfTransparent')
        mix.inputs['Fac'].default_value = alpha
        nt.links.new(tr.outputs[0], mix.inputs[1]); nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs['Surface'])
    else:
        nt.links.new(em.outputs[0], out.inputs['Surface'])
    if hasattr(m, 'blend_method'):
        m.blend_method = 'BLEND'
    return m


def thread(name, pts, bevel, mat):
    """A tapered glowing curve through pts (Vector list): one spark thread. Never straight: callers bend pts."""
    cu = bpy.data.curves.new(name, 'CURVE'); cu.dimensions = '3D'; cu.bevel_depth = bevel; cu.bevel_resolution = 2
    sp = cu.splines.new('POLY'); sp.points.add(len(pts) - 1)
    for i, q in enumerate(pts):
        sp.points[i].co = (q.x, q.y, q.z, 1); sp.points[i].radius = max(0.05, 1.0 - i / max(1, len(pts) - 1))
    ob = bpy.data.objects.new(name, cu); bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def bent_path(origin, direction, length, bend, steps=10, rng=None):
    """Points along a path that leaves origin along direction and curls sideways by bend (radians over the length)."""
    rng = rng or random
    d = Vector(direction).normalized(); side = Vector((-d.y, d.x, 0)); pts = [Vector(origin)]
    ang = 0.0; p = Vector(origin)
    for i in range(1, steps + 1):
        ang += bend / steps * (0.7 + 0.6 * rng.random())
        step = (d * math.cos(ang) + side * math.sin(ang)) * (length / steps)
        p = p + step; pts.append(p.copy())
    return pts


def render_frames(sc, folder, frame_of, frames=FRAMES):
    """Render frames 0..15 to folder/lit_XX.png. frame_of(i) sets the scene up for cell i (keyframes or direct edits)."""
    folder.mkdir(parents=True, exist_ok=True)
    for i in range(frames):
        frame_of(i)
        sc.render.filepath = str(folder / ('lit_%02d.png' % i)); bpy.ops.render.render(write_still=True)


def record(kind, device_names, **extra):
    r = dict(kind=kind, frames=FRAMES, device=device_names, authored=True)
    r.update(extra)
    return r
