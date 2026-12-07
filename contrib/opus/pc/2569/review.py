"""R545 before/after crop sheets. Never replace a frame's source revision."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
from picture_provenance import Review, save_picture  # noqa: E402

PILOTS = ('V16_37', 'H10_23', 'D21_23', 'C14s_23', 'I15_11', 'B20_11')
PC = 'pre-merge capture'
CLOUD = 'cloud direction check'
SHEET_HEAD, SHEET_ROW, SHEET_GAP, SHEET_FOOT = 59, 22, 8, 132


def pc_stills(folder, sky):
    report = json.loads((folder / 'bench.json').read_text(encoding='utf-8'))
    pin = folder.name
    if report.get('commit') != pin or not all(report.get(k) for k in ('ship_look_v2', 'fleet_lighting', 'battle_grade')):
        raise ValueError(f'{folder}: wrong commit or lighting flags')
    if 'RTX 5080' not in report.get('adapter', '') or report.get('failed'):
        raise ValueError(f'{folder}: incomplete or wrong adapter')
    rows = {}
    for row in report['stills']:
        if row.get('sky') == sky and row.get('code') in PILOTS and row.get('cam') in (170, 26):
            pair = (row['code'], row['cam'])
            if pair in rows:
                raise ValueError(f'{folder}: duplicate frame {pair}')
            rows[pair] = (folder / row['file'], float(row['length']))
    if rows.keys() != {(code, cam) for code in PILOTS for cam in (170, 26)}:
        raise ValueError(f'{folder}: missing pilot frames')
    return rows, (report['bench_sha256'], report['moments_sha256'])


def center_crop(image, width, height):
    w, h = min(width, image.width), min(height, image.height)
    x, y = (image.width - w) // 2, (image.height - h) // 2
    return image.crop((x, y, x + w, y + h))


def ship_crop(image, length, radius):
    # Fit the actual hull length at the bench's 45 degree vertical FOV and 1080 px viewport.
    # The crop is centred on the fixed camera. It keeps space around the widest ships, never resamples.
    width = round(1.45 * length * 1080 / (2 * radius * math.tan(math.pi / 8)))
    return center_crop(image, width, min(round(width * .57), 720 - SHEET_HEAD - SHEET_ROW - SHEET_GAP - SHEET_FOOT))


def empty_sky(before, after):
    # Use flat pixels in both top corners, away from the hull and its engine wake.
    # Reject local contrast in either frame so stars and moving dust are not sky samples.
    # The deep sky carries fixed per-pixel grain (local range 8 to 13), so flatness is judged on a 3x3 mean:
    # the grain averages out, stars and dust still stand out. The delta stays on the raw pixels (issue 3031).
    w, h = before.size
    if after.size != before.size:
        raise ValueError('sky comparison needs matching framing')
    diff = ImageChops.difference(before, after)
    r, g, b = diff.split()
    largest = ImageChops.lighter(ImageChops.lighter(r, g), b)
    local_range = Image.new('L', before.size)
    for band in (*before.filter(ImageFilter.BoxBlur(1)).split(), *after.filter(ImageFilter.BoxBlur(1)).split()):
        span = ImageChops.subtract(band.filter(ImageFilter.MaxFilter(3)), band.filter(ImageFilter.MinFilter(3)))
        local_range = ImageChops.lighter(local_range, span)
    samples = []
    for x0, x1 in ((.03, .18), (.82, .97)):
        box = (round(w * x0), round(h * .04), round(w * x1), round(h * .18))
        samples.extend(delta for delta, span in zip(largest.crop(box).tobytes(), local_range.crop(box).tobytes())
                       if span <= 3)
    if len(samples) < 24:
        raise ValueError('the pilot crop does not contain enough flat sky pixels')
    samples.sort()
    return samples[math.ceil(len(samples) * .95) - 1], samples[-1], len(samples)


def draw_sheet(code, stage, labels, rows):
    """Return a sheet with room for the two-revision stamp beneath native pixels."""
    width = max(440, max(im.width for _, pair in rows for im in pair)) + 20
    height = SHEET_HEAD + sum(SHEET_ROW + pair[0].height + SHEET_GAP for _, pair in rows) + SHEET_FOOT
    if height > 720 or any(pair[0].size != pair[1].size for _, pair in rows):
        raise ValueError(f'{code}: split the rows or fix mismatched framing')
    sheet = Image.new('RGB', (2 * width, height), '#191e27')
    d = ImageDraw.Draw(sheet)
    d.text((12, 10), f'{code} | Battle lighting | {stage}', fill='#eeeee9')
    for column, label in enumerate(labels):
        d.text((width * column + 12, 34), label, fill='#f5d18c')
    y = SHEET_HEAD
    for label, pair in rows:
        for column, frame in enumerate(pair):
            d.text((width * column + 12, y), label, fill='#e1e4e9')
            sheet.paste(frame, (width * column + (width - frame.width) // 2, y + SHEET_ROW))
        y += SHEET_ROW + pair[0].height + SHEET_GAP
    return sheet, y


def save_sheet(review, code, output, labels, rows):
    board, grid_bottom = draw_sheet(code, review.stage, labels, rows)
    rec = review.save(board, output, commit_label_only=True)
    if rec['stamp_box'][1] < grid_bottom:
        raise ValueError(f'{output}: provenance strip overlaps a frame')


def pc_pairs(before, after, pair_root, commits):
    ranked = (pair_root / 'skies.txt').read_text(encoding='utf-8').splitlines()
    sky, = [line.split()[0] for line in ranked if line.endswith('   darkest')]
    folders = (before, after)
    (before_rows, before_tool), (after_rows, after_tool) = [pc_stills(folder, sky) for folder in folders]
    if before_tool != after_tool:
        raise ValueError('before/after must use the same bench script and moment rows')
    labels = (f'Before | {before.name[:12]}', f'After | {after.name[:12]}')
    out = pair_root / 'pilots'
    sky_rows = ['| Pilot | Camera | Empty sky RGB delta p95 / max | Pixels |',
                '| --- | ---: | ---: | ---: |']
    passes = True
    for code in PILOTS:
        # Separate the detail row so its native crop never has to shrink to fit the sheet.
        for cam in (170, 26):
            review = Review(PC)
            images = []
            for run in (before_rows, after_rows):
                path, length = run[code, cam]
                images.append(ship_crop(review.open(path).convert('RGB'), length, cam))
            sources = review.take_sources()
            if [s['source_commit'] for s in sources] != list(commits) or not all(
                valid_pc_source(s) for s in sources
            ):
                raise ValueError(f'{code} camera {cam}: unpinned capture')
            review.sources.extend(sources)
            p95, peak, count = empty_sky(*images)
            sky_rows.append(f'| {code} | {cam} | {p95} / {peak} | {count} |')
            passes &= peak <= 2
            save_sheet(review, code, out / f'{code}_c{cam}.png', labels,
                       [(f'Camera {cam} | native pixels | {sky} sky', images)])
    sky_table = '\n'.join(sky_rows) + '\n'
    (out / 'empty_sky.md').write_text(sky_table, encoding='utf-8')
    print(sky_table)
    (out / 'pairs.txt').write_text(f'{before.name} vs {after.name} | {sky} | 6 pilots x 2 cameras\n',
                                  encoding='utf-8')
    return passes


def valid_pc_source(src):
    # The canonical bench overlays the same tool files on both commits, not the game look files.
    overlays = set(src.get('source_dirty_files', {}))
    return src['stage'] in (PC, 'installed in game') and (not src['source_dirty'] or bool(overlays)) and all(
        path in {'godot/bench/look_bench.gd', 'godot/bench/look_bench.tscn', 'godot/bench/capture_hulls.gd',
                 'godot/tools/picture_provenance.gd'}
        or (path.startswith('godot/bench/look_moments') and path.endswith('.json'))
        for path in overlays
    )


def cloud_measure(frames, code):
    import numpy as np

    masks = np.load(frames / f'{code}_masks.npz')
    luma = np.array([.2126, .7152, .0722])
    sides = [(side, key) for side in ('before', 'after') for key in ('battle', 'moved')]

    def image(side, key, cam):
        with Image.open(frames / f'{code}_{side}_{key}_{cam}.png') as im:
            return np.array(im.convert('RGBA'))

    images = [image(side, key, 170) for side, key in sides]
    opaque = np.logical_and.reduce([masks['opaque']] + [im[:, :, 3] >= 240 for im in images])
    ao = masks['ao']
    response = []
    rows = {}
    for i, (side, key) in enumerate(sides):
        lum = images[i][:, :, :3] @ luma
        if side == 'after':
            response.append(lum)
        inc, vis = masks['incidence'][i], masks['visible'][i]
        zones = dict(lit=opaque & vis & (inc >= .40), shadow=opaque & (~vis | (inc <= .08)),
                     recess=opaque & (ao <= .67), armour=opaque & (ao >= .92), ship=opaque)
        counts = {name: int(mask.sum()) for name, mask in zones.items()}
        if min(counts.values()) < 8:
            raise ValueError(f'{code} {side} {key}: too few geometry-mask samples {counts}')
        row = {name: float(lum[mask].mean()) for name, mask in zones.items()}
        row['pixels'] = counts
        close = image(side, key, 26)
        rgb = close[close[:, :, 3] >= 240, :3]
        row['near_white_c26'] = int((rgb.min(axis=1) >= 250).sum())
        row['peak_c26'] = float((rgb @ luma).max())
        rows[side, key] = row
    turn = masks['incidence'][3] - masks['incidence'][2]
    gain, loss = (turn > .35) & opaque, (turn < -.35) & opaque
    if not gain.any() or not loss.any():
        raise ValueError(f'{code}: no moved-key samples')
    change = response[1] - response[0]
    return rows, (float(change[gain].mean()), float(change[loss].mean()))


def cloud_pair(frames, code, key, cam):
    pair = []
    for side in ('before', 'after'):
        with Image.open(frames / f'{code}_{side}_{key}_{cam}.png') as im:
            pair.append(im.convert('RGBA'))
    boxes = [im.getchannel('A').getbbox() for im in pair]
    if any(b is None for b in boxes) or pair[0].size != pair[1].size:
        raise ValueError(f'{code} {key} {cam}: missing hull or mismatched framing')
    box = tuple((min if i < 2 else max)(b[i] for b in boxes) + (-2 if i < 2 else 2) for i in range(4))
    result = []
    for im in pair:
        crop = im.crop(box)
        crop = Image.alpha_composite(Image.new('RGBA', crop.size, '#141a23'), crop).convert('RGB')
        if cam == 170:
            crop = crop.resize((crop.width * 3, crop.height * 3), Image.Resampling.NEAREST)
        result.append(crop)
    return result


def cloud_sources(frames, capture, code):
    records = []
    for side in ('before', 'after'):
        rev = dict(source_commit=capture[side], source_dirty=False, source_diff_sha256='', stage=CLOUD)
        if side == 'after':
            rev.update(capture.get('after_source', {}))
        for key, cam in (('battle', 170), ('moved', 170), ('battle', 26)):
            name = f'{code}_{side}_{key}_{cam}.png'
            digest = hashlib.sha256((frames / name).read_bytes()).hexdigest()
            if capture['frames'][name] != digest:
                raise ValueError(f'{name}: changed since the recorded render')
            records.append(dict(rev, picture_name=name, image_sha256=digest, date=capture['date'], sources=[rev]))
    return records


def cloud_review(frames, out, draft):
    capture = json.loads((frames / 'capture.json').read_text(encoding='utf-8'))
    if not draft and (not capture['publishable'] or capture.get('after_source', {}).get('source_dirty')):
        raise ValueError('rerender from the clean pushed checkout before publishing')
    out.mkdir(parents=True, exist_ok=True)
    labels = (f"Main | {capture['before'][:12]}",
              'After | local draft, not a commit' if draft else f"After | {capture['after'][:12]}")
    table = ['| Pilot | Key | Main sun / shadow | After sun / shadow | Main recess / armour | '
             'After recess / armour | After gap | Mean shift |',
             '| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |']
    detail = {}
    passes = True
    for code in PILOTS:
        if code not in capture['assets']:
            raise ValueError(f'{code}: capture did not record an installed hull')
        sources = cloud_sources(frames, capture, code) if not draft or 'after_source' in capture else []
        measures, response = cloud_measure(frames, code)
        detail[code] = dict(rows={f'{side}_{key}': row for (side, key), row in measures.items()},
                            response=response)
        passes &= response[0] > 0 > response[1]
        for key in ('battle', 'moved'):
            b, a = (measures[side, key] for side in ('before', 'after'))
            gap, shift = a['lit'] - a['shadow'], a['ship'] - b['ship']
            passes &= gap >= 25 and abs(shift) <= 12
            table.append(f"| {code} | {key} | {b['lit']:.1f} / {b['shadow']:.1f} | {a['lit']:.1f} / {a['shadow']:.1f} | "
                         f"{b['recess']:.1f} / {b['armour']:.1f} | {a['recess']:.1f} / {a['armour']:.1f} | {gap:.1f} | {shift:+.1f} |")
        views = [(f'Camera 170 | {k} key | 3x nearest', cloud_pair(frames, code, k, 170))
                 for k in ('battle', 'moved')]
        views.append(('Camera 26 | battle key | native pixels', cloud_pair(frames, code, 'battle', 26)))
        # Split only where a native row would make the layout taller than 720 px.
        groups = []
        for label, pair in views:
            used = sum(SHEET_ROW + SHEET_GAP + r[1][0].height for r in groups[-1]) if groups else 0
            if not groups or SHEET_HEAD + used + SHEET_ROW + SHEET_GAP + pair[0].height + SHEET_FOOT > 720:
                groups.append([])
            groups[-1].append((label, pair))
        for i, group in enumerate(groups, 1):
            path = out / f'{code}_lighting_{i}.png'
            sheet, bottom = draw_sheet(code, CLOUD, labels, group)
            if not sources:
                sheet.save(path)
            else:
                rec = save_picture(sheet, path, CLOUD, sources=sources, commit_label_only=True)
                if rec['stamp_box'][1] < bottom:
                    raise ValueError(f'{path}: provenance strip overlaps a frame')
    (out / 'luminance.md').write_text('\n'.join(table) + '\n', encoding='utf-8')
    (out / 'luminance.json').write_text(json.dumps(detail, indent=2) + '\n', encoding='utf-8')
    print('\n'.join(table))
    return bool(passes)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='mode', required=True)
    pc = sub.add_parser('pc')
    for name in ('before', 'after', 'pair_root'):
        pc.add_argument(name, type=Path)
    # The bench names run folders by the 8-character pin; the sidecars carry the full commit.
    pc.add_argument('--before-commit', required=True)
    pc.add_argument('--after-commit', required=True)
    cloud = sub.add_parser('cloud')
    cloud.add_argument('frames', type=Path)
    cloud.add_argument('out', type=Path)
    cloud.add_argument('--draft', action='store_true')
    args = parser.parse_args()
    if args.mode == 'pc':
        for folder, full in ((args.before, args.before_commit), (args.after, args.after_commit)):
            if len(full) != 40 or not full.startswith(folder.name):
                raise SystemExit(f'{folder}: folder does not name the 8-character pin of {full}')
        sys.exit(0 if pc_pairs(args.before, args.after, args.pair_root, (args.before_commit, args.after_commit)) else 1)
    else:
        sys.exit(0 if cloud_review(args.frames, args.out, args.draft) else 1)
