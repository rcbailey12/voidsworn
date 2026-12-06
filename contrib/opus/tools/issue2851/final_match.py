# Issue 2851 run 23 (FINAL2851): the installed Vigil V16_37 against the run 22 bench frames Ryan approved (R547, Dec 6 17:34 UTC).
# For each still (cam 170 fleet 07_V16_37.png, cam 26 07_V16_37__c26.png) it writes r22 | final | difference (x4) side by
# side, and the numbers: mean difference, the share of pixels that changed by more than 24 of 255, and the box round them.
# Expected differences, said in the report: the half-sun crest moved (run 23 item 1) and, since R555 (Dec 6) keeps a larger
# bake, the final export carries 4096 maps where the r22 bench exported 2048 (sharper fine detail, same look). Anything else
# (shape, values, a different ship) is a mismatch for Neon and the Board to judge from the sheet; this script never decides.
# Usage: python final_match.py R22_FRAMES_DIR FINAL_BENCH_DIR OUT_DIR [PIN] [WORLD]   (Python with Pillow; no numpy needed)
# WORLD (frontier): only stills in a folder of that name count, since the bench writes one still per sky world.
# Each folder must hold exactly one capture of each still; with PIN, the final capture's run commit.txt must equal it.
import os, sys
from PIL import Image, ImageChops, ImageDraw, ImageStat

STILLS = ('07_V16_37.png', '07_V16_37__c26.png')
THRESH = 24


def find(root, name, world=None):
    """the one capture of `name` under root; more than one, or none, is an error (Artoo on PR 3103: never pick the newest of
    several, the caller passes this invocation's own folder)"""
    hits = []
    for d, _, fs in os.walk(root):
        if name in fs and (world is None or os.path.basename(d) == world):
            hits.append(os.path.join(d, name))
    if len(hits) != 1:
        raise SystemExit('final_match: %d captures of %s under %s (want exactly one): %s' % (len(hits), name, root, hits))
    return hits[0]


def capture_commit(path, root):
    """the commit.txt the look bench wrote in the run folder holding this capture (walks up to root)"""
    d = os.path.dirname(os.path.abspath(path)); top = os.path.abspath(root)
    while True:
        f = os.path.join(d, 'commit.txt')
        if os.path.isfile(f):
            return open(f).read().strip()
        if d == top or os.path.dirname(d) == d:
            return None
        d = os.path.dirname(d)


def label(im, text):
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, min(im.width, 12 + 7 * len(text)), 18), fill=(16, 16, 20))
    d.text((6, 3), text, fill=(240, 240, 240))
    return im


def main(r22_dir, final_dir, out, pin=None, world=None):
    os.makedirs(out, exist_ok=True)
    lines = ['FINAL2851 match: installed V16_37 vs the run 22 bench frames (Ryan R547 OK 2026-12-06 17:34 UTC)',
             'r22 frames: ' + r22_dir, 'final frames: ' + final_dir,
             'expected differences: the half-sun crest moved aft to the trunk bay at x 1.67 (run 23); 4096 maps (R555) vs 2048 in r22',
             '']
    missing = 0
    for name in STILLS:
        a, b = find(r22_dir, name, world), find(final_dir, name, world)
        if pin:
            got = capture_commit(b, final_dir)
            if got != pin:
                raise SystemExit('final_match: %s was captured at %s, not the pin %s' % (b, got, pin))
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
    if len(sys.argv) not in (4, 5, 6):
        print('usage: final_match.py R22_FRAMES_DIR FINAL_BENCH_DIR OUT_DIR [PIN] [WORLD]'); sys.exit(2)
    sys.exit(main(*sys.argv[1:]))
