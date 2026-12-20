"""Pack the substance splinter cards (issue 4154) into 1024 colour, flow and thickness atlases for the combat card shader.

  python tools/blender/vfx/combat_vfx_3563/pack_motes.py BAKE_DIR COMBAT_ATLAS_DIR [--only motes_scrap]

The three maps are the ones pack_and_sheets.py makes for the seven combat flipbooks, so the runtime draws both with the same
two shaders. 3.3 MB of graphics memory for each substance. Writes motes_manifest.json next to the
seven flipbooks' own bake_manifest.json, the Godot import settings (copied from a flipbook already in the game) and a contact
sheet beside the bake.
"""

import argparse
import json
from pathlib import Path
import sys

import numpy as np
from PIL import Image

PACKAGE_PARENT = Path(__file__).resolve().parent.parent
if str(PACKAGE_PARENT) not in sys.path:
    sys.path.insert(0, str(PACKAGE_PARENT))

from combat_vfx_3563.pack_and_sheets import composite_on_matte, pack_asset_atlases

ASSETS = ("motes_scrap", "motes_machined_steel", "motes_crystal", "motes_obsidian", "motes_tissue")


def check(frames, name):
    """No piece may touch the tile edge (it would bleed into the next frame) and every frame must hold something."""
    report = []
    for i, f in enumerate(frames):
        a = f[:, :, 3]
        edge = int(max(a[0].max(), a[-1].max(), a[:, 0].max(), a[:, -1].max()))
        cover = float((a > 24).mean())
        if edge > 8 or cover < 0.002:
            raise RuntimeError("%s frame %d: edge alpha %d, cover %.4f" % (name, i, edge, cover))
        report.append({"frame": i, "edge_alpha": edge, "cover": round(cover, 4)})
    return report


def import_settings(out, name):
    """All three maps import as the kinetic core's colour does, block-compressed (BC7): 3.3 MB a substance, where lossless flow
    and thickness would take 9.3. The pieces are small on screen, so the loss never shows. Only the colour needs mipmaps."""
    params = (out / "wpn_impact_kinetic_core" / "wpn_impact_kinetic_core_color.png.import").read_text(encoding="utf-8").split("[params]")[1]
    for kind in ("color", "flow", "thickness"):
        dst = out / name / ("%s_%s.png.import" % (name, kind))
        if not dst.exists():
            own = params if kind == "color" else params.replace("mipmaps/generate=true", "mipmaps/generate=false")
            dst.write_text('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[deps]\n\n'
                           'source_file="res://fx/atlases/combat/%s/%s_%s.png"\n\n[params]%s' % (name, name, kind, own),
                           encoding="utf-8")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("bake")
    p.add_argument("out")
    p.add_argument("--only", default="")
    a = p.parse_args()
    out = Path(a.out)
    path = out / "motes_manifest.json"
    manifest = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {"assets": {}}
    for name in ASSETS:
        src = Path(a.bake) / name
        if (a.only and name not in a.only.split(",")) or not src.exists():
            continue
        frames = [np.array(Image.open(src / ("lit_%02d.png" % i)).convert("RGBA")) for i in range(16)]
        report = check(frames, name)
        files = pack_asset_atlases(name, frames, out / name, atlas_size=1024)
        import_settings(out, name)
        rec = json.loads((src / "bake.json").read_text(encoding="utf-8"))
        manifest["assets"][name] = {**rec, "files": files, "frame_report": report}   # where vfx_bake_quality_lint.js looks
        sheet = Image.new("RGB", (8 * 180, 2 * 180), (10, 14, 24))
        for i, f in enumerate(frames):
            sheet.paste(composite_on_matte(f, 176), ((i % 8) * 180 + 2, (i // 8) * 180 + 2))
        sheet.save(Path(a.bake) / (name + "_sheet.png"))
        print("packed", name)
    path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
