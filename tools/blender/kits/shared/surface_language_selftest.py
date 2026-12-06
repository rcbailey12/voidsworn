
"""Run with Blender in background mode and --python-exit-code 1.

Optionally pass -- /path/to/D21_23.glb to check an existing pilot export
instead of generating a fresh unbaked stage 7 export in scratch.
"""
import sys
from collections import defaultdict
from math import dist, floor
from pathlib import Path

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS / 'shared'), str(KITS), str(KITS.parent / 'build_sheets')]

from eclipse import parts as eclipse
from hegemony import parts as meridian
from voidsworn import parts as sunward
from surface_layout import area2, cross, edges, inset, intersect, rect

rings = [[(x, 1., 0.), (x, -1., 0.), (x, -1., -1.), (x, 1., -1.)] for x in (0., 4.)]


class LayoutAudit:
    def __init__(self):
        self.by_facet = {}

    def top(self, facet, polygon, normal, vertices):
        _, parts = self.by_facet.setdefault(id(facet), (facet, []))
        parts.append((polygon, normal, vertices))

    def findings(self):
        broken = []
        for facet, parts in self.by_facet.values():
            bins = defaultdict(list)
            for i, (poly, normal, points) in enumerate(parts):
                if normal.dot(facet.normal) < .999:
                    broken.append(f'plate rotated off face near {points[0]}')
                x0, x1 = min(q[0] for q in poly), max(q[0] for q in poly)
                y0, y1 = min(q[1] for q in poly), max(q[1] for q in poly)
                buckets = [(x, y) for x in range(floor(x0 * 5), floor(x1 * 5) + 1)
                           for y in range(floor(y0 * 5), floor(y1 * 5) + 1)]
                neighbours = {j for b in buckets for j in bins[b]}
                if any(area2(intersect(poly, parts[j][0])) > 2e-7 for j in neighbours):
                    broken.append(f'overlapping plate near {points[0]}')
                for b in buckets:
                    bins[b].append(i)
        return broken

    def prove(self, name):
        broken = self.findings()
        assert self.by_facet, f'{name} did not produce any top faces'
        assert not broken, f'{name}: {len(broken)} layout faults\n' + '\n'.join(broken[:12])
        print(f'PASS R540: {name}, {sum(len(parts) for _, parts in self.by_facet.values())} plate faces; no overlaps or rotated caps')


class TilingAudit:
    """Measure a whole plate in its register, not its triangulation or its bevel."""
    def __init__(self):
        self.rows = defaultdict(list)

    def cell(self, site, along, across, state, *, fitted=False):
        if state == 'plate' and min(along, across) < .055:
            state = 'sliver'
        self.rows[fitted, state].append((site, along, across))

    def report(self, code):
        for fitted in sorted({fitted for fitted, _ in self.rows}):
            rows = {kind: self.rows[fitted, kind] for kind in ('plate', 'gap', 'sliver', 'fitting')}
            mode = f' ({"fitted flank" if fitted else "existing register"})' if code == 'V16_37' else ''
            noun = 'band strips' if code == 'D21_23' else 'plates'
            fittings = f', {len(rows["fitting"])} fitting exclusions' if code.startswith('V') else ''
            print(f'R551 {code}{mode}: {len(rows["plate"]) + len(rows["sliver"])} {noun}; '
                  f'{len(rows["gap"])} untiled gaps, {len(rows["sliver"])} slivers{fittings}')
            for kind in ('gap', 'sliver'):
                for site, dx, dy in rows[kind][:6]:
                    print(f'  {kind} {site}: {dx:.3f} x {dy:.3f}')


def polygon_span(poly):
    """Minimum caliper span, so a tapered plate isn't mistaken for a box."""
    return min((max(cross(a, b, p) / dist(a, b) for p in poly)
                for a, b in edges(poly) if dist(a, b) > 1e-8), default=0.)


def check_sunward_pilot_tiling():
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from ships import voidsworn_S10, voidsworn_V17

    build = sunward.forged_plates
    hull_faces = {0, 13, 2, 11, 3, 10, 4, 9, 6, 7}
    for code, sheet in (('V16_37', voidsworn_S10), ('V17_37', voidsworn_V17)):
        tiling = TilingAudit()
        cover = defaultdict(list)
        aspects = []
        stations = []
        facets = defaultdict(list)   # run 20: every plated facet's cells, to measure what fittings took from it

        def trace(rings, faces, *args, **kw):
            fitted = kw.get('frames') is not None
            hull = set(faces) & hull_faces == set(faces) and len(rings[0]) == 14
            if hull:
                stations.append([r[0][0] for r in rings])
            job = 'hull' if hull else ('lip' if kw.get('clear') == [] else
                                       'spine wall' if len(rings[0]) == 6 and tuple(faces) == (0, 4) else
                                       f'{len(rings[0])}-ring {tuple(faces)}')
            jid = (job, id(rings))

            def cell(face, ends, along, across, state):
                facets[jid, face].append((min(ends), max(ends), along, across, state))
                tiling.cell(f'face {face} at x={min(ends):.2f}..{max(ends):.2f}',
                            along, across, state, fitted=fitted)
                if hull and state in ('plate', 'fitting'):
                    cover[face].append((min(ends), max(ends)))
                if hull and state == 'plate':
                    aspects.append(along / across)
            return build(rings, faces, *args, **kw, audit=cell)

        bpy.ops.wm.read_factory_settings(use_empty=True)
        with (patch.object(sheet_kit, '_load_kit', return_value=sunward),
              patch.object(sunward, 'forged_plates', side_effect=trace)):
            K = variants.build(sheet)
        tiling.report(code)
        assert tiling.rows[False, 'plate'], f'{code}: no original plate register'
        assert not tiling.rows[False, 'gap'] and not tiling.rows[False, 'sliver'], f'{code}: hull gaps or slivers'
        if code != 'V16_37':
            continue
        # Run 19 (Neon 2998 sec 1.4): the Vigil is plated the Hammer's way, on its hull stations, bow to stern.
        assert not any(fitted for fitted, _ in tiling.rows), 'Vigil still uses the fitted square register'
        plate_x = sorted(voidsworn_S10.PLATE_X)
        assert stations and all(sorted(xs) == plate_x for xs in stations), 'Vigil hull plating must break only at PLATE_X'
        assert min(b - a for a, b in zip(plate_x, plate_x[1:])) >= .35, 'Vigil plating rings are the 0.25 loft rings'
        assert set(cover) == hull_faces, f'Vigil hull faces left bare: {sorted(hull_faces - set(cover))}'
        for face, spans in cover.items():
            reach = plate_x[0]
            for lo, hi in sorted(spans):
                assert lo <= reach + .09, f'Vigil face {face} has an untiled band at x={reach:.2f}..{lo:.2f}'
                reach = max(reach, hi)
            assert reach >= plate_x[-1] - .09, f'Vigil face {face} stops short of the bow at x={reach:.2f}'
        aspects.sort()
        long_share = sum(a >= 2.5 for a in aspects) / len(aspects)
        median = aspects[len(aspects) // 2]
        assert long_share >= .6 and median >= 2.5, f'Vigil plates read as tiles: {long_share:.0%} long, median {median:.1f}:1'
        print(f'PASS V16_37 strakes: {len(aspects)} hull plates on {len(plate_x)} stations, '
              f'{long_share:.0%} at 2.5:1 or longer, median {median:.1f}:1, every hull face tiled bow to stern')
        # Run 20 (Neon's r19 look): the hull shell wears the stack material, so a facet whose strakes were dropped around
        # fittings still reported "0 bare". Measure it instead: on every plated facet, the share of strake area that
        # fittings took, and the longest run along the ship with no strake in any lane. Only a recess's own footprint may
        # be cut (the biggest is a battery collar, 0.63 across); a bolt-on fitting sits on unbroken strakes.
        worst_share, worst_run, bad = 0., 0., []
        for (jid, face), cells in facets.items():
            if jid[0].startswith('4-ring (1,)'):
                continue   # the cheek housings carry their own louvres
            plate = sum(a * c for *_, a, c, st in cells if st == 'plate')
            taken = sum(a * c for *_, a, c, st in cells if st == 'fitting')
            lo, hi = min(c[0] for c in cells), max(c[1] for c in cells)
            reach, run, at = lo, 0., lo
            for a, b in sorted((c[0], c[1]) for c in cells if c[4] == 'plate'):
                if a - reach > run:
                    run, at = a - reach, reach
                reach = max(reach, b)
            if hi - reach > run:
                run, at = hi - reach, reach
            share = taken / max(plate + taken, 1e-9)
            worst_share, worst_run = max(worst_share, share), max(worst_run, run)
            if share > .4 or run > .8:
                bad.append(f'{jid[0]} face {face}: fittings took {share:.0%}, bare run {run:.2f} from x={at:.2f}')
        assert not bad, 'Vigil plating dropped around fittings (R551):\n  ' + '\n  '.join(bad[:8])
        lips = {jid for (jid, face), cells in facets.items() if jid[0] == 'lip' and face == 1 and
                any(c[4] == 'plate' for c in cells)}
        assert len(lips) == 4, f'Vigil gun lips with a plated outer face: {len(lips)} of 4'
        wall = [c for (jid, _), cells in facets.items() if jid[0] == 'spine wall' for c in cells if c[4] == 'plate']
        assert wall and max(c[3] for c in wall) < .15, 'Vigil spine block walls need two strake courses'
        print(f'PASS V16_37 R551 drops: fittings take at most {worst_share:.0%} of a plated facet, longest bare run '
              f'{worst_run:.2f}; 4 gun lips plated on the outer face; spine walls in two courses')
        names = {o.name for o in bpy.data.objects}
        for lip in ('upper_p', 'lower_p', 'upper_s', 'lower_s'):
            assert any(n.startswith(f'S10_lip_{lip}_plates_') for n in names), f'Vigil gun lip {lip} is not plated'
        lamps = [f for f in K.features if f['kind'] == 'lamp']
        lit = [f for f in lamps if f['what'] == 'running light']
        assert len(lit) == 4 and len(lamps) == 14, f'Vigil lamps: {len(lit)} lit of {len(lamps)}'
        assert {f['id'] for f in K.features} >= {'BOARD0', 'BOARD1'}, 'Vigil boarding hatch collars missing'
        print('PASS V16_37 fittings: plated gun lips, 2 lit lamps a side, boarding hatch collars at hp_board')

def check_sunward_courses():
    # Hammer dimensions, on the Vigil's close stations. Test the physical
    # slots between strips and the low ribs, not a painted projection.
    unit = .78
    rise = .021 * unit
    rib_rise = .030 * unit
    slat_rings = [[(i / 4, y, z) for _, y, z in rings[0]] for i in range(17)]
    plates, (studs, _), count = sunward.forged_plates(
        slat_rings, [0], (.30, .72), (.018, .040), {'siron': 4}, rr=.018, unit=unit)
    vertices, faces = plates['siron']
    assert count == 16 * 7 and studs, 'missing Vigil slats or edge rivets'
    caps = [[vertices[i] for i in face] for face in faces
            if len(face) == 4 and all(abs(vertices[i][2] - rise) < 1e-6 for i in face)]
    assert len(caps) == count
    assert any(all(abs(vertices[i][2] - rib_rise) < 1e-6 for i in face) for face in faces)
    assert any(min(vertices[i][2] for i in face) < 0 and max(vertices[i][2] for i in face) > 0
               for face in faces), 'a cut seam must expose physical walls'
    by_station = defaultdict(list)
    for cap in caps:
        lo, hi = min(v[0] for v in cap), max(v[0] for v in cap)
        station = floor(lo * 4)
        assert station * .25 < lo < hi < (station + 1) * .25, 'cap crossed a slat seam'
        by_station[station].append((min(v[1] for v in cap), max(v[1] for v in cap)))
    for intervals in by_station.values():
        intervals.sort()
        assert all(left[1] < right[0] for left, right in zip(intervals, intervals[1:])), 'closed strake gap'
    print(f'PASS R540: {count} Sunward slats; open gaps, exposed walls, Hammer depth and raised rivets')

    fitting = Vector((1.83, .11, 0.))
    radius = .22

    def keep(center, reach):
        return (center - fitting).length < radius + reach + .024

    clear, (studs, _), n_clear = sunward.forged_plates(
        slat_rings, [0], (.30, .72), (.018, .040), {'siron': 4}, rr=.018, unit=unit, keep=keep)
    assert 0 < n_clear < count, 'fitting exclusion did not remove slats'
    assert all((Vector(v) - fitting).length >= radius for v in clear['siron'][0] + studs)

    # Exercise the new audit with an uncompensated gap and a real narrow cap.
    audit = TilingAudit()
    audit.cell('unfilled', .16, .3, 'gap', fitted=True)
    audit.cell('narrow', .30, polygon_span(rect(0, .3, 0, .043)), 'plate', fitted=True)
    assert audit.rows[True, 'gap'] and audit.rows[True, 'sliver']


def check():
    check_sunward_courses()
    machined = LayoutAudit()
    meridian_rings = [rings[0], [(2., y, z) for _, y, z in rings[0]], rings[1]]
    modules, count = meridian.module_panels(meridian_rings, [0], t_big=.1, t_small=.05, audit=machined.top)
    heights = [v[2] for mesh in modules.values() for v in mesh[0]]
    assert count >= 16 and .0005 < min(heights) < .001 < max(heights) < .012
    assert any(.0043 < z < .0045 for z in heights), 'missing physically recessed fasteners'
    assert any(.0032 < z < .0034 for z in heights), 'missing milled access pockets'
    machined.prove('Meridian fixture')

    # A fittings exclusion is a footprint constraint, not merely a test
    # against the centre of the plate. Put it just off a cell junction.
    fitting = Vector((1.83, .11, 0.))
    radius = .22

    def keep(center, reach):
        return (center - fitting).length < radius + .6 * reach

    decks, _ = meridian.module_panels(meridian_rings, [0], keep=keep)
    points = [Vector(v) for vertices, _ in decks.values() for v in vertices]
    assert points and all((v - fitting).length >= radius for v in points), 'Meridian overlaps the fitting'

    outline = rect(-.48, .48, -.30, .30)
    sight = (-.2, .0, .12, .22)
    roof_audit = LayoutAudit()
    roof, faces = meridian._roof_cells(outline, 0, 1, sight, audit=roof_audit.top)
    assert faces and all(not (sight[0] < x < sight[1] and sight[2] < y < sight[3]) for x, y, _ in roof)
    roof_audit.prove('Meridian roof around sight')

    # Prove the auditor itself reports both faults, using actual emitted cells.
    facet, parts = next(iter(machined.by_facet.values()))
    poly, normal, points = parts[0]
    machined.top(facet, poly, normal.cross(Vector((1, 0, 0))), points)
    broken = machined.findings()
    assert any('rotated' in problem for problem in broken) and any('overlapping' in problem for problem in broken)


def check_pilot_layouts():
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from ships import hegemony_H10

    bpy.ops.wm.read_factory_settings(use_empty=True)
    audit, roof_audit = LayoutAudit(), LayoutAudit()
    tiling = TilingAudit()
    build, roof = meridian.module_panels, meridian._roof_cells
    cut = meridian._machined_cell

    def cell(facets, polygon, mesh, unit, gap, audit=None, *, solid=False):
        made = cut(facets, polygon, mesh, unit, gap, audit, solid=solid)
        span = polygon_span(polygon)
        if polygon and span > .012 * unit:
            cap = inset(polygon, gap + (.010 if solid else .021) * unit)
            dx = max(p[0] for p in polygon) - min(p[0] for p in polygon)
            z = sum(p[1] for p in polygon) / len(polygon)
            site = f'{"roof" if solid else "hull"} x={polygon[0][0]:.2f}, cross-face={z:.2f}'
            tiling.cell(site, dx, polygon_span(cap) if made else span, 'plate' if made else 'gap')
        return made

    with (patch.object(sheet_kit, '_load_kit', return_value=meridian),
          patch.object(meridian, 'module_panels', side_effect=lambda *a, **kw: build(*a, **kw, audit=audit.top)),
          patch.object(meridian, '_roof_cells', side_effect=lambda *a, **kw: roof(*a, **kw, audit=roof_audit.top)),
          patch.object(meridian, '_machined_cell', side_effect=cell)):
        ship = variants.build(hegemony_H10)
    audit.prove(hegemony_H10.CODE)
    roof_audit.prove('H10 turret roofs')
    tiling.report('H10_23')
    return ship


def check_eclipse_coverage(pilot_glb=None, *, layout_only=False):
    from collections import Counter
    import os
    import tempfile
    from unittest.mock import patch
    from uuid import uuid4

    import bpy
    import kit as sheet_kit
    import variants
    from eclipse import machining, stack
    from eclipse.machining import MIN_FACE_AREA
    from ships import deathless_E12
    from surface_glb_check import RECIPE, export_skin, verify

    planned = []
    checked = {}
    covered = defaultdict(Counter)
    untiled = {}
    tiling = TilingAudit()
    register = machining._register

    def layout(poly, length, band, service):
        cuts = register(poly, length, band, service)
        if not band:
            return cuts
        # The bands are integral skin, not applied plates. Measure the strips
        # left between structural seams across the midpoint of each facet.
        # The thin deburring etches are tooling inside those strips.
        x = (min(p[0] for p in poly) + max(p[0] for p in poly)) / 2
        stops = [a[1] + (b[1] - a[1]) * (x - a[0]) / (b[0] - a[0])
                 for a, b in edges(poly) if min(a[0], b[0]) <= x < max(a[0], b[0])]
        if len(stops) >= 2:
            lo, hi = min(stops), max(stops)
            seams = sorted((min(v[1] for v in cut.mouth), max(v[1] for v in cut.mouth))
                           for cut in cuts if cut.kind == 'band seam' and
                           min(v[0] for v in cut.mouth) < x < max(v[0] for v in cut.mouth))
            for left, right in seams + [(hi, hi)]:
                if left > lo:
                    tiling.cell(f'band chart x={x:.2f}, across={lo:.2f}', length, left - lo, 'plate')
                lo = max(lo, right)
        return cuts

    def log(obj, index, normal, project, cuts):
        region = ('core' if obj.get('part_kind') == 'core' else 'frame' if '_frame_' in obj.name
                  else 'ring' if '_arc_' in obj.name else 'hull')
        face = obj.data.polygons[index]
        mat = obj.data.materials[face.material_index].name
        if mat in stack.GLOW or mat == 'ecore':
            return
        large = face.area >= MIN_FACE_AREA
        # A warped face may have several render facets. Require at least
        # one real cut on the parent face, not across a triangulation edge.
        if large:
            checked[obj.name, index] = checked.get((obj.name, index), False) or bool(cuts)
            untiled[obj.name, index] = untiled.get((obj.name, index), False) or any(
                cut.kind in ('band seam', 'service seam', 'cross seam') for cut in cuts)
        for cut in cuts:
            covered[region][cut.kind] += 1
            centre = sum(cut.floor, Vector((0, 0))) / len(cut.floor)
            # Test the middle and two ends of a slot, not merely a
            # single depressed vertex which could be a stray triangle.
            axis = max(range(2), key=lambda i: max(p[i] for p in cut.floor) - min(p[i] for p in cut.floor))
            ends = min(cut.floor, key=lambda p: p[axis]), max(cut.floor, key=lambda p: p[axis])
            floor_points = [project(p, cut.depth) for p in (centre, *(centre.lerp(end, .70) for end in ends))]
            lip_points = [project((a + b) / 2) for a, b in edges(cut.mouth)]
            planned.append((obj, index, cut.kind, lip_points, floor_points, normal.copy(), cut.depth))

    bpy.ops.wm.read_factory_settings(use_empty=True)
    finish = eclipse.finish_surfaces
    with (patch.object(sheet_kit, '_load_kit', return_value=eclipse),
          patch.object(eclipse, 'finish_surfaces', side_effect=lambda K: finish(K, audit=log)),
          patch.object(machining, '_register', side_effect=layout)):
        ship = variants.build(deathless_E12)
    missed = [f'{obj} face {index}' for (obj, index), cut in checked.items() if not cut]
    assert len(checked) > 0 and not missed, 'large Eclipse faces without cut geometry: ' + ', '.join(missed[:20])
    for region in ('core', 'frame', 'ring'):
        assert covered[region]['access cover'], f'{region}: no recessed covers'
        assert covered[region]['service seam'] or covered[region]['band seam'], f'{region}: no structural seams'
    for arc, _, _ in deathless_E12.ARCS_T:
        for side in ('p', 's'):
            name = f'E12_arc_{arc}_{side}'
            assert any(obj.name == name and kind == 'band seam' for obj, _, kind, *_ in planned), name
    print(f'PASS R549: {len(checked)} large D21_23 faces cut; cage, frames and all eight arcs covered')
    for (obj, index), seamed in untiled.items():
        if not seamed:
            tiling.cell(f'{obj} face {index} without a structural seam', 0., 0., 'gap')
    tiling.report('D21_23')
    if layout_only:
        return

    bpy.context.view_layer.update()
    probes = [(f'{obj.name} face {index}', kind,
               [obj.matrix_world @ p for p in mouth], [obj.matrix_world @ p for p in floor],
               obj.matrix_world.to_3x3().inverted().transposed() @ normal, depth)
              for obj, index, kind, mouth, floor, normal, depth in planned]
    from contract import to_recipe
    import json

    ship_json = RECIPE / 'ships' / 'deathless_E12.json'
    scale = to_recipe(ship, json.loads(ship_json.read_text(encoding='utf-8')))['scale']
    if pilot_glb is None:
        out = Path(os.environ.get('TEMP') or tempfile.gettempdir()) / f'eclipse_surface_{uuid4().hex[:8]}'
        export_skin(ship_json, out)
        pilot_glb = out / 'D21_23.glb'
    verify(pilot_glb, 'D21_23', probes, scale)


def check_h10_inlays(ship):
    from mathutils.bvhtree import BVHTree

    from ships import hegemony_H10

    # Build the real sheet, including its keep-outs, and raycast its outer wedge
    # triangles. Do not use deck_z(), which describes the design, not the mesh.
    objects = ship.coll.objects
    wedge = objects[hegemony_H10.CODE + '_wedge'].data
    wedge.calc_loop_triangles()
    tris = [tuple(t.vertices) for t in wedge.loop_triangles]
    skin = BVHTree.FromPolygons([v.co for v in wedge.vertices], tris, all_triangles=True)
    up = Vector((0, 0, 1))
    samples = []
    strips = set()
    at_break = set()
    n = len(hegemony_H10.ring(hegemony_H10.XB))
    substrates = {
        'wedge_deck': wedge, 'wedge_flank': wedge, 'wedge_belly': wedge,
        'rail_p': objects[hegemony_H10.CODE + '_rail_p'].data,
        'rail_s': objects[hegemony_H10.CODE + '_rail_s'].data,
        'belly_step': objects['H10_belly'].data,
    }
    inlays = 0
    for region, mesh in substrates.items():
        mesh.calc_loop_triangles()
        parent = BVHTree.FromPolygons([v.co for v in mesh.vertices],
                                     [tuple(t.vertices) for t in mesh.loop_triangles], all_triangles=True)
        patches = [ob for ob in objects if ob.name.startswith(f'H10_{region}_panels_')]
        assert patches, f'missing H10 {region} inlays'
        for obj in patches:
            for face in obj.data.polygons:
                # A backwards normal bakes AO into the parent hull, blackening
                # the whole module even though the albedo and UVs are valid.
                assert face.area > 0, f'{obj.name} has a collapsed face'
                near, normal, _, distance = parent.find_nearest(face.center)
                assert near is not None and distance < .012 and face.normal.dot(normal) > .05, (
                    f'{obj.name} face {face.index} disagrees with the parent hull at {tuple(face.center)} '
                    f'(clearance {distance}, normal dot {face.normal.dot(normal) if normal else None}, area {face.area})')
                inlays += 1
    print(f'PASS R540: all {inlays} H10 inlay faces point out of their parent hull')

    for obj in objects:
        if not obj.name.startswith('H10_wedge_deck_panels_'):
            continue
        points = [v.co for v in obj.data.vertices]
        # Face centres also catch a panel that bridges a crease between its vertices.
        points.extend(p.center for p in obj.data.polygons)
        for point in points:
            hit, _, tri, _ = skin.ray_cast(point + 2 * up, -up)
            assert hit is not None, f'H10 inlay misses the wedge at {tuple(point)}'
            strip = frozenset(i % n for i in tris[tri])
            strips.add(strip)
            if abs(point.x - 4.45) < .001:
                at_break.add(strip)
            samples.append((point.z - hit.z, tuple(point)))
    deck = {frozenset((0, 1)), frozenset((17, 0))}
    shoulders = {frozenset((2, 3)), frozenset((15, 16))}
    assert deck | shoulders <= strips, 'missing H10 deck or shoulder coverage'
    low, point = min(samples)
    high, _ = max(samples)
    assert low > 0, f'H10 inlay under the wedge by {-low:.6f} at {point}'
    assert high < .014, f'H10 inlay stands proud of the wedge by {high:.6f}'
    assert at_break, 'missing inlay split at the H10 shoulder break (x=4.45)'
    print(f'PASS R540: H10 deck and shoulders, {len(samples)} samples, clearance {low:.6f} to {high:.6f}')


def check_materials():
    import bpy
    from unittest.mock import patch
    from eclipse import stack as eclipse_finish
    from hegemony import stack as meridian_finish
    from voidsworn import stack as sunward_finish
    from eclipse.machining import BAND_FINISH, CUT_MASK
    from paint_stack import Ctx, node, patchwork, surface_line, zone_material

    mask = bpy.data.images.new('dummy_masks', 4, 4)
    unstyled = object()
    assert patchwork(None, object(), unstyled, 1) == (unstyled, None)
    assert sunward_finish.for_ship('V17_37') is None
    assert sunward_finish.LAYERS['grain'] == 0.
    assert sunward_finish.hull_bump_distance(21.) == .0008 * 1.28
    assert sunward_finish.hull_bump_distance(14.5) == .0008
    vigil = sunward_finish.for_ship('V16_37')
    for stack, zone in ((vigil, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
        swatch = bpy.data.materials.new('ps_' + zone + '_H')
        swatch.use_nodes = True
        ctx = Ctx(swatch.node_tree, mask, stack.SCALE)
        base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
        with patch('paint_stack.surface_line', wraps=surface_line) as lines:
            col, seam = patchwork(ctx, stack, base, 1)
        assert seam is None, f'{zone}: the bake drew a structural seam'
        if stack is meridian_finish:
            assert col != base and lines.call_count == 3  # ink registration bars only
        else:
            assert not lines.called, f'{zone}: the bake still has a projected surface register'
        if stack is eclipse_finish:
            attrs = {n.attribute_name for n in ctx.nt.nodes if n.type == 'ATTRIBUTE'}
            assert attrs == {CUT_MASK, BAND_FINISH}, 'machining finish does not come directly from the cut skin'
        else:
            assert not getattr(ctx, 'tool_profiles', None)
        assert not stack.ZONES[zone].get('rivets', stack.LAYERS['rivets']), zone
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask, 'rivets': mask}, [], None, [])
        assert not any(n.label == 'NORMAL_PATCHWORK_HEIGHT' for n in material.node_tree.nodes)
        orm = next(n for n in material.node_tree.nodes if n.label == 'ORM')
        ao = orm.inputs[0].links[0].from_node
        assert (ao.label == 'TOOL_PROFILE_AO') == (stack is eclipse_finish)
        assert orm.inputs[1].is_linked
    print('PASS R549: paint uses modelled relief, with no projected seams, covers or rivet rows')


if __name__ == '__main__':
    check()
    check_sunward_pilot_tiling()
    check_h10_inlays(check_pilot_layouts())
    check_materials()
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    check_eclipse_coverage(next((arg for arg in args if arg != '--layout-only'), None),
                           layout_only='--layout-only' in args)
