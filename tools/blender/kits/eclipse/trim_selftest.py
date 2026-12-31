"""Eclipse sculptural 3D trim fleet selftest (Issue #2916 R2 + #1988 E14 torp F).

Run with Blender 4.5.14 CPU in background mode:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/eclipse/trim_selftest.py

Optional flags after `--`:
  --compare-ref <git-ref>   Build baseline live from <git-ref> via `git show` and assert exact parity
                            against both the live git ref and trim_main_baseline.json (e.g. origin/main)
  --write-baseline <ref>    Regenerate trim_main_baseline.json from <ref> (default origin/main) and exit

Verifies across all 5 Eclipse capital ship build sheets AND all 3 Godot variants (8 recipes total):
  - deathless_E13 (D9_23 Mote Frigate: base d_scythe + variant d_scythe_s)
  - deathless_E14 (D20_23 Flare Destroyer: base d_jackal + variant d_jackal_h, incl. #1988 torp F)
  - deathless_E12 (D21_23 Zenith Cruiser: base d_harvester + variant d_harvester_t)
  - deathless_E11 (D22_23 The Unsetting Flagship Tomb-ark: base d_boss)
  - deathless_E15 (E15 Totality Battleship: base d_totality)

Checks on every build (all 8 recipes):
  - All new trim objects (E1*_trim_*, E1*_fs_*) are closed manifold meshes (non_manifold == 0, zero_faces == 0)
  - Every trim mesh island is seated solidly on the hull (zero floating trim, connected to main hull masses)
  - Direct per-object-pair BVH overlap test: every trim mesh vs every non-hull fitting/weapon/turret/launcher/
    engine/RCS/part mesh (never masked by clash.py grouping!) and vs host hull sglass bezels/pockets
  - Every trim material is covered by eclipse/stack.py ZONES | GLOW, with local ps_frame in the hull's domain
  - Strict R372 violet-only unbaked preview emitters AND stack palette: explicit material-name classification
    FIRST (requiring all 3 glow mats corona/lens/ecore with B > R > G, and asserting em_strength == 0.0 FIRST
    on every non-glow coat so an emissive etrim/eobs/esmoke/sglass coat always fails)
  - Nonzero trim lens ports asserted per hull + exact triangle-surface BVH breach-anchor clearance
  - Full clash.py fit check: zero trim clashes, zero new CLASH hits, and per-weapon ARC & SWEEP blocked-bearing
    sets compared directly against origin/main on ALL 5 base hulls AND ALL 3 variants (zero new blocked bearings)
  - Explicit weapon_match.run() PASS (0 problems) on ALL 8 recipes (including E14 d_jackal & d_jackal_h torp F)
  - True full unrounded hardpoint parity (<= 1e-6) against origin/main on K.points (using p['name']),
    r209_points, r209_hp (muzzles, engines, bays, RCS mouths/dirs/radii), and r209_guns, plus Stage 4 audit
"""
import io
import json
import math
import os
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
KITS = HERE.parent
SHEETS = KITS.parent / 'build_sheets'
RECIPE = KITS.parents[1] / 'recipe'
REPO = KITS.parents[2]
BASELINE_PATH = HERE / 'trim_main_baseline.json'
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(SHEETS), str(SHEETS / 'ships'), str(RECIPE)]

import clash
import contract
import gamedata
import plumbing as PB
import variants
import weapon_match
from eclipse import identity, stack
from ships import deathless_E11, deathless_E12, deathless_E13, deathless_E14, deathless_E15

GLOW_MATS = ('corona', 'lens', 'ecore')
NON_GLOW_MATS = (
    'esmoke', 'etrim', 'eobs', 'dark', 'sglass',
    'shade', 'shade2', 'violet', 'mauve', 'gunv', 'steel', 'iron', 'lilac',
)
FLOAT_TOL = 1e-6

FLEET_SPECS = [
    dict(
        mod=deathless_E13, prefix='E13',
        hybrid='D9-HYBRID 5C',
        breach_count=2,
        model_length=6.53795, scale=0.15295319209393607,
        scale_parity_mode='exact',
        builds=[
            dict(game=None, recipe='deathless_E13.json', guns=1, engines=1, muzzles=2,
                 expected_ext_tris=187540, expected_tris=237918, expected_glow_objs=26, expected_glow_tris=11052),
            dict(game='d_scythe_s', recipe='deathless_E13_sentinel.json', guns=2, engines=1, muzzles=4,
                 expected_ext_tris=200652, expected_tris=251030, expected_glow_objs=28, expected_glow_tris=11364),
        ],
        required=(
            'deathless_E13_hull', 'E13_blade_ip_body_shade', 'E13_blade_is_body_shade',
            'E13_blade_op_body_shade', 'E13_blade_os_body_shade', 'E13_blade_ip_line_corona',
            'E13_C1_reactor_ecore', 'E13_C1_gyro_line_corona', 'E13_C1_ring_line_corona',
            'E13_C1_stay_gunv', 'E13_E1_ring_drive', 'E13_T1_pulse_corona', 'E13_seat_T1_shade',
        ),
    ),
    dict(
        mod=deathless_E14, prefix='E14',
        min_objs=90, expected_lens_ports=12, breach_count=3,
        model_length=9.53618, scale=0.10486379,
        scale_parity_mode='e14_torp_1988',
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E14.json', guns=2, engines=1, muzzles=3),
            dict(game='d_jackal_h', recipe='deathless_E14_guard.json', guns=3, engines=1, muzzles=5),
        ],
        required=(
            'E14_trim_ringcrown_00_', 'E14_trim_ringrim_f_00', 'E14_trim_cage_0_',
            'E14_trim_collar_fore_', 'E14_trim_collar_mid_', 'E14_trim_collar_stern_',
            'E14_trim_crown_cap_', 'E14_trim_crest_dorsal_obsidian', 'E14_trim_crest_dorsal_trim',
            'E14_trim_crest_dorsal_corona', 'E14_fs_fore_p_hoods', 'E14_fs_fore_p_glass',
            'E14_fs_fore_p_port_0', 'E14_fs_aft_p_hoods', 'E14_fs_aft_p_port_0',
        ),
    ),
    dict(
        mod=deathless_E12, prefix='E12',
        hybrid='D21-HYBRID',
        breach_count=4,
        model_length=14.54814, scale=0.06873732,
        scale_parity_mode='world_scaled_bow_cap',
        builds=[
            dict(game=None, recipe='deathless_E12.json', guns=4, engines=3, muzzles=7,
                 expected_ext_tris=179764, expected_tris=198380, expected_glow_objs=35, expected_glow_tris=11192),
            dict(game='d_harvester_t', recipe='deathless_E12_turreted.json', guns=3, engines=3, muzzles=5,
                 expected_ext_tris=171344, expected_tris=189960, expected_glow_objs=34, expected_glow_tris=10880),
        ],
        required=(
            'deathless_E12_hull', 'E12_arc_fore_p_', 'E12_arc_centre_p_', 'E12_arc_aft_p_', 'E12_arc_stern_p_',
            'E12_coupler_S1p_', 'E12_coupler_R1p_', 'E12_C1_reactor_ecore', 'E12_C1_gyro_line_corona',
            'E12_rail_p_inlay_corona', 'E12_crest_corona', 'E12_A1_lens_lens', 'E12_A1_eye_corona_corona',
            'E12_E1_ring_corona',
        ),
    ),
    dict(
        mod=deathless_E11, prefix='E11',
        hybrid='D22-HYBRID',
        min_objs=55, expected_lens_ports=16, breach_count=8,
        model_length=28.07424, scale=0.03561984,
        scale_parity_mode='exact',
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E11.json', guns=4, engines=3, muzzles=10,
                 expected_ext_tris=165716, expected_in_tris=31946, expected_tris=197662,
                 expected_glow_objs=39, expected_glow_tris=10800, expected_in_objs=44),
        ],
        required=(
            'E11_trim_crown_cres_p_', 'E11_trim_rim_cres_p_', 'E11_trim_inner_cres_p_',
            'E11_trim_cuff_horn_p_', 'E11_trim_crown_root_p_', 'E11_trim_crest_prow_obsidian',
            'E11_trim_crest_prow_trim', 'E11_trim_crest_prow_corona', 'E11_trim_collar_bandf_',
            'E11_trim_collar_banda_', 'E11_fs_fore_p_hoods', 'E11_fs_aft_p_glass',
            'E11_fs_fore_p_port_0', 'E11_fs_aft_p_port_0', 'E11_trim_collar_barb1',
        ),
    ),
    dict(
        mod=deathless_E15, prefix='E15',
        min_objs=50, expected_lens_ports=5, breach_count=6,
        model_length=21.02840, scale=0.04755473,
        scale_parity_mode='exact',
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E15.json', guns=5, engines=2, muzzles=6),
        ],
        required=(
            'E15_trim_hoop_crown_up_p_', 'E15_trim_hoop_curb_up_p_', 'E15_trim_hoop_brk_0',
            'E15_trim_bow_crown_fore_p_', 'E15_trim_bow_cheek_p', 'E15_trim_cuff_bow_p_',
            'E15_trim_collar_fore_', 'E15_trim_collar_aft_', 'E15_trim_drive_fore',
            'E15_trim_crown_spine_', 'E15_trim_crest_stern_obsidian', 'E15_trim_crest_stern_trim',
            'E15_trim_crest_stern_corona', 'E15_fs_mid_p_hoods', 'E15_fs_mid_p_glass',
            'E15_fs_mid_p_port_0', 'E15_fs_mid_s_port_0',
        ),
    ),
]


def is_trim_obj(ob, prefix):
    return ob.type == 'MESH' and (ob.name.startswith(prefix + '_trim_') or ob.name.startswith(prefix + '_fs_'))


def _assert_violet_rgb(rgb, context_label):
    r, g, b = float(rgb[0]), float(rgb[1]), float(rgb[2])
    assert b > g and r > g and b > r, (
        f'{context_label}: RGB ({r:.3f}, {g:.3f}, {b:.3f}) violates Eclipse R372 violet-only law (must satisfy B > R > G)'
    )


def _normalize_k_points(points):
    """Extract the full unrounded K.points payload using p['name'] (never p.get('id'))."""
    out = []
    for p in points:
        assert p.get('name'), f'K.point missing name field: {p!r}'
        row = dict(
            name=str(p['name']),
            kind=str(p['kind']),
            side=str(p.get('side') or ''),
            section=str(p.get('section') or ''),
            pos=[float(c) for c in p['pos']],
        )
        if p.get('dir') is not None:
            row['dir'] = [float(c) for c in p['dir']]
        if p.get('mouths'):
            row['mouths'] = [[float(c) for c in m] for m in p['mouths']]
        if p.get('mouth_dir'):
            row['mouth_dir'] = [float(c) for c in p['mouth_dir']]
        if p.get('mouth_dirs'):
            row['mouth_dirs'] = [[float(c) for c in d] for d in p['mouth_dirs']]
        if p.get('radius') is not None:
            row['radius'] = float(p['radius'])
        out.append(row)
    return out


def _extract_blocked_sets(fit):
    """Extract per-weapon ARC and SWEEP blocked bearing sets (plus any non-bearing hits) from clash.py."""
    arc_by_gun = {}
    sweep_by_gun = {}
    arc_non_bearing = []
    sweep_non_bearing = []
    for c in fit['clashes']:
        chk = c['check']
        if chk not in ('ARC', 'SWEEP'):
            continue
        bs = [round(float(b), 2) for b in c.get('bearings', [])]
        if chk == 'ARC':
            if bs:
                arc_by_gun.setdefault(c['part'], set()).update(bs)
            else:
                arc_non_bearing.append([c['part'], c['other']])
        else:
            if bs:
                sweep_by_gun.setdefault(c['part'], set()).update(bs)
            else:
                sweep_non_bearing.append([c['part'], c['other']])
    return dict(
        arc_by_gun={k: sorted(v) for k, v in sorted(arc_by_gun.items())},
        sweep_by_gun={k: sorted(v) for k, v in sorted(sweep_by_gun.items())},
        arc_non_bearing=sorted(arc_non_bearing),
        sweep_non_bearing=sorted(sweep_non_bearing),
    )


def _max_struct_diff(a, b, path=''):
    """Exact recursive unrounded float/structure diff between two JSON-like payloads."""
    if isinstance(a, bool) or isinstance(b, bool):
        if a != b:
            return float('inf'), f'{path}: {a!r} != {b!r}'
        return 0.0, ''
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        d = abs(float(a) - float(b))
        return d, (f'{path}: {a!r} vs {b!r} (diff={d:.3e})' if d > 0 else '')
    if isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            return float('inf'), f'{path}: len {len(a)} != {len(b)}'
        worst, msg = 0.0, ''
        for idx, (xa, xb) in enumerate(zip(a, b)):
            d, m = _max_struct_diff(xa, xb, f'{path}[{idx}]')
            if d > worst:
                worst, msg = d, m
        return worst, msg
    if isinstance(a, dict) and isinstance(b, dict):
        if set(a.keys()) != set(b.keys()):
            return float('inf'), f'{path}: keys {sorted(a.keys())} != {sorted(b.keys())}'
        worst, msg = 0.0, ''
        for k in sorted(a.keys()):
            d, m = _max_struct_diff(a[k], b[k], f'{path}.{k}' if path else k)
            if d > worst:
                worst, msg = d, m
        return worst, msg
    if a != b:
        return float('inf'), f'{path}: {a!r} != {b!r}'
    return 0.0, ''


def _scale_payload_lengths(obj, factor, length_keys):
    """Unscale positional/radius/length fields by `factor` (e.g. 1/scale = model_length) while keeping unit dirs raw."""
    if isinstance(obj, list):
        return [_scale_payload_lengths(x, factor, length_keys) for x in obj]
    if isinstance(obj, dict):
        out = {}
        for k, v in obj.items():
            if k in length_keys:
                if isinstance(v, (int, float)):
                    out[k] = float(v) * factor
                elif isinstance(v, list) and v and isinstance(v[0], (int, float)):
                    out[k] = [float(c) * factor for c in v]
                elif isinstance(v, list) and v and isinstance(v[0], list):
                    out[k] = [[float(c) * factor for c in row] for row in v]
                else:
                    out[k] = v
            else:
                out[k] = _scale_payload_lengths(v, factor, length_keys)
        return out
    return obj


_ISOLATED_BASELINE_WORKER = r"""
import json
import sys
import tempfile
from pathlib import Path
from unittest.mock import patch

import bpy

tmp_repo = Path(sys.argv[sys.argv.index('--') + 1]).resolve()
out_path = Path(sys.argv[sys.argv.index('--') + 2]).resolve()
git_ref = sys.argv[sys.argv.index('--') + 3]
commit = sys.argv[sys.argv.index('--') + 4]
specs = json.loads(sys.argv[sys.argv.index('--') + 5])

kits = tmp_repo / 'tools' / 'blender' / 'kits'
sheets = tmp_repo / 'tools' / 'blender' / 'build_sheets'
recipe = tmp_repo / 'tools' / 'recipe'
sys.path[:0] = [str(kits), str(kits / 'shared'), str(sheets), str(sheets / 'ships'), str(recipe)]

import clash
import contract
import gamedata
import kit
import variants
import eclipse
from eclipse import identity as eclipse_identity
from eclipse import parts as eclipse_parts

for mod_obj in (clash, contract, gamedata, kit, variants, eclipse_identity, eclipse_parts):
    mpath = Path(mod_obj.__file__).resolve()
    assert mpath.is_relative_to(tmp_repo), f'Baseline worker escaped isolated tree: {mod_obj.__name__} -> {mpath}'
for p_ns in eclipse.__path__:
    assert Path(p_ns).resolve().is_relative_to(tmp_repo), f'Namespace eclipse escaped isolated tree: {p_ns}'


def _normalize_k_points(points):
    out = []
    for p in points:
        row = dict(
            name=str(p['name']),
            kind=str(p['kind']),
            side=str(p.get('side') or ''),
            section=str(p.get('section') or ''),
            pos=[float(c) for c in p['pos']],
        )
        if p.get('dir') is not None:
            row['dir'] = [float(c) for c in p['dir']]
        if p.get('mouths'):
            row['mouths'] = [[float(c) for c in m] for m in p['mouths']]
        if p.get('mouth_dir'):
            row['mouth_dir'] = [float(c) for c in p['mouth_dir']]
        if p.get('mouth_dirs'):
            row['mouth_dirs'] = [[float(c) for c in d] for d in p['mouth_dirs']]
        if p.get('radius') is not None:
            row['radius'] = float(p['radius'])
        out.append(row)
    return out


def _extract_blocked_sets(fit):
    arc_by_gun, sweep_by_gun = {}, {}
    arc_nb, sweep_nb = [], []
    for c in fit['clashes']:
        chk = c['check']
        if chk not in ('ARC', 'SWEEP'):
            continue
        bs = [round(float(b), 2) for b in c.get('bearings', [])]
        if chk == 'ARC':
            if bs:
                arc_by_gun.setdefault(c['part'], set()).update(bs)
            else:
                arc_nb.append([c['part'], c['other']])
        else:
            if bs:
                sweep_by_gun.setdefault(c['part'], set()).update(bs)
            else:
                sweep_nb.append([c['part'], c['other']])
    return dict(
        arc_by_gun={k: sorted(v) for k, v in sorted(arc_by_gun.items())},
        sweep_by_gun={k: sorted(v) for k, v in sorted(sweep_by_gun.items())},
        arc_non_bearing=sorted(arc_nb),
        sweep_non_bearing=sorted(sweep_nb),
    )


out = dict(git_ref=git_ref, commit=commit, recipes={})
with tempfile.TemporaryDirectory() as tmp_fit:
    for row in specs:
        code = row['code']
        prefix = row['prefix']
        mod = __import__(code)
        mpath = Path(mod.__file__).resolve()
        assert mpath.is_relative_to(tmp_repo), f'Ship sheet escaped isolated tree: {code} -> {mpath}'
        for bcfg in row['builds']:
            game = bcfg['game']
            label = f'{prefix}:{game or "base"}'
            bpy.ops.wm.read_factory_settings(use_empty=True)
            ship = variants.build(mod, game=game)
            k_points = _normalize_k_points(ship.points)
            fit = clash.run(ship, tmp_fit, mod.CODE, mod.LENGTH, verbose=False)
            blocked = _extract_blocked_sets(fit)
            ship_json = json.loads((recipe / 'ships' / bcfg['recipe']).read_text(encoding='utf-8'))
            has_torp = any(f.get('weapon') == 'torp' for f in ship.features)
            if code == 'deathless_E14' and not has_torp:
                orig_weapons = gamedata.weapons
                def _pre_1988_weapons(g):
                    return [w for w in orig_weapons(g) if w[0] != 'torp']
                with patch.object(gamedata, 'weapons', side_effect=_pre_1988_weapons):
                    rec = contract.to_recipe(ship, ship_json)
            else:
                rec = contract.to_recipe(ship, ship_json)
            sc = bpy.context.scene
            out['recipes'][label] = dict(
                recipe=bcfg['recipe'],
                model_length=float(rec['model_length']),
                scale=float(rec['scale']),
                guns=int(rec['guns']),
                engines=int(rec['engines']),
                k_points=k_points,
                r209_points=json.loads(sc.get('r209_points', '[]')),
                r209_hp=json.loads(sc.get('r209_hp', '{}')),
                r209_guns=json.loads(sc.get('r209_guns', '[]')),
                clash_counts=fit['counts'],
                **blocked,
            )

out_path.write_text(json.dumps(out, sort_keys=True, ensure_ascii=True), encoding='utf-8')
"""


def build_git_baseline(ref='origin/main'):
    """Build complete unrounded baseline for all 8 Eclipse recipes from a fully isolated git archive of `ref`.

    Exports tools/blender, tools/recipe, godot/rules, and godot/render from `ref` into a clean temporary directory
    and runs Blender in a subprocess isolated to that temp tree (stripping PYTHONPATH) so ZERO modules from the
    active worktree can ever contaminate the baseline snapshot.
    """
    commit = subprocess.check_output(['git', '-C', str(REPO), 'rev-parse', ref], text=True).strip()
    tar_bytes = subprocess.check_output([
        'git', '-C', str(REPO), 'archive', '--format=tar', ref,
        'tools/blender', 'tools/recipe', 'godot/rules', 'godot/render',
    ])
    specs_payload = [
        dict(code=s['mod'].CODE, prefix=s['prefix'], builds=s['builds'])
        for s in FLEET_SPECS
    ]
    with tempfile.TemporaryDirectory() as tmp:
        tmp_p = Path(tmp)
        tmp_repo = tmp_p / 'repo'
        tmp_repo.mkdir()
        with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode='r:') as tf:
            tf.extractall(path=tmp_repo)
        worker_py = tmp_p / 'isolated_baseline_worker.py'
        worker_py.write_text(_ISOLATED_BASELINE_WORKER, encoding='utf-8')
        out_json = tmp_p / 'baseline.json'
        env = dict(os.environ)
        env['PC_GPU_MODE'] = 'none'
        env.pop('PYTHONPATH', None)
        cmd = [
            bpy.app.binary_path, '-b', '--threads', '4', '--python-exit-code', '1',
            '-P', str(worker_py), '--',
            str(tmp_repo), str(out_json), ref, commit, json.dumps(specs_payload),
        ]
        subprocess.run(cmd, cwd=str(tmp_repo), env=env, check=True)
        return json.loads(out_json.read_text(encoding='utf-8'))


def write_formatted_baseline(data, out_path):
    """Write baseline JSON with one compact line per leaf record and full unrounded floats."""
    lines = ['{']
    lines.append('  "commit": ' + json.dumps(data['commit']) + ',')
    lines.append('  "git_ref": ' + json.dumps(data['git_ref']) + ',')
    lines.append('  "recipes": {')
    keys = sorted(data['recipes'].keys())
    for ki, label in enumerate(keys):
        r = data['recipes'][label]
        lines.append('    ' + json.dumps(label) + ': {')
        rkeys = sorted(r.keys())
        for ri, rk in enumerate(rkeys):
            val = r[rk]
            comma = ',' if ri < len(rkeys) - 1 else ''
            if rk in ('k_points', 'r209_points', 'r209_guns'):
                lines.append('      ' + json.dumps(rk) + ': [')
                for idx, item in enumerate(val):
                    ic = ',' if idx < len(val) - 1 else ''
                    lines.append('        ' + json.dumps(item, sort_keys=True, ensure_ascii=True) + ic)
                lines.append('      ]' + comma)
            elif rk == 'r209_hp':
                lines.append('      "r209_hp": {')
                hpkeys = sorted(val.keys())
                for hi, hk in enumerate(hpkeys):
                    hc = ',' if hi < len(hpkeys) - 1 else ''
                    hlist = val[hk]
                    if not hlist:
                        lines.append('        ' + json.dumps(hk) + ': []' + hc)
                    else:
                        lines.append('        ' + json.dumps(hk) + ': [')
                        for idx, item in enumerate(hlist):
                            ic = ',' if idx < len(hlist) - 1 else ''
                            lines.append('          ' + json.dumps(item, sort_keys=True, ensure_ascii=True) + ic)
                        lines.append('        ]' + hc)
                lines.append('      }' + comma)
            else:
                lines.append('      ' + json.dumps(rk) + ': ' + json.dumps(val, sort_keys=True, ensure_ascii=True) + comma)
        rcomma = ',' if ki < len(keys) - 1 else ''
        lines.append('    }' + rcomma)
    lines.append('  }')
    lines.append('}')
    txt = '\n'.join(lines) + '\n'
    assert json.loads(txt) == data, 'Baseline JSON roundtrip mismatch'
    out_path.write_text(txt, encoding='utf-8', newline='\n')


def check_stack_and_palette():
    covered = set(stack.ZONES) | set(stack.GLOW)
    for mat_name in ('esmoke', 'etrim', 'eobs', 'dark', 'corona', 'lens', 'ecore'):
        assert mat_name in covered, f'{mat_name} missing from eclipse/stack.py ZONES | GLOW'
    for z in ('etrim', 'eobs'):
        assert z in stack.SURFACE_DUTIES, f'{z} missing from eclipse/stack.py SURFACE_DUTIES'
        assert z in stack._BASE, f'{z} missing from eclipse/stack.py _BASE'
        lo, hi = stack.CONCEPT[z]
        _assert_violet_rgb(lo, f'stack.CONCEPT[{z}].lo')
        _assert_violet_rgb(hi, f'stack.CONCEPT[{z}].hi')
    assert stack.ZONES['etrim']['metal'] >= 0.85 and stack.ZONES['etrim']['rough'] <= 0.25
    assert stack.ZONES['eobs']['rough'] <= 0.25 and stack.ZONES['eobs']['rust'] == 0
    for mat_name, spec in identity.TRIM_SPECS.items():
        _assert_violet_rgb(spec['rgb'], f'identity.TRIM_SPECS[{mat_name}]')
    glow_specs = identity._glow_preview_specs()
    assert set(GLOW_MATS) <= set(glow_specs.keys()), f'Missing glow specs: {set(GLOW_MATS) - set(glow_specs.keys())}'
    for mat_name in GLOW_MATS:
        _assert_violet_rgb(glow_specs[mat_name]['rgb'], f'identity._glow_preview_specs[{mat_name}]')
    print('PASS Eclipse trim: stack zones (etrim, eobs, esmoke) and R372 violet preview emitters verified', flush=True)


def _eval_bvh(ob, dg):
    eo = ob.evaluated_get(dg)
    me = eo.to_mesh()
    try:
        me.calc_loop_triangles()
        mw = eo.matrix_world
        vs = [mw @ v.co for v in me.vertices]
        ts = [tuple(t.vertices) for t in me.loop_triangles]
        if not vs or not ts:
            return None, None
        lo = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
        hi = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
        return BVHTree.FromPolygons(vs, ts, all_triangles=True, epsilon=0.0), (lo, hi)
    finally:
        eo.to_mesh_clear()


def _host_sglass_bvh(host_objs, dg):
    vs_all, ts_all = [], []
    for ho in host_objs:
        mats = [m.name if m else '' for m in ho.data.materials]
        if 'sglass' not in mats:
            continue
        sg_idx = {i for i, m in enumerate(mats) if m == 'sglass'}
        eo = ho.evaluated_get(dg)
        me = eo.to_mesh()
        try:
            me.calc_loop_triangles()
            mw = eo.matrix_world
            off = len(vs_all)
            vs_all.extend(mw @ v.co for v in me.vertices)
            for tri in me.loop_triangles:
                if me.polygons[tri.polygon_index].material_index in sg_idx:
                    ts_all.append((tri.vertices[0] + off, tri.vertices[1] + off, tri.vertices[2] + off))
        finally:
            eo.to_mesh_clear()
    if not ts_all:
        return None
    return BVHTree.FromPolygons(vs_all, ts_all, all_triangles=True, epsilon=0.0)


def _min_dist(bvh_a, vs_a, bvh_b, vs_b):
    if bvh_a.overlap(bvh_b):
        return 0.0
    best = 9e9
    for p in vs_a:
        hit = bvh_b.find_nearest(p)
        if hit[0] is not None and hit[3] < best:
            best = hit[3]
    for p in vs_b:
        hit = bvh_a.find_nearest(p)
        if hit[0] is not None and hit[3] < best:
            best = hit[3]
    return best


def _mesh_islands(ob):
    mw = ob.matrix_world
    bm = bmesh.new()
    try:
        bm.from_mesh(ob.data)
        bm.faces.ensure_lookup_table()
        seen = set()
        islands = []
        for f in bm.faces:
            if f in seen:
                continue
            todo, faces = [f], []
            while todo:
                cur = todo.pop()
                if cur in seen:
                    continue
                seen.add(cur)
                faces.append(cur)
                for e in cur.edges:
                    for lf in e.link_faces:
                        if lf not in seen:
                            todo.append(lf)
            vmap = {}
            vs, ts = [], []
            for fc in faces:
                idxs = []
                for v in fc.verts:
                    if v.index not in vmap:
                        vmap[v.index] = len(vs)
                        vs.append(mw @ v.co)
                    idxs.append(vmap[v.index])
                for k in range(1, len(idxs) - 1):
                    ts.append((idxs[0], idxs[k], idxs[k + 1]))
            islands.append((vs, ts))
        return islands
    finally:
        bm.free()


def _signed_volume(vs, ts):
    """Exact signed volume of a closed triangulated mesh island (must be > 0 for outward normals)."""
    vol6 = 0.0
    for i0, i1, i2 in ts:
        vol6 += vs[i0].dot(vs[i1].cross(vs[i2]))
    return vol6 / 6.0


def _check_fitted_tp1_bores(label, ship, objs, dg):
    """Cast inward (-X) rays into both fitted TP1 bow launcher tubes on E14 across the ENTIRE ship scene.
    Center + inner ring rays (0.35*r) must hit TP1_body_shade/lens first; outer channel rays (0.80*r) must hit
    TP1_body_dark rear breech plug first (never TP1_body_violet/hood, hull, or trim)."""
    tp_fd = next((fd for fd in ship.fitdata if fd.get('id') == 'TP1'), None)
    assert tp_fd is not None and len(tp_fd.get('apertures', [])) == 2, f'{label}: missing TP1 apertures in fitdata'
    all_v, all_f, face_owner = [], [], []
    for ob in objs:
        if ob.type != 'MESH':
            continue
        eo = ob.evaluated_get(dg)
        me = eo.to_mesh()
        try:
            me.calc_loop_triangles()
            mw = eo.matrix_world
            off = len(all_v)
            all_v.extend(mw @ v.co for v in me.vertices)
            for tri in me.loop_triangles:
                all_f.append((tri.vertices[0] + off, tri.vertices[1] + off, tri.vertices[2] + off))
                face_owner.append(ob.name)
        finally:
            eo.to_mesh_clear()
    scene_bvh = BVHTree.FromPolygons(all_v, all_f, all_triangles=True, epsilon=0.0)
    center_hits = []
    outer_hits = []
    for idx, ap in enumerate(tp_fd['apertures']):
        pos = Vector(ap['pos'])
        aim = Vector(ap['dir']).normalized()
        inward = -aim
        er = float(ap['r'])
        u = Vector((0.0, 1.0, 0.0))
        w = Vector((0.0, 0.0, 1.0))
        inner_offsets = [(0.0, 0.0)] + [
            (0.35 * er * math.cos(2.0 * math.pi * k / 8), 0.35 * er * math.sin(2.0 * math.pi * k / 8))
            for k in range(8)
        ]
        for dy, dz in inner_offsets:
            origin = pos + aim * 0.05 + u * dy + w * dz
            loc, _, fidx, _ = scene_bvh.ray_cast(origin, inward, 1.0)
            assert loc is not None, f'{label}: TP1 tube {idx} inner bore ray missed all geometry'
            hit_name = face_owner[fidx]
            assert hit_name in ('TP1_body_shade', 'TP1_body_lens'), (
                f'{label}: TP1 tube {idx} inner bore ray ({dy:.3f},{dz:.3f}) blocked by {hit_name} at x={loc.x:.4f}'
            )
            if dy == 0.0 and dz == 0.0:
                center_hits.append((idx, hit_name, round(loc.x, 4)))
        for k in range(8):
            a = 2.0 * math.pi * k / 8
            dy, dz = 0.80 * er * math.cos(a), 0.80 * er * math.sin(a)
            origin = pos + aim * 0.05 + u * dy + w * dz
            loc, _, fidx, _ = scene_bvh.ray_cast(origin, inward, 1.0)
            assert loc is not None, f'{label}: TP1 tube {idx} outer bore ray k={k} missed all geometry'
            hit_name = face_owner[fidx]
            assert hit_name == 'TP1_body_dark', (
                f'{label}: TP1 tube {idx} outer bore ray k={k} blocked by {hit_name} at x={loc.x:.4f}'
            )
            if k == 0:
                outer_hits.append((idx, hit_name, round(loc.x, 4)))
    return center_hits, outer_hits


def _check_preview_emitters(label, trim_objs, extra_objs=()):
    """Explicit material-name classification FIRST (Codex Run 2 Blocking #3):
    1) Require ALL THREE glow materials (corona, lens, ecore) to exist with strictly violet RGB (B > R > G).
    2) For EVERY non-glow coat (etrim, eobs, esmoke, sglass, dark, armor zones, etc.), assert em_strength == 0.0
       FIRST without ever routing by `em_strength > 0.0`."""
    # Step 1: Require all 3 glow materials present and strictly R372 violet
    for glow_name in GLOW_MATS:
        gm = bpy.data.materials.get(glow_name)
        assert gm is not None, f'{label}: missing required glow preview material {glow_name!r}'
        bsdf = gm.node_tree.nodes.get('Principled BSDF') if gm.use_nodes and gm.node_tree else None
        assert bsdf is not None, f'{label}: glow material {glow_name!r} has no Principled BSDF'
        em_strength = float(bsdf.inputs['Emission Strength'].default_value)
        assert em_strength > 0.0, f'{label}: glow preview material {glow_name!r} has zero Emission Strength'
        _assert_violet_rgb(bsdf.inputs['Emission Color'].default_value, f'{label} {glow_name} Emission Color')
        _assert_violet_rgb(bsdf.inputs['Base Color'].default_value, f'{label} {glow_name} Base Color')
        _assert_violet_rgb(gm.diffuse_color, f'{label} {glow_name} diffuse_color')

    # Step 2: Check every material on trim objects (and extra launcher objects) + every present non-glow coat
    checked_non_glow = set()
    for ob in list(trim_objs) + list(extra_objs):
        for m in ob.data.materials:
            assert m is not None, f'{label}: {ob.name} has empty material slot'
            if m.name in GLOW_MATS:
                continue  # Already verified strictly violet in Step 1
            assert m.name in NON_GLOW_MATS, (
                f'{label}: unexpected non-glow material {m.name!r} on {ob.name}'
            )
            checked_non_glow.add(m)
    for coat_name in NON_GLOW_MATS:
        cm = bpy.data.materials.get(coat_name)
        if cm is not None:
            checked_non_glow.add(cm)

    for m in checked_non_glow:
        bsdf = m.node_tree.nodes.get('Principled BSDF') if m.use_nodes and m.node_tree else None
        assert bsdf is not None, f'{label}: non-glow material {m.name!r} has no Principled BSDF'
        em_strength = float(bsdf.inputs['Emission Strength'].default_value)
        assert em_strength == 0.0, (
            f'{label}: non-glow coat {m.name!r} must have Emission Strength == 0.0 (got {em_strength})'
        )


def _verify_hardpoint_parity(label, spec, rec, k_points_head, r209_points_head, r209_hp_head, r209_guns_head, main_rec):
    """Compare COMPLETE unrounded K.points, r209_points, r209_hp, and r209_guns payloads against origin/main."""
    mode = spec['scale_parity_mode']

    # 1) K.points (sheet world coordinates, full unrounded floats with p['name']) must match origin/main on ALL 8 recipes
    d_kp, msg_kp = _max_struct_diff(k_points_head, main_rec['k_points'], 'K.points')
    assert d_kp <= FLOAT_TOL, f'{label}: K.points drift against origin/main ({msg_kp})'

    if mode == 'exact':
        assert abs(rec['model_length'] - main_rec['model_length']) <= 1e-5, (
            f'{label}: model_length drifted ({rec["model_length"]:.5f} vs origin/main {main_rec["model_length"]:.5f})'
        )
        assert abs(rec['scale'] - main_rec['scale']) <= 1e-8, (
            f'{label}: scale drifted ({rec["scale"]:.9f} vs origin/main {main_rec["scale"]:.9f})'
        )
        for tag, hv, mv in (
            ('r209_points', r209_points_head, main_rec['r209_points']),
            ('r209_hp', r209_hp_head, main_rec['r209_hp']),
            ('r209_guns', r209_guns_head, main_rec['r209_guns']),
        ):
            d, msg = _max_struct_diff(hv, mv, tag)
            assert d <= FLOAT_TOL, f'{label}: {tag} drift against origin/main ({msg})'
        return 'EXACT'

    if mode == 'e14_torp_1988':
        # E14 keeps exact model_length, scale, K.points, r209_points, engines, bays, and every pre-existing gun/muzzle,
        # plus the single new #1988 forward Shade torpedo bow launcher TP1 (slot 1, 2 muzzles TP1_0/TP1_1).
        assert abs(rec['model_length'] - main_rec['model_length']) <= 1e-5, (
            f'{label}: model_length drifted ({rec["model_length"]:.5f} vs origin/main {main_rec["model_length"]:.5f})'
        )
        assert abs(rec['scale'] - main_rec['scale']) <= 1e-8, (
            f'{label}: scale drifted ({rec["scale"]:.9f} vs origin/main {main_rec["scale"]:.9f})'
        )
        for tag, hv, mv in (
            ('r209_points', r209_points_head, main_rec['r209_points']),
            ('r209_hp.engines', r209_hp_head.get('engines', []), main_rec['r209_hp'].get('engines', [])),
            ('r209_hp.bays', r209_hp_head.get('bays', []), main_rec['r209_hp'].get('bays', [])),
        ):
            d, msg = _max_struct_diff(hv, mv, tag)
            assert d <= FLOAT_TOL, f'{label}: {tag} drift against origin/main ({msg})'

        # Split guns into pre-existing vs new TP1 launcher
        head_guns_old = [g for g in r209_guns_head if g[0] != 'TP1']
        head_guns_tp1 = [g for g in r209_guns_head if g[0] == 'TP1']
        d_go, msg_go = _max_struct_diff(head_guns_old, main_rec['r209_guns'], 'r209_guns(pre-1988)')
        assert d_go <= FLOAT_TOL, f'{label}: pre-existing r209_guns drifted ({msg_go})'
        assert len(head_guns_tp1) == 1, f'{label}: expected 1 new TP1 entry in r209_guns, got {head_guns_tp1}'
        d_gt, msg_gt = _max_struct_diff(head_guns_tp1[0], ['TP1', [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]], 'r209_guns.TP1')
        assert d_gt <= FLOAT_TOL, f'{label}: TP1 gun entry mismatch ({msg_gt})'

        # Split muzzles into pre-existing vs new TP1_0 / TP1_1 muzzles
        head_mz_old = [dict(m) for m in r209_hp_head.get('muzzles', []) if m.get('socket') != 'TP1']
        head_mz_tp1 = [m for m in r209_hp_head.get('muzzles', []) if m.get('socket') == 'TP1']
        # On d_jackal_h, #1988 inserted torp F at slot 1, shifting G1 from slot 1 to slot 2 in tables.json
        main_mz_expected = []
        for m in main_rec['r209_hp'].get('muzzles', []):
            mc = dict(m)
            if mc.get('socket') == 'G1':
                mc['slot'] = 2
            main_mz_expected.append(mc)
        d_mo, msg_mo = _max_struct_diff(head_mz_old, main_mz_expected, 'r209_hp.muzzles(pre-1988)')
        assert d_mo <= FLOAT_TOL, f'{label}: pre-existing r209_hp.muzzles drifted ({msg_mo})'
        assert [m['name'] for m in head_mz_tp1] == ['TP1_0', 'TP1_1'], (
            f'{label}: expected TP1_0/TP1_1 muzzles, got {head_mz_tp1}'
        )
        s = float(rec['scale'])
        for m in head_mz_tp1:
            assert m['slot'] == 1 and m['part'] == 'drum_rack', f'{label}: unexpected TP1 muzzle metadata {m}'
            d_a, _ = _max_struct_diff(m['aim'], [1.0, 0.0, 0.0])
            d_n, _ = _max_struct_diff(m['normal'], [0.0, 0.0, 1.0])
            assert d_a <= FLOAT_TOL and d_n <= FLOAT_TOL, f'{label}: TP1 muzzle aim/normal mismatch {m}'
            assert abs(m['radius'] - 0.114 * s) <= FLOAT_TOL, f'{label}: TP1 muzzle radius mismatch {m}'
        return 'EXACT(+TP1_1988)'

    if mode == 'world_scaled_bow_cap':
        # E12 Phase 1 bow ring-tip cap extends outer X extent by +0.01991m (origin/main 14.52823 -> HEAD 14.54814);
        # verify exact <= 1e-6 match on raw r209_guns and exact <= 1e-6 match on EVERY hardpoint/mouth/engine/dir
        # after unscaling recipe-frame lengths by each build's own 1/scale (= true sheet world space).
        assert abs(main_rec['model_length'] - 14.52823) < 1e-4, (
            f'{label}: baseline model_length unexpected ({main_rec["model_length"]:.5f} vs pinned origin/main 14.52823)'
        )
        assert abs(rec['model_length'] - spec['model_length']) < 1e-4, (
            f'{label}: model_length drifted ({rec["model_length"]:.5f} vs {spec["model_length"]:.5f})'
        )
        assert abs(rec['scale'] - spec['scale']) < 1e-7, (
            f'{label}: scale drifted ({rec["scale"]:.8f} vs {spec["scale"]:.8f})'
        )
        d_g, msg_g = _max_struct_diff(r209_guns_head, main_rec['r209_guns'], 'r209_guns')
        assert d_g <= FLOAT_TOL, f'{label}: r209_guns drift against origin/main ({msg_g})'
        head_L = 1.0 / float(rec['scale'])
        main_L = 1.0 / float(main_rec['scale'])
        pts_len_keys = {'pos', 'mouths', 'bore_radius'}
        hp_len_keys = {'tip', 'radius', 'pos', 'aperture', 'width', 'height', 'recess', 'inner_r'}
        head_rpts_w = _scale_payload_lengths(r209_points_head, head_L, pts_len_keys)
        main_rpts_w = _scale_payload_lengths(main_rec['r209_points'], main_L, pts_len_keys)
        d_rp, msg_rp = _max_struct_diff(head_rpts_w, main_rpts_w, 'r209_points(world)')
        assert d_rp <= FLOAT_TOL, f'{label}: r209_points world-space drift ({msg_rp})'
        head_hp_w = _scale_payload_lengths(r209_hp_head, head_L, hp_len_keys)
        main_hp_w = _scale_payload_lengths(main_rec['r209_hp'], main_L, hp_len_keys)
        d_hp, msg_hp = _max_struct_diff(head_hp_w, main_hp_w, 'r209_hp(world)')
        assert d_hp <= FLOAT_TOL, f'{label}: r209_hp world-space drift ({msg_hp})'
        return 'EXACT(world)'

    raise ValueError(f'Unknown scale_parity_mode: {mode}')


def _mesh_tris(mesh):
    if hasattr(mesh, 'calc_loop_triangles'):
        mesh.calc_loop_triangles()
        return len(mesh.loop_triangles)
    return sum(max(0, len(p.vertices) - 2) for p in mesh.polygons)


def check_d21_hybrid_ship(spec, build_cfg, main_baseline):
    """Validate frozen D21-HYBRID E12 (D21_23 + d_harvester_t) without expecting deleted procedural E12_trim_* meshes."""
    mod = spec['mod']
    prefix = spec['prefix']
    game = build_cfg['game']
    label = f'{prefix}:{game or "base"}'
    main_rec = main_baseline['recipes'][label]

    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(mod, game=game)
    assert mod.SHEET['round'] == 'D21-HYBRID', f'{label}: unexpected sheet round {mod.SHEET}'
    assert 'd_harvester_t' in mod.VARIANTS, f'{label}: missing d_harvester_t variant builder'
    assert ship.own_surface_finish is True and ship.interior_kit_off is True

    ext_objs = [o for o in ship.coll.objects if o.type == 'MESH']
    in_objs = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_objs}

    legacy_trim = [o.name for o in ext_objs if is_trim_obj(o, prefix)]
    assert not legacy_trim, f'{label}: deleted pre-hybrid procedural trim returned: {legacy_trim[:5]}'

    for req in spec['required']:
        assert any(n.startswith(req) for n in by_name), f'{label}: missing D21-HYBRID mesh family {req}'
    if game == 'd_harvester_t':
        assert 'E12_bow_blade_shade2' in by_name and 'E12_T1_pulse_corona' not in by_name
        a1_lens = by_name['E12_A1_lens_lens']
        assert a1_lens.get('role') == 'turn' and a1_lens.get('turret') == 1
        assert a1_lens.parent is not None and a1_lens.parent.name == 'A1_turret'
    else:
        assert 'E12_T1_pulse_corona' in by_name and 'E12_bow_blade_shade2' not in by_name
        a1_lens = by_name['E12_A1_lens_lens']
        assert a1_lens.get('role') == 'body' and a1_lens.get('gun_fixed') == 1 and a1_lens.get('turret') == 0

    hull = by_name['deathless_E12_hull']
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{label}: missing SOLIDIFY skin modifier on block_shell'
    assert abs(skin.thickness - 0.15) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
        f'{label}: block_shell skin modifier must be rim-only SOLIDIFY'
    )
    wn = hull.modifiers.get('weighted normals')
    assert wn is not None and wn.type == 'WEIGHTED_NORMAL' and wn.keep_sharp is True
    assert not any('block_shell' in o.name for o in in_objs), f'{label}: doubled interior liner for block_shell'

    _check_preview_emitters(label, ext_objs)

    covered = set(stack.ZONES) | set(stack.GLOW)
    for ob in ext_objs:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'{label}: {ob.name} uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'{label}: {ob.name} missing UVMap'

    for tag in ('Q1p', 'Q1s', 'Q2p', 'Q2s'):
        fairing = by_name[f'E12_{tag}_shade2']
        assert fairing.get('role') == 'hull' and fairing.get('machine') == 0, f'{label}: {fairing.name} must be hull'
        port = by_name[f'E12_{tag}_port_gunv']
        assert port.get('part_kind') == 'thruster' and port.get('machine') == 1, f'{label}: {port.name} must be thruster'

    ext_tris = sum(_mesh_tris(o.data) for o in ext_objs)
    assert ext_tris == build_cfg['expected_ext_tris'], (
        f'{label}: expected {build_cfg["expected_ext_tris"]} ext tris, got {ext_tris}'
    )
    total_tris = ext_tris + sum(_mesh_tris(o.data) for o in in_objs)
    assert total_tris == build_cfg['expected_tris'], (
        f'{label}: expected {build_cfg["expected_tris"]} tris, got {total_tris}'
    )
    glow_objs = [o for o in ext_objs if o.data.materials and o.data.materials[0].name in GLOW_MATS]
    assert len(glow_objs) == build_cfg['expected_glow_objs'], (
        f'{label}: expected {build_cfg["expected_glow_objs"]} standalone glow objects, got {len(glow_objs)}'
    )
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == build_cfg['expected_glow_tris'], (
        f'{label}: expected {build_cfg["expected_glow_tris"]} glow tris, got {glow_tris}'
    )
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), f'{label}: dropped empty glow object'
    assert len(in_objs) == 24, f'{label}: expected 24 interior meshes, got {len(in_objs)}'
    in_by_name = {o.name: o for o in in_objs}
    assert in_by_name['E12_in_engine_room_violet_bus'].get('bay_member') == 'lamp'
    assert in_by_name['E12_in_engine_room_frame'].get('bay_member') == 'frame'
    assert in_by_name['E12_in_engine_room_machinery'].get('bay_member') == 'hardware'
    assert in_by_name['E12_in_seam_B1_frame'].get('bay_member') == 'truss'

    breach_pts = [p for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], f'{label}: expected {spec["breach_count"]} breach anchors'
    k_points_head = _normalize_k_points(ship.points)
    d_kp, msg_kp = _max_struct_diff(k_points_head, main_rec['k_points'], 'K.points')
    assert d_kp <= FLOAT_TOL, f'{label}: K.points drift against origin/main ({msg_kp})'

    ship_json = json.loads((RECIPE / 'ships' / build_cfg['recipe']).read_text(encoding='utf-8'))
    wm_res, wm_probs = weapon_match.run(ship, ship_json['game_ship'])
    assert wm_res['result'] == 'PASS' and not wm_probs, (
        f'{label}: weapon_match FAIL ({len(wm_probs)} problems): {wm_probs}'
    )

    rec = contract.to_recipe(ship, ship_json)
    assert rec['guns'] == build_cfg['guns'] and rec['engines'] == build_cfg['engines'], f'{label}: {rec}'
    sc = bpy.context.scene
    r209_hp_head = json.loads(sc.get('r209_hp', '{}'))
    r209_points_head = json.loads(sc.get('r209_points', '[]'))
    r209_guns_head = json.loads(sc.get('r209_guns', '[]'))
    assert len(r209_hp_head.get('muzzles', [])) == build_cfg['muzzles'], (
        f'{label}: muzzle hardpoint count drifted ({len(r209_hp_head.get("muzzles", []))} vs {build_cfg["muzzles"]})'
    )
    assert len(r209_hp_head.get('engines', [])) == build_cfg['engines'], (
        f'{label}: engine hardpoint count drifted ({len(r209_hp_head.get("engines", []))} vs {build_cfg["engines"]})'
    )
    hp_tag = _verify_hardpoint_parity(
        label, spec, rec, k_points_head, r209_points_head, r209_hp_head, r209_guns_head, main_rec,
    )

    mesh_objs = [o for o in sc.objects if o.type == 'MESH']
    s4_hull = [o for o in mesh_objs if o.get('role') == 'hull']
    s4_parts = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None) for g in r209_guns_head]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
    au = PB.audit(s4_hull, s4_parts, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                  l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    print(
        f'PASS Eclipse D21-HYBRID ({label}): total_tris={total_tris}, glow_objs={len(glow_objs)}, '
        f'glow_tris={glow_tris}, rim_only_skin=SOLIDIFY, weapon_match=PASS, hp_parity={hp_tag}, '
        f'stage4_audit=PASS ({build_cfg["recipe"]})',
        flush=True,
    )


def check_d9_hybrid_ship(spec, build_cfg, main_baseline):
    """Validate frozen D9-HYBRID 5C E13 (D9_23 + d_scythe_s) without expecting deleted procedural E13_trim_* meshes."""
    mod = spec['mod']
    prefix = spec['prefix']
    game = build_cfg['game']
    label = f'{prefix}:{game or "base"}'
    main_rec = main_baseline['recipes'][label]

    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(mod, game=game)
    assert mod.SHEET['round'] == 'D9-HYBRID 5C', f'{label}: unexpected sheet round {mod.SHEET}'
    assert 'd_scythe_s' in mod.VARIANTS, f'{label}: missing d_scythe_s variant builder'
    assert ship.own_surface_finish is True and ship.interior_kit_off is True

    ext_objs = [o for o in ship.coll.objects if o.type == 'MESH']
    in_objs = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_objs}

    legacy_trim = [o.name for o in ext_objs if is_trim_obj(o, prefix)]
    assert not legacy_trim, f'{label}: deleted pre-hybrid procedural trim returned: {legacy_trim[:5]}'

    for req in spec['required']:
        assert any(n.startswith(req) for n in by_name), f'{label}: missing D9-HYBRID mesh family {req}'
    if game == 'd_scythe_s':
        for nm in ('E13_G1_pulse_corona', 'E13_G1_sight_glass_glass'):
            ob = by_name[nm]
            assert ob.get('role') == 'turn' and ob.get('turret') == 1 and ob.parent and ob.parent.name == 'G1_turret'
        assert by_name['E13_seat_G1_shade'].get('role') == 'mount' and by_name['E13_seat_G1_shade'].get('machine') == 1
    else:
        assert not any('E13_G1_' in n or 'E13_seat_G1_' in n for n in by_name), f'{label}: unexpected G1 mesh on base D9_23'

    hull = by_name['deathless_E13_hull']
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{label}: missing SOLIDIFY skin modifier on dart_upper'
    assert abs(skin.thickness - mod.SHELL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
        f'{label}: dart_upper skin modifier must be rim-only SOLIDIFY'
    )
    assert not any('dart_upper' in o.name for o in in_objs), f'{label}: doubled interior liner for dart_upper'

    _check_preview_emitters(label, ext_objs)

    covered = set(stack.ZONES) | set(stack.GLOW)
    for ob in ext_objs:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'{label}: {ob.name} uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'{label}: {ob.name} missing UVMap'

    assert by_name['E13_C1_stay_gunv'].get('machine') == 0 and by_name['E13_C1_reactor_ecore'].get('role') == 'reactor'
    assert by_name['E13_E1_ring_drive'].get('part_kind') == 'engine' and by_name['E13_E1_ring_drive'].get('machine') == 1

    ext_tris = sum(_mesh_tris(o.data) for o in ext_objs)
    assert ext_tris == build_cfg['expected_ext_tris'], (
        f'{label}: expected {build_cfg["expected_ext_tris"]} ext tris, got {ext_tris}'
    )
    total_tris = ext_tris + sum(_mesh_tris(o.data) for o in in_objs)
    assert total_tris == build_cfg['expected_tris'], (
        f'{label}: expected {build_cfg["expected_tris"]} tris, got {total_tris}'
    )
    glow_objs = [o for o in ext_objs if o.data.materials and o.data.materials[0].name in GLOW_MATS]
    assert len(glow_objs) == build_cfg['expected_glow_objs'], (
        f'{label}: expected {build_cfg["expected_glow_objs"]} standalone glow objects, got {len(glow_objs)}'
    )
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == build_cfg['expected_glow_tris'], (
        f'{label}: expected {build_cfg["expected_glow_tris"]} glow tris, got {glow_tris}'
    )
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), f'{label}: dropped empty glow object'
    assert len(in_objs) == 40, f'{label}: expected 40 interior meshes, got {len(in_objs)}'
    in_by_name = {o.name: o for o in in_objs}
    assert in_by_name['E13_in_switch_lamp_violet_bus'].get('bay_member') == 'lamp'
    assert in_by_name['E13_in_switch_frame_frame'].get('bay_member') == 'frame'
    assert in_by_name['E13_in_switch_hardware_machinery'].get('bay_member') == 'hardware'

    breach_pts = [p for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], f'{label}: expected {spec["breach_count"]} breach anchors'

    ship_json = json.loads((RECIPE / 'ships' / build_cfg['recipe']).read_text(encoding='utf-8'))
    wm_res, wm_probs = weapon_match.run(ship, ship_json['game_ship'])
    assert wm_res['result'] == 'PASS' and not wm_probs, (
        f'{label}: weapon_match FAIL ({len(wm_probs)} problems): {wm_probs}'
    )

    rec = contract.to_recipe(ship, ship_json)
    assert rec['guns'] == build_cfg['guns'] and rec['engines'] == build_cfg['engines'], f'{label}: {rec}'
    assert abs(rec['model_length'] - main_rec['model_length']) <= 1e-5, (
        f'{label}: model_length drifted ({rec["model_length"]:.5f} vs {main_rec["model_length"]:.5f})'
    )
    assert abs(rec['scale'] - main_rec['scale']) <= 1e-8, (
        f'{label}: scale drifted ({rec["scale"]:.9f} vs {main_rec["scale"]:.9f})'
    )

    sc = bpy.context.scene
    r209_hp_head = json.loads(sc.get('r209_hp', '{}'))
    r209_points_head = json.loads(sc.get('r209_points', '[]'))
    r209_guns_head = json.loads(sc.get('r209_guns', '[]'))
    assert len(r209_hp_head.get('muzzles', [])) == build_cfg['muzzles']
    assert len(r209_hp_head.get('engines', [])) == build_cfg['engines']

    for tag, hv, mv in (
        ('r209_hp.muzzles', {m['name']: m for m in r209_hp_head.get('muzzles', [])},
         {m['name']: m for m in main_rec['r209_hp'].get('muzzles', [])}),
        ('r209_hp.engines', r209_hp_head.get('engines', []), main_rec['r209_hp'].get('engines', [])),
        ('r209_guns', {g[0]: g for g in r209_guns_head}, {g[0]: g for g in main_rec['r209_guns']}),
    ):
        d, msg = _max_struct_diff(hv, mv, tag)
        assert d <= FLOAT_TOL, f'{label}: {tag} drift against origin/main ({msg})'

    # D9-HYBRID preserves the live installed GLB socket poses from d9_hybrid/*_contract.json.
    c_code = 'd_scythe_s' if game else 'D9_23'
    c_doc = json.loads((mod.DATA / f'{c_code}_contract.json').read_text(encoding='utf-8'))
    pts_by_name = {p['name']: p for p in r209_points_head}
    work_len = float(c_doc['work_units_per_ship_length'])
    for node in c_doc['nodes']:
        ek = node['extras'].get('kind')
        if ek in ('board', 'breach', 'core', 'rcs'):
            pt = pts_by_name[node['name']]
            want_pos = [float(node['matrix'][r][3]) / work_len for r in range(3)]
            d, msg = _max_struct_diff(pt['pos'], want_pos, f'r209_points.{node["name"]}')
            assert d <= FLOAT_TOL, f'{label}: live socket drift ({msg})'

    mesh_objs = [o for o in sc.objects if o.type == 'MESH']
    s4_hull = [o for o in mesh_objs if o.get('role') == 'hull']
    s4_parts = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None) for g in r209_guns_head]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
    au = PB.audit(s4_hull, s4_parts, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                  l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    print(
        f'PASS Eclipse D9-HYBRID 5C ({label}): total_tris={total_tris}, glow_objs={len(glow_objs)}, '
        f'glow_tris={glow_tris}, rim_only_skin=SOLIDIFY, weapon_match=PASS, hp_parity=EXACT(live_sockets), '
        f'stage4_audit=PASS ({build_cfg["recipe"]})',
        flush=True,
    )


def check_d22_hybrid_ship(spec, build_cfg, main_baseline):
    """Validate frozen D22-HYBRID E11 (D22_23) keeping full sculptural trim, BVH, parity, and audit checks."""
    mod = spec['mod']
    prefix = spec['prefix']
    game = build_cfg['game']
    label = f'{prefix}:{game or "base"}'
    main_rec = main_baseline['recipes'][label]

    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(mod, game=game)
    assert len(mod.HYBRID_FILES) == 7, f'{label}: unexpected HYBRID_FILES {mod.HYBRID_FILES}'
    assert ship.interior_kit_off is True

    ext_objs = [o for o in ship.coll.objects if o.type == 'MESH']
    in_objs = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_objs}

    trim_objs = [o for o in ext_objs if is_trim_obj(o, prefix)]
    assert len(trim_objs) >= spec['min_objs'], (
        f'{label}: expected >= {spec["min_objs"]} sculptural trim objs, got {len(trim_objs)}'
    )
    names = {o.name for o in trim_objs}
    for req in spec['required']:
        assert any(n.startswith(req) for n in names), f'{label}: missing trim family {req}'

    for legacy in ('deathless_E11_hull', 'E11_crescent_blade', 'E11_crescent_upper', 'E11_tier1', 'E11_barb1', 'E11_band'):
        assert legacy not in by_name, f'{label}: deleted pre-hybrid procedural mesh returned: {legacy}'

    hull = by_name.get('E11_lid_upper_shade')
    assert hull is not None, f'{label}: missing E11_lid_upper_shade'
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{label}: missing SOLIDIFY skin modifier on E11_lid_upper_shade'
    assert abs(skin.thickness - 0.22) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
        f'{label}: lid skin modifier must be rim-only SOLIDIFY'
    )

    _check_preview_emitters(label, ext_objs)

    covered = set(stack.ZONES) | set(stack.GLOW)
    for ob in ext_objs:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'{label}: {ob.name} uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'{label}: {ob.name} missing UVMap'

    non_manifold_total = 0
    zero_faces_total = 0
    trim_tris = 0
    for ob in trim_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', f'{ob.name}: trim must be grp/role hull'
        mat0 = ob.data.materials[0].name if ob.data.materials else None
        if mat0 in ('etrim', 'eobs'):
            pf = ob.data.attributes.get('ps_frame')
            assert pf is not None and pf.domain == 'CORNER', (
                f'{ob.name}: expected ps_frame in CORNER domain, got {pf.domain if pf else None}'
            )
        trim_tris += _mesh_tris(ob.data)
        bm = bmesh.new()
        try:
            bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            zf = sum(1 for f in bm.faces if f.calc_area() <= 1e-8)
            non_manifold_total += nm
            zero_faces_total += zf
            assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
            assert zf == 0, f'{ob.name}: {zf} zero-area faces'
        finally:
            bm.free()

    dg = bpy.context.evaluated_depsgraph_get()
    part_meshes = [o for o in ext_objs if o.get('grp', 'hull') != 'hull']
    host_objs = [o for o in ext_objs if o.get('role') == 'hull' and not is_trim_obj(o, prefix)]
    trim_bvhs = []
    for to in trim_objs:
        tbvh, tbb = _eval_bvh(to, dg)
        assert tbvh is not None, f'{label}: empty trim mesh {to.name}'
        trim_bvhs.append((to, tbvh, tbb))
    part_bvhs = []
    for po in part_meshes:
        pbvh, pbb = _eval_bvh(po, dg)
        if pbvh is not None:
            part_bvhs.append((po, pbvh, pbb))

    direct_hits = []
    for to, tbvh, (tlo, thi) in trim_bvhs:
        for po, pbvh, (plo, phi) in part_bvhs:
            if any(tlo[k] > phi[k] + 1e-4 or plo[k] > thi[k] + 1e-4 for k in range(3)):
                continue
            if tbvh.overlap(pbvh):
                direct_hits.append((to.name, po.name, po.get('grp'), po.get('role')))
    assert not direct_hits, f'{label}: direct trim vs fitting overlaps: {direct_hits[:8]}'

    host_vs, host_ts = [], []
    for ho in host_objs:
        ho.data.calc_loop_triangles()
        mw = ho.matrix_world
        off = len(host_vs)
        host_vs.extend(mw @ v.co for v in ho.data.vertices)
        host_ts.extend((t.vertices[0] + off, t.vertices[1] + off, t.vertices[2] + off) for t in ho.data.loop_triangles)
    host_bvh = BVHTree.FromPolygons(host_vs, host_ts, all_triangles=True)

    islands_all = []
    min_signed_vol = float('inf')
    for ob in trim_objs:
        for idx, (vs, ts) in enumerate(_mesh_islands(ob)):
            sv = _signed_volume(vs, ts)
            assert sv > 1e-9, f'{label}: trim island {ob.name}#{idx} non-positive signed volume ({sv:.3e})'
            if sv < min_signed_vol:
                min_signed_vol = sv
            islands_all.append((f'{ob.name}#{idx}', BVHTree.FromPolygons(vs, ts, all_triangles=True), vs, ts))

    seated = set()
    for tag, ibvh, ivs, _ in islands_all:
        if ibvh.overlap(host_bvh) or _min_dist(ibvh, ivs, host_bvh, host_vs) <= 0.005:
            seated.add(tag)
    changed = True
    while changed:
        changed = False
        for tag, ibvh, ivs, _ in islands_all:
            if tag in seated:
                continue
            for otag, obvh, ovs, _ in islands_all:
                if otag in seated and (ibvh.overlap(obvh) or _min_dist(ibvh, ivs, obvh, ovs) <= 0.005):
                    seated.add(tag)
                    changed = True
                    break
    floating = [tag for tag, _, _, _ in islands_all if tag not in seated]
    assert not floating, f'{label}: floating trim islands detected: {floating[:10]}'

    breach_pts = [Vector(p['pos']) for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], f'{label}: expected {spec["breach_count"]} breach anchors'
    trim_lens_objs = [ob for ob in trim_objs if ob.data.materials and ob.data.materials[0].name == 'lens']
    assert len(trim_lens_objs) == spec['expected_lens_ports'], (
        f'{label}: expected {spec["expected_lens_ports"]} trim lens ports, got {len(trim_lens_objs)}'
    )
    min_breach_d = float('inf')
    for ob in trim_lens_objs:
        lbvh, _ = _eval_bvh(ob, dg)
        assert lbvh is not None, f'{label}: empty lens mesh {ob.name}'
        for bp in breach_pts:
            hit = lbvh.find_nearest(bp)
            assert hit[0] is not None, f'{label}: BVH find_nearest failed on {ob.name}'
            if hit[3] < min_breach_d:
                min_breach_d = hit[3]
    assert min_breach_d >= 0.035 * ship.length, (
        f'{label}: lens triangle surface too close to breach anchor ({min_breach_d:.4f} < {0.035 * ship.length:.4f})'
    )

    ext_tris = sum(_mesh_tris(o.data) for o in ext_objs)
    in_tris = sum(_mesh_tris(o.data) for o in in_objs)
    total_tris = ext_tris + in_tris
    assert ext_tris == build_cfg['expected_ext_tris'], (
        f'{label}: expected {build_cfg["expected_ext_tris"]} ext tris, got {ext_tris}'
    )
    assert in_tris == build_cfg['expected_in_tris'], (
        f'{label}: expected {build_cfg["expected_in_tris"]} in tris, got {in_tris}'
    )
    assert total_tris == build_cfg['expected_tris'], (
        f'{label}: expected {build_cfg["expected_tris"]} tris, got {total_tris}'
    )
    glow_objs = [o for o in ext_objs if o.data.materials and o.data.materials[0].name in GLOW_MATS]
    assert len(glow_objs) == build_cfg['expected_glow_objs'], (
        f'{label}: expected {build_cfg["expected_glow_objs"]} standalone glow objects, got {len(glow_objs)}'
    )
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == build_cfg['expected_glow_tris'], (
        f'{label}: expected {build_cfg["expected_glow_tris"]} glow tris, got {glow_tris}'
    )
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), f'{label}: dropped empty glow object'
    assert len(in_objs) == build_cfg['expected_in_objs'], (
        f'{label}: expected {build_cfg["expected_in_objs"]} interior meshes, got {len(in_objs)}'
    )
    for ob in in_objs:
        assert ob.get('interior_kit') == 3 and abs(float(ob.get('wreck_skin_ratio', 0.0)) - 0.22 / ship.length) < 1e-6

    for tag in ('E1', 'E2', 'E3'):
        assert f'{tag}_body_corona' in by_name and by_name[f'{tag}_body_corona'].get('machine') == 1
    for tag in ('Q1p', 'Q1s', 'Q2p', 'Q2s'):
        assert f'{tag}_body_gunv' in by_name and by_name[f'{tag}_body_gunv'].get('part_kind') == 'thruster'
        assert by_name[f'{tag}_body_gunv'].get('machine') == 1
    for tag in ('T1', 'T2', 'F1'):
        turns = [o for o in ext_objs if o.get('grp') == tag and o.get('role') == 'turn']
        assert turns and all(o.parent is not None and o.parent.name == f'{tag}_turret' for o in turns)
    assert by_name['A1_body_lens'].get('part_kind') == 'spinal' and by_name['A1_body_lens'].get('gun_fixed') == 1
    assert by_name['C1_body_ecore'].get('machine') == 0 and by_name['CW1_body_lens'].get('machine') == 0

    k_points_head = _normalize_k_points(ship.points)
    d_kp, msg_kp = _max_struct_diff(k_points_head, main_rec['k_points'], 'K.points')
    assert d_kp <= FLOAT_TOL, f'{label}: K.points drift against origin/main ({msg_kp})'

    ship_json = json.loads((RECIPE / 'ships' / build_cfg['recipe']).read_text(encoding='utf-8'))
    wm_res, wm_probs = weapon_match.run(ship, ship_json['game_ship'])
    assert wm_res['result'] == 'PASS' and not wm_probs, (
        f'{label}: weapon_match FAIL ({len(wm_probs)} problems): {wm_probs}'
    )

    rec = contract.to_recipe(ship, ship_json)
    assert rec['guns'] == build_cfg['guns'] and rec['engines'] == build_cfg['engines'], f'{label}: {rec}'
    sc = bpy.context.scene
    r209_hp_head = json.loads(sc.get('r209_hp', '{}'))
    r209_points_head = json.loads(sc.get('r209_points', '[]'))
    r209_guns_head = json.loads(sc.get('r209_guns', '[]'))
    assert len(r209_hp_head.get('muzzles', [])) == build_cfg['muzzles'], (
        f'{label}: muzzle hardpoint count drifted ({len(r209_hp_head.get("muzzles", []))} vs {build_cfg["muzzles"]})'
    )
    assert len(r209_hp_head.get('engines', [])) == build_cfg['engines'], (
        f'{label}: engine hardpoint count drifted ({len(r209_hp_head.get("engines", []))} vs {build_cfg["engines"]})'
    )
    hp_tag = _verify_hardpoint_parity(
        label, spec, rec, k_points_head, r209_points_head, r209_hp_head, r209_guns_head, main_rec,
    )

    mesh_objs = [o for o in sc.objects if o.type == 'MESH']
    s4_hull = [o for o in mesh_objs if o.get('role') == 'hull']
    s4_parts = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None) for g in r209_guns_head]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
    au = PB.audit(s4_hull, s4_parts, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                  l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    print(
        f'PASS Eclipse D22-HYBRID ({label}): {len(trim_objs)} trim objs ({len(trim_lens_objs)} lens ports), '
        f'{len(islands_all)} islands seated (0 floating, min_sv={min_signed_vol:.2e}), direct_ov=0, '
        f'non_manifold={non_manifold_total}, zero_faces={zero_faces_total}, total_tris={total_tris}, '
        f'trim_tris={trim_tris}, glow_objs={len(glow_objs)}, glow_tris={glow_tris}, '
        f'breach_surf_dist={min_breach_d:.3f}, rim_only_skin=SOLIDIFY, weapon_match=PASS, '
        f'hp_parity={hp_tag}, stage4_audit=PASS ({build_cfg["recipe"]})',
        flush=True,
    )


def check_ship(spec, build_cfg, main_baseline):
    if spec.get('hybrid') == 'D21-HYBRID':
        return check_d21_hybrid_ship(spec, build_cfg, main_baseline)
    if spec.get('hybrid') == 'D9-HYBRID 5C':
        return check_d9_hybrid_ship(spec, build_cfg, main_baseline)
    if spec.get('hybrid') == 'D22-HYBRID':
        return check_d22_hybrid_ship(spec, build_cfg, main_baseline)
    mod = spec['mod']
    prefix = spec['prefix']
    game = build_cfg['game']
    label = f'{prefix}:{game or "base"}'
    main_rec = main_baseline['recipes'][label]

    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(mod, game=game)
    objs = list(ship.coll.objects)
    total_tris = 0
    for o in objs:
        if o.type == 'MESH':
            o.data.calc_loop_triangles()
            total_tris += len(o.data.loop_triangles)
    trim_objs = [o for o in objs if is_trim_obj(o, prefix)]
    assert len(trim_objs) >= spec['min_objs'], (
        f'{label}: expected >= {spec["min_objs"]} sculptural trim objs, got {len(trim_objs)}'
    )

    names = {o.name for o in trim_objs}
    for req in spec['required']:
        assert any(n.startswith(req) for n in names), f'{label}: missing trim family {req}'

    tp_objs = [o for o in objs if o.type == 'MESH' and o.get('grp') == 'TP1']
    if prefix == 'E14':
        assert len(tp_objs) >= 8, f'{label}: missing E14 #1988 TP1 bow launcher meshes (got {len(tp_objs)})'
        for to in tp_objs:
            assert to.get('part_kind') == 'bow_launcher' and int(to.get('machine', 0)) == 1, (
                f'{label}: {to.name} missing bow_launcher machine metadata'
            )

    # 1. R372 violet-only preview emitters & explicit non-glow em_strength == 0.0 check FIRST (Blocking #3)
    _check_preview_emitters(label, trim_objs, extra_objs=tp_objs)

    # 2. Watertight closed manifold, zero degenerate faces, material coverage, and ps_frame domain check
    covered = set(stack.ZONES) | set(stack.GLOW)
    want_domain = 'POINT' if getattr(ship, 'own_surface_finish', False) else 'CORNER'
    non_manifold_total = 0
    zero_faces_total = 0
    trim_tris = 0
    for ob in trim_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', f'{ob.name}: trim must be grp/role hull'
        for m in ob.data.materials:
            assert m and m.name in covered, f'{ob.name}: uncovered material {m.name if m else None}'
        mat0 = ob.data.materials[0].name if ob.data.materials else None
        if mat0 in ('etrim', 'eobs'):
            pf = ob.data.attributes.get('ps_frame')
            assert pf is not None and pf.domain == want_domain, (
                f'{ob.name}: expected ps_frame in {want_domain} domain, got {pf.domain if pf else None}'
            )
        ob.data.calc_loop_triangles()
        trim_tris += len(ob.data.loop_triangles)
        bm = bmesh.new()
        try:
            bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            zf = sum(1 for f in bm.faces if f.calc_area() <= 1e-8)
            non_manifold_total += nm
            zero_faces_total += zf
            assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
            assert zf == 0, f'{ob.name}: {zf} zero-area faces'
        finally:
            bm.free()

    # Also assert watertight manifold + positive signed volume on every island of E14's new TP1 bow launcher meshes
    for ob in tp_objs:
        for m in ob.data.materials:
            assert m and m.name in covered, f'{ob.name}: uncovered material {m.name if m else None}'
        bm = bmesh.new()
        try:
            bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            zf = sum(1 for f in bm.faces if f.calc_area() <= 1e-8)
            assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
            assert zf == 0, f'{ob.name}: {zf} zero-area faces'
        finally:
            bm.free()
        for idx, (vs, ts) in enumerate(_mesh_islands(ob)):
            sv = _signed_volume(vs, ts)
            assert sv > 1e-9, f'{label}: {ob.name}#{idx} non-positive signed volume ({sv:.3e})'

    # 3. Direct per-object-pair BVH overlap test (unmasked by clash.py grouping!)
    dg = bpy.context.evaluated_depsgraph_get()
    if prefix == 'E14':
        tp_center_hits, tp_outer_hits = _check_fitted_tp1_bores(label, ship, objs, dg)
    else:
        tp_center_hits, tp_outer_hits = [], []
    part_meshes = [o for o in objs if o.type == 'MESH' and o.get('grp', 'hull') != 'hull']
    host_objs = [o for o in objs if o.type == 'MESH' and o.get('role') == 'hull' and not is_trim_obj(o, prefix)]

    trim_bvhs = []
    for to in trim_objs:
        tbvh, tbb = _eval_bvh(to, dg)
        assert tbvh is not None, f'{label}: empty trim mesh {to.name}'
        trim_bvhs.append((to, tbvh, tbb))
    part_bvhs = []
    for po in part_meshes:
        pbvh, pbb = _eval_bvh(po, dg)
        if pbvh is not None:
            part_bvhs.append((po, pbvh, pbb))

    direct_nonmount_hits = []
    direct_mount_hits = []
    for to, tbvh, (tlo, thi) in trim_bvhs:
        for po, pbvh, (plo, phi) in part_bvhs:
            if any(tlo[k] > phi[k] + 1e-4 or plo[k] > thi[k] + 1e-4 for k in range(3)):
                continue
            if tbvh.overlap(pbvh):
                if po.get('role') == 'mount':
                    if (to.name, po.name) not in spec['allowed_mount_pairs']:
                        direct_mount_hits.append((to.name, po.name, po.get('grp')))
                else:
                    direct_nonmount_hits.append((to.name, po.name, po.get('grp'), po.get('role')))
    assert not direct_nonmount_hits, f'{label}: direct trim vs fitting overlaps: {direct_nonmount_hits[:8]}'
    assert not direct_mount_hits, f'{label}: direct trim vs mount overlaps: {direct_mount_hits[:8]}'

    sg_bvh = _host_sglass_bvh(host_objs, dg)
    if sg_bvh is not None:
        sg_hits = [to.name for to, tbvh, _ in trim_bvhs if tbvh.overlap(sg_bvh)]
        assert not sg_hits, f'{label}: trim overlaps host smoked-glass bezels/pockets: {sg_hits[:8]}'

    # 4. Zero floating trim: every island of every trim object must contact a host hull mass or seated trim
    host_vs, host_ts = [], []
    for ho in host_objs:
        ho.data.calc_loop_triangles()
        mw = ho.matrix_world
        off = len(host_vs)
        host_vs.extend(mw @ v.co for v in ho.data.vertices)
        host_ts.extend((t.vertices[0] + off, t.vertices[1] + off, t.vertices[2] + off) for t in ho.data.loop_triangles)
    host_bvh = BVHTree.FromPolygons(host_vs, host_ts, all_triangles=True)

    islands_all = []
    min_signed_vol = float('inf')
    for ob in trim_objs:
        for idx, (vs, ts) in enumerate(_mesh_islands(ob)):
            sv = _signed_volume(vs, ts)
            assert sv > 1e-9, f'{label}: trim island {ob.name}#{idx} non-positive signed volume ({sv:.3e})'
            if sv < min_signed_vol:
                min_signed_vol = sv
            islands_all.append((f'{ob.name}#{idx}', BVHTree.FromPolygons(vs, ts, all_triangles=True), vs, ts))

    seated = set()
    for tag, ibvh, ivs, _ in islands_all:
        if ibvh.overlap(host_bvh) or _min_dist(ibvh, ivs, host_bvh, host_vs) <= 0.005:
            seated.add(tag)
    changed = True
    while changed:
        changed = False
        for tag, ibvh, ivs, _ in islands_all:
            if tag in seated:
                continue
            for otag, obvh, ovs, _ in islands_all:
                if otag in seated and (ibvh.overlap(obvh) or _min_dist(ibvh, ivs, obvh, ovs) <= 0.005):
                    seated.add(tag)
                    changed = True
                    break
    floating = [tag for tag, _, _, _ in islands_all if tag not in seated]
    assert not floating, f'{label}: floating trim islands detected: {floating[:10]}'

    # 5. Nonzero lens port presence + exact triangle-surface BVH breach-anchor clearance
    breach_pts = [Vector(p['pos']) for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], (
        f'{label}: expected {spec["breach_count"]} breach anchors, got {len(breach_pts)}'
    )
    trim_lens_objs = [ob for ob in trim_objs if ob.data.materials and ob.data.materials[0].name == 'lens']
    assert len(trim_lens_objs) == spec['expected_lens_ports'] and len(trim_lens_objs) > 0, (
        f'{label}: expected {spec["expected_lens_ports"]} trim lens ports, got {len(trim_lens_objs)}'
    )
    min_breach_d = float('inf')
    for ob in trim_lens_objs:
        lbvh, _ = _eval_bvh(ob, dg)
        assert lbvh is not None, f'{label}: empty lens mesh {ob.name}'
        for bp in breach_pts:
            hit = lbvh.find_nearest(bp)
            assert hit[0] is not None, f'{label}: BVH find_nearest failed on {ob.name}'
            if hit[3] < min_breach_d:
                min_breach_d = hit[3]
    assert math.isfinite(min_breach_d) and min_breach_d < 1e6, f'{label}: breach-lens distance not measured'
    assert min_breach_d >= 0.035 * ship.length, (
        f'{label}: lens triangle surface too close to breach anchor ({min_breach_d:.4f} < {0.035 * ship.length:.4f})'
    )

    # 6. Capture full unrounded sheet-space K.points (using p['name']) before contract scaling
    k_points_head = _normalize_k_points(ship.points)

    # 7. Run full clash.py fit check AND compare ARC / SWEEP blocked-bearing sets against origin/main on ALL 8 recipes!
    with tempfile.TemporaryDirectory() as tmp:
        fit = clash.run(ship, tmp, mod.CODE, mod.LENGTH, verbose=False)
    for k in ('MOUNT', 'STRUT', 'DRESS', 'SENSOR', 'EXHAUST', 'EXIT', 'LANE'):
        assert fit['counts'][k] == 0, f'{label}: clash.py {k}={fit["counts"][k]}: {fit["clashes"][:5]}'
    assert fit['counts']['CLASH'] <= main_rec['clash_counts']['CLASH'], (
        f'{label}: CLASH regressed ({fit["counts"]["CLASH"]} > origin/main {main_rec["clash_counts"]["CLASH"]}): {fit["clashes"][:5]}'
    )

    p_trim = prefix + '_trim_'
    p_fs = prefix + '_fs_'
    trim_clashes = [
        c for c in fit['clashes']
        if any(
            p_trim in str(c.get(fld, '')) or p_fs in str(c.get(fld, ''))
            for fld in ('detail', 'part', 'other')
        )
    ]
    assert not trim_clashes, f'{label}: trim clashes detected: {trim_clashes}'

    # Artoo Run 2: NEVER skip ARC/SWEEP on variants; assert zero new blocked bearings per weapon vs origin/main!
    blocked = _extract_blocked_sets(fit)
    main_arc = main_rec['arc_by_gun']
    main_sweep = main_rec['sweep_by_gun']
    for gun_id, head_bs in blocked['arc_by_gun'].items():
        new_arc = sorted(set(head_bs) - set(main_arc.get(gun_id, [])))
        assert not new_arc, (
            f'{label}: ARC regression on {gun_id}: newly blocked bearings {new_arc} '
            f'(head={head_bs}, origin/main={main_arc.get(gun_id, [])})'
        )
    new_arc_nb = set(map(tuple, blocked['arc_non_bearing'])) - set(map(tuple, main_rec['arc_non_bearing']))
    assert not new_arc_nb, f'{label}: new non-bearing ARC hits vs origin/main: {sorted(new_arc_nb)}'
    for gun_id, head_bs in blocked['sweep_by_gun'].items():
        new_sw = sorted(set(head_bs) - set(main_sweep.get(gun_id, [])))
        assert not new_sw, (
            f'{label}: SWEEP regression on {gun_id}: newly blocked bearings {new_sw} '
            f'(head={head_bs}, origin/main={main_sweep.get(gun_id, [])})'
        )
    new_sw_nb = set(map(tuple, blocked['sweep_non_bearing'])) - set(map(tuple, main_rec['sweep_non_bearing']))
    assert not new_sw_nb, f'{label}: new non-bearing SWEEP hits vs origin/main: {sorted(new_sw_nb)}'

    # 8. Explicit weapon_match check against tables.json (incl. #1988 torp F on E14/E14_guard)
    ship_json = json.loads((RECIPE / 'ships' / build_cfg['recipe']).read_text(encoding='utf-8'))
    wm_res, wm_probs = weapon_match.run(ship, ship_json['game_ship'])
    assert wm_res['result'] == 'PASS' and not wm_probs, (
        f'{label}: weapon_match FAIL ({len(wm_probs)} problems): {wm_probs}'
    )

    # 9. Real contract.to_recipe(), full unrounded payload parity vs origin/main, and Stage 4 plumbing.audit()
    rec = contract.to_recipe(ship, ship_json)
    assert rec['guns'] == build_cfg['guns'] and rec['engines'] == build_cfg['engines'], f'{label}: {rec}'
    sc = bpy.context.scene
    r209_hp_head = json.loads(sc.get('r209_hp', '{}'))
    r209_points_head = json.loads(sc.get('r209_points', '[]'))
    r209_guns_head = json.loads(sc.get('r209_guns', '[]'))
    assert len(r209_hp_head.get('muzzles', [])) == build_cfg['muzzles'], (
        f'{label}: muzzle hardpoint count drifted ({len(r209_hp_head.get("muzzles", []))} vs {build_cfg["muzzles"]})'
    )
    assert len(r209_hp_head.get('engines', [])) == build_cfg['engines'], (
        f'{label}: engine hardpoint count drifted ({len(r209_hp_head.get("engines", []))} vs {build_cfg["engines"]})'
    )
    hp_tag = _verify_hardpoint_parity(
        label, spec, rec, k_points_head, r209_points_head, r209_hp_head, r209_guns_head, main_rec,
    )

    mesh_objs = [o for o in sc.objects if o.type == 'MESH']
    s4_hull = [o for o in mesh_objs if o.get('role') == 'hull']
    s4_parts = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None) for g in r209_guns_head]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
    au = PB.audit(s4_hull, s4_parts, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                  l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    arc_n = sum(len(v) for v in blocked['arc_by_gun'].values())
    sw_n = sum(len(v) for v in blocked['sweep_by_gun'].values())
    bore_note = (
        f', tp1_bores=OPEN(center={tp_center_hits},outer={tp_outer_hits})'
        if tp_center_hits else ''
    )
    print(
        f'PASS Eclipse trim ({label}): {len(trim_objs)} trim objs ({len(trim_lens_objs)} lens ports), '
        f'{len(islands_all)} islands seated (0 floating, min_sv={min_signed_vol:.2e}), direct_ov=0, sglass_ov=0, '
        f'non_manifold={non_manifold_total}, zero_faces={zero_faces_total}, '
        f'total_tris={total_tris}, trim_tris={trim_tris}, breach_surf_dist={min_breach_d:.3f}, '
        f'weapon_match=PASS, hp_parity={hp_tag}, CLASH={fit["counts"]["CLASH"]}, '
        f'ARC_bearings={arc_n}(+0), SWEEP_bearings={sw_n}(+0), trim_clashes=0{bore_note}, '
        f'stage4_audit=PASS ({build_cfg["recipe"]})',
        flush=True,
    )


def main():
    args = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    if '--write-baseline' in args:
        idx = args.index('--write-baseline')
        ref = args[idx + 1] if idx + 1 < len(args) and not args[idx + 1].startswith('--') else 'origin/main'
        data = build_git_baseline(ref)
        write_formatted_baseline(data, BASELINE_PATH)
        print(f'WROTE {BASELINE_PATH} from {ref} ({data["commit"][:10]}, {len(data["recipes"])} recipes)', flush=True)
        return

    assert BASELINE_PATH.exists(), f'Missing baseline snapshot {BASELINE_PATH}'
    baseline = json.loads(BASELINE_PATH.read_text(encoding='utf-8'))

    if '--compare-ref' in args:
        idx = args.index('--compare-ref')
        ref = args[idx + 1] if idx + 1 < len(args) else 'origin/main'
        live = build_git_baseline(ref)
        d, msg = _max_struct_diff(live['recipes'], baseline['recipes'], f'baseline({ref})')
        assert d <= 1e-9, f'trim_main_baseline.json differs from live {ref}: {msg}'
        print(f'PASS Eclipse trim: trim_main_baseline.json matches live {ref} ({live["commit"][:10]}) to {d:.2e}', flush=True)
        baseline = live

    check_stack_and_palette()
    for spec in FLEET_SPECS:
        for bcfg in spec['builds']:
            check_ship(spec, bcfg, baseline)
    print(
        f'PASS Eclipse trim_selftest: all 5 capital hulls and all 3 variants green '
        f'(8/8 recipes, baseline={baseline["commit"][:10]})',
        flush=True,
    )


if __name__ == '__main__':
    main()
