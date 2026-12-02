"""R523/R526, opt-in finish-detail layout (Option A) for the six pilot hulls.

Distances are in ship lengths. R526 keeps the old finish on ordinary bakes until a whole
faction is ready: leaving R209_PAINT_VARIANT unset keeps the old finish on every recipe,
including the six pilots. Set R209_PAINT_VARIANT=contrast_a to enable Option A on the six
pilot recipes in R209_SHIP (rejected on non-pilots), or R209_PAINT_VARIANT=control for an
explicit baseline capture.
"""

import json
import os
from pathlib import Path


PILOT_RECIPES = {
    'voidsworn_S10': 'S10',
    'hegemony_H10': 'H10',
    'deathless_E12': 'E12',
    'corsair_A19': 'A19',
    'ithar_GP1': 'GP1',
    'chorus_C13': 'C13',
}
PILOT_CELLS = frozenset(PILOT_RECIPES.values())
PILOT_SHIPS = frozenset(PILOT_RECIPES)
VARIANTS = ('contrast_a', 'control')
ENV = 'R209_PAINT_VARIANT'
_CURRENT_CELL = None


def _env_variant():
    name = os.environ.get(ENV, '').strip()
    if name and name not in VARIANTS:
        raise ValueError(f'{ENV}={name!r}: use {", ".join(VARIANTS)} or leave it unset')
    return name


_RECIPE_CACHE = {}


def _recipe_info():
    """Read (stem, cell, sheet) from the active R209_SHIP recipe JSON, once per recipe path.

    Callers sit in per-vertex loops (Glasswright mosaic tint), so the JSON is read once and
    cached by path and modification time instead of reopened for every vertex.
    """
    ship = os.environ.get('R209_SHIP', '').strip()
    if not ship:
        return None, None, None
    try:
        mtime = Path(ship).stat().st_mtime_ns
    except OSError:
        mtime = None
    key = (ship, mtime)
    hit = _RECIPE_CACHE.get(key)
    if hit is None:
        hit = _read_recipe(ship)
        _RECIPE_CACHE.clear()
        _RECIPE_CACHE[key] = hit
    return hit


def _read_recipe(ship):
    path = Path(ship)
    stem = path.stem
    recipe_cell = None
    recipe_sheet = None
    if path.is_file():
        data = json.loads(path.read_text(encoding='utf-8'))
        recipe_cell = data.get('cell')
        recipe_sheet = data.get('sheet')
    return stem, recipe_cell, recipe_sheet


def _validate_cell(cell, stem, recipe_cell):
    """Reject a CLI cell label that disagrees with the active recipe."""
    if not cell or not stem:
        return
    if recipe_cell:
        if cell != recipe_cell:
            raise ValueError(f'cell {cell!r} does not match recipe {stem!r} cell {recipe_cell!r}')
        return
    expected = PILOT_RECIPES.get(stem)
    if expected is not None and cell != expected:
        raise ValueError(f'cell {cell!r} does not match pilot recipe {stem!r} cell {expected!r}')
    if expected is None and cell in PILOT_CELLS:
        raise ValueError(f'pilot cell {cell!r} does not match non-pilot recipe {stem!r}')


def _validate_gains(profile, stack_name=''):
    """R523: zone gains are positive neutral scalars only (never RGB tint triples)."""
    gains = profile.get('gains')
    steps = profile.get('steps', ())
    if not gains or len(gains) != len(steps) + 1:
        raise ValueError(f'{stack_name}: gains length must equal len(steps) + 1')
    for g in gains:
        if isinstance(g, bool) or not isinstance(g, (int, float)) or g <= 0:
            raise ValueError(f'{stack_name}: zone gain {g!r} must be a positive neutral scalar')


def is_pilot(cell=None):
    """True only when R209_SHIP names one of the six pilot recipes and any cell matches."""
    active_cell = cell if cell is not None else _CURRENT_CELL
    stem, recipe_cell, recipe_sheet = _recipe_info()
    if not stem:
        return False
    if active_cell:
        _validate_cell(active_cell, stem, recipe_cell)
    expected_cell = PILOT_RECIPES.get(stem)
    if expected_cell is None:
        return False
    if recipe_cell is not None and recipe_cell != expected_cell:
        return False
    if recipe_sheet is not None and recipe_sheet != stem:
        return False
    return True


def variant(cell=None):
    """Return 'contrast_a' only when explicitly opted in on one of the six pilot recipes."""
    env = _env_variant()
    pilot = is_pilot(cell)
    if env == 'contrast_a':
        if not pilot:
            ship = os.environ.get('R209_SHIP', '').strip() or '<unset>'
            raise ValueError(f'{ENV}=contrast_a is restricted to the six pilot recipes (got {ship!r})')
        return 'contrast_a'
    return ''


def active(cell=None):
    return variant(cell) == 'contrast_a'


def report_variant(cell=None):
    """Label recorded in bake JSON: 'contrast_a', 'control', or '' for ordinary default bakes."""
    env = _env_variant()
    active_variant = variant(cell)
    if env == 'control':
        return 'control'
    return active_variant


def prepare(stack, cell=None):
    """Set the active cell and validate recipe gating and neutral scalar gains before baking."""
    global _CURRENT_CELL
    _CURRENT_CELL = cell
    if active(cell):
        if not hasattr(stack, 'CONTRAST_PILOT'):
            raise ValueError(f'contrast_a is not supported by {stack.__name__}')
        _validate_gains(stack.CONTRAST_PILOT, getattr(stack, '__name__', 'stack'))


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
    from paint3 import math_, mulc, ramp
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

    # Gentle supportive bow-to-stern value gradient using neutral scalar scaling only so every
    # faction keeps its exact authored palette, hue relationships, patchwork, and contrast floors.
    _validate_gains(profile, getattr(stack, '__name__', 'stack'))
    aft, *rest = profile['gains']
    gain = float(aft)
    for edges, target in zip(profile['steps'], rest):
        t = ramp(nt, x, *edges)
        gain = math_(nt, 'ADD', gain, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', float(target), gain), t))
    face_gain = math_(nt, 'ADD', 1.0, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', gain, 1.0), upper))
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
        # Scale metallic variation down on coated satin zones and clamp inside each zone's PBR band.
        base_m = metal if isinstance(metal, (int, float)) else 0.5
        if base_m > 0.05:
            scale = min(1.0, base_m / 0.45)
            pm = plate_hash(c, 7.13, 0.53)
            metal = math_(nt, 'ADD', metal,
                          math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', pm, 0.5), 2.0 * plate_metal * scale),
                          clamp=True)
            bounds = profile.get('metal_bounds', {}).get(zone)
            if bounds is not None:
                lo_m, hi_m = bounds
                metal = math_(nt, 'MAXIMUM', math_(nt, 'MINIMUM', metal, float(hi_m)), float(lo_m))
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
