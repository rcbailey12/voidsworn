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
    for obj in objs:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        name = obj.name
        if warm_shell.is_strake_object(obj) or (
                obj.get('role') == 'hull' and '_rivets' in name and not name.startswith('sun_crest_')):
            strakes.append(obj)
        mat = _mat_name(obj)
        pk = obj.get('part_kind', '')
        if (name.startswith('sun_crest_') or name.startswith('sun_flank_') or name.startswith('sun_flight_')
                or mat in ('sun_window', 'glow', 'frost')
                or pk in ('slit', 'lamp', 'hatch', 'hatchbox', 'vent', 'gun', 'thruster')):
            details.append(obj)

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
    return len(strakes), len(details)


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
                          'S10_rail_1', 'S10_rail_12'):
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

    n_strakes, n_details = _check_zero_strake_overlaps(kit)
    print(f'PASS {kit.code}: forged crest (10 parts), {len(rows["P"])} window pairs, '
          f'0 strake/window overlaps ({n_strakes} strakes x {n_details} details), '
          f'{len(tips)} lit caps, {len(flight)} bay lamps, {len(lintels) + len(jambs)} lintel/jamb trim', flush=True)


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
for design in (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
               voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18):
    check(design)
print('PASS warm_shell_selftest: all 9 Sunward hulls, forged crest, and zero-strake-overlap checks verified', flush=True)
