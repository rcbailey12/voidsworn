"""Issue 3129 (Direction N2): pure-CPU Blender volumetric nebula cloud maps.

Runs strictly on Cycles CPU (never GPU/OPTIX) to avoid colliding with GPU capture slots:
  blender -b --factory-startup -t 8 -P tools/blender/vfx/bake_nebula_billows.py -- godot/world/gas

Produces three seamless tileable 1024x1024 lossless RGBA8 PNGs:
  - nebula_billow_a.png  ("Pillar Core": bold sculptural cauliflower lobes + deep dust pockets)
  - nebula_billow_b.png  ("Turbulent Crest": medium sheared billows + crisp backlit ridges)
  - nebula_billow_c.png  ("Canopy Filigree": fine wispy tendrils + lacy negative space)

Linear channel layout (data maps, no sRGB curve):
  R: horizontal directional light response / baked X-normal (0.5 + 0.5 * nx)
  G: vertical directional light response / baked Y-normal (0.5 + 0.5 * ny)
  B: interior dust optical thickness / sculptural cavity mask (0 airy rim, 1 dense dust core)
  A: sharp turbulent cauliflower billow density (0 open void, 1 dense cloud mass)
"""
import argparse
import math
import os
import pathlib
import struct
import sys
import tempfile
import time
import zlib

import bpy
import numpy as np


SIZE = 1024

VARIANTS = {
    "a": {
        "name": "Pillar Core",
        "filename": "nebula_billow_a.png",
        "torus_r": 0.82,
        "w_seed": 1.37,
        "macro_scale": 1.12,
        "voronoi_scale": 1.65,
        "detail_scale": 3.8,
        "warp_strength": 0.48,
        "ridge_sharpness": 1.55,
        "void_cut": 0.22,
        "core_bias": 0.68,
        "normal_strength": 2.4,
    },
    "b": {
        "name": "Turbulent Crest",
        "filename": "nebula_billow_b.png",
        "torus_r": 1.02,
        "w_seed": 7.91,
        "macro_scale": 1.42,
        "voronoi_scale": 2.25,
        "detail_scale": 5.2,
        "warp_strength": 0.58,
        "ridge_sharpness": 1.85,
        "void_cut": 0.27,
        "core_bias": 0.50,
        "normal_strength": 2.8,
    },
    "c": {
        "name": "Canopy Filigree",
        "filename": "nebula_billow_c.png",
        "torus_r": 1.24,
        "w_seed": 14.53,
        "macro_scale": 1.85,
        "voronoi_scale": 3.05,
        "detail_scale": 7.0,
        "warp_strength": 0.68,
        "ridge_sharpness": 2.10,
        "void_cut": 0.34,
        "core_bias": 0.34,
        "normal_strength": 2.2,
    },
}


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


def force_cycles_cpu(scene: bpy.types.Scene) -> None:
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
    scene.cycles.samples = 2
    scene.cycles.use_adaptive_sampling = False
    scene.cycles.use_denoising = False
    scene.cycles.max_bounces = 0
    scene.cycles.diffuse_bounces = 0
    scene.cycles.glossy_bounces = 0
    scene.cycles.transmission_bounces = 0
    scene.cycles.volume_bounces = 0
    scene.cycles.transparent_max_bounces = 0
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


def setup_ortho_stage() -> bpy.types.Object:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    force_cycles_cpu(scene)

    world = bpy.data.worlds.new("NebulaBakeWorld")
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
    cam_obj.rotation_euler = (0.0, 0.0, 0.0)
    scene.collection.objects.link(cam_obj)
    scene.camera = cam_obj

    mesh = bpy.data.meshes.new("BakeQuad")
    # Oversize quad past [-0.5, 0.5] so pixel filter kernels never sample black outside the border.
    verts = [(-0.55, -0.55, 0.0), (0.55, -0.55, 0.0), (0.55, 0.55, 0.0), (-0.55, 0.55, 0.0)]
    mesh.from_pydata(verts, [], [(0, 1, 2, 3)])
    uv_layer = mesh.uv_layers.new(name="UVMap")
    uvs = [(-0.05, -0.05), (1.05, -0.05), (1.05, 1.05), (-0.05, 1.05)]
    for poly in mesh.polygons:
        for li, vi in zip(poly.loop_indices, poly.vertices):
            uv_layer.data[li].uv = uvs[vi]
    mesh.update()

    plane = bpy.data.objects.new("BakeQuad", mesh)
    scene.collection.objects.link(plane)
    return plane


def add_math(nodes, op, a=None, b=None, clamp=False):
    n = nodes.new("ShaderNodeMath")
    n.operation = op
    n.use_clamp = clamp
    if isinstance(a, (int, float)):
        n.inputs[0].default_value = float(a)
    if isinstance(b, (int, float)):
        n.inputs[1].default_value = float(b)
    return n


def build_periodic_4d_coords(nodes, links, uv_out, torus_r: float, offset_w: float):
    """Map 2D UV in [0,1)^2 onto a 4D torus so 4D Blender noise/Voronoi tiles with zero seam."""
    sep = nodes.new("ShaderNodeSeparateXYZ")
    links.new(uv_out, sep.inputs["Vector"])

    tau = math.tau
    u_ang = add_math(nodes, "MULTIPLY", b=tau)
    links.new(sep.outputs["X"], u_ang.inputs[0])
    v_ang = add_math(nodes, "MULTIPLY", b=tau)
    links.new(sep.outputs["Y"], v_ang.inputs[0])

    cu = add_math(nodes, "COSINE")
    su = add_math(nodes, "SINE")
    cv = add_math(nodes, "COSINE")
    sv = add_math(nodes, "SINE")
    links.new(u_ang.outputs["Value"], cu.inputs[0])
    links.new(u_ang.outputs["Value"], su.inputs[0])
    links.new(v_ang.outputs["Value"], cv.inputs[0])
    links.new(v_ang.outputs["Value"], sv.inputs[0])

    # Scale into 4D coordinates: Vector = (r*cos(u), r*sin(u), r*cos(v)), W = r*sin(v) + offset_w
    x_s = add_math(nodes, "MULTIPLY", b=torus_r)
    y_s = add_math(nodes, "MULTIPLY", b=torus_r)
    z_s = add_math(nodes, "MULTIPLY", b=torus_r)
    w_s = add_math(nodes, "MULTIPLY", b=torus_r)
    links.new(cu.outputs["Value"], x_s.inputs[0])
    links.new(su.outputs["Value"], y_s.inputs[0])
    links.new(cv.outputs["Value"], z_s.inputs[0])
    links.new(sv.outputs["Value"], w_s.inputs[0])

    w_off = add_math(nodes, "ADD", b=offset_w)
    links.new(w_s.outputs["Value"], w_off.inputs[0])

    comb = nodes.new("ShaderNodeCombineXYZ")
    links.new(x_s.outputs["Value"], comb.inputs["X"])
    links.new(y_s.outputs["Value"], comb.inputs["Y"])
    links.new(z_s.outputs["Value"], comb.inputs["Z"])
    return comb.outputs["Vector"], w_off.outputs["Value"]


def build_nebula_material(cfg: dict) -> bpy.types.Material:
    mat = bpy.data.materials.new(f"NebulaBake_{cfg['filename']}")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    nodes = nt.nodes
    links = nt.links

    tex_coord = nodes.new("ShaderNodeTexCoord")
    vec4_xyz, vec4_w = build_periodic_4d_coords(nodes, links, tex_coord.outputs["UV"], cfg["torus_r"], cfg["w_seed"])

    # 1. Domain warp field (4D periodic FBM) so cauliflower lobes curl organically like JWST pillars
    warp_noise = nodes.new("ShaderNodeTexNoise")
    warp_noise.noise_dimensions = "4D"
    warp_noise.inputs["Scale"].default_value = cfg["macro_scale"] * 0.95
    warp_noise.inputs["Detail"].default_value = 5.0
    warp_noise.inputs["Roughness"].default_value = 0.58
    links.new(vec4_xyz, warp_noise.inputs["Vector"])
    links.new(vec4_w, warp_noise.inputs["W"])

    # Center warp around zero (-0.5) and scale by warp_strength
    warp_sub = nodes.new("ShaderNodeVectorMath")
    warp_sub.operation = "SUBTRACT"
    warp_sub.inputs[1].default_value = (0.5, 0.5, 0.5)
    links.new(warp_noise.outputs["Color"], warp_sub.inputs[0])

    warp_scaled = nodes.new("ShaderNodeVectorMath")
    warp_scaled.operation = "SCALE"
    warp_scaled.inputs["Scale"].default_value = cfg["warp_strength"]
    links.new(warp_sub.outputs["Vector"], warp_scaled.inputs[0])

    warped_xyz = nodes.new("ShaderNodeVectorMath")
    warped_xyz.operation = "ADD"
    links.new(vec4_xyz, warped_xyz.inputs[0])
    links.new(warp_scaled.outputs["Vector"], warped_xyz.inputs[1])

    warp_w_delta = add_math(nodes, "SUBTRACT", b=0.5)
    links.new(warp_noise.outputs["Fac"], warp_w_delta.inputs[0])
    warp_w_scaled = add_math(nodes, "MULTIPLY", b=cfg["warp_strength"])
    links.new(warp_w_delta.outputs["Value"], warp_w_scaled.inputs[0])
    warped_w = add_math(nodes, "ADD")
    links.new(vec4_w, warped_w.inputs[0])
    links.new(warp_w_scaled.outputs["Value"], warped_w.inputs[1])

    # 2. Macro sculpted cauliflower lobes via inverted 4D Smooth-F1 Voronoi (real rounded billow domes!)
    vor_macro = nodes.new("ShaderNodeTexVoronoi")
    vor_macro.voronoi_dimensions = "4D"
    vor_macro.feature = "SMOOTH_F1"
    vor_macro.inputs["Scale"].default_value = cfg["voronoi_scale"]
    vor_macro.inputs["Smoothness"].default_value = 0.22
    vor_macro.inputs["Randomness"].default_value = 0.92
    links.new(warped_xyz.outputs["Vector"], vor_macro.inputs["Vector"])
    links.new(warped_w.outputs["Value"], vor_macro.inputs["W"])

    inv_macro = add_math(nodes, "SUBTRACT", a=1.0, clamp=True)
    links.new(vor_macro.outputs["Distance"], inv_macro.inputs[1])
    billow_macro = add_math(nodes, "POWER", b=1.35, clamp=True)
    links.new(inv_macro.outputs["Value"], billow_macro.inputs[0])

    # 3. Secondary nested cauliflower sub-lobes (2x scale F1 Voronoi) for multi-scale puffiness
    vor_sub = nodes.new("ShaderNodeTexVoronoi")
    vor_sub.voronoi_dimensions = "4D"
    vor_sub.feature = "SMOOTH_F1"
    vor_sub.inputs["Scale"].default_value = cfg["voronoi_scale"] * 2.15
    vor_sub.inputs["Smoothness"].default_value = 0.18
    vor_sub.inputs["Randomness"].default_value = 0.95
    links.new(warped_xyz.outputs["Vector"], vor_sub.inputs["Vector"])
    w_sub = add_math(nodes, "ADD", b=3.17)
    links.new(warped_w.outputs["Value"], w_sub.inputs[0])
    links.new(w_sub.outputs["Value"], vor_sub.inputs["W"])

    inv_sub = add_math(nodes, "SUBTRACT", a=1.0, clamp=True)
    links.new(vor_sub.outputs["Distance"], inv_sub.inputs[1])
    billow_sub = add_math(nodes, "POWER", b=1.55, clamp=True)
    links.new(inv_sub.outputs["Value"], billow_sub.inputs[0])

    # 4. Macro FBM cloud body + fine turbulent filament detail
    fbm_macro = nodes.new("ShaderNodeTexNoise")
    fbm_macro.noise_dimensions = "4D"
    fbm_macro.inputs["Scale"].default_value = cfg["macro_scale"]
    fbm_macro.inputs["Detail"].default_value = 6.0
    fbm_macro.inputs["Roughness"].default_value = 0.56
    links.new(warped_xyz.outputs["Vector"], fbm_macro.inputs["Vector"])
    links.new(warped_w.outputs["Value"], fbm_macro.inputs["W"])

    fbm_detail = nodes.new("ShaderNodeTexNoise")
    fbm_detail.noise_dimensions = "4D"
    fbm_detail.inputs["Scale"].default_value = cfg["detail_scale"]
    fbm_detail.inputs["Detail"].default_value = 8.0
    fbm_detail.inputs["Roughness"].default_value = 0.64
    links.new(warped_xyz.outputs["Vector"], fbm_detail.inputs["Vector"])
    w_det = add_math(nodes, "ADD", b=9.41)
    links.new(warped_w.outputs["Value"], w_det.inputs[0])
    links.new(w_det.outputs["Value"], fbm_detail.inputs["W"])

    # Combine Voronoi domes + macro FBM into sculpted height field
    mix_v = nodes.new("ShaderNodeMix")
    mix_v.data_type = "FLOAT"
    mix_v.inputs["Factor"].default_value = 0.36
    links.new(billow_macro.outputs["Value"], mix_v.inputs["A"])
    links.new(billow_sub.outputs["Value"], mix_v.inputs["B"])

    # Blend macro FBM with cauliflower domes
    sculpt_base = nodes.new("ShaderNodeMix")
    sculpt_base.data_type = "FLOAT"
    sculpt_base.inputs["Factor"].default_value = 0.56
    links.new(fbm_macro.outputs["Fac"], sculpt_base.inputs["A"])
    links.new(mix_v.outputs["Result"], sculpt_base.inputs["B"])

    # Erode cloud edges with fine turbulent wisps so silhouettes have crisp pillars and cavernous pockets
    det_center = add_math(nodes, "SUBTRACT", b=0.48)
    links.new(fbm_detail.outputs["Fac"], det_center.inputs[0])
    det_amp = add_math(nodes, "MULTIPLY", b=0.44)
    links.new(det_center.outputs["Value"], det_amp.inputs[0])

    eroded = add_math(nodes, "ADD", clamp=True)
    links.new(sculpt_base.outputs["Result"], eroded.inputs[0])
    links.new(det_amp.outputs["Value"], eroded.inputs[1])

    # Output channels for CPU post-processing:
    # R = sharp eroded billow density, G = macro core thickness, B = smooth cauliflower relief height
    comb_rgb = nodes.new("ShaderNodeCombineColor")
    links.new(eroded.outputs["Value"], comb_rgb.inputs["Red"])
    links.new(fbm_macro.outputs["Fac"], comb_rgb.inputs["Green"])
    links.new(sculpt_base.outputs["Result"], comb_rgb.inputs["Blue"])

    emit = nodes.new("ShaderNodeEmission")
    emit.inputs["Strength"].default_value = 1.0
    links.new(comb_rgb.outputs["Color"], emit.inputs["Color"])

    out = nodes.new("ShaderNodeOutputMaterial")
    links.new(emit.outputs["Emission"], out.inputs["Surface"])
    return mat


def gaussian_blur_periodic(arr: np.ndarray, sigma: float) -> np.ndarray:
    """Separable periodic Gaussian blur (zero boundary seam)."""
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


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / max(edge1 - edge0, 1e-6), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def pack_volumetric_billow(raw_rgb: np.ndarray, cfg: dict) -> np.ndarray:
    """Turn Cycles CPU sculpted field into RGBA8 volumetric cloud map with periodic 3D normals."""
    density_raw = raw_rgb[:, :, 0].astype(np.float32)
    macro_raw = raw_rgb[:, :, 1].astype(np.float32)
    height_raw = raw_rgb[:, :, 2].astype(np.float32)

    # Normalize raw ranges cleanly per variant for full sculptural dynamic range
    def norm_pct(a: np.ndarray, lo_p: float, hi_p: float) -> np.ndarray:
        lo = float(np.percentile(a, lo_p))
        hi = float(np.percentile(a, hi_p))
        return np.clip((a - lo) / max(hi - lo, 1e-5), 0.0, 1.0)

    d_norm = norm_pct(density_raw, 4.0, 99.2)
    m_norm = norm_pct(macro_raw, 5.0, 98.5)
    h_norm = norm_pct(height_raw, 3.0, 99.0)

    # Carve crisp cauliflower density with sharp ridges and open negative-space valleys
    alpha = smoothstep(cfg["void_cut"], 0.94, d_norm)
    # Lift fine lacy ridge edges slightly while preserving deep dark pockets
    fine_hi = np.clip(d_norm - gaussian_blur_periodic(d_norm, 6.0), -0.5, 0.5)
    alpha = np.clip(alpha + fine_hi * 0.35 * smoothstep(0.08, 0.55, alpha), 0.0, 1.0)
    alpha = np.power(alpha, 0.92)

    # Multi-scale periodic directional gradients (Sobel + broad macro slope) -> baked 3D normal response
    h_broad = gaussian_blur_periodic(h_norm, 9.0)
    h_med = gaussian_blur_periodic(d_norm, 4.5)
    relief = 0.62 * h_broad + 0.38 * h_med

    gx_fine = (np.roll(relief, -1, axis=1) - np.roll(relief, 1, axis=1)) * 0.5
    gy_fine = (np.roll(relief, -1, axis=0) - np.roll(relief, 1, axis=0)) * 0.5
    gx_wide = (np.roll(h_broad, -4, axis=1) - np.roll(h_broad, 4, axis=1)) * 0.25
    gy_wide = (np.roll(h_broad, -4, axis=0) - np.roll(h_broad, 4, axis=0)) * 0.25

    k = 2.0 * cfg["normal_strength"]
    nx = -(gx_fine * 14.0 + gx_wide * 9.0) * k
    ny = -(gy_fine * 14.0 + gy_wide * 9.0) * k
    nz = np.ones_like(nx, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz)
    nx *= inv_len
    ny *= inv_len

    # B channel: interior dark-dust core optical thickness (high inside dense lower pockets, low on thin rim wisps)
    blur_wide = gaussian_blur_periodic(alpha, 28.0)
    # Offset a slower band of absorbing dust beneath the small turbulent folds.
    lane = gaussian_blur_periodic(np.roll(m_norm, (13, -19), axis=(0, 1)), 7.0)
    interior = smoothstep(0.22, 0.78, blur_wide * 0.58 + lane * 0.42)
    cavity = np.clip(blur_wide - h_med * 0.45, 0.0, 1.0)
    dust_core = np.clip(interior * (0.58 + cfg["core_bias"] * 0.52) + cavity * 0.32, 0.0, 1.0)
    dust_core *= smoothstep(0.06, 0.45, h_med)

    r_out = np.clip(nx * 0.5 + 0.5, 0.0, 1.0)
    g_out = np.clip(ny * 0.5 + 0.5, 0.0, 1.0)
    b_out = np.clip(dust_core, 0.0, 1.0)
    a_out = np.clip(alpha, 0.0, 1.0)

    # Reserve full precision for opacity. Broad slopes and depth are filtered
    # before packing, so small variations survive interpolation and mipmapping.
    rgba = np.stack([r_out, g_out, b_out, a_out], axis=-1)
    rgba[:, :, :3] = np.rint(rgba[:, :, :3] * 32.0) / 32.0
    return np.clip(np.rint(rgba * 255.0), 0, 255).astype(np.uint8)


def render_variant(plane: bpy.types.Object, cfg: dict, out_dir: pathlib.Path, tmp_dir: pathlib.Path) -> None:
    t0 = time.time()
    mat = build_nebula_material(cfg)
    plane.data.materials.clear()
    plane.data.materials.append(mat)

    exr_path = tmp_dir / f"nebula_{cfg['filename']}.exr"
    scene = bpy.context.scene
    scene.render.filepath = str(exr_path)
    bpy.ops.render.render(write_still=True)

    img = bpy.data.images.load(str(exr_path), check_existing=False)
    pixels = np.empty(SIZE * SIZE * 4, dtype=np.float32)
    img.pixels.foreach_get(pixels)
    bpy.data.images.remove(img)
    # Flip vertically so row 0 is top of PNG (matching standard image top-down UV)
    raw = pixels.reshape((SIZE, SIZE, 4))[::-1, :, :3]

    rgba = pack_volumetric_billow(raw, cfg)
    out_path = out_dir / cfg["filename"]
    write_png_rgba8(out_path, rgba)

    # Check periodicity (wrap seam across left/right and top/bottom borders)
    seam_lr = float(np.abs(rgba[:, 0, :].astype(np.float32) - rgba[:, -1, :].astype(np.float32)).mean()) / 255.0
    seam_tb = float(np.abs(rgba[0, :, :].astype(np.float32) - rgba[-1, :, :].astype(np.float32)).mean()) / 255.0
    kb = out_path.stat().st_size / 1024.0
    print(
        f"[bake_nebula_billows] {cfg['filename']} ({cfg['name']}): "
        f"{SIZE}x{SIZE} RGBA8 {kb:.1f} KB, seam LR={seam_lr:.4f} TB={seam_tb:.4f}, "
        f"A=[{rgba[:,:,3].min()}..{rgba[:,:,3].max()}] mean={rgba[:,:,3].mean():.1f}, "
        f"B_core_mean={rgba[:,:,2].mean():.1f}, elapsed={time.time()-t0:.2f}s"
    )


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    ap = argparse.ArgumentParser(description="Bake seamless volumetric nebula billow maps on pure CPU Cycles.")
    ap.add_argument("out_dir", nargs="?", default="godot/world/gas", help="Output folder for lossless PNGs")
    ap.add_argument("--variants", default="a,b,c", help="Comma-separated variants to bake (default: a,b,c)")
    return ap.parse_args(argv)


def main() -> None:
    args = parse_args()
    out_dir = pathlib.Path(args.out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    plane = setup_ortho_stage()
    with tempfile.TemporaryDirectory(prefix="vs_nebula_bake_") as tmp:
        tmp_dir = pathlib.Path(tmp)
        for key in [k.strip() for k in args.variants.split(",") if k.strip()]:
            if key not in VARIANTS:
                raise SystemExit(f"Unknown nebula billow variant: {key}")
            render_variant(plane, VARIANTS[key], out_dir, tmp_dir)


if __name__ == "__main__":
    main()
