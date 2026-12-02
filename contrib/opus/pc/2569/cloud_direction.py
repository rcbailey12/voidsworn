"""Run on a cloud Blender CPU worker, never inside a code-only PC lane."""

import argparse
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from review import CLOUD, PILOTS, ROOT, SIDES, close_size, cloud_sheets  # noqa: E402
from picture_provenance import open_picture, stamp_file  # noqa: E402


def measure_diffs(frames, pilots):
    """Measure non-background ship silhouette RGB diffs (0..255) for today vs A, today vs B, and A vs B."""
    import numpy as np
    summary = {}
    for code in pilots:
        rows = {}
        for view in ('170', '26', 'hero'):
            imgs = {s: np.asarray(open_picture(frames / code / s / f'{view}.png').convert('RGB'), dtype=np.float32)
                    for s in SIDES}
            # Corner median approximates the uniform Cycles sky backdrop; ship pixels differ from it.
            bg = imgs['today'][0, 0]
            mask = np.zeros(imgs['today'].shape[:2], dtype=bool)
            for arr in imgs.values():
                mask |= np.abs(arr - bg).max(axis=2) > 6.0
            if not mask.any():
                mask[:] = True
            view_stats = {}
            for label, s1, s2 in (('a_vs_today', 'contrast_a', 'today'),
                                  ('b_vs_today', 'contrast_b', 'today'),
                                  ('b_vs_a', 'contrast_b', 'contrast_a')):
                d = np.abs(imgs[s1][mask] - imgs[s2][mask])
                view_stats[label] = dict(
                    mean_abs=round(float(d.mean()), 2),
                    p90=round(float(np.percentile(d, 90)), 1),
                    max=round(float(d.max()), 1),
                    ship_px=int(mask.sum()),
                )
            rows[view] = view_stats
        summary[code] = rows
        c26 = rows['26']
        c170 = rows['170']
        print(
            f'{code} diffs (ship px c170={c170["a_vs_today"]["ship_px"]}, c26={c26["a_vs_today"]["ship_px"]}): '
            f'c170 mean A/B/BA={c170["a_vs_today"]["mean_abs"]}/{c170["b_vs_today"]["mean_abs"]}/{c170["b_vs_a"]["mean_abs"]} '
            f'(p90 {c170["a_vs_today"]["p90"]}/{c170["b_vs_today"]["p90"]}/{c170["b_vs_a"]["p90"]}); '
            f'c26 mean A/B/BA={c26["a_vs_today"]["mean_abs"]}/{c26["b_vs_today"]["mean_abs"]}/{c26["b_vs_a"]["mean_abs"]} '
            f'(p90 {c26["a_vs_today"]["p90"]}/{c26["b_vs_today"]["p90"]}/{c26["b_vs_a"]["p90"]})',
            flush=True,
        )
    return summary


def child(work, frames, config):
    import bpy
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Vector
    import runpy

    def cpu(scene):
        scene.cycles.device = 'CPU'
        return 'CPU'

    r209 = ROOT / 'tools' / 'blender' / 'r209'
    sys.path.insert(0, str(r209))
    import cycles_devices
    cycles_devices.configure_cycles_device = cpu
    sys.argv = [str(r209 / 'bake_sheet.py'), '--', str(work), 'none', 'none', config['cell'], '1024', '8']
    runpy.run_path(sys.argv[0], run_name='__main__')
    result = json.loads((work / (config['cell'] + '.json')).read_text())
    want = os.environ.get('R209_PAINT_VARIANT', '')
    if (result['paint'].get('paint_variant', '') != want or result['paint']['device'] != 'CPU'
            or (result['res'], result['parts_res']) != (1024, 1024)):
        raise RuntimeError('Bake report does not match the requested proof')
    if os.environ.get('R209_CHECK_DETAIL') == '1':
        import detail_check
        rc = detail_check.main(str(work), config['cell'], os.environ['R209_SHIP'])
        if rc != 0:
            raise RuntimeError(f'{config["cell"]} {want or "today"} failed detail_check')

    sc = bpy.context.scene
    sun_code = (ROOT / 'godot' / 'render' / 'look.gd').read_text(encoding='utf-8')
    cam_code = (ROOT / 'godot' / 'render' / 'camera_rig.gd').read_text(encoding='utf-8')
    bench_code = (ROOT / 'godot' / 'bench' / 'look_bench.gd').read_text(encoding='utf-8')
    fov = float(re.search(r'^\s*fov = ([\d.]+)', cam_code, re.M)[1])
    beta = float(re.search(r'^\s*cam.b = ([\d.]+)', bench_code, re.M)[1])
    key = float(re.search(r'const KEY_ENERGY := ([\d.]+)', sun_code)[1])
    ambient = float(re.search(r'"ambient": ([\d.]+)', sun_code)[1]) * key
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = 24
    sc.cycles.use_denoising = True
    sc.render.image_settings.file_format = 'PNG'
    sc.render.resolution_percentage = 100
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.exposure = 0

    world = bpy.data.worlds.new('Battle light approximation')
    world.use_nodes = True
    sc.world = world
    nodes, links = world.node_tree.nodes, world.node_tree.links
    background = nodes.get('Background')
    background.inputs['Color'].default_value = (.86, .90, 1.0, 1.0)
    background.inputs['Strength'].default_value = ambient
    sky = nodes.new('ShaderNodeBackground')
    sky.inputs['Color'].default_value = (.007, .011, .018, 1.0)
    mix = nodes.new('ShaderNodeMixShader')
    links.new(nodes.new('ShaderNodeLightPath').outputs['Is Camera Ray'], mix.inputs[0])
    links.new(background.outputs[0], mix.inputs[1])
    links.new(sky.outputs[0], mix.inputs[2])
    links.new(mix.outputs[0], nodes.get('World Output').inputs['Surface'])
    for name, energy in (('KEY', key), ('FILL', key * .25)):
        x, y, z = map(float, re.search(rf'{name}_DIR := Vector3\(([^)]+)\)', sun_code)[1].split(','))
        rgb = tuple(map(float, re.search(rf'{name}_COL := Color\(([^)]+)\)', sun_code)[1].split(',')))
        lamp = bpy.data.lights.new(name, 'SUN')
        lamp.energy, lamp.color = energy, rgb
        obj = bpy.data.objects.new(name, lamp)
        sc.collection.objects.link(obj)
        obj.rotation_euler = Vector((x, -z, y)).to_track_quat('-Z', 'Y').to_euler()

    # The stage 5 ship has unit length, +X bow and +Z up. Match the bench's level-zero facing.
    corners = [o.matrix_world @ Vector(p) for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior'
               for p in o.bound_box]
    bounds = [(min(p[i] for p in corners), max(p[i] for p in corners)) for i in range(3)]
    center = Vector(tuple((lo + hi) / 2 for lo, hi in bounds))
    world_per_unit = sc['r209_length_world'] / (bounds[0][1] - bounds[0][0])
    camera = bpy.data.cameras.new('Review camera')
    camera.sensor_fit = 'VERTICAL'
    camera.angle_y = math.radians(fov)
    camera.clip_start = .01
    camera.clip_end = 100
    obj = bpy.data.objects.new('Review camera', camera)
    sc.collection.objects.link(obj)
    sc.camera = obj
    frames.mkdir(parents=True, exist_ok=True)
    for view in ('170', '26', 'hero'):
        if view == 'hero':
            offset = Vector((.66, -1.18, .59))
            width, height = 1024, 640
        else:
            offset = Vector((0, -math.sin(beta), math.cos(beta))) * (int(view) / world_per_unit)
            width, height = 1920, 1080
        obj.location = center + offset
        obj.rotation_euler = (-offset).to_track_quat('-Z', 'Y').to_euler()
        sc.render.resolution_x, sc.render.resolution_y = width, height
        sc.render.use_border = True
        sc.render.use_crop_to_border = True
        if view == 'hero':
            bpy.context.view_layer.update()
            footprint = [world_to_camera_view(sc, obj, point) for point in corners]
            sc.render.border_min_x = max(0, min(p.x for p in footprint) - .035)
            sc.render.border_max_x = min(1, max(p.x for p in footprint) + .035)
            sc.render.border_min_y = max(0, min(p.y for p in footprint) - .045)
            sc.render.border_max_y = min(1, max(p.y for p in footprint) + .045)
        else:
            # A centre crop of the 1920x1080 bench equivalent, not a reframe or a scale.
            cell_x, cell_y = (400, 240) if view == '170' else close_size(sc['r209_length_world'], fov)
            sc.render.border_min_x, sc.render.border_max_x = (width - cell_x) / (2 * width), (width + cell_x) / (2 * width)
            sc.render.border_min_y, sc.render.border_max_y = (height - cell_y) / (2 * height), (height + cell_y) / (2 * height)
        path = frames / f'{view}.png'
        sc.render.filepath = str(path)
        bpy.ops.render.render(write_still=True)
        stamp_file(path, CLOUD, repo=ROOT, new_render=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('blender', help='Blender 4.5 executable with SciPy and Pillow available')
    parser.add_argument('out', type=Path)
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('--pilot', action='append', choices=PILOTS, help='render only this pilot (repeat for more)')
    parser.add_argument('--metrics', type=Path, help='optional path to write measured pixel deltas JSON')
    parser.add_argument('--check-detail', action='store_true', help='run detail_check on every baked variant')
    args = parser.parse_args()
    pilots = tuple(dict.fromkeys(args.pilot or PILOTS))
    with tempfile.TemporaryDirectory(prefix='r509-cloud-') as temporary:
        temp = Path(temporary)
        summary = {}
        for code in pilots:
            recipe = PILOTS[code]
            env = dict(os.environ, R209_SHIP=str(ROOT / 'tools' / 'recipe' / 'ships' / f'{recipe}.json'),
                       R209_PARTS_RES='1024', PYTHONDONTWRITEBYTECODE='1')
            if args.check_detail:
                env['R209_CHECK_DETAIL'] = '1'
            env.pop('GW_MIX', None)
            env.pop('R209_TUNE_JSON', None)
            for side in SIDES:
                env['R209_PAINT_VARIANT'] = '' if side == 'today' else side
                path = temp / code / side
                with tempfile.TemporaryDirectory(prefix='r509-bake-', dir=temp) as work:
                    log = Path(work) / 'cycles.log'
                    with log.open('wb') as handle:
                        proc = subprocess.run([args.blender, '-b', '-t', str(args.threads), '--python-exit-code', '1',
                                               '-P', __file__, '--', '--child', work, str(path)],
                                              cwd=ROOT, env=env, stdout=handle, stderr=subprocess.STDOUT)
                    output = log.read_text(encoding='utf-8', errors='replace')
                    guards = r'out of SVM stack space|failed to compile|shader compil(?:ation|e) (?:failed|error)|error compiling'
                    if proc.returncode or re.search(guards, output, re.I):
                        raise RuntimeError(f'{code} {side} render failed\n' + '\n'.join(output.splitlines()[-40:]))
                print(f'{code} {side}: 1024 Cycles CPU proof rendered', flush=True)
            summary.update(measure_diffs(temp, (code,)))
            cloud_sheets(temp, args.out, (code,))
        if args.metrics:
            args.metrics.parent.mkdir(parents=True, exist_ok=True)
            args.metrics.write_text(json.dumps(summary, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    if '--child' in sys.argv:
        folder, frames = map(Path, sys.argv[-2:])
        child(folder, frames, json.loads(Path(os.environ['R209_SHIP']).read_text()))
    else:
        main()
