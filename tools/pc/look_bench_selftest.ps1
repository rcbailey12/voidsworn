# Windows, CPU only. The real launcher and watchdog run a tiny project from local Git pins.
param([string]$Godot = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe'))
$ErrorActionPreference = 'Stop'
if (-not [IO.File]::Exists($Godot)) { throw "Missing Godot: $Godot" }
$fixture = Join-Path $env:TEMP ('look bench selftest ' + [guid]::NewGuid().ToString('N'))
$seed = Join-Path $fixture 'seed'
$env:USERPROFILE = Join-Path $fixture 'profile'
$env:PC_RUNNER_TEST = '1'
$env:PC_TEST_SPACE_FREE_MB = '200000'
$env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeouts.log'
$env:PC_TEST_SOURCE = $seed
$env:PC_TEST_MIRROR = Join-Path $fixture 'mirror.git'
$env:GODOT_EXE = $Godot
$env:JW_TOOLS = Join-Path $fixture 'tools'
$env:JW_HASHES = ''
$env:JW_NO_JANITOR = '1'
$env:LB_TEST_REAL_TMO = Join-Path $PSScriptRoot 'tmo.bat'
$env:LB_SHIPS = Join-Path $fixture 'no ships'
$env:LB_ARGS = $env:LB_MOMENTS = $env:LB_PRE_RUN = $env:LB_RUN_NAME = $env:LB_SHEETS = $env:LB_VIDEO = ''
$env:PC_RUN_SCRATCH = $env:PC_REAL_PROFILE = $env:PC_GPU_MODE = $env:TMO_FATAL_PATTERN = ''
$env:TMO_REPO = $env:TMO_OUT = $env:TMO_LOG = ''
$env:LB_QUIET = '1'

function Put($Path, $Value) {
  $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
  [IO.File]::WriteAllText($Path, $Value)
}
function Git {
  & git.exe -C $seed @args
  if ($LASTEXITCODE) { throw "Fixture git failed: $args" }
}
function Save-Pin($Name) {
  Git add --all
  Git -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit --quiet -m $Name
  Git rev-parse HEAD
}

Put (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\gpu_go.txt') 'GPU cleared: headless fixture only'
Put (Join-Path $env:JW_TOOLS 'runner_common.ps1') @'
if ($args[0] -ne 'preflight-tools' -or -not $env:GODOT_EXE) { exit 1 }
$envLine = 'set "JW_GODOT=' + $env:GODOT_EXE + '"'
[IO.File]::WriteAllText((Join-Path $args[1] 'tools.cmd'), "@echo off`r`n$envLine`r`nset JW_PIL=fixture-sheet-maker`r`n")
'@
# Keep the real watchdog and job wrapper. Substitute headless for windowed capture and bound a failed regression.
# Stub sheets and skip import in capture-only cases, so they need neither Pillow nor an editor scan.
Put (Join-Path $env:JW_TOOLS 'tmo.bat') (@'
@echo off
setlocal EnableExtensions DisableDelayedExpansion
if "%TMO_STEP%"=="sheets" (
  echo %*
  exit /b 0
)
if "%TMO_STEP:~0,7%"=="import " if "%LB_TEST_SKIP_IMPORT%"=="1" exit /b 0
set "LB_TEST_ARGS=%*"
set "LB_TEST_ARGS=%LB_TEST_ARGS:* =%"
set "LB_TEST_ARGS=%LB_TEST_ARGS:--rendering-method forward_plus=--headless%"
call "%LB_TEST_REAL_TMO%" 20 %LB_TEST_ARGS%
exit /b %ERRORLEVEL%
'@ -replace '\r?\n', "`r`n")

Put (Join-Path $seed 'godot\project.godot') 'config_version=5'
Put (Join-Path $seed 'godot\bench\capture_hulls.gd') "extends SceneTree`nfunc _init() -> void:`n`tprint(`"CAPTURE_PREFLIGHT OK`")`n`tquit()`n"
Put (Join-Path $seed 'godot\bench\look_moments.json') '{}'
Put (Join-Path $seed 'godot\tools\picture_provenance.gd') 'extends RefCounted'
Put (Join-Path $seed 'godot\bench\look_bench.tscn') @'
[gd_scene format=3]
[ext_resource type="Script" path="res://bench/look_bench.gd" id="1"]
[node name="Bench" type="Node"]
script = ExtResource("1")
'@
$tool = Join-Path $seed 'godot\bench\look_bench.gd'
$table = Join-Path $seed 'godot\render\hull_table.gd'
Put $tool @'
extends Node
const HT = preload("res://render/hull_table.gd")
const EXAMPLE = "HT.string_only()"
# HT.comment_only()
func _ready() -> void:
    HT.wing_span()
    var args := OS.get_cmdline_user_args()
    var out := args[args.find("--out") + 1]
    var bench := FileAccess.open(out.path_join("bench.json"), FileAccess.WRITE)
    bench.store_string("{}")
    bench.close()
    print("LOOK_BENCH_DONE")
    get_tree().quit()
'@
Put $table "extends RefCounted`n# static func wing_span() -> float:`nfunc wing_span() -> float:`n`treturn 2.0`n"
Git init --quiet
Git config core.autocrlf false
$older = Save-Pin 'old hull API'
Put (Join-Path $seed 'docs\shots\look_bench\BASELINE.txt') "$older`n"
Put $table "extends RefCounted`nstatic func wing_span() -> float:`n`treturn 2.0`n"
$good = Save-Pin 'matching hull API'
Put (Join-Path $seed 'godot\broken_game.gd') "extends Node`nfunc broken_game(`n"
Put (Join-Path $seed 'godot\project.godot') "config_version=5`n`n[autoload]`nBrokenGame=`"*res://broken_game.gd`"`n"
$badGame = Save-Pin 'broken game script'
Put $tool ([IO.File]::ReadAllText($tool) + "`nfunc broken_tool(`n")
$badTool = Save-Pin 'broken tool script'
Git clone --quiet --bare $seed $env:PC_TEST_MIRROR

function Run-Bench($After, $Before, $ToolPin) {
  $env:LB_TOOL_REF = $ToolPin
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $After $Before
  $seconds = $clock.Elapsed.TotalSeconds
  if ($LASTEXITCODE -eq 0 -or $seconds -ge 60) { throw "Expected non-zero within 60 s, got $LASTEXITCODE in $seconds s. See $fixture" }
  [pscustomobject]@{ Output = $output -join "`n"; Seconds = $seconds }
}
function Check-ParseFailure($Label, $Pin, $ToolPin, $LogName, $ScriptName) {
  $result = Run-Bench $Pin 'none' $ToolPin
  $run = Join-Path $env:LB_HOME ('runs\' + $Pin.Substring(0,8))
  $log = [IO.File]::ReadAllText((Join-Path $run $LogName))
  if ($log -notmatch 'SCRIPT ERROR: Parse Error:' -or $log -notmatch [regex]::Escape($ScriptName) -or
      $log -notmatch 'STOPPING .*FATAL (?:SCRIPT ERROR|Parse Error)' -or $log -notmatch 'kill verified: all .* processes gone' -or
      [IO.File]::Exists((Join-Path $run 'DONE.txt'))) { throw "Missing parse failure or verified kill. See $run\$LogName" }
  Write-Output ('PASS {0} ({1:N2} seconds)' -f $Label, $result.Seconds)
}

$beforeShort = $older.Substring(0,8)
$afterShort = $good.Substring(0,8)

# A matching name is not a cache hit when the completed run came from another pin.
$env:LB_HOME = Join-Path $fixture 'wrong pin'
$env:LB_RUN_NAME = 'named-after'
$env:LB_TOOL_REF = $good
$env:LB_TEST_SKIP_IMPORT = '1'
$cached = Join-Path $env:LB_HOME "runs\$env:LB_RUN_NAME"
$marker = Join-Path $cached 'DONE.txt'
$cachedPin = "$afterShort `r`n"
Put $marker $cachedPin
Put (Join-Path $cached 'bench.json') '{}'
$output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $older 'none'
$code = $LASTEXITCODE
$sheetLogPath = Join-Path $env:LB_HOME "sheets\$env:LB_RUN_NAME\sheets_log.txt"
$sheetLog = if ([IO.File]::Exists($sheetLogPath)) { [IO.File]::ReadAllText($sheetLogPath) }
if ($code -eq 0 -or ($output -join "`n") -notmatch "game commit $older is missing hull_table\.gd functions: wing_span" -or
    [IO.Directory]::Exists((Join-Path $env:LB_HOME 'sheets')) -or
    [IO.File]::ReadAllText($marker) -cne $cachedPin) {
  throw "Expected AFTER $beforeShort to fail compatibility without reusing cache $afterShort. Got exit ${code}: $sheetLog $($output -join ' '). See $fixture"
}
Write-Output 'PASS same-name wrong-pin AFTER still checks compatibility and leaves the old run intact'
$env:LB_RUN_NAME = ''

# Omit BEFORE so the tool resolves its accepted baseline. Only the completed run is reusable.
$env:LB_HOME = Join-Path $fixture 'cached baseline'
$env:LB_TEST_SKIP_IMPORT = '1'
$env:LB_TOOL_REF = $good
$env:LB_RUN_NAME = 'named-after'
$cached = Join-Path $env:LB_HOME "runs\$beforeShort"
Put (Join-Path $cached 'DONE.txt') $beforeShort
Put (Join-Path $cached 'bench.json') '{}'
$oldAfter = Join-Path $env:LB_HOME "runs\$env:LB_RUN_NAME"
$oldAfterMarker = Join-Path $oldAfter 'DONE.txt'
Put $oldAfterMarker $beforeShort
Put (Join-Path $oldAfter 'bench.json') '{}'
$afterName = "${env:LB_RUN_NAME}_$afterShort"
$freshAfter = Join-Path $env:LB_HOME "runs\$afterName"
$output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $good
if ($LASTEXITCODE -ne 0) {
  throw "Expected default comparison to reuse completed BEFORE, got exit ${LASTEXITCODE}: $($output -join ' '). See $fixture"
}
$status = [IO.File]::ReadAllText((Join-Path $env:LB_HOME 'status.txt'))
$sheets = Join-Path $env:LB_HOME "sheets\${beforeShort}_vs_$afterName"
$sheetLog = [IO.File]::ReadAllText((Join-Path $sheets 'sheets_log.txt'))
if (-not $status.Contains("reuse $cached") -or [IO.File]::Exists((Join-Path $cached 'bench_log.txt')) -or
    [IO.File]::ReadAllText($oldAfterMarker) -cne $beforeShort -or [IO.File]::Exists((Join-Path $oldAfter 'bench_log.txt')) -or
    [IO.File]::ReadAllText((Join-Path $freshAfter 'DONE.txt')).Trim() -cne $afterShort -or
    -not [IO.File]::Exists((Join-Path $sheets 'DONE.txt')) -or -not $sheetLog.Contains("--before `"$cached`"") -or
    -not $sheetLog.Contains("--after `"$freshAfter`" --before") -or -not $sheetLog.Contains("--label-after $afterShort")) {
  throw "Expected fresh AFTER in a separate folder and cached BEFORE to reach the sheet maker. See $fixture"
}
Write-Output 'PASS default comparison reuses matching cached BEFORE and captures compatible AFTER in a separate folder'
$env:LB_RUN_NAME = ''

$env:LB_HOME = Join-Path $fixture 'batch'
$rejected = Run-Bench $good $older $good
if ($rejected.Output -notmatch "game commit $older is missing hull_table\.gd functions: wing_span\. Use an LB_TOOL_REF" -or
    [IO.Directory]::Exists((Join-Path $env:LB_HOME 'runs'))) { throw "Incompatible BEFORE did not stop both pins before Godot. See $fixture" }
Write-Output 'PASS incompatible BEFORE names the missing static function before either pin launches'

$env:LB_TEST_SKIP_IMPORT = '0'
Check-ParseFailure 'game parse error stops import' $badGame $good 'import.txt' 'broken_game.gd'
$env:LB_TEST_SKIP_IMPORT = '1'
Check-ParseFailure 'tool parse error stops capture' $good $badTool 'bench_log.txt' 'look_bench.gd'
Write-Output "PASS look bench selftest. Logs: $fixture"
