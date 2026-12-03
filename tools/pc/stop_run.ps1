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

function Test-StopIdentity($Left, $Right) {
  return ($Left.run -ceq $Right.run -and $Left.branch -ceq $Right.branch -and $Left.comment -eq $Right.comment)
}

function Get-StopClaim($Target, $Issue, $Run, $StopReceipt) {
  Assert-PlainDirectory (Get-Item -LiteralPath (Split-Path -Parent $Target.Folder) -Force)
  if (-not (Test-Path -LiteralPath $Target.Folder -PathType Container)) { return }
  Assert-PlainDirectory (Get-Item -LiteralPath $Target.Folder -Force)
  $state = Read-PlainFile (Join-Path $Target.Folder 'status.json') | ConvertFrom-Json
  $receipt = Read-ClaimReceipt $Issue
  $g = $state.github
  # The dispatcher receipt supplies the queue number for older wrappers that did not pass CODEX_QUEUE_RUN.
  $identity = @{ run = $state.run; branch = $state.branch; comment = $g.comment }
  if ($state.branch -ceq "codex/issue-$Issue" -and
      (-not $state.queue_run -or $state.queue_run -ceq $Run) -and $state.run -cmatch '\A[0-9a-f]{32}\z' -and
      $g.seat -ceq 'codex' -and $g.issue -eq $Issue -and $g.folder -eq $Target.Repo -and
      $g.author -and $g.comment -match '\A[1-9][0-9]*\z' -and (Test-StopIdentity $receipt $identity)) {
    if ($StopReceipt) {
      if ((Test-StopIdentity $StopReceipt $identity) -and $g.author -ceq $StopReceipt.author -and
          (($g.claimed -eq $true) -or
           ($state.status -ceq 'stopped' -and $StopReceipt.phase -ceq 'tree verified stopped'))) { return $state }
    } elseif ($state.status -ceq 'running' -and $g.claimed -and
        [DateTimeOffset]::Parse($state.started).UtcDateTime -ge $Target.Runner.CreationDate.ToUniversalTime()) {
      return $state
    }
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

function Save-StopPatch($Repo, $Branch, $Saved, $RunFolder) {
  Assert-PlainDirectory (Get-Item -LiteralPath $Repo -Force)
  Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $Repo '.git') -Force)
  $gitArgs = @('--no-optional-locks','-C',$Repo,'-c','core.fsmonitor=false')
  $actual = @(Git ($gitArgs + @('symbolic-ref','--short','HEAD')))[0]
  if ($gitExit -ne 0 -or $actual -cne $Branch) { throw 'Checkout branch changed; checkout left in place.' }
  $head = @(Git ($gitArgs + @('rev-parse','HEAD')))[0]
  if ($gitExit -ne 0 -or $head -cnotmatch '\A[0-9a-f]{40,64}\z') { throw 'Could not pin checkout HEAD.' }
  $base = (Read-PlainFile (Join-Path $RunFolder 'base_commit.txt')).Trim()
  if ($base -cnotmatch '\A[0-9a-f]{40,64}\z') { throw 'Could not pin checkout base; checkout left in place.' }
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
  if ($base -ne $head) {
    $bundle = Join-Path $Saved 'commits.bundle'
    Must-Git ($gitArgs + @('bundle','create',$bundle,'HEAD',"^$base"))
    Must-Git ($gitArgs + @('bundle','verify',$bundle))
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

function Get-SavedStop($BoardRoot, $Issue, $Run) {
  $found = @(Get-ChildItem -LiteralPath $BoardRoot -Filter "saved_${Issue}r${Run}_stopped_*" -Force | ForEach-Object {
    Assert-PlainDirectory $_
    $path = Join-Path $_.FullName 'stop.json'
    $raw = Read-PlainFile $path
    if ($raw.Trim()) {
      $receipt = $raw | ConvertFrom-Json
      if ($receipt.saved -cne $_.Name -or $receipt.issue -cne $Issue -or $receipt.queueRun -cne $Run -or
          $receipt.run -cnotmatch '\A[0-9a-f]{32}\z' -or $receipt.branch -cne "codex/issue-$Issue" -or
          $receipt.comment -notmatch '\A[1-9][0-9]*\z' -or $receipt.phase -cnotin @('stop requested','tree verified stopped')) {
        throw 'Invalid stop receipt. Nothing changed.'
      }
      [pscustomobject]@{ Receipt = $receipt; Path = $path; Folder = $_.FullName }
    }
  })
  if ($found.Count -gt 1) { throw 'Ambiguous saved stop receipts. Nothing changed.' }
  if ($found.Count) { return $found[0] }
}

function Open-StopProcess($ProcessId, [long]$Start, [long]$Tolerance = 0) {
  try { $proc = [Diagnostics.Process]::GetProcessById($ProcessId) }
  catch [ArgumentException] { return }
  $keep = $false
  try {
    $null = $proc.Handle
    $keep = -not $proc.HasExited -and [Math]::Abs($proc.StartTime.ToFileTimeUtc() - $Start) -le $Tolerance
    if ($keep) { return $proc }
  } catch [InvalidOperationException] {
    if (-not $proc.HasExited) { throw }
  } finally { if (-not $keep) { $proc.Dispose() } }
}

function Save-StopTree($Receipt, $Tree) {
  $identities = @{}
  foreach ($row in $Receipt.processes) { $identities[[int]$row.pid] = $row }
  foreach ($proc in $Tree.Values) {
    $identities[$proc.Id] = @{ pid = $proc.Id; start = [string]$proc.StartTime.ToFileTimeUtc() }
  }
  $Receipt.processes = @($identities.Values)
}

function Save-StopRecord($Receipt, $Path) {
  # Publish a whole receipt. On Windows a reader or scanner may briefly block replacement.
  $temp = "$Path.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    Put $temp ($Receipt | ConvertTo-Json -Depth 4)
    for ($attempt = 0; ; $attempt++) {
      try {
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp, $Path, [NullString]::Value) }
        else { [IO.File]::Move($temp, $Path) }
        return
      } catch [IO.IOException] {
        if ($attempt -ge 20 -or ($_.Exception.HResult -band 0xffff) -notin @(32, 33)) { throw }
        Start-Sleep -Milliseconds 100
      }
    }
  } finally { [IO.File]::Delete($temp) }
}

function Stop-CodexDispatch($PcRoot, $Issue, $Run, $Lanes) {
  $boardRoot = Join-Path $PcRoot 'board'
  Assert-PlainDirectory (Get-Item -LiteralPath $boardRoot -Force)
  $dispatch = Join-Path $boardRoot 'lane_dispatch_1201.txt'
  $savedStop = Get-SavedStop $boardRoot $Issue $Run
  $stop = $savedStop.Receipt
  if ($stop) {
    $claim = Read-ClaimReceipt $Issue
    if (-not $claim.run) { throw "No matching live run or unfinished claim for issue #$Issue run $Run." }
    if (-not (Test-StopIdentity $stop $claim)) { throw 'Stop receipt no longer matches the issue claim. Nothing changed.' }
    $lane = @($Lanes | Where-Object { $_[0] -ceq $stop.lane })
    if ($lane.Count -ne 1) { throw 'Stop receipt names an unknown lane.' }
    $board = $lane[0][2]
    $target = @{ Lane = $stop.lane; Repo = Join-Path $PcRoot "$board\repo"; Folder = Join-Path $PcRoot "$board\issue-$Issue" }
  } else {
    $target = Find-LiveDispatch (Read-PlainFile $dispatch) @(Get-CimInstance Win32_Process -OperationTimeoutSec 5) $PcRoot $Issue $Run $Lanes
  }
  $state = Get-StopClaim $target $Issue $Run $stop
  if (-not $state) { throw 'No matching runner claim. Nothing stopped.' }
  $marker = Join-Path $target.Folder "recovered-$($state.run).txt"
  $markerRaw = Read-PlainFile $marker
  if ($markerRaw -or (Test-Path -LiteralPath $marker)) {
    if (-not $stop) { throw 'Run already has a recovery record. Nothing stopped.' }
    $markerReceipt = $markerRaw | ConvertFrom-Json
    if (-not (Test-StopIdentity $stop $markerReceipt) -or $stop.saved -cne $markerReceipt.saved) {
      throw 'Recovery marker belongs to another operation. Nothing changed.'
    }
  }

  $issueLockPath = Issue-LockPath $Issue
  $laneLockPath = "$($target.Repo).checkout.lock"
  $route = "issues/comments/$($state.github.comment)"
  $tree = @{}
  $issueLock = $null; $laneLock = $null; $slotLock = $null
  try {
    if (-not $stop -or $stop.phase -ceq 'stop requested') {
      . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
      Initialize-RunTree
      if ($stop) {
        foreach ($row in $stop.processes) {
          $proc = Open-StopProcess $row.pid $row.start
          if ($proc) { $tree[$proc.Id] = $proc }
        }
      } else {
        # Keep handles to the proven processes so a reused PID cannot become the target.
        foreach ($row in @($target.Process, $target.Runner)) {
          $proc = Open-StopProcess $row.ProcessId ($row.CreationDate.ToFileTimeUtc()) 10000
          if (-not $proc) { throw 'No matching live run: process identity changed.' }
          $tree[$proc.Id] = $proc
        }
        $latest = Find-LiveDispatch (Read-PlainFile $dispatch) @(Get-CimInstance Win32_Process -OperationTimeoutSec 5) $PcRoot $Issue $Run $Lanes
        if ($latest.Process.ProcessId -ne $target.Process.ProcessId -or $latest.Runner.ProcessId -ne $target.Runner.ProcessId -or
            (Get-StopClaim $latest $Issue $Run).run -cne $state.run -or -not (Test-StopLockHeld $issueLockPath) -or
            -not (Test-StopLockHeld $laneLockPath)) { throw 'No matching live run: claim or lane lock changed.' }
      }
      if (-not $stop) {
        $comment = Require-Gh 'GET' $route
        if (-not (Test-ClaimComment $comment (Read-ClaimReceipt $Issue) $state.github.author) -or
            ($comment.body -split '\r?\n') -cnotcontains 'Runner status: running') { throw 'GitHub status no longer matches the running claim.' }
        if (@($tree[[int]$target.Process.ProcessId], $tree[[int]$target.Runner.ProcessId] | Where-Object HasExited).Count) {
          throw 'No matching live run: runner already exited.'
        }
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
        $dir = New-Item -ItemType Directory -Path (Join-Path $boardRoot "saved_${Issue}r${Run}_stopped_$stamp")
        $stop = [pscustomobject]@{ issue = $Issue; queueRun = $Run; run = $state.run; branch = $state.branch
          comment = $state.github.comment; author = $state.github.author; lane = $target.Lane
          saved = $dir.Name; phase = 'stop requested'; processes = @(); finished = ''
          eventLogged = $false; patchSaved = $false }
        $savedStop = @{ Path = Join-Path $dir.FullName 'stop.json'; Folder = $dir.FullName }
      } elseif (@($tree.Values | Where-Object { -not $_.HasExited }).Count) {
        $comment = Require-Gh 'GET' $route
        if (-not (Test-ClaimComment $comment $stop $state.github.author)) {
          throw 'Status comment no longer matches the stop receipt. Nothing changed.'
        }
      }
      Update-RunTree $tree
      if (-not @($tree.Values | Where-Object { -not $_.HasExited }).Count) { $issueLock = Wait-StopLock $issueLockPath }
      if (-not (Get-StopClaim $target $Issue $Run $stop)) { throw 'Runner claim changed. Nothing stopped.' }
      Save-StopTree $stop $tree
      Save-StopRecord $stop $savedStop.Path
      # Preserve the checkout even if stopping only part of the tree releases the lane.
      # The marker carries the same run receipt, not proof that the stop succeeded.
      Save-StopRecord $stop $marker
      $script:out = $savedStop.Folder
      try {
        Update-RunTree $tree
        $first = $tree.Values | Where-Object { -not $_.HasExited } | Sort-Object StartTime | Select-Object -First 1
        if ($first) { Stop-RunTree $first $tree (Join-Path $savedStop.Folder 'kill.txt') | Write-Host }
        $stop.phase = 'tree verified stopped'
        $stop.finished = [DateTime]::UtcNow.ToString('o')
      } finally {
        Save-StopTree $stop $tree
        Save-StopRecord $stop $savedStop.Path
        Save-StopRecord $stop $marker
        if ($stop.phase -ceq 'stop requested') {
          $exited = (($tree.Values | Where-Object HasExited | ForEach-Object Id | Sort-Object) -join ',')
          try { Write-QueueLine $dispatch "$([DateTime]::UtcNow.ToString('s'))Z STOP INCOMPLETE $Issue r$Run on lane $($target.Lane), exited PIDs $exited, details $($savedStop.Folder)" }
          catch { Write-Warning "Board event not recorded: $($_.Exception.Message)" }
        }
      }
    }

    if (-not $issueLock) { $issueLock = Wait-StopLock $issueLockPath }
    $state = Get-StopClaim $target $Issue $Run $stop
    if (-not $state) { throw 'Stopped tree, but the issue claim changed. GitHub left alone.' }
    $script:out = $savedStop.Folder
    $comment = Require-Gh 'GET' $route
    if (-not (Test-ClaimComment $comment $stop $state.github.author)) {
      throw 'Stopped tree, but the status comment now belongs to another run. GitHub left alone.'
    }
    if (-not $stop.eventLogged) {
      $exited = (($stop.processes | ForEach-Object pid | Sort-Object) -join ',')
      Write-QueueLine $dispatch "$([DateTime]::UtcNow.ToString('s'))Z STOPPED $Issue r$Run on lane $($target.Lane), exited PIDs $exited, details $($savedStop.Folder)"
      $stop.eventLogged = $true
      Save-StopRecord $stop $savedStop.Path
    }
    if (-not $stop.patchSaved) {
      $laneLock = Wait-StopLock $laneLockPath
      $checkout = Get-StopCheckout $target $state $PcRoot
      if ($checkout.Slot) {
        $slotLock = Wait-StopLock (Join-Path $checkout.Slot '.slot-lease')
        if ((Read-PlainFile (Join-Path $checkout.Slot 'owner.txt')) -cne $checkout.Owner) { throw 'Warm slot ownership changed.' }
      }
      if ($checkout.Repo) { Save-StopPatch $checkout.Repo $state.branch $savedStop.Folder $target.Folder }
      $stop.patchSaved = $true
      Save-StopRecord $stop $savedStop.Path
    }

    $body = [regex]::Replace($comment.body, '(?m)^Runner status: [^\r\n]*', 'Runner status: stopped by Ryan')
    $body = [regex]::Replace($body, '(?m)^- Finished \(UTC\):[^\r\n]*', "- Finished (UTC): $($stop.finished)")
    $body = [regex]::Replace($body, '(?m)^- Result:[^\r\n]*', '- Result: stopped by Ryan')
    if ($body -cne $comment.body) {
      $null = Invoke-Gh 'PATCH' $route @{ body = $body }
      if (-not $ghOK) { throw 'GitHub update incomplete: status comment not edited. Rerun the same stop command.' }
    }
    $null = Invoke-Gh 'DELETE' "issues/$Issue/labels/running"
    if (-not $ghOK) {
      # DELETE can fail after GitHub applied it or if a previous attempt removed the label.
      $issueState = Require-Gh 'GET' "issues/$Issue"
      if ($null -eq $issueState.labels -or $issueState.labels.name -contains 'running') {
        throw 'GitHub update incomplete: running label not cleared. Rerun the same stop command.'
      }
    }
    $state.status = 'stopped'
    $state.reason = 'stopped by Ryan'
    $state.finished = $stop.finished
    $state.github.claimed = $false
    Save-State $state (Join-Path $target.Folder 'status.json') -NoBackup
    Save-ClaimReceipt $Issue @{}
    Write-Host "Stopped issue #$Issue run $Run on lane $($target.Lane). Checkout left in place. Stop files: $($savedStop.Folder)"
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
