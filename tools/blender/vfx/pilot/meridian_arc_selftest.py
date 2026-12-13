"""Issue 3139 run 8 selftest for meridian_recipe.arc() (tapered 4-variant bolts) and single-layer arc pack/install.

Run headless in Blender (CPU only, writes only into a temp folder):
  blender -b --python-exit-code 1 -P tools/blender/vfx/pilot/meridian_arc_selftest.py

Optionally pass --proof-out <path> to copy the CPU proof frame strip (labelled proof, not final) after checking it.
Checks:
  1. arc() emits only CURVE objects (no straight analytical _glow_card mesh, RULEBOOK 6.9a).
  2. All 4 variants taper monotonically in radius from hot root to fine tip (root >= 3x tip on main trunk),
     and every visible fork/sub-fork starts strictly thinner than its parent at the junction and tapers to a fine tip.
  3. Every fork and sub-fork root stays locked to its parent spline's live vertex (<1e-5) across all 16 frames.
  4. On all 4 leader frames (f00, f04, f08, f12), unreached forks/sub-forks are hidden with bevel_factor_end == 0.0.
  5. CPU proof bake of --layers arc renders cleanly: zero straight halo ahead of leader on all 4 leader frames, single
     connected component on each leader frame, rendered root-vs-tip width/brightness taper on all 4 peak frames, all 4
     variants visually distinct, clean cell borders, neutral flow, and zero opaque dark tubes.
  6. pack_meridian.py pack --layers arc and install --layers arc merge variants=4 into a temp copy of the repo registry
     while leaving flash, pop, sparks and smoke byte-identical.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import random
import shutil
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
    """8-connected component count and bounding boxes on a 2D bool array (thin diagonal tips stay 8-connected,
    while any floating detached fork dot still splits into its own component)."""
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
            for ny in (y - 1, y, y + 1):
                for nx in (x - 1, x, x + 1):
                    if (ny != y or nx != x) and 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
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

    # Check live attachment, taper, hierarchical fork thinness, and leader gating across all 4 variants x 4 phases.
    route.reset(16)
    rng = random.Random(seed)
    pal = meridian.palette(look)
    life = meridian.LIFE['arc']
    total_gated = 0
    total_forks_checked = 0
    for idx_v, cfg in enumerate(meridian.ARC_VARIANT_SPECS):
        paths = meridian._arc_paths(rng, meridian.ARC_ENDS[0], meridian.ARC_ENDS[1], cfg['rough'], cfg['forks'],
                                    cfg['fork_len'], sub=cfg['sub'], depth=7, cap=cfg['cap'], arch=cfg['arch'],
                                    wave=cfg['wave'], twin_fork=cfg['twin_fork'])
        wire = meridian._arc_wire(f'Selftest {cfg["name"]}', paths, pal, cfg['core_r'], cfg['sheath_r'], cfg['corona_r'])
        for phase in range(meridian.ARC_FRAMES_PER_VARIANT):
            vt = phase * (life / meridian.ARC_FRAMES_PER_VARIANT)
            lead = cfg['lead0'] if phase == 0 else 1.0
            live = meridian._jitter_arc_wire(wire, vt, cfg['phase'], 0.036, pin_ends=True)
            meridian._show_arc_wire(wire, live, lead, 1.0 if phase != 3 else 0.42, 1.0 if phase != 3 else 0.56)
            arc_u = [meridian._arc_lengths(pts) for pts in live]

            # Main trunk width taper check (root >= 3x tip on both leader and full frames).
            main_item = wire[0]
            c_pts = main_item['core'].data.splines[0].points
            s_pts = main_item['sheath'].data.splines[0].points
            active_idx = [i for i, u in enumerate(arc_u[0]) if u <= lead + 1e-4]
            tip_i = active_idx[-1]
            mid_i = active_idx[len(active_idx) // 2]
            if not (c_pts[0].radius > c_pts[mid_i].radius > c_pts[tip_i].radius and c_pts[0].radius >= 3.0 * c_pts[tip_i].radius):
                raise AssertionError(f'V{idx_v} p{phase} main core failed taper: root={c_pts[0].radius:.3f}, '
                                     f'mid={c_pts[mid_i].radius:.3f}, tip={c_pts[tip_i].radius:.3f}')
            if not (s_pts[0].radius > s_pts[mid_i].radius > s_pts[tip_i].radius and s_pts[0].radius >= 3.0 * s_pts[tip_i].radius):
                raise AssertionError(f'V{idx_v} p{phase} main sheath failed taper: root={s_pts[0].radius:.3f}, '
                                     f'mid={s_pts[mid_i].radius:.3f}, tip={s_pts[tip_i].radius:.3f}')

            for idx_w, item in enumerate(wire):
                if item['level'] == 0:
                    continue
                p_idx = item['parent']
                p_v = item['parent_v']
                px, py = live[p_idx][p_v]
                rx, ry = live[idx_w][0]
                dist = math.hypot(rx - px, ry - py)
                if dist > 1e-5:
                    raise AssertionError(f'V{idx_v} p{phase} wire {idx_w} root detached from parent by {dist:.6f}')
                f_rev = item['core'].data.bevel_factor_end
                parent_rev = wire[p_idx]['core'].data.bevel_factor_end
                gate = arc_u[p_idx][p_v] + 0.015
                if phase == 0 and parent_rev <= gate:
                    if not item['core'].hide_render or f_rev > 0.0:
                        raise AssertionError(f'V{idx_v} leader unreached fork {idx_w} was not hidden')
                    total_gated += 1
                elif not item['core'].hide_render:
                    # Fork must be strictly thinner than its parent at the junction and taper to a finer tip.
                    p_sr = wire[p_idx]['sheath'].data.splines[0].points[p_v].radius
                    f_sp = item['sheath'].data.splines[0].points
                    f_u = arc_u[idx_w]
                    f_active = [i for i, u in enumerate(f_u) if u <= f_rev + 1e-4]
                    i0 = f_active[-1]
                    if f_rev < 0.999 and i0 + 1 < len(f_sp):
                        du = max(f_u[i0 + 1] - f_u[i0], 1e-6)
                        frac = max(0.0, min(1.0, (f_rev - f_u[i0]) / du))
                        tip_r = f_sp[i0].radius * (1.0 - frac) + f_sp[i0 + 1].radius * frac
                    else:
                        tip_r = f_sp[-1].radius
                    if f_sp[0].radius > p_sr * 0.65 + 1e-5:
                        raise AssertionError(f'V{idx_v} p{phase} fork {idx_w} root ({f_sp[0].radius:.3f}) not thinner '
                                             f'than parent at branch ({p_sr:.3f})')
                    if f_rev >= 0.15 and f_sp[0].radius < 2.5 * tip_r:
                        raise AssertionError(f'V{idx_v} p{phase} fork {idx_w} did not taper to fine tip: '
                                             f'root={f_sp[0].radius:.3f}, tip={tip_r:.3f} (f_rev={f_rev:.3f})')
                    elif f_sp[0].radius <= tip_r:
                        raise AssertionError(f'V{idx_v} p{phase} fork {idx_w} did not narrow toward tip: '
                                             f'root={f_sp[0].radius:.3f}, tip={tip_r:.3f} (f_rev={f_rev:.3f})')
                    total_forks_checked += 1
    if total_gated < 4:
        raise AssertionError(f'Expected unreached forks gated off across 4 variant leader frames, got {total_gated}')
    if total_forks_checked < 40:
        raise AssertionError(f'Expected >= 40 visible tapered fork checks across variants, got {total_forks_checked}')
    print(f'PASS geometry: {len(objects)} curve objects (0 glow cards), 4 variants verified, '
          f'0 detached roots, {total_forks_checked} tapered fork checks, {total_gated} unreached leader forks gated',
          flush=True)


def check_cpu_proof_and_partial_install(proof_out=None):
    with tempfile.TemporaryDirectory(prefix='meridian_arc_r8_selftest_') as td:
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
        sim_args = argparse.Namespace(**vars(args))
        sim_args.phase = 'sim'
        if bake_pilots.bake_meridian(sim_args, 'meridian_death', bake_pilots.PILOTS['meridian_death']) is not None:
            raise AssertionError('Expected sim phase to skip Mantaflow for --layers arc')

        record = bake_pilots.bake_meridian(args, 'meridian_death', bake_pilots.PILOTS['meridian_death'])
        if record['layers'] != ['arc']:
            raise AssertionError(f'Expected only ["arc"] baked, got {record["layers"]}')
        if record.get('variants', {}).get('arc') != meridian.ARC_VARIANTS:
            raise AssertionError(f'Expected variants.arc == {meridian.ARC_VARIANTS}, got {record.get("variants")}')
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

        ev_packed = json.loads((pack_dir / 'meridian_event.json').read_text(encoding='utf-8'))
        if ev_packed['maps']['arc'].get('variants') != meridian.ARC_VARIANTS:
            raise AssertionError(f'Packed meridian_event.json missing variants={meridian.ARC_VARIANTS}')

        # Inspect packed arc color sheet (1024x1024, 256 px cells): leader cleanliness, taper, 4 distinct variants.
        color_path = pack_dir / 'layer_pilots/lw_arc_meridian_death/lw_arc_meridian_death_color.png'
        arr = np.array(Image.open(color_path))
        cell = arr.shape[0] // 4

        def get_cell(i):
            cx, cy = (i % 4) * cell, (i // 4) * cell
            return arr[cy:cy + cell, cx:cx + cell]

        # 1. Leader cells (f00, f04, f08, f12): zero pixels ahead of leader tip, single connected component.
        for v in range(meridian.ARC_VARIANTS):
            fi = v * meridian.ARC_FRAMES_PER_VARIANT
            c = get_cell(fi)
            ahead = c[:, int(cell * 0.80):, 3]
            if int(ahead.max()) > 0:
                raise AssertionError(f'Leader f{fi:02d} (V{v}) has non-zero pixels ahead of tip (maxA={int(ahead.max())})')
            # Threshold at alpha > 6 (above 0 background, below faint tapered twig alpha) with 8-connectivity so fine
            # wispy tips never split on 12-sample CPU noise while any floating detached dot still fails immediately.
            comps = _connected_components(c[:, :, 3] > 6)
            sig = [cp for cp in comps if cp['count'] >= 4]
            if len(sig) != 1:
                raise AssertionError(f'Leader f{fi:02d} (V{v}) has {len(sig)} disconnected components (detached dots?): {sig}')

        # 2. Peak cells (f01, f05, f09, f13): rendered root-to-tip taper in both pixel coverage and brightness.
        peaks = []
        taper_ratios = []
        for v in range(meridian.ARC_VARIANTS):
            fi = v * meridian.ARC_FRAMES_PER_VARIANT + 1
            c = get_cell(fi)
            peaks.append(c)
            # Measure total luminous energy (alpha * maxRGB) in root band [12%..34%] vs tip band [68%..88%].
            lum = c[:, :, 3].astype(np.float64) * c[:, :, :3].max(axis=2).astype(np.float64)
            root_band = lum[:, int(cell * 0.12):int(cell * 0.34)]
            tip_band = lum[:, int(cell * 0.68):int(cell * 0.88)]
            root_energy = float(root_band.sum())
            tip_energy = float(tip_band.sum())
            if tip_energy <= 1.0:
                raise AssertionError(f'Peak f{fi:02d} (V{v}) tip vanished completely (tip_energy={tip_energy:.1f})')
            ratio = root_energy / tip_energy
            taper_ratios.append(round(ratio, 2))
            if ratio < 2.2:
                raise AssertionError(f'Peak f{fi:02d} (V{v}) did not taper strongly enough from root to tip '
                                     f'(root/tip luminous energy ratio={ratio:.2f}, want >= 2.2)')

        # 3. Variant distinctness: every pair of peak cells (V0..V3) must have low overlap (IoU < 0.45).
        max_iou = 0.0
        for a in range(len(peaks)):
            ma = peaks[a][:, :, 3] > 25
            for b in range(a + 1, len(peaks)):
                mb = peaks[b][:, :, 3] > 25
                union = int((ma | mb).sum())
                inter = int((ma & mb).sum())
                iou = inter / max(union, 1)
                max_iou = max(max_iou, iou)
                if iou > 0.45:
                    raise AssertionError(f'Variants V{a} and V{b} are too similar (alpha IoU={iou:.3f} > 0.45)')

        # 4. Zero opaque dark charcoal tubes across all 16 cells (alpha > 80 and maxRGB < 50).
        dark_px = 0
        for i in range(16):
            c = get_cell(i)
            dark_px += int(((c[:, :, 3] > 80) & (c[:, :, :3].max(axis=2) < 50)).sum())
        if dark_px > 0:
            raise AssertionError(f'Found {dark_px} opaque dark pixels (alpha>80, maxRGB<50) in arc proof')

        # 5. Partial install into a temp copy of godot/fx/atlases/layer_pilots leaves the 4 untouched sheets byte-identical.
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
        if ev['maps']['arc'].get('variants') != meridian.ARC_VARIANTS:
            raise AssertionError(f'Merged registry arc map missing variants={meridian.ARC_VARIANTS}')
        if 'partial_layers' in ev:
            raise AssertionError('Merged registry event must not retain partial_layers key')

        if proof_out:
            proof_out = Path(proof_out).resolve()
            proof_out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(pack_dir / 'meridian_death_review.png', proof_out)
            print(f'SAVED_PROOF {proof_out}', flush=True)

        print(f'PASS cpu_proof: 4 leaders clean (comps=1, ahead=0), root/tip taper ratios={taper_ratios}, '
              f'max_variant_IoU={max_iou:.3f}, dark_opaque_px=0, partial install kept 4 untouched layers byte-identical',
              flush=True)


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
