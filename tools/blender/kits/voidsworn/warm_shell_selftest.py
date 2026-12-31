"""Run with Blender in background mode and --python-exit-code 1."""

import sys
from math import copysign, cos, radians, sin
from pathlib import Path
from types import SimpleNamespace

import bmesh
import bpy
from mathutils import Vector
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

VIEWPORT_PARTS = (
    ('forged_frame', 'siron2'),
    ('reveal', 'dark'),
    ('bronze_trim', 'sun_bronze'),
    ('gold_accent', 'sun_gold'),
    ('mullions_bolts', 'sworn'),
    ('amber_panes', 'sun_window'),
)


# Seats whose rim runs past the deck's edge onto both side slopes: (x, radius) on the real hull. The rim check must refuse them.
BAD_SEATS = {'voidsworn_SF3': (.192, .0688), 'voidsworn_S9O': (1.755, .2795)}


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


def _check_armored_viewports_and_sockets(kit, strakes, details):
    """Verify every flank viewport and Hearth approach lamp has real 3D recessed armored housings and that every
    strake-to-viewport socket collar is manifold, clear of glass/fittings, and flush-seated onto both strake and frame."""
    objs = kit.coll.objects
    pane_objs = sorted([o for o in objs if o.type == 'MESH' and o.name.endswith('_amber_panes')
                        and o.name.startswith(('sun_flank_', 'sun_flight_'))], key=lambda o: o.name)
    assert pane_objs, f'{kit.code}: no armored viewports found'
    recessed_count = 0
    for pane in pane_objs:
        prefix = pane.name[:-len('_amber_panes')]
        for suffix, zone in VIEWPORT_PARTS:
            nm = f'{prefix}_{suffix}'
            assert nm in objs, f'{kit.code}: missing armored viewport part {nm}'
            ob = objs[nm]
            assert uses(ob, zone), f'{kit.code}: {nm} expected {zone}, got {_mat_name(ob)}'
            assert _is_manifold(ob), f'{kit.code}: {nm} is not closed manifold geometry'

        # Verify amber glass is genuinely recessed BEHIND the armored frame and bronze visor hood (never a protruding box).
        frame_ob = objs[f'{prefix}_forged_frame']
        bronze_ob = objs[f'{prefix}_bronze_trim']
        side_sign = 1.0 if f'_P' in prefix else -1.0
        # Measure outward extent along the pane's mean face normal (pointing outboard).
        mw_p = pane.matrix_world
        p_normals = [mw_p.to_3x3() @ poly.normal for poly in pane.data.polygons if (mw_p.to_3x3() @ poly.normal).y * side_sign > 0.35]
        assert p_normals, f'{kit.code}: {pane.name} has no outward-facing glass polygons'
        n_out = sum(p_normals, p_normals[0] * 0.0).normalized()
        p_max = max((mw_p @ v.co).dot(n_out) for v in pane.data.vertices)
        f_max = max((frame_ob.matrix_world @ v.co).dot(n_out) for v in frame_ob.data.vertices)
        b_max = max((bronze_ob.matrix_world @ v.co).dot(n_out) for v in bronze_ob.data.vertices)
        min_recess = max(0.0006, kit.length * 0.00020)
        min_visor = max(0.0003, kit.length * 0.00008)
        assert f_max > p_max + min_recess, (
            f'{kit.code}: {pane.name} is not recessed behind forged frame ({p_max:.4f} vs {f_max:.4f})')
        assert b_max > f_max + min_visor, (
            f'{kit.code}: {prefix}_bronze_trim visor does not stand proud of frame ({b_max:.4f} vs {f_max:.4f})')
        recessed_count += 1

    # Verify layered armored glass per-vertex ps_glow/ps_kind attributes and preview shader parity.
    win_mat = bpy.data.materials.get('sun_window')
    assert win_mat is not None and win_mat.use_nodes, f'{kit.code}: missing node-based sun_window material'
    bsdf = win_mat.node_tree.nodes.get('Principled BSDF')
    assert bsdf is not None, f'{kit.code}: sun_window missing Principled BSDF'
    assert bsdf.inputs['Roughness'].default_value <= 0.20, (
        f'{kit.code}: sun_window glass roughness too matte ({bsdf.inputs["Roughness"].default_value:.3f})')
    assert bsdf.inputs['Emission Color'].is_linked, f'{kit.code}: sun_window Emission Color must be procedurally linked'
    assert any(n.type == 'ATTRIBUTE' and n.attribute_name == 'ps_glow' for n in win_mat.node_tree.nodes), (
        f'{kit.code}: sun_window preview material does not read ps_glow')

    flight_seeds = []
    for pane in pane_objs:
        me = pane.data
        assert pane.get('sun_window_uv') == 1, f'{kit.code}: {pane.name} missing sun_window_uv mark'
        ca = me.color_attributes.get('ps_glow')
        ka = me.attributes.get('ps_kind')
        assert ca is not None and ka is not None, f'{kit.code}: {pane.name} missing ps_glow or ps_kind'
        n_v = len(me.vertices)
        assert len(ca.data) == n_v and len(ka.data) == n_v
        vals = [tuple(ca.data[i].color) for i in range(n_v)]
        kinds = [ka.data[i].value for i in range(n_v)]
        assert all(abs(k - 3.0) < 1e-4 for k in kinds), f'{kit.code}: {pane.name} ps_kind must be 3.0'
        vs = [c[0] for c in vals]
        es = [round(c[1], 4) for c in vals]
        us = [c[2] for c in vals]
        as_ = [c[3] for c in vals]
        assert min(vs) <= 0.05 and max(vs) >= 0.95, f'{kit.code}: {pane.name} degenerate v_local ({min(vs):.3f}..{max(vs):.3f})'
        assert min(us) <= 0.05 and max(us) >= 0.95, f'{kit.code}: {pane.name} degenerate u_local ({min(us):.3f}..{max(us):.3f})'
        if pane.name.startswith('sun_flight_'):
            assert all(a_ > 0.5 for a_ in as_), f'{kit.code}: {pane.name} lamp mode alpha expected 1.0'
            flight_seeds.append(es[0])
        else:
            assert all(a_ < 0.5 for a_ in as_), f'{kit.code}: {pane.name} flank viewport alpha expected 0.0'
            uniq_e = sorted(set(es))
            assert len(uniq_e) == 3, f'{kit.code}: {pane.name} expected 3 distinct per-pane seeds, got {uniq_e}'
            assert uniq_e[-1] - uniq_e[0] >= 0.55, f'{kit.code}: {pane.name} per-pane seed contrast too narrow ({uniq_e})'
        # Verify stack.glow_vertex preserves pre-authored ps_glow and keeps ps_kind=3.0.
        stack.glow_vertex(pane)
        vals_after = [tuple(me.color_attributes['ps_glow'].data[i].color) for i in range(n_v)]
        assert all(abs(a_[j] - b_[j]) < 1e-5 for a_, b_ in zip(vals, vals_after) for j in range(4)), (
            f'{kit.code}: glow_vertex mutated authored ps_glow on {pane.name}')
        assert all(abs(me.attributes['ps_kind'].data[i].value - 3.0) < 1e-4 for i in range(n_v))

    # Verify every strake-to-viewport socket collar is closed manifold, clear of glass/fittings, and engages BOTH a strake and its viewport frame.
    strake_set_bvhs = [_bvh(o) for o in objs
                       if (warm_shell.is_strake_object(o)
                           or (o.type == 'MESH' and o.get('role') == 'hull' and '_plates_siron2' in o.name))]
    strake_set_bvhs = [b for b in strake_set_bvhs if b is not None]
    forbidden_for_sockets = []
    for do in details:
        if do.name.startswith('sun_flank_') and not do.name.endswith(('_amber_panes', '_reveal')):
            continue
        db = _bvh(do)
        if db is not None:
            forbidden_for_sockets.append((do.name, db))

    socket_objs = sorted([o for o in objs if o.type == 'MESH' and o.name.endswith('_strake_sockets')],
                         key=lambda o: o.name)
    socket_islands = 0
    for sob in socket_objs:
        assert uses(sob, 'sun_bronze'), f'{kit.code}: {sob.name} expected sun_bronze'
        assert _is_manifold(sob), f'{kit.code}: {sob.name} is not closed manifold'
        prefix = sob.name[:-len('_strake_sockets')]
        vp_hosts = [_bvh(objs[f'{prefix}_{s}']) for s in ('forged_frame', 'bronze_trim') if f'{prefix}_{s}' in objs]
        vp_hosts = [b for b in vp_hosts if b is not None]
        assert vp_hosts, f'{kit.code}: {sob.name} missing host viewport meshes'

        # Check every individual socket island bridges both viewport housing and a hull strake with zero glass/fitting clash.
        mw = sob.matrix_world
        verts = [mw @ v.co for v in sob.data.vertices]
        faces = [tuple(poly.vertices) for poly in sob.data.polygons]
        for isl_faces in warm_shell._mesh_islands(verts, faces):
            used = sorted({v for f in isl_faces for v in f})
            remap = {v: idx for idx, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(remap[v] for v in f) for f in isl_faces]
            ilo = (min(v.x for v in iv), min(v.y for v in iv), min(v.z for v in iv))
            ihi = (max(v.x for v in iv), max(v.y for v in iv), max(v.z for v in iv))
            ibvh = BVHTree.FromPolygons(iv, if_)
            for fnm, (flo, fhi, fbvh) in forbidden_for_sockets:
                assert not (_aabb_hit(ilo, ihi, flo, fhi) and ibvh.overlap(fbvh)), (
                    f'{kit.code}: socket {sob.name} overlaps forbidden detail {fnm}')
            hits_vp = any(_aabb_hit(ilo, ihi, hlo, hhi) and ibvh.overlap(hbvh) for hlo, hhi, hbvh in vp_hosts)
            hits_strake = any(_aabb_hit(ilo, ihi, slo, shi) and ibvh.overlap(sbvh) for slo, shi, sbvh in strake_set_bvhs)
            assert hits_vp, f'{kit.code}: socket island in {sob.name} is not seated onto its viewport housing'
            assert hits_strake, f'{kit.code}: socket island in {sob.name} does not engage any hull strake'
            socket_islands += 1

    for extra_sfx, extra_mat in (('_strake_socket_base', 'siron2'), ('_strake_socket_bolts', 'sworn')):
        for ob in objs:
            if ob.type == 'MESH' and ob.name.endswith(extra_sfx):
                assert uses(ob, extra_mat), f'{kit.code}: {ob.name} expected {extra_mat}'
                assert _is_manifold(ob), f'{kit.code}: {ob.name} is not closed manifold'

    return recessed_count, len(socket_objs), socket_islands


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
        is_socket = name.endswith(('_strake_sockets', '_strake_socket_base', '_strake_socket_bolts'))
        is_portbezel = ('portbezel' in name_lo) or ('bezel' in name_lo and not is_crest)
        is_fin_light = (mat == 'sun_tip')
        assert is_portbezel == warm_shell.is_port_bezel(obj), (
            f'{kit.code}: portbezel predicate mismatch on {name}')
        assert is_fin_light == warm_shell.is_fin_light(obj), (
            f'{kit.code}: fin-light predicate mismatch on {name}')
        if warm_shell.is_strake_object(obj) or (
                obj.get('role') == 'hull' and '_rivets' in name and not is_crest):
            strakes.append(obj)
        if not is_socket and (is_crest or name.startswith('sun_flank_') or name.startswith('sun_flight_')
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

    # Also verify no amber flank/flight window pane is pierced by any other hull mesh (except its own dark reveal backing).
    hull_bvhs = [(o, _bvh(o)) for o in objs
                 if o.type == 'MESH' and o.get('role') == 'hull' and len(o.data.polygons)]
    pane_hits = []
    for obj, ob in hull_bvhs:
        if not obj.name.endswith('_amber_panes') or ob is None:
            continue
        olo, ohi, obvh = ob
        prefix = obj.name[:-len('_amber_panes')]
        exempt = {prefix + '_reveal'}
        for hobj, hb in hull_bvhs:
            if hobj is obj or hobj.name in exempt or hb is None:
                continue
            hlo, hhi, hbvh = hb
            if _aabb_hit(olo, ohi, hlo, hhi) and obvh.overlap(hbvh):
                pane_hits.append((obj.name, hobj.name))
    assert not pane_hits, f'{kit.code}: amber window pane pierced by hull geometry: {pane_hits[:10]}'
    recessed_count, socket_vp_count, socket_islands = _check_armored_viewports_and_sockets(kit, strakes, details)
    return len(strakes), len(details), portbezels, fin_lights, recessed_count, socket_vp_count, socket_islands


def _rim_faults(deck, height, cx, r):
    """The degrees at which a crest rim at cx leaves its own level deck facet. A raised centre panel's chamfer (V17, SF3) is
    fine: level deck starts again just outboard of it. A side slope is not."""
    def at(x, y):
        return deck.ray_cast(Vector((x, y, height)), Vector((0, 0, -1)))[:2]
    mid, up = at(cx, 0.)

    def level(x, y, facet=.97):
        p, n = at(x, y)
        return p is not None and n.dot(up) >= facet and (
            abs(p.z - mid.z + ((x - mid.x) * up.x + (y - mid.y) * up.y) / up.z) <= .185 * r)
    rim = [(deg, cx + r * cos(radians(deg)), r * sin(radians(deg))) for deg in range(360)]
    return [deg for deg, x, y in rim
            if not (level(x, y) or level(x, y, 0.) and level(x, y + copysign(.15 * r, y)))]


def _past_sf3_deck(points):
    """Points beyond the edge of SF3's flat deck, by the sheet's own section (half_ring's fifth point is the chine)."""
    size = voidsworn_SF3.LENGTH
    return [p for p in points if abs(p.y) > voidsworn_SF3.half_ring(p.x / size)[4][0] * size]


def _check_crest_seat(kit):
    """PT10 note_029, read off the finished ship: the medallion is centred, its whole rim lies on level upward-facing deck,
    and it touches no gun, engine, spire or other fitting."""
    objs = [o for o in kit.coll.objects if o.type == 'MESH' and len(o.data.polygons)]
    rays = kit.coll.objects['sun_crest_rays']
    pts = [rays.matrix_world @ v.co for v in rays.data.vertices]
    cx, cy = ((min(p[i] for p in pts) + max(p[i] for p in pts)) / 2 for i in (0, 1))
    r = (max(p.x for p in pts) - min(p.x for p in pts)) / 2
    assert abs(cy) <= 1e-4, f'{kit.code}: sunburst crest sits {cy:.3f} off the centreline'
    deck = warm_shell._surface([o for o in objs if o.get('role') == 'hull' and not o.name.startswith('sun_')
                                and '_plates_' not in o.name and '_rivets' not in o.name
                                and not warm_shell.is_strake_object(o)])

    up = deck.ray_cast(Vector((cx, 0., kit.length)), Vector((0, 0, -1)))[1]
    assert up.z >= .88, f'{kit.code}: crest centre sits on a slope (normal z {up.z:.2f})'
    faults = _rim_faults(deck, kit.length, cx, r)
    assert not faults, f'{kit.code}: crest rim runs past the deck edge at {len(faults)} of 360 degrees, from {faults[0]}'
    if kit.code in BAD_SEATS:
        assert len(_rim_faults(deck, kit.length, *BAD_SEATS[kit.code])) > 90, f'{kit.code}: the rim check misses an overhang'
    if kit.code == 'voidsworn_SF3':
        past = _past_sf3_deck(pts)
        assert not past, f'{kit.code}: {len(past)} ray points lie past the deck edge'
        shift = Vector((BAD_SEATS[kit.code][0] - cx, 0, 0))
        assert _past_sf3_deck([p + shift for p in pts]), f'{kit.code}: the deck width check misses an overhang'
    fittings = [(o.name, _bvh(o)) for o in objs if o.get('role') not in ('hull', 'interior')]
    for part, _ in CREST_PARTS:
        lo, hi, tree = _bvh(kit.coll.objects['sun_crest_' + part])
        hits = [name for name, (flo, fhi, ftree) in fittings if _aabb_hit(lo, hi, flo, fhi) and tree.overlap(ftree)]
        assert not hits, f'{kit.code}: sun_crest_{part} runs into {hits[:4]}'
    return cx, r


def _fixture_crest(section, keepouts=(), engine_reach=None):
    """_crest on a plain 20-long deck with this (y, z) cross-section: (centre y, scale), or None when it refuses the deck.
    engine_reach marks the keep-outs as stern engines whose bodies reach that far round their axis."""
    n = len(section)
    deck = BVHTree.FromPolygons([(x, y, z) for x in (-10., 10.) for y, z in section],
                                [(i, i + n, i + n + 1, i + 1) for i in range(n - 1)])
    engines = range(len(keepouts)) if engine_reach is not None else ()
    kit = SimpleNamespace(code='fixture', length=20., inside=[], keepouts=[(Vector(p), d) for p, d in keepouts],
                          keepout_normal={i: Vector((-1, 0, 0)) for i in engines},
                          keepout_fit={i: (Vector(keepouts[i][0]), 0., 1., 1.) for i in engines},
                          keepout_hole={i: (0., engine_reach) for i in engines},
                          change=lambda *a: None, _obj=lambda *a, **k: None)
    try:
        centre, r = warm_shell._crest(kit, deck, deck, 20.)
    except ValueError:
        return None
    return round(centre.y, 4), round(r / (20. * .043), 2)


def check_crest_rules():
    flat = [(-4, 1), (4, 1)]
    assert _fixture_crest(flat) == (0., 1.), 'a clear deck takes the full-size crest amidships'
    # Mounts down the port side leave a full-size seat to starboard and a smaller one on the centreline: the centreline wins.
    mounts = [((i / 4, 1.1, 1.), .4) for i in range(-40, 41)]
    assert _fixture_crest(flat, mounts) == (0., .68), 'a smaller centred crest must beat a larger one off to the side'
    # A shallow side slope (22.5 degrees, as SF3's), a chamfered centre panel with level deck outboard, then a cliff.
    slope = [(-4, -.325), (-.8, 1.), (.8, 1.), (4, -.325)]
    panel = [(-4, .95), (-.35, .95), (-.3, 1.), (.3, 1.), (.35, .95), (4, .95)]
    cliff = [(-4, .8), (-.8001, .8), (-.8, 1.), (.8, 1.), (.8001, .8), (4, .8)]
    assert _fixture_crest(slope) == (0., .84), 'the crest rim must not rest on a side slope'
    assert _fixture_crest(panel) == (0., 1.), 'a raised centre panel must not push the crest away'
    assert _fixture_crest(cliff) == (0., .84), 'the crest rim must not hang over a drop'
    assert _fixture_crest([(-4, -2.31), (4, 2.31)]) is None, 'a 30 degree slope is no dorsal deck'
    assert _fixture_crest([(-4, -2.04), (.25, .127), (4, 3.057)]) is None, 'no part of the rim may face 38 degrees off level'
    # A stern engine's round keep-out covers the whole deck: only the engine's own reach may refuse the seat.
    stern = [((0., 0., -1.), 50.)]
    assert _fixture_crest(flat, stern, engine_reach=.5) == (0., 1.), 'an engine well under the deck must not block it'
    assert _fixture_crest(flat, stern, engine_reach=1.9) is None, 'an engine that reaches the deck blocks it'
    assert _fixture_crest(flat, stern) is None, 'any other mount keeps its whole keep-out'


def _check_frozen_vigil(kit):
    """Validate the approved frozen V16-HYBRID Vigil build sheet without recreating legacy procedural geometry."""
    objs = kit.coll.objects
    ext_meshes = [o for o in objs if o.type == 'MESH']
    in_meshes = [o for o in kit.cin.objects if o.type == 'MESH']
    assert len(ext_meshes) == 290, f'{kit.code}: expected 290 exterior meshes, got {len(ext_meshes)}'
    assert len(in_meshes) == 174, f'{kit.code}: expected 174 interior meshes, got {len(in_meshes)}'
    assert all(o.get('interior_kit') == 3 for o in in_meshes), f'{kit.code}: interior_kit must be 3'

    # Stage 4 pressure-hull skin modifier on S10_pressure_shell only (no doubled liner).
    assert 'S10_pressure_shell' in objs and 'voidsworn_S10_hull' in objs, f'{kit.code}: missing pressure shell or hull'
    shell_ob = objs['S10_pressure_shell']
    assert shell_ob.get('role') == 'hull' and len(shell_ob.data.polygons) == 740, (
        f'{kit.code}: S10_pressure_shell expected 740 hull tris, got {len(shell_ob.data.polygons)}')
    solidify_mods = [(o.name, m) for o in ext_meshes + in_meshes for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify_mods) == 1 and solidify_mods[0][0] == 'S10_pressure_shell', (
        f'{kit.code}: unexpected SOLIDIFY modifiers: {[n for n, _ in solidify_mods]}')
    skin = solidify_mods[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - voidsworn_S10.SHELL) < 1e-6, (
        f'{kit.code}: skin modifier mismatch ({skin.name}, {skin.thickness})')
    assert skin.offset == -1.0 and not skin.use_rim, f'{kit.code}: skin modifier offset/rim mismatch'

    # Approved V16-HYBRID consolidated bands, bronze focal trim, cladding, and zero double-dressed legacy objects.
    for need, zone in (
        ('voidsworn_S10_hull', 'siron'),
        ('S10_pressure_shell', 'siron'),
        ('S10_band_siron', 'siron'),
        ('S10_band_sworn', 'sworn'),
        ('S10_reliquary_sbronze', 'sbronze'),
        ('S10_reliquary_embar', 'embar'),
        ('S10_embrasure_siron2', 'siron2'),
        ('S10_board_pad_siron2', 'siron2'),
        ('Scarfed cladding', 'siron2'),
        ('Forked ram and power trunk', 'siron'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'{kit.code}: missing frozen hybrid part {need}'
        assert uses(objs[need], zone), f'{kit.code}: {need} expected {zone}, got {_mat_name(objs[need])}'
    assert not [o.name for o in ext_meshes if o.name.startswith(('sun_crest_', 'sun_flank_', 'S10_portbezel_'))], (
        f'{kit.code}: frozen hybrid unexpectedly contains legacy procedural warm_shell objects')

    # Single-material standalone glow objects (zero glow faces falling back to hull or parts).
    glow_objs = []
    for o in ext_meshes:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1, f'{kit.code}: {o.name} must be single-material, got {[m.name for m in mats]}'
        if mats[0].name in stack.GLOW:
            glow_objs.append(o)
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 33 and glow_tris == 4216, (
        f'{kit.code}: expected 33 standalone glow objects / 4216 tris, got {len(glow_objs)} / {glow_tris}')
    assert objs['S10_reliquary_embar'] in glow_objs and objs['S10_reliquary_embar'].get('role') == 'hull'
    frost_lights = sorted(o.name for o in glow_objs if _mat_name(o) == 'frost')
    assert frost_lights == ['L3p_body_frost', 'L3s_body_frost', 'L6p_body_frost', 'L6s_body_frost'], (
        f'{kit.code}: frost running lights mismatch: {frost_lights}')

    # Equivalent band-to-glow clearance check on consolidated V16-HYBRID hull bands.
    band_bvhs = [(o, _bvh(o)) for o in (objs['S10_band_siron'], objs['S10_band_sworn'])]
    glow_bvhs = [(o, _bvh(o)) for o in glow_objs]
    clashes = []
    for bo, bb in band_bvhs:
        blo, bhi, bbvh = bb
        for go, gb in glow_bvhs:
            glo, ghi, gbvh = gb
            if _aabb_hit(blo, bhi, glo, ghi) and bbvh.overlap(gbvh):
                clashes.append((bo.name, go.name))
    assert not clashes, f'{kit.code}: frozen band/glow overlap: {clashes[:8]}'

    # Exact evaluated triangle count (including S10_pressure_shell SOLIDIFY inner liner).
    eval_tris = sum(len(o.data.polygons) for o in ext_meshes + in_meshes) + len(shell_ob.data.polygons)
    assert eval_tris == 181716, f'{kit.code}: expected 181716 evaluated tris, got {eval_tris}'
    print(f'PASS {kit.code}: frozen V16-HYBRID verified (skin SOLIDIFY 740x2 on S10_pressure_shell, '
          f'S10_band_siron/sworn 0 glow clashes, {len(glow_objs)} standalone glow objs / {glow_tris} tris, '
          f'{eval_tris} evaluated tris, {len(in_meshes)} interior objs)', flush=True)
    return 0, 0, 0, 0, 0


def _check_frozen_hearth(kit):
    """Validate the approved frozen V18-HYBRID Hearth build sheet without recreating legacy procedural geometry."""
    objs = kit.coll.objects
    ext_meshes = [o for o in objs if o.type == 'MESH']
    in_meshes = [o for o in kit.cin.objects if o.type == 'MESH']
    assert len(ext_meshes) == 612, f'{kit.code}: expected 612 exterior meshes, got {len(ext_meshes)}'
    assert len(in_meshes) == 54, f'{kit.code}: expected 54 interior meshes, got {len(in_meshes)}'
    want_ratio = voidsworn_V18.SHELL / voidsworn_V18.LENGTH
    assert all(o.get('interior_kit') == 3 and abs(o.get('wreck_skin_ratio', 0.0) - want_ratio) < 1e-6 for o in in_meshes), (
        f'{kit.code}: interior_kit or wreck_skin_ratio mismatch')

    # Stage 4 closed pressure-hull rim-only skin modifier on voidsworn_V18_hull only.
    assert 'voidsworn_V18_hull' in objs, f'{kit.code}: missing voidsworn_V18_hull'
    hull_ob = objs['voidsworn_V18_hull']
    assert hull_ob.get('role') == 'hull' and len(hull_ob.data.polygons) == 1900, (
        f'{kit.code}: voidsworn_V18_hull expected 1900 hull tris, got {len(hull_ob.data.polygons)}')
    solidify_mods = [(o.name, m) for o in ext_meshes + in_meshes for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify_mods) == 1 and solidify_mods[0][0] == 'voidsworn_V18_hull', (
        f'{kit.code}: unexpected SOLIDIFY modifiers: {[n for n, _ in solidify_mods]}')
    skin = solidify_mods[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - voidsworn_V18.SHELL) < 1e-6, (
        f'{kit.code}: skin modifier mismatch ({skin.name}, {skin.thickness})')
    assert skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, f'{kit.code}: skin modifier offset/rim mismatch'

    # Approved V18-HYBRID bow armour, forged hangar lamps, sun emblem, radiator core, and zero legacy warm_shell duplicates.
    for need, zone in (
        ('voidsworn_V18_hull', 'siron'),
        ('helm_brow', 'siron'),
        ('helm_jaw', 'siron'),
        ('prow_rollT_p', 'sun_bronze'),
        ('prow_rollT_s', 'sun_bronze'),
        ('half_sun', 'sun_gold'),
        ('rose_ring', 'sun_gold'),
        ('rose_ray', 'sun_gold'),
        ('rose_boss', 'ember'),
        ('fin_core', 'embar'),
        ('furnace_bed', 'ember'),
        ('bay_lamp_p', 'sun_window'),
        ('bay_lamp_s', 'sun_window'),
        ('clerestory_glass_p', 'sun_window'),
        ('clerestory_glass_s', 'sun_window'),
        ('bridge_glass', 'sun_window'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'{kit.code}: missing frozen hybrid part {need}'
        assert uses(objs[need], zone), f'{kit.code}: {need} expected {zone}, got {_mat_name(objs[need])}'
    assert not [o.name for o in ext_meshes if o.name.startswith(('sun_crest_', 'sun_flank_', 'sun_flight_', 'sun_lintel_', 'sun_jamb_'))], (
        f'{kit.code}: frozen hybrid unexpectedly contains legacy procedural warm_shell objects')

    # Single-material standalone glow objects (zero glow faces falling back to hull or parts).
    glow_objs = []
    for o in ext_meshes:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1, f'{kit.code}: {o.name} must be single-material, got {[m.name for m in mats]}'
        if mats[0].name in stack.GLOW:
            glow_objs.append(o)
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 26 and glow_tris == 4868, (
        f'{kit.code}: expected 26 standalone glow objects / 4868 tris, got {len(glow_objs)} / {glow_tris}')
    glow_by_zone = {}
    for o in glow_objs:
        z = _mat_name(o)
        glow_by_zone[z] = glow_by_zone.get(z, 0) + 1
    assert glow_by_zone == {'sun_window': 11, 'glow': 10, 'ember': 4, 'embar': 1}, (
        f'{kit.code}: unexpected glow zone breakdown: {glow_by_zone}')
    sun_wins = [o for o in glow_objs if _mat_name(o) == 'sun_window']
    assert all(o.get('role') == 'hull' for o in sun_wins), f'{kit.code}: sun_window meshes must carry role hull'
    assert sorted(o.name for o in sun_wins if o.get('sun_window_lamp') == 1) == [
        'bay_lamp_p', 'bay_lamp_s', 'cap_lens_p', 'cap_lens_s', 'lintel_lamp_p', 'lintel_lamp_s',
    ], f'{kit.code}: sun_window_lamp set mismatch'

    # Turret pivots and turning children (including turning optic glass).
    for fid in ('DTP', 'DTS', 'FLP', 'FLS'):
        pv = objs.get(fid + '_turret')
        assert pv is not None and pv.type == 'EMPTY' and pv.get('turret') == 1, f'{kit.code}: missing pivot {fid}_turret'
    turning = [o for o in ext_meshes if o.get('role') == 'turn']
    assert len(turning) == 90 and all(o.parent is objs[o.get('grp') + '_turret'] and o.get('turret') == 1 for o in turning), (
        f'{kit.code}: turret turning parent mismatch ({len(turning)})')

    ext_tris = sum(len(o.data.polygons) for o in ext_meshes)
    in_tris = sum(len(o.data.polygons) for o in in_meshes)
    assert ext_tris == 170844 and in_tris == 36732 and ext_tris + in_tris == 207576, (
        f'{kit.code}: triangle count mismatch ({ext_tris} ext, {in_tris} int)')
    print(f'PASS {kit.code}: frozen V18-HYBRID verified (rim-only skin SOLIDIFY on voidsworn_V18_hull, '
          f'{len(glow_objs)} standalone glow objs / {glow_tris} tris, {ext_tris} ext + {in_tris} int = 207576 tris, '
          f'{len(in_meshes)} interior objs)', flush=True)
    return 0, 0, 0, 0, 0


def _check_frozen_daybreak(kit):
    """Validate the approved frozen V1b_r_23 Daybreak hybrid build sheet invariants."""
    objs = kit.coll.objects
    ext_meshes = [o for o in objs if o.type == 'MESH']
    in_meshes = [o for o in kit.cin.objects if o.type == 'MESH']
    assert len(ext_meshes) == 437, f'{kit.code}: expected 437 exterior meshes, got {len(ext_meshes)}'
    assert len(in_meshes) == 57, f'{kit.code}: expected 57 interior meshes, got {len(in_meshes)}'
    want_ratio = voidsworn_S8.SHELL / voidsworn_S8.LENGTH
    assert all(o.get('interior_kit') == 3 and abs(o.get('wreck_skin_ratio', 0.0) - want_ratio) < 1e-6 for o in in_meshes), (
        f'{kit.code}: interior_kit or wreck_skin_ratio mismatch')

    # Stage 4 closed pressure-hull rim-only skin modifier on voidsworn_S8_hull only.
    assert 'voidsworn_S8_hull' in objs, f'{kit.code}: missing voidsworn_S8_hull'
    hull_ob = objs['voidsworn_S8_hull']
    assert hull_ob.get('role') == 'hull' and len(hull_ob.data.polygons) == 434, (
        f'{kit.code}: voidsworn_S8_hull expected 434 hull tris, got {len(hull_ob.data.polygons)}')
    solidify_mods = [(o.name, m) for o in ext_meshes + in_meshes for m in o.modifiers if m.type == 'SOLIDIFY']
    assert len(solidify_mods) == 1 and solidify_mods[0][0] == 'voidsworn_S8_hull', (
        f'{kit.code}: unexpected SOLIDIFY modifiers: {[n for n, _ in solidify_mods]}')
    skin = solidify_mods[0][1]
    assert skin.name == 'skin' and abs(skin.thickness - voidsworn_S8.SHELL) < 1e-6, (
        f'{kit.code}: skin modifier mismatch ({skin.name}, {skin.thickness})')
    assert skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, f'{kit.code}: skin modifier offset/rim mismatch'

    # Approved V1b_r_23 Daybreak sculpt parts and exact material zones.
    for need, zone in (
        ('voidsworn_S8_hull', 'siron'),
        ('S8_nova_plates_sun_gold', 'sun_gold'),
        ('nova_linear_accelerator', 'siron'),
        ('nova_breech_plug', 'glow'),
        ('nave_bridge_slit', 'ember'),
        ('drive0_throat', 'glow'),
        ('drive1_throat', 'glow'),
        ('sun_crest_rays', 'sun_bronze'),
        ('sun_crest_domed_disc', 'sun_bronze'),
        ('sun_flank_P0_amber_panes', 'sun_window'),
        ('sun_flank_S0_amber_panes', 'sun_window'),
        ('fin0_heat_marker', 'sun_tip'),
        ('fin6_heat_marker', 'sun_tip'),
    ):
        assert need in objs and len(objs[need].data.polygons) > 0, f'{kit.code}: missing frozen hybrid part {need}'
        assert uses(objs[need], zone), f'{kit.code}: {need} expected {zone}, got {_mat_name(objs[need])}'

    # Single-material standalone glow objects (zero glow faces falling back to hull or parts).
    glow_objs = []
    for o in ext_meshes:
        mats = [m for m in o.data.materials if m is not None]
        assert len(mats) == 1, f'{kit.code}: {o.name} must be single-material, got {[m.name for m in mats]}'
        if mats[0].name in stack.GLOW:
            glow_objs.append(o)
    glow_tris = sum(len(o.data.polygons) for o in glow_objs)
    assert len(glow_objs) == 30 and glow_tris == 6392, (
        f'{kit.code}: expected 30 standalone glow objects / 6392 tris, got {len(glow_objs)} / {glow_tris}')
    glow_by_zone = {}
    for o in glow_objs:
        z = _mat_name(o)
        glow_by_zone[z] = glow_by_zone.get(z, 0) + 1
    assert glow_by_zone == {'ember': 12, 'glow': 7, 'sun_tip': 7, 'sun_window': 4}, (
        f'{kit.code}: unexpected glow zone breakdown: {glow_by_zone}')

    # Turret pivots and turning children, plus fixed broadside casemates.
    for fid in ('F1', 'F2', 'T1', 'T2'):
        pv = objs.get(fid + '_turret')
        assert pv is not None and pv.type == 'EMPTY' and pv.get('turret') == 1, f'{kit.code}: missing pivot {fid}_turret'
    turning = [o for o in ext_meshes if o.get('role') == 'turn']
    assert len(turning) == 84 and all(o.parent is objs[o.get('grp') + '_turret'] and o.get('turret') == 1 for o in turning), (
        f'{kit.code}: turret turning parent mismatch ({len(turning)})')
    fixed_guns = [o for o in ext_meshes if o.get('gun_fixed') == 1 and o.get('turret') == 0]
    assert len(fixed_guns) == 80, f'{kit.code}: expected 80 fixed broadside gun parts, got {len(fixed_guns)}'

    ext_tris = sum(len(p.vertices) - 2 for o in ext_meshes for p in o.data.polygons)
    in_tris = sum(len(p.vertices) - 2 for o in in_meshes for p in o.data.polygons)
    assert ext_tris == 416086 and in_tris == 40856 and ext_tris + in_tris == 456942, (
        f'{kit.code}: triangle count mismatch ({ext_tris} ext, {in_tris} int)')
    print(f'PASS {kit.code}: frozen V1b_r_23 Daybreak verified (rim-only skin SOLIDIFY on voidsworn_S8_hull, '
          f'{len(glow_objs)} standalone glow objs / {glow_tris} tris, {ext_tris} ext + {in_tris} int = 456942 tris, '
          f'{len(in_meshes)} interior objs)', flush=True)


def check(design):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    kit = variants.build(design)
    if design is voidsworn_S10:
        return _check_frozen_vigil(kit)
    if design is voidsworn_V18:
        return _check_frozen_hearth(kit)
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

    crest_x, crest_r = _check_crest_seat(kit)
    if design is voidsworn_S8:  # Daybreak keeps its full earlier size, now on the centreline.
        assert crest_r >= .029 * kit.length, f'{kit.code}: crest shrank to {crest_r:.3f}'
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
    assert len(flight) == 0
    assert len(lintels) == 0
    assert len(jambs) == 0

    n_strakes, n_details, portbezels, fin_lights, n_recessed, n_sock_vp, n_sock_isl = _check_zero_strake_overlaps(kit)
    if design is not voidsworn_SB4:
        assert len(fin_lights) > 0 and len(fin_lights) == len(tips), (
            f'{kit.code}: sun_tip fin lights checked ({len(fin_lights)}) != lit caps ({len(tips)})')
    if design is voidsworn_S8:
        _check_frozen_daybreak(kit)
    print(f'PASS {kit.code}: forged crest (10 parts, centred at x {crest_x:.2f}, radius {crest_r:.3f}), {len(rows["P"])} window pairs, '
          f'{n_recessed} recessed armored viewports/lamps, {n_sock_isl} flush strake sockets ({n_sock_vp} vps), '
          f'0 strake/detail overlaps ({n_strakes} strakes x {n_details} details; '
          f'{len(portbezels)} portbezels, {len(flight)} bay lamps, {len(fin_lights)} sun_tip fin lights), '
          f'{len(tips)} lit caps, {len(lintels) + len(jambs)} lintel/jamb trim', flush=True)
    return len(portbezels), len(flight), len(fin_lights), n_recessed, n_sock_isl


assert stack.ZONES['sun_bronze']['rough'] > stack.ZONES['sun_gold']['rough']
assert all(stack.ZONES[z]['metal'] > .8 for z in ('sun_bronze', 'sun_gold'))
assert 'sun_window' in stack.GLOW and 'sun_window' in stack.GLOW_HULL
assert 'sun_window' in stack.ENGINE_GLOW['extra_zones']
assert stack.ENGINE_GLOW['hull_rough'] <= 0.20
assert len(stack.SUN_WINDOW_RAMP) >= 5
for pos, col in stack.SUN_WINDOW_RAMP:
    assert 0.0 <= pos <= 1.0
    assert stack.THRESHOLD > stack.SUN_WINDOW_PEAK + 1e-6
    assert 0.0 <= col[2] < col[1] < col[0] <= 0.70, f'SUN_WINDOW_RAMP stop violates emissive laws: {pos} {col}'
audit_flat = stack.emissive_audit('.', '_no_map')
assert audit_flat['pass'], f'stack.emissive_audit failed on flat lights: {audit_flat}'
for zone in ('sun_window', 'sun_tip'):
    col = stack.GLOW_FLAT[zone][1]()
    assert stack.THRESHOLD > col[0] > col[1] > col[2]
for code in ('V16_37', 'vs_penitent_g', 'vs_penitent_l', 'V17_37', 'V18_51', 'V1b_r_23'):
    ship_stack = stack.for_ship(code)
    assert ship_stack is not None
    assert 'sun_bronze' in ship_stack.ZONES and 'sun_gold' in ship_stack.ZONES
    assert 'sun_window' in ship_stack.GLOW_HULL and 'sun_tip' in ship_stack.GLOW
    assert 'sun_window' in ship_stack.ENGINE_GLOW['extra_zones']
check_crest_rules()
total_portbezels = 0
total_bay_lamps = 0
total_fin_lights = 0
total_recessed = 0
total_sockets = 0
for design in (voidsworn_S8, voidsworn_S9, voidsworn_S9O, voidsworn_S10, voidsworn_S11,
               voidsworn_SF3, voidsworn_SB4, voidsworn_V17, voidsworn_V18):
    n_pb, n_fl, n_ft, n_rec, n_sk = check(design)
    total_portbezels += n_pb
    total_bay_lamps += n_fl
    total_fin_lights += n_ft
    total_recessed += n_rec
    total_sockets += n_sk
assert total_portbezels == 0, f'expected 0 legacy procedural Vigil portbezels across fleet (V16-HYBRID consolidated), got {total_portbezels}'
assert total_bay_lamps == 0, f'expected 0 legacy procedural Hearth sun_flight_ bay lamps across fleet (V18-HYBRID consolidated), got {total_bay_lamps}'
assert total_fin_lights > 0, f'expected non-zero sun_tip fin lights checked across fleet, got {total_fin_lights}'
assert total_sockets >= 12, f'expected >= 12 flush strake-to-viewport sockets across fleet, got {total_sockets}'
print(f'PASS warm_shell_selftest: all 9 Sunward hulls, centred forged crest, recessed armored viewports ({total_recessed}), '
      f'integrated flush strake sockets ({total_sockets}), and zero-strake-overlap checks verified '
      f'(totals checked: {total_portbezels} portbezels, {total_bay_lamps} sun_flight_ bay lamps, '
      f'{total_fin_lights} sun_tip fin lights)', flush=True)
