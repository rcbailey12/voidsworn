"""Issue 2878: private stage 5 builds and paired Godot look-bench evidence."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from tempfile import mkdtemp

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
from picture_provenance import Review, verify

LINEUP = 'a306e1e731b28c3c3de830f654125c85ca8ef39b'
TITLE = 'variant bake, not installed'
VT = Path.home() / 'Downloads' / 'voidsworn_test'
INSTALLED = VT / 'build' / 'godot'
SHOTS = VT / 'board_d' / 'issue-2878' / 'shots'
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
    'G3': 'Etched pearl',
    'G4': 'Smoked glass',
    'G5': 'Weathered elite',
    'C1': 'Wet chitin',
    'C2': 'Dry hide',
    'C3': 'Deep red flesh',
    'C4': 'Scarred shell',
    'C5': 'Dim pores',
}
CAMERAS = (26, 170)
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
    return '""' + '" "'.join(args) + '""'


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
           if not k.upper().startswith(('TMO_', 'R209_', 'GW_'))}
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


def bake_one(out, variant, pin):
    _, recipe, cell, code, _ = PILOTS[variant[0]]
    ship = RECIPE / 'ships' / f'{recipe}.json'
    data = read(ship)
    if (data['cell'], data['game_code'], data['sheet'], data['bake']) != (cell, code, recipe, 'stack'):
        raise ValueError(f'{recipe} no longer names {code} and its stage 5 paint stack')
    leg = out / variant
    leg.mkdir()
    paint = leg / 'paint' / recipe
    env = pc_env()
    env.update(SHIP=recipe, RECIPE_NOPAUSE='1', R209_LOOK_VARIANT=variant,
               R209_PAINT_ROOT=str(paint.parent), R209_CONTRAST_PREVIEW_ROOT=str(out))
    run(leg / 'stage5.txt', RECIPE / '5_paint_bake.bat', env=env)
    log = (paint / 'log_bake.txt').read_text(encoding='utf-8', errors='replace')
    if f'[2878] {code} {variant} preview stack' not in log:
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
    checked = run(leg / 'check_export.txt', sys.executable, '-B', RECIPE / 'check_export.py',
                  ship, preview, f'src={paint}', env=env)
    if f'PASS {code} game export:' not in checked:
        raise ValueError(f'{variant}: check_export did not pass')
    files = {name: file_hash(preview / name) for name in read(preview / 'manifest_entry.json')['files']}
    write(leg / 'checked.json', dict(commit=pin, variant=variant, code=code, files=files, stage=TITLE))


def bake():
    pin = preflight()
    out = Path(mkdtemp(prefix='look-2878-')).resolve()
    print(f'Run folder: {out}', flush=True)
    for variant in VARIANTS:
        bake_one(out, variant, pin)
    write(out / 'baked.json', dict(commit=pin, variants=list(VARIANTS), stage=TITLE))
    print(f'PASS: ten bakes and export checks. Run variant_sheets.bat with "{out}".', flush=True)


def cache_sources(game, code):
    row = read(game / 'gen' / 'manifest.json')['ships'][code]
    if row['res'] != f'res://gen/ships/{code}.scn' or not (game / row['res'][6:]).stat().st_size:
        raise ValueError(f'{code}: missing generated hull, refusing a placeholder')
    files = json.loads(row['src'])
    if not files or f'{code}.glb' not in files or not any(p.endswith('_parts_normal.png') for p in files):
        raise ValueError(f'{code}: no complete generated hull source stamp')
    return {name: stat[2] for name, stat in files.items()}


def private_project(out):
    game = out / 'godot'
    if game.exists():
        raise ValueError(f'private capture project already exists: {game}')
    # Use the actual Dec 3 game tree so a later change to the Board light rig
    # cannot contaminate an exterior-only comparison. Never patch an installed tree.
    with subprocess.Popen(['git', '-C', ROOT, 'archive', LINEUP, 'godot'], stdout=subprocess.PIPE) as archive:
        with tarfile.open(fileobj=archive.stdout, mode='r|') as stream:
            stream.extractall(out, filter='data')
        if archive.wait():
            raise ValueError(f'could not unpack lineup rig {LINEUP}')
    shutil.copytree(INSTALLED / 'gen', game / 'gen')
    for _, _, _, code, _ in PILOTS.values():
        if cache_sources(game, code) != cache_sources(INSTALLED, code):
            raise ValueError(f'{code}: installed control cache changed during copy')
    step(out / 'import.txt', 2400, GODOT, '--headless', '--path', game, '--import', cpu=True)
    if not (game / '.godot' / 'global_script_class_cache.cfg').is_file():
        raise ValueError('private Godot import did not produce its class cache')
    return game


def bench_rows(pilots):
    return dict(cameras=list(CAMERAS), cell=[1920, 1080], crop={str(c): [1920, 1080] for c in CAMERAS},
                rows=[dict(strict=True, id=f'intact_{code}', label=f'{code} intact', group='Intact cruisers',
                           tgt=[fac, 'Cruiser'], expect_code=code, windows=[['event', .2, 1]],
                           key=0, **{'do': 'hold'}) for fac, _, _, code, _ in pilots])


def capture(game, leg, pin, pilots):
    rows = leg / 'rows.json'
    write(rows, bench_rows(pilots))
    out = leg / 'bench'
    log = step(leg / 'bench.txt', 1800, GODOT, '--path', game, '--rendering-method', 'forward_plus',
               '--fixed-fps', '60', '--disable-vsync', '--windowed', '--resolution', '1920x1080',
               'res://bench/look_bench.tscn', '--', '--out', out, '--commit', pin,
               '--part', 'moments', '--moments', rows)
    if 'LOOK_BENCH_DONE' not in log or any(s in log for s in ('SCRIPT ERROR', 'placeholder hull', 'CODE MISMATCH')):
        raise ValueError(f'{leg.name}: look bench did not finish cleanly')


def bench_pictures(leg, pin, code):
    bench = leg / 'bench'
    report = read(bench / 'bench.json')
    if (report.get('commit') != pin or report.get('warnings') or 'RTX 5080' not in report.get('adapter', '')
            or not all(report.get(k) is True for k in ('fleet_lighting', 'ship_look_v2', 'wounds_v2'))):
        raise ValueError(f'{leg.name}: wrong capture source, diagnostics, adapter or lineup settings')
    stills = {}
    for row in report['stills']:
        if row.get('id') != f'intact_{code}':
            continue
        cam = row.get('cam')
        if row.get('code') != code or row.get('sim_only') or cam not in CAMERAS or cam in stills:
            raise ValueError(f'{leg.name}: bad bench row {row}')
        path = bench / 'moments' / f'intact_{code}__c{cam}.png'
        if row['file'] != f'moments/{path.name}' or verify(path)['source_commit'] != pin:
            raise ValueError(f'{leg.name}: wrong image or provenance for {code} at camera {cam}')
        stills[cam] = path
    if set(stills) != set(CAMERAS):
        raise ValueError(f'{leg.name}: missing camera for {code}')
    return stills


def label(draw, point, text, size, fill):
    draw.text(point, text, font=ImageFont.load_default(size=size), fill=fill)


def make_sheet(out, dest, pin, prefix):
    _, _, _, code, faction = PILOTS[prefix]
    variants = [v for v in VARIANTS if v.startswith(prefix)]
    battle_w, battle_h = (BATTLE[i + 2] - BATTLE[i] for i in range(2))
    crop = CLOSE[code]
    close_w, close_h = (crop[i + 2] - crop[i] for i in range(2))
    cell_w = 3 * battle_w + close_w + 36
    board = Image.new('RGB', (cell_w * 6 + 16, 720), '#141b25')
    draw = ImageDraw.Draw(board)
    label(draw, (14, 8), f'{code}  |  {faction}  |  {TITLE}  |  December 3 lineup light', 20, '#e8ecf3')
    review = Review('pre-merge capture')
    bottom = 0
    for idx, variant in enumerate(['Today', *variants]):
        x = 14 + idx * cell_w
        y = 59
        name = VARIANTS.get(variant, 'Installed control')
        label(draw, (x, 34), f'{variant}  |  {name}', 18, '#f5d18c')
        frames = bench_pictures(out / variant, pin, code)
        far = review.open(frames[170])
        close = review.open(frames[26])
        if far.width != 1920 or far.height < 1080 or close.width != 1920 or close.height < 1080:
            raise ValueError(f'{variant}: no native 1920 x 1080 frame')
        far = far.crop(BATTLE).convert('RGB')
        board.paste(far, (x, y + 20))
        label(draw, (x, y), 'Camera 170  |  1:1', 14, '#e8ecf3')
        y3 = y + battle_h + 30
        label(draw, (x, y3), 'Camera 170  |  3x nearest', 14, '#e8ecf3')
        board.paste(far.resize((3 * battle_w, 3 * battle_h), Image.Resampling.NEAREST), (x, y3 + 20))
        cx = x + 3 * battle_w + 12
        label(draw, (cx, y), 'Camera 26  |  full-size crop', 14, '#e8ecf3')
        board.paste(close.crop(crop).convert('RGB'), (cx, y + 20))
        bottom = max(bottom, y3 + 20 + 3 * battle_h, y + 20 + close_h)
    record = review.save(board, dest)
    if record['stamp_box'][1] < bottom:
        raise ValueError(f'{dest}: provenance covered source pixels')
    verify(dest)


def sheets(out):
    pin = preflight()
    proof = read(out / 'baked.json')
    if out.is_relative_to(ROOT) or proof != dict(commit=pin, variants=list(VARIANTS), stage=TITLE):
        raise ValueError('use the private run folder from bake_variants.bat at this commit')
    install = {row[3]: cache_sources(INSTALLED, row[3]) for row in PILOTS.values()}
    game = private_project(out)
    today = out / 'Today'
    today.mkdir()
    capture(game, today, pin, PILOTS.values())
    for variant in VARIANTS:
        pilot = PILOTS[variant[0]]
        code = pilot[3]
        leg = out / variant
        preview = leg / 'preview'
        checked = read(leg / 'checked.json')
        if checked['commit'] != pin or checked['variant'] != variant or checked['code'] != code:
            raise ValueError(f'{variant}: wrong checked-export receipt')
        step(leg / 'cache.txt', 1800, GODOT, '--headless', '--path', game, '--script',
             'res://render/build_assets.gd', '--', '--ships-only', '--ships', preview, cpu=True)
        if cache_sources(game, code) != checked['files'] or checked['files'] == install[code]:
            raise ValueError(f'{variant}: the bench cache did not use the checked preview bytes')
        capture(game, leg, pin, (pilot,))
    if any(cache_sources(INSTALLED, code) != sources for code, sources in install.items()):
        raise ValueError('the installed controls changed during the capture')
    SHOTS.mkdir(parents=True, exist_ok=True)
    for prefix, (_, _, _, code, _) in PILOTS.items():
        dest = SHOTS / f'{code}_look_variants.png'
        make_sheet(out, dest, pin, prefix)
        print(f'PASS: {dest}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('step', choices=('bake', 'sheets'))
    parser.add_argument('run', nargs='?', type=Path)
    args = parser.parse_args()
    try:
        if args.step == 'bake':
            bake()
        else:
            raw = args.run or Path(input('Paste the run folder from bake_variants.bat: ').strip().strip('"'))
            sheets(raw.resolve(strict=True))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as err:
        parser.exit(1, f'FAILED #2878: {err}\n')


if __name__ == '__main__':
    main()
