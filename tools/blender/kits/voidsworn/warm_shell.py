"""R548 (issue 2910): fit the Sunward warm identity crest, flank windows, and signature ship trim to the finished hull."""

from math import cos, sin, tau
import re

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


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


def _apply_preview_pbr():
    """Set schematic metallic/roughness values so CPU viewport/material previews distinguish bronze from gold."""
    specs = {
        'sun_bronze': (0.88, 0.41),
        'sun_gold': (0.92, 0.26),
        'sbronze': (0.86, 0.34),
    }
    for name, (metal, rough) in specs.items():
        mat = bpy.data.materials.get(name)
        if mat and mat.use_nodes:
            bsdf = mat.node_tree.nodes.get('Principled BSDF')
            if bsdf:
                bsdf.inputs['Metallic'].default_value = metal
                bsdf.inputs['Roughness'].default_value = rough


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

    def plan():
        for scale in (1., .84, .68, .53, .42):
            r = length * size * scale
            stations = (.50, .45, .40, .56, .34, .61, .26, .68, .22, .30, .72, .18, .78)
            for fraction in (*stations, *(i / 100 for i in range(9, 94, 2))):
                x = length * (.5 - fraction)
                if any(abs(s - x) < r * 1.06 for s in seams):
                    continue
                # Prefer the centreline. Use the first solid deck patch wide enough
                # that the badge does not straddle a weapon mount or break seam.
                for offset in (0., .034, -.034, .057, -.057, .085, -.085, .10, -.10):
                    y = offset * length
                    centre, normal, _, _ = solids.ray_cast(Vector((x, y, height)), down)
                    if centre is None or normal.z < .65:
                        continue
                    if any((centre - p).length < d + r for p, d in kit.keepouts):
                        continue

                    def plane(u, v):
                        return centre.z - ((u - x) * normal.x + (v - y) * normal.y) / normal.z

                    footprint = [(x + r * f * cos(t), y + r * f * sin(t))
                                 for f in (.52, 1.) for t in (i * tau / 16 for i in range(16))]
                    seats = [hit(solids, u, v) for u, v in footprint]
                    if any(p is None or abs(p.z - plane(p.x, p.y)) > .26 * r for p in seats):
                        continue
                    actual = [hit(skin, u, v) for u, v in [(x, y), *footprint]]
                    if any(p is None for p in actual):
                        continue
                    top = max(p.z - plane(p.x, p.y) for p in actual)
                    if top - min(p.z - plane(p.x, p.y) for p in seats) < max(.42 * r, .012 * length):
                        return centre, normal.normalized(), r, top, plane
        raise ValueError(f'{kit.code}: no clear dorsal seat for the Sunward crest')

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


def _fit_row(kit, solids, iron_skin, x, z, side, width, height, anchors=(), fitting_bvhs=()):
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
    rim = height * .24
    depth = height * .58
    a, b = width / 2, height / 2
    if any((p - o).length < r + a for o, r in kit.keepouts):
        return None
    if any((p - q).length < a + height * 2.5 for q in anchors):
        return None

    # Verify the full window footprint is clear of existing fittings (hatches, vents, slits, lamps, guns, thrusters).
    fit_pad = max(0.030, kit.length * 0.0022)
    sample_pts = [p + u * (fx * (a + rim)) + v * (fz * (b + rim))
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

    # Sample iron armor along -n across the whole window footprint so amber panes never get pierced by a plate lip.
    ray_reach = max(depth * 25.0, 0.60)
    iron_hits = [iron_skin.ray_cast(q + n * ray_reach, -n)[0] for q in sample_pts]
    if any(q is None for q in iron_hits):
        return None
    offsets = [(q - p).dot(n) for q in iron_hits]
    out_min, out_max = min(offsets), max(offsets)
    if out_max - out_min > max(depth * 1.15, 0.025):
        return None

    def profile(ha, hb, out, seat=False):
        points = [p + u * dx + v * dz + n * out
                  for dx, dz in ((-ha, -hb), (ha, -hb), (ha, hb), (-ha, hb))]
        if seat:
            hits = [hit(solids, q.x, q.z)[0] for q in points]
            if any(q is None for q in hits):
                hits = [hit(iron_skin, q.x, q.z)[0] for q in points]
            if any(q is None for q in hits) or any(abs((q - p).dot(n)) > max(depth * 1.6, 0.08) for q in hits):
                return None
            # Sink deeply into the solid hull so contact_check records a clean join.
            points = [q - n * max(depth * .85, .022) for q in hits]
        return points if side < 0 else points[::-1]

    base = profile(a + rim, b + rim, 0, seat=True)
    if base is None:
        return None
    pane_v, pane_f = _loft([profile(a, b, out_max + depth * .38), profile(a, b, out_max + depth * 1.16)])
    if BVHTree.FromPolygons([Vector(v) for v in pane_v], pane_f).overlap(iron_skin):
        return None
    return base, profile, a, b, rim, depth, u, out_max


def _lens_row(kit, fit, panes, tag):
    base, profile, a, b, rim, depth, u, out_max = fit
    front_z = out_max + depth
    housing = _loft([base, profile(a + rim * .6, b + rim * .6, front_z)])
    kit._obj(tag + '_forged_frame', *housing, 'siron2', grp='hull')
    pitch = 2 * a / panes
    lens_vertices, lens_faces = [], []
    for i in range(panes):
        offset = (i + .5) * pitch - a
        # Seat panes cleanly above out_max (zero iron plate bleed-through) and sunk inside the forged housing.
        shape = _loft([[q + u * offset for q in profile(pitch * .38, b, front)]
                       for front in (out_max + depth * .38, out_max + depth * 1.16)])
        lens_faces.extend(tuple(j + len(lens_vertices) for j in f) for f in shape[1])
        lens_vertices.extend(shape[0])
    ob = kit._obj(tag + '_amber_panes', lens_vertices, lens_faces, 'sun_window', grp='hull')
    ob['emissive_zone'] = 'sun_window'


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
    """Hearth V18_51 signature (SW-A + SW-B): forged bronze/gold lintel & jamb brow framing the open hangar, plus 11 amber approach lamps per side."""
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
        _slab_on_box(
            kit, lintel_obj, side,
            x_span=(0.025, 0.975), z_span=(0.74, 0.98),
            sink=0.035, proud=0.028, bevel=0.012,
            mat='sun_gold', name=f'sun_lintel_{suffix}_gold',
        )
        for j_idx in (1, 2):
            jamb_obj = kit.coll.objects[f'{kit.code}_jamb_{suffix}{j_idx}']
            _slab_on_box(
                kit, jamb_obj, side,
                x_span=(0.14, 0.86), z_span=(0.06, 0.95),
                sink=0.055, proud=0.058, bevel=0.025,
                mat='sun_bronze', name=f'sun_jamb_{suffix}{j_idx}_bronze',
            )
        lintel_surf = _surface([lintel_obj])
        for i in range(11):
            x = length * (.12 - .024 * i)
            fit = _fit_row(kit, lintel_surf, lintel_surf, x, .700, side, .19, .056)
            if not fit:
                raise ValueError(f'{kit.code}: flight lamp {suffix}{i} is not seated on the hangar lintel')
            _lens_row(kit, fit, 1, f'sun_flight_{suffix}{i}')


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


def _ring_blocked(ring, obstacles, extra_pad):
    p = len(ring)
    lo = Vector((min(v.x for v in ring), min(v.y for v in ring), min(v.z for v in ring)))
    hi = Vector((max(v.x for v in ring), max(v.y for v in ring), max(v.z for v in ring)))
    cen = sum(ring, Vector()) / p
    test_pts = list(ring) + [ring[j].lerp(ring[(j + 1) % p], 0.5) for j in range(p)] + [cen]
    for o_lo, o_hi, o_bvh, o_clear in obstacles:
        pad = o_clear + extra_pad
        if not _aabb_overlap(lo, hi, o_lo, o_hi, pad):
            continue
        for pt in test_pts:
            if (o_lo.x - pad <= pt.x <= o_hi.x + pad
                    and o_lo.y - pad <= pt.y <= o_hi.y + pad
                    and o_lo.z - pad <= pt.z <= o_hi.z + pad):
                near = o_bvh.find_nearest(pt)
                if near[0] is not None and near[3] < pad:
                    return True
    return False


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
    """Split a swept strake around obstacles, capping every cut end with a real 3D chamfered end-cap."""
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
    blocked = [_ring_blocked(r, obstacles, extra_pad) for r in sub_rings]
    # Also test segment midpoints so no thin obstacle slips between sample stations.
    for i in range(len(sub_s) - 1):
        if not blocked[i] and not blocked[i + 1]:
            mid_r = sample_at(0.5 * (sub_s[i] + sub_s[i + 1]))
            if _ring_blocked(mid_r, obstacles, extra_pad):
                blocked[i] = True
                blocked[i + 1] = True

    if not any(blocked):
        return None  # unchanged

    runs = []
    i = 0
    n_s = len(sub_s)
    while i < n_s:
        if blocked[i]:
            i += 1
            continue
        j = i
        while j + 1 < n_s and not blocked[j + 1]:
            j += 1
        s_a, s_b = sub_s[i], sub_s[j]
        run_len = s_b - s_a
        if run_len >= min_run:
            cut_start = i > 0
            cut_end = j < n_s - 1

            def ring_height(rg):
                c0 = sum(rg, Vector()) / p
                nr = solids.find_nearest(c0)
                if nr[0] is None:
                    return 0.03
                hs = [(v - nr[0]).dot(nr[1].normalized()) for v in rg]
                return max(0.012, max(hs) - min(hs))

            ch_start = min(max(ring_height(sub_rings[i]) * 1.15, clearance * 0.65), run_len * 0.28) if cut_start else 0.0
            ch_end = min(max(ring_height(sub_rings[j]) * 1.15, clearance * 0.65), run_len * 0.28) if cut_end else 0.0
            if ch_start + ch_end > run_len * 0.65:
                scale_ch = (run_len * 0.65) / max(ch_start + ch_end, 1e-6)
                ch_start *= scale_ch
                ch_end *= scale_ch

            # Assemble stations along this surviving run with crisp chamfer shoulders at cut ends.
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
            if cut_start:
                run_rings[0] = _chamfer_end_ring(run_rings[0], solids)
                locked_idx.add(0)
                if len(run_rings) > 1:
                    locked_idx.add(1)
            if cut_end:
                run_rings[-1] = _chamfer_end_ring(run_rings[-1], solids)
                locked_idx.add(len(run_rings) - 1)
                if len(run_rings) > 1:
                    locked_idx.add(len(run_rings) - 2)
            run_rings = _simplify_rings(run_rings, locked_idx)
            if len(run_rings) >= 2:
                runs.append(run_rings)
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


def _detail_obstacles(kit, clearance):
    """Build BVH obstacle list for all windows, lights, port bezels, fin lights, hatches, vents, turrets, and crest."""
    obstacles = []
    for obj in kit.coll.objects:
        if obj.type != 'MESH' or not len(obj.data.polygons):
            continue
        name = obj.name
        mat = _mat_name(obj)
        pk = obj.get('part_kind', '')
        is_crest = name.startswith('sun_crest_')
        is_window = name.startswith(('sun_flank_', 'sun_flight_')) or mat in ('sun_window', 'glow', 'frost')
        is_fin = is_fin_light(obj)
        is_fitting = pk in ('slit', 'lamp', 'hatch', 'hatchbox', 'vent', 'gun', 'thruster') or is_port_bezel(obj)
        if not (is_crest or is_window or is_fin or is_fitting):
            continue
        entry = _bvh_and_aabb(obj)
        if entry is None:
            continue
        lo, hi, bvh = entry
        pad = clearance * (1.10 if is_crest else 1.0)
        obstacles.append((lo, hi, bvh, pad))
    return obstacles


def _clip_strake_object(obj, obstacles, solids, clearance, length, *, siron_saddles_only=False):
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    if not verts or not faces:
        return []

    obj_lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    obj_hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    max_pad = max((o[3] for o in obstacles), default=clearance) + 0.025
    near_obs = [o for o in obstacles if _aabb_overlap(obj_lo, obj_hi, o[0], o[1], max_pad)]
    if not near_obs:
        return []

    mat = _mat_name(obj)
    # Give gold top straps a slight extra step-back over dark iron saddles for a double-stepped forged end-cap.
    extra_pad = min(0.014, clearance * 0.32) if (mat == 'sun_gold' and '_band' in obj.name and '_cap' in obj.name) else 0.0
    step_size = max(0.005, min(0.018, length * 0.0012))
    min_run = max(0.045, min(0.14, length * 0.007))

    islands = _mesh_islands(verts, faces)
    changed = False
    cut_zones = []
    out_meshes = []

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
                for o_lo, o_hi, _, o_clear in hit_obs:
                    pad_v = Vector((o_clear + zone_pad,) * 3)
                    # Intersect padded obstacle zone with the cut strake island AABB.
                    z_lo = Vector((max(ilo.x, o_lo.x - pad_v.x), max(ilo.y, o_lo.y - pad_v.y), max(ilo.z, o_lo.z - pad_v.z)))
                    z_hi = Vector((min(ihi.x, o_hi.x + pad_v.x), min(ihi.y, o_hi.y + pad_v.y), min(ihi.z, o_hi.z + pad_v.z)))
                    if z_lo.x <= z_hi.x and z_lo.y <= z_hi.y and z_lo.z <= z_hi.z:
                        cut_zones.append((z_lo, z_hi))
                for run_rings in split:
                    mv, mf = _rings_to_mesh(run_rings)
                    # Final safety check against obstacle BVHs in case a tight corner grazed clearance.
                    rbvh = BVHTree.FromPolygons([Vector(v) for v in mv], mf)
                    if not any(rbvh.overlap(o[2]) for o in hit_obs):
                        out_meshes.append((mv, mf))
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
    return cut_zones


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
    """Remove any rivet stud overlapping/encroaching on details or left floating on a cut strake span."""
    host_objs = [o for o in kit.coll.objects
                 if o.type == 'MESH' and o.get('role') == 'hull'
                 and '_rivets' not in o.name and len(o.data.polygons)]
    host_surf = _local_surface(host_objs, cut_zones, pad=max(0.05, clearance * 1.5))
    rivet_pad = clearance * 0.85
    cut_pad = max(0.03, clearance)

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
        near_obs = [o for o in obstacles if _aabb_overlap(obj_lo, obj_hi, o[0], o[1], o[3] + 0.02)]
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
            for o_lo, o_hi, o_bvh, o_clear in near_obs:
                pad = max(rivet_pad, o_clear * 0.85)
                if not _aabb_overlap(ilo, ihi, o_lo, o_hi, pad):
                    continue
                if any(o_bvh.find_nearest(p)[3] < pad for p in (cen, *pts)):
                    drop = True
                    break
            if not drop and host_surf is not None and any(_aabb_overlap(ilo, ihi, cb[0], cb[1], cut_pad) for cb in near_cuts):
                # Seated studs sink into their host surface; any stud left floating after a strake cut has no overlap.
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


def _break_strakes_around_details(kit, solids):
    """Break every transverse/longitudinal bronze strake cleanly with chamfered end-caps around all hull details."""
    clearance = max(0.012, min(0.052, kit.length * 0.0028))
    obstacles = _detail_obstacles(kit, clearance)
    if not obstacles:
        return
    cut_zones = []
    for obj in list(kit.coll.objects):
        if is_strake_object(obj):
            cut_zones.extend(_clip_strake_object(obj, obstacles, solids, clearance, kit.length, siron_saddles_only=False))
        elif obj.type == 'MESH' and obj.get('role') == 'hull' and '_plates_siron2' in obj.name:
            cut_zones.extend(_clip_strake_object(obj, obstacles, solids, clearance, kit.length, siron_saddles_only=True))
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

    _crest(kit, solids, iron_skin, length)

    # Spaced symmetric warm amber window clusters along both hull flanks.
    # Stay clear of weapon ports, hatches, vents, slits, lamps, and breach/boarding anchors.
    sides = ((1, 'P'), (-1, 'S'))
    count = 0
    for i, fraction in enumerate((.18, .26, .34, .42, .52, .60, .72, .82, .89)):
        if kit.code == 'voidsworn_V18' and .32 <= fraction <= .68:
            continue
        for shift in (0., .023, -.023):
            x = length * (.5 - fraction + shift)
            top = solids.ray_cast(Vector((x, length * .034, length)), Vector((0, 0, -1)))[0]
            if top is None:
                continue
            for level in (.49, .31, .66, .12, -.16):
                fits = [_fit_row(kit, solids, iron_skin, x, top.z * level, side, length * .020, length * .0045,
                                 anchors=anchors, fitting_bvhs=fittings)
                        for side, _ in sides]
                if all(fits):
                    for (_, suffix), fit in zip(sides, fits):
                        _lens_row(kit, fit, 3, f'sun_flank_{suffix}{i}')
                    count += 1
                    break
            else:
                continue
            break
    if count < 2:
        raise ValueError(f'{kit.code}: fewer than two clear pairs of flank window clusters')

    if kit.code == 'voidsworn_V18':
        _hearth_hangar_signature(kit)

    # Break every transverse and longitudinal bronze strake band cleanly with chamfered end-caps around
    # all hull windows, lights, hatches, vents, turret collars, and the dorsal sunburst medallion.
    _break_strakes_around_details(kit, solids)

    _apply_preview_pbr()

    if kit.code == 'voidsworn_V17':
        kit.change('Five forged-gold-capped stern spires with amber crown lights above a large dorsal bronze sun crest.',
                   'Hammer reads at battle distance as a five-tooth crowned battleship (R548, SW-A + SW-B).')
    if kit.code == 'voidsworn_V18':
        kit.change('Forged bronze and gold hangar lintel framing the dark flight bay with eleven amber approach lights a side.',
                   'Hearth reads at battle distance by its framed, amber-lit broadside hangar (R548, SW-A + SW-B).')
