
"""R540 shape checks. Run with Blender in background mode and --python-exit-code 1."""
import sys
from collections import defaultdict
from math import ceil, floor
from pathlib import Path

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS / 'shared'), str(KITS), str(KITS.parent / 'build_sheets')]

from eclipse import parts as eclipse
from hegemony import parts as meridian
from voidsworn import parts as sunward
from surface_layout import area2, edges, intersect, rect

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
    vertices, _ = armour['siron']
    assert min(v[2] for v in vertices) < 0 < max(v[2] for v in vertices) <= .131
    assert max(p[2] for p in rivets) > .13, 'missing raised rib rivets'
    assert any(v[1] > .85 for v in rivets) and any(v[1] < -.85 for v in rivets), 'missing edge rivets'
    # A long diagonal crosses several source triangles. Longitudinal and
    # cross-course edges alone would reproduce the run 7 rectangular strakes.
    angled = [(a, b) for _, parts in forged.by_facet.values() for poly, _, _ in parts for a, b in edges(poly)
              if .06 < abs(a[0] - b[0]) and .12 < abs((a[1] - b[1]) / (a[0] - b[0])) < .4]
    assert len(angled) >= 12, 'missing interlocking diagonal plate edges'
    forged.prove('Sunward fixture')

    bands, fasteners, count = eclipse.even_panels(rings, [0], thick=.08, fasteners=True)
    assert count and not any(fasteners)
    for vertices, faces in bands.values():
        assert all(0.0 < p[2] < .001 for p in vertices)
        assert all(len(face) == 4 and max(vertices[i][1] for i in face) - min(vertices[i][1] for i in face) > 1.9
                   for face in faces), 'Eclipse band was split into square tiles'

    machined = LayoutAudit()
    meridian_rings = [rings[0], [(2., y, z) for _, y, z in rings[0]], rings[1]]
    modules, count = meridian.module_panels(meridian_rings, [0], t_big=.1, t_small=.05, audit=machined.top)
    heights = [v[2] for mesh in modules.values() for v in mesh[0]]
    assert count > 2 and .0003 < min(heights) < .001 < max(heights) < .008
    assert any(.0023 < z < .0025 for z in heights), 'missing physically recessed fasteners'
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


def check_eclipse_coverage():
    import bpy
    import variants
    from ships import deathless_E12
    from eclipse import stack

    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(deathless_E12)
    # Measure ship units, not UV units. Exclude emissive/transparent surfaces
    # and engine throats. The inner bay, clamps, frames and the cage still count.
    minimum_area = .32
    count = 0
    misses = []
    by_region = defaultdict(int)
    small_regions = defaultdict(lambda: [0, 0])
    for obj in ship.coll.objects:
        if obj.get('inside') or obj.type != 'MESH' or obj.get('part_kind') == 'engine':
            continue
        mesh = obj.data
        track = mesh.attributes.get('ps_arc_etch')
        along = mesh.attributes.get('ps_arc_along')
        small_region = 'core' if obj.get('part_kind') == 'core' else 'frame' if '_frame_' in obj.name else ''
        for poly in mesh.polygons:
            large = poly.area >= minimum_area
            if not large and (not small_region or poly.area < .002):
                continue
            mat = mesh.materials[poly.material_index].name
            if mat in stack.GLOW or mat == 'ecore':
                continue
            cut = False
            if stack.ZONES.get(mat, {}).get('patchwork', 0) > 0:
                points = [tuple(c / ship.length for c in mesh.vertices[i].co) for i in poly.vertices]
                if track and all(.5 < track.data[i].value < 1.5 for i in poly.loop_indices):
                    uv = [(along.data[i].value, track.data[i].value - 1 + .041) for i in poly.loop_indices]
                else:
                    axes = stack.SERVICE_AXES[max(range(3), key=lambda i: abs(poly.normal[i]))]
                    uv = [tuple(abs(p[i]) if i == 1 else p[i] for i in axes) for p in points]
                cut = any(ceil(min(vals) / pitch - .5) <= floor(max(vals) / pitch - .5)
                          for vals, pitch in zip(zip(*uv), stack.SERVICE_PITCH))
            if cut:
                if large:
                    count += 1
                    region = small_region or ('ring' if '_arc_' in obj.name else 'hull')
                    by_region[region] += 1
            elif large:
                misses.append(f'{obj.name} face {poly.index} ({poly.area:.3f} square units, {mat})')
            if small_region:
                small_regions[small_region][0] += int(cut)
                small_regions[small_region][1] += 1
    assert not misses, f'Eclipse faces above {minimum_area} without tooling:\n' + '\n'.join(misses[:20])
    assert count > 0
    for region in ('core', 'frame'):
        coated, tested = small_regions[region]
        assert coated > 0, f'D21_23 {region} misses the service register across all {tested} sampled faces'
    print(f'PASS R540: D21_23, {count} non-emissive faces above {minimum_area} square units with finish relief {dict(by_region)}')
    print(f'PASS R540: D21_23 service cuts also reach small cage and frame faces {dict(small_regions)}')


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
    from paint_stack import Ctx, node, patchwork, surface_line, zone_material

    mask = bpy.data.images.new('dummy_masks', 4, 4)
    unstyled = object()
    assert patchwork(None, object(), unstyled, 1) == (unstyled, None)
    swatch = bpy.data.materials.new('eclipse_band_swatch')
    swatch.use_nodes = True
    ctx = Ctx(swatch.node_tree, mask, eclipse_finish.SCALE)
    base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
    with patch('paint_stack.surface_line', wraps=surface_line) as lines:
        _, cuts = patchwork(ctx, eclipse_finish, base, 1)
    pitches = [call.args[2] for call in lines.call_args_list]
    assert len(set(pitches[:5])) == 1, 'Eclipse must keep fine cuts parallel to the original three'
    pu, pv = eclipse_finish.SERVICE_PITCH
    assert pitches[8:] == [pu, pv, pv, pu, pv], 'Eclipse service details left their two-axis register'
    assert max(call.args[3] for call in lines.call_args_list[3:5]) < lines.call_args_list[0].args[3]
    assert cuts is not None, 'Eclipse still needs recessed etches'
    # Meridian bands come from the sheet. Supply one for the synthetic hull.
    meridian_finish.module_bands = lambda: [(-.1, .1, -.2, .2, -.3, .3, -.01, .01)]
    for stack, zone in ((sunward_finish, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask, 'rivets': mask}, [], None, [])
        heights = [node for node in material.node_tree.nodes if node.label == 'NORMAL_PATCHWORK_HEIGHT']
        assert len(heights) == 1 and heights[0].outputs[0].is_linked
        assert all(link.to_node.operation == 'SUBTRACT' for link in heights[0].outputs[0].links)
        # Tool profiles must reach the exported map channels, not only the
        # Base Color socket used by the procedural preview.
        orm = next(node for node in material.node_tree.nodes if node.label == 'ORM')
        ao = orm.inputs[0].links[0].from_node
        assert ao.label == 'TOOL_PROFILE_AO' and all(socket.is_linked for socket in ao.inputs[:2]), (
            'tool AO is not combined with geometry AO')
        bump = next(node for node in material.node_tree.nodes if node.type == 'BUMP')
        assert bump.inputs['Height'].is_linked and orm.inputs[1].is_linked
    print('PASS R540: all three default material graphs bake shaped tooling into the normal, AO and roughness maps')


if __name__ == '__main__':
    check()
    check_h10_inlays(check_pilot_layouts())
    check_eclipse_coverage()
    check_materials()

