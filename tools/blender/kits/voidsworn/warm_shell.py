"""R548: fit the Sunward's forged crest and amber fittings to the finished hull."""

from math import cos, sin, tau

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


def _crest(kit, solids, skin, height):
    # Hammer keeps the larger battle standard from SW-B. Hearth keeps the
    # smaller badge so the lit flight gallery reads first.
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
                # Prefer the centreline. Use the first solid deck patch wide
                # enough that the badge doesn't straddle a weapon or a trunk.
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
            points.append((x, y, hit(solids, x, y).z - .016 * r if z is None else plane(x, y) + top + z * r))
        return points

    # The alternating radii give eight forged rays. The lower seat follows
    # the armor under each ray. The two upper rings are a real bevel.
    star = _loft([ring(16, r, None, r * .47),
                  ring(16, r, .028, r * .47),
                  ring(16, r * .93, .065, r * .44)])
    kit._obj('sun_crest_rays', *star, 'sun_bronze', grp='hull')
    rim = _loft([ring(32, .45 * r, .055), ring(32, .45 * r, .105), ring(32, .40 * r, .126)])
    kit._obj('sun_crest_bezel', *rim, 'sun_gold', grp='hull')
    dome = _loft([ring(32, r * radius, z) for radius, z in
                  ((.40, .111), (.39, .142), (.34, .185), (.25, .224), (.13, .248), (.035, .256))])
    kit._obj('sun_crest_domed_disc', *dome, 'sun_bronze', grp='hull', smooth=True)
    kit.change('Eight forged sun rays under a raised bronze disc.', 'Sunward identity from SW-B.')


def _fit_row(kit, surface, x, z, side, width, height):
    scan = Vector((0, -side, 0))
    span = kit.length

    def hit(x, z):
        return surface.ray_cast(Vector((x, side * span, z)), scan)

    p, n, _, _ = hit(x, z)
    if p is None or n.y * side < .57 or n.z < -.20:
        return None
    u = Vector((1, 0, 0))
    u = (u - n * n.dot(u)).normalized()
    v = n.cross(u) * -side  # up the facet on both flanks
    rim = height * .24
    depth = height * .55
    a, b = width / 2, height / 2
    if any((p - o).length < r + a for o, r in kit.keepouts):
        return None

    def profile(a, b, out, seat=False):
        points = [p + u * dx + v * dz + n * out
                  for dx, dz in ((-a, -b), (a, -b), (a, b), (-a, b))]
        if seat:
            points = [hit(q.x, q.z)[0] for q in points]
            if any(q is None for q in points) or any(abs((q - p).dot(n)) > depth for q in points):
                return None
            points = [q - n * depth * .4 for q in points]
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
        shape = _loft([[q + u * offset for q in profile(pitch * .38, b, front)]
                       for front in (depth * .91, depth * 1.09)])
        lens_faces.extend(tuple(j + len(lens_vertices) for j in f) for f in shape[1])
        lens_vertices.extend(shape[0])
    ob = kit._obj(tag + '_amber_panes', lens_vertices, lens_faces, 'sun_window', grp='hull')
    ob['emissive_zone'] = 'sun_window'


def dress(kit):
    skin_objs = [o for o in kit.coll.objects if o.type == 'MESH' and o.get('role') == 'hull']
    solids = _surface([o for o in skin_objs if not any(t in o.name for t in ('_plates_', '_rivets', '_rivets_'))])
    skin = _surface(skin_objs)
    length = kit.length
    _crest(kit, solids, skin, length)

    # Small spaced clusters, high on both flanks. They don't replace ports,
    # engine heat, hull numbers, or any of the original fittings.
    sides = ((1, 'P'), (-1, 'S'))
    count = 0
    for i, fraction in enumerate((.18, .26, .34, .42, .52, .60, .72, .82, .89)):
        if kit.code == 'voidsworn_V18' and .34 <= fraction <= .66:
            continue
        for shift in (0., .023, -.023):
            x = length * (.5 - fraction + shift)
            top = solids.ray_cast(Vector((x, length * .034, length)), Vector((0, 0, -1)))[0]
            if top is None:
                continue
            for level in (.49, .31, .66, .12, -.16):
                fits = [_fit_row(kit, skin, x, top.z * level, side, length * .020, length * .0045)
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
        for side, suffix in sides:
            # One uninterrupted rhythm of separate lamps on the bay header.
            # Each seats on the header, above (and out of) the launch lane.
            header = _surface([kit.coll.objects[f'{kit.code}_header{suffix}']])
            for i in range(11):
                x = length * (.12 - .024 * i)
                fit = _fit_row(kit, header, x, .726, side, .18, .068)
                if not fit:
                    raise ValueError(f'{kit.code}: flight lamp {suffix}{i} is not on the bay header')
                _lens_row(kit, fit, 1, f'sun_flight_{suffix}{i}')

    if kit.code == 'voidsworn_V17':
        kit.change('Five amber crown markers above the stern.', 'The Hammer reads as a stepped row of radiator tips.')
    if kit.code == 'voidsworn_V18':
        kit.change('Amber landing lights under the flight-gallery brow.', 'The Hearth reads by its long, low hangar approach.')
