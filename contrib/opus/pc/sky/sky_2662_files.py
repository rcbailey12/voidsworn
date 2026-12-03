"""Share verified before frames and stage a completed sky capture for timing."""

import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile
import zipfile


COMMIT = "before_commit.txt"
RECIPE = "before_recipe.txt"
TICKET = "capture_ready.txt"
PICTURES = ("before_map_hollow_sun.png", "before_podium_hollow_sun.png") + tuple(
    f"banding_{field}_{layer}_before.png"
    for field in ("nebula_storm", "deep_storm")
    for layer in ("gas", "sun")
)
FILES = (*PICTURES, *(f"{name}.provenance.json" for name in PICTURES), "banding_before_metrics.json")


def before_inputs(read, pin):
    data = {name: read(name) for name in FILES}
    for name in PICTURES:
        record = json.loads(data[f"{name}.provenance.json"])
        if (not isinstance(record, dict) or record.get("source_commit") != pin
                or record.get("image_sha256") != hashlib.sha256(data[name]).hexdigest()):
            raise ValueError(f"before picture does not match {pin}: {name}")
    if not isinstance(json.loads(data["banding_before_metrics.json"]), dict):
        raise ValueError("invalid before banding receipt")
    return data


def recipe_key(recipe_files):
    # The before frames depend on the capture scripts and launcher as well as the pin (Artoo, PR 2876):
    # a script-only change with the same before pin must miss, an unrelated code change must still hit.
    if not recipe_files:
        raise ValueError("expected the capture recipe files")
    digest = hashlib.sha256()
    for path in recipe_files:
        digest.update(path.name.encode("utf-8") + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def before_cache(action, review_root, pin, raw, recipe_files):
    if not re.fullmatch(r"[0-9a-f]{40}", pin):
        raise ValueError("expected an exact before commit")
    recipe = recipe_key(recipe_files)
    cache = review_root / "before-cache" / f"{pin}-{recipe[:16]}.zip"
    if action == "get":
        try:
            with zipfile.ZipFile(cache) as archive:
                if archive.read(COMMIT).decode("ascii").strip() != pin:
                    raise ValueError("before commit mismatch")
                if archive.read(RECIPE).decode("ascii").strip() != recipe:
                    raise ValueError("before recipe mismatch")
                data = before_inputs(archive.read, pin)
        except (FileNotFoundError, KeyError, ValueError, zipfile.BadZipFile) as error:
            print(f"before cache miss {pin}: {error}")
            return
        for name, content in data.items():
            (raw / name).write_bytes(content)
        print(f"before cache reused {pin}")
    else:
        data = before_inputs(lambda name: (raw / name).read_bytes(), pin)
        cache.parent.mkdir(parents=True, exist_ok=True)
        # Publish as a unit. Another capture sees the full bundle or a miss, not a partial write.
        with tempfile.NamedTemporaryFile(dir=cache.parent, suffix=".tmp", delete=False) as temp:
            pending = Path(temp.name)
        try:
            with zipfile.ZipFile(pending, "w") as archive:
                archive.writestr(COMMIT, pin + "\n")
                archive.writestr(RECIPE, recipe + "\n")
                for name, content in data.items():
                    archive.writestr(name, content)
            os.replace(pending, cache)
        finally:
            pending.unlink(missing_ok=True)
        print(f"before cache saved {pin}")
    (raw / COMMIT).write_text(pin + "\n", encoding="ascii")


def stage_capture(capture, attempt):
    if (capture / "done.txt").read_text(encoding="ascii").strip() != "PASS":
        raise ValueError("capture attempt did not pass")
    ticket = (capture / TICKET).read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[0-9a-f]{40} [0-9a-f]{40} [1-9][0-9]{0,8}", ticket):
        raise ValueError("invalid sky capture receipt")
    after, before, run = ticket.split()
    if int(run) < 12:
        raise ValueError("sky run must be 12 or later")
    raw = capture / "raw"
    if (raw / COMMIT).read_text(encoding="ascii").strip() != before:
        raise ValueError("capture before commit does not match its receipt")
    before_inputs(lambda name: (raw / name).read_bytes(), before)
    candidate = json.loads((raw / "hs3_crop_4k.png.provenance.json").read_bytes())
    if candidate.get("source_commit") != after:
        raise ValueError("capture candidate does not match its receipt")

    (attempt / "stamp_tools").mkdir()
    for name in ("build_sky_2662_sheets.py", "new_ships_identity.txt",
                 "stamp_tools/picture_provenance.py", "stamp_tools/picture_font.json"):
        shutil.copyfile(capture / name, attempt / name)

    # The builder expects both kinds of inputs in one flat folder. Hardlink the local frames
    # into this attempt so retries never write to the finished capture or copy its images.
    dest = attempt / "raw"
    dest.mkdir()
    for src in raw.iterdir():
        if src.is_symlink() or not src.is_file() or src.name.startswith("timing_"):
            raise ValueError(f"unexpected source in sky capture: {src}")
        os.link(src, dest / src.name)
    (attempt / TICKET).write_text(ticket + "\n", encoding="ascii")
    print(f"staged capture {capture} for run {run}: after={after} before={before}")


if __name__ == "__main__":
    action, *args = sys.argv[1:]
    if action in ("get", "put"):
        root, pin, raw, *recipe_files = args
        before_cache(action, Path(root), pin, Path(raw), [Path(name) for name in recipe_files])
    elif action == "stage":
        stage_capture(*(Path(arg) for arg in args))
    else:
        raise SystemExit("expected get, put, or stage")
