"""Issue 3129 (Direction S2): pure-CPU Blender braided ion plasma filament & flow map.

Runs strictly on Cycles CPU (never GPU/OPTIX) to avoid colliding with GPU capture slots:
  blender -b --factory-startup --threads 4 -P tools/blender/vfx/bake_ion_filaments.py -- godot/world/gas

ion_filament_flow.png: one isolated 1024px storm cell, sRGB scattered light and straight dust opacity.
Use --arcs to rebuild the original seamless ion_arc_braids.png for lightning and motes separately.

Arc channel layout (linear data map, no sRGB curve):
  R: primary braided 3D magnetic plasma strands + short side-fork tendrils (from Blender 3D Curves)
  G: secondary fine counter-weaving razor micro-filaments + eddy spurs (from Blender 3D Curves)
  B: anisotropic magnetic current sheath + turbulent plasma flow envelope (from Cycles 4D noise)
  A: charged electric spark motes & discharge knots (from Blender 3D spark meshes + beading)
"""
import argparse
import math
import pathlib
import random
import struct
import sys
import tempfile
import time
import zlib

import bpy
import numpy as np


SIZE = 1024
SEED = 3129


def write_png_rgba8(path: pathlib.Path, rgba: np.ndarray) -> None:
    """Write a lossless 8-bit RGBA PNG directly with zero color-space conversion."""
    h, w, c = rgba.shape
    assert c == 4 and rgba.dtype == np.uint8
    # PNG Sub filter keeps smooth gradients compact without changing any sample.
    delta = rgba.copy()
    delta[:, 1:] -= rgba[:, :-1]
    raw = b"".join(b"\x01" + row.tobytes() for row in delta)

    def chunk(tag: bytes, data: bytes) -> bytes:
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    compressed = zlib.compress(raw, level=9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def force_cycles_cpu(scene: bpy.types.Scene, samples: int = 8) -> None:
    """Guarantee pure CPU Cycles execution and explicitly keep GPUs untouched."""
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "NONE"
        for dev in prefs.devices:
            dev.use = dev.type == "CPU"
    except Exception:
        pass
    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 0
    scene.cycles.diffuse_bounces = 0
    scene.cycles.glossy_bounces = 0
    scene.cycles.transmission_bounces = 0
    scene.cycles.volume_bounces = 0
    scene.cycles.transparent_max_bounces = 24
    scene.render.resolution_x = SIZE
    scene.render.resolution_y = SIZE
    scene.render.resolution_percentage = 100
    scene.render.dither_intensity = 0.0
    scene.render.filter_size = 1.0
    scene.view_settings.view_transform = "Raw"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.0
    scene.view_settings.gamma = 1.0
    scene.render.image_settings.file_format = "OPEN_EXR"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.image_settings.color_depth = "32"


def make_additive_emissive(name: str, color: tuple[float, float, float], strength: float) -> bpy.types.Material:
    """Additive transparent emission so braided plasma filaments sum cleanly where strands cross."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    emit = nt.nodes.new("ShaderNodeEmission")
    emit.inputs["Color"].default_value = (color[0], color[1], color[2], 1.0)
    emit.inputs["Strength"].default_value = strength
    transp = nt.nodes.new("ShaderNodeBsdfTransparent")
    transp.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    add = nt.nodes.new("ShaderNodeAddShader")
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(emit.outputs["Emission"], add.inputs[0])
    nt.links.new(transp.outputs["BSDF"], add.inputs[1])
    nt.links.new(add.outputs["Shader"], out.inputs["Surface"])
    return mat


def add_periodic_curve(
    collection,
    name: str,
    pts: list[tuple[float, float, float]],
    radii: list[float],
    mat: bpy.types.Material,
    wrap_x: bool = True,
    wrap_y: bool = True,
) -> None:
    """Place a beveled 3D curve and its periodic wrap copies across [-1, 0, +1] for zero-seam tiling."""
    offsets_x = (-1.0, 0.0, 1.0) if wrap_x else (0.0,)
    offsets_y = (-1.0, 0.0, 1.0) if wrap_y else (0.0,)
    curve_data = bpy.data.curves.new(name, type="CURVE")
    curve_data.dimensions = "3D"
    curve_data.resolution_u = 4
    curve_data.bevel_depth = 1.0
    curve_data.bevel_resolution = 2
    curve_data.use_fill_caps = True

    for ox in offsets_x:
        for oy in offsets_y:
            # Skip wrap copies clearly outside the [-0.62, 0.62] camera window
            xs = [p[0] + ox for p in pts]
            ys = [p[1] + oy for p in pts]
            if max(xs) < -0.62 or min(xs) > 0.62 or max(ys) < -0.62 or min(ys) > 0.62:
                continue
            spline = curve_data.splines.new("POLY")
            spline.points.add(len(pts) - 1)
            for idx, (pt, rad) in enumerate(zip(pts, radii)):
                spline.points[idx].co = (pt[0] + ox, pt[1] + oy, pt[2], 1.0)
                spline.points[idx].radius = rad

    obj = bpy.data.objects.new(name, curve_data)
    obj.data.materials.append(mat)
    collection.objects.link(obj)


def build_periodic_strand(
    rng: random.Random,
    y_base: float,
    amp_macro: float,
    amp_micro: float,
    base_radius: float,
    z_layer: float,
    steps: int = 192,
) -> tuple[list[tuple[float, float, float]], list[float]]:
    """Generate a horizontally periodic sinuous magnetic plasma filament (x from -0.5 to +0.5)."""
    p1 = rng.uniform(0.0, math.tau)
    p2 = rng.uniform(0.0, math.tau)
    p3 = rng.uniform(0.0, math.tau)
    p4 = rng.uniform(0.0, math.tau)
    f1 = rng.choice([1, 2])
    f2 = rng.choice([2, 3, 4])
    f3 = rng.choice([5, 6, 7])
    f4 = rng.choice([11, 13, 15])

    pts: list[tuple[float, float, float]] = []
    radii: list[float] = []
    for i in range(steps + 1):
        u = float(i) / float(steps)
        x = u - 0.5
        ang = u * math.tau
        dy = (
            math.sin(ang * f1 + p1) * amp_macro
            + math.sin(ang * f2 + p2) * (amp_macro * 0.48)
            + math.sin(ang * f3 + p3) * amp_micro
            + math.cos(ang * f4 + p4) * (amp_micro * 0.42)
        )
        # Keep exact wrap continuity at u = 0 and u = 1
        y = y_base + dy
        # Periodic organic plasma thickness pulsing (pinches and hot swells)
        pulse = 0.62 + 0.38 * (0.5 + 0.5 * math.sin(ang * f2 + p3)) + 0.20 * math.sin(ang * f3 + p1)
        pts.append((x, y, z_layer))
        radii.append(max(base_radius * 0.35, base_radius * pulse))
    return pts, radii


def build_fork_spur(
    rng: random.Random,
    origin: tuple[float, float, float],
    direction_sign: float,
    length: float,
    base_radius: float,
) -> tuple[list[tuple[float, float, float]], list[float]]:
    """Generate a short branching magnetic micro-fork peeling off a parent filament."""
    angle = rng.uniform(0.28, 0.72) * direction_sign
    steps = 16
    pts: list[tuple[float, float, float]] = []
    radii: list[float] = []
    px, py, pz = origin
    vx, vy = math.cos(angle), math.sin(angle)
    nx, ny = -vy, vx
    phase = rng.uniform(0.0, math.tau)
    for i in range(steps + 1):
        t = float(i) / float(steps)
        jag = math.sin(t * math.pi * 3.0 + phase) * 0.012 * math.sin(t * math.pi)
        pts.append((px + vx * length * t + nx * jag, py + vy * length * t + ny * jag, pz))
        radii.append(max(0.0007, base_radius * (1.0 - 0.85 * t)))
    return pts, radii


def add_spark_motes(collection, rng: random.Random, mat: bpy.types.Material, count: int) -> None:
    """Place scattered 3D ionized plasma spark kernels wrapped periodically for seamless tiling."""
    mesh_base = bpy.data.meshes.new("IonSparkMote")
    # Compact spark with a small, randomly oriented flare
    verts = [
        (-1.0, 0.0, 0.0),
        (1.0, 0.0, 0.0),
        (0.0, 0.85, 0.0),
        (0.0, -0.85, 0.0),
        (0.0, 0.0, 0.25),
        (0.0, 0.0, -0.25),
    ]
    faces = [
        (0, 2, 4), (2, 1, 4), (1, 3, 4), (3, 0, 4),
        (0, 4, 3), (2, 0, 5), (1, 2, 5), (3, 1, 5), (0, 3, 5),
    ]
    mesh_base.from_pydata(verts, [], faces[:4] + faces[5:])
    mesh_base.update()
    mesh_base.materials.append(mat)

    for i in range(count):
        cx = rng.uniform(-0.5, 0.5)
        cy = rng.uniform(-0.5, 0.5)
        sx = rng.uniform(0.004, 0.012)
        sy = sx * rng.uniform(0.72, 1.0)
        rot = rng.uniform(0.0, math.tau)
        for ox in (-1.0, 0.0, 1.0):
            for oy in (-1.0, 0.0, 1.0):
                px, py = cx + ox, cy + oy
                if abs(px) > 0.56 or abs(py) > 0.56:
                    continue
                obj = bpy.data.objects.new(f"Mote_{i}_{int(ox)}_{int(oy)}", mesh_base)
                obj.location = (px, py, 0.05)
                obj.rotation_euler = (0.0, 0.0, rot)
                obj.scale = (sx, sy, sy)
                collection.objects.link(obj)


def render_braids_pass(tmp_dir: pathlib.Path) -> np.ndarray:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    force_cycles_cpu(scene, samples=12)

    world = bpy.data.worlds.new("IonBraidWorld")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs[0].default_value = (0.0, 0.0, 0.0, 1.0)
        bg.inputs[1].default_value = 0.0
    scene.world = world

    cam_data = bpy.data.cameras.new("OrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = 1.0
    cam_obj = bpy.data.objects.new("OrthoCam", cam_data)
    cam_obj.location = (0.0, 0.0, 2.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    rng = random.Random(SEED)
    mat_primary = make_additive_emissive("PrimaryFilament", (1.0, 0.0, 0.0), 1.35)
    mat_secondary = make_additive_emissive("SecondaryFilament", (0.0, 1.0, 0.0), 1.25)
    mat_mote = make_additive_emissive("IonMote", (0.0, 0.0, 1.0), 1.40)

    # 6 primary braided plasma current pairs across vertical rows (true double-helix magnetic braids)
    primary_rows = [-0.42, -0.25, -0.08, 0.09, 0.26, 0.42]
    for idx, yb in enumerate(primary_rows):
        pts, radii = build_periodic_strand(
            rng,
            y_base=yb,
            amp_macro=0.062,
            amp_micro=0.015,
            base_radius=0.0056,
            z_layer=0.01 * idx,
        )
        add_periodic_curve(scene.collection, f"PrimaryStrand_{idx}", pts, radii, mat_primary)
        # Companion braided strand helically twisting around the primary current path
        braid_pts = []
        braid_rad = []
        b_phase = rng.uniform(0.0, math.tau)
        b_freq = rng.choice([3, 4, 5])
        for s_i, (pt, rad) in enumerate(zip(pts, radii)):
            u = float(s_i) / float(len(pts) - 1)
            twist = math.sin(u * math.tau * b_freq + b_phase) * 0.022
            braid_pts.append((pt[0], pt[1] + twist, pt[2] + 0.002))
            braid_rad.append(rad * 0.68)
        add_periodic_curve(scene.collection, f"PrimaryBraid_{idx}", braid_pts, braid_rad, mat_primary)
        # Add 3 branching micro-forks off each primary strand
        for f_i in range(3):
            pick = rng.randint(10, len(pts) - 11)
            sgn = 1.0 if (idx + f_i) % 2 == 0 else -1.0
            fpts, frad = build_fork_spur(rng, pts[pick], sgn, rng.uniform(0.08, 0.18), 0.0036)
            add_periodic_curve(scene.collection, f"PrimaryFork_{idx}_{f_i}", fpts, frad, mat_primary)

    # 10 finer counter-weaving secondary filaments (green channel)
    for idx in range(10):
        yb = -0.45 + idx * (0.90 / 9.0) + rng.uniform(-0.022, 0.022)
        pts, radii = build_periodic_strand(
            rng,
            y_base=yb,
            amp_macro=0.078,
            amp_micro=0.020,
            base_radius=0.0034,
            z_layer=-0.02 - 0.004 * idx,
        )
        add_periodic_curve(scene.collection, f"SecondaryStrand_{idx}", pts, radii, mat_secondary)
        for f_i in range(2):
            pick = rng.randint(8, len(pts) - 9)
            sgn = -1.0 if (idx + f_i) % 2 == 0 else 1.0
            fpts, frad = build_fork_spur(rng, pts[pick], sgn, rng.uniform(0.06, 0.15), 0.0024)
            add_periodic_curve(scene.collection, f"SecondaryFork_{idx}_{f_i}", fpts, frad, mat_secondary)

    # Scattered spark motes & plasma knots (blue channel of pass 1 -> packed into A)
    add_spark_motes(scene.collection, rng, mat_mote, count=58)

    exr_path = tmp_dir / "ion_braids.exr"
    scene.render.filepath = str(exr_path)
    bpy.ops.render.render(write_still=True)

    img = bpy.data.images.load(str(exr_path), check_existing=False)
    pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
    img.pixels.foreach_get(pixels)
    bpy.data.images.remove(img)
    return pixels.reshape((SIZE, SIZE, 4))[::-1, :, :3]


def render_sheath_pass(tmp_dir: pathlib.Path) -> np.ndarray:
    """Render seamless 4D-torus anisotropic magnetic plasma sheath flow on pure CPU Cycles."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    force_cycles_cpu(scene, samples=4)

    cam_data = bpy.data.cameras.new("OrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = 1.0
    cam_obj = bpy.data.objects.new("OrthoCam", cam_data)
    cam_obj.location = (0.0, 0.0, 2.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    mesh = bpy.data.meshes.new("SheathQuad")
    # Oversize quad past [-0.5, 0.5] so pixel filter kernels never bleed black into the border.
    mesh.from_pydata([(-0.55, -0.55, 0.0), (0.55, -0.55, 0.0), (0.55, 0.55, 0.0), (-0.55, 0.55, 0.0)], [], [(0, 1, 2, 3)])
    uv_layer = mesh.uv_layers.new(name="UVMap")
    for poly in mesh.polygons:
        for li, vi in zip(poly.loop_indices, poly.vertices):
            uv_layer.data[li].uv = [(-0.05, -0.05), (1.05, -0.05), (1.05, 1.05), (-0.05, 1.05)][vi]
    mesh.update()
    plane = bpy.data.objects.new("SheathQuad", mesh)
    scene.collection.objects.link(plane)

    mat = bpy.data.materials.new("IonSheathMat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    nodes = nt.nodes
    links = nt.links

    tc = nodes.new("ShaderNodeTexCoord")
    sep = nodes.new("ShaderNodeSeparateXYZ")
    links.new(tc.outputs["UV"], sep.inputs["Vector"])

    def mnode(op, b=None):
        n = nodes.new("ShaderNodeMath")
        n.operation = op
        if b is not None:
            n.inputs[1].default_value = float(b)
        return n

    # Anisotropic torus radii: smaller X radius -> stretched horizontally along plasma current direction!
    rx, ry = 0.72, 2.15
    ua = mnode("MULTIPLY", math.tau)
    va = mnode("MULTIPLY", math.tau)
    links.new(sep.outputs["X"], ua.inputs[0])
    links.new(sep.outputs["Y"], va.inputs[0])

    cu, su, cv, sv = mnode("COSINE"), mnode("SINE"), mnode("COSINE"), mnode("SINE")
    links.new(ua.outputs["Value"], cu.inputs[0])
    links.new(ua.outputs["Value"], su.inputs[0])
    links.new(va.outputs["Value"], cv.inputs[0])
    links.new(va.outputs["Value"], sv.inputs[0])

    xs, ys, zs, ws = mnode("MULTIPLY", rx), mnode("MULTIPLY", rx), mnode("MULTIPLY", ry), mnode("MULTIPLY", ry)
    links.new(cu.outputs["Value"], xs.inputs[0])
    links.new(su.outputs["Value"], ys.inputs[0])
    links.new(cv.outputs["Value"], zs.inputs[0])
    links.new(sv.outputs["Value"], ws.inputs[0])

    comb = nodes.new("ShaderNodeCombineXYZ")
    links.new(xs.outputs["Value"], comb.inputs["X"])
    links.new(ys.outputs["Value"], comb.inputs["Y"])
    links.new(zs.outputs["Value"], comb.inputs["Z"])

    # Domain warp for sheared Kelvin-Helmholtz plasma turbulence
    n_warp = nodes.new("ShaderNodeTexNoise")
    n_warp.noise_dimensions = "4D"
    n_warp.inputs["Scale"].default_value = 1.65
    n_warp.inputs["Detail"].default_value = 5.0
    n_warp.inputs["Roughness"].default_value = 0.60
    links.new(comb.outputs["Vector"], n_warp.inputs["Vector"])
    links.new(ws.outputs["Value"], n_warp.inputs["W"])

    vsub = nodes.new("ShaderNodeVectorMath")
    vsub.operation = "SUBTRACT"
    vsub.inputs[1].default_value = (0.5, 0.5, 0.5)
    links.new(n_warp.outputs["Color"], vsub.inputs[0])

    vsc = nodes.new("ShaderNodeVectorMath")
    vsc.operation = "SCALE"
    vsc.inputs["Scale"].default_value = 0.58
    links.new(vsub.outputs["Vector"], vsc.inputs[0])

    vadd = nodes.new("ShaderNodeVectorMath")
    vadd.operation = "ADD"
    links.new(comb.outputs["Vector"], vadd.inputs[0])
    links.new(vsc.outputs["Vector"], vadd.inputs[1])

    # Primary plasma flow sheath (R) and high-frequency ridged current striations (G)
    n_sheath = nodes.new("ShaderNodeTexNoise")
    n_sheath.noise_dimensions = "4D"
    n_sheath.inputs["Scale"].default_value = 2.10
    n_sheath.inputs["Detail"].default_value = 7.0
    n_sheath.inputs["Roughness"].default_value = 0.62
    links.new(vadd.outputs["Vector"], n_sheath.inputs["Vector"])
    links.new(ws.outputs["Value"], n_sheath.inputs["W"])

    n_ridge = nodes.new("ShaderNodeTexNoise")
    n_ridge.noise_dimensions = "4D"
    n_ridge.inputs["Scale"].default_value = 3.85
    n_ridge.inputs["Detail"].default_value = 6.0
    n_ridge.inputs["Roughness"].default_value = 0.55
    links.new(vadd.outputs["Vector"], n_ridge.inputs["Vector"])
    w2 = mnode("ADD", 5.31)
    links.new(ws.outputs["Value"], w2.inputs[0])
    links.new(w2.outputs["Value"], n_ridge.inputs["W"])

    cc = nodes.new("ShaderNodeCombineColor")
    links.new(n_sheath.outputs["Fac"], cc.inputs["Red"])
    links.new(n_ridge.outputs["Fac"], cc.inputs["Green"])
    links.new(n_warp.outputs["Fac"], cc.inputs["Blue"])

    emit = nodes.new("ShaderNodeEmission")
    links.new(cc.outputs["Color"], emit.inputs["Color"])
    out = nodes.new("ShaderNodeOutputMaterial")
    links.new(emit.outputs["Emission"], out.inputs["Surface"])

    plane.data.materials.append(mat)
    exr_path = tmp_dir / "ion_sheath.exr"
    scene.render.filepath = str(exr_path)
    bpy.ops.render.render(write_still=True)

    img = bpy.data.images.load(str(exr_path), check_existing=False)
    pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
    img.pixels.foreach_get(pixels)
    bpy.data.images.remove(img)
    return pixels.reshape((SIZE, SIZE, 4))[::-1, :, :3]


def gaussian_blur_periodic(arr: np.ndarray, sigma: float) -> np.ndarray:
    if sigma <= 0.0:
        return arr.copy()
    radius = max(1, int(math.ceil(sigma * 3.0)))
    xs = np.arange(-radius, radius + 1, dtype=np.float32)
    kernel = np.exp(-0.5 * (xs / sigma) ** 2)
    kernel /= kernel.sum()
    tmp = np.zeros_like(arr, dtype=np.float32)
    for k, w in enumerate(kernel):
        tmp += np.roll(arr, k - radius, axis=1) * w
    out = np.zeros_like(arr, dtype=np.float32)
    for k, w in enumerate(kernel):
        out += np.roll(tmp, k - radius, axis=0) * w
    return out


def pack_ion_flow(braids_rgb: np.ndarray, sheath_rgb: np.ndarray) -> np.ndarray:
    p_raw = np.clip(braids_rgb[:, :, 0], 0.0, 2.0)
    s_raw = np.clip(braids_rgb[:, :, 1], 0.0, 2.0)
    m_raw = np.clip(braids_rgb[:, :, 2], 0.0, 2.0)

    sh_base = sheath_rgb[:, :, 0]
    sh_ridge_n = sheath_rgb[:, :, 1]
    sh_warp = sheath_rgb[:, :, 2]

    # Build sharp braided filament core + soft tight plasma skirt (periodic Gaussian)
    p_glow = gaussian_blur_periodic(p_raw, 4.8)
    s_glow = gaussian_blur_periodic(s_raw, 3.2)
    m_glow = gaussian_blur_periodic(m_raw, 3.6)

    # Ridged current striations from Cycles sheath pass
    ridge = np.power(np.clip(1.0 - np.abs(sh_ridge_n * 2.0 - 1.0), 0.0, 1.0), 3.2)
    # Primary channel R: sharp Cycles 3D curves + tight plasma bloom + faint ridged tie-in
    r_ch = np.clip(p_raw * 0.85 + p_glow * 0.45 + ridge * 0.14, 0.0, 1.0)
    # Secondary channel G: counter-weaving finer 3D curves + tighter glow
    g_ch = np.clip(s_raw * 0.88 + s_glow * 0.42 + ridge * 0.18, 0.0, 1.0)
    # Sheath channel B: anisotropic Cycles plasma envelope + broad discharge sheath around primary braids
    broad_halo = gaussian_blur_periodic(p_raw * 0.7 + s_raw * 0.5, 18.0)
    sh_norm = np.clip((sh_base - np.percentile(sh_base, 6.0)) / max(np.percentile(sh_base, 98.0) - np.percentile(sh_base, 6.0), 1e-5), 0.0, 1.0)
    b_ch = np.clip(sh_norm * 0.62 + broad_halo * 0.72 + ridge * 0.16, 0.0, 1.0)
    # Alpha channel A: scattered 3D ionized spark motes + hot discharge beads along primary and secondary strands
    beads = np.clip((p_raw + s_raw * 0.7) * np.power(np.clip(sh_warp * 1.45, 0.0, 1.0), 2.4), 0.0, 1.0)
    a_ch = np.clip(m_raw * 0.92 + m_glow * 0.55 + beads * 0.62, 0.0, 1.0)

    # Keep the turbulent sheath continuous, confine braid detail to the current paths.
    r_ch *= np.clip(p_glow * 6.0, 0.0, 1.0)
    g_ch *= np.clip(s_glow * 6.0, 0.0, 1.0)
    rgba = np.stack([r_ch, g_ch, b_ch, a_ch], axis=-1)
    return np.clip(np.rint(rgba * 255.0), 0, 255).astype(np.uint8)


def render_dust(tmp_dir: pathlib.Path) -> np.ndarray:
    """Integrate a stack of parallel Cycles slices through a turbulent, absorbing dust cell."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    force_cycles_cpu(scene, samples=4)
    bpy.ops.object.camera_add(location=(0, 0, 2))
    scene.camera = bpy.context.object
    scene.camera.data.type = "ORTHO"
    scene.camera.data.ortho_scale = 1.0
    bpy.ops.mesh.primitive_plane_add(size=1.1)
    plane = bpy.context.object
    mat = bpy.data.materials.new("IonDust")
    plane.data.materials.append(mat)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    node = nt.nodes.new
    link = nt.links.new
    position = node("ShaderNodeNewGeometry").outputs["Position"]

    def turbulence(coord, scale, roughness):
        tex = node("ShaderNodeTexNoise")
        tex.noise_dimensions = "3D"
        tex.inputs["Scale"].default_value = scale
        tex.inputs["Detail"].default_value = 7.0
        tex.inputs["Roughness"].default_value = roughness
        link(coord, tex.inputs["Vector"])
        return tex.outputs

    # Warp all three axes equally. The large lobes and thin folds share the same flow.
    warp = turbulence(position, 3.8, 0.56)
    offset = node("ShaderNodeVectorMath")
    offset.operation = "SCALE"
    offset.inputs["Scale"].default_value = 0.36
    link(warp["Color"], offset.inputs[0])
    flow = node("ShaderNodeVectorMath")
    flow.operation = "ADD"
    link(position, flow.inputs[0])
    link(offset.outputs[0], flow.inputs[1])
    cloud = turbulence(flow.outputs[0], 4.6, 0.59)
    folds = turbulence(flow.outputs[0], 12.0, 0.53)
    channels = node("ShaderNodeCombineColor")
    for i, signal in enumerate((cloud, folds, warp)):
        link(signal["Fac"], channels.inputs[i])
    emit = node("ShaderNodeEmission")
    link(channels.outputs[0], emit.inputs["Color"])
    link(emit.outputs[0], node("ShaderNodeOutputMaterial").inputs["Surface"])

    def ramp(lo, hi, x):
        t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
        return t * t * (3.0 - 2.0 * t)

    axis = (np.arange(SIZE, dtype=np.float32) + 0.5) * (2.0 / SIZE) - 1.0
    radius = np.hypot(axis[:, None], axis[None, :])
    fade = 1.0 - ramp(0.57, 0.97, radius)
    trans = np.ones_like(radius)
    scatter = np.zeros_like(radius)
    scene.render.filepath = str(tmp_dir / "slice.exr")
    for z in np.linspace(0.16, -0.16, 17):
        plane.location.z = z
        bpy.ops.render.render(write_still=True)
        img = bpy.data.images.load(scene.render.filepath, check_existing=False)
        pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
        img.pixels.foreach_get(pixels)
        bpy.data.images.remove(img)
        body, fine, eddy = pixels.reshape(SIZE, SIZE, 4)[::-1, :, :3].transpose(2, 0, 1)
        depth = np.hypot(radius, z * 4.0)
        edge = depth + (eddy - 0.5) * 1.3 + (body - 0.5) * 0.8
        dust = (1.0 - ramp(0.36, 0.94, edge)) * ramp(0.39, 0.60, body)
        # Bright, ragged folds form at density transitions. Foreground dust absorbs the far side.
        strand = np.exp(-((fine - 0.53) / 0.023) ** 2)
        rim = ramp(0.29, 0.75, edge) * ramp(0.43, 0.61, eddy)
        # A softer secondary fold one eddy upstream breaks up the bright inner seam.
        fold = ramp(0.38, 0.62, fine + 0.32 * (eddy - body))
        scatter += trans * dust * rim * (0.09 + 0.25 * fold + 1.36 * strand)
        trans *= np.exp(-0.64 * dust)

    opacity = (1.0 - trans) * fade
    light = (1.0 - np.exp(-scatter * 2.8)) * ramp(0.10, 0.55, radius)
    rgb = (np.array([8, 12, 21]) + light[:, :, None] * [61, 90, 114]) * fade[:, :, None]
    return np.rint(np.dstack((rgb, opacity * 255.0))).astype(np.uint8)


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    ap = argparse.ArgumentParser(description="Bake storm dust or lightning on CPU Cycles.")
    ap.add_argument("--arcs", action="store_true", help="Bake the seamless arc data map instead of the dust cell")
    ap.add_argument("out_dir", nargs="?", default="godot/world/gas", help="Output folder for lossless PNG")
    return ap.parse_args(argv)


def main() -> None:
    t0 = time.time()
    args = parse_args()
    out_dir = pathlib.Path(args.out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="vs_ion_bake_") as tmp:
        tmp_dir = pathlib.Path(tmp)
        if args.arcs:
            rgba = pack_ion_flow(render_braids_pass(tmp_dir), render_sheath_pass(tmp_dir))
            out_path = out_dir / "ion_arc_braids.png"
        else:
            rgba = render_dust(tmp_dir)
            out_path = out_dir / "ion_filament_flow.png"
    write_png_rgba8(out_path, rgba)

    seam_lr = float(np.abs(rgba[:, 0, :].astype(np.float32) - rgba[:, -1, :].astype(np.float32)).mean()) / 255.0
    seam_tb = float(np.abs(rgba[0, :, :].astype(np.float32) - rgba[-1, :, :].astype(np.float32)).mean()) / 255.0
    kb = out_path.stat().st_size / 1024.0
    print(
        f"[bake_ion_filaments] {out_path.name}: {SIZE}x{SIZE} RGBA8 {kb:.1f} KB, "
        f"seam LR={seam_lr:.4f} TB={seam_tb:.4f}, "
        f"R=[{rgba[:,:,0].min()}..{rgba[:,:,0].max()}] G=[{rgba[:,:,1].min()}..{rgba[:,:,1].max()}] "
        f"B=[{rgba[:,:,2].min()}..{rgba[:,:,2].max()}] A=[{rgba[:,:,3].min()}..{rgba[:,:,3].max()}], "
        f"elapsed={time.time()-t0:.2f}s"
    )


if __name__ == "__main__":
    main()
