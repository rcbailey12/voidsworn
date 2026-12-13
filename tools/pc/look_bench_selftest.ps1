# Windows, CPU only. The real launcher and watchdog run a tiny project from local Git pins.
param([string]$Godot = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe'))
$ErrorActionPreference = 'Stop'
if (-not [IO.File]::Exists($Godot)) { throw "Missing Godot: $Godot" }
$fixture = Join-Path $env:TEMP ('lb ' + [guid]::NewGuid().ToString('N').Substring(0,12))
$seed = Join-Path $fixture 'seed'
$env:USERPROFILE = Join-Path $fixture 'profile'
$env:PC_RUNNER_TEST = '1'
$env:PC_TEST_SPACE_FREE_MB = '200000'
$env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeouts.log'
$env:PC_TEST_SOURCE = $seed
$env:PC_TEST_HELPER = '1'
$env:PC_TEST_HELPER_VT = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$env:PC_TEST_SLOT_OWNER_PID = "$PID"
$env:PC_TEST_MIRROR = Join-Path $env:PC_TEST_HELPER_VT 'repo-mirror.git'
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
$env:LB_FRESH = $env:OJ_OUT = $env:OJ_REPO = $env:CODEX_SLOT_ATTEMPT = $env:PC_GPU_QUEUE_TOKEN = ''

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
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run_timeout.ps1') -Destination $env:JW_TOOLS
# Keep the real watchdog and job wrapper. Substitute headless for windowed capture and bound a failed regression.
# Stub sheets and skip import in capture-only cases, so they need neither Pillow nor an editor scan.
Put (Join-Path $env:JW_TOOLS 'tmo.bat') (@'
@echo off
setlocal EnableExtensions DisableDelayedExpansion
if "%TMO_STEP%"=="sheets" (
  if not "%PC_GPU_MODE%"=="none" exit /b 99
  echo %*
  exit /b 0
)
if "%TMO_STEP:~0,7%"=="import " if not "%PC_GPU_MODE%"=="none" exit /b 99
if defined TMO_SHARED_RENDER_OUT if defined PC_GPU_MODE exit /b 99
if defined TMO_SHARED_RENDER_OUT if "%LB_FRESH%"=="1" (
  if not defined LB_IMPORT_OWNER_PID exit /b 98
  if "%LB_TEST_RELAY%"=="hold" exit /b 126
  echo DISK_OK fixture after_bench_import
  echo GPU admit fixture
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
Put (Join-Path $seed 'tools\pc\jobs\look_bench_sheets.py') '# fixture'
Put (Join-Path $seed 'tools\picture_provenance.py') '# fixture'
Put (Join-Path $seed 'tools\picture_font.json') '{}'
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

# Two clip arms have different output homes but use their parent's current pin and its one import.
$head = Join-Path $PSScriptRoot 'jobs\opus_job_head.ps1'
$env:OJ_OUT = Join-Path $env:PC_TEST_HELPER_VT 'clips\out_test'
$null = [IO.Directory]::CreateDirectory($env:OJ_OUT)
$env:OJ_SLOTS = '1'
$env:OJ_SLOT_KIND = 'gpu'
& $head slot $env:OJ_OUT clips $good
if ($LASTEXITCODE) { throw 'clip slot setup failed' }
$env:OJ_REPO = [IO.File]::ReadAllText((Join-Path $env:OJ_OUT 'slot_repo.txt')).Trim()
$env:LB_TOOL_REF = $good
$env:LB_TEST_SKIP_IMPORT = '0'
try {
  foreach ($leg in 'off','all') {
    $env:LB_HOME = Join-Path $fixture "clip-$leg"
    $output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $good 'none'
    if ($LASTEXITCODE) { throw "clip $leg failed: $output. See $fixture" }
    $status = [IO.File]::ReadAllText((Join-Path $env:LB_HOME 'status.txt'))
    if ($status -notmatch 'slot repo reused from the active job' -or
        $status -notmatch 'checkout start gpu=none' -or $status -notmatch 'render [0-9a-f]+ start gpu=watchdog' -or
        $status -notmatch 'sheets end gpu=none exit=0' -or
        (Test-Path -LiteralPath (Join-Path $env:LB_HOME 'repo')) -or (Test-Path -LiteralPath (Join-Path $env:LB_HOME 'tool'))) {
      throw "clip $leg did not use the shared job checkout and scoped steps. See $fixture"
    }
    $expectedImport = if ($leg -eq 'off') { 'exit=0' } else { 'reused' }
    if ($status -notmatch "import end gpu=none $expectedImport") { throw "clip $leg did not log $expectedImport. See $fixture" }
    & $head slotcheck $env:OJ_OUT
    if ($LASTEXITCODE) { throw 'clip released a borrowed lease' }
  }
  $env:LB_HOME = Join-Path $fixture 'wrong borrowed pin'
  $output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $older 'none'
  if ($LASTEXITCODE -eq 0 -or (git -C $env:OJ_REPO rev-parse HEAD) -ne $good) { throw 'borrowed checkout moved to a different pin' }
} finally { & $head slotrelease $env:OJ_OUT }
Write-Output 'PASS two clip arms borrow one checkout and import, without switching or releasing the caller slot'

# An isolated local relay stub verifies that cleanup waits for the strict receipt, and that outputs are not deleted.
Put (Join-Path $env:JW_TOOLS 'relay_push.ps1') @'
param($Job,$Attempt,$Mode,[switch]$RequireAllFiles)
if (-not $RequireAllFiles -or $env:PC_GPU_MODE -ne 'none' -or -not (Test-Path (Join-Path $Attempt 'DONE.txt'))) { exit 99 }
if ($env:LB_TEST_RELAY -eq 'missing' -and $Job -eq 'look-bench-runs') { exit 1 }
'relayed: 2 file(s); 0 over 10 MB listed as skipped'
'@
$env:LB_FRESH = '1'
foreach ($verdict in 'hold','missing','confirmed') {
  $env:LB_HOME = Join-Path $fixture "fresh-$verdict"
  $env:LB_TEST_RELAY = $verdict
  $output = & (Join-Path $PSScriptRoot 'jobs\look_bench.bat') $good 'none'
  $code = $LASTEXITCODE
  $status = [IO.File]::ReadAllText((Join-Path $env:LB_HOME 'status.txt'))
  if ($verdict -eq 'hold') {
    if ($code -ne 126 -or $status -notmatch 'done FAILED: GPU or disk admission hold' -or $status -match 'FAILED: render') {
      throw "Expected a fresh bench admission hold, got $code. See $fixture"
    }
    continue
  }
  if ($status -notmatch '(?s)import end gpu=none exit=0.*DISK_OK fixture after_bench_import.*GPU admit fixture') {
    throw "Fresh bench status lacks import progress or admission. See $fixture"
  }
  $scratch = [IO.File]::ReadAllText((Join-Path $env:LB_HOME 'scratch_path.txt')).Trim()
  $run = Join-Path $env:LB_HOME "runs\$afterShort\bench.json"
  $sheets = Join-Path $env:LB_HOME "sheets\$afterShort\DONE.txt"
  if (-not (Test-Path $run) -or -not (Test-Path $sheets)) { throw "fresh job lost results. See $fixture" }
  if ($verdict -eq 'missing') {
    if ($code -eq 0 -or -not (Test-Path (Join-Path $scratch 'repo\godot\.godot'))) { throw 'unproven relay did not keep the private checkout and cache' }
  } elseif ($code -ne 0 -or (Test-Path $scratch)) { throw "verified relay did not remove only the private copy. See $fixture" }
}
Write-Output 'PASS off-slot checkout and cache are removed only after a verified relay; results stay'
Write-Output "PASS look bench selftest. Logs: $fixture"
