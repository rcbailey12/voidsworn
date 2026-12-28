"""R548 (issue 2910): fit the Sunward warm identity crest, flank windows, and signature ship trim to the finished hull."""

from math import copysign, cos, sin, tau
import os
import re
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree


def _load_voidsworn_stack():
    """Load the sibling Sunward paint stack module regardless of caller sys.path."""
    mod = sys.modules.get('voidsworn_stack_ref') or sys.modules.get('stack')
    if mod is not None and getattr(mod, 'FACTION', None) == 'voidsworn':
        return mod
    from importlib.util import module_from_spec, spec_from_file_location
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'stack.py')
    spec = spec_from_file_location('voidsworn_stack_ref', path)
    mod = module_from_spec(spec)
    sys.modules['voidsworn_stack_ref'] = mod
    spec.loader.exec_module(mod)
    return mod


_STRAKE_NAME_RE = re.compile(r'(?:_band\d+_|_collar_(?:bow|stern)_\d|_rail_\d|_trunkband_)')
_SWEEP_TOL = 0.0012


def _surface(objects):
    vertices, faces = [], []
    for obj in objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        offset = len(vertices)
        mw = obj.matrix_world
        vertices.extend(mw @ v.co for v in obj.data.vertices)
        faces.extend(tuple(offset + i for i in p.vertices) for p in obj.data.polygons)
    return BVHTree.FromPolygons(vertices, faces) if faces else None


def _bvh_and_aabb(obj):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    if not verts or not faces:
        return None
    lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    return lo, hi, BVHTree.FromPolygons(verts, faces)


def _aabb_overlap(lo_a, hi_a, lo_b, hi_b, pad=0.0):
    return not (lo_a.x > hi_b.x + pad or lo_b.x > hi_a.x + pad
                or lo_a.y > hi_b.y + pad or lo_b.y > hi_a.y + pad
                or lo_a.z > hi_b.z + pad or lo_b.z > hi_a.z + pad)


def _mat_name(obj):
    if obj.type != 'MESH' or not obj.data.materials or obj.data.materials[0] is None:
        return ''
    return obj.data.materials[0].name


def is_port_bezel(obj):
    """True for separately emitted weapon/port bezel meshes (for example Vigil S10_portbezel_*)."""
    if obj.type != 'MESH' or not len(obj.data.polygons):
        return False
    name = obj.name.lower()
    if name.startswith('sun_crest_'):
        return False
    return 'portbezel' in name or 'bezel' in name


def is_fin_light(obj):
    """True for warm amber radiator fin/crown light meshes (sun_tip)."""
    return obj.type == 'MESH' and bool(len(obj.data.polygons)) and _mat_name(obj) == 'sun_tip'


def is_strake_object(obj):
    """True for hull bronze/gold strake bands, rails, collars, and their dark transverse saddles."""
    if obj.type != 'MESH' or obj.get('role') != 'hull' or not len(obj.data.polygons):
        return False
    name = obj.name
    if name.startswith(('sun_crest_', 'sun_lintel_', 'sun_jamb_', 'sun_flank_', 'sun_flight_')):
        return False
    if 'board_collar' in name or '_seat' in name or '_spirecollar_' in name or is_port_bezel(obj):
        return False
    if '_rivets' in name:
        return False
    mat = _mat_name(obj)
    if mat in ('sun_gold', 'sun_bronze', 'sbronze'):
        return True
    if _STRAKE_NAME_RE.search(name):
        return True
    return False


def _loft(rings):
    """Closed relief with matching stations, ordered from bottom to crown."""
    n = len(rings[0])
    vertices = [v for ring in rings for v in ring]
    faces = [tuple(reversed(range(n)))]
    for i in range(0, len(vertices) - n, n):
        for j in range(n):
            k = (j + 1) % n
            faces.append((i + j, i + k, i + n + k, i + n + j))
    faces.append(tuple(range(len(vertices) - n, len(vertices))))
    return vertices, faces


def _torus_loft(profile_rings):
    """Closed annular ring where profile_rings[i] is a P-point cross-section around a full loop."""
    n = len(profile_rings)
    p = len(profile_rings[0])
    vertices = [v for ring in profile_rings for v in ring]
    faces = []
    for i in range(n):
        inext = (i + 1) % n
        a, b = i * p, inext * p
        for q in range(p):
            qn = (q + 1) % p
            faces.append((a + q, b + q, b + qn, a + qn))
    return vertices, faces


def _join_meshes(meshes):
    verts, faces = [], []
    for mv, mf in meshes:
        if not mf:
            continue
        off = len(verts)
        verts.extend(mv)
        faces.extend(tuple(off + i for i in f) for f in mf)
    return verts, faces


def _hex_bolt(center, normal, radius, height, sink):
    """Closed 6-sided forged domed bolt head seated deeply into its host collar."""
    c = Vector(center)
    n = Vector(normal).normalized()
    u = n.orthogonal().normalized()
    w = n.cross(u).normalized()
    r_base = [tuple(c + (u * cos(i * tau / 6) + w * sin(i * tau / 6)) * radius - n * sink) for i in range(6)]
    r_mid = [tuple(c + (u * cos(i * tau / 6) + w * sin(i * tau / 6)) * radius + n * (height * 0.58)) for i in range(6)]
    r_top = [tuple(c + (u * cos(i * tau / 6) + w * sin(i * tau / 6)) * (radius * 0.62) + n * height) for i in range(6)]
    return _loft([r_base, r_mid, r_top])


def _make_hull_obj(kit, name, verts, faces, mat, *, smooth=False):
    """Create a hull mesh object with outward-oriented normals guaranteed for closed solids."""
    ob = kit._obj(name, verts, faces, mat, grp='hull', smooth=smooth)
    me = ob.data
    if len(me.polygons):
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = smooth
        me.update()
    return ob


def _apply_preview_pbr():
    """Set schematic metallic/roughness values matching stack.py _Z so CPU viewport/material previews distinguish metals."""
    specs = {
        'sun_bronze': (0.88, 0.41),
        'sun_gold': (0.92, 0.26),
        'sbronze': (0.86, 0.34),
        'sworn': (0.90, 0.24),
        'siron': (0.55, 0.34),
        'siron2': (0.14, 0.58),
    }
    for name, (metal, rough) in specs.items():
        mat = bpy.data.materials.get(name)
        if mat and mat.use_nodes:
            bsdf = mat.node_tree.nodes.get('Principled BSDF')
            if bsdf:
                bsdf.inputs['Metallic'].default_value = metal
                bsdf.inputs['Roughness'].default_value = rough
    win_mat = bpy.data.materials.get('sun_window')
    if win_mat is not None:
        _load_voidsworn_stack().configure_sun_window_material(win_mat)


def _author_sun_window_attributes(ob, fit, pane_bounds, v_lo, v_hi, tag, is_lamp):
    """Write exact pane-local ps_glow (R=v_local, G=pane_seed, B=u_local, A=is_lamp) and ps_kind=3.0 onto glass panes."""
    me = ob.data
    # Blender 4.5 rule (issue 642): create every missing attribute first before looking up by name and writing.
    if me.color_attributes.get('ps_glow') is None:
        me.color_attributes.new('ps_glow', 'FLOAT_COLOR', 'POINT')
    if me.attributes.get('ps_kind') is None:
        me.attributes.new('ps_kind', 'FLOAT', 'POINT')
    n = len(me.vertices)
    col = np.zeros((n, 4), np.float32)
    if n:
        sun_stack = _load_voidsworn_stack()
        p, u, v = fit['p'], fit['u'], fit['v']
        mw = ob.matrix_world
        v_span = max(v_hi - v_lo, 1e-6)
        panes = len(pane_bounds)
        seeds = [sun_stack.sun_window_pane_seed(tag, idx, panes, is_lamp=is_lamp) for idx in range(panes)]
        mids = [0.5 * (u0 + u1) for u0, u1 in pane_bounds]
        a_val = 1.0 if is_lamp else 0.0
        for vi, vert in enumerate(me.vertices):
            rel = (mw @ vert.co) - p
            du = rel.dot(u)
            dv = rel.dot(v)
            pidx = min(range(panes), key=lambda k: abs(du - mids[k]))
            u0, u1 = pane_bounds[pidx]
            u_local = max(0.0, min(1.0, (du - u0) / max(u1 - u0, 1e-6)))
            v_local = max(0.0, min(1.0, (dv - v_lo) / v_span))
            col[vi] = (v_local, seeds[pidx], u_local, a_val)
    me.color_attributes['ps_glow'].data.foreach_set('color', col.ravel())
    me.attributes['ps_kind'].data.foreach_set('value', np.full(n, 3.0, np.float32))
    ob['sun_window_uv'] = 1
    ob['sun_window_lamp'] = 1 if is_lamp else 0


def _crest(kit, solids, skin, height):
    """Detailed forged bronze industrial-cathedral Sunburst medallion seated flush on the dorsal deck."""
    # Hammer keeps the larger battle standard from SW-B. Hearth keeps a slightly
    # smaller dorsal badge so the bronze-lintelled, amber-lit flight gallery reads first.
    size = {'voidsworn_V17': .067, 'voidsworn_V18': .044}.get(kit.code, .043)
    length = kit.length
    seams = [r['x'] for r in kit.inside if r['kind'] == 'break' and r.get('orient', 'trans') == 'trans']
    down = Vector((0, 0, -1))

    def hit(surface, x, y):
        return surface.ray_cast(Vector((x, y, height)), down)[0]

    def blocked(centre, r):
        for i, (p, d) in enumerate(kit.keepouts):
            if (centre - p).length >= d + r:
                continue
            # A stern engine's round keep-out swells up through the deck over it, so the engine's own reach round its axis
            # decides (kit.plate_clear reads the same record for the forged cladding).
            if i not in kit.keepout_normal or (centre - kit.keepout_fit[i][0]).yz.length < kit.keepout_hole[i][1] + r:
                return True
        return False

    def plan():
        # Every Sunward hull is bilateral, so the crest sits on the centreline (PT10 note_029): a smaller crest there beats
        # a larger one off to the side, and a hull with no clean centreline seat stops the build. The last, smallest scale
        # looks in finer steps: S11's one clear stretch is the short stern deck behind its spire block.
        stations = (.50, .45, .40, .56, .34, .61, .26, .68, .22, .30, .72, .18, .78, *(i / 100 for i in range(9, 97)))
        for scale in (1., .84, .68, .53, .42, .34):
            r = length * size * scale
            for fraction in stations if scale > .34 else (i / 500 for i in range(45, 481)):
                x = length * (.5 - fraction)
                if any(abs(s - x) < r * 1.06 for s in seams):
                    continue
                centre, normal, _, _ = solids.ray_cast(Vector((x, 0., height)), down)
                if centre is None or normal.z < .88 or blocked(centre, r):
                    continue

                def plane(u, v):
                    return centre.z - ((u - x) * normal.x + v * normal.y) / normal.z

                def level(u, v):
                    p, n = solids.ray_cast(Vector((u, v, height)), down)[:2]
                    return p is not None and n.z >= .80 and n.dot(normal) >= .97 and abs(p.z - plane(u, v)) <= .18 * r

                # The rays end at r, so the outer ring is the medallion's true edge. Every sample lies on the crest's own deck
                # facet (within 14 degrees), or on the chamfer of a raised centre panel with level deck again just outboard.
                # A side slope never levels out again, however shallow it is.
                footprint = [(x + r * f * cos(t), r * f * sin(t))
                             for f in (.52, 1.) for t in (i * tau / 32 for i in range(32))]
                seats = [hit(solids, u, v) for u, v in footprint]
                if any(p is None or abs(p.z - plane(p.x, p.y)) > .18 * r for p in seats):
                    continue
                if not all(level(u, v) or level(u, v + copysign(.15 * r, v)) for u, v in footprint):
                    continue
                actual = [hit(skin, u, v) for u, v in [(x, 0.), *footprint]]
                if any(p is None for p in actual):
                    continue
                top = max(p.z - plane(p.x, p.y) for p in actual)
                if top - min(p.z - plane(p.x, p.y) for p in seats) < max(.42 * r, .012 * length):
                    return centre, normal.normalized(), r, top, plane
        raise ValueError(f'{kit.code}: no clear centreline seat for the Sunward crest')

    centre, n_deck, r, top, plane = plan()

    def sink_z(x, y, depth=0.045):
        p_sol = hit(solids, x, y)
        return (p_sol.z if p_sol is not None else plane(x, y)) - depth * r

    def deck_pt(dx, dy, z_rel, sink=False, sink_depth=0.045):
        x, y = centre.x + dx, centre.y + dy
        pz = sink_z(x, y, sink_depth) if sink else (plane(x, y) + top + z_rel * r)
        return (x, y, pz)

    def circle_ring(count, radius, z_rel, *, sink=False, phase=0.0, alt_r=None, alt_z=None):
        pts = []
        for i in range(count):
            t = i * tau / count + phase
            rr = radius if alt_r is None or i % 2 == 0 else alt_r
            zz = z_rel if alt_z is None or i % 2 == 0 else alt_z
            pts.append(deck_pt(rr * cos(t), rr * sin(t), zz, sink=sink))
        return pts

    # 1. Stepped dark-iron forged foundation plinth anchoring the medallion to the deck.
    plinth = _loft([
        circle_ring(24, 0.625 * r, 0.0, sink=True),
        circle_ring(24, 0.625 * r, 0.024),
        circle_ring(24, 0.595 * r, 0.046),
        circle_ring(24, 0.440 * r, 0.046),
    ])
    kit._obj('sun_crest_plinth', *plinth, 'siron2', grp='hull')

    # 2. Stepped outer forged bronze mounting ring/collar + 8 forged valley lugs + 8 ray root clasps.
    collar_profile = (
        (0.585, -0.025, True),
        (0.585, 0.042, False),
        (0.568, 0.062, False),
        (0.515, 0.062, False),
        (0.505, 0.088, False),
        (0.455, 0.092, False),
        (0.435, 0.072, False),
        (0.435, 0.018, False),
    )
    collar_rings = []
    for i in range(32):
        t = i * tau / 32
        ct, st = cos(t), sin(t)
        collar_rings.append([
            deck_pt(rad * r * ct, rad * r * st, z_rel, sink=is_sink, sink_depth=0.035)
            for rad, z_rel, is_sink in collar_profile
        ])
    collar_parts = [_torus_loft(collar_rings)]

    # 8 forged valley lug spurs between the primary rays, anchoring the collar to the armor deck.
    for i in range(8):
        t = (i + 0.5) * tau / 8
        ux, uy = cos(t), sin(t)
        vx, vy = -uy, ux
        lug_stations = []
        for rad, hw, z_edge, z_mid in (
            (0.48, 0.078, 0.056, 0.068),
            (0.57, 0.072, 0.056, 0.066),
            (0.635, 0.044, 0.040, 0.054),
            (0.680, 0.014, 0.018, 0.028),
        ):
            cr = rad * r
            w = hw * r
            lug_stations.append([
                deck_pt(cr * ux - w * vx, cr * uy - w * vy, 0.0, sink=True, sink_depth=0.035),
                deck_pt(cr * ux - w * 0.85 * vx, cr * uy - w * 0.85 * vy, z_edge),
                deck_pt(cr * ux, cr * uy, z_mid),
                deck_pt(cr * ux + w * 0.85 * vx, cr * uy + w * 0.85 * vy, z_edge),
                deck_pt(cr * ux + w * vx, cr * uy + w * vy, 0.0, sink=True, sink_depth=0.035),
            ])
        collar_parts.append(_loft(lug_stations))

    # 8 forged cross-clasp straps locking each primary ray root onto the outer collar.
    for i in range(8):
        t = i * tau / 8
        ux, uy = cos(t), sin(t)
        vx, vy = -uy, ux
        strap_stations = []
        for rad, hw, z_side, z_top in (
            (0.495, 0.148, 0.064, 0.098),
            (0.545, 0.140, 0.064, 0.096),
        ):
            cr = rad * r
            w = hw * r
            strap_stations.append([
                deck_pt(cr * ux - w * vx, cr * uy - w * vy, 0.010),
                deck_pt(cr * ux - w * 0.90 * vx, cr * uy - w * 0.90 * vy, z_side),
                deck_pt(cr * ux - w * 0.30 * vx, cr * uy - w * 0.30 * vy, z_top),
                deck_pt(cr * ux + w * 0.30 * vx, cr * uy + w * 0.30 * vy, z_top),
                deck_pt(cr * ux + w * 0.90 * vx, cr * uy + w * 0.90 * vy, z_side),
                deck_pt(cr * ux + w * vx, cr * uy + w * vy, 0.010),
            ])
        collar_parts.append(_loft(strap_stations))

    kit._obj('sun_crest_collar', *_join_meshes(collar_parts), 'sun_bronze', grp='hull')

    # 3. Recessed forged perimeter bolts/rivets around the mounting collar and valley lugs.
    rivet_parts = []
    for i in range(8):
        for offset_a, rad, b_rad, b_h, z_seat in (
            (-0.24, 0.542, 0.019, 0.022, 0.062),
            (0.24, 0.542, 0.019, 0.022, 0.062),
            (0.50, 0.578, 0.022, 0.025, 0.058),
        ):
            t = (i + offset_a) * tau / 8
            bp = deck_pt(rad * r * cos(t), rad * r * sin(t), z_seat)
            rivet_parts.append(_hex_bolt(bp, n_deck, b_rad * r, b_h * r, 0.022 * r))
    kit._obj('sun_crest_rivets', *_join_meshes(rivet_parts), 'sworn', grp='hull')

    # 4. Eight sculpted 3D forged bronze sun rays: beveled outer rims, recessed flanking flute channels,
    # and a sharp central ridge spine (real 3D relief catching highlights and soot, never flat triangles).
    ray_parts = []
    spine_parts = []
    # (radial_frac, half_width, z_rim, z_flute, z_shoulder, z_spine)
    ray_spec = (
        (0.41, 0.152, 0.062, 0.028, 0.088, 0.118),
        (0.54, 0.138, 0.060, 0.026, 0.084, 0.112),
        (0.68, 0.106, 0.054, 0.024, 0.074, 0.098),
        (0.81, 0.070, 0.044, 0.022, 0.060, 0.080),
        (0.92, 0.036, 0.032, 0.020, 0.042, 0.056),
        (1.00, 0.008, 0.014, 0.014, 0.018, 0.022),
    )
    for i in range(8):
        t = i * tau / 8
        ux, uy = cos(t), sin(t)
        vx, vy = -uy, ux
        stations = []
        for rad, hw, z_rim, z_flute, z_sh, z_sp in ray_spec:
            cr = rad * r
            w = hw * r
            stations.append([
                deck_pt(cr * ux - w * vx, cr * uy - w * vy, 0.0, sink=True, sink_depth=0.040),
                deck_pt(cr * ux - w * 0.90 * vx, cr * uy - w * 0.90 * vy, z_rim),
                deck_pt(cr * ux - w * 0.62 * vx, cr * uy - w * 0.62 * vy, z_flute),
                deck_pt(cr * ux - w * 0.30 * vx, cr * uy - w * 0.30 * vy, z_flute),
                deck_pt(cr * ux - w * 0.20 * vx, cr * uy - w * 0.20 * vy, z_sh),
                deck_pt(cr * ux, cr * uy, z_sp),
                deck_pt(cr * ux + w * 0.20 * vx, cr * uy + w * 0.20 * vy, z_sh),
                deck_pt(cr * ux + w * 0.30 * vx, cr * uy + w * 0.30 * vy, z_flute),
                deck_pt(cr * ux + w * 0.62 * vx, cr * uy + w * 0.62 * vy, z_flute),
                deck_pt(cr * ux + w * 0.90 * vx, cr * uy + w * 0.90 * vy, z_rim),
                deck_pt(cr * ux + w * vx, cr * uy + w * vy, 0.0, sink=True, sink_depth=0.040),
            ])
        ray_parts.append(_loft(stations))

        # Burnished sun_gold beveled central spine ridge inlay running down each ray.
        spine_stations = []
        for rad, hw, z_base, z_crest in (
            (0.45, 0.028, 0.072, 0.130),
            (0.62, 0.022, 0.064, 0.114),
            (0.78, 0.015, 0.052, 0.092),
            (0.88, 0.008, 0.036, 0.064),
        ):
            cr = rad * r
            w = hw * r
            spine_stations.append([
                deck_pt(cr * ux - w * vx, cr * uy - w * vy, z_base),
                deck_pt(cr * ux - w * 0.65 * vx, cr * uy - w * 0.65 * vy, z_crest - 0.010),
                deck_pt(cr * ux, cr * uy, z_crest),
                deck_pt(cr * ux + w * 0.65 * vx, cr * uy + w * 0.65 * vy, z_crest - 0.010),
                deck_pt(cr * ux + w * vx, cr * uy + w * vy, z_base),
            ])
        spine_parts.append(_loft(spine_stations))

    kit._obj('sun_crest_rays', *_join_meshes(ray_parts), 'sun_bronze', grp='hull')
    kit._obj('sun_crest_spines', *_join_meshes(spine_parts), 'sun_gold', grp='hull')

    # 5. Multi-ring concentric forged core:
    # outer beveled gold-bronze collar -> recessed dark shadowed moat -> 16 radial dentil ribs
    # -> faceted inner solar boss dome with concentric engraved groove -> radial ribs & cap finial.
    bezel_profile = (
        (0.468, 0.022),
        (0.468, 0.096),
        (0.442, 0.146),
        (0.404, 0.152),
        (0.380, 0.140),
        (0.366, 0.082),
        (0.366, 0.022),
    )
    bezel_rings = []
    for i in range(24):
        t = i * tau / 24
        ct, st = cos(t), sin(t)
        bezel_rings.append([deck_pt(rad * r * ct, rad * r * st, z_rel) for rad, z_rel in bezel_profile])
    kit._obj('sun_crest_bezel', *_torus_loft(bezel_rings), 'sun_gold', grp='hull')

    moat_profile = (
        (0.388, 0.020),
        (0.388, 0.082),
        (0.255, 0.082),
        (0.255, 0.020),
    )
    moat_rings = []
    for i in range(24):
        t = i * tau / 24
        ct, st = cos(t), sin(t)
        moat_rings.append([deck_pt(rad * r * ct, rad * r * st, z_rel) for rad, z_rel in moat_profile])
    kit._obj('sun_crest_moat', *_torus_loft(moat_rings), 'siron2', grp='hull')

    dentil_parts = []
    for i in range(16):
        t = i * tau / 16
        ux, uy = cos(t), sin(t)
        vx, vy = -uy, ux
        hw = (0.015 if i % 2 == 0 else 0.011) * r
        z_top = 0.130 if i % 2 == 0 else 0.116
        d_stations = []
        for rad in (0.272, 0.378):
            cr = rad * r
            d_stations.append([
                deck_pt(cr * ux - hw * vx, cr * uy - hw * vy, 0.052),
                deck_pt(cr * ux - hw * 0.72 * vx, cr * uy - hw * 0.72 * vy, z_top),
                deck_pt(cr * ux + hw * 0.72 * vx, cr * uy + hw * 0.72 * vy, z_top),
                deck_pt(cr * ux + hw * vx, cr * uy + hw * vy, 0.052),
            ])
        dentil_parts.append(_loft(d_stations))
    kit._obj('sun_crest_dentils', *_join_meshes(dentil_parts), 'sun_gold', grp='hull')

    # Faceted inner solar boss dome (flat-shaded forged facets, engraved concentric channel, stepped crown).
    dome_rings = [
        circle_ring(16, 0.304 * r, 0.045),
        circle_ring(16, 0.304 * r, 0.134),
        circle_ring(16, 0.286 * r, 0.168),
        circle_ring(16, 0.264 * r, 0.172),
        circle_ring(16, 0.252 * r, 0.138),   # engraved concentric relief groove (outer wall)
        circle_ring(16, 0.228 * r, 0.138),   # engraved concentric relief groove (inner wall)
        circle_ring(16, 0.214 * r, 0.188),
        circle_ring(16, 0.172 * r, 0.228, alt_z=0.216),   # 8-fold hammered radial facets
        circle_ring(16, 0.120 * r, 0.250, alt_z=0.240),
        circle_ring(16, 0.078 * r, 0.256),
        circle_ring(16, 0.054 * r, 0.274),
        circle_ring(16, 0.018 * r, 0.280),
    ]
    kit._obj('sun_crest_domed_disc', *_loft(dome_rings), 'sun_bronze', grp='hull', smooth=False)

    # 8 radial forged relief ribs climbing the inner boss dome + octagonal central cap finial.
    finial_parts = []
    for i in range(8):
        t = i * tau / 8
        ux, uy = cos(t), sin(t)
        vx, vy = -uy, ux
        rib_stations = []
        for rad, hw, zb, zt in (
            (0.216, 0.013, 0.162, 0.204),
            (0.145, 0.011, 0.212, 0.250),
            (0.064, 0.009, 0.232, 0.270),
        ):
            cr = rad * r
            w = hw * r
            rib_stations.append([
                deck_pt(cr * ux - w * vx, cr * uy - w * vy, zb),
                deck_pt(cr * ux - w * 0.55 * vx, cr * uy - w * 0.55 * vy, zt - 0.006),
                deck_pt(cr * ux, cr * uy, zt),
                deck_pt(cr * ux + w * 0.55 * vx, cr * uy + w * 0.55 * vy, zt - 0.006),
                deck_pt(cr * ux + w * vx, cr * uy + w * vy, zb),
            ])
        finial_parts.append(_loft(rib_stations))
    finial_parts.append(_loft([
        circle_ring(8, 0.068 * r, 0.218, phase=tau / 16),
        circle_ring(8, 0.068 * r, 0.276, phase=tau / 16),
        circle_ring(8, 0.048 * r, 0.294, phase=tau / 16),
        circle_ring(8, 0.016 * r, 0.300, phase=tau / 16),
    ]))
    kit._obj('sun_crest_finial', *_join_meshes(finial_parts), 'sun_gold', grp='hull')

    kit.change('Detailed forged bronze sunburst medallion: stepped bolted collar, fluted central-ridge rays, shadowed dentil moat, and faceted engraved inner solar boss.',
               'Sunward identity from SW-B + R547 polish (R548, issue 2910).')
    return centre, r


def _prism(poly, frame, z0, z1, chamfer=0.0):
    """a closed prism over a convex polygon [(u, v)] in a deck frame (origin, u, v, n), from z0 to z1 along n; with a
    chamfer the top ring is pulled in toward the polygon's centre, so its edge catches a highlight"""
    o, eu, ev, en = frame
    cu = sum(p[0] for p in poly) / len(poly); cv = sum(p[1] for p in poly) / len(poly)

    def pt(u, v, z):
        return tuple(o + eu * u + ev * v + en * z)
    zc = z1 - chamfer
    rings = [[pt(u, v, z0) for u, v in poly], [pt(u, v, zc) for u, v in poly]]
    if chamfer > 0:
        rings.append([pt(u + (cu - u) * min(.45, chamfer / max(1e-6, ((u - cu) ** 2 + (v - cv) ** 2) ** .5)),
                         v + (cv - v) * min(.45, chamfer / max(1e-6, ((u - cu) ** 2 + (v - cv) ** 2) ** .5)), z1)
                      for u, v in poly])
    return _loft(rings)


def _sun_plaque(kit, solids, skin, height, crest_centre, crest_r, every):
    """Issue 3829 (Neon's Dec 13 look, the Board's pick): the half-sun insignia, once a flat frost-white decal painted across
    deck seams beside the crest, is now part of the model: a raised forged-bronze half sun (a half disc rising to the bow,
    seven rays, a horizon bar) on its own dark-iron plate, seated on one clear deck panel aft of the crest like the crest's
    own collar. Placed by the crest's rule (clear of break seams, keep-outs and the crest, on a flat patch of the deck);
    a hull with no clear patch keeps its crest alone and the sheet records it."""
    length = kit.length
    seams = [r_['x'] for r_ in kit.inside if r_['kind'] == 'break' and r_.get('orient', 'trans') == 'trans']
    down = Vector((0, 0, -1))
    hu0, hv0 = .0115 * length, .0165 * length       # the plate's half length (along the ship) and half width

    def hit(surface, x, y):
        return surface.ray_cast(Vector((x, y, height)), down)[0]

    why = {}
    if kit.__dict__.get('sun_plaque', True) is False:   # a sheet that has no clean panel for it says so (issue 3829: SF3)
        print('[warm_shell] half-sun plaque', kit.code, 'left off by the sheet: the crest alone', flush=True)
        kit.open_item('The half-sun insignia is the sculpted crest alone on this hull: no single clean deck panel takes the plaque')
        return None
    # every turning weapon's sweep: its parts' plan-view box, the circle round it (Neon's r3 look: V17's flak jacket and cheek
    # over the frame), so the plaque never sits where a barrel turns
    guns = {}
    for o in kit.coll.objects:
        if o.type == 'MESH' and o.get('part_kind') in ('gun', 'turret', 'flak', 'sear', 'spark') and o.get('grp'):
            for v in o.bound_box:
                w = o.matrix_world @ Vector(v)
                b = guns.setdefault(o['grp'], [w.x, w.x, w.y, w.y])
                b[:] = [min(b[0], w.x), max(b[1], w.x), min(b[2], w.y), max(b[3], w.y)]
    sweeps = [(((b[0] + b[1]) / 2, (b[2] + b[3]) / 2), .5 * ((b[1] - b[0]) ** 2 + (b[3] - b[2]) ** 2) ** .5) for b in guns.values()]

    def seat():
        for k in (1., .86, .74, .64, .56):
            hu, hv = hu0 * k, hv0 * k
            reach = (hu * hu + hv * hv) ** .5
            # nearest the crest first: aft of it, then forward, out to a third of the ship either way
            steps = [crest_r + reach * (1.4 + .35 * i) for i in range(60) if crest_r + reach * (1.4 + .35 * i) < .34 * length]
            xs = [x_ for d_ in steps for x_ in (crest_centre.x - d_, crest_centre.x + d_)
                  if -.46 * length < x_ < .44 * length]
            for x in xs:
                if any(abs(s_ - x) < hu * 1.6 for s_ in seams):
                    continue
                for y in [f_ * length for f_ in (0., .02, -.02, .035, -.035, .05, -.05, .065, -.065)]:
                    centre, normal, _, _ = solids.ray_cast(Vector((x, y, height)), down)
                    if centre is None or normal.z < .8:
                        why['tilt'] = why.get('tilt', 0) + 1
                        continue
                    if (centre - crest_centre).length < crest_r * 1.1 + reach * 1.2:
                        continue
                    # the keep-outs are padded for plates and decals (a rib's are 0.45); the plaque's own test below finds
                    # anything actually standing in its footprint, so half of each keep-out is enough here
                    if any(((centre.x - c_[0]) ** 2 + (centre.y - c_[1]) ** 2) ** .5 < r_ + reach * .6 for c_, r_ in sweeps):
                        why['sweep'] = why.get('sweep', 0) + 1
                        continue
                    if any((centre - p_).length < d_ * .5 + reach for p_, d_ in kit.keepouts):
                        why['keepout'] = why.get('keepout', 0) + 1
                        continue

                    def plane(u, v):
                        return centre.z - ((u - x) * normal.x + (v - y) * normal.y) / normal.z
                    corners = [(x + a * hu, y + b * hv) for a in (-1, -.33, .33, 1) for b in (-1, 0, 1)]
                    seats = [hit(solids, u, v) for u, v in corners]
                    if any(p_ is None or abs(p_.z - plane(p_.x, p_.y)) > min(.35 * hu, .06) for p_ in seats):
                        why['flat'] = why.get('flat', 0) + 1
                        continue
                    # one clean panel (Neon's r1 and r2 looks: rails, ribs, tile channels and strakes under or through
                    # it on S8, S11, V17, S10, SF3): every surface but rivets, sampled densely over the footprint and a
                    # margin, lies within one lame's rise and lip (0.042, the kit's LAME/SCALE_LAP heights; less on a small hull)
                    grid = [i / 6 for i in range(-6, 7)]
                    tops = [hit(every, x + a * hu * 1.15, y + b * hv * 1.15) for a in grid for b in grid]
                    if any(p_ is None for p_ in tops):
                        continue
                    rel = [p_.z - plane(p_.x, p_.y) for p_ in tops]
                    lift_ = max(rel)
                    if lift_ - min(rel) > min(.042, .15 * hu):
                        why['panel'] = why.get('panel', 0) + 1
                        continue
                    # open round it: nothing within twice its reach stands more than 0.8 of its half length above it, so no
                    # fin, housing or superstructure crowds or hides it from the camera (S10's louvres, S9's flange)
                    ring = [hit(every, x + reach * f * cos(t_), y + reach * f * sin(t_))
                            for f in (1.4, 2.0) for t_ in [tau * i / 16 for i in range(16)]]
                    if any(q_ is not None and q_.z - plane(q_.x, q_.y) > lift_ + .8 * hu for q_ in ring):
                        why['crowded'] = why.get('crowded', 0) + 1
                        continue
                    tops = [hit(skin, x + a * hu, y + b * hv) for a in (-1, 0, 1) for b in (-1, 0, 1)]
                    if any(p_ is None for p_ in tops):
                        continue
                    lift = max(lift_, max(p_.z - plane(p_.x, p_.y) for p_ in tops))
                    low = min(p_.z - plane(p_.x, p_.y) for p_ in seats)
                    return centre, normal.normalized(), hu, hv, lift, low
        return None

    found = seat()
    print('[warm_shell] half-sun plaque', kit.code, 'seated' if found else 'no clear panel', 'rejected:', why, 'at', tuple(round(v, 3) for v in found[0]) if found else None, flush=True)
    if found is None:
        kit.open_item('The half-sun insignia found no clear deck panel on this hull; the sculpted crest carries the identity alone')
        return None
    centre, n, hu, hv, lift, low = found
    eu = (Vector((1, 0, 0)) - n * n.x).normalized()
    ev = n.cross(eu).normalized()
    frame = (Vector((centre.x, centre.y, centre.z)), eu, ev, n)
    # the plate: dark iron, sunk into the deck plating and standing a little proud of its highest lame
    z_top = lift + .0018 * length
    plate = [(-hu, -hv), (hu, -hv), (hu, hv), (-hu, hv)]
    plate_c = [(u * .98, v * .98) for u, v in plate]
    parts_iron = [_prism(plate_c, frame, low - .004 * length, z_top, chamfer=.0012 * length)]
    # its frame: four bronze edge bars with seated bolts at the corners; the end bars butt between the side bars, so no two
    # bars overlap at a corner (Neon's r1 look: coplanar overlaps rendered as black corner caps)
    t, rim = .0016 * length, .0016 * length
    parts_bronze = []
    for (u0, v0, u1, v1) in ((-hu, -hv, hu, -hv + rim), (-hu, hv - rim, hu, hv), (-hu, -hv + rim, -hu + rim, hv - rim),
                             (hu - rim, -hv + rim, hu, hv - rim)):
        parts_bronze.append(_prism([(u0, v0), (u1, v0), (u1, v1), (u0, v1)], frame, z_top - .001 * length, z_top + t * .8,
                                   chamfer=t * .3))
    bolts = [_hex_bolt(tuple(frame[0] + eu * (a * (hu - rim / 2)) + ev * (b * (hv - rim / 2)) + n * (z_top + t * .8)), n,
                       rim * .42, t * .7, t * .3) for a in (-1, 1) for b in (-1, 1)]
    # the emblem: a half disc whose dome points to the bow, seven rays, and the horizon bar aft of it
    R = .43 * hv                         # the sun fills the plate's width; the horizon runs across the beam
    uh = -.55 * hu                       # the horizon line, aft of the plate's middle
    z0e, z1e = z_top - .0006 * length, z_top + .0022 * length
    disc = [(uh, -R)] + [(uh + R * sin(tau / 2 * i / 12), -R * cos(tau / 2 * i / 12)) for i in range(1, 12)] + [(uh, R)]
    parts_bronze.append(_prism(disc, frame, z0e, z1e, chamfer=.0008 * length))
    for i in range(7):
        a = tau / 2 * (i + .5) / 7
        da, r0, r1 = .12, R * 1.2, R * (1.95 if i % 2 == 0 else 1.7)
        ray = [(uh + r0 * sin(a - da), -r0 * cos(a - da)), (uh + r1 * sin(a), -r1 * cos(a)), (uh + r0 * sin(a + da), -r0 * cos(a + da))]
        parts_bronze.append(_prism(ray, frame, z0e, z1e * .985 + z0e * .015, chamfer=0.0))
    bar_w = .11 * R
    parts_bronze.append(_prism([(uh - bar_w * 2.2, -hv * .78), (uh - bar_w * .4, -hv * .78), (uh - bar_w * .4, hv * .78), (uh - bar_w * 2.2, hv * .78)],
                               frame, z0e, z1e, chamfer=.0006 * length))
    kit._obj('sun_crest_plaque_plate', *_join_meshes(parts_iron), 'siron2', grp='hull')
    kit._obj('sun_crest_plaque_emblem', *_join_meshes(parts_bronze), 'sun_bronze', grp='hull')
    kit._obj('sun_crest_plaque_bolts', *_join_meshes(bolts), 'sun_gold', grp='hull')
    kit.keepouts.append((Vector(frame[0]), (hu * hu + hv * hv) ** .5))
    kit.change('The half-sun insignia is raised forged bronze on its own riveted dark-iron deck plate aft of the crest, part of the hull',
               'issue 3829: Neon\'s Dec 13 look found a flat white decal painted across deck seams beside the sculpted crest (R523, R558); the Board kept the insignia as modelled brass')
    return centre


def _anchor_points(kit):
    pts = []
    for entry in getattr(kit, 'points', ()):
        if isinstance(entry, dict) and 'pos' in entry:
            pts.append(Vector(entry['pos']))
    return pts


def _fitting_bvhs(kit):
    out = []
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        pk = obj.get('part_kind', '')
        mat = _mat_name(obj)
        if (pk in ('slit', 'lamp', 'hatch', 'hatchbox', 'vent', 'gun', 'thruster')
                or mat in ('glow', 'frost', 'sun_tip')
                or is_port_bezel(obj)):
            entry = _bvh_and_aabb(obj)
            if entry is not None:
                out.append(entry)
    return out


def _fit_row(kit, solids, iron_skin, x, z, side, width, height, anchors=(), fitting_bvhs=(), *, is_lamp=False):
    scan = Vector((0, -side, 0))
    span = kit.length

    def hit(surface, x_, z_):
        return surface.ray_cast(Vector((x_, side * span, z_)), scan)

    p, n, _, _ = hit(iron_skin, x, z)
    if p is None or n.y * side < .57 or n.z < -.20:
        return None
    u = Vector((1, 0, 0))
    u = (u - n * n.dot(u)).normalized()
    v = n.cross(u) * -side  # up the facet on both flanks
    rim_u = height * (0.44 if not is_lamp else 0.42)
    rim_v = height * (0.38 if not is_lamp else 0.36)
    depth = height * (0.86 if not is_lamp else 0.80)
    a, b = width / 2, height / 2
    if any((p - o).length < r + a + rim_u * 0.5 for o, r in kit.keepouts):
        return None
    if any((p - q).length < a + height * 2.5 for q in anchors):
        return None

    # Verify the full armored viewport footprint is clear of existing fittings (hatches, vents, slits, lamps, guns, thrusters).
    fit_pad = max(0.028, kit.length * 0.0020)
    sample_pts = [p + u * (fx * (a + rim_u * 1.15)) + v * (fz * (b + rim_v * 1.15))
                  for fx in (-1.0, -0.66, -0.33, 0.0, 0.33, 0.66, 1.0)
                  for fz in (-1.0, -0.5, 0.0, 0.5, 1.0)]
    for pt in sample_pts:
        for lo, hi, bvh in fitting_bvhs:
            if (lo.x - fit_pad <= pt.x <= hi.x + fit_pad
                    and lo.y - fit_pad <= pt.y <= hi.y + fit_pad
                    and lo.z - fit_pad <= pt.z <= hi.z + fit_pad):
                near = bvh.find_nearest(pt)
                if near[0] is not None and near[3] < fit_pad:
                    return None

    # Sample iron armor along -n across the whole housing footprint so recessed panes never get pierced by a plate lip.
    ray_reach = max(depth * 22.0, 0.60)
    iron_hits = [iron_skin.ray_cast(q + n * ray_reach, -n)[0] for q in sample_pts]
    if any(q is None for q in iron_hits):
        return None
    offsets = [(q - p).dot(n) for q in iron_hits]
    out_min, out_max = min(offsets), max(offsets)
    if out_max - out_min > max(depth * 1.15, 0.025):
        return None

    sink_depth = max(depth * 0.85, min(0.024, kit.length * 0.0018))
    flip_ring = (u.cross(v)).dot(n) < 0.0

    def rect_ring(u0, u1, v0, v1, out, seat=False):
        pts = [p + u * du + v * dv + n * out
               for du, dv in ((u0, v0), (u1, v0), (u1, v1), (u0, v1))]
        if seat:
            hits = [hit(solids, q.x, q.z)[0] for q in pts]
            if any(q is None for q in hits):
                hits = [hit(iron_skin, q.x, q.z)[0] for q in pts]
            if any(q is None for q in hits) or any(abs((q - p).dot(n)) > max(depth * 1.6, 0.08) for q in hits):
                return None
            # Sink deeply into the solid hull so contact_check records a rock-solid join.
            pts = [q - n * sink_depth for q in hits]
        return pts[::-1] if flip_ring else pts

    base = rect_ring(-(a + rim_u * 1.16), a + rim_u * 1.16, -(b + rim_v * 1.16), b + rim_v * 1.16, 0.0, seat=True)
    if base is None:
        return None
    # Verify recessed pane band sits cleanly clear of iron armor skin.
    pane_v, pane_f = _loft([
        rect_ring(-a, a, -b, b, out_max + depth * 0.22),
        rect_ring(-a, a, -b, b, out_max + depth * 0.50),
    ])
    if BVHTree.FromPolygons([Vector(q) for q in pane_v], pane_f).overlap(iron_skin):
        return None
    return dict(
        base=base,
        rect_ring=rect_ring,
        p=p,
        u=u,
        v=v,
        n=n,
        side=side,
        a=a,
        b=b,
        rim_u=rim_u,
        rim_v=rim_v,
        depth=depth,
        out_max=out_max,
        sink_depth=sink_depth,
        flip_ring=flip_ring,
        is_lamp=is_lamp,
    )


def _frame_box(fit, u0, u1, v0, v1, z0, z1, *, bev_u=0.0, bev_v=0.0):
    """Closed manifold bevelled box in a viewport's local (u, v, n) frame."""
    rr = fit['rect_ring']
    bu = min(bev_u, (u1 - u0) * 0.35)
    bv = min(bev_v, (v1 - v0) * 0.35)
    if bu > 1e-6 or bv > 1e-6:
        zm = z0 + (z1 - z0) * 0.68
        return _loft([
            rr(u0, u1, v0, v1, z0),
            rr(u0, u1, v0, v1, zm),
            rr(u0 + bu, u1 - bu, v0 + bv, v1 - bv, z1),
        ])
    return _loft([rr(u0, u1, v0, v1, z0), rr(u0, u1, v0, v1, z1)])


def _frame_profile_sweep_u(fit, u0, u1, vz_profile, *, end_bevel=0.0):
    """Sweep a closed (dv, dz) cross-section along u from u0 to u1 with optional chamfered end-caps."""
    p, u, v, n = fit['p'], fit['u'], fit['v'], fit['n']
    # Ensure polygon winding in (v, n) faces +u so loft along u0->u1 produces outward normals.
    area2 = 0.0
    m = len(vz_profile)
    for i in range(m):
        v0, z0 = vz_profile[i]
        v1, z1 = vz_profile[(i + 1) % m]
        area2 += v0 * z1 - v1 * z0
    prof = list(vz_profile)
    if (area2 < 0.0) != (not fit['flip_ring']):
        prof.reverse()
    vc = sum(q[0] for q in prof) / m
    zc = sum(q[1] for q in prof) / m

    def ring_at(du, shrink=0.0):
        return [tuple(p + u * du + v * (dv + (vc - dv) * shrink) + n * (dz + (zc - dz) * shrink))
                for dv, dz in prof]

    eb = min(end_bevel, (u1 - u0) * 0.22)
    if eb > 1e-6:
        rings = [ring_at(u0, 0.22), ring_at(u0 + eb, 0.0), ring_at(u1 - eb, 0.0), ring_at(u1, 0.22)]
    else:
        rings = [ring_at(u0, 0.0), ring_at(u1, 0.0)]
    return _loft(rings)


def _lens_row(kit, fit, panes, tag, *, tie_up_z=None):
    """Build a deeply recessed armored cathedral-foundry viewport (3-pane) or industrial approach lamp cage (1-pane).

    Real 3D recessed embrasure (zero flat stick-on orange boxes):
      - <tag>_forged_frame (siron2): seated base skirt, 4 splayed armored embrasure walls, 4 bolted corner mounting ears
      - <tag>_reveal (dark): shadowed inner cavity backing & throat reveal walls
      - <tag>_bronze_trim (sun_bronze): cantilevered armored blast visor hood, cheek gussets, stepped sill bolster,
        underside corbels, and fore/aft bronze end-cheek framing lugs (plus upper cornice tie-brackets on Hearth lamps)
      - <tag>_gold_accent (sun_gold): crisp burnished gold crown bevel ridge on the cantilevered visor hood
      - <tag>_mullions_bolts (sworn): heavy vertical structural mullions & upper transom guard bar (flank viewports)
        OR 3 protective vertical blast-cage guard bars (Hearth approach lamps), plus forged 3D domed hex bolts
      - <tag>_amber_panes (sun_window): warm amber armored glass deeply recessed behind walls, mullions, and visor hood
    """
    rr = fit['rect_ring']
    p, u, v, n = fit['p'], fit['u'], fit['v'], fit['n']
    a, b = fit['a'], fit['b']
    ru, rv = fit['rim_u'], fit['rim_v']
    D = fit['depth']
    z0 = fit['out_max']
    is_lamp = fit['is_lamp']

    # 1. Heavy dark-iron armored coaming plinth, 4 hollow splayed embrasure walls, and 4 bolted corner mounting ears.
    frame_parts = [
        _loft([
            fit['base'],
            rr(-(a + ru * 1.14), a + ru * 1.14, -(b + rv * 1.14), b + rv * 1.14, z0 + D * 0.08),
            rr(-(a + ru * 0.96), a + ru * 0.96, -(b + rv * 0.96), b + rv * 0.96, z0 + D * 0.18),
        ]),
    ]
    # Top armored lintel wall (splayed inward toward aperture, chamfered outer shoulder).
    frame_parts.append(_loft([
        rr(-(a + ru * 0.98), a + ru * 0.98, b, b + rv * 1.00, z0 + D * 0.12),
        rr(-(a + ru * 0.96), a + ru * 0.96, b + rv * 0.02, b + rv * 0.96, z0 + D * 0.86),
        rr(-(a + ru * 0.84), a + ru * 0.84, b + rv * 0.15, b + rv * 0.80, z0 + D * 1.12),
    ]))
    # Bottom armored sill wall (splayed inward toward aperture, chamfered outer shoulder).
    frame_parts.append(_loft([
        rr(-(a + ru * 0.98), a + ru * 0.98, -(b + rv * 1.00), -b, z0 + D * 0.12),
        rr(-(a + ru * 0.96), a + ru * 0.96, -(b + rv * 0.96), -(b + rv * 0.02), z0 + D * 0.84),
        rr(-(a + ru * 0.84), a + ru * 0.84, -(b + rv * 0.80), -(b + rv * 0.15), z0 + D * 1.08),
    ]))
    # Fore (+u) and Aft (-u) armored jamb walls framing the deep recess.
    for su in (-1.0, 1.0):
        u_in = su * a
        u_out = su * (a + ru * 1.00)
        u_in_top = su * (a + ru * 0.14)
        u_out_top = su * (a + ru * 0.82)
        u_lo0, u_hi0 = (min(u_in, u_out), max(u_in, u_out))
        u_lo1, u_hi1 = (min(su * (a + ru * 0.02), su * (a + ru * 0.96)), max(su * (a + ru * 0.02), su * (a + ru * 0.96)))
        u_lo2, u_hi2 = (min(u_in_top, u_out_top), max(u_in_top, u_out_top))
        frame_parts.append(_loft([
            rr(u_lo0, u_hi0, -(b + rv * 0.88), b + rv * 0.88, z0 + D * 0.12),
            rr(u_lo1, u_hi1, -(b + rv * 0.84), b + rv * 0.84, z0 + D * 0.84),
            rr(u_lo2, u_hi2, -(b + rv * 0.72), b + rv * 0.72, z0 + D * 1.10),
        ]))
    # Four heavy bolted corner mounting flange ears extending slightly outboard of the bronze cheek lugs.
    ear_u_out = 1.56 if is_lamp else 1.38
    ear_v_lo = 0.32 if is_lamp else 0.38
    ear_v_hi = 1.12 if is_lamp else 1.24
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            eu0, eu1 = sorted((su * (a + ru * 0.50), su * (a + ru * ear_u_out)))
            ev0, ev1 = sorted((sv * (b + rv * ear_v_lo), sv * (b + rv * ear_v_hi)))
            frame_parts.append(_frame_box(fit, eu0, eu1, ev0, ev1, z0 + D * 0.04, z0 + D * 0.58,
                                          bev_u=ru * 0.14, bev_v=rv * 0.14))
    _make_hull_obj(kit, tag + '_forged_frame', *_join_meshes(frame_parts), 'siron2')

    # 2. Shadowed dark inner embrasure cavity backing and recessed reveal walls (extended deeply into iron walls for zero gap).
    rev_t = min(ru, rv) * 0.14
    reveal_parts = [
        _frame_box(fit, -(a + ru * 0.14), a + ru * 0.14, -(b + rv * 0.14), b + rv * 0.14, z0 + D * 0.12, z0 + D * 0.23),
        _frame_box(fit, -(a + ru * 0.06), a + ru * 0.06, b - rev_t, b + rv * 0.18, z0 + D * 0.20, z0 + D * 0.92),
        _frame_box(fit, -(a + ru * 0.06), a + ru * 0.06, -(b + rv * 0.18), -b + rev_t, z0 + D * 0.20, z0 + D * 0.88),
        _frame_box(fit, a - rev_t, a + ru * 0.18, -(b + rv * 0.06), b + rv * 0.06, z0 + D * 0.20, z0 + D * 0.90),
        _frame_box(fit, -(a + ru * 0.18), -a + rev_t, -(b + rv * 0.06), b + rv * 0.06, z0 + D * 0.20, z0 + D * 0.90),
    ]
    _make_hull_obj(kit, tag + '_reveal', *_join_meshes(reveal_parts), 'dark')

    # 3. Sculpted forged-bronze cantilevered blast visor hood, cheek gussets, stepped sill bolster,
    #    underside structural corbels, and fore/aft bronze end-cheek framing lugs.
    visor_prof = [
        (b + rv * 0.22, z0 + D * 0.58),
        (b + rv * 1.08, z0 + D * 0.58),
        (b + rv * 1.06, z0 + D * 1.18),
        (b + rv * 0.62, z0 + D * 1.56),
        (b + rv * 0.02, z0 + D * 1.48),
        (b + rv * 0.02, z0 + D * 1.26),
        (b + rv * 0.22, z0 + D * 1.04),
    ]
    sill_prof = [
        (-(b + rv * 1.06), z0 + D * 0.54),
        (-(b + rv * 0.14), z0 + D * 0.54),
        (-(b + rv * 0.04), z0 + D * 1.14),
        (-(b + rv * 0.28), z0 + D * 1.26),
        (-(b + rv * 0.88), z0 + D * 1.22),
        (-(b + rv * 1.06), z0 + D * 0.96),
    ]
    bronze_parts = [
        _frame_profile_sweep_u(fit, -(a + ru * 1.08), a + ru * 1.08, visor_prof, end_bevel=ru * 0.22),
        _frame_profile_sweep_u(fit, -(a + ru * 1.04), a + ru * 1.04, sill_prof, end_bevel=ru * 0.20),
    ]
    # Fore and aft stepped bronze end-cheek framing collars uniting brow hood and sill bolster (anchor for strake sockets).
    for su in (-1.0, 1.0):
        cu0, cu1 = sorted((su * (a + ru * 0.24), su * (a + ru * 1.08)))
        bronze_parts.append(_frame_box(fit, cu0, cu1, -(b + rv * 0.84), b + rv * 0.84,
                                       z0 + D * 0.44, z0 + D * 1.18, bev_u=ru * 0.16, bev_v=rv * 0.16))
        # Triangular cheek gusset bracing cantilevered visor back into the jamb.
        gu0, gu1 = sorted((su * (a + ru * 0.56), su * (a + ru * 1.00)))
        gusset_prof = [
            (b + rv * 0.02, z0 + D * 0.86),
            (b + rv * 0.78, z0 + D * 0.86),
            (b + rv * 0.72, z0 + D * 1.48),
            (b + rv * 0.02, z0 + D * 1.42),
        ]
        bronze_parts.append(_frame_profile_sweep_u(fit, gu0, gu1, gusset_prof, end_bevel=ru * 0.06))

    # Underside structural corbel ribs tucked cleanly under the bronze sill bevel into the armored hull skirt.
    corbel_us = (-a * 0.52, a * 0.52) if is_lamp else (-a / 3.0, a / 3.0)
    corbel_hw = min(ru * 0.26, a * 0.10)
    corbel_prof = [
        (-(b + rv * 1.32), z0 + D * 0.08),
        (-(b + rv * 0.80), z0 + D * 0.08),
        (-(b + rv * 0.80), z0 + D * 0.96),
        (-(b + rv * 1.04), z0 + D * 0.92),
        (-(b + rv * 1.32), z0 + D * 0.30),
    ]
    for cu in corbel_us:
        bronze_parts.append(_frame_profile_sweep_u(fit, cu - corbel_hw, cu + corbel_hw, corbel_prof, end_bevel=corbel_hw * 0.25))

    # On Hearth approach lamps, add twin upper forged-bronze structural tie-brackets tucking flush into the gold hangar cornice.
    if tie_up_z is not None:
        dv_top = (tie_up_z - p.z) / max(abs(v.z), 0.5)
        if dv_top > b + rv * 1.05:
            tie_hw = min(ru * 0.28, a * 0.12)
            tie_z_top = min(0.022, D * 0.48)
            tie_prof = [
                (b + rv * 0.78, z0 + D * 0.08),
                (dv_top, z0 + D * 0.08),
                (dv_top, z0 + tie_z_top),
                (b + rv * 1.04, z0 + D * 0.96),
                (b + rv * 0.78, z0 + D * 1.10),
            ]
            for cu in (-a * 0.52, a * 0.52):
                bronze_parts.append(_frame_profile_sweep_u(fit, cu - tie_hw, cu + tie_hw, tie_prof, end_bevel=tie_hw * 0.25))
    _make_hull_obj(kit, tag + '_bronze_trim', *_join_meshes(bronze_parts), 'sun_bronze')

    # 4. Crisp burnished gold-bronze crown bevel fillet along the top ridge of the visor hood.
    gold_prof = [
        (b + rv * 0.34, z0 + D * 1.38),
        (b + rv * 0.86, z0 + D * 1.38),
        (b + rv * 0.72, z0 + D * 1.63),
        (b + rv * 0.44, z0 + D * 1.61),
    ]
    gold_mesh = _frame_profile_sweep_u(fit, -(a + ru * 0.92), a + ru * 0.92, gold_prof, end_bevel=ru * 0.22)
    _make_hull_obj(kit, tag + '_gold_accent', *gold_mesh, 'sun_gold')

    # 5. Worked-iron structural mullions, protective blast-cage guard bars, and forged 3D domed hex bolts.
    iron_parts = []
    if panes > 1:
        pitch = 2.0 * a / panes
        mw = min(ru * 0.34, pitch * 0.13)
        for i in range(1, panes):
            mu = -a + i * pitch
            iron_parts.append(_frame_box(
                fit, mu - mw, mu + mw, -(b + rv * 0.32), b + rv * 0.32,
                z0 + D * 0.20, z0 + D * 1.24, bev_u=mw * 0.36, bev_v=rv * 0.08,
            ))
        # Upper cathedral-foundry transom blast guard bar sitting proud in front of the deeply recessed amber glass.
        bh = b * 0.13
        iron_parts.append(_frame_box(
            fit, -(a + ru * 0.16), a + ru * 0.16, b * 0.34 - bh, b * 0.34 + bh,
            z0 + D * 0.72, z0 + D * 0.98, bev_u=0.0, bev_v=bh * 0.35,
        ))
    else:
        # Armored industrial approach lamp: 3 vertical protective worked-iron blast-cage guard bars in front of the lens.
        gw = min(ru * 0.22, a * 0.085)
        for gu in (-a * 0.50, 0.0, a * 0.50):
            iron_parts.append(_frame_box(
                fit, gu - gw, gu + gw, -(b + rv * 0.30), b + rv * 0.30,
                z0 + D * 0.74, z0 + D * 1.18, bev_u=gw * 0.38, bev_v=rv * 0.06,
            ))

    # Real 3D domed hex corner mounting bolts on exposed flange ears + brow/sill locking bolts.
    bolt_r = min(ru, rv) * 0.23
    bolt_h = D * 0.22
    bolt_sink = D * 0.18
    bolt_u = 1.32 if is_lamp else 1.20
    bolt_v = 0.72 if is_lamp else 0.94
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            bp = p + u * (su * (a + ru * bolt_u)) + v * (sv * (b + rv * bolt_v)) + n * (z0 + D * 0.58)
            iron_parts.append(_hex_bolt(bp, n, bolt_r, bolt_h, bolt_sink))
    if is_lamp:
        for cu in (-a * 0.52, a * 0.52):
            bp_top = p + u * cu + v * (b + rv * 0.62) + n * (z0 + D * 1.52)
            bp_bot = p + u * cu + v * (-(b + rv * 0.56)) + n * (z0 + D * 1.22)
            iron_parts.append(_hex_bolt(bp_top, n, bolt_r * 0.74, bolt_h * 0.78, bolt_sink))
            iron_parts.append(_hex_bolt(bp_bot, n, bolt_r * 0.74, bolt_h * 0.78, bolt_sink))
    else:
        for cu in (-a / 3.0, a / 3.0):
            bp_top = p + u * cu + v * (b + rv * 0.62) + n * (z0 + D * 1.54)
            bp_bot = p + u * cu + v * (-(b + rv * 0.56)) + n * (z0 + D * 1.24)
            iron_parts.append(_hex_bolt(bp_top, n, bolt_r * 0.78, bolt_h * 0.82, bolt_sink))
            iron_parts.append(_hex_bolt(bp_bot, n, bolt_r * 0.78, bolt_h * 0.82, bolt_sink))
    _make_hull_obj(kit, tag + '_mullions_bolts', *_join_meshes(iron_parts), 'sworn')

    # 6. Deeply recessed warm-amber armored glass panes (strictly behind mullions, guard bars, and visor hood).
    pane_parts = []
    pane_bounds = []
    v_lo = -(b - rev_t - 0.0008)
    v_hi = b - rev_t - 0.0008
    if panes > 1:
        pitch = 2.0 * a / panes
        mw = min(ru * 0.34, pitch * 0.13)
        pad_u = max(mw + 0.001, pitch * 0.09)
        for i in range(panes):
            u_lo = -a + i * pitch + (rev_t + 0.0008 if i == 0 else pad_u)
            u_hi = -a + (i + 1) * pitch - (rev_t + 0.0008 if i == panes - 1 else pad_u)
            if u_hi <= u_lo + 1e-4:
                mid = -a + (i + 0.5) * pitch
                u_lo, u_hi = mid - pitch * 0.30, mid + pitch * 0.30
            pane_bounds.append((u_lo, u_hi))
            pane_parts.append(_frame_box(
                fit, u_lo, u_hi, v_lo, v_hi,
                z0 + D * 0.21, z0 + D * 0.48,
            ))
    else:
        u_lo = -(a - rev_t - 0.0008)
        u_hi = a - rev_t - 0.0008
        pane_bounds.append((u_lo, u_hi))
        pane_parts.append(_frame_box(
            fit, u_lo, u_hi, v_lo, v_hi,
            z0 + D * 0.21, z0 + D * 0.48,
        ))
    ob = _make_hull_obj(kit, tag + '_amber_panes', *_join_meshes(pane_parts), 'sun_window')
    ob['emissive_zone'] = 'sun_window'
    _author_sun_window_attributes(ob, fit, pane_bounds, v_lo, v_hi, tag, is_lamp)
    return dict(fit, tag=tag, panes=panes)


def _slab_on_box(kit, host_obj, side, x_span, z_span, sink, proud, bevel, mat, name):
    """Build a sculpted bevelled trim fascia seated solidly into host_obj's outboard face."""
    verts = [host_obj.matrix_world @ v.co for v in host_obj.data.vertices]
    x_hi, x_lo = max(v.x for v in verts), min(v.x for v in verts)
    z_lo, z_hi = min(v.z for v in verts), max(v.z for v in verts)
    xa = x_hi - x_span[0] * (x_hi - x_lo)
    xb = x_hi - x_span[1] * (x_hi - x_lo)
    za = z_lo + z_span[0] * (z_hi - z_lo)
    zb = z_lo + z_span[1] * (z_hi - z_lo)
    surf = _surface([host_obj])
    scan = Vector((0, -side, 0))

    def y_out(x_, z_):
        hit = surf.ray_cast(Vector((x_, side * kit.length, z_)), scan)[0]
        if hit is not None:
            return hit.y
        return max(v.y for v in verts) if side > 0 else min(v.y for v in verts)

    steps = max(4, int(round(abs(xa - xb) / .55)))
    xs = [xa - (xa - xb) * i / steps for i in range(steps + 1)]
    bv_z = min(bevel, (zb - za) * .28)
    prof = [
        (za, -sink),
        (za, proud * .55),
        (za + bv_z, proud),
        (zb - bv_z, proud),
        (zb, proud * .55),
        (zb, -sink),
    ]
    P = len(prof)
    V, F = [], []
    for x_ in xs:
        y_mid = y_out(x_, (za + zb) * .5)
        for z_, out in prof:
            V.append((x_, y_mid + side * out, z_))
    for i in range(len(xs) - 1):
        a, c = i * P, (i + 1) * P
        for q in range(P):
            qn = (q + 1) % P
            if side > 0:
                F.append((a + q, c + q, c + qn, a + qn))
            else:
                F.append((a + q, a + qn, c + qn, c + q))
    if side > 0:
        F.append(tuple(range(P)))
        F.append(tuple((len(xs) - 1) * P + q for q in reversed(range(P))))
    else:
        F.append(tuple(reversed(range(P))))
        F.append(tuple((len(xs) - 1) * P + q for q in range(P)))
    return kit._obj(name, V, F, mat, grp='hull')


def _hearth_hangar_signature(kit):
    """Hearth V18_51 signature (SW-A + SW-B): forged bronze/gold lintel & jamb brow framing the open hangar,
    continuous dark-iron gallery track rails, and 11 deeply recessed armored approach lamp cages per side."""
    length = kit.length
    sides = ((1, 'P'), (-1, 'S'))
    for side, suffix in sides:
        header_obj = kit.coll.objects[f'{kit.code}_header{suffix}']
        lintel_obj = _slab_on_box(
            kit, header_obj, side,
            x_span=(0.015, 0.985), z_span=(0.04, 0.96),
            sink=0.055, proud=0.068, bevel=0.020,
            mat='sun_bronze', name=f'sun_lintel_{suffix}_bronze',
        )
        gold_lintel = _slab_on_box(
            kit, lintel_obj, side,
            x_span=(0.025, 0.975), z_span=(0.74, 0.98),
            sink=0.035, proud=0.028, bevel=0.012,
            mat='sun_gold', name=f'sun_lintel_{suffix}_gold',
        )
        gold_z_lo = min((gold_lintel.matrix_world @ v.co).z for v in gold_lintel.data.vertices)
        for j_idx in (1, 2):
            jamb_obj = kit.coll.objects[f'{kit.code}_jamb_{suffix}{j_idx}']
            _slab_on_box(
                kit, jamb_obj, side,
                x_span=(0.14, 0.86), z_span=(0.06, 0.95),
                sink=0.055, proud=0.058, bevel=0.025,
                mat='sun_bronze', name=f'sun_jamb_{suffix}{j_idx}_bronze',
            )
        # Continuous engineered dark-iron upper & lower gallery track rails linking all 11 approach lamp housings.
        lintel_verts = [lintel_obj.matrix_world @ v.co for v in lintel_obj.data.vertices]
        lx_hi, lx_lo = max(v.x for v in lintel_verts), min(v.x for v in lintel_verts)
        lz_lo, lz_hi = min(v.z for v in lintel_verts), max(v.z for v in lintel_verts)
        x_start = length * 0.12 + 0.14
        x_end = length * (0.12 - 0.024 * 10) - 0.14
        fx0 = max(0.03, min(0.97, (lx_hi - x_start) / max(lx_hi - lx_lo, 1e-6)))
        fx1 = max(0.03, min(0.97, (lx_hi - x_end) / max(lx_hi - lx_lo, 1e-6)))
        rail_meshes = []
        for z_a, z_b in ((0.642, 0.660), (0.740, 0.758)):
            fz0 = max(0.04, min(0.96, (z_a - lz_lo) / max(lz_hi - lz_lo, 1e-6)))
            fz1 = max(0.04, min(0.96, (z_b - lz_lo) / max(lz_hi - lz_lo, 1e-6)))
            tmp = _slab_on_box(
                kit, lintel_obj, side,
                x_span=(fx0, fx1), z_span=(fz0, fz1),
                sink=0.024, proud=0.020, bevel=0.005,
                mat='siron2', name=f'sun_flight_{suffix}_rail_tmp',
            )
            mw = tmp.matrix_world
            rail_meshes.append(([tuple(mw @ v.co) for v in tmp.data.vertices],
                                [tuple(poly.vertices) for poly in tmp.data.polygons]))
            bpy.data.objects.remove(tmp, do_unlink=True)
        _make_hull_obj(kit, f'sun_flight_{suffix}_gallery_rail', *_join_meshes(rail_meshes), 'siron2')

        lintel_surf = _surface([lintel_obj])
        for i in range(11):
            x = length * (.12 - .024 * i)
            fit = _fit_row(kit, lintel_surf, lintel_surf, x, .700, side, .19, .056, is_lamp=True)
            if not fit:
                raise ValueError(f'{kit.code}: flight lamp {suffix}{i} is not seated on the hangar lintel')
            _lens_row(kit, fit, 1, f'sun_flight_{suffix}{i}', tie_up_z=gold_z_lo + 0.014)


# ---------------------------------------------------------------------------------------------------- strake clearance
def _mesh_islands(verts, faces):
    """Partition faces into connected islands (union-find over vertex indices)."""
    n_v = len(verts)
    parent = list(range(n_v))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for f in faces:
        r0 = find(f[0])
        for v in f[1:]:
            rv = find(v)
            if rv != r0:
                parent[rv] = r0
    groups = {}
    for f in faces:
        groups.setdefault(find(f[0]), []).append(f)
    return list(groups.values())


def _island_aabb(verts, faces):
    used = {v for f in faces for v in f}
    pts = [verts[v] for v in used]
    return (
        Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts))),
        Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts))),
    )


def _poly_area(verts, face):
    p0 = verts[face[0]]
    area = 0.0
    for k in range(1, len(face) - 1):
        area += (verts[face[k]] - p0).cross(verts[face[k + 1]] - p0).length * 0.5
    return area


def _extract_sweep_rings(verts, island_faces):
    """Recover ordered P-vertex cross-section rings from a closed swept prism/strip island, or None."""
    nf = len(island_faces)
    if nf < 6:
        return None
    non_quad = [(idx, f) for idx, f in enumerate(island_faces) if len(f) != 4]
    if len(non_quad) == 2 and len(non_quad[0][1]) == len(non_quad[1][1]) and len(non_quad[0][1]) >= 5:
        start_idx, end_idx = non_quad[0][0], non_quad[1][0]
    elif len(non_quad) == 0:
        vdeg = {}
        for f in island_faces:
            for v in f:
                vdeg[v] = vdeg.get(v, 0) + 1
        deg3 = [idx for idx, f in enumerate(island_faces) if all(vdeg[v] == 3 for v in f)]
        if nf == 6 and len(deg3) == 6:
            # 8-vertex box/slab: pick the pair of opposite disjoint quads with smallest average area.
            best = None
            for i in range(6):
                si = set(island_faces[i])
                for j in range(i + 1, 6):
                    if si.isdisjoint(island_faces[j]):
                        score = _poly_area(verts, island_faces[i]) + _poly_area(verts, island_faces[j])
                        if best is None or score < best[0]:
                            best = (score, i, j)
            if best is None:
                return None
            start_idx, end_idx = best[1], best[2]
        elif len(deg3) == 2:
            start_idx, end_idx = deg3[0], deg3[1]
        else:
            return None
    else:
        return None

    edge_to_faces = {}
    for idx, f in enumerate(island_faces):
        k = len(f)
        for i in range(k):
            a, b = f[i], f[(i + 1) % k]
            key = (a, b) if a < b else (b, a)
            edge_to_faces.setdefault(key, []).append(idx)

    ring = list(island_faces[start_idx])
    p = len(ring)
    used = {start_idx}
    rings = [[verts[v].copy() for v in ring]]
    while len(used) < nf - 1:
        next_ring = [None] * p
        step_faces = []
        for j in range(p):
            va, vb = ring[j], ring[(j + 1) % p]
            key = (va, vb) if va < vb else (vb, va)
            cands = [fi for fi in edge_to_faces.get(key, ()) if fi not in used]
            if len(cands) != 1:
                return None
            q_idx = cands[0]
            qf = island_faces[q_idx]
            if len(qf) != 4:
                return None
            # Find the opposite vertices paired with va and vb in quad qf.
            ia = qf.index(va)
            if qf[(ia + 1) % 4] == vb:
                na, nb = qf[(ia + 3) % 4], qf[(ia + 2) % 4]
            elif qf[(ia - 1) % 4] == vb:
                na, nb = qf[(ia + 1) % 4], qf[(ia + 2) % 4]
            else:
                return None
            if next_ring[j] is not None and next_ring[j] != na:
                return None
            if next_ring[(j + 1) % p] is not None and next_ring[(j + 1) % p] != nb:
                return None
            next_ring[j] = na
            next_ring[(j + 1) % p] = nb
            step_faces.append(q_idx)
        if any(v is None for v in next_ring) or len(set(next_ring)) != p:
            return None
        used.update(step_faces)
        ring = next_ring
        rings.append([verts[v].copy() for v in ring])

    if end_idx in used or set(island_faces[end_idx]) != set(ring) or len(used) != nf - 1:
        return None
    return rings


def _chamfer_end_ring(ring, solids):
    """Taper a cut cross-section ring's proud crown cleanly down into the hull while keeping buried base roots sunk."""
    p = len(ring)
    cen = sum(ring, Vector()) / p
    near = solids.find_nearest(cen)
    if near[0] is None:
        return [v.copy() for v in ring]
    p_s, n_s = near[0], near[1].normalized()
    # Ensure n_s points from hull surface toward the proud side of the ring.
    hs = [(v - p_s).dot(n_s) for v in ring]
    if max(hs) < abs(min(hs)) * 0.25 and min(hs) < 0 and max(hs) <= 0:
        n_s = -n_s
        hs = [-h for h in hs]
    h_min, h_max = min(hs), max(hs)
    span_h = h_max - h_min
    if span_h < 1e-4:
        return [v.copy() for v in ring]
    h_thresh = h_min + span_h * 0.26
    base_pts = [v for v, h in zip(ring, hs) if h <= h_thresh]
    base_mid = sum(base_pts, Vector()) / max(1, len(base_pts))
    # Keep crown slightly above buried base (near flush with hull skin) so the cap stays manifold and seated.
    h_toe = min(h_min + span_h * 0.28, max(h_min + 0.005, 0.003))
    out = []
    for v, h in zip(ring, hs):
        if h > h_thresh:
            v_low = v - n_s * (h - h_toe)
            lat = base_mid - v_low
            lat = lat - n_s * lat.dot(n_s)
            out.append(v_low + lat * 0.14)
        else:
            out.append(v.copy())
    return out


def _viewport_tag(name):
    """Return the viewport prefix (e.g. 'sun_flank_P3') for a flank viewport object, or None."""
    if not name.startswith('sun_flank_'):
        return None
    parts = name.split('_')
    if len(parts) >= 3:
        return '_'.join(parts[:3])
    return None


def _ring_blocker(ring, obstacles, extra_pad):
    """Return None if ring is clear, else ('clearance', None) or ('viewport', vp_tag)."""
    p = len(ring)
    lo = Vector((min(v.x for v in ring), min(v.y for v in ring), min(v.z for v in ring)))
    hi = Vector((max(v.x for v in ring), max(v.y for v in ring), max(v.z for v in ring)))
    cen = sum(ring, Vector()) / p
    test_pts = list(ring) + [ring[j].lerp(ring[(j + 1) % p], 0.5) for j in range(p)] + [cen]
    hit_vp = None
    for o_lo, o_hi, o_bvh, o_clear, o_kind, o_tag in obstacles:
        pad = o_clear + (extra_pad if o_kind != 'viewport' else 0.0)
        if not _aabb_overlap(lo, hi, o_lo, o_hi, pad):
            continue
        for pt in test_pts:
            if (o_lo.x - pad <= pt.x <= o_hi.x + pad
                    and o_lo.y - pad <= pt.y <= o_hi.y + pad
                    and o_lo.z - pad <= pt.z <= o_hi.z + pad):
                near = o_bvh.find_nearest(pt)
                if near[0] is not None and near[3] < pad:
                    if o_kind != 'viewport':
                        return ('clearance', None)
                    hit_vp = o_tag
                    break
    if hit_vp is not None:
        return ('viewport', hit_vp)
    return None


def _rings_to_mesh(rings):
    p = len(rings[0])
    verts = [tuple(v) for r in rings for v in r]
    faces = [tuple(reversed(range(p)))]
    for i in range(len(rings) - 1):
        a, b = i * p, (i + 1) * p
        for j in range(p):
            jn = (j + 1) % p
            faces.append((a + j, a + jn, b + jn, b + j))
    last = (len(rings) - 1) * p
    faces.append(tuple(range(last, last + p)))
    return verts, faces


def _simplify_rings(rings, locked):
    """Drop colinear interior stations while preserving locked stations (ends, chamfer shoulders, hull kinks)."""
    if len(rings) <= 2:
        return rings
    p = len(rings[0])
    keep = [0]
    for i in range(1, len(rings) - 1):
        if i in locked:
            keep.append(i)
            continue
        a, c = rings[keep[-1]], rings[i + 1]
        ca = sum(a, Vector()) / p
        cc = sum(c, Vector()) / p
        ci = sum(rings[i], Vector()) / p
        denom = (cc - ca).length
        t = (ci - ca).length / max(denom, 1e-9)
        if any((rings[i][q] - a[q].lerp(c[q], t)).length > _SWEEP_TOL for q in range(p)):
            keep.append(i)
    keep.append(len(rings) - 1)
    return [rings[i] for i in keep]


def _split_sweep_rings(rings, obstacles, solids, extra_pad, clearance, min_run, step_size):
    """Split a swept strake around obstacles.

    Cut ends facing clearance obstacles (portbezels, turrets, hatches, vents, crest, fin lights) receive
    3D chamfered end-caps. Cut ends meeting a flank viewport housing stay at full structural profile so a
    bolted forged-bronze junction socket collar locks the strake flush into the viewport frame.
    Returns None if unchanged, else list of (run_rings, vp_terminations).
    """
    p = len(rings[0])
    cens = [sum(r, Vector()) / p for r in rings]
    s_orig = [0.0]
    for i in range(len(rings) - 1):
        s_orig.append(s_orig[-1] + (cens[i + 1] - cens[i]).length)
    total_len = s_orig[-1]
    if total_len < 1e-6:
        return []

    def sample_at(s_val):
        s_val = max(0.0, min(total_len, s_val))
        for i in range(len(s_orig) - 1):
            if s_orig[i] <= s_val <= s_orig[i + 1]:
                d = s_orig[i + 1] - s_orig[i]
                t = (s_val - s_orig[i]) / d if d > 1e-9 else 0.0
                return [rings[i][q].lerp(rings[i + 1][q], t) for q in range(p)]
        return [v.copy() for v in rings[-1]]

    # Build dense sample coordinates including every original hull station/kink.
    sub_s = []
    orig_flags = []
    for i in range(len(s_orig) - 1):
        seg_len = s_orig[i + 1] - s_orig[i]
        k = max(1, int(round(seg_len / step_size)))
        for q in range(k):
            sub_s.append(s_orig[i] + seg_len * q / k)
            orig_flags.append(q == 0)
    sub_s.append(total_len)
    orig_flags.append(True)

    sub_rings = [sample_at(sv) for sv in sub_s]
    blockers = [_ring_blocker(r, obstacles, extra_pad) for r in sub_rings]
    # Also test segment midpoints so no thin obstacle slips between sample stations.
    for i in range(len(sub_s) - 1):
        if blockers[i] is None and blockers[i + 1] is None:
            mid_r = sample_at(0.5 * (sub_s[i] + sub_s[i + 1]))
            mid_blk = _ring_blocker(mid_r, obstacles, extra_pad)
            if mid_blk is not None:
                blockers[i] = mid_blk
                blockers[i + 1] = mid_blk

    if all(b is None for b in blockers):
        return None  # unchanged

    runs = []
    i = 0
    n_s = len(sub_s)
    while i < n_s:
        if blockers[i] is not None:
            i += 1
            continue
        j = i
        while j + 1 < n_s and blockers[j + 1] is None:
            j += 1
        s_a, s_b = sub_s[i], sub_s[j]
        run_len = s_b - s_a
        if run_len >= min_run:
            start_blk = blockers[i - 1] if i > 0 else None
            end_blk = blockers[j + 1] if j < n_s - 1 else None
            cut_start_clear = start_blk is not None and start_blk[0] != 'viewport'
            cut_end_clear = end_blk is not None and end_blk[0] != 'viewport'
            cut_start_vp = start_blk[1] if (start_blk is not None and start_blk[0] == 'viewport') else None
            cut_end_vp = end_blk[1] if (end_blk is not None and end_blk[0] == 'viewport') else None

            def ring_height(rg):
                c0 = sum(rg, Vector()) / p
                nr = solids.find_nearest(c0)
                if nr[0] is None:
                    return 0.03
                hs = [(v - nr[0]).dot(nr[1].normalized()) for v in rg]
                return max(0.012, max(hs) - min(hs))

            ch_start = (min(max(ring_height(sub_rings[i]) * 1.15, clearance * 0.65), run_len * 0.28)
                        if cut_start_clear else 0.0)
            ch_end = (min(max(ring_height(sub_rings[j]) * 1.15, clearance * 0.65), run_len * 0.28)
                      if cut_end_clear else 0.0)
            if ch_start + ch_end > run_len * 0.65:
                scale_ch = (run_len * 0.65) / max(ch_start + ch_end, 1e-6)
                ch_start *= scale_ch
                ch_end *= scale_ch

            # Assemble stations along this surviving run; lock full-section shoulders at viewport socket stops.
            stations_s = [s_a]
            locked_s = {s_a, s_b}
            if ch_start > 1e-4:
                stations_s.append(s_a + ch_start)
                locked_s.add(s_a + ch_start)
            for k in range(i + 1, j):
                sv = sub_s[k]
                if sv <= s_a + ch_start + 1e-4 or sv >= s_b - ch_end - 1e-4:
                    continue
                stations_s.append(sv)
                if orig_flags[k]:
                    locked_s.add(sv)
            if ch_end > 1e-4:
                stations_s.append(s_b - ch_end)
                locked_s.add(s_b - ch_end)
            stations_s.append(s_b)
            stations_s = sorted(set(stations_s))

            run_rings = [sample_at(sv) for sv in stations_s]
            locked_idx = {idx for idx, sv in enumerate(stations_s) if sv in locked_s}
            if cut_start_clear:
                run_rings[0] = _chamfer_end_ring(run_rings[0], solids)
                locked_idx.add(0)
                if len(run_rings) > 1:
                    locked_idx.add(1)
            if cut_end_clear:
                run_rings[-1] = _chamfer_end_ring(run_rings[-1], solids)
                locked_idx.add(len(run_rings) - 1)
                if len(run_rings) > 1:
                    locked_idx.add(len(run_rings) - 2)
            run_rings = _simplify_rings(run_rings, locked_idx)
            if len(run_rings) >= 2:
                terms = []
                if cut_start_vp is not None:
                    c0 = sum(run_rings[0], Vector()) / p
                    c1 = sum(run_rings[1], Vector()) / p
                    t_dir = (c0 - c1)
                    if t_dir.length > 1e-6:
                        terms.append((cut_start_vp, [v.copy() for v in run_rings[0]], t_dir.normalized()))
                if cut_end_vp is not None:
                    c0 = sum(run_rings[-1], Vector()) / p
                    c1 = sum(run_rings[-2], Vector()) / p
                    t_dir = (c0 - c1)
                    if t_dir.length > 1e-6:
                        terms.append((cut_end_vp, [v.copy() for v in run_rings[-1]], t_dir.normalized()))
                runs.append((run_rings, terms))
        i = j + 1
    return runs


def _replace_object_mesh(obj, verts, faces):
    inv = obj.matrix_world.inverted()
    local_verts = [tuple(inv @ Vector(v)) for v in verts]
    me = obj.data
    me.clear_geometry()
    if local_verts and faces:
        me.from_pydata(local_verts, [], faces)
        me.validate()
        me.update()
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = False
    me.update()


def _detail_obstacles(kit, clearance, vp_pad):
    """Build BVH obstacle list tagged by kind: 'viewport' (one merged BVH per viewport) vs 'clearance'."""
    obstacles = []
    vp_groups = {}
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        name = obj.name
        mat = _mat_name(obj)
        pk = obj.get('part_kind', '')
        is_crest = name.startswith('sun_crest_')
        vp_tag = _viewport_tag(name)
        is_flank_vp = vp_tag is not None and not name.endswith(('_strake_sockets', '_strake_socket_base', '_strake_socket_bolts'))
        is_flight = name.startswith('sun_flight_')
        is_window = is_flank_vp or is_flight or mat in ('sun_window', 'glow', 'frost')
        is_fin = is_fin_light(obj)
        is_fitting = pk in ('slit', 'lamp', 'hatch', 'hatchbox', 'vent', 'gun', 'thruster') or is_port_bezel(obj)
        if not (is_crest or is_window or is_fin or is_fitting):
            continue
        if is_flank_vp:
            vp_groups.setdefault(vp_tag, []).append(obj)
            continue
        entry = _bvh_and_aabb(obj)
        if entry is None:
            continue
        lo, hi, bvh = entry
        pad = clearance * (1.10 if is_crest else 1.0)
        obstacles.append((lo, hi, bvh, pad, 'clearance', None))
    for vp_tag, vp_objs in vp_groups.items():
        verts, faces = [], []
        for ob in vp_objs:
            off = len(verts)
            mw = ob.matrix_world
            verts.extend(mw @ v.co for v in ob.data.vertices)
            faces.extend(tuple(off + i for i in poly.vertices) for poly in ob.data.polygons)
        if faces:
            lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
            hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
            obstacles.append((lo, hi, BVHTree.FromPolygons(verts, faces), vp_pad, 'viewport', vp_tag))
    return obstacles


def _clip_strake_object(obj, obstacles, solids, clearance, length, *, siron_saddles_only=False):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    if not verts or not faces:
        return [], []

    obj_lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    obj_hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    max_pad = max((o[3] for o in obstacles), default=clearance) + 0.025
    near_obs = [o for o in obstacles if _aabb_overlap(obj_lo, obj_hi, o[0], o[1], max_pad)]
    if not near_obs:
        return [], []

    mat = _mat_name(obj)
    # Give gold top straps a slight extra step-back over dark iron saddles at clearance cutouts (0 at viewport sockets).
    extra_pad = min(0.014, clearance * 0.32) if (mat == 'sun_gold' and '_band' in obj.name and '_cap' in obj.name) else 0.0
    step_size = max(0.004, min(0.014, length * 0.0010))
    min_run = max(0.045, min(0.14, length * 0.007))

    islands = _mesh_islands(verts, faces)
    changed = False
    cut_zones = []
    out_meshes = []
    terminations = []

    for isl_faces in islands:
        ilo, ihi = _island_aabb(verts, isl_faces)
        hit_obs = [o for o in near_obs if _aabb_overlap(ilo, ihi, o[0], o[1], o[3] + extra_pad)]
        if not hit_obs:
            # Keep untouched island as-is.
            used = sorted({v for f in isl_faces for v in f})
            remap = {v: idx for idx, v in enumerate(used)}
            out_meshes.append(([tuple(verts[v]) for v in used], [tuple(remap[v] for v in f) for f in isl_faces]))
            continue

        rings = _extract_sweep_rings(verts, isl_faces)
        if siron_saddles_only:
            # Inside *_plates_siron2, only cut 6-gon collar-band saddle islands; leave 4-gon armor plates intact.
            if rings is None or len(rings[0]) != 6:
                used = sorted({v for f in isl_faces for v in f})
                remap = {v: idx for idx, v in enumerate(used)}
                out_meshes.append(([tuple(verts[v]) for v in used], [tuple(remap[v] for v in f) for f in isl_faces]))
                continue

        if rings is not None:
            split = _split_sweep_rings(rings, hit_obs, solids, extra_pad, clearance, min_run, step_size)
            if split is None:
                used = sorted({v for f in isl_faces for v in f})
                remap = {v: idx for idx, v in enumerate(used)}
                iv = [verts[v] for v in used]
                if_ = [tuple(remap[v] for v in f) for f in isl_faces]
                ibvh = BVHTree.FromPolygons(iv, if_)
                if any(ibvh.overlap(o[2]) for o in hit_obs):
                    changed = True
                    cut_zones.append((ilo, ihi))
                else:
                    out_meshes.append(([tuple(v) for v in iv], if_))
            else:
                changed = True
                zone_pad = extra_pad + min_run + 0.08
                for o_lo, o_hi, _, o_clear, _, _ in hit_obs:
                    pad_v = Vector((o_clear + zone_pad,) * 3)
                    z_lo = Vector((max(ilo.x, o_lo.x - pad_v.x), max(ilo.y, o_lo.y - pad_v.y), max(ilo.z, o_lo.z - pad_v.z)))
                    z_hi = Vector((min(ihi.x, o_hi.x + pad_v.x), min(ihi.y, o_hi.y + pad_v.y), min(ihi.z, o_hi.z + pad_v.z)))
                    if z_lo.x <= z_hi.x and z_lo.y <= z_hi.y and z_lo.z <= z_hi.z:
                        cut_zones.append((z_lo, z_hi))
                for run_rings, run_terms in split:
                    mv, mf = _rings_to_mesh(run_rings)
                    # Final safety check against obstacle BVHs in case a tight corner grazed clearance.
                    rbvh = BVHTree.FromPolygons([Vector(v) for v in mv], mf)
                    if not any(rbvh.overlap(o[2]) for o in hit_obs):
                        out_meshes.append((mv, mf))
                        for vp_tag, end_ring, t_dir in run_terms:
                            terminations.append(dict(
                                vp_tag=vp_tag,
                                end_ring=end_ring,
                                t_dir=t_dir,
                                obj_name=obj.name,
                                mat=mat,
                            ))
        else:
            # Non-sweep trim fragment: drop only if it genuinely intersects or encroaches on an obstacle.
            used = sorted({v for f in isl_faces for v in f})
            remap = {v: idx for idx, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(remap[v] for v in f) for f in isl_faces]
            ibvh = BVHTree.FromPolygons(iv, if_)
            encroaches = any(ibvh.overlap(o[2]) for o in hit_obs)
            if not encroaches:
                for pt in iv:
                    if any(o[2].find_nearest(pt)[3] < o[3] * 0.65 for o in hit_obs):
                        encroaches = True
                        break
            if encroaches:
                changed = True
                cut_zones.append((ilo, ihi))
            else:
                out_meshes.append(([tuple(v) for v in iv], if_))

    if changed:
        new_v, new_f = _join_meshes(out_meshes)
        _replace_object_mesh(obj, new_v, new_f)
    return cut_zones, terminations


def _socket_prism(origin, t_s, w_s, n_s, s_back, s_fwd, w_lo, w_hi, z_sink, z_crown, *, bevel=0.006, mouth_chamfer=0.007):
    """Build a closed manifold stepped socket collar swept along t_s from -s_back to +s_fwd."""
    # Ensure cross-section winding in (w_s, n_s) produces outward normals when swept along +t_s.
    flip = (w_s.cross(n_s)).dot(t_s) < 0.0
    bw = min(bevel, (w_hi - w_lo) * 0.24)
    bh = min(bevel, max(0.002, z_crown * 0.34))
    prof = [
        (w_lo, z_sink),
        (w_lo, z_crown - bh),
        (w_lo + bw, z_crown),
        (w_hi - bw, z_crown),
        (w_hi, z_crown - bh),
        (w_hi, z_sink),
    ]
    if flip:
        prof.reverse()

    def ring_at(s_pos, taper=0.0):
        wm = 0.5 * (w_lo + w_hi)
        pts = []
        for ww, zz in prof:
            if taper > 0.0 and zz > z_sink * 0.25:
                ww2 = ww + (wm - ww) * taper * 0.24
                zz2 = zz - bh * taper * 0.85
            else:
                ww2, zz2 = ww, zz
            pts.append(tuple(origin + t_s * s_pos + w_s * ww2 + n_s * zz2))
        return pts

    mc = min(mouth_chamfer, (s_back + s_fwd) * 0.22)
    if mc > 1e-4:
        rings = [ring_at(-s_back, 1.0), ring_at(-s_back + mc, 0.0), ring_at(s_fwd, 0.0)]
    else:
        rings = [ring_at(-s_back, 0.0), ring_at(s_fwd, 0.0)]
    return _loft(rings)


def _mesh_bvh(verts, faces):
    if not verts or not faces:
        return None
    vs = [Vector(v) for v in verts]
    lo = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
    hi = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
    return lo, hi, BVHTree.FromPolygons(vs, faces)


def _bvh_hits_any(mesh_entry, obs_list):
    if mesh_entry is None:
        return True
    lo, hi, bvh = mesh_entry
    for o_lo, o_hi, o_bvh in obs_list:
        if _aabb_overlap(lo, hi, o_lo, o_hi, 0.001) and bvh.overlap(o_bvh):
            return True
    return False


def _collect_adjacent_strake_terminations(kit, viewports, existing_terms, solids):
    """Also catch strake sweep ends whose natural plate butt fell just outside a viewport edge (<= 0.065m)."""
    extra = []
    max_gap = max(0.025, min(0.068, kit.length * 0.0042))
    vp_list = list(viewports.values())
    if not vp_list:
        return extra
    for obj in kit.coll.objects:
        if not is_strake_object(obj):
            continue
        mat = _mat_name(obj)
        if mat not in ('sun_gold', 'sun_bronze', 'sbronze'):
            continue
        mw = obj.matrix_world
        verts = [mw @ v.co for v in obj.data.vertices]
        faces = [tuple(p.vertices) for p in obj.data.polygons]
        if not verts or not faces:
            continue
        for isl_faces in _mesh_islands(verts, faces):
            rings = _extract_sweep_rings(verts, isl_faces)
            if rings is None or len(rings) < 2:
                continue
            p = len(rings[0])
            for end_idx, nb_idx in ((0, 1), (-1, -2)):
                end_ring = rings[end_idx]
                c0 = sum(end_ring, Vector()) / p
                c1 = sum(rings[nb_idx], Vector()) / p
                t_vec = c0 - c1
                if t_vec.length < 1e-5:
                    continue
                t_dir = t_vec.normalized()
                for vp in vp_list:
                    d_vp = c0 - vp['p']
                    if d_vp.length > max(vp['a'] + vp['rim_u'], vp['b'] + vp['rim_v']) + max_gap + 0.08:
                        continue
                    if abs(d_vp.dot(vp['n'])) > vp['depth'] * 2.5 + 0.06:
                        continue
                    cu = d_vp.dot(vp['u'])
                    cv = d_vp.dot(vp['v'])
                    tu = t_dir.dot(vp['u'])
                    tv = t_dir.dot(vp['v'])
                    ou = vp['a'] + vp['rim_u'] * 1.18
                    ov = vp['b'] + vp['rim_v'] * 1.18
                    # Check if end sits just outside fore/aft cheek pointing inward along u,
                    # or just outside top/bottom brow/sill pointing inward along v.
                    ok_u = (abs(cv) < vp['b'] + vp['rim_v'] * 0.85
                            and ou - 0.005 <= abs(cu) <= ou + max_gap
                            and cu * tu < -0.55 * abs(cu))
                    ok_v = (abs(cu) < vp['a'] + vp['rim_u'] * 0.85
                            and ov - 0.005 <= abs(cv) <= ov + max_gap
                            and cv * tv < -0.55 * abs(cv))
                    if not (ok_u or ok_v):
                        continue
                    # Skip if we already recorded a termination here.
                    dup = False
                    for prev in existing_terms + extra:
                        if prev['vp_tag'] == vp['tag']:
                            pc = sum(prev['end_ring'], Vector()) / len(prev['end_ring'])
                            if (pc - c0).length < max(0.05, vp['rim_v'] * 2.0) and prev['t_dir'].dot(t_dir) > 0.7:
                                dup = True
                                break
                    if not dup:
                        extra.append(dict(
                            vp_tag=vp['tag'],
                            end_ring=[v.copy() for v in end_ring],
                            t_dir=t_dir,
                            obj_name=obj.name,
                            mat=mat,
                        ))
    return extra


def _build_strake_viewport_sockets(kit, viewports, terminations, solids, obstacles):
    """Build engineered 3D bolted forged-bronze socket collars locking every strake termination flush into its viewport."""
    if not viewports:
        return [], {}

    # Forbidden regions for sockets: all amber panes, dark reveals, inner mullions, and clearance obstacles.
    forbidden = []
    for o_lo, o_hi, o_bvh, _, o_kind, _ in obstacles:
        if o_kind != 'viewport':
            forbidden.append((o_lo, o_hi, o_bvh))
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        if obj.name.endswith(('_amber_panes', '_reveal')):
            ent = _bvh_and_aabb(obj)
            if ent is not None:
                forbidden.append(ent)

    strake_bvhs = []
    for obj in kit.coll.objects:
        if is_strake_object(obj) or (obj.type == 'MESH' and obj.get('role') == 'hull' and '_plates_siron2' in obj.name):
            ent = _bvh_and_aabb(obj)
            if ent is not None:
                strake_bvhs.append((obj.name, ent))

    # Group terminations per viewport so stacked 2-tier collar bands (siron2 saddle + sun_gold cap) form one unified stepped socket.
    by_vp = {}
    for term in terminations:
        by_vp.setdefault(term['vp_tag'], []).append(term)

    socket_zones = []
    # Track which sides (+v / -v) of each viewport already have a vertical keystone socket.
    vp_vertical_sockets = {tag: set() for tag in viewports}

    for vp_tag, vp in viewports.items():
        vp_terms = by_vp.get(vp_tag, [])
        if not vp_terms:
            continue
        vp_host_objs = [kit.coll.objects[n_] for n_ in (vp_tag + '_forged_frame', vp_tag + '_bronze_trim')
                        if n_ in kit.coll.objects]
        vp_host_bvhs = [ent for o in vp_host_objs for ent in [_bvh_and_aabb(o)] if ent is not None]
        if not vp_host_bvhs:
            continue

        # Cluster co-located aligned terminations on the same viewport side.
        clusters = []
        for term in vp_terms:
            c0 = sum(term['end_ring'], Vector()) / len(term['end_ring'])
            placed = False
            for cl in clusters:
                cc = sum(cl[0]['end_ring'], Vector()) / len(cl[0]['end_ring'])
                if (cc - c0).length < max(0.10, vp['a'] * 0.70) and cl[0]['t_dir'].dot(term['t_dir']) > 0.80:
                    cl.append(term)
                    placed = True
                    break
            if not placed:
                clusters.append([term])

        bronze_meshes = []
        base_meshes = []
        bolt_meshes = []

        for cl in clusters:
            # Separate gold/bronze top strap from wider dark-iron saddle if both terminated together.
            gold_terms = [t for t in cl if t['mat'] in ('sun_gold', 'sun_bronze', 'sbronze')]
            iron_terms = [t for t in cl if t['mat'] not in ('sun_gold', 'sun_bronze', 'sbronze')]
            primary = gold_terms[0] if gold_terms else cl[0]

            p_ring = primary['end_ring']
            cen = sum(p_ring, Vector()) / len(p_ring)
            near = solids.find_nearest(cen)
            if near[0] is None:
                continue
            p_s, n_s = near[0], near[1].normalized()
            hs = [(v - p_s).dot(n_s) for v in p_ring]
            if max(hs) < abs(min(hs)) * 0.25 and min(hs) < 0 and max(hs) <= 0:
                n_s = -n_s
                hs = [-h for h in hs]

            t_raw = primary['t_dir']
            t_s = t_raw - n_s * t_raw.dot(n_s)
            if t_s.length < 1e-5:
                continue
            t_s.normalize()
            w_s = n_s.cross(t_s).normalized()

            # Compute exact forward bridge distance L_fwd into the viewport chassis while staying strictly outside aperture.
            origin = p_s + (cen - p_s) - n_s * (cen - p_s).dot(n_s)
            d0 = origin - vp['p']
            cu, cv = d0.dot(vp['u']), d0.dot(vp['v'])
            tu, tv = t_s.dot(vp['u']), t_s.dot(vp['v'])
            ex_u = vp['a'] + vp['rim_u'] * 0.30
            ex_v = vp['b'] + vp['rim_v'] * 0.30
            in_u = vp['a'] + vp['rim_u'] * 0.72
            in_v = vp['b'] + vp['rim_v'] * 0.72

            s_max = 0.0
            s_join = None
            max_probe = max(0.14, vp['rim_u'] * 5.0)
            step_p = 0.002
            s_cur = 0.0
            while s_cur <= max_probe:
                uu = cu + s_cur * tu
                vv = cv + s_cur * tv
                if abs(uu) < ex_u and abs(vv) < ex_v:
                    break
                s_max = s_cur
                if s_join is None and abs(uu) <= in_u and abs(vv) <= in_v:
                    s_join = s_cur
                s_cur += step_p
            if s_max < 0.004:
                continue
            l_fwd = min(s_max, max((s_join + 0.008) if s_join is not None else 0.020, 0.014))

            # Measure cross-section of primary strake (and wider iron saddle if present).
            all_primary_pts = [v for t in (gold_terms or cl) for v in t['end_ring']]
            ws_p = [(v - origin).dot(w_s) for v in all_primary_pts]
            hs_p = [(v - origin).dot(n_s) for v in all_primary_pts]
            w_lo, w_hi = min(ws_p), max(ws_p)
            h_max = max(0.012, max(hs_p))
            strake_w = max(0.012, w_hi - w_lo)

            pad_w = max(0.005, min(0.016, strake_w * 0.22))
            pad_h = max(0.005, min(0.014, h_max * 0.26))
            z_crown = h_max + pad_h
            z_sink = -max(0.020, min(0.032, vp['sink_depth'] * 1.10))
            l_back_base = max(0.016, min(0.052, h_max * 1.15))

            # Try full l_back first, shrinking cleanly if a neighboring clearance obstacle (like a portbezel) is very close.
            chosen_mesh = None
            chosen_back = 0.0
            for frac in (1.0, 0.72, 0.48, 0.28):
                lb = l_back_base * frac
                cand = _socket_prism(
                    origin, t_s, w_s, n_s, lb, l_fwd,
                    w_lo - pad_w, w_hi + pad_w, z_sink, z_crown,
                    bevel=min(0.008, pad_w * 0.85, pad_h * 0.85),
                    mouth_chamfer=min(0.009, lb * 0.35),
                )
                cbvh = _mesh_bvh(*cand)
                if not _bvh_hits_any(cbvh, forbidden) and _bvh_hits_any(cbvh, vp_host_bvhs):
                    # Verify it genuinely engages the target strake(s).
                    target_names = {t['obj_name'] for t in cl}
                    t_bvhs = [ent for nm, ent in strake_bvhs if nm in target_names]
                    if _bvh_hits_any(cbvh, t_bvhs):
                        chosen_mesh = cand
                        chosen_back = lb
                        socket_zones.append((cbvh[0], cbvh[1]))
                        break
            if chosen_mesh is None:
                continue
            bronze_meshes.append(chosen_mesh)
            # Mark a vertical (transverse band) termination on +v or -v only after its socket mesh is accepted.
            tv_dot = t_s.dot(vp['v'])
            if abs(tv_dot) > 0.65:
                vp_vertical_sockets[vp_tag].add(-1 if tv_dot > 0 else 1)

            # Add 1 or 2 real 3D domed hex clamping bolts on the bronze socket crown.
            cuff_w = (w_hi + pad_w) - (w_lo - pad_w)
            s_bolt = 0.5 * (-chosen_back * 0.55 + l_fwd * 0.35)
            bolt_r = max(0.0035, min(0.013, cuff_w * 0.16, vp['rim_v'] * 0.34))
            bolt_h = max(0.003, min(0.011, pad_h * 1.05))
            w_mid = 0.5 * (w_lo + w_hi)
            if cuff_w >= max(0.060, vp['rim_v'] * 2.4):
                w_offs = (w_mid - cuff_w * 0.26, w_mid + cuff_w * 0.26)
            else:
                w_offs = (w_mid,)
            for wo in w_offs:
                bp = origin + t_s * s_bolt + w_s * wo + n_s * z_crown
                bolt_meshes.append(_hex_bolt(bp, n_s, bolt_r, bolt_h, bolt_h * 0.9))

            # If a wider dark-iron saddle (2-tier collar band) also meets this junction, emit a stepped iron skirt collar.
            if iron_terms and gold_terms:
                all_iron_pts = [v for t in iron_terms for v in t['end_ring']]
                ws_i = [(v - origin).dot(w_s) for v in all_iron_pts]
                hs_i = [(v - origin).dot(n_s) for v in all_iron_pts]
                iw_lo, iw_hi = min(ws_i), max(ws_i)
                ih_max = max(0.010, max(hs_i))
                ipad_w = max(0.006, min(0.016, (iw_hi - iw_lo) * 0.12))
                ipad_h = max(0.004, min(0.010, ih_max * 0.24))
                icand = _socket_prism(
                    origin, t_s, w_s, n_s, chosen_back * 0.92, l_fwd * 0.94,
                    iw_lo - ipad_w, iw_hi + ipad_w, z_sink, ih_max + ipad_h,
                    bevel=min(0.007, ipad_w * 0.8), mouth_chamfer=min(0.008, chosen_back * 0.32),
                )
                ibvh = _mesh_bvh(*icand)
                if not _bvh_hits_any(ibvh, forbidden) and _bvh_hits_any(ibvh, vp_host_bvhs):
                    base_meshes.append(icand)
                    socket_zones.append((ibvh[0], ibvh[1]))

        if bronze_meshes:
            _make_hull_obj(kit, vp_tag + '_strake_sockets', *_join_meshes(bronze_meshes), 'sun_bronze')
        if base_meshes:
            _make_hull_obj(kit, vp_tag + '_strake_socket_base', *_join_meshes(base_meshes), 'siron2')
        if bolt_meshes:
            _make_hull_obj(kit, vp_tag + '_strake_socket_bolts', *_join_meshes(bolt_meshes), 'sworn')

    return socket_zones, vp_vertical_sockets


def _tie_parallel_strakes(kit, viewports, vp_vertical_sockets, solids, obstacles):
    """Tie viewports cleanly to nearby parallel longitudinal bronze/gold strakes with twin bolted structural ribs."""
    if not viewports:
        return []

    strake_objs = [o for o in kit.coll.objects
                   if is_strake_object(o) and _mat_name(o) in ('sun_gold', 'sun_bronze', 'sbronze')
                   and len(o.data.polygons)]
    if not strake_objs:
        return []
    strake_surf = _surface(strake_objs)
    if strake_surf is None:
        return []

    forbidden = []
    for o_lo, o_hi, o_bvh, _, o_kind, _ in obstacles:
        if o_kind != 'viewport':
            forbidden.append((o_lo, o_hi, o_bvh))
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        if obj.name.endswith(('_amber_panes', '_reveal')):
            ent = _bvh_and_aabb(obj)
            if ent is not None:
                forbidden.append(ent)

    extra_zones = []
    for vp_tag, vp in viewports.items():
        p, u, v, n = vp['p'], vp['u'], vp['v'], vp['n']
        a, b, ru, rv, D, z0 = vp['a'], vp['b'], vp['rim_u'], vp['rim_v'], vp['depth'], vp['out_max']
        max_reach = min(0.24, max(0.055, (2.0 * b) * 3.6))
        rib_hw = max(0.005, min(ru * 0.34, a * 0.11))
        vp_host_objs = [kit.coll.objects[n_] for n_ in (vp_tag + '_forged_frame', vp_tag + '_bronze_trim')
                        if n_ in kit.coll.objects]
        vp_host_bvhs = [ent for o in vp_host_objs for ent in [_bvh_and_aabb(o)] if ent is not None]
        if not vp_host_bvhs:
            continue

        new_ribs = []
        new_bolts = []
        for sgn in (1, -1):
            if sgn in vp_vertical_sockets.get(vp_tag, set()):
                continue
            dv_start = sgn * (b + rv * 0.78)
            hits = []
            for cu in (-a * 0.52, a * 0.52):
                found = None
                steps = max(4, int(max_reach / 0.010))
                for k in range(1, steps + 1):
                    dv_test = dv_start + sgn * (max_reach * k / steps)
                    q_surf = p + u * cu + v * dv_test + n * (z0 + D * 0.45)
                    hp, hn, _, _ = strake_surf.ray_cast(q_surf + n * 0.18, -n)
                    if hp is not None and hn.dot(n) > 0.65:
                        dist_along_v = (hp - p).dot(v) * sgn - (b + rv * 0.96)
                        if 0.010 <= dist_along_v <= max_reach:
                            # Confirm continuous hull solid underneath the rib span.
                            mid_q = p + u * cu + v * (dv_start + sgn * dist_along_v * 0.5)
                            ms = solids.find_nearest(mid_q)
                            if ms[0] is not None and ms[3] < max(0.08, D * 2.0):
                                found = (cu, dv_test, hp, (hp - p).dot(n))
                                break
                if found is not None:
                    hits.append(found)
            if len(hits) != 2:
                continue
            # Ensure both symmetric ribs hit at nearly the same parallel distance.
            d0 = abs(hits[0][1] - dv_start)
            d1 = abs(hits[1][1] - dv_start)
            if abs(d0 - d1) > max(0.025, rv * 1.4):
                continue

            pair_ribs = []
            pair_bolts = []
            pair_zones = []
            pair_ok = True
            for cu, dv_hit, hp, h_strake in hits:
                v_a = sgn * (b + rv * 0.58)
                v_b = dv_hit + sgn * 0.012
                v0_, v1_ = sorted((v_a, v_b))
                z_top = max(z0 + D * 0.62, h_strake + max(0.004, D * 0.12))
                rib_mesh = _frame_box(
                    vp, cu - rib_hw, cu + rib_hw, v0_, v1_,
                    z0 - vp['sink_depth'] * 0.85, z_top,
                    bev_u=rib_hw * 0.30, bev_v=rib_hw * 0.25,
                )
                rbvh = _mesh_bvh(*rib_mesh)
                if _bvh_hits_any(rbvh, forbidden) or not _bvh_hits_any(rbvh, vp_host_bvhs):
                    pair_ok = False
                    break
                if not rbvh[2].overlap(strake_surf):
                    pair_ok = False
                    break
                pair_ribs.append(rib_mesh)
                pair_zones.append((rbvh[0], rbvh[1]))
                bp = p + u * cu + v * (dv_hit + sgn * 0.002) + n * z_top
                br = max(0.0032, min(0.011, rib_hw * 0.68))
                pair_bolts.append(_hex_bolt(bp, n, br, br * 0.85, br * 0.80))
            if pair_ok:
                new_ribs.extend(pair_ribs)
                new_bolts.extend(pair_bolts)
                extra_zones.extend(pair_zones)

        if new_ribs:
            sock_name = vp_tag + '_strake_sockets'
            if sock_name in kit.coll.objects:
                ob = kit.coll.objects[sock_name]
                mw = ob.matrix_world
                ev = [tuple(mw @ q.co) for q in ob.data.vertices]
                ef = [tuple(poly.vertices) for poly in ob.data.polygons]
                nv, nf = _join_meshes([(ev, ef)] + new_ribs)
                _replace_object_mesh(ob, nv, nf)
            else:
                _make_hull_obj(kit, sock_name, *_join_meshes(new_ribs), 'sun_bronze')
        if new_bolts:
            bolt_name = vp_tag + '_strake_socket_bolts'
            if bolt_name in kit.coll.objects:
                ob = kit.coll.objects[bolt_name]
                mw = ob.matrix_world
                ev = [tuple(mw @ q.co) for q in ob.data.vertices]
                ef = [tuple(poly.vertices) for poly in ob.data.polygons]
                nv, nf = _join_meshes([(ev, ef)] + new_bolts)
                _replace_object_mesh(ob, nv, nf)
            else:
                _make_hull_obj(kit, bolt_name, *_join_meshes(new_bolts), 'sworn')

    return extra_zones


def _local_surface(objects, zones, pad=0.06):
    """Build a compact BVH of only the hull polygons overlapping any cut zone."""
    if not zones:
        return None
    vertices, faces = [], []
    for obj in objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        mw = obj.matrix_world
        wverts = [mw @ v.co for v in obj.data.vertices]
        olo = Vector((min(v.x for v in wverts), min(v.y for v in wverts), min(v.z for v in wverts)))
        ohi = Vector((max(v.x for v in wverts), max(v.y for v in wverts), max(v.z for v in wverts)))
        near_z = [z for z in zones if _aabb_overlap(olo, ohi, z[0], z[1], pad)]
        if not near_z:
            continue
        remap = {}
        for p in obj.data.polygons:
            pvs = [wverts[i] for i in p.vertices]
            plo = Vector((min(v.x for v in pvs), min(v.y for v in pvs), min(v.z for v in pvs)))
            phi = Vector((max(v.x for v in pvs), max(v.y for v in pvs), max(v.z for v in pvs)))
            if any(_aabb_overlap(plo, phi, z[0], z[1], pad) for z in near_z):
                face = []
                for idx in p.vertices:
                    ni = remap.get(idx)
                    if ni is None:
                        ni = len(vertices)
                        remap[idx] = ni
                        vertices.append(wverts[idx])
                    face.append(ni)
                faces.append(tuple(face))
    return BVHTree.FromPolygons(vertices, faces) if faces else None


def _clean_rivets(kit, obstacles, clearance, cut_zones):
    """Remove any rivet stud overlapping/encroaching on details, sockets, or left floating on a cut strake span."""
    host_objs = [o for o in kit.coll.objects
                 if o.type == 'MESH' and o.get('role') == 'hull'
                 and '_rivets' not in o.name and len(o.data.polygons)]
    host_surf = _local_surface(host_objs, cut_zones, pad=max(0.05, clearance * 1.5))
    rivet_pad = clearance * 0.85
    cut_pad = max(0.03, clearance)

    # Also clear rivets colliding with newly built strake sockets and Hearth gallery track rails.
    extra_obs = []
    for o in kit.coll.objects:
        if o.type != 'MESH' or not len(o.data.polygons):
            continue
        if o.name.endswith(('_strake_sockets', '_strake_socket_base', '_strake_socket_bolts', '_gallery_rail')):
            ent = _bvh_and_aabb(o)
            if ent is not None:
                extra_obs.append((ent[0], ent[1], ent[2], max(0.008, clearance * 0.45), 'socket', None))
    all_obs = list(obstacles) + extra_obs

    for obj in list(kit.coll.objects):
        if (obj.type != 'MESH' or obj.get('role') != 'hull'
                or '_rivets' not in obj.name or obj.name.startswith('sun_crest_')
                or not len(obj.data.polygons)):
            continue
        mw = obj.matrix_world
        verts = [mw @ v.co for v in obj.data.vertices]
        faces = [tuple(p.vertices) for p in obj.data.polygons]
        obj_lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
        obj_hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
        near_obs = [o for o in all_obs if _aabb_overlap(obj_lo, obj_hi, o[0], o[1], o[3] + 0.02)]
        near_cuts = [cb for cb in cut_zones if _aabb_overlap(obj_lo, obj_hi, cb[0], cb[1], cut_pad)]
        if not near_obs and not near_cuts:
            continue
        islands = _mesh_islands(verts, faces)
        kept = []
        changed = False
        for isl_faces in islands:
            used = sorted({v for f in isl_faces for v in f})
            pts = [verts[v] for v in used]
            ilo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
            ihi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
            cen = sum(pts, Vector()) / len(pts)

            drop = False
            ibvh = None
            for o_lo, o_hi, o_bvh, o_clear, o_kind, _ in near_obs:
                pad = max(0.014, o_clear * 1.2) if o_kind in ('viewport', 'socket') else max(rivet_pad, o_clear * 0.85)
                if not _aabb_overlap(ilo, ihi, o_lo, o_hi, pad):
                    continue
                if any(o_bvh.find_nearest(p)[3] < pad for p in (cen, *pts)):
                    drop = True
                    break
                if _aabb_overlap(ilo, ihi, o_lo, o_hi, 0.002):
                    if ibvh is None:
                        remap_chk = {v: idx for idx, v in enumerate(used)}
                        ibvh = BVHTree.FromPolygons(pts, [tuple(remap_chk[v] for v in f) for f in isl_faces])
                    if ibvh.overlap(o_bvh):
                        drop = True
                        break
            if not drop and host_surf is not None and any(_aabb_overlap(ilo, ihi, cb[0], cb[1], cut_pad) for cb in near_cuts):
                # Seated studs sink into their host surface; any stud left floating after a strake cut has no overlap.
                if ibvh is None:
                    remap_chk = {v: idx for idx, v in enumerate(used)}
                    ibvh = BVHTree.FromPolygons(pts, [tuple(remap_chk[v] for v in f) for f in isl_faces])
                if not ibvh.overlap(host_surf):
                    drop = True
            if drop:
                changed = True
            else:
                remap = {v: idx for idx, v in enumerate(used)}
                kept.append(([tuple(verts[v]) for v in used], [tuple(remap[v] for v in f) for f in isl_faces]))
        if changed:
            new_v, new_f = _join_meshes(kept)
            _replace_object_mesh(obj, new_v, new_f)


def _transverse_band_stations(kit):
    """Detect x-centers and half-widths of transverse hull collar/clean bands so flank viewports align symmetrically."""
    bands = []
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or obj.get('role') != 'hull' or not len(obj.data.polygons):
            continue
        if not re.search(r'(?:_band\d+_|_collar_(?:bow|stern)_)', obj.name):
            continue
        if '_rivets' in obj.name:
            continue
        mw = obj.matrix_world
        ws = [mw @ v.co for v in obj.data.vertices]
        if not ws:
            continue
        x_lo, x_hi = min(v.x for v in ws), max(v.x for v in ws)
        y_span = max(v.y for v in ws) - min(v.y for v in ws)
        x_span = x_hi - x_lo
        if x_span < 0.04 or x_span > kit.length * 0.08 or y_span < x_span * 1.5:
            continue
        xc = 0.5 * (x_lo + x_hi)
        hw = 0.5 * x_span
        merged = False
        for idx, (bx, bhw) in enumerate(bands):
            if abs(bx - xc) < max(hw, bhw) * 0.8:
                bands[idx] = (0.5 * (bx + xc), max(bhw, hw))
                merged = True
                break
        if not merged:
            bands.append((xc, hw))
    return bands


def _break_strakes_around_details(kit, solids, viewports):
    """Break bronze/gold strakes around clearance details with chamfered end-caps, and lock strakes meeting
    armored flank viewports flush into bolted forged-bronze junction socket collars."""
    clearance = max(0.012, min(0.052, kit.length * 0.0028))
    vp_pad = max(0.003, min(0.006, kit.length * 0.00038))
    obstacles = _detail_obstacles(kit, clearance, vp_pad)
    if not obstacles:
        return
    cut_zones = []
    terminations = []
    for obj in list(kit.coll.objects):
        if is_strake_object(obj):
            cz, tm = _clip_strake_object(obj, obstacles, solids, clearance, kit.length, siron_saddles_only=False)
            cut_zones.extend(cz)
            terminations.extend(tm)
        elif obj.type == 'MESH' and obj.get('role') == 'hull' and '_plates_siron2' in obj.name:
            cz, tm = _clip_strake_object(obj, obstacles, solids, clearance, kit.length, siron_saddles_only=True)
            cut_zones.extend(cz)
            terminations.extend(tm)
    terminations.extend(_collect_adjacent_strake_terminations(kit, viewports, terminations, solids))
    sock_zones, vp_vert = _build_strake_viewport_sockets(kit, viewports, terminations, solids, obstacles)
    tie_zones = _tie_parallel_strakes(kit, viewports, vp_vert, solids, obstacles)
    cut_zones.extend(sock_zones)
    cut_zones.extend(tie_zones)
    _clean_rivets(kit, obstacles, clearance, cut_zones)


def dress(kit):
    skin_objs = [o for o in kit.coll.objects if o.type == 'MESH' and o.get('role') == 'hull']
    strake_set = {o for o in skin_objs if is_strake_object(o)}
    iron_objs = [o for o in skin_objs if o not in strake_set and not any(t in o.name for t in ('_rivets', '_rivets_'))]
    solids = _surface([o for o in iron_objs if '_plates_' not in o.name])
    iron_skin = _surface(iron_objs)
    length = kit.length
    anchors = _anchor_points(kit)
    fittings = _fitting_bvhs(kit)
    trans_bands = _transverse_band_stations(kit)

    crest_centre, crest_r = _crest(kit, solids, iron_skin, length)
    every = _surface([o for o in kit.coll.objects if o.type == 'MESH' and o.get('role') != 'interior' and 'rivet' not in o.name])
    _sun_plaque(kit, solids, iron_skin, length, crest_centre, crest_r, every)

    # Spaced symmetric armored warm-amber viewport galleries along both hull flanks.
    # Snap symmetrically onto nearby transverse structural bands so bands lock into the viewport as a keystone,
    # rather than grazing off-center, while staying clear of weapon ports, hatches, vents, slits, lamps, and anchors.
    sides = ((1, 'P'), (-1, 'S'))
    viewports = {}
    count = 0
    vp_w, vp_h = length * .020, length * .0045
    vp_half_span = vp_w * 0.5 + vp_h * 0.44 * 1.15
    for i, fraction in enumerate((.18, .26, .34, .42, .52, .60, .72, .82, .89)):
        if kit.code == 'voidsworn_V18' and .32 <= fraction <= .68:
            continue
        x_nom = length * (.5 - fraction)
        cand_xs = []
        for bx, bhw in trans_bands:
            if abs(x_nom - bx) <= bhw + vp_half_span + 0.08:
                cand_xs.append(bx)
        for shift in (0., .023, -.023):
            x_sh = length * (.5 - fraction + shift)
            if all(abs(x_sh - prev) > 1e-4 for prev in cand_xs):
                cand_xs.append(x_sh)
        for x in cand_xs:
            top = solids.ray_cast(Vector((x, length * .034, length)), Vector((0, 0, -1)))[0]
            if top is None:
                continue
            for level in (.49, .31, .66, .12, -.16):
                fits = [_fit_row(kit, solids, iron_skin, x, top.z * level, side, vp_w, vp_h,
                                 anchors=anchors, fitting_bvhs=fittings)
                        for side, _ in sides]
                if all(fits):
                    for (_, suffix), fit in zip(sides, fits):
                        tag = f'sun_flank_{suffix}{i}'
                        viewports[tag] = _lens_row(kit, fit, 3, tag)
                    count += 1
                    break
            else:
                continue
            break
    if count < 2:
        raise ValueError(f'{kit.code}: fewer than two clear pairs of flank window clusters')

    if kit.code == 'voidsworn_V18':
        _hearth_hangar_signature(kit)

    # Break strakes cleanly with chamfered end-caps around portbezels/fittings/crest, and integrate strakes
    # meeting flank viewports straight into bolted forged-bronze junction socket collars & parallel tie-ribs.
    _break_strakes_around_details(kit, solids, viewports)

    _apply_preview_pbr()

    if kit.code == 'voidsworn_V17':
        kit.change('Five forged-gold-capped stern spires with amber crown lights above a large dorsal bronze sun crest.',
                   'Hammer reads at battle distance as a five-tooth crowned battleship (R548, SW-A + SW-B).')
    if kit.code == 'voidsworn_V18':
        kit.change('Forged bronze and gold hangar lintel with continuous dark-iron gallery track rails and eleven deeply recessed armored approach lamp cages a side.',
                   'Hearth reads at battle distance and up close by its framed, armored amber-lit broadside hangar (R548, SW-A + SW-B).')
