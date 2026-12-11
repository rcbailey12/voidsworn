"""Issue 2916 R2: Meridian Directorate 3D sculptural trim selftest (all 5 capital ships).

Covers H7_23 (Picket), H8_23 (Cordon), H9_23 (Spineguard), H10_23 (Dominion), and H4_11 (Iron Mandate).

Run with Blender in background mode (CPU only, --threads 4) and --python-exit-code 1:
  blender -b --factory-startup --threads 4 --python-exit-code 1 -P tools/blender/kits/hegemony/identity_selftest.py
Optional ship filter after `--`, e.g.: `-- hegemony_H7 hegemony_H8`
"""
import importlib
import json
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

HERE = Path(__file__).resolve().parent
SHEETS = HERE.parents[1] / 'build_sheets'
SHARED = HERE.parent / 'shared'
RECIPE = HERE.parents[2] / 'recipe'
for p in (SHEETS, HERE, SHARED, RECIPE):
    sp = str(p)
    if sp not in sys.path:
        sys.path.insert(0, sp)

import clash
import contract
import parts as heg_parts
import plumbing
import stack as heg_stack
import variants


SHIP_SPECS = {
    'hegemony_H7': dict(
        code='H7_23',
        prefix='H7_fs_',
        min_trim_objs=80,
        pillars=(
            ('H7_fs_rail_', 'chamfer bevel rails'),
            ('H7_fs_louver_', 'recessed 3D louver banks'),
            ('H7_fs_collar_', 'stepped module collar bands'),
            ('H7_fs_shoulder_', 'prow/stern shoulder collars'),
            ('H7_fs_cmdframe', 'command deck armor frame'),
            ('H7_fs_regplate_', 'flank hull registry frames'),
            ('H7_fs_crest_', 'foredeck Meridian insignia crest'),
            ('H7_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('H7_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=2,
        model_length=6.504,
        muzzles=5,
        guns=2,
        engines=2,
        bays=0,
        points=11,
        min_rcs=6,
    ),
    'hegemony_H8': dict(
        code='H8_23',
        prefix='H8_fs_',
        min_trim_objs=100,
        pillars=(
            ('H8_fs_rail_', 'chamfer bevel rails'),
            ('H8_fs_louver_', 'recessed 3D louver banks'),
            ('H8_fs_collar_', 'stepped module collar bands'),
            ('H8_fs_shoulder_', 'prow/step/stern shoulder collars'),
            ('H8_fs_cmdframe', 'command deck armor frame'),
            ('H8_fs_regplate_', 'flank hull registry frames'),
            ('H8_fs_crest_', 'foredeck Meridian insignia crest'),
            ('H8_fs_trim_win_', 'architectural viewport surrounds'),
            ('H8_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('H8_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=2,
        model_length=9.5,
        muzzles=3,
        guns=2,
        engines=2,
        bays=0,
        points=14,
        min_rcs=8,
    ),
    'hegemony_H9E': dict(
        code='H9_23',
        prefix='H9E_fs_',
        min_trim_objs=100,
        pillars=(
            ('H9E_fs_rail_', 'chamfer bevel rails'),
            ('H9E_fs_louver_', 'recessed 3D louver banks'),
            ('H9E_fs_collar_', 'stepped module collar bands'),
            ('H9E_fs_shoulder_', 'bow/stern shoulder collars'),
            ('H9E_fs_hoop_', 'capacitor hoop titanium crowns'),
            ('H9E_fs_cmdframe', 'command deck armor frame'),
            ('H9E_fs_regplate_', 'flank hull registry frames'),
            ('H9E_fs_crest_', 'spinal Meridian insignia crest'),
            ('H9E_fs_trim_win_', 'architectural viewport surrounds'),
            ('H9E_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('H9E_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=2,
        model_length=14.48,
        muzzles=5,
        guns=3,
        engines=4,
        bays=2,
        points=9,
        min_rcs=2,
    ),
    'hegemony_H10': dict(
        code='H10_23',
        prefix='H10_fs_',
        min_trim_objs=60,
        pillars=(
            ('H10_fs_rail_', 'chamfer bevel rails'),
            ('H10_fs_louver_', 'recessed 3D louver banks'),
            ('H10_fs_collar_', 'stepped module collar bands'),
            ('H10_fs_shoulder_', 'prow/stern shoulder collars'),
            ('H10_fs_cmdframe_', 'command deck armor frame'),
            ('H10_fs_regplate_', 'flank hull registry frames'),
            ('H10_fs_crest_', 'foredeck Meridian insignia crest'),
            ('H10_fs_trim_win_', 'architectural viewport surrounds'),
            ('H10_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=3,
        model_length=21.18,
        muzzles=9,
        guns=5,
        engines=4,
        bays=1,
        points=15,
        min_rcs=6,
        win_prefixes=('FW', 'FR'),
        crest_x_bounds=(8.32, 9.45),
    ),
    'hegemony_IM5': dict(
        code='H4_11',
        prefix='IM5_fs_',
        min_trim_objs=120,
        pillars=(
            ('IM5_fs_rail_', 'chamfer bevel rails'),
            ('IM5_fs_louver_', 'recessed 3D louver banks'),
            ('IM5_fs_collar_', 'stepped module collar bands'),
            ('IM5_fs_shoulder_', 'prow/stern shoulder collars'),
            ('IM5_fs_cmdframe', 'bow command armor frame'),
            ('IM5_fs_regplate_', 'flank hull registry frames'),
            ('IM5_fs_crest_', 'flagship Meridian insignia crest'),
            ('IM5_fs_trim_win_', 'architectural viewport surrounds'),
            ('IM5_fs_gallery_', 'recessed cool-blue optical slit galleries'),
            ('IM5_fs_marker_', 'restrained naval approach markers'),
        ),
        seams=4,
        model_length=31.18,
        muzzles=9,
        guns=5,
        engines=6,
        bays=0,
        points=17,
        min_rcs=6,
    ),
}


def _mesh_quality(obj):
    """Return (non_manifold_edges, zero_area_faces, face_count)."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    non_man = sum(1 for e in bm.edges if not e.is_manifold)
    zero_f = sum(1 for f in bm.faces if f.calc_area() < 1e-10)
    nf = len(bm.faces)
    bm.free()
    return non_man, zero_f, nf


def _island_x_ranges(obj):
    """Return [(x_min, x_max), ...] for each connected mesh island in world space."""
    mw = obj.matrix_world
    verts = [mw @ v.co for v in obj.data.vertices]
    faces = [tuple(p.vertices) for p in obj.data.polygons]
    if not faces:
        return []
    parent = list(range(len(verts)))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for f in faces:
        r0 = find(f[0])
        for v in f[1:]:
            rv = find(v)
            if rv != r0:
                parent[rv] = r0
    groups = {}
    for f in faces:
        groups.setdefault(find(f[0]), set()).update(f)
    out = []
    for vs in groups.values():
        xs = [verts[i].x for i in vs]
        out.append((min(xs), max(xs)))
    return out


def _check_stack():
    covered = set(heg_stack.ZONES) | set(heg_stack.GLOW)
    for zone in ('hbevel', 'hgunmetal', 'hinlay', 'htrim', 'hmetal', 'hgrey', 'hgrey2', 'hpanel', 'dark'):
        assert zone in heg_stack.ZONES, f'hegemony stack missing zone {zone}'
        assert zone in heg_stack.SURFACE_DUTIES, f'hegemony stack missing SURFACE_DUTIES[{zone}]'
        if zone != 'dark':
            assert zone in heg_parts.MATS, f'hegemony parts.MATS missing zone {zone}'
    for zone in ('hbevel', 'hgunmetal', 'hinlay'):
        z = heg_stack.ZONES[zone]
        assert z['metal'] >= 0.80, f'{zone}: expected bare metallic alloy >= 0.80, got {z["metal"]}'
        assert z['rust'] == 0, f'{zone}: Meridian never rusts'
        assert z['hi'][2] >= z['hi'][0], f'{zone}: expected cool naval steel/titanium hue (B >= R), got {z["hi"]}'
        assert zone in heg_parts.METALLIC, f'{zone}: missing from parts.METALLIC'
    assert heg_stack.ZONES['hbevel']['rough'] < heg_stack.ZONES['hgunmetal']['rough']
    assert max(heg_stack.ZONES['hbevel']['hi']) > max(heg_stack.ZONES['hgunmetal']['hi'])
    assert 'hblue' in heg_stack.GLOW and 'hwin' in heg_stack.GLOW
    assert 'hblue' in heg_stack.GLOW_HULL and 'hwin' in heg_stack.GLOW_HULL
    em = heg_stack.emissive_audit('.', '_no_map')
    assert em['pass'], f'hegemony stack emissive_audit failed: {em}'
    print('PASS stack: hbevel, hgunmetal, hinlay metallic cool-alloy zones and emissive audit clean', flush=True)
    return covered


def _check_ship(ship_name, spec, covered):
    mod = importlib.import_module(f'ships.{ship_name}')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K = variants.build(mod)
    bpy.context.view_layer.update()

    objs = [o for o in K.coll.objects if o.type == 'MESH']
    by_name = {o.name: o for o in objs}
    pfx = spec['prefix']
    fs_objs = sorted([o for o in objs if o.name.startswith(pfx)], key=lambda o: o.name)
    assert len(fs_objs) >= spec['min_trim_objs'], (
        f'{ship_name}: expected >= {spec["min_trim_objs"]} trim objs, got {len(fs_objs)}')

    # Verify all Meridian trim pillars are present.
    for p_pfx, label in spec['pillars']:
        found = [o for o in fs_objs if o.name.startswith(p_pfx)]
        assert found, f'{ship_name}: missing Meridian trim pillar: {label} ({p_pfx}*)'

    # Watertight manifold, zero degenerate faces, valid stack material, and grp='hull' checks.
    total_trim_tris = 0
    for ob in fs_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', (
            f'{ship_name}/{ob.name}: expected grp=hull role=hull, got grp={ob.get("grp")} role={ob.get("role")}')
        mat_name = ob.data.materials[0].name if ob.data.materials else ''
        assert mat_name in covered, f'{ship_name}/{ob.name}: material {mat_name!r} not covered by hegemony stack'
        non_man, zero_f, nf = _mesh_quality(ob)
        assert nf > 0, f'{ship_name}/{ob.name}: empty mesh'
        assert non_man == 0, f'{ship_name}/{ob.name}: {non_man} non-manifold edges'
        assert zero_f == 0, f'{ship_name}/{ob.name}: {zero_f} zero-area faces'
        ob.data.calc_loop_triangles()
        total_trim_tris += len(ob.data.loop_triangles)

    if 'win_prefixes' in spec:
        win_objs = sorted([o for o in objs if o.name.startswith(spec['win_prefixes'])], key=lambda o: o.name)
        assert len(win_objs) >= 20, f'{ship_name}: expected recessed viewport clusters, got {len(win_objs)}'
        for ob in win_objs:
            non_man, zero_f, nf = _mesh_quality(ob)
            assert nf > 0 and non_man == 0 and zero_f == 0, (
                f'{ship_name}/{ob.name}: bad viewport mesh (nf={nf}, non_man={non_man}, zero_f={zero_f})')

    # Port/starboard symmetry check on paired _p_ / _s_ trim objects.
    for ob in fs_objs:
        if '_p_' in ob.name:
            mir = ob.name.replace('_p_', '_s_')
            assert mir in by_name, f'{ship_name}: missing starboard mirror for {ob.name}: {mir}'
            ob_s = by_name[mir]
            assert len(ob.data.polygons) == len(ob_s.data.polygons), (
                f'{ship_name}: asymmetric face count: {ob.name} ({len(ob.data.polygons)}) vs {mir} ({len(ob_s.data.polygons)})')

    # Break-seam safety: no rail island, louver, crest, gallery, or frame crosses any transverse break seam.
    seams = [r['x'] for r in K.inside if r.get('kind') == 'break' and r.get('orient', 'trans') == 'trans']
    assert len(seams) == spec['seams'], f'{ship_name}: expected {spec["seams"]} transverse break seams, got {seams}'
    seam_prefixes = tuple(pfx + t for t in ('rail_', 'louver_', 'crest_', 'cmdframe', 'aftframe', 'regplate_', 'gallery_'))
    for ob in fs_objs:
        if not ob.name.startswith(seam_prefixes):
            continue
        for x0, x1 in _island_x_ranges(ob):
            for sx in seams:
                assert not (x0 < sx - 0.02 and x1 > sx + 0.02), (
                    f'{ship_name}/{ob.name}: island [{x0:.3f}, {x1:.3f}] crosses transverse break seam x={sx:.3f}')

    if 'crest_x_bounds' in spec:
        lo_x, hi_x = spec['crest_x_bounds']
        crest_objs = [o for o in fs_objs if o.name.startswith(pfx + 'crest_')]
        crest_xs = [(o.matrix_world @ v.co).x for o in crest_objs for v in o.data.vertices]
        assert min(crest_xs) > lo_x and max(crest_xs) < hi_x, (
            f'{ship_name}: crest x span [{min(crest_xs):.3f}, {max(crest_xs):.3f}] outside ({lo_x}, {hi_x})')

    # #3140 RCS / thruster hardpoints preserved with mouths & directions intact.
    rcs_pts = [p for p in K.points if p.get('kind') == 'rcs']
    assert len(rcs_pts) >= spec['min_rcs'], f'{ship_name}: expected >= {spec["min_rcs"]} RCS hardpoints, got {len(rcs_pts)}'
    for rp in rcs_pts:
        assert rp.get('mouths') and rp.get('mouth_dir'), f'{ship_name}: RCS point {rp.get("name")} missing #3140 mouths/dir'

    # Zero-floating / zero-clash verification via clash.run() across all 11 checks.
    with tempfile.TemporaryDirectory(prefix=f'meridian_trim_fit_{ship_name}_') as tmp:
        fit = clash.run(K, tmp, mod.CODE, mod.LENGTH, verbose=False)
    counts = fit.get('counts', {})
    bad_checks = {k: v for k, v in counts.items() if v > 0}
    assert not bad_checks, f'{ship_name} clash/fit failures: {bad_checks}; first={fit.get("clashes", [])[:6]}'

    # Recipe contract + exact model_length / hardpoint preservation + stage-4 plumbing audit.
    ship_json = json.loads((RECIPE / 'ships' / f'{ship_name}.json').read_text(encoding='utf-8'))
    rec = contract.to_recipe(K, ship_json)
    assert abs(rec['model_length'] - spec['model_length']) < 1e-4, (
        f'{ship_name}: model_length drifted: got {rec["model_length"]}, expected {spec["model_length"]}')
    for key in ('muzzles', 'guns', 'engines', 'bays', 'points'):
        assert rec[key] == spec[key], f'{ship_name}: contract {key} changed: got {rec[key]}, expected {spec[key]}'

    sc = bpy.context.scene
    sc_objs = [o for o in sc.objects if o.type == 'MESH']
    hull_objs = [o for o in sc_objs if o.get('role') == 'hull']
    part_objs = [o for o in sc_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None)
            for g in json.loads(sc.get('r209_guns', '[]'))]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_line = tuple(sc.get('r209_l_line', ()))
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else ([l_line] if l_line else [])
    au = plumbing.audit(hull_objs, part_objs, guns, t_lines=tuple(sc['r209_t_lines']),
                        l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{ship_name}: stage4 audit failed: {au}'

    print(f'PASS identity_selftest: {spec["code"]} ({ship_name}) '
          f'({len(fs_objs)} trim objs, {total_trim_tris} tris, 0 nm, 0 zf, '
          f'0 clash/dress/cross/sweep/exit, len={rec["model_length"]}, '
          f'rcs={len(rcs_pts)}, stage4 PASS)', flush=True)


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    targets = argv if argv else list(SHIP_SPECS.keys())
    covered = _check_stack()
    for name in targets:
        assert name in SHIP_SPECS, f'unknown Meridian capital sheet: {name}'
        _check_ship(name, SHIP_SPECS[name], covered)
