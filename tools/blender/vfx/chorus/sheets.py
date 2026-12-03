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
    result = bytearray()
    for row in range(tile):
        for col in range(tile):
            x, y = (col + 0.5) / tile, (row + 0.5) / tile - 0.5
            if asset == "wound_lip":
                u = (x - 0.5) * 2.85
                r = math.hypot(u, (y + 0.1 * u) * 4.6)
                dist = abs(r - (0.72 + phase * 0.10)) - 0.13 - 0.07 * math.sin(x * 66)
            else:
                fork = 0.18 if asset == "tissue_tear" else 0.11
                length = (0.61 + phase * 0.32) if asset == "ichor_jet" else 0.87
                dist = min(max(abs(y - (i - 1) * (0.035 + fork * x) + 0.05 * math.sin(x * 7 + i))
                               - (0.043 * (1 - x) + 0.012), 0.07 - x, x - (length - 0.07 * i))
                           for i in range(3))
                if asset == "tissue_tear" and phase > 0.40:
                    dist = max(dist, (phase - 0.4) * 0.17 - abs(x - 0.49))
            alpha = round(255 * max(0, min(1, 0.5 - dist * tile * 0.7)))
            tone = round(176 + 53 * abs(math.sin(x * 26 + y * 18)))
            data = {
                "color": (tone, tone, tone, alpha),
                "flow": (137 if asset == "ichor_jet" else 128, 128, 128, 255),
                "thickness": (alpha, alpha, alpha, 255),
                "normal": (128 + round(24 * math.sin(y * 25)), 128, 249, 255),
                "roughness": (91, 91, 91, 255),
            }
            result.extend(data[channel])
    return result


if __name__ == "__main__":
    pack(Path(sys.argv[1]), 64, placeholder, "placeholder")
