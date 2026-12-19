# Ryan, Dec 7 2026: rcbailey12/voidsworn-relay hit GitHub's size quota, so every new relay goes to the private
# rcbailey12/voidsworn-relay-2 (its own mirror relay2-mirror.git) and its receipt says relay2/pc-out-<job>. Receipts that
# say relay/ still prove against voidsworn-relay (opus_job_head.ps1, the janitor); nothing is pushed there any more.
# Issue 1657 (Ryan, Nov 22 2026): send one PC job attempt's results to the private relay repo (then voidsworn-relay),
# branch pc-out-<job>, with the attempt folder at <attempt folder name>/ in its tree, instead of a board/pc-out branch of
# the main repo (22.66 GB with 316 such branches on Nov 22). The layout is the one opus_job_head.ps1 proves before it
# removes a checkout (relay_receipt.txt "relay2/pc-out-<job> <attempt folder name>").
#   relay_push.bat <job> <attempt folder> [dry | leftovers | results]
# results includes top-level media and result subfolders for the janitor's exact-file proof.
# staged is for relay2_push_1207.ps1: send the entire staged folder or fail, with GitHub's 100 MB per-file limit.
# For GPU attempts, -TreePath can name a renamed tree folder and -RebuildableList can name exact disposable files.
# timing sends only timing.jsonl to the private board_logs relay branch.
# leftovers adds only checkout_leftovers to an existing private relay. It checks that all other
# attempt results are already there. For a custom location, pass the branch suffix as <job> and -TreePath to the ps1.
# Sends out and out_* folders and the small text files at the attempt's top (status, done, logs). When the attempt is
# itself out or out_*, sends its result subfolders. Never sends a checkout. A file over 10 MB stays on the PC and is
# listed in <attempt folder name>/skipped_over_10MB.txt as
# "<path with \> <size> MB", the form the proof reads. Godot cache folders stay on the PC and are listed by their
# attempt-relative paths in relay_manifest/skipped_cache_folders.txt. dry lists what would go and changes nothing.
# A resend stages the replacement off the official branch and deletes its temporary ref after publishing.
# Prints the branch link and the picture and video links for the PR comment.
param([Parameter(Mandatory)][string]$Job, [Parameter(Mandatory)][string]$Attempt, [string]$Mode = '',
      [string]$TreePath = '', [string]$ProvenTip = '', [switch]$RequireAllFiles, [string]$RebuildableList = '')
$ErrorActionPreference = 'Stop'
$test = [bool]$env:PC_TEST_HELPER
$unix = $PSVersionTable.Platform -eq 'Unix'
if ($test) { $vt = $env:PC_TEST_HELPER_VT } else { $vt = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' }
$vt = [IO.Path]::GetFullPath($vt).TrimEnd('\', '/')
$relayMirror = Join-Path $vt 'relay2-mirror.git'
$relaySource = 'https://github.com/rcbailey12/voidsworn-relay-2'
if ($test) { $relaySource = $env:PC_TEST_RELAY2_SOURCE }
$web = 'https://github.com/rcbailey12/voidsworn-relay-2'
# Issue 1739: git prints names as UTF-8 (core.quotepath=false); Windows PowerShell 5.1 would read them in the console's
# OEM code page, so a non-ASCII name would never match in the tree check. A process with no console may refuse the change.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
$gitExe = 'git.exe'; if ($unix) { $gitExe = @(Get-Command git -CommandType Application)[0].Source }
. (Join-Path $PSScriptRoot 'runner_common.ps1') publication-library
. (Join-Path $PSScriptRoot 'relay_cleanup_manifest.ps1')
Set-PCGitNonInteractive
$gitLongPaths = @('-c', 'core.longpaths=true') + @(PCGitNetworkOptions)
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
function Run-Git {
  Invoke-CheckedPCGit $gitExe ($gitLongPaths + $args)
}
function Run-GitChunks($fixed, $items) {
  # Issue 1739: no stdin into git at all. Windows PowerShell 5.1 changed what reached git's stdin twice over (CRLF lines,
  # then a UTF-8 byte order mark before the first path that .NET Framework's redirected stdin writes on start), so the
  # paths and index entries go as arguments, in calls kept well under Windows' 32,767-character command line.
  # An item may be a group of arguments that must stay in one call (--cacheinfo and its value).
  $out = @(); $chunk = @(); $len = 0
  foreach ($it in $items) {
    $group = @($it | ForEach-Object { "$_" }); $glen = ($group | Measure-Object -Property Length -Sum).Sum + 3 * $group.Count
    if ($chunk.Count -and $len + $glen -gt 6000) { $out += @(Run-Git @fixed @chunk); $chunk = @(); $len = 0 }
    $chunk += $group; $len += $glen
  }
  if ($chunk.Count) { $out += @(Run-Git @fixed @chunk) }
  $out
}
function Sync-RelayMirrorBranch($name) {
  # Issue 3192: fetch just this branch. A cached tip is not a parent if the remote branch is gone.
  $ref = "refs/heads/$name"
  if (Get-RelayRemoteTip $name) {
    Run-Git --git-dir $relayMirror fetch -q --no-auto-maintenance --no-tags --refmap= origin $ref | Out-Null
    Run-Git --git-dir $relayMirror rev-parse --verify 'FETCH_HEAD^{commit}'
  }
}
function Get-RelayRemoteTip($name) {
  $ref = "refs/heads/$name"
  foreach ($line in @(Run-Git ls-remote --refs $relaySource $ref)) {
    if ($line -cmatch "\A([0-9a-f]{40})\t$([regex]::Escape($ref))\z") { return $Matches[1] }
  }
}
function Send-RelayCommit($sha, $name, $lease) {
  # Retry the same commit on HTTP 5xx. If the server updated the ref before the error,
  # a retry is up to date and the final tip check still verifies the original commit.
  $delays = @(2, 4, 8)
  for ($attemptNo = 0; ; $attemptNo++) {
    $result = Get-PCGitOutput $gitExe ($gitLongPaths + @('--git-dir', $relayMirror, 'push', '--porcelain') + $lease + @('origin', "${sha}:refs/heads/$name"))
    $detail = ($result.Stderr + $result.Stdout) -join ' '
    if ($result.Code -eq 0 -or $detail -notmatch '(?:\bHTTP\s+5\d{2}\b|returned error:\s*5\d{2}\b)' -or $attemptNo -ge $delays.Count) { return $result }
    Write-Host "relay push to $name returned HTTP 5xx, retrying in $($delays[$attemptNo])s"
    Start-Sleep -Seconds $delays[$attemptNo]
  }
}
function Test-CheckoutRoot($dir) {
  # A worktree's .git is a file. A Voidsworn checkout can also have its project one level down in godot/.
  if ((Test-Path -LiteralPath (Join-Path $dir.FullName '.git')) -or
      (Test-Path -LiteralPath (Join-Path $dir.FullName 'project.godot') -PathType Leaf)) { return $true }
  $godot = Get-Item -LiteralPath (Join-Path $dir.FullName 'godot') -Force -ErrorAction Ignore
  if ($godot -is [IO.DirectoryInfo] -and -not ($godot.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    return (Test-Path -LiteralPath (Join-Path $godot.FullName 'project.godot') -PathType Leaf)
  }
  return $false
}
function Test-ShipsSnapshotDir($dir) {
  # Issue 3504: never relay a kept or interrupted job-owned ship snapshot folder.
  if ($dir.Name -in @('ships_snapshot', 'ships_snapshot.staging')) { return $true }
  return (Test-Path -LiteralPath (Join-Path $dir.FullName '.opus-ships-snapshot') -PathType Leaf)
}
function Assert-BackfillSource($parent) {
  $have = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($line in @(Run-Git --git-dir $relayMirror -c core.quotepath=false ls-tree -r -t $parent -- "$leaf/")) {
    if ($line -notmatch '\A(\d+) (?:blob|tree|commit) ([0-9a-f]{40})\t(.+)\z') { continue }
    $have[$Matches[3]] = if ($Matches[1] -in @('100644', '100755')) { $Matches[2] } else { '' }
  }
  $verify = $originals.ToArray()
  if ($skippedCaches.Count) {
    $manifest = $have["$leaf/relay_manifest/skipped_cache_folders.txt"]
    $listed = if ($manifest) { @(Run-Git --git-dir $relayMirror cat-file -p $manifest) }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    foreach ($k in $skippedCaches) {
      if ($listed -ccontains $k -and -not $have.ContainsKey("$leaf/$k")) { continue }
      $pending.Push([IO.DirectoryInfo]::new((Join-Path $full $k)))
    }
    # An older relay may have sent these folders. Prove their files normally when the tip does not exclude them.
    $extra = @(while ($pending.Count) {
      $dir = $pending.Pop()
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($dir.FullName)" }
      if (Test-Path -LiteralPath (Join-Path $dir.FullName '.git') -PathType Container) { continue }
      foreach ($e in $dir.EnumerateFileSystemInfos()) {
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($e.FullName)" }
        if ($e -is [IO.DirectoryInfo]) { $pending.Push($e) } else { $e }
      }
    })
    $verify += $extra
  }
  if (-not $verify.Count) { throw 'no original result files to prove the relay' }
  $keys = @(foreach ($file in $verify) {
    $key = "$leaf/" + $file.FullName.Substring($full.Length + 1).Replace('\', '/')
    if ($file.Length -gt 100MB -or -not $have.ContainsKey($key)) { throw "original result missing or different on $branch`: $key" }
    $key
  })
  $shas = @(Run-GitChunks @('--git-dir', $relayMirror, 'hash-object', '--no-filters', '--') @($verify | ForEach-Object { $_.FullName }))
  if ($shas.Count -ne $keys.Count) { throw 'original result hashes could not be read' }
  for ($i = 0; $i -lt $keys.Count; $i++) {
    if ($have[$keys[$i]] -ne $shas[$i]) { throw "original result missing or different on $branch`: $($keys[$i])" }
  }
}

if ($Mode -and $Mode -notin @('dry', 'leftovers', 'results', 'timing', 'staged')) { throw "unknown relay mode: $Mode" }
$dry = $Mode -eq 'dry'
$leftovers = $Mode -eq 'leftovers'
$staged = $Mode -eq 'staged'
$allResults = $staged -or $Mode -eq 'results'
if ($staged) { $RequireAllFiles = $true }
$timing = $Mode -eq 'timing'
if ($TreePath -and -not ($leftovers -or $allResults)) { throw 'TreePath requires results or leftovers mode' }
if ($ProvenTip -and -not $leftovers) { throw 'ProvenTip requires leftovers mode' }
if ($ProvenTip -and $ProvenTip -cnotmatch '\A[0-9a-f]{40}\z') { throw 'invalid proven relay tip' }
if ($Job -notmatch '\A[A-Za-z0-9._-]{1,80}\z' -or $Job.Contains('..')) { throw "not a job name: $Job" }
$at = Get-Item -LiteralPath $Attempt -Force
if (-not $at.PSIsContainer -or ($at.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain folder: $Attempt" }
$full = $at.FullName.TrimEnd('\', '/')
if (-not $full.StartsWith($vt + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw "the attempt must be inside $vt" }
# No link anywhere from voidsworn_test down to the attempt (Artoo on PR 1672): an ancestor junction would make the
# lexical inside-check above meaningless.
$walk = $at.Parent
while ($walk -and $walk.FullName.TrimEnd('\', '/').Length -gt $vt.Length) {
  if ($walk.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link on the way to the attempt: $($walk.FullName)" }
  $walk = $walk.Parent
}
if ((Get-Item -LiteralPath $vt -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "voidsworn_test itself is a link: $vt" }
$leaf = $at.Name
if ($leaf -notmatch '\A[A-Za-z0-9._-]+\z' -or $leaf -eq '..') { throw "not an attempt folder name: $leaf" }
if ($timing -and ($Job -cne 'board_logs' -or $leaf -cnotmatch '\Atiming-[0-9a-f]{32}\z')) { throw 'invalid board timing folder' }
if ($TreePath) {
  if ($TreePath -notmatch '\A[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*\z' -or $TreePath.Contains('..')) { throw "invalid relay tree folder: $TreePath" }
  $leaf = $TreePath
}
$branch = "pc-out-$Job"
$gpuAttempt = $Mode -eq 'results' -and $at.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z' -and $at.Parent.Name -match '\Aopus[1-9]\d*[a-z0-9_-]*\z' -and $at.Parent.Parent.FullName -ieq $vt
if ($RebuildableList -and (-not $gpuAttempt -or $RequireAllFiles)) { throw 'rebuildable exclusions require a GPU attempt results relay' }
$rebuildable = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
if ($RebuildableList) {
  # Optional JSON array of {"path":"bakes/world.data","kind":"bake"} entries from the job producer.
  foreach ($entry in (Get-Content -LiteralPath $RebuildableList -Raw | ConvertFrom-Json)) {
    if ($entry.path -isnot [string] -or $entry.kind -isnot [string] -or -not (Test-RelayRebuildableKind $entry.path $entry.kind)) { throw 'invalid rebuildable relay exclusion' }
    $rebuildable.Add($entry.path, $entry.kind)
  }
}
# one push stays well under GitHub's 2 GiB push limit (Artoo on PR 1672); tests set a tiny limit
$batchBytes = 512MB
if ($test -and $env:PC_TEST_RELAY_BATCH_BYTES) { $batchBytes = [long]$env:PC_TEST_RELAY_BATCH_BYTES }

# For backfill, check the attempt files the janitor can count as results, skipping Git checkouts.
# The job head already proved its out files before cleanup and supplies the exact tip it saw.
$files = New-Object 'Collections.Generic.List[object]'
$originals = New-Object 'Collections.Generic.List[object]'
$receipt = Join-Path $full 'relay_receipt.txt'
$cacheNames = @('profile', 'shader_cache', '.godot')
$leftoverNames = @('checkout_leftovers', 'checkout_leftovers_repo')
$skippedCaches = New-Object 'Collections.Generic.List[string]'
if (-not $leftovers -and ($at.Name -in $leftoverNames -or (Test-CheckoutRoot $at) -or (Test-ShipsSnapshotDir $at))) {
  throw "not a results folder: $full"
}
foreach ($e in @($at.EnumerateFiles())) {
  if ($e.Name -ceq '.voidsworn-attempt-active' -or $e.Name -ceq '.voidsworn-run-active') { continue }
  if ($timing) {
    if ($e.Name -ceq 'timing.jsonl') {
      if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'timing file is a link' }
      $files.Add($e)
    }
  } elseif ($leftovers) {
    if ($ProvenTip) { continue }
    if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($e.FullName)" }
    $originals.Add($e)
  } elseif ($allResults -or $e.Extension -in @('.txt', '.log', '.json', '.csv', '.md')) {
    if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      if ($allResults) { throw "a link in the results: $($e.FullName)" }
    } else { $files.Add($e) }
  }
}
if ($timing) {
  if ($files.Count -ne 1) { throw 'timing file missing' }
  $roots = @()
}
elseif ($ProvenTip) { $roots = @($at.EnumerateDirectories('out_*')) }
else {
  $top = @($at.EnumerateDirectories())
  foreach ($d in $top) {
    if ($d.Name -notin $cacheNames) { continue }
    if ($leftovers -and ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "a link in the results: $($d.FullName)" }
    $skippedCaches.Add($d.Name)
  }
  # Issue 3155 (Neon on PR 3142): a job bat's own results folder <job>\pc-out (FINAL2851 and later finals) holds its result
  # subfolders (match, publish) directly, like an out attempt: send them, not only its top text files
  $useSubfolders = $leftovers -or $allResults -or $at.Name -eq 'out' -or $at.Name -like 'out_*' -or $at.Name -eq 'pc-out'
  $roots = @($top | Where-Object { $_.Name -notin $cacheNames -and
    ($useSubfolders -or $_.Name -eq 'out' -or $_.Name -like 'out_*') })
}
foreach ($d in $roots) {
  # Each result folder is checked before the walk enters it, like every folder below it.
  if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($d.FullName)" }
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  if ($ProvenTip) {
    $saved = Get-Item -LiteralPath (Join-Path $d.FullName 'checkout_leftovers') -Force -ErrorAction SilentlyContinue
    if (-not $saved) { continue }
    if ($saved -isnot [IO.DirectoryInfo] -or ($saved.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain leftovers folder: $($saved.FullName)" }
    $pending.Push($saved)
  } else { $pending.Push($d) }
  while ($pending.Count) {
    $dir = $pending.Pop()
    if (Test-ShipsSnapshotDir $dir) {
      if ($RequireAllFiles) { throw "cannot prove a complete relay with a ships snapshot in results: $dir" }
      continue
    }
    if (-not $leftovers -and ((-not $allResults -and $dir.Name -in $leftoverNames) -or (Test-CheckoutRoot $dir))) {
      if ($RequireAllFiles) { throw "cannot prove a complete relay with a checkout in results: $dir" }
      continue
    }
    $relDir = $dir.FullName.Substring($full.Length + 1).Replace('\', '/')
    $savedFiles = $relDir -match '\Aout_[^/]+/checkout_leftovers(?:/|\z)'
    $preserveSaved = $savedFiles -or $relDir -match '(?:^|/)slot_leftovers[^/]*(?:/|$)'
    if ($leftovers -and -not $savedFiles -and (Test-Path -LiteralPath (Join-Path $dir.FullName '.git') -PathType Container)) { continue }
    foreach ($e in @($dir.EnumerateFileSystemInfos())) {
      if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link in the results: $($e.FullName)" }
      if ($e -is [IO.DirectoryInfo]) {
        # Issue 1830: prune the subtree before enumeration. Profile shader cache paths can exceed MAX_PATH.
        if (-not $preserveSaved -and $e.Name -in $cacheNames) { $skippedCaches.Add($e.FullName.Substring($full.Length + 1).Replace('\', '/')) }
        else { $pending.Push($e) }
      }
      elseif (-not $leftovers -or $savedFiles) { $files.Add($e) }
      else { $originals.Add($e) }
    }
  }
}
if ($leftovers -and -not $files.Count) { Write-Output "no checkout leftovers in $full"; exit 0 }
if (-not $files.Count -and -not $skippedCaches.Count) { throw "nothing to relay in $full (no result files)" }
$send = @(); $skipped = @()
$fileLimit = if ($staged) { 100MB } else { 10MB }
$excluded = [Collections.Generic.List[object]]::new()
foreach ($f in $files) {
  $rel = $f.FullName.Substring($full.Length + 1)
  $key = $rel.Replace('\', '/')
  if ($gpuAttempt -and $key -ieq 'relay_manifest/cleanup-v1.json') { throw "reserved relay manifest path in the results: $key" }
  if ($rebuildable.ContainsKey($key)) {
    $excluded.Add(@{ path = $key; kind = $rebuildable[$key]; bytes = $f.Length; sha256 = (Get-FileHash -LiteralPath $f.FullName).Hash.ToLowerInvariant() })
    continue
  }
  if ($leftovers -and $f.Length -gt 10MB) { throw "checkout leftovers exceed the relay's 10 MB file limit: $rel" }
  if ($f.Length -gt $fileLimit) {
    if ($staged) { throw "staged file exceeds GitHub's 100 MB file limit: $rel" }
    $skipped += ('{0} {1} MB' -f $rel.Replace('/', '\'), ($f.Length / 1MB).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)); continue
  }
  $send += @{ Path = $f.FullName; Key = "$leaf/" + $rel.Replace('\', '/') }
}
if ($excluded.Count -ne $rebuildable.Count) { throw 'a declared rebuildable relay exclusion is not in the result files' }
# batches go in path order, so a relay that stops partway always stops at the same file
if ($RequireAllFiles -and (-not $allResults -or -not $send.Count -or $skipped.Count -or $skippedCaches.Count)) {
  throw 'complete relay proof required, but files or cache folders would be skipped'
}
$send = @($send | Sort-Object -CaseSensitive { $_.Key })
$cleanupManifest = if ($gpuAttempt -and $send.Count) {
  @{ version = 1; complete = $true; source = "$($at.Parent.Name)/$($at.Name)"; included = @($send | ForEach-Object { $_.Key.Substring($leaf.Length + 1) }); excluded = $excluded.ToArray() }
}
$mb = (($files | Measure-Object -Property Length -Sum).Sum / 1MB)
Write-Output ("relay: {0} file(s) to {1} branch {2} under {3}/ ({4:N1} MB in all), {5} over 10 MB kept on the PC" -f $send.Count, $web, $branch, $leaf, $mb, $skipped.Count)
if ($dry) {
  foreach ($s in ($send | Select-Object -First 40)) { Write-Output "  would send $($s.Key)" }
  foreach ($k in $skipped) { Write-Output "  would list as skipped: $k" }
  foreach ($k in ($skippedCaches | Sort-Object -CaseSensitive)) { Write-Output "  would list as skipped: $k (Godot cache folder)" }
  Write-Output 'dry run: nothing sent'
  exit 0
}

# The relay repo's own mirror, under its own writers' lock (the one opus_job_head.ps1 takes).
$lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(30)
while (-not $lock) {
  try { $lock = [IO.File]::Open($relayMirror + '.lock', 'OpenOrCreate', 'ReadWrite', 'None') }
  catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw 'relay repo copy stayed locked for 30 minutes' }; Start-Sleep -Milliseconds 500 }
}
$index = Join-Path ([IO.Path]::GetTempPath()) ("voidsworn-relay-index-" + [guid]::NewGuid().ToString('N'))
$receiptDraft = $null
$receiptLine = "relay2/$branch $leaf"
try {
  if (-not (Test-Path -LiteralPath (Join-Path $relayMirror 'HEAD'))) {
    Run-Git init -q --bare $relayMirror | Out-Null
    Run-Git --git-dir $relayMirror remote add --mirror=fetch origin $relaySource | Out-Null
  }
  if ((Run-Git --git-dir $relayMirror config --get remote.origin.url) -ne $relaySource) { throw 'relay repo copy has an unexpected origin' }
  $env:GIT_INDEX_FILE = $index
  $env:GIT_AUTHOR_NAME = 'voidsworn PC relay'; $env:GIT_AUTHOR_EMAIL = 'relay@voidsworn.invalid'
  $env:GIT_COMMITTER_NAME = $env:GIT_AUTHOR_NAME; $env:GIT_COMMITTER_EMAIL = $env:GIT_AUTHOR_EMAIL
  if ($ProvenTip -or ($gpuAttempt -and $TreePath)) {
    $existing = Get-Item -LiteralPath $receipt -Force -ErrorAction SilentlyContinue
    if ($existing) {
      if ($existing -isnot [IO.FileInfo] -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
          [IO.File]::ReadAllText($receipt).TrimEnd() -cne $receiptLine) { throw "existing receipt names a different relay or is not a plain file: $receipt" }
      $receiptBlob = $receipt
    } else {
      $receiptDraft = $index + '.receipt'
      [IO.File]::WriteAllText($receiptDraft, "$receiptLine`r`n")
      $receiptBlob = $receiptDraft
    }
    # The janitor counts the local receipt too. Put those exact bytes on the branch before creating it locally.
    if (-not @($send | Where-Object { $_.Key -ceq "$leaf/relay_receipt.txt" }).Count) {
      $send += @{ Path = $receiptBlob; Key = "$leaf/relay_receipt.txt" }
    }
  }
  # Artoo on PR 1672: GitHub refuses a push over 2 GiB, so send one commit per batch. An occupied folder is
  # rebuilt on a temporary ref so a stopped resend cannot expose part of the replacement on the official branch.
  $batches = New-Object 'Collections.Generic.List[object]'; $cur = @(); $curBytes = 0
  foreach ($s1 in $send) {
    $len = (Get-Item -LiteralPath $s1.Path -Force).Length
    if ($cur.Count -and $curBytes + $len -gt $batchBytes) { $batches.Add($cur); $cur = @(); $curBytes = 0 }
    $cur += $s1; $curBytes += $len
  }
  $batches.Add($cur)
  $expectedBlobs = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $temporaryBranch = $null
  $officialBase = $null
  for ($b = 0; $b -lt $batches.Count; $b++) {
    $part = @($batches[$b]); $last = $b -eq $batches.Count - 1
    for ($try = 0; $try -lt 2; $try++) {
      # Issue 3192: only this relay's own branch. Fetching every branch grew the PC's relay mirror to 121 GB.
      $parent = if ($temporaryBranch) { $commit } else { Sync-RelayMirrorBranch $branch }
      $pushBranch = $branch
      $lease = @()
      if ($b -eq 0 -and -not $leftovers) {
        if ($parent -and (Run-Git --git-dir $relayMirror ls-tree $parent -- $leaf)) {
          $officialBase = $parent
          $temporaryBranch = 'relay-staging-' + [guid]::NewGuid().ToString('N')
          $pushBranch = $temporaryBranch
          $lease = @("--force-with-lease=refs/heads/${temporaryBranch}:")
        } else {
          # Recheck for an occupied folder if another writer won the race to the first push.
          $lease = @("--force-with-lease=refs/heads/${branch}:$parent")
        }
      } elseif ($temporaryBranch) {
        $pushBranch = $temporaryBranch
        $lease = @("--force-with-lease=refs/heads/${temporaryBranch}:$parent")
      }
      if ($leftovers) {
        if (-not $parent) { throw "no existing relay branch: $branch" }
        if ($ProvenTip -and $parent -ne $ProvenTip) { throw "relay branch $branch moved after proof. Run the leftovers backfill." }
        if (-not $ProvenTip -and $parent -ne $commit) { Assert-BackfillSource $parent }
        # Require the proved tip so a concurrent deletion cannot recreate the branch.
        $lease = @("--force-with-lease=refs/heads/${branch}:$parent")
      }
      if (Test-Path -LiteralPath $index) { Remove-Item -LiteralPath $index -Force }
      if ($parent) {
        Run-Git --git-dir $relayMirror read-tree $parent | Out-Null
        # the first batch of a resend replaces the attempt's folder whole; later batches add to what the earlier ones sent
        if ($b -eq 0 -and -not $leftovers) {
          $old = @(Run-Git --git-dir $relayMirror -c core.quotepath=false ls-files -- "$leaf/")
          if ($old.Count) {
            # --force-remove wants a work tree; an empty one of our own, so nothing outside the index is ever read
            $empty = Join-Path ([IO.Path]::GetTempPath()) ("voidsworn-relay-empty-" + [guid]::NewGuid().ToString('N'))
            $null = [IO.Directory]::CreateDirectory($empty)
            try { Run-GitChunks @('--git-dir', $relayMirror, '--work-tree', $empty, 'update-index', '--force-remove', '--') $old | Out-Null }
            finally { [IO.Directory]::Delete($empty) }
          }
        }
      } else { Run-Git --git-dir $relayMirror read-tree --empty | Out-Null }
      $shas = @(Run-GitChunks @('--git-dir', $relayMirror, 'hash-object', '-w', '--no-filters', '--') @($part | ForEach-Object { $_.Path }))
      if ($shas.Count -ne $part.Count) { throw "hashed $($shas.Count) of $($part.Count) files" }
      $info = @(for ($i = 0; $i -lt $part.Count; $i++) { "100644,$($shas[$i]),$($part[$i].Key)" })
      if (-not $leftovers -and (($last -and ($skipped.Count -or $skippedCaches.Count)) -or ($cleanupManifest -and ($b -eq 0 -or $last)))) {
        $tmpList = Join-Path ([IO.Path]::GetTempPath()) ("voidsworn-relay-skipped-" + [guid]::NewGuid().ToString('N') + '.txt')
        $manifests = if ($last) { @(
          @{ Key = 'skipped_over_10MB.txt'; Lines = $skipped }
          @{ Key = 'relay_manifest/skipped_cache_folders.txt'; Lines = @($skippedCaches | Sort-Object -CaseSensitive) }
        ) } else { @() }
        if ($cleanupManifest) {
          $manifest = if ($last) { $cleanupManifest } else { @{ version = 1; complete = $false; source = $cleanupManifest.source } }
          $manifests = @($manifests | Where-Object { $_ }) + @(@{ Key = 'relay_manifest/cleanup-v1.json'; Lines = @($manifest | ConvertTo-Json -Depth 5 -Compress) })
        }
        try {
          foreach ($manifest in $manifests) {
            if (-not $manifest.Lines.Count) { continue }
            [IO.File]::WriteAllText($tmpList, (($manifest.Lines -join "`r`n") + "`r`n"))
            $ls = (Run-Git --git-dir $relayMirror hash-object -w --no-filters -- $tmpList) | Select-Object -Last 1
            $info += "100644,$ls,$leaf/$($manifest.Key)"
          }
        } finally {
          if (Test-Path -LiteralPath $tmpList) { Remove-Item -LiteralPath $tmpList -Force }
        }
      }
      Run-GitChunks @('--git-dir', $relayMirror, 'update-index', '--add') @($info | ForEach-Object { ,@('--cacheinfo', $_) }) | Out-Null
      $tree = (Run-Git --git-dir $relayMirror write-tree) | Select-Object -Last 1
      # issue 1739: never push a tree that lost files on the way in (a pushed empty tree was a silent PASS)
      $inTree = @{}; foreach ($n in @(Run-Git --git-dir $relayMirror -c core.quotepath=false ls-tree -r --name-only $tree)) { $inTree["$n"] = $true }
      $lost = @($part | Where-Object { -not $inTree.ContainsKey($_.Key) })
      if ($lost.Count) { throw "the relay tree is missing $($lost.Count) of $($part.Count) files, first $($lost[0].Key); nothing pushed" }
      if ($staged -or $temporaryBranch) {
        foreach ($entry in $info) {
          $blobEntry = $entry -split ',', 3
          $expectedBlobs[$blobEntry[2]] = $blobEntry[1]
        }
        if ($last) {
          # Check every blob in the replacement, including generated manifests, before publishing it.
          $stagedTree = @(Run-Git --git-dir $relayMirror -c core.quotepath=false ls-tree -r $tree -- "$leaf/")
          if ($stagedTree.Count -ne $expectedBlobs.Count) { throw "staged folder $leaf has the wrong number of files, no receipt issued" }
          foreach ($line in $stagedTree) {
            if ($line -cnotmatch '\A100644 blob ([0-9a-f]{40})\t(.+)\z' -or $expectedBlobs[$Matches[2]] -cne $Matches[1]) {
              throw "staged folder $leaf changed during the relay, no receipt issued"
            }
          }
        }
      }
      if ($leftovers -and $tree -eq (Run-Git --git-dir $relayMirror rev-parse "${parent}^{tree}")) { $commit = $parent; break }
      $msg = "relay $Job $leaf (part $($b + 1) of $($batches.Count), $($part.Count) files)"
      if ($parent) { $commit = (Run-Git --git-dir $relayMirror commit-tree $tree -p $parent -m $msg) | Select-Object -Last 1 }
      else { $commit = (Run-Git --git-dir $relayMirror commit-tree $tree -m $msg) | Select-Object -Last 1 }
      $push = Send-RelayCommit $commit $pushBranch $lease
      if ($push.Code -eq 0) { break }
      $pushOut = ($push.Stderr + $push.Stdout) -join ' '
      if ($temporaryBranch -or $try -or $pushOut -notmatch '\[(?:remote )?rejected\]\s+\((?:fetch first|non-fast-forward|stale info|failed to update ref)\)') {
        throw "push of part $($b + 1) of $($batches.Count) to $pushBranch refused: $pushOut. Nothing is proven until every part is sent; run the relay again."
      }
      Write-Output "push of part $($b + 1) refused once (another relay moved $branch); fetching and trying again"
    }
    if ($ProvenTip) { $ProvenTip = $commit }
    if ($batches.Count -gt 1) { Write-Output "sent part $($b + 1) of $($batches.Count) ($($part.Count) files)" }
  }
  if ($temporaryBranch) {
    if ((Get-RelayRemoteTip $temporaryBranch) -cne $commit) { throw "the relay repo does not show $temporaryBranch at $commit; no receipt issued" }
    # Every staged commit descends from this exact official tip. The lease refuses a concurrent move or deletion.
    $promotion = Send-RelayCommit $commit $branch @("--force-with-lease=refs/heads/${branch}:$officialBase")
    if ($promotion.Code -ne 0) {
      throw "publishing $temporaryBranch to $branch refused: $(($promotion.Stderr + $promotion.Stdout) -join ' '); no receipt issued"
    }
  }
  if ((Get-RelayRemoteTip $branch) -cne $commit) { throw "the relay repo does not show $branch at $commit after the push" }
  if ($temporaryBranch) {
    $cleanup = Send-RelayCommit '' $temporaryBranch @("--force-with-lease=refs/heads/${temporaryBranch}:$commit")
    if ($cleanup.Code -ne 0) {
      Write-Warning "could not delete published temporary relay ref ${temporaryBranch}: $(($cleanup.Stderr + $cleanup.Stdout) -join ' ')"
    }
  }
  Run-Git --git-dir $relayMirror update-ref "refs/heads/$branch" $commit | Out-Null
  if ($receiptDraft) {
    $localReceipt = [IO.File]::Open($receipt, 'CreateNew', 'Write', 'None')
    try { $bytes = [IO.File]::ReadAllBytes($receiptDraft); $localReceipt.Write($bytes, 0, $bytes.Length) } finally { $localReceipt.Dispose() }
    Write-Output "relay receipt written: $receiptLine"
  }
} finally {
  Remove-Item Env:\GIT_INDEX_FILE -ErrorAction SilentlyContinue
  if (Test-Path -LiteralPath $index) { Remove-Item -LiteralPath $index -Force }
  if ($receiptDraft -and (Test-Path -LiteralPath $receiptDraft)) { Remove-Item -LiteralPath $receiptDraft -Force }
  $lock.Dispose()
}
Write-Output "relayed: $($send.Count) file(s) on $branch at $commit; $($skipped.Count) over 10 MB listed as skipped"
Write-Output "receipt place: relay2/$branch $leaf"
Write-Output "receipt commit: $commit"
Write-Output "folder link: $web/tree/$branch/$leaf"
$pics = @($send | Where-Object { $_.Key -match '\.(png|jpe?g|gif|webp|mp4|webm)\z' } | Select-Object -First 30)
foreach ($p in $pics) {
  $escaped = (($p.Key -split '/') | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
  Write-Output ("picture link: {0}/blob/{1}/{2}" -f $web, $commit, $escaped)
}
if ($pics.Count -eq 30) { Write-Output 'picture links: first 30 shown; the folder link has the rest' }
if ($staged) { Write-Output "RELAY2 OK $branch $commit $($send.Count)" }
