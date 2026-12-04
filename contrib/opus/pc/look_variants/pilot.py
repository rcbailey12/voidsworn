"""Issue 2878: private stage 5 builds and paired Godot look-bench evidence."""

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

LINEUP = 'a306e1e731b28c3c3de830f654125c85ca8ef39b'
R545 = '9563f51030e6aacb3842b73e0f47bdeb07417503'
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
    'C1+A3b': 'Wet chitin, spine grown into shell',
}
GROUPS = {
    'G': ('G', 'G0', ('G1', 'G2', 'G3', 'G4', 'G5')),
    'C': ('C', 'C0', ('C1', 'C2', 'C3', 'C4', 'C5')),
    'A': ('C', 'C0', ('A1', 'A2', 'A3')),
    'GF': ('G', 'G0', ('G2', 'G2s', 'G3', 'G3s')),
    'AF': ('C', 'C0', ('A3', 'C1+A3b')),
}
BAKE_MODES = {'finalists': ['GF', 'AF'], 'full': ['G', 'C', 'A'], 'armour': ['A']}
ARMOUR_GROUPS = {'A', 'AF'}
ARMOUR_VARIANTS = {variant for key in ARMOUR_GROUPS for variant in GROUPS[key][2]}
REGIONS = ('bow', 'mid', 'stern', 'belly')
CAMERAS = (26, 170)
DAMAGE_ROWS = Path('bench/look_moments_wounds_v2.json')
DAMAGE_MOMENTS = {'hit': 'w2a', 'death': 'w2d'}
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
    step_env['TMO_STEP'] = f'2878 {log.parent.name} {log.stem}'
    step_env['PC_GPU_MODE'] = 'none' if cpu else ''
    return run(log, TMO, str(seconds), program, *args, env=step_env)


def pc_env():
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith(('TMO_', 'R209_', 'GW_', 'PICTURE_'))}
    env.update(PC_GPU_ISSUE='2878', PC_GPU_MODE='', VS_FLEET_LIGHTING='1', VS_SHIP_LOOK_V2='1',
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
    if variant != 'C0':
        env['R209_LOOK_VARIANT'] = variant
    run(leg / 'stage5.txt', RECIPE / '5_paint_bake.bat', env=env)
    log = (paint / 'log_bake.txt').read_text(encoding='utf-8', errors='replace')
    coverage = None
    if variant in ARMOUR_VARIANTS:
        coverage = armour_coverage(log, code, variant)
        if variant == 'C1+A3b' and not all((f'[2878] {code} {variant} preview stack' in log,
                                            re.search(r'\[2878\] B21_11 C1\+A3b: [78] crest-welded blades', log))):
            raise ValueError(f'{variant}: stage 5 did not select both wet chitin and the fused spine')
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
            if (test['hard_points'], test['weapons']) != (base['hard_points'], base['weapons']):
                raise ValueError(f'{variant}: fitted hard points or weapon arcs differ from {control}')
            if same_geometry == (group in ARMOUR_GROUPS) or test['files'] == base['files']:
                raise ValueError(f'{variant}: wrong geometry or unchanged export versus {control}')
        if group == 'AF' and exports['A3']['geometry_sha256'] == exports['C1+A3b']['geometry_sha256']:
            raise ValueError('C1+A3b retained the old A3 spine geometry')


def bake(groups):
    pin = preflight()
    out = Path(mkdtemp(prefix='look-2878-')).resolve()
    print(f'Run folder: {out}', flush=True)
    exports = {variant: bake_one(out, variant, pin) for variant in legs_for(groups)}
    compare_exports(exports, groups)
    write(out / 'baked.json', dict(recipe_commit=pin, groups=groups, stage=TITLE))
    print(f'PASS: {len(exports)} bakes and export checks. Run variant_sheets.bat with "{out}".', flush=True)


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


def capture_bench(game, rendered_pin):
    """Add a key-only probe to the private R545 bench, never to the game tree."""
    bench = game / 'bench' / 'look_bench.gd'
    if rendered_pin == R545:
        source = bench.read_text(encoding='utf-8')
        if source.count(KEY_SEAT) != 1:
            raise ValueError('R545 look bench key seat changed')
        bench.write_text(source.replace(KEY_SEAT, KEY_SEAT + KEY_PROBE), encoding='utf-8', newline='\n')
    return dict(rendered_game_commit=rendered_pin, bench_sha256=file_hash(bench),
                battle_grade=rendered_pin == R545)


def private_project(out, install, rendered_pin):
    game = out / 'godot'
    if game.exists():
        raise ValueError(f'private capture project already exists: {game}')
    # Use the pinned game tree, independent of the branch's merge history and installed scripts.
    with subprocess.Popen(['git', '-C', ROOT, 'archive', rendered_pin, 'godot'], stdout=subprocess.PIPE) as archive:
        with tarfile.open(fileobj=archive.stdout, mode='r|') as stream:
            stream.extractall(out, filter='data')
        if archive.wait():
            raise ValueError(f'could not unpack lighting rig {rendered_pin}')
    rig = capture_bench(game, rendered_pin)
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
    for _, _, _, code, _ in PILOTS.values():
        if cache_receipt(game, code) != {k: install[code][k] for k in ('manifest_row', 'scene_sha256', 'files')}:
            raise ValueError(f'{code}: installed control cache changed during copy')
    step(out / 'import.txt', 2400, GODOT, '--headless', '--path', game, '--import', cpu=True)
    if not (game / '.godot' / 'global_script_class_cache.cfg').is_file():
        raise ValueError('private Godot import did not produce its class cache')
    return game, rig


def bench_rows(game, pilots, *, rotated=False):
    cameras = (26,) if rotated else CAMERAS
    rows = [dict(strict=True, id=f'intact_{code}', label=f'{code} intact', group='Intact cruisers',
                 tgt=[fac, 'Cruiser'], expect_code=code, windows=[['event', .2, 1]],
                 key=0, **{'do': 'hold'}) for fac, _, _, code, _ in pilots]
    if not rotated:
        # Same rows that LB_MOMENTS uses for the fleet's R416 damage proof. In a
        # real capture read the rows from the private game's pin, not this checkout.
        source = {row['id']: row for row in read(game / DAMAGE_ROWS)['rows']}
        for intact in tuple(rows):
            code = intact['expect_code']
            for moment, prefix in DAMAGE_MOMENTS.items():
                row = source[f'{prefix}_{code}']
                if (row['expect_code'], row['tgt']) != (code, intact['tgt']):
                    raise ValueError(f'{code}: wrong target in the shared {moment} row')
                # Use the final existing sample, the settled wreck for w2d, not a strip.
                anchor, offset, _ = row['windows'][-1]
                rows.append(dict(row, id=f'{moment}_{code}', strict=True, key=0, windows=[[anchor, offset, 1]]))
    return dict(cameras=list(cameras), cell=[1920, 1080], crop={str(c): [1920, 1080] for c in cameras}, rows=rows)


def moment_path(row_id, camera):
    return f'moments/{row_id}__c{camera}.png'


def prepare_capture(game, leg, pilots, *, rotated=False):
    config = bench_rows(game, pilots, rotated=rotated)
    rows = leg / 'rows.json'
    leg.mkdir(parents=True, exist_ok=True)
    write(rows, config)
    return rows, config


def dry_run(leg):
    _, config = prepare_capture(ROOT / 'godot', leg, PILOTS.values())
    frames = [f'bench/{moment_path(row["id"], cam)}' for row in config['rows'] for cam in config['cameras']]
    write(leg / 'frames.json', frames)
    print(f'Dry run, no renders: {leg.resolve()}')
    print('\n'.join(frames))


def capture(game, leg, pin, rig, pilots, assets, *, rotated=False):
    pilots = tuple(pilots)
    rows, _ = prepare_capture(game, leg, pilots, rotated=rotated)
    out = leg / 'bench'
    flags = ['--battle-grade'] if rig['battle_grade'] else []
    if rotated:
        flags.append('--key-quarter-turn')
    env = pc_env()
    # The pinned archive predates preview-aware stamps. Update only the stamp helper in the private project.
    shutil.copyfile(ROOT / 'godot/tools/picture_provenance.gd', game / 'tools/picture_provenance.gd')
    preview = any(asset.get('stage') == TITLE for asset in assets.values())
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
    moments = ('intact',) if rotated else ('intact', *DAMAGE_MOMENTS)
    for pilot in pilots:
        code = pilot[3]
        for path in checked_pictures(leg, code, rig, rotated, moments).values():
            record = verify(path)
            if preview and record['stage'] != 'pre-merge capture':
                raise ValueError(f'{path.name}: preview must be stamped pre-merge capture')
            record['look_variant_proof'] = frame_receipt(leg, pin, rig, rotated, assets[code])
            write(sidecar(path), record)


def frame_receipt(leg, pin, rig, rotated, asset):
    return dict(rig, recipe_commit=pin, leg=leg.parent.name if rotated else leg.name,
                key_yaw=90 if rotated else 0, asset=asset)


def checked_pictures(leg, code, rig, rotated, moments):
    bench = leg / 'bench'
    report = read(bench / 'bench.json')
    rendered_pin = rig['rendered_game_commit']
    if (report.get('commit') != rendered_pin or report.get('warnings') or 'RTX 5080' not in report.get('adapter', '')
            or report.get('bench_sha256') != rig['bench_sha256'] or report.get('battle_grade', False) != rig['battle_grade']
            or not all(report.get(k) is True for k in ('fleet_lighting', 'ship_look_v2', 'wounds_v2'))):
        raise ValueError(f'{leg}: wrong capture source, diagnostics, adapter or lighting settings')
    if rendered_pin == R545:
        x, y, z = KEY_R545
        expected = (z, y, -x) if rotated else (x, y, z)
        actual = report.get('key_direction', [])
        if (report.get('key_yaw') != (90 if rotated else 0) or len(actual) != 3
                or not all(math.isclose(a, e / math.hypot(*expected), abs_tol=1e-5) for a, e in zip(actual, expected))):
            raise ValueError(f'{leg}: bench did not draw the expected direction of the key')
    cameras = (26,) if rotated else CAMERAS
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


def bench_pictures(leg, code, rig, rotated=False):
    return {cam: path for (_, cam), path in checked_pictures(leg, code, rig, rotated, ('intact',)).items()}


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


def sheets(out):
    pin = preflight()
    proof = read(out / 'baked.json')
    groups = proof['groups']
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
    game, rig = private_project(attempt, install, R545 if finalists else LINEUP)
    today = attempt / 'Today'
    today.mkdir()
    capture(game, today, pin, rig, PILOTS.values(), install)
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
    SHOTS.mkdir(parents=True, exist_ok=True)
    for group in groups:
        code = PILOTS[GROUPS[group][0]][3]
        kind = {'G': 'look_variants', 'C': 'look_variants', 'A': 'armour_variants',
                'GF': 'finalists', 'AF': 'finalists'}[group]
        dest = SHOTS / f'{code}_{kind}.png'
        make_sheet(attempt, dest, pin, rig, group, install[code], exports)
        print(f'PASS: {dest}')
        if group == 'GF':
            alt = SHOTS / f'{code}_{kind}_key90.png'
            make_sheet(attempt, alt, pin, rig, group, install[code], exports, rotated=True)
            print(f'PASS: {alt}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('step', choices=('bake', 'sheets', 'dry-run'))
    parser.add_argument('run', nargs='?', type=Path,
                        help='bake mode, private bake folder for sheets, or dry-run output folder')
    args = parser.parse_args()
    try:
        if args.step == 'bake':
            mode = str(args.run) if args.run else 'finalists'
            if mode not in BAKE_MODES:
                raise ValueError('bake mode must be finalists, full, or armour')
            bake(BAKE_MODES[mode])
        elif args.step == 'sheets':
            raw = args.run or Path(input('Paste the run folder from bake_variants.bat: ').strip().strip('"'))
            sheets(raw.resolve(strict=True))
        else:
            dry_run(args.run or Path(mkdtemp(prefix='look-2956-')))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as err:
        parser.exit(1, f'FAILED #2878: {err}\n')


if __name__ == '__main__':
    main()
