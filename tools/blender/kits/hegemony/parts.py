# Hegemony Navy (`hegemony`) part shapes (issue 759, the Dominion dreadnought build sheet hegemony_H10; RULEBOOK 4.5: every
# faction its own kit, only the invisible plumbing in tools/blender/kits/shared/geom.py is shared).
# The faction sheet (docs/playbooks/factions.md, Hegemony Navy): "a pale wedge with a line of blue light"; machined, modular,
# horizontal; flush panels, straight seams, repeated modules; the same parts repeated at different sizes across the fleet;
# guns in low armoured mounts sunk into the shoulder armour, short thick barrels, never tall round turrets with long thin
# barrels (R185 (4): "The hegemony guns look weird and almost cartoonish"); the ion weapon a recessed emitter trench in a blunt
# bow face, never prongs (R183 (1)); engines a flat row of rectangular blue-white nozzles; never rust, asymmetry, ornament or
# warm light. Paint direction (contrib/muse/design/paint_direction_2026_11/hegemony.md, approved Nov 14): the even grid, two
# module sizes, the module band as structure, flush fasteners (no rivet lines). Lore (lore bible 3): the Registry's fleet,
# "rows of identical turrets", plasma weapons (light blue), ion tech reverse-engineered from the captured core Vyre, drone
# escorts, retro thrusters that make backing off cheap.
#   gun          (R221) built from the weapon it carries (data.js W, FAC_WNAMES.hegemony, godot/fx/fx_weapons.gd looks):
#                plasma lance turret (hturbo, the Heavy plasma lance, look 'plasma': slow fat bolts with a corona): a low
#                  wide armoured mount sunk in a shoulder pit: a flush ring, a faceted casemate housing with a sloped glacis,
#                  armoured cheeks and a capacitor bustle, two short thick containment barrels (accelerator coil rings,
#                  a vented muzzle shroud, a blue-lit bore)
#                picket laser turret (flak, Picket lasers, point defence): a small low eight-sided turret with a sensor eye
#                  and two short emitter tubes with lens tips, elevating high for craft
#   spinal       the ion cannon (ion, look 'ion'): an emitter trench recessed in the blunt bow face (R183 (1)): lined walls of
#                  stacked coil plates, an emitter block at the back with a blue lens, never a barrel or prongs
#   engine_bell  a rectangular nozzle (factions.md: a flat row of rectangular blue-white nozzles): a panelled housing sunk in
#                the engine block, a thick lip, inner walls tapering to a blue throat, guide vanes deep in the throat
#   antenna      the one low sensor fin (factions.md: one low sensor fin, not a tower): a swept armoured fin with sensor
#                windows and a lens strip; a machine (R226) and a sensor for the R240 test (clash.py SENSOR_KINDS)
#   bay          flush armoured drone doors (R232: a seam line only on the intact ship, opening in the break state)
#   latch        a module latch row: the four clamp heads that lock two hull modules together at a module band
#   hatch, hatchbox, vent, slit, thruster, module_panels: the Hegemony versions (flush rectangular hatches, a module housing,
#                louvres over a dark recess, blue-white window slits, rectangular retro and attitude nozzles, flush panels in an
#                even grid of two module sizes)
# Local frame of every part: +X forward (the aim, or the engine's thrust direction), +Y left, +Z up (the mount normal).
# Roles: 'mount' parts may sit into the hull; every other role must stay clear of it; 'turn' (turret guns, R219) turns.
# Materials: the Hegemony rows are this kit's own (MATS below; the ship file merges them into the sheet kit's table before it
# builds, so the shared tools/blender/build_sheets/kit.py is untouched), plus the shared dark.
import math
import os
import sys
from mathutils import Vector, Matrix

sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'shared')))
from geom import Part, P, D, frame, revolve, prism, octa, block, moved, ring_band, rod  # noqa: E402,F401
import geom  # noqa: E402


def load_identity():
    """Load trim beside this kit, independent of the recipe's module search path."""
    import importlib.util
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'identity.py')
    spec = importlib.util.spec_from_file_location('hegemony_identity', path)
    identity = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(identity)
    return identity


# R226: the part kinds that are machines (a machine never crosses a seam; it rides whole with one piece). The sensor fin is a
# machine (pack.md section 6: "turrets, launchers and the sensor fin are machines and ride whole with their module").
MACHINES = ('gun', 'engine', 'thruster', 'antenna', 'spinal', 'bow_launcher',
            'capbank', 'exchanger',   # issue 768: the Iron Mandate's canyon machinery rides whole with its module too
            'launcher')               # issue 3910: the bomb cassette (rocket_rack) is a launcher, and R226 names launchers machines

# The Hegemony colour zones (factions.md: pale grey, steel-blue trim, implant-blue light strips; paint direction hegemony.md
# section 2, the H10 samples: body #48505e over #141c2a, recessed #212b3b, trim #626d7d, implant blue #57b6e5 to #bdf1fd),
# in the sheet kit's format (rgb linear, emission strength). Schematic; the Hegemony paint stack finishes them later.
MATS = {
    'hgrey': ((0.085, 0.095, 0.118), 0),     # hull body modules (the big module plates)
    'hgrey2': ((0.036, 0.044, 0.060), 0),    # recessed fields, module bands' seams, pits and frames
    'hpanel': ((0.105, 0.118, 0.142), 0),    # the small module plates (the second module size)
    'hroof': ((0.085, 0.095, 0.118), 0),     # local machined turret register
    'htrim': ((0.125, 0.150, 0.195), 0),     # steel-blue trim: module bands, rails' edges, housings' rims
    'hmetal': ((0.17, 0.18, 0.20), 0),       # machined metal: barrels, coils, latch heads, vanes
    'hblue': ((0.30, 0.68, 1.0), 2.2),       # implant-blue light strips (the blue line; never warm light)
    'hlens': ((0.45, 0.80, 1.0), 2.6),       # weapon lenses and bores (plasma and ion: light blue)
    'hnozzle': ((0.62, 0.86, 1.0), 6.0),     # nozzle throat glow, blue-white
    'hlining': ((0.18, 0.40, 0.85), 1.2),    # nozzle inner walls, a dimmer blue so the dark lip reads
    'hwin': ((0.72, 0.88, 1.0), 1.4),        # blue-white windows
    'hinlay': ((0.22, 0.39, 0.62), 0),       # FS-hegemony (issue 2916): crisp anodized naval steel-blue trim inlay
    'hbevel': ((0.52, 0.58, 0.67), 0),       # FS-hegemony (issue 2916 R2): machined brushed-titanium bevel alloy
    'hgunmetal': ((0.055, 0.070, 0.095), 0), # FS-hegemony (issue 2916 R2): dark machined gunmetal-titanium structural base
    # insides (cutaway only; factions.md "Inside: white corridors, blue emergency light, racks of identical equipment")
    'hcorr': ((0.70, 0.73, 0.76), 0),        # white corridors and crew decks
    'hrack': ((0.30, 0.38, 0.48), 0),        # racks of identical equipment
    'hemerg': ((0.15, 0.40, 0.95), 0.6),     # blue emergency light strips
}
METALLIC = ('hmetal', 'htrim', 'hinlay', 'hbevel', 'hgunmetal')

SUBPARTS = {
    'engine': ['housing', 'lip', 'lining', 'throat', 'vane', 'band'],
    'gun': ['ring', 'housing', 'mantlet', 'barrel', 'coil', 'muzzle', 'bore'],
    'ion_trench': ['liner', 'coil', 'emitter', 'lens'],
    'antenna': ['root', 'fin', 'window', 'lens'],
    'bay': ['frame', 'door', 'seam'],
    'latch': ['base', 'clamp'],
    'hatch': ['rim', 'door', 'seam', 'grip'],
    'hatchbox': ['frame', 'lid', 'seam'],
    'vent': ['frame', 'slat'],
    'slit': ['frame', 'glass'],
    'thruster': ['block', 'nozzle'],
    'plate': ['panel', 'seam', 'module'],
    'hull': ['facet', 'step', 'chamfer'],
    'band': ['band', 'seam', 'strip'],
    'tier': ['face', 'roof', 'opening'],
    'rail': ['facet', 'step', 'strip'],
    'rib': ['rib'],
    # issue 768 (hegemony_IM5, the Iron Mandate): the canyon machinery
    'pipe': ['trunk', 'collar', 'flange', 'saddle'],
    'capbank': ['base', 'cell', 'cap', 'bus', 'strip'],
    'exchanger': ['base', 'housing', 'fin', 'frame', 'port'],
    # issue 1413 (hegemony_O2, the Convoy transport): a cargo module locked in the cargo well
    'container': ['frame', 'lid', 'seam', 'rib', 'clamp'],
    # issue 1413 (hegemony_O3, the Relay beacon): the oversized recessed relay lens
    'relay_lens': ['face', 'ring', 'lens', 'glow'],
    'bomb_tube': ['housing', 'frame', 'collar', 'bore', 'ring', 'back', 'warhead'],
    'bow_launcher': ['housing', 'frame', 'collar', 'liner', 'rail', 'ring', 'back', 'warhead'],
}


def detail_ok(kind, names):
    return geom.detail_ok(SUBPARTS, kind, names)


def _zrev(profile, n, phase=0.0, **kw):
    """a revolve about the local Z axis (a vertical solid of revolution): profile [(z, r)]"""
    return revolve(profile, n, axis='Z', phase=phase, **kw)


def _join(parts):
    V, F = [], []
    for v, f in parts:
        o = len(V); V.extend(v); F.extend(tuple(x + o for x in q) for q in f)
    return V, F


def _zblock(x0, x1, y0, y1, z0, z1, ch=0.0):
    """an axis box (x0..x1, y0..y1, z0..z1) with its top edges chamfered by ch"""
    hw = (y1 - y0) / 2; yo = (y1 + y0) / 2; hh = (z1 - z0) / 2; zo = (z1 + z0) / 2
    return block(x0, x1, hw, hh, ch, yo=yo, zo=zo)


def _poly_prism(pts, z0, z1, inset=0.0):
    """a vertical prism over a plan polygon pts [(x, y)] from z0 to z1; the top face shrunk by inset (a chamfer)"""
    n = len(pts)
    cx = sum(p[0] for p in pts) / n; cy = sum(p[1] for p in pts) / n
    top = []
    for (x, y) in pts:
        d = math.hypot(x - cx, y - cy) or 1.0
        k = max(0.0, 1 - inset / d)
        top.append((cx + (x - cx) * k, cy + (y - cy) * k))
    V = [(x, y, z0) for (x, y) in pts] + [(x, y, z1) for (x, y) in top]
    F = [tuple(range(n))[::-1], tuple(range(n, 2 * n))] + [(i, (i + 1) % n, n + (i + 1) % n, n + i) for i in range(n)]
    return V, F


# ---------------------------------------------------------------------------------------------------- the even panel grid
def panel_slab(bot, nrm, t, bevel=0.5, gap=0.0, sink=0.02):
    """one flush Hegemony panel on a hull face: bot = four corners on the surface (world), nrm = outward normal. A thin slab of
    thickness t with a machined chamfer on its top edges (bevel, a share of t); no rivets (paint direction: flush fasteners).
    sink: how far its base sits into the hull (issue 793: a craft passes a smaller one)."""
    bot = [Vector(q) for q in bot]; nrm = Vector(nrm); k = len(bot)
    mid = sum(bot, Vector()) / k
    top = []
    for q in bot:
        sh = (mid - q).normalized() * min(t * bevel * 2, (mid - q).length * 0.25)
        top.append(q + nrm * t + sh)
    base = [q - nrm * sink for q in bot]
    V = [tuple(q) for q in base + top]
    F = [tuple(range(k))[::-1], tuple(range(k, 2 * k))] + [(i, (i + 1) % k, k + (i + 1) % k, k + i) for i in range(k)]
    return V, F


def _machined_cell(facets, polygon, mesh, unit, gap, audit=None, *, solid=False, floors=None,
                   service_half_width=.030, line_returns=False):
    from surface_layout import EPS, area2, edges, finish, inset, intersect, probe, rect

    boundary = inset(polygon, gap)
    bevel = (.010 if solid else .021) * unit
    top = inset(boundary, bevel)
    active = [f for f in facets if area2(intersect(boundary, f.uv)) > EPS]
    if not active:
        return False
    # The chart's lift keeps a continuous lip through ordinary loft breaks.
    # Spend less of that lift on a steep return, where a full bevel would
    # fold back against the true face.
    alignment = min(f.normal.dot(f.up) for f in active)
    relief = min(1, (alignment / .97) ** 4)
    rise = (.0006 + .0108 * relief) * unit
    toe = (-.002 if solid else .0006) * unit
    radius = .012 * unit
    seats = inset(top, radius * 1.65)
    bolts = []
    # One seat on the front and one on the aft edge, on the same seam
    # register. Skip chipped-off slivers around a fitting or a roof corner.
    along = [(a, b) for a, b in edges(seats) if abs(a[0] - b[0]) < .001 * unit]
    for a, b in along:
        length = math.dist(a, b)
        if length < .16 * unit:
            continue
        x, y = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
        points = [probe(active, p) for p in rect(x - radius, x + radius, y - radius, y + radius)]
        # A fastener register stops before a tightly raked transition.
        # Counterbores belong on the panel face, not in the frame return.
        if all(p and p[1].dot(facets[0].up) > .8 for p in points):
            bolts.append((rect(x - radius, x + radius, y - radius, y + radius),
                          .0070 * unit * relief, .008 * unit))
    # A central milled access slot on full cells, clear of both seam fasteners.
    # Even a clipped cell that cannot carry one ends at the next grid seam.
    if seats:
        x = sum(p[0] for p in seats) / len(seats)
        y = sum(p[1] for p in seats) / len(seats)
        inner = inset(top, .043 * unit)
        for run, across in ((.097, service_half_width), (.053, .023), (.031, .015)):
            a, b = run * unit, across * unit
            pocket = rect(x - a, x + a, y - b, y + b)
            if area2(intersect(pocket, inner)) < area2(pocket) * .999:
                continue
            if all((p := probe(active, q)) and p[1].dot(facets[0].up) > .8 for q in pocket):
                bolts.append((pocket, .0081 * unit * relief, .013 * unit))
                break
    if floors is None or not bolts:
        return finish(active, boundary, top, rise, toe, bevel, mesh, solid=solid, recesses=bolts, audit=audit)

    # The dark liner is the actual floor of a well, not a decal or a second
    # face laid over the skin. Record the existing faces below the cap.
    _, faces = mesh
    first_face = len(faces)
    first_floor = len(floors)

    def keep_floor(facet, poly, normal, points):
        if audit is not None:
            audit(facet, poly, normal, points)
        n = facet.normal
        floor_cutoff = (rise - .001 * unit) * facet.up.dot(n)
        if (Vector(points[0]) - facet.xyz[0]).dot(n) < floor_cutoff:
            floors.append(len(faces) - 1)

    laid = finish(active, boundary, top, rise, toe, bevel, mesh, solid=solid, recesses=bolts, audit=keep_floor)
    if line_returns:
        well_faces = set(floors[first_floor:])
        low = {v for i in well_faces for v in faces[i]}
        # The return shares its bottom edge with a cut floor. The uncut
        # plate cap and its outside bevel share no edge with that floor.
        floors.extend(i for i in range(first_face, len(faces))
                      if i not in well_faces and sum(v in low for v in faces[i]) >= 2)
    return laid


def module_panels(rings, faces, pv=0.62, t_big=0.034, t_small=0.022, mats=('hgrey', 'hpanel'), keep=None,
                  small=None, closed=True, gap=0.03, unit=1.0, skin_mesh=None, *, audit=None, floor_faces=None,
                  service_half_width=.030, line_returns=False):
    """A single machined register per hull facet, bounded by the authored frames."""
    from itertools import pairwise
    from surface_layout import loft_facets, probe, rect

    n = len(rings[0])
    out = {m: ([], []) for m in mats}
    count = 0
    frame_stops = [r[0][0] for r in rings]
    stops = [frame_stops[0]]
    for a, b in pairwise(frame_stops):
        count_x = max(1, math.ceil(abs(b - a) / (pv * 1.45)))
        stops.extend(a + (b - a) * i / count_x for i in range(1, count_x + 1))
    # Keep authored frame stations. Adjacent facets use the same longitudinal
    # cuts, and the cross-face register does not reset when a chine widens.
    for j in faces:
        if not closed and j == n - 1:
            continue
        k = (j + 1) % n
        width = sum((Vector(r[k]) - Vector(r[j])).length for r in rings) / len(rings)
        if width < .06 * unit:
            continue
        facets = loft_facets(rings, j, width, skin_mesh)
        lanes = max(1, round(width / pv))
        for i, (a, b) in enumerate(pairwise(stops)):
            a, b = sorted((a, b))
            if b - a < .035 * unit:
                continue
            for row in range(lanes):
                c, d = width * row / lanes, width * (row + 1) / lanes
                # Smaller cells also salvage clear skin beside a fitting.
                def lay(a, b, c, d, mat, level=0):
                    polygon = rect(a, b, c, d)
                    if keep:
                        center = probe(facets, ((a + b) / 2, (c + d) / 2))
                        if center is None:
                            return 0
                        points = [probe(facets, q) for q in polygon]
                        reach = max(((p[0] - center[0]).length for p in points if p), default=0)
                        if keep(center[0], (reach + .012 * unit) / .6):
                            if level >= 2 or min(b - a, d - c) < .11 * unit:
                                return 0
                            u, v = (a + b) / 2, (c + d) / 2
                            return sum(lay(x, y, w, z, mat, level + 1)
                                       for x, y in ((a, u), (u, b)) for w, z in ((c, v), (v, d)))
                    return _machined_cell(facets, polygon, out[mat], unit, min(gap, .010 * unit), audit,
                                          floors=floor_faces.setdefault(mat, []) if floor_faces is not None else None,
                                          service_half_width=service_half_width, line_returns=line_returns)

                minor = mats[-1]
                if small is not None and small(i, row, lanes):
                    u, v = (a + b) / 2, (c + d) / 2
                    count += sum(lay(x, y, w, z, minor)
                                 for x, y in ((a, u), (u, b)) for w, z in ((c, v), (v, d)))
                else:
                    count += lay(a, b, c, d, minor if (i + min(row, lanes - 1 - row)) % 4 == 3 else mats[0])
    return out, count


def finish_wells(obj, floors, liner):
    """Assign the well finish to the recorded faces without splitting the mesh."""
    if floors:
        slot = len(obj.data.materials)
        obj.data.materials.append(liner)
        for index in floors:
            obj.data.polygons[index].material_index = slot


def _roof_cells(outline, z, size, fitting=None, *, audit=None):
    """Register rectangular tooling in the turret frame, never the ship frame."""
    from itertools import pairwise
    from surface_layout import grid, intersect, planar_facets, rect

    mesh = ([], [])
    facets = planar_facets(outline, z)
    xs = grid(min(p[0] for p in outline), max(p[0] for p in outline), .23 * size)
    ys = grid(min(p[1] for p in outline), max(p[1] for p in outline), .22 * size)
    if fitting:
        x0, x1, y0, y1 = fitting
        xs = sorted(set(xs + [x0, x1]))
        ys = sorted(set(ys + [y0, y1]))
    for a, b in pairwise(xs):
        for c, d in pairwise(ys):
            if fitting and x0 <= a and b <= x1 and y0 <= c and d <= y1:
                continue
            cell = intersect(rect(a, b, c, d), outline)
            _machined_cell(facets, cell, mesh, size, .007 * size, audit, solid=True)
    return mesh


# ---------------------------------------------------------------------------------------------------- engine
ENGINE_WHAT = 'engine, rectangular nozzle %.1f across'


def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.55, rings=3, nose='flat', w=None, h=None,
                seg=None, craft=False, cells=3, vane_start=0.62):
    """the Hegemony engine (factions.md: a flat row of rectangular blue-white nozzles); exhaust leaves along -X; origin at the
    centre of the nozzle's exit plane. w, h: the mouth's width and height (local Y and Z). The mouth is a rounded rectangle
    (its corners eased so the exit rim reads all round, the export's open-bell test, check_export.py) with a thick machined
    lip; inner walls taper in to a recessed throat plate glowing blue-white, three guide vanes deep in the throat; behind it a
    panelled housing sunk in the engine block (the mount) with two trim bands. fit radius: the rim's mean radius.
    vane_start: the fraction of the throat depth where the flow-straightening vanes start, always behind the open rim.
    craft=True (issue 793): a squadron craft's drive instead, craft_drive below (the sheet kit's K.engine passes it through kw)."""
    if craft:
        return craft_drive(w or 2 * r_exit, h or r_exit, body_len, depth=bell_len, cells=cells)
    p = Part('engine')
    w = w or 2 * r_exit * 0.85; h = h or 2 * r_exit * 1.15
    depth = bell_len or max(w, h) * 0.75

    def rrect(hw, hh, rc, k=8):
        """a rounded rectangle (y, z) loop, corners of radius rc, k points a corner, starting at +Y +Z"""
        corners = []
        for cy, cz, a0 in ((hw - rc, hh - rc, 0.0), (-hw + rc, hh - rc, 90.0), (-hw + rc, -hh + rc, 180.0), (hw - rc, -hh + rc, 270.0)):
            corners.append([(cy + rc * math.cos(math.radians(a0 + 90.0 * i / (k - 1))), cz + rc * math.sin(math.radians(a0 + 90.0 * i / (k - 1)))) for i in range(k)])
        pts = []
        for c, arc in enumerate(corners):
            pts.extend(arc)
            a, b = arc[-1], corners[(c + 1) % 4][0]
            for j in range(1, 4):   # points along each straight edge, so the rim reads all round (the export's open-bell test)
                pts.append((a[0] + (b[0] - a[0]) * j / 4, a[1] + (b[1] - a[1]) * j / 4))
        return pts

    def loop_prism(secs):
        """a loft through rounded-rectangle loops [(x, [(y, z)])], open at both ends"""
        V, F = [], []
        m = len(secs[0][1])
        for x, lp in secs:
            V.extend((x, y, z) for (y, z) in lp)
        for j in range(len(secs) - 1):
            for i in range(m):
                a, b = j * m + i, j * m + (i + 1) % m
                F.append((a, b, b + m, a + m))
        return V, F
    hw, hh = w / 2, h / 2
    rc = min(hw, hh) * 0.42
    t = max(0.06, min(hw, hh) * 0.16)
    # the lip: a thick machined frame round the mouth, from the exit plane forward
    outer = rrect(hw + t, hh + t, rc + t); inner = rrect(hw, hh, rc)
    V1, F1 = loop_prism([(0.0, outer), (t * 1.6, outer)])
    V2, F2 = loop_prism([(0.0, inner), (t * 1.6, inner)])
    m = len(outer)
    V = V1 + V2; F = F1 + [tuple(x + len(V1) for x in f[::-1]) for f in F2]
    for i in range(m):   # the front face of the lip, outer loop to inner loop
        F.append((i + len(V1), (i + 1) % m + len(V1), (i + 1) % m, i))
    p.add('lip', 'body', 'htrim', (V, F))
    # the inner walls: tapering in from the mouth to the throat (the lining glows a dim blue so the dark lip reads)
    xt = depth
    tw = rrect(hw * throat + 0.02, hh * throat + 0.02, rc * throat)
    p.add('lining', 'body', 'hlining', loop_prism([(0.0, rrect(hw * 0.995, hh * 0.995, rc)), (xt, tw)]))
    # the throat plate, recessed at the back, and the guide vanes just ahead of it (all upstream of the exit plane)
    tp = rrect(hw * throat, hh * throat, rc * throat)
    V = [(xt + 0.01, y, z) for (y, z) in tp] + [(xt + 0.01, 0.0, 0.0)]
    F = [(len(tp), (i + 1) % len(tp), i) for i in range(len(tp))]
    p.add('throat', 'body', 'hnozzle', (V, F))
    for k in range(3):
        z = (k - 1) * hh * throat * 0.55
        p.add('vane%d' % k, 'body', 'hmetal', _zblock(xt * vane_start, xt * 0.97, -hw * throat * 0.98, hw * throat * 0.98, z - 0.018, z + 0.018))
    # the housing: the nozzle pod. A sleeve of four armoured walls round the lining from the lip back to the throat, a solid
    # block behind the throat that seats on the rail's end (the mount), two trim rings round it, machined side panels (R224)
    bh, bz = hw + t * 1.25, hh + t * 1.25
    x0s = t * 1.5
    for (y0, y1, z0, z1) in ((-bh, bh, hh + t * 0.2, bz), (-bh, bh, -bz, -hh - t * 0.2), (hw + t * 0.2, bh, -bz, bz), (-bh, -hw - t * 0.2, -bz, bz)):
        p.add('housing', 'mount', 'hgrey2', _zblock(x0s, xt + 0.02, y0, y1, z0, z1))
    p.add('housingback', 'mount', 'hgrey2', _zblock(xt + 0.02, body_len, -bh, bh, -bz, bz, ch=t * 0.5))
    # the trim bands are rings round the sleeve, open in the middle (R262, issue 780: as solid blocks their aft face closed the
    # nozzle mouth just inside the lip, so the throat and the vanes were never seen): each band is four bars round the walls,
    # their inner edge on the walls' inner face, so the mouth, the lining and the throat stay open
    ow, oz = bh + 0.035, bz + 0.035; iw, iz = hw + t * 0.2, hh + t * 0.2
    for k, xb in enumerate((x0s + 0.06, max(x0s + 0.3, body_len - 0.35))):
        p.add('band%d' % k, 'mount', 'htrim', _zblock(xb, xb + 0.12, -ow, ow, iz, oz, ch=0.03))
        p.add('band%d' % k, 'mount', 'htrim', _zblock(xb, xb + 0.12, -ow, ow, -oz, -iz))
        p.add('band%d' % k, 'mount', 'htrim', _zblock(xb, xb + 0.12, iw, ow, -iz, iz))
        p.add('band%d' % k, 'mount', 'htrim', _zblock(xb, xb + 0.12, -ow, -iw, -iz, iz))
    # R540: the straight seams are cut into the housing's hgrey2 finish.
    # The sleeve and its structural bands stay, but not the surface appliques.
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=0.55 * (hw + hh), front=P((t * 1.2 + body_len, 0, 0)),
                 body_r=max(bh, bz), w=w, h=h, rectangular_exit=True,
                 shape='rect', width=w, height=h, aspect=w / max(h, 1e-6),
                 recess=depth * 0.62, inner_r=min(hw, hh) * throat)
    return p


# ---------------------------------------------------------------------------------------------------- guns
# R221 (Ryan, Nov 12: weapons "more unique per factions and fit the actual weapons they use per lore Bible and faction rules").
# Every Hegemony weapon is built from what it is: data.js W and FAC_WNAMES.hegemony (laser, turbo and hturbo carry the plasma
# trait, FAC_WTRAIT), the battle look in godot/fx/fx_weapons.gd (hturbo 'plasma': slow fat churning bolts with a corona; ion
# 'ion': a beam with crawling arcs; flak: Hegemony picket lasers), the lore bible 3.8 (Heavy plasma lance, light blue; Ion
# cannon; Picket lasers) and the faction sheet (low armoured mounts sunk into the shoulder armour, short thick barrels, R185 (4);
# the ion weapon a recessed emitter trench in a blunt bow face, R183 (1)).
WEAPONS = {
    'hturbo': dict(
        name='Heavy plasma lance', rules='data.js hturbo: 3 shots, 9 damage, range 6 (k battery); FAC_WTRAIT plasma',
        lore='Lore 3.8: the Heavy plasma lance (light blue). Battle look: plasma (slow fat churning bolts with a corona, splashing slag).',
        design=('A low wide armoured mount sunk in a shoulder pit (never a tall round turret with long thin barrels, R185 (4)): '
                'a flush ring, a faceted housing with a sloped glacis and armoured cheeks, a capacitor bustle with a blue charge '
                'strip, and two short thick containment barrels: a heavy breech sleeve, accelerator coil rings along the barrel '
                '(the plasma is held and pushed by fields), a vented muzzle shroud and a blue-lit bore.')),
    'ion': dict(
        name='Ion cannon', rules='data.js ion: 1 shot, 12 damage, range 6 (k lance), ion 2.7 (strips shields)',
        lore='Lore 3.1 and 1.4: ion tech reverse-engineered from the captured core Vyre; ion cannons strip shields. Battle look: ion (a beam with crawling arcs, a blue static wash).',
        design=('An emitter trench recessed in the blunt bow face (R183 (1): never a barrel or prongs on the nose): armoured '
                'walls lined with stacked field coil plates, an emitter block at the back of the trench with a blue lens where '
                'the beam forms, feed conduits along its floor.')),
    'turbo': dict(
        name='Plasma lance', rules='data.js turbo: 2 shots, 9 damage, range 5 (k battery); FAC_WTRAIT plasma',
        lore='Lore 3.8: the Plasma lance. Battle look: plasma (slow fat bolts with a corona), as the heavy lance.',
        design=('The heavy lance\'s mount at a smaller size (factions.md: the same parts repeated at different sizes): a low wide '
                'faceted housing with a sloped glacis, armoured cheeks, a capacitor bustle with a blue charge strip, two short thick '
                'containment barrels with coil rings, vented shrouds and blue-lit bores. Issue 768 (hegemony_IM5): on the midships '
                'bridge, turning all round (slot T).')),
    'flak': dict(
        name='Picket lasers', rules='data.js flak: 3 shots, 3 damage, range 2, point defence (vs squadrons x3)',
        lore='Lore 3.8: Picket lasers. Battle look: flak (airbursts in the Hegemony style).',
        design=('A small low eight-sided turret on a flush ring, a sensor eye in its face, two short emitter tubes with lens '
                'tips and cooling collars, elevating high (to 60) for craft. Twin: two emitters.')),
    'laser': dict(
        name='Plasma cannon', rules='data.js laser: 2 shots, 7 damage, range 4 (k battery); FAC_WNAMES hegemony laser = Plasma cannon',
        lore='Lore 3.8: the Navy escorts\' forward plasma cannon. Battle look: plasma, as the lances, smaller.',
        design=('Issue 1412 (the Picket, hegemony_H7): a low casemate set INTO the blunt bow face, never on the deck edge and never '
                'the ion trench: a lined recess with a trim frame round its mouth, an armoured mantlet on its back wall, two short '
                'thick containment barrels side by side (the lance barrel: breech sleeve, coil rings, vented shroud, blue-lit bore) '
                'that barely clear the face. Fixed forward (slot F).')),
    'torp': dict(
        name='Module torpedo', rules='data.js torp: 1 shot, 42 damage, range 6 (k torp); FAC_WNAMES hegemony torp = Module torpedo',
        lore='Issue 1988 / 1943 (HT-C): Meridian destroyers carry cold-launched modular torpedoes in recessed armored bow silos.',
        design=('Twin chamfered-octagonal modular bow silos recessed into the blunt bow face cheeks flanking the ion trench: '
                'gunmetal embedded armored sleeve, proud brushed-titanium chamfered muzzle crown, anodized steel-blue collar band, '
                'four machined face locking clamps and interior diagonal launch guide rails, recessed implant-blue arming ring, '
                'and the next pyramidal HT-C warhead nose seated deep behind the launch-tail clearance. Fixed forward (slot F).')),
}


def _coil_barrel(p, tag, x0, L, cal, E, seg=12, coils=4):
    """one Hegemony containment barrel along +X from x0 under the frame E: a heavy breech sleeve, a thick barrel with accelerator
    coil rings, a vented muzzle shroud (eight-sided), a dark bore with a blue-lit lens deep in it. Returns the muzzle point."""
    xb = x0 + L * 0.3
    p.add('%sbreech' % tag, 'body', 'hgrey2', moved(revolve([(x0, cal * 1.7), (xb, cal * 1.7), (xb + cal * 0.4, cal * 1.25), (xb + cal * 0.4, 0.001)],
                                                           8, cap0=True, phase=math.pi / 8), E))
    xe = x0 + L
    xs = xe - cal * 2.2
    p.add('%sbarrel' % tag, 'body', 'hmetal', moved(revolve([(xb, cal * 1.08), (xs, cal * 1.0)], seg, phase=math.pi / seg), E))
    for i in range(coils):
        x = xb + cal * 0.7 + (xs - xb - cal * 1.3) * i / max(1, coils - 1)
        p.add('%scoil%d' % (tag, i), 'body', 'htrim', moved(ring_band(x, cal * 1.04, cal * 0.42, cal * 0.3, seg), E))
        p.add('%scoilglow%d' % (tag, i), 'body', 'hlens', moved(ring_band(x + cal * 0.3, cal * 1.03, cal * 0.08, cal * 0.12, seg), E))
    # the muzzle shroud: eight-sided, vented (four dark slots), its mouth a squared ring
    p.add('%smuzzle' % tag, 'body', 'hgrey2', moved(revolve([(xs, cal * 1.32), (xe - cal * 0.15, cal * 1.32), (xe, cal * 1.2), (xe, cal * 0.66),
                                                            (xs + cal * 0.4, cal * 0.66)], 8, closed=True, phase=math.pi / 8), E))
    for k in range(4):
        a = math.pi / 4 + k * math.pi / 2
        c, s_ = math.cos(a), math.sin(a)
        p.add('%svent%d' % (tag, k), 'body', 'dark', moved(block(xs + cal * 0.6, xe - cal * 0.6, cal * 0.12, cal * 0.06, 0,
                                                                 yo=c * cal * 1.3, zo=s_ * cal * 1.3), E))
    p.add('%sbore' % tag, 'body', 'dark', moved(revolve([(xs + cal * 0.42, 0.001), (xs + cal * 0.42, cal * 0.67)], 12), E))
    p.add('%slens' % tag, 'body', 'hlens', moved(revolve([(xs + cal * 0.5, cal * 0.5), (xs + cal * 0.56, 0.001)], 12, cap0=True), E))
    return Vector((xe, 0, 0))


def _lance_turret(p, barrels, cal, blen, s, pitch, variant):
    """the heavy plasma lance (data.js hturbo): a low wide armoured mount sunk in a shoulder pit. Local +Z up, +X the rest aim."""
    rr = 0.74 * s
    p.add('ring', 'mount', 'hgrey2', _zrev([(-0.3 * s, rr * 1.04), (0.06 * s, rr * 1.04), (0.06 * s, rr * 0.94), (0.08 * s, rr * 0.9),
                                           (0.08 * s, 0.001)], 16, cap0=True, phase=math.pi / 16))
    p.add('ringband', 'mount', 'htrim', _zrev([(-0.02 * s, rr * 1.03), (-0.02 * s, rr * 1.08), (0.05 * s, rr * 1.08), (0.05 * s, rr * 1.03)], 16, closed=True,
                                             phase=math.pi / 16))
    z0 = 0.08 * s
    # the housing: a faceted casemate in plan (eight sides, longer than wide), the glacis sloping up from the front, a flat roof
    L, W, H = 0.72 * s, 0.62 * s, 0.34 * s
    plan = [(L, W * 0.55), (L * 0.55, W), (-L * 0.6, W), (-L, W * 0.7), (-L, -W * 0.7), (-L * 0.6, -W), (L * 0.55, -W), (L, -W * 0.55)]
    V, F = _poly_prism(plan, z0, z0 + H, inset=0.0)
    # Draw back the whole forward half so the roof and glacis meet at one
    # convex boundary. No oversized band intersects the sloping front.
    roof_plan = [(x * .59 if x > 0 else x, y) for x, y in plan]
    V[len(plan):] = [(x, y, z0 + H) for x, y in roof_plan]
    p.add('housing', 'body', 'hroof', (V, F))
    # the armoured cheeks: a thicker plate on each side, chamfered, its top edge a step below the roof
    for sg in (1, -1):
        p.add('cheek%d' % (sg > 0), 'body', 'hpanel', _zblock(-L * 0.62, L * 0.5, sg * W * 0.86 if sg > 0 else -W * 1.08, W * 1.08 if sg > 0 else -W * 0.86,
                                                             z0 + 0.03 * s, z0 + H * 0.8, ch=0.02 * s))
    # Stop the local roof register at the sight and at the glacis edge.
    p.add('roofregister', 'body', 'hroof', _roof_cells(
        roof_plan, z0 + H, s, (-L * .56, -L * .23, W * .34, W * .64)))
    p.add('sight', 'body', 'hgrey2', _zblock(-L * 0.55, -L * 0.25, W * 0.35, W * 0.62, z0 + H, z0 + H + 0.1 * s, ch=0.02 * s))
    p.add('sightlens', 'body', 'hlens', _zblock(-L * 0.25, -L * 0.24, W * 0.4, W * 0.57, z0 + H + 0.03 * s, z0 + H + 0.08 * s))
    # the capacitor bustle: stacked plates behind the housing with a blue charge strip between them
    for k in range(3):
        x = -L - 0.06 * s - k * 0.09 * s
        p.add('bustle%d' % k, 'body', 'hgrey2', _zblock(x - 0.06 * s, x, -W * 0.62, W * 0.62, z0 + 0.04 * s, z0 + H * 0.78, ch=0.015 * s))
    p.add('bustlecap', 'body', 'hgrey', _zblock(-L - 0.33 * s, -L - 0.26 * s, -W * 0.66, W * 0.66, z0 + 0.04 * s, z0 + H * 0.82, ch=0.02 * s))
    p.add('bustleglow', 'body', 'hblue', _zblock(-L - 0.27 * s, -L - 0.02 * s, -W * 0.55, W * 0.55, z0 + H * 0.5, z0 + H * 0.56))
    # the mantlet: a deep armoured block set in the glacis slot, carrying the barrels; it elevates about the trunnion
    trunnion = Vector((L * 0.5, 0, z0 + H * 0.48))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    gap = cal * 3.5
    mw = gap / 2 + cal * 1.9
    p.add('mantlet', 'body', 'hgrey2', moved(block(-0.18 * s, 0.14 * s, mw, H * 0.3, 0.03 * s), E))
    p.add('mantletface', 'body', 'htrim', moved(block(0.12 * s, 0.16 * s, mw * 0.92, H * 0.24, 0.02 * s), E))
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * gap
        T = E @ Matrix.Translation((0, off, 0))
        mz = _coil_barrel(p, 'b%d_' % i, 0.1 * s, blen, cal, T)
        muzzles.append(P(T @ mz))
    reach = trunnion.x + 0.1 * s + blen
    return trunnion, muzzles, reach, max(rr * 1.08, math.hypot(L + 0.33 * s, W)), E


def _picket(p, barrels, cal, blen, s, pitch, variant):
    """the picket lasers (data.js flak): a small low eight-sided turret, a sensor eye, two short emitter tubes"""
    rr = 0.42 * s
    p.add('ring', 'mount', 'hgrey2', _zrev([(-0.22 * s, rr * 1.06), (0.07 * s, rr * 1.06), (0.07 * s, rr * 0.95), (0.09 * s, rr * 0.9),
                                           (0.09 * s, 0.001)], 16, cap0=True, phase=math.pi / 16))
    p.add('ringband', 'mount', 'htrim', _zrev([(-0.01 * s, rr * 1.05), (-0.01 * s, rr * 1.1), (0.05 * s, rr * 1.1), (0.05 * s, rr * 1.05)], 16, closed=True))
    z0 = 0.09 * s
    R = rr * 0.92
    p.add('housing', 'body', 'hgrey', _zrev([(z0, R), (z0 + 0.16 * s, R), (z0 + 0.24 * s, R * 0.78), (z0 + 0.24 * s, 0.001)], 8, phase=math.pi / 8))
    p.add('housingseam', 'body', 'hgrey2', _zrev([(z0 + 0.07 * s, R * 0.995), (z0 + 0.07 * s, R * 1.03), (z0 + 0.1 * s, R * 1.03), (z0 + 0.1 * s, R * 0.995)],
                                                 8, closed=True, phase=math.pi / 8))
    p.add('roofplate', 'body', 'hroof', _zrev([(z0 + 0.235 * s, R * 0.55), (z0 + 0.27 * s, R * 0.5), (z0 + 0.27 * s, 0.001)], 8, phase=math.pi / 8))
    outline = [(R * .5 * math.cos((i + .5) * math.pi / 4), R * .5 * math.sin((i + .5) * math.pi / 4))
               for i in range(8)]
    p.add('roofregister', 'body', 'hroof', _roof_cells(outline, z0 + .27 * s, .62 * s))
    zc = z0 + 0.13 * s
    trunnion = Vector((R * 0.55, 0, zc))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    gap = cal * 3.0
    p.add('mantlet', 'body', 'hgrey2', moved(block(-0.1 * s, 0.1 * s, gap / 2 + cal * 1.4, 0.07 * s, 0.02 * s), E))
    p.add('eye', 'body', 'hlens', moved(block(0.1 * s, 0.11 * s, cal * 0.8, cal * 0.8, 0, zo=0.05 * s), E))
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * gap
        T = E @ Matrix.Translation((0, off, 0))
        x0 = 0.08 * s; xe = x0 + blen
        p.add('b%d_barrel' % i, 'body', 'hmetal', moved(revolve([(x0, cal * 1.0), (xe - cal * 0.8, cal * 0.9)], 10), T))
        p.add('b%d_coil' % i, 'body', 'htrim', moved(ring_band(x0 + blen * 0.35, cal * 0.98, cal * 0.5, cal * 0.25, 10), T))
        p.add('b%d_muzzle' % i, 'body', 'hgrey2', moved(revolve([(xe - cal * 0.8, cal * 1.25), (xe, cal * 1.25), (xe, cal * 0.55), (xe - cal * 0.5, cal * 0.55)],
                                                                10, closed=True), T))
        p.add('b%d_bore' % i, 'body', 'dark', moved(revolve([(xe - cal * 0.5, 0.001), (xe - cal * 0.5, cal * 0.56)], 10), T))
        p.add('b%d_lens' % i, 'body', 'hlens', moved(revolve([(xe - cal * 0.45, cal * 0.45), (xe - cal * 0.42, 0.001)], 10, cap0=True), T))
        muzzles.append(P(T @ Vector((xe, 0, 0))))
    return trunnion, muzzles, trunnion.x + 0.08 * s + blen, rr * 1.1, E


def casemate(depth, w=0.8, h=0.34, barrels=2, cal=0.085, out=0.07, coils=3):
    """the bow casemate (data.js laser, slot F; issue 1412, the Picket): a fixed twin plasma cannon recessed in the bow face.
    Origin at the casemate's back wall on the axis, +X forward out of the bow face, +Z up; depth is the back wall's distance to
    the bow face; w, h the mouth (local Y and Z). The liners line the hull's recess (mounts), a mantlet stands on the back wall,
    the barrels run from the mantlet to `out` past the face, a trim frame rings the mouth. The pivot sits at the mouth so the
    fit check's arc rays leave clear of the face."""
    p = Part('gun')
    hw, hh = w / 2, h / 2
    lt = 0.04
    p.add('housing_top', 'mount', 'hgrey2', _zblock(0.0, depth, -hw, hw, hh - lt, hh + 0.01))
    p.add('housing_bottom', 'mount', 'hgrey2', _zblock(0.0, depth, -hw, hw, -hh - 0.01, -hh + lt))
    for sg in (1, -1):
        p.add('housing_side%d' % (sg > 0), 'mount', 'hgrey2', _zblock(0.0, depth, sg * (hw - lt) if sg > 0 else -hw - 0.01, hw + 0.01 if sg > 0 else -(hw - lt),
                                                                      -hh, hh))
    # the mouth's trim frame, proud of the face, and two armour ribs across the recess roof
    fr = 0.035
    p.add('ring_t', 'mount', 'htrim', _zblock(depth - 0.01, depth + 0.025, -hw - fr, hw + fr, hh, hh + fr))
    p.add('ring_b', 'mount', 'htrim', _zblock(depth - 0.01, depth + 0.025, -hw - fr, hw + fr, -hh - fr, -hh))
    for sg in (1, -1):
        p.add('ring_s%d' % (sg > 0), 'mount', 'htrim', _zblock(depth - 0.01, depth + 0.025, sg * hw if sg > 0 else -hw - fr, hw + fr if sg > 0 else -hw, -hh, hh))
    # the mantlet: a deep machined block on the back wall, a trim face where the barrels leave it, a blue charge strip under them
    mx = depth * 0.3
    p.add('mantlet', 'mount', 'hgrey', _zblock(-0.01, mx, -hw + lt, hw - lt, -hh + lt, hh - lt, ch=0.03))
    p.add('mantletface', 'body', 'htrim', _zblock(mx - 0.005, mx + 0.02, -hw * 0.8, hw * 0.8, -hh * 0.7, hh * 0.7))
    p.add('mantletglow', 'body', 'hblue', _zblock(mx + 0.02, mx + 0.03, -hw * 0.55, hw * 0.55, -hh * 0.62, -hh * 0.5))
    gap = min(cal * 3.6, hw * 0.95)
    muzzles = []
    blen = depth - mx + out
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * gap
        T = Matrix.Translation((0, off, 0))
        mz = _coil_barrel(p, 'b%d_' % i, mx, blen, cal, T, coils=coils)
        muzzles.append(P(T @ mz))
    p.fit = dict(pivot=P((depth + 0.05, 0, 0)), trunnion=P((mx, 0, 0)), muzzles=muzzles, reach=out + 0.05, aim=D((1, 0, 0)), up=D((0, 0, 1)),
                 mount='fixed', radius=max(hw, hh), bore=cal * 0.67)
    return p


# issue 768: the Plasma lance (data.js turbo, 2 shots) is the same lance turret at a smaller size (factions.md: the same parts
# repeated at different sizes across the fleet)
GUN_BUILDERS = {'hturbo': _lance_turret, 'turbo': _lance_turret, 'flak': _picket}


def gun(barrels=1, cal=0.12, blen=1.6, size=1.0, mount='turret', pitch=0.0, variant=0, seg=12, weapon='hturbo'):
    """a Hegemony weapon mount, built from the weapon it carries (data.js id hturbo or flak; the ion cannon is the bow trench,
    spinal() below). Origin on the hull surface at the mount centre, local +Z the mount normal, +X the rest aim. Fixed pieces are
    'mount'; a turret's turning pieces are 'turn' (R219)."""
    fn = GUN_BUILDERS[weapon]
    assert mount == 'turret', 'the Hegemony plasma lance and picket lasers are turrets (the ion cannon is the bow trench)'
    p = Part('gun')
    trunnion, muzzles, reach, radius, E = fn(p, barrels, cal, blen, size, pitch, variant)
    for c in p.comps:
        if c['role'] == 'body':
            c['role'] = 'turn'
    p.fit = dict(pivot=P((0, 0, trunnion.z)), trunnion=P(trunnion), muzzles=muzzles, reach=reach,
                 aim=D(E.to_3x3() @ Vector((1, 0, 0))), up=D((0, 0, 1)), mount=mount, radius=radius)
    return p


def spinal(length, r=0.5, w=1.3, h=0.7, coils=6, **kw):
    """the ion cannon's emitter trench (data.js ion, slot F): origin at the trench's back wall on the axis, +X forward out of the
    bow face; length is the trench's depth to the bow face. w, h: the trench mouth (local Y and Z). The walls are lined (the
    liners are mounts: they sit against the hull's trench walls), stacked field coil plates stand on the walls, the emitter block
    sits on the back wall with a blue lens on its face where the beam forms (the muzzle: on the emitter's own mesh, E11's export
    lesson), two feed conduits run along the floor. The fit pivot and the firing lane start at the mouth, so the arc rays leave
    the trench clear of the bow face."""
    p = Part('spinal')
    p.type = 'ion_trench'
    hw, hh = w / 2, h / 2
    lt = 0.05
    # wall liners (top, bottom, port, starboard), flush with the hull's trench walls
    p.add('liner_top', 'mount', 'hgrey2', _zblock(0.0, length, -hw, hw, hh - lt, hh + 0.01))
    p.add('liner_bottom', 'mount', 'hgrey2', _zblock(0.0, length, -hw, hw, -hh - 0.01, -hh + lt))
    for sg in (1, -1):
        p.add('liner_side%d' % (sg > 0), 'mount', 'hgrey2', _zblock(0.0, length, sg * (hw - lt) if sg > 0 else -hw - 0.01, hw + 0.01 if sg > 0 else -(hw - lt),
                                                                    -hh, hh))
    # field coil plates: thin frames standing proud of the walls round the trench at an even pitch (the field that shapes the beam)
    for k in range(coils):
        x = length * (0.28 + 0.62 * k / max(1, coils - 1))
        ct = 0.05
        p.add('coil%d_t' % k, 'body', 'htrim', _zblock(x - 0.03, x + 0.03, -hw + lt, hw - lt, hh - lt - ct, hh - lt))
        p.add('coil%d_b' % k, 'body', 'htrim', _zblock(x - 0.03, x + 0.03, -hw + lt, hw - lt, -hh + lt, -hh + lt + ct))
        for sg in (1, -1):
            y0, y1 = (hw - lt - ct, hw - lt) if sg > 0 else (-hw + lt, -hw + lt + ct)
            p.add('coil%d_s%d' % (k, sg > 0), 'body', 'htrim', _zblock(x - 0.03, x + 0.03, y0, y1, -hh + lt, hh - lt))
        p.add('coilglow%d' % k, 'body', 'hlens', _zblock(x + 0.03, x + 0.045, -hw + lt + 0.01, hw - lt - 0.01, hh - lt - 0.025, hh - lt - 0.012))
    # the emitter block on the back wall: a stepped machined block, a blue lens on its face, a seam ring round the lens
    ex = length * 0.24
    p.add('emitter', 'mount', 'hmetal', _zblock(-0.02, ex, -hw * 0.62, hw * 0.62, -hh * 0.62, hh * 0.62, ch=0.04))
    p.add('emitterstep', 'body', 'hgrey2', _zblock(ex - 0.01, ex + 0.05, -hw * 0.46, hw * 0.46, -hh * 0.46, hh * 0.46, ch=0.02))
    p.add('lens', 'body', 'hlens', moved(revolve([(ex + 0.05, min(hw, hh) * 0.36), (ex + 0.08, min(hw, hh) * 0.3), (ex + 0.1, 0.001)], 16, cap0=True),
                                        Matrix.Identity(4)))
    for sg in (1, -1):
        p.add('conduit%d' % (sg > 0), 'mount', 'hmetal', rod((ex, sg * hw * 0.7, -hh + lt + 0.04), (length * 0.94, sg * hw * 0.7, -hh + lt + 0.04), 0.035, 6))
    mz = (ex + 0.1, 0, 0)
    p.fit = dict(muzzles=[P(mz)], pivot=P((length + 0.05, 0, 0)), trunnion=P((length + 0.05, 0, 0)), reach=0.1, aim=D((1, 0, 0)), up=D((0, 0, 1)),
                 mount='spinal', radius=max(hw, hh), bore=min(hw, hh) * 0.36, lane_from=P((length + 0.05, 0, 0)))
    return p


# ---------------------------------------------------------------------------------------------------- the sensor fin
def antenna(h, whips=0, L=2.4, t=0.34):
    """the one low sensor fin (factions.md: "One low sensor fin, not a tower"): origin on the deck at the fin's middle, +X
    forward, +Z up. A swept armoured fin, low and long (h tall, L long at the root, t thick), its leading edge raked back, a
    root plinth (the mount), a recessed sensor window strip along each face, a lens strip on the leading edge, a seam band."""
    p = Part('antenna')
    p.add('root', 'mount', 'hgrey2', _zblock(-L * 0.58, L * 0.55, -t * 0.85, t * 0.85, -0.2, 0.08, ch=0.04))
    # the fin: a tapered prism in side view (leading edge raked, trailing edge near upright), its top narrower
    top_len = L * 0.42
    sec = [(L * 0.5, 0.06), (-L * 0.5, 0.06), (-L * 0.42, h), (-L * 0.42 + top_len, h)]
    V, F = [], []
    for (x, z) in sec:
        k = 1.0 - 0.45 * (z / h)
        V += [(x, t / 2 * k, z), (x, -t / 2 * k, z)]
    F = [(0, 2, 4, 6), (7, 5, 3, 1), (0, 1, 3, 2), (2, 3, 5, 4), (4, 5, 7, 6), (6, 7, 1, 0)]
    p.add('fin', 'body', 'hgrey', (V, F))
    for sg in (1, -1):
        p.add('window%d' % (sg > 0), 'body', 'hwin', _zblock(-L * 0.3, L * 0.1, sg * t * 0.38 if sg > 0 else -t * 0.43, t * 0.43 if sg > 0 else -t * 0.38,
                                                            h * 0.42, h * 0.56))
        p.add('finpanel%d' % (sg > 0), 'body', 'hpanel', _zblock(-L * 0.38, L * 0.2, sg * t * 0.4 if sg > 0 else -t * 0.46, t * 0.46 if sg > 0 else -t * 0.4,
                                                                h * 0.12, h * 0.34))
    p.add('band', 'body', 'htrim', _zblock(-L * 0.47, L * 0.47, -t * 0.47, t * 0.47, h * 0.66, h * 0.71))
    p.add('lens', 'body', 'hlens', _zblock(-L * 0.36, -L * 0.36 + top_len * 0.85, -t * 0.12, t * 0.12, h - 0.005, h + 0.02))
    p.fit = dict(top=P((0, 0, h)))
    return p


# ---------------------------------------------------------------------------------------------------- small parts
def bay(w, l):
    """flush armoured drone doors (R232, pack.md question 2: flush armoured doors on the Dominion, a seam line only on the intact
    ship, opening in the break state): local +Z out of the hull, +X along the doors. A machined frame flush with the deck, two
    door leaves meeting on a centre seam, the hinge lines dark, a row of guide lamps (blue) along each side."""
    p = Part('bay')
    fr = 0.08
    p.add('frame', 'mount', 'htrim', _zblock(-l / 2 - fr, l / 2 + fr, -w / 2 - fr, w / 2 + fr, -0.05, 0.02))
    for sg in (1, -1):
        p.add('door%d' % (sg > 0), 'body', 'hgrey', _zblock(-l / 2, l / 2, 0.012 if sg > 0 else -w / 2, w / 2 if sg > 0 else -0.012, 0.02, 0.05, ch=0.012))
        for k in range(4):
            x = -l / 2 + l * (k + 0.5) / 4
            p.add('doorrib%d%d' % (k, sg > 0), 'body', 'hpanel', _zblock(x - 0.05, x + 0.05, sg * w * 0.08 if sg > 0 else -w * 0.44, w * 0.44 if sg > 0 else -w * 0.08,
                                                                        0.05, 0.065))
        for k in range(5):
            x = -l / 2 + l * (k + 0.5) / 5
            p.add('lamp%d%d' % (k, sg > 0), 'body', 'hblue', _zblock(x - 0.04, x + 0.04, sg * (w / 2 + fr * 0.3) - 0.025, sg * (w / 2 + fr * 0.3) + 0.025, 0.02, 0.035))
    p.add('seam', 'body', 'dark', _zblock(-l / 2, l / 2, -0.012, 0.012, 0.02, 0.03))
    return p


def latch(n=4, pitch=0.24, w=0.16):
    """a module latch row: the clamp heads that lock two hull modules together across a module band (H10's rows of four
    rounded blocks): local +Z out of the hull, +X across the band. A low base plate, n machined clamp heads at an even pitch."""
    p = Part('latch')
    span = (n - 1) * pitch
    p.add('base', 'mount', 'hgrey2', _zblock(-w * 0.9, w * 0.9, -span / 2 - w * 0.8, span / 2 + w * 0.8, -0.04, 0.025, ch=0.012))
    for k in range(n):
        y = -span / 2 + pitch * k
        p.add('clamp%d' % k, 'body', 'hmetal', _zblock(-w * 0.55, w * 0.55, y - w * 0.4, y + w * 0.4, 0.02, 0.085, ch=0.025))
    return p


def hatch(w, h, round_=False, wheel=False):
    """a flush rectangular armoured hatch (local +Z out): a machined rim, a door flush within it with a seam, a recessed grip"""
    p = Part('hatch')
    hw, hh = w / 2, (h or w) / 2
    p.add('rim', 'mount', 'htrim', _zblock(-hh - 0.05, hh + 0.05, -hw - 0.05, hw + 0.05, -0.04, 0.02, ch=0.01))
    p.add('seam', 'body', 'dark', _zblock(-hh, hh, -hw, hw, 0.015, 0.022))
    p.add('door', 'body', 'hgrey', _zblock(-hh + 0.012, hh - 0.012, -hw + 0.012, hw - 0.012, 0.02, 0.04, ch=0.01))
    p.add('grip', 'body', 'hgrey2', _zblock(-hh * 0.15, hh * 0.15, -hw * 0.55, hw * 0.55, 0.04, 0.052))
    return p


def hatchbox(w, l, h, fins=0):
    """a module housing on the deck (a lift head or an equipment housing): a chamfered frame block, an inset lid with a seam"""
    p = Part('hatchbox')
    p.add('frame', 'mount', 'hgrey2', block(-l / 2, l / 2, w / 2, h / 2, h * 0.25, zo=h / 2 - 0.05, taper=0.94, ztaper=0.96))
    p.add('lid', 'body', 'hpanel', block(-l * 0.4, l * 0.36, w * 0.38, 0.03, 0.02, zo=h * 0.93))
    p.add('seam', 'body', 'dark', block(-l * 0.42, l * 0.38, w * 0.4, 0.012, 0.0, zo=h * 0.9))
    p.add('lidstrip', 'body', 'hblue', block(l * 0.37, l * 0.39, w * 0.3, 0.012, 0.0, zo=h * 0.92))
    return p


def container(l, w, h, ribs=3):
    """a cargo module (issue 1413, the Convoy transport: designs.md "FOUR identical container modules ... plain slab sides,
    mooring clamps"): origin at the middle of its floor, +X along the ship (l), +Y across (w), +Z up (h). A plain chamfered slab
    box sitting in the cargo well (the mount), an inset lid with a seam round it, flat stiffener ribs up the fore and aft faces,
    corner castings, and mooring clamps at the foot of each face that lock it to the well floor."""
    p = Part('container')
    p.add('frame', 'mount', 'hgrey', _zblock(-l / 2, l / 2, -w / 2, w / 2, 0.0, h, ch=0.04))
    p.add('seam', 'body', 'dark', _zblock(-l / 2 + 0.045, l / 2 - 0.045, -w / 2 + 0.045, w / 2 - 0.045, h - 0.01, h + 0.006))
    p.add('lid', 'body', 'hpanel', _zblock(-l / 2 + 0.06, l / 2 - 0.06, -w / 2 + 0.06, w / 2 - 0.06, h - 0.01, h + 0.016, ch=0.008))
    for k in range(ribs):
        y = -w / 2 + w * (k + 1) / (ribs + 1)
        for sx in (1, -1):
            x0, x1 = (l / 2 - 0.01, l / 2 + 0.022) if sx > 0 else (-l / 2 - 0.022, -l / 2 + 0.01)
            p.add('rib%d%s' % (k, 'f' if sx > 0 else 'a'), 'body', 'hgrey2', _zblock(x0, x1, y - 0.03, y + 0.03, 0.07, h - 0.07))
    for sy in (1, -1):
        for sx in (1, -1):
            cx, cy = sx * (l / 2 - 0.035), sy * (w / 2 - 0.035)
            p.add('clampc%s%s' % ('f' if sx > 0 else 'a', 'p' if sy > 0 else 's'), 'body', 'htrim', _zblock(cx - 0.05, cx + 0.05, cy - 0.05, cy + 0.05, h - 0.02, h + 0.03))
            x0, x1 = (l / 2, l / 2 + 0.07) if sx > 0 else (-l / 2 - 0.07, -l / 2)
            yc = sy * (w / 2 - 0.22)
            p.add('clamp%s%s' % ('f' if sx > 0 else 'a', 'p' if sy > 0 else 's'), 'body', 'hmetal', _zblock(x0, x1, yc - 0.08, yc + 0.08, 0.0, 0.16, ch=0.02))
    # issue 1413 round 2 (Ryan, Nov 21: the modules "look like clay"): the working detail of a Registry cargo module, still in
    # the Navy's flush, even order. Each end face (+-Y, the face seen over the rails) carries a framed inset panel with three
    # stiffeners, a registry data plate and a row of hand-holds; the lid carries two access hatches, three lifting eyes down
    # its middle and a stencil plate.
    for sy in (1, -1):
        y0 = sy * w / 2; o = sy * 0.012; tag = 'p' if sy > 0 else 's'
        fx, fz0, fz1 = l / 2 - 0.08, 0.12, h - 0.14
        for nm, xa, xb, za, zb in (('t', -fx, fx, fz1 - 0.03, fz1), ('b', -fx, fx, fz0, fz0 + 0.03),
                                   ('f', fx - 0.03, fx, fz0, fz1), ('a', -fx, -fx + 0.03, fz0, fz1)):
            p.add('frame_end%s%s' % (tag, nm), 'body', 'hgrey2', _zblock(xa, xb, *sorted((y0, y0 + o)), za, zb))
        for k in range(3):
            xk = -fx + 2 * fx * (k + 1) / 4
            p.add('rib_end%s%d' % (tag, k), 'body', 'hgrey2', _zblock(xk - 0.018, xk + 0.018, *sorted((y0, y0 + o * 1.6)), fz0 + 0.03, fz1 - 0.03))
        p.add('plate_end%s' % tag, 'body', 'htrim', _zblock(-fx + 0.05, -fx + 0.21, *sorted((y0, y0 + o * 2.2)), fz1 - 0.16, fz1 - 0.07))
        for k in range(4):
            zk = fz0 + 0.06 + k * 0.1
            p.add('grip_end%s%d' % (tag, k), 'body', 'hmetal', _zblock(fx - 0.11, fx - 0.06, *sorted((y0, y0 + o * 2.6)), zk, zk + 0.018))
    for k, xh in enumerate((-l / 4, l / 4)):
        for sy in (1, -1):
            yh = sy * w * 0.28
            p.add('lid_hatch%d%s' % (k, 'p' if sy > 0 else 's'), 'body', 'hgrey2', _zblock(xh - 0.11, xh + 0.11, yh - 0.15, yh + 0.15, h + 0.012, h + 0.026, ch=0.006))
            p.add('lid_hatchrim%d%s' % (k, 'p' if sy > 0 else 's'), 'body', 'htrim', _zblock(xh - 0.03, xh + 0.03, yh - 0.12, yh - 0.08, h + 0.02, h + 0.034))
    for k, yk in enumerate((-w * 0.08, 0.0, w * 0.08)):
        p.add('lid_eye%d' % k, 'body', 'hmetal', _zblock(-0.035, 0.035, yk - 0.025, yk + 0.025, h + 0.012, h + 0.05, ch=0.01))
    p.add('lid_plate', 'body', 'htrim', _zblock(-0.09, 0.09, -w * 0.44, -w * 0.44 + 0.08, h + 0.012, h + 0.022))
    return p


def relay_lens(half, r, depth, steps=5, ch=0.2, n=32):
    """the Relay beacon's lens (issue 1413; designs.md: ONE oversized recessed blue lens in the module's forward face, stepped
    machined rings, NO muzzle lip, no capacitor trench, a thin blue ring at its base): origin at the middle of the face's back,
    local +Z out of the face (a surface part, like the vent). A square face block (half-width `half`, its corners chamfered by ch) `depth` deep with a round mouth of
    radius r; inside it machined rings step down toward a glowing blue lens at the back; a thin blue ring round the mouth; four
    bolt bosses in the face's corners."""
    p = Part('relay_lens')
    angs = [2 * math.pi * i / n + math.pi / n for i in range(n)]

    def sq(a):
        c, s_ = math.cos(a), math.sin(a)
        t = min(half / max(abs(c), 1e-9), half / max(abs(s_), 1e-9), (2 * half - ch) / max(abs(c) + abs(s_), 1e-9))
        return (t * c, t * s_)
    outer = [sq(a) for a in angs]
    inner = [(r * math.cos(a), r * math.sin(a)) for a in angs]
    x0, x1 = 0.0, depth
    V = [(x0, y, z) for (y, z) in outer] + [(x1, y, z) for (y, z) in outer] + [(x0, y, z) for (y, z) in inner] + [(x1, y, z) for (y, z) in inner]
    F = []
    for i in range(n):
        j = (i + 1) % n
        F.append((i, j, n + j, n + i)); F.append((2 * n + j, 2 * n + i, 3 * n + i, 3 * n + j))
        F.append((j, i, 2 * n + i, 2 * n + j)); F.append((n + i, n + j, 3 * n + j, 3 * n + i))
    p.add('face', 'mount', 'hpanel', (V, F))   # issue 1413 round 4: the small plate grid, so the broad face reads as plates
    # the stepped machined rings, each a little smaller and deeper, down to the lens
    prof = []
    for k in range(steps):
        rr = r * (1.0 - 0.1 * k)
        xa = x1 - depth * 0.65 * k / steps
        xb = x1 - depth * 0.65 * (k + 1) / steps
        prof += [(xa, rr), (xb + 0.02, rr), (xb + 0.02, rr * 0.93)]
    rlast = prof[-1][1]
    p.add('ring', 'mount', 'hmetal', revolve([(x1, r * 1.001)] + prof + [(prof[-1][0] - 0.03, rlast), (prof[-1][0] - 0.03, rlast + 0.06), (x1 - 0.002, r + 0.06)],
                                               n, closed=True, phase=math.pi / n))
    # issue 1413 round 2 (Ryan's look sheet, Nov 21: the lens read as one flat white disc): a thin blue light ring on the
    # face of every machined step, so the lens reads as the concept's nested blue rings, over a dark dish
    for k in range(steps):
        rr = r * (1.0 - 0.1 * k); xs = x1 - depth * 0.65 * (k + 1) / steps + 0.02
        p.add('step_glow%d' % k, 'body', 'hblue', revolve([(xs + 0.004, rr * 0.995), (xs + 0.004, rr * 0.955)], n, phase=math.pi / n))
    xl = prof[-1][0] - 0.01
    # the lens: a dark dish (so the step rings read) round a small bright core
    p.add('lens', 'body', 'hgrey2', revolve([(xl, rlast * 0.98), (xl + rlast * 0.08, rlast * 0.7), (xl + rlast * 0.1, rlast * 0.36), (xl + rlast * 0.1, 0.001)],
                                             n, cap0=True, phase=math.pi / n))
    p.add('lens_core', 'body', 'hblue', revolve([(xl + rlast * 0.09, rlast * 0.34), (xl + rlast * 0.2, rlast * 0.26), (xl + rlast * 0.27, 0.001)], n, cap0=True, phase=math.pi / n))
    p.add('glow', 'body', 'hblue', ring_band(x1 - 0.03, r * 0.985, 0.03, r * 0.025, n))
    for (yy, zz) in ((1, 1), (1, -1), (-1, 1), (-1, -1)):
        c = (half - ch * 0.9) * 0.92
        p.add('face_boss%d%d' % (yy > 0, zz > 0), 'mount', 'dark', moved(revolve([(x1 - 0.01, 0.1), (x1 + 0.03, 0.1), (x1 + 0.04, 0.07), (x1 + 0.04, 0.001)], 12),
                                                                         Matrix.Translation((0, yy * c, zz * c))))
    # issue 1413 round 3 (Ryan, Nov 21: "so they don't look like clay"; the detail check read the bare face block as the flattest
    # surface on the Relay): the face block carries the Navy's flush plates. Each side face gets two plates split along the depth
    # and a trim strip at the front edge; the front face a trim collar round the mouth and a plate in the middle of each edge
    e = half - ch - 0.04
    for sgn in (1, -1):
        for k, (xa, xb) in enumerate(((0.03, depth * 0.48), (depth * 0.52, depth - 0.07))):
            p.add('side_plate_y%d%d' % (sgn > 0, k), 'mount', 'hgrey2', _zblock(xa, xb, sgn * half - 0.006, sgn * half + 0.012, -e, e) if sgn > 0 else
                  _zblock(xa, xb, sgn * half - 0.012, sgn * half + 0.006, -e, e))
            p.add('side_plate_z%d%d' % (sgn > 0, k), 'mount', 'hgrey2', _zblock(xa, xb, -e, e, sgn * half - 0.006, sgn * half + 0.012) if sgn > 0 else
                  _zblock(xa, xb, -e, e, sgn * half - 0.012, sgn * half + 0.006))
        p.add('side_trim_y%d' % (sgn > 0), 'mount', 'htrim', _zblock(depth - 0.05, depth - 0.01, sgn * half - 0.006, sgn * half + 0.008, -e, e) if sgn > 0 else
              _zblock(depth - 0.05, depth - 0.01, sgn * half - 0.008, sgn * half + 0.006, -e, e))
        p.add('side_trim_z%d' % (sgn > 0), 'mount', 'htrim', _zblock(depth - 0.05, depth - 0.01, -e, e, sgn * half - 0.006, sgn * half + 0.008) if sgn > 0 else
              _zblock(depth - 0.05, depth - 0.01, -e, e, sgn * half - 0.008, sgn * half + 0.006))
    p.add('mouth_collar', 'mount', 'htrim', revolve([(x1 - 0.004, r * 1.10), (x1 + 0.014, r * 1.10), (x1 + 0.014, r * 1.035), (x1 - 0.004, r * 1.035)],
                                                     n, closed=True, phase=math.pi / n))
    m = (half + r * 1.10) / 2
    for k, (yy, zz, wy, wz) in enumerate(((0, m, 0.32, 0.05), (0, -m, 0.32, 0.05), (m, 0, 0.05, 0.32), (-m, 0, 0.05, 0.32))):
        p.add('face_plate%d' % k, 'mount', 'hpanel', _zblock(x1 - 0.004, x1 + 0.012, yy - wy, yy + wy, zz - wz, zz + wz))
    p.transform(Matrix.Rotation(-math.pi / 2, 4, 'Y'))   # built along +X, turned so the face looks along local +Z
    p.fit = dict(exits=[], radius=r)
    return p


def vent(w, h, slats=5, depth=0.08):
    """a heat louvre (local +Z out): a machined frame and straight slats over a dark recess (never warm light)"""
    p = Part('vent')
    fr = 0.05
    p.add('back', 'mount', 'dark', block(-0.03, 0.01, w / 2, h / 2, 0))
    for (yo, zo, hw, hh) in ((0, h / 2 - fr / 2, w / 2, fr / 2), (0, -h / 2 + fr / 2, w / 2, fr / 2), (w / 2 - fr / 2, 0, fr / 2, h / 2), (-w / 2 + fr / 2, 0, fr / 2, h / 2)):
        p.add('frame', 'mount', 'htrim', block(-0.02, depth, hw, hh, 0, yo=yo, zo=zo))
    for i in range(slats):
        z = -h / 2 + fr + (h - 2 * fr) * (i + 0.5) / slats
        p.add('slat%d' % i, 'body', 'hgrey', block(depth * 0.15, depth * 0.85, w / 2 - fr, 0.014, 0, zo=z))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p


def lamp(r=0.08, hood=True):
    """a small blue strip lamp (local +Z out); the Hegemony has no separate running lights (paint direction 5: the strips are
    the running lights), so sheets use strips; kept for the sheet kit's lamp helper"""
    p = Part('lamp')
    p.add('housing', 'mount', 'hgrey2', block(-r * 1.6, r * 1.6, r * 0.8, r * 0.3, r * 0.1, zo=r * 0.15))
    p.add('lens', 'body', 'hblue', block(-r * 1.3, r * 1.3, r * 0.5, r * 0.08, 0, zo=r * 0.45))
    return p


def slit(w, h, depth=0.06, fr=0.035, back=0.02, pane=0.006, panes=None):
    """a blue-white window cluster (local +Z out; lore 3.3: blue-white windows): a machined frame round a recessed pane. fr, the
    frame's width, back and pane its setbacks (issue 793: a craft passes smaller ones; the defaults keep every capital sheet as it was).
    Issue 2408 (ship exteriors Wave 1, scale cue 1, lit window clusters; Ryan Nov 29 2026: "well detailed and not just lego
    pieces"): the same footprint is now a cluster of panes, not one lit bar. Machined mullions stand in front of the pane and split
    it into `panes` windows (default one per 1.4 heights of width: a 0.4 by 0.09 slit is three windows, a craft's short slit stays
    one), and a thin visor lip over the top frame throws a shadow line on the glass, so each window reads framed and set in at
    camera 26 and the row of small lights gives the hull a size at camera 170. Grouped by the sheets at the crew blocks only,
    never a row along the side (RULEBOOK 4.1)."""
    p = Part('slit')
    for (yo, zo, hw, hh) in ((0, h / 2 + fr / 2, w / 2 + fr, fr / 2), (0, -h / 2 - fr / 2, w / 2 + fr, fr / 2), (w / 2 + fr / 2, 0, fr / 2, h / 2), (-w / 2 - fr / 2, 0, fr / 2, h / 2)):
        p.add('frame', 'mount', 'htrim', block(-back, depth, hw, hh, 0, yo=yo, zo=zo))
    p.add('glass', 'body', 'hwin', block(pane, depth * 0.3, w / 2, h / 2, 0))
    n = panes if panes is not None else max(1, int(round(w / (h * 1.4))))
    if n > 1:
        # r2 (cloud paint proof, camera 26): mullions as deep as the frame and a visor standing 0.3 depth proud hid the lit
        # panes from the high battle camera; now thin mullions set back to half the frame's depth and a visor only a lip
        mw = max(fr * 0.3, w * 0.02)          # a mullion, under a third of the frame: the frame stays the strongest line
        for k in range(1, n):
            y = -w / 2 + w * k / n
            p.add('mullion', 'mount', 'htrim', block(pane, depth * 0.5, mw / 2, h / 2, 0, yo=y))
        # the visor starts at the frame's face: buried inside it, its top and end faces lay on the frame's (z-fighting)
        p.add('visor', 'mount', 'hmetal', block(depth, depth * 1.08, w / 2 + fr, fr * 0.25, 0, zo=h / 2 + fr * 0.75))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p



def _clean_box(x0, x1, y0, y1, z0, z1):
    """Closed 8-vertex, 6-quad manifold rectangular box with zero degenerate faces."""
    verts = [
        (x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
        (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1),
    ]
    faces = [
        (0, 3, 2, 1), (4, 5, 6, 7),
        (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
    ]
    return verts, faces


def pocket_slit(w, h, fr, depth, back, pane, recess):
    """Three-pane viewport for a cut pocket. Frame and mullions are one closed piece of machined alloy."""
    # Local X is up, local Y is along the hull, local Z points out.
    mw = max(w * .026, .009)
    xs = [-h / 2 - fr, -h / 2, h / 2, h / 2 + fr]
    ys = [-w / 2 - fr, -w / 2, -w / 6 - mw / 2, -w / 6 + mw / 2,
          w / 6 - mw / 2, w / 6 + mw / 2, w / 2, w / 2 + fr]
    metal = {(i, j) for i in range(3) for j in range(7) if i != 1 or j % 2 == 0}
    verts, faces, indices = [], [], {}

    def point(i, j, front):
        key = i, j, front
        if key not in indices:
            x, y = xs[i], ys[j]
            if front:  # a crisp machined bevel on the outside shoulder, keeping aperture walls clean
                x = x + .009 if i == 0 else x - .009 if i == 3 else x
                y = y + .009 if j == 0 else y - .009 if j == 7 else y
            indices[key] = len(verts)
            verts.append(Vector((x, y, depth if front else -back)))
        return indices[key]

    for i, j in sorted(metal):
        corners = [(i, j), (i + 1, j), (i + 1, j + 1), (i, j + 1)]
        front = [point(*p, True) for p in corners]
        rear = [point(*p, False) for p in corners]
        faces.extend((tuple(front), tuple(reversed(rear))))
        neighbours = ((i, j - 1), (i + 1, j), (i, j + 1), (i - 1, j))
        for k, neighbour in enumerate(neighbours):
            if neighbour not in metal:
                n = (k + 1) % 4
                faces.append((rear[k], rear[n], front[n], front[k]))

    p = Part('slit')
    p.add('frame', 'mount', 'hgunmetal', (verts, faces))
    # Seat the glazing cleanly inside the cut blind pocket (strictly within the pocket cavity with zero
    # degenerate faces and zero intersection with the hull skin walls behind the alloy frame).
    z_back = max(pane, -0.0265)
    z_front = max(z_back + 0.005, -recess)
    p.add('glass', 'body', 'hwin', _clean_box(-h / 2 + .0012, h / 2 - .0012,
                                              -w / 2 + .0012, w / 2 - .0012, z_back, z_front))
    return p


def thruster(r=0.3, nozzles=2):
    """an attitude or retro thruster (local +Z out; lore 3.4: retro thrusters make backing off cheap): a machined block with
    rectangular nozzle throats that have depth (R244: an opening is never a flat disc), a lip and a dark bore with a blue glow"""
    p = Part('thruster')
    p.add('block', 'mount', 'hgrey2', block(-r, r, r * 0.75, r * 0.3, r * 0.1, zo=r * 0.15))
    for i in range(nozzles):
        y = (i - (nozzles - 1) / 2) * r * 0.78
        q = Matrix.Translation((0, y, 0))
        # the nozzle: a squared lip standing on the block, a dark bore inside it, a dim blue throat at the bottom
        for (yo, xo, hy, hx) in ((r * 0.28, 0, r * 0.05, r * 0.42), (-r * 0.28, 0, r * 0.05, r * 0.42), (0, r * 0.37, r * 0.33, r * 0.05), (0, -r * 0.37, r * 0.33, r * 0.05)):
            p.add('nozzle%d' % i, 'body', 'hmetal', moved(_zblock(xo - hx, xo + hx, yo - hy, yo + hy, r * 0.42, r * 0.6), q))
        p.add('nozzlebore%d' % i, 'body', 'dark', moved(_zblock(-r * 0.32, r * 0.32, -r * 0.23, r * 0.23, r * 0.43, r * 0.44), q))
        p.add('nozzleglow%d' % i, 'body', 'hlining', moved(_zblock(-r * 0.2, r * 0.2, -r * 0.12, r * 0.12, r * 0.44, r * 0.445), q))
    for c in p.comps:
        c['verts'] = [Vector((v.y, v.x, v.z)) for v in c['verts']]
    mouths = [P(((i - (nozzles - 1) / 2) * r * 0.78, 0.0, r * 0.60)) for i in range(nozzles)]
    p.fit = dict(out=D((0, 0, 1)), mouths=mouths, bore_radius=r * 0.26)
    return p


# ---------------------------------------------------------------------------------------------------- canyon machinery
# Issue 768 (hegemony_IM5, the Iron Mandate): the armoured canyon down the spine carries the ship's heavy plant in the open,
# shielded by the canyon walls: power trunks from the reactor to the ion cannon and the drives, the ion cannon's capacitor
# banks, the reactor's heat exchangers. Every piece has a job (R221); the banks and exchangers are machines (MACHINES) and sit
# whole inside one module; the trunks are structure and stop at a flanged coupling short of every module band.
def pipe(pts, r=0.16, pitch=0.6, sunk=False):
    """an armoured power trunk along the world points pts (the sheet kit emits it with no transform): an eight-sided trunk,
    trim collars at an even pitch, a flange at each end, saddles under it every ~1.2 down to the floor it lies on (the mount).
    sunk (issue 2460 round 3): both ends go down into the deck; the first and last legs are the mount (they pass into the hull)
    with a deck collar where they enter it, and no end flanges"""
    p = Part('pipe')
    pts = [Vector(q) for q in pts]
    nseg = len(pts) - 1
    for k, (a, b) in enumerate(zip(pts, pts[1:])):
        d = b - a; L = d.length
        if L < 1e-4:
            continue
        up = Vector((0, 0, 1)) if abs(d.normalized().z) < 0.9 else Vector((1, 0, 0))
        M = frame(a, d, up)
        if sunk and k in (0, nseg - 1):
            # the leg into the deck: the mount, with a deck collar 0.02 above its buried end (at the deck's face)
            p.add('trunk%d' % k, 'mount', 'hgrey2', moved(revolve([(0, r), (L, r)], 8, cap0=True, cap1=True, phase=math.pi / 8), M))
            x = 0.02 if k == 0 else L - 0.02
            p.add('deckcollar%d' % k, 'mount', 'htrim', moved(revolve([(x - 0.05, r * 1.5), (x + 0.05, r * 1.5), (x + 0.05, r * 0.9), (x - 0.05, r * 0.9)], 8, closed=True, phase=math.pi / 8), M))
            continue
        p.add('trunk%d' % k, 'body', 'hgrey2', moved(revolve([(0, r), (L, r)], 8, cap0=True, cap1=True, phase=math.pi / 8), M))
        n = 0 if sunk and k in (1, nseg - 2) else max(1, int(L / pitch))   # nor a collar on its short knees
        for i in range(n):
            x = L * (i + 0.5) / n
            p.add('collar%d_%d' % (k, i), 'body', 'htrim', moved(ring_band(x, r, 0.08, 0.035, 8), M))
        ns = 0 if sunk and k in (1, nseg - 2) else max(1, int(round(L / 1.2)))   # no saddle on a sunk run's knees
        for i in range(ns):
            x = L * (i + 0.5) / ns
            p.add('saddle%d_%d' % (k, i), 'mount', 'hgrey2', moved(block(x - 0.07, x + 0.07, r * 0.9, r * 0.55 + 0.09, 0.02, zo=-r * 0.55 - 0.07), M))
    for k, (q, d) in enumerate(() if sunk else ((pts[0], pts[1] - pts[0]), (pts[-1], pts[-2] - pts[-1]))):
        M = frame(q, d, Vector((0, 0, 1)))
        p.add('flange%d' % k, 'body', 'hmetal', moved(revolve([(0.0, r * 1.45), (0.07, r * 1.45), (0.07, r * 0.4), (0.0, r * 0.4)], 8, closed=True, phase=math.pi / 8), M))
        p.add('flangecap%d' % k, 'body', 'hgrey2', moved(revolve([(-0.06, r * 1.2), (0.0, r * 1.2)], 8, cap0=True, phase=math.pi / 8), M))
    return p


def capbank(n=4, l=2.0, w=1.2, h=0.55):
    """a capacitor bank (the ion cannon's charge banks): local +Z up, +X along the bank. A machined plinth (the mount), n
    identical cells in a row (factions.md Inside: racks of identical equipment), each with a trim cap and a blue charge strip, a
    bus bar along the caps, terminal blocks at both ends"""
    p = Part('capbank')
    p.add('base', 'mount', 'hgrey2', _zblock(-l / 2, l / 2, -w / 2, w / 2, -0.04, 0.08, ch=0.03))
    pitch = (l - 0.24) / n
    for k in range(n):
        x0 = -l / 2 + 0.12 + pitch * k + 0.03; x1 = x0 + pitch - 0.06
        p.add('cell%d' % k, 'body', 'hgrey', _zblock(x0, x1, -w * 0.42, w * 0.42, 0.08, h - 0.06, ch=0.04))
        p.add('cap%d' % k, 'body', 'htrim', _zblock(x0 + 0.04, x1 - 0.04, -w * 0.36, w * 0.36, h - 0.07, h - 0.02, ch=0.015))
        for sg in (1, -1):
            yy = sg * w * 0.42
            p.add('strip%d%d' % (k, sg > 0), 'body', 'hblue', _zblock(x0 + 0.06, x1 - 0.06, yy - 0.012, yy + 0.012, h * 0.55, h * 0.62))
            p.add('cellrib%d%d' % (k, sg > 0), 'body', 'hpanel', _zblock(x0 + 0.05, x1 - 0.05, yy - 0.02 if sg > 0 else yy - 0.004, yy + 0.004 if sg > 0 else yy + 0.02, 0.14, h * 0.45))
    for sg in (1, -1):
        p.add('bus%d' % (sg > 0), 'body', 'hmetal', rod((-l / 2 + 0.1, sg * w * 0.18, h - 0.005), (l / 2 - 0.1, sg * w * 0.18, h - 0.005), 0.035, 6))
        p.add('terminal%d' % (sg > 0), 'body', 'hmetal', _zblock(sg * (l / 2 - 0.1) - 0.06, sg * (l / 2 - 0.1) + 0.06, -w * 0.3, w * 0.3, 0.08, h + 0.02, ch=0.02))
    return p


def exchanger(l=1.4, w=1.2, h=0.6, fins=9):
    """a heat exchanger (the reactor's coolant plant, in the canyon so its heat leaves the hull): local +Z up, +X along it. A
    plinth (the mount), a chamfered housing, a stack of cooling fin plates across its top in a trim frame, an inlet and an outlet
    port at its ends"""
    p = Part('exchanger')
    p.add('base', 'mount', 'hgrey2', _zblock(-l / 2, l / 2, -w / 2, w / 2, -0.04, 0.08, ch=0.03))
    p.add('housing', 'body', 'hgrey', _zblock(-l * 0.46, l * 0.46, -w * 0.44, w * 0.44, 0.08, h * 0.55, ch=0.05))
    for sg in (1, -1):
        p.add('frame%d' % (sg > 0), 'body', 'htrim', _zblock(-l * 0.44, l * 0.44, sg * w * 0.36 - 0.03, sg * w * 0.36 + 0.03, h * 0.55, h))
        p.add('frameend%d' % (sg > 0), 'body', 'htrim', _zblock(sg * l * 0.42 - 0.03, sg * l * 0.42 + 0.03, -w * 0.36, w * 0.36, h * 0.55, h))
    for k in range(fins):
        x = -l * 0.38 + l * 0.76 * k / max(1, fins - 1)
        p.add('fin%d' % k, 'body', 'hmetal', _zblock(x - 0.012, x + 0.012, -w * 0.33, w * 0.33, h * 0.55, h - 0.03))
    p.add('finglow', 'body', 'dark', _zblock(-l * 0.4, l * 0.4, -w * 0.33, w * 0.33, h * 0.55, h * 0.57))
    for sg in (1, -1):
        x = sg * l * 0.46
        p.add('port%d' % (sg > 0), 'body', 'hmetal', moved(revolve([(0.0, 0.11), (0.12, 0.11), (0.12, 0.14), (0.17, 0.14)], 8, cap1=True),
                                                            Matrix.Translation((x, 0, h * 0.32)) @ (Matrix.Identity(4) if sg > 0 else Matrix.Rotation(math.pi, 4, 'Z'))))
    return p


# ---------------------------------------------------------------------------------------------------- squadron craft
# Issue 793 (R253, R259): the Hegemony fighter, hegemony_HF1D (data.js fighter: guns T). A craft is about a twentieth of the
# Iron Mandate's length, so every size below comes from its arguments (no fixed world sizes), and it stays bold and simple:
# fine greeble reads as a shrunken capital ship. Ryan (R254): no canopy, no swept aero wings, no tail fins, nothing hung under
# a hull; drives are nozzle clusters inside armoured blocks.
WEAPONS['guns'] = dict(
    name='Interceptor guns', rules='data.js guns: 3 shots, 4 damage, range 1 (k sq), x2.2 against squadrons, x0.5 against capitals',
    lore='Lore 3.8: Hegemony weapons are plasma in light blue, machined and modular. The fighter wing\'s only weapon. Battle look: guns.',
    design=('The gun cassette (HF1D): three short containment barrels grouped tight in one machined box, so the three muzzles read '
            'as one cassette, not three guns; coil rings, light-blue lenses deep in the bores. The cassette sits in a low flat '
            'housing on a flush ring sunk in a framed recess at the prow (the concept\'s framed recess), so it turns all round '
            '(arc T) and at rest faces forward out of its frame.'))


def _cassette(p, barrels, cal, blen, s, pitch, variant):
    """the interceptor gun cassette (data.js guns): s the flush ring's radius, cal a barrel's radius, blen the barrels' reach from
    the trunnion. Local +Z out of the deck, +X the rest aim. The framed recess is fixed (mount); the housing, the mantlet and the
    cassette turn (R219)."""
    ph = math.pi / 16
    p.add('ring', 'mount', 'hgrey2', _zrev([(-0.6 * s, s), (0.06 * s, s), (0.06 * s, s * 0.92), (0.09 * s, s * 0.88), (0.09 * s, 0.001)], 16, cap0=True, phase=ph))
    # the framed recess: a squared machined frame round the ring, flush with the deck (four bars and their inner liners)
    fo, fi = 1.36 * s, 1.1 * s
    for (x0, x1, y0, y1) in ((fi, fo, -fo, fo), (-fo, -fi, -fo, fo), (-fi, fi, fi, fo), (-fi, fi, -fo, -fi)):
        p.add('wellframe', 'mount', 'htrim', _zblock(x0, x1, y0, y1, -0.35 * s, 0.1 * s, ch=0.04 * s))
    p.add('wellfloor', 'mount', 'hgrey2', _zblock(-fi, fi, -fi, fi, -0.4 * s, 0.02 * s))
    z0 = 0.09 * s
    d = cal * 2.5
    offs = [(0.0, d * 0.58), (-d * 0.5, -d * 0.29), (d * 0.5, -d * 0.29)][:max(1, barrels)]
    cw, ch_ = d * 0.5 + cal * 1.6, d * 0.58 + cal * 1.6
    # the trunnion stands high enough that the cassette box clears the ring when it elevates, and the housing wraps the mantlet
    tz = max(z0 + 0.15 * s, z0 + ch_ * 1.25)
    L, W, H = 0.86 * s, 0.74 * s, max(0.3 * s, tz + ch_ * 0.55 - z0)
    # the housing: a low flat eight-sided box, a sloped glacis at its front, a seam band, a roof plate, a blue strip aft
    plan = [(L, W * 0.6), (L * 0.6, W), (-L * 0.7, W), (-L, W * 0.7), (-L, -W * 0.7), (-L * 0.7, -W), (L * 0.6, -W), (L, -W * 0.6)]
    V, F = _poly_prism(plan, z0, z0 + H)
    V = [((x - 0.3 * s if (x > L * 0.5 and z > z0 + H * 0.5) else x), y, z) for (x, y, z) in V]
    p.add('housing', 'body', 'hgrey', (V, F))
    p.add('housingseam', 'body', 'hgrey2', _poly_prism([(x * 1.015, y * 1.015) for (x, y) in plan], z0 + H * 0.38, z0 + H * 0.5))
    p.add('roof', 'body', 'hpanel', _poly_prism([(x * 0.6 - 0.1 * s, y * 0.68) for (x, y) in plan], z0 + H - 0.003 * s, z0 + H + 0.05 * s, inset=0.03 * s))
    p.add('housingstrip', 'body', 'hblue', _zblock(-L * 1.003, -L * 0.6, -W * 0.5, W * 0.5, z0 + H * 0.62, z0 + H * 0.74))
    trunnion = Vector((L * 0.45, 0, tz))
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    # the mantlet and the cassette box round all three barrels (one machined block, a trim face frame at its mouth)
    p.add('mantlet', 'body', 'hgrey2', moved(block(-0.3 * s, 0.12 * s, cw * 1.12, ch_ * 1.05, cal * 0.6, zo=d * 0.05), E))
    xb = blen * 0.62
    p.add('cassette', 'body', 'hgrey', moved(block(0.1 * s, xb, cw, ch_, cal * 0.7, zo=d * 0.05), E))
    p.add('cassetteframe', 'body', 'htrim', moved(block(xb - cal * 0.9, xb, cw * 1.08, ch_ * 1.08, cal * 0.7, zo=d * 0.05), E))
    for k in range(2):
        x = 0.1 * s + (xb - 0.1 * s) * (0.3 + 0.35 * k)
        p.add('cassettecoil%d' % k, 'body', 'htrim', moved(block(x - cal * 0.45, x + cal * 0.45, cw * 1.06, ch_ * 1.06, cal * 0.7, zo=d * 0.05), E))
    muzzles = []
    for i, (oy, oz) in enumerate(offs):
        T = E @ Matrix.Translation((0, oy, oz + d * 0.05))
        xe = blen
        p.add('b%d_barrel' % i, 'body', 'hmetal', moved(revolve([(xb - cal, cal), (xe - cal * 1.2, cal * 0.95)], 10, phase=math.pi / 10), T))
        xc = (xb + xe) / 2 - cal * 0.6   # a coil ring sized to the barrel (the shared ring_band sinks a fixed 0.01, too deep on a craft)
        p.add('b%d_coil' % i, 'body', 'htrim', moved(revolve([(xc - cal * 0.3, cal * 0.92), (xc - cal * 0.3, cal * 1.25), (xc + cal * 0.3, cal * 1.25),
                                                              (xc + cal * 0.3, cal * 0.92)], 10, closed=True), T))
        p.add('b%d_muzzle' % i, 'body', 'hgrey2', moved(revolve([(xe - cal * 1.2, cal * 1.25), (xe, cal * 1.25), (xe, cal * 0.6), (xe - cal * 0.8, cal * 0.6)],
                                                                8, closed=True, phase=math.pi / 8), T))
        p.add('b%d_bore' % i, 'body', 'dark', moved(revolve([(xe - cal * 0.8, 0.0001), (xe - cal * 0.8, cal * 0.61)], 10), T))
        p.add('b%d_lens' % i, 'body', 'hlens', moved(revolve([(xe - cal * 0.75, cal * 0.45), (xe - cal * 0.7, 0.0001)], 10, cap0=True), T))
        muzzles.append(P(T @ Vector((xe, 0, 0))))
    return trunnion, muzzles, trunnion.x + blen, fo * 1.42, E


GUN_BUILDERS['guns'] = _cassette


def rocket_rack(rows, cols, cell, depth, variant=0):
    """the Navy bomb cassette (data.js bombs; issue 1373, the Navy bomber HB1). The sheet kit's K.launcher asks every faction
    kit for rocket_rack(rows, cols, cell, depth); the Navy answer is a machined module of bomb tubes set into the bow: a pale grey
    block with a steel-blue trim frame round its face, round bores with machined collars and an implant-blue ring deep inside,
    the next bomb seated in each bore. Local +X the firing direction, +Z up, origin at the centre of the front face; cell the
    tube pitch, depth how far the bores run back. Every piece is mount: the cassette is part of the hull (factions.md: modules,
    rectangular, machined)."""
    if variant == 1:
        return _bomb_cassette(rows, cols, cell, depth)
    p = Part('launcher')
    p.type = 'bomb_tube'
    r = cell * 0.3
    hw, hh = cols * cell / 2, rows * cell / 2
    ch = cell * 0.1
    n = 16
    ctr = [((i - (cols - 1) / 2) * cell, (j - (rows - 1) / 2) * cell) for j in range(rows) for i in range(cols)]
    p.add('housing', 'mount', 'hgrey', block(-depth * 1.1, -r * 0.12, hw, hh, ch))
    p.add('frame', 'mount', 'htrim', block(-r * 0.25, r * 0.08, hw * 1.04, hh * 1.06, ch))
    for k_, (cy, cz) in enumerate(ctr):
        T = Matrix.Translation((0, cy, cz))
        p.add('collar%d' % k_, 'mount', 'hmetal', moved(revolve([(-r * 0.3, r * 1.0), (-r * 0.3, r * 1.28), (r * 0.18, r * 1.28), (r * 0.24, r * 1.18),
                                                               (r * 0.24, r * 1.0)], 12, closed=True, phase=math.pi / 12), T))
        p.add('bore%d' % k_, 'mount', 'hgrey2', moved(revolve([(r * 0.2, r * 1.0), (-depth, r * 1.0)], n), T))
        p.add('ring%d' % k_, 'mount', 'hblue', moved(ring_band(-depth * 0.35, r * 0.98, r * 0.12, r * 0.04, n), T))
        p.add('back%d' % k_, 'mount', 'dark', moved(revolve([(-depth * 0.99, r * 1.0), (-depth * 0.99, 0.0001)], n), T))
        p.add('warhead%d' % k_, 'mount', 'hmetal', moved(revolve([(-depth * 0.97, r * 0.82), (-depth * 0.7, r * 0.8), (-depth * 0.55, r * 0.42),
                                                                 (-depth * 0.5, 0.0001)], n), T))
    p.fit = dict(exits=[dict(pos=P((r * 0.24, cy, cz)), axis=D((1, 0, 0)), radius=r) for (cy, cz) in ctr], radius=max(hw, hh) * 1.1)
    return p


def _bomb_cassette(rows, cols, cell, depth):
    """rocket_rack variant 1: the clamped bomb cassette of the twin-rail Navy bomber (issue 3910, HB2-B, Ryan's pick Dec 13 2026).
    A long dark modular cassette of chamfered octagonal tubes laid side by side, a gunmetal spine between them, a proud machined
    muzzle crown and a steel-blue collar on each tube, an implant-blue ring deep in each bore, the next bomb seated in it, a breech
    block across the back. Local +X the firing direction, +Z up, origin at the centre of the muzzle plane; cell the tube pitch,
    depth how far the tubes run back. The sleeves are mount pieces: the sheet clamps the cassette between its hull rails, so the
    whole run sits in its clamps (a sheet that places it passes its own small keep-out)."""
    p = Part('launcher')
    p.type = 'bomb_tube'
    ro, ri = cell * 0.45, cell * 0.30          # tube outer and bore half-sizes (octagon half-width)
    cho, chi = ro * 0.42, ri * 0.40
    rm = ri * 1.12                             # the round muzzle mouth on the exit plane: the bomb exit's radius
    ctr = [((i - (cols - 1) / 2) * cell, (j - (rows - 1) / 2) * cell) for j in range(rows) for i in range(cols)]
    hw, hh = cols * cell / 2 - cell / 2 + ro, rows * cell / 2 - cell / 2 + ro   # the cassette's outer envelope
    for k_, (cy, cz) in enumerate(ctr):
        p.add('housing%d' % k_, 'mount', 'hgunmetal', _octa_ring([
            (-depth, (ro, ro, cho), (ri * 1.06, ri * 1.06, chi)),
            (-cell * 0.05, (ro, ro, cho), (ri * 1.06, ri * 1.06, chi))], yo=cy, zo=cz))
        p.add('bore%d' % k_, 'mount', 'hgrey2', _octa_ring([
            (-depth * 0.96, (ri * 1.06, ri * 1.06, chi), (ri, ri, chi)),
            (-cell * 0.04, (ri * 1.06, ri * 1.06, chi), (ri, ri, chi))], yo=cy, zo=cz))
        p.add('frame%d' % k_, 'mount', 'hgunmetal', _octa_ring([
            (-cell * 0.08, (ro * 1.07, ro * 1.07, cho * 1.07), (ri * 1.04, ri * 1.04, chi)),
            (cell * 0.07, (ro * 1.05, ro * 1.05, cho * 1.05), (ri * 1.04, ri * 1.04, chi)),
            (cell * 0.12, (ro * 0.94, ro * 0.94, cho * 0.94), (ri * 1.10, ri * 1.10, chi * 1.1))], yo=cy, zo=cz))
        p.add('collar%d' % k_, 'mount', 'htrim', _octa_ring([
            (-cell * 0.42, (ro * 1.05, ro * 1.05, cho * 1.05), (ro * 0.97, ro * 0.97, cho * 0.97)),
            (-cell * 0.22, (ro * 1.05, ro * 1.05, cho * 1.05), (ro * 0.97, ro * 0.97, cho * 0.97))], yo=cy, zo=cz))
        # the arming ring just inside the mouth, so the muzzle reads lit from the battle camera
        p.add('ring%d' % k_, 'mount', 'hblue', _octa_ring([
            (-cell * 0.34, (ri * 0.995, ri * 0.995, chi), (ri * 0.84, ri * 0.84, chi * 0.84)),
            (-cell * 0.16, (ri * 0.995, ri * 0.995, chi), (ri * 0.84, ri * 0.84, chi * 0.84))], yo=cy, zo=cz))
        # the muzzle crown: a round machined titanium ring seated in the octagonal frame, its mouth (radius rm) on the exit plane
        # and a choke behind it, so the bomb leaves through a true open tube (check_export open_bell: rim, throat, clear exit)
        p.add('framecrown%d' % k_, 'mount', 'hbevel', moved(revolve([
            (0.0, ri * 0.96), (0.0, ri * 1.28), (cell * 0.105, ri * 1.28), (cell * 0.12, ri * 1.22), (cell * 0.12, rm)],
            24, closed=True), Matrix.Translation((0, cy, cz))))
        p.add('back%d' % k_, 'mount', 'dark', block(-depth * 0.97, -depth * 0.94, ri * 0.99, ri * 0.99, chi, yo=cy, zo=cz))
        # the next bomb, seated: an octagonal body, a steel-blue arming band and a blunt machined nose with a lens tip
        wn = -cell * 2.2
        p.add('warhead%d' % k_, 'mount', 'hmetal', prism([
            (-depth * 0.92, octa(ri * 0.82, ri * 0.82, chi * 0.8, cy, cz)),
            (wn - cell * 0.9, octa(ri * 0.82, ri * 0.82, chi * 0.8, cy, cz)),
            (wn - cell * 0.35, octa(ri * 0.62, ri * 0.62, chi * 0.6, cy, cz)),
            (wn, octa(ri * 0.25, ri * 0.25, chi * 0.25, cy, cz))]))
        p.add('warheadband%d' % k_, 'mount', 'htrim', block(wn - cell * 1.25, wn - cell * 1.05, ri * 0.86, ri * 0.86, chi * 0.85, yo=cy, zo=cz))
        p.add('warheadlens%d' % k_, 'mount', 'hlens', block(wn - cell * 0.02, wn + cell * 0.02, ri * 0.2, ri * 0.2, chi * 0.2, yo=cy, zo=cz))
    if cols > 1:
        # the spine: a gunmetal web between the tubes, top and bottom, so the pair reads as one machined module
        p.add('housingspine', 'mount', 'hgunmetal', block(-depth, -cell * 0.6, cell / 2 * (cols - 1), ro * 0.72, ro * 0.12))
    p.add('housingback', 'mount', 'hgunmetal', block(-depth * 1.03, -depth * 0.99, hw * 1.02, hh * 1.02, ro * 0.3))
    p.fit = dict(exits=[dict(pos=P((cell * 0.12, cy, cz)), axis=D((1, 0, 0)), radius=rm) for (cy, cz) in ctr],
                 radius=max(hw, hh) * 1.1, depth=depth)
    return p


def _octa_ring(secs, yo=0.0, zo=0.0):
    """Closed watertight hollow chamfered-octagonal sleeve along local +X.

    secs: list of (x, (outer_hw, outer_hh, outer_ch), (inner_hw, inner_hh, inner_ch)) with strictly ascending x.
    """
    m = len(secs)
    n = 8
    V, F = [], []
    for x, outer, _ in secs:
        for (y, z) in octa(*outer, yo=yo, zo=zo):
            V.append((x, y, z))
    for x, _, inner in secs:
        for (y, z) in octa(*inner, yo=yo, zo=zo):
            V.append((x, y, z))
    for j in range(m - 1):
        for i in range(n):
            i1 = (i + 1) % n
            F.append((j * n + i, j * n + i1, (j + 1) * n + i1, (j + 1) * n + i))
            F.append(((m + j) * n + i1, (m + j) * n + i, (m + j + 1) * n + i, (m + j + 1) * n + i1))
    o_end = (m - 1) * n
    i_end = (2 * m - 1) * n
    for i in range(n):
        i1 = (i + 1) % n
        F.append((i1, i, m * n + i, m * n + i1))
        F.append((o_end + i, o_end + i1, i_end + i1, i_end + i))
    return V, F


def bow_launcher(gap=1.98, bore_r=0.096, depth=0.56, reach=0.056, tail=0.32):
    """Meridian Directorate modular forward torpedo launcher (Issue #1988, Module torpedo HT-C, slot F).

    Built as ONE launcher part (type 'bow_launcher') with symmetric port and starboard recessed bow silos
    (or a single centerline silo when gap == 0.0) so a 1-shot salvo alternates port/starboard cleanly and
    passes weapon_match SPLIT. Local +X firing direction, +Y port, +Z up, x=0 at the bow face plane.
    Every sub-mesh is closed, watertight, manifold, and positive-volume; all inner bore walls and the seated
    next HT-C warhead sit clear of the battle-scale torpedo launch envelope.
    """
    p = Part('bow_launcher')
    p.type = 'bow_launcher'
    sides = ((gap * 0.5, 'p'), (-gap * 0.5, 's')) if gap > 0.0 else ((0.0, 'c'),)
    wtip = min(reach - tail - 0.044, -0.312)
    for cy, tag in sides:
        # Embedded armored silo housing (role='mount': seats into the bow armor cheeks around the cut pocket).
        p.add('housing_' + tag, 'mount', 'hgunmetal', _octa_ring([
            (-depth, (0.170, 0.170, 0.044), (0.106, 0.106, 0.026)),
            (-0.025, (0.170, 0.170, 0.044), (0.106, 0.106, 0.026)),
            (-0.020, (0.174, 0.174, 0.046), (0.106, 0.106, 0.026)),
            (0.018, (0.174, 0.174, 0.046), (0.106, 0.106, 0.026)),
        ], yo=cy))
        # Sealed dark rear breech bulkhead closing the silo back.
        p.add('back_' + tag, 'mount', 'dark', block(-depth, -depth + 0.040, 0.114, 0.114, 0.028, yo=cy))
        # Proud machined brushed-titanium chamfered muzzle crown (x >= +0.014, clear of bow face, seated on housing).
        p.add('frame_' + tag, 'body', 'hbevel', _octa_ring([
            (0.014, (0.166, 0.166, 0.044), (0.104, 0.104, 0.026)),
            (0.038, (0.162, 0.162, 0.042), (0.104, 0.104, 0.026)),
            (reach, (0.146, 0.146, 0.038), (0.112, 0.112, 0.028)),
        ], yo=cy))
        # Anodized naval steel-blue stepped collar band around the proud muzzle bezel.
        p.add('collar_' + tag, 'body', 'hinlay', _octa_ring([
            (0.020, (0.172, 0.172, 0.045), (0.156, 0.156, 0.041)),
            (0.040, (0.169, 0.169, 0.044), (0.156, 0.156, 0.041)),
        ], yo=cy))
        # Dark milled silo inner liner running from the rear breech to the muzzle crown (strictly inside pocket).
        p.add('liner_' + tag, 'body', 'hgrey2', _octa_ring([
            (-depth + 0.035, (0.110, 0.110, 0.028), (0.098, 0.098, 0.024)),
            (0.016, (0.110, 0.110, 0.028), (0.098, 0.098, 0.024)),
        ], yo=cy))
        # Four proud machined muzzle locking clamps + four recessed diagonal internal launch guide rails.
        for k_, (yo_, zo_, hw_, hh_) in enumerate((
            (0.0, 0.160, 0.034, 0.014),
            (0.0, -0.160, 0.034, 0.014),
            (0.160, 0.0, 0.014, 0.034),
            (-0.160, 0.0, 0.014, 0.034),
        )):
            p.add('rail_clamp%d_%s' % (k_, tag), 'body', 'hmetal',
                  block(0.014, 0.048, hw_, hh_, 0.004, yo=cy + yo_, zo=zo_))
        for k_, (sy_, sz_) in enumerate(((1, 1), (-1, 1), (-1, -1), (1, -1))):
            ang = math.atan2(sz_, sy_)
            r_c = 0.114
            M_r = (Matrix.Translation((0.0, cy + r_c * math.cos(ang), r_c * math.sin(ang)))
                   @ Matrix.Rotation(ang, 4, 'X'))
            p.add('rail_guide%d_%s' % (k_, tag), 'body', 'hmetal',
                  moved(block(-depth + 0.035, 0.014, 0.010, 0.012, 0.003), M_r))
        # Recessed implant-blue arming ring deep inside the silo throat (clear of launch bore).
        p.add('ring_' + tag, 'body', 'hblue', _octa_ring([
            (-0.140, (0.102, 0.102, 0.025), (0.094, 0.094, 0.023)),
            (-0.100, (0.102, 0.102, 0.025), (0.094, 0.094, 0.023)),
        ], yo=cy))
        # Seated next ready HT-C Module Torpedo on a breech cradle, clear behind launch-tail clearance.
        p.add('warhead_cradle_' + tag, 'body', 'hgunmetal',
              block(-depth + 0.030, -depth + 0.075, 0.052, 0.052, 0.012, yo=cy))
        p.add('warhead_body_' + tag, 'body', 'hgrey',
              block(-depth + 0.065, wtip - 0.085, 0.064, 0.064, 0.016, yo=cy))
        p.add('warhead_collar_' + tag, 'body', 'htrim',
              block(wtip - 0.090, wtip - 0.070, 0.068, 0.068, 0.017, yo=cy))
        p.add('warhead_nose_' + tag, 'body', 'hgrey', prism([
            (wtip - 0.075, octa(0.062, 0.062, 0.016, yo=cy)),
            (wtip - 0.008, octa(0.024, 0.024, 0.006, yo=cy)),
        ]))
        p.add('warhead_lens_' + tag, 'body', 'hlens',
              block(wtip - 0.010, wtip, 0.018, 0.018, 0.005, yo=cy))
    p.fit = dict(
        exits=[dict(pos=P((reach, cy, 0.0)), axis=D((1, 0, 0)), radius=bore_r) for cy, _ in sides],
        reach=reach,
        radius=abs(gap) * 0.5 + 0.175,
    )
    return p


def craft_drive(w, h, body_len, depth=None, cells=3):
    """a craft's drive (factions.md: a flat row of rectangular blue-white nozzles; the owner's rule for craft: nozzle clusters inside
    armoured blocks): one wide rectangular mouth w by h split by upright guide vanes into a row of cells, a thick machined lip,
    inner walls tapering to a recessed blue-white throat plate, the walls a dimmer blue so the dark lip reads, a sleeve of
    armoured walls (the mount) with a trim band, a back block seated in the stern. Origin at the centre of the exit plane,
    exhaust along -X. Every size from w and h."""
    p = Part('engine')
    hw, hh = w / 2, h / 2
    t = min(hw, hh) * 0.28
    dp = depth or h * 1.6
    rc = hh * 0.3
    k = 4

    def rrect(a, b, r):
        pts = []
        for cy, cz, a0 in ((a - r, b - r, 0.0), (-a + r, b - r, 90.0), (-a + r, -b + r, 180.0), (a - r, -b + r, 270.0)):
            pts += [(cy + r * math.cos(math.radians(a0 + 90.0 * i / (k - 1))), cz + r * math.sin(math.radians(a0 + 90.0 * i / (k - 1)))) for i in range(k)]
        return pts

    def loop_prism(secs, cap_last=False):
        V, F = [], []
        m = len(secs[0][1])
        for x, lp in secs:
            V.extend((x, y, z) for (y, z) in lp)
        for j in range(len(secs) - 1):
            for i in range(m):
                a, b = j * m + i, j * m + (i + 1) % m
                F.append((a, b, b + m, a + m))
        if cap_last:
            F.append(tuple(range((len(secs) - 1) * m, len(secs) * m)))
        return V, F
    outer = rrect(hw + t, hh + t, rc + t); inner = rrect(hw, hh, rc)
    m = len(outer)
    V1, F1 = loop_prism([(-t * 0.3, outer), (t * 1.4, outer)])
    V2, F2 = loop_prism([(-t * 0.3, inner), (t * 1.4, inner)])
    V = V1 + V2; F = F1 + [tuple(x + len(V1) for x in f[::-1]) for f in F2]
    for i in range(m):
        F.append((i + len(V1), (i + 1) % m + len(V1), (i + 1) % m, i))
    p.add('lip', 'body', 'htrim', (V, F))
    th = 0.62
    p.add('lining', 'body', 'hlining', loop_prism([(0.0, rrect(hw * 0.995, hh * 0.995, rc)), (dp, rrect(hw * 0.9, hh * th, rc * th))]))
    tp = rrect(hw * 0.9, hh * th, rc * th)
    p.add('throat', 'body', 'hnozzle', ([(dp + t * 0.05, y, z) for (y, z) in tp] + [(dp + t * 0.05, 0.0, 0.0)],
                                       [(len(tp), (i + 1) % len(tp), i) for i in range(len(tp))]))
    for c in range(1, cells):
        y = -hw + w * c / cells
        p.add('vane%d' % c, 'body', 'hmetal', _zblock(t * 0.3, dp * 0.98, y - t * 0.22, y + t * 0.22, -hh * 0.98, hh * 0.98))
    # the sleeve and back block: armoured walls round the lining to the throat, a block behind it seated in the stern
    bh, bz = hw + t * 1.3, hh + t * 1.3
    xs = t * 1.3
    for (y0, y1, z0, z1) in ((-bh, bh, hh + t * 0.2, bz), (-bh, bh, -bz, -hh - t * 0.2), (hw + t * 0.2, bh, -bz, bz), (-bh, -hw - t * 0.2, -bz, bz)):
        p.add('housing', 'mount', 'hgrey2', _zblock(xs, dp + t * 0.2, y0, y1, z0, z1))
    p.add('housingback', 'mount', 'hgrey2', _zblock(dp + t * 0.2, body_len, -bh, bh, -bz, bz, ch=t * 0.4))
    ow, oz = bh + t * 0.35, bz + t * 0.35
    xb = xs + t * 0.4
    for (y0, y1, z0, z1) in ((-ow, ow, bz - t * 0.1, oz), (-ow, ow, -oz, -bz + t * 0.1), (bh - t * 0.1, ow, -bz, bz), (-ow, -bh + t * 0.1, -bz, bz)):
        p.add('band', 'mount', 'htrim', _zblock(xb, xb + t * 1.1, y0, y1, z0, z1))
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=0.55 * (hw + hh), front=P((body_len, 0, 0)),
                 body_r=max(bh, bz), w=w, h=h, rectangular_exit=True,
                 shape='rect', width=w, height=h, aspect=w / max(h, 1e-6),
                 recess=dp * 0.62, inner_r=min(hw * 0.9, hh * th))
    return p
