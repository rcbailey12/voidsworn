"""Issue 2436 muzzle layer recipe (R492, RULEBOOK 6.9a): every piece the muzzle layer draws, as an authored bake.

  bake_weapons.py OUT --recipe tools/blender/vfx/weapon_layers/muzzle.py [--kinds a,b] [--cpu --tile 128 --samples 4]

Gas kinds (custom False) are Mantaflow, baked on the PC GPU only (same fields as bake_weapons.py's KINDS):
  lw_muzzle_tongue_macro    the shell gun flame tongue: a narrow fast jet down the barrel line (drawn twice, a long
                            outer tongue and a short hot inner one, so the root reads white and the tip orange)
  lw_muzzle_kick_torp       the torpedo ignition kick out of the nozzle
  lw_muzzle_kick_rockets    the rocket ignition kick: shorter and quicker
  lw_muzzle_puff_torp       the cold hatch gas puff of a launch tube (slow, wide, low emission)
  lw_muzzle_backblast_torp  the ignition backblast billow behind the round

Custom kinds (custom True) are plain Cycles, white emission, 16 frames:
  lw_muzzle_embers_macro    a spray of slow curved ember threads drifting off a shell gun mouth and cooling
  lw_muzzle_heat            a soft heat glow disc that cools and shrinks (barrel mouth, emitter cool-down, rails)
  lw_muzzle_pop             a tight white-hot pop: a hot centre inside a mottled shell that snaps out and thins
  lw_muzzle_core_lance      a flickering emitter core with curled filaments, held at one brightness (drawn back to back
                            for the whole beam)
  lw_muzzle_ring            a soft mottled pressure ring across the bore, tilted so it reads as a hoop, pushed outward
  lw_muzzle_coil_gauss      a glowing capacitor coil (a helix round the rail) with a charge crawling along its turns
  lw_muzzle_flash_gauss     the rail's fire: a hot core, a forward glow lobe and a displaced-gas hoop opening out
  lw_muzzle_gather_lance    the beam charge: tilted hoops closing on the focus, motes spiralling in on curved paths,
                            the focus glow swelling

+Y is the shot axis (the runtime turns it onto the barrel); a non-directional piece is round about the tile centre.
"""
import math, os, random, sys
sys.path.insert(0, os.path.dirname(__file__))
import bpy
from mathutils import Vector
import common as C

KINDS = {
    # ---- Mantaflow gas (PC GPU) ----
    'lw_muzzle_tongue_macro': dict(radius=.13, speed=7.5, coord=(0, 6.5, 0), offset=(0, -.75, 0), dissolve=13,
                                   on=(1, 3), off=4, emission=2.3, ecol=(1.0, .95, .88, 1)),
    'lw_muzzle_kick_torp': dict(radius=.16, speed=6.0, coord=(0, 5.0, 0), offset=(0, -.65, 0), dissolve=15,
                                on=(1, 2), off=3, emission=2.0, ecol=(1.0, .96, .9, 1)),
    'lw_muzzle_kick_rockets': dict(radius=.11, speed=7.5, coord=(0, 6.5, 0), offset=(0, -.75, 0), dissolve=11,
                                   on=(1, 2), off=3, emission=2.0, ecol=(1.0, .96, .9, 1)),
    'lw_muzzle_puff_torp': dict(radius=.26, speed=1.6, coord=(0, 1.2, 0), offset=(0, -.35, 0), dissolve=24,
                                on=(1, 2), off=3, emission=.45, ecol=(.92, .94, .97, 1)),
    'lw_muzzle_backblast_torp': dict(radius=.24, speed=2.6, coord=(0, 2.2, 0), offset=(0, -.45, 0), dissolve=22,
                                     on=(1, 3), off=4, emission=.7, ecol=(.95, .93, .9, 1)),
    # ---- custom Cycles pieces ----
    'lw_muzzle_embers_macro': dict(custom=True, seed=11),
    'lw_muzzle_heat': dict(custom=True, seed=12),
    'lw_muzzle_pop': dict(custom=True, seed=13),
    'lw_muzzle_core_lance': dict(custom=True, seed=14),
    'lw_muzzle_ring': dict(custom=True, seed=15),
    'lw_muzzle_coil_gauss': dict(custom=True, seed=16),
    'lw_muzzle_flash_gauss': dict(custom=True, seed=17),
    'lw_muzzle_gather_lance': dict(custom=True, seed=18),
}

WHITE = (1.0, .98, .95, 1)


# ------------------------------------------------------------------------------------------------ building blocks

def glow_mat(name, stops, strength, noise=0.0, nscale=3.0, seed=0.0, alpha_gain=1.6):
    """Emission that follows a radial profile of a unit disc (stops: [(1 - radius, value), ...], so 0 is the rim and
    1 the centre), broken up by noise so no piece reads as a flat graphic. Alpha follows the glow."""
    m = bpy.data.materials.new(name); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    tc = nt.nodes.new('ShaderNodeTexCoord')
    gr = nt.nodes.new('ShaderNodeTexGradient'); gr.gradient_type = 'SPHERICAL'
    nt.links.new(tc.outputs['Object'], gr.inputs['Vector'])
    ramp = nt.nodes.new('ShaderNodeValToRGB'); els = ramp.color_ramp.elements
    stops = sorted(stops)
    els[0].position = stops[0][0]; els[0].color = (stops[0][1],) * 3 + (1,)
    els[1].position = stops[-1][0]; els[1].color = (stops[-1][1],) * 3 + (1,)
    for pos, val in stops[1:-1]:
        e = els.new(pos); e.color = (val,) * 3 + (1,)
    nt.links.new(gr.outputs['Fac'], ramp.inputs['Fac'])
    val = ramp.outputs['Color']
    if noise > 0.0:
        nz = nt.nodes.new('ShaderNodeTexNoise'); nz.noise_dimensions = '4D'
        nz.inputs['Scale'].default_value = nscale; nz.inputs['Detail'].default_value = 4.0
        nz.inputs['W'].default_value = seed
        nt.links.new(tc.outputs['Object'], nz.inputs['Vector'])
        rng = nt.nodes.new('ShaderNodeMapRange')
        rng.inputs['From Min'].default_value = .3; rng.inputs['From Max'].default_value = .7
        rng.inputs['To Min'].default_value = 1.0 - noise; rng.inputs['To Max'].default_value = 1.0 + noise * .4
        nt.links.new(nz.outputs['Fac'], rng.inputs['Value'])
        mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.use_clamp = True
        bw = nt.nodes.new('ShaderNodeRGBToBW'); nt.links.new(val, bw.inputs[0])
        nt.links.new(bw.outputs[0], mul.inputs[0]); nt.links.new(rng.outputs['Result'], mul.inputs[1])
        val = mul.outputs[0]
    else:
        bw = nt.nodes.new('ShaderNodeRGBToBW'); nt.links.new(val, bw.inputs[0]); val = bw.outputs[0]
    em = nt.nodes.new('ShaderNodeEmission'); em.inputs['Color'].default_value = WHITE
    sm = nt.nodes.new('ShaderNodeMath'); sm.operation = 'MULTIPLY'; sm.inputs[1].default_value = strength
    nt.links.new(val, sm.inputs[0]); nt.links.new(sm.outputs[0], em.inputs['Strength'])
    am = nt.nodes.new('ShaderNodeMath'); am.operation = 'MULTIPLY'; am.use_clamp = True
    am.inputs[1].default_value = alpha_gain
    nt.links.new(val, am.inputs[0])
    tr = nt.nodes.new('ShaderNodeBsdfTransparent'); mix = nt.nodes.new('ShaderNodeMixShader')
    nt.links.new(am.outputs[0], mix.inputs['Fac']); nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(em.outputs[0], mix.inputs[2]); nt.links.new(mix.outputs[0], out.inputs['Surface'])
    if hasattr(m, 'blend_method'):
        m.blend_method = 'BLEND'
    return m


class Frame:
    """Objects built for one cell; cleared before the next cell is built."""
    def __init__(self):
        self.obs = []

    def clear(self):
        for ob in self.obs:
            bpy.data.objects.remove(ob, do_unlink=True)
        self.obs = []

    def disc(self, name, centre, rx, ry, mat, z=0.0, rot=0.0):
        bpy.ops.mesh.primitive_circle_add(vertices=64, radius=1.0, fill_type='NGON', location=(centre[0], centre[1], z))
        ob = bpy.context.object; ob.name = name; ob.scale = (rx, ry, 1); ob.rotation_euler = (0, 0, rot)
        ob.data.materials.append(mat); self.obs.append(ob)
        return ob

    def thread(self, name, pts, bevel, strength):
        ob = C.thread(name, pts, bevel, C.emissive(name + '_m', WHITE, strength))
        self.obs.append(ob)
        return ob


def ease_out(t, k=5.0):
    return (1.0 - math.exp(-k * t)) / (1.0 - math.exp(-k))


def hoop(f, name, cy, radius, tilt, width, strength, seed, t, rot=0.0):
    """A soft, torn hoop of gas across the +Y axis (an ellipse: wide across, thin along the axis). Two wisps with their
    own noise and a slightly different radius overlap, so it reads as displaced gas, never a flat graphic circle."""
    for w, (dr, ds, k) in enumerate([(1.0, 0.0, 1.0), (1.08, 7.3, .55)]):
        r = radius * dr
        rim = max(.05, min(.5, width / max(r, .05)))
        stops = [(0.0, 0.0), (rim * .35, 1.0), (rim * 1.2, .35), (rim * 3.0, .06), (min(.99, rim * 5.0), .0), (1.0, .0)]
        m = glow_mat('%s_%d_m' % (name, w), stops, strength * k, noise=.9, nscale=5.5 + w * 2.0, seed=seed + ds + t * 2.5,
                     alpha_gain=1.3)
        f.disc('%s_%d' % (name, w), (0, cy + w * width * .4), r, r * tilt, m, z=-.01 * w, rot=rot + w * .05)


# ------------------------------------------------------------------------------------------------ the pieces

def build(kind, f, i, rng):
    t = i / (C.FRAMES - 1)
    if kind == 'lw_muzzle_embers_macro':
        # slow embers off a shell gun mouth: they leave in a forward cone, curl, slow down and cool
        r = random.Random(1101)
        for j in range(12):
            a = math.radians(r.uniform(-38, 38)); d = Vector((math.sin(a), math.cos(a), 0))
            start = Vector((r.uniform(-.14, .14), -.62, 0))
            path = C.bent_path(start, d, r.uniform(1.3, 1.9), r.choice([-1, 1]) * r.uniform(1.3, 2.3), 24, r)
            heat = (1.0 - t) ** 1.3 * r.uniform(.6, 1.0)
            if heat < .04:
                continue
            s = 1.5 + ease_out(t, 3.2) * (len(path) - 2.5)
            tail = 5.0 + 5.0 * (1.0 - t)
            a0 = max(0.0, s - tail)
            pts = []
            for q in range(7):
                u = a0 + (s - a0) * q / 6.0; k0 = int(min(u, len(path) - 2)); fr = u - k0
                pts.append(path[k0].lerp(path[k0 + 1], fr))
            pts.reverse()   # the head first: the thread tapers back along its path
            f.thread('ember%d' % j, pts, .022 + .012 * (1 - t), 2.0 + 8.0 * heat)
    elif kind == 'lw_muzzle_heat':
        # a heat glow disc that cools and shrinks a little (no flame: heat only)
        rad = 1.15 * (1.0 - .25 * t)
        m = glow_mat('heat_m', [(0.0, 0.0), (.35, .35), (.75, .85), (1.0, 1.0)], 1.5 * (1.0 - .7 * t) ** 1.2,
                     noise=.35, nscale=2.5, seed=3.0 + t)
        f.disc('heat', (0, 0), rad, rad, m)
    elif kind == 'lw_muzzle_pop':
        # a tight white-hot pop: hot centre, a mottled shell snapping out and thinning
        sr = .3 + .85 * ease_out(t, 6.0)
        sh = (1.0 - t) ** 2.6
        hoop(f, 'shell', 0.0, sr, 1.0, .12 + .2 * t, 6.0 * sh, 13.0, t)
        cr = .75 * (1.0 - t) ** 1.4 + .05
        m = glow_mat('pop_core_m', [(0.0, 0.0), (.4, .6), (1.0, 1.0)], 14.0 * (1.0 - t) ** 2.0, noise=.2, seed=t)
        f.disc('pop_core', (0, 0), cr, cr, m, z=.01)
    elif kind == 'lw_muzzle_core_lance':
        # a held, flickering emitter core: the size and the filaments change every cell, the brightness does not fall
        fl = 1.0 + rng.uniform(-.14, .14)
        m = glow_mat('core_halo_m', [(0.0, 0.0), (.5, .3), (1.0, .7)], 3.0 * fl, noise=.4, nscale=3.0, seed=i * 1.7)
        f.disc('halo', (0, 0), 1.15 * fl, 1.15 * fl, m)
        m = glow_mat('core_hot_m', [(0.0, 0.0), (.35, .8), (1.0, 1.0)], 10.0, noise=.15, seed=i)
        f.disc('hot', (0, 0), .42 * fl, .42 * fl, m, z=.01)
        for j in range(4):
            a = rng.uniform(0, math.tau); r0 = rng.uniform(.25, .4)
            st = Vector((math.cos(a) * r0, math.sin(a) * r0, .02))
            d = Vector((math.cos(a + 1.2), math.sin(a + 1.2), 0))
            f.thread('fil%d' % j, C.bent_path(st, d, rng.uniform(.5, .8), rng.choice([-1, 1]) * 2.4, 12, rng),
                     .018, 5.0)
    elif kind == 'lw_muzzle_ring':
        # a pressure ring across the bore, pushed outward along +Y as it opens
        rad = .25 + 1.35 * ease_out(t, 4.5)
        hoop(f, 'ring', -.35 + .55 * ease_out(t, 3.0), rad, .38, .09 + .12 * t, 6.0 * (1.0 - t) ** 2.0, 15.0, t)
    elif kind == 'lw_muzzle_coil_gauss':
        # a capacitor coil round the rail: three turns of a helix, charge crawling breech to muzzle
        lit = min(1.0, .25 + i / 3.0)
        pts = []
        for q in range(97):
            u = q / 96.0; a = u * 3.0 * math.tau
            pts.append(Vector((math.cos(a) * .62, -.55 + 1.1 * u + math.sin(a) * .16, math.sin(a) * .62)))
        f.thread('coil', pts, .035, 4.0 * lit)
        head = (t * 1.6) % 1.0
        seg = [p for q, p in enumerate(pts) if head - .12 <= q / 96.0 <= head]
        if len(seg) >= 2:
            seg.reverse(); f.thread('crawl', seg, .05, 12.0 * lit)
        m = glow_mat('coil_glow_m', [(0.0, 0.0), (.5, .35), (1.0, .55)], 1.8 * lit, noise=.4, seed=i)
        f.disc('coil_glow', (0, 0), .95, .8, m, z=-.7)
    elif kind == 'lw_muzzle_flash_gauss':
        # the rail fires: a hot core, a forward glow lobe and a displaced-gas hoop opening down the shot
        cr = .6 * (1.0 - t) ** 1.8 + .04
        m = glow_mat('gf_core_m', [(0.0, 0.0), (.4, .7), (1.0, 1.0)], 14.0 * (1.0 - t) ** 2.2, noise=.15, seed=t)
        f.disc('core', (0, -.35), cr, cr, m, z=.02)
        lo = (1.0 - t) ** 1.5
        m = glow_mat('gf_lobe_m', [(0.0, 0.0), (.45, .4), (1.0, .9)], 5.0 * lo, noise=.4, nscale=3.0, seed=4 + t)
        f.disc('lobe', (0, -.35 + .5 + .3 * t), .38 + .1 * t, (.85 + .5 * t), m, z=.01)
        hoop(f, 'gas_hoop', -.25 + .7 * ease_out(t, 3.0), .3 + 1.4 * ease_out(t, 4.0), .42, .12 + .14 * t,
             5.0 * (1.0 - t) ** 2.0, 17.0, t)
    elif kind == 'lw_muzzle_gather_lance':
        # the charge: tilted hoops close on the focus, motes spiral in on curved paths, the focus swells
        for j in range(3):
            rr = (1.75 - j * .25) * (1.0 - ease_out(t, 1.6)) + .12
            hoop(f, 'hoop%d' % j, j * .32 * (1.0 - t), rr, .4, .08, (2.5 + 3.5 * t) * (.8 + .1 * j), 18.0 + j, t)
        g = .12 + .5 * t ** 1.3
        m = glow_mat('focus_m', [(0.0, 0.0), (.45, .45), (1.0, 1.0)], 4.0 + 10.0 * t ** 1.5, noise=.2, seed=t)
        f.disc('focus', (0, 0), g, g, m, z=.02)
        r = random.Random(1801)
        for j in range(8):
            a0 = math.tau * (j + r.uniform(0, .6)) / 8.0; r0 = r.uniform(1.4, 1.85); sp = r.choice([-1, 1]) * r.uniform(1.4, 2.2)
            pts = []
            for q in range(8):
                u = max(0.0, t - .14 * (q / 7.0))
                rad = r0 * (1.0 - ease_out(u, 1.8)) + .08; a = a0 + sp * u
                pts.append(Vector((math.cos(a) * rad, math.sin(a) * rad * .8, .03)))
            if (pts[0] - pts[-1]).length > .02:
                f.thread('mote%d' % j, pts, .03, 3.0 + 6.0 * t)
    else:
        raise KeyError(kind)


def bake(kind, cfg, out, args, render_device):
    sc = C.scene()
    names = C.setup_render(sc, args, render_device, ortho=4.0)
    f = Frame(); rng = random.Random(cfg.get('seed', 0))

    def frame_of(i):
        f.clear(); build(kind, f, i, rng)

    C.render_frames(sc, out / kind, frame_of)
    return C.record(kind, names, recipe='muzzle', piece=kind[len('lw_muzzle_'):])
