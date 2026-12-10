"""R548 (issue 2910): fit the Sunward warm identity crest, flank windows, and signature ship trim to the finished hull."""

from math import cos, sin, tau

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree


def _surface(objects):
    vertices, faces = [], []
    for obj in objects:
        offset = len(vertices)
        vertices.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
        faces.extend(tuple(offset + i for i in p.vertices) for p in obj.data.polygons)
    return BVHTree.FromPolygons(vertices, faces)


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
                if any(abs(s - x) < r for s in seams):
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
                        return centre, r, top, plane
        raise ValueError(f'{kit.code}: no clear dorsal seat for the Sunward crest')

    centre, r, top, plane = plan()

    def ring(count, radius, z, alternate=None):
        points = []
        for i in range(count):
            t = i * tau / count
            reach = radius if alternate is None or i % 2 == 0 else alternate
            x, y = centre.x + reach * cos(t), centre.y + reach * sin(t)
            if z is None:
                # Sink the base below the underlying solid so the relief joins cleanly (0 contact failures).
                p_sol = hit(solids, x, y)
                pz = (p_sol.z if p_sol is not None else plane(x, y)) - .035 * r
            else:
                pz = plane(x, y) + top + z * r
            points.append((x, y, pz))
        return points

    # Alternating radii build eight forged sun rays. The lower seat sinks into the
    # underlying armour; the upper rings bevel cleanly into the gold bezel and bronze dome.
    star = _loft([ring(16, r, None, r * .47),
                  ring(16, r, .032, r * .47),
                  ring(16, r * .92, .072, r * .44)])
    kit._obj('sun_crest_rays', *star, 'sun_bronze', grp='hull')
    # Sink bezel into rays (0.020 < 0.072) and dome into bezel (0.065 < 0.128) for solid joins.
    rim = _loft([ring(32, .45 * r, .020), ring(32, .45 * r, .105), ring(32, .40 * r, .128)])
    kit._obj('sun_crest_bezel', *rim, 'sun_gold', grp='hull')
    dome = _loft([ring(32, r * radius, z) for radius, z in
                  ((.39, .065), (.39, .145), (.34, .190), (.25, .230), (.13, .256), (.035, .266))])
    kit._obj('sun_crest_domed_disc', *dome, 'sun_bronze', grp='hull', smooth=True)
    kit.change('Eight forged bronze sun rays under a domed disc and gold bezel.', 'Sunward identity from SW-B (R548).')


def _anchor_points(kit):
    pts = []
    for entry in getattr(kit, 'points', ()):
        if isinstance(entry, dict) and 'pos' in entry:
            pts.append(Vector(entry['pos']))
    return pts


def _fit_row(kit, surface, x, z, side, width, height, anchors=()):
    scan = Vector((0, -side, 0))
    span = kit.length

    def hit(x_, z_):
        return surface.ray_cast(Vector((x_, side * span, z_)), scan)

    p, n, _, _ = hit(x, z)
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

    def profile(ha, hb, out, seat=False):
        points = [p + u * dx + v * dz + n * out
                  for dx, dz in ((-ha, -hb), (ha, -hb), (ha, hb), (-ha, hb))]
        if seat:
            hits = [hit(q.x, q.z)[0] for q in points]
            if any(q is None for q in hits) or any(abs((q - p).dot(n)) > depth * 1.15 for q in hits):
                return None
            # Sink deeply into the skin/solid so contact_check records a clean join.
            points = [q - n * max(depth * .70, .016) for q in hits]
        return points if side < 0 else points[::-1]

    base = profile(a + rim, b + rim, 0, seat=True)
    if base is None:
        return None
    return base, profile, a, b, rim, depth, u


def _lens_row(kit, fit, panes, tag):
    base, profile, a, b, rim, depth, u = fit
    housing = _loft([base, profile(a + rim * .6, b + rim * .6, depth)])
    kit._obj(tag + '_forged_frame', *housing, 'siron2', grp='hull')
    pitch = 2 * a / panes
    lens_vertices, lens_faces = [], []
    for i in range(panes):
        offset = (i + .5) * pitch - a
        # Sink pane backs cleanly inside the forged housing (0.35 * depth) so panes never float.
        shape = _loft([[q + u * offset for q in profile(pitch * .38, b, front)]
                       for front in (depth * .35, depth * 1.14)])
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
    # Section profile in (z, out) along each x station: sunken back -> bevelled proud face.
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
        # Sculpted bronze hangar lintel spanning the full brow, plus burnished gold top moulding.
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
        # Matching bronze pilaster trim on both hangar jambs, clear of the open flight lane.
        for j_idx in (1, 2):
            jamb_obj = kit.coll.objects[f'{kit.code}_jamb_{suffix}{j_idx}']
            _slab_on_box(
                kit, jamb_obj, side,
                x_span=(0.14, 0.86), z_span=(0.06, 0.95),
                sink=0.055, proud=0.058, bevel=0.025,
                mat='sun_bronze', name=f'sun_jamb_{suffix}{j_idx}_bronze',
            )
        # Eleven recessed warm amber approach lamps seated cleanly into the bronze lintel face,
        # below the gold brow moulding and completely clear of the launch lane.
        lintel_surf = _surface([lintel_obj])
        for i in range(11):
            x = length * (.12 - .024 * i)
            fit = _fit_row(kit, lintel_surf, x, .700, side, .19, .056)
            if not fit:
                raise ValueError(f'{kit.code}: flight lamp {suffix}{i} is not seated on the hangar lintel')
            _lens_row(kit, fit, 1, f'sun_flight_{suffix}{i}')


def dress(kit):
    skin_objs = [o for o in kit.coll.objects if o.type == 'MESH' and o.get('role') == 'hull']
    solids = _surface([o for o in skin_objs if not any(t in o.name for t in ('_plates_', '_rivets', '_rivets_'))])
    skin = _surface(skin_objs)
    length = kit.length
    anchors = _anchor_points(kit)
    _crest(kit, solids, skin, length)

    # Spaced symmetric warm amber window clusters along both hull flanks.
    # Stay clear of weapon ports, hatches, and breach/boarding anchors.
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
                fits = [_fit_row(kit, skin, x, top.z * level, side, length * .020, length * .0045, anchors=anchors)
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

    _apply_preview_pbr()

    if kit.code == 'voidsworn_V17':
        kit.change('Five forged-gold-capped stern spires with amber crown lights above a large dorsal bronze sun crest.',
                   'Hammer reads at battle distance as a five-tooth crowned battleship (R548, SW-A + SW-B).')
    if kit.code == 'voidsworn_V18':
        kit.change('Forged bronze and gold hangar lintel framing the dark flight bay with eleven amber approach lights a side.',
                   'Hearth reads at battle distance by its framed, amber-lit broadside hangar (R548, SW-A + SW-B).')
