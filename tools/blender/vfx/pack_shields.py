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
  python tools/blender/vfx/pack_shields.py BAKE_OUT godot/fx/atlases/shields --phase2d

--phase2d (issue 4149) packs only the twelve float bakes of the crisp cage, and leaves the six files above alone:
  shield_<faction>_field.png   lossless: R distance to the cell edge, G cell ID, BA offset to the cell centre
  shield_<faction>_detail.png  BC7: R panel fill, G fine work, BA tangent normal
  shield_<faction>_wave.png    lossless: R crest and echoes, G signed radial slope, B filaments, A wash
  bake_manifest_phase2d.json   kept apart from bake_manifest.json, whose bytes the legacy stub list pins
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


PHASE2D_STYLES = ("sunward", "meridian", "hullbreakers", "glasswrights")
# Distance that packs to 1.0, in tiles: just past each faction's widest cell, so 8 bits step finer than a texel.
# fx_shield_cage.gd FIELD_RANGE carries the same numbers, and shield_phase2d_check.gd compares the two.
PHASE2D_RANGE = {"sunward": 0.135, "meridian": 0.072, "hullbreakers": 0.165, "glasswrights": 0.125}


def load_gray(path):
    return np.array(Image.open(path).convert("L"), dtype=np.uint8)


def write_import(target: pathlib.Path, res_path: str, mipmaps: bool, bc7: bool = False):
    stem = "res://.godot/imported/" + target.name + "-" + hashlib.md5(res_path.encode()).hexdigest()
    cache = stem + (".bptc.ctex" if bc7 else ".ctex")
    text = (
        '[remap]\n'
        'importer="texture"\n'
        'type="CompressedTexture2D"\n'
        f'path{".bptc" if bc7 else ""}="{cache}"\n\n'
        '[deps]\n'
        f'source_file="{res_path}"\n'
        f'dest_files=["{cache}"]\n\n'
        '[params]\n'
        f'compress/mode={2 if bc7 else 0}\n'
        f'compress/high_quality={"true" if bc7 else "false"}\n'
        'compress/normal_map=0\n'
        f'mipmaps/generate={"true" if mipmaps else "false"}\n'
        'process/fix_alpha_border=false\n'
        'process/premult_alpha=false\n'
        'process/hdr_as_srgb=false\n'
        'detect_3d/compress_to=0\n'
    )
    target.with_suffix(".png.import").write_text(text)


def to8(a):
    return np.clip(np.rint(np.asarray(a, dtype=np.float64) * 255.0), 0, 255).astype(np.uint8)


def pack_phase2d(src: pathlib.Path, dst: pathlib.Path):
    """Quantise the float renders into channels. No pixel is drawn or filtered here."""
    bake = json.loads((src / "bake.json").read_text())
    records = {r["kind"]: r for r in bake["records"]}
    manifest = {"authored": True, "issue": 4149, "source": "tools/blender/vfx/bake_shields.py --kinds phase2d", "surfaces": {}}
    for style in PHASE2D_STYLES:
        def load(part, name):
            return np.load(src / f"shield_{style}_{part}" / f"{name}.npy")

        span = PHASE2D_RANGE[style]
        dist = load("field", "dist")[..., 0] / 4.0            # bake units to tiles (PERIOD = 4)
        if dist.max() > span:
            raise ValueError(f"{style}: widest distance {dist.max():.4f} tile passes the packed range {span}")
        ident = load("field", "ident")
        normal = load("detail", "normal")
        maps = {
            "field": (np.stack([to8(dist / span), to8(ident[..., 0]), to8(ident[..., 1]), to8(ident[..., 2])], axis=-1),
                      "R=edge_distance,G=cell_id,B=centre_offset_u,A=centre_offset_v"),
            # Texture V runs down, so the normal's second axis flips with it.
            "detail": (np.stack([to8(load("detail", "fill")[..., 0]), to8(load("detail", "fine")[..., 0]),
                                 to8(normal[..., 0]), to8(1.0 - normal[..., 1])], axis=-1),
                       "R=panel_fill,G=fine_work,B=normal_u,A=normal_v"),
            # Slope is the part of the wave's normal that points outwards (+V), so it flips with V as well.
            "wave": (np.stack([to8(load("wave", "crest")[..., 0]), to8(1.0 - load("wave", "slope")[..., 1]),
                               to8(load("wave", "filament")[..., 0]), to8(load("wave", "wash")[..., 0])], axis=-1),
                     "R=crest_and_echoes,G=signed_radial_slope,B=filaments,A=wash"),
        }
        for part, (rgba, channels) in maps.items():
            name = f"shield_{style}_{part}"
            rec = records[name]
            target = dst / f"{name}.png"
            Image.fromarray(rgba).save(target, optimize=True)
            bc7 = part == "detail"
            sidecar = target.with_suffix(".png.import")
            if not sidecar.exists():          # keep the uid Godot gave it
                write_import(target, f"res://fx/atlases/shields/{name}.png", mipmaps=True, bc7=bc7)
            entry = {
                "width": int(rgba.shape[1]),
                "height": int(rgba.shape[0]),
                "channels": channels,
                "compress": "bc7" if bc7 else "lossless",
                "samples": rec["samples"],
                "device": rec["device"],
                "max": [int(rgba[..., c].max()) for c in range(4)],
                "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
            }
            if part == "field":
                entry["cells"] = rec["cells"]
                entry["dist_range_tile"] = span
                entry["offset_range_tile"] = 0.25
                entry["max_dist_tile"] = rec["max_dist_tile"]
            manifest["surfaces"][name] = entry
    (dst / "bake_manifest_phase2d.json").write_text(json.dumps(manifest, indent=2) + "\n", newline="\n")
    print(json.dumps(manifest, indent=2))


def main():
    p = argparse.ArgumentParser()
    p.add_argument("src")
    p.add_argument("dst")
    p.add_argument("--phase2d", action="store_true", help="pack only the issue 4149 field, detail and wave maps")
    args = p.parse_args()
    src = pathlib.Path(args.src).resolve()
    dst = pathlib.Path(args.dst).resolve()
    dst.mkdir(parents=True, exist_ok=True)
    if args.phase2d:
        pack_phase2d(src, dst)
        return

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
