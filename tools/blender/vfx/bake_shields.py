"""Blender 4.5 LTS Cycles GPU baker for issue 3323 authored shield atlases (RULEBOOK 6.9a).

Bakes six genuine 3D Blender Cycles asset sets (no Pillow/Python-drawn masks):
  1. shield_sunward_surface     512x512 seamless tileable 4-pass RGBA (veil filigree, Voronoi cracks, plate IDs, micro-veins)
  2. shield_meridian_surface    512x512 seamless tileable 4-pass RGBA (beveled hex lattice, hex rim, cell IDs, inner conduits)
  3. shield_hullbreaker_surface 512x512 seamless tileable 4-pass RGBA (salvaged patch field, welded seams, patch IDs, arc grit)
  4. shield_glasswright_surface 512x512 seamless tileable 4-pass RGBA (blown-glass caustics, crystal bevel ridges, facet IDs, glints)
  5. shield_ripple_atlas        16-frame 4-pass animated 3D shockwave rings, splash halo, organic plasma core, caustic veins
  6. shield_events_atlas        16-frame 4-pass animated 3D ion-lock lightning core/sheath, regen/collapse wave ribbon, breach knot

Pack outputs into godot/fx/atlases/shields/ with tools/blender/vfx/pack_shields.py.

Usage (always through tmo.bat on the PC):
  set PC_GPU_MODE=shared
  set PC_GPU_RAM_GB=8
  set PC_GPU_VRAM_GB=4
  tmo.bat 600 blender.exe -b -t 8 -P tools/blender/vfx/bake_shields.py -- OUT [--tile 512] [--flip-tile 256] [--samples 32]
"""
import argparse
import json
import math
import pathlib
import random
import sys
import time

import bpy
from mathutils import Vector

PERIOD = 4.0
HALF = PERIOD * 0.5
FRAMES = 16


def parse_args():
    p = argparse.ArgumentParser()
    p.add_argument("out")
    p.add_argument("--tile", type=int, default=512)
    p.add_argument("--flip-tile", type=int, default=256)
    p.add_argument("--samples", type=int, default=24)
    p.add_argument("--kinds", default="")
    p.add_argument("--cpu", action="store_true")
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else sys.argv[1:]
    return p.parse_args(argv)


def setup_device(sc, use_cpu):
    if use_cpu:
        sc.cycles.device = "CPU"
        return ["CPU"]
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for backend in ("OPTIX", "CUDA"):
        try:
            prefs.compute_device_type = backend
            prefs.get_devices()
            devs = [d for d in prefs.devices if d.type == backend]
            if devs:
                for d in prefs.devices:
                    d.use = d.type == backend
                sc.cycles.device = "GPU"
                print("CYCLES_GPU", [(d.name, d.type) for d in devs], flush=True)
                return [d.name for d in devs]
        except Exception:
            continue
    sc.cycles.device = "CPU"
    return ["CPU"]


def reset_scene(res_x, res_y, samples, use_cpu, ortho=PERIOD, denoise=False):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = denoise
    sc.cycles.max_bounces = 2
    sc.cycles.diffuse_bounces = 1
    sc.cycles.glossy_bounces = 1
    sc.cycles.transparent_max_bounces = 8
    devs = setup_device(sc, use_cpu)
    sc.render.resolution_x = res_x
    sc.render.resolution_y = res_y
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.view_settings.exposure = 0.0
    sc.view_settings.gamma = 1.0
    w = bpy.data.worlds.new("black")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.0
    sc.world = w
    camd = bpy.data.cameras.new("ortho")
    camd.type = "ORTHO"
    camd.ortho_scale = ortho
    camd.clip_start = 0.1
    camd.clip_end = 50.0
    cam = bpy.data.objects.new("camera", camd)
    sc.collection.objects.link(cam)
    cam.location = (0.0, 0.0, 10.0)
    sc.camera = cam
    return sc, devs


def mat_emissive(name, rgb, strength=1.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (rgb[0], rgb[1], rgb[2], 1.0)
    em.inputs["Strength"].default_value = strength
    if alpha < 0.999:
        mix = nt.nodes.new("ShaderNodeMixShader")
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix.inputs["Fac"].default_value = alpha
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    else:
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_emissive_noise(name, base_rgb, scale=6.0, detail=6.0, strength=1.0, contrast=1.6, alpha=1.0):
    """Cycles shader modulating emission with 3D procedural micro-variation across 3D geometry."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    ns = nt.nodes.new("ShaderNodeTexNoise")
    ns.inputs["Scale"].default_value = scale
    ns.inputs["Detail"].default_value = detail
    ns.inputs["Roughness"].default_value = 0.6
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    ramp.color_ramp.elements[0].position = max(0.05, 0.5 - 0.45 / contrast)
    ramp.color_ramp.elements[0].color = (base_rgb[0] * 0.25, base_rgb[1] * 0.25, base_rgb[2] * 0.25, 1.0)
    ramp.color_ramp.elements[1].position = min(0.95, 0.5 + 0.45 / contrast)
    ramp.color_ramp.elements[1].color = (base_rgb[0], base_rgb[1], base_rgb[2], 1.0)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = strength
    nt.links.new(tc.outputs["Object"], ns.inputs["Vector"])
    nt.links.new(ns.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    if alpha < 0.999:
        mix = nt.nodes.new("ShaderNodeMixShader")
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        mix.inputs["Fac"].default_value = alpha
        nt.links.new(tr.outputs[0], mix.inputs[1])
        nt.links.new(em.outputs[0], mix.inputs[2])
        nt.links.new(mix.outputs[0], out.inputs["Surface"])
    else:
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def mat_soft_tube(name, strength=1.0, power=2.2, alpha=1.0):
    """Cycles shader that feathers cylindrical tubes smoothly to zero at their silhouette edge."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.5
    inv = nt.nodes.new("ShaderNodeMath")
    inv.operation = "SUBTRACT"
    inv.inputs[0].default_value = 1.0
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = power
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.inputs[1].default_value = alpha
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    em.inputs["Strength"].default_value = strength
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lw.outputs["Facing"], inv.inputs[1])
    nt.links.new(inv.outputs[0], pw.inputs[0])
    nt.links.new(pw.outputs[0], mul.inputs[0])
    nt.links.new(mul.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def mat_feathered_veil(name, u_phase):
    """Wide softly feathered vertical energy veil for shield_events B channel (zero hard polygon edges)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    # Center X around 0.5 (range -0.5..0.5), add subtle seamless Y-periodic undulation
    # Period in Y = 4.0 (ortho PERIOD), so Generated Y in 0..1 wraps seamlessly via sin(2*pi*y)
    ymul = nt.nodes.new("ShaderNodeMath")
    ymul.operation = "MULTIPLY"
    ymul.inputs[1].default_value = math.tau * 2.0
    yadd = nt.nodes.new("ShaderNodeMath")
    yadd.operation = "ADD"
    yadd.inputs[1].default_value = u_phase * math.tau
    ysin = nt.nodes.new("ShaderNodeMath")
    ysin.operation = "SINE"
    yamp = nt.nodes.new("ShaderNodeMath")
    yamp.operation = "MULTIPLY"
    yamp.inputs[1].default_value = 0.045
    xsub = nt.nodes.new("ShaderNodeMath")
    xsub.operation = "SUBTRACT"
    xsub.inputs[1].default_value = 0.5
    xwob = nt.nodes.new("ShaderNodeMath")
    xwob.operation = "ADD"
    xabs = nt.nodes.new("ShaderNodeMath")
    xabs.operation = "ABSOLUTE"
    # Bell curve: 0 at center -> 1, fading softly to 0 by |x| = 0.44
    xdiv = nt.nodes.new("ShaderNodeMath")
    xdiv.operation = "DIVIDE"
    xdiv.inputs[1].default_value = 0.44
    xclamp = nt.nodes.new("ShaderNodeClamp")
    xinv = nt.nodes.new("ShaderNodeMath")
    xinv.operation = "SUBTRACT"
    xinv.inputs[0].default_value = 1.0
    # Smoothstep-like bell: (1 - t)^2.4
    xpow = nt.nodes.new("ShaderNodeMath")
    xpow.operation = "POWER"
    xpow.inputs[1].default_value = 2.4
    # Subtle fine longitudinal shimmer along Y (seamless via 4-cycle cosine)
    ymul2 = nt.nodes.new("ShaderNodeMath")
    ymul2.operation = "MULTIPLY"
    ymul2.inputs[1].default_value = math.tau * 3.0
    yadd2 = nt.nodes.new("ShaderNodeMath")
    yadd2.operation = "ADD"
    yadd2.inputs[1].default_value = -u_phase * math.tau
    ycos2 = nt.nodes.new("ShaderNodeMath")
    ycos2.operation = "COSINE"
    ymod = nt.nodes.new("ShaderNodeMapRange")
    ymod.inputs["From Min"].default_value = -1.0
    ymod.inputs["From Max"].default_value = 1.0
    ymod.inputs["To Min"].default_value = 0.72
    ymod.inputs["To Max"].default_value = 1.0
    final_mul = nt.nodes.new("ShaderNodeMath")
    final_mul.operation = "MULTIPLY"
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    em.inputs["Strength"].default_value = 1.0
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(tc.outputs["Generated"], sep.inputs["Vector"])
    nt.links.new(sep.outputs["Y"], ymul.inputs[0])
    nt.links.new(ymul.outputs[0], yadd.inputs[0])
    nt.links.new(yadd.outputs[0], ysin.inputs[0])
    nt.links.new(ysin.outputs[0], yamp.inputs[0])
    nt.links.new(sep.outputs["X"], xsub.inputs[0])
    nt.links.new(xsub.outputs[0], xwob.inputs[0])
    nt.links.new(yamp.outputs[0], xwob.inputs[1])
    nt.links.new(xwob.outputs[0], xabs.inputs[0])
    nt.links.new(xabs.outputs[0], xdiv.inputs[0])
    nt.links.new(xdiv.outputs[0], xclamp.inputs["Value"])
    nt.links.new(xclamp.outputs[0], xinv.inputs[1])
    nt.links.new(xinv.outputs[0], xpow.inputs[0])
    nt.links.new(sep.outputs["Y"], ymul2.inputs[0])
    nt.links.new(ymul2.outputs[0], yadd2.inputs[0])
    nt.links.new(yadd2.outputs[0], ycos2.inputs[0])
    nt.links.new(ycos2.outputs[0], ymod.inputs["Value"])
    nt.links.new(xpow.outputs[0], final_mul.inputs[0])
    nt.links.new(ymod.outputs[0], final_mul.inputs[1])
    nt.links.new(final_mul.outputs[0], mix.inputs["Fac"])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def add_mesh_object(name, verts, faces, mat=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    ob = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(ob)
    if mat is not None:
        mesh.materials.append(mat)
    return ob


def add_curve_object(name, pts, bevel, mat, cyclic=False, radius_fn=None):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = bevel
    cu.bevel_resolution = 2
    sp = cu.splines.new("POLY")
    sp.points.add(len(pts) - 1)
    for i, p in enumerate(pts):
        sp.points[i].co = (p[0], p[1], p[2], 1.0)
        if radius_fn is not None:
            sp.points[i].radius = radius_fn(i, len(pts))
    sp.use_cyclic_u = cyclic
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def clear_non_camera():
    for ob in list(bpy.data.objects):
        if ob.type != "CAMERA":
            bpy.data.objects.remove(ob, do_unlink=True)
    for m in list(bpy.data.meshes):
        if m.users == 0:
            bpy.data.meshes.remove(m)
    for c in list(bpy.data.curves):
        if c.users == 0:
            bpy.data.curves.remove(c)
    for mat in list(bpy.data.materials):
        if mat.users == 0:
            bpy.data.materials.remove(mat)


def clip_polygon_halfplane(poly, origin, normal):
    """Clip 2D polygon to half-plane dot(p - origin, normal) <= 0."""
    if not poly:
        return []
    out = []
    n = len(poly)
    for i in range(n):
        a = poly[i]
        b = poly[(i + 1) % n]
        da = (a[0] - origin[0]) * normal[0] + (a[1] - origin[1]) * normal[1]
        db = (b[0] - origin[0]) * normal[0] + (b[1] - origin[1]) * normal[1]
        if da <= 0.0:
            out.append(a)
        if (da <= 0.0) != (db <= 0.0):
            t = da / (da - db)
            out.append((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
    return out


def periodic_voronoi_cells(seeds, period=PERIOD):
    """Exact periodic Voronoi cells on [-period/2, period/2]^2 tiled across 3x3 neighbours."""
    tiled = []
    for ox in (-period, 0.0, period):
        for oy in (-period, 0.0, period):
            for idx, (sx, sy) in enumerate(seeds):
                tiled.append((sx + ox, sy + oy, idx))
    cells = []
    margin = period * 0.85
    for idx, (sx, sy) in enumerate(seeds):
        poly = [
            (sx - margin, sy - margin),
            (sx + margin, sy - margin),
            (sx + margin, sy + margin),
            (sx - margin, sy + margin),
        ]
        for nx, ny, _ in tiled:
            dx = nx - sx
            dy = ny - sy
            if dx * dx + dy * dy < 1e-8:
                continue
            mid = ((sx + nx) * 0.5, (sy + ny) * 0.5)
            poly = clip_polygon_halfplane(poly, mid, (dx, dy))
            if len(poly) < 3:
                break
        if len(poly) >= 3:
            cells.append((idx, (sx, sy), poly))
    return cells


def shrink_polygon(poly, center, factor):
    cx, cy = center
    return [(cx + (x - cx) * factor, cy + (y - cy) * factor) for x, y in poly]


def polygon_centroid(poly):
    n = len(poly)
    return (sum(p[0] for p in poly) / n, sum(p[1] for p in poly) / n)


def add_tiled_polygon_plate(name, poly, z_base, z_peak, mat_center, mat_rim=None, inset=0.86):
    """Add a 3D faceted/beveled plate tiled 3x3 for seamless wrapping."""
    cx, cy = polygon_centroid(poly)
    inner = shrink_polygon(poly, (cx, cy), inset)
    verts = []
    faces = []
    rim_verts = []
    rim_faces = []
    n = len(poly)
    for ox in (-PERIOD, 0.0, PERIOD):
        for oy in (-PERIOD, 0.0, PERIOD):
            if abs(cx + ox) > PERIOD * 0.95 or abs(cy + oy) > PERIOD * 0.95:
                continue
            base_i = len(verts)
            verts.append((cx + ox, cy + oy, z_peak))
            for x, y in inner:
                verts.append((x + ox, y + oy, z_base))
            for k in range(n):
                faces.append((base_i, base_i + 1 + k, base_i + 1 + (k + 1) % n))
            if mat_rim is not None:
                rb = len(rim_verts)
                for x, y in poly:
                    rim_verts.append((x + ox, y + oy, z_base - 0.02))
                for x, y in inner:
                    rim_verts.append((x + ox, y + oy, z_base + 0.01))
                for k in range(n):
                    k2 = (k + 1) % n
                    rim_faces.append((rb + k, rb + k2, rb + n + k2, rb + n + k))
    if verts:
        add_mesh_object(name + "_core", verts, faces, mat_center)
    if rim_verts and mat_rim is not None:
        add_mesh_object(name + "_rim", rim_verts, rim_faces, mat_rim)


def add_tiled_edge_ribbons(name, poly, bevel, z_val, mat, jagged=0.0, rng=None):
    """Add 3D glowing beveled edge curves along a polygon boundary, tiled 3x3."""
    cx, cy = polygon_centroid(poly)
    n = len(poly)
    for ox in (-PERIOD, 0.0, PERIOD):
        for oy in (-PERIOD, 0.0, PERIOD):
            if abs(cx + ox) > PERIOD * 0.95 or abs(cy + oy) > PERIOD * 0.95:
                continue
            pts = []
            for k in range(n):
                a = poly[k]
                b = poly[(k + 1) % n]
                pts.append((a[0] + ox, a[1] + oy, z_val))
                if jagged > 0.0 and rng is not None:
                    mx = (a[0] + b[0]) * 0.5
                    my = (a[1] + b[1]) * 0.5
                    # Canonicalize edge direction so both neighbouring cells displace their shared edge identically
                    if (a[0], a[1]) <= (b[0], b[1]):
                        dx, dy = b[0] - a[0], b[1] - a[1]
                    else:
                        dx, dy = a[0] - b[0], a[1] - b[1]
                    ln = math.hypot(dx, dy)
                    if ln > 1e-5:
                        h = math.sin((mx * 17.3 + my * 31.7) * 2.1) * jagged * ln
                        pts.append((mx + (-dy / ln) * h + ox, my + (dx / ln) * h + oy, z_val))
            add_curve_object(f"{name}_{ox:.0f}_{oy:.0f}", pts, bevel, mat, cyclic=True)


def add_periodic_wave_filaments(name, count, seed, z_val, bevel, amp, freq, mat, angle_deg=0.0):
    """Seamless periodic 3D wavy glowing ribbons tiled across the 4x4 ortho domain."""
    rng = random.Random(seed)
    ca = math.cos(math.radians(angle_deg))
    sa = math.sin(math.radians(angle_deg))
    for i in range(count):
        base_y = -HALF + (i + 0.5) * (PERIOD / count) + rng.uniform(-0.08, 0.08)
        phase1 = rng.uniform(0.0, math.tau)
        phase2 = rng.uniform(0.0, math.tau)
        a1 = amp * rng.uniform(0.65, 1.25)
        a2 = amp * rng.uniform(0.25, 0.55)
        steps = 48
        base_pts = []
        for s in range(steps + 1):
            u = s / steps
            x = -HALF + u * PERIOD
            y = base_y + a1 * math.sin(u * math.tau * freq + phase1) + a2 * math.sin(u * math.tau * (freq * 2) + phase2)
            base_pts.append((x, y))
        for ox in (-PERIOD, 0.0, PERIOD):
            for oy in (-PERIOD, 0.0, PERIOD):
                pts = []
                for x, y in base_pts:
                    rx = (x + ox) * ca - (y + oy) * sa
                    ry = (x + ox) * sa + (y + oy) * ca
                    pts.append((rx, ry, z_val))
                add_curve_object(f"{name}_{i}_{ox:.0f}_{oy:.0f}", pts, bevel, mat, cyclic=False)


def render_pass(sc, path):
    sc.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


# ------------------------------------------------------------------ Surface Bakes (4 factions)

def bake_sunward_surface(out, args):
    """Sunward Crusade: gilded woven veil + Voronoi fractured golden armor-veil sheets."""
    folder = out / "shield_sunward_surface"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.tile, args.tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)
    rng = random.Random(332301)
    # Stratified periodic seed points for balanced fracture plates
    seeds = []
    for gx in range(4):
        for gy in range(4):
            sx = -HALF + (gx + 0.22 + rng.random() * 0.56) * (PERIOD / 4.0)
            sy = -HALF + (gy + 0.22 + rng.random() * 0.56) * (PERIOD / 4.0)
            seeds.append((sx, sy))
    cells = periodic_voronoi_cells(seeds)
    ids = [0.10 + 0.84 * (i / max(1, len(cells) - 1)) for i in range(len(cells))]
    rng.shuffle(ids)

    # Pass R: sculpted layered gilded energy veil (overlapping wave filaments + subtle luminous cloth base)
    clear_non_camera()
    base_m = mat_emissive_noise("sun_base", (0.28, 0.28, 0.28), scale=3.2, detail=5.0, strength=1.0, contrast=1.8)
    add_mesh_object("base_plane", [(-3, -3, -0.5), (3, -3, -0.5), (3, 3, -0.5), (-3, 3, -0.5)], [(0, 1, 2, 3)], base_m)
    m_main = mat_emissive("sun_veil_main", (1.0, 1.0, 1.0), 0.92, alpha=0.85)
    m_sub = mat_emissive("sun_veil_sub", (0.72, 0.72, 0.72), 0.72, alpha=0.55)
    add_periodic_wave_filaments("sun_rib_a", 10, 101, 0.10, 0.036, 0.18, 2, m_main, 0.0)
    add_periodic_wave_filaments("sun_rib_b", 8, 102, 0.05, 0.022, 0.24, 3, m_sub, 90.0)
    add_periodic_wave_filaments("sun_rib_c", 6, 103, 0.14, 0.014, 0.14, 2, m_main, 0.0)
    render_pass(sc, folder / "pass_r.png")

    # Pass G: glowing beveled Voronoi fracture cracks + micro-cracks
    clear_non_camera()
    m_crack_halo = mat_emissive("sun_crack_halo", (0.55, 0.55, 0.55), 0.65, alpha=0.55)
    m_crack_core = mat_emissive("sun_crack_core", (1.0, 1.0, 1.0), 1.0, alpha=1.0)
    for idx, center, poly in cells:
        add_tiled_edge_ribbons(f"sun_ch_{idx}", poly, 0.075, 0.02, m_crack_halo, jagged=0.05, rng=rng)
        add_tiled_edge_ribbons(f"sun_cc_{idx}", poly, 0.024, 0.08, m_crack_core, jagged=0.05, rng=rng)
    render_pass(sc, folder / "pass_g.png")

    # Pass B: flat discrete per-plate ID values (3D fractured sheet plates)
    clear_non_camera()
    for idx, center, poly in cells:
        v = ids[idx]
        m_id = mat_emissive(f"sun_id_{idx}", (v, v, v), 1.0)
        add_tiled_polygon_plate(f"sun_plate_{idx}", poly, 0.0, 0.0, m_id, None, inset=1.0)
    render_pass(sc, folder / "pass_b.png")

    # Pass A: fine gilded filigree micro-veins
    clear_non_camera()
    m_fine = mat_emissive("sun_fine", (0.95, 0.95, 0.95), 0.85, alpha=0.75)
    add_periodic_wave_filaments("sun_micro_a", 16, 108, 0.06, 0.012, 0.10, 4, m_fine, 0.0)
    add_periodic_wave_filaments("sun_micro_b", 12, 109, 0.02, 0.010, 0.12, 3, m_fine, 90.0)
    render_pass(sc, folder / "pass_a.png")
    return dict(kind="shield_sunward_surface", tile=args.tile, cells=len(cells), device=devs)


def bake_meridian_surface(out, args):
    """Meridian Directorate: precision 3D beveled hexagonal emitter lattice + per-cell IDs."""
    folder = out / "shield_meridian_surface"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.tile, args.tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)
    rng = random.Random(332302)

    # Exact seamless periodic hex grid on 4.0 x 4.0: 8 columns (4 pairs) x 7 rows
    cols = 8
    rows = 7
    dx = PERIOD / cols           # 0.500
    dy = PERIOD / rows           # 0.57142857
    rx = dx / 1.5                # 0.33333333
    ry = dy / math.sqrt(3.0)     # 0.32991444 (within 1% of rx -> crisp regular hexagons)

    hex_cells = []
    for c in range(cols):
        for r in range(rows):
            cx = -HALF + (c + 0.5) * dx
            cy = -HALF + (r + (0.5 if c % 2 == 0 else 0.0)) * dy
            if cy < -HALF:
                cy += PERIOD
            poly = []
            for k in range(6):
                a = k * (math.tau / 6.0)
                poly.append((cx + math.cos(a) * rx, cy + math.sin(a) * ry))
            hex_cells.append((len(hex_cells), (cx, cy), poly))

    ids = [0.08 + 0.86 * (i / max(1, len(hex_cells) - 1)) for i in range(len(hex_cells))]
    rng.shuffle(ids)

    # Pass R: precision hex lattice frame + faint inner emitter panel glow + bright corner emitter nodes
    clear_non_camera()
    m_panel = mat_emissive("mer_panel", (0.20, 0.20, 0.20), 1.0)
    m_rim = mat_emissive("mer_rim", (0.95, 0.95, 0.95), 1.0)
    m_node = mat_emissive("mer_node", (1.0, 1.0, 1.0), 1.0)
    for idx, (cx, cy), poly in hex_cells:
        add_tiled_polygon_plate(f"mer_cell_{idx}", poly, 0.0, 0.03, m_panel, m_rim, inset=0.84)
        for ox in (-PERIOD, 0.0, PERIOD):
            for oy in (-PERIOD, 0.0, PERIOD):
                if abs(cx + ox) > PERIOD * 0.85 or abs(cy + oy) > PERIOD * 0.85:
                    continue
                for vx, vy in poly[::2]:
                    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=0.026, location=(vx + ox, vy + oy, 0.08))
                    bpy.context.object.data.materials.append(m_node)
    render_pass(sc, folder / "pass_r.png")

    # Pass G: crisp hex border distance glow (1.0 on hex border, smooth bevel falloff into cell interior)
    clear_non_camera()
    m_edge_wide = mat_emissive("mer_ew", (0.45, 0.45, 0.45), 0.75, alpha=0.6)
    m_edge_mid = mat_emissive("mer_em", (0.82, 0.82, 0.82), 0.95, alpha=0.85)
    m_edge_core = mat_emissive("mer_ec", (1.0, 1.0, 1.0), 1.0, alpha=1.0)
    for idx, center, poly in hex_cells:
        add_tiled_edge_ribbons(f"mer_ew_{idx}", poly, 0.052, 0.01, m_edge_wide)
        add_tiled_edge_ribbons(f"mer_em_{idx}", poly, 0.028, 0.04, m_edge_mid)
        add_tiled_edge_ribbons(f"mer_ec_{idx}", poly, 0.013, 0.08, m_edge_core)
    render_pass(sc, folder / "pass_g.png")

    # Pass B: flat per-hex-cell ID value (for cell-by-cell collapse pop)
    clear_non_camera()
    for idx, center, poly in hex_cells:
        v = ids[idx]
        m_id = mat_emissive(f"mer_id_{idx}", (v, v, v), 1.0)
        add_tiled_polygon_plate(f"mer_id_cell_{idx}", poly, 0.0, 0.0, m_id, None, inset=1.0)
    render_pass(sc, folder / "pass_b.png")

    # Pass A: fine inner hex sub-rim & emitter node circuit detail
    clear_non_camera()
    m_sub = mat_emissive("mer_sub", (0.85, 0.85, 0.85), 0.9, alpha=0.8)
    for idx, (cx, cy), poly in hex_cells:
        inner = shrink_polygon(poly, (cx, cy), 0.62)
        add_tiled_edge_ribbons(f"mer_sub_{idx}", inner, 0.011, 0.05, m_sub)
    render_pass(sc, folder / "pass_a.png")
    return dict(kind="shield_meridian_surface", tile=args.tile, cells=len(hex_cells), device=devs)


def bake_hullbreaker_surface(out, args):
    """Ashfall Hullbreakers: salvaged cobbled emitter patches, ragged welded arc seams, gritty pockets."""
    folder = out / "shield_hullbreaker_surface"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.tile, args.tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)
    rng = random.Random(332303)

    # Irregular periodic patch seeds
    seeds = []
    for gx in range(4):
        for gy in range(4):
            sx = -HALF + (gx + 0.14 + rng.random() * 0.72) * (PERIOD / 4.0)
            sy = -HALF + (gy + 0.14 + rng.random() * 0.72) * (PERIOD / 4.0)
            seeds.append((sx, sy))
    cells = periodic_voronoi_cells(seeds)
    ids = [0.08 + 0.86 * (i / max(1, len(cells) - 1)) for i in range(len(cells))]
    rng.shuffle(ids)

    # Pass R: rough uneven salvaged emitter patches with blotchy intensity variation
    clear_non_camera()
    for idx, center, poly in cells:
        level = rng.uniform(0.28, 0.96)
        m_patch = mat_emissive_noise(f"hb_p_{idx}", (level, level, level), scale=2.8 + (idx % 3), detail=6.0, strength=1.0, contrast=2.1)
        m_edge = mat_emissive(f"hb_e_{idx}", (min(1.0, level * 1.15), min(1.0, level * 1.15), min(1.0, level * 1.15)), 0.9)
        add_tiled_polygon_plate(f"hb_plate_{idx}", poly, 0.0, 0.05, m_patch, m_edge, inset=0.88)
    render_pass(sc, folder / "pass_r.png")

    # Pass G: ragged welded patch seams
    clear_non_camera()
    m_seam_halo = mat_emissive("hb_sh", (0.55, 0.55, 0.55), 0.7, alpha=0.55)
    m_seam_core = mat_emissive("hb_sc", (1.0, 1.0, 1.0), 1.0, alpha=1.0)
    for idx, center, poly in cells:
        add_tiled_edge_ribbons(f"hb_sh_{idx}", poly, 0.068, 0.02, m_seam_halo, jagged=0.09, rng=rng)
        add_tiled_edge_ribbons(f"hb_sc_{idx}", poly, 0.024, 0.08, m_seam_core, jagged=0.09, rng=rng)
    render_pass(sc, folder / "pass_g.png")

    # Pass B: discrete per-patch IDs
    clear_non_camera()
    for idx, center, poly in cells:
        v = ids[idx]
        m_id = mat_emissive(f"hb_id_{idx}", (v, v, v), 1.0)
        add_tiled_polygon_plate(f"hb_id_plate_{idx}", poly, 0.0, 0.0, m_id, None, inset=1.0)
    render_pass(sc, folder / "pass_b.png")

    # Pass A: sputtering arc discharge grit and weld hotspots
    clear_non_camera()
    m_hot = mat_emissive("hb_hot", (1.0, 1.0, 1.0), 1.0, alpha=0.9)
    m_glow = mat_emissive("hb_glow", (0.5, 0.5, 0.5), 0.6, alpha=0.45)
    for idx, (cx, cy), poly in cells:
        for k in range(3):
            px = cx + rng.uniform(-0.35, 0.35)
            py = cy + rng.uniform(-0.35, 0.35)
            r_in = rng.uniform(0.03, 0.07)
            for ox in (-PERIOD, 0.0, PERIOD):
                for oy in (-PERIOD, 0.0, PERIOD):
                    if abs(px + ox) > PERIOD * 0.85 or abs(py + oy) > PERIOD * 0.85:
                        continue
                    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=r_in * 2.2, location=(px + ox, py + oy, 0.01))
                    bpy.context.object.data.materials.append(m_glow)
                    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=r_in, location=(px + ox, py + oy, 0.06))
                    bpy.context.object.data.materials.append(m_hot)
    render_pass(sc, folder / "pass_a.png")
    return dict(kind="shield_hullbreaker_surface", tile=args.tile, cells=len(cells), device=devs)


def bake_glasswright_surface(out, args):
    """Glasswrights: faceted blown-crystal polyhedral prism geometry, sharp bevel ridges, vertex glints."""
    folder = out / "shield_glasswright_surface"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.tile, args.tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)
    rng = random.Random(332304)

    # 20 faceted crystal cells tiled seamlessly
    seeds = []
    for gx in range(5):
        for gy in range(4):
            sx = -HALF + (gx + 0.18 + rng.random() * 0.64) * (PERIOD / 5.0)
            sy = -HALF + (gy + 0.18 + rng.random() * 0.64) * (PERIOD / 4.0)
            seeds.append((sx, sy))
    cells = periodic_voronoi_cells(seeds)
    ids = [0.08 + 0.88 * (i / max(1, len(cells) - 1)) for i in range(len(cells))]
    rng.shuffle(ids)

    # Pass R: blown-glass caustic waves & translucent prism facet sheen
    clear_non_camera()
    for idx, center, poly in cells:
        level = rng.uniform(0.35, 0.78)
        m_face = mat_emissive_noise(f"gw_f_{idx}", (level, level, level), scale=2.2, detail=3.0, strength=1.0, contrast=1.35)
        m_bev = mat_emissive(f"gw_b_{idx}", (0.96, 0.96, 0.96), 1.0)
        add_tiled_polygon_plate(f"gw_plate_{idx}", poly, 0.0, 0.18, m_face, m_bev, inset=0.86)
    add_periodic_wave_filaments("gw_caustic", 7, 404, 0.22, 0.018, 0.22, 2, mat_emissive("gw_c", (0.75, 0.75, 0.75), 0.7, alpha=0.45), 35.0)
    render_pass(sc, folder / "pass_r.png")

    # Pass G: crisp 3D crystal bevel ridge glow (peak 1.0 on ridge -> shader uses fv.x = 1.0 - G)
    clear_non_camera()
    m_rg_w = mat_emissive("gw_rw", (0.38, 0.38, 0.38), 0.75, alpha=0.55)
    m_rg_m = mat_emissive("gw_rm", (0.78, 0.78, 0.78), 0.95, alpha=0.85)
    m_rg_c = mat_emissive("gw_rc", (1.0, 1.0, 1.0), 1.0, alpha=1.0)
    for idx, center, poly in cells:
        add_tiled_edge_ribbons(f"gw_rw_{idx}", poly, 0.072, 0.01, m_rg_w)
        add_tiled_edge_ribbons(f"gw_rm_{idx}", poly, 0.036, 0.04, m_rg_m)
        add_tiled_edge_ribbons(f"gw_rc_{idx}", poly, 0.015, 0.08, m_rg_c)
    render_pass(sc, folder / "pass_g.png")

    # Pass B: flat discrete per-facet IDs (prism cascade timing and rainbow hue)
    clear_non_camera()
    for idx, center, poly in cells:
        v = ids[idx]
        m_id = mat_emissive(f"gw_id_{idx}", (v, v, v), 1.0)
        add_tiled_polygon_plate(f"gw_id_plate_{idx}", poly, 0.0, 0.0, m_id, None, inset=1.0)
    render_pass(sc, folder / "pass_b.png")

    # Pass A: crystalline vertex bevel glints at prism junctions
    clear_non_camera()
    m_gl_halo = mat_emissive("gw_gh", (0.55, 0.55, 0.55), 0.7, alpha=0.45)
    m_gl_star = mat_emissive("gw_gs", (1.0, 1.0, 1.0), 1.0, alpha=1.0)
    for idx, (cx, cy), poly in cells:
        for k, (vx, vy) in enumerate(poly):
            if (idx + k) % 2 != 0:
                continue
            for ox in (-PERIOD, 0.0, PERIOD):
                for oy in (-PERIOD, 0.0, PERIOD):
                    if abs(vx + ox) > PERIOD * 0.85 or abs(vy + oy) > PERIOD * 0.85:
                        continue
                    # 4-point faceted crystal star glint mesh
                    arm = 0.09
                    core = 0.018
                    pts = [
                        (vx + ox, vy + oy + arm, 0.06), (vx + ox + core, vy + oy + core, 0.06),
                        (vx + ox + arm, vy + oy, 0.06), (vx + ox + core, vy + oy - core, 0.06),
                        (vx + ox, vy + oy - arm, 0.06), (vx + ox - core, vy + oy - core, 0.06),
                        (vx + ox - arm, vy + oy, 0.06), (vx + ox - core, vy + oy + core, 0.06),
                    ]
                    add_mesh_object(f"gw_gl_{idx}_{k}_{ox:.0f}_{oy:.0f}", [(vx + ox, vy + oy, 0.08)] + pts,
                                    [(0, 1 + j, 1 + (j + 1) % 8) for j in range(8)], m_gl_star)
                    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=0.065, location=(vx + ox, vy + oy, 0.01))
                    bpy.context.object.data.materials.append(m_gl_halo)
    render_pass(sc, folder / "pass_a.png")
    return dict(kind="shield_glasswright_surface", tile=args.tile, cells=len(cells), device=devs)


# ------------------------------------------------------------------ Animated 16-Frame Flipbooks

def _ring_curve(name, radius, bevel, wobble_amp, wobble_freq, phase, z_val, mat, segs=64):
    pts = []
    for k in range(segs):
        a = k * (math.tau / segs)
        r = radius * (1.0 + wobble_amp * math.sin(a * wobble_freq + phase) + wobble_amp * 0.45 * math.cos(a * (wobble_freq + 3) - phase * 1.4))
        pts.append((math.cos(a) * r, math.sin(a) * r, z_val))
    return add_curve_object(name, pts, bevel, mat, cyclic=True)


def bake_ripple_atlas(out, args):
    """16-frame Cycles flipbook for shield impact shockwave rings, splash halo, contact flare, and caustic veins."""
    folder = out / "shield_ripple_atlas"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.flip_tile, args.flip_tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)
    rng = random.Random(332305)
    # Pre-generate organic radial vein directions for caustic tension breakup
    vein_angles = [k * (math.tau / 14.0) + rng.uniform(-0.12, 0.12) for k in range(14)]

    for f in range(FRAMES):
        u = f / float(FRAMES - 1)   # 0..1

        # Pass R: 3 staggered sculpted expanding energy shockwave rings (fade cleanly well before tile edge 2.0)
        clear_non_camera()
        for j, (delay, gain, wfreq) in enumerate(((0.0, 1.0, 5), (0.20, 0.62, 7), (0.38, 0.36, 6))):
            uf = (u - delay) / max(1.0 - delay, 1e-4)
            if uf <= 0.0:
                continue
            rad = 0.14 + math.sqrt(uf) * 1.56
            env = math.sin(min(1.0, (uf + 0.06) * 4.5) * math.pi * 0.5) * ((1.0 - uf) ** 0.72) * max(0.0, 1.0 - max(0.0, rad - 1.48) / 0.32)
            if env < 0.01:
                continue
            val = min(1.0, gain * env * 1.15)
            bw = 0.032 + 0.045 * uf
            m_halo = mat_emissive(f"rh_{f}_{j}", (val * 0.5, val * 0.5, val * 0.5), 0.7, alpha=0.45)
            m_core = mat_emissive(f"rc_{f}_{j}", (val, val, val), 1.0, alpha=0.92)
            _ring_curve(f"rh_{j}", rad, bw * 2.1, 0.038, wfreq, j * 1.7 + u * 2.4, 0.02 + j * 0.01, m_halo)
            _ring_curve(f"rc_{j}", rad, bw * 0.75, 0.038, wfreq, j * 1.7 + u * 2.4, 0.06 + j * 0.01, m_core)
        render_pass(sc, folder / f"pass_r_{f:02d}.png")

        # Pass G: soft expanding impact splash energy dome (gone smoothly in first half)
        clear_non_camera()
        sp_env = max(0.0, 1.0 - u / 0.55)
        if sp_env > 0.01:
            sp_env = sp_env * sp_env
            for layer_i, (rmul, amul) in enumerate(((1.0, 0.24), (0.65, 0.45), (0.35, 0.85))):
                rr = (0.22 + u * 0.85) * rmul
                m_sp = mat_emissive_noise(f"sp_{f}_{layer_i}", (sp_env, sp_env, sp_env), scale=3.5, detail=4.0,
                                          strength=1.0, contrast=1.5, alpha=amul * sp_env)
                segs = 36
                verts = [(0.0, 0.0, 0.04 + layer_i * 0.02)]
                for k in range(segs):
                    a = k * (math.tau / segs)
                    wob = 1.0 + 0.10 * math.sin(a * 5.0 + u * 4.0) + 0.06 * math.cos(a * 9.0 - layer_i)
                    verts.append((math.cos(a) * rr * wob, math.sin(a) * rr * wob, 0.02 + layer_i * 0.02))
                add_mesh_object(f"sp_m_{layer_i}", verts, [(0, 1 + k, 1 + (k + 1) % segs) for k in range(segs)], m_sp)
        render_pass(sc, folder / f"pass_g_{f:02d}.png")

        # Pass B: bright irregular organic plasma contact flare core (frames 0..6)
        clear_non_camera()
        c_env = max(0.0, 1.0 - u / 0.36)
        if c_env > 0.01:
            c_env = c_env ** 1.3
            r_core = 0.18 + u * 0.36
            m_ch = mat_emissive(f"ch_{f}", (c_env * 0.6, c_env * 0.6, c_env * 0.6), 0.8, alpha=0.45 * c_env)
            m_cc = mat_emissive(f"cc_{f}", (c_env, c_env, c_env), 1.0, alpha=0.95)
            segs = 24
            verts = [(0.0, 0.0, 0.08)]
            for k in range(segs):
                a = k * (math.tau / segs)
                spike = 1.0 + 0.38 * abs(math.sin(a * 4.0 + u * 3.0)) + 0.22 * math.cos(a * 7.0 - 0.8)
                verts.append((math.cos(a) * r_core * spike, math.sin(a) * r_core * spike, 0.05))
            add_mesh_object("core_star", verts, [(0, 1 + k, 1 + (k + 1) % segs) for k in range(segs)], m_cc)
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=r_core * 1.45, location=(0.0, 0.0, 0.01))
            bpy.context.object.data.materials.append(m_ch)
        render_pass(sc, folder / f"pass_b_{f:02d}.png")

        # Pass A: fine radial caustic tension veins running behind the lead ring
        clear_non_camera()
        lead_r = 0.14 + math.sqrt(u) * 1.56
        v_env = (1.0 - u) ** 0.85 * math.sin(min(1.0, u * 5.0) * math.pi * 0.5)
        if v_env > 0.01:
            m_v = mat_emissive(f"mv_{f}", (v_env, v_env, v_env), 0.95, alpha=0.8)
            for vi, ang in enumerate(vein_angles):
                r0 = max(0.06, lead_r * 0.35)
                r1 = min(1.78, lead_r * 1.04)
                pts = []
                for s in range(7):
                    t = s / 6.0
                    rr = r0 + (r1 - r0) * t
                    da = 0.14 * math.sin(t * math.pi * 2.0 + vi * 1.3 + u * 5.0)
                    pts.append((math.cos(ang + da) * rr, math.sin(ang + da) * rr, 0.05))
                add_curve_object(f"vein_{vi}", pts, 0.018 * (0.7 + 0.3 * v_env), m_v,
                                 radius_fn=lambda i, n: math.sin(i / max(1, n - 1) * math.pi))
        render_pass(sc, folder / f"pass_a_{f:02d}.png")

    return dict(kind="shield_ripple_atlas", tile=args.flip_tile, frames=FRAMES, device=devs)


def _jag_line(a, b, rough, rng, rounds=4, decay=0.90):
    pts = [Vector(a), Vector(b)]
    cur = rough
    for _ in range(rounds):
        out = [pts[0]]
        for i in range(len(pts) - 1):
            p0, p1 = pts[i], pts[i + 1]
            d = p1 - p0
            ln = d.length
            side = Vector((-d.y, d.x, 0.0)).normalized() if ln > 1e-6 else Vector((0.0, 1.0, 0.0))
            disp = max(-0.45 * ln, min(0.45 * ln, rng.gauss(0.0, cur) * ln))
            out.append((p0 + p1) * 0.5 + side * disp)
            out.append(p1)
        pts = out
        cur *= decay
    return [Vector((max(-1.78, min(1.78, p.x)), max(-1.38, min(1.38, p.y)), p.z)) for p in pts]


def bake_events_atlas(out, args):
    """16-frame Cycles flipbook for ion-lock arcs (R/G), regen & collapse wave ribbon (B), and breach knot burst (A)."""
    folder = out / "shield_events_atlas"
    folder.mkdir(parents=True, exist_ok=True)
    sc, devs = reset_scene(args.flip_tile, args.flip_tile, args.samples, args.cpu, ortho=PERIOD, denoise=False)

    for f in range(FRAMES):
        u = f / float(FRAMES - 1)
        rng = random.Random(332310 + f * 37)

        # Build fine branching 3D high-voltage lightning once per frame for both R (core) and G (sheath)
        # Issue 3323 r3: 32-segment fine branching leader + split companion branch + acute forks, slim electrical radii
        env_arc = math.sin(min(1.0, (u + 0.10) * 4.2) * math.pi * 0.5) * max(0.0, 1.0 - max(0.0, u - 0.80) / 0.24)
        restrike = 1.0 if f in (0, 2, 5, 7, 10, 12) else 0.84
        arc_val = min(1.0, max(0.28 if u < 0.96 else 0.0, env_arc * restrike * 1.15))

        y0 = rng.uniform(-0.24, 0.24)
        ym = rng.uniform(-0.28, 0.28)
        y1 = rng.uniform(-0.24, 0.24)
        xm = rng.uniform(-0.22, 0.22)
        left_half = _jag_line((-1.62, y0, 0.06), (xm, ym, 0.06), 0.24, rng, 4, 0.90)
        right_half = _jag_line((xm, ym, 0.06), (1.62, y1, 0.06), 0.24, rng, 4, 0.90)
        main_pts = left_half[:-1] + right_half

        # Secondary split companion branch arcing off and rejoining (no giant X cross)
        i0 = rng.randint(5, 11)
        i1 = rng.randint(20, 27)
        side_sgn = 1.0 if rng.random() > 0.5 else -1.0
        mid_sub = (main_pts[i0] + main_pts[i1]) * 0.5 + Vector((rng.uniform(-0.12, 0.12), side_sgn * rng.uniform(0.26, 0.50), -0.02))
        sub_a = _jag_line(main_pts[i0], mid_sub, 0.22, rng, 3, 0.90)
        sub_b = _jag_line(mid_sub, main_pts[i1], 0.22, rng, 3, 0.90)
        sub_pts = sub_a[:-1] + sub_b

        # Fine acute-angle branching tendrils along primary and companion arcs
        forks = []
        for k in range(7):
            src = main_pts if k < 5 else sub_pts
            idx = rng.randint(3, len(src) - 4)
            root = src[idx]
            tang = src[min(len(src) - 1, idx + 1)] - src[max(0, idx - 1)]
            base_ang = math.atan2(tang.y, tang.x) if tang.length > 1e-5 else 0.0
            if rng.random() < 0.25:
                base_ang += math.pi
            ang = base_ang + (1.0 if rng.random() > 0.5 else -1.0) * rng.uniform(0.32, 0.95)
            fl = rng.uniform(0.24, 0.62)
            tip = Vector((max(-1.76, min(1.76, root.x + math.cos(ang) * fl)),
                          max(-1.34, min(1.34, root.y + math.sin(ang) * fl)), 0.05))
            forks.append(_jag_line(root, tip, 0.24, rng, 3, 0.88))

        # Two tiny satellite spark crackles hovering near the main discharge
        sparks = []
        for sk in range(2):
            cx = rng.uniform(-1.05, 1.05)
            cy = rng.uniform(-0.62, 0.62)
            sa = rng.uniform(-0.55, 0.55)
            sl = rng.uniform(0.32, 0.58)
            sparks.append(_jag_line((cx - math.cos(sa) * sl * 0.5, cy - math.sin(sa) * sl * 0.5, 0.04),
                                    (cx + math.cos(sa) * sl * 0.5, cy + math.sin(sa) * sl * 0.5, 0.04), 0.24, rng, 3, 0.88))

        # Pass R: ion arc fine high-voltage core (slim crisp filaments, ~2.3 px main in 256 px tile)
        clear_non_camera()
        if arc_val > 0.01:
            m_ac = mat_emissive(f"ac_{f}", (arc_val, arc_val, arc_val), 1.0)
            m_af = mat_emissive(f"af_{f}", (arc_val * 0.82, arc_val * 0.82, arc_val * 0.82), 0.95)
            add_curve_object("ion_main", main_pts, 0.018, m_ac, radius_fn=lambda i, n: 0.18 + 0.82 * math.sin(i / max(1, n - 1) * math.pi))
            add_curve_object("ion_sub", sub_pts, 0.012, m_af, radius_fn=lambda i, n: 0.16 + 0.84 * math.sin(i / max(1, n - 1) * math.pi))
            for fk, fpts in enumerate(forks):
                add_curve_object(f"ion_f_{fk}", fpts, 0.010, m_af, radius_fn=lambda i, n: max(0.10, 1.0 - i / max(1, n - 1)))
            for sk, spts in enumerate(sparks):
                add_curve_object(f"ion_sp_{sk}", spts, 0.009, m_af, radius_fn=lambda i, n: 0.15 + 0.85 * math.sin(i / max(1, n - 1) * math.pi))
        render_pass(sc, folder / f"pass_r_{f:02d}.png")

        # Pass G: ion arc delicate feathered cyan plasma sheath (Layer Weight falloff, ~6.4 px soft halo)
        clear_non_camera()
        if arc_val > 0.01:
            m_sh = mat_soft_tube(f"ash_{f}", strength=arc_val * 0.78, power=2.5, alpha=0.46)
            add_curve_object("ion_sh_m", main_pts, 0.050, m_sh, radius_fn=lambda i, n: 0.18 + 0.82 * math.sin(i / max(1, n - 1) * math.pi))
            add_curve_object("ion_sh_s", sub_pts, 0.034, m_sh, radius_fn=lambda i, n: 0.16 + 0.84 * math.sin(i / max(1, n - 1) * math.pi))
            for fk, fpts in enumerate(forks):
                add_curve_object(f"ion_sh_f_{fk}", fpts, 0.026, m_sh, radius_fn=lambda i, n: max(0.10, 1.0 - i / max(1, n - 1)))
            for sk, spts in enumerate(sparks):
                add_curve_object(f"ion_sh_sp_{sk}", spts, 0.024, m_sh, radius_fn=lambda i, n: 0.15 + 0.85 * math.sin(i / max(1, n - 1) * math.pi))
        render_pass(sc, folder / f"pass_g_{f:02d}.png")

        # Pass B: wide softly feathered vertical energy veil (seamless in Y, Gaussian X bell + soft filament crests)
        clear_non_camera()
        m_veil = mat_feathered_veil(f"veil_{f}", u)
        add_mesh_object("veil_sheet", [(-HALF, -HALF, 0.0), (HALF, -HALF, 0.0), (HALF, HALF, 0.0), (-HALF, HALF, 0.0)], [(0, 1, 2, 3)], m_veil)
        m_crest = mat_soft_tube(f"wc_{f}", strength=0.65, power=2.6, alpha=0.45)
        m_wisp = mat_soft_tube(f"ww_{f}", strength=0.42, power=2.8, alpha=0.35)
        for ribbon_i, (xoff, bw, freq, amp, mat_r, z_r) in enumerate((
            (0.0, 0.28, 2, 0.16, m_crest, 0.05),
            (-0.32, 0.18, 3, 0.18, m_wisp, 0.03),
            (0.30, 0.18, 4, 0.16, m_wisp, 0.03),
        )):
            pts = []
            for s in range(41):
                v = s / 40.0
                y = -HALF + v * PERIOD
                x = xoff + amp * math.sin(v * math.tau * freq + u * math.tau + ribbon_i * 1.1) + (amp * 0.35) * math.cos(v * math.tau * (freq + 1) - u * math.tau)
                pts.append((x, y, z_r))
            for oy in (-PERIOD, 0.0, PERIOD):
                add_curve_object(f"wave_{ribbon_i}_{oy:.0f}", [(p[0], p[1] + oy, p[2]) for p in pts], bw, mat_r)
        render_pass(sc, folder / f"pass_b_{f:02d}.png")

        # Pass A: organic 3D breach flare / collapse knot burst (multi-tendril plasma pinch)
        clear_non_camera()
        k_env = math.sin(min(1.0, u * 5.0) * math.pi * 0.5) * ((1.0 - u) ** 0.9)
        if k_env > 0.01:
            m_kh = mat_emissive(f"kh_{f}", (k_env * 0.55, k_env * 0.55, k_env * 0.55), 0.75, alpha=0.45 * k_env)
            m_kc = mat_emissive(f"kc_{f}", (k_env, k_env, k_env), 1.0, alpha=0.95)
            r_k = 0.25 + math.sqrt(u) * 1.25
            bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=r_k * 0.65, location=(0.0, 0.0, 0.01))
            bpy.context.object.data.materials.append(m_kh)
            for ti in range(10):
                ang = ti * (math.tau / 10.0) + u * 0.65 + (ti % 2) * 0.15
                ln = r_k * (0.72 + 0.38 * ((ti * 7) % 5) / 4.0)
                pts = []
                for s in range(6):
                    t = s / 5.0
                    bend = 0.35 * t * t * (1.0 if ti % 2 == 0 else -1.0)
                    pts.append((math.cos(ang + bend) * ln * t, math.sin(ang + bend) * ln * t, 0.06))
                add_curve_object(f"kt_{ti}", pts, 0.048 * (1.0 - u * 0.4), m_kc,
                                 radius_fn=lambda i, n: max(0.08, 1.0 - i / max(1, n - 1)))
        render_pass(sc, folder / f"pass_a_{f:02d}.png")

    return dict(kind="shield_events_atlas", tile=args.flip_tile, frames=FRAMES, device=devs)


BAKERS = {
    "shield_sunward_surface": bake_sunward_surface,
    "shield_meridian_surface": bake_meridian_surface,
    "shield_hullbreaker_surface": bake_hullbreaker_surface,
    "shield_glasswright_surface": bake_glasswright_surface,
    "shield_ripple_atlas": bake_ripple_atlas,
    "shield_events_atlas": bake_events_atlas,
}


def main():
    args = parse_args()
    out = pathlib.Path(args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    selected = args.kinds.split(",") if args.kinds else list(BAKERS.keys())
    t0 = time.time()
    records = []
    for kind in selected:
        if kind not in BAKERS:
            raise ValueError(f"Unknown shield bake kind: {kind}")
        print("SHIELD_BAKE_START", kind, flush=True)
        rec = BAKERS[kind](out, args)
        records.append(rec)
        print("SHIELD_BAKE_DONE", kind, flush=True)
    (out / "bake.json").write_text(json.dumps(dict(records=records, seconds=round(time.time() - t0, 2), authored=True), indent=2) + "\n")
    print("ALL_SHIELD_BAKES_DONE", len(records), round(time.time() - t0, 2), "s", flush=True)


if __name__ == "__main__":
    main()
