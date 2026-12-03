"""B21_11 armour studies. The shell is sculpted into the existing skin mesh."""

import json
import math
import os
from pathlib import Path
from struct import pack, unpack

from chorus.plates import _attributes, body_keepouts

ARMOUR = ('A1', 'A2', 'A3')
REGIONS = ('bow', 'mid', 'stern', 'belly')


def preview_variant():
    variant = os.environ.get('R209_LOOK_VARIANT')
    if variant not in ARMOUR or Path(os.environ.get('R209_SHIP', '')).name != 'chorus_C11.json':
        raise ValueError('A1 to A3 are private Chorus B21_11 armour variants')
    from contrast_pilot import require_preview
    root = os.environ.get('R209_PAINT_ROOT')
    if not root or os.environ.get('R209_PAINT_VARIANT'):
        raise ValueError(f'{variant} needs its own preview paint root and no contrast pilot')
    require_preview(root)
    return variant


def ease(value):
    t = min(1., max(0., value))
    return t * t * (3 - 2 * t)


def profile(variant, x, th, swell):
    """Return recess, longitudinal tuck, growth, ridge and exposed seam.

    The radial datum is the old skin. Make the shell stand proud by recessing
    its roots, never by stacking loose plates above that datum.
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
        if variant == 'A3':
            keep_port_tear_collar(K, shell)
        for obj in ((skirt,) if variant == 'A3' else (shell, skirt)):
            if obj is not None:
                bpy.data.objects.remove(obj, do_unlink=True)
        grow(K, kit, variant)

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


def grow(K, kit, variant):
    body = K.coll.objects[f'{K.code}_hull']
    face = K.coll.objects['face']
    sections = {unpack('f', pack('f', row[0]))[0]: row for row in K.hull_sections}
    blocked = body_keepouts(K, kit.sec_at, skip=('face', 'wound_lip'), keep=('blade_row',),
                            reach=.16, bury=.06, cell=(.08, .05))
    area = {region: [0., 0.] for region in REGIONS}
    aft, bow = min(sections), max(sections)

    for obj in (body, face):
        mesh = obj.data
        mesh.materials.append(kit.mat('carapace'))
        mesh.materials.append(kit.mat('flesh2'))
        points = [v.co.copy() for v in mesh.vertices]
        sample = []
        for x, y, z in points:
            if obj == face:
                # Follow the head dome up to the existing throat holes. Do not
                # move the mouth collar, the dome-to-body boundary, or its rim.
                collar = min(math.hypot(abs(y) - 1.22, z + .28) - .82, 2.6 - abs(y))
                rho = math.hypot(y / 2.6, (z + .09) / 2.09)
                th = math.atan2(z + .09, y)
                depth, _, growth, ridge, seam = profile(variant, bow + 1.45 * (1 - rho), th, 0.)
                fade = ease(collar / .24) * ease((1 - rho) / .14) * ease(rho / .22)
                shift = (-depth * fade, 0., 0.)
                opening = collar < .095 and rho < .94
            else:
                sec = sections[x]
                middle = (sec[3] + sec[4]) * .5
                vy, vz = y / (sec[1] if y >= 0 else sec[2]), (z - middle) / ((sec[4] - sec[3]) * .5)
                th = math.atan2(vz, vy)
                fitting = blocked(x, math.atan2(z - middle, abs(y)), 1 if y >= 0 else -1)
                depth, tuck, growth, ridge, seam = profile(variant, x, th, math.hypot(vy, vz) - 1.)
                # Keep the beam (the plan silhouette), end sections, and
                # fittings fixed. Recess toward the core, not away from it.
                f = math.sin(th)
                clear = 0. if fitting else ease(min(bow - x, x - aft) / .24)
                shift = (tuck * clear * f ** 4, 0., -depth * clear * f)
                # Stock fittings still own their holes. The skin beneath their
                # footprints stays put and stays plated instead of opening
                # a bare halo the size of a projected fitting.
                opening = False
                seam = seam and not fitting
            sample.append((shift, growth, ridge, seam, opening))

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
        for v, (shift, _, _, _, _) in zip(mesh.vertices, sample):
            for axis, delta in enumerate(shift):
                v.co[axis] += delta
        mesh.update()
        _attributes(obj, dict(scute_tone=[.48 + .17 * math.sin(.94 * v.x + .61 * v.z) for v in points],
                              scute_progress=[row[1] for row in sample], scute_ridge=[row[2] for row in sample]))

    coverage = {region: round(100 * armoured / total, 1) for region, (armoured, total) in area.items()}
    if min(coverage.values()) < 80:
        raise ValueError(f'{variant}: unexpected exposed body area: {coverage}')
    print(f'[2878] B21_11 {variant} armour {json.dumps(coverage)}', flush=True)
    return body, face
