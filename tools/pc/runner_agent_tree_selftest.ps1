# Refs #2781. Windows proof using the real runner and watchdog with a local stand-in agent.
param([string]$Python = 'python.exe')
$ErrorActionPreference = 'Stop'
$common = Join-Path $PSScriptRoot 'runner_common.ps1'
. $common cleanup-library
. (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
Initialize-RunTree
$env:AGENT_TREE_PYTHON = (Get-Command $Python -CommandType Application | Select-Object -First 1).Source
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$fixture = Join-Path $temp ('runner-agent-tree-' + [guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($fixture)
$passed = $false

function Assert-Test($ok, $message) { if (-not $ok) { throw $message } }
function Wait-Marker($path, $supervisor, $out) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    if ($supervisor.HasExited) { throw "agent setup exited $($supervisor.ExitCode) before Python started" }
    if ($clock.Elapsed.TotalSeconds -ge 15) {
      $state = Read-AgentPhaseState $out
      $job = [RunnerStep]::OpenAgentJob((Get-AgentJobName $out $state.run))
      $names = if ($job) {
        try { $job.ActivePids() | ForEach-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue } | ForEach-Object ProcessName }
        finally { $job.Dispose() }
      }
      $detail = Read "$path.nested"
      throw "Python did not start, Job Object members: $($names -join ', '). $detail"
    }
    Start-Sleep -Milliseconds 50
  }
}
function Start-Supervisor($out) {
  $start = [Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'powershell.exe'))
  $start.Arguments = "-NoProfile -ExecutionPolicy Bypass -File $(Quote $common) agent-run $(Quote $out) codex_issue.bat"
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  return [Diagnostics.Process]::Start($start)
}
function Run-Case($case) {
  $out = Join-Path $fixture $case
  $null = [IO.Directory]::CreateDirectory($out)
  $env:TMO_OUT = $out
  $env:TMO_LOG = Join-Path $out 'log.txt'
  $env:AGENT_TREE_RELEASE = Join-Path $out 'release'
  $env:AGENT_TREE_READY = Join-Path $out 'python-pid.txt'
  & $common init $out codex/issue-2781 | Out-Null
  Assert-Test ($LASTEXITCODE -eq 0) 'fixture init failed'
  if ($case -eq 'setup-failure') {
    # The final setup step cannot write the exit receipt, even though the agent really started.
    $null = [IO.Directory]::CreateDirectory((Join-Path $out 'exit.txt'))
  }
  & $common scratch $out (Join-Path $fixture 'checkout') | Out-Null
  Assert-Test ($LASTEXITCODE -eq 0) 'fixture scratch failed'
  $env:PC_RUN_SCRATCH = Read (Join-Path $out 'scratch_path.txt')
  $supervisor = Start-Supervisor $out
  $members = @()
  try {
    Wait-Marker $env:AGENT_TREE_READY $supervisor $out
    $state = Read-AgentPhaseState $out
    $job = [RunnerStep]::OpenAgentJob((Get-AgentJobName $out $state.run))
    Assert-Test ($null -ne $job) 'agent started without its Job Object'
    try {
      $members = @(foreach ($member in $job.ActivePids()) {
        try {
          $p = [Diagnostics.Process]::GetProcessById($member)
          $null = $p.Handle # Pin the original identity, even if a PID is reused.
          $p
        } catch [ArgumentException] { } # A short-lived polling helper can exit during enumeration.
      })
    } finally { $job.Dispose() } # Do not keep kill-on-close alive in the supervisor crash test.
    $pythonPid = [int](Read $env:AGENT_TREE_READY)
    Assert-Test ($members.Id -contains $pythonPid) 'live Python grandchild was outside the Job Object'
    Assert-Test (@($members | Where-Object ProcessName -eq 'cmd').Count -ge 2) 'missing the live batch wrappers'

    switch ($case) {
      setup-failure { Put $env:AGENT_TREE_RELEASE 'let the wrapper exit and trigger the receipt write' }
      'runner-failure-no-receipt' {
        [IO.File]::Delete((Join-Path $out 'agent_tree_start.txt'))
        & $common finish $out 14 '' dry 0 | Out-Null
        Assert-Test ($LASTEXITCODE -eq 0) 'finish failed without the start receipt'
        Assert-Test (@($members | Where-Object { -not $_.HasExited }).Count -eq 0) 'finish returned before the unrecorded tree stopped'
      }
      runner-failure {
        & $common finish $out 14 '' dry 0 | Out-Null
        Assert-Test ($LASTEXITCODE -eq 0) 'finish failed'
        Assert-Test ((Read-AgentPhaseState $out).status -eq 'failed') 'finish did not publish failure'
        Assert-Test (@($members | Where-Object { -not $_.HasExited }).Count -eq 0) 'finish published failure before exit'
      }
      ended-status {
        $status = Join-Path $out 'status.json'
        $state.status = 'failed'
        $state.reason = 'fixture ended the run outside the runner'
        Put "$status.tmp" ($state | ConvertTo-Json)
        [IO.File]::Replace("$status.tmp", $status, "$status.previous")
      }
      supervisor-crash { $supervisor.Kill() }
    }
    Assert-Test ($supervisor.WaitForExit(15000)) "$case supervisor did not exit"
    if ($case -eq 'supervisor-crash') {
      & $common finish $out 14 '' dry 0 | Out-Null
      Assert-Test ($LASTEXITCODE -eq 0) 'crash finalization failed'
      Assert-Test (@($members | Where-Object { -not $_.HasExited }).Count -eq 0) 'crash finalization published failure before exit'
    } else { Assert-Test ($supervisor.ExitCode -eq 14) "$case supervisor did not report exit 14" }
    foreach ($p in $members) { Assert-Test ($p.WaitForExit(1000)) "$case left $($p.ProcessName) PID $($p.Id) alive" }
    $state = Read-AgentPhaseState $out
    Assert-Test ($state.status -eq 'failed') "$case did not end failed"
    $result = Read (Join-Path $out 'result.txt')
    if ($case -eq 'setup-failure') {
      Assert-Test ($state.reason -match 'exit\.txt') 'setup failure did not come from the exit receipt write'
      Assert-Test ($result -match 'agent phase root exited 37') 'the child exit code was not logged'
      Assert-Test ($result -match 'fixture agent stopped before it could write a receipt') 'the child output tail was not logged'
    }
    if ($case -ne 'supervisor-crash') {
      Assert-Test ($result -match "agent tree verified empty.*terminated PIDs [\d, ]*\b$pythonPid\b") "$case did not log termination of Python PID $pythonPid"
    }
    if ($case -eq 'ended-status') {
      Assert-Test ($result -match 'agent watchdog found an ended run') 'watchdog did not record why it reaped the tree'
      Assert-Test ($state.reason -eq 'fixture ended the run outside the runner') 'watchdog overwrote the operator status'
    } else {
      Assert-Test ($state.agent_tree -eq 'verified_empty') "$case failure state did not verify cleanup"
      Assert-Test ($result -match '(?s)agent tree verified empty.*Failed step:') "$case reported failure before cleanup"
    }
    Write-Output "PASS $case, no batch or Python process survived"
  } finally {
    if (-not $supervisor.HasExited) { $supervisor.Kill(); $null = $supervisor.WaitForExit(5000) }
    $supervisor.Dispose()
    foreach ($p in $members) { $p.Dispose() }
  }
}

try {
  $env:PC_RUNNER_TEST = '1'
  $env:PC_TEST_PROFILE_PLAYING = '0'
  $env:APPDATA = Join-Path $fixture 'fake player profile'
  $env:LOCALAPPDATA = $env:APPDATA
  $env:PC_RUN_TEMP = Join-Path $fixture 'scratch'
  $null = [IO.Directory]::CreateDirectory($env:PC_RUN_TEMP)
  $null = [IO.Directory]::CreateDirectory((Join-Path $fixture 'checkout'))
  $env:CODEX_TEST_ROOT = $fixture
  $env:CODEX_TEST_AGENT = Join-Path $fixture 'agent.bat'
  $env:CODEX_CAP = '40'
  $env:PC_GPU_MODE = 'none'
  $env:PC_TEST_GPU_ROOT = $fixture
  $env:PC_TEST_TIMEOUT_LOG = Join-Path $fixture 'timeouts.log'
  $env:TMO_COMPLETE_FILE = $null
  $env:TMO_ERR_LOG = $null
  $env:TMO_REPO = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..')) # Read-only progress scan.
  Put $env:CODEX_TEST_AGENT @'
@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0agent.ps1"
exit /b %ERRORLEVEL%
'@
  Put (Join-Path $fixture 'agent.ps1') @'
$ErrorActionPreference = 'Stop'
$start = [Diagnostics.ProcessStartInfo]::new($env:COMSPEC)
$start.Arguments = '/d /c call "' + (Join-Path $PSScriptRoot 'nested.bat') + '"'
$start.UseShellExecute = $false
$start.CreateNoWindow = $true
$child = [Diagnostics.Process]::Start($start)
$child.Dispose() # Leave it running when this fixture's wrapper exits.
$limit = (Get-Date).AddSeconds(35)
while (!(Test-Path -LiteralPath $env:AGENT_TREE_RELEASE) -and (Get-Date) -lt $limit) { Start-Sleep -Milliseconds 80 }
Write-Output 'fixture agent stopped before it could write a receipt'
exit 37
'@
  Put (Join-Path $fixture 'nested.bat') @'
@echo off
"%AGENT_TREE_PYTHON%" -I -S -B "%~dp0hold.py" > "%AGENT_TREE_READY%.nested" 2>&1
set "PY_EXIT=%ERRORLEVEL%"
echo Python exit %PY_EXIT%>>"%AGENT_TREE_READY%.nested"
exit /b %PY_EXIT%
'@
  Put (Join-Path $fixture 'hold.py') @'
import os
from pathlib import Path
import time

ready = Path(os.environ['AGENT_TREE_READY'])
staging = ready.with_suffix('.tmp')
staging.write_text(str(os.getpid()))
staging.rename(ready)
time.sleep(45)
'@
  foreach ($case in 'setup-failure','runner-failure','runner-failure-no-receipt','ended-status','supervisor-crash') { Run-Case $case }
  $passed = $true
} finally {
  if ($passed -and (Split-Path -Parent $fixture) -eq $temp) { Remove-Item -LiteralPath $fixture -Recurse -Force }
  else { Write-Output "Fixture kept in $fixture" }
}
