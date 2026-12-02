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


def station(c, warp=0.0):
    """World-space X in ship lengths so hull and parts share the same stations."""
    from paint3 import math_, node
    if not hasattr(c, 'contrast_x'):
        xyz = node(c.nt, 'ShaderNodeSeparateXYZ')
        c.nt.links.new(c.geo.outputs['Position'], xyz.inputs[0])
        c.contrast_x = xyz.outputs[0]
    x = c.contrast_x
    if warp:
        # Coarse plate-scale warp for scavenged factions so transitions never look like a ruler line.
        offset = math_(c.nt, 'MULTIPLY', math_(c.nt, 'SUBTRACT', c.noise(6.0, 2), 0.5), 2.0 * warp)
        return math_(c.nt, 'ADD', x, offset)
    return x


def band(c, edges, warp=0.0):
    from paint3 import math_, ramp
    start, inner_start, inner_end, end = edges
    x = station(c, warp)
    return math_(c.nt, 'MULTIPLY', ramp(c.nt, x, start, inner_start), ramp(c.nt, x, end, inner_end))


def colour(c, stack, zone, group, col):
    """Reassign broad paint values while keeping seams, AO, wear, creases and strands intact."""
    name = variant()
    if not name:
        return col
    profile = stack.CONTRAST_PILOT
    from paint3 import math_, mixc, mulc, ramp
    from paint_colors import LIGHT_GAIN, lin_raw
    nt = c.nt

    if zone in profile.get('recess', ()):
        if name == 'contrast_b' and zone in profile.get('belt_recess_exempt', ()):
            # Keep B's midship organic hide belt un-darkened while grounding bow and stern hide.
            belt = band(c, profile['belt'], profile.get('warp', 0.0))
            gain = math_(nt, 'ADD', profile['shadow'], math_(nt, 'MULTIPLY', belt, 1.0 - profile['shadow']))
            return mulc(nt, col, gain)
        return mulc(nt, col, profile['shadow'])

    armour = profile['armour'] if group == 'H' else profile.get('part_armour', ())
    if zone not in armour:
        return col

    # Broad flanks (nz ~ 0) carry ~92 percent of the macro contrast at the 34-degree battle camera;
    # only deep downward belly faces fade back to grounded shadow.
    upper = ramp(nt, c.nz, -0.70, 0.15)
    warp = profile.get('warp', 0.0)
    x = station(c, warp)

    if profile.get('mode') == 'scale':
        # Preserve fine surface detail already baked into col by custom surface_layers (pearl strands,
        # silver lines, keratin grooves and hide pores) by multiplying with a smooth RGB gain field.
        aft, *rest = profile['gains']
        gains = mixc(nt, aft, aft, 0.0)
        for edges, gain_rgb in zip(profile['steps'], rest):
            gains = mixc(nt, gains, gain_rgb, ramp(nt, x, *edges))
        if name == 'contrast_b' and zone in profile.get('accent_zones', ()) and 'mark_gain' in profile:
            belt = math_(nt, 'MULTIPLY', band(c, profile['belt'], warp), profile.get('mark_mix', 0.90))
            gains = mixc(nt, gains, profile['mark_gain'], belt)
        face_gain = mixc(nt, (1.0, 1.0, 1.0), gains, upper)
        return mulc(nt, col, face_gain)

    # Standard metal/painted stacks: runs right after patchwork so rivets, grime, rust, AO cavities,
    # black panel seams, decals and bare-metal edge wear all layer cleanly on top.
    divisor = LIGHT_GAIN * (getattr(stack, 'LIFT', 1.0) if profile.get('divide_lift') else 1.0)

    def albedo(rgb):
        return tuple(channel / divisor for channel in lin_raw(rgb))

    aft, *rest = map(albedo, profile['tones'])
    blocks = mixc(nt, aft, aft, 0.0)
    for edges, tone in zip(profile['steps'], rest):
        blocks = mixc(nt, blocks, tone, ramp(nt, x, *edges))
    if name == 'contrast_b' and zone in profile.get('accent_zones', ()):
        belt = math_(nt, 'MULTIPLY', band(c, profile['belt'], warp), profile.get('mark_mix', 0.92))
        blocks = mixc(nt, blocks, albedo(profile['mark']), belt)
    return mixc(nt, col, blocks, math_(nt, 'MULTIPLY', upper, profile.get('mix', 0.84)))
