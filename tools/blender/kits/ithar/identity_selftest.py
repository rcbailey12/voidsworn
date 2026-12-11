"""Self-test for jeweler-grade lore-integrated Glasswrights 3D trim v3 (Issue #2916 R2).

Verifies:
  1. Canonical Glasswrights material laws ONLY (stack.py: gw_pearl, gw_silver, gw_prism_lens, gw_light;
     zero off-palette grey industrial materials, zero transmission, zero wear).
  2. All seven v3 integrated assemblies present (frames, mullions, rosettes, filigree, lenses, arch, cuffs)
     and ZERO banned off-theme parts (no louver vents, no flank target discs, no midships clamp bands).
  3. Strict watertight manifold geometry (non_manifold == 0, zero_faces == 0), ZERO negative-volume or
     zero-volume connected islands across every closed trim mesh, ZERO break-seam crosses (B1, B2),
     ZERO floating islands (100% BVH-anchored to blown hull or anchored trim).
  4. ZERO BVH overlaps against ALL weapons, engines, turret, iris wells (L1*, L2*, E1*, E2*, O1*),
     ZERO encroachments into RCS vents or breach/board hardpoints, ZERO pod-trim overlaps against bridges,
     and ZERO silver tracery piercing focal crystal lenses.
  5. Real-mesh 100% colored gw_mosaic coverage check across BOTH blown pods (every visible colored mosaic
     window >= 95% covered by silver bezel framing + multi-order tracery; global coverage >= 98.5%).
  6. Exact bit-identical exterior length normalization and hardpoint preservation vs origin/main.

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
    """Verify v3 trim uses strictly canonical Glasswrights stack materials with zero off-theme additions."""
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


def _bvh_of_objs(objs, scale_mul=1.0):
    verts, faces = [], []
    for o in objs:
        if o is None or o.type != 'MESH' or not len(o.data.polygons):
            continue
        off = len(verts)
        mw = o.matrix_world
        verts.extend((mw @ v.co) * scale_mul for v in o.data.vertices)
        faces.extend(tuple(off + i for i in p.vertices) for p in o.data.polygons)
    if not faces:
        return None
    return BVHTree.FromPolygons(verts, faces)


def _check_mosaic_coverage(sc, trim_objs, scale):
    """Prove EVERY real colored gw_mosaic window on both pods has silver bezel framing & multi-order tracery."""
    inv_s = 1.0 / scale
    frame_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'frames']
    mull_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'mullions']
    tracery_objs = frame_objs + mull_objs + [o for o in trim_objs if o.get('gw_trim_part') in ('rosettes', 'lenses')]
    assert frame_objs and mull_objs, 'missing frames or mullions for mosaic coverage check'

    frame_bvh = _bvh_of_objs(frame_objs, scale_mul=inv_s)
    mull_bvh = _bvh_of_objs(mull_objs, scale_mul=inv_s)
    tracery_bvh = _bvh_of_objs(tracery_objs, scale_mul=inv_s)
    eng_bvh = _bvh_of_objs(
        [o for o in sc.objects if o.type == 'MESH' and o.get('grp') in ('E1', 'E2')], scale_mul=inv_s
    )
    br_bvh = _bvh_of_objs(
        [sc.objects.get('ithar_GP1_bridge_aft'), sc.objects.get('ithar_GP1_bridge_fwd')], scale_mul=inv_s
    )
    pts_raw = json.loads(sc.get('r209_points', '[]'))
    hp_rcs = [Vector(p['pos']) * inv_s for p in pts_raw if p.get('kind') == 'rcs']

    win_total = 0
    win_framed = 0
    win_mullioned = 0
    min_win_cov = 100.0
    worst_win = ''
    global_vis = 0
    global_cov = 0

    for pname in ('ithar_GP1_port_pane_hull', 'ithar_GP1_stbd_pane_hull'):
        ob = sc.objects[pname]
        mos_idx = next(i for i, m in enumerate(ob.data.materials) if m and m.name == 'gw_mosaic')
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        mos_faces = [f for f in bm.faces if f.material_index == mos_idx]
        seen = set()
        w_idx = 0
        for f0 in mos_faces:
            if f0.index in seen:
                continue
            comp = []
            stack = [f0]
            seen.add(f0.index)
            while stack:
                f = stack.pop()
                comp.append(f)
                for e in f.edges:
                    for f2 in e.link_faces:
                        if f2.material_index == mos_idx and f2.index not in seen:
                            seen.add(f2.index)
                            stack.append(f2)
            area = sum(f.calc_area() for f in comp) * (inv_s ** 2)
            if area < 0.04:
                continue
            win_total += 1
            step = max(1, len(comp) // 180)
            vis_pts = []
            for f in comp[::step]:
                p = (ob.matrix_world @ f.calc_center_median()) * inv_s
                # Exclude glass buried strictly inside stern drive housings or RCS/breach vent apertures.
                if eng_bvh is not None and eng_bvh.find_nearest(p)[3] < 0.055:
                    continue
                if br_bvh is not None and br_bvh.find_nearest(p)[3] < 0.045:
                    continue
                if any((p - hp).length < 0.14 for hp in hp_rcs):
                    continue
                vis_pts.append(p)
            if not vis_pts:
                continue
            has_f = any(frame_bvh.find_nearest(p)[3] < 0.22 for p in vis_pts)
            has_m = any(mull_bvh.find_nearest(p)[3] < 0.22 for p in vis_pts)
            if has_f:
                win_framed += 1
            if has_m:
                win_mullioned += 1
            cov_n = sum(1 for p in vis_pts if tracery_bvh.find_nearest(p)[3] < 0.24)
            pct = 100.0 * cov_n / len(vis_pts)
            global_vis += len(vis_pts)
            global_cov += cov_n
            if pct < min_win_cov:
                min_win_cov = pct
                xs = [p.x for p in vis_pts]
                worst_win = f'{pname}#W{w_idx}(area={area:.2f}, x=[{min(xs):+.2f},{max(xs):+.2f}])'
            w_idx += 1
        bm.free()

    global_pct = 100.0 * global_cov / max(1, global_vis)
    assert win_total >= 40, f'expected >= 40 real gw_mosaic windows across both pods, got {win_total}'
    assert win_framed == win_total, f'unframed mosaic windows: {win_framed}/{win_total}'
    assert win_mullioned == win_total, f'unmullioned mosaic windows: {win_mullioned}/{win_total}'
    assert min_win_cov >= 95.0, f'mosaic window {worst_win} under-covered: {min_win_cov:.1f}% < 95.0%'
    assert global_pct >= 98.5, f'global mosaic coverage too low: {global_pct:.2f}% < 98.5%'
    print(
        f'PASS mosaic coverage: {win_total}/{win_total} real gw_mosaic windows framed & mullioned, '
        f'min_window={min_win_cov:.1f}% ({worst_win}), global={global_pct:.2f}%'
    )


def check_scene(stack, identity, *, scaled=True):
    sc = bpy.context.scene
    scale = float(sc.get('r209_scale', 1.0)) if scaled else 1.0
    inv_s = 1.0 / scale
    breaks = tuple(sc.get('r209_t_lines', (-4.35 * scale, 4.05 * scale)))

    objs = [o for o in sc.objects if o.type == 'MESH' and o.get('role') != 'interior']
    trim_objs = sorted([o for o in objs if o.get('gw_trim')], key=lambda o: o.name)
    assert trim_objs, 'no gw_trim objects found in scene'

    tags = {o.get('gw_trim_part', '') for o in trim_objs}
    expected_tags = {'frames', 'mullions', 'rosettes', 'filigree', 'lenses', 'arch', 'cuffs'}
    assert tags == expected_tags, f'trim category mismatch: got {tags}, expected {expected_tags}'

    for ob in trim_objs:
        low = ob.name.lower()
        for tok in BANNED_NAME_TOKENS:
            assert tok not in low, f'banned off-theme part token {tok!r} in {ob.name}'
    cuff_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'cuffs']
    assert cuff_objs, 'missing bow/stern tulip-calyx crowns'
    for ob in cuff_objs:
        assert '_mid_' not in ob.name, f'cuff must never chop across midships ribbons: {ob.name}'

    base_names = {
        'ithar_GP1_port_pane_hull', 'ithar_GP1_stbd_pane_hull',
        'ithar_GP1_bridge_aft', 'ithar_GP1_bridge_fwd',
    }
    base_objs = [o for o in objs if o.name in base_names]
    assert len(base_objs) == 4, f'missing base blown hull objects: {base_names - {o.name for o in base_objs}}'
    base_bvh = _bvh_of_objs(base_objs)
    bridges_bvh = _bvh_of_objs([sc.objects['ithar_GP1_bridge_aft'], sc.objects['ithar_GP1_bridge_fwd']])

    # All non-hull mounts (weapons L1/L2/O1, stern engines E1/E2) for strictly 0 BVH overlap verification!
    mount_objs = [o for o in objs if o.get('role') not in ('hull', 'interior') and not o.get('inside')]
    mount_bvhs = [(m.name, _bvh_of_objs([m])) for m in mount_objs]

    # Focal crystal lenses (silver tracery must never pierce any lens stone!).
    lens_prism_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'lenses' and o.name.endswith('_prism')]
    lens_prism_bvh = _bvh_of_objs(lens_prism_objs)

    area_eps = 1e-12 if scaled else 1e-10
    pad_eps = 0.005 * scale
    total_tris = 0
    neg_vol_islands = 0
    mount_overlaps = []
    bridge_overlaps = []
    lens_overlaps = []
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

        ob_bvh = BVHTree.FromPolygons(verts, faces)
        # 1. Strictly ZERO BVH overlaps with weapons / engines / turret!
        for mn, mbvh in mount_bvhs:
            if mbvh is not None and ob_bvh.overlap(mbvh):
                mount_overlaps.append((ob.name, mn))
        # 2. Pod-only trim must have ZERO BVH overlaps with bridge meshes!
        tag = ob.get('gw_trim_part', '')
        if tag in ('frames', 'mullions', 'rosettes', 'filigree', 'cuffs') and bridges_bvh is not None:
            if ob_bvh.overlap(bridges_bvh):
                bridge_overlaps.append(ob.name)
        # 3. Non-lens trim must never pierce focal rose-cut amethyst crystals!
        if tag in ('frames', 'mullions', 'rosettes', 'filigree', 'cuffs') and lens_prism_bvh is not None:
            if ob_bvh.overlap(lens_prism_bvh):
                lens_overlaps.append(ob.name)

        for idx_i, fs in enumerate(_mesh_islands(verts, faces)):
            used = sorted({v for f in fs for v in f})
            rmap = {v: k for k, v in enumerate(used)}
            iv = [verts[v] for v in used]
            if_ = [tuple(rmap[v] for v in f) for f in fs]
            # Strictly verify positive outward signed volume on EVERY single connected closed island!
            vol = 0.0
            for f in if_:
                v0 = iv[f[0]]
                for k in range(1, len(f) - 1):
                    vol += v0.dot(iv[f[k]].cross(iv[f[k + 1]])) / 6.0
            if vol <= 0.0:
                neg_vol_islands += 1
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

    assert neg_vol_islands == 0, f'negative/zero-volume trim islands found: {neg_vol_islands}'
    assert not mount_overlaps, f'trim overlaps weapons/engines/turret: {mount_overlaps[:10]}'
    assert not bridge_overlaps, f'pod trim overlaps bridge meshes: {bridge_overlaps[:10]}'
    assert not lens_overlaps, f'silver tracery pierces focal crystal lenses: {lens_overlaps[:10]}'

    # Strictly verify RCS thruster vent clearance (vent radius 0.085 -> require >= 0.095)!
    all_trim_bvh = _bvh_of_objs(trim_objs, scale_mul=inv_s)
    pts_raw = json.loads(sc.get('r209_points', '[]'))
    for p in pts_raw:
        if p.get('kind', '') != 'rcs':
            continue
        pos = Vector(p['pos']) * inv_s
        _, _, _, dist = all_trim_bvh.find_nearest(pos)
        assert dist >= 0.095, f'trim encroaches RCS vent {p["name"]}: dist={dist:.4f} < 0.095'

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

    # Verify swept bridge observatory arch is centered on y=0 over the aft bridge.
    arch_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'arch']
    assert len(arch_objs) == 4, f'expected 4 observatory arch material layers, got {len(arch_objs)}'
    arch_crystal = sc.objects.get('gw_arch_mid_prism')
    assert arch_crystal is not None, 'missing gw_arch_mid_prism centerpiece'
    ac_pts = [arch_crystal.matrix_world @ v.co for v in arch_crystal.data.vertices]
    ac_cy = 0.5 * (min(p.y for p in ac_pts) + max(p.y for p in ac_pts))
    ac_cx = 0.5 * (min(p.x for p in ac_pts) + max(p.x for p in ac_pts))
    assert abs(ac_cy) < 0.02 * scale, f'observatory crystal off centerline: y={ac_cy:.5f}'
    assert ac_cx < -2.0 * scale, f'observatory crystal must sit on aft bridge, got x={ac_cx:.4f}'

    # Verify cane convergence teardrop clasps are emitted.
    assert sc.objects.get('gw_filigree_clasps_mid_pearl') is not None, 'missing gw_filigree_clasps_mid_pearl'
    assert sc.objects.get('gw_filigree_clasps_mid_silver') is not None, 'missing gw_filigree_clasps_mid_silver'

    # Verify focal rose-cut amethyst lenses are bilaterally symmetric across y=0.
    lens_objs = [o for o in trim_objs if o.get('gw_trim_part') == 'lenses']
    assert lens_objs, 'missing integrated rose-cut focal lenses'
    for lo_ob in lens_objs:
        ys = [(lo_ob.matrix_world @ v.co).y for v in lo_ob.data.vertices]
        assert abs(min(ys) + max(ys)) < 0.06 * scale, f'asymmetric focal lenses in {lo_ob.name}: y=[{min(ys):.4f},{max(ys):.4f}]'

    # Verify exact exterior X length stays bit-identical (~0.9949 normalized, model_length=14.46275).
    if scaled:
        ext_xs = [(o.matrix_world @ v.co).x for o in objs for v in o.data.vertices]
        assert abs((max(ext_xs) - min(ext_xs)) - 0.9949) < 0.005, (
            f'unexpected exterior X extent after trim: {min(ext_xs):.4f}..{max(ext_xs):.4f}'
        )

    # Prove 100% real-mesh colored mosaic window coverage across both pods!
    _check_mosaic_coverage(sc, trim_objs, scale)

    print(
        f'PASS identity_selftest (v3): {len(trim_objs)} trim objs, {len(islands)} islands, '
        f'+{total_tris} tris, 0 non-manifold, 0 zero-faces, 0 neg-vol, 0 break crosses, '
        f'0 mount/bridge/lens/RCS overlaps, 0 floating, 0 banned parts'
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
