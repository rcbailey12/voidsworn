# Sunward Crusade (`voidsworn`) part shapes (issue 738, the Daybreak flagship build sheet voidsworn_S8; RULEBOOK 4.5: every
# faction its own kit, only the invisible plumbing in tools/blender/kits/shared/geom.py is shared).
# The faction sheet (docs/playbooks/factions.md, Sunward Crusade): "a black iron blade with burning spires"; forged, heavy,
# vertical; broadside gun decks in long straight rows; big engine bells, ember orange, deep-set; plate with rivet lines, never
# rust; black iron, frost-white markings, bright ember (windows, engines, and the spires, which glow because they shed the
# reactor's heat); the spires are radiators, never steeples (no crosses, no statues); never blue light. Lore (lore bible 2.5):
# "old manual gun decks", unaugmented crews, no AI. Ryan's part rules (R217, R218, R221) hold for every type: an engine reads as
# an engine, a gun has a base, a mount and a muzzle that say how it fires, every part carries the ship's detail level (R224).
#   gun          (R221) built from the weapon it carries (data.js W, FAC_WNAMES.voidsworn, godot/fx/fx_weapons.gd looks):
#                broadside (hbattery, the Heavy sear broadside, look 'macro'): a heavy short gun in a deep round armoured port
#                  on the flank, a ball mantlet set back in the port, a finned heat jacket, a flared muzzle with an ember-hot bore
#                sear turret (turret, the Sear turret, look 'las'): a forged faceted turret on a riveted barbette ring, one heavy
#                  focusing emitter in a block mantlet (stacked cooling rings, a lens collar, an ember lens deep in the bore),
#                  ember-slatted radiator fins on its bustle (a las weapon sheds heat like the ship's spires)
#                spark flak (flak, look 'flak'): a squat forged drum turret, two short barrels in slotted cooling sleeves with
#                  muzzle brakes, an ammunition drum on each cheek, elevating high for craft
#   engine_bell  a big riveted drum with banded plates and a heavy mount collar, a deep bell with stiffener rings and a rolled
#                lip, an ember lining, a hot throat and a glowing plug cone deep inside (S8: two big ember bells)
#   radiator     a radiator spire (never a steeple or a mast): a forged root socket, a column of iron posts round a dark core,
#                a stack of flat radiator fins out to each side glowing ember, rivet lines, a forged cap, gusset braces; four
#                profiles so no two neighbours match (pack.md: "not exactly the same shape for every ship")
#   hatch, hatchbox, vent, lamp, slit, thruster, plate_slab, forged_plates: the Sunward versions (forged round hatches with
#                studs, armoured deck housings, heat louvres, frost-white lamps, ember window slits, round thruster throats
#                with depth (R244), forged plates with rivet lines in ordered rows and sleek triangles on the flat fields (R243))
# Local frame of every part: +X forward (the aim, or the engine's thrust direction), +Y left, +Z up (the mount normal).
# Roles: 'mount' parts may sit into the hull; every other role must stay clear of it; 'turn' (turret guns, R219) turns.
# Materials: the Sunward rows are this kit's own (MATS below; the ship file merges them into the sheet kit's table before it
# builds, so the shared tools/blender/build_sheets/kit.py is untouched), plus the shared dark, glow, ember and steel.
import math
import os
import sys
from mathutils import Vector, Matrix

sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'shared')))
from geom import Part, P, D, frame, revolve, prism, octa, block, moved, ring_band, rod  # noqa: E402,F401
import geom  # noqa: E402

# R226: the part kinds that are machines (a machine never crosses a seam; it rides whole with one piece). Radiator spires are
# structure: they belong to the spire line, which snaps off as one piece along its own peel (factions.md "How it breaks").
MACHINES = ('gun', 'engine', 'thruster', 'spinal')   # spinal: the Oath lance (issue 1157) rides whole with one piece

# The Sunward colour zones (factions.md: black iron, frost-white markings, bright ember; never rust, never blue light), in the
# sheet kit's format (rgb, emission strength). Schematic; the Sunward paint stack (paint_direction_2026_11/sunward.md) finishes
# them. METALLIC: the rows the sheet renders as worked metal.
MATS = {
    'siron': ((0.047, 0.045, 0.044), 0),     # black iron plate
    'siron2': ((0.026, 0.025, 0.025), 0),    # darker recessed iron (sockets, frames, the second plate family)
    'sworn': ((0.15, 0.147, 0.142), 0),      # worked bright iron: rivets, bands, rims, machinery
    'embar': ((1.0, 0.36, 0.07), 1.2),       # ember radiator fins and hot lenses (the spires shed the reactor's heat); 1.2 keeps it ember, not lemon
    'frost': ((0.9, 0.92, 0.92), 0.6),       # frost-white running points (paint direction 5), never blue over green
    'gallery': ((0.72, 0.36, 0.13), 0),      # inside: the gun crews' galleries, ember-lit (factions.md "Inside")
    'sun_bronze': ((0.28, 0.13, 0.048), 0),  # R548: aged forged bronze (dorsal sun-disc crest, rib buttresses, hangar lintel)
    'sun_gold': ((0.42, 0.24, 0.086), 0),    # R548: burnished gold-bronze trim (strake edges, chine rails, collar crowns, fin caps)
    'sun_window': ((0.67, 0.25, 0.049), 1),  # R548: restrained warm amber hull windows and flight approach lamps
    'sun_tip': ((0.77, 0.36, 0.069), 1),     # R548: warm amber radiator fin-tip running lights
}
METALLIC = ('sworn', 'sbronze', 'sun_bronze', 'sun_gold')

SUBPARTS = {
    'engine': ['housing', 'band', 'collar', 'bell', 'lining', 'throat', 'plug', 'bellring'],
    'gun': ['ring|port', 'mantlet', 'barrel', 'jacket', 'muzzle', 'bore'],
    'lance': ['breech', 'housing', 'band', 'collar', 'lip', 'bore', 'focus', 'lens'],   # the Oath lance (issue 1157)
    'launcher': ['housing', 'surround', 'collar', 'bore', 'nose'],   # the Cinder torpedo tube (issue 1414)
    'radiator': ['root', 'column', 'cap', 'fin', 'bar', 'brace'],
    'hatch': ['rim', 'door', 'seam', 'hinge'],
    'hatchbox': ['frame', 'lid', 'rib'],
    'vent': ['frame', 'slat'],
    'lamp': ['housing', 'lens'],
    'slit': ['frame', 'glass', 'reveal', 'brow'],
    'thruster': ['block', 'nozzle'],
    'plate': ['slab', 'step', 'bevel', 'rivet'],
    'hull': ['facet', 'step', 'chamfer'],
    'belt': ['band', 'plate'],
    'tier': ['face', 'roof', 'opening'],
    'spine': ['block', 'step', 'slit'],
    'rib': ['rib'],
}


def detail_ok(kind, names):
    return geom.detail_ok(SUBPARTS, kind, names)


def _zrev(profile, n, phase=0.0, **kw):
    """a revolve about the local Z axis (a vertical solid of revolution): profile [(z, r)]"""
    return revolve(profile, n, axis='Z', phase=phase, **kw)


def _stud(c, nrm, r):
    """one rivet head: a low four-sided dome at c on a face with normal nrm, base sunk into host (no coplanar bottom quad)"""
    c = Vector(c); n = Vector(nrm).normalized()
    u = n.orthogonal().normalized() * r; w = n.cross(u).normalized() * r
    b = c - n * (r * 0.25)
    V = [b - u, b - w, b + u, b + w, c + n * r * 0.7]
    F = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
    return [tuple(v) for v in V], F


def _join(parts):
    V, F = [], []
    for v, f in parts:
        o = len(V); V.extend(v); F.extend(tuple(x + o for x in q) for q in f)
    return V, F


def _ring_studs(z, r, n, rr, phase=0.0, out=True):
    """rivet studs round a vertical ring (local Z axis) at height z, radius r, facing out (or up when out is False)"""
    parts = []
    for i in range(n):
        a = 2 * math.pi * i / n + phase
        c = Vector((r * math.cos(a), r * math.sin(a), z))
        parts.append(_stud(c, Vector((math.cos(a), math.sin(a), 0)) if out else Vector((0, 0, 1)), rr))
    return _join(parts)


def _x_studs(x, r, n, rr, phase=0.0):
    """rivet studs round a ring about the local X axis at station x, radius r, facing out"""
    parts = []
    for i in range(n):
        a = 2 * math.pi * i / n + phase
        c = Vector((x, r * math.cos(a), r * math.sin(a)))
        parts.append(_stud(c, Vector((0, math.cos(a), math.sin(a))), rr))
    return _join(parts)


# ---------------------------------------------------------------------------------------------------- plate courses
PANEL = (0.36, 0.62)   # world units across and along: the hull's own forged plate size (the sheet lays the hull at about 0.5 by 0.9)


def panels(p, tag, role, mats, x0, x1, r, n, phase, skip=(), th=0.024, size=PANEL, seed=0, rivets=True):
    """long forged strakes on the flat faces of an n-sided revolve about X (radius r to its corners, phase as revolve's) from
    x0 to x1, laid at the hull's own plate size in world units (issue 618's rule for kit parts, R224), in ordered rows: each a
    chamfered slab with a gap round it, a rivet at each end of its long axis. One comp per material."""
    ap = r * math.cos(math.pi / n); fw = 2 * r * math.sin(math.pi / n)
    across = max(1, int(round(fw / size[0]))); along = max(1, int(round((x1 - x0) / (size[1] * 3.5))))
    g = min(0.025, fw / across * 0.12, (x1 - x0) / along * 0.12)
    acc = {m: ([], []) for m in mats}; RV = []
    for k in range(n):
        if k in skip:
            continue
        a = 2 * math.pi * (k + 0.5) / n + phase
        nv = Vector((0, math.cos(a), math.sin(a))); tv = Vector((0, -math.sin(a), math.cos(a)))
        for i in range(along):
            xa = x0 + (x1 - x0) * i / along + g; xb = x0 + (x1 - x0) * (i + 1) / along - g
            for j in range(across):
                ta = -fw / 2 + fw * j / across + g; tb = -fw / 2 + fw * (j + 1) / across - g
                h = th * (0.8 + 0.4 * (((k * 7 + i * 13 + j * 5 + seed) * 2654435761) % 1000) / 1000.0)
                e = min(h * 0.8, (xb - xa) * 0.2, (tb - ta) * 0.2)
                base = [(xa, ta), (xb, ta), (xb, tb), (xa, tb)]
                top = [(xa + e, ta + e), (xb - e, ta + e), (xb - e, tb - e), (xa + e, tb - e)]
                V = [Vector((x, 0, 0)) + nv * (ap - 0.004) + tv * t for x, t in base] + [Vector((x, 0, 0)) + nv * (ap + h) + tv * t for x, t in top]
                F = [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
                m = mats[(i + j + k + seed) % len(mats)]
                VV, FF = acc[m]; o = len(VV); VV.extend(tuple(v) for v in V); FF.extend(tuple(q + o for q in f) for f in F)
                if rivets:
                    for xr in (xa + (xb - xa) * 0.18, xb - (xb - xa) * 0.18):
                        RV.append(_stud(Vector((xr, 0, 0)) + nv * (ap + h) + tv * (ta + tb) / 2, nv, 0.018))
    for m, (VV, FF) in acc.items():
        if FF:
            p.add('%s_plate_%s' % (tag, m), role, m, (VV, FF))
    if RV:
        p.add('%s_rivet' % tag, role, 'sworn', _join(RV))


def plate_slab(bot, nrm, t, bevel=0.3, rivets=True, lift=0.0, rr=0.03, sink=0.02, inmax=0.07):
    """one forged plate on a hull face: bot = three or four corners on the surface (world), nrm = outward normal. A slab of
    thickness t with a chamfer on its top edges (bevel, a share of t) and a rivet line along its long edge (two studs on a
    triangle, three on a quad). Returns ((verts, faces) of the slab, (verts, faces) of the rivets)."""
    bot = [Vector(q) for q in bot]; nrm = Vector(nrm); k = len(bot)
    mid = sum(bot, Vector()) / k
    top = []
    for i, q in enumerate(bot):
        sh = (mid - q).normalized() * min(t * (1 + bevel * 2), (mid - q).length * 0.3)
        top.append(q + nrm * (t + (lift if i == 2 else 0.0)) + sh)
    base = [q - nrm * sink for q in bot]
    V = [tuple(q) for q in base + top]
    F = [tuple(range(k))[::-1], tuple(range(k, 2 * k))] + [(i, (i + 1) % k, k + (i + 1) % k, k + i) for i in range(k)]
    RV = []
    if rivets:
        # the rivet line runs along the plate's longest edge, set in from it
        ei = max(range(k), key=lambda i: (top[(i + 1) % k] - top[i]).length)
        a, b = top[ei], top[(ei + 1) % k]
        inward = (mid + nrm * t - (a + b) / 2)
        inward = inward.normalized() * min(inmax, inward.length * 0.35)
        for f in ((0.2, 0.8) if k == 3 else (0.15, 0.5, 0.85)):
            RV.append(_stud(a.lerp(b, f) + inward, nrm, rr))
    return (V, F), _join(RV) if RV else ([], [])


def forged_plates(rings, faces, size, thick, mats, seed=1, keep=None, tri=False, offset=True,
                  step_every=5, rr=0.026, closed=True, unit=1.0, *, frames=None, openings=(), audit=None,
                  clear=None, min_piece=.12, clear_margin=None, stud_scale=1.0, rib_stagger=False):
    """R540: long iron strakes with rivet rows and tapered cross ribs, sunk into the hull.
    The sheet's old plate pitch still sets the scale, but no pitch requests a square grid.
    A rib is part of the same armour, not a machine or a second layer of plates.
    clear: optional (centre, radius) fittings. A strake that meets one is cut around it
    instead of being dropped whole, so a hatch or gun leaves a seat, never a blank bay
    (R551). Pieces shorter than min_piece are left to the fitting's own collar.
    A clear entry may be (centre, radius, half_length): then it also stops half_length (plus the
    margin) fore and aft of its centre along the ship, so a long louvre cuts only its own bay.
    clear_margin: the gap left round a cut fitting (default the plate rise plus .03).
    stud_scale: bigger, prouder rivet heads (run 20: the Vigil's rows read at camera 26).
    rib_stagger: alternate the cross-rib position lane by lane, so ribs never stack in one column.
    """
    if frames is not None:
        return _fitted_courses(rings, faces, frames, size, thick, mats, seed, keep, unit, openings, audit)

    names = tuple(mats)
    acc = {m: ([], []) for m in names}
    rivets = []
    laid = 0
    n = len(rings[0])
    faces = tuple(faces)
    centres = [sum(map(Vector, ring), Vector()) / n for ring in rings]

    def armour(corners, normal, rise, sink):
        # Export raycasts reject a backwards-facing skin. Loft ring order is not
        # a reliable winding for mirrored cheeks or for the open belly strips.
        if (corners[1] - corners[0]).cross(corners[2] - corners[0]).dot(normal) < 0:
            corners.reverse()
        mesh, _ = plate_slab(corners, normal, rise, rivets=False, sink=sink)
        return mesh

    def save(mat, mesh):
        v, f = mesh
        vv, ff = acc[mat]
        start = len(vv)
        vv.extend(v)
        ff.extend(tuple(start + i for i in face) for face in f)

    for i, (fore, aft) in enumerate(zip(rings, rings[1:])):
        for j in faces:
            if not closed and j == n - 1:
                continue
            k = (j + 1) % n
            a, b, d, c = map(Vector, (fore[j], fore[k], aft[j], aft[k]))
            span = ((d - a).length + (c - b).length) / 2
            width = ((b - a).length + (c - d).length) / 2
            normal = (b - a).cross(d - a)
            if span < .09 * unit or width < .12 * unit or normal.length < 1e-7:
                if audit and width >= .12 * unit:
                    audit(j, (fore[j][0], aft[j][0]), span, width, 'gap')
                continue
            normal.normalize()
            if normal.dot((a + c - centres[i] - centres[i + 1]) / 2) < 0:
                normal.negate()

            def point(u, v):
                return a.lerp(d, u).lerp(b.lerp(c, u), v)

            count = max(1, round(span / (size[1] * 3.5)))
            lanes = max(1, round(width / size[0]))
            gu = min(.012 * unit / span, .08 / count)
            gv = min(.014 * unit / width, .18 / lanes)
            rise = min(max(thick), .021 * unit)
            rib_rise = min(rise * 1.5, .030 * unit)
            sink = .025 * unit
            for row in range(lanes):
                v0, v1 = row / lanes + gv, (row + 1) / lanes - gv
                stagger = offset and row % 2 and count > 1
                cuts = [0.] + [(k - (.5 if stagger else 0.)) / count
                                for k in range(1, count + int(bool(stagger)))] + [1.]
                mat = names[(j + row + seed) % len(names)]
                for col, (left, right) in enumerate(zip(cuts, cuts[1:])):
                    pieces = [(left + gu, right - gu)]
                    if clear is not None:
                        def dropped(p0, p1):
                            if audit:
                                audit(j, (point(p0, v0).x, point(p1, v0).x), (p1 - p0) * span,
                                      (v1 - v0) * width, 'fitting')
                        pieces = _clear_pieces(point, pieces[0], (v0, v1), span, clear,
                                               rise + .03 if clear_margin is None else clear_margin,
                                               min_piece, gu, dropped)
                    for u0, u1 in pieces:
                        lead = (u1 - u0) * (.13 if tri else 0.)
                        corners = [point(u0 + lead, v0), point(u1, v0),
                                   point(u1 - lead, v1), point(u0, v1)]
                        mid = sum(corners, Vector()) / 4
                        reach = max((p - mid).length for p in corners)
                        if clear is None and keep and keep(mid, reach):
                            if audit:
                                audit(j, (corners[0].x, corners[1].x), (u1 - u0) * span,
                                      (v1 - v0) * width, 'fitting')
                            continue
                        save(mat, armour(corners, normal, rise, sink))
                        if normal.z > .1 and row % 3 == 0 and (u1 - u0) * span > 4 * rise:
                            # R548: restrained forged gold edge fillet on accented strakes (strike craft).
                            acc.setdefault('sun_gold', ([], []))
                            fw = min(.035 * unit / max(width, 1e-6), (v1 - v0) * .14)
                            fillet = [point(u0 + lead * .5, v0), point(u1, v0),
                                      point(u1 - lead * .5, v0 + fw), point(u0 + lead * .5, v0 + fw)]
                            save('sun_gold', armour(fillet, normal, rise + .005 * unit, sink))
                        if audit:
                            # plate_slab draws the bevel into the cap on both ends.
                            cap = acc[mat][0][-4:]
                            audit(j, (corners[0].x, corners[1].x), math.dist(cap[0], cap[1]),
                                  math.dist(cap[1], cap[2]), 'plate')
                        laid += 1
                        # Round, low rivets run down the strake, not in a two-dimensional grid.
                        length = (u1 - u0) * span
                        studs = max(2, round(length / max(size[1] * .75, .10 * unit)))
                        radius = min(rr, .013 * unit, (v1 - v0) * width * .08) * stud_scale
                        for r in range(studs):
                            u = u0 + (u1 - u0) * ((r + .5) / studs)
                            p = point(u, v0 + (v1 - v0) * .23) + normal * rise
                            rivets.append(_stud(p, normal, radius))
                        if step_every and (i + col) % max(2, step_every // 2) == 0 and (clear is None or length > .3):
                            # Widen the rib at its heel, taper it over the armour toward the ridge.
                            # The heel starts at the parent shell and never stacks above rib_rise.
                            u = u0 + (u1 - u0) * ((.22, .62, .42)[row % 3] if rib_stagger else .22)
                            half = min(.05 * unit / span, (u1 - u0) * .12)
                            va = v0 + (v1 - v0) * .08
                            vb = v1 - (v1 - v0) * .08
                            heel = [point(u - half, va), point(u + half, va),
                                    point(u + half * .35, vb), point(u - half * .35, vb)]
                            save(mat, armour(heel, normal, rib_rise, sink))
    return acc, _join(rivets) if rivets else ([], []), laid


def _clear_pieces(point, span_uv, lane, span, clear, margin, min_piece, gu, dropped):
    """Cut one strake (a u range in its lane) around round fittings; return the free pieces."""
    u0, u1 = span_uv
    v0, v1 = lane
    steps = max(8, int((u1 - u0) * span / .01))

    def blocked(u):
        a, b = point(u, v0), point(u, v1)
        ab = b - a
        for c, r, *hx in clear:
            if hx and abs((a.x + b.x) / 2 - c.x) >= hx[0] + margin:
                continue
            t = max(0., min(1., (c - a).dot(ab) / max(ab.length_squared, 1e-12)))
            if (c - (a + ab * t)).length < r + margin:
                return True
        return False

    us = [u0 + (u1 - u0) * q / steps for q in range(steps + 1)]
    free = [not blocked(u) for u in us]
    if all(free):
        return [(u0, u1)]
    out, q = [], 0
    while q <= steps:
        start = q
        while q <= steps and free[q] == free[start]:
            q += 1
        a, b = us[start], us[q - 1]
        if not free[start]:
            dropped(a, b)
            continue
        # a cut end gets the same butt gap as a station joint
        a += gu if start > 0 else 0.
        b -= gu if q - 1 < steps else 0.
        if (b - a) * span >= min_piece:
            out.append((a, b))
        elif b > a:
            dropped(a, b)
    return out

def _fitted_courses(rings, faces, frames, size, thick, mats, seed, keep, unit, openings, audit):
    """Lay long forged strakes across loft samples, with joints on structural bays."""
    from itertools import pairwise
    from surface_layout import finish, inset, intersect, loft_facets, probe, rect

    names = tuple(mats)
    out = {m: ([], []) for m in names}
    rivets = []
    laid = 0
    rise = min(max(thick), .021 * unit)
    sink = .025 * unit

    def append(mat, mesh):
        v, f = out[mat]
        start = len(v)
        v.extend(mesh[0])
        f.extend(tuple(start + i for i in face) for face in mesh[1])

    def fitting(part, site, normal, height_scale):
        along = (Vector((1, 0, 0)) - normal * normal.x).normalized()
        across = normal.cross(along)
        for component in part.comps:
            # The kit vent's local Y is its long axis. The round hatch needs no rotation.
            points = [tuple(site + along * p.y - across * p.x + normal * p.z * height_scale)
                      for p in component['verts']]
            mat = names[0] if component['name'] != 'back' else names[-1]
            append(mat, (points, component['faces']))

    for j in faces:
        k = (j + 1) % len(rings[0])
        width = sum(math.dist(r[j], r[k]) for r in rings) / len(rings)
        facets = loft_facets(rings, j, width)
        mirrored = j >= len(rings[0]) // 2
        apertures = []
        for centre, length, breadth in openings:
            p = Vector(centre)
            end = probe(facets, (p.x, width))
            if end is None:
                continue
            a = probe(facets, (p.x, 0.))[0]
            edge = end[0] - a
            t = (p - a).dot(edge) / edge.length_squared
            if 0 <= t <= 1 and (p - a - edge * t).length < .035 * unit:
                x, y = p.x, t * width
                half = breadth * width / edge.length / 2
                apertures.append(rect(x - length / 2, x + length / 2, y - half, y + half))

        for i, (start, stop) in enumerate(pairwise(sorted(frames))):
            active = [f for f in facets if min(p[0] for p in f.uv) < stop and max(p[0] for p in f.uv) > start]
            span = stop - start
            mid_x = (start + stop) / 2
            local_width = (probe(active, (mid_x, width))[0] - probe(active, (mid_x, 0.))[0]).length
            lanes = max(1, round(local_width / size[0]))

            def lay(x0, x1, y0, y1, row, col):
                nonlocal laid
                dx, dy = x1 - x0, y1 - y0
                x, y = (x0 + x1) / 2, (y0 + y1) / 2
                mid = probe(active, (x, y))
                if mid is None:
                    if audit:
                        audit(j, (x0, x1), dx, dy, 'gap')
                    return
                # A square end joint stays tight. Alternating height on the
                # long edges exposes the lip of the higher course.
                h = rise + (row % 2) * .005 * unit
                across = (probe(active, (x, y1))[0] - probe(active, (x, y0))[0]).length
                scale = across / dy
                seam = min(.007 * unit, .045 * dy)
                bevel = min(.011 * unit, .075 * dy)
                steel = rect(x0, x1, y0, y1)
                toe = inset(steel, seam)
                cap = inset(toe, bevel)
                mat = names[(seed + row) % len(names)]
                # Let armour carry on underneath the original fittings. Cut
                # only their openings into the cap, never an entire square cell.
                recesses = [(pocket, h + .002 * unit, .006 * unit)
                            for pocket in apertures if intersect(cap, pocket)]
                service = row == lanes // 2 and col == 0 and 0 < i < len(frames) - 2
                fitted_part = None
                if service and not recesses and across >= .24:
                    louvre = (i + min(j, len(rings[0]) - 1 - j)) % 2 == 0
                    hx, hy = (.175, .078 / scale) if louvre else (.102, .102 / scale)
                    for fraction in (.50, .28, .72):
                        u = x0 + fraction * dx
                        seat, normal = probe(active, (u, y))
                        if keep and keep(seat, max(hx, hy * scale)):
                            continue
                        if min(u - x0, x1 - u) <= hx + seam + bevel or hy + seam + bevel >= dy / 2:
                            continue
                        pocket = (rect(u - hx, u + hx, y - hy, y + hy) if louvre else
                                  [(u + hx * math.cos(q * math.tau / 16), y + hy * math.sin(q * math.tau / 16))
                                   for q in range(16)])
                        depth = .018 * unit
                        recesses.append((pocket, depth, .007 * unit))
                        part = (vent(.30, .112, slats=5, fr=.018, depth=.038) if louvre else hatch(.10, .10))
                        fitted_part = (part, probe(active, (u, y), h - depth)[0], normal, .34 if louvre else .12)
                        break
                if not finish(active, toe, cap, h, -sink, bevel, out[mat], solid=True,
                              shoulder=h - bevel, recesses=recesses):
                    if audit:
                        audit(j, (x0, x1), dx, dy, 'gap')
                    return
                laid += 1
                if audit:
                    audit(j, (x0, x1), dx - 2 * (seam + bevel), (dy - 2 * (seam + bevel)) * scale, 'plate')
                if fitted_part:
                    fitting(*fitted_part)
                radius = min(.013 * unit, across * .063)
                lip = seam + bevel + (radius + .004 * unit) / scale
                count_rivets = max(3, round(dx / .31))
                for v in (y0 + lip, y1 - lip):
                    for q in range(count_rivets):
                        u = x0 + dx * (q + .5) / count_rivets
                        seat, nv = probe(active, (u, v), h)
                        if not keep or not keep(seat, radius):
                            rivets.append(_stud(seat, nv, radius))
                # Short stitch welds lie on the course lip and between rivet heads.
                v = y0 + lip if mirrored else y1 - lip
                for index in range(1, count_rivets, 2):
                    u = x0 + dx * index / count_rivets
                    a, b = [probe(active, (u + d, v), h - .002 * unit)[0] for d in (-.035, .035)]
                    if not keep or not keep(a.lerp(b, .5), .041):
                        append(mat, rod(a, b, .007 * unit, 5))

            for row in range(lanes):
                course = lanes - 1 - row if mirrored else row
                count = max(1, round(span / size[1] + ((i + course) % 2) * .24))
                cuts = [start + span * q / count for q in range(count + 1)]
                for col, (x0, x1) in enumerate(pairwise(cuts)):
                    lay(x0, x1, row * width / lanes, (row + 1) * width / lanes, course, col)
    return out, _join(rivets), laid


def _vane(x0, x1, r0a, r1a, r0b, r1b, th, a):
    """one thin radial vane in the bell (about the local X axis) at angle a: from radius r0 to r1, x0 end (a) to x1 end (b)"""
    c, s = math.cos(a), math.sin(a); nx, ny = -s * th / 2, c * th / 2
    V = []
    for (x, r0, r1) in ((x0, r0a, r1a), (x1, r0b, r1b)):
        for (rr, sg) in ((r0, -1), (r1, -1), (r1, 1), (r0, 1)):
            V.append((x, rr * c + sg * nx, rr * s + sg * ny))
    F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
    return V, F


def _bell_inside(p, r, bl, rt, t, seg, ph, ro, ribs=2, vanes=4, bands=2, dark_lip=0.22, steps=(3, 6), simple=False):
    """the inside of a Sunward bell, every size from the bell radius r (R308: one look scaled to the bell): the first share of
    the inner wall dark scorched iron (the lip stays dark), then the ember lining with dark cooling ribs that step down into
    the bell (concentric rings that show its depth), a dark throat collar, and the plug cone glowing hottest (never black),
    banded with ember heat rings and held on thin dark vanes. ro(x) is the bell's outer radius at depth x."""
    ri = lambda x: max(rt * 0.8, ro(x) - t * 1.3)
    xd = bl * dark_lip; xe = bl * 0.875
    n, m = steps
    p.add('liplining', 'body', 'siron2', revolve([(xd * i / n - t * 0.06, ri(xd * i / n) - t * 0.05) for i in range(n + 1)], seg, phase=ph))
    p.add('lining', 'body', 'ember', revolve([(xd + (xe - xd) * i / m - t * 0.06, ri(xd + (xe - xd) * i / m) - t * 0.05) for i in range(m + 1)], seg, phase=ph))
    w = t * 0.32
    for i in range(ribs):
        x = bl * (0.36 + 0.42 * i / max(1, ribs - 1)) if ribs > 1 else bl * 0.5
        a, b = ri(x - w), ri(x + w)
        p.add('liningrib%d' % i, 'body', 'siron2', revolve([(x - w, a - t * 0.04), (x - w, a - t * 0.42), (x + w, b - t * 0.42), (x + w, b - t * 0.04)],
                                                          seg, closed=True, phase=ph))
    # the throat: a dark collar where the bell narrows, the hot throat disc behind it
    p.add('throatcollar', 'body', 'siron2', revolve([(bl * 0.84, rt * 0.8), (bl * 0.84, rt * 0.7), (bl * 0.91, rt * 0.68), (bl * 0.91, rt * 0.8)],
                                                    seg, closed=True, phase=ph))
    p.add('throat', 'body', 'glow', revolve([(bl * 0.92, rt * 0.82), (bl * 0.98, 0.001)], seg, cap0=False))
    # the plug: a stepped cone, hottest, its point toward the exit
    prof = [(bl * 0.9, rt * 0.62), (bl * 0.72, rt * 0.56), (bl * 0.5, rt * 0.42), (bl * 0.32, rt * 0.24), (bl * 0.22, rt * 0.08), (bl * 0.19, 0.001)]
    if simple:   # a craft: the same stepped cone in fewer rings
        prof = [(bl * 0.9, rt * 0.62), (bl * 0.6, rt * 0.5), (bl * 0.3, rt * 0.2), (bl * 0.2, 0.001)]
    p.add('plug', 'body', 'glow', revolve(prof, seg, phase=ph))
    def pr(x):
        for (xa, ra), (xb, rb) in zip(prof, prof[1:]):
            if xb <= x <= xa:
                return rb + (ra - rb) * (x - xb) / (xa - xb)
        return 0.001
    for i in range(bands):
        x = bl * (0.66 - 0.24 * i / max(1, bands - 1)) if bands > 1 else bl * 0.6
        hw = t * 0.22; rr = pr(x)
        p.add('plugband%d' % i, 'body', 'ember', revolve([(x - hw, pr(x - hw) - t * 0.02), (x, rr + t * 0.16), (x + hw, pr(x + hw) - t * 0.02)],
                                                         seg, closed=True, phase=ph))
    for i in range(vanes):
        a = 2 * math.pi * (i + 0.5) / vanes
        xa, xb = bl * 0.7, bl * 0.86
        p.add('plugvane%d' % i, 'body', 'siron2', _vane(xa, xb, pr(xa) * 0.95, ri(xa) - t * 0.02, pr(xb) * 0.95, rt * 0.7, t * 0.28, a))


def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.55, rings=3, struts=8, nose='flat', seg=28, craft=False):
    """the Sunward engine (S8: big riveted drums behind deep bells); exhaust leaves along -X; origin at the centre of the bell's
    exit plane. bell: deep, a thick rolled dark lip with a riveted hoop, stiffener rings on its back laid at the hull's plate
    pitch (R224); inside it (_bell_inside, issue 2437) a dark scorched band at the lip, an ember lining with dark cooling ribs,
    a dark throat collar, the hot throat and a stepped plug cone on thin vanes with ember heat rings (Hullbreaker R228 lesson,
    held here: the plug glows hottest, never black; the paint stack varies the glow later). housing: a 16-sided drum of forged plates in ordered courses, riveted bands round
    it and a heavy mount collar at its front (deep-set: the collar and drum sit in the stern armour). craft=True (issue 769):
    a squadron craft's drive instead, craft_drive below (the sheet kit's K.engine passes it through kw)."""
    if craft:
        return craft_drive(r_exit, body_len, bell_len=bell_len, cowl_r=body_r, throat=throat)
    p = Part('engine')
    bl = bell_len or r_exit * 1.05
    br = body_r or r_exit * 0.92
    t = max(0.04, r_exit * 0.075)
    rt = r_exit * throat
    k = 8
    outer = [(bl - bl * i / k, rt + (r_exit - rt) * (i / k) ** 1.5) for i in range(k + 1)]
    # the lip: a heavy rolled lip, dark iron (it stays dark: the glow lives deep inside), its outer edge the bell's widest point
    lip = [(-t * 0.25, r_exit + t * 1.2), (-t * 0.6, r_exit + t * 0.9), (-t * 0.6, r_exit - t * 0.25), (-t * 0.3, r_exit - t * 0.5)]
    inner = [(x, max(rt * 0.8, r - t * 1.3)) for (x, r) in reversed(outer)]
    p.add('bell', 'body', 'siron', revolve(outer + lip + inner[1:], seg, closed=True, phase=math.pi / seg))
    ro = lambda x: rt + (r_exit - rt) * (1 - min(max(x, 0.0), bl) / bl) ** 1.5
    _bell_inside(p, r_exit, bl, rt, t, seg, math.pi / seg, ro)
    # the lip hoop: a forged band round the back of the lip, riveted (the bell is riveted to its lip ring)
    p.add('liphoop', 'body', 'siron', revolve([(-t * 0.1, r_exit + t * 0.6), (-t * 0.1, r_exit + t * 1.05), (t * 2.2, r_exit + t * 1.05),
                                               (t * 2.2, ro(t * 2.2) - t * 0.2)], seg, closed=True, phase=math.pi / seg))
    nr = max(2, int(round(bl / 0.14)))
    for i in range(nr):
        u = (i + 0.7) / (nr + 0.4); x = bl * (1 - u); rr = rt + (r_exit - rt) * (1 - x / bl) ** 1.5
        p.add('bellring%d' % i, 'body', 'sworn', revolve([(x + 0.035, rr - 0.005), (x + 0.035, rr + t * 0.75), (x - 0.035, rr + t * 0.75), (x - 0.035, rr - 0.005)],
                                                          seg, closed=True, phase=math.pi / seg))
    # the drum housing: 16 flats, forged plate courses, riveted bands, a mount collar
    xf = bl + body_len
    ph = math.pi / 16
    house = [(bl - t, rt * 1.05), (bl + r_exit * 0.12, br * 0.86), (bl + r_exit * 0.2, br), (xf - br * 0.12, br), (xf, br * 0.82), (xf, 0.001)]
    p.add('housing', 'mount', 'siron2', revolve(house, 16, cap0=False, phase=ph))
    panels(p, 'housing', 'mount', ('siron', 'siron2'), bl + r_exit * 0.24, xf - br * 0.42, br, 16, ph, seed=5, th=0.03)
    nb = max(2, int(body_len / 0.7))
    for i in range(nb):
        x = bl + r_exit * 0.22 + (body_len - r_exit * 0.22 - br * 0.45) * i / max(1, nb - 1)
        p.add('band%d' % i, 'mount', 'sworn', revolve([(x - 0.06, br * 0.99), (x - 0.06, br * 1.06), (x + 0.06, br * 1.06), (x + 0.06, br * 0.99)],
                                                      16, closed=True, phase=ph))
        p.add('bandstud%d' % i, 'mount', 'sworn', _x_studs(x, br * 1.06, 32, 0.026, phase=ph))
    p.add('collar', 'mount', 'siron', revolve([(xf - br * 0.42, br * 0.98), (xf - br * 0.42, br * 1.14), (xf - br * 0.1, br * 1.14),
                                               (xf - br * 0.1, br * 0.98)], 16, closed=True, phase=ph))
    p.add('collarstud', 'mount', 'sworn', _x_studs(xf - br * 0.26, br * 1.14, 32, 0.028, phase=ph))
    # rivet rows round the lip of the bell (the forged bell is riveted to its lip ring)
    p.add('lipstud', 'body', 'sworn', _x_studs(t * 0.95, r_exit + t * 1.05, 32, min(0.024, t * 0.3)))
    for i in range(struts):
        a = 2 * math.pi * (i + 0.5) / struts
        c, s = math.cos(a), math.sin(a)
        r1 = rt + (r_exit - rt) * 0.55 ** 1.5 + t
        p.add('strut%d' % i, 'mount', 'sworn', rod((bl + r_exit * 0.25, br * 0.97 * c, br * 0.97 * s), (bl * 0.45, r1 * c, r1 * s), 0.045, 6))
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r_exit + t * 1.2, front=P((xf, 0, 0)), body_r=br,
                 shape='circle', width=2.0 * r_exit, height=2.0 * r_exit, aspect=1.0, recess=bl * 0.48, inner_r=rt)
    return p


# ---------------------------------------------------------------------------------------------------- guns
# R221 (Ryan, Nov 12: weapons "more unique per factions and fit the actual weapons they use per lore Bible and faction rules").
# Every Sunward weapon is built from what it is: data.js W and FAC_WNAMES.voidsworn (the Sear weapons carry the las trait,
# FAC_WTRAIT), the battle look in godot/fx/fx_weapons.gd (hbattery 'macro', turret 'las', flak 'flak'), the lore bible 2.5 ("Heavy
# broadside decks ... old manual gun decks") and the faction sheet (forged, heavy, vertical; plate with rivet lines). The design
# line per weapon is in WEAPONS below and in tools/blender/kits/voidsworn/README.md.
WEAPONS = {
    'hbattery': dict(
        name='Heavy sear broadside', rules='data.js hbattery: 5 shots, 7 damage, range 5 (k battery); FAC_WTRAIT las: +4 aim, half the long-range falloff',
        lore='Lore 2.5 and 2.7: heavy broadside decks, old manual gun decks; broadsides hit 40% harder after moving. Battle look: macro shells.',
        design=('A heavy short gun in an old manual gun deck: a deep round armoured port standing out of the flank (a forged '
                'collar with a chamfered rolled lip, a counterbored mouth and a ring of rivets on its square surround), a ball '
                'mantlet set back in the port with a bolted face flange, a heat jacket cut with grooves under chamfered cooling '
                'rings (the sear rounds leave the bore white hot), a stepped barrel with forged bands, a flared muzzle crown with a '
                'counterbored face and a deep dark bore glowing ember only at its back. One gun per port; the crews work it from '
                'the gallery behind (the INSIDE).')),
    'turret': dict(
        name='Sear turret', rules='data.js turret: 2 shots, 8 damage, range 5 (k battery); FAC_WTRAIT las',
        lore='Lore 2.11: the Sear turret. Battle look: las (a beam).',
        design=('A low faceted forged dome on a flush riveted ring (S8\'s low round turrets, never a battleship\'s box turret on a '
                'tall barbette): a twelve-sided drum with a banded, riveted skirt stepping in to a faceted crown and a hatch, one '
                'short heavy focusing emitter out of a block mantlet (a jacket with cooling rings, a lens collar, an ember lens deep '
                'in the bore), and a radiator bustle with ember fins behind: a las weapon sheds its heat like the ship\'s spires. '
                'The mantlet carries a bolted face plate; the emitter has a grooved jacket and a counterbored focusing crown.')),
    'battery': dict(
        name='Sear battery', rules='data.js battery: 4 shots, 6 damage, range 5 (k battery); FAC_WTRAIT las: +4 aim',
        lore='Lore 2.5: broadside gun decks, old manual gun decks. Battle look: macro shells (the lighter broadside of the cruisers).',
        design=('The cruiser\'s broadside (issue 1157, the Vigil): the same deep round armoured port as the heavy sear broadside, '
                'built smaller (size 0.72 on the Vigil): a square riveted surround, a forged collar with a rolled lip, a ball '
                'mantlet set back in the port, a finned heat jacket, a flared muzzle with an ember-hot bore. One gun per port.')),
    'lance': dict(
        name='Oath lance', rules='data.js lance: 1 shot, 20 damage, range 7, pierce 0.6 (k lance), arc F',
        lore='The fleet\'s signature weapon (designs.md, Vigil): one emitter fed by an armoured power trunk along the centre ridge.',
        design=('One emitter set into the spearhead\'s point (issue 1157, R331 brief): the blade\'s facets run into a forged '
                'muzzle collar with a chamfered rolled lip, a counterbored face and a ring of face bolts, two riveted forged '
                'straps round the point; a deep dark bore with iron focusing rings stepping in, and only a small ember lens and '
                'a thin hot ring at the back of the bore (never a big glowing disc); behind it a capacitor housing and stepped '
                'breech collars sunk into the bow. Fixed forward.')),
    'flak': dict(
        name='Spark flak', rules='data.js flak: 3 shots, 3 damage, range 2, point defence (vs squadrons x3)',
        lore='Lore 2.11: Spark flak. Battle look: flak (a spread of airbursts).',
        design=('A squat forged drum turret, two short barrels in grooved cooling sleeves ending in squared muzzle brakes (two '
                'baffles, dark side ports, an open square mouth), a bolted ammunition drum on each cheek (the spark shells), '
                'elevating high (to 60) for craft. Twin: two barrels.')),
    'autocannon': dict(
        name='Sear repeater', rules='data.js autocannon: 3 shots, 5 damage, range 4 (k battery); FAC_WTRAIT las: +4 aim',
        lore='Lore 2.5: unaugmented crews work their guns by hand; the frigate is built round its bow gun. Battle look: battery.',
        design=('A compact forged casemate at the spearhead\'s root, fixed forward (arc F): a riveted footing, an armoured '
                'housing with cheek plates and a sloped glacis, a round port collar with a ball mantlet, a rotary cluster of '
                'three barrels round a spindle (a heat jacket over the roots, clamp bands, a muzzle ring), dark bores with an '
                'ember lens. All three barrels fire each volley (issue 1156, the Warden).')),
}


WEAPONS['torp'] = dict(
    name='Cinder torpedo', rules='data.js torp: 1 shot, 42 damage, range 6, pierce 0.3, crit 15, cooldown 2 (k torp); FAC_WTRAIT hellfire',
    lore='The Harrow is the delivery system for one heavy salvo (designs.md, Harrow): twin tubes in the bow cheeks. Battle look: torp (Voidsworn hellfire: armoured bodies, short plumes).',
    design=('A forged tube house set into each cheek of the spearhead like a gun port, never a loose cylinder (issue 1414, R369): '
            'an armoured sponson with a riveted square surround, a heavy round collar with a rolled lip standing out of its '
            'face, a deep dark bore with two loading rings, and the next torpedo\'s armoured nose seated deep inside with an '
            'ember fuse band. Fixed forward: the destroyer turns to aim the salvo. The pair is the one salvo slot. On the deck '
            '(the Harrow) the pair shares one low armoured tube casemate set into the deck armour (issue 2437 round 2, never two '
            'flared cowls): a steep riveted glacis the two mouths open through, each in a heavy riveted boss, a brow strap on the '
            'ridge, one long back slope into the deck with a forged band and a spine strap.'))


def torpedo_tube(r, depth, s=1.0, cowl=False):
    """the Cinder torpedo tube (data.js torp, issue 1414, the Harrow destroyer): local +X the aim (the mouth at x 0), +Z up. An
    armoured sponson block running back from the mouth (role mount: it sits into the cheek plates), a square riveted surround
    on its face, a forged collar with a rolled lip, a deep dark bore with loading rings, and the next torpedo's nose deep in
    the bore with an ember fuse band. Returns the part; fit: exits (the mouth), reach (how far the collar stands out)."""
    p = Part('bow_launcher')   # weapon_match's kind for a torp mount (bow_launcher or rack)
    R = r
    hw = R * 1.55
    if cowl:
        return _torpedo_cowl(p, R, depth, s)
    # the sponson: an armoured block behind the mouth, its sides sloping in toward the back (it sinks into the cheek)
    p.add('housing', 'mount', 'siron', block(-depth, -0.02 * s, hw, hw * 0.92, hw * 0.3, taper=1.0, ztaper=1.0))
    p.add('housingback', 'mount', 'siron2', block(-depth - 0.06 * s, -depth + 0.02 * s, hw * 0.86, hw * 0.8, hw * 0.25))
    # the surround: a square riveted plate on the sponson's face round the collar
    p.add('surround', 'mount', 'siron2', block(-0.05 * s, 0.0, hw * 1.04, hw * 0.98, hw * 0.32))
    st = []
    for k in range(4):
        for (yy, zz) in ((hw * 0.82, (k - 1.5) * hw * 0.48), (-hw * 0.82, (k - 1.5) * hw * 0.48), ((k - 1.5) * hw * 0.48, hw * 0.78), ((k - 1.5) * hw * 0.48, -hw * 0.78)):
            st.append(_stud((0.002 * s, yy, zz), (1, 0, 0), 0.05 * R))
    p.add('surroundstud', 'mount', 'sworn', _join(st))
    # the collar: a heavy forged ring standing out of the face, a rolled lip, a dark bore deep inside it
    reach = R * 0.55
    # the collar's lip stands out of the face (body); its sleeve runs back inside the tube house (mount: it is the house's bore)
    p.add('collar', 'body', 'siron2', revolve([(0.0, R * 1.25), (reach * 0.7, R * 1.25), (reach, R * 1.12), (reach, R * 0.95), (reach * 0.6, R * 0.86),
                                               (0.0, R * 0.86)], 20, closed=True, phase=math.pi / 20))
    p.add('collarsleeve', 'mount', 'siron2', revolve([(0.0, R * 0.95), (0.0, R * 0.86), (-depth * 0.85, R * 0.86), (-depth * 0.85, R * 0.95)], 20, closed=True,
                                                      phase=math.pi / 20))
    p.add('collarband', 'body', 'sworn', ring_band(reach * 0.35, R * 1.25, reach * 0.2, R * 0.06, 20))
    p.add('collarstud', 'body', 'sworn', _x_studs(reach * 0.55, R * 1.2, 10, 0.045 * R, phase=math.pi / 10))
    for i, f in enumerate((0.25, 0.55)):
        p.add('loadring%d' % i, 'mount', 'sworn', revolve([(-depth * f - R * 0.08, R * 0.86), (-depth * f - R * 0.08, R * 0.74), (-depth * f + R * 0.08, R * 0.74),
                                                         (-depth * f + R * 0.08, R * 0.86)], 20, closed=True))
    p.add('bore', 'mount', 'dark', revolve([(-depth * 0.85, R * 0.86), (-depth * 0.85, 0.001)], 20))
    # the next torpedo's armoured nose seated deep in the bore, an ember fuse band behind its tip
    nx = -depth * 0.45
    p.add('noseshell', 'mount', 'siron', revolve([(nx - R * 0.9, R * 0.66), (nx - R * 0.2, R * 0.66), (nx + R * 0.15, R * 0.48), (nx + R * 0.32, R * 0.2),
                                                 (nx + R * 0.36, 0.001)], 16, cap0=True))
    p.add('fuse', 'mount', 'embar', ring_band(nx - R * 0.35, R * 0.66, R * 0.12, R * 0.02, 16))
    p.fit = dict(exits=[dict(pos=P((reach, 0, 0)), axis=D((1, 0, 0)), radius=R * 0.86)], reach=reach, radius=hw * 1.04)
    return p


def _torpedo_cowl(p, R, depth, s):
    """a single Cinder tube on a deck (issue 2437 round 2): the same low armoured tube casemate as the Harrow's pair, built round
    one mouth. The old round teardrop cowl read as a megaphone in the game (Ryan's playtest, Nov 30), so it is retired."""
    return _torpedo_casemate(R, depth, 0.0, s)


def _ray_poly(cy, cz, t, poly):
    """the distance from (cy, cz) along angle t to the boundary of the convex polygon poly [(y, z)] that contains the point"""
    dy, dz = math.cos(t), math.sin(t)
    best = 1e9
    for (y0, z0), (y1, z1) in zip(poly, poly[1:] + poly[:1]):
        ey, ez = y1 - y0, z1 - z0
        den = dy * ez - dz * ey
        if abs(den) < 1e-12:
            continue
        u = ((y0 - cy) * ez - (z0 - cz) * ey) / den
        v = ((y0 - cy) * dz - (z0 - cz) * dy) / den
        if u > 1e-9 and -1e-9 <= v <= 1 + 1e-9:
            best = min(best, u)
    return best


def _holeface(g, poly, rh, x0, x1, n=20):
    """an armour face at x0 shaped to the convex outline poly [(y, z)], a round hole of radius rh through it at (y g, z 0),
    joined radially (every outline corner kept), with its outer walls running back to x1. Returns (face and walls, bore sleeve)."""
    angs = set(2 * math.pi * i / n for i in range(n))
    for (y, z) in poly:
        angs.add(math.atan2(z, y - g) % (2 * math.pi))
    angs = sorted(angs)
    out = [(g + math.cos(t) * _ray_poly(g, 0.0, t, poly), math.sin(t) * _ray_poly(g, 0.0, t, poly)) for t in angs]
    circ = [(g + rh * math.cos(t), rh * math.sin(t)) for t in angs]
    m = len(angs)
    V = [(x0, y, z) for (y, z) in circ] + [(x0, y, z) for (y, z) in out] + [(x1, y, z) for (y, z) in out]
    F = []
    for i in range(m):
        j = (i + 1) % m
        F.append((i, j, m + j, m + i))
        F.append((m + i, m + j, 2 * m + j, 2 * m + i))
    SV = [(x0, y, z) for (y, z) in circ] + [(x1, y, z) for (y, z) in circ]
    SF = [(i, (i + 1) % m, m + (i + 1) % m, m + i) for i in range(m)]
    return (V, F), (SV, SF)


def _torpedo_casemate(R, depth, gap, s, tail=0.0):
    """the twin Cinder tubes on the deck as ONE low swelling of the deck armour (issue 2437; Ryan's playtest, Nov 30: "Sunward
    torpedo tubes comical"; round 3: "a bit more seamless and not quite as large"; round 4: no box). No wider than the two rims
    and a small margin. Its section is chamfered all round (a low flat crown, two chamfers each side, a short wall into the deck),
    its face rakes back above the bores, and behind the bores the crown fades into the deck over a long convex run, narrowing,
    with a flush spine rib. Each bore is cut flush through the face: a dark sleeve, a thin bright forged rim, two loading rings,
    the next torpedo's nose seated inside with its ember fuse band. R is the bore (sleeve) radius. Round 5 (Codex on PR 2446:
    the drawn round clipped the rims): the bore must hold the torpedo the game draws, so the rim's inside stands just outside
    the sleeve, and `tail` (how far behind the muzzle the drawn round's tail sits when it is released) puts the loading rings,
    the seated nose and the bore floor behind it (contrib/opus/experiments/detail_agents/tools/torpclear.py checks it).
    Local +X the aim (the rims' lips, the muzzles, at x reach = 0.1 R; the bores' centres on z 0), +Y left, +Z up; the pair
    `gap` apart (gap 0: one mouth)."""
    p = Part('bow_launcher')
    n = 24
    g = gap / 2
    reach = R * 0.1                # the rims' lips stand just proud of the face
    xf = 0.0                       # the face the bores are cut into (at the bores' centre line)
    rh = R                         # the bore
    zt0 = R * 1.22                 # the crown over the bores
    zb = -R * 2.2                  # the foot, down in the deck armour
    W0 = g + R * 1.22              # the half-width at the foot: the rims and a small margin
    dt = max(tail - reach, 0.0) + R * 0.12   # behind the face: the released round's tail and a margin; the bore's fittings start here
    bd = dt + R * 1.5              # the bore floor behind the face (the face's depth, the crown's flat run over the bores)
    Lh = max(depth, bd + R * 3.0)  # the whole run back into the deck
    rake = 0.35                    # above the bores' centre line the face and crown lean back

    def sec(zt, k):
        w = W0 * k
        h = [(w, zb), (w, zt - R * 1.5), (w - R * 0.16, zt - R * 0.6), (w - R * 0.4, zt - R * 0.14), (w - R * 0.7, zt)]
        return h + [(-y, z) for (y, z) in reversed(h)]
    front = sec(zt0, 1.0)
    sides = ((1, 'p'), (-1, 's')) if gap > 0 else ((0, 'c'),)
    face, sleeves = [], []
    for sg, tag in sides:
        if gap > 0:   # each mouth gets its half of the face (split on the centre line), so its outline stays convex round its bore
            half = [(y, z) for (y, z) in front if sg * y >= 0]
            half = [(0.0, zb), (0.0, zt0)] + half if sg > 0 else half + [(0.0, zt0), (0.0, zb)]
            half = sorted(set(half), key=lambda q: math.atan2(q[1], q[0] - sg * g))
        else:
            half = front
        f_, sl_ = _holeface(sg * g, half, rh, xf, xf - bd, n)
        face.append(f_); sleeves.append(sl_)
    F = Lh - bd
    st = [(xf - bd + 0.001, zt0, 1.0), (xf - bd - F * 0.3, R * 0.8, 0.96), (xf - bd - F * 0.65, R * 0.2, 0.86), (xf - Lh, -R * 0.75, 0.62)]
    face.append(prism([(x, sec(zt, k)) for (x, zt, k) in st]))
    p.add('housing', 'mount', 'siron', _join(face))
    p.add('collarsleeve', 'mount', 'dark', _join(sleeves))
    # a flush spine rib down the crown and the run, rivets on it
    rib, studs = [], []
    for (xa, za, ka), (xb_, zb_, kb) in zip(st, st[1:]):
        rib.append(prism([(xa, [(R * 0.08, za - R * 0.02), (R * 0.08, za + R * 0.03), (-R * 0.08, za + R * 0.03), (-R * 0.08, za - R * 0.02)]),
                          (xb_, [(R * 0.08, zb_ - R * 0.02), (R * 0.08, zb_ + R * 0.03), (-R * 0.08, zb_ + R * 0.03), (-R * 0.08, zb_ - R * 0.02)])]))
        for f in (0.33, 0.66):
            studs.append(_stud((xa + (xb_ - xa) * f, 0.0, za + (zb_ - za) * f + R * 0.025), (0, 0, 1), R * 0.03))
    p.add('spinestrap', 'mount', 'siron2', _join(rib))
    p.add('studs', 'mount', 'sworn', _join(studs))
    for sg, tag in sides:
        M = Matrix.Translation((0, sg * g, 0))
        # the thin bright forged rim: a chamfered lip just proud of the face, its inside just outside the dark sleeve
        # issue 3829: forged bronze rims (Neon's Dec 13 look); the hood's cladding cut the deck plate under each mouth, so the lip turns in over the
        # sleeve's edge (0.98 R) and the bore's centre stays within the export's 0.012 L of the mesh (check_export)
        p.add('collar_' + tag, 'mount', 'sbronze', moved(revolve([(xf - R * 0.04, R * 1.12), (reach - R * 0.03, R * 1.12), (reach, R * 1.08), (reach, R * 0.98),
                                                               (reach - R * 0.025, R * 0.98), (reach - R * 0.035, R * 1.025), (xf - R * 0.04, R * 1.025)], n, closed=True, phase=math.pi / n), M))
        for i, f in enumerate((0.0, 0.7)):
            x = xf - dt - R * (0.07 + f)
            p.add('loadring%d_%s' % (i, tag), 'mount', 'siron2', moved(revolve([(x - R * 0.07, rh * 0.99), (x - R * 0.07, R * 0.78), (x + R * 0.07, R * 0.78),
                                                                               (x + R * 0.07, rh * 0.99)], n, closed=True), M))
        p.add('bore_' + tag, 'mount', 'dark', moved(revolve([(xf - bd + 0.003, rh), (xf - bd + 0.003, 0.001)], n), M))
        nt = xf - dt - R * 0.2
        p.add('noseshell_' + tag, 'mount', 'siron', moved(revolve([(nt - R * 1.2, R * 0.66), (nt - R * 0.55, R * 0.66), (nt - R * 0.2, R * 0.48), (nt - R * 0.04, R * 0.2),
                                                                  (nt, 0.001)], 16, cap0=True), M))
        p.add('fuse_' + tag, 'mount', 'embar', moved(ring_band(nt - R * 0.7, R * 0.66, R * 0.12, R * 0.02, 16), M))
    # the rake: everything above the bores' centre line leans back, so the face is a raked glacis and never a vertical slab
    for c in p.comps:
        c['verts'] = [Vector((v[0] - rake * max(v[2], 0.0), v[1], v[2])) for v in c['verts']]

    def raked(x, z):
        return x - rake * max(z, 0.0)
    # issue 3829 (Neon's Dec 13 look: "a smooth soft-edged grey block on a riveted deck"; the concept's recessed twin bow tubes):
    # each bore sits under a forged hood, an armoured brow arcing over its upper half that stands forward of the raked face to
    # the rims' lips, so the mouths read as recessed in the armour; a riveted bronze band runs round the brow's crown.
    for sg, tag in sides:
        hv, hf = [], []
        arc = [math.radians(a) for a in range(12, 169, 12)]
        prof = [(R * 1.16, -R * 0.06), (R * 1.16, R * 0.62), (R * 1.30, R * 0.70), (R * 1.52, R * 0.30), (R * 1.52, -R * 0.06)]
        for a in arc:
            cy, cz = math.cos(a), math.sin(a)
            for rr, dx in prof:
                z = rr * cz
                hv.append((raked(xf, z) + dx, sg * g + rr * cy, z))
        P_ = len(prof)
        for i in range(len(arc) - 1):
            a0, b0 = i * P_, (i + 1) * P_
            for q in range(P_ - 1):
                hf.append((a0 + q, a0 + q + 1, b0 + q + 1, b0 + q))
            hf.append((a0 + P_ - 1, a0, b0, b0 + P_ - 1))
        hf.append(tuple(range(P_))[::-1]); hf.append(tuple(range((len(arc) - 1) * P_, len(arc) * P_)))
        p.add('hood_' + tag, 'mount', 'siron2', (hv, hf))
        bands, bstuds = [], []
        for i, a in enumerate(arc[1:-1]):
            cy, cz = math.cos(a), math.sin(a)
            z = R * 1.53 * cz
            bstuds.append(_stud((raked(xf, z) + R * 0.12, sg * g + R * 1.53 * cy, z), (0, cy, cz), R * 0.035))
        p.add('hoodstud_' + tag, 'mount', 'sbronze', _join(bstuds))
    # the casemate's run as plating rings (local, raked), so the sheet clads its crown and chamfers in the deck's own forged
    # scale (issue 3829: never a smooth block on a riveted deck)
    clad = [[Vector((raked(x, z), y, z)) for (y, z) in sec(zt, k)] for (x, zt, k) in [(xf - R * 0.02, zt0, 1.0)] + st]
    p.fit = dict(exits=[dict(pos=P((reach, sg * g, 0)), axis=D((1, 0, 0)), radius=rh) for sg, _ in sides], reach=reach, radius=W0,
                 clad=clad, clad_faces=[1, 2, 3, 4, 5, 6, 7])
    return p


def torpedo_pair(r, depth, gap, s=1.0, cowl=False, tail=0.0):
    """twin Cinder tubes as ONE launcher (the Harrow's salvo slot, issue 1414): two tube houses `gap` apart across the bow, the
    spearhead between them; one salvo fires out of either bore in turn, so the one mount fires every volley (weapon_match SPLIT)"""
    if cowl:
        return _torpedo_casemate(r, depth, gap, s, tail)
    one = torpedo_tube(r, depth, s, cowl=cowl)
    p = Part('bow_launcher')
    for sg, tag in ((1, 'p'), (-1, 's')):
        M = Matrix.Translation((0, sg * gap / 2, 0))
        for c in one.comps:
            p.add(c['name'] + '_' + tag, c['role'], c['mat'], ([tuple(M @ Vector(v)) for v in c['verts']], c['faces']))
    p.fit = dict(exits=[dict(pos=P((one.fit['reach'], sg * gap / 2, 0)), axis=D((1, 0, 0)), radius=one.fit['exits'][0]['radius']) for sg in (1, -1)],
                 reach=one.fit['reach'], radius=gap / 2 + one.fit['radius'])
    return p


def _cband(x, r, w, t, n, phase=0.0, axis='X', sink=None):
    """a forged band with chamfered edges round a cylinder of radius r at station x (width w, standing t proud): the guns'
    cooling rings and clamp bands (issue 2437: plain square bands read as low-poly tubes at the close view). Three faces (the
    two chamfers and the crown; the inside sits in the iron), so it costs less than a square ring_band."""
    c = min(w * 0.3, t * 0.9)
    ri = r - (t * 0.3 if sink is None else sink)
    return revolve([(x - w / 2, ri), (x - w / 2 + c, r + t), (x + w / 2 - c, r + t), (x + w / 2, ri)], n, phase=phase, axis=axis)


def _barrel(p, tag, x0, L, cal, E, seg=16, jacket=0.5, fins=None, lens=True, brake=False, slots=0, spread=None):
    """one Sunward barrel along +X from x0 under the elevation frame E: a thick forged heat jacket with chamfered ends, chamfered
    cooling rings and dark heat slots between them; a stepped barrel (a reinforce, a chamfered step, the chase) with forged
    bands; a flared muzzle crown with a rolled lip and a counterbored face (or, brake=True, a squared muzzle brake of two
    baffles with dark side ports); a deep dark bore with the ember glow only at its back (the sear rounds leave the bore hot).
    Returns the muzzle point in the part frame (the same point as before issue 2437: the barrel's end)."""
    ph = math.pi / seg
    xj = x0 + L * jacket
    xe = x0 + L
    rj = cal * 1.55
    front = revolve([(xj - cal * 0.18, rj), (xj, rj * 0.9), (xj + cal * 0.45, cal * 1.08), (xj + cal * 0.45, 0.001)], seg, phase=ph)
    if slots:
        # the slotted heat jacket: `slots` real grooves cut along it (each land a shallow arc, each groove a dark-shadowed cut with
        # square walls), clamped by the cooling rings, stopping at a solid front collar (the sear rounds leave the bore white hot)
        sec = []
        dA = 2 * math.pi / slots
        for k in range(slots):
            t0 = k * dA - dA * 0.32
            for (aa, rr_) in ((t0, rj), (t0 + dA * 0.32, rj), (t0 + dA * 0.64, rj), (t0 + dA * 0.64, rj - cal * 0.14), (t0 + dA, rj - cal * 0.14)):
                sec.append((rr_ * math.cos(aa), rr_ * math.sin(aa)))
        body = _xsec([(x0, sec), (xj - cal * 0.18, sec)])
    else:
        body = revolve([(x0, rj), (xj - cal * 0.18, rj)], seg, cap0=True, phase=ph)
    p.add('%sjacket' % tag, 'body', 'siron2', moved(_join([body, front]), E))
    nf = fins if fins is not None else 3
    fx = [x0 + cal * 0.6 + (xj - x0 - cal * 1.2) * (i + 0.5) / nf for i in range(nf)]
    pitch = (xj - x0 - cal * 1.2) / nf
    fw = min(cal * 0.5, pitch * 0.55) if slots else min(cal * 0.5, pitch * 0.75)   # leave the grooves showing between the rings
    # issue 2460: each ring clear of the next on its own jacket (width under the pitch) and of the neighbouring barrel's rings
    # (spread: the distance between barrel axes; a ring stands no prouder than half of it, less the jacket)
    ft = cal * 0.2 if spread is None else max(cal * 0.03, min(cal * 0.2, spread / 2 - rj - cal * 0.03))
    for i, x in enumerate(fx):
        p.add('%sfin%d' % (tag, i), 'body', 'sworn', moved(_cband(x, rj, fw, ft, seg, ph, sink=cal * 0.16), E))
    xa = xj + cal * 0.45
    xm = xe - cal * 1.3
    xs_ = xa + (xm - xa) * 0.45
    p.add('%sbarrel' % tag, 'body', 'siron', moved(revolve([(xa, cal * 1.08), (xs_, cal * 1.04), (xs_ + cal * 0.12, cal * 0.95), (xm, cal * 0.9)],
                                                            seg, phase=ph), E))
    p.add('%sbband0' % tag, 'body', 'sworn', moved(_cband(xs_, cal * 1.04, cal * 0.36, cal * 0.13, seg, ph), E))
    p.add('%sbband1' % tag, 'body', 'sworn', moved(_cband(xs_ + (xm - xs_) * 0.62, cal * 0.92, cal * 0.3, cal * 0.12, seg, ph), E))
    if brake:
        # the squared brake: a core block between two forged baffles, dark side ports between them, the bore dark in its face
        # (issue 2437) the front baffle is a square frame round an open mouth, the bore dark at the back of it, so the brake reads
        # as a brake and not as a capped block
        xf = xe - cal * 0.34
        hi, ho, vo = cal * 0.6, cal * 1.12, cal * 1.05
        p.add('%smuzzle' % tag, 'body', 'siron2', moved(_join([block(xm + cal * 0.04, xf + cal * 0.03, cal * 0.86, cal * 0.86, cal * 0.2),
                                                                block(xm, xm + cal * 0.3, ho, vo, cal * 0.3),
                                                                block(xf, xe, ho, (vo - hi) / 2, 0, zo=(vo + hi) / 2),
                                                                block(xf, xe, ho, (vo - hi) / 2, 0, zo=-(vo + hi) / 2),
                                                                block(xf, xe, (ho - hi) / 2, hi, 0, yo=(ho + hi) / 2),
                                                                block(xf, xe, (ho - hi) / 2, hi, 0, yo=-(ho + hi) / 2)]), E))
        for s in (1, -1):
            p.add('%sslot%d' % (tag, s > 0), 'body', 'dark', moved(block(xm + cal * 0.4, xf - cal * 0.08, cal * 0.14, cal * 0.68, 0, yo=s * cal * 0.8), E))
        p.add('%sbore' % tag, 'body', 'dark', moved(revolve([(xf + cal * 0.04, 0.001), (xf + cal * 0.04, cal * 0.5)], seg), E))
    else:
        p.add('%smuzzle' % tag, 'body', 'sworn', moved(revolve([(xm - cal * 0.05, cal * 0.9), (xm + cal * 0.3, cal * 1.18), (xe - cal * 0.3, cal * 1.3),
                                                                (xe - cal * 0.08, cal * 1.46), (xe, cal * 1.38), (xe, cal * 0.84), (xe - cal * 0.14, cal * 0.72),
                                                                (xe - cal * 0.5, cal * 0.72), (xe - cal * 0.55, cal * 0.6)], seg, phase=ph), E))
        db = min(cal * 3.2, L * 0.45)
        p.add('%sbore' % tag, 'body', 'dark', moved(revolve([(xe - cal * 0.55, cal * 0.6), (xe - db, cal * 0.6), (xe - db, 0.001)], seg, phase=ph), E))
        if lens:
            p.add('%slens' % tag, 'body', 'embar', moved(revolve([(xe - db + cal * 0.01, cal * 0.4), (xe - db + cal * 0.1, cal * 0.3),
                                                                   (xe - db + cal * 0.16, 0.001)], seg, phase=ph), E))
    return Vector((xe, 0, 0))


def _broadside(p, barrels, cal, blen, s, pitch, variant):
    """the heavy sear broadside (data.js hbattery): a casemate. Local +Z out of the flank, +X toward the bow; pitch is the
    train out from the hull axis (90 = straight out), so the barrel elevates about the ball's centre."""
    R = 0.4 * s
    # the square forged surround on the flank, chamfered, with rivets round it
    sq = 1.22 * R; ch = 0.3 * R
    pts = [(sq, sq - ch), (sq - ch, sq), (-sq + ch, sq), (-sq, sq - ch), (-sq, -sq + ch), (-sq + ch, -sq), (sq - ch, -sq), (sq, -sq + ch)]
    sur = prism([(-0.12 * s, [(y, x) for (x, y) in pts]), (0.07 * s, [(y * 0.94, x * 0.94) for (x, y) in pts])])
    sur = ([(v[1], v[2], v[0]) for v in sur[0]], sur[1])   # the prism runs along X: turn it to stand on the flank (+Z out)
    p.add('surround', 'mount', 'siron2', sur)
    st = []
    for i in range(12):
        a = 2 * math.pi * (i + 0.5) / 12
        st.append(_stud((sq * 0.82 * math.cos(a) * 1.12, sq * 0.82 * math.sin(a) * 1.12, 0.07 * s), (0, 0, 1), 0.028 * s))
    p.add('surroundstud', 'mount', 'sworn', _join(st))
    # the port: a deep round forged collar standing out of the flank, a chamfered rolled lip, a counterbored mouth stepping in to
    # its dark throat behind the ball
    zt = 0.42 * s
    n = 24
    p.add('port', 'mount', 'siron', _zrev([(-0.1 * s, R), (zt - 0.07 * s, R), (zt - 0.04 * s, R * 1.07), (zt + 0.005 * s, R * 1.1), (zt + 0.03 * s, R * 1.07),
                                          (zt + 0.04 * s, R * 1.0), (zt + 0.04 * s, R * 0.9), (zt + 0.025 * s, R * 0.87), (zt - 0.03 * s, R * 0.87),
                                          (zt - 0.04 * s, R * 0.8), (0.04 * s, R * 0.8)], n, closed=True, phase=math.pi / n))
    p.add('portband', 'mount', 'sworn', _cband(zt * 0.52, R, 0.07 * s, 0.03 * s, n, math.pi / n, axis='Z'))
    # seated rivets: on the collar's flat faces (the face middles of the 24-gon), sunk a little, never standing off the iron
    p.add('portstud', 'mount', 'sworn', _ring_studs(zt * 0.22, R * math.cos(math.pi / n) - 0.003 * s, 12, 0.026 * s))
    p.add('throat', 'mount', 'dark', _zrev([(0.05 * s, R * 0.8), (0.05 * s, 0.001)], 20))
    mr = 0.27 * s
    trunnion = Vector((0, 0, 0.05 * s + mr + 0.04 * s))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    ball = []
    k = 8
    for i in range(k + 1):
        a = -math.pi / 2 + math.pi * i / k
        ball.append((mr * math.sin(a), max(0.001, mr * math.cos(a))))
    p.add('mantlet', 'body', 'siron2', _join([moved(revolve(ball, 18), E),
                                              rod((-R * 0.86, 0, 0.24 * s), (R * 0.86, 0, 0.24 * s), 0.04 * s, 8)]))
    # the ball's bolted face flange round the barrel root: chamfered, a ring of seated bolts on its face
    rf = mr * 0.9
    p.add('mantletcollar', 'body', 'sworn', moved(revolve([(mr * 0.42, mr * 0.8), (mr * 0.42, rf), (mr * 0.58, mr * 0.96), (mr * 0.7, mr * 0.96),
                                                          (mr * 0.74, rf), (mr * 0.74, cal * 1.3)], 18, phase=math.pi / 18), E))
    rb = (cal * 1.55 + rf) / 2
    if rf - cal * 1.55 > 0.03 * s:
        p.add('mantletbolt', 'body', 'sworn', moved(_join([_stud((mr * 0.74 - 0.002 * s, rb * math.cos(a), rb * math.sin(a)), (1, 0, 0), 0.016 * s)
                                                           for a in [2 * math.pi * (i + 0.5) / 8 for i in range(8)]]), E))
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * cal * 3.4
        T = E @ Matrix.Translation((0, off, 0))
        mz = _barrel(p, 'b%d_' % i, mr * 0.6, blen, cal, T, jacket=0.48, slots=8, spread=cal * 3.4 if barrels > 1 else None)
        muzzles.append(P(T @ mz))
    reach = mr * 0.6 + blen
    return trunnion, muzzles, reach, R * 1.1, E


def _sear_turret(p, barrels, cal, blen, s, pitch, variant):
    """the sear turret (data.js turret): a low faceted forged dome on a flush riveted ring (S8's low round turrets, never a
    battleship's box turret on a tall barbette, R185 (5)), one short heavy focusing emitter out of a block mantlet, ember-slatted
    radiator fins on its bustle"""
    rr = 0.5 * s
    p.add('ring', 'mount', 'siron2', _zrev([(-0.3 * s, rr * 1.06), (0.08 * s, rr * 1.06), (0.08 * s, rr * 0.95), (0.11 * s, rr * 0.92),
                                           (0.11 * s, 0.001)], 16, cap0=True, phase=math.pi / 16))
    p.add('ringband', 'mount', 'sworn', _cband(0.005 * s, rr * 1.06, 0.09 * s, 0.05 * rr, 16, math.pi / 16, axis='Z'))
    p.add('ringstud', 'mount', 'sworn', _ring_studs(0.08 * s, rr * 1.0, 16, 0.026 * s, out=False))
    z0 = 0.11 * s
    R = 0.46 * s
    # the dome: a twelve-sided forged drum stepping in to a faceted crown (two plate courses), a flat hatch on top
    p.add('housing', 'body', 'siron', _zrev([(z0, R), (z0 + 0.13 * s, R), (z0 + 0.15 * s, R * 0.96), (z0 + 0.27 * s, R * 0.8), (z0 + 0.36 * s, R * 0.5),
                                            (z0 + 0.38 * s, 0.001)], 12, phase=math.pi / 12))
    p.add('housingband', 'body', 'siron2', _cband(z0 + 0.07 * s, R, 0.06 * s, 0.035 * R, 12, math.pi / 12, axis='Z'))
    p.add('housingstud', 'body', 'sworn', _ring_studs(z0 + 0.07 * s, R * 1.03, 12, 0.022 * s, phase=math.pi / 12))
    p.add('roof', 'body', 'siron2', _zrev([(z0 + 0.36 * s, R * 0.36), (z0 + 0.42 * s, R * 0.34), (z0 + 0.42 * s, 0.001)], 8, phase=math.pi / 8))
    p.add('sight', 'body', 'dark', block(R * 0.05, R * 0.28, R * 0.18, 0.018 * s, 0, zo=z0 + 0.33 * s))
    # the bustle: a radiator block behind the dome, vertical fins with ember slats between (a las weapon sheds its heat)
    p.add('bustle', 'body', 'siron2', block(-R * 1.35, -R * 0.7, R * 0.42, 0.11 * s, 0.03 * s, zo=z0 + 0.12 * s))
    # issue 3953 (Ryan, Dec 14: the bustles read as flat safety-orange stripes): the cooling blades are dark forged iron (siron,
    # thicker, so the iron owns the top view), the heat is ember sunk in each slot (its top 0.034 under the blade tops, an
    # ember furnace bed on the emission map: charred against the blade walls, hot down the middle, each slot its own heat),
    # and two iron cheek plates close the slot ends, so the glow is only ever seen down between the blades. Astra, R2: sunk
    # 0.07 in a slot under 0.03 wide, the bed went black from S8's bustle angle; at 0.034 it still sits well under the blade
    # tops and the cheek tops (0.01 under the blades), so it is recessed heat, never a flat stripe on top
    zg0, zg1 = z0 + 0.22 * s, z0 + 0.356 * s   # the slot bed: from inside the bustle block up to 0.034 under the blade tops
    for j in range(5):
        x = -R * 1.3 + j * R * 0.13
        p.add('fin%d' % j, 'body', 'siron', block(x - 0.015 * s, x + 0.015 * s, R * 0.42, 0.09 * s, 0, zo=z0 + 0.3 * s))
        if j < 4:
            p.add('finglow%d' % j, 'body', 'ember', _wbox(x + 0.016 * s, x + R * 0.13 - 0.016 * s, -R * 0.36, R * 0.36, zg0, zg1))
    xc0, xc1 = -R * 1.3 - 0.015 * s, -R * 1.3 + 4 * R * 0.13 + 0.015 * s
    p.add('fincheek', 'body', 'siron2', _join([_wbox(xc0, xc1, sg * R * 0.385 - R * 0.025, sg * R * 0.385 + R * 0.025, z0 + 0.21 * s, z0 + 0.38 * s)
                                               for sg in (1, -1)]))
    trunnion = Vector((R * 0.78, 0, z0 + 0.17 * s))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    mw = R * 0.9 + 0.1 * s * (barrels - 1)
    p.add('mantlet', 'body', 'siron2', moved(block(-0.12 * s, 0.13 * s, mw / 2, 0.12 * s, 0.04 * s), E))
    # the mantlet's forged face plate, chamfered, bolted at its corners
    p.add('mantletface', 'body', 'siron', moved(block(0.125 * s, 0.155 * s, mw / 2 * 0.86, 0.1 * s, 0.03 * s), E))
    p.add('mantletbolt', 'body', 'sworn', moved(_join([_stud((0.155 * s - 0.001 * s, sy * mw / 2 * 0.68, sz * 0.075 * s), (1, 0, 0), 0.014 * s)
                                                       for sy in (1, -1) for sz in (1, -1)]), E))
    for sgn in (1, -1):
        p.add('trunnion%d' % (sgn > 0), 'body', 'sworn', moved(rod((0, sgn * mw / 2, 0), (0, sgn * (mw / 2 + 0.04 * s), 0), 0.07 * s, 10), E))
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * cal * 3.6
        T = E @ Matrix.Translation((0, off, 0))
        mz = _barrel(p, 'b%d_' % i, 0.12 * s, blen, cal, T, jacket=0.42, slots=8, spread=cal * 3.6 if barrels > 1 else None)
        # the lens collar: a heavy chamfered ring at the root of the focusing crown
        p.add('b%d_collar' % i, 'body', 'siron2', moved(_cband(0.12 * s + blen - cal * 1.45, cal * 0.9, cal * 0.4, cal * 0.34, 16, math.pi / 16), T))
        muzzles.append(P(T @ mz))
    return trunnion, muzzles, 0.12 * s + blen + trunnion.x, max(rr * 1.11, R * 1.35), E


def _spark_flak(p, barrels, cal, blen, s, pitch, variant):
    """the spark flak (data.js flak): a squat forged drum turret, short twin barrels in slotted sleeves, drums on the cheeks"""
    rr = 0.4 * s
    p.add('ring', 'mount', 'siron2', _zrev([(-0.25 * s, rr * 1.08), (0.1 * s, rr * 1.08), (0.1 * s, rr * 0.95), (0.14 * s, rr * 0.9),
                                           (0.14 * s, 0.001)], 16, cap0=True, phase=math.pi / 16))
    p.add('ringstud', 'mount', 'sworn', _ring_studs(0.1 * s, rr * 1.0, 12, 0.026 * s, out=False))
    z0 = 0.14 * s
    p.add('housing', 'body', 'siron', _zrev([(z0, rr * 0.92), (z0 + 0.22 * s, rr * 0.92), (z0 + 0.3 * s, rr * 0.74), (z0 + 0.3 * s, 0.001)], 8, phase=math.pi / 8))
    p.add('housingband', 'body', 'sworn', _cband(z0 + 0.105 * s, rr * 0.92, 0.05 * s, 0.05 * rr, 8, math.pi / 8, axis='Z'))
    zc = z0 + 0.2 * s
    trunnion = Vector((0.06 * s, 0, zc))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    # the cradle (mantlet) and the ammunition drums on both cheeks
    gap = cal * 3.6 * max(1, barrels - 1)   # issue 2460: 3.6 calibres between barrels, so their cooling rings stand clear
    p.add('mantlet', 'body', 'siron2', moved(block(-0.16 * s, 0.1 * s, gap / 2 + cal * 1.2, 0.09 * s, 0.03 * s), E))
    for sgn in (1, -1):
        y = sgn * (gap / 2 + cal * 1.2 + 0.07 * s)
        p.add('drum%d' % (sgn > 0), 'body', 'siron', moved(rod((-0.1 * s, y, 0), (-0.1 * s, y + sgn * 0.11 * s, 0), 0.13 * s, 12), E))
        p.add('drumband%d' % (sgn > 0), 'body', 'sworn', moved(rod((-0.1 * s, y + sgn * 0.045 * s, 0), (-0.1 * s, y + sgn * 0.065 * s, 0), 0.138 * s, 12), E))
        ye = y + sgn * 0.11 * s
        p.add('drumbolt%d' % (sgn > 0), 'body', 'sworn', moved(_join([_stud((-0.1 * s + 0.085 * s * math.cos(a), ye - sgn * 0.001 * s, 0.085 * s * math.sin(a)),
                                                                            (0, sgn, 0), 0.016 * s) for a in [2 * math.pi * i / 6 for i in range(6)]]), E))
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * cal * 3.6
        T = E @ Matrix.Translation((0, off, 0))
        mz = _barrel(p, 'b%d_' % i, 0.08 * s, blen, cal, T, seg=12, jacket=0.55, fins=2, lens=False, brake=True, slots=6, spread=cal * 3.6 if barrels > 1 else None)
        muzzles.append(P(T @ mz))
    return trunnion, muzzles, 0.08 * s + blen + trunnion.x, rr * 1.08, E


def _sear_repeater(p, barrels, cal, blen, s, pitch, variant):
    """the Sear repeater (data.js autocannon, issue 1156, the Warden frigate's bow gun): a compact forged casemate at the
    spearhead's root, fixed forward (arc F: the frigate turns to bring it to bear). Local +X the aim, +Z up, origin on the deck.
    A riveted footing, an armoured housing whose front face slopes back over a round port collar, a ball mantlet in the port,
    a rotary cluster of `barrels` barrels round a spindle (a heat jacket over their roots, clamp bands, a muzzle ring), each
    barrel with a dark bore and an ember lens (las: the sear rounds leave the bore hot). Every barrel fires each volley."""
    # the footing: a low riveted plinth sunk into the deck (the casemate's ground)
    p.add('footing', 'mount', 'siron2', block(-0.72 * s, 0.42 * s, 0.44 * s, 0.07 * s, 0.025 * s, zo=0.0))
    st = []
    for i in range(6):
        x = -0.66 * s + i * 0.2 * s
        for sg in (1, -1):
            st.append(_stud((x, sg * 0.44 * s, 0.035 * s), (0, sg, 0), 0.02 * s))
    p.add('footingstud', 'mount', 'sworn', _join(st))
    # the housing: an armoured block, its front end narrower and lower (the sloped glacis over the port), a stepped roof plate
    p.add('housing', 'mount', 'siron', block(-0.64 * s, 0.32 * s, 0.38 * s, 0.25 * s, 0.09 * s, zo=0.3 * s, taper=0.74, ztaper=0.62))
    p.add('housingband', 'mount', 'sworn', block(-0.4 * s, -0.34 * s, 0.395 * s, 0.24 * s, 0.085 * s, zo=0.3 * s))
    p.add('roof', 'mount', 'siron2', block(-0.52 * s, 0.1 * s, 0.29 * s, 0.035 * s, 0.015 * s, zo=0.56 * s))
    p.add('roofstep', 'mount', 'siron', block(-0.44 * s, -0.06 * s, 0.2 * s, 0.03 * s, 0.01 * s, zo=0.61 * s))
    for sg in (1, -1):
        # the cheek plates: a second forged layer on each flank of the housing, rivets along their top edge
        p.add('cheek%d' % (sg > 0), 'mount', 'siron2', block(-0.58 * s, 0.16 * s, 0.025 * s, 0.17 * s, 0.01 * s, yo=sg * 0.385 * s, zo=0.27 * s))
        rv = [_stud((-0.52 * s + k * 0.13 * s, sg * 0.412 * s, 0.4 * s), (0, sg, 0), 0.018 * s) for k in range(6)]
        p.add('cheekstud%d' % (sg > 0), 'mount', 'sworn', _join(rv))
    # the gunner's sight: a narrow ember slit high in the glacis, under a brow
    p.add('sight', 'mount', 'glow', block(0.205 * s, 0.235 * s, 0.11 * s, 0.018 * s, 0, zo=0.47 * s))
    p.add('sightbrow', 'mount', 'sworn', block(0.17 * s, 0.26 * s, 0.14 * s, 0.012 * s, 0, zo=0.5 * s))
    # the port: a round forged collar standing out of the glacis, a rolled lip, a dark throat round the ball
    zc = 0.27 * s
    C = Matrix.Translation((0, 0, zc))
    R = 0.19 * s
    p.add('port', 'mount', 'siron2', moved(revolve([(0.16 * s, R), (0.36 * s, R), (0.4 * s, R * 1.1), (0.43 * s, R * 1.1), (0.43 * s, R * 0.8),
                                                     (0.2 * s, R * 0.8)], 20, closed=True, phase=math.pi / 20), C))
    p.add('portstud', 'mount', 'sworn', moved(_x_studs(0.3 * s, R, 10, 0.02 * s), C))
    p.add('throat', 'mount', 'dark', moved(revolve([(0.22 * s, R * 0.8), (0.22 * s, 0.001)], 20), C))
    trunnion = Vector((0.33 * s, 0, zc))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    mr = 0.14 * s
    ball = [(mr * math.sin(-math.pi / 2 + math.pi * i / 10), max(0.001, mr * math.cos(-math.pi / 2 + math.pi * i / 10))) for i in range(11)]
    p.add('mantlet', 'body', 'siron2', moved(revolve(ball, 18), E))
    p.add('mantletcollar', 'body', 'sworn', moved(ring_band(mr * 0.6, mr * 0.82, mr * 0.3, mr * 0.12, 18), E))
    # the rotary cluster: a spindle, a heat jacket over the barrel roots, clamp bands, barrels round the spindle, a muzzle ring
    rc = cal * 1.7                      # the barrels' circle round the spindle
    x0 = mr * 0.7; xe = x0 + blen
    p.add('spindle', 'body', 'siron2', moved(revolve([(x0, cal * 0.8), (xe - cal * 0.6, cal * 0.8)], 10, cap1=True), E))
    p.add('jacket', 'body', 'siron', moved(revolve([(x0, rc + cal * 1.35), (x0 + blen * 0.34, rc + cal * 1.35), (x0 + blen * 0.34 + cal, rc + cal * 0.9),
                                                    (x0 + blen * 0.34 + cal, 0.001)], 16, cap0=True, phase=math.pi / 16), E))
    for i, f in enumerate((0.08, 0.2)):
        p.add('jacketfin%d' % i, 'body', 'sworn', moved(ring_band(x0 + blen * f, rc + cal * 1.35, cal * 0.7, cal * 0.25, 16), E))
    for i, f in enumerate((0.58, 0.82)):
        p.add('clamp%d' % i, 'body', 'siron2', moved(ring_band(x0 + blen * f, rc + cal * 0.95, cal * 1.1, cal * 0.3, 16), E))
    p.add('muzzlering', 'body', 'sworn', moved(revolve([(xe - cal * 1.6, rc + cal * 1.15), (xe - cal * 0.3, rc + cal * 1.15), (xe - cal * 0.3, rc + cal * 0.7),
                                                       (xe - cal * 1.6, rc + cal * 0.7)], 16, closed=True), E))
    muzzles = []
    for i in range(barrels):
        a = math.pi / 2 + 2 * math.pi * i / barrels
        T = E @ Matrix.Translation((0, rc * math.cos(a), rc * math.sin(a)))
        p.add('b%d_barrel' % i, 'body', 'siron', moved(revolve([(x0 + blen * 0.3, cal), (xe - cal * 0.8, cal * 0.95)], 10, phase=math.pi / 10), T))
        p.add('b%d_muzzle' % i, 'body', 'sworn', moved(revolve([(xe - cal * 0.8, cal * 0.95), (xe - cal * 0.4, cal * 1.25), (xe, cal * 1.3), (xe, cal * 0.6),
                                                                (xe - cal * 1.6, cal * 0.6)], 10, phase=math.pi / 10), T))
        p.add('b%d_bore' % i, 'body', 'dark', moved(revolve([(xe - cal * 1.6, 0.001), (xe - cal * 1.6, cal * 0.61)], 10), T))
        p.add('b%d_lens' % i, 'body', 'embar', moved(revolve([(xe - cal * 1.5, cal * 0.5), (xe - cal * 1.45, 0.001)], 10, cap0=True), T))
        muzzles.append(P(T @ Vector((xe, 0, 0))))
    return trunnion, muzzles, xe + trunnion.x, 0.44 * s, E


GUN_BUILDERS = {'hbattery': _broadside, 'battery': _broadside, 'turret': _sear_turret, 'flak': _spark_flak, 'autocannon': _sear_repeater}


def gun(barrels=1, cal=0.12, blen=1.6, size=1.0, mount='turret', pitch=0.0, variant=0, seg=14, weapon='turret'):
    """a Sunward weapon mount, built from the weapon it carries (data.js id hbattery, turret or flak; WEAPONS says how each
    works). Origin on the hull surface at the mount centre, local +Z the mount normal, +X the rest aim (a turret) or the bow (a
    casemate, whose pitch is its train out from the hull axis). Fixed pieces are 'mount'; a turret's turning pieces are 'turn'
    (R219); a casemate's ball and barrel stay 'body' (fixed on the ship node)."""
    fn = GUN_BUILDERS[weapon]
    if weapon in ('hbattery', 'battery', 'autocannon'):
        assert mount == 'casemate', 'the sear broadsides and the Sear repeater sit in casemates'
    else:
        assert mount == 'turret', 'the sear turret and the spark flak are turrets'
    p = Part('gun')
    trunnion, muzzles, reach, radius, E = fn(p, barrels, cal, blen, size, pitch, variant)
    if mount == 'turret':
        for c in p.comps:
            if c['role'] == 'body':
                c['role'] = 'turn'
    p.fit = dict(pivot=P((0, 0, trunnion.z)), trunnion=P(trunnion), muzzles=muzzles, reach=reach,
                 aim=D(E.to_3x3() @ Vector((1, 0, 0))), up=D((0, 0, 1)), mount=mount, radius=radius)
    return p


# ---------------------------------------------------------------------------------------------------- the prow lance
def _xsec(rings, cap1=False):
    """a loft through cross-sections [(x, [(y, z)] * n)] in revolve's face order (rings out along the profile, so a section
    list that runs forward on the outside and back on the inside makes a hollow solid), cap1 closes the last with a fan"""
    V, F = [], []
    n = len(rings[0][1])
    for x, pts in rings:
        V.extend((x, y, z) for (y, z) in pts)
    for j in range(len(rings) - 1):
        for i in range(n):
            F.append((j * n + i, j * n + (i + 1) % n, (j + 1) * n + (i + 1) % n, (j + 1) * n + i))
    if cap1:
        c = len(V); V.append((rings[-1][0], 0.0, 0.0)); o = (len(rings) - 1) * n
        for i in range(n):
            F.append((c, o + i, o + (i + 1) % n))
    return V, F


def _diamond(rr, n=16, hz=1.0):
    """n points round a diamond (the spearhead's section: points at the sides and at the top and bottom), |y| + |z|/hz = rr"""
    out = []
    for i in range(n):
        a = 2 * math.pi * i / n
        c, s_ = math.cos(a), math.sin(a)
        t = rr / (abs(c) + abs(s_) / hz)
        out.append((t * c, t * s_))
    return out


def _circle(rr, n=16):
    return [(rr * math.cos(2 * math.pi * i / n), rr * math.sin(2 * math.pi * i / n)) for i in range(n)]


def spinal(length, r=0.2, seg=8, depth=None, point=None, maw=False, **kw):
    """the Oath lance (data.js lance, slot F; issue 1157, the Vigil cruiser): ONE emitter set into the spearhead's point, never a
    big glowing disc (the Board's brief, R331 job). Origin at the root inside the bow, +X forward, the muzzle face at x = length
    (the ship's point). Stepped octagonal breech collars at the root (the mount: they sink into the bow); a banded capacitor
    housing; a forged octagonal muzzle collar with a rolled lip that the blade's facets run into; a deep dark bore with two
    focusing rings, and a small ember lens at the back of the bore (the only light). K.spinal places it."""
    p = Part('spinal')
    p.type = 'lance'
    ph = math.pi / seg
    dp = depth or length * 0.4          # the bore's depth behind the muzzle face
    xc = length - dp - 0.06             # where the muzzle collar starts
    # the breech: three stepped collars, widest at the root (they sit inside the bow)
    xs = [-0.25 * length, 0.08 * length, 0.2 * length, 0.3 * length]
    for i in range(3):
        a, b = xs[i], xs[i + 1]
        rr = r * (1.55 - 0.12 * i)
        p.add('breech%d' % i, 'mount', 'siron2' if i % 2 == 0 else 'siron',
              revolve([(a, rr * 0.7), (a, rr), (b - 0.03, rr), (b - 0.01, rr * 0.94), (b - 0.01, rr * 0.7)], seg, closed=True, phase=ph))
    # the capacitor housing: an octagonal column with forged bands and studs, the power trunk's feed
    hr = 'mount' if point else 'body'   # with a point the housing sits inside the bow, behind the point's collar
    # (issue 2437) with a point the housing stops where the point's diamond collar starts: past it the octagonal housing and its
    # bands broke out through the collar's facets as stray ribs, and their rivets floated in the air; the bands then ride the
    # collar as forged straps (below)
    xh = min(xc, max(point[0], xs[3] + 0.02)) if point else xc
    if maw:   # issue 3829: the maw's short throat: the housing stops behind the bore's back, so it never caps the ember
        xh = max(xs[3] + 0.02, min(xh, length - dp * 1.7 - 0.01))
    p.add('housing', hr, 'siron', revolve([(xs[3], r * 1.16), (xh, r * 1.16)], seg, cap0=True, cap1=True, phase=ph))
    if not point:
        for i in range(3):
            x = xs[3] + (xc - xs[3]) * (i + 0.5) / 3
            p.add('band%d' % i, hr, 'sworn', _cband(x, r * 1.16, r * 0.28, r * 0.09, seg, ph))
            # seated rivets: on the band's flat faces (the octagon's face middles), sunk a little into the iron
            p.add('bandstud%d' % i, hr, 'sworn', _x_studs(x, (r * 1.16 + r * 0.09) * math.cos(ph) - r * 0.01, seg, r * 0.07))
    # the muzzle collar: the point of the blade; outer octagon, rolled lip at the face, the bore wall inside
    if point and maw:
        # issue 3829 (Neon's Dec 13 look, Ryan's add): the Vigil's hooded bow maw. The sheet's two forged blades run past the
        # muzzle above and below it, so the lance no longer stands out of the point as a pale banded pipe: the spearhead's
        # diamond closes onto a short round throat in dark foundry bronze, its face set back between the blades, and the
        # bore opens wide on a deep ember glow (the concept's glowing maw). No bright worked iron outside the bore.
        x0, w0, hz = point
        xq = x0 + 0.08                  # the diamond closes onto the round throat here (just ahead of the hull's face)
        ro = r * 1.0                    # the throat's outer radius
        p.add('collar', 'mount', 'siron2', _xsec([(x0 - 0.05, _diamond(w0, 16, hz)), (xq, _diamond(ro * 1.12, 16, hz)),
                                                 (xq, _circle(r * 0.74)), (length - dp + 0.02, _circle(r * 0.74))]))
        # the throat ring: a forged bronze rim with a chamfered crown and a counterbored face, a strap and a ring of face bolts
        p.add('lip', 'body', 'sbronze', revolve([(xq, r * 0.74), (xq, ro), (length - 0.22 * r, ro), (length - 0.12 * r, ro * 1.06),
                                                 (length - 0.03 * r, ro * 1.08), (length, ro * 1.02), (length, r * 0.86),
                                                 (length - 0.08 * r, r * 0.78), (length - 0.08 * r, r * 0.74)], 32, closed=True))
        for i, f in enumerate((0.3, 0.62)):
            xb_ = xq + (length - 0.22 * r - xq) * f
            p.add('band%d' % i, 'body', 'sun_bronze', _cband(xb_, ro, 0.10 * r, 0.05 * r, 32))
            p.add('bandstud%d' % i, 'body', 'sbronze', _x_studs(xb_, (ro + 0.05 * r) * math.cos(math.pi / 32) - 0.004 * r, 10, 0.035 * r,
                                                               phase=math.pi / 10 * i))
        p.add('lipbolt', 'body', 'sbronze', _join([_stud((length - 0.002 * r, r * 0.95 * math.cos(a), r * 0.95 * math.sin(a)), (1, 0, 0), 0.035 * r)
                                                  for a in [2 * math.pi * (i + 0.5) / 12 for i in range(12)]]))
    elif point:
        # point = (x0, half-width, height share): the spearhead's own diamond section from x0 converging on the muzzle face, so
        # the blade's facets run into the emitter: one point, the bore opening in its face (designs.md: emitter in its face)
        x0, w0, hz = point
        xc = x0
        # (rev 2, the Board: "a readable housing at the spearhead point: a forged collar and a dark bore with an ember lens, about
        # a third of the concept's opening, clearly visible at the battle camera"): the diamond runs into a heavy round forged
        # muzzle ring that stands proud of the point, studded, with a rolled lip
        xr = length - 0.6 * r
        p.add('collar', 'mount', 'siron2', _xsec([(x0, _diamond(w0, 16, hz)), (xr + 0.02, _diamond(r * 1.3, 16, hz)),
                                                 (xr + 0.02, _circle(r * 0.74)), (length - dp + 0.02, _circle(r * 0.74))]))
        # two forged straps round the diamond collar (the housing's bands, issue 2437), rivets seated on their flat faces
        xq = xr + 0.02
        t = r * 0.07

        def wat(xx):
            return w0 + (r * 1.3 - w0) * (xx - x0) / (xq - x0)
        for i, f in enumerate((0.3, 0.68)):
            x = x0 + (xq - x0) * f
            hw_ = r * 0.13
            p.add('band%d' % i, 'mount', 'sworn', _xsec([(x - hw_, _diamond(wat(x - hw_) - t * 0.5, 16, hz)), (x - hw_, _diamond(wat(x - hw_) + t, 16, hz)),
                                                         (x + hw_, _diamond(wat(x + hw_) + t, 16, hz)), (x + hw_, _diamond(wat(x + hw_) - t * 0.5, 16, hz))]))
            pts = _diamond(wat(x) + t, 16, hz)
            st = []
            for j in range(0, 16, 2):
                (ya, za), (yb, zb) = pts[j], pts[(j + 1) % 16]
                my, mz = (ya + yb) / 2, (za + zb) / 2
                ny, nz = (zb - za), -(yb - ya)
                if ny * my + nz * mz < 0:
                    ny, nz = -ny, -nz
                k = math.hypot(ny, nz) or 1.0
                ny, nz = ny / k, nz / k
                st.append(_stud((x, my - ny * r * 0.01, mz - nz * r * 0.01), (0, ny, nz), r * 0.05))
            p.add('bandstud%d' % i, 'mount', 'sworn', _join(st))
        # the muzzle ring: a rolled lip with a chamfered crown, the face counterbored in to the bore, a ring of face bolts
        p.add('lip', 'body', 'sworn', revolve([(xr, r * 0.74), (xr, r * 1.16), (length - 0.16 * r, r * 1.16), (length - 0.1 * r, r * 1.22), (length - 0.03 * r, r * 1.27),
                                              (length, r * 1.21), (length, r * 0.92), (length - 0.05 * r, r * 0.8), (length - 0.05 * r, r * 0.74)], 32, closed=True))
        p.add('lipband', 'body', 'siron2', _cband(xr + 0.22 * r, r * 1.16, 0.12 * r, 0.05 * r, 32))
        p.add('lipstud', 'body', 'sworn', _x_studs(xr + 0.38 * r, r * 1.16 * math.cos(math.pi / 32) - 0.005 * r, 12, 0.045 * r))
        p.add('lipbolt', 'body', 'sworn', _join([_stud((length - 0.002 * r, r * 1.06 * math.cos(a), r * 1.06 * math.sin(a)), (1, 0, 0), 0.04 * r)
                                                 for a in [2 * math.pi * (i + 0.5) / 12 for i in range(12)]]))
    else:
        p.add('collar', 'body', 'siron2', revolve([(xc, r * 1.55), (length - 0.25 * r, r * 1.02), (length, r * 1.1), (length + 0.03 * r, r * 1.0), (length + 0.03 * r, r * 0.62),
                                                   (xc + 0.04, r * 0.62)], seg, closed=True, phase=ph))
        p.add('lip', 'body', 'sworn', revolve([(length - 0.2 * r, r * 1.03), (length - 0.2 * r, r * 1.12), (length - 0.07 * r, r * 1.12), (length - 0.07 * r, r * 1.03)],
                                              seg, closed=True, phase=ph))
    # the bore: a dark liner stepping in, two focusing rings, the small ember lens at the back
    xb = length - dp
    q = 1.2 if point else 1.0   # the pointed muzzle's bore fills its forged ring
    # (issue 2437) the bore runs deeper than the fit's muzzle point, dark iron focusing rings stepping in down it, and the ember
    # sits only at its back (a small lens and a thin hot ring before it): before, a big ember ring near the mouth lit the whole bore
    xbv = length - dp * 1.7
    p.add('bore', 'mount', 'dark', revolve([(length + 0.01 * r, r * 0.6 * q), (xbv, r * 0.6 * q), (xbv, 0.001)], 16, phase=ph))
    for i, f in enumerate((0.22, 0.48, 0.74)):
        x = length - dp * 1.7 * f
        ri = r * q * ((0.54 if maw else 0.5) - 0.04 * i)
        p.add('focus%d' % i, 'mount', 'sbronze' if maw else 'sworn',
              revolve([(x - 0.05 * r, r * 0.6 * q), (x - 0.05 * r, ri), (x + 0.05 * r, ri), (x + 0.05 * r, r * 0.6 * q)], 16, closed=True))
    p.add('focusglow', 'mount', 'embar', ring_band(xbv + 0.14 * r, r * 0.6 * q, 0.06 * r, -0.08 * r, 16))
    # issue 3829: the maw's ember fills the back of the bore (the concept's glowing maw), still deep-set behind the focus rings
    lr = 0.5 if maw else 0.34
    p.add('lens', 'mount', 'embar', revolve([(xbv + 0.005, r * lr * q), (xbv + 0.05 * r, r * (lr - 0.07) * q), (xbv + 0.09 * r, 0.001)], 16, cap0=True))
    tip = xb + 0.06 * r   # the fit's muzzle point stays where it was (the lane, the fire point and the checks read it)
    p.fit = dict(muzzles=[P((tip, 0, 0))], lane_from=P((length + 0.05, 0, 0)), pivot=P((length - 0.05, 0, 0)), trunnion=P((length - 0.05, 0, 0)),
                 reach=0.1, aim=D((1, 0, 0)), up=D((0, 0, 1)), mount='spinal', radius=r * 1.2, bore=r * 0.6 * q)
    return p


# ---------------------------------------------------------------------------------------------------- the radiator spires
# (issue 2437, fittings agent) True: the core and posts end inside the forged cap, so the blade and raked caps show their
# designed sweep from the side. False: the old build, where the core and fore post stood up to h through the swept cap (a flat
# topped side outline, an ember wedge and an iron stub above the cap). The one outline change of the detail pass; the
# combined pass decides.
_SPIRE_TOP_UNDER_CAP = True
# issue 3953: the crown's furnace bed sits this far under the cap's top line (flagship world units, before the part's scale),
# under dark forged cooling bars this wide, about this far apart
_FIN_CAP_GAP = 0.015     # issue 3953: clear air between a fin's top and a swept cap's underside
_FIN_CAP_KEEP = 0.4      # a fin cut shorter than this share of its length under a swept cap is left out
_SLAT_GAP = 0.26         # issue 3953: a gap between spire fins wider than this gets louvre slats over the lit core
_SLAT_PITCH = 0.06
_SLAT_KEEP = 0.15       # a slat cut shorter than this share of the core under a swept cap is left out
_SLAT_GAP_CAP = 0.16     # the gap left under a swept cap's high end that gets slats (a flat cap's own gap is 0.08)
_CROWN_SINK = 0.022
_CROWN_BAR = 0.016
_CROWN_BAR_PITCH = 0.055
def radiator(h, L, spread=0.36, profile=0, fins=None, pitch=0.17, t=0.2, seed=0, lean=None, bars=None, glow='fins', scale=1.0,
             open_fins=False):
    """a radiator spire, standing on the spine block: origin at the root's foot on the spine top, +X forward, +Z up. It sheds
    the reactor's heat (factions.md: the spires glow because they shed the reactor's heat), so it is all radiator: a tapering
    forged column whose two faces are a glowing heat core (the bar) behind a stack of horizontal iron heat fins standing out
    to each side (a heat sink, never a window or an organ pipe), iron posts fore and aft framing the core, a forged cap, gusset
    braces at the root. Never a steeple, a cross, a statue or a mast. profile 0 blade (the cap swept back), 1 stepped (a
    narrower upper tier on a shoulder), 2 twin (two columns sharing one fin stack), 3 raked (the leading edge raked back).
    h: height over the root foot, L: length along the spine at the root, spread: how far the lowest fins reach out each side.
    glow: 'fins' (the first S8 build: fins packed 0.17 apart, so the glowing stack reads as one whole lit tower) or 'slats'
    (R331, Nov 19 2026: the ember in the fin slats, the one Sunward spire treatment, R333; Ryan, Nov 20 on the Warden: "fix
    ember glow", like the concept: the heat core glows ember the full height of the column and the fins are dark iron ribs
    over it, 0.15 apart and reaching 45 percent as far out, so the glow shows in the slats between the ribs, never on fin
    tips or as a whole lit tower; call it with glow='slats' and no other setting).
    scale (issue 1156, the Warden frigate): build the spire at h / scale and shrink the whole part by scale, so a small hull's
    spire keeps the flagship's proportions of root, fins and cap (their sizes below are flagship world sizes) instead of a tall
    root under a few fins; h, L and spread stay world sizes.
    Detail pass (issue 2437, R486, fittings agent), the outline from above and the side unchanged: chamfered posts with forged
    straps, thin fins tapering to a crisp edge, tie rods through the fin tips, a bolted root socket and gusset foot pads, and
    a forged cap in courses (riveted skirt, an ember vent in the waist, an ember crown grille under cross bars) that the core
    and posts now end inside. open_fins extends and trims the iron blades around the same recessed heat core, for the short
    capital spires and the armoured carrier slot. The outer blades remain unlit."""
    assert glow in ('fins', 'slats')
    if scale != 1.0:
        part = radiator(h / scale, L / scale, spread / scale, profile, fins, pitch, t, seed, lean, bars,
                        glow=glow, open_fins=open_fins)
        return part.transform(Matrix.Scale(scale, 4))
    if glow == 'slats':
        pitch = 0.15
        spread *= 0.74 if open_fins else 0.45
    core_mat, fin_mat = ('embar', 'sworn' if open_fins else 'siron2') if glow == 'slats' else ('siron2', 'embar')
    p = Part('radiator')
    p.type = 'radiator'
    zr = 0.26
    p.add('root', 'mount', 'siron2', block(-L / 2 - 0.04, L / 2 + 0.04, t * 1.9, 0.16, 0.06, zo=0.1))
    p.add('rootstep', 'mount', 'siron', block(-L / 2 + 0.03, L / 2 - 0.03, t * 1.35, 0.05, 0.02, zo=0.29))
    st = []
    for x in (-L / 2 + 0.03, L / 2 - 0.03):
        for sg in (1, -1):
            st.append(_stud((x, sg * t * 1.9, 0.15), (0, sg, 0), 0.025))
    p.add('rootstud', 'mount', 'sworn', _join(st))
    shoulder = 0.62

    def span(z):
        """the column's fore and aft edges and its half-thickness at height z"""
        f = (z - zr) / max(0.01, h - zr)
        top = 0.72 if profile != 1 else (0.88 if f < shoulder else 0.6)
        k = 1 - (1 - top) * (f if profile != 1 else (f / shoulder * 0.25 if f < shoulder else 1.0))
        xa, xb = -L / 2 * k, L / 2 * k
        if profile == 3:
            xb -= L * 0.35 * f          # the raked leading edge
        return xa, xb, t / 2 * (1 - 0.2 * f)

    def cap_z(x, xa, xb):
        if profile == 0:
            return h - 0.28 * (x - xa) / max(0.01, xb - xa)      # swept back: highest aft
        if profile == 3:
            return h - 0.12 * (x - xa) / max(0.01, xb - xa)
        return h

    def stack(rs, caps=True):
        """a loft through rings of equal vertex count, capped at both ends"""
        m = len(rs[0])
        V, F = [], []
        for r in rs:
            V.extend(r)
        for i in range(len(rs) - 1):
            for j in range(m):
                a, b = i * m + j, i * m + (j + 1) % m
                F.append((a, b, b + m, a + m))
        if caps:
            o = (len(rs) - 1) * m
            F.append(tuple(range(m))[::-1]); F.append(tuple(range(o, o + m)))
        return V, F
    cols = [(0, 1)] if profile != 2 else [(-1, 0), (1, 0)]
    n = fins or (max(3, int((h - zr - 0.3) / pitch) + 1) if glow == 'slats' else max(5, int((h - zr - 0.3) / pitch)))
    if open_fins and fins is None:
        # Use the extra blade reach to read the dark gaps, not more glowing specks.
        n = max(3, round((h - zr - 0.42) / 0.21) + 1)
    fin_levels = [zr + 0.2 + i * (h - zr - 0.42) / max(1, n - 1) for i in range(n)]
    # (issue 2437, fittings agent) the column is straight between its kinks, so it is lofted through only the rings where its
    # outline bends (the stepped profile's shoulder): the same outline as the old eight-ring stack for far fewer triangles,
    # which pays for the forged detail below. Its top now ends inside the cap, under the cap's own slope: before, the core
    # and the fore post stood up through the swept caps, an ember block and an iron stub poking out of the forged cap.
    nz = 8
    zs = [zr + (h - zr) * i / nz for i in range(nz + 1)]
    zs = [zs[0], zs[4], zs[5], zs[-1]] if profile == 1 else [zs[0], zs[-1]]
    caps = []
    for ci, (cx, _) in enumerate(cols):
        def edge(z, i, _cx=cx):
            xa, xb, th = span(z)
            if profile == 2:
                w = (xb - xa) * 0.4; c = (xa + xb) / 2 + _cx * (xb - xa) * 0.3
                xa, xb = c - w / 2, c + w / 2
                th *= 0.85
            return xa, xb, th
        xa, xb, th = edge(h, 0)
        zc = [cap_z(x, xa, xb) for x in (xa, xb)]
        caps.append((xa, xb, zc))

        def ztop(x, _xa=xa, _xb=xb, _zc=zc):
            """the column's top under the cap: 0.105 below the cap's crown line at x (inside the cap skirt, clear of capwaist)"""
            if not _SPIRE_TOP_UNDER_CAP:
                return h
            u = min(1.0, max(0.0, (x - _xa) / max(0.01, _xb - _xa)))
            return _zc[0] + (_zc[1] - _zc[0]) * u - 0.105

        def ring(pts, z, last):
            return [(x, y, ztop(x) if last else z) for (x, y) in pts]
        # the heat core: a glowing slab through the column (the bars), then the iron posts fore and aft and the fin stack over it;
        # the posts are chamfered on all four long edges (an eight-sided forged section, crisp at the close view)
        secs_core, post_a, post_b = [], [], []
        ch = 0.022
        for zi, z in enumerate(zs):
            last = zi == len(zs) - 1
            xa_, xb_, th_ = edge(z, 0)
            z_ring = z - 0.015 if zi == 0 else z
            secs_core.append(ring([(xa_ + 0.06, -th_), (xb_ - 0.06, -th_), (xb_ - 0.06, th_), (xa_ + 0.06, th_)], z_ring, last))
            for xx, dst in ((xa_, post_a), (xb_ - 0.1, post_b)):
                y0, y1 = -th_ - 0.02, th_ + 0.02
                dst.append(ring([(xx + ch, y0), (xx + 0.1 - ch, y0), (xx + 0.1, y0 + ch), (xx + 0.1, y1 - ch), (xx + 0.1 - ch, y1), (xx + ch, y1),
                                 (xx, y1 - ch), (xx, y0 + ch)], z_ring, last))
        p.add('bar%d' % ci, 'body', core_mat, stack(secs_core))
        p.add('column%d' % ci, 'body', 'siron', _join([stack(post_a), stack(post_b)]))
        # forged straps: two iron bands clamped round each post at a third and two thirds of its height
        bands = []
        for fz in (0.36, 0.7):
            z = zr + (h - zr) * fz
            xa_, xb_, th_ = edge(z, 0)
            for xx in (xa_, xb_ - 0.1):
                if z + 0.04 < ztop(xx + 0.05) - 0.02:
                    bands.append(_wbox(xx - 0.004, xx + 0.104, -th_ - 0.034, th_ + 0.034, z - 0.035, z + 0.035))
        if bands:
            p.add('columnstrap%d' % ci, 'body', 'siron2', _join(bands))
        # the forged cap, in three courses inside the old cap's outline (so the spire's outline from above and the side is
        # unchanged): a riveted skirt, a recessed waist with an ember heat vent and two iron louvre bars on each face, and a
        # chamfered crown. Each course follows the crown line, so the blade and raked caps keep their sweep.
        def env(dz):
            """the old cap's outline at dz above the crown line: (overhang past the column ends, half-width)"""
            fr = (dz + 0.14) / 0.18
            return 0.04 - 0.03 * fr, (th + 0.06) + (th * 0.5 - th - 0.06) * fr

        def course(dz0, dz1, y0=None, y1=None, inset=0.0, x0=None, x1=None):
            ox0, hy0 = env(dz0); ox1, hy1 = env(dz1)
            if y0 is not None:
                hy0, hy1 = y0, y1
                ox0 = ox1 = min(ox0, ox1)
            a0, b0 = (xa - ox0 + inset, xb + ox0 - inset) if x0 is None else (x0, x1)
            a1, b1 = (xa - ox1 + inset, xb + ox1 - inset) if x0 is None else (x0, x1)

            def zz(x, dz):
                u = min(1.0, max(0.0, (x - xa) / max(0.01, xb - xa))) if x0 is not None else (0.0 if x < (xa + xb) / 2 else 1.0)
                return zc[0] + (zc[1] - zc[0]) * u + dz
            V = [(a0, -hy0, zz(a0, dz0)), (b0, -hy0, zz(b0, dz0)), (b0, hy0, zz(b0, dz0)), (a0, hy0, zz(a0, dz0)),
                 (a1, -hy1, zz(a1, dz1)), (b1, -hy1, zz(b1, dz1)), (b1, hy1, zz(b1, dz1)), (a1, hy1, zz(a1, dz1))]
            return V, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        p.add('cap%d' % ci, 'body', 'sun_bronze', course(-0.14, -0.085))
        # issue 3953 (Ryan, Dec 14: the lit caps read as "single note patches of orange and yellow"): the band under the crown is
        # oil-dark bronze, not the pale gold trim, so the cap reads forged and scorched round its heat
        p.add('capband%d' % ci, 'body', 'sun_bronze', course(-0.04, -0.025))
        # the crown's heat vent: above a thin iron crown band, the whole top of the cap between two forged end blocks is an
        # ember grille whose sloped sides follow the old cap's own slope (the end blocks carry the old cap's top corners, so the
        # outline is unchanged). The lit crown is the "burning spires" read at the battle camera (R360 brighter ember), as
        # large as the old cap-top glow, which came from the core standing up through the cap by accident. The flat caps
        # (stepped, twin) keep a cross bar over the middle; the swept caps (blade, raked) leave their sloped top lit end to end.
        ey = env(0.04)[1] + 0.006
        # issue 3953: the crown is a furnace grille, no longer a lit slab. The heat bed (sun_tip, drawn as a recessed furnace bed
        # on the emission map: charred at its edges, hot deep in the middle) sits CROWN_SINK below the cap's top line, between
        # the two forged end blocks and under a row of dark forged cooling bars across it, so from the battle camera the cap
        # reads as scorched iron with the heat glowing up between the bars. The end blocks and bars are dark forged iron
        # (siron2), not the pale gold trim; their tops are the old cap's top, so the outline from above and the side is unchanged.
        p.add('capcrown%d' % ci, 'body', 'sun_tip', course(-0.025, 0.034 - _CROWN_SINK, env(-0.025)[1] - 0.004, env(0.034)[1],
                                                           x0=xa + 0.035, x1=xb - 0.035))
        xm = (xa + xb) / 2
        cb = [course(-0.04, 0.04, ey, ey, x0=xa - 0.01, x1=xa + 0.035), course(-0.04, 0.04, ey, ey, x0=xb - 0.035, x1=xb + 0.01)]
        gx0, gx1 = xa + 0.035, xb - 0.035
        nb = max(2, int(round((gx1 - gx0) / _CROWN_BAR_PITCH)))
        for k in range(1, nb):
            xg = gx0 + (gx1 - gx0) * k / nb
            cb.append(course(-0.005, 0.04, ey, ey, x0=xg - _CROWN_BAR / 2, x1=xg + _CROWN_BAR / 2))
        p.add('capbar%d' % ci, 'body', 'siron2', _join(cb))
        wy = th * 0.82
        p.add('capwaist%d' % ci, 'body', 'siron', course(-0.09, -0.035, wy, wy, 0.0))
        vx0, vx1 = xa + 0.05, xb - 0.05
        # the waist heat vent is the same furnace bed (sun_tip joins the crown's light), graded under its two iron louvre bars
        p.add('capvent%d' % ci, 'body', 'sun_tip', course(-0.082, -0.043, wy + 0.006, wy + 0.006, x0=vx0, x1=vx1))
        lv = []
        # issue 2460's CROSS test: on the swept caps the low end of the cap comes down over the top fins, so a louvre bar there
        # would pass through a fin; such a bar is left out (the fin itself carries the face there)
        for u in (1 / 3, 2 / 3):
            x = vx0 + (vx1 - vx0) * u
            zl = [zc[0] + (zc[1] - zc[0]) * min(1.0, max(0.0, (xx - xa) / max(0.01, xb - xa))) for xx in (x - 0.014, x + 0.014)]
            if any(min(zl) - 0.088 - 0.03 < f < max(zl) - 0.037 + 0.03 for f in fin_levels):
                continue
            lv.append(course(-0.088, -0.037, wy + 0.022, wy + 0.022, x0=x - 0.014, x1=x + 0.014))
        if lv:
            p.add('caplouvre%d' % ci, 'body', 'siron2', _join(lv))
        cs = []
        hy = env(-0.112)[1]
        for u in (0.2, 0.8):
            x = xa + (xb - xa) * u
            z = zc[0] + (zc[1] - zc[0]) * u - 0.112
            for sg in (1, -1):
                cs.append(_stud((x, sg * hy, z), (0, sg, 0), 0.016))
        p.add('capstud%d' % ci, 'body', 'sworn', _join(cs))
        # rivet lines down both posts on both faces, at the hull's rivet pitch (R224: the spire carries the hull's detail);
        # none where a strap clamps the post or above the post's top under the cap
        straps = [zr + (h - zr) * fz for fz in (0.36, 0.7)]
        rv = []
        for z in [zr + 0.12 + k * 0.13 for k in range(int((h - zr - 0.3) / 0.13))]:
            xa_, xb_, th_ = edge(z, 0)
            if any(abs(z + 0.06 - s) < 0.06 for s in straps):
                continue
            for xx in (xa_ + 0.05, xb_ - 0.05):
                if z + 0.08 > ztop(xx) - 0.03:
                    continue
                for sg in (1, -1):
                    rv.append(_stud((xx, sg * (th_ + 0.02), z + 0.06), (0, sg, 0), 0.02))
        p.add('rivet%d' % ci, 'body', 'sworn', _join(rv))
        if profile == 1:
            zsh = zr + (h - zr) * shoulder
            xa2, xb2, th2 = span(zsh - 0.01)
            p.add('shoulder%d' % ci, 'body', 'siron2', block(xa2 - 0.03, xb2 + 0.03, th2 + 0.08, 0.05, 0.02, zo=zsh - 0.02))
        # the forged root socket: a cheek plate on each face gripping the column's foot between the posts, bolted through
        xa0, xb0, th0 = edge(zr, 0)
        p.add('rootsocket%d' % ci, 'mount', 'siron2', _join([_wslab([(xa0 + 0.1, 0.3), (xb0 - 0.1, 0.3), (xb0 - 0.1, zr + 0.17), (xb0 - 0.13, zr + 0.21),
                                                                  (xa0 + 0.13, zr + 0.21), (xa0 + 0.1, zr + 0.17)], *sorted((sg * th0, sg * (th0 + 0.05)))) for sg in (1, -1)]))
        sb = []
        for u in (0.25, 0.5, 0.75):
            x = xa0 + 0.1 + (xb0 - xa0 - 0.2) * u
            for sg in (1, -1):
                sb.append(_stud((x, sg * (th0 + 0.05), zr + 0.1), (0, sg, 0), 0.018))
        p.add('rootsocketbolt%d' % ci, 'mount', 'sworn', _join(sb))
    # the fin stack: horizontal iron fins across the column, reaching out each side, shorter toward the top. (issue 2437) Each
    # fin is forged thin and tapers to a crisp outer edge, chamfered top and bottom, so the stack reads as sharp iron blades
    # with dark-edged ember slats between them; iron tie rods run down through the fin tips fore and aft, as a real heat sink
    # stack is held, one pair of rods per tier (the stepped profile's two tiers each get their own)

    def under_caps(ztop):
        """the furthest x forward a horizontal piece whose top is at ztop may reach and stay FIN_CAP_GAP clear under every
        swept cap's underside (the skirt, 0.14 below the crown line); +inf where no cap comes down to it"""
        xc = float('inf')
        for (cxa, cxb, czc) in caps:
            under = czc[0] - 0.14 - (ztop + _FIN_CAP_GAP)      # clearance under the cap at its aft (high) end
            drop = czc[0] - czc[1]
            if drop > 0 and under < drop:
                xc = min(xc, cxa + (cxb - cxa) * max(0.0, under) / drop)
        return xc
    fv = []
    rows = []
    for z in fin_levels:
        if profile == 1 and abs((z - zr) / (h - zr) - shoulder) < 0.04:
            continue
        xa, xb, th = span(z)
        f = (z - zr) / (h - zr)
        reach = th + 0.04 + spread * (1 - 0.25 * f)
        e = 0.05
        # issue 3953 (Ryan's catch on the S9O aft spire): a swept cap (blade, raked) comes down at its fore end below the top
        # fins, so a full-length fin ran straight through the cap's low end. A fin now stops FIN_CAP_GAP under the cap's
        # underside (the skirt, 0.14 below its crown line): it is cut short fore of where the slope meets it, and left out when
        # less than FIN_CAP_KEEP of its length would remain, so the cap sits clean on the column above its last whole fin.
        x_cut = under_caps(z + 0.02)
        xb_full, trimmed = xb, x_cut < xb - e
        if trimmed:
            xb = x_cut + e
            if (xb - xa - 2 * e) < _FIN_CAP_KEEP * (xb_full - xa - 2 * e):
                continue
        rows.append((z, xa, xb, reach, profile == 1 and f >= shoulder, trimmed))
        for sg in (1, -1):
            y0, y1 = sg * (th - 0.01), sg * reach
            ti = sg * 0.03   # the tip's chamfer run-in
            V = [(xa + e, y0, z - 0.02), (xb - e, y0, z - 0.02), (xb - e, y1, z - 0.006), (xa + e, y1, z - 0.006),
                 (xa + e + 0.022, y0, z + 0.02), (xb - e - 0.022, y0, z + 0.02), (xb - e - 0.028, y1 - ti, z + 0.008), (xa + e + 0.028, y1 - ti, z + 0.008)]
            fv.append((V, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]))
    p.add('fin', 'body', fin_mat, _join(fv))
    # issue 3953 (Astra's catch on V18): where two fins stand much further apart than the stack's pitch (the stepped
    # profile leaves out the fin at its shoulder; on the V18 carrier slot that gap is the part the armoured housing shows),
    # the lit core read as one flat ember bar. Such a gap now carries a row of recessed dark forged louvre slats across both
    # core faces, between the posts, so the heat shows in slots between iron there too, as everywhere else on the stack.
    if glow == 'slats' and profile != 2:
        lz = sorted(r[0] for r in rows)
        zsh = zr + (h - zr) * shoulder
        sl = []
        gaps = [(z0, z1) for z0, z1 in zip(lz, lz[1:]) if z1 - z0 > _SLAT_GAP]
        # under a swept cap the fins that would run into it are cut or left out, so the core between the last whole fin and
        # the cap's high end (the wedge under the slope) gets the same slats, each cut short under the slope like the fins
        # and none where a cut fin already stands
        whole_z = [r[0] for r in rows if not r[5]]
        swept = [czc[0] - 0.14 for (_a, _b, czc) in caps if czc[0] > czc[1]]
        if whole_z and swept and min(swept) - whole_z[-1] > _SLAT_GAP_CAP:
            gaps.append((whole_z[-1], min(swept)))
        for z0, z1 in gaps:
            k = max(1, int((z1 - z0 - 0.06) / _SLAT_PITCH))
            for i in range(k):
                z = z0 + 0.03 + (i + 0.5) * (z1 - z0 - 0.06) / k
                if profile == 1 and abs(z - zsh) < 0.05:
                    continue
                if any(abs(z - fz) < 0.035 for fz in lz):
                    continue
                xa, xb, th = span(z)
                x0, x1 = xa + 0.1, min(xb - 0.1, under_caps(z + 0.011))
                if x1 - x0 < _SLAT_KEEP * (xb - xa - 0.2):
                    continue
                for sg in (1, -1):
                    yi, yo = sg * (th - 0.004), sg * (th + 0.032)
                    # a louvre blade: its outer edge pitched down, so the slot between blades looks down into the heat
                    V = [(x0, yi, z - 0.011), (x1, yi, z - 0.011), (x1, yo, z - 0.026), (x0, yo, z - 0.026),
                         (x0, yi, z + 0.011), (x1, yi, z + 0.011), (x1, yo, z - 0.004), (x0, yo, z - 0.004)]
                    F = [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
                    if sg < 0:
                        F = [tuple(reversed(f)) for f in F]
                    sl.append((V, F))
        if sl:
            p.add('coreslat', 'body', 'siron2', _join(sl))
    rods = []
    for tier in (False, True):
        rr = [r for r in rows if r[4] == tier]
        if len(rr) < 2:
            continue
        whole = [r for r in rr if not r[5]]       # the rods stop in the last whole fin, never in one cut short under a cap
        if len(whole) < 2:
            continue
        a, b = whole[0], whole[-1]
        for sg in (1, -1):
            for end in (0, 1):
                pts = []
                for (z, xa, xb, reach, _, _t) in (a, b):
                    x = xa + 0.05 + 0.05 if end == 0 else xb - 0.05 - 0.05
                    y = sg * (reach - 0.07)
                    pts.append((x, y, z))
                (x0, y0, z0), (x1, y1, z1) = pts
                d = 0.009
                # the rod's ends sit inside the lowest and highest fins of its tier, so it needs no end caps
                rods.append(([(x0 - d, y0 - d, z0), (x0 + d, y0 - d, z0), (x0 + d, y0 + d, z0), (x0 - d, y0 + d, z0),
                              (x1 - d, y1 - d, z1), (x1 + d, y1 - d, z1), (x1 + d, y1 + d, z1), (x1 - d, y1 + d, z1)],
                             [(0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]))
    if rods:
        p.add('finrod', 'body', 'siron2', _join(rods))
    # gusset braces at the root, fore and aft on both faces (they carry the column's weight into the root socket); (issue
    # 2437) each stands on a forged foot pad on the root block, bolted down either side of the gusset
    gz, pads, gb = [], [], []
    for sg in (1, -1):
        for x in (-L / 2 + 0.12, L / 2 - 0.12 - (L * 0.1 if profile == 3 else 0.0)):
            gz.append(([(x - 0.03, sg * t * 0.5, zr - 0.015), (x + 0.03, sg * t * 0.5, zr - 0.015), (x + 0.03, sg * (t * 1.75), zr - 0.015), (x - 0.03, sg * (t * 1.75), zr - 0.015),
                        (x - 0.03, sg * t * 0.5, zr + 0.42), (x + 0.03, sg * t * 0.5, zr + 0.42)],
                       [(0, 1, 2, 3), (0, 4, 5, 1), (1, 5, 2), (3, 2, 5, 4), (0, 3, 4)]))
            ya, yb = sorted((sg * t * 1.36, sg * t * 1.72))
            pads.append(_wbox(x - 0.055, x + 0.055, ya, yb, zr - 0.01, zr + 0.025))
            for dx in (-0.043, 0.043):
                gb.append(_stud((x + dx, sg * t * 1.56, zr + 0.025), (0, 0, 1), 0.014))
    p.add('brace', 'body', 'siron2', _join(gz))
    p.add('bracepad', 'mount', 'siron2', _join(pads))
    p.add('bracebolt', 'mount', 'sworn', _join(gb))
    return p


# ---------------------------------------------------------------------------------------------------- small parts
def _wbox(x0, x1, y0, y1, z0, z1):
    """a plain six-sided box (12 triangles): the windows family's small forged bits (dogs, lips, bars), cheaper than block()"""
    V = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return V, F


def _wslab(xz, y0, y1):
    """a convex outline in the x-z plane [(x, z), ...] (counter-clockwise seen from -y) pushed across y from y0 to y1"""
    n = len(xz)
    V = [(x, y0, z) for (x, z) in xz] + [(x, y1, z) for (x, z) in xz]
    F = [tuple(range(n)), tuple(range(n, 2 * n))[::-1]]
    F += [(i, n + i, n + (i + 1) % n, (i + 1) % n) for i in range(n)]
    return V, F


def hatch(w, h, round_=True, wheel=False):
    """a forged round hatch (local +Z out): a raised rim with studs, a door set proud with a seam, a hinge pair. Detail pass
    (issue 2437, R486, windows family): the door is forged in two steps (an outer ring, a raised centre boss) with a crossed
    pair of dog bars and a hub, and four clamp dogs bite over the rim between the studs, so it reads as a pressure door at the
    hull's detail level, not a plain disc"""
    p = Part('hatch')
    r = w / 2
    p.add('rim', 'mount', 'siron2', _zrev([(-0.03, r * 1.22), (0.06, r * 1.22), (0.06, r * 1.02), (-0.03, r * 1.02)], 16, closed=True))
    p.add('rimstud', 'mount', 'sworn', _ring_studs(0.06, r * 1.12, 8, 0.022, out=False))
    p.add('seam', 'body', 'dark', _zrev([(0.0, r * 1.02), (0.0, r * 0.97)], 16))
    # the door: an outer forged ring, a step, a raised centre boss (two steps where the old door had one)
    p.add('door', 'body', 'siron', _zrev([(0.01, r * 0.96), (0.05, r * 0.96), (0.068, r * 0.84), (0.068, r * 0.6), (0.09, r * 0.5),
                                          (0.09, 0.001)], 16))
    bt = min(0.012, r * 0.09)
    p.add('doorbar', 'body', 'sworn', _wbox(-r * 0.74, r * 0.74, -r * 0.09, r * 0.09, 0.062, 0.09 + bt))
    p.add('doorbar2', 'body', 'sworn', _wbox(-r * 0.09, r * 0.09, -r * 0.74, r * 0.74, 0.062, 0.09 + bt))
    p.add('doorhub', 'body', 'sworn', _stud((0, 0, 0.09 + bt), (0, 0, 1), r * 0.2))
    # four clamp dogs at 45 degrees, between the rim studs, lying over the seam from the rim onto the door's outer ring
    dogs = []
    for k in range(4):
        a = math.pi / 4 + k * math.pi / 2
        V, F = _wbox(r * 0.86, r * 1.14, -r * 0.07, r * 0.07, 0.05, 0.08)
        ca, sa = math.cos(a), math.sin(a)
        dogs.append(([(x * ca - y * sa, x * sa + y * ca, z) for (x, y, z) in V], F))
    p.add('seamdog', 'body', 'sworn', _join(dogs))
    for s in (1, -1):
        p.add('hinge%d' % (s > 0), 'body', 'sworn', rod((-r * 0.95, s * r * 0.45, 0.06), (-r * 0.95, s * r * 0.15, 0.06), 0.04, 6))
    return p


def hatchbox(w, l, h, fins=0):
    """an armoured deck housing (a lift head or a heat exchanger cover): a chamfered frame block, an inset lid with a stacked
    plate, side ribs; origin on the deck, +X forward. Detail pass (issue 2437, R486, windows family): the lid is two armoured
    leaves meeting on a dark centre seam (a lift head opens), each leaf with a lifting lug; a rivet line runs round the lid's
    edge and down each rib, so it carries the hull's plate-and-rivet detail"""
    p = Part('hatchbox')
    p.add('frame', 'mount', 'siron2', block(-l / 2, l / 2, w / 2, h / 2, h * 0.3, zo=h / 2 - 0.05, taper=0.9, ztaper=0.9))
    p.add('lid', 'body', 'siron', block(-l * 0.38, l * 0.32, w * 0.36, 0.035, 0.03, zo=h * 0.93))
    p.add('lid2', 'body', 'siron2', block(-l * 0.26, l * 0.18, w * 0.24, 0.03, 0.02, zo=h * 0.99))
    p.add('lidseam', 'body', 'dark', block(-l * 0.4, l * 0.34, w * 0.38, 0.015, 0.02, zo=h * 0.9))
    zt = h * 0.99 + 0.03   # the top of the stacked plate
    xc = -l * 0.04         # the lid's middle along x
    p.add('leafseam', 'body', 'dark', _wbox(xc - 0.008, xc + 0.008, -w * 0.25, w * 0.25, zt - 0.004, zt + 0.003))
    for s in (1, -1):
        xl = xc + s * l * 0.11
        p.add('liftlug%d' % (s > 0), 'body', 'sworn', _wbox(xl - 0.022, xl + 0.022, -w * 0.08, w * 0.08, zt - 0.005, zt + 0.022))
    # the rivet line round the lid's edge (on the siron lid plate, outside the stacked plate)
    zl = h * 0.93 + 0.035
    st = []
    nx = max(3, int(round(l * 0.7 / 0.07)))
    for i in range(nx):
        x = -l * 0.34 + (l * 0.62) * i / (nx - 1)
        for s in (1, -1):
            st.append(_stud((x, s * w * 0.31, zl), (0, 0, 1), 0.014))
    p.add('lidrivet', 'body', 'sworn', _join(st))
    for i in range(3):
        x = -l * 0.32 + l * 0.32 * i
        for s in (1, -1):
            p.add('rib%d%d' % (i, s > 0), 'body', 'sworn', block(x - 0.035, x + 0.035, 0.03, h * 0.32, 0.0, yo=s * (w / 2 + 0.0), zo=h * 0.48))
            p.add('ribrivet%d%d' % (i, s > 0), 'body', 'sworn', _join([_stud((x, s * (w / 2 + 0.03), h * (0.34 + 0.26 * k)), (0, s, 0), 0.011)
                                                                       for k in range(2)]))
    return p



def vent(w, h, slats=5, depth=0.1, fr=0.05):
    """a heat louvre (local +Z out): a forged frame and slanted slats over a recess lit dull ember from inside"""
    p = Part('vent')
    ins = min(0.005, fr * 0.35)
    p.add('back', 'mount', 'ember', block(-0.03, min(0.01, depth * 0.1), w / 2 - ins, h / 2 - ins, 0))   # behind the slats on a small louvre too (issue 769)
    for (yo, zo, hw, hh) in ((0, h / 2 - fr / 2, w / 2, fr / 2), (0, -h / 2 + fr / 2, w / 2, fr / 2), (w / 2 - fr / 2, 0, fr / 2, h / 2), (-w / 2 + fr / 2, 0, fr / 2, h / 2)):
        p.add('frame', 'mount', 'siron2', block(-0.02, depth, hw, hh, 0, yo=yo, zo=zo))
    yw = w / 2 - fr + min(0.008, fr * 0.4)
    pitch = (h - 2 * fr) / slats
    for i in range(slats):
        z = -h / 2 + fr + pitch * (i + 0.5)
        # issue 3953 (Ryan, Dec 14: the louvre beds read as "candy-bar" stripes of flat beige light, the slats thin lines over
        # it): each slat is a dark forged blade (siron2) about 0.36 of its pitch thick, pitched 0.26 of a pitch across the recess, so face on
        # the iron covers about 0.6 of the bed and the graded ember (dark at the frame, hottest deep in the middle) shows only
        # between the blades. The thickness follows the pitch only (Astra, R2: a floor from the frame width made the blades of a
        # small louvre, S10's cheeks and reactor louvres, S9O's shoulders, SF3, thicker than their pitch, so they ran into each
        # other and sealed the vent shut): face on every louvre is 0.38 of its pitch open between blades. The blades are pitched
        # so the open line of sight runs in from the mounted part's up side, where the battle camera is: pitched the other way a
        # side louvre (SF3, S10's cheeks) hid its whole bed from above and showed it only from below. A deck louvre stacks fore
        # and aft, so the beam-on battle camera sees it the same either way. The bottom blade still stops short of the frame
        dz = -pitch * 0.26
        st_ = min(0.016, pitch * 0.18)   # the slat's half thickness
        p.add('slat%d' % i, 'body', 'siron2', prism([(depth * 0.2, [(yw, z - st_), (-yw, z - st_), (-yw, z + st_), (yw, z + st_)]),
                                                    (depth * 0.8, [(yw, z + dz - st_), (-yw, z + dz - st_), (-yw, z + dz + st_),
                                                                   (yw, z + dz + st_)])]))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p


def lamp(r=0.08, hood=True):
    """a frost-white running point (local +Z out; paint direction sunward.md 5: small frost points on the blade's edge): a
    low forged housing with a hood and a small round lens. Detail pass (issue 2437, R486, windows family): the housing is a
    chamfered forged pad; the lens sits in a worked-iron bezel ring and stands as a crisp domed
    point (a little taller, so it catches the battle camera's 34 degrees and its brightness carries it, not its size); the
    hood is a low forged cowl on the up-hull side (local +X) with a short lip, below the lens's crown, so the point stays in
    sight from the battle camera on every facet. Same
    footprint as before (the pad 3.2 r by 2.4 r)"""
    p = Part('lamp')
    p.add('housing', 'mount', 'siron2', block(-r * 1.6, r * 1.6, r * 1.2, r * 0.35, r * 0.15, zo=r * 0.2))
    p.add('bezel', 'body', 'sworn', _zrev([(r * 0.66, r * 0.8), (r * 0.66, r * 0.6)], 10))
    p.add('lens', 'body', 'frost', _zrev([(r * 0.5, r * 0.56), (r * 0.78, r * 0.55), (r * 0.92, r * 0.37), (r * 1.0, 0.001)], 10))
    if hood:
        # the cowl: a half ring round the +X side of the lens, rising from the pad, with a short flat peak over its top
        n = 4
        arc = [-math.pi / 2 + math.pi * i / (n - 1) for i in range(n)]
        ri, ro, z0, z1 = r * 0.82, r * 0.98, r * 0.5, r * 0.92
        V = []
        for a_ in arc:
            c_, s_ = math.cos(a_), math.sin(a_)
            V += [(ro * c_, ro * s_, z0), (ro * c_, ro * s_, z1), (ri * c_, ri * s_, z1), (ri * c_, ri * s_, z0)]
        F = []
        for i in range(n - 1):
            o, q = 4 * i, 4 * (i + 1)
            F += [(o + k, q + k, q + (k + 1) % 4, o + (k + 1) % 4) for k in range(4)]
        F += [(0, 1, 2, 3), (4 * (n - 1) + 3, 4 * (n - 1) + 2, 4 * (n - 1) + 1, 4 * (n - 1))]
        p.add('hood', 'mount', 'sworn', (V, F))   # mount: the cowl is the housing's own, rising from the pad (it may meet a hull lip, S11)
        p.add('hoodpeak', 'body', 'sworn', _wbox(r * 0.72, r * 1.0, -r * 0.9, r * 0.9, r * 0.92, r * 1.0))
    return p


def slit(w, h, depth=0.08, fr=0.045, panes=None):
    """an armoured ember vision slit (local +Z out; factions.md: ember windows; RULEBOOK 4.1: never a round porthole, never a
    porthole row). Ship exteriors Wave 1 step 2 (issue 2410), scale cue 1 (lit window clusters, Ryan's pick B, plan section 8
    item 1): a wide opening is a small cluster of lit panes, not one bar of light, so the eye reads crew-sized windows on a
    huge hull; on a cluster of three or more one pane is dark (a cabin with its lamp out). A narrow opening (w under 1.8 h)
    stays one pane. Detail pass (issue 2437, R486, windows family): a deep armoured vision slit in a forged frame. The frame
    is stepped (a chamfered outer frame and a raised inner lip round the opening), bolted at the corners with a rivet line
    under the opening; the dark reveal steps in to the lit panes, set back behind worked-iron mullion bars and one armour bar
    across the opening; over it an armoured shutter leaf stands half raised on two hinge knuckles (the old flat brow, now a
    forged visor sloping out and down between them), a sill ledge under it. Same footprint and depth as before (the frame's outer edge,
    the visor's reach), so the sheets that place it (bridge slits, gallery slits) need no change."""
    p = Part('slit')
    n = panes if panes is not None else (1 if w < 1.8 * h else max(2, min(4, int(round(w / (h * 0.9))))))
    ch = fr * 0.3
    # the stepped frame: the chamfered outer frame stands to 0.82 of the depth, an inner lip (0.4 of the frame width) to the full
    # (the side posts run the full height with square corners; the head and foot span between them, chamfered on their long
    # edges, so no two frame pieces overlap at a corner)
    for (yo, zo, hw, hh, c_) in ((0, h / 2 + fr / 2, w / 2, fr / 2, ch * 0.5), (0, -h / 2 - fr / 2, w / 2, fr / 2, ch * 0.5),
                                 (w / 2 + fr / 2, 0, fr / 2, h / 2 + fr, 0.0), (-w / 2 - fr / 2, 0, fr / 2, h / 2 + fr, 0.0)):
        p.add('frame', 'mount', 'siron2', block(-0.02, depth * 0.82, hw, hh, c_, yo=yo, zo=zo))
    li = fr * 0.4
    for (y0, y1, z0, z1) in ((-w / 2 - li, w / 2 + li, h / 2, h / 2 + li), (-w / 2 - li, w / 2 + li, -h / 2 - li, -h / 2),
                             (w / 2, w / 2 + li, -h / 2, h / 2), (-w / 2 - li, -w / 2, -h / 2, h / 2)):
        p.add('framelip', 'body', 'siron2', _wbox(depth * 0.5, depth, y0, y1, z0, z1))
    # the reveal: thin dark jambs and a head lining the opening from the glass to the frame's face (the recess depth). No bottom
    # jamb: from the battle camera's 34 degrees the visor shades the top of the opening, so the bottom of the glass is what reads
    rv = min(fr * 0.22, h * 0.12)
    ov = min(0.004, li * 0.4)
    for (y0, y1, z0, z1) in ((-w / 2 - ov, w / 2 + ov, h / 2 - rv, h / 2 + ov),
                             (w / 2 - rv, w / 2 + ov, -h / 2 - ov, h / 2 + ov),
                             (-w / 2 - ov, -w / 2 + rv, -h / 2 - ov, h / 2 + ov)):
        p.add('reveal', 'body', 'dark', _wbox(depth * 0.45, depth * 0.92, y0, y1, z0, z1))
    gw = (w - 2 * rv) / n; mw = min(fr * 0.42, gw * 0.18) if n > 1 else 0.0
    dark = n - 1 if n >= 3 else -1
    gov = min(0.005, fr * 0.35)
    for i in range(n):
        yc = -w / 2 + rv + gw * (i + 0.5)
        mat = 'dark' if i == dark else 'glow'
        # the glass sits back to half the depth, so a band of it still shows under the visor at the battle camera
        ghw = max(gw / 2 - mw / 2, gw * 0.3) + min(0.002, rv * 0.4, mw * 0.25 if mw > 0 else rv * 0.4)
        p.add('glass%d' % i, 'body', mat, block(depth * 0.2, depth * 0.49, ghw, h / 2 + gov, 0, yo=yc))
        if i < n - 1:
            ym = -w / 2 + rv + gw * (i + 1)
            p.add('mullion%d' % i, 'body', 'sworn', block(depth * 0.2, depth * 0.95, mw / 2, h / 2 + gov, mw * 0.25, yo=ym))
    # one armour bar across the opening, in front of the glass, a little above the middle (the band under it keeps its light)
    bh = max(h * 0.07, 0.0015)
    bov = min(0.005, li * 0.5)
    p.add('bar', 'body', 'sworn', _wbox(depth * 0.6, depth * 0.86, -w / 2 - bov, w / 2 + bov, h * 0.16 - bh, h * 0.16 + bh))
    p.add('sill', 'body', 'sworn', block(depth * 0.7, depth * 1.15, w / 2 + fr * 0.6, min(0.010, fr * 0.22), 0, zo=-h / 2 - fr * 1.05))
    # the shutter leaf (was the flat brow): hinged on the top frame, raised and sloping out and down; its lower edge stays above
    # the opening's top, so it shades the pane from above without hiding it from the side
    zh = h / 2 + fr
    p.add('brow', 'body', 'sworn', _wslab([(depth * 0.78, zh + fr * 0.05), (depth * 0.78, zh - fr * 0.3), (depth * 1.12, zh - fr * 0.6),
                                           (depth * 1.12, zh - fr * 0.42)], -w / 2 - fr * 0.6, w / 2 + fr * 0.6))
    kr = min(fr * 0.2, depth * 0.12)
    for s in (1, -1):
        p.add('hinge%d' % (s > 0), 'body', 'sworn', rod((depth * 0.84, s * (w / 2 + fr * 0.98), zh - fr * 0.12),
                                                        (depth * 0.84, s * (w / 2 + fr * 0.6), zh - fr * 0.12), kr, 6))
    br = min(fr * 0.22, 0.016)
    st = [_stud((depth * 0.82, sy * (w / 2 + fr * 0.72), sz * (h / 2 + fr * 0.72)), (1, 0, 0), br) for sy in (1, -1) for sz in (1, -1)]
    nr = max(1, int(round(w / (fr * 1.6))))
    st += [_stud((depth * 0.82, -w / 2 + w * (i + 0.5) / nr, -h / 2 - fr * 0.7), (1, 0, 0), br * 0.8) for i in range(nr)]
    p.add('bolts', 'body', 'sworn', _join(st))
    # built with the block axis out of the hull: pre-turn x = out, y = across, z = up the hull; the turn takes z to local +X,
    # the up the hull axis the kit's _surface_part gives (issue 2429: it took z to -X, so the brow hung under the window and the
    # sill sat over it on every Sunward ship). y flips with it so the turn stays a rotation, never a mirror.
    for c in p.comps:
        c['verts'] = [Vector((v.z, -v.y, v.x)) for v in c['verts']]
    return p


def hearth_cluster(layout):
    """Crew-scale slits. Local X runs up the facet, Y along it, Z out of the iron."""
    p = Part('slit')
    for i, (y, x, width) in enumerate(layout):
        a, b = y - width / 2, y + width / 2
        lo, hi = x - .015, x + .015
        # The glow zone uses the same dark-edge to molten-core gradient as a command slit.
        p.add(f'reveal{i}', 'mount', 'dark', _wbox(lo - .006, hi + .006, a - .006, b + .006, -.012, .006))
        p.add(f'glass{i}', 'body', 'glow', _wbox(lo, hi, a, b, .005, .012))
        p.add(f'brow{i}', 'body', 'siron2', _wslab(
            [(hi, .004), (hi + .006, .004), (hi + .006, .015), (hi, .020)], a - .006, b + .006))
        p.add(f'sill{i}', 'body', 'sworn', _wbox(lo - .006, lo, a - .006, b + .006, .004, .015))
        for j, (u, v) in enumerate(((a - .006, a), (b, b + .006))):
            p.add(f'frame{i}{j}', 'body', 'siron2', _wbox(lo, hi, u, v, .004, .017))
    return p


def thruster(r=0.3, nozzles=2):
    """an attitude thruster (local +Z out): a forged block with round nozzle throats that have depth (R244: a round opening is
    never a flat disc): a rolled lip, a dark bore"""
    p = Part('thruster')
    p.add('block', 'mount', 'siron2', block(-r, r, r * 0.7, r * 0.36, r * 0.14, zo=r * 0.2))
    mouths = []
    for i in range(nozzles):
        y = (i - (nozzles - 1) / 2) * r * 0.75
        # a forged foot flange on the block, the barrel, a flared mouth with a rolled lip, then the bore narrowing to a throat
        # (the lit inner wall shows the depth) with a small ember glint at the bottom (banked, like the guns' bores; never a flame)
        p.add('nozzle%d' % i, 'body', 'sworn', moved(_zrev([(0.0, r * 0.4), (r * 0.12, r * 0.4), (r * 0.15, r * 0.29), (r * 0.38, r * 0.29),
                                                            (r * 0.5, r * 0.36), (r * 0.54, r * 0.33), (r * 0.52, r * 0.25), (r * 0.18, r * 0.13)],
                                                           12, closed=True), Matrix.Translation((0, y, r * 0.5))))
        p.add('nozzlebore%d' % i, 'body', 'embar', moved(_zrev([(r * 0.19, r * 0.14), (r * 0.19, 0.001)], 12), Matrix.Translation((0, y, r * 0.5))))
        # After the (v.y, v.x, v.z) swap below, nozzle i's inner exit lip (r * 0.52 above the r * 0.5 translation) sits at (y, 0, r * 1.02).
        mouths.append(P((y, 0.0, r * 1.02)))
    for c in p.comps:
        c['verts'] = [Vector((v.y, v.x, v.z)) for v in c['verts']]
    p.fit = dict(out=D((0, 0, 1)), mouths=mouths, bore_radius=r * 0.25)
    return p


# ---------------------------------------------------------------------------------------------------- squadron craft (issue 769)
# The Sunward fighter (SF3, data.js fighter: guns T) and bomber (SB4, data.js bomber: bombs T), R253 and R255. A craft is about
# a twelfth of the flagship's length on the board, so these parts take every size from their own arguments (no fixed world
# sizes, which suit a 27 unit hull and would swamp a 1.6 unit craft), and they stay bold and simple: fine greeble at this size
# reads as a shrunken capital ship (design_notes_757.md, production notes). Ryan's words that bind (R254, round 1 craft "look
# like they're aerial fighters, not space fighters"): no canopy, no swept aero wings, no tail fins, no bombs hung under the hull;
# drives are nozzle clusters inside armoured blocks; ordnance is internal.
WEAPONS.update({
    'guns': dict(
        name='Interceptor guns', rules='data.js guns: 3 shots, 4 damage, range 1 (k sq), 82 aim, x2.2 against squadrons, x0.5 against capitals',
        lore='The wing\'s only weapon (lore 2.5: unaugmented crews, no AI: a pilot aims it). Battle look: guns (craft on a strafing run).',
        design=('Three short barrels in one tight emitter cluster on a shallow traverse ring, sunk in an armoured well on the '
                'blade\'s back near the bow: a low faceted housing, a block mantlet, the three muzzles flared with dark bores. It '
                'turns (data.js arc T, the fit check sweeps it all round) and sits low, so nothing on the fighter reads as a turret '
                'on a jet.')),
    'bombs': dict(
        name='Bomb payload', rules='data.js bombs: 2 shots, 9 damage, range 1 (k sq), 78 aim, pierce 0.6, crit 10, x0.2 against squadrons',
        lore='The wing\'s only weapon: the bomber is built round its magazine. Battle look: bombs.',
        design=('Two big tube mouths in a deep armoured cassette that is the bomber\'s bow face: heavy twelve-sided rims with '
                'forged lugs, dark bores with the next bomb\'s nose seated deep inside, the bombardier\'s sight slit between them. '
                'Fixed forward: the bomber turns to bring them to bear. Ordnance is internal, never hung under the hull.')),
})


def _vslab(x0, x1, hy, z0, z1, k_top=1.0, yo=0.0):
    """an upright slab from z0 to z1, x0 to x1 at the foot, its fore and aft edges drawn in toward the middle by k_top at the top"""
    xm = (x0 + x1) / 2; a0, a1 = xm + (x0 - xm) * k_top, xm + (x1 - xm) * k_top
    V = [(x0, yo - hy, z0), (x1, yo - hy, z0), (x1, yo + hy, z0), (x0, yo + hy, z0),
         (a0, yo - hy, z1), (a1, yo - hy, z1), (a1, yo + hy, z1), (a0, yo + hy, z1)]
    return V, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]


def _interceptor(p, barrels, cal, blen, s, pitch, variant):
    """the interceptor guns (data.js guns): s is the traverse ring's radius, cal a barrel's radius, blen the cluster's reach from
    the trunnion. Local +Z out of the deck, +X the rest aim."""
    ph = math.pi / 16
    p.add('ring', 'mount', 'siron2', _zrev([(-0.6 * s, s), (0.1 * s, s), (0.1 * s, s * 0.9), (0.14 * s, s * 0.86), (0.14 * s, 0.001)], 16, cap0=True, phase=ph))
    # the armoured well's rim round the ring (the "armoured recess" of the concept), riveted
    p.add('well', 'mount', 'sworn', _zrev([(-0.05 * s, s * 1.0), (-0.05 * s, s * 1.2), (0.12 * s, s * 1.2), (0.18 * s, s * 1.1), (0.18 * s, s * 1.0)], 16, closed=True, phase=ph))
    p.add('wellstud', 'mount', 'sworn', _ring_studs(0.18 * s, s * 1.1, 10, 0.035 * s, out=False))
    R = 0.8 * s
    p.add('housing', 'body', 'siron', _zrev([(0.14 * s, R), (0.3 * s, R), (0.42 * s, R * 0.74), (0.46 * s, 0.001)], 8, phase=math.pi / 8))
    p.add('housingband', 'body', 'siron2', _zrev([(0.17 * s, R * 0.99), (0.17 * s, R * 1.05), (0.24 * s, R * 1.05), (0.24 * s, R * 0.99)], 8, closed=True, phase=math.pi / 8))
    p.add('sight', 'body', 'dark', block(-R * 0.55, -R * 0.15, R * 0.22, 0.025 * s, 0, zo=0.44 * s))
    trunnion = Vector((0.35 * s, 0, 0.4 * s))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    d = cal * 2.0
    offs = [(0.0, d * 1.0), (-d * 0.87, -d * 0.5), (d * 0.87, -d * 0.5)][:max(1, barrels)]
    cw = d * 0.87 + cal * 1.7
    p.add('mantlet', 'body', 'siron2', moved(block(-0.25 * s, 0.1 * s, cw * 1.1, d * 0.75 + cal * 1.7, cal * 0.8, zo=d * 0.25), E))
    # the emitter cluster: one forged jacket round all three barrels, chamfered, two cooling bands
    xj = blen * 0.55
    p.add('cluster_jacket', 'body', 'siron2', moved(block(0.05 * s, xj, cw, d * 0.75 + cal * 1.6, cal * 1.2, zo=d * 0.25), E))
    for i, f in enumerate((0.35, 0.75)):
        x = 0.05 * s + (xj - 0.05 * s) * f
        p.add('cluster_band%d' % i, 'body', 'sworn', moved(block(x - cal * 0.5, x + cal * 0.5, cw * 1.08, d * 0.75 + cal * 1.75, cal * 1.2, zo=d * 0.25), E))
    muzzles = []
    for i, (oy, oz) in enumerate(offs):
        T = E @ Matrix.Translation((0, oy, oz))
        xe = blen
        p.add('b%d_barrel' % i, 'body', 'siron', moved(revolve([(xj - cal, cal), (xe - cal * 1.1, cal * 0.92)], 12, phase=math.pi / 12), T))
        p.add('b%d_muzzle' % i, 'body', 'sworn', moved(revolve([(xe - cal * 1.1, cal * 0.92), (xe - cal * 0.5, cal * 1.3), (xe, cal * 1.35), (xe, cal * 0.62),
                                                                (xe - cal * 1.6, cal * 0.62)], 12, phase=math.pi / 12), T))
        p.add('b%d_bore' % i, 'body', 'dark', moved(revolve([(xe - cal * 1.6, 0.0001), (xe - cal * 1.6, cal * 0.63)], 12), T))
        muzzles.append(P(T @ Vector((xe, 0, 0))))
    return trunnion, muzzles, trunnion.x + blen, s * 1.2, E


GUN_BUILDERS['guns'] = _interceptor


def rocket_rack(rows, cols, cell, depth, variant=0):
    """the Sunward bomb cassette (data.js bombs). The sheet kit's K.launcher asks every faction kit for rocket_rack(rows, cols,
    cell, depth); the Sunward answer is no rack of rockets but a deep armoured cassette of bomb tubes that forms the bomber's bow
    face. Local +X the firing direction, +Z up, origin at the centre of the cassette's front face; cell is the tube pitch, depth
    how far the bores run back. Every piece is mount: the cassette stands on the hull's bow and the bores run back into it."""
    p = Part('launcher')
    p.type = 'bomb_tube'
    r = cell * 0.3
    hw, hh = cols * cell / 2, rows * cell / 2
    tf = r * 0.25
    ch = cell * 0.12
    n = 16
    ctr = [((i - (cols - 1) / 2) * cell, (j - (rows - 1) / 2) * cell) for j in range(rows) for i in range(cols)]
    # the front plate: each cell a square with a round hole, quads from the hole to the square (front at x 0, back at -tf)
    FV, FF = [], []
    for (cy, cz) in ctr:
        for x, flip in ((0.0, False), (-tf, True)):
            o = len(FV)
            for k in range(n):
                a = 2 * math.pi * k / n
                c, s_ = math.cos(a), math.sin(a)
                m = max(abs(c), abs(s_))
                FV.append((x, cy + r * 1.02 * c, cz + r * 1.02 * s_))
                oy, oz = cy + cell / 2 * c / m, cz + cell / 2 * s_ / m
                ex = abs(oy) + abs(oz) - (hw + hh - ch)   # past the housing's chamfered corner: pulled in along the ray
                if ex > 0:
                    k_ = ex / max(1e-9, abs(oy - cy) * (1 if oy * (oy - cy) > 0 else -1) + abs(oz - cz) * (1 if oz * (oz - cz) > 0 else -1))
                    oy, oz = oy - (oy - cy) * min(1.0, k_), oz - (oz - cz) * min(1.0, k_)
                FV.append((x, oy, oz))
            for k in range(n):
                a, b = o + 2 * k, o + 2 * ((k + 1) % n)
                q = (a, b, b + 1, a + 1)
                FF.append(q[::-1] if flip else q)
    p.add('face', 'mount', 'siron2', (FV, FF))
    # the housing round the bores: the cassette's top, bottom and side walls, chamfered, and its back block in the hull
    w = cell * 0.12
    p.add('housing', 'mount', 'siron', block(-depth * 1.15, -tf * 0.3, hw, hh, ch))
    for k_, (cy, cz) in enumerate(ctr):
        p.add('bore%d' % k_, 'mount', 'siron2', moved(revolve([(0.0, r * 1.02), (-depth, r * 1.02)], n), Matrix.Translation((0, cy, cz))))
        p.add('back%d' % k_, 'mount', 'dark', moved(revolve([(-depth * 0.99, r * 1.03), (-depth * 0.99, 0.0001)], n), Matrix.Translation((0, cy, cz))))
        # the next bomb seated deep in the bore: a dark iron nose with a worked band (ordnance internal, never underslung)
        p.add('warhead%d' % k_, 'mount', 'siron', moved(revolve([(-depth * 0.97, r * 0.82), (-depth * 0.72, r * 0.8), (-depth * 0.55, r * 0.45), (-depth * 0.5, 0.0001)], n),
                                                        Matrix.Translation((0, cy, cz))))
        p.add('warheadband%d' % k_, 'mount', 'sworn', moved(ring_band(-depth * 0.78, r * 0.8, r * 0.1, r * 0.05, n), Matrix.Translation((0, cy, cz))))
        # the heavy shaped rim: a twelve-sided collar of worked iron standing proud of the face, stepped, with forged lugs round it
        # (worked iron, as the concept's worn grey rims: a light ring round a dark mouth is what reads at the battle camera)
        p.add('rim%d' % k_, 'mount', 'sworn', moved(revolve([(-tf * 0.5, r * 1.02), (-tf * 0.5, r * 1.4), (r * 0.3, r * 1.4), (r * 0.42, r * 1.27), (r * 0.42, r * 1.02)],
                                                            12, closed=True, phase=math.pi / 12), Matrix.Translation((0, cy, cz))))
        lugs = []
        for a in (60, 120, 240, 300):
            ar = math.radians(a)
            u = Vector((0, math.cos(ar), math.sin(ar))); v = Vector((0, -math.sin(ar), math.cos(ar)))
            c0 = Vector((0, cy, cz)) + u * r * 1.47
            V_ = []
            for x in (-tf * 0.5, r * 0.34):
                for du, dv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                    V_.append(tuple(c0 + Vector((x, 0, 0)) + u * du * r * 0.13 + v * dv * r * 0.18))
            lugs.append((V_, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]))
        p.add('lug%d' % k_, 'mount', 'siron2', _join(lugs))
        st = []
        for i in range(12):
            a = 2 * math.pi * (i + 0.5) / 12
            st.append(_stud((r * 0.42, cy + r * 1.15 * math.cos(a), cz + r * 1.15 * math.sin(a)), (1, 0, 0), r * 0.045))
        p.add('studs%d' % k_, 'mount', 'sworn', _join(st))
    if cols == 2 and rows == 1:
        # the bombardier's sight slit between the two mouths (the concept's recessed sensor slit at the centre): a forged frame
        # round a recessed ember pane; it aims the tubes, so it belongs to the cassette
        sw, sh = cell * 0.05, cell * 0.17
        p.add('sightframe', 'mount', 'siron2', block(-tf * 0.5, r * 0.12, sw + r * 0.06, sh + r * 0.06, r * 0.03))
        p.add('sight', 'mount', 'glow', block(r * 0.06, r * 0.125, sw, sh, 0))
    p.fit = dict(exits=[dict(pos=P((r * 0.42, cy, cz)), axis=D((1, 0, 0)), radius=r) for (cy, cz) in ctr])
    return p


def craft_drive(r_exit, body_len, bell_len=None, cowl_r=None, throat=0.55, recess=0.35):
    """a craft's drive (the owner's rule for craft: thrusters are nozzle clusters inside armoured blocks): a deep bell sunk in an
    eight-sided armoured cowl, the cowl's aft face standing proud of the bell's lip by recess (a share of r_exit), so the bell
    sits in a recess; ember lining, a hot throat and a glowing plug cone deep inside (dim, banked coals, R55). Origin at the
    centre of the bell's exit plane, exhaust along -X; the cowl runs forward body_len into the stern armour."""
    p = Part('engine')
    r = r_exit
    bl = bell_len or r * 1.05
    t = r * 0.12
    rt = r * throat
    k = 6
    outer = [(bl - bl * i / k, rt + (r - rt) * (i / k) ** 1.5) for i in range(k + 1)]
    lip = [(-t * 0.5, r + t * 1.1), (-t * 0.5, r - t * 0.5)]
    inner = [(x, max(rt * 0.8, rr - t * 1.3)) for (x, rr) in reversed(outer)]
    seg = 20
    p.add('bell', 'body', 'siron', revolve(outer + lip + inner[1:], seg, closed=True, phase=math.pi / seg))
    # the same bell inside as the capital drives scaled to this bell (R308), kept bold for the craft's size: a dark lip band,
    # the ember lining with one cooling rib, the dark throat collar, the plug glowing hottest with one ember heat ring, no vanes
    ro = lambda x: rt + (r - rt) * (1 - min(max(x, 0.0), bl) / bl) ** 1.5
    _bell_inside(p, r, bl, rt, t, seg, math.pi / seg, ro, ribs=1, vanes=0, bands=1, dark_lip=0.25, steps=(1, 4), simple=True)
    xr = bl * 0.45; rr_ = ro(xr)
    p.add('bellring0', 'body', 'sworn', revolve([(xr + t * 0.6, rr_ - t * 0.1), (xr + t * 0.6, rr_ + t * 0.7), (xr - t * 0.6, rr_ + t * 0.7), (xr - t * 0.6, rr_ - t * 0.1)],
                                               seg, closed=True, phase=math.pi / seg))
    cr = cowl_r or r * 1.5
    rb = r + t * 1.6
    xa = -r * recess
    ph = math.pi / 8
    p.add('housing', 'mount', 'siron2', revolve([(xa, rb), (xa, cr), (body_len, cr), (body_len, rb)], 8, closed=True, phase=ph))
    p.add('housingback', 'mount', 'dark', revolve([(bl * 1.04, rb), (bl * 1.04, 0.0001)], 8, phase=ph))
    p.add('band', 'mount', 'sworn', revolve([(xa + r * 0.08, cr * 0.98), (xa + r * 0.08, cr * 1.07), (xa + r * 0.3, cr * 1.07), (xa + r * 0.3, cr * 0.98)], 8, closed=True, phase=ph))
    p.add('collar', 'mount', 'siron', revolve([(body_len * 0.5, cr * 0.98), (body_len * 0.5, cr * 1.1), (body_len * 0.7, cr * 1.1), (body_len * 0.7, cr * 0.98)], 8, closed=True, phase=ph))
    st = []
    for i in range(8):
        a = 2 * math.pi * (i + 0.5) / 8 + ph
        st.append(_stud((xa, (rb + cr) / 2 * math.cos(a), (rb + cr) / 2 * math.sin(a)), (-1, 0, 0), r * 0.06))
    p.add('facestud', 'mount', 'sworn', _join(st))
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r + t * 1.1, front=P((body_len, 0, 0)), body_r=cr,
                 shape='circle', width=2.0 * r, height=2.0 * r, aspect=1.0, recess=bl * 0.48, inner_r=rt)
    return p


def craft_spire(h, L, t, spread, fins=4):
    """the fighter's one radiator spire (SF3: "a single short radiator spire stands on the spine, ember glow at its root": the
    flagship's spire row reduced to one). Origin at the root's foot, +X forward, +Z up. Upright and square-topped with its ember
    fins reaching out to each side, so it reads as a radiator, never a tail fin (no sweep, no rake, no rudder edge)."""
    p = Part('radiator')
    p.type = 'radiator'
    p.add('root', 'mount', 'siron2', block(-L * 0.62, L * 0.62, t * 1.6, h * 0.1, h * 0.03))
    p.add('rootstep', 'mount', 'siron', block(-L * 0.5, L * 0.5, t * 1.2, h * 0.03, 0.0, zo=h * 0.12))
    p.add('rootglow', 'body', 'embar', block(-L * 0.42, L * 0.42, t * 1.22, h * 0.012, 0.0, zo=h * 0.155))
    p.add('bar', 'body', 'siron2', _vslab(-L * 0.36, L * 0.36, t * 0.42, h * 0.14, h * 0.9, 0.85))
    p.add('column', 'body', 'siron', _join([_vslab(-L * 0.5, -L * 0.32, t * 0.55, h * 0.14, h * 0.9, 1.0), _vslab(L * 0.32, L * 0.5, t * 0.55, h * 0.14, h * 0.9, 1.0)]))
    p.add('cap', 'body', 'sun_gold', block(-L * 0.55, L * 0.55, t * 0.85, h * 0.045, h * 0.02, zo=h * 0.93))
    p.add('capmarker', 'body', 'sun_tip', block(-L * 0.33, L * 0.33, t * 0.38, h * 0.022, h * 0.015, zo=h * 0.968))
    fv = []
    for i in range(fins):
        z = h * (0.28 + 0.56 * i / max(1, fins - 1))
        f = (z / h - 0.28) / 0.56
        reach = t * 0.5 + spread * (1 - 0.3 * f)
        th = h * 0.022
        for sg in (1, -1):
            y0, y1 = sg * t * 0.4, sg * reach
            V = [(-L * 0.3, y0, z - th), (L * 0.3, y0, z - th), (L * 0.3, y1, z - th), (-L * 0.3, y1, z - th),
                 (-L * 0.26, y0, z + th), (L * 0.26, y0, z + th), (L * 0.26, y1 - sg * th, z + th), (-L * 0.26, y1 - sg * th, z + th)]
            fv.append((V, [(3, 2, 1, 0), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]))
    p.add('fin', 'body', 'embar', _join(fv))
    gz = []
    for sg in (1, -1):
        for x in (-L * 0.35, L * 0.35):
            gz.append(([(x - L * 0.05, sg * t * 0.5, h * 0.14), (x + L * 0.05, sg * t * 0.5, h * 0.14), (x + L * 0.05, sg * t * 1.15, h * 0.14),
                        (x - L * 0.05, sg * t * 1.15, h * 0.14), (x - L * 0.05, sg * t * 0.5, h * 0.36), (x + L * 0.05, sg * t * 0.5, h * 0.36)],
                       [(0, 1, 2, 3), (0, 4, 5, 1), (1, 5, 2), (3, 2, 5, 4), (0, 3, 4)]))
    p.add('brace', 'body', 'siron2', _join(gz))
    return p


MACHINES = MACHINES + ('launcher',)   # issue 769: the bomb cassette is a machine (it rides whole with one piece)
SUBPARTS['bomb_tube'] = ['face', 'housing', 'bore', 'rim', 'warhead', 'back']


# ---------------------------------------------------------------------------------------------------- forged scale (issue 2851 run 21)
# Ryan's pick, Dec 6 2026 12:37 UTC: Direction A "Forged scale and clinker armour" (Neon 3033, contrib/neon/reviews/
# sunward_exterior_deep_1206.md section 5). The hull is clad in overlapping forged armour, all real geometry (one-model rule):
#   scale_lames   chevron lames across a facet, pointing at the bow; each lame ramps from a low tucked forward edge up to a proud
#                 aft lip that overhangs the next lame aft, so every lame casts its own shadow line (forward-over-aft, like
#                 shingles or the lames of a gauntlet). The lip is a burnished steel bead (sworn) with a rivet row ahead of it.
#                 The lames follow the loft between stations, so they bend with the hull taper at the bow and stern.
#   clinker       lapped courses that run with the ship (the gun citadel, the lips, the trunk, the spine block): each course
#                 tucks under the one above and its lower edge stands proud over the course below (eaves), with a steel lip.
#   collar_band   a telescoping forged girdle round the section at one station (a saddle and a narrower, prouder band on it,
#                 rivet rows on both edges): the transverse breaks that keep the scales from blurring at camera 170.
#   edge_rail     a riveted steel rail along a narrow chamfer (the deck edge and the chine): a crisp line bow to stern.
# Facets stay flat-shaded and hard-edged, and the lames are angular chevrons in iron and steel, never the Chorus's soft
# overlapping hide bands. Every piece reports to an audit callback (face, (x0, x1), along, across, state) like forged_plates.

LAME = dict(lo=.005, hi=.036, lip_w=.034, lip_h=.008, over=.024, lip_t=.018, gap=.008, sink=.02,
            rivet_r=.015, rivet_pitch=.13, rivet_in=.022, edge_gap=.012)


class _Chart:
    """one facet of a loft (ring points j to j+1 on every station ring) as a chart: x along the ship, v from 0 at point j to
    1 at point j+1. Rings run bow to stern; every point of a ring shares its x."""

    def __init__(self, rings, j, k):
        self.xs = [r[j][0] for r in rings]
        self.A = [Vector(r[j]) for r in rings]
        self.B = [Vector(r[k]) for r in rings]
        n = len(rings[0])
        self.C = [sum(map(Vector, r), Vector()) / n for r in rings]

    def _seg(self, x):
        xs = self.xs
        if x >= xs[0]:
            return 0, 0.
        if x <= xs[-1]:
            return len(xs) - 2, 1.
        for i in range(len(xs) - 1):
            if xs[i] >= x >= xs[i + 1]:
                d = xs[i] - xs[i + 1]
                return i, (xs[i] - x) / d if d > 1e-9 else 0.
        return len(xs) - 2, 1.

    def edge(self, x):
        i, t = self._seg(x)
        return self.A[i].lerp(self.A[i + 1], t), self.B[i].lerp(self.B[i + 1], t), self.C[i].lerp(self.C[i + 1], t)

    def at(self, x, v):
        a, b, _ = self.edge(x)
        return a.lerp(b, v)

    def width(self, x):
        a, b, _ = self.edge(x)
        return (b - a).length

    def normal(self, x, v):
        a, b, c = self.edge(x)
        h = .01
        tx = self.at(x + h, v) - self.at(x - h, v)
        n = tx.cross(b - a)
        if n.length < 1e-9:
            n = (a.lerp(b, v) - c)
        n.normalize()
        if n.dot(a.lerp(b, v) - c) < 0:
            n.negate()
        return n

    def apex(self):
        """where the chevron points: 'lo' or 'hi' (the edge on the centreline) or 'mid' (a side facet)"""
        x = (self.xs[0] + self.xs[-1]) / 2
        a, b, _ = self.edge(x)
        if abs(a.y) < 1e-3 and abs(b.y) > 1e-3:
            return 'lo'
        if abs(b.y) < 1e-3 and abs(a.y) > 1e-3:
            return 'hi'
        return 'mid'

    def lower_edge(self):
        """the v edge a lapped course drops its lip over: the lower one, or the outboard one on a level face"""
        x = (self.xs[0] + self.xs[-1]) / 2
        a, b, _ = self.edge(x)
        if abs(a.z - b.z) > .02:
            return 0. if a.z < b.z else 1.
        return 0. if abs(a.y) > abs(b.y) else 1.


def _stud3(c, nrm, r):
    """a light rivet head for the lame rows: a low three-sided forged pyramid (3 triangles; its base is buried)"""
    c = Vector(c); n = Vector(nrm).normalized()
    u = n.orthogonal().normalized(); w = n.cross(u)
    V = [c - n * r * .3 + (u * math.cos(a) + w * math.sin(a)) * r for a in (0, 2.0944, 4.1888)] + [c + n * r * .75]
    return [tuple(v) for v in V], [(0, 1, 3), (1, 2, 3), (2, 0, 3)]


def _dome6(c, nrm, r):
    """a readable rivet head for the major lap seams and the collars (run 22): a six-sided forged dome, its base buried"""
    c = Vector(c); n = Vector(nrm).normalized()
    u = n.orthogonal().normalized(); w = n.cross(u)
    V = []
    for h, s in ((-.35, 1.0), (.45, .74)):
        for i in range(6):
            a = i * math.pi / 3
            V.append(tuple(c + (u * math.cos(a) + w * math.sin(a)) * r * s + n * r * h))
    V.append(tuple(c + n * r * .72))
    F = [(i, (i + 1) % 6, 6 + (i + 1) % 6, 6 + i) for i in range(6)] + [(6 + i, 6 + (i + 1) % 6, 12) for i in range(6)]
    return V, F


def _rivet(spec):
    return _dome6 if spec.get('dome') else _stud3


SWEEP_TOL = .002   # model units: a lame section within this of the line through its neighbours is dropped


def _lame_mesh(chart, rows, spec, body, lip, rivets, rivet_mesh=True):
    """one lame or strake: rows are (back (x, v), lip (x, v)) chart pairs along its lip. Sweeps the forged profile from the
    tucked back edge up to the proud steel lip and adds it to body / lip meshes and the rivet list. The body is a wedge
    (back edge lo, ramping to hi); the lip is a steel bead on its aft edge that overhangs the gap onto the next lame."""
    lo, hi, lw, lh, ov, lt, sink = (spec[k] for k in ('lo', 'hi', 'lip_w', 'lip_h', 'over', 'lip_t', 'sink'))
    secs_b, secs_l, lips = [], [], []
    for (xb, vb), (xl, vl) in rows:
        pb, pl = chart.at(xb, vb), chart.at(xl, vl)
        L = max((pl - pb).length, 1e-4)
        fb = max(.35, 1 - lw / L)
        fo = 1 + ov / L

        def pt(f, h):
            x, v = xb + (xl - xb) * f, vb + (vl - vb) * f
            v = min(1., max(0., v))
            return chart.at(x, v) + chart.normal(x, v) * h
        secs_b.append([pt(0, -sink), pt(0, lo), pt(fb + .002 / L, hi), pt(fb + .002 / L, -sink)])
        bv = min(.008, lw * .3) / L
        secs_l.append([pt(fb, hi - .004), pt(fb + bv, hi + lh), pt(fo, hi + lh - .005), pt(fo, hi - lt)])
        lips.append((pt(fb - spec['rivet_in'] / L, hi - (hi - lo) * spec['rivet_in'] / L / fb), chart.normal(
            xb + (xl - xb) * fb, min(1., max(0., vb + (vl - vb) * fb)))))

    def sweep(secs, mesh, sides):
        # issue 3155 d2r4: no hidden or wasted faces (R553 trims only those). A section that lies on the straight line
        # between its kept neighbours (within SWEEP_TOL) adds nothing to the shape and is dropped; sides lists the profile
        # edges that get faces (the body's bottom edge sits sunk in the hull, never seen, intact or broken).
        V, F = mesh
        o = len(V)
        m = len(secs[0])
        keep = [0]
        for i in range(1, len(secs) - 1):
            a, c = secs[keep[-1]], secs[i + 1]
            t = (secs[i][0] - a[0]).length / max((c[0] - a[0]).length, 1e-9)
            if any((secs[i][q] - a[q].lerp(c[q], t)).length > SWEEP_TOL for q in range(m)):
                keep.append(i)
        keep.append(len(secs) - 1)
        secs = [secs[i] for i in keep]
        for s in secs:
            V.extend(tuple(p) for p in s)
        for r in range(len(secs) - 1):
            a, b = o + r * m, o + (r + 1) * m
            for q in sides:
                F.append((a + q, a + (q + 1) % m, b + (q + 1) % m, b + q))
        F.append(tuple(o + q for q in range(m)))
        e = o + (len(secs) - 1) * m
        F.append(tuple(e + q for q in reversed(range(m))))
    sweep(secs_b, body, (0, 1, 2))
    sweep(secs_l, lip, (0, 1, 2, 3))
    seg = [(lips[i][0] - lips[i + 1][0]).length for i in range(len(lips) - 1)]
    if rivet_mesh and seg:
        # a rivet row just ahead of the lip, evenly along the lip
        total = sum(seg)
        n = max(1, round(total / spec['rivet_pitch']))
        for q in range(n):
            s = total * (q + .5) / n
            i = 0
            while i < len(seg) - 1 and s > seg[i]:
                s -= seg[i]
                i += 1
            t = s / seg[i] if seg[i] > 1e-9 else 0.
            p = lips[i][0].lerp(lips[i + 1][0], t)
            nn = lips[i][1].lerp(lips[i + 1][1], t).normalized()
            rivets.append(_rivet(spec)(p, nn, spec['rivet_r']))
    return sum(seg)


def _blocked(chart, x0, x1, v0, v1, clear, margin):
    """does the chart rectangle (x0..x1, v0..v1) come within a recess's footprint? clear: (centre, radius[, half length])"""
    if not clear:
        return False
    xs_ = (x0,) if x0 == x1 else tuple(x0 + (x1 - x0) * qx / 4 for qx in range(5))
    vs_ = (v0,) if v0 == v1 else tuple(v0 + (v1 - v0) * qv / 4 for qv in range(5))
    pts = [chart.at(x, v) for x in xs_ for v in vs_]
    nrm_mid = None
    lo_x, hi_x = (x0, x1) if x0 <= x1 else (x1, x0)
    for entry in clear:
        if callable(entry):
            # issue 3155: a sheet's own keep-out zone as a test on hull points (S9O's trunk footing and ridge spike)
            if any(entry(p) for p in pts):
                return True
            continue
        c, r, *hx = entry
        c = Vector(c)
        if len(hx) in (2, 3):
            # run 22: a box recess (centre, 0, half length along x, half reach across[, mount normal])
            hl, hv = hx[0], hx[1]
            if lo_x > c.x + hl + margin or hi_x < c.x - hl - margin:
                continue
            if len(hx) == 3 and hx[2] is not None:
                if nrm_mid is None:
                    nrm_mid = chart.normal((x0 + x1) / 2, (v0 + v1) / 2)
                if nrm_mid.dot(hx[2]) < .25:
                    continue
            hvm = hv + margin
            hlm = hl + margin
            for p in pts:
                if abs(p.x - c.x) <= hlm and math.hypot(p.y - c.y, p.z - c.z) < hvm:
                    return True
            continue
        if hx and (lo_x > c.x + hx[0] + margin or hi_x < c.x - hx[0] - margin):
            continue
        reach = r + (hx[0] if hx else 0.)   # run 22: a capsule reaches its half length plus its radius along x
        if lo_x > c.x + reach + margin or hi_x < c.x - reach - margin:
            continue
        rm = r + margin
        for p in pts:
            d = p - c
            if hx:
                d.x = max(0., abs(d.x) - hx[0])
            if d.length < rm:
                return True
    return False


def scale_lames(rings, faces, pitch, mats, *, bays=None, angle=26., closed=True, spec=None, clear=(), margin=.02,
                split=.62, seed=0, audit=None, rivets=True, vrange=None, merge_lips=False):
    """Chevron scale lames over the given facets of a loft (rings bow to stern). bays: (x_fore, x_aft) runs that carry
    lames (the collar bands sit between them); default the whole loft. vrange: (v0, v1), lay lames only across that share of
    each facet (the strip of a belly facet left showing beside an armour step). Each bay is cut into whole lames of about `pitch`
    along the ship, so no bay ends in a sliver (R551). A chevron points at the bow: on a side facet its apex runs down the
    facet's middle, on a deck or belly facet it sits on the centreline, so the two halves read as one chevron. The sweep is
    clamped so the lames at a bay's ends stay at least 0.4 pitch long. A wide arm is split across, its butt joint staggered
    lame by lame. clear: true recesses (centre, radius[, half length]): a lame is cut round them in v, never dropped whole.
    Returns ({mat: (V, F)}, lips (V, F), rivets (V, F), laid)."""
    spec = dict(LAME, **(spec or {}))
    names = tuple(mats)
    body = {m: ([], []) for m in names}
    lip = ([], [])
    studs = []
    laid = 0
    n = len(rings[0])
    xs = [r[0][0] for r in rings]
    bays = bays or [(xs[0], xs[-1])]
    for j in faces:
        if not closed and j == n - 1:
            continue
        ch = _Chart(rings, j, (j + 1) % n)
        ap = ch.apex()
        for bi, (xa, xb) in enumerate(bays):
            xa, xb = min(xa, xs[0]), max(xb, xs[-1])
            if xa - xb < pitch * .5:
                continue
            wmax = max(ch.width(xa + (xb - xa) * q / 8) for q in range(9))
            if wmax < .08:
                continue
            reach = wmax * (.5 if ap == 'mid' else 1.)
            tan = min(math.tan(math.radians(angle)), .6 * pitch / max(reach, 1e-6))
            m = max(1, round((xa - xb) / pitch))
            p = (xa - xb) / m
            g = spec['gap'] / 2

            def d(v, x):
                w = ch.width(x)
                return w * (abs(v - .5) if ap == 'mid' else v if ap == 'lo' else 1 - v)
            smax = tan * reach

            def bound(q, v):
                X = xa - q * p
                if q == 0:
                    return xa
                if q == m:
                    return xb
                return X - tan * d(v, X) + smax / 2
            ge = spec['edge_gap']
            arms = [(0., .5), (.5, 1.)] if ap == 'mid' else [(0., 1.)]
            for q in range(m):
                mat = names[(q + seed + j) % len(names)]
                # across: split a wide arm, staggering its butt joint lame by lame
                pieces = []
                for a0, a1 in arms:
                    aw = wmax * (a1 - a0)
                    if aw > split:
                        s = a0 + (a1 - a0) * (.42 if (q + bi) % 2 else .58)
                        pieces += [(a0, s), (s, a1)]
                    else:
                        pieces.append((a0, a1))
                if ap == 'mid':
                    pieces = [(pieces[0][0], pieces[-1][1])] if len(pieces) == 2 else pieces
                for v0, v1 in pieces:
                    xm = xa - (q + .5) * p
                    w = max(ch.width(xm), 1e-6)
                    v0e = v0 + (ge if v0 == 0 else g) / w
                    v1e = v1 - (ge if v1 == 1 else g) / w
                    if vrange:
                        v0e, v1e = max(v0e, vrange[0]), min(v1e, vrange[1])
                    if v1e - v0e < .03:
                        continue
                    # cut round true recesses in v
                    steps = max(6, int((v1e - v0e) * w / .02))
                    vv = [v0e + (v1e - v0e) * s / steps for s in range(steps + 1)]
                    free = [not _blocked(ch, bound(q, v) - g, bound(q + 1, v) + g, v, v, clear, margin) for v in vv]
                    runs, s = [], 0
                    while s <= steps:
                        e = s
                        while e <= steps and free[e] == free[s]:
                            e += 1
                        if free[s]:
                            runs.append((vv[s], vv[e - 1]))
                        elif audit:
                            audit(j, (bound(q + 1, vv[s]), bound(q, vv[s])), p, (vv[e - 1] - vv[s]) * w, 'fitting')
                        s = e
                    for r0, r1 in runs:
                        if (r1 - r0) * w < .055:
                            if audit:
                                audit(j, (xm - p / 2, xm + p / 2), p, (r1 - r0) * w, 'fitting')
                            continue
                        spans = [(r0, .5), (.5, r1)] if ap == 'mid' and r0 < .5 < r1 else [(r0, r1)]
                        vs = [r0]
                        for s0, s1 in spans:
                            k = max(1, int(math.ceil((s1 - s0) * w / .45)))
                            vs += [s0 + (s1 - s0) * s / k for s in range(1, k + 1)]
                        rows = [((bound(q, v) - g, v), (bound(q + 1, v) + g, v)) for v in vs]
                        _lame_mesh(ch, rows, spec, body[mat], body[mat] if merge_lips else lip, studs, rivets)
                        laid += 1
                        if audit:
                            lens = [rw[0][0] - rw[1][0] for rw in rows]
                            audit(j, (min(rw[1][0] for rw in rows), max(rw[0][0] for rw in rows)), min(lens),
                                  (r1 - r0) * w, 'plate')
    return body, lip, _join(studs) if studs else ([], []), laid


def clinker(rings, faces, length, courses, mats, *, closed=True, spec=None, clear=(), margin=.02, min_piece=.10,
            seed=0, audit=None, rivets=True, stations=None, merge_lips=False, vrange=None, splits=None, skip=(),
            sub_courses=1, accent_mat=None):
    """Lapped forged courses along the ship over the given facets: `courses` per facet, each tucked under the one above
    with its lower edge standing proud over the one below, cut into strakes about `length` long with butt joints staggered
    course by course. stations: x positions where every course breaks (frames); a strake never runs across one. clear: true
    recesses (centre, radius[, half length]): a course is cut round them in x. Run 22: merge_lips lays each lip into its own
    strake's mesh and material (no separate bright steel strip); vrange (v0, v1) clads only that share of each facet; splits
    gives the course edges as shares of the facet, top to bottom (a course sized round a louvre bank, so the courses above and
    below run whole past it); skip lists (x_fore, x_aft) runs left bare for a band or a pad that clads them. Returns like
    scale_lames."""
    spec = dict(LAME, **(spec or {}))
    names = tuple(mats)
    body = {m: ([], []) for m in names}
    lip = ([], [])
    studs = []
    laid = 0
    n = len(rings[0])
    xs = [r[0][0] for r in rings]
    stops = sorted({xs[0], xs[-1], *(s for s in (stations or ()) if xs[-1] < s < xs[0])}, reverse=True)
    for j in faces:
        if not closed and j == n - 1:
            continue
        ch = _Chart(rings, j, (j + 1) % n)
        low = ch.lower_edge()
        wmax = max(ch.width(xs[0] + (xs[-1] - xs[0]) * q / 8) for q in range(9))
        if wmax < .06:
            continue
        nc = max(1, min(courses, int(wmax / .09)))
        edges = list(splits) if splits else [c / nc for c in range(nc + 1)]
        nc = len(edges) - 1
        g = spec['gap'] / 2
        r0, r1 = vrange or (0., 1.)
        mid_n = ch.normal((xs[0] + xs[-1]) / 2, .5)
        for c in range(nc):
            # course c counts from the top: its back edge up, its lip down
            ua, ub = edges[c], edges[c + 1]
            va, vb = (1 - ua, 1 - ub) if low == 0. else (ua, ub)
            va, vb = r0 + (r1 - r0) * va, r0 + (r1 - r0) * vb
            mat = names[(c + seed + j) % len(names)]
            # R548 (SW-A forged trim): the outermost/top course of a multi-course upper or flank facet carries
            # its real-geometry lap lip bead in forged gold-bronze (restrained edge highlight, charcoal iron stays dominant).
            use_accent = bool(accent_mat and merge_lips and nc >= 2 and c == 0 and mid_n.z > -.25)
            lip_dst = body.setdefault(accent_mat, ([], [])) if use_accent else (body[mat] if merge_lips else lip)
            for sa, sb in zip(stops, stops[1:]):
                span = sa - sb
                if span < .05 or any(lo_ < (sa + sb) / 2 < hi_ for hi_, lo_ in skip):
                    continue
                cnt = max(1, round(span / length))
                off = (.5 if c % 2 else 0.) if cnt > 1 else 0.
                cuts = [sa] + [sa - span * (k - off) / cnt for k in range(1, cnt + (1 if off else 0))] + [sb]
                cuts = sorted(set(cuts), reverse=True)
                # issue 3155 run 4: clamp every inner butt scarf against the shorter neighbouring strake so a short
                # staggered strake on a wide course never folds inside out (black triangle belly cutout on V17_37);
                # both strakes sharing cuts[ci] use the same limit so no wedge gap opens between them, while keeping
                # Vigil V16_37's existing scarfs (max ratio 0.572 < 0.58) unchanged.
                cut_lim = [0.] * len(cuts)
                for ci_ in range(1, len(cuts) - 1):
                    l_fore = cuts[ci_ - 1] - cuts[ci_] - 2 * g
                    l_aft = cuts[ci_] - cuts[ci_ + 1] - 2 * g
                    l_min = min(l_fore, l_aft)
                    if sub_courses > 1 and clear:
                        # shrink the shared scarf limit if a fitting sits close to either side of cuts[ci_]
                        # so both neighbouring strakes keep the exact same slant angle with zero wedge gap
                        xc_ = cuts[ci_]
                        w_c = max(ch.width(xc_), 1e-6)
                        eb_c = (spec['edge_gap'] if c == 0 else g) / w_c
                        el_c = (spec['edge_gap'] if c == nc - 1 else 0.) / w_c
                        vb_c = va + (eb_c if va < vb else -eb_c)
                        vl_c = vb - (el_c if va < vb else -el_c)
                        for side_s, span_s in ((1., l_fore), (-1., l_aft)):
                            ns_ = max(4, int(span_s / .04))
                            d_free = span_s
                            for qs_ in range(ns_ + 1):
                                xs_ = xc_ + side_s * (g + span_s * qs_ / ns_)
                                if _blocked(ch, xs_, xs_, vb_c, vl_c, clear, margin):
                                    d_free = span_s * max(0, qs_ - 1) / ns_
                                    break
                            l_min = min(l_min, d_free)
                    cut_lim[ci_] = max(0., min(.58 * l_min, l_min - min_piece))
                for ci, (x0, x1) in enumerate(zip(cuts, cuts[1:])):
                    inner = (x0 != sa, x1 != sb)     # a butt joint inside the run (not a station) may be scarfed
                    x0, x1 = x0 - g, x1 + g
                    if x0 - x1 < .03:
                        continue
                    w = max(ch.width((x0 + x1) / 2), 1e-6)
                    eb = (spec['edge_gap'] if c == 0 else g) / w
                    el = (spec['edge_gap'] if c == nc - 1 else 0.) / w
                    vback = va + (eb if va < vb else -eb)
                    vlip = vb - (el if va < vb else -el)
                    # cut the strake round true recesses in x
                    steps = max(4, int((x0 - x1) / .02))
                    xx = [x0 - (x0 - x1) * s / steps for s in range(steps + 1)]
                    free = [not _blocked(ch, x, x, vback, vlip, clear, margin) for x in xx]
                    if sub_courses > 1 and not all(free) and abs(vlip - vback) * w >= .055:
                        # issue 3155 run 4: keep broad deck and flank courses whole wherever the full course clears
                        # every fitting; only fit plates around an obstacle inside its x-window using maximal free
                        # v-intervals (one clean plate per free side, never sub_courses=3 horizontal slats across
                        # the whole bay). Short unblocked stubs (< min_piece) fold into the neighbouring obstacle
                        # window so no stub is ever dropped as a bare gap.
                        spans_x = []
                        s_ = 0
                        while s_ <= steps:
                            e_ = s_
                            while e_ <= steps and free[e_] == free[s_]:
                                e_ += 1
                            spans_x.append([free[s_], s_, e_ - 1])
                            s_ = e_
                        merged = []
                        for is_free, s0, s1 in spans_x:
                            if is_free and xx[s0] - xx[s1] < min_piece:
                                is_free = False
                            if merged and merged[-1][0] == is_free:
                                merged[-1][2] = s1
                            else:
                                merged.append([is_free, s0, s1])
                        v_lo, v_hi = (vback, vlip) if vback < vlip else (vlip, vback)
                        flip_v = vback > vlip
                        sh = spec.get('scarf', 0.) * abs(vlip - vback) * w / 2
                        for is_free, s0, s1 in merged:
                            a, b = xx[s0], xx[s1]
                            if is_free:
                                if a - b < min_piece:
                                    if audit:
                                        audit(j, (b, a), a - b, abs(vlip - vback) * w, 'filler')
                                    continue
                                lim_ab = max(0., min(.58 * (a - b), (a - b) - min_piece))
                                sh_a = min(sh, cut_lim[ci], lim_ab)
                                sh_b = min(sh, cut_lim[ci + 1], lim_ab)
                                sa_ = (sh_a if (s0 == 0 and inner[0] and sh_a > 0.
                                                and not _blocked(ch, a + sh_a, a - sh_a, vback, vlip, clear, margin)) else 0.)
                                sb_ = (sh_b if (s1 == steps and inner[1] and sh_b > 0.
                                                and not _blocked(ch, b + sh_b, b - sh_b, vback, vlip, clear, margin)) else 0.)
                                k = max(1, int(math.ceil((a - b) / .6)))
                                fs = sorted({t / k for t in range(k + 1)} | {(a - xk) / (a - b) for xk in ch.xs if b + 1e-6 < xk < a - 1e-6})
                                rows = []
                                for f in fs:
                                    x_, d_ = a - (a - b) * f, sa_ + (sb_ - sa_) * f
                                    rows.append(((x_ + d_, vback), (x_ - d_, vlip)))
                                _lame_mesh(ch, rows, spec, body[mat], lip_dst, studs, rivets)
                                laid += 1
                                if audit:
                                    audit(j, (b, a), a - b, abs(vlip - vback) * w, 'plate')
                            else:
                                x_start = (xx[s0 - 1] - 2 * g) if s0 > 0 else xx[0]
                                x_end = (xx[s1 + 1] + 2 * g) if s1 < steps else xx[steps]
                                if x_start - x_end < min_piece:
                                    if audit:
                                        audit(j, (b, a), a - b, abs(vlip - vback) * w, 'fitting')
                                    continue
                                n_blk = max(4, int(math.ceil((x_start - x_end) / .025)))
                                v_span = v_hi - v_lo
                                v_tol = max(.06 / max(w, 1e-6), .12 * v_span)

                                def _v_open(x_, u_, v_lo=v_lo, v_span=v_span):
                                    vv = v_lo + v_span * u_
                                    return not _blocked(ch, x_, x_, vv, vv, clear, margin)

                                strips, live = [], {}
                                for q in range(n_blk + 1):
                                    xq = x_start - (x_start - x_end) * q / n_blk
                                    runs_u = _v_runs(ch, xq, _v_open, k=28)
                                    runs_v = []
                                    wq = max(ch.width(xq), 1e-6)
                                    for ua_, ub_ in runs_u:
                                        va_, vb_ = v_lo + v_span * ua_, v_lo + v_span * ub_
                                        if (vb_ - va_) * wq >= .055:
                                            runs_v.append((va_, vb_))
                                    nxt = {}
                                    for va_, vb_ in runs_v:
                                        k_hit = next((k_ for k_, (pa_, pb_) in live.items()
                                                      if k_ not in nxt and pa_ <= vb_ and va_ <= pb_
                                                      and abs(va_ - pa_) <= v_tol and abs(vb_ - pb_) <= v_tol), None)
                                        if k_hit is None:
                                            k_hit = len(strips)
                                            strips.append([])
                                        strips[k_hit].append((xq, va_, vb_))
                                        nxt[k_hit] = (va_, vb_)
                                    live = nxt
                                any_laid = False
                                for st in strips:
                                    if len(st) < 2:
                                        continue
                                    a2, b2 = st[0][0], st[-1][0]
                                    if a2 - b2 < min_piece:
                                        continue
                                    min_w = min((vb_ - va_) * max(ch.width(xq), 1e-6) for xq, va_, vb_ in st)
                                    if min_w < .055:
                                        continue
                                    rows2 = [((xq, vb_), (xq, va_)) if flip_v else ((xq, va_), (xq, vb_))
                                             for xq, va_, vb_ in st]
                                    _lame_mesh(ch, rows2, spec, body[mat], lip_dst, studs, rivets)
                                    laid += 1
                                    any_laid = True
                                    if audit:
                                        audit(j, (b2, a2), a2 - b2, min_w, 'plate')
                                if not any_laid and audit:
                                    audit(j, (b, a), a - b, abs(vlip - vback) * w, 'fitting')
                        continue
                    s = 0
                    while s <= steps:
                        e = s
                        while e <= steps and free[e] == free[s]:
                            e += 1
                        a, b = xx[s], xx[e - 1]
                        # a facet tapering to nothing (a ramp's end) keeps its own forged face: no strake thinner than .055 (R551 sliver)
                        if not free[s] or a - b < min_piece or abs(vlip - vback) * w < .055:
                            if audit:
                                audit(j, (b, a), a - b, abs(vlip - vback) * w, 'fitting' if not free[s] else 'filler')
                            s = e
                            continue
                        k = max(1, int(math.ceil((a - b) / .6)))
                        # run 22 scarf: an inner butt joint is cut on the slant, its lip edge further aft than its back edge,
                        # so the butts of a course lean like the spearhead's chevrons (forged scale strakes, not square boards);
                        # clamp against the shorter strake so short strakes never invert (issue 3155 run 4)
                        sh = spec.get('scarf', 0.) * abs(vlip - vback) * w / 2
                        lim_ab = max(0., min(.58 * (a - b), (a - b) - min_piece))
                        sh_a = min(sh, cut_lim[ci], lim_ab)
                        sh_b = min(sh, cut_lim[ci + 1], lim_ab)
                        sa_ = (sh_a if (s == 0 and inner[0] and sh_a > 0.
                                        and (sub_courses <= 1 or not _blocked(ch, a + sh_a, a - sh_a, vback, vlip, clear, margin))) else 0.)
                        sb_ = (sh_b if (e - 1 == steps and inner[1] and sh_b > 0.
                                        and (sub_courses <= 1 or not _blocked(ch, b + sh_b, b - sh_b, vback, vlip, clear, margin))) else 0.)
                        fs = sorted({t / k for t in range(k + 1)} | {(a - xk) / (a - b) for xk in ch.xs if b + 1e-6 < xk < a - 1e-6})
                        rows = []
                        for f in fs:
                            x_, d_ = a - (a - b) * f, sa_ + (sb_ - sa_) * f
                            rows.append(((x_ + d_, vback), (x_ - d_, vlip)))
                        _lame_mesh(ch, rows, spec, body[mat], lip_dst, studs, rivets)
                        laid += 1
                        if audit:
                            audit(j, (b, a), a - b, abs(vlip - vback) * w, 'plate')
                        s = e
    return body, lip, _join(studs) if studs else ([], []), laid


def _section_normals(sec, faces):
    """outward normals (in the section plane) of the ring points along a run of faces, mitred at the chines"""
    n = len(sec)
    cen = sum(map(Vector, sec), Vector()) / n
    fn = {}
    for j in faces:
        a, b = Vector(sec[j]), Vector(sec[(j + 1) % n])
        e = b - a
        nn = Vector((0, -e.z, e.y))
        if nn.length < 1e-9:
            nn = Vector((0, a.y - cen.y, a.z - cen.z))
        nn.normalize()
        if nn.dot((a + b) / 2 - cen) < 0:
            nn.negate()
        fn[j] = nn
    pts = [faces[0]] + [(j + 1) % n for j in faces]
    out = []
    for i, p in enumerate(pts):
        adj = [fn[j] for j in faces if j == p or (j + 1) % n == p]
        v = sum(adj, Vector()).normalized()
        k = min(v.dot(a) for a in adj)
        out.append((p, v / max(.5, k)))
    return out


def collar_band(section, x, width, rise, faces, *, tiers=2, sink=.02, rivet_r=.014, rivet_pitch=.085, bevel=.012, dome=False):
    """A telescoping forged girdle at station x over a run of contiguous faces: section(x) gives the hull ring there. Tier 1
    is a wide low saddle; each further tier is narrower and prouder, so the band steps out like a telescoping collar. Rivet
    rows run along both edges of the top tier. Returns ([(V, F) per tier], rivets (V, F))."""
    tiers_out = []
    studs = []
    for t in range(tiers):
        w = width * (1 - .38 * t)
        h = rise * (t + 1) / tiers
        b = min(bevel, w * .2, h * .6)
        prof = [(x + w / 2, -sink), (x + w / 2, h - b), (x + w / 2 - b, h), (x - w / 2 + b, h), (x - w / 2, h - b),
                (x - w / 2, -sink)]
        V, F = [], []
        secs = []
        for px, ph in prof:
            sec = section(px)
            secs.append([Vector(sec[p]) + nv * ph for p, nv in _section_normals(sec, list(faces))])
        m = len(secs[0])
        for s in secs:
            V.extend(tuple(p) for p in s)
        P = len(prof)
        for q in range(P):
            a, c = q * m, ((q + 1) % P) * m
            for i in range(m - 1):
                F.append((a + i, a + i + 1, c + i + 1, c + i))
        F.append(tuple(q * m for q in range(P)))
        F.append(tuple(q * m + m - 1 for q in reversed(range(P))))
        tiers_out.append((V, F))
        if t == tiers - 1:
            for edge in (x + w / 2 - b - .016, x - w / 2 + b + .016):
                sec = section(edge)
                pts = [(Vector(sec[p]) + nv * h, nv.normalized()) for p, nv in _section_normals(sec, list(faces))]
                for (a, na), (c, nc) in zip(pts, pts[1:]):
                    k = max(1, round((c - a).length / rivet_pitch))
                    for s in range(k):
                        f = (s + .5) / k
                        if dome:   # run 22: fewer, larger domed rivets that read at camera 26
                            studs.append(_dome6(a.lerp(c, f), na.lerp(nc, f).normalized(), rivet_r))
                            continue
                        v_, f_ = _stud(a.lerp(c, f), na.lerp(nc, f).normalized(), rivet_r)
                        studs.append((v_, f_[:4]))   # no base quad: it would lie in the band's face (contact_check fringe)
    return tiers_out, _join(studs) if studs else ([], [])


def edge_rail(rings, face, x0, x1, *, height=.028, share=.7, rivet_r=.013, rivet_pitch=.22, sink=.02, closed=True, dome=False):
    """A forged steel rail along one narrow facet (a chamfer) from x0 to x1: a bevelled bar with chamfered end-caps,
    `share` of the facet wide, with a rivet every `rivet_pitch`. Returns (V, F), rivets (V, F)."""
    n = len(rings[0])
    ch = _Chart(rings, face, (face + 1) % n)
    xs = [r[0][0] for r in rings]
    x0, x1 = min(x0, xs[0]), max(x1, xs[-1])
    span = x0 - x1
    end_ch = min(height * 1.4, span * .22) if span > height * 3.0 else 0.
    k = max(2, int(math.ceil(span / .5)))
    pts_x = {x0 - span * s / k for s in range(k + 1)} | {x for x in xs if x1 < x < x0}
    if end_ch > 1e-4:
        pts_x.add(x0 - end_ch)
        pts_x.add(x1 + end_ch)
    samp = sorted(pts_x, reverse=True)
    a0, a1 = .5 - share / 2, .5 + share / 2
    b = (a1 - a0) * .22
    prof = [(a0, -sink), (a0, height * .55), (a0 + b, height), (a1 - b, height), (a1, height * .55), (a1, -sink)]
    prof_end = [(a0, -sink), (a0 + b * .35, height * .08), (a0 + b * 1.15, height * .14),
                (a1 - b * 1.15, height * .14), (a1 - b * .35, height * .08), (a1, -sink)]
    V, F = [], []
    last = len(samp) - 1
    for idx, x in enumerate(samp):
        use_prof = prof_end if (end_ch > 1e-4 and idx in (0, last)) else prof
        for v, h in use_prof:
            V.append(tuple(ch.at(x, v) + ch.normal(x, v) * h))
    P = len(prof)
    for r in range(len(samp) - 1):
        a, c = r * P, (r + 1) * P
        for q in range(P):
            F.append((a + q, a + (q + 1) % P, c + (q + 1) % P, c + q))
    F.append(tuple(range(P)))
    e = (len(samp) - 1) * P
    F.append(tuple(e + q for q in reversed(range(P))))
    studs = []
    rx0, rx1 = (x0 - end_ch, x1 + end_ch) if end_ch > 1e-4 else (x0, x1)
    if rx0 - rx1 > rivet_r * 2.5:
        m = max(1, round((rx0 - rx1) / rivet_pitch))
        for s in range(m):
            x = rx0 - (rx0 - rx1) * (s + .5) / m
            studs.append((_dome6 if dome else _stud3)(ch.at(x, .5) + ch.normal(x, .5) * height, ch.normal(x, .5), rivet_r))
    return (V, F), _join(studs) if studs else ([], [])


# Issue 3155 (D2, Ryan's R547 OK on the Vigil Dec 6 2026 17:34 UTC): forged scale is the Sunward kit DEFAULT. The Vigil's
# run 22 look (2851) was laid by hand in voidsworn_S10.py; the 3018 lesson is that an approval hard-coded to one hull never
# rolls out. forged_scale takes forged_plates' arguments and return shape, so every Sunward plate call (the sheet kit's
# loft plates, the capital Capital.plates, each sheet's plate jobs) lays the same language from its own rings:
#   level facets (deck, belly): chevron lames pointing at the bow, the Vigil's deck (pitch 0.5, 18 degrees);
#   side facets: lapped clinker courses with domed rivets on every lap and scarfed butts (the Vigil's citadel, LAP), with
#   chevron lames on the narrowing bow and stern quarters of a long run (the Vigil's spearhead and stern quarter);
#   a long run (over BAND_EVERY) gets dark clean bands (collar_band: a burnished strap on a dark saddle) as its macro rhythm,
#   placed clear of every fitting; the cladding breaks at each band and leaves it bare.
# Sizes scale with unit (the Vigil is unit 0.72). Fittings are cleared round (cut in their lane, never dropped whole, R551).
# No triangle cut (R553): every lame and course is real geometry; no paint stands in for any of it (R558).
SCALE_UNIT = .72
SCALE_LAP = dict(hi=.044, lip_h=.010, rivet_r=.024, rivet_pitch=.24, dome=True, scarf=1.1)
# issue 3155 run 3: broad horizontal deck plates carry a heavier slab profile with a shallower lap drop and tight overhang,
# so wide dorsal decks read as forged battleship plates in game light instead of dark horizontal slats or blinds
DECK_LAP = dict(lo=.018, hi=.034, lip_w=.034, lip_h=.006, over=.008, lip_t=.012,
                rivet_r=.024, rivet_pitch=.28, dome=True, scarf=1.1)
BAND_EVERY = 2.6      # one clean band per this much run length (the Vigil: three bands and two collars over 14.5)
BAND_W, BAND_RISE = .22, .075


def _face_runs(faces, n, closed):
    """contiguous runs of facet indices (a collar_band wants one run of neighbouring facets)"""
    fs = sorted(set(faces))
    runs = []
    for j in fs:
        if runs and runs[-1][-1] == j - 1:
            runs[-1].append(j)
        else:
            runs.append([j])
    if closed and len(runs) > 1 and runs[0][0] == 0 and runs[-1][-1] == n - 1:
        runs[0] = runs.pop() + runs[0]
    return runs


def _ring_section(rings):
    """section(x) for collar_band: the loft ring at x, interpolated between stations"""
    xs = [r[0][0] for r in rings]

    def section(x):
        x = min(xs[0], max(xs[-1], x))
        for i in range(len(xs) - 1):
            if xs[i] >= x >= xs[i + 1]:
                d = xs[i] - xs[i + 1]
                t = (xs[i] - x) / d if d > 1e-9 else 0.
                return [tuple(Vector(a).lerp(Vector(b), t)) for a, b in zip(rings[i], rings[i + 1])]
        return [tuple(p) for p in rings[-1]]
    return section


def forged_scale(rings, faces, size=None, thick=None, mats=('siron',), seed=1, keep=None, tri=False, offset=True,
                 step_every=5, rr=.026, closed=True, unit=SCALE_UNIT, *, clear=(), bands=None, audit=None, frames=None,
                 openings=(), seats=(), quarters='auto', max_courses=None, force_clinker=False, accent_mat='sun_gold',
                 min_scale=.35, giant_scale=False, **_old):
    """Sunward forged scale over a loft's facets (see the note above). Same arguments and return as forged_plates:
    ({mat: (V, F)}, rivets (V, F), laid). clear: fittings (centre, radius[, half length]) the cladding is cut round (pass the
    sheet kit's keepouts); keep is the old strake test and is not used. bands: x stations for clean bands, None to place
    them by BAND_EVERY, () for none. seats: (centre, half length, half reach, solid) per fitting the cladding is cut round
    (the sheet kit's plate_seats): a solid round forged seat under a turret, a riveted coaming round any other fitting, each
    lapping over the cut course ends so no run stops short of its fitting with bare hull between (fitting_seat).
    quarters: 'auto' lays chevron lames only on ends that actually taper sharply (< 60 percent of max width), False keeps
    pure clinker courses end to end. max_courses: optional cap on courses per facet. force_clinker: lay longitudinal courses
    even on narrow level facets (for gallery brows and narrow prongs). min_scale: the smallest lame scale (a share of the
    Vigil's); 0.35 keeps every hull's lames as they were, a strike craft passes less so its lames follow its own unit
    (issue 3794: SB4 at 0.15). giant_scale shrinks and thins the rivets on courses, rails, collars and fitting seats."""
    rings = [list(r) for r in rings]
    if len(rings) < 2:
        return {m: ([], []) for m in tuple(mats)}, ([], []), 0
    if rings[0][0][0] < rings[-1][0][0]:
        rings.reverse()
    s = max(min_scale, unit / SCALE_UNIT)
    spec = {k: v * s for k, v in LAME.items()}
    lap = dict(spec, **{k: (v * s if isinstance(v, float) and k != 'scarf' else v) for k, v in SCALE_LAP.items()})
    deck_lap = dict(spec, **{k: (v * s if isinstance(v, float) and k != 'scarf' else v) for k, v in DECK_LAP.items()})
    # Hammer keeps the forged seams, with much smaller heads at structural intervals.
    head, spacing = (.35, 4.) if giant_scale else (1., 1.)
    for course in (lap, deck_lap):
        course['rivet_r'] *= head
        course['rivet_pitch'] *= spacing
    n = len(rings[0])
    faces = [j for j in faces if closed or j != n - 1]
    names = tuple(mats)
    acc = {m: ([], []) for m in names}
    studs = []
    laid = 0
    xs = [r[0][0] for r in rings]
    x0, x1 = xs[0], xs[-1]
    L = x0 - x1
    clear = list(clear or ())
    seats = list(seats or ())
    margin = .06 * s   # the plate rise plus a gap: a flat fitting (hatch, boarding collar) never ends up under a course
    # issue 3155 run 3: under a solid forged turret seat disc (fitting_seat), courses cut tight to the turret mount ring
    # (+ .012 * s) instead of + margin (.06 * s), so every cut course end sits well underneath the proud barbette disc;
    # for compact non-solid fittings (slits, hatches, vents), clear the whole-part hood (keepout_hole) so plates never
    # clip a protruding hood
    solid_seats = [st for st in seats if st[3]]
    compact_holes = [st for st in seats if not st[3] and len(st) > 5 and max(st[4], st[5]) < .45 * s]
    clinker_clear = []
    for c_ent in clear:
        if not callable(c_ent) and len(c_ent) == 2:
            match = next((st for st in solid_seats if (Vector(c_ent[0]) - Vector(st[0])).length < 1e-5), None)
            if match is not None:
                # issue 3155 run 4: seat disc stands proud (SEAT lo=0.050 > DECK_LAP hi=0.034) with radius max(hl, hv) + SEAT_LAP + 0.02,
                # so courses cut well inside the disc (-0.04 * s inside mount ring) and sit cleanly underneath it with zero gaps
                clinker_clear.append((c_ent[0], max(.01, max(match[1], match[2]) - margin - .04 * s)))
                continue
        if not callable(c_ent) and len(c_ent) in (4, 5):
            match = next((st for st in compact_holes if (Vector(c_ent[0]) - Vector(st[0])).length < 1e-5), None)
            if match is not None:
                tail = (c_ent[4],) if len(c_ent) == 5 else ()
                clinker_clear.append((c_ent[0], 0., max(c_ent[2], match[4]), max(c_ent[3], match[5])) + tail)
                continue
        clinker_clear.append(c_ent)

    def save(mat, mesh):
        v, f = mesh
        if not f:
            return
        vv, ff = acc.setdefault(mat, ([], []))
        o = len(vv)
        vv.extend(v)
        ff.extend(tuple(o + i for i in face) for face in f)

    def busy(x, half):
        return any(abs(Vector(c[0]).x - x) < c[1] + half + margin + (c[2] if len(c) > 2 else 0.)
                   for c in clear if not callable(c))

    # clean bands: evenly placed along a long run, nudged clear of every fitting, never at the run's ends
    bw = BAND_W * s
    if bands is None:
        bands = []
        k = int(L / (BAND_EVERY * s))
        if k >= 1:
            for q in range(1, k + 1):
                x = x0 - L * q / (k + 1)
                for d in (0, .15, -.15, .3, -.3, .45, -.45):
                    xx = x + d * s
                    if x1 + .8 * s < xx < x0 - .8 * s and not busy(xx, bw / 2):
                        bands.append(xx)
                        break
    bands = sorted((b for b in bands if x1 < b < x0), reverse=True)
    skip = [(b + bw / 2, b - bw / 2) for b in bands]
    edges = [e for b in bands for e in (b + bw / 2 + .01, b - bw / 2 - .01)]
    bays, fore = [], x0
    for b in bands:
        bays.append((fore, b + bw / 2 + .01))
        fore = b - bw / 2 - .01
    bays.append((fore, x1))
    bays = [(a, b) for a, b in bays if a - b > .05]

    def emit(res):
        nonlocal laid
        body, lip, rv, cnt = res
        for m, mesh in body.items():
            save(m, mesh)
        if lip[1]:
            save('sworn', lip)
        if rv[1]:
            studs.append(rv)
        laid += cnt

    common = dict(closed=closed, seed=seed, clear=clinker_clear, margin=margin, merge_lips=True, audit=audit)
    level, side = [], []
    face_nz = {}
    for j in faces:
        ch = _Chart(rings, j, (j + 1) % n)
        nz = abs(ch.normal((x0 + x1) / 2, .5).z)
        face_nz[j] = nz
        wmax = max(ch.width(x0 - L * q / 8) for q in range(9))
        if wmax < .1 * s:
            continue   # a narrow chamfer is its own forged face: a lame on it would be a sliver (R551)
        wide = wmax > .70 * s
        # a narrow level facet (the Vigil's deck, trunks, cradles) keeps chevrons bow to stern; a broad capital deck
        # or upper shoulder bevel (or a facet with force_clinker) takes ordered longitudinal courses
        (level if nz >= .6 and not wide and not force_clinker else side).append(j)
    if level:
        emit(scale_lames(rings, level, .5 * s, names, bays=bays, angle=18, rivets=False, spec=spec, split=1.5 * s, **common))
    if side:
        # issue 3155 run 3: lay chevron lames ONLY on ends that genuinely taper sharply (< 60 percent of max width).
        # Broad constant-width midship runs (and the wide forward end of an aft run) carry continuous clinker courses
        # flush to their shoulder and bulkhead boundaries instead of stopping on straight cuts mid-deck.
        sec_fn = _ring_section(rings)
        long_run = L > 7 * .46 * s and L > 3.0 * s
        for j in side:
            ch = _Chart(rings, j, (j + 1) % n)
            wmax = max(ch.width(x0 - L * q / 8) for q in range(9))
            use_q = quarters == 'auto' and long_run
            fore_q = use_q and ch.width(x0) < .60 * wmax
            aft_q = use_q and ch.width(x1) < .60 * wmax
            cf = x0 - (.18 * L if fore_q else 0.)
            ca = x1 + (.15 * L if aft_q else 0.)
            if fore_q or aft_q:
                lb = []
                if fore_q:
                    lb += [(min(a, x0), max(b, cf)) for a, b in bays if a > cf + .05]
                if aft_q:
                    lb += [(min(a, ca), max(b, x1)) for a, b in bays if b < ca - .05]
                lb = [(a, b) for a, b in lb if a - b > .23 * s]
                if lb:
                    emit(scale_lames(rings, [j], .46 * s, names, bays=lb, angle=30, rivets=False, spec=spec,
                                     split=1.2 * s, **common))
            sub = [r for r in rings if cf >= r[0][0] >= ca]
            if not sub or sub[0][0][0] < cf - 1e-6:
                sub = [sec_fn(cf)] + sub
            if sub[-1][0][0] > ca + 1e-6:
                sub = sub + [sec_fn(ca)]
            if len(sub) >= 2:
                chs = _Chart(sub, j, (j + 1) % n)
                wsub = max(chs.width(cf - (cf - ca) * q / 8) for q in range(9))
                is_deck = face_nz.get(j, 0.) >= .95
                # issue 3155 run 3/4: broader forged courses on flat horizontal decks (nz >= 0.95, max 3, shallower
                # DECK_LAP) so wide decks never read as dark slats/blinds in game light; sloped upper/lower hull
                # bevels (nz < 0.95) and vertical flanks carry crisp riveted SCALE_LAP courses
                if is_deck:
                    courses = max(1, min(3, round(wsub / (.62 * s))))
                    c_spec = deck_lap
                else:
                    courses = max(1, min(4, round(wsub / (.44 * s))))
                    c_spec = lap
                if max_courses is not None:
                    courses = min(courses, max_courses)
                emit(clinker(sub, [j], 1.1 * s, courses, names, spec=c_spec, stations=edges, skip=skip,
                             sub_courses=3, accent_mat=accent_mat, **common))
    # issue 3155 run 2: the Vigil's riveted steel rail (voidsworn_S10.py: edge_rail down the deck edge and the chine chamfers)
    # on every narrow chamfer that follows a clad face, so the rolled-out hulls carry it too (their chamfers were bare shell
    # strips: V18_51's long chines read as the flat clay the detail check flags). Each chamfer is railed once (by the job
    # that clads the face before it); the rail breaks round fittings and at the clean bands, like the cladding.
    # issue 3155 (Ryan Dec 8: plate runs must end flush, never with bare hull showing): every strip the cladding leaves
    # bare beside a clad face (a narrow listed chamfer, or a chine the sheet leaves out, up to TRIM_MAX wide) carries the
    # rail across its whole width, as a deliberate riveted chine trim, and runs on through the clean bands
    clad = set(j for j in level + side) if (level or side) else set()
    railed = 0
    trim_faces = []
    for j in range(n if closed else n - 1):
        if j in clad or ((j - 1) % n not in clad and (j + 1) % n not in clad):
            continue
        if not closed and j == n - 1:
            continue
        ch = _Chart(rings, j, (j + 1) % n)
        wmax = max(ch.width(x0 - L * q / 8) for q in range(9))
        if wmax >= TRIM_MAX * s or wmax < .02:
            continue
        trim_faces.append(j)
        stepsr = max(8, int(L / .05))
        xx = [x0 - L * q / stepsr for q in range(stepsr + 1)]
        free = [not _blocked(ch, x, x, .04, .96, clinker_clear, margin * .45) for x in xx]
        q = 0
        while q <= stepsr:
            e = q
            while e <= stepsr and free[e] == free[q]:
                e += 1
            a, b = xx[q], xx[e - 1]
            if free[q] and a - b >= .12 * s:
                rail, rv = edge_rail(rings, j, a - .005, b + .005, rivet_r=.02 * s * head, rivet_pitch=.34 * s * spacing,
                                     closed=closed, dome=True,
                                     share=.94 if wmax > .1 * s else .7)
                save(accent_mat or 'sworn', rail)
                if rv[1]:
                    studs.append(rv)
                railed += 1
            q = e
    # fittings cut round without a fitted box (a round keep-out): no seat or coaming of a neighbour reaches under them either
    rounds = [(c[0], c[1] + (c[2] if len(c) == 3 else 0.), c[1], False) for c in clear if not callable(c) and len(c) in (2, 3)
              and not any((Vector(c[0]) - Vector(st[0])).length < 1e-6 for st in seats)]
    # issue 3155 run 3: seats lay on clad faces ONLY (never trim_faces), so a turret barbette disc stays on the flat
    # deck and never spills over the chine rail as a detached crescent lip
    for k, st in enumerate(seats):
        laid += fitting_seat(rings, sorted(clad), st, s, margin, save, studs, closed=closed, head=head, spacing=spacing,
                             zones=[c for c in clear if callable(c)], others=seats[:k] + seats[k + 1:] + rounds)
    section = _ring_section(rings)
    for b in bands:
        for run in _face_runs(faces, n, closed):
            tiers, rv = collar_band(section, b, bw, BAND_RISE * s, run, tiers=2, rivet_r=.022 * s * head,
                                    rivet_pitch=.15 * s * spacing, dome=True)
            save('siron2', tiers[0])
            save('sun_gold', tiers[1])
            if rv[1]:
                studs.append(rv)
    return acc, _join(studs) if studs else ([], []), laid


TRIM_MAX = .6    # a bare strip beside the cladding up to this wide (per scale unit) gets a chine trim
SEAT_LAP = .05   # how far a seat or coaming laps over the cut course ends, per scale unit
SEAT = dict(lo=.050, hi=.058, lip_w=.040, lip_h=.006, over=0., lip_t=.014, gap=.008, sink=.030, rivet_r=.020,
            rivet_pitch=.12, rivet_in=.024, edge_gap=.012)


def _v_runs(ch, x, inside, k=40):
    """the v intervals of one chart row where inside(x, v) holds, each edge found by bisection"""
    vs = [q / k for q in range(k + 1)]
    ins = [inside(x, v) for v in vs]
    out, q = [], 0
    while q <= k:
        if not ins[q]:
            q += 1
            continue
        e = q
        while e + 1 <= k and ins[e + 1]:
            e += 1

        def edge(a, b, want):
            for _ in range(7):
                m = (a + b) / 2
                if inside(x, m) == want:
                    a = m
                else:
                    b = m
            return a
        va = vs[q] if q == 0 else edge(vs[q], vs[q - 1], True)
        vb = vs[e] if e == k else edge(vs[e], vs[e + 1], True)
        out.append((va, vb))
        q = e + 1
    return out


def _flat(ch, x, v, c):
    """a hull point's offset from a fitting's centre, measured in the hull face (its height off the face dropped): along
    the ship and across it. A fitting that stands off a flat deck is then measured on that deck, not through the air."""
    d = ch.at(x, v) - c
    n = ch.normal(x, v)
    d = d - n * d.dot(n)
    return abs(d.x), math.hypot(d.y, d.z)


def fitting_seat(rings, faces, seat, s, margin, save, studs, closed=True, zones=(), others=(), head=1., spacing=1.):
    """issue 3155 (Ryan Dec 8 2026 on the Hammer pilot: turrets "sitting on top of a grate or vent", plates that "cut off
    early ... rather than a cohesive armor plate system"): the cladding is cut round a fitting by its footprint plus a
    margin, which left a ring of bare hull round every fitting and square bare corners round a turret's round ring. This
    lays the piece that finishes that edge, in the hull finish, over the cut course ends (SEAT_LAP), on every clad facet it
    touches: solid, a round forged seat plate under a turret's ring (the turret's mount sits into it, as a mount may);
    otherwise a riveted coaming frame round the fitting's footprint (its hole the whole part plus a small clearance, so no
    fitting body sits in it). seat: (centre, half length, half reach, solid[, the whole part's half length, half reach]): a coaming's
    hole clears the whole part. zones: the cladding's own keep-out tests (another mass over
    the hull there): no seat is laid under them. others: every other fitting's seat tuple: no seat or coaming reaches
    under another fitting's own pieces. Returns the pieces laid."""
    c, hl, hv, solid, *hole = seat
    c = Vector(c)
    hhl, hhv = hole if hole else (hl, hv)
    lap = SEAT_LAP * s
    sp = {k: (v * s if isinstance(v, float) else v) for k, v in SEAT.items()}
    sp['rivet_r'] *= head
    sp['rivet_pitch'] *= spacing
    n = len(rings[0])
    if solid:
        # issue 3155 run 3: seat disc laps generously over the tightened turret clinker cut (+ .012 * s) while staying
        # compact enough to sit wholly on the flat deck inside the chine rail
        R = max(hl, hv) + lap + .02 * s

        def inside(x, v, ch=None):
            dx, dv = _flat(ch, x, v, c)
            return math.hypot(dx, dv) < R
        reach = R
    else:
        ix, iv = max(hl, hhl) + .015 * s, max(hv, hhv) + .015 * s
        ox, ov = max(hl + margin, ix) + lap, max(hv + margin, iv) + lap

        def inside(x, v, ch=None):
            dx, dv = _flat(ch, x, v, c)
            return dx < ox and dv < ov and not (dx < ix and dv < iv)
        reach = ox
    laid = 0
    xs = [r[0][0] for r in rings]
    xa, xb = min(c.x + reach, xs[0]), max(c.x - reach, xs[-1])
    if xa - xb < .03:
        return 0
    steps = max(6, int((xa - xb) / (.025 * s)))
    # issue 3155 run 3: lay a seat only on clad facets coplanar with the fitting's own mount face (normal dot > .85),
    # and hold edge_gap inside any non-coplanar facet boundary so no seat disc ever spills across a chine rail
    xc = min(xs[0], max(xs[-1], c.x))
    best_d, best_n, charts = 1e9, None, {}
    for j in faces:
        if not closed and j == n - 1:
            continue
        ch = _Chart(rings, j, (j + 1) % n)
        charts[j] = ch
        a_, b_, _ = ch.edge(xc)
        ab_ = b_ - a_
        tv = max(0., min(1., (c - a_).dot(ab_) / max(ab_.length_squared, 1e-12)))
        d_ = (a_.lerp(b_, tv) - c).length
        if d_ < best_d:
            best_d = d_
            best_n = ch.normal(xc, tv)
    if best_n is None or best_d > reach + .25 * s:
        return 0
    valid = {j for j, ch in charts.items() if ch.normal(xc, .5).dot(best_n) > .85}
    for j in sorted(valid):
        ch = charts[j]
        if (ch.at((xa + xb) / 2, .5) - c).length > reach + ch.width((xa + xb) / 2) + 1e-6:
            continue
        lo_edge = ((j - 1) % n) not in valid
        hi_edge = ((j + 1) % n) not in valid
        eg = sp['edge_gap']

        def _emit_region(xa_r, xb_r, pred):
            nonlocal laid
            if xa_r - xb_r < .015:
                return
            st_r = max(3, int(math.ceil((xa_r - xb_r) / (.025 * s))))

            def fn_r(x, v, ch=ch, lo_edge=lo_edge, hi_edge=hi_edge, pred=pred):
                w_ = max(ch.width(x), 1e-6)
                if lo_edge and v < eg / w_:
                    return False
                if hi_edge and v > 1. - eg / w_:
                    return False
                if not pred(x, v, ch):
                    return False
                p = ch.at(x, v)
                if any(z(p) for z in zones):
                    return False
                for o in others:
                    ohl, ohv = (o[4], o[5]) if len(o) > 5 else (o[1], o[2])
                    dx, dv = _flat(ch, x, v, Vector(o[0]))
                    if dx < ohl + .04 * s and dv < ohv + .04 * s:
                        return False
                return True

            strips, live = [], {}
            for q in range(st_r + 1):
                x = xa_r - (xa_r - xb_r) * q / st_r
                runs = _v_runs(ch, x, fn_r)
                nxt = {}
                for va, vb in runs:
                    k = next((k for k, (pa, pb) in live.items() if pa <= vb and va <= pb and k not in nxt), None)
                    if k is None:
                        k = len(strips)
                        strips.append([])
                    strips[k].append((x, va, vb))
                    nxt[k] = (va, vb)
                live = nxt
            pieces = []
            for st in strips:
                cur = []
                for x, va, vb in st:
                    if (vb - va) * ch.width(x) < .02 * s or (cur and not (cur[-1][0][1] < vb and va < cur[-1][1][1])):
                        pieces.append(cur)
                        cur = []
                    if (vb - va) * ch.width(x) >= .02 * s:
                        cur.append(((x, va), (x, vb)))
                pieces.append(cur)
            for rows in pieces:
                if len(rows) < 2:
                    continue
                body, lip = ([], []), ([], [])
                _lame_mesh(ch, rows, sp, body, lip, studs, True)
                save('siron', body)
                save('sworn', lip)
                laid += 1

        if solid:
            _emit_region(xa, xb, inside)
        else:
            # issue 3155 run 4: lay a rectangular coaming as four crisp convex frame bars (fore, aft, and two side
            # bars overlapping the fore/aft corners outside the hole) instead of one jump-discontinuous sweep across
            # the hole, closing the corner notches on hatches, vents and lamps
            lap_c = .008 * s
            _emit_region(min(c.x + ox, xs[0]), max(c.x + ix, xs[-1]),
                         lambda x, v, ch_: _flat(ch_, x, v, c)[0] < ox and _flat(ch_, x, v, c)[1] < ov)
            _emit_region(min(c.x - ix, xs[0]), max(c.x - ox, xs[-1]),
                         lambda x, v, ch_: _flat(ch_, x, v, c)[0] < ox and _flat(ch_, x, v, c)[1] < ov)
            _emit_region(min(c.x + ix + lap_c, xs[0]), max(c.x - ix - lap_c, xs[-1]),
                         lambda x, v, ch_: _flat(ch_, x, v, c)[0] < ix + lap_c and iv <= _flat(ch_, x, v, c)[1] < ov)
    return laid


def bronze_ring(centre, normal, r_in, r_out, height, n=24, sink=.02, up=None, reach=None):
    """a flat foundry-bronze bezel ring (sbronze) seated on a face: a bevelled annulus round a port or a spire root. With
    up and reach, only the arcs that stay within reach of the centre along up are kept (a port between two lips gets its
    fore and aft arcs, the lips take the rest)."""
    c = Vector(centre); nn = Vector(normal).normalized()
    u = Vector(up).normalized() if up is not None else nn.orthogonal().normalized()
    w = nn.cross(u)
    prof = [(r_in, -sink), (r_in, height * .7), (r_in + (r_out - r_in) * .25, height), (r_out - (r_out - r_in) * .2, height),
            (r_out, height * .5), (r_out, -sink)]
    P = len(prof)
    if reach is None:
        arcs = [[2 * math.pi * i / n for i in range(n + 1)]]
    else:
        lim = math.asin(min(1., reach / r_out))
        k = max(2, int(n * lim / math.pi))
        arcs = [[-lim + 2 * lim * i / k + off for i in range(k + 1)] for off in (math.pi / 2, -math.pi / 2)]
    V, F = [], []
    for arc in arcs:
        o = len(V)
        for a in arc:
            d = u * math.cos(a) + w * math.sin(a)
            for r, h in prof:
                V.append(tuple(c + d * r + nn * h))
        for i in range(len(arc) - 1):
            a, b = o + i * P, o + (i + 1) * P
            for q in range(P):
                F.append((a + q, a + (q + 1) % P, b + (q + 1) % P, b + q))
        if reach is not None:
            F.append(tuple(o + q for q in range(P)))
            F.append(tuple(o + (len(arc) - 1) * P + q for q in reversed(range(P))))
    return V, F


MATS['sbronze'] = ((0.11, 0.072, 0.038), 0)   # Direction A: dark foundry bronze, weapon collars and spire roots only
SUBPARTS['lame'] = ['slab', 'lip', 'rivet']
SUBPARTS['band'] = ['saddle', 'band', 'rivet']


def finish_exterior(kit):
    """R548 (issue 2910): seat the Sunward warm identity crest, flank windows, and signature ship trim."""
    from importlib.util import module_from_spec, spec_from_file_location

    spec = spec_from_file_location('sunward_warm_shell', os.path.join(os.path.dirname(__file__), 'warm_shell.py'))
    shell = module_from_spec(spec)
    spec.loader.exec_module(shell)
    shell.dress(kit)
