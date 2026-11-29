"""Issue 1394 (Neon on PR 1858): sheet.py keeps every still in its own column when a frame is missing.
Builds a tiny relay folder where the "before" row lacks its middle still, runs sheet.py, and checks by pixel colour that
each "after" frame sits under its own "before" column and the gap is the red MISSING placeholder.
    python3 contrib/opus/melt_1394/sheet_check.py      (exit 0 = pass)"""
import json, os, subprocess, sys, tempfile
from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
times = {"s0": 0.5, "s1": 1.0, "s2": 2.0}
colour = {"s0": (200, 0, 0), "s1": (0, 200, 0), "s2": (0, 0, 200)}
with tempfile.TemporaryDirectory() as tmp:
    src, out = os.path.join(tmp, "src"), os.path.join(tmp, "out")
    for side, keys in (("old", ["s0", "s2"]), ("new", ["s0", "s1", "s2"])):
        folder = os.path.join(src, "out_" + side, "scratch", "%s_v_c170" % side)
        os.makedirs(folder)
        json.dump({"targets": {"v_c170": {"fac": "hegemony", "cls": "Destroyer", "stills": times}}},
                  open(os.path.join(src, "out_" + side, "scratch", side + "_capture.json"), "w"))
        for k in keys:
            Image.new("RGB", (384, 216), colour[k]).save(os.path.join(folder, k + "_sheet.jpg"), quality=95)
    open(os.path.join(src, "checkouts.txt"), "w").write("old aaaaaaaa\nnew bbbbbbbb\n")
    subprocess.run([sys.executable, os.path.join(here, "sheet.py"), src, out, "T"], check=True)
    sheet = Image.open(os.path.join(out, "T_v_c170.jpg")).convert("RGB")
    W, H = 384, 216
    fails = []
    def px(col, row):
        return sheet.getpixel((col * W + W // 2, 34 + row * H + H - 40))
    def near(a, b):
        return all(abs(x - y) < 40 for x, y in zip(a, b))
    if sheet.size != (3 * W, 34 + 2 * H): fails.append("sheet size %s" % (sheet.size,))
    for ci, k in enumerate(["s0", "s1", "s2"]):
        if not near(px(ci, 1), colour[k]): fails.append("after %s not in column %d" % (k, ci))
    if not near(px(0, 0), colour["s0"]) or not near(px(2, 0), colour["s2"]): fails.append("before frames shifted")
    if not near(px(1, 0), (40, 20, 20)): fails.append("missing before s1 is not the placeholder: %s" % (px(1, 0),))
    for f in fails: print("FAIL: " + f)
    print("PASS: sheet columns stay aligned with a missing frame" if not fails else "sheet_check failed")
    sys.exit(1 if fails else 0)
