"""R523, finish-detail layout (Option A) active by default for the six pilot hulls.

Distances are in ship lengths. Set R209_PAINT_VARIANT=control to compare against the
pre-R523 baseline, or R209_PAINT_VARIANT=contrast_a to opt another supported hull in.
"""

import os
from pathlib import Path


PILOT_CELLS = frozenset({'S10', 'H10', 'E12', 'A19', 'GP1', 'C13'})
PILOT_SHIPS = frozenset({
    'voidsworn_S10', 'hegemony_H10', 'deathless_E12',
    'corsair_A19', 'ithar_GP1', 'chorus_C13',
})
VARIANTS = ('contrast_a', 'control')
ENV = 'R209_PAINT_VARIANT'
_CURRENT_CELL = None


def _env_variant():
    name = os.environ.get(ENV, '').strip()
    if name and name not in VARIANTS:
        raise ValueError(f'{ENV}={name!r}: use {", ".join(VARIANTS)} or leave it unset')
    return name


def is_pilot(cell=None):
    """True only for the six pilot hulls (default-on scope for R523)."""
    active_cell = cell if cell is not None else _CURRENT_CELL
    if active_cell:
        return active_cell in PILOT_CELLS
    ship = os.environ.get('R209_SHIP', '').strip()
    if ship:
        return Path(ship).stem in PILOT_SHIPS
    return False


def variant(cell=None):
    """Return 'contrast_a' when Option A finish detail is active, else ''."""
    env = _env_variant()
    if env == 'control':
        return ''
    if env == 'contrast_a':
        return 'contrast_a'
    return 'contrast_a' if is_pilot(cell) else ''


def active(cell=None):
    return variant(cell) == 'contrast_a'


def report_variant(cell=None):
    """Label recorded in bake JSON: 'contrast_a', 'control', or '' for untouched non-pilots."""
    env = _env_variant()
    if env == 'control':
        return 'control'
    return variant(cell)


def prepare(stack, cell=None):
    """Set the active cell and reject an unsupported stack before starting the bake."""
    global _CURRENT_CELL
    _CURRENT_CELL = cell
    if active(cell) and not hasattr(stack, 'CONTRAST_PILOT'):
        raise ValueError(f'contrast_a is not supported by {stack.__name__}')


def reset():
    """Clear per-bake cell state after paint_stack.run finishes."""
    global _CURRENT_CELL
    _CURRENT_CELL = None


def setting(stack, key, default):
    """Read an Option A finish parameter from stack.CONTRAST_PILOT when active."""
    if not active():
        return default
    return stack.CONTRAST_PILOT.get(key, default)


def station(c, warp=0.0):
    """World-space X in ship lengths so hull and parts share the same stations."""
    from paint3 import math_, node
    if not hasattr(c, 'contrast_x'):
        xyz = node(c.nt, 'ShaderNodeSeparateXYZ')
        c.nt.links.new(c.geo.outputs['Position'], xyz.inputs[0])
        c.contrast_x = xyz.outputs[0]
    x = c.contrast_x
    if warp:
        # Coarse plate-scale warp for scavenged factions so transitions follow jagged seams.
        offset = math_(c.nt, 'MULTIPLY', math_(c.nt, 'SUBTRACT', c.noise(6.0, 2), 0.5), 2.0 * warp)
        return math_(c.nt, 'ADD', x, offset)
    return x


def plate_hash(c, mul=1.0, add=0.0):
    """Per-plate 0..1 random socket aligned to the faction panel grid or mesh islands."""
    from paint3 import math_
    base = getattr(c, 'plate_rand', None)
    if base is None:
        base = c.geo.outputs['Random Per Island']
    if mul == 1.0 and add == 0.0:
        return base
    return math_(c.nt, 'FRACT', math_(c.nt, 'ADD', math_(c.nt, 'MULTIPLY', base, mul), add))


def _in_armour(profile, zone, group):
    armour = profile['armour'] if group == 'H' else profile.get('part_armour', ())
    return zone in armour


def colour(c, stack, zone, group, col):
    """Preserve each faction's colour scheme while adding per-plate value steps and gentle form support."""
    if not active():
        return col
    profile = stack.CONTRAST_PILOT
    from paint3 import math_, mixc, mulc, ramp
    nt = c.nt

    if zone in profile.get('recess', ()):
        return mulc(nt, col, profile.get('shadow', 0.65))

    if not _in_armour(profile, zone, group):
        return col

    # Broad flanks (nz ~ 0) carry ~92 percent of the finish response at the 34-degree battle camera;
    # only deep downward belly faces fade back to grounded shadow.
    upper = ramp(nt, c.nz, -0.70, 0.15)
    warp = profile.get('warp', 0.0)
    x = station(c, warp)

    # Gentle supportive bow-to-stern value gradient using multiplicative scaling so every faction
    # keeps its exact authored palette, hue relationships, patchwork, and detail contrast floors.
    aft, *rest = profile['gains']
    gains = mixc(nt, aft, aft, 0.0)
    for edges, gain_rgb in zip(profile['steps'], rest):
        gains = mixc(nt, gains, gain_rgb, ramp(nt, x, *edges))
    face_gain = mixc(nt, (1.0, 1.0, 1.0), gains, upper)
    col = mulc(nt, col, face_gain)

    # Crisp per-plate value variation aligned to the ship's real panel grid / authored plate islands.
    plate_val = profile.get('plate_val', 0.0)
    if plate_val > 0.0:
        pr = plate_hash(c)
        step = math_(nt, 'ADD', 1.0, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', pr, 0.5), 2.0 * plate_val))
        col = mulc(nt, col, step)

    # Subtle alternating step across authored hull module joints (real t_lines / module bands).
    mod_val = profile.get('module_val', 0.0)
    if mod_val > 0.0 and group == 'H' and hasattr(c, 'shell_module'):
        odd = math_(nt, 'MODULO', c.shell_module, 2.0)
        mstep = math_(nt, 'ADD', 1.0 - mod_val * 0.5, math_(nt, 'MULTIPLY', odd, mod_val))
        col = mulc(nt, col, mstep)

    return col


def surface(c, stack, zone, group, rough, metal):
    """Per-plate roughness and metallic finish variation so adjacent plates catch light differently."""
    if not active():
        return rough, metal
    profile = stack.CONTRAST_PILOT
    if not _in_armour(profile, zone, group):
        return rough, metal
    from paint3 import math_
    nt = c.nt
    plate_rough = profile.get('plate_rough', 0.0)
    if plate_rough > 0.0:
        pr = plate_hash(c, 3.71, 0.29)
        rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', pr, 0.5), 2.0 * plate_rough))
    plate_metal = profile.get('plate_metal', 0.0)
    if plate_metal > 0.0:
        # Scale metallic variation down on coated satin zones so the two-sided PBR split stays intact.
        base_m = metal if isinstance(metal, (int, float)) else 0.5
        if base_m > 0.05:
            scale = min(1.0, base_m / 0.45)
            pm = plate_hash(c, 7.13, 0.53)
            metal = math_(nt, 'ADD', metal,
                          math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', pm, 0.5), 2.0 * plate_metal * scale),
                          clamp=True)
    return rough, metal


def seam_lip(c, stack, zone, group, col, height, rough, cav):
    """Subtle light-catching bevel lip right beside panel seams on metal armour."""
    if not active():
        return col, height, rough
    profile = stack.CONTRAST_PILOT
    lip_glint = profile.get('seam_lip_glint', 0.0)
    lip = getattr(c, 'seam_lip', None)
    if lip is None or lip_glint <= 0.0 or not _in_armour(profile, zone, group):
        return col, height, rough
    from paint3 import math_, mixc
    nt = c.nt
    w = math_(nt, 'MULTIPLY', lip, cav, clamp=True)
    col = mixc(nt, col, stack.BARE, math_(nt, 'MULTIPLY', w, lip_glint))
    rough = math_(nt, 'SUBTRACT', rough, math_(nt, 'MULTIPLY', w, profile.get('seam_lip_rough', 0.08)))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', w, profile.get('seam_lip_height', 0.14)))
    return col, height, rough


def edge_wear(c, stack, zone, group, wear, wear_amt, cav):
    """Crisp continuous bevel catchlight on exposed convex edges (metal factions only)."""
    if not active():
        return wear
    profile = stack.CONTRAST_PILOT
    glint = profile.get('edge_glint', 0.0)
    if glint <= 0.0 or zone in profile.get('recess', ()):
        return wear
    from paint3 import math_
    nt = c.nt
    scale = min(1.0, float(wear_amt))
    if scale <= 0.0:
        return wear
    edge = c.edge
    macro_r = profile.get('macro_edge_radius', 0.0)
    if macro_r > 0.0:
        macro_g = profile.get('macro_edge_gain', 22.0)
        macro = math_(nt, 'MULTIPLY', c.bevel_edge(macro_r, macro_g), cav, clamp=True)
        edge = math_(nt, 'MAXIMUM', edge, macro)
    bevel = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', edge, cav), glint * scale, clamp=True)
    return math_(nt, 'MAXIMUM', wear, bevel)
