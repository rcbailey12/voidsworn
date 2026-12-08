"""Issue 3139 run 5 (Neon spec contrib/neon/specs/meridian_detail_3139.md, Option B; RULEBOOK 6.9a, R492): the Meridian
Directorate death as five authored Blender layers. A disciplined electrical break: cold blue-white light, branching
busbar arcs, crisp capacitor pops, white-hot sparks and sheared conduit glints, and a cool slate coolant/ozone vent.
Never fire, soot or a round glow ball.

Each builder returns (objects, pose) like bake_pilots.light_pass: pose(t) sets the scene for t seconds into the layer's
own life (`LIFE[layer]`), and the 16 rendered cells span that life, so the game plays a layer's cells over its card's
lifetime. Camera: route_common's orthographic top view of the 4 unit domain; +X in the bake is +U on the card (the
tear for flash and arc, the throw for pop, sparks and smoke). ORIGIN is each layer's contact in card UV, published per
layer in registry.json (pilot.gd draw reads maps[layer].origin_uv).
"""
import math
import random

import bpy
from mathutils import Vector

import route_common as route
import bake_storm_bolts as storm

LIFE = dict(flash=0.34, arc=0.24, pop=0.26, sparks=0.55, smoke=1.60)
# Contacts in bake units (x, y); route.DOMAIN wide, so u = .5 + x / 4 and v = .5 - y / 4.
CONTACT = dict(flash=(0.0, 0.0), arc=(0.0, 0.0), pop=(0.0, 0.0), sparks=(-1.40, 0.0), smoke=(-1.30, 0.0))
# The arc's two ends, in bake units: the game stretches the card so they land on the two torn faces.
ARC_ENDS = (-1.62, 1.62)
EDGE = 1.80   # keep every authored mark inside this, so cell borders stay clear (pack_pilots alpha <= 8)


def origin_uv(layer):
    x, y = CONTACT[layer]
    return [.5 + x / route.DOMAIN, .5 - y / route.DOMAIN]


def palette(look):
    d = look['death']
    spark, light, rim = tuple(d['spark']), tuple(d['light']), tuple(d['rim'])
    white = (0.94, 0.97, 1.0)
    deep = tuple(c * k for c, k in zip(rim, (.30, .48, 1.0)))   # deep electric blue sheath
    slate = (0.32, 0.42, 0.54)   # cool slate coolant (Neon look 3139r3)
    ozone = (0.55, 0.72, 0.86)   # pale ionized edge
    return dict(white=white, spark=spark, light=light, rim=rim, deep=deep, slate=slate, ozone=ozone)


def _clamp(x):
    return max(0.0, min(1.0, x))


def _emit(name, rgb, strength):
    """Emission with a coverage knob: (material, colour socket, strength socket, opacity socket)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    glow = nt.nodes.new('ShaderNodeEmission')
    glow.inputs[0].default_value = (*rgb, 1)
    glow.inputs[1].default_value = strength
    mix = nt.nodes.new('ShaderNodeMixShader')
    nt.links.new(nt.nodes.new('ShaderNodeBsdfTransparent').outputs[0], mix.inputs[1])
    nt.links.new(glow.outputs[0], mix.inputs[2])
    opacity = nt.nodes.new('ShaderNodeValue')
    opacity.outputs[0].default_value = 1.0
    nt.links.new(opacity.outputs[0], mix.inputs[0])
    nt.links.new(mix.outputs[0], out.inputs['Surface'])
    return mat, glow.inputs[0], glow.inputs[1], opacity.outputs[0]


def _curve(name, pts, radius, mat, z=0.0):
    """A round tube through 2D points (bevel), lit by its own emission. bevel_factor_* reveal it along its length."""
    data = bpy.data.curves.new(name, 'CURVE')
    data.dimensions = '3D'
    data.bevel_depth = radius
    data.bevel_resolution = 2
    data.use_fill_caps = True
    data.bevel_factor_mapping_start = 'SPLINE'
    data.bevel_factor_mapping_end = 'SPLINE'
    spline = data.splines.new('POLY')
    spline.points.add(len(pts) - 1)
    for p, xy in zip(spline.points, pts):
        p.co = (xy[0], xy[1], z, 1)
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    data.materials.append(mat)
    return obj


def _glow_card(name, rgb, aspect, falloff=((0, 1), (.10, .70), (.26, .18), (.5, 0))):
    """A soft anisotropic glow plane (radial falloff in UV), scaled by pose: the ionized halo, never a round ball."""
    mat, col, gain, alpha = _emit(name, rgb, 1.0)
    nt = mat.node_tree
    tex = nt.nodes.new('ShaderNodeTexCoord')
    dist = nt.nodes.new('ShaderNodeVectorMath')
    dist.operation = 'DISTANCE'
    nt.links.new(tex.outputs['UV'], dist.inputs[0])
    dist.inputs[1].default_value = (.5, .5, 0)
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    ramp.color_ramp.interpolation = 'EASE'
    els = ramp.color_ramp.elements
    # set both ends first: new elements sort by position, so els[1] is no longer the far end after an insert
    for e, (pos, v) in ((els[0], falloff[0]), (els[1], falloff[-1])):
        e.position = pos
        e.color = (v, v, v, 1)
    for pos, v in falloff[1:-1]:
        els.new(pos).color = (v, v, v, 1)
    nt.links.new(dist.outputs['Value'], ramp.inputs[0])
    mul = nt.nodes.new('ShaderNodeMath')
    mul.operation = 'MULTIPLY'
    nt.links.new(alpha, mul.inputs[0])
    nt.links.new(ramp.outputs[0], mul.inputs[1])
    mixer = next(n for n in nt.nodes if n.bl_idname == 'ShaderNodeMixShader')
    nt.links.new(mul.outputs[0], mixer.inputs[0])
    data = bpy.data.meshes.new(name)
    data.from_pydata([(-1, -1, 0), (1, -1, 0), (1, 1, 0), (-1, 1, 0)], [], [(0, 1, 2, 3)])
    uv = data.uv_layers.new()
    for elem, xy in zip(uv.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
        elem.uv = xy
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    data.materials.append(mat)

    def set_(cx, cy, length, bright, show, z=-.02):
        obj.hide_render = show <= .004
        obj.location = (cx, cy, z)
        obj.scale = (max(.002, length), max(.002, length * aspect), 1)
        gain.default_value = bright
        alpha.default_value = _clamp(show)
    return obj, set_


def _bolt_paths(rng, x0, x1, rough, forks, fork_len, sub=0.5, depth=6, spread=0.0, cap=EDGE * .5):
    """A main channel from x0 to x1 along X with branching forks (bake_storm_bolts.jag midpoint displacement),
    clipped inside EDGE. Returns [(points, level)]."""
    main = storm.jag((x0, rng.uniform(-spread, spread)), (x1, rng.uniform(-spread, spread)), depth, rough, rng)
    main = [(x, max(-cap, min(cap, y))) for x, y in main]
    paths = [(main, 0)]
    for k in range(forks):
        i = rng.randint(len(main) // 8, len(main) - len(main) // 6)
        a, b = main[max(i - 1, 0)], main[min(i + 1, len(main) - 1)]
        ang = math.atan2(b[1] - a[1], b[0] - a[0]) + (1 if k % 2 == 0 else -1) * rng.uniform(.45, 1.05)
        ln = rng.uniform(*fork_len)
        end = (main[i][0] + math.cos(ang) * ln, main[i][1] + math.sin(ang) * ln)
        fork = [(max(-EDGE, min(EDGE, x)), max(-EDGE, min(EDGE, y))) for x, y in storm.jag(main[i], end, 4, rough * 1.15, rng)]
        paths.append((fork, 1))
        if rng.random() < sub and len(fork) > 6:
            j = rng.randint(len(fork) // 3, len(fork) - 2)
            a2 = ang + rng.choice((-1, 1)) * rng.uniform(.5, .9)
            l2 = ln * rng.uniform(.30, .55)
            e2 = (fork[j][0] + math.cos(a2) * l2, fork[j][1] + math.sin(a2) * l2)
            paths.append(([(max(-EDGE, min(EDGE, x)), max(-EDGE, min(EDGE, y)))
                           for x, y in storm.jag(fork[j], e2, 3, rough * 1.2, rng)], 2))
    return paths


def _wire(name, paths, pal, core_r, sheath_r):
    """Each path as a hot white core tube inside a wider deep-blue sheath. Returns [(core, sheath, level, sockets)]."""
    out = []
    for i, (pts, level) in enumerate(paths):
        k = (1.0, .62, .40)[level]
        cm, cc, cg, ca = _emit(f'{name} core {i}', pal['white'], 6.0)
        sm, sc_, sg, sa = _emit(f'{name} sheath {i}', pal['spark'], 2.0)
        core = _curve(f'{name} core {i}', pts, core_r * k, cm, .01)
        sheath = _curve(f'{name} sheath {i}', pts, sheath_r * k, sm, 0)
        out.append((core, sheath, level, (cg, ca, sg, sa)))
    return out


def _show_wire(wire, reveal, bright, alpha, lit=1.0):
    for core, sheath, level, (cg, ca, sg, sa) in wire:
        b = bright * (1.0, .78, .55)[level] * lit
        for obj in (core, sheath):
            obj.data.bevel_factor_end = _clamp(reveal)
            obj.hide_render = alpha <= .004 or b <= .01 or reveal <= .001
        cg.default_value = 6.5 * b
        sg.default_value = 1.6 * b
        ca.default_value = _clamp(alpha)
        sa.default_value = _clamp(alpha * .72)


def flash(look, rng):
    """The split's capacitor discharge: 4 multi-strand busbar filaments lying along the tear (+X), inside the parting
    beam, with a tight deep-blue ionized halo stretched along it. Strike, flicker, two re-strikes, out."""
    pal = palette(look)
    strands = []
    for s in range(4):
        half = rng.uniform(1.25, 1.62)
        paths = _bolt_paths(rng, -half, half, .07, 3 + s % 2, (.16, .38), sub=.35, depth=6, spread=.10, cap=.26)
        strands.append(_wire(f'Busbar strand {s}', paths, pal, .010, .032))
    halo, set_halo = _glow_card('Ionized halo', pal['deep'], .16)
    hot, set_hot = _glow_card('Discharge core', pal['light'], .10, ((0, 1), (.08, .85), (.2, .25), (.5, 0)))
    objects = [o for w in strands for c, sh, _, _ in w for o in (c, sh)] + [halo, hot]
    beats = [(0.0, 1.0), (.09, .80), (.17, .62)]   # strike and two re-strikes (seconds, strength)
    life = LIFE['flash']

    def pose(t):
        k = t / life
        level = 0.0
        for at, power in beats:
            dt = t - at
            if dt >= 0:
                level = max(level, power * math.exp(-dt / .035))
        fade = (1 - _clamp(k)) ** 1.4
        for i, w in enumerate(strands):
            flick = .55 + .45 * abs(math.sin(i * 2.1 + t * 71))
            _show_wire(w, 1.0 if t > .012 else t / .012, max(level, .18 * fade) * flick, fade * 1.1)
        set_halo(0, 0, 1.75, 1.4 * (level + .25 * fade), fade * .85)
        set_hot(0, 0, 1.25, 4.0 * level, _clamp(level * 1.3))
    return objects, pose


def arc(look, rng):
    """One busbar arc across the gap, end to end along +X (ARC_ENDS): stepped leader, bright return stroke, a re-strike
    down a shifted channel, then the channel breaks into cooling beads."""
    pal = palette(look)
    paths = _bolt_paths(rng, ARC_ENDS[0], ARC_ENDS[1], .115, 5, (.22, .55), sub=.6, depth=7, cap=.30)
    first = _wire('Busbar arc', paths, pal, .011, .036)
    shifted = [([(x + rng.gauss(0, .012), y + .02 * math.sin(i * .4)) for i, (x, y) in enumerate(pts)], lv)
               for pts, lv in paths[:3]]
    second = _wire('Busbar re-strike', shifted, pal, .009, .030)
    halo, set_halo = _glow_card('Arc ionization', pal['deep'], .09)
    objects = [o for w in (first, second) for c, sh, _, _ in w for o in (c, sh)] + [halo]
    life = LIFE['arc']

    def pose(t):
        k = t / life
        lead = _clamp(t / (.22 * life))
        stroke = math.exp(-max(0, k - .22) / .10) if k >= .22 else .35
        restrike = math.exp(-max(0, k - .55) / .07) if k >= .55 else 0
        bead = .5 + .5 * math.sin(t * 160)
        cool = (1 - _clamp((k - .62) / .38)) if k > .62 else 1
        _show_wire(first, lead, max(stroke, .30 * cool * bead), cool)
        _show_wire(second, 1.0, restrike, _clamp(restrike * 1.4))
        set_halo(0, 0, 1.7, 1.1 * max(stroke, restrike), _clamp(max(stroke, restrike)) * .8)
    return objects, pose


def pop(look, rng):
    """A compact capacitor blowout: a tight anisotropic flash core, 4 micro-arcs jumping a panel joint and a tight ring
    of hot chips. No smoke puff."""
    pal = palette(look)
    hot, set_hot = _glow_card('Pop core', pal['light'], .34, ((0, 1), (.08, .9), (.22, .2), (.5, 0)))
    halo, set_halo = _glow_card('Pop halo', pal['deep'], .45)
    micro = []
    for m in range(4):
        ang = rng.uniform(-.5, .5) + (0 if m % 2 == 0 else math.pi)
        ln = rng.uniform(.38, .62)
        x0, y0 = rng.uniform(-.12, .12), rng.uniform(-.14, .14)
        paths = _bolt_paths(rng, 0, ln, .16, 1, (.08, .16), sub=0, depth=4)
        ca, sa = math.cos(ang), math.sin(ang)
        paths = [([(x0 + x * ca - y * sa, y0 + x * sa + y * ca) for x, y in pts], lv) for pts, lv in paths]
        micro.append((_wire(f'Micro arc {m}', paths, pal, .007, .022), rng.uniform(0, .05)))
    chips = []
    for c in range(14):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1, location=(0, 0, .02))
        obj = bpy.context.object
        obj.name = f'Pop chip {c:02d}'
        mat, col, gain, alpha = _emit(obj.name, pal['white'], 4)
        obj.data.materials.append(mat)
        ang = math.tau * c / 14 + rng.uniform(-.2, .2)
        chips.append((obj, col, gain, alpha, Vector((math.cos(ang), math.sin(ang), 0)), rng.uniform(.55, 1.05),
                      rng.uniform(.012, .022)))
    objects = [hot, halo] + [o for w, _ in micro for c, sh, _, _ in w for o in (c, sh)] + [c[0] for c in chips]
    life = LIFE['pop']

    def pose(t):
        k = t / life
        burst = math.exp(-k / .16)
        set_hot(0, 0, .55 + .25 * _clamp(k * 3), 5.0 * burst, _clamp(burst * 1.5))
        set_halo(0, 0, .95, 1.2 * burst, _clamp(burst) * .7)
        for w, lag in micro:
            dk = (t - lag) / life
            s = math.exp(-max(dk, 0) / .14) if dk >= 0 else 0
            _show_wire(w, _clamp(dk * 9), s * (.6 + .4 * abs(math.sin(t * 90 + lag * 50))), _clamp(s * 1.3))
        for obj, col, gain, alpha, ray, reach, rad in chips:
            u = _clamp(k)
            d = reach * (1 - (1 - u) ** 2.4)
            obj.location = ray * d + Vector((0, 0, .02))
            r = rad * (1 - .7 * u)
            obj.scale = (r * 1.8, r, r)
            obj.rotation_euler.z = math.atan2(ray.y, ray.x)
            col.default_value = (*[a * (1 - u) + b * u for a, b in zip(pal['white'], pal['rim'])], 1)
            gain.default_value = 5.0 * (1 - u) ** 1.3 + .3
            alpha.default_value = _clamp(1.4 * (1 - u))
            obj.hide_render = u >= .98
    return objects, pose


def sparks(look, rng):
    """Arc sparks and sheared-conduit glints thrown along +X from CONTACT['sparks']: curved white-hot threads cooling to
    electric cyan (each a short bright segment running along its own bent path), and faceted chips that catch the key
    light and twinkle as they spin."""
    pal = palette(look)
    cx, cy = CONTACT['sparks']
    threads = []
    for i in range(34):
        ang = rng.gauss(0, .42)
        reach = rng.uniform(1.4, 3.0) * (1.0 if i % 5 else .7)
        bend = rng.choice((-1, 1)) * rng.uniform(.35, .9)
        pts = []
        for j in range(13):
            u = j / 12
            d = reach * (1 - (1 - u) ** 1.7)
            x = cx + d * math.cos(ang) - bend * d * d * .55 * math.sin(ang)
            y = cy + d * math.sin(ang) + bend * d * d * .55 * math.cos(ang)
            pts.append((max(-EDGE, min(EDGE, x)), max(-EDGE, min(EDGE, y))))
        mat, col, gain, alpha = _emit(f'Spark thread {i:02d}', pal['white'], 5)
        obj = _curve(f'Spark thread {i:02d}', pts, rng.uniform(.006, .011), mat, .02)
        threads.append((obj, col, gain, alpha, rng.uniform(0, .10), rng.uniform(.30, .52), rng.uniform(.09, .16)))
    glints = []
    for i in range(16):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1, location=(cx, cy, .03))
        obj = bpy.context.object
        obj.name = f'Conduit glint {i:02d}'
        for v in obj.data.vertices:
            v.co *= 1 + rng.uniform(-.35, .35)
        mat = bpy.data.materials.new(obj.name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes['Principled BSDF']
        bsdf.inputs['Base Color'].default_value = (.55, .62, .70, 1)
        bsdf.inputs['Metallic'].default_value = 1.0
        bsdf.inputs['Roughness'].default_value = .18
        bsdf.inputs['Emission Color'].default_value = (*pal['spark'], 1)
        obj.data.materials.append(mat)
        ang = rng.gauss(0, .5)
        glints.append((obj, bsdf, Vector((math.cos(ang), math.sin(ang), 0)), rng.uniform(.8, 2.1),
                       rng.uniform(.018, .032), rng.uniform(0, .08), Vector((rng.uniform(-9, 9), rng.uniform(-9, 9),
                                                                              rng.uniform(-9, 9)))))
    objects = [t[0] for t in threads] + [g[0] for g in glints]
    life = LIFE['sparks']

    def pose(t):
        for obj, col, gain, alpha, lag, span, tail in threads:
            u = (t - lag) / (span * life / .55) if t >= lag else -1
            obj.hide_render = u < 0 or u > 1
            if obj.hide_render:
                continue
            head = 1 - (1 - _clamp(u)) ** 1.6
            obj.data.bevel_factor_end = max(head, .02)
            obj.data.bevel_factor_start = max(0.0, head - tail * (1 - .6 * u))
            col.default_value = (*[a * (1 - u) + b * u for a, b in zip(pal['white'], pal['spark'])], 1)
            gain.default_value = 7.0 * (1 - u) ** 1.2 + .4
            alpha.default_value = _clamp(1.6 * (1 - u))
        for obj, bsdf, ray, reach, rad, lag, spin in glints:
            u = _clamp((t - lag) / life)
            obj.hide_render = t < lag or u >= .99
            d = reach * (1 - (1 - u) ** 2.2)
            obj.location = Vector((cx, cy, .03)) + ray * d
            shrink = 1 - _clamp((u - .7) / .3)   # chips cool and drop out by the end of the life
            obj.scale = (rad * shrink, rad * .7 * shrink, rad * .5 * shrink)
            obj.hide_render = obj.hide_render or shrink <= .02
            obj.rotation_euler = spin * t
            twinkle = max(0.0, math.sin(t * 55 + lag * 90)) ** 6
            bsdf.inputs['Emission Strength'].default_value = 3.5 * (1 - u) * (.25 + .75 * twinkle)
    return objects, pose


def smoke(sc, look, rng, folder, cpu, phase, inputs, gas_cache):
    """Coolant and ozone venting from the torn faces along +X: a zero-gravity Mantaflow jet from several pressurized
    sources, cool slate in the dense core thinning to pale ionized blue at the edges. No fire, no soot."""
    pal = palette(look)
    res = 48 if cpu else 96
    cache = folder / 'gas'
    sc.use_gravity = False
    cx, cy = CONTACT['smoke']
    if phase == 'sim':
        gas_cache.begin(cache)
    if phase != 'render':
        dom, ds = route.domain('Coolant and ozone vent', res, cache, dissolve=14 if cpu else 22, vorticity=.62,
                               noise=not cpu)
        for i, dy in enumerate((-.16, -.05, .07, .17)):
            pos = (cx + .03 * i, cy + dy, .02)
            src = route.lumpy(rng.uniform(.07, .11), pos, rng, amount=.30)
            src.scale = (1.0, 1.25, .7)
            reach = rng.uniform(.30, .55)
            for f in range(1, 7):
                push = reach * (1 - (1 - (f - 1) / 5) ** 1.5)
                src.location = Vector(pos) + Vector((push, dy * .6 * push, 0))
                src.keyframe_insert('location', frame=f)
            fs = route.flow(src, 'SMOKE', .70, .14, coord=(rng.uniform(1.6, 2.4), dy * .8, rng.uniform(-.05, .05)), on=6)
            fs.subframes = 4
            fs.velocity_factor = .4
            src.hide_render = True
    if phase == 'render':
        dom, elapsed = gas_cache.load(folder, cache, inputs)
    else:
        from contextlib import chdir
        sc.frame_set(1)
        with chdir(folder):
            elapsed = route.bake(dom)
        if not ds.has_cache_baked_data:
            raise RuntimeError('Mantaflow data did not bake')
        if phase == 'sim':
            gas_cache.save(folder, cache, dom, ds, inputs, elapsed)
            return None, None
    route.smoke_material(dom, colour=tuple(a * .7 + b * .3 for a, b in zip(pal['slate'], pal['ozone'])),
                         density=look['death']['smoke'] * 22, soft_bounds=True, glow=.18)
    return ([dom], lambda t: None), dict(solver='Mantaflow CPU', grid=res, noise=not cpu, gravity=[0, 0, 0],
                                         seconds=round(elapsed, 2), source_count=4, normal_card=[1, 0, 0])
