# R455 current-result proof. A skipped media entry is an inventory item, never a copy.
. (Join-Path $PSScriptRoot 'relay_cleanup_manifest.ps1')
function Assert-NotPaidTakes($dir) {
  # elevenlabs_gen.js writes both files beside the raw paid takes, even if a later relay carries the whole wave.
  if ((Test-Path -LiteralPath (Join-Path $dir.FullName 'receipts.jsonl') -PathType Leaf) -and
      (Test-Path -LiteralPath (Join-Path $dir.FullName 'manifest.jsonl') -PathType Leaf)) {
    throw "ElevenLabs take folder is kept: $($dir.FullName)"
  }
}
function Get-OriginRelayUrl([switch]$Legacy, [switch]$Second) {
  $url = if ($Legacy) { 'https://github.com/rcbailey12/voidsworn' } elseif ($Second) { 'https://github.com/rcbailey12/voidsworn-relay-2' } else { 'https://github.com/rcbailey12/voidsworn-relay' }
  if ($test) {
    $url = if ($Legacy) { $env:PC_TEST_SOURCE } elseif ($Second) { $env:PC_TEST_RELAY2_SOURCE } else { $env:PC_TEST_RELAY_SOURCE }
    if (-not $url) { throw 'fixture origin is not set; no live network' }
  }
  return $url
}
function Read-OriginRelayRefs($pattern, [switch]$Legacy, [switch]$Second) {
  # -Second: rcbailey12/voidsworn-relay-2, where every relay goes since Dec 7 2026 (the first relay repo is full).
  $url = Get-OriginRelayUrl -Legacy:$Legacy -Second:$Second
  $namespace = if ($Legacy) { 'refs/heads/board/pc-out-' } else { 'refs/heads/pc-out-' }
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
function Read-Relay1GitHubBlobs($relayMirror, $dryRun) {
  if ($script:relay1GitHubError) { throw $script:relay1GitHubError }
  if ($null -ne $script:relay1GitHubBlobs) { return ,$script:relay1GitHubBlobs }
  $scratch = $null
  try {
    # Relay 1 is frozen. Confirm which tips still exist, but never fetch a tip already in the proof cache.
    $refs = Read-OriginRelayRefs 'refs/heads/pc-out-*'
    $tips = @($refs.Values | Sort-Object -Unique)
    $set = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($tips.Count) {
      $cache = Join-Path (Split-Path -Parent $relayMirror) 'relay1-proof.git'
      if (Test-Path -LiteralPath $cache) {
        Assert-PlainDirectory (Get-Item -LiteralPath $cache -Force)
        Assert-NoLinkedChildren $cache
        if (-not (Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf)) { throw 'tip cache is not a Git store' }
      }
      $present = @()
      if (Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf) {
        $present = @(Read-CleanupGit @('--git-dir',$cache,'for-each-ref','--format=%(objectname) %(refname)','refs/relay-tips/'))
        if ($gitExit -ne 0) { throw 'could not read cached tips' }
      }
      $cached = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      foreach ($line in $present) {
        if ($line -cmatch '\A([0-9a-f]{40}) refs/relay-tips/\1\z') { $null = $cached.Add($Matches[1]) }
      }
      $missing = @($tips | Where-Object { -not $cached.Contains($_) })
      if ($missing.Count) {
        if ($dryRun) {
          # A preview can use a complete live cache, but never writes to it.
          $temp = Get-JanitorTemp
          Assert-PlainDirectory (Get-Item -LiteralPath $temp -Force)
          $scratch = [IO.Directory]::CreateDirectory((Join-Path $temp "relay1-proof-$([guid]::NewGuid().ToString('N'))"))
          $cache = $scratch.FullName
          $missing = $tips
        }
        if (-not (Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf)) {
          $null = Read-CleanupGit @('init','--bare','--template=','--object-format=sha1',$cache)
          if ($gitExit -ne 0) { throw 'could not initialize the tip cache' }
        }
        $url = Get-OriginRelayUrl
        # A local fixture or mirror path must go as a file:// URL: Git 2.43+ refuses a partial fetch whose promisor remote
        # name is a bare path ("promisor remote name cannot begin with '/'"), and the fetch then fails closed.
        if ($url -notmatch '://' -and (Test-Path -LiteralPath $url)) { $url = [Uri]::new((Resolve-Path -LiteralPath $url).ProviderPath).AbsoluteUri }
        for ($i = 0; $i -lt $missing.Count; $i += 64) {
          $specs = @($missing[$i..([Math]::Min($i + 63, $missing.Count - 1))] | ForEach-Object { "${_}:refs/relay-tips/$_" })
          $fetch = Invoke-BoundedMirrorGit (@('--git-dir',$cache,'-c','protocol.version=2','fetch','--atomic','--no-tags',
            '--no-auto-gc','--no-recurse-submodules','--no-write-fetch-head','--depth=1','--filter=blob:none',$url) + $specs) 60 'relay 1 blobless tips' -NativeGit
          if ($fetch.Code -ne 0 -or ($fetch.Lines -match 'filtering not recognized')) { throw ('could not fetch blobless tips: ' + (($fetch.Lines -join ' ') -replace '\s+',' ').Trim()) }
        }
      }
      foreach ($tip in $tips) {
        $entries = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$cache,'ls-tree','--full-tree','-r',$tip))
        if ($gitExit -ne 0) { throw "could not read the tree for $tip" }
        foreach ($entry in $entries) {
          if ($entry -cmatch '\A100(?:644|755) blob ([0-9a-f]{40})\t') { $null = $set.Add($Matches[1]) }
        }
      }
    }
    $script:relay1GitHubBlobs = $set
    return ,$set
  } catch {
    $script:relay1GitHubError = "relay 1 GitHub proof unavailable: $($_.Exception.Message)"
    throw $script:relay1GitHubError
  } finally {
    if ($scratch) {
      try {
        Assert-NoLinkedChildren $scratch.FullName
        Remove-CleanupDirectory $scratch
      }
      catch { Log "relay 1 preview scratch kept: $($scratch.FullName) ($($_.Exception.Message))" }
    }
  }
}
function Read-Relay2GitHubCommitTimes($relay2Mirror, [string[]]$tips, $dryRun) {
  # Issue 3397: plan relay-2 GitHub retention from origin even after relay2-mirror.git trims local branches.
  # Cache only shallow blobless commit metadata in relay2-proof.git beside relay2-mirror.git; dry runs never write there.
  $times = @{}
  $unique = @($tips | Where-Object { $_ -cmatch '\A[0-9a-f]{40}\z' } | Sort-Object -Unique)
  if (-not $unique.Count) { return $times }
  $cache = Join-Path (Split-Path -Parent $relay2Mirror) 'relay2-proof.git'
  $scratch = $null
  $cacheLock = $null
  try {
    if ((Test-Path -LiteralPath $cache)) {
      Assert-PlainDirectory (Get-Item -LiteralPath $cache -Force)
      Assert-NoLinkedChildren $cache
      if (-not (Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf)) { throw 'relay 2 tip cache is not a Git store' }
    }
    if ((Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf)) {
      $present = @(Read-CleanupGit @('--git-dir',$cache,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/relay-tips/'))
      if ($gitExit -ne 0) { throw 'could not read cached relay 2 tips' }
      foreach ($line in $present) {
        if ($line -cmatch '\A([0-9a-f]{40}) ([0-9]+) refs/relay-tips/\1\z') { $times[$Matches[1]] = [long]$Matches[2] }
      }
    }
    $missing = @($unique | Where-Object { -not $times.ContainsKey($_) })
    if ($missing.Count) {
      $target = $cache
      if ($dryRun) {
        # A preview can read the live cache, but never writes to it.
        $temp = Get-JanitorTemp
        Assert-PlainDirectory (Get-Item -LiteralPath $temp -Force)
        $scratch = [IO.Directory]::CreateDirectory((Join-Path $temp "relay2-proof-$([guid]::NewGuid().ToString('N'))"))
        $target = $scratch.FullName
      } else {
        $cacheLock = Open-MirrorWriterLock $cache 'janitor' 'relay 2 tip cache' 0
        if ((Test-Path -LiteralPath (Join-Path $cache 'HEAD') -PathType Leaf)) {
          $present = @(Read-CleanupGit @('--git-dir',$cache,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/relay-tips/'))
          if ($gitExit -ne 0) { throw 'could not read cached relay 2 tips' }
          foreach ($line in $present) {
            if ($line -cmatch '\A([0-9a-f]{40}) ([0-9]+) refs/relay-tips/\1\z') { $times[$Matches[1]] = [long]$Matches[2] }
          }
          $missing = @($unique | Where-Object { -not $times.ContainsKey($_) })
        }
      }
      if ($missing.Count) {
        if (-not (Test-Path -LiteralPath (Join-Path $target 'HEAD') -PathType Leaf)) {
          $null = Read-CleanupGit @('init','--bare','--template=','--object-format=sha1',$target)
          if ($gitExit -ne 0) { throw 'could not initialize the relay 2 tip cache' }
        }
        $url = Get-OriginRelayUrl -Second
        # A local fixture or mirror path must go as a file:// URL: Git 2.43+ refuses a partial fetch whose promisor remote
        # name is a bare path ("promisor remote name cannot begin with '/'"), and the fetch then fails closed.
        if ($url -notmatch '://' -and (Test-Path -LiteralPath $url)) { $url = [Uri]::new((Resolve-Path -LiteralPath $url).ProviderPath).AbsoluteUri }
        for ($i = 0; $i -lt $missing.Count; $i += 64) {
          $specs = @($missing[$i..([Math]::Min($i + 63, $missing.Count - 1))] | ForEach-Object { "${_}:refs/relay-tips/$_" })
          $fetch = Invoke-BoundedMirrorGit (@('--git-dir',$target,'-c','protocol.version=2','fetch','--atomic','--no-tags',
            '--no-auto-gc','--no-recurse-submodules','--no-write-fetch-head','--depth=1','--filter=blob:none',$url) + $specs) 60 'relay 2 blobless tips' -NativeGit
          if ($fetch.Code -ne 0 -or ($fetch.Lines -match 'filtering not recognized')) { throw ('could not fetch relay 2 blobless tips: ' + (($fetch.Lines -join ' ') -replace '\s+',' ').Trim()) }
        }
        $fetched = @(Read-CleanupGit @('--git-dir',$target,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/relay-tips/'))
        if ($gitExit -ne 0) { throw 'could not read fetched relay 2 tip times' }
        foreach ($line in $fetched) {
          if ($line -cmatch '\A([0-9a-f]{40}) ([0-9]+) refs/relay-tips/\1\z') { $times[$Matches[1]] = [long]$Matches[2] }
        }
      }
    }
    foreach ($tip in $unique) {
      if (-not $times.ContainsKey($tip)) { throw "relay 2 commit time missing for $tip" }
    }
    return $times
  } finally {
    if ($cacheLock) { $cacheLock.Dispose() }
    if ($scratch) {
      try {
        Assert-NoLinkedChildren $scratch.FullName
        Remove-CleanupDirectory $scratch
      }
      catch { Log "relay 2 preview scratch kept: $($scratch.FullName) ($($_.Exception.Message))" }
    }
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
      if ($entry.path -isnot [string] -or -not (Test-RelayRelativePath $entry.path) -or $entry.kind -isnot [string] -or $entry.sha256 -cnotmatch '\A[0-9a-f]{64}\z' -or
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
        if ($rel -ceq '.voidsworn-attempt-active' -or $rel -ceq '.voidsworn-run-active') { continue }
        if ($excluded.ContainsKey($rel)) {
          if (-not (Test-RelayRebuildableKind $rel $excluded[$rel].kind)) {
            throw "unproven result stays local: $rel (manifest exclusion is not a rebuildable cache)"
          }
          if ($item.Length -eq $excluded[$rel].bytes -and
              (Get-FileHash -LiteralPath $item.FullName).Hash -ieq $excluded[$rel].sha256) { continue }
          throw "unproven result stays local: $rel (rebuildable exclusion does not match the file)"
        }
        # Known generated caches can be absent only under the exact manifest path. Do not waive pictures, movies,
        # profile data, or even a differing relay entry. The over-10-MB list explicitly says the bytes stayed local.
        $cache = @($listed | Where-Object { (Test-RelayRelativePath $_) -and $_ -cmatch '(?:^|/)(?:\.godot|shader_cache)\z' -and
          -not $tree.ContainsKey("$leaf/$_") -and $rel.StartsWith("$_/", [StringComparison]::Ordinal) -and
          (Test-RelayCacheFile $rel $_) })
        if ($cache.Count) { continue }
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

# Issue 3507 (RULEBOOK 3.3 standing OK): prove and clear relay_stage_<job> folders once every file in a staged folder
# is byte-identical (git blob SHA-1) to the same path on its live pc-out-* branch tip on voidsworn-relay-2.
function Read-RelayStageGitBlobSha1([string]$FullPath) {
  $stream = $null
  $sha1 = $null
  try {
    # FileShare.Read fails closed if any writer currently holds the file open for writing.
    $stream = [IO.File]::Open($FullPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    $len = [long]$stream.Length
    $sha1 = [Security.Cryptography.SHA1]::Create()
    $header = [Text.Encoding]::ASCII.GetBytes("blob $len`0")
    $null = $sha1.TransformBlock($header, 0, $header.Length, $null, 0)
    $buf = New-Object byte[] 65536
    $total = 0L
    while (($read = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
      $null = $sha1.TransformBlock($buf, 0, $read, $null, 0)
      $total += $read
    }
    if ($total -ne $len) { throw "file size changed while hashing: $FullPath" }
    $empty = New-Object byte[] 0
    $null = $sha1.TransformFinalBlock($empty, 0, 0)
    return ([BitConverter]::ToString($sha1.Hash)).Replace('-', '').ToLowerInvariant()
  } finally {
    if ($sha1) { $sha1.Dispose() }
    if ($stream) { $stream.Dispose() }
  }
}
function Test-Relay2StoreHasCommit([string]$Store, [string]$Tip) {
  if (-not $Store -or -not (Test-Path -LiteralPath (Join-Path $Store 'HEAD') -PathType Leaf)) { return $false }
  $out = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$Store,'cat-file','-t',$Tip))
  return ($gitExit -eq 0 -and $out.Count -eq 1 -and $out[0] -ceq 'commit')
}
function Ensure-Relay2ProofTips($proofState, [string[]]$Tips, [bool]$dryRun) {
  $unique = @($Tips | Where-Object { $_ -cmatch '\A[0-9a-f]{40}\z' } | Sort-Object -Unique)
  if (-not $unique.Count) { return }
  $missing = [Collections.Generic.List[string]]::new()
  foreach ($tip in $unique) {
    if ($proofState.TipStore.ContainsKey($tip)) { continue }
    if ($proofState.MirrorReady -and (Test-Relay2StoreHasCommit $proofState.Mirror $tip)) {
      $proofState.TipStore[$tip] = $proofState.Mirror
      continue
    }
    if ($proofState.ProofReady -and (Test-Relay2StoreHasCommit $proofState.ProofCache $tip)) {
      $proofState.TipStore[$tip] = $proofState.ProofCache
      continue
    }
    if ($proofState.DryScratch -and (Test-Relay2StoreHasCommit $proofState.DryScratch.FullName $tip)) {
      $proofState.TipStore[$tip] = $proofState.DryScratch.FullName
      continue
    }
    $missing.Add($tip)
  }
  if (-not $missing.Count) { return }
  $cacheLock = $null
  try {
    $fetchTarget = $proofState.ProofCache
    if ($dryRun) {
      # A preview can read relay2-mirror.git and an existing relay2-proof.git, but never writes to relay2-proof.git.
      if (-not $proofState.DryScratch) {
        $tempDir = Get-JanitorTemp
        Assert-PlainDirectory (Get-Item -LiteralPath $tempDir -Force)
        $proofState.DryScratch = [IO.Directory]::CreateDirectory((Join-Path $tempDir "relay2-stage-proof-$([guid]::NewGuid().ToString('N'))"))
      }
      $fetchTarget = $proofState.DryScratch.FullName
    } else {
      $cacheLock = Open-MirrorWriterLock $proofState.ProofCache 'janitor' 'relay 2 stage proof' 0
      if ((Test-Path -LiteralPath (Join-Path $proofState.ProofCache 'HEAD') -PathType Leaf)) {
        $proofState.ProofReady = $true
        $stillMissing = [Collections.Generic.List[string]]::new()
        foreach ($tip in $missing) {
          if ((Test-Relay2StoreHasCommit $proofState.ProofCache $tip)) {
            $proofState.TipStore[$tip] = $proofState.ProofCache
          } else { $stillMissing.Add($tip) }
        }
        $missing = $stillMissing
      }
    }
    if (-not $missing.Count) { return }
    if (-not (Test-Path -LiteralPath (Join-Path $fetchTarget 'HEAD') -PathType Leaf)) {
      $null = Read-CleanupGit @('init','--bare','--template=','--object-format=sha1',$fetchTarget)
      if ($gitExit -ne 0) { throw 'could not initialize relay 2 stage proof cache' }
      if (-not $dryRun) { $proofState.ProofReady = $true }
    }
    $url = Get-OriginRelayUrl -Second
    if ($url -notmatch '://' -and (Test-Path -LiteralPath $url)) {
      $url = [Uri]::new((Resolve-Path -LiteralPath $url).ProviderPath).AbsoluteUri
    }
    for ($i = 0; $i -lt $missing.Count; $i += 64) {
      $batch = @($missing[$i..([Math]::Min($i + 63, $missing.Count - 1))])
      $specs = @($batch | ForEach-Object { "${_}:refs/relay-tips/$_" })
      $fetch = Invoke-BoundedMirrorGit (@('--git-dir',$fetchTarget,'-c','protocol.version=2','fetch','--atomic','--no-tags',
        '--no-auto-gc','--no-recurse-submodules','--no-write-fetch-head','--depth=1','--filter=blob:none',$url) + $specs) 60 'relay 2 stage proof tips' -NativeGit
      if ($fetch.Code -ne 0 -or ($fetch.Lines -match 'filtering not recognized')) {
        throw ('could not fetch relay 2 stage proof tips: ' + (($fetch.Lines -join ' ') -replace '\s+',' ').Trim())
      }
    }
    foreach ($tip in $missing) {
      if ((Test-Relay2StoreHasCommit $fetchTarget $tip)) {
        $proofState.TipStore[$tip] = $fetchTarget
      } else {
        throw "relay 2 stage proof commit missing after fetch: $tip"
      }
    }
  } finally {
    if ($cacheLock) { $cacheLock.Dispose() }
  }
}
function Test-Relay2TipHasLeaf([string]$Store, [string]$Tip, [string]$Leaf) {
  $entries = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$Store,'-c','core.quotepath=false','ls-tree','--full-tree',$Tip,'--',$Leaf))
  if ($gitExit -ne 0 -or -not $entries.Count) { return $false }
  $pat = '\A040000 tree [0-9a-f]{40}\t' + [regex]::Escape($Leaf) + '\z'
  foreach ($line in $entries) {
    if ($line -cmatch $pat) { return $true }
  }
  return $false
}
function Get-Relay2LocalLeafIndex($proofState, $remoteRefs) {
  if ($null -ne $proofState.LocalLeafIndex) { return $proofState.LocalLeafIndex }
  $index = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($ref in ($remoteRefs.Keys | Sort-Object)) {
    $tip = $remoteRefs[$ref]
    $store = $null
    if ($proofState.TipStore.ContainsKey($tip)) { $store = $proofState.TipStore[$tip] }
    elseif ($proofState.MirrorReady -and (Test-Relay2StoreHasCommit $proofState.Mirror $tip)) {
      $store = $proofState.Mirror; $proofState.TipStore[$tip] = $store
    } elseif ($proofState.ProofReady -and (Test-Relay2StoreHasCommit $proofState.ProofCache $tip)) {
      $store = $proofState.ProofCache; $proofState.TipStore[$tip] = $store
    }
    if (-not $store) { continue }
    $tops = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$store,'-c','core.quotepath=false','ls-tree','--full-tree',$tip))
    if ($gitExit -ne 0) { continue }
    foreach ($line in $tops) {
      if ($line -cmatch '\A040000 tree [0-9a-f]{40}\t(.+)\z') {
        $topName = $Matches[1]
        if (-not $index.ContainsKey($topName)) { $index[$topName] = [Collections.Generic.List[object]]::new() }
        $index[$topName].Add([pscustomobject]@{ Ref = $ref; Tip = $tip; Store = $store })
      }
    }
  }
  $proofState.LocalLeafIndex = $index
  return $index
}
function Assert-RelayStageNotPaidTakes($dir) {
  $walk = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $walk.Push($dir)
  while ($walk.Count) {
    $cur = $walk.Pop()
    Assert-PlainDirectory $cur
    Assert-NotPaidTakes $cur
    foreach ($sub in $cur.EnumerateDirectories()) {
      if ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked output: $($sub.FullName)" }
      $walk.Push($sub)
    }
  }
}
function Assert-RelayStageIdle($stage, $targetDir, $stageRoot, $processes) {
  if ($null -eq $processes) { throw 'running processes could not be checked' }
  Assert-PlainDirectory (Get-Item -LiteralPath $stage.FullName -Force)
  Assert-PlainDirectory (Get-Item -LiteralPath $targetDir.FullName -Force)
  Assert-NoCleanupScriptReference $root @($targetDir) @($stage.FullName, $targetDir.FullName) $processes $stageRoot $now
  Assert-NoProcessUses $targetDir $processes
  if ($stageRoot) {
    $stagePattern = [regex]::Escape($stageRoot.FullName.TrimEnd('\','/').Replace('\','/')) + '(?=$|[/]?[\s"''])'
    foreach ($process in $processes) {
      if ("$($process.Line) $($process.Image)".Replace('\','/') -match $stagePattern) {
        throw 'a running process names the relay stage root'
      }
    }
  }
  if (Cleanup-Paused) { throw 'PC pause is active' }
}
function Get-RelayStageReceiptCandidate($targetDir) {
  $receiptItem = Get-Item -LiteralPath (Join-Path $targetDir.FullName 'relay_receipt.txt') -Force -ErrorAction SilentlyContinue
  if (-not $receiptItem) { return $null }
  if ($receiptItem -isnot [IO.FileInfo] -or ($receiptItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $receiptItem.Length -gt 4096) {
    throw 'invalid relay receipt'
  }
  $text = [IO.File]::ReadAllText($receiptItem.FullName).Trim()
  if ($text -cnotmatch '\Arelay2/pc-out-([A-Za-z0-9._-]+) ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)\z' -or
      $Matches[1].Contains('..') -or -not (Test-RelayRelativePath $Matches[2])) {
    throw 'relay receipt does not name a valid voidsworn-relay-2 pc-out branch'
  }
  return [pscustomobject]@{ Ref = "refs/heads/pc-out-$($Matches[1])"; Leaf = $Matches[2] }
}
function Test-RelayStageTreeMatch($targetDir, $files, [string[]]$localHashes, [string]$Store, [string]$Tip, [string]$Ref, [string]$Leaf) {
  $entries = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$Store,'-c','core.quotepath=false','ls-tree','-r',$Tip,'--',"$Leaf/"))
  if ($gitExit -ne 0 -or -not $entries.Count) {
    return [pscustomobject]@{ Ok = $false; Reason = "no tree at $Leaf/ on $Ref at $Tip" }
  }
  $tree = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($entry in $entries) {
    if ($entry -cmatch '\A100(?:644|755) blob ([0-9a-f]{40})\t(.+)\z') {
      $tree[$Matches[2]] = $Matches[1]
    }
  }
  $prefixLen = $targetDir.FullName.TrimEnd('\','/').Length + 1
  for ($i = 0; $i -lt $files.Count; $i++) {
    $rel = $files[$i].FullName.Substring($prefixLen).Replace('\','/')
    $key = "$Leaf/$rel"
    if (-not $tree.ContainsKey($key)) {
      return [pscustomobject]@{ Ok = $false; Reason = "file missing on $Ref at ${Tip}: $rel" }
    }
    if ($tree[$key] -cne $localHashes[$i]) {
      return [pscustomobject]@{ Ok = $false; Reason = "file changed from $Ref at ${Tip}: $rel" }
    }
  }
  return [pscustomobject]@{ Ok = $true; Reason = '' }
}
function Clear-RelayStageTarget($stage, $targetDir, [string]$stageJob, [string[]]$leaves, $stageRoot, $remoteRefs, $proofState, [bool]$dryRun) {
  $size = 'not sized'
  $stageLease = $null
  $relay2Lock = $null
  try {
    if ((Get-BoardKeepReason $targetDir.FullName)) { throw 'on the Board keep list' }
    $processes = Get-CommandLines
    Assert-RelayStageIdle $stage $targetDir $stageRoot $processes
    $leasePath = Join-Path $stage.FullName '.voidsworn-run-active'
    if ((Test-Path -LiteralPath $leasePath -PathType Leaf)) {
      try { $stageLease = Open-CleanupLock $leasePath $true }
      catch { throw 'stage folder lease is held or could not be verified' }
    }
    Assert-RelayStageNotPaidTakes $targetDir
    $files = @(Read-OutputInventory $targetDir)
    if (-not $files.Count) { throw 'no files in relay stage folder to prove' }
    $stats = Measure-CleanupDirectory $targetDir
    $size = Format-CleanupSize $stats
    $prefixLen = $targetDir.FullName.TrimEnd('\','/').Length + 1
    foreach ($file in $files) {
      if ($file.FullName -match '[\r\n]') { throw 'relay stage file path contains a newline' }
      $rel = $file.FullName.Substring($prefixLen).Replace('\','/')
      if ($file.Length -gt 100MB) { throw "file exceeds GitHub 100 MB blob limit: $rel" }
    }
    $candidates = [Collections.Generic.List[object]]::new()
    $seenCand = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $receiptCand = Get-RelayStageReceiptCandidate $targetDir
    if ($receiptCand) {
      if (-not $remoteRefs.ContainsKey($receiptCand.Ref)) {
        throw "branch $($receiptCand.Ref) not found on voidsworn-relay-2"
      }
      $tip = $remoteRefs[$receiptCand.Ref]
      Ensure-Relay2ProofTips $proofState @($tip) $dryRun
      $store = $proofState.TipStore[$tip]
      if (-not (Test-Relay2TipHasLeaf $store $tip $receiptCand.Leaf)) {
        throw "folder $($receiptCand.Leaf) not found on $($receiptCand.Ref) at $tip"
      }
      $candidates.Add([pscustomobject]@{ Ref = $receiptCand.Ref; Tip = $tip; Store = $store; Leaf = $receiptCand.Leaf })
    } else {
      $prefixPat = '(?i)\Arefs/heads/pc-out-(?:opus|job)?' + [regex]::Escape($stageJob) + '(?![0-9])'
      $exactRef = "refs/heads/pc-out-$stageJob"
      $matchedRefs = @($remoteRefs.Keys | Where-Object { $_ -match $prefixPat } | Sort-Object @{ Expression = { $_ -ine $exactRef } }, @{ Expression = { $_ } })
      if ($matchedRefs.Count) {
        $tipsToEnsure = @($matchedRefs | ForEach-Object { $remoteRefs[$_] })
        Ensure-Relay2ProofTips $proofState $tipsToEnsure $dryRun
        foreach ($ref in $matchedRefs) {
          $tip = $remoteRefs[$ref]
          $store = $proofState.TipStore[$tip]
          foreach ($leaf in $leaves) {
            if ((Test-Relay2TipHasLeaf $store $tip $leaf)) {
              $ck = "$ref|$leaf"
              if ($seenCand.Add($ck)) {
                $candidates.Add([pscustomobject]@{ Ref = $ref; Tip = $tip; Store = $store; Leaf = $leaf })
              }
            }
          }
        }
      }
      if (-not $candidates.Count) {
        $localIndex = Get-Relay2LocalLeafIndex $proofState $remoteRefs
        foreach ($leaf in $leaves) {
          if ($localIndex.ContainsKey($leaf)) {
            foreach ($hit in $localIndex[$leaf]) {
              $ck = "$($hit.Ref)|$leaf"
              if ($seenCand.Add($ck)) {
                $candidates.Add([pscustomobject]@{ Ref = $hit.Ref; Tip = $hit.Tip; Store = $hit.Store; Leaf = $leaf })
              }
            }
          }
        }
      }
      if (-not $candidates.Count) {
        if (-not $matchedRefs.Count) {
          throw "no matching pc-out branch on voidsworn-relay-2 for $stageJob"
        }
        throw "folder $($leaves[0]) not found on matching voidsworn-relay-2 pc-out branches"
      }
    }
    $localHashes = [string[]]::new($files.Count)
    for ($i = 0; $i -lt $files.Count; $i++) {
      $localHashes[$i] = Read-RelayStageGitBlobSha1 $files[$i].FullName
    }
    $winner = $null
    $lastReason = 'no confirmed voidsworn-relay-2 branch matched all files'
    foreach ($cand in $candidates) {
      $res = Test-RelayStageTreeMatch $targetDir $files $localHashes $cand.Store $cand.Tip $cand.Ref $cand.Leaf
      if ($res.Ok) { $winner = $cand; break }
      $lastReason = $res.Reason
    }
    if (-not $winner) { throw $lastReason }
    Step-JanitorGpu
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if (-not $dryRun) {
      # Hold the relay-2 writer lock and reconfirm the exact remote tip right before removing proven files.
      $relay2Lock = Open-CleanupLock (Join-Path $root 'relay2-mirror.git.lock') $false
      $freshTips = Read-OriginRelayRefs $winner.Ref -Second
      if (-not $freshTips.ContainsKey($winner.Ref) -or $freshTips[$winner.Ref] -cne $winner.Tip) {
        throw "voidsworn-relay-2 moved or removed $($winner.Ref) during proof"
      }
      $script:boardKeep = Read-JanitorKeepList
      if ((Get-BoardKeepReason $targetDir.FullName)) { throw 'on the Board keep list' }
      $freshProcs = Get-CommandLines
      Assert-RelayStageIdle $stage $targetDir $stageRoot $freshProcs
      Remove-ProvenOutputFiles $targetDir $files
      $size = $size.Replace('would be freed', 'freed')
    }
    $tallyStats = $stats
    if ($dryRun -and $null -ne $script:dryRemovedOutputPaths -and $script:dryRemovedOutputPaths.Count) {
      $tPrefix = $targetDir.FullName.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
      $covered = @($script:dryRemovedOutputPaths | Where-Object { $_.StartsWith($tPrefix, [StringComparison]::OrdinalIgnoreCase) })
      if ($covered.Count) {
        $tally = New-FreeTally
        $remaining = @($files | Where-Object {
          $fp = $_.FullName
          -not (@($covered | Where-Object { $fp.StartsWith($_.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) }).Count)
        })
        Add-FreeTallyBatch $tally $remaining
        $doneTally = Complete-FreeTally $tally
        $tallyStats = [pscustomobject]@{ FreeBytes = $doneTally.Free; FreeTally = $tally }
      }
    }
    Add-WouldFree $tallyStats
    $verb = if ($dryRun) { 'would remove' } else { 'removed' }
    Log "$verb $($targetDir.FullName) ($size; relay stage: $($files.Count) files match voidsworn-relay-2 $($winner.Ref) at $($winner.Tip) under $($winner.Leaf)/)"
    return $true
  } catch {
    $verb = if ($dryRun) { 'would keep' } else { 'kept' }
    Log "$verb $($targetDir.FullName) ($size; relay stage: $($_.Exception.Message))"
    return $false
  } finally {
    if ($relay2Lock) { $relay2Lock.Dispose() }
    if ($stageLease) { $stageLease.Dispose() }
  }
}
function Invoke-RelayStageCleanup([bool]$dryRun, [int]$limit) {
  $stages = @(Get-DeepChildren $root '\Arelay_stage_[A-Za-z0-9._-]+\z' | Where-Object { -not $_.Name.Contains('..') } | Sort-Object Name)
  if (-not $stages.Count) { return }
  $script:cleanupKind = 'finished relay stage'
  $remoteRefs = $null
  try {
    $remoteRefs = Read-OriginRelayRefs 'refs/heads/pc-out-*' -Second
  } catch {
    $msg = $_.Exception.Message
    $verb = if ($dryRun) { 'would keep' } else { 'kept' }
    foreach ($stage in $stages) {
      Log "$verb $($stage.FullName) (not sized; relay stage: voidsworn-relay-2 ls-remote unavailable: $msg)"
    }
    return
  }
  $relay2Mirror = Join-Path $root 'relay2-mirror.git'
  $proofCache = Join-Path $root 'relay2-proof.git'
  $mirrorReady = $false
  $proofReady = $false
  if ((Test-Path -LiteralPath (Join-Path $relay2Mirror 'HEAD') -PathType Leaf)) {
    try {
      Assert-PlainDirectory (Get-Item -LiteralPath $relay2Mirror -Force)
      $mirrorReady = $true
    } catch { Log "relay stage: ignoring relay2-mirror.git ($($_.Exception.Message))" }
  }
  if ((Test-Path -LiteralPath $proofCache)) {
    try {
      Assert-PlainDirectory (Get-Item -LiteralPath $proofCache -Force)
      Assert-NoLinkedChildren $proofCache
      if ((Test-Path -LiteralPath (Join-Path $proofCache 'HEAD') -PathType Leaf)) { $proofReady = $true }
    } catch { Log "relay stage: ignoring relay2-proof.git ($($_.Exception.Message))" }
  }
  $proofState = [pscustomobject]@{
    Mirror = $relay2Mirror
    MirrorReady = $mirrorReady
    ProofCache = $proofCache
    ProofReady = $proofReady
    DryScratch = $null
    TipStore = @{}
    LocalLeafIndex = $null
  }
  try {
    foreach ($stage in $stages) {
      if (Test-DeepTarget) { break }
      if ($script:clock.Elapsed.TotalSeconds -ge $limit) { Log 'time cap: relay stage folders remain to be checked'; break }
      Step-JanitorGpu
      try {
        Assert-PlainDirectory (Get-Item -LiteralPath $stage.FullName -Force)
        Assert-NotPaidTakes $stage
        $stageJob = $stage.Name.Substring('relay_stage_'.Length)
        $entries = @($stage.EnumerateFileSystemInfos())
        if (-not $entries.Count) {
          Log "$(if ($dryRun) { 'would keep' } else { 'kept' }) $($stage.FullName) (0 bytes; relay stage: empty stage folder, no files to prove)"
          continue
        }
        $subDirs = [Collections.Generic.List[IO.DirectoryInfo]]::new()
        $topFiles = [Collections.Generic.List[IO.FileInfo]]::new()
        $hasLink = $false
        foreach ($entry in $entries) {
          if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            Log "$(if ($dryRun) { 'would keep' } else { 'kept' }) $($entry.FullName) (not sized; relay stage: linked entry)"
            $hasLink = $true
          } elseif ($entry -is [IO.DirectoryInfo]) {
            $subDirs.Add($entry)
          } elseif ($entry -is [IO.FileInfo]) {
            $topFiles.Add($entry)
          }
        }
        if (-not $subDirs.Count -and -not $hasLink -and $topFiles.Count) {
          $null = Clear-RelayStageTarget $stage $stage $stageJob @($stage.Name, $stageJob) $null $remoteRefs $proofState $dryRun
          continue
        }
        $stageHasKept = $hasLink -or ($topFiles.Count -gt 0)
        $removedAny = $false
        $orderedPackets = @($subDirs | Sort-Object @{ Expression = { $_.LastWriteTimeUtc } }, @{ Expression = { $_.FullName } })
        foreach ($packet in $orderedPackets) {
          if (Test-DeepTarget) { $stageHasKept = $true; break }
          if ($script:clock.Elapsed.TotalSeconds -ge $limit) {
            Log 'time cap: relay stage folders remain to be checked'
            $stageHasKept = $true
            break
          }
          Step-JanitorGpu
          if (-not (Test-RelayRelativePath $packet.Name) -or $packet.Name.Contains('/')) {
            Log "$(if ($dryRun) { 'would keep' } else { 'kept' }) $($packet.FullName) (not sized; relay stage: invalid packet folder name)"
            $stageHasKept = $true
            continue
          }
          try {
            $cleared = Clear-RelayStageTarget $stage $packet $stageJob @($packet.Name) $stage $remoteRefs $proofState $dryRun
            if ($cleared) { $removedAny = $true } else { $stageHasKept = $true }
          } catch {
            if (Skip-VanishedFolder $_ $packet) { $stageHasKept = $true; continue }
            throw
          }
        }
        if ($removedAny -and -not $stageHasKept) {
          if ($dryRun) {
            Log "would remove $($stage.FullName) (0 bytes; relay stage: empty stage shell after all packets proved relayed)"
          } else {
            try {
              Assert-PlainDirectory (Get-Item -LiteralPath $stage.FullName -Force)
              $script:boardKeep = Read-JanitorKeepList
              if ((Get-BoardKeepReason $stage.FullName)) { throw 'on the Board keep list' }
              $freshProcs = Get-CommandLines
              Assert-RelayStageIdle $stage $stage $stage $freshProcs
              if (@($stage.EnumerateFileSystemInfos()).Count -ne 0) { throw 'stage folder is no longer empty' }
              [IO.Directory]::Delete($stage.FullName, $false)
              Log "removed $($stage.FullName) (0 bytes; relay stage: empty stage shell after all packets proved relayed)"
            } catch {
              Log "kept $($stage.FullName) (0 bytes; relay stage: $($_.Exception.Message))"
            }
          }
        }
      } catch {
        if (Skip-VanishedFolder $_ $stage) { continue }
        Log "$(if ($dryRun) { 'would keep' } else { 'kept' }) $($stage.FullName) (not sized; relay stage: $($_.Exception.Message))"
      }
    }
  } finally {
    if ($proofState.DryScratch) {
      try {
        Assert-NoLinkedChildren $proofState.DryScratch.FullName
        Remove-CleanupDirectory $proofState.DryScratch
      } catch { Log "relay 2 stage preview scratch kept: $($proofState.DryScratch.FullName) ($($_.Exception.Message))" }
    }
  }
}
