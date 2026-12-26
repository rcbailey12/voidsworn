# Ryan, Dec 7 2026: rcbailey12/voidsworn-relay hit GitHub's size quota at about 117 GiB (123,045,475 KB) after about three
# weeks of PC relays, so every relay now goes to rcbailey12/voidsworn-relay-2 and the old one is left as it is. This
# step keeps voidsworn-relay-2 from filling the same way (his original relay plan, R410: "a disposable private relay repo
# ... wiped monthly"):
#   1. Every janitor run logs voidsworn-relay-2's size on GitHub and warns from $relay2WarnGb GB, louder from
#      $relay2UrgentGb GB, well before the size that stopped the old repo.
#   2. Nightly, live and dry janitor runs plan which pc-out-* branches on voidsworn-relay-2 can go from GitHub's own
#      branch list (Read-OriginRelayRefs -Second) plus a blobless relay2-proof.git tip cache for branches already trimmed
#      from the PC's relay2-mirror.git (issue 3397). A branch goes only when ALL of these hold, checked again just before
#      its delete:
#        - if relay2-mirror.git still holds refs/heads/<name>, it is at the same commit GitHub shows; otherwise its
#          commit date comes from the blobless relay2-proof.git cache (unreadable commit dates fail closed);
#        - that commit is at least $relay2KeepDays days old;
#        - its name carries one issue number (3 to 5 digits, e.g. pc-out-look3019r8, pc-out-codex-c-2533) and GitHub says
#          that issue is closed (merged or finished; Ryan-pending picks stay open, so they stay);
#        - no open pull request names that issue (#N, issue N or issue-N in its title, body or branch);
#        - voidsworn_test\relay2_keep.txt does not list it (one branch per line, # for notes; the Board adds anything
#          Ryan still has to see), and no file in a voidsworn_test\queue* folder or its running\ folder names it.
#      A name with no issue number (board_logs, look-bench-runs, manifest-<date>) and any failed GitHub lookup keep it.
#   3. Just before each delete the keep file, the queues, the issue's state and the open pull requests are read again
#      (Artoo on PR 3196: an issue reopened or a new PR naming it since the plan keeps the branch). The delete is a GitHub
#      push with a lease on that exact commit (a branch pushed again since stays), like prune_relay_branches.ps1.
#   4. The PC keeps a named recovery copy: the mirror's branch is saved at refs/relay2-deleted/<name> (fetched from GitHub
#      first if a local mirror trim already dropped it). An existing recovery ref is never moved to another sha: if
#      refs/relay2-deleted/<name> already holds a different sha, it stays untouched and the new copy is written under
#      refs/relay2-deleted/<name>@<short sha> (8-char short sha, atomic create-only); if the new copy cannot be written
#      (e.g. collision), the collision is logged and the GitHub branch is not deleted. Before the GitHub delete push, if
#      relay2-mirror.git\relay2_deleted_times.tsv already has a receipt line for that exact recovery ref (reused at the
#      same sha or any stale line), the janitor removes it under the mirror writer lock and reads the file back to verify
#      it is gone; if removal or read-back verification fails, the GitHub delete is skipped and the ref is kept out of
#      same-run expiry. Only a confirmed successful GitHub delete (push exit 0) writes the new deletion UTC ISO time and
#      sha atomically to relay2_deleted_times.tsv (starting the 30-day clock). If the GitHub delete push exits nonzero,
#      the janitor checks GitHub with ls-remote for refs/heads/<name> and rolls back a newly created recovery ref only
#      when GitHub confirms the branch still exists at that exact sha; otherwise the recovery ref (whether created this
#      run or reused at the same sha) stays pinned with no expiry receipt and in the per-run protected set as a second
#      guard, and is logged as unconfirmed. Restore either
#      form with git --git-dir relay2-mirror.git push origin refs/relay2-deleted/<name>:refs/heads/<name> or
#      git --git-dir relay2-mirror.git push origin refs/relay2-deleted/<name>@<short sha>:refs/heads/<name>.
#      The PC's own result folders are never touched here: a folder whose relay was deleted simply stays on the PC.
#   5. Recovery refs under refs/relay2-deleted/* (both <name> and <name>@<short sha>) expire $relay2RecoveryExpireDays days
#      after their own recorded deletion time in relay2_deleted_times.tsv (never on commit date or file time), only when
#      relay2_prune_on.txt is on. A recovery ref with a missing, unparseable or sha-mismatched deletion time is never
#      expired and is reported as "no deletion time, kept". Every dropped recovery ref is named in the log.
# Until the Board writes voidsworn_test\relay2_prune_on.txt after Ryan's yes, every run only previews ("would delete" and
# "would expire") and leaves both GitHub branches and recovery refs untouched.
$relay2KeepDays = 14
$relay2RecoveryExpireDays = 30
$relay2WarnGb = 40
$relay2UrgentGb = 80
$relay2PruneSwitch = 'relay2_prune_on.txt'
$relay2KeepFile = 'relay2_keep.txt'
$relay2DeletedTimesFile = 'relay2_deleted_times.tsv'
$relay2Repo = 'rcbailey12/voidsworn-relay-2'
$relay2ZeroSha = '0' * 40
function Get-Relay2Now($fallbackNow) {
  if ($test -and $env:PC_TEST_NOW) {
    return [DateTimeOffset]::Parse($env:PC_TEST_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).UtcDateTime
  }
  if ($null -ne $fallbackNow) { return ([DateTime]$fallbackNow).ToUniversalTime() }
  if ($test -and $env:PC_TEST_JANITOR_NOW) {
    return [DateTimeOffset]::Parse($env:PC_TEST_JANITOR_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).UtcDateTime
  }
  return [DateTime]::UtcNow
}
function Test-Relay2PlainFile($path) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $true }
  return ($item -is [IO.FileInfo] -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))
}
function ConvertFrom-Relay2DeletedTime([string]$text) {
  if ([string]::IsNullOrWhiteSpace($text)) { return $null }
  $t = $text.Trim()
  if ($t -cnotmatch '\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,7})?(?:Z|[+-]\d{2}:\d{2})\z') { return $null }
  $dto = [DateTimeOffset]::MinValue
  if (-not [DateTimeOffset]::TryParse($t, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind, [ref]$dto)) { return $null }
  return $dto.UtcDateTime
}
function Read-Relay2DeletedTimes($relay2Mirror) {
  $path = Join-Path $relay2Mirror $relay2DeletedTimesFile
  if (-not (Test-Relay2PlainFile $path)) { throw "$relay2DeletedTimesFile is not a plain file" }
  $map = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return ,$map }
  foreach ($line in [IO.File]::ReadAllLines($path)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    $parts = $line -split "`t"
    if ($parts.Count -lt 1 -or $parts[0] -cnotmatch '\Arefs/relay2-deleted/[^\s]+\z') { continue }
    $ref = $parts[0]
    if ($parts.Count -eq 3 -and $parts[2] -cmatch '\A[0-9a-f]{40}\z') {
      $parsed = ConvertFrom-Relay2DeletedTime $parts[1]
      if ($null -ne $parsed) {
        $map[$ref] = @{ Valid = $true; DeletedUtc = $parsed; RawTime = $parts[1].Trim(); Sha = $parts[2] }
      } else {
        $map[$ref] = @{ Valid = $false; Reason = 'unparseable time' }
      }
    } else {
      $map[$ref] = @{ Valid = $false; Reason = 'malformed row' }
    }
  }
  return ,$map
}
function Write-Relay2DeletedTimes($relay2Mirror, [string[]]$lines) {
  $path = Join-Path $relay2Mirror $relay2DeletedTimesFile
  if (-not (Test-Relay2PlainFile $path)) { throw "$relay2DeletedTimesFile is not a plain file" }
  $tmp = Join-Path $relay2Mirror ($relay2DeletedTimesFile + '.' + [guid]::NewGuid().ToString('N') + '.tmp')
  try {
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllLines($tmp, [string[]]$lines, $utf8NoBom)
    if ((Test-Path -LiteralPath $path -PathType Leaf)) {
      [IO.File]::Replace($tmp, $path, [NullString]::Value)
    } else {
      [IO.File]::Move($tmp, $path)
    }
  } finally {
    if ((Test-Path -LiteralPath $tmp -PathType Leaf)) {
      try { [IO.File]::Delete($tmp) } catch {}
    }
  }
}
function Add-Relay2DeletedTime($relay2Mirror, [string]$ref, [DateTime]$deletedUtc, [string]$sha) {
  $path = Join-Path $relay2Mirror $relay2DeletedTimesFile
  if (-not (Test-Relay2PlainFile $path)) { throw "$relay2DeletedTimesFile is not a plain file" }
  $out = [Collections.Generic.List[string]]::new()
  if ((Test-Path -LiteralPath $path -PathType Leaf)) {
    foreach ($line in [IO.File]::ReadAllLines($path)) {
      if ([string]::IsNullOrWhiteSpace($line)) { continue }
      $parts = $line -split "`t"
      if ($parts.Count -ge 1 -and $parts[0] -ceq $ref) { continue }
      $out.Add($line)
    }
  }
  $out.Add(("{0}`t{1}`t{2}" -f $ref, $deletedUtc.ToUniversalTime().ToString('o'), $sha))
  Write-Relay2DeletedTimes $relay2Mirror $out.ToArray()
}
function Remove-Relay2DeletedTimes($relay2Mirror, $removed) {
  $path = Join-Path $relay2Mirror $relay2DeletedTimesFile
  if (-not (Test-Relay2PlainFile $path)) { throw "$relay2DeletedTimesFile is not a plain file" }
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
  $out = [Collections.Generic.List[string]]::new()
  foreach ($line in [IO.File]::ReadAllLines($path)) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    $parts = $line -split "`t"
    if ($parts.Count -ge 1 -and $removed.ContainsKey($parts[0])) {
      $wantSha = $removed[$parts[0]]
      if ([string]::IsNullOrEmpty($wantSha) -or ($parts.Count -eq 3 -and $parts[2] -ceq $wantSha)) { continue }
    }
    $out.Add($line)
  }
  Write-Relay2DeletedTimes $relay2Mirror $out.ToArray()
}
function Clear-Relay2DeletedTimeBeforeDelete($relay2Mirror, [string]$recoveryRef) {
  try {
    $existingTimes = Read-Relay2DeletedTimes $relay2Mirror
    if (-not $existingTimes.ContainsKey($recoveryRef)) {
      return [pscustomobject]@{ Ok = $true; Cleared = $false; Reason = '' }
    }
    $toRemove = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $toRemove[$recoveryRef] = ''
    Remove-Relay2DeletedTimes $relay2Mirror $toRemove
    $afterTimes = Read-Relay2DeletedTimes $relay2Mirror
    if ($afterTimes.ContainsKey($recoveryRef)) {
      return [pscustomobject]@{ Ok = $false; Cleared = $false; Reason = "old receipt still present in $relay2DeletedTimesFile" }
    }
    return [pscustomobject]@{ Ok = $true; Cleared = $true; Reason = '' }
  } catch {
    return [pscustomobject]@{ Ok = $false; Cleared = $false; Reason = $_.Exception.Message }
  }
}
function Invoke-Relay2Gh([string[]]$words) {
  # gh api for voidsworn-relay-2 and the main repo's issues and pulls. Throws on any failure.
  $exe = 'gh'
  if ($test) { if (-not $env:PC_TEST_GH) { throw 'test has no fake gh' }; $exe = $env:PC_TEST_GH }
  $command = Get-Command $exe -ErrorAction SilentlyContinue
  if (-not $command -and -not $test) {
    foreach ($candidate in @((Join-Path "$env:ProgramFiles" 'GitHub CLI/gh.exe'), (Join-Path "$env:LOCALAPPDATA" 'Programs/GitHub CLI/gh.exe'))) {
      if ((Test-Path -LiteralPath $candidate -PathType Leaf)) { $command = Get-Command $candidate -ErrorAction SilentlyContinue; if ($command) { break } }
    }
  }
  if (-not $command) { throw 'GitHub CLI gh is missing' }
  if ($command.CommandType -eq 'Application') { $exe = $command.Source }
  $ea = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $lines = @(& $exe api @words 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE
  } finally { $ErrorActionPreference = $ea }
  if ($code -ne 0) { throw "gh api $($words -join ' ') failed (exit $code): $(($lines | Select-Object -First 3) -join ' ')" }
  return (($lines -join "`n") | ConvertFrom-Json)
}
function Write-Relay2Size {
  # Logged every run. A failed read is logged, never thrown.
  try {
    $kb = [long](Invoke-Relay2Gh @("repos/$relay2Repo")).size
    $gb = $kb * 1KB / 1GB
    $line = "relay repo size: voidsworn-relay-2 is {0:N1} GB on GitHub (warns from $relay2WarnGb GB; the old relay was refused at about 117 GB)" -f $gb
    if ($gb -ge $relay2UrgentGb) { Log "URGENT WARNING: $line. Tell the Board now: prune or start another relay repo." }
    elseif ($gb -ge $relay2WarnGb) { Log "WARNING: $line. The Board should check the relay retention (relay2_prune_on.txt)." }
    else { Log $line }
  } catch { Log "relay repo size unavailable: $($_.Exception.Message)" }
}
function Get-Relay2IssueOf([string]$name) {
  # The one issue number in a pc-out branch name, or '' when there is none or more than one.
  $hits = @([regex]::Matches($name, '(?<![0-9])[1-9][0-9]{2,4}(?![0-9])') | ForEach-Object { $_.Value } | Select-Object -Unique)
  if ($hits.Count -eq 1) { return $hits[0] }
  return ''
}
function Get-Relay2Named($vt) {
  # Branch names the Board keeps or a queued or running job names.
  $named = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $keep = Join-Path $vt $relay2KeepFile
  if ((Test-Path -LiteralPath $keep -PathType Leaf)) {
    foreach ($line in [IO.File]::ReadAllLines($keep)) {
      $t = ($line -replace '#.*\z', '').Trim()
      if ($t.StartsWith('relay2/')) { $t = $t.Substring(7) }
      if ($t -cmatch '\A(?:pc-out-[A-Za-z0-9._-]+|relay-staging-[0-9a-f]{32})\z' -and -not $named.ContainsKey($t)) { $named[$t] = "in $relay2KeepFile" }
    }
  }
  foreach ($queue in @((Get-Item -LiteralPath $vt -Force).EnumerateDirectories('queue*'))) {
    if ($queue.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $dirs = @($queue) + @(Get-Item -LiteralPath (Join-Path $queue.FullName 'running') -Force -ErrorAction SilentlyContinue | Where-Object { $_ -is [IO.DirectoryInfo] -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    foreach ($dir in $dirs) {
      foreach ($file in @($dir.EnumerateFiles())) {
        if ($file.Length -gt 1MB) { continue }
        try { $text = [IO.File]::ReadAllText($file.FullName) } catch { continue }
        foreach ($m in [regex]::Matches($text, 'pc-out-[A-Za-z0-9._-]+|relay-staging-[0-9a-f]{32}')) {
          if (-not $named.ContainsKey($m.Value)) { $named[$m.Value] = 'named by a queued or running job' }
        }
      }
    }
  }
  return ,$named
}
function Get-Relay2OpenPrIssues {
  # Issue numbers that open pull requests on the main repo name. Throws when GitHub cannot say.
  $set = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $pages = Invoke-Relay2Gh @('--method', 'GET', 'repos/rcbailey12/voidsworn/pulls?state=open&per_page=100', '--paginate', '--slurp')
  foreach ($page in @($pages)) {
    foreach ($pr in @($page)) {
      $text = "$($pr.title)`n$($pr.body)`n$($pr.head.ref)"
      foreach ($m in [regex]::Matches($text, '(?i)(?:#|\bissue[ -]?#?)([1-9][0-9]{2,4})(?![0-9])')) { $null = $set.Add($m.Groups[1].Value) }
    }
  }
  return ,$set
}
function Get-Relay2Plan($vt, $relay2Mirror, $origin, $now, $dryRun = $true) {
  $plan = [pscustomobject]@{ Drop = [Collections.Generic.List[object]]::new(); Kept = @{}; Total = 0 }
  $named = Get-Relay2Named $vt
  $cutoff = [DateTimeOffset]::new($now).AddDays(-$relay2KeepDays).ToUnixTimeSeconds()
  $local = @{}
  $localRows = @(Read-CleanupGit @('--git-dir',$relay2Mirror,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/heads/pc-out-*'))
  if ($gitExit -ne 0) { throw 'relay-2 mirror branches could not be read' }
  foreach ($row in $localRows) {
    if ($row -cmatch '\A([0-9a-f]{40}) ([0-9]+) refs/heads/(.+)\z') { $local[$Matches[3]] = @{ Sha = $Matches[1]; Time = [long]$Matches[2] } }
  }
  # Issue 3397: branches already trimmed from relay2-mirror.git still exist on GitHub; read their commit dates from the
  # blobless relay2-proof.git cache so local trims never hide branches older than $relay2KeepDays days from retention.
  $missingTips = [Collections.Generic.List[string]]::new()
  foreach ($ref in @($origin.Keys | Sort-Object)) {
    $name = $ref.Substring('refs/heads/'.Length); $sha = $origin[$ref]
    if (-not $local[$name]) { $missingTips.Add($sha) }
  }
  $remoteTimes = @{}; $remoteTimeError = ''
  if ($missingTips.Count) {
    try { $remoteTimes = Read-Relay2GitHubCommitTimes $relay2Mirror @($missingTips | Select-Object -Unique) $dryRun }
    catch { $remoteTimeError = $_.Exception.Message }
  }
  $openPrs = $null; $prError = ''
  $issueState = @{}
  foreach ($ref in @($origin.Keys | Sort-Object)) {
    $name = $ref.Substring('refs/heads/'.Length); $sha = $origin[$ref]
    $plan.Total++
    $l = $local[$name]
    $issue = Get-Relay2IssueOf $name
    $commitTime = $null
    $kind = ''
    if ($l) {
      if ($l.Sha -cne $sha) { $kind = 'not in the PC mirror at the GitHub commit' }
      else { $commitTime = $l.Time }
    } else {
      if ($remoteTimeError -or -not $remoteTimes.ContainsKey($sha)) { $kind = 'commit date could not be read from GitHub' }
      else { $commitTime = [long]$remoteTimes[$sha] }
    }
    if (-not $kind) {
      $kind = if ($commitTime -ge $cutoff) { "under $relay2KeepDays days old" }
        elseif ($named.ContainsKey($name)) { $named[$name] }
        elseif (-not $issue) { 'no single issue number in its name' }
        else { '' }
    }
    if (-not $kind) {
      if (-not $issueState.ContainsKey($issue)) {
        try { $issueState[$issue] = [string](Invoke-Relay2Gh @("repos/rcbailey12/voidsworn/issues/$issue")).state }
        catch { $issueState[$issue] = '' }
      }
      $state = $issueState[$issue]
      if ($state -cne 'closed') { $kind = $(if ($state) { 'its issue is open' } else { 'its issue state could not be read' }) }
    }
    if (-not $kind) {
      if ($null -eq $openPrs -and -not $prError) {
        try { $openPrs = Get-Relay2OpenPrIssues } catch { $prError = $_.Exception.Message }
      }
      if ($prError) { $kind = 'open pull requests could not be read' }
      elseif ($openPrs.Contains($issue)) { $kind = 'an open pull request names its issue' }
    }
    if ($kind) { $plan.Kept[$kind] = 1 + [int]$plan.Kept[$kind]; continue }
    $plan.Drop.Add([pscustomobject]@{ Name = $name; Sha = $sha; Issue = $issue; Reason = "issue $issue closed" })
  }
  return $plan
}
function Get-Relay2RecoveryPlan($relay2Mirror, $now) {
  $plan = [pscustomobject]@{
    Expire = [Collections.Generic.List[object]]::new()
    MissingTime = [Collections.Generic.List[object]]::new()
    Kept = @{}
    Total = 0
  }
  $rows = @(Read-CleanupGit @('--git-dir',$relay2Mirror,'for-each-ref','--format=%(objectname) %(refname)','refs/relay2-deleted/'))
  if ($gitExit -ne 0) { throw 'relay-2 recovery refs could not be read' }
  $times = Read-Relay2DeletedTimes $relay2Mirror
  $expireCutoff = [DateTimeOffset]::new($now).AddDays(-$relay2RecoveryExpireDays).UtcDateTime
  foreach ($row in ($rows | Sort-Object)) {
    if ($row -cnotmatch '\A([0-9a-f]{40}) (refs/relay2-deleted/[^\s]+)\z') { throw "unexpected relay-2 recovery ref row: $row" }
    $sha = $Matches[1]; $ref = $Matches[2]
    $plan.Total++
    $entry = if ($times.ContainsKey($ref)) { $times[$ref] } else { $null }
    if (-not $entry -or -not $entry.Valid -or $entry.Sha -cne $sha) {
      $plan.Kept['no deletion time, kept'] = 1 + [int]$plan.Kept['no deletion time, kept']
      $plan.MissingTime.Add([pscustomobject]@{ Ref = $ref; Sha = $sha })
      continue
    }
    if ($entry.DeletedUtc -gt $expireCutoff) {
      $reason = "under $relay2RecoveryExpireDays days since deletion"
      $plan.Kept[$reason] = 1 + [int]$plan.Kept[$reason]
      continue
    }
    $plan.Expire.Add([pscustomobject]@{ Ref = $ref; Sha = $sha; DeletedAt = $entry.RawTime })
  }
  return $plan
}
function Read-Relay2ExactRef($relay2Mirror, [string]$ref) {
  $rows = @(Read-CleanupGit @('--git-dir',$relay2Mirror,'for-each-ref','--format=%(objectname) %(refname)',$ref))
  if ($gitExit -ne 0) { return $null }
  foreach ($line in $rows) {
    if ($line -cmatch '\A([0-9a-f]{40}) (.+)\z' -and $Matches[2] -ceq $ref) { return $Matches[1] }
  }
  return ''
}
function Select-Relay2RecoveryRef($relay2Mirror, [string]$name, [string]$sha) {
  if ($sha -cnotmatch '\A[0-9a-f]{40}\z') {
    return [pscustomobject]@{ Ok = $false; Collision = $false; ExistsAtSha = $false; Ref = ''; Reason = "invalid commit sha: $sha" }
  }
  $primary = "refs/relay2-deleted/$name"
  $primarySha = Read-Relay2ExactRef $relay2Mirror $primary
  if ($null -eq $primarySha) {
    return [pscustomobject]@{ Ok = $false; Collision = $false; ExistsAtSha = $false; Ref = $primary; Reason = "could not inspect existing recovery ref $primary" }
  }
  if (-not $primarySha) {
    return [pscustomobject]@{ Ok = $true; Collision = $false; ExistsAtSha = $false; Ref = $primary; Reason = '' }
  }
  if ($primarySha -ceq $sha) {
    return [pscustomobject]@{ Ok = $true; Collision = $false; ExistsAtSha = $true; Ref = $primary; Reason = '' }
  }
  # Never move an existing recovery ref to another sha: keep it and write the new copy under <name>@<short sha>.
  $alt = "refs/relay2-deleted/$name@$($sha.Substring(0, 8))"
  $altSha = Read-Relay2ExactRef $relay2Mirror $alt
  if ($null -eq $altSha) {
    return [pscustomobject]@{ Ok = $false; Collision = $true; ExistsAtSha = $false; Ref = $alt; Reason = "recovery ref collision on $primary ($primarySha); could not inspect $alt" }
  }
  if (-not $altSha) {
    return [pscustomobject]@{ Ok = $true; Collision = $false; ExistsAtSha = $false; Ref = $alt; Reason = '' }
  }
  if ($altSha -ceq $sha) {
    return [pscustomobject]@{ Ok = $true; Collision = $false; ExistsAtSha = $true; Ref = $alt; Reason = '' }
  }
  return [pscustomobject]@{
    Ok = $false
    Collision = $true
    ExistsAtSha = $false
    Ref = $alt
    Reason = "recovery ref collision: $primary holds $primarySha and $alt holds $altSha (need $sha)"
  }
}
function Ensure-Relay2RecoveryRef($relay2Mirror, $source, [string]$recoveryRef, [string]$sha, [bool]$existsAtSha) {
  $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'cat-file','-e',"$($sha)^{commit}")
  if ($gitExit -ne 0) {
    $fetchUrl = $source
    if ($fetchUrl -notmatch '://' -and (Test-Path -LiteralPath $fetchUrl)) {
      $fetchUrl = [Uri]::new((Resolve-Path -LiteralPath $fetchUrl).ProviderPath).AbsoluteUri
    }
    # Fetch commit objects only (no destination refspec, never '+'), then create the ref atomically with zero oldvalue.
    $fetch = Invoke-BoundedMirrorGit @('--git-dir',$relay2Mirror,'-c','protocol.version=2','fetch','--no-tags',
      '--no-auto-gc','--no-recurse-submodules','--no-write-fetch-head',$fetchUrl,$sha) 300 'relay 2 recovery fetch' -NativeGit
    if ($fetch.Code -ne 0) {
      return [pscustomobject]@{ Ok = $false; Created = $false; Reason = 'the PC recovery copy could not be fetched' }
    }
    $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'cat-file','-e',"$($sha)^{commit}")
    if ($gitExit -ne 0) {
      return [pscustomobject]@{ Ok = $false; Created = $false; Reason = 'the fetched recovery commit is missing from the PC mirror' }
    }
  }
  if ($existsAtSha) {
    $check = Read-Relay2ExactRef $relay2Mirror $recoveryRef
    if ($check -cne $sha) {
      return [pscustomobject]@{ Ok = $false; Created = $false; Reason = "recovery ref collision: $recoveryRef moved away from $sha" }
    }
    return [pscustomobject]@{ Ok = $true; Created = $false; Reason = '' }
  }
  # Atomic create-only (40-zero oldvalue): Git refuses to move or overwrite any existing ref.
  $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref',$recoveryRef,$sha,$relay2ZeroSha)
  if ($gitExit -ne 0) {
    return [pscustomobject]@{ Ok = $false; Created = $false; Reason = "recovery ref collision: could not create $recoveryRef without overwriting an existing ref" }
  }
  $check = Read-Relay2ExactRef $relay2Mirror $recoveryRef
  if ($check -cne $sha) {
    return [pscustomobject]@{ Ok = $false; Created = $false; Reason = "the PC recovery copy could not be verified at $recoveryRef" }
  }
  return [pscustomobject]@{ Ok = $true; Created = $true; Reason = '' }
}
# Read-OriginRelayRefs filters to pc-out-*. Accept only relay_push.ps1's temporary GUID names.
function Read-Relay2StagingRefs {
  $url = Get-OriginRelayUrl -Second
  $refs = Invoke-BoundedMirrorGit @('ls-remote','--heads',$url,'refs/heads/relay-staging-*') 60 'relay staging branches' -NativeGit
  if ($refs.Code -ne 0) { throw 'relay staging branches could not be checked on origin' }
  $tips = @{}
  foreach ($line in (($refs.Lines -join "`n") -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(refs/heads/relay-staging-[0-9a-f]{32})\z') { $tips[$Matches[2]] = $Matches[1] }
  }
  return $tips
}
function Get-Relay2StaleUploads($vt, $relay2Mirror, $now, $dryRun) {
  $tips = Read-Relay2StagingRefs
  if (-not $tips.Count) { return }
  $times = Read-Relay2GitHubCommitTimes $relay2Mirror @($tips.Values) $dryRun
  $cutoff = [DateTimeOffset]::new($now).AddDays(-$relay2KeepDays).ToUnixTimeSeconds()
  $named = Get-Relay2Named $vt
  foreach ($ref in $tips.Keys) {
    $name = $ref.Substring('refs/heads/'.Length)
    $sha = $tips[$ref]
    $stamp = [long]$times[$sha]
    if ($stamp -le 0 -or $stamp -ge $cutoff -or $named.ContainsKey($name)) { continue }
    [pscustomobject]@{ Name = $name; Sha = $sha; Issue = ''; Reason = 'stale relay upload' }
  }
}
function Test-Relay2RemoteBranchAtSha([string]$name, [string]$sha) {
  $remoteRef = "refs/heads/$name"
  try {
    if ($name.StartsWith('relay-staging-')) { $live = Read-Relay2StagingRefs }
    else { $live = Read-OriginRelayRefs $remoteRef -Second }
  } catch {
    return [pscustomobject]@{ ConfirmedAtSha = $false; RemoteSha = ''; CheckError = $_.Exception.Message }
  }
  $remoteSha = if ($live.ContainsKey($remoteRef)) { [string]$live[$remoteRef] } else { '' }
  return [pscustomobject]@{
    ConfirmedAtSha = ($sha -cmatch '\A[0-9a-f]{40}\z' -and $remoteSha -ceq $sha)
    RemoteSha = $remoteSha
    CheckError = ''
  }
}
function Invoke-Relay2Retention($dryRun) {
  $relay2Mirror = Join-Path $root 'relay2-mirror.git'
  if (-not (Test-Path -LiteralPath (Join-Path $relay2Mirror 'HEAD') -PathType Leaf)) { Log 'relay retention: no voidsworn-relay-2 mirror on this PC yet'; return }
  Assert-PlainDirectory (Get-Item -LiteralPath $relay2Mirror -Force)
  $effectiveNow = Get-Relay2Now $now
  $live = -not $dryRun -and (Test-Path -LiteralPath (Join-Path $root $relay2PruneSwitch) -PathType Leaf)
  $mode = if ($live) { 'live' } elseif ($dryRun) { 'preview (dry run)' } else { "preview (switched off until $relay2PruneSwitch exists)" }
  $lock = $null
  $protectedRefs = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  try {
    if ($live) {
      # The relay-2 writers' lock: relay_push.ps1, opus_job_head.ps1, mirror trim and the janitor's proofs take it too.
      try { $lock = Open-MirrorWriterLock $relay2Mirror 'janitor' 'relay retention' 0 }
      catch { Log "relay retention deferred: the voidsworn-relay-2 mirror is busy ($($_.Exception.Message))"; return }
    }
    try {
      $origin = Read-OriginRelayRefs 'refs/heads/pc-out-*' -Second
      $plan = Get-Relay2Plan $root $relay2Mirror $origin $effectiveNow $dryRun
      $kept = @($plan.Kept.Keys | Sort-Object | ForEach-Object { "$_ $($plan.Kept[$_])" }) -join '; '
      Log ("relay retention ${mode}: {0} pc-out branches on voidsworn-relay-2, {1} would go, kept: {2}" -f $plan.Total, $plan.Drop.Count, $(if ($kept) { $kept } else { 'none' }))
      # Uploads have no issue number. Reuse the writer lock, pause, keep list, recovery copy and exact push lease.
      try {
        $uploads = @(Get-Relay2StaleUploads $root $relay2Mirror $effectiveNow (-not $live))
        foreach ($upload in $uploads) { $plan.Drop.Add($upload) }
      } catch { Log "relay staging plan skipped: $($_.Exception.Message)" }
      if (-not $live) {
        foreach ($row in $plan.Drop) { Log "relay retention would delete: $($row.Name) $($row.Sha) ($($row.Reason), $relay2KeepDays+ days old)" }
      } else {
        $gitExe = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        $source = if ($test) { $env:PC_TEST_RELAY2_SOURCE } else { "https://github.com/$relay2Repo" }
        $gone = 0
        foreach ($row in $plan.Drop) {
          if (Cleanup-Paused) { Log 'relay retention stopped: PC pause is active'; break }
          # Checked again just before the delete: a keep line or queued job added since the plan still keeps the branch.
          $named = Get-Relay2Named $root
          if ($named.ContainsKey($row.Name)) { Log "relay retention kept $($row.Name): $($named[$row.Name])"; continue }
          $why = ''
          try {
            if ($row.Name -cmatch '\Arelay-staging-[0-9a-f]{32}\z') {
              if ((Read-Relay2StagingRefs)["refs/heads/$($row.Name)"] -cne $row.Sha) { $why = 'upload moved or disappeared' }
            }
            elseif ([string](Invoke-Relay2Gh @("repos/rcbailey12/voidsworn/issues/$($row.Issue)")).state -cne 'closed') { $why = 'its issue is open again' }
            elseif ((Get-Relay2OpenPrIssues).Contains($row.Issue)) { $why = 'an open pull request now names its issue' }
          } catch { $why = "GitHub could not confirm it again ($($_.Exception.Message))" }
          if ($why) { Log "relay retention kept $($row.Name): $why"; continue }
          $target = Select-Relay2RecoveryRef $relay2Mirror $row.Name $row.Sha
          if (-not $target.Ok) {
            Log "relay retention kept $($row.Name): $($target.Reason)"
            continue
          }
          $recoveryRef = $target.Ref
          # The named recovery copy first: never overwrite or move an existing recovery ref; if the copy cannot be made, nothing is deleted.
          $ensured = Ensure-Relay2RecoveryRef $relay2Mirror $source $recoveryRef $row.Sha ([bool]$target.ExistsAtSha)
          if (-not $ensured.Ok) {
            Log "relay retention kept $($row.Name): $($ensured.Reason)"
            continue
          }
          # Issue 3397 run 5 (Artoo on PR 3462): clear any existing receipt line for $recoveryRef and read the receipts
          # file back to verify it is gone BEFORE the GitHub delete push. If removal or verify fails, skip the GitHub
          # delete so the remote branch stays recoverable across later passes, and keep $recoveryRef protected this run.
          $cleared = Clear-Relay2DeletedTimeBeforeDelete $relay2Mirror $recoveryRef
          if (-not $cleared.Ok) {
            if (-not $protectedRefs.ContainsKey($recoveryRef)) {
              $protectedRefs[$recoveryRef] = 'could not clear old receipt this run'
            }
            Log "relay retention kept $($row.Name): could not clear old receipt for ${recoveryRef} ($($cleared.Reason))"
            continue
          }
          $ea = $ErrorActionPreference
          try {
            $ErrorActionPreference = 'Continue'
            $o = @(& $gitExe --git-dir $relay2Mirror push -q "--force-with-lease=refs/heads/$($row.Name):$($row.Sha)" $source ":refs/heads/$($row.Name)" 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE
          } finally { $ErrorActionPreference = $ea }
          if ($code -ne 0) {
            $pushMsg = (($o | Select-Object -First 2) -join ' ').Trim()
            $verify = Test-Relay2RemoteBranchAtSha $row.Name $row.Sha
            if ($verify.ConfirmedAtSha) {
              if ($ensured.Created) {
                $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref','-d',$recoveryRef,$row.Sha)
                if ($gitExit -ne 0) {
                  Log "relay retention warning: could not roll back ${recoveryRef} after refused delete"
                }
              }
              Log "relay retention kept $($row.Name): GitHub refused the delete ($pushMsg)"
            } else {
              # Fail safe: GitHub did not confirm the branch still exists at $row.Sha (it may have dropped the ref
              # before a lost response, moved to another sha, or ls-remote failed). Keep the recovery copy pinned
              # (whether created this run or reused at the same sha) with no expiry receipt, keep it in the per-run
              # protected set as a second guard, and log it as unconfirmed (not refused).
              $protectedRefs[$recoveryRef] = 'unconfirmed delete this run'
              try {
                $existingTimes = Read-Relay2DeletedTimes $relay2Mirror
                if ($existingTimes.ContainsKey($recoveryRef)) {
                  $toRemove = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
                  $toRemove[$recoveryRef] = ''
                  Remove-Relay2DeletedTimes $relay2Mirror $toRemove
                }
              } catch {
                Log "relay retention warning: could not clear stale deletion time for ${recoveryRef}: $($_.Exception.Message)"
              }
              $detail = if ($verify.CheckError) {
                "GitHub ls-remote could not confirm refs/heads/$($row.Name): $($verify.CheckError)"
              } elseif ($verify.RemoteSha) {
                "GitHub now shows refs/heads/$($row.Name) at $($verify.RemoteSha), not $($row.Sha)"
              } else {
                "GitHub no longer shows refs/heads/$($row.Name)"
              }
              Log "relay retention unconfirmed: $($row.Name) $($row.Sha) ($detail; kept PC copy $recoveryRef with no expiry time; push exit ${code}: $pushMsg)"
            }
            continue
          }
          try { Add-Relay2DeletedTime $relay2Mirror $recoveryRef $effectiveNow $row.Sha }
          catch { Log "relay retention warning: could not record deletion time for ${recoveryRef}: $($_.Exception.Message)" }
          $localHead = Read-Relay2ExactRef $relay2Mirror "refs/heads/$($row.Name)"
          if ($localHead -ceq $row.Sha) {
            $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref','-d',"refs/heads/$($row.Name)",$row.Sha)
          }
          $gone++
          Log "relay retention deleted: $($row.Name) $($row.Sha) ($($row.Reason); PC copy $recoveryRef)"
        }
        Log "relay retention deleted $gone of $($plan.Drop.Count) branch(es) on voidsworn-relay-2"
      }
    } catch { Log "relay retention GitHub plan skipped: $($_.Exception.Message)" }
    # Issue 3397: recovery refs expire $relay2RecoveryExpireDays days after their recorded deletion time (never commit date),
    # and only when relay2_prune_on.txt is on. Missing or unparseable times are never expired and always reported.
    $recoveryPlan = Get-Relay2RecoveryPlan $relay2Mirror $effectiveNow
    $recoveryKept = @($recoveryPlan.Kept.Keys | Sort-Object | ForEach-Object { "$_ $($recoveryPlan.Kept[$_])" }) -join '; '
    Log ("relay retention recovery ${mode}: {0} recovery refs, {1} would expire, kept: {2}" -f `
      $recoveryPlan.Total, $recoveryPlan.Expire.Count, $(if ($recoveryKept) { $recoveryKept } else { 'none' }))
    foreach ($row in $recoveryPlan.MissingTime) {
      Log "relay retention recovery kept $($row.Ref) $($row.Sha): no deletion time, kept"
    }
    if (-not $live) {
      foreach ($row in $recoveryPlan.Expire) {
        Log "relay retention recovery would expire: $($row.Ref) $($row.Sha) (deleted $($row.DeletedAt))"
      }
      return
    }
    $expired = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    foreach ($row in $recoveryPlan.Expire) {
      if (Cleanup-Paused) { Log 'relay retention recovery stopped: PC pause is active'; break }
      if ($protectedRefs.ContainsKey($row.Ref)) {
        Log "relay retention recovery kept $($row.Ref) $($row.Sha): $($protectedRefs[$row.Ref])"
        continue
      }
      $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref','-d',$row.Ref,$row.Sha)
      if ($gitExit -eq 0) {
        $expired[$row.Ref] = $row.Sha
        Log "relay retention recovery expired: $($row.Ref) $($row.Sha) (deleted $($row.DeletedAt))"
      } else {
        Log "relay retention recovery kept $($row.Ref): ref moved or could not be dropped"
      }
    }
    if ($expired.Count) {
      try { Remove-Relay2DeletedTimes $relay2Mirror $expired }
      catch { Log "relay retention recovery warning: could not update ${relay2DeletedTimesFile}: $($_.Exception.Message)" }
    }
    Log "relay retention recovery expired $($expired.Count) of $($recoveryPlan.Expire.Count) recovery ref(s)"
  } finally { if ($lock) { $lock.Dispose() } }
}
