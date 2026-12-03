# Refs #2458. Runs without credentials, a checkout, or the installed game. Pass -Godot for the engine proof.
param([string]$Godot = $env:GODOT)
$ErrorActionPreference = 'Stop'
if (-not $Godot) {
  $candidate = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe'
  if (Test-Path -LiteralPath $candidate -PathType Leaf) { $Godot = $candidate }
}
if ($Godot) { $Godot = (Get-Command $Godot -CommandType Application).Source }
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$fixture = Join-Path $temp ('runner-profile-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
$common = Join-Path $fixture 'runner_common.ps1'
foreach ($name in @('runner_common.ps1', 'run_timeout.ps1')) {
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination $fixture
}
function Write-Fixture($path, $content) {
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $path))
  [IO.File]::WriteAllText($path, $content)
}
function Assert-Test($ok, $detail) { if (-not $ok) { throw $detail } }
# Simulate the CIM results used by the real Test-RyanPlaying, without starting or closing Ryan's game.
function Get-CimInstance {
  @(
    [pscustomobject]@{ Name = 'Voidsworn.exe'; ThreadCount = 0; CommandLine = '' }
    [pscustomobject]@{ Name = 'Godot.exe'; ThreadCount = 5; CommandLine = 'Godot.exe --headless --script res://test/profile_test.gd' }
  )
  if ($env:FIX_PROFILE_ACTION -like 'playing*') {
    [pscustomobject]@{ Name = 'Voidsworn QA.exe'; ThreadCount = 3; CommandLine = '"C:\another folder\Voidsworn QA.exe"' }
  }
}
function Run-GuardCase($name, $expectedExit, $expectedLog, [switch]$Checks) {
  $env:FIX_PROFILE_ACTION = $name
  $out = Join-Path $fixture ('out-' + $name)
  $null = [IO.Directory]::CreateDirectory($out)
  & $common init $out fixture/profile | Out-Null
  Assert-Test ($LASTEXITCODE -eq 0) 'init failed'
  & $common scratch $out (Join-Path $fixture 'project') | Out-Null
  Assert-Test ($LASTEXITCODE -eq 0) 'scratch setup failed'
  $env:PC_RUN_SCRATCH = [IO.File]::ReadAllText((Join-Path $out 'scratch_path.txt')).Trim()
  & $common agent-run $out codex_issue.bat | Out-Null
  $code = $LASTEXITCODE
  if ($Checks) {
    Assert-Test ($code -eq 0) "$name failed before the check phase"
    & $common checks-run $out codex_issue.bat | Out-Null
    $code = $LASTEXITCODE
  }
  $result = [IO.File]::ReadAllText((Join-Path $out 'result.txt'))
  Assert-Test ($code -eq $expectedExit -and $result -match $expectedLog) "$name guard exit $code : $result"
  if ($code -ne 0) {
    $state = [IO.File]::ReadAllText((Join-Path $out 'status.json')) | ConvertFrom-Json
    Assert-Test ($state.status -eq 'failed') "$name failed run was not stopped"
  } else {
    $agentExit = [IO.File]::ReadAllText((Join-Path $out 'exit.txt')).Trim()
    Assert-Test ($agentExit -eq '23') "$name stub agent exit was $agentExit, expected 23"
  }
}
$saved = @{}
foreach ($name in @('APPDATA', 'LOCALAPPDATA', 'PC_RUN_TEMP', 'PC_RUN_SCRATCH', 'PC_RUNNER_TEST', 'PC_TEST_PROFILE_PLAYING',
    'FIX_PROFILE_ACTION', 'FIX_PROFILE_PLAYER', 'FIX_GODOT', 'PC_TEST_AGENT_SETUP_FAIL_FILE')) {
  $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
$passed = $false
try {
  $env:APPDATA = Join-Path $fixture 'player roaming'
  $env:LOCALAPPDATA = Join-Path $fixture 'player local'
  $env:PC_RUN_TEMP = Join-Path $fixture 'scratch'
  $env:PC_RUNNER_TEST = '1'
  $env:PC_TEST_PROFILE_PLAYING = '1'
  $env:FIX_GODOT = $Godot
  $env:PC_TEST_AGENT_SETUP_FAIL_FILE = Join-Path $fixture 'orphan-pids.txt'
  $null = [IO.Directory]::CreateDirectory($env:PC_RUN_TEMP)
  $env:FIX_PROFILE_PLAYER = Join-Path $env:APPDATA 'Godot\app_userdata\Voidsworn'
  $log = Join-Path $env:FIX_PROFILE_PLAYER 'logs\godot.log'
  $save = Join-Path $env:FIX_PROFILE_PLAYER 'voidsworn_career.json.bak'
  $bake = Join-Path $env:FIX_PROFILE_PLAYER 'world_bakes\v3\sky.cache'
  $oldLog = "prior test at: run (res://fx/test/death_spawn_check.gd:7)`n"
  Write-Fixture $log $oldLog
  Write-Fixture $save 'player save'
  Write-Fixture $bake 'player cache'
  foreach ($name in @('windows_release_x86_64.exe', 'windows_release_x86_64_console.exe')) {
    Write-Fixture (Join-Path $env:APPDATA "Godot\export_templates\4.7.2.stable\$name") $name
  }
  Write-Fixture (Join-Path $fixture 'codex_issue.bat') @'
@echo off
if "%~1"=="agent-smoke" goto :checks
if not "%~1"=="agent-profile" exit /b 98
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0agent.ps1" agent
exit /b %ERRORLEVEL%
:checks
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0agent.ps1" checks
if not "%ERRORLEVEL%"=="23" exit /b 99
> "%O%\smoke_exit.txt" echo 0
exit /b 0
'@
  Write-Fixture (Join-Path $fixture 'agent.ps1') @'
param([string]$Phase)
$ErrorActionPreference = 'Stop'
if ($env:FIX_PROFILE_ACTION -eq 'orphan') {
  $child = Start-Process -FilePath powershell.exe -ArgumentList '-NoProfile -Command "Start-Sleep -Seconds 30"' -WindowStyle Hidden -PassThru
  [IO.File]::WriteAllText($env:PC_TEST_AGENT_SETUP_FAIL_FILE, "$PID $($child.Id)")
  $null = $child.WaitForExit(30000)
  exit 23
}
$expected = Join-Path $env:PC_RUN_SCRATCH 'agent-profile'
if ($env:APPDATA -ne $expected -or $env:LOCALAPPDATA -ne $expected) { throw 'agent inherited the wrong profile' }
if ($env:TEMP -ne $env:PC_RUN_SCRATCH -or $env:TMP -ne $env:TEMP -or $env:TMPDIR -ne $env:TEMP) { throw 'agent inherited the wrong TEMP' }
if ($Phase -eq 'agent' -and $env:PC_CODEX_GPU_FAILURE -ne (Join-Path $env:PC_RUN_SCRATCH 'gpu_failure_kind.txt')) {
  throw 'agent did not inherit the GPU timeout receipt path for this attempt'
}
if ($Phase -eq 'agent' -and (Test-Path -LiteralPath (Join-Path $expected 'Godot\app_userdata'))) { throw 'player data was copied into the profile' }
foreach ($name in @('windows_release_x86_64.exe', 'windows_release_x86_64_console.exe')) {
  if ([IO.File]::ReadAllText((Join-Path $expected "Godot\export_templates\4.7.2.stable\$name")) -ne $name) { throw 'missing export template' }
}
if ($Phase -eq 'agent' -and $env:FIX_PROFILE_ACTION -eq 'clean' -and $env:FIX_GODOT) {
  $env:FIX_EXPECTED_USER_DIR = Join-Path $expected 'Godot\app_userdata\Voidsworn'
  $output = @(& $env:FIX_GODOT --headless --path (Join-Path $PSScriptRoot 'project') --quit-after 120 --script res://test/profile_test.gd)
  if ($LASTEXITCODE -ne 0 -or ($output -join "`n") -notmatch 'PASS direct Godot user dir' -or $output -cmatch '^\s*(?:\x1b\[[0-9;]*m)*SCRIPT ERROR:') { throw ($output -join "`n") }
  if (-not (Test-Path -LiteralPath (Join-Path $env:FIX_EXPECTED_USER_DIR 'profile_probe.txt')) -or
      -not (Test-Path -LiteralPath (Join-Path $env:FIX_EXPECTED_USER_DIR 'logs\godot.log'))) { throw 'Godot did not write both files in its own user folder' }
}
$log = Join-Path $env:FIX_PROFILE_PLAYER 'logs\godot.log'
$own = 'Godot.exe --headless --path "' + $env:PC_RUN_SCRATCH + '\project" --script res://fx/test/death_spawn_check.gd'
switch ($env:FIX_PROFILE_ACTION + '-' + $Phase) {
  { $_ -in @('quiet-leak-agent', 'checks-leak-checks') } {
    [IO.File]::AppendAllText($log, "$own`n")
    [IO.File]::WriteAllText((Join-Path $env:FIX_PROFILE_PLAYER 'voidsworn_career.json.bak'), 'changed save')
    [IO.File]::Delete((Join-Path $env:FIX_PROFILE_PLAYER 'world_bakes\v3\sky.cache'))
    [IO.File]::WriteAllText((Join-Path $env:FIX_PROFILE_PLAYER 'world_bakes\v3\sun.cache'), 'new cache')
  }
  playing-agent {
    [IO.File]::Move($log, (Join-Path (Split-Path -Parent $log) 'godot2026-11-30T18.50.38.log'))
    [IO.File]::WriteAllText($log, "gameplay only (res://main/main.gd:32)`n")
    [IO.File]::AppendAllText((Join-Path $env:FIX_PROFILE_PLAYER 'voidsworn_career.json.bak'), 'play')
    [IO.File]::WriteAllText((Join-Path $env:FIX_PROFILE_PLAYER 'world_bakes\v3\sky.cache'), 'updated cache during play')
  }
  playing-leak-checks {
    [IO.File]::AppendAllText($log, "$own`n")
  }
}
exit 23
'@
  Write-Fixture (Join-Path $fixture 'project\project.godot') @'
config_version=5
[application]
config/name="Voidsworn profile fixture"
config/use_custom_user_dir=true
config/custom_user_dir_name="Godot/app_userdata/Voidsworn"
[debug]
file_logging/enable_file_logging=true
'@
  Write-Fixture (Join-Path $fixture 'project\test\profile_test.gd') @'
extends SceneTree

func _initialize() -> void:
	var expected := OS.get_environment("FIX_EXPECTED_USER_DIR").replace("\\", "/")
	if OS.get_user_data_dir().replace("\\", "/") != expected:
		quit(1)
		return
	var marker := FileAccess.open("user://profile_probe.txt", FileAccess.WRITE)
	if marker == null:
		quit(2)
		return
	marker.store_string("isolated")
	marker.close()
	print("PASS direct Godot user dir")
	quit(0)
'@
  Run-GuardCase clean 0 'game profile guard passed \(post-agent checks\)' -Checks
  Assert-Test (([IO.File]::ReadAllText($log) -ceq $oldLog) -and ([IO.File]::ReadAllText($save) -ceq 'player save') -and
    ([IO.File]::ReadAllText($bake) -ceq 'player cache')) 'clean agent changed the player profile'
  if ($Godot) { Write-Output 'PASS real headless Godot writes its log and user:// file only in the agent profile' }
  else { Write-Output 'SKIP real engine proof: pass -Godot or set GODOT. Profile and guard fixture checks still run.' }

  $ownedChange = 'guard FAILED, changed: logs\\godot\.log'
  Run-GuardCase quiet-leak 14 $ownedChange
  Run-GuardCase orphan 14 'fixture setup failed after the agent and its grandchild started'
  foreach ($processId in ([IO.File]::ReadAllText($env:PC_TEST_AGENT_SETUP_FAIL_FILE) -split ' ')) {
    Assert-Test (-not (Get-Process -Id $processId -ErrorAction SilentlyContinue)) "orphan process $processId survived failure"
  }
  $treeLog = [IO.File]::ReadAllText((Join-Path $fixture 'out-orphan\result.txt'))
  Assert-Test ($treeLog -match '(?s)agent tree verified empty .* [3-9] processes accounted for.*Failed step: agent-run') "agent tree cleanup was not verified before reporting failure: $treeLog"
  $env:PC_TEST_AGENT_SETUP_FAIL_FILE = ''
  Write-Output 'PASS failed setup kills the agent batch, its child and grandchild before recording failed'
  Write-Fixture $log $oldLog
  Write-Fixture $save 'player save'
  Write-Fixture $bake 'player cache'
  Run-GuardCase checks-leak 14 $ownedChange -Checks
  $playingReport = 'game profile isolated \({0}\): Ryan was playing\. No log evidence names this run\. Saves and world_bakes were not verified\.'
  Run-GuardCase playing 0 (($playingReport -f 'agent') + '(?s:.*)' + ($playingReport -f 'post-agent checks')) -Checks
  $playingResult = [IO.File]::ReadAllText((Join-Path $fixture 'out-playing\result.txt'))
  Assert-Test ($playingResult -notmatch 'game profile guard passed') 'playing run must not report a full guard pass'
  Run-GuardCase playing-leak 14 $ownedChange -Checks

  # Both lanes see the same baseline and the same script name. Only the checkout
  # in the command line identifies the leaking lane. A rotated old log is not new evidence.
  . $common cleanup-library
  . (Join-Path $fixture 'run_timeout.ps1') -LibraryOnly
  $env:FIX_PROFILE_ACTION = ''
  $out = Join-Path $fixture 'out-clean'
  $laneA = Join-Path $fixture 'lane a\repo'
  $laneB = Join-Path $fixture 'lane b\repo'
  $runA = New-GameProfileGuard 'a' $laneA $null
  $runB = New-GameProfileGuard 'b' $laneB $null
  $leak = Join-Path (Split-Path -Parent $log) 'godot2026-12-02T08.11.42.log'
  Write-Fixture $leak ('Godot.exe --headless --path "' + $laneB + '\godot" --script res://fx/test/death_spawn_check.gd')
  [IO.File]::AppendAllText($log, "ERROR at: run (res://fx/test/death_spawn_check.gd:7)`n")
  Assert-GameProfileUnchanged $runA 'lane A'
  $failure = ''
  try { Assert-GameProfileUnchanged $runB 'lane B' } catch { $failure = $_.Exception.Message }
  Assert-Test ($failure -match 'guard FAILED, changed: logs\\godot2026-12-02T08\.11\.42\.log') 'other lane did not own its rotated log'
  $runB = New-GameProfileGuard 'next b' $laneB $null
  [IO.File]::Move($leak, (Join-Path (Split-Path -Parent $log) 'godot2026-12-02T08.12.02.log'))
  Assert-GameProfileUnchanged $runB 'next lane B'
  Write-Output 'PASS two lanes can share a baseline. A new checkout-qualified log fails only its owner. Rotation alone does not fail the next run.'

  $playerLog = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Godot\app_userdata\Voidsworn\logs\godot.log'
  $failure = ''
  try { $null = New-GodotProfile 'Godot-fixture.exe' ('--headless --log-file "' + $playerLog + '"') }
  catch { $failure = $_.Exception.Message }
  Assert-Test ($failure -match 'log path points into the player profile') 'the watchdog did not refuse an explicit player log path'
  Write-Output 'PASS the watchdog rejects an explicit log destination in the player profile before starting Godot.'
  $passed = $true
} finally {
  foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
  if ($passed -and (Split-Path -Parent $fixture) -eq $temp) { Remove-Item -LiteralPath $fixture -Recurse -Force }
  else { Write-Output "Fixture kept in $fixture" }
}
