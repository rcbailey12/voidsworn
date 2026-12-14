"""Issue 3950: before | after pairs of the ithar_GS1 review renders (the sheet's own `review` mode), one picture per view,
the code name on it, no taller than 720 px (R556), plus the pixel difference per view.
usage: python compose.py BEFORE_DIR AFTER_DIR OUT_DIR view [view ...]"""
import sys
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw

before, after, out = (Path(a) for a in sys.argv[1:4])
out.mkdir(parents=True, exist_ok=True)
for view in sys.argv[4:]:
    a = Image.open(before / f'{view}.png').convert('RGB')
    b = Image.open(after / f'{view}.png').convert('RGB')
    diff = ImageChops.difference(a, b)
    px = diff.get_flattened_data() if hasattr(diff, 'get_flattened_data') else diff.getdata()
    changed = sum(1 for p in px if max(p) > 8)
    h = min(680, a.height)
    a, b = (im.resize((round(im.width * h / im.height), h)) for im in (a, b))
    sheet = Image.new('RGB', (a.width + b.width + 10, h + 40), (24, 24, 28))
    sheet.paste(a, (0, 40)); sheet.paste(b, (a.width + 10, 40))
    d = ImageDraw.Draw(sheet)
    d.text((8, 12), f'ithar_GS1 {view}  BEFORE (main f0479b18b)', fill=(235, 235, 235))
    d.text((a.width + 18, 12), f'AFTER (issue 3950, deck s=2.0)   pixels changed >8: {changed}', fill=(235, 235, 235))
    sheet.save(out / f'3950_GS1_{view}_before_after.jpg', quality=90)
    print(view, 'changed pixels', changed, 'of', diff.width * diff.height)
