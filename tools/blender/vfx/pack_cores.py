"""Pack issue 3303 faction/role core bakes into 4x4 Godot flipbook atlases.

Usage:
  python pack_cores.py BAKE_OUT godot/fx/atlases/cores [--size 1024] [--kinds core_hullbreaker,...]

Writes <kind>_color.png, <kind>_flow.png, <kind>_thickness.png plus lossless .import stubs for flow/thickness
and bake_manifest.json matching the game's flipbook channel layout (color, bidirectional flow, tau/lit/heat thickness).
"""
import argparse
import hashlib
import json
import pathlib
import sys

import numpy as np
from PIL import Image, ImageFilter


def blur(x):
    return (x + np.roll(x, 1, 0) + np.roll(x, -1, 0) + np.roll(x, 1, 1) + np.roll(x, -1, 1)) / 5.0


def warp(x, u, v):
    yy, xx = np.indices(x.shape)
    xx = np.clip(xx + u, 0, x.shape[1] - 1.001)
    yy = np.clip(yy + v, 0, x.shape[0] - 1.001)
    xi = xx.astype(int)
    yi = yy.astype(int)
    xf = xx - xi
    yf = yy - yi
    return (x[yi, xi] * (1 - xf) + x[yi, xi + 1] * xf) * (1 - yf) + (
        x[yi + 1, xi] * (1 - xf) + x[yi + 1, xi + 1] * xf
    ) * yf


def optical_flow(aa, bb):
    u = v = None
    for n in (24, 48, 96, 128):
        x = np.array(Image.fromarray(aa).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        y = np.array(Image.fromarray(bb).resize((n, n), Image.Resampling.BILINEAR), dtype=np.float32) / 255.0
        if u is None:
            u = np.zeros_like(x)
            v = np.zeros_like(x)
        else:
            u = np.array(Image.fromarray(u).resize((n, n), Image.Resampling.BILINEAR)) * 2.0
            v = np.array(Image.fromarray(v).resize((n, n), Image.Resampling.BILINEAR)) * 2.0
        for _ in range(3):
            yw = warp(y, u, v)
            gy, gx = np.gradient((x + yw) * 0.5)
            dt = yw - x
            du = np.zeros_like(x)
            dv = np.zeros_like(x)
            for __ in range(24):
                ub = blur(du)
                vb = blur(dv)
                q = (gx * ub + gy * vb + dt) / (0.008 + gx * gx + gy * gy)
                du = ub - gx * q
                dv = vb - gy * q
            u += du
            v += dv
    return np.stack([u / n, v / n], axis=-1)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("src")
    p.add_argument("dst")
    p.add_argument("--size", type=int, default=1024)
    p.add_argument("--kinds", default="")
    args = p.parse_args()

    src = pathlib.Path(args.src).resolve()
    dst = pathlib.Path(args.dst).resolve()
    dst.mkdir(parents=True, exist_ok=True)

    bake_meta = json.loads((src / "bake.json").read_text(encoding="utf-8"))
    kinds = args.kinds.split(",") if args.kinds else [r["kind"] for r in bake_meta["records"]]
    size = args.size

    metadata = {}
    for kind in kinds:
        imgs = [Image.open(src / kind / f"lit_{i:02d}.png").convert("RGBA") for i in range(16)]
        has_fire = (src / kind / "fire_00.png").exists()
        fires = [Image.open(src / kind / f"fire_{i:02d}.png").convert("RGB") for i in range(16)] if has_fire else None
        # Keep crisp 3D filament/arc/flash/prism bakes razor sharp; lightly smooth volumetric Mantaflow fire.
        smooth_kinds = {"core_hullbreaker", "core_wing", "core_station"}
        if kind in smooth_kinds:
            imgs = [im.filter(ImageFilter.GaussianBlur(0.6)) for im in imgs]
            if fires is not None:
                fires = [im.filter(ImageFilter.GaussianBlur(0.5)) for im in fires]
        tile = imgs[0].width
        atlases = [Image.new("RGBA", (tile * 4, tile * 4)) for _ in range(3)]
        alphas = [np.array(im.getchannel("A")) for im in imgs]
        forwards = [optical_flow(alphas[i], alphas[min(i + 1, 15)]) for i in range(16)]
        backwards = [optical_flow(alphas[i], alphas[max(i - 1, 0)]) for i in range(16)]

        for i, im in enumerate(imgs):
            raw = np.array(im, dtype=np.float32) / 255.0
            alpha = raw[:, :, 3]
            lum = raw[:, :, 0] * 0.2126 + raw[:, :, 1] * 0.7152 + raw[:, :, 2] * 0.0722
            # Preserve full smooth 8-bit tonal gradations in color (no harsh posterization).
            color = Image.fromarray(np.uint8(np.clip(raw, 0.0, 1.0) * 255.0))
            fw = np.array(Image.fromarray(forwards[i][:, :, 0]).resize((tile, tile)))
            fy = np.array(Image.fromarray(forwards[i][:, :, 1]).resize((tile, tile)))
            bw = np.array(Image.fromarray(backwards[i][:, :, 0]).resize((tile, tile)))
            by = np.array(Image.fromarray(backwards[i][:, :, 1]).resize((tile, tile)))
            motion = Image.fromarray(np.uint8(np.clip(np.stack([fw, fy, bw, by], -1) / 0.25 + 0.5, 0.0, 1.0) * 255.0))
            tau = -np.log(np.maximum(1.0 - alpha, 0.005)) / 5.3
            if fires is not None:
                fraw = np.array(fires[i], dtype=np.float32) / 255.0
                heat = np.clip(fraw[:, :, 0] * 0.2126 + fraw[:, :, 1] * 0.7152 + fraw[:, :, 2] * 0.0722, 0.0, 1.0)
                # Channel G carries the separate cool soot/obsidian mantle mask (billows where density exists without hot flame).
                soot_mask = np.clip(alpha * (1.0 - heat * 0.72), 0.0, 1.0)
            else:
                # Single-pass bakes (arcs, flashes, cables): lum drives heat directly.
                heat = np.clip(np.maximum(lum, alpha * 0.55) * (0.20 + 0.80 * alpha), 0.0, 1.0)
                soot_mask = np.clip(lum, 0.0, 1.0)
            thick = Image.fromarray(np.uint8(np.clip(np.stack([tau, soot_mask, heat, alpha], -1), 0.0, 1.0) * 255.0))
            xy = ((i % 4) * tile, (i // 4) * tile)
            for atlas, cell in zip(atlases, (color, motion, thick)):
                atlas.paste(cell, xy)

        folder = dst / kind
        folder.mkdir(parents=True, exist_ok=True)
        for atlas, suffix in zip(atlases, ("color", "flow", "thickness")):
            target = folder / f"{kind}_{suffix}.png"
            out_img = atlas if atlas.width == size else atlas.resize((size, size), Image.Resampling.BILINEAR)
            out_img.save(target)
            if suffix != "color":
                resource = f"res://fx/atlases/cores/{kind}/{target.name}"
                cache = f"res://.godot/imported/{target.name}-{hashlib.md5(resource.encode()).hexdigest()}.ctex"
                target.with_suffix(".png.import").write_text(
                    '[remap]\nimporter="texture"\ntype="CompressedTexture2D"\npath="'
                    + cache
                    + '"\n\n[deps]\nsource_file="'
                    + resource
                    + '"\ndest_files=["'
                    + cache
                    + '"]\n\n[params]\ncompress/mode=0\ncompress/normal_map=0\nmipmaps/generate=false\nprocess/fix_alpha_border=false\nprocess/premult_alpha=false\nprocess/hdr_as_srgb=false\ndetect_3d/compress_to=0\n',
                    encoding="utf-8",
                )

        metadata[kind] = dict(
            frames=16,
            grid=4,
            tile=size // 4,
            flow_range_uv=0.125,
            max_alpha=int(max(x.max() for x in alphas)),
            nonempty_frames=int(sum(x.max() > 0 for x in alphas)),
        )

    metadata["source"] = bake_meta
    metadata["size_class"] = size
    (dst / "bake_manifest.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(metadata, indent=2))


if __name__ == "__main__":
    main()
