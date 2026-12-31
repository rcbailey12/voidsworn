
"""Run with Blender in background mode and --python-exit-code 1.

Optionally pass -- /path/to/D21_23.glb to check an existing pilot export
instead of generating a fresh unbaked stage 7 export in scratch.
"""
import sys
from collections import defaultdict
from math import dist, floor
from pathlib import Path

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS / 'shared'), str(KITS), str(KITS.parent / 'build_sheets')]

from eclipse import parts as eclipse
from hegemony import parts as meridian
from voidsworn import parts as sunward
from surface_layout import area2, cross, edges, inset, intersect, rect

rings = [[(x, 1., 0.), (x, -1., 0.), (x, -1., -1.), (x, 1., -1.)] for x in (0., 4.)]


class LayoutAudit:
    def __init__(self):
        self.by_facet = {}

    def top(self, facet, polygon, normal, vertices):
        _, parts = self.by_facet.setdefault(id(facet), (facet, []))
        parts.append((polygon, normal, vertices))

    def findings(self):
        broken = []
        for facet, parts in self.by_facet.values():
            bins = defaultdict(list)
            for i, (poly, normal, points) in enumerate(parts):
                if normal.dot(facet.normal) < .999:
                    broken.append(f'plate rotated off face near {points[0]}')
                x0, x1 = min(q[0] for q in poly), max(q[0] for q in poly)
                y0, y1 = min(q[1] for q in poly), max(q[1] for q in poly)
                buckets = [(x, y) for x in range(floor(x0 * 5), floor(x1 * 5) + 1)
                           for y in range(floor(y0 * 5), floor(y1 * 5) + 1)]
                neighbours = {j for b in buckets for j in bins[b]}
                if any(area2(intersect(poly, parts[j][0])) > 2e-7 for j in neighbours):
                    broken.append(f'overlapping plate near {points[0]}')
                for b in buckets:
                    bins[b].append(i)
        return broken

    def prove(self, name):
        broken = self.findings()
        assert self.by_facet, f'{name} did not produce any top faces'
        assert not broken, f'{name}: {len(broken)} layout faults\n' + '\n'.join(broken[:12])
        print(f'PASS R540: {name}, {sum(len(parts) for _, parts in self.by_facet.values())} plate faces; no overlaps or rotated caps')


class TilingAudit:
    """Measure a whole plate in its register, not its triangulation or its bevel."""
    def __init__(self):
        self.rows = defaultdict(list)

    def cell(self, site, along, across, state, *, fitted=False):
        if state == 'plate' and min(along, across) < .055:
            state = 'sliver'
        self.rows[fitted, state].append((site, along, across))

    def report(self, code):
        for fitted in sorted({fitted for fitted, _ in self.rows}):
            rows = {kind: self.rows[fitted, kind] for kind in ('plate', 'gap', 'sliver', 'fitting')}
            mode = f' ({"fitted flank" if fitted else "existing register"})' if code == 'V16_37' else ''
            noun = 'band strips' if code == 'D21_23' else 'plates'
            fittings = f', {len(rows["fitting"])} fitting exclusions' if code.startswith('V') else ''
            print(f'R551 {code}{mode}: {len(rows["plate"]) + len(rows["sliver"])} {noun}; '
                  f'{len(rows["gap"])} untiled gaps, {len(rows["sliver"])} slivers{fittings}')
            for kind in ('gap', 'sliver'):
                for site, dx, dy in rows[kind][:6]:
                    print(f'  {kind} {site}: {dx:.3f} x {dy:.3f}')


def polygon_span(poly):
    """Minimum caliper span, so a tapered plate isn't mistaken for a box."""
    return min((max(cross(a, b, p) / dist(a, b) for p in poly)
                for a, b in edges(poly) if dist(a, b) > 1e-8), default=0.)


def check_sunward_pilot_tiling():
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from ships import voidsworn_S9O, voidsworn_S10, voidsworn_V17, voidsworn_V18

    # Issue 3155: forged scale is the Sunward kit default. The Hammer (V17_37) now lays the Vigil's language from its own rings
    # through the kit (forged_scale: chevron lames and lapped courses, R551-tiled), never the old straight strakes.
    tiling = TilingAudit()
    laid = defaultdict(int)
    lames, courses, straight = sunward.scale_lames, sunward.clinker, sunward.forged_plates

    def traced(fn, kind):
        def run(rings, faces, *args, **kw):
            def cell(face, ends, along, across, state):
                laid[kind] += state == 'plate'
                if state != 'filler':
                    tiling.cell(f'{kind} face {face} at x={min(ends):.2f}..{max(ends):.2f}', along, across, state)
            kw.pop('audit', None)
            return fn(rings, faces, *args, **kw, audit=cell)
        return run

    def no_strakes(*args, **kw):
        laid['strakes'] += 1
        return straight(*args, **kw)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    with (patch.object(sheet_kit, '_load_kit', return_value=sunward),
          patch.object(sunward, 'scale_lames', side_effect=traced(lames, 'lames')),
          patch.object(sunward, 'clinker', side_effect=traced(courses, 'clinker')),
          patch.object(sunward, 'forged_plates', side_effect=no_strakes)):
        variants.build(voidsworn_V17)
    tiling.report('V17_37')
    assert not laid['strakes'], 'V17_37 still lays straight strakes (forged_plates): forged scale is not the kit default'
    assert laid['lames'] and laid['clinker'], f'V17_37: no forged scale ({laid["lames"]} lames, {laid["clinker"]} courses)'
    assert not tiling.rows[False, 'gap'] and not tiling.rows[False, 'sliver'], 'V17_37: hull gaps or slivers'
    print(f'PASS 3155 V17_37 forged scale by kit default: {laid["lames"]} lames, {laid["clinker"]} lapped courses, no strakes')

    check_vigil_forged_scale(voidsworn_S10)
    check_hearth_forged_scale(voidsworn_V18)
    check_warden_forged_scale(voidsworn_S9O)


def check_vigil_forged_scale(sheet):
    """Wave 4A V16-HYBRID Vigil: validate the approved frozen cladding, bands, pressure shell,
    standalone glow isolation, restrained bronze share, and exact evaluated triangle count."""
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from voidsworn import stack as sunward_stack

    calls = defaultdict(int)
    straight = sunward.forged_plates

    def no_strakes(*args, **kw):
        calls['strakes'] += 1
        return straight(*args, **kw)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    with (patch.object(sheet_kit, '_load_kit', return_value=sunward),
          patch.object(sunward, 'forged_plates', side_effect=no_strakes)):
        K = variants.build(sheet)
    assert not calls['strakes'], 'Vigil must never fall back to straight strakes (forged_plates)'
    assert sheet.SHEET.get('round') == 'V16-HYBRID-OPUS-LEAD', f'Unexpected Vigil sheet round: {sheet.SHEET}'
    assert len(sheet.HYBRID_FILES) == 9, f'Expected 9 traced V16-HYBRID payload files, got {len(sheet.HYBRID_FILES)}'

    objs = K.coll.objects
    outer = [o for o in objs if o.type == 'MESH' and not o.get('inside')]
    inner = [o for o in K.cin.objects if o.type == 'MESH']
    assert len(outer) == 290 and len(inner) == 174, f'Vigil object counts changed: {len(outer)} ext, {len(inner)} int'

    # Pressure shell carries the sole Stage 4 SOLIDIFY skin modifier (740 outer faces -> 1480 evaluated).
    shell = objs['S10_pressure_shell']
    assert shell.get('role') == 'hull' and len(shell.data.polygons) == 740, (
        f'Vigil S10_pressure_shell expected 740 tris, got {len(shell.data.polygons)}')
    solidify = [(o.name, m) for o in outer + inner for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify) == 1 and solidify[0][0] == 'S10_pressure_shell', f'Vigil SOLIDIFY mismatch: {solidify}'
    skin = solidify[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - sheet.SHELL) < 1e-6 and skin.offset == -1.0 and not skin.use_rim

    # Frozen cladding, hull bands, focal bronze, and calm marking pad are present with expected zones.
    for need, zone in (
        ('voidsworn_S10_hull', 'siron'),
        ('Scarfed cladding', 'siron2'),
        ('Forked ram and power trunk', 'siron'),
        ('S10_band_siron', 'siron'),
        ('S10_band_sworn', 'sworn'),
        ('S10_reliquary_sbronze', 'sbronze'),
        ('S10_reliquary_embar', 'embar'),
        ('S10_board_pad_siron2', 'siron2'),
        ('S10_embrasure_siron2', 'siron2'),
        ('S10_pier_siron', 'siron'),
        ('S10_aisle_siron2', 'siron2'),
        ('S10_flank_siron', 'siron'),
        ('S10_spine_siron', 'siron'),
        ('S10_keel_siron', 'siron'),
        ('S10_stern_siron', 'siron'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'Vigil is missing {need}'
        mats = [m.name for m in objs[need].data.materials if m is not None]
        assert mats == [zone], f'Vigil {need}: expected [{zone}], got {mats}'

    # Bow-to-stern hull cladding coverage, UV integrity, and zero collapsed exterior triangles.
    hull_xs = [v.co.x for o in outer if o.get('role') == 'hull' for v in o.data.vertices]
    assert min(hull_xs) <= -6.4 and max(hull_xs) >= 7.5, f'Vigil hull x-span truncated: {min(hull_xs):.2f}..{max(hull_xs):.2f}'
    for o in outer:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1 and o.data.uv_layers.get('UVMap') is not None, f'Vigil {o.name}: invalid material or UVMap'
        assert all(p.area > 0.0 for p in o.data.polygons), f'Vigil {o.name}: collapsed exterior triangle'

    # Standalone glow objects stay isolated from hull/parts slots, including all 4 frost running lights.
    glow_objs = [o for o in outer if o.data.materials[0].name in sunward_stack.GLOW]
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 33 and glow_tris == 4216, f'Vigil glow count mismatch: {len(glow_objs)} / {glow_tris}'
    frost = sorted(o.name for o in glow_objs if o.data.materials[0].name == 'frost')
    assert frost == ['L3p_body_frost', 'L3s_body_frost', 'L6p_body_frost', 'L6s_body_frost'], f'Vigil frost lights: {frost}'

    # Bronze stays restrained: under 8 percent of the outer area.
    def area(o):
        return sum(p.area for p in o.data.polygons)
    bronze = [o for o in outer if any(m is not None and m.name.startswith('sbronze') for m in o.data.materials)]
    share = sum(map(area, bronze)) / sum(map(area, outer))
    assert bronze and share < .08, f'Vigil bronze share {share:.1%}'

    eval_tris = sum(len(o.data.polygons) for o in outer + inner) + len(shell.data.polygons)
    assert eval_tris == 181716, f'Vigil evaluated tris mismatch: {eval_tris}'
    assert any(p.get('kind') == 'board' for p in K.points), 'Vigil boarding points missing'
    assert any(f.get('kind') == 'gun' for f in K.features), 'Vigil gun features missing'
    print(f'PASS V16_37 frozen hybrid cladding: {len(outer)} ext / {len(inner)} int meshes, '
          f'Scarfed cladding {len(objs["Scarfed cladding"].data.polygons)} tris, '
          f'S10_pressure_shell skin 740x2, {len(glow_objs)} standalone glow objs ({glow_tris} tris), '
          f'bronze {share:.2%} of outer area, {eval_tris} evaluated tris')


def check_hearth_forged_scale(sheet):
    """Wave 4B V18-HYBRID Hearth: validate the approved frozen sculpt, rim-only skin,
    standalone glow isolation, restrained bronze/gold share, and exact triangle count."""
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from voidsworn import stack as sunward_stack

    calls = defaultdict(int)
    straight = sunward.forged_plates

    def no_strakes(*args, **kw):
        calls['strakes'] += 1
        return straight(*args, **kw)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    with (patch.object(sheet_kit, '_load_kit', return_value=sunward),
          patch.object(sunward, 'forged_plates', side_effect=no_strakes)):
        K = variants.build(sheet)
    assert not calls['strakes'], 'Hearth must never fall back to straight strakes (forged_plates)'
    assert sheet.SHEET.get('round') == 'V18-HYBRID', f'Unexpected Hearth sheet round: {sheet.SHEET}'
    assert len(sheet.HYBRID_FILES) == 4, f'Expected 4 traced V18-HYBRID payload files, got {len(sheet.HYBRID_FILES)}'

    objs = K.coll.objects
    outer = [o for o in objs if o.type == 'MESH' and not o.get('inside')]
    inner = [o for o in K.cin.objects if o.type == 'MESH']
    assert len(outer) == 612 and len(inner) == 54, f'Hearth object counts changed: {len(outer)} ext, {len(inner)} int'

    hull = objs['voidsworn_V18_hull']
    assert hull.get('role') == 'hull' and len(hull.data.polygons) == 1900, (
        f'Hearth voidsworn_V18_hull expected 1900 tris, got {len(hull.data.polygons)}')
    solidify = [(o.name, m) for o in outer + inner for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify) == 1 and solidify[0][0] == 'voidsworn_V18_hull', f'Hearth SOLIDIFY mismatch: {solidify}'
    skin = solidify[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - sheet.SHELL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only

    for need, zone in (
        ('voidsworn_V18_hull', 'siron'),
        ('helm_brow', 'siron'),
        ('prow_rollT_p', 'sun_bronze'),
        ('prow_rollT_s', 'sun_bronze'),
        ('half_sun', 'sun_gold'),
        ('rose_boss', 'ember'),
        ('fin_core', 'embar'),
        ('bay_lamp_p', 'sun_window'),
        ('bay_lamp_s', 'sun_window'),
        ('clerestory_glass_p', 'sun_window'),
        ('clerestory_glass_s', 'sun_window'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'Hearth is missing {need}'
        assert [m.name for m in objs[need].data.materials if m is not None] == [zone], f'Hearth {need} zone mismatch'

    hull_xs = [v.co.x for o in outer if o.get('role') == 'hull' for v in o.data.vertices]
    assert min(hull_xs) <= -7.3 and max(hull_xs) >= 8.2, f'Hearth hull x-span truncated: {min(hull_xs):.2f}..{max(hull_xs):.2f}'
    for o in outer:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1 and o.data.uv_layers.get('UVMap') is not None, f'Hearth {o.name}: invalid material or UVMap'
        assert all(p.area > 0.0 for p in o.data.polygons), f'Hearth {o.name}: collapsed exterior triangle'

    glow_objs = [o for o in outer if o.data.materials[0].name in sunward_stack.GLOW]
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 26 and glow_tris == 4868, f'Hearth glow count mismatch: {len(glow_objs)} / {glow_tris}'

    def area(o):
        return sum(p.area for p in o.data.polygons)
    bronze = [o for o in outer if any(m is not None and m.name in ('sbronze', 'sun_bronze', 'sun_gold') for m in o.data.materials)]
    share = sum(map(area, bronze)) / sum(map(area, outer))
    assert bronze and share < .08, f'Hearth bronze/gold share {share:.1%}'

    ext_tris = sum(len(o.data.polygons) for o in outer)
    in_tris = sum(len(o.data.polygons) for o in inner)
    assert ext_tris == 170844 and in_tris == 36732 and ext_tris + in_tris == 207576, (ext_tris, in_tris)
    assert any(p.get('kind') == 'board' for p in K.points), 'Hearth boarding points missing'
    assert any(f.get('kind') == 'gun' for f in K.features), 'Hearth gun features missing'
    print(f'PASS V18_51 frozen hybrid sculpt: {len(outer)} ext / {len(inner)} int meshes, '
          f'rim-only skin on voidsworn_V18_hull, {len(glow_objs)} standalone glow objs ({glow_tris} tris), '
          f'bronze/gold {share:.2%} of outer area, {ext_tris + in_tris} tris')


def check_warden_forged_scale(sheet):
    """Wave 4B V14-HYBRID Warden: validate the approved frozen sculpt, rim-only skin,
    standalone glow isolation, restrained bronze/gold share, and exact triangle count."""
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from voidsworn import stack as sunward_stack

    calls = defaultdict(int)
    straight = sunward.forged_plates

    def no_strakes(*args, **kw):
        calls['strakes'] += 1
        return straight(*args, **kw)

    bpy.ops.wm.read_factory_settings(use_empty=True)
    with (patch.object(sheet_kit, '_load_kit', return_value=sunward),
          patch.object(sunward, 'forged_plates', side_effect=no_strakes)):
        K = variants.build(sheet)
    assert not calls['strakes'], 'Warden must never fall back to straight strakes (forged_plates)'
    assert sheet.CONCEPT_SHEET.get('round') == '2C', f'Unexpected Warden sheet round: {sheet.CONCEPT_SHEET}'
    assert len(sheet.HYBRID_FILES) == 6, f'Expected 6 traced V14-HYBRID payload files, got {len(sheet.HYBRID_FILES)}'

    objs = K.coll.objects
    outer = [o for o in objs if o.type == 'MESH' and not o.get('inside')]
    inner = [o for o in K.cin.objects if o.type == 'MESH']
    assert len(outer) == 469 and len(inner) == 74, f'Warden object counts changed: {len(outer)} ext, {len(inner)} int'

    hull = objs['voidsworn_S9O_hull']
    assert hull.get('role') == 'hull' and len(hull.data.polygons) == 756, (
        f'Warden voidsworn_S9O_hull expected 756 tris, got {len(hull.data.polygons)}')
    solidify = [(o.name, m) for o in outer + inner for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify) == 1 and solidify[0][0] == 'voidsworn_S9O_hull', f'Warden SOLIDIFY mismatch: {solidify}'
    skin = solidify[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - sheet.SHELL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only

    for need, zone in (
        ('voidsworn_S9O_hull', 'siron'),
        ('S9O_plates_sun_gold', 'sun_gold'),
        ('sun_crest_rays', 'sun_bronze'),
        ('sun_crest_bezel', 'sun_gold'),
        ('A1_rotor', 'siron2'),
        ('F1_house', 'siron'),
        ('F2_house', 'siron'),
        ('bridge_slit', 'frost'),
        ('range_eye', 'frost'),
        ('RAD1_core', 'embar'),
        ('RAD2_core', 'embar'),
        ('RAD3_core', 'embar'),
        ('RAD1_tip', 'sun_tip'),
        ('RAD2_tip', 'sun_tip'),
        ('RAD3_tip', 'sun_tip'),
        ('E1_fire', 'glow'),
        ('E2_fire', 'glow'),
        ('sun_flank_P0_amber_panes', 'sun_window'),
        ('sun_flank_S0_amber_panes', 'sun_window'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'Warden is missing {need}'
        assert [m.name for m in objs[need].data.materials if m is not None] == [zone], f'Warden {need} zone mismatch'

    hull_xs = [v.co.x for o in outer if o.get('role') == 'hull' for v in o.data.vertices]
    assert min(hull_xs) <= -2.99 and max(hull_xs) >= 3.24, f'Warden hull x-span truncated: {min(hull_xs):.2f}..{max(hull_xs):.2f}'
    for o in outer:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1 and o.data.uv_layers.get('UVMap') is not None, f'Warden {o.name}: invalid material or UVMap'
        assert all(p.area > 0.0 for p in o.data.polygons), f'Warden {o.name}: collapsed exterior triangle'

    glow_objs = [o for o in outer if o.data.materials[0].name in sunward_stack.GLOW]
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 18 and glow_tris == 4068, f'Warden glow count mismatch: {len(glow_objs)} / {glow_tris}'

    def area(o):
        return sum(p.area for p in o.data.polygons)
    bronze = [o for o in outer if any(m is not None and m.name in ('sbronze', 'sun_bronze', 'sun_gold') for m in o.data.materials)]
    share = sum(map(area, bronze)) / sum(map(area, outer))
    assert bronze and share < .08, f'Warden bronze/gold share {share:.1%}'

    ext_tris = sum(len(o.data.polygons) for o in outer)
    in_tris = sum(len(o.data.polygons) + sum(1 for p in o.data.polygons if len(p.vertices) == 4) for o in inner)
    assert ext_tris == 596874 and in_tris == 98608 and ext_tris + in_tris == 695482, (ext_tris, in_tris)
    assert any(p.get('kind') == 'board' for p in K.points), 'Warden boarding points missing'
    assert any(f.get('kind') == 'gun' for f in K.features), 'Warden gun features missing'
    print(f'PASS V14_23 frozen hybrid sculpt: {len(outer)} ext / {len(inner)} int meshes, '
          f'rim-only skin on voidsworn_S9O_hull, {len(glow_objs)} standalone glow objs ({glow_tris} tris), '
          f'bronze/gold {share:.2%} of outer area, {ext_tris + in_tris} tris')


def check_sunward_courses():
    # Hammer dimensions, on the Vigil's close stations. Test the physical
    # slots between strips and the low ribs, not a painted projection.
    unit = .78
    rise = .021 * unit
    rib_rise = .030 * unit
    slat_rings = [[(i / 4, y, z) for _, y, z in rings[0]] for i in range(17)]
    plates, (studs, _), count = sunward.forged_plates(
        slat_rings, [0], (.30, .72), (.018, .040), {'siron': 4}, rr=.018, unit=unit)
    vertices, faces = plates['siron']
    assert count == 16 * 7 and studs, 'missing Vigil slats or edge rivets'
    caps = [[vertices[i] for i in face] for face in faces
            if len(face) == 4 and all(abs(vertices[i][2] - rise) < 1e-6 for i in face)]
    assert len(caps) == count
    assert any(all(abs(vertices[i][2] - rib_rise) < 1e-6 for i in face) for face in faces)
    assert any(min(vertices[i][2] for i in face) < 0 and max(vertices[i][2] for i in face) > 0
               for face in faces), 'a cut seam must expose physical walls'
    by_station = defaultdict(list)
    for cap in caps:
        lo, hi = min(v[0] for v in cap), max(v[0] for v in cap)
        station = floor(lo * 4)
        assert station * .25 < lo < hi < (station + 1) * .25, 'cap crossed a slat seam'
        by_station[station].append((min(v[1] for v in cap), max(v[1] for v in cap)))
    for intervals in by_station.values():
        intervals.sort()
        assert all(left[1] < right[0] for left, right in zip(intervals, intervals[1:])), 'closed strake gap'
    print(f'PASS R540: {count} Sunward slats; open gaps, exposed walls, Hammer depth and raised rivets')

    fitting = Vector((1.83, .11, 0.))
    radius = .22

    def keep(center, reach):
        return (center - fitting).length < radius + reach + .024

    clear, (studs, _), n_clear = sunward.forged_plates(
        slat_rings, [0], (.30, .72), (.018, .040), {'siron': 4}, rr=.018, unit=unit, keep=keep)
    assert 0 < n_clear < count, 'fitting exclusion did not remove slats'
    assert all((Vector(v) - fitting).length >= radius for v in clear['siron'][0] + studs)

    # Exercise the new audit with an uncompensated gap and a real narrow cap.
    audit = TilingAudit()
    audit.cell('unfilled', .16, .3, 'gap', fitted=True)
    audit.cell('narrow', .30, polygon_span(rect(0, .3, 0, .043)), 'plate', fitted=True)
    assert audit.rows[True, 'gap'] and audit.rows[True, 'sliver']

    # issue 3155 run 4: short wide staggered strakes in clinker() must clamp their butt scarf so no quad folds
    # inside out (reproducing Hammer's lower_belt black triangle cutout: span 1.36, width 2.6, 3 courses, scarf 1.1).
    short_rings = [[(x, 1.3, 0.), (x, -1.3, 0.), (x, -1.3, -1.), (x, 1.3, -1.)] for x in (1.36, 0.)]
    spec_s = dict(sunward.LAME, **sunward.DECK_LAP)
    sc_body, _, _, sc_laid = sunward.clinker(short_rings, [0], .72, 3, ('siron',), spec=spec_s, merge_lips=True)
    sv, sf = sc_body['siron']
    assert sc_laid >= 6 and sf, 'short wide clinker laid no strakes'
    top_faces, ref_sign = [], None
    for face in sf:
        pts = [Vector(sv[i]) for i in face]
        if len(pts) == 4 and all(p.z > 0.005 for p in pts) and max(p.y for p in pts) - min(p.y for p in pts) > 0.1:
            # A folded/bowtie quad has opposite-sign corner cross products or flipped normal vs other plates.
            czs = [((pts[(k + 1) % 4] - pts[k]).cross(pts[(k + 2) % 4] - pts[(k + 1) % 4])).z for k in range(4)]
            assert all(abs(cz) > 1e-6 for cz in czs), f'collapsed face on short scarfed strake: {pts}'
            if ref_sign is None:
                ref_sign = 1. if czs[0] > 0 else -1.
            assert all(cz * ref_sign > 0 for cz in czs), f'folded/inverted face on short scarfed strake: {czs} {pts}'
            top_faces.append(face)
    assert top_faces, 'no top cap faces found on short wide clinker strakes'
    print(f'PASS 3155 short-strake scarf clamp: {sc_laid} strakes, {len(top_faces)} top faces, 0 folded/inverted')

    # issue 3155 run 5: Sunward kit hidden-overlap contact regression checks (no coplanar bottom/seam faces,
    # broadside mantlet joined into port, and edge_rail/clinker following loft kink stations).
    sv_, sf_ = sunward._stud((0., 0., 0.), (0., 0., 1.), .02)
    assert len(sf_) == 4 and all(len(f) == 3 for f in sf_), 'stud must omit coplanar bottom quad'
    assert min(v[2] for v in sv_) < -.004, 'stud base must sink into host'
    gb = sunward.gun(barrels=1, cal=.11, blen=.76, size=.91, mount='casemate', pitch=0., weapon='hbattery')
    mant = next(c for c in gb.comps if c['name'] == 'mantlet')
    assert max(abs(v.x) for v in mant['verts']) > .4 * .91 * .82, 'broadside mantlet must reach into port wall'
    kink_rings = [
        [(1.0, .35, .14), (1.0, .35, .0), (1.0, -.35, .0), (1.0, -.35, .14)],
        [(0.75, .59, .19), (0.75, .59, .0), (0.75, -.59, .0), (0.75, -.59, .19)],
        [(-0.75, .59, .19), (-0.75, .59, .0), (-0.75, -.59, .0), (-0.75, -.59, .19)],
        [(-1.0, .38, .13), (-1.0, .38, .0), (-1.0, -.38, .0), (-1.0, -.38, .13)],
    ]
    (rv_e, _), _ = sunward.edge_rail(kink_rings, 0, 1.0, -1.0, dome=True)
    assert any(v[1] > .57 and .70 < v[0] < .80 for v in rv_e), 'edge_rail must follow loft kink stations'
    print('PASS 3155 run 5 contact regressions: stud sink, broadside trunnion, kink-following edge_rail')


def check():
    check_sunward_courses()
    machined = LayoutAudit()
    meridian_rings = [rings[0], [(2., y, z) for _, y, z in rings[0]], rings[1]]
    modules, count = meridian.module_panels(meridian_rings, [0], t_big=.1, t_small=.05, audit=machined.top)
    heights = [v[2] for mesh in modules.values() for v in mesh[0]]
    assert count >= 16 and .0005 < min(heights) < .001 < max(heights) < .012
    assert any(.0043 < z < .0045 for z in heights), 'missing physically recessed fasteners'
    assert any(.0032 < z < .0034 for z in heights), 'missing milled access pockets'
    machined.prove('Meridian fixture')

    # A fittings exclusion is a footprint constraint, not merely a test
    # against the centre of the plate. Put it just off a cell junction.
    fitting = Vector((1.83, .11, 0.))
    radius = .22

    def keep(center, reach):
        return (center - fitting).length < radius + .6 * reach

    decks, _ = meridian.module_panels(meridian_rings, [0], keep=keep)
    points = [Vector(v) for vertices, _ in decks.values() for v in vertices]
    assert points and all((v - fitting).length >= radius for v in points), 'Meridian overlaps the fitting'

    outline = rect(-.48, .48, -.30, .30)
    sight = (-.2, .0, .12, .22)
    roof_audit = LayoutAudit()
    roof, faces = meridian._roof_cells(outline, 0, 1, sight, audit=roof_audit.top)
    assert faces and all(not (sight[0] < x < sight[1] and sight[2] < y < sight[3]) for x, y, _ in roof)
    roof_audit.prove('Meridian roof around sight')

    # Prove the auditor itself reports both faults, using actual emitted cells.
    facet, parts = next(iter(machined.by_facet.values()))
    poly, normal, points = parts[0]
    machined.top(facet, poly, normal.cross(Vector((1, 0, 0))), points)
    broken = machined.findings()
    assert any('rotated' in problem for problem in broken) and any('overlapping' in problem for problem in broken)


def check_pilot_layouts():
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from ships import hegemony_H10

    bpy.ops.wm.read_factory_settings(use_empty=True)
    audit, roof_audit = LayoutAudit(), LayoutAudit()
    tiling = TilingAudit()
    build, roof = meridian.module_panels, meridian._roof_cells
    cut = meridian._machined_cell

    def cell(facets, polygon, mesh, unit, gap, audit=None, *, solid=False, **kw):   # kw: floors= (issue 1412)
        made = cut(facets, polygon, mesh, unit, gap, audit, solid=solid, **kw)
        span = polygon_span(polygon)
        if polygon and span > .012 * unit:
            cap = inset(polygon, gap + (.010 if solid else .021) * unit)
            dx = max(p[0] for p in polygon) - min(p[0] for p in polygon)
            z = sum(p[1] for p in polygon) / len(polygon)
            site = f'{"roof" if solid else "hull"} x={polygon[0][0]:.2f}, cross-face={z:.2f}'
            tiling.cell(site, dx, polygon_span(cap) if made else span, 'plate' if made else 'gap')
        return made

    with (patch.object(sheet_kit, '_load_kit', return_value=meridian),
          patch.object(meridian, 'module_panels', side_effect=lambda *a, **kw: build(*a, **kw, audit=audit.top)),
          patch.object(meridian, '_roof_cells', side_effect=lambda *a, **kw: roof(*a, **kw, audit=roof_audit.top)),
          patch.object(meridian, '_machined_cell', side_effect=cell)):
        ship = variants.build(hegemony_H10)
    audit.prove(hegemony_H10.CODE)
    roof_audit.prove('H10 turret roofs')
    tiling.report('H10_23')
    return ship


def check_eclipse_coverage(pilot_glb=None, *, layout_only=False):
    from collections import Counter
    import os
    import tempfile
    from unittest.mock import patch
    from uuid import uuid4

    import bpy
    import kit as sheet_kit
    import variants
    from eclipse import machining, stack
    from eclipse.machining import MIN_FACE_AREA
    from ships import deathless_E12
    from surface_glb_check import RECIPE, export_skin, verify

    planned = []
    checked = {}
    covered = defaultdict(Counter)
    untiled = {}
    tiling = TilingAudit()
    register = machining._register

    def layout(poly, length, band, service, **profile):
        cuts = register(poly, length, band, service, **profile)
        if not band:
            return cuts
        # The bands are integral skin, not applied plates. Measure the strips
        # left between structural seams across the midpoint of each facet.
        # The thin deburring etches are tooling inside those strips.
        x = (min(p[0] for p in poly) + max(p[0] for p in poly)) / 2
        stops = [a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0])
                 for a, b in edges(poly) if min(a[0], b[0]) <= x < max(a[0], b[0])]
        if len(stops) >= 2:
            lo, hi = min(stops), max(stops)
            seams = sorted((min(v[1] for v in cut.mouth), max(v[1] for v in cut.mouth))
                           for cut in cuts if cut.kind == 'band seam' and
                           min(v[0] for v in cut.mouth) < x < max(v[0] for v in cut.mouth))
            for left, right in seams + [(hi, hi)]:
                if left > lo:
                    tiling.cell(f'band chart x={x:.2f}, across={lo:.2f}', length, left - lo, 'plate')
                lo = max(lo, right)
        return cuts

    def log(obj, index, normal, project, cuts):
        region = ('core' if obj.get('part_kind') == 'core' else 'frame' if '_frame_' in obj.name
                  else 'ring' if '_arc_' in obj.name else 'hull')
        face = obj.data.polygons[index]
        mat = obj.data.materials[face.material_index].name
        if mat in stack.GLOW or mat == 'ecore':
            return
        large = face.area >= MIN_FACE_AREA
        # A warped face may have several render facets. Require at least
        # one real cut on the parent face, not across a triangulation edge.
        if large:
            checked[obj.name, index] = checked.get((obj.name, index), False) or bool(cuts)
            untiled[obj.name, index] = untiled.get((obj.name, index), False) or any(
                cut.kind in ('band seam', 'service seam', 'cross seam') for cut in cuts)
        for cut in cuts:
            covered[region][cut.kind] += 1
            centre = sum(cut.floor, Vector((0, 0))) / len(cut.floor)
            # Test the middle and two ends of a slot, not merely a
            # single depressed vertex which could be a stray triangle.
            axis = max(range(2), key=lambda i: max(p[i] for p in cut.floor) - min(p[i] for p in cut.floor))
            ends = min(cut.floor, key=lambda p: p[axis]), max(cut.floor, key=lambda p: p[axis])
            floor_points = [project(p, cut.depth) for p in (centre, *(centre.lerp(end, .70) for end in ends))]
            lip_points = [project((a + b) / 2) for a, b in edges(cut.mouth)]
            planned.append((obj, index, cut.kind, lip_points, floor_points, normal.copy(), cut.depth))

    bpy.ops.wm.read_factory_settings(use_empty=True)
    finish = eclipse.finish_surfaces
    with (patch.object(sheet_kit, '_load_kit', return_value=eclipse),
          patch.object(eclipse, 'finish_surfaces', side_effect=lambda K: finish(K, audit=log)),
          patch.object(machining, '_register', side_effect=layout)):
        ship = variants.build(deathless_E12)
    missed = [f'{obj} face {index}' for (obj, index), cut in checked.items() if not cut]
    assert len(checked) > 0 and not missed, 'large Eclipse faces without cut geometry: ' + ', '.join(missed[:20])
    for region in ('core', 'frame'):
        assert covered[region]['access cover'], f'{region}: no recessed covers'
        assert covered[region]['service seam'] or covered[region]['band seam'], f'{region}: no structural seams'
    assert covered['ring']['band etch'] and not covered['ring']['access cover'], 'ring is not an etched band'
    assert covered['ring']['bezel'] == 8, 'expected one smoked bezel per Zenith arc'
    for arc, _, _ in deathless_E12.ARCS_T:
        for side in ('p', 's'):
            name = f'E12_arc_{arc}_{side}'
            assert any(obj.name == name and kind == 'band seam' for obj, _, kind, *_ in planned), name
    print(f'PASS R549: {len(checked)} large D21_23 faces cut; cage, frames and all eight arcs covered')
    for (obj, index), seamed in untiled.items():
        if not seamed:
            tiling.cell(f'{obj} face {index} without a structural seam', 0., 0., 'gap')
    tiling.report('D21_23')
    if layout_only:
        return

    bpy.context.view_layer.update()
    probes = [(f'{obj.name} face {index}', kind,
               [obj.matrix_world @ p for p in mouth], [obj.matrix_world @ p for p in floor],
               obj.matrix_world.to_3x3().inverted().transposed() @ normal, depth)
              for obj, index, kind, mouth, floor, normal, depth in planned]
    from contract import to_recipe
    import json

    ship_json = RECIPE / 'ships' / 'deathless_E12.json'
    scale = to_recipe(ship, json.loads(ship_json.read_text(encoding='utf-8')))['scale']
    if pilot_glb is None:
        out = Path(os.environ.get('TEMP') or tempfile.gettempdir()) / f'eclipse_surface_{uuid4().hex[:8]}'
        export_skin(ship_json, out)
        pilot_glb = out / 'D21_23.glb'
    verify(pilot_glb, 'D21_23', probes, scale)


def check_h10_inlays(ship):
    from mathutils.bvhtree import BVHTree

    from ships import hegemony_H10

    # Build the real sheet, including its keep-outs, and raycast its outer wedge
    # triangles. Do not use deck_z(), which describes the design, not the mesh.
    objects = ship.coll.objects
    wedge = objects[hegemony_H10.CODE + '_wedge'].data
    wedge.calc_loop_triangles()
    tris = [tuple(t.vertices) for t in wedge.loop_triangles]
    skin = BVHTree.FromPolygons([v.co for v in wedge.vertices], tris, all_triangles=True)
    up = Vector((0, 0, 1))
    samples = []
    strips = set()
    at_break = set()
    n = len(hegemony_H10.ring(hegemony_H10.XB))
    substrates = {
        'wedge_deck': wedge, 'wedge_flank': wedge, 'wedge_belly': wedge,
        'rail_p': objects[hegemony_H10.CODE + '_rail_p'].data,
        'rail_s': objects[hegemony_H10.CODE + '_rail_s'].data,
        'belly_step': objects['H10_belly'].data,
    }
    inlays = 0
    for region, mesh in substrates.items():
        mesh.calc_loop_triangles()
        parent = BVHTree.FromPolygons([v.co for v in mesh.vertices],
                                     [tuple(t.vertices) for t in mesh.loop_triangles], all_triangles=True)
        patches = [ob for ob in objects if ob.name.startswith(f'H10_{region}_panels_')]
        assert patches, f'missing H10 {region} inlays'
        for obj in patches:
            for face in obj.data.polygons:
                # A backwards normal bakes AO into the parent hull, blackening
                # the whole module even though the albedo and UVs are valid.
                assert face.area > 0, f'{obj.name} has a collapsed face'
                near, normal, _, distance = parent.find_nearest(face.center)
                assert near is not None and distance < .012 and face.normal.dot(normal) > .05, (
                    f'{obj.name} face {face.index} disagrees with the parent hull at {tuple(face.center)} '
                    f'(clearance {distance}, normal dot {face.normal.dot(normal) if normal else None}, area {face.area})')
                inlays += 1
    print(f'PASS R540: all {inlays} H10 inlay faces point out of their parent hull')

    for obj in objects:
        if not obj.name.startswith('H10_wedge_deck_panels_'):
            continue
        points = [v.co for v in obj.data.vertices]
        # Face centres also catch a panel that bridges a crease between its vertices.
        points.extend(p.center for p in obj.data.polygons)
        for point in points:
            hit, _, tri, _ = skin.ray_cast(point + 2 * up, -up)
            assert hit is not None, f'H10 inlay misses the wedge at {tuple(point)}'
            strip = frozenset(i % n for i in tris[tri])
            strips.add(strip)
            if abs(point.x - 4.45) < .001:
                at_break.add(strip)
            samples.append((point.z - hit.z, tuple(point)))
    deck = {frozenset((0, 1)), frozenset((17, 0))}
    shoulders = {frozenset((2, 3)), frozenset((15, 16))}
    assert deck | shoulders <= strips, 'missing H10 deck or shoulder coverage'
    low, point = min(samples)
    high, _ = max(samples)
    assert low > 0, f'H10 inlay under the wedge by {-low:.6f} at {point}'
    assert high < .014, f'H10 inlay stands proud of the wedge by {high:.6f}'
    assert at_break, 'missing inlay split at the H10 shoulder break (x=4.45)'
    print(f'PASS R540: H10 deck and shoulders, {len(samples)} samples, clearance {low:.6f} to {high:.6f}')


def check_sunward_weathering():
    """Issue 4574: every Sunward hull wears Ryan's Option C finish, and the approved Vigil keeps its own."""
    from voidsworn import stack

    calm_grime = dict(siron=.14, siron_gun=.15)
    calm_zones = {name: dict(zone, grime=calm_grime.get(name, zone['grime'])) for name, zone in stack.ZONES.items()}
    for code, tint in (('V17_37', .06), ('V1b_r_23', .06), ('V14_23', .06), ('V15_37', .06), ('V18_51', .06),
                       ('voidsworn_SB4', .12), ('voidsworn_SF3', .11)):
        ship = stack.for_ship(code)
        assert ship.LAYERS['colour_grain'] == tint, code
        assert ship.LAYERS['coat_roughness'] == .05, code
        assert ship.ZONES == calm_zones, f'{code}: only the siron and siron_gun grime may change'
        if code == 'voidsworn_SF3':
            assert ship.panel_nodes is stack.panel_nodes, code
        else:
            assert ship.panel_nodes.func is stack.vigil_panel_nodes, code
            assert ship.panel_nodes.keywords == dict(span=.08), code

    vigil = stack.for_ship('V16_37')
    assert vigil.LAYERS == dict(stack.LAYERS, grain=.80, grain_scale=320., rivets=0, scuff=.24, scuffs_on_edges=True,
                                parts_patchwork=1.0, colour_grain=0., colour_grain_scale=75.)
    assert vigil.LAYERS['coat_roughness'] == stack.LAYERS['coat_roughness'] == .18
    assert vigil.ZONES is stack.ZONES
    assert vigil.ZONES['siron']['grime'] == .55 and vigil.ZONES['siron_gun']['grime'] == .60
    assert vigil.panel_nodes.func is stack.vigil_panel_nodes
    assert vigil.panel_nodes.keywords == dict(span=.08, seat=.58, lip_gain=.12)
    assert stack.vigil_panel_nodes.__defaults__ == (None, None, .28, .86, .22)
    print('PASS issue 4574: seven Sunward hulls wear the calm finish and V16_37 keeps its approved one')


def check_materials():
    import bpy
    from unittest.mock import patch
    from eclipse import stack as eclipse_finish
    from hegemony import stack as meridian_finish
    from voidsworn import stack as sunward_finish
    from eclipse.machining import CUT_RELIEF, FRAME
    from paint_stack import Ctx, node, patchwork, surface_line, zone_material

    mask = bpy.data.images.new('dummy_masks', 4, 4)
    unstyled = object()
    assert patchwork(None, object(), unstyled, 1) == (unstyled, None)
    # issue 3155: the forged finish is every Sunward hull's default; only the Vigil keeps its own decal stations
    hammer = sunward_finish.for_ship('V17_37')
    assert hammer is not None and hammer.LAYERS['rivets'] == 0 and hammer.DECALS is sunward_finish.DECALS
    assert sunward_finish.for_ship('V16_37').DECALS is not sunward_finish.DECALS
    # the fighter still lays straight strakes, so it keeps the old finish and its painted rivets (Artoo, PR 3159), with the
    # hammered tone in the iron (issue 3794); the bomber moved to forged scale and takes the forged finish (issue 3794)
    fighter = sunward_finish.for_ship('voidsworn_SF3')
    assert fighter.LAYERS['rivets'] == 1 and fighter.LAYERS['colour_grain'] > 0 and fighter.panel_nodes is sunward_finish.panel_nodes
    bomber = sunward_finish.for_ship('voidsworn_SB4')
    assert bomber.LAYERS['rivets'] == 0 and bomber.panel_nodes is not sunward_finish.panel_nodes
    assert sunward_finish.LAYERS['grain'] == 0.
    assert sunward_finish.hull_bump_distance(21.) == .0008 * 1.28
    assert sunward_finish.hull_bump_distance(14.5) == .0008
    vigil = sunward_finish.for_ship('V16_37')
    for stack, zone in ((vigil, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
        swatch = bpy.data.materials.new('ps_' + zone + '_H')
        swatch.use_nodes = True
        ctx = Ctx(swatch.node_tree, mask, stack.SCALE)
        base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
        with patch('paint_stack.surface_line', wraps=surface_line) as lines:
            col, seam = patchwork(ctx, stack, base, 1)
        assert (seam is not None) == (stack is eclipse_finish), f'{zone}: unexpected finish relief'
        if stack is meridian_finish:
            assert col != base and lines.call_count == 3  # ink registration bars only
        elif stack is eclipse_finish:
            assert col != base and lines.call_count == 5  # Gatehouse r20 unframed-part fallback (r20_lattice)
        else:
            assert not lines.called, f'{zone}: the bake still has a projected surface register'
        if stack is eclipse_finish:
            attrs = {n.attribute_name for n in ctx.nt.nodes if n.type == 'ATTRIBUTE'}
            assert attrs == {FRAME, CUT_RELIEF}, 'machining finish does not come directly from the cut skin'
        else:
            assert not getattr(ctx, 'tool_profiles', None)
        assert not stack.ZONES[zone].get('rivets', stack.LAYERS['rivets']), zone
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask, 'rivets': mask}, [], None, [])
        assert any(n.label == 'NORMAL_PATCHWORK_HEIGHT' for n in material.node_tree.nodes) == (stack is eclipse_finish)
        orm = next(n for n in material.node_tree.nodes if n.label == 'ORM')
        ao = orm.inputs[0].links[0].from_node
        assert ao.label != 'TOOL_PROFILE_AO'
        assert orm.inputs[1].is_linked
    print('PASS R549: paint uses modelled relief, with no projected seams, covers or rivet rows')


if __name__ == '__main__':
    check_sunward_weathering()
    check()
    check_sunward_pilot_tiling()
    check_h10_inlays(check_pilot_layouts())
    check_materials()
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    check_eclipse_coverage(next((arg for arg in args if arg != '--layout-only'), None),
                           layout_only='--layout-only' in args)
