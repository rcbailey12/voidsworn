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


def nose_profile(r, eps):
    """1 at the tip, 0 at the rim; eps > 0 gives the rim a finite slope."""
    q = max(0., 1 - r * r)
    if eps <= 0:
        return q ** .58
    return ((q + eps) ** .58 - eps ** .58) / ((1 + eps) ** .58 - eps ** .58)


def nose_flare(v, rim, centre, tip_x):
    """The eps that makes the nose leave rim vertex v along its loft line."""
    back = [e.other_vert(v) for e in v.link_edges if e.other_vert(v) not in rim]
    if not back:
        return 0.
    prev = min(back, key=lambda u: u.co.x)
    radius = math.hypot(v.co.y - centre.y, v.co.z - centre.z)
    run = v.co.x - prev.co.x
    taper = (math.hypot(prev.co.y - centre.y, prev.co.z - centre.z) - radius) / run if run > 1e-6 else 0.
    if taper <= .02 or radius <= 1e-6:
        return 0.
    # Along the nose, dx/dr at the rim is length * dh/dr. Match it to
    # radius / taper, the loft line's own run per unit of radius.
    want = radius / min(taper, 5.) / max(1e-6, tip_x - v.co.x)
    lo, hi = 1e-6, 4.
    for _ in range(50):
        eps = (lo * hi) ** .5
        slope = 1.16 * eps ** -.42 / ((1 + eps) ** .58 - eps ** .58)
        lo, hi = (eps, hi) if slope > want else (lo, eps)
    return (lo * hi) ** .5


def soft_floor(x, k):
    """max(0, x) with a rounded foot: zero slope at 0, x - k well above it."""
    return x * x / (x + k) if x > 0 else 0.


def sac_mouth(a, b):
    """A puckered opening in the crown, looking down the stock sac axis."""
    u, v = a / .27, (b - .24 * a) / .31
    angle = math.atan2(v, u)
    r = math.hypot(u, v) / (1 + .14 * math.sin(3 * angle + .4) + .09 * math.sin(angle))
    hollow = ease((1.04 - r) / .77)
    # One lip curls over farther than the other. There is no added rim and
    # the muzzle is an off-centre fold rising out of the dark inner wall.
    lip = .032 * ease((1.42 - r) / .31) * ease((r - .76) / .32) * (.5 + .5 * math.sin(angle + .6))
    muzzle = .15 * hollow * math.exp(-((u + .30 - .22 * v) / .47) ** 2 - ((v - .28) / .21) ** 2)
    return lip + muzzle - .50 * hollow, hollow


def flank_relief(point, seats):
    """Rounded sac crowns on the run 9 roots framed by sculpted chitin shoulder-hood collars."""
    lift, damp, carry, skin, mouth, hood = Vector((0, 0, 0)), 0., 0., 0., 0., 0.
    for centre, n, u, v, radius in seats:
        d = (point - centre) / radius
        depth = d.dot(n)
        facing = ease((depth + .98) / .55)
        if not facing:
            continue
        a, b = d.dot(u), d.dot(v)
        # Keep the asymmetric run 9 shoulders and their fill behind the sac.
        s = (a + .12 + .14 * b) / 1.19
        t = (b + .23 + .10 * a - .06 * a * a) / 1.24
        lobe = max(0., 1 - s * s - t * t) ** 1.55
        # A raised bed sweeps back and up into the body. It fills the pocket
        # behind the sac without following the crown as a concentric ring.
        tail = (a + .37 + .26 * b) / 1.40
        root = max(0., 1 - tail * tail - ((b - .18) / 1.06) ** 2) ** 2

        # Issue 3551 r2: sculpted ribbed chitin armor shoulder-hood collar arching over
        # the upper-forward socket rim (outside the moving flank_sac_region boundary r=1.48
        # so #2958 flank-sac turret tracking sweeps clear with zero interference).
        r_mark = math.hypot(a + .12, b + .10)
        hood_val = 0.
        if 1.28 < r_mark < 2.08:
            ang_c = math.atan2(b + .10, a + .12)
            # Strongest across upper-dorsal and forward shoulder face of the sac socket.
            upper_fwd = ease((math.sin(ang_c) + .25) / .55) * (.55 + .45 * ease((math.cos(ang_c) + .55) / .85))
            if upper_fwd > 1e-4:
                # Stepped overhanging chitin brow arch + inner socket crease groove + radial ribs.
                cowl_arch = math.exp(-((r_mark - 1.66) / .17) ** 2)
                cowl_groove = math.exp(-((r_mark - 1.46) / .085) ** 2)
                ribs = 1. + .26 * math.sin(9. * ang_c)
                hood_lift = (.145 * cowl_arch * ribs - .060 * cowl_groove) * upper_fwd
                lift += n * (radius * facing * hood_lift)
                hood_val = facing * upper_fwd * cowl_arch
                damp = max(damp, facing * upper_fwd * cowl_groove * .92)
                hood = max(hood, hood_val)

        if not (lobe or root):
            continue
        # Wrinkles start in the body, cross the thick root, and peter out on
        # the curved sac wall. They run down it, not around its equator.
        bend = s + .42 * t + .21 * t * t
        folds = sum(math.exp(-((bend - line) / width) ** 2) * ease((t - end) / .50)
                    for line, width, end in ((-.50, .13, -.52), (-.06, .12, -.26), (.44, .15, -.41)))
        folds *= ease((root + lobe) / .40)
        # A small blind crease follows the lower wall, with no pore insert.
        crease = (math.exp(-((t + .46 + .22 * s * s) / .19) ** 2)
                  * ease((.64 - abs(s + .14)) / .49) * lobe)
        rise = 1.20 * lobe + .32 * root * (1 - lobe) - .075 * folds - .14 * crease
        # Round out the sides of the crown at the original dome's seat and
        # scale. Fade before the shoulder so the grown join is left intact.
        crown = 1.29 * math.sqrt(max(0., 1 - a * a - (b / .96) ** 2))
        # Issue 3018: a hard max() left a kinked ring where the crown took
        # over. Round its foot so the curvature starts at zero.
        rise += soft_floor(crown - depth - 1.20 * lobe, .08) * ease((lobe - .23) / .43)
        inset, hollow = sac_mouth(a, b)
        rise += inset
        lift += n * (radius * facing * rise)
        damp = max(damp, facing * max(.78 * folds, crease))
        carry = max(carry, facing * ease((lobe + .62 * root) / .86))
        # Thin skin across the crown. Ease all the way back to the same
        # body colour at the root, with no painted edge or separate zone.
        skin = max(skin, facing * ease(lobe) * ease((.43 - t) / .88))
        mouth = max(mouth, facing * hollow)
    return lift, damp, carry, skin, mouth, hood


def small_roots(K):
    return [(Vector(K.seats[row['id']]), Vector(row['cones'][0]['dir']), row['cones'][0]['r0'] * 1.4)
            for row in K.fitdata if row['kind'] == 'thruster']


def root_relief(point, roots):
    lift = Vector((0, 0, 0))
    damp = 0.
    collar = 0.
    for centre, normal, radius in roots:
        d = point - centre
        if d.length < radius * 2.1:
            along = (Vector((1, 0, 0)) - normal * normal.x).normalized()
            a, b = d.dot(along) / radius, d.dot(normal.cross(along)) / radius
            across = math.hypot(.73 * a, b + .21 * a)
            cup = ease(1 - across / .72)
            # Crisp raised chitin socket collar around each siphon orifice (outside exhaust cone).
            rim_c = math.exp(-((across - 1.42) / .20) ** 2)
            ang = math.atan2(b, a)
            rib = 1. + .20 * math.sin(6. * ang)
            lift += normal * (.22 * ease(1 - across / 1.45) + .028 * rim_c * rib - .25 * cup)
            damp = max(damp, cup)
            collar = max(collar, rim_c)
    # A sculpted armored collar bed under the boarding tendrils. Bury the ends of the
    # stock tendon roots rather than letting them sit on top of the crest, while keeping
    # the outboard bolster clear of the outward-sweeping tendril bases.
    x, y, z = point
    if z > .48:
        mane_env = ease((x + 3.85) / .68) * ease((-.65 - x) / .50)
        if mane_env > 0.:
            bed = ease(1 - abs(y) / .58)
            bolster = math.exp(-((abs(y) - .86) / .14) ** 2) * (1. + .24 * math.sin(5.2 * x))
            bolster_groove = math.exp(-((abs(y) - .66) / .09) ** 2)
            lift.z += mane_env * (.16 * bed + .045 * bolster - .044 * bolster_groove)
            damp = max(damp, mane_env * bolster_groove * .85)
            collar = max(collar, mane_env * bolster)
    return lift, damp, collar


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
    fields = {key: bm.verts.layers.float[key] for key in (
        'scute_tone', 'scute_progress', 'scute_ridge', 'scute_damp',
        'scute_plate', 'scute_seam', 'scute_pore', 'scute_bio')}
    weights = bm.verts.layers.deform.active
    liner = skin.vertex_groups['spine_liner_thickness'].index

    def vertex(co, damp, thickness, plate=0., seam=0., ridge=0., bio=0.):
        vert = bm.verts.new(co)
        vert[fields['scute_tone']] = .48 + .17 * math.sin(.94 * co.x + .61 * co.z)
        vert[fields['scute_progress']] = .76
        vert[fields['scute_ridge']] = ridge
        vert[fields['scute_damp']] = damp
        vert[fields['scute_plate']] = plate
        vert[fields['scute_seam']] = seam
        vert[fields['scute_pore']] = 0.
        vert[fields['scute_bio']] = bio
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

    def end_surface(rim, centre, r, bow, eps=0.):
        y, z = centre.y + (rim.y - centre.y) * r, centre.z + (rim.z - centre.z) * r
        damp, thickness = 0., 1.
        plate, seam, ridge, bio = 0., 0., 0., 0.
        if bow:
            # The old dome's overall projection, but it lands on the actual
            # loft edge. Compose the throat cuts into that piece of skin.
            x = rim.x + (stock_bow - rim.x) * nose_profile(r, eps)
            theta = math.atan2(z - centre.z, y - centre.y)
            relief, s_ridge, wet = grown_scutes(rim.x + 1.45 * (1 - r), theta)
            x -= relief * ease((1 - r) / .16) * ease(r / .20)
            damp = wet * .58 * ease((1 - r) / .17)
            # Hardened prow chitin brow-armor cresting over the upper/outer forehead dome
            # (issue 3551 r2: stepped shingled brow tiers + central prow crest keel + brow arches).
            brow_env = ease((1.0 - r) / .14) * ease(r / .16)
            brow_upper = ease((math.sin(theta) + .26) / .48)
            plate = ease((math.sin(theta) + .42) / .65) * ease((1.02 - r) / .14)
            # Three concentric stepped shingled brow-armor plates arching over the forehead.
            brow_step = 0.
            brow_lip = 0.
            brow_groove = 0.
            for br_at, br_w, br_d in ((.44, .095, .125), (.66, .095, .135), (.85, .085, .110)):
                dr = (r - br_at) / br_w
                if dr >= 0.:
                    rec = br_d * (1. - ease(dr / .85))
                else:
                    rec = br_d * (1. - ease((-dr) / .38))
                lp = 1. - ease(abs(dr + .48) / .36)
                gr = 1. - ease(abs(dr) / .34)
                brow_step = max(brow_step, rec)
                brow_lip = max(brow_lip, lp)
                brow_groove = max(brow_groove, gr)
            # Central prow armor ridge between the two throat maws + paramedian forehead flutes.
            keel_c = math.exp(-((y) / .34) ** 2) * ease((z - centre.z + .55) / .65) * brow_env
            cheek_flute = math.exp(-((abs(y) - 1.55) / .36) ** 2) * brow_upper * brow_env
            x -= brow_env * brow_upper * (brow_step - .052 * brow_lip)
            x += .092 * keel_c + .054 * cheek_flute
            damp = max(damp, brow_env * brow_upper * brow_groove * .84)
            ridge = max(s_ridge * .55, brow_env * brow_upper * brow_lip * .90, keel_c * .85, cheek_flute * .68)
            seam = max(ease((damp - .28) / .48), brow_env * brow_upper * brow_groove * .88)
            for p, width, muzzle, bore in mouths:
                reach = math.hypot(y - muzzle.y, z - muzzle.z) / bore
                d = math.hypot(y - p.y, (z - p.z) * 1.08)
                angle = math.atan2(z - p.z, y - p.y)
                d /= width * (1 + .06 * math.sin(3 * angle) + .045 * math.cos(2 * angle))
                blend = ease((1.42 - d) / .54) * ease((1 - r) / .13) * ease(r / .04)
                bowl = ease((1.01 - d) / .87)
                lip = math.exp(-((d - .92) / .23) ** 2) * (.060 + .036 * math.sin(3 * angle + .2))
                # Sculpted raised chitin brow-collar arch overhanging the upper-outer throat rim.
                brow_arch = math.exp(-((d - 1.32) / .16) ** 2) * ease((math.sin(angle) + .22) / .55) * brow_env
                # Issue 3018: r4's throats had ringed rims. Two grooves cut
                # growth rings into the skin around the lip, broken a little
                # around the mouth so they read grown, not turned. Grooves,
                # not ridges, so the nose limit below never flattens them.
                rings = sum(depth * (1 + .35 * math.sin(2 * angle + phase)) * math.exp(-((d - at) / .10) ** 2)
                            for at, depth, phase in ((1.12, .085, .9), (1.36, .062, 2.3)))
                x += blend * (p.x + lip - .94 * bowl - x)
                x -= rings * ease((1 - r) / .13) * ease(r / .04)
                x += .072 * brow_arch
                # Leave the fitted bore clear from the face of the gland.
                # A rounded floor falls behind the muzzle and rolls into
                # the lip outside its calibre, without an added collar.
                floor = muzzle.x - .05 - .15 * max(0., 1 - reach * reach)
                x += min(0., floor - x) * ease((1.42 - reach) / .42)
                damp = max(damp, blend * bowl)
                ring_groove = min(1., rings / .065) * ease((1 - r) / .13) * ease(r / .04)
                plate = max(plate * (1. - .80 * blend * bowl), brow_arch * .92)
                ridge = max(ridge, brow_arch * .88)
                seam = max(seam, blend * bowl * .95, ring_groove * .88)
                bio = max(bio, .40 * blend * ease((bowl - .62) / .34))
                # Issue 3018: .80 still left the inward liner showing as
                # teeth along the throat rim. Thin it like the sac mouths.
                thickness = min(thickness, 1 - .92 * blend)
            x = min(x, stock_bow)
        else:
            # Roll the flank into the tail membrane before the vent mouths.
            # Each exit is a depression in that membrane, not a nozzle on a cap.
            x = rim.x - .32 * max(0., 1 - r * r) ** .50
            theta = math.atan2(z - centre.z, y - centre.y)
            plate = .35 * ease((math.sin(theta) - .10) / .55) * ease((r - .25) / .40)
            for p, width in vents:
                dy, dz = y - p.y, z - p.z
                angle = math.atan2(dz, dy)
                d = math.hypot(dy, dz) / (width * (1 + .09 * math.sin(3 * angle)))
                blend = ease((1.58 - d) / .65) * ease((1 - r) / .07)
                hollow = ease((.93 - d) / .86)
                lip = (.018 + .015 * math.cos(3 * angle)) * math.exp(-((d - .99) / .24) ** 2)
                x += blend * (p.x - lip + .18 * hollow - x)
                damp = max(damp, blend * hollow)
                seam = max(seam, blend * hollow * .92)
                bio = max(bio, .35 * blend * ease((hollow - .65) / .32))
                thickness = min(thickness, 1 - .82 * blend)
        return Vector((x, y, z)), damp, thickness, plate, seam, ridge, bio

    for face, bow in zip(ends, (False, True)):
        rim = list(face.verts)
        centre = face.calc_center_median()
        # Issue 3018: the nose left the loft at a right angle to its taper,
        # a concave ring that read as a thin crease at cam 170. Start each
        # line of the nose on the slope of the loft line it continues.
        flare = [nose_flare(v, set(rim), centre, stock_bow) if bow else 0. for v in rim]
        bm.faces.remove(face)
        prev = rim
        count = 64 if bow else 32
        for i in range(1, count):
            # Eased near the perimeter so the turning edge does not facet.
            r = math.cos(math.pi * i / (2 * count))
            ring = [vertex(*end_surface(v.co, centre, r, bow, eps)) for v, eps in zip(rim, flare)]
            for j, a in enumerate(prev):
                k = (j + 1) % len(rim)
                plate((a, prev[k], ring[k], ring[j]))
            prev = ring
        tip = vertex(*end_surface(centre, centre, 0., bow, sum(flare) / len(flare)))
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
