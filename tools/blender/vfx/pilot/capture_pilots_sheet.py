"""Index the six full-resolution look-bench captures without rerunning Godot. Refs #2533."""

import hashlib
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[3]))
from picture_provenance import Review, sidecar, verify


def make_sheets(runs, sheets, prefix, revision, rows_path):
    raw = rows_path.read_bytes()
    rows_key = hashlib.sha1(f"blob {len(raw)}\0".encode() + raw).hexdigest()[:8]
    matches = [p for p in runs.glob(f"{prefix}_*_{rows_key}*")
               if (p / "DONE.txt").is_file() and (p / "commit.txt").is_file()
               and (p / "commit.txt").read_text().strip().lower() == revision.lower()]
    if len(matches) != 1:
        raise ValueError(f"expected one finished bench run for {revision}, found {len(matches)}")
    run = matches[0]
    cfg = json.loads(raw)
    report = json.loads((run / "bench.json").read_text(encoding="utf-8"))
    if report.get("commit") != revision[:8].lower() or not {"impact", "sparks", "scorch", "debris"}.issubset(report.get("layer_split", [])):
        raise ValueError("capture is not from the pinned revision with the pilot layers on")
    out = sheets / run.name / "moments"
    w, h = 288, 144
    for row in cfg["rows"]:
        picture = Review("installed in game")
        sheet = Image.new("RGB", (4 * w, 720), (14, 15, 18))
        draw = ImageDraw.Draw(sheet)
        draw.text((8, 8), f"{row['label']}  |  {revision[:8]}  |  Native camera frames are in the run folder", fill="white")
        review_times = row["review_times"]
        order = [tuple(window) for window in row["windows"]]
        if len(review_times) != 8 or any(n != 1 for _, _, n in order):
            raise ValueError("the pilot index needs eight chosen times and one frame per window")
        for view, cam in enumerate(cfg["cameras"]):
            taken = next(s for s in report["stills"] if s["id"] == row["id"] and s["cam"] == cam)
            if not taken["clip"] or taken["sim_only"] or len(taken["cells"]) != len(order):
                raise ValueError(f"{row['id']} c{cam} has incomplete native frames")
            folder = run / "moments" / f"{row['id']}__c{cam}"
            for n in range(len(order)):
                frame = folder / f"f{n:03d}.png"
                with Image.open(frame) as master:
                    if master.size != tuple(cfg["cell"]) or not sidecar(frame).is_file():
                        raise ValueError(f"missing native size or provenance for {frame}")
            for i, time in enumerate(review_times):
                n = next(n for n, (_, t, _) in enumerate(order) if t == time)
                frame = folder / f"f{n:03d}.png"
                image = picture.open(frame)
                x, y = i % 4 * w, 32 + (2 * view + i // 4) * 163
                sheet.paste(image.resize((w, h), Image.Resampling.LANCZOS), (x, y))
                draw.text((x + 6, y + h + 2), f"CAM {cam}   {taken['cells'][n]['t']:+.3f} s", fill="white")
        path = out / (row["id"] + ".jpg")
        picture.save(sheet, path, quality=92)
        verify(path)
    print(f"Native frames: {run / 'moments'}")
    print(f"One review sheet per effect: {out}")


if __name__ == "__main__":
    runs, sheets, prefix, revision, rows = sys.argv[1:]
    make_sheets(Path(runs), Path(sheets), prefix, revision, Path(rows))
