"""Stage 7 texture map size policy (R411, R555, R592; plain Python, no bpy)."""

from pathlib import Path
import sys
from typing import NamedTuple

SHARED = Path(__file__).resolve().parents[1] / 'blender' / 'kits' / 'shared'
if str(SHARED) not in sys.path:
    sys.path.insert(0, str(SHARED))

import hardpoints as HP_CONTRACT

SQUADRON_CLASS = 'Squadron'
SQUADRON_MAP_CAP = 1024


class MapPolicy(NamedTuple):
    maps: int
    resize_down: bool
    why: str


def resolve_map_policy(cls, length_world=None, kw=None):
    """Resolve stage 7 target map size, resize-down flag, and log explanation.

    Precedence:
      1. Explicit maps=N CLI override always sets target=N and resize_down=True.
      2. R592: Squadron strike craft default to a 1024 px cap with resize_down=True.
      3. R411/R555: warship and other classes use hardpoints.map_size as a floor only
         (resize_down=False), keeping larger stage 5 bakes as written.
    """
    opts = kw or {}
    if 'maps' in opts:
        raw = opts['maps']
        if isinstance(raw, bool):
            raise ValueError(f'maps must be a positive integer, got {raw!r}')
        try:
            maps = int(raw)
        except (TypeError, ValueError) as exc:
            raise ValueError(f'maps must be a positive integer, got {raw!r}') from exc
        if maps <= 0:
            raise ValueError(f'maps must be a positive integer, got {raw!r}')
        why = 'maps=%d given on the command line (maps over it are resized down)' % maps
        return MapPolicy(maps, True, why)
    if cls == SQUADRON_CLASS:
        length = length_world if length_world is not None else HP_CONTRACT.CLASS_LENGTH.get(cls)
        why = 'R592 Squadron cap (maps over %d are resized down): %s, length %s' % (SQUADRON_MAP_CAP, cls, length)
        return MapPolicy(SQUADRON_MAP_CAP, True, why)
    maps = HP_CONTRACT.map_size(cls, length_world)
    length = length_world if length_world is not None else HP_CONTRACT.CLASS_LENGTH.get(cls)
    why = 'R411 band floor (R555: larger bakes are kept): %s, length %s' % (cls, length)
    return MapPolicy(maps, False, why)


def capped_dimensions(size, max_size, resize_down):
    """Return aspect-preserving (w, h) when resize_down shrinks an oversized image, else None."""
    if not resize_down:
        return None
    w, h = int(size[0]), int(size[1])
    biggest = max(w, h)
    if biggest <= max_size:
        return None
    if w == h:
        return (max_size, max_size)
    scale = max_size / biggest
    return (max(1, round(w * scale)), max(1, round(h * scale)))


def material_emission_image(mat):
    """Return the TEX_IMAGE wired into a material's Principled BSDF Emission Color, or None."""
    if not mat or not getattr(mat, 'use_nodes', False) or not getattr(mat, 'node_tree', None):
        return None
    bs = next((n for n in mat.node_tree.nodes if getattr(n, 'type', None) == 'BSDF_PRINCIPLED'), None)
    if bs is None:
        return None
    inputs = getattr(bs, 'inputs', None)
    if inputs is None:
        return None
    try:
        inp = inputs['Emission Color']
    except (KeyError, TypeError):
        return None
    links = getattr(inp, 'links', None) or ()
    if links and getattr(links[0].from_node, 'type', None) == 'TEX_IMAGE':
        return getattr(links[0].from_node, 'image', None)
    return None


def apply_map_cap(role_images, policy, resize_fn):
    """Shrink oversized images under policy via resize_fn(image, role, target); never upscales."""
    if not policy.resize_down:
        return []
    resized = []
    seen = set()
    for role, image in role_images:
        if image is None or id(image) in seen:
            continue
        seen.add(id(image))
        target = capped_dimensions(image.size, policy.maps, policy.resize_down)
        if target is not None:
            resize_fn(image, role, target)
            resized.append((role, image, target))
    return resized
