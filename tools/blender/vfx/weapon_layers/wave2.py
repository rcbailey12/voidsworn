"""Issue 2761, launched rounds. Bake through bake_weapons.py and pack_weapons.py.

Tile +Y is forward. The core and glints are centred and loop together.
Each wake cell ages one detached sample behind its origin (-Y), not an engine
flame. The star's muzzle and hull hit are one-shots, not loops. The hit starts
at wave 1's contact origin. The shield fans sideways across the shield skin.
All dimensions are in tile units. The lead applies BOOK.size and the shared
weapon weight at placement, not in Blender.
"""
import math
from pathlib import Path
import random
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import common as C
import impact
import muzzle
import shield


KINDS = {
    'lw_trail_exhaust_torp': dict(custom=True, piece='wake', variant='torp', seed=27611),
    'lw_trail_exhaust_rockets': dict(custom=True, piece='wake', variant='rockets', seed=27612),
    'lw_trail_wake_star': dict(custom=True, piece='wake', variant='star', seed=27613),
    'lw_body_core_star': dict(custom=True, piece='core'),
    'lw_body_glints_star': dict(custom=True, piece='glints'),
    'lw_muzzle_release_star': dict(custom=True, piece='release'),
    'lw_impact_fracture_star': dict(custom=True, piece='fracture', seed=27614),
    'lw_shield_arc_star': dict(custom=True, piece='shield', seed=27615, arms=5, reach=(1.28, 1.67),
                              up_cut=.82, droop=.34, rough=.12, forks=.85, sub=.30,
                              core=.023, sheath=.064, grow=4, hold=1, restrike=(), cool=2.0, disc=.11),
}

SOFT = [(0.0, 0.0), (.22, .12), (.63, .58), (1.0, 1.0)]


def strand(f, mat, name, pts, width, heat):
    ob = C.thread(name, pts, width, mat)
    ob.color = (heat, heat, heat, 1.0)
    f.obs.append(ob)


def haze(f, name, x, y, width, length, power, alpha, seed, angle=0.0):
    mat = muzzle.glow_mat(name, SOFT, power, noise=.8, nscale=6.0, seed=seed, alpha_gain=alpha)
    f.disc(name, (x, y), width, length, mat, z=-.15, rot=angle)


def wake(f, mat, cfg, t):
    life = (1.0 - t) ** 1.7
    if life < .015:
        return
    rng = random.Random(cfg['seed'])
    variant = cfg['variant']
    if variant == 'rockets':
        # Staggered soot knots spread sideways. They do not form a solid ribbon.
        for j in range(3):
            x = rng.uniform(.07, .16) * (-1) ** j * (1.0 + t)
            y = -.29 - .32 * j - .18 * t
            w = .18 + .22 * t + j * .035
            haze(f, f'soot_{j}', x, y, w, .22 + .18 * t, .25, .58 * life, j + t, x * .45)
        return

    is_star = variant == 'star'
    # Tight cold stream for the torpedo, airy split ribbons for the star.
    length = 1.56 if is_star else 1.37
    spread = .29 if is_star else .14
    for j in range(4 if is_star else 3):
        bend = rng.uniform(-.7, .7)
        pts = []
        for k in range(18):
            u = k / 17
            x = spread * (u + .22) * math.sin(4.4 * u + j * 1.8 + bend * t)
            y = -.15 - .18 * t - length * u
            pts.append(Vector((x, y, .02 * j)))
        strand(f, mat, f'wake_{j}', pts, .040 if is_star else .037, life * (.41 if is_star else .25))
    haze(f, 'diffuse_tail', 0, -.84 - .19 * t, spread + .11 + .16 * t, .63,
         .5 if is_star else .28, .36 * life, t)


def core_material():
    """A pale nucleus with shaded facets and a fine closed seam network."""
    mat = bpy.data.materials.new('stored light in facets')
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    nodes.clear()
    out = nodes.new('ShaderNodeOutputMaterial')
    em = nodes.new('ShaderNodeEmission')
    tex = nodes.new('ShaderNodeTexCoord')
    veins = nodes.new('ShaderNodeTexVoronoi')
    veins.feature = 'DISTANCE_TO_EDGE'
    veins.inputs['Scale'].default_value = 7.0
    ramp = nodes.new('ShaderNodeValToRGB')
    for el, pos, color in zip(ramp.color_ramp.elements, (.012, .13), ((.9, .96, 1), (.17, .20, .26))):
        el.position, el.color = pos, (*color, 1.0)
    layer = nodes.new('ShaderNodeLayerWeight')
    shade = nodes.new('ShaderNodeMapRange')
    shade.inputs['To Min'].default_value = .7
    shade.inputs['To Max'].default_value = 1.65
    links.new(tex.outputs['Generated'], veins.inputs['Vector'])
    links.new(veins.outputs['Distance'], ramp.inputs['Fac'])
    links.new(ramp.outputs['Color'], em.inputs['Color'])
    links.new(layer.outputs['Facing'], shade.inputs['Value'])
    links.new(shade.outputs['Result'], em.inputs['Strength'])
    links.new(em.outputs[0], out.inputs[0])
    return mat


def core(f, mat, phase):
    haze(f, 'faint_corona', 0, 0, .93, .97, .45, .24, 6.0)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=3, radius=.64)
    ob = bpy.context.object
    ob.scale = (.92, 1.0, .88)
    ob.rotation_euler = (.22 * math.cos(phase), .25 * math.sin(phase), phase)
    ob.data.materials.append(mat)
    f.obs.append(ob)


def glints(f, mat, phase):
    # Keep these off the nucleus so the paired atlases leave the facet detail visible.
    for j in range(5):
        angle = phase + j * math.tau / 5
        radius = .82 + .09 * math.cos(angle * 2)
        heat = .28 + .30 * (.5 + .5 * math.sin(angle))
        for k in range(2):
            heading = angle + k * 1.25
            pts = [Vector((radius * math.cos(angle) + s * math.cos(heading + .32 * s / .18),
                           radius * math.sin(angle) + s * math.sin(heading + .32 * s / .18), 0))
                   for s in (.02, .09, .18 if k == 0 else .12)]
            strand(f, mat, f'glint_{j}_{k}', pts, .045 if k == 0 else .032, heat)


def release(f, mat, t):
    # Light through the aperture, with no smoke or flame. Hot peak ends early.
    heat = max(0.0, 1 - 3.0 * t) ** 2
    if heat > .02:
        haze(f, 'focus', 0, -.52 + .18 * t, .25 + .17 * t, .32, 2.8, heat, 2.2)
    cool = (1 - t) ** 3
    if cool < .02:
        return
    for j in range(3):
        root = j * math.tau / 3 + t * .45
        r = .29 + .73 * muzzle.ease_out(t, 4.0)
        pts = [Vector((r * math.cos(a), -.52 + .42 * t + .48 * r * math.sin(a), 0))
               for a in (root + k * .10 for k in range(13))]
        strand(f, mat, f'aperture_{j}', pts, .042, .68 * cool)


def fracture(f, mat, cfg, t):
    # A narrow solid hit opens into brittle curved slivers, not a cloud of fire.
    rng = random.Random(cfg['seed'])
    heat = max(0.0, 1.0 - 3.5 * t) ** 2
    if heat > .02:
        haze(f, 'first_contact', 0, -.55, .25 + .13 * t, .39, 2.7, heat, 3.1)
    for j in range(13):
        a = rng.uniform(-1.20, 1.20)
        path = impact.fit(C.bent_path(impact.ORIGIN, (math.sin(a), math.cos(a), 0),
                                       rng.uniform(.75, 2.29), rng.uniform(.85, 1.9) * (-1) ** j, 16, rng))
        life = rng.uniform(.49, .92)
        if t >= life:
            continue
        head = impact.slowing(min(1.0, t + .10), 2.6)
        span = .13 + .15 * (1.0 - t)
        pts = [impact.along(path, max(0.0, head - span * k / 6)) for k in range(7)]
        strand(f, mat, f'sliver_{j}', pts, .028 + .019 * (j % 3 == 0), (1.0 - t / life) ** 1.4)


def build_frame(f, mat, cfg, i):
    t = i / (C.FRAMES - 1)
    phase = math.tau * i / C.FRAMES
    piece = cfg['piece']
    if piece == 'wake':
        wake(f, mat, cfg, t)
    elif piece == 'core':
        core(f, mat, phase)
    elif piece == 'glints':
        glints(f, mat, phase)
    elif piece == 'release':
        release(f, mat, t)
    elif piece == 'fracture':
        fracture(f, mat, cfg, t)
    else:
        raise ValueError(piece)


def bake(kind, cfg, out, args, render_device):
    piece = cfg['piece']
    if piece == 'shield':
        return shield.bake(kind, cfg, out, args, render_device)
    sc = C.scene(C.FRAMES)
    names = C.setup_render(sc, args, render_device)
    sc.cycles.use_denoising = False  # preserve thin seams and tapered threads
    f = muzzle.Frame()
    mat = core_material() if piece == 'core' else impact.glow_mat(piece, strength=2.3)

    def frame_of(i):
        impact.clear_frame(f.obs)
        build_frame(f, mat, cfg, i)

    C.render_frames(sc, out / kind, frame_of)
    return C.record(kind, names, piece=piece, loop=piece in ('core', 'glints'), tile=args.tile, samples=args.samples)
