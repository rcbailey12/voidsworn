"""The grown Chorus shell. The shell is sculpted into the existing skin mesh.

Issue 3018 run 3 (Ryan's R547 "Roll it out", Dec 6 2026): C1+A3b is the Chorus kit default for every hull, with no
environment switch. An explicit R209_LOOK_VARIANT stays a private B21_11 comparison in its own preview paint root: C0 is
the old stock shell and paint, A1 to A3 the older armour studies, C1 to C5 the older paint studies.
"""

import json
import math
import os
from pathlib import Path
from struct import pack, unpack

from chorus.plates import _attributes, body_keepouts, dorsal_spine_layout

DEFAULT = 'C1+A3b'
FUSED_SPINE = ('A3b', 'C1+A3b')
ARMOUR = ('A1', 'A2', 'A3', *FUSED_SPINE)
PAINT_ONLY = ('C0', 'C1', 'C2', 'C3', 'C4', 'C5')
OLD_SPINE = ('wound_channel', 'wound_lip_0', 'wound_lip_1', 'blade_row_bone', 'blade_row_sockets')
REGIONS = ('bow', 'mid', 'stern', 'belly')
# The shell's sizes below were tuned on B21_11 (chorus_C11). Other hulls scale
# them by their body length over this one, so the plates keep their proportions.
C11_BODY = 14.5


def preview_variant():
    """An explicitly named look: B21_11 only, in its own preview paint root."""
    variant = os.environ.get('R209_LOOK_VARIANT')
    if variant not in (*ARMOUR, *PAINT_ONLY) or Path(os.environ.get('R209_SHIP', '')).name != 'chorus_C11.json':
        raise ValueError('armour variants are private to Chorus B21_11')
    from contrast_pilot import require_preview
    root = os.environ.get('R209_PAINT_ROOT')
    if not root or os.environ.get('R209_PAINT_VARIANT'):
        raise ValueError(f'{variant} needs its own preview paint root and no contrast pilot')
    require_preview(root)
    return variant


def active_variant():
    """The armour this build makes: the default C1+A3b shell, an armour study, or None for the stock shell."""
    if not os.environ.get('R209_LOOK_VARIANT'):
        return DEFAULT
    variant = preview_variant()
    return variant if variant in ARMOUR else None


def scaled_scutes(x, th, s):
    """grown_scutes on a hull s times B21_11's length: the same plates per body length."""
    depth, ridge, damp = grown_scutes(x / s, th)
    return depth * s, ridge, damp


def ease(value):
    t = min(1., max(0., value))
    return t * t * (3 - 2 * t)


# Root station, spread, and depth along the curved flank. Wider spaces leave
# a few big scutes intact among the smaller plates.
SCUTES = ((-4.70, .33, .12), (-3.68, .49, .17), (-2.50, .40, .15),
          (-.80, .51, .18), (.88, .42, .15), (1.90, .34, .13),
          (3.60, .53, .17), (4.81, .43, .16), (6.58, .50, .14), (7.83, .36, .12))
FORKS = ((2, .28, .20), (3, -.88, .06), (6, .52, .40))
# Extended scute stations spanning the full loft of non-C11/C14 Chorus hulls (issue 3451).
FLEET_SCUTES = ((-5.55, .36, .13), (-4.55, .44, .16), (-3.45, .48, .17), (-2.25, .42, .16),
                (-.85, .50, .18), (.65, .43, .16), (1.95, .38, .14), (3.45, .51, .17),
                (4.85, .44, .16), (6.30, .48, .15), (7.60, .38, .13))
FLEET_FORKS = ((3, .28, .20), (4, -.88, .06), (7, .52, .40))


def fleet_scutes(x, th, aft, bow, local_r):
    """Overlapping curved scutes wrapping continuously over dorsal back and flanks (issue 3451)."""
    s = math.sin(th)
    # Keep 88%..100% relief across the sunlit dorsal crown instead of zeroing it above sin(th)=0.68.
    wrap = .88 + .12 * (1 - ease((s - .68) / .23))
    u = -5.45 + 13.35 * (x - aft) / max(1e-6, bow - aft)
    along = u + .57 * (1 - s) + .14 * math.sin(2 * th + .45)
    hollow = 0.
    lip = 0.
    damp = 0.

    def fold(root, width, depth, weight):
        nonlocal hollow, lip, damp
        d = (along - root) / width
        hollow = max(hollow, weight * depth * (1 - ease(abs(d) / (1. if d < 0 else .59))))
        lip = max(lip, weight * (1 - ease(abs(d - .87) / .52)))
        damp = max(damp, weight * (1 - ease(abs(d) / .38)))

    roots = []
    for i, (station, width, depth) in enumerate(FLEET_SCUTES):
        root = station + .18 * math.sin(2 * th + .79 * i) + .10 * math.cos(3 * th - .46 * i)
        width *= 1 + .20 * math.cos(2 * th + .91 * i)
        weight = .72 + .28 * ease((math.cos(th - .83 * i) + .4) / 1.2)
        roots.append(root)
        fold(root, width, depth, weight)
    for i, centre, lean in FLEET_FORKS:
        angle = math.atan2(math.sin(th - centre), abs(math.cos(th - centre)))
        split = ease(1 - abs(angle) / 1.08)
        fold(roots[i] + .34 + .52 * split + lean * math.sin(angle) * split,
             .34, .13, split)
    scale_r = max(.08, local_r / 2.35)
    return wrap * (.022 + hollow - .052 * lip) * scale_r, lip, wrap * damp


# Craft-scaled overlapping scutes for chorus_CS1BA2 (issue 3484): six bold aft-swept
# plates proportioned to a 1.6-unit squadron craft so the ridged rhythm reads at
# squadron size instead of blurring into capital-scale stripes.
CRAFT_SCUTES = (
    (-4.35, .64, .115),
    (-2.25, .74, .135),
    (-.05, .78, .140),
    (2.15, .76, .138),
    (4.25, .68, .125),
    (6.15, .56, .105),
)


def craft_scutes(x, th, aft, bow, local_r):
    """Bold craft-scaled overlapping scutes wrapping dorsal back, flanks and belly (issue 3484)."""
    s = math.sin(th)
    wrap = .88 + .12 * (1 - ease((s - .68) / .23))
    u = -5.45 + 13.35 * (x - aft) / max(1e-6, bow - aft)
    along = u + .92 * (1 - s) + .16 * math.sin(2 * th + .45)
    hollow = 0.
    lip = 0.
    damp = 0.

    def fold(root, width, depth, weight):
        nonlocal hollow, lip, damp
        d = (along - root) / width
        hollow = max(hollow, weight * depth * (1 - ease(abs(d) / (1. if d < 0 else .58))))
        lip = max(lip, weight * (1 - ease(abs(d - .86) / .50)))
        damp = max(damp, weight * (1 - ease(abs(d) / .44)))

    for i, (station, width, depth) in enumerate(CRAFT_SCUTES):
        root = station + .22 * math.sin(2 * th + .79 * i) + .11 * math.cos(3 * th - .46 * i)
        width *= 1 + .16 * math.cos(2 * th + .91 * i)
        weight = .78 + .22 * ease((math.cos(th - .83 * i) + .4) / 1.2)
        fold(root, width, depth, weight)
    # Scale relief proportionally to the local spindle radius (no capital-ship floor clamp)
    # so midbody ridges read boldly at squadron scale while bow and stern taper cleanly.
    return wrap * (.014 + .72 * hollow - .034 * lip) * local_r, lip, wrap * damp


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


def replace_after_finish(K, kit, shell, skirt, variant, skip=(), keep=(), span=None):
    """Leave the stock shell in place while the kit fits the stock interiors.

    B21_11 keeps its authored extras (the torn breach collar, the blade row
    welded into the crest, the rolled ends and the moving flank sac skins).
    Every other Chorus hull grows the same plates in its own skin between the
    sheet's shell stations (span), with its sacs' chitin grown into their skin.
    """
    c11 = K.code == 'chorus_C11'
    finish = K.finish

    def finish_then_armour():
        import bpy
        finish()
        keep_collar = c11 and (variant == 'A3' or variant in FUSED_SPINE)
        if keep_collar:
            keep_port_tear_collar(K, shell)
        for obj in ((skirt,) if keep_collar else (shell, skirt)):
            if obj is not None:
                bpy.data.objects.remove(obj, do_unlink=True)
        if c11 and variant in FUSED_SPINE:
            for name in OLD_SPINE:
                bpy.data.objects.remove(K.coll.objects[name], do_unlink=True)
        body, _ = grow(K, kit, variant, skip=skip, keep=keep, span=span)
        if c11 and variant in FUSED_SPINE:
            seat_collar(shell, body)
            fuse_spines(K, body, variant)
        if c11 and variant == 'C1+A3b':
            from chorus.grown_body import finish_body
            finish_body(K, body, K.coll.objects['face'])
        elif variant == 'C1+A3b' and K.code != 'chorus_C14':
            # Issue 3451: harmonize siphon collars and stern vent roots into the hull carapace
            # so they read as grown from the hull rather than bolted dark patches or slate caps.
            carapace = kit.mat('carapace')
            for obj in K.coll.objects:
                if obj.type != 'MESH' or obj.get('inside') or obj.get('role') != 'mount':
                    continue
                if obj.get('part_kind') in ('thruster', 'engine'):
                    for slot in obj.material_slots:
                        if slot.material and slot.material.name in ('flesh', 'flesh2'):
                            slot.material = carapace
        # Issue 3018 run 3: the guard in stack_cover_selftest and check_export
        # reads this, so a build that fell back to the stock shell is caught.
        body['grown_shell'] = variant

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


def grow(K, kit, variant, skip=(), keep=(), span=None):
    from mathutils import Vector

    c11 = K.code == 'chorus_C11'
    carrier = K.code == 'chorus_C14' and variant == 'C1+A3b'
    craft = K.code == 'chorus_CS1BA2' and variant == 'C1+A3b'
    locked = c11 or carrier
    # The strike craft's loft is its _body (chorus_CS1BA2), every ship's its _hull.
    body = next(K.coll.objects[n] for n in (f'{K.code}_hull', f'{K.code}_body') if n in K.coll.objects)
    face = K.coll.objects['face'] if c11 else None
    sections = {unpack('f', pack('f', row[0]))[0]: row for row in K.hull_sections}
    area = {region: [0., 0.] for region in REGIONS}
    aft, bow = min(sections), max(sections)
    # B21_11 is the reference hull (s = 1, the same bytes as before).
    s = 1. if c11 else (bow - aft) / C11_BODY
    if c11:
        skip, keep = ('face', 'wound_lip'), ('blade_row',)
    elif not locked and variant == 'C1+A3b':
        # Issue 3451: let transverse scute relief flow up to folds, pores and scars instead of
        # zeroing clearance over the flanks and back.
        keep = ()
        blocked = body_keepouts(K, kit.sec_at, skip=skip, keep=keep,
                                reach=.11 * s, bury=.04 * s, cell=(.08 * s, .05))
    if locked or variant != 'C1+A3b':
        blocked = body_keepouts(K, kit.sec_at, skip=skip, keep=keep,
                                reach=.16 * s, bury=.06 * s, cell=(.08 * s, .05))
    # Other hulls grow plates between the sheet's own shell stations, fading
    # out over one bow fade at each end, so heads and tails stay as drawn.
    fade = BOW_FADE * s
    fore, rear = (bow, aft) if (locked or variant == 'C1+A3b' or span is None) else (
        min(bow, span[0] + .5 * fade), max(aft, span[1] - .5 * fade))
    sacs = [(Vector(centre), Vector(axis), radius) for _, centre, axis, radius, *_ in
            getattr(K, 'armour_sac_roots', ())]
    if c11 and variant == 'C1+A3b':
        from chorus.grown_body import flank_relief, flank_seats, root_relief, small_roots
        seats = flank_seats(K)
        roots = small_roots(K)
        sacs = ()  # The skin itself owns the sac and its shoulder.
        # Issue 3018: the loft is about four edges across a sac mouth, so
        # the pucker folded into V and N shaped highlights. Sculpt it on a
        # finer skin instead.
        densify_sac_skin(body, seats)

    for obj in ((body, face) if c11 else (body,)):
        mesh = obj.data
        if c11 and variant == 'C1+A3b' and obj == body:
            from chorus.flank_rig import mark
            mark(obj, seats)
        base = len(mesh.materials)
        mesh.materials.append(kit.mat('carapace'))
        mesh.materials.append(kit.mat('flesh2'))
        points = [v.co.copy() for v in mesh.vertices]
        sample = []
        for x, y, z in points:
            damp = 0.
            sac_skin = 0.
            sac_mouth = 0.
            relax = 0.
            clear = 1.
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
                hw = sec[1] if y >= 0 else sec[2]
                hz = (sec[4] - sec[3]) * .5
                vy, vz = y / hw, (z - middle) / hz
                th = math.atan2(vz, vy)
                angle, side = math.atan2(z - middle, abs(y)), 1 if y >= 0 else -1
                fitting = blocked(x, angle, side)
                if variant == 'C1+A3b':
                    if locked:
                        depth, ridge, damp = scaled_scutes(x, th, s)
                    elif craft:
                        depth, ridge, damp = craft_scutes(x, th, aft, bow, .5 * (hw + hz))
                    else:
                        depth, ridge, damp = fleet_scutes(x, th, aft, bow, .5 * (hw + hz))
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
                    clearance = sum(not blocked(x + dx * s, angle + da, side)
                                    for dx in (-.12, 0., .12) for da in (-.09, 0., .09)) / 9
                    clear = ease(clearance) * ease(min(bow - x, x - aft) / .24)
                    if variant == 'C1+A3b':
                        # Issue 3018: a short fade left the last loft ring
                        # standing proud of the recessed plates, a thin
                        # crease around the nose at cam 170. Ease out longer.
                        if locked:
                            clear = ease(clearance) * ease(min((bow - x) / BOW_FADE, (x - aft) / .24))
                        else:
                            # Issue 3451: grow the shell all the way to bow and stern ends (Rule C).
                            clear = (.35 + .65 * ease(clearance)) * ease(min((bow - x) / fade, (x - aft) / (.24 * s)))
                    shift = (tuck * clear * f ** 4, 0., -depth * clear * f)
                    if variant == 'C1+A3b':
                        if locked:
                            # Blend back to the run 2 seat around fittings. In open
                            # skin the trough wraps across the flank, including the
                            # beam where a vertical-only recess gives no relief.
                            stock_depth = profile('A3b', x / s, th, 0.)[0] * s
                            blend = 0. if fitting else ease((clearance - .55) / .45)
                            shift = (0., 0., -(stock_depth + blend * (depth - stock_depth)) * clear * f)
                            damp *= blend * clear * abs(f)
                        else:
                            # Issue 3451: recess radially inward on both dorsal crown and flanks so
                            # transverse scute ridges and wet troughs read across the sunlit back and sides.
                            blend = 0. if fitting else ease((clearance - .35) / .65)
                            # Never push outward into attached parts; inward troughs still approach softly.
                            eff = 0. if fitting else ((blend if depth < 0. else (.25 + .75 * blend)) * clear)
                            if craft:
                                # Keep the narrow dorsal midline directly under CS_spine flush so the
                                # unbroken bone keel never bridges over an air gap, while scutes run
                                # at full relief right up to its flanks.
                                if f > 0. and aft + .05 * (bow - aft) <= x <= bow - .08 * (bow - aft):
                                    eff *= ease((abs(vy) - .06) / .10)
                                shift = (0., -depth * eff * .65 * math.cos(th), -depth * eff * f)
                            else:
                                shift = (0., -depth * eff * .55 * math.cos(th), -depth * eff * f)
                            damp *= (.35 + .65 * blend) * clear
                    # A continuous, rounded crest under the blade roots. Fade
                    # before the head and the mane, without crossing the beam.
                    band = ease((x + .88) / .62) * ease((5.03 - x) / .65)
                    crest = .11 * band * ease((f - .94) / .06) * clear if c11 else 0.
                    # Issue 3451 (Artoo on PR 3459): keep the rollout hulls' lateral flank recess; every
                    # locked (B21_11, B22_11) and older path above sets shift[1] = 0, so they are unchanged.
                    shift = (shift[0], shift[1], shift[2] + crest)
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
                    if c11 and variant == 'C1+A3b':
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
            sample.append((shift, growth, ridge, seam, opening, damp, sac_skin, sac_mouth, relax, clear))

        for poly in mesh.polygons:
            ids = poly.vertices
            x, _, z = poly.center
            region = 'bow' if obj == face or x >= 2.5 * s else 'stern' if x <= -2.5 * s else 'mid'
            buckets = (region, 'belly') if z < -.18 * s else (region,)
            # Leave only actual fitting collars and deliberate joints exposed.
            cut = sum(sample[i][4] for i in ids) * 2 >= len(ids)
            seam = len(ids) <= 4 and sum(sample[i][3] for i in ids) * 2 >= len(ids)
            if not (locked or variant == 'C1+A3b') and max(sample[i][9] for i in ids) < .05:
                continue  # Beyond the sheet's shell stations: the head or tail as drawn.
            poly.material_index = poly.material_index if cut else base + 1 if seam else base
            for bucket in buckets:
                area[bucket][0] += poly.area if poly.material_index == base else 0.
                area[bucket][1] += poly.area
        for v, (shift, *_) in zip(mesh.vertices, sample):
            for axis, delta in enumerate(shift):
                v.co[axis] += delta
        if c11 and variant == 'C1+A3b' and obj == body:
            relax_skin(mesh, [row[8] for row in sample])
        mesh.update()
        _attributes(obj, dict(scute_tone=[.48 + .17 * math.sin(.94 * v.x + .61 * v.z) for v in points],
                              scute_progress=[row[1] for row in sample], scute_ridge=[row[2] for row in sample]))
        if variant == 'C1+A3b':
            _attributes(obj, dict(scute_damp=[row[5] for row in sample],
                                  scute_sac_skin=[row[6] for row in sample],
                                  scute_sac_mouth=[row[7] for row in sample]))

    if craft:
        finish_craft_surfaces(K, kit, body, sections, aft, bow, s, fade, blocked)

    coverage = {region: round(100 * armoured / total, 1) for region, (armoured, total) in area.items() if total}
    if min(coverage.values()) < 80:
        raise ValueError(f'{K.code} {variant}: unexpected exposed body area: {coverage}')
    if c11:
        print(f'[2878] B21_11 {variant} armour {json.dumps(coverage)}', flush=True)
    else:
        print(f'[3018] {K.code} {variant} armour {json.dumps(coverage)}', flush=True)
    return body, face


def finish_craft_surfaces(K, kit, body, sections, aft, bow, s, fade, blocked):
    """Issue 3484: craft-gated (chorus_CS1BA2) finish pass under C1+A3b.

    1. Seats surface hull details (bow fork, sense pores, veins, stern folds) onto the
       sculpted craft scute field so nothing floats over recessed troughs.
    2. Joins the two sealed gill bladders (S1/S2 mount flesh/flesh2) and stern folds into
       carapace with authored gill-band ridge and trough/root scute_damp attributes (dry
       0.66 on crests, wet 0.36 in troughs/roots, zero AO-driven wet).
    3. Authors scute_ridge and root scute_damp on the stern orifice mounts (E1..E4).
    """
    from mathutils import Vector

    def eval_craft(x, y, z):
        sec = sections.get(x) or kit.sec_at(K.hull_sections, x)
        middle = (sec[3] + sec[4]) * .5
        hw = max(1e-6, sec[1] if y >= 0 else sec[2])
        hz = max(1e-6, (sec[4] - sec[3]) * .5)
        vy, vz = y / hw, (z - middle) / hz
        th = math.atan2(vz, vy)
        angle, side = math.atan2(z - middle, abs(y)), 1 if y >= 0 else -1
        fitting = blocked(x, angle, side)
        depth, ridge, damp = craft_scutes(x, th, aft, bow, .5 * (hw + hz))
        f = math.sin(th)
        clearance = sum(not blocked(x + dx * s, angle + da, side)
                        for dx in (-.12, 0., .12) for da in (-.09, 0., .09)) / 9
        clear = (.35 + .65 * ease(clearance)) * ease(min((bow - x) / fade, (x - aft) / (.24 * s)))
        blend = 0. if fitting else ease((clearance - .35) / .65)
        eff = 0. if fitting else ((blend if depth < 0. else (.25 + .75 * blend)) * clear)
        if f > 0. and aft + .05 * (bow - aft) <= x <= bow - .08 * (bow - aft):
            eff *= ease((abs(vy) - .06) / .10)
        shift = Vector((0., -depth * eff * .65 * math.cos(th), -depth * eff * f))
        damp *= (.35 + .65 * blend) * clear
        return shift, ridge, damp

    # 1. Seat surface details flush onto the sculpted craft carapace.
    for name in ('CS_fork_p', 'CS_fork_s', 'CS_sense_pores', 'CS_veins', 'CS_stern_folds'):
        ob = K.coll.objects.get(name)
        if ob is None or ob.type != 'MESH':
            continue
        mesh = ob.data
        inv_m = ob.matrix_world.inverted()
        ridges, damps, tones = [], [], []
        for v in mesh.vertices:
            w = ob.matrix_world @ v.co
            shift, ridge, damp = eval_craft(w.x, w.y, w.z)
            v.co = inv_m @ (w + shift)
            ridges.append(ridge)
            damps.append(damp)
            tones.append(.48 + .17 * math.sin(.94 * w.x + .61 * w.z))
        mesh.update()
        if name == 'CS_stern_folds':
            carapace = kit.mat('carapace')
            for slot in ob.material_slots:
                slot.material = carapace
            _attributes(ob, dict(
                scute_tone=tones,
                scute_progress=[.76] * len(mesh.vertices),
                scute_ridge=ridges,
                scute_damp=damps,
                scute_sac_skin=[0.] * len(mesh.vertices),
                scute_sac_mouth=[0.] * len(mesh.vertices),
            ))

    # 2. Bring the sealed gill bladders (S1/S2) onto the carapace satin shader with
    #    authored gill-band crests (dry 0.66) and valley/root crevices (wet 0.36).
    carapace = kit.mat('carapace')
    x_front = 0.25 * K.length
    x_back = -0.33 * K.length
    span = max(1e-6, x_front - x_back)
    band_as = tuple(0.12 + 0.74 * b / 5.0 for b in range(6))
    valley_as = tuple(0.12 + 0.74 * (b + 0.5) / 5.0 for b in range(5))
    for fid in ('S1', 'S2'):
        for suf in ('_mount_flesh', '_mount_flesh2'):
            ob = K.coll.objects.get(fid + suf)
            if ob is None or ob.type != 'MESH':
                continue
            for slot in ob.material_slots:
                if slot.material and slot.material.name in ('flesh', 'flesh2'):
                    slot.material = carapace
            mesh = ob.data
            tones, progs, ridges, damps = [], [], [], []
            for v in mesh.vertices:
                w = ob.matrix_world @ v.co
                a = (x_front - w.x) / span
                band_r = max(math.exp(-((a - ab) / .055) ** 2) for ab in band_as)
                val_d = max(math.exp(-((a - av) / .050) ** 2) for av in valley_as)
                # Measure how close the vertex sits to the hull surface so the root roll
                # and bladder foot carry wet satin damp while outer gill ribs stay dry satin.
                sec = kit.sec_at(K.hull_sections, w.x)
                middle = (sec[3] + sec[4]) * .5
                hw = max(1e-6, sec[1] if w.y >= 0 else sec[2])
                hz = max(1e-6, (sec[4] - sec[3]) * .5)
                vy, vz = abs(w.y) / hw, (w.z - middle) / hz
                pexp = K.p_top if vz >= 0. else K.p_bot
                rho = (vy ** pexp + abs(vz) ** pexp) ** (1. / pexp)
                root_d = 1. - ease((rho - .98) / .10)
                # Taper damp off cleanly ahead of the first gill band so the closed sphincter
                # pucker stays crisp without flaring.
                in_gills = ease((a - .05) / .07) * ease((.95 - a) / .07)
                damp = min(1., max(val_d * .78 * in_gills, root_d * .84))
                ridge = band_r * in_gills * (1. - .5 * root_d)
                tones.append(.48 + .14 * ridge)
                progs.append(.76)
                ridges.append(ridge)
                damps.append(damp)
            _attributes(ob, dict(
                scute_tone=tones,
                scute_progress=progs,
                scute_ridge=ridges,
                scute_damp=damps,
                scute_sac_skin=[0.] * len(mesh.vertices),
                scute_sac_mouth=[0.] * len(mesh.vertices),
            ))

    # 3. Author scute_ridge and root scute_damp on the stern orifice carapace mounts (E1..E4).
    x_stern = -0.47 * K.length
    for k in range(1, 5):
        for suf in ('_mount_flesh', '_mount_flesh2'):
            ob = K.coll.objects.get(f'E{k}{suf}')
            if ob is None or ob.type != 'MESH':
                continue
            mesh = ob.data
            tones, progs, ridges, damps = [], [], [], []
            for v in mesh.vertices:
                w = ob.matrix_world @ v.co
                # Root cone entering the stern hull carries damp; exposed muscle folds stay dry satin.
                root_d = ease((w.x - (x_stern - .025 * K.length)) / (.035 * K.length))
                ridge = (1. - root_d) * (.70 if suf == '_mount_flesh2' else .35)
                tones.append(.48 + .12 * ridge)
                progs.append(.76)
                ridges.append(ridge)
                damps.append(.72 * root_d)
            _attributes(ob, dict(
                scute_tone=tones,
                scute_progress=progs,
                scute_ridge=ridges,
                scute_damp=damps,
                scute_sac_skin=[0.] * len(mesh.vertices),
                scute_sac_mouth=[0.] * len(mesh.vertices),
            ))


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

    locked = K.code == 'chorus_C14'
    carapace = kit.mat('carapace')
    for prefixes, centre, axis, radius, stop, start in domes:
        (prefix,) = prefixes
        # B21_11 names the sac's own flesh. Other sheets name the dome's
        # prefix (fid + '_') or the bulb itself (C14's fid + '_mount_hide').
        names = (prefix + 'mount_flesh', prefix)
        obj = next((K.coll.objects[n] for n in names if n in K.coll.objects), None)
        if obj is None:
            raise ValueError(f'{K.code}: no sac skin {names[0]} under its grown chitin')
        mesh = obj.data
        centre, axis = Vector(centre), Vector(axis)
        idx = len(mesh.materials)
        mesh.materials.append(carapace)
        samples = []
        for v in mesh.vertices:
            d = v.co - centre
            axial = d.dot(axis)
            radial = (d - axis * axial).length
            polar = math.atan2(radial, axial)
            if locked:
                # Work only on the exposed dome, not on the attached root rolls
                # (the crown pore and its lip are other objects).
                weight = ease((polar - start) / .14) * ease((stop - polar) / .21)
                if axial < radius * .28:
                    weight = 0.
            else:
                # Issue 3451: extend carapace relief smoothly down through the root collar so
                # flank domes and hanging sacs never wear dark charcoal gasket rings.
                weight = ease((polar - start) / .14) * ease((stop + .35 - polar) / .28)
                weight *= ease((axial + radius * .15) / (radius * .45))
            phase = (polar - start) * math.tau / .38
            ridge = (.5 + .5 * math.cos(phase)) ** 2
            if weight > 0:
                v.co += d.normalized() * (radius * weight * (.018 + .039 * ridge))
            damp = max(ease((radius * .35 - axial) / (radius * .45)) * .75, (1. - ridge) * weight * .65) if not locked else 0.
            samples.append((weight, ridge, damp))
        for f in mesh.polygons:
            if not locked or sum(samples[i][0] for i in f.vertices) > .25 * len(f.vertices):
                f.material_index = idx
        mesh.update()
        attrs = dict(scute_tone=[.47 + .12 * ridge for _, ridge, _ in samples],
                     scute_progress=[1. - ridge for _, ridge, _ in samples],
                     scute_ridge=[ridge * weight for weight, ridge, _ in samples])
        if not locked:
            attrs['scute_damp'] = [damp for _, _, damp in samples]
            # Bring the sac's companion root-roll collar (mount_flesh2) into the same carapace zone.
            collar = K.coll.objects.get(prefix + 'mount_flesh2')
            if collar is not None and collar.type == 'MESH':
                for slot in collar.material_slots:
                    if slot.material and slot.material.name in ('flesh', 'flesh2'):
                        slot.material = carapace
        _attributes(obj, attrs)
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
