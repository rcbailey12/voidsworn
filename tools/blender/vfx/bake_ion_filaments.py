"""Issue 3129: CPU bakes for storm dust and forked electrical discharges.

Dust cell (Cycles CPU, sRGB scattered light and straight dust opacity):
  blender -b --factory-startup --threads 4 -P tools/blender/vfx/bake_ion_filaments.py -- godot/world/gas

Lightning atlas (NumPy only, linear data, four distinct 1024x256 paths):
  python tools/blender/vfx/bake_ion_filaments.py --arcs godot/world/gas

ion_arc_braids.png retains its original resource path. R is the leader, G the forks,
B the surrounding sheet light, A fine tendrils and scattered sparks.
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


def force_cycles_cpu(scene, samples: int = 8) -> None:
    """Guarantee pure CPU Cycles execution and explicitly keep GPUs untouched."""
    import bpy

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


ROWS = 4
HEIGHT = SIZE // ROWS


def displaced(rng, start, end, roughness):
    """Split at unequal intervals. Keep x increasing so the path cannot loop."""
    x0, y0 = start
    x1, y1 = end
    span = x1 - x0
    if span < 5:
        return [start, end]
    t = rng.uniform(0.36, 0.64)
    jump = rng.uniform(-1, 1) * roughness * min(span, 112)
    mid = (x0 + span * t, y0 + (y1 - y0) * t + jump)
    return displaced(rng, start, mid, roughness)[:-1] + displaced(rng, mid, end, roughness)


def stroke(layer, path, radius, strength=1.0):
    """Subpixel coverage of tapered segments, with round joins and no additive knots."""
    for (x, y), (ex, ey), r0, r1 in zip(path, path[1:], radius, radius[1:]):
        pad = max(r0, r1) + 1
        left = max(0, int(x - pad))
        right = min(SIZE, math.ceil(ex + pad))
        top = max(0, int(min(y, ey) - pad))
        bottom = min(HEIGHT, math.ceil(max(y, ey) + pad))
        dx, dy = ex - x, ey - y
        yy, xx = np.ogrid[top:bottom, left:right]
        t = np.clip(((xx - x) * dx + (yy - y) * dy) / (dx * dx + dy * dy), 0, 1)
        d = np.hypot(xx - x - t * dx, yy - y - t * dy)
        r = r0 + (r1 - r0) * t
        cover = np.clip(r + 0.5 - d, 0, np.minimum(1, 2 * r))
        region = layer[top:bottom, left:right]
        np.maximum(region, cover * strength, out=region)


def blur(layer, sigma):
    radius = math.ceil(3 * sigma)
    kernel = np.exp(-0.5 * (np.arange(-radius, radius + 1) / sigma) ** 2)
    kernel /= kernel.sum()

    def smooth(line):
        return np.convolve(line, kernel, mode="same")

    return np.apply_along_axis(smooth, 0, np.apply_along_axis(smooth, 1, layer))


def discharge(rng):
    """Bake one 4:1 ribbon. Keep the outer margins clear for mip filtering."""
    core, forks, wisps = np.zeros((3, HEIGHT, SIZE), dtype=np.float32)
    center = HEIGHT / 2
    path = displaced(rng, (16, center), (SIZE - 17, center), 0.21)
    xs, ys = np.array(path).T
    ys = center + (ys - center) * (rng.uniform(54, 69) / np.max(abs(ys - center)))
    path = list(zip(xs, ys))
    widths = np.interp(xs, np.linspace(0, SIZE, 26), [rng.uniform(2.8, 5.1) for _ in range(26)])
    widths *= np.clip(np.minimum(xs - xs[0], xs[-1] - xs) / 85, 0, 1)
    stroke(core, path, widths, 0.70)
    stroke(core, path, widths * 0.46)
    trunks = np.asarray(path)

    def branch(parent, side, length, radius, layer):
        nonlocal trunks
        i = rng.randrange(len(parent) // 6, 4 * len(parent) // 5)
        x, y = parent[i]
        angle = math.radians(rng.uniform(20, 50))
        tip = (x + length * math.cos(angle), y + side * length * math.sin(angle))
        if tip[0] > SIZE - 24 or not 20 < tip[1] < HEIGHT - 20:
            return None
        points = displaced(rng, (x, y), tip, 0.37)
        # A fork may share its root, but must break away and never return to a hot path.
        bx, by = np.array(points).T
        if by.min() < 14 or by.max() > HEIGHT - 14:
            return None
        # Reserve extra clearance around strong forks so mip filtering cannot
        # bridge two neighboring tips at the battle camera.
        clearance = 17 if layer is forks else 7
        away = np.minimum((bx - x) * 0.42, clearance)
        nearby = trunks[(trunks[:, 0] > x - clearance) & (trunks[:, 0] < tip[0] + clearance)]
        distance_sq = (bx[:, None] - nearby[:, 0]) ** 2 + (by[:, None] - nearby[:, 1]) ** 2
        if np.any(distance_sq < away[:, None] ** 2):
            return None
        if layer is forks:
            trunks = np.vstack((trunks, points))
        radii = radius * (1 - (bx - x) / (tip[0] - x)) ** 0.78
        stroke(layer, points, radii)
        return points

    for _ in range(54):
        side = rng.choice((-1, 1))
        limb = branch(path, side, rng.uniform(82, 185), rng.uniform(1.8, 3.1), forks)
        if limb:
            for _ in range(rng.randint(1, 4)):
                branch(limb, rng.choice((-1, 1)), rng.uniform(18, 70), rng.uniform(0.7, 1.6), wisps)
    for _ in range(62):
        branch(path, rng.choice((-1, 1)), rng.uniform(22, 98), rng.uniform(0.55, 1.2), wisps)

    # Two scatter scales keep the sheet light attached to the jagged leader.
    # Vary the broad component in patches so the surrounding gas lights unevenly.
    current = core + 0.66 * forks + 0.30 * wisps
    patches = np.interp(np.arange(SIZE), np.linspace(0, SIZE, 18), [rng.uniform(0.48, 1.3) for _ in range(18)])
    halo = blur(current, 6) * 0.84 + blur(current, 23) * patches * 1.55
    # Isolated kernels in alpha also drive the drifting mote material.
    for _ in range(35):
        x, y = rng.uniform(32, SIZE - 32), rng.uniform(20, HEIGHT - 20)
        r = rng.uniform(0.45, 1.9)
        stroke(wisps, [(x, y), (x + r, y)], [r, 0.1], rng.uniform(0.45, 1.0))
    return np.dstack((core, forks, halo, wisps))


def bake_arcs() -> np.ndarray:
    rng = random.Random(SEED)
    atlas = np.vstack([discharge(rng) for _ in range(ROWS)])
    return np.rint(np.clip(atlas, 0, 1) * 255).astype(np.uint8)


def render_dust(tmp_dir: pathlib.Path) -> np.ndarray:
    """Integrate a stack of parallel Cycles slices through a turbulent, absorbing dust cell."""
    import bpy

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
    argv = sys.argv[1:]
    if "--" in argv:
        argv = argv[argv.index("--") + 1:]
    elif "bpy" in sys.modules:
        argv = []
    ap = argparse.ArgumentParser(description="Bake storm dust or lightning on CPU.")
    ap.add_argument("--arcs", action="store_true", help="Bake the forked arc atlas instead of the dust cell")
    ap.add_argument("out_dir", nargs="?", default="godot/world/gas", help="Output folder for lossless PNG")
    return ap.parse_args(argv)


def main() -> None:
    t0 = time.time()
    args = parse_args()
    out_dir = pathlib.Path(args.out_dir).resolve()
    if args.arcs:
        rgba = bake_arcs()
        out_path = out_dir / "ion_arc_braids.png"
    else:
        with tempfile.TemporaryDirectory(prefix="vs_ion_bake_") as tmp:
            rgba = render_dust(pathlib.Path(tmp))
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
