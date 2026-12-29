"""Run the sheet recipe in Colab or verify a downloaded bundle with Python alone."""
import argparse
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(os.environ["VOIDSWORN_REPO"]) if "VOIDSWORN_REPO" in os.environ else Path(__file__).resolve().parents[2]
RC = ROOT / "tools/recipe"
BL = ROOT / "tools/blender"
R = BL / "r209"
KIT = BL / "kits/hegemony_station"
FACTIONS = ("voidsworn", "hegemony", "corsair", "ithar", "deathless", "chorus")
VERSION = "Blender 4.5.14"
DRIVE = Path("/content/drive/MyDrive")
SCRATCH = Path("/content")
CRUISER = "C15s_23"
ERRORS = (ValueError, OSError, TypeError, KeyError, IndexError, AttributeError, struct.error)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, suffix=".tmp") as f:
            tmp = Path(f.name)
            f.write((json.dumps(value, sort_keys=True, indent=2, allow_nan=False) + "\n").encode())
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if tmp:
            tmp.unlink(missing_ok=True)


def safe_file(folder, name):
    # No absolute paths, drive letters, streams, separators or links from bundle metadata.
    require(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", name) and not name.endswith("."),
            f"Unsafe file name {name!r}")
    path = folder / name
    require(not path.is_symlink() and path.resolve().parent == folder.resolve(), f"Link at {path}")
    return path


def glb_doc(path):
    with path.open("rb") as f:
        magic, version, size, n, kind = struct.unpack("<4sIII4s", f.read(20))
        require((magic, version, size, kind) == (b"glTF", 2, path.stat().st_size, b"JSON")
                and n <= size - 20, f"Bad GLB header in {path}")
        return json.loads(f.read(n))


def glb_files(folder, code):
    name = code + ".glb"
    doc = glb_doc(safe_file(folder, name))
    names = {name} | {im["uri"] for im in doc.get("images", []) if "uri" in im}
    missing = []
    for item in sorted(names):
        path = safe_file(folder, item)
        if not path.is_file() or not path.stat().st_size:
            missing.append(item)
    require(not missing, f"Missing or empty files in {folder}: {', '.join(missing)}")
    return names


def discover():
    """The fleet names the active hulls. Recipes also include wings and variants."""
    fleet = (ROOT / "docs/ship_pipeline/FLEET.md").read_text(encoding="utf-8")
    active = {}
    for row in fleet.splitlines():
        cols = [v.strip() for v in row.split("|")]
        if len(cols) >= 11 and re.fullmatch(r"\x60\w+\x60", cols[3]) and cols[8]:
            # Warden and Wrecker list their previous builds first.
            chosen = cols[8].split(",")[-1].strip().split("]")[0].strip("[\x60")
            active[cols[3].strip("\x60")] = chosen
    require(active, "No fleet rows found")
    ships = {}
    for path in sorted((RC / "ships").glob("*.json")):
        if path.stem.startswith("_") or path.stem == CRUISER:  # pre-sheet tracing example
            continue
        s = read(path)
        name, code = s["ship"], s["game_code"]
        require(name == path.stem and name.partition("_")[0] in FACTIONS, f"Bad id in {path}")
        require(s["hull"] == "sheet_hull" and s["bake"] == "stack", f"Unknown recipe {path}")
        for src in (BL / "build_sheets/ships" / (s["sheet"] + ".py"), ROOT / s["concept"],
                    BL / "kits" / s["faction"] / "stack.py"):
            require(src.is_file(), f"Missing input for {name} at {src}")
        if name == "voidsworn_S9" and active.get(code) == "voidsworn_S9O":
            continue  # retired Warden shares the same export destination
        require(code not in ships, f"Duplicate game code {code}")
        ships[code] = name
    for code, name in active.items():
        require(ships.get(code) == name, f"Fleet recipe missing or mismatched for {code} ({name})")
    return {name: code for code, name in ships.items()}


def select(faction, requested):
    if faction == "station":
        require(not requested, "Station always builds T2 and outpost together")
        return {"station": "station"}
    ships = {name: code for name, code in discover().items()
             if faction == "all" or name.startswith(faction + "_")}
    if requested:
        wanted = {x.strip() for x in requested.split(",")}
        missing = wanted - ships.keys() - set(ships.values())
        require(not missing, f"Unknown or out-of-faction selection {sorted(missing)}")
        ships = {k: v for k, v in ships.items() if k in wanted or v in wanted}
    require(ships, "Empty selection")
    return ships


def sheet_sources(name):
    recipe = RC / "ships" / (name + ".json")
    s = read(recipe)
    sheet = s.get("sheet")
    require(s.get("hull") == "sheet_hull" and isinstance(sheet, str) and re.fullmatch(r"\w+", sheet),
            f"No build sheet reference for {name}")
    source = BL / "build_sheets/ships" / (sheet + ".py")
    require(source.is_file(), f"Missing build sheet for {name} at {source}")
    inventory = source.with_name(sheet + "_inv.py")
    return [recipe, source] + ([inventory] if inventory.is_file() else [])


def sheet_fingerprint(name):
    return {"reference_mode": "sheet_hull", **{p.name: digest(p) for p in sheet_sources(name)}}


def cached_reference_names(name):
    return {name + "_trellis.glb", name + "_b0.npz"}


def sheet_reference_only(name):
    """A recipe with "reference": "sheet" always dumps its own build sheet's outline. Issue 3910: the Navy bomber HB1 was rebuilt
    as its own shape (HB2-B), so the PC's old recipe/hegemony_HB1/b0.npz (the HF1D-wedge bomber, once shared with the fighter)
    must never stand in for it."""
    return read(RC / "ships" / (name + ".json")).get("reference") == "sheet"


def reference(inputs, name):
    """Return a cached file, or None to dump this ship's validated sheet."""
    paths = (inputs / (name + "_trellis.glb"), inputs / (name + "_b0.npz"))
    if sheet_reference_only(name):
        sheet_sources(name)
        return None
    for path in paths:
        if path.is_file() and path.stat().st_size:
            return path
    for path in paths:
        require(not path.exists(), f"Invalid reference {path}")
    sheet_sources(name)
    return None


def prepare_inputs(dest, strict=False):
    """Only copy reference data to a new local folder. No cloud access or game writes."""
    if dest.exists():
        raise FileExistsError(f"Choose a fresh destination. Already exists: {dest}")
    # Publish only after validation so a failed strict attempt can be retried.
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        staged = Path(tmp) / dest.name
        missing = stage_inputs(staged)
        for message in missing:
            print(message)
        require(not strict or not missing, "Incomplete inputs. Restore the files listed above and retry.")
        staged.rename(dest)
    print("Upload this folder to My Drive", dest)


def stage_inputs(dest):
    missing = []
    vt = Path.home() / "Downloads/voidsworn_test"
    ships = discover()
    dest.mkdir(exist_ok=False)
    for name in ships:
        glb = vt / "bakeoff" / (name + "_trellis.glb")
        npz = vt / "recipe" / name / "b0.npz"
        if sheet_reference_only(name):
            continue   # its own sheet's outline only: no stale PC reference is staged
        if glb.is_file() and glb.stat().st_size:
            shutil.copyfile(glb, dest / glb.name)
        elif npz.is_file():
            shutil.copyfile(npz, dest / (name + "_b0.npz"))
    for name in ships:
        try:
            if reference(dest, name) is None:
                print(f"INFO {name}: using build sheet hull (no legacy TRELLIS reference needed)")
        except ValueError:
            missing.append(f"Need {vt / 'bakeoff' / (name + '_trellis.glb')} or {vt / 'recipe' / name / 'b0.npz'}")
    cruiser = vt / "build/godot/assets/ships" / CRUISER
    try:
        files = glb_files(cruiser, CRUISER)
    except ERRORS as exc:
        missing.append(f"Missing or invalid station comparison cruiser {CRUISER}: {exc}")
    else:
        (dest / CRUISER).mkdir()
        for item in files:
            shutil.copyfile(cruiser / item, dest / CRUISER / item)
    return missing


@dataclass
class Step:
    stage: int
    label: str
    argv: list
    proof: str = ""
    gpu: bool = False


def python(script, *args):
    return [sys.executable, "-B", "-u", str(script), *map(str, args)]


def blender(script, *args, scene=None):
    cmd = [os.environ.get("BLENDER", "blender"), "-b", "--factory-startup", "--python-exit-code", "1"]
    if scene:
        cmd.append(str(scene))
    return cmd + ["-P", str(script), "--", *map(str, args)]


def ship_steps(name, job, ref, bake_res=None):
    """Linux equivalents of tools/recipe/1_*.bat through 7_*.bat for sheet builds."""
    recipe = RC / "ships" / (name + ".json")
    s = read(recipe)
    cell, code = s["cell"], s["game_code"]
    concept, b0, sil = job / "concept.png", job / "b0.npz", job / "sil"
    camera = ROOT / s["concept_camera"] if s.get("concept_camera") else job / "concept_camera.json"
    hull = job / (cell + ".npz")
    build = job / "build"
    blend = job / (cell + ".blend")
    ex = job / "export" / code

    def standing(key):
        return python(RC / "standing.py", key, "--ship", recipe, "--job", job)

    yield Step(1, "concept", python(RC / "ship.py", name, "concept", concept))
    bake_ref = b0
    if ref is None:
        yield Step(3, "b0dump", blender(R / "sil_dump.py", b0, "build", s["hull"], cell), "[sil] dumped")
    else:
        if ref.suffix == ".glb":
            bake_ref = job / ref.name
        yield Step(2, "reference", ["copy", str(ref), str(bake_ref)])
        if ref.suffix == ".glb":
            yield Step(3, "b0dump", blender(R / "sil_dump.py", b0, "b0", bake_ref), "[sil] dumped")
    if not s.get("concept_camera"):
        yield Step(3, "fit", python(R / "silhouette4.py", "fit", concept, b0, camera))
    yield Step(3, "trace", python(R / "b0trace.py", "slices", b0, job / "slices.npz"))
    for stage in (3, 4):
        if stage == 4:
            yield Step(4, "build", blender(R / "sheet_hull.py", build, cell), "[209] {")
            yield Step(4, "contract", blender(RC / "sheet_contract_selftest.py", recipe, build))
            yield Step(4, "audit", blender(RC / "audit.py", job / "audit.json", scene=build / blend.name))
            yield Step(4, "audit_selftest", blender(RC / "audit_selftest.py", job / "audit_selftest",
                                                  scene=build / blend.name))
        yield Step(stage, f"dump{stage}", blender(R / "sil_dump.py", hull, "build", s["hull"], cell),
                   "[sil] dumped")
        args = (concept, camera, sil, f"{cell}={hull}")
        yield Step(stage, f"score{stage}", python(R / "silhouette4.py", "score", *args))
        yield Step(stage, f"thirds{stage}", python(R / "outline_thirds.py", *args))
        yield Step(stage, f"outline{stage}", standing("outline"))
        yield Step(stage, f"gate{stage}", python(RC / "ship.py", name, "gate", sil / "silhouette_scores.json"))
    yield Step(4, "battle", python(R / "outline_battle.py", sil, f"ref={b0}", f"{cell}={hull}"))
    yield Step(4, "standing_battle", standing("battle"))
    yield Step(5, "stack_cover", blender(RC / "stack_cover_selftest.py", s["faction"]))
    # bake_sheet keeps the positional B0 argument but derives masks from its own geometry.
    resolution = s.get("bake_res", 4096) if bake_res is None else bake_res
    yield Step(5, "bake", blender(R / "bake_sheet.py", job, bake_ref,
                                 "none", cell, resolution, 64), f"[209] {cell} {{", True)
    yield Step(5, "surface", blender(RC / "surface_check.py", job / "surface", scene=blend), "PASS surface check")
    yield Step(5, "detail", blender(RC / "detail_check.py", job, cell, recipe, scene=blend))
    for label, flags in (("render", [f"--cam={camera}", "--views=concept,hero,side,top,below,battle"]),
                         ("render_concept", ["--views=concept", "--light=concept", f"--cam={camera}"]),
                         ("render_far", ["--views=side_s,hero_s"])):
        yield Step(5, label, blender(R / "render.py", job / "r", cell, *flags, scene=blend), "RENDER DONE", True)
    yield Step(5, "blink", python(RC / "blink.py", concept, job / "r" / (cell + "_concept_cl.png"),
                                 job / "bow_blink.gif"))
    for key in ("paint", "licences", "lights"):
        yield Step(5, key, standing(key))
    yield Step(6, "lod", blender(R / "export3.py", job / "glb" / (cell + ".glb"), scene=blend), "[209] export")
    yield Step(7, "guard", python(RC / "paint_guard.py", "export", blend))
    yield Step(7, "standing_all", standing("all"))
    yield Step(7, "export", blender(RC / "export7.py", recipe, ex, scene=blend))
    yield Step(7, "export_check", python(RC / "check_export.py", recipe, ex, f"src={job}"),
               f"PASS {code} game export")
    yield Step(7, "export_selftest", python(RC / "check_export_selftest.py", recipe, ex, f"src={job}"),
               "PASS the export check fails when it should")


def station_steps(job):
    t2, small, project = job / "t2", job / "outpost", job / "project"
    yield Step(5, "station_T2", blender(KIT / "production.py", "--out", t2, "--project", project),
               "T2 PRODUCTION COMPLETE", True)
    yield Step(5, "station_outpost", blender(KIT / "outpost_production.py", "--out", small,
                                            "--project", project, "--t2-glb", t2 / "station_T2.glb"),
               "OUTPOST PRODUCTION COMPLETE", True)
    yield Step(6, "production_check", python(KIT / "production_check.py", t2, "--outpost", small, "--selftest"),
               "T2 / OUTPOST ALBEDO PASS 18 materials")


def run_steps(steps, job, name, expected=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith(("PC_GPU_", "R209_", "RECIPE_"))}
    env.update(RECIPE_SKIP_LOD_BENCH="1", PYTHONDONTWRITEBYTECODE="1", PYTHONHASHSEED="0", PYTHONOPTIMIZE="0")
    if name != "station":
        env.update(R209_SHIP=str(RC / "ships" / (name + ".json")), R209_HULL="sheet_hull")
    timings = {}
    for step in steps:
        start = time.monotonic()
        print(f"  {step.stage}  {step.label}", flush=True)
        log = job / f"log_{step.label}.txt"
        if step.stage == 2:
            shutil.copyfile(*step.argv[1:])
            check_match(name, expected, {Path(step.argv[1]).name: digest(Path(step.argv[2]))})
            log.write_text(f"Cached shape reference from {step.argv[1]}\n", encoding="utf-8")
        else:
            with log.open("wb") as stream:
                proc = subprocess.run(step.argv, cwd=ROOT, env=env, stdout=stream, stderr=subprocess.STDOUT)
            output = log.read_text(encoding="utf-8", errors="replace")
            require(proc.returncode == 0 and step.proof in output,
                    f"{step.label} failed or missing {step.proof!r}\n{output[-2400:]}")
            if step.gpu:
                require(re.search(r"Cycles device: (OPTIX|CUDA) ", output) and "Cycles device: CPU" not in output,
                        f"{step.label} needs Cycles OptiX or CUDA")
                require(not re.search("out of SVM stack space|failed to compile|shader compilation (failed|error)"
                                      "|shader compile error|error compiling|out of memory", output, re.I),
                        f"GPU or shader failure during {step.label}")
                if "Cycles device: CUDA " in output:
                    print(f"WARNING: Cycles fell back to CUDA (expected OPTIX) during {step.label}", flush=True)
            if step.label == "station_T2":
                require("T2 BAKE DEVICE GPU" in output and output.count("T2 TILE ") == 5,
                        "Expected five fresh GPU coupons")
            if step.label == "detail":
                require(re.search(r"^(PASS|OPT-OUT) detail check", output, re.M), "Missing detail verdict")
        timings[step.label] = round(time.monotonic() - start, 3)
    atomic_json(job / "timings.json", timings)


def contact_sheet(job, name, code):
    from PIL import Image, ImageDraw, ImageOps
    sys.path.insert(0, str(ROOT / "tools"))
    from picture_provenance import Review
    review = Review("paint proof")
    cell = read(RC / "ships" / (name + ".json"))["cell"]
    sheet = Image.new("RGB", (1440, 720), "#10131a")
    draw = ImageDraw.Draw(sheet)
    row_height = (sheet.height - 98) // 2  # Three-line picture_provenance strip
    image_height = row_height - 28
    for i, view in enumerate(("hero", "hero_s", "battle", "top", "below", "side_s")):
        x, y = 480 * (i % 3), row_height * (i // 3)
        with review.open(job / "r" / f"{cell}_{view}.png") as src:
            tile = ImageOps.contain(src.convert("RGB"), (474, image_height))
            sheet.paste(tile, (x + (480 - tile.width) // 2, y + (image_height - tile.height) // 2))
        draw.text((x + 10, y + image_height + 6), f"{code}   {name}   {view}", fill="white")
    review.save(sheet, job / "contact.png")


def validate_station(folder):
    report = read(folder / "production_checks.json")
    matched = report["outpost"]["identical_albedos"]
    require(report["pass"] is True and len(matched) == len(set(matched)) == 18
            and set(matched) == set(report["outpost"]["finish"]), "Expected 18 identical outpost albedos")
    for code, manifest, checks in (("station_T2", "production_manifest.json", report),
                                   ("station_outpost", "outpost_manifest.json", report["outpost"])):
        data = read(folder / manifest)
        require(data["code"] == code and data["maps"]["resolution"] == 2048, f"Wrong bake for {code}")
        glb = folder / (code + ".glb")
        glb_doc(glb)
        require(checks.get("glb_sha256") == digest(glb), f"Missing or wrong glb_sha256 for {code}")
        if code == "station_outpost":
            require(data["tiles"]["sha256"] == report["glb_sha256"], "Wrong T2 texture source")


def validate_ship(folder, name, code):
    require(re.fullmatch(r"[A-Za-z0-9_]+", code), "Invalid ship code")
    entry = read(folder / "manifest_entry.json")
    check = read(folder / f"{code}_check.json")
    export = read(folder / f"{code}_export.json")
    require(check["ok"] is True and not check["problems"] and check["hardpoints"] == entry["hardpoints"]
            and export["ship"] == name and export["code"] == code and export["unbaked"] is False
            and export["manifest"] == entry and entry["pc_path"] == f"godot/assets/ships/{code}/",
            f"Invalid export verdict or manifest for {name}")
    files = glb_files(folder, code)
    require(len(files) > 1 and files == set(entry["files"]), f"Wrong map inventory for {name}")
    for filename, record in entry["files"].items():
        path = safe_file(folder, filename)
        require(path.stat().st_size == record["bytes"] and digest(path) == record["sha256"],
                f"Bad export size or SHA-256 for {path}")


def build(name, code, inputs, job, expected, bake_res=None):
    if name == "station":
        project = job / "project"
        cruiser = project / "assets/ships" / CRUISER
        cruiser.mkdir(parents=True)
        for filename in glb_files(inputs / CRUISER, CRUISER):
            shutil.copyfile(inputs / CRUISER / filename, cruiser / filename)
        (project / "render").mkdir()
        shutil.copyfile(ROOT / "godot/render/hull_table.gd", project / "render/hull_table.gd")
        refs = {p.name: digest(p) for p in cruiser.iterdir()}
        check_match(name, expected, refs)
        run_steps(station_steps(job), job, name)
        files = [job / "t2" / f for f in ("station_T2.glb", "production_manifest.json",
                                          "production_checks.json", "cruiser_density.json", "shape_preservation.json")]
        files += [job / "outpost" / f for f in ("station_outpost.glb", "outpost_manifest.json")]
    else:
        ref = reference(inputs, name)
        if ref is None:
            check_match(name, expected, sheet_fingerprint(name))
        for d in ("sil", "build", "glb", "export/" + code):
            (job / d).mkdir(parents=True)
        run_steps(ship_steps(name, job, ref, bake_res), job, name, expected)
        if ref is None:
            refs = sheet_fingerprint(name)
        else:
            refs = {ref.name: digest(job / (ref.name if ref.suffix == ".glb" else "b0.npz"))}
        ex = job / "export" / code
        require((ex / "export_status.txt").read_text().strip() == "WRITTEN " + code, "Missing export status")
        validate_ship(ex, name, code)
        contact_sheet(job, name, code)
        files = [ex / f for f in read(ex / "manifest_entry.json")["files"]]
        files += [ex / f for f in ("manifest_entry.json", code + "_check.json", code + "_export.json")]
        files += list(ex.glob("*_destruct_v2.json"))
        files += [job / f for f in ("contact.png", "bow_blink.gif", "audit.json", "density.json")]
        files += [job / f for f in ("contact.png.provenance.json", "bow_blink.gif.provenance.json")]
    return files + list(job.glob("log_*.txt")) + [job / "timings.json"], refs


def inventory(folder):
    result = {}
    for p in folder.iterdir():
        if p.name == ".done.json":
            continue
        require(safe_file(folder, p.name).is_file(), f"Unexpected directory {p}")
        result[p.name] = digest(p)
    return result


def check_record(folder, record, name, code, pin):
    require(record["ship"] == name and record["code"] == code and record["git_sha"] == pin
            and record["blender"] == VERSION and record["gpu"].strip() and record["inputs"],
            f"Wrong checkpoint identity for {name}")
    refs = record["inputs"]
    hashes = inventory(folder)
    require(hashes == record["sha256"], f"File list or SHA-256 mismatch in {folder}")
    require("timings.json" in hashes, f"Missing timings for {name}")
    timings = read(folder / "timings.json")
    require(isinstance(timings, dict) and bool(timings), f"Missing timings for {name}")
    if name == "station":
        require(all(re.fullmatch("[0-9a-f]{64}", v) for v in refs.values()), "Invalid input digest")
        validate_station(folder)
    else:
        if "reference_mode" in refs:
            # Offline verification has the checkout even when Drive is unavailable.
            check_match(name, sheet_fingerprint(name), refs)
            require("reference" not in timings and "log_reference.txt" not in hashes
                    and "b0dump" in timings and "log_b0dump.txt" in hashes,
                    f"Sheet reference evidence mismatch for {name}")
        else:
            require(len(refs) == 1, f"Invalid cached reference for {name}")
            ref_name, ref_digest = next(iter(refs.items()))
            require(ref_name in cached_reference_names(name), f"Invalid cached reference for {name}: {ref_name}")
            require(isinstance(ref_digest, str) and re.fullmatch("[0-9a-f]{64}", ref_digest), "Invalid input digest")
            require("reference" in timings and "log_reference.txt" in hashes,
                    f"Missing cached reference evidence for {name}")
            ref_line = (folder / "log_reference.txt").read_text(encoding="utf-8", errors="replace").strip()
            prefix = "Cached shape reference from "
            recorded_name = ref_line[len(prefix):].replace("\\", "/").rsplit("/", 1)[-1] if ref_line.startswith(prefix) else ""
            require(recorded_name == ref_name, f"Cached reference log mismatch for {name}")
            if ref_name.endswith("_trellis.glb"):
                require("b0dump" in timings and "log_b0dump.txt" in hashes,
                        f"Missing GLB reference dump evidence for {name}")
            else:
                require("b0dump" not in timings and "log_b0dump.txt" not in hashes,
                        f"Unexpected b0dump evidence for cached npz {name}")
        require("contact.png" in hashes and "log_export_check.txt" in hashes, f"Incomplete ship {name}")
        validate_ship(folder, name, code)


def receipt(folder):
    marker = folder / ".done.json"
    require(not marker.is_symlink(), f"Linked marker for {folder.name}")
    return read(marker)


def checkpoint(out, name, code, pin):
    folder = safe_file(out, name)
    record = receipt(folder)
    check_record(folder, record, name, code, pin)
    return record


def publish(stage, folder):
    if not folder.exists():
        os.replace(stage, folder)
        return
    require(folder.is_dir(), f"Expected a target directory at {folder}")
    if sys.platform == "linux":
        # Atomically exchange nonempty directories where the mount supports it.
        import ctypes
        import errno
        exchange = getattr(ctypes.CDLL(None, use_errno=True), "renameat2", None)
        if exchange:
            at_fdcwd, rename_exchange = -100, 2
            if exchange(at_fdcwd, os.fsencode(stage), at_fdcwd, os.fsencode(folder), rename_exchange) == 0:
                return  # The temporary directory now holds the old result.
            error = ctypes.get_errno()
            if error not in (errno.ENOSYS, errno.EINVAL, errno.EOPNOTSUPP, errno.EXDEV, errno.EPERM):
                raise OSError(error, os.strerror(error), folder)
    # Drive mounts without exchange and Windows need two same-directory renames.
    # Keep the backup outside stage so even a failed rollback cannot erase it.
    previous = stage.with_suffix(".previous.tmp")
    folder.rename(previous)
    try:
        os.replace(stage, folder)
    except BaseException:
        previous.rename(folder)
        raise
    shutil.rmtree(previous)


def save_result(out, name, code, pin, gpu, files, refs):
    folder = safe_file(out, name)
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out, prefix=f".{name}-", suffix=".tmp") as tmp:
        stage = Path(tmp)
        hashes = {}
        for src in files:
            dst = safe_file(stage, src.name)
            hashes[src.name] = digest(src)
            shutil.copyfile(src, dst)
        record = dict(ship=name, code=code, git_sha=pin, blender=VERSION, gpu=gpu, inputs=refs, sha256=hashes)
        check_record(stage, record, name, code, pin)
        atomic_json(stage / ".done.json", record)
        require(receipt(stage) == record, f"Could not verify staged receipt for {name}")
        publish(stage, folder)
    return record


def check_match(name, expected, actual):
    require(expected == actual, f"Changed inputs for {name}. Restore the original files or use a new run folder")


def pinned_inputs(run):
    pins = run.get("inputs")
    blocked = run.get("blocked", {})
    require(isinstance(pins, dict) and blocked.keys() <= run["targets"].keys()
            and pins.keys() == run["targets"].keys() - blocked.keys()
            and all(isinstance(refs, dict) and refs for refs in pins.values()),
            "Missing or inconsistent input fingerprints. Use a new run folder")
    for name, row in run["completed"].items():
        check_match(name, pins.get(name), row["inputs"])
    return pins


def write_run(out, pin, targets, done, pins, blocked=None, bake_res=None, purpose="review"):
    status = "complete" if not blocked and targets.keys() == done.keys() else "incomplete"
    run = dict(schema=1, git_sha=pin, purpose=purpose, blender=VERSION, targets=targets,
               status=status, blocked=blocked or {}, inputs=pins,
               gpu=sorted({r["gpu"] for r in done.values()}), completed=done)
    if bake_res is not None:
        run["bake_res_override"] = bake_res
    atomic_json(out / "run_manifest.json", run)


def resolution_notice(size):
    print(f"resolution test (bake_res_override {size}): pictures only, never publish")


def verify(out, pin=None, targets=None, inputs=None, partial=False, bake_res=None, purpose=None):
    """Check a run folder. partial=True checks only the saved ships of a stopped batch and names the rest."""
    run = read(safe_file(out, "run_manifest.json"))
    require(run["schema"] == 1 and run["blender"] == VERSION and re.fullmatch("[0-9a-f]{40}", run["git_sha"]),
            "Invalid run manifest")
    require(pin is None or pin == run["git_sha"], "Wrong git pin")
    saved_purpose = run.get("purpose", "review")
    require(saved_purpose in ("review", "final"), "Invalid run purpose")
    require(purpose is None or purpose == saved_purpose, "Wrong run purpose")
    require(targets is None or targets == run["targets"], "Wrong target list")
    if "bake_res_override" in run:
        resolution_notice(run["bake_res_override"])
    require(bake_res is None or bake_res == run.get("bake_res_override"), "Wrong bake resolution override")
    pins = pinned_inputs(run)
    if inputs is not None:
        for name, expected in pins.items():
            fingerprint(name, inputs, expected)
    orphans = {}
    if partial:
        # A stopped or failed batch keeps its saved ships; each one still has to pass in full.
        require(run["targets"], "Nothing saved to verify")
        require(run["completed"].keys() <= run["targets"].keys(), "Unknown completed target in run manifest")
        require(not (run["completed"].keys() & run.get("blocked", {}).keys())
                and (run.get("status") != "complete" or run["completed"].keys() == run["targets"].keys()),
                "Contradictory completion status in run manifest")
        for entry in sorted(out.iterdir()):
            name = entry.name
            if name.endswith(".tmp") or name == "run_manifest.json" or name in run["completed"]:
                continue
            # A disconnect between save_result() and write_run() leaves a checked receipt with no run row.
            require(name in pins and (entry / ".done.json").is_file(), "Unexpected or missing run files")
            row = checkpoint(out, name, run["targets"][name], run["git_sha"])
            check_match(name, pins[name], row["inputs"])
            orphans[name] = row
    else:
        require(not run.get("blocked") and run.get("status", "complete") == "complete"
                and run["targets"] and run["targets"].keys() == run["completed"].keys(), "Incomplete bake")
    saved = run["completed"].keys() | orphans.keys()
    require(saved, "Nothing saved to verify")
    missing = [name for name in run["targets"] if name not in saved]
    require({p.name for p in out.iterdir() if not p.name.endswith(".tmp")} ==
            saved | {"run_manifest.json"}, "Unexpected or missing run files")
    require(run["gpu"] == sorted({r["gpu"] for r in run["completed"].values()}), "Wrong GPU list")
    for name, code in run["targets"].items():
        if name in orphans:
            row = orphans[name]
            print("PASS", name, code, len(row["sha256"]), "files", row["gpu"],
                  "(receipt only: run row lost in a disconnect; a same-pin resume records it)")
        elif name not in missing:
            row = checkpoint(out, name, code, run["git_sha"])
            require(row == run["completed"][name], f"Run and checkpoint disagree for {name}")
            print("PASS", name, code, len(row["sha256"]), "files", row["gpu"])
    if missing or orphans:
        print("PARTIAL", len(saved), "of", len(run["targets"]), "verified at", run["git_sha"], VERSION, out)
    if missing:
        print("NOT BAKED", ", ".join(missing))
    if not missing and not orphans:
        print("PASS", len(run["targets"]), "verified at", run["git_sha"], VERSION, out)


def check_inputs(name, inputs):
    if name != "station":
        ref = reference(inputs, name)
        if ref is None:
            return "build sheet hull (no TRELLIS needed)", None
        return ref.name, [ref]
    production = (KIT / "production.py").read_text(encoding="utf-8")
    outpost = (KIT / "outpost_production.py").read_text(encoding="utf-8")
    checker = (KIT / "production_check.py").read_text(encoding="utf-8")
    require(re.search(r"^RES\s*=\s*2048\s*$", production, re.M), "Station needs RES = 2048")
    require("--t2-glb" in outpost and "--outpost" in checker and "identical_albedos" in checker
            and "glb_sha256" in checker,
            "Pin main after PR #3684 for the neutral station and 18-material checker")
    cruiser = inputs / CRUISER
    return ("fresh 2048px GPU coupons -> station_T2.glb -> station_outpost.glb",
            [cruiser / f for f in glb_files(cruiser, CRUISER)])


def fingerprint(name, inputs, expected=None):
    try:
        status, paths = check_inputs(name, inputs)
        current = sheet_fingerprint(name) if paths is None else {p.name: digest(p) for p in paths}
    except ERRORS as exc:
        if expected is not None:
            raise ValueError(f"Cannot read pinned inputs for {name}: {exc}") from exc
        raise
    if expected is not None:
        check_match(name, expected, current)
    return status, current


def plan(out, pin, targets, inputs, bake_res=None, purpose="review"):
    manifest = safe_file(out, "run_manifest.json")
    completed, pins = {}, {}
    if manifest.exists():
        old = read(manifest)
        require(old["git_sha"] == pin and old["targets"] == targets and old["schema"] == 1
                and old["blender"] == VERSION,
                "Use a new run folder for a different pin or selection")
        require(old.get("purpose", "review") == purpose, "Run purpose changed, use a new run name")
        require(("bake_res_override" in old) == (bake_res is not None) and old.get("bake_res_override") == bake_res,
                "Bake resolution override changed, use a new run name")
        completed = old["completed"]
        pins = pinned_inputs(old)
        require(completed.keys() <= targets.keys(), "Unknown completed target in run manifest")
        require(old["gpu"] == sorted({r["gpu"] for r in completed.values()}), "Wrong GPU list")
        require(not (completed.keys() & old.get("blocked", {}).keys())
                and (old.get("status") != "complete" or completed.keys() == targets.keys()),
                "Contradictory completion status in run manifest")
    elif out.exists():
        require(not any(out.iterdir()), "Choose an empty run folder or restore the missing run manifest")
    done, blocked = {}, {}
    print("Pin", pin, "Purpose", purpose, "Output", out)
    for name, code in targets.items():
        folder = safe_file(out, name)
        row, detail = None, ""
        if (folder / ".done.json").exists():
            try:
                row = receipt(folder)
            except json.JSONDecodeError as exc:
                detail = f" (invalid checkpoint: {exc})"
            else:
                # Only a missing manifest entry can be an interrupted commit.
                require(name not in completed or completed[name] == row,
                        f"Run and checkpoint disagree for {name}")
        try:
            status, current = fingerprint(name, inputs, pins.get(name))
        except ERRORS as exc:
            if name in pins or row is not None:
                raise
            blocked[name] = str(exc)
            print("TODO", name, code, "BLOCKED", exc, flush=True)
            continue
        pins[name] = current
        if row is not None:
            check_match(name, current, row["inputs"])
            try:
                check_record(folder, row, name, code, pin)
            except ERRORS as exc:
                detail = f" (invalid checkpoint: {exc})"
            else:
                done[name] = row
                print("DONE", name, code, flush=True)
                continue
        print("TODO", name, code, status + detail, flush=True)
    print(f"{len(targets)} selected, {len(done)} complete, {len(targets)-len(done)} remaining, "
          f"{len(blocked)} blocked", flush=True)
    return done, blocked, pins


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT, text=True).strip()


def hardware():
    require(sys.platform == "linux" and Path("/content/drive/MyDrive").is_dir(),
            "Run bakes in Colab with Drive mounted")
    exe = os.environ.get("BLENDER", "blender")
    version = subprocess.check_output([exe, "--version"], text=True).splitlines()[0].strip()
    require(version.removesuffix(" LTS") == VERSION, f"Expected {VERSION}, got {version}")
    gpu = subprocess.check_output(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], text=True).strip()
    require(gpu, "No NVIDIA GPU")
    probe = (f"import bpy,sys; sys.path.insert(0,{str(R)!r}); "
             "from cycles_devices import configure_cycles_device; "
             "backend=configure_cycles_device(bpy.context.scene); "
             "sys.exit(0 if backend in ('OPTIX','CUDA') else 1)")
    proc = subprocess.run([exe, "-b", "--factory-startup", "--python-exit-code", "1", "--python-expr", probe],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if proc.stdout:
        print(proc.stdout, end="", flush=True)
    proc.check_returncode()
    if "Cycles device: CUDA " in (proc.stdout or ""):
        print("WARNING: Cycles fell back to CUDA (expected OPTIX)", flush=True)
    return gpu


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--faction", choices=("all", *FACTIONS, "station"), help="Defaults to all ships")
    parser.add_argument("--ships", help="Comma-separated recipe IDs or game codes")
    parser.add_argument("--purpose", choices=("review", "final"),
                        help="Defaults to review for bakes. With --verify, check the saved purpose if supplied.")
    parser.add_argument("--bake-res", type=int, choices=(1024, 2048, 4096, 8192, 16384),
                        help="One-off map size for named ships. Pictures only, never publish.")
    parser.add_argument("--pin", type=str.lower)
    parser.add_argument("--strict", action="store_true",
                        help="Require every selected input. Verification requires --pin and exact targets.")
    parser.add_argument("--out-dir", type=Path)
    parser.add_argument("--inputs", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--verify", action="store_true")
    mode.add_argument("--prepare-inputs", action="store_true")
    parser.add_argument("--partial", action="store_true",
                        help="With --verify: check every saved ship of a stopped batch and list the ones not baked")
    args = parser.parse_args()
    require(args.verify or not args.partial, "--partial only goes with --verify")
    if args.bake_res is not None:
        require(not args.strict, "--bake-res cannot be used with --strict")
        require(args.ships and args.ships.strip(), "--bake-res requires named ships in --ships")
        require(not args.prepare_inputs, "--bake-res cannot be used with --prepare-inputs")
    faction = args.faction or "all"
    if args.prepare_inputs:
        prepare_inputs(Path.home() / "Downloads/voidsworn_inputs", args.strict)
        return
    inputs = args.inputs or DRIVE / "voidsworn_inputs"
    if args.verify:
        if args.strict:
            require(re.fullmatch("[0-9a-f]{40}", args.pin or ""), "Strict verification needs a full --pin")
        if not args.out_dir:
            path = input("Paste the extracted run folder path and press Enter: ").strip().strip('"')
            require(path, "Choose the downloaded run folder")
            args.out_dir = Path(path)
        check_targets = args.pin or args.ships or args.faction
        verify(args.out_dir.resolve(), args.pin,
               select(faction, args.ships) if check_targets else None,
               inputs if args.inputs or DRIVE.exists() else None, args.partial, args.bake_res, args.purpose)
        return
    head = git("rev-parse", "HEAD")
    pin = args.pin or (head if args.dry_run else "")
    require(re.fullmatch("[0-9a-f]{40}", pin) and pin == head, "Pass --pin matching the full checkout SHA")
    targets = select(faction, args.ships)
    if faction != "station":
        print(f"Validated {len(targets)} selected recipes with their design sheets, concepts and paint stacks")
    out = (args.out_dir or DRIVE / "voidsworn_bakes" / f"{pin[:12]}-{faction}").resolve()
    inputs = inputs.resolve()
    if faction == "station":
        print("Fresh station_T2 at 2048px, then station_outpost --t2-glb, production_check.py --outpost")
    if args.dry_run and args.bake_res is not None:
        resolution_notice(args.bake_res)
    purpose = args.purpose or "review"
    done, blocked, pins = plan(out, pin, targets, inputs, args.bake_res, purpose)
    if args.strict and blocked:
        raise ValueError(f"Blocked targets: {', '.join(blocked)}. Restore inputs before baking.")
    if args.dry_run:
        return
    require(out.parent == (DRIVE / "voidsworn_bakes").resolve(),
            "Use a run folder under MyDrive/voidsworn_bakes")
    require(not git("status", "--porcelain"), "Use a clean pinned checkout")
    write_run(out, pin, targets, done, pins, blocked, args.bake_res, purpose)
    gpu = hardware() if targets.keys() - done.keys() - blocked.keys() else None
    for name, code in targets.items():
        if name in done or name in blocked:
            continue
        print(f"[{len(done)+1}/{len(targets)}] {name} ({code}) on {gpu}", flush=True)
        with tempfile.TemporaryDirectory(prefix="voidsworn-", dir=SCRATCH) as scratch:
            files, refs = build(name, code, inputs, Path(scratch), pins[name], args.bake_res)
            check_match(name, pins[name], refs)
            done[name] = save_result(out, name, code, pin, gpu, files, refs)
            write_run(out, pin, targets, done, pins, blocked, args.bake_res, purpose)
        print("Saved and verified", name, flush=True)
    require(not blocked, f"Incomplete bake: {len(done)}/{len(targets)} complete, blocked: {', '.join(blocked)}")
    verify(out, pin, targets, inputs, bake_res=args.bake_res, purpose=purpose)


if __name__ == "__main__":
    try:
        main()
    except (*ERRORS, subprocess.CalledProcessError) as exc:
        sys.exit(f"FAIL {exc}")
