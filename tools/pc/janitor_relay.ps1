# R455 current-result proof. A skipped media entry is an inventory item, never a copy.
. (Join-Path $PSScriptRoot 'relay_cleanup_manifest.ps1')
function Assert-NotPaidTakes($dir) {
  # elevenlabs_gen.js writes both files beside the raw paid takes, even if a later relay carries the whole wave.
  if ((Test-Path -LiteralPath (Join-Path $dir.FullName 'receipts.jsonl') -PathType Leaf) -and
      (Test-Path -LiteralPath (Join-Path $dir.FullName 'manifest.jsonl') -PathType Leaf)) {
    throw "ElevenLabs take folder is kept: $($dir.FullName)"
  }
}
function Read-OriginRelayRefs($pattern, [switch]$Legacy, [switch]$Second) {
  # -Second: rcbailey12/voidsworn-relay-2, where every relay goes since Dec 7 2026 (the first relay repo is full).
  $url = if ($Legacy) { 'https://github.com/rcbailey12/voidsworn' } elseif ($Second) { 'https://github.com/rcbailey12/voidsworn-relay-2' } else { 'https://github.com/rcbailey12/voidsworn-relay' }
  $namespace = if ($Legacy) { 'refs/heads/board/pc-out-' } else { 'refs/heads/pc-out-' }
  if ($test) {
    $url = if ($Legacy) { $env:PC_TEST_SOURCE } elseif ($Second) { $env:PC_TEST_RELAY2_SOURCE } else { $env:PC_TEST_RELAY_SOURCE }
    if (-not $url) { throw 'fixture origin is not set; no live network' }
  }
  $refs = Invoke-BoundedMirrorGit @('ls-remote','--heads',$url,$pattern) 60 'current relay branches' -NativeGit
  if ($refs.Code -ne 0) { throw 'relay branches could not be checked on origin' }
  $tips = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($line in (($refs.Lines -join "`n") -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(\S+)\z' -and
        $Matches[2].StartsWith($namespace, [StringComparison]::Ordinal)) { $tips[$Matches[2]] = $Matches[1] }
  }
  return ,$tips
}
function Select-ConfirmedRelayRefs($refs, $live) {
  foreach ($entry in $refs) {
    $sha, $ref = $entry -split ' ', 2
    if ($live[$ref] -ceq $sha) { $entry }
  }
}
function Add-RelayReceiptObjects($set, $mirror, $refs) {
  if (-not $refs.Count) { return }
  $tips = [string[]]@($refs | ForEach-Object { ($_ -split ' ', 2)[0] } | Select-Object -Unique)
  foreach ($line in @(Salvage-Git @('--git-dir',$mirror,'rev-list','--objects','--stdin') $tips)) {
    $null = $set.Add(($line -split ' ', 2)[0])
  }
}
function Test-SecondRelayMirror($relayMirror) { (Split-Path -Leaf $relayMirror) -ceq 'relay2-mirror.git' }
function Select-DirectRelayMirror($root, $branch, $leaf) {
  # Dec 7 2026: new relays go to voidsworn-relay-2 (relay2-mirror.git); older ones stay on voidsworn-relay
  # (relay-mirror.git). A direct proof uses relay-2 when its local pc-out-<branch> holds this folder, else the old one.
  # With only one of the two mirrors on the PC, that one (its proof then says what is missing).
  $second = Join-Path $root 'relay2-mirror.git'
  $first = Join-Path $root 'relay-mirror.git'
  if (-not (Test-Path -LiteralPath (Join-Path $second 'HEAD') -PathType Leaf)) { return $first }
  $hit = @(Read-CleanupGit @('--git-dir',$second,'ls-tree','--name-only',"refs/heads/pc-out-$branch",'--',$leaf))
  if ($gitExit -eq 0 -and $hit.Count) { return $second }
  if (Test-Path -LiteralPath (Join-Path $first 'HEAD') -PathType Leaf) { return $first }
  return $second
}
function Get-DirectRelayTree($branch, $leaf, $relayMirror, $dryRun, [switch]$Legacy) {
  if (-not (Test-Path -LiteralPath (Join-Path $relayMirror 'HEAD') -PathType Leaf)) { throw 'relay mirror is not present' }
  Assert-PlainDirectory (Get-Item -LiteralPath $relayMirror -Force)
  $ref = if ($Legacy) { "refs/heads/board/pc-out-$branch" } else { "refs/heads/pc-out-$branch" }
  $local = @(Read-CleanupGit @('--git-dir',$relayMirror,'rev-parse','--verify',$ref))
  if ($gitExit -ne 0 -or $local.Count -ne 1 -or $local[0] -notmatch '\A[0-9a-f]{40}\z') { throw 'no matching relay branch in the mirror' }
  # Live callers hold the relay writers' lock through proof and removal. Never reuse a remote answer for a live delete.
  $second = Test-SecondRelayMirror $relayMirror
  $tips = if ($dryRun) {
    if ($null -eq $script:directRelayRefs) { $script:directRelayRefs = @{} }
    $cacheKey = "$Legacy/$second"
    $pattern = if ($Legacy) { 'refs/heads/board/pc-out-*' } else { 'refs/heads/pc-out-*' }
    if (-not $script:directRelayRefs.ContainsKey($cacheKey)) { $script:directRelayRefs[$cacheKey] = Read-OriginRelayRefs $pattern -Legacy:$Legacy -Second:$second }
    $script:directRelayRefs[$cacheKey]
  } else { Read-OriginRelayRefs $ref -Legacy:$Legacy -Second:$second }
  if ($tips[$ref] -cne $local[0]) { throw 'origin does not confirm this relay tip' }
  $tree = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $lines = @(Read-CleanupGit @('--git-dir',$relayMirror,'-c','core.quotepath=false','ls-tree','-r','-t',$local[0],'--',"$leaf/"))
  if ($gitExit -ne 0 -or -not $lines.Count) { throw 'no result tree in the confirmed relay' }
  foreach ($line in $lines) {
    if ($line -notmatch '\A(100644|100755|040000|120000|160000) (blob|tree|commit) ([0-9a-f]{40})\t(.+)\z') { throw 'unrecognized relay tree entry' }
    $tree[$Matches[4]] = if ($Matches[1] -in @('100644','100755')) { $Matches[3] } else { '' }
  }
  return ,$tree
}
function Read-AttemptRelayBlob($relayMirror, $blob) {
  $lines = @(Read-CleanupGit @('--git-dir',$relayMirror,'cat-file','blob',$blob))
  if ($gitExit -ne 0) { throw 'relay manifest could not be read' }
  return ($lines -join "`n")
}
function Get-AttemptRelayPlaces($dir, $branch, $codeMirror) {
  $mirrors = @{ relay2 = (Join-Path $root 'relay2-mirror.git'); relay = (Join-Path $root 'relay-mirror.git'); board = $codeMirror }
  foreach ($name in 'relay_receipt.txt','relay_found.txt') {
    $item = Get-Item -LiteralPath (Join-Path $dir.FullName $name) -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 4096 -or
        [IO.File]::ReadAllText($item.FullName) -cnotmatch '\A(relay2|relay|board)/pc-out-([A-Za-z0-9._-]+) ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)[ \t]*(?:\r?\n)?\z' -or
        $Matches[2].Contains('..') -or -not (Test-RelayRelativePath $Matches[3])) { throw 'invalid relay receipt' }
    return @{ Mirror = $mirrors[$Matches[1]]; Branch = $Matches[2]; Leaf = $Matches[3]; Legacy = $Matches[1] -ceq 'board'; Locator = $name }
  }
  foreach ($repo in 'relay2','relay','board') {
    if (-not (Test-Path -LiteralPath (Join-Path $mirrors[$repo] 'HEAD') -PathType Leaf)) { continue }
    @{ Mirror = $mirrors[$repo]; Branch = $branch; Leaf = $dir.Name; Legacy = $repo -ceq 'board' }
  }
}
function Find-RenamedAttemptRelay($dir, $issue, $codeMirror) {
  # Discovery is local and read-only. Only the subsequent origin-confirmed, exact-byte proof authorizes removal.
  $source = "$($dir.Parent.Name)/$($dir.Name)"
  foreach ($repo in @(@{ Mirror = (Join-Path $root 'relay2-mirror.git') }, @{ Mirror = (Join-Path $root 'relay-mirror.git') }, @{ Mirror = $codeMirror; Legacy = $true })) {
    if (-not (Test-Path -LiteralPath (Join-Path $repo.Mirror 'HEAD') -PathType Leaf)) { continue }
    Assert-PlainDirectory (Get-Item -LiteralPath $repo.Mirror -Force)
    $prefix = if ($repo.Legacy) { 'refs/heads/board/pc-out-' } else { 'refs/heads/pc-out-' }
    $refs = @(Read-CleanupGit @('--git-dir',$repo.Mirror,'for-each-ref','--format=%(refname)',"$prefix$issue*","${prefix}opus$issue*"))
    foreach ($ref in $refs) {
      $branch = $ref.Substring($prefix.Length)
      if ($branch -cnotmatch "\A(?:opus)?$issue(?![0-9])[A-Za-z0-9._-]*\z") { continue }
      $entries = @(Read-CleanupGit @('--git-dir',$repo.Mirror,'-c','core.quotepath=false','ls-tree','-r',$ref))
      foreach ($line in $entries) {
        if ($line -cnotmatch '\A100(?:644|755) blob ([0-9a-f]{40})\t([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)/(README_pc\.md|relay_manifest/cleanup-v1\.json)\z') { continue }
        $blob, $leaf, $kind = $Matches[1], $Matches[2], $Matches[3]
        if (-not (Test-RelayRelativePath $leaf)) { continue }
        $body = Read-AttemptRelayBlob $repo.Mirror $blob
        if ($kind -ceq 'README_pc.md') {
          $where = [regex]::Escape($dir.FullName)
          $sourceLine = '(?im)^Job output folder: ' + $where + '(?: \([^\r\n]*\))?\.?[ \t]*\r?$'
          if ($body -notmatch $sourceLine -or $body -match '(?im)^queue failed: True\b') { continue }
        } else {
          try { $doc = $body | ConvertFrom-Json } catch { continue }
          if ($doc.source -cne $source) { continue }
        }
        if ($branch -ceq $dir.Parent.Name -and $leaf -ceq $dir.Name) { continue }
        @{ Mirror = $repo.Mirror; Branch = $branch; Leaf = $leaf; Legacy = [bool]$repo.Legacy; DiscoveryBlob = $blob; DiscoveryFile = $kind }
      }
    }
  }
}
function Assert-DirectRelayProof($dir, $branch, $relayMirror, $dryRun, [switch]$RequireAllFiles, $place = $null, $codeMirror = '') {
  $leaf = if ($place) { $place.Leaf } else { $dir.Name }
  $tree = Get-DirectRelayTree $branch $leaf $relayMirror $dryRun -Legacy:([bool]($place -and $place.Legacy))
  if ($place -and $place.DiscoveryBlob -and $tree["$leaf/$($place.DiscoveryFile)"] -cne $place.DiscoveryBlob) { throw 'relay source receipt changed during proof' }
  $excluded = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  if ($place -and $tree["$leaf/relay_manifest/cleanup-v1.json"]) {
    $doc = (Read-AttemptRelayBlob $relayMirror $tree["$leaf/relay_manifest/cleanup-v1.json"]) | ConvertFrom-Json
    if ($doc.version -ne 1 -or $doc.source -cne "$($dir.Parent.Name)/$($dir.Name)") { throw 'relay manifest does not name this source attempt' }
    if ($doc.complete -isnot [bool] -or -not $doc.complete -or -not $doc.included.Count) { throw 'relay manifest is incomplete' }
    foreach ($rel in $doc.included) {
      if ($rel -isnot [string] -or -not (Test-RelayRelativePath $rel) -or -not $tree["$leaf/$rel"]) { throw "relay manifest includes a missing or invalid result: $rel" }
    }
    foreach ($entry in $doc.excluded) {
      if ($entry.path -isnot [string] -or -not (Test-RelayRebuildableKind $entry.path $entry.kind) -or $entry.sha256 -cnotmatch '\A[0-9a-f]{64}\z' -or
          $entry.bytes -isnot [ValueType] -or $entry.bytes -lt 0 -or $tree.ContainsKey("$leaf/$($entry.path)")) { throw 'invalid or conflicting rebuildable exclusion in relay manifest' }
      $excluded.Add($entry.path, $entry)
    }
  }
  $listed = @()
  $key = "$leaf/relay_manifest/skipped_cache_folders.txt"
  if (-not $RequireAllFiles -and $tree.ContainsKey($key) -and $tree[$key]) {
    $listed = @(Read-CleanupGit @('--git-dir',$relayMirror,'cat-file','blob',$tree[$key]))
    if ($gitExit -ne 0) { throw 'cache manifest could not be read' }
  }
  $need = New-Object 'Collections.Generic.List[IO.FileInfo]'
  $todo = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $todo.Push($dir)
  while ($todo.Count) {
    $parent = $todo.Pop()
    Assert-NotPaidTakes $parent
    foreach ($item in $parent.EnumerateFileSystemInfos()) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'result contains a link' }
      if ($item.Name -eq '.git') { throw 'result still contains a Git checkout' }
      $rel = $item.FullName.Substring($dir.FullName.Length + 1).Replace('\','/')
      $saved = $rel -match '(?:^|/)(?:slot_leftovers[^/]*|checkout_leftovers[^/]*)(?:/|$)'
      if ($item -is [IO.DirectoryInfo]) {
        if ($place -and -not $saved -and -not $tree.ContainsKey("$leaf/$rel") -and
            (Test-Path -LiteralPath (Join-Path $item.FullName '.git') -PathType Container)) {
          # A checkout omission is never enough. Use the same history, worktree and ignored-file proof as helper cleanup.
          Assert-HelperCheckout $dir.Parent $item $codeMirror
        } else { $todo.Push($item) }
        continue
      }
      $path = "$leaf/$rel"
      if (-not $tree.ContainsKey($path)) {
        if ($place -and $rel -ceq $place.Locator) { continue } # Local locator only, not a result.
        if ($excluded.ContainsKey($rel) -and $item.Length -eq $excluded[$rel].bytes -and
            (Get-FileHash -LiteralPath $item.FullName).Hash -ieq $excluded[$rel].sha256) { continue }
        # Known generated caches can be absent only under the exact manifest path. Do not waive pictures, movies,
        # profile data, or even a differing relay entry. The over-10-MB list explicitly says the bytes stayed local.
        $cache = @($listed | Where-Object { $_ -cmatch '(?:^|/)(?:\.godot|shader_cache)\z' -and
          -not $tree.ContainsKey("$leaf/$_") -and $rel.StartsWith("$_/", [StringComparison]::Ordinal) })
        if (-not $saved -and $cache.Count -and $item.Extension -notmatch '(?i)^\.(png|jpe?g|gif|webp|bmp|tiff?|exr|avif|heic|svg|mp4|m4v|webm|mov|avi|mkv)$') { continue }
        throw "unproven result stays local: $rel"
      }
      if ($item.Length -gt 100MB) { throw "result is larger than any relay blob: $rel" }
      $need.Add($item)
    }
  }
  if (-not $need.Count) { throw 'no result files to prove on the relay' }
  $hashes = @(Salvage-Git @('--git-dir',$relayMirror,'hash-object','--no-filters','--stdin-paths') @($need | ForEach-Object { $_.FullName }))
  if ($hashes.Count -ne $need.Count) { throw 'result hashes could not be read' }
  for ($i = 0; $i -lt $need.Count; $i++) {
    $key = "$leaf/" + $need[$i].FullName.Substring($dir.FullName.Length + 1).Replace('\','/')
    if ($tree[$key] -eq $hashes[$i]) { continue }
    if ($place -and $key -ceq "$leaf/status.txt" -and $tree[$key]) {
      $size = @(Read-CleanupGit @('--git-dir',$relayMirror,'cat-file','-s',$tree[$key]))
      if ($gitExit -eq 0 -and $size.Count -eq 1 -and $size[0] -match '\A[0-9]+\z' -and
          (Test-RelayStatusPrefix $need[$i] ([long]$size[0]) $tree[$key])) { continue }
    }
    throw "result differs on the relay: $key"
  }
}
function Assert-CleanupSnapshot($dir, $stats) {
  $current = Measure-CleanupDirectory (Get-Item -LiteralPath $dir.FullName -Force) -Snapshot
  if ($null -eq $stats.EntriesByPath -or $null -eq $current.EntriesByPath) { throw 'relay cleanup snapshot unavailable' }
  if ($current.EntriesByPath.Count -ne $stats.EntriesByPath.Count) { throw 'results changed during relay proof' }
  foreach ($rel in $stats.EntriesByPath.Keys) {
    if ($current.EntriesByPath[$rel] -cne $stats.EntriesByPath[$rel]) { throw 'results changed during relay proof' }
  }
}
function Clear-DirectRelayResult($dir, $guard, $branch, $donePattern, $issue, $dryRun, $activeLegacy, $temp, [switch]$recordedRunner, $doneName = 'done.txt', $codeMirror = '') {
  $lease = $null; $issueLock = $null; $relayLock = $null; $codeLock = $null
  try {
    Assert-PlainDirectory $dir
    Assert-PlainDirectory $guard
    if ((Get-BoardKeepReason $dir.FullName)) { throw 'on the Board keep list' }
    # Match the helper/job-head lock order for a GPU attempt: job lease, issue, code mirror, relay mirror.
    if ($codeMirror) {
      try { $lease = Open-CleanupLock (Join-Path $guard.FullName '.voidsworn-run-active') $dryRun }
      catch { throw 'a helper run holds this folder''s lease' }
    }
    if ($issue) {
      if ($activeLegacy -contains $issue) { throw 'an older runner holds this issue' }
      $issueLock = Open-CleanupLock (Issue-LockPath $issue $temp) $dryRun
    }
    # Hold the shared guard through removal, including when no earlier helper had made a lease file.
    if (-not $codeMirror) { $lease = Open-CleanupLock (Join-Path $guard.FullName '.voidsworn-run-active') $dryRun }
    if ($recordedRunner) {
      $status = Get-Item -LiteralPath (Join-Path $guard.FullName 'status.json') -Force
      if ($status -isnot [IO.FileInfo] -or ($status.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'runner status is not a plain file' }
      $state = [IO.File]::ReadAllText($status.FullName) | ConvertFrom-Json
      if (-not $state.finished -or $state.status -notin @('checked_push','unverified','no_changes')) { return }
    } else {
      $done = Get-Item -LiteralPath (Join-Path $dir.FullName $doneName) -Force -ErrorAction SilentlyContinue
      if ($done -isnot [IO.FileInfo] -or ($done.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
          [IO.File]::ReadAllText($done.FullName).Trim() -notmatch $donePattern) { return }
    }
    Assert-NoProcessUses $guard
    Assert-NoProcessUses $dir
    if ($codeMirror) {
      Assert-NotPaidTakes $guard
      if (-not $dryRun) { $codeLock = Open-MirrorWriterLock $codeMirror }
      # Take the byte snapshot before proof. Keep the winning mirror locked through recheck and removal.
      $stats = Measure-CleanupDirectory $dir -Snapshot:(-not $dryRun)
      $proved = $false; $reason = 'no relay location for this attempt'; $located = $false
      foreach ($place in @((Get-AttemptRelayPlaces $dir $branch $codeMirror)) + @($null)) {
        $candidates = if ($place) { @($place) } elseif (-not $located) { @(Find-RenamedAttemptRelay $dir $issue $codeMirror) }
        foreach ($candidate in $candidates) {
          if ($candidate.Locator) { $located = $true }
          try {
            if (-not $dryRun -and -not $candidate.Legacy) { $relayLock = Open-CleanupLock ($candidate.Mirror + '.lock') }
            Assert-DirectRelayProof $dir $candidate.Branch $candidate.Mirror $dryRun -Place $candidate -CodeMirror $codeMirror
            $proved = $true; break
          } catch {
            $msg = $_.Exception.Message
            if ($msg -notmatch '^no matching relay branch|^no result tree' -or $reason -eq 'no relay location for this attempt') { $reason = $msg }
          } finally {
            if (-not $proved -and $relayLock) { $relayLock.Dispose(); $relayLock = $null }
          }
        }
        if ($proved) { break }
      }
      if (-not $proved) { throw $reason }
    } else {
      $relayMirror = Select-DirectRelayMirror $root $branch $dir.Name
      if (-not (Test-Path -LiteralPath (Join-Path $relayMirror 'HEAD') -PathType Leaf)) { return }
      if (-not $dryRun) { $relayLock = Open-CleanupLock ($relayMirror + '.lock') }
      $stats = Measure-CleanupDirectory $dir -Snapshot:(-not $dryRun)
      Assert-DirectRelayProof $dir $branch $relayMirror $dryRun
    }
    Step-JanitorGpu
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if (-not $dryRun) {
      Assert-CleanupSnapshot $dir $stats
      Step-JanitorGpu
      $processes = Get-CommandLines
      Assert-NoProcessUses $guard $processes
      Assert-NoProcessUses $dir $processes
      if (Cleanup-Paused) { throw 'PC pause is active' }
      Remove-CleanupDirectory $dir
    }
    Add-WouldFree $stats
    Log "relayed results $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($(Format-CleanupSize $stats))"
  } catch { Log "relayed results kept: $($dir.FullName) ($($_.Exception.Message))" }
  finally {
    if ($relayLock) { $relayLock.Dispose() }
    if ($codeLock) { $codeLock.Dispose() }
    if ($lease) { $lease.Dispose() }
    if ($issueLock) { $issueLock.Dispose() }
  }
}
