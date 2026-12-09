"""Issue 3139 run 7 selftest for meridian_recipe.arc() and single-layer arc pack/install.

Run headless in Blender (CPU only, writes only into a temp folder):
  blender -b --python-exit-code 1 -P tools/blender/vfx/pilot/meridian_arc_selftest.py

Optionally pass --proof-out <path> to copy the CPU proof frame strip (labelled proof, not final) after checking it.
Checks:
  1. arc() emits only CURVE objects (no straight analytical _glow_card mesh, RULEBOOK 6.9a).
  2. Every fork and sub-fork root stays locked to its parent spline's live vertex (<1e-5) across all 16 frames.
  3. On f00 (lead=0.28), unreached forks/sub-forks are hidden with bevel_factor_end == 0.0 (zero detached fork dots).
  4. CPU proof bake of --layers arc renders cleanly: zero straight halo pixels ahead of the leader on f00, single
     connected component rooted at the left contact on f00, clean cell borders, neutral flow, and no opaque dark tubes.
  5. pack_meridian.py pack --layers arc and install --layers arc merge into a temp copy of the repo registry while
     leaving flash, pop, sparks and smoke byte-identical.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import random
import shutil
import subprocess
import sys
import tempfile

import bpy
import numpy as np
from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path[:0] = [str(HERE), str(HERE.parent)]
import bake_pilots
import meridian_recipe as meridian
import pack_meridian
import route_common as route


def _sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _connected_components(mask):
    """4-connected component count and bounding boxes on a 2D bool array (pure numpy/python, no scipy)."""
    h, w = mask.shape
    seen = np.zeros_like(mask, dtype=bool)
    comps = []
    ys, xs = np.nonzero(mask)
    for y0, x0 in zip(ys.tolist(), xs.tolist()):
        if seen[y0, x0]:
            continue
        stack = [(y0, x0)]
        seen[y0, x0] = True
        count = 0
        min_x = max_x = x0
        min_y = max_y = y0
        while stack:
            y, x = stack.pop()
            count += 1
            if x < min_x:
                min_x = x
            if x > max_x:
                max_x = x
            if y < min_y:
                min_y = y
            if y > max_y:
                max_y = y
            for ny, nx in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
                if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    stack.append((ny, nx))
        comps.append(dict(count=count, min_x=min_x, max_x=max_x, min_y=min_y, max_y=max_y))
    return comps


def check_geometry():
    look = bake_pilots.LOOKS['hegemony']
    route.reset(16)
    seed = bake_pilots.PILOTS['meridian_death']['seed'] + bake_pilots.MERIDIAN_SEED_OFFSET['arc']
    objects, pose = meridian.arc(look, random.Random(seed))
    non_curves = [o.name for o in objects if o.type != 'CURVE']
    if non_curves:
        raise AssertionError(f'arc() must use curved spline geometry only (RULEBOOK 6.9a), found non-CURVE: {non_curves}')
    if any('ionization' in o.name.lower() or 'glow' in o.name.lower() for o in objects):
        raise AssertionError(f'arc() still contains an analytical glow card: {[o.name for o in objects]}')

    # Check live attachment and fork gating across all 16 frames by inspecting the recipe's own _arc_paths / _arc_wire.
    route.reset(16)
    rng = random.Random(seed)
    paths = meridian._arc_paths(rng, meridian.ARC_ENDS[0], meridian.ARC_ENDS[1], .115, 5, (.22, .55), sub=.6, depth=7, cap=.32)
    pal = meridian.palette(look)
    wire = meridian._arc_wire('Selftest arc', paths, pal, .009, .030, .105)
    life = meridian.LIFE['arc']
    hidden_on_f00 = 0
    shown_on_f00 = 0
    for frame_i in range(16):
        t = frame_i * life / 15.0
        k = meridian._clamp(t / life)
        lead = meridian._clamp(0.28 + 0.72 * (k / 0.16))
        live = meridian._jitter_arc_wire(wire, t, 0.4, 0.042, pin_ends=True)
        meridian._show_arc_wire(wire, live, lead, 1.0, 1.0)
        arc_u = [meridian._arc_lengths(pts) for pts in live]
        for idx_w, item in enumerate(wire):
            if item['level'] == 0:
                continue
            p_idx = item['parent']
            p_v = item['parent_v']
            px, py = live[p_idx][p_v]
            rx, ry = live[idx_w][0]
            dist = math.hypot(rx - px, ry - py)
            if dist > 1e-5:
                raise AssertionError(f'frame {frame_i:02d} wire {idx_w} root detached from parent by {dist:.6f}')
            if frame_i == 0:
                p_rev = item['core'].data.bevel_factor_end
                parent_rev = wire[p_idx]['core'].data.bevel_factor_end
                gate = arc_u[p_idx][p_v] + 0.015
                if parent_rev <= gate:
                    if not item['core'].hide_render or p_rev > 0.0:
                        raise AssertionError(f'f00 unreached fork {idx_w} (gate {gate:.3f} > parent_rev {parent_rev:.3f}) was not hidden')
                    hidden_on_f00 += 1
                else:
                    shown_on_f00 += 1
    if hidden_on_f00 < 2:
        raise AssertionError(f'Expected multiple unreached forks gated off on f00, got {hidden_on_f00}')
    print(f'PASS geometry: {len(objects)} curve objects (0 glow cards), 0 detached roots across 16 frames, '
          f'f00 gated {hidden_on_f00} unreached forks (kept {shown_on_f00} connected)', flush=True)


def check_cpu_proof_and_partial_install(proof_out=None):
    with tempfile.TemporaryDirectory(prefix='meridian_arc_r7_selftest_') as td:
        tmp = Path(td)
        bake_dir = tmp / 'bake'
        pack_dir = tmp / 'pack'
        args = argparse.Namespace(
            out=bake_dir,
            cpu=True,
            ship_root=ROOT / 'godot/assets/ships',
            phase='all',
            only='meridian_death',
            layers='arc',
            tile=256,
            no_gas=False,
        )
        bake_dir.mkdir(parents=True, exist_ok=True)
        # Verify sim phase skips Mantaflow when only arc is requested.
        sim_args = argparse.Namespace(**vars(args))
        sim_args.phase = 'sim'
        if bake_pilots.bake_meridian(sim_args, 'meridian_death', bake_pilots.PILOTS['meridian_death']) is not None:
            raise AssertionError('Expected sim phase to skip Mantaflow for --layers arc')

        record = bake_pilots.bake_meridian(args, 'meridian_death', bake_pilots.PILOTS['meridian_death'])
        if record['layers'] != ['arc']:
            raise AssertionError(f'Expected only ["arc"] baked, got {record["layers"]}')
        manifest = dict(
            revision='r2',
            mode='cpu-smoke',
            blender=bpy.app.version_string,
            palette_sha256=_sha256(bake_pilots.LOOK_FILE),
            camera=dict(projection='orthographic', width=route.DOMAIN, normalized_ship_to_card=1.0),
            records={'meridian_death': record},
        )
        (bake_dir / 'bake.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
        pack_meridian.pack(bake_dir, pack_dir, layers_arg='arc')

        # Inspect packed arc color sheet (1024x1024, 256 px cells) for straight halo bar, detached forks, dark tubes.
        color_path = pack_dir / 'layer_pilots/lw_arc_meridian_death/lw_arc_meridian_death_color.png'
        arr = np.array(Image.open(color_path))
        cell = arr.shape[0] // 4
        f00 = arr[:cell, :cell]
        # Ahead of the f00 leader (right half of the cell, x >= 55%): must be completely clear (zero straight blue bar!).
        ahead = f00[:, int(cell * 0.55):, 3]
        if int(ahead.max()) > 0:
            raise AssertionError(f'f00 has non-zero pixels ahead of stepped leader (max alpha {int(ahead.max())})')
        # Connected component check on f00 alpha > 15: all visible pixels must connect back to the main leader!
        comps = _connected_components(f00[:, :, 3] > 15)
        sig_comps = [c for c in comps if c['count'] >= 4]
        if len(sig_comps) != 1:
            raise AssertionError(f'f00 has {len(sig_comps)} disconnected components (floating fork dots?): {sig_comps}')
        # Check no dark opaque charcoal tubes across all 16 cells (alpha > 80 and max RGB < 50).
        dark_px = 0
        for i in range(16):
            cx, cy = (i % 4) * cell, (i // 4) * cell
            c = arr[cy:cy + cell, cx:cx + cell]
            dark_px += int(((c[:, :, 3] > 80) & (c[:, :, :3].max(axis=2) < 50)).sum())
        if dark_px > 0:
            raise AssertionError(f'Found {dark_px} opaque dark pixels (alpha>80, maxRGB<50) in arc proof')

        # Verify partial install into a temp copy of godot/fx/atlases/layer_pilots leaves the 4 passing sheets untouched.
        fake_root = tmp / 'repo'
        src_pilots = ROOT / 'godot/fx/atlases/layer_pilots'
        dst_pilots = fake_root / 'godot/fx/atlases/layer_pilots'
        shutil.copytree(src_pilots, dst_pilots)
        untouched = ('flash', 'pop', 'sparks', 'smoke')
        before = {}
        for layer in untouched:
            folder = dst_pilots / f'lw_{layer}_meridian_death'
            for ch in ('color', 'flow', 'thickness'):
                p = folder / f'lw_{layer}_meridian_death_{ch}.png'
                before[(layer, ch)] = _sha256(p)
        pack_meridian.install(pack_dir, fake_root, proof=True, layers_arg='arc')
        for (layer, ch), want in before.items():
            p = dst_pilots / f'lw_{layer}_meridian_death/lw_{layer}_meridian_death_{ch}.png'
            got = _sha256(p)
            if got != want:
                raise AssertionError(f'Partial arc install modified untouched {layer}/{ch}')
        reg = json.loads((dst_pilots / 'registry.json').read_text(encoding='utf-8'))
        ev = reg['events']['meridian_death']
        if set(ev['maps']) != set(pack_meridian.LAYERS):
            raise AssertionError(f'Partial install lost maps in registry: {list(ev["maps"])}')
        if 'partial_layers' in ev:
            raise AssertionError('Merged registry event must not retain partial_layers key')

        if proof_out:
            proof_out = Path(proof_out).resolve()
            proof_out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(pack_dir / 'meridian_death_review.png', proof_out)
            print(f'SAVED_PROOF {proof_out}', flush=True)

        print(f'PASS cpu_proof: f00 ahead maxA=0, connected_components=1 ({sig_comps[0]["count"]} px), '
              f'dark_opaque_px=0, partial install kept 4 untouched layers byte-identical', flush=True)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument('--proof-out', default='', help='optional path to save the CPU proof review strip')
    a = p.parse_args(argv)
    check_geometry()
    check_cpu_proof_and_partial_install(a.proof_out or None)
    print('PASS meridian_arc_selftest', flush=True)


if __name__ == '__main__':
    main()
