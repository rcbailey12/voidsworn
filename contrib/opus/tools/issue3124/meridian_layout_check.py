# Issue 3124: run the R549/R551 Meridian layout and tiling audit on any Meridian sheet, default IM5 (the Iron Mandate H4_11).
# Same audit as tools/blender/kits/shared/surface_language_selftest.py check_pilot_layouts (written for the Dominion H10),
# copied here because that function's cell() wrapper predates the floors/service keywords issue 1412 added to
# _machined_cell and raises on main (noted in the 3124 PR; the selftest file is also in PR 2881, so it is not edited here).
# Usage: <bpy python> contrib/opus/tools/issue3124/meridian_layout_check.py [sheet]   e.g. hegemony_IM5
import sys, importlib
import bpy  # loads mathutils in the pip bpy module
from pathlib import Path
from unittest.mock import patch
REPO = Path(__file__).resolve().parents[4]
sys.path[:0] = [str(REPO / 'tools/blender/kits/shared'), str(REPO / 'tools/blender/kits'), str(REPO / 'tools/blender/build_sheets'),
                str(REPO / 'tools/recipe')]
import surface_language_selftest as T
from surface_layout import inset
sheet = sys.argv[-1] if len(sys.argv) > 1 and not sys.argv[-1].endswith('.py') else 'hegemony_IM5'
design = importlib.import_module('ships.' + sheet)
import kit as sheet_kit
import variants
meridian = T.meridian

bpy.ops.wm.read_factory_settings(use_empty=True)
audit, roof_audit = T.LayoutAudit(), T.LayoutAudit()
tiling = T.TilingAudit()
build, roof = meridian.module_panels, meridian._roof_cells
cut = meridian._machined_cell

def cell(facets, polygon, mesh, unit, gap, audit=None, *, solid=False, **kw):
    made = cut(facets, polygon, mesh, unit, gap, audit, solid=solid, **kw)
    span = T.polygon_span(polygon)
    if polygon and span > .012 * unit:
        cap = inset(polygon, gap + (.010 if solid else .021) * unit)
        dx = max(p[0] for p in polygon) - min(p[0] for p in polygon)
        z = sum(p[1] for p in polygon) / len(polygon)
        site = f'{"roof" if solid else "hull"} x={polygon[0][0]:.2f}, cross-face={z:.2f}'
        tiling.cell(site, dx, T.polygon_span(cap) if made else span, 'plate' if made else 'gap')
    return made

with (patch.object(sheet_kit, '_load_kit', return_value=meridian),
      patch.object(meridian, 'module_panels', side_effect=lambda *a, **kw: build(*a, **kw, audit=audit.top)),
      patch.object(meridian, '_roof_cells', side_effect=lambda *a, **kw: roof(*a, **kw, audit=roof_audit.top)),
      patch.object(meridian, '_machined_cell', side_effect=cell)):
    ship = variants.build(design)
audit.prove(design.CODE)
if roof_audit.by_facet if hasattr(roof_audit, 'by_facet') else True:
    try:
        roof_audit.prove(sheet + ' turret roofs')
    except AssertionError as e:
        if 'did not produce any top faces' not in str(e): raise
        print('no turret roofs on', sheet)
tiling.report(design.CODE)
print('PASS meridian_layout_check', sheet, design.CODE)
