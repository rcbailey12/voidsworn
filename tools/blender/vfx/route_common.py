"""Shared Blender setup for the issue 353 explosion route bakes (bake_route_a.py, bake_route_b.py).

Same camera, cell layout and lighting as bake_death.py and bake_weapons.py (16 frames, orthographic top view of a 4 unit
gas domain, violet ambient, one key light), so the packed atlases drop into the game's flipbook shader. Not run by itself.
"""
import math, time
import bpy
from mathutils import Vector

FRAMES = 32          # simulated frames (30 per second); every second frame is rendered, 16 cells
DOMAIN = 4.0


def reset(frame_end=FRAMES):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.frame_start = 1; sc.frame_end = frame_end; sc.render.fps = 30; sc.gravity = (0, 0, 0)
    return sc


def domain(name, resolution, cache, dissolve, noise=False, vorticity=.3):
    bpy.ops.mesh.primitive_cube_add(size=DOMAIN, location=(0, 0, 0)); dom = bpy.context.object; dom.name = name
    mod = dom.modifiers.new('Mantaflow', 'FLUID'); mod.fluid_type = 'DOMAIN'; ds = mod.domain_settings
    ds.domain_type = 'GAS'; ds.resolution_max = resolution; ds.use_adaptive_domain = False
    ds.alpha = 0; ds.beta = 0; ds.vorticity = vorticity; ds.gravity = (0, 0, 0)   # space: no buoyancy, no gravity
    ds.use_dissolve_smoke = True; ds.dissolve_speed = dissolve; ds.use_dissolve_smoke_log = True
    for side in ['front', 'back', 'right', 'left', 'top', 'bottom']:
        setattr(ds, 'use_collision_border_' + side, False)
    ds.use_noise = noise
    if noise:
        ds.noise_scale = 2; ds.noise_strength = 1.4; ds.noise_pos_scale = 2.0; ds.noise_time_anim = .2
    ds.cache_type = 'ALL'; ds.cache_directory = str(cache); ds.cache_frame_end = bpy.context.scene.frame_end
    return dom, ds


def flow(obj, kind, density, speed, coord=(0, 0, 0), on=2, temperature=0.0, fuel=0.0):
    fm = obj.modifiers.new('gas source', 'FLUID'); fm.fluid_type = 'FLOW'; fs = fm.flow_settings
    fs.flow_type = kind; fs.flow_behavior = 'INFLOW'; fs.density = density; fs.temperature = temperature
    if kind in ('FIRE', 'BOTH'):
        fs.fuel_amount = fuel
    fs.surface_distance = 1.5; fs.volume_density = 1.0   # gas from the whole source, not only a thin shell at its surface
    fs.use_initial_velocity = True; fs.velocity_normal = speed; fs.velocity_coord = coord
    fs.use_inflow = True; fs.keyframe_insert('use_inflow', frame=1); fs.keyframe_insert('use_inflow', frame=on)
    fs.use_inflow = False; fs.keyframe_insert('use_inflow', frame=on + 1)
    return fs


def lumpy(radius, location, rnd, subdivisions=2, amount=.3):
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=subdivisions, radius=radius, location=location); o = bpy.context.object
    for v in o.data.vertices:   # a seeded, lumpy surface, so no source is a perfect ball
        v.co *= 1.0 + rnd.uniform(-amount, amount)
    return o


def thrown(radius, ray, reach, travel, kind, density, on, rnd, temperature=0.0, fuel=0.0, drift=.4):
    """One clump thrown out along a ray: a lumpy ball keyframed from the centre to `reach` along `ray` over `travel`
    frames, fast first and then slowing, laying gas along its path while its inflow is on (frames 1 to `on`). The gas
    also keeps `drift` of the clump's speed. The path is keyframed, so how far the gas reaches is set here and is not
    left to the solver: the solver keeps the gas volume constant, so an outward push on one closed round source is
    removed at once and the gas stays a small ball in a mostly empty grid (PC run 2 of issue 353: the gas of the first
    route A bake spanned about an eighth of its 256 cells)."""
    o = lumpy(radius, (0, 0, 0), rnd)
    for f in range(1, travel + 1):
        u = (f - 1) / max(travel - 1, 1); d = reach * (1 - (1 - u) ** 2)
        o.location = tuple(d * c for c in ray); o.keyframe_insert('location', frame=f)
    fs = flow(o, kind, density, 0.0, on=on, temperature=temperature, fuel=fuel)
    fs.subframes = 4; fs.velocity_factor = drift
    return o


SHAPES = {
    # clumps, reach of each clump as a share of the burst's reach, clump radius, core radius (0: none), flat ring
    'burst': dict(n=10, reach=(.5, 1.0), radius=(.16, .30), core=.38, ring=False, even=True),
    'shards': dict(n=6, reach=(.45, 1.0), radius=(.18, .32), core=.28, ring=False, even=False),
    'sphere': dict(n=12, reach=(.55, 1.0), radius=(.15, .30), core=.40, ring=False, even=True),
    'ring': dict(n=11, reach=(.78, 1.0), radius=(.14, .26), core=0.0, ring=True, even=True),
}


def burst(shape, cfg, rnd, fire=False):
    """The flow objects of one burst: a lumpy core at the centre (on for the first frames) and clumps thrown out on
    rays (SHAPES). The camera looks down Z, so the rays lie near the XY plane. cfg: reach (the farthest clump centre in
    units; the 4 unit domain is 2 from centre to wall), travel and on (frames), density, more (extra clumps), and for
    fire=True (route A) temperature and fuel: the core and a short-lived inner clump on every ray then carry fuel, so
    the fire is a core and the roots of the streaks, burning out in the first frames."""
    sh = SHAPES[shape]; objs = []; n = sh['n'] + cfg.get('more', 0)
    tilt = (rnd.uniform(-.45, .45), rnd.uniform(-.45, .45)) if sh['ring'] else None
    base = rnd.uniform(0, math.tau)
    hot = dict(temperature=cfg.get('temperature', 0.0), fuel=cfg.get('fuel', 0.0))
    if sh['core'] > 0:
        o = lumpy(sh['core'], (0, 0, 0), rnd, subdivisions=3)
        if fire:
            flow(o, 'BOTH', cfg['density'], 0.0, on=3, **hot)
        else:
            flow(o, 'SMOKE', cfg['density'], 0.0, on=3)
        objs.append(o)
    for i in range(n):
        th = base + (math.tau * i / n + rnd.uniform(-.3, .3) if sh['even'] else rnd.uniform(0, math.tau))
        if sh['ring']:   # a flat ring, tilted a little off the camera plane
            ray = (math.cos(th), math.sin(th), math.cos(th) * tilt[0] + math.sin(th) * tilt[1])
        else:
            ph = rnd.uniform(-.45, .45); ray = (math.cos(th) * math.cos(ph), math.sin(th) * math.cos(ph), math.sin(ph))
        reach = cfg['reach'] * rnd.uniform(*sh['reach']); radius = rnd.uniform(*sh['radius'])
        travel = cfg['travel'] + rnd.choice((-1, 0, 0, 1, 2))   # uneven arrival, so the burst is not a neat flower
        objs.append(thrown(radius, ray, reach, travel, 'SMOKE', cfg['density'], min(cfg['on'], travel - 1), rnd))
        if fire:
            objs.append(thrown(radius * .8, ray, reach, travel, 'BOTH', cfg['density'], 3, rnd, **hot))
    return objs


def bake(dom):
    """Bakes the whole cache (base and, if on, the noise detail). Returns wall-clock seconds."""
    bpy.context.view_layer.objects.active = dom; bpy.ops.object.select_all(action='DESELECT'); dom.select_set(True)
    t = time.time(); bpy.ops.fluid.bake_all(); return time.time() - t


def render_setup(sc, tile, cpu=False, samples=16):
    sc.render.engine = 'CYCLES'; sc.cycles.samples = samples; sc.cycles.use_denoising = not cpu
    sc.cycles.device = 'CPU'
    names = ['CPU']
    if not cpu:
        prefs = bpy.context.preferences.addons['cycles'].preferences; prefs.compute_device_type = 'OPTIX'; prefs.get_devices()
        devices = [d for d in prefs.devices if d.type == 'OPTIX']
        if not devices:
            raise RuntimeError('GPU required for channel rendering (pass --cpu for a sandbox smoke test)')
        for dev in prefs.devices:
            dev.use = dev.type == 'OPTIX'
        sc.cycles.device = 'GPU'; names = [d.name for d in devices]
    sc.render.resolution_x = tile; sc.render.resolution_y = tile; sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = 'PNG'; sc.render.image_settings.color_mode = 'RGBA'; sc.render.image_settings.color_depth = '8'
    sc.view_settings.view_transform = 'Standard'; sc.view_settings.look = 'None'
    camd = bpy.data.cameras.new('orthographic'); camd.type = 'ORTHO'; camd.ortho_scale = DOMAIN
    cam = bpy.data.objects.new('camera', camd); sc.collection.objects.link(cam); cam.location = (0, 0, 8); sc.camera = cam
    return names


def world(sc, lit, tint=(.10, .075, .15)):
    w = bpy.data.worlds.new('ambient'); w.use_nodes = True; bg = w.node_tree.nodes['Background']
    if lit:
        bg.inputs[0].default_value = (*tint, 1); bg.inputs[1].default_value = .35
    else:
        bg.inputs[0].default_value = (0, 0, 0, 1); bg.inputs[1].default_value = 0
    sc.world = w


def key_light(sc):
    ld = bpy.data.lights.new('baked key', 'AREA'); ld.energy = 650; ld.size = 4
    light = bpy.data.objects.new('key', ld); sc.collection.objects.link(light); light.location = (-3, 2, 5)
    light.rotation_euler = (Vector((0, 0, 0)) - light.location).to_track_quat('-Z', 'Y').to_euler()
    return light


def smoke_material(dom, colour=(.30, .28, .34), density=4.0, soft_bounds=False, glow=0):
    """Lit smoke. A card can feather the gas near its fixed domain bounds."""
    mat = bpy.data.materials.new('route smoke'); mat.use_nodes = True; nt = mat.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial'); vol = nt.nodes.new('ShaderNodeVolumePrincipled')
    att = nt.nodes.new('ShaderNodeAttribute'); att.attribute_name = 'density'
    mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = density
    nt.links.new(att.outputs['Fac'], mul.inputs[0]); field = mul.outputs[0]
    if soft_bounds:
        geo = nt.nodes.new('ShaderNodeNewGeometry')
        split = nt.nodes.new('ShaderNodeSeparateXYZ'); nt.links.new(geo.outputs['Position'], split.inputs[0])
        edges = []
        for axis in ('X', 'Y'):
            edge = nt.nodes.new('ShaderNodeMath'); edge.operation = 'ABSOLUTE'
            nt.links.new(split.outputs[axis], edge.inputs[0]); edges.append(edge.outputs[0])
        far = nt.nodes.new('ShaderNodeMath'); far.operation = 'MAXIMUM'
        nt.links.new(edges[0], far.inputs[0]); nt.links.new(edges[1], far.inputs[1])
        feather = nt.nodes.new('ShaderNodeMapRange'); feather.interpolation_type = 'SMOOTHSTEP'
        nt.links.new(far.outputs[0], feather.inputs['Value'])
        for name, value in {'From Min': DOMAIN * .36, 'From Max': DOMAIN * .48,
                            'To Min': 1, 'To Max': 0}.items():
            feather.inputs[name].default_value = value
        bounded = nt.nodes.new('ShaderNodeMath'); bounded.operation = 'MULTIPLY'
        nt.links.new(field, bounded.inputs[0]); nt.links.new(feather.outputs[0], bounded.inputs[1])
        field = bounded.outputs[0]
    nt.links.new(field, vol.inputs['Density'])
    vol.inputs['Color'].default_value = (*colour, 1); vol.inputs['Emission Strength'].default_value = 0
    if glow:
        emission = nt.nodes.new('ShaderNodeMath'); emission.operation = 'MULTIPLY'
        emission.inputs[1].default_value = glow
        nt.links.new(field, emission.inputs[0]); nt.links.new(emission.outputs[0], vol.inputs['Emission Strength'])
        vol.inputs['Emission Color'].default_value = (*colour, 1)
    nt.links.new(vol.outputs[0], out.inputs['Volume'])
    dom.data.materials.clear(); dom.data.materials.append(mat)
    return mat


def fire_material(dom, density=1.0, strength=5.0):
    """Fire only: the flame field glows through a colour ramp (deep red to white), rendered on black with no lights. The
    smoke absorbs only a little here (a quarter of the smoke pass), so the glow adds up through the depth of the gas and
    the middle of the burst is the brightest: at full absorption only the cool outer skin showed, as one flat dull tan
    over the whole gas (PC run 3 of issue 353: 0.40 of full brightness at most)."""
    mat = bpy.data.materials.new('route fire'); mat.use_nodes = True; nt = mat.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial'); vol = nt.nodes.new('ShaderNodeVolumePrincipled')
    den = nt.nodes.new('ShaderNodeAttribute'); den.attribute_name = 'density'
    fl = nt.nodes.new('ShaderNodeAttribute'); fl.attribute_name = 'flame'
    mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = density
    nt.links.new(den.outputs['Fac'], mul.inputs[0]); nt.links.new(mul.outputs[0], vol.inputs['Density'])
    vol.inputs['Color'].default_value = (0, 0, 0, 1)
    ramp = nt.nodes.new('ShaderNodeValToRGB'); el = ramp.color_ramp.elements
    el[0].position = 0.0; el[0].color = (.45, .05, .01, 1); el[1].position = 1.0; el[1].color = (1, .97, .9, 1)
    e = el.new(.35); e.color = (1, .32, .04, 1); e = el.new(.7); e.color = (1, .78, .30, 1)
    nt.links.new(fl.outputs['Fac'], ramp.inputs['Fac']); nt.links.new(ramp.outputs['Color'], vol.inputs['Emission Color'])
    # Only the hottest part glows hard (flame squared), so the fire is a core inside the gas, not the whole ball.
    sq = nt.nodes.new('ShaderNodeMath'); sq.operation = 'POWER'; sq.inputs[1].default_value = 2.0
    nt.links.new(fl.outputs['Fac'], sq.inputs[0])
    em = nt.nodes.new('ShaderNodeMath'); em.operation = 'MULTIPLY'; em.inputs[1].default_value = strength
    nt.links.new(sq.outputs[0], em.inputs[0]); nt.links.new(em.outputs[0], vol.inputs['Emission Strength'])
    nt.links.new(vol.outputs[0], out.inputs['Volume'])
    dom.data.materials.clear(); dom.data.materials.append(mat)
    return mat


def render_frames(sc, folder, prefix, transparent, frames=range(2, FRAMES + 1, 2), before_frame=None):
    """16 cells by default: frames 2, 4, ... 32. Returns wall-clock seconds."""
    sc.render.film_transparent = transparent
    t = time.time()
    for i, frame in enumerate(frames):
        sc.frame_set(frame); sc.render.filepath = str(folder / ('%s_%02d.png' % (prefix, i)))
        if before_frame is not None:
            before_frame(i)
        bpy.ops.render.render(write_still=True)
    return time.time() - t
