# Issue 2681 (R522): prune old board/pc-out-* branches from the main repo only when their content is saved.
# Pin branches are never eligible, including in a dry list written by an older script.
#   prune_relay_branches.ps1            dry run (the default): writes the list it would delete, deletes nothing
#   prune_relay_branches.ps1 audit      compares live GitHub tips, prints results only
#   prune_relay_branches.ps1 audit-cached   compares local mirrors only, never gives permission to delete
#   prune_relay_branches.ps1 live       deletes only branches in the newest dry-run list that are still at the commit the
#                                       list names AND still pass every keep rule below, checked again now; asks Ryan
#                                       to type YES first
# A branch is KEPT when any of these holds:
#   1. it is named in voidsworn_test\prune\keep.txt (one branch per line; the Board writes the queued pins there);
#   2. a queued job names it (any file directly in a voidsworn_test\queue* folder);
#   3. its newest commit is under 3 days old;
#   4. an open pull request uses it;
#   5. board/pc-out-<job> while voidsworn_test\<job> still holds a checkout (repo folder, or a checkouts.txt entry that
#      still exists) or an attempt there names the branch in relay_branch.txt, relay_receipt.txt or relay_found.txt with a checkout left,
#      because the job's cleanup proves its relay from that branch before it frees the disk.
#   6. its tip is not reachable from main and its tracked paths, modes and object IDs are not all proven on the private relay.
# It deletes branches on GitHub only, never a file on this PC. Every run is logged in voidsworn_test\prune\.
param([string]$Mode = '')
$ErrorActionPreference = 'Stop'
$env:GIT_TERMINAL_PROMPT = '0'
$test = [bool]$env:PC_TEST_HELPER
if ($test) { $vt = $env:PC_TEST_HELPER_VT } else { $vt = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' }
$vt = [IO.Path]::GetFullPath($vt).TrimEnd('\', '/')
$source = 'https://github.com/rcbailey12/voidsworn'
$relaySource = 'https://github.com/rcbailey12/voidsworn-relay'
if ($test) {
  $source = $env:PC_TEST_SOURCE
  $relaySource = $env:PC_TEST_RELAY_SOURCE
  if (-not $source -or -not $relaySource) { throw 'test requires both Git sources' }
}
$mirror = Join-Path $vt 'repo-mirror.git'
$relayMirror = Join-Path $vt 'relay-mirror.git'
$unix = $PSVersionTable.Platform -eq 'Unix'
$gitExe = 'git.exe'; if ($unix) { $gitExe = @(Get-Command git -CommandType Application)[0].Source }
. (Join-Path $PSScriptRoot 'runner_common.ps1') publication-library
Set-PCGitNonInteractive
$net = @(PCGitNetworkOptions)
$days = 3
function Run-Git {
  Invoke-CheckedPCGit $gitExe ($net + $args)
}
. (Join-Path $PSScriptRoot 'relay_branch_proof.ps1')
if ($Mode -and $Mode -notin @('live', 'audit', 'audit-cached')) { throw "unknown mode: $Mode" }
$legacyPattern = 'refs/heads/board/pc-out-*'
$legacyName = 'board/pc-out-[A-Za-z0-9._-]+'
$relayPattern = 'refs/heads/pc-out-*'

# Decide each branch from the PC's state now. The dry run writes this; the live run decides again after Ryan types YES,
# refreshes the whole decision every 25 deletes, and rereads keep.txt and the queues just before each delete.
function Get-LocalKeep {
  # keep.txt lines and branches a queued job names: cheap file reads, so the live run rereads them before every delete.
  $keep = @{}
  $keepFile = Join-Path $home1657 'keep.txt'
  if (Test-Path -LiteralPath $keepFile) { foreach ($l in [IO.File]::ReadAllLines($keepFile)) { $t = $l.Trim(); if ($t) { $keep[$t] = 'in keep.txt' } } }
  foreach ($q in @(Get-ChildItem -LiteralPath $vt -Directory -Filter 'queue*' -ErrorAction SilentlyContinue)) {
    foreach ($f in @(Get-ChildItem -LiteralPath $q.FullName -File -ErrorAction SilentlyContinue)) {
      if ($f.Length -gt 1MB) { continue }
      foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), 'board/(?:pc-out|pin)-[A-Za-z0-9._-]+')) { if (-not $keep[$m.Value]) { $keep[$m.Value] = "named by queued job $($q.Name)\$($f.Name)" } }
    }
  }
  return $keep
}
function Get-JobEvidence {
  function Test-HasCheckout($dir) {
    if (Test-Path -LiteralPath (Join-Path $dir 'repo')) { return $true }
    $ck = Join-Path $dir 'checkouts.txt'
    if (Test-Path -LiteralPath $ck -PathType Leaf) {
      foreach ($l in [IO.File]::ReadAllLines($ck)) { if ($l -match '\A([A-Za-z0-9_-]{1,40}) [0-9a-f]{40}\z' -and (Test-Path -LiteralPath (Join-Path $dir $Matches[1]))) { return $true } }
    }
    return $false
  }
  $busy = @{}
  $locations = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($job in @(Get-ChildItem -LiteralPath $vt -Directory -ErrorAction SilentlyContinue)) {
    if ($job.Name -like 'queue*' -or $job.Name -like '*.git' -or $job.Name -eq 'prune') { continue }
    foreach ($a in @($job; Get-ChildItem -LiteralPath $job.FullName -Directory -ErrorAction SilentlyContinue)) {
      $held = Test-HasCheckout $a.FullName
      if ($held) { $busy["board/pc-out-$($job.Name)"] = "job folder $($job.FullName) still holds a checkout" }
      $old = @(); $copies = @()
      foreach ($n in @('relay_branch.txt', 'relay_receipt.txt', 'relay_found.txt')) {
        $f = Join-Path $a.FullName $n
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { continue }
        $line = [string](Get-Content -LiteralPath $f -TotalCount 1)
        if ($held -and $line -cmatch "\A($legacyName) ") { $busy[$Matches[1]] = "attempt $($a.FullName) still holds a checkout" }
        if ($line -cnotmatch '\A(board|relay)/(pc-out-[A-Za-z0-9._-]+) ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)\s*\z' -or
            $Matches[3] -match '(?:\A|/)\.{1,2}(?:/|\z)') { continue }
        $place = @{ Name = $Matches[2]; Path = $Matches[3] }
        if ($Matches[1] -ceq 'board') { $old += $place } else { $copies += $place }
      }
      if (-not $copies.Count) { continue }
      # A private receipt alone can locate a renamed copy of this job's out folder. An
      # older marker in the same attempt can name a different legacy branch or path.
      if (-not $old.Count -and $a.Name -cmatch '\Aout(?:_[A-Za-z0-9._-]+)?\z') {
        $old += @{ Name = "pc-out-$($job.Name)"; Path = $a.Name }
      }
      foreach ($from in $old) {
        $key = "board/$($from.Name)"
        foreach ($to in $copies) { $locations[$key] += @(@{ Name = $to.Name; From = $from.Path; To = $to.Path }) }
      }
    }
  }
  return @{ Busy = $busy; Locations = $locations }
}

function Get-ProofInputs($mainTip, $cached) {
  $relayError = ''
  try { $relayTips = Read-BranchTips $relaySource $(if ($cached) { $relayMirror }) @($relayPattern) }
  catch { $relayError = "live relay unavailable: $($_.Exception.Message)" }
  $merged = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $mergeDetail = 'main tip unavailable'
  if ($mainTip) {
    try {
      foreach ($row in @(Run-Git --no-replace-objects --git-dir $mirror for-each-ref "--merged=$mainTip" '--format=%(refname:lstrip=2) %(objectname)' $legacyPattern)) {
        if ($row -cmatch "\A($legacyName) ([0-9a-f]{40})\z") { $merged[$Matches[1]] = $Matches[2] }
      }
      $mergeDetail = "exact tip not shown reachable from main at $mainTip"
    } catch { $mergeDetail = "cannot verify ancestry to main at ${mainTip}: $($_.Exception.Message)" }
  }
  return @{ RelayTips = $relayTips; RelayError = $relayError; MainTip = $mainTip; Merged = $merged; MergeDetail = $mergeDetail }
}

function Read-ProofTree($repo, $tip) {
  $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($row in @(Run-Git --no-replace-objects --git-dir $repo -c core.quotePath=true ls-tree -r --full-tree $tip)) {
    if ($row -cnotmatch '\A([0-7]+ (?:blob|commit) [0-9a-f]{40})\t(.+)\z') { throw "unexpected Git tree row: $row" }
    # Drop Git's outer quotes only. The encoded path preserves case and unusual bytes.
    $path = $Matches[2]
    if ($path.StartsWith('"')) { $path = $path.Substring(1, $path.Length - 2) }
    $files.Add($path, $Matches[1])
  }
  return ,$files
}

function Get-PruneProof($name, $sha, $inputs, $locations) {
  if ($inputs.Merged[$name] -ceq $sha) {
    return @{ State = 'covered'; Detail = "tip is reachable from main at $($inputs.MainTip)"; Ref = 'main'; Tip = $inputs.MainTip; OnMain = $true }
  }
  if ($inputs.RelayError) {
    return @{ State = 'unverified'; Detail = "$($inputs.RelayError); $($inputs.MergeDetail)" }
  }
  $proof = Get-RelayProof $name $sha $inputs.RelayTips $mirror $relayMirror
  if ($proof.State -eq 'covered') { $proof.Ref = $name.Substring('board/'.Length); return $proof }
  $receiptNotes = @()
  $original = $null
  foreach ($place in $locations[$name]) {
    $target = $inputs.RelayTips[$place.Name]
    if (-not $target) { $receiptNotes += "receipt names $($place.Name), absent on relay"; continue }
    $from = $place.From + '/'
    $to = $place.To + '/'
    try {
      if (-not $original) { $original = Read-ProofTree $mirror $sha }
      $copy = Read-ProofTree $relayMirror $target
      $destinations = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      $moved = 0
      $missing = @(foreach ($file in $original.Keys) {
        $path = $file
        if ($file.StartsWith($from, [StringComparison]::Ordinal)) { $path = $to + $file.Substring($from.Length); $moved++ }
        if (-not $destinations.Add($path)) { "multiple legacy paths map to $path" }
        elseif ($copy[$path] -cne $original[$file]) { "missing or changed $file (checked $path)" }
      })
      if ($moved -and -not $missing.Count) {
        return @{ State = 'covered'; Detail = "all tip paths, modes and object IDs on $($place.Name) at $target (receipt maps $from to $to)"; Ref = $place.Name; Tip = $target }
      }
      $receiptNotes += if ($moved) { "receipt $($place.Name): $($missing.Count) missing or changed paths (e.g. $($missing[0]))" }
                       else { "receipt $($place.Name): no legacy paths under $from" }
    } catch { $receiptNotes += "receipt $($place.Name): cannot read the advertised trees: $($_.Exception.Message)" }
  }
  $proof.Detail = (@($proof.Detail) + $receiptNotes + $inputs.MergeDetail) -join '; '
  return $proof
}

if ($Mode -in @('audit','audit-cached')) {
  $cached = $Mode -eq 'audit-cached'
  $tips = Read-BranchTips $source $(if ($cached) { $mirror }) @($legacyPattern, 'refs/heads/main')
  $inputs = Get-ProofInputs $tips['main'] $cached
  $jobs = Get-JobEvidence
  $names = @($tips.Keys | Where-Object { $_ -cmatch "\A$legacyName\z" } | Sort-Object)
  Write-Output "$(if ($cached) { 'CACHE ONLY (not live proof)' } else { 'LIVE TIPS' }): $($names.Count) legacy branches, $($inputs.RelayTips.Count) relay branches"
  foreach ($name in $names) { Write-RelayProof $name $tips[$name] (Get-PruneProof $name $tips[$name] $inputs $jobs.Locations) }
  exit 0
}
$live = $Mode -eq 'live'
$home1657 = Join-Path $vt 'prune'
if (-not (Test-Path -LiteralPath $home1657)) { $null = New-Item -ItemType Directory -Path $home1657 }
$stamp = [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss')
$log = Join-Path $home1657 "prune_$(if ($live) { 'live' } else { 'dry' })_$stamp.log"
function Say($t) { Write-Output $t; Add-Content -LiteralPath $log -Value $t }

function Get-Decision {
  $remote = Read-BranchTips $source $null @($legacyPattern, 'refs/heads/main')
  $keep = Get-LocalKeep
  $openHeads = @{}
  $gh = Get-Command gh -ErrorAction SilentlyContinue
  if ($gh -and -not $test) {
    $ErrorActionPreference = 'Continue'
    $heads = & $gh.Source api --paginate 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100' --jq '.[].head.ref' 2>$null
    $ghOk = $LASTEXITCODE -eq 0; $ErrorActionPreference = 'Stop'
    if (-not $ghOk) { throw 'gh could not list open pull requests: nothing decided (sign in with gh auth login)' }
    foreach ($h in @($heads)) { $openHeads["$h".Trim()] = 1 }
  } elseif (-not $test) { throw 'gh is not installed: nothing decided' }
  if ($test -and $env:PC_TEST_OPEN_HEADS) { foreach ($h in $env:PC_TEST_OPEN_HEADS.Split(',')) { $openHeads[$h] = 1 } }
  # A branch the shared repo mirror lacks at its advertised tip is kept.
  $dates = @{}
  if (Test-Path -LiteralPath (Join-Path $mirror 'HEAD')) {
    foreach ($l in @(Run-Git --git-dir $mirror for-each-ref '--format=%(refname:lstrip=2) %(objectname) %(committerdate:unix)' $legacyPattern)) {
      if ("$l" -cmatch "\A($legacyName) ([0-9a-f]{40}) ([0-9]+)\z") { $dates[$Matches[1]] = @{ Sha = $Matches[2]; At = [long]$Matches[3] } }
    }
  }
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $jobs = Get-JobEvidence
  $inputs = Get-ProofInputs $remote['main'] $false
  $prune = @(); $why = @{}
  $proofs = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($name in ($remote.Keys | Sort-Object)) {
    if ($name -cnotmatch "\A$legacyName\z" -or ($live -and -not $liveNames.Contains($name))) { continue }
    $sha = $remote[$name]
    $proofs[$name] = Get-PruneProof $name $sha $inputs $jobs.Locations
    if (-not $live) { Write-RelayProof $name $sha $proofs[$name] | Add-Content -LiteralPath $log }
    if ($keep[$name]) { $why[$name] = $keep[$name]; continue }
    if ($openHeads[$name]) { $why[$name] = 'an open pull request uses it'; continue }
    if ($jobs.Busy[$name]) { $why[$name] = $jobs.Busy[$name]; continue }
    $d = $dates[$name]
    if (-not $d -or $d.Sha -ne $sha) { $why[$name] = 'not in the PC repo mirror at this commit (age unknown)'; continue }
    if ($now - $d.At -lt $days * 86400) { $why[$name] = "newer than $days days"; continue }
    if ($proofs[$name].State -ne 'covered') {
      $why[$name] = "content not proven: $($proofs[$name].Detail)"; continue
    }
    $prune += "$name $sha"
  }
  return @{ Prune = $prune; Why = $why; Proofs = $proofs; Remote = $remote }
}


if ($live) {
  $lists = @(Get-ChildItem -LiteralPath $home1657 -Filter 'prune_list_*.txt' | Sort-Object Name)
  if (-not $lists.Count) { throw 'no dry-run list yet: run PRUNE_RELAY_BRANCHES_DRY.bat first' }
  $list = $lists[-1]
  $lines = [IO.File]::ReadAllLines($list.FullName)
  foreach ($l in $lines) {
    if ($l -match '\A(board/pin-\S*)(?:\s|\z)') { Say "refused (pin branches are never eligible): $($Matches[1])" }
  }
  $rows = @(foreach ($l in $lines) {
    if ($l -cmatch "\A($legacyName) ([0-9a-f]{40})\z") { @{ Name = $Matches[1]; Sha = $Matches[2] } }
  })
  $liveNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($r in $rows) { $null = $liveNames.Add($r.Name) }
  Say "list: $($list.Name), $($rows.Count) branch(es)"
  if (-not $rows.Count) { Say 'nothing to delete'; exit 0 }
  if (-not $test) {
    $answer = Read-Host "Recheck and delete up to $($rows.Count) listed pc-out branches? Type YES to go ahead"
    if ($answer -cne 'YES') { Say 'not confirmed: nothing deleted'; exit 1 }
  }
  # test only: the Board adds a keep line while the prompt waits
  if ($test -and $env:PC_TEST_AT_PROMPT) { Add-Content -LiteralPath (Join-Path $home1657 'keep.txt') -Value $env:PC_TEST_AT_PROMPT }
  # every protection again, decided only now, after YES (Artoo on PR 1672): a keep.txt line, a queued job, an open PR or a
  # checkout added since the dry run, or while the prompt waited, keeps the branch even though its commit did not move
  $done = 0; $kept = 0; $n = 0
  foreach ($r in $rows) {
    if ($n % 25 -eq 0) { $fresh = Get-Decision }
    $n++
    if ($fresh.Remote[$r.Name] -cne $r.Sha) { Say "kept (moved or already gone since the dry run): $($r.Name)"; $kept++; continue }
    if ($fresh.Why[$r.Name]) { Say "kept (now protected: $($fresh.Why[$r.Name])): $($r.Name)"; $kept++; continue }
    $proof = $fresh.Proofs[$r.Name]
    if ($r.Name -cnotmatch "\A$legacyName\z" -or $fresh.Prune -cnotcontains "$($r.Name) $($r.Sha)" -or
        $proof.State -ne 'covered' -or -not $proof.Ref -or -not $proof.Tip) {
      Say "kept (no fresh proof): $($r.Name)"; $kept++; continue
    }
    $proofSource = if ($proof.OnMain) { $source } else { $relaySource }
    try { $proofNow = Read-BranchTips $proofSource $null @("refs/heads/$($proof.Ref)") }
    catch { Say "kept (cannot recheck proof head $($proof.Ref)): $($r.Name)"; $kept++; continue }
    if ($proofNow[$proof.Ref] -cne $proof.Tip) {
      Say "kept (proof head $($proof.Ref) moved or is gone): $($r.Name)"; $kept++; continue
    }
    $local = Get-LocalKeep
    if ($local[$r.Name]) { Say "kept (now protected: $($local[$r.Name])): $($r.Name)"; $kept++; continue }
    # only if GitHub still has it at the listed commit (a lease, so a branch a job pushed again since stays)
    $ErrorActionPreference = 'Continue'
    $o = & $gitExe @net push -q "--force-with-lease=refs/heads/$($r.Name):$($r.Sha)" $source ":refs/heads/$($r.Name)" 2>&1 | ForEach-Object { "$_" }
    $ok = $LASTEXITCODE -eq 0; $ErrorActionPreference = 'Stop'
    if ($ok) { $done++; Add-Content -LiteralPath $log -Value "deleted $($r.Name) $($r.Sha) ($($proof.Detail))" } else { $kept++; Say "kept (GitHub refused: $($o -join ' ')): $($r.Name)" }
  }
  Say "deleted $done branch(es), kept $kept; the list and this log are in $home1657"
  exit 0
}

$decision = Get-Decision; $prune = $decision.Prune; $why = $decision.Why
$listFile = Join-Path $home1657 "prune_list_$stamp.txt"
[IO.File]::WriteAllLines($listFile, [string[]]$prune)
foreach ($k in ($why.Keys | Sort-Object)) { Add-Content -LiteralPath $log -Value "keep $k ($($why[$k]))" }
foreach ($p in $prune) { Add-Content -LiteralPath $log -Value "would delete $p" }
Say ("dry run: would delete {0} branch(es), keep {1}. Nothing was deleted." -f $prune.Count, $why.Count)
Say "list: $listFile"
Say "log: $log"
