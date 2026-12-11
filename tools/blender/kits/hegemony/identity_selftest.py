"""Issue 2916 R2: Meridian Directorate 3D sculptural trim selftest (H10_23 pilot).

Run with Blender in background mode (CPU only, --threads 4) and --python-exit-code 1:
  blender -b --factory-startup --threads 4 --python-exit-code 1 -P tools/blender/kits/hegemony/identity_selftest.py
"""
import json
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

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
from ships import hegemony_H10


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


def _check_h10_trim(covered):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K = variants.build(hegemony_H10)
    bpy.context.view_layer.update()

    objs = [o for o in K.coll.objects if o.type == 'MESH']
    by_name = {o.name: o for o in objs}

    fs_objs = sorted([o for o in objs if o.name.startswith('H10_fs_')], key=lambda o: o.name)
    win_objs = sorted([o for o in objs if o.name.startswith(('FW', 'FR'))], key=lambda o: o.name)
    assert len(fs_objs) >= 60, f'expected full Meridian 3D trim object suite, got {len(fs_objs)}'
    assert len(win_objs) >= 20, f'expected recessed viewport clusters, got {len(win_objs)}'

    # Verify all 5 pillars are present on H10.
    for prefix, label in (
        ('H10_fs_rail_', 'chamfer bevel rails'),
        ('H10_fs_louver_', 'recessed 3D louver banks'),
        ('H10_fs_collar_', 'stepped module collar bands'),
        ('H10_fs_shoulder_', 'prow/stern shoulder collars'),
        ('H10_fs_cmdframe_', 'command deck armor frame'),
        ('H10_fs_regplate_', 'flank hull registry frames'),
        ('H10_fs_crest_', 'foredeck Meridian insignia crest'),
        ('H10_fs_trim_win_', 'architectural viewport surrounds'),
        ('H10_fs_marker_', 'restrained naval approach markers'),
    ):
        found = [o for o in fs_objs if o.name.startswith(prefix)]
        assert found, f'missing Meridian trim pillar: {label} ({prefix}*)'

    # Watertight manifold, zero degenerate faces, valid stack material, and grp='hull' checks.
    total_trim_tris = 0
    for ob in fs_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', (
            f'{ob.name}: expected grp=hull role=hull, got grp={ob.get("grp")} role={ob.get("role")}')
        mat_name = ob.data.materials[0].name if ob.data.materials else ''
        assert mat_name in covered, f'{ob.name}: material {mat_name!r} not covered by hegemony stack'
        non_man, zero_f, nf = _mesh_quality(ob)
        assert nf > 0, f'{ob.name}: empty mesh'
        assert non_man == 0, f'{ob.name}: {non_man} non-manifold edges'
        assert zero_f == 0, f'{ob.name}: {zero_f} zero-area faces'
        ob.data.calc_loop_triangles()
        total_trim_tris += len(ob.data.loop_triangles)

    for ob in win_objs:
        non_man, zero_f, nf = _mesh_quality(ob)
        assert nf > 0 and non_man == 0 and zero_f == 0, (
            f'{ob.name}: bad viewport mesh (nf={nf}, non_man={non_man}, zero_f={zero_f})')

    # Port/starboard symmetry check on paired _p / _s trim objects (excluding FR* windows whose rail breach anchors alternate).
    for ob in fs_objs:
        if '_p_' in ob.name:
            mir = ob.name.replace('_p_', '_s_')
            assert mir in by_name, f'missing starboard mirror for {ob.name}: {mir}'
            ob_s = by_name[mir]
            assert len(ob.data.polygons) == len(ob_s.data.polygons), (
                f'asymmetric face count: {ob.name} ({len(ob.data.polygons)}) vs {mir} ({len(ob_s.data.polygons)})')

    # Break-seam safety: no rail island, louver, crest, or frame crosses transverse break seams B-1, B-2, B-3.
    seams = [r['x'] for r in K.inside if r.get('kind') == 'break' and r.get('orient', 'trans') == 'trans']
    assert len(seams) == 3, f'expected 3 transverse break seams on H10, got {seams}'
    seam_checked = [o for o in fs_objs if o.name.startswith((
        'H10_fs_rail_', 'H10_fs_louver_', 'H10_fs_crest_', 'H10_fs_cmdframe_', 'H10_fs_regplate_',
    ))]
    for ob in seam_checked:
        for x0, x1 in _island_x_ranges(ob):
            for sx in seams:
                assert not (x0 < sx - 0.02 and x1 > sx + 0.02), (
                    f'{ob.name}: island [{x0:.3f}, {x1:.3f}] crosses transverse break seam x={sx:.3f}')

    # Every crest piece must sit firmly on the dorsal foredeck ahead of H1 and behind the bow ion opening.
    crest_objs = [o for o in fs_objs if o.name.startswith('H10_fs_crest_')]
    crest_xs = [(o.matrix_world @ v.co).x for o in crest_objs for v in o.data.vertices]
    assert min(crest_xs) > 8.32 and max(crest_xs) < 9.45, (
        f'foredeck crest x span [{min(crest_xs):.3f}, {max(crest_xs):.3f}] encroaches on H1 (8.28) or ion opening (9.50)')

    # Zero-floating / zero-clash verification via the sheet kit's own clash.run() (DRESS, CLASH, CROSS, SWEEP, EXIT, etc.).
    with tempfile.TemporaryDirectory(prefix='meridian_trim_fit_') as tmp:
        fit = clash.run(K, tmp, hegemony_H10.CODE, hegemony_H10.LENGTH, verbose=False)
    counts = fit.get('counts', {})
    bad_checks = {k: v for k, v in counts.items() if v > 0}
    assert not bad_checks, f'H10 clash/fit failures: {bad_checks}; first={fit.get("clashes", [])[:6]}'

    # Recipe contract + stage-4 plumbing audit check.
    ship_json = json.loads((RECIPE / 'ships' / 'hegemony_H10.json').read_text(encoding='utf-8'))
    rec = contract.to_recipe(K, ship_json)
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
    assert not au['problems'] and not au['crossing_break_lines'], f'stage4 audit failed: {au}'

    print(f'PASS identity_selftest: H10_23 Meridian 3D trim ({len(fs_objs)} trim objs, {total_trim_tris} tris, '
          f'0 non-manifold, 0 zero-faces, 0 clash/dress/cross/sweep/exit, contract length={rec["model_length"]}, '
          f'stage4 audit PASS)', flush=True)


if __name__ == '__main__':
    covered = _check_stack()
    _check_h10_trim(covered)
