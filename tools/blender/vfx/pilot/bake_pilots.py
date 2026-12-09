"""Three offline effect recipes. Run bake_pilots.bat, or bake_pilots.bat --smoke for CPU proof."""
import argparse
from contextlib import chdir
import hashlib
import json
import math
from pathlib import Path
import random
import sys
import time

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path[:0] = [str(HERE), str(HERE.parent)]
import route_common as route
import gas_cache
import fracture_pilots as fracture
import meridian_recipe as meridian

LOOK_FILE = ROOT / 'godot/fx/faction_looks.json'
LOOKS = json.loads(LOOK_FILE.read_text(encoding='utf-8'))
PILOTS = {
    'sunward_death': dict(faction='voidsworn', hull='V16_37', seed=25331, pixels=1536, seconds=1.20,
                          anchor=(.01, -.04), review_frame=3),
    'glasswright_death': dict(faction='ithar', hull='I15_11', seed=25332, pixels=1536, seconds=1.40,
                             anchor=(0, .02), review_frame=2),
    'sunward_heavy_hit': dict(faction='voidsworn', hull='V16_37', seed=25333, pixels=1024, seconds=1.28,
                              anchor=(.234, -.23), review_frame=2),
    # Issue 3139 run 5 (Neon spec meridian_detail_3139.md, Option B): five authored layers, each with its own life and
    # contact (meridian_recipe.py). No hull or fracture: the game's own cut gives the pieces.
    'meridian_death': dict(faction='hegemony', hull='H10_23', seed=31390, pixels=1536, seconds=meridian.LIFE['smoke'],
                           review_frame=3, layer_set=('flash', 'arc', 'pop', 'sparks', 'smoke')),
}
STANDARD = ('sunward_death', 'glasswright_death', 'sunward_heavy_hit')   # the r2 set publish_pilots.py packs


MERIDIAN_SEED_OFFSET = dict(flash=101, arc=202, pop=303, sparks=404)


def parse_layers(raw, valid):
    if not raw:
        return tuple(valid)
    picks = [item.strip() for item in raw.split(',') if item.strip()]
    bad = [item for item in picks if item not in valid]
    if not picks or bad:
        raise ValueError(f'Unknown layer(s) {bad}; expected a subset of {list(valid)}')
    return tuple(layer for layer in valid if layer in set(picks))


def bake_meridian(args, name, recipe):
    """The Meridian death set (meridian_recipe.py): Mantaflow coolant on the CPU (phase sim), then each layer rendered
    in Cycles over its own life, 16 cells, transparent film, on the same camera and key light as the other pilots."""
    start = time.monotonic()
    folder = args.out / name
    folder.mkdir(exist_ok=True)
    selected = parse_layers(args.layers, recipe['layer_set'])
    if args.phase == 'sim' and ('smoke' not in selected or args.no_gas):
        print(f'SKIP_SIM {name}: smoke not in requested layers {list(selected)}', flush=True)
        return None
    cpu = args.cpu
    samples = 12 if cpu else 64
    tile = args.tile or (256 if cpu else recipe['pixels'] // 4)
    end = 16 if cpu else 32
    frames = list(range(1, 17)) if cpu else list(range(2, 33, 2))
    sc = route.reset(end)
    sc.render.fps = round(end / recipe['seconds'])
    sc.cycles.seed = recipe['seed']
    look = LOOKS[recipe['faction']]
    layers, sim = {}, dict(solver=None)
    if 'smoke' in selected and not args.no_gas:
        inputs = gas_cache.fingerprint(dict(name=name, recipe=recipe, smoke=cpu),
                                       [__file__, meridian.__file__, gas_cache.__file__, route.__file__, LOOK_FILE])
        gas, sim = meridian.smoke(sc, look, random.Random(recipe['seed'] + 5), folder, cpu, args.phase, inputs, gas_cache)
        if args.phase == 'sim':
            return None
        layers['smoke'] = gas
    for layer in ('flash', 'arc', 'pop', 'sparks'):
        if layer in selected:
            layers[layer] = getattr(meridian, layer)(look, random.Random(recipe['seed'] + MERIDIAN_SEED_OFFSET[layer]))
    for objects, _ in layers.values():
        for obj in objects:
            obj.hide_render = True
    dev = route.render_setup(sc, tile, cpu=cpu, samples=samples)
    route.world(sc, True, scale(look['death']['light'], .23))
    route.key_light(sc)
    sc.cycles.max_bounces = 5
    sc.cycles.transparent_max_bounces = 16
    sc.cycles.volume_bounces = 1
    sc.render.film_transparent = True
    times = {}
    for layer, (objects, pose) in layers.items():
        # Fine arcs and sparks stay crisp without the denoiser (weapon_layers/shield.py); the gas is denoised.
        sc.cycles.use_denoising = layer == 'smoke' and not cpu
        sc.cycles.samples = (24 if cpu else 96) if layer == 'smoke' else samples
        out = folder / layer
        out.mkdir(exist_ok=True)
        for obj in objects:
            obj.hide_render = False
        life = meridian.LIFE[layer]
        # The gas cache runs on the scene clock (sim frames); the hand-built layers pose by their own life.
        times[layer] = round(route.render_frames(sc, out, 'lit', True, frames,
                                                 (lambda i, p=pose, l=life: p(i * l / 15))), 2)
        for obj in objects:
            obj.hide_render = True
        print(f'LAYER_BAKED {name}/{layer} in {times[layer]} seconds', flush=True)
    return dict(**recipe, source=dict(hull=recipe['hull'], length_world=None), origin_uv=[.5, .5],
                origins={layer: meridian.origin_uv(layer) for layer in layers},
                arc_ends_uv=[.5 + x / route.DOMAIN for x in meridian.ARC_ENDS],
                life={layer: meridian.LIFE[layer] for layer in layers},
                variants={layer: meridian.ARC_VARIANTS for layer in layers if layer == 'arc'},
                requested_layers=list(selected) if args.layers else None,
                simulation=sim, simulation_frames=end, solver_fps=sc.render.fps, render_frames=frames,
                render_tile=tile, samples=samples, device=dev, denoising='smoke only',
                layer_seconds=times, layers=list(layers), pieces=[], bake_seconds=round(time.monotonic()-start, 2))

def mix(a, b, t):
    return tuple(x * (1 - t) + y * t for x, y in zip(a, b))


def scale(rgb, t):
    return tuple(c * t for c in rgb)


def clamp(x):
    return max(0, min(1, x))


def ramp(stops, t):
    x = clamp(t) * (len(stops) - 1)
    i = min(int(x), len(stops) - 2)
    return mix(stops[i], stops[i + 1], x - i)


def death_fire(look):
    """R546 (issue 2886): damage_glow is the one shared core hue; fire_mid is it, fire is it lifted toward white."""
    glow = look['damage_glow']
    return tuple(c + .55 * (1 - c) for c in glow), tuple(glow)


def cooling(look):
    death = look['death']
    fire, fire_mid = death_fire(look)
    red = tuple(c * k for c, k in zip(fire_mid, (.43, .10, .28)))
    ash = mix(scale(look['fragment_paint'], .095), scale(look['accent'], .055), .35)
    violet = tuple(c * k for c, k in zip(ash, (.95, .65, 1.22)))
    return fire, death['spark'], red, violet


def emission(name, rgb, strength=1, opacity=1, radial=False):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    glow = nt.nodes.new('ShaderNodeEmission')
    glow.inputs[0].default_value = (*rgb, 1)
    glow.inputs[1].default_value = strength
    blend = nt.nodes.new('ShaderNodeMixShader')
    nt.links.new(nt.nodes.new('ShaderNodeBsdfTransparent').outputs[0], blend.inputs[1])
    nt.links.new(glow.outputs[0], blend.inputs[2])
    opacity_node = nt.nodes.new('ShaderNodeValue')
    opacity_node.outputs[0].default_value = opacity
    if radial:
        tex = nt.nodes.new('ShaderNodeTexCoord')
        dist = nt.nodes.new('ShaderNodeVectorMath')
        dist.operation = 'DISTANCE'
        nt.links.new(tex.outputs['UV'], dist.inputs[0])
        dist.inputs[1].default_value = (.5, .5, 0)
        falloff = nt.nodes.new('ShaderNodeValToRGB')
        falloff.color_ramp.interpolation = 'EASE'
        for pos, value in [(0, 1), (.14, .82), (.32, .22), (.5, 0)]:
            els = falloff.color_ramp.elements
            edge = els[0] if pos == 0 else els[-1] if pos == .5 else els.new(pos)
            edge.position = pos
            edge.color = (value, value, value, 1)
        nt.links.new(dist.outputs['Value'], falloff.inputs[0])
        mul = nt.nodes.new('ShaderNodeMath')
        mul.operation = 'MULTIPLY'
        nt.links.new(opacity_node.outputs[0], mul.inputs[0])
        nt.links.new(falloff.outputs[0], mul.inputs[1])
        nt.links.new(mul.outputs[0], blend.inputs[0])
    else:
        nt.links.new(opacity_node.outputs[0], blend.inputs[0])
    nt.links.new(blend.outputs[0], out.inputs['Surface'])
    return mat, glow.inputs[0], glow.inputs[1], opacity_node.outputs[0]


def mesh(name, verts, faces, materials, indices=None):
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    data.update()
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    for mat in materials:
        data.materials.append(mat)
    if indices is not None:
        for poly, index in zip(data.polygons, indices):
            poly.material_index = index
    return obj


def flash(name, point, aspect, angle, rgb):
    mat, _, gain, alpha = emission(name, rgb, radial=True)
    obj = mesh(name, [(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [(0, 1, 2, 3)], [mat])
    uv = obj.data.uv_layers.new()
    for elem, xy in zip(uv.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
        elem.uv = xy
    obj.location = point
    obj.rotation_euler.z = angle

    def animate(radius, brightness, opacity):
        obj.hide_render = opacity <= .005
        obj.scale = (max(.002, radius), max(.002, radius * aspect), 1)
        gain.default_value = brightness
        alpha.default_value = opacity
    return obj, animate


def material_grain(mat, scale_value, bottom):
    """Break up a soft Blender falloff without changing the authored silhouette."""
    nt = mat.node_tree
    noise = nt.nodes.new('ShaderNodeTexNoise')
    nt.links.new(next(n for n in nt.nodes if n.bl_idname == 'ShaderNodeTexCoord').outputs['UV'], noise.inputs['Vector'])
    noise.inputs['Scale'].default_value = scale_value
    noise.inputs['Detail'].default_value = 3.1
    grade = nt.nodes.new('ShaderNodeMapRange')
    nt.links.new(noise.outputs['Fac'], grade.inputs['Value'])
    grade.inputs['From Min'].default_value = .28
    grade.inputs['From Max'].default_value = .73
    grade.inputs['To Min'].default_value = bottom
    grade.inputs['To Max'].default_value = 1
    blend = next(n for n in nt.nodes if n.bl_idname == 'ShaderNodeMixShader')
    link = blend.inputs[0].links[0]
    falloff = link.from_socket
    mult = nt.nodes.new('ShaderNodeMath')
    mult.operation = 'MULTIPLY'
    nt.links.new(falloff, mult.inputs[0])
    nt.links.new(grade.outputs[0], mult.inputs[1])
    nt.links.new(mult.outputs[0], blend.inputs[0])


def light_pass(name, point, tint, rim, seconds, start, core=False, shatter=False, heat=False):
    """A short pinch of white light, or a separate turbulent body that cools after it."""
    objects, pulses = [], []
    offsets = [(0, 0, 1.0), (.12, -.13, .56), (-.09, .13, .71)] if core else [(0, 0, 1), (-.025, .013, 1.48)]
    for i, (dx, dy, size) in enumerate(offsets):
        c = tint if i == 0 else rim
        obj, pulse = flash(f'{name}_{i}', (point[0] + dx, point[1] + dy, point[2] - .008*i),
                           (.89 if shatter else .68) + .11*i, .44 * i, c)
        if core or (heat and i > 0):
            material_grain(obj.data.materials[0], 7.5 + i*2, .06 if core else .40)
        objects.append(obj)
        pulses.append((pulse, size, i))

    def pose(t):
        for pulse, size, i in pulses:
            age = (t - start - (.016*i if core else 0)) / seconds
            burst = (1 - clamp(age)) ** (1.55 if core else 1.85)
            fade = min(1, 1.08 + age*9) * burst if age >= -.012 else 0
            radius = ((.40 if core else .29) + (.31 if core else .38)*clamp(age))*size
            pulse(radius, (2.2 if i == 0 else 1.1) * (.64 + .36*burst), fade*(1 if i == 0 else .59))
    return objects, pose


def hit_droplets(point, palette, rng):
    """Compact molten weapon hit droplets, without trails or velocity-aligned streaks."""
    parts = []
    for i in range(38):
        obj = route.lumpy(1, (0, 0, 0), rng, subdivisions=1, amount=.18)
        obj.name = f'Molten chip {i:02d}'
        mat, col, gain, alpha = emission(obj.name, palette[0])
        obj.data.materials.append(mat)
        angle = rng.uniform(-.71, .71)
        ray = Vector((math.cos(angle), math.sin(angle), rng.uniform(-.15, .27)))
        lateral = Vector((-ray.y, ray.x, 0))
        bend = rng.choice([-1, 1]) * rng.uniform(.21, .52)
        reach = rng.uniform(.45, 1.31)
        delay = rng.uniform(-.04, .10)
        life = rng.uniform(.37, .87)
        radius = rng.uniform(.009, .029) * (1.22 if i % 8 == 0 else 1)
        head = Vector(point) + Vector((rng.uniform(-.06, .06), rng.uniform(-.20, .20), rng.uniform(-.04, .04)))
        parts.append((obj, col, gain, alpha, ray, lateral, bend, reach, delay, life, radius, head))

    def pose(t):
        for i, (obj, col, gain, alpha, ray, lateral, bend, reach, delay, life, radius, head) in enumerate(parts):
            age = (t-delay) / life
            u = clamp(age)
            drag = -math.expm1(-2.8*u) / -math.expm1(-2.8)
            obj.location = head + reach * (ray*drag + lateral*(bend*drag**2))
            obj.rotation_euler = (i*.91 + 6*u, i*.24 + 4*u, i*.83 + 5*u)
            falloff = (1-u)**.74
            rad = radius * (.14 + .86*falloff)
            obj.scale = (rad, rad*.86, rad*.79)
            alpha.default_value = clamp(age*18) * min(1, falloff*2.4)
            gain.default_value = (1 + .38*math.cos(i*2 + u*10)**2) * (.64 + .71*falloff)
            col.default_value = (*ramp(palette, u), 1)
    return [x[0] for x in parts], pose


def scorch_pass(point, surface, look, rng, hit):
    """Overlapping pitted burns projected onto the real skin, not an extruded crater."""
    objects, patches = [], []
    soot = look['wound']['scorch_col']
    palette = cooling(look)
    for i in range(23 if hit else 26):
        if hit:
            u = rng.uniform(-.36, .10)
            v = rng.gauss(0, .105) * (.56 + abs(u))
        else:
            v = rng.uniform(-.52, .42)
            u = .047*math.sin(17*v) + .028*math.sin(35*v) + rng.uniform(-.088, .088)
        x, y = point[0]+u, point[1]+v
        on = surface(x, y)
        if on is None:
            continue
        is_hot = i % 3 != 0
        obj, pulse = flash(f'{"Hot lip" if is_hot else "Pitted soot"} {i}', (x, y, on.z+.018+i*.0008),
                           rng.uniform(.33, .71), rng.uniform(-2.4, 2.4), palette[1] if is_hot else soot)
        material_grain(obj.data.materials[0], rng.uniform(4, 10), 0)
        objects.append(obj)
        patches.append((pulse, rng.uniform(.066, .15) * (.72 if is_hot else 1.42), is_hot, rng.uniform(0, .12)))
    if len(objects) < 4:
        raise ValueError('Scorch did not land on the hull skin')

    def pose(t):
        for pulse, radius, hot, lag in patches:
            age = max(0, t - lag)
            glow = math.exp(-3.7*age)
            show = clamp((t-lag+.075)*18) * (.80 if hot else .96)
            pulse(radius * (.81 + .19*(glow if hot else 1-glow)),
                  .12 + 1.62*glow if hot else .32, show*(.15 + .85*glow if hot else 1))
    return objects, pose


def gas_pass(sc, origin, look, rng, folder, smoke, hit, phase, inputs):
    res = 32 if smoke else 64
    cache = folder / 'gas'
    sc.use_gravity = False
    offsets = (-.10, -.035, .062) if hit else (-.32, -.12, .03, .20, .36)
    pulse_frames = 3 if smoke else 5
    if phase == 'sim':
        gas_cache.begin(cache)
    if phase != 'render':
        dom, ds = route.domain('Impact vapour' if hit else 'Gas vented from the split', res, cache,
                               dissolve=9 if smoke else 16, vorticity=.53, noise=not smoke)
    for i, dy in enumerate(offsets):
        pos = (origin[0] + .026*i, origin[1] + dy, origin[2] + .02)
        src = route.lumpy(rng.uniform(.088, .141), pos, rng, amount=.33)
        src.scale = (1.02, 1.32, .65)
        reach = rng.uniform(.27, .53) if hit else rng.uniform(.19, .47)
        for f in range(1, pulse_frames+1):
            push = reach * (1 - (1 - (f-1)/(pulse_frames-1))**1.42)
            src.location = Vector(pos) + Vector((push, dy*.54*push, 0))
            src.keyframe_insert('location', frame=f)
        velocity = (rng.uniform(1.8, 2.9) if hit else rng.uniform(1.15, 1.96), dy*.55, rng.uniform(-.04, .04))
        flow = route.flow(src, 'SMOKE', .73 if hit else .61, .13, coord=velocity, on=pulse_frames)
        flow.subframes = 4
        flow.velocity_factor = .35
        src.hide_render = True
    if phase == 'render':
        dom, elapsed = gas_cache.load(folder, cache, inputs)
    else:
        sc.frame_set(1)
        # Mantaflow writes its wavelet noise tile in the working directory.
        with chdir(folder):
            elapsed = route.bake(dom)
        if not ds.has_cache_baked_data:
            raise RuntimeError('Mantaflow data did not bake')
        if phase == 'sim':
            gas_cache.save(folder, cache, dom, ds, inputs, elapsed)
            return None, None
    tint = mix(death_fire(look)[1], look['fragment_paint'], .40)
    density = look['death']['smoke'] * (6.9 if hit else 7.5)
    route.smoke_material(dom, colour=scale(tint, .83), density=density, soft_bounds=True, glow=.78)
    return ([dom], lambda t: None), dict(solver='Mantaflow CPU', grid=res, noise=not smoke,
        gravity=[0, 0, 0], buoyancy=[0, 0], seconds=round(elapsed, 2), source_count=len(offsets),
        smoke_share=look['death']['smoke'], shader_density=density, source_pulse_frames=pulse_frames,
        normal_card=[1, 0, 0])


def capture_preview(sc, folder, frame, objects, pose, seconds):
    for obj in objects:
        obj.hide_render = False
    sc.frame_set(frame)
    if pose:
        pose(seconds)
    sc.render.filepath = str(folder / 'solid_preview.png')
    bpy.ops.render.render(write_still=True)
    for obj in objects:
        obj.hide_render = True


def contact_on_skin(surface, anchor):
    """Snap the hand-picked contact to the nearest top skin, not through a lens gap."""
    for step in range(12):
        for i in range(1 if step == 0 else 16):
            angle = math.tau * i / 16
            at = surface(anchor[0] + step*.015*math.cos(angle), anchor[1] + step*.015*math.sin(angle))
            if at is not None:
                return [at.x, at.y, at.z+.024]
    raise ValueError(f'No hull skin near authored contact {anchor}')


def bake_one(args, name, recipe):
    if name == 'meridian_death':
        return bake_meridian(args, name, recipe)
    start = time.monotonic()
    folder = args.out / name
    folder.mkdir(exist_ok=True)
    smoke = args.cpu
    samples = 12 if smoke else 48
    tile = 256 if smoke else recipe['pixels'] // 4
    end = 16 if smoke else 32
    frames = list(range(1, 17)) if smoke else list(range(2, 33, 2))
    sc = route.reset(end)
    sc.render.fps = round(end / recipe['seconds'])
    sc.cycles.seed = recipe['seed']
    look = LOOKS[recipe['faction']]
    rng = random.Random(recipe['seed'])
    glass, hit = recipe['faction'] == 'ithar', name.endswith('_hit')
    hull, original, source = fracture.load_hull(args.ship_root, recipe['hull'])
    xyz, roof = fracture.hull_skin(hull, source['source_material'])
    surface = fracture.surface_lookup(xyz, roof)
    point = contact_on_skin(surface, recipe['anchor'])

    pieces, solid_pose, records = [], None, []
    if not hit:
        pieces_out = None if args.phase == 'sim' else folder / 'pieces'
        movers, records, solid_pose = fracture.pieces(hull, source, point, rng, pieces_out, glass)
        pieces = [row[0] for row in movers]
        if args.phase == 'pieces':
            return records
    for obj in original + pieces:
        obj.hide_render = True
    for obj in original:
        obj.hide_set(True)
    if hit:
        inputs = gas_cache.fingerprint(dict(name=name, recipe=recipe, smoke=smoke, source=source),
                                       [__file__, gas_cache.__file__, route.__file__, fracture.__file__, LOOK_FILE])
        gas, sim = gas_pass(sc, point, look, rng, folder, smoke, hit, args.phase, inputs)
        if args.phase == 'sim':
            return None
    else:
        gas, sim = None, dict(solver=None, smoke_share=0, flame=False)

    flash_tint = (death_fire(look)[0] if hit or glass else mix(look['accent'], (1, 1, 1), .72))
    core_tint = death_fire(look)[0] if glass else mix(flash_tint, death_fire(look)[1], .17 if hit else .05)
    delay = 0 if hit else .058 if glass else .095
    layers = {
        'flash': light_pass('White stored light' if glass else 'Contact flash' if hit else 'Blue-white reactor',
                            point, flash_tint, look['death']['rim'] if hit or glass else look['accent'],
                            .23 if not hit else .18, delay, shatter=glass),
    }
    if glass or hit:
        layers['core'] = light_pass('Stored-light core' if glass else 'Cooling core',
                           point, core_tint, look['death']['rim'] if not glass else death_fire(look)[1],
                           .34 if glass else .43, delay+.035, core=True, shatter=glass, heat=not glass)
    if hit:
        layers['sparks'] = hit_droplets(point, cooling(look), rng)
    if gas:
        layers['smoke'] = gas
    if hit:
        layers['scorch'] = scorch_pass(point, surface, look, rng, hit)
    for objects, _ in layers.values():
        for obj in objects:
            obj.hide_render = True

    dev = route.render_setup(sc, tile, cpu=smoke, samples=samples)
    route.world(sc, True, scale(look['death']['light'], .23))
    route.key_light(sc)
    sc.cycles.max_bounces = 5
    sc.cycles.transparent_max_bounces = 12
    sc.cycles.volume_bounces = 1
    seconds = recipe['seconds']
    frame_index = recipe['review_frame']
    sc.render.film_transparent = True
    sc.cycles.use_denoising = True
    if hit:
        for obj in original:
            obj.hide_set(False)
    capture_preview(sc, folder, frames[frame_index], original if hit else pieces, solid_pose, frame_index*seconds/15)
    for obj in original:
        obj.hide_set(True)

    times = {}
    for layer, (objects, pose) in layers.items():
        sc.cycles.use_denoising = not smoke or layer == 'smoke'
        sc.cycles.samples = 24 if smoke and layer == 'smoke' else samples
        out = folder / layer
        out.mkdir()
        for obj in objects:
            obj.hide_render = False
        times[layer] = round(route.render_frames(sc, out, 'lit', True, frames, lambda i: pose(i*seconds/15)), 2)
        for obj in objects:
            obj.hide_render = True
        print(f'LAYER_BAKED {name}/{layer} in {times[layer]} seconds', flush=True)
    return dict(**recipe, source=source, anchor_card=point, outward_card=[1, 0, 0] if not glass else None,
                origin_uv=[.5 + point[0] / route.DOMAIN, .5 - point[1] / route.DOMAIN],
                simulation=sim, simulation_frames=end, solver_fps=sc.render.fps, render_frames=frames,
                render_tile=tile, samples=samples, gas_samples=(24 if smoke else samples) if gas else None,
                device=dev, denoising='gas and solid preview only' if smoke else 'all', layer_seconds=times,
                layers=list(layers), pieces=records, bake_seconds=round(time.monotonic()-start, 2))


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out', type=Path)
    p.add_argument('--cpu', action='store_true', help='256 px renders, short CPU sim')
    p.add_argument('--ship-root', type=Path, required=True)
    p.add_argument('--phase', choices=('all', 'sim', 'render', 'pieces'), default='all')
    p.add_argument('--only', choices=tuple(PILOTS), help='bake one pilot (meridian_death bakes alone: pack_meridian.py)')
    p.add_argument('--layers', default='', help='comma-separated Meridian layer subset (e.g. arc) to rebake without touching others')
    p.add_argument('--tile', type=int, default=0, help='cell size override (a cloud proof)')
    p.add_argument('--no-gas', action='store_true', help='skip the Mantaflow layer (Mantaflow does not run in pip bpy)')
    a = p.parse_args(sys.argv[sys.argv.index('--')+1:])
    a.out = a.out.resolve()
    a.out.mkdir(parents=True, exist_ok=True)
    chosen = {a.only: PILOTS[a.only]} if a.only else {k: PILOTS[k] for k in STANDARD}
    if a.phase == 'pieces':
        records = {name: bake_one(a, name, recipe) for name, recipe in chosen.items() if name.endswith('_death')
                   and name != 'meridian_death'}
        (a.out / 'pieces.json').write_text(json.dumps(records, indent=2) + '\n', encoding='utf-8')
        return
    if a.phase == 'sim':
        for name, recipe in chosen.items():
            if name.endswith('_hit') or name == 'meridian_death':
                bake_one(a, name, recipe)
        return
    records = {name: bake_one(a, name, recipe) for name, recipe in chosen.items()}
    manifest = dict(revision='r2', mode='cpu-smoke' if a.cpu else 'optix-full', blender=bpy.app.version_string,
                    palette_sha256=hashlib.sha256(LOOK_FILE.read_bytes()).hexdigest(),
                    camera=dict(projection='orthographic', width=route.DOMAIN, normalized_ship_to_card=fracture.CARD_SCALE),
                    records=records)
    (a.out / 'bake.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
