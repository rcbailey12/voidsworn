"""Analytic surface relief for the normal and ORM bakes, in ship lengths.

Factions place their own tools. The same shaped mask drives the height, local
occlusion and material finish. It is not a trim tile and never displaces the
exported mesh or adds a surface for the death cut to classify.
"""


class ToolProfiles:
    def __init__(self, ctx):
        self.ctx = ctx
        self.features = []

    def op(self, operation, *args):
        from paint_stack import math_
        return math_(self.ctx.nt, operation, *args)

    def fade(self, value, start, end):
        from paint_stack import ramp
        return ramp(self.ctx.nt, value, start, end)

    def offset(self, coord, at):
        return self.op('ABSOLUTE', self.op('SUBTRACT', coord, at))

    def profile(self, distance, radius):
        return self.fade(distance, radius, radius * .35)

    def box_distance(self, u, v, half_u, half_v, bevel=0):
        """Signed distance to a rectangular or clipped-corner tool outline."""
        a = self.op('SUBTRACT', u, half_u)
        b = self.op('SUBTRACT', v, half_v)
        d = self.op('MAXIMUM', a, b)
        if bevel:
            diagonal = self.op('ADD', self.op('ADD', a, b), bevel)
            d = self.op('MAXIMUM', d, self.op('MULTIPLY', diagonal, .7071))
        return d

    def round_distance(self, u, v):
        return self.op('SQRT', self.op('ADD', self.op('MULTIPLY', u, u), self.op('MULTIPLY', v, v)))

    def add(self, mask, *, height=0., ao=0., rough=0., tone=0.):
        self.features.append((mask, height, ao, rough, tone))

    def apply(self, colour, height, rough):
        from paint_stack import mulc
        occ = None
        for mask, depth, shadow, finish, value in self.features:
            if depth:
                height = self.op('ADD', height, self.op('MULTIPLY', mask, depth))
            if shadow:
                local = self.op('SUBTRACT', 1, self.op('MULTIPLY', mask, shadow))
                occ = local if occ is None else self.op('MULTIPLY', occ, local)
            if finish:
                rough = self.op('ADD', rough, self.op('MULTIPLY', mask, finish))
            if value:
                gain = self.op('ADD', 1, self.op('MULTIPLY', mask, value))
                colour = mulc(self.ctx.nt, colour, gain)
        return colour, height, rough, occ
