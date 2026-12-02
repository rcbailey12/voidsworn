"""Keep R526 Option A previews out of the game recipe and installer."""

import json
import os
from pathlib import Path
import sys

SHARED = Path(__file__).resolve().parents[1] / 'blender' / 'kits' / 'shared'
if str(SHARED) not in sys.path:
    sys.path.insert(0, str(SHARED))

import contrast_pilot as pilot


def bake_variant(blend):
    """Read the stage 5 report beside the blend, including reports from older preview bakes."""
    if not blend:
        return ''
    report = Path(blend).with_suffix('.json')
    try:
        data = json.loads(report.read_bytes())
    except FileNotFoundError:
        return ''  # Unbaked and legacy inputs may have no report.
    except (OSError, ValueError) as exc:
        raise ValueError(f'cannot read bake report {report}: {exc}') from exc
    paint = data.get('paint') if isinstance(data, dict) else None
    return paint.get('paint_variant', '') if isinstance(paint, dict) else ''


def reject_preview(*variants):
    if 'contrast_a' in variants:
        raise ValueError('contrast_a is preview-only. Rebake with R209_PAINT_VARIANT unset for game export or install.')


def export_variant(blend, scene, output, preview=False):
    variants = (scene.get(pilot.BLEND_VARIANT), bake_variant(blend))
    if not preview:
        reject_preview(*variants)
        return ''
    if not blend:
        raise ValueError('preview conversion needs a saved Blender file')
    pilot.require_preview(blend, output)
    return 'contrast_a' if 'contrast_a' in variants else ''


def check_bake(job, cell, bake):
    if os.environ.get(pilot.ENV, '').strip() == 'contrast_a':
        pilot.variant(cell)
        pilot.require_preview(job)
        if bake != 'bake_sheet.py':
            raise ValueError('contrast_a needs the build-sheet paint bake')


if __name__ == '__main__':
    mode, *args = sys.argv[1:]
    try:
        if mode == 'bake':
            check_bake(*args)
        elif mode == 'export':
            reject_preview(bake_variant(*args))
        else:
            raise ValueError(f'unknown paint guard mode {mode!r}')
    except (OSError, ValueError) as exc:
        sys.exit(f'Paint guard FAILED: {exc}')
