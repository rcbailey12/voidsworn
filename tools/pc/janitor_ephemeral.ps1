# Issue 3399 (Storage 5): janitor cleanup pass for voidsworn_test\_ephemeral\<kind>\<run-id>\
# (or facts.json disk.ephemeralRoot for a future second SSD).
# Safe defaults:
#   - Rebuildable defaults to false; only named Test-RebuildableOutputFile kinds may set it true,
#     and every file in a rebuildable folder is still verified with Test-RebuildableOutputFile.
#   - Ownership follows the live queue entry and the job's process tree (not only a short-lived launcher).
#   - Expiry uses the job's own ceiling plus margin (never a flat 4 h).
#   - Failed runs follow the RULEBOOK 3.3 24-hour failed-run hold.
#   - Unique outputs stay until confirmed byte-for-byte on an origin relay branch.
#   - Links, nested .git, the Board keep list and ElevenLabs take folders are never touched.
#   - Dry runs report every ephemeral folder decision without writing locks or deleting anything.
. (Join-Path $PSScriptRoot 'ephemeral.ps1')

function Read-EphemeralManifest($dir, $kindName) {
  $manifestPath = Join-Path $dir.FullName $script:ephemeralManifestFile
  $item = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
  if (-not $item) { throw 'missing .ephemeral.json manifest' }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'ephemeral manifest is not a plain file'
  }
  if ($item.Length -le 0 -or $item.Length -gt 65536) { throw 'ephemeral manifest size is invalid' }
  try {
    $meta = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($item.FullName)) -ErrorAction Stop
  } catch {
    throw "ephemeral manifest is unreadable: $($_.Exception.Message)"
  }
  if ($meta.version -ne 1) { throw 'unsupported ephemeral manifest version' }
  if ($meta.kind -isnot [string] -or $meta.kind -cne $kindName) { throw 'ephemeral manifest kind does not match parent folder' }
  if ($meta.runId -isnot [string] -or $meta.runId -cne $dir.Name) { throw 'ephemeral manifest runId does not match folder name' }
  if ($meta.rebuildable -isnot [bool]) { throw 'ephemeral manifest rebuildable must be a boolean' }
  $kindMap = Get-EphemeralRebuildableKindMap
  if ($meta.rebuildable) {
    if (-not $kindMap.ContainsKey($meta.kind) -or $meta.rebuildableKind -cne $kindMap[$meta.kind]) {
      throw "rebuildable flag is not allowed for kind '$($meta.kind)'"
    }
  }
  if ($null -eq $meta.ceilingSeconds -or [int]$meta.ceilingSeconds -lt 1) {
    throw 'ephemeral manifest lacks a positive job ceilingSeconds'
  }
  if ($null -eq $meta.marginSeconds -or [int]$meta.marginSeconds -lt 60) {
    throw 'ephemeral manifest lacks a valid marginSeconds'
  }
  $created = ConvertTo-EphemeralUtc $meta.createdAtUtc
  if (-not $created -or $created.Year -lt 2000) { throw 'ephemeral manifest createdAtUtc is invalid' }
  $declaredExpiry = ConvertTo-EphemeralUtc $meta.expiresAtUtc
  if (-not $declaredExpiry) { throw 'ephemeral manifest expiresAtUtc is invalid' }
  $computedExpiry = $created.AddSeconds(([int]$meta.ceilingSeconds) + ([int]$meta.marginSeconds))
  $effectiveExpiry = if ($declaredExpiry -gt $computedExpiry) { $declaredExpiry } else { $computedExpiry }
  return [pscustomobject]@{
    Meta = $meta
    CreatedAt = $created
    EffectiveExpiry = $effectiveExpiry
  }
}

function Read-EphemeralInventory($dir) {
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($dir)
  while ($pending.Count) {
    $next = $pending.Pop()
    Assert-PlainDirectory $next
    Assert-NotPaidTakes $next
    foreach ($entry in $next.EnumerateFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked path in ephemeral folder: $($entry.FullName)"
      }
      if ($entry.Name -eq '.git') {
        throw "nested Git metadata in ephemeral folder: $($entry.FullName)"
      }
      if ($entry -is [IO.DirectoryInfo]) {
        $pending.Push($entry)
      } else {
        $rel = $entry.FullName.Substring($dir.FullName.Length + 1).Replace('\', '/')
        if ($rel -notmatch '/' -and $script:ephemeralBookkeepingFiles -contains $entry.Name) {
          continue
        }
        [pscustomobject]@{
          FullName = $entry.FullName
          RelPath = $rel
          Name = $entry.Name
          Length = $entry.Length
          LastWriteTimeUtc = $entry.LastWriteTimeUtc
        }
      }
    }
  }
}

function Test-EphemeralQueueState($pcRoot, $meta) {
  $result = [pscustomobject]@{ Failed = $false; FailedAt = $null }
  if (-not $meta.queueName -or $meta.queueName -isnot [string]) { return $result }
  $qName = $meta.queueName.Trim()
  if (-not $qName) { return $result }
  if ($qName -cnotmatch '\A[A-Za-z0-9._-]+\.bat\z' -or $qName.Contains('..')) {
    throw "invalid queue entry name in manifest: $qName"
  }
  $qDir = if ($meta.queueDir -in @('queue', 'queue_b')) { $meta.queueDir } else { 'queue' }
  $qRoot = Join-Path $pcRoot $qDir
  if (-not (Test-Path -LiteralPath $qRoot)) { return $result }
  Assert-PlainDirectory (Get-Item -LiteralPath $qRoot -Force)
  foreach ($sub in @('running', 'logs', 'done', 'failed')) {
    $subPath = Join-Path $qRoot $sub
    if (Test-Path -LiteralPath $subPath) { Assert-PlainDirectory (Get-Item -LiteralPath $subPath -Force) }
  }
  $pendingPath = Join-Path $qRoot $qName
  if (Test-Path -LiteralPath $pendingPath) {
    throw "queue entry is still pending ($qDir/$qName)"
  }
  $runningPath = Join-Path $qRoot "running/$qName"
  if (Test-Path -LiteralPath $runningPath) {
    throw "queue entry is still running ($qDir/running/$qName)"
  }
  $statusPath = Join-Path $qRoot "logs/$qName.status.json"
  $statusItem = Get-Item -LiteralPath $statusPath -Force -ErrorAction SilentlyContinue
  if ($statusItem) {
    if ($statusItem -isnot [IO.FileInfo] -or ($statusItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "queue status is not a plain file: $statusPath"
    }
    try {
      $qState = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($statusItem.FullName)) -ErrorAction Stop
    } catch {
      throw "queue status is unreadable ($qDir/logs/$qName.status.json)"
    }
    if ($qState.status -in @('running', 'queued')) {
      throw "queue status is still $($qState.status) ($qDir/logs/$qName.status.json)"
    }
    if ($qState.status -eq 'failed') {
      $result.Failed = $true
      $result.FailedAt = $statusItem.LastWriteTimeUtc
    }
  }
  $failedPath = Join-Path $qRoot "failed/$qName"
  $failedItem = Get-Item -LiteralPath $failedPath -Force -ErrorAction SilentlyContinue
  if ($failedItem) {
    $result.Failed = $true
    if (-not $result.FailedAt -or $failedItem.LastWriteTimeUtc -gt $result.FailedAt) {
      $result.FailedAt = $failedItem.LastWriteTimeUtc
    }
  }
  return $result
}

function Test-EphemeralSameProcess($record, $live) {
  if (-not $record -or -not $live) { return $false }
  if ([int]$record.pid -ne [int]$live.Id) { return $false }
  $recFt = [string]$record.startFileTime
  $liveFt = [string]$live.StartFileTime
  if ($recFt -and $liveFt) {
    try { return ([Math]::Abs([long]$recFt - [long]$liveFt) -le 20000000L) } catch { }
  }
  $recUtc = ConvertTo-EphemeralUtc $record.startUtc
  if ($recUtc -and $live.CreatedUtc) {
    return ([Math]::Abs(($live.CreatedUtc - $recUtc).TotalSeconds) -le 2)
  }
  # If a process with the same PID exists and we cannot prove its start time differs, fail closed.
  return $true
}

function Assert-EphemeralProcessTreeInactive($meta, $effectiveExpiry, $procTable) {
  if ($null -eq $procTable) { throw 'running processes could not be checked' }
  $roots = [Collections.Generic.List[object]]::new()
  $seenRoots = @{}
  $candidates = @()
  if ($meta.processTreeRoots) { $candidates += @($meta.processTreeRoots) }
  if ($meta.ownerProcess) { $candidates += @($meta.ownerProcess) }
  foreach ($r in $candidates) {
    if (-not $r -or [int]$r.pid -le 0) { continue }
    $key = "$([int]$r.pid)|$([string]$r.startFileTime)|$([string]$r.startUtc)"
    if (-not $seenRoots.ContainsKey($key)) {
      $seenRoots[$key] = $true
      $roots.Add($r)
    }
  }
  if (-not $roots.Count) { return }

  $byId = @{}
  foreach ($p in $procTable) {
    if ($p -and $p.Id -gt 0) { $byId[[int]$p.Id] = $p }
  }

  foreach ($r in $roots) {
    $rootPid = [int]$r.pid
    if ($byId.ContainsKey($rootPid)) {
      $live = $byId[$rootPid]
      if (Test-EphemeralSameProcess $r $live) {
        throw "owning job process is still running (PID $rootPid $($live.Name))"
      }
    }
  }

  # Also catch any live descendant whose parent is a recorded job root that exited early (e.g. a detached child).
  foreach ($p in $procTable) {
    if (-not $p -or $p.Id -le 0) { continue }
    $cur = $p
    $visited = @{}
    $depth = 0
    while ($cur -and $cur.ParentId -gt 0 -and -not $visited.ContainsKey([int]$cur.Id) -and $depth -lt 32) {
      $visited[[int]$cur.Id] = $true
      $depth++
      $parentId = [int]$cur.ParentId
      foreach ($r in $roots) {
        if ([int]$r.pid -ne $parentId) { continue }
        $rootStart = ConvertTo-EphemeralUtc $r.startUtc
        $curCreated = $cur.CreatedUtc
        if ($rootStart -and $curCreated) {
          if ($curCreated -lt $rootStart -or $curCreated -gt $effectiveExpiry) { continue }
          # If PID was reused by a newer process created before this child, it is not our root's descendant.
          if ($byId.ContainsKey($parentId) -and $byId[$parentId].CreatedUtc -and
              $byId[$parentId].CreatedUtc -gt $rootStart -and $byId[$parentId].CreatedUtc -le $curCreated) {
            continue
          }
          throw "job process tree still has a live descendant (PID $($p.Id) $($p.Name), ancestor PID $parentId)"
        }
      }
      if (-not $byId.ContainsKey($parentId)) { break }
      $parent = $byId[$parentId]
      if ($cur.CreatedUtc -and $parent.CreatedUtc -and $parent.CreatedUtc -gt $cur.CreatedUtc) { break }
      $cur = $parent
    }
  }
}

function Assert-NoExternalEphemeralScriptReference($pcRoot, $dir, $meta, $processes) {
  # Used when facts.json disk.ephemeralRoot lives outside voidsworn_test (e.g. a second SSD).
  $fullNorm = $dir.FullName.TrimEnd('\', '/').Replace('\', '/')
  $kindRel = "$($meta.kind)/$($meta.runId)"
  $pattern = '(?<![a-z0-9_.-])(?:' + [regex]::Escape($fullNorm) + '|' + [regex]::Escape($kindRel) + ')(?=$|[^a-z0-9_.-])'
  $commandText = $processes.Line -join "`n"
  $queues = @('queue', 'queue/running', 'queue_b', 'queue_b/running' | ForEach-Object { Join-Path $pcRoot $_ })
  $waiters = @($pcRoot) + @('board', 'waiters', 'board/waiters' | ForEach-Object { Join-Path $pcRoot $_ })
  foreach ($scriptDir in (($queues + $waiters) | Select-Object -Unique)) {
    if (-not [IO.Directory]::Exists($scriptDir)) { continue }
    Assert-PlainDirectory (Get-Item -LiteralPath $scriptDir -Force)
    foreach ($file in ([IO.DirectoryInfo]::new($scriptDir).EnumerateFiles())) {
      $queueBat = $scriptDir -in $queues -and $file.Extension -in @('.bat', '.cmd', '.ps1')
      $waiter = $file.BaseName -match 'wait' -and $file.Extension -in @('.bat', '.cmd', '.ps1', '.py', '.js')
      if (-not ($queueBat -or $waiter)) { continue }
      $waitProcess = $null
      if (-not $queueBat -and $null -ne $processes) {
        if ($commandText.IndexOf($file.Name, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $waitProcess = Find-CleanupWaiterProcess $pcRoot $file $processes
        if (-not $waitProcess) { continue }
      }
      if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked queue bat or waiter: $($file.FullName)"
      }
      if ($file.Name -match $pattern -or [IO.File]::ReadAllText($file.FullName).Replace('\', '/') -match $pattern) {
        if ($queueBat) { throw "queue bat names this folder ($($file.FullName))" }
        throw "live waiter names this folder ($($file.FullName), PID $($waitProcess.Id))"
      }
    }
  }
}

function Get-EphemeralFailureInfo($dir, $meta, $queueStatus, $stats) {
  $failed = $false
  $failedAt = [DateTime]::MinValue
  if ($meta.status -ceq 'failed') {
    $failed = $true
    $ts = ConvertTo-EphemeralUtc $meta.failedAtUtc
    if (-not $ts) { $ts = ConvertTo-EphemeralUtc $meta.finishedAtUtc }
    if ($ts -and $ts -gt $failedAt) { $failedAt = $ts }
  }
  $marker = Get-Item -LiteralPath (Join-Path $dir.FullName $script:ephemeralFailedFile) -Force -ErrorAction SilentlyContinue
  if ($marker) {
    if ($marker -isnot [IO.FileInfo] -or ($marker.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'failed-run marker is not a plain file'
    }
    $failed = $true
    if ($marker.LastWriteTimeUtc -gt $failedAt) { $failedAt = $marker.LastWriteTimeUtc }
  }
  if ($queueStatus -and $queueStatus.Failed) {
    $failed = $true
    if ($queueStatus.FailedAt -and $queueStatus.FailedAt -gt $failedAt) { $failedAt = $queueStatus.FailedAt }
  }
  foreach ($name in @('done.txt', 'status.txt', 'result.txt')) {
    $f = Get-Item -LiteralPath (Join-Path $dir.FullName $name) -Force -ErrorAction SilentlyContinue
    if (-not $f -or $f -isnot [IO.FileInfo] -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Length -gt 10MB) { continue }
    $lines = ([IO.File]::ReadAllText($f.FullName)) -split '\r?\n' | Where-Object { $_.Trim() -and $_ -notmatch '^all done\s*$' }
    $last = $lines | Select-Object -Last 1
    if ($last -match '^(?:done )?FAILED(?:\s|:|$)') {
      $failed = $true
      if ($f.LastWriteTimeUtc -gt $failedAt) { $failedAt = $f.LastWriteTimeUtc }
    }
  }
  if ($failed -and $stats -and $stats.Latest -gt $failedAt) { $failedAt = $stats.Latest }
  return [pscustomobject]@{ Failed = $failed; FailedAt = $failedAt }
}

function Get-EphemeralRelayPlace($dir, $meta, $codeMirror) {
  $mirrors = @{
    relay2 = (Join-Path $root 'relay2-mirror.git')
    relay  = (Join-Path $root 'relay-mirror.git')
    board  = $codeMirror
  }
  $raw = ''
  foreach ($name in @('relay_receipt.txt', 'relay_found.txt')) {
    $item = Get-Item -LiteralPath (Join-Path $dir.FullName $name) -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 4096) {
      throw "invalid relay receipt file: $name"
    }
    $raw = [IO.File]::ReadAllText($item.FullName).Trim()
    break
  }
  if (-not $raw -and $meta.relayRef -is [string] -and $meta.relayRef.Trim()) {
    $raw = $meta.relayRef.Trim()
  }
  if (-not $raw) { return $null }
  if ($raw -cnotmatch '\A(relay2|relay|board)/pc-out-([A-Za-z0-9._-]+) ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)\z' -or
      $Matches[2].Contains('..') -or -not (Test-RelayRelativePath $Matches[3])) {
    throw 'invalid ephemeral relay receipt format'
  }
  $where = $Matches[1]; $branch = $Matches[2]; $leaf = $Matches[3]
  return [pscustomobject]@{
    Mirror = $mirrors[$where]
    Branch = $branch
    Leaf   = $leaf
    Legacy = ($where -ceq 'board')
    Label  = "$where/pc-out-$branch/$leaf"
  }
}

function Assert-EphemeralUniqueRelayed($dir, $meta, $uniqueFiles, $codeMirror, $dryRun, [ref]$relayLock, [ref]$codeLock) {
  if (@($uniqueFiles | Where-Object { $_.Length -gt 100MB -or $_.FullName -match '[\r\n]' }).Count) {
    throw 'unique output exceeds GitHub 100 MB relay limit or has an invalid path'
  }
  $place = Get-EphemeralRelayPlace $dir $meta $codeMirror
  if (-not $place) {
    throw "$($uniqueFiles.Count) unique output(s) have no confirmed relay receipt (first: $($uniqueFiles[0].RelPath))"
  }
  if ($place.Legacy) {
    if (-not $dryRun) { $codeLock.Value = Open-MirrorWriterLock $place.Mirror }
  } else {
    $relayLock.Value = Open-CleanupLock ($place.Mirror + '.lock') $dryRun
  }
  $tree = Get-DirectRelayTree $place.Branch $place.Leaf $place.Mirror $dryRun -Legacy:$place.Legacy
  $hashes = @(Salvage-Git @('--git-dir', $place.Mirror, 'hash-object', '--no-filters', '--stdin-paths') @($uniqueFiles | ForEach-Object { $_.FullName }))
  if ($hashes.Count -ne $uniqueFiles.Count) { throw 'could not hash all unique outputs' }
  for ($i = 0; $i -lt $uniqueFiles.Count; $i++) {
    $rel = $uniqueFiles[$i].RelPath
    $key = "$($place.Leaf)/$rel"
    if (-not $tree.ContainsKey($key) -or $tree[$key] -cne $hashes[$i]) {
      throw "unique output not proven on confirmed relay: $rel"
    }
  }
  return $place.Label
}

function Remove-EphemeralProvenTree($dir) {
  # Remove verified files and folders bottom-up without ever following a link.
  $dirs = [Collections.Generic.List[string]]::new()
  $files = [Collections.Generic.List[string]]::new()
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $rootInfo = Get-Item -LiteralPath $dir.FullName -Force
  Assert-PlainDirectory $rootInfo
  $pending.Push($rootInfo)
  while ($pending.Count) {
    $next = $pending.Pop()
    Assert-PlainDirectory $next
    $dirs.Add($next.FullName)
    foreach ($entry in $next.EnumerateFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked path appeared before removal: $($entry.FullName)"
      }
      if ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry) }
      else { $files.Add($entry.FullName) }
    }
  }
  foreach ($filePath in $files) {
    if (Cleanup-Paused) { throw 'PC pause is active' }
    Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop
  }
  for ($i = $dirs.Count - 1; $i -ge 0; $i--) {
    [IO.Directory]::Delete($dirs[$i], $false)
  }
}

function Invoke-EphemeralCleanup($dryRun, $mirror, $limit) {
  $script:cleanupKind = 'ephemeral'
  $facts = Get-EphemeralFacts
  $failedHoldHours = Get-EphemeralFailedHoldHours $facts
  $ephemeralRootPath = ''
  try {
    $ephemeralRootPath = Get-EphemeralRoot $root
  } catch {
    Log "ephemeral root skipped: $($_.Exception.Message)"
    return
  }
  if (-not (Test-Path -LiteralPath $ephemeralRootPath)) { return }
  try {
    Assert-EphemeralPlainAncestors $ephemeralRootPath
    $ephemeralRootDir = Get-Item -LiteralPath $ephemeralRootPath -Force
    Assert-PlainDirectory $ephemeralRootDir
  } catch {
    Log "ephemeral root kept: $ephemeralRootPath ($($_.Exception.Message))"
    return
  }

  $rows = [Collections.Generic.List[object]]::new()
  foreach ($kindDir in @($ephemeralRootDir.EnumerateDirectories() | Sort-Object Name)) {
    if ($kindDir.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      Log "ephemeral $(if ($dryRun) { 'would keep' } else { 'kept' }): $($kindDir.FullName) (linked kind folder is never entered)"
      continue
    }
    try {
      Assert-PlainDirectory $kindDir
      Assert-NotPaidTakes $kindDir
      foreach ($runDir in $kindDir.EnumerateDirectories()) {
        $rows.Add([pscustomobject]@{ KindDir = $kindDir; Dir = $runDir })
      }
    } catch {
      if (-not (Skip-VanishedFolder $_ $kindDir)) {
        Log "ephemeral $(if ($dryRun) { 'would keep' } else { 'kept' }): $($kindDir.FullName) ($($_.Exception.Message))"
      }
    }
  }

  $ordered = @($rows | Sort-Object @{ Expression = { $_.Dir.LastWriteTimeUtc } }, @{ Expression = { $_.Dir.FullName } })
  if (-not $ordered.Count) { return }
  $rootPrefix = $root.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
  # Reuse one process snapshot across the scan pass (avoiding repeated full Win32_Process queries per folder).
  $scanProcTable = if ($env:PC_RUNNER_TEST -ceq '1' -and ($env:PC_TEST_PROCESS_LIST_UNREADABLE -eq '1' -or $env:PC_TEST_PROCESS_TREE)) {
    Get-EphemeralProcessTable
  } elseif ($null -ne $script:commandLines) {
    ConvertFrom-EphemeralCommandLines $script:commandLines
  } else {
    Get-EphemeralProcessTable
  }
  foreach ($row in $ordered) {
    if (Test-DeepTarget) { break }
    if ($script:clock.Elapsed.TotalSeconds -ge $limit) { Log 'time cap: ephemeral folders remain to be checked'; break }
    Step-JanitorGpu
    $script:cleanupKind = 'ephemeral'
    $dir = $row.Dir
    $kindDir = $row.KindDir
    $size = 'size unavailable'
    $issueLock = $null; $ephemLock = $null; $activeLease = $null; $relayLock = $null; $codeLock = $null
    try {
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
      Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
      $listed = Get-BoardKeepReason $dir.FullName
      if ($listed) { throw $listed }
      Assert-NotPaidTakes $dir

      $parsed = Read-EphemeralManifest $dir $kindDir.Name
      $meta = $parsed.Meta
      $effectiveExpiry = $parsed.EffectiveExpiry

      $payloadFiles = @(Read-EphemeralInventory $dir)
      $stats = Measure-CleanupDirectory (Get-Item -LiteralPath $dir.FullName -Force) -Snapshot:(-not $dryRun)
      $size = Format-CleanupSize $stats

      $procTable = $scanProcTable
      if ($null -eq $procTable) { throw 'running processes could not be checked' }

      $queueStatus = Test-EphemeralQueueState $root $meta
      Assert-EphemeralProcessTreeInactive $meta $effectiveExpiry $procTable
      Assert-NoProcessUses $dir $procTable

      if ($dir.FullName.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        Assert-NoCleanupScriptReference $root @($dir) @($kindDir.FullName, $dir.FullName) $procTable
      } else {
        Assert-NoExternalEphemeralScriptReference $root $dir $meta $procTable
      }

      if ($meta.issue -and "$($meta.issue)" -cmatch '\A[1-9][0-9]*\z') {
        if ($activeLegacy -contains "$($meta.issue)") { throw "an older runner holds issue #$($meta.issue)" }
        $issueLock = Open-CleanupLock (Issue-LockPath "$($meta.issue)" $temp) $dryRun
      }
      try {
        $probeLock = Open-CleanupLock (Join-Path $dir.FullName $script:ephemeralLockFile) $true
        if ($probeLock) { $probeLock.Dispose() }
      } catch { throw 'ephemeral folder lock is held' }
      try { $activeLease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $true }
      catch { throw 'ephemeral folder lease is held' }

      $failure = Get-EphemeralFailureInfo $dir $meta $queueStatus $stats
      if ($failure.Failed) {
        if ($now -lt $failure.FailedAt.AddHours($failedHoldHours)) {
          throw "failed run held for $failedHoldHours hours per RULEBOOK 3.3 (failed $($failure.FailedAt.ToString('o')))"
        }
      }

      if ($now -lt $effectiveExpiry) {
        throw "before job expiry (ceiling $($meta.ceilingSeconds) s + margin $($meta.marginSeconds) s, expires $($effectiveExpiry.ToString('o')))"
      }
      $payloadLatest = [DateTime]::MinValue
      foreach ($f in $payloadFiles) {
        if ($f.LastWriteTimeUtc -gt $payloadLatest) { $payloadLatest = $f.LastWriteTimeUtc }
      }
      if ($payloadLatest -gt $now.AddSeconds(-[int]$meta.marginSeconds)) {
        throw "written within the margin ($($meta.marginSeconds) s)"
      }

      $uniqueFiles = [Collections.Generic.List[object]]::new()
      foreach ($f in $payloadFiles) {
        $relPath = [string]$f.RelPath
        if ($meta.rebuildable -and (Test-RebuildableOutputFile ([string]$meta.rebuildableKind) $relPath)) { continue }
        $uniqueFiles.Add($f)
      }
      $proofNote = ''
      if ($uniqueFiles.Count -gt 0) {
        $relayLabel = Assert-EphemeralUniqueRelayed $dir $meta $uniqueFiles.ToArray() $mirror $dryRun ([ref]$relayLock) ([ref]$codeLock)
        $proofNote = "$($uniqueFiles.Count) unique output(s) confirmed on $relayLabel"
      } elseif ($meta.rebuildable) {
        $proofNote = "rebuildable ($($meta.rebuildableKind)), $($payloadFiles.Count) file(s) verified"
      } else {
        $proofNote = 'empty ephemeral folder'
      }

      if (Cleanup-Paused) { throw 'PC pause is active' }
      if (-not $dryRun) {
        $script:boardKeep = Read-JanitorKeepList
        $recheckKeep = Get-BoardKeepReason $dir.FullName
        if ($recheckKeep) { throw $recheckKeep }
        $freshProcTable = Get-EphemeralProcessTable
        if ($null -eq $freshProcTable) { throw 'running processes could not be checked' }
        $null = Test-EphemeralQueueState $root $meta
        Assert-EphemeralProcessTreeInactive $meta $effectiveExpiry $freshProcTable
        Assert-NoProcessUses $dir $freshProcTable
        if ($dir.FullName.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
          Assert-NoCleanupScriptReference $root @($dir) @($kindDir.FullName, $dir.FullName) $freshProcTable
        } else {
          Assert-NoExternalEphemeralScriptReference $root $dir $meta $freshProcTable
        }
        try {
          $probeLock2 = Open-CleanupLock (Join-Path $dir.FullName $script:ephemeralLockFile) $true
          if ($probeLock2) { $probeLock2.Dispose() }
        } catch { throw 'ephemeral folder lock is held' }
        if (Cleanup-Paused) { throw 'PC pause is active' }
        Assert-CleanupSnapshot $dir $stats
        if ($activeLease) { $activeLease.Dispose(); $activeLease = $null }
        Remove-EphemeralProvenTree $dir
        $size = $size.Replace('would be freed', 'freed')
      }
      Add-WouldFree $stats
      $verb = if ($dryRun) { 'would remove' } else { 'removed' }
      Log "ephemeral ${verb}: $($dir.FullName) ($size; kind=$($meta.kind), $proofNote, expired $($effectiveExpiry.ToString('o')))"
    } catch {
      if (Skip-VanishedFolder $_ $dir) { continue }
      $verb = if ($dryRun) { 'would keep' } else { 'kept' }
      Log "ephemeral ${verb}: $($dir.FullName) ($size; $($_.Exception.Message))"
    } finally {
      if ($relayLock) { $relayLock.Dispose() }
      if ($codeLock) { $codeLock.Dispose() }
      if ($activeLease) { $activeLease.Dispose() }
      if ($ephemLock) { $ephemLock.Dispose() }
      if ($issueLock) { $issueLock.Dispose() }
    }
  }
}
