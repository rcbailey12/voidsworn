"""Blender 4.5 LTS Cycles GPU baker for issue 3323 authored shield atlases (RULEBOOK 6.9a).

Bakes six genuine 3D Blender Cycles asset sets (no Pillow/Python-drawn masks):
  1. shield_sunward_surface     512x512 seamless tileable 4-pass RGBA (veil filigree, Voronoi cracks, plate IDs, micro-veins)
  2. shield_meridian_surface    512x512 seamless tileable 4-pass RGBA (beveled hex lattice, hex rim, cell IDs, inner conduits)
  3. shield_hullbreaker_surface 512x512 seamless tileable 4-pass RGBA (salvaged patch field, welded seams, patch IDs, arc grit)
  4. shield_glasswright_surface 512x512 seamless tileable 4-pass RGBA (blown-glass caustics, crystal bevel ridges, facet IDs, glints)
  5. shield_ripple_atlas        16-frame 4-pass animated 3D shockwave rings, splash halo, organic plasma core, caustic veins
  6. shield_events_atlas        16-frame 4-pass animated 3D ion-lock lightning core/sheath, regen/collapse wave ribbon, breach knot

Issue 4149 (Phase 2D) adds twelve more kinds, three per shielded faction, for the crisp cage:
  shield_<faction>_field        1024x1024 exact distance to the cell edge, cell ID, offset to the cell centre
  shield_<faction>_detail       1024x1024 panel fill, fine work, tangent normal of the sculpted relief
  shield_<faction>_wave         1024x512 seamless wave strip (crest and echoes, slope, filaments, wash)
Pick them with --kinds phase2d (or by name). Without --kinds the original six bake, as before.

Pack outputs into godot/fx/atlases/shields/ with tools/blender/vfx/pack_shields.py (--phase2d for the twelve).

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


# ------------------------------------------------------------------ Phase 2D (issue 4149): SDF field, relief detail, wave strip
#
# Three data textures per shielded faction. Every value is rendered from lifted 3D geometry, never drawn in Python:
#   field  R = distance to the nearest cell edge, G = cell ID, BA = offset to the cell centre (texture UV axes, 0.25 tile).
#          The distance comes from the depth test: each edge is a 45 degree roof with a cone on both ends, so the highest
#          surface under the camera is the nearest edge and its height is the exact distance (ragged seams included).
#   detail R = panel fill, G = filigree, welds or glints, BA = tangent normal of the sculpted relief.
#   wave   R = crest plus two echoes, G = signed radial slope, B = broken filaments, A = wash. U wraps, V ends are empty.
# Passes are float EXR (linear, no view transform), saved beside themselves as .npy for pack_shields.py --phase2d.

P2D_STYLES = ("sunward", "meridian", "hullbreakers", "glasswrights")
P2D_ROOF = 1.1            # roof reach in bake units, wider than any cell's inner radius
P2D_OFF_SPAN = 0.5        # BA full span in tiles, so +-0.25 tile
WAVE_CREST_V = 0.72
WAVE_ECHO_V = (0.50, 0.33)


def p2d_scene(args, res_x, res_y, ortho=PERIOD, sharp=False):
    sc, devs = reset_scene(res_x, res_y, max(16, args.samples), args.cpu, ortho=ortho, denoise=False)
    sc.render.image_settings.file_format = "OPEN_EXR"
    sc.render.image_settings.color_depth = "32"
    sc.cycles.transparent_max_bounces = 48
    sc.cycles.pixel_filter_type = "BLACKMAN_HARRIS"
    # IDs and centre offsets must never blend across a cell edge, so the field samples the texel centre only.
    sc.cycles.filter_width = 0.01 if sharp else 1.2
    return sc, devs


def p2d_render(sc, folder, name):
    import numpy as np
    path = folder / f"{name}.exr"
    render_pass(sc, path)
    img = bpy.data.images.load(str(path), check_existing=False)
    img.colorspace_settings.name = "Non-Color"
    w, h = img.size
    buf = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(buf)
    bpy.data.images.remove(img)
    arr = buf.reshape(h, w, 4)[::-1, :, :3]        # Blender rows run bottom up, textures run top down
    np.save(folder / f"{name}.npy", arr)
    return arr


def p2d_attr_mat(name, gain=1.0):
    """Emission straight from the per-vertex float colour 'dat'."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    at = nt.nodes.new("ShaderNodeAttribute")
    at.attribute_name = "dat"
    em.inputs["Strength"].default_value = gain
    nt.links.new(at.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def p2d_normal_mat(name):
    """Emission = surface normal * 0.5 + 0.5. The camera looks straight down, so world space is tangent space."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    ma = nt.nodes.new("ShaderNodeVectorMath")
    ma.operation = "MULTIPLY_ADD"
    ma.inputs[1].default_value = (0.5, 0.5, 0.5)
    ma.inputs[2].default_value = (0.5, 0.5, 0.5)
    nt.links.new(geo.outputs["Normal"], ma.inputs[0])
    nt.links.new(ma.outputs[0], em.inputs["Color"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def p2d_fill_mat(name, scale, detail, lo, hi, period_y=PERIOD):
    """Vertex colour 'dat' times seamless 4D noise. X and Y each ride a circle, so the noise wraps exactly at the tile."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    nn = nt.nodes.new
    out = nn("ShaderNodeOutputMaterial")
    em = nn("ShaderNodeEmission")
    at = nn("ShaderNodeAttribute")
    at.attribute_name = "dat"
    geo = nn("ShaderNodeNewGeometry")
    sep = nn("ShaderNodeSeparateXYZ")
    nt.links.new(geo.outputs["Position"], sep.inputs[0])

    def ride(axis, op, per):
        mul = nn("ShaderNodeMath")
        mul.operation = "MULTIPLY"
        mul.inputs[1].default_value = math.tau / per
        trig = nn("ShaderNodeMath")
        trig.operation = op
        nt.links.new(sep.outputs[axis], mul.inputs[0])
        nt.links.new(mul.outputs[0], trig.inputs[0])
        return trig.outputs[0]

    comb = nn("ShaderNodeCombineXYZ")
    nt.links.new(ride("X", "COSINE", PERIOD), comb.inputs[0])
    nt.links.new(ride("X", "SINE", PERIOD), comb.inputs[1])
    nt.links.new(ride("Y", "COSINE", period_y), comb.inputs[2])
    ns = nn("ShaderNodeTexNoise")
    ns.noise_dimensions = "4D"
    ns.inputs["Scale"].default_value = scale
    ns.inputs["Detail"].default_value = detail
    ns.inputs["Roughness"].default_value = 0.58
    nt.links.new(comb.outputs[0], ns.inputs["Vector"])
    # W is added to the scaled position unscaled by the node, so carry the same scale here.
    wmul = nn("ShaderNodeMath")
    wmul.operation = "MULTIPLY"
    wmul.inputs[1].default_value = 1.0
    nt.links.new(ride("Y", "SINE", period_y), wmul.inputs[0])
    nt.links.new(wmul.outputs[0], ns.inputs["W"])
    mr = nn("ShaderNodeMapRange")
    mr.interpolation_type = "SMOOTHSTEP"
    mr.inputs["From Min"].default_value = 0.36
    mr.inputs["From Max"].default_value = 0.64
    mr.inputs["To Min"].default_value = lo
    mr.inputs["To Max"].default_value = hi
    nt.links.new(ns.outputs["Fac"], mr.inputs["Value"])
    nt.links.new(at.outputs["Color"], em.inputs["Color"])
    nt.links.new(mr.outputs[0], em.inputs["Strength"])
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def p2d_mesh(name, verts, faces, dat, mat, smooth=False):
    """One mesh with a per-vertex float colour attribute 'dat' (linear, unclamped)."""
    ob = add_mesh_object(name, verts, faces, mat)
    at = ob.data.attributes.new("dat", "FLOAT_COLOR", "POINT")
    flat = []
    for d in dat:
        flat.extend((d[0], d[1], d[2], 1.0))
    at.data.foreach_set("color", flat)
    if smooth:
        ob.data.polygons.foreach_set("use_smooth", [True] * len(ob.data.polygons))
    ob.data.update()
    return ob


def p2d_curves(name, strands, mat, cyclic=False, resolution=3):
    """Many tubes in one curve object. strands = [(points xyz, radius or per-point radii), ...]."""
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = 1.0
    cu.bevel_resolution = resolution
    for pts, rad in strands:
        sp = cu.splines.new("POLY")
        sp.points.add(len(pts) - 1)
        for i, p in enumerate(pts):
            sp.points[i].co = (p[0], p[1], p[2], 1.0)
            sp.points[i].radius = rad[i] if isinstance(rad, (list, tuple)) else rad
        sp.use_cyclic_u = cyclic
        sp.use_smooth = True
    ob = bpy.data.objects.new(name, cu)
    bpy.context.scene.collection.objects.link(ob)
    cu.materials.append(mat)
    return ob


def p2d_warp(x, y, amp, terms):
    """Seamless displacement: whole-number frequencies only, so shared edges and tile borders land on the same points."""
    if amp <= 0.0:
        return x, y
    k = math.tau / PERIOD
    ox = oy = 0.0
    for a, b, ph, w in terms:
        ox += w * math.sin(k * (a * x + b * y) + ph)
        oy += w * math.cos(k * (b * x - a * y) + ph * 1.7)
    return x + ox * amp, y + oy * amp


def p2d_centroid(poly):
    """Area centroid (the vertex mean drifts towards short edges)."""
    a = cx = cy = 0.0
    n = len(poly)
    for i in range(n):
        x0, y0 = poly[i]
        x1, y1 = poly[(i + 1) % n]
        c = x0 * y1 - x1 * y0
        a += c
        cx += (x0 + x1) * c
        cy += (y0 + y1) * c
    return cx / (3.0 * a), cy / (3.0 * a)


def p2d_cells(style):
    """Same seeds and layouts as the issue 3323 surfaces, so each faction keeps the cage Ryan already knows.

    Returns [(id value, centre, outline, corner points)], one entry per cell of the tile.
    """
    raw = []
    if style == "meridian":
        rng = random.Random(332302)
        cols, rows = 8, 7
        dx, dy = PERIOD / cols, PERIOD / rows
        rx, ry = dx / 1.5, dy / math.sqrt(3.0)
        for c in range(cols):
            for r in range(rows):
                cx = -HALF + (c + 0.5) * dx
                cy = -HALF + (r + (0.5 if c % 2 == 0 else 0.0)) * dy
                raw.append([(cx + math.cos(k * math.tau / 6.0) * rx, cy + math.sin(k * math.tau / 6.0) * ry) for k in range(6)])
        warp, sub, terms = 0.0, 1, ()
    else:
        seed, gx_n, lo, span = {
            "sunward": (332301, 4, 0.22, 0.56),
            "hullbreakers": (332303, 4, 0.14, 0.72),
            "glasswrights": (332304, 5, 0.18, 0.64),
        }[style]
        rng = random.Random(seed)
        seeds = []
        for gx in range(gx_n):
            for gy in range(4):
                sx = -HALF + (gx + lo + rng.random() * span) * (PERIOD / gx_n)
                sy = -HALF + (gy + lo + rng.random() * span) * (PERIOD / 4.0)
                seeds.append((sx, sy))
        raw = [poly for _idx, _c, poly in periodic_voronoi_cells(seeds)]
        if style == "sunward":
            warp, sub, terms = 0.055, 10, ((1, 2, 0.4, 1.0), (3, -1, 2.1, 0.7), (2, 3, 4.0, 0.5))
        elif style == "hullbreakers":
            warp, sub, terms = 0.028, 5, ((5, 3, 0.9, 1.0), (-4, 7, 2.6, 0.9), (9, -5, 4.4, 0.7), (2, 1, 1.2, 0.8))
        else:
            warp, sub, terms = 0.0, 1, ()
    ids = [0.08 + 0.86 * (i / max(1, len(raw) - 1)) for i in range(len(raw))]
    rng.shuffle(ids)
    cells = []
    for idx, poly in enumerate(raw):
        outline = []
        n = len(poly)
        for k in range(n):
            a, b = poly[k], poly[(k + 1) % n]
            for s in range(sub):
                t = s / sub
                outline.append(p2d_warp(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, warp, terms))
        corners = [p2d_warp(x, y, warp, terms) for x, y in poly]
        cells.append((ids[idx], p2d_centroid(outline), outline, corners))
    return cells


def p2d_tiles(cx, cy, reach):
    for ox in (-PERIOD, 0.0, PERIOD):
        for oy in (-PERIOD, 0.0, PERIOD):
            if abs(cx + ox) <= HALF + reach and abs(cy + oy) <= HALF + reach:
                yield ox, oy


def p2d_field(out, args, style):
    folder = out / f"shield_{style}_field"
    folder.mkdir(parents=True, exist_ok=True)
    tile = max(1024, args.tile)
    sc, devs = p2d_scene(args, tile, tile, sharp=True)
    cells = p2d_cells(style)

    # Pass 1: distance roofs. 'dat' holds the distance at each vertex and is linear on every face.
    verts, faces, dat = [], [], []
    seen = set()
    ring = 64
    for _idv, _c, outline, _corners in cells:
        n = len(outline)
        for k in range(n):
            a, b = outline[k], outline[(k + 1) % n]
            mx, my = (a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5
            ln = math.hypot(b[0] - a[0], b[1] - a[1])
            if ln < 1e-6:
                continue
            nx, ny = -(b[1] - a[1]) / ln, (b[0] - a[0]) / ln
            for ox, oy in p2d_tiles(mx, my, P2D_ROOF + ln):
                key = (round(mx + ox, 4), round(my + oy, 4))
                if key in seen:
                    continue
                seen.add(key)
                base = len(verts)
                for (px, py), side in ((a, 0.0), (b, 0.0), (b, 1.0), (a, 1.0), (b, -1.0), (a, -1.0)):
                    verts.append((px + ox + nx * side * P2D_ROOF, py + oy + ny * side * P2D_ROOF, -abs(side) * P2D_ROOF))
                    dat.append((abs(side) * P2D_ROOF,) * 3)
                faces.append((base, base + 1, base + 2, base + 3))
                faces.append((base + 1, base, base + 5, base + 4))
                for px, py in (a, b):
                    ck = ("c", round(px + ox, 4), round(py + oy, 4))
                    if ck in seen:
                        continue
                    seen.add(ck)
                    cb = len(verts)
                    verts.append((px + ox, py + oy, 0.0))
                    dat.append((0.0, 0.0, 0.0))
                    for s in range(ring):
                        ang = s * math.tau / ring
                        verts.append((px + ox + math.cos(ang) * P2D_ROOF, py + oy + math.sin(ang) * P2D_ROOF, -P2D_ROOF))
                        dat.append((P2D_ROOF,) * 3)
                    for s in range(ring):
                        faces.append((cb, cb + 1 + s, cb + 1 + (s + 1) % ring))
    p2d_mesh("roofs", verts, faces, dat, p2d_attr_mat("dist"))
    dist = p2d_render(sc, folder, "dist")

    # Pass 2: ID plus the offset to the cell centre. Offsets are affine, so vertex interpolation is exact.
    clear_non_camera()
    verts, faces, dat = [], [], []
    span = P2D_OFF_SPAN * PERIOD
    worst = 0.0
    for idv, (cx, cy), outline, _corners in cells:
        for ox, oy in p2d_tiles(cx, cy, 1.2):
            base = len(verts)
            for x, y in outline:
                verts.append((x + ox, y + oy, 0.0))
                u, v = (cx - x) / span, -(cy - y) / span       # texture V runs down
                worst = max(worst, abs(u), abs(v))
                dat.append((idv, u + 0.5, v + 0.5))
            faces.append(tuple(range(base, base + len(outline))))
    if worst >= 0.5:
        raise ValueError(f"{style}: a cell reaches {worst * P2D_OFF_SPAN:.3f} tile from its centre, past the 0.25 tile range")
    p2d_mesh("cells", verts, faces, dat, p2d_attr_mat("ident"))
    p2d_render(sc, folder, "ident")
    return dict(kind=f"shield_{style}_field", tile=tile, samples=sc.cycles.samples, cells=len(cells),
                max_dist_tile=round(float(dist[..., 0].max()) / PERIOD, 6), max_offset_tile=round(worst * P2D_OFF_SPAN, 4),
                device=devs)


def p2d_plates(name, cells, profile, shade, mat, smooth, jitter=None):
    """Concentric relief plates. profile = [(scale towards the centre, height)], outer ring first."""
    verts, faces, dat = [], [], []
    for ci, (_idv, (cx, cy), outline, _corners) in enumerate(cells):
        n = len(outline)
        for ox, oy in p2d_tiles(cx, cy, 1.2):
            base = len(verts)
            for ri, (f, z) in enumerate(profile):
                for k, (x, y) in enumerate(outline):
                    h = z + (jitter(ci, ri, k) if jitter else 0.0)
                    verts.append((cx + (x - cx) * f + ox, cy + (y - cy) * f + oy, h))
                    v = shade(ci, f, k)
                    dat.append((v, v, v))
            for ri in range(len(profile) - 1):
                for k in range(n):
                    k2 = (k + 1) % n
                    faces.append((base + ri * n + k, base + ri * n + k2, base + (ri + 1) * n + k2, base + (ri + 1) * n + k))
            last = base + (len(profile) - 1) * n
            faces.append(tuple(last + k for k in range(n)))
    return p2d_mesh(name, verts, faces, dat, mat, smooth)


def p2d_spiral(x, y, ang, turn, size, hand, z, steps=26):
    """One filigree curl: leaves (x, y) along ang and winds in."""
    pts, rad = [], []
    px, py, a = x, y, ang
    for s in range(steps):
        t = s / (steps - 1)
        pts.append((px, py, z))
        rad.append(0.0105 * (1.0 - 0.72 * t) + 0.002)
        step = size / steps * (1.45 - t)
        a += hand * turn / steps * (0.10 + 2.7 * t * t)
        px += math.cos(a) * step
        py += math.sin(a) * step
    return pts, rad


def p2d_tile_strands(strands, reach=1.0):
    res = []
    for pts, rad in strands:
        mx = sum(p[0] for p in pts) / len(pts)
        my = sum(p[1] for p in pts) / len(pts)
        for ox, oy in p2d_tiles(mx, my, reach):
            res.append(([(p[0] + ox, p[1] + oy, p[2]) for p in pts], rad))
    return res


def p2d_beads(name, beads, mat):
    """Weld beads, rivets and emitter nodes: squashed half domes, brightest on the crown."""
    verts, faces, dat = [], [], []
    seg, rows = 12, 4
    for bx, by, bz, br, squash, ang in beads:
        ca, sa = math.cos(ang), math.sin(ang)
        for ox, oy in p2d_tiles(bx, by, 0.3):
            base = len(verts)
            for r in range(rows):
                lat = r / rows * math.pi * 0.5
                for s in range(seg):
                    a = s * math.tau / seg
                    ex, ey = math.cos(a) * br * math.cos(lat) * squash, math.sin(a) * br * math.cos(lat)
                    verts.append((bx + ox + ex * ca - ey * sa, by + oy + ex * sa + ey * ca, bz + math.sin(lat) * br))
                    dat.append((0.25 + 0.75 * math.sin(lat),) * 3)
            verts.append((bx + ox, by + oy, bz + br))
            dat.append((1.0, 1.0, 1.0))
            for r in range(rows - 1):
                for s in range(seg):
                    s2 = (s + 1) % seg
                    faces.append((base + r * seg + s, base + r * seg + s2, base + (r + 1) * seg + s2, base + (r + 1) * seg + s))
            for s in range(seg):
                faces.append((base + (rows - 1) * seg + s, base + (rows - 1) * seg + (s + 1) % seg, base + rows * seg))
    return p2d_mesh(name, verts, faces, dat, mat, smooth=True)


def p2d_stars(name, stars, mat):
    """Four-point glints: bright heart, dark tips."""
    verts, faces, dat = [], [], []
    for vx, vy, arm in stars:
        for ox, oy in p2d_tiles(vx, vy, 0.3):
            base = len(verts)
            verts.append((vx + ox, vy + oy, 0.26))
            dat.append((1.0, 1.0, 1.0))
            for j in range(8):
                a = j * math.tau / 8.0
                r = arm if j % 2 == 0 else arm * 0.16
                verts.append((vx + ox + math.cos(a) * r, vy + oy + math.sin(a) * r, 0.24))
                dat.append((0.0, 0.0, 0.0) if j % 2 == 0 else (0.35, 0.35, 0.35))
            for j in range(8):
                faces.append((base, base + 1 + j, base + 1 + (j + 1) % 8))
    return p2d_mesh(name, verts, faces, dat, mat)


def p2d_detail(out, args, style):
    folder = out / f"shield_{style}_detail"
    folder.mkdir(parents=True, exist_ok=True)
    tile = max(1024, args.tile)
    sc, devs = p2d_scene(args, tile, tile)
    cells = p2d_cells(style)
    rng = random.Random({"sunward": 414901, "meridian": 414902, "hullbreakers": 414903, "glasswrights": 414904}[style])
    level = [rng.uniform(0.62, 1.0) for _ in cells]
    loops, strands, beads, stars = [], [], [], []

    def rim(f, ci, out_v, in_v, power=2.0):
        return (in_v + (out_v - in_v) * (f ** power)) * level[ci]

    jit = None
    if style == "sunward":
        # Gilded plates: a soft crown, brighter towards the rim, woven cloth under scrollwork and a small sunburst.
        profile = [(1.0, 0.0), (0.95, 0.035), (0.89, 0.052), (0.7, 0.07), (0.4, 0.09), (0.15, 0.096)]
        noise, smooth = (4.2, 2.0, 0.74, 1.04), True

        def fill(ci, f, _k):
            return rim(f, ci, 0.95, 0.30)
        for _idv, (cx, cy), outline, corners in cells:
            for f, r in ((0.87, 0.0085), (0.82, 0.0045)):
                loops.append(([(cx + (x - cx) * f, cy + (y - cy) * f, 0.075) for x, y in outline], r))
            n = len(corners)
            for k in range(n):
                a, b = corners[k], corners[(k + 1) % n]
                ln = math.hypot(b[0] - a[0], b[1] - a[1])
                if ln < 0.28:
                    continue
                mx = cx + ((a[0] + b[0]) * 0.5 - cx) * 0.80
                my = cy + ((a[1] + b[1]) * 0.5 - cy) * 0.80
                inward = math.atan2(cy - my, cx - mx)
                for hand in (-1.0, 1.0):
                    strands.append(p2d_spiral(mx, my, inward + hand * 0.30, 8.4, min(0.80, ln * 1.05), hand, 0.085, 40))
            rays = 12
            for k in range(rays):
                a = k * math.tau / rays
                r1 = 0.155 if k % 2 == 0 else 0.11
                strands.append(([(cx + math.cos(a) * 0.055, cy + math.sin(a) * 0.055, 0.1),
                                 (cx + math.cos(a) * r1, cy + math.sin(a) * r1, 0.1)], [0.011, 0.002]))
            loops.append(([(cx + math.cos(k * math.tau / 24) * 0.045, cy + math.sin(k * math.tau / 24) * 0.045, 0.1)
                           for k in range(24)], 0.009))
    elif style == "meridian":
        # Precision emitters: flat panel, hard bevel, one inner rim, hub ring, three conduits and keyed corner nodes.
        profile = [(1.0, 0.0), (0.935, 0.05), (0.90, 0.05), (0.875, 0.036), (0.2, 0.036)]
        noise, smooth = (1.6, 2.0, 0.86, 1.0), False

        def fill(ci, f, _k):
            return rim(f, ci, 1.0, 0.34, 2.6)
        for ci, (_idv, (cx, cy), outline, corners) in enumerate(cells):
            loops.append(([(cx + (x - cx) * 0.70, cy + (y - cy) * 0.70, 0.045) for x, y in outline], 0.0085))
            loops.append(([(cx + math.cos(k * math.tau / 20) * 0.042, cy + math.sin(k * math.tau / 20) * 0.042, 0.045)
                           for k in range(20)], 0.006))
            for k in range(6):
                ax, ay = corners[k][0] - cx, corners[k][1] - cy
                keyed = (k + ci) % 2 == 0
                if keyed:
                    strands.append(([(cx + ax * 0.22, cy + ay * 0.22, 0.045), (cx + ax * 0.62, cy + ay * 0.62, 0.045)], 0.0055))
                beads.append((cx + ax * 0.80, cy + ay * 0.80, 0.045, 0.016 if keyed else 0.009, 1.0, 0.0))
    elif style == "hullbreakers":
        # Salvage: dented uneven patches, corrugation on every third one, weld beads down each seam, rivets and cracks.
        profile = [(1.0, 0.0), (0.93, 0.03), (0.84, 0.05), (0.6, 0.042), (0.3, 0.06)]
        level = [rng.choice((0.42, 0.58, 0.78, 1.0)) for _ in cells]
        noise, smooth = (3.0, 5.0, 0.52, 1.08), False

        def jit(ci, ri, k):
            return 0.0 if ri == 0 else 0.016 * math.sin(ci * 12.9 + ri * 5.1 + k * 2.3)

        def fill(ci, f, _k):
            return rim(f, ci, 1.0, 0.52, 1.4)
        seen = set()
        for ci, (_idv, (cx, cy), outline, _corners) in enumerate(cells):
            n = len(outline)
            run = 0.0
            for k in range(n):
                a, b = outline[k], outline[(k + 1) % n]
                ln = math.hypot(b[0] - a[0], b[1] - a[1])
                run += ln
                if run > 0.21:
                    run = 0.0
                    beads.append((cx + (b[0] - cx) * 0.80, cy + (b[1] - cy) * 0.80, 0.055, 0.015, 1.0, 0.0))
                key = (round((a[0] + b[0]) * 0.5 % PERIOD, 3) % PERIOD, round((a[1] + b[1]) * 0.5 % PERIOD, 3) % PERIOD)
                if key in seen:
                    continue
                seen.add(key)
                ang = math.atan2(b[1] - a[1], b[0] - a[0])
                m = max(1, int(ln / 0.036))
                for s in range(m):
                    t = (s + 0.5) / m
                    if rng.random() < 0.10:
                        continue
                    beads.append((a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, 0.03,
                                  0.033 * rng.uniform(0.75, 1.25), 0.55, ang + rng.uniform(-0.35, 0.35)))
            if ci % 3 == 0:
                ang = rng.uniform(0.0, math.pi)
                ca, sa = math.cos(ang), math.sin(ang)
                r_in = min(math.hypot(x - cx, y - cy) for x, y in outline) * 0.66
                for s in range(-3, 4):
                    off = s * r_in / 3.6
                    half = math.sqrt(max(0.0, r_in * r_in - off * off)) * 0.92
                    strands.append(([(cx - sa * off - ca * half, cy + ca * off - sa * half, 0.05),
                                     (cx - sa * off + ca * half, cy + ca * off + sa * half, 0.05)], 0.0125))
            else:
                for _ in range(2):
                    a0 = rng.uniform(0.0, math.tau)
                    x, y = cx, cy
                    pts = [(x, y, 0.06)]
                    for _s in range(6):
                        a0 += rng.uniform(-0.9, 0.9)
                        x += math.cos(a0) * 0.065
                        y += math.sin(a0) * 0.065
                        pts.append((x, y, 0.06))
                    strands.append((pts, [0.011 * (1.0 - 0.13 * i) for i in range(7)]))
    else:
        # Cut crystal: a table with alternating crown facets, thin ridge light and four-point glints on the junctions.
        profile = [(1.0, 0.0), (0.93, 0.07), (0.62, 0.13), (0.40, 0.16)]
        facet = [[rng.uniform(0.42, 1.0) for _k in range(16)] for _ in cells]
        noise, smooth = (2.2, 0.6, 0.66, 1.12), False

        def jit(ci, ri, k):
            return (0.05 if (k + ci) % 2 == 0 else -0.02) if ri in (1, 2) else 0.0

        def fill(ci, f, k):
            return rim(f, ci, 0.9, 0.45, 1.5) * facet[ci][k % 16]
        for ci, (_idv, (cx, cy), outline, corners) in enumerate(cells):
            for k, (vx, vy) in enumerate(corners):
                strands.append(([(cx + (vx - cx) * 0.96, cy + (vy - cy) * 0.96, 0.2),
                                 (cx + (vx - cx) * 0.40, cy + (vy - cy) * 0.40, 0.22)], [0.0095, 0.004]))
                if (ci + k) % 2 == 0:
                    stars.append((vx, vy, 0.12 if k % 3 == 0 else 0.075))
            loops.append(([(cx + (x - cx) * 0.40, cy + (y - cy) * 0.40, 0.22) for x, y in outline], 0.0055))

    # Pass R: panel fill on the relief plates, times seamless noise.
    plates = p2d_plates("plates", cells, profile, fill, p2d_fill_mat("fill", *noise), smooth, jit)
    p2d_render(sc, folder, "fill")

    # Pass G: the fine work alone.
    plates.hide_render = True
    tube = mat_soft_tube("fine", strength=1.0, power=0.9, alpha=1.0)
    relief = [plates]
    glints = None
    if loops:
        relief.append(p2d_curves("loops", p2d_tile_strands(loops), tube, cyclic=True))
    if strands:
        relief.append(p2d_curves("strands", p2d_tile_strands(strands), tube))
    if beads:
        relief.append(p2d_beads("beads", beads, p2d_attr_mat("bead")))
    if stars:
        glints = p2d_stars("stars", stars, p2d_attr_mat("star"))
    p2d_render(sc, folder, "fine")

    # Pass BA: the normal of the whole sculpt, plates and fine work together. Glints are light, not relief.
    plates.hide_render = False
    if glints is not None:
        glints.hide_render = True
    nm = p2d_normal_mat("normal")
    for ob in relief:
        ob.data.materials.clear()
        ob.data.materials.append(nm)
    p2d_render(sc, folder, "normal")
    return dict(kind=f"shield_{style}_detail", tile=tile, samples=sc.cycles.samples, cells=len(cells), device=devs)


def p2d_wave(out, args, style):
    """One seamless wave strip. X is U and wraps. Y is V: the struck point lies above V = 0, calm shield below V = 1."""
    folder = out / f"shield_{style}_wave"
    folder.mkdir(parents=True, exist_ok=True)
    res_x, res_y = 1024, 512
    sc, devs = p2d_scene(args, res_x, res_y)
    rng = random.Random({"sunward": 414911, "meridian": 414912, "hullbreakers": 414913, "glasswrights": 414914}[style])
    k = math.tau / PERIOD
    ph = [rng.uniform(0.0, math.tau) for _ in range(12)]

    def vy(v):
        return 1.0 - 2.0 * v

    def saw(x, i):
        return abs(((x / PERIOD * 9.0 + i * 0.37) % 1.0) * 2.0 - 1.0)

    def sway(x, i):
        """How far the line leaves its mean V. Whole-number waves only, so U wraps."""
        if style == "sunward":
            return 0.012 * math.sin(k * 3 * x + ph[i]) + 0.006 * math.sin(k * 8 * x + ph[i + 3])
        if style == "meridian":
            return 0.0
        if style == "hullbreakers":
            return 0.022 * math.sin(k * 5 * x + ph[i]) * math.sin(k * 3 * x + ph[i + 3]) + 0.012 * math.sin(k * 17 * x + ph[i + 6])
        return 0.030 * (saw(x, i) - 0.5)

    def swell(x, i):
        if style == "sunward":
            return 0.85 + 0.15 * math.sin(k * 6 * x + ph[i + 5])
        if style == "meridian":
            return 1.0 if ((x / PERIOD * 16.0) % 1.0) < 0.86 else 0.35
        if style == "hullbreakers":
            return max(0.22, 0.72 + 0.30 * math.sin(k * 7 * x + ph[i + 1]) * math.cos(k * 4 * x + ph[i + 2]))
        return 0.60 + 0.40 * saw(x, i)

    lines = ((WAVE_CREST_V, 0.100, 1.0), (WAVE_ECHO_V[0], 0.060, 0.55), (WAVE_ECHO_V[1], 0.042, 0.32))
    steps = 480
    xs = [-HALF * 1.25 + PERIOD * 1.25 * s / steps for s in range(steps + 1)]

    # Pass R: crest and two echoes as soft tubes.
    for i, (v, rad, power) in enumerate(lines):
        p2d_curves(f"line_{i}", [([(x, vy(v + sway(x, i)), 0.2 - 0.05 * i) for x in xs], [rad * 2.0 * swell(x, i) for x in xs])],
                   mat_soft_tube(f"line_{i}", strength=power, power=3.6, alpha=1.0), resolution=12)
    p2d_render(sc, folder, "crest")

    # Pass G: the slope of the same wave as one sculpted sheet.
    clear_non_camera()
    nx, ny = 320, 320
    verts, faces = [], []
    for j in range(ny + 1):
        v = j / ny
        edge = min(1.0, max(0.0, (v - 0.03) / 0.08)) * min(1.0, max(0.0, (0.97 - v) / 0.08))
        for i in range(nx + 1):
            x = -HALF * 1.02 + PERIOD * 1.02 * i / nx
            h = 0.0
            for li, (lv, rad, power) in enumerate(lines):
                d = (v - lv - sway(x, li)) / (rad * 1.05)
                h += power * swell(x, li) * 0.12 * math.exp(-d * d * 1.6)
            # The sheet runs past the frame so the outermost rows never sample the empty background.
            verts.append((x, vy(v) + (0.06 if j == 0 else -0.06 if j == ny else 0.0), h * edge))
    for j in range(ny):
        for i in range(nx):
            a = j * (nx + 1) + i
            faces.append((a, a + nx + 1, a + nx + 2, a + 1))
    sheet = add_mesh_object("slope", verts, faces, p2d_normal_mat("wn"))
    sheet.data.polygons.foreach_set("use_smooth", [True] * len(sheet.data.polygons))
    p2d_render(sc, folder, "slope")

    # Pass B: broken filaments that trail the crest, in each faction's own hand.
    clear_non_camera()
    strands = []
    if style == "sunward":            # rays thrown back from the crest, long then short
        for i in range(44):
            x = -HALF + (i + rng.uniform(0.2, 0.8)) * PERIOD / 44
            v0 = WAVE_CREST_V - rng.uniform(0.0, 0.03)
            ln = rng.uniform(0.22, 0.42) if i % 2 == 0 else rng.uniform(0.08, 0.18)
            strands.append(([(x + 0.02 * math.sin(s * 0.9 + i), vy(v0 - ln * s / 7.0), 0.1) for s in range(8)],
                            [0.017 * (1.0 - s / 8.0) + 0.002 for s in range(8)]))
    elif style == "meridian":         # dashes on three exact rails, plus keyed ticks
        for rail, (v, n, duty) in enumerate(((0.64, 32, 0.55), (0.58, 16, 0.30), (0.42, 24, 0.45))):
            for i in range(n):
                if rng.random() < 0.18:
                    continue
                x0 = -HALF + i * PERIOD / n
                strands.append(([(x0, vy(v), 0.1), (x0 + duty * PERIOD / n, vy(v), 0.1)], 0.013 - 0.002 * rail))
        for i in range(16):
            x0 = -HALF + (i + 0.5) * PERIOD / 16
            strands.append(([(x0, vy(0.66), 0.1), (x0, vy(0.46), 0.1)], [0.012, 0.003]))
    elif style == "hullbreakers":     # spitting arcs and loose grit
        for i in range(64):
            x = rng.uniform(-HALF, HALF)
            v = WAVE_CREST_V - rng.uniform(0.02, 0.34)
            a = rng.uniform(0.0, math.tau)
            pts = []
            for _s in range(7):
                pts.append((x, vy(min(0.84, max(0.12, v))), 0.1))
                a = rng.choice((0.0, math.pi)) if _s == 0 else a + rng.choice((-1.0, 1.0)) * rng.uniform(0.5, 1.2)
                x += math.cos(a) * 0.060
                v += math.sin(a) * 0.026
            strands.append((pts, [0.011 * (1.0 - s / 7.0) + 0.003 for s in range(7)]))
        for i in range(60):
            x, v = rng.uniform(-HALF, HALF), rng.uniform(0.20, 0.80)
            strands.append(([(x, vy(v), 0.1), (x + 0.02, vy(v) + 0.01, 0.1)], rng.uniform(0.006, 0.016)))
    else:                             # needle shards leaning off the facet points
        for i in range(52):
            x = -HALF + (i + rng.uniform(0.1, 0.9)) * PERIOD / 52
            v0 = WAVE_CREST_V + rng.uniform(-0.05, 0.02)
            ln = rng.uniform(0.07, 0.34)
            lean = (0.35 if i % 2 == 0 else -0.35) * ln * 2.0
            strands.append(([(x, vy(v0), 0.1), (x + lean * 0.5, vy(v0 - ln * 0.5), 0.1), (x + lean, vy(v0 - ln), 0.1)],
                            [0.003, 0.015, 0.002]))
    wrapped = []
    for pts, rad in strands:
        for ox in (-PERIOD, 0.0, PERIOD):
            if min(p[0] + ox for p in pts) <= HALF + 0.1 and max(p[0] + ox for p in pts) >= -HALF - 0.1:
                wrapped.append(([(p[0] + ox, p[1], p[2]) for p in pts], rad))
    p2d_curves("fil", wrapped, mat_soft_tube("fil", strength=1.0, power=0.9, alpha=1.0))
    p2d_render(sc, folder, "filament")

    # Pass A: the wash that hangs behind the crest and empties towards the struck point.
    clear_non_camera()
    verts, faces, dat = [], [], []
    ny = 96
    for j in range(ny + 1):
        v = j / ny
        back = min(1.0, max(0.0, (v - 0.05) / (WAVE_CREST_V - 0.05)))
        lead = 1.0 - min(1.0, max(0.0, (v - WAVE_CREST_V) / 0.16))
        w = (back * back * (3.0 - 2.0 * back)) * (lead * lead * (3.0 - 2.0 * lead))
        for x in (-HALF * 1.05, HALF * 1.05):
            verts.append((x, vy(v), 0.0))
            dat.append((w, w, w))
    for j in range(ny):
        faces.append((2 * j, 2 * j + 2, 2 * j + 3, 2 * j + 1))
    grain = {"sunward": (2.4, 4.0, 0.62, 1.0), "meridian": (1.4, 1.0, 0.90, 1.0),
             "hullbreakers": (3.6, 8.0, 0.30, 1.0), "glasswrights": (2.4, 2.0, 0.50, 1.0)}[style]
    p2d_mesh("wash", verts, faces, dat, p2d_fill_mat("wash", *grain))
    p2d_render(sc, folder, "wash")
    return dict(kind=f"shield_{style}_wave", pixels=res_y, width=res_x, height=res_y, samples=sc.cycles.samples, device=devs)


PHASE2D_BAKERS = {}
for _style in P2D_STYLES:
    for _part, _fn in (("field", p2d_field), ("detail", p2d_detail), ("wave", p2d_wave)):
        PHASE2D_BAKERS[f"shield_{_style}_{_part}"] = (lambda out, args, fn=_fn, style=_style: fn(out, args, style))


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
    table = dict(BAKERS, **PHASE2D_BAKERS)
    if args.kinds == "phase2d":
        selected = list(PHASE2D_BAKERS.keys())
    else:
        selected = args.kinds.split(",") if args.kinds else list(BAKERS.keys())
    t0 = time.time()
    records = []
    for kind in selected:
        if kind not in table:
            raise ValueError(f"Unknown shield bake kind: {kind}")
        print("SHIELD_BAKE_START", kind, flush=True)
        rec = table[kind](out, args)
        records.append(rec)
        print("SHIELD_BAKE_DONE", kind, flush=True)
    (out / "bake.json").write_text(json.dumps(dict(records=records, seconds=round(time.time() - t0, 2), authored=True), indent=2) + "\n")
    print("ALL_SHIELD_BAKES_DONE", len(records), round(time.time() - t0, 2), "s", flush=True)


if __name__ == "__main__":
    main()
