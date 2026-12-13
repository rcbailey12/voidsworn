"""Pack issue 3323 Blender Cycles shield renders into Godot RGBA textures and 4x4 flipbook atlases.

Reads only Blender Cycles PNG passes written by tools/blender/vfx/bake_shields.py (no procedural mask drawing).
Writes:
  godot/fx/atlases/shields/shield_sunward_surface.png      (+ .png.import, lossless linear data)
  godot/fx/atlases/shields/shield_meridian_surface.png     (+ .png.import, lossless linear data)
  godot/fx/atlases/shields/shield_hullbreaker_surface.png  (+ .png.import, lossless linear data)
  godot/fx/atlases/shields/shield_glasswright_surface.png  (+ .png.import, lossless linear data)
  godot/fx/atlases/shields/shield_ripple_atlas.png         (+ .png.import, lossless linear data, 4x4 = 16 frames)
  godot/fx/atlases/shields/shield_events_atlas.png         (+ .png.import, lossless linear data, 4x4 = 16 frames)
  godot/fx/atlases/shields/bake_manifest.json

Usage:
  python tools/blender/vfx/pack_shields.py BAKE_OUT godot/fx/atlases/shields
"""
import argparse
import hashlib
import json
import pathlib
import numpy as np
from PIL import Image

SURFACES = [
    "shield_sunward_surface",
    "shield_meridian_surface",
    "shield_hullbreaker_surface",
    "shield_glasswright_surface",
]
FLIPBOOKS = [
    "shield_ripple_atlas",
    "shield_events_atlas",
]


def load_gray(path):
    return np.array(Image.open(path).convert("L"), dtype=np.uint8)


def write_import(target: pathlib.Path, res_path: str, mipmaps: bool):
    cache = "res://.godot/imported/" + target.name + "-" + hashlib.md5(res_path.encode()).hexdigest() + ".ctex"
    text = (
        '[remap]\n'
        'importer="texture"\n'
        'type="CompressedTexture2D"\n'
        f'path="{cache}"\n\n'
        '[deps]\n'
        f'source_file="{res_path}"\n'
        f'dest_files=["{cache}"]\n\n'
        '[params]\n'
        'compress/mode=0\n'
        'compress/normal_map=0\n'
        f'mipmaps/generate={"true" if mipmaps else "false"}\n'
        'process/fix_alpha_border=false\n'
        'process/premult_alpha=false\n'
        'process/hdr_as_srgb=false\n'
        'detect_3d/compress_to=0\n'
    )
    target.with_suffix(".png.import").write_text(text)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("src")
    p.add_argument("dst")
    args = p.parse_args()
    src = pathlib.Path(args.src).resolve()
    dst = pathlib.Path(args.dst).resolve()
    dst.mkdir(parents=True, exist_ok=True)

    manifest = {"authored": True, "surfaces": {}, "flipbooks": {}}
    bake_json = src / "bake.json"
    if bake_json.exists():
        manifest["source"] = json.loads(bake_json.read_text())

    for name in SURFACES:
        folder = src / name
        r = load_gray(folder / "pass_r.png")
        g = load_gray(folder / "pass_g.png")
        b = load_gray(folder / "pass_b.png")
        a = load_gray(folder / "pass_a.png")
        rgba = np.stack([r, g, b, a], axis=-1)
        target = dst / f"{name}.png"
        Image.fromarray(rgba, mode="RGBA").save(target)
        write_import(target, f"res://fx/atlases/shields/{name}.png", mipmaps=True)
        manifest["surfaces"][name] = {
            "width": int(rgba.shape[1]),
            "height": int(rgba.shape[0]),
            "channels": "R=surface_pattern,G=fracture_or_ridge,B=cell_id,A=detail_or_glint",
            "max": [int(r.max()), int(g.max()), int(b.max()), int(a.max())],
            "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
        }

    for name in FLIPBOOKS:
        folder = src / name
        first = load_gray(folder / "pass_r_00.png")
        tile = first.shape[0]
        atlas = np.zeros((tile * 4, tile * 4, 4), dtype=np.uint8)
        nonempty = 0
        for f in range(16):
            r = load_gray(folder / f"pass_r_{f:02d}.png")
            g = load_gray(folder / f"pass_g_{f:02d}.png")
            b = load_gray(folder / f"pass_b_{f:02d}.png")
            a = load_gray(folder / f"pass_a_{f:02d}.png")
            cell = np.stack([r, g, b, a], axis=-1)
            if cell.max() > 0:
                nonempty += 1
            ox = (f % 4) * tile
            oy = (f // 4) * tile
            atlas[oy:oy + tile, ox:ox + tile, :] = cell
        target = dst / f"{name}.png"
        Image.fromarray(atlas, mode="RGBA").save(target)
        write_import(target, f"res://fx/atlases/shields/{name}.png", mipmaps=False)
        manifest["flipbooks"][name] = {
            "frames": 16,
            "grid": 4,
            "tile": int(tile),
            "width": int(atlas.shape[1]),
            "height": int(atlas.shape[0]),
            "nonempty_frames": nonempty,
            "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
        }

    (dst / "bake_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
