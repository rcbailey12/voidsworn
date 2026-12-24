# Shared PC runner steps (issue 687; issue 722 adds space, hashwrite, hashcheck and model). PowerShell 5.1.
# No model calls except preflight.
# init <out> <branch>; wait <out>; checkout <repo> <out> <branch> <sparse>;
# look-bench-pin <file>: resolve AFTER before acquiring the slot. look-bench-checkout <pins file>: prepare tool and pins.
# preflight <out> <repo> <opencode|kimi|codex> <exe> <model> <variant>;
# scratch <out> [repo]: create and record the run's private TEMP directory and profile cache redirects.
# checks-scratch <out>: restore missing owned scratch and prove the check process can write to it.
# agent-run <out> <runner bat>: run the agent in its scratch profile and start the player profile guard.
# checks-run <out> <runner bat> [manual]: run smoke (or the manual full suite) in the guarded profile.
# smoke-checks <out>: run the bounded check plan inside that profile.
# finish <out> <exit> <partial> <push mode> <checks ok> [repo] [review-only|review-edits|gpu-admission].
# push <repo> <branch> <real|dry|test>: non-interactive push with HTTP and hard ceilings.
# queue-recover <queue>: recover abandoned jobs. With allow-overlap, exit 3 if only survivors remain.
# usage-draft-check <out> <checkpoint branch>: refuse to update a checkpoint PR that is not an unfinished draft.
# space <out> <settings file> <target path> <real|dry>: real jobs wait for min_free_gb (default: facts.json disk.floorGb).
#   Test knobs: PC_TEST_SETTINGS, PC_TEST_SPACE_FREE_MB, PC_TEST_SPACE_SEQUENCE_MB.
# capture-space '' <settings file> C:\: same disk floor, read only, no janitor or runner status writes.
# hashwrite <tools dir> <hash file>: the Board writes SHA-256 of the runner and watchdog files after copying them.
# hashcheck <out> <tools dir> <hash file> [strict|strict-runner]: warn in result.txt when the running copies differ. With strict
#   (issue 1194), a differing or missing watchdog, slot or step helper file (tmo.bat, run_timeout.ps1, gpu_slots.js,
#   job_wrap.bat) stops the job with exit 14. Test knob: PC_TEST_HASHES.
# preflight-tools <out> <list> (issue 1194): find each named tool (godot, blender, ffmpeg, node, pil) before a job clones
#   or claims the GPU. Writes <out>\preflight.txt and <out>\tools.cmd (set JW_GODOT=... lines); exit 2 on a missing tool.
# model <out> <resolved> <default>: stamp the resolved model into status.json and result.txt, and warn when it
#   differs from the arm default, whatever the provider.
# base <repo> <out> <issue body file>: parse the optional Base line, fetch and commit its merge before the agent.
# tier-brief <repo> <out> <issue body file>: record the pre-agent tier and print its check instructions.
# check-conflicts <repo> <out>: keep unfinished merges or conflict markers out of both delivery and checkpoint pushes.
# announce <out> <issue> <seat> <repo> <ceiling seconds> <resume command> <push mode> [assignment branch]: validate and claim.
# board-dryrun <out>: list ACCEPT or REFUSE for every open codex, muse or opus issue, without claims or agent calls.
# Test claims require PC_TEST_GH and PC_TEST_GH_DB; real dry runs validate read-only. Linux probes use pwsh and real git.
# Public runner diagnostics are built from fixed text. Keep exceptions, reports from interrupted agents,
# raw check details, and resume tails in the local run folder. Never interpolate an arbitrary log line.
$mergeFailure = 'merge unresolved or conflict markers remain; nothing pushed'
$reviewEditsFailure = 'PR-comment review changed the checkout; edits kept locally, no runner checks, commit, or push'
function Public-RunnerText($status, $reason, $code, $folder) {
  switch ($status) {
    'running' { return 'claimed before checkout and model calls' }
    'checked_push' {
      if ($reason -eq 'non-partial push confirmed with a local smoke timeout warning') { return $reason }
      return 'non-partial push confirmed and runner checks passed'
    }
    'review_delivered' { return 'PR comment confirmed on GitHub; no runner checks or push' }
    'fixture_complete' { return 'fixture completed without delivery' }
    'unverified' {
      if ($reason -eq 'non-partial push confirmed but local checks did not pass') { return 'non-partial push confirmed but local checks did not pass' }
      return 'dry/test push or checks did not pass; chain stays stopped'
    }
    'no_changes' { return 'no changes pushed' }
    'failed' {
      if ($reason -in @('non-partial push confirmed but local checks did not pass','no confirmed real push; chain stays stopped')) { return $reason }
      if ($reason -eq $mergeFailure) { return $mergeFailure }
      if ($reason -eq $reviewEditsFailure) { return $reviewEditsFailure }
      if ($reason -eq 'PR comment delivery not verified') { return $reason }
      if ($code -match '\A-?[0-9]{1,10}\z') { return "runner exit $code; see the local run folder" }
      return 'runner failed; see the local run folder'
    }
    'partial' {
      switch -Exact ($reason) {
        'CEILING' { return 'CEILING' }
        'usage limit' { return 'usage limit' }
        'spend accounting unknown' { return 'spend accounting unknown' }
        { $_ -in @('Codex left a merge unfinished', 'the agent left a merge unfinished') } { return 'the agent left a merge unfinished' }
      }
      if ($reason -cmatch '\ASTALLED after ([0-9]{1,6}(?:[.,][0-9]{1,6})?) min\z') { return "STALLED after $($Matches[1]) min" }
      if ($reason -match '\A(?:codex|agent) exit (-?[0-9]{1,10})\z') { return "agent exit $($Matches[1])" }
      return 'agent run interrupted; see the local run folder'
    }
    'checks' {
      $receipt = Join-Path $folder 'smoke_exit.txt'
      if (Test-Path -LiteralPath $receipt -PathType Leaf) {
        switch ([IO.File]::ReadAllText($receipt).Trim()) {
          '0' { return 'local smoke PASS; full suite runs on GitHub' }
          '1' { return 'local smoke FAIL; full suite runs on GitHub' }
          '2' { return 'local smoke WARNING: time limit reached; full suite runs on GitHub' }
          '3' { return 'local smoke FAIL with a time-limit warning; full suite runs on GitHub' }
          default { return 'local smoke not run; full suite runs on GitHub' }
        }
      }
      # Report older receipts without reading or publishing any raw check output.
      $rows = foreach ($check in @(
        @{ name = 'standing checks'; log = 'checks_node.txt'; code = $env:NODE_EXIT },
        @{ name = 'parity'; log = 'checks_parity.txt'; code = $env:PARITY_EXIT }
      )) {
        $label = $check.name
        if (-not (Test-Path -LiteralPath (Join-Path $folder $check.log) -PathType Leaf)) { "SKIP: $label" }
        elseif ($check.code -eq '0') { "PASS: $label" }
        elseif ($check.code -eq '124') { "FAIL: $label timed out" }
        elseif ($check.code -match '\A-?[0-9]{1,10}\z') { "FAIL: $label (exit $($check.code))" }
        else { "SKIP: $label (no exit recorded)" }
      }
      return ($rows -join "`n")
    }
    default {
      if ($code -match '\A-?[0-9]{1,10}\z') { return "runner exit $code; see the local run folder" }
      return 'runner failed; see the local run folder'
    }
  }
}
# Issue 1739: what a removal would really free (hard links, other accounts' folders). Optional, so a lone copy of this
# file (a test fixture, hashwrite) still runs; without it sizes count every listed byte, as before.
$diskSpaceHelpers = Join-Path $PSScriptRoot 'disk_space.ps1'
if (Test-Path -LiteralPath $diskSpaceHelpers) { . $diskSpaceHelpers }
function Set-PCGitNonInteractive {
  $env:GIT_TERMINAL_PROMPT = '0'
  $env:GCM_INTERACTIVE = 'never'
  $env:GIT_ASKPASS = ''
  $env:SSH_ASKPASS = ''
  $env:SSH_ASKPASS_REQUIRE = 'never'
}
function PCGitNetworkOptions {
  '-c','credential.interactive=false','-c','core.askPass=','-c','http.lowSpeedLimit=1000','-c','http.lowSpeedTime=60'
}
function Remove-RunnerLiteral([string]$line, [string]$sensitive) {
  if ($sensitive) { return $line.Replace($sensitive, '[redacted]') }
  return $line
}
function Get-PCGitOutput([string]$exe, [string[]]$words) {
  # Keep native stderr as diagnostics. PowerShell 5.1 raises it as non-terminating errors.
  $ErrorActionPreference = 'Continue'
  $PSNativeCommandUseErrorActionPreference = $false
  $stderr = @(. { $stdout = @(& $exe @words); $code = $LASTEXITCODE } 2>&1)
  if ($null -eq $code -or @($stderr | Where-Object { $_.Exception -is [Management.Automation.CommandNotFoundException] }).Count) { $code = 127 }
  return @{ Stdout = $stdout; Stderr = @($stderr | ForEach-Object { [string]$_ }); Code = $code }
}
function Invoke-CheckedPCGit([string]$exe, [string[]]$words) {
  $result = Get-PCGitOutput $exe $words
  if ($result.Code -ne 0) {
    # Write full native diagnostics to stderr without PowerShell's wrapping or its success stream.
    foreach ($line in ($result.Stderr + $result.Stdout)) {
      if ($line) { [Console]::Error.WriteLine("git detail: $line") }
    }
    $i = 0
    while ($i -lt $words.Count -and $words[$i].StartsWith('-')) {
      if ($words[$i] -in @('-c', '-C', '--git-dir', '--work-tree')) { $i += 2 } else { $i++ }
    }
    $verb = if ($i -lt $words.Count) { $words[$i] } else { 'command' }
    $first = $result.Stderr | Where-Object { $_.Trim() } | Select-Object -First 1
    if (-not $first) { $first = "exit $($result.Code)" }
    if ($first -match "^fatal: '.+' does not appear to be a git repository$") {
      $first = 'fatal: not a Git repository (see Git detail)'
    } elseif ($first.Length -gt 100) { $first = $first.Substring(0, 97) + '...' }
    throw "git failed: ${verb}: $first"
  }
  $result.Stderr | ForEach-Object { Write-Verbose $_ }
  $result.Stdout
}
function Get-PcFacts {
  if (-not $script:pcFacts) {
    $file = Join-Path $PSScriptRoot 'facts.json'
    $script:pcFacts = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file)) -ErrorAction Stop
  }
  return $script:pcFacts
}
function Get-PcDiskSettings($file) {
  $defaults = (Get-PcFacts).disk
  $floor = [int]$defaults.floorGb; $watch = [int]$defaults.watchCleanGb; $target = [int]$defaults.targetGb
  if ($floor -lt 1 -or $watch -lt $floor -or $target -lt $floor) { throw 'facts.json has invalid disk thresholds' }
  if (Test-Path -LiteralPath $file) {
    foreach ($line in [IO.File]::ReadAllLines($file)) {
      if ($line -match '^\s*min_free_gb\s*=\s*(\d+)\s*$') { $floor = [int]$Matches[1] }
      if ($line -match '^\s*janitor_watch_gb\s*=\s*(\d+)\s*$') { $watch = [int]$Matches[1] }
      if ($line -match '^\s*janitor_free_gb\s*=\s*(\d+)\s*$') {
        $target = [int]$Matches[1]
        if ($target -eq 150) { $target = [int]$defaults.targetGb } # PR 2551: the old generated default follows the current default.
      }
    }
  }
  return @{ Floor = $floor; Watch = [math]::Max($floor, $watch); Target = [math]::Max($floor, $target) }
}
function Read-PcFreeBytes($drive) {
  if ($test -and $script:spaceSequence) {
    $mb = $script:spaceSequence[[math]::Min($script:spaceRead++, $script:spaceSequence.Count - 1)]
    return [long]$mb * 1MB
  }
  if ($test -and $env:PC_TEST_SPACE_FREE_MB) { return [long]$env:PC_TEST_SPACE_FREE_MB * 1MB }
  return [long]$drive.AvailableFreeSpace
}
function Get-PcGpuFacts { (Get-PcFacts).gpu }
function Start-RunnerTiming([string]$step, [string]$kind = 'work') {
  if ($env:PC_RUN_TIMING_FILE -or $null -ne $script:pendingRunnerTimings) {
    @{ step = $step; kind = $kind; utc = [DateTime]::UtcNow; tick = [Diagnostics.Stopwatch]::GetTimestamp() }
  }
}
function Stop-RunnerTiming($span, [string]$scope = '') {
  if (-not $span) { return }
  try {
    $end = [DateTime]::UtcNow
    $tick = [Diagnostics.Stopwatch]::GetTimestamp()
    $frequency = [double][Diagnostics.Stopwatch]::Frequency
    $row = [ordered]@{
      step = $span.step; kind = $span.kind; start = $span.utc.ToString('o'); end = $end.ToString('o')
      start_ms = [Math]::Round($span.tick * 1000 / $frequency, 3)
      end_ms = [Math]::Round($tick * 1000 / $frequency, 3)
      seconds = [Math]::Round(($tick - $span.tick) / $frequency, 6)
    }
    if ($scope) { $row.scope = $scope }
    $line = ($row | ConvertTo-Json -Compress) + "`n"
    if (-not $env:PC_RUN_TIMING_FILE) {
      if ($null -ne $script:pendingRunnerTimings) { $script:pendingRunnerTimings.Add($line) }
      return
    }
    # A nested or parallel watchdog can finish at the same time. Append exactly one whole row.
    for ($i = 0; ; $i++) {
      try {
        [IO.File]::AppendAllText($env:PC_RUN_TIMING_FILE, $line, [Text.UTF8Encoding]::new($false))
        break
      } catch [IO.IOException] {
        if ($i -ge 8) { throw }
        [Threading.Thread]::Sleep(25)
      }
    }
  } catch { Write-Warning 'could not write a runner timing row' }
}
function Wait-RunnerTiming([string]$step, [int]$milliseconds) {
  $span = Start-RunnerTiming $step 'wait'
  try { Start-Sleep -Milliseconds $milliseconds }
  finally { Stop-RunnerTiming $span }
}
function Test-GeneratedImportFile($path) {
  return $path -match '\A(?:imported/[^/]+\.(?:ctex|stex|md5|scn|res|mesh|sample|oggvorbisstr|fontdata|translation|bin)|shader_cache/(?:[^/]+/)*[^/]+\.(?:cache|bin|cache2)|editor/(?:[^/]+\.(?:cfg|res|folding|cache|bin)|filesystem_(?:cache|update)[0-9]+|recent_dirs|project_editor_layout\.cfg)|(?:\.gdignore|uid_cache\.bin|global_script_class_cache\.cfg|scene_groups_cache\.cfg|extension_list\.cfg|filesystem_cache[0-9]+))\z'
}
function Get-CommandLines {
  # $null means the list could not be read: cleanup callers keep. Command lines stay out of the log (PR 1266).
  if ($test -and $env:PC_TEST_PROCESS_LIST_UNREADABLE -eq '1') { return $null }
  if ($test -and $null -ne $env:PC_TEST_COMMAND_LINES) {
    return ,@($env:PC_TEST_COMMAND_LINES -split "`n" | Where-Object { $_ } | ForEach-Object {
      if ($_ -match '\A([0-9]+) (.+)\z') { [pscustomobject]@{ Id = [int]$Matches[1]; Name = 'fixture'; Line = $Matches[2] } }
      else { [pscustomobject]@{ Id = 0; Name = 'fixture'; Line = $_ } }
    })
  }
  try {
    return ,@(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object { $_.CommandLine -or $_.Name -eq 'agy.exe' } |
      ForEach-Object { [pscustomobject]@{ Id = $_.ProcessId; Name = $_.Name; Line = [string]$_.CommandLine
        ParentId = $_.ParentProcessId; Created = $_.CreationDate; Image = $_.ExecutablePath } })
  }
  catch { return $null }
}
function Assert-NoProcessUses($dir, $processes = $script:commandLines) {
  if ($null -eq $processes) { throw 'running processes could not be checked' }
  # The whole folder name only: opus121 must not match a command line that names opus1211 (R8 dry run).
  $needle = [regex]::Escape($dir.FullName.TrimEnd('\','/').Replace('\','/')) + '(?=$|[/"''\s])'
  # A job can launch its namesake bat from a checkout, then wait on a file in its output folder without naming that folder.
  $batch = '(?:^|[/"''\s])' + [regex]::Escape($dir.Name) + '\.bat(?=$|["''\s])'
  foreach ($process in $processes) {
    $line = "$($process.Line) $($process.Image)".Replace('\','/')
    if ($line -match $needle -or $line -match $batch) { throw "a running process names this folder (process $($process.Id) $($process.Name))" }
  }
}
function Find-CleanupWaiterProcess($pcRoot, $file, $processes) {
  $path = $file.FullName.Replace('\','/')
  $paths = @([regex]::Escape($path))
  # A waiter can start from the PC root or one of the script's parent folders. A bare leaf is ambiguous and holds.
  $relative = $path.Substring($pcRoot.Length + 1)
  while ($relative) {
    $paths += '(?:\.\.?/)*' + [regex]::Escape($relative)
    $slash = $relative.IndexOf('/')
    if ($slash -lt 0) { break }
    $relative = $relative.Substring($slash + 1)
  }
  $needle = '(?:^|[\s"''=&|<>()])(?:' + ($paths -join '|') + ')(?=$|[\s"''&|<>()])'
  foreach ($process in $processes) {
    if ($process.Line -and $process.Line.Replace('\','/') -match $needle) { return $process }
  }
}
function Get-CleanupEndedOutputResult($scopeDir, $checkedAt = [DateTime]::UtcNow) {
  $dir = if ($scopeDir -is [IO.DirectoryInfo]) { $scopeDir } else { Get-Item -LiteralPath $scopeDir -Force -ErrorAction Stop }
  if ($dir -isnot [IO.DirectoryInfo] -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "not a plain directory: $($dir.FullName)"
  }
  $end = [DateTime]::MinValue
  $state = ''
  $tailIgnore = '^(?:all done(?:\s|$)|slot \S+ (?:already )?let go\b|no slot held by\b|\[[^\]]+\] relay (?:start|end) gpu=none(?:\s|$))'
  foreach ($name in @('done.txt','status.txt','result.txt','pilot_log.txt','out/done.txt','out/status.txt','out/result.txt')) {
    $path = Join-Path $dir.FullName $name
    if ($name.Contains('/') -and [IO.Directory]::Exists((Join-Path $dir.FullName 'out'))) {
      $outDir = Get-Item -LiteralPath (Join-Path $dir.FullName 'out') -Force
      if ($outDir -isnot [IO.DirectoryInfo] -or ($outDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "not a plain directory: $($outDir.FullName)"
      }
    }
    $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $file) { continue }
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "not a plain file: $path"
    }
    $lines = @(([IO.File]::ReadAllText($file.FullName).Trim()) -split '\r?\n' | Where-Object { $_.Trim() })
    $idx = $lines.Count - 1
    while ($idx -ge 0 -and $lines[$idx].Trim() -match $tailIgnore) { $idx-- }
    $last = if ($idx -ge 0) { $lines[$idx].Trim() } else { '' }
    if ($file.LastWriteTimeUtc -ge $end) {
      $end = $file.LastWriteTimeUtc
      if ($last -match '^(?:done(?::\s*|\s+))?(PASS|FAILED|REQUEUED)(?:\s|:|$)') { $state = $Matches[1].ToUpperInvariant() }
      else { $state = '' }
    }
  }
  if (-not $state -or $end -gt $checkedAt) { throw 'no current terminal job result' }
  if (@($dir.EnumerateDirectories('out_*') | Where-Object { $_.Name -match '\Aout_\d{8}_\d{6}_\d+\z' -and $_.LastWriteTimeUtc -gt $end }).Count) {
    throw 'a newer attempt may still be running'
  }
  return @{ Time = $end; State = $state }
}
function Get-CleanupAttemptContext($targets) {
  # Issue 3431: for a target inside <job>\out_<stamp>\..., identify the attempt and parent job folder.
  $jobPattern = '\A(?:job|opus)[1-9][0-9]*(?:[a-z_-][a-z0-9_-]*)?\z'
  $attemptPattern = '\Aout_\d{8}_\d{6}_\d+\z'
  $attempt = $null
  foreach ($target in $targets) {
    if ($target.Name -cmatch $attemptPattern -and $target.Parent -and $target.Parent.Name -match $jobPattern) {
      if ($attempt -and $attempt.FullName -ine $target.FullName) { return $null }
      $attempt = $target
    }
  }
  if (-not $attempt) { return $null }
  $jobHome = $null
  $prefix = $attempt.FullName.TrimEnd('\','/') + [IO.Path]::DirectorySeparatorChar
  foreach ($target in $targets) {
    if ($target.FullName -ieq $attempt.Parent.FullName) { $jobHome = $target; continue }
    if ($target.FullName -ieq $attempt.FullName) { continue }
    if (-not $target.FullName.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $null }
  }
  if (-not $jobHome) { return $null }
  return @{ JobHome = $jobHome; Attempt = $attempt }
}
function Test-CleanupProcessNamesAttempt($attempt, $processes) {
  if ($null -eq $processes) { return $true }
  $full = [regex]::Escape($attempt.FullName.TrimEnd('\','/').Replace('\','/')) + '(?=$|[/"''\s])'
  $leaf = '(?<![a-z0-9])' + [regex]::Escape($attempt.Name) + '(?=$|[^a-z0-9])'
  foreach ($process in $processes) {
    $line = "$($process.Line) $($process.Image)".Replace('\','/')
    if ($line -match $full -or $line -match $leaf) { return $true }
  }
  return $false
}
function Test-EndedCleanupAttempt($attempt, $processes, $checkedAt = [DateTime]::UtcNow) {
  # Fail closed when process inventory is missing, a process names this attempt, or its status is not terminal.
  if ($null -eq $processes) { return $false }
  if (($attempt.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      ($attempt.Parent -and ($attempt.Parent.Attributes -band [IO.FileAttributes]::ReparsePoint))) { return $false }
  if (Test-CleanupProcessNamesAttempt $attempt $processes) { return $false }
  try {
    $null = Get-CleanupEndedOutputResult $attempt $checkedAt
    return $true
  } catch { return $false }
}
function Find-CleanupAttemptDir($path, $pcRoot = $null) {
  if (-not $path) { return $null }
  $full = [IO.Path]::GetFullPath([string]$path).TrimEnd('\','/')
  $rootNorm = if ($pcRoot) { [IO.Path]::GetFullPath([string]$pcRoot).TrimEnd('\','/') } else { '' }
  $sep = [IO.Path]::DirectorySeparatorChar
  $cur = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
  while ($cur) {
    $curNorm = $cur.FullName.TrimEnd('\','/')
    if ($rootNorm -and $curNorm -ieq $rootNorm) { break }
    if ($cur.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw "linked path on attempt route: $($cur.FullName)"
    }
    if ($cur -is [IO.DirectoryInfo] -and $cur.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z' -and $cur.Parent) {
      if ($cur.Parent.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "linked job folder on attempt route: $($cur.Parent.FullName)"
      }
      if ($rootNorm) {
        $parentNorm = $cur.Parent.FullName.TrimEnd('\','/')
        if (-not $parentNorm.StartsWith($rootNorm + $sep, [StringComparison]::OrdinalIgnoreCase)) { return $null }
      }
      return $cur
    }
    $cur = $cur.Parent
  }
  return $null
}
function Test-CleanupGodotCacheFinished($cacheDir, $statusText = '') {
  if (-not ($cacheDir -is [IO.DirectoryInfo]) -or ($cacheDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $slotImport = Get-Item -LiteralPath (Join-Path $cacheDir.FullName 'slot_import.json') -Force -ErrorAction SilentlyContinue
  if ($slotImport -is [IO.FileInfo] -and -not ($slotImport.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $slotImport.Length -gt 0) {
    return $true
  }
  $importedDir = Get-Item -LiteralPath (Join-Path $cacheDir.FullName 'imported') -Force -ErrorAction SilentlyContinue
  if (-not ($importedDir -is [IO.DirectoryInfo]) -or ($importedDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $hasImported = $false
  $hasMd5 = $false
  foreach ($f in $importedDir.EnumerateFiles()) {
    if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $hasImported = $true
    if ($f.Extension -ieq '.md5') { $hasMd5 = $true; break }
  }
  if (-not $hasImported) { return $false }
  $classCache = Get-Item -LiteralPath (Join-Path $cacheDir.FullName 'global_script_class_cache.cfg') -Force -ErrorAction SilentlyContinue
  if ($classCache -is [IO.FileInfo] -and -not ($classCache.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $classCache.Length -gt 0) {
    return $true
  }
  if ($hasMd5 -and $statusText -and ($statusText -match '(?m)\bstep [^\r\n]*import[^\r\n]* ok\r?$')) {
    return $true
  }
  return $false
}
function Test-CleanupAttemptHasFinishedImport($attemptDir) {
  if (-not ($attemptDir -is [IO.DirectoryInfo]) -or ($attemptDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $statusText = ''
  $statusFile = Get-Item -LiteralPath (Join-Path $attemptDir.FullName 'status.txt') -Force -ErrorAction SilentlyContinue
  if ($statusFile -is [IO.FileInfo] -and -not ($statusFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    try { $statusText = [IO.File]::ReadAllText($statusFile.FullName) } catch { $statusText = '' }
  }
  foreach ($dir in $attemptDir.EnumerateDirectories()) {
    if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($dir.Name -eq '.godot') {
      if (Test-CleanupGodotCacheFinished $dir $statusText) { return $true }
    } elseif ($dir.Name -notmatch '\A(?:out(?:_|$)|scratch(?:_|$))') {
      $projectPath = if ($dir.Name -eq 'godot') { $dir.FullName } else { Join-Path $dir.FullName 'godot' }
      $project = Get-Item -LiteralPath $projectPath -Force -ErrorAction SilentlyContinue
      if ($project -is [IO.DirectoryInfo] -and -not ($project.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $cache = Get-Item -LiteralPath (Join-Path $project.FullName '.godot') -Force -ErrorAction SilentlyContinue
        if ($cache -and (Test-CleanupGodotCacheFinished $cache $statusText)) { return $true }
      }
    }
  }
  return $false
}
function Test-CleanupAttemptLeasePresent($attemptDir) {
  $leasePath = Join-Path $attemptDir.FullName '.voidsworn-attempt-active'
  $item = Get-Item -LiteralPath $leasePath -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $false }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "attempt lease is not a plain file: $leasePath"
  }
  return $true
}
function Test-CleanupAttemptLeaseHeld($attemptDir) {
  $leasePath = Join-Path $attemptDir.FullName '.voidsworn-attempt-active'
  try {
    $probe = Open-CleanupLock $leasePath $true
    if ($probe) { $probe.Dispose() }
    return $false
  } catch { return $true }
}
function Test-CleanupHasLiveSiblingAttempt($jobHome, $attempt, $processes, $checkedAt = [DateTime]::UtcNow, $ignoreJobLease = $false) {
  if ($null -eq $processes) { return $true }
  if ($jobHome.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
  foreach ($sib in $jobHome.EnumerateDirectories('out_*')) {
    if ($sib.Name -cnotmatch '\Aout_\d{8}_\d{6}_\d+\z' -or $sib.FullName -ieq $attempt.FullName) { continue }
    if ($sib.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
    if (Test-CleanupProcessNamesAttempt $sib $processes) { return $true }
    if (-not (Test-EndedCleanupAttempt $sib $processes $checkedAt)) { return $true }
    if (Test-CleanupAttemptLeaseHeld $sib) { return $true }
  }
  if (-not $ignoreJobLease) {
    try {
      $jobProbe = Open-CleanupLock (Join-Path $jobHome.FullName '.voidsworn-run-active') $true
      if ($jobProbe) { $jobProbe.Dispose() }
    } catch { return $true }
  }
  return $false
}
function Get-CleanupResumeDonorAttempt($jobHome, $attempt, $processes, $checkedAt = [DateTime]::UtcNow, $heldAttempt = $null, $ignoreJobLease = $false) {
  # Issue 3431 / 3394: no cross-attempt resume donor code exists on main yet (3394 PR 3401 covers warm-slot checkpoints
  # only), so keep the newest ended attempt that holds a finished .godot import while a sibling attempt runs.
  # $heldAttempt names an attempt whose attempt lease the caller itself already holds, so it stays eligible while leases
  # held by any other process are still excluded.
  if (-not (Test-CleanupHasLiveSiblingAttempt $jobHome $attempt $processes $checkedAt $ignoreJobLease)) { return $null }
  $best = $null
  $bestTime = [DateTime]::MinValue
  foreach ($cand in $jobHome.EnumerateDirectories('out_*')) {
    if ($cand.Name -cnotmatch '\Aout_\d{8}_\d{6}_\d+\z') { continue }
    if ($cand.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $ended = $null
    try { $ended = Get-CleanupEndedOutputResult $cand $checkedAt } catch { continue }
    if (Test-CleanupProcessNamesAttempt $cand $processes) { continue }
    $ownHeld = $heldAttempt -and ($cand.FullName -ieq $heldAttempt.FullName)
    if (-not $ownHeld -and (Test-CleanupAttemptLeaseHeld $cand)) { continue }
    if (-not (Test-CleanupAttemptHasFinishedImport $cand)) { continue }
    if (-not $best -or $ended.Time -gt $bestTime -or
        ($ended.Time -eq $bestTime -and [StringComparer]::OrdinalIgnoreCase.Compare($cand.Name, $best.Name) -gt 0)) {
      $best = $cand
      $bestTime = $ended.Time
    }
  }
  return $best
}
function Assert-NoCleanupScriptReference($pcRoot, $targets, $homes, $processes, $stageRoot = $null, $checkedAt = [DateTime]::UtcNow) {
  # Pending/running queue entries count even without a process. Waiters only count while in a command line.
  # Issue 3431: for an ended attempt folder (<job>\out_<stamp>\...) that has its own attempt lease file, a bat or waiter
  # naming only the job folder keeps only live or unended attempts; naming the attempt folder itself or a path inside it
  # still keeps it. Older attempts with no attempt lease file fall back to the parent job-folder gate.
  $matchTargets = $targets
  $attemptContext = Get-CleanupAttemptContext $targets
  if ($attemptContext -and (Test-EndedCleanupAttempt $attemptContext.Attempt $processes $checkedAt) -and
      (Test-CleanupAttemptLeasePresent $attemptContext.Attempt)) {
    $matchTargets = @($targets | Where-Object { $_.FullName -ine $attemptContext.JobHome.FullName })
  }
  $patterns = @(foreach ($target in $matchTargets) {
    $rel = $target.FullName.Substring($pcRoot.Length + 1).Replace('\','/')
    '(?<![a-z0-9_.-])' + [regex]::Escape($rel) + '(?=$|[^a-z0-9_.-])'
    if ($target.Name -match '\A(?:(?:job|opus)[0-9]|slot_(?:gpu_|cpu)|[0-9a-f]{32}\z)') {
      '(?<![a-z0-9])' + [regex]::Escape($target.Name) + '(?=$|[^a-z0-9]|\.bat\b)'
    } elseif ($target.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z') {
      '(?<![a-z0-9])' + [regex]::Escape($target.Name) + '(?=$|[^a-z0-9])'
    } elseif ($target.Name -cmatch '\Aexport-[1-9][0-9]*-[0-9a-f]{7,40}\z') {
      '(?<![a-z0-9-])' + [regex]::Escape($target.Name) + '(?=$|[^a-z0-9-]|\.bat\b)'
    }
  })
  if ($stageRoot) { $patterns += '(?<![a-z0-9_.-])' + [regex]::Escape($stageRoot.Name) + '(?=$|[/]?[\s"''])' }
  $pattern = $patterns -join '|'
  $commandText = $processes.Line -join "`n"
  $queues = @('queue','queue/running','queue/parked','queue_b','queue_b/running' | ForEach-Object { Join-Path $pcRoot $_ })
  $waiters = @($pcRoot) + @('board','waiters','board/waiters' | ForEach-Object { Join-Path $pcRoot $_ }) + @($homes)
  foreach ($scriptDir in (($queues + $waiters) | Select-Object -Unique)) {
    # Check ancestors before reading a queue or waiter directory.
    $at = $scriptDir
    while ($at -and $at -ine $pcRoot) {
      $part = Get-Item -LiteralPath $at -Force -ErrorAction SilentlyContinue
      if ($part -and ($part.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "linked queue or waiter location: $at" }
      $at = Split-Path -Parent $at
    }
    if (-not [IO.Directory]::Exists($scriptDir)) { continue }
    foreach ($file in ([IO.DirectoryInfo]::new($scriptDir).EnumerateFiles())) {
      $queueBat = $scriptDir -in $queues -and $file.Extension -in @('.bat','.cmd','.ps1')
      $waiter = $file.BaseName -match 'wait' -and $file.Extension -in @('.bat','.cmd','.ps1','.py','.js')
      if (-not ($queueBat -or $waiter)) { continue }
      $waitProcess = $null
      if (-not $queueBat -and $null -ne $processes) {
        if ($commandText.IndexOf($file.Name, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $waitProcess = Find-CleanupWaiterProcess $pcRoot $file $processes
        if (-not $waitProcess) { continue }
      }
      if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($waitProcess) { throw "linked live waiter ($($file.FullName), PID $($waitProcess.Id))" }
        throw "linked queue bat or waiter: $($file.FullName)"
      }
      if ($file.Name -match $pattern -or [IO.File]::ReadAllText($file.FullName).Replace('\','/') -match $pattern) {
        if ($queueBat) { throw "queue bat names this folder ($($file.FullName))" }
        if ($waitProcess) { throw "live waiter names this folder ($($file.FullName), PID $($waitProcess.Id))" }
        throw "waiter names this folder ($($file.FullName)); running processes could not be checked"
      }
    }
  }
}
if ($args[0] -in @('publication-library','timing-library')) { return }
$ErrorActionPreference = 'Stop'
$mode = $args[0]
$utf8 = New-Object Text.UTF8Encoding($false)
$test = $env:PC_RUNNER_TEST -eq '1'
$scratchOwnerFile = '.voidsworn-run-owner'
$scratchFailedFile = '.voidsworn-run-failed'
$fixedBlockPattern = '(?im)^[ \t]*Owner:[^\r\n]*(?:\r?\n(?![ \t]*(?:\r?$|`{3,}|~{3,}))[^\r\n]+)*'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Put($path, $value) { [IO.File]::WriteAllText($path, [string]$value, $utf8) }
function Read($path) { if (Test-Path -LiteralPath $path) { return [IO.File]::ReadAllText($path).Trim() }; return '' }
# result.txt may be held open by the .bat that redirects a step's output into it (work_issue.ps1 commit runs under
# '>> result.txt' and calls 'fetch' here): then Write-Host alone reaches result.txt through that redirect. Never throw
# from Log: on Nov 15 the lock made the earlier-tip fetch report failure and stopped Kimi 371's push.
function Log($line) {
  try { Add-Content -LiteralPath (Join-Path $script:out 'result.txt') -Value $line -Encoding UTF8 -ErrorAction Stop } catch { }
  Write-Host $line
}
function State($status, $reason, $confirmed = '', $checkpoint = '', $draftPr = $null, $failure = '', $reviewComment = '', $kind = '') {
  $p = Join-Path $script:out 'status.json'
  $s = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
  # Serialize terminal status with the suspended start. Even a separate finalizer cannot publish an
  # ending between the agent's last status check and its release into the Job Object.
  $key = if ($status -ne 'running') { Get-AgentJobName $script:out $s.run }
  $gate = if ($key) { Enter-AgentPhaseGate $key }
  try {
    if ($gate) {
      $current = Read-AgentPhaseState $script:out
      if ($s.run -cne $current.run) { throw 'run changed during finalization' }
      $s = $current
      if (Confirm-AgentPhaseStopped $script:out $s.run $key 'runner finalization' -CheckUnrecorded:($s.branch -clike 'codex/*')) {
        $s | Add-Member -NotePropertyName agent_tree -NotePropertyValue 'verified_empty' -Force
      }
    }
    $s.status = $status; $s.reason = $reason
    $s | Add-Member -NotePropertyName failure_kind -NotePropertyValue $kind -Force
    if ($status -eq 'failed' -and -not $kind) { $s.failure_kind = 'runner_error' }
    $s.finished = if ($status -eq 'running') { '' } else { [DateTime]::UtcNow.ToString('o') }
    $s.commit = Read (Join-Path $script:out 'run_commit.txt')
    $s | Add-Member -NotePropertyName confirmed_commit -NotePropertyValue $confirmed -Force
    if ($reviewComment) { $s | Add-Member -NotePropertyName review_comment -NotePropertyValue $reviewComment -Force }
    if ($failure) { $s | Add-Member -NotePropertyName failure_detail -NotePropertyValue $failure -Force }
    if ($checkpoint) {
      $s | Add-Member -NotePropertyName checkpoint_branch -NotePropertyValue $checkpoint -Force
      $s | Add-Member -NotePropertyName draft_pr -NotePropertyValue $draftPr -Force
    }
    Save-State $s
  } finally { if ($gate) { $gate.ReleaseMutex(); $gate.Dispose() } }
}
function Save-State($s, $p = (Join-Path $script:out 'status.json'), [switch]$NoBackup) {
  # Replace in place atomically so a waiter never sees half a JSON document.
  $tmp = "$p.$([guid]::NewGuid().ToString('N')).tmp"
  Put $tmp ($s | ConvertTo-Json)
  if ([IO.File]::Exists($p)) {
    if ($NoBackup) { [IO.File]::Replace($tmp, $p, [NullString]::Value) }
    else { [IO.File]::Replace($tmp, $p, "$tmp.previous") }
  }
  else { [IO.File]::Move($tmp, $p) }
}
function Test-RetryKind($kind) {
  return $kind -cin @('preflight_timeout','gpu_wait_timeout','gpu_lock_timeout','mirror_lock_timeout','reboot_orphan')
}
function Get-GpuFailureKind($s) {
  if (-not $s.scratch.path) { return }
  $item = Get-Item -LiteralPath (Join-Path $s.scratch.path 'gpu_failure_kind.txt') -Force -ErrorAction SilentlyContinue
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -gt 32) { return }
  $kind = Read $item.FullName
  if ($kind -cin @('gpu_wait_timeout','gpu_lock_timeout')) { return $kind }
}
function Git([string[]]$words) {
  # 'git.exe', never 'git': PowerShell finds this Git function before the program, so 'git' called itself until the
  # call depth overflowed (first live run, Nov 15). The test stub path never hit it.
  $exe = 'git.exe'; if ($PSVersionTable.Platform -eq 'Unix') { $exe = @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source }
  if ($test -and $env:PC_TEST_GIT) { $exe = $env:PC_TEST_GIT }
  $result = Get-PCGitOutput $exe $words
  $script:gitExit = $result.Code
  $script:gitStderr = $result.Stderr
  Write-GitLog ($result.Stdout + $result.Stderr)
  return $result.Stdout
}
function Write-GitLog($lines) {
  # Writing the log must never fail the job (Nov 16: four starts died when another process briefly held git_log.txt,
  # 'The process cannot access the file because it is being used by another process'). One append, retried, never thrown.
  $text = (@($lines | ForEach-Object { [string]$_ }) -join "`r`n")
  if ($script:out -and $text) {
    $gl = Join-Path $script:out 'git_log.txt'
    for ($t = 0; $t -lt 40; $t++) { try { [IO.File]::AppendAllText($gl, $text + "`r`n", $utf8); break } catch { Start-Sleep -Milliseconds 500 } }
  }
}
function Read-CleanupGit([string[]]$words) {
  # Status must neither refresh the index nor start a filesystem monitor in the checkout.
  Git (@('--no-optional-locks','-c','core.fsmonitor=false') + $words)
}
function Must-Git([string[]]$words) {
  $lines = @(Git $words)
  if ($script:gitExit -ne 0) {
    if ($script:out) { throw "git $($words[0]) failed (exit $script:gitExit); see git_log.txt" }
    $lines | ForEach-Object { Write-Host $_ }
    throw "git $($words[0]) failed (exit $script:gitExit)"
  }
}
function Merge-Conflicts($repo) {
  $files = @(Git @('-C',$repo,'-c','core.quotepath=false','diff','--name-only','--diff-filter=U'))
  if ($gitExit -ne 0) { throw 'could not list unmerged paths; see git_log.txt' }
  return $files
}
function Merge-Pending($repo) {
  $null = Git @('-C',$repo,'rev-parse','--verify','--quiet','MERGE_HEAD')
  if ($gitExit -notin @(0,1)) { throw 'could not read merge state; see git_log.txt' }
  return $gitExit -eq 0
}
function Require-MergeTip($tip) {
  $file = Join-Path $out 'resume_merge_tips.txt'
  Put $file ((Read $file) + "`n$tip")
}
function Resolve-RunnerConflict($repo, $from, $tip, $priority) {
  $files = @(Merge-Conflicts $repo)
  if (-not $files.Count -or -not (Merge-Pending $repo)) { throw "$from merge failed without a resumable conflict; no agent started (see git_log.txt)" }
  $tables = @('godot/rules/data/tables.json','godot/campaign/data/campaign_tables.json')
  $helper = Join-Path $repo 'godot/rules/tools/table_layout.js'
  if (-not @($files | Where-Object { $_ -cnotin $tables }).Count -and (Test-Path -LiteralPath $helper -PathType Leaf) -and (Get-Command node -CommandType Application -ErrorAction SilentlyContinue)) {
    $stages = @(Git (@('-C',$repo,'ls-files','-u','--') + $files))
    if ($gitExit -eq 0 -and $stages.Count -eq (3 * $files.Count) -and -not @($stages | Where-Object { $_ -notmatch '^100(644|755) ' }).Count) {
      Push-Location $repo
      try {
        $ea = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { $lines = @(& node $helper merge $priority @files 2>&1); $code = $LASTEXITCODE }
        finally { $ErrorActionPreference = $ea }
        Write-GitLog $lines
      } finally { Pop-Location }
      if ($code -eq 0) {
        Must-Git (@('-C',$repo,'add','--') + $files)
        Must-Git @('-C',$repo,'-c','commit.gpgsign=false','commit','--no-edit','--no-gpg-sign')
        $note = "The runner merged and resealed the tables entry by entry ($($files -join ', ')); only entries changed on one side, or changed the same way on both, were combined. The merge is committed."
        Log $note
        return $note
      }
      $tableClash = @($lines | ForEach-Object { "$_" } | Where-Object { $_ -like 'Table merge left for the agent:*' }) | Select-Object -First 1
    }
  }
  $context = if ($priority -eq 'theirs') { 'main was merged into this branch' } else { 'the saved -partial branch was merged into this branch' }
  $sides = if ($priority -eq 'theirs') { "main's change and this branch's change" } else { "this branch's change and the saved work" }
  $note = "Step one: $context and these files clash: $($files -join ', '). Resolve every clash keeping both sides' intent ($sides), then commit the merge before any other work."
  if ($tableClash) { $note += " $tableClash." }
  Require-MergeTip $tip
  $file = Join-Path $out 'resume.txt'
  Put $file ("$note`nStage only the resolutions, not the generated task file. Do not push.`n$(Read $file)".Trim())
  Log "merge conflicts kept for the agent: $($files -join ', ')"
}
function Retry-Git($label, [string[]]$words) {
  $delay = 120
  if ($test -and $env:PC_TEST_RETRY_SECONDS) { $delay = [int]$env:PC_TEST_RETRY_SECONDS }
  for ($attempt = 1; $attempt -le 3; $attempt++) {
    Log "$label attempt $attempt/3"
    $null = Git $words
    if ($script:gitExit -eq 0) { return }
    if ($attempt -lt 3) { Log "$label failed (exit $script:gitExit); retry in $delay seconds"; Wait-RunnerTiming 'git retry' ($delay * 1000) }
  }
  throw "$label failed after 3 attempts; see git_log.txt"
}
# Handle can see open directories as well as files. Only executable names and numeric PIDs go to GitHub.
function Get-RepoHolders($full) {
  try {
    $pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
    . (Join-Path $PSScriptRoot 'lane_processes.ps1') -Root $pcRoot -Library
    $holders = @(Get-LaneHandleRows $pcRoot $full |
      Where-Object { $_.Id -ne $PID -and $_.Name -match '\A[A-Za-z0-9_.-]{1,64}\.exe\z' } |
      Sort-Object -Property Id -Unique)
    foreach ($holder in $holders) { Log "checkout holder: PID $($holder.Id) $($holder.Name)" }
    if (-not $holders.Count) { Log 'Windows could not name the checkout holder (Handle found no matching handles)' }
    return $holders
  } catch {
    Log "Windows holder lookup unavailable: $($_.Exception.Message)"
  }
}
function Keep-Repo($repo, $tag) {
  if (-not (Test-Path -LiteralPath $repo)) { return }
  $full = [IO.Path]::GetFullPath($repo).TrimEnd('\')
  if ([IO.Path]::GetFileName($full) -ne 'repo') { throw "refusing to rename unexpected checkout path $full" }
  Release-RunnerCheckoutDirectory $full
  $name = "repo-$tag-$([guid]::NewGuid().ToString('N'))"
  $limit = 600.0; $pause = 1000
  if ($test -and $env:PC_TEST_KEEP_SECONDS) { $limit = [double]$env:PC_TEST_KEEP_SECONDS }
  if ($test -and $env:PC_TEST_KEEP_POLL_MS) { $pause = [int]$env:PC_TEST_KEEP_POLL_MS }
  $clock = [Diagnostics.Stopwatch]::StartNew(); $nextLog = 0.0
  $script:checkoutHolders = @()
  while ($true) {
    try { Rename-Item -LiteralPath $full -NewName $name -ErrorAction Stop; break }
    catch {
      $failure = $_.Exception.Message
      if ($clock.Elapsed.TotalSeconds -ge $nextLog) {
        Log "checkout rename held; waiting up to $limit seconds: $full : $failure"
        $script:checkoutHolders = @(Get-RepoHolders $full)
        $nextLog = $clock.Elapsed.TotalSeconds + 60
      }
      $left = $limit - $clock.Elapsed.TotalSeconds
      if ($left -le 0) { throw "checkout rename still held after $limit seconds; earlier checkout kept at ${full}: $failure" }
      Wait-RunnerTiming 'checkout rename retry' ([int][Math]::Min($pause, [Math]::Ceiling($left * 1000)))
    }
  }
  if ($tag -eq 'kept') {
    try {
      # Renaming a checkout can preserve its old timestamp. Date the kept copy at preservation time.
      $kept = Get-Item -LiteralPath (Join-Path (Split-Path -Parent $full) $name) -Force
      if (-not ($kept.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $kept.LastWriteTimeUtc = [DateTime]::UtcNow }
    } catch { Log "WARNING: could not date kept checkout ${name}: $($_.Exception.Message)" }
  }
  Log "earlier checkout kept beside repo as $name"
}
function Warn-KeptRepos($repo) {
  $board = Split-Path -Parent ([IO.Path]::GetFullPath($repo))
  try { $copies = @(Get-ChildItem -LiteralPath $board -Directory -Force | Where-Object { $_.Name -like 'repo-kept-*' }) }
  catch { Log "WARNING: kept checkout sizes unavailable in ${board}: $($_.Exception.Message)"; return }
  if ($copies.Count -le 2) { return }
  Log "WARNING: $board has $($copies.Count) repo-kept-* copies; left in place during checkout"
  foreach ($copy in $copies) {
    try {
      if ($copy.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'linked checkout; total unavailable' }
      $bytes = 0L; $pending = New-Object 'Collections.Generic.Stack[string]'; $pending.Push($copy.FullName)
      while ($pending.Count) {
        foreach ($item in (Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop)) {
          if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'size excludes a linked path; total unavailable' }
          if ($item.PSIsContainer) { $pending.Push($item.FullName) } else { $bytes += $item.Length }
        }
      }
      Log "WARNING: kept checkout $($copy.FullName): $bytes logical bytes ($([Math]::Round($bytes / 1GB, 3)) GiB)"
    } catch { Log "WARNING: kept checkout $($copy.FullName): size unavailable ($($_.Exception.Message))" }
  }
}
function Get-BuildShipLatest($build, $code) {
  # Newest file time in the shared build's folder for one ship code, or $null when the build has no such ship.
  if (-not $script:buildShipLatest) { $script:buildShipLatest = @{} }
  if ($script:buildShipLatest.ContainsKey($code)) { return $script:buildShipLatest[$code] }
  $latest = $null
  $dir = Get-Item -LiteralPath (Join-Path $build "godot/assets/ships/$code") -Force -ErrorAction SilentlyContinue
  if ($dir -is [IO.DirectoryInfo] -and -not ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    try {
      foreach ($file in $dir.EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) {
        if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { $latest = $null; break }
        if (-not $latest -or $file.LastWriteTimeUtc -gt $latest) { $latest = $file.LastWriteTimeUtc }
      }
    } catch { $latest = $null }
  }
  $script:buildShipLatest[$code] = $latest
  return $latest
}
function Test-SharedBuildCopy($repo, $path, $allowSuperseded = $false) {
  # Use the same default shared build as get_ship_files.bat.
  $build = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/build'
  $local = Get-Item -LiteralPath (Join-Path $repo $path) -Force -ErrorAction SilentlyContinue
  $shared = Get-Item -LiteralPath (Join-Path $build $path) -Force -ErrorAction SilentlyContinue
  if (-not $shared -and $allowSuperseded -and $path -match '\Agodot/assets/ships/([A-Za-z0-9_][A-Za-z0-9_-]*)/' -and
      $local -is [IO.FileInfo] -and -not ($local.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    # Issue 1180 run 8 (Board, Nov 20): a ship file with no build twin (an old damage glb) is a candidate when the build
    # holds the same ship code installed later. Like any superseded file it is archived and read back before removal.
    $code = $Matches[1]
    $root = [IO.Path]::GetFullPath($repo).TrimEnd('\','/')
    for ($dir = $local.Directory; $dir -and $dir.FullName -ne $root; $dir = $dir.Parent) {
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    }
    $installed = Get-BuildShipLatest $build $code
    $floor = [DateTime]::new(2000, 1, 1, 0, 0, 0, [DateTimeKind]::Utc); $ceiling = [DateTime]::UtcNow.AddMinutes(5)
    $copyTime = $local.LastWriteTimeUtc
    $detail = "copy $($copyTime.ToString('o')), $($local.Length) bytes; no build twin; ship $code installed $(if ($installed) { $installed.ToString('o') } else { 'never' })"
    if (-not $installed) { return $false }
    if ($copyTime -lt $floor -or $copyTime -gt $ceiling -or $installed -gt $ceiling) { Log "shared copy time not trusted, kept: $path ($detail)"; return $false }
    if ($copyTime -ge $installed) { Log "copy is not older than the shared build, kept: $path ($detail)"; return $false }
    Log "superseded by the shared build: $path ($detail)"
    $script:cleanupSuperseded += ,$path
    return $true
  }
  if (-not $shared -and $allowSuperseded -and $path -match '\Agodot/gen/' -and
      $local -is [IO.FileInfo] -and -not ($local.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    # Issue 1180 (Board, Nov 20, R8 dry run 2): a generated file with no build twin (an old gen/damage scene) is a
    # candidate when the build's gen was regenerated later: gen/manifest.json is written on every regeneration, so a
    # file the newer gen no longer has is superseded. Archived and read back before removal, like every superseded file.
    $root = [IO.Path]::GetFullPath($repo).TrimEnd('\','/')
    for ($dir = $local.Directory; $dir -and $dir.FullName -ne $root; $dir = $dir.Parent) {
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    }
    $manifest = Get-Item -LiteralPath (Join-Path $build 'godot/gen/manifest.json') -Force -ErrorAction SilentlyContinue
    if ($manifest -isnot [IO.FileInfo] -or ($manifest.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    $floor = [DateTime]::new(2000, 1, 1, 0, 0, 0, [DateTimeKind]::Utc); $ceiling = [DateTime]::UtcNow.AddMinutes(5)
    $copyTime = $local.LastWriteTimeUtc; $genTime = $manifest.LastWriteTimeUtc
    $detail = "copy $($copyTime.ToString('o')), $($local.Length) bytes; no build twin; build gen regenerated $($genTime.ToString('o'))"
    if ($copyTime -lt $floor -or $copyTime -gt $ceiling -or $genTime -lt $floor -or $genTime -gt $ceiling) { Log "shared copy time not trusted, kept: $path ($detail)"; return $false }
    if ($copyTime -ge $genTime) { Log "copy is not older than the shared build, kept: $path ($detail)"; return $false }
    Log "superseded by the shared build: $path ($detail)"
    $script:cleanupSuperseded += ,$path
    return $true
  }
  foreach ($file in @($local, $shared)) {
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  }
  # Git can list the contents of a junction as ignored files. Keep checkouts that contain a linked ship directory.
  $root = [IO.Path]::GetFullPath($repo).TrimEnd('\','/')
  for ($dir = $local.Directory; $dir -and $dir.FullName -ne $root; $dir = $dir.Parent) {
    if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
  }
  if ($local.Length -eq $shared.Length -and (Get-FileHash -LiteralPath $local.FullName -Algorithm SHA256).Hash -eq
      (Get-FileHash -LiteralPath $shared.FullName -Algorithm SHA256).Hash) { return $true }
  if (-not $allowSuperseded) { return $false }
  # Removal only, never reuse (issue 1180 run 7, Board Nov 20): a differing copy is superseded when the shared build holds
  # the same file written strictly later. Robocopy and checkout can reset times, so a missing (before 2000) or future time
  # keeps the copy, and every call logs both times and sizes.
  $copyTime = $local.LastWriteTimeUtc; $buildTime = $shared.LastWriteTimeUtc
  $floor = [DateTime]::new(2000, 1, 1, 0, 0, 0, [DateTimeKind]::Utc); $ceiling = [DateTime]::UtcNow.AddMinutes(5)
  $detail = "copy $($copyTime.ToString('o')), $($local.Length) bytes; build $($buildTime.ToString('o')), $($shared.Length) bytes"
  if ($copyTime -lt $floor -or $copyTime -gt $ceiling -or $buildTime -lt $floor -or $buildTime -gt $ceiling) {
    Log "shared copy time not trusted, kept: $path ($detail)"; return $false
  }
  if ($copyTime -ge $buildTime) { Log "copy is not older than the shared build, kept: $path ($detail)"; return $false }
  Log "superseded by the shared build: $path ($detail)"
  # Times only nominate a candidate (Artoo, PR 1260): the caller archives these bytes and reads them back before removal.
  $script:cleanupSuperseded += ,$path
  return $true
}
function Get-RepoCleanupStatus($repo) {
  $status = @(Read-CleanupGit @('-C',$repo,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignored','--ignore-submodules=none'))
  if ($gitExit -ne 0) {
    $detail = ($gitStderr + $status) | Select-Object -First 1
    throw "working tree status not verified (Git exit ${gitExit}: $detail)"
  }
  return $status
}
function Reuse-Caches($repo, $status = @(Get-RepoCleanupStatus $repo), $allowWork = $false, $forRemoval = $false) {
  foreach ($line in $status) {
    # These installer leftovers can be untracked or ignored, depending on the checkout's ignore rules.
    # PR 2077 ignores flat ships manifest backups (manifest.json.bak_<stamp>) beside the older manifest.bak_* folders.
    if ($line -match '^(?:!!|\?\?) ("?)(godot/(?:\.stage7-replaced-[^/"\\:\r\n]+|assets/ships/manifest\.bak_[^/"\\:\r\n]+)/[^"\\:\r\n]+)(?<!/)\1$' -and
        (Test-Path -LiteralPath (Join-Path $repo $Matches[2]) -PathType Leaf)) {
      $Matches[2]
      continue
    }
    # Issue 2091: a flat manifest backup is unique, so reuse may leave it in place but the janitor must keep its checkout.
    if (-not $forRemoval -and
        $line -match '^(?:!!|\?\?) ("?)(godot/assets/ships/manifest\.json\.bak_[^/"\\:\r\n]+)(?<!/)\1$' -and
        (Test-Path -LiteralPath (Join-Path $repo $Matches[2]) -PathType Leaf)) {
      $Matches[2]
      continue
    }
    # All of gen must match the build, even files with a generally rebuildable extension.
    $inGen = $line -match '^!! "?godot/gen/'
    # Match ignored files only. A nested repository can show up as an ignored directory with a trailing slash.
    if (-not $inGen -and $line -match '^!! (godot/(?:\.godot/[^"\\:\r\n]+|[^"\\:\r\n]+\.import)|(?:[^"\\:\r\n]*/)?__pycache__/[^"\\:\r\n]+|[^"\\:\r\n]+\.pyc)(?<!/)$') {
      $Matches[1]
      continue
    }
    # parity_campaign.bat writes the campaign golden JSONL files and the parity log.
    if (-not $inGen -and $line -match '^!! ("?)(godot/(?:[^"\\:\r\n]+\.uid|(?:campaign|rules)/test/out/[^"\\:\r\n]+|campaign/test/(?:golden/[^/"\\:\r\n]+\.jsonl|parity_campaign_log\.txt)|rules/test/(?:golden/[^"\\:\r\n]+|parity_log\.txt))|\.onboarding_checks/[^"\\:\r\n]+)(?<!/)\1$') {
      $Matches[2]
      continue
    }
    if ($line -match '^!! ("?)(godot/(?:gen|assets/ships)/[^"\\:\r\n]+)(?<!/)\1$') {
      $path = $Matches[2]
      if (-not (Test-SharedBuildCopy $repo $path $forRemoval)) {
        $kind = if ($inGen) { 'generated' } else { 'ship' }
        throw "working tree needs keeping: $line (shared $kind copy could not be verified)"
      }
      $path
      continue
    }
    if ($allowWork -and -not $line.StartsWith('!! ')) { continue }
    throw "working tree needs keeping: $line"
  }
}
# Issue 4243: the last root filters only media. Keep the order stable so old directory-only
# profiles and new profiles can both be verified before reuse, recovery or cleanup.
$codeCheckoutDirs = @('docs/shots','docs/ship_pipeline/build_sheets','contrib/muse/design','hulls_hi','rocks_hi','contrib')
$mediaExtensions = @('png','jpg','jpeg','webp','mp4','gif','blend')
$liveMedia = @('contrib/codex/picket_astra_1122/export','contrib/opus/enginetest','contrib/opus/sound')
$mediaPatterns = @($mediaExtensions | ForEach-Object { "!/contrib/**/*.$_" }) + @($liveMedia | ForEach-Object { "/$_/**" })
function Test-CheckoutExclusion($path, $excluded) {
  foreach ($dir in $excluded) {
    if (-not $path.StartsWith("$dir/", [StringComparison]::Ordinal)) { continue }
    if ($dir -ne 'contrib') { return $true }
    foreach ($live in $liveMedia) {
      if ($path.StartsWith("$live/", [StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    return $mediaExtensions -contains [IO.Path]::GetExtension($path).TrimStart('.')
  }
  return $false
}
function Code-CheckoutExclusions($body) {
  $fields = [regex]::Matches($body, '(?im)^[ \t]*(?:Brief|Deliver to):([^\r\n]*)') |
    ForEach-Object { $_.Groups[1].Value.Replace('\', '/') }
  foreach ($dir in $codeCheckoutDirs) {
    if ($dir -eq 'contrib') {
      # Keep media for a named media file or directory. A source file under contrib still gets a lean checkout.
      $ext = $mediaExtensions -join '|'
      if (-not ($fields -match "(?i)\bcontrib/(?:[^,;\r\n]*\.(?:$ext)\b|(?:[\w./-]+/)?(?=\s|[,;]|$))")) { $dir }
      continue
    }
    $path = [regex]::Escape($dir)
    if (-not ($fields -match "(?i)(?<![\w./-])(?:\./)?$path(?=/|[^\w.-]|$)")) { $dir }
  }
}
function Code-CheckoutPatterns($excluded) {
  if (-not @($excluded).Count) { return @() }
  '/*'
  foreach ($dir in $excluded) {
    if ($dir -eq 'contrib') { $mediaPatterns } else { "!/$dir/" }
  }
}
function Get-CheckoutExclusionsFromPatterns($patterns) {
  foreach ($dir in $codeCheckoutDirs) {
    $marker = if ($dir -eq 'contrib') { $mediaPatterns[0] } else { "!/$dir/" }
    if (@($patterns) -ccontains $marker) { $dir }
  }
}
function Get-ManagedSparseExclusions($repo) {
  # Accept only a complete, ordered profile. A marker alone never authorizes cleanup.
  $oldSparse = @(Read-CleanupGit @('-C',$repo,'config','--bool','core.sparseCheckout'))
  if ($gitExit -notin @(0,1)) { throw 'sparse checkout setting not verified' }
  if (-not ($oldSparse -contains 'true')) { return @() }
  $cone = @(Read-CleanupGit @('-C',$repo,'config','--bool','core.sparseCheckoutCone'))
  if ($gitExit -ne 0 -or $cone.Count -ne 1 -or $cone[0] -ne 'false') { throw 'sparse checkout profile is not runner-managed' }
  $patternFile = Get-Item -LiteralPath (Join-Path $repo '.git/info/sparse-checkout') -Force -ErrorAction SilentlyContinue
  if (-not $patternFile -or $patternFile -isnot [IO.FileInfo] -or ($patternFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'sparse checkout patterns are missing or linked'
  }
  $lines = @([IO.File]::ReadAllLines($patternFile.FullName) | Where-Object { $_ -ne '' })
  $excluded = @(Get-CheckoutExclusionsFromPatterns $lines)
  if (-not $excluded.Count -or (($lines -join "`n") -cne ((Code-CheckoutPatterns $excluded) -join "`n"))) {
    throw 'sparse checkout profile is not runner-managed'
  }
  return $excluded
}
function Assert-NoHiddenSparseEdits($repo, $excluded, $flags) {
  # Skip-worktree entries hide edits from git status. Allow them only inside the left-out folders, and only while no
  # such file is on disk: a file that is there could hold an edit that status cannot see.
  $skipped = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($line in $flags) {
    if ($line -cmatch '^[a-z] ') { throw 'index may hide tracked edits' }
    if ($line -cnotmatch '^S ') { continue }
    $path = $line.Substring(2)
    if (-not (Test-CheckoutExclusion $path $excluded)) { throw 'index may hide tracked edits' }
    $null = $skipped.Add($path)
  }
  foreach ($dir in $excluded) {
    $full = Join-Path $repo $dir
    if (-not (Test-Path -LiteralPath $full)) { continue }
    foreach ($file in [IO.Directory]::EnumerateFiles($full, '*', [IO.SearchOption]::AllDirectories)) {
      $relative = $file.Substring($repo.TrimEnd('\','/').Length + 1).Replace('\', '/')
      if ($skipped.Contains($relative)) { throw "index may hide tracked edits: $relative is on disk in a left-out folder" }
    }
  }
}
function Assert-SparseProfileChangeSafe($repo, $excluded, $patterns) {
  $wanted = @(Get-CheckoutExclusionsFromPatterns $patterns)
  if ((@($patterns) -join "`n") -cne ((Code-CheckoutPatterns $wanted) -join "`n")) { throw 'sparse checkout profile differs and the new one is not runner-managed' }
  foreach ($dir in @($wanted | Where-Object { @($excluded) -notcontains $_ })) {
    $full = Join-Path $repo $dir
    if (-not (Test-Path -LiteralPath $full)) { continue }
    $item = Get-Item -LiteralPath $full -Force
    if ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "sparse checkout profile differs and $dir is not a plain folder" }
    $tracked = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    foreach ($path in @(Read-CleanupGit @('-C',$repo,'-c','core.quotePath=false','ls-files','--',"$dir/"))) { $null = $tracked.Add($path) }
    if ($gitExit -ne 0) { throw "sparse checkout profile differs and the tracked files in $dir were not verified" }
    foreach ($entry in [IO.Directory]::EnumerateFileSystemEntries($full, '*', [IO.SearchOption]::AllDirectories)) {
      $relative = $entry.Substring($repo.TrimEnd('\','/').Length + 1).Replace('\', '/')
      $info = Get-Item -LiteralPath $entry -Force
      if ($info.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "sparse checkout profile differs and $relative is a link" }
      if ($info -is [IO.DirectoryInfo]) { continue }
      if (-not (Test-CheckoutExclusion $relative @($dir))) { continue }
      if (-not $tracked.Contains($relative)) { throw "sparse checkout profile differs and $relative is not tracked, so leaving $dir out could lose it" }
    }
  }
}
function Set-RunnerSparseProfile($repo, $patterns) {
  # Applies a profile Assert-SparseProfileChangeSafe accepted, then proves the checkout carries it.
  if (-not @($patterns).Count) {
    Must-Git @('-C',$repo,'sparse-checkout','disable')
  } else {
    # --worktree: git sparse-checkout disable (an agent can run it) writes these to config.worktree, which wins over
    # .git/config; without that extension --worktree is plain --local.
    Must-Git @('-C',$repo,'config','--worktree','core.sparseCheckout','true')
    Must-Git @('-C',$repo,'config','--worktree','core.sparseCheckoutCone','false')
    $null = [IO.Directory]::CreateDirectory((Join-Path $repo '.git/info'))
    Put (Join-Path $repo '.git/info/sparse-checkout') ((@($patterns) -join "`n") + "`n")
    Must-Git @('-C',$repo,'sparse-checkout','reapply')
  }
  $now = @(Get-ManagedSparseExclusions $repo)
  if (((Code-CheckoutPatterns $now) -join "`n") -cne (@($patterns) -join "`n")) { throw 'sparse checkout profile change did not apply; checkout kept as is' }
}
function Get-DeliverySparseChanges($repo, $excluded) {
  # Read actual paths, not quoted status output or collapsed untracked directories.
  $encoding = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = $utf8
    $status = @(Read-CleanupGit (@('-C',$repo,'status','--porcelain=v1','-z','--no-renames','--untracked-files=all','--') +
      @($excluded | ForEach-Object { ":(literal)$_/" })))
    if ($gitExit -ne 0) { throw 'could not check for work in sparse checkout exclusions' }
  } finally { [Console]::OutputEncoding = $encoding }
  foreach ($line in (($status -join '') -split "`0")) {
    if ($line -and (Test-CheckoutExclusion $line.Substring(3) $excluded)) { $line.Substring(3) }
  }
}
function Expand-DeliverySparseProfile($repo) {
  $prep = Read (Join-Path $out 'prepare.json') | ConvertFrom-Json
  if (-not $prep.sparsePatterns -or $prep.repo -ne $repo) { return }
  $excluded = @(Get-ManagedSparseExclusions $repo)
  $normal = @(Code-CheckoutPatterns $excluded) -join "`n"
  if (-not $normal -or $normal -cne ($prep.sparsePatterns -join "`n")) { return }
  $paths = @(Get-DeliverySparseChanges $repo $excluded)
  if (-not $paths.Count) { return }
  # Non-cone patterns are ordered. Include only the changed paths, even in very large excluded folders.
  $extra = @($paths | ForEach-Object { '/' + ($_ -creplace '([\\*?\[\] ])', '\$1') })
  $wide = (@($normal) + $extra) -join "`n"
  Put (Join-Path $out "sparse-delivery-$($prep.run).json") (@{ normal = $normal; wide = $wide } | ConvertTo-Json)
  Put (Join-Path $repo '.git/info/sparse-checkout') "$wide`n"
  Must-Git @('-C',$repo,'sparse-checkout','reapply')
  foreach ($path in $paths) { Log "widened checkout for $path" }
}
function Restore-DeliverySparseProfile($repo, $run) {
  if ($run -cnotmatch '\A[0-9a-f]{32}\z') { return }
  $receipt = Read (Join-Path $out "sparse-delivery-$run.json")
  if (-not $receipt) { return }
  $profile = $receipt | ConvertFrom-Json
  $file = Join-Path $repo '.git/info/sparse-checkout'
  if ((Read $file) -cne $profile.wide) { return }
  $excluded = @(Get-CheckoutExclusionsFromPatterns ($profile.normal -split "`n"))
  if (@(Get-DeliverySparseChanges $repo $excluded).Count) {
    # Leave pending work visible for failed-run recovery. Restore after recovery saves that work.
    Log 'sparse checkout still widened for undelivered work; files kept'
    return
  }
  Set-RunnerSparseProfile $repo ($profile.normal -split "`n")
  Log 'restored normal sparse checkout profile'
}
function Get-RepoCleanupState($repo, $mirror, $patterns = @(), $allowWork = $false, $forRemoval = $false) {
  if ((Get-Item -LiteralPath $repo -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'checkout is a linked path' }
  $gitDir = Join-Path $repo '.git'
  if (-not (Test-Path -LiteralPath $gitDir -PathType Container)) { throw 'not a standalone checkout' }
  Assert-PlainDirectory (Get-Item -LiteralPath $gitDir -Force)
  Assert-NoGitLocalState $repo
  Assert-NoLiveWorktree $repo
  $top = @(Read-CleanupGit @('-C',$repo,'rev-parse','--show-toplevel'))
  if ($gitExit -ne 0) { throw "checkout root not verified (Git exit ${gitExit}: $(($gitStderr + $top) | Select-Object -First 1))" }
  if ([IO.Path]::GetFullPath($top[0]) -ne [IO.Path]::GetFullPath($repo)) { throw 'checkout root not verified' }
  # Removal accepts any runner-managed profile (issue 1186); any other sparse checkout is kept.
  # Issue 1739: the profile is per issue (a Brief or Deliver to line can opt a folder back in), and an agent can turn
  # sparse off, so refusing every change kept a ~28 GB copy per run on lane D. A runner-managed (or full) checkout now
  # takes the new profile in place when that cannot lose a byte: a folder it newly leaves out must hold only tracked
  # files (clean, checked by the status below), never an untracked or ignored one. Anything else is still kept.
  $excluded = @(Get-ManagedSparseExclusions $repo)
  $profileChange = $false
  if (-not $forRemoval -and ((@($patterns) -join "`n") -cne ((Code-CheckoutPatterns $excluded) -join "`n"))) {
    Assert-SparseProfileChangeSafe $repo $excluded $patterns
    $profileChange = $true
  }
  $shallow = @(Read-CleanupGit @('-C',$repo,'rev-parse','--is-shallow-repository'))
  # Reuse needs full history. Removal only needs every local commit in the mirror, checked below, so a shallow helper
  # clone qualifies (issue 1180 run 8).
  if ($gitExit -ne 0 -or ($shallow[0] -ne 'false' -and -not ($forRemoval -and $shallow[0] -eq 'true'))) { throw 'complete local history not verified' }
  $flags = @(Read-CleanupGit @('-C',$repo,'-c','core.quotePath=false','ls-files','-v'))
  if ($gitExit -ne 0) { throw 'index flags not verified' }
  Assert-NoHiddenSparseEdits $repo $excluded $flags
  $status = @(Get-RepoCleanupStatus $repo)
  $script:cleanupSuperseded = @()
  $caches = @(Reuse-Caches $repo $status $allowWork $forRemoval)
  $superseded = @($script:cleanupSuperseded)
  $local = @(Read-CleanupGit @('-C',$repo,'rev-list','--parents','--all','--reflog','HEAD'))
  if ($gitExit -ne 0 -or -not $local.Count) { throw 'local history not verified' }
  # A janitor dry run reuses the mirror's commit list within the run (issue 1396: a dry run over every job checkout took hours),
  # but only while the mirror's refs are exactly as they were when it was read: a fetch or prune in between (the relay
  # sweep's child, another runner) moves or drops refs, and then the list is read again (Artoo on PR 1592).
  $refSnapshot = $null
  if ($script:cacheMirrorCommits) {
    $refLines = @(Read-CleanupGit @('--git-dir',$mirror,'for-each-ref','--format=%(objectname) %(refname)'))
    if ($gitExit -ne 0) { throw 'mirror refs not verified' }
    # HEAD too: rev-list --all walks it, and a detached mirror HEAD can be the only thing holding a commit.
    $mirrorHead = @(Read-CleanupGit @('--git-dir',$mirror,'rev-parse','--verify','-q','HEAD'))
    $refSnapshot = ($refLines -join "`n") + "`nHEAD " + ($mirrorHead -join ' ')
  }
  if ($refSnapshot -and $script:mirrorCommitCache -and $script:mirrorCommitCache.Mirror -eq $mirror -and
      $script:mirrorCommitCache.Refs -ceq $refSnapshot) {
    $pushed = $script:mirrorCommitCache.Set
  } else {
    $remote = @(Read-CleanupGit @('--git-dir',$mirror,'rev-list','--all'))
    if ($gitExit -ne 0 -or -not $remote.Count) { throw 'fetched history not verified' }
    $pushed = New-Object 'Collections.Generic.HashSet[string]'
    foreach ($id in $remote) { $null = $pushed.Add($id) }
    if ($refSnapshot) { $script:mirrorCommitCache = @{ Mirror = $mirror; Refs = $refSnapshot; Set = $pushed } }
  }
  $onlyLocal = foreach ($line in $local) {
    $id = ($line -split ' ', 2)[0]
    if ($pushed.Contains($id)) { continue }
    if (-not $allowWork) { throw "local history not in fetched mirror: $id" }
    $line
  }
  return [pscustomobject]@{ Caches = $caches; Status = $status; Local = @($onlyLocal); MirrorCommits = $pushed; Superseded = $superseded; ProfileChange = $profileChange }
}
function Get-RebuildableRepoFiles($repo, $mirror, $patterns = @()) {
  $state = Get-RepoCleanupState $repo $mirror $patterns
  $script:reuseProfileChange = [bool]$state.ProfileChange
  return $state.Caches
}
function Can-ReuseRepo($repo, $mirror, $patterns) {
  $script:reuseProfileChange = $false
  if (-not (Test-Path -LiteralPath $repo)) { return $false }
  try {
    $caches = @(Get-RebuildableRepoFiles $repo $mirror $patterns)
    # Keep the whole checkout when an ignored file obstructs the incoming tree.
    $paths = @(Read-CleanupGit @('--git-dir',$mirror,'-c','core.quotePath=false','ls-tree','-r','--name-only','refs/heads/main'))
    if ($gitExit -ne 0) { throw 'incoming paths not verified' }
    $files = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $dirs = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in $paths) {
      $null = $files.Add($path); $parent = $path
      while ($parent.Contains('/')) { $parent = $parent.Substring(0, $parent.LastIndexOf('/')); $null = $dirs.Add($parent) }
    }
    foreach ($cache in $caches) {
      $path = $cache.TrimEnd('/')
      if ($dirs.Contains($path)) { throw "cache would obstruct incoming directory: $cache" }
      while ($path) {
        if ($files.Contains($path)) { throw "cache would be overwritten by incoming file: $cache" }
        if (-not $path.Contains('/')) { break }; $path = $path.Substring(0, $path.LastIndexOf('/'))
      }
    }
    return $true
  } catch { Log "checkout needs keeping: $($_.Exception.Message)"; return $false }
}
function Repo-Mirror($lane = '') {
  if ($test) { return $env:PC_TEST_MIRROR }
  $name = switch ($lane) {
    'board_e' { 'repo-mirror-e.git' }
    'board_f' { 'repo-mirror-f.git' }
    'board_g' { 'repo-mirror-g.git' }
    'board_h' { 'repo-mirror-h.git' }
    'board_i' { 'repo-mirror-i.git' }
    'board_j' { 'repo-mirror-j.git' }
    'board_k' { 'repo-mirror-k.git' }
    'board_l' { 'repo-mirror-l.git' }
    default { 'repo-mirror.git' }
  }
  Join-Path (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test') $name
}
function Cleanup-Paused($pcRoot = '') {
  if (-not $pcRoot) {
    if (-not $env:USERPROFILE) { return $false }
    $pcRoot = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
  }
  $flag = Join-Path $pcRoot 'gpu_go.txt'
  if (-not (Test-Path -LiteralPath $flag)) { return $false }
  return (Get-Content -LiteralPath $flag -TotalCount 1) -match '^GPU not cleared: paused by the Board\b'
}
function Update-PcDiskAlert($pcRoot, $free, $floor, [string[]]$reasons = @(), [switch]$Fallback) {
  $board = Join-Path $pcRoot 'board'
  $path = Join-Path $board 'ALERT_disk.txt'
  $pending = $null
  try {
    Assert-PlainDirectory (Get-Item -LiteralPath $board -Force)
    $alertLock = Open-CleanupLock (Join-Path $board 'ALERT_disk.lock')
    $existing = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($existing -and ($existing -isnot [IO.FileInfo] -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
      throw 'disk alert is not a plain file'
    }
    # Do not clear an alert on a stale reading from before another lane started a cleanup.
    if (-not $test) { $free = (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($pcRoot))).AvailableFreeSpace }
    if ($free -ge $floor * 1GB) {
      if ($existing) { [IO.File]::Delete($path) }
      return
    }
    if ($Fallback -and $existing) { return }
    $line = 'ALERT_disk: {0:N1} GB free, below the {1} GB floor. See board/ALERT_disk.txt.' -f ($free / 1GB), $floor
    $pending = Join-Path $board ("ALERT_disk." + [guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::WriteAllLines($pending, [string[]]@($line; [DateTime]::UtcNow.ToString('o'); $reasons), $utf8)
    if ($existing) { [IO.File]::Replace($pending, $path, [NullString]::Value) } else { [IO.File]::Move($pending, $path) }
    Log $line
  } catch { Log "disk alert could not be updated: $($_.Exception.Message)" }
  finally {
    if ($pending -and [IO.File]::Exists($pending)) {
      try { [IO.File]::Delete($pending) } catch { Log 'could not remove the disk alert staging file' }
    }
    if ($alertLock) { $alertLock.Dispose() }
  }
}
function Invoke-RunnerDiskJanitor($pcRoot, [switch]$Background) {
  $janitorScript = Join-Path $PSScriptRoot 'janitor.ps1'
  try {
    $live = Join-Path $pcRoot 'tools_live'
    $pointer = Get-Item -LiteralPath (Join-Path $live 'current.txt') -Force
    Assert-PlainDirectory $pointer.Directory
    if ($pointer -isnot [IO.FileInfo] -or ($pointer.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'current.txt is not a plain file' }
    $version = [IO.File]::ReadAllText($pointer.FullName).Trim()
    if ($version -cnotmatch '\A[0-9a-f]{12}\z') { throw 'current.txt does not name a tools version' }
    $scriptFile = Get-Item -LiteralPath (Join-Path $live "$version/pc/janitor.ps1") -Force
    Assert-PlainDirectory $scriptFile.Directory
    if ($scriptFile -isnot [IO.FileInfo] -or ($scriptFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'janitor.ps1 is not a plain file' }
    $janitorScript = $scriptFile.FullName
  } catch { Log "WARNING: tools_live janitor unavailable ($($_.Exception.Message)); using lane copy $janitorScript" }
  try {
    if ($Background) {
      # PR 2551: above the floor, the cleanup never holds the job's startup path.
      $psExe = (Get-Process -Id $PID).Path
      $options = @{ WorkingDirectory = $PSHOME }
      if ([Environment]::OSVersion.Platform -eq 'Win32NT') { $options.WindowStyle = 'Hidden' }
      Start-Process @options -FilePath $psExe -ArgumentList @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Quote $janitorScript),'--low-space')
    } else {
      & $janitorScript --low-space | Out-Host
      if ($LASTEXITCODE) { Log "janitor exited with code $LASTEXITCODE" }
    }
  } catch { Log "janitor could not start: $($_.Exception.Message)" }
}
function Get-PcJanitorWatchGate($settings) {
  return [long]($settings.Floor + (Get-PcGpuFacts).warmSlotGiB) * 1GB
}
function Test-PlainResumeFile($path) {
  # For the small files the janitor keeps in the PC folder. Missing is fine; anything else than a plain file (a link, a
  # folder) is refused (review of PR 1592).
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $true }
  return ($item -is [IO.FileInfo]) -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}
function Get-JanitorBackoff($path, $now, $free, $deep, $low) {
  # The janitor and the watcher's minute check both ask here, so the watcher never starts a run that would only rest.
  # Issue 4359: an hourly sweep walks every folder even when there is nothing left to free. After a full sweep that freed
  # under 100 MB the hourly runs rest for six hours. '' means run: the rest is over, the disk is low or lost over 20 GB since
  # then, or this run also takes the deep scan and that sweep did not. On a low disk the record is not even opened, and one
  # this cannot read (held by another program, damaged, not a plain file) never delays or stops a run.
  if ($free -lt $low) { return '' }
  try {
    if (-not (Test-PlainResumeFile $path) -or -not [IO.File]::Exists($path)) { return '' }
    $record = [IO.File]::ReadAllText($path).Trim()
  } catch {
    Log "sweep rest ignored: $path could not be read ($($_.Exception.Message))"
    return ''
  }
  if ($record -notmatch '\A([0-9]{1,18}) ([0-9]{1,18}) ([0-9]{1,18}) (light|deep)\z') { return '' }
  $at = [long]$Matches[1]; $freed = [long]$Matches[2]; $then = [long]$Matches[3]; $kind = $Matches[4]
  $until = $at + [TimeSpan]::FromHours(6).Ticks
  if ($at -gt $now.Ticks -or $now.Ticks -ge $until -or ($deep -and $kind -cne 'deep') -or $then - $free -gt 20GB) { return '' }
  return ('the last full sweep freed {0:N1} MB, so the next hourly one is due {1:HH:mm} UTC unless space drops' -f ($freed / 1MB), [DateTime]::new($until))
}
function Invoke-WatcherDiskJanitor($pcRoot) {
  $drive = [IO.DriveInfo]::new([IO.Path]::GetPathRoot($pcRoot))
  $settings = Get-PcDiskSettings (Join-Path $pcRoot 'work217/runner_settings.txt')
  $free = Read-PcFreeBytes $drive
  $gate = Get-PcJanitorWatchGate $settings
  $start = [math]::Max($gate, [long]$settings.Watch * 1GB)
  if ($free -ge $start -or $free -ge ($settings.Target * 1GB) -or (Cleanup-Paused $pcRoot)) { return }
  # A held lock means a pass is already doing the work. The janitor itself takes the lock and admits the run.
  $cooldown = if ($free -lt $gate) { 10 } else { 60 }
  $now = [DateTime]::UtcNow
  if ($test -and $env:PC_TEST_JANITOR_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_JANITOR_NOW).UtcDateTime }
  $probe = $null
  try {
    $probe = Open-CleanupLock (Join-Path $pcRoot 'janitor.lock') $true
    if ($probe) {
      $reader = [IO.StreamReader]::new($probe, $utf8, $false, 1024, $true)
      try { $line = $reader.ReadLine() } finally { $reader.Dispose() }
      if ($line -match '^([0-9]{1,19}) \d{8}$' -and [long]$Matches[1] -gt $now.AddMinutes(-$cooldown).Ticks) { return }
    }
  } catch [IO.IOException] { return }
  finally { if ($probe) { $probe.Dispose() } }
  if (Get-JanitorBackoff (Join-Path $pcRoot 'janitor_backoff.txt') $now $free $true $gate) { return }
  Invoke-RunnerDiskJanitor $pcRoot -Background
}
function Wait-PcDiskFloor($pcRoot, $drive, $free, $floor) {
  if ($free -ge $floor * 1GB) { return $free }
  $clock = [Diagnostics.Stopwatch]::StartNew()
  Log "drive $($drive.Name.TrimEnd('\')) is below the $floor GB floor; running blocking cleanup"
  while ($free -lt $floor * 1GB) {
    if ($clock.Elapsed.TotalHours -ge 8) { throw 'disk space wait expired after 8 hours; checkout not started' }
    Invoke-RunnerDiskJanitor $pcRoot
    $free = Read-PcFreeBytes $drive
    if ($free -ge $floor * 1GB) { break }
    Update-PcDiskAlert $pcRoot $free $floor @('Cleanup did not restore space. Check the queue log for a lock, pause, GPU deferral or janitor error.') -Fallback
    Log 'waiting for disk space; rechecking in 10 minutes'
    if (-not $script:spaceSequence) { Wait-RunnerTiming 'disk space' 600000 }
    elseif ($script:spaceRead -ge $script:spaceSequence.Count) { throw 'fixture disk never recovered' }
    $free = Read-PcFreeBytes $drive
  }
  Update-PcDiskAlert $pcRoot $free $floor
  Log 'disk space recovered; starting the waiting job'
  return $free
}
function Wait-PcDiskBeforeCheckout($pcRoot, $settings) {
  $limits = Get-PcDiskSettings $settings
  $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($pcRoot))
  # Leave both locks available to the janitor while the launcher waits. The batch reuses a fresh reading.
  $free = Wait-PcDiskFloor $pcRoot $drive (Read-PcFreeBytes $drive) $limits.Floor
  return "$($drive.Name)|$free|$([DateTime]::UtcNow.Ticks)"
}
function Assert-PlainDirectory($directory) {
  for ($dir = $directory; $dir; $dir = $dir.Parent) {
    if ($dir -isnot [IO.DirectoryInfo] -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "directory is missing or linked: $($dir.FullName)"
    }
  }
}
function Open-JobTiming($issueFolder) {
  # Call only after taking the lane/slot lock. Never follow a link into someone else's output.
  try {
    Assert-PlainDirectory (Get-Item -LiteralPath (Split-Path -Parent $issueFolder) -Force)
    $root = [IO.Directory]::CreateDirectory($issueFolder)
    Assert-PlainDirectory $root
    $dir = $root.CreateSubdirectory("timing-$([guid]::NewGuid().ToString('N'))")
    $env:PC_RUN_TIMING_FILE = Join-Path $dir.FullName 'timing.jsonl'
    [IO.File]::WriteAllText($env:PC_RUN_TIMING_FILE, ($script:pendingRunnerTimings -join ''), $utf8)
    $script:pendingRunnerTimings = $null
    return $dir
  } catch {
    $env:PC_RUN_TIMING_FILE = ''
    $script:pendingRunnerTimings = $null
    Write-Warning 'could not open the job timing file'
  }
}
function Complete-JobTiming($dir, $span, $resultDir, $scope) {
  if (-not $dir) { return }
  $result = $null
  try {
    if ($resultDir) {
      Assert-PlainDirectory (Get-Item -LiteralPath $resultDir)
      $state = Get-Item -LiteralPath (Join-Path $resultDir 'status.json') -Force
      if ($state -is [IO.FileInfo] -and -not ($state.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $s = (Read $state.FullName) | ConvertFrom-Json
        if ($s.timing_id -ceq $dir.Name) { $result = Get-Item -LiteralPath (Join-Path $resultDir 'result.txt') -Force }
      }
    }
  } catch { Write-Warning 'could not find the current job timing summary folder' }
  if (-not $result -and $scope -eq 'live') { $scope = 'refused' }
  Stop-RunnerTiming $span $scope
  # Do not count or recursively time the publication of the finished record itself.
  $file = $env:PC_RUN_TIMING_FILE
  $env:PC_RUN_TIMING_FILE = ''
  try {
    $line = & node.exe (Join-Path $PSScriptRoot 'runner_timing_report.js') --job $file
    if ($LASTEXITCODE -ne 0) { throw 'timing report failed' }
  } catch { Write-Warning 'could not render the job timing summary'; return }
  Write-Host $line
  try {
    if ($result -is [IO.FileInfo] -and -not ($result.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      [IO.File]::AppendAllText($result.FullName, "$line`r`n")
    }
  } catch { Write-Warning 'could not save the job timing summary' }
  # The private relay gets only the timing file, never the agent logs or status.
  if ($scope -ne 'live') { return }
  try {
    & (Join-Path $PSScriptRoot 'tmo.bat') 60 powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'relay_push.ps1') board_logs $dir.FullName timing |
      ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { Write-Warning 'timing upload failed; timing file kept on the PC' }
  } catch { Write-Warning 'timing upload failed; timing file kept on the PC' }
}
function Get-QueueRoot($queue) {
  $root = Get-Item -LiteralPath $queue -Force
  Assert-PlainDirectory $root
  if ($root.Name -notin @('queue', 'queue_b')) { throw 'queue operation requires queue or queue_b' }
  foreach ($name in @('running','done','failed','logs')) {
    Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $root.FullName $name) -Force)
  }
  return $root.FullName
}
function Set-WatcherOwner($root, [switch]$Release) {
  $guard = Join-Path $root 'watcher.guard'
  $record = Join-Path $root 'watcher.owner.json'
  $legacy = Join-Path $root 'watcher.lock'
  foreach ($p in @($guard, $record, $legacy)) {
    $entry = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    if ($entry -and ($entry -isnot [IO.FileInfo] -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
      throw "watcher record is not a plain file: $p"
    }
  }
  $callerId = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID" -ErrorAction Stop).ParentProcessId
  $caller = Get-Process -Id $callerId -ErrorAction Stop
  try { $identity = @{ pid = $caller.Id; start = [string]$caller.StartTime.ToFileTimeUtc() } }
  finally { $caller.Dispose() }
  # Only this short registration takes a handle. No shell or job inherits it.
  $stream = [IO.File]::Open($guard, 'OpenOrCreate', 'ReadWrite', 'None')
  $legacyStream = $null
  try {
    $prior = Get-QueueState $record
    $same = $prior -and $prior.pid -eq $identity.pid -and $prior.start -eq $identity.start
    if ($Release) {
      if ($same) { Save-State @{} $record -NoBackup }
      return
    }
    if ($prior.pid -and (Test-QueueWorker @{ status = 'running'; worker = $prior })) { throw 'another watcher is already running' }
    $legacyHeld = $false
    try { $legacyStream = [IO.File]::Open($legacy, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      if (($_.Exception.HResult -band 0xffff) -notin @(32, 33)) { throw }
      $legacyHeld = $true
    }
    if ($legacyHeld) {
      $bat = if ((Split-Path -Leaf $root) -eq 'queue_b') { 'watcher_b.bat' } else { 'watcher.bat' }
      $name = [regex]::Escape($bat)
      $full = [regex]::Escape((Join-Path (Split-Path -Parent $root) $bat))
      $watchers = Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction Stop | Where-Object {
        $_.ProcessId -ne $callerId -and $_.ThreadCount -gt 0 -and
        $_.CommandLine -match ('(?:^|["\s])(?:' + $full + '|(?:\.\\)?' + $name + ')(?=["\s]|$)')
      }
      if ($watchers) { throw "another $bat is already running" }
    }
    Save-State $identity $record -NoBackup
    if ($legacyHeld -or $prior.pid) {
      $message = "[$([DateTime]::UtcNow.ToString('o'))] took over stale watcher lock: $root"
      [IO.File]::AppendAllText((Join-Path $root 'logs/watcher.log'), $message + [Environment]::NewLine)
      Write-Host $message
    }
  } finally { if ($legacyStream) { $legacyStream.Dispose() }; $stream.Dispose() }
}
function Test-RootWatcher($root) {
  if ((Split-Path -Leaf $root) -ne 'queue') { throw 'expected the root watcher queue' }
  $record = Join-Path $root 'watcher.owner.json'
  if (Test-Path -LiteralPath $record) {
    return Test-QueueWorker @{ status = 'running'; worker = (Get-QueueState $record) }
  }
  # An older root watcher has no owner record. Its exclusive handle is its lock.
  $legacy = Join-Path $root 'watcher.lock'
  if (-not (Test-Path -LiteralPath $legacy -PathType Leaf)) { return $false }
  try { $stream = [IO.File]::Open($legacy, 'Open', 'ReadWrite', 'None'); $stream.Dispose(); return $false }
  catch [IO.IOException] {
    if (($_.Exception.HResult -band 0xffff) -in @(32, 33)) { return $true }
    throw
  }
}
function Get-QueueJob($path) {
  $item = Get-Item -LiteralPath $path -Force
  if ($item -isnot [IO.FileInfo] -or $item.Extension -ne '.bat' -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "queue job is not a plain batch file: $path"
  }
  return $item
}
function Read-QueueText($path) {
  # A detached worker can file its verdict while the watcher inspects the queue.
  # Reading must not pin the batch or the status file against a move or replace.
  try { $stream = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete') }
  catch [IO.FileNotFoundException] { return }
  try {
    $reader = [IO.StreamReader]::new($stream)
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
  } finally { $stream.Dispose() }
}
function Get-QueueState($path) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "queue status is not a plain file: $path"
  }
  $content = Read-QueueText $path
  if ($content) { $content | ConvertFrom-Json }
}
function Open-QueueLog($root, $name, [IO.FileShare]$share = 'None') {
  $path = Join-Path $root "logs/$name.log"
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "queue log is not a plain file: $path"
  }
  return [IO.File]::Open($path, 'OpenOrCreate', 'Write', $share)
}
function Get-QueueParkIntentPath($root, $name) {
  return Join-Path $root "logs/$name.park-intent.json"
}
function Get-QueueParkIntent($root, $name) {
  $path = Get-QueueParkIntentPath $root $name
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $null }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "queue park intent is not a plain file: $path"
  }
  $content = Read-QueueText $path
  if (-not $content -or -not $content.Trim()) { return $null }
  try { return ($content | ConvertFrom-Json) }
  catch { return $null }
}
function Remove-QueueParkIntent($root, $name) {
  $path = Get-QueueParkIntentPath $root $name
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "queue park intent is not a plain file: $path"
  }
  try { [IO.File]::Delete($path) }
  catch [IO.FileNotFoundException] { }
}
function Test-QueueParkIntentMatch($intent, $name, $prior) {
  if (-not $intent -or -not $prior) { return $false }
  if ($prior.status -cne 'running' -or -not $prior.worker) { return $false }
  if ([string]$intent.job -ine [string]$name) { return $false }
  if ($null -eq $intent.attempt -or [string]$intent.attempt -cnotmatch '\A[1-9][0-9]*\z') { return $false }
  if ($null -eq $prior.attempt -or [string]$prior.attempt -cnotmatch '\A[1-9][0-9]*\z') { return $false }
  if ([int]$intent.attempt -ne [int]$prior.attempt) { return $false }
  if (-not $intent.worker -or
      [string]$intent.worker.pid -cnotmatch '\A[1-9][0-9]*\z' -or
      [string]$intent.worker.start -cnotmatch '\A[0-9]{15,20}\z') { return $false }
  if ([string]$prior.worker.pid -cnotmatch '\A[1-9][0-9]*\z' -or
      [string]$prior.worker.start -cnotmatch '\A[0-9]{15,20}\z') { return $false }
  return ([int]$intent.worker.pid -eq [int]$prior.worker.pid) -and
    ([string]$intent.worker.start -ceq [string]$prior.worker.start)
}
function Ensure-QueueParkedDirectory($root) {
  $parkedDir = Join-Path $root 'parked'
  $existing = Get-Item -LiteralPath $parkedDir -Force -ErrorAction SilentlyContinue
  if ($existing) {
    Assert-PlainDirectory $existing
    return $existing.FullName
  }
  $created = [IO.Directory]::CreateDirectory($parkedDir)
  Assert-PlainDirectory (Get-Item -LiteralPath $created.FullName -Force)
  return $created.FullName
}
function Start-QueueJob($root, $name, $workerPid) {
  $job = Get-QueueJob (Join-Path $root $name)
  $record = Join-Path $root "logs/$name.status.json"
  $prior = Get-QueueState $record
  if ($prior -and $prior.status -ceq 'parked') {
    throw "queue job '$name' is parked; resume it explicitly before starting"
  }
  $attempt = if ($prior.status -eq 'queued') { 1 + [int]$prior.attempt } else { 1 }
  $state = @{ status = 'running'; attempt = $attempt; failure_kind = ''; exit = $null }
  if ($workerPid) {
    $worker = Get-Process -Id ([int]$workerPid) -ErrorAction Stop
    try { $state.worker = @{ pid = $worker.Id; start = [string]$worker.StartTime.ToFileTimeUtc() } }
    finally { $worker.Dispose() }
  }
  $stream = Open-QueueLog $root $name
  try {
    Remove-QueueParkIntent $root $name
    [IO.File]::Move($job.FullName, (Join-Path $root "running/$name"))
    Save-State $state $record -NoBackup
  } finally { $stream.Dispose() }
}
function Complete-QueueJob($root, $job, $stream, $code, $kind) {
  $name = $job.Name
  $record = Join-Path $root "logs/$name.status.json"
  $prior = Get-QueueState $record
  $attempt = if ($prior.status -eq 'running') { [int]$prior.attempt }
    elseif ($prior.status -eq 'queued' -and $prior.target -eq 'moved') { 1 + [int]$prior.attempt }
    else { 1 }
  $parkIntent = Get-QueueParkIntent $root $name
  $parkedByIntent = Test-QueueParkIntentMatch $parkIntent $name $prior
  $toolRequeue = (-not $parkedByIntent) -and ($kind -eq 'gpu_tools_requeue')
  $deferred = (-not $parkedByIntent) -and ($toolRequeue -or $kind -eq 'gpu_launch_deferred')
  if ($parkedByIntent) {
    if ($prior.status -cne 'running' -or $attempt -lt 1) { throw 'queue park requires a running claim' }
    $attempt--
  } elseif ($deferred) {
    # The claim charged an attempt, but clearance changed before the batch spawned.
    if ($prior.status -ne 'running' -or $attempt -lt 1) { throw 'queue deferral requires a running claim' }
    $attempt--
  }
  # A restart between saving the verdict and moving the file completes that move, without running it twice.
  if ($kind -eq 'reboot_orphan' -and $prior.status -in @('queued','done','failed','parked') -and $prior.target -and
      $prior.target -ne 'moved') {
    $state = $prior
    $base = [regex]::Escape($job.BaseName)
    if ($state.target -notmatch "\A(?:done/|failed/|parked/)?${base}(?:\.(?:interrupted|parked)-[a-f0-9]{32})?\.bat\z") { throw 'invalid saved queue destination' }
    if ($state.status -eq 'parked') { $null = Ensure-QueueParkedDirectory $root }
  } elseif ($parkedByIntent) {
    $null = Ensure-QueueParkedDirectory $root
    $target = "parked/$name"
    if ((Test-Path -LiteralPath (Join-Path $root $target))) {
      $target = "parked/$($job.BaseName).parked-$([guid]::NewGuid().ToString('N')).bat"
    }
    $parkedAt = [DateTime]::UtcNow.ToString('o')
    $reason = if ($parkIntent.reason) { [string]$parkIntent.reason } else { 'parked by stop_run' }
    $state = [pscustomobject]@{
      status = 'parked'
      attempt = $attempt
      failure_kind = ''
      exit = 0
      target = $target
      reason = $reason
      parked = $true
      parked_at = $parkedAt
    }
    Save-State $state $record -NoBackup
  } else {
    $destination = if ($deferred) { 'queued' }
      elseif ($code -eq 0) { 'done' }
      elseif ((Test-RetryKind $kind) -and $attempt -lt 3 -and -not (Test-Path -LiteralPath (Join-Path $root $name))) { 'queued' }
      else { 'failed' }
    $target = if ($destination -eq 'queued') { $name } else { "$destination/$name" }
    if ($destination -ne 'queued' -and ((Test-Path -LiteralPath (Join-Path $root $target)) -or
        ($kind -eq 'reboot_orphan' -and (Test-Path -LiteralPath (Join-Path $root $name))))) {
      $target = "$destination/$($job.BaseName).interrupted-$([guid]::NewGuid().ToString('N')).bat"
    }
    $state = [pscustomobject]@{ status = $destination; attempt = $attempt; failure_kind = $kind; exit = $code; target = $target }
    if ($toolRequeue) {
      $state.failure_kind = ''; $state.exit = 0
      $state | Add-Member -NotePropertyName reason -NotePropertyValue 'requeued on current tools'
    }
    Save-State $state $record -NoBackup
  }
  if ($state.status -eq 'queued' -and (Test-Path -LiteralPath (Join-Path $root $state.target))) {
    $state.status = 'failed'
    $state.target = "failed/$($job.BaseName).interrupted-$([guid]::NewGuid().ToString('N')).bat"
    Save-State $state $record -NoBackup
  }
  $parkedRecord = $null
  $parkedState = $null
  $parkedLeaf = $null
  if ($state.status -eq 'parked') {
    $null = Ensure-QueueParkedDirectory $root
    if ((Test-Path -LiteralPath (Join-Path $root $state.target))) {
      $state.target = "parked/$($job.BaseName).parked-$([guid]::NewGuid().ToString('N')).bat"
      Save-State $state $record -NoBackup
    }
    $parkedLeaf = [IO.Path]::GetFileName($state.target)
    if ($parkedLeaf -ine $name) {
      $state | Add-Member -NotePropertyName parked_as -NotePropertyValue $parkedLeaf -Force
      Save-State $state $record -NoBackup
      $parkedRecord = Join-Path $root "logs/$parkedLeaf.status.json"
      $parkedRecItem = Get-Item -LiteralPath $parkedRecord -Force -ErrorAction SilentlyContinue
      if ($parkedRecItem -and ($parkedRecItem -isnot [IO.FileInfo] -or ($parkedRecItem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "queue status is not a plain file: $parkedRecord"
      }
      $parkedReason = if ($state.PSObject.Properties['reason'] -and $state.reason) { [string]$state.reason } else { 'parked by stop_run' }
      $parkedAt = if ($state.PSObject.Properties['parked_at'] -and $state.parked_at) { [string]$state.parked_at } else { [DateTime]::UtcNow.ToString('o') }
      $parkedState = [pscustomobject]@{
        status = 'parked'
        attempt = [int]$state.attempt
        failure_kind = ''
        exit = 0
        target = $state.target
        reason = $parkedReason
        parked = $true
        parked_at = $parkedAt
        original_job = $name
      }
      Save-State $parkedState $parkedRecord -NoBackup
    }
  }
  [IO.File]::Move($job.FullName, (Join-Path $root $state.target))
  $prefix = if ($state.status -eq 'parked') {
      if ($kind -eq 'reboot_orphan') { 'parked by stop_run (recovered after interrupted stop)' }
      else { 'parked by stop_run (consumed park intent)' }
    }
    elseif ($state.reason -eq 'requeued on current tools') { $state.reason }
    elseif ($state.failure_kind -eq 'gpu_launch_deferred') { 'deferred before launch: GPU clearance changed' }
    elseif ($kind -eq 'reboot_orphan') { 'interrupted: no live job process' }
    else { "finished, exit $code" }
  $line = "[$([DateTime]::Now.ToString('s'))] $prefix; moved running/$name to $($state.target)"
  if ($state.status -eq 'parked') { $line += " ($($state.attempt) attempts used)" }
  elseif ($state.status -eq 'queued' -and ($state.reason -or $state.failure_kind -eq 'gpu_launch_deferred')) { $line += " ($($state.attempt) attempts used)" }
  elseif ($state.status -eq 'queued') { $line += " (requeued after $($state.failure_kind), retry $($state.attempt) of 2)" }
  elseif ($state.failure_kind) { $line += " ($($state.failure_kind))" }
  $state.target = 'moved'
  Save-State $state $record -NoBackup
  if ($parkedRecord -and $parkedState) {
    $parkedState.target = 'moved'
    Save-State $parkedState $parkedRecord -NoBackup
  }
  if ($parkedByIntent -or $state.status -eq 'parked') { Remove-QueueParkIntent $root $name }
  if ($state.status -eq 'parked') {
    try {
      $wlog = Join-Path $root 'logs/watcher.log'
      $witem = Get-Item -LiteralPath $wlog -Force -ErrorAction SilentlyContinue
      if (-not $witem -or ($witem -is [IO.FileInfo] -and -not ($witem.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        $parkedNote = if ($parkedRecord) { "; parked as $parkedLeaf" } else { '' }
        [IO.File]::AppendAllText($wlog, "[$([DateTime]::UtcNow.ToString('o'))] ${name}: $prefix ($($state.attempt) attempts used$parkedNote)" + [Environment]::NewLine, $utf8)
      }
    } catch { }
  }
  $null = $stream.Seek(0, [IO.SeekOrigin]::End)
  $bytes = $utf8.GetBytes($line + [Environment]::NewLine)
  $stream.Write($bytes, 0, $bytes.Length)
  Write-Host $line
}
function Get-RunningQueueJobs($root) {
  Get-ChildItem -LiteralPath (Join-Path $root 'running') -File -Force -Filter '*.bat' |
    Where-Object { $_.Extension -eq '.bat' }
}
function Get-QueueGpuMode($job) {
  if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
  $lines = @((Read-QueueText $job.FullName) -split '\r?\n' | Where-Object { $_ -match '^\s*rem\s+PC_GPU_QUEUE\b' })
  # Keep the queue mark grammar in step with gpu_queue.js.
  if ($lines.Count -eq 1 -and $lines[0] -match '^\s*rem\s+PC_GPU_QUEUE=(shared|solo|staged)(?:\s+[0-9]+(?:\.[0-9]+)?(?:\s+[0-9]+(?:\.[0-9]+)?)?)?\s*$') {
    return $Matches[1].ToLowerInvariant()
  }
}
function Get-QueueDispatchHold($root, $job, $worker = '', $reservation = '') {
  if (-not (Get-QueueGpuMode $job)) { return 'missing or invalid PC_GPU_QUEUE mode mark' }
  $prior = Get-QueueState (Join-Path $root "logs/$($job.Name).status.json")
  if ($prior -and $prior.status -ceq 'parked') { return 'parked by stop_run; waiting for explicit resume' }
  if ((Test-Path -LiteralPath (Join-Path $root "running/$($job.Name)"))) { return 'previous attempt still running' }
  # All marks dispatch CPU setup. The same warm lease/reservation check serves preview and commit.
  & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotqueuecheck $root $job.Name $worker $reservation | Out-Host
  if ($LASTEXITCODE -eq 3) { return 'no free warm checkout' }
  if ($LASTEXITCODE -ne 0) { throw 'warm checkout check failed' }
}
function Test-QueueWorker($state) {
  if ($state.status -ne 'running' -or -not $state.worker) { return $false }
  $worker = Get-Process -Id ([int]$state.worker.pid) -ErrorAction SilentlyContinue
  if (-not $worker) { return $false }
  try { return -not $worker.HasExited -and [string]$worker.StartTime.ToFileTimeUtc() -eq $state.worker.start }
  finally { $worker.Dispose() }
}
function Get-QueueBootUtc {
  try {
    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem -OperationTimeoutSec 3).LastBootUpTime
    if ($boot -is [DateTime] -and $boot.Year -ge 2000 -and $boot.ToUniversalTime() -le [DateTime]::UtcNow) {
      return $boot.ToUniversalTime()
    }
  } catch { } # Unknown boot time is not proof of an orphan.
}
function Get-LegacyGpuHold($name, $claimUtc, $bootUtc) {
  $reason = if (-not $bootUtc) { 'Windows boot time unavailable' }
    elseif (-not $claimUtc) { 'claim time unavailable' }
    elseif ($claimUtc -lt $bootUtc) { 'claim predates Windows boot, waiting for recovery' }
    else { 'current boot, worker exit unverified' }
  "legacy GPU hold ${name}: no worker identity ($reason)"
}
function Get-LegacyGpuHolds($root) {
  $bootChecked = $false
  foreach ($job in (Get-RunningQueueJobs $root)) {
    if (-not (Get-QueueGpuMode $job)) { continue }
    $record = Join-Path $root "logs/$($job.Name).status.json"
    $state = Get-QueueState $record
    if ($state.status -ne 'running' -or $state.worker) { continue }
    if (-not $bootChecked) { $bootUtc = Get-QueueBootUtc; $bootChecked = $true }
    $claim = Get-Item -LiteralPath $record -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $job.FullName) { Get-LegacyGpuHold $job.Name $claim.LastWriteTimeUtc $bootUtc }
  }
}
function Recover-Queue($queue, [switch]$AllowOverlap) {
  # The watcher holds its queue lock before calling this. Every running child cmd
  # inherits the redirected stdout/stderr log, even if its watcher is killed.
  # The detached GPU worker also owns the claim before launch and while filing
  # the verdict, when neither the batch nor the worker may have the log open.
  $root = Get-QueueRoot $queue
  $jobs = @(Get-RunningQueueJobs $root)
  if (-not $jobs.Count) { return 0 }
  $result = 0
  $bootChecked = $false
  foreach ($job in $jobs) {
    if ($job.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      Write-Host "queue recovery kept $($job.Name): running entry is linked"
      $result = 14
      continue
    }
    $gpuMode = if ($AllowOverlap) { Get-QueueGpuMode $job }
    if ($gpuMode) {
      $record = Join-Path $root "logs/$($job.Name).status.json"
      $state = Get-QueueState $record
      if ($state.status -eq 'running' -and -not $state.worker) {
        if (-not $bootChecked) { $bootUtc = Get-QueueBootUtc; $bootChecked = $true }
        # The old claim wrote the running status at launch. Use that write time,
        # not the batch's mtime (which survives moving it in and out of running).
        $claim = Get-Item -LiteralPath $record -Force -ErrorAction SilentlyContinue
        if (-not (Test-Path -LiteralPath $job.FullName)) { continue }
        if (-not $bootUtc -or -not $claim -or $claim.LastWriteTimeUtc -ge $bootUtc) {
          # An unlocked log is also normal while an old worker files its verdict.
          $hold = Get-LegacyGpuHold $job.Name $claim.LastWriteTimeUtc $bootUtc
          Write-Host "queue recovery kept $($job.Name): $hold"
          try {
            Add-Content -LiteralPath (Join-Path $root 'logs/queue_recovery.log') -Encoding UTF8 -Value (
              "[$([DateTime]::Now.ToString('s'))] $hold")
          } catch { Write-Warning 'could not write queue/logs/queue_recovery.log' }
          $result = [Math]::Max($result, 3)
          continue
        }
        Write-Host "queue recovery found $($job.Name): legacy GPU claim predates Windows boot"
      }
      if (Test-QueueWorker $state) {
        Write-Host "queue recovery kept $($job.Name): GPU worker is active"
        $result = [Math]::Max($result, 3)
        continue
      }
    }
    try { $logStream = Open-QueueLog $root $job.Name }
    catch {
      if (-not (Test-Path -LiteralPath $job.FullName)) { continue }
      Write-Host "queue recovery kept $($job.Name): log is unavailable"
      $heldLog = ($_.Exception.GetBaseException().HResult -band 0xffff) -in @(32,33)
      if ($gpuMode -and $heldLog) { $result = [Math]::Max($result, 3) }
      else { $result = 14 }
      continue
    }
    try {
      if (Test-Path -LiteralPath $job.FullName) { Complete-QueueJob $root $job $logStream 14 'reboot_orphan' }
    }
    finally { $logStream.Dispose() }
  }
  return $result
}
function Get-PcStorageMirrors($root) {
  Assert-PlainDirectory (Get-Item -LiteralPath $root -Force)
  foreach ($name in @('repo-mirror.git','repo-mirror-b.git','repo-mirror-c.git','repo-mirror-d.git',
      'repo-mirror-e.git','repo-mirror-f.git','repo-mirror-g.git','repo-mirror-h.git',
      'repo-mirror-i.git','repo-mirror-j.git','repo-mirror-k.git','repo-mirror-l.git','relay-mirror.git','relay2-mirror.git')) {
    $dir = Get-Item -LiteralPath (Join-Path $root $name) -Force -ErrorAction SilentlyContinue
    if (-not $dir) { continue }
    try {
      Assert-PlainDirectory $dir
      $head = Get-Item -LiteralPath (Join-Path $dir.FullName 'HEAD') -Force -ErrorAction SilentlyContinue
      if ($head -is [IO.FileInfo] -and -not ($head.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $dir.FullName }
    } catch { Write-Warning "mirror upkeep skipped $name : $($_.Exception.Message)" }
  }
}
function Get-MirrorGcArgs($gitDir) {
  @('--git-dir',$gitDir,'-c','gc.autoDetach=false','-c','gc.reflogExpire=never','-c','gc.reflogExpireUnreachable=never',
    'gc','--prune=2.weeks.ago')
  # Keep the shared base during both manual compaction and nightly GC after a lane's pack count drops.
  if ((Split-Path -Leaf $gitDir) -cmatch '\Arepo-mirror(?:-[e-l])?\.git\z') { '--keep-largest-pack' }
}
function Test-PathInsideRepo($path, $repo) {
  $separator = [IO.Path]::DirectorySeparatorChar
  $comparison = if ($separator -eq '\') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
  $path = [IO.Path]::GetFullPath($path).TrimEnd($separator)
  $root = [IO.Path]::GetFullPath($repo).TrimEnd($separator)
  return $path.Equals($root, $comparison) -or $path.StartsWith($root + $separator, $comparison)
}
function Release-RunnerCheckoutDirectory($repo) {
  # On Windows the process's native current directory pins it, even after PowerShell changes its provider location.
  $parent = [IO.Path]::GetDirectoryName($repo)
  if (Test-PathInsideRepo ([Environment]::CurrentDirectory) $repo) { [Environment]::CurrentDirectory = $parent }
  $here = Get-Location
  if ($here.Provider.Name -eq 'FileSystem' -and (Test-PathInsideRepo $here.ProviderPath $repo)) { Set-Location -LiteralPath $parent }
}
function Clear-RunnerOldMerge($repo) {
  $gitDir = Join-Path $repo '.git'
  $marker = Join-Path $gitDir 'MERGE_HEAD'
  if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { return $false }
  Assert-PlainDirectory (Get-Item -LiteralPath $gitDir -Force)
  # Abort can discard edits made while resolving the conflict. Keep the affected worktree bytes and index inside
  # the checkout that we already preserve, where the untracked recovery folder also prevents automatic removal.
  $changed = @(Read-CleanupGit @('-C',$repo,'-c','core.quotePath=false','diff','--name-only','--no-renames','HEAD','--'))
  if ($gitExit -ne 0) { throw 'cannot save the unfinished merge; earlier checkout kept as is' }
  $unmerged = @(Read-CleanupGit @('-C',$repo,'-c','core.quotePath=false','ls-files','--unmerged') | ForEach-Object { ($_ -split "`t", 2)[1] })
  if ($gitExit -ne 0) { throw 'cannot list unfinished merge paths; earlier checkout kept as is' }
  $saved = Join-Path $repo ('.runner-aborted-merge-' + [guid]::NewGuid().ToString('N'))
  $null = [IO.Directory]::CreateDirectory($saved)
  foreach ($name in @('index','MERGE_HEAD','MERGE_MSG','MERGE_MODE','MERGE_AUTOSTASH','ORIG_HEAD','AUTO_MERGE')) {
    $file = Get-Item -LiteralPath (Join-Path $gitDir $name) -Force -ErrorAction SilentlyContinue
    if (-not $file) { continue }
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'unfinished merge metadata is not a plain file; earlier checkout kept as is' }
    $null = $file.CopyTo((Join-Path $saved $name))
  }
  foreach ($name in (@($changed + $unmerged) | Sort-Object -Unique)) {
    if (-not $name -or [IO.Path]::IsPathRooted($name) -or $name -match '(?:^|[\\/])\.\.(?:[\\/]|$)') { throw 'unfinished merge path could not be verified' }
    $file = Get-Item -LiteralPath (Join-Path $repo $name) -Force -ErrorAction SilentlyContinue
    if (-not $file) { continue } # Absent paths are represented by the saved index and path list.
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'unfinished merge path is linked; earlier checkout kept as is' }
    if ($file -isnot [IO.FileInfo]) { continue } # A directory in place of a file is left to Git's abort safety checks.
    Assert-PlainDirectory $file.Directory
    $copy = Join-Path (Join-Path $saved 'files') $name
    $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $copy))
    $null = $file.CopyTo($copy)
  }
  Put (Join-Path $saved 'paths.txt') ((@($changed + $unmerged) | Sort-Object -Unique) -join "`n")
  $null = Git @('-C',$repo,'-c','core.fsmonitor=false','merge','--abort')
  if ($gitExit -ne 0 -or (Test-Path -LiteralPath $marker)) { throw 'git merge --abort did not clear MERGE_HEAD; earlier checkout and recovery files kept (see git_log.txt)' }
  Log "aborted leftover merge (cleared MERGE_HEAD); pre-abort work saved in $(Split-Path -Leaf $saved)"
  return $true
}
function Write-RunProfileRedirects($repo, $scratch) {
  # Resolve relative settings from the agent's starting directory, even if the cache does not exist yet.
  Push-Location -LiteralPath $repo
  try {
    $redirects = foreach ($name in @('LOCALAPPDATA', 'PSModuleAnalysisCachePath')) {
      $value = [Environment]::GetEnvironmentVariable($name)
      if (-not [string]::IsNullOrWhiteSpace($value)) {
        $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($value)
        if (-not (Test-PathInsideRepo $path $repo)) { continue }
      }
      if ($name -eq 'LOCALAPPDATA') {
        $path = [IO.Directory]::CreateDirectory((Join-Path $scratch 'LocalAppData')).FullName
      } else {
        $path = Join-Path $scratch 'ModuleAnalysisCache'
      }
      "$name=$path"
    }
  } finally { Pop-Location }
  Put (Join-Path $out 'profile_env.txt') ((@($redirects) + '') -join "`r`n")
  if ($redirects) { Log "run profile cache: $($redirects -join ', ')" }
  else { Log 'run profile cache: kept inherited paths' }
}
function Add-ProfileCacheExclude($repo) {
  Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $repo '.git') -Force)
  $info = [IO.Directory]::CreateDirectory((Join-Path $repo '.git/info'))
  Assert-PlainDirectory $info
  $path = Join-Path $info.FullName 'exclude'
  $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  $content = ''
  if ($file) {
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "Git exclude is not a plain file: $path"
    }
    $content = [IO.File]::ReadAllText($path)
    if ($content -cmatch '(?m)^/Microsoft/\r?$') { return }
  }
  $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
  $prefix = if ($content -and -not $content.EndsWith("`n")) { $newline } else { '' }
  [IO.File]::AppendAllText($path, "$prefix/Microsoft/$newline", $utf8)
}
function Assert-NoLinkedChildren($directory) {
  $pending = New-Object 'Collections.Generic.Stack[string]'
  $pending.Push($directory)
  while ($pending.Count) {
    foreach ($item in (Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop)) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $($item.FullName)" }
      if ($item.PSIsContainer) { $pending.Push($item.FullName) }
    }
  }
}
function Read-ScratchOwner($directory) {
  $owner = Get-Item -LiteralPath (Join-Path $directory $scratchOwnerFile) -Force -ErrorAction SilentlyContinue
  if (-not $owner) { throw 'ownership token file is missing' }
  if ($owner -isnot [IO.FileInfo] -or ($owner.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $owner.Length -ne 32) {
    throw 'ownership token file changed'
  }
  $token = [IO.File]::ReadAllText($owner.FullName)
  if ($token -cnotmatch '\A[0-9a-f]{32}\z') { throw 'ownership token file changed' }
  return $token
}
function Get-AgentProfile($run, [switch]$Create) {
  $dir = Get-OwnedScratch $run.scratch $env:PC_RUN_SCRATCH
  if (-not $dir) { throw 'run scratch is missing' }
  if ($Create) { Initialize-AgentProfile $dir.FullName }
  $profile = Get-Item -LiteralPath (Join-Path $dir.FullName 'agent-profile') -Force
  Assert-PlainDirectory $profile
  return $profile.FullName
}
function Set-AgentProfile($start, $profile) {
  $start.EnvironmentVariables['APPDATA'] = $profile
  $start.EnvironmentVariables['LOCALAPPDATA'] = $profile
  $start.EnvironmentVariables['XDG_DATA_HOME'] = $profile
}
function Initialize-AgentProfile($directory) {
  $path = Join-Path $directory 'agent-profile'
  $profile = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($profile) { Assert-PlainDirectory $profile; return }
  $null = [IO.Directory]::CreateDirectory($path)
  . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
  if ($env:APPDATA) { Copy-InstalledGodotExportTemplates $path $env:APPDATA }
}
function Test-ProfilePlayer {
  # A redirect-only fixture does not share the real player's profile or process activity.
  if ($test -and $env:PC_TEST_PROFILE_PLAYING -ne '1') { return $false }
  return (Test-RyanPlaying)
}
function Get-PlayerProfileRoot {
  $appData = if ($test) { $env:APPDATA } else { [Environment]::GetFolderPath('ApplicationData') }
  if (-not $appData) { throw 'game profile guard cannot locate the player profile' }
  return [IO.Path]::GetFullPath((Join-Path $appData 'Godot\app_userdata\Voidsworn'))
}
function Read-GameLogEvidence($file, $counts, $roots) {
  # The game can append or rotate the log while we read. Never take a write lock or report raw log lines.
  try { $stream = [IO.File]::Open($file, 'Open', 'Read', ('ReadWrite, Delete')) }
  catch [IO.FileNotFoundException] { return }
  $reader = [IO.StreamReader]::new($stream)
  try {
    while ($null -ne ($line = $reader.ReadLine())) {
      # res:// is identical on every lane. Only a Godot command line naming this
      # checkout or this run's scratch can establish who wrote a shared log.
      $normalized = $line.Replace('\','/')
      if ($normalized -notmatch '(?:^|[\s/"''])(?:Godot|Voidsworn)[^\s/"'']*["'']?\s+.*--(?:path|script)\s+') { continue }
      foreach ($jobRoot in $roots) {
        if ($normalized -match ('(?:^|\s)--(?:path|script)\s+["'']?' + [regex]::Escape($jobRoot) + '(?=/|[\s"'']|$)')) {
          $counts[$jobRoot]++
        }
      }
    }
  } finally { $reader.Dispose() }
}
function Get-GameProfileSnapshot($root, $roots) {
  $snapshot = @{ files = @{}; evidence = @{}; logs = @{} }
  try { $dir = Get-Item -LiteralPath $root -Force -ErrorAction Stop }
  catch [Management.Automation.ItemNotFoundException] { return $snapshot }
  Assert-PlainDirectory $dir
  $dirs = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $dirs.Push($dir)
  while ($dirs.Count) {
    $parent = $dirs.Pop()
    try { $entries = $parent.GetFileSystemInfos() }
    catch [IO.DirectoryNotFoundException] { continue }
    foreach ($item in $entries) {
      $relative = $item.FullName.Substring($root.Length + 1)
      if ($parent.FullName -eq $root -and $item.Name -notmatch '^(?:logs|world_bakes|voidsworn_(?:career|campaign)\.json(?:\..*)?)$|save|^godot.*\.log$') { continue }
      $isLog = $relative -match '^(?:logs[\\/])?godot.*\.log$'
      if ($parent.Name -eq 'logs' -and -not $isLog) { continue }
      $linked = $item.Attributes -band [IO.FileAttributes]::ReparsePoint
      $size = if ($item -is [IO.FileInfo] -and -not $linked) {
        try { $item.Length } catch [IO.FileNotFoundException] { continue }
      } else { -1 }
      # Keep directory names, but compare write times only for files. NTFS can update a directory time late.
      if ($relative -ne 'logs' -or $linked) {
        $stamp = if ($item -is [IO.DirectoryInfo] -and -not $linked) { 'directory' } else { $item.LastWriteTimeUtc.Ticks }
        $snapshot.files[$relative] = "${size}:${stamp}:$($item.Attributes)"
      }
      if ($linked) { continue }
      if ($item -is [IO.DirectoryInfo]) { $dirs.Push($item) }
      elseif ($isLog) {
        $counts = @{}
        Read-GameLogEvidence $item.FullName $counts $roots
        $snapshot.logs[$relative] = $counts
        foreach ($path in $counts.Keys) { $snapshot.evidence[$path] += $counts[$path] }
      }
    }
  }
  return $snapshot
}
function Get-GameProfileChanges($before, $after) {
  foreach ($path in (@($before.files.Keys) + @($after.files.Keys) | Sort-Object -Unique)) {
    if ($before.files[$path] -eq $after.files[$path]) { continue }
    if (-not $after.logs.ContainsKey($path)) { continue }
    # Rotation alone must not turn an old command into a new violation.
    foreach ($jobRoot in $after.logs[$path].Keys) {
      if ($after.evidence[$jobRoot] -gt $before.evidence[$jobRoot]) { $path; break }
    }
  }
}
function New-GameProfileGuard($runId, $repo, $scratch) {
  $root = Get-PlayerProfileRoot
  $playing = Test-ProfilePlayer
  $roots = @(($repo, $scratch) | Where-Object { $_ } | ForEach-Object {
    [IO.Path]::GetFullPath($_).TrimEnd('\','/').Replace('\','/')
  })
  $before = Get-GameProfileSnapshot $root $roots
  return @{ run = $runId; roots = $roots; before = $before; playing = $playing }
}
function Get-AgentJobName($folder, $run) {
  if ($run -cnotmatch '\A[0-9a-f]{32}\z') { return }
  $hash = [Security.Cryptography.SHA256]::Create()
  try {
    $path = [IO.Path]::GetFullPath($folder).TrimEnd('\','/').ToUpperInvariant()
    $key = [BitConverter]::ToString($hash.ComputeHash($utf8.GetBytes($path))).Replace('-', '')
    return "Local\VoidswornAgent-$key-$run"
  } finally { $hash.Dispose() }
}
function Enter-AgentPhaseGate($key) {
  $gate = [Threading.Mutex]::new($false, "$key-gate")
  try {
    try { if (-not $gate.WaitOne(20000)) { throw 'agent phase gate did not open' } }
    catch [Threading.AbandonedMutexException] { } # The previous owner died. This waiter owns the gate now.
    return $gate
  } catch { $gate.Dispose(); throw }
}
function Read-AgentPhaseState($folder) {
  # Status is replaced atomically, including by operator tools. Do not hold it open against replacement.
  $stream = [IO.File]::Open((Join-Path $folder 'status.json'), 'Open', 'Read', [IO.FileShare]'ReadWrite,Delete')
  $reader = [IO.StreamReader]::new($stream)
  try { return ($reader.ReadToEnd() | ConvertFrom-Json) }
  finally { $reader.Dispose() }
}
function Stop-AgentPhaseTree($job, $rootPid, $source) {
  $pids = @($job.ActivePids() | Sort-Object)
  if ($pids.Count) { $job.Kill() }
  $clock = [Diagnostics.Stopwatch]::StartNew()
  do {
    $usage = $job.ReadUsage()
    if (-not $usage.Active) {
      $killed = if ($pids.Count) { ', terminated PIDs ' + ($pids -join ', ') } else { '' }
      Log "agent tree verified empty ($source, root PID $rootPid, $($usage.Total) processes accounted for$killed)"
      return
    }
    Start-Sleep -Milliseconds 50
  } while ($clock.Elapsed.TotalSeconds -lt 15)
  throw "agent tree cleanup not verified ($source), surviving PIDs $($job.ActivePids() -join ', ')"
}
function Confirm-AgentPhaseStopped($folder, $run, $key, $source, [switch]$CheckUnrecorded) {
  if (-not $key -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return $false }
  $receipt = try { Read (Join-Path $folder 'agent_tree_start.txt') } catch { '' }
  $recorded = $receipt -cmatch "\A$run ([1-9][0-9]*)\z"
  if (-not $recorded -and -not $CheckUnrecorded) { return $false }
  $rootPid = if ($recorded) { $Matches[1] } else { 'unrecorded' }
  # The receipt is for diagnostics. The run-scoped Job Object is the authority on live members.
  . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
  Initialize-RunTree
  $job = [RunnerStep]::OpenAgentJob($key)
  if ($job) {
    try { Stop-AgentPhaseTree $job $rootPid $source } finally { $job.Dispose() }
  } elseif ($recorded) {
    # Only the phase owns a durable handle. Kernel kill-on-close is still armed when it dies.
    Log "agent tree verified empty ($source, Job Object closed, root PID $rootPid)"
  } else { return $false }
  return $true
}
function Write-AgentPhaseTail($path, $label) {
  $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
  foreach ($line in (Protect-RunnerTail @(Get-Content -LiteralPath $file.FullName -Tail 20 -ErrorAction SilentlyContinue))) {
    Log "${label}: $line"
  }
}
function Invoke-OwnedAgentPhase($start, $guard, $scratch) {
  $key = Get-AgentJobName $out $guard.run
  if (-not $key) { throw 'agent phase has no valid run ID' }
  Initialize-RunTree
  $stdout = Join-Path $scratch 'agent-phase.stdout'
  $stderr = Join-Path $scratch 'agent-phase.stderr'
  $job = $null; $process = $null; $code = $null; $phaseError = $null; $source = 'agent setup interrupted'
  try {
    $gate = Enter-AgentPhaseGate $key
    try {
      $current = Read-AgentPhaseState $out
      if ($current.run -cne $guard.run -or $current.status -ne 'running') { throw 'agent setup refused because the run ended' }
      $saved = @{}
      try {
        foreach ($name in @('APPDATA','LOCALAPPDATA','TEMP','TMP','TMPDIR','PC_RUN_SCRATCH','O','PC_CODEX_GPU_FAILURE')) {
          $saved[$name] = [Environment]::GetEnvironmentVariable($name)
          [Environment]::SetEnvironmentVariable($name, $start.EnvironmentVariables[$name])
        }
        $job = [RunnerStep]::new(((Quote $start.FileName) + ' ' + $start.Arguments), $start.WorkingDirectory, $stdout, $stderr, $key)
      } finally { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
      $process = [Diagnostics.Process]::GetProcessById($job.Pid)
      $null = $process.Handle
      Put (Join-Path $out 'agent_tree_start.txt') "$($guard.run) $($job.Pid)"
      Log "agent setup recorded suspended root PID $($job.Pid)"
      $job.Resume()
    } finally { $gate.ReleaseMutex(); $gate.Dispose() }
    do {
      $exited = $process.WaitForExit(2000)
      # If finalization just terminated the root, let it publish the terminal status first.
      $gate = if ($exited) { Enter-AgentPhaseGate $key }
      try { $current = Read-AgentPhaseState $out }
      finally { if ($gate) { $gate.ReleaseMutex(); $gate.Dispose() } }
      if ($current.run -cne $guard.run -or $current.status -ne 'running') {
        $source = 'agent watchdog found an ended run'
        throw $source
      }
      if (-not $exited -and $test -and $env:PC_TEST_AGENT_SETUP_FAIL_FILE -and [IO.File]::Exists($env:PC_TEST_AGENT_SETUP_FAIL_FILE)) {
        throw 'fixture setup failed after the agent and its grandchild started'
      }
      if (-not $exited -and -not $guard.playing) { $guard.playing = Test-ProfilePlayer }
    } until ($exited)
    $code = $process.ExitCode
    $source = "agent phase root exited $code"
    return $code
  } catch {
    $phaseError = $_
    throw
  } finally {
    if ($job) {
      try { Stop-AgentPhaseTree $job $job.Pid $source }
      catch {
        if ($phaseError) { Log "agent phase exception: $($phaseError.Exception.Message)" }
        throw
      } finally { $job.Dispose(); if ($process) { $process.Dispose() } }
      Write-AgentPhaseTail $stderr 'agent phase stderr'
      if ($phaseError -or $code -ne 0) {
        Write-AgentPhaseTail $stdout 'agent phase stdout'
        Write-AgentPhaseTail (Join-Path $out 'log.txt') 'agent log'
      }
    }
  }
}
function Invoke-ProfilePhase($batch, $phase, $profile, $guard, [switch]$OwnAgentTree) {
  $start = [Diagnostics.ProcessStartInfo]::new($env:COMSPEC)
  $start.Arguments = '/d /s /c ""' + $batch + '" ' + $phase + '"'
  $start.WorkingDirectory = (Get-Location).Path
  $start.UseShellExecute = $false; $start.CreateNoWindow = $true
  Set-AgentProfile $start $profile
  $start.EnvironmentVariables.Remove('PC_REAL_PROFILE')
  $scratch = Split-Path -Parent $profile
  foreach ($name in @('TEMP','TMP','TMPDIR','PC_RUN_SCRATCH')) { $start.EnvironmentVariables[$name] = $scratch }
  $start.EnvironmentVariables['O'] = [IO.Path]::GetFullPath($out)
  if (-not $guard.playing) { $guard.playing = Test-ProfilePlayer }
  if ($OwnAgentTree) {
    $start.EnvironmentVariables['PC_CODEX_GPU_FAILURE'] = Join-Path $scratch 'gpu_failure_kind.txt'
    return (Invoke-OwnedAgentPhase $start $guard $scratch)
  }
  $process = [Diagnostics.Process]::Start($start)
  try {
    while (-not $process.WaitForExit(2000)) {
      if (-not $guard.playing) { $guard.playing = Test-ProfilePlayer }
    }
    return $process.ExitCode
  } finally { $process.Dispose() }
}
function Assert-GameProfileUnchanged($guard, $phase) {
  if (-not $guard.playing) { $guard.playing = Test-ProfilePlayer }
  $after = Get-GameProfileSnapshot (Get-PlayerProfileRoot) $guard.roots
  if (-not $guard.playing) { $guard.playing = Test-ProfilePlayer }
  $changes = @(Get-GameProfileChanges $guard.before $after)
  if ($changes.Count) { throw ('game profile guard FAILED, changed: ' + ($changes -join ', ')) }
  $unattributed = @(@($guard.before.files.Keys) + @($after.files.Keys) | Sort-Object -Unique | Where-Object {
    $_ -and $guard.before.files[$_] -ne $after.files[$_]
  })
  if ($unattributed.Count) { Log "game profile guard ($phase): $($unattributed.Count) shared changes not attributed to this run; left untouched" }
  if ($guard.playing) {
    Log "game profile isolated (${phase}): Ryan was playing. No log evidence names this run. Saves and world_bakes were not verified."
    return
  }
  Log "game profile guard passed ($phase)"
}
function Write-SmokeResult([int]$code) {
  Put (Join-Path $out 'smoke_exit.txt') $code
  Log (Public-RunnerText 'checks' '' '' $out)
}
function Run-SmokeCheck($label, [int]$limit, $exe, [string[]]$words, $godot = $false) {
  # Smoke verdict bits: 1 = failure, 2 = time limit. A failure takes precedence for delivery.
  $remaining = 540 - [Math]::Ceiling($smokeClock.Elapsed.TotalSeconds)
  if ($remaining -lt 1) {
    Add-Content -LiteralPath $smokeLog -Value "WARNING: $label not run (smoke time limit)" -Encoding UTF8
    return 2
  }
  $limit = [Math]::Min($limit, $remaining)
  $elapsed = [Diagnostics.Stopwatch]::StartNew()
  $savedStep = $env:TMO_STEP
  $savedRecord = $env:PC_STEP_RECORD
  $record = Join-Path ([IO.Path]::GetTempPath()) ('smoke-step-' + [guid]::NewGuid().ToString('N') + '.json')
  $env:PC_STEP_RECORD = $record
  $env:TMO_STEP = switch ($label) {
    'no em dashes in changed files' { 'smoke text lint' }
    'rules and campaign parity' { 'smoke parity' }
    default { if ($godot) { 'smoke Godot' } else { 'smoke Node' } }
  }
  $ErrorActionPreference = 'Continue' # Native stderr is evidence, not a PowerShell exception.
  try {
    $output = @(& $smokeWatchdog $limit $exe @words 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $step = if (Test-Path -LiteralPath $record -PathType Leaf) { Read $record | ConvertFrom-Json }
  } finally {
    $env:TMO_STEP = $savedStep
    $env:PC_STEP_RECORD = $savedRecord
    if (Test-Path -LiteralPath $record -PathType Leaf) { Remove-Item -LiteralPath $record -Force }
  }
  $failed = $output -match '^\s*FAIL\b' -or
    ($godot -and $output -cmatch '^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR:|Parse Error:)')
  # Exit 124 also covers fatal watchdog stops and can be returned by the child itself.
  # Only a recorded ceiling with verified cleanup can be treated as a warning.
  $timedOut = $code -eq 124 -and $step.exit -eq 124 -and $step.treeEmpty -eq $true -and
    $step.reason -cmatch '^TIMEOUT CEILING at '
  $verdict = if ($failed -or ($code -ne 0 -and -not $timedOut)) { 1 } else { 0 }
  if ($timedOut) { $verdict = $verdict -bor 2 }
  $result = switch ($verdict) {
    0 { 'PASS' }
    1 { "FAIL (exit $code)" }
    2 { 'WARNING (timed out)' }
    3 { "FAIL (check output before timeout, exit $code)" }
  }
  $seconds = [Math]::Round($elapsed.Elapsed.TotalSeconds, 2)
  Add-Content -LiteralPath $smokeLog -Value (@("$result ${label} ($seconds s, limit $limit s)") + $output) -Encoding UTF8
  return $verdict
}
function Get-SmokeCheckRows($node) {
  # tools/ci/godot_registry.js adds the checks found by name (issue 4408). An older branch has only the plain list.
  $registry = 'godot/tools/ci/godot_checks.txt'
  $reader = 'tools/ci/godot_registry.js'
  if (-not (Test-Path -LiteralPath $registry -PathType Leaf)) { return }
  if (Test-Path -LiteralPath $reader -PathType Leaf) {
    $ErrorActionPreference = 'Continue' # Native stderr is evidence, not a PowerShell exception.
    $output = @(& $node $reader '--list' 'godot' 2>&1)
    $code = $LASTEXITCODE
    $rows = @($output | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    if ($code -ne 0) {
      $notes = @($output | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
      Add-Content -LiteralPath $smokeLog -Value (@("WARNING: $reader exit $code") + $notes) -Encoding UTF8
    }
    # Exit 1 still prints the whole list. GitHub fails on its problems; smoke only names them.
    if ($code -in 0, 1 -and $rows.Count) { return $rows }
  }
  return [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $registry).ProviderPath)
}
function Invoke-RunnerSmoke {
  $smokeClock = [Diagnostics.Stopwatch]::StartNew()
  $smokeLog = Join-Path $out 'checks.txt'
  $smokeWatchdog = Join-Path $PSScriptRoot 'tmo.bat'
  Put $smokeLog "Local smoke (issue 2731)`r`n"
  $env:PC_GPU_MODE = 'none'
  $env:PC_STEP_WAIT_TREE = '1'
  if (-not (Test-Path -LiteralPath $smokeWatchdog -PathType Leaf)) { throw 'missing smoke watchdog' }
  # The delivery guard has already checked Deliver to on the staged files. Keep its warnings visible
  # without changing the existing warn-only policy or passing rerun files off as newly scoped edits.
  $guardDir = Read (Join-Path $out 'guard_dir.txt')
  if (-not $guardDir) { throw 'missing Deliver to guard receipt' }
  Add-Content -LiteralPath $smokeLog -Value (Read (Join-Path $guardDir 'guard.md')) -Encoding UTF8

  # Include an agent's own commits and earlier delivery changes, not unstaged/refused work or main's changes.
  $base = @(Git @('merge-base','HEAD','refs/remotes/origin/main'))[0]
  if ($gitExit -ne 0 -or $base -notmatch '\A[0-9a-f]{40,64}\z') { throw 'cannot pin the smoke comparison base' }
  $tree = @(Git @('write-tree'))[0]
  if ($gitExit -ne 0 -or $tree -notmatch '\A[0-9a-f]{40,64}\z') { throw 'cannot read the staged delivery tree' }
  $range = "$base..$tree"
  $changed = @(Git @('diff','--name-only','--no-renames',$range,'--'))
  if ($gitExit -ne 0) { throw 'cannot list changed files for smoke' }
  $node = 'node'
  $vt = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
  $bundledNode = Join-Path $vt 'node/node.exe'
  if (Test-Path -LiteralPath $bundledNode -PathType Leaf) { $node = $bundledNode }
  $verdict = Run-SmokeCheck 'no em dashes in changed files' 30 $node @('contrib/opus/tools/check_em_dashes.js', $range)

  $snapshot = (Read (Join-Path $out 'validated_issue.json')) | ConvertFrom-Json
  $done = if ($snapshot.body -match '(?im)^\s*Done when:[ \t]*([^\r\n]+)') { $Matches[1].Replace('\','/') } else { '' }
  $named = @([regex]::Matches($done, '(?i)[a-z0-9_./-]+\.(?:[cm]?js|gd)\b') | ForEach-Object {
    $_.Value -replace '^//', '' -replace '^\./', ''
  })
  $tracked = @(Git @('ls-files'))
  if ($gitExit -ne 0) { throw 'cannot list tracked smoke checks' }
  $scripts = @()
  if ($changed -match '^godot/.*\.(?:gd|tscn)$' -or 'load_all.gd' -in $named -or 'tools/ci/load_all.gd' -in $named -or
      'godot/tools/ci/load_all.gd' -in $named) { $scripts += 'tools/ci/load_all.gd' }
  $timings = @{}
  $timingFile = 'godot/tools/ci/godot_check_times.txt'
  if (Test-Path -LiteralPath $timingFile -PathType Leaf) {
    foreach ($row in [IO.File]::ReadLines($timingFile)) {
      if ($row -match '^([a-zA-Z0-9_.-]+)\s+([0-9]+)\s*$') { $timings[$Matches[1]] = [int]$Matches[2] }
    }
  }
  foreach ($row in @(Get-SmokeCheckRows $node)) {
    if ($row -notmatch '^headless\|([a-zA-Z0-9_./-]+\.gd)\|([^|]+)\|([^|]+)\|') { continue }
    $scriptPath = $Matches[1]; $setup = $Matches[2]; $arguments = $Matches[3]
    $file = "godot/$scriptPath"
    if ($file -notin $tracked -or ($file -notin $changed -and $file -notin $named -and
        $scriptPath -notin $named -and (Split-Path -Leaf $file) -notin $named)) { continue }
    $recorded = $timings[[IO.Path]::GetFileNameWithoutExtension($scriptPath)]
    if ($setup -ne '-' -or $arguments -ne '-') {
      Add-Content -LiteralPath $smokeLog -Value "SKIP: $file needs hosted setup or arguments" -Encoding UTF8
    } elseif ($recorded -gt 45) {
      # Leave headroom under the 120 s watchdog ceiling for slower, loaded PCs.
      Add-Content -LiteralPath $smokeLog -Value "SKIP: $file takes $recorded s in CI (smoke cutoff 45 s); full suite runs on GitHub" -Encoding UTF8
    } else { $scripts += $scriptPath }
  }
  if ($scripts.Count) {
    $godot = Read (Join-Path $vt 'godot_path.txt')
    if (-not $godot -or -not (Test-Path -LiteralPath $godot -PathType Leaf)) {
      Add-Content -LiteralPath $smokeLog -Value 'FAIL: Godot executable not found in godot_path.txt' -Encoding UTF8
      $verdict = $verdict -bor 1
    } else {
      foreach ($scriptPath in ($scripts | Select-Object -Unique)) {
        $verdict = $verdict -bor (Run-SmokeCheck $scriptPath 120 $godot @('--headless','--path','godot','--script',"res://$scriptPath") $true)
      }
    }
  } else { Add-Content -LiteralPath $smokeLog -Value 'SKIP: no changed or named headless Godot checks' -Encoding UTF8 }

  $nodeTests = '(?:^test[_.-].*|(?:^|[_.-])(?:tests?|selftest))\.[cm]?js$'
  foreach ($file in $tracked) {
    if ($file -notmatch '\A[a-zA-Z0-9_./-]+\.[cm]?js\z' -or $file -like '*/run_all_checks.js') { continue }
    $leaf = [IO.Path]::GetFileName($file)
    $command = [regex]::Match($done, '(?i)\bnode(?:\.exe)?[ \t]+`?(?:\./)?' + [regex]::Escape($file) +
      '(?=[\s`,.;)]|$)`?(?:[ \t]+(--(?:self-test|check-page|check))\b)?')
    if (-not $command.Success -and ($leaf -notmatch $nodeTests -or
        ($file -notin $changed -and $file -notin $named -and $leaf -notin $named))) { continue }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
    $words = @($file)
    if ($command.Groups[1].Success) { $words += $command.Groups[1].Value }
    if ($file -eq 'tools/pc/runner_selftest.js') { $words = @($file, '--smoke', $range) }
    $verdict = $verdict -bor (Run-SmokeCheck $file 300 $node $words)
  }
  if ($changed -match '^godot/(?:rules/|campaign/data/campaign_tables\.json$)') {
    $verdict = $verdict -bor (Run-SmokeCheck 'rules and campaign parity' 480 $env:COMSPEC @('/c','tools\pc\parity.bat','nopause') $true)
  } else { Add-Content -LiteralPath $smokeLog -Value 'SKIP: parity (no changed rules or rules tables)' -Encoding UTF8 }
  Put (Join-Path $out 'smoke_exit.txt') $verdict
  Add-Content -LiteralPath $smokeLog -Value ('Smoke time: {0:F2} s' -f $smokeClock.Elapsed.TotalSeconds) -Encoding UTF8
}
function Get-OwnedScratch($record, $expected, $scratchRoot = $env:PC_RUN_TEMP) {
  $temp = [IO.Path]::GetFullPath($scratchRoot).TrimEnd('\','/')
  $full = [IO.Path]::GetFullPath($record.path)
  if ($full -ne $record.path -or $full -ne $expected -or (Split-Path -Parent $full) -ne $temp -or
      (Split-Path -Leaf $full) -notmatch '^voidsworn-run-(?:[1-9][0-9]*-)?[0-9a-f]{32}$') {
    throw 'recorded path does not match this run and its TEMP directory'
  }
  if (-not (Test-Path -LiteralPath $full)) { return }
  $dir = Get-Item -LiteralPath $full -Force
  Assert-PlainDirectory $dir
  if ((Read-ScratchOwner $full) -cne $record.token) { throw 'ownership token file changed' }
  # Linux filesystems do not always expose a stable directory birth time.
  if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and
      [string]$dir.CreationTimeUtc.Ticks -ne $record.created) { throw 'recorded directory was replaced' }
  return $dir
}
function Test-ChecksScratch($path) {
  $dir = Get-Item -LiteralPath $path -Force
  Assert-PlainDirectory $dir
  # Create and write a new file with delete-on-close. The probe cannot overwrite an existing file.
  $probe = [IO.FileStream]::new((Join-Path $dir.FullName ('.checks-probe-' + [guid]::NewGuid().ToString('N'))),
    [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
  try { $probe.WriteByte(0); $probe.Flush() } finally { $probe.Dispose() }
}
function Remove-CleanupDirectory($dir, $pcRoot = '') {
  Assert-PlainDirectory (Get-Item -LiteralPath $dir.FullName -Force)
  if (Cleanup-Paused $pcRoot) { throw 'PC pause is active' }
  Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction Stop
  if (Test-Path -LiteralPath $dir.FullName) { throw 'directory could not be fully removed' }
}
function Complete-RunScratch($record, $keepFailed) {
  if (-not $record) { return }
  try {
    $dir = Get-OwnedScratch $record $env:PC_RUN_SCRATCH
    if (-not $dir) { return }
    if (Get-BoardKeepReason $dir.FullName) { throw 'on the Board keep list' }
    if (-not $keepFailed) {
      $stats = Measure-CleanupDirectory $dir -AllowLinks
      Remove-CleanupLinks $stats.Links
      Assert-NoLinkedChildren $dir.FullName
      Remove-CleanupDirectory $dir
      Log "run scratch removed: $($dir.FullName)"
      return
    }
    if ($dir.Name -notmatch '^voidsworn-run-([1-9][0-9]*)-[0-9a-f]{32}$') { return }
    $issue = $Matches[1]
    # Only the runner holding the issue across this run can replace its retry scratch.
    if ($env:PC_RUNNER_LOCKED_ISSUE -ne $issue) { throw 'run does not hold the issue lock' }
    $marker = Join-Path $dir.FullName $scratchFailedFile
    if (Test-Path -LiteralPath $marker) { return }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $file = [IO.File]::Open($marker, 'CreateNew', 'Write', 'None')
    $file.Dispose()
    Log "run scratch kept for a retry for one day: $($dir.FullName)"
    foreach ($old in $dir.Parent.GetDirectories("voidsworn-run-$issue-*")) {
      if ($old.FullName -eq $dir.FullName -or $old.Name -notmatch "^voidsworn-run-$issue-[0-9a-f]{32}$") { continue }
      try {
        Assert-PlainDirectory $old
        if (Get-BoardKeepReason $old.FullName) { continue }
        if (-not (Get-FailedScratchMarker $old)) { continue }
        $null = Read-ScratchOwner $old.FullName
        Assert-NoLinkedChildren $old.FullName
        Remove-CleanupDirectory $old
        Log "older failed run scratch removed: $($old.FullName)"
      } catch { Log "older failed run scratch kept: $($old.FullName) ($($_.Exception.Message))" }
    }
  } catch { Log "run scratch kept: $($record.path) ($($_.Exception.Message))" }
}
function Get-FailedScratchMarker($dir) {
  $marker = Get-Item -LiteralPath (Join-Path $dir.FullName $scratchFailedFile) -Force -ErrorAction SilentlyContinue
  if ($marker -and ($marker -isnot [IO.FileInfo] -or ($marker.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw 'retry marker is not a plain file'
  }
  return $marker
}
function Measure-CleanupDirectory($directory, [switch]$checkout, [switch]$allowLinks, [switch]$allowUnreadable, [switch]$snapshot) {
  Assert-PlainDirectory $directory
  $bytes = 0L; $latest = $directory.LastWriteTimeUtc; $links = @(); $unreadable = @()
  $fileLatest = [DateTime]::MinValue; $worktreeLatest = [DateTime]::MinValue
  $entriesByPath = if ($snapshot) { ,([Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)) }
  # Issue 1739: FreeBytes is what removing the folder would give back. A hard link shared with a file outside it frees
  # nothing, and a folder another account owns cannot be removed by this one, so neither counts.
  $tally = $null
  if (Get-Command New-FreeTally -ErrorAction SilentlyContinue) {
    $tally = New-FreeTally
    if (Test-OtherAccountFolder $directory) { throw "owned by another account: $($directory.FullName)" }
  }
  $gitPrefix = (Join-Path $directory.FullName '.git') + [IO.Path]::DirectorySeparatorChar
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($directory)
  while ($pending.Count) {
    $next = $pending.Pop()
    # A folder another account owns (Codex sandbox scratch) cannot be listed. With -AllowUnreadable it is noted and
    # skipped, so the rest is still sized (Board, R8 dry run: 68 TEMP rows had no size at all).
    try { $entries = @($next.EnumerateFileSystemInfos()) }
    catch {
      if (-not $allowUnreadable -or $next.FullName -eq $directory.FullName) { throw }
      $unreadable += ,$next; continue
    }
    $batch = New-Object 'Collections.Generic.List[object]'; $folders = New-Object 'Collections.Generic.List[object]'
    foreach ($item in $entries) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        # Links are listed, never followed or counted (legacy selftest fixtures hold junctions to shared ships).
        if (-not $allowLinks) { throw "linked path: $($item.FullName)" }
        $links += ,$item
        continue
      }
      if ($item.LastWriteTimeUtc -gt $latest) { $latest = $item.LastWriteTimeUtc }
      if ($snapshot) {
        $rel = $item.FullName.Substring($directory.FullName.Length + 1)
        # Issue 2144 (Artoo on PR 2167): size and time alone pass a same-metadata replacement, so a file entry also
        # carries its SHA-256. The final snapshot under the held lease then proves the bytes the relay checked.
        # The folder's own lease (.voidsworn-run-active or .voidsworn-attempt-active) is held open with no sharing while
        # the snapshot runs, so it is never opened for hashing; its size and time still count (Artoo on PR 2294, 665b46a9).
        $entry = if ($item -is [IO.DirectoryInfo]) { "-1 $($item.LastWriteTimeUtc.Ticks)" }
        elseif ($rel -ceq '.voidsworn-run-active' -or $rel -ceq '.voidsworn-attempt-active') { "$($item.Length) $($item.LastWriteTimeUtc.Ticks) lease" } else {
          $hash = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
          "$($item.Length) $($item.LastWriteTimeUtc.Ticks) $hash"
        }
        $entriesByPath.Add($rel, $entry)
      }
      if ($item -is [IO.DirectoryInfo]) {
        if ($tally) { $folders.Add($item) } else { $pending.Push($item) }
        continue
      }
      $bytes += $item.Length
      if ($tally) { $batch.Add($item) }
      if ($item.LastWriteTimeUtc -gt $fileLatest) { $fileLatest = $item.LastWriteTimeUtc }
      if ($checkout -and $item.LastWriteTimeUtc -gt $worktreeLatest -and
          -not $item.FullName.StartsWith($gitPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        $worktreeLatest = $item.LastWriteTimeUtc
      }
    }
    if ($tally -and $batch.Count) { Add-FreeTallyBatch $tally $batch.ToArray() }
    if ($folders.Count) {
      $foreign = @(Select-OtherAccountFolders $folders.ToArray())
      foreach ($folder in $folders) {
        if ($foreign -contains $folder) {
          # Listed with the unreadable folders: left in place by a removal and never counted.
          if (-not $allowUnreadable) { throw "folder another account owns: $($folder.FullName)" }
          $unreadable += ,$folder; continue
        }
        $pending.Push($folder)
      }
    }
  }
  $free = $bytes; $shared = 0L; $unchecked = 0L
  if ($tally) { $sum = Complete-FreeTally $tally; $free = $sum.Free; $shared = $sum.SharedOutside; $unchecked = $sum.Unchecked }
  return [pscustomobject]@{ Bytes = $bytes; Latest = $latest; FileLatest = $fileLatest; WorktreeLatest = $worktreeLatest
    Links = $links; Unreadable = $unreadable; FreeBytes = $free; SharedBytes = $shared; UncheckedBytes = $unchecked; FreeTally = $tally
    EntriesByPath = $entriesByPath }
}
function Format-CleanupSize($stats) {
  if (Get-Command Format-FreeBytes -ErrorAction SilentlyContinue) { return (Format-FreeBytes $stats) }
  return "$($stats.Bytes) bytes"
}
function Add-WouldFree($stats) {
  # Only approved folders reach here. In a dry run, combine their links before deciding what would be freed.
  if ($script:plannedFreeTally -and $stats.FreeTally) { Merge-FreeTally $script:plannedFreeTally $stats.FreeTally }
  else { $script:wouldFreeBytes += [long]$stats.FreeBytes }
  $script:wouldFreeCount++
  if ($script:freedByKind -and $script:cleanupKind) {
    $script:freedByKind[$script:cleanupKind] += [long]$stats.FreeBytes
  }
}
function Get-LinkTarget($link) {
  # Where a link points, for the log only: it is never followed.
  try { $t = @((Get-Item -LiteralPath $link.FullName -Force -ErrorAction Stop).Target) | Where-Object { $_ } | Select-Object -First 1 }
  catch { $t = $null }
  if ($t) { return [string]$t }; return 'target unknown'
}
function Remove-CleanupReadable($dir, $unreadable) {
  # Remove everything except folders another account owns and the folders that lead to them. Run only after links are
  # gone and the ownership checks passed; an unreadable folder cannot be listed, so nothing in it is followed or removed.
  $keep = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($u in $unreadable) {
    for ($d = $u; $d -and $d.FullName.Length -ge $dir.FullName.Length; $d = $d.Parent) { $null = $keep.Add($d.FullName) }
  }
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push($dir)
  while ($pending.Count) {
    $next = $pending.Pop()
    if ($unreadable | Where-Object { $_.FullName -eq $next.FullName }) { continue }
    foreach ($item in @($next.EnumerateFileSystemInfos())) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "a link appeared: $($item.FullName)" }
      if ($keep.Contains($item.FullName)) { $pending.Push($item); continue }
      if (Cleanup-Paused) { throw 'PC pause is active' }
      if ($item -is [IO.DirectoryInfo]) {
        Assert-NoLinkedChildren $item.FullName
        Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
      } else { Remove-Item -LiteralPath $item.FullName -Force -ErrorAction Stop }
    }
  }
}
function Remove-CleanupLinks($links) {
  # Remove each link itself, never its target. PowerShell 5.1's Remove-Item -Recurse can follow a junction.
  foreach ($link in $links) {
    $item = Get-Item -LiteralPath $link.FullName -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    if (-not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "link was replaced: $($link.FullName)" }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    if ($item -is [IO.DirectoryInfo]) { [IO.Directory]::Delete($item.FullName, $false) } else { [IO.File]::Delete($item.FullName) }
    if (Test-Path -LiteralPath $item.FullName) { throw "link could not be removed: $($item.FullName)" }
  }
}
function Open-CleanupLock($path, $existingOnly = $false) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "lock is not a plain file: $path"
  }
  if ($existingOnly -and -not $item) { return }
  if ($existingOnly) { return [IO.File]::Open($path, 'Open', 'Read', 'None') }
  return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None')
}
function Open-ExistingCleanupLock($path, $readOnly = $false) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { throw "lock file is missing: $path" }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "lock is not a plain file: $path"
  }
  $access = if ($readOnly) { 'Read' } else { 'ReadWrite' }
  return [IO.File]::Open($path, 'Open', $access, 'None')
}
function Get-MirrorProcessStart([int]$processId) {
  if ($IsLinux) {
    # .NET converts Linux start ticks to wall time using a boot-time estimate that can differ by reader.
    $stat = [IO.File]::ReadAllText("/proc/$processId/stat")
    $fields = $stat.Substring($stat.LastIndexOf(')') + 2) -split ' '
    # Fields after the parenthesized process name start at field 3. Field 22 is the start tick.
    if ($fields[0] -in @('Z', 'X') -or $fields[19] -notmatch '\A[0-9]+\z') { throw 'no live process start tick' }
    $boot = [IO.File]::ReadAllText('/proc/sys/kernel/random/boot_id').Trim()
    return "$boot/$($fields[19])"
  }
  return [string](Get-Process -Id $processId -ErrorAction Stop).StartTime.ToUniversalTime().Ticks
}
function Read-MirrorLockOwner($mirror) {
  try {
    $owner = Get-Content -LiteralPath "$mirror.lock.owner" -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($owner.pid -gt 0 -and (Get-MirrorProcessStart $owner.pid) -ceq $owner.processStart) {
      $since = $owner.since
      if ($since -is [DateTime]) { $since = $since.ToUniversalTime().ToString('o') }
      return "PID $($owner.pid), job $($owner.job), command $($owner.command), since $since"
    }
  } catch { }
  return 'holder PID, job, command and start unavailable (no live owner record)'
}
function Open-MirrorWriterLock($mirror, $job = 'cleanup', $command = 'verify and remove kept checkout', $wait = 600, [switch]$ReportWait) {
  # Live removal still holds the same file lock from proof through removal (issue 1396). Ordinary fetches FROM
  # the mirror do not write to it. Local hardlink clones still serialize with writers.
  if ("$env:PC_MIRROR_LOCK_WAIT_SECONDS" -match '\A[0-9]{1,5}\z') { $wait = [int]$env:PC_MIRROR_LOCK_WAIT_SECONDS }
  if (-not (Test-Path -LiteralPath (Split-Path -Parent $mirror) -PathType Container)) { throw "no folder for the shared repo copy lock: $mirror" }
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($true) {
    try { $lock = [IO.File]::Open("$mirror.lock", 'OpenOrCreate', 'ReadWrite', 'None'); break }
    catch [IO.IOException] {
      if ($clock.Elapsed.TotalSeconds -ge $wait) {
        $errorInfo = [TimeoutException]::new("shared repo copy stayed locked for $wait s; $(Read-MirrorLockOwner $mirror)")
        $errorInfo.Data['failure_kind'] = 'mirror_lock_timeout'
        throw $errorInfo
      }
      if ($ReportWait) { Log 'waiting for the shared repo copy'; $ReportWait = $false }
      Wait-RunnerTiming 'mirror writer lock' 500
    }
  }
  try {
    $owner = @{
      pid = $PID
      processStart = Get-MirrorProcessStart $PID
      job = $job -replace '[\r\n]', ' '
      command = $command -replace '[\r\n]', ' '
      since = [DateTime]::UtcNow.ToString('o')
    }
    Put "$mirror.lock.owner" ($owner | ConvertTo-Json -Compress)
    # Clear while still holding the mutex, not after release. Old installed tools still contend on the same file.
    $lease = [pscustomobject]@{ Stream = $lock; OwnerPath = "$mirror.lock.owner" }
    $lease | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
      try { [IO.File]::WriteAllText($this.OwnerPath, '') } finally { $this.Stream.Dispose() }
    }
    return $lease
  } catch { $lock.Dispose(); throw }
}
function Assert-NoGitLocalState($candidate) {
  $gitDir = Join-Path $candidate '.git'
  foreach ($state in @('index.lock','HEAD.lock','packed-refs.lock','MERGE_HEAD','CHERRY_PICK_HEAD','REVERT_HEAD','BISECT_START','rebase-apply','rebase-merge','sequencer','modules')) {
    if (Test-Path -LiteralPath (Join-Path $gitDir $state)) { throw "Git holds local state: $state" }
  }
}
function Assert-NoLiveWorktree($candidate) {
  # Another live worktree can hold staged-only work under this .git; a prunable one (folder gone) shares nothing.
  if (Test-Path -LiteralPath (Join-Path $candidate '.git/worktrees')) {
    $lines = @(Read-CleanupGit @('-C',$candidate,'worktree','list','--porcelain'))
    if ($gitExit -ne 0) { throw 'checkout may be shared with another worktree' }
    # A worktree whose folder is gone is listed as prunable; it shares nothing (issue 1180 run 8). Count the live ones.
    $live = @(); $current = $null
    foreach ($line in ($lines + '')) {
      if ($line -like 'worktree *') { $current = @{ Path = $line.Substring(9); Prunable = $false } }
      elseif ($line -like 'prunable*' -and $current) { $current.Prunable = $true }
      elseif (-not $line -and $current) { if (-not $current.Prunable) { $live += $current.Path }; $current = $null }
    }
    if ($live.Count -ne 1) { throw "checkout may be shared with another worktree: $(($live | Select-Object -Skip 1) -join ', ')" }
  }
}
function Read-BoardKeepList($file) {
  # The Board's keep list (issue 1180, Nov 20): voidsworn_test\janitor_keep.txt, one exact folder path per line, # for
  # notes. A missing file is an empty list; a file that cannot be read stops the janitor rather than ignoring it.
  $item = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  if (-not $item) { return ,@() }
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Board keep list is not a plain file: $file" }
  $paths = @()
  foreach ($line in [IO.File]::ReadAllLines($file)) {
    $p = $line.Trim().TrimStart([char]0xFEFF)
    if (-not $p -or $p.StartsWith('#')) { continue }
    $paths += [IO.Path]::GetFullPath($p).TrimEnd('\', '/')
  }
  return ,$paths
}
function Get-BoardKeepReason($path) {
  # Whole-path match: the candidate is a listed path, holds one, or sits inside one. Never a partial name match.
  # Every removal path loads the list itself (the janitor and the runner's end-of-job cleanup alike; Artoo on PR 1277).
  # A list that cannot be read throws, and the caller keeps the candidate.
  if ($null -eq $script:boardKeep) {
    $script:boardKeep = Read-BoardKeepList (Join-Path $env:USERPROFILE 'Downloads/voidsworn_test/janitor_keep.txt')
  }
  if (-not $script:boardKeep.Count) { return '' }
  $full = [IO.Path]::GetFullPath($path).TrimEnd('\', '/')
  foreach ($keep in $script:boardKeep) {
    if ($full -eq $keep -or $keep.StartsWith($full + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        $full.StartsWith($keep + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($full, $keep, [StringComparison]::OrdinalIgnoreCase)) { return 'kept: on the Board keep list' }
  }
  return ''
}
function Clear-KeptCheckout($copy, $mirror, $dryRun, $now, $salvageRoot, $salvageName, $keepReason = '') {
  $candidate = $copy.FullName
  $size = 'size unavailable'; $mirrorLock = $null
  try {
    $stats = Measure-CleanupDirectory $copy -Checkout
    $size = Format-CleanupSize $stats
    $listed = Get-BoardKeepReason $candidate
    if ($listed) { throw $listed }
    if ($keepReason) { throw $keepReason }
    if ($salvageRoot -and $stats.WorktreeLatest -gt $now.AddHours(-3)) { throw 'touched in the last 3 hours' }
    Assert-NoGitLocalState $candidate
    # A live removal holds the mirror writers' lock from this history proof through the delete (Open-MirrorWriterLock).
    if (-not $dryRun) { $mirrorLock = Open-MirrorWriterLock $mirror }
    # Removal may accept ship and gen files the shared build has superseded; reuse never does.
    $state = Get-RepoCleanupState $candidate $mirror '' ([bool]$salvageRoot) $true
    Assert-NoLiveWorktree $candidate
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $reason = 'rebuildable'
    if ($salvageRoot -and ($state.Local.Count -or $state.Status.Count -ne $state.Caches.Count)) {
      if ($stats.WorktreeLatest -gt $now.AddDays(-1)) { throw 'holds local work and was touched in the last day' }
      $backup = Join-Path $salvageRoot $salvageName
      $reason = 'after checked salvage of local work'
      if (-not $dryRun) { Save-CheckoutSalvage $candidate $mirror $state $backup }
    }
    if ($state.Superseded.Count) {
      # A same-name newer build file does not prove these bytes were replaced: archive them and read them back first.
      if (-not $salvageRoot) { throw 'superseded ship or gen files need a checked archive' }
      $archive = Join-Path $salvageRoot "$salvageName`_superseded"
      if (Test-Path -LiteralPath $archive) { throw "archive destination already exists: $archive" }
      $archiveBytes = 0L
      foreach ($path in $state.Superseded) { $archiveBytes += (Get-Item -LiteralPath (Join-Path $candidate $path) -Force).Length }
      $archived = "after checked archive of $($state.Superseded.Count) superseded ship or gen files, $archiveBytes bytes before dedupe"
      $reason = if ($reason -eq 'rebuildable') { $archived } else { "$reason; $archived" }
      if (-not $dryRun) { Save-SupersededArchive $candidate $state.Superseded $archive }
    }
    if ($dryRun) { Add-WouldFree $stats; Log "kept checkout would remove ($reason): $candidate ($size)"; return }
    $current = Measure-CleanupDirectory (Get-Item -LiteralPath $candidate -Force) -Checkout
    # Include Git metadata in the final check for changes made by another process.
    if ($current.Latest -ne $stats.Latest -or $current.WorktreeLatest -ne $stats.WorktreeLatest -or
        $current.Bytes -ne $stats.Bytes) { throw 'checkout changed during the scan' }
    Remove-CleanupDirectory $copy
    Add-WouldFree $stats
    Log "kept checkout removed ($reason): $candidate ($size)"
  } catch { Log "kept checkout retained: $candidate ($size; $($_.Exception.Message))" }
  finally { if ($mirrorLock) { $mirrorLock.Dispose() } }
}
function Remove-OlderKeptRepos($board, $mirror, $dryRun = $false, $now = [DateTime]::UtcNow, $salvageRoot = '', [switch]$ownLane) {
  Assert-PlainDirectory (Get-Item -LiteralPath $board -Force)
  $lock = $null; $laneLock = $null
  try {
    if (-not $ownLane) { $laneLock = Open-CleanupLock (Join-Path $board 'repo.checkout.lock') $dryRun }
    $lock = Open-CleanupLock (Join-Path $board 'repo.cleanup.lock') $dryRun
  } catch {
    if ($laneLock) { $laneLock.Dispose() }
    Log "kept checkout scan kept: $board ($($_.Exception.Message))"
    return
  }
  try {
    $copies = @(Get-ChildItem -LiteralPath $board -Directory -Force |
      Where-Object { $_.Name -like 'repo-kept-*' } | Sort-Object LastWriteTimeUtc, CreationTimeUtc, Name -Descending)
    foreach ($copy in $copies) {
      if ($copy.Parent.FullName -ne $board) { Log "kept checkout retained: $($copy.FullName) (size unavailable; outside the board directory)"; continue }
      if ($copy -eq $copies[0]) {
        try { $stats = Measure-CleanupDirectory $copy; Log "kept checkout retained (newest): $($copy.FullName) ($(Format-CleanupSize $stats))" }
        catch { Log "kept checkout retained (newest): $($copy.FullName) (size unavailable; $($_.Exception.Message))" }
        continue
      }
      Clear-KeptCheckout $copy $mirror $dryRun $now $salvageRoot "$(Split-Path -Leaf $board)_$($copy.Name)"
    }
  } finally { if ($lock) { $lock.Dispose() }; if ($laneLock) { $laneLock.Dispose() } }
}
# Windows command line quoting, including trailing backslashes. Inputs are argument values, never shell snippets.
function Quote($value) { return '"' + ([regex]::Replace(([string]$value), '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"' }
function Invoke-BoundedMirrorGit([string[]]$words, $seconds, $step = 'mirror fetch', [switch]$NativeGit, [UInt64]$MemoryLimitBytes) {
  $gitSpan = Start-RunnerTiming $(if ($step -ceq 'branch push') { 'branch push' } else { 'mirror git' })
  try {
  $exe = 'git.exe'
  $windows = [Environment]::OSVersion.Platform -eq 'Win32NT'
  if (-not $windows) { $exe = @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source }
  if ($test -and $env:PC_TEST_GIT -and -not $NativeGit) { $exe = $env:PC_TEST_GIT }
  $argLine = ($words | ForEach-Object { Quote $_ }) -join ' '
  if ($windows) {
    # The existing watchdog's Job Object stops Git and its children before unlocking.
    . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
    Initialize-RunTree
    $target = (Get-Command -Name $exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $command = (Quote $target) + ' ' + $argLine
    if ($target -match '\.(bat|cmd)$') { $command = (Quote $env:ComSpec) + ' /d /s /c "' + $command + '"' }
    $spool = Join-Path (Get-ScratchParent) ('mirror-git-' + [guid]::NewGuid().ToString('N'))
    $stdout = "$spool.stdout"
    $stderr = "$spool.stderr"
    try {
      $tree = [RunnerStep]::new($command, (Get-Location).Path, $stdout, $stderr, $null, $MemoryLimitBytes)
      $proc = $null
      try {
        $proc = [Diagnostics.Process]::GetProcessById($tree.Pid)
        $null = $proc.Handle
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $tree.Resume()
        while ($tree.ReadUsage().Active -and $clock.Elapsed.TotalSeconds -lt $seconds) { Start-Sleep -Milliseconds 50 }
      } finally {
        try {
          $stopped = [bool]$tree.ReadUsage().Active
          if ($stopped) { Stop-StepTree $tree "$spool.kill" $step | ForEach-Object { Write-Host $_ } }
          $code = if ($stopped) { 124 } else { $proc.ExitCode }
        } finally {
          $tree.Dispose()
          if ($proc) { $proc.Dispose() }
        }
      }
      $lines = @(Get-Content -LiteralPath $stdout, $stderr)
    } finally {
      # Issue 4276: these three files used to stay in TEMP after every call. The kill lines are already on the host.
      # Best effort, so a file still held by a scanner never replaces Git's own result or error.
      Remove-Item -LiteralPath $stdout, $stderr, "$spool.kill" -Force -ErrorAction SilentlyContinue
    }
    return @{ Code = $code; Lines = $lines }
  }
  $start = New-Object Diagnostics.ProcessStartInfo
  $start.FileName = $exe; $start.Arguments = $argLine; $start.UseShellExecute = $false
  $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
  $proc = [Diagnostics.Process]::Start($start)
  try {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $stdout = $proc.StandardOutput.ReadToEndAsync()
    $stderr = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit($seconds * 1000)) {
      $proc.Kill($true)
      if (-not $proc.WaitForExit(5000)) { throw "could not stop timed-out $step" }
      return @{ Code = 124; Lines = @() }
    }
    $left = [int][Math]::Max(0, $seconds * 1000 - $clock.ElapsedMilliseconds)
    if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), $left)) {
      return @{ Code = 124; Lines = @() }
    }
    return @{ Code = $proc.ExitCode; Lines = @($stdout.Result, $stderr.Result) }
  } finally { $proc.Dispose() }
  } finally { Stop-RunnerTiming $gitSpan }
}
function Get-MirrorTempPacks($mirror, [switch]$Repack) {
  $pack = $mirror
  foreach ($part in @('', 'objects', 'pack')) {
    if ($part) { $pack = Join-Path $pack $part }
    if (-not (Test-Path -LiteralPath $pack)) { return }
    Assert-PlainDirectory (Get-Item -LiteralPath $pack -Force)
  }
  $files = @(Get-ChildItem -LiteralPath $pack -File -Force -Filter 'tmp_pack_*' -ErrorAction Stop |
    Where-Object Name -clike 'tmp_pack_*')
  if ($Repack) {
    $files += @(Get-ChildItem -LiteralPath $pack -File -Force -Filter '.tmp-*-pack-*' -ErrorAction Stop |
      Where-Object Name -cmatch '\A\.tmp-[0-9]+-pack-[0-9a-f]{40}(?:[0-9a-f]{24})?\.(?:pack|idx|rev|bitmap|mtimes|promisor)\z')
  }
  $files | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
}
function Open-UnusedGitTempPack($file) {
  Assert-PlainDirectory $file.Directory
  $file.Refresh()
  if (-not $file.Exists -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'temporary pack is missing or linked'
  }
  # On Windows, deny readers and writers while allowing our own unlink. This also checks other hard links.
  $share = if ([Environment]::OSVersion.Platform -eq 'Win32NT') { [IO.FileShare]::Delete } else { [IO.FileShare]::None }
  return [IO.File]::Open($file.FullName, 'Open', 'Read', $share)
}
function Remove-FailedGitTempPacks($mirror, [string[]]$before, $operation) {
  $left = @()
  foreach ($file in @(Get-MirrorTempPacks $mirror -Repack:($operation -ceq 'repack'))) {
    if ($file.Name -in $before) { continue }
    try {
      $keep = Get-BoardKeepReason $file.FullName
      if ($keep) { throw $keep }
      $handle = Open-UnusedGitTempPack $file
      try { Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop }
      finally { $handle.Dispose() }
      $name = if ($operation -eq 'fetch') { $file.Name } else { $file.FullName }
      Log "removed failed $operation temporary pack $name"
    } catch {
      Log "kept failed $operation temporary pack $($file.FullName): $($_.Exception.Message)"
      $left += $file.FullName
    }
  }
  return $left
}
function Get-NightlyMirrorPacks($mirror) {
  $dir = $mirror
  foreach ($part in @('objects', 'pack')) {
    $dir = Join-Path $dir $part
    if (-not (Test-Path -LiteralPath $dir)) { return }
    Assert-PlainDirectory (Get-Item -LiteralPath $dir -Force)
  }
  foreach ($pack in Get-ChildItem -LiteralPath $dir -File -Force -Filter 'pack-*.pack' -ErrorAction Stop) {
    if ($pack.Name -cnotmatch '\Apack-[0-9a-f]{40}(?:[0-9a-f]{24})?\.pack\z') { continue }
    foreach ($ext in @('.pack','.idx','.keep','.mtimes','.promisor','.rev','.bitmap')) {
      $path = Join-Path $dir ($pack.BaseName + $ext)
      $file = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
      if (($file -and ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint))) -or
          (-not $file -and $ext -in @('.pack','.idx'))) { throw "pack or companion is missing or linked: $path" }
    }
    $pack
  }
}
function Get-MirrorFileTrailer($file, [int]$bytes) {
  $stream = [IO.File]::Open($file, 'Open', 'Read', 'Read')
  try {
    $null = $stream.Seek(-$bytes, 'End')
    $tail = New-Object byte[] $bytes
    if ($stream.Read($tail, 0, $bytes) -ne $bytes) { throw "could not read pack checksum: $file" }
    return [BitConverter]::ToString($tail).Replace('-','').ToLowerInvariant()
  } finally { $stream.Dispose() }
}
function Initialize-MirrorLinkSwap {
  if ('VoidswornMirrorLinkSwap' -as [type]) { return }
  # NTFS read-only attributes belong to the file, not the link. A normal File.Replace or Delete cannot
  # handle these pack links without clearing the flag on the shared source.
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
public static class VoidswornMirrorLinkSwap {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool SetFileInformationByHandle(SafeFileHandle handle, int info, byte[] buffer, int length);
  static void Set(string path, int info, byte[] buffer) {
    using (var handle = CreateFileW(@"\\?\" + path, 0x10000, 7, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
      if (handle.IsInvalid || !SetFileInformationByHandle(handle, info, buffer, buffer.Length))
        throw new Win32Exception(Marshal.GetLastWin32Error());
    }
  }
  public static void Replace(string link, string target) {
    byte[] name = Encoding.Unicode.GetBytes(target);
    int lengthOffset = 2 * IntPtr.Size;
    byte[] data = new byte[lengthOffset + 4 + name.Length + 2];
    BitConverter.GetBytes(0x41).CopyTo(data, 0); // Replace existing, even read-only.
    BitConverter.GetBytes(name.Length).CopyTo(data, lengthOffset);
    name.CopyTo(data, lengthOffset + 4);
    Set(link, 22, data); // FileRenameInfoEx
  }
  public static void Unlink(string link) {
    Set(link, 21, BitConverter.GetBytes(0x13)); // FileDispositionInfoEx: delete this name, ignore read-only.
  }
}
'@ -ErrorAction Stop
}
function Set-NightlyMirrorBaseLink($mirror, $base) {
  # Both writers are locked. Install the index first so an interrupted install cannot expose an unindexed pack.
  $dir = Join-Path $mirror 'objects/pack'
  $null = [IO.Directory]::CreateDirectory($dir)
  Assert-PlainDirectory (Get-Item -LiteralPath $dir -Force)
  foreach ($ext in @('.idx','.pack')) {
    $name = $base.BaseName + $ext
    $source = Join-Path $base.DirectoryName $name
    $target = Join-Path $dir $name
    $existing = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
    if (-not $existing) {
      $null = New-Item -ItemType HardLink -Path $target -Target $source -ErrorAction Stop
      continue
    }
    if ($existing -isnot [IO.FileInfo] -or ($existing.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "base pack path is not a plain file: $target"
    }
    $sourceId = Get-FileIdentity $source
    $targetId = Get-FileIdentity $target
    if (-not $sourceId -or -not $targetId) { throw "cannot read base pack file identity: $target" }
    if ($sourceId.Id -eq $targetId.Id -or $ext -eq '.idx') { continue }
    # Git names a pack by its checksum. Replace an independent copy only when both trailers and lengths agree.
    $hash = $base.BaseName.Substring(5)
    if ($existing.Length -ne $base.Length -or (Get-MirrorFileTrailer $source ($hash.Length / 2)) -cne $hash -or
        (Get-MirrorFileTrailer $target ($hash.Length / 2)) -cne $hash) { throw "base pack checksum differs: $target" }
    $link = Join-Path $dir ('janitor-base-' + [guid]::NewGuid().ToString('N'))
    $windows = [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
    if ($windows) { Initialize-MirrorLinkSwap }
    try {
      $null = New-Item -ItemType HardLink -Path $link -Target $source -ErrorAction Stop
      if ($windows) { [VoidswornMirrorLinkSwap]::Replace($link, $target) }
      else { [IO.File]::Replace($link, $target, [NullString]::Value) }
    } finally {
      if ([IO.File]::Exists($link)) {
        if ($windows) { [VoidswornMirrorLinkSwap]::Unlink($link) }
        else { [IO.File]::Delete($link) }
      }
    }
  }
}
function Set-NightlyMirrorBaseKeep($dir, $name) {
  $path = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($name) + '.keep')
  # A later manual Git GC must also leave this pack alone, even when another pack is larger.
  if ([IO.File]::Exists($path)) { return }
  $stream = [IO.File]::Open($path, 'CreateNew', 'Write', 'None')
  try {
    $bytes = [Text.Encoding]::ASCII.GetBytes("Voidsworn nightly shared base`n")
    $stream.Write($bytes, 0, $bytes.Length)
  } finally { $stream.Dispose() }
}
function Invoke-NightlyMirrorRepack($mirror, [int]$seconds, [UInt64]$memoryLimitBytes, [string[]]$keepPacks) {
  # The janitor holds the mirror writer lock from this snapshot through cleanup.
  $before = @(Get-MirrorTempPacks $mirror -Repack | ForEach-Object { $_.Name })
  # Git rolls up only the selected packs. It excludes objects in the retained packs, keeps unreachable objects,
  # reuses existing deltas and skips new delta searches. Git installs the output before unlinking any input.
  $words = @('--git-dir',$mirror,'-c','pack.threads=1','-c','pack.compression=1',
    'repack','-a','-d','-k','-n','--local','--window=0','--no-pack-kept-objects','--no-write-bitmap-index')
  $words += @($keepPacks | ForEach-Object { "--keep-pack=$_" })
  $result = $null
  try { $result = Invoke-BoundedMirrorGit $words $seconds 'nightly git repack' -MemoryLimitBytes $memoryLimitBytes }
  finally {
    if (-not $result -or $result.Code -ne 0) { $null = Remove-FailedGitTempPacks $mirror $before 'repack' }
  }
  return $result
}
function Invoke-NightlyMirrorGc($mirror, [int]$seconds, [UInt64]$memoryLimitBytes) {
  $before = @(Get-MirrorTempPacks $mirror | ForEach-Object Name)
  $words = @('-c','pack.windowMemory=512m','-c','pack.threads=1') + @(Get-MirrorGcArgs $mirror)
  $result = $null
  try { $result = Invoke-BoundedMirrorGit $words $seconds 'nightly git gc' -MemoryLimitBytes $memoryLimitBytes }
  finally {
    if (-not $result -or $result.Code -ne 0) { $null = Remove-FailedGitTempPacks $mirror $before 'gc' }
  }
  return $result
}
function Invoke-MirrorFetch($mirror, $from, [string[]]$refspecs, $seconds, [switch]$Prune, [switch]$NativeGit,
    [string[]]$Tips, [switch]$NoWriteFetchHead) {
  # Called under the mirror writer lock. Once the Git tree has stopped, only this attempt's new pack files can go.
  $before = @(Get-MirrorTempPacks $mirror | ForEach-Object { $_.Name })
  $words = @('--git-dir',$mirror,'-c','http.lowSpeedLimit=1000','-c','http.lowSpeedTime=60',
    '-c','fetch.writeCommitGraph=false','fetch','--no-auto-maintenance','--no-tags','--no-prune-tags','--refmap=')
  $words += if ($Prune) { '--prune' } else { '--no-prune' }
  if ($NoWriteFetchHead) { $words += '--no-write-fetch-head' }
  foreach ($tip in $Tips) { $words += "--negotiation-tip=$tip" }
  $result = $null
  try { $result = Invoke-BoundedMirrorGit ($words + @($from) + $refspecs) $seconds -NativeGit:$NativeGit }
  finally {
    if (-not $result -or $result.Code -ne 0) {
      $left = @(Remove-FailedGitTempPacks $mirror $before 'fetch')
      if ($result -and $left.Count) { throw "could not remove failed fetch temporary pack(s); not retrying: $($left -join ', ')" }
    }
  }
  return $result
}
function Get-JobMirrorRefspecs([string[]]$Branches, $destination = 'refs/heads') {
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($branch in $Branches) {
    if ($branch -and $seen.Add($branch)) { "+refs/heads/${branch}:${destination}/$branch" }
  }
}
function Get-ExactMirrorHeads($mirror, $source, [string[]]$branches, $seconds, [switch]$NativeGit) {
  $refs = @($branches | ForEach-Object { "refs/heads/$_" })
  $result = Invoke-BoundedMirrorGit (@('--git-dir',$mirror,'-c','http.lowSpeedLimit=1000','-c','http.lowSpeedTime=60',
      'ls-remote','--refs',$source) + $refs) $seconds 'list job refs' -NativeGit:$NativeGit
  $heads = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($line in ($result.Lines -split '\r?\n')) {
    if ($line -cmatch '^([a-f0-9]{40,64})\trefs/heads/(.+)$' -and $Matches[2] -cin $branches) {
      $heads[$Matches[2]] = $Matches[1]
    }
  }
  return @{ Code = $result.Code; Lines = $result.Lines; Heads = $heads }
}
function Get-LocalMirrorTips($mirror, [string[]]$branches) {
  foreach ($branch in $branches) {
    $tip = @(Git @('--git-dir',$mirror,'rev-parse','--quiet','--verify',"refs/heads/$branch"))
    if ($gitExit -eq 0 -and $tip.Count) { $tip[0] }
  }
}
function Receive-JobMirror($mirror, $source, [string[]]$branches, [string[]]$required, $attempts = 3) {
  # The caller owns the writer lock through object transfer and the ref snapshot. Retry transport failures only.
  if (-not (Test-Path -LiteralPath (Join-Path $mirror 'HEAD'))) {
    Must-Git @('init','-q','--bare',$mirror)
    Must-Git @('--git-dir',$mirror,'config','remote.origin.url',$source)
    Must-Git @('--git-dir',$mirror,'symbolic-ref','HEAD','refs/heads/main')
  }
  $url = @(Git @('--git-dir',$mirror,'remote','get-url','origin'))
  if ($gitExit -ne 0 -or $url[0] -cne $source) { throw 'shared repo copy has an unexpected origin; kept unchanged' }
  $seconds = 180; $delay = 120
  if ($test -and $env:PC_TEST_MIRROR_FETCH_SECONDS) { $seconds = [int]$env:PC_TEST_MIRROR_FETCH_SECONDS }
  if ($test -and $env:PC_TEST_RETRY_SECONDS) { $delay = [int]$env:PC_TEST_RETRY_SECONDS }
  for ($attempt = 1; $attempt -le $attempts; $attempt++) {
    $result = Get-ExactMirrorHeads $mirror 'origin' $branches $seconds
    if ($result.Code -eq 0) {
      foreach ($branch in $required) {
        if (-not $result.Heads.ContainsKey($branch)) { throw "required branch origin/$branch is missing; no agent started" }
      }
      $present = @($branches | Where-Object { $result.Heads.ContainsKey($_) })
      Log "prepare exact-ref fetch $attempt/$($attempts): $($present -join ', ')"
      $result = Invoke-MirrorFetch $mirror 'origin' @(Get-JobMirrorRefspecs $present) $seconds -Tips @(Get-LocalMirrorTips $mirror $branches)
    }
    Write-GitLog $result.Lines
    if ($result.Code -eq 0) {
      $tips = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal)
      foreach ($branch in $branches) {
        if ($branch -cnotin $present) { Must-Git @('--git-dir',$mirror,'update-ref','-d',"refs/heads/$branch"); continue }
        $tip = @(Git @('--git-dir',$mirror,'rev-parse','--verify',"refs/heads/$branch"))[0]
        if ($gitExit -ne 0 -or $tip -cnotmatch '\A[0-9a-f]{40,64}\z') { throw "could not pin origin/$branch" }
        $tips.Add($branch, $tip)
      }
      return @{ tips = $tips; fetchAttempts = $attempt }
    }
    $reason = if ($result.Code -eq 124) { "timed out after $seconds s" } else { "exit $($result.Code)" }
    if ($attempts -eq 1) { throw "mirror fetch failed ($reason)" }
    if ($attempt -eq $attempts) { throw "mirror fetch failed after $attempts attempts ($reason); see git_log.txt" }
    Log "mirror fetch attempt $attempt/$attempts failed ($reason); retry in $delay seconds"
    Wait-RunnerTiming 'mirror fetch retry' ($delay * 1000)
  }
}
function Update-SharedMirror($mirror, $source, $job, $attempts = 1, $wait = 1800, [switch]$ReportWait,
    [string[]]$Branches, [string[]]$Required) {
  if ($Branches.Count) {
    $lock = Open-MirrorWriterLock $mirror $job 'git fetch requested refs from origin' $wait -ReportWait:$ReportWait
    try { return (Receive-JobMirror $mirror $source $Branches $Required $attempts).tips }
    finally { $lock.Dispose() }
  }
  $seconds = 180; $delay = 120
  if ($test -and $env:PC_TEST_MIRROR_FETCH_SECONDS) { $seconds = [int]$env:PC_TEST_MIRROR_FETCH_SECONDS }
  if ($test -and $env:PC_TEST_RETRY_SECONDS) { $delay = [int]$env:PC_TEST_RETRY_SECONDS }
  for ($attempt = 1; $attempt -le $attempts; $attempt++) {
    $lock = Open-MirrorWriterLock $mirror $job 'git fetch --prune origin' $wait -ReportWait:$ReportWait
    try {
      if (-not (Test-Path -LiteralPath (Join-Path $mirror 'HEAD'))) {
        Must-Git @('init','-q','--bare',$mirror)
        Must-Git @('--git-dir',$mirror,'remote','add','--mirror=fetch','origin',$source)
      }
      $url = @(Git @('--git-dir',$mirror,'remote','get-url','origin'))
      if ($gitExit -ne 0 -or $url[0] -ne $source) { throw 'shared repo copy has an unexpected origin; kept unchanged' }
      $fetch = Invoke-MirrorFetch $mirror 'origin' @('+refs/heads/*:refs/heads/*','+refs/tags/*:refs/tags/*') $seconds -Prune
      if ($fetch.Code -eq 0) { Must-Git @('--git-dir',$mirror,'symbolic-ref','HEAD','refs/heads/main') }
    } finally { $lock.Dispose() }
    Write-GitLog $fetch.Lines
    if ($fetch.Code -eq 0) { return }
    $reason = if ($fetch.Code -eq 124) { "timed out after $seconds s" } else { "exit $($fetch.Code)" }
    if ($attempt -lt $attempts) {
      Log "mirror fetch attempt $attempt/$attempts failed ($reason); lock released, retry in $delay seconds"
      Wait-RunnerTiming 'mirror fetch retry' ($delay * 1000)
    } else {
      if (-not $script:out) { $fetch.Lines | ForEach-Object { Write-Host $_ } }
      if ($attempts -eq 1) { throw "mirror fetch failed ($reason)" }
      throw "mirror fetch failed after $attempts attempts ($reason); see git_log.txt"
    }
  }
}
function Copy-PreparedGitObjects($fromGitDir, $toGitDir, [string[]]$tips, [string[]]$known = @()) {
  $missing = @(foreach ($tip in $tips) {
    if (-not $tip) { continue }
    $null = Git @('--git-dir',$toGitDir,'cat-file','-e',"${tip}^{commit}")
    if ($gitExit -ne 0) { $tip }
  })
  if (-not $missing.Count) { return }
  # New clones already hardlink the mirror. Reused checkouts get only the missing history, with no alternate and no
  # second fetch. Git installs the immutable pack and index atomically. The revision input contains only ASCII SHAs.
  $inputRevs = $missing + @($known | Where-Object { $_ } | ForEach-Object { "^$_" })
  Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $toGitDir 'objects') -Force)
  $packs = Join-Path $toGitDir 'objects/pack'
  Assert-PlainDirectory (Get-Item -LiteralPath $packs -Force)
  $start = New-Object Diagnostics.ProcessStartInfo
  $start.FileName = @(Get-Command git -CommandType Application -ErrorAction Stop)[0].Source
  $start.Arguments = (@('--git-dir',$fromGitDir,'pack-objects','--quiet','--revs','--non-empty',(Join-Path $packs 'pack')) | ForEach-Object { Quote $_ }) -join ' '
  $start.UseShellExecute = $false
  $start.RedirectStandardInput = $true; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
  $proc = [Diagnostics.Process]::Start($start)
  try {
    $stdout = $proc.StandardOutput.ReadToEndAsync(); $stderr = $proc.StandardError.ReadToEndAsync()
    # The PowerShell pipeline sends CRLF to native stdin on Windows. pack-objects expects literal LF revisions.
    $bytes = [Text.Encoding]::ASCII.GetBytes(($inputRevs -join "`n") + "`n")
    $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
    $proc.StandardInput.BaseStream.Close()
    if (-not $proc.WaitForExit(180000)) { $proc.Kill(); $proc.WaitForExit(); throw 'local object transfer timed out' }
    if ($proc.ExitCode -ne 0) { throw "local object transfer failed (git exit $($proc.ExitCode)): $($stderr.Result.Trim())" }
    $pack = $stdout.Result.Trim()
  } finally { $proc.Dispose() }
  foreach ($tip in $missing) { Must-Git @('--git-dir',$toGitDir,'cat-file','-e',"${tip}^{commit}") }
  Log "prepared local objects: $pack"
}
function Preserve-LastPublication($repo, $mirror) {
  $receipt = Get-Item -LiteralPath (Join-Path (Split-Path -Parent $repo) 'repo.published-tip.txt') -Force -ErrorAction SilentlyContinue
  if ($receipt -isnot [IO.FileInfo] -or ($receipt.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      -not (Test-Path -LiteralPath (Join-Path $repo '.git') -PathType Container)) { return }
  try {
    Assert-PlainDirectory $receipt.Directory
    $tip = Read $receipt.FullName
    if ($tip -cnotmatch '\A[0-9a-f]{40,64}\z') { return }
    Assert-PlainDirectory (Get-Item -LiteralPath $repo -Force)
    $gitDir = Join-Path $repo '.git'
    Assert-PlainDirectory (Get-Item -LiteralPath $gitDir -Force)
    Assert-NoGitLocalState $repo
    $null = Git @('--git-dir',$gitDir,'cat-file','-e',"${tip}^{commit}")
    if ($gitExit -ne 0) { return }
    # The just-fetched main is often absent from the old checkout. Packing with no common base copied its entire
    # history back into the mirror. Let local Git negotiate against all the mirror's refs, including older main history.
    $fetch = Invoke-MirrorFetch $mirror $gitDir @("+${tip}:refs/voidsworn/published/$tip") 180 -NativeGit -NoWriteFetchHead
    Write-GitLog $fetch.Lines
    if ($fetch.Code -ne 0) { throw "local publication fetch exited $($fetch.Code); see git_log.txt" }
  } catch { Log "could not preserve previously confirmed publication $tip; ordinary checkout preservation still applies: $($_.Exception.Message)" }
}
function Initialize-LookBenchCheckout($checkout, $mirror, $source, [string[]]$extra = @()) {
  $gitDir = Join-Path $checkout '.git'
  $alternate = Join-Path $gitDir 'objects/info/alternates'
  if ((Test-Path -LiteralPath $gitDir) -and -not (Test-Path -LiteralPath $alternate)) { return }

  # Stage beside the checkout so a failed or interrupted clone never becomes the active repo.
  $checkout = [IO.Path]::GetFullPath($checkout)
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $checkout))
  $stage = "$checkout-seed-$([guid]::NewGuid().ToString('N'))"
  $hasMirror = Test-Path -LiteralPath (Join-Path $mirror 'HEAD')
  if ($hasMirror) {
    $step = 'look bench local clone'
    $lock = Open-MirrorWriterLock $mirror 'look bench' $step
    try {
      $hasMirror = Test-Path -LiteralPath (Join-Path $mirror 'HEAD')
      if ($hasMirror) {
        # Explicit --local hardlinks the immutable objects. Bound the locked step even if disk I/O hangs.
        $clone = Invoke-BoundedMirrorGit @('-c','core.autocrlf=false','-c','core.longpaths=true','clone','-q','--local','--no-checkout',
          '--no-tags','--single-branch','--origin','origin',$mirror,$stage) 180 $step -NativeGit
      }
    } finally { $lock.Dispose() }
  }
  if ($hasMirror) {
    $clone.Lines | ForEach-Object { Write-Host $_ }
    if ($clone.Code -eq 124) { throw "$step timed out after 180 s" }
    if ($clone.Code -ne 0) { throw "$step failed (git exit $($clone.Code))" }
    if (Test-Path -LiteralPath (Join-Path $stage '.git/objects/info/alternates')) {
      throw 'the shared mirror has alternates; the staged bench checkout was not installed'
    }
    # Keep the objects, not the mirror's branch refs. Only the requested bench pins will be stored.
    Must-Git @('-C',$stage,'remote','remove','origin')
    Must-Git @('-C',$stage,'update-ref','-d','HEAD')
  } else {
    # The bench can still run before any lane has built the mirror.
    Must-Git @('init','-q',$stage)
  }
  Must-Git @('-C',$stage,'config','core.autocrlf','false')
  Must-Git @('-C',$stage,'config','core.longpaths','true')
  Must-Git @('-C',$stage,'config','remote.origin.url',$source)
  Must-Git (@('-C',$stage,'sparse-checkout','set','--cone','godot','tools') + $extra)
  if (Test-Path -LiteralPath $checkout) {
    # Keep the old alternate-based checkout and its worktree intact. Never use it for new pins.
    $kept = "$checkout-kept-$([guid]::NewGuid().ToString('N'))"
    [IO.Directory]::Move($checkout, $kept)
    Write-Host "kept previous look bench checkout at $kept"
  }
  [IO.Directory]::Move($stage, $checkout)
}
function Get-LookBenchPin($ref, $checkout, $source) {
  if ($ref -match '\A[0-9a-fA-F]{4,40}\z') {
    $sha = @(Git @('-C',$checkout,'rev-parse','--verify','--quiet',"${ref}^{commit}"))
    if ($gitExit -eq 0) { return $sha[0] }
    if ($ref.Length -eq 40) { return $ref.ToLowerInvariant() }
  }
  # Refresh just the requested names against origin. The bench deliberately never updates the shared mirror.
  $refs = if ($ref -match '\A(?:refs/remotes/)?origin/(.+)\z') { @("refs/heads/$($Matches[1])") }
          elseif ($ref -match '\Arefs/(?:heads|tags)/') { @($ref) }
          else { @("refs/heads/$ref","refs/tags/$ref") }
  foreach ($name in $refs) { Must-Git @('check-ref-format',$name) }
  $names = @($refs) + @($refs | Where-Object { $_.StartsWith('refs/tags/') } | ForEach-Object { "${_}^{}" })
  $rows = @(Git (@('-c','http.lowSpeedLimit=1000','-c','http.lowSpeedTime=60','ls-remote','--exit-code',$source) + $names))
  if ($gitExit -ne 0) { throw "cannot resolve look bench ref $ref at origin (git exit $gitExit)" }
  foreach ($name in $refs) {
    foreach ($wanted in @("${name}^{}", $name)) {
      foreach ($row in $rows) {
        $sha, $advertised = $row -split "`t", 2
        if ($advertised -ceq $wanted -and $sha -match '\A[0-9a-f]{40}\z') { return $sha }
      }
    }
  }
  throw "origin did not report an exact match for look bench ref $ref"
}
function Fetch-LookBenchPin($checkout, $mirror, $source, $pin, $slot, [switch]$PreferLocal) {
  $destination = "refs/look-bench/$slot"
  if ($PreferLocal) {
    $null = Git @('-C',$checkout,'cat-file','-e',"${pin}^{commit}")
    if ($gitExit -eq 0) {
      Must-Git @('-C',$checkout,'update-ref',$destination,$pin)
      return
    }
  }
  $null = Git @('--git-dir',$mirror,'cat-file','-e',"${pin}^{commit}")
  if ($gitExit -eq 0) { $from = $mirror }
  else {
    $null = Git @('-C',$checkout,'cat-file','-e',"${pin}^{commit}")
    if ($gitExit -eq 0) {
      Must-Git @('-C',$checkout,'update-ref',$destination,$pin)
      return
    }
    $from = $source
  }
  # A mirror miss fetches only this pin into the bench checkout. It never becomes a shared writer.
  Write-Host "look bench $slot $pin from $from"
  Must-Git @('-C',$checkout,'-c','http.lowSpeedLimit=1000','-c','http.lowSpeedTime=60','fetch',
    '--no-tags','--no-prune','--no-prune-tags','--no-auto-maintenance','--no-write-fetch-head',$from,"+${pin}:${destination}")
  Must-Git @('-C',$checkout,'cat-file','-e',"${pin}^{commit}")
}
# Final reporting is best effort. Start validation and claiming must fail closed.
function Invoke-Gh($method, $endpoint, $payload = $null, $pages = $false) {
  $script:ghOK = $false
  $script:ghError = ''
  try {
    $exe = 'gh'
    if ($test) {
      if (-not $env:PC_TEST_GH) { Log 'GitHub status skipped: test has no fake gh'; return '' }
      $exe = $env:PC_TEST_GH
    }
    $command = Get-Command $exe -ErrorAction SilentlyContinue
    if (-not $command -and -not $test) {
      # Chain windows opened before installation still have the old PATH.
      foreach ($install in @(
        @{ root = $env:ProgramFiles; relative = 'GitHub CLI/gh.exe' },
        @{ root = $env:LOCALAPPDATA; relative = 'Programs/GitHub CLI/gh.exe' }
      )) {
        if (-not $install.root) { continue }
        $candidate = Join-Path $install.root $install.relative
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
          $exe = $candidate
          $command = Get-Command $exe -ErrorAction SilentlyContinue
          if ($command) { break }
        }
      }
    }
    if (-not $command -and $script:boardReadOnly -and -not $test -and $method -eq 'GET') {
      # The public board audit works before gh is installed. Claims always require authenticated gh.
      if (-not $script:ghMissingLogged) {
        Log 'GitHub CLI gh is missing: claims will fail closed; this read-only audit uses public REST'
        $script:ghMissingLogged = $true
      }
      $items = @(); $page = 1
      do {
        $url = "https://api.github.com/repos/rcbailey12/voidsworn/$endpoint"
        if ($pages) { $url += "&page=$page" }
        $reply = Invoke-RestMethod -UseBasicParsing -TimeoutSec 30 -Headers @{ 'User-Agent' = 'voidsworn-runner-board-audit' } -Uri $url
        if (-not $pages) { $script:ghOK = $true; return (ConvertTo-Json -InputObject $reply -Depth 30) }
        $items += @($reply); $page++
      } while (@($reply).Count -eq 100)
      $script:ghOK = $true
      return ('[' + (ConvertTo-Json -InputObject @($items) -Depth 30 -Compress) + ']')
    }
    if (-not $command) { throw 'GitHub CLI gh is missing; install it and run gh auth login before starting PC jobs' }
    if ($command.CommandType -eq 'Application') { $exe = $command.Source }
    if ($script:ghExeLogged -ne $exe) { Log "GitHub CLI: $exe"; $script:ghExeLogged = $exe }
    $route = if ($endpoint -ceq 'user' -and $method -eq 'GET') { 'user' } else { "repos/rcbailey12/voidsworn/$endpoint" }
    $words = @('api','--method',$method,$route)
    if ($pages) { $words += @('--paginate','--slurp') }
    if ($null -ne $payload) {
      $file = Join-Path $out 'github_payload.json'
      Put $file ($payload | ConvertTo-Json -Depth 8)
      $words += @('--input',$file)
    }
    $ea = $ErrorActionPreference
    try {
      $ErrorActionPreference = 'Continue'
      $lines = @(& $exe @words 2>&1); $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $ea }
    if ($code -ne 0) { throw "exit $code $($lines -join ' ')" }
    $script:ghOK = $true
    return ($lines -join "`n")
  } catch { $script:ghError = $_.Exception.Message; Log "WARNING: GitHub status $method $endpoint failed: $script:ghError"; return '' }
}
function Status-Body($s, $label, $code, [hashtable]$diagnostic = $null) {
  $g = $s.github
  $branch = $s.branch
  $checkpoint = ''
  if ($label -eq 'partial') {
    if ($s.reason -eq 'usage limit') {
      $label = 'partial: usage limit'
      if ($s.checkpoint_branch) {
        $branch = $s.checkpoint_branch
        $checkpoint = if ($s.draft_pr) { "`n- Checkpoint: unfinished draft PR #$($s.draft_pr); not a delivery" }
          else { "`n- Checkpoint: branch saved, draft PR not verified; not a delivery" }
      } else { $checkpoint = "`n- Checkpoint: no new push confirmed; not a delivery" }
    }
    else { $branch += '-partial' }
  }
  if ($s.review_comment -cmatch '\Ahttps://github\.com/rcbailey12/voidsworn/pull/[1-9][0-9]*#issuecomment-[1-9][0-9]*\z') {
    $checkpoint = "`n- Review: $($s.review_comment)"
  }
  $commit = $s.commit; if (-not $commit) { $commit = $g.start_commit }
  $reason = Public-RunnerText $s.status $s.reason $code
  $failure = ''
  $agentTree = if ($s.agent_tree -ceq 'verified_empty' -and $s.status -in @('failed','partial')) {
    "`n- Agent process tree: verified empty. See result.txt for cleanup."
  } else { '' }
  # Accept only known step and log names and a numeric exit. Never read the state's local failure_detail.
  if ($diagnostic) {
    $step = $diagnostic.step
    if ($step -cnotin @('runner','init','announce','checkout','base','fetch','preflight','space','hashcheck','scratch','agent-run','checks-run',
        'model','effort','check-conflicts','usage-draft-check','setup','prepare brief','agent','agent setup',
        'spend accounting','standing checks','parity','local smoke','delivery guard','commit','push','confirm push','delivery verification',
        'finish')) { $step = 'runner' }
    $log = $diagnostic.log
    if ($log -cnotmatch '\A(?:result|log|stderr|preflight_log|git_log|push|checks|checks_node|checks_parity)\.txt\z') { $log = 'result.txt' }
    $exitCode = $diagnostic.exitCode
    if ($exitCode -notmatch '\A-?[0-9]{1,10}\z') { $exitCode = 14 }
    $failure = "`n- Failed step: $step (exit $exitCode)`n- Log: $log"
    if ($step -eq 'checkout' -and $diagnostic.renameHeld) {
      $holders = @($diagnostic.checkoutHolders | Where-Object { $_ -match '\APID [1-9][0-9]{0,9} [A-Za-z0-9_.-]{1,64}\.exe\z' } | Select-Object -First 12)
      $summary = if ($holders.Count) { $holders -join ', ' } else { 'Handle could not name a holder' }
      $failure += "`n- Checkout rename held: $summary"
    }
  }
  return @"
$($g.marker)
Runner status: $label

- Seat: $($g.seat)
- Run: $($s.run)
- Lane: $($g.lane)
- Branch: $branch
- Started (UTC): $($g.started)
- Ceiling: $($g.ceiling) seconds
- Last commit: $commit
- How to resume: $($g.resume)
- Finished (UTC): $($s.finished)
- Result: $reason$checkpoint$failure$agentTree
"@
}
function Require-Gh($method, $endpoint, $payload = $null, $pages = $false) {
  $raw = Invoke-Gh $method $endpoint $payload $pages
  if (-not $script:ghOK) { throw "cannot validate or claim job: $method $endpoint failed ($script:ghError); no agent started" }
  try { return (ConvertFrom-Json $raw) }
  catch { throw "cannot validate or claim job: invalid JSON from $method $endpoint; no agent started" }
}
function Gh-Pages($endpoint) {
  $pages = Require-Gh 'GET' $endpoint $null $true
  foreach ($page in $pages) { foreach ($item in $page) { $item } }
}
function Review-Delivery($body, $run, $folder) {
  $line = [regex]::Match($body, '(?im)^[ \t]*Deliver to:[ \t]*([^\r\n]+)').Groups[1].Value
  if ($line -notmatch '\bcomment\b' -or $line -notmatch '\b(?:PR|pull request)\b|/pulls?/\d+') { return }
  $prs = @([regex]::Matches($line, '(?i)(?:\b(?:PR|pull request)\s*#?\s*|https://github\.com/rcbailey12/voidsworn/pulls?/)([1-9][0-9]*)\b') |
    ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
  $pr = if ($prs.Count -eq 1) { $prs[0] }
  $evidence = Join-Path ([IO.Path]::GetFullPath($folder)) "review-evidence-$run"
  $marker = "<!-- voidsworn-review-run: $run -->"
  $post = if ($pr) { "- Use the runner's gh login and REST API to post one new top-level review comment on PR #$pr. Keep the requested verdict and add this exact line at the end: $marker" }
    else { '- The runner cannot verify a review without one target PR number or URL in the Deliver to line.' }
  @{
    pr = $pr
    evidence = $evidence
    rules = @"
- Save review screenshots, logs and any other evidence needed after the run in "$evidence" outside the checkout. Point capture output there explicitly.
- Keep temporary scripts and disposable output in the per-run TEMP folder. The runner can clean up TEMP when the review is delivered.
- Do not edit or commit files in the checkout. Do not ask the runner to copy review pictures into it or link local evidence files in the PR comment.
$post
"@
  }
}
function Confirm-ReviewComment($s) {
  $snapshot = (Read (Join-Path $out 'validated_issue.json')) | ConvertFrom-Json
  $pr = $snapshot.review.pr
  if ($snapshot.run -cne $s.run -or $s.run -cnotmatch '\A[0-9a-f]{32}\z' -or
      $pr -notmatch '\A[1-9][0-9]*\z' -or -not $s.github.claimed -or -not $s.github.author) {
    throw 'no claimed review run with a single validated target PR'
  }
  $target = Require-Gh 'GET' "pulls/$pr"
  if ($target.number -ne $pr) { throw 'target pull request not confirmed' }
  $marker = "<!-- voidsworn-review-run: $($s.run) -->"
  # GitHub creation times have second precision. An edit of a comment from an earlier run does not count.
  $since = ([DateTimeOffset]$s.github.started).ToUnixTimeSeconds()
  $matchesForRun = @(Gh-Pages "issues/$pr/comments?per_page=100" | Where-Object {
    $_.id -match '\A[1-9][0-9]*\z' -and $_.id -ne $s.github.comment -and
      $_.user.login -ieq $s.github.author -and $_.created_at -and
      ([DateTimeOffset]$_.created_at).ToUnixTimeSeconds() -ge $since -and
      ($_.body -csplit '\r?\n') -ccontains $marker
  })
  if ($matchesForRun.Count -ne 1) { throw 'expected one new PR comment by this run' }
  "https://github.com/rcbailey12/voidsworn/pull/$pr#issuecomment-$($matchesForRun[0].id)"
}
function Usage-Draft($branch, $commit = '') {
  if ($branch -cnotmatch '\Acodex/issue-([1-9][0-9]*)-partial\z') { throw 'invalid Codex checkpoint branch' }
  $issue = $Matches[1]
  $title = "[UNFINISHED] Issue $issue (Codex checkpoint)"
  $repo = 'rcbailey12/voidsworn'
  $head = [uri]::EscapeDataString("rcbailey12:$branch")
  $pulls = @(Gh-Pages "pulls?state=open&head=$head&per_page=100")
  if ($pulls.Count -gt 1) { throw 'multiple open checkpoint pull requests; Board review needed' }
  $pr = $pulls | Select-Object -First 1
  $isCheckpoint = {
    param($p)
    $p.number -gt 0 -and $p.state -ceq 'open' -and $p.draft -eq $true -and $p.title -ceq $title -and
      $p.head.ref -ceq $branch -and $p.head.repo.full_name -ceq $repo -and $p.base.ref -ceq 'main' -and $p.base.repo.full_name -ceq $repo
  }
  if ($pr -and -not (& $isCheckpoint $pr)) { throw 'checkpoint branch has an open PR that is not the runner unfinished draft; Board review needed' }
  if (-not $commit) { return } # Pre-push: a normal PR must never get this checkpoint as its head.
  if (-not $pr) {
    $pr = Require-Gh 'POST' 'pulls' @{
      base = 'main'; head = $branch; title = $title; draft = $true
      body = "Unfinished Codex checkpoint after a usage limit. Runner checks were skipped. Do not mark ready or merge. The next job resumes this branch and delivers separately.`n`nRefs #$issue"
    }
  }
  if (-not (& $isCheckpoint $pr) -or $pr.head.sha -cne $commit) { throw 'unfinished draft PR could not be verified at the saved commit' }
  return $pr.number
}
function Get-CodexEffort([string]$body) {
  $efforts = @((Get-PcFacts).codexEffort)
  # Older briefs can carry the effort in a parenthetical note on the Owner line.
  $lines = [regex]::Matches($body, '(?im)^[ \t]*(?:Owner:[^\r\n]*?)?\bEffort \(Codex\):[^\r\n]*')
  $pattern = '(?i)\bEffort \(Codex\):'
  if ($lines.Count -eq 1 -and [regex]::Matches($lines[0].Value, $pattern).Count -eq 1 -and
      $lines[0].Value -match ($pattern + '[ \t]*([a-z]+)(?=[ \t)]|$)')) {
    $effort = $Matches[1].ToLowerInvariant()
    if ($effort -in $efforts) { return $effort }
  }
  throw "current instruction refused: Codex fixed block needs Effort (Codex): $($efforts -join ' or '); no agent started"
}
function Get-CodexFixedEffort([string]$body) {
  Get-CodexEffort ([regex]::Match($body, $fixedBlockPattern).Value)
}
function Current-Body($body, $prefix, [ref]$assignment) {
  # A marker is a line, not a heading or an occurrence: bold and plain run lines work too.
  $current = @(); $runs = @(); $fence = ''; $offset = 0
  $runLabel = '(?:run[ \t]+[0-9]+|(?:earlier|previous|old)[ \t-]+runs?)\b'
  $plainRun = '^[ \t]*' + $runLabel + '(?:[ \t]*\([^()]*\))?[ \t]*(?:[:.-][ \t]*.*)?$'
  foreach ($line in ([regex]::Split($body, '(?<=\n)'))) {
    $text = $line.TrimEnd("`r", "`n")
    if ($text -match '^ {0,3}(`{3,}|~{3,})') {
      $mark = $Matches[1]
      if (-not $fence) { $fence = $mark }
      elseif ($mark[0] -eq $fence[0] -and $mark.Length -ge $fence.Length -and $text -match '^ {0,3}(`{3,}|~{3,})[ \t]*$') { $fence = '' }
    } elseif (-not $fence) {
      $entry = @{ start = $offset; end = $offset + $line.Length; text = $text }
      if ($text.Contains('THIS IS THE JOB NOW')) { $current += $entry }
      # Headings and whole bold labels are explicit; plain labels must be short and use label punctuation.
      if ($text -match ('^ {0,3}#{1,6}[ \t]+' + $runLabel) -or
          $text -match ('^[ \t]*\*\*' + $runLabel + '.*\*\*[ \t]*$') -or
          ($text.Trim().Length -le 80 -and $text -match $plainRun)) { $runs += $entry }
    }
    $offset += $line.Length
  }
  if ($current.Count -gt 1) { throw "current instruction refused: expected one line containing THIS IS THE JOB NOW outside code fences, found $($current.Count); no agent started" }
  # Take only the opening fixed block, whether it is plain text or fenced for display.
  $blocks = [regex]::Matches($body, $fixedBlockPattern)
  $fixed = ''; if ($blocks.Count) { $fixed = $blocks[0].Value }
  foreach ($field in @('Owner','Brief','Deliver to','Branch','Done when')) {
    $pattern = [regex]::Escape($field)
    if ($field -eq 'Done when') { $pattern += '(?:[ \t]+\([^\r\n]*?\))?' }
    if ([regex]::Matches($fixed, "(?im)^[ \t]*${pattern}:[ \t]*\S[^\r\n]*").Count -ne 1) {
      throw "current instruction refused: fixed block needs one ${field}: line; no agent started"
    }
  }
  # The first tokens name the assignment. Older briefs can add a parenthetical note on either line.
  if ($assignment) {
    $assignment.Value = @{
      owner = [regex]::Match($fixed, '(?im)^[ \t]*Owner:[ \t]*([^ \t\r\n]+)').Groups[1].Value.Trim('`')
      branch = [regex]::Match($fixed, '(?im)^[ \t]*Branch:[ \t]*([^ \t\r\n]+)').Groups[1].Value.Trim('`')
    }
  }
  if ($prefix -eq 'codex') { $null = Get-CodexEffort $fixed }
  if ($current.Count -eq 0) {
    # A new job has no run history to select from. Its one fixed block and entire body are current.
    if ($blocks.Count -ne 1 -or $runs.Count) {
      throw "current instruction refused: found 0 THIS IS THE JOB NOW lines; without a marker use exactly one fixed block and no run history (fixed blocks: $($blocks.Count), run lines: $($runs.Count)); no agent started"
    }
    return $body.Trim()
  }
  $h = $current[0]
  $end = $body.Length
  foreach ($next in $runs) {
    if ($next.start -gt $h.start) { $end = $next.start; break }
  }
  $fixedMatch = [regex]::Match($body, [regex]::Escape($fixed))
  if ($h.start -lt $fixedMatch.Index) { throw 'current instruction refused: put the fixed block before the current run; no agent started' }
  $inline = $h.text -creplace '^.*?THIS IS THE JOB NOW', ''
  # The marker's run/date suffix identifies the brief, but is not an instruction.
  $inline = $inline -ireplace '^[ \t#*_:.,;-]*\([ \t]*run[ \t]+[0-9]+\b[^()]*\)', ''
  $inline = $inline -replace '^[\W_]*', ''
  if (-not $inline.Trim() -and -not $body.Substring($h.end, $end - $h.end).Trim()) { throw 'current instruction refused: the current block is empty; no agent started' }
  if ($h.start -lt $fixedMatch.Index + $fixed.Length) {
    # Some current jobs put their marker and the entire instruction on Done when itself.
    return $body.Substring($fixedMatch.Index, $end - $fixedMatch.Index).Trim()
  }
  return ($fixed.Trim() + "`n`n" + $body.Substring($h.start, $end - $h.start).Trim())
}
function Find-BaseLines($body) {
  [regex]::Matches($body, '(?im)^[ \t]*Base:[ \t]*([^\r\n]*)')
}
function Validate-Job($i, $issue, $seat, $pulls, $branches, $launchBranch = "$seat/issue-$issue", [switch]$ReadClaimRefs) {
  if ($i.state -ne 'open' -or $i.pull_request) { throw "job refused: issue #$issue is not an open job (state: $($i.state)); no agent started" }
  # R468: the issue opener must be Ryan or the Board. REST does not identify the last body editor.
  # Labels, author association, and comments do not establish who opened the issue.
  if ($i.user.login -notin @('rcbailey12','rcbailey12fortnite-stack')) {
    throw "job refused: issue #$issue was not opened by the owner or Board; no agent started"
  }
  if (@($i.labels | Where-Object { $_.name -eq 'running' -or $_ -eq 'running' }).Count) { throw "job refused: issue #$issue already carries running; another run owns the claim; no agent started" }
  $prefix = $seat
  $owners = @($seat)
  if ($seat -in @('deepseek','deepseekpro','kimi','kimicode','sonnet','opus','openai') -and $launchBranch -ceq "work/issue-$issue-$seat") {
    $prefix = 'work'
    # The Board assigns workhorse jobs under Owner: codex or names the arm itself.
    $owners += 'codex'
  } elseif ($seat -notin @('codex','muse','opus') -or $launchBranch -cne "$seat/issue-$issue") {
    throw "job refused: invalid launch assignment for seat $seat; no agent started"
  }
  $assignment = $null
  $body = Current-Body ([string]$i.body) $prefix ([ref]$assignment)
  if ($assignment.branch -cne $launchBranch) {
    throw "job refused: Branch: assigns issue #$issue to $($assignment.branch), launch is for $launchBranch; no agent started"
  }
  if ($assignment.owner -notin $owners) {
    throw "job refused: Owner: $($assignment.owner) does not match the $seat launch for issue #$issue; no agent started"
  }
  if ($ReadClaimRefs) {
    # A PR can cover the issue in its title or body without using the issue's branch name.
    $pulls = @(Gh-Pages 'pulls?state=open&per_page=100')
    $branches = @(Gh-Pages 'branches?per_page=100')
  }
  $issuePrefixes = @((Get-PcFacts).branches.autoPr | Where-Object { $_ -cmatch '^[a-z]+/(?:issue-)?\*$' } |
    ForEach-Object { [regex]::Escape(($_ -split '/')[0]) })
  if (-not $issuePrefixes.Count) { throw 'facts.json has no issue branch patterns' }
  $jobBranch = "^($($issuePrefixes -join '|'))/issue-$issue(?:-|$)"
  foreach ($pr in $pulls) {
    $ref = [string]$pr.head.ref
    if ($ref -match $jobBranch -or "$($pr.title)`n$($pr.body)" -match "(?im)(?:\b(?:issue|refs)\s+#$issue\b|/issues/$issue\b)") {
      if (($ref -split '/')[0] -ne $prefix) { throw "job refused: open PR #$($pr.number) from other seat $ref covers issue #$issue; no agent started" }
    }
  }
  $baseLines = @(Find-BaseLines $body)
  $base = if ($baseLines.Count -eq 1) { $baseLines[0].Groups[1].Value.Trim() }
  foreach ($branch in $branches) {
    if ($branch.name -match $jobBranch -and ([string]$branch.name -split '/')[0] -ne $prefix) {
      if ([string]::Equals($branch.name, $base, [StringComparison]::Ordinal)) {
        Log "Base branch $($branch.name) from another seat is this job's Base; does not block issue #$issue"
        continue
      }
      $tip = [string]$branch.commit.sha
      if ($tip -notmatch '^[0-9a-f]{40,64}$') { throw "job refused: cannot verify tip of delivery branch $($branch.name) for issue #$issue; no agent started" }
      $compare = Require-Gh 'GET' "compare/main...$tip"
      if ($compare.status -in @('behind','identical')) {
        Log "finished work: delivery branch $($branch.name) tip $tip is already in main ($($compare.status)); does not block issue #$issue"
        continue
      }
      # At GitHub's 300-file cap, the compare may omit files.
      if ($compare.files -is [array] -and $compare.files.Count -gt 0 -and $compare.files.Count -lt 300) {
        $reviewPath = '\Acontrib/[^/]+/reviews/.+\z'
        $otherFiles = $compare.files | Where-Object {
          [string]$_.filename -cnotmatch $reviewPath -or
            (($_.status -eq 'renamed' -or $_.previous_filename) -and [string]$_.previous_filename -cnotmatch $reviewPath)
        }
        if (-not $otherFiles) {
          Log "review notes only: $($branch.name) does not block issue #$issue"
          continue
        }
      }
      throw "job refused: delivery branch $($branch.name) from another seat exists for issue #$issue; no agent started"
    }
  }
  return $body
}
function Runner-Temp {
  if ($env:PC_RUN_TEMP) { return $env:PC_RUN_TEMP }
  return [IO.Path]::GetTempPath()
}
function Issue-LockPath($issue, $temp = (Runner-Temp)) {
  if ($issue -notmatch '\A[1-9][0-9]*\z') { throw 'invalid job issue number; no agent started' }
  if ($test -and $env:PC_TEST_GH_DB) { return Join-Path (Split-Path -Parent $env:PC_TEST_GH_DB) "issue-$issue.lock" }
  return Join-Path $temp "voidsworn-runner-issue-$issue.lock"
}
function Issue-Lock($issue) {
  $path = Issue-LockPath $issue
  $deadline = [DateTime]::UtcNow.AddSeconds(30)
  while ($true) {
    try { return Open-CleanupLock $path }
    catch [IO.IOException] {
      if ([DateTime]::UtcNow -ge $deadline) { throw 'job claim stayed locked for 30 seconds; no agent started' }
      Wait-RunnerTiming 'issue claim lock' 100
    }
  }
}
function Read-ClaimReceipt($issue) {
  $path = "$(Issue-LockPath $issue).claim.json"
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  $item = Get-Item -LiteralPath $path -Force
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'claim receipt is not a plain file' }
  return (Get-Content -LiteralPath $path -Raw | ConvertFrom-Json)
}
function Save-ClaimReceipt($issue, $receipt) {
  # Only the issue lock holder writes this receipt. Replace it atomically so a dead writer cannot leave partial proof.
  $path = "$(Issue-LockPath $issue).claim.json"
  $tmp = "$path.$([guid]::NewGuid().ToString('N')).tmp"
  Put $tmp ($receipt | ConvertTo-Json -Compress)
  if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) }
  else { [IO.File]::Move($tmp, $path) }
}
function Test-RunnerComment($comment, $author, $branch) {
  $first = ([string]$comment.body -split '\r?\n', 2)[0]
  return ($author -and $comment.user.login -eq $author -and $first -ceq "<!-- voidsworn-runner-status branch=$branch -->")
}
function Test-ClaimComment($comment, $receipt, $author) {
  $lines = [string]$comment.body -split '\r?\n'
  return ($comment.id -eq $receipt.comment -and (Test-RunnerComment $comment $author $receipt.branch) -and
    $lines -ccontains "- Run: $($receipt.run)")
}
function Find-DeadClaim($issue, $state, $comments, $author) {
  # The caller holds the same exclusive issue lock the runner and its child processes hold for the whole run.
  # A public comment alone is not ownership proof: it must also match this PC's receipt for the same issue and branch.
  $receipt = Read-ClaimReceipt $issue
  # Before receipts were added, the old run's local status.json was the only ownership record.
  if ($null -eq $receipt -and $state.prior_claim.issue -eq $issue) { $receipt = $state.prior_claim }
  if ($null -eq $receipt -or $receipt.branch -cne $state.branch -or $receipt.run -cnotmatch '\A[0-9a-f]{32}\z' -or
      $receipt.comment -notmatch '\A[1-9][0-9]*\z') { return $null }
  $mine = @($comments | Where-Object { Test-ClaimComment $_ $receipt $author })
  if ($mine.Count -ne 1 -or @($comments | Where-Object {
    $_.id -ne $receipt.comment -and $_.user.login -eq $author -and
      $_.body -cmatch '\A<!-- voidsworn-runner-status branch=[^\r\n]+ -->\r?\nRunner status: running\r?\n'
  }).Count) { return $null }
  $current = Require-Gh 'GET' "issues/comments/$($receipt.comment)"
  if (-not (Test-ClaimComment $current $receipt $author)) { return $null }
  return $receipt
}
function Archive-CodexRecord($folder) {
  # Keep each prior record separately, including failure patches. Clear stale current output only after all copies land.
  Assert-PlainDirectory (Get-Item -LiteralPath $folder -Force)
  $names = @('last.md','result.txt','log.txt','git_log.txt','status.json','exit.txt','CODEX_TASK.md','push.txt','push_failed.patch','limit_wip.patch',
    'base_conflict.patch','base_conflicts.txt','preflight_log.txt','preflight_kill_log.txt','agent_tree_log.txt','agent_tree_start.txt',
    'resume.txt','stop_reason.txt','confirmed_commit.txt','run_commit.txt','checks_node.txt','checks_parity.txt','checks.txt','smoke_exit.txt','prepare.json')
  $files = @(foreach ($name in $names) {
    $file = Get-Item -LiteralPath (Join-Path $folder $name) -Force -ErrorAction SilentlyContinue
    if ($file) {
      if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "run record is not a plain file: $name" }
      $file
    }
  })
  if (-not $files.Count) { return }
  $runs = [IO.Directory]::CreateDirectory((Join-Path $folder 'runs'))
  Assert-PlainDirectory $runs
  $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
  $previous = $runs.CreateSubdirectory("previous-$stamp-$([guid]::NewGuid().ToString('N'))")
  foreach ($file in $files) { $null = $file.CopyTo((Join-Path $previous.FullName $file.Name)) }
  foreach ($file in $files) {
    if ($file.Name -in @('last.md','log.txt','exit.txt','CODEX_TASK.md','push.txt','push_failed.patch','limit_wip.patch',
        'base_conflict.patch','base_conflicts.txt','preflight_log.txt','preflight_kill_log.txt','agent_tree_log.txt','agent_tree_start.txt')) { $file.Delete() }
  }
}
function Open-HeldLock($path) {
  # An exclusive lock that child processes inherit. Windows releases it only when every process holding the handle has
  # exited, so a run whose waiting PowerShell dies keeps its lock while the batch and its tools still work (Artoo, PR 1250).
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "lock is not a plain file: $path"
  }
  return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable)
}
function Invoke-LockedRunner($start, $issue, $queueRun = '', [scriptblock]$after = $null) {
  # Keep the lock until the child finishes recording its result and cleaning its scratch.
  $lock = Open-HeldLock (Issue-LockPath $issue)
  try {
    if ($queueRun) {
      if ($queueRun -cnotmatch '\A[1-9][0-9]{0,8}\z') { throw 'Codex queue run number must be a positive integer' }
      $runPath = "$(Issue-LockPath $issue).run-$queueRun"
      try {
        $receipt = [IO.File]::Open($runPath, 'CreateNew', 'Write', 'None')
        $receipt.Dispose()
      } catch [IO.IOException] {
        if ([IO.File]::Exists($runPath)) { throw "Codex issue #$issue run $queueRun was already used; no job started" }
        throw
      }
    }
    $start.EnvironmentVariables['PC_RUNNER_LOCKED_ISSUE'] = $issue
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $child = [Diagnostics.Process]::Start($start)
    try {
      $stderr = $child.StandardError.ReadToEndAsync()
      while ($null -ne ($line = $child.StandardOutput.ReadLine())) { Write-Host $line }
      $child.WaitForExit()
      $errors = $stderr.GetAwaiter().GetResult()
      if ($errors) { [Console]::Error.Write($errors) }
      if ($after) { & $after $child.ExitCode | Out-Host }
      return $child.ExitCode
    }
    finally { $child.Dispose() }
  } finally { $lock.Dispose() }
}
function Save-CodexFailedCheckout($repo, $folder, $branch, $run) {
  # Caller holds the checkout and issue locks. Never salvage an earlier job's work under a newer job.
  $script:out = $folder
  if ((Read (Join-Path $folder 'run_checkout.txt')) -cne $run) { return }
  Assert-PlainDirectory (Get-Item -LiteralPath $folder -Force)
  Assert-PlainDirectory (Get-Item -LiteralPath $repo -Force)
  Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $repo '.git') -Force)
  $gitArgs = @('-C',$repo,'-c','core.fsmonitor=false','-c','core.quotePath=false')
  $head = @(Git ($gitArgs + @('rev-parse','HEAD')))[0]
  if ($gitExit -ne 0 -or $head -notmatch '\A[0-9a-f]{40,64}\z') { throw 'failed-run HEAD could not be pinned' }
  $actual = @(Git ($gitArgs + @('symbolic-ref','--short','HEAD')))[0]
  if ($gitExit -ne 0 -or $actual -cne $branch) { throw 'failed-run branch changed; checkout kept' }
  $base = Read (Join-Path $folder 'base_commit.txt')
  if ($base -notmatch '\A[0-9a-f]{40,64}\z') { throw 'failed-run base could not be pinned' }
  $status = @(Git ($gitArgs + @('status','--porcelain=v1','--no-renames','--untracked-files=all','--ignore-submodules=none')))
  if ($gitExit -ne 0) { throw 'failed-run status could not be read' }
  $merge = Merge-Pending $repo
  if (-not $status.Count -and -not $merge -and $base -eq $head) { return }
  $saved = Join-Path $folder ("failed-run-$run")
  if (Test-Path -LiteralPath $saved) { $saved += '-' + [guid]::NewGuid().ToString('N') }
  $null = New-Item -ItemType Directory -Path $saved
  $untrackedPaths = @()
  foreach ($line in $status) {
    if ($line -notmatch '^.{2} (["]?)([^"\\:\x00-\x1f]+?)(?<!/)\1$') { throw 'failed-run path cannot be verified; checkout kept' }
    $name = $Matches[2]
    $itemPath = Join-Path $repo $name
    if (-not (Test-PathInsideRepo $itemPath $repo)) { throw 'failed-run path is outside the checkout' }
    if ([IO.Directory]::Exists($itemPath)) { throw "directory in failed-run status kept: $name" }
    # Do not traverse links or remove nested repositories while recovering a failed run.
    for ($item = $itemPath; $item -ne $repo; $item = Split-Path -Parent $item) {
      $info = Get-Item -LiteralPath $item -Force -ErrorAction SilentlyContinue
      if ($info -and ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "linked failed-run path kept: $name" }
    }
    if ($line.StartsWith('?? ')) {
      if (-not [IO.File]::Exists($itemPath)) { throw "non-file failed-run path kept: $name" }
      $untrackedPaths += $itemPath
    }
  }
  Put (Join-Path $saved 'state.txt') "branch $branch`nbase $base`nHEAD $head`n$($status -join "`n")"
  $staged = Join-Path $saved 'staged.patch'
  Must-Git ($gitArgs + @('diff','--cached','--binary','--no-ext-diff','--no-textconv','--diff-filter=u',"--output=$staged",$head,'--'))
  if ($merge) {
    Copy-Item -LiteralPath (Join-Path $repo '.git/MERGE_HEAD') -Destination $saved
    Put (Join-Path $saved 'unmerged.txt') ((Git ($gitArgs + @('ls-files','--unmerged'))) -join "`n")
    if ($gitExit -ne 0) { throw 'could not save the unmerged index stages' }
  }
  $patch = Join-Path $saved 'failed_run.patch'
  $index = Join-Path $saved 'snapshot.index'
  $previous = $env:GIT_INDEX_FILE
  if ($previous) { throw 'unexpected Git index override; checkout kept' }
  try {
    $env:GIT_INDEX_FILE = $index
    $originalIndex = Get-Item -LiteralPath (Join-Path $repo '.git/index') -Force
    if ($originalIndex -isnot [IO.FileInfo] -or ($originalIndex.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'failed-run index is not a plain file; checkout kept'
    }
    [IO.File]::Copy($originalIndex.FullName, $index)
    Must-Git ($gitArgs + @('add','-A','--','.'))
    $tree = @(Git ($gitArgs + @('write-tree')))[0]
    if ($gitExit -ne 0 -or $tree -notmatch '\A[0-9a-f]{40,64}\z') { throw 'could not pin the failed-run working tree' }
    Must-Git ($gitArgs + @('diff','--binary','--no-ext-diff','--no-textconv',"--output=$patch",$base,$tree,'--'))
    # Read the saved bytes back against the pinned base before touching the real index or working tree.
    Must-Git ($gitArgs + @('read-tree',$base))
    if ((Get-Item -LiteralPath $patch).Length) { Must-Git ($gitArgs + @('apply','--cached','--binary',$patch)) }
    $restored = @(Git ($gitArgs + @('write-tree')))[0]
    if ($gitExit -ne 0 -or $restored -cne $tree) { throw 'failed-run patch did not reproduce the working tree; checkout kept' }
  } finally {
    $env:GIT_INDEX_FILE = $previous
    if ([IO.File]::Exists($index)) { [IO.File]::Delete($index) }
  }
  if ($base -ne $head) {
    # Keep commit history (including edits later undone in the worktree) as well as the patch.
    $bundle = Join-Path $saved 'commits.bundle'
    Must-Git ($gitArgs + @('bundle','create',$bundle,'HEAD',"^$base"))
    Must-Git ($gitArgs + @('bundle','verify',$bundle))
  }
  Log "failed-run patch verified and saved at $patch"
  if (Cleanup-Paused) { throw 'PC pause active; checkout kept after saving the patch' }
  # Remove only the files captured by the patch. Ignore caches and other jobs' directories.
  Must-Git ($gitArgs + @('reset','--hard',$head))
  foreach ($file in $untrackedPaths) { [IO.File]::Delete($file) }
  $stillDirty = @(Git ($gitArgs + @('status','--porcelain=v1','--untracked-files=all','--ignore-submodules=none')))
  if ($gitExit -ne 0 -or $stillDirty.Count -or (Merge-Pending $repo)) { throw 'saved patch but checkout did not return to clean' }
  Log 'failed-run checkout is clean for the next queue line'
}
function Complete-CodexFailedRun($repo, $folder, $state, [switch]$Real) {
  $script:out = $folder
  if (-not $state -or $state.run -cnotmatch '\A[0-9a-f]{32}\z') { return }
  if ((Read (Join-Path $folder 'run_checkout.txt')) -cne $state.run) { return }
  $receipt = Join-Path $folder "recovered-$($state.run).txt"
  if (Test-Path -LiteralPath $receipt) { return }
  Save-CodexFailedCheckout $repo $folder $state.branch $state.run
  Restore-DeliverySparseProfile $repo $state.run
  # Only a non-partial commit that made it through the normal delivery guard is eligible.
  # This retry does not turn a failed or crashed run into a passed delivery or release a chain.
  $rescue = Read (Join-Path $folder 'rescue_commit.txt')
  if ($Real -and $state.branch -cmatch '\Acodex/issue-[1-9][0-9]*\z' -and
      $rescue -match '\A[0-9a-f]{40,64}\z' -and $rescue -ceq (Read (Join-Path $folder 'run_commit.txt')) -and
      $rescue -cne (Read (Join-Path $folder 'confirmed_commit.txt'))) {
    $head = @(Git @('-C',$repo,'rev-parse','HEAD'))[0]
    if ($gitExit -eq 0 -and $head -ceq $rescue) {
      Set-PCGitNonInteractive
      $push = Invoke-BoundedMirrorGit (@(PCGitNetworkOptions) + @('-C',$repo,'push','origin',"${rescue}:refs/heads/$($state.branch)")) 45 'failed-run rescue push'
      Write-GitLog $push.Lines
      if ($push.Code -eq 0) { Log "failed-run rescue commit pushed: $rescue ($($state.branch))" }
      else { Log 'failed-run rescue push did not complete; verified patch and commit bundle kept' }
    }
  }
  if ($state.status -eq 'running') {
    State 'failed' 'runner ended before reporting a result'
    if ($Real) { End-Announcement ((Read (Join-Path $folder 'status.json')) | ConvertFrom-Json) 14 }
  }
  Put $receipt $state.run
}
function Runner-HashFiles {
  @('codex_issue.bat','codex_issue.ps1','runner_common.ps1','work_issue.bat','work_issue.ps1','review_evidence.ps1',
    'run_timeout.ps1','tmo.bat','gpu_slots.js','facts.json','disk_space.ps1','janitor.ps1','janitor_salvage.ps1',
    'janitor_neon.ps1','janitor_relay.ps1','janitor_export.ps1','janitor_relay_trim.ps1','janitor_relay2_retention.ps1','neon_idle_threads.js','janitor.bat','sandbox_handoff.ps1')
}
function End-Announcement($s, $code = '', [hashtable]$diagnostic = $null, [switch]$KeepComment) {
  $g = $s.github
  $warning = if ($g.seat -eq 'codex' -and $env:PC_RUNNER_HANDOFF_EXIT -cmatch '\A-?[1-9][0-9]{0,9}\z') {
    "- Runner warning: sandbox cleanup or ACL handoff incomplete (exit $env:PC_RUNNER_HANDOFF_EXIT). See result.txt."
  }
  if (-not $g.comment -or (-not $g.claimed -and -not ($KeepComment -and $warning))) { return }
  try {
    # Never edit or clear a claim replaced by another run, even on the same branch or seat.
    $raw = Invoke-Gh 'GET' "issues/comments/$($g.comment)"
    if (-not $ghOK) { return }
    $comment = ConvertFrom-Json $raw
    $receipt = @{ comment = $g.comment; branch = $s.branch; run = $s.run }
    if (-not (Test-ClaimComment $comment $receipt $g.author)) { Log 'GitHub finish skipped: status comment belongs to another author or run'; return }
    $label = 'failed'
    if ($s.status -in @('checked_push','review_delivered','fixture_complete')) { $label = 'finished' }
    if ($s.status -eq 'unverified') { $label = 'unverified' }
    if ($s.status -eq 'partial') { $label = 'partial' }
    if (-not $KeepComment) {
      $body = Status-Body $s $label $code $diagnostic
      if ((Read (Join-Path $out 'smoke_exit.txt')) -in @('2','3')) {
        $body += "`n- Runner warning: local smoke reached a time limit. See checks.txt. The full suite runs on GitHub."
      }
      if ($warning) { $body += "`n$warning" }
      $null = Invoke-Gh 'PATCH' "issues/comments/$($g.comment)" @{ body = $body }
    } elseif ($warning -and ($comment.body -split '\r?\n') -cnotcontains $warning) {
      # A failed preflight can finalize its comment before the batch attempts the handoff.
      $null = Invoke-Gh 'PATCH' "issues/comments/$($g.comment)" @{ body = ($comment.body.TrimEnd() + "`n$warning") }
    }
    if (-not $g.claimed) { return }
    # Clearing the owned label must still be attempted when editing the comment fails.
    $null = Invoke-Gh 'DELETE' "issues/$($g.issue)/labels/running"
    if ($ghOK) {
      $g.claimed = $false; Save-State $s
      $receipt = Read-ClaimReceipt $g.issue
      if ($receipt.run -ceq $s.run) { Save-ClaimReceipt $g.issue @{} }
    }
  } catch { Log "WARNING: GitHub final status failed: $($_.Exception.Message)" }
}
function Protect-RunnerTail($lines) {
  # The OpenAI arm uses the same literal-value redaction while writing its log. Other arms can also
  # echo credentials not present in their environment, such as a CLI token or an authorization header.
  $keys = @([Environment]::GetEnvironmentVariables().GetEnumerator() | Where-Object {
    $_.Key -match '(?i)(?:^|_)(?:TOKEN|PASSWORD|SECRET|API_KEY|ACCESS_KEY)(?:_|$)' -and $_.Value -and $_.Value -ne 'dry'
  } | ForEach-Object { [string]$_.Value } | Sort-Object Length -Descending)
  $homes = @('(?:(?:[A-Z]:[\\/]+Users|[\\/]+home)[\\/]+(?>[^\\/\r\n"'']+)|%USERPROFILE%|\$env:USERPROFILE|\$\{?HOME\}?|~(?=[\\/]))')
  foreach ($profileRoot in @($env:USERPROFILE, $env:HOME) | Where-Object { $_ }) {
    $prefix = if ($profileRoot -match '^[\\/]') { '[\\/]+' } else { '' }
    $segments = @($profileRoot -split '[\\/]+' | Where-Object { $_ } | ForEach-Object { [regex]::Escape($_) })
    if ($segments.Count) { $homes += $prefix + ($segments -join '[\\/]+') }
  }
  $profile = '(?i)(?:' + ($homes -join '|') + ')(?=[\\/]|[\s"'']|$)'
  $publicTree = '[\\/]+Downloads[\\/]+voidsworn_test(?=[\\/]|[\s"'']|$)'
  $runFolder = 'voidsworn-run-(?:[0-9]+-)?[a-f0-9]{32}(?=[\\/]|\s|["'']|$)'
  $tempRun = $profile + '[\\/]+AppData[\\/]+Local[\\/]+Temp(?=[\\/]+(?:' + $runFolder + '))'
  foreach ($line in $lines) {
    $clean = $line -replace '\x1b\[[0-?]*[ -/]*[@-~]', '' -replace '[\u0000-\u0008\u000b-\u001f\u007f]', ''
    foreach ($key in $keys) { $clean = Remove-RunnerLiteral $clean $key }
    # Exempt only run folders from the fallback length check. Still scan the original line for credentials.
    $opaqueScan = $clean -replace $tempRun, 'TEMP' -replace ('(?<=[\\/])' + $runFolder), '.'
    if ($clean -match '(?i)\b(?:bearer|basic)\s+\S|\b(?:[\w-]*[_-])?(?:authorization|cookie|(?:api|access|private)[ _-]?key|token|password|secret)["'']?\s*[:=]|--(?:api[-_]key|access[-_]token|token|password|secret)\s+\S|://[^\s/]+@|-----.*PRIVATE KEY-----|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-)[A-Za-z0-9_-]+|\bAKIA[A-Z0-9]{16}\b' -or
        $opaqueScan -match '(?<![\w/])[A-Za-z0-9+/=_-]{32,}(?![\w/])') {
      '[redacted credential line]'; continue
    }
    if ($clean -match ($tempRun + '[^\r\n]*[\\/]+\.\.(?:[\\/]|$)')) { '[redacted profile path]'; continue }
    $clean = $clean -replace $tempRun, 'TEMP'
    if ($clean -match ($profile + '(?!' + $publicTree + ')') -or
        $clean -match ($profile + $publicTree + '[^\r\n]*[\\/]+\.\.(?:[\\/]|$)')) { '[redacted profile path]'; continue }
    $clean = $clean -replace ($profile + $publicTree), 'Downloads\voidsworn_test'
    if ($clean.Length -gt 2000) { $clean = $clean.Substring(0, 2000) + ' [truncated]' }
    $clean
  }
}
function Get-RunnerFailure($step, $exitCode, $logs) {
  $log = 'result.txt'
  try {
    $lines = @()
    foreach ($name in (@($logs) + 'result.txt') | Where-Object { $_ } | Select-Object -Unique) {
      $file = Get-Item -LiteralPath (Join-Path $out $name) -Force -ErrorAction SilentlyContinue
      if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
      $lines = @(Get-Content -LiteralPath $file.FullName -Tail 20)
      if ($lines -join '') { $log = $name; break }
    }
    $tail = (Protect-RunnerTail $lines) -join "`n"
    if (-not $tail) { $tail = '[no log lines available]' }
  } catch { $tail = '[log tail unavailable]' } # Never fall back to unredacted text.
  $width = 3
  foreach ($run in [regex]::Matches($tail, '`+')) { $width = [Math]::Max($width, $run.Length + 1) }
  $fence = '`' * $width
  $block = "Failed step: $step (exit $exitCode)`n${fence}text`n$tail`n$fence"
  return @{ detail = $block; diagnostic = @{ step = $step; exitCode = $exitCode; log = $log } }
}
function Report-RunnerFailure($step, $exitCode, $reason, $log = 'result.txt', $kind = 'runner_error') {
  $failure = Get-RunnerFailure $step $exitCode $log
  if ($step -eq 'checkout' -and $reason -like 'checkout rename still held*') {
    $failure.diagnostic.renameHeld = $true
    $failure.diagnostic.checkoutHolders = @($script:checkoutHolders | ForEach-Object { "PID $($_.Id) $($_.Name)" })
  }
  State 'failed' $reason '' '' $null $failure.detail '' $kind
  Log $failure.detail
  End-Announcement (Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json) 14 $failure.diagnostic
}
function Finished-RunFailure($status, $partial, $code, $branch) {
  $step = 'runner'; $log = 'result.txt'; $exitCode = $code
  $pushExit = Read (Join-Path $out 'push_exit.txt')
  if ($code -eq '8') {
    $step = 'push'; $log = 'push.txt'
    if ($pushExit -match '\A-?[0-9]{1,10}\z') { $exitCode = $pushExit }
  } elseif ($status -eq 'partial' -and $code -in @('0','7','9')) {
    $step = 'agent'; $log = @('log.txt', 'stderr.txt')
    # A work arm nested under Codex checks can inherit CX from the enclosing run.
    $agentExit = if ($branch -clike 'codex/*') { $env:CX } else { Read (Join-Path $out 'exit.txt') }
    if ($agentExit -match '\A-?[0-9]{1,10}\z') { $exitCode = $agentExit }
    if ($partial -eq 'spend accounting unknown') { $step = 'spend accounting'; $log = 'result.txt'; $exitCode = 3 }
    if ($partial -eq 'usage limit' -and $exitCode -eq '0') { $exitCode = $code }
  } elseif ($status -in @('unverified','failed') -and $code -eq '17' -and (Read (Join-Path $out 'smoke_exit.txt')) -in @('1','3')) {
    $step = 'local smoke'; $log = 'checks.txt'; $exitCode = 1
  } else {
    switch ($code) {
      '3' { $step = 'setup' }
      '6' { $step = 'prepare brief' }
      '13' { $step = 'delivery guard' }
      '14' { $step = if ($partial -eq 'spend accounting unknown') { 'spend accounting' } else { 'agent setup' } }
      '15' { $step = 'delivery verification' }
      '17' { $step = 'delivery verification' }
      { $_ -in @('10','11','12') } { $step = if ($pushExit -eq '0') { 'confirm push' } else { 'commit' } }
    }
  }
  return (Get-RunnerFailure $step $exitCode $log)
}
if ($mode -eq 'cleanup-library') { return }
$timedModes = @('init','scratch','agent-run','checks-run','smoke-checks','checks-scratch','wait','wait-file',
  'checkout','agent-stop','slot-codex-published','tier-brief','base','check-conflicts','announce','fetch','push','preflight','space',
  'hashcheck','model','effort','preflight-tools','usage-draft-check','finish')
$runnerSpan = if ($mode -in $timedModes -and ($mode -ne 'wait' -or $env:PC_WAIT_FOR)) {
  $kind = if ($mode -in @('wait','wait-file')) { 'wait' } else { 'work' }
  Start-RunnerTiming $mode $kind
}
try {
  if ($mode -eq 'queue-recover') {
    $allowOverlap = $args[2] -eq 'allow-overlap' -and (Split-Path -Leaf $args[1]) -eq 'queue'
    exit (Recover-Queue $args[1] -AllowOverlap:$allowOverlap)
  }
  elseif ($mode -eq 'queue-legacy-holds') {
    Get-LegacyGpuHolds (Get-QueueRoot $args[1])
    exit 0
  }
  elseif ($mode -in @('watcher-lock', 'watcher-unlock')) {
    Set-WatcherOwner (Get-QueueRoot $args[1]) -Release:($mode -eq 'watcher-unlock')
  }
  elseif ($mode -eq 'watcher-low-space') {
    $pcRoot = Split-Path -Parent (Get-QueueRoot $args[1])
    Invoke-WatcherDiskJanitor $pcRoot
  }
  elseif ($mode -eq 'watcher-root-active') {
    if ((Test-Path -LiteralPath $args[1]) -and (Test-RootWatcher (Get-QueueRoot $args[1]))) { exit 0 }
    exit 3
  }
  elseif ($mode -in @('attempt-lease-start','attempt-lease-hold','attempt-lease-release')) {
    $unix = $PSVersionTable.Platform -eq 'Unix'
    function Get-AttemptProcessStart([int]$processId) {
      if ($unix -and (Test-Path -LiteralPath "/proc/$processId/status") -and ([IO.File]::ReadAllText("/proc/$processId/status") -match '(?m)^State:\s+Z')) { return [long]0 }
      try { return (Get-Process -Id $processId -ErrorAction Stop).StartTime.ToUniversalTime().Ticks } catch { return [long]0 }
    }
    function Test-AttemptSameProcess([int]$processId, [long]$startTicks) {
      $curStart = Get-AttemptProcessStart $processId
      return ($curStart -gt 0) -and ([Math]::Abs($curStart - $startTicks) -lt 20000000)
    }
    function Get-AttemptLeaseSignalPaths([string]$attemptPath, [string]$token = '') {
      $tmpRoot = [IO.Path]::GetTempPath().TrimEnd('\','/')
      $norm = $attemptPath.TrimEnd('\','/').ToLowerInvariant()
      $sha = [Security.Cryptography.SHA256]::Create()
      try { $key = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($norm)) | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 24) }
      finally { $sha.Dispose() }
      return @{
        Active = Join-Path $tmpRoot "voidsworn-attempt-active-$key.txt"
        Ready = if ($token) { Join-Path $tmpRoot "voidsworn-attempt-ready-$token.txt" } else { '' }
        Release = if ($token) { Join-Path $tmpRoot "voidsworn-attempt-release-$token.txt" } else { '' }
        StdOut = if ($token) { Join-Path $tmpRoot "voidsworn-attempt-out-$token.txt" } else { '' }
        StdErr = if ($token) { Join-Path $tmpRoot "voidsworn-attempt-err-$token.txt" } else { '' }
      }
    }
    function Assert-PlainSignalFile([string]$signalPath) {
      $item = Get-Item -LiteralPath $signalPath -Force -ErrorAction SilentlyContinue
      if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
        throw "attempt lease signal is not a plain file: $signalPath"
      }
    }
    if ($mode -eq 'attempt-lease-hold') {
      $dir = $env:PC_ATTEMPT_LEASE_DIR
      $token = $env:PC_ATTEMPT_LEASE_TOKEN
      if (-not $dir -or $token -cnotmatch '\A[0-9a-f]{32}\z') { exit 2 }
      $owner = [int]$env:PC_ATTEMPT_LEASE_OWNER
      $ownerStart = [long]$env:PC_ATTEMPT_LEASE_OWNER_START
      $dirItem = Get-Item -LiteralPath $dir -Force -ErrorAction Stop
      if ($dirItem -isnot [IO.DirectoryInfo] -or ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { exit 2 }
      $paths = Get-AttemptLeaseSignalPaths $dirItem.FullName $token
      Assert-PlainSignalFile $paths.Active
      Assert-PlainSignalFile $paths.Ready
      Assert-PlainSignalFile $paths.Release
      $lease = $null
      try { $lease = Open-CleanupLock (Join-Path $dirItem.FullName '.voidsworn-attempt-active') $false }
      catch { [IO.File]::WriteAllText($paths.Ready, "busy`r`n"); exit 1 }
      try {
        [IO.File]::WriteAllText($paths.Active, "$token`r`n")
        [IO.File]::WriteAllText($paths.Ready, "held $PID $(Get-AttemptProcessStart $PID)`r`n")
        $end = [DateTime]::UtcNow.AddHours(48)
        while ([DateTime]::UtcNow -lt $end -and -not (Test-Path -LiteralPath $paths.Release) -and (Test-AttemptSameProcess $owner $ownerStart)) {
          Start-Sleep -Milliseconds 250
        }
      } finally {
        try {
          if ((Test-Path -LiteralPath $paths.Active -PathType Leaf) -and [IO.File]::ReadAllText($paths.Active).Trim() -ceq $token) {
            [IO.File]::Delete($paths.Active)
          }
        } catch {}
        foreach ($f in @($paths.Ready, $paths.Release, $paths.StdOut, $paths.StdErr)) {
          try { if ($f -and (Test-Path -LiteralPath $f -PathType Leaf)) { [IO.File]::Delete($f) } } catch {}
        }
        if ($lease) { $lease.Dispose() }
      }
      exit 0
    }
    $attemptDir = Find-CleanupAttemptDir $args[1]
    if (-not $attemptDir) { exit 0 }
    if ($mode -eq 'attempt-lease-start') {
      $probe = $null
      try {
        $probe = Open-CleanupLock (Join-Path $attemptDir.FullName '.voidsworn-attempt-active') $true
      } finally { if ($probe) { $probe.Dispose() } }
      $owner = if ($test -and $env:PC_TEST_ATTEMPT_OWNER_PID -match '\A[0-9]+\z') { [int]$env:PC_TEST_ATTEMPT_OWNER_PID }
        elseif ($unix) { (Get-Process -Id $PID).Parent.Id }
        else { [int](Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId }
      $ownerStart = Get-AttemptProcessStart $owner
      if (-not $ownerStart) { throw "cannot read the job's own process ($owner)" }
      $token = [guid]::NewGuid().ToString('N')
      $paths = Get-AttemptLeaseSignalPaths $attemptDir.FullName $token
      Assert-PlainSignalFile $paths.Active
      Assert-PlainSignalFile $paths.Ready
      Assert-PlainSignalFile $paths.Release
      if ($unix) {
        Assert-PlainSignalFile $paths.StdOut
        Assert-PlainSignalFile $paths.StdErr
      }
      $env:PC_ATTEMPT_LEASE_DIR = $attemptDir.FullName
      $env:PC_ATTEMPT_LEASE_TOKEN = $token
      $env:PC_ATTEMPT_LEASE_OWNER = "$owner"
      $env:PC_ATTEMPT_LEASE_OWNER_START = "$ownerStart"
      $exe = (Get-Process -Id $PID).Path
      $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, 'attempt-lease-hold')
      try {
        if ($unix) {
          $null = Start-Process -FilePath $exe -ArgumentList $argList -RedirectStandardOutput $paths.StdOut -RedirectStandardError $paths.StdErr
        } else {
          $null = Start-Process -WindowStyle Hidden -FilePath $exe -ArgumentList ($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })
        }
        $until = [DateTime]::UtcNow.AddSeconds(30)
        $got = ''
        while ([DateTime]::UtcNow -lt $until) {
          if ((Test-Path -LiteralPath $paths.Ready -PathType Leaf)) {
            $got = [IO.File]::ReadAllText($paths.Ready).Trim()
            if ($got) { break }
          }
          Start-Sleep -Milliseconds 100
        }
        if ($got -notmatch '\Aheld ([0-9]+) ([0-9]+)\z') {
          try { [IO.File]::WriteAllText($paths.Release, "timeout`r`n") } catch {}
          $errDetail = ''
          if ($unix -and (Test-Path -LiteralPath $paths.StdErr -PathType Leaf)) {
            try { $errDetail = [IO.File]::ReadAllText($paths.StdErr).Trim() } catch {}
          }
          if ($errDetail) { throw "could not hold attempt lease for $($attemptDir.FullName) ($got; $errDetail)" }
          throw "could not hold attempt lease for $($attemptDir.FullName) ($got)"
        }
        $holderPid = $Matches[1]
        if (-not (Test-CleanupAttemptLeaseHeld $attemptDir)) {
          try { [IO.File]::WriteAllText($paths.Release, "lost`r`n") } catch {}
          throw "attempt lease was not held for $($attemptDir.FullName)"
        }
        Write-Output "attempt lease held for $($attemptDir.FullName) (holder PID $holderPid)"
        exit 0
      } finally {
        if ($unix) {
          foreach ($f in @($paths.StdOut, $paths.StdErr)) {
            try { if ((Test-Path -LiteralPath $f -PathType Leaf)) { [IO.File]::Delete($f) } } catch {}
          }
        }
      }
    }
    # attempt-lease-release
    $paths = Get-AttemptLeaseSignalPaths $attemptDir.FullName
    Assert-PlainSignalFile $paths.Active
    if (Test-Path -LiteralPath $paths.Active -PathType Leaf) {
      $token = [IO.File]::ReadAllText($paths.Active).Trim()
      if ($token -cmatch '\A[0-9a-f]{32}\z') {
        $tokPaths = Get-AttemptLeaseSignalPaths $attemptDir.FullName $token
        Assert-PlainSignalFile $tokPaths.Release
        [IO.File]::WriteAllText($tokPaths.Release, "released`r`n")
      }
    }
    $until = [DateTime]::UtcNow.AddSeconds(15)
    while ([DateTime]::UtcNow -lt $until -and (Test-CleanupAttemptLeaseHeld $attemptDir)) {
      Start-Sleep -Milliseconds 100
    }
    exit 0
  }
  elseif ($mode -in @('queue-start','queue-slot-check','queue-defer','queue-requeue','queue-finish')) {
    $root = Get-QueueRoot $args[1]
    $name = $args[2]
    if ($name -cnotmatch '\A[^\\/:]+\.[bB][aA][tT]\z') { throw 'invalid queue job filename' }
    if ($mode -in @('queue-start','queue-slot-check')) {
      if ((Split-Path -Leaf $root) -eq 'queue' -and ($mode -eq 'queue-slot-check' -or $args[3] -eq 'gpu-warm')) {
        $job = Get-QueueJob (Join-Path $root $name)
        $hold = Get-QueueDispatchHold $root $job $args[4] $args[5]
        if ($hold) {
          $line = "[$([DateTime]::Now.ToString('s'))] GPU hold ${name}: $hold"
          [IO.File]::AppendAllText((Join-Path $root 'logs/gpu_admission.log'), $line + [Environment]::NewLine)
          exit 3
        }
      }
      if ($mode -eq 'queue-start') { Start-QueueJob $root $name $args[4] }
    }
    else {
      $code = if ($mode -eq 'queue-finish') { [int]$args[3] }
      $kind = if ($mode -eq 'queue-defer') { 'gpu_launch_deferred' }
        elseif ($mode -eq 'queue-requeue') { 'gpu_tools_requeue' }
        else { switch ($code) { 0 { '' }; 17 { 'unverified' }; 126 { 'gpu_wait_timeout' }; 127 { 'gpu_lock_timeout' }; 128 { 'mirror_lock_timeout' }; default { 'job_error' } } }
      $job = Get-QueueJob (Join-Path $root "running/$name")
      # The batch has exited. Let readers see its log as soon as the verdict file moves, but keep out other writers
      # and the startup recovery probe (which still requires an exclusive open).
      $stream = Open-QueueLog $root $name 'Read'
      try { Complete-QueueJob $root $job $stream $code $kind } finally { $stream.Dispose() }
      if ($mode -eq 'queue-finish' -and $code -ne 0 -and $args[4] -and (Split-Path -Leaf $root) -eq 'queue') {
        $finalState = Get-QueueState (Join-Path $root "logs/$name.status.json")
        if (-not $finalState -or $finalState.status -cne 'parked') {
          try { & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotqueuefailed $args[4] }
          catch { Write-Warning "failed warm checkout was not marked: $($_.Exception.Message)" }
        }
      }
    }
  }
  elseif ($mode -eq 'wait-file') {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $limit = [int]$args[2]
    while (-not (Test-Path -LiteralPath $args[1] -PathType Leaf)) {
      if ($clock.Elapsed.TotalSeconds -ge $limit) { Write-Host "wait for $($args[1]) expired after $limit seconds"; exit 124 }
      Start-Sleep -Seconds 2
    }
  }
  elseif ($mode -eq 'usage-draft-check') {
    $script:out = $args[1]
    try { Usage-Draft $args[2]; exit 0 }
    catch { Log "checkpoint push stopped, local work kept: $($_.Exception.Message)"; exit 14 }
  }
  elseif ($mode -eq 'init') {
    $script:out = $args[1]
    if ($args[3] -eq 'archive-codex') { Archive-CodexRecord $out }
    $s = @{ run = [guid]::NewGuid().ToString('N'); branch = $args[2]; status = 'running'; reason = ''; failure_kind = ''; commit = ''; started = [DateTime]::UtcNow.ToString('o'); finished = '' }
    if ($env:PC_RUN_TIMING_FILE) { $s.timing_id = Split-Path -Leaf (Split-Path -Parent $env:PC_RUN_TIMING_FILE) }
    if ($env:PC_CODEX_LAUNCH_ID) {
      $s.launch_id = $env:PC_CODEX_LAUNCH_ID
      $s.queue_run = $env:CODEX_QUEUE_RUN
      $s.attempt = [int]$env:PC_CODEX_ATTEMPT
    }
    $oldState = Join-Path $out 'status.json'
    if (Test-Path -LiteralPath $oldState -PathType Leaf) {
      try {
        $old = Get-Content -LiteralPath $oldState -Raw | ConvertFrom-Json
        if ($old.branch -ceq $s.branch) {
          if ($old.github.claimed) {
            $s.prior_claim = @{ issue = $old.github.issue; run = $old.run; branch = $old.branch; comment = $old.github.comment }
          } elseif ($old.prior_claim) { $s.prior_claim = $old.prior_claim }
        }
      } catch { Log 'prior run status unreadable; no local claim recovered from it' }
    }
    Put (Join-Path $out 'status.json') ($s | ConvertTo-Json)
    # Keep any earlier resume note aside. The current run writes a note only when it has resume context.
    $resumePath = Join-Path $out 'resume.txt'
    if (Test-Path -LiteralPath $resumePath) { [IO.File]::Move($resumePath, "$resumePath.$($s.run).previous") }
    # Old run metadata must never turn a later failure into success.
    foreach ($f in @('stop_reason.txt','run_commit.txt','confirmed_commit.txt','partial.txt','checks_node.txt','checks_parity.txt','scratch_path.txt','review_evidence_path.txt','commit.txt','resume_merge_tips.txt','git_log.txt','push_exit.txt','check_exits.txt','profile_guard.xml','checks.txt','smoke_exit.txt','prepare.json','run_checkout.txt','rescue_commit.txt')) { Put (Join-Path $out $f) '' }
  }
  elseif ($mode -eq 'scratch') {
    $script:out = $args[1]
    $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
    if ($s.status -ne 'running' -or $s.scratch) { throw 'scratch directory can only be created once for a running job' }
    $temp = Get-Item -LiteralPath $env:PC_RUN_TEMP -Force
    Assert-PlainDirectory $temp
    $repo = $args[2]
    if ($repo -and (Test-PathInsideRepo $temp.FullName $repo)) { throw 'run scratch root is inside the checkout' }
    $issue = $env:PC_RUNNER_LOCKED_ISSUE
    $prefix = if ($issue -match '\A[1-9][0-9]*\z') { "voidsworn-run-$issue-" } else { 'voidsworn-run-' }
    $dir = New-Item -ItemType Directory -Path (Join-Path $temp.FullName ($prefix + [guid]::NewGuid().ToString('N')))
    $token = [guid]::NewGuid().ToString('N')
    Put (Join-Path $dir.FullName $scratchOwnerFile) $token
    $s | Add-Member -NotePropertyName scratch -NotePropertyValue @{
      path = $dir.FullName; token = $token; created = [string]$dir.CreationTimeUtc.Ticks
    }
    Save-State $s
    if ($s.instruction_run -eq $s.run) {
      $snapshot = (Read (Join-Path $out 'validated_issue.json')) | ConvertFrom-Json
      if ($snapshot.run -eq $s.run -and $snapshot.review) {
        $evidence = $snapshot.review.evidence
        if ($repo -and (Test-PathInsideRepo $evidence $repo)) { throw 'review evidence is inside the checkout' }
        Assert-PlainDirectory (Get-Item -LiteralPath $out -Force)
        $evidenceDir = New-Item -ItemType Directory -Path $evidence
        $s | Add-Member -NotePropertyName review_evidence -NotePropertyValue $evidenceDir.FullName
        Save-State $s
        Put (Join-Path $out 'review_evidence_path.txt') ($evidenceDir.FullName + [Environment]::NewLine)
      }
    }
    Put (Join-Path $out 'scratch_path.txt') ($dir.FullName + [Environment]::NewLine)
    Log "run scratch created: $($dir.FullName)"
    if ($repo) {
      Write-RunProfileRedirects $repo $dir.FullName
      Initialize-AgentProfile $dir.FullName
    }
  }
  elseif ($mode -in @('agent-run','checks-run')) {
    $script:out = $args[1]
    $checkClock = [Diagnostics.Stopwatch]::StartNew()
    if ($args[2] -notin @('codex_issue.bat','work_issue.bat')) { throw 'invalid profile phase launcher' }
    $batch = Join-Path $PSScriptRoot $args[2]
    . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
    if ($mode -eq 'checks-run' -and $args[3] -eq 'manual') {
      # The manual check entry does not own the lane's active run or its scratch.
      $temp = Get-Item -LiteralPath ([IO.Path]::GetTempPath()) -Force
      Assert-PlainDirectory $temp
      $manual = New-Item -ItemType Directory -Path (Join-Path $temp.FullName ('voidsworn-run-' + [guid]::NewGuid().ToString('N')))
      Put (Join-Path $manual.FullName $scratchOwnerFile) ([guid]::NewGuid().ToString('N'))
      try {
        Initialize-AgentProfile $manual.FullName
        $guard = New-GameProfileGuard '' (Get-Location).ProviderPath $manual.FullName
        try { $code = Invoke-ProfilePhase $batch 'agent-checks' (Join-Path $manual.FullName 'agent-profile') $guard }
        finally { Assert-GameProfileUnchanged $guard 'manual checks' }
      } finally {
        if (-not (Cleanup-Paused)) {
          try { Remove-LinkSafeTree $manual.FullName }
          catch { Log 'manual check scratch kept for the janitor' }
        }
      }
    } else {
      $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
      if ($s.status -ne 'running') { throw 'profile guard needs a running job' }
      $profile = Get-AgentProfile $s -Create:($mode -eq 'checks-run')
      $guardFile = Join-Path $out 'profile_guard.xml'
      if ($mode -eq 'agent-run') {
        $guard = New-GameProfileGuard $s.run (Get-Location).ProviderPath (Split-Path -Parent $profile)
        $phaseError = $null
        try { $code = Invoke-ProfilePhase $batch 'agent-profile' $profile $guard -OwnAgentTree:($args[2] -eq 'codex_issue.bat') }
        catch { $phaseError = $_; throw }
        finally {
          try { Assert-GameProfileUnchanged $guard 'agent' }
          catch {
            if (-not $phaseError) { throw }
            Log $_.Exception.Message
          }
        }
        $guard | Export-Clixml -LiteralPath $guardFile -Depth 5
        Put (Join-Path $out 'exit.txt') ([string]$code + [Environment]::NewLine)
      } else {
        # Compare to the pre-agent snapshot, including the gap between agent exit and the checks.
        $guard = Import-Clixml -LiteralPath $guardFile
        if ($guard.run -ne $s.run -or -not $guard.before -or -not $guard.roots) { throw 'profile guard is missing for this run' }
        try { $code = Invoke-ProfilePhase $batch 'agent-smoke' $profile $guard }
        finally { Assert-GameProfileUnchanged $guard 'post-agent checks' }
      }
    }
    if ($mode -eq 'checks-run') {
      if ($args[3] -eq 'manual') {
        if ($code -ne 0 -or (Read (Join-Path $out 'check_exits.txt')) -notmatch '\A-?[0-9]+ -?[0-9]+\z') {
          throw 'checks process did not write its exit codes'
        }
      } else {
        $receipt = Read (Join-Path $out 'smoke_exit.txt')
        if ($code -ne 0 -or $receipt -notin @('0','1','2','3')) { throw 'smoke process did not write its verdict' }
        Write-SmokeResult ([int]$receipt)
      }
      Log ('Guarded check step time: {0:F2} s' -f $checkClock.Elapsed.TotalSeconds)
    }
  }
  elseif ($mode -eq 'agent-stop') {
    # The batch calls this before sandbox handoff if the guard failed or never wrote its exit receipt.
    $script:out = $args[1]
    $s = Read-AgentPhaseState $out
    $key = Get-AgentJobName $out $s.run
    if (-not $key) { throw 'cannot verify the agent tree without a run ID' }
    $gate = Enter-AgentPhaseGate $key
    try { $null = Confirm-AgentPhaseStopped $out $s.run $key 'agent setup failure' -CheckUnrecorded }
    finally { $gate.ReleaseMutex(); $gate.Dispose() }
    if ($args[2]) { Write-AgentPhaseTail $args[2] 'agent supervisor stderr' }
  }
  elseif ($mode -eq 'smoke-checks') {
    # Called by the guarded child, not by the main .bat. The receipt reports failure and time-limit bits,
    # while an infrastructure or profile failure still takes the runner's existing stop path.
    $script:out = $args[1]
    try { Invoke-RunnerSmoke }
    catch {
      Add-Content -LiteralPath (Join-Path $out 'checks.txt') -Value "FAIL: $($_.Exception.Message)" -Encoding UTF8
      Put (Join-Path $out 'smoke_exit.txt') '1'
    }
  }
  elseif ($mode -eq 'checks-scratch') {
    if ($env:PC_RUN_SCRATCH) {
      $script:out = $args[1]
      $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
      if ($s.status -ne 'running' -or -not $s.scratch) { throw 'no scratch recorded for the running job' }
      $path = $env:PC_RUN_SCRATCH
      $dir = Get-OwnedScratch $s.scratch $path
      if (-not $dir) {
        Assert-PlainDirectory (Get-Item -LiteralPath $env:PC_RUN_TEMP -Force)
        $dir = New-Item -ItemType Directory -Path $path
        $s.scratch.token = [guid]::NewGuid().ToString('N')
        $s.scratch.created = [string]$dir.CreationTimeUtc.Ticks
        Put (Join-Path $dir.FullName $scratchOwnerFile) $s.scratch.token
        Save-State $s
        Log "run scratch restored before checks: $path"
      }
      Test-ChecksScratch $path
    } else {
      # The manual Codex checks entry point does not own a run folder.
      Test-ChecksScratch ([IO.Path]::GetTempPath())
    }
  }
  elseif ($mode -eq 'wait') {
    $script:out = $args[1]
    if (-not $env:PC_WAIT_FOR) { exit 0 }
    $p = $env:PC_WAIT_FOR
    if (Test-Path -LiteralPath $p -PathType Container) { $p = Join-Path $p 'status.json' }
    if ([IO.Path]::GetFullPath($p) -eq [IO.Path]::GetFullPath((Join-Path $out 'status.json'))) { throw 'chain stopped: a job cannot wait for itself' }
    $limit = 43200; if ($env:PC_WAIT_SECONDS) { $limit = [int]$env:PC_WAIT_SECONDS }
    $end = [DateTime]::UtcNow.AddSeconds($limit)
    Log "chain waiting for $p"
    $run = ''
    while ($true) {
      if (-not (Test-Path -LiteralPath $p)) { throw 'chain stopped: predecessor status.json is missing; text results cannot prove a confirmed push' }
      $s = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
      if (-not $run) { $run = $s.run }
      if (-not $run -or $run -ne $s.run) { throw 'chain stopped: predecessor run changed while waiting' }
      if ($env:PC_WAIT_RUN -and $s.run -ne $env:PC_WAIT_RUN) { throw 'chain stopped: predecessor run id does not match PC_WAIT_RUN' }
      if ($s.status -eq 'checked_push' -and $s.commit -match '^[0-9a-f]{40,64}$' -and $s.confirmed_commit -eq $s.commit) {
        Log "chain released: confirmed push $($s.branch) $($s.commit) ($($s.status))"; exit 0
      }
      if ($s.status -ne 'running') { throw "chain stopped: predecessor ended $($s.status): $($s.reason)" }
      if ([DateTime]::UtcNow -ge $end) { throw 'chain stopped: predecessor did not finish before the wait limit' }
      Start-Sleep -Milliseconds 500
    }
  }
  elseif ($mode -in @('look-bench-pin','look-bench-fresh','look-bench-checkout')) {
    $mirror = Repo-Mirror
    $source = 'https://github.com/rcbailey12/voidsworn'
    if ($test) {
      if (-not $env:PC_TEST_SOURCE -or -not $mirror) { throw 'test checkout requires PC_TEST_SOURCE and PC_TEST_MIRROR (no live network)' }
      $source = $env:PC_TEST_SOURCE
    }
    if ($mode -eq 'look-bench-pin') {
      $objects = if ($env:R) { $env:R } else { $mirror }
      Put $args[1] ((Get-LookBenchPin $env:AFTER $objects $source) + "`r`n")
      exit 0
    }
    if ($mode -eq 'look-bench-fresh') {
      $scratch = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\','/')
      Assert-PlainDirectory (Get-Item -LiteralPath $scratch -Force)
      $marker = Read (Join-Path $scratch '.voidsworn-run-owner')
      if ($marker -cnotmatch '\A[0-9a-f]{32}\z' -or (Split-Path -Leaf $scratch) -cne "voidsworn-run-$marker") {
        throw 'fresh look bench needs its own marked scratch folder'
      }
      $repo = Join-Path $env:TEMP 'repo'
      if (Test-Path -LiteralPath $repo) { throw 'fresh look bench scratch already has a checkout' }
      Initialize-LookBenchCheckout $repo $mirror $source
      $pin = Get-LookBenchPin $env:AFTER $repo $source
      Fetch-LookBenchPin $repo $mirror $source $pin 'after'
      Must-Git @('-C',$repo,'checkout','-f','--detach',$pin)
      Put $args[1] "$pin`r`n"
      exit 0
    }
    if ($env:LB_EXACT_AFTER) {
      $repo = $env:R
      if ($env:LB_BORROW -and (Split-Path -Leaf (Split-Path -Parent $repo)) -notmatch '\Aslot_gpu_[1-9][0-9]*\z') {
        throw 'look bench can borrow only a GPU slot'
      }
      $afterPin = $env:LB_EXACT_AFTER
      $head = @(Git @('-C',$repo,'rev-parse','--verify','HEAD'))
      if ($gitExit -ne 0 -or $head[0] -cne $afterPin) { throw 'look bench checkout is not at the requested AFTER pin' }
      $toolPin = if ($env:AFTER -ceq $env:LB_TOOL_REF) { $afterPin } else { Get-LookBenchPin $env:LB_TOOL_REF $repo $source }
      if ($toolPin -ne $afterPin) { Fetch-LookBenchPin $repo $mirror $source $toolPin 'tool' -PreferLocal }
      $before = $env:BEFORE
      if (-not $before) {
        $baseline = @(Git @('-C',$repo,'show',"${toolPin}:docs/shots/look_bench/BASELINE.txt"))
        if ($gitExit -ne 0 -or -not $baseline.Count -or -not $baseline[0].Trim()) { throw 'the selected bench tool has no baseline pin' }
        $before = $baseline[0].Trim()
      }
      $beforePin = 'none'
      if ($before -ne 'none') {
        $beforePin = if ($before -ceq $env:AFTER) { $afterPin } elseif ($before -ceq $env:LB_TOOL_REF) { $toolPin }
                     else { Get-LookBenchPin $before $repo $source }
        if ($env:LB_BORROW -and $beforePin -ne $afterPin) { throw 'a borrowed GPU slot cannot switch pins; run the comparison as its own job' }
        if ($beforePin -ne $afterPin) { Fetch-LookBenchPin $repo $mirror $source $beforePin 'before' -PreferLocal }
      }
      $zip = Join-Path $env:TEMP 'look_bench_tool.zip'
      $paths = @('godot/bench/look_bench.gd','godot/bench/look_bench.tscn','godot/bench/capture_hulls.gd',
        'godot/bench/look_moments*.json','godot/tools/picture_provenance.gd','tools/picture_provenance.py','tools/picture_font.json',
        'tools/pc/jobs/look_bench_sheets.py')
      $paths = @(Git (@('-C',$repo,'ls-tree','-r','--name-only',$toolPin,'--','godot/bench','godot/tools/picture_provenance.gd',
        'tools/picture_provenance.py','tools/picture_font.json','tools/pc/jobs/look_bench_sheets.py')) | Where-Object {
          $candidate = $_; @($paths | Where-Object { $candidate -clike $_ }).Count
        })
      if ($gitExit -ne 0 -or 'godot/bench/look_bench.gd' -cnotin $paths) { throw 'no bench script at the tool pin' }
      # The picture stamp reads its glyphs beside the Python helper; without the font every Godot save fails (2822 r3, Dec 3).
      if ('tools/picture_font.json' -cnotin $paths) { throw 'no picture stamp font at the tool pin' }
      Must-Git (@('-C',$repo,'archive','--format=zip',"--output=$zip",$toolPin,'--') + $paths)
      Expand-Archive -LiteralPath $zip -DestinationPath $env:TOOL
      Put $args[1] "$afterPin $beforePin $toolPin`r`n"
      exit 0
    }
    # Compatibility for older installed launchers. New jobs archive just the tool files above.
    $tool = Join-Path $env:LB_HOME 'tool'
    $repo = Join-Path $env:LB_HOME 'repo'
    Initialize-LookBenchCheckout $tool $mirror $source @('docs/shots/look_bench')
    $toolPin = Get-LookBenchPin $env:LB_TOOL_REF $tool $source
    Fetch-LookBenchPin $tool $mirror $source $toolPin 'tool'
    Must-Git @('-C',$tool,'checkout','-f','--detach',$toolPin)
    $before = $env:BEFORE
    if (-not $before) {
      $baseline = @(Git @('-C',$tool,'show','HEAD:docs/shots/look_bench/BASELINE.txt'))
      if ($gitExit -ne 0 -or -not $baseline.Count -or -not $baseline[0].Trim()) { throw 'the selected bench tool has no baseline pin' }
      $before = $baseline[0].Trim()
    }
    Initialize-LookBenchCheckout $repo $mirror $source
    $afterPin = if ($env:AFTER -ceq $env:LB_TOOL_REF) { $toolPin } else { Get-LookBenchPin $env:AFTER $repo $source }
    Fetch-LookBenchPin $repo $mirror $source $afterPin 'after'
    $beforePin = 'none'
    if ($before -ne 'none') {
      $beforePin = if ($before -ceq $env:AFTER) { $afterPin } elseif ($before -ceq $env:LB_TOOL_REF) { $toolPin }
                   else { Get-LookBenchPin $before $repo $source }
      if ($beforePin -ne $afterPin) { Fetch-LookBenchPin $repo $mirror $source $beforePin 'before' }
    }
    Put $args[1] "$afterPin $beforePin`r`n"
  }
  elseif ($mode -eq 'checkout') {
    $script:out = $args[2]; $br = $args[3]
    $repo = [IO.Path]::GetFullPath($args[1]).TrimEnd('\','/')
    if ([IO.Path]::GetFileName($repo) -ne 'repo') { throw "unexpected checkout path $repo" }
    Release-RunnerCheckoutDirectory $repo
    $patterns = @()
    $slot = Split-Path -Leaf (Split-Path -Parent $repo)
    $snapshot = Read (Join-Path $out 'validated_issue.json')
    $body = if ($snapshot) { ($snapshot | ConvertFrom-Json).body } else { '' }
    $baseLines = @(Find-BaseLines $body)
    if ($baseLines.Count -gt 1) { throw 'Base merge stopped: use one Base: <branch> line; no agent started' }
    $required = @('main')
    if ($baseLines.Count) {
      $baseBranch = $baseLines[0].Groups[1].Value.Trim()
      $null = Git @('check-ref-format',"refs/heads/$baseBranch")
      if (-not $baseBranch -or $gitExit -ne 0 -or $baseBranch -clike 'board/pc-out-*') {
        throw "Base merge stopped: invalid branch '$baseBranch'; no agent started"
      }
      if ($baseBranch -cne 'main') { $required += $baseBranch }
    }
    $jobBranches = $required + @($br, "$br-partial")
    $jobBranches = @($jobBranches | Select-Object -Unique)
    if ($args[4]) { $patterns = @($args[4] -split '\s+') }
    elseif ($slot -match '\A(board_[c-l]|slot_(deepseek|deepseekpro|kimi|kimicode|sonnet|opus|openai))\z') {
      # Only the opening fixed block can opt a folder back in. Later prose and older runs never change the profile.
      $fixed = [regex]::Match($body, $fixedBlockPattern).Value
      $excluded = @(Code-CheckoutExclusions $fixed)
      $patterns = @(Code-CheckoutPatterns $excluded)
      if ($excluded.Count) { Log "code checkout excludes: $(($excluded -replace '^contrib$', 'contrib media') -join ', ')" }
    }
    $source = 'https://github.com/rcbailey12/voidsworn'
    $mirror = Repo-Mirror $slot
    if ($test) {
      if (-not $env:PC_TEST_SOURCE -or -not $env:PC_TEST_MIRROR) { throw 'test checkout requires PC_TEST_SOURCE and PC_TEST_MIRROR (no live network)' }
      $source = $env:PC_TEST_SOURCE
    }
    $parent = Split-Path -Parent $mirror
    $null = New-Item -ItemType Directory -Force -Path $parent
    Set-PCGitNonInteractive
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $warm = $env:CODEX_SLOT_ATTEMPT
    if ($warm) {
      if ($test -and ($env:PC_TEST_HELPER -ne '1' -or $env:PC_TEST_HELPER_VT -ne $parent -or
          $mirror -ne (Join-Path $parent 'repo-mirror.git'))) { throw 'warm slot fixture needs the helper and runner to share one local mirror' }
      if ($slot -notin @('board','board_b') -or $env:OJ_SLOTS -ne '1' -or
          $env:OJ_SLOT_KIND -ne 'gpu' -or $patterns.Count) { throw 'invalid Codex warm slot request' }
      $prepared = @{}
      $checkoutOut = $script:out
      $null = [IO.Directory]::CreateDirectory($warm)
      # Wait for the slot and verify leftovers before taking the shared mirror lock.
      & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slot $warm 'codex' -PrepareSlot {
        param($slotRepo)
        # The callback runs in the slot helper's script scope. Keep its prepare and Git logs with this run.
        $script:out = $checkoutOut
        $lock = Open-MirrorWriterLock $mirror $br 'git fetch requested refs from origin' 1800 -ReportWait
        try {
          Log 'prepare mirror lock acquired'
          $prepared.received = Receive-JobMirror $mirror $source $jobBranches $required
          $slotTips = $prepared.received.tips
          if (Test-Path -LiteralPath $slotRepo) {
            $known = @(Git @('-C',$slotRepo,'rev-parse','--verify','HEAD^{commit}'))
            if ($gitExit -ne 0) { throw 'could not pin reused slot history' }
            Copy-PreparedGitObjects $mirror (Join-Path $slotRepo '.git') @($slotTips.Values) $known
          } else {
            Must-Git @('clone','-q','-c','core.autocrlf=false','--local','--no-checkout','--single-branch','--branch','main','--no-tags',$mirror,$slotRepo)
          }
          if ($slotTips.Contains($br)) { $slotTips[$br] } else { $slotTips['main'] }
        } finally { $lock.Dispose() }
      } | ForEach-Object { Log "$_" }
      $received = $prepared.received
      $repo = Read (Join-Path $warm 'slot_repo.txt')
      if (-not $repo -or -not $received) { throw 'GPU slot checkout wrote no preparation receipt' }
      $reuse = $false
    } else {
      $lock = Open-MirrorWriterLock $mirror $br 'git fetch requested refs from origin' 1800 -ReportWait
      Log 'prepare mirror lock acquired'
      $stage = ''
      $delay = 120; if ($test -and $env:PC_TEST_RETRY_SECONDS) { $delay = [int]$env:PC_TEST_RETRY_SECONDS }
      try {
        $received = Receive-JobMirror $mirror $source $jobBranches $required
        # Keep directory-only profiles on trees without a contributor subtree.
        if (-not $args[4] -and $patterns -ccontains $mediaPatterns[0]) {
          $hasContrib = Git @('-C',$mirror,'ls-tree','--name-only',$received.tips['main'],'--','contrib')
          if ($gitExit -ne 0) { throw 'could not verify contributor subtree' }
          if (-not $hasContrib) { $patterns = @(Code-CheckoutPatterns @($excluded | Where-Object { $_ -ne 'contrib' })) }
        }
        Preserve-LastPublication $repo $mirror
        $reuse = Can-ReuseRepo $repo $mirror $patterns
        for ($attempt = 1; -not $reuse -and $attempt -le 3; $attempt++) {
          Log "local clone attempt $attempt/3"
          # Stage the hardlinks while locked, but do not let a blocked rename hold up other lanes.
          $stage = Join-Path (Split-Path -Parent $repo) "repo-clone-failed-$([guid]::NewGuid().ToString('N'))"
          $null = Git @('clone','-q','-c','core.autocrlf=false','--local','--no-checkout','--single-branch','--branch','main','--no-tags',$mirror,$stage)
          if ($gitExit -eq 0) { break }
          if ($attempt -eq 3) { throw 'local clone failed after 3 attempts; see git_log.txt' }
          Log "local clone failed; retry in $delay seconds"; Wait-RunnerTiming 'local clone retry' ($delay * 1000)
        }
        if ($reuse) {
          $known = @(Git @('-C',$repo,'rev-parse','--verify','HEAD^{commit}'))
          if ($gitExit -ne 0) { throw 'could not pin reused checkout history' }
          Copy-PreparedGitObjects $mirror (Join-Path $repo '.git') @($received.tips.Values) $known
        }
      } finally { $lock.Dispose() }
      if (-not $reuse) {
        $null = Clear-RunnerOldMerge $repo
        Keep-Repo $repo 'kept'
        [IO.Directory]::Move($stage, $repo)
      }
      Warn-KeptRepos $repo
    }
    $tips = $received.tips
    Add-ProfileCacheExclude $repo
    # Slot origin must stay local on disk for reset validation. The batch routes publication to GitHub.
    if (-not $warm) { Must-Git @('-C',$repo,'remote','set-url','origin',$source) }
    $refs = @(Get-JobMirrorRefspecs @($tips.Keys) 'refs/remotes/origin')
    Must-Git @('-C',$repo,'config','--replace-all','remote.origin.fetch',$refs[0])
    foreach ($spec in @($refs | Select-Object -Skip 1)) { Must-Git @('-C',$repo,'config','--add','remote.origin.fetch',$spec) }
    # Apply exactly the tips proved under the lock, not whatever happens to be in the mirror now.
    foreach ($branch in $jobBranches) {
      $remoteRef = "refs/remotes/origin/$branch"
      if ($tips.Contains($branch)) { Must-Git @('-C',$repo,'update-ref',$remoteRef,$tips[$branch]) }
      else { Must-Git @('-C',$repo,'update-ref','-d',$remoteRef) }
    }
    if (-not $reuse -and $patterns.Count) {
      # Write the patterns file and settings directly; the checkout below applies them. Passing '/*' as an argument let
      # PowerShell on Linux expand it into root folders, which left out every file (issue 1186, CI).
      Must-Git @('-C',$repo,'config','core.sparseCheckout','true')
      Must-Git @('-C',$repo,'config','core.sparseCheckoutCone','false')
      $null = [IO.Directory]::CreateDirectory((Join-Path $repo '.git/info'))
      Put (Join-Path $repo '.git/info/sparse-checkout') (($patterns -join "`n") + "`n")
    }
    # Issue 1739 (1747 run 2): a rerun started from main alone and its commit kept the earlier tip only as a second
    # parent, so the branch lost run 1's fixes. Start from the delivery tip and only merge main on a conflict.
    # Base and -partial merges follow as before.
    $start = 'refs/remotes/origin/main'
    $earlier = $tips[$br]
    $continuing = [bool]$earlier
    if ($continuing) { $start = "refs/remotes/origin/$br" }
    if ($warm) {
      # The slot reset already checked out this exact pin. Attach its branch without a second worktree checkout.
      $pin = if ($continuing) { $earlier } else { $tips['main'] }
      $head = @(Git @('-C',$repo,'rev-parse','--verify','HEAD'))[0]
      if ($gitExit -ne 0 -or $head -cne $pin) { throw 'GPU slot HEAD does not match the prepared commit' }
      Must-Git @('-C',$repo,'update-ref',"refs/heads/$br",$pin)
      Must-Git @('-C',$repo,'symbolic-ref','HEAD',"refs/heads/$br")
    } else { $null = Git @('-C',$repo,'checkout','--no-overwrite-ignore','-q','-B',$br,$start) }
    $switchExit = $gitExit
    if ($reuse) {
      # A writer may have changed the checkout after eligibility. Stop without discarding its bytes.
      try { $null = Reuse-Caches $repo }
      catch { throw "checkout changed while starting; kept as is: $($_.Exception.Message)" }
    }
    if ($switchExit -ne 0) { throw "git checkout failed (exit $switchExit); see git_log.txt" }
    if ($reuse -and $script:reuseProfileChange) {
      try { Set-RunnerSparseProfile $repo $patterns }
      catch { throw "checkout profile change failed; kept as is: $($_.Exception.Message)" }
      $shown = if (@($patterns).Count) { "filters $((Get-CheckoutExclusionsFromPatterns $patterns) -join ', ')" } else { 'full checkout' }
      Log "sparse checkout profile changed in place ($shown); no tracked edit or untracked file was in a folder it leaves out"
    }
    if ($reuse) { Log 'earlier checkout reused in place; ignored files left in place' }
    $base = @(Git @('-C',$repo,'rev-parse','HEAD'))[0]
    Put (Join-Path $out 'base_commit.txt') $base
    Put (Join-Path $out 'branch_tip.txt') $(if ($continuing) { $earlier })
    $run = (Read (Join-Path $out 'status.json') | ConvertFrom-Json).run
    $record = @{ run = $run; branch = $br; repo = $repo; refs = $tips; checkout = $base; reuse = $reuse; sparsePatterns = $patterns;
      mirror = $mirror; mirrorLocks = 1; exactFetchAttempts = $received.fetchAttempts; watchdogVersion = $env:PC_PREPARED_TOOLS_VERSION }
    # This receipt authorizes lane checkout recovery only. A warm slot keeps unproven work via its own reset.
    if (-not $warm -and $env:PC_RUNNER_LOCKED_ISSUE -and (Test-Path -LiteralPath (Join-Path $out 'status.json') -PathType Leaf)) {
      $checkoutRun = (Read (Join-Path $out 'status.json') | ConvertFrom-Json).run
      if ($checkoutRun -match '\A[0-9a-f]{32}\z') { Put (Join-Path $out 'run_checkout.txt') $checkoutRun }
    }
    if ($continuing) {
      if ($base -ne $earlier) { throw "checkout of the earlier tip of $br did not land on $($earlier); no agent started" }
      Log "continuing $br from its earlier tip $($earlier), not from main alone (issue 1739)"
      $note = "Continued from the earlier tip of $br ($($earlier)): the earlier runs' work is already in this checkout. Keep it; do not restart from main."
      $null = Git @('-C',$repo,'merge-base','--is-ancestor','refs/remotes/origin/main','HEAD')
      if ($gitExit -eq 1) {
        $mainTip = $tips['main']
        $null = Git @('-C',$repo,'merge-tree','--write-tree','--quiet','HEAD',$mainTip)
        if ($gitExit -eq 0) { $note += ' The runner checked origin/main and skipped the merge because there is no conflict.' }
        elseif ($gitExit -eq 1) {
          $null = Git @('-C',$repo,'-c','commit.gpgsign=false','merge','--no-ff','--no-edit','--no-gpg-sign','-m',"Runner: origin/main into the earlier tip of $br",$mainTip)
          if ($gitExit -eq 0) { $note += ' The runner merged origin/main on top and committed the merge.' }
          else {
            $resolved = Resolve-RunnerConflict $repo 'main' $mainTip 'theirs'
            if ($resolved) { $note += " $resolved" }
          }
        } else {
          throw "could not check origin/main for conflicts with $br (git merge-tree exit $gitExit); no agent started (see git_log.txt)"
        }
      } elseif ($gitExit -ne 0) { throw "could not tell whether main is in the earlier tip of $br; no agent started" }
      $resume = Read (Join-Path $out 'resume.txt')
      Put (Join-Path $out 'resume.txt') ("$resume`n$note".Trim())
      Log $note
    }
    $tip = $tips["$br-partial"]
    if ($tip) {
      $null = Git @('-C',$repo,'merge-base','--is-ancestor',$tip,'HEAD')
      if ($gitExit -eq 0) {
        Log "skipping $br-partial at $($tip): already in HEAD"
      } else {
        if ($gitExit -ne 1) { throw "could not tell whether $br-partial is in HEAD; no agent started" }
        if (Merge-Pending $repo) {
          Require-MergeTip $tip
          $resume = "After committing step one, merge the saved $br-partial at $($tip) before working on the brief. Resolve and commit any clash before continuing."
        } else {
          Log "resuming $br-partial at $($tip)"
          $null = Git @('-C',$repo,'-c','commit.gpgsign=false','merge','--no-edit','--no-gpg-sign',$tip)
          $resolved = if ($gitExit -ne 0) { Resolve-RunnerConflict $repo "$br-partial" $tip 'ours' }
          $resume = "Resumed by merging $br-partial ($($tip)). Inspect and finish this work; do not restart it from main."
          if ($resolved) { $resume += " $resolved" }
        }
        $message = (Git @('-C',$repo,'log','-1','--format=%B',$tip)) -join "`n"
        $note = [regex]::Match($message, '(?ms)^## Runner resume note \(issue 818\)\r?\n.*?^## End runner resume note')
        if ($note.Success) { $resume += "`n`n" + $note.Value }
        # Keep the continuation note written above (issue 1739).
        $earlierNote = Read (Join-Path $out 'resume.txt')
        Put (Join-Path $out 'resume.txt') ("$earlierNote`n$resume".Trim())
      }
    }
    $record.elapsedMs = $clock.ElapsedMilliseconds
    Put (Join-Path $out 'prepare.json') ($record | ConvertTo-Json -Depth 5)
    Log "prepare checkout ready: $base ($($record.elapsedMs) ms); prepare.json"
  }
  elseif ($mode -eq 'ship-slot-pins') {
    $script:out = $args[1]
    if (-not $args[2]) { throw 'ship checkout needs a branch' }
    $branches = @('main', $args[2], $args[3] | Where-Object { $_ } | Select-Object -Unique)
    foreach ($branch in $branches) {
      $null = Git @('check-ref-format',"refs/heads/$branch")
      if ($gitExit -ne 0 -or $branch -clike 'board/pc-out-*') { throw "invalid ship job branch: $branch" }
    }
    $mirror = Repo-Mirror
    $source = if ($test) { $env:PC_TEST_SOURCE } else { 'https://github.com/rcbailey12/voidsworn' }
    if (-not $source -or -not $mirror) { throw 'ship checkout needs a source and mirror' }
    Set-PCGitNonInteractive
    $pins = Update-SharedMirror $mirror $source $args[2] 3 -ReportWait -Branches $branches -Required $branches
    $resolvedPins = @()
    $pinLines = @()
    foreach ($pair in @(@('ship_pin.txt',$args[2],$args[4]), @('paint_pin.txt',$args[3],$args[5]))) {
      if (-not $pair[1]) { continue }
      $head = $pins[$pair[1]]
      if ($head -cnotmatch '\A[0-9a-f]{40}\z') { throw "could not pin $($pair[1])" }
      $pin = $head
      $want = if ($pair.Count -gt 2 -and $pair[2]) { [string]$pair[2] } else { '' }
      if ($want) {
        $wantLower = $want.ToLowerInvariant()
        $onBranch = $false
        if ($wantLower -cmatch '\A[0-9a-f]{40}\z') {
          $resolved = @(Git @('--git-dir',$mirror,'rev-parse','--verify','--quiet',"${wantLower}^{commit}"))
          if ($gitExit -eq 0 -and $resolved.Count -eq 1 -and $resolved[0] -ceq $wantLower) {
            $null = Git @('--git-dir',$mirror,'merge-base','--is-ancestor',$wantLower,$head)
            if ($gitExit -eq 0) { $onBranch = $true }
            elseif ($gitExit -ne 1) { throw "could not check pin $wantLower against $($pair[1]) (git exit $gitExit)" }
          }
        }
        if (-not $onBranch) {
          $shown = if ($want -cmatch '\A[0-9A-Za-z._:/-]{1,128}\z') { $want } else { 'invalid pin' }
          $err = "pin: $($pair[1]) is $head, not $shown; nothing was built"
          Put (Join-Path $out 'ship_pin_error.txt') $err
          Write-Output $err
          exit 15
        }
        $pin = $wantLower
        $pinLines += "pin $pin is on $($pair[1]) (head $head); building the pin"
      }
      $resolvedPins += ,@($pair[0], $pin)
    }
    foreach ($line in $pinLines) { Write-Output $line }
    foreach ($entry in $resolvedPins) { Put (Join-Path $out $entry[0]) $entry[1] }
  }
  elseif ($mode -eq 'ship-slot-cache') {
    $pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
    $floor = (Get-PcDiskSettings (Join-Path $pcRoot 'work217/runner_settings.txt')).Floor
    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($pcRoot))
    if ((Read-PcFreeBytes $drive) -ge $floor * 1GB) {
      Write-Host "import cache kept: free space meets the $floor GB floor"
    } else {
      & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotdropcache $args[1] $args[2]
    }
  }
  elseif ($mode -eq 'slot-codex-published') {
    $script:out = $args[2]; $br = $args[3]; $published = $args[4]
    $warm = $env:CODEX_SLOT_ATTEMPT
    if (-not $warm -or $br -cnotmatch '\Acodex/issue-[1-9][0-9]*\z' -or
        $published -cnotin @($br,"$br-partial")) { throw 'invalid Codex slot publication receipt' }
    $repo = Read (Join-Path $warm 'slot_repo.txt')
    $pin = Read (Join-Path $out 'confirmed_commit.txt')
    if ($repo -ne $args[1] -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'Codex slot publication was not confirmed' }
    $head = @(Git @('-C',$repo,'rev-parse','--verify','HEAD'))[0]
    if ($gitExit -ne 0 -or $head -ne $pin) { throw 'Codex slot HEAD does not match confirmed publication' }
    $held = & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotcheck $warm
    if ($held -notmatch '\Aheld (.+)\|[0-9a-f]{32}\z' -or (Join-Path $Matches[1] 'repo') -ne $repo) {
      throw 'Codex slot lease does not match the publication repo'
    }
    $snapshot = Read (Join-Path $out 'validated_issue.json')
    $body = if ($snapshot) { ($snapshot | ConvertFrom-Json).body } else { '' }
    $baseLines = @(Find-BaseLines $body)
    if ($baseLines.Count -gt 1) { throw 'Codex slot publication requires at most one Base branch' }
    $base = if ($baseLines.Count) { $baseLines[0].Groups[1].Value.Trim() } else { 'main' }
    $null = Git @('check-ref-format',"refs/heads/$base")
    if (-not $base -or $gitExit -ne 0 -or $base -clike 'board/pc-out-*') { throw 'invalid Base branch for Codex slot publication' }
    $mirror = Repo-Mirror
    $source = if ($test) { $env:PC_TEST_SOURCE } else { 'https://github.com/rcbailey12/voidsworn' }
    if (-not $mirror -or -not $source) { throw 'Codex slot publication fetch needs a source and mirror' }
    $ref = "refs/slot-published/$published"
    Set-PCGitNonInteractive
    $lock = Open-MirrorWriterLock $mirror $br 'record confirmed GPU slot commit' 1800 -ReportWait
    try {
      try {
        $fetch = Invoke-MirrorFetch $mirror $source @(Get-JobMirrorRefspecs @($base,$published)) 180 -NoWriteFetchHead
        Write-GitLog $fetch.Lines
        if ($fetch.Code -ne 0) { throw "git fetch exited $($fetch.Code)" }
      } catch {
        throw "confirmed push to $published, but mirror fetch failed for $base and ${published}: $($_.Exception.Message); see git_log.txt"
      }
      # Keep the confirmed commit, not a newer branch tip, even after GitHub retires the delivery branch.
      $null = Git @('--git-dir',$mirror,'update-ref',$ref,$pin)
      if ($gitExit -ne 0) { throw "confirmed push to $published, but could not record $pin in the mirror; see git_log.txt" }
    } finally { $lock.Dispose() }
    & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotwrite $warm published codex $pin -Paths $published
    Must-Git @('-C',$repo,'checkout','--detach','-q',$pin)
    $tip = @(Git @('-C',$repo,'rev-parse','--verify','--quiet',"refs/heads/$br"))
    if ($gitExit -eq 0 -and $tip[0] -eq $pin) { Must-Git @('-C',$repo,'update-ref','-d',"refs/heads/$br",$pin) }
    Log "GPU slot publication recorded locally at $pin"
  }
  elseif ($mode -eq 'tier-brief') {
    $repo = $args[1]; $script:out = $args[2]; $bodyFile = $args[3]
    # Codex installs the whole tools tree. Workhorse installs tools/pc alone, so use its prepared checkout there.
    $classifier = Join-Path $PSScriptRoot '../ci/tier_floor.js'
    if (-not (Test-Path -LiteralPath $classifier -PathType Leaf)) {
      $classifier = Join-Path $repo 'tools/ci/tier_floor.js'
    }
    # The runner has fetched main and handled Base. Include carried changes from earlier runs.
    $pathsFile = Join-Path $out 'tier_paths.z'
    Must-Git @('-C', $repo, 'diff', '--name-only', '--no-renames', '-z', "--output=$pathsFile", 'refs/remotes/origin/main...HEAD', '--')
    $plan = @(& node $classifier $pathsFile $bodyFile)
    if ($LASTEXITCODE -ne 0 -or $plan.Count -ne 2 -or
        $plan[0] -cnotmatch '\Afloor=(light|normal|heavy)\z' -or $plan[1] -cnotmatch '\Atier=(light|normal|heavy)\z') {
      throw 'could not determine the pre-agent tier; no agent started'
    }
    $tier = $plan[1].Substring(5)
    Put (Join-Path $out 'effective_tier.txt') ($tier + "`n")
    Log "pre-agent tier: $tier ($($plan[0]))"
    Write-Output "- Effective tier before your edits: $tier. CI determines the final tier from the delivered diff."
    Write-Output '- Run the check on the job''s "Done when" line.'
    if ($tier -eq 'normal') {
      Write-Output '- Also run focused checks for the files you change.'
    } elseif ($tier -eq 'heavy') {
      Write-Output '- Also run focused checks for the files you change. If full local coverage is needed, the standing'
      Write-Output '  checks are node contrib/opus/tools/run_all_checks.js. For parity, run tools\pc\parity.bat nopause from cmd.exe.'
    }
  }
  elseif ($mode -eq 'base') {
    $repo = $args[1]; $script:out = $args[2]
    $body = [IO.File]::ReadAllText($args[3])
    $lines = @(Find-BaseLines $body)
    if ($lines.Count -eq 0) { exit 0 }
    if ($lines.Count -ne 1) { throw 'Base merge stopped: use one Base: <branch> line; no agent started' }
    $base = $lines[0].Groups[1].Value.Trim()
    $null = Git @('check-ref-format',"refs/heads/$base")
    if (-not $base -or $gitExit -ne 0) { throw "Base merge stopped: invalid branch '$base'; no agent started" }
    # Base: main is the normal starting base, already handled by checkout's rerun conflict check.
    if ($base -ceq 'main') { exit 0 }
    Log "Base: merging the fetched origin/$base before the agent"
    $prepared = Read (Join-Path $out 'prepare.json')
    if ($prepared) {
      $record = $prepared | ConvertFrom-Json
      $run = (Read (Join-Path $out 'status.json') | ConvertFrom-Json).run
      if ($record.run -cne $run -or $record.repo -ne [IO.Path]::GetFullPath($repo)) { throw 'Base merge stopped: preparation record is for another run or checkout' }
      $tip = $record.refs.PSObject.Properties[$base].Value
    } else {
      # Direct and mixed-version runner calls do not have a preparation record.
      $tip = @(Git @('-C',$repo,'rev-parse','--verify',"refs/remotes/origin/$base^{commit}"))[0]
    }
    if ($tip -cnotmatch '\A[0-9a-f]{40,64}\z') { throw "Base merge stopped: origin/$base was not fetched during checkout; no agent started" }
    if (Merge-Pending $repo) {
      $known = (Read (Join-Path $out 'resume_merge_tips.txt')) -split '\s+'
      $null = Git @('-C',$repo,'merge-base','--is-ancestor',$tip,'HEAD')
      if ($gitExit -eq 0 -or $tip -in $known) { exit 0 }
      if ($gitExit -ne 1) { throw "could not check origin/$base before the agent; see git_log.txt" }
      Require-MergeTip $tip
      $file = Join-Path $out 'resume.txt'
      Put $file ("$(Read $file)`nAfter the resume merges above, merge the requested Base origin/$base at $tip before working on the brief. Resolve and commit any clash before continuing.".Trim())
      exit 0
    }
    # --no-ff makes the runner commit a real merge even when a fast-forward is possible. No editor or signing prompt.
    $null = Git @('-C',$repo,'-c','commit.gpgsign=false','merge','--no-ff','--no-edit','--no-gpg-sign','-m',"Runner Base: origin/$base", $tip)
    if ($gitExit -ne 0) {
      $mergeError = "Base merge failed for origin/$base"
      $files = if (Merge-Pending $repo) { @(Merge-Conflicts $repo) }
      if ($files) {
        # Lane checkouts keep the live conflict for inspection. Only a leased slot must go back clean.
        $slotAttempt = if ($env:CODEX_SLOT_ATTEMPT) { $env:CODEX_SLOT_ATTEMPT } else { $out }
        if ((Read (Join-Path $slotAttempt 'slot_repo.txt')) -ne $repo) {
          throw "$mergeError; checkout and conflict kept; no agent started (see git_log.txt)"
        }
        $patch = Join-Path $out 'base_conflict.patch'
        try {
          # Diff against HEAD to include both the clash on disk and the files the merge already staged.
          Must-Git @('-C',$repo,'diff','--binary','--no-ext-diff','--no-textconv','--no-color',("--output=$patch"),'HEAD')
          if (-not [IO.File]::Exists($patch)) { throw 'no base_conflict.patch was written' }
          Put (Join-Path $out 'base_conflicts.txt') ($files -join "`n")
        } catch {
          throw "$mergeError; could not save conflict evidence ($($_.Exception.Message)); merge kept, no agent started"
        }
        try {
          $held = & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotcheck $slotAttempt
          if ($held -notmatch '\Aheld (.+)\|[0-9a-f]{32}\z' -or (Join-Path $Matches[1] 'repo') -ne $repo) {
            throw 'GPU slot lease does not match the Base merge checkout'
          }
          Must-Git @('-C',$repo,'merge','--abort')
        }
        catch { throw "$mergeError; saved $patch but could not abort ($($_.Exception.Message)); no agent started" }
        throw "$mergeError; saved $patch and base_conflicts.txt, then aborted the merge; no agent started (see git_log.txt)"
      }
      throw "$mergeError; no agent started (see git_log.txt)"
    }
    $note = "Base already merged by the runner: origin/$base ($tip). The merge is committed; do not merge it yourself."
    $resume = Read (Join-Path $out 'resume.txt')
    Put (Join-Path $out 'resume.txt') ("$resume`n$note".Trim())
    Log $note
  }
  elseif ($mode -eq 'check-conflicts') {
    $repo = $args[1]; $script:out = $args[2]
    $files = @(Merge-Conflicts $repo)
    $blocked = (Merge-Pending $repo) -or $files.Count -gt 0
    if ($blocked) { Log "unfinished merge; unmerged paths: $($files -join ', ')" }
    foreach ($tip in @((Read (Join-Path $out 'resume_merge_tips.txt')) -split '\s+' | Where-Object { $_ })) {
      if ($tip -cnotmatch '\A[0-9a-f]{40,64}\z') { throw 'invalid pending merge pin; nothing pushed' }
      $null = Git @('-C',$repo,'merge-base','--is-ancestor',$tip,'HEAD')
      if ($gitExit -eq 1) { Log "required merge $tip is not in HEAD"; $blocked = $true }
      elseif ($gitExit -ne 0) { throw 'could not verify the pending merge; nothing pushed' }
    }
    if (-not $blocked) {
      $head = Read (Join-Path $out 'pre_agent_head.txt')
      if ($head -cnotmatch '\A[0-9a-f]{40,64}\z') { throw 'missing pre-agent HEAD; nothing pushed' }
      $env:LC_ALL = 'C'
      $words = @('-C',$repo,'diff','--check',$head,'--')
      if ($args[3] -eq 'staged') { $words = @('-C',$repo,'diff','--cached','--check',$head,'--') }
      $lines = @(Git $words)
      if ($gitExit -notin @(0,2)) { throw 'could not check for conflict markers; nothing pushed (see git_log.txt)' }
      $markers = @($lines | Where-Object { $_ -match ':[0-9]+: leftover conflict marker' })
      if ($markers.Count) { $markers | ForEach-Object { Log $_ }; $blocked = $true }
    }
    if ($blocked) {
      Log $mergeFailure
      State 'failed' $mergeFailure
      exit 13
    }
    # Both launchers run this check before their first git add, and again after staging.
    if ($args[3] -ne 'staged') { Expand-DeliverySparseProfile ([IO.Path]::GetFullPath($repo)) }
    exit 0
  }
  elseif ($mode -eq 'board-dryrun') {
    $script:out = $args[1]
    $null = New-Item -ItemType Directory -Force -Path $out
    $script:boardReadOnly = $true
    if ($test -and (-not $env:PC_TEST_GH -or -not $env:PC_TEST_GH_DB)) { throw 'test board audit requires fake gh and PC_TEST_GH_DB' }
    $issues = @(Gh-Pages 'issues?state=open&per_page=100')
    $pulls = @(Gh-Pages 'pulls?state=open&per_page=100')
    $branches = @(Gh-Pages 'branches?per_page=100')
    $report = @("Board dry run (UTC): $([DateTime]::UtcNow.ToString('o')); no claims or agent calls")
    foreach ($i in ($issues | Sort-Object number)) {
      if ($i.pull_request -or $i.state -ne 'open') { continue }
      $seats = @($i.labels | ForEach-Object { if ($_ -is [string]) { $_ } else { $_.name } } | Where-Object { $_ -in @('codex','muse','opus') })
      foreach ($prefix in $seats) {
        try {
          $null = Validate-Job $i ([string]$i.number) $prefix $pulls $branches
          $report += "#$($i.number) [$prefix] ACCEPT"
        } catch { $report += "#$($i.number) [$prefix] REFUSE: $($_.Exception.Message)" }
      }
    }
    Put (Join-Path $out 'board_audit.txt') (($report -join "`n") + "`n")
    $report | ForEach-Object { Log $_ }
    exit 0
  }
  elseif ($mode -eq 'announce') {
    $script:out = $args[1]
    $issue = $args[2]
    if ($issue -notmatch '^[1-9][0-9]*$') { throw 'invalid job issue number; no agent started' }
    if ($test -and (-not $env:PC_TEST_GH -or -not $env:PC_TEST_GH_DB)) { throw 'test claim requires fake gh and PC_TEST_GH_DB (no live GitHub); no agent started' }
    $lock = $null
    $canClaim = $args[7] -eq 'real' -or $test
    $holdsRunLock = $env:PC_RUNNER_LOCKED_ISSUE -eq $issue
    if ($canClaim -and -not $holdsRunLock) { $lock = Issue-Lock $issue }
    try {
      $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
      $repo = $args[4]
      $i = Require-Gh 'GET' "issues/$issue"
      if ($i.state -ne 'open' -or $i.pull_request) { throw "job refused: issue #$issue is not an open job (state: $($i.state)); no agent started" }
      $launchBranch = $args[8]
      if (-not $launchBranch) { $launchBranch = $s.branch }
      $comments = $null
      $stale = $null
      $author = ''
      if ($canClaim) {
        $author = (Require-Gh 'GET' 'user').login
        if (-not $author) { throw 'cannot verify the runner GitHub login; no agent started' }
      }
      if (@($i.labels | Where-Object { $_.name -eq 'running' -or $_ -eq 'running' }).Count) {
        # A lock held only for this announce step does not prove the old agent has stopped.
        if ($canClaim -and $holdsRunLock) {
          $comments = @(Gh-Pages "issues/$issue/comments?per_page=100")
          $stale = Find-DeadClaim $issue $s $comments $author
        }
        if (-not $stale) { throw "job refused: issue #$issue already carries running; another run owns the claim; no agent started" }
        # Validate the new assignment before changing the stale claim. Keep every other label intact.
        $i.labels = @($i.labels | Where-Object { $_.name -ne 'running' -and $_ -ne 'running' })
      }
      $body = Validate-Job $i $issue $args[3] @() @() $launchBranch -ReadClaimRefs
      if ($null -eq $comments) { $comments = @(Gh-Pages "issues/$issue/comments?per_page=100") }
      # Snapshot exactly what was validated. Prep must never re-fetch a possibly changed or older brief.
      $snapshot = @{ number = $issue; title = $i.title; body = $body; run = $s.run }
      $review = Review-Delivery $body $s.run $out
      if ($review) { $snapshot.review = $review }
      Put (Join-Path $out 'validated_issue.json') ($snapshot | ConvertTo-Json)
      $s | Add-Member -NotePropertyName instruction_run -NotePropertyValue $s.run -Force
      Save-State $s
      # Dry runs validate read-only. Only fixture tests may write to their fake GitHub.
      if ($args[7] -ne 'real' -and -not $test) { Log "job validated: issue #$issue (dry run, no claim written)"; exit 0 }
      $head = (Require-Gh 'GET' 'git/ref/heads/main').object.sha
      # Issue 947: the public status comment names the lane, never the machine or a PC path (folder stays in local state only).
      $board = Split-Path -Leaf (Split-Path -Parent $repo)
      $lane = switch -Regex ($board) {
        '^board$' { 'main' }
        '^board_[b-l]$' { $board.Substring(6).ToUpperInvariant() }
        default { 'other' }
      }
      $g = @{ issue = $issue; seat = $args[3]; folder = $repo; lane = $lane;
        started = [DateTime]::UtcNow.ToString('o'); ceiling = $args[5]; resume = $args[6]; comment = 0;
        start_commit = $head; claimed = $false; author = $author; marker = "<!-- voidsworn-runner-status branch=$($s.branch) -->" }
      $s | Add-Member -NotePropertyName github -NotePropertyValue $g -Force
      Save-State $s
      if ($stale) {
        # Re-read under the lock after validation. A comment replaced by another run is not ours to clear.
        $comments = @(Gh-Pages "issues/$issue/comments?per_page=100")
        $checked = Find-DeadClaim $issue $s $comments $author
        if (-not $checked -or $checked.run -cne $stale.run -or $checked.comment -ne $stale.comment) {
          throw 'job refused: stale claim changed during validation; no agent started'
        }
        $null = Invoke-Gh 'DELETE' "issues/$issue/labels/running"
        if (-not $ghOK) { throw 'could not clear this PC''s dead claim; no agent started' }
        Save-ClaimReceipt $issue @{}
        Log "cleared this PC's dead claim for issue #$issue, run $($stale.run)"
      }
      $null = Invoke-Gh 'GET' 'labels/running'
      if (-not $ghOK) { $null = Require-Gh 'POST' 'labels' @{ name = 'running'; color = '1D76DB'; description = 'An agent is working this issue' } }
      $null = Require-Gh 'POST' "issues/$issue/labels" @{ labels = @('running') }
      $g.claimed = $true
      # Reuse this branch's comment on retries instead of adding a new comment every run.
      try {
        foreach ($comment in $comments) { if (Test-RunnerComment $comment $author $s.branch) { $g.comment = $comment.id } }
        $payload = @{ body = (Status-Body $s 'running' '') }
        if ($g.comment) { $null = Require-Gh 'PATCH' "issues/comments/$($g.comment)" $payload }
        else { $reply = Require-Gh 'POST' "issues/$issue/comments" $payload; $g.comment = $reply.id }
        if (-not $g.comment) { throw 'claim comment has no id; no agent started' }
        if ($holdsRunLock) { Save-ClaimReceipt $issue @{ run = $s.run; branch = $s.branch; comment = $g.comment } }
        $claimedIssue = Require-Gh 'GET' "issues/$issue"
        $claimedComment = Require-Gh 'GET' "issues/comments/$($g.comment)"
        $receipt = @{ comment = $g.comment; branch = $s.branch; run = $s.run }
        if (-not @($claimedIssue.labels | Where-Object { $_.name -eq 'running' -or $_ -eq 'running' }).Count -or
          -not (Test-ClaimComment $claimedComment $receipt $author)) {
          throw 'claim did not land: running label and owned status comment must read back; no agent started'
        }
        Save-State $s
      } catch {
        # Still under the issue lock: no other local seat can have acquired this label in between.
        $null = Invoke-Gh 'DELETE' "issues/$issue/labels/running"
        if ($ghOK -and $holdsRunLock) { Save-ClaimReceipt $issue @{} }
        $g.claimed = $false; Save-State $s
        throw
      }
      Log "job claimed: issue #$issue by $($g.seat), run $($s.run); current instruction validated"
    } finally { if ($lock) { $lock.Dispose() } }
    exit 0
  }
  elseif ($mode -eq 'fetch') {
    $repo = $args[1]; $script:out = $args[2]
    Set-PCGitNonInteractive
    Retry-Git 'branch fetch' (@(PCGitNetworkOptions) + @('-C',$repo,'fetch','-q','--no-tags','--no-prune','--no-prune-tags','--refmap=','origin',$args[3]))
  }
  elseif ($mode -eq 'push') {
    $repo = $args[1]; $branch = $args[2]; $pushMode = $args[3]
    if ($pushMode -notin @('real','dry','test')) { throw 'invalid push mode' }
    Set-PCGitNonInteractive
    $words = @(PCGitNetworkOptions) + @('-C',$repo,'push')
    if ($pushMode -eq 'dry') { $words += '--dry-run' }
    $words += @('origin',"HEAD:refs/heads/$branch")
    $result = Invoke-BoundedMirrorGit $words 900 'branch push'
    # The batch maps a failed push to exit 8. Keep Git's actual exit for the failure block and distinguish commit from confirm.
    if ($env:PC_RUNNER_LOCKED_ISSUE -and $env:O) {
      try { Put (Join-Path $env:O 'push_exit.txt') $result.Code } catch { Write-Host 'WARNING: could not record the push exit code' }
    }
    $result.Lines | Write-Output
    if ($result.Code -eq 124) { Write-Output 'push timed out after 900 seconds' }
    exit $result.Code
  }
  elseif ($mode -eq 'preflight') {
    $script:out = $args[1]; $repo = $args[2]; $kind = $args[3]; $exe = $args[4]; $model = $args[5]; $variant = $args[6]
    $prompt = 'Reply with exactly RUNNER_READY. Do not use tools or read any files.'
    if ($test -and $env:PC_TEST_PREFLIGHT) { $exe = $env:PC_TEST_PREFLIGHT }
    # The probe must use the same verified kill as an agent, including when taskkill cannot enumerate its tree.
    . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
    $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
    $probeProfile = Get-AgentProfile $s
    Initialize-RunTree
    $cap = 90; if ($test -and $env:PC_TEST_PREFLIGHT_SECONDS) { $cap = [int]$env:PC_TEST_PREFLIGHT_SECONDS }
    $maxAttempts = if ($kind -eq 'codex') { 2 } else { 1 }
    $probeLog = Join-Path $out 'preflight_log.txt'
    Put $probeLog ''
    for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
      # A retry must not accept a reply left by a probe that was killed.
      $probe = Join-Path $s.scratch.path $(if ($attempt -eq 1) { 'preflight' } else { 'preflight-retry' })
      $null = New-Item -ItemType Directory -Path $probe
      switch ($kind) {
        'opencode' { $words = @('run','--auto','--format','json','-m',$model,'--dir',$probe); if ($variant) { $words += @('--variant',($variant -replace '^--variant\s+','')) }; $words += $prompt }
        'kimi' { $words = @('-m',$model,'--output-format','text','-p',$prompt) }
        'codex' { $words = @('exec','--ignore-user-config','-c','windows.sandbox=unelevated','-m',$model,'-c','model_reasoning_effort=low','--ephemeral','--skip-git-repo-check','--color','never','-C',$probe,'-o',(Join-Path $probe 'reply.txt'),$prompt) }
        default { throw "unknown preflight harness $kind" }
      }
      $label = "preflight attempt $attempt of ${maxAttempts}: $kind $model"
      Log $label
      [IO.File]::AppendAllText($probeLog, "$label`n", $utf8)
      $psi = New-Object Diagnostics.ProcessStartInfo
      $psi.FileName = $exe; $psi.Arguments = ($words | ForEach-Object { Quote $_ }) -join ' '
      if ($exe -match '\.(cmd|bat)$') { $psi.FileName = $env:COMSPEC; $psi.Arguments = '/d /s /c ""' + $exe + '" ' + $psi.Arguments + '"' }
      $psi.WorkingDirectory = $probe; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
      $psi.RedirectStandardInput = $true
      $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
      Set-AgentProfile $psi $probeProfile
      $p = New-Object Diagnostics.Process; $p.StartInfo = $psi
      $null = $p.Start(); try { $p.StandardInput.Close() } catch { }
      $stdout = $p.StandardOutput.ReadToEndAsync(); $stderr = $p.StandardError.ReadToEndAsync()
      $null = $p.Handle
      $tree = @{}; $tree[$p.Id] = $p
      try {
        $timedOut = -not $p.WaitForExit($cap * 1000)
        if ($timedOut) {
          Stop-RunTree $p $tree (Join-Path $out 'preflight_kill_log.txt')
        } else {
          $p.WaitForExit(); $code = $p.ExitCode
        }
      } finally {
        Update-RunTree $tree
        if (@($tree.Values | Where-Object { -not $_.HasExited }).Count) { Stop-RunTree $p $tree (Join-Path $out 'preflight_kill_log.txt') }
        foreach ($child in $tree.Values) { $child.Dispose() }
      }
      $raw = $stdout.Result + "`n" + $stderr.Result
      [IO.File]::AppendAllText($probeLog, "$raw`n", $utf8)
      if (-not $timedOut) { break }
      $timeoutReason = "$kind timed out after $cap seconds"
      [IO.File]::AppendAllText($probeLog, "$timeoutReason`n", $utf8)
      if ($attempt -lt $maxAttempts) {
        Log "preflight attempt $attempt failed: $timeoutReason; retrying once in run $($s.run)"
      } else {
        $failureCode = 124
        $failureKind = 'preflight_timeout'
        throw "preflight failed: $timeoutReason"
      }
    }
    $reply = Read (Join-Path $probe 'reply.txt')
    if ($kind -eq 'kimi') {
      # Kimi Code prints its thinking and its answer as bullet lines, then a 'To resume this session' line (first live run,
      # Nov 15): the reply is the answer line, bullet stripped.
      $reply = ''
      foreach ($line in ($stdout.Result -split '\r?\n')) { $t = ($line -replace '^[^A-Za-z0-9_]+','').Trim(); if ($t -eq 'RUNNER_READY') { $reply = $t } }
    }
    if ($kind -eq 'opencode') {
      $reply = ''
      foreach ($line in ($stdout.Result -split '\r?\n')) {
        try { $ev = $line | ConvertFrom-Json; if ($ev.type -eq 'text') { $reply += [string]$ev.part.text } } catch { }
      }
    }
    $problem = @($raw -split '\r?\n' | Where-Object { $_ -match '(?i)"type"\s*:\s*"error"|"is_error"\s*:\s*true|credit balance|no credential|not logged|unauthori[sz]ed|quota|rate.limit|expired|error:|"error"\s*:' } | Select-Object -Last 1)
    if ($code -ne 0 -or $problem.Count -or $reply.Trim() -ne 'RUNNER_READY') {
      $failureCode = $code
      $why = if ($problem.Count) { $problem[0] } else { @($raw -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -Last 1) -join '' }
      $why = ($why -replace '\s+',' ').Trim(); if ($why.Length -gt 350) { $why = $why.Substring(0,350) }
      throw "preflight failed: $kind exit $code; $why (see preflight_log.txt)"
    }
    Log "preflight passed: $kind $model"
  }
  elseif ($mode -in @('space', 'capture-space')) {
    # Run before the chain wait, fetch, claim or agent start.
    $script:out = $args[1]; $setf = $args[2]; $target = $args[3]
    if ($test -and $env:PC_TEST_SETTINGS) { $setf = $env:PC_TEST_SETTINGS }
    $limits = Get-PcDiskSettings $setf
    $floor = $limits.Floor
    $pcRoot = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($target)))
    $root = $drive.Name.TrimEnd('\')
    $script:spaceSequence = if ($test -and $env:PC_TEST_SPACE_SEQUENCE_MB -match '^\d+(,\d+)+$') {
      ,($env:PC_TEST_SPACE_SEQUENCE_MB -split ',')
    }
    $script:spaceRead = 0
    $free = $null
    if ($mode -eq 'space' -and -not $test -and $args[4] -eq 'real' -and $env:PC_RUNNER_LOCKED_ISSUE -and
        $env:PC_PREPARED_DISK -match '\A([^|]+)\|(\d{1,16})\|(\d{1,19})\z' -and $Matches[1] -eq $drive.Name) {
      $now = [DateTime]::UtcNow
      $stamp = 0L
      if ([long]::TryParse($Matches[3], [ref]$stamp) -and $stamp -ge $now.AddSeconds(-60).Ticks -and $stamp -le $now.Ticks -and
          [long]$Matches[2] -ge $floor * 1GB) { $free = [long]$Matches[2] }
    }
    if ($null -eq $free) { $free = Read-PcFreeBytes $drive }
    if ($mode -eq 'space' -and $args[4] -eq 'real' -and (-not $test -or $script:spaceSequence)) {
      if ($free -lt $floor * 1GB) {
        $free = Wait-PcDiskFloor $pcRoot $drive $free $floor
      } elseif ($free -lt $limits.Target * 1GB) {
        Log "drive $root is below janitor_free_gb=$($limits.Target) but meets the $floor GB job floor; starting cleanup in the background"
        Invoke-RunnerDiskJanitor $pcRoot -Background
      }
      Update-PcDiskAlert $pcRoot $free $floor
    }
    $freeGB = [math]::Round($free / 1GB, 1)
    if ($mode -eq 'capture-space') {
      if ($free -lt ($floor * 1GB)) {
        Write-Output "C: has $freeGB GB free; free space to reach the runner floor of $floor GB"
        exit 14
      }
      exit 0
    }
    if ($free -lt ($floor * 1GB)) {
      $why = "refusing to start: drive $root has $freeGB GB free, below the min_free_gb=$floor floor"
      Log $why
      Report-RunnerFailure 'space' 14 $why
      exit 14
    }
    Log "drive $root has $freeGB GB free (min_free_gb floor $floor)"
  }
  elseif ($mode -eq 'hashwrite') {
    # The Board runs this right after copying the runner files to a PC tools folder; hashcheck then guards the copies.
    $tools = $args[1]; $hashf = $args[2]
    $names = Runner-HashFiles
    $lines = @()
    foreach ($n in $names) {
      $p = Join-Path $tools $n
      if (-not (Test-Path -LiteralPath $p)) { throw "hashwrite: $p is missing" }
      $lines += ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() + "  $n")
    }
    Put $hashf (($lines -join "`n") + "`n")
    Write-Host "hashes written to $hashf ($($names.Count) files)"
  }
  elseif ($mode -eq 'hashcheck') {
    # Without strict, older Workhorse launches still warn. Codex requires the complete lane manifest.
    $script:out = $args[1]; $tools = $args[2]; $hashf = $args[3]
    if ($test -and $env:PC_TEST_HASHES) { $hashf = $env:PC_TEST_HASHES }
    # Issue 1194 (Artoo on PR 1254): strict fails closed. A missing or empty manifest, or one that leaves out a guarded
    # file, stops the job as surely as a changed file.
    $strictRunner = $args[4] -eq 'strict-runner'
    $strict = $strictRunner -or $args[4] -eq 'strict'
    function Stop-Strict($why) {
      Log "STOPPED: $why"
      if (Test-Path -LiteralPath (Join-Path $script:out 'status.json')) { Report-RunnerFailure 'hashcheck' 14 "STOPPED: $why" }
      exit 14
    }
    if ($strict -and -not (Test-Path -LiteralPath $hashf)) { Stop-Strict "no hashes file at $hashf" }
    if (-not (Test-Path -LiteralPath $hashf)) {
      Log "WARNING: no Board hashes file at $hashf; the running runner copies are not checked"
      exit 0
    }
    $want = @{}
    foreach ($l in [IO.File]::ReadAllLines($hashf)) {
      $m = [regex]::Match($l, '^([0-9a-fA-F]{64})\s+(\S+)\s*$')
      if ($strictRunner -and (-not $m.Success -or $m.Groups[2].Value -notmatch '\A[A-Za-z0-9_.-]+\z' -or
          $want.ContainsKey($m.Groups[2].Value))) { Stop-Strict "invalid or duplicate entry in $hashf" }
      if ($m.Success) { $want[$m.Groups[2].Value] = $m.Groups[1].Value.ToLower() }
    }
    if ($strict) {
      $required = @('tmo.bat', 'run_timeout.ps1', 'gpu_slots.js')
      if ($strictRunner) { $required = Runner-HashFiles }
      elseif (Test-Path -LiteralPath (Join-Path $tools 'job_wrap.bat')) { $required += 'job_wrap.bat' }
      if (-not $strictRunner -and (Test-Path -LiteralPath (Join-Path $tools 'facts.json'))) { $required += 'facts.json' }
      $absent = @($required | Where-Object { -not $want.ContainsKey($_) })
      if ($absent.Count) { Stop-Strict "the hashes file $hashf leaves out: $($absent -join ', ')" }
    }
    if ($want.Count -eq 0) { Log "WARNING: the Board hashes file $hashf has no entries; the running runner copies are not checked"; exit 0 }
    $bad = @()
    foreach ($n in ($want.Keys | Sort-Object)) {
      $p = Join-Path $tools $n
      if (-not (Test-Path -LiteralPath $p)) { $bad += "$n (missing)"; continue }
      if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() -ne $want[$n]) { $bad += $n }
    }
    if ($bad.Count) { Log "WARNING: these runner files differ from the Board-copied hashes: $($bad -join ', ')" }
    else { Log "runner files match the Board hashes ($($want.Count) checked)" }
    if ($strictRunner -and $bad.Count) { Stop-Strict "lane runner files differ from $($hashf): $($bad -join ', ')" }
    # Issue 1194: a job must not run a watchdog or slot reader other than the one the hashes name.
    $guarded = @('tmo.bat', 'run_timeout.ps1', 'gpu_slots.js', 'job_wrap.bat', 'facts.json')
    $stop = @($bad | Where-Object { $guarded -contains ($_ -replace ' \(missing\)$', '') })
    if ($args[4] -eq 'strict' -and $stop.Count) {
      $why = "STOPPED: the watchdog or slot files differ from $($hashf): $($stop -join ', ')"
      Log $why
      if (Test-Path -LiteralPath (Join-Path $script:out 'status.json')) { Report-RunnerFailure 'hashcheck' 14 $why }
      exit 14
    }
  }
  elseif ($mode -eq 'preflight-tools') {
    # Issue 1194: jobs found a missing ffmpeg or Pillow only after an hour on the GPU. Each tool: an explicit setting
    # first, then the PC's usual place. Nothing is installed or changed.
    $script:out = $args[1]
    $vt = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
    $null = [IO.Directory]::CreateDirectory($script:out)
    $report = Join-Path $script:out 'preflight.txt'
    $lines = @("tool preflight $([DateTime]::UtcNow.ToString('s'))Z")
    $sets = @()
    $missing = @()
    function Find-Exe($candidates, $command) {
      foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Get-Item -LiteralPath $c).FullName } }
      if ($command) {
        $found = Get-Command -Name $command -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.Source }
      }
      return ''
    }
    # Issue 1352: stop a probe that missed its deadline, and every process it started. A wrapper that exits but leaves a
    # child holding stdout open has no live parent to follow, so the children are found by their parent PID and start
    # time (a child is never older than its parent). Cleanup is bounded: 5 s at most, then the probe is given up on.
    function Stop-ProbeTree($proc, $rootStart) {
      $kill = @{}
      $windows = [Environment]::OSVersion.Platform -eq 'Win32NT'
      $swept = $false
      if ($windows -and $rootStart) {
        try {
          $table = @(Get-CimInstance -ClassName Win32_Process -ErrorAction Stop | ForEach-Object {
            New-Object PSObject -Property @{ id = [int]$_.ProcessId; parent = [int]$_.ParentProcessId; born = $_.CreationDate } })
          $swept = $true
          $born = @{}
          $born[$proc.Id] = $rootStart
          $queue = New-Object 'System.Collections.Generic.Queue[int]'
          $queue.Enqueue($proc.Id)
          while ($queue.Count) {
            $parentId = $queue.Dequeue()
            foreach ($row in $table) {
              if ($row.parent -ne $parentId -or $born.ContainsKey($row.id) -or -not $row.born) { continue }
              if ($row.born -lt $born[$parentId].AddSeconds(-1)) { continue }
              $born[$row.id] = $row.born
              $queue.Enqueue($row.id)
            }
          }
          foreach ($id in $born.Keys) { $kill[[int]$id] = $true }
        } catch { }
      }
      $kill[[int]$proc.Id] = $true
      $victims = @()
      foreach ($id in $kill.Keys) {
        try { $v = [System.Diagnostics.Process]::GetProcessById($id); $null = $v.Handle; $victims += $v } catch { }
      }
      if ($windows -and -not $swept) {
        # No process table: taskkill can still walk the tree while the wrapper is alive.
        try { $null = & taskkill.exe /PID $proc.Id /T /F 2>&1 } catch { }
      }
      foreach ($v in $victims) { try { $v.Kill() } catch { } }
      $stop = [DateTime]::UtcNow.AddSeconds(5)
      foreach ($v in $victims) {
        $left = [int][Math]::Max(0, ($stop - [DateTime]::UtcNow).TotalMilliseconds)
        try { $null = $v.WaitForExit($left) } catch { }
        try { $v.Dispose() } catch { }
      }
    }
    # Issue 1352: run one probe under ONE 20 s deadline that covers the process exit and both pipe reads. ok = it exited 0
    # inside the deadline with its pipes closed. A probe that misses the deadline (a hung tool, or a wrapper that exits
    # but leaves a child holding stdout) has its process tree stopped and counts as not ok (timedOut), so the caller
    # moves to the next candidate. utf8Out: a Python probe, asked for UTF-8 so a path with accents arrives intact.
    function Invoke-Probe($exe, $argText, $utf8Out) {
      $r = New-Object PSObject -Property @{ ok = $false; out = ''; timedOut = $false }
      $capMs = 20000
      if ($test -and $env:PC_TEST_PROBE_MS -match '^[0-9]+$') { $capMs = [int]$env:PC_TEST_PROBE_MS }
      $clock = [System.Diagnostics.Stopwatch]::StartNew()
      $ea = $ErrorActionPreference
      $proc = $null
      $rootStart = $null
      $finished = $false
      try {
        $ErrorActionPreference = 'Continue'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $argText
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        if ($utf8Out) {
          $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
          $psi.EnvironmentVariables['PYTHONUTF8'] = '1'
          $psi.EnvironmentVariables['PYTHONIOENCODING'] = 'utf-8'
        }
        $proc = [System.Diagnostics.Process]::Start($psi)
        try { $rootStart = $proc.StartTime } catch { }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $left = [int][Math]::Max(0, $capMs - $clock.ElapsedMilliseconds)
        $finished = $proc.WaitForExit($left)
        if ($finished) {
          $left = [int][Math]::Max(0, $capMs - $clock.ElapsedMilliseconds)
          $finished = [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($outTask, $errTask), $left)
        }
        if ($finished -and $clock.ElapsedMilliseconds -lt $capMs) {
          $r.out = [string]$outTask.Result
          $r.ok = ($proc.ExitCode -eq 0)
        } else {
          $r.timedOut = $true
          Stop-ProbeTree $proc $rootStart
        }
      } catch { } finally {
        $ErrorActionPreference = $ea
        if ($proc) { try { $proc.Dispose() } catch { } }
      }
      return $r
    }
    function Test-FfmpegVersion($probe) {
      # A wrapper can fail to start its child and still exit 0. Require ffmpeg's actual version response.
      return $probe.ok -and $probe.out -match '(?im)^\s*ffmpeg version\s+\S'
    }
    # Issue 1352: the Pythons a tool may live in, first hit first: PIL_PYTHON, ComfyUI's portable Python, the Python
    # Launcher's list (py -0p, newest first), then python on PATH. The Windows Store stub under WindowsApps is skipped.
    $script:pyList = $null
    function Get-PythonCandidates {
      if ($null -ne $script:pyList) { return $script:pyList }
      $list = @()
      $seen = @{}
      $raw = @()
      $raw += , @($env:PIL_PYTHON, 'PIL_PYTHON')
      $raw += , @((Join-Path $env:USERPROFILE 'Downloads\ComfyUI_windows_portable\python_embeded\python.exe'), 'ComfyUI portable Python')
      $launcher = Get-Command -Name 'py' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($launcher) {
        $listing = Invoke-Probe $launcher.Source '-0p'
        $found = @()
        foreach ($line in @(([string]$listing.out) -split "[\r\n]+")) {
          $m = [regex]::Match($line, '^\s*-(?:V:|)(\S+)\s+\*?\s*(\S.*?)\s*$')
          if (-not $m.Success) { continue }
          $ver = [version]'0.0'
          $vm = [regex]::Match($m.Groups[1].Value, '(\d+\.\d+)')
          if ($vm.Success) { $ver = [version]$vm.Groups[1].Value }
          $found += New-Object PSObject -Property @{ ver = $ver; path = $m.Groups[2].Value; order = $found.Count }
        }
        foreach ($f in @($found | Sort-Object -Property @{ Expression = { $_.ver }; Descending = $true }, @{ Expression = { $_.order }; Descending = $false })) {
          $raw += , @($f.path, 'py launcher')
        }
      }
      foreach ($cmd in @(Get-Command -Name 'python' -All -CommandType Application -ErrorAction SilentlyContinue)) {
        $raw += , @($cmd.Source, 'python on PATH')
      }
      foreach ($pair in $raw) {
        $py = $pair[0]
        if (-not $py -or -not (Test-Path -LiteralPath $py -PathType Leaf)) { continue }
        $full = (Get-Item -LiteralPath $py).FullName
        if ($full -match '[\\/]Microsoft[\\/]WindowsApps[\\/]') { continue }
        if ($seen.ContainsKey($full.ToLowerInvariant())) { continue }
        $seen[$full.ToLowerInvariant()] = $true
        $list += New-Object PSObject -Property @{ path = $full; source = $pair[1] }
      }
      $script:pyList = $list
      return $script:pyList
    }
    foreach ($tool in @(([string]$args[2]) -split '[\s,;]+' | Where-Object { $_ })) {
      $name = $tool.ToLowerInvariant()
      $path = ''
      $source = ''
      switch ($name) {
        'godot' {
          $listed = ''
          $pathFile = Join-Path $vt 'godot_path.txt'
          if (Test-Path -LiteralPath $pathFile) { $listed = ([IO.File]::ReadAllLines($pathFile) | Select-Object -First 1).Trim() }
          $path = Find-Exe @($env:GODOT_EXE, $listed, (Join-Path $vt 'godot\Godot_v4.7.2-stable_win64_console.exe')) ''
        }
        'blender' { $path = Find-Exe @($env:BLENDER_EXE, (Join-Path $vt 'blender\blender-4.5.14-windows-x64\blender.exe')) '' }
        'ffmpeg' {
          # Issue 1352: first hit wins; "-version" must exit 0 and return an ffmpeg version. Settings and the PC's usual
          # place first, then PATH, then imageio_ffmpeg's own answer from each candidate Python, then its binaries folder.
          $tries = @()
          $tries += , @($env:FFMPEG, 'FFMPEG')
          $tries += , @($env:FFMPEG_EXE, 'FFMPEG_EXE')
          $tries += , @((Join-Path $vt 'ffmpeg\bin\ffmpeg.exe'), 'voidsworn_test\ffmpeg\bin')
          foreach ($cmd in @(Get-Command -Name 'ffmpeg' -All -CommandType Application -ErrorAction SilentlyContinue)) { $tries += , @($cmd.Source, 'PATH') }
          . (Join-Path $PSScriptRoot 'capture_preflight.ps1') -Library
          $tries += , @((Find-WinGetFfmpeg), 'WinGet')
          foreach ($pair in $tries) {
            if (-not $pair[0] -or -not (Test-Path -LiteralPath $pair[0] -PathType Leaf)) { continue }
            $full = (Get-Item -LiteralPath $pair[0]).FullName
            $try = Invoke-Probe $full '-version'
            if (Test-FfmpegVersion $try) { $path = $full; $source = $pair[1]; break }
            if ($try.timedOut) { $lines += "skipped ffmpeg: $full (-version timed out)" } else { $lines += "skipped ffmpeg: $full (-version did not return an ffmpeg version)" }
          }
          if (-not $path) {
            foreach ($py in @(Get-PythonCandidates)) {
              $ask = Invoke-Probe $py.path '-c "import imageio_ffmpeg,sys; print(imageio_ffmpeg.get_ffmpeg_exe())"' $true
              if ($ask.timedOut) { $lines += "skipped imageio_ffmpeg question: $($py.path) (timed out)" }
              if (-not $ask.ok) { continue }
              $answer = ''
              foreach ($l in @(([string]$ask.out) -split "[\r\n]+")) { if ($l.Trim()) { $answer = $l.Trim() } }
              if (-not $answer -or -not (Test-Path -LiteralPath $answer -PathType Leaf)) { continue }
              $full = (Get-Item -LiteralPath $answer).FullName
              $try = Invoke-Probe $full '-version'
              if (Test-FfmpegVersion $try) { $path = $full; $source = "imageio_ffmpeg via $($py.path)"; break }
              if ($try.timedOut) { $lines += "skipped ffmpeg: $full (-version timed out)" } else { $lines += "skipped ffmpeg: $full (-version did not return an ffmpeg version)" }
            }
          }
          if (-not $path) {
            $seenBins = @{}
            foreach ($py in @(Get-PythonCandidates)) {
              $dir = Split-Path -Parent $py.path
              foreach ($root in @((Join-Path $dir 'Lib\site-packages'), (Join-Path (Split-Path -Parent $dir) 'Lib\site-packages'))) {
                $binDir = Join-Path $root 'imageio_ffmpeg\binaries'
                if ($seenBins.ContainsKey($binDir.ToLowerInvariant()) -or -not (Test-Path -LiteralPath $binDir -PathType Container)) { continue }
                $seenBins[$binDir.ToLowerInvariant()] = $true
                foreach ($file in @(Get-ChildItem -LiteralPath $binDir -Filter 'ffmpeg*.exe' -File -ErrorAction SilentlyContinue | Sort-Object -Property Name -Descending)) {
                  $try = Invoke-Probe $file.FullName '-version'
                  if (Test-FfmpegVersion $try) { $path = $file.FullName; $source = "imageio_ffmpeg binaries via $($py.path)"; break }
                  if ($try.timedOut) { $lines += "skipped ffmpeg: $($file.FullName) (-version timed out)" } else { $lines += "skipped ffmpeg: $($file.FullName) (-version did not return an ffmpeg version)" }
                }
                if ($path) { break }
              }
              if ($path) { break }
            }
          }
        }
        'node' { $path = Find-Exe @($env:NODE_EXE, (Join-Path $vt 'node\node.exe')) 'node' }
        'pil' {
          # Python with Pillow. Issue 1352: PIL_PYTHON, ComfyUI's portable Python, the Python Launcher's list, python on
          # PATH. A candidate counts only if "-c import PIL" exits 0 (each probe capped at 20 s).
          foreach ($py in @(Get-PythonCandidates)) {
            $try = Invoke-Probe $py.path '-c "import PIL"'
            if ($try.ok) { $path = $py.path; $source = $py.source; break }
            if ($try.timedOut) { $lines += "skipped pil: $($py.path) (import PIL timed out)" }
          }
        }
        default { $lines += "MISSING ${name}: unknown tool name (known: godot, blender, ffmpeg, node, pil)"; $missing += $name; continue }
      }
      if ($path) {
        if ($source) { $lines += "found ${name}: $path ($source)" } else { $lines += "found ${name}: $path" }
        $sets += ('set "JW_' + $name.ToUpperInvariant() + '=' + $path + '"')
      } elseif ($name -ne $null -and $missing -notcontains $name) {
        $lines += "MISSING ${name}: set " + @{ godot = 'GODOT_EXE'; blender = 'BLENDER_EXE'; ffmpeg = 'FFMPEG_EXE'; node = 'NODE_EXE'; pil = 'PIL_PYTHON' }[$name] + ' or install it'
        $missing += $name
      }
    }
    if ($missing.Count) { $lines += "STOPPED: missing tools: $($missing -join ', ')" } else { $lines += 'all tools found' }
    [IO.File]::WriteAllText($report, (($lines -join "`r`n") + "`r`n"), $utf8)
    # Issue 1352 (Astra, PR 1806): the paths reach the job unchanged. A path with accents or other non-ASCII characters
    # is written as UTF-8 (no BOM) between two chcp lines, so cmd reads the set lines as UTF-8 and the console code page
    # is put back after; a plain ASCII path file is exactly what it was. A percent sign is doubled so cmd keeps it.
    $cmdLines = @('@echo off')
    $wide = @($sets | Where-Object { $_ -match '[^ -~]' }).Count -gt 0
    if ($wide) {
      $cmdLines += 'for /f "tokens=2 delims=:" %%a in (''chcp'') do set "JW_CP=%%a"'
      $cmdLines += 'chcp 65001 >nul'
    }
    foreach ($set in $sets) { $cmdLines += $set.Replace('%', '%%') }
    if ($wide) {
      $cmdLines += 'if defined JW_CP chcp %JW_CP% >nul'
      $cmdLines += 'set "JW_CP="'
    }
    [IO.File]::WriteAllText((Join-Path $script:out 'tools.cmd'), (($cmdLines -join "`r`n") + "`r`n"), $utf8)
    foreach ($l in $lines) { Write-Host $l }
    if ($missing.Count) { exit 2 }
    exit 0
  }
  elseif ($mode -eq 'model') {
    # Issue 722 (audit 706 finding 6): stamp what will actually run. The bat passes the resolved id and the arm's
    # built-in default, so a same-provider override (the gap the provider guard cannot see) warns here.
    $script:out = $args[1]; $resolved = $args[2]; $default = $args[3]
    $p = Join-Path $script:out 'status.json'
    $s = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
    $s | Add-Member -NotePropertyName model -NotePropertyValue $resolved -Force
    $tmp = "$p.$([guid]::NewGuid().ToString('N')).tmp"
    Put $tmp ($s | ConvertTo-Json)
    [IO.File]::Replace($tmp, $p, "$tmp.previous")
    Log "model: $resolved"
    if ($resolved -ne $default) { Log "WARNING: resolved model $resolved differs from the arm default $default" }
  }
  elseif ($mode -eq 'effort') {
    # Ryan, Nov 17 2026: the reasoning effort is the same on every model; stamp it beside the model so each run shows it.
    $script:out = $args[1]; $effort = $args[2]
    $p = Join-Path $script:out 'status.json'
    $s = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json
    $s | Add-Member -NotePropertyName effort -NotePropertyValue $effort -Force
    $tmp = "$p.$([guid]::NewGuid().ToString('N')).tmp"
    Put $tmp ($s | ConvertTo-Json)
    [IO.File]::Replace($tmp, $p, "$tmp.previous")
    Log "effort: $effort"
  }
  elseif ($mode -eq 'finish') {
    $script:out = $args[1]; $code = $args[2]; $partial = $args[3]; $push = $args[4]; $checks = $args[5]
    $old = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
    if ($args[6]) {
      try { Restore-DeliverySparseProfile $args[6] $old.run }
      catch { Log "sparse checkout restore failed: $($_.Exception.Message)" }
    }
    $status = 'failed'; $reason = "runner exit $code"
    $confirmedPush = ''
    $reviewComment = ''; $finishExit = 0
    $kind = if ($old.failure_kind) { $old.failure_kind } else { 'runner_error' }
    $checkpoint = ''; $draftPr = $null
    if ($old.status -eq 'failed' -and $old.reason) { $reason = $old.reason }
    if ($old.status -eq 'failed' -and $reason -eq $mergeFailure) {
      # Even if the agent timed out or hit a usage limit, an unfinished merge is a failed run, not a checkpoint.
      Put (Join-Path $out 'partial.txt') ''
    }
    elseif ($test -and $args[7] -eq 'fixture-complete') {
      $status = 'fixture_complete'; $reason = 'fixture stopped before commit or push'
    }
    elseif ($args[7] -eq 'review-edits' -or ($code -eq '0' -and -not $partial -and $args[7] -eq 'review-only')) {
      $reviewEdits = $args[7] -eq 'review-edits'
      if ($reviewEdits) {
        $reason = $reviewEditsFailure
        Put (Join-Path $out 'partial.txt') ''
      }
      try {
        $reviewComment = Confirm-ReviewComment $old
        if (-not $reviewEdits) { $status = 'review_delivered'; $reason = Public-RunnerText $status }
        Log "review confirmed: $reviewComment"
      } catch {
        if (-not $reviewEdits) { $reason = 'PR comment delivery not verified'; $code = '15'; $finishExit = 14; $kind = 'unverified' }
        Log "PR comment delivery not verified: $($_.Exception.Message)"
      }
    }
    elseif ($code -eq '0' -and -not $partial) {
      $commit = Read (Join-Path $out 'run_commit.txt')
      $confirmed = Read (Join-Path $out 'confirmed_commit.txt')
      if ($push -eq 'real' -and $commit -match '^[0-9a-f]{40,64}$' -and $confirmed -eq $commit) {
        $confirmedPush = $confirmed
        if ($checks -eq '1') {
          $status = 'checked_push'
          $reason = if ((Read (Join-Path $out 'smoke_exit.txt')) -eq '2') {
            'non-partial push confirmed with a local smoke timeout warning'
          } else { 'non-partial push confirmed and runner checks passed' }
        }
        else { $reason = 'non-partial push confirmed but local checks did not pass' }
      }
      else { $reason = 'no confirmed real push; chain stays stopped' }
      if ($status -eq 'failed') { $kind = 'unverified'; $code = '17'; $finishExit = 17 }
    }
    elseif ($partial) {
      $status = 'partial'; $reason = $partial
      if ($code -eq '9' -and $partial -eq 'usage limit' -and $push -eq 'real') {
        $commit = Read (Join-Path $out 'run_commit.txt')
        $confirmed = Read (Join-Path $out 'confirmed_commit.txt')
        if ($old.branch -cmatch '\Acodex/issue-[1-9][0-9]*\z' -and $commit -match '^[0-9a-f]{40,64}$' -and $confirmed -eq $commit) {
          $confirmedPush = $confirmed
          $checkpoint = "$($old.branch)-partial"
          try { $draftPr = Usage-Draft $checkpoint $confirmed; Log "unfinished checkpoint saved in draft PR #$draftPr" }
          catch { Log "WARNING: checkpoint push confirmed, draft PR not verified: $($_.Exception.Message)" }
        }
      }
    }
    elseif ($code -eq '7') { $status = 'no_changes'; $reason = 'no changes pushed' }
    if ($status -eq 'partial' -and $reason -eq 'usage limit') { $kind = 'usage_limit' }
    elseif ($args[7] -eq 'gpu-admission' -and $kind -eq 'runner_error' -and $reason -ne $mergeFailure) {
      # Codex has already saved any work. Only an explicit GPU stop with a valid receipt can retry.
      $gpuKind = Get-GpuFailureKind $old
      if ($gpuKind) { $status = 'failed'; $kind = $gpuKind; $reason = "$gpuKind; GPU command not started" }
    }
    if ($status -notin @('failed','partial')) { $kind = '' }
    $alreadyReported = $old.status -eq 'failed' -and $old.failure_detail
    $failure = if (-not $alreadyReported -and $status -in @('failed','partial','unverified')) { Finished-RunFailure $status $partial $code $old.branch }
    State $status $reason $confirmedPush $checkpoint $draftPr $(if ($alreadyReported) { $old.failure_detail } else { $failure.detail }) $reviewComment $kind
    Log "runner status: $status ($reason)"
    if ($failure) { Log $failure.detail }
    # State is authoritative. Release the claim before cleanup, which can scan several large checkouts.
    $s = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
    # Preflight can record and announce a failure before the batch reaches finish. Do not replace that comment
    # or send a previously serialized log string back to GitHub. Still try to release an owned label.
    End-Announcement $s $code $failure.diagnostic -KeepComment:$alreadyReported
    if ($push -eq 'real') {
      try {
        if (Cleanup-Paused) { Log 'run cleanup skipped during the PC pause' }
        else {
          Complete-RunScratch $old.scratch ($status -notin @('checked_push','no_changes','review_delivered'))
          if ($args[6]) {
            $repo = [IO.Path]::GetFullPath($args[6])
            $board = Split-Path -Parent $repo
            $lane = Split-Path -Leaf $board
            if ($test -or ((Split-Path -Leaf $repo) -eq 'repo' -and $lane -match '\Aboard(?:_[b-l])?\z' -and
                (Split-Path -Parent $board) -eq (Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'))) {
              Remove-OlderKeptRepos $board (Repo-Mirror $lane) -ownLane
            }
          }
        }
      } catch { Log "run cleanup stopped: $($_.Exception.Message)" }
    }
    exit $finishExit
  }
  else { throw "unknown runner step $mode" }
} catch {
  $why = $_.Exception.Message
  if ($_.Exception.Data['failure_kind'] -eq 'mirror_lock_timeout') { $failureKind = 'mirror_lock_timeout'; $failureCode = 128 }
  if ($mode -eq 'agent-stop') { Log $why; exit 14 }
  if ($mode -eq 'agent-run' -and $guard -and $args[2] -eq 'codex_issue.bat') {
    $current = try { Read-AgentPhaseState $out } catch { $null }
    if ($current -and ($current.run -cne $guard.run -or $current.status -ne 'running')) {
      Log "agent phase did not finish normally: $why"
      exit 14
    }
  }
  if ($mode -eq 'checks-scratch') {
    Write-Output "checks not started: TEMP scratch is not usable ($why)"
    exit 14
  }
  if ($mode -eq 'checks-run' -and $args[3] -eq 'manual') {
    if ($script:out) { Log $why } else { Write-Output $why }
    exit 14
  }
  if ($mode -eq 'checks-run' -and $script:out) { Write-SmokeResult 1 }
  if ($mode -eq 'capture-space') {
    Write-Output 'cannot check C: free space; check the drive and work217\runner_settings.txt'
    exit 14
  }
  if ($script:out) {
    Log $why
    # Slot recording runs after confirmation and is best effort. Leave the push verdict to finish.
    if ($mode -ne 'slot-codex-published' -and (Test-Path (Join-Path $out 'status.json'))) {
      $failureLog = switch ($mode) {
        'preflight' { 'preflight_log.txt' }
        'checkout' { if ($why -like 'checkout rename still held*') { 'result.txt' } else { 'git_log.txt' } }
        { $_ -in @('base','fetch') } { 'git_log.txt' }
        default { 'result.txt' }
      }
      if ($null -eq $failureCode) { $failureCode = 14 }
      if (-not $failureKind) { $failureKind = 'runner_error' }
      Report-RunnerFailure $mode $failureCode $why $failureLog $failureKind
    }
  }
  else { Write-Host $why }
  if ($mode -in @('look-bench-checkout','look-bench-fresh') -and $failureKind -eq 'mirror_lock_timeout') { exit 128 }
  exit 14
} finally {
  Stop-RunnerTiming $runnerSpan
}
exit 0
