"""Issue 4154: the three factions whose drives are not rockets get their own authored burn and thruster burst.

Why: lw_drive_plume is a rocket jet with standing shock diamonds. Sunward, Meridian and the Hullbreakers burn fuel, so it
fits them. The Glasswrights, the Chorus and Eclipse do not, and recolouring one rocket flame made all six drives read as
the same flame in six paints. Their thruster bursts were worse: code-drawn gradients (RULEBOOK 6.9a).

Every shape here keeps the shared plume's contract, so the drive ribbon reads all of them the same way: a Cycles volume
whose red, green and blue emission are three data fields (core, body, wash), nozzle at the top edge, no colour baked in.

  glasswrights      stored light in crystal: a straight silver filament inside a six-sided sheath of refracted chevrons
  chorus            a living vent: swallowing bulges that travel down a soft vessel, wet strands inside, spore motes outside
  eclipse           nothing in the middle: three torn strands wound round an empty tube, with thin rings slipping off it
  rcs_glasswrights  a fan of crystal blades of light that snaps open along the vane and shatters to glints
  rcs_chorus        one breath from a vent: a swelling bell that rolls over and thins to spores
  rcs_eclipse       a null ripple seen from the front: a torn thin ring with an empty heart, opening and breaking up

The plumes loop (every travelling wave moves a whole number of steps per loop). The bursts play once.
"""
import math

import bpy

TAU = 2.0 * math.pi
FIELDS = {'R': 'core', 'G': 'body', 'B': 'wash'}
DOWN = 'nozzle at v=0, tip at v=1, centred on u=0.5'
SHAPES = {
    'glasswrights': {'asset': 'lw_drive_plume_glasswrights', 'half_w': 1.3, 'length': 10.0, 'loop': True, 'layout': DOWN, 'channels': FIELDS},
    'chorus': {'asset': 'lw_drive_plume_chorus', 'half_w': 1.3, 'length': 10.0, 'loop': True, 'layout': DOWN, 'channels': FIELDS},
    'eclipse': {'asset': 'lw_drive_plume_eclipse', 'half_w': 1.3, 'length': 10.0, 'loop': True, 'layout': DOWN, 'channels': FIELDS},
    'rcs_glasswrights': {'asset': 'lw_rcs_glasswrights', 'half_w': 1.0, 'length': 5.0, 'loop': False, 'layout': DOWN, 'channels': FIELDS},
    'rcs_chorus': {'asset': 'lw_rcs_chorus', 'half_w': 1.0, 'length': 3.2, 'loop': False, 'layout': DOWN, 'channels': FIELDS},
    'rcs_eclipse': {'asset': 'lw_rcs_eclipse', 'half_w': 1.0, 'length': 2.0, 'loop': False, 'layout': 'ring centred in the tile', 'channels': FIELDS},
}


class Field:
    """The coordinates and reusable shapes one faction's field graph is built from."""

    def __init__(self, kind, graph, looping_noise):
        self.shape = SHAPES[kind]
        self.mat = bpy.data.materials.new(self.shape['asset'])
        self.mat.use_nodes = True
        nt = self.mat.node_tree
        nt.nodes.clear()
        self.g = g = graph(nt)
        self.keys = {}
        self.out = g.node('ShaderNodeOutputMaterial')
        self.tc = g.node('ShaderNodeTexCoord')
        sep = g.node('ShaderNodeSeparateXYZ')
        nt.links.new(self.tc.outputs['Object'], sep.inputs[0])
        self.x, self.y, self.z = sep.outputs[0], sep.outputs[1], sep.outputs[2]
        length = self.shape['length']
        self.s = g.div(g.sub(length * 0.5, self.y), length)
        self.rho = g.math('SQRT', g.add(g.mul(self.x, self.x), g.mul(self.z, self.z)))
        clock = g.node('ShaderNodeValue')
        self.keys['phase'] = clock
        self.t = clock.outputs[0]
        self._looping = looping_noise

    def noise(self, tag, scale, stretch_y, detail, rough, distortion):
        return self._looping(self.g, self.tc, self.keys, tag, scale, stretch_y, detail, rough, distortion)

    def drift_noise(self, scale, stretch_y, detail, rough, distortion, flow, evolve, seed):
        """One noise read that flows down the jet with the burst's clock (a one-shot needs no loop)."""
        g = self.g
        nt = g.nt
        mp = g.node('ShaderNodeMapping', vector_type='POINT')
        nt.links.new(self.tc.outputs['Object'], mp.inputs['Vector'])
        mp.inputs['Scale'].default_value = (1.0, stretch_y, 1.0)
        comb = g.node('ShaderNodeCombineXYZ')
        nt.links.new(g.mul(self.t, flow), comb.inputs[1])
        nt.links.new(comb.outputs[0], mp.inputs['Location'])
        nz = g.node('ShaderNodeTexNoise', noise_dimensions='4D')
        for name, value in (('Scale', scale), ('Detail', detail), ('Roughness', rough), ('Distortion', distortion)):
            nz.inputs[name].default_value = value
        nt.links.new(mp.outputs['Vector'], nz.inputs['Vector'])
        nt.links.new(g.add(g.mul(self.t, evolve), seed), nz.inputs['W'])
        return nz.outputs['Fac']

    def angle(self):
        """Angle round the jet's axis."""
        return self.g.math('ARCTAN2', self.z, self.x)

    def wave(self, cycles_along, steps_per_loop, extra=None):
        """0 to 1 cosine travelling down the jet; steps_per_loop is whole so the loop has no seam."""
        g = self.g
        a = g.sub(g.mul(self.s, cycles_along), g.mul(self.t, float(steps_per_loop)))
        if extra is not None:
            a = g.add(a, extra)
        return g.add(g.mul(g.cos(g.mul(a, TAU)), 0.5), 0.5)

    def saw(self, cycles_along, steps_per_loop, extra):
        """Sharp leading edge, long falling tail, travelling down the jet (a refracted facet)."""
        g = self.g
        a = g.add(g.sub(g.mul(self.s, cycles_along), g.mul(self.t, float(steps_per_loop))), extra)
        return g.math('FRACT', g.add(a, 64.0))

    def side_out(self, lo, hi):
        return self.g.sub(1.0, self.g.smooth(lo, hi, self.rho))

    def tail(self, lo, hi):
        return self.g.sub(1.0, self.g.smooth(lo, hi, self.s))

    def finish(self, core, body, wash):
        g = self.g
        nt = g.nt
        comb = g.node('ShaderNodeCombineXYZ')
        for i, field in enumerate((core, body, wash)):
            nt.links.new(g.maxf(field, 0.0), comb.inputs[i])
        em = g.node('ShaderNodeEmission')
        nt.links.new(comb.outputs[0], em.inputs['Color'])
        nt.links.new(em.outputs[0], self.out.inputs['Volume'])
        return self.mat, self.keys


def _product(g, *terms):
    v = terms[0]
    for t in terms[1:]:
        v = g.mul(v, t)
    return v


def _glass_plume(f):
    g = f.g
    n_body = f.noise('body', 1.1, 0.30, 3.0, 0.50, 0.0)
    n_fine = f.noise('fine', 4.6, 0.50, 3.0, 0.55, 0.0)
    root = g.smooth(0.0, 0.04, f.s)
    ax = g.math('ABSOLUTE', f.x)
    hexa = g.maxf(ax, g.add(g.mul(ax, 0.5), g.mul(g.math('ABSOLUTE', f.z), 0.866)))   # six flat sides, never a soft cone
    rs = g.maxf(g.sub(0.80, g.mul(g.math('POWER', f.s, 1.4), 0.66)), 0.06)
    # core: one straight filament of stored light with slow bright knots, long enough to carry the whole drive
    knots = g.add(0.62, g.mul(g.pow(f.wave(4.0, 1), 3.0), 0.75))
    core = _product(g, g.gauss(f.rho, g.maxf(g.sub(0.17, g.mul(f.s, 0.11)), 0.045)), knots, f.tail(0.34, 0.80), root)
    # body: chevrons refracted inside the six-sided sheath, sharp on the leading edge
    chev = g.pow(g.sub(1.0, f.saw(6.0, 2, g.mul(hexa, -0.55))), 2.6)
    cross = g.pow(g.sub(1.0, f.saw(9.0, 1, g.mul(hexa, 0.85))), 4.0)
    sheath = g.smooth(0.0, 0.16, g.sub(1.0, g.div(hexa, rs)))
    body = _product(g, sheath, g.add(0.06, g.add(chev, g.mul(cross, 0.55))), g.add(0.35, g.mul(g.smooth(0.36, 0.66, n_body), 1.1)),
                    f.tail(0.52, 0.95), root)
    # wash: the sheath's own lit edges, then glints that break free past it
    edge = g.gauss(g.sub(hexa, g.mul(rs, 1.04)), 0.055)
    glints = g.mul(g.smooth(0.66, 0.78, n_fine), g.gauss(f.rho, 0.72))
    wash = _product(g, g.add(g.mul(edge, 0.55), g.mul(glints, 2.4)), g.smooth(0.03, 0.20, f.s), f.tail(0.70, 0.98), f.side_out(0.90, 1.22))
    return core, body, wash


def _chorus_plume(f):
    g = f.g
    n_body = f.noise('body', 0.95, 0.60, 4.0, 0.52, 0.8)
    n_fine = f.noise('fine', 3.0, 0.85, 2.0, 0.45, 0.6)
    n_wash = f.noise('wash', 2.1, 0.90, 2.0, 0.40, 0.2)
    root = g.smooth(0.0, 0.05, f.s)
    # a vessel that swallows: three bulges travel down it each loop step, softened by the tissue's own lumps
    gulp = f.wave(2.6, 1, g.mul(g.sub(n_body, 0.5), 0.35))
    rs = g.maxf(g.mul(g.sub(0.80, g.mul(f.s, 0.42)), g.add(0.60, g.mul(gulp, 0.48))), 0.08)
    inside = g.sub(1.0, g.div(f.rho, rs))
    lumps = g.smooth(0.0, 0.50, g.add(inside, g.mul(g.sub(n_body, 0.5), 0.9)))
    body = _product(g, lumps, g.add(0.30, g.mul(g.pow(gulp, 1.5), 0.9)), g.add(0.45, g.mul(g.smooth(0.30, 0.70, n_fine), 0.8)),
                    f.tail(0.50, 0.90), root, f.side_out(0.90, 1.22))
    # core: wet strands, bright only where each bulge passes
    ridge = g.sub(1.0, g.mul(g.math('ABSOLUTE', g.sub(n_fine, 0.5)), 7.0))
    strands = g.mul(g.pow(g.clamp01(ridge), 2.0), g.smooth(0.10, 0.75, inside))
    core = _product(g, g.add(g.mul(strands, 0.8), g.gauss(f.rho, g.mul(rs, 0.40))), g.add(0.22, g.pow(gulp, 2.5)), f.tail(0.36, 0.74), root)
    # wash: spore motes shed off the wall, round and separate, thinning toward the tip
    motes = g.smooth(0.63, 0.72, n_wash)
    wash = _product(g, g.mul(motes, 1.8), g.gauss(f.rho, g.add(0.62, g.mul(f.s, 0.30))), g.smooth(0.08, 0.38, f.s), f.tail(0.74, 0.99),
                    f.side_out(0.88, 1.20))
    return core, body, wash


def _eclipse_plume(f):
    g = f.g
    n_body = f.noise('body', 1.3, 0.35, 5.0, 0.60, 0.9)
    n_fine = f.noise('fine', 4.0, 0.40, 3.0, 0.50, 0.2)
    root = g.smooth(0.0, 0.04, f.s)
    tube = g.maxf(g.sub(0.62, g.mul(f.s, 0.34)), 0.12)
    wall = g.sub(f.rho, tube)
    # three strands wound round the empty tube; turns is whole round the axis so the spiral closes on itself
    turn = g.div(g.mul(f.angle(), 3.0), TAU)
    wind = f.wave(1.7, 1, g.add(turn, g.mul(g.sub(n_body, 0.5), 1.15)))
    counter = f.wave(2.9, 2, g.add(g.mul(turn, -1.0), g.mul(g.sub(n_fine, 0.5), 0.8)))
    void = g.smooth(0.10, 0.75, g.div(f.rho, tube))                       # the heart stays empty
    core = _product(g, g.pow(wind, 6.0), g.gauss(wall, 0.11), g.add(0.25, g.mul(g.smooth(0.34, 0.66, n_body), 1.1)), f.tail(0.42, 0.84), root, 1.6)
    body = _product(g, g.gauss(wall, 0.20), g.add(0.10, g.add(g.pow(wind, 2.0), g.mul(g.pow(counter, 4.0), 0.5))),
                    g.smooth(0.28, 0.68, n_body), void, f.tail(0.55, 0.95), root)
    # wash: thin ripples slipping off the tube toward the tip, torn by the fine noise
    ring = g.pow(f.wave(4.0, 1, g.add(g.mul(f.rho, -0.45), g.mul(g.sub(n_body, 0.5), 0.30))), 12.0)
    wash = _product(g, ring, g.gauss(g.sub(f.rho, g.add(tube, 0.16)), 0.20), g.smooth(0.42, 0.62, n_fine), g.smooth(0.06, 0.26, f.s),
                    f.tail(0.72, 0.98), f.side_out(0.90, 1.22), 1.5)
    return core, body, wash


def _rise(f, sharp):
    """The burst's length as a share of the tile: snaps out, then holds."""
    g = f.g
    return g.sub(1.0, g.exp(g.mul(f.t, -sharp)))


def _fade(f, lo, hi):
    return f.g.sub(1.0, f.g.smooth(lo, hi, f.t))


def _glass_rcs(f):
    g = f.g
    n = f.drift_noise(2.2, 0.35, 3.0, 0.5, 0.0, 1.6, 0.4, 4.1)
    n_fine = f.drift_noise(6.0, 0.6, 2.0, 0.5, 0.0, 2.4, 0.8, 9.7)
    reach = g.add(0.18, g.mul(_rise(f, 7.0), 0.76))
    along = g.div(f.s, reach)
    root = g.smooth(0.0, 0.05, f.s)
    ends = g.sub(1.0, g.smooth(0.72, 1.0, along))
    spread = g.add(0.06, g.mul(f.s, 0.95))
    u = g.div(f.x, spread)                                  # fan coordinate: straight blades from the vane
    blades = None
    for at, wide, strong, long in ((-0.62, 0.34, 0.75, 0.62), (0.04, 0.42, 1.30, 1.0), (0.58, 0.30, 0.90, 0.78)):
        face = g.sub(1.0, g.math('ABSOLUTE', g.div(g.sub(u, at), wide)))          # a broad blade with one lit flank
        flank = g.add(0.35, g.mul(g.smooth(-0.05, 0.05, g.sub(u, at)), 0.65))
        tip = g.sub(1.0, g.smooth(0.55 * long, long, g.add(along, g.mul(g.sub(1.0, face), 0.30))))
        facet = _product(g, g.smooth(0.0, 0.18, face), flank, tip, strong)
        blades = facet if blades is None else g.maxf(blades, facet)
    depth = g.gauss(f.z, g.add(0.10, g.mul(f.s, 0.35)))
    cut = g.add(0.45, g.mul(g.pow(g.sub(1.0, f.saw(3.0, 1, g.mul(u, 0.35))), 2.0), 1.1))
    core = _product(g, g.gauss(f.rho, 0.16), root, g.sub(1.0, g.smooth(0.10, 0.60, along)), _fade(f, 0.15, 0.62), 1.5)
    body = _product(g, blades, depth, cut, root, ends, g.add(0.5, g.mul(n, 0.9)), _fade(f, 0.30, 0.85))
    shards = g.mul(g.smooth(0.64, 0.74, n_fine), g.gauss(u, 0.95))
    wash = _product(g, shards, depth, g.smooth(0.10, 0.40, f.s), g.smooth(0.12, 0.40, f.t), g.sub(1.0, g.smooth(0.80, 0.99, f.s)),
                    _fade(f, 0.60, 1.0), f.side_out(0.80, 0.98), 2.2)
    return core, body, wash


def _chorus_rcs(f):
    g = f.g
    n = f.drift_noise(1.5, 0.8, 4.0, 0.52, 0.9, 1.1, 0.5, 2.3)
    n_fine = f.drift_noise(3.6, 0.9, 2.0, 0.45, 0.4, 0.9, 0.5, 6.4)
    rise = _rise(f, 3.4)
    head = g.add(0.14, g.mul(rise, 0.50))                   # the bell's centre along the jet
    ball = g.add(0.16, g.mul(rise, 0.52))                   # its radius, in jet radii
    dy = g.mul(g.sub(f.s, head), 3.2)
    r = g.math('SQRT', g.add(g.mul(f.rho, f.rho), g.mul(g.mul(dy, dy), 0.75)))
    rough = g.mul(g.sub(n, 0.5), 0.62)
    shell = g.sub(g.add(r, rough), ball)
    root = g.smooth(0.0, 0.06, f.s)
    stalk = _product(g, g.gauss(f.rho, g.add(0.12, g.mul(f.s, 0.18))), g.sub(1.0, g.smooth(0.0, 1.0, g.div(f.s, head))), _fade(f, 0.15, 0.55))
    cup = g.smooth(-0.25, 0.35, dy)                         # brighter on the leading face: it rolls over, it is not a ball
    film = g.mul(g.gauss(shell, 0.15), g.add(0.35, cup))
    fill = g.mul(g.smooth(0.0, 0.40, g.mul(shell, -1.0)), g.add(0.14, g.mul(g.smooth(0.42, 0.70, n_fine), 0.45)))
    core = _product(g, g.add(g.mul(stalk, 1.2), g.mul(g.gauss(r, g.mul(ball, 0.55)), _fade(f, 0.05, 0.45))), root, 1.1)
    body = _product(g, g.add(film, fill), root, _fade(f, 0.35, 0.95), f.side_out(0.80, 0.97), g.sub(1.0, g.smooth(0.86, 0.98, f.s)))
    motes = g.smooth(0.60, 0.69, n_fine)
    wash = _product(g, motes, g.gauss(g.sub(r, g.mul(ball, 1.08)), 0.26), g.smooth(0.15, 0.50, f.t), _fade(f, 0.65, 1.0),
                    f.side_out(0.80, 0.97), root, g.sub(1.0, g.smooth(0.86, 0.98, f.s)), 1.8)
    return core, body, wash


def _eclipse_rcs(f):
    g = f.g
    # Seen from the front: the ring lies in the picture plane (x, y), thin in z.
    n = f.drift_noise(1.9, 1.0, 5.0, 0.60, 0.8, 0.15, 0.9, 3.6)
    n_fine = f.drift_noise(5.5, 1.0, 3.0, 0.55, 0.3, 0.1, 0.8, 8.8)
    r = g.math('SQRT', g.add(g.mul(f.x, f.x), g.mul(f.y, f.y)))
    thin = g.gauss(f.z, 0.10)
    grow = g.add(0.50, g.mul(_rise(f, 3.0), 0.24))          # the sprite itself opens too; this is the ring inside it
    warped = g.add(r, g.mul(g.sub(n, 0.5), g.add(0.10, g.mul(f.t, 0.22))))
    d = g.sub(warped, grow)
    torn = g.smooth(g.add(0.30, g.mul(f.t, 0.28)), g.add(0.50, g.mul(f.t, 0.24)), n_fine)
    core = _product(g, g.gauss(d, 0.026), torn, thin, _fade(f, 0.25, 0.90), 1.4)
    inner = g.mul(g.smooth(-0.30, 0.0, d), g.sub(1.0, g.smooth(0.0, 0.05, d)))   # a soft lip that falls into the empty heart
    body = _product(g, inner, g.smooth(0.30, 0.66, n), thin, _fade(f, 0.30, 0.95), 0.8)
    echo = g.gauss(g.sub(warped, g.mul(grow, 0.60)), 0.030)
    wash = _product(g, echo, torn, thin, g.smooth(0.10, 0.35, f.t), _fade(f, 0.45, 1.0))
    edge = g.sub(1.0, g.smooth(0.90, 0.98, r))
    return g.mul(core, edge), g.mul(body, edge), g.mul(wash, edge)


BUILDERS = {'glasswrights': _glass_plume, 'chorus': _chorus_plume, 'eclipse': _eclipse_plume,
            'rcs_glasswrights': _glass_rcs, 'rcs_chorus': _chorus_rcs, 'rcs_eclipse': _eclipse_rcs}


def build(kind, graph, looping_noise):
    f = Field(kind, graph, looping_noise)
    return f.finish(*BUILDERS[kind](f))


def set_burst_frame(keys, i, frames):
    keys['phase'].outputs[0].default_value = (i + 0.35) / float(frames)
