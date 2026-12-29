# Issue 4007. Publish a verified Colab Station run, never launch Godot in build\godot.
# Issue 4009. gen/manifest.json joins the same transaction: the ships.station_T2 and ships.station_outpost rows get the
# exact build_assets.gd source_stamp of the installed glbs, every other key stays as it was, and opus_job_head.ps1
# shipcheck must pass on the installed tree. -SyncManifestOnly repairs only those two rows for Station files already
# installed in BuildRoot (no run folder, pin or approval), with its own backup and UNDO_station_manifest.bat.
[CmdletBinding(DefaultParameterSetName = 'Publish')]
param(
  [Parameter(ParameterSetName = 'Publish', Position = 0, Mandatory = $true)][string]$RunDir,
  [Parameter(ParameterSetName = 'Publish', Mandatory = $true)][ValidatePattern('^[0-9a-f]{40}$')][string]$Pin,
  [Parameter(ParameterSetName = 'Publish')][ValidatePattern('^[1-9][0-9]*$')][string]$ApprovalComment,
  [Parameter(ParameterSetName = 'Publish')][ValidateSet('3245')][string]$ApprovalIssue = '3245',
  [Parameter(ParameterSetName = 'Sync', Mandatory = $true)][switch]$SyncManifestOnly,
  [string]$BuildRoot,
  [Parameter(ParameterSetName = 'Publish')][string]$RepoMirror,
  [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$sync = $PSCmdlet.ParameterSetName -eq 'Sync'
if (!$BuildRoot) { $BuildRoot = Join-Path $pc 'build\godot' }
if (!$RepoMirror) { $RepoMirror = Join-Path $pc 'repo-mirror.git' }
if (!$OutDir) { $OutDir = Join-Path $pc ('publish\' + $(if ($sync) { 'station_manifest_' } else { 'station_' }) + $stamp) }
$approval = if ($ApprovalComment) { $ApprovalComment } else { 'search' }
if (!$env:GH_CONFIG_DIR) { $env:GH_CONFIG_DIR = Join-Path $env:APPDATA 'GitHub CLI' }
$python = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'
$head = Join-Path $PSScriptRoot 'opus_job_head.ps1'

# Keep the restore code beside each backup, independent of tools_live refreshes.
$transaction = @'
import hashlib
import json
import msvcrt
import os
from pathlib import Path
import re
import shutil
import struct
import sys
import tempfile

TARGETS = ("assets/ships/station_T2/station_T2.glb", "assets/ships/station_outpost/station_outpost.glb",
           "gen/ships/station_T2.scn", "gen/ships/station_outpost.scn", "gen/ships/station_T2_debris.scn")
MANIFEST = "gen/manifest.json"
FILES = TARGETS + (MANIFEST,)
STATIONS = ("station_T2", "station_outpost")
GEN_VERSION = 3


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    try:
        with path.open("rb") as stream:
            return hashlib.file_digest(stream, "sha256").hexdigest()
    except FileNotFoundError:
        return None


def plain(path):
    require(path.resolve() == path and not path.is_symlink() and not path.is_junction(), f"Linked path: {path}")
    return path


def idle(pc):
    for queue in ("queue", "queue_b"):
        running = pc / queue / "running"
        if not running.exists() and queue == "queue_b":
            continue
        for job in running.iterdir():
            if job.suffix.lower() != ".bat":
                continue
            if (queue == "queue" and os.environ.get("PC_GPU_QUEUE_TOKEN")
                    and job == Path(os.environ.get("PC_GPU_QUEUE_BAT", ""))
                    and sha(job) == os.environ.get("PC_GPU_QUEUE_BATCH_SHA")):
                continue
            raise ValueError(f"Active queue job: {job}")
    for claim in pc.iterdir():
        if re.fullmatch(r"gpu_(slot_\d+|solo|timing_window)", claim.name, re.I):
            require(not claim.read_bytes().strip(), f"Active GPU claim: {claim}")


def snapshot(root, names=FILES):
    return {name: sha(plain(root / name)) for name in names}


def copy_checked(source, dest, expected):
    # Keep the source write time: the manifest stamp names it, and a same-volume rename keeps it too.
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, dest)
    times = source.stat()
    os.utime(dest, ns=(times.st_atime_ns, times.st_mtime_ns))
    require(sha(dest) == expected, f"SHA-256 mismatch: {dest}")


def glb_json(path):
    # The first (JSON) chunk only, as build_assets.gd _glb_json reads it.
    with path.open("rb") as stream:
        head = stream.read(20)
        require(len(head) == 20, f"Bad GLB header: {path}")
        magic, version, _, size, kind = struct.unpack("<4sIII4s", head)
        require(magic == b"glTF" and version == 2 and kind == b"JSON" and size <= path.stat().st_size - 20,
                f"Bad GLB header: {path}")
        doc = json.loads(stream.read(size).decode("utf-8"))
    require(isinstance(doc, dict), f"Bad GLB JSON chunk: {path}")
    return doc


def station_row(glb, code, timed=None):
    # build_assets.gd source_stamp for a ship whose only source is <code>.glb with embedded maps.
    # timed names the file whose write time the installed glb will carry, when that is not glb itself.
    timed = timed or glb
    for folder in {glb.parent, timed.parent}:
        for extra in ("_damage", "_wreck"):
            require(not (folder / f"{code}{extra}.glb").exists(), f"{code}{extra}.glb would change the {code} stamp")
    external = [image.get("uri") for image in glb_json(plain(glb)).get("images", [])
                if not isinstance(image, dict) or image.get("uri") not in (None, "")
                and not str(image.get("uri")).startswith("data:")]
    require(not external, f"{code}.glb has external image URIs {external}; publish embedded maps only")
    size = glb.stat().st_size
    require(size, f"Empty {code}.glb")
    src = json.dumps({code + ".glb": [int(timed.stat().st_mtime), size, sha(glb)]}, separators=(",", ":"))
    return {"mirror": False, "res": f"res://gen/ships/{code}.scn", "src": src, "v": GEN_VERSION}


def glb_name(code):
    return f"assets/ships/{code}/{code}.glb"


def manifest_doc(data):
    doc = json.loads(data.decode("utf-8"))
    require(isinstance(doc, dict) and isinstance(doc.get("ships"), dict), f"{MANIFEST} has no ships table")
    return doc


def check_manifest(old, new, rows):
    # Only the Station rows may differ; every other key and ship row must read back unchanged.
    before, after = manifest_doc(old), manifest_doc(new)
    canon = lambda value: json.dumps(value, sort_keys=True, ensure_ascii=False)
    require(set(before) == set(after) and all(canon(before[key]) == canon(after[key]) for key in before
                                              if key != "ships"), f"{MANIFEST} changed outside its ships table")
    others = set(before["ships"]) - set(rows)
    require(set(after["ships"]) == others | set(rows)
            and all(canon(before["ships"][code]) == canon(after["ships"][code]) for code in others),
            f"{MANIFEST} changed another ship row")
    require(all(canon(after["ships"][code]) == canon(row) for code, row in rows.items()),
            f"{MANIFEST} Station rows did not read back")


def station_manifest(old, rows):
    # Written as Godot's JSON.stringify(manifest, "  ") writes it: sorted keys, two-space indent.
    doc = manifest_doc(old)
    doc["ships"].update(rows)
    new = json.dumps(doc, indent=2, sort_keys=True, ensure_ascii=False).encode("utf-8")
    check_manifest(old, new, rows)
    return new


def verify_live(game, old):
    # Exact stamp readback: the rows in the installed manifest are the stamps of the installed glbs.
    rows = {code: station_row(game / glb_name(code), code) for code in STATIONS}
    check_manifest(old, (game / MANIFEST).read_bytes(), rows)


def replace_set(pc, game, source, before, after, backup, finish):
    # Stage on the destination volume. Each rename is atomic. Keep displaced bytes
    # until every readback and the final options check succeed, including on undo.
    names = tuple(before)
    require(set(after) == set(names), "Station file lists differ")
    require(snapshot(game, names) == before, "Installed Station changed since the recorded snapshot")
    changing = [name for name in names if before[name] != after[name]]
    with tempfile.TemporaryDirectory(dir=backup) as temp:
        stage = Path(temp)
        for index, name in enumerate(names):
            if name not in changing:
                continue
            if after[name] is not None:
                copy_checked(plain(source / name), stage / name, after[name])
            if before[name] is not None:
                copy_checked(game / name, stage / str(index), before[name])
        idle(pc)
        changed = []
        try:
            for index, name in enumerate(names):
                if name not in changing:
                    continue
                dest = game / name
                require(sha(plain(dest)) == before[name], f"Station changed during install: {name}")
                dest.parent.mkdir(parents=True, exist_ok=True)
                if after[name] is None:
                    dest.unlink()
                else:
                    os.replace(stage / name, dest)
                changed.append((name, stage / str(index)))
            require(snapshot(game, names) == after, "Installed Station SHA-256 readback failed")
            idle(pc)
            finish()
        except BaseException:
            for name, saved in reversed(changed):
                if before[name] is None:
                    (game / name).unlink()
                else:
                    os.replace(saved, game / name)
            require(snapshot(game, names) == before, f"Rollback failed, see {backup}")
            raise


def install_lock(game):
    # Same byte and nonblocking lock as manifest_merge.project_lock.
    lock = plain(game / ".stage7.lock").open("a+b")
    lock.seek(0)
    msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    return lock


if __name__ == "__main__":
    backup = plain(Path(__file__).absolute().parent)
    game = backup.parent.parent
    record = json.loads((backup / "station.json").read_bytes())
    require(backup.parent.name == "_replaced" and str(game) == record["game"], "Moved backup")
    label = {"station": "Station", "station_manifest": "Station manifest"}[record.get("kind", "station")]
    pc = Path(record["pc"])
    before, after = record["before"], record["after"]
    idle(pc)
    with install_lock(game):
        require(all(sha(plain(backup / name)) == before[name] for name in before
                    if before[name] is not None and before[name] != after[name]), f"{label} backup changed")
        replace_set(pc, game, backup, after, before, backup, lambda: None)
    print(f"{label} undo PASS")
'@

$publisher = @'
import os
from pathlib import Path
import sys
import json
import re
import shutil
import subprocess
import tempfile
import zipfile

helpers = Path(__file__).parent
sys.path.insert(0, str(helpers))
from restore import (FILES, MANIFEST, STATIONS, TARGETS, copy_checked, glb_name, idle, install_lock, plain,
                     replace_set, require, sha, snapshot, station_manifest, station_row, verify_live)

API = "repos/rcbailey12/voidsworn/issues"
KIT = "tools/blender/kits/hegemony_station"
base_env = dict(os.environ)


def approval(issue, comment, bake):
    args = (["--paginate", "--slurp", f"{API}/{issue}/comments?per_page=100"] if comment == "search"
            else [f"{API}/comments/{comment}"])
    gh = shutil.which("gh")
    require(gh, "Missing GitHub CLI")
    data = json.loads(subprocess.check_output([gh, "api", *args], timeout=90))
    rows = (row for page in data for row in page) if comment == "search" else [data]
    for row in rows:
        url = f"https://github.com/rcbailey12/voidsworn/issues/{issue}#issuecomment-{row['id']}"
        if ((row.get("user") or {}).get("login") != "rcbailey12" or row["html_url"] != url
                or comment != "search" and str(row["id"]) != comment):
            continue
        for line in row["body"].splitlines():
            match = re.fullmatch(r"Ryan R547 OK ([0-9a-f]{8,40}) (\w+(?:, *\w+)*)", line.strip())
            if match and bake.startswith(match[1]) and set(map(str.strip, match[2].split(","))) == {
                    "station_T2", "station_outpost", "station_T2_debris"}:
                return url
    raise ValueError(f"No Ryan R547 OK on #{issue} for all three Station assets at {bake}")


def archive(git, root, commit, *paths):
    bundle = root.parent / "pin.zip"
    subprocess.run([*git, "archive", "--format=zip", "--output", bundle, commit, *paths], check=True)
    with zipfile.ZipFile(bundle) as files:
        files.extractall(root)
    bundle.unlink()


def overlay(game, fleet):
    # As in copy_fleet, preserve archived files except the two installed manifests.
    # Also exclude stray scripts under gen, before they can enter the private project.
    def skip(folder, names):
        rel = Path(folder).relative_to(game)
        excluded = []
        for name in names:
            path = rel / name
            item = game / path
            require(not item.is_symlink() and not item.is_junction(), f"Linked fleet input: {item}")
            if (name.lower().endswith((".gd", ".gd.uid", ".gdc", ".cs", ".gdextension", ".py"))
                    or name.lower() == "test"
                    or ((fleet / path).exists() and not item.is_dir()
                        and path not in (Path("gen/manifest.json"), Path("assets/ships/manifest.json")))):
                excluded.append(name)
        return excluded

    for folder in ("gen", "assets/ships"):
        # A live file's Windows read-only bit must not prevent a private rebuild.
        shutil.copytree(plain(game / folder), fleet / folder, dirs_exist_ok=True,
                        ignore=skip, copy_function=shutil.copyfile)


def build(work, run, pin, mirror, issue, comment):
    import review
    bake = review.read(run / "run_manifest.json")["git_sha"]
    require(re.fullmatch("[0-9a-f]{40}", bake), "Invalid bake pin")
    git = ["git", "--git-dir", mirror]
    for ancestor, tip in ((pin, "refs/heads/main"), (bake, pin)):
        subprocess.run([*git, "merge-base", "--is-ancestor", ancestor, tip], check=True)
    root = work / "pin"
    verifier = "tools/colab/colab_bake_runner.py"
    os.environ["VOIDSWORN_REPO"] = str(root)
    archive(git, root, bake, verifier)
    plan = review.verified_plan(root / verifier, run, "station", None, bake, pin)
    hashes = plan["station"]
    for code, expected in hashes.items():
        require(review.digest(run / "station" / (code + ".glb")) == expected, f"Bad {code} SHA-256")
    approved = approval(issue, comment, bake)
    report(f"Bake {bake}\nRuntime {pin}\nApproval {approved}")
    archive(git, root, pin, "godot", KIT, "tools/recipe/gltf_frame_clean.py", "tools/recipe/destruct_v2.py")
    fleet = root / "godot"
    kit = root / KIT
    review.digest(fleet / "assets/ships/a4_props.gd")
    version = (pc / "tools_live/current.txt").read_text().strip()
    require(re.fullmatch("[0-9a-f]{12}", version), "Invalid tools_live version")
    watchdog = pc / "tools_live" / version / "pc/tmo.bat"
    godot, blender = [(pc / f"{tool}_path.txt").read_text().splitlines()[0].strip()
                       for tool in ("godot", "blender")]
    require(all(Path(tool).is_absolute() and Path(tool).is_file() for tool in (godot, blender, watchdog)),
            "Missing Godot, Blender or watchdog")
    os.environ.update(TMO_OWN_COPY="1", PC_GPU_MODE="none", PC_REAL_PROFILE="", VS_1767_OLD="",
                      PC_GPU_ISSUE="4007", TMO_STEP_OUT=str(output))

    def step(tool, args, log, marker):
        idle(pc)
        env = dict(os.environ, TMO_GODOT_PROOF="1" if tool == godot else "", TMO_STEP=log)
        with (output / log).open("xb") as stream:
            subprocess.run([watchdog, "1800", tool, *args], cwd=work, env=env, check=True,
                           stdout=stream, stderr=subprocess.STDOUT)
        text = review.check_log(output / log)
        require(not re.search("script error|parse error|error:", text, re.I) and marker in text,
                f"Failed check or missing {marker}, see {log}")

    headless = ["--headless", "--path", fleet]
    checked = {}

    def check(script, args, log, marker):
        step(godot, [*headless, "--script", script, "--", *args], log, marker)
        if log in ("station_T2_readback.txt", "station_outpost_readback.txt"):
            name = "gen/ships/" + log.split("_readback")[0] + ".scn"
            checked[name] = review.digest(fleet / name)

    step(godot, [*headless, "--import"], "import.txt", "")
    overlay(game, fleet)
    review.install_station(run, fleet, output, hashes, check)
    checked.update({name: hashes[Path(name).stem] for name in TARGETS[:2]})

    debris = work / "debris"
    debris.mkdir()
    generator = kit / "debris.py"
    generator_hash = review.digest(generator)
    t2 = fleet / TARGETS[0]
    require(review.digest(t2) == hashes["station_T2"], "T2 changed before debris build")
    step(blender, ["--background", "--factory-startup", "--python-exit-code", "1", "--python", generator,
                   "--", "--station", t2, "--out", debris], "blender.txt", "T2 DEBRIS BUILT")
    manifest = review.read(debris / "debris_manifest.json")
    require(manifest["generator_sha256"] == generator_hash == review.digest(generator)
            and manifest["material_source_sha256"] == hashes["station_T2"] == review.digest(t2),
            "Debris manifest hash mismatch")
    require(manifest.get("frame_clean") is True, "Debris was not frame cleaned")
    glb = debris / "station_T2_debris.glb"
    glb_hash = review.digest(glb)
    sys.path.insert(0, str(root / "tools/colab"))
    from colab_bake_runner import glb_doc
    materials = glb_doc(glb)["materials"]
    require(manifest["palette"] == "neutral" and materials and all(
        m["name"].startswith("T2_debris_neutral_") and m["extras"]["station_look"] == "neutral"
        for m in materials), "Expected neutral debris material names and station_look tags")
    scene = fleet / TARGETS[-1]
    scene.unlink(missing_ok=True)
    check(kit / "debris_install.gd", [glb], "debris_install.txt", "T2 DEBRIS CACHE INSTALLED")
    checked[TARGETS[-1]] = review.digest(scene)
    proof = debris / "debris_check.json"
    check(kit / "debris_check.gd", [proof], "debris_check.txt", "T2 DEBRIS CHECK PASS")
    require(review.read(proof)["pass"] is True and review.digest(glb) == glb_hash
            and snapshot(fleet, TARGETS) == checked, "Private Station files changed during readback")
    return fleet, {name: checked[name] for name in TARGETS}


def save_backup(before, after, kind):
    replaced = plain(game / "_replaced")
    replaced.mkdir(exist_ok=True)
    if not plain(replaced / ".gdignore").exists():
        (replaced / ".gdignore").touch(exist_ok=False)
    backup = replaced / (kind + "_" + stamp)
    backup.mkdir()
    for name, expected in before.items():
        if expected is not None and expected != after[name]:
            copy_checked(game / name, backup / name, expected)
    record = dict(game=str(game), pc=str(pc), kind=kind, before=before, after=after)
    (backup / "station.json").write_text(json.dumps(record, indent=2))
    restore = helpers / "restore.py"
    copy_checked(restore, backup / "restore.py", sha(restore))
    undo = backup / f"UNDO_{kind}.bat"
    label = "Station manifest" if kind == "station_manifest" else "Station"
    undo.write_text('@echo off\nsetlocal EnableExtensions DisableDelayedExpansion\n'
                    '"%LOCALAPPDATA%\\Programs\\Python\\Python312\\python.exe" -I -B "%~dp0restore.py"\n'
                    f'if errorlevel 1 goto failed\nexit /b 0\n:failed\necho {label} undo FAILED\nexit /b 1\n',
                    encoding="ascii", newline="\r\n")
    report(f"Backup {backup}\nUndo {undo}")
    return backup


def report(line):
    with result.open("a", encoding="utf-8") as stream:
        print(line, file=stream)
    print(line, flush=True)


def options():
    return {name: sha(profile / name) for name in ("battle_opts.json", "board_look.cfg")}


def verify_options():
    require(options() == original, "Ryan's real options changed")


def manifest_finish(old, after):
    def finish():
        verify_options()
        verify_live(game, old)
        report("Station manifest rows read back: " + ", ".join(STATIONS))
        for name in after:
            report(f"SHA-256 {after[name]}  {name}")
    return finish


def shipcheck():
    # The same check every opus_job_head job runs after its ships copy, on the installed tree itself. It runs after the
    # commit: the Station rows already read back exactly inside the transaction, so a failure here names another ship.
    # The job then ends FAILED and keeps the install; the backup and its UNDO are printed above.
    log = output / "shipcheck.txt"
    shell = Path(base_env.get("SystemRoot", r"C:\Windows")) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    with log.open("xb") as stream:
        code = subprocess.run([shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", head,
                               "shipcheck", str(game.parent), str(output / "shipcheck_identity.txt"),
                               " ".join(STATIONS)], env=base_env, stdout=stream, stderr=subprocess.STDOUT,
                              timeout=900).returncode
    text = log.read_text(encoding="utf-8", errors="replace")
    for line in text.splitlines():
        if line.strip():
            report("shipcheck: " + line.strip())
    require(code == 0 and "ships match their cache" in text, f"shipcheck failed after install, see {log}")


def publish():
    require((game / "project.godot").is_file(), f"Missing game project: {game}")
    idle(pc)
    before = snapshot(game)
    require(before[MANIFEST], f"Missing {MANIFEST}: {game}")
    with tempfile.TemporaryDirectory(prefix="station-", dir=helpers) as folder:
        work = Path(folder)
        for key, path in (("APPDATA", work / "Roaming"), ("LOCALAPPDATA", work / "Local")):
            path.mkdir()
            os.environ[key] = str(path)
        os.environ.update(TEMP=folder, TMP=folder, TMPDIR=folder)
        fleet, after = build(work, Path(run).resolve(strict=True), pin, mirror, issue, comment)
        verify_options()
        idle(pc)
        with install_lock(game):
            require(snapshot(game) == before, "Station changed during the private build")
            old = (game / MANIFEST).read_bytes()
            require(sha(game / MANIFEST) == before[MANIFEST], f"{MANIFEST} changed while reading")
            # A replaced glb carries its private copy's write time (copy_checked); a kept one keeps its own.
            rows = {code: station_row(fleet / glb_name(code), code,
                                      game / glb_name(code) if after[glb_name(code)] == before[glb_name(code)]
                                      else None) for code in STATIONS}
            source = plain(fleet / MANIFEST)
            source.unlink(missing_ok=True)
            source.write_bytes(station_manifest(old, rows))
            after[MANIFEST] = sha(source)
            backup = save_backup(before, after, "station")
            replace_set(pc, game, fleet, before, after, backup, manifest_finish(old, after))
    shipcheck()


def sync():
    require((game / "project.godot").is_file(), f"Missing game project: {game}")
    idle(pc)
    with install_lock(game):
        for name in FILES:
            item = plain(game / name)
            require(item.is_file() and item.stat().st_size, f"Missing or empty live Station file: {name}")
        before = snapshot(game)
        old = (game / MANIFEST).read_bytes()
        require(sha(game / MANIFEST) == before[MANIFEST], f"{MANIFEST} changed while reading")
        rows = {code: station_row(game / glb_name(code), code) for code in STATIONS}
        new = station_manifest(old, rows)
        if json.loads(new) == json.loads(old):
            report(f"Station rows in {MANIFEST} already match the installed glbs; nothing replaced")
        else:
            with tempfile.TemporaryDirectory(prefix="manifest-", dir=helpers) as folder:
                staged = Path(folder).resolve()
                source = staged / MANIFEST
                source.parent.mkdir(parents=True)
                source.write_bytes(new)
                after = dict(before, **{MANIFEST: sha(source)})
                backup = save_backup(before, after, "station_manifest")
                replace_set(pc, game, staged, before, after, backup, manifest_finish(old, after))
    shipcheck()


mode = sys.argv[1]
if mode == "publish":
    _, _, pc, run, pin, issue, comment, game, mirror, output, stamp, head = sys.argv
else:
    require(mode == "sync", f"Unknown mode {mode}")
    _, _, pc, game, output, stamp, head = sys.argv
    run = None
pc = Path(pc).resolve(strict=True)
game = plain(Path(game).absolute())
# shipcheck reads <repo>\godot\gen\manifest.json, so the game folder must be named godot, as build\godot is.
require(game.name.lower() == "godot", f"BuildRoot must be a folder named godot: {game}")
require(Path(head).is_file(), f"Missing {head}")
output = Path(output).resolve()
require(not output.is_relative_to(game) and (run is None or not output.is_relative_to(Path(run).resolve())),
        "Output must be outside the game and run")
output.mkdir(parents=True, exist_ok=True)
result = output / "result.txt"
result.touch(exist_ok=False)
profile = Path(os.environ["APPDATA"]) / "Godot/app_userdata/Voidsworn"
try:
    original = options()
    report(f"Options before {original}")
    try:
        publish() if mode == "publish" else sync()
    finally:
        report(f"Options after {options()}")
        verify_options()
    report("Ryan's real options unchanged")
    report("all done PASS")
except Exception as exc:
    report(f"all done FAILED: {exc}")
    raise
'@

$parent = (Get-Item -LiteralPath $env:TEMP).FullName
$helpers = Join-Path $parent ('station-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
$status = 1
try {
  $null = New-Item -ItemType Directory -Path $helpers
  $script = Join-Path $helpers 'publish.py'
  [IO.File]::WriteAllText($script, $publisher)
  [IO.File]::WriteAllText((Join-Path $helpers 'restore.py'), $transaction)
  if ($sync) {
    & $python -I -B $script sync $pc $BuildRoot $OutDir $stamp $head
  } else {
    # Use the same Colab verifier and install_station implementation as the bench.
    . (Join-Path $PSScriptRoot 'colab_review_bench.ps1')
    [IO.File]::WriteAllText((Join-Path $helpers 'review.py'), $reviewPython)
    & $python -I -B $script publish $pc $RunDir $Pin.ToLowerInvariant() $ApprovalIssue $approval $BuildRoot $RepoMirror $OutDir $stamp $head
  }
  $status = $LASTEXITCODE
} finally {
  # Never let cleanup hide an earlier error.
  if ($helpers -and (Test-Path -LiteralPath $helpers)) {
    $owned = Get-Item -LiteralPath $helpers -Force -ErrorAction SilentlyContinue
    if ($owned -and $owned.FullName -ieq $helpers -and !($owned.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      Remove-Item -LiteralPath $owned.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}
exit $status
