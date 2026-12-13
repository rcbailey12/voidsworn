"""Private variant bakes, Godot look sheets, and join, anchor and lattice proof."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tarfile
from tempfile import mkdtemp

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
from picture_provenance import Review, sidecar, verify

R545 = '9563f51030e6aacb3842b73e0f47bdeb07417503'
JOIN_FIX = '1de37dca4f6d12c18dc5621a085393f777488e41'
# PR 2901 squash-merged the #2894 fixes onto main here; main bakes carry the fixes without having JOIN_FIX as an ancestor.
JOIN_FIX_MAIN = 'afb30f22'
CHORUS_BEFORE = '2d0c41e2bdeb78fddc8877b67567023758cd4396'
CHORUS_RUN3 = '07364693db4e4fc7e6e0770f331a4987225f9e30'
CHORUS_RUN4 = '80c15921bc393d42e8bf6902a1d7676bebebcac7'
PRISM_BEFORE = '80c15921bc393d42e8bf6902a1d7676bebebcac7'
PREVIEW_BENCH = Path(__file__).with_name('preview_capture.gd')
PREVIEW_HOOK = 'var overlay = load("res://bench/anchor_overlay.gd").new()'
JOIN_PAIRS = {'B21_11': ('C0', 'C1+A3b'), 'I15_11': ('G0', 'G3s')}
KEY_R545 = (.70, .13, .70)
KEY_SEAT = '\tkey.directional_shadow_max_distance = 600.0\n'
KEY_PROBE = '''\tvar quarter_turn := args.has("key-quarter-turn")
\tif quarter_turn:
\t\tkey.transform = key.transform.rotated(Vector3.UP, PI / 2.0)
\tvar key_dir := key.transform.basis.z
\treport["key_yaw"] = 90 if quarter_turn else 0
\treport["key_direction"] = [key_dir.x, key_dir.y, key_dir.z]
'''
TITLE = 'variant bake, not installed'
VT = Path.home() / 'Downloads' / 'voidsworn_test'
INSTALLED = VT / 'build' / 'godot'
SHOTS = VT / 'board' / 'issue-2878' / 'shots'
BLENDER = VT / 'blender' / 'blender-4.5.14-windows-x64' / 'blender.exe'
GODOT = VT / 'godot' / 'Godot_v4.7.2-stable_win64_console.exe'
RECIPE = ROOT / 'tools' / 'recipe'
TMO = ROOT / 'tools' / 'pc' / 'tmo.bat'

PILOTS = {
    'G': ('ithar', 'ithar_GP1', 'GP1', 'I15_11', 'Glasswrights'),
    'C': ('chorus', 'chorus_C11', 'C11', 'B21_11', 'Chorus'),
}
VARIANTS = {
    'G1': 'Calm marble',
    'G2': 'Deep leaves',
    'G2s': 'Deep leaves, satin pearl',
    'G3': 'Etched pearl',
    'G3s': 'Etched pearl, satin pearl',
    'G4': 'Smoked glass',
    'G5': 'Weathered elite',
    'C1': 'Wet chitin',
    'C2': 'Dry hide',
    'C3': 'Deep red flesh',
    'C4': 'Scarred shell',
    'C5': 'Dim pores',
    'A1': 'Segmented carapace',
    'A2': 'Grown-in plates',
    'A3': 'Shell and spine',
    'C1+A3b': 'Satin grown plates, fused spine',
}
GROUPS = {
    'G': ('G', 'G0', ('G1', 'G2', 'G3', 'G4', 'G5')),
    'C': ('C', 'C0', ('C1', 'C2', 'C3', 'C4', 'C5')),
    'A': ('C', 'C0', ('A1', 'A2', 'A3')),
    'GF': ('G', 'G0', ('G2', 'G2s', 'G3', 'G3s')),
    'AF': ('C', 'C0', ('A3', 'C1+A3b')),
    'CF': ('C', 'C0', ('C1+A3b',)),
    'GL': ('G', 'G3s', ()),
}
BAKE_MODES = {'finalists': ['GF', 'AF'], 'full': ['G', 'C', 'A'], 'armour': ['A'], 'chorus': ['CF'],
              'glasswright': ['GL']}
ARMOUR_GROUPS = {'A', 'AF', 'CF'}
ARMOUR_VARIANTS = {variant for key in ARMOUR_GROUPS for variant in GROUPS[key][2]}
REGIONS = ('bow', 'mid', 'stern', 'belly')
CAMERAS = (26, 170)
DAMAGE_ROWS = Path('bench/look_moments_wounds_v2.json')
DAMAGE_MOMENTS = {'hit': 'w2a', 'death': 'w2d'}
COHESION_LAYERS = {'body', 'trail', 'impact', 'core', 'debris', 'scorch'}
# Native source pixels from the Board's 1920 x 1080 framing. The 26 crop highlights
# the hull finish. The 170 crop has room for the silhouette, including the Chorus veils.
CLOSE = {'I15_11': (540, 335, 1270, 875), 'B21_11': (520, 438, 1250, 978)}
BATTLE = (885, 480, 1025, 606)


def read(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def write(path, data):
    path.write_text(json.dumps(data, indent=2) + '\n', encoding='utf-8')


def file_hash(path):
    with path.open('rb') as file:
        return hashlib.file_digest(file, 'sha256').hexdigest()


def git(*args):
    return subprocess.check_output(['git', '-C', ROOT, *args]).decode('utf-8').strip()


def moments_game_pin(game_pin=None):
    pin = git('rev-parse', '--verify', '--end-of-options', f'{game_pin or "HEAD"}^{{commit}}')
    if not git('for-each-ref', f'--contains={pin}', '--count=1', 'refs/remotes/origin/'):
        raise ValueError(f'moments game pin {pin} is not in fetched origin history')
    return pin


def cmd_args(*args):
    # /s strips the extra outer quotes, leaving each path separately quoted.
    args = tuple(map(str, args))
    if any(any(c in arg for c in '"%\r\n') for arg in args):
        raise ValueError('unsupported character in PC job command')
    # The watchdog reads the raw line for seconds and flags like --headless.
    # Quote paths and values, but leave safe switches and counts bare.
    return '"' + ' '.join(arg if re.fullmatch(r'\d+|-[-\w]+', arg, re.ASCII) else f'"{arg}"' for arg in args) + '"'


def run(log, program, *args, env=None):
    print(f'{log.parent.name}/{log.name.removesuffix(".txt")}', flush=True)
    cmd = os.environ.get('ComSpec', r'C:\Windows\System32\cmd.exe')
    with log.open('w', encoding='utf-8') as output:
        if Path(program).suffix.lower() == '.bat':
            subprocess.run(f'"{cmd}" /d /v:off /s /c {cmd_args(program, *args)}',
                           executable=cmd, cwd=ROOT, env=env, stdout=output,
                           stderr=subprocess.STDOUT, check=True)
        else:
            subprocess.run([program, *args], cwd=ROOT, env=env,
                           stdout=output, stderr=subprocess.STDOUT, check=True)
    return log.read_text(encoding='utf-8', errors='replace')


def step(log, seconds, program, *args, cpu=False, env=None):
    step_env = dict(env or pc_env())
    step_env['TMO_STEP'] = f'{step_env["PC_GPU_ISSUE"]} {log.parent.name} {log.stem}'
    step_env['PC_GPU_MODE'] = 'none' if cpu else ''
    return run(log, TMO, str(seconds), program, *args, env=step_env)


def pc_env():
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith(('TMO_', 'R209_', 'GW_', 'PICTURE_'))}
    env.update(PC_GPU_ISSUE=env.get('PC_GPU_ISSUE') or '2878', PC_GPU_MODE='', VS_FLEET_LIGHTING='1', VS_SHIP_LOOK_V2='1',
               VS_WOUNDS_V2='1', PICTURE_PYTHON=sys.executable, PICTURE_SOURCE_REPO=str(ROOT),
               PICTURE_STAMP_TOOL=str(ROOT / 'tools' / 'picture_provenance.py'))
    return env


def preflight():
    lane = os.environ.get('PC_GPU_LANE') or os.environ.get('CODEX_LANE')
    if lane and lane.upper() in 'CDEFGHIJKL':
        raise ValueError(f'lane {lane} is code-only. Use the Board GPU queue')
    if os.environ.get('PC_RUNNER_TEST') == '1':
        raise ValueError('the GPU pilot cannot run in runner test mode')
    pin = git('rev-parse', 'HEAD')
    if git('status', '--porcelain', '--', 'godot', 'tools', 'contrib/opus/pc/look_variants'):
        raise ValueError('use the exact committed pilot checkout')
    for path in (BLENDER, GODOT):
        if not path.is_file():
            raise FileNotFoundError(path)
    return pin


def pilot_for(variant):
    return PILOTS['C' if variant in ARMOUR_VARIANTS else variant[0]]


def geometry_hash(path):
    """Hash the exported positions, normals, topology and node transforms, not its paint."""
    sys.path.insert(0, str(RECIPE))
    from check_export import accessor, read_glb
    g, blob = read_glb(str(path))
    h = hashlib.sha256()
    nodes = [{k: n[k] for k in ('name', 'mesh', 'children', 'matrix', 'translation', 'rotation', 'scale') if k in n}
             for n in g['nodes']]
    h.update(json.dumps(nodes, sort_keys=True).encode())
    for mesh in g['meshes']:
        for prim in mesh['primitives']:
            h.update(bytes([prim.get('mode', 4)]))
            for i in (prim['attributes']['POSITION'], prim['attributes'].get('NORMAL'), prim.get('indices')):
                if i is not None:
                    a = accessor(g, blob, i)
                    h.update(str((a.dtype.str, a.shape)).encode())
                    h.update(a.tobytes())
    return h.hexdigest()


def pin_armour_anchors(preview, control, code):
    """Carry over the fresh control's fitted skin anchors, not a new auto-fit.

    The stage 7 fit can pick a different spot on a new skin. Only the private
    preview's movable skin-anchor nodes are changed here. The normal export
    check must still accept every carried point on the actual variant mesh.
    """
    sys.path.insert(0, str(RECIPE))
    from glb_io import read_glb
    prefix = ('hp_breach_', 'hp_board_', 'hp_rcs_')
    path = preview / f'{code}.glb'
    doc, blob = read_glb(str(path))
    base, _ = read_glb(str(control / path.name))
    nodes = {n['name']: n for n in base['nodes'] if n.get('name', '').startswith(prefix)}
    if not nodes or set(nodes) != {n['name'] for n in doc['nodes'] if n.get('name', '').startswith(prefix)}:
        raise ValueError(f'{preview}: skin-anchor roster differs from the fresh control')
    for i, node in enumerate(doc['nodes']):
        if node.get('name') in nodes:
            if any(key in node or key in nodes[node['name']] for key in ('mesh', 'children')):
                raise ValueError(f"{node['name']}: expected a leaf anchor")
            doc['nodes'][i] = nodes[node['name']]
    js = json.dumps(doc, separators=(',', ':')).encode('utf-8')
    js += b' ' * (-len(js) % 4)
    with path.open('wb') as f:
        f.write(struct.pack('<4sII', b'glTF', 2, 28 + len(js) + len(blob)))
        f.write(struct.pack('<I4s', len(js), b'JSON') + js)
        f.write(struct.pack('<I4s', len(blob), b'BIN\0') + blob)
    manifest_path = preview / 'manifest_entry.json'
    manifest = read(manifest_path)
    manifest['files'][path.name] = dict(bytes=path.stat().st_size, sha256=file_hash(path))
    write(manifest_path, manifest)
    report_name = f'{code}_export.json'
    report = read(preview / report_name)
    base_report = read(control / report_name)
    anchors = {row['name']: row for row in base_report['hard_points'] if row['name'] in nodes}
    if set(anchors) != set(nodes):
        raise ValueError('fresh control has no complete fitted anchor report')
    report['hard_points'] = [anchors.get(row['name'], row) for row in report['hard_points']]
    report['authored_moved'] = base_report['authored_moved']
    report['anchor_control'] = 'C0'
    report.update(manifest=manifest, files=manifest['files'])
    write(preview / report_name, report)


def exported_files(folder):
    manifest = read(folder / 'manifest_entry.json')['files']
    files = {name: file_hash(folder / name) for name in manifest}
    if not files or files != {name: row['sha256'] for name, row in manifest.items()}:
        raise ValueError(f'{folder}: export manifest does not match its files')
    return files


def armour_coverage(log, code, variant):
    prefix = f'[2878] {code} {variant} armour '
    lines = [line[len(prefix):] for line in log.splitlines() if line.startswith(prefix)]
    if len(lines) != 1:
        raise ValueError(f'{variant}: no unique armour geometry receipt')
    coverage = json.loads(lines[0])
    if set(coverage) != set(REGIONS) or not all(80 <= value <= 100 for value in coverage.values()):
        raise ValueError(f'{variant}: missing or incomplete shell coverage: {coverage}')
    return coverage


def bake_one(out, variant, pin):
    _, recipe, cell, code, _ = pilot_for(variant)
    ship = RECIPE / 'ships' / f'{recipe}.json'
    data = read(ship)
    if (data['cell'], data['game_code'], data['sheet'], data['bake']) != (cell, code, recipe, 'stack'):
        raise ValueError(f'{recipe} no longer names {code} and its stage 5 paint stack')
    leg = out / variant
    leg.mkdir()
    paint = leg / 'paint' / recipe
    env = pc_env()
    env.update(SHIP=recipe, RECIPE_NOPAUSE='1',
               R209_PAINT_ROOT=str(paint.parent), R209_CONTRAST_PREVIEW_ROOT=str(out))
    # Issue 3018 run 3: an unset switch now builds C1+A3b on every Chorus hull, so the C0 control names itself.
    env['R209_LOOK_VARIANT'] = variant
    run(leg / 'stage5.txt', RECIPE / '5_paint_bake.bat', env=env)
    log = (paint / 'log_bake.txt').read_text(encoding='utf-8', errors='replace')
    coverage = None
    if variant in ARMOUR_VARIANTS:
        coverage = armour_coverage(log, code, variant)
        if variant == 'C1+A3b' and not all((f'[2878] {code} {variant} preview stack' in log,
                                            re.search(r'\[2878\] B21_11 C1\+A3b: [78] crest-welded blades', log))):
            raise ValueError(f'{variant}: stage 5 did not select both the preview paint and the fused spine')
    elif variant == 'C0':
        if '[2878]' in log:
            raise ValueError(f'{variant}: fresh control unexpectedly selected a variant')
    elif f'[2878] {code} {variant} preview stack' not in log:
        raise ValueError(f'{variant}: stage 5 did not select the requested preview stack')
    if not any('Cycles device:' in line and 'RTX 5080' in line
               and ('OPTIX' in line or 'CUDA' in line) for line in log.splitlines()):
        raise ValueError(f'{variant}: stage 5 did not use the RTX 5080')
    if 'PASS detail check' not in (paint / 'log_detail.txt').read_text(encoding='utf-8', errors='replace'):
        raise ValueError(f'{variant}: strict detail check did not pass')
    report = read(paint / f'{cell}.json')
    if (report['res'], report['parts_res'], report['samples']) != (4096, 4096, 64):
        raise ValueError(f'{variant}: unexpected stage 5 settings')
    blend = paint / f'{cell}.blend'
    preview = leg / 'preview' / code
    step(leg / 'preview.txt', 1800, BLENDER, '-b', '--python-exit-code', '1', blend,
         '-P', RECIPE / 'export7.py', '--', ship, preview, 'preview=1', env=env, cpu=True)
    if not (preview / 'export_status.txt').read_text().startswith('WRITTEN'):
        raise ValueError(f'{variant}: preview exporter did not finish')
    if coverage:
        pin_armour_anchors(preview, out / 'C0' / 'preview' / code, code)
    checked = run(leg / 'check_export.txt', sys.executable, '-B', RECIPE / 'check_export.py',
                  ship, preview, f'src={paint}', env=env)
    if f'PASS {code} game export:' not in checked:
        raise ValueError(f'{variant}: check_export did not pass')
    if variant == 'C1+A3b':
        selftest = ROOT / 'tools/blender/kits/chorus/hardpoint_selftest.py'
        step(leg / 'hardpoint_selftest.txt', 120, BLENDER, '-b', '-t', '4', '--python-exit-code', '1',
             '-P', selftest, '--', out / 'C0' / 'preview' / code, preview, cpu=True, env=env)
    export = read(preview / f'{code}_export.json')
    receipt = dict(recipe_commit=pin, variant=variant, code=code, files=exported_files(preview),
                   geometry_sha256=geometry_hash(preview / f'{code}.glb'),
                   hard_points=export['hard_points'], weapons=export['weapons'],
                   triangles=export['triangles'], coverage=coverage, stage=TITLE)
    write(leg / 'checked.json', receipt)
    return receipt


def legs_for(groups):
    return list(dict.fromkeys(v for group in groups for v in (GROUPS[group][1], *GROUPS[group][2])))


def compare_exports(exports, groups):
    for group in groups:
        _, control, variants = GROUPS[group]
        base = exports[control]
        for variant in variants:
            test = exports[variant]
            same_geometry = test['geometry_sha256'] == base['geometry_sha256']
            if variant == 'C1+A3b' and test['code'] == 'B21_11':
                # The physical thorn sockets changed. Compare all other points
                # and the authored slot, weapon and arc of every weapon.
                contract = lambda r: ([p for p in r['hard_points'] if p.get('weapon') != 'tendril'],
                                      [(w['slot'], w['weapon'], w['arc']) for w in r['weapons']])
            else:
                contract = lambda r: (r['hard_points'], r['weapons'])
            if contract(test) != contract(base):
                raise ValueError(f'{variant}: fitted hard points or weapon arcs differ from {control}')
            if same_geometry == (group in ARMOUR_GROUPS) or test['files'] == base['files']:
                raise ValueError(f'{variant}: wrong geometry or unchanged export versus {control}')
        if group == 'AF' and exports['A3']['geometry_sha256'] == exports['C1+A3b']['geometry_sha256']:
            raise ValueError('C1+A3b retained the old A3 spine geometry')


def bake(groups, shots=None):
    pin = preflight()
    out = Path(mkdtemp(prefix='look-2878-')).resolve()
    print(f'Run folder: {out}', flush=True)
    exports = {variant: bake_one(out, variant, pin) for variant in legs_for(groups)}
    compare_exports(exports, groups)
    proof = dict(recipe_commit=pin, groups=groups, stage=TITLE)
    if shots is not None:
        proof['shots'] = str(shots)
    write(out / 'baked.json', proof)
    next_step = 'join_proof.bat glasswright' if groups == ['GL'] else 'variant_sheets.bat'
    print(f'PASS: {len(exports)} bakes and export checks. Use {next_step} with "{out}".', flush=True)


def cache_receipt(game, code):
    row = read(game / 'gen' / 'manifest.json')['ships'][code]
    scene = game / row['res'][6:]
    if row['res'] != f'res://gen/ships/{code}.scn' or not scene.stat().st_size:
        raise ValueError(f'{code}: missing generated hull, refusing a placeholder')
    files = json.loads(row['src'])
    if (f'{code}.glb' not in files or not any(p.endswith('_parts_normal.png') for p in files)
            or any(len(stat) != 3 or stat[1] <= 0 or not re.fullmatch('[a-f0-9]{64}', stat[2])
                   for stat in files.values())):
        raise ValueError(f'{code}: no complete generated hull source stamp')
    return dict(manifest_row=row, scene_sha256=file_hash(scene),
                files={name: stat[2] for name, stat in files.items()})


def installed_receipts():
    return {row[3]: dict(build_info=read(INSTALLED / 'build_info.json'),
                         **cache_receipt(INSTALLED, row[3])) for row in PILOTS.values()}


def capture_bench(game, rendered_pin, *, preview=False, moments=False):
    """Add a key-only probe to the private bench, never to the checkout."""
    bench = game / 'bench' / 'look_bench.gd'
    if rendered_pin == R545 or moments:
        source = bench.read_text(encoding='utf-8')
        if source.count(KEY_SEAT) != 1:
            raise ValueError('R545 look bench key seat changed')
        source = source.replace(KEY_SEAT, KEY_SEAT + KEY_PROBE)
        if preview:
            if source.count(PREVIEW_HOOK) != 1:
                raise ValueError('R545 look bench anchor hook changed')
            source = source.replace(PREVIEW_HOOK, PREVIEW_HOOK.replace('anchor_overlay.gd', PREVIEW_BENCH.name))
        bench.write_text(source, encoding='utf-8', newline='\n')
    rig = dict(rendered_game_commit=rendered_pin, bench_sha256=file_hash(bench),
               battle_grade=rendered_pin == R545 or moments)
    if moments:
        # The pinned bench still uses LOOK.apply's R545 calibration. Keep its
        # battle grade and verify its key, without replacing any effects scripts.
        rig.update(lighting_commit=R545, layer_split='all')
    if preview:
        overlay = ROOT / 'godot' / 'bench' / 'anchor_overlay.gd'
        for script in (PREVIEW_BENCH, overlay):
            shutil.copyfile(script, bench.parent / script.name)
        rig.update(preview_sha256=file_hash(PREVIEW_BENCH), anchor_overlay_sha256=file_hash(overlay))
    return rig


def private_project(out, install, rendered_pin, *, preview=False, moments=False):
    game = out / 'godot'
    if game.exists():
        raise ValueError(f'private capture project already exists: {game}')
    # Use the pinned game tree, independent of the branch's merge history and installed scripts.
    with subprocess.Popen(['git', '-C', ROOT, 'archive', rendered_pin, 'godot'], stdout=subprocess.PIPE) as archive:
        with tarfile.open(fileobj=archive.stdout, mode='r|') as stream:
            stream.extractall(out, filter='data')
        if archive.wait():
            raise ValueError(f'could not unpack lighting rig {rendered_pin}')
    rig = capture_bench(game, rendered_pin, preview=preview, moments=moments)
    # Picture provenance reads res://tools/picture_font.json, which lives at the repo root, not under godot/
    # (2878 armour sheets died with "save error 20" without it). Take it from the game pin.
    (game / 'tools').mkdir(parents=True, exist_ok=True)
    (game / 'tools' / 'picture_font.json').write_bytes(
        subprocess.run(['git', '-C', ROOT, 'show', f'{rendered_pin}:tools/picture_font.json'],
                       check=True, capture_output=True).stdout)
    # This describes the archive's scripts and renderer, not the hull assets
    # layered over it. The latter get their own receipts.
    date = git('show', '-s', '--format=%ct', rendered_pin)
    write(game / 'build_info.json',
          dict(commit=rendered_pin, commit_date=datetime.fromtimestamp(int(date), timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')))
    shutil.copytree(INSTALLED / 'gen', game / 'gen')
    for code in install:
        if cache_receipt(game, code) != {k: install[code][k] for k in ('manifest_row', 'scene_sha256', 'files')}:
            raise ValueError(f'{code}: installed control cache changed during copy')
    step(out / 'import.txt', 2400, GODOT, '--headless', '--path', game, '--import', cpu=True)
    if not (game / '.godot' / 'global_script_class_cache.cfg').is_file():
        raise ValueError('private Godot import did not produce its class cache')
    return game, rig


def bench_rows(pilots, cameras):
    return dict(cameras=list(cameras), cell=[1920, 1080], crop={str(c): [1920, 1080] for c in cameras},
                rows=[dict(strict=True, id=f'intact_{code}', label=f'{code} intact', group='Intact cruisers',
                           tgt=[fac, 'Cruiser'], expect_code=code, windows=[['event', .2, 1]],
                           key=0, **{'do': 'hold'}) for fac, _, _, code, _ in pilots])


def capture_rows(pilots, cameras, shared=None):
    config = bench_rows(pilots, cameras)
    if shared is not None:
        source = {row['id']: row for row in shared['rows']}
        for intact in tuple(config['rows']):
            code = intact['expect_code']
            for moment, prefix in DAMAGE_MOMENTS.items():
                row = source[f'{prefix}_{code}']
                if (row['expect_code'], row['tgt']) != (code, intact['tgt']):
                    raise ValueError(f'{code}: wrong target in the shared {moment} row')
                # Use the final shared sample, the settled wreck for w2d.
                anchor, offset, _ = row['windows'][-1]
                config['rows'].append(dict(row, id=f'{moment}_{code}', strict=True, key=0,
                                           windows=[[anchor, offset, 1]]))
    return config


def moment_path(row_id, camera):
    return f'moments/{row_id}__c{camera}.png'


def dry_run(leg, game_pin=None):
    pin = moments_game_pin(game_pin)
    shared = json.loads(git('show', f'{pin}:godot/{DAMAGE_ROWS.as_posix()}'))
    config = capture_rows(PILOTS.values(), CAMERAS, shared)
    leg.mkdir(parents=True, exist_ok=True)
    write(leg / 'rows.json', dict(config, rendered_game_commit=pin))
    frames = [f'bench/{moment_path(row["id"], cam)}' for row in config['rows'] for cam in config['cameras']]
    write(leg / 'frames.json', frames)
    print(f'Dry run, no renders, game {pin}: {leg.resolve()}')
    print('\n'.join(frames))


def capture(game, leg, pin, rig, pilots, assets, *, rotated=False, cameras=CAMERAS):
    pilots = tuple(pilots)
    layer_split = rig.get('layer_split')
    shared = read(game / DAMAGE_ROWS) if layer_split == 'all' and not rotated else None
    rows = leg / 'rows.json'
    leg.mkdir(parents=True, exist_ok=True)
    write(rows, capture_rows(pilots, (26,) if rotated else cameras, shared))
    out = leg / 'bench'
    flags = ['--battle-grade'] if rig['battle_grade'] else []
    if rotated:
        flags.append('--key-quarter-turn')
    env = pc_env()
    if layer_split:
        # Wave 2 and the Chorus rupture are behind the shared layer switch.
        env['VS_LAYER_SPLIT'] = layer_split
    # The pinned archive predates preview-aware stamps. Update only the stamp helper in the private project.
    shutil.copyfile(ROOT / 'godot/tools/picture_provenance.gd', game / 'tools/picture_provenance.gd')
    # Even the installed control hull runs with a private game and the Wave 2
    # switch, so these pictures do not show the installed build.
    preview = bool(layer_split) or any(asset.get('stage') == TITLE for asset in assets.values())
    if preview:
        env['PICTURE_PREVIEW_ASSET'] = '1'
    # The archive is not a Git checkout. Read its own build_info stamp, not
    # the checkout that ran this script.
    env['PICTURE_SOURCE_REPO'] = str(game)
    env.pop('PICTURE_STAMP_TOOL')
    log = step(leg / 'bench.txt', 1800, GODOT, '--path', game, '--rendering-method', 'forward_plus',
               '--fixed-fps', '60', '--disable-vsync', '--windowed', '--resolution', '1920x1080',
               'res://bench/look_bench.tscn', '--', '--out', out, '--commit', rig['rendered_game_commit'],
               '--part', 'moments', '--moments', rows, *flags, env=env)
    if 'LOOK_BENCH_DONE' not in log or any(s in log for s in ('SCRIPT ERROR', 'placeholder hull', 'CODE MISMATCH')):
        raise ValueError(f'{leg.name}: look bench did not finish cleanly')
    for pilot in pilots:
        code = pilot[3]
        pictures = (checked_pictures(leg, code, rig, rotated, ('intact', *DAMAGE_MOMENTS), cameras=cameras)
                    if shared is not None else bench_pictures(leg, code, rig, rotated, cameras=cameras))
        for path in pictures.values():
            record = verify(path)
            if layer_split and record['stage'] != 'pre-merge capture':
                raise ValueError(f'{path.name}: cohesion frame must be stamped pre-merge capture')
            record['look_variant_proof'] = frame_receipt(leg, pin, rig, rotated, assets[code])
            write(sidecar(path), record)


def frame_receipt(leg, pin, rig, rotated, asset):
    return dict(rig, recipe_commit=pin, leg=leg.parent.name if rotated else leg.name,
                key_yaw=90 if rotated else 0, asset=asset)


def bench_report(leg, rig, rotated=False):
    report = read(leg / 'bench' / 'bench.json')
    rendered_pin = rig['rendered_game_commit']
    if (report.get('commit') != rendered_pin or report.get('warnings') or 'RTX 5080' not in report.get('adapter', '')
            or report.get('bench_sha256') != rig['bench_sha256'] or report.get('battle_grade', False) != rig['battle_grade']
            or not all(report.get(k) is True for k in ('fleet_lighting', 'ship_look_v2', 'wounds_v2'))):
        raise ValueError(f'{leg}: wrong capture source, diagnostics, adapter or lighting settings')
    if rig.get('lighting_commit', rendered_pin) == R545:
        x, y, z = KEY_R545
        expected = (z, y, -x) if rotated else (x, y, z)
        actual = report.get('key_direction', [])
        if (report.get('key_yaw') != (90 if rotated else 0) or len(actual) != 3
                or not all(math.isclose(a, e / math.hypot(*expected), abs_tol=1e-5) for a, e in zip(actual, expected))):
            raise ValueError(f'{leg}: bench did not draw the expected direction of the key')
    if rig.get('layer_split') == 'all' and not COHESION_LAYERS.issubset(report.get('layer_split', [])):
        raise ValueError(f'{leg}: bench did not enable the shared damage layers')
    return report


def bench_pictures(leg, code, rig, rotated=False, *, cameras=CAMERAS):
    return {cam: path for (_, cam), path in checked_pictures(
        leg, code, rig, rotated, ('intact',), cameras=cameras).items()}


def checked_pictures(leg, code, rig, rotated, moments, *, cameras=CAMERAS):
    bench = leg / 'bench'
    report = bench_report(leg, rig, rotated)
    rendered_pin = rig['rendered_game_commit']
    cameras = (26,) if rotated else cameras
    expected = {(f'{moment}_{code}', cam) for moment in moments for cam in cameras}
    ids = {row_id for row_id, _ in expected}
    stills = {}
    for row in report['stills']:
        row_id = row.get('id')
        if row_id not in ids:
            continue
        cam = row.get('cam')
        frame = (row_id, cam)
        if row.get('code') != code or row.get('sim_only') or frame not in expected or frame in stills:
            raise ValueError(f'{leg.name}: bad bench row {row}')
        relative = moment_path(row_id, cam)
        path = bench / relative
        provenance = verify(path)
        if (row['file'] != relative or provenance['source_commit'] != rendered_pin
                or provenance['source_dirty']):
            raise ValueError(f'{leg.name}: wrong image or provenance for {row_id} at camera {cam}')
        stills[frame] = path
    if missing := expected - stills.keys():
        raise ValueError(f'{leg.name}: missing bench frames {sorted(missing)}')
    return stills


def label(draw, point, text, size, fill):
    draw.text(point, text, font=ImageFont.load_default(size=size), fill=fill)


def make_sheet(out, dest, pin, rig, group, installed, exports, *, rotated=False):
    prefix, control, variants = GROUPS[group]
    _, _, _, code, faction = PILOTS[prefix]
    cells = ['Today', control, *variants]
    battle_w, battle_h = (BATTLE[i + 2] - BATTLE[i] for i in range(2))
    crop = CLOSE[code]
    close_w, close_h = (crop[i + 2] - crop[i] for i in range(2))
    cell_w = close_w + 24 if rotated else 3 * battle_w + close_w + 36
    board = Image.new('RGB', (cell_w * len(cells) + 16, 720), '#141b25')
    draw = ImageDraw.Draw(board)
    basis = {'A': 'armour changes only, same paint and fitted points',
             'CF': 'Satin grown plates, same fitted points.',
             'AF': 'A3 uses stock paint. C1+A3b changes armour and paint. Same fitted points.'}.get(
                 group, 'paint changes only, matching exported geometry and fitted points')
    control_label = 'Prior finish, fresh bake' if control == 'G0' else 'Fresh control, switch off'
    control_key = 'prior finish, fresh bake' if control == 'G0' else 'fresh kit, switch off'
    label(draw, (14, 5), f'{code}  |  {faction}  |  {TITLE}  |  {control} = {control_key}  |  {basis}', 20, '#e8ecf3')
    light = 'R545 battle key' if rig['battle_grade'] else 'Dec 3 lineup key'
    if rotated:
        light += ' +90 degrees'
    label(draw, (14, 30), f'{light}   |   Rendered game {rig["rendered_game_commit"]}   |   Recipe and checked export {pin}',
          14, '#e8ecf3')
    review = Review('pre-merge capture')
    bottom = 0
    for idx, variant in enumerate(cells):
        x = 14 + idx * cell_w
        y = 62
        name = ('Installed reference, not the fresh control' if variant == 'Today'
                else control_label if variant == control else VARIANTS[variant])
        label(draw, (x, 45), f'{variant}  |  {name}', 17, '#f5d18c')
        leg = out / variant / 'key90' if rotated else out / variant
        frames = bench_pictures(leg, code, rig, rotated)
        expected = installed if variant == 'Today' else exports[variant]
        for path in frames.values():
            if verify(path).get('look_variant_proof') != frame_receipt(leg, pin, rig, rotated, expected):
                raise ValueError(f'{variant}: missing rendered asset receipt')
        close = review.open(frames[26])
        if close.width != 1920 or close.height < 1080:
            raise ValueError(f'{variant}: no native 1920 x 1080 frame')
        cx = x if rotated else x + 3 * battle_w + 12
        label(draw, (cx, y), 'Camera 26  |  full-size crop', 14, '#e8ecf3')
        board.paste(close.crop(crop).convert('RGB'), (cx, y + 20))
        bottom = max(bottom, y + 20 + close_h)
        if rotated:
            continue
        far = review.open(frames[170])
        if far.width != 1920 or far.height < 1080:
            raise ValueError(f'{variant}: no native 1920 x 1080 frame')
        far = far.crop(BATTLE).convert('RGB')
        board.paste(far, (x, y + 20))
        label(draw, (x, y), 'Camera 170  |  1:1', 14, '#e8ecf3')
        coverage = expected.get('coverage')
        if coverage:
            label(draw, (x + battle_w + 12, y + 25), 'Body & head, % plated by area', 14, '#e8ecf3')
            for i, pair in enumerate((REGIONS[:2], REGIONS[2:])):
                label(draw, (x + battle_w + 12, y + 48 + 19 * i),
                      '   '.join(f'{r.title()} {coverage[r]}%' for r in pair), 14, '#f5d18c')
        y3 = y + battle_h + 30
        label(draw, (x, y3), 'Camera 170  |  3x nearest', 14, '#e8ecf3')
        board.paste(far.resize((3 * battle_w, 3 * battle_h), Image.Resampling.NEAREST), (x, y3 + 20))
        bottom = max(bottom, y3 + 20 + 3 * battle_h)
    record = review.save(board, dest)
    if record['stamp_box'][1] < bottom:
        raise ValueError(f'{dest}: provenance covered source pixels')
    record['look_variant_proof'] = dict(rig, recipe_commit=pin, stage=TITLE, key_yaw=90 if rotated else 0,
                                        installed_control=installed,
                                        checked_exports={leg: exports[leg] for leg in cells[1:]})
    write(sidecar(dest), record)
    verify(dest)


def sheets(out, shots=None, *, game_pin=None):
    pin = preflight()
    rendered_pin = moments_game_pin(game_pin)
    proof = read(out / 'baked.json')
    baked_shots = proof.pop('shots', None)
    shots = shots or (Path(baked_shots) if baked_shots else SHOTS)
    groups = proof['groups']
    if groups == ['GL']:
        raise ValueError('single G3s bake: use join_proof.bat glasswright with the pinned #2894 before run')
    if (out.is_relative_to(ROOT) or groups not in BAKE_MODES.values()
            or proof != dict(recipe_commit=pin, groups=groups, stage=TITLE)):
        raise ValueError('use the private run folder from bake_variants.bat at this commit')
    exports = {}
    for variant in legs_for(groups):
        code = pilot_for(variant)[3]
        leg = out / variant
        preview = leg / 'preview' / code
        checked = read(leg / 'checked.json')
        if (checked['recipe_commit'] != pin or checked['variant'] != variant or checked['code'] != code
                or checked['stage'] != TITLE or exported_files(preview) != checked['files']
                or geometry_hash(preview / f'{code}.glb') != checked['geometry_sha256']):
            raise ValueError(f'{variant}: wrong checked-export receipt')
        exports[variant] = checked
    compare_exports(exports, groups)
    install = installed_receipts()
    attempt = Path(mkdtemp(prefix='capture-', dir=out))
    finalists = 'GF' in groups
    game, rig = private_project(attempt, install, rendered_pin, moments=True)
    today = attempt / 'Today'
    today.mkdir()
    capture(game, today, pin, rig, (PILOTS['C'],) if groups == ['CF'] else PILOTS.values(), install)
    if finalists:
        capture(game, today / 'key90', pin, rig, (PILOTS['G'],), install, rotated=True)
    for variant, checked in exports.items():
        pilot = pilot_for(variant)
        code = pilot[3]
        leg = attempt / variant
        leg.mkdir()
        preview = out / variant / 'preview'
        step(leg / 'cache.txt', 1800, GODOT, '--headless', '--path', game, '--script',
             'res://render/build_assets.gd', '--', '--ships-only', '--ships', preview, cpu=True)
        cache = cache_receipt(game, code)
        if cache['files'] != checked['files']:
            raise ValueError(f'{variant}: the bench cache did not use the checked preview bytes')
        capture(game, leg, pin, rig, (pilot,), {code: checked})
        if finalists and pilot == PILOTS['G']:
            capture(game, leg / 'key90', pin, rig, (pilot,), {code: checked}, rotated=True)
        if cache_receipt(game, code) != cache:
            raise ValueError(f'{variant}: the private preview cache changed during capture')
    if installed_receipts() != install:
        raise ValueError('the installed controls changed during the capture')
    shots.mkdir(parents=True, exist_ok=True)
    for group in groups:
        code = PILOTS[GROUPS[group][0]][3]
        kind = {'G': 'look_variants', 'C': 'look_variants', 'A': 'armour_variants',
                'GF': 'finalists', 'AF': 'finalists', 'CF': 'satin_plates'}[group]
        dest = shots / f'{code}_{kind}.png'
        make_sheet(attempt, dest, pin, rig, group, install[code], exports)
        print(f'PASS: {dest}')
        if group == 'GF':
            alt = shots / f'{code}_{kind}_key90.png'
            make_sheet(attempt, alt, pin, rig, group, install[code], exports, rotated=True)
            print(f'PASS: {alt}')
    print(f'Moments and receipts: {attempt}')


def ancestor(a, b):
    return subprocess.run(['git', '-C', ROOT, 'merge-base', '--is-ancestor', a, b]).returncode == 0


def has_2894(branch_commit, pin):
    # 2894 branch commits are not on main after PR 2901's squash merge; main carries their work from JOIN_FIX_MAIN on.
    return ancestor(branch_commit, pin) or ancestor(JOIN_FIX_MAIN, pin)


def checked_leg(out, variant, *, fixed):
    code = pilot_for(variant)[3]
    proof = read(out / 'baked.json')
    checked = read(out / variant / 'checked.json')
    pin = checked['recipe_commit']
    preview = out / variant / 'preview'
    folder = preview / code
    if (out.is_relative_to(ROOT) or not re.fullmatch('[a-f0-9]{40}', pin)
            or (proof['recipe_commit'], proof['stage']) != (pin, TITLE)
            or (checked['variant'], checked['code'], checked['stage']) != (variant, code, TITLE)
            or exported_files(folder) != checked['files']
            or geometry_hash(folder / f'{code}.glb') != checked['geometry_sha256']):
        raise ValueError(f'{variant}: wrong checked preview receipt')
    ok = has_2894(JOIN_FIX, pin) if fixed else (
        pin != JOIN_FIX and ancestor(pin, JOIN_FIX))
    if not ok:
        raise ValueError(f'{variant}: need a checked preview {"with" if fixed else "from before"} the #2894 geometry fixes')
    return preview, checked


def load_preview(game, leg, preview, checked):
    leg.mkdir(parents=True)
    step(leg / 'cache.txt', 1800, GODOT, '--headless', '--path', game, '--script',
         'res://render/build_assets.gd', '--', '--ships-only', '--ships', preview, cpu=True)
    cache = cache_receipt(game, checked['code'])
    if cache['files'] != checked['files']:
        raise ValueError(f'{leg.name}: cache did not use the checked preview bytes')
    return cache


def preview_frames(game, leg, rig, checked, targets=None, *, rotated=False):
    code = checked['code']
    rows = leg / ('joins.json' if targets is not None else 'anchors.json')
    cfg = dict(cameras=[26, 60, 170], rows=[dict(code=code)])
    if targets is not None:
        cfg.update(cameras=[26], join_targets=[{k: t[k] for k in ('id', 'at', 'eye')} for t in targets])
    write(rows, cfg)
    env = pc_env()
    env['PICTURE_SOURCE_REPO'] = str(game)
    env.pop('PICTURE_STAMP_TOOL')
    out = leg / 'bench'
    flags = ['--join-closeups'] if targets is not None else []
    if rotated:
        flags.append('--key-quarter-turn')
    log = step(leg / f'{rows.stem}.txt', 1800, GODOT, '--path', game, '--rendering-method', 'forward_plus',
               '--fixed-fps', '60', '--disable-vsync', '--windowed', '--resolution', '1920x1080',
               'res://bench/look_bench.tscn', '--', '--out', out, '--commit', R545, '--part', 'anchors',
               '--moments', rows, '--battle-grade', *flags, env=env)
    if 'LOOK_BENCH_DONE' not in log or any(s in log for s in ('SCRIPT ERROR', 'placeholder hull', 'LOOK_BENCH_FAILED')):
        raise ValueError(f'{leg}: preview bench did not finish cleanly')
    report = bench_report(leg, rig, rotated)
    if report['moments_sha256'] != file_hash(rows) or not report.get('preview_region'):
        raise ValueError(f'{leg}: wrong preview bench inputs or missing battle world')
    expected = ([t['id'] for t in targets] if targets is not None else [code])
    if [r['id'] for r in report['stills']] != expected:
        raise ValueError(f'{leg}: wrong preview still roster')
    frames = {}
    for row in report['stills']:
        id_ = row['id']
        join = targets is not None
        name = f'{code}_{id_}.png' if join else f'{code}_anchors.png'
        if (row['file'] != name or row['code'] != code or row['part'] != ('join' if join else 'anchors')
                or (join and (row['cam'] != 26 or row['crop'] != [410, 340]))):
            raise ValueError(f'{leg}: wrong preview still {row}')
        path = (out if join else out / 'anchors') / name
        record = verify(path)
        if record['source_commit'] != R545 or record['source_dirty'] or record['stage'] != 'pre-merge capture':
            raise ValueError(f'{path}: wrong source for preview picture')
        frames[id_] = (path, row)
    return frames


def proof_picture(code, title, paths, receipts, dest, rig, pin, detail, *, battle=False, stages=None, full_crop=None):
    if stages is None:
        stages = {1: ('AFTER',), 2: ('BEFORE', 'AFTER'), 3: ('BEFORE', 'RUN 3', 'AFTER')}[len(paths)]
    review = Review('pre-merge capture')
    images = []
    comparing = len(paths) > 1
    native_height = 1080 if battle or full_crop else 340 if comparing else 600
    for path in paths:
        image = review.open(path).convert('RGB')
        if verify(path)['stamp_box'][1] != native_height or (native_height == 1080 and image.width != 1920):
            raise ValueError(f'{path}: capture lost its native pixels or footer')
        if battle:
            # Match the existing battle sheet's crop and pixel magnification.
            crop = image.crop(BATTLE)
            images.append(crop.resize((3 * crop.width, 3 * crop.height), Image.Resampling.NEAREST))
        elif full_crop:
            images.append(image.crop(full_crop))
        else:
            images.append(image.crop((0, 0, image.width, native_height)))
    width, height = images[0].size
    if any(im.size != (width, height) for im in images):
        raise ValueError(f'{dest}: before and after differ in scale')
    # Leave the provenance strip its own space. Keep the join crops at 1:1.
    # The wide native crop and three-way sheets have a doubled provenance font.
    gap, top, footer = (12, 62, 150 if len(images) == 3 else 105 if full_crop else 50) if comparing else (12, 22, 98)
    board = Image.new('RGB', (width * len(images) + gap * (len(images) + 1), height + top + footer), '#141b25')
    draw = ImageDraw.Draw(board)
    light = f'PR 2836 battle lighting {R545[:8]}  |  {TITLE}'
    if comparing:
        label(draw, (gap, 6), f'{code}  |  {title}', 19, '#e8ecf3')
        label(draw, (gap, 30), light, 14, '#e8ecf3')
    for i, (image, stage, receipt) in enumerate(zip(images, stages, receipts)):
        x = gap + i * (width + gap)
        caption = f'{stage}  |  {receipt["variant"]}  |  export {receipt["recipe_commit"][:8]}'
        label(draw, (x, 45 if comparing else 3), caption if comparing else f'{code}  |  {title}  |  {caption}  |  {light}',
              14, '#f5d18c')
        board.paste(image, (x, top))
    record = review.save(board, dest)
    if board.height > 720 or record['stamp_box'][1] < top + height:
        raise ValueError(f'{dest}: provenance covered preview pixels or sheet exceeds 720 px')
    record['preview_proof'] = dict(rig, capture_commit=pin, exports=receipts, **detail)
    write(sidecar(dest), record)
    verify(dest)


def preview_proof(after, before, glass_before, shots, *, joins, anchors, middle=None, pair_run4=False, pair_main=False):
    pin = preflight()
    # Issue 3018: pair the revised Chorus with run 10 as installed (a fresh
    # C1+A3b bake from a main checkout), using the run 4 pair's views.
    pair_base = pair_run4 or pair_main
    pairs = {'B21_11': JOIN_PAIRS['B21_11']} if middle or pair_base else JOIN_PAIRS
    fixed = {code: checked_leg(after, pair[1], fixed=True) for code, pair in pairs.items()}
    if joins:
        if before is None:
            raise ValueError('pass --before with the run folder holding the pre-fix controls')
        controls = {code: checked_leg((glass_before or before) if code == 'I15_11' else before,
                                      pair[1] if pair_base else pair[0], fixed=pair_base)
                    for code, pair in pairs.items()}
    if pair_main:
        base = controls['B21_11'][1]
        revised = fixed['B21_11'][1]
        # A pilot-only commit after the bake (join_targets.py) keeps the bake.
        made = revised['recipe_commit']
        pilot_only = made == pin or (ancestor(made, pin) and not git(
            'diff', '--name-only', made, pin, '--', '.', ':(exclude)contrib/opus/pc/look_variants'))
        if (base['recipe_commit'] in (pin, made) or not pilot_only
                or not ancestor(JOIN_FIX_MAIN, base['recipe_commit']) or not ancestor(base['recipe_commit'], pin)
                or revised['geometry_sha256'] == base['geometry_sha256']):
            raise ValueError('Chorus pair needs a checked C1+A3b bake from main (run 10 installed) and the current revised export')
    if pair_run4:
        run4 = controls['B21_11'][1]
        revised = fixed['B21_11'][1]
        if (run4['recipe_commit'] != CHORUS_RUN4 or revised['recipe_commit'] != pin or pin == CHORUS_RUN4
                or revised['geometry_sha256'] == run4['geometry_sha256']
                or not has_2894(CHORUS_RUN4, pin)):
            raise ValueError('Chorus pair needs the checked run 4 and the current revised Chorus export')
    if middle:
        run3 = checked_leg(middle, pairs['B21_11'][1], fixed=True)
        receipt = fixed['B21_11'][1]
        if (controls['B21_11'][1]['recipe_commit'] != CHORUS_BEFORE or run3[1]['recipe_commit'] != CHORUS_RUN3
                or receipt['recipe_commit'] != pin or pin == CHORUS_RUN3
                or receipt['geometry_sha256'] == run3[1]['geometry_sha256']
                or not has_2894(CHORUS_RUN3, pin)):
            raise ValueError('Chorus proof needs the original C0, run 3, and the current revised Chorus export')
    attempt = Path(mkdtemp(prefix='look-2894-')).resolve()
    print(f'Capture logs: {attempt}', flush=True)
    game, rig = private_project(attempt, {}, R545, preview=True)
    outside_total = 0
    for code, (preview, after_receipt) in fixed.items():
        after_leg = attempt / code / 'after'
        targets = None
        if joins:
            report_path = attempt / f'{code}_contact.json'
            glb = preview / code / f'{code}.glb'
            before_glb = [controls[code][0] / code / glb.name] if pair_base else []
            step(attempt / f'{code}_contact.txt', 1800, BLENDER, '-b', '--python-exit-code', '1', '-P',
                 PREVIEW_BENCH.with_name('join_targets.py'), '--', glb, report_path, *before_glb, cpu=True)
            report = read(report_path)
            if report['failed'] or report['sha256'] != after_receipt['files'][glb.name]:
                raise ValueError(f'{code}: contact report is not a pass on the checked preview')
            targets = report['targets']
            print(f'PASS {code} contact check, {len(report["joins"])} joins, {len(targets)} close-up targets', flush=True)
        legs = [('before', controls[code])] if joins else []
        if middle:
            legs.append(('run3', run3))
        legs.append(('after', (preview, after_receipt)))
        frames, receipts, far = [], [], []
        for stage, (asset, receipt) in legs:
            leg = attempt / code / stage
            cache = load_preview(game, leg, asset, receipt)
            receipts.append(receipt)
            if joins:
                frames.append(preview_frames(game, leg, rig, receipt, targets))
            if middle or pair_base:
                battle_leg = leg / 'battle'
                capture(game, battle_leg, pin, rig, [PILOTS['C']], {code: receipt}, cameras=(170,))
                far.append(bench_pictures(battle_leg, code, rig, cameras=(170,))[170])
            if cache_receipt(game, code) != cache:
                raise ValueError(f'{code}: {stage} cache changed during capture')
        if joins:
            for target in targets:
                id_ = target['id']
                paths, stills = zip(*(stage[id_] for stage in frames))
                dest = shots / f'{code}_join_{id_}.png'
                proof_picture(code, f'Cam 26, 1:1  |  {target["label"]}', paths, receipts,
                              dest, rig, pin, dict(target=target, stills=stills))
            print(f'PASS {code}: {len(targets)} labelled {len(legs)}-way join crops in {shots}', flush=True)
        if middle or pair_base:
            proof_picture(code, 'Cam 170, 3x nearest  |  Whole hull', far, receipts,
                          shots / f'{code}_cam170.png', rig, pin, dict(camera=170, crop=BATTLE, zoom=3), battle=True)
        if pair_base:
            # Same new mesh and view, only rotate the hull key. A dark line
            # that tracks the key is not a painted stripe.
            key_leg = after_leg / 'key90'
            key_leg.mkdir()
            shells = [target for target in targets if target['id'].startswith('shell_')]
            turned = preview_frames(game, key_leg, rig, after_receipt, shells, rotated=True)
            for target in shells:
                id_ = target['id']
                paths, stills = zip(frames[-1][id_], turned[id_])
                proof_picture(code, f'Cam 26, 1:1  |  {target["label"]}', paths, [after_receipt] * 2,
                              shots / f'{code}_{id_}_key90.png', rig, pin,
                              dict(target=target, stills=stills, key_yaw=[0, 90]), stages=('KEY 0', 'KEY 90'))
        if anchors:
            path, row = preview_frames(game, after_leg, rig, after_receipt)[code]
            if row['marks'] <= 0 or row['off_hull'] != len(row['outside']):
                raise ValueError(f'{code}: invalid anchor count')
            dest = shots / f'{code}_preview_anchors.png'
            proof_picture(code, 'Fitted preview anchors', [path], [after_receipt], dest, rig, pin, dict(anchors=row))
            print(f'{code}: {row["off_hull"]} of {row["marks"]} markers off the hull', flush=True)
            for marker in row['outside']:
                print(f'  {marker["kind"]}: {marker["distance"]:.3f} u at {marker["world"]}', flush=True)
            outside_total += row['off_hull']
        if cache_receipt(game, code) != cache:
            raise ValueError(f'{code}: fixed preview cache changed during capture')
    if outside_total:
        raise ValueError(f'{outside_total} preview markers off the hull. See the labelled overlays.')


# "clear" is the clearance measured from the new geometry, so a reshaped lattice moves it slightly.
# Every fitted field must match exactly; the derived clearance may drift by at most CLEAR_DRIFT.
CLEAR_DRIFT = 0.01


def same_fitted_points(before, after):
    def split(point):
        if not isinstance(point, dict):
            return point, None
        return {k: v for k, v in point.items() if k != 'clear'}, point.get('clear')
    if isinstance(before, dict) and isinstance(after, dict):
        if before.keys() != after.keys():
            return False
        pairs = [(before[k], after[k]) for k in before]
    elif isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        pairs = list(zip(before, after))
    else:
        return before == after
    for a, b in pairs:
        (fa, ca), (fb, cb) = split(a), split(b)
        if fa != fb or (ca is None) != (cb is None):
            return False
        if ca is not None and abs(float(ca) - float(cb)) > CLEAR_DRIFT:
            return False
    return True


def prism_proof(after, before, shots, *, game_pin=None):
    pin = preflight()
    rendered_pin = moments_game_pin(game_pin)
    pilot = PILOTS['G']
    code = pilot[3]
    legs = [checked_leg(run_folder, 'G3s', fixed=True) for run_folder in (before, after)]
    control, revised = (receipt for _, receipt in legs)
    if (control['recipe_commit'] != PRISM_BEFORE or revised['recipe_commit'] != pin or pin == PRISM_BEFORE
            or not has_2894(PRISM_BEFORE, pin)
            or control['geometry_sha256'] == revised['geometry_sha256']
            or control['weapons'] != revised['weapons']
            or not same_fitted_points(control['hard_points'], revised['hard_points'])):
        raise ValueError('need G3s at the pinned #2894 tip and current descendant, with new geometry and unchanged fitted points')
    attempt = Path(mkdtemp(prefix='look-2914-')).resolve()
    print(f'Capture logs: {attempt}', flush=True)
    glb = legs[1][0] / code / f'{code}.glb'
    receipt_path = attempt / 'contact.json'
    step(attempt / 'contact.txt', 600, BLENDER, '-b', '--python-exit-code', '1', '-P',
         RECIPE / 'contact_check.py', '--', glb, '--json', receipt_path, cpu=True)
    reports = read(receipt_path)['ships']
    if len(reports) != 1 or reports[0]['failed'] or file_hash(glb) != revised['files'][glb.name]:
        raise ValueError(f'{code}: contact check did not pass on the checked after export')
    contact = dict(sha256=file_hash(glb), pieces=reports[0]['parts'], joins=len(reports[0]['joins']), failed=0)
    game, rig = private_project(attempt, {}, R545)
    story = []
    for phase, (preview, receipt) in zip(('before', 'after'), legs):
        leg = attempt / phase
        cache = load_preview(game, leg, preview, receipt)
        capture(game, leg, pin, rig, [pilot], {code: receipt})
        frames = bench_pictures(leg, code, rig)
        if cache_receipt(game, code) != cache or any(
                verify(path).get('look_variant_proof') != frame_receipt(leg, pin, rig, False, receipt)
                for path in frames.values()):
            raise ValueError(f'{code}: {phase} captures do not match the checked G3s export')
        story.append(frames)
    shots.mkdir(parents=True, exist_ok=True)
    for cam, crop, zoom in ((26, CLOSE[code], 1), (170, BATTLE, 3)):
        dest = shots / f'{code}_lattice_c{cam}.png'
        proof_picture(code, f'Cam {cam}, {"1:1" if zoom == 1 else "3x nearest"}  |  G3s lattice',
                      [frames[cam] for frames in story], [control, revised], dest, rig, pin,
                      dict(camera=cam, crop=crop, zoom=zoom, contact=contact),
                      battle=cam == 170, full_crop=crop if cam == 26 else None)
        print(f'PASS: {dest}', flush=True)
    # Keep the lattice proof on its original rig. Capture its cohesion frames
    # separately, with both exports running on the same current damage stack.
    moments_dir = attempt / 'cohesion'
    game, rig = private_project(moments_dir, {}, rendered_pin, moments=True)
    for phase, (preview, receipt) in zip(('before', 'after'), legs):
        leg = moments_dir / phase
        cache = load_preview(game, leg, preview, receipt)
        capture(game, leg, pin, rig, [pilot], {code: receipt})
        if cache_receipt(game, code) != cache:
            raise ValueError(f'{code}: {phase} cache changed during moments capture')
    print(f'Moments and receipts: {moments_dir}', flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('step', choices=('bake', 'sheets', 'joins', 'anchors', 'proof', 'glasswright-proof', 'dry-run'))
    parser.add_argument('run', nargs='?', type=Path)
    parser.add_argument('--shots', help='output folder, default board/issue-2878/shots')
    parser.add_argument('--before', type=Path, help='checked pre-fix run (G3s at #2894 for glasswright-proof)')
    parser.add_argument('--glass-before', type=Path, help='separate checked pre-fix G0 run, if needed')
    parser.add_argument('--middle', type=Path, help='checked run 3 bake for a Chorus-only three-way join proof')
    parser.add_argument('--game-pin', help='commit for the cohesion moments, default checkout HEAD (fetched from origin)')
    parser.add_argument('--pair-run4', action='store_true', help='compare the new Chorus to checked run 4 at the same moments')
    parser.add_argument('--pair-main', action='store_true',
                        help='issue 3018: compare the new Chorus to a checked C1+A3b bake from main at the same moments')
    args = parser.parse_args()
    try:
        shots = Path(args.shots).resolve() if args.shots else None
        if args.middle and (args.step not in ('joins', 'proof') or args.glass_before):
            raise ValueError('--middle is for Chorus-only joins or proof, without --glass-before')
        if args.game_pin and args.step not in ('sheets', 'glasswright-proof', 'dry-run'):
            raise ValueError('--game-pin is for sheets, glasswright-proof or dry-run')
        if (args.pair_run4 or args.pair_main) and (args.step not in ('joins', 'proof') or not args.before
                                                   or args.middle or args.glass_before or args.pair_run4 == args.pair_main):
            raise ValueError('--pair-run4 or --pair-main needs --before and Chorus-only joins or proof')
        if args.step == 'bake':
            mode = str(args.run) if args.run else 'finalists'
            if mode not in BAKE_MODES:
                raise ValueError(f'bake mode must be one of {", ".join(BAKE_MODES)}')
            bake(BAKE_MODES[mode], shots)
        elif args.step == 'sheets':
            raw = args.run or Path(input('Paste the run folder from bake_variants.bat: ').strip().strip('"'))
            sheets(raw.resolve(strict=True), shots, game_pin=args.game_pin)
        elif args.step == 'dry-run':
            if args.run is None:
                raise ValueError('pass a dry-run output folder')
            dry_run(args.run, args.game_pin)
        elif args.step == 'glasswright-proof':
            if not args.run or not args.before or not shots or args.glass_before:
                raise ValueError('pass the revised G3s run, --before with the pinned G3s run, and --shots')
            os.environ.setdefault('PC_GPU_ISSUE', '2914')
            prism_proof(args.run.resolve(strict=True), args.before.resolve(strict=True), shots, game_pin=args.game_pin)
        else:
            if args.run is None:
                raise ValueError('pass the checked fixed run folder from bake_variants.bat')
            after = args.run.resolve(strict=True)
            before = args.before.resolve(strict=True) if args.before else None
            glass_before = args.glass_before.resolve(strict=True) if args.glass_before else None
            middle = args.middle.resolve(strict=True) if args.middle else None
            baked_shots = read(after / 'baked.json').get('shots')
            if 'PC_GPU_ISSUE' not in os.environ:
                os.environ['PC_GPU_ISSUE'] = '2894'
            preview_proof(after, before, glass_before, shots or (Path(baked_shots) if baked_shots else SHOTS),
                          joins=args.step != 'anchors', anchors=args.step != 'joins', middle=middle,
                          pair_run4=args.pair_run4, pair_main=args.pair_main)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as err:
        parser.exit(1, f'FAILED {args.step}: {err}\n')


if __name__ == '__main__':
    main()
