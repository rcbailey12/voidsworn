# Tracked standing Opus review lane (issue 3516; supersedes live board\neon_review_lane_1209.ps1 after Ryan's cutover go).
# Discovers open non-draft PRs directly via GitHub REST API (gh api, never GraphQL):
#   - any open non-draft PR whose head branch starts with neon/ (excluding *-look*, *-clips*, and *-partial), OR
#   - any open non-draft PR whose number is listed in optional board/review_extra_prs.json,
# whenever its current headSha is not in the seen file and has no existing "Opus via Antigravity (review): ... at <s8>" comment.
# One review at a time, claude-opus-5-5 via Antigravity only (no Gemini fallback on quota; exits 9).
# Starts only with (free RAM - 1.5 GB) >= 8 GB and (C: - 4 GB) >= 42 GB.
param(
  [string]$PcRoot = $(if ($env:USERPROFILE) { Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' } else { Join-Path $HOME 'Downloads/voidsworn_test' }),
  [string]$Repo = 'rcbailey12/voidsworn',
  [string]$EventsFile = '',
  [string]$LogFile = '',
  [string]$SeenFile = '',
  [string]$ExtraPrsFile = '',
  [string]$WorktreeProject = '',
  [string]$T3Exe = '',
  [string]$GhExe = 'gh',
  [string]$GitExe = 'git',
  [int]$MaxHours = 24,
  [int]$IdleSleepSeconds = 300,
  [int]$RoomWaitSeconds = 120,
  [int]$PollSeconds = 60,
  [int]$ReviewTimeoutHours = 3,
  [int]$NotStartedSleepSeconds = 300,
  [switch]$Once,
  [switch]$DryRun,
  [switch]$Library
)

$ErrorActionPreference = 'Continue'

function Get-ReviewUtcNow {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_UTC_NOW) {
    return [datetime]::Parse($env:PC_TEST_UTC_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
  }
  return [DateTime]::UtcNow
}

function Format-ReviewEventTimestamp([datetime]$UtcNow) {
  return $UtcNow.ToUniversalTime().ToString('yyyy-MM-ddTHH:mmZ', [Globalization.CultureInfo]::InvariantCulture)
}

function Write-ReviewLog {
  param(
    [string]$Path,
    [string]$Message,
    [datetime]$UtcNow = (Get-ReviewUtcNow)
  )
  $dir = Split-Path -Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    [void][IO.Directory]::CreateDirectory($dir)
  }
  $stamp = $UtcNow.ToUniversalTime().ToString('s', [Globalization.CultureInfo]::InvariantCulture) + 'Z'
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::AppendAllText($Path, "$stamp $Message`r`n", $utf8NoBom)
}

function Write-ReviewEvent {
  param(
    [string]$Path,
    [string]$Message,
    [datetime]$UtcNow = (Get-ReviewUtcNow)
  )
  $dir = Split-Path -Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    [void][IO.Directory]::CreateDirectory($dir)
  }
  $ts = Format-ReviewEventTimestamp $UtcNow
  $line = "$ts $Message`r`n"
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  for ($i = 0; $i -lt 5; $i++) {
    try {
      [IO.File]::AppendAllText($Path, $line, $utf8NoBom)
      return
    } catch {
      Start-Sleep -Seconds 2
    }
  }
}

function Add-ReviewSeenEntry {
  param(
    [string]$Path,
    [string]$Entry
  )
  $dir = Split-Path -Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    [void][IO.Directory]::CreateDirectory($dir)
  }
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::AppendAllText($Path, "$Entry`r`n", $utf8NoBom)
}

function Get-ReviewFreeRamGb {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FREE_RAM_GB) {
    return [double]::Parse($env:PC_TEST_FREE_RAM_GB, [Globalization.CultureInfo]::InvariantCulture)
  }
  $os = Get-CimInstance Win32_OperatingSystem
  return ([double]$os.FreePhysicalMemory) / 1MB
}

function Get-ReviewFreeDiskGb {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FREE_DISK_GB) {
    return [double]::Parse($env:PC_TEST_FREE_DISK_GB, [Globalization.CultureInfo]::InvariantCulture)
  }
  return ([double](Get-PSDrive C).Free) / 1GB
}

function Read-ExtraReviewPrs {
  param(
    [string]$Path,
    [string]$LogPath = ''
  )
  $result = @()
  if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
    return ,$result
  }
  try {
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if (-not $raw -or -not $raw.Trim()) { return ,$result }
    $parsed = $raw | ConvertFrom-Json
    $candidates = @()
    if ($parsed -is [System.Array]) {
      $candidates = @($parsed)
    } elseif ($null -ne $parsed.PSObject.Properties['prs']) {
      $candidates = @($parsed.prs)
    } elseif ($null -ne $parsed.PSObject.Properties['include']) {
      $candidates = @($parsed.include)
    } else {
      $candidates = @($parsed)
    }
    $seenNum = @{}
    foreach ($item in $candidates) {
      $num = $item -as [int]
      if ($null -ne $num -and $num -gt 0 -and -not $seenNum.ContainsKey($num)) {
        $seenNum[$num] = $true
        $result += $num
      }
    }
  } catch {
    if ($LogPath) {
      Write-ReviewLog -Path $LogPath -Message "warning: could not parse extra PRs file ${Path}: $($_.Exception.Message)"
    }
  }
  return ,$result
}

function Invoke-GhRestJson {
  param(
    [string]$GhCommand,
    [string]$Endpoint,
    [string[]]$QueryFields = @()
  )
  try {
    $ghArgs = @('api', '-X', 'GET', $Endpoint)
    foreach ($qf in $QueryFields) {
      $ghArgs += @('-f', $qf)
    }
    $raw = (& $GhCommand @ghArgs 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) {
      return @{ Ok = $false; Data = $null; Error = $raw }
    }
    if (-not $raw) {
      return @{ Ok = $true; Data = @(); Error = '' }
    }
    $parsed = $raw | ConvertFrom-Json
    return @{ Ok = $true; Data = $parsed; Error = '' }
  } catch {
    return @{ Ok = $false; Data = $null; Error = $_.Exception.Message }
  }
}

function Get-OpenPullRequests {
  param(
    [string]$GhCommand,
    [string]$Repository,
    [int]$MaxPages = 20
  )
  $all = @()
  for ($page = 1; $page -le $MaxPages; $page++) {
    $res = Invoke-GhRestJson -GhCommand $GhCommand -Endpoint "repos/$Repository/pulls" -QueryFields @('state=open', 'per_page=100', "page=$page")
    if (-not $res.Ok) {
      return @{ Ok = $false; Items = @(); Error = $res.Error }
    }
    $batch = @($res.Data)
    foreach ($pr in $batch) {
      if ($null -ne $pr) { $all += $pr }
    }
    if ($batch.Count -lt 100) { break }
  }
  return @{ Ok = $true; Items = $all; Error = '' }
}

function Get-PrComments {
  param(
    [string]$GhCommand,
    [string]$Repository,
    [int]$PrNumber,
    [int]$MaxPages = 20
  )
  $all = @()
  for ($page = 1; $page -le $MaxPages; $page++) {
    $res = Invoke-GhRestJson -GhCommand $GhCommand -Endpoint "repos/$Repository/issues/$PrNumber/comments" -QueryFields @('per_page=100', "page=$page")
    if (-not $res.Ok) {
      return @{ Ok = $false; Items = @(); Error = $res.Error }
    }
    $batch = @($res.Data)
    foreach ($cm in $batch) {
      if ($null -ne $cm) { $all += $cm }
    }
    if ($batch.Count -lt 100) { break }
  }
  return @{ Ok = $true; Items = $all; Error = '' }
}

function Test-ReviewTargetPr {
  param(
    $Pr,
    [int[]]$ExtraPrNumbers,
    [string]$Repository
  )
  if ($null -eq $Pr -or $null -eq $Pr.number) { return $false }
  if ($Pr.state -and ([string]$Pr.state) -ne 'open') { return $false }
  if ([bool]$Pr.draft) { return $false }
  if ($null -eq $Pr.head) { return $false }
  $sha = [string]$Pr.head.sha
  if ($sha -notmatch '^[0-9a-f]{40}$') { return $false }
  if ($null -ne $Pr.head.repo -and $Pr.head.repo.full_name -and ([string]$Pr.head.repo.full_name) -ne $Repository) {
    return $false
  }
  $num = [int]$Pr.number
  if ($ExtraPrNumbers -and ($ExtraPrNumbers -contains $num)) {
    return $true
  }
  $ref = [string]$Pr.head.ref
  if ($ref -like 'neon/*' -and $ref -notlike '*-look*' -and $ref -notlike '*-clips*' -and $ref -notlike '*-partial') {
    return $true
  }
  return $false
}

function Test-HasOpusReviewComment {
  param(
    [object[]]$Comments,
    [string]$ShortSha
  )
  if (-not $Comments -or -not $ShortSha) { return $false }
  $escaped = [regex]::Escape($ShortSha)
  $pattern = "(?mi)^Opus via Antigravity \(review\):[^\r\n]*\bat\s+$escaped\b"
  foreach ($cm in $Comments) {
    if ($null -eq $cm -or -not $cm.body) { continue }
    if (([string]$cm.body) -match $pattern) {
      return $true
    }
  }
  return $false
}

function Get-LastOpusReviewSummary {
  param(
    [object[]]$Comments,
    [string]$ShortSha = ''
  )
  $last = $null
  $pattern = if ($ShortSha) {
    "(?mi)^Opus via Antigravity \(review\):[^\r\n]*\bat\s+$([regex]::Escape($ShortSha))\b"
  } else {
    '(?mi)^Opus via Antigravity \(review\):'
  }
  foreach ($cm in $Comments) {
    if ($null -eq $cm -or -not $cm.body) { continue }
    $bodyText = [string]$cm.body
    if ($bodyText -match $pattern) {
      $last = $cm
    }
  }
  if ($null -eq $last) { return '' }
  $firstLine = (([string]$last.body) -split '\r?\n')[0]
  return ("$($last.html_url) $firstLine").Trim()
}

function Build-OpusReviewBrief {
  param(
    [int]$PrNumber,
    [string]$Sha,
    [string]$Repository
  )
  $s8 = $Sha.Substring(0, 8)
  return @"
Opus via Antigravity first-pass PR review (PC operator for the Board, Board 13:42Z Dec 9). Report only: never push, never commit, never merge, never edit any branch. No em dashes. Model: claude-opus-5-5 (Antigravity).
PR #$PrNumber in $Repository at head $Sha. Read: gh pr view $PrNumber -R $Repository --comments; gh pr diff $PrNumber -R $Repository; the linked issue body (its THIS IS THE JOB NOW section); and the RULEBOOK sections the diff touches (RULEBOOK 6.9a for any visible effect). Check the diff against the job: does it do what the issue asks, anything wrong, missing, risky or untested, CI state (gh pr checks $PrNumber).
Post ONE comment with gh pr comment $PrNumber -R $Repository --body-file <file>. It must start with the line "Opus via Antigravity (review): MERGE at $s8" or "Opus via Antigravity (review): FIX FIRST at $s8", then the blockers (file:line, why), then nits below. Pin every statement to $s8. If the head is no longer $Sha when you post, say so on the first line. End the comment with a line: Model: claude-opus-5-5 (Antigravity). In your last message give the comment URL and the verdict line.
"@
}

function Select-NextReviewJob {
  param(
    [string]$GhCommand,
    [string]$Repository,
    [string[]]$SeenEntries,
    [int[]]$ExtraPrNumbers,
    [string]$SeenPath = '',
    [string]$LogPath = '',
    [switch]$IsDryRun
  )
  $prRes = Get-OpenPullRequests -GhCommand $GhCommand -Repository $Repository
  if (-not $prRes.Ok) {
    if ($LogPath) {
      Write-ReviewLog -Path $LogPath -Message "GitHub open PR fetch failed: $($prRes.Error)"
    }
    return $null
  }
  $eligible = @()
  foreach ($pr in $prRes.Items) {
    if (Test-ReviewTargetPr -Pr $pr -ExtraPrNumbers $ExtraPrNumbers -Repository $Repository) {
      $eligible += $pr
    }
  }
  if ($eligible.Count -eq 0) { return $null }
  $ordered = @($eligible | Sort-Object -Property @{ Expression = { [int]$_.number } })
  foreach ($pr in $ordered) {
    $n = [int]$pr.number
    $sha = [string]$pr.head.sha
    $s8 = $sha.Substring(0, 8)
    $ref = [string]$pr.head.ref
    if ($SeenEntries -contains "$n $sha") { continue }
    $cmRes = Get-PrComments -GhCommand $GhCommand -Repository $Repository -PrNumber $n
    if (-not $cmRes.Ok) {
      if ($LogPath) {
        Write-ReviewLog -Path $LogPath -Message "GitHub comments fetch failed for PR #${n}: $($cmRes.Error)"
      }
      continue
    }
    if (Test-HasOpusReviewComment -Comments $cmRes.Items -ShortSha $s8) {
      if (-not $IsDryRun -and $SeenPath) {
        Add-ReviewSeenEntry -Path $SeenPath -Entry "$n $sha"
      }
      continue
    }
    return @{ n = $n; sha = $sha; s8 = $s8; br = $ref }
  }
  return $null
}

if ($Library) { return }

$defaultBoardDir = Join-Path $PcRoot 'board'
if (-not $EventsFile) { $EventsFile = Join-Path $defaultBoardDir 'board_events_1203.txt' }
if (-not $LogFile) { $LogFile = Join-Path $defaultBoardDir 'neon_review_lane.txt' }
if (-not $SeenFile) { $SeenFile = Join-Path $defaultBoardDir 'neon_review_seen_1209.txt' }
if (-not $ExtraPrsFile) { $ExtraPrsFile = Join-Path $defaultBoardDir 'review_extra_prs.json' }
if (-not $WorktreeProject) { $WorktreeProject = Join-Path $PcRoot 't3_neon' }
if (-not $T3Exe) {
  $T3Exe = if ($env:USERPROFILE) { Join-Path (Join-Path (Join-Path $env:USERPROFILE '.t3') 'bin') 't3.cmd' } else { 't3' }
}

$initExtra = Read-ExtraReviewPrs -Path $ExtraPrsFile -LogPath $LogFile
$extraNote = if ($initExtra.Count -gt 0) { "extra PRs: $($initExtra -join ', ')" } else { 'extra PRs: none' }
Write-ReviewLog -Path $LogFile -Message "armed: GitHub REST neon/* discovery ($extraNote)"

$deadline = (Get-Date).AddHours($MaxHours)
while ((Get-Date) -lt $deadline) {
  $seen = if (Test-Path -LiteralPath $SeenFile) { @(Get-Content -LiteralPath $SeenFile -ErrorAction SilentlyContinue) } else { @() }
  $extraPrs = Read-ExtraReviewPrs -Path $ExtraPrsFile -LogPath $LogFile
  $job = Select-NextReviewJob -GhCommand $GhExe -Repository $Repo -SeenEntries $seen -ExtraPrNumbers $extraPrs -SeenPath $SeenFile -LogPath $LogFile -IsDryRun:$DryRun

  if (-not $job) {
    if ($DryRun) {
      Write-Output 'DRYRUN idle'
      break
    }
    if ($Once) { break }
    Start-Sleep -Seconds $IdleSleepSeconds
    continue
  }

  $ram = Get-ReviewFreeRamGb
  $disk = Get-ReviewFreeDiskGb
  if (($ram - 1.5) -lt 8 -or ($disk - 4) -lt 42) {
    Write-ReviewLog -Path $LogFile -Message ("waiting for room: RAM {0:N1} GB, C: {1:N0} GB (PR {2})" -f $ram, $disk, $job.n)
    if ($DryRun) {
      Write-Output ("DRYRUN wait-room PR #{0} RAM={1:N1} DISK={2:N1}" -f $job.n, $ram, $disk)
      break
    }
    if ($Once) { break }
    Start-Sleep -Seconds $RoomWaitSeconds
    continue
  }

  $n = $job.n
  $sha = $job.sha
  $s8 = $job.s8

  if ($DryRun) {
    Write-ReviewLog -Path $LogFile -Message "dry-run: would review PR #$n ($($job.br)) at $s8"
    Write-Output "DRYRUN PR #$n $($job.br) $sha"
    break
  }

  $mn = ''
  Push-Location -LiteralPath $WorktreeProject
  try {
    & $GitExe fetch -q origin main 2>$null
    if ($LASTEXITCODE -eq 0) {
      $mn = "$(& $GitExe rev-parse FETCH_HEAD 2>$null)".Trim()
    }
  } finally {
    Pop-Location
  }
  if (-not $mn) {
    Write-ReviewLog -Path $LogFile -Message "git fetch origin main failed in $WorktreeProject for PR #$n"
    if ($Once) { break }
    Start-Sleep -Seconds $RoomWaitSeconds
    continue
  }

  $brief = Build-OpusReviewBrief -PrNumber $n -Sha $sha -Repository $Repo

  Push-Location -LiteralPath $WorktreeProject
  try {
    $r = $brief | & $T3Exe thread start --title "Opus review PR $n at $s8" --provider antigravity --model claude-opus-5-5 --worktree $mn --json . - 2>&1 | Out-String
  } finally {
    Pop-Location
  }

  if ($r -match '(?i)quota|rate.?limit|resource.?exhausted|429' -and $r -notmatch '"threadId"') {
    Write-ReviewEvent -Path $EventsFile -Message "NEON REVIEW lane stopped: Antigravity Opus quota looks spent at start (PR $n); no Gemini fallback (Ryan 13:44Z)"
    exit 9
  }

  if ($r -notmatch '"threadId"\s*:\s*"([^"]+)"') {
    Write-ReviewEvent -Path $EventsFile -Message "NEON REVIEW not started: PR $n at ${s8}: $($r.Trim() -replace '\s+',' ')"
    Add-ReviewSeenEntry -Path $SeenFile -Entry "$n $sha"
    if ($Once) { break }
    Start-Sleep -Seconds $NotStartedSleepSeconds
    continue
  }

  $id = $Matches[1]
  Write-ReviewLog -Path $LogFile -Message "PR $n at $s8 thread $id"
  Write-ReviewEvent -Path $EventsFile -Message "NEON REVIEW started: PR $n at $s8, thread $id, claude-opus-5-5 via Antigravity"

  $d2 = (Get-Date).AddHours($ReviewTimeoutHours)
  $stt = ''
  $o = ''
  while ((Get-Date) -lt $d2) {
    if ($PollSeconds -gt 0) { Start-Sleep -Seconds $PollSeconds }
    Push-Location -LiteralPath $WorktreeProject
    try {
      $o = & $T3Exe thread show $id --json 2>&1 | Out-String
    } finally {
      Pop-Location
    }
    $jj = $null
    try { $jj = $o | ConvertFrom-Json -ErrorAction Stop } catch { $jj = $null }
    $stt = if ($jj -and $jj.thread) { "$($jj.thread.status)" } else { '' }
    $act = if ($jj -and $jj.thread) { "$($jj.thread.activeRunId)" } else { 'x' }
    if ($stt -match '^(completed|failed|error|cancelled|stopped|interrupted)$' -and -not $act) { break }
  }

  $postComments = Get-PrComments -GhCommand $GhExe -Repository $Repo -PrNumber $n
  $c = if ($postComments.Ok) { Get-LastOpusReviewSummary -Comments $postComments.Items -ShortSha $s8 } else { '' }
  Write-ReviewEvent -Path $EventsFile -Message "NEON REVIEW ended: PR $n at $s8, thread $id, status $stt; $c"

  if (-not $c -and $o -match '(?i)quota|rate.?limit|resource.?exhausted|429') {
    Write-ReviewEvent -Path $EventsFile -Message "NEON REVIEW lane stopped: Antigravity Opus quota looks spent (PR $n, thread $id); no Gemini fallback (Ryan 13:44Z)"
    exit 9
  }

  Add-ReviewSeenEntry -Path $SeenFile -Entry "$n $sha"
  if ($Once) { break }
}

if (-not $Once -and -not $DryRun) {
  Write-ReviewLog -Path $LogFile -Message "lane done ($MaxHours h)"
}
