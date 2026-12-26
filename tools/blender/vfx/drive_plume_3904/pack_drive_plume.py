"""Issue 3904: pack the drive-plume field renders (bake_drive_plume.py) into one looping 4x4 atlas.

  python pack_drive_plume.py BAKE_OUT GODOT_ATLAS_ROOT     (GODOT_ATLAS_ROOT = godot/fx/atlases/engines)

Writes <root>/lw_drive_plume/lw_drive_plume_fields.png (RGB8): R core, G flame body, B outer wash.
Each channel is scaled by ONE number for all 16 frames (so no frame is brighter than another and the loop never
pulses) and stored as a square root for low-end precision: the runtime squares it back. The import is lossless with
mipmaps (the plume is a few pixels wide at the battle camera; mipmaps keep it from sparkling). Every tile edge is
black by construction, so mip levels never bleed one frame into the next.

Deflicker: big slow billows (the wash has only a few per tile) make one frame carry more total light than another,
which reads as a slow breathing of the whole plume. Each frame's channel is scaled so its total equals the loop
average; the factors change smoothly frame to frame (the bake loops), so the shapes and the seam are untouched.

The manifest records the per-channel scales, the deflicker factors and a seam check: the change from frame 15 to frame 0 must look like
any other step (the bake loops), not like a cut.

Issue 4154: the asset name comes from the bake's own record, so a faction plume or thruster burst (faction_fields.py)
packs the same way. A burst plays once, so it keeps its own rise and fall (no deflicker, no seam to check) and is stored
block-compressed: a thruster burst is only ever a few dozen pixels wide.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

src, root = Path(sys.argv[1]), Path(sys.argv[2])
bake = json.loads((src / 'bake.json').read_text())
KIND, LOOP, CHANNELS, tile = (bake[key] for key in ('kind', 'loop', 'channels', 'tile'))
# Match bake_drive_plume.py and faction_fields.py without importing Blender.
contracts = {'lw_drive_plume': (True, {'R': 'core', 'G': 'flame body', 'B': 'outer wash'})}
for faction in ('glasswrights', 'chorus', 'eclipse'):
    fields = {'R': 'core', 'G': 'body', 'B': 'wash'}
    contracts['lw_drive_plume_' + faction] = (True, fields)
    contracts['lw_rcs_' + faction] = (False, fields)
if (type(LOOP) is not bool or contracts.get(KIND) != (LOOP, CHANNELS)
        or bake['frames'] != 16 or type(tile) is not int or tile <= 4):
    sys.exit('Invalid drive plume bake.json metadata')
paths = [src / ('field_%02d.npy' % i) for i in range(16)]
if set(src.glob('field_*.npy')) != set(paths):
    sys.exit('Expected exactly field_00.npy through field_15.npy')
frames = []
for path in paths:
    frame = np.load(path, allow_pickle=False).astype(np.float32)
    if frame.shape != (tile, tile, 3) or not np.isfinite(frame).all():
        sys.exit('Invalid drive plume frame: ' + str(path))
    frames.append(frame)
stack = np.stack(frames)                                   # 16 x T x T x 3, scene-linear emission
frame_tot = stack.mean(axis=(1, 2))                        # 16 x 3
deflicker = frame_tot.mean(axis=0)[None, :] / np.maximum(frame_tot, 1e-9)
if not LOOP:
    deflicker = np.ones_like(frame_tot)
stack = stack * deflicker[:, None, None, :]
frames = [stack[i] for i in range(16)]
scales = [float(np.percentile(stack[..., c][stack[..., c] > 1e-4], 99.8)) for c in range(3)]
atlas = np.zeros((tile * 4, tile * 4, 3), dtype=np.uint8)
norm = []
for i, f in enumerate(frames):
    n = np.clip(f / np.array(scales)[None, None, :], 0.0, 1.0)
    cell = np.sqrt(n)
    # Black border: the outermost 2 texels of every tile are zero (bilinear and mip reads never reach a neighbour).
    cell[:2] = 0; cell[-2:] = 0; cell[:, :2] = 0; cell[:, -2:] = 0
    y, x = (i // 4) * tile, (i % 4) * tile
    atlas[y:y + tile, x:x + tile] = np.uint8(np.clip(cell * 255.0 + 0.5, 0, 255))
    norm.append(n)
folder = root / KIND
folder.mkdir(parents=True, exist_ok=True)
png = folder / (KIND + '_fields.png')
Image.fromarray(atlas, 'RGB').save(png)
res = 'res://fx/atlases/engines/%s/%s' % (KIND, png.name)
imp = png.with_suffix('.png.import')
if not imp.exists():
    imp.write_text('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[deps]\n\nsource_file="%s"\n\n[params]\n\n'
                   'compress/mode=%d\ncompress/high_quality=%s\ncompress/lossy_quality=0.7\ncompress/hdr_compression=1\n'
                   'compress/normal_map=0\ncompress/channel_pack=0\nmipmaps/generate=true\nmipmaps/limit=-1\nroughness/mode=0\n'
                   'process/fix_alpha_border=false\nprocess/premult_alpha=false\nprocess/normal_map_invert_y=false\n'
                   'process/hdr_as_srgb=false\nprocess/hdr_clamp_exposure=false\nprocess/size_limit=0\ndetect_3d/compress_to=0\n' % (res, 0 if LOOP else 2, 'false' if LOOP else 'true'))
# Seam check: mean absolute change per step, in normalised units, for every step including the wrap 15 -> 0.
steps = [float(np.abs(norm[(i + 1) % 16] - norm[i]).mean()) for i in range(16)]
means = [[round(float(n[..., c].mean()), 5) for c in range(3)] for n in norm]
manifest = {
    KIND: {
        'frames': 16, 'grid': 4, 'tile': tile, 'atlas_size': tile * 4, 'loop': LOOP, 'encoding': 'sqrt (runtime squares)',
        'channels': CHANNELS,
        'scales_linear': [round(s, 5) for s in scales],
        'deflicker_min_max_rgb': [[round(float(deflicker[:, c].min()), 4), round(float(deflicker[:, c].max()), 4)] for c in range(3)],
        'frame_means_rgb': means,
    },
    'source': bake,
}
if LOOP:
    manifest[KIND]['seam_step_wrap_15_to_0'] = round(steps[15], 5)
    manifest[KIND]['seam_step_others_min_max'] = [round(min(steps[:15]), 5), round(max(steps[:15]), 5)]
(folder / 'bake_manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print('wrote', png, 'scales', scales, 'wrap step %.5f vs others %.5f..%.5f' % (steps[15], min(steps[:15]), max(steps[:15])))
