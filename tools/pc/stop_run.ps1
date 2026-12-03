# Stop one numbered Codex dispatch. Refs #2870.
param([string]$Issue, [string]$Run)
$ErrorActionPreference = 'Stop'

function Get-LiveDispatch($History, $Processes, [string]$Root, [string]$Issue, [string]$Run, $Lanes) {
  $wrapper = [regex]::Escape((Join-Path $Root "CODEX_SOL_${Issue}Q_$Run.bat"))
  $pattern = "(?m)^(?<at>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) STARTED $Issue r$Run on lane (?<lane>[A-L]) \((?<build>build_[b-m]), (?<board>board(?:_[b-l])?)\\repo\), [^\r\n]*, PID (?<pid>[1-9][0-9]*) "
  foreach ($m in [regex]::Matches($History, $pattern)) {
    $lane, $build, $board = $m.Groups['lane'].Value, $m.Groups['build'].Value, $m.Groups['board'].Value
    if (-not ($Lanes | Where-Object { $_[0] -ceq $lane -and $_[1] -ceq $build -and $_[2] -ceq $board })) { continue }
    $at = [DateTimeOffset]::Parse($m.Groups['at'].Value).UtcDateTime
    $rootProcess = $Processes | Where-Object {
      $_.ProcessId -eq $m.Groups['pid'].Value -and $_.Name -eq 'cmd.exe' -and
        $_.CommandLine -match "\s/c\s+`"`"$wrapper`"`"\s*$" -and $_.CreationDate -and
        [Math]::Abs(($_.CreationDate.ToUniversalTime() - $at).TotalSeconds) -le 30
    }
    if (-not $rootProcess) { continue }
    $repo = Join-Path $Root "$board\repo"
    $runner = [regex]::Escape((Join-Path $Root "$build\tools\pc\codex_issue.ps1"))
    $repoPattern = [regex]::Escape($repo)
    # The outer command can still be alive while reporting an exit. Require its lane runner as well.
    $children = @($Processes | Where-Object {
      $_.ParentProcessId -eq $rootProcess.ProcessId -and $_.Name -eq 'powershell.exe' -and
        $_.CommandLine -match "\s-File\s+`"$runner`"\s+run\s+`"$Issue`"\s+`"$repoPattern`"\s*$" -and
        $_.CreationDate -and $_.CreationDate -ge $rootProcess.CreationDate
    })
    if ($children.Count -gt 1) { throw 'Ambiguous live run: more than one lane runner for the dispatch.' }
    if ($children.Count -eq 1) {
      [pscustomobject]@{ Process = $rootProcess; Runner = $children[0]; Lane = $lane; Repo = $repo
        Folder = Join-Path $Root "$board\issue-$Issue" }
    }
  }
}

function Find-LiveDispatch($History, $Processes, $Root, $Issue, $Run, $Lanes) {
  $found = @(Get-LiveDispatch $History $Processes $Root $Issue $Run $Lanes)
  if (-not $found.Count) { throw "No matching live run for issue #$Issue run $Run." }
  if ($found.Count -ne 1) { throw "Ambiguous live run for issue #$Issue run $Run." }
  return $found[0]
}

function Read-PlainFile($Path) {
  $file = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if (-not $file) { return '' }
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Not a plain file: $Path" }
  Read-QueueFile $Path
}

function Get-StopClaim($Target, $Issue, $Run) {
  Assert-PlainDirectory (Get-Item -LiteralPath (Split-Path -Parent $Target.Folder) -Force)
  if (-not (Test-Path -LiteralPath $Target.Folder -PathType Container)) { return }
  Assert-PlainDirectory (Get-Item -LiteralPath $Target.Folder -Force)
  $state = Read-PlainFile (Join-Path $Target.Folder 'status.json') | ConvertFrom-Json
  $receipt = Read-ClaimReceipt $Issue
  $g = $state.github
  # The dispatcher receipt supplies the queue number for older wrappers that did not pass CODEX_QUEUE_RUN.
  if ($state.status -ceq 'running' -and $state.branch -ceq "codex/issue-$Issue" -and
      (-not $state.queue_run -or $state.queue_run -ceq $Run) -and $state.run -cmatch '\A[0-9a-f]{32}\z' -and
      $g.claimed -eq $true -and $g.seat -ceq 'codex' -and $g.issue -eq $Issue -and $g.folder -eq $Target.Repo -and
      $g.author -and $g.comment -match '\A[1-9][0-9]*\z' -and $receipt.comment -eq $g.comment -and
      $receipt.run -ceq $state.run -and $receipt.branch -ceq $state.branch -and
      [DateTimeOffset]::Parse($state.started).UtcDateTime -ge $Target.Runner.CreationDate.ToUniversalTime()) {
    return $state
  }
}

function Get-StopCheckout($Target, $State, $PcRoot) {
  $raw = Read-PlainFile (Join-Path $Target.Folder 'prepare.json')
  $prepared = if ($raw.Trim()) { $raw | ConvertFrom-Json }
  if ($prepared.run -ceq $State.run -and $prepared.branch -ceq $State.branch) {
    if ($prepared.repo -eq $Target.Repo) { return @{ Repo = $Target.Repo } }
    $slot = Split-Path -Parent $prepared.repo
    $slots = Join-Path $PcRoot 'slots'
    if ((Split-Path -Parent $slot) -ne $slots -or (Split-Path -Leaf $prepared.repo) -ne 'repo' -or
        (Split-Path -Leaf $slot) -notin (Get-PcGpuFacts).warmSlots) { throw 'Checkout receipt names an unexpected warm slot.' }
    foreach ($dir in @($slots, $slot)) { Assert-PlainDirectory (Get-Item -LiteralPath $dir -Force) }
    $owner = Read-PlainFile (Join-Path $slot 'owner.txt')
    $attempt = [regex]::Escape($Target.Folder) + '\\slot-[0-9a-f]{32}'
    if ($owner -notmatch "(?m)^attempt (?<attempt>$attempt)\r?$" -or $owner -match '(?m)^released ') {
      throw 'Warm slot no longer belongs to this run.'
    }
    $attemptPath = $Matches['attempt']
    Assert-PlainDirectory (Get-Item -LiteralPath $attemptPath -Force)
    if ((Read-PlainFile (Join-Path $attemptPath 'slot_repo.txt')).Trim() -ne $prepared.repo) {
      throw 'Warm slot checkout receipt does not match the attempt.'
    }
    return @{ Repo = $prepared.repo; Slot = $slot; Owner = $owner }
  }
  if ((Read-PlainFile (Join-Path $Target.Folder 'run_checkout.txt')).Trim() -ceq $State.run) { return @{ Repo = $Target.Repo } }
  # No checkout for this attempt yet. Never diff a previous job's checkout.
}

function Save-StopPatch($Repo, $Branch, $Saved) {
  Assert-PlainDirectory (Get-Item -LiteralPath $Repo -Force)
  Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $Repo '.git') -Force)
  $gitArgs = @('--no-optional-locks','-C',$Repo,'-c','core.fsmonitor=false')
  $actual = @(Git ($gitArgs + @('symbolic-ref','--short','HEAD')))[0]
  if ($gitExit -ne 0 -or $actual -cne $Branch) { throw 'Checkout branch changed; checkout left in place.' }
  $head = @(Git ($gitArgs + @('rev-parse','HEAD')))[0]
  if ($gitExit -ne 0 -or $head -cnotmatch '\A[0-9a-f]{40,64}\z') { throw 'Could not pin checkout HEAD.' }
  Put (Join-Path $Saved 'checkout.txt') "$Repo`n$Branch`n$head"
  $staged = Join-Path $Saved 'staged.patch'
  $patch = Join-Path $Saved 'uncommitted.patch'
  $index = Join-Path $Saved 'snapshot.index'
  if ($env:GIT_INDEX_FILE) { throw 'Unexpected Git index override.' }
  Must-Git ($gitArgs + @('diff','--cached','--binary','--no-ext-diff','--no-textconv',"--output=$staged",$head,'--'))
  try {
    $env:GIT_INDEX_FILE = $index
    Must-Git ($gitArgs + @('read-tree',$head))
    Must-Git ($gitArgs + @('add','-A','--','.'))
    Must-Git ($gitArgs + @('diff','--cached','--binary','--no-ext-diff','--no-textconv',"--output=$patch",$head,'--'))
  } finally {
    $env:GIT_INDEX_FILE = $null
    [IO.File]::Delete($index)
  }
}

function Test-StopLockHeld($Path) {
  try {
    $probe = Open-CleanupLock $Path $true
    if ($probe) { $probe.Dispose() }
    return $false
  } catch [IO.IOException] {
    if (($_.Exception.HResult -band 0xffff) -eq 32) { return $true } # ERROR_SHARING_VIOLATION
    throw
  }
}

function Wait-StopLock($Path) {
  $clock = [Diagnostics.Stopwatch]::StartNew()
  do {
    try {
      $handle = Open-CleanupLock $Path $true
      if (-not $handle) { throw "Lock went missing: $Path" }
      return $handle
    } catch [IO.IOException] {
      if ($clock.Elapsed.TotalSeconds -ge 10) { throw }
      Start-Sleep -Milliseconds 100
    }
  } while ($true)
}

function Stop-CodexDispatch($PcRoot, $Issue, $Run, $Lanes) {
  $boardRoot = Join-Path $PcRoot 'board'
  $dispatch = Join-Path $boardRoot 'lane_dispatch_1201.txt'
  $history = Read-PlainFile $dispatch
  $target = Find-LiveDispatch $history @(Get-CimInstance Win32_Process -OperationTimeoutSec 5) $PcRoot $Issue $Run $Lanes
  $state = Get-StopClaim $target $Issue $Run
  if (-not $state) { throw 'No matching live runner claim. Nothing stopped.' }
  $issueLockPath = Issue-LockPath $Issue
  $laneLockPath = "$($target.Repo).checkout.lock"
  $route = "issues/comments/$($state.github.comment)"
  $comment = Require-Gh 'GET' $route
  if (-not (Test-ClaimComment $comment (Read-ClaimReceipt $Issue) $state.github.author) -or
      ($comment.body -split '\r?\n') -cnotcontains 'Runner status: running') { throw 'GitHub status no longer matches the running claim.' }

  # Keep handles to the proven processes while rechecking the records, so a reused PID cannot become the target.
  $tree = @{}
  $issueLock = $null; $laneLock = $null; $slotLock = $null
  try {
    foreach ($row in @($target.Process, $target.Runner)) {
      $proc = [Diagnostics.Process]::GetProcessById($row.ProcessId)
      $tree[$proc.Id] = $proc
      $null = $proc.Handle
      if ($proc.HasExited -or [Math]::Abs(($proc.StartTime - $row.CreationDate).TotalMilliseconds) -gt 1) {
        throw 'No matching live run: process identity changed.'
      }
    }
    . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
    Initialize-RunTree
    $latest = Find-LiveDispatch (Read-PlainFile $dispatch) @(Get-CimInstance Win32_Process -OperationTimeoutSec 5) $PcRoot $Issue $Run $Lanes
    if ($latest.Process.ProcessId -ne $target.Process.ProcessId -or $latest.Runner.ProcessId -ne $target.Runner.ProcessId -or
        (Get-StopClaim $latest $Issue $Run).run -cne $state.run -or -not (Test-StopLockHeld $issueLockPath) -or
        -not (Test-StopLockHeld $laneLockPath)) { throw 'No matching live run: claim or lane lock changed.' }
    if (@($tree.Values | Where-Object HasExited).Count) { throw 'No matching live run: runner already exited.' }

    $marker = Join-Path $target.Folder "recovered-$($state.run).txt"
    if (Test-Path -LiteralPath $marker) { throw 'Run already has a recovery record. Nothing stopped.' }
    Assert-PlainDirectory (Get-Item -LiteralPath $boardRoot -Force)
    $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
    $saved = (New-Item -ItemType Directory -Path (Join-Path $boardRoot "saved_${Issue}r${Run}_stopped_$stamp")).FullName
    $script:out = $saved
    # Prevent the dispatcher's crash recovery from resetting the checkout or attempting a rescue push.
    $handle = [IO.File]::Open($marker, 'CreateNew', 'Write', 'Read')
    try {
      $bytes = $utf8.GetBytes('operator stop; keep checkout')
      $handle.Write($bytes, 0, $bytes.Length)
    } finally { $handle.Dispose() }
    $killLog = Join-Path $saved 'kill.txt'
    $verified = $false
    $eventFailure = $null
    try {
      Stop-RunTree $tree[[int]$target.Process.ProcessId] $tree $killLog | Write-Host
      $verified = $true
    } finally {
      $pids = (($tree.Values | Where-Object HasExited | ForEach-Object Id | Sort-Object) -join ',')
      $verb = if ($verified) { 'STOPPED' } else { 'STOP INCOMPLETE' }
      try { Write-QueueLine $dispatch "$([DateTime]::UtcNow.ToString('s'))Z $verb $Issue r$Run on lane $($target.Lane), exited PIDs $pids, details $saved" }
      catch { $eventFailure = $_.Exception.Message; Write-Warning "Board event not recorded: $eventFailure" }
    }
    $issueLock = Wait-StopLock $issueLockPath
    $receipt = Read-ClaimReceipt $Issue
    if ($receipt.run -cne $state.run -or $receipt.branch -cne $state.branch -or $receipt.comment -ne $state.github.comment) {
      throw 'Stopped tree, but the issue claim changed. GitHub left alone.'
    }

    $patchFailure = $null
    try {
      $laneLock = Wait-StopLock $laneLockPath
      # Read after the kill so an in-flight checkout can finish recording its path before it is stopped.
      $checkout = Get-StopCheckout $target $state $PcRoot
      if ($checkout.Slot) {
        $slotLock = Wait-StopLock (Join-Path $checkout.Slot '.slot-lease')
        if ((Read-PlainFile (Join-Path $checkout.Slot 'owner.txt')) -cne $checkout.Owner) { throw 'Warm slot ownership changed.' }
      }
      if ($checkout.Repo) { Save-StopPatch $checkout.Repo $state.branch $saved }
    } catch { $patchFailure = $_.Exception.Message }

    $comment = Require-Gh 'GET' $route
    if (-not (Test-ClaimComment $comment $receipt $state.github.author)) {
      throw 'Stopped tree, but the status comment now belongs to another run. GitHub left alone.'
    }
    $state.status = 'stopped'
    $state.reason = 'stopped by Ryan'
    $state.finished = [DateTime]::UtcNow.ToString('o')
    $body = [regex]::Replace($comment.body, '(?m)^Runner status: [^\r\n]*', 'Runner status: stopped by Ryan')
    $body = [regex]::Replace($body, '(?m)^- Finished \(UTC\):[^\r\n]*', "- Finished (UTC): $($state.finished)")
    $body = [regex]::Replace($body, '(?m)^- Result:[^\r\n]*', '- Result: stopped by Ryan')
    $null = Invoke-Gh 'PATCH' $route @{ body = $body }
    $edited = $ghOK
    $null = Invoke-Gh 'DELETE' "issues/$Issue/labels/running"
    $released = $ghOK
    if ($released) {
      $state.github.claimed = $false
      Save-ClaimReceipt $Issue @{}
    }
    Save-State $state (Join-Path $target.Folder 'status.json') -NoBackup
    Write-Host "Stopped issue #$Issue run $Run on lane $($target.Lane). Checkout left in place. Stop files: $saved"
    if (-not $edited -or -not $released) { throw "GitHub update incomplete (comment edited: $edited, running label cleared: $released)." }
    if ($patchFailure) { throw "Patch not saved: $patchFailure" }
    if ($eventFailure) { throw "Board event not recorded: $eventFailure" }
  } finally {
    foreach ($lock in @($slotLock, $laneLock, $issueLock)) { if ($lock) { $lock.Dispose() } }
    foreach ($proc in $tree.Values) { $proc.Dispose() }
  }
}

if ($MyInvocation.InvocationName -eq '.') { return } # Load the functions for the fixture, with no side effects.
if ($Issue -cnotmatch '\A[1-9][0-9]{0,8}\z' -or $Run -cnotmatch '\A[1-9][0-9]{0,8}\z' -or $args.Count) {
  [Console]::Error.WriteLine('Usage: stop_run.bat <issue> <run>')
  exit 2
}
$pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
. (Join-Path $PSScriptRoot 'queue_1202.ps1') -PcRoot $pcRoot -Library
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
$gate = [Threading.Mutex]::new($false, "Local\VoidswornStopIssue-$Issue")
$entered = $false
try {
  try { $entered = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $entered = $true }
  if (-not $entered) { throw 'A stop for this issue is already in progress.' }
  Stop-CodexDispatch $pcRoot $Issue $Run $lanes
} catch {
  [Console]::Error.WriteLine($_.Exception.Message)
  exit 1
} finally {
  if ($entered) { $gate.ReleaseMutex() }
  $gate.Dispose()
}
