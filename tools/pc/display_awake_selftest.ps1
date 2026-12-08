# Windows PowerShell 5.1. Runs the real watchdog with fake GPU admission, a CPU-only
# child and a stub for the power API. No live GPU booking or power-plan change.
param([switch]$Fixture)
$ErrorActionPreference = 'Stop'
if ($Fixture) {
  Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
public static class RunnerExecutionState {
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  public static uint SetThreadExecutionState(uint flags) {
    File.AppendAllText(Environment.GetEnvironmentVariable("AWAKE_TRACE"),
      flags.ToString("X8") + " " + GetCurrentThreadId() + Environment.NewLine);
    return Environment.GetEnvironmentVariable("AWAKE_REJECT") == "1" ? 0u : 0x80000000u;
  }
}
'@
  & $env:AWAKE_WATCHDOG
  exit $LASTEXITCODE
}

$tempRoot = (Resolve-Path -LiteralPath $env:TEMP).Path
$scratch = Join-Path $tempRoot ('display-awake-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
Push-Location -LiteralPath $scratch
try {
  $env:PC_RUNNER_TEST = '1'
  $env:PC_TEST_GPU_ROOT = $scratch
  $env:PC_TEST_TIMEOUT_LOG = Join-Path $scratch 'timeouts.log'
  $env:PC_STEP_SCRATCH_PARENT = $scratch
  foreach ($name in @('NODE_OPTIONS', 'PC_GPU_LAST_STEP', 'PC_GPU_SOLO_MAX_S',
      'PC_STEP_GATE_JS', 'PC_STEP_RECORD', 'PC_RUN_TIMING_FILE', 'JW_ST', 'JOB_DIR',
      'TMO_REPO', 'TMO_OUT', 'TMO_LOG', 'TMO_STEP_OUT', 'TMO_FATAL_PATTERN', 'TMO_GODOT_PROOF', 'TMO_EXPECT')) {
    [Environment]::SetEnvironmentVariable($name, $null)
  }
  $env:AWAKE_WATCHDOG = Join-Path $scratch 'run_timeout.ps1'
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'run_timeout.ps1') -Destination $env:AWAKE_WATCHDOG
  Set-Content -LiteralPath 'gpu_slots.js' -Value @'
const fs = require('node:fs');
switch (process.argv[2]) {
  case 'classify': {
    const input = JSON.parse(fs.readFileSync(0, 'utf8'));
    console.log(JSON.stringify({ mode: input.requested === 'shared' ? 'shared' : '', weight: 1, label: 'fixture' }));
    break;
  }
  case 'acquire': console.log('12345678-1234-1234-1234-123456789abc'); break;
  case 'track': fs.readFileSync(0); break;
  case 'release': break;
  default: process.exit(1);
}
'@
  Set-Content -LiteralPath 'child.cmd' -Value '@echo child ran>>"%AWAKE_TRACE%"'
  Set-Content -LiteralPath 'fail.cmd' -Value @('@echo child ran>>"%AWAKE_TRACE%"', '@exit /b 7')
  Set-Content -LiteralPath 'hang.cmd' -Value @('@echo child ran>>"%AWAKE_TRACE%"', '@ping -n 15 127.0.0.1 >nul')

  foreach ($case in @(
    @{ Name = 'success'; Exe = 'child.cmd'; Cap = 10; Exit = 0; Trace = 'hold,child,clear'; Note = 'display kept awake' },
    @{ Name = 'child-failure'; Exe = 'fail.cmd'; Cap = 10; Exit = 7; Trace = 'hold,child,clear'; Note = 'display kept awake' },
    @{ Name = 'ceiling'; Exe = 'hang.cmd'; Cap = 2; Exit = 124; Trace = 'hold,child,clear'; Note = 'display kept awake' },
    @{ Name = 'api-failure'; Exe = 'child.cmd'; Cap = 10; Exit = 0; Trace = 'hold,child'; Note = 'display not kept awake: SetThreadExecutionState returned zero' },
    @{ Name = 'launch-failure'; Exe = 'absent.exe'; Cap = 10; Exit = 125; Trace = ''; Note = 'display not kept awake: START FAILED' },
    @{ Name = 'cpu'; Exe = 'child.cmd'; Cap = 10; Exit = 0; Trace = 'child'; Note = 'display not kept awake: not a GPU step' }
  )) {
    $env:AWAKE_TRACE = Join-Path $scratch ($case.Name + '.txt')
    $env:AWAKE_REJECT = if ($case.Name -eq 'api-failure') { '1' } else { '0' }
    $env:PC_GPU_MODE = if ($case.Name -eq 'cpu') { 'none' } else { 'shared' }
    $env:TMO_STEP = $case.Name
    $env:TMO_ARGS = $case.Cap.ToString() + ' "' + (Join-Path $scratch $case.Exe) + '"'
    $lines = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Fixture)
    $code = $LASTEXITCODE
    $status = @($lines | Where-Object { $_ -like 'run_timeout: *: display *' })
    if ($code -ne $case.Exit -or $status.Count -ne 1 -or $status[0] -notlike "*$($case.Note)*") {
      throw "$($case.Name): unexpected exit $code or display status: $($lines -join [Environment]::NewLine)"
    }
    if ($case.Name -eq 'ceiling' -and -not ($lines -match 'kill verified: all .* processes gone')) {
      throw 'ceiling: child kill was not verified'
    }
    $thread = ''
    $trace = @(if (Test-Path -LiteralPath $env:AWAKE_TRACE) {
      foreach ($line in Get-Content -LiteralPath $env:AWAKE_TRACE) {
        if ($line -match '^80000003 (\d+)$') { $thread = $Matches[1]; 'hold' }
        elseif ($thread -and $line -eq "80000000 $thread") { 'clear' }
        elseif ($line -eq 'child ran') { 'child' }
        else { throw "$($case.Name): unexpected flags or calling thread: $line" }
      }
    }) -join ','
    if ($trace -ne $case.Trace) { throw "$($case.Name): expected '$($case.Trace)', saw '$trace'" }
    Write-Output "PASS $($case.Name)"
  }
} finally {
  Pop-Location
  $resolved = (Resolve-Path -LiteralPath $scratch).Path
  if ((Split-Path -Parent $resolved) -eq $tempRoot -and $resolved -eq $scratch) {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
