"""Issue 1394 acid bench sheets (Wave 0, Fable and Astra Nov 23): one jpg per hull and camera, before on top and after
below, columns in the order they were actually sampled, each labelled with its real time after the kill (from
<tag>_capture.json), and the pin of each row stamped on it. Runs in the cloud on a relay folder:
    python3 sheet.py <relay out folder> <dest folder> <code, e.g. AD1394J>
The relay folder holds out_old/ and out_new/ (each with scratch/, as the OPUS1394 melt bench bats write it; not the
slot layout of kill_frame_1829.bat), and checkouts.txt naming the two pins."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFont

src, dest, code = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(dest, exist_ok=True)
pins = {}
for line in open(os.path.join(src, "checkouts.txt")):
    parts = line.split()
    if len(parts) >= 2: pins[parts[0]] = parts[1][:8]
F = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 22)
FS = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 16)
W, H = 384, 216
caps = {}
for side, tag in (("old", "old"), ("new", "new")):
    p = os.path.join(src, "out_" + side, "scratch", tag + "_capture.json")
    caps[side] = json.load(open(p))["targets"]
for view in sorted(set(caps["new"]) | set(caps["old"])):
    # Neon on PR 1858 (comment 7201705053): one fixed column per still key across both rows, so a missing frame leaves
    # a marked gap in its own column instead of sliding the later "after" frames under the wrong "before" frame.
    rows = []
    times = {}
    for side in ("old", "new"):
        row = caps[side].get(view)
        if not row or not row.get("stills"):
            print("note: %s has no %s row" % (view, side))
            continue
        folder = os.path.join(src, "out_" + side, "scratch", "%s_%s" % (side, view))
        have = {k for k in row["stills"] if os.path.exists(os.path.join(folder, k + "_sheet.jpg"))}
        missing = sorted(set(row["stills"]) - have)
        if missing: print("note: %s %s is missing %s" % (view, side, ", ".join(missing)))
        for k, t in row["stills"].items():
            if k not in times or side == "new": times[k] = float(t)
        rows.append((side, row, have, folder))
    if not rows or not any(r[2] for r in rows): continue
    cols = sorted(times, key=lambda k: (times[k], k))
    n = len(cols)
    sheet = Image.new("RGB", (W * n, 34 + H * len(rows)), (12, 14, 20))
    d = ImageDraw.Draw(sheet)
    r0 = rows[-1][1]
    which = "Top: before. Bottom: after." if len(rows) == 2 else ("Before only." if rows[0][0] == "old" else "After only.")
    d.text((8, 6), "%s %s %s, acid kill, %s. %s Times are seconds after the kill." % (code, r0["fac"], r0["cls"], view.split("_")[-1], which), font=FS, fill="white")
    for ri, (side, row, have, folder) in enumerate(rows):
        for ci, key in enumerate(cols):
            x, y = ci * W, 34 + ri * H
            word = "before" if side == "old" else "after"
            if key in have:
                im = Image.open(os.path.join(folder, key + "_sheet.jpg")).convert("RGB").resize((W, H))
                sheet.paste(im, (x, y))
                label = "%s %s +%.2f s" % (word, key, float(row["stills"][key]))
            else:
                d.rectangle((x + 2, y + 2, x + W - 3, y + H - 3), fill=(40, 20, 20), outline=(200, 60, 60), width=2)
                label = "%s %s MISSING" % (word, key)
            d.text((x + 6, y + 4), label, font=F, fill="yellow", stroke_width=2, stroke_fill="black")
        d.text((6, 34 + ri * H + H - 22), "pin " + pins.get(side, "?"), font=FS, fill="white", stroke_width=2, stroke_fill="black")
    if sheet.height > 720:
        sheet = sheet.resize((sheet.width * 720 // sheet.height, 720))
    sheet.save(os.path.join(dest, "%s_%s.jpg" % (code, view)), quality=88)
    print("sheet", view)
