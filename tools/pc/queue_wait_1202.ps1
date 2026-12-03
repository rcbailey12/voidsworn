# The Board can queue a job when an earlier run ends, a branch moves, or the GPU queue is empty.
param(
  [Parameter(Mandatory, ParameterSetName='AfterRun')][int]$Issue,
  [Parameter(Mandatory, ParameterSetName='AfterRun')][int]$AfterRun,
  [Parameter(Mandatory, ParameterSetName='AfterPush')][string]$Branch,
  [Parameter(Mandatory, ParameterSetName='AfterPush')][string]$EarlierTip,
  [Parameter(ParameterSetName='AfterPush')][switch]$RequireChecks,
  [Parameter(Mandatory, ParameterSetName='GpuIdle')][switch]$GpuIdle,
  [Parameter(Mandatory)][string]$Line,
  [ValidateRange(1,24)][int]$Hours = 6,
  [string]$PcRoot = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test')
)
$ErrorActionPreference = 'Stop'
$gate = $PSCmdlet.ParameterSetName
. (Join-Path $PSScriptRoot 'queue_1202.ps1') -PcRoot $PcRoot -Library
$boardRoot = Join-Path $PcRoot 'board'
$queue = Join-Path $boardRoot 'queue_1202.txt'
$dispatchLog = Join-Path $boardRoot 'lane_dispatch_1201.txt'
$waitLog = Join-Path $boardRoot 'queue_wait_1202.txt'
$line = $Line.Trim()
$job = Get-CodexQueueRows @($line) ''
if (-not $job) { throw 'Line must be a valid Codex queue row' }
if ($gate -eq 'GpuIdle' -and -not $job.AB) { $line += ' ab' }
function Say($Text) { Write-QueueLine $waitLog "$([DateTime]::UtcNow.ToString('s'))Z $Text" }

if ($gate -eq 'AfterRun') {
  $receipt = [regex]::Matches((Read-QueueFile $dispatchLog),
    ('(?m)^(\S+Z) STARTED {0} r{1} on lane [A-L] \(build_[b-m], (board(?:_[b-l])?)\\repo\),' -f $Issue,$AfterRun)) |
    Select-Object -Last 1
  if (-not $receipt) { Say "no STARTED line for $Issue r$AfterRun; not queueing"; exit 2 }
  $started = [DateTimeOffset]::Parse($receipt.Groups[1].Value)
  $priorStatus = Join-Path $PcRoot "$($receipt.Groups[2].Value)\issue-$Issue\status.json"
} elseif ($gate -eq 'AfterPush') {
  if ($Branch -cnotmatch '\A(?:codex|neon|opus|muse|work)/issue-[1-9]\d*(?:-[a-z0-9]+)?\z' -or $EarlierTip -cnotmatch '\A[0-9a-f]{8,40}\z') {
    throw 'Branch and EarlierTip must name the earlier delivery to wait for'
  }
}

Say "waiting for $gate before queueing '$line'"
$deadline = [DateTime]::UtcNow.AddHours($Hours)
while ([DateTime]::UtcNow -lt $deadline) {
  $history = Read-QueueFile $dispatchLog
  if ($history -match "(?m)^\S+Z STARTED $($job.Issue) r$($job.Run) ") {
    Say "refused '$line': run number already has a STARTED line; use a new number"
    exit 3
  }
  $ready = switch ($gate) {
    'AfterRun' {
      $state = (Read-QueueFile $priorStatus) | ConvertFrom-Json
      $state.status -and $state.status -ne 'running' -and $state.started -and
        ([DateTimeOffset]$state.started) -ge $started.AddMinutes(-1)
    }
    'AfterPush' {
      $sha = (& gh.exe api "repos/rcbailey12/voidsworn/branches/$Branch" --jq .commit.sha 2>$null | Out-String).Trim()
      if ($LASTEXITCODE -ne 0 -or $sha -cnotmatch '\A[0-9a-f]{40}\z' -or $sha.StartsWith($EarlierTip)) { $false }
      elseif (-not $RequireChecks) { $true }
      else {
        $count = (& gh.exe api "repos/rcbailey12/voidsworn/commits/$sha/check-runs?per_page=100" --jq .total_count 2>$null | Out-String).Trim()
        $LASTEXITCODE -eq 0 -and $count -match '^\d+$' -and [int]$count -gt 0
      }
    }
    'GpuIdle' {
      $gpu = @(Get-ChildItem -Path (Join-Path $PcRoot 'queue\*.bat'),(Join-Path $PcRoot 'queue\running\*.bat') -File -ErrorAction SilentlyContinue)
      $pending = @(Get-CodexQueueRows ((Read-QueueFile $queue) -split '\r?\n') $history | Where-Object { -not $_.Used })
      if ($gpu.Count -or $pending.Count) { $false }
      else {
        $said = @{}
        $processes = @(Get-CimInstance Win32_Process)
        (Test-DispatchLane $lanes[0] $processes -ReadOnly) -or (Test-DispatchLane $lanes[1] $processes -ReadOnly)
      }
    }
  }
  if ($ready) {
    if (@((Read-QueueFile $queue) -split '\r?\n' | Where-Object { $_.Trim() -ceq $line }).Count) {
      Say "already queued '$line'"
    } else {
      Write-QueueLine $queue $line
      Say "queued '$line' after $gate"
    }
    exit 0
  }
  Start-Sleep -Seconds 60
}
Say "gave up after $Hours hours waiting for $gate; not queueing '$line'"
exit 2
