"""B21_11's private C1+A3b skin, from the flank folds to the two ends."""

import math

from mathutils import Vector

from chorus.armour_variants import ease, grown_scutes


def flank_seats(K):
    seats = []
    for _, centre, axis, radius, *_ in K.armour_sac_roots:
        n = Vector(axis)
        u = (Vector((1, 0, 0)) - n * n.x).normalized()
        v = n.cross(u)
        seats.append((Vector(centre), n, u, v if v.z > 0 else -v, radius))
    return seats


def flank_relief(point, seats):
    """A long, low reservoir with diagonal folds tapering into the plates."""
    lift, damp, carry = Vector((0, 0, 0)), 0., 0.
    for centre, n, u, v, radius in seats:
        d = (point - centre) / radius
        if d.length_squared > 4 or abs(d.dot(n)) > .72:
            continue
        a, b = d.dot(u), d.dot(v)
        # No equator or return wall. The shoulder has zero slope where it
        # meets the flank, and pulls back and down toward the keel.
        s = (a + .25 * b + .13) / 1.45
        t = (b + .16 + .12 * a) / 1.02
        taper = max(0., 1 - s * s - t * t)
        mass = taper ** 2.25
        bend = s + .44 * t + .23 * t * t
        fold = max(math.exp(-((bend - root) / width) ** 2) * ease((mass - fade) / .45)
                   for root, width, fade in ((-.43, .11, .05), (.10, .13, .02), (.44, .09, .15)))
        # A narrow crease in the reservoir wall, not a round crown pore.
        slit = math.exp(-((t + .34 + .20 * s * s) / .10) ** 2) * ease((.52 - abs(s + .12)) / .34)
        lift += n * (radius * (.67 * mass - .077 * fold - .16 * slit * mass))
        damp = max(damp, .73 * fold, slit * mass)
        carry = max(carry, ease(mass / .70))
    return lift, damp, carry


def small_roots(K):
    return [(Vector(K.seats[row['id']]), Vector(row['cones'][0]['dir']), row['cones'][0]['r0'] * 1.4)
            for row in K.fitdata if row['kind'] == 'thruster']


def root_relief(point, roots):
    lift = Vector((0, 0, 0))
    damp = 0.
    for centre, normal, radius in roots:
        d = point - centre
        if d.length < radius * 1.8:
            along = (Vector((1, 0, 0)) - normal * normal.x).normalized()
            a, b = d.dot(along) / radius, d.dot(normal.cross(along)) / radius
            across = math.hypot(.73 * a, b + .21 * a)
            cup = ease(1 - across / .72)
            lift += normal * (.20 * ease(1 - across / 1.45) - .23 * cup)
            damp = max(damp, cup)
    # A long muscle bed under the boarding tendrils. Bury the ends of the
    # stock tendon roots rather than letting them sit on top of the crest.
    x, y, z = point
    if z > .48:
        lift.z += .16 * ease((x + 3.78) / .68) * ease((-.71 - x) / .50) * ease(1 - abs(y) / .58)
    return lift, damp


def seat_filaments(obj, tree):
    """Move each root ring as a unit so the fine end does not collapse."""
    mesh = obj.data
    links = [[] for _ in mesh.vertices]
    for edge in mesh.edges:
        a, b = edge.vertices
        links[a].append(b)
        links[b].append(a)
    remaining = set(range(len(links)))
    while remaining:
        stack = [remaining.pop()]
        strand = []
        while stack:
            i = stack.pop()
            strand.append(mesh.vertices[i])
            for other in links[i]:
                if other in remaining:
                    remaining.remove(other)
                    stack.append(other)
        x = max(v.co.x for v in strand)
        base = [v.co for v in strand if x - v.co.x < .035]
        centre = sum(base, Vector()) / len(base)
        p, normal, _, _ = tree.find_nearest(centre)
        move = p - normal * .065 - centre
        for v in strand:
            v.co += move * ease((v.co.x - x + .27) / .235)
    mesh.update()


def finish_body(K, skin, old_face):
    """Replace both loft end faces with rolled skin, then remove buried shells."""
    import bmesh
    import bpy
    from mathutils.bvhtree import BVHTree

    bm = bmesh.new()
    bm.from_mesh(skin.data)
    ends = sorted((f for f in bm.faces if len(f.verts) > 4), key=lambda f: f.calc_center_median().x)
    if len(ends) != 2:
        bm.free()
        raise ValueError('B21_11 grown skin needs the two stock loft end rings')
    fields = {key: bm.verts.layers.float[key] for key in ('scute_tone', 'scute_progress', 'scute_ridge', 'scute_damp')}
    weights = bm.verts.layers.deform.active
    liner = skin.vertex_groups['spine_liner_thickness'].index

    def vertex(co, damp, thickness):
        vert = bm.verts.new(co)
        vert[fields['scute_tone']] = .48 + .17 * math.sin(.94 * co.x + .61 * co.z)
        vert[fields['scute_progress']] = .76
        vert[fields['scute_damp']] = damp
        vert[weights][liner] = thickness
        return vert

    def plate(verts):
        f = bm.faces.new(verts)
        f.material_index = 1
        f.smooth = True

    features = {row['id']: row for row in K.features}
    throats = ('M1', 'M2')
    # Stage 7 uses the recipe's normalized frame. The stock throat lips set
    # the forward extreme before they are replaced by connected skin. Keep
    # that reach in the crown so the recipe does not rescale the fitted ship.
    stock_bow = max((obj.matrix_world @ v.co).x
                    for obj in K.coll.objects if obj.get('grp') in throats
                    for v in obj.data.vertices)
    fits = {row['id']: row for row in K.fitdata}
    mouths = [(Vector(features[k]['pos']), fits[k]['cal'], Vector(fits[k]['muzzles'][0]), fits[k]['bore'])
              for k in throats]
    # Spinal features record the buried root, not the lip. The stock pose
    # puts the lip 1.6 - .12 * radius forward of that root.
    for centre, radius, _, _ in mouths:
        centre.x += 1.6 - .12 * radius
    vents = [(Vector(row['exit']), row['radius'] / 1.05) for row in features.values() if row['kind'] == 'engine']

    def end_surface(rim, centre, r, bow):
        y, z = centre.y + (rim.y - centre.y) * r, centre.z + (rim.z - centre.z) * r
        damp, thickness = 0., 1.
        if bow:
            # The old dome's overall projection, but it lands on the actual
            # loft edge. Compose the throat cuts into that piece of skin.
            x = rim.x + (stock_bow - rim.x) * max(0., 1 - r * r) ** .58
            theta = math.atan2(z - centre.z, y - centre.y)
            relief, _, wet = grown_scutes(rim.x + 1.45 * (1 - r), theta)
            x -= relief * ease((1 - r) / .16) * ease(r / .20)
            damp = wet * .58 * ease((1 - r) / .17)
            for p, width, muzzle, bore in mouths:
                reach = math.hypot(y - muzzle.y, z - muzzle.z) / bore
                d = math.hypot(y - p.y, (z - p.z) * 1.08)
                angle = math.atan2(z - p.z, y - p.y)
                d /= width * (1 + .06 * math.sin(3 * angle) + .045 * math.cos(2 * angle))
                blend = ease((1.42 - d) / .54) * ease((1 - r) / .13) * ease(r / .04)
                bowl = ease((1.01 - d) / .87)
                lip = math.exp(-((d - .92) / .23) ** 2) * (.060 + .036 * math.sin(3 * angle + .2))
                x += blend * (p.x + lip - .94 * bowl - x)
                # Leave the fitted bore clear from the face of the gland.
                # A rounded floor falls behind the muzzle and rolls into
                # the lip outside its calibre, without an added collar.
                floor = muzzle.x - .05 - .15 * max(0., 1 - reach * reach)
                x += min(0., floor - x) * ease((1.42 - reach) / .42)
                damp = max(damp, blend * bowl)
                thickness = min(thickness, 1 - .80 * blend)
            x = min(x, stock_bow)
        else:
            # Roll the flank into the tail membrane before the vent mouths.
            # Each exit is a depression in that membrane, not a nozzle on a cap.
            x = rim.x - .32 * max(0., 1 - r * r) ** .50
            for p, width in vents:
                dy, dz = y - p.y, z - p.z
                angle = math.atan2(dz, dy)
                d = math.hypot(dy, dz) / (width * (1 + .09 * math.sin(3 * angle)))
                blend = ease((1.58 - d) / .65) * ease((1 - r) / .07)
                hollow = ease((.93 - d) / .86)
                lip = (.018 + .015 * math.cos(3 * angle)) * math.exp(-((d - .99) / .24) ** 2)
                x += blend * (p.x - lip + .18 * hollow - x)
                damp = max(damp, blend * hollow)
                thickness = min(thickness, 1 - .82 * blend)
        return Vector((x, y, z)), damp, thickness

    for face, bow in zip(ends, (False, True)):
        rim = list(face.verts)
        centre = face.calc_center_median()
        bm.faces.remove(face)
        prev = rim
        count = 64 if bow else 32
        for i in range(1, count):
            # Eased near the perimeter so the turning edge does not facet.
            r = math.cos(math.pi * i / (2 * count))
            ring = [vertex(*end_surface(v.co, centre, r, bow)) for v in rim]
            for j, a in enumerate(prev):
                k = (j + 1) % len(rim)
                plate((a, prev[k], ring[k], ring[j]))
            prev = ring
        tip = vertex(*end_surface(centre, centre, 0., bow))
        for j, a in enumerate(prev):
            plate((a, prev[(j + 1) % len(rim)], tip))

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if any(not e.is_manifold or not e.is_contiguous for e in bm.edges):
        bm.free()
        raise ValueError('B21_11 grown body has a torn or flipped skin edge')
    bm.to_mesh(skin.data)
    bm.free()
    skin.data.update()
    skin['contact_closed'] = True

    bpy.data.objects.remove(old_face, do_unlink=True)
    tree = BVHTree.FromPolygons([v.co for v in skin.data.vertices], [f.vertices[:] for f in skin.data.polygons])
    sacs = {prefix[0].rstrip('_') for prefix, *_ in K.armour_sac_roots}
    for obj in list(K.coll.objects):
        group = obj.get('grp', '')
        if group in throats:
            # The amber gland stays deep in the grown throat at the authored
            # muzzle anchor. Its base is sunk into the wall, not a lit disc.
            if obj.data.materials[0].name == 'maw_amber':
                obj['contact_hosts'] = skin.name
                continue
        elif group in sacs:
            pass
        elif group in {row['id'] for row in K.fitdata if row['kind'] == 'thruster'}:
            pass
        elif group.startswith('E') and group in features:
            if obj.name.endswith('_membrane'):
                # Keep the old silhouette and set each filament root into the
                # new vent lip. Fit the base only, not the free span.
                seat_filaments(obj, tree)
                obj['contact_hosts'] = skin.name
                continue
        elif group == 'T1' and obj.get('role') == 'mount':
            # The tendrils keep their moving silhouette and authored weapon
            # points. Their small root bed has the shell's own satin grain.
            obj.data.materials[0] = skin.data.materials[1]
            continue
        else:
            continue
        bpy.data.objects.remove(obj, do_unlink=True)
