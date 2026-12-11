"""Self-test for Glasswrights 3D optical-instrument trim (Issue #2916 R2).

Verifies Glasswrights material laws (stack.py) and watertight, zero-floating,
break-safe 3D trim geometry on I15_11 (ithar_GP1).

Run with Blender CPU:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/ithar/identity_selftest.py
  blender -b --threads 4 --python-exit-code 1 <GP1.blend> -P tools/blender/kits/ithar/identity_selftest.py -- --opened
"""
import importlib.util
import json
import os
import sys
from pathlib import Path

os.environ['PC_GPU_MODE'] = 'none'

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
SHEETS = ROOT / 'tools/blender/build_sheets'
R209 = ROOT / 'tools/blender/r209'
RECIPE = ROOT / 'tools/recipe'
for p in (HERE, SHEETS, R209, RECIPE):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def check_stack_laws(stack):
    """Verify every new Glasswright trim material obeys stack material & glow laws."""
    for zone in ('gw_platinum', 'gw_prism_dark', 'gw_pearl', 'gw_silver'):
        assert zone in stack.ZONES, f'missing hull zone {zone} in stack.ZONES'
    assert 'gw_optic_glint' in stack.GLOW, 'missing gw_optic_glint in stack.GLOW'

    plat = stack.LOOK['platinum']
    assert plat['transmission'] == 0.0 and plat['wear'] == 0.0
    assert plat['metallic'] >= 0.85, f'platinum must be on metal side of PBR split: {plat["metallic"]}'
    assert 0.12 <= plat['roughness'] <= 0.30 and 0.18 <= plat['game_roughness'] <= 0.35

    dark = stack.LOOK['prism_dark']
    assert dark['transmission'] == 0.0 and dark['wear'] == 0.0
    assert dark['metallic'] == 0.0, f'prism_dark glass must have metallic 0.0, got {dark["metallic"]}'
    assert dark['roughness'] <= 0.12

    glint = stack.LOOK['optic_glint']
    assert glint['transmission'] == 0.0 and glint['metallic'] == 0.0
    assert 0.15 <= glint['emission'] <= 0.80, f'optic_glint emission out of cap: {glint["emission"]}'
    rgb, power = stack.GLOW['gw_optic_glint']
    assert power <= 0.80 and rgb[2] >= rgb[1] > rgb[0], f'optic_glint must be soft cyan-white under cap: {rgb}, {power}'
    print('PASS stack material laws (transmission=0, zero wear, PBR split, glow cap)')


def _mesh_islands(verts, faces):
    par = list(range(len(verts)))

    def find(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a

    for f in faces:
        r0 = find(f[0])
        for v in f[1:]:
            rv = find(v)
            if rv != r0:
                par[rv] = r0
    groups = {}
    for f in faces:
        groups.setdefault(find(f[0]), []).append(f)
    return list(groups.values())


def check_scene(stack, *, scaled=True):
    sc = bpy.context.scene
    scale = float(sc.get('r209_scale', 1.0)) if scaled else 1.0
    breaks = tuple(sc.get('r209_t_lines', (-4.35 * scale, 4.05 * scale)))
    covered = set(stack.ZONES) | set(stack.GLOW)

    objs = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
    trim_objs = sorted([o for o in objs if o.get('gw_trim')], key=lambda o: o.name)
    assert trim_objs, 'no gw_trim objects found in scene'

    tags = {o.get('gw_trim_part', '') for o in trim_objs}
    expected_tags = {'ribs', 'bezels', 'collars', 'crest', 'forks', 'refract'}
    assert expected_tags <= tags, f'missing trim categories: {expected_tags - tags}'

    # Base blown hull & bridge BVH.
    base_names = {
        'ithar_GP1_port_pane_hull', 'ithar_GP1_stbd_pane_hull',
        'ithar_GP1_bridge_aft', 'ithar_GP1_bridge_fwd',
    }
    base_objs = [o for o in objs if o.name in base_names]
    assert len(base_objs) == 4, f'missing base blown hull objects: {base_names - {o.name for o in base_objs}}'
    bv, bf = [], []
    for o in base_objs:
        off = len(bv)
        mw = o.matrix_world
        bv.extend(mw @ v.co for v in o.data.vertices)
        bf.extend(tuple(off + i for i in p.vertices) for p in o.data.polygons)
    base_bvh = BVHTree.FromPolygons(bv, bf)

    area_eps = 1e-12 if scaled else 1e-10
    pad_eps = 0.005 * scale
    total_tris = 0
    islands = []

    for ob in trim_objs:
        assert ob.get('grp') == 'hull', f'{ob.name}: expected grp=hull, got {ob.get("grp")}'
        assert ob.get('role') == 'hull', f'{ob.name}: expected role=hull, got {ob.get("role")}'
        assert ob.data.materials and ob.data.materials[0] is not None, f'{ob.name}: missing material'
        mname = ob.data.materials[0].name
        assert mname in covered, f'{ob.name}: material {mname} not in stack ZONES/GLOW'
        if mname == 'gw_optic_glint':
            assert ob.get('emissive_zone') == 'gw_optic_glint', f'{ob.name}: missing emissive_zone mark'

        me = ob.data
        me.calc_loop_triangles()
        total_tris += len(me.loop_triangles)

        bm = bmesh.new()
        bm.from_mesh(me)
        nm = sum(1 for e in bm.edges if not e.is_manifold)
        zf = sum(1 for f in bm.faces if f.calc_area() < area_eps)
        bm.free()
        assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
        assert zf == 0, f'{ob.name}: {zf} zero-area faces'

        verts = [ob.matrix_world @ v.co for v in me.vertices]
        faces = [tuple(p.vertices) for p in me.polygons]
        xs = [v.x for v in verts]
        xlo, xhi = min(xs), max(xs)
        for bx in breaks:
            assert not (xlo < bx < xhi), f'{ob.name}: crosses break seam x={bx:.4f} ({xlo:.4f}..{xhi:.4f})'

        for idx_i, fs in enumerate(_mesh_islands(verts, faces)):
            used = sorted({v for f in fs for v in f})
            rmap = {v: k for k, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(rmap[v] for v in f) for f in fs]
            lo = Vector((min(v.x for v in iv), min(v.y for v in iv), min(v.z for v in iv)))
            hi = Vector((max(v.x for v in iv), max(v.y for v in iv), max(v.z for v in iv)))
            ibvh = BVHTree.FromPolygons(iv, if_)
            islands.append(dict(
                name=f'{ob.name}#{idx_i}',
                lo=lo,
                hi=hi,
                bvh=ibvh,
                anchored=bool(ibvh.overlap(base_bvh)),
            ))

    # Propagate anchorage across touching trim assemblies.
    changed = True
    while changed:
        changed = False
        for a in islands:
            if a['anchored']:
                continue
            for b in islands:
                if not b['anchored']:
                    continue
                if any(a['lo'][k] > b['hi'][k] + pad_eps or b['lo'][k] > a['hi'][k] + pad_eps for k in range(3)):
                    continue
                if a['bvh'].overlap(b['bvh']):
                    a['anchored'] = True
                    changed = True
                    break
    floating = [it['name'] for it in islands if not it['anchored']]
    assert not floating, f'floating trim islands ({len(floating)}): {floating[:10]}'

    # Verify dorsal optical astrolabe crest is centered on the aft bridge and clear of O1.
    crest_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'crest']
    assert len(crest_objs) == 7, f'expected 7 crest layer objects, got {len(crest_objs)}'
    crest_pts = [o.matrix_world @ v.co for o in crest_objs for v in o.data.vertices]
    crest_cy = 0.5 * (min(p.y for p in crest_pts) + max(p.y for p in crest_pts))
    crest_cx = 0.5 * (min(p.x for p in crest_pts) + max(p.x for p in crest_pts))
    assert abs(crest_cy) < 0.02 * scale, f'dorsal crest off centerline: y={crest_cy:.5f}'
    assert crest_cx < -1.5 * scale, f'dorsal crest should sit on aft bridge, got x={crest_cx:.4f}'

    # Verify hardpoint normalization X length stays unchanged (~14.46275 -> normalized x in [-0.4703, +0.5245]).
    if scaled:
        ext_xs = [(o.matrix_world @ v.co).x for o in objs for v in o.data.vertices]
        assert abs((max(ext_xs) - min(ext_xs)) - 0.9949) < 0.015, (
            f'unexpected exterior X extent after trim: {min(ext_xs):.4f}..{max(ext_xs):.4f}'
        )

    # Verify recessed bezel glass never pokes proud of its platinum collar along outward normals.
    bezel_glass = sc.objects.get('gw_trim_bezels_glass')
    bezel_plat = sc.objects.get('gw_trim_bezels_platinum')
    assert bezel_glass is not None and bezel_plat is not None
    g_max_y = max(abs((bezel_glass.matrix_world @ v.co).y) for v in bezel_glass.data.vertices)
    p_max_y = max(abs((bezel_plat.matrix_world @ v.co).y) for v in bezel_plat.data.vertices)
    assert p_max_y > g_max_y + 0.01 * scale, (
        f'recessed bezel lens not behind platinum bezel rim ({g_max_y:.5f} vs {p_max_y:.5f})'
    )

    print(
        f'PASS identity_selftest: {len(trim_objs)} trim objs, {len(islands)} islands, '
        f'+{total_tris} tris, 0 non-manifold, 0 zero-faces, 0 break crosses, 0 floating'
    )


def main():
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    stack = _load('ithar_stack_test', HERE / 'stack.py')
    check_stack_laws(stack)
    if '--opened' in args:
        check_scene(stack, scaled=True)
        return
    # Full end-to-end build via sheet_hull.py when run standalone.
    os.environ['R209_SHIP'] = str(RECIPE / 'ships/ithar_GP1.json')
    import sheet_hull
    sheet_hull.build_geometry()
    check_scene(stack, scaled=True)


if __name__ == '__main__':
    main()
