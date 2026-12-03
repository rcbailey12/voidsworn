"""Bake at 1024 and render the contrast direction sheets using Cycles CPU only."""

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
from review import CLOUD, PILOTS, ROOT, SIDES, SUNS, close_size, cloud_sheets  # noqa: E402
from picture_provenance import open_picture, revision, stamp_file  # noqa: E402


LIMITS = dict(bow_over_mid=25, armour_over_recess=30, mean_shift=10)
LUMA = (.2126, .7152, .0722)


def value_blocks(control, option, opaque, regions):
    """Measure display luma using the same, colour-independent regions for both paints."""
    import numpy as np
    paint, ao, key_facing = regions[..., :3].transpose(2, 0, 1)
    station = ship_station(opaque)
    masks = dict(
        ship=opaque,
        stern=opaque & (station < 1 / 3),
        mid=opaque & (station >= 1 / 3) & (station < 2 / 3),
        bow=opaque & (station >= 2 / 3),
        armour=opaque & (paint >= 250) & (ao >= 230) & (key_facing >= 166),
        # A sheltered chamfer can still face the key. Count the shadow side of
        # those pockets, not their illuminated shoulders.
        recess=opaque & (paint >= 250) & (ao <= 166) & (key_facing <= 140),
    )
    values = {}
    for side, rgb in [('control', control), ('contrast_a', option)]:
        luma = rgb[..., :3] @ np.array(LUMA, dtype=np.float32)
        values[side] = {}
        for block, mask in masks.items():
            if mask.sum() < 8:
                raise ValueError(f'Camera 170: fewer than eight {block} pixels')
            values[side][block] = float(luma[mask].mean())
    a, c = values['contrast_a'], values['control']
    values['bow_over_mid'] = a['bow'] - a['mid']
    values['armour_over_recess'] = a['armour'] - a['recess']
    values['mean_shift'] = a['ship'] - c['ship']
    values['pixels'] = {block: int(mask.sum()) for block, mask in masks.items()}
    return values


def ship_station(opaque):
    import numpy as np
    _, x = np.nonzero(opaque)
    return (np.arange(opaque.shape[1]) - x.min()) / max(1, x.max() - x.min())


def measure_diffs(frames, pilots):
    """Measure the same frames that go on the sheets, never a baked colour atlas."""
    import numpy as np
    from PIL import Image

    summary = {}
    for code in pilots:
        rows, key_frames = {}, {}
        for sun in SUNS:
            rows[sun] = {}
            for view in ('170', '26'):
                imgs = {side: np.asarray(open_picture(frames / code / side / sun / f'{view}.png').convert('RGBA'),
                                         dtype=np.float32) for side in SIDES}
                control, option = imgs['control'], imgs['contrast_a']
                opaque = (control[..., 3] >= 250) & (option[..., 3] >= 250)
                if not opaque.any():
                    raise ValueError(f'{code} {sun} camera {view}: no shared opaque ship pixels')
                d = np.abs(option[opaque, :3] - control[opaque, :3])
                row = rows[sun][view] = dict(mean_abs=round(float(d.mean()), 2), ship_px=int(opaque.sum()))
                if view == '26':
                    bow = opaque & (ship_station(opaque) >= 2 / 3)
                    row['bow_near_white'] = int((option[bow, :3].min(axis=1) >= 250).sum())
                    row['bow_peak_luma'] = round(float((option[bow, :3] @ LUMA).max()), 2)
                    continue

                with Image.open(frames / code / 'control' / sun / 'regions.png') as im:
                    regions = np.asarray(im)
                    blocks = value_blocks(control, option, opaque, regions)
                row['value_blocks'] = blocks
                key_frames[sun] = option, opaque, regions[..., 2]
                row['pass'] = (
                    (sun != 'bench' or blocks['bow_over_mid'] >= LIMITS['bow_over_mid'])
                    and blocks['armour_over_recess'] >= LIMITS['armour_over_recess']
                    and abs(blocks['mean_shift']) <= LIMITS['mean_shift']
                )
                print(f'{code} {sun}: bow/mid/stern/armour/recess='
                      + '/'.join(f'{blocks["contrast_a"][name]:.2f}'
                                 for name in ('bow', 'mid', 'stern', 'armour', 'recess'))
                      + f', bow-mid={blocks["bow_over_mid"]:+.2f}, armour-recess={blocks["armour_over_recess"]:+.2f}, '
                      f'A-Control shift={blocks["mean_shift"]:+.2f}, RGB delta={row["mean_abs"]:.2f}, '
                      + ('PASS' if row['pass'] else 'FAIL'), flush=True)

        a, a_mask, a_incidence = key_frames['bench']
        b, b_mask, b_incidence = key_frames['moved']
        shared = a_mask & b_mask
        change = (b[shared, :3] - a[shared, :3]) @ LUMA
        incidence = b_incidence[shared].astype(float) - a_incidence[shared]
        gains, losses = change[incidence >= 40], change[incidence <= -40]
        response = dict(
            mean_abs=round(float(np.abs(change).mean()), 2),
            toward_key=round(float(gains.mean()), 2) if gains.size else None,
            away_from_key=round(float(losses.mean()), 2) if losses.size else None,
            gained_pixels=int(gains.size), lost_pixels=int(losses.size),
        )
        response['pass'] = bool(min(gains.size, losses.size) >= 8 and gains.mean() > 0 and losses.mean() < 0)
        rows['response'] = response
        summary[code] = rows
        print(f'{code} key move: {response}, camera 26 bow peak / near white: '
              + ', '.join(f'{sun} {rows[sun]["26"]["bow_peak_luma"]}/{rows[sun]["26"]["bow_near_white"]}'
                          for sun in SUNS), flush=True)
    return summary


def child(work, frames, config):
    import bpy
    import runpy

    def cpu(scene):
        scene.cycles.device = 'CPU'
        return 'CPU'

    r209 = ROOT / 'tools' / 'blender' / 'r209'
    sys.path.insert(0, str(r209))
    import cycles_devices
    cycles_devices.configure_cycles_device = cpu
    if 'paint_stack' in sys.modules:
        # The stack imports this function by name, so an in-process caller may
        # already have the original device selector cached.
        sys.modules['paint_stack'].configure_cycles_device = cpu
    sys.argv = [str(r209 / 'bake_sheet.py'), '--', str(work), 'none', 'none', config['cell'], '1024', '8']
    runpy.run_path(sys.argv[0], run_name='__main__')
    result = json.loads((work / (config['cell'] + '.json')).read_text())
    want = os.environ['R209_PAINT_VARIANT']
    if (result['paint'].get('paint_variant', '') != want or result['paint']['device'] != 'CPU'
            or (result['res'], result['parts_res']) != (1024, 1024)):
        raise RuntimeError(f'Bake report mismatch: paint={result["paint"].get("paint_variant")!r}, '
                           f'device={result["paint"]["device"]}, size={result["res"]}/{result["parts_res"]}; '
                           f'expected {want!r}, CPU, 1024/1024')
    if os.environ.get('R209_CHECK_DETAIL') == '1':
        import detail_check
        rc = detail_check.main(str(work), config['cell'], os.environ['R209_SHIP'])
        if rc != 0:
            raise RuntimeError(f'{config["cell"]} {want or "control"} failed detail_check')
    render_views(frames, config['cell'], want)


def render_views(frames, cell, side):
    import bpy
    from bpy_extras.object_utils import world_to_camera_view
    from mathutils import Vector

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
    # The fleet bench has a key, a fill and ambient/sky lighting. It does not
    # bounce freshly lit armour into its own recesses as a Cycles path would.
    sc.cycles.diffuse_bounces = 0
    sc.cycles.glossy_bounces = 1
    sc.render.image_settings.file_format = 'PNG'
    sc.render.image_settings.color_mode = 'RGBA'
    sc.render.film_transparent = True
    sc.render.resolution_percentage = 100
    sc.view_settings.view_transform = 'AgX'
    sc.view_settings.exposure = 0

    world = bpy.data.worlds.new('Battle light approximation')
    world.use_nodes = True
    sc.world = world
    background = world.node_tree.nodes.get('Background')
    background.inputs['Color'].default_value = (.86, .90, 1.0, 1.0)
    background.inputs['Strength'].default_value = ambient
    for name, energy in (('KEY', key), ('FILL', key * .25)):
        x, y, z = map(float, re.search(rf'{name}_DIR := Vector3\(([^)]+)\)', sun_code)[1].split(','))
        rgb = tuple(map(float, re.search(rf'{name}_COL := Color\(([^)]+)\)', sun_code)[1].split(',')))
        lamp = bpy.data.lights.new(name, 'SUN')
        lamp.energy, lamp.color = energy, rgb
        obj = bpy.data.objects.new(name, lamp)
        sc.collection.objects.link(obj)
        obj.rotation_euler = Vector((x, -z, y)).to_track_quat('-Z', 'Y').to_euler()
        if name == 'KEY':
            key_object = obj
            key_ray = Vector((x, -z, y)).normalized()
    # Cool soft backlight, following the camera as in look_rim.gd. Cycles uses its
    # own light units and BRDF. Pearl is excluded from the rim in the real bench.
    recipe = Path(os.environ['R209_SHIP']).stem
    faction = recipe.split('_', 1)[0]
    rim_object = None
    if faction != 'ithar':
        from mathutils import Quaternion
        rim = bpy.data.lights.new('Soft rim', 'SUN')
        rim.energy = float(re.search(r'const RIM := \{"energy": ([\d.]+)', sun_code)[1])
        rim.color = (.85, .90, 1.0)
        rim.angle = math.radians(8)
        rim_object = bpy.data.objects.new(rim.name, rim)
        sc.collection.objects.link(rim_object)
        rim_angle = math.radians(float(re.search(r'const RIM := .*?"alpha": ([\d.]+)', sun_code)[1]))

    # Cycles textured() connects ORM roughness and metal, but has no AO input.
    # Approximate the bench's direct-light AO by weighting only the reflected
    # lobe with the exported AO map. Leave the original emission untouched.
    read = re.search(rf'"{faction}": \{{([^}}]+)\}}', sun_code)[1]
    ao_light = float(re.search(r'"ao_light": ([\d.]+)', read)[1])
    apply_atlas_ao(bpy, cell, ao_light)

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
        camera_rotation = (-offset).to_track_quat('-Z', 'Y')
        obj.rotation_euler = camera_rotation.to_euler()
        if rim_object is not None:
            right = camera_rotation @ Vector((1, 0, 0))
            rim_ray = Quaternion(right, rim_angle) @ offset.normalized()
            rim_object.rotation_euler = rim_ray.to_track_quat('-Z', 'Y').to_euler()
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
        for sun in (('bench',) if view == 'hero' else SUNS):
            # Mirror only the axial component. Elevation, key energy, fill,
            # rim, camera and the baked atlases are all identical.
            ray = key_ray.copy()
            if sun == 'moved':
                ray.x *= -1
            key_object.rotation_euler = ray.to_track_quat('-Z', 'Y').to_euler()
            folder = frames / sun
            folder.mkdir(exist_ok=True)
            path = folder / f'{view}.png'
            sc.render.filepath = str(path)
            bpy.ops.render.render(write_still=True)
            stamp_file(path, CLOUD, repo=ROOT, new_render=True)
            if view == '170' and side == 'control':
                render_regions(sc, cell, -ray, folder / 'regions.png')


def apply_atlas_ao(bpy, cell, fallback):
    for group in ('hull', 'parts'):
        mat = bpy.data.materials[f'{cell}_{group}_mat']
        nt = mat.node_tree
        ao_light = mat.get('ao_light', fallback)
        orm = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image.name.endswith('_orm'))
        separate = nt.nodes.new('ShaderNodeSeparateColor')
        nt.links.new(orm.outputs['Color'], separate.inputs[0])
        weight = nt.nodes.new('ShaderNodeMath')
        weight.operation = 'MULTIPLY_ADD'
        nt.links.new(separate.outputs[0], weight.inputs[0])
        weight.inputs[1].default_value = ao_light
        weight.inputs[2].default_value = 1.0 - ao_light
        out = next(n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL' and n.is_active_output)
        bs = nt.nodes.get('Principled BSDF')
        # A dark closure makes this a lighting multiplier, not transparency.
        black = nt.nodes.new('ShaderNodeBsdfDiffuse')
        black.inputs['Color'].default_value = (0, 0, 0, 1)
        mix = nt.nodes.new('ShaderNodeMixShader')
        nt.links.new(weight.outputs[0], mix.inputs[0])
        nt.links.new(black.outputs[0], mix.inputs[1])
        nt.links.new(bs.outputs[0], mix.inputs[2])
        reflected = mix.outputs[0]
        emission = bs.inputs['Emission Color']
        if emission.is_linked:
            glow = nt.nodes.new('ShaderNodeEmission')
            nt.links.new(emission.links[0].from_socket, glow.inputs['Color'])
            glow.inputs['Strength'].default_value = bs.inputs['Emission Strength'].default_value
            bs.inputs['Emission Strength'].default_value = 0.0
            add = nt.nodes.new('ShaderNodeAddShader')
            nt.links.new(reflected, add.inputs[0])
            nt.links.new(glow.outputs[0], add.inputs[1])
            reflected = add.outputs[0]
        nt.links.new(reflected, out.inputs['Surface'])


def render_regions(scene, cell, to_key, path):
    """Data render of exterior atlas coverage, baked AO and unbumped key incidence."""
    materials = {mat for obj in scene.objects if obj.type == 'MESH' for mat in obj.data.materials
                 if mat and mat.use_nodes}
    outputs = []
    for mat in materials:
        nt = mat.node_tree
        out = next(node for node in nt.nodes if node.type == 'OUTPUT_MATERIAL' and node.is_active_output)
        old = out.inputs['Surface'].links[0].from_socket
        nodes = []

        def add(kind):
            node = nt.nodes.new(kind)
            nodes.append(node)
            return node

        emission = add('ShaderNodeEmission')
        emission.inputs['Color'].default_value = (0, 0, 0, 1)
        if mat.name in (f'{cell}_hull_mat', f'{cell}_parts_mat'):
            orm = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image.name.endswith('_orm'))
            separate = add('ShaderNodeSeparateColor')
            nt.links.new(orm.outputs['Color'], separate.inputs[0])
            geo = add('ShaderNodeNewGeometry')
            dot = add('ShaderNodeVectorMath')
            dot.operation = 'DOT_PRODUCT'
            nt.links.new(geo.outputs['Normal'], dot.inputs[0])
            dot.inputs[1].default_value = to_key
            rgb = add('ShaderNodeCombineColor')
            rgb.inputs[0].default_value = 1
            nt.links.new(separate.outputs[0], rgb.inputs[1])
            nt.links.new(dot.outputs['Value'], rgb.inputs[2])
            nt.links.new(rgb.outputs[0], emission.inputs['Color'])
        nt.links.new(emission.outputs[0], out.inputs['Surface'])
        outputs.append((nt, out, old, nodes))

    import bpy
    settings = scene.view_settings
    view, samples, denoise = settings.view_transform, scene.cycles.samples, scene.cycles.use_denoising
    try:
        settings.view_transform = 'Raw'
        scene.cycles.samples = 12
        scene.cycles.use_denoising = False
        scene.render.filepath = str(path)
        bpy.ops.render.render(write_still=True)
    finally:
        settings.view_transform = view
        scene.cycles.samples = samples
        scene.cycles.use_denoising = denoise
        for nt, out, old, nodes in outputs:
            for node in nodes:
                nt.nodes.remove(node)
            nt.links.new(old, out.inputs['Surface'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('blender', help='Blender 4.5 executable with SciPy and Pillow available')
    parser.add_argument('out', type=Path)
    parser.add_argument('--draft', action='store_true', help='allow local edit proofs outside the review folder')
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('--pilot', action='append', choices=PILOTS, help='render only this pilot (repeat for more)')
    parser.add_argument('--metrics', type=Path, help='optional path to write measured pixel deltas JSON')
    parser.add_argument('--check-detail', action='store_true', help='run detail_check on every baked variant')
    args = parser.parse_args()
    if revision(ROOT)['source_dirty'] and not args.draft:
        parser.error('render final sheets from the clean reviewed revision, or use --draft for local proof')
    pilots = tuple(dict.fromkeys(args.pilot or PILOTS))
    with tempfile.TemporaryDirectory(prefix='r509-cloud-') as temporary:
        temp = Path(temporary)
        summary = {}
        for code in pilots:
            recipe = PILOTS[code]
            env = dict(os.environ, R209_SHIP=str(ROOT / 'tools' / 'recipe' / 'ships' / f'{recipe}.json'),
                       R209_PARTS_RES='1024', PYTHONDONTWRITEBYTECODE='1', CUDA_VISIBLE_DEVICES='-1')
            if args.check_detail:
                env['R209_CHECK_DETAIL'] = '1'
            env.pop('GW_MIX', None)
            env.pop('R209_TUNE_JSON', None)
            for side in SIDES:
                # R526: only the private capture may bake Option A.
                env['R209_PAINT_VARIANT'] = side
                path = temp / code / side
                with tempfile.TemporaryDirectory(prefix='r509-bake-', dir=temp) as work:
                    env['R209_CONTRAST_PREVIEW_ROOT'] = str(Path(work).resolve())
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
        if any(not result['response']['pass'] or any(not result[sun]['170']['pass'] for sun in SUNS)
               for result in summary.values()) or any(
                   summary.get('V16_37', {}).get(sun, {}).get('26', {}).get('bow_near_white', 0) for sun in SUNS
               ):
            raise SystemExit(1)


if __name__ == '__main__':
    if '--child' in sys.argv:
        folder, frames = map(Path, sys.argv[-2:])
        child(folder, frames, json.loads(Path(os.environ['R209_SHIP']).read_text()))
    else:
        main()
