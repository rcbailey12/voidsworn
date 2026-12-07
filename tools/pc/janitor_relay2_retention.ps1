# Ryan, Dec 7 2026: rcbailey12/voidsworn-relay hit GitHub's size quota at about 117 GiB (123,045,475 KB) after about three
# weeks of PC relays, so every relay now goes to rcbailey12/voidsworn-relay-2 and the old one is left as it is. This
# step keeps voidsworn-relay-2 from filling the same way (his original relay plan, R410: "a disposable private relay repo
# ... wiped monthly"):
#   1. Every janitor run logs voidsworn-relay-2's size on GitHub and warns from $relay2WarnGb GB, louder from
#      $relay2UrgentGb GB, well before the size that stopped the old repo.
#   2. Nightly, live and dry janitor runs plan which pc-out-* branches on voidsworn-relay-2 can go. A branch goes only
#      when ALL of these hold, checked again just before its delete:
#        - the PC's relay2-mirror.git holds it at the same commit GitHub shows (relay_push.ps1 records every branch it
#          pushes there), and that commit is at least $relay2KeepDays days old;
#        - its name carries one issue number (3 to 5 digits, e.g. pc-out-look3019r8, pc-out-codex-c-2533) and GitHub says
#          that issue is closed (merged or finished; Ryan-pending picks stay open, so they stay);
#        - no open pull request names that issue (#N, issue N or issue-N in its title, body or branch);
#        - voidsworn_test\relay2_keep.txt does not list it (one branch per line, # for notes; the Board adds anything
#          Ryan still has to see), and no file in a voidsworn_test\queue* folder or its running\ folder names it.
#      A name with no issue number (board_logs, look-bench-runs, manifest-<date>) and any failed GitHub lookup keep it.
#   3. Just before each delete the keep file, the queues, the issue's state and the open pull requests are read again
#      (Artoo on PR 3196: an issue reopened or a new PR naming it since the plan keeps the branch). The delete is a GitHub
#      push with a lease on that exact commit (a branch pushed again since stays), like prune_relay_branches.ps1.
#   4. The PC keeps a named recovery copy: the mirror's branch moves to refs/relay2-deleted/<name> (never a branch, so no
#      relay proof reads it) and is never pruned here. Restore with
#      git --git-dir relay2-mirror.git push origin refs/relay2-deleted/<name>:refs/heads/<name>.
#      The PC's own result folders are never touched here: a folder whose relay was deleted simply stays on the PC.
# Until the Board writes voidsworn_test\relay2_prune_on.txt after Ryan's yes, every run only previews ("would delete").
$relay2KeepDays = 14
$relay2WarnGb = 40
$relay2UrgentGb = 80
$relay2PruneSwitch = 'relay2_prune_on.txt'
$relay2KeepFile = 'relay2_keep.txt'
$relay2Repo = 'rcbailey12/voidsworn-relay-2'
function Invoke-Relay2Gh([string[]]$words) {
  # gh api for voidsworn-relay-2 and the main repo's issues and pulls. Throws on any failure.
  $exe = 'gh'
  if ($test) { if (-not $env:PC_TEST_GH) { throw 'test has no fake gh' }; $exe = $env:PC_TEST_GH }
  $command = Get-Command $exe -ErrorAction SilentlyContinue
  if (-not $command -and -not $test) {
    foreach ($candidate in @((Join-Path "$env:ProgramFiles" 'GitHub CLI/gh.exe'), (Join-Path "$env:LOCALAPPDATA" 'Programs/GitHub CLI/gh.exe'))) {
      if (Test-Path -LiteralPath $candidate -PathType Leaf) { $command = Get-Command $candidate -ErrorAction SilentlyContinue; if ($command) { break } }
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
  if (Test-Path -LiteralPath $keep -PathType Leaf) {
    foreach ($line in [IO.File]::ReadAllLines($keep)) {
      $t = ($line -replace '#.*\z', '').Trim()
      if ($t.StartsWith('relay2/')) { $t = $t.Substring(7) }
      if ($t -cmatch '\Apc-out-[A-Za-z0-9._-]+\z' -and -not $named.ContainsKey($t)) { $named[$t] = "in $relay2KeepFile" }
    }
  }
  foreach ($queue in @((Get-Item -LiteralPath $vt -Force).EnumerateDirectories('queue*'))) {
    if ($queue.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $dirs = @($queue) + @(Get-Item -LiteralPath (Join-Path $queue.FullName 'running') -Force -ErrorAction SilentlyContinue | Where-Object { $_ -is [IO.DirectoryInfo] })
    foreach ($dir in $dirs) {
      foreach ($file in @($dir.EnumerateFiles())) {
        if ($file.Length -gt 1MB) { continue }
        try { $text = [IO.File]::ReadAllText($file.FullName) } catch { continue }
        foreach ($m in [regex]::Matches($text, 'pc-out-[A-Za-z0-9._-]+')) {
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
function Get-Relay2Plan($vt, $relay2Mirror, $origin, $now) {
  $plan = [pscustomobject]@{ Drop = [Collections.Generic.List[object]]::new(); Kept = @{}; Total = 0 }
  $named = Get-Relay2Named $vt
  $cutoff = [DateTimeOffset]::new($now).AddDays(-$relay2KeepDays).ToUnixTimeSeconds()
  $local = @{}
  foreach ($row in @(Read-CleanupGit @('--git-dir',$relay2Mirror,'for-each-ref','--format=%(objectname) %(committerdate:unix) %(refname)','refs/heads/pc-out-*'))) {
    if ($row -cmatch '\A([0-9a-f]{40}) ([0-9]+) refs/heads/(.+)\z') { $local[$Matches[3]] = @{ Sha = $Matches[1]; Time = [long]$Matches[2] } }
  }
  $openPrs = $null; $prError = ''
  $issueState = @{}
  foreach ($ref in @($origin.Keys | Sort-Object)) {
    $name = $ref.Substring('refs/heads/'.Length); $sha = $origin[$ref]
    $plan.Total++
    $l = $local[$name]
    $issue = Get-Relay2IssueOf $name
    $kind = if (-not $l -or $l.Sha -cne $sha) { 'not in the PC mirror at the GitHub commit' }
      elseif ($l.Time -ge $cutoff) { "under $relay2KeepDays days old" }
      elseif ($named.ContainsKey($name)) { $named[$name] }
      elseif (-not $issue) { 'no single issue number in its name' }
      else { '' }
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
    $plan.Drop.Add([pscustomobject]@{ Name = $name; Sha = $sha; Issue = $issue })
  }
  return $plan
}
function Invoke-Relay2Retention($dryRun) {
  $relay2Mirror = Join-Path $root 'relay2-mirror.git'
  if (-not (Test-Path -LiteralPath (Join-Path $relay2Mirror 'HEAD') -PathType Leaf)) { Log 'relay retention: no voidsworn-relay-2 mirror on this PC yet'; return }
  Assert-PlainDirectory (Get-Item -LiteralPath $relay2Mirror -Force)
  $live = -not $dryRun -and (Test-Path -LiteralPath (Join-Path $root $relay2PruneSwitch) -PathType Leaf)
  $mode = if ($live) { 'live' } elseif ($dryRun) { 'preview (dry run)' } else { "preview (switched off until $relay2PruneSwitch exists)" }
  $lock = $null
  try {
    if ($live) {
      # The relay-2 writers' lock: relay_push.ps1, opus_job_head.ps1 and the janitor's proofs take it too.
      try { $lock = Open-MirrorWriterLock $relay2Mirror 'janitor' 'relay retention' 0 }
      catch { Log "relay retention deferred: the voidsworn-relay-2 mirror is busy ($($_.Exception.Message))"; return }
    }
    $origin = Read-OriginRelayRefs 'refs/heads/pc-out-*' -Second
    $plan = Get-Relay2Plan $root $relay2Mirror $origin $now
    $kept = @($plan.Kept.Keys | Sort-Object | ForEach-Object { "$_ $($plan.Kept[$_])" }) -join '; '
    Log ("relay retention ${mode}: {0} pc-out branches on voidsworn-relay-2, {1} would go, kept: {2}" -f $plan.Total, $plan.Drop.Count, $(if ($kept) { $kept } else { 'none' }))
    if (-not $live) {
      foreach ($row in $plan.Drop) { Log "relay retention would delete: $($row.Name) $($row.Sha) (issue $($row.Issue) closed, $relay2KeepDays+ days old)" }
      return
    }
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
        if ([string](Invoke-Relay2Gh @("repos/rcbailey12/voidsworn/issues/$($row.Issue)")).state -cne 'closed') { $why = 'its issue is open again' }
        elseif ((Get-Relay2OpenPrIssues).Contains($row.Issue)) { $why = 'an open pull request now names its issue' }
      } catch { $why = "GitHub could not confirm it again ($($_.Exception.Message))" }
      if ($why) { Log "relay retention kept $($row.Name): $why"; continue }
      # The named recovery copy first: if it cannot be made, nothing is deleted.
      $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref',"refs/relay2-deleted/$($row.Name)",$row.Sha)
      if ($gitExit -ne 0) { Log "relay retention kept $($row.Name): the PC recovery copy could not be made"; continue }
      $ea = $ErrorActionPreference
      try {
        $ErrorActionPreference = 'Continue'
        $o = @(& $gitExe --git-dir $relay2Mirror push -q "--force-with-lease=refs/heads/$($row.Name):$($row.Sha)" $source ":refs/heads/$($row.Name)" 2>&1 | ForEach-Object { "$_" }); $code = $LASTEXITCODE
      } finally { $ErrorActionPreference = $ea }
      if ($code -ne 0) { Log "relay retention kept $($row.Name): GitHub refused the delete ($(($o | Select-Object -First 2) -join ' '))"; continue }
      $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'update-ref','-d',"refs/heads/$($row.Name)",$row.Sha)
      $gone++
      Log "relay retention deleted: $($row.Name) $($row.Sha) (issue $($row.Issue) closed; PC copy refs/relay2-deleted/$($row.Name))"
    }
    Log "relay retention deleted $gone of $($plan.Drop.Count) branch(es) on voidsworn-relay-2"
  } finally { if ($lock) { $lock.Dispose() } }
}
