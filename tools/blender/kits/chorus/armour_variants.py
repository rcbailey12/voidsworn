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


# Issue 3551: real sculpted anatomical relief and zone masks for Chorus exteriors
# (R558 one model, zero painted-on detail; R542 palette bounds).
# Breathing/sensory pore stations along the scalloped dorsal-shoulder plate margin:
# (normalized station u in [-5.45, 7.90], angular offset below plate margin, radius, bio_lit).
BIO_PORES = (
    (-4.15, -.11, .28, False),
    (-2.95, -.09, .32, True),
    (-1.60, -.12, .27, False),
    (-.25, -.10, .34, True),
    (1.20, -.11, .29, False),
    (2.55, -.09, .33, True),
    (3.95, -.12, .28, False),
    (5.30, -.10, .31, True),
    (6.45, -.11, .26, False),
)

# Segmented dorsal carapace plate stations (wrapping across the sunlit dorsal crown
# and prow shield so B21_11 / B22_11 and fleet hulls share crisp stepped chitin shields).
DORSAL_PLATES = (
    (-4.55, .44, .058),
    (-3.20, .48, .064),
    (-1.75, .52, .068),
    (-.20, .50, .066),
    (1.35, .48, .065),
    (2.85, .52, .068),
    (4.35, .46, .062),
    (5.75, .42, .054),
    (6.95, .36, .044),
)


def dorsal_plate_margin(u):
    """Scalloped dorsal-to-flank carapace margin in sin(th), lowering toward the armored prow."""
    prow_drop = .52 * ease((u - 3.3) / 3.4)
    scallop = .11 * math.sin(2.45 * u + .45) + .065 * math.cos(4.15 * u - .30)
    return .26 + scallop - prow_drop


def bio_surface_features(u, th, local_r, ridge, damp, craft=False):
    """Compute real sculpted surface relief and anatomical attributes for Chorus skin.

    Returns (extra_depth, plate, seam, pore, bio, plate_tone):
      - extra_depth: signed radial recess (>0 recesses inward, <0 raises subtle lip)
        combining the scalloped shoulder-margin groove/lip, deeper narrow inter-plate
        vascular channel, and recessed breathing/sensory pore cups (R558).
      - plate: 0..1 mask separating hardened calcified dorsal & prow chitin armor
        plates (1.0) from drier striated fibrous flank skin (0.0).
      - seam: 0..1 mask for deep recessed dark crimson-umber vascular/sinew seams
        between shell plates and along the dorsal-to-flank margin.
      - pore: 0..1 mask for sculpted breathing/sensory pore cups.
      - bio: 0..1 mask for controlled sparse murky olive-amber bioluminescent nodes
        nestled deep inside selected pore centers (strictly 0 on craft per R259).
      - plate_tone: 0..1 stepped per-plate tonal shift so neighboring shields read as
        distinct overlapping plates rather than one continuous smeared gradient.
    """
    s = math.sin(th)
    margin = dorsal_plate_margin(u)
    dist_margin = s - margin
    # Hardened dorsal & prow chitin plate shield vs drier striated flank skin.
    plate = ease((dist_margin + .06) / .16)
    # Sculpted overhanging carapace lip just above the margin + recessed vascular groove along it.
    margin_groove = math.exp(-((dist_margin + .025) / .055) ** 2)
    margin_lip = math.exp(-((dist_margin - .075) / .070) ** 2)

    # Stepped per-plate tonal ID aligned with scute/plate intervals along u.
    band_pos = (u + .42 * (1. - s) + .12 * math.sin(2. * th + .3)) / 1.48
    cell = math.floor(band_pos)
    frac = band_pos - cell
    t0 = .5 + .42 * math.sin(1.73 * cell + .61)
    t1 = .5 + .42 * math.sin(1.73 * (cell + 1.) + .61)
    blend_cell = ease((frac - .88) / .12)
    plate_tone = t0 + (t1 - t0) * blend_cell

    # Real recessed breathing/sensory pore cups along the shoulder margin and aft scute corners.
    pore = 0.
    pore_rim = 0.
    bio = 0.
    if not craft:
        for pu, p_off, prad, has_node in BIO_PORES:
            du = (u - pu) / prad
            if abs(du) > 2.4:
                continue
            target_s = margin + p_off
            ds = (s - target_s) / .085
            if abs(ds) > 2.4:
                continue
            r2 = du * du + ds * ds
            cup = math.exp(-r2 * 1.45)
            rim_band = math.exp(-((math.sqrt(r2) - 1.05) / .34) ** 2)
            if cup > pore:
                pore = cup
            if rim_band > pore_rim:
                pore_rim = rim_band
            if has_node and cup > .22:
                node_core = ease((cup - .42) / .48)
                if node_core > bio:
                    bio = node_core

    # Deep recessed vascular/sinew seam: inter-plate trough peak + scalloped shoulder groove + pore pits.
    trough_seam = ease((damp - .34) / .52)
    seam = min(1., max(trough_seam * .95, margin_groove * .92, pore * .70))

    # Scale geometric displacement proportionally to local radius (safe on 1.6-unit craft to 28-unit titan).
    scale_r = local_r / 2.35 if craft else max(.08, local_r / 2.35)
    groove_d = .034 * margin_groove - .015 * margin_lip
    trough_d = .018 * trough_seam * (1. - .35 * ridge)
    pore_d = .028 * pore - .009 * pore_rim
    extra_depth = (groove_d + trough_d + pore_d) * scale_r
    return extra_depth, plate, seam, pore, bio, plate_tone


def dorsal_crown_scutes(u, th):
    """Segmented dorsal chitin plate ridges for B21_11 / B22_11 across their sunlit back (issue 3551)."""
    s = math.sin(th)
    crown = ease((s - .42) / .30)
    if crown <= 0.:
        return 0., 0., 0.
    along = u + .36 * (1. - s) + .11 * math.sin(2. * th + .35)
    hollow = 0.
    lip = 0.
    damp = 0.
    for i, (station, width, depth) in enumerate(DORSAL_PLATES):
        root = station + .14 * math.sin(2. * th + .71 * i)
        w = width * (1. + .16 * math.cos(2. * th + .83 * i))
        d = (along - root) / w
        hollow = max(hollow, depth * (1. - ease(abs(d) / (1. if d < 0 else .55))))
        lip = max(lip, 1. - ease(abs(d - .86) / .46))
        damp = max(damp, 1. - ease(abs(d) / .40))
    return crown * (hollow - .022 * lip), crown * lip, crown * damp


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
        if variant == 'C1+A3b':
            author_carapace_parts(K, kit, craft=(K.code == 'chorus_CS1BA2'))
        # Drop mass-table entries whose stock objects were replaced by the grown skin
        # (e.g. armour_shell, stock face/blade_row/sacs on B21_11) so build.py fit writes cleanly.
        K.masses[:] = [m for m in K.masses if m.get('obj') is not None and m.get('obj') in bpy.data.objects]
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
            plate = 0.
            seam = 0.
            pore = 0.
            bio = 0.
            plate_tone = .48 + .17 * math.sin(.94 * x + .61 * z)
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
                    growth, seam_flag = .76, False
                    plate = ease((math.sin(th) + .55) / .55) * ease((collar - .05) / .24)
                    seam = max(ease((damp - .35) / .5), ease((.22 - collar) / .18) * ease((.94 - rho) / .12))
                else:
                    depth, _, growth, ridge, seam_flag = profile(variant, station, th, 0.)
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
                u_norm = -5.45 + 13.35 * (x - aft) / max(1e-6, bow - aft)
                local_r = .5 * (hw + hz)
                if variant == 'C1+A3b':
                    if locked:
                        depth, ridge, damp = scaled_scutes(x, th, s)
                        d_depth, d_ridge, d_damp = dorsal_crown_scutes(u_norm, th)
                        depth += d_depth * s
                        ridge = max(ridge, d_ridge)
                        damp = max(damp, d_damp)
                    elif craft:
                        depth, ridge, damp = craft_scutes(x, th, aft, bow, local_r)
                    else:
                        depth, ridge, damp = fleet_scutes(x, th, aft, bow, local_r)
                    extra_d, plate, seam, pore, bio, plate_tone = bio_surface_features(
                        u_norm, th, local_r, ridge, damp, craft=craft)
                    tuck, growth, seam_flag = 0., .76, False
                else:
                    depth, tuck, growth, ridge, seam_flag = profile(variant, x, th, math.hypot(vy, vz) - 1.)
                    extra_d = 0.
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
                            eff_extra = 0. if fitting else (blend * clear * extra_d)
                            base_z = -(stock_depth + blend * (depth - stock_depth)) * clear * f
                            shift = (0., -eff_extra * .35 * math.cos(th), base_z - eff_extra * f)
                            damp = max(damp * blend * clear * abs(f), seam * .65 * blend * clear)
                            pore *= blend * clear
                            bio *= blend * clear
                        else:
                            # Issue 3451/3551: recess radially inward on both dorsal crown and flanks so
                            # transverse scute ridges, scalloped shoulder seams, pores and wet troughs read.
                            blend = 0. if fitting else ease((clearance - .35) / .65)
                            # Never push outward into attached parts; inward troughs still approach softly.
                            total_d = depth + extra_d
                            eff = 0. if fitting else ((blend if total_d < 0. else (.25 + .75 * blend)) * clear)
                            if craft:
                                # Keep the narrow dorsal midline directly under CS_spine flush so the
                                # unbroken bone keel never bridges over an air gap, while scutes run
                                # at full relief right up to its flanks.
                                if f > 0. and aft + .05 * (bow - aft) <= x <= bow - .08 * (bow - aft):
                                    eff *= ease((abs(vy) - .06) / .10)
                                shift = (0., -total_d * eff * .65 * math.cos(th), -total_d * eff * f)
                            else:
                                shift = (0., -total_d * eff * .55 * math.cos(th), -total_d * eff * f)
                            damp *= (.35 + .65 * blend) * clear
                            pore *= blend * clear
                            bio *= blend * clear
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
                        sac_fold = bulge * ease((1.10 - r) / .24)
                        damp = max(damp, sac_fold)
                        seam = max(seam, sac_fold * .88)
                        if not craft:
                            bio = max(bio, .55 * ease((sac_fold - .52) / .38))
                    shift = shoulder
                    if c11 and variant == 'C1+A3b':
                        point = Vector((x, y, z))
                        lift, fold, carry, sac_skin, sac_mouth = flank_relief(point, seats)
                        root_lift, root_fold = root_relief(point, roots)
                        # Retain the run 4 plates, but let their lips get
                        # shallower where they run down into soft tissue.
                        shift = Vector(shift) * (1 - .69 * carry) + lift + root_lift
                        damp = max(damp * (1 - carry), fold, root_fold)
                        # Soft flank sacs stay fibrous hide with crimson-umber root creases and
                        # dim murky olive-amber bioluminescent traces deep in sac seams/mouths.
                        plate *= (1. - .85 * carry)
                        seam = max(seam * (1. - .55 * carry), .90 * fold, .85 * root_fold)
                        pore *= (1. - carry)
                        bio = max(bio * (1. - carry),
                                  .52 * ease((fold - .45) / .40),
                                  .45 * ease((sac_mouth - .58) / .36))
                        # Smooth the whole re-meshed patch, fading out at its edge.
                        relax = max(ease((SAC_REACH - min((point - c).length / r for c, _, _, _, r in seats)) / .45),
                                    carry)
                # Stock fittings still own their holes. The skin beneath their
                # footprints stays put and stays plated instead of opening
                # a bare halo the size of a projected fitting.
                opening = False
                seam_flag = seam_flag and not fitting
            sample.append((shift, growth, ridge, seam_flag, opening, damp, sac_skin, sac_mouth, relax, clear,
                           plate, seam, pore, bio, plate_tone))

        for poly in mesh.polygons:
            ids = poly.vertices
            x, _, z = poly.center
            region = 'bow' if obj == face or x >= 2.5 * s else 'stern' if x <= -2.5 * s else 'mid'
            buckets = (region, 'belly') if z < -.18 * s else (region,)
            # Leave only actual fitting collars and deliberate joints exposed.
            cut = sum(sample[i][4] for i in ids) * 2 >= len(ids)
            seam_f = len(ids) <= 4 and sum(sample[i][3] for i in ids) * 2 >= len(ids)
            if not (locked or variant == 'C1+A3b') and max(sample[i][9] for i in ids) < .05:
                continue  # Beyond the sheet's shell stations: the head or tail as drawn.
            poly.material_index = poly.material_index if cut else base + 1 if seam_f else base
            for bucket in buckets:
                area[bucket][0] += poly.area if poly.material_index == base else 0.
                area[bucket][1] += poly.area
        for v, (shift, *_) in zip(mesh.vertices, sample):
            for axis, delta in enumerate(shift):
                v.co[axis] += delta
        if c11 and variant == 'C1+A3b' and obj == body:
            relax_skin(mesh, [row[8] for row in sample])
        mesh.update()
        _attributes(obj, dict(scute_tone=[row[14] for row in sample],
                              scute_progress=[row[1] for row in sample], scute_ridge=[row[2] for row in sample]))
        if variant == 'C1+A3b':
            _attributes(obj, dict(scute_damp=[row[5] for row in sample],
                                  scute_sac_skin=[row[6] for row in sample],
                                  scute_sac_mouth=[row[7] for row in sample],
                                  scute_plate=[row[10] for row in sample],
                                  scute_seam=[row[11] for row in sample],
                                  scute_pore=[row[12] for row in sample],
                                  scute_bio=[row[13] for row in sample]))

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
                scute_plate=[.25] * len(mesh.vertices),
                scute_seam=[ease((d - .32) / .52) for d in damps],
                scute_pore=[0.] * len(mesh.vertices),
                scute_bio=[0.] * len(mesh.vertices),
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
                sec = kit.sec_at(K.hull_sections, max(aft, min(bow, w.x)))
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
                scute_plate=[.85 * r for r in ridges],
                scute_seam=[ease((d - .30) / .52) for d in damps],
                scute_pore=[0.] * len(mesh.vertices),
                scute_bio=[0.] * len(mesh.vertices),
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
                scute_plate=[.55 * r for r in ridges],
                scute_seam=[ease((d - .28) / .52) for d in damps],
                scute_pore=[0.] * len(mesh.vertices),
                scute_bio=[0.] * len(mesh.vertices),
            ))


def author_carapace_parts(K, kit, craft=False):
    """Ensure every carapace-material part/fold carries anatomical bio-contrast attributes (issue 3551)."""
    xs = [row[0] for row in K.hull_sections]
    aft, bow = min(xs), max(xs)
    span_x = max(1e-6, bow - aft)
    for ob in K.coll.objects:
        if ob.type != 'MESH' or ob.get('inside'):
            continue
        if not any(sl.material and sl.material.name == 'carapace' for sl in ob.material_slots):
            continue
        mesh = ob.data
        if mesh.attributes.get('scute_plate') is not None:
            continue
        tones, progs, ridges, damps, plates, seams, pores, bios = [], [], [], [], [], [], [], []
        for v in mesh.vertices:
            w = ob.matrix_world @ v.co
            sec = kit.sec_at(K.hull_sections, max(aft, min(bow, w.x)))
            mid = .5 * (sec[3] + sec[4])
            hw = max(1e-6, sec[1] if w.y >= 0 else sec[2])
            hz = max(1e-6, .5 * (sec[4] - sec[3]))
            vy, vz = w.y / hw, (w.z - mid) / hz
            th = math.atan2(vz, vy)
            u_norm = -5.45 + 13.35 * (w.x - aft) / span_x
            margin = dorsal_plate_margin(u_norm)
            s = math.sin(th)
            # Dorsal/prow folds & hoods carry hardened chitin plates; lower collars stay fibrous flank hide.
            pl = ease((s - margin + .12) / .24)
            # Root contact against the hull surface reads as a recessed crimson-umber sinew seam.
            rho = math.hypot(vy, vz)
            root_seam = ease((1.06 - rho) / .14)
            r_val = ease((rho - 1.04) / .16) * pl
            tones.append(.48 + .20 * math.sin(.87 * w.x + .53 * w.z))
            progs.append(.76)
            ridges.append(r_val)
            damps.append(.72 * root_seam)
            plates.append(pl)
            seams.append(.88 * root_seam)
            pores.append(0.)
            bios.append(0.)
        attrs = dict(
            scute_plate=plates,
            scute_seam=seams,
            scute_pore=pores,
            scute_bio=bios,
        )
        if mesh.attributes.get('scute_tone') is None:
            attrs['scute_tone'] = tones
        if mesh.attributes.get('scute_progress') is None:
            attrs['scute_progress'] = progs
        if mesh.attributes.get('scute_ridge') is None:
            attrs['scute_ridge'] = ridges
        if mesh.attributes.get('scute_damp') is None:
            attrs['scute_damp'] = damps
        if mesh.attributes.get('scute_sac_skin') is None:
            attrs['scute_sac_skin'] = [0.] * len(mesh.vertices)
        if mesh.attributes.get('scute_sac_mouth') is None:
            attrs['scute_sac_mouth'] = [0.] * len(mesh.vertices)
        _attributes(ob, attrs)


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
            r_denom45 = max(1e-6, radius * .45)
            r_denom36 = max(1e-6, radius * .36)
            damp = max(ease((radius * .35 - axial) / r_denom45) * .75, (1. - ridge) * weight * .65) if not locked else ease((radius * .40 - axial) / r_denom45) * .65
            root_crease = ease((radius * .34 - axial) / r_denom36)
            seam = min(1., max(damp * .90, (1. - ridge) * weight * .72))
            bio = .42 * ease((root_crease - .52) / .42) if not locked else .35 * ease((root_crease - .56) / .38)
            samples.append((weight, ridge, damp, seam, bio))
        for f in mesh.polygons:
            if not locked or sum(samples[i][0] for i in f.vertices) > .25 * len(f.vertices):
                f.material_index = idx
        mesh.update()
        attrs = dict(scute_tone=[.47 + .18 * ridge for _, ridge, _, _, _ in samples],
                     scute_progress=[1. - ridge for _, ridge, _, _, _ in samples],
                     scute_ridge=[ridge * weight for weight, ridge, _, _, _ in samples],
                     scute_plate=[.88 * weight * (.45 + .55 * ridge) for weight, ridge, _, _, _ in samples],
                     scute_seam=[seam for _, _, _, seam, _ in samples],
                     scute_pore=[0.] * len(samples),
                     scute_bio=[bio for _, _, _, _, bio in samples])
        if not locked:
            attrs['scute_damp'] = [damp for _, _, damp, _, _ in samples]
            # Bring the sac's companion root-roll collar (mount_flesh2) into the same carapace zone.
            collar = K.coll.objects.get(prefix + 'mount_flesh2')
            if collar is not None and collar.type == 'MESH':
                for slot in collar.material_slots:
                    if slot.material and slot.material.name in ('flesh', 'flesh2'):
                        slot.material = carapace
        else:
            attrs['scute_damp'] = [damp for _, _, damp, _, _ in samples]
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
    damp_l = bm.verts.layers.float.get('scute_damp')
    plate_l = bm.verts.layers.float.get('scute_plate')
    seam_l = bm.verts.layers.float.get('scute_seam')
    pore_l = bm.verts.layers.float.get('scute_pore')
    bio_l = bm.verts.layers.float.get('scute_bio')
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
        # Issue 3551: subtly varied spine-quill bases (per-blade calcified tone + dark
        # crimson-umber vascular root socket at the collar, transitioning to dark horn tip).
        blade_tone = .28 + .52 * ((i * 37 + 11) % 7) / 6.0
        for v in boundary:
            if seam_l is not None:
                v[seam_l] = max(v[seam_l], .85)
            if damp_l is not None:
                v[damp_l] = max(v[damp_l], .78)
            if plate_l is not None:
                v[plate_l] = .30
        # Ease out wide and low at the plate, then narrow into the swept tip.
        for t, radius in ((.06, .72), (.18, .52), (.36, .36), (.58, .24), (.78, .145), (.93, .052)):
            centre = root.lerp(tip, t) + aft * (sweep * (t ** 1.55 - t))
            inner = []
            # Subtle flared organic quill-base collar at t <= 0.18 with alternating rib pinch.
            collar_flare = 1.0 + (.085 if t <= .07 else .035 if t <= .20 else 0.)
            for v in boundary:
                delta = v.co - root
                a = math.atan2(delta.dot(across) / 1.38, delta.dot(aft) / 1.92)
                rib_mod = 1.0 + (.06 * math.sin(4. * a + i * 1.1) if t <= .22 else 0.)
                flare = width * (aft * (1.92 * math.cos(a)) + across * (1.38 * math.sin(a)))
                offset = delta.lerp(flare, ease(t / .36)) * (radius * collar_flare * rib_mod)
                u = bm.verts.new(centre + offset)
                u[tone] = blade_tone
                u[progress] = min(1., .35 + .65 * t)
                u[ridge] = .35 + .65 * ease((t - .12) / .55)
                if damp_l is not None:
                    u[damp_l] = .76 * (1. - ease((t - .04) / .24))
                if plate_l is not None:
                    u[plate_l] = .35 + .65 * ease((t - .06) / .26)
                if seam_l is not None:
                    u[seam_l] = .82 * (1. - ease((t - .03) / .22))
                if pore_l is not None:
                    u[pore_l] = 0.
                if bio_l is not None:
                    u[bio_l] = 0.
                # Keep the inner offset inside the narrow blade instead of
                # pushing a full hull-width liner through its opposite face.
                u[weights][lining.index] = min(1., .65 * width * radius / shell.thickness)
                inner.append(u)
            for j, a in enumerate(ring):
                k = (j + 1) % len(ring)
                plate((a, ring[k], inner[k], inner[j]))
            ring = inner
        point = bm.verts.new(tip)
        point[tone] = blade_tone
        point[progress] = 1.
        point[ridge] = 1.
        if damp_l is not None:
            point[damp_l] = 0.
        if plate_l is not None:
            point[plate_l] = 1.
        if seam_l is not None:
            point[seam_l] = 0.
        if pore_l is not None:
            point[pore_l] = 0.
        if bio_l is not None:
            point[bio_l] = 0.
        point[weights][lining.index] = 0.
        for j, a in enumerate(ring):
            plate((a, ring[(j + 1) % len(ring)], point))
        if any(not e.is_manifold for v in (*boundary, point) for e in v.link_edges):
            raise ValueError(f'{variant}: blade {i + 1} is not welded into its plate')
    bm.to_mesh(body.data)
    bm.free()
    body.data.update()
    print(f'[2878] B21_11 {variant}: {len(layout)} crest-welded blades', flush=True)
