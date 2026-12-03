"""Index the six full-resolution look-bench captures without rerunning Godot. Refs #2533."""

import hashlib
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageOps

sys.dont_write_bytecode = True


def _provenance_tools(runs):
    # A plain export has no repo parents. The bench already checks out these tools beside runs.
    search = [runs.resolve().parent / "tool" / "tools"]
    search.extend(p / "tools" for p in Path(__file__).resolve().parents)
    for directory in search:
        if all((directory / name).is_file() for name in ("picture_provenance.py", "picture_font.json")):
            return directory
    raise FileNotFoundError("picture provenance tools are missing from the bench tool checkout and the source repo")


def _finished_run(runs, prefix, revision, raw):
    # Git hashes repo JSON as LF, but may hash a plain exported file as-is. Prefer the exact file's run.
    finished = [p for p in runs.glob(f"{prefix}_*_*")
                if (p / "DONE.txt").is_file() and (p / "commit.txt").is_file()
                and (p / "commit.txt").read_text().strip().lower() == revision.lower()]
    lf = raw.replace(b"\r\n", b"\n")
    for data in dict.fromkeys((raw, lf, lf.replace(b"\n", b"\r\n"))):
        rows_key = hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()[:8]
        matches = [p for p in finished if p.name[len(prefix) + 1:].split("_")[1] == rows_key]
        if len(matches) > 1:
            raise ValueError(f"more than one finished bench run for {revision} and rows {rows_key}")
        if matches:
            return matches[0]
    # The bench also saves the input rows with the frames. This covers differently formatted exports.
    cfg = json.loads(raw)
    matches = [p for p in finished if (p / "moments.json").is_file()
               and json.loads((p / "moments.json").read_bytes()) == cfg]
    if len(matches) != 1:
        raise ValueError(f"expected one finished bench run for {revision} and these rows, found {len(matches)}")
    return matches[0]


def make_sheets(runs, sheets, prefix, revision, rows_path):
    sys.path.insert(0, str(_provenance_tools(runs)))
    from picture_provenance import Review, sidecar, verify

    raw = rows_path.read_bytes()
    run = _finished_run(runs, prefix, revision, raw)
    cfg = json.loads(raw)
    report = json.loads((run / "bench.json").read_text(encoding="utf-8"))
    if report.get("commit") != revision[:8].lower() or not {"impact", "sparks", "scorch", "debris"}.issubset(report.get("layer_split", [])):
        raise ValueError("capture is not from the pinned revision with the pilot layers on")
    out = sheets / run.name / "moments"
    w, h = 288, 124
    for row in cfg["rows"]:
        picture = Review("installed in game")
        sheet = Image.new("RGB", (4 * w, 720), (14, 15, 18))
        draw = ImageDraw.Draw(sheet)
        draw.text((8, 8), f"{row['label']}  |  {revision[:8]}  |  Native camera frames are in the run folder", fill="white")
        review_times = row["review_times"]
        order = [tuple(window) for window in row["windows"]]
        if len(review_times) != 8 or not order or any(n != 1 for _, _, n in order):
            raise ValueError("the pilot index needs eight chosen times and one frame per window")
        for view, cam in enumerate(cfg["cameras"]):
            taken = next(s for s in report["stills"] if s["id"] == row["id"] and s["cam"] == cam)
            if not taken["clip"] or taken["sim_only"] or len(taken["cells"]) != len(order):
                raise ValueError(f"{row['id']} c{cam} has incomplete native frames")
            folder = run / "moments" / f"{row['id']}__c{cam}"
            native_size = None
            for n in range(len(order)):
                frame = folder / f"f{n:03d}.png"
                with Image.open(frame) as master:
                    if native_size is None:
                        native_size = master.size
                    if master.size != native_size or not sidecar(frame).is_file():
                        raise ValueError(f"inconsistent native size or missing provenance for {frame}")
            for i, time in enumerate(review_times):
                n = next(n for n, (_, t, _) in enumerate(order) if t == time)
                frame = folder / f"f{n:03d}.png"
                image = ImageOps.contain(picture.open(frame), (w, h), Image.Resampling.LANCZOS)
                x, y = i % 4 * w, 30 + (2 * view + i // 4) * 147
                sheet.paste(image, (x + (w - image.width) // 2, y + (h - image.height) // 2))
                draw.text((x + 6, y + h + 2), f"CAM {cam}   {taken['cells'][n]['t']:+.3f} s", fill="white")
            if row["id"] == "pilot_glasswright_death" and cam == 26:
                for time in (1.45, 2.5):
                    n = next(n for n, (_, t, _) in enumerate(order) if t == time)
                    crop_review = Review("installed in game")
                    master = crop_review.open(folder / f"f{n:03d}.png")
                    # Keep native pixels around the bite and both halves. Exclude the source footer.
                    crop = master.crop((master.width // 2 - 550, 240, master.width // 2 + 550, 830))
                    proof = Image.new("RGB", (crop.width, crop.height + 29), (14, 15, 18))
                    stage = crop_review.sources[-1]["stage"]
                    ImageDraw.Draw(proof).text((8, 8), f"{row['expect_code']} | {revision[:8]} | "
                                              f"{stage} | CAM {cam} | {time:g} s",
                                              fill="white")
                    proof.paste(crop, (0, 29))
                    path = out / f"{row['expect_code']}_debris_c{cam}_t{time:g}.jpg"
                    crop_review.save(proof, path, quality=96)
                    verify(path)
        path = out / (row["id"] + ".jpg")
        picture.save(sheet, path, quality=92)
        verify(path)
    print(f"Native frames: {run / 'moments'}")
    print(f"One review sheet per effect: {out}")


if __name__ == "__main__":
    runs, sheets, prefix, revision, rows = sys.argv[1:]
    make_sheets(Path(runs), Path(sheets), prefix, revision, Path(rows))
