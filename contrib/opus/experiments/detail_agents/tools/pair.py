# Issue 2437: a before and after pair on one picture, 1280 wide and no taller than 720 (RULEBOOK 1.2), stacked or side by side.
# usage: python pair.py <before.jpg> <after.jpg> <out.jpg>
import sys
from PIL import Image
a, b = Image.open(sys.argv[1]).convert('RGB'), Image.open(sys.argv[2]).convert('RGB')
w = 640
a = a.resize((w, int(a.height * w / a.width)), Image.LANCZOS); b = b.resize((w, int(b.height * w / b.width)), Image.LANCZOS)
out = Image.new('RGB', (1280, max(a.height, b.height)), (14, 15, 18)); out.paste(a, (0, 0)); out.paste(b, (640, 0))
out.save(sys.argv[3], quality=92)
print('WROTE', sys.argv[3])
