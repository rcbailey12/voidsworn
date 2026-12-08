# Issue 3019 run 8: summary.md and wound crops for OPUS3019_LOOK8.bat (LOOK3019R8).
# Usage: <python with Pillow> look_3019r8_crops.py <out folder> <r8 sha> <r7 sha> <r5 sha>
# Every row of capture_rows_r8.json (copied into <out>) at every camera must have its strip on all three sides (r8, r7,
# r5), every review crop must exist, the run 8 hit rows must show three heavy wounds at settle, and no side's look log may
# hold a script error or a bench failure. Anything missing is INCOMPLETE and the script exits 1.
# Crops: for each review crop (1920x960 at camera 26), a close crop round each wound, run 5 | run 7 | run 8 side by side,
# 3x nearest native pixels, each panel labelled with its run, commit and stage. A side's own wound places come from the
# .wounds.json the look bench writes beside the PNG; a side with fewer wounds is cropped at run 8's place for that wound.
import json
import os
import sys

from PIL import Image, ImageDraw

out, sha8, sha7, sha5 = sys.argv[1:5]
SIDES = [("r5", "run 5 (main)", sha5), ("r7", "run 7", sha7), ("r8", "run 8", sha8)]
problems = []
lines = ["# LOOK3019R8: run 5 (main %s) vs run 7 (%s) vs run 8 (%s)" % (sha5[:8], sha7[:8], sha8[:8]), "",
         "Stage: PC look, not yet Neon-reviewed. Every side is benched with run 8's look bench script.", ""]


def read(p):
    try:
        with open(p, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return None


try:
    spec = json.loads(read(os.path.join(out, "capture_rows_r8.json")) or "")
except ValueError:
    spec = None
if not spec or not isinstance(spec.get("rows"), list) or not isinstance(spec.get("cameras"), list):
    problems.append("capture_rows_r8.json is missing or unreadable in the out folder")
    spec = {"rows": [], "cameras": []}

lines += ["## Rows", "", "| row and camera | run 5 | run 7 | run 8 |", "|---|---|---|---|"]
reviews = []
for row in spec["rows"]:
    for cam in spec["cameras"]:
        key = "%s__c%s" % (row["id"], cam)
        cells = []
        for side, _, _ in SIDES:
            p = os.path.join(out, side, "look", "moments", key + ".png")
            ok = os.path.exists(p)
            if not ok:
                problems.append("%s %s: strip missing" % (side, key))
            cells.append("ok" if ok else "INCOMPLETE")
        lines.append("| %s | %s |" % (key, " | ".join(cells)))
        if row.get("save_review_crops"):
            for stage in row.get("review_times", []):
                name = "%s__%s__c%s__%s.png" % (row.get("expect_code", ""), row["id"], cam, stage[0])
                reviews.append((row, cam, stage[0], name))
                for side, _, _ in SIDES:
                    if not os.path.exists(os.path.join(out, side, "look", "moments", name)):
                        problems.append("%s %s: review crop missing" % (side, name))
lines.append("")

for side, _, _ in SIDES:
    log = read(os.path.join(out, side, "look.txt"))
    if log is None:
        problems.append("%s/look.txt is missing" % side)
        continue
    for l in log.splitlines():
        if "LOOK_BENCH FAIL" in l or "LOOK_BENCH CODE MISMATCH" in l or "SCRIPT ERROR" in l or "SHADER ERROR" in l:
            problems.append("%s: %s" % (side, l.strip()))


# Artoo on PR 3101 (6f88bc2f): the three sides must have measured the same installed fleet, or a hull rebake between
# sides could pass for a wound change. opus_job_head writes each checkout's fleet to <out>\<side>_ships_identity.txt.
ids = [read(os.path.join(out, "%s_ships_identity.txt" % side)) for side, _, _ in SIDES]
if any(t is None for t in ids):
    problems.append("a side has no ships identity record (r5, r7, r8 _ships_identity.txt)")
elif not (ids[0] == ids[1] == ids[2]):
    problems.append("the three sides measured different installed fleets (hull assets differ)")
lines += ["## Fleet", "", "All three sides measured the same installed fleet." if not any(t is None for t in ids)
          and ids[0] == ids[1] == ids[2] else "Fleet not proved the same, see the verdict.", ""]


def spots(side, name):
    t = read(os.path.join(out, side, "look", "moments", name + ".wounds.json"))
    try:
        return json.loads(t)["wounds"] if t else None
    except (ValueError, KeyError):
        return None


crop_dir = os.path.join(out, "wound_crops")
os.makedirs(crop_dir, exist_ok=True)
index = []
PANEL = (640, 960)
for row, cam, stage, name in reviews:
    head = spots("r8", name)
    if head is None:
        problems.append("r8 %s: no wound places saved beside the review crop" % name)
        continue
    if "three_heavy_hits" in row["id"] and stage == "settle" and len(head) < 3:
        problems.append("r8 %s: %d heavy wounds, the row wants three" % (name, len(head)))
    if str(cam) != "26":
        continue
    for k, w in enumerate(head):
        sheet = Image.new("RGB", (PANEL[0] * 3, PANEL[1]), (12, 12, 14))
        for col, (side, label, sha) in enumerate(SIDES):
            src = os.path.join(out, side, "look", "moments", name)
            if not os.path.exists(src):
                continue
            own = spots(side, name) or []
            at = own[k] if k < len(own) else w
            h = max(200, min(480, int(at["r"] * 3.6)))
            ww = h * 2 // 3
            img = Image.open(src).convert("RGB")
            x0 = max(0, min(img.width - ww, int(at["x"]) - ww // 2))
            y0 = max(0, min(img.height - h, int(at["y"]) - h // 2))
            panel = img.crop((x0, y0, x0 + ww, y0 + h)).resize(PANEL, Image.NEAREST)
            d = ImageDraw.Draw(panel)
            d.rectangle((0, 0, PANEL[0], 34), fill=(12, 12, 14))
            d.text((8, 4), "%s %s | %s wound%d %s" % (label, sha[:8], row.get("expect_code", ""), k + 1, stage), fill=(235, 225, 200))
            d.text((8, 18), "PC look, not Neon-reviewed" + ("" if k < len(own) else " | no wound %d here" % (k + 1)), fill=(200, 190, 170))
            sheet.paste(panel, (col * PANEL[0], 0))
        file = "%s_c%s_%s_wound%d.png" % (row.get("expect_code", ""), cam, stage, k + 1)
        sheet.save(os.path.join(crop_dir, file))
        index.append("%s: %s, run 5 | run 7 | run 8, about 3x nearest" % (file, name))

with open(os.path.join(crop_dir, "crops_index.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(index) + "\n")
lines += ["## Wound crops", "", "%d crops in wound_crops/ (crops_index.txt)." % len(index), ""]
lines += ["## Verdict: %s" % ("INCOMPLETE" if problems else "COMPLETE"), ""]
lines += ["- " + p for p in problems] if problems else ["Every row at both cameras on all three sides, three wounds per hit row."]
with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as f:
    f.write("\n".join(lines) + "\n")
print("summary.md: %s (%d problems, %d crops)" % ("INCOMPLETE" if problems else "COMPLETE", len(problems), len(index)))
sys.exit(1 if problems else 0)
