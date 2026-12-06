# Issue 2851 run 23 (FINAL2851): the installed Vigil V16_37 against the run 22 bench frames Ryan approved (R547, Dec 6 17:34 UTC).
# For each still (cam 170 fleet 07_V16_37.png, cam 26 07_V16_37__c26.png) it writes r22 | final | difference (x4) side by
# side, and the numbers: mean difference, the share of pixels that changed by more than 24 of 255, and the box round them.
# Expected differences, said in the report: the half-sun crest moved (run 23 item 1) and, since R555 (Dec 6) keeps a larger
# bake, the final export carries 4096 maps where the r22 bench exported 2048 (sharper fine detail, same look). Anything else
# (shape, values, a different ship) is a mismatch for Neon and the Board to judge from the sheet; this script never decides.
# Usage: python final_match.py R22_FRAMES_DIR FINAL_BENCH_DIR OUT_DIR   (Python with Pillow; no numpy needed)
import os, sys
from PIL import Image, ImageChops, ImageDraw, ImageStat

STILLS = ('07_V16_37.png', '07_V16_37__c26.png')
THRESH = 24


def find(root, name):
    hits = []
    for d, _, fs in os.walk(root):
        if name in fs:
            hits.append(os.path.join(d, name))
    # the after side of a bench that holds both, else the newest
    after = [h for h in hits if os.sep + 'after' + os.sep in h]
    pool = after or hits
    return max(pool, key=os.path.getmtime) if pool else None


def label(im, text):
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, min(im.width, 12 + 7 * len(text)), 18), fill=(16, 16, 20))
    d.text((6, 3), text, fill=(240, 240, 240))
    return im


def main(r22_dir, final_dir, out):
    os.makedirs(out, exist_ok=True)
    lines = ['FINAL2851 match: installed V16_37 vs the run 22 bench frames (Ryan R547 OK 2026-12-06 17:34 UTC)',
             'r22 frames: ' + r22_dir, 'final frames: ' + final_dir,
             'expected differences: the half-sun crest moved aft to the trunk bay at x 1.67 (run 23); 4096 maps (R555) vs 2048 in r22',
             '']
    missing = 0
    for name in STILLS:
        a, b = find(r22_dir, name), find(final_dir, name)
        if not a or not b:
            lines.append('%s: MISSING (r22 %s, final %s)' % (name, a, b)); missing += 1
            continue
        A = Image.open(a).convert('RGB'); B = Image.open(b).convert('RGB')
        if A.size != B.size:
            B = B.resize(A.size, Image.LANCZOS)
        D = ImageChops.difference(A, B)
        g = D.convert('L')
        mean = ImageStat.Stat(g).mean[0]
        mask = g.point(lambda v: 255 if v > THRESH else 0)
        changed = ImageStat.Stat(mask).mean[0] / 255.0
        box = mask.getbbox()
        lines.append('%s: mean diff %.2f of 255, %.4f of pixels over %d, changed box %s (frame %dx%d)' % (
            name, mean, changed, THRESH, box, A.width, A.height))
        lines.append('  r22   ' + a)
        lines.append('  final ' + b)
        amp = D.point(lambda v: min(255, v * 4))
        sheet = Image.new('RGB', (A.width * 3, A.height), (0, 0, 0))
        sheet.paste(label(A.copy(), 'r22 bench 63233070 (approved)'), (0, 0))
        sheet.paste(label(B.copy(), 'final installed (build\\godot)'), (A.width, 0))
        dd = label(amp, 'difference x4')
        if box:
            ImageDraw.Draw(dd).rectangle(box, outline=(255, 64, 64), width=2)
        sheet.paste(dd, (A.width * 2, 0))
        sheet.save(os.path.join(out, name.replace('.png', '_r22_final_diff.png')))
    open(os.path.join(out, 'match.txt'), 'w').write('\n'.join(lines) + '\n')
    print('\n'.join(lines))
    return 2 if missing else 0


if __name__ == '__main__':
    if len(sys.argv) != 4:
        print('usage: final_match.py R22_FRAMES_DIR FINAL_BENCH_DIR OUT_DIR'); sys.exit(2)
    sys.exit(main(*sys.argv[1:]))
