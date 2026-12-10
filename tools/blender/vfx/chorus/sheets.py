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
    "ichor_jet": ("color", "flow", "thickness", "normal"),
    "wound_lip": ("color", "normal", "roughness"),
}


def ichor_shapes(t):
    """Blender camera-space blocking, shared with the provisional swatch."""
    def point(u, side, z, radius):
        return (-0.87 + 1.74 * u, 0.33 * u * u + side - 0.05, z, radius)

    # Hold a thick root for the first beat, then pull it into a short, pinched ligament.
    if t < 0.34:
        stretch = t / 0.34
        start = 0.01 + 0.29 * stretch ** 2
        end = 0.12 + 0.25 * stretch
        points = []
        for v, radius in [(0, 0.066), (0.22, 0.12), (0.50, 0.047), (0.72, 0.081), (1, 0.028)]:
            points.append(point(start + (end - start) * v, 0.045 * v * v, 0, radius * (1 - 0.65 * stretch)))
        yield "neck", points, (0.027, -0.007)

    # Three offset packets. The small drops start inside a packet, then peel away at different angles.
    for i, (born, origin, reach, side, mass, elongation) in enumerate([
        (-0.05, 0.035, 0.92, 0.07, 0.124, 1.74), (0.17, 0.27, 0.80, 0.27, 0.071, 1.30),
        (0.23, 0.31, 0.92, -0.21, 0.061, 1.33),
        (0.08, 0.035, 0.74, -0.09, 0.113, 1.56), (0.31, 0.29, 0.67, -0.28, 0.062, 1.37),
        (0.19, 0.035, 0.57, 0.055, 0.095, 1.55), (0.37, 0.19, 0.56, 0.24, 0.058, 1.24),
    ]):
        age = (t - born) / (1 - born)
        if age <= 0:
            continue
        advance = 1 - (1 - age) ** 2.2
        u = origin + (reach - origin) * advance
        size = mass * min(1.0, 0.42 + age * 10) * (1 - age * 0.41)
        slope = (0.66 * u + side / (reach - origin)) / 1.74
        angle = math.atan(slope)
        half = size * (elongation - (elongation - 1) * age)
        center = point(u, side * advance, 0.055 * (i % 3 - 1), size)
        tip = (center[0] + half * math.cos(angle), center[1] + half * math.sin(angle), center[2], size)
        step = (reach - origin) * 2.2 * (1 - age) ** 1.2 / ((FRAMES - 1) * (1 - born))
        yield f"drop_{i}", [center, tip], (0.87 * step, -slope * 0.87 * step)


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
    (out / "bake_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")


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
    # Project the bake blocking into provisional soft, curved surfaces until the Board bake.
    empty = {"color": (0, 0, 0, 0), "flow": (128, 128, 128, 255), "thickness": (0, 0, 0, 255),
             "normal": (128, 128, 255, 255)}
    pixels = bytearray(empty[channel] * (tile * tile))
    scale = tile / 2
    cover = [-math.inf] * (tile * tile)
    for name, points, flow in ichor_shapes(phase):
        knots = [((x + 1) * scale - 0.5, (1 - y) * scale - 0.5, z * scale, r * scale) for x, y, z, r in points]
        for (ax, ay, az, ar), (bx, by, bz, br) in zip(knots, knots[1:]):
            dx, dy = bx - ax, by - ay
            length = math.hypot(dx, dy)
            ex, ey = dx / length, dy / length
            blob = name != "neck"
            pad = max(ar, br, length if blob else 0) + 1
            for y in range(max(0, math.floor(min(ay, by) - pad)), min(tile, math.ceil(max(ay, by) + pad))):
                for x in range(max(0, math.floor(min(ax, bx) - pad)), min(tile, math.ceil(max(ax, bx) + pad))):
                    px, py = x - ax, y - ay
                    if blob:
                        along, across = (px * ex + py * ey) / length, (-px * ey + py * ex) / ar
                        q = math.hypot(along, across)
                        nx, ny = along * ar / length * ex - across * ey, along * ar / length * ey + across * ex
                        r, z = ar, az
                    else:
                        u = max(0, min(1, (px * ex + py * ey) / length))
                        r, z = ar + u * (br - ar), az + u * (bz - az)
                        nx, ny = (px - dx * u) / r, (py - dy * u) / r
                        q = math.hypot(nx, ny)
                    alpha = max(0, min(1, 0.5 + (1 - q) * r / 1.45))
                    if alpha == 0:
                        continue
                    dome = math.sqrt(max(0, 1 - q * q))
                    depth = r * dome
                    surface = z + depth - 2.0 * (1.0 - alpha)
                    at = y * tile + x
                    if surface <= cover[at]:
                        continue
                    cover[at] = surface
                    norm = math.sqrt(nx * nx + ny * ny + dome * dome)
                    nx, ny, nz = nx / norm, -ny / norm, dome / norm
                    if channel == "color":
                        # A broad side key and a tighter wet catchlight, also used in the Blender pass.
                        key = max(0, -0.43 * nx + 0.76 * ny + 0.48 * nz)
                        glint = max(0, -0.25 * nx + 0.44 * ny + 0.86 * nz) ** 12
                        tone = round(255 * min(1, 0.25 + 0.51 * key + 0.27 * glint))
                        pixel = (tone, tone, tone, round(255 * alpha))
                    elif channel == "flow":
                        rg = [round(max(0, min(255, 127.5 + 127.5 * v / (32 / 255)))) for v in flow]
                        pixel = (*rg, 128, 255)
                    elif channel == "normal":
                        pixel = tuple(round(255 * (0.5 + 0.5 * v)) for v in (nx, ny, nz)) + (255,)
                    else:
                        value = round(255 * min(1, depth / scale * 8))
                        pixel = (value, value, value, 255)
                    pixels[at * 4:at * 4 + 4] = bytes(pixel)
    return pixels


if __name__ == "__main__":
    pack(Path(sys.argv[1]), 64, placeholder, "placeholder")
