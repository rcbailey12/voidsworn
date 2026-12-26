# R336 PC cleanup. PowerShell 5.1. With no trigger, preview cleanup only.
# Issue 3475: redirect empty, relative, or checkout-local LOCALAPPDATA/PSModuleAnalysisCachePath to TEMP so child PowerShell runs never write tools\pc\Microsoft\Windows\PowerShell\ModuleAnalysisCache.
function Set-JanitorSafeProfileEnv($scriptDir) {
  $tempRoot = if ($env:PC_RUN_TEMP) { $env:PC_RUN_TEMP } else { [IO.Path]::GetTempPath() }
  $tempRoot = $tempRoot.TrimEnd('\', '/')
  $roots = [Collections.Generic.List[string]]::new()
  if ($scriptDir) {
    $sAbs = [IO.Path]::GetFullPath($scriptDir).TrimEnd('\', '/')
    $roots.Add($sAbs)
    $parent1 = Split-Path -Parent $sAbs
    if ($parent1) {
      $repoRoot = Split-Path -Parent $parent1
      if ($repoRoot -and (Test-Path -LiteralPath (Join-Path $repoRoot '.git'))) {
        $roots.Add([IO.Path]::GetFullPath($repoRoot).TrimEnd('\', '/'))
      }
    }
  }
  foreach ($pair in @(
    @{ Name = 'LOCALAPPDATA'; Fallback = (Join-Path $tempRoot 'voidsworn-janitor-localappdata') }
    @{ Name = 'PSModuleAnalysisCachePath'; Fallback = (Join-Path $tempRoot 'voidsworn-janitor-ModuleAnalysisCache') }
  )) {
    $val = [Environment]::GetEnvironmentVariable($pair.Name)
    $needsRedirect = [string]::IsNullOrWhiteSpace($val)
    if (-not $needsRedirect) {
      try {
        $needsRedirect = -not [IO.Path]::IsPathRooted($val)
        if (-not $needsRedirect) {
          $abs = [IO.Path]::GetFullPath($val).TrimEnd('\', '/')
          foreach ($r in $roots) {
            if ($abs -ieq $r -or $abs.StartsWith($r + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
              $needsRedirect = $true; break
            }
          }
        }
      } catch { $needsRedirect = $true }
    }
    if ($needsRedirect) { [Environment]::SetEnvironmentVariable($pair.Name, $pair.Fallback) }
  }
}
Set-JanitorSafeProfileEnv $PSScriptRoot
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
. (Join-Path $PSScriptRoot 'janitor_salvage.ps1')
. (Join-Path $PSScriptRoot 'janitor_neon.ps1')
. (Join-Path $PSScriptRoot 'janitor_relay.ps1')
. (Join-Path $PSScriptRoot 'janitor_export.ps1')
. (Join-Path $PSScriptRoot 'janitor_relay_trim.ps1')
. (Join-Path $PSScriptRoot 'janitor_relay2_retention.ps1')
. (Join-Path $PSScriptRoot 'janitor_shared_godot.ps1')
. (Join-Path $PSScriptRoot 'janitor_ephemeral.ps1')

function Log($line) {
  if ($script:log) { $script:log.WriteLine($line) }
  if ($null -ne $script:diskReasons -and $line -match '(?i)^(?:would keep|kept |cannot remove|time cap|deferred)|\b(?:kept|retained|stopped):|lock in use|janitor skipped during') {
    if ($script:diskReasons.Count -lt 201) { $script:diskReasons.Add([string]$line) }
  }
  Write-Host $line
}
function Invoke-ManifestDrift {
  # Issue 3056: once a night, the installed ship manifest (build\godot) against main, with a relayed patch per drifting row.
  # A report: it never fails or stops the janitor, and it deletes nothing.
  $bat = Join-Path $PSScriptRoot 'manifest_drift.bat'
  if (-not (Test-Path -LiteralPath $bat -PathType Leaf)) { Log 'manifest drift skipped: no manifest_drift.bat beside the janitor'; return }
  $before = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try {
    $lines = @(& $bat nightly 2>&1 | ForEach-Object { "$_" })
    Log "manifest drift exit ${LASTEXITCODE}: $($lines | Select-Object -Last 1)"
  } catch { Log "manifest drift skipped: $($_.Exception.Message)" }
  finally { $ErrorActionPreference = $before }
}
function Open-JanitorLog($root) {
  # A skipped run can overlap an active one. Give each invocation a log it owns.
  $stamp = Get-Date -Format 'yyyyMMdd-HHmm'
  $path = Join-Path $root "janitor_$stamp-$([guid]::NewGuid().ToString('N')).txt"
  $file = [IO.File]::Open($path, 'CreateNew', 'Write', 'Read')
  try {
    $writer = [IO.StreamWriter]::new($file, $utf8)
    $writer.AutoFlush = $true
    return $writer
  } catch { $file.Dispose(); throw }
}
function Remove-JanitorLog {
  # For a run that found the hourly sweep resting and did nothing. Its output still says so, and janitor_backoff.txt says why.
  $path = $script:log.BaseStream.Name
  $script:log.Dispose()
  $script:log = $null
  try { [IO.File]::Delete($path) } catch { Log "could not remove the log of a resting run: $($_.Exception.Message)" }
}
function Install-JanitorTask([bool]$preview) {
  if ((Get-TimeZone).Id -ne 'Central Standard Time') { throw 'The PC must be on Central Time for the 3:30 AM schedule.' }
  $name = 'Voidsworn Janitor'
  $launch = {
    $ErrorActionPreference = 'Stop'
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'never'
    $live = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/tools_live'
    $version = (Get-Content -LiteralPath (Join-Path $live 'current.txt') -Raw).Trim()
    if ($version -notmatch '\A[0-9a-f]{12}\z') { throw 'tools_live/current.txt does not name a tools version' }
    $janitor = Join-Path (Join-Path $live $version) 'pc/janitor.bat'
    & $janitor --nightly
    exit $LASTEXITCODE
  }
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launch.ToString().Trim()))
  $execute = Join-Path $PSHOME 'powershell.exe'
  $arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encoded"
  $at = [DateTime]::Today.AddHours(3).AddMinutes(30)
  # A boundary without a UTC offset tracks Central clock time across daylight saving changes.
  $boundary = $at.ToString("yyyy-MM-dd'T'HH:mm:ss", [Globalization.CultureInfo]::InvariantCulture)
  $interval = New-TimeSpan -Minutes 15
  $duration = New-TimeSpan -Hours 2
  $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  if ($preview) {
    Write-Host "Task dry run: $name, $boundary, daily, retries $([Xml.XmlConvert]::ToString($interval)) for $([Xml.XmlConvert]::ToString($duration))"
    Write-Host "Account: $user (Interactive, Limited)"
    Write-Host "Action: $execute $arguments"
    return
  }
  $action = New-ScheduledTaskAction -Execute $execute -Argument $arguments
  $daily = New-ScheduledTaskTrigger -Daily -At $at
  $daily.StartBoundary = $boundary
  # Retry inside the nightly window after a pause or another cleanup at 3:30.
  $retry = New-ScheduledTaskTrigger -Once -At $at -RepetitionInterval $interval -RepetitionDuration $duration
  $daily.Repetition = $retry.Repetition
  # Use Ryan's signed-in session so Git can use its existing credentials for private relay checks.
  $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun -MultipleInstances IgnoreNew
  Register-ScheduledTask -TaskName $name -Action $action -Trigger $daily -Principal $principal -Settings $settings -Force | Out-Null
  Write-Host "Installed $name for 3:30 AM Central each day. Keep this Windows account signed in overnight."
}
function Get-JanitorBoardLanes {
  foreach ($lane in (Get-PcFacts).lanes.ids.ToCharArray()) {
    if ($lane -ceq 'A') { 'board' }
    else { 'board_' + [char]::ToLowerInvariant($lane) }
  }
}
function Get-CleanupRuns($root) {
  # Runner status records supply the exact scratch path and its issue.
  foreach ($lane in (@(Get-JanitorBoardLanes) + 'work217')) {
    $base = Join-Path $root $lane
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { continue }
    $laneDir = Get-Item -LiteralPath $base -Force
    Assert-PlainDirectory $laneDir
    foreach ($job in $laneDir.EnumerateDirectories('issue-*')) {
      if ($job.Name -notmatch '^issue-([1-9][0-9]*)(?:-[a-z0-9]+)?$' -or
          ($job.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
      $issue = $Matches[1]
      try {
        $runs = if ($lane -eq 'work217') {
          @($job.EnumerateDirectories() | Where-Object { $_.Name -match '^\d{8}_\d{6}$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
        } else { $job }
      } catch {
        if (Skip-VanishedFolder $_ $job) { continue }
        throw
      }
      foreach ($run in $runs) {
        $out = if ($lane -eq 'work217') { Join-Path $run.FullName 'out' } else { $run.FullName }
        $s = $null
        try {
          Assert-PlainDirectory (Get-Item -LiteralPath $out -Force)
          $file = Get-Item -LiteralPath (Join-Path $out 'status.json') -Force
          if ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $s = [IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json
          }
        } catch { }
        $repo = if ($lane -eq 'work217') { Join-Path $run.FullName 'repo' } else { Join-Path $base 'repo' }
        if ($lane -eq 'work217' -or $s.scratch.path -is [string]) {
          [pscustomobject]@{ Issue = $issue; State = $s; Out = $out; Repo = $repo; Lane = $lane; Name = "$($job.Name)_$($run.Name)" }
        }
      }
    }
  }
}
function Get-RecordedTempScratch($runs, $temp) {
  $records = @{}
  foreach ($run in $runs) {
    $path = $run.State.scratch.path
    if ($path -isnot [string] -or -not $path) { continue }
    try {
      if ([IO.Path]::GetFullPath($path) -ne $path -or (Split-Path -Parent $path) -ne $temp) { continue }
    } catch { continue }
    $records[$path] += @($run)
  }
  return $records
}
function Get-ActiveLegacyIssues($runs) {
  $running = @($runs | Where-Object { $_.State.status -eq 'running' })
  if (-not $running.Count) { return }
  try {
    $commands = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object { $_.CommandLine } | ForEach-Object { $_.CommandLine })
  } catch {
    # Keep scratch reported as running when this PC cannot verify the old runner processes.
    $running.Issue
    return
  }
  foreach ($run in $running) {
    $paths = @($run.Out, $run.Repo, $run.State.scratch.path) | Where-Object { $_ } | ForEach-Object { [regex]::Escape($_) }
    if (@($commands -match (('(?:' + ($paths -join '|') + ')(?=[\\/"\s]|$)'))).Count) { $run.Issue; continue }
    if ($run.Lane -ne 'work217') {
      $laneLock = $null
      try { $laneLock = Open-CleanupLock ($run.Repo + '.checkout.lock') $true }
      catch { $run.Issue }
      finally { if ($laneLock) { $laneLock.Dispose() } }
    }
  }
}
function Clear-WorkRunRepos($runs, $mirror, $dryRun, $now, $temp, $salvageRoot, $activeLegacy) {
  foreach ($run in $runs) {
    $repo = Get-Item -LiteralPath $run.Repo -Force -ErrorAction SilentlyContinue
    if (-not $repo) { continue }
    $issueLock = $null; $checkoutLock = $null; $reason = ''
    try {
      Assert-PlainDirectory $repo.Parent
      $issueLock = Open-CleanupLock (Issue-LockPath $run.Issue $temp) $dryRun
      $checkoutLock = Open-CleanupLock ($run.Repo + '.checkout.lock') $true
    } catch { $reason = 'run lock is held or could not be verified' }
    try {
      if (-not $reason -and ($activeLegacy -contains $run.Issue -or
          -not $run.State.finished -or $run.State.status -notin @('checked_push','unverified','partial','failed','no_changes'))) {
        $reason = 'run ending could not be verified or issue is active'
      }
      Clear-KeptCheckout $repo $mirror $dryRun $now $salvageRoot "work217_$($run.Name)" $reason
    } catch {
      if (-not (Skip-VanishedFolder $_ $repo)) { throw }
    } finally {
      if ($checkoutLock) { $checkoutLock.Dispose() }
      if ($issueLock) { $issueLock.Dispose() }
    }
  }
}
function Reserve-AutomaticRun($lock, $trigger, $now, $night, [switch]$Peek, [switch]$Resting) {
  # Automatic runs serialize across lanes. Record admission before cleaning so a killed run cannot be retried in a loop.
  # -Peek only asks. -Resting settles the hour for a run that does not clean. Its time is ten minutes back, so a disk that
  # gets low right after it does not wait out the ten minutes that follow a real sweep.
  $lock.Position = 0
  $reader = New-Object IO.StreamReader($lock, $utf8, $false, 1024, $true)
  try { $line = $reader.ReadLine() } finally { $reader.Dispose() }
  $last = 0L; $lastNight = ''
  if ($line -match '^([0-9]{1,19}) (\d{8})$') { $last = [long]$Matches[1]; $lastNight = $Matches[2] }
  if ($trigger -eq '--nightly' -and $lastNight -eq $night) { return $false }
  # Below the floor a waiting lane can retry on its next poll. Otherwise keep the shared hourly allowance.
  $interval = if ($script:emergencyDisk) { 10 } else { 60 }
  if ($trigger -ne '--nightly' -and $last -gt $now.AddMinutes(-$interval).Ticks) { return $false }
  if ($Peek) { return $true }
  if ($trigger -eq '--nightly') { $lastNight = $night } else { $last = $now.AddMinutes($(if ($Resting) { -10 } else { 0 })).Ticks }
  if (-not $lastNight) { $lastNight = '00000000' }
  $lock.Position = 0
  $buffer = $utf8.GetBytes("$last $lastNight")
  $lock.Write($buffer, 0, $buffer.Length)
  $lock.SetLength($buffer.Length)
  $lock.Flush()
  return $true
}
function Set-JanitorBackoff($path, $now, $freed, $free, $deep) {
  if (-not (Test-PlainResumeFile $path)) { Log "sweep rest not recorded: $path is not a plain file"; return }
  Assert-PlainDirectory ([IO.FileInfo]::new($path).Directory)
  if ($freed -ge 100MB) { if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }; return }
  # A new file takes the record's name. Writing into the old one would also change whatever else is linked to it.
  $record = "$($now.Ticks) $freed $free $(if ($deep) { 'deep' } else { 'light' })"
  Write-JanitorResume $path @($record)
  if ([IO.File]::ReadAllText($path).Trim() -cne $record) { throw "$path still has its old content" }
  Log ('sweep rest: this full sweep freed {0:N1} MB; hourly sweeps rest for 6 hours unless space drops' -f ($freed / 1MB))
}
function Test-JanitorGpuClaim([switch]$SoloOnly) {
  if (-not $automatic) { return $false }
  # gpu_slots.js empties claims on release. An unreadable claim is treated as active. Only the solo claim matters now
  # (issue 3192); -SoloOnly stays for older callers.
  try {
    $file = Get-Item -LiteralPath (Join-Path $root 'gpu_solo') -Force -ErrorAction SilentlyContinue
    if (-not $file) { return $false }
    return [bool][IO.File]::ReadAllText($file.FullName).Trim()
  } catch { return $true }
}
function Test-JanitorSolo {
  # Issue 3192 (Board, Dec 7 2026): removing files does not need the GPU. A GPU claim, solo or shared, never stops or
  # defers a removal (every 15-minute run was skipped behind back-to-back solo claims while 198 GB of Neon worktrees
  # piled up). While a solo frame-time step is live the janitor runs at idle CPU priority, so a timed frame does not wait
  # on it, and skips only the heavy Git work (nightly repack and GC, the relay mirror trim). True while a solo claim is live.
  $solo = Test-JanitorGpuClaim -SoloOnly
  if ($solo -ne [bool]$script:soloYielded) {
    $script:soloYielded = $solo
    $class = if ($solo) { 'Idle' } else { 'Normal' }
    try {
      [Diagnostics.Process]::GetCurrentProcess().PriorityClass = [Diagnostics.ProcessPriorityClass]$class
      $how = "$($class.ToLowerInvariant()) priority"
    } catch { $how = "the same priority ($($_.Exception.Message))" }
    if ($solo) { Log "GPU solo claim active: cleanup continues at $how; heavy Git upkeep waits for a run without one" }
    else { Log "GPU solo claim released: cleanup continues at $how" }
  }
  return $solo
}
function Step-JanitorGpu { $null = Test-JanitorSolo }
function Open-JanitorLock($path, $wait) {
  $deadline = [DateTime]::UtcNow.AddMinutes(10)
  while ($true) {
    try { return Open-CleanupLock $path }
    catch [IO.IOException] {
      if (-not $wait -or -not (Test-Path -LiteralPath $path -PathType Leaf) -or [DateTime]::UtcNow -ge $deadline) { throw }
      Start-Sleep -Seconds 1
    }
  }
}
# Issue 1180 run 8 (Board, Nov 20): names only our tools create. A runner GUID, run_parity.js mkdtemp (6 characters) and
# manifest_merge.py mkdtemp (8 characters). Agent-chosen names never match; they go to Ryan as a one-off list.
$legacyScratch = '\A(?:voidsworn-run-(?:(?<issue>[1-9][0-9]*)-)?[0-9a-f]{32}|voidsworn-parity-[A-Za-z0-9]{6}|stage7-checked-[A-Za-z0-9_][A-Za-z0-9_-]*-[a-z0-9_]{8})\z'
function Get-RelayReceipts($mirror, $dryRun, [switch]$Relay1Fallback) {
  $relayMirror = Join-Path (Split-Path -Parent $mirror) 'relay-mirror.git'
  if ($Relay1Fallback) {
    # Only try the frozen origin for bytes the normal proof could not find. Audit Dec 8: this no longer waits for the
    # old mirror to be gone, because a job's relay-1 proof (Update-RelayMirror) remakes relay-mirror.git with one branch.
    return ,(Read-Relay1GitHubBlobs $relayMirror $dryRun)
  }
  # Receipts are committed blobs, not loose objects. Live cleanup counts only tips still advertised by their origin.
  # Read again whenever the relay refs differ from the last read (review of PR 1592: the relay sweep's child or another
  # runner can fetch and prune the mirror between two folders).
  $refs = @(Read-CleanupGit @('--git-dir',$mirror,'for-each-ref','--format=%(objectname) %(refname)','refs/heads/board/pc-out-*'))
  if ($gitExit -ne 0) { throw 'relay branches could not be read' }
  if ($refs.Count -and -not $dryRun) {
    $live = Read-OriginRelayRefs 'refs/heads/board/pc-out-*' -Legacy
    $refs = @(Select-ConfirmedRelayRefs $refs $live)
  }
  # Issue 1657: the private relay repo's own mirror (relay-mirror.git beside the shared one), branches pc-out-*.
  # Dec 7 2026: new relays go to voidsworn-relay-2 (relay2-mirror.git); both relay repos count.
  $relay2Mirror = Join-Path (Split-Path -Parent $mirror) 'relay2-mirror.git'
  $relayRefs = @(); $relay2Refs = @()
  foreach ($second in @($false, $true)) {
    $m = if ($second) { $relay2Mirror } else { $relayMirror }
    if (-not (Test-Path -LiteralPath (Join-Path $m 'HEAD'))) { continue }
    Assert-PlainDirectory (Get-Item -LiteralPath $m -Force)
    $got = @(Read-CleanupGit @('--git-dir',$m,'for-each-ref','--format=%(objectname) %(refname)','refs/heads/pc-out-*'))
    if ($gitExit -ne 0) { throw 'relay repo branches could not be read' }
    if ($got.Count -and -not $dryRun) {
      # Confirm every local ref against one fresh origin advertisement under the private relay writers' lock.
      $live = Read-OriginRelayRefs 'refs/heads/pc-out-*' -Second:$second
      $got = @(Select-ConfirmedRelayRefs $got $live)
    }
    if ($second) { $relay2Refs = $got } else { $relayRefs = $got }
  }
  $key = ($refs + @('relay') + $relayRefs + @('relay2') + $relay2Refs) -join "`n"
  if ($null -ne $script:relayReceipts -and $script:relayReceiptsKey -ceq $key) { return ,$script:relayReceipts }
  $set = New-Object 'Collections.Generic.HashSet[string]'
  Add-RelayReceiptObjects $set $mirror $refs
  Add-RelayReceiptObjects $set $relayMirror $relayRefs
  Add-RelayReceiptObjects $set $relay2Mirror $relay2Refs
  $script:relayReceipts = $set; $script:relayReceiptsKey = $key
  return ,$set
}
# helper_clone.ps1's own small files at the top of a helper folder (lease, attempt ID, commit, ship copy record): they
# describe the folder and hold no results, so they never keep it (issue 1180, PR 1275).
$helperBookkeeping = @('.voidsworn-run-active', '.voidsworn-attempt-active', 'attempt.txt', 'repo_commit.txt', 'ships_copied.txt')
function Remove-HelperFolder($dir, $lease) {
  # Everything but the lease goes while the janitor still holds it. Then the lease file and the empty folder go without
  # recursion: if a new run took the lease or wrote anything in that moment, the delete fails and the folder is kept.
  $leasePath = Join-Path $dir.FullName '.voidsworn-run-active'
  foreach ($item in @($dir.EnumerateFileSystemInfos())) {
    if ($item.FullName -eq $leasePath) { continue }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if ($item -is [IO.DirectoryInfo]) { Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop }
    else { Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop }
  }
  if ($lease) { $lease.Dispose(); [IO.File]::Delete($leasePath) }
  [IO.Directory]::Delete($dir.FullName, $false)
}
function Get-ShipCloneReason($jobDir, $checkout) {
  # The general helper rules cannot remove a ship clone. Only the separate ship proof below may do so.
  if (-not $checkout.FullName.Equals((Join-Path $jobDir.FullName 'repo'), [StringComparison]::OrdinalIgnoreCase)) { return '' }
  $receipt = Join-Path (Join-Path $jobDir.FullName 'out') 'result.txt'
  $item = Get-Item -LiteralPath $receipt -Force -ErrorAction SilentlyContinue
  if (-not ($item -is [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return '' }
  $first = ''
  try { $first = [string](Get-Content -LiteralPath $receipt -TotalCount 1) } catch { return 'ship receipt unreadable, so the clone may still be needed for its publish' }
  if ($first -match '\Astart \S+ \S+ \S+') { return 'a ship clone waits for its publish or the abandoned ship checkout proof' }
  return ''
}
function Assert-HelperCheckout($dir, $checkout, $mirror) {
  $ship = Get-ShipCloneReason $dir $checkout
  if ($ship) { throw "checkout $($checkout.FullName): $ship" }
  try { Assert-NoGitLocalState $checkout.FullName; Assert-NoLiveWorktree $checkout.FullName; $state = Get-RepoCleanupState $checkout.FullName $mirror '' $false $true }
  catch { throw "checkout $($checkout.FullName) is not rebuildable: $($_.Exception.Message)" }
  # Superseded ship or gen files are only candidates; this path has no checked archive.
  if ($state.Superseded.Count) { throw "checkout $($checkout.FullName) holds $($state.Superseded.Count) ship or gen files that differ from the shared build" }
}
function Test-RelayedResults($dir, $mirror, $finishedHelper, $dryRun) {
  # A helper folder goes only when (1) every file in its out folders is a blob committed on a board/pc-out relay branch
  # and (2) everything else in it is a checkout Git shows as rebuildable with all history pushed. Anything else keeps the
  # folder and is listed for the Board.
  $whole = $dir.Name -match '^opus[1-9][0-9]*out'
  $outFiles = @(); $topFiles = @(); $other = @(); $checkouts = @()
  Assert-NotPaidTakes $dir
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  # A Git checkout inside an out folder (job_head attempts keep theirs in out_*) is not a result: it gets the same Git
  # proof as a checkout beside out, and its files and pack are never hashed as output (DRY2 on the PC hashed a 16.25 GB
  # pack under opus1235\out_*\new\.git; Artoo on PR 1592).
  $collectOut = {
    param($top)
    $files = @(); $walk = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'; $walk.Push($top)
    while ($walk.Count) {
      $d = $walk.Pop()
      Assert-NotPaidTakes $d
      foreach ($item in $d.EnumerateFileSystemInfos()) {
        if ($item -is [IO.DirectoryInfo]) {
          if ((Test-Path -LiteralPath (Join-Path $item.FullName '.git') -PathType Container)) { $script:outCheckouts += $item }
          else { $walk.Push($item) }
        } elseif ($d.FullName -eq $dir.FullName -and $item.Name -eq '.voidsworn-run-active') {
          # The lease a live run holds on a whole out folder is the janitor's own, not a result (CI on 5ff6f4ab).
          continue
        } elseif ($d.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z' -and $item.Name -eq '.voidsworn-attempt-active') {
          continue
        } else { $files += $item }
      }
    }
    return $files
  }
  $script:outCheckouts = @()
  if ($whole) { $outFiles = @(& $collectOut $dir) }
  else {
    foreach ($item in $dir.EnumerateFileSystemInfos()) {
      if ($item -is [IO.DirectoryInfo] -and $item.Name -like 'out*') { $outFiles += @(& $collectOut $item) }
      elseif ($item -is [IO.DirectoryInfo]) { $pending.Push($item) }
      elseif ($helperBookkeeping -contains $item.Name) { continue }
      elseif ($finishedHelper) { $topFiles += $item }
      else { $other += $item }
    }
    while ($pending.Count) {
      $sub = $pending.Pop()
      Assert-NotPaidTakes $sub
      if ((Test-Path -LiteralPath (Join-Path $sub.FullName '.git') -PathType Container)) { $checkouts += $sub; continue }
      foreach ($item in $sub.EnumerateFileSystemInfos()) {
        if ($item -is [IO.DirectoryInfo]) { $pending.Push($item) } else { $other += $item }
      }
    }
  }
  $checkouts += $script:outCheckouts
  if (-not $outFiles.Count) { throw 'no out folder to prove the results were relayed' }
  $outFiles += $topFiles
  # A file over GitHub's 100 MB limit can never be a blob on a relay branch, so it counts as not relayed without being read
  # (DRY3 on the PC spent about 250 s per opus1434 folder hashing 2 GB videos that keep the folder anyway).
  $missing = 0; $all = $outFiles.Count
  foreach ($file in @($outFiles | Where-Object { $_.Length -gt 100MB })) {
    $missing++
    Log "helper file not on a relay branch: $($file.FullName) ($($file.Length) bytes; over GitHub's 100 MB file limit, not read)"
  }
  $outFiles = @($outFiles | Where-Object { $_.Length -le 100MB })
  $receipts = Get-RelayReceipts $mirror $dryRun
  $hashes = @()
  if ($outFiles.Count) { $hashes = @(Salvage-Git @('--git-dir',$mirror,'hash-object','--no-filters','--stdin-paths') @($outFiles | ForEach-Object { $_.FullName })) }
  if ($hashes.Count -ne $outFiles.Count) { throw 'result hashes could not be read' }
  $relay1 = $null; $triedRelay1 = $false; $relay1Error = ''
  for ($i = 0; $i -lt $outFiles.Count; $i++) {
    if ($receipts.Contains($hashes[$i])) { continue }
    if (-not $triedRelay1) {
      try { $relay1 = Get-RelayReceipts $mirror $dryRun -Relay1Fallback }
      catch { $relay1Error = ". $($_.Exception.Message)" }
      $triedRelay1 = $true
    }
    if ($null -ne $relay1 -and $relay1.Contains($hashes[$i])) { continue }
    $missing++
    Log "helper file not on a relay branch: $($outFiles[$i].FullName) ($($outFiles[$i].Length) bytes)"
  }
  if ($missing) { throw "results not all relayed: $missing of $all out files are not on a relay branch$relay1Error" }
  foreach ($file in ($other | Select-Object -First 20)) { Log "helper file outside out and outside a checkout: $($file.FullName) ($($file.Length) bytes)" }
  if ($other.Count) { throw "$($other.Count) files outside out are not in a rebuildable checkout" }
  foreach ($checkout in $checkouts) {
    Assert-HelperCheckout $dir $checkout $mirror
  }
}
function Assert-HelperScratchInactive($dir) {
  try { $lease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $true }
  catch { throw 'helper scratch lock is held or could not be verified' }
  if ($lease) { $lease.Dispose() }
}
# Report only. These folders are excluded from the cleanup inventory and the free-space tally.
function Get-BlockedFolderReport($path, $limit) {
  $row = [pscustomobject]@{ Path = $path; Owner = 'unknown'; Bytes = 0L; Partial = $false }
  try {
    $top = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    Assert-PlainDirectory $top
    $owner = Get-FolderOwner $top
    if ($owner) { $row.Owner = $owner }
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push($top)
    while ($pending.Count) {
      if ($script:clock.Elapsed.TotalSeconds -ge $limit) { $row.Partial = $true; break }
      $next = $pending.Pop()
      try {
        $next.Refresh()
        Assert-PlainDirectory $next
        foreach ($item in $next.EnumerateFileSystemInfos()) {
          if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
          if ($item -is [IO.DirectoryInfo]) { $pending.Push($item) }
          else { $row.Bytes += $item.Length }
        }
      } catch { $row.Partial = $true }
    }
  } catch { $row.Partial = $true }
  return $row
}
function Write-BlockedFolderReport($limit) {
  if (-not $script:blockedFolders.Count) { return }
  $rows = @(foreach ($path in $script:blockedFolders) { Get-BlockedFolderReport $path $limit })
  Log 'Blocked folders left in place. Sizes skip junctions and symbolic links and do not count as space freed.'
  foreach ($group in ($rows | Group-Object Owner | Sort-Object Count -Descending | Select-Object -First 5)) {
    $owner = $group.Name
    if ($owner -like 'S-1-*') {
      try {
        $account = [Security.Principal.SecurityIdentifier]::new($owner).Translate([Security.Principal.NTAccount]).Value
        $owner = "$account [$owner]"
      }
      catch {} # A deleted sandbox account may have only a SID.
    }
    $listed = ($group.Group | Measure-Object Bytes -Sum).Sum
    $partial = @($group.Group | Where-Object Partial).Count
    Log "cannot remove: owner $owner (folders $($group.Count), listed bytes $listed, incomplete sizes $partial)"
  }
  foreach ($row in ($rows | Sort-Object Bytes -Descending | Select-Object -First 10)) {
    $size = if (-not $row.Partial) { "$($row.Bytes) bytes" }
            elseif ($row.Bytes) { "at least $($row.Bytes) bytes" } else { 'size unavailable' }
    Log "cannot remove: $($row.Path) ($size, owner $($row.Owner))"
  }
}
function Clear-ScratchFolder($dir, $issue, $why, $hours, $temp, $now, $dryRun, $activeLegacy, [switch]$tempScratch, $records, $hasOwner, [switch]$legacy, [switch]$helper, $mirror) {
  $size = 'size unavailable'; $issueLock = $null; $helperLease = $null; $leaseBusy = $false; $mirrorLock = $null; $relayLock = $null; $relay2Lock = $null
  try {
    if ($helper) {
      # Taken first and held through the decision and the deletion, so helper_clone cannot start a run here meanwhile
      # (Artoo, PR 1275). A held lease keeps the folder once its size is logged.
      try { $helperLease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $true }
      catch { $leaseBusy = $true }
    }
    $busy = ''
    if ($issue -and $activeLegacy -contains $issue) { $busy = "issue #$issue has an active older runner" }
    elseif ($issue) {
      try { $issueLock = Open-CleanupLock (Issue-LockPath $issue $temp) $dryRun }
      catch { $busy = "issue #$issue lock is held or could not be verified" }
    }
    # TEMP scratch (owned or legacy) may hold selftest junctions to shared ships: each is removed as a link, never
    # followed, so its target does not matter (Board, R8 dry run). Helper folders still keep on any link.
    $scratchKind = $legacy -or $tempScratch
    $stats = Measure-CleanupDirectory $dir -AllowLinks:$scratchKind -AllowUnreadable:$scratchKind
    if ($helper) {
      $script:folderStats = @{ Dir = $dir.FullName; Stats = $stats }
      # A live run holds the lease even when the folder had none (review of PR 1592: an existing-only open returns no
      # handle, and a helper run could start while the folder is removed). Taken after the measure, so the new file is
      # not a touch; the process check below still runs after it is held.
      if (-not $dryRun -and -not $helperLease -and -not $leaseBusy) {
        try { $helperLease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $false }
        catch { $leaseBusy = $true }
      }
    }
    $size = Format-CleanupSize $stats
    if ($stats.Links.Count) { $size += ", $($stats.Links.Count) links not followed" }
    if ($stats.Unreadable.Count) {
      $size += ", $($stats.Unreadable.Count) folders another account owns cannot be removed and are not counted"
      foreach ($u in $stats.Unreadable) { $null = $script:blockedFolders.Add($u.FullName) }
    }
    $listed = Get-BoardKeepReason $dir.FullName
    if ($listed) { throw $listed }
    foreach ($link in ($stats.Links | Select-Object -First 5)) { Log "link not followed: $($link.FullName) -> $(Get-LinkTarget $link)" }
    foreach ($u in ($stats.Unreadable | Select-Object -First 5)) { Log "cannot remove: $($u.FullName) (another account owns it or it cannot be read; left in place)" }
    if ($leaseBusy) { throw 'a helper run holds this folder''s lease' }
    if ($dir.FullName -eq $env:PC_RUN_SCRATCH) { throw 'current runner scratch' }
    if ($busy) { throw $busy }
    if ($legacy -or $helper) { Assert-NoProcessUses $dir }
    $finishedHelper = $false
    if ($helper) {
      # A live run holds the mirror writers' lock from the relay and history proof through the removal, so no lane's
      # fetch or prune changes the refs that proof read (Artoo on PR 1592, 905a8504).
      if (-not $dryRun) {
        $mirrorLock = Open-MirrorWriterLock $mirror
        $relayLock = Open-CleanupLock (Join-Path $root 'relay-mirror.git.lock')
        $relay2Lock = Open-CleanupLock (Join-Path $root 'relay2-mirror.git.lock')
        # Capture after the helper lease is held, so creating the lease cannot look like a late file.
        $snapshot = Measure-CleanupDirectory (Get-Item -LiteralPath $dir.FullName -Force) -Snapshot
      }
      $done = Get-Item -LiteralPath (Join-Path $dir.FullName 'done.txt') -Force -ErrorAction SilentlyContinue
      $finishedHelper = $done -is [IO.FileInfo] -and -not ($done.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
        ([IO.File]::ReadAllText($done.FullName).Trim() -ceq 'PASS')
      Test-RelayedResults $dir $mirror $finishedHelper $dryRun
    }
    if ($legacy) {
      Assert-HelperScratchInactive $dir
    } elseif ($tempScratch) {
      if (-not $hasOwner -and -not $records) { throw 'name match without owner record' }
      $token = if ($hasOwner) { Read-ScratchOwner $dir.FullName }
      foreach ($run in $records) {
        if ($run.Issue -ne $issue) { throw 'runner status records disagree on the owning issue' }
        $record = $run.State.scratch
        # A record is proof only with the identity the runner writes (token and creation time) and a folder that still
        # carries that token: an old record must never authorize a new folder that later took its path (Artoo, PR 1252).
        if ($record.token -isnot [string] -or -not $record.token -or $record.created -isnot [string] -or -not $record.created) {
          throw 'runner status record lacks token or creation time'
        }
        if (-not $token) { throw 'runner status record names a folder without its ownership token' }
        if ($token -cne $record.token) { throw 'ownership token differs from runner status' }
        if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and
            [string]$dir.CreationTimeUtc.Ticks -ne $record.created) { throw 'recorded directory was replaced' }
      }
      Assert-HelperScratchInactive $dir
      $retry = Get-FailedScratchMarker $dir
      if ($retry -and $retry.LastWriteTimeUtc -gt $now.AddDays(-1)) { throw 'newest failed scratch kept for a retry for one day' }
    }
    if (-not $finishedHelper -and $stats.Latest -gt $now.AddHours(-$hours)) { throw "touched in the last $hours hours" }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if ($dryRun) { $action = 'would remove' }
    else {
      if ($stats.Links.Count) {
        Remove-CleanupLinks $stats.Links
        # Removing a link updates its parent folder's time, so only files and new links count as a change (CI on 3483c7cf).
        $after = Measure-CleanupDirectory $dir -AllowLinks -AllowUnreadable
        if ($after.Links.Count -or $after.FileLatest -gt $now.AddHours(-$hours)) { throw 'folder changed while its links were removed' }
      }
      if ($stats.Unreadable.Count) {
        Remove-CleanupReadable $dir $stats.Unreadable
        $action = "removed all but $($stats.Unreadable.Count) folders another account owns:"
      } elseif ($helper) {
        Assert-NoProcessUses $dir (Get-CommandLines)
        Step-JanitorGpu
        Assert-CleanupSnapshot $dir $snapshot
        Remove-HelperFolder $dir $helperLease; $helperLease = $null; $action = 'removed'
      }
      else { Remove-CleanupDirectory $dir; $action = 'removed' }
    }
    Add-WouldFree $stats
    $ageProof = if ($finishedHelper) { 'marked PASS' } else { "untouched for at least $hours hours" }
    Log "$action $($dir.FullName) ($size; $why, $ageProof)"
    if ($helper) { $script:helperGone = $true }
  } catch {
    if ($_.Exception.Message -eq "owned by another account: $($dir.FullName)") { $null = $script:blockedFolders.Add($dir.FullName) }
    $action = if ($dryRun) { 'would keep' } else { 'kept' }
    Log "$action $($dir.FullName) ($size; $($_.Exception.Message))"
  }
  finally {
    if ($relay2Lock) { $relay2Lock.Dispose() }
    if ($relayLock) { $relayLock.Dispose() }
    if ($mirrorLock) { $mirrorLock.Dispose() }
    if ($issueLock) { $issueLock.Dispose() }
    if ($helperLease) { $helperLease.Dispose() }
  }
}

# Issue 1396 (Ryan's typed OK in the Board thread, Nov 20; Artoo on #1396, Nov 22): job folder names. opus<N> with any
# suffix (opus1369b, opus1211_run6, opus1373probe2, opus1434o) and playtest folders pt<MMDD><letters> (pt1120c).
$helperJobName = '\Aopus(?<issue>[1-9][0-9]*)(?:[A-Za-z_-][A-Za-z0-9_-]*)?\z'
$playtestJobName = '\Apt[0-9]{4}[a-z]*\z'
$checkoutIdleHours = 6
function Write-LegacyJobRepos($root) {
  # Inventory only. The older layout never enters the attempt relay proof.
  foreach ($job in (Get-Item -LiteralPath $root -Force).EnumerateDirectories()) {
    if (($job.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        ($job.Name -notmatch $helperJobName -and $job.Name -notmatch $playtestJobName)) { continue }
    $out = Get-Item -LiteralPath (Join-Path $job.FullName 'out') -Force -ErrorAction SilentlyContinue
    $parents = @($job)
    if ($out -is [IO.DirectoryInfo] -and -not ($out.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      try { $parents += @($out.EnumerateDirectories('run_*') | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }) }
      catch { Log "legacy job inventory unavailable in $($out.FullName): $($_.Exception.Message)" }
    }
    foreach ($parent in $parents) {
      $repo = Get-Item -LiteralPath (Join-Path $parent.FullName 'repo') -Force -ErrorAction SilentlyContinue
      if ($repo -is [IO.DirectoryInfo] -and -not ($repo.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Log "legacy job repo (inventory only): $($repo.FullName)"
      }
    }
  }
}
function Find-JobCheckouts($dir) {
  # Every standalone Git checkout inside a job folder, at any depth (job_head attempts keep theirs inside out_*). Links
  # are never followed, and the search stops at a checkout, so a repository nested inside one is not a candidate.
  if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
  $found = @()
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($dir)
  while ($pending.Count) {
    $next = $pending.Pop()
    try { $subs = @($next.EnumerateDirectories()) } catch { continue }
    foreach ($sub in $subs) {
      if ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $git = Get-Item -LiteralPath (Join-Path $sub.FullName '.git') -Force -ErrorAction SilentlyContinue
      if ($git -is [IO.DirectoryInfo] -and -not ($git.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $found += $sub; continue }
      $pending.Push($sub)
    }
  }
  return $found
}
function Clear-JobCheckouts($dir, $issue, $temp, $now, $dryRun, $activeLegacy, $mirror) {
  # A job folder the whole-folder rule keeps (results not all relayed, pictures or logs beside them) can still hold big
  # repo checkouts. Only those go, and only when Git shows nothing in them beyond rebuildable install outputs (the import
  # cache, .import and .uid sidecars, ship and gen copies matching the shared build) with every local commit in the
  # mirror. out folders' results, pictures, glbs, logs and every file outside a checkout stay. The whole job folder must
  # be untouched for 6 hours, its lease and issue lock free and no running process naming it. HEAD and the Git status
  # of each checkout are logged before it is removed.
  $issueLock = $null; $lease = $null
  try {
    $checkouts = @(Find-JobCheckouts $dir)
    if (-not $checkouts.Count) { return }
    $listed = Get-BoardKeepReason $dir.FullName
    if ($listed) { throw $listed }
    # Measured before the lease is taken: creating a lease file must not count as a touch. Each checkout is measured again
    # just before its removal (Clear-KeptCheckout).
    # The helper rule's measure of this folder in this run, taken before any lease was created, is reused (issue 1396:
    # one walk of each job folder, not two).
    if ($script:folderStats -and $script:folderStats.Dir -eq $dir.FullName) { $stats = $script:folderStats.Stats }
    else { $stats = Measure-CleanupDirectory $dir -AllowLinks -AllowUnreadable }
    if ($stats.Latest -gt $now.AddHours(-$checkoutIdleHours)) { throw "job folder touched in the last $checkoutIdleHours hours" }
    # A live run takes the lease even when the folder has none yet (created, never deleted, so helper_clone's own
    # OpenOrCreate meets it held) and holds it through every removal: a helper run cannot start here meanwhile, which a
    # missing lease and an earlier process scan alone would not prove (Artoo on PR 1592). A dry run never creates it.
    try { $lease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $dryRun }
    catch { throw 'a helper run holds this folder''s lease' }
    if (-not $dryRun -and -not $lease) { throw 'job folder lease could not be taken' }
    if ($issue -and $activeLegacy -contains $issue) { throw "issue #$issue has an active older runner" }
    if ($issue) {
      try { $issueLock = Open-CleanupLock (Issue-LockPath $issue $temp) $dryRun }
      catch { throw "issue #$issue lock is held or could not be verified" }
    }
    Assert-NoProcessUses $dir
    if (Cleanup-Paused) { throw 'PC pause is active' }
    foreach ($checkout in $checkouts) {
      Step-JanitorGpu
      $head = @(Read-CleanupGit @('-C',$checkout.FullName,'rev-parse','HEAD'))
      $headText = if ($gitExit -eq 0 -and $head.Count) { $head[0] } else { 'unreadable' }
      $status = @(Read-CleanupGit @('-C',$checkout.FullName,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignored','--ignore-submodules=none'))
      $statusText = if ($gitExit -eq 0) { "$($status.Count) status lines" } else { 'status unreadable' }
      Log "job checkout record: $($checkout.FullName) HEAD $headText, $statusText"
      foreach ($line in ($status | Where-Object { $_ -notmatch '^!! "?godot/\.godot/' } | Select-Object -First 20)) { Log "job checkout status: $($checkout.FullName): $line" }
      # The strict rule: no salvage root, so local work, superseded ship files or anything not rebuildable keeps it.
      $ship = Get-ShipCloneReason $dir $checkout
      if ($ship) { Log "kept checkout retained: $($checkout.FullName) (0 bytes counted, not sized; $ship)"; continue }
      Clear-KeptCheckout $checkout $mirror $dryRun $now '' ''
    }
  } catch {
    $action = if ($dryRun) { 'would keep' } else { 'kept' }
    Log "job checkouts $action in $($dir.FullName) ($($_.Exception.Message))"
  } finally {
    if ($issueLock) { $issueLock.Dispose() }
    if ($lease) { $lease.Dispose() }
  }
}

function Test-ListsCheckouts($dir) {
  # Any attempt <job>\out_* with a checkouts.txt: the only folders the job head's relay proof can act on.
  try {
    foreach ($att in $dir.EnumerateDirectories('out_*')) {
      if (-not ($att.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Path -LiteralPath (Join-Path $att.FullName 'checkouts.txt') -PathType Leaf)) { return $true }
    }
  } catch { }
  return $false
}
function Invoke-JobRelayCleanup($dir, $issue, $temp, $dryRun, $activeLegacy) {
  # Issue 1396 (Board, Nov 22): a job's results are relayed after its tail has run, and no session runs dropcheckouts by
  # hand, so the janitor runs the job head's own proof (opus_job_head.ps1 dropjobs <job>, the same installed version)
  # for each job folder whose PASS attempts still list checkouts. It removes only what that proof clears (origin's relay
  # branch holds every out file byte for byte, PR 1600) and logs the rest as kept. The same checks as every other janitor
  # removal come first and hold through the call, a resumed removal included (Artoo on PR 1592): the Board keep list, the
  # job lease (taken even when missing, never created on a dry run), the issue lock, no running process naming the
  # folder, and the PC pause. A dry run passes dry: nothing removed or fetched.
  if (-not (Test-ListsCheckouts $dir)) { return }
  $head = Join-Path (Join-Path $PSScriptRoot 'jobs') 'opus_job_head.ps1'
  $issueLock = $null; $lease = $null
  try {
    if (-not (Test-Path -LiteralPath $head -PathType Leaf)) { throw "no job head at $head" }
    $listed = Get-BoardKeepReason $dir.FullName
    if ($listed) { throw $listed }
    try { $lease = Open-CleanupLock (Join-Path $dir.FullName '.voidsworn-run-active') $dryRun }
    catch { throw 'a helper run holds this folder''s lease' }
    if (-not $dryRun -and -not $lease) { throw 'job folder lease could not be taken' }
    if ($issue -and $activeLegacy -contains $issue) { throw "issue #$issue has an active older runner" }
    if ($issue) {
      try { $issueLock = Open-CleanupLock (Issue-LockPath $issue $temp) $dryRun }
      catch { throw "issue #$issue lock is held or could not be verified" }
    }
    Assert-NoProcessUses $dir
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $exe = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { 'powershell.exe' } else { 'pwsh' }
    $words = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $head, 'dropjobs', $dir.FullName)
    if ($dryRun) { $words += 'dry' }   # a bare word: -File reads a leading -- as a parameter name
    $ErrorActionPreference = 'Continue'
    $out = @(& $exe @words 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    foreach ($line in $out) { if ($line.Trim()) { Log "job relay: $line" } }
    if (-not $dryRun -and $code -eq 0) {
      $freed = @($out | Where-Object { $_ -match '\Arelay trim freed bytes: [1-9][0-9]{0,17}\z' })
      if ($freed.Count -eq 1) { Add-WouldFree @{ FreeBytes = [long]($freed[0] -replace '^relay trim freed bytes: ', '') } }
    }
    Log "job relay check exit $code in $($dir.FullName)"
  } catch {
    $action = if ($dryRun) { 'would keep' } else { 'kept' }
    Log "job relay checkouts $action in $($dir.FullName) ($($_.Exception.Message))"
  } finally {
    if ($issueLock) { $issueLock.Dispose() }
    if ($lease) { $lease.Dispose() }
  }
}
function Invoke-SlotLeftoverCleanup($dryRun, $capSeconds) {
  $head = Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1'
  if (-not [IO.File]::Exists($head)) { return }
  foreach ($slot in (Get-DeepChildren (Join-Path $root 'slots') '\Aslot_(?:gpu_[0-9]+|cpu)\z')) {
    Step-JanitorGpu
    if ($script:clock.Elapsed.TotalSeconds -ge $capSeconds -or (Test-DeepTarget)) { break }
    if (Cleanup-Paused) { Log 'slot leftovers stopped: PC pause is active'; break }
    if (-not [IO.Directory]::Exists((Join-Path $slot.FullName 'saved-leftovers'))) { continue }
    $exe = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { 'powershell.exe' } else { 'pwsh' }
    $words = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $head, 'slotleftovertrim', $slot.Name)
    if ($dryRun) { $words += 'dry' }
    $before = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      $out = @(& $exe @words 2>&1 | ForEach-Object { "$_" })
      foreach ($line in $out) {
        if (-not $dryRun -and $line -match '\Arelay trim freed bytes: ([1-9][0-9]{0,17})\z') {
          Add-WouldFree @{ FreeBytes = [long]$Matches[1] }
        } elseif ($line.Trim()) { Log "slot leftovers: $line" }
      }
    } finally { $ErrorActionPreference = $before }
  }
}

# Issue 3363: nominate only known output locations. Their names are not proof that their contents can go.
$finishedJobName = '\A(?:job|opus)(?<issue>[1-9][0-9]*)(?:[a-z_-][a-z0-9_-]*)?\z'
function Get-EndedOutputResult($jobHome) {
  return Get-CleanupEndedOutputResult $jobHome $now
}
function Get-FinishedOutputRows {
  foreach ($jobHome in (Get-DeepChildren $root $finishedJobName)) {
    $issue = [regex]::Match($jobHome.Name, $finishedJobName, 'IgnoreCase').Groups['issue'].Value
    try {
      Assert-PlainDirectory $jobHome
      if ((Test-Path -LiteralPath (Join-Path $jobHome.FullName 'ship_job_running.bat'))) { continue }
      $attempts = @($jobHome.EnumerateDirectories() | Where-Object { $_.Name -match '\Aout_\d{8}_\d{6}_\d+\z' })
      foreach ($scope in (@($jobHome) + $attempts)) {
        Assert-PlainDirectory $scope
        foreach ($dir in $scope.EnumerateDirectories()) {
          if ($dir.Name -match '\Ascratch(?:_old_[0-9]+)?\z') {
            [pscustomobject]@{ Kind = 'job scratch'; Dir = $dir; Home = $jobHome; Scope = $scope; Issue = $issue }
          }
          if ($dir.Name -notmatch '\A(?:out(?:_|$)|scratch(?:_|$))' -and -not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $project = if ($dir.Name -eq 'godot') { $dir.FullName } else { Join-Path $dir.FullName 'godot' }
            foreach ($cache in (Get-DeepChildren $project '\A\.godot\z')) {
              [pscustomobject]@{ Kind = 'job import cache'; Dir = $cache; Home = $jobHome; Scope = $scope; Issue = $issue }
            }
          }
          if ($dir.Name -eq '.godot') {
            [pscustomobject]@{ Kind = 'job import cache'; Dir = $dir; Home = $jobHome; Scope = $scope; Issue = $issue }
          }
        }
      }
    } catch { Log "kept job outputs in $($jobHome.FullName) ($($_.Exception.Message))" }
  }
  foreach ($stage in (Get-DeepChildren $root '\Arelay_stage_[a-z0-9_-]+\z')) {
    try {
      $pending = @($stage)
      for ($depth = 0; $depth -lt 4 -and $pending.Count; $depth++) {
        $pending = @(foreach ($parent in $pending) {
          Assert-PlainDirectory $parent
          foreach ($child in $parent.EnumerateDirectories()) {
            if ($child.Name -eq 'new') {
              $row = [pscustomobject]@{ Kind = 'export staging'; Dir = $child; Home = $stage; Scope = $parent; Issue = '' }
              # Emit to the caller, not into the breadth-first list.
              [pscustomobject]@{ Row = $row }
            } elseif (-not ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $child }
          }
        })
        $pending | Where-Object { $_.Row } | ForEach-Object { $_.Row }
        $pending = @($pending | Where-Object { -not $_.Row })
      }
    } catch { Log "kept export staging in $($stage.FullName) ($($_.Exception.Message))" }
  }
  foreach ($slot in (Get-DeepChildren (Join-Path $root 'slots') '\Aslot_(?:gpu_[0-9]+|cpu)\z')) {
    try {
      Assert-PlainDirectory $slot
      foreach ($archive in (Get-DeepChildren (Join-Path $slot.FullName 'saved-leftovers') '\A[0-9a-f]{32}\z')) {
        [pscustomobject]@{ Kind = 'quarantined slot'; Dir = $archive; Home = $slot; Scope = $archive; Issue = '' }
      }
    } catch { Log "kept quarantined slots in $($slot.FullName) ($($_.Exception.Message))" }
  }
}
function Test-RebuildableOutputFile($kind, $path) {
  if ($path -match '(?:^|/)\.git(?:/|$)') { return $false }
  if ($kind -eq 'job import cache') { return (Test-GeneratedImportFile $path) }
  if ($kind -eq 'export staging') { return $path -match '\.(?:exe|pck|dll|so|dylib|wasm|data)\z' }
  if ($path -match '(?:^|/)\.godot/(.+)$') { return (Test-GeneratedImportFile $Matches[1]) }
  return ($path -match '\.(?:glb|blend1|pck|exe)\z' -or
    $path -match '(?:^|/)(?:bakes?|bake_maps|textures?|temp|tmp)(?:/[^/]+)*/[^/]+\.(?:png|exr|tga|tiff?|jpe?g|webp)\z' -or
    $path -match '(?:^|/)[^/]*(?:albedo|basecolor|normal|roughness|metallic|emission|ambient_occlusion|_ao|_orm)[^/]*\.(?:png|exr|tga|tiff?|jpe?g|webp)\z')
}
function Read-OutputInventory($dir) {
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($dir)
  while ($pending.Count) {
    $next = $pending.Pop()
    Assert-PlainDirectory $next
    foreach ($entry in $next.EnumerateFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked output: $($entry.FullName)" }
      if ($entry.Name -eq '.git') { throw "nested Git metadata in output: $($entry.FullName)" }
      if ($entry -is [IO.DirectoryInfo]) { $pending.Push($entry) }
      else {
        # Capture both fields now, before the proof, rather than lazily after it.
        [pscustomobject]@{ FullName = $entry.FullName; Name = $entry.Name; Extension = $entry.Extension
          Attributes = $entry.Attributes; Length = $entry.Length; LastWriteTimeUtc = $entry.LastWriteTimeUtc }
      }
    }
  }
}
function Get-JobScratchPins($scope) {
  # Read the input records written by helper_clone and the job head, not the checkout's current HEAD.
  $pins = @(foreach ($name in 'repo_commit.txt','checkouts.txt','slots.txt') {
    $item = Get-Item -LiteralPath (Join-Path $scope.FullName $name) -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    $pattern = switch ($name) {
      'repo_commit.txt' { '\A([0-9a-f]{40})\z' }
      'checkouts.txt' { '\A[A-Za-z0-9_-]{1,40} ([0-9a-f]{40})\z' }
      'slots.txt' { '\A[A-Za-z0-9_-]{1,40} ([0-9a-f]{40}) .+\z' }
    }
    foreach ($line in ((Read-DeepFile $item.FullName) -split '\r?\n')) {
      if ($line -cnotmatch $pattern) { throw "invalid job pin record: $name" }
      $Matches[1]
    }
  })
  if (-not $pins.Count) { throw 'no recorded job pin' }
  $pins | Sort-Object -Unique
}
function Get-CleanupPublishedTips($step, [switch]$Relay2) {
  $source = Get-OriginRelayUrl -Legacy:(-not $Relay2) -Second:$Relay2
  $refs = Invoke-BoundedMirrorGit @('ls-remote','--heads',$source) 30 $step -NativeGit
  if ($refs.Code -ne 0) { throw "$step could not be checked on GitHub" }
  $tips = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  # Bounded Git returns individual lines on Windows and whole streams on Linux.
  foreach ($line in (($refs.Lines -join "`n") -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\trefs/heads/(?!board/pc-out-)\S+\z') { $null = $tips.Add($Matches[1]) }
  }
  return ,$tips
}
function Test-CleanupPublishedCommit($pin, $tips, [string[]]$stores) {
  # Issue 4092: stays strict for all ordinary active checkouts. Quarantined slot archives older than 48h
  # use the separate fail-closed closed-issue squash-merge proof path in opus_job_head.ps1 (slotquarantinetrim).
  if ($tips.Contains($pin)) { return $true }
  foreach ($store in $stores) {
    Assert-PlainDirectory (Get-Item -LiteralPath $store -Force)
    # A stale or local-only ref is not proof. Only a tip GitHub advertises now can prove ancestry.
    $ancestors = @(Read-CleanupGit @('--no-replace-objects','--git-dir',$store,'for-each-ref',"--contains=$pin",'--format=%(objectname)','refs/heads','refs/remotes'))
    if ($gitExit -eq 0 -and @($ancestors | Where-Object { $tips.Contains($_) } | Select-Object -First 1).Count) { return $true }
  }
  return $false
}
function Assert-JobScratchPinsPublished($pins, $mirror) {
  $tips = Get-CleanupPublishedTips 'job scratch pins'
  foreach ($pin in $pins) {
    if (-not (Test-CleanupPublishedCommit $pin $tips @($mirror))) {
      throw "job pin $pin is not confirmed on GitHub"
    }
  }
}
function Assert-JobScratchRelayed($row, $files, $mirror, $dryRun, [ref]$relayLock) {
  if (-not $files.Count -or @($files | Where-Object { $_.Length -gt 100MB -or $_.FullName -match '[\r\n]' }).Count) {
    throw 'scratch cannot be matched to relay blobs'
  }
  $reason = 'no relay for this run'
  foreach ($place in (Get-AttemptRelayPlaces $row.Scope $row.Home.Name $mirror)) {
    try {
      $store = $place.Mirror
      if (-not $place.Legacy) { $relayLock.Value = Open-CleanupLock ($store + '.lock') $dryRun }
      $leaf = "$($place.Leaf)/$($row.Dir.Name)"
      $tree = Get-DirectRelayTree $place.Branch $leaf $store $dryRun -Legacy:([bool]$place.Legacy)
      $hashes = @(Salvage-Git @('--git-dir',$store,'hash-object','--no-filters','--stdin-paths') @($files | ForEach-Object { $_.FullName }))
      if ($hashes.Count -ne $files.Count) { throw 'could not hash all scratch files' }
      for ($i = 0; $i -lt $files.Count; $i++) {
        $path = $files[$i].FullName.Substring($row.Dir.FullName.Length + 1).Replace('\','/')
        if ($tree["$leaf/$path"] -cne $hashes[$i]) { throw "scratch file not proven on the relay: $path" }
      }
      return "scratch matches confirmed relay pc-out-$($place.Branch)/$leaf"
    } catch {
      $reason = $_.Exception.Message
      if ($relayLock.Value) { $relayLock.Value.Dispose(); $relayLock.Value = $null }
    }
  }
  throw $reason
}
function Assert-OutputNotTracked($dir, $jobHome) {
  # An isolated cache does not need a checkout. Inside one, Git must say no tracked file is in the output scope.
  $repo = $dir.Parent
  while ($repo -and $repo.FullName.StartsWith($jobHome.FullName, [StringComparison]::OrdinalIgnoreCase)) {
    $gitDir = Get-Item -LiteralPath (Join-Path $repo.FullName '.git') -Force -ErrorAction SilentlyContinue
    if ($gitDir) {
      if ($gitDir -isnot [IO.DirectoryInfo] -or ($gitDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'cache checkout has linked or external Git metadata' }
      $rel = $dir.FullName.Substring($repo.FullName.Length + 1).Replace('\','/')
      $tracked = @(Read-CleanupGit @('-C',$repo.FullName,'ls-files','--',":(top,literal)$rel"))
      if ($gitExit -ne 0 -or $tracked.Count) { throw 'cache could contain tracked files' }
      return
    }
    if ($repo.FullName -ieq $jobHome.FullName) { return }
    $repo = $repo.Parent
  }
}
function Remove-ProvenOutputFiles($dir, $before) {
  # Never recursively delete a tree after a proof. Only the checked files go, and folders must be empty.
  $seen = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($file in $before) { $seen.Add($file.FullName, $file) }
  $after = @(Read-OutputInventory (Get-Item -LiteralPath $dir.FullName -Force))
  if ($after.Count -ne $seen.Count) { throw 'output inventory changed during proof' }
  foreach ($file in $after) {
    if (-not $seen.ContainsKey($file.FullName) -or $file.Length -ne $seen[$file.FullName].Length -or
        $file.LastWriteTimeUtc -ne $seen[$file.FullName].LastWriteTimeUtc) { throw 'output files changed during proof' }
  }
  $dirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $null = $dirs.Add($dir.FullName)
  # Include empty subfolders, but never follow a folder link.
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($dir)
  while ($pending.Count) {
    foreach ($child in $pending.Pop().EnumerateDirectories()) {
      if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked directory appeared during proof' }
      $null = $dirs.Add($child.FullName); $pending.Push($child)
    }
  }
  foreach ($file in $after) {
    $item = Get-Item -LiteralPath $file.FullName -Force
    Assert-PlainDirectory $item.Directory
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $file.Length -ne $item.Length -or $file.LastWriteTimeUtc -ne $item.LastWriteTimeUtc) { throw 'output file changed before removal' }
    Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop
  }
  foreach ($path in ($dirs | Sort-Object Length -Descending)) { [IO.Directory]::Delete($path, $false) }
}
function Invoke-QuarantinedSlotCleanup($row, $dryRun) {
  Step-JanitorGpu
  if (Cleanup-Paused) { throw 'PC pause is active' }
  $head = Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1'
  $exe = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { 'powershell.exe' } else { 'pwsh' }
  $mode = if ($dryRun) { 'dry' } else { 'live' }
  $before = $ErrorActionPreference
  try {
    $ErrorActionPreference = 'Continue'
    $lines = @(& $exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $head slotquarantinetrim $row.Home.Name $row.Dir.Name $mode $now.ToString('o') 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    foreach ($line in $lines) {
      if ($line -cmatch '\Aslot quarantine freed bytes: ([0-9]{1,17})\z' -and $code -eq 0) { Add-WouldFree @{ FreeBytes = [long]$Matches[1] } }
      elseif ($line.Trim()) { Log $line }
    }
    if ($code -ne 0) { throw "slot proof exited with code $code" }
  } finally { $ErrorActionPreference = $before }
}
function Test-ExportStageRelay($row, $files, $dryRun) {
  $stageJob = $row.Home.Name.Substring('relay_stage_'.Length)
  $packet = $row.Scope
  $hint = $null
  while ($packet) {
    $receipt = Get-Item -LiteralPath (Join-Path $packet.FullName 'relay_receipt.txt') -Force -ErrorAction SilentlyContinue
    $hint = Get-Item -LiteralPath (Join-Path $packet.FullName 'relay_branch.txt') -Force -ErrorAction SilentlyContinue
    if ($receipt -or $hint -or $packet.FullName -eq $row.Home.FullName) { break }
    $packet = $packet.Parent
  }
  if (-not ($receipt -or $hint)) {
    $packet = $row.Dir
    $receipt = Get-Item -LiteralPath (Join-Path $packet.FullName 'relay_receipt.txt') -Force -ErrorAction SilentlyContinue
  }
  if ($receipt) {
    $line = Read-DeepFile $receipt.FullName
    if ($line -notmatch '\A(board|relay2?)/pc-out-([a-z0-9._-]+) ([a-z0-9._-]+(?:/[a-z0-9._-]+)*)\z' -or $line.Contains('..')) { throw 'invalid export relay receipt' }
    $where = $Matches[1]; $job = $Matches[2]; $tree = $Matches[3]
    if ($job -notmatch ('\A(?:opus|job)?' + [regex]::Escape($stageJob) + '(?![0-9])')) { throw 'receipt names a different job' }
  } elseif ($hint) {
    # The staged relay publishes under the stage issue and packet leaf, which may differ from the job's init hint.
    # The hint itself must match bytes at that exact relay location, like the other evidence below.
    $receipt = $hint; $where = 'relay2'; $job = $stageJob; $tree = $packet.Name
    if ($tree -notmatch '\A[a-z0-9_-]+\z') { throw 'invalid staged packet name' }
  } else { throw 'no export relay receipt' }
  $legacy = $where -eq 'board'; $second = $where -eq 'relay2'
  $store = if ($legacy) { Repo-Mirror } elseif ($second) { Join-Path $root 'relay2-mirror.git' } else { Join-Path $root 'relay-mirror.git' }
  $relayLock = $null
  try {
    Assert-PlainDirectory (Get-Item -LiteralPath $store -Force)
    if ($legacy -and -not $dryRun) { $relayLock = Open-MirrorWriterLock $store }
    elseif (-not $legacy) { $relayLock = Open-CleanupLock ($store + '.lock') $dryRun }
    $null = Get-EndedOutputResult $packet
    $logs = @($packet.EnumerateFiles() | Where-Object { $_.Name -match '^(?:status|result|export[^/]*|done)\.(?:txt|log)$|\.log$' })
    $exeLogs = Join-Path $packet.FullName 'exe'
    if ([IO.Directory]::Exists($exeLogs)) {
      $logDir = Get-Item -LiteralPath $exeLogs -Force
      Assert-PlainDirectory $logDir
      $logs += @($logDir.EnumerateFiles() | Where-Object { $_.Name -match '^(?:g2_export_log|export_call)\.txt$|\.log$' })
    }
    if (-not @($logs | Where-Object { $_.Name -ne 'done.txt' }).Count) { throw 'no export log in the relay packet' }
    $meta = [Collections.Generic.List[object]]::new()
    $meta.Add($receipt)
    foreach ($log in $logs) { $meta.Add($log) }
    $hasBuild = $false
    $checkouts = Get-Item -LiteralPath (Join-Path $packet.FullName 'checkouts.txt') -Force -ErrorAction SilentlyContinue
    if ($checkouts -and (Read-DeepFile $checkouts.FullName) -match '(?m)^new [0-9a-f]{40}\r?$') {
      # Dec 8 packet copies also included the relay-safe subset of the pinned new/ checkout (no .git), not just builds.
      # Treat this as an export scope only if the pin record itself matches the relay. Every other file still needs proof.
      $meta.Add($checkouts); $hasBuild = $true
    }
    foreach ($file in $files) {
      $rel = $file.FullName.Substring($row.Dir.FullName.Length + 1).Replace('\','/')
      if (Test-RebuildableOutputFile 'export staging' $rel) {
        if ($file.Extension -in @('.exe','.pck')) { $hasBuild = $true }
      } else { $meta.Add($file) }
    }
    if (-not $hasBuild) { throw 'no exported executable, pack or staged export checkout record' }
    $records = @($meta | Sort-Object FullName -Unique)
    foreach ($file in $records) {
      if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked export evidence: $($file.Name)" }
      if ($file.FullName -match '[\r\n]') { throw 'export evidence path contains a newline' }
    }
    # One Git hash batch for the whole packet. The Dec 8 new/ copies had over 11,000 small files each.
    $hashes = @(Salvage-Git @('--git-dir',$store,'hash-object','--no-filters','--stdin-paths') @($records | ForEach-Object { $_.FullName }))
    if ($hashes.Count -ne $records.Count) { throw 'could not hash all export evidence' }
    $branch = if ($legacy) { "refs/heads/board/pc-out-$job" } else { "refs/heads/pc-out-$job" }
    # A Board staged relay can append the run name to the issue branch. A prefix is only a search hint, never proof.
    $explicit = $receipt.Name -eq 'relay_receipt.txt'
    $pattern = if ($explicit) { $branch } else { "$branch*" }
    $tips = Read-OriginRelayRefs $pattern -Legacy:$legacy -Second:$second
    $bad = 'no confirmed relay tip has the staged packet'
    foreach ($ref in ($tips.Keys | Sort-Object)) {
      if ($ref -cne $branch -and ($explicit -or $ref -notmatch ('\A' + [regex]::Escape($branch) + '(?![0-9])'))) { continue }
      $tip = $tips[$ref]
      $leaf = @(Read-CleanupGit @('--git-dir',$store,'ls-tree','--full-tree',$tip,'--',$tree))
      if ($gitExit -ne 0 -or -not $leaf.Count) { continue }
      $entries = @(Read-CleanupGit @('--git-dir',$store,'-c','core.quotepath=false','ls-tree','-r',$tip,'--',"$tree/"))
      if ($gitExit -ne 0) { continue }
      $proof = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
      foreach ($entry in $entries) {
        if ($entry -cmatch '^100(?:644|755) blob ([0-9a-f]{40})\t(.+)$') { $proof[$Matches[2]] = $Matches[1] }
      }
      $missing = ''
      for ($i = 0; $i -lt $records.Count; $i++) {
        $rel = $records[$i].FullName.Substring($packet.FullName.Length + 1).Replace('\','/')
        if (-not $proof.ContainsKey("$tree/$rel") -or $proof["$tree/$rel"] -cne $hashes[$i]) { $missing = $rel; break }
      }
      if (-not $missing) { return "ended export; receipt, logs and staged files match $where $ref at $tip" }
      $bad = "file not proven on the export relay: $missing"
    }
    throw $bad
  } finally { if ($relayLock) { $relayLock.Dispose() } }
}
function Assert-EndedOutputIdle($row, $processes) {
  foreach ($dir in @($row.Home,$row.Scope,$row.Dir)) {
    Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
  }
  $targets = @($row.Home,$row.Scope,$row.Dir)
  $stageRoot = $null
  if ($row.Kind -eq 'export staging' -and $row.Scope.FullName -ine $row.Home.FullName) {
    $targets = @($row.Scope,$row.Dir)
    $stageRoot = $row.Home
  }
  Assert-NoCleanupScriptReference $root $targets @($row.Home.FullName,$row.Scope.FullName) $processes $stageRoot $now
  if ($stageRoot) {
    $stagePattern = [regex]::Escape($stageRoot.FullName.Replace('\','/')) + '(?=$|[/]?[\s"''])'
    foreach ($process in $processes) {
      if ("$($process.Line) $($process.Image)".Replace('\','/') -match $stagePattern) { throw 'a running process names the export staging root' }
    }
  }
  $processTargets = $targets
  $attemptContext = Get-CleanupAttemptContext $targets
  if ($attemptContext -and (Test-EndedCleanupAttempt $attemptContext.Attempt $processes $now) -and
      (Test-CleanupAttemptLeasePresent $attemptContext.Attempt)) {
    $processTargets = @($targets | Where-Object { $_.FullName -ine $attemptContext.JobHome.FullName })
  }
  foreach ($target in $processTargets) { Assert-NoProcessUses $target $processes }
  if ($attemptContext -and (Test-CleanupProcessNamesAttempt $attemptContext.Attempt $processes)) {
    throw "a running process names this attempt ($($attemptContext.Attempt.Name))"
  }
  if (Cleanup-Paused) { throw 'PC pause is active' }
}
function Invoke-FinishedOutputCleanup($dryRun, $limit) {
  $rows = @(Get-FinishedOutputRows | Sort-Object @{Expression={$_.Dir.LastWriteTimeUtc}}, @{Expression={$_.Dir.FullName}})
  foreach ($row in $rows) {
    if (Test-DeepTarget) { break }
    if ($script:clock.Elapsed.TotalSeconds -ge $limit) { Log 'time cap: finished job outputs remain to be checked'; break }
    Step-JanitorGpu
    $script:cleanupKind = 'finished ' + $row.Kind
    $size = 'not sized'; $lease = $null; $issueLock = $null; $codeLock = $null; $relayLock = $null
    try {
      if (Get-BoardKeepReason $row.Home.FullName) { throw 'on the Board keep list' }
      $processes = Get-CommandLines
      Assert-EndedOutputIdle $row $processes
      if ($row.Kind -eq 'quarantined slot') {
        Invoke-QuarantinedSlotCleanup $row $dryRun
        continue
      }
      $attemptContext = Get-CleanupAttemptContext @($row.Home, $row.Scope, $row.Dir)
      $useAttemptLease = $false
      if ($attemptContext -and (Test-EndedCleanupAttempt $attemptContext.Attempt $processes $now)) {
        if (Test-CleanupAttemptLeasePresent $attemptContext.Attempt) {
          $useAttemptLease = $true
        }
        $donor = Get-CleanupResumeDonorAttempt $attemptContext.JobHome $attemptContext.Attempt $processes $now
        if ($donor -and $donor.FullName -ieq $attemptContext.Attempt.FullName) {
          throw 'newest ended attempt with finished .godot import kept as resume donor while sibling runs (issue 3394)'
        }
      }
      if ($row.Issue) {
        if ($activeLegacy -contains $row.Issue) { throw 'an older runner still holds the issue' }
        $issueLock = Open-CleanupLock (Issue-LockPath $row.Issue $temp) $dryRun
      }
      if ($useAttemptLease) {
        $attemptLeasePath = Join-Path $attemptContext.Attempt.FullName '.voidsworn-attempt-active'
        try { $lease = Open-ExistingCleanupLock $attemptLeasePath $dryRun }
        catch { throw "attempt lease is held or could not be opened ($($_.Exception.Message))" }
      } else {
        $lease = Open-CleanupLock (Join-Path $row.Home.FullName '.voidsworn-run-active') $dryRun
      }
      if ($test -and $useAttemptLease -and $env:PC_TEST_AFTER_ATTEMPT_LEASE_TARGET -and $env:PC_TEST_AFTER_ATTEMPT_LEASE_SIBLING -and
          ($attemptContext.Attempt.FullName -ieq $env:PC_TEST_AFTER_ATTEMPT_LEASE_TARGET)) {
        $lateSib = $env:PC_TEST_AFTER_ATTEMPT_LEASE_SIBLING
        $null = [IO.Directory]::CreateDirectory($lateSib)
        [IO.File]::WriteAllText((Join-Path $lateSib 'status.txt'), "[12/08/2026 15:55:00] job start`r`n")
      }
      $dir = $row.Dir
      $files = @(Read-OutputInventory $dir)
      $stats = Measure-CleanupDirectory $dir
      $size = Format-CleanupSize $stats
      if ($row.Kind -eq 'export staging') { $why = Test-ExportStageRelay $row $files $dryRun }
      else {
        $ended = Get-EndedOutputResult $row.Scope
        $why = "job ended $($ended.Time.ToString('o'))"
        Assert-OutputNotTracked $dir $row.Home
        foreach ($file in $files) {
          $rel = $file.FullName.Substring($dir.FullName.Length + 1).Replace('\','/')
          if (-not (Test-RebuildableOutputFile $row.Kind $rel)) { throw "not a rebuildable output: $rel" }
        }
        if ($row.Kind -eq 'job scratch') {
          $pins = @(Get-JobScratchPins $row.Scope)
          if (-not $dryRun) { $codeLock = Open-MirrorWriterLock $mirror }
          Assert-JobScratchPinsPublished $pins $mirror
          $why += "; GitHub pin $($pins -join ', ')"
          if ($ended.State -eq 'FAILED' -and $ended.Time -lt $now.AddHours(-24)) {
            $why += '; FAILED more than 24 hours ago'
          } else {
            try { $why += '; ' + (Assert-JobScratchRelayed $row $files $mirror $dryRun ([ref]$relayLock)) }
            catch { throw "$($ended.State) scratch has no exact match on a confirmed relay ($($_.Exception.Message))" }
          }
        }
      }
      if (-not $dryRun) {
        $freshProcesses = Get-CommandLines
        Assert-EndedOutputIdle $row $freshProcesses
        if ($attemptContext -and (Test-EndedCleanupAttempt $attemptContext.Attempt $freshProcesses $now)) {
          $heldAttempt = if ($useAttemptLease) { $attemptContext.Attempt } else { $null }
          $donorNow = Get-CleanupResumeDonorAttempt $attemptContext.JobHome $attemptContext.Attempt $freshProcesses $now $heldAttempt (-not $useAttemptLease)
          if ($donorNow -and $donorNow.FullName -ieq $attemptContext.Attempt.FullName) {
            throw 'newest ended attempt with finished .godot import kept as resume donor while sibling runs (issue 3394)'
          }
        }
        if ($row.Kind -ne 'export staging') {
          $current = Get-EndedOutputResult $row.Scope
          if ($current.Time -ne $ended.Time -or ($row.Kind -eq 'job scratch' -and $current.State -ne $ended.State)) {
            throw 'job completion changed during proof'
          }
        }
        if ($row.Kind -eq 'job scratch' -and (@(Get-JobScratchPins $row.Scope) -join ',') -cne ($pins -join ',')) {
          throw 'job pin changed during proof'
        }
        Remove-ProvenOutputFiles $dir $files
        $size = $size.Replace('would be freed', 'freed')
      } elseif ($null -ne $script:dryRemovedOutputPaths) {
        $null = $script:dryRemovedOutputPaths.Add($dir.FullName)
      }
      Add-WouldFree $stats
      Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) $($dir.FullName) ($size; $($row.Kind): $why)"
    } catch {
      if ($row.Issue) { $null = $script:finishedOutputHolds.Add($row.Home.FullName) }
      Log "kept $($row.Dir.FullName) ($size; $($row.Kind): $($_.Exception.Message))"
    }
    finally {
      if ($relayLock) { $relayLock.Dispose() }; if ($codeLock) { $codeLock.Dispose() }
      if ($lease) { $lease.Dispose() }; if ($issueLock) { $issueLock.Dispose() }
    }
  }
}

# Issue 1396 (Board, Nov 22: the first dry run ran 1 h 47 min without finishing). Each run has a time budget checked
# between items, not a hard timeout (PC_JANITOR_CAP_SECONDS, 2700 s): the board lanes and Workhorse runs until a quarter,
# the TEMP folders until half, the job folders until the end. A run past its budget starts no new folder, which only keeps things, and says where it stopped; a live run writes that name to
# janitor_resume.txt so the next run starts there and wraps around, and every folder is reached in turn. A dry run reads
# the file and never writes it. Folders that take 10 s or more get a "folder time" line.
function Read-JanitorResume($path) {
  $resume = @{ lane = ''; temp = ''; neon = ''; bench = ''; shots = ''; root = ''; deep = ''; backup = ''; claude = ''; t3 = '' }
  if (-not (Test-PlainResumeFile $path)) { Log "resume file ignored: $path is not a plain file"; return $resume }
  try {
    foreach ($line in [IO.File]::ReadAllLines($path)) {
      if ($line -match '\A(lane|temp|neon|bench|shots|root|deep|backup|claude|t3) (.+)\z') { $resume[$Matches[1]] = $Matches[2] }
    }
  } catch {}
  return $resume
}
function Write-JanitorResume($path, [string[]]$lines) {
  # A fresh sibling file, then one replace, so a link or a half-written file never takes the place of the resume file.
  if (-not (Test-PlainResumeFile $path)) { Log "resume file not written: $path is not a plain file"; return }
  if (-not $lines.Count) { if ((Test-Path -LiteralPath $path -PathType Leaf)) { [IO.File]::Delete($path) }; return }
  $fresh = "$path.new"
  if ((Test-Path -LiteralPath $fresh)) {
    if (-not (Test-PlainResumeFile $fresh)) { Log "resume file not written: $fresh is not a plain file"; return }
    [IO.File]::Delete($fresh)
  }
  [IO.File]::WriteAllLines($fresh, $lines)
  # Windows PowerShell 5.1 turns $null into an empty backup path. This overload needs an actual null string.
  if ((Test-Path -LiteralPath $path -PathType Leaf)) {
    [IO.File]::Replace($fresh, $path, [NullString]::Value)
  } else { [IO.File]::Move($fresh, $path) }
}
function Get-Rotated($items, [string[]]$names, $start) {
  # One ordering for the walk and the lookup (ordinal, case blind), and an exact name wins (review of PR 1592: Sort-Object
  # and an ordinal lookup disagreed on opus1211_run6 and opus12110).
  # Sorted as positions: given an object[] of folders, PowerShell can pick the generic Array.Sort and sort a converted copy,
  # leaving the folders in their old order beside sorted names (CI on 311fd83c).
  $items = @($items); $keys = [string[]]@($names).Clone()
  if (-not $items.Count) { return @() }
  $order = [int[]](0..($items.Count - 1))
  [Array]::Sort($keys, $order, [StringComparer]::OrdinalIgnoreCase)
  $all = @(foreach ($i in $order) { $items[$i] })
  if (-not $start) { return $all }
  $at = -1
  for ($i = 0; $i -lt $keys.Count; $i++) { if ([string]::Equals($keys[$i], $start, [StringComparison]::OrdinalIgnoreCase)) { $at = $i; break } }
  if ($at -lt 0) {
    $at = 0
    while ($at -lt $keys.Count -and [StringComparer]::OrdinalIgnoreCase.Compare($keys[$at], $start) -lt 0) { $at++ }
    if ($at -ge $keys.Count) { return $all }
  }
  return @($all[$at..($all.Count - 1)]) + @(if ($at) { $all[0..($at - 1)] })
}
function Get-RotatedFolders($parent, $start) {
  $all = @((Get-Item -LiteralPath $parent -Force).EnumerateDirectories())
  return Get-Rotated $all @($all | ForEach-Object { $_.Name }) $start
}
function Test-JanitorCap($kind, $name, $limit) {
  if (Test-DeepTarget) { return $true }
  if ($script:clock.Elapsed.TotalSeconds -lt $limit) { return $false }
  Log "time cap: stopped the $kind folders at $name after $([int]$script:clock.Elapsed.TotalSeconds) s (cap $limit s); the next run starts there"
  $script:resume[$kind] = $name
  return $true
}
function Get-JanitorTemp {
  # Issue 3076 (Dec 6, 15:20 UTC): an after-job janitor inherits the finished job's private TEMP (Temp\voidsworn-run-<id>),
  # which the job's own cleanup had just removed, and the whole run stopped on it. The scan root is always the shared TEMP
  # that holds those run folders.
  $temp = [IO.Path]::GetFullPath((Runner-Temp)).TrimEnd('\','/')
  # A fixture can itself live inside a runner-owned TEMP path. Never walk above its fixture root.
  $first = 1
  if ($test -and $env:PC_TEST_JANITOR_TEMP_BASE) {
    $base = [IO.Path]::GetFullPath($env:PC_TEST_JANITOR_TEMP_BASE).TrimEnd('\','/')
    if (-not $temp.StartsWith($base + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -and $temp -ine $base) {
      throw 'janitor test TEMP is outside the fixture'
    }
    $first = ($base -split '[\\/]').Count
  }
  $parts = $temp -split '[\\/]'
  for ($i = $first; $i -lt $parts.Count; $i++) {
    if ($parts[$i] -match '\Avoidsworn-run-') { return ($parts[0..($i - 1)] -join [IO.Path]::DirectorySeparatorChar) }
  }
  return $temp
}
# Issue 3964. Also catch a relative path or bare run id in any process, including wrapper scripts.
function Get-FolderActivity($dir, $processes) {
  if ($null -eq $processes) { return 'unknown' }
  $leaf = '(?<![\w.-])' + [regex]::Escape($dir.Name) + '(?![\w.-])'
  foreach ($process in $processes) {
    if ($process.Line -match $leaf -or $process.Image -match $leaf) { return 'yes' }
  }
  return 'no'
}
function Test-ClaudeScratchEnabled($pcRoot) {
  $path = Join-Path $pcRoot 'claude_scratch_cleanup_on.txt'
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  return ($item -is [IO.FileInfo]) -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}
function Assert-ClaudeWorktreeRetired($dir, $t3WorktreeRoot) {
  # Match the entire encoded root for this profile, not just a plausible worktree suffix.
  $prefix = [IO.Path]::GetFullPath($t3WorktreeRoot).TrimEnd('\','/') -replace '[^a-zA-Z0-9]', '-'
  if ($dir.Name -notmatch ('\A' + [regex]::Escape($prefix) + '-(t3-[0-9a-f]+-[0-9a-f]+)\z')) {
    throw 'unproved provenance'
  }
  $leaf = $Matches[1]
  # Missing or unreadable parent is not evidence of retirement. Count even a dangling link as present.
  try {
    $parent = Get-Item -LiteralPath $t3WorktreeRoot -Force -ErrorAction Stop
    Assert-PlainDirectory $parent
    $present = $parent.GetFileSystemInfos($leaf).Length
  } catch { throw 'unproved provenance (cannot verify worktree root)' }
  if ($present) { throw 'worktree still exists' }
}
function Read-ClaudeTaskInventory($dir, $cutoff, $hashFiles) {
  # Size and validate the layout before reading potentially very large outputs.
  try { $inventory = Read-EphemeralInventory $dir $false }
  catch {
    if ($_.Exception.Message -like 'linked path in ephemeral folder:*') { throw 'reparse point' }
    if ($_.Exception.Message -like 'nested Git metadata in ephemeral folder:*') { throw 'nested git' }
    throw
  }
  if ($inventory.Stats.FileLatest -ge $cutoff) { throw 'too new' }
  $session = '[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}'
  foreach ($file in $inventory.AllFiles) {
    if ($file.RelPath -cnotmatch ('\A' + $session + '/tasks/[^/\\]+\.(output|meta|exit|log)\z')) {
      throw "unproved provenance: $($file.RelPath)"
    }
  }
  foreach ($folder in $inventory.AllDirs) {
    if ($folder.RelPath -cnotmatch ('\A' + $session + '(/tasks)?\z')) { throw "unproved provenance: $($folder.RelPath)" }
  }
  if (-not $inventory.AllFiles.Count) { throw 'unproved provenance' }
  foreach ($file in $inventory.AllFiles) {
    try {
      if ($hashFiles) { $file.Sha256 = (Read-EphemeralFileDigest $file.FullName $false).Sha256 }
      else { [IO.File]::Open($file.FullName, 'Open', 'Read', [IO.FileShare]::Read).Dispose() }
    } catch { throw 'open file' }
  }
  return $inventory
}
function Clear-ClaudeScratch($temp, $cutoff, $dryRun, $start, $limit, $t3WorktreeRoot) {
  $parent = Get-Item -LiteralPath (Join-Path $temp 'claude') -Force -ErrorAction SilentlyContinue
  if (-not $parent) { return }
  if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { Log "kept claude scratch $parent (reparse point)"; return }
  Assert-PlainDirectory $parent
  $enabled = -not $dryRun -and (Test-ClaudeScratchEnabled $root)
  $processes = Get-CommandLines
  foreach ($dir in (Get-RotatedFolders $parent.FullName $start)) {
    if (Test-JanitorCap 'claude' $dir.Name $limit) { break }
    $since = $script:clock.Elapsed.TotalSeconds
    try {
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'reparse point' }
      if ($dir.Name -eq '.git') { throw 'nested git' }
      if ((Test-PathInsideRepo $dir.FullName $t3WorktreeRoot) -or (Test-PathInsideRepo $t3WorktreeRoot $dir.FullName)) {
        throw 'T3 worktree root'
      }
      $keep = Get-BoardKeepReason $dir.FullName
      if ($keep) { throw $keep }
      if ($dir.LastWriteTimeUtc -ge $cutoff) { throw 'too new' }
      $activity = Get-FolderActivity $dir $processes
      if ($activity -eq 'unknown') { throw 'process list unavailable' }
      if ($activity -eq 'yes') { throw 'active process' }
      Assert-ClaudeWorktreeRetired $dir $t3WorktreeRoot
      $inventory = Read-ClaudeTaskInventory $dir $cutoff $enabled
      $size = "$($inventory.Stats.FreeBytes) bytes"
      if (-not $enabled) {
        Log "would remove claude scratch (preview-only) $($dir.FullName) ($size)"
        if ($dryRun) { Add-WouldFree $inventory.Stats }
        continue
      }
      Assert-EphemeralInventoryUnchanged $dir $inventory
      $processes = Get-CommandLines
      if ($null -eq $processes) { throw 'process list unavailable' }
      if ((Get-FolderActivity $dir $processes) -eq 'yes') { throw 'active process' }
      $dir.Refresh()
      Assert-PlainDirectory $dir
      if ($dir.LastWriteTimeUtc -ge $cutoff) { throw 'too new' }
      Assert-ClaudeWorktreeRetired $dir $t3WorktreeRoot
      if (-not (Test-ClaudeScratchEnabled $root)) { throw 'cleanup switch removed' }
      if (Cleanup-Paused) { throw 'PC pause' }
      Remove-ProvenOutputFiles $dir $inventory.AllFiles
      Add-WouldFree $inventory.Stats
      Log "removed claude scratch $($dir.FullName) ($size)"
    } catch { Log "kept claude scratch $($dir.FullName) ($($_.Exception.Message))" }
    Write-FolderTime $dir $since
  }
}
function Read-T3Head($dir) {
  # Read HEAD directly. A linked checkout has a .git pointer. No Git status, index refresh or parent repo discovery.
  try {
    $gitDir = Get-Item -LiteralPath (Join-Path $dir.FullName '.git') -Force -ErrorAction Stop
    if ($gitDir -is [IO.FileInfo]) {
      if ($gitDir.Length -gt 4096 -or (Read-DeepFile $gitDir.FullName) -notmatch '\Agitdir: (.+)\z') { return 'unknown' }
      $pointer = [IO.Path]::GetFullPath([IO.Path]::Combine($dir.FullName, $Matches[1]))
      if ($pointer -match '\A[\\/]{2}') { return 'unknown' }
      $gitDir = Get-Item -LiteralPath $pointer -Force -ErrorAction Stop
    }
    Assert-PlainDirectory $gitDir
    $head = Read-DeepFile (Join-Path $gitDir.FullName 'HEAD')
    if ($head -match '\Aref: refs/heads/(\S+)\z') { return $Matches[1] }
    if ($head -match '\A[0-9a-f]{40,64}\z') { return $head }
  } catch {}
  return 'unknown'
}
function Write-StaleT3Worktrees($t3WorktreeRoot, $cutoff, $start, $limit) {
  $parent = Get-Item -LiteralPath $t3WorktreeRoot -Force -ErrorAction SilentlyContinue
  if (-not $parent) { return }
  Assert-PlainDirectory $parent
  $processes = Get-CommandLines
  foreach ($dir in (Get-RotatedFolders $parent.FullName $start)) {
    if ($dir.LastWriteTimeUtc -ge $cutoff) { continue }
    if (Test-JanitorCap 't3' $dir.Name $limit) { break }
    try {
      Assert-PlainDirectory $dir
      $head = Read-T3Head $dir
      $activity = Get-FolderActivity $dir $processes
      # Reuse the capped read-only walk. Links and worktree bytes never enter the free-space tally.
      $row = Get-BlockedFolderReport $dir.FullName $limit
      $size = '{0} bytes, {1:N2} GiB' -f $row.Bytes, ($row.Bytes / 1GB)
      if ($row.Partial) { $size += ' (partial)' }
      Log "stale T3 worktree $($dir.FullName) ($size, branch/HEAD $head, active process $activity, report only)"
    } catch { Log "T3 inventory skipped $($dir.FullName) ($($_.Exception.Message))" }
  }
}
function Test-VanishedFolder($record, $dir) {
  $e = $record.Exception
  while ($e) {
    if ($e -is [Management.Automation.ItemNotFoundException] -or $e -is [IO.DirectoryNotFoundException] -or
        $e -is [IO.FileNotFoundException]) { return $true }
    $e = $e.InnerException
  }
  return -not (Test-Path -LiteralPath $dir.FullName)
}
function Skip-VanishedFolder($record, $dir) {
  # Issue 3192: a folder (or a file inside it) that a runner, a job's own cleanup or a person removes while the janitor
  # scans it is logged and skipped in every pass, never a reason to stop the run (Dec 6 21:30 UTC: one vanished TEMP
  # folder stopped the last full run).
  if ($null -eq $dir -or -not (Test-VanishedFolder $record $dir)) { return $false }
  Log "skipped $($dir.FullName): it vanished during the scan ($($record.Exception.Message))"
  return $true
}
function Write-FolderTime($dir, $since) {
  $s = [int]($script:clock.Elapsed.TotalSeconds - $since)
  if ($s -ge 10 -or $test) { Log "folder time: $($dir.FullName) $s s" }
}
function Write-CleanupKinds($mode) {
  $rows = @(foreach ($kind in (@('relayed jobs and pictures','Neon T3','Codex sandbox','other existing cleanup') +
      @($script:freedByKind.Keys | Where-Object { $_ -like 'deep *' -or $_ -like 'finished *' -or $_ -eq 'ephemeral' } | Sort-Object))) {
    "cleanup $mode - $kind - {0:N3} GB ($([long]$script:freedByKind[$kind]) bytes)" -f ([long]$script:freedByKind[$kind] / 1GB)
  })
  foreach ($row in $rows) { Log $row }
  if ($dryRun) { return }
  try {
    $board = [IO.Directory]::CreateDirectory((Join-Path $root 'board1119'))
    Assert-PlainDirectory $board
    $path = Join-Path $board.FullName 'janitor_log.txt'
    if (-not (Test-PlainResumeFile $path)) { throw 'janitor_log.txt is not a plain file' }
    [IO.File]::AppendAllLines($path, [string[]]@("$($now.ToString('o')) $trigger" + "`n" + ($rows -join "`n")), $utf8)
  } catch { Log "janitor summary not written: $($_.Exception.Message)" }
}
function Clear-BenchResults($now, $dryRun, $temp, $limit) {
  $bench = Get-Item -LiteralPath (Join-Path $root 'look_bench') -Force -ErrorAction SilentlyContinue
  if (-not $bench) { return }
  try {
    Assert-PlainDirectory $bench
    $results = @(foreach ($part in @('runs','sheets')) {
      $parent = Get-Item -LiteralPath (Join-Path $bench.FullName $part) -Force -ErrorAction SilentlyContinue
      if (-not $parent) { continue }
      Assert-PlainDirectory $parent
      foreach ($d in $parent.EnumerateDirectories()) {
        if ($d.Name -match '\A[A-Za-z0-9_-]+\z') { $d }
      }
    })
    foreach ($d in (Get-Rotated $results @($results | ForEach-Object { $_.FullName }) $resumeAt.bench)) {
      if (Test-JanitorCap 'bench' $d.FullName $limit) { break }
      Step-JanitorGpu
      $part = $d.Parent.Name
      $donePattern = if ($part -eq 'runs') { '\A[0-9a-f]{8}\z' } else { '\APASS\z' }
      try { Clear-DirectRelayResult $d $bench "look-bench-$part" $donePattern '' $dryRun @() $temp -DoneName 'DONE.txt' }
      catch { if (-not (Skip-VanishedFolder $_ $d)) { throw } }
    }
  } catch { Log "look bench kept: $($_.Exception.Message)" }
}
function Clear-CodexShots($runs, $dryRun, $temp, $limit) {
  $ready = @($runs | Where-Object { $_.Lane -ne 'work217' -and $_.State.finished -and
    $_.State.status -in @('checked_push','unverified','no_changes') -and
    (Test-Path -LiteralPath (Join-Path $_.Out 'shots') -PathType Container) })
  foreach ($run in (Get-Rotated $ready @($ready | ForEach-Object { $_.Out }) $resumeAt.shots)) {
    if (Test-JanitorCap 'shots' $run.Out $limit) { break }
    Step-JanitorGpu
    $laneLock = $null
    try {
      $guard = Get-Item -LiteralPath $run.Out -Force
      Assert-PlainDirectory $guard
      Assert-PlainDirectory $guard.Parent
      $laneLock = Open-CleanupLock ($run.Repo + '.checkout.lock') $dryRun
      $shots = Get-Item -LiteralPath (Join-Path $guard.FullName 'shots') -Force
      Clear-DirectRelayResult $shots $guard "codex-$($run.Lane)-$($run.Issue)" '' $run.Issue $dryRun $activeLegacy $temp -RecordedRunner
    } catch { Log "Codex pictures kept: $($run.Out) ($($_.Exception.Message))" }
    finally { if ($laneLock) { $laneLock.Dispose() } }
  }
}

# R505 deep cleanup. Discover only tool-owned layouts, then prove each item under its writer guards.
$script:deepKinds = @('kept checkout','look bench home','lane capture','retired checkout','retired mirror','old shots','idle slot')
function Get-DeepChildren($path, $pattern) {
  $dir = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $dir) { return }
  try { Assert-PlainDirectory $dir }
  catch { Log "deep cleanup kept: $path ($($_.Exception.Message))"; return }
  try { @($dir.EnumerateDirectories()) | Where-Object { $_.Name -match $pattern } }
  catch { if (-not (Skip-VanishedFolder $_ $dir)) { throw } }
}
# Issue 3854. A checkout is one unit. Never treat files inside it as loose outputs.
function Read-ClosedJobInventory($jobHome, [switch]$Locked) {
  $files = [Collections.Generic.List[object]]::new()
  $evidence = [Collections.Generic.List[object]]::new()
  $clones = [Collections.Generic.List[object]]::new()
  $entries = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $pending = [Collections.Generic.Stack[object]]::new()
  $pending.Push(@{ Dir = $jobHome; Clone = $false })
  while ($pending.Count) {
    $node = $pending.Pop()
    $dir = $node.Dir
    Assert-PlainDirectory $dir
    Assert-NotPaidTakes $dir
    $items = @($dir.EnumerateFileSystemInfos())
    $git = $items | Where-Object Name -eq '.git'
    if ($git) {
      if ($node.Clone -or $dir.FullName -eq $jobHome.FullName -or $git -isnot [IO.DirectoryInfo]) {
        throw "nested checkout, linked worktree or external Git directory in $dir"
      }
      Assert-PlainDirectory $git
      # Only standalone job checkouts. Never claim a repo buried in a run or another tool's output.
      if ($dir.Parent.FullName -eq $jobHome.FullName -and -not (Get-ShipCloneReason $jobHome $dir)) {
        $clones.Add([pscustomobject]@{ Dir = $dir; GitDir = $git })
      }
    }
    $inside = $node.Clone -or $git
    foreach ($entry in $items) {
      $name = $entry.Name
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $entry" }
      if ($name -match '(?:^|[._ -])wip(?:[._ -]|$)' -or
          (-not $inside -and $name -match '^\.?(?:hold|keep)(?:[._-]|$)') -or
          $name -in @('models','trellis2','repo-mirror.git')) { throw "protected or WIP path: $entry" }
      if ($name -eq '.ship-job-lock.json' -and (Read-DeepFile $entry.FullName)) { throw 'ship job lock is active' }
      if ($name -eq 'status.json' -and $dir.FullName -eq $jobHome.FullName) {
        $state = (Read-DeepFile $entry.FullName) | ConvertFrom-Json
        if ($state.finished -eq $false -or $state.status -in @('running','queued','pending','wip','parked')) {
          throw 'unfinished lane job'
        }
      }
      $jobLease = $name -eq '.voidsworn-run-active' -and $dir.FullName -eq $jobHome.FullName
      if ($jobLease -and $Locked) { continue }
      if ($entry.LastWriteTimeUtc -ge $now.AddHours(-24)) { throw "changed within 24 hours: $entry" }
      if ($jobLease) { continue }
      if ($name -in @('.voidsworn-attempt-active','.voidsworn-run-active')) {
        $probe = Open-ExistingCleanupLock $entry.FullName $true
        $probe.Dispose()
      }
      $path = $entry.FullName
      $rel = $path.Substring($jobHome.FullName.Length + 1)
      if ($entry -is [IO.DirectoryInfo]) {
        $entries.Add($rel, "dir $($entry.LastWriteTimeUtc.Ticks)")
        if ($name -eq '.git') {
          $metadata = Measure-CleanupDirectory $entry
          if ($metadata.Latest -ge $now.AddHours(-24)) { throw "Git activity within 24 hours: $path" }
        } else { $pending.Push(@{ Dir = $entry; Clone = $inside }) }
        continue
      }
      $entries.Add($rel, "$($entry.Length) $($entry.LastWriteTimeUtc.Ticks)")
      if ($name -match '\.(?:png|jpe?g|json|txt|md|log)$') { $evidence.Add($entry) }
      # Runs and scratch have stricter per-file relay rules under RULEBOOK 3.3.
      if (-not $inside -and $rel -notmatch '(^|[\\/])(?:runs|scratch(?:_old_\d+)?|\.godot)[\\/]' -and
          $name -match '\.(?:blend(?:\.gz)?|glb|exr)$') { $files.Add($entry) }
    }
  }
  return @{ Entries = $entries; Files = $files; Evidence = $evidence; Clones = $clones }
}
function Assert-ClosedJobIdle($jobHome, $issue) {
  $script:boardKeep = Read-JanitorKeepList
  if (Get-BoardKeepReason $jobHome.FullName) { throw 'on the Board keep list' }
  if ($activeLegacy -contains $issue) { throw 'an older runner still holds the issue' }
  $processes = Get-CommandLines
  Assert-NoProcessUses $jobHome $processes
  Assert-NoCleanupScriptReference $root @($jobHome) @($jobHome.FullName) $processes
  if (Cleanup-Paused) { throw 'PC pause is active' }
}
function Find-VerifiedClosedJobEvidence($board, $jobName, $rel, $srcLength, $srcHash, $excludeDir) {
  if (-not [IO.Directory]::Exists($board)) { return $null }
  $boardDir = Get-Item -LiteralPath $board -Force -ErrorAction SilentlyContinue
  if ($boardDir -isnot [IO.DirectoryInfo] -or ($boardDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
  $excludeNorm = [IO.Path]::GetFullPath($excludeDir).TrimEnd('\', '/')
  foreach ($saveRoot in $boardDir.EnumerateDirectories()) {
    if ($saveRoot.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($saveRoot.Name -cnotmatch '\Akept_saves(?:_[0-9]{4,8})?\z') { continue }
    $jobDirPath = Join-Path $saveRoot.FullName $jobName
    if (-not [IO.Directory]::Exists($jobDirPath)) { continue }
    if ([IO.Path]::GetFullPath($jobDirPath).TrimEnd('\', '/') -ieq $excludeNorm) { continue }
    $jobDir = Get-Item -LiteralPath $jobDirPath -Force -ErrorAction SilentlyContinue
    if ($jobDir -isnot [IO.DirectoryInfo] -or ($jobDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    $cur = $jobDirPath
    $plainChain = $true
    $parts = $rel -split '[\\/]'
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
      $cur = Join-Path $cur $parts[$i]
      $sub = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
      if ($sub -isnot [IO.DirectoryInfo] -or ($sub.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $plainChain = $false; break }
    }
    if (-not $plainChain) { continue }
    $candidatePath = Join-Path $jobDirPath $rel
    $candidate = Get-Item -LiteralPath $candidatePath -Force -ErrorAction SilentlyContinue
    if ($candidate -isnot [IO.FileInfo] -or ($candidate.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    if ($candidate.Length -ne $srcLength) { continue }
    try {
      if ((Get-FileHash -LiteralPath $candidate.FullName -Algorithm SHA256 -ErrorAction Stop).Hash -ceq $srcHash) {
        return $candidate.FullName
      }
    } catch { continue }
  }
  return $null
}
function Save-ClosedJobEvidence($jobHome, $inventory, $dryRun) {
  $board = Join-Path $root 'board'
  $day = Join-Path $board "kept_saves_$($now.ToString('yyyyMMdd'))"
  $dest = Join-Path $day $jobHome.Name
  $count = $inventory.Evidence.Count
  $toCopy = [Collections.Generic.List[object]]::new()
  $alreadySaved = 0
  foreach ($file in $inventory.Evidence) {
    Assert-PlainDirectory $file.Directory
    $rel = $file.FullName.Substring($jobHome.FullName.Length + 1)
    $srcHash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
    $existing = Find-VerifiedClosedJobEvidence $board $jobHome.Name $rel $file.Length $srcHash $dest
    if ($existing) { $alreadySaved++ }
    else { $toCopy.Add(@{ File = $file; Rel = $rel; Hash = $srcHash }) }
  }
  if ($toCopy.Count -eq 0) {
    if ($count -gt 0) {
      Log "evidence already saved and verified ($alreadySaved of $count files in existing kept_saves)"
    }
    return
  }
  if ($dryRun) {
    if ($alreadySaved -gt 0) {
      Log "would save $($toCopy.Count) of $count evidence files to $dest ($alreadySaved already verified in kept_saves)"
    } else {
      Log "would save $($toCopy.Count) evidence files to $dest"
    }
    return
  }
  foreach ($folder in @($board,$day,$dest)) {
    Assert-PlainDirectory ([IO.Directory]::CreateDirectory($folder))
  }
  foreach ($entry in $toCopy) {
    $file = $entry.File
    $rel = $entry.Rel
    $copy = Join-Path $dest $rel
    $parent = $dest
    $parts = $rel -split '[\\/]'
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
      $part = $parts[$i]
      $parent = Join-Path $parent $part
      Assert-PlainDirectory ([IO.Directory]::CreateDirectory($parent))
    }
    Assert-PlainDirectory $file.Directory
    if (-not [IO.File]::Exists($copy)) { [IO.File]::Copy($file.FullName, $copy, $false) }
    $saved = Get-Item -LiteralPath $copy -Force
    if ($saved -isnot [IO.FileInfo] -or ($saved.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $saved.Length -ne $file.Length -or
        (Get-FileHash -LiteralPath $copy -Algorithm SHA256 -ErrorAction Stop).Hash -cne $entry.Hash) {
      throw "evidence copy mismatch: $rel"
    }
  }
  $copies = @(Read-OutputInventory (Get-Item -LiteralPath $dest -Force))
  if ($copies.Count -ne $toCopy.Count) { throw "evidence count mismatch at $dest" }
  if ($alreadySaved -gt 0) {
    Log "saved and verified $($toCopy.Count) of $count evidence files to $dest ($alreadySaved already verified in kept_saves)"
  } else {
    Log "saved and verified $count of $count evidence files to $dest"
  }
}
function Ensure-ClosedJobEvidence($issueDir, $inventory, $issue, $dryRun, $evidenceState) {
  if ($evidenceState.Saved) { return }
  Save-ClosedJobEvidence $issueDir $inventory $dryRun
  if (-not $dryRun) {
    $again = Read-ClosedJobInventory $issueDir -Locked
    if ($again.Entries.Count -ne $inventory.Entries.Count) { throw 'inventory changed during save' }
    foreach ($key in $inventory.Entries.Keys) {
      if ($inventory.Entries[$key] -cne $again.Entries[$key]) { throw "changed during save: $key" }
    }
    if ((Get-BoardRelayIssueState $issue) -cne 'closed') { throw "reopened issue #$issue" }
    Assert-ClosedJobIdle $issueDir $issue
  }
  $evidenceState.Saved = $true
}
function Get-ClosedJobBlobHash($store, $blob) {
  # PowerShell 5.1 decodes native command output as text. Hash the Git bytes directly.
  if ($blob -cnotmatch '\A[0-9a-f]{40}\z') { throw 'no regular blob at the recorded path' }
  $proc = New-Object Diagnostics.Process
  try {
    $proc.StartInfo.FileName = (Get-Command git -CommandType Application | Select-Object -First 1).Source
    $proc.StartInfo.Arguments = "--no-replace-objects --git-dir $(Quote $store) cat-file blob $blob"
    $proc.StartInfo.UseShellExecute = $false
    $proc.StartInfo.CreateNoWindow = $true
    $proc.StartInfo.RedirectStandardOutput = $true
    $null = $proc.Start()
    $hash = Get-FileHash -Algorithm SHA256 -InputStream $proc.StandardOutput.BaseStream -ErrorAction Stop
    $proc.WaitForExit()
    if ($proc.ExitCode -ne 0) { throw 'cannot read confirmed blob' }
    return $hash.Hash
  } finally { $proc.Dispose() }
}
function Get-ClosedJobProof($jobHome, $file, $mirror, $dryRun, [ref]$proofLock) {
  $rel = $file.FullName.Substring($jobHome.FullName.Length + 1).Replace('\','/')
  # A branch inferred from a job name or a skipped-file list is never a copy.
  try { $places = @(Get-AttemptRelayPlaces $jobHome $jobHome.Name $mirror) }
  catch { $places = @() } # A bad relay locator cannot prove a copy. Check the independent rebuild receipt.
  foreach ($place in $places) {
    if (-not $place.Locator -or (-not $place.Legacy -and -not (Test-SecondRelayMirror $place.Mirror))) { continue }
    try {
      $store = $place.Mirror
      if (-not $dryRun) {
        if ($place.Legacy) { $proofLock.Value = Open-MirrorWriterLock $store }
        else { $proofLock.Value = Open-CleanupLock "$store.lock" }
      }
      $tree = Get-DirectRelayTree $place.Branch $place.Leaf $store $dryRun -Legacy:([bool]$place.Legacy)
      $blob = $tree["$($place.Leaf)/$rel"]
      $hash = Get-ClosedJobBlobHash $store $blob
      if ($hash -ne (Get-FileHash -LiteralPath $file.FullName -ErrorAction Stop).Hash) { throw 'relay bytes differ' }
      return @{ RelayHash = $hash; Source = "pc-out-$($place.Branch) blob $blob" }
    } catch {
      if ($proofLock.Value) { $proofLock.Value.Dispose(); $proofLock.Value = $null }
    }
  }
  $path = Join-Path $jobHome.FullName 'rebuild_receipt.json'
  if (-not [IO.File]::Exists($path)) { return }
  $receipt = (Read-DeepFile $path) | ConvertFrom-Json -ErrorAction Stop
  $pin = $receipt.commit
  if ($pin -isnot [string] -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { return }
  $rows = @($receipt.outputs | Where-Object { $_.path -is [string] -and $_.path -ceq $rel })
  if ($rows.Count -ne 1 -or $rows[0].rebuildable -isnot [bool] -or -not $rows[0].rebuildable -or
      $rows[0].sha256 -isnot [string] -or $rows[0].sha256 -notmatch '\A[0-9a-f]{64}\z') { return }
  # A merged pin and matching local bytes identify a receipt, but cannot prove a rebuild.
  if (-not $dryRun) { $proofLock.Value = Open-MirrorWriterLock $mirror }
  Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
  $origin = Get-OriginRelayUrl -Legacy
  $main = Invoke-BoundedMirrorGit @('ls-remote','--heads',$origin,'refs/heads/main') 30 'merged rebuild pin' -NativeGit
  if ($main.Code -ne 0 -or ($main.Lines -join "`n").Trim() -cnotmatch '\A([0-9a-f]{40})\trefs/heads/main\z') { return }
  $null = Read-CleanupGit @('--no-replace-objects','--git-dir',$mirror,'merge-base','--is-ancestor',$pin,$Matches[1])
  if ($gitExit -ne 0) { return }
  if ($rows[0].sha256 -ne (Get-FileHash -LiteralPath $file.FullName -ErrorAction Stop).Hash) { return }
  return @{ ReceiptPin = $pin }
}
function Remove-ClosedJobOutput($jobHome, $file, $issue, $mirror, $dryRun, $inventory = $null, $evidenceState = $null) {
  $proofLock = $null
  try {
    try { $proof = Get-ClosedJobProof $jobHome $file $mirror $dryRun ([ref]$proofLock) }
    catch { $proof = $null }
    if ($proof.ReceiptPin) {
      Log "would remove (receipt only, not proven): $($file.FullName) ($($file.Length) bytes, rebuild from $($proof.ReceiptPin))"
      return
    }
    if (-not $proof.RelayHash) {
      Log "kept: no recovery proof $($file.FullName) ($($file.Length) bytes)"
      return
    }
    if ($null -ne $evidenceState -and -not $evidenceState.Saved) {
      if ($proofLock) { $proofLock.Dispose(); $proofLock = $null }
      Ensure-ClosedJobEvidence $jobHome $inventory $issue $dryRun $evidenceState
      try { $proof = Get-ClosedJobProof $jobHome $file $mirror $dryRun ([ref]$proofLock) }
      catch { $proof = $null }
      if (-not $proof.RelayHash) {
        Log "kept: no recovery proof $($file.FullName) ($($file.Length) bytes)"
        return
      }
    }
    if (-not $dryRun) { Assert-ClosedJobIdle $jobHome $issue }
    Remove-ProvenClosedJobOutput $file $issue $dryRun $proof
  } finally { if ($proofLock) { $proofLock.Dispose() } }
}
function Remove-ProvenClosedJobOutput($file, $issue, $dryRun, $proof) {
  $item = Get-Item -LiteralPath $file.FullName -Force
  Assert-PlainDirectory $item.Directory
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      $item.Length -ne $file.Length -or $item.LastWriteTimeUtc -ne $file.LastWriteTimeUtc) { throw "output changed: $file" }
  # Deny writers through the final hash and removal. Allow deletion by this process.
  $stream = [IO.File]::Open($item.FullName, 'Open', 'Read', 'Read, Delete')
  try {
    if ($proof.RelayHash -ne (Get-FileHash -InputStream $stream -Algorithm SHA256 -ErrorAction Stop).Hash) {
      Log "kept: no recovery proof $($file.FullName) ($($file.Length) bytes)"
      return
    }
    $tally = New-FreeTally
    Add-FreeTally $tally $item
    $stats = @{ FreeTally = $tally; FreeBytes = (Complete-FreeTally $tally).Free }
    if (-not $dryRun) {
      if (Cleanup-Paused) { throw 'PC pause is active' }
      [IO.File]::Delete($item.FullName)
    }
  } finally { $stream.Dispose() }
  Add-WouldFree $stats
  Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) $($item.FullName) ($($file.Length) bytes, closed issue #$issue, $($proof.Source))"
}
function Get-BoardRelayIssueState($issue) {
  try { $record = Require-Gh 'GET' "issues/$issue" }
  catch { throw "GitHub could not confirm the state of issue #$issue" }
  if ($record.number -ne $issue -or $record.pull_request -or $record.state -cnotin @('open','closed')) {
    throw "GitHub could not confirm the state of issue #$issue"
  }
  if ($record.labels.name -contains 'running') { throw "issue #$issue is running" }
  return $record.state
}
function Get-JoinedFilesSha256([string[]]$paths) {
  $sha = [Security.Cryptography.SHA256]::Create()
  $buf = New-Object byte[] 1048576
  try {
    foreach ($filePath in $paths) {
      $stream = [IO.File]::Open($filePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
      try {
        while (($read = $stream.Read($buf, 0, $buf.Length)) -gt 0) {
          $null = $sha.TransformBlock($buf, 0, $read, $null, 0)
        }
      } finally { $stream.Dispose() }
    }
    $null = $sha.TransformFinalBlock($buf, 0, 0)
    return ([BitConverter]::ToString($sha.Hash).Replace('-', '').ToLowerInvariant())
  } finally { $sha.Dispose() }
}
function Get-BoardRelayPlainFile([string]$rootPath, [string]$rel, [string]$label) {
  $fullPath = Join-Path $rootPath ($rel.Replace('/', [IO.Path]::DirectorySeparatorChar))
  $prefix = [IO.Path]::GetFullPath($rootPath).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
  if (-not [IO.Path]::GetFullPath($fullPath).StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw "$label escapes clone root: $rel"
  }
  $item = Get-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "$label is missing or not a plain file: $rel"
  }
  Assert-PlainDirectory $item.Directory
  return $item
}
function Resolve-BoardRelayJoinedFiles([string]$path, [string[]]$argsGit, [string[]]$untracked) {
  # Issue 3403: allow untracked joined outputs only when every untracked file is named in a tracked whole-file sha256 list
  # beside a tracked JOIN*.bat, its tracked split parts are present and unchanged, and their lengths match. Hashing runs later,
  # after all cheap checks and the GitHub commit proof pass.
  $indexFiles = @(Read-CleanupGit ($argsGit + @('-c','core.quotePath=false','ls-files','-v')))
  if ($gitExit -ne 0) { throw 'tracked files could not be checked' }
  $indexSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($line in $indexFiles) {
    if ($line -cnotmatch '\AH (.+)\z') { throw 'checkout has uncommitted or untracked files' }
    $null = $indexSet.Add($Matches[1])
  }
  $treeLines = @(Read-CleanupGit ($argsGit + @('-c','core.quotePath=false','ls-tree','-r','-l','--full-tree','HEAD')))
  if ($gitExit -ne 0) { throw 'tracked tree could not be checked' }
  $trackedBlobs = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $byDir = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  foreach ($line in $treeLines) {
    if ($line -cnotmatch '\A(100644|100755) blob ([0-9a-f]{40}) +([0-9]+)\t(.+)\z') { continue }
    $rel = $Matches[4]
    if (-not $indexSet.Contains($rel)) { continue }
    $slash = $rel.LastIndexOf('/')
    $dirKey = if ($slash -ge 0) { $rel.Substring(0, $slash) } else { '' }
    $leaf = if ($slash -ge 0) { $rel.Substring($slash + 1) } else { $rel }
    $entry = [pscustomobject]@{ Rel = $rel; Dir = $dirKey; Leaf = $leaf; Oid = $Matches[2]; Size = [long]$Matches[3] }
    $trackedBlobs[$rel] = $entry
    if (-not $byDir.ContainsKey($dirKey)) { $byDir[$dirKey] = [Collections.Generic.List[object]]::new() }
    $byDir[$dirKey].Add($entry)
  }
  $expectedHashes = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($dirKey in ($byDir.Keys | Sort-Object)) {
    $items = $byDir[$dirKey]
    $joinBats = @($items | Where-Object { $_.Leaf -imatch '\AJOIN[A-Za-z0-9_.-]*\.bat\z' -and $_.Size -le 1MB })
    if (-not $joinBats.Count) { continue }
    $joinTexts = [Collections.Generic.List[string]]::new()
    foreach ($bat in $joinBats) {
      $null = Get-BoardRelayPlainFile $path $bat.Rel 'tracked JOIN bat'
      $batLines = @(Read-CleanupGit ($argsGit + @('cat-file','blob',$bat.Oid)))
      if ($gitExit -ne 0) { throw "could not read tracked JOIN bat: $($bat.Rel)" }
      $joinTexts.Add(($batLines -join "`n"))
    }
    $allJoinText = $joinTexts -join "`n"
    $shaLists = @($items | Where-Object {
      $_.Size -le 1MB -and (
        $_.Leaf -imatch '\A(?:[A-Za-z0-9_.-]+_)?whole_sha256\.txt\z' -or
        ($_.Leaf -imatch '\A(?:[A-Za-z0-9_.-]+_)?sha256\.txt\z' -and
         $allJoinText.IndexOf($_.Leaf, [StringComparison]::OrdinalIgnoreCase) -ge 0)
      )
    })
    foreach ($listFile in $shaLists) {
      $null = Get-BoardRelayPlainFile $path $listFile.Rel 'tracked sha256 list'
      $lines = @(Read-CleanupGit ($argsGit + @('cat-file','blob',$listFile.Oid)))
      if ($gitExit -ne 0) { throw "could not read tracked sha256 list: $($listFile.Rel)" }
      $first = $true
      foreach ($rawLine in $lines) {
        $text = ([string]$rawLine).TrimEnd("`r")
        if ($first) { $text = $text.TrimStart([char]0xFEFF); $first = $false }
        if (-not $text.Trim()) { continue }
        if ($text -cnotmatch '\A([0-9a-fA-F]{64})(?:  | \*)(.+)\z') {
          throw "unreadable tracked sha256 list: $($listFile.Rel)"
        }
        $hash = $Matches[1].ToLowerInvariant()
        $listed = $Matches[2].Replace('\', '/')
        while ($listed.StartsWith('./')) { $listed = $listed.Substring(2) }
        if (-not $listed -or $listed.StartsWith('/') -or $listed.EndsWith('/') -or
            $listed -match '(?:\A|/)\.\.(?:/|\z)' -or $listed -match '\A[A-Za-z]:' -or $listed.Contains('//')) {
          throw "invalid path in tracked sha256 list: $($listFile.Rel)"
        }
        $fullRel = if ($dirKey) { "$dirKey/$listed" } else { $listed }
        if ($expectedHashes.ContainsKey($fullRel) -and $expectedHashes[$fullRel] -cne $hash) {
          throw "conflicting sha256 entries for joined file: $fullRel"
        }
        $expectedHashes[$fullRel] = $hash
      }
    }
  }
  $joined = [Collections.Generic.List[object]]::new()
  foreach ($rel in ($untracked | Sort-Object)) {
    if (-not $expectedHashes.ContainsKey($rel)) {
      if (-not $expectedHashes.Count) { throw "checkout has uncommitted or untracked files (no tracked whole-file sha256 list for $rel)" }
      throw "checkout has uncommitted or untracked files ($rel is not in a tracked whole-file sha256 list)"
    }
    $wholeItem = Get-BoardRelayPlainFile $path $rel 'joined output'
    $partPrefix = "$rel.part"
    [string[]]$partRels = @($trackedBlobs.Keys | Where-Object {
      $_.StartsWith($partPrefix, [StringComparison]::Ordinal) -and
      $_.Substring($partPrefix.Length) -cmatch '\A(?:[0-9]{2,}|[a-z]{2,})\z'
    })
    if (-not $partRels.Count) { throw "checkout has uncommitted or untracked files ($rel has no tracked split parts)" }
    [Array]::Sort($partRels, [StringComparer]::Ordinal)
    $partPaths = [Collections.Generic.List[string]]::new()
    $partMeta = [Collections.Generic.List[object]]::new()
    $partsBytes = 0L
    foreach ($partRel in $partRels) {
      $partItem = Get-BoardRelayPlainFile $path $partRel 'tracked split part'
      $partsBytes += $partItem.Length
      $partPaths.Add($partItem.FullName)
      $partMeta.Add([pscustomobject]@{ FullName = $partItem.FullName; Length = $partItem.Length; LastWriteTimeUtc = $partItem.LastWriteTimeUtc })
    }
    if ($partsBytes -ne $wholeItem.Length) {
      throw "checkout has uncommitted or untracked files (joined file size differs from tracked split parts: $rel)"
    }
    $joined.Add([pscustomobject]@{
      Rel = $rel
      FullPath = $wholeItem.FullName
      ExpectedSha256 = $expectedHashes[$rel]
      Length = $wholeItem.Length
      LastWriteTimeUtc = $wholeItem.LastWriteTimeUtc
      PartPaths = @($partPaths)
      PartMeta = @($partMeta)
    })
  }
  return ,@($joined)
}
function Assert-BoardRelayJoinedMeta([string]$fullPath, [long]$length, [DateTime]$mtime, [string]$label) {
  $item = Get-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      $item.Length -ne $length -or $item.LastWriteTimeUtc -ne $mtime) {
    throw "$label changed during proof"
  }
  Assert-PlainDirectory $item.Directory
}
function Assert-BoardRelayJoinedFiles($joined) {
  foreach ($entry in $joined) {
    Assert-BoardRelayJoinedMeta $entry.FullPath $entry.Length $entry.LastWriteTimeUtc "joined output $($entry.Rel)"
    foreach ($part in $entry.PartMeta) {
      Assert-BoardRelayJoinedMeta $part.FullName $part.Length $part.LastWriteTimeUtc "tracked split part for $($entry.Rel)"
    }
    $actualSha = Get-JoinedFilesSha256 @($entry.FullPath)
    if ($actualSha -cne $entry.ExpectedSha256) {
      throw "joined file sha256 mismatch: $($entry.Rel)"
    }
    $partsSha = Get-JoinedFilesSha256 $entry.PartPaths
    if ($partsSha -cne $entry.ExpectedSha256) {
      throw "tracked split parts do not rebuild $($entry.Rel)"
    }
    Assert-BoardRelayJoinedMeta $entry.FullPath $entry.Length $entry.LastWriteTimeUtc "joined output $($entry.Rel)"
    foreach ($part in $entry.PartMeta) {
      Assert-BoardRelayJoinedMeta $part.FullName $part.Length $part.LastWriteTimeUtc "tracked split part for $($entry.Rel)"
    }
  }
}
function Get-BoardRelayJoinedStamp($joined) {
  (@($joined | ForEach-Object {
    $parts = (@($_.PartMeta | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join ';')
    "$($_.Rel)|$($_.ExpectedSha256)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)|$parts"
  }) -join "`n")
}
function Read-PlainCloneHistory($dir) {
  Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
  $path = $dir.FullName
  $store = Join-Path $path '.git'
  $gitDir = Get-Item -LiteralPath $store -Force
  if ($gitDir -isnot [IO.DirectoryInfo]) { throw 'linked worktree or external Git directory' }
  Assert-PlainDirectory $gitDir
  Assert-NoGitLocalState $path
  if ((Test-Path -LiteralPath (Join-Path $store 'info/grafts'))) { throw 'Git ancestry uses local grafts' }
  $argsGit = @('--no-replace-objects','--git-dir',$store,'--work-tree',$path,'-c','core.longpaths=true')
  $head = @(Read-CleanupGit ($argsGit + @('rev-parse','--verify','HEAD^{commit}')))
  if ($gitExit -ne 0 -or $head.Count -ne 1 -or $head[0] -cnotmatch '\A[0-9a-f]{40}\z') {
    throw 'HEAD is not a 40-hex commit'
  }
  $null = Read-CleanupGit ($argsGit + @('show-ref','--verify','--quiet','refs/stash'))
  if ($gitExit -ne 1) { throw 'checkout has a stash or stash could not be checked' }
  $worktrees = @(Read-CleanupGit ($argsGit + @('worktree','list','--porcelain')))
  if ($gitExit -ne 0 -or @($worktrees -like 'worktree *').Count -ne 1) { throw 'checkout has worktree links or worktrees could not be checked' }
  # A clean HEAD can still hide a local-only branch or earlier work in a reflog.
  $branches = @(Read-CleanupGit ($argsGit + @('for-each-ref','--format=%(objectname)','refs/heads')))
  if ($gitExit -ne 0) { throw 'local branches could not be checked' }
  $reflogs = @(Read-CleanupGit ($argsGit + @('reflog','show','--all','--format=%H')))
  if ($gitExit -ne 0) { throw 'reflogs could not be checked' }
  [pscustomobject]@{ Git = $argsGit; Pins = @($head + $branches + $reflogs | Select-Object -Unique) }
}
function Read-BoardRelayCloneState($dir) {
  $history = Read-PlainCloneHistory $dir
  $path = $dir.FullName
  $argsGit = $history.Git
  $origin = @(Read-CleanupGit ($argsGit + @('remote','get-url','origin')))
  if ($gitExit -ne 0 -or $origin.Count -ne 1) { throw 'missing Git origin' }
  $url = $origin[0].Replace('\','/') -replace '(?:\.git)?/?$','' -replace '^git@github\.com:', 'https://github.com/'
  $relay = $false
  if ($url -ine ((Get-OriginRelayUrl -Legacy).Replace('\','/') -replace '(?:\.git)?/?$','')) {
    if ($url -ine ((Get-OriginRelayUrl -Second).Replace('\','/') -replace '(?:\.git)?/?$','')) { throw 'unknown Git origin' }
    $relay = $true
  }
  $refs = @(Read-CleanupGit ($argsGit + @('for-each-ref','--format=%(refname)')))
  if ($gitExit -ne 0 -or @($refs -cnotmatch '^refs/(heads|remotes/origin)/').Count -or
      @($refs -match '(^|[./_-])wip([./_-]|$)').Count) { throw 'unverified or WIP refs' }
  $flags = @(Read-CleanupGit ($argsGit + @('ls-files','-v','--stage')))
  if ($gitExit -ne 0 -or @($flags -cnotmatch '^H ').Count) { throw 'hidden, sparse or unmerged tracked files' }
  $status = @(Read-CleanupGit ($argsGit + @('-c','core.quotePath=false','status','--porcelain','--ignored=no','--untracked-files=all','--ignore-submodules=none')))
  if ($gitExit -ne 0) { throw 'Git status could not be checked' }
  $untracked = [Collections.Generic.List[string]]::new()
  foreach ($line in $status) {
    if ($line -cnotmatch '\A\?\? (.+)\z') { throw 'checkout has uncommitted or untracked files' }
    $raw = $Matches[1]
    if ($raw.StartsWith('"')) { throw 'checkout has uncommitted or untracked files' }
    $rel = $raw.Replace('\','/')
    if ($rel.EndsWith('/') -or $rel.StartsWith('/') -or $rel -match '(?:\A|/)\.\.(?:/|\z)' -or $rel -match '\A[A-Za-z]:') {
      throw 'checkout has uncommitted or untracked files'
    }
    $untracked.Add($rel)
  }
  # Ignored files can be the only copy of a PC-built ship model, bake or gen scene (godot/.gitignore ignores
  # assets/ships/*/ and gen/). Only Godot's rebuildable import cache may be left behind in a clone that goes.
  # traditional + all lists every ignored file one by one (matching would print an ignored folder as one line). Each must
  # be a file Godot regenerates under a .godot/ folder (Test-GeneratedImportFile, the runner's exact list); anything else,
  # .import sidecars included, keeps the clone (Artoo on PR 3385).
  $ignored = @(Read-CleanupGit ($argsGit + @('-c','core.quotePath=false','status','--porcelain','--ignored=traditional','--untracked-files=all','--ignore-submodules=none')))
  if ($gitExit -ne 0) { throw 'ignored files could not be checked' }
  foreach ($line in $ignored) {
    if ($line -cnotmatch '\A!! (.+)\z') { continue }
    $rel = $Matches[1].Trim('"').Replace('\','/')
    if ($rel.EndsWith('/') -or $rel -cnotmatch '(?:\A|/)\.godot/(.+)\z' -or -not (Test-GeneratedImportFile $Matches[1])) {
      throw "ignored file is not a known rebuildable cache: $rel"
    }
  }
  $joined = if ($untracked.Count) { @(Resolve-BoardRelayJoinedFiles $path $argsGit @($untracked)) } else { @() }
  [pscustomobject]@{
    Pins = $history.Pins
    Relay = $relay
    Joined = @($joined)
  }
}
# Issue 3773. Recognize ship jobs by their running copy and receipt, independent of the pilot's name.
function Assert-ShipJobIdle($job) {
  Assert-PlainDirectory (Get-Item -LiteralPath $job.FullName -Force)
  $marker = Get-Item -LiteralPath (Join-Path $job.FullName 'ship_job_running.bat') -Force
  if ($marker -isnot [IO.FileInfo] -or ($marker.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'missing or linked ship job marker' }
  $outDir = Get-Item -LiteralPath (Join-Path $job.FullName 'out') -Force
  Assert-PlainDirectory $outDir
  $receipt = Get-Item -LiteralPath (Join-Path $outDir.FullName 'result.txt') -Force
  $result = Read-DeepFile $receipt.FullName
  # ship_job.bat appends "all done" and sometimes slot or scratch cleanup lines after the verdict.
  if ($result -cnotmatch '\Astart \S+ \S+ \S+' -or
      ($result -split '\r?\n' -cmatch '^start\s').Count -ne 1 -or
      $result -cnotmatch '(?m)^(?:done (?:PASS|FAIL(?:ED)?)(?=[:\s]|$)|(?:PASS|FAIL)\s*$)') {
    throw 'no final ship verdict'
  }
  if ($receipt.LastWriteTimeUtc -ge $now.AddHours(-72)) { throw 'ship verdict is not older than 72 hours' }
  $owner = Join-Path $job.FullName '.ship-job-lock.json'
  if ((Test-Path -LiteralPath $owner) -and (Read-DeepFile $owner)) { throw 'ship job lock is active' }
  $script:boardKeep = Read-JanitorKeepList
  if (Get-BoardKeepReason $job.FullName) { throw 'on the Board keep list' }
  $processes = Get-CommandLines
  Assert-NoProcessUses $job $processes
  $namePattern = '(?<![a-z0-9_.-])' + [regex]::Escape($job.Name) + '(?![a-z0-9_.-])'
  if (($processes.Line -join "`n") -match $namePattern) { throw 'a running process names the ship job' }
  Assert-NoCleanupScriptReference $root @($job) @($job.FullName) $processes
  if (Cleanup-Paused) { throw 'PC pause is active' }
}
function Read-ShipCheckout($dir) {
  Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
  # Git can hide an embedded repository or a link inside an ignored folder. Inspect the tree before using Git.
  $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $pending.Push($dir)
  $stage = [Collections.Generic.List[IO.DirectoryInfo]]::new()
  while ($pending.Count) {
    $parent = $pending.Pop()
    foreach ($item in $parent.EnumerateFileSystemInfos()) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $($item.FullName)" }
      if ($item.Name -eq '.git' -and $parent.FullName -ne $dir.FullName) { throw 'nested Git checkout' }
      if ($item.Name -eq 'receipts.jsonl') { Assert-NotPaidTakes $parent }
      if ($item -is [IO.DirectoryInfo]) {
        if ($item.Name -cmatch '^\.stage7-replaced-.+' -and $parent.FullName -eq (Join-Path $dir.FullName 'godot')) { $stage.Add($item) }
        $pending.Push($item)
      }
    }
  }
  $history = Read-PlainCloneHistory $dir
  $gitArgs = @('-C',$dir.FullName) + $history.Git + @('-c','core.quotePath=false')
  $branch = @(Read-CleanupGit ($gitArgs + @('symbolic-ref','HEAD')))
  if ($gitExit -ne 0 -or $branch.Count -ne 1 -or $branch[0] -cne 'refs/heads/shipjob') { throw 'not on branch shipjob' }
  $refs = @(Read-CleanupGit ($gitArgs + @('for-each-ref','--format=%(refname)')))
  if ($gitExit -ne 0 -or @($refs -cnotmatch '^refs/(heads|remotes/origin)/').Count) { throw 'unverified local Git refs' }
  $flags = @(Read-CleanupGit ($gitArgs + @('ls-files','-v','--stage')))
  if ($gitExit -ne 0 -or @($flags -cnotmatch '^H ').Count) { throw 'hidden, sparse or unmerged tracked files' }
  if (@($flags -cmatch '\t"?godot/\.stage7-replaced-[^/]+/').Count) { throw 'tracked stage 7 folder' }
  $status = @(Read-CleanupGit ($gitArgs + @('status','--porcelain=v1','--no-renames','--ignored=traditional','--untracked-files=all','--ignore-submodules=none')))
  if ($gitExit -ne 0) { throw 'ship checkout status could not be checked' }
  $changes = @()
  $versions = @()
  foreach ($line in $status) {
    if ($line -cmatch '^(?:\?\?|!!) (.+)$') {
      $rel = $Matches[1].Trim('"')
      if ($rel -cmatch '^godot/\.stage7-replaced-[^/]+/.+') { continue }
      if ($rel -cmatch '^(?:godot/)?\.godot/(.+)$' -and (Test-GeneratedImportFile $Matches[1])) { continue }
      throw "unknown untracked file: $rel"
    }
    if ($line -cnotmatch '^[ MAD][ MD] (?:[^"\\]*/)?(?:manifest\.json|[^/"\\]+\.import)$') { throw "other tracked change: $line" }
    $changes += $line
    # A second edit to a modified file does not change its porcelain status. Compare its bytes as well.
    $file = Join-Path $dir.FullName $line.Substring(3)
    if ((Test-Path -LiteralPath $file -PathType Leaf)) {
      $versions += (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash
    } else { $versions += 'deleted' }
  }
  [pscustomobject]@{
    Pins = $history.Pins; Git = $gitArgs; Status = $status; Changes = $changes; Stage = $stage
    Index = $flags -join "`n"; Versions = $versions -join ','
  }
}
function Save-ShipCheckout($job, $state, $dryRun) {
  $base = $root
  foreach ($part in @('board', ('saved_' + $now.ToString('yyyyMMdd')), $job.Name)) {
    $base = Join-Path $base $part
    if (-not (Test-Path -LiteralPath $base)) {
      if ($dryRun) { return }
      $null = [IO.Directory]::CreateDirectory($base)
    }
    Assert-PlainDirectory (Get-Item -LiteralPath $base -Force)
  }
  if (@([IO.Directory]::EnumerateFileSystemEntries($base)).Count) { throw "existing ship save at $base" }
  if ($dryRun) { return }
  [IO.File]::WriteAllText((Join-Path $base 'HEAD.txt'), $state.Pins[0] + "`n")
  [IO.File]::WriteAllLines((Join-Path $base 'status.txt'), [string[]]$state.Status)
  # Keep the staged version too, even if a subsequent edit restored the working file to HEAD.
  foreach ($kind in @('generated','staged')) {
    $patch = Join-Path $base "$kind.patch"
    $options = @()
    if ($kind -eq 'staged') { $options += '--cached' }
    $null = Read-CleanupGit ($state.Git + @('diff','--no-ext-diff','--no-textconv','--binary','--no-renames',"--output=$patch") + $options + @('HEAD','--'))
    if ($gitExit -ne 0) { throw "could not save $patch" }
    if ((Get-Item -LiteralPath $patch -Force).Length) {
      $null = Read-CleanupGit ($state.Git + @('apply','--reverse','--check') + $options + @($patch))
      if ($gitExit -ne 0) { throw "could not verify $patch ($gitStderr)" }
    } elseif ($kind -eq 'staged' -and @($state.Changes -cmatch '^[AMD]').Count) { throw 'missing staged patch' }
    elseif ($kind -eq 'generated' -and $state.Changes.Count -and -not @($state.Changes -cmatch '^[AMD]').Count) { throw 'missing generated patch' }
  }
  Log "saved ship checkout HEAD, status and patches: $base"
  return $base
}
function Clear-AbandonedShipCheckouts($dryRun, $mirror, $limit) {
  $script:cleanupKind = 'finished ship checkout'
  $tips = $null
  $candidates = 0; $missing = 0; $stopReason = ''
  foreach ($job in (Get-Item -LiteralPath $root -Force).EnumerateDirectories()) {
    if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($job.Name -match '^(?:board(?:_[b-l])?|build.*|work217|recipe|tools_live|runner_backups|trellis2|models|.*\.git)$') { continue }
    $path = Join-Path $job.FullName 'repo'
    $lease = $null; $mirrorLock = $null
    try {
      if (-not (Test-Path -LiteralPath (Join-Path $job.FullName 'ship_job_running.bat'))) { continue }
      if (-not (Test-Path -LiteralPath $path)) {
        $missing++
        if ($dryRun) { Log "ship checkout skipped: $($job.FullName) has a ship job marker but no repo" }
        continue
      }
      $candidates++
      if (-not $stopReason) {
        $stopReason = Get-RotationHold
        if (-not $stopReason -and $script:clock.Elapsed.TotalSeconds -ge $limit) { $stopReason = "time cap of $limit s" }
      }
      if ($stopReason) { Log "kept $path (ship checkout: $stopReason)"; continue }
      Step-JanitorGpu
      $lease = Open-CleanupLock (Join-Path $job.FullName '.voidsworn-run-active') $true
      Assert-ShipJobIdle $job
      $dir = Get-Item -LiteralPath $path -Force
      $state = Read-ShipCheckout $dir
      if ($null -eq $tips) { $tips = Get-CleanupPublishedTips 'ship checkout commits' }
      foreach ($pin in $state.Pins) {
        if (Test-CleanupPublishedCommit $pin $tips @((Join-Path $path '.git'))) { continue }
        if (-not $dryRun -and -not $mirrorLock) { $mirrorLock = Open-CleanupLock "$mirror.lock" }
        if ((Test-Path -LiteralPath $mirror -PathType Container) -and -not (Test-Path -LiteralPath (Join-Path $mirror 'info/grafts')) -and
            (Test-CleanupPublishedCommit $pin $tips @($mirror))) { continue }
        throw "HEAD or local commit $pin is not confirmed on GitHub"
      }
      $detail = "ship checkout HEAD $($state.Pins[0]), $($state.Changes.Count) generated changes, $($state.Stage.Count) stage 7 folders"
      Assert-ShipJobIdle $job
      $save = Save-ShipCheckout $job $state $dryRun
      if ($dryRun) { Log "would remove $path ($detail)"; continue }
      $check = Read-ShipCheckout $dir
      if ($check.Index -cne $state.Index -or $check.Versions -cne $state.Versions -or
          ($check.Pins -join ',') -cne ($state.Pins -join ',') -or ($check.Status -join "`n") -cne ($state.Status -join "`n")) {
        throw 'ship checkout changed during proof'
      }
      Assert-ShipJobIdle $job
      foreach ($folder in $check.Stage) {
        $dest = [IO.Directory]::CreateDirectory((Join-Path $save 'stage7_replaced'))
        Assert-PlainDirectory $dest
        [IO.Directory]::Move($folder.FullName, (Join-Path $dest.FullName $folder.Name))
        Log "moved $($folder.FullName) to $($dest.FullName)"
      }
      $before = Read-PcFreeBytes $drive
      Remove-CleanupDirectory $dir
      $after = Read-PcFreeBytes $drive
      Add-WouldFree @{ FreeBytes = [Math]::Max(0L, ($after - $before)) }
      Log "removed $path ($detail, disk free before $before bytes, after $after bytes)"
    } catch { Log "kept $path (ship checkout: $($_.Exception.Message))" }
    finally {
      if ($mirrorLock) { $mirrorLock.Dispose() }
      if ($lease) { $lease.Dispose() }
    }
  }
  Log "ship checkouts: candidates $candidates, jobs with a marker but no repo $missing"
}
function Get-RotationHold {
  if (Test-DeepTarget) { return 'free space meets target' }
  if (Cleanup-Paused) { return 'PC pause is active' }
}
function Clear-LaneBackups($dryRun, $mirror, $limit, $start) {
  $script:cleanupKind = 'finished lane backups'
  $backups = Join-Path $root 'runner_backups'
  $seen = '0 candidates seen'
  try {
    if (-not (Test-Path -LiteralPath $backups -PathType Container)) {
      Log "lane backup rotation skipped: $seen, no runner_backups directory"
      return
    }
    Assert-PlainDirectory (Get-Item -LiteralPath $backups -Force)
    $backupName = '\A(build(?:_[b-m])?|work217)_\d{8}_\d{6}\z'
    # This inventory is for reporting only. Rotation always lists the lane again under the refresh lock.
    $counts = @{}; $total = 0
    foreach ($dir in (Get-ChildItem -LiteralPath $backups -Directory -Force)) {
      if ($dir.Name -match $backupName) { $counts[$Matches[1]]++; $total++ }
    }
    if (-not $total) { Log "lane backup rotation skipped: $seen, no matching backup folders"; return }
    $lanes = @($counts.Keys)
    $seen = "$total matching backup folders, eligibility unknown"
    . (Join-Path $PSScriptRoot 'lane_tools_refresh.ps1') -Build $lanes[0] -BackupLibrary
    $eligible = 0
    foreach ($n in $counts.Values) { $eligible += [Math]::Max(0, ($n - $keepBackups)) }
    $seen = "candidates $eligible, backups $total, lanes $($lanes.Count), newest $keepBackups per lane protected"
    if (-not $eligible) { Log "lane backup rotation skipped: $seen"; return }
    Log "lane backup rotation: $seen"
    $startLane = if ($start -match $backupName) { $Matches[1] }
    $passes = @(
      foreach ($laneName in (Get-Rotated $lanes $lanes $startLane)) {
        @{ Lane = $laneName; From = $(if ($laneName -eq $startLane) { $start }) }
      }
      # Visit all other lanes before wrapping to the earlier candidates in the starting lane.
      if ($lanes -contains $startLane) { @{ Lane = $startLane; Before = $start } }
    )
    # All lanes use the same main history, even though each imports its own refresh settings.
    $backupHistory = @{}
    $scan = @{ Hold = '' }
    foreach ($pass in $passes) {
      $scan.Hold = Get-RotationHold
      if ($scan.Hold) { break }
      $laneName = $pass.Lane
      $refreshLock = $null
      try {
        # Never start a refresh. Import only the proof used by a rotating install, under its own lock.
        if ($Build -ne $laneName) { . (Join-Path $PSScriptRoot 'lane_tools_refresh.ps1') -Build $laneName -BackupLibrary }
        try { $refreshLock = Open-CleanupLock (Join-Path $root 'lane_tools_refresh.lock') $dryRun }
        catch { $scan.Hold = "lane_tools_refresh.lock unavailable ($($_.Exception.Message))"; break }
        Remove-OldBackups -mirror $mirror -preview $dryRun -history $backupHistory -from $pass.From -before $pass.Before -stop {
          param($candidate)
          if (Test-JanitorCap 'backup' $candidate.Name $limit) {
            $scan.Hold = if ($script:resume.backup) { "time cap of $limit s at $($candidate.Name)" } else { 'free space meets target' }
          } elseif (Cleanup-Paused) { $scan.Hold = 'PC pause is active' }
          return [bool]$scan.Hold
        } -guard {
          param($candidate)
          $scan.Hold = Get-RotationHold
          if ($scan.Hold) { return $false }
          Step-JanitorGpu
          $script:boardKeep = Read-JanitorKeepList
          if (Get-BoardKeepReason $candidate.FullName) { throw 'on the Board keep list' }
          Assert-NoProcessUses $candidate $script:commandLines
          return $true
        }
      } catch { Log "kept lane backups $laneName ($seen at discovery, $($_.Exception.Message))" }
      finally { if ($refreshLock) { $refreshLock.Dispose() } }
      if ($scan.Hold) { break }
    }
    if ($scan.Hold) {
      if (-not $script:resume.backup) { $script:resume.backup = $start }
      Log "lane backup rotation stopped: $($scan.Hold) ($seen at discovery)"
    }
  } catch { Log "kept lane backups ($seen, $($_.Exception.Message))" }
}
function Clear-ClosedJobOutputs($dryRun, $mirror, $limit) {
  $published = @{}
  $homes = @(Get-DeepChildren (Join-Path $root 'board') '\Aissue-[1-9][0-9]*\z')
  $homes += @(Get-DeepChildren $root '\A(?:job[1-9][0-9]*_[a-z0-9_-]+|opus[1-9][0-9]*)\z')
  foreach ($issueDir in ($homes | Sort-Object LastWriteTimeUtc)) {
    if (Test-DeepTarget) { return }
    if ($script:clock.Elapsed.TotalSeconds -ge $limit) { Log 'time cap: closed jobs remain to be checked'; return }
    Step-JanitorGpu
    $issue = [regex]::Match($issueDir.Name, '\d+').Value
    $issueLock = $null; $lease = $null
    try {
      Assert-PlainDirectory $issueDir
      if ($issueDir.Name -match '[_-]wip(?:_|-|$)') { continue }
      $recent = $issueDir.LastWriteTimeUtc -ge $now.AddHours(-24)
      if ($recent -and $issueDir.Name -notmatch '^opus') { continue }
      if ((Test-Path -LiteralPath (Join-Path $issueDir.FullName 'ship_job_running.bat'))) { continue }
      if (Get-BoardKeepReason $issueDir.FullName) { throw 'on the Board keep list' }
      $inventory = Read-ClosedJobInventory $issueDir
      if (-not ($inventory.Files.Count + $inventory.Clones.Count)) { continue }
      # Only a confirmed job with actual candidates belongs to this pass.
      # An unavailable issue lookup must leave the helper's own relay proof alone.
      $state = Get-BoardRelayIssueState $issue
      $null = $script:finishedOutputHolds.Add($issueDir.FullName)
      if ($recent) { continue }
      if ($state -cne 'closed') { throw "open issue #$issue" }
      Assert-ClosedJobIdle $issueDir $issue
      $issueLock = Open-CleanupLock (Issue-LockPath $issue $temp) $dryRun
      $lease = Open-CleanupLock (Join-Path $issueDir.FullName '.voidsworn-run-active') $dryRun
      $evidenceState = @{ Saved = $false }
      $script:cleanupKind = 'finished job files'
      foreach ($file in $inventory.Files) {
        if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
        if (Cleanup-Paused) { throw 'PC pause is active' }
        Remove-ClosedJobOutput $issueDir $file $issue $mirror $dryRun $inventory $evidenceState
      }
      $script:cleanupKind = 'finished relay clone'
      foreach ($row in $inventory.Clones) {
        if (Test-DeepTarget) { return }
        if ($script:clock.Elapsed.TotalSeconds -ge $limit) { Log 'time cap: Board relay clones remain to be checked'; return }
        Step-JanitorGpu
        $dir = $row.Dir
        $path = $dir.FullName
        $mirrorLock = $null
        try {
          if (Get-BoardKeepReason $path) { throw 'on the Board keep list' }
          if ($row.GitDir -isnot [IO.DirectoryInfo]) { throw 'linked worktree or external Git directory' }
          $processes = Get-CommandLines
          Assert-NoCleanupScriptReference $root @($dir) @($issueDir.FullName) $processes
          Assert-NoProcessUses $dir $processes
          if (Cleanup-Paused) { throw 'PC pause is active' }
          $stats = Measure-CleanupDirectory $dir
          if ($stats.Latest -ge $now.AddHours(-24)) { throw 'checkout changed within 24 hours' }
          $cloneState = Read-BoardRelayCloneState $dir
          $pins = @($cloneState.Pins)
          $relay = $cloneState.Relay
          if (-not $published.ContainsKey($relay)) {
            $published[$relay] = Get-CleanupPublishedTips 'relay clone commits' -Relay2:$relay
          }
          $tips = $published[$relay]
          foreach ($pin in $pins) {
            if (Test-CleanupPublishedCommit $pin $tips @($row.GitDir.FullName)) { continue }
            $inMirror = $false
            if (-not $relay -and (Test-Path -LiteralPath $mirror -PathType Container)) {
              Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
              try {
                if (-not $dryRun) { $mirrorLock = Open-CleanupLock "$mirror.lock" }
                if (-not (Test-Path -LiteralPath (Join-Path $mirror 'info/grafts')) -and
                    (Test-CleanupPublishedCommit $pin $tips @($mirror))) { $inMirror = $true }
              } finally { if ($mirrorLock) { $mirrorLock.Dispose(); $mirrorLock = $null } }
            }
            if ($inMirror) { continue }
            $what = if ($pin -ceq $pins[0]) { 'HEAD' } else { 'local commit' }
            throw "$what $pin is not confirmed on GitHub"
          }
          if ($cloneState.Joined.Count) { Assert-BoardRelayJoinedFiles $cloneState.Joined }
          Ensure-ClosedJobEvidence $issueDir $inventory $issue $dryRun $evidenceState
          $size = Format-CleanupSize $stats
          if (-not $dryRun) {
            if ((Get-BoardRelayIssueState $issue) -cne 'closed') { throw "reopened issue #$issue" }
            Assert-ClosedJobIdle $issueDir $issue
            Assert-PlainDirectory (Get-Item -LiteralPath $path -Force)
            Assert-NoLinkedChildren $path
            $recheck = Read-BoardRelayCloneState $dir
            if ($recheck.Relay -ne $relay -or (@($recheck.Pins) -join ',') -cne ($pins -join ',')) { throw 'Git history changed during proof' }
            if ((Get-BoardRelayJoinedStamp $recheck.Joined) -cne (Get-BoardRelayJoinedStamp $cloneState.Joined)) {
              throw 'joined files changed during proof'
            }
            $script:boardKeep = Read-JanitorKeepList
            if (Get-BoardKeepReason $path) { throw 'on the Board keep list' }
            $processes = Get-CommandLines
            Assert-NoCleanupScriptReference $root @($dir) @($issueDir.FullName) $processes
            Assert-NoProcessUses $dir $processes
            if (Cleanup-Paused) { throw 'PC pause is active' }
            Remove-CleanupDirectory $dir
            $size = $size.Replace('would be freed', 'freed')
          }
          Add-WouldFree $stats
          $joinedNote = if ($cloneState.Joined.Count) { "; $($cloneState.Joined.Count) joined outputs match tracked sha256 list" } else { '' }
          Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) $path ($size; relay clone: HEAD $($pins[0]) confirmed on GitHub$joinedNote)"
        } catch { Log "kept $path (relay clone: $($_.Exception.Message))" }
        finally { if ($mirrorLock) { $mirrorLock.Dispose() } }
      }
    } catch {
      if ($issueDir.Name -match '^opus') {
        Log "closed job scan skipped $($issueDir.FullName): $($_.Exception.Message)"
      } else { Log "kept $($issueDir.FullName) (closed job: $($_.Exception.Message))" }
    } finally {
      if ($lease) { $lease.Dispose() }
      if ($issueLock) { $issueLock.Dispose() }
    }
  }
}
function Read-LiveBuildGodotManifests($godotDir) {
  $dir = Get-Item -LiteralPath $godotDir -Force -ErrorAction SilentlyContinue
  if ($dir -isnot [IO.DirectoryInfo] -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
  $parsed = @{}
  foreach ($pair in @(@('Asset', 'assets/ships/manifest.json'), @('Gen', 'gen/manifest.json'))) {
    $file = Get-Item -LiteralPath (Join-Path $godotDir $pair[1]) -Force -ErrorAction SilentlyContinue
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    try {
      $obj = ([IO.File]::ReadAllText($file.FullName)) | ConvertFrom-Json -ErrorAction Stop
      if ($null -eq $obj) { return $null }
      $parsed[$pair[0]] = $obj
    } catch { return $null }
  }
  return $parsed
}
function Test-LiveBuildGodot($godotDir) {
  return ($null -ne (Read-LiveBuildGodotManifests $godotDir))
}
function Assert-Stage7RemnantSafeToPrune($godotDir, $dir, $liveManifests) {
  if ($null -eq $liveManifests) { throw 'live build\godot manifests missing, linked, or unreadable' }
  $incomingPath = Join-Path $dir.FullName 'incoming'
  if ([IO.Directory]::Exists($incomingPath)) {
    $incInfo = Get-Item -LiteralPath $incomingPath -Force
    Assert-PlainDirectory $incInfo
    foreach ($child in $incInfo.EnumerateFileSystemInfos()) {
      throw "stage7 incoming/ still contains staged entries ($($child.Name))"
    }
  }
  $stagedManifest = Join-Path $dir.FullName 'manifest.json'
  if ((Test-Path -LiteralPath $stagedManifest)) {
    throw 'stage7 staged manifest.json still present (incomplete install)'
  }
  $failedPath = Join-Path $dir.FullName 'failed'
  if ([IO.Directory]::Exists($failedPath)) {
    $failInfo = Get-Item -LiteralPath $failedPath -Force
    Assert-PlainDirectory $failInfo
    foreach ($child in $failInfo.EnumerateFileSystemInfos()) {
      throw "stage7 failed/ still contains rollback recovery entries ($($child.Name))"
    }
  }
  $prevPath = Join-Path $dir.FullName 'previous'
  if ([IO.Directory]::Exists($prevPath)) {
    $prevInfo = Get-Item -LiteralPath $prevPath -Force
    Assert-PlainDirectory $prevInfo
    $prevHulls = @($prevInfo.EnumerateDirectories())
    $hasPrevScene = [IO.File]::Exists((Join-Path $prevInfo.FullName 'ship.scn'))
    if ($hasPrevScene -and -not $prevHulls.Count) {
      throw 'stage7 previous/ship.scn has no matching previous hull folder'
    }
    $shipsMap = if ($liveManifests.Asset.PSObject.Properties['ships']) { $liveManifests.Asset.ships } else { $liveManifests.Asset }
    foreach ($prevHull in $prevHulls) {
      Assert-PlainDirectory $prevHull
      $code = $prevHull.Name
      $liveShipPath = Join-Path $godotDir "assets/ships/$code"
      $liveShipItem = Get-Item -LiteralPath $liveShipPath -Force -ErrorAction SilentlyContinue
      if ($liveShipItem -isnot [IO.DirectoryInfo] -or ($liveShipItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "live ship folder missing for previous/$code (recovery copy kept)"
      }
      # Require every .glb asset backed up in previous/<CODE> (plus at least one non-empty .glb) to exist live,
      # so metadata-only remnants (.glb.import + manifest_entry.json) never delete the only real hull .glb.
      $prevGlbs = @($prevHull.EnumerateFiles('*.glb'))
      foreach ($prevGlb in $prevGlbs) {
        $liveGlb = Get-Item -LiteralPath (Join-Path $liveShipPath $prevGlb.Name) -Force -ErrorAction SilentlyContinue
        if ($liveGlb -isnot [IO.FileInfo] -or ($liveGlb.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $liveGlb.Length -le 0) {
          throw "live hull asset missing or empty for previous/$code/$($prevGlb.Name) (recovery copy kept)"
        }
      }
      $hasLiveGlb = $false
      foreach ($f in $liveShipItem.EnumerateFiles('*.glb')) {
        if (-not ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $f.Length -gt 0) { $hasLiveGlb = $true; break }
      }
      if (-not $hasLiveGlb) {
        throw "live ship folder has no non-empty .glb asset for previous/$code (recovery copy kept)"
      }
      if ($null -eq $shipsMap -or $null -eq $shipsMap.PSObject.Properties[$code]) {
        throw "live assets/ships/manifest.json missing entry for previous/$code (recovery copy kept)"
      }
      if ($hasPrevScene) {
        $liveScenePath = Join-Path $godotDir "gen/ships/$code.scn"
        $liveSceneItem = Get-Item -LiteralPath $liveScenePath -Force -ErrorAction SilentlyContinue
        if ($liveSceneItem -isnot [IO.FileInfo] -or ($liveSceneItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          throw "live scene gen/ships/$code.scn missing for previous/$code (recovery copy kept)"
        }
      }
    }
  }
}
function Open-ShipInstallLock($godotDir, $dryRun) {
  $lockPath = Join-Path $godotDir '.stage7.lock'
  $existing = Get-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
  if ($existing -and ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'ship install lock is a reparse point'
  }
  $win = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
  if ($win) {
    if ($dryRun) {
      if (-not [IO.File]::Exists($lockPath)) { return $null }
      $fs = $null
      try {
        $fs = [IO.File]::Open($lockPath, 'Open', 'ReadWrite', 'ReadWrite')
        $fs.Lock(0, 1)
        $fs.Unlock(0, 1)
        return $null
      } catch {
        throw 'ship install lock (.stage7.lock) is active'
      } finally { if ($fs) { $fs.Dispose() } }
    }
    $fs = $null
    try {
      $fs = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'ReadWrite')
      $fs.Lock(0, 1)
      return @{ Stream = $fs; Locked = $true }
    } catch {
      if ($fs) { $fs.Dispose() }
      throw 'ship install lock (.stage7.lock) is active'
    }
  }
  if ($dryRun) {
    if (-not [IO.File]::Exists($lockPath)) { return $null }
    $fs = $null
    try {
      $fs = [IO.File]::Open($lockPath, 'Open', 'ReadWrite', 'None')
      return $null
    } catch {
      throw 'ship install lock (.stage7.lock) is active'
    } finally { if ($fs) { $fs.Dispose() } }
  }
  try {
    $fs = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
    return @{ Stream = $fs; Locked = $false }
  } catch {
    throw 'ship install lock (.stage7.lock) is active'
  }
}
function Close-ShipInstallLock($handle) {
  if (-not $handle) { return }
  try { if ($handle.Locked) { $handle.Stream.Unlock(0, 1) } } catch {}
  try { $handle.Stream.Dispose() } catch {}
}
function Read-ReplacedOwnerState($repDir) {
  $ownerHulls = [Collections.Generic.List[string]]::new()
  $ownerProtected = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($f in $repDir.EnumerateFiles('*.owner')) {
    if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw "owner marker is a reparse point: $($f.Name)"
    }
    $hull = $f.Name.Substring(0, $f.Name.Length - 6)
    if (-not $hull) { throw "invalid owner marker name: $($f.Name)" }
    $ownerHulls.Add($hull)
    $target = Read-DeepFile $f.FullName
    if (-not $target) { throw "owner marker is empty: $($f.Name)" }
    $null = $ownerProtected.Add([IO.Path]::GetFullPath($target).TrimEnd('\', '/'))
  }
  return @{ Hulls = @($ownerHulls); Protected = $ownerProtected }
}
function Get-ReplacedHullCode([string]$dirName, [string[]]$knownHulls) {
  $stampTail = '\A(?:[1-9][0-9]{2,5}_)?20[0-9]{6}(?:_[0-9]{6})?(?:_[A-Za-z0-9-]+)?\z'
  foreach ($hull in ($knownHulls | Sort-Object Length -Descending)) {
    if ($hull -and $dirName.StartsWith($hull + '_', [StringComparison]::OrdinalIgnoreCase)) {
      $rest = $dirName.Substring($hull.Length + 1)
      if ($rest -cmatch $stampTail) {
        return $hull
      }
    }
  }
  # Strict Voidsworn ship/station hull code grammar only (rejects arbitrary names like manual_keep_20260101).
  if ($dirName -cmatch '\A([A-Z][0-9]{1,2}[a-z]?(?:_[a-z])?(?:_[0-9]{2})?|station_[a-z0-9_]+|(?:voidsworn|corsair|ithar|deathless|hegemony|chorus|sunward|hullbreakers|glasswrights|eclipse|meridian)_[A-Za-z0-9]+|d_[a-z][a-z0-9_]+)(?:_[1-9][0-9]{2,5})?_(20[0-9]{6}(?:_[0-9]{6})?(?:_[A-Za-z0-9-]+)?)\z') {
    return $Matches[1]
  }
  return $null
}
function Clear-LaneToolsSource($dryRun, $limit) {
  $sourceRoot = Join-Path $root 'lane_tools_source'
  if (-not [IO.Directory]::Exists($sourceRoot)) { return }
  $refreshLock = $null
  try {
    $srcDir = Get-Item -LiteralPath $sourceRoot -Force
    Assert-PlainDirectory $srcDir
    try { $refreshLock = Open-CleanupLock (Join-Path $root 'lane_tools_refresh.lock') $dryRun }
    catch { Log "kept lane_tools_source (lane_tools_refresh.lock unavailable: $($_.Exception.Message))"; return }
    $activePrefix = ''
    $curFile = Join-Path $root 'tools_live/current.txt'
    if ((Test-Path -LiteralPath $curFile) -or [IO.File]::Exists($curFile)) {
      # Fail closed: if current.txt exists but is locked, linked, or malformed, keep all snapshots.
      $ver = Read-DeepFile $curFile
      if ($ver -cnotmatch '\A[0-9a-f]{12}\z') {
        throw "tools_live/current.txt is invalid: '$ver'"
      }
      $activePrefix = $ver
    }
    $snapshots = [Collections.Generic.List[IO.DirectoryInfo]]::new()
    $zips = [Collections.Generic.List[IO.FileInfo]]::new()
    $staleStages = [Collections.Generic.List[IO.DirectoryInfo]]::new()
    foreach ($entry in $srcDir.EnumerateFileSystemInfos()) {
      if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($entry -is [IO.DirectoryInfo]) {
        if ($entry.Name -ceq 'main.git') { continue }
        if ($entry.Name -cmatch '\A[0-9a-f]{40}(?:-crlf2?)?\z') { $snapshots.Add($entry) }
        elseif ($entry.Name -cmatch '\A(?:export-[0-9a-f]{32}|(?:build(?:_[b-m])?|work217|tools_live)-stage-[0-9a-f]{32})\z') {
          $staleStages.Add($entry)
        }
      } elseif ($entry -is [IO.FileInfo] -and $entry.Name -cmatch '\Aexport-[0-9a-f]{32}\.zip\z') {
        $zips.Add($entry)
      }
    }
    $processes = Get-CommandLines
    $sortedSnaps = @($snapshots | Sort-Object @{Expression={$_.LastWriteTimeUtc};Descending=$true}, @{Expression={$_.Name};Descending=$true})
    for ($i = 3; $i -lt $sortedSnaps.Count; $i++) {
      Step-JanitorGpu
      if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
      $dir = $sortedSnaps[$i]
      try {
        if ($activePrefix -and $dir.Name.StartsWith($activePrefix, [StringComparison]::OrdinalIgnoreCase)) {
          Log "kept lane_tools_source snapshot $($dir.Name) (matches active tools_live version $activePrefix)"
          continue
        }
        Assert-PlainDirectory $dir
        if (Get-BoardKeepReason $dir.FullName) { Log "kept lane_tools_source snapshot $($dir.Name) (on the Board keep list)"; continue }
        Assert-NoProcessUses $dir $processes
        Assert-NoCleanupScriptReference $root @($dir) @($sourceRoot) $processes
        $stats = Measure-CleanupDirectory $dir
        if (-not $dryRun) {
          if (Cleanup-Paused) { Log 'lane_tools_source stopped: PC pause is active'; return }
          Assert-NoLinkedChildren $dir.FullName
          # Atomic rename out of the trusted <tree>-crlf2 name before deleting so a locked file never leaves a partial snapshot.
          $quarantine = Join-Path $sourceRoot ('export-' + [guid]::NewGuid().ToString('N'))
          [IO.Directory]::Move($dir.FullName, $quarantine)
          Remove-CleanupDirectory (Get-Item -LiteralPath $quarantine -Force)
        }
        Add-WouldFree $stats
        Log "lane_tools_source $(if ($dryRun) { 'would remove' } else { 'removed' }) snapshot $($dir.FullName) ($(Format-CleanupSize $stats); keep newest 3)"
      } catch { Log "kept lane_tools_source snapshot $($dir.FullName) ($($_.Exception.Message))" }
    }
    $sortedZips = @($zips | Sort-Object @{Expression={$_.LastWriteTimeUtc};Descending=$true}, @{Expression={$_.Name};Descending=$true})
    for ($i = 3; $i -lt $sortedZips.Count; $i++) {
      Step-JanitorGpu
      if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
      $file = $sortedZips[$i]
      try {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'linked file' }
        if (Get-BoardKeepReason $file.FullName) { Log "kept lane_tools_source zip $($file.Name) (on the Board keep list)"; continue }
        Assert-NoProcessUses $file $processes
        Assert-NoCleanupScriptReference $root @($file) @($sourceRoot) $processes
        $tally = New-FreeTally
        Add-FreeTally $tally $file
        $stats = @{ FreeTally = $tally; FreeBytes = (Complete-FreeTally $tally).Free }
        if (-not $dryRun) {
          if (Cleanup-Paused) { Log 'lane_tools_source stopped: PC pause is active'; return }
          [IO.File]::Delete($file.FullName)
        }
        Add-WouldFree $stats
        Log "lane_tools_source $(if ($dryRun) { 'would remove' } else { 'removed' }) zip $($file.FullName) ($($file.Length) bytes; keep newest 3)"
      } catch { Log "kept lane_tools_source zip $($file.FullName) ($($_.Exception.Message))" }
    }
    foreach ($dir in ($staleStages | Sort-Object LastWriteTimeUtc)) {
      Step-JanitorGpu
      if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
      try {
        Assert-PlainDirectory $dir
        if ($dir.LastWriteTimeUtc -ge $now.AddHours(-24)) { continue }
        if (Get-BoardKeepReason $dir.FullName) { Log "kept lane_tools_source stage $($dir.Name) (on the Board keep list)"; continue }
        Assert-NoProcessUses $dir $processes
        Assert-NoCleanupScriptReference $root @($dir) @($sourceRoot) $processes
        $stats = Measure-CleanupDirectory $dir
        if ($stats.Latest -ge $now.AddHours(-24)) { continue }
        if (-not $dryRun) {
          if (Cleanup-Paused) { Log 'lane_tools_source stopped: PC pause is active'; return }
          Assert-NoLinkedChildren $dir.FullName
          Remove-CleanupDirectory $dir
        }
        Add-WouldFree $stats
        Log "lane_tools_source $(if ($dryRun) { 'would remove' } else { 'removed' }) stale stage $($dir.FullName) ($(Format-CleanupSize $stats); >24h old)"
      } catch { Log "kept lane_tools_source stage $($dir.FullName) ($($_.Exception.Message))" }
    }
  } catch { Log "kept lane_tools_source ($($_.Exception.Message))" }
  finally { if ($refreshLock) { $refreshLock.Dispose() } }
}
function Clear-BuildGodotStage7Remnants($dryRun, $limit) {
  $godotDir = Join-Path $root 'build/godot'
  if (-not [IO.Directory]::Exists($godotDir)) { return }
  try {
    $liveManifests = Read-LiveBuildGodotManifests $godotDir
    if ($null -eq $liveManifests) {
      Log "kept build\godot stage7 remnants (live build\godot manifests missing or linked)"
      return
    }
    $dirInfo = Get-Item -LiteralPath $godotDir -Force
    $processes = Get-CommandLines
    # Measure and pre-check candidates before acquiring .stage7.lock so ship installers are not blocked during scans.
    foreach ($dir in @($dirInfo.EnumerateDirectories('.stage7-replaced-*') | Sort-Object LastWriteTimeUtc)) {
      Step-JanitorGpu
      if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
      if ($dir.Name -cnotmatch '\A\.stage7-replaced-[A-Za-z0-9_.-]+\z') { continue }
      $installLock = $null
      try {
        Assert-PlainDirectory $dir
        if (Get-BoardKeepReason $dir.FullName) { Log "kept stage7 remnant $($dir.FullName) (on the Board keep list)"; continue }
        Assert-NoProcessUses $dir $processes
        Assert-NoCleanupScriptReference $root @($dir) @($godotDir) $processes
        $stats = Measure-CleanupDirectory $dir
        if ($dir.LastWriteTimeUtc -ge $now.AddHours(-24) -or $stats.Latest -ge $now.AddHours(-24)) {
          Log "kept stage7 remnant $($dir.FullName) (written within 24 hours)"
          continue
        }
        Assert-Stage7RemnantSafeToPrune $godotDir $dir $liveManifests
        $installLock = Open-ShipInstallLock $godotDir $dryRun
        $liveNow = Read-LiveBuildGodotManifests $godotDir
        Assert-Stage7RemnantSafeToPrune $godotDir $dir $liveNow
        if (-not $dryRun) {
          if (Cleanup-Paused) { Log 'stage7 remnants stopped: PC pause is active'; return }
          Assert-NoLinkedChildren $dir.FullName
          Remove-CleanupDirectory $dir
        }
        Add-WouldFree $stats
        Log "stage7 remnant $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($(Format-CleanupSize $stats); >24h old)"
      } catch { Log "kept stage7 remnant $($dir.FullName) ($($_.Exception.Message))" }
      finally { Close-ShipInstallLock $installLock }
    }
  } catch { Log "kept build\godot stage7 remnants ($($_.Exception.Message))" }
}
function Clear-BuildGodotReplaced($dryRun, $limit) {
  $godotDir = Join-Path $root 'build/godot'
  $replacedRoot = Join-Path $godotDir '_replaced'
  if (-not [IO.Directory]::Exists($replacedRoot)) { return }
  try {
    $liveManifests = Read-LiveBuildGodotManifests $godotDir
    if ($null -eq $liveManifests) {
      Log "kept build\godot\_replaced (live build\godot manifests missing or linked)"
      return
    }
    $repDir = Get-Item -LiteralPath $replacedRoot -Force
    Assert-PlainDirectory $repDir
    $ownerState = Read-ReplacedOwnerState $repDir
    $knownHulls = [Collections.Generic.List[string]]::new()
    foreach ($h in $ownerState.Hulls) { $knownHulls.Add($h) }
    $shipsMap = if ($liveManifests.Asset.PSObject.Properties['ships']) { $liveManifests.Asset.ships } else { $liveManifests.Asset }
    if ($null -ne $shipsMap) {
      foreach ($p in $shipsMap.PSObject.Properties) {
        if ($p.Name) { $knownHulls.Add($p.Name) }
      }
    }
    # Measure and group outside .stage7.lock so ship installers are not blocked while scanning rollback folders.
    $groups = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($dir in $repDir.EnumerateDirectories()) {
      Step-JanitorGpu
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $hullCode = Get-ReplacedHullCode $dir.Name @($knownHulls)
      if (-not $hullCode) {
        Log "kept _replaced folder $($dir.FullName) (unrecognized rollback name)"
        continue
      }
      if (-not $groups.ContainsKey($hullCode)) { $groups[$hullCode] = [Collections.Generic.List[object]]::new() }
      $stats = $null
      $stamp = $dir.LastWriteTimeUtc
      try {
        $stats = Measure-CleanupDirectory $dir
        if ($stats.Latest -gt $stamp) { $stamp = $stats.Latest }
      } catch { $stats = $null }
      $groups[$hullCode].Add([pscustomobject]@{ Dir = $dir; Stats = $stats; Latest = $stamp })
    }
    $processes = Get-CommandLines
    foreach ($hullKey in ($groups.Keys | Sort-Object)) {
      $ordered = @($groups[$hullKey] | Sort-Object @{Expression={$_.Latest};Descending=$true}, @{Expression={$_.Dir.Name};Descending=$true})
      if ($ordered.Count -le 1) { continue }
      for ($i = 1; $i -lt $ordered.Count; $i++) {
        Step-JanitorGpu
        if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
        $row = $ordered[$i]
        $dir = $row.Dir
        $installLock = $null
        try {
          Assert-PlainDirectory $dir
          $normPath = [IO.Path]::GetFullPath($dir.FullName).TrimEnd('\', '/')
          if ($ownerState.Protected.Contains($normPath)) {
            Log "kept _replaced rollback $($dir.FullName) (referenced by owner marker)"
            continue
          }
          if (Get-BoardKeepReason $dir.FullName) { Log "kept _replaced rollback $($dir.FullName) (on the Board keep list)"; continue }
          Assert-NoProcessUses $dir $processes
          Assert-NoCleanupScriptReference $root @($dir) @($replacedRoot) $processes
          $stats = if ($null -ne $row.Stats) { $row.Stats } else { Measure-CleanupDirectory $dir }
          if ($dir.LastWriteTimeUtc -ge $now.AddDays(-7) -or $stats.Latest -ge $now.AddDays(-7)) {
            Log "kept _replaced rollback $($dir.FullName) (within 7-day retention window)"
            continue
          }
          # Take .stage7.lock briefly around final fail-closed owner verification and removal.
          $installLock = Open-ShipInstallLock $godotDir $dryRun
          if ($null -eq (Read-LiveBuildGodotManifests $godotDir)) { throw 'live build\godot manifests missing or unreadable' }
          $ownerNow = Read-ReplacedOwnerState $repDir
          if ($ownerNow.Protected.Contains($normPath)) {
            Log "kept _replaced rollback $($dir.FullName) (referenced by owner marker)"
            continue
          }
          if (-not $dryRun) {
            if (Cleanup-Paused) { Log '_replaced rollback cleanup stopped: PC pause is active'; return }
            Assert-NoLinkedChildren $dir.FullName
            Remove-CleanupDirectory $dir
          }
          Add-WouldFree $stats
          Log "_replaced rollback $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($(Format-CleanupSize $stats); hull $hullKey >7d old, keeping newest $($ordered[0].Dir.Name))"
        } catch { Log "kept _replaced rollback $($dir.FullName) ($($_.Exception.Message))" }
        finally { Close-ShipInstallLock $installLock }
      }
    }
  } catch { Log "kept build\godot\_replaced ($($_.Exception.Message))" }
}
function Test-SlotLeftoverEmptyOrScratch($dir, $files) {
  if (-not $files.Count) { return 'empty leftover folder >48h old' }
  foreach ($file in $files) {
    $rel = $file.FullName.Substring($dir.FullName.Length + 1).Replace('\', '/')
    if ($rel -ceq 'leftovers.txt') {
      $text = Read-DeepFile $file.FullName
      if ($text -and $text -cne 'slot had no work to save before relay') { return $null }
      continue
    }
    if ($rel -cmatch '(?:\A|/)\.godot/(.+)\z' -and (Test-GeneratedImportFile $Matches[1])) { continue }
    return $null
  }
  return 'no-work or rebuildable-cache leftover >48h old'
}
function Assert-SlotLeftoverRelayed($dir, $files, $mirror, $dryRun, [ref]$relayLock) {
  $places = @(Get-AttemptRelayPlaces $dir $dir.Name $mirror | Where-Object { $_.Locator })
  if (-not $places.Count) { throw 'un-relayed outputs (no verified relay receipt)' }
  $place = $places[0]
  if ($place.Locator -cmatch '[\\/]') { throw "unexpected nested relay receipt path: $($place.Locator)" }
  $receiptPath = Join-Path $dir.FullName $place.Locator
  $receiptFile = Get-Item -LiteralPath $receiptPath -Force -ErrorAction Stop
  if ($receiptFile -isnot [IO.FileInfo] -or ($receiptFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "relay receipt is not a plain file: $($place.Locator)"
  }
  if ($receiptFile.LastWriteTimeUtc -ge $now.AddHours(-48)) { throw 'relay receipt is not older than 48 hours' }
  # Exclude ONLY the single validated root receipt file itself; every other file (including source.json or extra notes) must be proven on the relay.
  $payloadFiles = @($files | Where-Object {
    $rel = $_.FullName.Substring($dir.FullName.Length + 1).Replace('\', '/')
    $rel -cne $place.Locator
  })
  if (-not $payloadFiles.Count) { throw 'relay receipt names no leftover files' }
  if (@($payloadFiles | Where-Object { $_.FullName -match '[\r\n]' }).Count) { throw 'leftover path contains a newline' }
  $store = $place.Mirror
  if (-not $place.Legacy -and -not (Test-SecondRelayMirror $store) -and -not (Test-Path -LiteralPath (Join-Path $store 'HEAD') -PathType Leaf)) {
    throw 'relay mirror is not present'
  }
  if (-not $dryRun) {
    if ($place.Legacy) { $relayLock.Value = Open-MirrorWriterLock $store }
    else { $relayLock.Value = Open-CleanupLock "$store.lock" }
  }
  $tree = Get-DirectRelayTree $place.Branch $place.Leaf $store $dryRun -Legacy:([bool]$place.Legacy)
  $hashes = @(Salvage-Git @('--git-dir', $store, 'hash-object', '--no-filters', '--stdin-paths') @($payloadFiles | ForEach-Object { $_.FullName }))
  if ($hashes.Count -ne $payloadFiles.Count) { throw 'could not hash all leftover files' }
  for ($i = 0; $i -lt $payloadFiles.Count; $i++) {
    $rel = $payloadFiles[$i].FullName.Substring($dir.FullName.Length + 1).Replace('\', '/')
    if ($tree["$($place.Leaf)/$rel"] -cne $hashes[$i]) {
      throw "leftover file not proven on relay: $rel"
    }
  }
  return "relayed on pc-out-$($place.Branch)/$($place.Leaf) >48h ago"
}
function Clear-SlotBoundedRetention($dryRun, $mirror, $limit) {
  $slotsRoot = Join-Path $root 'slots'
  if (-not [IO.Directory]::Exists($slotsRoot)) { return }
  $processes = Get-CommandLines
  # 1. GPU/CPU slot leftovers_* (>48h post-relay-receipt or explicitly empty/stale scratch)
  foreach ($slot in (Get-DeepChildren $slotsRoot '\Aslot_(?:gpu_[0-9]+|cpu)\z')) {
    Step-JanitorGpu
    if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
    $leftovers = @(Get-DeepChildren $slot.FullName '\Aleftovers_[A-Za-z0-9_-]+\z')
    if (-not $leftovers.Count) { continue }
    $slotLease = $null; $slotReset = $null
    try {
      Assert-PlainDirectory $slot
      if (Get-BoardKeepReason $slot.FullName) { throw 'slot is on the Board keep list' }
      if ((Test-Path -LiteralPath (Join-Path $slot.FullName 'hold.txt'))) { throw 'slot hold.txt is active' }
      $slotLease = Open-CleanupLock (Join-Path $slot.FullName '.slot-lease') $dryRun
      $slotReset = Open-CleanupLock (Join-Path $slot.FullName '.slot-reset') $dryRun
      Assert-NoProcessUses $slot $processes
      Assert-NoCleanupScriptReference $root @($slot) @($slot.FullName) $processes
      foreach ($dir in ($leftovers | Sort-Object LastWriteTimeUtc)) {
        Step-JanitorGpu
        if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { break }
        $relayLock = $null
        try {
          Assert-PlainDirectory $dir
          if (Get-BoardKeepReason $dir.FullName) { Log "kept slot leftovers $($dir.FullName) (on the Board keep list)"; continue }
          $files = @(Read-OutputInventory $dir)
          $stats = Measure-CleanupDirectory $dir
          if ($dir.LastWriteTimeUtc -ge $now.AddHours(-48) -or ($files.Count -and $stats.Latest -ge $now.AddHours(-48))) {
            Log "kept slot leftovers $($dir.FullName) (within 48-hour retention window)"
            continue
          }
          $why = Test-SlotLeftoverEmptyOrScratch $dir $files
          if (-not $why) {
            $why = Assert-SlotLeftoverRelayed $dir $files $mirror $dryRun ([ref]$relayLock)
          }
          if (-not $dryRun) {
            if (Cleanup-Paused) { throw 'PC pause is active' }
            Assert-NoLinkedChildren $dir.FullName
            Remove-ProvenOutputFiles $dir $files
          }
          Add-WouldFree $stats
          Log "slot leftovers $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($(Format-CleanupSize $stats); $why)"
        } catch { Log "kept slot leftovers $($dir.FullName) ($($_.Exception.Message))" }
        finally { if ($relayLock) { $relayLock.Dispose() } }
      }
    } catch { Log "kept slot leftovers in $($slot.FullName) ($($_.Exception.Message))" }
    finally {
      if ($slotReset) { $slotReset.Dispose() }
      if ($slotLease) { $slotLease.Dispose() }
    }
  }
  # 2. Orphaned slots\shared_payloads files (nlink == 1, >48h old)
  $payloadPool = Join-Path $slotsRoot 'shared_payloads'
  if ([IO.Directory]::Exists($payloadPool)) {
    $payloadLock = $null
    try {
      $poolDir = Get-Item -LiteralPath $payloadPool -Force
      Assert-PlainDirectory $poolDir
      if (Get-BoardKeepReason $payloadPool) { throw 'on the Board keep list' }
      Assert-NoProcessUses $poolDir $processes
      $lockPath = Assert-PayloadPath $payloadPool '.lock'
      if (-not $dryRun) { $payloadLock = Open-PayloadLock $payloadPool 0 }
      elseif ([IO.File]::Exists($lockPath)) { $payloadLock = [IO.File]::Open($lockPath, 'Open', 'Read', 'None') }
      foreach ($file in @($poolDir.EnumerateFiles() | Sort-Object LastWriteTimeUtc)) {
        Step-JanitorGpu
        if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { break }
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($file.Name -cnotmatch '\A[0-9a-f]{64}(?:-[0-9]+)?\.bin\z') { continue }
        if ($file.LastWriteTimeUtc -ge $now.AddHours(-48)) { continue }
        if (Get-BoardKeepReason $file.FullName) { continue }
        try {
          $id = Get-FileIdentity $file.FullName
          if ($null -eq $id) { Log "kept shared payload $($file.Name) (hard link count unavailable)"; continue }
          if ($id.Links -ne 1) { continue }
          if (-not $dryRun) {
            if (Cleanup-Paused) { Log 'shared_payloads cleanup stopped: PC pause is active'; return }
            $idNow = Get-FileIdentity $file.FullName
            if ($null -eq $idNow -or $idNow.Links -ne 1) { continue }
            if ($file.IsReadOnly) { $file.IsReadOnly = $false }
            [IO.File]::Delete($file.FullName)
          }
          Add-WouldFree @{ FreeBytes = [long]$file.Length }
          Log "shared payload $(if ($dryRun) { 'would remove' } else { 'removed' }): $($file.FullName) ($($file.Length) bytes; orphaned nlink=1, >48h old)"
        } catch { Log "kept shared payload $($file.FullName) ($($_.Exception.Message))" }
      }
    } catch { Log "kept slots\shared_payloads ($($_.Exception.Message))" }
    finally { if ($payloadLock) { $payloadLock.Dispose() } }
  }
  # 3. Unified slots\shared_godot retention runs via Clear-SharedGodotCache (preserving mirror main, all queue/queue_b pins,
  # active fleet identity, and active slot locks with atomic rename-before-delete).
}
function Trim-AdmissionLog($file, $dryRun, $processes) {
  # Keep the same 8 MiB tail that gpu_queue.js reads, with room between trims.
  if ($file.Length -le 16MB -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
  if (Get-BoardKeepReason $file.FullName) { return }
  Assert-NoProcessUses $file $processes
  $path = $file.FullName
  $identity = Get-FileIdentity $path
  if (-not $identity -or $identity.Links -ne 1) { return }
  $reader = [IO.BinaryReader]::new($file.Open([IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite))
  try {
    $size = $reader.BaseStream.Length
    if ($size -le 16MB) { return }
    $reader.BaseStream.Position = $size - 8MB - 1
    $tail = $reader.ReadBytes(8MB + 1)
  } finally { $reader.Dispose() }
  $start = [Array]::IndexOf($tail, [byte]10) + 1
  if (-not $start -or $tail.Length -ne 8MB + 1) { return }
  $keep = $tail.Length - $start
  if (-not $dryRun) {
    if (Cleanup-Paused) { return }
    $tmp = "$path.$([guid]::NewGuid()).tmp"
    $out = [IO.File]::Open($tmp, 'CreateNew', 'Write', 'None')
    try {
      try { $out.Write($tail, $start, $keep) } finally { $out.Dispose() }
      # Allow appends during the copy. Exclude writers only for the final check and atomic swap.
      $guard = $file.Open([IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'Read, Delete')
      try {
        $current = Get-FileIdentity $path
        if ($guard.Length -ne $size -or $current.Id -ne $identity.Id -or $current.Links -ne 1) { return }
        [IO.File]::Replace($tmp, $path, [NullString]::Value)
      } finally { $guard.Dispose() }
    } finally { [IO.File]::Delete($tmp) }
  }
  Add-WouldFree @{ FreeBytes = $size - $keep }
  Log "queue admission log $(if ($dryRun) { 'would trim' } else { 'trimmed' }): $path ($size to $keep bytes)"
}
function Clear-QueueLogs($dryRun, $limit) {
  $processes = Get-CommandLines
  $terminalStatuses = @('done', 'failed', 'job_error', 'canceled', 'cancelled', 'stopped', 'timeout', 'timed_out', 'passed', 'completed')
  foreach ($queueName in @('queue', 'queue_b')) {
    $qDir = Join-Path $root $queueName
    $logsDir = Join-Path $qDir 'logs'
    if (-not [IO.Directory]::Exists($logsDir)) { continue }
    try {
      $dirInfo = Get-Item -LiteralPath $logsDir -Force
      Assert-PlainDirectory $dirInfo
      $activeBats = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
      foreach ($sub in @('', 'running', 'parallel', 'parked', 'dispatch', 'prepare')) {
        $checkDir = if ($sub) { Join-Path $qDir $sub } else { $qDir }
        if (-not [IO.Directory]::Exists($checkDir)) { continue }
        $subInfo = Get-Item -LiteralPath $checkDir -Force
        if ($subInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        foreach ($bat in $subInfo.EnumerateFiles('*.bat')) { $null = $activeBats.Add($bat.Name) }
      }
      # Group by job stem (<job>.bat) so .bat.log and .bat.status.json count as ONE job pair (keep newest 200 completed pairs).
      $groups = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
      foreach ($file in $dirInfo.EnumerateFiles()) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($file.Name -eq 'gpu_admission.log') {
          Step-JanitorGpu
          if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
          try { Trim-AdmissionLog $file $dryRun $processes }
          catch { Log "kept $($file.FullName) ($($_.Exception.Message))" }
          continue
        }
        if ($file.Name -cmatch '\A(.+\.bat)\.(log|status\.json)\z') {
          $jobBat = $Matches[1]
          $kind = $Matches[2]
          if (-not $groups.ContainsKey($jobBat)) {
            $groups[$jobBat] = [pscustomobject]@{ JobBat = $jobBat; LogFile = $null; StatusFile = $null; Latest = [DateTime]::MinValue }
          }
          $g = $groups[$jobBat]
          if ($kind -ceq 'log') { $g.LogFile = $file } else { $g.StatusFile = $file }
          if ($file.LastWriteTimeUtc -gt $g.Latest) { $g.Latest = $file.LastWriteTimeUtc }
        }
      }
      # Count ONLY complete pairs (both .bat.log AND .bat.status.json with explicit terminal status) toward the
      # newest 200 completed pairs so status-only/incomplete records can never displace a complete pair.
      $completedPairs = [Collections.Generic.List[object]]::new()
      foreach ($g in $groups.Values) {
        if ($activeBats.Contains($g.JobBat)) { continue }
        if ($null -eq $g.LogFile -or $null -eq $g.StatusFile) { continue }
        try {
          $statusObj = (Read-DeepFile $g.StatusFile.FullName) | ConvertFrom-Json -ErrorAction Stop
          if ($null -eq $statusObj) { continue }
          if ($statusObj.PSObject.Properties['parked'] -and $statusObj.parked) { continue }
          if ($statusObj.PSObject.Properties['target'] -and $statusObj.target -and ([string]$statusObj.target).StartsWith('parked/', [StringComparison]::OrdinalIgnoreCase)) { continue }
          $st = if ($statusObj.PSObject.Properties['status'] -and $statusObj.status) { ([string]$statusObj.status).Trim().ToLowerInvariant() } else { '' }
          if ($st -notin $terminalStatuses) { continue }
          $completedPairs.Add($g)
        } catch { continue }
      }
      $ordered = @($completedPairs | Sort-Object @{Expression={$_.Latest};Descending=$true}, @{Expression={$_.JobBat};Descending=$true})
      for ($i = 200; $i -lt $ordered.Count; $i++) {
        Step-JanitorGpu
        if ((Test-DeepTarget) -or $script:clock.Elapsed.TotalSeconds -ge $limit) { return }
        $pair = $ordered[$i]
        if ($pair.Latest -ge $now.AddDays(-14)) { continue }
        $pairFiles = @()
        if ($null -ne $pair.LogFile) { $pairFiles += $pair.LogFile }
        if ($null -ne $pair.StatusFile) { $pairFiles += $pair.StatusFile }
        if (-not $pairFiles.Count) { continue }
        try {
          $totalBytes = 0L
          foreach ($f in $pairFiles) {
            if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked queue log file: $($f.Name)" }
            if (Get-BoardKeepReason $f.FullName) { throw "on the Board keep list: $($f.Name)" }
            Assert-NoProcessUses $f $processes
            $totalBytes += [long]$f.Length
          }
          if (-not $dryRun) {
            if (Cleanup-Paused) { Log 'queue logs cleanup stopped: PC pause is active'; return }
            # Delete .log before .status.json so an interrupted removal keeps the status record.
            foreach ($f in $pairFiles) { [IO.File]::Delete($f.FullName) }
          }
          Add-WouldFree @{ FreeBytes = $totalBytes }
          Log "queue log pair $(if ($dryRun) { 'would remove' } else { 'removed' }): $($pair.JobBat) ($($pairFiles.Count) file(s), $totalBytes bytes; completed >14d old, keeping newest 200 pairs)"
        } catch { Log "kept queue log pair $($pair.JobBat) ($($_.Exception.Message))" }
      }
    } catch { Log "kept $queueName\logs ($($_.Exception.Message))" }
  }
}
function Invoke-BoundedRetentionCleanup($dryRun, $mirror, $limit) {
  $script:cleanupKind = 'other existing cleanup'
  try { Clear-LaneToolsSource $dryRun $limit }
  catch { Log "lane_tools_source retention skipped ($($_.Exception.Message))" }
  try { Clear-BuildGodotStage7Remnants $dryRun $limit }
  catch { Log "build\godot stage7 retention skipped ($($_.Exception.Message))" }
  try { Clear-BuildGodotReplaced $dryRun $limit }
  catch { Log "build\godot\_replaced retention skipped ($($_.Exception.Message))" }
  try { Clear-SlotBoundedRetention $dryRun $mirror $limit }
  catch { Log "slot bounded retention skipped ($($_.Exception.Message))" }
  try { Clear-QueueLogs $dryRun $limit }
  catch { Log "queue logs retention skipped ($($_.Exception.Message))" }
}
function Read-DeepFile($path) {
  $file = Get-Item -LiteralPath $path -Force
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain file: $path" }
  return [IO.File]::ReadAllText($file.FullName).Trim()
}
function Get-DeepLiveLanes {
  $all = @('board') + @(foreach ($letter in 'b','c','d','e','f','g','h','i','j','k','l') { "board_$letter" })
  # Use the Board's explicit list if published. Without it, only take a list from the running PC queue,
  # never from an old dispatch script or a guessed lane letter. The shared A/B watches stay live.
  try {
    $file = Join-Path $root 'board/live_lanes.txt'
    Assert-PlainDirectory (Get-Item -LiteralPath (Split-Path -Parent $file) -Force)
    if ((Test-Path -LiteralPath $file)) {
      $live = @((Read-DeepFile $file) -split '[\s,]+' | Where-Object { $_ })
      if (-not $live.Count -or @($live | Where-Object { $_ -notin $all }).Count) { throw 'live_lanes.txt is not a list of board lane folders' }
      return $live
    }
    $queues = @(
      foreach ($process in (Get-CommandLines)) {
        if ((-not $test -and $process.Name -notmatch '^powershell(?:\.exe)?$') -or
            $process.Line -notmatch '(?i)\s-File\s+(?:"([^"]+)"|(\S+))') { continue }
        $path = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
        $queueName = Split-Path -Leaf $path
        if ((Split-Path -Parent $path) -eq (Join-Path $root 'board') -and
            $queueName -match '\A(?:lane_queue_\d+|queue_1202)\.ps1\z') { $path }
        elseif ($queueName -eq 'queue_1202.ps1' -and
            $path.Replace('\','/') -match ('\A' + [regex]::Escape($root.Replace('\','/')) + '/tools_live/[0-9a-f]{12}/pc/queue_1202\.ps1\z')) { $path }
      }
    ) | Select-Object -Unique
    if (-not $queues) { throw 'no published live lane list or active Board queue inventory' }
    $live = @('board','board_b')
    $tuple = '\s*@\(''[A-L]'',''build_[a-z]'',''(board(?:_[b-l])?)''\)\s*'
    foreach ($queue in $queues) {
      $scriptText = Read-DeepFile $queue
      $declaration = @($scriptText -split '\r?\n' | Where-Object { $_ -match '^\s*\$lanes\s*=' })
      if ($declaration.Count -ne 1 -or $declaration[0] -notmatch "^\s*\`$lanes\s*=\s*@\($tuple(?:,$tuple)*\)\s*$") {
        throw 'the active Board queue lane declaration could not be read'
      }
      $live += @([regex]::Matches($declaration[0], $tuple) | ForEach-Object { $_.Groups[1].Value })
      # The running Board queue can leave a lane off its dispatch rotation while it is only held, not retired.
      # Only its explicit "G, H, J out of service" notice can retire lanes in this older inventory format.
      $retired = @(
        foreach ($mark in [regex]::Matches($scriptText, '(?m)^\s*#[^\r\n]*?\b([A-L](?:,\s*[A-L])*)\s+out of service\b')) {
          foreach ($letter in ($mark.Groups[1].Value -split ',\s*')) { "board_$($letter.ToLowerInvariant())" }
        }
      )
      $live += @($all | Where-Object { $_ -notin $retired })
    }
    return $live
  } catch { Log "retired lanes kept: $($_.Exception.Message)"; return $all }
}
function New-DeepCandidate($kind, $dir, $guard, $lane = '', $issue = '', $hours = 0.5) {
  [pscustomobject]@{ Kind = $kind; Dir = $dir; Guard = $guard; Lane = $lane; Issue = $issue; Hours = $hours; Size = 0L }
}
function Get-DeepCandidates {
  $live = @(Get-DeepLiveLanes)
  foreach ($lane in (Get-DeepChildren $root '\Aboard(?:_[b-l])?\z')) {
    foreach ($copy in (Get-DeepChildren $lane.FullName '\Arepo-kept-[0-9a-z-]+\z')) {
      New-DeepCandidate 'kept checkout' $copy $lane $lane.Name
    }
    foreach ($job in (Get-DeepChildren $lane.FullName '\Aissue-[1-9][0-9]*\z')) {
      Assert-PlainDirectory $lane
      $issue = $job.Name.Substring(6)
      foreach ($capture in (Get-DeepChildren $job.FullName '\A(?:bench|look[-_]bench)\z')) {
        New-DeepCandidate 'lane capture' $capture $job $lane.Name $issue
      }
      foreach ($shots in (Get-DeepChildren $job.FullName '\Ashots\z')) {
        New-DeepCandidate 'old shots' $shots $job $lane.Name $issue 168
      }
    }
    if ($lane.Name -notin $live) {
      foreach ($repo in (Get-DeepChildren $lane.FullName '\Arepo\z')) {
        New-DeepCandidate 'retired checkout' $repo $lane $lane.Name
      }
    }
  }
  foreach ($dir in (Get-DeepChildren $root '\Arepo-mirror-[b-l]\.git\z')) {
    $lane = 'board_' + $dir.Name.Substring(12, 1)
    if ($lane -notin $live) { New-DeepCandidate 'retired mirror' $dir $dir.Parent $lane }
  }
  foreach ($dir in (@(Get-DeepChildren $root '\Alook_bench_[a-z0-9_-]+\z') +
      @(Get-DeepChildren (Join-Path $root 'look_bench') '\A(?!runs\z|sheets\z|repo\z|tool\z)[a-z0-9_-]+\z'))) {
    New-DeepCandidate 'look bench home' $dir $dir '' '' 24
  }
  # Leave the slot directory and its lock in place for a later runner. Only its rebuildable checkouts occupy space.
  foreach ($slot in (Get-DeepChildren (Join-Path $root 'work217') '\Aslot_(?:deepseek|deepseekpro|kimi|kimicode|sonnet|opus|openai)\z')) {
    foreach ($repo in (Get-DeepChildren $slot.FullName '\Arepo(?:-kept-[0-9a-z-]+)?\z')) {
      New-DeepCandidate 'idle slot' $repo $slot '' '' 168
    }
  }
}
function Get-DeepArchive($kind, $dir) {
  $board = Get-Item -LiteralPath (Join-Path $root 'board') -Force
  Assert-PlainDirectory $board
  $dateRoot = Join-Path $board.FullName "${kind}_$($now.ToString('yyyyMMdd'))"
  if ((Test-Path -LiteralPath $dateRoot)) { Assert-PlainDirectory (Get-Item -LiteralPath $dateRoot -Force) }
  $tag = $dir.FullName.Substring($root.Length + 1) -replace '[\\/]+', '_'
  # A verified save may exist from an earlier attempt whose remove failed. Never overwrite it.
  return Join-Path $dateRoot ($tag + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
}
function Save-DeepCheckout($dir, $mirror, $dryRun) {
  Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
  $state = Get-RepoCleanupState $dir.FullName $mirror '' $true $true
  $work = $state.Local.Count -or $state.Status.Count -ne $state.Caches.Count
  if ($work -or $state.Superseded.Count) {
    $backup = Get-DeepArchive 'kept_saves' $dir
    if ($work -and -not $dryRun) { Save-CheckoutSalvage $dir.FullName $mirror $state $backup }
    if ($state.Superseded.Count -and -not $dryRun) { Save-SupersededArchive $dir.FullName $state.Superseded "${backup}_superseded" }
    Log "deep checkout $(if ($dryRun) { 'would save' } else { 'saved and verified' }): $($dir.FullName) -> $backup"
  }
}
function Test-DeepTarget {
  return $script:stopAtTarget -and (Read-PcFreeBytes $drive) -ge $disk.Target * 1GB
}
function Read-JanitorKeepList {
  $keeps = Read-BoardKeepList (Join-Path $root 'janitor_keep.txt')
  # The Dec 1 handoff explicitly holds this copy. Preserve the hold on installations whose list predates it.
  $hold = Join-Path $root 'board_d/repo-kept-50a2b06ebbe14ffe9c2172c399b24419'
  if ($keeps -notcontains $hold -and (Test-Path -LiteralPath $hold)) { $keeps += $hold }
  return ,$keeps
}
function Get-DeepFinishedJob($row) {
  $state = (Read-DeepFile (Join-Path $row.Guard.FullName 'status.json')) | ConvertFrom-Json
  if (-not $state.finished -or $state.status -notin @('checked_push','unverified','no_changes')) {
    throw 'lane job is not finished and delivered'
  }
  return $state
}
function Get-DeepPublishedTree($row, $state, $mirror) {
  $branch = "codex/issue-$($row.Issue)"
  $commit = $state.commit
  if ($state.branch -cne $branch -or $commit -notmatch '\A[0-9a-f]{40}\z' -or
      ($state.status -ne 'checked_push' -and $state.confirmed_commit -cne $commit)) {
    throw 'no checked push or matching confirmed commit for this issue'
  }
  $source = if ($test) { $env:PC_TEST_SOURCE } else { 'https://github.com/rcbailey12/voidsworn' }
  if (-not $source) { throw 'fixture origin was not set' }
  Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
  $refs = Invoke-BoundedMirrorGit @('ls-remote','--heads',$source,"refs/heads/$branch",'refs/heads/main') 30 'published capture branch' -NativeGit
  if ($refs.Code -ne 0) { throw 'the published branch could not be checked on origin' }
  $verified = $false
  foreach ($line in $refs.Lines) {
    if ($line -match '\A([0-9a-f]{40})\s+refs/heads/') {
      $tip = $Matches[1]
      $null = Read-CleanupGit @('--git-dir',$mirror,'merge-base','--is-ancestor',$commit,$tip)
      if ($gitExit -eq 0) { $verified = $true; break }
    }
  }
  if (-not $verified) { throw 'the recorded commit is not proven on the current origin branch or main' }
  $prefix = "docs/shots/issue-$($row.Issue)-codex"
  $tree = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($line in @(Salvage-Git @('--git-dir',$mirror,'-c','core.quotepath=false','ls-tree','-r',$commit,'--',$prefix))) {
    if ($line -cmatch "\A100(?:644|755) blob ([0-9a-f]{40})\t$prefix/(.+)\z") { $tree[$Matches[2]] = $Matches[1] }
  }
  return ,$tree
}
function Assert-PushedShots($dir, $tree, $mirror) {
  $files = @(Get-ChildItem -LiteralPath $dir.FullName -File -Recurse -Force)
  if (-not $files.Count) { throw 'no pushed picture files to verify' }
  $hashes = @(Salvage-Git @('--git-dir',$mirror,'hash-object','--no-filters','--stdin-paths') @($files | ForEach-Object { $_.FullName }))
  if ($hashes.Count -ne $files.Count) { throw 'picture hashes could not be read' }
  for ($i = 0; $i -lt $files.Count; $i++) {
    $rel = $files[$i].FullName.Substring($dir.FullName.Length + 1).Replace('\','/')
    if ($tree[$rel] -cne $hashes[$i]) { throw "picture or sidecar not proven on the pushed branch: $rel" }
  }
}
function Save-DeepSheets($sheets, $dryRun) {
  if (-not $sheets) { return }
  $dest = Get-DeepArchive 'kept_sheets' $sheets.Parent
  $files = @(Get-ChildItem -LiteralPath $sheets.FullName -File -Recurse -Force)
  if (-not $files.Count) { throw 'sheet folder has no files' }
  if (-not $dryRun) {
    Assert-PlainDirectory ([IO.Directory]::CreateDirectory((Split-Path -Parent $dest)))
    Assert-PlainDirectory ([IO.Directory]::CreateDirectory($dest))
    foreach ($file in $files) {
      $copy = Join-Path $dest ($file.FullName.Substring($sheets.FullName.Length + 1))
      $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $copy))
      [IO.File]::Copy($file.FullName, $copy, $false)
      if ((Get-FileHash -LiteralPath $file.FullName).Hash -cne (Get-FileHash -LiteralPath $copy).Hash) {
        throw "sheet copy did not verify: $($file.Name)"
      }
    }
  }
  Log "deep sheets $(if ($dryRun) { 'would save' } else { 'saved and verified' }): $($sheets.FullName) -> $dest"
}
function Assert-DeepCapture($row, $dryRun, $primary) {
  $dir = $row.Dir
  $entries = @($dir.EnumerateFileSystemInfos())
  $sheets = $entries | Where-Object { $_.Name -eq 'sheets' }
  $runsDir = $entries | Where-Object { $_.Name -eq 'runs' }
  foreach ($entry in $entries) {
    if ($entry -is [IO.DirectoryInfo] -and $entry.Name -in @('tool','repo','runs','sheets')) { continue }
    if ($entry -is [IO.FileInfo] -and $entry.Name -in @('.voidsworn-run-active','.voidsworn-attempt-active','done.txt','status.txt','result.txt',
        'git_repo.txt','git_tool.txt','preflight.txt','scratch_path.txt','tools.cmd','tools_refresh.txt')) { continue }
    throw "not a recognised capture output: $($entry.Name)"
  }
  if ($sheets) { Assert-PlainDirectory $sheets }
  if ($runsDir) { Assert-PlainDirectory $runsDir }
  $plan = [pscustomobject]@{
    RunsDir = $runsDir; Snapshot = $null; KeepParent = $false
    RelayedRuns = [Collections.Generic.List[IO.DirectoryInfo]]::new()
  }
  if ($runsDir -and -not $dryRun) { $plan.Snapshot = Measure-CleanupDirectory $runsDir -Snapshot }
  $captureRelayed = $false
  if ($row.Kind -eq 'lane capture') {
    $state = Get-DeepFinishedJob $row
    try {
      $tree = Get-DeepPublishedTree $row $state $primary
      if (-not $sheets -and -not $tree.Count) { throw 'no pushed review pictures or local sheets' }
    } catch {
      Assert-DirectRelayProof $dir "codex-$($row.Lane)-$($row.Issue)" (Select-DirectRelayMirror $root "codex-$($row.Lane)-$($row.Issue)" $dir.Name) $dryRun -RequireAllFiles
      $captureRelayed = $true
    }
  } else {
    if ((Read-DeepFile (Join-Path $dir.FullName 'done.txt')) -ne 'PASS') { throw 'look bench did not finish with PASS' }
    if (-not $sheets -and (-not $runsDir -or -not @($runsDir.EnumerateDirectories()).Count)) { throw 'no sheets or relay runs to prove' }
  }
  # A finished pin, local sheets and pushed pictures do not prove the bytes under runs/.
  if ($runsDir) {
    foreach ($run in $runsDir.EnumerateFileSystemInfos()) {
      try {
        Assert-PlainDirectory $run
        if ((Read-DeepFile (Join-Path $run.FullName 'DONE.txt')) -notmatch '\A[0-9a-f]{8}\z') {
          throw 'capture run has no completed pin'
        }
        if (-not $captureRelayed) { Assert-DirectRelayProof $run 'look-bench-runs' (Select-DirectRelayMirror $root 'look-bench-runs' $run.Name) $dryRun -RequireAllFiles }
        $plan.RelayedRuns.Add($run)
      } catch {
        $plan.KeepParent = $true
        Log "deep capture run kept: $($run.FullName) ($($_.Exception.Message))"
      }
    }
  }
  if ($plan.KeepParent) { return $plan }
  foreach ($repo in ($entries | Where-Object { $_.Name -in @('tool','repo') })) {
    Save-DeepCheckout $repo $primary $dryRun
  }
  Save-DeepSheets $sheets $dryRun
  return $plan
}
function Assert-DeepInactive($row, $processes) {
  if ($null -eq $processes) { throw 'running processes could not be checked' }
  # A pre-lock launcher can name its checkout while waiting for this cleanup. Its lock, taken before the
  # batch and inherited by the running job, is what protects the lane. Still check other processes.
  $guardProcesses = if ($row.Kind -in @('kept checkout','idle slot')) {
    ,@($processes | Where-Object { $_.Line -notmatch '[\\/](?:codex_issue|work_issue)\.ps1"?\s+"?run"?(?=\s)' })
  } else { ,$processes }
  if ($row.Kind -eq 'idle slot' -and $row.Dir.Name -eq 'repo') { Assert-NoProcessUses $row.Dir $guardProcesses }
  else { Assert-NoProcessUses $row.Dir $processes }
  if ($row.Kind -ne 'retired mirror' -and $row.Guard.FullName -ne $row.Dir.FullName) {
    Assert-NoProcessUses $row.Guard $guardProcesses
  }
  if ($row.Kind -eq 'retired mirror') {
    $lane = Get-Item -LiteralPath (Join-Path $root $row.Lane) -Force -ErrorAction SilentlyContinue
    if ($lane) { Assert-NoProcessUses $lane $processes }
  }
}
function Assert-RebuildableMirror($dir, $primary) {
  Assert-PlainDirectory (Get-Item -LiteralPath $primary -Force)
  $kind = @(Salvage-Git @('--git-dir',$dir.FullName,'rev-parse','--is-bare-repository'))
  if ($kind[0] -ne 'true') { throw 'not a bare mirror' }
  if ((Test-Path -LiteralPath (Join-Path $dir.FullName 'worktrees'))) { throw 'mirror may have linked worktrees' }
  # Do not drop the last copy of any ref (including reflogs), or remove a mirror serving objects to another checkout.
  $refs = @(Salvage-Git @('--git-dir',$dir.FullName,'rev-list','--all','--reflog'))
  if (-not $refs.Count -or $refs[0] -notmatch '\A[0-9a-f]{40}\z') { throw 'retired mirror history is not verified' }
  $commits = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($commit in (Salvage-Git @('--git-dir',$primary,'rev-list','--all'))) { $null = $commits.Add($commit) }
  foreach ($commit in $refs) {
    if (-not $commits.Contains($commit)) { throw "retired mirror has history not reachable in the shared mirror: $commit" }
  }
}
function Clear-DeepCandidate($row, $dryRun, $primary) {
  $dir = $row.Dir
  $locks = [Collections.Generic.List[System.IDisposable]]::new()
  $lease = $null
  $capture = $null
  try {
    if (-not $dir.FullName.StartsWith($root.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
      throw 'target is outside the PC cleanup root'
    }
    for ($parent = $dir; $parent.FullName -ne $root; $parent = $parent.Parent) {
      Assert-PlainDirectory (Get-Item -LiteralPath $parent.FullName -Force)
    }
    if (Get-BoardKeepReason $dir.FullName) { throw 'on the Board keep list' }
    Assert-DeepInactive $row $script:commandLines
    if ($row.Lane) {
      $board = Join-Path $root $row.Lane
      if ((Test-Path -LiteralPath $board)) {
        Assert-PlainDirectory (Get-Item -LiteralPath $board -Force)
        $laneLock = Open-CleanupLock (Join-Path $board 'repo.checkout.lock') $dryRun
        if ($laneLock) { $locks.Add($laneLock) }
        if ($row.Kind -eq 'kept checkout') {
          $cleanupLock = Open-CleanupLock (Join-Path $board 'repo.cleanup.lock') $dryRun
          if ($cleanupLock) { $locks.Add($cleanupLock) }
        }
      }
    }
    if ($row.Issue) {
      if ($activeLegacy -contains $row.Issue) { throw 'an older runner holds this issue' }
      $issueLock = Open-CleanupLock (Issue-LockPath $row.Issue $temp) $dryRun
      if ($issueLock) { $locks.Add($issueLock) }
    }
    if ($row.Kind -eq 'idle slot') {
      $slotLock = Open-CleanupLock (Join-Path $row.Guard.FullName 'repo.checkout.lock') $dryRun
      if ($slotLock) { $locks.Add($slotLock) }
    }
    if ($row.Kind -in @('look bench home','lane capture','old shots')) {
      # Legacy stand-alone homes have no lease. Don't make a new file inside the tree being age checked.
      $inside = $row.Dir.FullName -eq $row.Guard.FullName
      $lease = Open-CleanupLock (Join-Path $row.Guard.FullName '.voidsworn-run-active') ($dryRun -or $inside)
    }
    $stats = Measure-CleanupDirectory (Get-Item -LiteralPath $dir.FullName -Force) -Snapshot:($row.Kind -eq 'old shots' -and -not $dryRun)
    if ($stats.Latest -gt $now.AddHours(-$row.Hours)) { throw "touched in the last $($row.Hours) hours" }
    if ($row.Kind -in @('retired mirror','retired checkout') -and $row.Lane -in @(Get-DeepLiveLanes)) { throw 'lane is live' }
    $mirror = if ($row.Kind -eq 'kept checkout') { Repo-Mirror $row.Lane } else { $primary }
    # Use nonwaiting writer guards in this pass. A busy mirror must not spend the budget for every kept copy.
    if ($row.Kind -ne 'old shots') {
      $mirrorLock = Open-CleanupLock ($mirror + '.lock') $dryRun
      if ($mirrorLock) { $locks.Add($mirrorLock) }
    }
    if ($row.Kind -in @('lane capture', 'look bench home', 'old shots') -and -not $dryRun) {
      $relayLock = Open-CleanupLock (Join-Path $root 'relay-mirror.git.lock')
      if ($relayLock) { $locks.Add($relayLock) }
      $relay2Lock = Open-CleanupLock (Join-Path $root 'relay2-mirror.git.lock')
      if ($relay2Lock) { $locks.Add($relay2Lock) }
    }
    switch ($row.Kind) {
      { $_ -in @('kept checkout','retired checkout','idle slot') } { Save-DeepCheckout $dir $mirror $dryRun }
      'retired mirror' {
        $retiredLock = Open-CleanupLock ($dir.FullName + '.lock') $dryRun
        if ($retiredLock) { $locks.Add($retiredLock) }
        Assert-RebuildableMirror $dir $primary
      }
      { $_ -in @('look bench home','lane capture') } { $capture = Assert-DeepCapture $row $dryRun $primary }
      'old shots' {
        $state = Get-DeepFinishedJob $row
        if (-not $dryRun) { $locks.Add((Open-CleanupLock ($primary + '.lock'))) }
        try { Assert-DirectRelayProof $dir "codex-$($row.Lane)-$($row.Issue)" (Select-DirectRelayMirror $root "codex-$($row.Lane)-$($row.Issue)" $dir.Name) $dryRun -RequireAllFiles }
        catch { Assert-PushedShots $dir (Get-DeepPublishedTree $row $state $primary) $primary }
      }
    }
    Step-JanitorGpu
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if (-not $dryRun) {
      if ($row.Kind -eq 'old shots') { Assert-CleanupSnapshot $dir $stats }
      else {
        $current = Measure-CleanupDirectory (Get-Item -LiteralPath $dir.FullName -Force)
        if ($current.Bytes -ne $stats.Bytes -or $current.Latest -ne $stats.Latest) { throw 'folder changed during proof' }
      }
      Assert-DeepInactive $row (Get-CommandLines)
      $script:boardKeep = Read-JanitorKeepList
      if (Get-BoardKeepReason $dir.FullName) { throw 'on the Board keep list' }
      if ($row.Kind -in @('retired mirror','retired checkout') -and $row.Lane -in @(Get-DeepLiveLanes)) { throw 'lane is live' }
      if ($capture) {
        if ($capture.RunsDir) { Assert-CleanupSnapshot $capture.RunsDir $capture.Snapshot }
        elseif ((Test-Path -LiteralPath (Join-Path $dir.FullName 'runs'))) { throw 'capture gained a runs folder during proof' }
      }
    }
    if ($capture -and $capture.KeepParent) {
      foreach ($run in $capture.RelayedRuns) {
        if (Test-DeepTarget) { break }
        $runStats = Measure-CleanupDirectory $run
        if (-not $dryRun) { Remove-CleanupDirectory $run }
        Add-WouldFree $runStats
        Log "deep capture run $(if ($dryRun) { 'would remove' } else { 'removed' }): $($run.FullName) ($(Format-CleanupSize $runStats))"
      }
      return
    }
    if (-not $dryRun) {
      if ($lease -and $row.Guard.FullName -eq $dir.FullName) { Remove-HelperFolder $dir $lease }
      else { Remove-CleanupDirectory $dir }
    }
    Add-WouldFree $stats
    Log "deep $($row.Kind) $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($(Format-CleanupSize $stats))"
  } catch { Log "deep $($row.Kind) kept: $($dir.FullName) ($($_.Exception.Message))" }
  finally {
    if ($lease) { $lease.Dispose() }
    foreach ($handle in $locks) { $handle.Dispose() }
  }
}
function Invoke-DeepCleanup($dryRun, $primary, $limit) {
  foreach ($kind in $script:deepKinds) { $script:freedByKind["deep $kind"] = 0L }
  $candidates = @(Get-DeepCandidates)
  $ready = @(
    foreach ($row in (Get-Rotated $candidates @($candidates | ForEach-Object { $_.Dir.FullName }) $resumeAt.deep)) {
      if (Test-JanitorCap 'deep' $row.Dir.FullName ([int]($limit / 3))) { break }
      try {
        if (Get-BoardKeepReason $row.Dir.FullName) { throw 'on the Board keep list' }
        Assert-DeepInactive $row $script:commandLines
        # Cheap age check first. The full scan catches recent changes to files below the root.
        if ($row.Dir.LastWriteTimeUtc -gt $now.AddHours(-$row.Hours)) { throw "touched in the last $($row.Hours) hours" }
        $size = Measure-CleanupDirectory $row.Dir
        if ($size.Latest -gt $now.AddHours(-$row.Hours)) { throw "touched in the last $($row.Hours) hours" }
        $row.Size = $size.FreeBytes
        $row
      } catch { Log "deep $($row.Kind) kept: $($row.Dir.FullName) ($($_.Exception.Message))" }
    }
  )
  foreach ($row in ($ready | Sort-Object @{ Expression = 'Size'; Descending = $true }, @{ Expression = { $_.Dir.FullName } })) {
    if (Test-DeepTarget) { return }
    if (Test-JanitorCap 'deep' $row.Dir.FullName $limit) { break }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    Step-JanitorGpu
    $script:cleanupKind = "deep $($row.Kind)"
    $since = $script:clock.Elapsed.TotalSeconds
    try { Clear-DeepCandidate $row $dryRun $primary }
    catch { if (Skip-VanishedFolder $_ $row.Dir) { continue }; throw }
    Write-FolderTime $row.Dir $since
  }
}
function Review-HeldGpuSlots($dryRun) {
  $slotsRoot = Get-Item -LiteralPath (Join-Path $root 'slots') -Force -ErrorAction SilentlyContinue
  if (-not $slotsRoot) { return }
  Assert-PlainDirectory $slotsRoot
  foreach ($name in (Get-PcGpuFacts).warmSlots) {
    try {
      $slot = Get-Item -LiteralPath (Join-Path $slotsRoot.FullName $name) -Force -ErrorAction SilentlyContinue
      if (-not $slot) { continue }
      Assert-PlainDirectory $slot
      if (-not (Test-Path -LiteralPath (Join-Path $slot.FullName 'hold.txt'))) { continue }
      $listed = Get-BoardKeepReason $slot.FullName
      if ($listed) { throw $listed }
      Assert-NoProcessUses $slot (Get-CommandLines)
      # The job head rechecks a GPU slot with Godot: not while a solo frame-time step is live.
      if (Test-JanitorSolo) { throw 'a GPU solo claim is active' }
      if (Cleanup-Paused) { throw 'PC pause is active' }
      $exe = if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) { 'powershell.exe' } else { 'pwsh' }
      $words = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1'),'slotrehabilitate',$name)
      if ($dryRun) { $words += 'dry' }
      foreach ($line in @(& $exe @words)) { Log $line }
      if ($LASTEXITCODE -ne 0) { throw 'job head could not recheck the slot' }
    } catch { Log "GPU slot hold kept: $name ($($_.Exception.Message))" }
  }
}

function Read-JanitorFreeRamBytes($root) {
  if ($test -and $env:PC_TEST_JANITOR_RAM_MIB) {
    $samples = $env:PC_TEST_JANITOR_RAM_MIB -split ','
    $sample = $samples[[Math]::Min($script:janitorRamRead++, $samples.Count - 1)]
    if ($sample -notmatch '\A[0-9]+\z') { throw 'could not read free physical RAM' }
    return [long]$sample * 1MB
  }
  # Use the same physical RAM reading as GPU admission. A scheduled task may not have the PC's Node on PATH.
  $node = Join-Path $root 'node/node.exe'
  if (-not (Test-Path -LiteralPath $node -PathType Leaf)) { $node = 'node' }
  $bytes = & $node -p "require('node:os').freemem()"
  if ($LASTEXITCODE -ne 0 -or "$bytes" -notmatch '\A[0-9]+\z') { throw 'could not read free physical RAM' }
  return [long]$bytes
}
function Get-JanitorCheckoutStores($root) {
  # Keep the search in the janitor's known checkout layouts. Worktree pointers and junctions are not object stores.
  $repos = @(
    Get-DeepChildren $root '\At3_neon\z'
    Get-DeepChildren (Join-Path $root 'neon_main') '\Arepo\z'
    foreach ($lane in (Get-DeepChildren $root '\Aboard(?:_[b-l])?\z')) {
      Get-DeepChildren $lane.FullName '\Arepo(?:-kept-.+)?\z'
      foreach ($job in (Get-DeepChildren $lane.FullName '\Aissue-[1-9][0-9]*\z')) {
        foreach ($bench in (Get-DeepChildren $job.FullName '\A(?:bench|look[-_]bench)\z')) { Find-JobCheckouts $bench }
      }
    }
    foreach ($slot in (Get-DeepChildren (Join-Path $root 'slots') '\Aslot_(?:cpu|gpu_[0-9]+)\z')) {
      Get-DeepChildren $slot.FullName '\Arepo(?:-kept-.+)?\z'
    }
    foreach ($slot in (Get-DeepChildren (Join-Path $root 'work217') '\Aslot_(?:deepseek|deepseekpro|kimi|kimicode|sonnet|opus|openai)\z')) {
      Get-DeepChildren $slot.FullName '\Arepo(?:-kept-.+)?\z'
    }
    foreach ($job in (Get-DeepChildren (Join-Path $root 'work217') '\Aissue-[1-9][0-9]*-[a-z]+\z')) { Find-JobCheckouts $job }
    $benchRoot = Join-Path $root 'look_bench'
    Get-DeepChildren $benchRoot '\A(?:repo|tool)\z'
    foreach ($bench in (@(Get-DeepChildren $root '\Alook_bench_[a-z0-9_-]+\z') +
        @(Get-DeepChildren $benchRoot '\A(?!runs\z|sheets\z|repo\z|tool\z)[a-z0-9_-]+\z'))) {
      Find-JobCheckouts $bench
    }
    foreach ($job in (Get-DeepChildren $root "(?:$helperJobName|$playtestJobName)")) {
      if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ((Test-Path -LiteralPath (Join-Path $job.FullName 'ship_job_running.bat'))) { continue }
      Find-JobCheckouts $job
    }
  )
  foreach ($repo in $repos) {
    if ($repo.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $git = Get-Item -LiteralPath (Join-Path $repo.FullName '.git') -Force -ErrorAction SilentlyContinue
    if ($git -isnot [IO.DirectoryInfo] -or ($git.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    $head = Get-Item -LiteralPath (Join-Path $git.FullName 'HEAD') -Force -ErrorAction SilentlyContinue
    if ($head -is [IO.FileInfo] -and -not ($head.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $git.FullName }
  }
}
function Clear-StaleGitPacks($root, $now, $dryRun) {
  $mirrors = @(Get-PcStorageMirrors $root)
  $cutoff = $now.AddDays(-1)
  $script:cleanupKind = 'other existing cleanup'
  foreach ($store in ($mirrors + @(Get-JanitorCheckoutStores $root))) {
    if (-not $dryRun -and (Cleanup-Paused)) { return }
    Step-JanitorGpu
    $lock = $null
    try {
      $files = @(Get-MirrorTempPacks $store | Where-Object { $_.LastWriteTimeUtc -lt $cutoff })
      if (-not $files.Count) { continue }
      # Do not unlink a name while a --local clone is enumerating this mirror under its writer lock.
      if ($store -in $mirrors) { $lock = Open-CleanupLock "$store.lock" $dryRun }
      foreach ($file in $files) {
        if (-not $dryRun -and (Cleanup-Paused)) { return }
        $keep = Get-BoardKeepReason $file.FullName
        if ($keep) { Log "kept stale Git temporary pack $($file.FullName) ($keep)"; continue }
        try {
          $handle = Open-UnusedGitTempPack $file
          try {
            $file.Refresh()
            if ($file.LastWriteTimeUtc -ge $cutoff) { continue }
            $tally = New-FreeTally
            Add-FreeTally $tally $file
            if (-not $dryRun) { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop }
          } finally { $handle.Dispose() }
          Add-WouldFree ([pscustomobject]@{ FreeBytes = (Complete-FreeTally $tally).Free; FreeTally = $tally })
          $verb = if ($dryRun) { 'would remove' } else { 'removed' }
          Log "$verb stale Git temporary pack $($file.FullName)"
        } catch { Log "kept stale Git temporary pack $($file.FullName) ($($_.Exception.Message))" }
      }
    } catch { Log "kept Git temporary packs in $store ($($_.Exception.Message))" }
    finally { if ($lock) { $lock.Dispose() } }
  }
}
function Get-MirrorLooseBytes($mirror) {
  $lines = @(Read-CleanupGit @('--git-dir',$mirror,'count-objects','-v'))
  if ($gitExit -ne 0) { throw 'could not measure Git objects for repack' }
  foreach ($line in $lines) {
    if ($line -cmatch '\Asize: ([0-9]+)\z') { return ([long]$Matches[1] * 1KB) }
  }
  throw 'could not read loose Git object size'
}
function Get-MirrorPackBytes($packs) { [long](($packs | Measure-Object Length -Sum).Sum) }
function Test-MirrorSpecialPack($pack, [switch]$RetainKeep) {
  $suffixes = @('.mtimes','.promisor')
  if ($RetainKeep) { $suffixes += '.keep' }
  foreach ($ext in $suffixes) {
    if ([IO.File]::Exists((Join-Path $pack.DirectoryName ($pack.BaseName + $ext)))) { return $true }
  }
  return $false
}
function Get-PrimaryMirrorPack($packs) {
  $normal = @($packs | Where-Object { -not (Test-MirrorSpecialPack $_) } | Sort-Object Length -Descending)
  foreach ($pack in $normal) {
    $keep = Join-Path $pack.DirectoryName ($pack.BaseName + '.keep')
    if ([IO.File]::Exists($keep) -and [IO.File]::ReadAllText($keep) -ceq "Voidsworn nightly shared base`n") { return $pack }
  }
  $normal | Select-Object -First 1
}
function Get-MirrorPackPlan($mirror, $packs, $baseName) {
  # A repack installs whole packs. The receipt tracks completed filenames, not offsets inside temporary Git output.
  $path = "$mirror.janitor-packs.txt"
  if (-not (Test-PlainResumeFile $path) -or -not (Test-PlainResumeFile "$path.new")) {
    throw 'mirror repack receipt is not a plain file'
  }
  $done = @{}
  $resumed = $false
  if ([IO.File]::Exists($path)) {
    $lines = [IO.File]::ReadAllLines($path)
    if ($lines.Count -and $lines[0] -ceq "base $baseName") {
      $resumed = $lines -ccontains 'pending'
      foreach ($line in $lines) {
        if ($line -cmatch '\Adone (pack-[0-9a-f]{40}(?:[0-9a-f]{24})?\.pack)\z') { $done[$Matches[1]] = $true }
      }
    }
  }
  $eligible = @($packs | Where-Object { $_.Name -cne $baseName -and -not (Test-MirrorSpecialPack $_ -RetainKeep) })
  $pending = @($eligible | Where-Object { -not $done.ContainsKey($_.Name) })
  # Fold settled small packs into the next small batch when frequent fetches grow the pack count again.
  $small = @($eligible | Where-Object Length -lt 128MB)
  if ($small.Count -gt 16 -and @($pending | Where-Object Length -lt 128MB).Count) {
    $pending = @($pending | Where-Object Length -ge 128MB) + $small
  }
  [pscustomobject]@{ Path = $path; Done = $done; Resumed = $resumed
    Pending = @($pending | Sort-Object @{Expression='Length';Descending=$true}, Name) }
}
function Save-MirrorPackPlan($plan, $packs, $baseName, $pending) {
  $lines = @("base $baseName")
  if ($pending) { $lines += 'pending' }
  $lines += @(foreach ($pack in $packs) { if ($plan.Done.ContainsKey($pack.Name)) { "done $($pack.Name)" } })
  Write-JanitorResume $plan.Path $lines
}
function Test-SmallMirrorGc($packs, $plan, $nightBytes) {
  # Keep the usual two-week GC for genuinely small stores. Never switch a partially compacted mirror to full GC.
  return ($packs.Count -le 16 -and (Get-MirrorPackBytes $packs) -le 128MB -and
    -not $plan.Resumed -and -not $plan.Done.Count -and (Get-MirrorPackBytes $plan.Pending) -le $nightBytes)
}
function Test-ProtectedMirror($mirror) {
  foreach ($keep in $script:boardKeep) {
    if (Test-PathInsideRepo $mirror $keep) { return $true }
    if (Test-PathInsideRepo $keep $mirror) {
      # Both Git and failed-attempt cleanup already leave an older, separately kept temporary pack alone.
      if ((Split-Path -Parent $keep) -ne (Join-Path $mirror 'objects/pack') -or
          (Split-Path -Leaf $keep) -cnotlike 'tmp_pack_*') { return $true }
    }
  }
  return $false
}
function Invoke-MirrorPackBatches($mirror, $packs, $baseName, $passClock, $nightBytes, $ramBytes, $before) {
  $plan = Get-MirrorPackPlan $mirror $packs $baseName
  $loose = Get-MirrorLooseBytes $mirror
  $remaining = @($plan.Pending)
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $spent = 0L
  $reason = ''
  while ($remaining.Count -or $loose) {
    $seconds = [int][Math]::Floor([Math]::Min(900 - $clock.Elapsed.TotalSeconds, 5400 - $passClock.Elapsed.TotalSeconds))
    if ($seconds -lt 300 -or $spent -ge $nightBytes) { $reason = 'nightly repack budget'; break }
    if (Cleanup-Paused) { $reason = 'PC pause'; break }
    if (Test-JanitorSolo) { $reason = 'GPU solo claim'; break }
    $selected = @{}
    $bytes = $loose
    $batchLimit = [Math]::Min(6GB, $nightBytes - $spent)
    foreach ($pack in $remaining) {
      # A large legacy pack gets a batch to itself. Do not starve it by only ever admitting small input packs.
      if (($selected.Count -or $spent) -and $bytes + $pack.Length -gt $batchLimit) { break }
      $selected[$pack.Name] = $true
      $bytes += $pack.Length
    }
    if (-not $selected.Count -and -not $loose) { $reason = 'nightly repack byte budget'; break }
    $diskBytes = Read-PcFreeBytes $drive
    if ($diskBytes -le ($disk.Floor * 1GB + $bytes)) {
      $reason = ('{0:N2} GiB disk free, need more than {1:N2} GiB ({2} GiB floor + {3:N2} GiB batch)' -f
        ($diskBytes / 1GB), ($disk.Floor + $bytes / 1GB), $disk.Floor, ($bytes / 1GB))
      break
    }
    $kept = @(foreach ($pack in $packs) { if (-not $selected.ContainsKey($pack.Name)) { $pack.Name } })
    $oldNames = @{}
    foreach ($pack in $packs) { $oldNames[$pack.Name] = $true }
    Save-MirrorPackPlan $plan $packs $baseName $true
    Log "nightly git repack batch: $mirror ($($selected.Count) input packs, $bytes input bytes)"
    $result = Invoke-NightlyMirrorRepack $mirror $seconds $ramBytes $kept
    if ($result.Code -ne 0) {
      $reason = "git exit $($result.Code): $($result.Lines -join ' ')"
      break
    }
    $packs = @(Get-NightlyMirrorPacks $mirror)
    foreach ($pack in $packs) {
      if ($selected.ContainsKey($pack.Name) -or -not $oldNames.ContainsKey($pack.Name)) { $plan.Done[$pack.Name] = $true }
    }
    $remaining = @($remaining | Where-Object { -not $selected.ContainsKey($_.Name) })
    $spent += $bytes
    $loose = 0L
    Save-MirrorPackPlan $plan $packs $baseName ($remaining.Count -gt 0)
  }
  if ($reason) { Save-MirrorPackPlan $plan $packs $baseName $true }
  $action = if ($reason) { 'deferred' } else { 'done' }
  if ($plan.Resumed) { $action = "resumed and $action" }
  $after = Get-MirrorPackBytes @(Get-NightlyMirrorPacks $mirror)
  $detail = if ($reason) { " ($reason)" } else { '' }
  Log "nightly git repack ${action}: $mirror ($before bytes before, $after bytes after)$detail"
}
function Invoke-StorageUpkeep($root, $now, $dryRun) {
  foreach ($file in (Get-Item -LiteralPath $root -Force).EnumerateFiles('janitor_*.txt')) {
    if ($file.Name -cnotmatch '\Ajanitor_[0-9]{8}-[0-9]{4}(?:-[0-9a-f]{32})?\.txt\z' -or
        ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.LastWriteTimeUtc -ge $now.AddDays(-30)) { continue }
    if (Get-BoardKeepReason $file.FullName) { continue }
    if ($dryRun) { Log "would remove old janitor log: $($file.Name)"; continue }
    if (Cleanup-Paused) { return }
    try { [IO.File]::Delete($file.FullName); Log "removed old janitor log: $($file.Name)" }
    catch { Log "kept old janitor log $($file.Name) : $($_.Exception.Message)" }
  }
  $facts = Get-PcFacts
  $floor = [int]$facts.ramFloorGb
  $budget = [int]$facts.janitor.mirrorGcRamGb
  $script:janitorRamRead = 0
  $nightBytes = 24GB
  if ($test -and $env:PC_TEST_MIRROR_NIGHT_BYTES -match '\A[1-9][0-9]{0,12}\z') { $nightBytes = [long]$env:PC_TEST_MIRROR_NIGHT_BYTES }
  $passClock = [Diagnostics.Stopwatch]::StartNew()
  $mirrors = @(Get-PcStorageMirrors $root)
  $primary = Join-Path $root 'repo-mirror.git'
  $primaryBase = if ($primary -in $mirrors) {
    try { Get-PrimaryMirrorPack @(Get-NightlyMirrorPacks $primary) }
    catch { Log "nightly git repack shared base unavailable: $($_.Exception.Message)" }
  }
  $rows = @(foreach ($mirror in $mirrors) {
    try {
      $lane = if ((Split-Path -Leaf $mirror) -cmatch '\Arepo-mirror-([b-l])\.git\z') { "board_$($Matches[1])" }
      $packs = @(Get-NightlyMirrorPacks $mirror)
      $base = if ($lane -and $primaryBase) { $primaryBase } else { Get-PrimaryMirrorPack $packs }
      $plan = Get-MirrorPackPlan $mirror $packs $base.Name
      # This is the pack data still worth examining for duplicates, not a claim of bytes that will be freed.
      $operation = if (Test-SmallMirrorGc $packs $plan $nightBytes) { 'gc' } else { 'repack' }
      [pscustomobject]@{ Path = $mirror; Lane = $lane; Operation = $operation
        Priority = (Get-MirrorPackBytes $plan.Pending); Bytes = (Get-MirrorPackBytes $packs) }
    } catch { Log "nightly git repack skipped $mirror : $($_.Exception.Message)" }
  })
  foreach ($row in ($rows | Sort-Object @{Expression='Priority';Descending=$true},
      @{Expression={ $_.Path -eq $primary };Descending=$true}, Path)) {
    $mirror = $row.Path
    $lane = $row.Lane
    $operation = $row.Operation
    if ($dryRun) {
      Log "would run nightly git $operation under the mirror lock: $mirror ($($row.Priority) candidate pack bytes)"
      continue
    }
    if ($passClock.Elapsed.TotalSeconds -ge 5100) {
      Log "nightly git repack deferred: $mirror ($($row.Bytes) pack bytes unchanged by janitor, storage upkeep time budget)"
      continue
    }
    if (Cleanup-Paused) { break }
    if (Test-JanitorSolo) { Log "nightly git $operation deferred until next night: a GPU solo claim is active ($mirror)"; break }
    $lock = $null; $laneLock = $null
    try {
      if (Test-ProtectedMirror $mirror) { throw 'on the Board keep list' }
      if ($lane) {
        $board = Join-Path $root $lane
        if ((Test-Path -LiteralPath $board)) {
          # Take the lane guard first, in the same order the runner uses. Keep both locks through repack cleanup.
          Assert-PlainDirectory (Get-Item -LiteralPath $board -Force)
          $laneLock = Open-CleanupLock (Join-Path $board 'repo.checkout.lock')
        }
      }
      $lock = Open-MirrorWriterLock $mirror 'janitor' "nightly git $operation" 0
      # Read after getting the lock and again for every mirror. The nightly allowance is already used.
      try {
        if ($floor -lt 1 -or $budget -lt 1) { throw 'invalid RAM floor or GC budget in facts.json' }
        $freeBytes = Read-JanitorFreeRamBytes $root
      } catch { Log "nightly git $operation deferred until next night: $($_.Exception.Message)"; break }
      if ($freeBytes -le ($floor + $budget) * 1GB) {
        Log ('nightly git {0} deferred until next night: {1:N2} GiB free, need more than {2} GiB ({3} floor + {4} {5} budget)' -f `
          $operation, ($freeBytes / 1GB), ($floor + $budget), $floor, $budget, $operation.ToUpperInvariant())
        break
      }
      if (Cleanup-Paused) { break }
      if (Test-JanitorSolo) { Log "nightly git $operation deferred until next night: a GPU solo claim is active ($mirror)"; break }
      $packs = @(Get-NightlyMirrorPacks $mirror)
      $before = Get-MirrorPackBytes $packs
      $base = Get-PrimaryMirrorPack $packs
      if ($lane -and $primaryBase) {
        $sourceLock = Open-MirrorWriterLock $primary 'janitor' 'link nightly base pack' 0
        try {
          $base = Get-PrimaryMirrorPack @(Get-NightlyMirrorPacks $primary)
          if (-not $base) { throw 'shared base pack disappeared' }
          if (Get-BoardKeepReason $base.FullName) { throw 'shared base is on the Board keep list' }
          Set-NightlyMirrorBaseKeep $base.DirectoryName $base.Name
          Set-NightlyMirrorBaseLink $mirror $base
          Set-NightlyMirrorBaseKeep (Join-Path $mirror 'objects/pack') $base.Name
        } finally { $sourceLock.Dispose() }
        $packs = @(Get-NightlyMirrorPacks $mirror)
      } elseif ($mirror -eq $primary -and $base) {
        Set-NightlyMirrorBaseKeep $base.DirectoryName $base.Name
      }
      if ((Test-SmallMirrorGc $packs (Get-MirrorPackPlan $mirror $packs $base.Name) $nightBytes) -and
          ($loose = Get-MirrorLooseBytes $mirror) -le 128MB) {
        $operation = 'gc'
        $repackBytes = (Get-MirrorPackBytes $packs) + $loose
        $diskBytes = Read-PcFreeBytes $drive
        if ($diskBytes -le ($disk.Floor * 1GB + $repackBytes)) {
          Log ('nightly git gc skipped {0}: {1:N2} GiB disk free, need more than {2:N2} GiB ({3} GiB floor + {4:N2} GiB repack)' -f `
            $mirror, ($diskBytes / 1GB), ($disk.Floor + $repackBytes / 1GB), $disk.Floor, ($repackBytes / 1GB))
          continue
        }
        if (Cleanup-Paused) { break }
        if (Test-JanitorSolo) { Log "nightly git gc deferred until next night: a GPU solo claim is active ($mirror)"; break }
        $result = Invoke-NightlyMirrorGc $mirror 300 ($budget * 1GB)
        if ($result.Code -ne 0) { throw "git gc exit $($result.Code): $($result.Lines -join ' ')" }
        $after = Get-MirrorPackBytes @(Get-NightlyMirrorPacks $mirror)
        Log "nightly git gc done: $mirror ($before bytes before, $after bytes after)"
      } else {
        $operation = 'repack'
        Invoke-MirrorPackBatches $mirror $packs $base.Name $passClock $nightBytes ($budget * 1GB) $before
      }
    } catch { Log "nightly git $operation skipped $mirror ($($row.Bytes) pack bytes at planning): $($_.Exception.Message)" }
    finally {
      try { if ($lock) { $lock.Dispose() } }
      finally { if ($laneLock) { $laneLock.Dispose() } }
    }
  }
}

$trigger = $args[0]
if ($trigger -eq '--install-task') {
  if ($args.Count -gt 2 -or ($args.Count -eq 2 -and $args[1] -ne '--dry-run')) {
    Write-Host 'usage: janitor_task.bat [--dry-run]'
    exit 2
  }
  try { Install-JanitorTask ($args.Count -eq 2) }
  catch { Write-Host "janitor task setup failed: $($_.Exception.Message)"; exit 1 }
  exit 0
}
if ($trigger -eq '--after-export') {
  # Issue 3076: g2_export.bat calls this right after a successful promote. Old export folders only; it never fails the build.
  $root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
  $exitCode = 0
  try {
    $build = if ($args.Count -eq 3) { [IO.Path]::GetFullPath($args[1]).TrimEnd('\','/') }
    if (-not $build -or $args[2] -cnotmatch '\Aexport-candidate-[0-9a-f-]{36}\z' -or -not [string]::Equals($build,
        [IO.Path]::GetFullPath((Join-Path $root 'build')).TrimEnd('\','/'), [StringComparison]::OrdinalIgnoreCase)) {
      throw 'usage: janitor.bat --after-export <the PC build folder> <export-candidate-id just built>'
    }
    Assert-PlainDirectory (Get-Item -LiteralPath $root -Force)
    $script:log = Open-JanitorLog $root
    $now = [DateTime]::UtcNow
    if ($test -and $env:PC_TEST_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).UtcDateTime }
    elseif ($test -and $env:PC_TEST_JANITOR_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_JANITOR_NOW).UtcDateTime }
    Log "janitor --after-export at $($now.ToString('o'))"
    if (Cleanup-Paused) { Log 'janitor skipped during the PC pause'; exit 0 }
    $script:wouldFreeBytes = 0L; $script:wouldFreeCount = 0; $script:freedByKind = @{}
    $script:cleanupKind = 'other existing cleanup'
    Clear-ExportFolders $build $args[2] $false $now
    Log ("space freed: $($script:wouldFreeBytes) bytes ({0:N1} GB) by $($script:wouldFreeCount) removals" -f ($script:wouldFreeBytes / 1GB))
  } catch {
    $exitCode = 1
    Log "old exports skipped: $($_.Exception.Message)"
  } finally { if ($script:log) { $script:log.Dispose() } }
  exit $exitCode
}
$automatic = $trigger -in @('--nightly','--low-space','--after-job')
if ($args.Count -gt 1 -or (-not $automatic -and $trigger -notin @($null,'--dry-run','--live'))) {
  Write-Host 'usage: janitor.bat [--dry-run | --live | --nightly | --low-space | --after-job | --after-export <build> <candidate>]'
  exit 2
}
$dryRun = -not ($automatic -or $trigger -eq '--live')
$env:GIT_TERMINAL_PROMPT = '0'
$env:GCM_INTERACTIVE = 'never'
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$temp = Get-JanitorTemp
$now = [DateTime]::UtcNow
$salvageRoot = Join-Path $root 'salvage'
$backoffPath = Join-Path $root 'janitor_backoff.txt'
$script:soloYielded = $false
$lock = $null; $drive = $null; $script:log = $null
$freeBefore = $null; $after = $null; $exitCode = 0
$script:diskReasons = [Collections.Generic.List[string]]::new()
$reportDisk = $false; $startedScan = $false
$unscanned = 'ship checkouts and lane backup rotation skipped before scan (0 candidates seen)'
try {
  Assert-PlainDirectory (Get-Item -LiteralPath $root -Force)
  if (-not $dryRun) { $script:log = Open-JanitorLog $root }
  if ($test -and $env:PC_TEST_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).UtcDateTime }
  elseif ($test -and $env:PC_TEST_JANITOR_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_JANITOR_NOW).UtcDateTime }
  $mode = if ($dryRun) { 'dry run' } elseif ($automatic) { $trigger } else { 'manual' }
  Log "janitor $mode at $($now.ToString('o'))"
  if (-not $dryRun) { Log "janitor script: $PSCommandPath" }
  $disk = Get-PcDiskSettings (Join-Path $root 'work217/runner_settings.txt')
  $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($root))
  $freeBefore = Read-PcFreeBytes $drive
  Log ("free space before: $freeBefore bytes ({0:N1} GB), target $($disk.Target) GB" -f ($freeBefore / 1GB))
  $night = ''
  if ($trigger -eq '--nightly') {
    $central = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($now, 'Central Standard Time')
    if ($central.Hour -lt 3 -or $central.Hour -ge 6) { Log "janitor skipped: outside the nightly window, $unscanned"; exit 0 }
    $night = $central.ToString('yyyyMMdd')
  }
  Assert-PlainDirectory (Get-Item -LiteralPath $temp -Force)
  $deepRun = ($dryRun -or $trigger -in @('--low-space','--nightly')) -and (-not $test -or $env:PC_TEST_SPACE_FREE_MB)
  $script:stopAtTarget = $deepRun -and -not $dryRun
  $reportDisk = $trigger -eq '--low-space' -and (-not $test -or $env:PC_TEST_SPACE_FREE_MB)
  $script:emergencyDisk = $reportDisk -and $freeBefore -lt (Get-PcJanitorWatchGate $disk)
  if ($trigger -eq '--low-space' -and (Test-DeepTarget)) {
    Log "janitor skipped: free space already meets target, $unscanned"
    Update-PcDiskAlert $root $freeBefore $disk.Floor
    exit 0
  }
  if (-not $dryRun) {
    if (Cleanup-Paused) {
      Log "janitor skipped during the PC pause, $unscanned"
      exit 0
    }
    try { $lock = Open-JanitorLock (Join-Path $root 'janitor.lock') ($trigger -eq '--low-space') }
    catch {
      Log "janitor lock in use or unavailable: $($_.Exception.Message), $unscanned"
      exit 0
    }
    # Issue 4359: only a run that still has its allowance can rest. When --low-space rests no deeper sweep is due either, so
    # that settles the hour. An --after-job run only answers for itself: the deep scan can still be due, so it just looks.
    if ($automatic -and $trigger -ne '--nightly' -and (Reserve-AutomaticRun $lock $trigger $now $night -Peek)) {
      $rest = Get-JanitorBackoff $backoffPath $now $freeBefore $deepRun (Get-PcJanitorWatchGate $disk)
      if ($rest) {
        if ($deepRun) { $null = Reserve-AutomaticRun $lock $trigger $now $night -Resting }
        Log "janitor skipped: $rest, $unscanned"
        Remove-JanitorLog
        exit 0
      }
    }
    # Issue 3192: a GPU claim no longer defers the run (Test-JanitorSolo); every admitted run spends its allowance.
    if ($automatic -and -not (Reserve-AutomaticRun $lock $trigger $now $night)) {
      $allowance = if ($trigger -eq '--nightly') { 'nightly' } elseif ($script:emergencyDisk) { '10-minute emergency' } else { 'hourly' }
      Log "janitor skipped: $allowance allowance already used, $unscanned"
      exit 0
    }
  }
  if ((Test-JanitorSolo) -and $trigger -eq '--nightly') { Log 'manifest drift deferred until next night: a GPU solo claim is active' }
  elseif ($trigger -eq '--nightly' -and -not $test) { Invoke-ManifestDrift }
  $startedScan = $true
  $script:wouldFreeBytes = 0L; $script:wouldFreeCount = 0
  $script:blockedFolders = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $script:freedByKind = @{}
  $script:plannedFreeTally = if ($dryRun) { New-FreeTally }
  $script:clock = [Diagnostics.Stopwatch]::StartNew()
  # Dry runs only (Artoo on PR 1592): a live removal reads the mirror's history fresh for each checkout, as before.
  $script:cacheMirrorCommits = $dryRun
  $capSeconds = 2700
  if ($env:PC_JANITOR_CAP_SECONDS -match '\A[0-9]{1,6}\z') { $capSeconds = [int]$env:PC_JANITOR_CAP_SECONDS }
  $resumePath = Join-Path $root 'janitor_resume.txt'
  $script:resume = Read-JanitorResume $resumePath
  $resumeAt = $script:resume.Clone()
  foreach ($key in $resumeAt.Keys) { $script:resume[$key] = '' }
  if ($dryRun) { Write-LegacyJobRepos $root }
  $script:boardKeep = Read-JanitorKeepList
  Log "Board keep list: $($script:boardKeep.Count) paths"
  if ($trigger -ne '--after-job') { Clear-StaleGitPacks $root $now $dryRun }
  if ($trigger -eq '--nightly' -and (Test-DeepTarget)) {
    Log "janitor skipped disk scans: free space already meets target, $unscanned"
    Invoke-StorageUpkeep $root $now $false
    exit 0
  }
  if ($dryRun) { Invoke-StorageUpkeep $root $now $true }
  $mirror = Repo-Mirror
  Clear-SharedGodotCache $root $mirror $now $dryRun
  # Issue 1186: each Workhorse arm's slot folder keeps its set-aside copies beside its one checkout, like a board lane.
  $slots = @()
  $workRoot = Join-Path $root 'work217'
  if ((Test-Path -LiteralPath $workRoot -PathType Container)) {
    $slots = @((Get-Item -LiteralPath $workRoot -Force).EnumerateDirectories('slot_*') |
      Where-Object { $_.Name -cmatch '\Aslot_(deepseek|deepseekpro|kimi|kimicode|sonnet|opus|openai)\z' -and
        -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object { "work217\$($_.Name)" })
  }
  $runs = @(Get-CleanupRuns $root)
  $recordedScratch = Get-RecordedTempScratch $runs $temp
  # Check old runners once, and take each current issue lock again immediately before making its decision.
  $activeLegacy = @(Get-ActiveLegacyIssues $runs)
  $script:commandLines = Get-CommandLines
  $script:finishedOutputHolds = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $script:dryRemovedOutputPaths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  if (-not (Test-DeepTarget)) {
    Clear-ClosedJobOutputs $dryRun $mirror $capSeconds
    Invoke-FinishedOutputCleanup $dryRun $capSeconds
    Invoke-RelayStageCleanup $dryRun $capSeconds
    Invoke-EphemeralCleanup $dryRun $mirror $capSeconds
  }
  # Neon can free several GB per checkout. Give it time before the deep scan uses the run budget.
  $script:cleanupKind = 'Neon T3'
  Clear-NeonThreads $now $dryRun $resumeAt.neon ([int]($capSeconds * 0.45))
  Log "time: Neon worktrees done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  if ($deepRun) { Invoke-DeepCleanup $dryRun $mirror ([int]($capSeconds * 0.72)) }
  if (-not (Test-DeepTarget)) {
    try { Review-HeldGpuSlots $dryRun }
    catch { Log "GPU slot holds kept: $($_.Exception.Message)" }
  }
  # The board lanes and the recorded Workhorse runs share the first quarter of the budget, one lane at a time, in turn
  # from where the last capped run stopped (review of PR 1592: they ran before any cap check).
  $lanes = @(Get-JanitorBoardLanes) + $slots + @('work217-runs')
  foreach ($lane in (Get-Rotated $lanes $lanes $resumeAt.lane)) {
    if (Test-DeepTarget) { break }
    if (Test-JanitorCap 'lane' $lane ([int]($capSeconds / 4))) { break }
    Step-JanitorGpu
    $script:cleanupKind = if ($lane -like 'work217*') { 'other existing cleanup' } else { 'Codex sandbox' }
    if ($lane -eq 'work217-runs') {
      Clear-WorkRunRepos @($runs | Where-Object { $_.Lane -eq 'work217' }) $mirror $dryRun $now $temp $salvageRoot $activeLegacy
      continue
    }
    if ($deepRun -and $lane -like 'board*') { continue }
    $board = Join-Path $root $lane
    if (-not (Test-Path -LiteralPath $board -PathType Container)) { continue }
    try { Remove-OlderKeptRepos $board (Repo-Mirror $lane) $dryRun $now $salvageRoot }
    catch { Log "kept lane $board (scan unavailable: $($_.Exception.Message))" }
  }
  Log "time: lanes and runner records done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  # Issue 3076: the export job's own cleanup, again here as a backstop (keeps the newest candidate).
  $script:cleanupKind = 'other existing cleanup'
  if (-not (Test-DeepTarget)) { Clear-ExportFolders (Join-Path $root 'build') '' $dryRun $now }
  foreach ($dir in (Get-RotatedFolders $temp $resumeAt.temp)) {
    try {
      if (Test-DeepTarget) { break }
      if (Test-JanitorCap 'temp' $dir.Name ([int]($capSeconds * 0.6))) { break }
      $since = $script:clock.Elapsed.TotalSeconds
      Step-JanitorGpu
      $records = $recordedScratch[$dir.FullName]
      $script:cleanupKind = if (@($records | Where-Object { $_ -and $_.Lane -ne 'work217' }).Count -or
        (-not $records -and $dir.Name -match '^voidsworn-run-[1-9][0-9]*-')) { 'Codex sandbox' } else { 'other existing cleanup' }
      $hasOwner = -not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
        (Test-Path -LiteralPath (Join-Path $dir.FullName $scratchOwnerFile))
      if (-not $hasOwner -and -not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $dir.Name -match $legacyScratch) {
        # Older scratch from before ownership tokens: our exact tool names, a day untouched, no process naming it.
        Clear-ScratchFolder $dir $Matches['issue'] 'scratch named by our tools' 24 $temp $now $dryRun $activeLegacy -Legacy
        Write-FolderTime $dir $since
        continue
      }
      if (-not $records -and -not $hasOwner -and $dir.Name -notmatch '^(voidsworn|issue|tune2-|stage7-checked-)') { continue }
      $issue = if ($records) { $records[0].Issue } elseif ($hasOwner -and
          $dir.Name -match '\Avoidsworn-run-([1-9][0-9]*)-[0-9a-f]{32}\z') { $Matches[1] }
      Clear-ScratchFolder $dir $issue 'owned TEMP scratch' 3 $temp $now $dryRun $activeLegacy -TempScratch -Records $records -HasOwner $hasOwner
      Write-FolderTime $dir $since
    } catch {
      # Issue 3076: a folder that vanishes mid-scan (a runner removed its own scratch) is skipped, never fatal.
      if (Test-VanishedFolder $_ $dir) { Log "skipped $($dir.FullName): it vanished during the scan ($($_.Exception.Message))"; continue }
      throw
    }
  }
  Log "time: TEMP folders done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  $script:cleanupKind = 'relayed jobs and pictures'
  if (-not (Test-DeepTarget)) {
    Clear-BenchResults $now $dryRun $temp ([int]($capSeconds * 0.78))
    if (-not $deepRun) { Clear-CodexShots $runs $dryRun $temp ([int]($capSeconds * 0.84)) }
  } else {
    $script:resume.bench = $resumeAt.bench
    $script:resume.shots = $resumeAt.shots
  }
  Invoke-SlotLeftoverCleanup $dryRun $capSeconds
  $jobFolders = Get-RotatedFolders $root $resumeAt.root
  foreach ($dir in $jobFolders) {
    try {
      if (Test-DeepTarget) { break }
      # Issue 1396: suffixed job folders (opus1369b, opus1211_run6, opus1373probe2) and playtest folders (pt1120c) too.
      $issue = ''
      if ($dir.Name -match $helperJobName) { $issue = $Matches['issue'] }
      elseif ($dir.Name -notmatch $playtestJobName) { continue }
      # A linked job folder is never entered: no lease or file inside it is opened (review of PR 1592).
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { Log "$(if ($dryRun) { 'would keep' } else { 'kept' }) $($dir.FullName) (a linked job folder is never entered)"; continue }
      # The older whole-helper and checkout paths must not remove an output the focused proof just kept.
      if ((Test-Path -LiteralPath (Join-Path $dir.FullName 'ship_job_running.bat'))) { continue }
      if ($script:finishedOutputHolds.Contains($dir.FullName)) { Log "kept older helper cleanup in $($dir.FullName) (a finished-output proof kept part of this job)"; continue }
      if (Test-JanitorCap 'root' $dir.Name $capSeconds) { break }
      $since = $script:clock.Elapsed.TotalSeconds
      Step-JanitorGpu
      $script:helperGone = $false
      $attempts = if ($issue) { @($dir.EnumerateDirectories('out_*') | Where-Object { $_.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z' }) }
      if ($attempts) {
        # One failed or partial attempt must not block a sibling. Keep the job wrapper and its own files.
        foreach ($attempt in $attempts) {
          if (Test-DeepTarget) { break }
          Clear-DirectRelayResult $attempt $dir $dir.Name '\APASS\z' $issue $dryRun $activeLegacy $temp -CodeMirror $mirror
        }
      } else {
        Clear-ScratchFolder $dir $issue 'helper folder with its results relayed' 24 $temp $now $dryRun $activeLegacy -Helper -Mirror $mirror
      }
      if (-not $script:helperGone) {
        if (-not (Test-DeepTarget)) { Invoke-JobRelayCleanup $dir $issue $temp $dryRun $activeLegacy }
        $script:cleanupKind = 'other existing cleanup'
        Clear-JobCheckouts $dir $issue $temp $now $dryRun $activeLegacy $mirror
        $script:cleanupKind = 'relayed jobs and pictures'
      }
      Write-FolderTime $dir $since
    } catch {
      # Issue 3076: a folder that vanishes mid-scan (a runner removed its own scratch) is skipped, never fatal.
      if (Test-VanishedFolder $_ $dir) { Log "skipped $($dir.FullName): it vanished during the scan ($($_.Exception.Message))"; continue }
      throw
    }
  }
  Log "time: job folders done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  # These scans use the time left after every older cleanup step has had its turn.
  Clear-AbandonedShipCheckouts $dryRun $mirror $capSeconds
  Log "time: abandoned ship checkouts done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  Clear-LaneBackups $dryRun $mirror $capSeconds $resumeAt.backup
  Log "time: lane backups done at $([int]$script:clock.Elapsed.TotalSeconds) s"
  if (-not (Test-DeepTarget)) {
    Invoke-BoundedRetentionCleanup $dryRun $mirror $capSeconds
  }
  $script:cleanupKind = 'other existing cleanup'
  $t3WorktreeRoot = Join-Path $env:USERPROFILE '.t3/worktrees/t3_neon'
  if ($test -and $env:PC_TEST_T3_WORKTREE_ROOT) { $t3WorktreeRoot = $env:PC_TEST_T3_WORKTREE_ROOT }
  try { Clear-ClaudeScratch $temp $now.AddHours(-24) $dryRun $resumeAt.claude $capSeconds $t3WorktreeRoot }
  catch { Log "claude scratch scan skipped ($($_.Exception.Message))" }
  try { Write-StaleT3Worktrees $t3WorktreeRoot $now.AddHours(-24) $resumeAt.t3 $capSeconds }
  catch { Log "T3 inventory skipped ($($_.Exception.Message))" }
  if (-not $dryRun) {
    if (-not $deepRun) { $script:resume.deep = $resumeAt.deep }
    $lines = @(foreach ($k in @('lane','temp','neon','bench','shots','root','deep','backup','claude','t3')) { if ($script:resume[$k]) { "$k $($script:resume[$k])" } })
    Write-JanitorResume $resumePath ([string[]]$lines)
    # Save every scan cursor before doing mirror maintenance outside the scan budget.
    if ($trigger -eq '--nightly') { Invoke-StorageUpkeep $root $now $false }
  }
  # Issue 3192 / 3397: local mirror trims after every scan, outside the scan budget. Each mirror has its own switch file.
  if ($dryRun -or $trigger -in @('--nightly','--live')) {
    try { Invoke-RelayMirrorTrim $dryRun }
    catch { Log "relay mirror trim skipped: $($_.Exception.Message)" }
    try { Invoke-RelayMirrorTrim $dryRun -Second }
    catch { Log "relay2 mirror trim skipped: $($_.Exception.Message)" }
  }
  # Dec 7 2026: voidsworn-relay-2's size every run; its retention prune with the trim (previews until the Board's switch).
  Write-Relay2Size
  if ($dryRun -or $trigger -in @('--nightly','--live')) {
    try { Invoke-Relay2Retention $dryRun }
    catch { Log "relay retention skipped: $($_.Exception.Message)" }
  }
  # Only a sweep that looked at everything can say there is nothing left: no time cap, no early stop at the target. One that
  # stopped early after freeing 100 MB still ends an older rest.
  if (-not $dryRun -and ($script:wouldFreeBytes -ge 100MB -or (-not $lines.Count -and -not (Test-DeepTarget)))) {
    try { Set-JanitorBackoff $backoffPath $now $script:wouldFreeBytes (Read-PcFreeBytes $drive) $deepRun }
    catch { Log "sweep rest not recorded: $($_.Exception.Message)" }
  }
} catch {
  $exitCode = 1
  Log "janitor stopped: $($_.Exception.Message)"
} finally {
  try {
    if ($startedScan) {
      if ($script:plannedFreeTally) { $script:wouldFreeBytes += (Complete-FreeTally $script:plannedFreeTally).Free }
      $verb = if ($dryRun) { 'would be freed' } else { 'freed' }
      Write-CleanupKinds $verb
      try { Write-BlockedFolderReport $capSeconds }
      catch { Log "cannot remove: folder report incomplete ($($_.Exception.Message))" }
      Log ("space ${verb}: $($script:wouldFreeBytes) bytes ({0:N1} GB) by $($script:wouldFreeCount) removals; hard links shared outside the removal set are not counted; $($script:blockedFolders.Count) folders another account owns cannot be removed and are not counted" -f ($script:wouldFreeBytes / 1GB))
    }
    if ($script:log) {
      if ($null -eq $freeBefore) { Log 'free space before: unavailable' }
      try { if ($drive) { $after = Read-PcFreeBytes $drive } }
      catch { Log "could not read final free space: $($_.Exception.Message)" }
      if ($null -eq $after) { Log 'free space after: unavailable' }
      else { Log ("free space after: $after bytes ({0:N1} GB)" -f ($after / 1GB)) }
      if ($null -ne $after -and $null -ne $freeBefore) {
        Log ('observed space freed: {0:N3} GB (disk free space change)' -f (($after - $freeBefore) / 1GB))
      } else { Log 'observed space freed: unavailable' }
      if ($startedScan) { Log 'all done' }
    } elseif ($startedScan) {
      Log "free space after: $(Read-PcFreeBytes $drive) bytes"
      Log 'all done'
    }
    if ($reportDisk -and $null -ne $after -and ($startedScan -or $script:diskReasons.Count)) {
      try {
        $reasons = $script:diskReasons.ToArray()
        if (-not $reasons.Count) { $reasons = @('No further safe cleanup candidates were found.') }
        if ($reasons.Count -eq 201) { $reasons += 'More kept items are listed in the janitor log.' }
        if ($after -lt ($disk.Target * 1GB)) {
          Log "cleanup target not met: $($disk.Target) GB; kept items and their reasons are listed above"
          if (-not $script:diskReasons.Count) { Log $reasons[0] }
        }
        Update-PcDiskAlert $root $after $disk.Floor $reasons -Fallback:(-not $startedScan)
      } catch { Log "disk alert could not be updated: $($_.Exception.Message)" }
    }
  } catch {
    $exitCode = 1
    Log "janitor finalization failed: $($_.Exception.Message)"
  } finally {
    try {
      if ($script:log) {
        try { Log "janitor exited with code $exitCode" }
        finally { $script:log.Dispose() }
      }
    } finally { if ($lock) { $lock.Dispose() } }
  }
}
exit $exitCode
