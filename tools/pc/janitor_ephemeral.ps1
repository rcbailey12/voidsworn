# Issue 3399 (Storage 5): janitor cleanup pass for voidsworn_test\_ephemeral\<kind>\<run-id>\
# (or facts.json disk.ephemeralRoot for a future second SSD).
# Safe defaults:
#   - Rebuildable defaults to false; only named Test-RebuildableOutputFile kinds may set it true,
#     and every file in a rebuildable folder is still verified with Test-RebuildableOutputFile.
#   - Ownership follows the live queue entry and the job's process tree (not only a short-lived launcher).
#   - Expiry uses the job's own ceiling plus margin (never a flat 4 h).
#   - Failed runs follow the RULEBOOK 3.3 24-hour failed-run hold.
#   - Unique outputs stay until confirmed byte-for-byte on an origin relay branch.
#   - One single inventory is used for proof, final validation, and removal (never re-enumerated to sweep).
#     Any unlisted or changed file keeps the whole folder and reports "unlisted file" / changed.
#   - Live cleanup holds the writer-shared claim (<run-id>.ephemeral-lock) through final validation,
#     detaching to a sibling quarantine name, re-verification, and inventory-only removal (zero gap).
#   - Links, nested .git, the Board keep list and ElevenLabs take folders are never touched.
#   - Live runs stay report-only until the Board creates voidsworn_test\ephemeral_cleanup_on.txt.
. (Join-Path $PSScriptRoot 'ephemeral.ps1')

$script:ephemeralCleanSwitch = 'ephemeral_cleanup_on.txt'

function Test-EphemeralLiveSwitch($pcRoot) {
  $switchPath = Join-Path $pcRoot $script:ephemeralCleanSwitch
  $item = Get-Item -LiteralPath $switchPath -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $false }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "ephemeral cleanup switch is not a plain file: $switchPath"
  }
  return $true
}

function Read-EphemeralFileDigest([string]$FullPath, [bool]$NeedGitBlob) {
  $stream = $null
  $sha256 = $null
  $sha1 = $null
  try {
    # FileShare.Read fails closed if any writer currently holds the file open for writing.
    $stream = [IO.File]::Open($FullPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $len = [long]$stream.Length
    $sha256 = [Security.Cryptography.SHA256]::Create()
    if ($NeedGitBlob) {
      $sha1 = [Security.Cryptography.SHA1]::Create()
      $header = [Text.Encoding]::ASCII.GetBytes("blob $len`0")
      $null = $sha1.TransformBlock($header, 0, $header.Length, $null, 0)
    }
    $buf = New-Object byte[] 65536
    $total = 0L
    while (($read = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
      $null = $sha256.TransformBlock($buf, 0, $read, $null, 0)
      if ($sha1) { $null = $sha1.TransformBlock($buf, 0, $read, $null, 0) }
      $total += $read
    }
    if ($total -ne $len) { throw "ephemeral file size changed while reading: $FullPath" }
    $empty = New-Object byte[] 0
    $null = $sha256.TransformFinalBlock($empty, 0, 0)
    $sha256Hex = ([BitConverter]::ToString($sha256.Hash)).Replace('-', '').ToLowerInvariant()
    $gitBlobHex = ''
    if ($sha1) {
      $null = $sha1.TransformFinalBlock($empty, 0, 0)
      $gitBlobHex = ([BitConverter]::ToString($sha1.Hash)).Replace('-', '').ToLowerInvariant()
    }
    return [pscustomobject]@{
      Length = $len
      Sha256 = $sha256Hex
      GitBlobSha1 = $gitBlobHex
    }
  } finally {
    if ($sha1) { $sha1.Dispose() }
    if ($sha256) { $sha256.Dispose() }
    if ($stream) { $stream.Dispose() }
  }
}

function Read-EphemeralBytesAndSha256([string]$FullPath) {
  $stream = $null
  $sha256 = $null
  try {
    $stream = [IO.File]::Open($FullPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $len = [int]$stream.Length
    $bytes = New-Object byte[] $len
    $offset = 0
    while ($offset -lt $len) {
      $n = $stream.Read($bytes, $offset, $len - $offset)
      if ($n -le 0) { throw "unexpected EOF reading $FullPath" }
      $offset += $n
    }
    if ($stream.Read((New-Object byte[] 1), 0, 1) -ne 0) {
      throw "ephemeral file grew while reading: $FullPath"
    }
    $sha256 = [Security.Cryptography.SHA256]::Create()
    $hashHex = ([BitConverter]::ToString($sha256.ComputeHash($bytes))).Replace('-', '').ToLowerInvariant()
    $ms = [IO.MemoryStream]::new($bytes, $false)
    try {
      $sr = [IO.StreamReader]::new($ms, [Text.Encoding]::UTF8, $true)
      try { $text = $sr.ReadToEnd() }
      finally { $sr.Dispose() }
    } finally { $ms.Dispose() }
    return [pscustomobject]@{
      Text = $text
      Sha256 = $hashHex
      Length = [long]$len
    }
  } finally {
    if ($sha256) { $sha256.Dispose() }
    if ($stream) { $stream.Dispose() }
  }
}

function Read-EphemeralManifest($dir, $kindName) {
  $manifestPath = Join-Path $dir.FullName $script:ephemeralManifestFile
  $item = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
  if (-not $item) { throw 'missing .ephemeral.json manifest' }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'ephemeral manifest is not a plain file'
  }
  if ($item.Length -le 0 -or $item.Length -gt 65536) { throw 'ephemeral manifest size is invalid' }
  try {
    $raw = Read-EphemeralBytesAndSha256 $item.FullName
    $meta = ConvertFrom-Json -InputObject $raw.Text -ErrorAction Stop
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
    Sha256 = $raw.Sha256
  }
}

function Read-EphemeralInventory($dir, [bool]$IncludeHashes) {
  # ONE walk produces sizing, timestamps, payload/bookkeeping lists, SHA-256 snapshot,
  # Git blob SHA-1 for unique files, and the exact path list used for removal.
  $rootInfo = Get-Item -LiteralPath $dir.FullName -Force -ErrorAction Stop
  Assert-PlainDirectory $rootInfo
  $tally = $null
  if (Get-Command New-FreeTally -ErrorAction SilentlyContinue) {
    $tally = New-FreeTally
    if (Test-OtherAccountFolder $rootInfo) { throw "owned by another account: $($rootInfo.FullName)" }
  }
  $payloadFiles = [Collections.Generic.List[object]]::new()
  $bookkeepingFiles = [Collections.Generic.List[object]]::new()
  $allFiles = [Collections.Generic.List[object]]::new()
  $allDirs = [Collections.Generic.List[object]]::new()
  $allFilesByRel = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $allDirsByRel = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $bytes = 0L
  $latest = $rootInfo.LastWriteTimeUtc
  $fileLatest = [DateTime]::MinValue

  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($rootInfo)
  while ($pending.Count) {
    $next = $pending.Pop()
    Assert-PlainDirectory $next
    Assert-NotPaidTakes $next
    $entries = @($next.GetFileSystemInfos())
    $batch = [Collections.Generic.List[object]]::new()
    $folders = [Collections.Generic.List[object]]::new()
    foreach ($entry in $entries) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked path in ephemeral folder: $($entry.FullName)"
      }
      if ($entry.Name -eq '.git') {
        throw "nested Git metadata in ephemeral folder: $($entry.FullName)"
      }
      if ($entry.LastWriteTimeUtc -gt $latest) { $latest = $entry.LastWriteTimeUtc }
      $rel = $entry.FullName.Substring($rootInfo.FullName.Length + 1).Replace('\', '/')
      if ($entry -is [IO.DirectoryInfo]) {
        $dirRec = [pscustomobject]@{
          FullName = $entry.FullName
          RelPath = $rel
          Depth = $rel.Split('/').Count
          LastWriteTimeTicks = $entry.LastWriteTimeUtc.Ticks
        }
        $allDirs.Add($dirRec)
        $allDirsByRel.Add($rel, $dirRec)
        if ($tally) { $folders.Add($entry) } else { $pending.Push($entry) }
      } else {
        $isBookkeeping = ($rel -notmatch '/' -and $script:ephemeralBookkeepingFiles -contains $entry.Name)
        $sha256 = ''
        $gitBlob = ''
        $readLen = [long]$entry.Length
        if ($IncludeHashes) {
          $needGitBlob = (-not $isBookkeeping) -and ($readLen -le 100MB)
          $digest = Read-EphemeralFileDigest $entry.FullName $needGitBlob
          $sha256 = $digest.Sha256
          $gitBlob = $digest.GitBlobSha1
          $readLen = $digest.Length
        }
        $fileRec = [pscustomobject]@{
          FullName = $entry.FullName
          RelPath = $rel
          Name = $entry.Name
          Length = $readLen
          LastWriteTimeUtc = $entry.LastWriteTimeUtc
          LastWriteTimeTicks = $entry.LastWriteTimeUtc.Ticks
          Sha256 = $sha256
          GitBlobSha1 = $gitBlob
          IsBookkeeping = $isBookkeeping
        }
        $allFiles.Add($fileRec)
        $allFilesByRel.Add($rel, $fileRec)
        if ($isBookkeeping) { $bookkeepingFiles.Add($fileRec) } else { $payloadFiles.Add($fileRec) }
        $bytes += $readLen
        if ($entry.LastWriteTimeUtc -gt $fileLatest) { $fileLatest = $entry.LastWriteTimeUtc }
        if ($tally) { $batch.Add($entry) }
      }
    }
    if ($tally -and $batch.Count) { Add-FreeTallyBatch $tally $batch.ToArray() }
    if ($folders.Count) {
      $foreign = @(Select-OtherAccountFolders $folders.ToArray())
      foreach ($folder in $folders) {
        if ($foreign -contains $folder) {
          throw "folder another account owns: $($folder.FullName)"
        }
        $pending.Push($folder)
      }
    }
  }

  $free = $bytes; $shared = 0L; $unchecked = 0L
  if ($tally) {
    $sum = Complete-FreeTally $tally
    $free = $sum.Free
    $shared = $sum.SharedOutside
    $unchecked = $sum.Unchecked
  }
  $stats = [pscustomobject]@{
    Bytes = $bytes
    Latest = $latest
    FileLatest = $fileLatest
    Links = @()
    Unreadable = @()
    FreeBytes = $free
    SharedBytes = $shared
    UncheckedBytes = $unchecked
    FreeTally = $tally
  }
  return [pscustomobject]@{
    RootFullName = $rootInfo.FullName
    PayloadFiles = @($payloadFiles.ToArray())
    BookkeepingFiles = @($bookkeepingFiles.ToArray())
    AllFiles = @($allFiles.ToArray())
    AllDirs = @($allDirs.ToArray())
    AllFilesByRel = $allFilesByRel
    AllDirsByRel = $allDirsByRel
    Stats = $stats
  }
}

function Assert-EphemeralInsideLocksFree([string]$DirPath) {
  try {
    $probe = Open-CleanupLock (Join-Path $DirPath $script:ephemeralLockFile) $true
    if ($probe) { $probe.Dispose() }
  } catch { throw 'ephemeral folder lock is held' }
  try {
    $lease = Open-CleanupLock (Join-Path $DirPath '.voidsworn-run-active') $true
    if ($lease) { $lease.Dispose() }
  } catch { throw 'ephemeral folder lease is held' }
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
    if ((Test-Path -LiteralPath $subPath)) { Assert-PlainDirectory (Get-Item -LiteralPath $subPath -Force) }
  }
  $pendingPath = Join-Path $qRoot $qName
  if ((Test-Path -LiteralPath $pendingPath)) {
    throw "queue entry is still pending ($qDir/$qName)"
  }
  $runningPath = Join-Path $qRoot "running/$qName"
  if ((Test-Path -LiteralPath $runningPath)) {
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

function Get-EphemeralFailureInfo($meta, $queueStatus, $inventory) {
  $failed = $false
  $failedAt = [DateTime]::MinValue
  if ($meta.status -ceq 'failed') {
    $failed = $true
    $ts = ConvertTo-EphemeralUtc $meta.failedAtUtc
    if (-not $ts) { $ts = ConvertTo-EphemeralUtc $meta.finishedAtUtc }
    if ($ts -and $ts -gt $failedAt) { $failedAt = $ts }
  }
  if ($inventory.AllFilesByRel.ContainsKey($script:ephemeralFailedFile)) {
    $markerRec = $inventory.AllFilesByRel[$script:ephemeralFailedFile]
    $failed = $true
    if ($markerRec.LastWriteTimeUtc -gt $failedAt) { $failedAt = $markerRec.LastWriteTimeUtc }
  }
  if ($queueStatus -and $queueStatus.Failed) {
    $failed = $true
    if ($queueStatus.FailedAt -and $queueStatus.FailedAt -gt $failedAt) { $failedAt = $queueStatus.FailedAt }
  }
  foreach ($name in @('done.txt', 'status.txt', 'result.txt')) {
    if (-not $inventory.AllFilesByRel.ContainsKey($name)) { continue }
    $rec = $inventory.AllFilesByRel[$name]
    if ($rec.Length -gt 10MB) { continue }
    $lines = ([IO.File]::ReadAllText($rec.FullName)) -split '\r?\n' | Where-Object { $_.Trim() -and $_ -notmatch '^all done\s*$' }
    $last = $lines | Select-Object -Last 1
    if ($last -match '^(?:done )?FAILED(?:\s|:|$)') {
      $failed = $true
      if ($rec.LastWriteTimeUtc -gt $failedAt) { $failedAt = $rec.LastWriteTimeUtc }
    }
  }
  if ($failed -and $inventory.Stats -and $inventory.Stats.Latest -gt $failedAt) { $failedAt = $inventory.Stats.Latest }
  return [pscustomobject]@{ Failed = $failed; FailedAt = $failedAt }
}

function Get-EphemeralRelayPlace($meta, $inventory, $codeMirror) {
  $mirrors = @{
    relay2 = (Join-Path $root 'relay2-mirror.git')
    relay  = (Join-Path $root 'relay-mirror.git')
    board  = $codeMirror
  }
  $raw = ''
  foreach ($name in @('relay_receipt.txt', 'relay_found.txt')) {
    if (-not $inventory.AllFilesByRel.ContainsKey($name)) { continue }
    $rec = $inventory.AllFilesByRel[$name]
    if ($rec.Length -gt 4096) {
      throw "invalid relay receipt file: $name"
    }
    $read = Read-EphemeralBytesAndSha256 $rec.FullName
    if ($rec.Sha256 -and $read.Sha256 -cne $rec.Sha256) {
      throw "relay receipt changed after inventory: $name"
    }
    $raw = $read.Text.Trim()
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

function Assert-EphemeralUniqueRelayed($meta, $uniqueFiles, $inventory, $codeMirror, $reportOnly, [ref]$relayLock, [ref]$codeLock) {
  if (@($uniqueFiles | Where-Object { $_.Length -gt 100MB -or $_.FullName -match '[\r\n]' }).Count) {
    throw 'unique output exceeds GitHub 100 MB relay limit or has an invalid path'
  }
  $place = Get-EphemeralRelayPlace $meta $inventory $codeMirror
  if (-not $place) {
    throw "$($uniqueFiles.Count) unique output(s) have no confirmed relay receipt (first: $($uniqueFiles[0].RelPath))"
  }
  if ($place.Legacy) {
    if (-not $reportOnly) { $codeLock.Value = Open-MirrorWriterLock $place.Mirror }
  } else {
    $relayLock.Value = Open-CleanupLock ($place.Mirror + '.lock') $reportOnly
  }
  $tree = Get-DirectRelayTree $place.Branch $place.Leaf $place.Mirror $reportOnly -Legacy:$place.Legacy
  foreach ($f in $uniqueFiles) {
    $blobSha = if ($f.GitBlobSha1) {
      $f.GitBlobSha1
    } else {
      (Read-EphemeralFileDigest $f.FullName $true).GitBlobSha1
    }
    $rel = $f.RelPath
    $key = "$($place.Leaf)/$rel"
    if (-not $tree.ContainsKey($key) -or $tree[$key] -cne $blobSha) {
      throw "unique output not proven on confirmed relay: $rel"
    }
  }
  return $place.Label
}

function Assert-EphemeralInventoryUnchanged($currentDir, $inventory) {
  $rootInfo = Get-Item -LiteralPath $currentDir.FullName -Force -ErrorAction Stop
  Assert-PlainDirectory $rootInfo
  $seenFiles = 0
  $seenDirs = 0
  $unlistedDirs = [Collections.Generic.List[string]]::new()
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($rootInfo)
  while ($pending.Count) {
    $next = $pending.Pop()
    Assert-PlainDirectory $next
    Assert-NotPaidTakes $next
    # Materialize with GetFileSystemInfos() so the Win32 directory search handle closes before any throw
    # (otherwise PS 5.1 keeps the handle open into catch and blocks restoring a quarantined directory).
    $entries = @($next.GetFileSystemInfos())
    foreach ($entry in $entries) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked path appeared in ephemeral folder: $($entry.FullName)"
      }
      if ($entry.Name -eq '.git') {
        throw "nested Git metadata appeared in ephemeral folder: $($entry.FullName)"
      }
      $rel = $entry.FullName.Substring($rootInfo.FullName.Length + 1).Replace('\', '/')
      if ($entry -is [IO.DirectoryInfo]) {
        if ($inventory.AllDirsByRel.ContainsKey($rel)) {
          $seenDirs++
        } else {
          $unlistedDirs.Add($rel)
        }
        $pending.Push($entry)
        continue
      }
      if (-not $inventory.AllFilesByRel.ContainsKey($rel)) {
        throw "unlisted file in ephemeral folder: $rel"
      }
      $expected = $inventory.AllFilesByRel[$rel]
      if ($entry.Length -ne $expected.Length -or $entry.LastWriteTimeUtc.Ticks -ne $expected.LastWriteTimeTicks) {
        throw "ephemeral file changed after inventory: $rel"
      }
      $digest = Read-EphemeralFileDigest $entry.FullName $false
      if ($digest.Length -ne $expected.Length -or $digest.Sha256 -cne $expected.Sha256) {
        throw "ephemeral file changed after inventory: $rel"
      }
      $seenFiles++
    }
  }
  if ($unlistedDirs.Count -gt 0) {
    throw "unlisted file or directory in ephemeral folder: $($unlistedDirs[0])"
  }
  if ($seenFiles -ne $inventory.AllFilesByRel.Count -or $seenDirs -ne $inventory.AllDirsByRel.Count) {
    throw 'ephemeral folder changed after inventory (inventoried entry missing)'
  }
}

function Remove-EphemeralProvenInventory($quarantineDir, $inventory) {
  # Remove ONLY the exact paths proven in the single inventory, never re-enumerating to sweep.
  $rootInfo = Get-Item -LiteralPath $quarantineDir.FullName -Force -ErrorAction Stop
  Assert-PlainDirectory $rootInfo
  foreach ($fileRec in $inventory.AllFiles) {
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $targetPath = Join-Path $rootInfo.FullName ($fileRec.RelPath.Replace('/', [IO.Path]::DirectorySeparatorChar))
    $item = Get-Item -LiteralPath $targetPath -Force -ErrorAction Stop
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "inventoried file is no longer a plain file: $($fileRec.RelPath)"
    }
    Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
  }
  $dirsDeepFirst = @($inventory.AllDirs | Sort-Object @{ Expression = { $_.Depth }; Descending = $true }, @{ Expression = { $_.RelPath }; Descending = $true })
  foreach ($dirRec in $dirsDeepFirst) {
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $subPath = Join-Path $rootInfo.FullName ($dirRec.RelPath.Replace('/', [IO.Path]::DirectorySeparatorChar))
    $subItem = Get-Item -LiteralPath $subPath -Force -ErrorAction Stop
    Assert-PlainDirectory $subItem
    [IO.Directory]::Delete($subItem.FullName, $false)
  }
  if (Cleanup-Paused) { throw 'PC pause is active' }
  Assert-PlainDirectory (Get-Item -LiteralPath $rootInfo.FullName -Force -ErrorAction Stop)
  [IO.Directory]::Delete($rootInfo.FullName, $false)
}

function Invoke-EphemeralCleanup($dryRun, $mirror, $limit) {
  $script:cleanupKind = 'ephemeral'
  $facts = Get-EphemeralFacts
  $failedHoldHours = Get-EphemeralFailedHoldHours $facts
  $liveEnabled = $false
  if (-not $dryRun) {
    try { $liveEnabled = Test-EphemeralLiveSwitch $root }
    catch {
      Log "ephemeral cleanup staying report-only: $($_.Exception.Message)"
      $liveEnabled = $false
    }
  }
  $reportOnly = $dryRun -or -not $liveEnabled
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
      $verb = if ($dryRun) { 'would keep' } elseif (-not $liveEnabled) { 'report only (would keep)' } else { 'kept' }
      Log "ephemeral ${verb}: $($kindDir.FullName) (linked kind folder is never entered)"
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
        $verb = if ($dryRun) { 'would keep' } elseif (-not $liveEnabled) { 'report only (would keep)' } else { 'kept' }
        Log "ephemeral ${verb}: $($kindDir.FullName) ($($_.Exception.Message))"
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
    $issueLock = $null; $claimLock = $null; $claimLockPath = ''; $relayLock = $null; $codeLock = $null
    $quarantinePath = ''; $deletionStarted = $false; $removed = $false
    try {
      if ($dir.Name.StartsWith('.removing-', [StringComparison]::Ordinal)) {
        throw 'interrupted removal quarantine left for inspection; never auto-swept'
      }
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
      Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
      $listed = Get-BoardKeepReason $dir.FullName
      if ($listed) { throw $listed }
      Assert-NotPaidTakes $dir

      $parsed = Read-EphemeralManifest $dir $kindDir.Name
      $meta = $parsed.Meta
      $effectiveExpiry = $parsed.EffectiveExpiry

      # ONE inventory for sizing, failure check, relay proof, final validation, and removal.
      $inventory = Read-EphemeralInventory $dir (-not $reportOnly)
      if (-not $reportOnly) {
        if (-not $inventory.AllFilesByRel.ContainsKey($script:ephemeralManifestFile) -or
            $inventory.AllFilesByRel[$script:ephemeralManifestFile].Sha256 -cne $parsed.Sha256) {
          throw 'ephemeral manifest changed during inventory'
        }
      }
      $payloadFiles = $inventory.PayloadFiles
      $stats = $inventory.Stats
      $size = Format-CleanupSize $stats

      if ($test -and $env:PC_RUNNER_TEST -ceq '1' -and $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_TARGET -and
          $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_FILE -and
          ($dir.FullName -ieq $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_TARGET)) {
        $injectPath = Join-Path $dir.FullName $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_FILE
        $injectParent = Split-Path -Parent $injectPath
        if ($injectParent -and -not (Test-Path -LiteralPath $injectParent)) {
          $null = [IO.Directory]::CreateDirectory($injectParent)
        }
        $prevMtime = $null
        if ($env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_PRESERVE_MTIME -eq '1' -and (Test-Path -LiteralPath $injectPath -PathType Leaf)) {
          $prevMtime = (Get-Item -LiteralPath $injectPath -Force).LastWriteTimeUtc
        }
        $injectContent = if ($null -ne $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_CONTENT) { $env:PC_TEST_EPHEMERAL_AFTER_INVENTORY_CONTENT } else { 'late unique file' }
        [IO.File]::WriteAllText($injectPath, $injectContent, [Text.UTF8Encoding]::new($false))
        if ($prevMtime) { [IO.File]::SetLastWriteTimeUtc($injectPath, $prevMtime) }
      }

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
        $issueLock = Open-CleanupLock (Issue-LockPath "$($meta.issue)" $temp) $reportOnly
      }
      $claimLockPath = Get-EphemeralLockPath $dir.FullName
      try {
        $probeClaim = Open-CleanupLock $claimLockPath $true
        if ($probeClaim) { $probeClaim.Dispose() }
      } catch { throw 'ephemeral folder lock is held' }
      Assert-EphemeralInsideLocksFree $dir.FullName

      $failure = Get-EphemeralFailureInfo $meta $queueStatus $inventory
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
        $relayLabel = Assert-EphemeralUniqueRelayed $meta $uniqueFiles.ToArray() $inventory $mirror $reportOnly ([ref]$relayLock) ([ref]$codeLock)
        $proofNote = "$($uniqueFiles.Count) unique output(s) confirmed on $relayLabel"
      } elseif ($meta.rebuildable) {
        $proofNote = "rebuildable ($($meta.rebuildableKind)), $($payloadFiles.Count) file(s) verified"
      } else {
        $proofNote = 'empty ephemeral folder'
      }

      if (Cleanup-Paused) { throw 'PC pause is active' }
      if (-not $reportOnly) {
        # Hold the writer-shared claim through final validation, detach-to-quarantine,
        # re-verification against the single inventory, and inventory-only removal.
        try { $claimLock = Open-CleanupLock $claimLockPath $false }
        catch { throw 'ephemeral folder lock is held' }

        $script:boardKeep = Read-JanitorKeepList
        $recheckKeep = Get-BoardKeepReason $dir.FullName
        if ($recheckKeep) { throw $recheckKeep }
        $freshProcTable = Get-EphemeralProcessTable
        if ($null -eq $freshProcTable) { throw 'running processes could not be checked' }
        $freshQueueStatus = Test-EphemeralQueueState $root $meta
        if ($freshQueueStatus.Failed -and $freshQueueStatus.FailedAt -and $now -lt $freshQueueStatus.FailedAt.AddHours($failedHoldHours)) {
          throw "failed run held for $failedHoldHours hours per RULEBOOK 3.3 (failed $($freshQueueStatus.FailedAt.ToString('o')))"
        }
        Assert-EphemeralProcessTreeInactive $meta $effectiveExpiry $freshProcTable
        Assert-NoProcessUses $dir $freshProcTable
        if ($dir.FullName.StartsWith($rootPrefix, [StringComparison]::OrdinalIgnoreCase)) {
          Assert-NoCleanupScriptReference $root @($dir) @($kindDir.FullName, $dir.FullName) $freshProcTable
        } else {
          Assert-NoExternalEphemeralScriptReference $root $dir $meta $freshProcTable
        }
        Assert-EphemeralInsideLocksFree $dir.FullName
        Assert-EphemeralInventoryUnchanged $dir $inventory
        if ($test -and $env:PC_RUNNER_TEST -ceq '1' -and $env:PC_TEST_EPHEMERAL_BEFORE_DETACH_TARGET -and
            $env:PC_TEST_EPHEMERAL_BEFORE_DETACH_FILE -and
            ($dir.FullName -ieq $env:PC_TEST_EPHEMERAL_BEFORE_DETACH_TARGET)) {
          $latePath = Join-Path $dir.FullName $env:PC_TEST_EPHEMERAL_BEFORE_DETACH_FILE
          $lateParent = Split-Path -Parent $latePath
          if ($lateParent -and -not (Test-Path -LiteralPath $lateParent)) {
            $null = [IO.Directory]::CreateDirectory($lateParent)
          }
          [IO.File]::WriteAllText($latePath, 'late pre-detach unique file', [Text.UTF8Encoding]::new($false))
        }
        if (Cleanup-Paused) { throw 'PC pause is active' }
        Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)

        $quarantinePath = Join-Path $kindDir.FullName (".removing-$($dir.Name)-$([guid]::NewGuid().ToString('N'))")
        try {
          [IO.Directory]::Move($dir.FullName, $quarantinePath)
        } catch {
          $quarantinePath = ''
          throw "ephemeral folder could not be detached under claim: $($_.Exception.Message)"
        }
        $quarantineDir = Get-Item -LiteralPath $quarantinePath -Force
        Assert-EphemeralInsideLocksFree $quarantineDir.FullName
        Assert-EphemeralInventoryUnchanged $quarantineDir $inventory
        if (Cleanup-Paused) { throw 'PC pause is active' }
        $deletionStarted = $true
        Remove-EphemeralProvenInventory $quarantineDir $inventory
        $quarantinePath = ''
        $removed = $true
        $size = $size.Replace('would be freed', 'freed')
      }
      if ($dryRun -or $removed) { Add-WouldFree $stats }
      $verb = if ($dryRun) { 'would remove' } elseif (-not $liveEnabled) { "report only (would remove; switched off until $script:ephemeralCleanSwitch exists)" } else { 'removed' }
      Log "ephemeral ${verb}: $($dir.FullName) ($size; kind=$($meta.kind), $proofNote, expired $($effectiveExpiry.ToString('o')))"
    } catch {
      $wasDetached = [bool]$quarantinePath
      if ($quarantinePath -and -not $deletionStarted -and (Test-Path -LiteralPath $quarantinePath)) {
        try {
          [IO.Directory]::Move($quarantinePath, $dir.FullName)
          $quarantinePath = ''
        } catch {
          Log "ephemeral restore warning: could not move $quarantinePath back to $($dir.FullName) ($($_.Exception.Message))"
        }
      }
      if (-not $wasDetached -and (Skip-VanishedFolder $_ $dir)) { continue }
      $verb = if ($dryRun) { 'would keep' } elseif (-not $liveEnabled) { 'report only (would keep)' } else { 'kept' }
      Log "ephemeral ${verb}: $($dir.FullName) ($size; $($_.Exception.Message))"
    } finally {
      if ($relayLock) { $relayLock.Dispose() }
      if ($codeLock) { $codeLock.Dispose() }
      if ($claimLock) { $claimLock.Dispose() }
      if ($removed -and $claimLockPath -and ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) -and (Test-Path -LiteralPath $claimLockPath -PathType Leaf)) {
        try { [IO.File]::Delete($claimLockPath) } catch { }
      }
      if ($issueLock) { $issueLock.Dispose() }
    }
  }
}
