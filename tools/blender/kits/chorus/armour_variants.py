"""B21_11 armour studies. The shell is sculpted into the existing skin mesh."""

import json
import math
import os
from pathlib import Path
from struct import pack, unpack

from chorus.plates import _attributes, body_keepouts, dorsal_spine_layout

FUSED_SPINE = ('A3b', 'C1+A3b')
ARMOUR = ('A1', 'A2', 'A3', *FUSED_SPINE)
OLD_SPINE = ('wound_channel', 'wound_lip_0', 'wound_lip_1', 'blade_row_bone', 'blade_row_sockets')
REGIONS = ('bow', 'mid', 'stern', 'belly')


def preview_variant():
    variant = os.environ.get('R209_LOOK_VARIANT')
    if variant not in ARMOUR or Path(os.environ.get('R209_SHIP', '')).name != 'chorus_C11.json':
        raise ValueError('armour variants are private to Chorus B21_11')
    from contrast_pilot import require_preview
    root = os.environ.get('R209_PAINT_ROOT')
    if not root or os.environ.get('R209_PAINT_VARIANT'):
        raise ValueError(f'{variant} needs its own preview paint root and no contrast pilot')
    require_preview(root)
    return variant


def ease(value):
    t = min(1., max(0., value))
    return t * t * (3 - 2 * t)


# Root station, spread, and depth along the curved flank. Wider spaces leave
# a few big scutes intact among the smaller plates.
SCUTES = ((-4.70, .33, .12), (-3.68, .49, .17), (-2.50, .40, .15),
          (-.80, .51, .18), (.88, .42, .15), (1.90, .34, .13),
          (3.60, .53, .17), (4.81, .43, .16), (6.58, .50, .14), (7.83, .36, .12))
FORKS = ((2, .28, .20), (3, -.88, .06), (6, .52, .40))


def grown_scutes(x, th):
    """Overlapping lips in one continuous skin, with local secondary seams."""
    s = math.sin(th)
    flank = 1 - ease((s - .68) / .23)
    along = x + .57 * (1 - s) + .14 * math.sin(2 * th + .45)
    hollow = 0.
    lip = 0.
    damp = 0.

    def fold(root, width, depth, weight):
        nonlocal hollow, lip, damp
        d = (along - root) / width
        # One plate tucks into a shallow ramp. Its neighbour rolls over it
        # with a short lip, with no doubled or coplanar surfaces at the join.
        hollow = max(hollow, weight * depth * (1 - ease(abs(d) / (1. if d < 0 else .59))))
        lip = max(lip, weight * (1 - ease(abs(d - .87) / .52)))
        damp = max(damp, weight * (1 - ease(abs(d) / .30)))

    roots = []
    for i, (station, width, depth) in enumerate(SCUTES):
        root = station + .18 * math.sin(2 * th + .79 * i) + .10 * math.cos(3 * th - .46 * i)
        width *= 1 + .20 * math.cos(2 * th + .91 * i)
        weight = .66 + .34 * ease((math.cos(th - .83 * i) + .4) / 1.2)
        roots.append(root)
        fold(root, width, depth, weight)
    for i, centre, lean in FORKS:
        # These seams peel away toward mid-flank, tapering back to the
        # parent plate. As they fade two little plates become one big one.
        angle = math.atan2(math.sin(th - centre), abs(math.cos(th - centre)))
        split = ease(1 - abs(angle) / 1.08)
        fold(roots[i] + .34 + .52 * split + lean * math.sin(angle) * split,
             .34, .13, split)
    return flank * (.025 + hollow - .047 * lip), max(1 - flank, lip), flank * damp


def profile(variant, x, th, swell):
    """Return recess, longitudinal tuck, growth, ridge and exposed seam.

    The radial datum is the old skin. Shape the roots and lips in that skin
    instead of stacking loose plates on it.
    """
    s = math.sin(th)
    if variant == 'A1':
        # Aft lips curl over the next row, breaking the rigid barrel-ring look.
        p = (x / .94 + .17 * s + .065 * math.cos(4 * th + .23 * x)) % 1
        root = ease(p / .29)
        tuck = .145 * ease((p - .57) / .30) * (1 - ease((p - .93) / .07))
        ridge = math.exp(-((p - .84) / .13) ** 2)
        return .17 * root, -tuck, 1 - p, ridge, p > .90
    if variant == 'A2':
        # The ridge field on the original skin steers the seams. The hide rises
        # again on the joint itself to make a soft fold against both chitin rims.
        p = (x / 1.38 + .30 * s + .13 * math.cos(3 * th - .27 * x) + .36 * swell) % 1
        q = (th * 4 / math.tau + .18 * math.sin(.91 * x) + .21 * swell + .26 * p) % 1
        d = min(p, 1 - p, q, 1 - q)
        fold = math.exp(-(d / .037) ** 2)
        rim = math.exp(-((d - .135) / .057) ** 2)
        recess = .040 + .125 * math.exp(-((d - .052) / .056) ** 2) - .040 * rim - .086 * fold
        return max(0., recess), 0., min(1., d * 4), max(fold, rim), d < .029
    # An unbroken crown, with aft-swept, interlocking flank ribs. The low
    # channels between the ribs are also chitin, joined to the spine and keel.
    flank = 1 - ease((s - .68) / .23)
    p = (x / 1.18 + .52 * (1 - s) + .075 * math.cos(4 * th)) % 1
    if variant in FUSED_SPINE:
        # The old non-periodic groove jumped at p=0, cutting a row of
        # triangular shadow teeth into what should be one smooth shoulder.
        turn = math.tau * (p - .18)
        groove = (.5 + .5 * math.cos(turn)) ** 2
        ridge = (.5 - .5 * math.cos(turn)) ** 2
        return flank * (.018 + .105 * groove), 0., groove, max(1 - flank, ridge), False
    groove = math.exp(-((p - .18) / .12) ** 2)
    ridge = math.exp(-((p - .53) / .23) ** 2)
    return flank * (.018 + .158 * groove), 0., 1 - p, max(1 - flank, ridge), False


def replace_after_finish(K, kit, shell, skirt):
    """Leave the stock shell in place while the kit fits the stock interiors."""
    variant = preview_variant()
    finish = K.finish

    def finish_then_armour():
        import bpy
        finish()
        keep_collar = variant == 'A3' or variant in FUSED_SPINE
        if keep_collar:
            keep_port_tear_collar(K, shell)
        for obj in ((skirt,) if keep_collar else (shell, skirt)):
            if obj is not None:
                bpy.data.objects.remove(obj, do_unlink=True)
        if variant in FUSED_SPINE:
            for name in OLD_SPINE:
                bpy.data.objects.remove(K.coll.objects[name], do_unlink=True)
        body, _ = grow(K, kit, variant)
        if variant in FUSED_SPINE:
            seat_collar(shell, body)
            fuse_spines(K, body, variant)
        if variant == 'C1+A3b':
            from chorus.grown_body import finish_body
            finish_body(K, body, K.coll.objects['face'])

    K.finish = finish_then_armour


def keep_port_tear_collar(K, shell):
    """Keep the stock chitin landing at the tight mid-port breach seat."""
    import bmesh
    anchor = next(row for row in K.points if row['name'] == 'hp_breach_2')
    x, _, z = anchor['pos']
    bm = bmesh.new()
    bm.from_mesh(shell.data)
    cut = [face for face in bm.faces if not any(
        v.co.y > 0 and math.hypot(v.co.x - x, v.co.z - z) < .37 for v in face.verts)]
    bmesh.ops.delete(bm, geom=cut, context='FACES')
    bm.to_mesh(shell.data)
    bm.free()
    shell.data.update()
    if not shell.data.polygons:
        raise ValueError('A3: the stock mid-port breach collar is missing')
    shell.name = 'armour_breach_collar'


def seat_collar(collar, body):
    """Tuck the torn lip's roots into the sculpted skin, leaving its crest in place."""
    from mathutils.bvhtree import BVHTree

    skin = BVHTree.FromPolygons([v.co for v in body.data.vertices],
                               [f.vertices[:] for f in body.data.polygons])
    for v in collar.data.vertices:
        p, _, _, gap = skin.find_nearest(v.co)
        if .001 < gap < .075:
            v.co = p + (p - v.co).normalized() * .026
    collar.data.update()


def grow(K, kit, variant):
    from mathutils import Vector

    body = K.coll.objects[f'{K.code}_hull']
    face = K.coll.objects['face']
    sections = {unpack('f', pack('f', row[0]))[0]: row for row in K.hull_sections}
    blocked = body_keepouts(K, kit.sec_at, skip=('face', 'wound_lip'), keep=('blade_row',),
                            reach=.16, bury=.06, cell=(.08, .05))
    area = {region: [0., 0.] for region in REGIONS}
    aft, bow = min(sections), max(sections)
    sacs = [(Vector(centre), Vector(axis), radius) for _, centre, axis, radius, *_ in
            getattr(K, 'armour_sac_roots', ())]
    if variant == 'C1+A3b':
        from chorus.grown_body import flank_relief, flank_seats, root_relief, small_roots
        seats = flank_seats(K)
        roots = small_roots(K)
        sacs = ()  # The skin itself owns the sac and its shoulder.
        # Issue 3018: the loft is about four edges across a sac mouth, so
        # the pucker folded into V and N shaped highlights. Sculpt it on a
        # finer skin instead.
        densify_sac_skin(body, seats)

    for obj in (body, face):
        mesh = obj.data
        if variant == 'C1+A3b' and obj == body:
            from chorus.flank_rig import mark
            mark(obj, seats)
        mesh.materials.append(kit.mat('carapace'))
        mesh.materials.append(kit.mat('flesh2'))
        points = [v.co.copy() for v in mesh.vertices]
        sample = []
        for x, y, z in points:
            damp = 0.
            sac_skin = 0.
            sac_mouth = 0.
            relax = 0.
            if obj == face:
                # Follow the head dome up to the existing throat holes. Do not
                # move the mouth collar, the dome-to-body boundary, or its rim.
                collar = min(math.hypot(abs(y) - 1.22, z + .28) - .82, 2.6 - abs(y))
                rho = math.hypot(y / 2.6, (z + .09) / 2.09)
                th = math.atan2(z + .09, y)
                fade = ease(collar / .24) * ease((1 - rho) / .14) * ease(rho / .22)
                station = bow + 1.45 * (1 - rho)
                if variant == 'C1+A3b':
                    depth, ridge, damp = grown_scutes(station, th)
                    damp = max(damp * fade, ease(1 - abs(collar) / .19) * ease((.94 - rho) / .12))
                    growth, seam = .76, False
                else:
                    depth, _, growth, ridge, seam = profile(variant, station, th, 0.)
                shift = (-depth * fade, 0., 0.)
                opening = collar < .095 and rho < .94
            else:
                sec = sections.get(x) or kit.sec_at(K.hull_sections, x)
                middle = (sec[3] + sec[4]) * .5
                vy, vz = y / (sec[1] if y >= 0 else sec[2]), (z - middle) / ((sec[4] - sec[3]) * .5)
                th = math.atan2(vz, vy)
                angle, side = math.atan2(z - middle, abs(y)), 1 if y >= 0 else -1
                fitting = blocked(x, angle, side)
                if variant == 'C1+A3b':
                    depth, ridge, damp = grown_scutes(x, th)
                    tuck, growth, seam = 0., .76, False
                else:
                    depth, tuck, growth, ridge, seam = profile(variant, x, th, math.hypot(vy, vz) - 1.)
                # Keep the beam (the plan silhouette), end sections, and
                # fittings fixed. Recess toward the core, not away from it.
                f = math.sin(th)
                clear = 0. if fitting else ease(min(bow - x, x - aft) / .24)
                shift = (tuck * clear * f ** 4, 0., -depth * clear * f)
                if variant in FUSED_SPINE:
                    # Average the footprint over a few skin cells. A hard
                    # on/off recess at a socket makes its edge sawtoothed.
                    clearance = sum(not blocked(x + dx, angle + da, side)
                                    for dx in (-.12, 0., .12) for da in (-.09, 0., .09)) / 9
                    clear = ease(clearance) * ease(min(bow - x, x - aft) / .24)
                    if variant == 'C1+A3b':
                        # Issue 3018: a short fade left the last loft ring
                        # standing proud of the recessed plates, a thin
                        # crease around the nose at cam 170. Ease out longer.
                        clear = ease(clearance) * ease(min((bow - x) / BOW_FADE, (x - aft) / .24))
                    shift = (tuck * clear * f ** 4, 0., -depth * clear * f)
                    if variant == 'C1+A3b':
                        # Blend back to the run 2 seat around fittings. In open
                        # skin the trough wraps across the flank, including the
                        # beam where a vertical-only recess gives no relief.
                        stock_depth = profile('A3b', x, th, 0.)[0]
                        blend = 0. if fitting else ease((clearance - .55) / .45)
                        shift = (0., 0., -(stock_depth + blend * (depth - stock_depth)) * clear * f)
                        damp *= blend * clear * abs(f)
                    # A continuous, rounded crest under the blade roots. Fade
                    # before the head and the mane, without crossing the beam.
                    band = ease((x + .88) / .62) * ease((5.03 - x) / .65)
                    crest = .11 * band * ease((f - .94) / .06) * clear
                    shift = (shift[0], 0., shift[2] + crest)
                    shoulder = Vector(shift)
                    for centre, axis, radius in sacs:
                        d = Vector((x, y, z)) - centre
                        depth_at_seat = d.dot(axis)
                        if d.length > 1.5 * radius or depth_at_seat < -.55 * radius:
                            continue
                        r = (d - axis * depth_at_seat).length / radius
                        bulge = ease((1.24 - r) / .50) * ease((r - .28) / .46)
                        shoulder += axis * (.20 * radius * bulge)
                        damp = max(damp, bulge * ease((1.10 - r) / .24))
                    shift = shoulder
                    if variant == 'C1+A3b':
                        point = Vector((x, y, z))
                        lift, fold, carry, sac_skin, sac_mouth = flank_relief(point, seats)
                        root_lift, root_fold = root_relief(point, roots)
                        # Retain the run 4 plates, but let their lips get
                        # shallower where they run down into soft tissue.
                        shift = Vector(shift) * (1 - .69 * carry) + lift + root_lift
                        damp = max(damp * (1 - carry), fold, root_fold)
                        # Smooth the whole re-meshed patch, fading out at its edge.
                        relax = max(ease((SAC_REACH - min((point - c).length / r for c, _, _, _, r in seats)) / .45),
                                    carry)
                # Stock fittings still own their holes. The skin beneath their
                # footprints stays put and stays plated instead of opening
                # a bare halo the size of a projected fitting.
                opening = False
                seam = seam and not fitting
            sample.append((shift, growth, ridge, seam, opening, damp, sac_skin, sac_mouth, relax))

        for poly in mesh.polygons:
            ids = poly.vertices
            x, _, z = poly.center
            region = 'bow' if obj == face or x >= 2.5 else 'stern' if x <= -2.5 else 'mid'
            buckets = (region, 'belly') if z < -.18 else (region,)
            # Leave only actual fitting collars and deliberate joints exposed.
            cut = sum(sample[i][4] for i in ids) * 2 >= len(ids)
            seam = len(ids) <= 4 and sum(sample[i][3] for i in ids) * 2 >= len(ids)
            poly.material_index = 0 if cut else 2 if seam else 1
            for bucket in buckets:
                area[bucket][0] += poly.area if poly.material_index == 1 else 0.
                area[bucket][1] += poly.area
        for v, (shift, *_) in zip(mesh.vertices, sample):
            for axis, delta in enumerate(shift):
                v.co[axis] += delta
        if variant == 'C1+A3b' and obj == body:
            relax_skin(mesh, [row[8] for row in sample])
        mesh.update()
        _attributes(obj, dict(scute_tone=[.48 + .17 * math.sin(.94 * v.x + .61 * v.z) for v in points],
                              scute_progress=[row[1] for row in sample], scute_ridge=[row[2] for row in sample]))
        if variant == 'C1+A3b':
            _attributes(obj, dict(scute_damp=[row[5] for row in sample],
                                  scute_sac_skin=[row[6] for row in sample],
                                  scute_sac_mouth=[row[7] for row in sample]))

    coverage = {region: round(100 * armoured / total, 1) for region, (armoured, total) in area.items()}
    if min(coverage.values()) < 80:
        raise ValueError(f'{variant}: unexpected exposed body area: {coverage}')
    print(f'[2878] B21_11 {variant} armour {json.dumps(coverage)}', flush=True)
    return body, face


BOW_FADE = 1.1
SAC_REACH = 1.15


def densify_sac_skin(body, seats, reach=SAC_REACH, cuts=1):
    """Split the loft faces under each grown sac before it is sculpted."""
    import bmesh

    bm = bmesh.new()
    bm.from_mesh(body.data)
    ends = {f for f in bm.faces if len(f.verts) > 4}

    def near(p):
        for centre, n, _, _, radius in seats:
            d = (p - centre) / radius
            if d.length < reach and d.dot(n) > -.98:
                return True
        return False

    faces = [f for f in bm.faces if f not in ends and near(f.calc_center_median())]
    if not faces:
        bm.free()
        raise ValueError('C1+A3b: no loft skin under the flank sacs')
    edges = list({e for f in faces for e in f.edges})
    bmesh.ops.subdivide_edges(bm, edges=edges, cuts=cuts, use_grid_fill=True)
    # Faces beside the split patch gain edge points. Keep them as triangles
    # so the two loft end faces stay the only n-gons finish_body rolls.
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4 and f not in ends])
    for f in bm.faces:
        f.smooth = True
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()


def relax_skin(mesh, weights, rounds=10, shrink=.5, inflate=-.53):
    """Taubin smoothing, weighted to the sac skin, to round off the folded
    rims beside each mouth without shrinking the organ."""
    links = [[] for _ in mesh.vertices]
    for edge in mesh.edges:
        a, b = edge.vertices
        links[a].append(b)
        links[b].append(a)
    active = [i for i, w in enumerate(weights) if w > .02 and links[i]]
    co = [v.co.copy() for v in mesh.vertices]
    for step in range(rounds * 2):
        k = shrink if step % 2 == 0 else inflate
        moved = {}
        for i in active:
            ring = links[i]
            mean = sum((co[j] for j in ring), co[i] * 0) / len(ring)
            moved[i] = co[i] + (mean - co[i]) * (k * min(1., weights[i]))
        for i, p in moved.items():
            co[i] = p
    for i in active:
        mesh.vertices[i].co = co[i]


def grow_sac_chitin(K, kit, domes):
    """Sculpt the old loose cap pattern as relief in the sac's own skin."""
    from mathutils import Vector

    for prefixes, centre, axis, radius, stop, start in domes:
        (prefix,) = prefixes
        obj = K.coll.objects[prefix + 'mount_flesh']
        mesh = obj.data
        centre, axis = Vector(centre), Vector(axis)
        idx = len(mesh.materials)
        mesh.materials.append(kit.mat('carapace'))
        samples = []
        for v in mesh.vertices:
            d = v.co - centre
            axial = d.dot(axis)
            radial = (d - axis * axial).length
            polar = math.atan2(radial, axial)
            # Work only on the exposed dome, not on the attached root rolls
            # (the crown pore and its lip are other objects).
            weight = ease((polar - start) / .14) * ease((stop - polar) / .21)
            if axial < radius * .28:
                weight = 0.
            phase = (polar - start) * math.tau / .38
            ridge = (.5 + .5 * math.cos(phase)) ** 2
            if weight > 0:
                v.co += d.normalized() * (radius * weight * (.018 + .039 * ridge))
            samples.append((weight, ridge))
        for f in mesh.polygons:
            if sum(samples[i][0] for i in f.vertices) > .25 * len(f.vertices):
                f.material_index = idx
        mesh.update()
        _attributes(obj, dict(scute_tone=[.47 + .12 * ridge for _, ridge in samples],
                              scute_progress=[1. - ridge for _, ridge in samples],
                              scute_ridge=[ridge * weight for weight, ridge in samples]))
    K.mark('armour_caps', 'chitin', ('plate', 'rim', 'growth'), fid='sac_skin')


def fuse_spines(K, body, variant):
    """Replace crest patches with flared blades that share the shell's edges."""
    import bmesh
    from mathutils import Vector

    # Same row inputs as the B21_11 sheet. Copy the exact stock tips, not the
    # buried bone roots. The new bases are the plated hull itself.
    layout = list(dorsal_spine_layout((4.6, -.05, (.75, 1.23)), (7, 8), seed=611))
    bm = bmesh.new()
    bm.from_mesh(body.data)
    tone, progress, ridge = (bm.verts.layers.float[k] for k in ('scute_tone', 'scute_progress', 'scute_ridge'))
    shell = body.modifiers['shell']
    lining = body.vertex_groups.new(name='spine_liner_thickness')
    shell.vertex_group = lining.name
    shell.thickness_vertex_group = .005
    weights = bm.verts.layers.deform.verify()
    for v in bm.verts:
        v[weights][lining.index] = 1.
    mouth = bm.verts.layers.float.get('scute_sac_mouth')
    if mouth is not None:
        # Issue 3018: the inward liner is thicker than a sac mouth is wide.
        # In the pucker it crossed back out through the skin as dark
        # jagged teeth. Thin it in each mouth and over its lip.
        thin = {v: ease(v[mouth] / .2) for v in bm.verts}
        region = bm.verts.layers.int.get('flank_sac_region')
        if region is not None:
            # The export recesses the hull under each moving sac skin. That
            # hidden wall needs no liner, and a full one there folds out
            # through the recess into the sac's own mouth.
            inner = {v for v in bm.verts if v[region] and all(e.other_vert(v)[region] == v[region]
                                                                for e in v.link_edges)}
            for v in inner:
                thin[v] = 1.
        for _ in range(7):
            thin = {v: max(t, .86 * max((thin[e.other_vert(v)] for e in v.link_edges), default=0.))
                    for v, t in thin.items()}
        for v, t in thin.items():
            v[weights][lining.index] = 1. - .92 * t
    crown = [(face, face.calc_center_median()) for face in bm.faces
             if face.material_index == 1 and len(face.verts) == 4]
    aft = Vector((-1., 0., 0.))
    for i, (x, angle, height, sweep, width, lean) in enumerate(layout):
        root, normal = K.hpt(x, angle)
        across = normal.cross(aft).normalized()
        tip = root + normal * (height - .06) + aft * sweep + across * lean
        fore = x + 1.92 * width
        rear = x - 1.92 * width
        if i:
            fore = min(fore, (x + layout[i - 1][0]) / 2)
        if i + 1 < len(layout):
            rear = max(rear, (x + layout[i + 1][0]) / 2)
        patch = {face for face, p in crown if face.is_valid and rear <= p.x < fore
                 and abs(p.y - root.y) < 1.38 * width and p.z > root.z - .34}
        if not patch:
            raise ValueError(f'{variant}: blade {i + 1} misses its shell crest')
        links = {loop.vert: loop.link_loop_next.vert for face in patch for loop in face.loops
                 if any(other not in patch for other in loop.edge.link_faces)}
        boundary = [min(links, key=lambda v: v.index)]
        while links[boundary[-1]] != boundary[0] and len(boundary) < len(links):
            boundary.append(links[boundary[-1]])
        if len(set(boundary)) != len(links) or links[boundary[-1]] != boundary[0]:
            raise ValueError(f'{variant}: blade {i + 1} has no single shell rim')
        interior = {v for face in patch for v in face.verts} - set(boundary)
        bmesh.ops.delete(bm, geom=list(patch), context='FACES_ONLY')
        bmesh.ops.delete(bm, geom=list(interior), context='VERTS')

        def plate(verts):
            face = bm.faces.new(verts)
            face.material_index = 1  # Same atlas zone as the continuous shell.
            face.smooth = True
            return face

        ring = boundary
        # Ease out wide and low at the plate, then narrow into the swept tip.
        for t, radius in ((.06, .72), (.18, .52), (.36, .36), (.58, .24), (.78, .145), (.93, .052)):
            centre = root.lerp(tip, t) + aft * (sweep * (t ** 1.55 - t))
            inner = []
            for v in boundary:
                delta = v.co - root
                a = math.atan2(delta.dot(across) / 1.38, delta.dot(aft) / 1.92)
                flare = width * (aft * (1.92 * math.cos(a)) + across * (1.38 * math.sin(a)))
                offset = delta.lerp(flare, ease(t / .36)) * radius
                u = bm.verts.new(centre + offset)
                u[tone], u[progress], u[ridge] = v[tone], v[progress], 1.
                # Keep the inner offset inside the narrow blade instead of
                # pushing a full hull-width liner through its opposite face.
                u[weights][lining.index] = min(1., .65 * width * radius / shell.thickness)
                inner.append(u)
            for j, a in enumerate(ring):
                k = (j + 1) % len(ring)
                plate((a, ring[k], inner[k], inner[j]))
            ring = inner
        point = bm.verts.new(tip)
        point[tone] = sum(v[tone] for v in boundary) / len(boundary)
        point[progress] = sum(v[progress] for v in boundary) / len(boundary)
        point[ridge] = 1.
        point[weights][lining.index] = 0.
        for j, a in enumerate(ring):
            plate((a, ring[(j + 1) % len(ring)], point))
        if any(not e.is_manifold for v in (*boundary, point) for e in v.link_edges):
            raise ValueError(f'{variant}: blade {i + 1} is not welded into its plate')
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()
    print(f'[2878] B21_11 {variant}: {len(layout)} crest-welded blades', flush=True)
