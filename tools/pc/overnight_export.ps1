# Issue 1663 (Ryan, Nov 22 2026, owner decision 4): build\export refreshes by itself overnight. The root watcher.bat runs
# this from its idle branch about every 10 minutes. It changes nothing unless every gate holds, and then it only drops one
# queue job (queue\OVERNIGHT_EXPORT_<sha12>.bat) that runs tools_live's jobs\overnight_export_job.bat; the queue runs it
# like any other job. Gates, each logged when it stops the run:
#   1. 1:00 to 5:00 AM Central time, one try per night (state in voidsworn_test\overnight_export\state.txt);
#   2. gpu_go.txt's first line says GPU cleared;
#   3. C: has at least 75 GB free (the job floor, Board Nov 22);
#   4. the PC is idle: no job waiting or running in queue or queue_b, no live GPU claim (gpu_slot_N, gpu_solo), and no
#      Voidsworn, Godot or Blender process (Ryan playing, or a job still closing);
#   5. main changed game files: the godot/ tree at origin/main (shared repo-mirror.git, fetched under its writers' lock)
#      differs from the last commit exported this way.
# A failed fetch removes only its own temporary packs. Test settings: PC_TEST_HELPER=1, PC_TEST_HELPER_VT, PC_TEST_SOURCE, PC_TEST_NOW (an ISO time),
# PC_TEST_PROCS (process names, comma separated), PC_TEST_FREE_GB.
# Artoo on PR 1733: the queued job can start long after this ran, so it asks again. -Check start (before its checkout)
# and -Check promote (g2_export, just before build\export is replaced) rerun the window, gpu_go and idle gates, leaving
# out the job's own OVERNIGHT_EXPORT_*.bat queue entry (and, at promotion, its own Godot and GPU claim, which the export
# and smoke steps use). Exit 0: go on; exit 3 with "skipped: <reason>": the job ends as skipped, not failed.
# Issue 4359: with -SkipTo <attempt folder>, a stop at the start is written there as SKIPPED, so a night that built
# nothing never reads as a pass. -Candidate <attempt folder> marks a passed job whose build was not promoted.
param([ValidateSet('', 'start', 'promote')][string]$Check = '', [string]$SkipTo = '', [string]$Candidate = '')
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
$ErrorActionPreference = 'Stop'
$test = [bool]$env:PC_TEST_HELPER
$unix = $PSVersionTable.Platform -eq 'Unix'
if ($test) { $vt = $env:PC_TEST_HELPER_VT } else { $vt = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' }
$vt = [IO.Path]::GetFullPath($vt).TrimEnd('\', '/')
$mirror = Join-Path $vt 'repo-mirror.git'
$source = 'https://github.com/rcbailey12/voidsworn'
if ($test) { $source = $env:PC_TEST_SOURCE }
$gitExe = 'git.exe'; if ($unix) { $gitExe = @(Get-Command git -CommandType Application)[0].Source }
$home1663 = Join-Path $vt 'overnight_export'
$stateFile = Join-Path $home1663 'state.txt'
function Say($t) { Write-Output ("[{0}] overnight export: {1}" -f (Get-Date).ToString('yyyy-MM-dd HH:mm'), $t) }
function Run-Git {
  Invoke-CheckedPCGit $gitExe $args
}

function Get-GateStop($mode) {
  # The first gate that does not hold, as text, or '' when all hold. $mode: '' (the decider), 'start' or 'promote'.
  $now = [DateTime]::UtcNow
  if ($test -and $env:PC_TEST_NOW) { $now = [DateTimeOffset]::Parse($env:PC_TEST_NOW).UtcDateTime }
  $zone = if ($unix) { 'America/Chicago' } else { 'Central Standard Time' }
  $script:central = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId($now, $zone)
  # 1. the night window (the decider also tries once a night, below)
  if ($central.Hour -lt 1 -or $central.Hour -ge 5) { return "outside the 1 to 5 AM Central window ($($central.ToString('HH:mm')))" }
  # 2. the Board's GPU switch
  $go = Join-Path $vt 'gpu_go.txt'
  $goLine = if (Test-Path -LiteralPath $go -PathType Leaf) { [IO.File]::ReadAllLines($go) | Select-Object -First 1 } else { '' }
  if ("$goLine" -notmatch '\AGPU cleared(\s*:.*)?\z') { return 'gpu_go.txt does not say GPU cleared' }
  # 3. disk (the export itself checks space before promotion)
  if ($mode -ne 'promote') {
    $freeGb = if ($test -and $env:PC_TEST_FREE_GB) { [double]$env:PC_TEST_FREE_GB } else { (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($vt))).AvailableFreeSpace / 1GB }
    if ($freeGb -lt 75) { return ("C: has {0:N0} GB free, under the 75 GB job floor" -f $freeGb) }
  }
  # 4. idle: no other job waiting or running, no GPU claim, no game, Godot or Blender
  foreach ($q in @('queue', 'queue_b')) {
    foreach ($sub in @('', 'running')) {
      $d = Join-Path (Join-Path $vt $q) $sub
      if (-not (Test-Path -LiteralPath $d -PathType Container)) { continue }
      $other = @(Get-ChildItem -LiteralPath $d -File -Filter '*.bat' -Force | Where-Object { -not $mode -or $_.Name -notmatch '\AOVERNIGHT_EXPORT_[0-9a-f]{12}\.bat\z' })
      if ($other.Count) { return "$q$(if ($sub) { '\' + $sub }) has a job" }
    }
  }
  if ($mode -ne 'promote') {
    foreach ($f in @(Get-ChildItem -LiteralPath $vt -File -Force | Where-Object { $_.Name -match '\A(gpu_slot_[1-9][0-9]*|gpu_solo)\z' })) {
      $claimed = $true
      try { $claimed = [bool]([IO.File]::ReadAllText($f.FullName).Trim()) } catch { $claimed = $true }
      if ($claimed) { return "a GPU claim is live ($($f.Name))" }
    }
  }
  $procs = if ($test) { @("$env:PC_TEST_PROCS".Split(',') | Where-Object { $_ }) } else { @(Get-Process | ForEach-Object { $_.ProcessName }) }
  $pattern = if ($mode -eq 'promote') { '\A(Voidsworn(\.console)?|blender.*)\z' } else { '\A(Voidsworn(\.console)?|Godot.*|godot.*|blender.*)\z' }
  $busy = @($procs | Where-Object { $_ -match $pattern })
  if ($busy.Count) { return "$($busy[0]) is running" }
  return ''
}

function Get-AttemptFolder($path) {
  # Only this job's own attempts: voidsworn_test\opus1663night\out_<stamp>_<n>, with no link on the way.
  $full = [IO.Path]::GetFullPath($path)
  $jobHome = Join-Path $vt 'opus1663night'
  if ((Split-Path -Leaf $full) -cnotmatch '\Aout_[0-9]{8}_[0-9]{6}_[0-9]+\z' -or (Split-Path -Parent $full) -ine $jobHome) {
    throw "not an overnight export attempt: $path"
  }
  foreach ($dir in $jobHome, $full) {
    $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
    if ($item -and ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) { throw "not a plain folder: $dir" }
  }
  return $full
}
function Write-SkipReceipt($path, $why) {
  $attempt = Get-AttemptFolder $path
  if ([IO.Directory]::Exists($attempt)) { throw "attempt folder already exists: $attempt" }
  $null = [IO.Directory]::CreateDirectory($attempt)
  $when = $central.ToString('yyyy-MM-dd HH:mm') + ' Central'
  $status = @("overnight export of $env:ON_PIN stopped at its start gates; nothing was checked out or built", 'outcome SKIPPED',
    "done SKIPPED: $why", "all done $when")
  [IO.File]::WriteAllText((Join-Path $attempt 'relay_branch.txt'), "relay2/pc-out-opus1663night $(Split-Path -Leaf $attempt)`r`n")
  [IO.File]::WriteAllText((Join-Path $attempt 'status.txt'), (($status -join "`r`n") + "`r`n"))
  [IO.File]::WriteAllText((Join-Path $attempt 'done.txt'), "SKIPPED: $why`r`n")
}
function Set-CandidateReceipt($path) {
  $attempt = Get-AttemptFolder $path
  $doneFile = Join-Path $attempt 'done.txt'; $statusFile = Join-Path $attempt 'status.txt'
  if ([IO.File]::ReadAllText($doneFile).Trim() -cne 'PASS') { throw 'the job did not end as PASS, so its own receipt stands' }
  $why = 'its promotion was held'
  $call = Join-Path $attempt 'out_new/export_call.txt'
  if ([IO.File]::Exists($call)) {
    foreach ($line in [IO.File]::ReadAllLines($call)) { if ($line -match '\AG2_HELD=(.+)\z') { $why = $Matches[1].Trim() } }
  }
  $text = "PASS CANDIDATE: $why; build\export was not replaced"
  # cmd wrote the status log in its own code page; Latin-1 gives every other byte back unchanged.
  $latin = [Text.Encoding]::GetEncoding(28591)
  $status = $latin.GetString([IO.File]::ReadAllBytes($statusFile))
  $marked = [regex]::Replace($status, '(?m)^done PASS[ \t]*(?=\r?$)', "done $text")
  if ($marked -ceq $status) { throw 'status.txt has no done PASS line' }
  [IO.File]::WriteAllBytes($statusFile, $latin.GetBytes($marked))
  [IO.File]::WriteAllText($doneFile, "$text`r`n")
  return $text
}

if ($Candidate) { Write-Output (Set-CandidateReceipt $Candidate); exit 0 }
if ($Check) {
  $stop = Get-GateStop $Check
  if ($stop) {
    if ($SkipTo) { Write-SkipReceipt $SkipTo $stop }
    Write-Output "skipped: $stop (checked at $Check)"; exit 3
  }
  Write-Output "gates hold at $Check"; exit 0
}
$stop = Get-GateStop ''
if ($stop -like 'outside the 1 to 5 AM*') { exit 0 }
$night = $central.ToString('yyyyMMdd')
$state = @{}
if (Test-Path -LiteralPath $stateFile -PathType Leaf) { foreach ($l in [IO.File]::ReadAllLines($stateFile)) { if ($l -match '\A(exported|tried) (\S+)') { $state[$Matches[1]] = $Matches[2] } } }
if ($state.tried -eq $night) { exit 0 }
if ($stop) { Say "waiting: $stop"; exit 0 }
# 5. main changed game files since the last overnight export
$lock = $null; $deadline = [DateTime]::UtcNow.AddMinutes(5)
while (-not $lock) {
  try { $lock = [IO.File]::Open($mirror + '.lock', 'OpenOrCreate', 'ReadWrite', 'None') }
  catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { Say 'waiting: the shared repo copy stayed locked'; exit 0 }; Start-Sleep -Milliseconds 500 }
}
try {
  if (-not (Test-Path -LiteralPath (Join-Path $mirror 'HEAD'))) { Say 'waiting: no shared repo copy yet (a job makes it)'; exit 0 }
  if ((Run-Git --git-dir $mirror config --get remote.origin.url) -ne $source) { throw 'shared repo copy has an unexpected origin' }
  $script:boardKeep = Read-BoardKeepList (Join-Path $vt 'janitor_keep.txt')
  $fetch = Invoke-MirrorFetch $mirror 'origin' @('+refs/heads/main:refs/heads/main') 180 -NativeGit
  if ($fetch.Code -ne 0) { throw "overnight main fetch exit $($fetch.Code): $($fetch.Lines -join ' ')" }
  $main = (Run-Git --git-dir $mirror rev-parse 'refs/heads/main^{commit}') | Select-Object -Last 1
  $changed = $true
  if ($state.exported -match '\A[0-9a-f]{40}\z') {
    if ($state.exported -eq $main) { $changed = $false }
    else {
      $ErrorActionPreference = 'Continue'
      $a = & $gitExe --git-dir $mirror rev-parse "$($state.exported):godot" 2>$null
      $okA = $LASTEXITCODE -eq 0
      $b = & $gitExe --git-dir $mirror rev-parse "$($main):godot" 2>$null
      $ErrorActionPreference = 'Stop'
      if ($okA -and "$a" -eq "$b") { $changed = $false }
    }
  }
  if (-not $changed) { Say "nothing to do: main $($main.Substring(0, 12)) has the same game files as the last overnight export"; exit 0 }
  $date = (Run-Git --git-dir $mirror log -1 '--format=%cI' $main) | Select-Object -Last 1
} finally { $lock.Dispose() }

# Every gate holds: one queue job, and tonight's try is used.
$null = [IO.Directory]::CreateDirectory($home1663)
$lines = @("tried $night")
if ($state.exported) { $lines += "exported $($state.exported)" }
[IO.File]::WriteAllLines($stateFile, [string[]]$lines)
$job = Join-Path (Join-Path $vt 'queue') ("OVERNIGHT_EXPORT_{0}.bat" -f $main.Substring(0, 12))
$bat = @(
  '@echo off',
  'rem PC_GPU_QUEUE=staged',
  'rem Made by tools\pc\overnight_export.ps1 (issue 1663): refresh build\export from main overnight. Never edited.',
  'setlocal',
  "set `"ON_PIN=$main`"",
  "set `"ON_DATE=$date`"",
  'set "VT=%USERPROFILE%\Downloads\voidsworn_test"',
  'set "TLV="',
  'if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"',
  'if not defined TLV (echo FAILED: no tools_live\current.txt & exit /b 2)',
  'call "%VT%\tools_live\%TLV%\pc\jobs\overnight_export_job.bat"',
  'exit /b %ERRORLEVEL%')
$null = [IO.Directory]::CreateDirectory((Split-Path -Parent $job))
[IO.File]::WriteAllText($job, (($bat -join "`r`n") + "`r`n"))
Say "queued $job for main $main ($date)"
