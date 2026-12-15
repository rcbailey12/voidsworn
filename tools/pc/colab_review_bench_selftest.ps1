$ErrorActionPreference = 'Stop'
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..\..')).FullName
$helper = Join-Path $PSScriptRoot 'jobs\colab_review_bench.ps1'
foreach ($script in @($helper, $PSCommandPath)) {
  $parseErrors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$parseErrors)
  if ($parseErrors.Count) { throw ($parseErrors -join [Environment]::NewLine) }
}
. $helper
$parent = (Get-Item -LiteralPath $env:TEMP).FullName
$id = [guid]::NewGuid().ToString('N')
# The look bench relays from its home, and relay_push only accepts folders inside voidsworn_test (3797 live run).
$vtFixture = Join-Path $parent "vt-$id"
$inside = Assert-InsideVt (Join-Path $vtFixture '_ephemeral\colab_review\bench-x') $vtFixture
if (-not $inside.StartsWith($vtFixture)) { throw 'a bench home inside voidsworn_test was refused' }
foreach ($outside in @((Join-Path $parent "voidsworn-run-$id\bench"), ($vtFixture + '2\bench'), $vtFixture)) {
  $refused = $false
  try { $null = Assert-InsideVt $outside $vtFixture } catch { $refused = $true }
  if (-not $refused) { throw "a bench home outside voidsworn_test was accepted: $outside" }
}
if ((Get-Content -LiteralPath $helper -Raw) -match 'LB_HOME = Join-Path \$work') { throw 'the bench home is back in the TEMP work folder' }
# Keep the nested run and provenance paths below Windows PowerShell's path limit.
$scratchName = 'cr' + $id.Substring(0, 8)
$scratch = Join-Path $parent $scratchName
$priorEnv = @{}
foreach ($name in @('USERPROFILE', 'LOCALAPPDATA', 'PC_RUNNER_TEST', 'PC_TEST_PROCESS_TREE',
                    'PC_TEST_SOURCE', 'PC_MIRROR_LOCK_WAIT_SECONDS', 'PC_TEST_GIT', 'GIT_TERMINAL_PROMPT',
                    'GCM_INTERACTIVE', 'GIT_ASKPASS', 'SSH_ASKPASS', 'SSH_ASKPASS_REQUIRE',
                    'PC_TEST_EPHEMERAL_FACTS', 'TEST_RELAY_DATE', 'TEST_RELAY')) {
  $priorEnv[$name] = [Environment]::GetEnvironmentVariable($name)
}
$null = New-Item -ItemType Directory -Path $scratch
try {
  [IO.File]::WriteAllText((Join-Path $scratch 'review.py'), $reviewPython)
  [IO.File]::WriteAllText((Join-Path $scratch 'check_review.py'), @'
import json
import os
from pathlib import Path
import subprocess
import sys
import uuid

from PIL import Image, ImageChops
import review

root = Path(sys.argv[1])
tools = Path(sys.argv[2]) / "tools"
sys.path[:0] = [str(tools), str(tools / "colab"), str(tools / "recipe")]
import colab_bake_runner as bake
from colab_bake_selftest import fixture_glb
import manifest_merge as merge
import picture_provenance as pictures


def put(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value), encoding="utf-8")


def tree(folder):
    return {str(p.relative_to(folder)): p.read_bytes() for p in folder.rglob("*") if p.is_file()}


pin = "f185d7ff8d59367e70228766f6d87f72e0750a83"
first, other, missing = "deathless_E13", "voidsworn_S10", "deathless_E15"
targets = {first: "D9_23", other: "V16_37", missing: "E15"}
run = root / "fleet_review_1213_fixture"
recipes = root / "tools/recipe/ships"
inputs = {name: {name + "_b0.npz": "a" * 64} for name in targets}
saved = {}
for name, code in list(targets.items())[:2]:
    put(recipes / (name + ".json"), {"name": "Eclipse Mote" if name == first else "Sunward Vigil", "game_code": code})
    ship = run / name
    ship.mkdir(parents=True)
    glb = ship / (code + ".glb")
    tex = ship / (code + "_base.jpg")
    fixture_glb(glb, [tex.name])
    tex.write_bytes(b"review paint")
    manifest = dict(hardpoints={}, faction=name.split("_")[0], cls="Frigate", pc_path=f"godot/assets/ships/{code}/",
                    files={p.name: dict(bytes=p.stat().st_size, sha256=bake.digest(p)) for p in (glb, tex)})
    put(ship / "manifest_entry.json", manifest)
    put(ship / (code + "_check.json"), dict(ok=True, problems=[], hardpoints={}))
    put(ship / (code + "_export.json"), dict(ship=name, code=code, unbaked=False, manifest=manifest))
    (ship / "contact.png").write_bytes(b"fixture")
    (ship / "log_export_check.txt").write_text("PASS")
    (ship / "log_reference.txt").write_text("Cached shape reference from " + name + "_b0.npz")
    put(ship / "timings.json", {"reference": 1})
    row = dict(ship=name, code=code, git_sha=pin, blender=bake.VERSION, gpu="fixture",
               inputs=inputs[name], sha256=bake.inventory(ship))
    put(ship / ".done.json", row)
    saved[name] = row
# The second ship was saved just before a disconnect.
bake.write_run(run, pin, targets, {first: saved[first]}, inputs)
shared = root / "build/godot"
code = targets[first]
put(shared / "assets/ships/manifest.json", {"ships": {code: {"old": True}, "Other": {"keep": True}}})
put(shared / "gen/manifest.json", {"ships": {code: {"old": True}, "Other": {"keep": True}}})
put(shared / "gen/ships" / (code + ".scn"), "old scene")
put(shared / f"assets/ships/{code}/{code}_damage.glb", "old breach")
put(shared / "assets/ships/Other/Other.glb", "installed neighbour")
original_shared = tree(shared)
original_run = tree(run)
fleet = root / "private"
os.environ["VOIDSWORN_REPO"] = str(root)
runner = tools / "colab/colab_bake_runner.py"


def refresh(incoming):
    glb = incoming / code / (code + ".glb")
    assert glb.read_bytes() == (run / first / glb.name).read_bytes()
    put(fleet / "gen/ships" / (code + ".scn"), "review scene")
    data = review.read(fleet / "gen/manifest.json")
    data["ships"][code] = {"review": bake.digest(glb)}
    put(fleet / "gen/manifest.json", data)


def readback(selected):
    assert selected == code
    assert review.read(fleet / "gen/ships" / (code + ".scn")) == "review scene"
    assert review.read(fleet / "assets/ships/manifest.json")["ships"][code] == review.read(run / first / "manifest_entry.json")


def stage():
    plan = review.verified_plan(runner, run, "deathless", recipes, pin)
    review.copy_fleet(shared, fleet)
    review.install_ships(merge, run, fleet, root, plan, refresh, readback)
    return plan


# A bad saved ship outside the selection also blocks staging.
bad = run / other / (targets[other] + "_base.jpg")
bad.write_bytes(b"corrupt")
try:
    stage()
except subprocess.CalledProcessError:
    pass
else:
    raise AssertionError("A corrupt download passed verification")
assert not fleet.exists()
assert tree(shared) == original_shared
bad.write_bytes(original_run[str(bad.relative_to(run))])

plan = stage()
assert [ship["id"] for ship in plan["ships"]] == [first]
assert review.label(plan, plan["ships"][0]) == "fleet_review_1213_fixture @ f185d7ff8d59, Eclipse Mote (D9_23), review stage"
assert not (fleet / f"assets/ships/{code}/{code}_damage.glb").exists()
assert (fleet / "assets/ships/Other/Other.glb").read_bytes() == original_shared[str(Path("assets/ships/Other/Other.glb"))]
assert tree(shared) == original_shared and tree(run) == original_run

# The hull probe seeds gen with tab-indented JSON before the fresh bench copy.
# The pinned checkout already has its own assets/ships manifest.
owner = uuid.uuid4().hex
scratch = root / ("voidsworn-run-" + owner)
checkout = scratch / "repo"
project = checkout / "godot"
cache = project / "gen/manifest.json"
cache.parent.mkdir(parents=True)
cache.write_text(json.dumps(review.read(fleet / "gen/manifest.json"), indent="\t"), encoding="utf-8")
put(project / "assets/ships/manifest.json", {"ships": {}})
(scratch / ".voidsworn-run-owner").write_text(owner, encoding="ascii")
private = tree(fleet)
for folder in ("gen", "assets/ships"):
    result = subprocess.run(["robocopy", fleet / folder, project / folder, "/E", "/XC", "/XN", "/XO",
                             "/R:1", "/W:1"], stdout=subprocess.DEVNULL)
    assert result.returncode < 8, result.returncode
assert cache.read_bytes() != (fleet / "gen/manifest.json").read_bytes()
env = dict(os.environ, TEMP=str(scratch), LB_SHIPS=str(fleet), LB_FRESH="1", CRB_BENCH_HOOK="1")
subprocess.run([tools / "pc/jobs/colab_review_bench.bat", checkout], env=env, check=True)
for folder in ("gen", "assets/ships"):
    assert tree(project / folder) == tree(fleet / folder)
assert tree(fleet) == private and tree(shared) == original_shared
print("PASS fresh bench replaces both pre-existing manifests and preserves the private and installed fleets")

selected = review.verified_plan(runner, run, f"{other}, {missing}", recipes, pin)
assert [ship["id"] for ship in selected["ships"]] == [other]

# Stills preserve the dimensions and pixels of the source crop under the label.
capture = root / "bench"
output = root / "output"
origin = dict(source_commit=pin, source_dirty=False, source_diff_sha256="", stage=pictures.PRE_MERGE_STAGE)


def still(ship, name, cam, size):
    image = Image.new("RGB", size, "#4a3450")
    pictures.save_picture(image, capture / name, pictures.PRE_MERGE_STAGE, [{"sources": [origin], **origin,
                          "picture_name": name, "date": "2026-12-13T00:00:00Z", "image_sha256": "0" * 64}])
    return dict(sky="world", cam=cam, code=ship["code"], file=name,
                glb_sha256=ship["sha256"][ship["code"] + ".glb"])


rows = [still(plan["ships"][0], "a.png", 26, (1920, 1080)), still(plan["ships"][0], "b.png", 170, (400, 240))]
put(capture / "bench.json", dict(commit=pin[:8], stills=rows))
review.pack(pictures, plan, capture, output)
for row in rows:
    source = pictures.open_picture(capture / row["file"], required=True)
    path = output / "deathless" / f"{code}_cam{row['cam']}.png"
    stamp = pictures.verify(path)
    assert stamp["stamp_box"][1] >= source.height
    actual = pictures.open_picture(path, required=True)
    assert actual.width == source.width
    assert ImageChops.difference(source, actual.crop((0, 0, *source.size))).getbbox() is None
pictures.verify(output / "deathless" / "contact.jpg")
assert Image.open(output / "deathless" / "contact.jpg").height <= 720
rows[0]["glb_sha256"] = "0" * 64
put(capture / "bench.json", dict(commit=pin[:8], stills=rows))
try:
    review.pack(pictures, plan, capture, root / "bad-output")
except ValueError as exc:
    assert "downloaded GLB" in str(exc)
else:
    raise AssertionError("A capture from a different GLB passed")
rows[0]["glb_sha256"] = plan["ships"][0]["sha256"][code + ".glb"]
second = selected["ships"][0]
plan["ships"].append(second)
rows.extend([still(second, "c.png", 26, (400, 240)), still(second, "d.png", 170, (400, 240))])
put(capture / "bench.json", dict(commit=pin[:8], stills=rows))
(capture / "DONE.txt").write_text(pin[:8] + " \n")
put(root / "plan.json", plan)
# Plant another selection for the same download and faction with its own two captures.
capture = root / "bench-b"
ship_b = dict(id=missing, name="Eclipse B", code="E15", faction="deathless", sha256={"E15.glb": "b" * 64})
put(root / "plan-b.json", dict(plan, ships=[ship_b]))
rows_b = [still(ship_b, f"{cam}.png", cam, (480, 320)) for cam in (26, 170)]
put(capture / "bench.json", dict(commit=pin[:8], stills=rows_b))
(capture / "DONE.txt").write_text(pin[:8] + " \n")
print("PASS verified download gate, partial selection, private install, manifest and byte identity, labels and crops")
'@)
  Invoke-Checked python.exe @('-B', (Join-Path $scratch 'check_review.py'), $scratch, $repo)

  # Give the real bat a TEMP-only tools_live with no verifier, installer, look bench or network relay.
  $python = (Get-Command python.exe -CommandType Application | Select-Object -First 1).Source
  $env:LOCALAPPDATA = [IO.FileInfo]::new($python).Directory.Parent.Parent.Parent.FullName
  $env:USERPROFILE = $scratch
  $env:PC_RUNNER_TEST = '1'
  $env:PC_TEST_PROCESS_TREE = '[]'
  $env:PC_TEST_EPHEMERAL_FACTS = ''
  $pc = Join-Path $scratch 'Downloads\voidsworn_test'
  $version = '123456789abc'
  $tools = Join-Path $pc "tools_live\$version"
  $fakePc = Join-Path $tools 'pc'
  $null = [IO.Directory]::CreateDirectory($fakePc)
  [IO.File]::WriteAllText((Join-Path $pc 'tools_live\current.txt'), $version)
  foreach ($file in @('picture_provenance.py', 'picture_font.json')) {
    Copy-Item -LiteralPath (Join-Path $repo "tools\$file") -Destination $tools
  }
  foreach ($file in @('ephemeral.ps1', 'runner_common.ps1', 'run_timeout.ps1')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $fakePc
  }
  $null = [IO.Directory]::CreateDirectory((Join-Path $tools 'colab'))
  [IO.File]::WriteAllText((Join-Path $tools 'colab\colab_bake_runner.py'), '')

  # Real git, private source and mirror. No live refs or network.
  $env:PC_TEST_GIT = ''
  $env:PC_TEST_SOURCE = Join-Path $scratch 'origin'
  $env:PC_MIRROR_LOCK_WAIT_SECONDS = '0'
  $mirror = Join-Path $pc 'repo-mirror.git'
  Invoke-Checked git.exe @('init', '-q', '-b', 'main', $env:PC_TEST_SOURCE)
  $commitArgs = @('-C', $env:PC_TEST_SOURCE, '-c', 'user.name=test', '-c', 'user.email=test@example.invalid',
                  'commit', '-q', '--allow-empty', '-m')
  Invoke-Checked git.exe ($commitArgs + 'bake')
  $bake = git.exe -C $env:PC_TEST_SOURCE rev-parse HEAD
  Invoke-Checked git.exe ($commitArgs + 'later')
  Assert-ReviewPin $tools $mirror $bake
  Invoke-Checked git.exe @('--git-dir', $mirror, 'cat-file', '-e', "${bake}^{commit}")
  function Assert-ReviewFailure($Commit, $ExpectedExit, $Message) {
    [IO.File]::WriteAllText((Join-Path $scratch 'run_manifest.json'), (@{ git_sha = $Commit } | ConvertTo-Json))
    $ErrorActionPreference = 'Continue'  # Collect native stderr on Windows PowerShell 5.1.
    $log = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $helper -RunFolder $scratch -Selection deathless 2>&1
    if ($LASTEXITCODE -ne $ExpectedExit -or ($log -join ' ') -notlike "*$Message*") {
      throw "Expected exit $ExpectedExit and '$Message', got $LASTEXITCODE and $log"
    }
  }
  $missing = 'a' * 40
  $lock = [IO.File]::Open("$mirror.lock", 'OpenOrCreate', 'ReadWrite', 'None')
  try {
    # This cached commit has no recipes. Its git archive error must not become a queue retry.
    Assert-ReviewFailure $bake 1 'git.exe exited 128'
    Assert-ReviewFailure $missing 128 'shared repo copy stayed locked'
  } finally { $lock.Dispose() }
  Assert-ReviewFailure $missing 1 "Review commit $missing is missing"
  Write-Host 'PASS fetched an older review pin, archive and missing commit exit 1, mirror lock timeout exits 128'

  [IO.File]::WriteAllText((Join-Path $fakePc 'facts.json'), '{}')
  [IO.File]::WriteAllText((Join-Path $fakePc 'relay_push.ps1'), @'
param($Job, $Folder, $Mode)
$ErrorActionPreference = 'Stop'
$leaf = Split-Path -Leaf $Folder
$faction = $leaf.Split('-')[0]
$code = (Get-Content -LiteralPath (Join-Path $Folder 'review.json') -Raw | ConvertFrom-Json).ships[0].code
if ($args.Count -or $Mode -cne 'staged' -or $Job -cne "r547-$faction-$env:TEST_RELAY_DATE") { throw 'wrong relay' }
foreach ($file in @('build-sha256.txt', "$($code)_cam26.png", "$($code)_cam170.png", 'contact.jpg', 'review.json')) {
  if (-not (Test-Path -LiteralPath (Join-Path $Folder $file) -PathType Leaf)) { throw "missing $file" }
}
$log = Join-Path $env:USERPROFILE 'attempts.txt'
[IO.File]::AppendAllText($log, "$Folder`n")
if ($env:TEST_RELAY -eq 'fail') { exit 23 }
if ($env:TEST_RELAY -eq 'unverified' -and $faction -eq 'voidsworn') { exit 0 }
# Model staged mode replacing the whole leaf at the branch tip on each successful resend.
$branch = Join-Path $env:USERPROFILE "pc-out-$Job"
$null = [IO.Directory]::CreateDirectory($branch)
$tip = Join-Path $branch $leaf
$commit = [IO.File]::ReadAllLines($log).Count.ToString('x40')
if ((Test-Path -LiteralPath $tip)) { Move-Item -LiteralPath $tip -Destination (Join-Path $env:USERPROFILE $commit) }
Copy-Item -LiteralPath $Folder -Destination $tip -Recurse
Write-Output "receipt place: relay2/pc-out-$Job $leaf"
Write-Output "RELAY2 OK pc-out-$Job $commit 8"
'@)
  . (Join-Path $fakePc 'ephemeral.ps1')
  function New-TestBench($BenchId, $Suffix, $Selector) {
    $homeDir = New-EphemeralDir -Kind colab_review -RunId "bench-$BenchId" -CeilingSeconds 3600 -Issue '3797'
    $runName = "colab-review-$BenchId"
    $capture = Join-Path $homeDir.Path "runs\$runName"
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $capture))
    Copy-Item -LiteralPath (Join-Path $scratch "bench$Suffix") -Destination $capture -Recurse
    [IO.File]::WriteAllText((Join-Path $homeDir.Path '.voidsworn-run-active'), '')
    $hash = 'A' * 64
    [IO.File]::WriteAllLines((Join-Path $homeDir.Path 'build-sha256.txt'), @(
      "gen/manifest.json BEFORE $hash AFTER $hash", "assets/ships/manifest.json BEFORE $hash AFTER $hash"))
    Save-ReviewReceipt $homeDir.Path (Join-Path $scratch "plan$Suffix.json") (Join-Path $pc 'fleet_review_1213_fixture') $Selector $version $runName
    return $homeDir
  }
  function Assert-TestCaptures($Tip, $Packed, $Code) {
    foreach ($cam in @(26, 170)) {
      $file = "$($Code)_cam$cam.png"
      if ((Get-FileHash -LiteralPath (Join-Path $Tip $file)).Hash -cne
          (Get-FileHash -LiteralPath (Join-Path $Packed $file)).Hash) { throw "Wrong capture for $file" }
    }
  }

  $bench = New-TestBench $id '' 'deathless_E13,voidsworn_S10'
  $receipt = Read-JsonFile (Join-Path $bench.Path 'review_receipt.json')
  $env:TEST_RELAY_DATE = $receipt.relay_date
  $logPath = Join-Path $scratch 'attempts.txt'
  $env:TEST_RELAY = 'unverified'
  try {
    Publish-Review $bench.Path $pc $tools $python
    throw 'An unverified second faction completed the bench'
  } catch {
    if ($_.Exception.Message -notlike 'No verified staged relay for r547-voidsworn-*') { throw }
  }
  if ((Read-JsonFile $bench.ManifestPath).status -ne 'failed') { throw 'Missing relay proof cleared the failure' }
  Write-Host 'PASS exit 0 without confirmation for the second faction kept the bench failed'

  $env:TEST_RELAY = 'pass'
  $idB = [guid]::NewGuid().ToString('N')
  $benchB = New-TestBench $idB '-b' 'deathless_E15'
  Publish-Review $benchB.Path $pc $tools $python
  $branch = Join-Path $scratch 'pc-out-r547-deathless-1213'
  $leafA = "deathless-$($id.Substring(0, 12))"
  $leafB = "deathless-$($idB.Substring(0, 12))"
  $tipA = Join-Path $branch $leafA
  $tipB = Join-Path $branch $leafB
  foreach ($tip in @($tipA, $tipB)) {
    if (-not (Test-Path -LiteralPath $tip -PathType Container)) { throw "Missing selection at $tip" }
    [IO.File]::WriteAllText((Join-Path $tip 'marker.txt'), 'present before resume')
  }
  $attempts = [IO.File]::ReadAllLines($logPath)
  Assert-TestCaptures $tipA $attempts[0] 'D9_23'
  Assert-TestCaptures $tipB $attempts[2] 'E15'
  $first = Split-Path -Parent $attempts[0]
  $firstLine = "R547 RELAY deathless $((1).ToString('x40')) $leafA"
  if ([IO.File]::ReadAllText((Join-Path $first 'relays.txt')).Trim() -cne $firstLine) {
    throw 'Partial publish must record only the verified faction'
  }

  $env:TEST_RELAY = 'fail'
  try {
    Publish-Review $bench.Path $pc $tools $python -Retry
    throw 'The planted relay failure passed'
  } catch {
    if ($_.Exception.Data['ExitCode'] -ne 23) { throw }
  }
  $failed = Split-Path -Parent ([IO.File]::ReadAllLines($logPath)[3])
  $capture = Join-Path $bench.Path "runs\$($receipt.LB_RUN_NAME)"
  if ((Read-JsonFile $bench.ManifestPath).status -ne 'failed' -or
      (Read-JsonFile (Join-Path $failed '.ephemeral.json')).status -ne 'failed' -or
      (Test-Path -LiteralPath (Join-Path $failed 'relays.txt')) -or
      -not (Test-Path -LiteralPath (Join-Path $bench.Path '.voidsworn-run-failed')) -or
      -not (Test-Path -LiteralPath (Join-Path $capture 'a.png'))) { throw 'Lost failed bench or pictures' }
  Write-Host 'PASS staged relay exit 23 kept the captures and marked the bench and output failed'

  $env:TEST_RELAY = 'pass'
  $bat = Join-Path $PSScriptRoot 'jobs\colab_review_bench.bat'
  Invoke-Checked $bat @('--resume', $bench.Path) | Tee-Object -Variable resumeLog
  $attempts = [IO.File]::ReadAllLines($logPath)
  $published = Split-Path -Parent $attempts[4]
  $sunward = "voidsworn-$($id.Substring(0, 12))"
  $meta = Read-JsonFile $bench.ManifestPath
  if ($attempts.Count -ne 6 -or $published -eq $first -or $published -eq $failed -or
      $attempts[4] -ne (Join-Path $published $leafA) -or $attempts[5] -ne (Join-Path $published $sunward) -or
      $meta.status -ne 'passed' -or $meta.exitCode -ne 0 -or
      (Read-JsonFile (Join-Path $published '.ephemeral.json')).status -ne 'passed' -or
      (Read-JsonFile (Join-Path $attempts[4] 'review.json')).pin -cne $receipt.pin) { throw 'Resume failed' }
  Write-Host 'PASS --resume repacked the same pin into a new output, verified both staged relays and completed the bench'
  $expected = @("R547 RELAY deathless $((5).ToString('x40')) $leafA", "R547 RELAY voidsworn $((6).ToString('x40')) $sunward")
  $recorded = [IO.File]::ReadAllLines((Join-Path $published 'relays.txt'))
  if (($recorded -join '|') -cne ($expected -join '|') -or
      (($resumeLog -cmatch '^R547 RELAY ') -join '|') -cne ($expected -join '|')) { throw 'Wrong relay receipts' }
  if ((Test-Path -LiteralPath (Join-Path $tipA 'marker.txt')) -or
      -not (Test-Path -LiteralPath (Join-Path $tipB 'marker.txt')) -or
      @(Get-ChildItem -LiteralPath $branch -Directory).Count -ne 2) { throw 'Resume did not replace only A' }
  # Repacking stamps A with a new time. B must still match its original upload byte for byte.
  Assert-TestCaptures $tipA $attempts[4] 'D9_23'
  Assert-TestCaptures $tipB $attempts[2] 'E15'
  Write-Host 'PASS same-day selections A and B kept both cameras, --resume replaced only A and left B untouched'
  Write-Host 'PASS R547 RELAY lines match relays.txt for verified commits only'
  try {
    Publish-Review $bench.Path $pc $tools $python -Retry
    throw 'Resume accepted an already completed bench'
  } catch {
    if ($_.Exception.Message -notlike 'Expected a failed colab_review*') { throw }
  }
  Write-Host 'PASS --resume refused a completed bench'
  Write-Host "PASS PowerShell $($PSVersionTable.PSVersion) ParseFile, zero errors"
} finally {
  foreach ($name in $priorEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $priorEnv[$name]) }
  $resolved = Get-Item -LiteralPath $scratch -Force
  if ($resolved.FullName -ieq (Join-Path $parent $scratchName) -and
      -not ($resolved.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    Remove-Item -LiteralPath $resolved.FullName -Recurse -Force
  }
}
