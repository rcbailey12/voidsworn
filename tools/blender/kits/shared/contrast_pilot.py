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
    """Read the faction colour only for B, before creating any material nodes."""
    name = variant()
    if not name:
        return
    profile = getattr(stack, 'CONTRAST_PILOT', None)
    if profile is None:
        raise ValueError(f'{name} is not supported by {stack.__name__}')
    if name == 'contrast_b' and profile.get('accent_zones'):
        rgb = accent_rgb(*profile['accent'])
        stack.contrast_tint = tuple(v / max(rgb) for v in rgb)


def band(c, edges):
    from paint3 import math_, ramp
    start, inner_start, inner_end, end = edges
    return math_(c.nt, 'MULTIPLY', ramp(c.nt, c.x, start, inner_start), ramp(c.nt, c.x, end, inner_end))


def colour(c, stack, zone, group, col):
    """Reassign broad paint values, without changing AO, roughness, normals, lights or detail patterns."""
    name = variant()
    if not name:
        return col
    profile = getattr(stack, 'CONTRAST_PILOT', {})
    from paint3 import math_, mixc, mulc, node, ramp
    nt = c.nt
    if zone in profile.get('recess', ()):
        return mulc(nt, col, profile['shadow'])
    if group != 'H' or zone not in profile['armour']:
        return col

    # Broad bevels and deck faces, not flat stripes across engines, exposed cores, or inset fittings.
    upper = ramp(nt, c.nz, -0.08, 0.55)
    prow = ramp(nt, c.x, *profile['prow'])
    mid = band(c, profile['mid'])
    stern = ramp(nt, c.x, *profile['stern'])
    field, bow, deck, aft = profile['values']
    gain = field
    for mask, peak in ((prow, bow), (mid, deck), (stern, aft)):
        gain = math_(nt, 'ADD', gain, math_(nt, 'MULTIPLY', mask, peak - field))
    face_gain = math_(nt, 'ADD', 1.0, math_(nt, 'MULTIPLY', upper, math_(nt, 'SUBTRACT', gain, 1.0)))
    col = mulc(nt, col, face_gain)
    if name == 'contrast_b' and zone in profile.get('accent_zones', ()):
        # Keep A's local value, even inside the band. Scratches and strata still cross it.
        tint = stack.contrast_tint
        tint_luma = sum(v * weight for v, weight in zip(tint, (.2126, .7152, .0722)))
        value = node(nt, 'ShaderNodeRGBToBW')
        nt.links.new(col, value.inputs[0])
        tint_gain = math_(nt, 'DIVIDE', value.outputs[0], tint_luma)
        coloured = mulc(nt, mixc(nt, tint, tint, 0.0), tint_gain)
        belt = math_(nt, 'MULTIPLY', band(c, profile['belt']), upper)
        col = mixc(nt, col, coloured, math_(nt, 'MULTIPLY', belt, .60))
    return col
