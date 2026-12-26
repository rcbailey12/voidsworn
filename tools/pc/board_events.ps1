# Tracked Board event watcher (issue 3516; supersedes live board\board_events_1203.ps1 after Ryan's cutover go).
# Stamps full UTC ISO timestamps (YYYY-MM-DDTHH:MMZ) on every event line while keeping all existing event strings,
# state tracking, and RAM/cap/disk/orphan guards intact.
# Read-only except lowering board\queue_max_lanes.txt by 1 on low RAM (< 8 GB, floor 2, 5 min cooldown) and enforcing
# board\cap_hold_1203.txt when present.
param(
  [string]$PcRoot = $(if ($env:USERPROFILE) { Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test' } else { Join-Path $HOME 'Downloads/voidsworn_test' }),
  [string]$OutFile = '',
  [string]$StateFile = '',
  [string]$CapFile = '',
  [string]$CapHoldFile = '',
  [string]$QueueFile = '',
  [string]$DispatchLog = '',
  [string]$Repo = 'rcbailey12/voidsworn',
  [string]$GhExe = 'gh',
  [int]$PollSeconds = 30,
  [int]$IdleMinutes = 5,
  [int]$GpuIdleMinutes = 3,
  [int]$DropCooldownMinutes = 5,
  [int]$RecentFinishedMinutes = 10,
  [switch]$Once,
  [switch]$Library
)

$ErrorActionPreference = 'Continue'
try {
  $boardFacts = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'facts.json'))) -ErrorAction Stop
  $boardDisk = $boardFacts.disk
  foreach ($key in 'floorGb','boardLowGb','boardAlertGb','boardBandGb','boardRecoveryGb') {
    if ([double]$boardDisk.$key -le 0) { throw "Missing or invalid disk.$key" }
  }
  if ([double]$boardFacts.gpu.warmSlotGiB -le 0) { throw 'Missing or invalid gpu.warmSlotGiB' }
} catch {
  # A standalone Board copy must still warn about low disk during a broken tools refresh.
  Write-Warning "Using fallback disk alerts: $($_.Exception.Message)"
  $boardDisk = @{ floorGb = 30; boardLowGb = 80; boardAlertGb = 62; boardBandGb = 5; boardRecoveryGb = 2 }
  $boardFacts = @{ gpu = @{ warmSlotGiB = 12 } }
}
$setupFloorGb = $boardDisk.floorGb + $boardFacts.gpu.warmSlotGiB

function Get-BoardUtcNow {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_UTC_NOW) {
    return [datetime]::Parse($env:PC_TEST_UTC_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
  }
  return [DateTime]::UtcNow
}

function Format-BoardEventTimestamp([datetime]$UtcNow) {
  return $UtcNow.ToUniversalTime().ToString('yyyy-MM-ddTHH:mmZ', [Globalization.CultureInfo]::InvariantCulture)
}

function Write-BoardEvent {
  param(
    [string]$Path,
    [string]$Message,
    [datetime]$UtcNow = (Get-BoardUtcNow)
  )
  $ts = Format-BoardEventTimestamp $UtcNow
  $line = "$ts $Message`r`n"
  $dir = Split-Path -Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    [void][IO.Directory]::CreateDirectory($dir)
  }
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  for ($i = 0; $i -lt 20; $i++) {
    try {
      $fs = [IO.File]::Open($Path, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite)
      try {
        $bytes = $utf8NoBom.GetBytes($line)
        $fs.Write($bytes, 0, $bytes.Length)
      } finally {
        $fs.Close()
      }
      return
    } catch {
      Start-Sleep -Milliseconds 500
    }
  }
}

function Get-BoardProcesses {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_PROCESSES_JSON) {
    if ($env:PC_TEST_PROCESSES_JSON -eq 'empty' -or -not (Test-Path -LiteralPath $env:PC_TEST_PROCESSES_JSON)) {
      return ,@()
    }
    $raw = Get-Content -LiteralPath $env:PC_TEST_PROCESSES_JSON -Raw -ErrorAction SilentlyContinue
    if (-not $raw -or -not $raw.Trim()) { return ,@() }
    $parsed = $raw | ConvertFrom-Json
    return ,@($parsed)
  }
  return ,@(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
}

function Get-BoardFreeRamGb {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FREE_RAM_GB) {
    return [double]::Parse($env:PC_TEST_FREE_RAM_GB, [Globalization.CultureInfo]::InvariantCulture)
  }
  $os = Get-CimInstance Win32_OperatingSystem
  return ([double]$os.FreePhysicalMemory) / 1MB
}

function Get-BoardFreeDiskGb {
  if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_TEST_FREE_DISK_GB) {
    return [double]::Parse($env:PC_TEST_FREE_DISK_GB, [Globalization.CultureInfo]::InvariantCulture)
  }
  return ([double](Get-PSDrive C).Free) / 1GB
}

function Get-RunningCodexCount([object[]]$Processes) {
  $count = 0
  foreach ($p in $Processes) {
    if ($null -eq $p) { continue }
    if ($p.Name -eq 'powershell.exe' -and ([string]$p.CommandLine) -match '\\build_\w\\tools\\pc\\codex_issue\.ps1') {
      $count++
    }
  }
  return $count
}

function Get-BoardPrNumberForBranch {
  param(
    [string]$GhCommand,
    [string]$Repository,
    [string]$Branch
  )
  if (-not $Branch) { return '' }
  $owner = ($Repository -split '/')[0]
  if (-not $owner) { return '' }
  $headParam = "${owner}:$Branch"
  $endpoint = "repos/$Repository/pulls"
  try {
    $raw = (& $GhCommand api -X GET $endpoint -f state=all -f "head=$headParam" -f per_page=1 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -ne 0 -or -not $raw) { return '' }
    $parsed = $raw | ConvertFrom-Json
    $arr = @($parsed)
    if ($arr.Count -gt 0 -and $null -ne $arr[0] -and $null -ne $arr[0].number) {
      return "$($arr[0].number)"
    }
  } catch {
  }
  return ''
}

function Read-BoardEventsState([string]$Path) {
  $st = @{ runs = @{}; logs = @{}; gpu = @() }
  if (-not (Test-Path -LiteralPath $Path)) {
    return @{ State = $st; IsFirst = $true }
  }
  try {
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if ($raw -and $raw.Trim()) {
      $j = $raw | ConvertFrom-Json
      if ($null -ne $j.runs) {
        foreach ($p in $j.runs.PSObject.Properties) { $st.runs[$p.Name] = $p.Value }
      }
      if ($null -ne $j.logs) {
        foreach ($p in $j.logs.PSObject.Properties) { $st.logs[$p.Name] = [int]$p.Value }
      }
      if ($null -ne $j.gpu) {
        $st.gpu = @($j.gpu)
      }
    }
  } catch {
  }
  return @{ State = $st; IsFirst = $false }
}

function Save-BoardEventsState([string]$Path, [hashtable]$State) {
  $dir = Split-Path -Path $Path -Parent
  if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    [void][IO.Directory]::CreateDirectory($dir)
  }
  $json = @{ runs = $State.runs; logs = $State.logs; gpu = @($State.gpu) } | ConvertTo-Json -Depth 3
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [IO.File]::WriteAllText($Path, $json + "`r`n", $utf8NoBom)
}

function New-BoardEventsContext([string]$StatePath) {
  $loaded = Read-BoardEventsState $StatePath
  return @{
    State = $loaded.State
    First = $loaded.IsFirst
    IdleSince = $null
    IdleSent = $false
    EmptySent = $false
    GpuIdleSince = $null
    GpuIdleSent = $false
    Orph = @{}
    Ram2 = $false
    TrSeen = $false
    DiskAlert = $false
    RamLow = $false
    LastDrop = [DateTime]::MinValue
    DiskBand = -1
  }
}

function Invoke-BoardEventsPass {
  param(
    [hashtable]$Context,
    [hashtable]$Config
  )
  $vt = $Config.PcRoot
  $out = $Config.OutFile
  $sf = $Config.StateFile
  $cf = $Config.CapFile
  $chf = $Config.CapHoldFile
  $qf = $Config.QueueFile
  $dl = $Config.DispatchLog
  $repo = $Config.Repo
  $gh = $Config.GhExe
  $st = $Context.State
  $nowUtc = Get-BoardUtcNow

  try {
    $procs = Get-BoardProcesses

    # Codex job ends
    $statusFiles = @(Get-ChildItem -Path (Join-Path (Join-Path (Join-Path $vt 'board*') 'issue-*') 'status.json') -ErrorAction SilentlyContinue)
    foreach ($s in $statusFiles) {
      $j = $null
      try {
        $raw = Get-Content -LiteralPath $s.FullName -Raw -ErrorAction Stop
        $j = $raw | ConvertFrom-Json
      } catch {
        continue
      }
      if (-not $j -or -not $j.run) { continue }
      $prev = $st.runs[$j.run]
      if ($j.status -eq 'running') {
        $st.runs[$j.run] = 'running'
        continue
      }
      if ($prev -eq 'done') { continue }
      $st.runs[$j.run] = 'done'
      if ($Context.First) { continue }
      if ($prev -ne 'running') {
        $skipOld = $false
        try {
          if ($j.finished) {
            $finUtc = ([datetime]$j.finished).ToUniversalTime()
            if ($finUtc -lt $nowUtc.AddMinutes(-$Config.RecentFinishedMinutes)) { $skipOld = $true }
          }
        } catch {
        }
        if ($skipOld) { continue }
      }
      $iss = if ($j.github) { $j.github.issue } else { '' }
      $lane = Split-Path (Split-Path $s.FullName -Parent) -Parent | Split-Path -Leaf
      $pr = Get-BoardPrNumberForBranch -GhCommand $gh -Repository $repo -Branch ([string]$j.branch)
      $dur = ''
      try {
        if ($j.finished -and $j.started) {
          $dur = [int](([datetime]$j.finished) - ([datetime]$j.started)).TotalSeconds
        }
      } catch {
      }
      $sha = if ($j.commit) { ([string]$j.commit).Substring(0, [math]::Min(12, ([string]$j.commit).Length)) } else { 'none' }
      $tag = if ($dur -ne '' -and $dur -le 120) { 'PREFLIGHT DEATH' } else { 'CODEX END' }
      $prLabel = if ($pr) { "#$pr" } else { 'none' }
      Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "$tag $iss on $lane ($($j.model)): $($j.status), sha $sha, branch $($j.branch), PR $prLabel, ${dur}s; $($j.reason)"
    }

    # DeepSeek / Neon log end lines
    $boardDir = Join-Path $vt 'board'
    $logFiles = @(Get-ChildItem -Path (Join-Path $boardDir 'deepseek_*.txt'), (Join-Path $boardDir 'neon_*.txt') -ErrorAction SilentlyContinue)
    foreach ($f in $logFiles) {
      $lines = @(Get-Content -LiteralPath $f.FullName -ErrorAction SilentlyContinue)
      $n0 = $st.logs[$f.Name]
      if ($null -eq $n0) {
        $st.logs[$f.Name] = $lines.Count
        if (-not $Context.First) { $n0 = 0 } else { continue }
      } elseif ($lines.Count -lt [int]$n0) {
        $n0 = 0
      }
      for ($i = [int]$n0; $i -lt $lines.Count; $i++) {
        $lineText = [string]$lines[$i]
        if ($lineText -match '(?i)ended|finished|exit|fail|error|turn ended|quota|QUEUED|SENT') {
          $k = if ($f.Name -like 'deepseek*') { 'DEEPSEEK' } else { 'NEON' }
          $payload = if ($lineText.Length -gt 21) { $lineText.Substring(21) } else { $lineText }
          Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "$k $($f.BaseName): $payload"
        }
      }
      $st.logs[$f.Name] = $lines.Count
    }

    # GPU queue
    $queueDir = Join-Path $vt 'queue'
    $gdone = @(Get-ChildItem -Path (Join-Path (Join-Path $queueDir 'done') '*.bat'), (Join-Path (Join-Path $queueDir 'failed') '*.bat') -ErrorAction SilentlyContinue | ForEach-Object {
      "$($_.Directory.Name)/$($_.Name)|$($_.LastWriteTime.Ticks)"
    })
    if (-not $Context.First) {
      foreach ($g in $gdone) {
        if ($st.gpu -notcontains $g) {
          $nm = $g.Split('|')[0]
          Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "GPU END $nm"
        }
      }
    }
    $st.gpu = $gdone
    $gq = @(Get-ChildItem -Path (Join-Path $queueDir '*.bat') -ErrorAction SilentlyContinue).Count
    $gr = @(Get-ChildItem -Path (Join-Path (Join-Path $queueDir 'running') '*') -ErrorAction SilentlyContinue).Count
    if ($gq -gt 0 -and $gr -eq 0) {
      if (-not $Context.GpuIdleSince) { $Context.GpuIdleSince = $nowUtc }
      if (-not $Context.GpuIdleSent -and ($nowUtc - $Context.GpuIdleSince).TotalMinutes -ge $Config.GpuIdleMinutes) {
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "GPU IDLE: $gq job(s) queued, none running for $($Config.GpuIdleMinutes) min"
        $Context.GpuIdleSent = $true
      }
    } else {
      $Context.GpuIdleSince = $null
      $Context.GpuIdleSent = $false
    }

    # Codex lanes vs queue
    $n = Get-RunningCodexCount $procs
    $cap = $null
    if (Test-Path -LiteralPath $cf) {
      $cap = (Get-Content -LiteralPath $cf -TotalCount 1 -ErrorAction SilentlyContinue) -as [int]
    }
    if (Test-Path -LiteralPath $qf) {
      $dlog = if (Test-Path -LiteralPath $dl) { [string](Get-Content -LiteralPath $dl -Raw -ErrorAction SilentlyContinue) } else { '' }
      $qLines = @(Get-Content -LiteralPath $qf -ErrorAction SilentlyContinue)
      $pend = @()
      foreach ($ql in $qLines) {
        if (([string]$ql) -match '^\s*(\d+)\s+(\d+)' -and $dlog -notmatch "STARTED $($Matches[1]) r$($Matches[2]) ") {
          $pend += [string]$ql
        }
      }
      if ($pend.Count -eq 0) {
        if (-not $Context.EmptySent) {
          Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "QUEUE EMPTY: no unstarted lines in queue_1202.txt; $n Codex running, cap $cap"
          $Context.EmptySent = $true
        }
      } else {
        $Context.EmptySent = $false
      }
      if ($pend.Count -gt 0 -and $null -ne $cap -and $n -lt $cap) {
        if (-not $Context.IdleSince) { $Context.IdleSince = $nowUtc }
        if (-not $Context.IdleSent -and ($nowUtc - $Context.IdleSince).TotalMinutes -ge $Config.IdleMinutes) {
          Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "LANE IDLE: $n Codex running under cap $cap for $($Config.IdleMinutes) min with $($pend.Count) queued (next: $($pend[0].Trim()))"
          $Context.IdleSent = $true
        }
      } else {
        $Context.IdleSince = $null
        $Context.IdleSent = $false
      }
    }

    # RAM
    $f = [math]::Round((Get-BoardFreeRamGb), 1)
    if ($f -lt 8) {
      if (-not $Context.RamLow) {
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "RAM LOW: $f GB free, $n Codex running, cap $cap"
        $Context.RamLow = $true
      }
      if (($nowUtc - $Context.LastDrop).TotalMinutes -ge $Config.DropCooldownMinutes -and $null -ne $cap -and $cap -gt 2) {
        $nc = [math]::Max(2, [math]::Min($cap, $n) - 1)
        if ($nc -lt $cap) {
          Set-Content -LiteralPath $cf -Value "$nc" -Encoding ascii
          Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "CAP DOWN: $cap -> $nc (free RAM $f GB)"
          $Context.LastDrop = $nowUtc
        }
      }
    } elseif ($f -gt 9) {
      if ($Context.RamLow) {
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "RAM OK: $f GB free"
      }
      $Context.RamLow = $false
    }

    # Board cap hold, RAM critical, Trellis end
    $hold = $null
    if (Test-Path -LiteralPath $chf) {
      $hold = (Get-Content -LiteralPath $chf -TotalCount 1 -ErrorAction SilentlyContinue) -as [int]
    }
    if ($hold) {
      $cap2 = if (Test-Path -LiteralPath $cf) { (Get-Content -LiteralPath $cf -TotalCount 1 -ErrorAction SilentlyContinue) -as [int] } else { $null }
      if ($null -ne $cap2 -and $cap2 -gt $hold) {
        Set-Content -LiteralPath $cf -Value "$hold" -Encoding ascii
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "CAP HELD: ramp set $cap2, put back to $hold (Board hold)"
      }
    }
    if ($f -lt 2) {
      if (-not $Context.Ram2) {
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "RAM CRITICAL: $f GB free"
        $Context.Ram2 = $true
      }
    } elseif ($f -gt 3) {
      $Context.Ram2 = $false
    }
    $tr = @($procs | Where-Object { $_ -and $_.Name -eq 'python.exe' -and ([string]$_.CommandLine) -match 'trellis_fleet\.py' })
    if ($tr.Count) {
      $Context.TrSeen = $true
    } elseif ($Context.TrSeen) {
      Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "TRELLIS ENDED: no trellis_fleet.py process left (free RAM $f GB)"
      $Context.TrSeen = $false
    }

    # Orphan detection (issue 2781): flag an agent or python tree whose runner is gone. Never kill.
    $byId = @{}
    foreach ($q in $procs) {
      if ($null -ne $q -and $null -ne $q.ProcessId) {
        $byId[[int]$q.ProcessId] = $q
      }
    }
    foreach ($q in $procs) {
      if ($null -eq $q -or $null -eq $q.ProcessId) { continue }
      $cmd = [string]$q.CommandLine
      if (-not (($q.Name -eq 'codex.exe' -and $cmd -match ' exec ') -or ($q.Name -eq 'python.exe' -and $cmd -match 'board_?\w?\\repo'))) {
        continue
      }
      $c = $byId[[int]$q.ParentProcessId]
      $hasRun = $false
      $inAgent = $false
      $laneName = ''
      $k = 0
      while ($c -and $k -lt 30) {
        $pCmd = [string]$c.CommandLine
        if ($pCmd -match 'codex_issue\.ps1"?\s+run\s+"?(\d+)') { $hasRun = $true }
        if ($pCmd -match '\\(build_\w)\\tools\\pc\\codex_issue\.bat') {
          $inAgent = $true
          $laneName = $Matches[1]
        }
        $c = $byId[[int]$c.ParentProcessId]
        $k++
      }
      $pidInt = [int]$q.ProcessId
      if ($inAgent -and -not $hasRun -and -not $Context.Orph.ContainsKey($pidInt)) {
        $Context.Orph[$pidInt] = 1
        $wsBytes = 0.0
        if ($null -ne $q.PSObject.Properties['WorkingSet64'] -and $null -ne $q.WorkingSet64) {
          $wsBytes = [double]$q.WorkingSet64
        } else {
          $gp = Get-Process -Id $pidInt -ErrorAction SilentlyContinue
          if ($gp) { $wsBytes = [double]$gp.WorkingSet64 }
        }
        $ws = [math]::Round($wsBytes / 1GB, 1)
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "ORPHAN: $($q.Name) pid $pidInt under $laneName agent chain with no live runner ($ws GB); not killed"
      }
    }

    # Disk: report on entering the low band and each further drop
    $cFree = [math]::Round((Get-BoardFreeDiskGb), 1)
    if ($cFree -lt $boardDisk.boardLowGb) {
      $band = [math]::Floor($cFree / $boardDisk.boardBandGb)
      if ($Context.DiskBand -lt 0 -or $band -lt $Context.DiskBand) {
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "DISK LOW: C: $cFree GB free"
        $Context.DiskBand = $band
      } elseif ($band -gt $Context.DiskBand + 1) {
        $Context.DiskBand = $band
      }
    } elseif ($Context.DiskBand -ge 0 -and $cFree -gt ($boardDisk.boardLowGb + $boardDisk.boardRecoveryGb)) {
      Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "DISK OK: C: $cFree GB free"
      $Context.DiskBand = -1
    }
    if ($cFree -lt $boardDisk.boardAlertGb) {
      if (-not $Context.DiskAlert) {
        $jn = @($procs | Where-Object { $_ -and ([string]$_.CommandLine) -match 'janitor\.ps1' }).Count
        Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "DISK ALERT: C: $cFree GB free, under $($boardDisk.boardAlertGb) GB; janitor processes running: $jn; GPU queue default floor is $($boardDisk.floorGb) GB, $setupFloorGb GB during setup before reservations"
        $Context.DiskAlert = $true
      }
    } elseif ($cFree -gt ($boardDisk.boardAlertGb + $boardDisk.boardRecoveryGb)) {
      $Context.DiskAlert = $false
    }

    $Context.First = $false
    Save-BoardEventsState -Path $sf -State $st
  } catch {
    Write-BoardEvent -Path $out -UtcNow $nowUtc -Message "watcher error: $($_.Exception.Message)"
  }
}

if ($Library) { return }

$defaultBoardDir = Join-Path $PcRoot 'board'
if (-not $OutFile) { $OutFile = Join-Path $defaultBoardDir 'board_events_1203.txt' }
if (-not $StateFile) { $StateFile = Join-Path $defaultBoardDir 'board_events_1203_state.json' }
if (-not $CapFile) { $CapFile = Join-Path $defaultBoardDir 'queue_max_lanes.txt' }
if (-not $CapHoldFile) { $CapHoldFile = Join-Path $defaultBoardDir 'cap_hold_1203.txt' }
if (-not $QueueFile) { $QueueFile = Join-Path $defaultBoardDir 'queue_1202.txt' }
if (-not $DispatchLog) { $DispatchLog = Join-Path $defaultBoardDir 'lane_dispatch_1201.txt' }

$cfg = @{
  PcRoot = $PcRoot
  OutFile = $OutFile
  StateFile = $StateFile
  CapFile = $CapFile
  CapHoldFile = $CapHoldFile
  QueueFile = $QueueFile
  DispatchLog = $DispatchLog
  Repo = $Repo
  GhExe = $GhExe
  IdleMinutes = $IdleMinutes
  GpuIdleMinutes = $GpuIdleMinutes
  DropCooldownMinutes = $DropCooldownMinutes
  RecentFinishedMinutes = $RecentFinishedMinutes
}

$ctx = New-BoardEventsContext -StatePath $StateFile
if ($ctx.First) {
  Write-BoardEvent -Path $OutFile -Message 'watcher start'
}

while ($true) {
  Invoke-BoardEventsPass -Context $ctx -Config $cfg
  if ($Once) { break }
  Start-Sleep -Seconds $PollSeconds
}
