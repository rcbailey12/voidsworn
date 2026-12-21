# Dec 2 Codex dispatcher. The queue and receipt log stay in board\, not in the tools copy.
param([string]$PcRoot = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'), [switch]$Library)
$ErrorActionPreference = 'Stop'
$lanes = @(@('A','build_b','board'), @('B','build_c','board_b'), @('C','build_d','board_c'), @('D','build_e','board_d'), @('E','build_f','board_e'), @('F','build_g','board_f'), @('I','build_j','board_i'), @('G','build_h','board_g'), @('H','build_i','board_h'), @('J','build_k','board_j'), @('K','build_l','board_k'), @('L','build_m','board_l'))

function Get-CodexQueueRows([string[]]$Lines, [string]$History) {
  $used = @{}
  $decided = @{}
  foreach ($match in [regex]::Matches($History, '(?m)^\S+Z STARTED (\d+) r(\d+) ')) {
    $used["$($match.Groups[1].Value)/$($match.Groups[2].Value)"] = $true
  }
  foreach ($match in [regex]::Matches($History, '(?m)^\S+Z (?:STARTED|REFUSED) (\d+) r(\d+) .* \[q1202 row (\d+) (gpt-[\w.-]+) (fast|normal) (ab|any)\]\r?$')) {
    $key = (1..6 | ForEach-Object { $match.Groups[$_].Value }) -join '/'
    $decided[$key] = $true
  }
  for ($i = 0; $i -lt $Lines.Count; $i++) {
    $m = [regex]::Match($Lines[$i].Trim(), '\A([1-9]\d*)\s+([1-9]\d*)\s+(gpt-[a-z0-9.-]+)(\s+fast)?(\s+ab)?\z')
    if (-not $m.Success) { continue }
    $n = $m.Groups[1].Value
    $run = $m.Groups[2].Value
    $model = $m.Groups[3].Value
    $fast = $m.Groups[4].Success
    $ab = $m.Groups[5].Success
    $row = $i + 1
    $tier = if ($fast) { 'fast' } else { 'normal' }
    $route = if ($ab) { 'ab' } else { 'any' }
    if ($decided["$n/$run/$row/$model/$tier/$route"]) { continue }
    [pscustomobject]@{ Issue = $n; Run = $run; Model = $model; Fast = $fast; AB = $ab
      Receipt = "[q1202 row $row $model $tier $route]"; Used = [bool]$used["$n/$run"] }
  }
}

function Write-QueueLine($Path, $Text) {
  for ($attempt = 0; $attempt -lt 80; $attempt++) {
    try {
      [IO.File]::AppendAllText($Path, $Text + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
      return
    } catch [IO.IOException] {
      if ($attempt -eq 79) { throw }
      Start-Sleep -Milliseconds 250
    }
  }
}
function Write-Dispatch($Text) {
  Write-QueueLine $dispatchLog "$([DateTime]::UtcNow.ToString('s'))Z $Text"
}
function Read-QueueFile($Path) {
  try { $stream = [IO.File]::Open($Path, 'Open', 'Read', ('ReadWrite, Delete')) }
  catch [IO.FileNotFoundException] { return '' }
  catch [IO.DirectoryNotFoundException] { return '' }
  $reader = [IO.StreamReader]::new($stream)
  try { $reader.ReadToEnd() } finally { $reader.Dispose() }
}
function Get-DispatcherRuns($Processes) {
  $Processes | Where-Object { $_.CommandLine -match '\\build_[b-m]\\tools\\pc\\codex_issue\.(ps1|bat)' }
}
function Get-GpuGuard($Root) {
  foreach ($dir in @('queue', 'queue/running')) {
    foreach ($job in (Get-ChildItem -LiteralPath (Join-Path $Root $dir) -Filter '*.bat' -File -ErrorAction SilentlyContinue)) {
      if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $marks = @((Read-QueueFile $job.FullName) -split '\r?\n' | Where-Object { $_ -match '^\s*rem\s+PC_GPU_QUEUE\b' })
      if ($marks.Count -eq 1 -and $marks[0] -match '^\s*rem\s+PC_GPU_QUEUE=(shared|solo|staged)(?:\s+[0-9]+(?:\.[0-9]+)?){0,2}\s*$') { return $true }
    }
  }
  return $false
}
function Test-GpuGuardHold($Lane, $Facts, $GpuBusy) {
  return $GpuBusy -and $Facts.lanes.shareGpu.Contains($Lane)
}
function Test-DispatchLane($Lane, $Processes, [switch]$ReadOnly) {
  $name, $build, $board = $Lane
  if ($Processes | Where-Object { $_.CommandLine -match "\\$build\\tools\\pc\\codex_issue\.(ps1|bat)|lane_tools_refresh.*\b$build\b" }) { return $false }
  foreach ($process in ($Processes | Where-Object { $_.Name -eq 'cmd.exe' })) {
    if ($process.CommandLine -match '(?i)\\(CODEX_\w+\.bat)\b') {
      $wrapper = Join-Path $PcRoot $Matches[1]
      if ((Read-QueueFile $wrapper).Contains("\$build\tools\pc\")) { return $false }
    }
  }
  $manifest = Get-Item -LiteralPath (Join-Path $PcRoot "$build\runner_hashes.txt") -ErrorAction SilentlyContinue
  $current = Get-Item -LiteralPath (Join-Path $PcRoot 'tools_live\current.txt') -ErrorAction SilentlyContinue
  if (-not $manifest -or -not $current -or $manifest.LastWriteTimeUtc -lt $current.LastWriteTimeUtc) {
    if (-not $ReadOnly -and -not $said["tools-$name"]) { Write-Dispatch "[q1202] lane $name skipped: tools missing or older than tools_live"; $said["tools-$name"] = $true }
    return $false
  }
  if (([DateTime]::UtcNow - $manifest.LastWriteTimeUtc).TotalSeconds -lt 120) { return $false }
  $repo = Join-Path $PcRoot "$board\repo"
  $head = Read-QueueFile (Join-Path $repo '.git\HEAD')
  if (-not $ReadOnly -and $head.Trim() -match '\Aref: refs/heads/codex/issue-([1-9]\d*)\z') {
    $out = Join-Path $PcRoot "$board\issue-$($Matches[1])"
    $run = (Read-QueueFile (Join-Path $out 'run_checkout.txt')).Trim()
    if ($run -match '\A[0-9a-f]{32}\z' -and -not (Test-Path -LiteralPath (Join-Path $out "recovered-$run.txt"))) {
      $json = Read-QueueFile (Join-Path $out 'status.json')
      if ($json -and ($json | ConvertFrom-Json).status -in @('running','failed','partial')) {
        if ($said["recovery-$run"]) { return $false }
        $recovery = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PcRoot "$build\tools\pc\codex_issue.ps1") recover $repo 2>&1
        if ($LASTEXITCODE -ne 0) {
          if (-not $said["recovery-$run"]) { Write-Dispatch "[q1202] lane $name recovery stopped: $recovery"; $said["recovery-$run"] = $true }
          return $false
        }
      }
    }
  }
  $dirty = & git.exe --no-optional-locks -c core.fsmonitor=false -C $repo status --porcelain
  if ($LASTEXITCODE -ne 0) { return $false }
  $stashes = & git.exe -C $repo stash list
  if ($LASTEXITCODE -ne 0) { return $false }
  if ($dirty -or $stashes) {
    if (-not $ReadOnly -and -not $said["dirty-$name"]) { Write-Dispatch "[q1202] lane $name skipped: checkout not clean or has a stash"; $said["dirty-$name"] = $true }
    return $false
  }
  return $true
}

function Start-CodexQueueJob($Job, $Lane) {
  $name, $build, $board = $Lane
  $n, $run, $model = $Job.Issue, $Job.Run, $Job.Model
  $bat = Join-Path $PcRoot "CODEX_SOL_$($n)Q_$run.bat"
  $log = Join-Path $PcRoot "codex_sol_$($n)q$run.txt"
  # R559 (RULEBOOK 2.7a): no new Codex job gets fast mode. The queue row's fast token is retained
  # for historical receipt parsing in Get-CodexQueueRows, but the dispatcher never honours it.
  $fastLine = 'set "CODEX_FAST="'
  $body = @"
@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "VOIDSWORN_ELEVENLABS_API_KEY="
set "OPENAI_API_KEY="
set "VOIDSWORN_OPENAI_API_KEY="
set "CODEX_MODEL=$model"
$fastLine
echo $n start lane $name model $model %TIME% >> "$log"
call "$PcRoot\$build\tools\pc\codex_issue.bat" $n >> "$log" 2>&1
set "RC=%ERRORLEVEL%"
echo $n end exit %RC% %TIME% >> "$log"
findstr /c:"usage limit" "$PcRoot\$board\issue-$n\result.txt" >nul 2>&1 && echo $n hit the usage limit >> "$log"
echo all done %TIME% >> "$log"
exit /b %RC%
"@
  [IO.File]::WriteAllText($bat, ($body -replace "`r?`n", "`r`n"), [Text.UTF8Encoding]::new($false))
  try {
    $child = Start-Process -FilePath $env:COMSPEC -ArgumentList "/d /s /c `"`"$bat`"`"" -WorkingDirectory $PcRoot -WindowStyle Hidden -PassThru
  } catch {
    Write-Dispatch "REFUSED $n r$run could not start lane $name ($($_.Exception.Message)) $($Job.Receipt)"
    return
  }
  # R559 forces CODEX_FAST="" at launch, so the receipt always logs fast off regardless of the queue row's fast token.
  Write-Dispatch "STARTED $n r$run on lane $name ($build, $board\repo), model $model, fast off, log $([IO.Path]::GetFileName($log)), PID $($child.Id) $($Job.Receipt)"
  $recent[$name] = [DateTime]::UtcNow
}

if ($Library) { return }
$facts = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'facts.json') -Raw | ConvertFrom-Json
$ramFloor = [int]$facts.ramFloorGb
$maxLanes = $facts.lanes.ids.Length
$defaultCap = [int]$facts.lanes.defaultActive
if ($ramFloor -lt 1 -or $maxLanes -lt 1 -or $defaultCap -notin (1..$maxLanes)) {
  throw 'facts.json has invalid dispatcher admission limits'
}
$queue = Join-Path $PcRoot 'board\queue_1202.txt'
$dispatchLog = Join-Path $PcRoot 'board\lane_dispatch_1201.txt'
$said = @{}
$recent = @{}
$lock = [IO.File]::Open("$queue.dispatch.lock", 'OpenOrCreate', 'ReadWrite', 'None')
try {
  Write-Dispatch '[q1202] start; queue file board\queue_1202.txt'
  while ($true) {
    Start-Sleep -Seconds 3
    if (-not [IO.File]::Exists($queue)) { continue }
    $rows = @(Get-CodexQueueRows ((Read-QueueFile $queue) -split '\r?\n') (Read-QueueFile $dispatchLog))
    foreach ($row in ($rows | Where-Object Used)) {
      Write-Dispatch "REFUSED $($row.Issue) r$($row.Run) already has a STARTED line; queue a new run number $($row.Receipt)"
    }
    $pending = @($rows | Where-Object { -not $_.Used })
    $pause = Read-QueueFile (Join-Path $PcRoot 'gpu_go.txt')
    if (-not $pending.Count -or (Test-Path -LiteralPath (Join-Path $PcRoot 'board\pcop_hold_lanes.txt')) -or
        $pause -match '^GPU not cleared: paused by the Board\b') { continue }
    if ((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB -lt $ramFloor) { continue }
    $capText = (Read-QueueFile (Join-Path $PcRoot 'board\queue_max_lanes.txt')) -split '\r?\n' | Select-Object -First 1
    $cap = $capText -as [int]
    if ($cap -notin (1..$maxLanes)) { $cap = $defaultCap }
    $processes = @(Get-CimInstance Win32_Process)
    $running = @(Get-DispatcherRuns $processes)
    if (@($running | Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -match 'codex_issue\.ps1"?\s+run\s' }).Count -ge $cap) { continue }
    $busy = @($running | ForEach-Object {
      if ($_.CommandLine -match 'codex_issue\.(?:ps1|bat)"?\s+(?:run\s+)?"?(\d+)') { $Matches[1] }
    })
    $gpuBusy = Get-GpuGuard $PcRoot
    $job = $pending | Where-Object { $_.Issue -notin $busy -and (-not $gpuBusy -or -not $_.AB) } | Select-Object -First 1
    if (-not $job) { continue }
    foreach ($lane in $lanes) {
      if ($job.AB -and $lane[0] -notin @('A','B')) { continue }
      if (Test-GpuGuardHold $lane[0] $facts $gpuBusy) { continue }
      if ($recent[$lane[0]] -and (([DateTime]::UtcNow - $recent[$lane[0]]).TotalMinutes -lt 2)) { continue }
      if (Test-DispatchLane $lane $processes) {
        Start-CodexQueueJob $job $lane
        Start-Sleep -Seconds 15
        break
      }
    }
  }
} finally { $lock.Dispose() }
