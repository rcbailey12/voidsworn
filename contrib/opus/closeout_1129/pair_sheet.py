"""Before and after pictures for the Nov 29 closeout ship publishes (issues 1889 and 1422).

  python pair_sheet.py BEFORE_DIR AFTER_DIR OUT_DIR

BEFORE_DIR and AFTER_DIR each hold a4_shots camera pictures (<code>_cam170.jpg, <code>_cam26.jpg) and a hashes.txt with one
"<code> <glb sha256 or none>" line per hull, written by CAP1_BEFORE.bat and CAP4_AFTER.bat from build\\godot. For every
picture name found in both folders this writes OUT_DIR/<code>_cam<r>_before_after.jpg: the two shots side by side at
640x360 each under a label naming the hull code, the camera, the glb sha (first 8) on each side and the stage
"installed in game (build\\godot)". 1280x400, under the 720 px limit. A picture in only one folder is listed in
OUT_DIR/missing.txt. Exit 1 when no pair was made.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

W, H, TOP = 640, 360, 40


def hashes(folder):
    out = {}
    p = os.path.join(folder, 'hashes.txt')
    if os.path.exists(p):
        for line in open(p, encoding='utf-8', errors='replace'):
            parts = line.split()
            if len(parts) >= 2:
                out[parts[0]] = parts[1][:8]
    return out


def font(size):
    for name in ('arial.ttf', 'DejaVuSans.ttf'):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def main(before, after, out):
    os.makedirs(out, exist_ok=True)
    hb, ha = hashes(before), hashes(after)
    names_b = {n for n in os.listdir(before) if n.endswith('.jpg') and '_cam' in n}
    names_a = {n for n in os.listdir(after) if n.endswith('.jpg') and '_cam' in n}
    made = 0
    f = font(18)
    for name in sorted(names_b & names_a):
        code, cam = name[:-4].rsplit('_cam', 1)
        sheet = Image.new('RGB', (2 * W, H + TOP), (16, 16, 20))
        for i, (folder, tag, hs) in enumerate(((before, 'BEFORE', hb), (after, 'AFTER', ha))):
            im = Image.open(os.path.join(folder, name)).convert('RGB')
            im.thumbnail((W, H))
            sheet.paste(im, (i * W + (W - im.width) // 2, TOP + (H - im.height) // 2))
            label = '%s %s camera %s, glb %s, installed in game (build\\godot)' % (tag, code, cam, hs.get(code, 'unknown'))
            ImageDraw.Draw(sheet).text((i * W + 8, 10), label, fill=(235, 235, 235), font=f)
        sheet.save(os.path.join(out, '%s_cam%s_before_after.jpg' % (code, cam)), quality=90)
        made += 1
    with open(os.path.join(out, 'missing.txt'), 'w', encoding='utf-8') as m:
        for n in sorted(names_b ^ names_a):
            m.write('%s only in %s\n' % (n, 'before' if n in names_b else 'after'))
    print('pair_sheet: %d pair(s) in %s' % (made, out))
    return 0 if made else 1


if __name__ == '__main__':
    if len(sys.argv) != 4:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(*sys.argv[1:]))
