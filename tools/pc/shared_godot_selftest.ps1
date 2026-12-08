# Windows CPU proof. Uses the real watchdog, isolated scratch and local Git pins. No GPU or player profile.
param([string]$Godot = (Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/godot/Godot_v4.7.2-stable_win64_console.exe'))
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
. (Join-Path $PSScriptRoot 'shared_godot_disk.ps1')
. (Join-Path $PSScriptRoot 'janitor_shared_godot.ps1')
$fixture = Join-Path $env:TEMP ('shared-godot-test-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
$env:PC_RUNNER_TEST = '1'
$env:PC_TEST_GPU_ROOT = $fixture
$env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeout.log'
$env:PC_GPU_MODE = 'none'
$env:PC_RUN_SCRATCH = ''
$env:TMO_SHARED_IMPORT = '1'
$env:TMO_OWN_COPY = '1'
$env:PC_REAL_PROFILE = ''
$tmo = Join-Path $PSScriptRoot 'tmo.bat'

function Invoke-TestGit($dir, [string[]]$arguments) {
  & git -C $dir @arguments
  if ($LASTEXITCODE) { throw "fixture Git exited $LASTEXITCODE" }
}
function New-TestJob($source) {
  $id = [guid]::NewGuid().ToString('N')
  $scratch = Join-Path $fixture "voidsworn-run-$id"
  $null = [IO.Directory]::CreateDirectory($scratch)
  [IO.File]::WriteAllText((Join-Path $scratch '.voidsworn-run-owner'), $id)
  $repo = Join-Path $scratch 'repo'
  $project = Join-Path $repo 'godot'
  $null = [IO.Directory]::CreateDirectory($project)
  if ($source) {
    foreach ($name in '.git','.gitignore') { Copy-Item -LiteralPath (Join-Path $source $name) -Destination $repo -Recurse -Force }
    foreach ($name in 'project.godot','first.svg','second.svg') { [IO.File]::Copy((Join-Path $source "godot/$name"), (Join-Path $project $name)) }
  }
  return @{ Scratch = $scratch; Repo = $repo; Project = $project; Log = Join-Path $scratch 'import.log' }
}
function Start-TestImport($job) {
  $oldTemp = $env:TEMP
  $oldTmp = $env:TMP
  try {
    $env:TEMP = $job.Scratch
    $env:TMP = $job.Scratch
    $wrapper = Join-Path $job.Scratch 'import.bat'
    [IO.File]::WriteAllLines($wrapper, [string[]]@('@echo off', "call `"$tmo`" 120 `"$Godot`" --headless --path `"$($job.Project)`" --import > `"$($job.Log)`" 2>&1", 'exit /b %errorlevel%'))
    return (Start-Process $env:ComSpec -ArgumentList '/d','/c',$wrapper -PassThru -WindowStyle Hidden)
  } finally { $env:TEMP = $oldTemp; $env:TMP = $oldTmp }
}
function Finish-TestImport($proc, $job) {
  if (-not $proc.WaitForExit(150000)) { throw "fixture import still running: $($job.Log)" }
  if ($proc.ExitCode) { throw "fixture Godot exited $($proc.ExitCode): $([IO.File]::ReadAllText($job.Log))" }
  return [IO.File]::ReadAllText($job.Log)
}
function Write-Pixel($project, $name, $color) {
  [IO.File]::WriteAllText((Join-Path $project "$name.svg"), "<svg xmlns=`"http://www.w3.org/2000/svg`" width=`"16`" height=`"16`"><rect width=`"16`" height=`"16`" fill=`"$color`"/></svg>")
}

$a = New-TestJob
[IO.File]::WriteAllLines((Join-Path $a.Project 'project.godot'), [string[]]@('config_version=5','[application]','config/name="Shared import fixture"'))
[IO.File]::WriteAllLines((Join-Path $a.Repo '.gitignore'), [string[]]@('.godot/','*.import'))
Write-Pixel $a.Project 'first' 'red'
Write-Pixel $a.Project 'second' 'blue'
Invoke-TestGit $a.Repo @('init','-q','-b','main')
Invoke-TestGit $a.Repo @('add','.')
Invoke-TestGit $a.Repo @('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','commit','-qm','fixture')
$b = New-TestJob $a.Repo
$pa = Start-TestImport $a
$pb = Start-TestImport $b
$la = Finish-TestImport $pa $a
$lb = Finish-TestImport $pb $b
$combined = $la + $lb
if ($combined -notmatch '2 assets, [1-9][0-9]* linked bytes' -or $combined -notmatch 'reimported=0' -or $combined -notmatch 'reimported=2') { throw "expected one cold builder and one zero-import reader:`n$combined" }
$stem = Get-SlotImportBasename 'godot/first.svg'
$paFile = Join-Path $a.Project ".godot/imported/$stem.ctex"
$pbFile = Join-Path $b.Project ".godot/imported/$stem.ctex"
if ((Get-FileIdentity $paFile).Id -ne (Get-FileIdentity $pbFile).Id) { throw 'two jobs did not share an NTFS file' }
try {
  ([IO.File]::Open($pbFile, 'Open', 'Write', 'ReadWrite')).Dispose()
  throw 'shared import accepts writes through another job'
} catch [UnauthorizedAccessException] {}

$c = New-TestJob $a.Repo
Write-Pixel $c.Project 'first' 'green'
Invoke-TestGit $c.Repo @('add','.')
Invoke-TestGit $c.Repo @('-c','user.name=Fixture','-c','user.email=fixture@example.invalid','commit','-qm','asset change')
$lc = Finish-TestImport (Start-TestImport $c) $c
if ($lc -notmatch '1 assets, [1-9][0-9]* linked bytes' -or $lc -notmatch 'reimported=1') { throw "changed asset did not reimport on its own:`n$lc" }
$pcFile = Join-Path $c.Project ".godot/imported/$stem.ctex"
if ((Get-FileHash -LiteralPath $paFile).Hash -eq (Get-FileHash -LiteralPath $pcFile).Hash) { throw 'asset change reused the previous pixels' }
$lc2 = Finish-TestImport (Start-TestImport $c) $c
if ($lc2 -notmatch 'reimported=0') { throw "same worktree reimported unnecessarily:`n$lc2" }

$results = Join-Path $fixture 'results'
$null = [IO.Directory]::CreateDirectory($results)
$env:TEMP = $b.Scratch
$disk = Open-SharedRenderDisk $fixture $Godot $results 'fixture'
[IO.File]::WriteAllBytes((Join-Path $results 'render.bin'), [byte[]]::new(4096))
Save-SharedRenderDisk $disk
$next = Open-SharedRenderDisk $fixture $Godot $results 'fixture'
if ($next.Demand -cne '4096' -or $next.Before.imports.exclusive -ge $next.Before.imports.listed) { throw 'disk receipt counted shared imports or lost output growth' }
$queue = Join-Path $fixture 'queue'
$null = [IO.Directory]::CreateDirectory($queue)
$pin = Invoke-TestGit $a.Repo @('rev-parse','HEAD')
[IO.File]::WriteAllText((Join-Path $queue 'job.bat'), "rem pinned to $($pin.Substring(0,8))")
if (-not (Get-QueuedSharedGodotPins $fixture '').Contains($pin.Substring(0,8))) { throw 'janitor lost a queued pin' }

$env:USERPROFILE = Join-Path $fixture 'profile'
$env:PC_TEST_SPACE_FREE_MB = '200000'
$fleet = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/build/godot'
foreach ($dir in 'gen/ships','assets/ships/PILOT','assets/ships/CONTROL') { $null = [IO.Directory]::CreateDirectory((Join-Path $fleet $dir)) }
foreach ($name in 'gen/manifest.json','assets/ships/manifest.json','gen/ships/PILOT.scn','gen/ships/CONTROL.scn',
    'assets/ships/PILOT/PILOT.glb','assets/ships/CONTROL/CONTROL.glb') {
  [IO.File]::WriteAllText((Join-Path $fleet $name), $name)
}
$fa = New-TestJob
$fb = New-TestJob
foreach ($job in $fa,$fb) {
  $env:TEMP = $job.Scratch
  & (Join-Path $PSScriptRoot 'look_bench_fleet.ps1') -Project $job.Project -Fleet $fleet -Overlay PILOT
}
$ca = Join-Path $fa.Project 'assets/ships/CONTROL/CONTROL.glb'
$cb = Join-Path $fb.Project 'assets/ships/CONTROL/CONTROL.glb'
if ((Get-FileIdentity $ca).Id -ne (Get-FileIdentity $cb).Id -or
    (Get-FileIdentity $ca).Id -eq (Get-FileIdentity (Join-Path $fleet 'assets/ships/CONTROL/CONTROL.glb')).Id) {
  throw 'fleet views must share with the snapshot, not the installed game'
}
[IO.File]::WriteAllText((Join-Path $fa.Project 'gen/ships/PILOT.scn'), 'private overlay')
if ([IO.File]::ReadAllText((Join-Path $fb.Project 'gen/ships/PILOT.scn')) -eq 'private overlay' -or
    [IO.File]::Exists((Join-Path $fa.Project 'assets/ships/PILOT/PILOT.glb'))) { throw 'pilot overlay was not isolated' }
Write-Output "PASS: two watchdog imports share one immutable seed, one changed asset reimports, fleet overlays are private, and disk receipts and queue pins are verified. Fixture: $fixture"
