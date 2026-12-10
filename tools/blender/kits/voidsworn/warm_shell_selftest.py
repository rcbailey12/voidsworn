"""Run with Blender in background mode and --python-exit-code 1."""

import sys
from pathlib import Path

import bmesh
import bpy
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
SHEETS = HERE.parents[1] / 'build_sheets'
sys.path[:0] = [str(SHEETS), str(HERE)]

import stack
import variants
import warm_shell
from ships import (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
                   voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18)

CREST_PARTS = (
    ('plinth', 'siron2'),
    ('collar', 'sun_bronze'),
    ('rivets', 'sworn'),
    ('rays', 'sun_bronze'),
    ('spines', 'sun_gold'),
    ('bezel', 'sun_gold'),
    ('moat', 'siron2'),
    ('dentils', 'sun_gold'),
    ('domed_disc', 'sun_bronze'),
    ('finial', 'sun_gold'),
)


def uses(obj, zone):
    return obj.type == 'MESH' and bool(obj.data.materials) and obj.data.materials[0].name == zone


def _mat_name(obj):
    if obj.type != 'MESH' or not obj.data.materials or obj.data.materials[0] is None:
        return ''
    return obj.data.materials[0].name


def _bvh(obj):
    if obj.type != 'MESH' or not len(obj.data.polygons):
        return None
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    if not faces:
        return None
    lo = (min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts))
    hi = (max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts))
    return lo, hi, BVHTree.FromPolygons(verts, faces)


def _aabb_hit(a_lo, a_hi, b_lo, b_hi):
    return not (a_lo[0] > b_hi[0] or b_lo[0] > a_hi[0]
                or a_lo[1] > b_hi[1] or b_lo[1] > a_hi[1]
                or a_lo[2] > b_hi[2] or b_lo[2] > a_hi[2])


def _is_manifold(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    ok = bool(bm.faces) and all(e.is_manifold for e in bm.edges)
    bm.free()
    return ok


def _check_zero_strake_overlaps(kit):
    objs = list(kit.coll.objects)
    strakes = []
    details = []
    portbezels = []
    fin_lights = []
    for obj in objs:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        name = obj.name
        name_lo = name.lower()
        mat = _mat_name(obj)
        pk = obj.get('part_kind', '')
        is_crest = name.startswith('sun_crest_')
        is_portbezel = ('portbezel' in name_lo) or ('bezel' in name_lo and not is_crest)
        is_fin_light = (mat == 'sun_tip')
        assert is_portbezel == warm_shell.is_port_bezel(obj), (
            f'{kit.code}: portbezel predicate mismatch on {name}')
        assert is_fin_light == warm_shell.is_fin_light(obj), (
            f'{kit.code}: fin-light predicate mismatch on {name}')
        if warm_shell.is_strake_object(obj) or (
                obj.get('role') == 'hull' and '_rivets' in name and not is_crest):
            strakes.append(obj)
        if (is_crest or name.startswith('sun_flank_') or name.startswith('sun_flight_')
                or mat in ('sun_window', 'glow', 'frost', 'sun_tip')
                or pk in ('slit', 'lamp', 'hatch', 'hatchbox', 'vent', 'gun', 'thruster')
                or is_portbezel):
            details.append(obj)
            if is_portbezel:
                portbezels.append(obj)
            if is_fin_light:
                fin_lights.append(obj)

    strake_bvhs = [(o, _bvh(o)) for o in strakes]
    detail_bvhs = [(o, _bvh(o)) for o in details]
    clashes = []
    for so, sb in strake_bvhs:
        if sb is None:
            continue
        slo, shi, sbvh = sb
        for do, db in detail_bvhs:
            if db is None or so is do:
                continue
            dlo, dhi, dbvh = db
            if _aabb_hit(slo, shi, dlo, dhi) and sbvh.overlap(dbvh):
                clashes.append((so.name, do.name))
    assert not clashes, f'{kit.code}: bronze strake/rivet overlap with hull details: {clashes[:10]}'

    # Also verify no amber flank window pane is pierced by any other hull mesh (except its own frame).
    hull_bvhs = [(o, _bvh(o)) for o in objs
                 if o.type == 'MESH' and o.get('role') == 'hull' and len(o.data.polygons)]
    pane_hits = []
    for obj, ob in hull_bvhs:
        if not obj.name.endswith('_amber_panes') or ob is None:
            continue
        olo, ohi, obvh = ob
        frame_name = obj.name.replace('_amber_panes', '_forged_frame')
        exempt = {frame_name}
        if obj.name.startswith('sun_flight_'):
            side_ch = obj.name[len('sun_flight_'):len('sun_flight_') + 1]
            exempt.add(f'sun_lintel_{side_ch}_bronze')
        for hobj, hb in hull_bvhs:
            if hobj is obj or hobj.name in exempt or hb is None:
                continue
            hlo, hhi, hbvh = hb
            if _aabb_hit(olo, ohi, hlo, hhi) and obvh.overlap(hbvh):
                pane_hits.append((obj.name, hobj.name))
    assert not pane_hits, f'{kit.code}: amber window pane pierced by hull geometry: {pane_hits[:10]}'
    return len(strakes), len(details), portbezels, fin_lights


def check(design):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    kit = variants.build(design)
    objs = kit.coll.objects

    # Detailed forged bronze Sunburst medallion checks (all 10 layers manifold, fluted rays, faceted boss, seam-safe).
    seams = [r['x'] for r in kit.inside if r['kind'] == 'break' and r.get('orient', 'trans') == 'trans']
    for part, zone in CREST_PARTS:
        name = 'sun_crest_' + part
        assert name in objs, f'{kit.code}: missing {name}'
        ob = objs[name]
        assert uses(ob, zone), f'{kit.code}: {name} expected {zone}, got {_mat_name(ob)}'
        assert _is_manifold(ob), f'{kit.code}: {name} is not closed manifold geometry'
        xs = [(ob.matrix_world @ v.co).x for v in ob.data.vertices]
        x_lo, x_hi = min(xs), max(xs)
        for sx in seams:
            assert not (x_lo < sx < x_hi), f'{kit.code}: {name} crosses transverse break seam x={sx:.3f}'

    rays = objs['sun_crest_rays']
    dome = objs['sun_crest_domed_disc']
    bezel = objs['sun_crest_bezel']
    finial = objs['sun_crest_finial']
    assert len(rays.data.vertices) >= 8 * 6 * 11, f'{kit.code}: rays lack sculpted fluted cross-sections'
    assert len(dome.data.vertices) >= 12 * 16, f'{kit.code}: dome lacks faceted engraved rings'
    assert all(not p.use_smooth for p in dome.data.polygons), f'{kit.code}: dome must stay flat-shaded forged facets'
    assert (max(v.co.z for v in finial.data.vertices)
            > max(v.co.z for v in dome.data.vertices)
            > max(v.co.z for v in bezel.data.vertices))

    assert any(uses(o, 'sun_gold') and '_plates_' in o.name for o in objs), f'{kit.code}: missing sun_gold plate trim'
    if design is voidsworn_S10:
        for kept_band in ('S10_band0_top', 'S10_band0_top_cap', 'S10_band1_top', 'S10_band1_top_cap',
                          'S10_rail_1', 'S10_rail_12', 'S10_band_plates_sun_gold'):
            assert kept_band in objs and len(objs[kept_band].data.polygons) > 0, (
                f'{kit.code}: strake {kept_band} missing after clearance cuts')

    rows = {side: sorted(o.name.split(f'_{side}')[1] for o in objs if o.name.startswith(f'sun_flank_{side}')
                         and uses(o, 'sun_window')) for side in ('P', 'S')}
    assert rows['P'] == rows['S'] and len(rows['P']) >= 2
    assert all(o.get('role') == 'hull' for o in objs if uses(o, 'sun_window'))
    tips = {o.get('grp') for o in objs if uses(o, 'sun_tip')}
    if design is not voidsworn_SB4:  # The bomber has no radiator cap.
        assert tips, f'{kit.code}: missing sun_tip fin markers'
    if design is voidsworn_V17:
        assert tips == {f'RAD{i}' for i in range(1, 6)}, f'Hammer tips mismatch: {tips}'
    flight = [o for o in objs if o.name.startswith('sun_flight_') and uses(o, 'sun_window')]
    lintels = [o for o in objs if o.name.startswith('sun_lintel_')]
    jambs = [o for o in objs if o.name.startswith('sun_jamb_')]
    assert len(flight) == (22 if design is voidsworn_V18 else 0)
    assert len(lintels) == (4 if design is voidsworn_V18 else 0)
    assert len(jambs) == (4 if design is voidsworn_V18 else 0)

    n_strakes, n_details, portbezels, fin_lights = _check_zero_strake_overlaps(kit)
    if design is voidsworn_S10:
        bezel_names = sorted(o.name for o in portbezels)
        expected_bezels = sorted(f'S10_portbezel_{s}{i}' for s in ('p', 's') for i in range(1, 5))
        assert bezel_names == expected_bezels, f'{kit.code}: checked portbezels mismatch: {bezel_names}'
    if design is not voidsworn_SB4:
        assert len(fin_lights) > 0 and len(fin_lights) == len(tips), (
            f'{kit.code}: sun_tip fin lights checked ({len(fin_lights)}) != lit caps ({len(tips)})')
    print(f'PASS {kit.code}: forged crest (10 parts), {len(rows["P"])} window pairs, '
          f'0 strake/detail overlaps ({n_strakes} strakes x {n_details} details; '
          f'{len(portbezels)} portbezels, {len(flight)} bay lamps, {len(fin_lights)} sun_tip fin lights), '
          f'{len(tips)} lit caps, {len(lintels) + len(jambs)} lintel/jamb trim', flush=True)
    return len(portbezels), len(flight), len(fin_lights)


assert stack.ZONES['sun_bronze']['rough'] > stack.ZONES['sun_gold']['rough']
assert all(stack.ZONES[z]['metal'] > .8 for z in ('sun_bronze', 'sun_gold'))
assert 'sun_window' in stack.GLOW_HULL
for zone in ('sun_window', 'sun_tip'):
    col = stack.GLOW_FLAT[zone][1]()
    assert stack.THRESHOLD > col[0] > col[1] > col[2]
for code in ('V16_37', 'V17_37', 'V18_51'):
    ship_stack = stack.for_ship(code)
    assert ship_stack is not None
    assert 'sun_bronze' in ship_stack.ZONES and 'sun_gold' in ship_stack.ZONES
    assert 'sun_window' in ship_stack.GLOW_HULL and 'sun_tip' in ship_stack.GLOW
total_portbezels = 0
total_bay_lamps = 0
total_fin_lights = 0
for design in (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
               voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18):
    n_pb, n_fl, n_ft = check(design)
    total_portbezels += n_pb
    total_bay_lamps += n_fl
    total_fin_lights += n_ft
assert total_portbezels == 8, f'expected 8 checked Vigil portbezels across fleet, got {total_portbezels}'
assert total_bay_lamps == 22, f'expected 22 checked Hearth sun_flight_ bay lamps across fleet, got {total_bay_lamps}'
assert total_fin_lights > 0, f'expected non-zero sun_tip fin lights checked across fleet, got {total_fin_lights}'
print(f'PASS warm_shell_selftest: all 9 Sunward hulls, forged crest, and zero-strake-overlap checks verified '
      f'(totals checked: {total_portbezels} portbezels, {total_bay_lamps} sun_flight_ bay lamps, '
      f'{total_fin_lights} sun_tip fin lights)', flush=True)
