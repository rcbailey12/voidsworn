# Issue 4007. Publish a verified Colab Station run, never launch Godot in build\godot.
param(
  [Parameter(Position=0, Mandatory=$true)][string]$RunDir,
  [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{40}$')][string]$Pin,
  [ValidatePattern('^[1-9][0-9]*$')][string]$ApprovalComment,
  [ValidateSet('3245')][string]$ApprovalIssue = '3245',
  [string]$BuildRoot,
  [string]$RepoMirror,
  [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
if (!$BuildRoot) { $BuildRoot = Join-Path $pc 'build\godot' }
if (!$RepoMirror) { $RepoMirror = Join-Path $pc 'repo-mirror.git' }
if (!$OutDir) { $OutDir = Join-Path $pc "publish\station_$stamp" }
$approval = if ($ApprovalComment) { $ApprovalComment } else { 'search' }
if (!$env:GH_CONFIG_DIR) { $env:GH_CONFIG_DIR = Join-Path $env:APPDATA 'GitHub CLI' }
$python = Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'

# Keep the restore code beside each backup, independent of tools_live refreshes.
$transaction = @'
import hashlib
import json
import msvcrt
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

TARGETS = ("assets/ships/station_T2/station_T2.glb", "assets/ships/station_outpost/station_outpost.glb",
           "gen/ships/station_T2.scn", "gen/ships/station_outpost.scn", "gen/ships/station_T2_debris.scn")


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


def snapshot(root):
    return {name: sha(plain(root / name)) for name in TARGETS}


def copy_checked(source, dest, expected):
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, dest)
    require(sha(dest) == expected, f"SHA-256 mismatch: {dest}")


def replace_set(pc, game, source, before, after, backup, finish):
    # Stage on the destination volume. Each rename is atomic. Keep displaced bytes
    # until all five readbacks and the final options check succeed, including on undo.
    require(snapshot(game) == before, "Installed Station changed since the recorded snapshot")
    with tempfile.TemporaryDirectory(dir=backup) as temp:
        stage = Path(temp)
        for index, name in enumerate(TARGETS):
            if after[name] is not None:
                copy_checked(plain(source / name), stage / name, after[name])
            if before[name] is not None:
                copy_checked(game / name, stage / str(index), before[name])
        idle(pc)
        changed = []
        try:
            for index, name in enumerate(TARGETS):
                dest = game / name
                if before[name] == after[name]:
                    continue
                require(sha(plain(dest)) == before[name], f"Station changed during install: {name}")
                dest.parent.mkdir(parents=True, exist_ok=True)
                if after[name] is None:
                    dest.unlink()
                else:
                    os.replace(stage / name, dest)
                changed.append((name, stage / str(index)))
            require(snapshot(game) == after, "Installed Station SHA-256 readback failed")
            idle(pc)
            finish()
        except BaseException:
            for name, saved in reversed(changed):
                if before[name] is None:
                    (game / name).unlink()
                else:
                    os.replace(saved, game / name)
            require(snapshot(game) == before, f"Rollback failed, see {backup}")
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
    pc = Path(record["pc"])
    idle(pc)
    with install_lock(game):
        require(snapshot(backup) == record["before"], "Station backup changed")
        replace_set(pc, game, backup, record["after"], record["before"], backup, lambda: None)
    print("Station undo PASS")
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
import review
from restore import TARGETS, copy_checked, idle, install_lock, plain, replace_set, require, sha, snapshot

API = "repos/rcbailey12/voidsworn/issues"
KIT = "tools/blender/kits/hegemony_station"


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
    archive(git, root, pin, "godot", KIT)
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
    require(review.read(proof)["pass"] is True and review.digest(glb) == glb_hash and snapshot(fleet) == checked,
            "Private Station files changed during readback")
    return fleet, checked


def save_backup(before, after):
    replaced = plain(game / "_replaced")
    replaced.mkdir(exist_ok=True)
    if not plain(replaced / ".gdignore").exists():
        (replaced / ".gdignore").touch(exist_ok=False)
    backup = replaced / ("station_" + stamp)
    backup.mkdir()
    for name, expected in before.items():
        if expected is not None:
            copy_checked(game / name, backup / name, expected)
    record = dict(game=str(game), pc=str(pc), before=before, after=after)
    (backup / "station.json").write_text(json.dumps(record, indent=2))
    restore = helpers / "restore.py"
    copy_checked(restore, backup / "restore.py", sha(restore))
    undo = backup / "UNDO_station.bat"
    undo.write_text('@echo off\nsetlocal EnableExtensions DisableDelayedExpansion\n'
                    '"%LOCALAPPDATA%\\Programs\\Python\\Python312\\python.exe" -I -B "%~dp0restore.py"\n'
                    'if errorlevel 1 goto failed\nexit /b 0\n:failed\necho Station undo FAILED\nexit /b 1\n',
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


def publish():
    require((game / "project.godot").is_file(), f"Missing game project: {game}")
    idle(pc)
    before = snapshot(game)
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
            backup = save_backup(before, after)

            def finish():
                verify_options()
                for name in TARGETS:
                    report(f"SHA-256 {after[name]}  {name}")

            replace_set(pc, game, fleet, before, after, backup, finish)


_, pc, run, pin, issue, comment, game, mirror, output, stamp = sys.argv
pc = Path(pc).resolve(strict=True)
game = plain(Path(game).absolute())
output = Path(output).resolve()
require(not output.is_relative_to(game) and not output.is_relative_to(Path(run).resolve()),
        "Output must be outside the game and run")
output.mkdir(parents=True, exist_ok=True)
result = output / "result.txt"
result.touch(exist_ok=False)
profile = Path(os.environ["APPDATA"]) / "Godot/app_userdata/Voidsworn"
try:
    original = options()
    report(f"Options before {original}")
    try:
        publish()
    finally:
        report(f"Options after {options()}")
        verify_options()
    report("Ryan's real options unchanged")
    report("all done PASS")
except Exception as exc:
    report(f"all done FAILED: {exc}")
    raise
'@

# Use the same Colab verifier and install_station implementation as the bench.
. (Join-Path $PSScriptRoot 'colab_review_bench.ps1')
$parent = (Get-Item -LiteralPath $env:TEMP).FullName
$helpers = Join-Path $parent ('station-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
$null = New-Item -ItemType Directory -Path $helpers
try {
  $script = Join-Path $helpers 'publish.py'
  [IO.File]::WriteAllText($script, $publisher)
  [IO.File]::WriteAllText((Join-Path $helpers 'restore.py'), $transaction)
  [IO.File]::WriteAllText((Join-Path $helpers 'review.py'), $reviewPython)
  & $python -I -B $script $pc $RunDir $Pin.ToLowerInvariant() $ApprovalIssue $approval $BuildRoot $RepoMirror $OutDir $stamp
  $status = $LASTEXITCODE
} finally {
  $owned = Get-Item -LiteralPath $helpers -Force
  if ($owned.FullName -ieq $helpers -and !($owned.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    Remove-Item -LiteralPath $owned.FullName -Recurse -Force
  }
}
exit $status
