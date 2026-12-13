# Issue 3192 (Board, Dec 7 2026) and issue 3397 (Dec 9 2026): relay-mirror.git (rcbailey12/voidsworn-relay) and
# relay2-mirror.git (rcbailey12/voidsworn-relay-2) are the PC's local relay mirrors. Relays and relay proofs fetch only
# their own branch (relay_push.ps1, opus_job_head.ps1), and this step drops the local copies the relay tools no longer
# need.
#
# It changes only the local mirror, never GitHub, never refs/relay2-deleted/*, and never a file outside that mirror. A
# branch's local ref goes only when GitHub's matching relay repo holds the same branch at the same commit (the bytes stay
# there) and none of the rules below keeps it. Then Git compacts the mirror under its writers' lock, which every relay,
# proof and fetch takes.
#
# A local branch is KEPT when any of these holds:
#   1. it is not a pc-out-* branch, or GitHub does not show it at the same commit (it may be the only copy);
#   2. its newest commit is under $relayTrimDays days old;
#   3. it is listed in voidsworn_test\relay_mirror_keep.txt (or relay2_keep.txt for relay2-mirror.git);
#   4. a relay_branch.txt, relay_receipt.txt or relay_found.txt in a voidsworn_test job folder or its attempt folders
#      names it (relay/ or relay2/), or it is pc-out-<that job folder's name> (the job-name fallback of opus_job_head.ps1);
#   5. the janitor's direct proofs use it: pc-out-look-bench-*, pc-out-neon-*, pc-out-codex-<lane>-<issue> while that
#      lane still has the issue folder;
#   6. a file directly in a voidsworn_test\queue* folder or its running\ folder names it;
#   7. for relay-mirror.git, the main repo's mirror still holds board/pc-out-<same name> (prune_relay_branches.ps1 proves
#      those against it).
# A branch whose reflog holds a commit its tip does not contain is kept too (that commit may be on no GitHub branch).
# Recovery refs under refs/relay2-deleted/* (both <name> and <name>@<short sha>) are never in refs/heads/, are never
# touched by the trim, and are kept through compaction.
#
# Compaction (Artoo on PR 3193): admission (no solo claim, no pause, free space above the floor plus everything kept) is
# checked BEFORE any ref changes. Every object no ref or reflog reaches before the trim (older recovery history) is first
# anchored under refs/relay-recovery/ (never a branch, so no relay tool reads it), and reflogs never expire, so the
# immediate prune removes only what the dropped branches alone reached. A pending receipt
# (relay_mirror_trim_pending.txt or relay2_mirror_trim_pending.txt) is written before the first ref goes and removed only
# after Git finishes, so a failed or stopped compaction runs again next time even with nothing new to drop.
#
# Both switches stay off by default until the Board writes them after Ryan's yes:
#   - voidsworn_test\relay_mirror_trim_on.txt governs relay-mirror.git only.
#   - voidsworn_test\relay2_mirror_trim_on.txt governs relay2-mirror.git only.
# Nightly and manual live runs trim when the mirror's switch exists; dry runs preview. While a GPU solo claim is live
# the trim waits for the next night (it is heavy disk work).
$relayTrimDays = 14
$relayTrimSwitch = 'relay_mirror_trim_on.txt'
$relay2TrimSwitch = 'relay2_mirror_trim_on.txt'
$relayTrimKeep = 'relay_mirror_keep.txt'
$relay2TrimKeep = 'relay2_keep.txt'
$relayTrimPending = 'relay_mirror_trim_pending.txt'
$relay2TrimPending = 'relay2_mirror_trim_pending.txt'
function Add-RelayTrimNeed($needs, $name, $why) {
  if ($name -cmatch '\Apc-out-[A-Za-z0-9._-]+\z' -and -not $needs.ContainsKey($name)) { $needs[$name] = $why }
}
function Add-RelayTrimKeepFile($needs, $vt, $fileName) {
  $keepFile = Join-Path $vt $fileName
  if ((Test-Path -LiteralPath $keepFile -PathType Leaf)) {
    foreach ($line in [IO.File]::ReadAllLines($keepFile)) {
      $t = ($line -replace '#.*\z', '').Trim()
      if ($t.StartsWith('relay2/')) { $t = $t.Substring(7) }
      elseif ($t.StartsWith('relay/')) { $t = $t.Substring(6) }
      Add-RelayTrimNeed $needs $t "in $fileName"
    }
  }
}
function Get-RelayTrimNeeds($vt, [switch]$Second) {
  $needs = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  Add-RelayTrimKeepFile $needs $vt $relayTrimKeep
  if ($Second) { Add-RelayTrimKeepFile $needs $vt $relay2TrimKeep }
  foreach ($job in @((Get-Item -LiteralPath $vt -Force).EnumerateDirectories())) {
    if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($job.Name -like '*.git') { continue }
    try {
      if ($job.Name -like 'queue*') {
        $queueDirs = @($job)
        $runningDir = Get-Item -LiteralPath (Join-Path $job.FullName 'running') -Force -ErrorAction SilentlyContinue
        if ($runningDir -is [IO.DirectoryInfo] -and -not ($runningDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          $queueDirs += $runningDir
        }
        foreach ($qdir in $queueDirs) {
          foreach ($file in @($qdir.EnumerateFiles())) {
            if ($file.Length -gt 1MB) { continue }
            foreach ($m in [regex]::Matches([IO.File]::ReadAllText($file.FullName), 'pc-out-[A-Za-z0-9._-]+')) {
              Add-RelayTrimNeed $needs $m.Value 'named by a queued job'
            }
          }
        }
        continue
      }
      Add-RelayTrimNeed $needs "pc-out-$($job.Name)" 'its job folder is still on the PC'
      if ($job.Name -cmatch '\Aboard(?:_[b-l])?\z') {
        foreach ($issue in @($job.EnumerateDirectories('issue-*'))) {
          if ($issue.Name -cmatch '\Aissue-([1-9][0-9]*)\z') {
            Add-RelayTrimNeed $needs "pc-out-codex-$($job.Name)-$($Matches[1])" 'its lane issue folder is still on the PC'
          }
        }
      }
      foreach ($attempt in @(@($job) + @($job.EnumerateDirectories()))) {
        if ($attempt.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        foreach ($name in @('relay_branch.txt', 'relay_receipt.txt', 'relay_found.txt')) {
          $file = Join-Path $attempt.FullName $name
          if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
          $line = [string](Get-Content -LiteralPath $file -TotalCount 1)
          if ($line -cmatch '\A(?:relay2|relay)/(pc-out-[A-Za-z0-9._-]+) ') { Add-RelayTrimNeed $needs $Matches[1] 'named by a relay file on the PC' }
        }
      }
    } catch {
      # A job folder that vanishes during the scan names nothing any more; anything else keeps every branch this run.
      if (-not (Skip-VanishedFolder $_ $job)) { throw }
    }
  }
  return ,$needs
}
function Get-RelayTrimPlan($vt, $relayMirror, $origin, $now, [switch]$Second) {
  # Only refs/heads/ branches are candidates; refs/relay2-deleted/* and refs/relay-recovery/* are never listed or touched.
  $rows = @(Read-CleanupGit @('--git-dir',$relayMirror,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/heads/'))
  if ($gitExit -ne 0) { throw 'relay mirror branches could not be read' }
  $needs = Get-RelayTrimNeeds $vt -Second:$Second
  $legacy = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  if (-not $Second) {
    $main = Join-Path $vt 'repo-mirror.git'
    if ((Test-Path -LiteralPath (Join-Path $main 'HEAD') -PathType Leaf)) {
      $names = @(Read-CleanupGit @('--git-dir',$main,'for-each-ref','--format=%(refname)','refs/heads/board/pc-out-*'))
      if ($gitExit -ne 0) { throw 'legacy relay branches in the main mirror could not be read' }
      foreach ($n in $names) { $null = $legacy.Add($n.Substring('refs/heads/board/'.Length)) }
    }
  }
  $cutoff = [DateTimeOffset]::new($now).AddDays(-$relayTrimDays).ToUnixTimeSeconds()
  $plan = [pscustomobject]@{ Drop = [Collections.Generic.List[object]]::new(); Kept = @{}; Total = 0 }
  foreach ($row in $rows) {
    if ($row -cnotmatch '\A([0-9a-f]{40}) ([0-9]+) refs/heads/(.+)\z') { throw "unexpected relay mirror ref row: $row" }
    $sha = $Matches[1]; $time = [long]$Matches[2]; $name = $Matches[3]
    $plan.Total++
    # Each rule names its kind for the one-line tally; the first rule that holds keeps the branch.
    $kind = if ($name -cnotmatch '\Apc-out-[A-Za-z0-9._-]+\z') { 'not a pc-out branch' }
      elseif ($origin["refs/heads/$name"] -cne $sha) { 'not on GitHub at the same commit' }
      elseif ($time -ge $cutoff) { "under $relayTrimDays days old" }
      elseif ($needs.ContainsKey($name)) { $needs[$name] }
      elseif ($name -cmatch '\Apc-out-(?:look-bench-|neon-)') { 'janitor direct proof branch' }
      elseif ($legacy.Contains($name)) { 'legacy main-repo branch still there' }
      else { '' }
    if ($kind) {
      $plan.Kept[$kind] = 1 + [int]$plan.Kept[$kind]
      continue
    }
    $plan.Drop.Add([pscustomobject]@{ Name = $name; Sha = $sha })
  }
  return $plan
}
function Get-RelayMirrorKeptBytes($relayMirror, [string[]]$tips) {
  # On-disk bytes of every object the kept refs and all reflogs reach: the most a compaction writes before it removes the rest.
  $words = @('--git-dir',$relayMirror,'rev-list','--objects','--disk-usage','--reflog')
  $lines = if ($tips.Count) { @(Salvage-Git ($words + '--stdin') $tips) } else { @(Salvage-Git $words @()) }
  $text = "$($lines -join "`n")".Trim()
  if ($text -cnotmatch '\A[0-9]+\z') { throw 'could not measure the objects the kept branches reach' }
  return [long]$text
}
function Test-RelayReflogInside($relayMirror, $name, $sha) {
  # True when every commit the branch's reflog names is its tip or inside it (so GitHub's copy of the tip holds them).
  $entries = @(Read-CleanupGit @('--git-dir',$relayMirror,'log','-g','--format=%H',"refs/heads/$name"))
  if ($gitExit -ne 0) { return $false }
  foreach ($entry in ($entries | Select-Object -Unique)) {
    if ($entry -ceq $sha) { continue }
    if ($entry -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
    $null = Read-CleanupGit @('--git-dir',$relayMirror,'merge-base','--is-ancestor',$entry,$sha)
    if ($gitExit -ne 0) { return $false }
  }
  return $true
}
function Save-RelayRecoveryObjects($relayMirror, [string[]]$droppedTips) {
  # Objects no ref or reflog reaches now (older recovery history). The tips of that history are measured here and anchored
  # under refs/relay-recovery/ by Add-RelayRecoveryRefs, so the prune keeps them and later runs see them as reachable.
  # What an earlier, unfinished trim's dropped branches reached is left out: GitHub holds those (the pending receipt).
  $result = Invoke-BoundedMirrorGit @('--git-dir',$relayMirror,'fsck','--connectivity-only','--dangling','--no-progress') 3600 'relay mirror recovery scan' -NativeGit
  if ($result.Code -ne 0) { throw "could not list objects no branch reaches (git fsck exit $($result.Code))" }
  $objects = @(("$($result.Lines -join "`n")" -split '\r?\n') | ForEach-Object {
    if ($_ -cmatch '\Adangling (?:commit|tree|blob|tag) ([0-9a-f]{40})\z') { $Matches[1] }
  } | Select-Object -Unique)
  if ($objects.Count -and $droppedTips.Count) {
    $onGitHub = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($line in @(Salvage-Git @('--git-dir',$relayMirror,'rev-list','--objects','--missing=allow-any','--stdin') $droppedTips)) {
      $null = $onGitHub.Add(("$line" -split ' ', 2)[0])
    }
    $objects = @($objects | Where-Object { -not $onGitHub.Contains($_) })
  }
  if (-not $objects.Count) { return @{ Count = 0; Bytes = 0L; Objects = @() } }
  $text = "$(@(Salvage-Git @('--git-dir',$relayMirror,'rev-list','--objects','--disk-usage','--stdin') $objects) -join "`n")".Trim()
  if ($text -cnotmatch '\A[0-9]+\z') { throw 'could not measure the objects no branch reaches' }
  return @{ Count = $objects.Count; Bytes = [long]$text; Objects = $objects }
}
function Add-RelayRecoveryRefs($relayMirror, $recovery) {
  $lines = @($recovery.Objects | ForEach-Object { "update refs/relay-recovery/$_ $_" })
  $null = Salvage-Git @('--git-dir',$relayMirror,'update-ref','--stdin') $lines
}
function Measure-RelayPacks($relayMirror) {
  # Size for the log only. A git gc stopped mid-write (the 3600 s limit on the PC; the 0 s fixture limit on CI, PR 3200)
  # can leave a pack whose index is not written yet. Git ignores it, but Get-NightlyMirrorPacks refuses it, which would
  # stop every later trim before its retry. A log line must never do that (issue 3192).
  $dir = Join-Path $relayMirror 'objects/pack'
  if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @{ Bytes = 0L; Keep = 0 } }
  $packs = @(Get-ChildItem -LiteralPath $dir -File -Force -Filter 'pack-*.pack' -ErrorAction SilentlyContinue)
  $keep = @(Get-ChildItem -LiteralPath $dir -File -Force -Filter 'pack-*.keep' -ErrorAction SilentlyContinue)
  return @{ Bytes = [long](($packs | Measure-Object Length -Sum).Sum); Keep = $keep.Count }
}
function Invoke-RelayMirrorTrim($dryRun, [switch]$Second) {
  $mirrorName = if ($Second) { 'relay2-mirror.git' } else { 'relay-mirror.git' }
  $label = if ($Second) { 'relay2 mirror trim' } else { 'relay mirror trim' }
  $compactLabel = if ($Second) { 'relay2 mirror compaction' } else { 'relay mirror compaction' }
  $switchName = if ($Second) { $relay2TrimSwitch } else { $relayTrimSwitch }
  $pendingName = if ($Second) { $relay2TrimPending } else { $relayTrimPending }
  $relayMirror = Join-Path $root $mirrorName
  if (-not (Test-Path -LiteralPath (Join-Path $relayMirror 'HEAD') -PathType Leaf)) { Log "${label}: no $mirrorName on this PC"; return }
  Assert-PlainDirectory (Get-Item -LiteralPath $relayMirror -Force)
  if ((Get-BoardKeepReason $relayMirror) -or (Test-ProtectedMirror $relayMirror)) { Log "$label skipped: $mirrorName is on the Board keep list"; return }
  $effectiveNow = if ($test -and $env:PC_TEST_NOW) {
    [DateTimeOffset]::Parse($env:PC_TEST_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).UtcDateTime
  } else { $now }
  $switchFile = Join-Path $root $switchName
  $pendingFile = Join-Path $root $pendingName
  $live = -not $dryRun -and (Test-Path -LiteralPath $switchFile -PathType Leaf)
  $mode = if ($live) { 'live' } elseif ($dryRun) { 'preview (dry run)' } else { "preview (switched off until $switchName exists)" }
  $sized = Measure-RelayPacks $relayMirror
  $before = $sized.Bytes
  $keepPacks = $sized.Keep
  $lock = $null
  try {
    if ($live) {
      # The mirror writers' lock: relay_push.ps1, opus_job_head.ps1, retention, the janitor's proofs and nightly GC all take it.
      try { $lock = Open-MirrorWriterLock $relayMirror 'janitor' $label 0 }
      catch { Log "$label deferred: $mirrorName is busy ($($_.Exception.Message))"; return }
    }
    $origin = Read-OriginRelayRefs 'refs/heads/pc-out-*' -Second:$Second
    $plan = Get-RelayTrimPlan $root $relayMirror $origin $effectiveNow -Second:$Second
    $drop = @(foreach ($row in $plan.Drop) {
      if (Test-RelayReflogInside $relayMirror $row.Name $row.Sha) { $row }
      else { $plan.Kept['reflog holds commits outside the tip'] = 1 + [int]$plan.Kept['reflog holds commits outside the tip'] }
    })
    $pending = (Test-Path -LiteralPath $pendingFile -PathType Leaf)
    # Artoo on PR 3193 (412c66e3): a tip from the receipt counts as saved only while GitHub still shows its branch at that
    # commit now. A branch deleted or rewritten since leaves its objects as recovery history, anchored below.
    $pendingTips = @(if ($pending) {
      foreach ($line in [IO.File]::ReadAllLines($pendingFile)) {
        if ($line -cnotmatch '\Adropped ([0-9a-f]{40}) (pc-out-[A-Za-z0-9._-]+)\z') { continue }
        if ($origin["refs/heads/$($Matches[2])"] -ceq $Matches[1]) { $Matches[1] }
        else { Log "$label keeps $($Matches[2]) $($Matches[1]): GitHub no longer shows that branch at that commit" }
      }
    })
    $kept = @($plan.Kept.Keys | Sort-Object | ForEach-Object { "$_ $($plan.Kept[$_])" }) -join '; '
    Log ("$label ${mode}: {0} local branches, {1} would go, kept: {2}; packs {3:N1} GB ({4} kept by .keep files){5}" -f `
      $plan.Total, $drop.Count, $(if ($kept) { $kept } else { 'none' }), ($before / 1GB), $keepPacks,
      $(if ($pending) { '; an earlier compaction is still pending' } else { '' }))
    foreach ($row in ($drop | Select-Object -First 20)) { Log "$label $(if ($live) { 'drops' } else { 'would drop' }): $($row.Name) $($row.Sha)" }
    if ($drop.Count -gt 20) { Log "${label}: and $($drop.Count - 20) more branches" }
    if (-not $live -or (-not $drop.Count -and -not $pending)) { return }
    # Admission first: nothing changes unless the compaction can run now.
    if (Test-JanitorSolo) { Log "$label deferred until next night: a GPU solo claim is active; no branch changed"; return }
    if (Cleanup-Paused) { Log "$label deferred: PC pause is active; no branch changed"; return }
    $dropNames = [Collections.Generic.HashSet[string]]::new([string[]]@($drop | ForEach-Object { "refs/heads/$($_.Name)" }), [StringComparer]::Ordinal)
    # All non-dropped refs stay anchored through compaction, including refs/relay2-deleted/* and refs/relay-recovery/*.
    $tips = @(Read-CleanupGit @('--git-dir',$relayMirror,'for-each-ref','--format=%(objectname) %(refname)') | ForEach-Object {
      $sha, $ref = "$_" -split ' ', 2
      if (-not $dropNames.Contains($ref)) { $sha }
    } | Select-Object -Unique)
    if ($gitExit -ne 0) { throw 'relay mirror refs could not be read' }
    $keptBytes = Get-RelayMirrorKeptBytes $relayMirror $tips
    $recovery = Save-RelayRecoveryObjects $relayMirror $pendingTips
    $need = $keptBytes + $recovery.Bytes
    $free = Read-PcFreeBytes $drive
    if ($free -le $disk.Floor * 1GB + $need) {
      Log ("$label deferred: {0:N1} GB free, need more than {1:N1} GB ({2} GB floor + {3:N1} GB of kept objects); no branch changed" -f `
        ($free / 1GB), ($disk.Floor + $need / 1GB), $disk.Floor, ($need / 1GB))
      return
    }
    if ($recovery.Count) {
      Add-RelayRecoveryRefs $relayMirror $recovery
      Log "$label kept $($recovery.Count) groups of objects no branch reached ($($recovery.Bytes) bytes) under refs/relay-recovery/"
    }
    # The receipt goes first, so a compaction that fails or stops after this point runs again next time.
    # It lists every dropped tip (GitHub holds each), so a later run does not keep their objects as recovery history.
    $receipt = @("$compactLabel pending since $($effectiveNow.ToString('o'))") + @($drop | ForEach-Object { "dropped $($_.Sha) $($_.Name)" })
    [IO.File]::AppendAllLines($pendingFile, [string[]]$receipt)
    $dropped = 0
    foreach ($row in $drop) {
      $targetRef = "refs/heads/$($row.Name)"
      if ($row.Name -cnotmatch '\Apc-out-[A-Za-z0-9._-]+\z' -or $targetRef.StartsWith('refs/relay2-deleted/', [StringComparison]::Ordinal)) {
        throw "refusing to trim protected ref: $targetRef"
      }
      # Only if the local ref is still at the commit GitHub showed: a relay that moved it since keeps it.
      $null = Read-CleanupGit @('--git-dir',$relayMirror,'update-ref','-d',$targetRef,$row.Sha)
      if ($gitExit -eq 0) { $dropped++ } else { Log "$label kept $($row.Name): it moved during the trim" }
    }
    Log "$label dropped $dropped local branches (each still on GitHub at the same commit)"
    # Reflogs never expire and earlier unreachable objects are in the kept pack, so prune=now removes only what the dropped
    # branches alone reached. One pack thread, as the nightly GC.
    $budget = [int](Get-PcFacts).janitor.mirrorGcRamGb
    $seconds = 3600
    if ($test -and $env:PC_TEST_RELAY_GC_SECONDS -match '\A[0-9]{1,5}\z') { $seconds = [int]$env:PC_TEST_RELAY_GC_SECONDS }
    $tempBefore = @(Get-MirrorTempPacks $relayMirror | ForEach-Object Name)
    $words = @('-c','pack.windowMemory=512m','-c','pack.threads=1','--git-dir',$relayMirror,'-c','gc.autoDetach=false',
      '-c','gc.reflogExpire=never','-c','gc.reflogExpireUnreachable=never','-c','gc.cruftPacks=false','gc','--prune=now')
    $result = $null
    try { $result = Invoke-BoundedMirrorGit $words $seconds $compactLabel -NativeGit -MemoryLimitBytes ([UInt64]([Math]::Max(1, $budget)) * 1GB) }
    finally { if (-not $result -or $result.Code -ne 0) { $null = Remove-FailedGitTempPacks $relayMirror $tempBefore 'gc' } }
    if ($result.Code -ne 0) { throw "git gc exit $($result.Code), compaction stays pending: $(($result.Lines | Select-Object -Last 3) -join ' ')" }
    [IO.File]::Delete($pendingFile)
    $after = (Measure-RelayPacks $relayMirror).Bytes
    Log ("$compactLabel done: {0:N1} GB of packs before, {1:N1} GB after" -f ($before / 1GB), ($after / 1GB))
  } finally { if ($lock) { $lock.Dispose() } }
}
