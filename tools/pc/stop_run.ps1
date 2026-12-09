# Stop one numbered Codex dispatch (Refs #2870, #3411) or stop/resume one GPU queue job (Refs #3404).
param([string]$Issue, [string]$Run, [string]$GpuJob, [string]$ResumeGpuJob)
$ErrorActionPreference = 'Stop'

function Test-DispatchWrapperCommandLine([string]$CommandLine, [string]$WrapperPath) {
  if (-not $CommandLine) { return $false }
  $escaped = [regex]::Escape([IO.Path]::GetFullPath($WrapperPath)).Replace('\\', '[\\/]')
  $cmdExe = '(?:"(?:[^"]*[\\/])?cmd(?:\.exe)?"|(?:[^\s"]*[\\/])?cmd(?:\.exe)?)'
  $flags = '(?:\s+/[ds])*'
  return $CommandLine -imatch "\A\s*$cmdExe$flags\s+/c\s+(?:`"$escaped`"|`"`"$escaped`"`"|$escaped)\s*\z"
}

function Get-LiveDispatch($History, $Processes, [string]$Root, [string]$Issue, [string]$Run, $Lanes) {
  $wrapperPath = Join-Path $Root "CODEX_SOL_${Issue}Q_$Run.bat"
  $pattern = "(?m)^(?<at>\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ) STARTED $Issue r$Run on lane (?<lane>[A-L]) \((?<build>build_[b-m]), (?<board>board(?:_[b-l])?)\\repo\)(?<rest>(?:,[^\r\n]*)?)\r?$"
  foreach ($m in [regex]::Matches($History, $pattern)) {
    $lane, $build, $board = $m.Groups['lane'].Value, $m.Groups['build'].Value, $m.Groups['board'].Value
    if (-not ($Lanes | Where-Object { $_[0] -ceq $lane -and $_[1] -ceq $build -and $_[2] -ceq $board })) { continue }
    $meta = $m.Groups['rest'].Value -replace '\s*\[[^\r\n]*$', ''
    $wmiHits = [regex]::Matches($meta, '(?i)(?:^|,\s*)WMI\b')
    if ($wmiHits.Count -gt 1) { continue }
    if ($wmiHits.Count -eq 1 -and $meta -notmatch '(?:^|,\s*)WMI\s+0(?=\s*(?:,|$))') { continue }
    $expectedPid = $null
    $pidHits = [regex]::Matches($meta, '(?i)(?:^|,\s*)PID\b')
    if ($pidHits.Count -gt 1) { continue }
    if ($pidHits.Count -eq 1) {
      if ($meta -notmatch '(?:^|,\s*)PID\s+(?<pid>[1-9][0-9]*)(?=\s*(?:,|$))') { continue }
      $expectedPid = $Matches['pid']
    }
    $at = [DateTimeOffset]::Parse($m.Groups['at'].Value).UtcDateTime
    $rootProcesses = @($Processes | Where-Object {
      ($null -eq $expectedPid -or "$($_.ProcessId)" -ceq $expectedPid) -and $_.Name -eq 'cmd.exe' -and
        (Test-DispatchWrapperCommandLine $_.CommandLine $wrapperPath) -and $_.CreationDate -and
        [Math]::Abs(($_.CreationDate.ToUniversalTime() - $at).TotalSeconds) -le 30
    })
    if ($rootProcesses.Count -gt 1) { throw 'Ambiguous live run: more than one wrapper process for the dispatch.' }
    if ($rootProcesses.Count -ne 1) { continue }
    $rootProcess = $rootProcesses[0]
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

function Test-GpuJobName([string]$Name) {
  if ([string]::IsNullOrEmpty($Name) -or $Name -cne $Name.Trim()) { return $false }
  if ($Name.Contains('..') -or $Name.EndsWith('.')) { return $false }
  return $Name -cmatch '\A[a-zA-Z0-9_-][a-zA-Z0-9_ .-]*\z'
}

function Test-GpuWorkerCommandLine([string]$CommandLine, [string]$PcRoot, [string]$BatchName) {
  if (-not $CommandLine) { return $false }
  $rootClean = [IO.Path]::GetFullPath($PcRoot).TrimEnd('\', '/')
  $rootEsc = [regex]::Escape($rootClean).Replace('\\', '[\\/]')
  $nameEsc = [regex]::Escape($BatchName)
  $qScript = '(?:"(?:[^"]*[\\/])?gpu_queue\.js"|(?:[^\s"]*[\\/])?gpu_queue\.js)'
  $qWorker = '(?:"worker"|worker)'
  $qRoot = "(?:`"$rootEsc[\\/]?`"|$rootEsc[\\/]?)"
  $qName = "(?:`"$nameEsc`"|$nameEsc)"
  return $CommandLine -imatch "\s+$qScript\s+$qWorker\s+$qRoot\s+$qName\s*$"
}

function Test-GpuBatchCommandLine([string]$CommandLine, [string]$RunningBatchPath) {
  if (-not $CommandLine) { return $false }
  if ($CommandLine -imatch '\s/d\s+/s\s+/c\s+""%PC_GPU_QUEUE_BAT%""\s*$') { return $true }
  $escaped = [regex]::Escape([IO.Path]::GetFullPath($RunningBatchPath)).Replace('\\', '[\\/]')
  return $CommandLine -imatch "\s/c\s+`"+$escaped`"+\s*$"
}

function Find-LiveGpuJob($PcRoot, [string]$GpuJob, $Processes) {
  if (-not (Test-GpuJobName $GpuJob)) {
    throw "Invalid GPU queue job name '$GpuJob'. Pass the exact queue batch name. Nothing stopped."
  }
  $pcDir = Get-Item -LiteralPath $PcRoot -Force -ErrorAction Stop
  Assert-PlainDirectory $pcDir
  $queue = Join-Path $pcDir.FullName 'queue'
  $runningDir = Join-Path $queue 'running'
  $logsDir = Join-Path $queue 'logs'
  foreach ($dirPath in @($queue, $runningDir, $logsDir, (Join-Path $queue 'done'), (Join-Path $queue 'failed'))) {
    Assert-PlainDirectory (Get-Item -LiteralPath $dirPath -Force -ErrorAction Stop)
  }
  $allEntries = @(Get-ChildItem -LiteralPath $runningDir -Force | Where-Object { $_.Extension -ieq '.bat' })
  $exactEntries = @($allEntries | Where-Object { $_.Name -ieq $GpuJob -or $_.BaseName -ieq $GpuJob })
  if ($exactEntries.Count -eq 0) {
    $partial = @($allEntries | Where-Object {
      $_.Name.IndexOf($GpuJob, [StringComparison]::OrdinalIgnoreCase) -ge 0
    })
    if ($partial.Count -gt 1) {
      $names = ($partial | ForEach-Object Name | Sort-Object) -join ', '
      throw "Ambiguous GPU job '$GpuJob': matches more than one running job ($names). Pass the exact queue batch name. Nothing stopped."
    }
    if ($partial.Count -eq 1) {
      throw "No exact matching running GPU job '$GpuJob' (never stops by name pattern alone; pass exact name '$($partial[0].Name)'). Nothing stopped."
    }
    throw "No matching running GPU job '$GpuJob'. Nothing stopped."
  }
  if ($exactEntries.Count -gt 1) {
    $names = ($exactEntries | ForEach-Object Name | Sort-Object) -join ', '
    throw "Ambiguous running GPU job '$GpuJob' ($names). Nothing stopped."
  }
  $batchFile = $exactEntries[0]
  if ($batchFile -isnot [IO.FileInfo] -or ($batchFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "Running queue entry is not a plain batch file: $($batchFile.FullName). Nothing stopped."
  }
  $batchName = $batchFile.Name
  $gpuMode = Get-QueueGpuMode $batchFile
  if (-not $gpuMode) {
    throw "Running batch '$batchName' is not a marked GPU queue job (missing or invalid PC_GPU_QUEUE mark). Nothing stopped."
  }
  $statusPath = Join-Path $logsDir "$batchName.status.json"
  $state = Get-QueueState $statusPath
  if (-not $state -or $state.status -cne 'running') {
    $seenStatus = if ($state -and $state.status) { $state.status } else { 'missing' }
    throw "Queue record for '$batchName' is not running (status '$seenStatus'). Nothing stopped."
  }
  if ($null -eq $state.attempt -or [string]$state.attempt -cnotmatch '\A[1-9][0-9]*\z') {
    throw "Queue record for '$batchName' has an invalid attempt count. Nothing stopped."
  }
  if (-not $state.worker -or [string]$state.worker.pid -cnotmatch '\A[1-9][0-9]*\z' -or
      [string]$state.worker.start -cnotmatch '\A[0-9]{15,20}\z') {
    throw "Queue record for '$batchName' has no worker PID and start time. Nothing stopped."
  }
  $matchingWorkers = @($Processes | Where-Object {
    $_.Name -ieq 'node.exe' -and (Test-GpuWorkerCommandLine $_.CommandLine $pcDir.FullName $batchName)
  })
  if ($matchingWorkers.Count -gt 1) {
    $pids = ($matchingWorkers | ForEach-Object ProcessId | Sort-Object) -join ', '
    throw "Ambiguous live GPU job '$batchName': more than one matching worker process (PIDs $pids). Nothing stopped."
  }
  $workerPid = [int]$state.worker.pid
  $workerStart = [long]$state.worker.start
  $workerRow = $matchingWorkers | Where-Object {
    $_.ProcessId -eq $workerPid -and $_.CreationDate -and
      [Math]::Abs($_.CreationDate.ToFileTimeUtc() - $workerStart) -le 10000000
  } | Select-Object -First 1
  if (-not $workerRow) {
    throw "No matching live GPU worker for '$batchName' (recorded PID $workerPid). Nothing stopped."
  }
  $batchChildren = @($Processes | Where-Object {
    $_.ParentProcessId -eq $workerRow.ProcessId -and $_.Name -ieq 'cmd.exe' -and
      (Test-GpuBatchCommandLine $_.CommandLine $batchFile.FullName) -and
      $_.CreationDate -and $_.CreationDate -ge $workerRow.CreationDate
  })
  if ($batchChildren.Count -gt 1) {
    $pids = ($batchChildren | ForEach-Object ProcessId | Sort-Object) -join ', '
    throw "Ambiguous live GPU job '$batchName': more than one live batch process under worker PID $($workerRow.ProcessId) (PIDs $pids). Nothing stopped."
  }
  if ($batchChildren.Count -eq 0) {
    throw "No matching live GPU batch process under worker PID $($workerRow.ProcessId) for '$batchName'. Nothing stopped."
  }
  return [pscustomobject]@{
    Name = $batchName
    Batch = $batchFile
    Mode = $gpuMode
    StatusPath = $statusPath
    State = $state
    Worker = $workerRow
    BatchProcess = $batchChildren[0]
    QueueRoot = $queue
    LogsDir = $logsDir
  }
}

function Open-GpuClaimProcess($Identity) {
  if (-not $Identity -or [string]$Identity.pid -cnotmatch '\A[1-9][0-9]*\z') { return $null }
  $pidValue = [int]$Identity.pid
  $startRaw = [string]$Identity.startTime
  if ($startRaw) {
    if ($startRaw -cnotmatch '\A[0-9]{15,20}\z') { return $null }
    $proc = Open-StopProcess $pidValue ([long]$startRaw) 0
    if (-not $proc) { return $null }
    $exeRaw = [string]$Identity.exe
    if ($exeRaw -and $proc.ProcessName.ToLowerInvariant() -cne $exeRaw.ToLowerInvariant()) {
      $proc.Dispose()
      return $null
    }
    return $proc
  }
  try { $proc = [Diagnostics.Process]::GetProcessById($pidValue) }
  catch [ArgumentException] { return $null }
  $keep = $false
  try {
    $null = $proc.Handle
    $keep = -not $proc.HasExited
    if ($keep) { return $proc }
  } catch [InvalidOperationException] {
    if (-not $proc.HasExited) { throw }
  } finally { if (-not $keep) { $proc.Dispose() } }
}

function Assert-GpuJobNotMeasuringSolo($PcRoot, $Target, $Tree) {
  $claimFiles = @(Get-ChildItem -LiteralPath $PcRoot -Force | Where-Object {
    $_.Name -ieq 'gpu_solo' -or $_.Name -imatch '\Agpu_slot_[1-9][0-9]*\z'
  })
  foreach ($file in $claimFiles) {
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "GPU claim file is not a plain file: $($file.FullName). Nothing stopped."
    }
    $raw = Read-QueueText $file.FullName
    if (-not $raw -or -not $raw.Trim()) { continue }
    $claim = $null
    try { $claim = $raw | ConvertFrom-Json }
    catch {
      if ($file.Name -ieq 'gpu_solo' -or $Target.Mode -ceq 'solo') {
        throw "Refused: cannot verify active solo timing state ($($file.Name) is unreadable). Nothing stopped."
      }
      continue
    }
    $isSolo = ($file.Name -ieq 'gpu_solo') -or ([string]$claim.mode -ceq 'solo')
    $identities = if ([string]$claim.state -ceq 'orphaned_child') {
      @($claim.survivors | Where-Object { $_ })
    } else {
      @($claim, $claim.child) | Where-Object { $_ -and $_.pid }
    }
    $opened = @()
    try {
      foreach ($id in $identities) {
        $proc = Open-GpuClaimProcess $id
        if ($proc) { $opened += [pscustomobject]@{ Identity = $id; Process = $proc } }
      }
      if (-not $opened.Count) { continue }
      $inTree = $false
      foreach ($row in $opened) {
        if ($Tree.ContainsKey($row.Process.Id) -and
            $Tree[$row.Process.Id].StartTime.ToFileTimeUtc() -eq $row.Process.StartTime.ToFileTimeUtc()) {
          $inTree = $true
          break
        }
      }
      $sameKey = $claim.jobKey -and ([string]$claim.jobKey -ieq $Target.Name)
      if ($isSolo) {
        if ($sameKey -or $inTree -or (-not $claim.jobKey -and $Target.Mode -ceq 'solo')) {
          throw "Refused: GPU job '$($Target.Name)' is a frame-timing solo run already being measured (claim $($claim.token), PID $($claim.pid)). Nothing stopped."
        }
      } elseif ($sameKey) {
        foreach ($row in $opened) {
          if ($row.Identity.startTime -and $row.Identity.exe -and -not $Tree.ContainsKey($row.Process.Id)) {
            $Tree[$row.Process.Id] = $row.Process
            $row.Process = $null
          }
        }
      }
    } finally {
      foreach ($row in $opened) { if ($row.Process) { $row.Process.Dispose() } }
    }
  }
}

function Append-GpuWatcherLog($LogsDir, [string]$Line) {
  $watcherLog = Join-Path $LogsDir 'watcher.log'
  $existing = Get-Item -LiteralPath $watcherLog -Force -ErrorAction SilentlyContinue
  if ($existing -and ($existing -isnot [IO.FileInfo] -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    Write-Warning "Watcher log is not a plain file: $watcherLog"
    return
  }
  for ($attempt = 0; ; $attempt++) {
    try {
      [IO.File]::AppendAllText($watcherLog, $Line + [Environment]::NewLine, $utf8)
      return
    } catch [IO.IOException] {
      if ($attempt -ge 10 -or ($_.Exception.HResult -band 0xffff) -notin @(32, 33)) {
        Write-Warning "Watcher log not updated: $($_.Exception.Message)"
        return
      }
      Start-Sleep -Milliseconds 100
    }
  }
}

function Stop-GpuJob($PcRoot, [string]$GpuJob) {
  $target = Find-LiveGpuJob $PcRoot $GpuJob @(Get-CimInstance Win32_Process -OperationTimeoutSec 5)
  . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
  Initialize-RunTree
  $tree = @{}
  $logStream = $null
  try {
    $workerProc = Open-StopProcess $target.Worker.ProcessId ([long]$target.State.worker.start) 0
    if (-not $workerProc) { throw 'No matching live GPU job: worker exited or identity changed. Nothing stopped.' }
    $tree[$workerProc.Id] = $workerProc
    $batchProc = Open-StopProcess $target.BatchProcess.ProcessId ($target.BatchProcess.CreationDate.ToFileTimeUtc()) 10000
    if (-not $batchProc) { throw 'No matching live GPU job: batch process exited or identity changed. Nothing stopped.' }
    if ($batchProc.StartTime -lt $workerProc.StartTime) {
      $batchProc.Dispose()
      throw 'No matching live GPU job: batch creation time predates worker. Nothing stopped.'
    }
    $tree[$batchProc.Id] = $batchProc
    Update-RunTree $tree
    Assert-GpuJobNotMeasuringSolo $PcRoot $target $tree
    $parkedDirPath = Join-Path $target.QueueRoot 'parked'
    if ((Test-Path -LiteralPath $parkedDirPath)) {
      Assert-PlainDirectory (Get-Item -LiteralPath $parkedDirPath -Force -ErrorAction Stop)
    }
    $parkedPath = Join-Path $parkedDirPath $target.Name
    if ((Test-Path -LiteralPath $parkedPath)) {
      throw "Refused: parked queue entry '$($target.Name)' already exists in $parkedDirPath; cannot park running copy without overwriting it. Nothing stopped."
    }
    $pendingPath = Join-Path $target.QueueRoot $target.Name
    if ((Test-Path -LiteralPath $pendingPath)) {
      throw "Refused: pending queue entry '$($target.Name)' already exists in $($target.QueueRoot); cannot park running copy without overwriting it. Nothing stopped."
    }
    $logPath = Join-Path $target.LogsDir "$($target.Name).log"
    $logItem = Get-Item -LiteralPath $logPath -Force -ErrorAction SilentlyContinue
    if ($logItem -and ($logItem -isnot [IO.FileInfo] -or ($logItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
      throw "Queue log is not a plain file: $logPath. Nothing stopped."
    }
    $parkIntentPath = Get-QueueParkIntentPath $target.QueueRoot $target.Name
    $parkIntentItem = Get-Item -LiteralPath $parkIntentPath -Force -ErrorAction SilentlyContinue
    if ($parkIntentItem -and ($parkIntentItem -isnot [IO.FileInfo] -or ($parkIntentItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
      throw "Queue park intent is not a plain file: $parkIntentPath. Nothing stopped."
    }
    # Hold Write with ReadWrite share so Recover-Queue (FileShare.None) and queue-finish (FileShare.Read) cannot race.
    $logStream = [IO.File]::Open($logPath, 'OpenOrCreate', 'Write', [IO.FileShare]::ReadWrite)
    $latest = Find-LiveGpuJob $PcRoot $GpuJob @(Get-CimInstance Win32_Process -OperationTimeoutSec 5)
    if ($latest.Name -cne $target.Name -or $latest.Worker.ProcessId -ne $target.Worker.ProcessId -or
        $latest.BatchProcess.ProcessId -ne $target.BatchProcess.ProcessId -or
        [string]$latest.State.worker.start -cne [string]$target.State.worker.start -or
        [int]$latest.State.attempt -ne [int]$target.State.attempt -or
        $workerProc.HasExited -or $batchProc.HasExited) {
      throw 'No matching live GPU job: worker, batch or queue record changed before stop. Nothing stopped.'
    }
    Update-RunTree $tree
    Assert-GpuJobNotMeasuringSolo $PcRoot $target $tree
    if (-not [IO.File]::Exists($target.Batch.FullName) -or (Test-Path -LiteralPath $parkedPath) -or (Test-Path -LiteralPath $pendingPath)) {
      throw 'Queue entry moved before stop. Nothing stopped.'
    }

    $killLog = Join-Path $target.LogsDir "$($target.Name).stop.log"
    $killLogItem = Get-Item -LiteralPath $killLog -Force -ErrorAction SilentlyContinue
    if ($killLogItem -and ($killLogItem -isnot [IO.FileInfo] -or ($killLogItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
      throw "Stop kill log is not a plain file: $killLog. Nothing stopped."
    }
    $null = Ensure-QueueParkedDirectory $target.QueueRoot
    # Record park intent tied to the live claim BEFORE killing anything, so a crash mid-stop
    # (or a concurrent finish/orphan recovery) parks the job without spending an attempt.
    $parkIntent = [pscustomobject]@{
      job = $target.Name
      attempt = [int]$target.State.attempt
      worker = [pscustomobject]@{
        pid = [int]$target.State.worker.pid
        start = [string]$target.State.worker.start
      }
      requested_at = [DateTime]::UtcNow.ToString('o')
      reason = 'parked by stop_run'
    }
    Save-StopRecord $parkIntent $parkIntentPath

    $simulateFailedKill = $env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FAIL_KILL -eq '1'
    try {
      # End the worker first while tree handles are pinned so it cannot race into queue-finish when cmd.exe exits.
      if (-not $simulateFailedKill -and -not $workerProc.HasExited) {
        try { $workerProc.Kill() } catch { if (-not $workerProc.HasExited) { throw } }
        $null = $workerProc.WaitForExit(5000)
      }
      Stop-RunTree $batchProc $tree $killLog | Write-Host
    } catch {
      $killError = $_
      try { Update-RunTree $tree } catch { }
      $exitedPids = @($tree.Values | Where-Object { $_.HasExited } | ForEach-Object { $_.Id } | Sort-Object)
      $exited = ($exitedPids -join ',')
      $nothingExited = ($exitedPids.Count -eq 0) -and (-not $workerProc.HasExited) -and (-not $batchProc.HasExited)
      $intentDropped = $false
      if ($nothingExited) {
        try {
          Remove-QueueParkIntent $target.QueueRoot $target.Name
          $intentDropped = $true
        } catch {
          Write-Warning "Could not remove park intent after failed kill: $($_.Exception.Message)"
        }
      }
      $intentNote = if ($intentDropped) { 'park intent cleared' } else { 'park intent kept' }
      $incomplete = "[$([DateTime]::UtcNow.ToString('o'))] $($target.Name): STOP INCOMPLETE (exited PIDs $exited; $intentNote): $($killError.Exception.Message)"
      try {
        $null = $logStream.Seek(0, [IO.SeekOrigin]::End)
        $bytes = $utf8.GetBytes($incomplete + [Environment]::NewLine)
        $logStream.Write($bytes, 0, $bytes.Length)
        $logStream.Flush()
      } catch { }
      Append-GpuWatcherLog $target.LogsDir $incomplete
      throw $killError
    }

    if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_STOP_AFTER_KILL -eq '1') {
      throw 'Simulated stop interruption after worker and process tree exited (PC_TEST_STOP_AFTER_KILL=1).'
    }

    $parkedAttempt = [Math]::Max(0, [int]$target.State.attempt - 1)
    $parkedAt = [DateTime]::UtcNow.ToString('o')
    $exited = (($tree.Values | ForEach-Object Id | Sort-Object) -join ',')
    $parkState = [pscustomobject]@{
      status = 'parked'
      attempt = $parkedAttempt
      failure_kind = ''
      exit = 0
      target = "parked/$($target.Name)"
      reason = 'parked by stop_run'
      parked = $true
      parked_at = $parkedAt
    }
    # Crash-safe two-phase move matching Complete-QueueJob so Recover-Queue completes the same park move if interrupted.
    Save-StopRecord $parkState $target.StatusPath
    [IO.File]::Move($target.Batch.FullName, $parkedPath)
    $parkState.target = 'moved'
    Save-StopRecord $parkState $target.StatusPath
    Remove-QueueParkIntent $target.QueueRoot $target.Name

    $jobLine = "[$([DateTime]::Now.ToString('s'))] parked by stop_run (waiting for explicit resume); moved running/$($target.Name) to parked/$($target.Name) ($parkedAttempt attempts used, stopped PIDs $exited)"
    $null = $logStream.Seek(0, [IO.SeekOrigin]::End)
    $bytes = $utf8.GetBytes($jobLine + [Environment]::NewLine)
    $logStream.Write($bytes, 0, $bytes.Length)
    $logStream.Flush()
    Append-GpuWatcherLog $target.LogsDir "[$parkedAt] $($target.Name): parked by stop_run (waiting for explicit resume; $parkedAttempt attempts used, stopped PIDs $exited)"
    Write-Host "Stopped and parked GPU job '$($target.Name)' (exited PIDs $exited, $parkedAttempt attempts used). Parked at $parkedPath; resume with stop_run.bat -ResumeGpuJob $($target.Name). Outputs left in place."
  } finally {
    if ($logStream) { $logStream.Dispose() }
    foreach ($proc in $tree.Values) { $proc.Dispose() }
  }
}

function Resolve-ParkedGpuJobTarget([string]$BatchName, $State) {
  if (-not $State -or $State.status -cne 'parked') {
    $seenStatus = if ($State -and $State.status) { $State.status } else { 'missing' }
    throw "Queue record for '$BatchName' is not parked (status '$seenStatus'). Nothing resumed."
  }
  if ($null -eq $State.attempt -or [string]$State.attempt -cnotmatch '\A(?:0|[1-9][0-9]*)\z') {
    throw "Queue record for '$BatchName' has an invalid attempt count. Nothing resumed."
  }
  $parkedAs = if ($State.PSObject.Properties['parked_as'] -and $State.parked_as) { [string]$State.parked_as } else { '' }
  if ($parkedAs -and $parkedAs -ine $BatchName) {
    throw "Refused: queue record for '$BatchName' belongs to parked entry '$parkedAs'; pass that exact suffixed name to resume it. Nothing resumed."
  }
  $isSuffixed = $BatchName -imatch '\A(?<base>.+)\.parked-[a-f0-9]{32}\.bat\z'
  $expectedOrig = if ($isSuffixed) { "$($Matches['base']).bat" } else { $BatchName }
  $origProp = if ($State.PSObject.Properties['original_job'] -and $State.original_job) { [string]$State.original_job } else { '' }
  if ($isSuffixed) {
    if (-not $origProp) {
      throw "Queue record for suffixed parked batch '$BatchName' is missing original_job. Nothing resumed."
    }
    if (-not (Test-GpuJobName $origProp) -or $origProp -inotmatch '\.bat\z' -or $origProp -ine $expectedOrig) {
      throw "Queue record for suffixed parked batch '$BatchName' has invalid original_job '$origProp'. Nothing resumed."
    }
    return $origProp
  }
  if ($origProp -and $origProp -ine $BatchName) {
    throw "Queue record for '$BatchName' has mismatched original_job '$origProp'. Nothing resumed."
  }
  return $BatchName
}

function Resume-GpuJob($PcRoot, [string]$GpuJob) {
  if (-not (Test-GpuJobName $GpuJob)) {
    throw "Invalid GPU queue job name '$GpuJob'. Pass the exact queue batch name. Nothing resumed."
  }
  $pcDir = Get-Item -LiteralPath $PcRoot -Force -ErrorAction Stop
  Assert-PlainDirectory $pcDir
  $queue = Join-Path $pcDir.FullName 'queue'
  $runningDir = Join-Path $queue 'running'
  $logsDir = Join-Path $queue 'logs'
  $parkedDir = Join-Path $queue 'parked'
  foreach ($dirPath in @($queue, $runningDir, $logsDir, (Join-Path $queue 'done'), (Join-Path $queue 'failed'))) {
    Assert-PlainDirectory (Get-Item -LiteralPath $dirPath -Force -ErrorAction Stop)
  }
  $parkedEntries = @()
  if ((Test-Path -LiteralPath $parkedDir)) {
    Assert-PlainDirectory (Get-Item -LiteralPath $parkedDir -Force -ErrorAction Stop)
    $parkedEntries = @(Get-ChildItem -LiteralPath $parkedDir -Force | Where-Object { $_.Extension -ieq '.bat' })
  }
  $exactEntries = @($parkedEntries | Where-Object { $_.Name -ieq $GpuJob -or $_.BaseName -ieq $GpuJob })
  $fromParked = $true
  if ($exactEntries.Count -eq 0) {
    $pendingExact = @(Get-ChildItem -LiteralPath $queue -Force | Where-Object {
      $_.Extension -ieq '.bat' -and ($_.Name -ieq $GpuJob -or $_.BaseName -ieq $GpuJob)
    } | Where-Object {
      $st = Get-QueueState (Join-Path $logsDir "$($_.Name).status.json")
      $st -and $st.status -ceq 'parked'
    })
    if ($pendingExact.Count -eq 1) {
      $exactEntries = $pendingExact
      $fromParked = $false
    } else {
      $partial = @($parkedEntries | Where-Object {
        $_.Name.IndexOf($GpuJob, [StringComparison]::OrdinalIgnoreCase) -ge 0
      })
      if ($partial.Count -gt 1) {
        $names = ($partial | ForEach-Object Name | Sort-Object) -join ', '
        throw "Ambiguous parked GPU job '$GpuJob': matches more than one parked job ($names). Pass the exact queue batch name. Nothing resumed."
      }
      if ($partial.Count -eq 1) {
        throw "No exact matching parked GPU job '$GpuJob' (never resumes by name pattern alone; pass exact name '$($partial[0].Name)'). Nothing resumed."
      }
      throw "No matching parked GPU job '$GpuJob'. Nothing resumed."
    }
  }
  if ($exactEntries.Count -gt 1) {
    $names = ($exactEntries | ForEach-Object Name | Sort-Object) -join ', '
    throw "Ambiguous parked GPU job '$GpuJob' ($names). Nothing resumed."
  }
  $batchFile = $exactEntries[0]
  if ($batchFile -isnot [IO.FileInfo] -or ($batchFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "Parked queue entry is not a plain batch file: $($batchFile.FullName). Nothing resumed."
  }
  $batchName = $batchFile.Name
  $gpuMode = Get-QueueGpuMode $batchFile
  if (-not $gpuMode) {
    throw "Parked batch '$batchName' is not a marked GPU queue job (missing or invalid PC_GPU_QUEUE mark). Nothing resumed."
  }
  $statusPath = Join-Path $logsDir "$batchName.status.json"
  $preState = Get-QueueState $statusPath
  $targetName = Resolve-ParkedGpuJobTarget $batchName $preState
  $targetStatusPath = Join-Path $logsDir "$targetName.status.json"
  $targetStatusItem = Get-Item -LiteralPath $targetStatusPath -Force -ErrorAction SilentlyContinue
  if ($targetStatusItem -and ($targetStatusItem -isnot [IO.FileInfo] -or ($targetStatusItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "Queue status is not a plain file: $targetStatusPath. Nothing resumed."
  }
  $runningPath = Join-Path $runningDir $targetName
  if ((Test-Path -LiteralPath $runningPath)) {
    throw "Refused: GPU job '$targetName' is already running. Nothing resumed."
  }
  if ($batchName -ine $targetName -and (Test-Path -LiteralPath (Join-Path $runningDir $batchName))) {
    throw "Refused: GPU job '$batchName' is already running. Nothing resumed."
  }
  $pendingPath = Join-Path $queue $targetName
  $needsMove = $fromParked -or ($batchName -ine $targetName)
  if ($needsMove -and (Test-Path -LiteralPath $pendingPath)) {
    throw "Refused: pending queue entry '$targetName' already exists in $queue; cannot resume parked copy without overwriting it. Nothing resumed."
  }
  $logStream = Open-QueueLog $queue $targetName 'None'
  try {
    $state = Get-QueueState $statusPath
    $confirmedTarget = Resolve-ParkedGpuJobTarget $batchName $state
    if ($confirmedTarget -ine $targetName) {
      throw "Queue record for '$batchName' changed before resume. Nothing resumed."
    }
    if ((Test-Path -LiteralPath $runningPath)) {
      throw "Refused: GPU job '$targetName' started before resume. Nothing resumed."
    }
    if ($batchName -ine $targetName -and (Test-Path -LiteralPath (Join-Path $runningDir $batchName))) {
      throw "Refused: GPU job '$batchName' started before resume. Nothing resumed."
    }
    if ($needsMove) {
      if (-not [IO.File]::Exists($batchFile.FullName) -or (Test-Path -LiteralPath $pendingPath)) {
        throw 'Parked queue entry moved before resume. Nothing resumed.'
      }
      # Move while status.json still says 'parked' so gpu_queue.js skips it until status updates below.
      [IO.File]::Move($batchFile.FullName, $pendingPath)
    }
    $resumedAt = [DateTime]::UtcNow.ToString('o')
    $resumeState = [pscustomobject]@{
      status = 'queued'
      attempt = [int]$state.attempt
      failure_kind = ''
      exit = 0
      target = 'moved'
      reason = 'resumed from park'
      resumed_from_park = $true
      resumed_at = $resumedAt
    }
    Save-StopRecord $resumeState $targetStatusPath
    if ($statusPath -ine $targetStatusPath) {
      $archivedParkState = [pscustomobject]@{
        status = 'resumed'
        attempt = [int]$state.attempt
        failure_kind = ''
        exit = 0
        target = 'moved'
        reason = 'resumed from park'
        original_job = $targetName
        resumed_to = $targetName
        resumed_at = $resumedAt
      }
      Save-StopRecord $archivedParkState $statusPath
    }
    Remove-QueueParkIntent $queue $targetName

    $fromLabel = if ($fromParked) { "parked/$batchName" } else { $batchName }
    $jobLine = "[$([DateTime]::Now.ToString('s'))] resumed from park by stop_run (front of queue on current tools); moved $fromLabel to $targetName ($($resumeState.attempt) attempts used)"
    $null = $logStream.Seek(0, [IO.SeekOrigin]::End)
    $bytes = $utf8.GetBytes($jobLine + [Environment]::NewLine)
    $logStream.Write($bytes, 0, $bytes.Length)
    $logStream.Flush()
    $watchFrom = if ($batchName -ine $targetName) { " from $batchName" } else { '' }
    Append-GpuWatcherLog $logsDir "[$resumedAt] ${targetName}: resumed from park${watchFrom} by stop_run (front of queue on current tools; $($resumeState.attempt) attempts used)"
    if ($batchName -ine $targetName) {
      Write-Host "Resumed parked GPU job '$batchName' as '$targetName' ($($resumeState.attempt) attempts used). Queued at $pendingPath at front of queue for current tools."
    } else {
      Write-Host "Resumed parked GPU job '$targetName' ($($resumeState.attempt) attempts used). Queued at $pendingPath at front of queue for current tools."
    }
  } finally {
    if ($logStream) { $logStream.Dispose() }
  }
}

function Get-GpuStopMutexName($PcRoot, [string]$GpuJob) {
  $baseName = ($GpuJob.Trim() -replace '(?i)\.bat$', '') -replace '(?i)\.parked-[a-f0-9]{32}$', ''
  $key = ([IO.Path]::GetFullPath($PcRoot).TrimEnd('\', '/') + '|' + $baseName).ToLowerInvariant()
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($key))).Replace('-', '').ToLowerInvariant()
    return "Local\VoidswornStopGpuJob-$($hash.Substring(0, 32))"
  } finally { $sha.Dispose() }
}

if ($MyInvocation.InvocationName -eq '.') { return } # Load the functions for the fixture, with no side effects.
$usageLine = 'Usage: stop_run.bat <issue> <run> | stop_run.bat -GpuJob <queue-name> | stop_run.bat -ResumeGpuJob <queue-name>'
$gpuModeRequested = $PSBoundParameters.ContainsKey('GpuJob')
$resumeGpuModeRequested = $PSBoundParameters.ContainsKey('ResumeGpuJob')
if ($gpuModeRequested -or $resumeGpuModeRequested) {
  $selectedJob = if ($gpuModeRequested) { $GpuJob } else { $ResumeGpuJob }
  if (($gpuModeRequested -and $resumeGpuModeRequested) -or $Issue -or $Run -or $args.Count -or -not $selectedJob.Trim()) {
    [Console]::Error.WriteLine($usageLine)
    exit 2
  }
  $pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
  . (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
  $gate = [Threading.Mutex]::new($false, (Get-GpuStopMutexName $pcRoot $selectedJob))
  $entered = $false
  try {
    try { $entered = $gate.WaitOne(0) } catch [Threading.AbandonedMutexException] { $entered = $true }
    if (-not $entered) { throw 'A stop or resume for this GPU job is already in progress.' }
    if ($gpuModeRequested) { Stop-GpuJob $pcRoot $GpuJob }
    else { Resume-GpuJob $pcRoot $ResumeGpuJob }
  } catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
  } finally {
    if ($entered) { $gate.ReleaseMutex() }
    $gate.Dispose()
  }
  exit 0
}
if ($Issue -cnotmatch '\A[1-9][0-9]{0,8}\z' -or $Run -cnotmatch '\A[1-9][0-9]{0,8}\z' -or $args.Count) {
  [Console]::Error.WriteLine($usageLine)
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
