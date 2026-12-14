"""Issue 3955: before | after pairs of the proof renders (shots.py), one picture per view with the code name on it, no
taller than 720 px (R556), plus the count of changed pixels per view. The renders themselves are native 1:1 (720 by 720).
usage: python compose.py BEFORE_DIR AFTER_DIR OUT_DIR PREFIX=LABEL view [view ...]
e.g.   python compose.py before after . "H9E=hegemony_H9E (H9_23) Spineguard" bow34 canyon"""
import sys
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw

before, after, out = (Path(a) for a in sys.argv[1:4])
prefix, label = sys.argv[4].split('=', 1)
out.mkdir(parents=True, exist_ok=True)
for view in sys.argv[5:]:
    a = Image.open(before / f'{prefix}_{view}.png').convert('RGB')
    b = Image.open(after / f'{prefix}_{view}.png').convert('RGB')
    diff = ImageChops.difference(a, b)
    px = diff.get_flattened_data() if hasattr(diff, 'get_flattened_data') else diff.getdata()
    changed = sum(1 for p in px if max(p) > 8)
    h = min(680, a.height)
    a, b = (im.resize((round(im.width * h / im.height), h)) for im in (a, b))
    sheet = Image.new('RGB', (a.width + b.width + 10, h + 40), (24, 24, 28))
    sheet.paste(a, (0, 40)); sheet.paste(b, (a.width + 10, 40))
    d = ImageDraw.Draw(sheet)
    d.text((8, 6), f'{label}  {view}', fill=(235, 235, 235))
    d.text((8, 22), 'BEFORE (main 253e4d7b4)', fill=(200, 200, 200))
    d.text((a.width + 18, 22), f'AFTER (issue 3955)   pixels changed >8: {changed}', fill=(200, 200, 200))
    sheet.save(out / f'3955_{prefix}_{view}_before_after.jpg', quality=90)
    print(prefix, view, 'changed pixels', changed, 'of', diff.width * diff.height)
