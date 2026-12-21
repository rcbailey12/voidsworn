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
        maps = int(raw)
        if maps <= 0:
            raise ValueError(f'maps must be a positive integer, got {raw!r}')
        why = 'maps=%d given on the command line (maps over it are resized down)' % maps
        return MapPolicy(maps, True, why)
    if cls == SQUADRON_CLASS:
        length = length_world or HP_CONTRACT.CLASS_LENGTH.get(cls)
        why = 'R592 Squadron cap (maps over %d are resized down): %s, length %s' % (SQUADRON_MAP_CAP, cls, length)
        return MapPolicy(SQUADRON_MAP_CAP, True, why)
    maps = HP_CONTRACT.map_size(cls, length_world)
    length = length_world or HP_CONTRACT.CLASS_LENGTH.get(cls)
    why = 'R411 band floor (R555: larger bakes are kept): %s, length %s' % (cls, length)
    return MapPolicy(maps, False, why)
