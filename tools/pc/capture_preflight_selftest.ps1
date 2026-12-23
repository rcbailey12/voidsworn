param([string]$Godot = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe'))
$ErrorActionPreference = 'Stop'
$ps5 = Join-Path $PSHOME 'powershell.exe'
$preflight = Join-Path $PSScriptRoot 'capture_preflight.ps1'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$probe = Join-Path $repo 'godot\bench\capture_hulls.gd'
$tmo = Join-Path $PSScriptRoot 'tmo.bat'
$fixture = Join-Path $env:TEMP ('capture-preflight-test-' + [guid]::NewGuid())
$env:USERPROFILE = Join-Path $fixture 'fake profile'
$env:LOCALAPPDATA = Join-Path $fixture 'fake local appdata'
$pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$env:PC_RUNNER_TEST = '1'
# The video fixture removes Node from PATH to isolate ffmpeg discovery.
$env:PC_GPU_WAIT_SECONDS = '60'
$env:PC_TEST_SPACE_FREE_MB = '200000'
$env:PC_TEST_SETTINGS = Join-Path $pc 'work217\runner_settings.txt'
$env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeouts.log'
$env:GODOT_EXE = $Godot
$env:FFMPEG = ''
$env:FFMPEG_EXE = ''
$env:LB_MOMENTS = ''
$env:LB_ARGS = '--part moments --only keep'
$pathBefore = $env:PATH

function Put($path, $value) {
  $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
  [IO.File]::WriteAllText($path, $value)
}

function Check($label, $pattern, [scriptblock]$run) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $output = @(& $run | Where-Object { $_ -and $_.ToString().Trim() })
  $code = $LASTEXITCODE
  $seconds = $clock.Elapsed.TotalSeconds
  if ($seconds -ge 30) { throw "$label exceeded 30 seconds ($seconds)" }
  if ($pattern) {
    if ($code -eq 0 -or $output.Count -ne 1 -or $output[0] -notmatch $pattern) {
      throw "$label expected one failure line and a non-zero exit. Got $code and $output"
    }
  } elseif ($code -ne 0 -or $output.Count) { throw "$label should continue silently. Got $code and $output" }
  Write-Output ('PASS {0} ({1:N2} seconds)' -f $label, $seconds)
}

Put $env:PC_TEST_SETTINGS 'min_free_gb=65'
$go = Join-Path $pc 'gpu_go.txt'
Check 'look bench stops with no GPU clear' '^Capture stopped: GPU is not cleared.*wait for the Board' {
  & (Join-Path $PSScriptRoot 'jobs\look_bench.bat')
}
Put $go "GPU not cleared: paused by the Board`r`nGPU cleared"
Check 'only the first line clears GPU' '^Capture stopped: GPU is not cleared' { & $ps5 -NoProfile -File $preflight -Gpu }
Put $go 'GPU cleared: test'
$env:PC_TEST_SPACE_FREE_MB = '65536'
Check 'settings floor stops look bench before checkout' '^Capture stopped: C: has 64 GB free.*65 GB' {
  & (Join-Path $PSScriptRoot 'jobs\look_bench.bat')
}
$env:PC_TEST_SPACE_FREE_MB = '200000'
$env:GODOT_EXE = Join-Path $fixture 'missing.exe'
Check 'look bench refuses a missing exact Godot pin' '^Capture stopped: missing Godot.*restore the pinned executable' {
  & (Join-Path $PSScriptRoot 'jobs\look_bench.bat')
}
$env:GODOT_EXE = $Godot
try {
  $env:PATH = "$PSHOME;$env:SystemRoot\System32"
  $driver = Join-Path $fixture 'video.bat'
  Put $driver "@echo off`r`ncall `"$PSScriptRoot\job_wrap.bat`" init `"$fixture\video out`" test `"godot,ffmpeg`"`r`nif errorlevel 1 exit /b %ERRORLEVEL%`r`necho started video`r`n"
  Check 'wrapped video stops before refresh or capture' '^Capture stopped: missing ffmpeg.*PATH or install' { & $driver }
  $install = Join-Path $pc 'build\export'
  Put (Join-Path $install 'Voidsworn.console.exe') 'never execute this fixture'
  Put (Join-Path $install 'Voidsworn.pck') 'never mount this fixture without ffmpeg'
  Check 'player path stops before recording folder' '^Capture stopped: missing ffmpeg' {
    & (Join-Path $PSScriptRoot 'jobs\player_path.bat')
  }
  if ([IO.Directory]::Exists((Join-Path $pc 'shots'))) { throw 'player path created output before preflight' }
  Put (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Gyan.FFmpeg_fake\ffmpeg-7-full\bin\ffmpeg.exe') 'file lookup fixture'
  Check 'WinGet ffmpeg with no PATH entry' '' { & $ps5 -NoProfile -File $preflight -Video }
  $env:JW_TOOLS = Join-Path $fixture 'fake installed tools'
  $env:JW_HASHES = ''
  Put (Join-Path $env:JW_TOOLS 'tmo.bat') '@exit /b 91'
  Put (Join-Path $env:JW_TOOLS 'runner_common.ps1') 'if ($args[0] -ne "preflight-tools") { exit 91 }; exit 0'
  $started = & $driver
  if ($LASTEXITCODE -or $started -cne 'started video') { throw 'ready video did not reach its first step' }
  Write-Output 'PASS ready video reaches its first step'
  Put (Join-Path $fixture 'path bin\ffmpeg.exe') 'file lookup fixture'
  $env:PATH = "$(Join-Path $fixture 'path bin');$env:PATH"
  $env:LOCALAPPDATA = Join-Path $fixture 'different local appdata'
  Check 'PATH ffmpeg with no WinGet install' '' { & $ps5 -NoProfile -File $preflight -Video }
} finally { $env:PATH = $pathBefore }

$project = Join-Path $fixture 'job project'
$shared = Join-Path $fixture 'shared hulls'
$manifest = '{"ships":{"warm":{"res":"res://gen/warm.tscn"},"att":{"res":"res://gen/att.tscn"},"target":{"res":"res://gen/target.tscn"}}}'
Put (Join-Path $project 'rules\data\faction_ids.json') ([IO.File]::ReadAllText((Join-Path $repo 'godot\rules\data\faction_ids.json')))
Put (Join-Path $project 'render\hull_table.gd') @'
extends RefCounted
const AI_HULLS := {"sunward|Frigate":"warm", "sunward|Cruiser":"att", "meridian|Cruiser":"target", "hullbreakers|Cruiser":"other"}
'@
Put (Join-Path $project 'bench\look_moments.json') @'
{"rows":[{"id":"keep", "att":["voidsworn","Cruiser"], "tgt":["hegemony","Cruiser"]}, {"id":"skip", "tgt":["corsair","Cruiser"]}]}
'@
Put (Join-Path $project 'gen\manifest.json') '{"rocks":{"keep":"local"}}'
Put (Join-Path $project 'gen\sentinel.txt') 'keep this file'
Put (Join-Path $shared 'gen\manifest.json') $manifest
$scene = @'
[gd_scene format=3]
[sub_resource type="SphereMesh" id="Mesh"]
[node name="Hull" type="MeshInstance3D"]
mesh = SubResource("Mesh")
'@
foreach ($code in 'warm', 'att', 'target') { Put (Join-Path $shared "gen\$code.tscn") $scene }
$empty = Join-Path $fixture 'absent hulls'
$checks = @('-Gpu', '-Project', $project, '-Probe', $probe, '-Tmo', $tmo)
Check 'missing real hulls name only the selected row and warm-up' '^Capture stopped: missing real hulls (?=.*warm)(?=.*att)(?=.*target)(?!.*other).*restore' {
  & $ps5 -NoProfile -File $preflight @checks -Shared $empty
}
Check 'copy from shared build and recheck' '' { & $ps5 -NoProfile -File $preflight @checks -Shared $shared }
if ([IO.File]::ReadAllText((Join-Path $project 'gen\sentinel.txt')) -ne 'keep this file' -or
    (Get-Content (Join-Path $project 'gen\manifest.json') -Raw | ConvertFrom-Json).rocks.keep -ne 'local') {
  throw 'repair changed unrelated checkout content'
}
Check 'ready bench starts with no shared copy needed' '' { & $ps5 -NoProfile -File $preflight @checks -Shared $empty }
$env:LB_ARGS = '--part moments --only skip'
Check 'a selected legacy faction still fails when its real hull is missing' '^Capture stopped: missing real hulls other; restore' {
  & $ps5 -NoProfile -File $preflight @checks -Shared $empty
}
$env:LB_ARGS = '--part moments --only keep'
# Codex sol on PR 2551: the hull table is found by tokens, on any layout, and a brace in a comment never ends it early.
$layouts = @{
  'spaced multi-line table with a brace in a comment' = "extends RefCounted`nconst AI_HULLS  :=  {`n`t`"sunward|Frigate`": `"warm`", # a } here`n`t`"sunward|Cruiser`": `"att`",`n`t`"meridian|Cruiser`": `"target`",`n}`n"
  'typed table with a hash and brace inside a value' = "const AI_HULLS: Dictionary = {`"sunward|Frigate`":`"warm`", `"sunward|Cruiser`":`"att`", `"meridian|Cruiser`":`"target`", `"hullbreakers|Cruiser`":`"a#b}`"}`n"
}
foreach ($name in $layouts.Keys) {
  $alt = Join-Path $fixture ('layout ' + [Math]::Abs($name.GetHashCode()))
  foreach ($f in 'rules\data\faction_ids.json', 'bench\look_moments.json', 'gen\manifest.json') { Put (Join-Path $alt $f) ([IO.File]::ReadAllText((Join-Path $project $f))) }
  foreach ($code in 'warm', 'att', 'target') { Put (Join-Path $alt "gen\$code.tscn") $scene }
  Put (Join-Path $alt 'gen\manifest.json') $manifest
  Put (Join-Path $alt 'render\hull_table.gd') $layouts[$name]
  Check $name '' { & $ps5 -NoProfile -File $preflight -Gpu -Project $alt -Probe $probe -Tmo $tmo -Shared $empty }
}
# Artoo on 2394: an existing local hull with no row must match the shared bytes before it borrows the shared row.
$stale = Join-Path $fixture 'stale project'
foreach ($f in 'rules\data\faction_ids.json', 'render\hull_table.gd', 'bench\look_moments.json') { Put (Join-Path $stale $f) ([IO.File]::ReadAllText((Join-Path $project $f))) }
Put (Join-Path $stale 'gen\manifest.json') '{}'
Put (Join-Path $stale 'gen\target.tscn') ($scene -replace 'SphereMesh', 'BoxMesh')
Check 'older local hull is named and never claimed' '^Capture stopped: local hulls differ from the shared build target.*nothing was overwritten' {
  & $ps5 -NoProfile -File $preflight -Gpu -Project $stale -Probe $probe -Tmo $tmo -Shared $shared
}
if (-not [IO.File]::ReadAllText((Join-Path $stale 'gen\target.tscn')).Contains('BoxMesh') -or
    [IO.File]::ReadAllText((Join-Path $stale 'gen\manifest.json')) -ne '{}') {
  throw 'a differing local hull was overwritten or given the shared row'
}
Check 'unreadable player pack says to export it again' '^Capture stopped: cannot read the installed game pack.*re-export' {
  & $ps5 -NoProfile -File $preflight -Gpu -Pack (Join-Path $install 'Voidsworn.pck') -Probe $probe -Tmo $tmo
}

# Make a tiny pack with the pinned engine, not with a hard-coded binary pack format or a live game export.
Put (Join-Path $project 'project.godot') 'config_version=5'
$makePack = Join-Path $project 'pack_fixture.gd'
Put $makePack @'
extends SceneTree
func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var p := PCKPacker.new()
	if p.pck_start(a[0]) != OK:
		quit(1)
		return
	for f in a.slice(1):
		if p.add_file("res://" + f, "res://" + f) != OK:
			quit(1)
			return
	quit(0 if p.flush() == OK else 1)
'@
$broken = Join-Path $fixture 'missing hulls.pck'
$packed = Join-Path $fixture 'ready.pck'
$files = @('render/hull_table.gd', 'gen/manifest.json', 'gen/warm.tscn', 'gen/att.tscn', 'gen/target.tscn')
function Make-Pack($pck, $entries) {
  $ErrorActionPreference = 'Continue'
  $log = Join-Path $fixture 'pack-build.txt'
  & $tmo 15 $Godot --headless --path $project --script $makePack -- $pck @entries *> $log
  if ($LASTEXITCODE) { throw "could not build the pack fixture; see $log" }
}
Make-Pack $broken $files
Check 'player pack refuses a missing route hull' '^Capture stopped: missing real hulls other; re-export' {
  & $ps5 -NoProfile -File $preflight -Gpu -Pack $broken -Probe $probe -Tmo $tmo
}
Put (Join-Path $project 'gen\other.tscn') $scene
$m = Get-Content -LiteralPath (Join-Path $project 'gen\manifest.json') -Raw | ConvertFrom-Json
$m.ships | Add-Member -NotePropertyName other -NotePropertyValue @{res='res://gen/other.tscn'}
Put (Join-Path $project 'gen\manifest.json') ($m | ConvertTo-Json -Depth 8)
Make-Pack $packed ($files + 'gen/other.tscn')
Check 'ready player pack passes without starting the game' '' {
  & $ps5 -NoProfile -File $preflight -Gpu -Pack $packed -Probe $probe -Tmo $tmo
}
Write-Output 'capture preflight selftest passed'
