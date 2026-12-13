"""Issue 2966 r11 (breach glare boxes r12): count near-white pixels (every channel over 220) in the regions Neon named on the run 10 pilot.

    python orb_check.py <this run's look bench folder> > orb_check.txt

Exit 1 when any orb box has a pixel over 220 or any row still is missing (Artoo on PR 3106: a missing still or an orb
must never read as done). Give it only this run's folder (the bench's resolved runs/<name>_<tool8>_<rows8>), never all runs.

Searches each folder (recursively) for the row stills by name, <row>__c<cam>*.png, and prints one line per region:
the stern orb boxes on the split rows and the breach cavity box. Boxes are in the bench still's own pixels (the r6 split
row is two windows side by side, so its +2.0 s pane starts at x 1920). The proof the Board asked for is 0 in every orb box.
"""
import glob
import os
import sys

from PIL import Image

# (row, camera, label, box x0, y0, x1, y1), from contrib/neon/reviews/look_2966r10_b6092f36.md
BOXES = [
    ("r6_V16_37_split", 26, "stern orb +2.0 s", 3150, 80, 3550, 360),
    ("r6_V16_37_split", 60, "whole still, stars included", 0, 0, 99999, 99999),
    ("r6_V16_37_split", 170, "whole still, stars included", 0, 0, 99999, 99999),
    ("c2966_V16_37_split_fore", 60, "stern orb", 1380, 0, 1680, 260),
    ("c2966_V16_37_split_fore", 170, "whole still, stars included", 0, 0, 99999, 99999),
    ("c2966_V16_37_split_aft", 60, "stern orb (new in r10)", 100, 760, 420, 1080),
    ("c2966_V16_37_split_aft", 170, "whole still, stars included", 0, 0, 99999, 99999),
    # Issue 2966 r12: the breach moved in run 11 (its own seeded site stream); boxes from Neon's run 11 look
    # (contrib/neon/reviews/look_2966r11_009dbef7.md). r12d: a glare box only warns (R555: look numbers warn, never fail);
    # the orb boxes still fail, as the Board asked for the orb. Neon judges the breach by eye.
    ("c2966_V16_37_breach", 26, "breach glare: mouth and cavity", 1020, 520, 1360, 760),
    ("c2966_V16_37_breach", 26, "breach glare: fore-left bevel", 985, 720, 1065, 825),
    ("c2966_V16_37_breach", 26, "breach glare: lower-right apron", 1135, 680, 1345, 820),
    ("c2966_V16_37_breach", 26, "breach glare: deck box", 1355, 590, 1405, 625),
    ("c2966_V16_37_breach", 60, "breach glare: bevel triangle", 995, 590, 1040, 630),
    ("c2966_V16_37_breach", 60, "whole still, stars included", 0, 0, 99999, 99999),
]


def count(path, box):
    im = Image.open(path).convert("RGB")
    w, h = im.size
    x0, y0, x1, y1 = box
    crop = im.crop((min(x0, w), min(y0, h), min(x1, w), min(y1, h)))
    over = 0
    white = 0
    for r, g, b in crop.getdata():
        if r > 220 and g > 220 and b > 220:
            over += 1
            if r == 255 and g == 255 and b == 255:
                white += 1
    return over, white, im.size


def main(folders):
    bad = 0
    for row, cam, label, *box in BOXES:
        hits = []
        for f in folders:
            hits += glob.glob(os.path.join(f, "**", "%s__c%d*.png" % (row, cam)), recursive=True)
        hits = [h for h in hits if "provenance" not in h]
        if not hits:
            bad += 1
            print("FAIL MISSING %s c%d %s" % (row, cam, label))
            continue
        for h in sorted(hits):
            over, white, size = count(h, box)
            orb = "orb" in label
            glare = "glare" in label
            if orb and over > 0:
                bad += 1
            tag = "FAIL" if orb and over > 0 else ("WARN" if glare and over > 0 else "ok")
            print("%s %s c%d %s: %d px over 220, %d pure white (%dx%d) %s" % (
                tag, row, cam, label, over, white, size[0], size[1], h))
    if not folders or not all(os.path.isdir(f) for f in folders):
        bad += 1
        print("FAIL no run folder: %s" % folders)
    print("ORB_CHECK %s" % ("PASS" if bad == 0 else "FAIL %d" % bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
