
"""Run with Blender in background mode and --python-exit-code 1.

Optionally pass -- /path/to/D21_23.glb to check an existing pilot export
instead of generating a fresh unbaked stage 7 export in scratch.
"""
import sys
from collections import defaultdict
from math import floor
from pathlib import Path

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS / 'shared'), str(KITS), str(KITS.parent / 'build_sheets')]

from eclipse import parts as eclipse
from hegemony import parts as meridian
from voidsworn import parts as sunward
from surface_layout import area2, edges, inset, intersect, loft_facets, planar_facets, rect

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


def check():
    fine_rings = [[(i / 4, y, z) for _, y, z in rings[0]] for i in range(17)]
    forged = LayoutAudit()
    armour, (rivets, _), courses = sunward.forged_plates(
        fine_rings, [0], (.36, .4), (.03, .08), {'siron': 1}, step_every=4, audit=forged.top)
    assert courses and rivets
    vertices, faces = armour['siron']
    heights = {round(v[2], 5) for v in vertices}
    assert {-.009, .0495, .063, .075, .12375} <= heights, 'missing plate thickness, laps, shoulders or ribs'
    walls = [[Vector(vertices[i]) for i in face] for face in faces if len(face) == 4]
    assert any(min(v.z for v in wall) < 0 and max(v.z for v in wall) > .035
               and abs((wall[1] - wall[0]).cross(wall[2] - wall[0]).normalized().z) < 1e-5
               for wall in walls), 'plates have no exposed standing walls'
    assert max(max(p[1] for p in poly) - min(p[1] for p in poly)
               for _, parts in forged.by_facet.values() for poly, _, _ in parts) <= .33 + 1e-6, 'wide strake'
    assert .12375 < max(p[2] for p in rivets) < .143, 'missing low raised rib rivets'
    assert any(v[1] > .85 for v in rivets) and any(v[1] < -.85 for v in rivets), 'missing edge rivets'
    # A long diagonal crosses several source triangles. Longitudinal and
    # cross-course edges alone would reproduce the run 7 rectangular strakes.
    angled = [(a, b) for _, parts in forged.by_facet.values() for poly, _, _ in parts for a, b in edges(poly)
              if .06 < abs(a[0] - b[0]) and .16 < abs((a[1] - b[1]) / (a[0] - b[0])) < 2.4]
    assert len(angled) >= 12, 'missing interlocking diagonal plate edges'
    forged.prove('Sunward fixture')

    boundary = rect(0, 1.8, 0, .4)
    facets = planar_facets(boundary, 0)
    top = inset(boundary, .0045)
    lap = ([], [])
    repair = sunward._repair_lap(facets, top, .035, 1, lap)
    assert repair and lap[1] and min(v[2] for v in lap[0]) < .035 < max(v[2] for v in lap[0]), 'repair lap is not seated over its plate'
    hatches = sunward._plate_service(facets, top, .035, 1, False, .25, [repair])
    frames = [v for v, f in hatches if f and min(p[2] for p in v) < .035]
    assert len(frames) >= 7 and len(hatches) > len(frames), 'long strake lacks distributed hatch rims and lids'
    centres = sorted((min(x for x, _, _ in v) + max(x for x, _, _ in v)) / 2 for v in frames)
    assert max(b - a for a, b in edges([0, *centres, 1.8]) if b > a) <= .25, 'bare hull between hatch frames'

    flank = loft_facets(fine_rings, 1, 1.)
    strip = rect(0, 1.8, .20, .70)
    service = sunward._plate_service(flank, strip, .035, 1, False, .25)
    # The grille tray has a separate floor and three slats, while the bent
    # pipe's six-sided rings sit over its pad.
    assert any(len(v) == 30 and len(f) == 26 for v, f in service), 'missing raised pipe run'
    assert len(service) >= 24, 'missing flank grille rows'
    welds = sunward._plate_service(facets, top, .035, 1, True, .25)
    assert len(welds) >= 7 and all(min(z for _, _, z in v) < .035 < max(z for _, _, z in v)
                                  for v, _ in welds), 'rib weld is not seated or distributed'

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
    strakes, (studs, _), _ = sunward.forged_plates(fine_rings, [0], (.36, .4), (.03, .08),
                                                  {'siron': 1}, keep=keep)
    for label, meshes in (('Meridian', decks), ('Sunward', {**strakes, 'studs': (studs, [])})):
        points = [Vector(v) for vertices, _ in meshes.values() for v in vertices]
        assert points and all((v - fitting).length >= radius for v in points), f'{label} overlaps the fitting'

    outline = rect(-.48, .48, -.30, .30)
    sight = (-.2, .0, .12, .22)
    roof_audit = LayoutAudit()
    roof, faces = meridian._roof_cells(outline, 0, 1, sight, audit=roof_audit.top)
    assert faces and all(not (sight[0] < x < sight[1] and sight[2] < y < sight[3]) for x, y, _ in roof)
    roof_audit.prove('Meridian roof around sight')

    # Prove the auditor itself reports both faults, using actual emitted cells.
    facet, parts = next(iter(forged.by_facet.values()))
    poly, normal, points = parts[0]
    forged.top(facet, poly, normal.cross(Vector((1, 0, 0))), points)
    broken = forged.findings()
    assert any('rotated' in problem for problem in broken) and any('overlapping' in problem for problem in broken)


def check_pilot_layouts():
    from contextlib import nullcontext
    from unittest.mock import patch
    import bpy
    import kit as sheet_kit
    import variants
    from eclipse import stack
    from ships import hegemony_H10, voidsworn_S10

    for design, kit, name in ((voidsworn_S10, sunward, 'forged_plates'), (hegemony_H10, meridian, 'module_panels')):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        audit = LayoutAudit()
        build = getattr(kit, name)
        roof_audit = LayoutAudit()
        roof = meridian._roof_cells
        watch_roofs = (patch.object(meridian, '_roof_cells', side_effect=lambda *a, **kw: roof(*a, **kw, audit=roof_audit.top))
                       if kit is meridian else nullcontext())
        with (patch.object(sheet_kit, '_load_kit', return_value=kit),
              patch.object(kit, name, side_effect=lambda *a, **kw: build(*a, **kw, audit=audit.top)),
              watch_roofs):
            ship = variants.build(design)
        audit.prove(design.CODE)
        if design == hegemony_H10:
            roof_audit.prove('H10 turret roofs')
            return ship


def check_eclipse_coverage(pilot_glb=None):
    from collections import Counter
    import os
    import tempfile
    from unittest.mock import patch
    from uuid import uuid4

    import bpy
    import kit as sheet_kit
    import variants
    from eclipse import stack
    from eclipse.machining import MIN_FACE_AREA
    from ships import deathless_E12
    from surface_glb_check import RECIPE, export_skin, verify

    planned = []
    checked = {}
    covered = defaultdict(Counter)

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
          patch.object(eclipse, 'finish_surfaces', side_effect=lambda K: finish(K, audit=log))):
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
    for stack, zone in ((sunward_finish, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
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
    check_h10_inlays(check_pilot_layouts())
    check_materials()
    pilot_glb = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else None
    check_eclipse_coverage(pilot_glb)
