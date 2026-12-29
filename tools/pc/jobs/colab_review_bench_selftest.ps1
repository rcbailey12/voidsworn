$ErrorActionPreference = 'Stop'
$helper = Join-Path $PSScriptRoot 'colab_review_bench.ps1'
foreach ($file in @($helper, $PSCommandPath)) {
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($file, [ref]$null, [ref]$errors)
  if ($errors.Count) { throw ($errors -join [Environment]::NewLine) }
}
# Keep the original ship, mirror lock, relay retry and Station coverage in the full suite.
& (Join-Path $PSScriptRoot '..\colab_review_bench_selftest.ps1')
. $helper
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).FullName
$fixture = @'
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import uuid

from PIL import Image
import review

root = Path(__file__).parent
pc = root / "Downloads/voidsworn_test"
repo = Path(os.environ["CRB_TEST_REPO"])
sys.path[:0] = [str(repo / "tools"), str(repo / "tools/colab")]
import colab_bake_runner as bake
from colab_bake_selftest import Tests
import picture_provenance as pictures

run = root / "station_run"
shared = pc / "build/godot"
bat = repo / "tools/pc/jobs/colab_review_bench.bat"
kit = Path("tools/blender/kits/hegemony_station")
cleaner = ("tools/recipe/gltf_frame_clean.py", "tools/recipe/destruct_v2.py")
scene = Path("gen/ships/station_T2_debris.scn")
manifests = ("gen/manifest.json", "assets/ships/manifest.json")
archived = ("assets/ships/a4_props.gd", "assets/ships/detail/grain.png", "gen/ships/manifest.json")
stale = ("old.gd", "old.gd.uid", "test/old_test.gd", "test/data.json")
blender = pc / "Blender Fixture/blender.exe"
mode, *args = sys.argv[1:]


def put(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def tree(folder):
    return {f.relative_to(folder): bake.digest(f) for f in folder.rglob("*") if f.is_file()}


def watchdog():
    work = Path(os.environ["TEMP"])
    assert work == Path(os.environ["TMP"]) and work.parent == root
    fleet = work / "pin/godot"
    expected = os.environ.get("EXPECTED_TREE", "runtime")
    assert (fleet / "project.godot").read_text() == expected
    scripts = fleet.parent / kit
    out = work / "debris_out"
    glb = out / "station_T2_debris.glb"
    t2 = fleet / "assets/ships/station_T2/station_T2.glb"
    if args[0] == str(blender):
        generator = scripts / "debris.py"
        assert args[1:] == ["--background", "--factory-startup", "--python-exit-code", "1", "--python",
                           str(generator), "--", "--station", str(t2), "--out", str(out)]
        assert generator.read_text() == "runtime" and bake.digest(t2) == bake.digest(run / "station/station_T2.glb")
        assert (fleet / scene).read_text() == "old"
        assert all((fleet.parent / name).read_text() == "runtime" for name in cleaner)
        put(glb, "generated")
        manifest = dict(material_source_sha256=bake.digest(t2), generator_sha256=bake.digest(generator), palette="neutral",
                        frame_clean=True)
        if os.environ.get("BAD_HASH"):
            manifest[os.environ["BAD_HASH"]] = "0" * 64
        bake.atomic_json(out / "debris_manifest.json", manifest)
        return
    assert args[:4] == ["godot-fixture", "--headless", "--path", str(fleet)]
    if args[4:] == ["--import"]:
        return
    script = Path(args[5])
    assert args[4] == "--script" and args[6] == "--" and script.parent == scripts and script.read_text() == expected
    if script.name in ("install.gd", "outpost_install.gd"):
        code, marker = ("station_T2", "T2") if script.name == "install.gd" else ("station_outpost", "OUTPOST")
        put(fleet / f"gen/ships/{code}.scn", code)
        print(marker, "INSTALL READBACK PASS")
    elif script.name == "debris_install.gd":
        assert args[7:] == [str(glb)] and glb.read_text() == "generated" and not (fleet / scene).exists()
        put(fleet / scene, "private")
        print("T2 DEBRIS CACHE INSTALLED")
    else:
        assert script.name == "debris_check.gd" and (scripts / "inspect.gd").read_text() == "runtime"
        assert args[7:] == [str(out / "debris_check.json")] and (fleet / scene).read_text() == "private"
        put(root / "checked", "yes")
        print("T2 DEBRIS CHECK PASS")


def capture():
    runtime = os.environ["RUNTIME"]
    assert args == [runtime, "none"] and os.environ["CRB_STATION_DEBRIS"] == "1"
    assert os.environ.get("LB_TOOL_REF") == runtime, "unmerged runtime needs its own bench tool"
    assert (root / "checked").is_file()
    fleet = Path(os.environ["LB_SHIPS"])
    for name in archived:
        assert (fleet / name).read_bytes() == (root / "origin/godot" / name).read_bytes(), name
    for name in manifests:
        assert (fleet / name).read_bytes() == (shared / name).read_bytes(), name
    for name in (*stale, "test"):
        assert not (fleet / "assets/ships" / name).exists(), name
    assert (fleet / "assets/ships/Other/Other.glb").read_text() == "installed"
    home = Path(os.environ["LB_HOME"])
    (home / ".voidsworn-run-active").touch()
    owner = uuid.uuid4().hex
    temp = root / ("voidsworn-run-" + owner)
    project = temp / "repo/godot"
    shutil.copytree(shared, project)
    put(temp / ".voidsworn-run-owner", owner)
    env = dict(os.environ, TEMP=str(temp))
    wrong = subprocess.run([bat, project.parent], env=dict(env, CRB_DEBRIS_SHA256="0" * 64),
                           stderr=subprocess.PIPE, text=True)
    assert wrong.returncode and "differs from the checked scene" in wrong.stderr
    assert (project / scene).read_text() == "old"
    subprocess.run([bat, project.parent], env=env, check=True)
    assert (project / scene).read_text() == "private"
    assert bake.digest(project / scene) == bake.digest(Path(env["LB_SHIPS"]) / scene)
    folder = home / "runs" / env["LB_RUN_NAME"]
    rows = []
    origin = dict(source_commit=runtime, source_dirty=False, source_diff_sha256="", stage=pictures.PRE_MERGE_STAGE)
    for view in review.STATION_VIEWS:
        for cam in (26, 170):
            name = f"props/{view}_new__c{cam}.png"
            pictures.save_picture(Image.new("RGB", (1280, 300)), folder / name, pictures.PRE_MERGE_STAGE,
                                  [dict(origin, sources=[origin], picture_name=name, image_sha256="0" * 64,
                                        date="2026-12-14T00:00:00Z")])
            rows.append(dict(part="props", id=view + "_new", cam=cam, file=name, old_path=False))
    report = dict(commit=runtime[:8], parts={"props": dict(path="new", failures=[])}, stills=rows)
    bake.atomic_json(folder / "bench.json", report)
    put(folder / "DONE.txt", runtime[:8])
    put(folder / "import.txt", "ok")
    put(folder / "bench_log.txt", "LOOK_BENCH_DONE")


def run_tests():
    source = root / "origin"
    mirror = pc / "repo-mirror.git"
    tools = pc / "tools_live/123456789abc"
    put(pc / "tools_live/current.txt", tools.name)
    put(pc / "godot_path.txt", "godot-fixture")
    put(tools / "pc/facts.json", "{}")
    for name in ("picture_provenance.py", "picture_font.json", "pc/ephemeral.ps1", "pc/runner_common.ps1",
                 "pc/run_timeout.ps1", "pc/pysite/sitecustomize.py", "recipe/manifest_merge.py"):
        (tools / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(repo / "tools" / name, tools / name)
    put(tools / "colab/colab_bake_runner.py", "raise AssertionError('expected bake verifier')")
    put(tools / "pc/tmo.bat", '@python.exe -B "%USERPROFILE%\\fixture.py" %*')
    put(tools / "pc/jobs/look_bench.bat", '@python.exe -B "%USERPROFILE%\\fixture.py" capture %*')
    put(tools / "pc/relay_push.ps1", """param($Job, $Folder, $Mode)
if ($env:FAIL_RELAY) { exit 23 }
Copy-Item -LiteralPath $Folder -Destination (Join-Path $env:USERPROFILE 'relay') -Recurse -ErrorAction Stop
Write-Output "RELAY2 OK pc-out-$Job $('a' * 40) 14"
""")
    for name in (*manifests, *archived, scene):
        put(shared / name, "old")
    for name in stale:
        put(shared / "assets/ships" / name, "stale")
    put(shared / "assets/ships/Other/Other.glb", "installed")
    for code in review.STATION_CODES:
        put(shared / f"assets/ships/{code}/{code}.glb", "old")
    original = tree(shared)
    source.mkdir()

    def git(*words):
        return subprocess.check_output(["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                                        "-c", "core.autocrlf=false", *words], cwd=source, text=True).strip()

    git("init", "-q", "-b", "main")
    recipe = Path("tools/recipe/ships/test.json")
    sheet = Path("tools/blender/build_sheets/ships/test.py")
    verifier = Path("tools/colab/colab_bake_runner.py")
    for name in (recipe, sheet):
        put(source / name, "bake")
    put(source / verifier, """from pathlib import Path
import os
base = Path(os.environ["VOIDSWORN_REPO"])
assert (base / "tools/recipe/ships/test.json").read_text() == "bake"
assert (base / "tools/blender/build_sheets/ships/test.py").read_text() == "bake"
assert not (base / "godot").exists()
""" + (repo / verifier).read_text(encoding="utf-8"))
    # The bake can also run a default capture without the PR's debris scripts.
    for name in ("godot/project.godot", kit / "install.gd", kit / "outpost_install.gd"):
        put(source / name, "bake")
    git("add", ".")
    git("commit", "-qm", "bake")
    pin = git("rev-parse", "HEAD")
    git("checkout", "-qb", "pr")
    for name in (recipe, sheet, verifier, "godot/project.godot", *cleaner):
        put(source / name, "runtime")
    for name in (*manifests, *archived):
        put(source / "godot" / name, "runtime")
    for name in ("install.gd", "outpost_install.gd", "debris.py", "debris_install.gd", "debris_check.gd", "inspect.gd"):
        put(source / kit / name, "runtime")
    git("add", ".")
    git("commit", "-qm", "runtime")
    runtime = git("rev-parse", "HEAD")
    git("clone", "-q", "--mirror", str(source), str(mirror))
    fixture = Tests()
    fixture.src = root / "export"
    fixture.src.mkdir()
    fixture.station_fixture()
    refs = {"station.py": "b" * 64}
    row = bake.save_result(run, "station", "station", pin, "fixture", fixture.src.iterdir(), refs)
    bake.write_run(run, pin, {"station": "station"}, {"station": row}, {"station": refs})

    def bench(words, error="", launcher=bat, **changes):
        env = dict(os.environ, USERPROFILE=str(root), TEMP=str(root), TMP=str(root), PC_RUNNER_TEST="1",
                   PC_TEST_SOURCE=str(source), PC_TEST_PROCESS_TREE="[]", PC_TEST_GIT="", PC_TEST_EPHEMERAL_FACTS="",
                   CRB_BENCH_HOOK="", RUNTIME=runtime, FAIL_RELAY="", BAD_HASH="", EXPECTED_TREE="runtime")
        env.pop("LB_TOOL_REF", None)
        env.update(changes)
        result = subprocess.run([launcher, *words], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        assert (result.returncode != 0) == bool(error) and error in result.stdout, result.stdout
        assert tree(shared) == original

    for bad in ("a" * 39, "A" * 40, "z" * 40):
        bench([run, "station", "-RuntimePin", bad], "RuntimePin must be")
    bench([run, "station", "-RuntimePin", "a" * 40], "missing from the mirror after fetching origin/main")
    bench([run, "deathless", "-RebuildStationDebris"], "requires -Selection station")
    words = [run, "station", "-RuntimePin", runtime, "-RebuildStationDebris"]
    bench(words, "Missing Blender path file")
    put(pc / "blender_path.txt", str(blender))
    bench(words, "Missing Blender executable")
    put(blender, "fixture")
    bench(words, "Debris was not frame cleaned", BAD_HASH="frame_clean")
    for key in ("material_source_sha256", "generator_sha256"):
        bench(words, f"Debris {key} differs", BAD_HASH=key)
        assert not (root / "checked").exists()
    print("PASS invalid and absent runtime commits, ship debris flag, missing Blender, both hash mismatches and uncleaned debris rejected")
    bench(words, "exited 23", FAIL_RELAY="1")
    print("PASS station kept archived runtime files, excluded shared scripts and tests, and loaded both fleet manifests")
    home, = (p for p in (pc / "_ephemeral/colab_review").glob("bench-*") if p.is_dir())
    plan = bake.read(home / "plan.json")
    receipt = bake.read(home / "review_receipt.json")
    folder = home / "runs" / receipt["LB_RUN_NAME"]
    assert plan["pin"] == receipt["pin"] == pin and plan["runtime_pin"] == receipt["runtime_pin"] == runtime
    sha = lambda text: hashlib.sha256(text.encode()).hexdigest()
    assert plan["debris"] == receipt["debris"] == dict(material_source_sha256=row["sha256"]["station_T2.glb"],
        generator_sha256=sha("runtime"), glb_sha256=sha("generated"), scn_sha256=sha("private"), palette="neutral")
    assert f"@ {pin[:12]}, runtime {runtime[:8]}" in review.run_label(plan)
    assert review.run_label(plan) in review.label(plan, {"code": "TEST", "name": "Test"})
    # Use two real stamped stills as fleet crops to exercise the other packing path.
    ship = dict(code="TEST", name="Test", faction="deathless", sha256={"TEST.glb": "b" * 64})
    ships = dict(run=run.name, pin=pin, runtime_pin=runtime, ships=[ship])
    crops = root / "crops"
    shutil.copytree(folder / "props", crops)
    rows = [dict(code="TEST", sky="world", cam=cam, file=f"ST1_teaching_3hex_new__c{cam}.png",
                 glb_sha256="b" * 64) for cam in (26, 170)]
    bake.atomic_json(crops / "bench.json", dict(commit=runtime[:8], stills=rows))
    review.pack(pictures, ships, crops, root / "fleet")
    packed = bake.read(root / "fleet/deathless/review.json")
    assert packed["runtime_pin"] == runtime and review.run_label(plan) in packed["ships"][0]["label"]
    assert pictures.verify(root / "fleet/deathless/contact.jpg")["source_commit"] == runtime
    with fixture.assertRaisesRegex(ValueError, "runtime pins differ"):
        review.saved_plan(home, dict(receipt, runtime_pin=pin))
    with fixture.assertRaisesRegex(ValueError, "different game pin"):
        review.pack(pictures, dict(plan, runtime_pin=pin), folder, root / "bad")
    with fixture.assertRaisesRegex(ValueError, "Wrong capture pin"):
        review.review_image(pictures, dict(plan, runtime_pin=pin), folder, "props/ST1_teaching_3hex_new__c26.png")
    put(folder / "DONE.txt", pin[:8])
    bench(["--resume", home], "Missing completed look bench run")
    put(folder / "DONE.txt", runtime[:8])
    bench(["--resume", home])
    relay = root / "relay"
    assert bake.read(relay / "review.json") == plan
    assert (relay / "build-sha256.txt").read_bytes() == (home / "build-sha256.txt").read_bytes()
    readme = (relay / "README.txt").read_text()
    assert all(value in readme for value in (pin, runtime, *plan["debris"].values()))
    assert pictures.verify(relay / "contact.jpg")["source_commit"] == runtime
    legacy = dict(plan)
    old_receipt = dict(receipt)
    for key in ("runtime_pin", "debris"):
        del legacy[key], old_receipt[key]
    bake.atomic_json(home / "plan.json", legacy)
    old_receipt["plan_sha256"] = bake.digest(home / "plan.json")
    assert review.saved_plan(home, old_receipt)["runtime_pin"] == pin
    print("PASS unmerged runtime, bake verification, private debris rebuild, fresh hook, provenance, retry and shared hashes")

    # Inspect restoration in the very PowerShell process that invoked the batch file.
    put(tools / "pc/jobs/look_bench.bat", "@echo %1 %2 %LB_TOOL_REF%\n@exit /b %PROBE_EXIT%\n")
    probe = r"""
$helper = Join-Path $env:CRB_TEST_REPO 'tools/pc/jobs/colab_review_bench.ps1'
. $helper -RunFolder (Join-Path $env:USERPROFILE 'station_run') -Selection station -RuntimePin $env:PROBE_RUNTIME
$pc = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$tools = Join-Path $pc 'tools_live/123456789abc'
. (Join-Path $tools 'pc/ephemeral.ps1')
$env:LB_TOOL_REF = $env:PROBE_OVERRIDE
$prior = $env:LB_TOOL_REF
try {
  $output = Invoke-ReviewCapture $pc $tools '123456789abc' 'python.exe'
  if ($env:PROBE_EXIT -ne '0' -or $output -cnotcontains $env:PROBE_EXPECTED) { throw "Unexpected bench output: $output" }
} catch {
  if ($env:PROBE_EXIT -ne '126' -or $_.Exception.Message -ne 'look_bench.bat exited 126') { throw }
} finally {
  if ($env:LB_TOOL_REF -cne $prior) { throw 'Capture leaked LB_TOOL_REF' }
}
exit 0
"""
    for requested, override, code in (("", "", "0"), (runtime, pin, "0"), (runtime, "", "126")):
        capture_pin = requested or pin
        bench(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", probe], launcher="powershell.exe",
              PROBE_RUNTIME=requested, PROBE_EXIT=code, EXPECTED_TREE="runtime" if requested else "bake",
              PROBE_OVERRIDE=override, PROBE_EXPECTED=f"{capture_pin} none {override or capture_pin}")
    print("PASS LB_TOOL_REF follows bake and PR pins, respects overrides and restores on success and failure")


if mode == "1800":
    watchdog()
elif mode == "capture":
    capture()
else:
    assert mode == "test"
    run_tests()
'@
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('crb-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$null = New-Item -ItemType Directory -Path $temporary
$priorRepo = $env:CRB_TEST_REPO
try {
  $env:CRB_TEST_REPO = $repo
  [IO.File]::WriteAllText((Join-Path $temporary 'review.py'), $reviewPython)
  $script = Join-Path $temporary 'fixture.py'
  [IO.File]::WriteAllText($script, $fixture)
  Invoke-Checked python.exe @('-B', $script, 'test')
} finally {
  $env:CRB_TEST_REPO = $priorRepo
  $resolved = Get-Item -LiteralPath $temporary -Force
  if ($resolved.FullName -ieq $temporary -and -not ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    Remove-Item -LiteralPath $resolved.FullName -Recurse -Force
  }
}
