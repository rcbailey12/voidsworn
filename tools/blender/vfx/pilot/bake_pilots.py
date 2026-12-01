"""Three offline effect recipes. Run bake_pilots.bat, or bake_pilots.bat --smoke for CPU proof."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import random
import sys

import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path.insert(0, str(HERE.parent))
import route_common as route

LOOK_FILE = ROOT / 'godot/fx/faction_looks.json'
LOOKS = json.loads(LOOK_FILE.read_text(encoding='utf-8'))
PILOTS = {
    'sunward_death': dict(faction='voidsworn', seed=25331, pixels=1536, seconds=1.20,
                          anchor=(-.48, 0), layers=('flash', 'core', 'debris', 'smoke', 'sparks', 'scorch')),
    'glasswright_death': dict(faction='ithar', seed=25332, pixels=1536, seconds=1.40,
                             anchor=(0, 0), layers=('flash', 'core', 'debris', 'sparks')),
    'sunward_heavy_hit': dict(faction='voidsworn', seed=25333, pixels=1024, seconds=1.28,
                              anchor=(-.87, 0), layers=('flash', 'sparks', 'scorch')),
}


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


def cooling(look):
    death = look['death']
    red = tuple(c * k for c, k in zip(death['fire_mid'], (.43, .10, .28)))
    ash = mix(scale(look['fragment_paint'], .095), scale(look['accent'], .055), .35)
    violet = tuple(c * k for c, k in zip(ash, (.95, .65, 1.22)))
    return death['fire'], death['spark'], red, violet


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
    return animate


def cooling_lip(name, root, axes, palette, soot, rng, hit=False):
    """A ragged, curled metal rim. Thin outer rings cool sooner than deep, sheltered lips."""
    count = 33
    profile = [(math.tau * i / count, rng.uniform(.72, 1.18)) for i in range(count)]
    bands = (.24, .70, .83, .91, 1.03, 1.20, 1.47)
    mats, faces, indices, verts = [], [], [], []
    for j, radius in enumerate(bands):
        for ang, warp in profile:
            xx = math.cos(ang) * radius * warp
            yy = math.sin(ang) * radius * warp
            # Pull just the lip up off the remaining plate. The two shoulders are offset.
            z = .045 * math.sin(3 * ang + j * .40) + .045 * (j == 3)
            verts.append((root[0] + axes[0] * xx + .07 * yy, root[1] + axes[1] * yy, root[2] + z))
        if not j:
            continue
        for i in range(count):
            n = (i + 1) % count
            faces.append(((j-1)*count+i, j*count+i, j*count+n, (j-1)*count+n))
            indices.append((j-1)*4 + (i % 4))
        mats.extend(emission(f'{name} band {j} patch {i}', soot) for i in range(4))
    mesh(name, verts, faces, [m[0] for m in mats], indices)

    def animate(t):
        for i, (_, color, energy, alpha) in enumerate(mats):
            band, patch = divmod(i, 4)
            # Heavy hit starts with a hot curled lip and keeps a low, irregular heat stain.
            delay = (.06, .02, 0, .04, .19, .34)[band]
            h = clamp(1 - t * (1.04 + patch * .13) - delay)
            lip = (.17, .43, 1.0, .57, .22, .05)[band]
            color.default_value = (*mix(soot, ramp(palette, 1-h), min(1, lip * h * 1.7)), 1)
            energy.default_value = .16 + (1.25 if hit else .9) * lip * h
            alpha.default_value = (.48, .64, .95, .72, .32, .11)[band] * (.62 + .38*h)
    return animate


def split_decks(root, palette, look, rng):
    """The two sides share one asymmetric tear. Small ribs fall away with the rim light."""
    spine = [(-.92, .01), (-.77, -.13), (-.58, -.18), (-.49, .04), (-.31, -.04),
             (-.20, .20), (-.04, .14), (.09, -.05), (.21, -.12), (.44, .06),
             (.51, .09), (.61, -.13), (.84, -.05)]
    skin = bpy.data.materials.new('Charred forged iron')
    skin.use_nodes = True
    iron = skin.node_tree.nodes['Principled BSDF']
    iron.inputs['Base Color'].default_value = (*mix(palette[-1], look['wound']['scorch_col'], .30), 1)
    iron.inputs['Metallic'].default_value = .65
    iron.inputs['Roughness'].default_value = .72
    rims = [emission(f'Cooling exposed rib {j}', palette[0]) for j in range(6)]
    parts = []
    for side in (-1, 1):
        verts, faces, ids = [], [], []
        for i, (y, x) in enumerate(spine):
            w = rng.uniform(.31, .53) * (1 - .40 * abs(y))
            if (i + side) % 5 == 0:
                w *= .52
            z = rng.uniform(-.025, .045)
            lip = rng.uniform(.025, .081)
            verts.extend(((x, y, z-.12), (x, y, z+.055), (x+side*lip, y, z+.042), (x+side*w, y, z-.035)))
            if i > 0:
                j = 4 * i
                heat = 1 + i % len(rims)
                faces.extend(((j-4, j, j+1, j-3), (j-3, j+1, j+2, j-2), (j-2, j+2, j+3, j-1)))
                ids.extend((heat, heat, 0))
        if side < 0:
            faces = [tuple(reversed(face)) for face in faces]
        parts.append((side, mesh(f'Split gun deck {side:+d}', verts, faces, [skin, *[m[0] for m in rims]], ids)))

    def animate(t):
        drift = (1 - math.exp(-2.9 * max(0, t-.10)))
        for side, obj in parts:
            obj.location = (root[0]+side*(.035+.43*drift), side*.12*drift, .04 - side*.06*drift)
            obj.rotation_euler = (side*.34*drift, -side*(.43+.27*drift), -side*.19*drift)
        for j, (_, color, energy, alpha) in enumerate(rims):
            chill = clamp(t * (1.05 + .13*j))
            color.default_value = (*ramp(palette, chill), 1)
            energy.default_value = .18 + 1.35*(1-chill)**1.5
            alpha.default_value = .66 + .30*(1-chill)
    return animate


def ember_spray(name, root, count, palette, rng, narrow=False):
    """Render tapered ribbons from each particle's recent curved, decelerating path."""
    steps = 9
    particles = []
    mats = []
    for i in range(count):
        start = Vector((root[0] + rng.uniform(-.05, .05), root[1] + rng.uniform(-.16, .16), root[2]))
        slope = rng.uniform(-.51, .51) if narrow else rng.uniform(-.65, .65)
        reach = rng.uniform(.56, 2.10) if narrow else rng.uniform(.52, 1.78)
        bend = rng.choice((-1, 1)) * rng.uniform(.29, .70 if narrow else .37)
        birth = rng.uniform(0, .095) if narrow else rng.uniform(.04, .23)
        width = rng.uniform(.005, .016) * (1.26 if i % 6 == 0 else 1)
        particles.append((start, slope, reach, bend, birth, width, rng.uniform(.46, .85)))
        mats.append([emission(f'{name} {i} {j}', palette[0]) for j in range(3)])
    faces, indices = [], []
    for i in range(count):
        start = i * steps * 2
        for j in range(steps - 1):
            a = start + j * 2
            faces.append((a, a + 1, a + 3, a + 2))
            indices.append(i*3 + min(2, j // 3))
    obj = mesh(name, [(0, 0, 0)] * (count * steps * 2), faces, [m[0] for row in mats for m in row], indices)

    def animate(t):
        for i, (start, slope, reach, bend, birth, width, life) in enumerate(particles):
            age = (t - birth) / life
            pos = clamp(age)
            drag = (1 - math.exp(-3.0 * pos)) / (1 - math.exp(-3.0))
            grow = min(1, max(0, age * 13))
            live = grow * clamp((1-age) * 2.9)
            for j in range(steps):
                u = j / (steps - 1)
                x = max(0, drag - (1-u) * .38 * grow * (1 - .58*pos))
                centre = start + Vector((reach * x, reach * (slope*x + bend*x*x), .30*x))
                tangent = Vector((-slope - 2*bend*x, 1, 0)).normalized()
                spread = width * live * (.07 + u**1.38)
                k = (i*steps+j)*2
                obj.data.vertices[k].co = centre - tangent * spread
                obj.data.vertices[k+1].co = centre + tangent * spread
            for j, (_, color, energy, alpha) in enumerate(mats[i]):
                color.default_value = (*ramp(palette, clamp(age) * .95 + .19 * (2-j)), 1)
                energy.default_value = (.72 + .43*j) * (1.04 - .59*pos)
                alpha.default_value = (.38 + .30*j) * live
        obj.data.update()
    return animate


def clip_cell(poly, site, neighbor):
    """Clip a pane footprint against the bisector of two fracture seeds."""
    normal = neighbor - site
    midpoint = (site + neighbor) * .5
    out = []
    for a, b in zip(poly[-1:] + poly[:-1], poly):
        da, db = (a-midpoint).dot(normal), (b-midpoint).dot(normal)
        if (da <= 0) != (db <= 0):
            out.append(a.lerp(b, da / (da-db)))
        if db <= 0:
            out.append(b)
    return out


def pane_shards(look, rng):
    # Cut one beveled pane, not a cloud of generated triangles. Smaller cells collect at the impact focus.
    outline = [Vector(p) for p in ((-.96, -.38), (-.71, -.63), (.17, -.77), (.83, -.51),
                                   (.98, .02), (.73, .45), (-.16, .69), (-.92, .34))]
    seeds = [Vector((rng.uniform(-.35, .37), rng.uniform(-.25, .27))) for _ in range(12)]
    seeds += [v * rng.uniform(.67, .84) + Vector((rng.uniform(-.11, .11), rng.uniform(-.09, .09)))
              for v in outline]
    seeds += [Vector(p) for p in ((-.61, -.15), (-.44, .25), (.54, -.24), (.48, .21), (.09, -.59))]
    death = look['death']
    zone = look['interior']['zone_tint']
    spectral = [mix(death['rim'], tuple((c / max(zone[key]))**2.1 for c in zone[key]), death['prism']*.94)
                for key in ('gw_in_amber', 'gw_in_green', 'gw_in_violet')]
    spectral.insert(2, tuple(c**2.5 for c in death['fire_mid']))
    face_mat = bpy.data.materials.new('Pearl glass, clear face')
    face_mat.use_nodes = True
    nt = face_mat.node_tree
    out = nt.nodes.get('Material Output')
    bsdf = nt.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = (*mix(look['fragment_paint'], death['rim'], .35), 1)
    bsdf.inputs['Metallic'].default_value = .30
    bsdf.inputs['Roughness'].default_value = .21
    bsdf.inputs['Emission Color'].default_value = (*death['fire_mid'], 1)
    inner_light = bsdf.inputs['Emission Strength']
    blend = nt.nodes.new('ShaderNodeMixShader')
    blend.inputs[0].default_value = .40
    nt.links.new(nt.nodes.new('ShaderNodeBsdfTransparent').outputs[0], blend.inputs[1])
    nt.links.new(bsdf.outputs[0], blend.inputs[2])
    nt.links.new(blend.outputs[0], out.inputs['Surface'])
    seam = emission('Stored light inside the break', death['light'])
    edges = [emission('Prism bevel %d' % i, col) for i, col in enumerate(spectral)]
    objects = []
    for i, site in enumerate(seeds):
        poly = outline
        for j, neighbor in enumerate(seeds):
            if i != j and poly:
                poly = clip_cell(poly, site, neighbor)
        if len(poly) < 3:
            continue
        mid = sum(poly, Vector((0, 0))) / len(poly)
        p = [v - mid for v in poly]
        n = len(p)
        depth = rng.uniform(.029, .078)
        # Closed solid with a bevel around the front edge and four colours split across its facets.
        verts = [(v.x*s, v.y*s, depth*z) for s, z in ((.96, -.50), (.98, .29), (.77, .50)) for v in p]
        faces = [tuple(reversed(range(n))), tuple(range(2*n, 3*n))]
        mats = [0, 0]
        edge_offset = rng.randrange(len(edges))
        for k in range(n):
            q = (k + 1) % n
            faces.extend(((k, q, q+n, k+n), (k+n, q+n, q+2*n, k+2*n)))
            mats.extend((1, 2 + (k+edge_offset) % len(edges)))
        obj = mesh(f'Pane fracture {i:02d}', verts, faces, [face_mat, seam[0], *[m[0] for m in edges]], mats)
        ray = mid - Vector((-.13, -.015))
        ray = ray.normalized() if ray.length > .01 else Vector((1, 0))
        kick = rng.uniform(.44, 1.02)
        spin = Vector((rng.uniform(-3.9, 3.9), rng.uniform(-3.6, 3.6), rng.uniform(-2.5, 2.5)))
        objects.append((obj, mid, ray, kick, spin, rng.uniform(-.22, .34), rng.uniform(.025, .115)))

    def animate(t):
        for obj, mid, ray, kick, spin, dz, delay in objects:
            u = max(0, t-delay)
            d = (1 - math.exp(-2.3*u)) * kick
            obj.location = (mid.x + ray.x*d, mid.y + ray.y*d, dz*u)
            obj.rotation_euler = spin * u
        inner_light.default_value = .15 + .20 * (1-t)**2
        seam[2].default_value = .10 + .94 * math.exp(-9*t)
        seam[3].default_value = .43 + .47 * math.exp(-6*t)
        for i, (_, _, strength, alpha) in enumerate(edges):
            strength.default_value = .59 + .38 * (1-t) + .30 * math.sin(i + 9*t)**2
            alpha.default_value = .57 + .27 * (1-t)
    return animate, len(objects)


def sunward_death(sc, look, rng, folder, smoke):
    origin = PILOTS['sunward_death']['anchor']
    res = 32 if smoke else 64
    dom, ds = route.domain('Cold gas out of the breach', res, folder / 'gas',
                           dissolve=8 if smoke else 16, vorticity=.28, noise=not smoke)
    sc.use_gravity = False
    sources = []
    for i, y in enumerate((-.42, -.19, .07, .32)):
        o = route.lumpy(.14 + .03 * (i % 2), (origin[0], y, 0), rng, amount=.29)
        o.scale = (.84, 1.48, .70)
        fs = route.flow(o, 'SMOKE', 1.0, .22, coord=(3.4 + .2*i, .48*y, 0),
                        on=3 if smoke else 5)
        fs.subframes = 2
        sources.append(o)
    print('MANTAFLOW_CPU', res, ds.cache_frame_end, flush=True)
    sim_s = route.bake(dom)
    if not ds.has_cache_baked_data:
        raise RuntimeError('Sunward vent cache did not bake')
    for o in sources:
        o.hide_render = True
    route.smoke_material(dom, colour=mix(look['fragment_paint'], scale(look['accent'], .38), .42),
                         density=look['death']['smoke'] * 5.8, soft_bounds=True, glow=.12)
    palette = cooling(look)
    tear = split_decks(origin, palette, look, rng)
    sparks = ember_spray('Molten deck chips', (origin[0]+.13, 0, .12), 31, palette, rng)
    reactor = flash('Cold reactor flash', (origin[0]+.16, .05, .40), .53, .21, look['accent'])
    reactor_halo = flash('Reactor spill along the split', (origin[0]+.15, .03, .37), 1.82, -.18,
                         look['shield_edge'])
    pops = [flash('Magazine cook-off %d' % i, (origin[0]+.12, y, .29), .71, .41, palette[0])
            for i, y in enumerate((-.38, -.11, .19, .44))]

    def animate(t):
        tear(t)
        sparks(t)
        u = clamp((t-.11)/.20)
        hot = clamp((t-.10)*70) * (1-u)**2
        reactor(.34 + .51*u, 3.2, hot)
        reactor_halo(.25 + .54*u, 1.25, .55*hot)
        for i, pop in enumerate(pops):
            age = t - i*.083
            hot = (1-clamp(age/.16))**2 if age >= 0 else 0
            pop(.14 + .26*clamp(age/.16), 1.7, hot)
    return animate, dict(method='CPU Mantaflow and keyframed metal', seconds=round(sim_s, 2),
                         grid=res, noise=ds.use_noise, gravity=[0, 0, 0], buoyancy=[0, 0],
                         vent_velocity_x=[3.4, 4.0], smoke_share=look['death']['smoke'])


def glasswright_death(look, rng):
    animate_pane, count = pane_shards(look, rng)
    death = look['death']
    core = flash('White stored light', (0, 0, .41), .75, -.31, death['fire'])
    streak = flash('Short glint through the cracked pane', (-.04, 0, .38), .17, .55, death['light'])

    def animate(t):
        animate_pane(t)
        u = clamp(t/.28)
        core(.33 + .34*u, 3.0, (1-u)**2)
        streak(.85 + .25*u, 1.8, (1-u)**2 * .72)
    return animate, dict(method='Closed beveled Voronoi fracture and keyed outward tumble', shards=count,
                         smoke_share=0, flame=False)


def sunward_heavy_hit(look, rng):
    x, y = PILOTS['sunward_heavy_hit']['anchor']
    palette = cooling(look)
    scorch = cooling_lip('Curled hot metal crater', (x, y, .01), (.42, .49), palette,
                         look['wound']['scorch_col'], rng, hit=True)
    spray = ember_spray('Hot metal follows impact normal', (x+.16, y, .18), 46, palette, rng, narrow=True)
    core = flash('Heavy contact flash', (x+.10, y, .41), .74, .10, palette[0])
    body = flash('Hot footprint on the plate', (x+.045, y, .28), 1.65, -.22, look['death']['fire_mid'])

    def animate(t):
        scorch(t)
        spray(t)
        u = clamp(t/.18)
        core(.44 + .35*u, 2.6, (1-u)**2)
        body(.34 + .16*u, 1.35, .57 * (1-clamp(t/.37))**2)
    return animate, dict(method='Curved drag paths and cooling torn-metal mesh', embers=46,
                         normal=[1, 0, 0], smoke_share=0)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out', type=Path)
    p.add_argument('--cpu', action='store_true', help='256 px renders, short CPU sim')
    a = p.parse_args(sys.argv[sys.argv.index('--')+1:])
    a.out.mkdir(parents=True, exist_ok=True)
    records = {}
    for name, recipe in PILOTS.items():
        folder = a.out / name
        folder.mkdir()
        end = 16 if a.cpu else 32
        samples = 16 if a.cpu else 48
        tile = 256 if a.cpu else recipe['pixels'] // 4
        frames = list(range(1, end+1, end//16))
        sc = route.reset(end)
        sc.cycles.seed = recipe['seed']
        look = LOOKS[recipe['faction']]
        rng = random.Random(recipe['seed'])
        if name == 'sunward_death':
            animate, sim = sunward_death(sc, look, rng, folder, a.cpu)
        elif name == 'glasswright_death':
            animate, sim = glasswright_death(look, rng)
        else:
            animate, sim = sunward_heavy_hit(look, rng)
        devs = route.render_setup(sc, tile, cpu=a.cpu, samples=samples)
        route.world(sc, True, scale(look['death']['light'], .16))
        route.key_light(sc)
        sc.cycles.max_bounces = 6
        sc.cycles.transparent_max_bounces = 12
        sc.cycles.volume_bounces = 1
        sc.cycles.volume_step_rate = 1.0
        # Animate against the actual sample clock so 16 and 32 solver-frame runs hit the same beats.
        render_s = route.render_frames(sc, folder, 'lit', True, frames, lambda i: animate(i / 15))
        u = .5 + recipe['anchor'][0] / route.DOMAIN
        v = .5 - recipe['anchor'][1] / route.DOMAIN
        records[name] = dict(**recipe, origin_uv=[u, v], outward_uv=[1, 0] if name != 'glasswright_death' else None,
                             simulation=sim, simulation_frames=end, render_frames=frames, render_tile=tile,
                             samples=samples, device=devs, denoising=not a.cpu, render_seconds=round(render_s, 2))
        print('PILOT_BAKED', name, flush=True)
    manifest = dict(mode='cpu-smoke' if a.cpu else 'optix-full', blender=bpy.app.version_string,
                    palette_sha256=hashlib.sha256(LOOK_FILE.read_bytes()).hexdigest(),
                    camera=dict(projection='orthographic', width=route.DOMAIN), records=records)
    (a.out / 'bake.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()

