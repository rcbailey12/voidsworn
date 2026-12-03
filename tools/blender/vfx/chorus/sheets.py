"""Shared 16-frame atlas packing. Also makes the small, explicitly provisional sheets."""

import json
import math
import struct
import sys
import zlib
from pathlib import Path

GRID = 4
FRAMES = GRID ** 2
CHANNELS = {
    "tissue_tear": ("color", "flow", "thickness"),
    "ichor_jet": ("color", "flow", "thickness"),
    "wound_lip": ("color", "normal", "roughness"),
}


def ichor_shapes(t):
    """One authored take, in Blender camera space, for the bake and its provisional swatch."""
    def point(u, side, z, radius):
        return (-0.87 + 1.74 * u, 0.61 * u * u + side - 0.14, z, radius)

    # Pressure leaves a thick root and a thinning neck. The root pinches off early.
    front = 1 - (1 - t) ** 2.4
    start = 0.38 * (1 - (1 - max(0, (t - 0.20) / 0.80)) ** 2)
    end = 0.17 + 0.24 * front
    if end - start > 0.035:
        points = []
        for i in range(7):
            v = i / 6
            radius = (0.112 - 0.076 * v) * (1 - 0.58 * t) * (1 + 0.20 * math.sin(v * 18 - 8 * t))
            radius *= (1 - 0.83 * v ** 7) * (0.30 if i == 0 and t > 0.26 else 1)
            points.append(point(start + (end - start) * v, 0.042 * math.sin(v * 5.4) * v, 0.0, radius))
        yield "neck", points, 0.94, (0.021, -0.005)

    # Offset the release, travel, spread and volume of each packet. No constant-speed train.
    for i, (born, reach, side, mass) in enumerate([
        (-0.22, 0.98, 0.025, 0.067), (-0.13, 0.88, -0.28, 0.056),
        (-0.02, 0.82, 0.33, 0.078), (0.05, 0.70, -0.37, 0.048),
        (0.10, 0.64, 0.16, 0.067), (0.17, 0.58, -0.19, 0.052),
        (0.21, 0.59, 0.43, 0.034), (0.24, 0.48, -0.41, 0.039),
    ]):
        age = (t - born) / (1 - born)
        if age <= 0:
            continue
        advance = 1 - (1 - age) ** 2.5
        u = 0.035 + (reach - 0.035) * advance
        size = mass * min(1.0, 0.45 + age * 9) * (1 - age * 0.54)
        half = size * (1.02 - 0.64 * age)
        y = side * advance
        z = 0.026 * (i % 3 - 1)
        points = [point(u - half, y - side * half, z, size * 0.15),
                  point(u - half * 0.24, y, z + size * 0.12, size),
                  point(u + half, y + side * half, z, size * 0.09)]
        step = (reach - 0.035) * 2.5 * (1 - age) ** 1.5 / ((FRAMES - 1) * (1 - born))
        yield f"drop_{i}", points, 0.92 - 0.40 * u, (0.87 * step, -(1.22 * u + side) * step * 0.5)


def png(path, size, rgba):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    stride = size * 4
    pixels = b"".join(b"\0" + bytes(rgba[i:i + stride]) for i in range(0, len(rgba), stride))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(pixels, 9)) + chunk(b"IEND", b""))


def pack(out, tile, get_frame, status):
    out.mkdir(parents=True, exist_ok=True)
    size = GRID * tile
    manifest = {"status": status, "grid": GRID, "frames": FRAMES, "tile": tile,
                "frame_order": "left to right, top to bottom", "flow_range_uv": 32 / 255, "assets": {}}
    for asset, channels in CHANNELS.items():
        nonempty = 0
        for channel in channels:
            sheet = bytearray(size * size * 4)
            for f in range(FRAMES):
                frame = get_frame(asset, channel, f)
                if len(frame) != tile * tile * 4:
                    raise ValueError(f"{asset} {channel} frame {f}: wrong byte count")
                if channel == "color" and max(frame[3::4]) > 31:
                    nonempty += 1
                x, y = (f % GRID) * tile, (f // GRID) * tile
                for row in range(tile):
                    start = ((y + row) * size + x) * 4
                    sheet[start:start + tile * 4] = frame[row * tile * 4:(row + 1) * tile * 4]
            png(out / f"{asset}_{channel}.png", size, sheet)
        if nonempty != FRAMES:
            raise ValueError(f"{asset}: {nonempty}/{FRAMES} nonempty colour frames")
        manifest["assets"][asset] = {"channels": list(channels), "nonempty_frames": nonempty}
    (out / "bake_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


def placeholder(asset, channel, f, tile=64):
    # Wiring swatches only. The production recipe is the geometry in bake_chorus.py.
    phase = f / (FRAMES - 1)
    if asset == "ichor_jet":
        return ichor_placeholder(channel, phase, tile)
    result = bytearray()
    for row in range(tile):
        for col in range(tile):
            x, y = (col + 0.5) / tile, (row + 0.5) / tile - 0.5
            if asset == "wound_lip":
                u = (x - 0.5) * 2.85
                r = math.hypot(u, (y + 0.1 * u) * 4.6)
                dist = abs(r - (0.72 + phase * 0.10)) - 0.13 - 0.07 * math.sin(x * 66)
            else:
                dist = min(max(abs(y - (i - 1) * (0.035 + 0.18 * x) + 0.05 * math.sin(x * 7 + i))
                               - (0.043 * (1 - x) + 0.012), 0.07 - x, x - (0.87 - 0.07 * i))
                           for i in range(3))
                if phase > 0.40:
                    dist = max(dist, (phase - 0.4) * 0.17 - abs(x - 0.49))
            alpha = round(255 * max(0, min(1, 0.5 - dist * tile * 0.7)))
            tone = round(176 + 53 * abs(math.sin(x * 26 + y * 18)))
            data = {
                "color": (tone, tone, tone, alpha),
                "flow": (128, 128, 128, 255),
                "thickness": (alpha, alpha, alpha, 255),
                "normal": (128 + round(24 * math.sin(y * 25)), 128, 249, 255),
                "roughness": (91, 91, 91, 255),
            }
            result.extend(data[channel])
    return result


def ichor_placeholder(channel, phase, tile):
    # Project the bake's knots into a provisional colour, motion or thickness swatch.
    empty = {"color": (0, 0, 0, 0), "flow": (128, 128, 128, 255), "thickness": (0, 0, 0, 255)}
    pixels = bytearray(empty[channel] * (tile * tile))
    cover = [-0.62] * (tile * tile)
    scale = tile / 2
    for _, points, shade, flow in ichor_shapes(phase):
        knots = [((x + 1) * scale - 0.5, (1 - y) * scale - 0.5, r * scale) for x, y, _, r in points]
        for (ax, ay, ar), (bx, by, br) in zip(knots, knots[1:]):
            dx, dy = bx - ax, by - ay
            pad = max(ar, br) + 1
            for y in range(max(0, math.floor(min(ay, by) - pad)), min(tile, math.ceil(max(ay, by) + pad))):
                for x in range(max(0, math.floor(min(ax, bx) - pad)), min(tile, math.ceil(max(ax, bx) + pad))):
                    u = max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)))
                    r = ar + u * (br - ar)
                    distance = math.hypot(x - ax - dx * u, y - ay - dy * u)
                    inside = r - distance
                    at = y * tile + x
                    if inside <= cover[at]:
                        continue
                    cover[at] = inside
                    dome = math.sqrt(max(0, 1 - (distance / r) ** 2))
                    if channel == "color":
                        tone = round(255 * shade * (0.58 + 0.42 * dome))
                        pixel = (tone, tone, tone, round(255 * min(1, 0.62 + inside)))
                    elif channel == "flow":
                        rg = [round(max(0, min(255, 127.5 + 127.5 * v / (32 / 255)))) for v in flow]
                        pixel = (*rg, 128, 255)
                    else:
                        depth = round(255 * min(1, r / scale * 14) * dome)
                        pixel = (depth, depth, depth, 255)
                    pixels[at * 4:at * 4 + 4] = bytes(pixel)
    return pixels


if __name__ == "__main__":
    pack(Path(sys.argv[1]), 64, placeholder, "placeholder")
