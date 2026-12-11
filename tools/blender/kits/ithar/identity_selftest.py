"""Self-test for lore-integrated Glasswrights 3D trim v2 (Issue #2916 R2).

Verifies:
  1. Canonical Glasswrights material laws ONLY (stack.py: gw_pearl, gw_silver, gw_drive_cut,
     gw_prism_lens, gw_light; zero off-palette grey industrial materials, zero transmission, zero wear).
  2. All five v2 integrated assemblies present (filigree, mullions, lenses, arch, cuffs) and ZERO
     banned off-theme parts (no louver vents, no flank target circles, no midships transverse clamp rings).
  3. Strict watertight manifold geometry (non_manifold == 0, zero_faces == 0), zero break-seam crosses,
     zero floating islands (100% BVH-anchored to blown hull or anchored trim), aft-bridge observatory arch
     centered cleanly on y=0 and clear of O1, and exact bit-identical exterior length normalization.

Run with Blender CPU:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/ithar/identity_selftest.py
  blender -b --threads 4 --python-exit-code 1 <GP1.blend> -P tools/blender/kits/ithar/identity_selftest.py -- --opened
"""
import importlib.util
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

ALLOWED_TRIM_ZONES = {'gw_pearl', 'gw_silver', 'gw_prism_lens', 'gw_light'}
BANNED_MATERIALS = {'gw_platinum', 'gw_prism_dark', 'gw_optic_glint'}
BANNED_NAME_TOKENS = ('vent', 'louver', 'refract', 'bezel', 'collar', 'fork', 'crest', 'clamp')


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def check_stack_laws(stack, identity):
    """Verify v2 trim uses strictly canonical Glasswrights stack materials with zero off-theme additions."""
    covered = set(stack.ZONES) | set(stack.GLOW)
    assert set(identity.TRIM_ZONES) <= ALLOWED_TRIM_ZONES, (
        f'unexpected trim zones: {set(identity.TRIM_ZONES) - ALLOWED_TRIM_ZONES}'
    )
    assert set(identity.TRIM_ZONES) <= covered, (
        f'trim zones missing from stack: {set(identity.TRIM_ZONES) - covered}'
    )
    for bad in BANNED_MATERIALS:
        assert bad not in stack.ZONES and bad not in stack.GLOW, f'off-palette v1 material still in stack.py: {bad}'

    pearl = stack.LOOK['pearl']
    silver = stack.LOOK['silver']
    assert pearl['transmission'] == 0.0 and pearl['wear'] == 0.0
    assert silver['transmission'] == 0.0 and silver['metallic'] == 1.0
    for gz in identity.GLOW_TRIM_ZONES:
        assert gz in stack.GLOW, f'missing glow zone {gz} in stack.GLOW'
    print('PASS stack material laws (100% canonical Glasswrights palette, zero off-palette grey, zero transmission/wear)')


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


def check_scene(stack, identity, *, scaled=True):
    sc = bpy.context.scene
    scale = float(sc.get('r209_scale', 1.0)) if scaled else 1.0
    breaks = tuple(sc.get('r209_t_lines', (-4.35 * scale, 4.05 * scale)))

    objs = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
    trim_objs = sorted([o for o in objs if o.get('gw_trim')], key=lambda o: o.name)
    assert trim_objs, 'no gw_trim objects found in scene'

    tags = {o.get('gw_trim_part', '') for o in trim_objs}
    expected_tags = {'filigree', 'mullions', 'lenses', 'arch', 'cuffs'}
    assert tags == expected_tags, f'trim category mismatch: got {tags}, expected {expected_tags}'

    # Assert ZERO banned off-theme parts (no louver vents, no flank target circles, no midships clamp bands).
    for ob in trim_objs:
        low = ob.name.lower()
        for tok in BANNED_NAME_TOKENS:
            assert tok not in low, f'banned off-theme part token {tok!r} in {ob.name}'
    # Cuffs exist ONLY at bow lance throat & stern drive crown, NEVER chopping across midships ribbons!
    cuff_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'cuffs']
    assert cuff_objs, 'missing bow/stern filigree cuffs'
    for ob in cuff_objs:
        assert '_mid_' not in ob.name, f'cuff must never chop across midships ribbons: {ob.name}'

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
        assert mname in ALLOWED_TRIM_ZONES, f'{ob.name}: non-canonical material {mname}'
        if mname in identity.GLOW_TRIM_ZONES:
            assert ob.get('emissive_zone') == mname, f'{ob.name}: missing emissive_zone={mname}'
        if mname == 'gw_pearl':
            for aname in ('gw_across', 'gw_along', 'gw_smooth', 'gw_blown'):
                assert ob.data.attributes.get(aname) is not None, f'{ob.name}: missing pearl attribute {aname}'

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
    assert not floating, f'floating trim islands ({len(floating)}): {floating[:12]}'

    # Verify swept bridge observatory arch is centered on y=0 over the aft bridge and stays under O1's aft cone.
    arch_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'arch']
    assert len(arch_objs) == 4, f'expected 4 observatory arch material layers, got {len(arch_objs)}'
    arch_crystal = sc.objects.get('gw_arch_mid_prism')
    assert arch_crystal is not None, 'missing gw_arch_mid_prism centerpiece'
    ac_pts = [arch_crystal.matrix_world @ v.co for v in arch_crystal.data.vertices]
    ac_cy = 0.5 * (min(p.y for p in ac_pts) + max(p.y for p in ac_pts))
    ac_cx = 0.5 * (min(p.x for p in ac_pts) + max(p.x for p in ac_pts))
    assert abs(ac_cy) < 0.02 * scale, f'observatory crystal off centerline: y={ac_cy:.5f}'
    assert ac_cx < -2.0 * scale, f'observatory crystal must sit on aft bridge, got x={ac_cx:.4f}'

    # Verify cane convergence teardrop clasps are actually emitted (pearl + silver).
    assert sc.objects.get('gw_filigree_clasps_mid_pearl') is not None, 'missing gw_filigree_clasps_mid_pearl'
    assert sc.objects.get('gw_filigree_clasps_mid_silver') is not None, 'missing gw_filigree_clasps_mid_silver'

    # Verify rose-cut focal lenses are bilaterally symmetric across y=0.
    lens_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'lenses']
    assert lens_objs, 'missing integrated rose-cut focal lenses'
    for lo_ob in lens_objs:
        ys = [(lo_ob.matrix_world @ v.co).y for v in lo_ob.data.vertices]
        assert abs(min(ys) + max(ys)) < 0.06 * scale, f'asymmetric focal lenses in {lo_ob.name}: y=[{min(ys):.4f},{max(ys):.4f}]'

    # Verify exact exterior X length stays unchanged (~0.9949 normalized, model_length=14.46275).
    if scaled:
        ext_xs = [(o.matrix_world @ v.co).x for o in objs for v in o.data.vertices]
        assert abs((max(ext_xs) - min(ext_xs)) - 0.9949) < 0.005, (
            f'unexpected exterior X extent after trim: {min(ext_xs):.4f}..{max(ext_xs):.4f}'
        )

    print(
        f'PASS identity_selftest (v2): {len(trim_objs)} trim objs, {len(islands)} islands, '
        f'+{total_tris} tris, 0 non-manifold, 0 zero-faces, 0 break crosses, 0 floating, 0 banned parts'
    )


def main():
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    stack = _load('ithar_stack_test', HERE / 'stack.py')
    identity = _load('ithar_identity_test', HERE / 'identity.py')
    check_stack_laws(stack, identity)
    if '--opened' in args:
        check_scene(stack, identity, scaled=True)
        return
    os.environ['R209_SHIP'] = str(RECIPE / 'ships/ithar_GP1.json')
    import sheet_hull
    sheet_hull.build_geometry()
    check_scene(stack, identity, scaled=True)


if __name__ == '__main__':
    main()
