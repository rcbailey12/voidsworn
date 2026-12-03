"""R523/R526, opt-in finish-detail layout (Option A) for the six pilot hulls.

Distances are in ship lengths. R526 keeps the old finish on ordinary bakes until a whole
faction is ready: leaving R209_PAINT_VARIANT unset keeps the old finish on every recipe,
including the six pilots. The capture scripts opt in with R209_PAINT_VARIANT=contrast_a
and a private R209_CONTRAST_PREVIEW_ROOT. R209_PAINT_VARIANT=control is an explicit baseline.
"""

import json
import math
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
PREVIEW_ROOT = 'R209_CONTRAST_PREVIEW_ROOT'
BLEND_VARIANT = 'r209_paint_variant'
_BAKE = None


def _env_variant():
    name = os.environ.get(ENV, '').strip()
    if name and name not in VARIANTS:
        raise ValueError(f'{ENV}={name!r}: use {", ".join(VARIANTS)} or leave it unset')
    return name


def require_preview(*paths):
    """Require an explicit preview root and keep any given paths inside it."""
    root = Path(os.environ.get(PREVIEW_ROOT, '').strip())
    if not root.is_absolute():
        raise ValueError(f'contrast_a needs an absolute private preview root ({PREVIEW_ROOT})')
    if paths:
        root = root.resolve()
        for path in paths:
            if not Path(path).resolve().is_relative_to(root):
                raise ValueError(f'contrast_a preview path {path} is outside {root}')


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
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
    except FileNotFoundError:
        return stem, None, None
    except (OSError, ValueError) as exc:
        raise ValueError(f'cannot read recipe {ship!r}: {exc}') from exc
    if not isinstance(data, dict):
        raise ValueError(f'recipe {ship!r} must be a JSON object')
    return stem, data.get('cell'), data.get('sheet')


def _validate_cell(cell, stem, recipe_cell):
    """Reject a CLI cell label that disagrees with the active recipe."""
    if cell is None or not stem:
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


def _validate_profile(profile, stack_name=''):
    """One gentle neutral gradient, with the visible separation left to the PBR response."""
    for key, lo, hi in (('albedo_bias', 0.0, .12), ('fore_roughness', -.18, .18),
                        ('exposed_metal', -.25, .15), ('recess_roughness', 0.0, .25),
                        ('cavity_ao', 0.0, .45), ('rough_floor', 0.0, .55)):
        value = profile.get(key, 0.0)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or not lo <= value <= hi:
            raise ValueError(f'{stack_name}: {key} must be a scalar from {lo} to {hi} (got {value!r})')


def is_pilot(cell=None):
    """True only for a readable pilot recipe with exact cell and sheet metadata."""
    active_cell = _BAKE[0] if cell is None and _BAKE is not None else cell
    stem, recipe_cell, recipe_sheet = _recipe_info()
    if not stem:
        return False
    _validate_cell(active_cell, stem, recipe_cell)
    expected_cell = PILOT_RECIPES.get(stem)
    return expected_cell is not None and recipe_cell == expected_cell and recipe_sheet == stem


def variant(cell=None):
    """Return 'contrast_a' only for an opted-in preview of a verified pilot recipe."""
    return 'contrast_a' if report_variant(cell) == 'contrast_a' else ''


def active(cell=None):
    return variant(cell) == 'contrast_a'


def report_variant(cell=None):
    """Label recorded in bake JSON: 'contrast_a', 'control', or '' for ordinary default bakes."""
    if _BAKE is not None and (cell is None or cell == _BAKE[0]):
        return _BAKE[1]
    env = _env_variant()
    if env == 'contrast_a':
        require_preview()
    pilot = is_pilot(cell)
    if env == 'contrast_a' and not pilot:
        ship = os.environ.get('R209_SHIP', '').strip() or '<unset>'
        raise ValueError(f'{ENV}=contrast_a needs one of the six readable pilot recipes with exact cell and sheet (got {ship!r})')
    return env


def prepare(stack, cell=None):
    """Validate and pin the variant once for the bake, and mark the saved Blender scene."""
    global _BAKE
    reset()
    label = report_variant(cell)
    if label == 'contrast_a':
        if not hasattr(stack, 'CONTRAST_PILOT'):
            raise ValueError(f'contrast_a is not supported by {stack.__name__}')
        _validate_profile(stack.CONTRAST_PILOT, getattr(stack, '__name__', 'stack'))
    import bpy
    scene = bpy.context.scene
    if label == 'contrast_a':
        scene[BLEND_VARIANT] = label
    elif BLEND_VARIANT in scene:
        del scene[BLEND_VARIANT]
    _BAKE = (cell, label)


def reset():
    """Clear in-process state after paint_stack.run; keep the mark on the baked scene."""
    global _BAKE
    _BAKE = None


def _station_blend(c):
    """One smooth transition over the full hull, in shared, normalized ship space."""
    from paint3 import node, ramp
    if not hasattr(c, 'contrast_station'):
        xyz = node(c.nt, 'ShaderNodeSeparateXYZ')
        c.nt.links.new(c.geo.outputs['Position'], xyz.inputs[0])
        c.contrast_station = ramp(c.nt, xyz.outputs[0], -.50, .50)
    return c.contrast_station


def _open_face(c):
    """Continuous geometric shelter, independent of the direction of the scene light."""
    from paint3 import math_, ramp
    if not hasattr(c, 'contrast_open'):
        occ = math_(c.nt, 'MULTIPLY', c.ao, math_(c.nt, 'ADD', .5, math_(c.nt, 'MULTIPLY', c.aol, .5)))
        c.contrast_open = ramp(c.nt, occ, .35, .96)
    return c.contrast_open


def _in_armour(profile, zone, group):
    return zone in (profile['armour'] if group == 'H' else profile.get('part_armour', ()))


def colour(c, stack, zone, group, col):
    """A small neutral finish bias over the length, with no static cavity shadow."""
    if not active():
        return col
    profile = stack.CONTRAST_PILOT
    bias = profile.get('albedo_bias', 0.0)
    if not bias or not _in_armour(profile, zone, group):
        return col
    from paint3 import math_, mulc, node
    nt = c.nt
    t = _station_blend(c)
    gain = math_(nt, 'ADD', 1.0 - bias, math_(nt, 'MULTIPLY', t, 2.0 * bias))
    # Reduce only the positive bias on finishes already at their palette cap.
    # One scalar keeps the hue and never introduces a new clipped RGB channel.
    rgb = node(nt, 'ShaderNodeSeparateColor')
    nt.links.new(col, rgb.inputs[0])
    headroom = [math_(nt, 'DIVIDE', cap, math_(nt, 'MAXIMUM', rgb.outputs[i], .001))
                for i, cap in enumerate(getattr(stack, 'CAP_LIN', (1.0, 1.0, 1.0)))]
    limit = math_(nt, 'MINIMUM', headroom[0], math_(nt, 'MINIMUM', headroom[1], headroom[2]))
    return mulc(nt, col, math_(nt, 'MINIMUM', gain, math_(nt, 'MAXIMUM', 1.0, limit)))


def surface(c, stack, zone, group, rough, metal):
    """Grade the exposed finish, not the lighting. The real key reveals the shaped faces."""
    if not active():
        return rough, metal
    profile = stack.CONTRAST_PILOT
    armour = _in_armour(profile, zone, group)
    if not armour and zone not in profile.get('recess', ()):
        return rough, metal
    from paint3 import math_
    nt = c.nt
    open_face = _open_face(c)
    cavity = math_(nt, 'SUBTRACT', 1.0, open_face)
    if amount := profile.get('recess_roughness', 0.0):
        rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', cavity, amount), clamp=True)
    if armour:
        finish = math_(nt, 'MULTIPLY', open_face, _station_blend(c))
        if delta := profile.get('fore_roughness', 0.0):
            rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', finish, delta), clamp=True)
        if delta := profile.get('exposed_metal', 0.0):
            metal = math_(nt, 'ADD', metal, math_(nt, 'MULTIPLY', open_face, delta), clamp=True)
        if zone in profile.get('metal_bounds', {}):
            lo, hi = profile['metal_bounds'][zone]
            metal = math_(nt, 'MAXIMUM', math_(nt, 'MINIMUM', metal, hi), lo)
    return rough, metal


def floor_roughness(c, stack, zone, group, rough):
    """Keep the broad reflection soft even where the wear layer exposes bare metal."""
    if not active():
        return rough
    profile = stack.CONTRAST_PILOT
    floor = profile.get('rough_floor', 0.0)
    if not floor or not _in_armour(profile, zone, group):
        return rough
    from paint3 import math_
    return math_(c.nt, 'MAXIMUM', rough, floor)


def occlusion(c, stack, zone, group, ao):
    """Deepen the ORM cavity channel only in occluded geometry, never as an albedo band."""
    if not active():
        return ao
    profile = stack.CONTRAST_PILOT
    strength = profile.get('cavity_ao', 0.0)
    if not strength or not (_in_armour(profile, zone, group) or zone in profile.get('recess', ())):
        return ao
    from paint3 import math_
    return math_(c.nt, 'POWER', ao, 1.0 + strength)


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
    bevel = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', c.edge, cav), glint * scale, clamp=True)
    return math_(nt, 'MAXIMUM', wear, bevel)
