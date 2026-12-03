"""CH-DEATH-C geometry bakes. Run via bake_chorus.bat on the Board GPU lane."""

import argparse
import math
import random
import sys
from pathlib import Path

import bpy
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from sheets import FRAMES, pack

TILE = 512
TAU = math.tau


def tube(name, points, radius, channel, shade, rough, flow=(0.0, 0.0)):
    """Lay out a tapered strip in the bake frame, with a real lit cross-section."""
    curve = bpy.data.curves.new(name, "CURVE")
    curve.dimensions = "3D"
    curve.resolution_u = 6
    curve.bevel_depth = radius
    curve.bevel_resolution = 3
    spline = curve.splines.new("BEZIER")
    spline.bezier_points.add(len(points) - 1)
    for knot, (x, y, z, r) in zip(spline.bezier_points, points):
        knot.co = (x, y, z)
        knot.radius = max(0.01, r)
        knot.handle_left_type = knot.handle_right_type = "AUTO"
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(surface(channel, shade, rough, radius, flow))


def surface(channel, shade, rough, radius, flow):
    mat = bpy.data.materials.new(channel)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    nodes.clear()
    emit = nodes.new("ShaderNodeEmission")
    links.new(emit.outputs[0], nodes.new("ShaderNodeOutputMaterial").inputs["Surface"])
    if channel == "normal":
        normal = nodes.new("ShaderNodeNewGeometry")
        encode = nodes.new("ShaderNodeVectorMath")
        encode.operation = "MULTIPLY_ADD"
        encode.inputs[1].default_value = (0.5, 0.5, 0.5)
        encode.inputs[2].default_value = (0.5, 0.5, 0.5)
        links.new(normal.outputs["Normal"], encode.inputs[0])
        links.new(encode.outputs["Vector"], emit.inputs["Color"])
    elif channel == "color":
        tex = nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 18.0
        tex.inputs["Detail"].default_value = 3.0
        ramp = nodes.new("ShaderNodeValToRGB")
        ramp.color_ramp.elements[0].color = (shade * 0.45,) * 3 + (1,)
        ramp.color_ramp.elements[1].color = (shade,) * 3 + (1,)
        links.new(tex.outputs["Fac"], ramp.inputs[0])
        links.new(ramp.outputs[0], emit.inputs["Color"])
    else:
        span = 32 / 255
        if channel == "flow":
            rgb = tuple(0.5 + 0.5 * max(-1, min(1, v / span)) for v in flow) + (0.5,)
        elif channel == "thickness":
            rgb = (min(0.96, radius * 14.0),) * 3
        else:
            rgb = (rough,) * 3
        emit.inputs["Color"].default_value = (*rgb, 1)
    return mat


def tissue_tear(t, channel):
    split = max(0.0, t - 0.30)
    for i in range(11):
        r = random.Random(2827 + i)
        shift = r.uniform(-0.30, 0.30)
        phase = r.random() * TAU
        root = r.uniform(-0.87, -0.77)
        tip = r.uniform(0.68, 0.89)
        # Fibres separate at different frames. The last few hold across the gap before snapping.
        breaking = max(0.0, t - (0.31 + i * 0.039))
        gap = breaking * (0.14 + 0.55 * r.random())
        radius = r.uniform(0.017, 0.035)
        ranges = [(root, tip)] if gap == 0 else [(root, -gap), (gap, tip)]
        for j, (lo, hi) in enumerate(ranges):
            pts = []
            for k in range(8):
                u = k / 7
                x = lo + (hi - lo) * u
                y = shift * (0.62 + abs(x) * 0.80) + math.sin(phase + x * 6.0) * (0.026 + split * 0.11)
                pts.append((x, y, 0.03 * math.cos(phase + x * 4), 0.42 + 0.47 * abs(x) + 0.1 * math.sin(u * 21)))
            tube(f"fibre_{i}_{j}", pts, radius, channel, 0.96, 0.37,
                 ((-1 if j == 0 else 1) * 0.020 if gap else 0.0, 0.0))


def ichor_jet(t, channel):
    for i in range(6):
        end = min(0.92, -0.31 + t * 1.37 - i * 0.09)
        start = -0.83 + max(0, t - 0.59) * (1.12 + i * 0.18)
        if start >= end:
            continue
        pts = []
        for k in range(8):
            u = k / 7
            x = start + (end - start) * u
            y = -0.085 + ((i % 3 - 1) * 0.27 + i * 0.024) * (x + 0.84) ** 1.16
            y += 0.038 * math.sin(i + u * 6.4 - t * 7.0)
            pts.append((x, y, i * 0.014, (1.0 - u * 0.94) * (0.75 + 0.22 * math.sin(u * 13 + i))))
        tube(f"ichor_ribbon_{i}", pts, 0.077 - i * 0.008, channel, 0.92, 0.22, (0.044, -0.007))
    for i in range(4):
        x = -0.42 + t * (1.27 + i * 0.12) - i * 0.12
        y = (i - 1.8) * t * 0.25 + 0.055
        if x < 0.86:
            tube(f"free_drop_{i}", [(x - 0.06, y, 0.02, 0.28), (x, y, 0.02, 1), (x + 0.04, y, 0.02, 0.06)],
                 0.034 - i * 0.004, channel, 0.89, 0.22, (0.042, -(i - 1.8) * 0.008))


def wound_lip(t, channel):
    for ring in range(3):
        for i in range(7):
            pts = []
            for j in range(6):
                a = TAU * i / 7 + 0.14 * ring + j * 0.174
                rough = 1 + 0.08 * math.sin(a * 11) + 0.05 * math.cos(a * 17 + ring)
                x = math.cos(a) * (0.67 + ring * 0.055 + t * 0.057) * rough
                y = math.sin(a) * (0.21 + ring * 0.062 + t * 0.024) * rough - x * 0.19
                pts.append((x, y, 0.08 + 0.012 * ring, 0.40 + 0.60 * math.sin(j * math.pi / 5)))
            tube(f"chitin_lip_{ring}_{i}", pts, 0.074 - ring * 0.013, channel,
                 [0.95, 0.84, 0.66][ring], [0.28, 0.40, 0.56][ring])


def setup():
    scene = bpy.context.scene
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    bpy.ops.object.camera_add(location=(0, 0, 4), rotation=(0, 0, 0))
    scene.camera = bpy.context.object
    scene.camera.data.type = "ORTHO"
    scene.camera.data.ortho_scale = 2.0
    scene.render.engine = "CYCLES"
    cycles = bpy.context.preferences.addons["cycles"].preferences
    cycles.compute_device_type = "OPTIX"
    cycles.refresh_devices()
    gpu = [d for d in cycles.devices if d.type == "OPTIX"]
    if not gpu:
        raise RuntimeError("No OptiX device found for the Board bake")
    for dev in cycles.devices:
        dev.use = dev in gpu
    scene.cycles.device = "GPU"
    scene.cycles.samples = 12
    scene.cycles.use_denoising = False
    scene.render.resolution_x = scene.render.resolution_y = TILE
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "Raw"
    return scene


def run(scratch, out):
    scene = setup()
    takes = {f.__name__: f for f in (tissue_tear, ichor_jet, wound_lip)}
    scratch.mkdir(parents=True, exist_ok=True)

    def frame(asset, channel, index):
        for obj in list(scene.objects):
            if obj != scene.camera:
                bpy.data.objects.remove(obj, do_unlink=True)
        for bucket in (bpy.data.curves, bpy.data.materials):
            for item in list(bucket):
                if item.users == 0:
                    bucket.remove(item)
        takes[asset](index / (FRAMES - 1), channel)
        path = scratch / f"{asset}_{channel}_{index:02d}.png"
        scene.render.filepath = str(path)
        bpy.ops.render.render(write_still=True)
        img = bpy.data.images.load(str(path), check_existing=False)
        img.colorspace_settings.name = "Non-Color"
        pixels = np.empty(TILE * TILE * 4, dtype=np.float32)
        img.pixels.foreach_get(pixels)
        bpy.data.images.remove(img)
        pixels = pixels.reshape(TILE, TILE, 4)[::-1].copy()
        if channel != "color":
            absent = pixels[:, :, 3] < 0.05
            fill = {"flow": (0.5, 0.5, 0.5), "normal": (0.5, 0.5, 1.0),
                    "roughness": (0.6,) * 3, "thickness": (0.0,) * 3}[channel]
            pixels[absent, :3] = fill
            pixels[:, :, 3] = 1.0
        return np.rint(pixels.clip(0, 1) * 255).astype(np.uint8).tobytes()

    # Stage a complete pack before touching the checked-in binding paths.
    stage = scratch / "packed"
    pack(stage, TILE, frame, "blender_bake")
    out.mkdir(parents=True, exist_ok=True)
    for path in stage.glob("*.png"):
        (out / path.name).write_bytes(path.read_bytes())
    (out / "bake_manifest.json").write_bytes((stage / "bake_manifest.json").read_bytes())


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("scratch", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    run(args.scratch.resolve(), args.out.resolve())
