"""R523/R526 pilot review sheets (Control vs opt-in Option A finish detail) and cache check."""

import hashlib
import json
import math
from pathlib import Path
import sys

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
from picture_provenance import Review, verify  # noqa: E402

PILOTS = {
    'V16_37': 'voidsworn_S10', 'H10_23': 'hegemony_H10', 'D21_23': 'deathless_E12',
    'C14s_23': 'corsair_A19', 'I15_11': 'ithar_GP1', 'B20_11': 'chorus_C13',
}
SIDES = {'control': 'Control | today, same rebuild', 'contrast_a': 'A | Value layout'}
# PC only: installed baseline beside Control (same rebuild) and opt-in Option A finish detail.
PC_SIDES = {'today': 'Today | installed', 'control': 'Control | old finish, same rebuild',
            'contrast_a': 'A | Value layout'}
CLOUD = 'cloud direction check'
PC = 'pre-merge capture'


def read(path):
    return json.loads(path.read_text(encoding='utf-8'))


def verify_bake(report, expected):
    actual = read(report)['paint'].get('paint_variant', '')
    if actual != expected:
        raise ValueError(f'{report}: expected {expected!r}, got {actual!r}')
    print(f'Paint variant verified: {actual}')


def verify_cache(game, previews=None):
    rows = read(game / 'gen' / 'manifest.json')['ships']
    for code in PILOTS:
        row = rows[code]
        if row['res'] != f'res://gen/ships/{code}.scn' or not (game / row['res'][6:]).stat().st_size:
            raise ValueError(f'{code}: missing generated ship scene')
        if previews is None:
            continue
        stamp = json.loads(row['src'])
        name = f'{code}.glb'
        entry = read(previews / code / 'manifest_entry.json')
        expected = 'contrast_a' if previews.name == 'contrast_a' else ''
        if entry.get('paint_variant', '') != expected:
            raise ValueError(f'{code}: export did not preserve the expected {previews.name} variant')
        if name not in stamp or set(stamp) != set(entry['files']):
            raise ValueError(f'{code}: scene did not use the complete preview export')
        if not any(f.endswith('_parts_normal.png') for f in stamp):
            raise ValueError(f'{code}: scene is not using the preview parts atlas')
        for source, stat in stamp.items():
            if Path(source).name != source:
                raise ValueError(f'{code}: unexpected source name {source}')
            with (previews / code / source).open('rb') as handle:
                digest = hashlib.file_digest(handle, 'sha256').hexdigest()
            if not stat or stat[2] != digest:
                raise ValueError(f'{code}: cache has stale bytes for {source}')
    print('Cache verified for ' + ', '.join(PILOTS))


def read_bench(folder, pin):
    report = read(folder / 'bench.json')
    if report.get('commit') != pin or report.get('ship_look_v2') is not True or report.get('fleet_lighting') is not True:
        raise ValueError(f'{folder.name}: wrong checkout or ship lighting')
    if 'RTX 5080' not in report.get('adapter', ''):
        raise ValueError(f'{folder.name}: not captured on RTX 5080')
    stills = {}
    lengths = {}
    for row in report['stills']:
        cam = row.get('cam')
        if row.get('sky') == 'frontier' and row.get('code') in PILOTS and cam in (170, 26):
            key = (row['code'], cam)
            if key in stills:
                raise ValueError(f'{folder.name}: duplicate {key}')
            stills[key] = folder / row['file']
            lengths[row['code']] = float(row['length'])
    return stills, lengths


def center_crop(im, w, h):
    w, h = min(im.width, w), min(im.height, h)
    left, top = (im.width - w) // 2, (im.height - h) // 2
    return im.crop((left, top, left + w, top + h))


def close_size(length, fov=45.0):
    # 25 percent room for depth and fittings, using the bench's 1080 px vertical framing.
    size = round(1.25 * length * 1080 / (2 * 26 * math.tan(math.radians(fov / 2))))
    return size, round(size * .56)


def sheet(out, code, images, stage, pin=None, close=None):
    cols = tuple(images)
    rows = tuple(images[cols[0]])
    cell_w, cell_h = (520, 166) if stage == CLOUD else (520, 252)
    grid_top = 59
    grid_bottom = grid_top + len(rows) * cell_h
    # Reserve a clean footer below the pictures so the provenance strip never covers a frame (<= 720 px tall).
    board = Image.new('RGB', (len(cols) * cell_w, grid_bottom + 150), '#191e27')
    draw = ImageDraw.Draw(board)
    draw.text((14, 10), f'{code} | R523 value layout (Option A) | {stage}', fill='#eeeee9')
    review = Review(stage)
    for col, side in enumerate(cols):
        x = col * cell_w + 8
        label = SIDES[side] if stage == CLOUD else PC_SIDES[side]
        draw.text((x, 34), label, fill='#f5d18c')
        for row, view in enumerate(rows):
            y = grid_top + row * cell_h
            path = images[side][view]
            rec = verify(path)
            if rec['stage'] not in ((CLOUD,) if stage == CLOUD else (PC, 'installed in game')):
                raise ValueError(f'{path}: wrong capture stage {rec["stage"]}')
            if pin and rec['source_commit'] != pin:
                raise ValueError(f'{path}: wrong capture revision')
            rev = rec['source_commit'][:12]
            if rec.get('source_dirty'):
                rev += '+' + rec['source_diff_sha256'][:8]
            draw.text((x, y), f'{view} | {rev}', fill='#e1e4e9')
            im = review.open(path)
            if stage == CLOUD:
                im = im.convert('RGBA')
                backdrop = Image.new('RGBA', im.size, '#141a23')
                im = Image.alpha_composite(backdrop, im)
            im = im.convert('RGB')
            if view.startswith('170'):
                im = center_crop(im, cell_w - 16, cell_h - 28)
            else:
                if view.startswith('26') and close:
                    im = center_crop(im, *close)
                im.thumbnail((cell_w - 16, cell_h - 28), Image.Resampling.LANCZOS)
            board.paste(im, (col * cell_w + (cell_w - im.width) // 2, y + 18))
    record = review.save(board, out)
    if record['stamp_box'][1] < grid_bottom:
        raise ValueError(f'{out}: provenance strip y={record["stamp_box"][1]} overlapped grid_bottom={grid_bottom}')


def pc_sheets(out):
    pin = (out / 'commit.txt').read_text().strip()
    frames = {side: read_bench(out / (side + '_bench'), pin) for side in PC_SIDES}
    for code in PILOTS:
        images = {s: {'170 | true pixels': frames[s][0][code, 170], '26 | fitted for sheet': frames[s][0][code, 26]}
                  for s in ('today', 'control', 'contrast_a')}
        close = close_size(max(frames[s][1][code] for s in images))
        sheet(out / 'sheets' / f'{code}_contrast_a.png', code, images, PC, pin, close)


def cloud_sheets(frames, out, pilots=PILOTS):
    for code in pilots:
        images = {side: {label: frames / code / side / f'{view}.png'
                         for view, label in [('170', '170 | true pixels'), ('26', '26 | fitted for sheet'),
                                             ('hero', 'Close hero | fitted for sheet')]}
                  for side in SIDES}
        sheet(out / f'{code}_cloud_direction.png', code, images, CLOUD)


if __name__ == '__main__':
    mode, *paths = sys.argv[1:]
    if mode == 'verify-bake':
        verify_bake(Path(paths[0]), paths[1])
    else:
        {'verify-cache': verify_cache, 'pc': pc_sheets, 'cloud': cloud_sheets}[mode](*map(Path, paths))
