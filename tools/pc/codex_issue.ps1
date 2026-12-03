# Prepare one job-board issue for Codex (called by codex_issue.bat). PowerShell 5.1.
# Usage: codex_issue.ps1 run  <n> <repo folder>                holds the checkout lock around the batch run
# Set CODEX_QUEUE_RUN to the Board's numbered dispatch. Automatic retries keep that number.
# Usage: codex_issue.ps1 prep <n> <repo folder> <out folder>   writes CODEX_TASK.md, effort.txt, title.txt
#        codex_issue.ps1 msg  <n> <repo folder> <out folder>   writes commit.txt from title.txt and Codex's last message
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Get-CodexToolFiles([string]$Directory) {
  foreach ($file in Get-ChildItem -LiteralPath $Directory -Force) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked tools path: $($file.FullName)" }
    if ($file.PSIsContainer) { Get-CodexToolFiles $file.FullName } else { $file }
  }
}
function Assert-CodexToolsVersion([string]$Tools) {
  $stamp = Join-Path $Tools 'tools_version.json'
  $item = Get-Item -LiteralPath $stamp -Force -ErrorAction SilentlyContinue
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'missing or invalid tools_version.json'
  }
  try { $record = [IO.File]::ReadAllText($stamp) | ConvertFrom-Json }
  catch { throw "invalid tools_version.json: $($_.Exception.Message)" }
  if ($record.version -cnotmatch '\A[0-9a-f]{12}\z' -or $record.files -isnot [pscustomobject] -or -not $record.runnerHashes) {
    throw 'invalid tools_version.json (expected a tools_live version and file hashes)'
  }
  $expected = @{}
  foreach ($entry in $record.files.PSObject.Properties) {
    if ($entry.Value -notmatch '\A[0-9a-f]{64}\z') { throw "invalid hash in tools_version.json for $($entry.Name)" }
    $expected[$entry.Name] = $entry.Value
  }
  if (-not $expected.Count) { throw 'tools_version.json has no file hashes' }

  $bad = @(foreach ($file in Get-CodexToolFiles $Tools) {
    $relative = $file.FullName.Substring($Tools.Length + 1)
    if ($relative -eq 'tools_version.json') { continue }
    if (-not $expected.ContainsKey($relative)) { "$relative (unexpected)"; continue }
    if ((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -ne $expected[$relative]) { "$relative (changed)" }
    $expected.Remove($relative)
  })
  foreach ($name in $expected.Keys) { $bad += "$name (missing)" }
  $legacy = Get-Item -LiteralPath (Join-Path (Split-Path -Parent $Tools) 'runner_hashes.txt') -Force -ErrorAction SilentlyContinue
  if ($legacy -isnot [IO.FileInfo] -or ($legacy.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
      [IO.File]::ReadAllText($legacy.FullName).Trim() -cne $record.runnerHashes) { $bad += '../runner_hashes.txt (missing or changed)' }
  if ($bad.Count) { throw "tools differ from tools_live/$($record.version): $(($bad | Sort-Object) -join ', ')" }
  return $record.version
}
function Request-CodexToolsRefresh([string]$PcRoot, [string]$Build) {
  # Hand off to the PC watcher, which runs the refresh from tools_live, never from the refused copy.
  if ($Build -cnotmatch '\Abuild_[b-m]\z') { throw 'refresh request must name a Codex lane' }
  $queue = Join-Path $PcRoot 'queue'
  $null = [IO.Directory]::CreateDirectory($queue)
  $name = "REFRESH_CODEX_$Build.bat"
  $request = Join-Path $queue $name
  $running = Join-Path $queue "running/$name"
  if ([IO.File]::Exists($request) -or [IO.File]::Exists($running)) { return }
  $batch = @(
    '@echo off',
    'setlocal EnableExtensions DisableDelayedExpansion',
    # An older watcher (watcher_1120) never sets PC_PREPARED_TOOLS_VERSION: fall back to tools_live\current.txt, the
    # same pointer the watcher refreshes, so the refresh still runs from tools_live and never from the refused copy.
    # PowerShell reads and validates the value as data; CMD only ever sees a checked 12-hex id.
    'set "TLV="',
    ('for /f "usebackq delims=" %%V in (`powershell.exe -NoProfile -Command "$v = $env:PC_PREPARED_TOOLS_VERSION; ' +
      'if (-not $v) { $p = Join-Path $env:USERPROFILE ''Downloads\voidsworn_test\tools_live\current.txt''; ' +
      'if (Test-Path -LiteralPath $p -PathType Leaf) { $v = ([IO.File]::ReadAllText($p)).Trim() } }; ' +
      'if ($v -cmatch ''\A[0-9a-f]{12}\z'') { $v } else { exit 2 }"`) do set "TLV=%%V"'),
    'if not defined TLV (echo invalid or missing tools_live version & exit /b 2)',
    'set "TL=%USERPROFILE%\Downloads\voidsworn_test\tools_live\%TLV%\pc"',
    ('call "%TL%\tmo.bat" 300 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TL%\lane_tools_refresh.ps1" -Build ' + $Build + ' -WithToolsLive -NoRotate'),
    'exit /b %ERRORLEVEL%'
  )
  $temp = "$request.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllText($temp, (($batch -join "`r`n") + "`r`n"))
    try { [IO.File]::Move($temp, $request) }
    catch [IO.IOException] { if (-not ([IO.File]::Exists($request) -or [IO.File]::Exists($running))) { throw } }
  } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Confirm-CodexLaneTools([string]$PcRoot, [string]$Build) {
  try { Assert-CodexToolsVersion (Split-Path -Parent $PSScriptRoot) }
  catch {
    $mismatch = $_
    try {
      Request-CodexToolsRefresh $PcRoot $Build
      Write-Host "queued tools refresh for $Build"
    } catch { Write-Host "could not queue tools refresh for ${Build}: $($_.Exception.Message)" }
    throw $mismatch
  }
}
function Open-CodexCheckoutGuard([string]$RepoPath) {
  # Child processes inherit the handle so it outlives this PowerShell while the batch still runs (PR 1250).
  try { [IO.File]::Open("$RepoPath.checkout.lock", 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable) }
  catch [IO.IOException] {
    if (($_.Exception.HResult -band 0xFFFF) -notin @(32, 33)) { throw }
    Write-Host "job refused: cannot take the Codex checkout lock (lane busy): $($_.Exception.Message); no agent started"
    exit 14
  }
}
function Get-CodexStartHold([string]$Lane, [string]$PcRoot) {
  $facts = Get-PcFacts
  $floor = [int]$facts.ramFloorGb
  if ($floor -lt 1) { throw 'facts.json has an invalid RAM floor' }
  $bytes = & node.exe -p "require('node:os').freemem()"
  if ($LASTEXITCODE -ne 0 -or "$bytes" -notmatch '^\d+$') { throw 'could not read free physical RAM' }
  if ([long]$bytes -lt ($floor * 1GB)) { return "only $('{0:N1}' -f ([long]$bytes / 1GB)) GB of RAM free (need $floor GB)" }
  if ($Lane -and $facts.lanes.waitForSolo.Contains($Lane)) {
    $claim = & node.exe (Join-Path $PSScriptRoot 'gpu_slots.js') solo-busy $PcRoot
    if ($LASTEXITCODE -ne 0 -or $claim -notin @('busy', 'clear')) { throw 'could not check the solo GPU claim' }
    if ($claim -eq 'busy') { return 'a solo GPU bench claim is active or waiting' }
  }
}
function Wait-CodexLaneStart([string]$Lane, [string]$PcRoot) {
  # A launch waiting here has no claim or job status yet, so pause_all cannot see it. Check the pause before
  # every guard read, including the one after each wait, so a pending launch never starts work during a PC pause (Artoo, PR 2402).
  $logged = $false
  $clock = [Diagnostics.Stopwatch]::StartNew()
  while ($true) {
    if (Cleanup-Paused $PcRoot) { throw 'the PC pause is active; no job claimed and no agent started' }
    $reason = Get-CodexStartHold $Lane $PcRoot
    if (-not $reason) { return }
    if ($clock.Elapsed.TotalHours -ge 8) { throw "lane start wait expired after 8 hours ($reason)" }
    if (-not $logged) {
      Write-Host "Codex lane ${Lane}: waiting to start, $reason. Checking every 60 seconds."
      $logged = $true
    }
    Wait-RunnerTiming $(if ($reason -like 'only *') { 'free RAM' } else { 'solo GPU guard' }) 60000
  }
}
function Assert-CodexGpuRefusal([string]$Lane, [string]$PcRoot) {
  if (-not $Lane -or -not (Get-PcFacts).lanes.codeOnly.Contains($Lane)) { return }
  $live = Join-Path $PcRoot 'tools_live'
  if (-not (Test-Path -LiteralPath $live)) { return }
  $pointer = Join-Path $live 'current.txt'
  $version = if (Test-Path -LiteralPath $pointer -PathType Leaf) { [IO.File]::ReadAllText($pointer).Trim() }
  if ($version -match '^[0-9a-f]{12}$') {
    $helper = Join-Path $live "$version/pc/gpu_slots.js"
    if (Test-Path -LiteralPath $helper -PathType Leaf) {
      $flag = & node.exe -p "require(process.argv[1]).codeOnlyLane(process.argv[2], '')" $helper $Lane
      if ($LASTEXITCODE -eq 0 -and $flag -ceq $Lane) { return }
    }
  }
  throw "tools_live does not refuse GPU work for lane $Lane. Refresh tools_live from main before starting this lane."
}
function Invoke-LockedRunnerWithRetry($start, $issue, $laneId, $root, $repo, [ref]$slotAttempt) {
  $jobDir = Join-Path $start.WorkingDirectory "issue-$issue"
  $statusPath = Join-Path $jobDir 'status.json'
  for ($tryNumber = 1; $tryNumber -le 3; $tryNumber++) {
    if ($tryNumber -gt 1 -and $env:PC_RUNNER_TEST -ne '1') { Wait-CodexLaneStart $laneId $root }
    $launch = [guid]::NewGuid().ToString('N')
    $start.EnvironmentVariables['PC_CODEX_LAUNCH_ID'] = $launch
    $start.EnvironmentVariables['PC_CODEX_ATTEMPT'] = [string]$tryNumber
    $number = if ($tryNumber -eq 1) { $env:CODEX_QUEUE_RUN } else { '' }
    $recover = {
      try {
        $record = Read $statusPath
        if (-not $record) { return }
        $state = $record | ConvertFrom-Json
        if ($state.launch_id -cne $launch -or $state.status -notin @('running','failed','partial')) { return }
        Complete-CodexFailedRun $repo $jobDir $state -Real:($env:PC_RUNNER_TEST -ne '1')
      } catch { Write-Host "failed-run recovery stopped; checkout kept: $($_.Exception.Message)" }
    }
    $result = Invoke-LockedRunner $start $issue -QueueRun $number -After $recover
    if (-not $result -or -not [IO.File]::Exists($statusPath)) { return $result }
    $status = (Read $statusPath) | ConvertFrom-Json
    if ($status.launch_id -cne $launch -or $status.status -ne 'failed' -or -not (Test-RetryKind $status.failure_kind)) { return $result }
    if ($status.github.claimed) { Write-Host 'automatic retry stopped: GitHub claim release was not confirmed'; return $result }
    if ($tryNumber -eq 3) { Write-Host "automatic retry limit reached: $($status.failure_kind)"; return $result }

    # Release this attempt's warm slot before the next admission wait. Each retry gets its own receipt.
    $previousSlot = $slotAttempt.Value
    if ($previousSlot) {
      if (Test-Path -LiteralPath (Join-Path $previousSlot 'slot.txt') -PathType Leaf) {
        & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotrelease $previousSlot |
          Tee-Object -FilePath (Join-Path $previousSlot 'release.txt') | Write-Host
      }
      $slotAttempt.Value = Join-Path $jobDir "slot-$([guid]::NewGuid().ToString('N'))"
      $start.EnvironmentVariables['CODEX_SLOT_ATTEMPT'] = $slotAttempt.Value
    }
    Write-Host "requeued Codex issue #$issue after $($status.failure_kind) (retry $tryNumber of 2)"
  }
}
$mode = $args[0]; $n = $args[1]; $repo = $args[2]; $out = $args[3]
if ($mode -eq 'recover') {
  # Dispatcher fallback when the wrapper itself crashed. Only a receipt from checkout can name the run.
  $repo = [IO.Path]::GetFullPath($n).TrimEnd('\','/')
  $laneRoot = Split-Path -Parent $repo
  $pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
  if ((Split-Path -Leaf $repo) -ne 'repo' -or (Split-Path -Leaf $laneRoot) -notmatch '\Aboard(?:_[b-l])?\z' -or
      (Split-Path -Parent $laneRoot) -ne $pcRoot) { throw 'recovery must name a Codex lane checkout' }
  . (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
  $laneLock = Open-HeldLock "$repo.checkout.lock"
  try {
    $branch = @(Git @('-C',$repo,'symbolic-ref','--short','HEAD'))[0]
    if ($gitExit -ne 0 -or $branch -cnotmatch '\Acodex/issue-([1-9][0-9]*)\z') { exit 0 }
    $issue = $Matches[1]
    $out = Join-Path $laneRoot "issue-$issue"
    $record = Read (Join-Path $out 'status.json')
    if (-not $record) { exit 0 }
    $state = $record | ConvertFrom-Json
    if ($state.branch -cne $branch -or $state.status -notin @('running','failed','partial')) { exit 0 }
    $issueLock = Open-HeldLock (Issue-LockPath $issue)
    $originalLockedIssue = $env:PC_RUNNER_LOCKED_ISSUE
    try {
      $env:PC_RUNNER_LOCKED_ISSUE = $issue
      Complete-CodexFailedRun $repo $out $state -Real
    } finally {
      $env:PC_RUNNER_LOCKED_ISSUE = $originalLockedIssue
      $issueLock.Dispose()
    }
  } finally { $laneLock.Dispose() }
  exit 0
}
if ($mode -eq 'run') {
  if ($n -notmatch '^[1-9][0-9]*$') { Write-Host 'invalid job issue number; no agent started'; exit 14 }
  $lock = $null
  $timingDir = $null
  $timingScope = if ($env:PC_RUNNER_TEST -eq '1' -or $env:CODEX_TEST_ROOT) { 'fixture' } else { 'live' }
  $attempt = $null
  $step = 'resolving the lane checkout'
  try {
    $repo = [IO.Path]::GetFullPath($repo).TrimEnd('\','/')
    $pcRoot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
    $laneRoot = [IO.Path]::GetDirectoryName($repo)
    if ($env:PC_RUNNER_TEST -ne '1') {
      $buildRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
      $build = (Split-Path -Leaf $buildRoot).ToLowerInvariant()
      if ((Split-Path -Parent $buildRoot) -ne $pcRoot -or $build -cnotmatch '\Abuild_[b-m]\z') {
        throw 'this runner is not in a Codex lane tools folder'
      }
      $offset = 'bcdefghijklm'.IndexOf($build[-1])
      $board = if ($offset -eq 0) { 'board' } else { 'board_' + 'abcdefghijkl'[$offset] }
      if ($repo -ne (Join-Path $pcRoot "$board/repo")) { throw "this runner belongs to the $board checkout" }
    }
    $step = 'preparing the lane checkout directory'
    $null = [IO.Directory]::CreateDirectory($laneRoot)
    # The refresh uses this same exclusive handle. Verify before loading anything from the lane.
    $step = 'opening the lane checkout guard'
    $lock = Open-CodexCheckoutGuard $repo
    if ($env:PC_RUNNER_TEST -ne '1') {
      $step = 'checking the lane tools version'
      $toolsVersion = Confirm-CodexLaneTools $pcRoot $build
    }
    $step = 'loading runner_common.ps1'
    . (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
    $step = 'starting runner timing'
    $env:PC_RUN_TIMING_FILE = ''
    $script:pendingRunnerTimings = [Collections.Generic.List[string]]::new()
    $jobSpan = Start-RunnerTiming 'job' 'job'
    $step = 'checking launch disk space'
    $diskProof = if ($env:PC_RUNNER_TEST -ne '1') {
      # The janitor needs the checkout guard during a low-space wait. Recheck before using the lane again.
      $lock.Dispose()
      $lock = $null
      $diskSpan = Start-RunnerTiming 'launch disk check'
      try { Wait-PcDiskBeforeCheckout $pcRoot (Join-Path $pcRoot 'work217/runner_settings.txt') }
      finally { Stop-RunnerTiming $diskSpan }
    }
    if (-not $lock) {
      $step = 'reopening the lane checkout guard'
      $lock = Open-CodexCheckoutGuard $repo
      $step = 'rechecking the lane tools after the disk check'
      if ((Confirm-CodexLaneTools $pcRoot $build) -ne $toolsVersion) { throw 'tools changed during startup; launch the job again' }
    }
    $step = 'leaving the checkout directory'
    Release-RunnerCheckoutDirectory $repo
    $step = 'preparing the batch runner'
    $resultDir = Join-Path ([IO.Path]::GetDirectoryName($repo)) "issue-$n"
    $timingDir = Open-JobTiming $resultDir
    $runner = Join-Path $PSScriptRoot 'codex_issue.bat'
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $env:COMSPEC
    $start.Arguments = '/d /s /c ""' + $runner + '" ' + $n + ' locked"'
    $start.WorkingDirectory = [IO.Path]::GetDirectoryName($repo)
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['CODEX_LOCKED_REPO'] = $args[2]
    $start.EnvironmentVariables['PC_RUN_TIMING_FILE'] = [string]$env:PC_RUN_TIMING_FILE
    $start.EnvironmentVariables['PC_PREPARED_DISK'] = [string]$diskProof
    $start.EnvironmentVariables.Remove('CODEX_SLOT_ATTEMPT')
    $start.EnvironmentVariables['PC_HANDOFF_SID'] = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # Wait under the lane lock, before any claim, checkout, model probe or agent starts.
    if ($env:PC_RUNNER_TEST -ne '1') {
      $step = 'waiting for lane admission'
      $lane = if ($env:CODEX_LANE) { $env:CODEX_LANE } elseif ($env:PC_GPU_LANE) { $env:PC_GPU_LANE } else { 'A' }
      Wait-CodexLaneStart $lane $pcRoot
      $step = 'checking the lane GPU guard'
      Assert-CodexGpuRefusal $lane $pcRoot
      if ($lane -in @('A','B')) {
        $attempt = Join-Path (Split-Path -Parent $repo) "issue-$n/slot-$([guid]::NewGuid().ToString('N'))"
        $start.EnvironmentVariables['CODEX_SLOT_ATTEMPT'] = $attempt
      }
    }
    $step = 'running codex_issue.bat'
    exit (Invoke-LockedRunnerWithRetry $start $n $lane $pcRoot $repo ([ref]$attempt))
  } catch {
    Write-Host "job stopped during ${step}: $($_.Exception.Message)"
    exit 14
  } finally {
    try {
      if ($attempt -and (Test-Path -LiteralPath (Join-Path $attempt 'slot.txt') -PathType Leaf)) {
        try {
          & (Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1') slotrelease $attempt |
            Tee-Object -FilePath (Join-Path $attempt 'release.txt')
        } catch { Write-Host "WARNING: GPU slot release failed: $($_.Exception.Message)" }
      }
      if ($timingDir) { Complete-JobTiming $timingDir $jobSpan $resultDir $timingScope }
    } finally { if ($lock) { $lock.Dispose() } }
  }
}
$utf8 = New-Object System.Text.UTF8Encoding($false)
# Issue 953: the intentional agent report can carry PC paths. A path to a file inside this job's checkout becomes a
# GitHub link on the delivery branch, so it opens on a phone; every other path under the user's home folder becomes
# %USERPROFILE%\..., so no PC folder name reaches a public pull request. Everything else is left exactly as written.
function Path-Pattern([string]$p) {
  if (-not $p) { return '' }
  # Either separator matches, whatever the host wrote: every joined separator is [\\/]+, and a leading
  # separator (a Unix absolute path) is part of the match so none is left in front of the replacement.
  $lead = ''
  if ($p -match '^[\\/]') { $lead = '[\\/]+' }
  $segs = @($p -split '[\\/]+' | Where-Object { $_ -ne '' })
  if (-not $segs.Count) { return '' }
  return $lead + (@($segs | ForEach-Object { [regex]::Escape($_) }) -join '[\\/]+')
}
function Profile-Root {
  if ($env:USERPROFILE) { return $env:USERPROFILE }
  if ($env:HOME) { return $env:HOME }
  return ''
}
function Rewrite-ReportPaths([string]$text, [string]$repo, [string]$branch, [string]$profileRoot) {
  if (-not $text) { return $text }
  $repoPat = Path-Pattern $repo
  if ($repoPat) {
    $tail = '([\\/][^\s\)\]\>"' + [char]39 + [char]96 + ',;]*)'
    $rx = New-Object System.Text.RegularExpressions.Regex ('(?i)' + $repoPat + $tail)
    $text = $rx.Replace($text, [System.Text.RegularExpressions.MatchEvaluator]{
      param($m)
      $rel = $m.Groups[1].Value -replace '\\', '/'
      $trail = ''
      $t2 = [regex]::Match($rel, '^(.*?)([.,;:]+)$')
      if ($t2.Success) { $rel = $t2.Groups[1].Value; $trail = $t2.Groups[2].Value }
      return 'https://github.com/rcbailey12/voidsworn/blob/' + $branch + $rel + $trail
    })
  }
  $homePat = Path-Pattern $profileRoot
  if ($homePat) {
    $homeTail = '([\\/][^\s\)\]\>"' + [char]39 + [char]96 + ',;]*)?'
    $hx = New-Object System.Text.RegularExpressions.Regex ('(?i)' + $homePat + $homeTail)
    $text = $hx.Replace($text, [System.Text.RegularExpressions.MatchEvaluator]{
      param($m)
      $rest = $m.Groups[1].Value
      if ($rest) { $rest = $rest.Substring(1) }
      $trail = ''
      $t2 = [regex]::Match($rest, '^(.*?)([.,;:]+)$')
      if ($t2.Success) { $rest = $t2.Groups[1].Value; $trail = $t2.Groups[2].Value }
      if ($rest) { return '%USERPROFILE%\' + $rest + $trail } else { return '%USERPROFILE%' + $trail }
    })
  }
  return $text
}

. (Join-Path $PSScriptRoot 'runner_common.ps1') timing-library
$helperSpan = if ($mode -in @('prep','msg')) { Start-RunnerTiming "codex-$mode" }
try {
if ($mode -eq 'prep') {
  . (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
  $i = Get-Content -LiteralPath (Join-Path $out 'validated_issue.json') -Raw | ConvertFrom-Json
  $state = Get-Content -LiteralPath (Join-Path $out 'status.json') -Raw | ConvertFrom-Json
  if ($i.number -ne $n -or $i.run -ne $state.run -or $state.instruction_run -ne $state.run -or $state.status -ne 'running') {
    throw 'job preparation refused: no validated current instruction for this run; no agent started'
  }
  $body = [string]$i.body
  $bodyFile = Join-Path $out 'issue_body.txt'
  [IO.File]::WriteAllText($bodyFile, $body, $utf8)
  & (Join-Path $PSScriptRoot 'runner_common.ps1') base $repo $out $bodyFile
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  $tierBrief = (& (Join-Path $PSScriptRoot 'runner_common.ps1') tier-brief $repo $out $bodyFile) -join "`n"
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
  $resume = ''; $rp = Join-Path $out 'resume.txt'
  if (Test-Path -LiteralPath $rp) { $resume = [IO.File]::ReadAllText($rp) }
  $effort = Get-CodexFixedEffort $body
  $gpuMaxJobs = (Get-PcFacts).gpu.maxJobs
  $godot = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe'
  $evidence = if ($i.review) { $i.review.rules } else { @"
- Keep scratch output (logs, temp checks) in %TEMP%, not in this folder.
- Save review pictures and their .provenance.json sidecars in $out\shots (create it). Link them as shots/<file> so the
  runner can copy them into docs/shots/issue-$n-codex and rewrite the links before publishing.
- Link pictures already in the checkout by repo-relative path, and keep every picture link relative.
"@ }
  $report = if ($i.review) { '- Finish with a short report naming the PR comment and the checks you ran.' } else { @"
- Finish with a short report: what you changed (files), the checks you ran and their result, anything you skipped and why.
  That report becomes the pull request description, so write it for a reviewer.
"@ }
  $task = @"
# Codex job: issue #$n, "$($i.title)"

You are Codex, working one job from the Voidsworn job board (github.com/rcbailey12/voidsworn/issues/$n).
This folder is a fresh checkout on the branch codex/issue-$($n): main, or the branch's earlier tip with main merged in when an earlier run pushed it (see below). Follow AGENTS.md and CLAUDE.md in this folder.
$resume

Rules:
- Do exactly what the job below asks. Change nothing else. Read the brief it names first.
$tierBrief
- Godot, if a check needs it: call tools\pc\tmo.bat <seconds> "$godot" --headless <arguments>.
- No em dashes in anything you write. Plain words.
- Do not push. Commit only a merge explicitly assigned in the Step one resume note above. The runner commits all other work after you finish.
- Never edit anything under .github/workflows (the PC token has no workflow scope, so the push is refused): if CI needs a change, say exactly what in your report.
- The runner handles Base and resume merges before you start unless Step one says otherwise. Do not run git merge except for the pinned follow-up merges named in that note. Report a missing base in your report.
- GPU work must use tools/pc/tmo.bat <seconds> <exe> [args]. Admission checks available RAM, VRAM and C: space.
  The ceiling is $gpuMaxJobs jobs in tools/pc/facts.json. Declare extra demand with PC_GPU_RAM_GB and PC_GPU_VRAM_GB.
  Legacy PC_GPU_WEIGHT multiplies the default VRAM need.
  frame-time scripts take solo automatically. For a new timing script set PC_GPU_MODE=solo before calling tmo.bat.
  gpu_go.txt must say GPU cleared. Code-only lanes are listed in tools/pc/facts.json. Never launch GPU executables directly.
$evidence
$report

## The job

$body
"@
  [IO.File]::WriteAllText((Join-Path $out 'effort.txt'), $effort, [Text.Encoding]::ASCII)
  [IO.File]::WriteAllText((Join-Path $out 'title.txt'), [string]$i.title, $utf8)
  $dl = ''; if ($body -match '(?im)^\s*Deliver to:\s*(.+?)\s*$') { $dl = $Matches[1] }
  [IO.File]::WriteAllText((Join-Path $out 'deliver_to.txt'), $dl, $utf8)
  [IO.File]::WriteAllText((Join-Path $repo 'CODEX_TASK.md'), $task, $utf8)
  Write-Host "issue #$n prepared, effort $effort"
} elseif ($mode -eq 'msg') {
  # Keep Codex's scratch folders out of the commit (it sometimes leaves .codex-* check output in the repo).
  $ErrorActionPreference = 'Continue'
  Push-Location $repo
  Get-ChildItem -Force -Directory -Filter '.codex*' | ForEach-Object { & 'C:\Program Files\Git\cmd\git.exe' rm -r -q --cached --ignore-unmatch -- $_.Name | Out-Null; Remove-Item -Recurse -Force $_.FullName }
  Pop-Location
  $ErrorActionPreference = 'Stop'
  $title = [IO.File]::ReadAllText((Join-Path $out 'title.txt'))
  $last = ''
  $lp = Join-Path $out 'last.md'
  if (Test-Path $lp) { $last = [IO.File]::ReadAllText($lp) }
  if ($last.Length -gt 6000) { $last = $last.Substring(0, 6000) + "`n(report cut at 6000 characters; full text on Ryan's PC in board\issue-$n\last.md)" }
  . (Join-Path $PSScriptRoot 'runner_common.ps1') publication-library
  $branch = "codex/issue-$n"
  $partial = ''
  foreach ($file in @('partial.txt','stop_reason.txt')) {
    $p = Join-Path $out $file
    if (Test-Path -LiteralPath $p) { $partial = [IO.File]::ReadAllText($p).Trim(); if ($partial) { break } }
  }
  $checks = if ($partial) { 'SKIP: runner checks (partial run)' } else { Public-RunnerText 'checks' '' '' $out }
  if ($partial -eq 'usage limit') { $branch += '-partial'; $last = 'partial: usage limit (unfinished checkpoint)' }
  elseif ($partial) { $branch += '-partial'; $last = 'Stop reason: ' + (Public-RunnerText 'partial' $partial) }
  $msg = "Codex (issue #$n): $title`n`n$last`n`nRunner checks:`n$checks`n`nRefs #$n`n"
  $msg = Rewrite-ReportPaths $msg $repo $branch (Profile-Root)
  [IO.File]::WriteAllText((Join-Path $out 'commit.txt'), $msg, $utf8)
} else { Write-Host 'usage: codex_issue.ps1 prep|msg <n> <repo> <out>'; exit 2 }
} finally { Stop-RunnerTiming $helperSpan }
