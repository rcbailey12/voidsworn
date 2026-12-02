"""R509, opt-in exterior paint layout for the faction stacks. Distances are in ship lengths."""

import json
import os
from functools import lru_cache
from pathlib import Path


VARIANTS = ('contrast_a', 'contrast_b')
ENV = 'R209_PAINT_VARIANT'
LOOKS = Path(__file__).resolve().parents[4] / 'godot' / 'fx' / 'faction_looks.json'


def variant():
    name = os.environ.get(ENV, '')
    if name and name not in VARIANTS:
        raise ValueError(f'{ENV}={name!r}: use {", ".join(VARIANTS)} or leave it unset')
    return name


@lru_cache(maxsize=None)
def accent_rgb(faction, key):
    return tuple(json.loads(LOOKS.read_text(encoding='utf-8'))[faction][key])


def prepare(stack):
    """Reject an unsupported stack before starting the bake."""
    name = variant()
    if name and not hasattr(stack, 'CONTRAST_PILOT'):
        raise ValueError(f'{name} is not supported by {stack.__name__}')


def station(c):
    # The sheet contract sets scene space to ship lengths. Hull and parts must
    # use the same X even when the active object of the joined bake copy differs.
    from paint3 import node
    if not hasattr(c, 'contrast_x'):
        xyz = node(c.nt, 'ShaderNodeSeparateXYZ')
        c.nt.links.new(c.geo.outputs['Position'], xyz.inputs[0])
        c.contrast_x = xyz.outputs[0]
    return c.contrast_x


def band(c, edges):
    from paint3 import math_, ramp
    start, inner_start, inner_end, end = edges
    x = station(c)
    return math_(c.nt, 'MULTIPLY', ramp(c.nt, x, start, inner_start), ramp(c.nt, x, end, inner_end))


def colour(c, stack, zone, group, col):
    """Reassign broad paint values, without changing AO, roughness, normals, lights or detail patterns."""
    name = variant()
    if not name:
        return col
    profile = stack.CONTRAST_PILOT
    from paint3 import math_, mixc, mulc, ramp
    from paint_colors import LIGHT_GAIN, lin_raw
    nt = c.nt
    if zone in profile.get('recess', ()):
        return mulc(nt, col, profile['shadow'])
    armour = profile['armour'] if group == 'H' else profile.get('part_armour', ())
    if zone not in armour:
        return col

    divisor = LIGHT_GAIN * stack.LIFT if profile.get('show_tones') else 1.0

    def albedo(rgb):
        return tuple(channel / divisor for channel in lin_raw(rgb))

    # A uses explicit albedo targets. Multiplying the original dark paint
    # barely moved it, and left most of the visible fittings unchanged.
    # Keep the source pattern in the mix and leave wear and decals on top.
    upper = ramp(nt, c.nz, -.62, .22)
    x = station(c)
    aft, *rest = map(albedo, profile['tones'])
    blocks = aft
    for edges, tone in zip(profile['steps'], rest):
        blocks = mixc(nt, blocks, tone, ramp(nt, x, *edges))
    if name == 'contrast_b' and zone in profile.get('accent_zones', ()):
        # Change the underlying paint target, not the source detail that crosses it.
        belt = math_(nt, 'MULTIPLY', band(c, profile['belt']), .85)
        blocks = mixc(nt, blocks, albedo(profile['mark']), belt)
    return mixc(nt, col, blocks, math_(nt, 'MULTIPLY', upper, .79))
