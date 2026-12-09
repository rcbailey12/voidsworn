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
ARC_VARIANTS = 4
ARC_FRAMES_PER_VARIANT = 4
EDGE = 1.80   # keep every authored mark inside this, so cell borders stay clear (pack_pilots alpha <= 8)


def origin_uv(layer):
    x, y = CONTACT[layer]
    return [.5 + x / route.DOMAIN, .5 - y / route.DOMAIN]


def palette(look):
    d = look['death']
    spark, light, rim = tuple(d['spark']), tuple(d['light']), tuple(d['rim'])
    white = (0.92, 0.97, 1.0)
    deep = tuple(c * k for c, k in zip(rim, (.28, .48, 1.0)))   # deep electric blue sheath
    scorch = tuple(look['wound']['scorch_col'])                 # faction_looks.json dark steel-slate
    # Meridian's own cold coolant/ozone value: dark steel-slate with a cool blue bias, distinct from flash cyan and
    # never flat chalk white (Ryan Dec 8 "one note" brief in 3376).
    coolant = (scorch[0] * .78, scorch[1] * .90, scorch[2] * 1.05)
    return dict(white=white, spark=spark, light=light, rim=rim, deep=deep, coolant=coolant)


def _clamp(x):
    return max(0.0, min(1.0, x))


def _lerp3(a, b, t):
    u = _clamp(t)
    return tuple(x * (1.0 - u) + y * u for x, y in zip(a, b))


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


def _curve(name, pts, radius, mat, z=0.0, radii=None):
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
    for idx, (p, xy) in enumerate(zip(spline.points, pts)):
        p.co = (xy[0], xy[1], z, 1)
        if radii is not None:
            p.radius = radii[idx]
    obj = bpy.data.objects.new(name, data)
    bpy.context.scene.collection.objects.link(obj)
    data.materials.append(mat)
    return obj


def _glow_card(name, rgb, aspect, falloff=((0, 1), (.10, .68), (.26, .16), (.46, 0))):
    """A soft anisotropic glow plane (radial falloff in UV reaching 0 before the quad edge), scaled by pose."""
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
    """Each path as a hot white-cyan core tube inside a wider saturated deep-blue sheath.
    Returns [(core, sheath, level, sockets, base_pts)]."""
    out = []
    for i, (pts, level) in enumerate(paths):
        k = (1.0, .62, .40)[level]
        cm, cc, cg, ca = _emit(f'{name} core {i}', pal['white'], 2.4)
        # Use deep electric blue for the sheath so AgX/Standard preserves rich blue color instead of clipping grey-white.
        sm, sc_, sg, sa = _emit(f'{name} sheath {i}', pal['deep'], 1.4)
        core = _curve(f'{name} core {i}', pts, core_r * k, cm, .01)
        sheath = _curve(f'{name} sheath {i}', pts, sheath_r * k, sm, 0)
        out.append((core, sheath, level, (cg, ca, sg, sa), list(pts)))
    return out


def _jitter_wire(wire, t, phase, amp, pin_ends=True):
    """Evolve spline interior vertices per frame so filaments crackle organically instead of freezing one static mesh."""
    lim = EDGE - 0.04
    for idx_w, (core, sheath, level, _, base_pts) in enumerate(wire):
        n = len(base_pts)
        if n < 3:
            continue
        k_amp = amp * (1.0, .75, .55)[level]
        c_pts = core.data.splines[0].points
        s_pts = sheath.data.splines[0].points
        for i, (bx, by) in enumerate(base_pts):
            u = i / (n - 1)
            env = math.sin(math.pi * u) if (pin_ends and level == 0) else (u if level > 0 else 1.0)
            p1 = phase + idx_w * 1.7 + i * 0.9 + t * 52.0
            p2 = phase * 1.9 + idx_w * 2.3 + i * 1.6 - t * 83.0
            dx = k_amp * env * (0.45 * math.sin(p1) + 0.30 * math.cos(p2))
            dy = k_amp * env * (0.70 * math.cos(p1 * 1.13) + 0.45 * math.sin(p2 * 0.87))
            nx = max(-lim, min(lim, bx + dx))
            ny = max(-lim, min(lim, by + dy))
            c_pts[i].co = (nx, ny, 0.01, 1.0)
            s_pts[i].co = (nx, ny, 0.0, 1.0)


def _show_wire(wire, reveal, bright, alpha, lit=1.0):
    for core, sheath, level, (cg, ca, sg, sa), _ in wire:
        b = bright * (1.0, .78, .55)[level] * lit
        # Tie coverage directly to brightness and keep emission above a luminous floor so fading wires thin out
        # cleanly in vivid electric blue instead of baking into opaque dark charcoal tubes.
        cov = _clamp(alpha * _clamp(b * 1.65))
        for obj in (core, sheath):
            obj.data.bevel_factor_end = _clamp(reveal)
            obj.hide_render = cov <= .006 or b <= .015 or reveal <= .001
        cg.default_value = 1.15 + 1.85 * _clamp(b)
        sg.default_value = 0.80 + 0.95 * _clamp(b)
        ca.default_value = cov
        sa.default_value = _clamp(cov * .80)


def flash(look, rng):
    """The split's capacitor discharge: 4 multi-strand busbar filaments plus 2 short branching streamers lying along
    the tear (+X), inside the parting beam, with a deep-blue ionized halo. Live branching strike from frame 0."""
    pal = palette(look)
    strands = []
    for s in range(4):
        half = rng.uniform(1.25, 1.58)
        paths = _bolt_paths(rng, -half, half, .085, 3 + s % 2, (.18, .42), sub=.40, depth=6, spread=.10, cap=.28)
        strands.append(_wire(f'Busbar strand {s}', paths, pal, .008, .028))
    for s in range(2):
        half = rng.uniform(0.55, 0.95)
        paths = _bolt_paths(rng, -half, half, .13, 2, (.16, .34), sub=.30, depth=5, spread=.14, cap=.34)
        strands.append(_wire(f'Corona streamer {s}', paths, pal, .006, .022))
    halo, set_halo = _glow_card('Ionized halo', pal['deep'], .15)
    hot, set_hot = _glow_card('Discharge core', pal['light'], .085, ((0, 1), (.08, .80), (.20, .20), (.45, 0)))
    objects = [o for w in strands for c, sh, _, _, _ in w for o in (c, sh)] + [halo, hot]
    beats = [(0.0, 1.0), (.10, .82), (.20, .58)]   # strike and two re-strikes (seconds, strength)
    life = LIFE['flash']

    def pose(t):
        k = _clamp(t / life)
        level = 0.0
        for at, power in beats:
            dt = t - at
            if dt >= 0:
                level = max(level, power * math.exp(-dt / .042))
        fade = max(0.08, (1.0 - k) ** 1.35)
        for i, w in enumerate(strands):
            _jitter_wire(w, t, i * 1.9, 0.032 * (0.7 + 0.6 * k), pin_ends=False)
            flick = .68 + .32 * abs(math.sin(i * 2.1 + t * 65.0))
            # All primary strands strike immediately on frame 0 so f00 is never a bare analytical oval.
            w_power = max(level, .24 * fade) * flick * (1.0 if i < 4 else (1.0 - _clamp(k * 1.4)))
            _show_wire(w, 1.0, w_power, fade * 1.05)
        set_halo(0, 0, 1.65, 1.25 * (level + .20 * fade), _clamp(fade * .78), z=-.03)
        set_hot(0, 0, 1.05, 2.8 * level, _clamp(level * .95), z=-.01)
    return objects, pose


def _emit_tapered(name, root_rgb, tip_rgb, strength, power_bright=1.20, bright_floor=0.26,
                  power_alpha=0.95, alpha_floor=0.18, corona_power=None):
    """Emissive shader for a beveled spline whose colour, brightness and opacity fall smoothly along its own
    arc-length UV.x / rev from hot root (0) to fine tip (1). Optional corona_power multiplies by front-face
    abs(N.z)^corona_power so curved ionization glow hugs the bolt geometry with zero straight cards (RULEBOOK 6.9a)."""
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    glow = nt.nodes.new('ShaderNodeEmission')
    mix = nt.nodes.new('ShaderNodeMixShader')
    nt.links.new(nt.nodes.new('ShaderNodeBsdfTransparent').outputs[0], mix.inputs[1])
    nt.links.new(glow.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs['Surface'])

    # w_u = clamp(UV.x / max(rev, 0.05), 0, 1): 0 at root, 1 at active tip (both partial leader and full bolt).
    tex = nt.nodes.new('ShaderNodeTexCoord')
    sep_uv = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(tex.outputs['UV'], sep_uv.inputs[0])
    rev_node = nt.nodes.new('ShaderNodeValue')
    rev_node.outputs[0].default_value = 1.0
    rev_safe = nt.nodes.new('ShaderNodeMath')
    rev_safe.operation = 'MAXIMUM'
    rev_safe.inputs[1].default_value = 0.05
    nt.links.new(rev_node.outputs[0], rev_safe.inputs[0])
    w_u = nt.nodes.new('ShaderNodeMath')
    w_u.operation = 'DIVIDE'
    w_u.use_clamp = True
    nt.links.new(sep_uv.outputs['X'], w_u.inputs[0])
    nt.links.new(rev_safe.outputs[0], w_u.inputs[1])

    inv_u = nt.nodes.new('ShaderNodeMath')
    inv_u.operation = 'SUBTRACT'
    inv_u.use_clamp = True
    inv_u.inputs[0].default_value = 1.0
    nt.links.new(w_u.outputs[0], inv_u.inputs[1])

    # Colour ramp from hot root to cooler electric tip.
    col_ramp = nt.nodes.new('ShaderNodeValToRGB')
    col_ramp.color_ramp.interpolation = 'LINEAR'
    els = col_ramp.color_ramp.elements
    els[0].position = 0.0
    els[0].color = (*root_rgb, 1.0)
    els[1].position = 1.0
    els[1].color = (*tip_rgb, 1.0)
    nt.links.new(w_u.outputs[0], col_ramp.inputs[0])
    nt.links.new(col_ramp.outputs[0], glow.inputs['Color'])

    # Brightness falloff along path: gain * (bright_floor + (1 - bright_floor) * (1 - w_u)^power_bright).
    gain_node = nt.nodes.new('ShaderNodeValue')
    gain_node.outputs[0].default_value = strength
    b_pow = nt.nodes.new('ShaderNodeMath')
    b_pow.operation = 'POWER'
    b_pow.inputs[1].default_value = power_bright
    nt.links.new(inv_u.outputs[0], b_pow.inputs[0])
    b_scale = nt.nodes.new('ShaderNodeMath')
    b_scale.operation = 'MULTIPLY_ADD'
    b_scale.inputs[1].default_value = 1.0 - bright_floor
    b_scale.inputs[2].default_value = bright_floor
    nt.links.new(b_pow.outputs[0], b_scale.inputs[0])
    b_final = nt.nodes.new('ShaderNodeMath')
    b_final.operation = 'MULTIPLY'
    nt.links.new(gain_node.outputs[0], b_final.inputs[0])
    nt.links.new(b_scale.outputs[0], b_final.inputs[1])
    nt.links.new(b_final.outputs[0], glow.inputs['Strength'])

    # Opacity falloff along path: opacity * (alpha_floor + (1 - alpha_floor) * (1 - w_u)^power_alpha).
    op_node = nt.nodes.new('ShaderNodeValue')
    op_node.outputs[0].default_value = 1.0
    a_pow = nt.nodes.new('ShaderNodeMath')
    a_pow.operation = 'POWER'
    a_pow.inputs[1].default_value = power_alpha
    nt.links.new(inv_u.outputs[0], a_pow.inputs[0])
    a_scale = nt.nodes.new('ShaderNodeMath')
    a_scale.operation = 'MULTIPLY_ADD'
    a_scale.inputs[1].default_value = 1.0 - alpha_floor
    a_scale.inputs[2].default_value = alpha_floor
    nt.links.new(a_pow.outputs[0], a_scale.inputs[0])
    a_path = nt.nodes.new('ShaderNodeMath')
    a_path.operation = 'MULTIPLY'
    nt.links.new(op_node.outputs[0], a_path.inputs[0])
    nt.links.new(a_scale.outputs[0], a_path.inputs[1])

    if corona_power is not None:
        geo = nt.nodes.new('ShaderNodeNewGeometry')
        sep_n = nt.nodes.new('ShaderNodeSeparateXYZ')
        nt.links.new(geo.outputs['Normal'], sep_n.inputs[0])
        ab = nt.nodes.new('ShaderNodeMath')
        ab.operation = 'ABSOLUTE'
        nt.links.new(sep_n.outputs['Z'], ab.inputs[0])
        pw = nt.nodes.new('ShaderNodeMath')
        pw.operation = 'POWER'
        pw.inputs[1].default_value = corona_power
        nt.links.new(ab.outputs[0], pw.inputs[0])
        front = nt.nodes.new('ShaderNodeMath')
        front.operation = 'SUBTRACT'
        front.inputs[0].default_value = 1.0
        nt.links.new(geo.outputs['Backfacing'], front.inputs[1])
        shaped = nt.nodes.new('ShaderNodeMath')
        shaped.operation = 'MULTIPLY'
        nt.links.new(pw.outputs[0], shaped.inputs[0])
        nt.links.new(front.outputs[0], shaped.inputs[1])
        a_out = nt.nodes.new('ShaderNodeMath')
        a_out.operation = 'MULTIPLY'
        nt.links.new(a_path.outputs[0], a_out.inputs[0])
        nt.links.new(shaped.outputs[0], a_out.inputs[1])
        nt.links.new(a_out.outputs[0], mix.inputs[0])
    else:
        nt.links.new(a_path.outputs[0], mix.inputs[0])
    return mat, gain_node.outputs[0], op_node.outputs[0], rev_node.outputs[0]


def _arc_lengths(pts):
    """Normalized cumulative arc-length fractions in [0, 1] along a 2D polyline (matches Blender SPLINE bevel mapping)."""
    s = [0.0]
    for a, b in zip(pts, pts[1:]):
        s.append(s[-1] + math.hypot(b[0] - a[0], b[1] - a[1]))
    total = s[-1]
    if total <= 1e-8:
        return [0.0] * len(pts)
    return [v / total for v in s]


def _arc_paths(rng, x0, x1, rough, forks, fork_len, sub=0.5, depth=7, cap=EDGE * .5,
               arch=0.0, wave=0.0, twin_fork=False):
    """A main channel from x0 (hot root) to x1 (fine tip) along +X with parent-linked forks and sub-forks clipped
    inside EDGE. Each entry carries (pts, level, parent, parent_v) so forks stay attached during jitter and reveal
    only after the parent leader passes parent_v (issue 3139 runs 7-8)."""
    main = storm.jag((x0, 0.0), (x1, 0.0), depth, rough, rng)
    n_main = len(main)
    shaped = []
    for idx, (x, y) in enumerate(main):
        u = idx / max(n_main - 1, 1)
        bias = arch * math.sin(math.pi * u) + wave * math.sin(math.tau * u)
        shaped.append((x, max(-cap, min(cap, y + bias))))
    main = shaped
    paths = [dict(pts=main, level=0, parent=-1, parent_v=0)]
    for k in range(forks):
        if k == 0:
            # First fork branches early so leader frame (phase 0) already carries a connected branch off the live leader.
            i = rng.randint(max(3, n_main // 10), max(5, n_main // 4))
        elif twin_fork and k == 1:
            i = rng.randint(int(n_main * 0.22), int(n_main * 0.32))
        else:
            frac_lo = 0.16 + 0.56 * (k / max(forks, 1))
            frac_hi = min(0.78, frac_lo + 0.14)
            i = rng.randint(int(n_main * frac_lo), max(int(n_main * frac_lo) + 1, int(n_main * frac_hi)))
        a, b = main[max(i - 1, 0)], main[min(i + 1, n_main - 1)]
        side = 1 if k % 2 == 0 else -1
        if twin_fork and k == 1:
            ang = math.atan2(b[1] - a[1], b[0] - a[0]) - rng.uniform(.46, .64)
            ln = rng.uniform(1.05, 1.32)
        else:
            ang = math.atan2(b[1] - a[1], b[0] - a[0]) + side * rng.uniform(.46, 1.02)
            frac_i = i / max(n_main - 1, 1)
            ln = rng.uniform(*fork_len) * (1.0 - 0.25 * frac_i)
        end = (main[i][0] + math.cos(ang) * ln, main[i][1] + math.sin(ang) * ln)
        fork = [(max(-EDGE, min(EDGE, x)), max(-EDGE, min(EDGE, y))) for x, y in storm.jag(main[i], end, 4, rough * 1.12, rng)]
        fork[0] = main[i]
        fork_idx = len(paths)
        paths.append(dict(pts=fork, level=1, parent=0, parent_v=i))
        if rng.random() < sub and len(fork) > 6:
            j = rng.randint(len(fork) // 4, len(fork) - 3)
            a2 = ang + rng.choice((-1, 1)) * rng.uniform(.42, .85)
            l2 = ln * rng.uniform(.28, .50)
            e2 = (fork[j][0] + math.cos(a2) * l2, fork[j][1] + math.sin(a2) * l2)
            sub_pts = [(max(-EDGE, min(EDGE, x)), max(-EDGE, min(EDGE, y)))
                       for x, y in storm.jag(fork[j], e2, 3, rough * 1.18, rng)]
            sub_pts[0] = fork[j]
            paths.append(dict(pts=sub_pts, level=2, parent=fork_idx, parent_v=j))
    return paths


def _arc_wire(name, paths, pal, core_r, sheath_r, corona_r, z_band=(0.04, 0.00, -0.15)):
    """Each arc path as a hot white-cyan core, deep electric-blue sheath, and wider curved ionization corona
    in disjoint Z bands. All three layers taper in colour, brightness, opacity and radius from hot root to fine tip
    (never a straight _glow_card, never a uniform tube)."""
    zc, zs, zr = z_band
    out = []
    for i, entry in enumerate(paths):
        pts, level = entry['pts'], entry['level']
        # Core cools from white-hot root to electric cyan tip; sheath & corona stay saturated deep electric blue.
        core_root = pal['white'] if level <= 1 else pal['spark']
        core_tip = pal['spark'] if level == 0 else pal['rim']
        cm, cg, ca, cr = _emit_tapered(f'{name} core {i}', core_root, core_tip, 2.6,
                                       power_bright=1.05, bright_floor=0.34, power_alpha=0.72, alpha_floor=0.34)
        sm, sg, sa, sr = _emit_tapered(f'{name} sheath {i}', pal['deep'], pal['deep'], 1.45,
                                       power_bright=1.10, bright_floor=0.32, power_alpha=0.82, alpha_floor=0.30)
        rm, rg, ra, rr = _emit_tapered(f'{name} corona {i}', pal['deep'], pal['deep'], 1.15,
                                       power_bright=1.20, bright_floor=0.22, power_alpha=1.15, alpha_floor=0.16,
                                       corona_power=2.8)
        # Keep uniform base bevel_depth on curves; _show_arc_wire assigns exact hierarchical tapered radii per vertex
        # so every fork starts strictly thinner than its parent at the exact branch vertex.
        core = _curve(f'{name} core {i}', pts, core_r, cm, zc)
        sheath = _curve(f'{name} sheath {i}', pts, sheath_r, sm, zs)
        sheath.data.bevel_resolution = 3
        corona = _curve(f'{name} corona {i}', pts, corona_r, rm, zr)
        corona.data.bevel_resolution = 6
        corona.data.use_fill_caps = False
        out.append(dict(core=core, sheath=sheath, corona=corona, level=level,
                        parent=entry['parent'], parent_v=entry['parent_v'],
                        z_band=z_band, sockets=(cg, ca, cr, sg, sa, sr, rg, ra, rr), base_pts=list(pts)))
    return out


def _hide_arc_wire(wire):
    for item in wire:
        for obj in (item['core'], item['sheath'], item['corona']):
            obj.hide_render = True


def _jitter_arc_wire(wire, t, phase, amp, pin_ends=True):
    """Evolve arc spline vertices per frame while keeping every fork and sub-fork root locked onto its parent's
    live vertex position (zero detached fork dots on any frame)."""
    lim = EDGE - 0.04
    deltas = []
    live_pts = []
    for idx_w, item in enumerate(wire):
        base_pts = item['base_pts']
        level = item['level']
        zc, zs, zr = item['z_band']
        n = len(base_pts)
        k_amp = amp * (1.0, .72, .52)[level]
        c_pts = item['core'].data.splines[0].points
        s_pts = item['sheath'].data.splines[0].points
        r_pts = item['corona'].data.splines[0].points
        if level > 0:
            pdx, pdy = deltas[item['parent']][item['parent_v']]
            root_xy = live_pts[item['parent']][item['parent_v']]
        else:
            pdx, pdy, root_xy = 0.0, 0.0, None
        cur_deltas = []
        cur_live = []
        for i, (bx, by) in enumerate(base_pts):
            if level > 0 and i == 0:
                nx, ny = root_xy
            else:
                u = i / max(n - 1, 1)
                env = math.sin(math.pi * u) if (pin_ends and level == 0) else (u if level > 0 else 1.0)
                p1 = phase + idx_w * 1.7 + i * 0.9 + t * 52.0
                p2 = phase * 1.9 + idx_w * 2.3 + i * 1.6 - t * 83.0
                dx = pdx + k_amp * env * (0.45 * math.sin(p1) + 0.30 * math.cos(p2))
                dy = pdy + k_amp * env * (0.70 * math.cos(p1 * 1.13) + 0.45 * math.sin(p2 * 0.87))
                nx = max(-lim, min(lim, bx + dx))
                ny = max(-lim, min(lim, by + dy))
            cur_deltas.append((nx - bx, ny - by))
            cur_live.append((nx, ny))
            c_pts[i].co = (nx, ny, zc, 1.0)
            s_pts[i].co = (nx, ny, zs, 1.0)
            r_pts[i].co = (nx, ny, zr, 1.0)
        deltas.append(cur_deltas)
        live_pts.append(cur_live)
    return live_pts


def _show_arc_wire(wire, live_pts, lead, bright, alpha, lit=1.0, radius_scale=1.0):
    """Reveal the main arc by `lead` and gate every fork/sub-fork strictly behind when its parent's live arc-length
    passes the branch vertex. Tapers both width (vertex radii) and brightness (hierarchical child attenuation plus
    shader UV.x / rev falloff) from hot root to razor-fine tip; every fork starts strictly thinner than its parent
    at the exact branch point."""
    arc_u = [_arc_lengths(pts) for pts in live_pts]
    reveals = []
    live_radii = []   # per wire: (core_radii, sheath_radii, corona_radii)
    live_bright = []  # per wire: per-vertex effective brightness for child inheritance
    margin = 0.015
    for idx_w, item in enumerate(wire):
        level = item['level']
        u_list = arc_u[idx_w]
        if level == 0:
            rev = _clamp(lead)
            p_cr = p_sr = p_rr = 1.0
            b_root = bright * lit
        else:
            p_idx = item['parent']
            p_v = item['parent_v']
            p_rev = reveals[p_idx]
            b_u = arc_u[p_idx][p_v]
            gate = b_u + margin
            if p_rev <= gate:
                rev = 0.0
            else:
                span = min(0.28 if level == 1 else 0.36, max(0.08, 1.0 - gate))
                rev = _clamp((p_rev - gate) / span)
            p_cr = live_radii[p_idx][0][p_v]
            p_sr = live_radii[p_idx][1][p_v]
            p_rr = live_radii[p_idx][2][p_v]
            b_root = live_bright[p_idx][p_v] * (0.86 if level == 1 else 0.78)
        reveals.append(rev)
        child_k = 1.0 if level == 0 else (0.62 if level == 1 else 0.58)
        c_list, s_list, r_list, b_list = [], [], [], []
        inv_rev = 1.0 / max(rev, 1e-4)
        for u in u_list:
            w_u = _clamp(u * inv_rev) if rev > 1e-4 else 1.0
            if level == 0:
                cr = radius_scale * max(0.14, (1.0 - 0.86 * w_u) ** 1.15)
                sr = radius_scale * max(0.16, (1.0 - 0.84 * w_u) ** 1.10)
                # Keep corona anchored softly at the root contact without bulging behind ARC_ENDS[0].
                root_soft = 0.60 + 0.40 * _clamp(u / 0.03)
                rr = radius_scale * root_soft * max(0.16, (1.0 - 0.84 * w_u) ** 1.20)
            else:
                cr = p_cr * child_k * max(0.15, (1.0 - 0.85 * w_u) ** 1.12)
                sr = p_sr * child_k * max(0.17, (1.0 - 0.83 * w_u) ** 1.12)
                rr = max(0.10, p_rr * child_k * max(0.18, (1.0 - 0.82 * w_u) ** 1.15))
                rr = min(rr, p_rr * 0.64)
            c_list.append(cr)
            s_list.append(sr)
            r_list.append(rr)
            b_list.append(b_root * (0.34 + 0.66 * ((1.0 - w_u) ** 1.05)))
        live_radii.append((c_list, s_list, r_list))
        live_bright.append(b_list)

        cov = _clamp(alpha * _clamp(b_root * 1.65))
        cg, ca, cr_s, sg, sa, sr_s, rg, ra, rr_s = item['sockets']
        hidden = cov <= .006 or b_root <= .015 or rev <= .001
        for obj in (item['core'], item['sheath'], item['corona']):
            obj.data.bevel_factor_end = rev
            obj.hide_render = hidden
        if not hidden:
            c_pts = item['core'].data.splines[0].points
            s_pts = item['sheath'].data.splines[0].points
            r_pts = item['corona'].data.splines[0].points
            for i in range(len(u_list)):
                c_pts[i].radius = c_list[i]
                s_pts[i].radius = s_list[i]
                r_pts[i].radius = r_list[i]
        rev_norm = max(rev, 0.05)
        cr_s.default_value = rev_norm
        sr_s.default_value = rev_norm
        rr_s.default_value = rev_norm
        cg.default_value = 1.20 + 2.05 * _clamp(b_root)
        sg.default_value = 0.85 + 0.95 * _clamp(b_root)
        rg.default_value = 0.78 + 0.78 * _clamp(b_root)
        ca.default_value = cov
        sa.default_value = _clamp(cov * .86)
        ra.default_value = _clamp(cov * .46)


def _shift_arc_paths(rng, paths, lim):
    """Build a shifted re-strike channel along a subset of paths with every included fork rooted on its shifted parent."""
    shifted = []
    shift_deltas = []
    for entry in paths[:5]:
        pts = entry['pts']
        level = entry['level']
        n = len(pts)
        if level == 0:
            s_pts, s_del = [], []
            for i, (x, y) in enumerate(pts):
                u = i / max(n - 1, 1)
                env = math.sin(math.pi * u)
                dx = env * rng.gauss(0, .018)
                dy = env * (.030 * math.sin(i * .42))
                nx = max(-lim, min(lim, x + dx))
                ny = max(-lim, min(lim, y + dy))
                s_pts.append((nx, ny))
                s_del.append((nx - x, ny - y))
        else:
            p_idx = entry['parent']
            p_v = entry['parent_v']
            pdx, pdy = shift_deltas[p_idx][p_v]
            root_xy = shifted[p_idx]['pts'][p_v]
            s_pts, s_del = [], []
            for i, (x, y) in enumerate(pts):
                if i == 0:
                    nx, ny = root_xy
                else:
                    u = i / max(n - 1, 1)
                    nx = max(-lim, min(lim, x + pdx + u * rng.gauss(0, .014)))
                    ny = max(-lim, min(lim, y + pdy + u * .022 * math.sin(i * .42)))
                s_pts.append((nx, ny))
                s_del.append((nx - x, ny - y))
        shifted.append(dict(pts=s_pts, level=level, parent=entry['parent'], parent_v=entry['parent_v']))
        shift_deltas.append(s_del)
    return shifted


ARC_VARIANT_SPECS = (
    # Variant 0 (cells 0..3): Swept Busbar Fork - bold sweeping S-curve trunk with 5 rich forks.
    dict(name='V0 Swept', rough=0.118, forks=5, fork_len=(0.36, 0.78), sub=0.65, cap=1.05,
         arch=0.06, wave=0.20, twin_fork=False, core_r=0.0145, sheath_r=0.040, corona_r=0.135, lead0=0.56, phase=0.4),
    # Variant 1 (cells 4..7): High-Arch Crown - organic upward-arched bolt with 6 outward-flaring forks (unclipped).
    dict(name='V1 Arch', rough=0.132, forks=6, fork_len=(0.32, 0.72), sub=0.60, cap=1.08,
         arch=0.34, wave=-0.05, twin_fork=False, core_r=0.0135, sheath_r=0.037, corona_r=0.128, lead0=0.62, phase=1.9),
    # Variant 2 (cells 8..11): Split-Claw Twin Branch - downward-hooked trunk splitting into a major second tine.
    dict(name='V2 Twin', rough=0.122, forks=5, fork_len=(0.32, 0.68), sub=0.55, cap=1.05,
         arch=-0.22, wave=0.06, twin_fork=True, core_r=0.0140, sheath_r=0.038, corona_r=0.130, lead0=0.54, phase=3.4),
    # Variant 3 (cells 12..15): Sharp Whip - angular double-inflection lightning whip with crisp spur forks.
    dict(name='V3 Whip', rough=0.148, forks=5, fork_len=(0.30, 0.66), sub=0.55, cap=1.05,
         arch=-0.18, wave=-0.22, twin_fork=False, core_r=0.0132, sheath_r=0.036, corona_r=0.122, lead0=0.64, phase=5.1),
)


def arc(look, rng):
    """Four distinct tapered busbar arc variants packed into the 4x4 (16-cell) atlas (4 variants x 4 frames each:
    0=tapered stepped leader, 1=peak full return stroke, 2=dynamic crackle + shifted re-strike, 3=thin cool-down).
    Every bolt runs thick and hot at ARC_ENDS[0] down to a razor-fine tip at ARC_ENDS[1] (width and brightness falling
    along the path), with forks strictly thinner than their parent at the junction and tapering too, curved ionization
    corona following the spline, zero straight _glow_card, zero detached fork dots (issue 3139 run 8)."""
    pal = palette(look)
    lim = EDGE - 0.04
    variants = []
    objects = []
    for idx_v, cfg in enumerate(ARC_VARIANT_SPECS):
        paths = _arc_paths(rng, ARC_ENDS[0], ARC_ENDS[1], cfg['rough'], cfg['forks'], cfg['fork_len'],
                           sub=cfg['sub'], depth=7, cap=cfg['cap'], arch=cfg['arch'], wave=cfg['wave'],
                           twin_fork=cfg['twin_fork'])
        first = _arc_wire(f'Arc {cfg["name"]}', paths, pal, cfg['core_r'], cfg['sheath_r'], cfg['corona_r'],
                          z_band=(0.04, 0.00, -0.15))
        shifted = _shift_arc_paths(rng, paths, lim)
        second = _arc_wire(f'Arc {cfg["name"]} restrike', shifted, pal,
                           cfg['core_r'] * 0.78, cfg['sheath_r'] * 0.76, cfg['corona_r'] * 0.78,
                           z_band=(0.09, 0.06, -0.22))
        variants.append(dict(cfg=cfg, first=first, second=second))
        for w in (first, second):
            for item in w:
                objects.extend((item['core'], item['sheath'], item['corona']))
    life = LIFE['arc']

    def pose(t):
        cell_idx = max(0, min(15, int(round(t * 15.0 / life))))
        v_active = cell_idx // ARC_FRAMES_PER_VARIANT
        phase = cell_idx % ARC_FRAMES_PER_VARIANT
        for idx_v, rig in enumerate(variants):
            if idx_v != v_active:
                _hide_arc_wire(rig['first'])
                _hide_arc_wire(rig['second'])
                continue
            cfg = rig['cfg']
            # Pose each variant's 4 frames on a clean per-variant clock so jitter evolves distinctly per phase.
            vt = phase * (life / ARC_FRAMES_PER_VARIANT)
            live_first = _jitter_arc_wire(rig['first'], vt, cfg['phase'], 0.036, pin_ends=True)
            live_second = _jitter_arc_wire(rig['second'], vt, cfg['phase'] + 2.3, 0.048, pin_ends=True)
            if phase == 0:
                _show_arc_wire(rig['first'], live_first, cfg['lead0'], 0.94, 0.96, radius_scale=0.95)
                _hide_arc_wire(rig['second'])
            elif phase == 1:
                _show_arc_wire(rig['first'], live_first, 1.0, 1.00, 1.00, radius_scale=1.05)
                _hide_arc_wire(rig['second'])
            elif phase == 2:
                _show_arc_wire(rig['first'], live_first, 1.0, 0.74, 0.86, radius_scale=0.88)
                _show_arc_wire(rig['second'], live_second, 1.0, 0.82, 0.85, radius_scale=0.72)
            else:
                _show_arc_wire(rig['first'], live_first, 1.0, 0.42, 0.56, radius_scale=0.68)
                _hide_arc_wire(rig['second'])
    return objects, pose


def pop(look, rng):
    """A compact capacitor blowout: offset flash core and halo (never coplanar), 5 crisp micro-arcs jumping a panel
    joint from frame 0, and a tight ring of cooling blue-white chips. No smoke puff."""
    pal = palette(look)
    hot, set_hot = _glow_card('Pop core', pal['light'], .34, ((0, 1), (.08, .86), (.22, .18), (.45, 0)))
    halo, set_halo = _glow_card('Pop halo', pal['deep'], .45)
    micro = []
    for m in range(5):
        ang = rng.uniform(-.55, .55) + (0 if m % 2 == 0 else math.pi)
        ln = rng.uniform(.40, .66)
        x0, y0 = rng.uniform(-.12, .12), rng.uniform(-.14, .14)
        paths = _bolt_paths(rng, 0, ln, .17, 1, (.10, .18), sub=0, depth=4)
        ca, sa = math.cos(ang), math.sin(ang)
        paths = [([(x0 + x * ca - y * sa, y0 + x * sa + y * ca) for x, y in pts], lv) for pts, lv in paths]
        # First 3 micro-arcs fire on frame 0 so the opening frame carries jagged electrical structure.
        lag = 0.0 if m < 3 else rng.uniform(.018, .045)
        micro.append((_wire(f'Micro arc {m}', paths, pal, .0065, .020), lag))
    chips = []
    for c in range(16):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1, location=(0, 0, .02))
        obj = bpy.context.object
        obj.name = f'Pop chip {c:02d}'
        mat, col, gain, alpha = _emit(obj.name, pal['white'], 3.0)
        obj.data.materials.append(mat)
        ang = math.tau * c / 16 + rng.uniform(-.2, .2)
        chips.append((obj, col, gain, alpha, Vector((math.cos(ang), math.sin(ang), 0)), rng.uniform(.52, 1.02),
                      rng.uniform(.010, .020)))
    objects = [hot, halo] + [o for w, _ in micro for c, sh, _, _, _ in w for o in (c, sh)] + [c[0] for c in chips]
    life = LIFE['pop']

    def pose(t):
        k = _clamp(t / life)
        burst = math.exp(-k / .18)
        # Distinct Z offsets (z=-0.01 vs z=-0.03) prevent coplanar Cycles intersection holes in f00.
        set_hot(0, 0, .48 + .22 * _clamp(k * 3), 3.4 * burst, _clamp(burst * 1.25), z=-.01)
        set_halo(0, 0, .92, 1.25 * burst, _clamp(burst) * .70, z=-.03)
        for idx_m, (w, lag) in enumerate(micro):
            _jitter_wire(w, t, idx_m * 1.5, 0.020, pin_ends=False)
            dk = (t - lag) / life
            s = math.exp(-max(dk, 0.0) / .20) if dk >= 0.0 else 0.0
            rev = _clamp(0.48 + dk * 6.5) if lag == 0.0 else _clamp(dk * 9.0)
            _show_wire(w, rev, s * (.72 + .28 * abs(math.sin(t * 85.0 + lag * 50.0))), _clamp(s * 1.25))
        for obj, col, gain, alpha, ray, reach, rad in chips:
            u = _clamp(k)
            d = reach * (1.0 - (1.0 - u) ** 2.3)
            obj.location = ray * d + Vector((0, 0, .02))
            r = rad * (1.0 - .62 * u)
            obj.scale = (r * 1.7, r, r)
            obj.rotation_euler.z = math.atan2(ray.y, ray.x)
            c_rgb = _lerp3(pal['white'], pal['spark'], u * 2.0) if u < 0.5 else _lerp3(pal['spark'], pal['deep'], (u - 0.5) * 2.0)
            col.default_value = (*c_rgb, 1.0)
            gain.default_value = 1.0 + 2.4 * (1.0 - u) ** 1.2
            alpha.default_value = _clamp(0.08 + 1.15 * (1.0 - u) ** 1.1)
            obj.hide_render = False
    return objects, pose


def _bent_spark_path(origin, direction, length, bend, steps, rng):
    """Curved path in XY leaving origin along direction and curling strongly by bend radians (never a straight stick)."""
    lim = EDGE - 0.06
    d = Vector(direction).normalized()
    side = Vector((-d.y, d.x, 0.0))
    pts = [Vector(origin)]
    ang = 0.0
    p = Vector(origin)
    for _ in range(steps):
        ang += (bend / steps) * (0.72 + 0.56 * rng.random())
        step = (d * math.cos(ang) + side * math.sin(ang)) * (length / steps)
        p = p + step
        pts.append(Vector((max(-lim, min(lim, p.x)), max(-lim, min(lim, p.y)), 0.0)))
    return pts


def _sample_polyline(pts, s):
    """Point at normalized distance s (0..1) along a polyline."""
    seg = [(pts[i + 1] - pts[i]).length for i in range(len(pts) - 1)]
    total = sum(seg)
    if total <= 1e-6:
        return pts[0]
    want = _clamp(s) * total
    for i, ln in enumerate(seg):
        if want <= ln or i == len(seg) - 1:
            return pts[i].lerp(pts[i + 1], 0.0 if ln <= 1e-6 else _clamp(want / ln))
        want -= ln
    return pts[-1]


def sparks(look, rng):
    """Arc sparks and sheared-conduit glints thrown along +X from CONTACT['sparks']: strongly curved, finely tapered
    electric-arc threads (white-cyan head cooling through saturated electric blue, never straight sticks or clipped
    white rods) and compact faceted metallic chips catching the key light."""
    pal = palette(look)
    cx, cy = CONTACT['sparks']
    origin = Vector((cx, cy, 0.0))
    seg_n = 8
    taper_radii = [max(0.06, (1.0 - idx / (seg_n - 1)) ** 1.35) for idx in range(seg_n)]
    threads = []
    for i in range(36):
        ang = max(-0.85, min(0.85, rng.gauss(0.0, 0.44)))
        d = Vector((math.cos(ang), math.sin(ang), 0.0))
        reach = rng.uniform(1.05, 2.55) * (1.0 if i % 4 else 0.72)
        bend = rng.choice((-1.0, 1.0)) * rng.uniform(1.05, 2.35)
        pts = _bent_spark_path(origin, d, reach, bend, 24, rng)
        mat, col, gain, alpha = _emit(f'Spark thread {i:02d}', pal['white'], 2.4)
        init_pts = [(cx, cy)] * seg_n
        obj = _curve(f'Spark thread {i:02d}', init_pts, rng.uniform(.0026, .0048), mat, .02, radii=taper_radii)
        # Negative lag on early sparks ensures f00 already erupts from the contact (never blank f00).
        lag = rng.uniform(-0.045, 0.005) if i < 14 else rng.uniform(0.005, 0.095)
        threads.append((obj, pts, col, gain, alpha, lag, rng.uniform(.32, .56), rng.uniform(.08, .15), rng.uniform(2.0, 3.2)))
    glints = []
    for i in range(18):
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1, location=(cx, cy, .03))
        obj = bpy.context.object
        obj.name = f'Conduit glint {i:02d}'
        for v in obj.data.vertices:
            v.co *= 1 + rng.uniform(-.35, .35)
        mat = bpy.data.materials.new(obj.name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes['Principled BSDF']
        bsdf.inputs['Base Color'].default_value = (.48, .56, .66, 1)
        bsdf.inputs['Metallic'].default_value = 1.0
        bsdf.inputs['Roughness'].default_value = .18
        bsdf.inputs['Emission Color'].default_value = (*pal['spark'], 1)
        obj.data.materials.append(mat)
        ang = max(-0.90, min(0.90, rng.gauss(0.0, 0.48)))
        d = Vector((math.cos(ang), math.sin(ang), 0.0))
        pts = _bent_spark_path(origin, d, rng.uniform(.65, 1.75), rng.choice((-1.0, 1.0)) * rng.uniform(.6, 1.5), 16, rng)
        lag = rng.uniform(-0.025, 0.005) if i < 6 else rng.uniform(0.005, 0.075)
        glints.append((obj, bsdf, pts, rng.uniform(.010, .019), lag,
                       Vector((rng.uniform(-9, 9), rng.uniform(-9, 9), rng.uniform(-9, 9)))))
    objects = [t[0] for t in threads] + [g[0] for g in glints]
    life = LIFE['sparks']

    def pose(t):
        for obj, pts, col, gain, alpha, lag, span, shutter, drag in threads:
            u = (t - lag) / (span * life / .55) if t >= lag else -1.0
            obj.hide_render = u < 0.0 or u > 1.0
            if obj.hide_render:
                continue
            denom = 1.0 - math.exp(-drag)
            head = (1.0 - math.exp(-drag * _clamp(u))) / denom
            u_tail = max(0.0, u - shutter * (1.0 - 0.55 * u))
            tail = max((1.0 - math.exp(-drag * u_tail)) / denom, head - 0.24)
            if head - tail < 0.015:
                tail = max(0.0, head - 0.015)
            sp_pts = obj.data.splines[0].points
            for idx in range(seg_n):
                s = head + (tail - head) * idx / (seg_n - 1)
                q = _sample_polyline(pts, s)
                sp_pts[idx].co = (q.x, q.y, 0.02, 1.0)
                sp_pts[idx].radius = taper_radii[idx] * (1.0 - 0.35 * u)
            # Cool through white-cyan -> cyan -> deep electric blue (never 91% white-clipped or flat grey).
            c_rgb = _lerp3(pal['white'], pal['spark'], u * 3.0) if u < 0.33 else _lerp3(pal['spark'], pal['deep'], (u - 0.33) / 0.67)
            col.default_value = (*c_rgb, 1.0)
            gain.default_value = 2.4 * (1.0 - u) ** 1.2 + 0.85
            alpha.default_value = _clamp(1.35 * (1.0 - u) ** 0.9)
        for obj, bsdf, pts, rad, lag, spin in glints:
            u = _clamp((t - lag) / life)
            obj.hide_render = t < lag or u >= .99
            if obj.hide_render:
                continue
            q = _sample_polyline(pts, 1.0 - (1.0 - u) ** 2.1)
            obj.location = Vector((q.x, q.y, .03))
            shrink = 1.0 - _clamp((u - .68) / .32)   # chips cool and drop out by the end of the life
            obj.scale = (rad * shrink, rad * .7 * shrink, rad * .5 * shrink)
            obj.hide_render = shrink <= .02
            obj.rotation_euler = spin * max(0.0, t)
            twinkle = max(0.0, math.sin(t * 55.0 + lag * 90.0)) ** 6
            bsdf.inputs['Emission Strength'].default_value = 2.2 * (1.0 - u) * (.22 + .78 * twinkle)
    return objects, pose


def smoke(sc, look, rng, folder, cpu, phase, inputs, gas_cache):
    """Coolant and ozone venting from the torn faces along +X: a zero-gravity Mantaflow jet from several pressurized
    sources, shaded in Meridian's own dark cool steel-slate (faction_looks.json wound.scorch_col) with zero self-glow
    so it reads as distinct volumetric coolant vapor rather than chalk white or flash cyan."""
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
    route.smoke_material(dom, colour=pal['coolant'], density=look['death']['smoke'] * 26, soft_bounds=True, glow=0.0)
    return ([dom], lambda t: None), dict(solver='Mantaflow CPU', grid=res, noise=not cpu, gravity=[0, 0, 0],
                                         seconds=round(elapsed, 2), source_count=4, normal_card=[1, 0, 0])
