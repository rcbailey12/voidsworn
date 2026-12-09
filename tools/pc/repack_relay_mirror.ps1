# Issue 3515 (Board Dec 9 2026): small regular repacks of relay2-mirror.git.
# Replaces waiting until loose objects hit tens of GB (26-minute repack eating ~57 GB scratch on C:).
# Preserves every proven safety guard from board\repack_relay2_gap_1209.ps1 and adds PC stand-down + verification gates:
#   - reads git count-objects -v and triggers when loose size >= ThresholdMb (default 5120 MiB = 5 GiB)
#     OR loose count >= ThresholdCount (default 5000);
#   - obeys the Board pause file (gpu_go.txt first line "GPU not cleared: paused by the Board", fail closed if unreadable)
#     and a live gpu_solo claim (same fail-closed rules as janitor.ps1) at admission, under lock, and in the watchdog;
#   - requires queue\running empty (fail closed if missing or unreadable);
#   - requires free RAM >= MinFreeRamGb (default 10 GB) with a watchdog that stops cleanly below WatchdogRamGb (default 8 GB);
#   - requires target drive free >= max(MinDiskFloorGb, 2 * loose_gb + DiskSafetyMarginGb)
#     (default max(60 GB, 2 * loose_gb + 42 GB)) and watchdog stops below WatchdogDiskGb (default 40 GB);
#   - acquires the mirror writers' lock (<mirror>.lock) with a processStart owner record matching runner_common.ps1,
#     and refreshes git count-objects -v, free disk, free RAM, pause/solo, and queue\running under the lock before repacking;
#   - removes stale gc.pid ONLY when verified local and PID is dead or a confirmed non-git process (fail closed otherwise);
#   - default incremental mode runs git repack (without -d, keeping scratch at ~loose_gb), verifies every newly written pack
#     with git verify-pack -v <pack.idx>, and ONLY after verification succeeds runs git prune-packed (exit 0) and
#     git fsck --connectivity-only (exit 0);
#   - optional -FullRepack runs git repack -A -d (preserving unreachable objects from existing packs as loose objects)
#     and scales the disk gate to max(60 GB, 2 * (loose_gb + pack_gb) + 42 GB);
#   - unreachable objects are never pruned; if loose objects remain above trigger after repack, logs WARN and records the
#     post-repack count/size in a state file so repeated -Once runs skip until loose objects grow again;
#   - failed/stopped attempts clean only newly created temp packs.
# Supports -Once and -DryRun for scheduled runs and isolated TEMP fixture tests (PC_RUNNER_TEST=1).
param(
  [string]$PcRoot = '',
  [string]$MirrorPath = '',
  [string]$QueueRunningPath = '',
  [string]$LogPath = '',
  [string]$StatePath = '',
  [double]$ThresholdMb = 5120,
  [int]$ThresholdCount = 5000,
  [double]$MinFreeRamGb = 10,
  [double]$WatchdogRamGb = 8,
  [double]$MinDiskFloorGb = 60,
  [double]$DiskSafetyMarginGb = 42,
  [double]$WatchdogDiskGb = 40,
  [int]$MaxTries = 20,
  [int]$PollSeconds = 60,
  [int]$WatchdogSeconds = 20,
  [int]$CooldownSeconds = 300,
  [switch]$FullRepack,
  [switch]$Once,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$isUnix = ($PSVersionTable.Platform -eq 'Unix')
$isTest = ($env:PC_RUNNER_TEST -eq '1')

if (-not $PcRoot) {
  $PcRoot = Join-Path (Join-Path $env:USERPROFILE 'Downloads') 'voidsworn_test'
}
$PcRoot = [IO.Path]::GetFullPath($PcRoot).TrimEnd('\', '/')
if (-not $MirrorPath) { $MirrorPath = Join-Path $PcRoot 'relay2-mirror.git' }
$MirrorPath = [IO.Path]::GetFullPath($MirrorPath).TrimEnd('\', '/')
if (-not $QueueRunningPath) { $QueueRunningPath = Join-Path (Join-Path $PcRoot 'queue') 'running' }
$QueueRunningPath = [IO.Path]::GetFullPath($QueueRunningPath).TrimEnd('\', '/')
if (-not $LogPath) { $LogPath = Join-Path (Join-Path $PcRoot 'board') 'repack_relay_mirror.log' }
$LogPath = [IO.Path]::GetFullPath($LogPath)
if (-not $StatePath) { $StatePath = Join-Path (Join-Path $PcRoot 'board') 'repack_relay_mirror_state.json' }
$StatePath = [IO.Path]::GetFullPath($StatePath)

# Fail closed on invalid numeric parameters.
if ($ThresholdMb -le 0) { throw "ThresholdMb must be positive (got $ThresholdMb)" }
if ($ThresholdCount -lt 1) { throw "ThresholdCount must be >= 1 (got $ThresholdCount)" }
if ($MinFreeRamGb -le 0) { throw "MinFreeRamGb must be positive (got $MinFreeRamGb)" }
if ($WatchdogRamGb -le 0 -or $WatchdogRamGb -gt $MinFreeRamGb) {
  throw "WatchdogRamGb ($WatchdogRamGb) must be > 0 and <= MinFreeRamGb ($MinFreeRamGb)"
}
if ($MinDiskFloorGb -le 0) { throw "MinDiskFloorGb must be positive (got $MinDiskFloorGb)" }
if ($DiskSafetyMarginGb -lt 0) { throw "DiskSafetyMarginGb must be >= 0 (got $DiskSafetyMarginGb)" }
if ($WatchdogDiskGb -le 0) { throw "WatchdogDiskGb must be positive (got $WatchdogDiskGb)" }
if ($MaxTries -lt 1) { throw "MaxTries must be >= 1 (got $MaxTries)" }
if ($PollSeconds -lt 0) { throw "PollSeconds must be >= 0 (got $PollSeconds)" }
if ($WatchdogSeconds -lt 1) { throw "WatchdogSeconds must be >= 1 (got $WatchdogSeconds)" }
if ($CooldownSeconds -lt 0) { throw "CooldownSeconds must be >= 0 (got $CooldownSeconds)" }

$script:ramSeqIndex = 0
$script:diskSeqIndex = 0
$script:ramSeq = $null
$script:diskSeq = $null
if ($isTest -and $env:PC_TEST_REPACK_FREE_RAM_GB) {
  $script:ramSeq = @($env:PC_TEST_REPACK_FREE_RAM_GB -split ',')
}
if ($isTest -and $env:PC_TEST_REPACK_FREE_DISK_GB) {
  $script:diskSeq = @($env:PC_TEST_REPACK_FREE_DISK_GB -split ',')
}

function Resolve-GitExecutable {
  if ($isTest -and $env:PC_TEST_REPACK_GIT) {
    if (-not (Test-Path -LiteralPath $env:PC_TEST_REPACK_GIT -PathType Leaf)) {
      throw "PC_TEST_REPACK_GIT does not exist: $($env:PC_TEST_REPACK_GIT)"
    }
    return $env:PC_TEST_REPACK_GIT
  }
  $cmd = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cmd) { throw 'git executable not found on PATH' }
  return $cmd.Source
}

$script:gitExe = Resolve-GitExecutable

function Set-GitNonInteractiveEnv {
  $env:GIT_TERMINAL_PROMPT = '0'
  $env:GCM_INTERACTIVE = 'never'
  $env:GIT_ASKPASS = ''
  $env:SSH_ASKPASS = ''
  $env:SSH_ASKPASS_REQUIRE = 'never'
}
Set-GitNonInteractiveEnv

function Say([string]$Message) {
  $line = "$(([DateTime]::UtcNow).ToString('s'))Z $Message"
  Write-Output $line
  if ($LogPath) {
    try {
      $logDir = Split-Path -Parent $LogPath
      if ($logDir -and (Test-Path -LiteralPath $logDir -PathType Container)) {
        $dirItem = Get-Item -LiteralPath $logDir -Force -ErrorAction Stop
        if (-not ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
          if ((Test-Path -LiteralPath $LogPath)) {
            $logItem = Get-Item -LiteralPath $LogPath -Force -ErrorAction Stop
            if ($logItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
          }
          [IO.File]::AppendAllText($LogPath, $line + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
        }
      }
    } catch {
      # Logging failure must never override mirror safety decisions; stdout still has the line.
    }
  }
}

function Assert-PlainDirectory([string]$DirPath, [string]$Label) {
  if (-not (Test-Path -LiteralPath $DirPath -PathType Container)) {
    throw "$Label does not exist or is not a directory: $DirPath"
  }
  $item = Get-Item -LiteralPath $DirPath -Force -ErrorAction Stop
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "$Label is a symlink or junction (refused): $DirPath"
  }
  return $item
}

function Assert-BareMirror([string]$PathToMirror) {
  $null = Assert-PlainDirectory $PathToMirror 'mirror'
  $headPath = Join-Path $PathToMirror 'HEAD'
  if (-not (Test-Path -LiteralPath $headPath -PathType Leaf)) {
    throw "mirror HEAD is missing: $headPath"
  }
  $headItem = Get-Item -LiteralPath $headPath -Force -ErrorAction Stop
  if ($headItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "mirror HEAD is a reparse point (refused): $headPath"
  }
  $objectsPath = Join-Path $PathToMirror 'objects'
  $null = Assert-PlainDirectory $objectsPath 'mirror objects'
}

function Parse-DoubleInvariant([string]$Raw) {
  $trimmed = "$Raw".Trim()
  $val = 0.0
  $ok = [double]::TryParse($trimmed, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$val)
  if (-not $ok -or [double]::IsNaN($val) -or [double]::IsInfinity($val) -or $val -lt 0) {
    return $null
  }
  return $val
}

function Get-FreeRamGb {
  if ($isTest -and $null -ne $script:ramSeq) {
    $idx = [Math]::Min($script:ramSeqIndex, $script:ramSeq.Count - 1)
    $script:ramSeqIndex++
    return Parse-DoubleInvariant $script:ramSeq[$idx]
  }
  try {
    if (-not $isUnix) {
      $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
      if ($null -eq $os -or $null -eq $os.FreePhysicalMemory) { return $null }
      return ([double]$os.FreePhysicalMemory) / 1048576.0
    } else {
      if (-not (Test-Path -LiteralPath '/proc/meminfo' -PathType Leaf)) { return $null }
      $lines = [IO.File]::ReadAllLines('/proc/meminfo')
      foreach ($l in $lines) {
        if ($l -cmatch '\AMemAvailable:\s+([0-9]+)\s+kB\z') {
          return ([double]$Matches[1]) / 1048576.0
        }
      }
      return $null
    }
  } catch {
    return $null
  }
}

function Get-FreeDiskGb([string]$TargetPath) {
  if ($isTest -and $null -ne $script:diskSeq) {
    $idx = [Math]::Min($script:diskSeqIndex, $script:diskSeq.Count - 1)
    $script:diskSeqIndex++
    return Parse-DoubleInvariant $script:diskSeq[$idx]
  }
  try {
    $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($TargetPath))
    if (-not $root) { return $null }
    $drive = [IO.DriveInfo]::new($root)
    return ([double]$drive.AvailableFreeSpace) / 1073741824.0
  } catch {
    return $null
  }
}

function Test-BoardPaused([string]$RootDir) {
  $flagPath = Join-Path $RootDir 'gpu_go.txt'
  try {
    if (-not (Test-Path -LiteralPath $flagPath)) {
      return @{ Paused = $false; Reason = '' }
    }
    $item = Get-Item -LiteralPath $flagPath -Force -ErrorAction Stop
    if (($item -isnot [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      return @{ Paused = $true; Reason = "gpu_go.txt is not a plain file (fail closed): $flagPath" }
    }
    $reader = [IO.StreamReader]::new($flagPath, [Text.Encoding]::UTF8, $true)
    try {
      $firstLine = $reader.ReadLine()
    } finally {
      $reader.Dispose()
    }
    if ($null -ne $firstLine) {
      $clean = $firstLine.TrimStart([char]0xFEFF)
      if ($clean -match '^GPU not cleared: paused by the Board\b') {
        return @{ Paused = $true; Reason = 'Board pause active (gpu_go.txt)' }
      }
    }
    return @{ Paused = $false; Reason = '' }
  } catch {
    return @{ Paused = $true; Reason = "gpu_go.txt unreadable (fail closed): $($_.Exception.Message)" }
  }
}

function Test-GpuSoloActive([string]$RootDir) {
  $soloPath = Join-Path $RootDir 'gpu_solo'
  try {
    if (-not (Test-Path -LiteralPath $soloPath)) {
      return @{ Active = $false; Reason = '' }
    }
    $item = Get-Item -LiteralPath $soloPath -Force -ErrorAction Stop
    if (($item -isnot [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      return @{ Active = $true; Reason = "gpu_solo is not a plain file (fail closed): $soloPath" }
    }
    $raw = [IO.File]::ReadAllText($soloPath).Trim()
    if ($raw) {
      return @{ Active = $true; Reason = 'GPU solo claim active (gpu_solo)' }
    }
    return @{ Active = $false; Reason = '' }
  } catch {
    return @{ Active = $true; Reason = "gpu_solo unreadable (fail closed): $($_.Exception.Message)" }
  }
}

function Test-QueueRunningEmpty([string]$RunningDir) {
  try {
    if (-not (Test-Path -LiteralPath $RunningDir -PathType Container)) {
      return @{ Empty = $false; Reason = "queue\running missing: $RunningDir" }
    }
    $item = Get-Item -LiteralPath $RunningDir -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      return @{ Empty = $false; Reason = "queue\running is a reparse point: $RunningDir" }
    }
    $entries = @(Get-ChildItem -LiteralPath $RunningDir -Force -ErrorAction Stop)
    if ($entries.Count -gt 0) {
      return @{ Empty = $false; Reason = "queue\running busy ($($entries.Count) item(s))" }
    }
    return @{ Empty = $true; Reason = '' }
  } catch {
    return @{ Empty = $false; Reason = "queue\running unreadable: $($_.Exception.Message)" }
  }
}

function Format-WinArg([string]$Arg) {
  if ($null -eq $Arg -or $Arg.Length -eq 0) { return '""' }
  if ($Arg -notmatch '[\s"]') { return $Arg }
  $sb = New-Object System.Text.StringBuilder
  $null = $sb.Append('"')
  $slashes = 0
  for ($i = 0; $i -lt $Arg.Length; $i++) {
    $c = $Arg[$i]
    if ($c -eq '\') {
      $slashes++
    } elseif ($c -eq '"') {
      $null = $sb.Append('\', $slashes * 2 + 1)
      $null = $sb.Append('"')
      $slashes = 0
    } else {
      if ($slashes -gt 0) { $null = $sb.Append('\', $slashes); $slashes = 0 }
      $null = $sb.Append($c)
    }
  }
  if ($slashes -gt 0) { $null = $sb.Append('\', $slashes * 2) }
  $null = $sb.Append('"')
  return $sb.ToString()
}

function Invoke-GitCapture([string[]]$GitArgs) {
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  $PSNativeCommandUseErrorActionPreference = $false
  try {
    $capOut = @()
    $capCode = $null
    $merged = @(. {
      $capOut = @(& $script:gitExe @GitArgs)
      $capCode = $LASTEXITCODE
    } 2>&1)
    $stdout = @($capOut | ForEach-Object { [string]$_ })
    $stderr = @($merged | ForEach-Object { [string]$_ })
    if ($null -eq $capCode) { $capCode = 1 }
    return @{ Stdout = $stdout; Stderr = $stderr; Code = [int]$capCode }
  } finally {
    $ErrorActionPreference = $prevPref
  }
}

function Invoke-GitVerifyPack([string]$PathToMirror, [string]$IdxPath) {
  $verifyArgs = @('-C', $PathToMirror, 'verify-pack', '-v', $IdxPath)
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $script:gitExe
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  if (-not $isUnix) {
    $psi.Arguments = (@($verifyArgs | ForEach-Object { Format-WinArg $_ })) -join ' '
  } else {
    foreach ($a in $verifyArgs) { $null = $psi.ArgumentList.Add($a) }
  }
  $proc = New-Object Diagnostics.Process
  $proc.StartInfo = $psi
  if (-not $proc.Start()) {
    throw 'failed to start git verify-pack process'
  }
  try {
    try { $proc.PriorityClass = [Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    $outText = if ($stdoutTask.Wait(10000)) { $stdoutTask.Result } else { '' }
    $errText = if ($stderrTask.Wait(10000)) { $stderrTask.Result } else { '' }
    return @{
      Code = [int]$proc.ExitCode
      Stdout = $outText
      Stderr = $errText
    }
  } finally {
    try { $proc.Dispose() } catch { }
  }
}

function Read-CountObjects([string]$PathToMirror) {
  $res = Invoke-GitCapture @('-C', $PathToMirror, 'count-objects', '-v')
  if ($res.Code -ne 0) {
    $detail = (($res.Stderr + $res.Stdout) | Select-Object -First 5) -join ' | '
    throw "git count-objects -v failed (exit $($res.Code)): $detail"
  }
  $map = @{}
  foreach ($line in $res.Stdout) {
    if ($line -cmatch '\A([a-z-]+):\s*([0-9]+)\s*\z') {
      $map[$Matches[1]] = [long]$Matches[2]
    }
  }
  if (-not $map.ContainsKey('count') -or -not $map.ContainsKey('size')) {
    throw 'git count-objects -v output missing count or size'
  }
  $count = [long]$map['count']
  $sizeKiB = [long]$map['size']
  $packs = if ($map.ContainsKey('packs')) { [long]$map['packs'] } else { 0L }
  $inPack = if ($map.ContainsKey('in-pack')) { [long]$map['in-pack'] } else { 0L }
  $sizePackKiB = if ($map.ContainsKey('size-pack')) { [long]$map['size-pack'] } else { 0L }
  return [pscustomobject]@{
    Count = $count
    SizeKiB = $sizeKiB
    LooseMiB = ($sizeKiB / 1024.0)
    LooseGiB = ($sizeKiB / 1048576.0)
    Packs = $packs
    InPack = $inPack
    SizePackKiB = $sizePackKiB
    PackGiB = ($sizePackKiB / 1048576.0)
  }
}

function Compare-NormalizedPaths([string]$PathA, [string]$PathB) {
  $normA = [IO.Path]::GetFullPath($PathA).TrimEnd('\', '/')
  $normB = [IO.Path]::GetFullPath($PathB).TrimEnd('\', '/')
  $cmp = if ($isUnix) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  return $normA.Equals($normB, $cmp)
}

function Read-UnreachableGuardState([string]$PathToState, [string]$ExpectedMirror) {
  if (-not $PathToState) { return $null }
  try {
    if (-not (Test-Path -LiteralPath $PathToState)) { return $null }
    $item = Get-Item -LiteralPath $PathToState -Force -ErrorAction Stop
    if (($item -isnot [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      return $null
    }
    $raw = [IO.File]::ReadAllText($PathToState)
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    $obj = $raw | ConvertFrom-Json
    if (-not $obj -or -not $obj.mirror) { return $null }
    if (-not (Compare-NormalizedPaths ([string]$obj.mirror) $ExpectedMirror)) { return $null }
    if ($null -eq $obj.afterCount -or $null -eq $obj.afterSizeKiB) { return $null }
    $afterCount = [long]$obj.afterCount
    $afterSizeKiB = [long]$obj.afterSizeKiB
    if ($afterCount -lt 0 -or $afterSizeKiB -lt 0) { return $null }
    return [pscustomobject]@{
      AfterCount = $afterCount
      AfterSizeKiB = $afterSizeKiB
      RecordedUtc = [string]$obj.recordedUtc
    }
  } catch {
    return $null
  }
}

function Write-UnreachableGuardState([string]$PathToState, [string]$PathToMirror, $AfterStats) {
  if (-not $PathToState) { return }
  try {
    $stateDir = Split-Path -Parent $PathToState
    if (-not $stateDir -or -not (Test-Path -LiteralPath $stateDir -PathType Container)) { return }
    $dirItem = Get-Item -LiteralPath $stateDir -Force -ErrorAction Stop
    if ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
    if ((Test-Path -LiteralPath $PathToState)) {
      $item = Get-Item -LiteralPath $PathToState -Force -ErrorAction Stop
      if (($item -isnot [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    }
    $payload = @{
      mirror = $PathToMirror
      afterCount = [long]$AfterStats.Count
      afterSizeKiB = [long]$AfterStats.SizeKiB
      thresholdMb = $ThresholdMb
      thresholdCount = $ThresholdCount
      recordedUtc = ([DateTime]::UtcNow).ToString('o')
    }
    [IO.File]::WriteAllText($PathToState, ($payload | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
  } catch {
    Say "WARN: could not write unreachable-loose guard state ($PathToState): $($_.Exception.Message)"
  }
}

function Clear-UnreachableGuardState([string]$PathToState, [string]$ExpectedMirror) {
  if (-not $PathToState) { return }
  try {
    if (-not (Test-Path -LiteralPath $PathToState)) { return }
    $item = Get-Item -LiteralPath $PathToState -Force -ErrorAction Stop
    if (($item -isnot [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
    $existing = Read-UnreachableGuardState $PathToState $ExpectedMirror
    if ($null -ne $existing) {
      Remove-Item -LiteralPath $PathToState -Force -ErrorAction SilentlyContinue
    }
  } catch { }
}

function Get-LocalHostNames {
  $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($candidate in @($env:COMPUTERNAME, [Environment]::MachineName)) {
    if ($candidate) { $null = $names.Add($candidate.Trim()) }
  }
  try {
    $dns = [Net.Dns]::GetHostName()
    if ($dns) {
      $null = $names.Add($dns.Trim())
      $short = ($dns.Trim() -split '\.')[0]
      if ($short) { $null = $names.Add($short) }
    }
  } catch { }
  return $names
}

function Get-PidState([int]$ProcessId) {
  if ($isTest -and $env:PC_TEST_REPACK_PID_STATE) {
    if ($env:PC_TEST_REPACK_PID_STATE -cmatch '\A(dead|live-git|live-nongit|unknown):([0-9]+)(?::(.+))?\z') {
      if ([int]$Matches[2] -eq $ProcessId) {
        $st = $Matches[1]
        $nm = if ($Matches[3]) { $Matches[3] } else { '' }
        return @{ State = $st; Name = $nm; Reason = "test override $st" }
      }
    }
  }
  $proc = $null
  try {
    $proc = [Diagnostics.Process]::GetProcessById($ProcessId)
  } catch [ArgumentException] {
    return @{ State = 'dead'; Name = ''; Reason = 'process not running' }
  } catch {
    return @{ State = 'unknown'; Name = ''; Reason = $_.Exception.Message }
  }
  try {
    $name = $proc.ProcessName
    if ([string]::IsNullOrWhiteSpace($name)) {
      return @{ State = 'unknown'; Name = ''; Reason = 'empty process name' }
    }
    if ($name -match '^(?i)git(?:\.exe)?$|^(?i)git-') {
      return @{ State = 'live-git'; Name = $name; Reason = "live git process ($name)" }
    }
    return @{ State = 'live-nongit'; Name = $name; Reason = "non-git process ($name)" }
  } catch [InvalidOperationException] {
    # Process exited between GetProcessById and reading ProcessName.
    return @{ State = 'dead'; Name = ''; Reason = 'process exited' }
  } catch {
    return @{ State = 'unknown'; Name = ''; Reason = $_.Exception.Message }
  } finally {
    if ($proc) { try { $proc.Dispose() } catch { } }
  }
}

function Inspect-GcPid([string]$PathToMirror) {
  $gcPidPath = Join-Path $PathToMirror 'gc.pid'
  if (-not (Test-Path -LiteralPath $gcPidPath)) {
    return @{ Action = 'none'; Path = $gcPidPath; Detail = '' }
  }
  $item = Get-Item -LiteralPath $gcPidPath -Force -ErrorAction Stop
  if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($item -isnot [IO.FileInfo])) {
    return @{ Action = 'fail'; Path = $gcPidPath; Detail = 'gc.pid is a reparse point or not a plain file' }
  }
  $raw = ''
  try {
    $raw = [IO.File]::ReadAllText($gcPidPath).Trim()
  } catch {
    return @{ Action = 'fail'; Path = $gcPidPath; Detail = "gc.pid unreadable: $($_.Exception.Message)" }
  }
  if ($raw -cnotmatch '\A([1-9][0-9]{0,9})(?:\s+(\S+))?\z') {
    return @{ Action = 'fail'; Path = $gcPidPath; Detail = "gc.pid has unexpected format: '$raw'" }
  }
  $pidNum = [int]$Matches[1]
  $pidHost = if ($Matches[2]) { $Matches[2] } else { '' }
  if ($pidHost) {
    $localHosts = Get-LocalHostNames
    $hostMatch = $localHosts.Contains($pidHost) -or $localHosts.Contains(($pidHost -split '\.')[0])
    if (-not $hostMatch) {
      return @{ Action = 'fail'; Path = $gcPidPath; Detail = "gc.pid names another host ($pidHost, pid=$pidNum); refusing to remove" }
    }
  }
  $state = Get-PidState $pidNum
  switch ($state.State) {
    'dead' {
      return @{ Action = 'remove'; Path = $gcPidPath; Pid = $pidNum; Detail = "stale gc.pid (pid=$pidNum, $($state.Reason))" }
    }
    'live-nongit' {
      return @{ Action = 'remove'; Path = $gcPidPath; Pid = $pidNum; Detail = "stale gc.pid (pid=$pidNum, $($state.Reason))" }
    }
    'live-git' {
      return @{ Action = 'hold'; Path = $gcPidPath; Pid = $pidNum; Detail = "active gc.pid (pid=$pidNum, $($state.Reason))" }
    }
    default {
      return @{ Action = 'hold'; Path = $gcPidPath; Pid = $pidNum; Detail = "unverified gc.pid (pid=$pidNum, $($state.Reason)); keeping" }
    }
  }
}

function Get-MirrorProcessStart([int]$ProcessId) {
  # Match runner_common.ps1 Get-MirrorProcessStart so Read-MirrorLockOwner recognizes this owner record.
  if ($isUnix -and (Test-Path -LiteralPath "/proc/$ProcessId/stat" -PathType Leaf) -and (Test-Path -LiteralPath '/proc/sys/kernel/random/boot_id' -PathType Leaf)) {
    $stat = [IO.File]::ReadAllText("/proc/$ProcessId/stat")
    $fields = $stat.Substring($stat.LastIndexOf(')') + 2) -split ' '
    if ($fields[0] -in @('Z', 'X') -or $fields[19] -notmatch '\A[0-9]+\z') { throw 'no live process start tick' }
    $boot = [IO.File]::ReadAllText('/proc/sys/kernel/random/boot_id').Trim()
    return "$boot/$($fields[19])"
  }
  return [string](Get-Process -Id $ProcessId -ErrorAction Stop).StartTime.ToUniversalTime().Ticks
}

function Try-AcquireMirrorLock([string]$PathToMirror, [string]$CommandLabel = 'incremental relay mirror repack') {
  $lockPath = "$PathToMirror.lock"
  $ownerPath = "$PathToMirror.lock.owner"
  foreach ($p in @($lockPath, $ownerPath)) {
    if ((Test-Path -LiteralPath $p)) {
      $item = Get-Item -LiteralPath $p -Force -ErrorAction Stop
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "mirror lock path is a reparse point (refused): $p"
      }
    }
  }
  $stream = $null
  try {
    $stream = [IO.File]::Open($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
  } catch [IO.IOException] {
    return $null
  }
  try {
    $owner = @{
      pid = $PID
      processStart = Get-MirrorProcessStart $PID
      job = 'repack_relay_mirror'
      command = $CommandLabel -replace '[\r\n]', ' '
      since = ([DateTime]::UtcNow).ToString('o')
    }
    [IO.File]::WriteAllText($ownerPath, ($owner | ConvertTo-Json -Compress), [Text.UTF8Encoding]::new($false))
    $lease = [pscustomobject]@{ Stream = $stream; OwnerPath = $ownerPath }
    $lease | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
      try { [IO.File]::WriteAllText($this.OwnerPath, '', [Text.UTF8Encoding]::new($false)) } catch { }
      finally { $this.Stream.Dispose() }
    }
    return $lease
  } catch {
    $stream.Dispose()
    throw
  }
}

function Get-PackIdxNames([string]$PathToMirror) {
  $packDir = Join-Path (Join-Path $PathToMirror 'objects') 'pack'
  if (-not (Test-Path -LiteralPath $packDir -PathType Container)) { return @() }
  $item = Get-Item -LiteralPath $packDir -Force -ErrorAction Stop
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "mirror objects/pack is a reparse point (refused): $packDir"
  }
  $names = @(Get-ChildItem -LiteralPath $packDir -File -Force -ErrorAction Stop |
    Where-Object {
      -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
      ($_.Name -clike 'pack-*.idx')
    } | ForEach-Object { $_.Name })
  return $names
}

function Get-TempPackNames([string]$PathToMirror) {
  $packDir = Join-Path (Join-Path $PathToMirror 'objects') 'pack'
  if (-not (Test-Path -LiteralPath $packDir -PathType Container)) { return @() }
  $item = Get-Item -LiteralPath $packDir -Force -ErrorAction Stop
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "mirror objects/pack is a reparse point (refused): $packDir"
  }
  $names = @(Get-ChildItem -LiteralPath $packDir -File -Force -ErrorAction Stop |
    Where-Object {
      -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
      ($_.Name -clike 'tmp_pack_*' -or $_.Name -clike '.tmp-*')
    } | ForEach-Object { $_.Name })
  return $names
}

function Remove-NewTempPacks([string]$PathToMirror, [string[]]$BeforeNames) {
  $beforeSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($n in @($BeforeNames)) { if ($n) { $null = $beforeSet.Add($n) } }
  $packDir = Join-Path (Join-Path $PathToMirror 'objects') 'pack'
  if (-not (Test-Path -LiteralPath $packDir -PathType Container)) { return 0 }
  $dirItem = Get-Item -LiteralPath $packDir -Force -ErrorAction SilentlyContinue
  if (-not $dirItem -or ($dirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return 0 }
  $removed = 0
  foreach ($file in @(Get-ChildItem -LiteralPath $packDir -File -Force -ErrorAction SilentlyContinue)) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if (-not ($file.Name -clike 'tmp_pack_*' -or $file.Name -clike '.tmp-*')) { continue }
    if ($beforeSet.Contains($file.Name)) { continue }
    try {
      Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
      $removed++
      Say "cleaned temporary pack file: $($file.Name)"
    } catch {
      Say "could not remove temporary pack file $($file.Name): $($_.Exception.Message)"
    }
  }
  return $removed
}

function Get-DescendantPids([int]$RootPid) {
  $result = [Collections.Generic.List[int]]::new()
  $seen = [Collections.Generic.HashSet[int]]::new()
  $null = $seen.Add($RootPid)
  $byParent = @{}
  try {
    if (-not $isUnix) {
      foreach ($p in @(Get-CimInstance -ClassName Win32_Process -Property ProcessId,ParentProcessId -ErrorAction Stop)) {
        $ppid = [int]$p.ParentProcessId
        if (-not $byParent.ContainsKey($ppid)) { $byParent[$ppid] = [Collections.Generic.List[int]]::new() }
        $byParent[$ppid].Add([int]$p.ProcessId)
      }
    } else {
      $psOut = @(& ps -eo pid=,ppid= 2>$null)
      foreach ($line in $psOut) {
        if ($line -match '^\s*([0-9]+)\s+([0-9]+)\s*$') {
          $child = [int]$Matches[1]; $ppid = [int]$Matches[2]
          if (-not $byParent.ContainsKey($ppid)) { $byParent[$ppid] = [Collections.Generic.List[int]]::new() }
          $byParent[$ppid].Add($child)
        }
      }
    }
  } catch { }
  $queue = [Collections.Generic.Queue[int]]::new()
  $queue.Enqueue($RootPid)
  while ($queue.Count -gt 0) {
    $cur = $queue.Dequeue()
    if ($byParent.ContainsKey($cur)) {
      foreach ($c in $byParent[$cur]) {
        if ($seen.Add($c)) {
          $result.Add($c)
          $queue.Enqueue($c)
        }
      }
    }
  }
  return $result.ToArray()
}

function Stop-OwnedProcessTree([Diagnostics.Process]$Proc) {
  if (-not $Proc) { return }
  $rootId = $Proc.Id
  $descendants = @(Get-DescendantPids $rootId)
  # Stop descendants first, then root, targeting ONLY processes descended from our spawned child.
  for ($i = $descendants.Count - 1; $i -ge 0; $i--) {
    try { Stop-Process -Id $descendants[$i] -Force -ErrorAction SilentlyContinue } catch { }
  }
  try {
    if (-not $Proc.HasExited) { Stop-Process -Id $rootId -Force -ErrorAction SilentlyContinue }
  } catch { }
  try { $null = $Proc.WaitForExit(5000) } catch { }
}

function Start-RepackProcess([string]$PathToMirror, [switch]$Full) {
  # Routine incremental mode packs WITHOUT -d so git verify-pack -v checks every new pack before git prune-packed deletes loose copies.
  # -FullRepack uses -A -d so unreachable objects in existing packs are loosened rather than dropped.
  $repackFlags = if ($Full) { @('repack', '-A', '-d') } else { @('repack') }
  $repackArgs = @(
    '-C', $PathToMirror,
    '-c', 'pack.threads=1',
    '-c', 'pack.window=0',
    '-c', 'pack.windowMemory=256m',
    '-c', 'pack.deltaCacheSize=64m',
    '-c', 'core.bigFileThreshold=8m'
  ) + $repackFlags
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $script:gitExe
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  if (-not $isUnix) {
    $psi.Arguments = (@($repackArgs | ForEach-Object { Format-WinArg $_ })) -join ' '
  } else {
    foreach ($a in $repackArgs) { $null = $psi.ArgumentList.Add($a) }
  }
  $proc = New-Object Diagnostics.Process
  $proc.StartInfo = $psi
  if (-not $proc.Start()) {
    throw 'failed to start git repack process'
  }
  try { $proc.PriorityClass = [Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
  $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
  $stderrTask = $proc.StandardError.ReadToEndAsync()
  return @{ Process = $proc; StdoutTask = $stdoutTask; StderrTask = $stderrTask }
}

function Wait-StepSleep([int]$Seconds) {
  if ($Seconds -le 0) { return }
  if ($isTest -and $env:PC_TEST_REPACK_SLEEP_MS -match '\A[0-9]{1,5}\z') {
    Start-Sleep -Milliseconds ([int]$env:PC_TEST_REPACK_SLEEP_MS)
    return
  }
  Start-Sleep -Seconds $Seconds
}

function Get-GateHoldReason([string]$RootDir, [string]$RunningDir, [string]$PathToMirror, [double]$RequiredDiskGb, [double]$ScratchBaseGb, [ref]$OutFreeRamGb, [ref]$OutFreeDiskGb) {
  $pauseCheck = Test-BoardPaused $RootDir
  if ($pauseCheck.Paused) { return $pauseCheck.Reason }

  $soloCheck = Test-GpuSoloActive $RootDir
  if ($soloCheck.Active) { return $soloCheck.Reason }

  $qCheck = Test-QueueRunningEmpty $RunningDir
  if (-not $qCheck.Empty) { return $qCheck.Reason }

  $ram = Get-FreeRamGb
  $OutFreeRamGb.Value = $ram
  if ($null -eq $ram) { return 'free RAM unreadable (fail closed)' }
  if ($ram -lt $MinFreeRamGb) {
    return ("free RAM {0:N2} GB < {1:N2} GB" -f $ram, $MinFreeRamGb)
  }

  $disk = Get-FreeDiskGb $PathToMirror
  $OutFreeDiskGb.Value = $disk
  if ($null -eq $disk) { return 'free disk unreadable (fail closed)' }
  if ($disk -lt $RequiredDiskGb) {
    return ("free disk {0:N2} GB < {1:N2} GB (max({2:N1}, 2 * {3:N3} + {4:N1}))" -f `
      $disk, $RequiredDiskGb, $MinDiskFloorGb, $ScratchBaseGb, $DiskSafetyMarginGb)
  }

  return ''
}

# ---- Main execution ----
try {
  Assert-BareMirror $MirrorPath
} catch {
  Say "FAIL: $($_.Exception.Message)"
  exit 1
}

try {
  $initialStats = Read-CountObjects $MirrorPath
} catch {
  Say "FAIL: $($_.Exception.Message)"
  exit 1
}

$overSize = ($initialStats.LooseMiB -ge $ThresholdMb)
$overCount = ($initialStats.Count -ge $ThresholdCount)
if (-not $overSize -and -not $overCount) {
  if (-not $DryRun) { Clear-UnreachableGuardState $StatePath $MirrorPath }
  Say ("SKIP: below threshold (loose count={0} < {1}, loose size={2:N2} MiB < {3:N2} MiB, packs={4})" -f `
    $initialStats.Count, $ThresholdCount, $initialStats.LooseMiB, $ThresholdMb, $initialStats.Packs)
  exit 0
}

if (-not $FullRepack) {
  $initialGuard = Read-UnreachableGuardState $StatePath $MirrorPath
  if ($null -ne $initialGuard -and $initialStats.Count -le $initialGuard.AfterCount -and $initialStats.SizeKiB -le $initialGuard.AfterSizeKiB) {
    Say ("SKIP: unreachable-loose guard active (loose count={0} <= baseline {1}, size={2} KiB <= baseline {3} KiB; waiting for loose objects to grow)" -f `
      $initialStats.Count, $initialGuard.AfterCount, $initialStats.SizeKiB, $initialGuard.AfterSizeKiB)
    exit 0
  }
}

$triggerWhy = @()
if ($overSize) { $triggerWhy += ("size {0:N2} MiB >= {1:N2} MiB" -f $initialStats.LooseMiB, $ThresholdMb) }
if ($overCount) { $triggerWhy += ("count {0} >= {1}" -f $initialStats.Count, $ThresholdCount) }
Say ("repack needed ({0}): mirror={1}, packs={2}, in-pack={3}" -f ($triggerWhy -join '; '), $MirrorPath, $initialStats.Packs, $initialStats.InPack)

$attempts = if ($Once) { 1 } else { $MaxTries }
$useInitialOnFirstPoll = $true

for ($try = 1; $try -le $attempts; $try++) {
  # Wait for a clean gap (in -Once mode, check once and return immediately on hold).
  $stats = $null
  $requiredDiskGb = $MinDiskFloorGb
  $freeRamGb = $null
  $freeDiskGb = $null

  while ($true) {
    if ($useInitialOnFirstPoll) {
      $stats = $initialStats
      $useInitialOnFirstPoll = $false
    } else {
      try {
        $stats = Read-CountObjects $MirrorPath
      } catch {
        Say "FAIL: $($_.Exception.Message)"
        exit 1
      }
    }
    if ($stats.LooseMiB -lt $ThresholdMb -and $stats.Count -lt $ThresholdCount) {
      if (-not $DryRun) { Clear-UnreachableGuardState $StatePath $MirrorPath }
      Say ("SKIP: below threshold on recheck (loose count={0} < {1}, loose size={2:N2} MiB < {3:N2} MiB)" -f `
        $stats.Count, $ThresholdCount, $stats.LooseMiB, $ThresholdMb)
      exit 0
    }
    if (-not $FullRepack) {
      $pollGuard = Read-UnreachableGuardState $StatePath $MirrorPath
      if ($null -ne $pollGuard -and $stats.Count -le $pollGuard.AfterCount -and $stats.SizeKiB -le $pollGuard.AfterSizeKiB) {
        Say ("SKIP: unreachable-loose guard active on recheck (loose count={0} <= baseline {1}, size={2} KiB <= baseline {3} KiB)" -f `
          $stats.Count, $pollGuard.AfterCount, $stats.SizeKiB, $pollGuard.AfterSizeKiB)
        exit 0
      }
    }

    $scratchBaseGb = if ($FullRepack) { $stats.LooseGiB + $stats.PackGiB } else { $stats.LooseGiB }
    $requiredDiskGb = [Math]::Max($MinDiskFloorGb, 2.0 * $scratchBaseGb + $DiskSafetyMarginGb)
    $freeRamGb = $null
    $freeDiskGb = $null
    $holdReason = Get-GateHoldReason $PcRoot $QueueRunningPath $MirrorPath $requiredDiskGb $scratchBaseGb ([ref]$freeRamGb) ([ref]$freeDiskGb)

    if (-not $holdReason) {
      $gcPre = Inspect-GcPid $MirrorPath
      if ($gcPre.Action -eq 'fail') {
        Say "FAIL: $($gcPre.Detail)"
        exit 1
      } elseif ($gcPre.Action -eq 'hold') {
        $holdReason = $gcPre.Detail
      }
    }

    if (-not $holdReason) { break }
    Say "HOLD: $holdReason"
    if ($Once) { exit 0 }
    Wait-StepSleep $PollSeconds
  }

  if ($DryRun) {
    $gcDry = Inspect-GcPid $MirrorPath
    if ($gcDry.Action -eq 'remove') {
      Say "DRY-RUN: would remove $($gcDry.Detail)"
    }
    $dryMode = if ($FullRepack) { 'full (-A -d)' } else { 'incremental (verify-pack before prune-packed)' }
    Say ("DRY-RUN: would run {0} repack on {1} (loose count={2}, size={3:N2} MiB, RAM={4:N2} GB >= {5:N2} GB, disk={6:N2} GB >= {7:N2} GB)" -f `
      $dryMode, $MirrorPath, $stats.Count, $stats.LooseMiB, $freeRamGb, $MinFreeRamGb, $freeDiskGb, $requiredDiskGb)
    exit 0
  }

  $lease = $null
  $needPollWait = $false
  $tripped = $false
  $lockCommandLabel = if ($FullRepack) { 'full relay mirror repack (-A -d)' } else { 'incremental relay mirror repack' }
  try {
    try {
      $lease = Try-AcquireMirrorLock $MirrorPath $lockCommandLabel
    } catch {
      Say "FAIL: $($_.Exception.Message)"
      exit 1
    }
    if (-not $lease) {
      Say "HOLD: mirror writer lock busy ($MirrorPath.lock)"
      if ($Once) { exit 0 }
      $needPollWait = $true
    }

    if (-not $needPollWait) {
      # Refresh loose stats, pause/solo, queue\running, RAM, disk, and gc.pid under the mirror writer lock before mutating anything.
      try {
        $stats = Read-CountObjects $MirrorPath
      } catch {
        Say "FAIL: $($_.Exception.Message)"
        exit 1
      }
      if ($stats.LooseMiB -lt $ThresholdMb -and $stats.Count -lt $ThresholdCount) {
        Clear-UnreachableGuardState $StatePath $MirrorPath
        Say ("SKIP: below threshold under lock (loose count={0} < {1}, loose size={2:N2} MiB < {3:N2} MiB)" -f `
          $stats.Count, $ThresholdCount, $stats.LooseMiB, $ThresholdMb)
        exit 0
      }
      if (-not $FullRepack) {
        $lockedGuard = Read-UnreachableGuardState $StatePath $MirrorPath
        if ($null -ne $lockedGuard -and $stats.Count -le $lockedGuard.AfterCount -and $stats.SizeKiB -le $lockedGuard.AfterSizeKiB) {
          Say ("SKIP: unreachable-loose guard active under lock (loose count={0} <= baseline {1}, size={2} KiB <= baseline {3} KiB)" -f `
            $stats.Count, $lockedGuard.AfterCount, $stats.SizeKiB, $lockedGuard.AfterSizeKiB)
          exit 0
        }
      }

      $scratchBaseGb = if ($FullRepack) { $stats.LooseGiB + $stats.PackGiB } else { $stats.LooseGiB }
      $requiredDiskGb = [Math]::Max($MinDiskFloorGb, 2.0 * $scratchBaseGb + $DiskSafetyMarginGb)
      $freeRamGb = $null
      $freeDiskGb = $null
      $lockedHold = Get-GateHoldReason $PcRoot $QueueRunningPath $MirrorPath $requiredDiskGb $scratchBaseGb ([ref]$freeRamGb) ([ref]$freeDiskGb)
      if ($lockedHold) {
        Say "HOLD: $lockedHold (under lock)"
        if ($Once) { exit 0 }
        $needPollWait = $true
      }
    }

    if (-not $needPollWait) {
      $gcCheck = Inspect-GcPid $MirrorPath
      if ($gcCheck.Action -eq 'fail') {
        Say "FAIL: $($gcCheck.Detail)"
        exit 1
      } elseif ($gcCheck.Action -eq 'hold') {
        Say "HOLD: $($gcCheck.Detail)"
        if ($Once) { exit 0 }
        $needPollWait = $true
      } elseif ($gcCheck.Action -eq 'remove') {
        if ((Test-Path -LiteralPath $gcCheck.Path -PathType Leaf)) {
          $gcItem = Get-Item -LiteralPath $gcCheck.Path -Force -ErrorAction Stop
          if ($gcItem.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            Say 'FAIL: gc.pid became a reparse point before removal; refusing'
            exit 1
          }
          Remove-Item -LiteralPath $gcCheck.Path -Force -ErrorAction Stop
          Say "removed $($gcCheck.Detail)"
        }
      }
    }

    if (-not $needPollWait) {
      $modeLabel = if ($FullRepack) { 'full (-A -d)' } else { 'incremental' }
      $tempBefore = @(Get-TempPackNames $MirrorPath)
      $packsBefore = @(Get-PackIdxNames $MirrorPath)
      $beforePackSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      foreach ($p in $packsBefore) { if ($p) { $null = $beforePackSet.Add($p) } }

      Say ("try {0}: start {1} repack (loose count={2}, size={3:N2} MiB, RAM={4:N2} GB, disk={5:N2} GB, need disk>={6:N2} GB)" -f `
        $try, $modeLabel, $stats.Count, $stats.LooseMiB, $freeRamGb, $freeDiskGb, $requiredDiskGb)

      $started = Start-RepackProcess $MirrorPath -Full:$FullRepack
      $proc = $started.Process
      $tripReason = ''
      $wdMs = if ($isTest -and $env:PC_TEST_REPACK_WATCHDOG_MS -match '\A[0-9]{1,5}\z') {
        [Math]::Max(20, [int]$env:PC_TEST_REPACK_WATCHDOG_MS)
      } else {
        $WatchdogSeconds * 1000
      }

      try {
        while (-not $proc.HasExited) {
          if ($proc.WaitForExit($wdMs)) { break }
          $wdPause = Test-BoardPaused $PcRoot
          $wdSolo = Test-GpuSoloActive $PcRoot
          if ($wdPause.Paused) {
            $tripped = $true
            $tripReason = $wdPause.Reason
          } elseif ($wdSolo.Active) {
            $tripped = $true
            $tripReason = $wdSolo.Reason
          } else {
            $curRam = Get-FreeRamGb
            $curDisk = Get-FreeDiskGb $MirrorPath
            if ($null -eq $curRam -or $null -eq $curDisk) {
              $tripped = $true
              $tripReason = 'RAM or disk unreadable during repack (fail closed)'
            } elseif ($curRam -lt $WatchdogRamGb -or $curDisk -lt $WatchdogDiskGb) {
              $tripped = $true
              $tripReason = ("RAM {0:N2} GB (floor {1:N2} GB), disk {2:N2} GB (floor {3:N2} GB)" -f `
                $curRam, $WatchdogRamGb, $curDisk, $WatchdogDiskGb)
            }
          }
          if ($tripped) {
            Stop-OwnedProcessTree $proc
            Wait-StepSleep 2
            $null = Remove-NewTempPacks $MirrorPath $tempBefore
            Say "try ${try}: STOPPED by watchdog ($tripReason)"
            break
          }
        }

        if ($tripped) {
          if ($Once) { exit 2 }
        } else {
          $proc.WaitForExit()
          $repackExit = $proc.ExitCode
          $repackOut = ''
          $repackErr = ''
          if ($started.StdoutTask.Wait(3000)) { $repackOut = $started.StdoutTask.Result }
          if ($started.StderrTask.Wait(3000)) { $repackErr = $started.StderrTask.Result }
          Say "try ${try}: repack exit $repackExit"
          if ($repackExit -ne 0) {
            $null = Remove-NewTempPacks $MirrorPath $tempBefore
            $detail = (("$repackErr`n$repackOut" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 5) -join ' | ')
            $repackCmd = if ($FullRepack) { 'git repack -A -d' } else { 'git repack' }
            Say "FAIL: $repackCmd exited $repackExit ($detail)"
            exit 1
          }

          $postPause = Test-BoardPaused $PcRoot
          $postSolo = Test-GpuSoloActive $PcRoot
          if ($postPause.Paused -or $postSolo.Active) {
            $postReason = if ($postPause.Paused) { $postPause.Reason } else { $postSolo.Reason }
            $tripped = $true
            Say "try ${try}: STOPPED before verify-pack/prune-packed/fsck ($postReason)"
            if ($Once) { exit 2 }
          } else {
            # Verify every newly written pack BEFORE pruning loose copies.
            $packsAfter = @(Get-PackIdxNames $MirrorPath)
            $newPackIdxs = @($packsAfter | Where-Object { -not $beforePackSet.Contains($_) })
            $packDir = Join-Path (Join-Path $MirrorPath 'objects') 'pack'
            $verifiedPacks = 0
            foreach ($idxName in $newPackIdxs) {
              $idxPath = Join-Path $packDir $idxName
              $vpRes = Invoke-GitVerifyPack $MirrorPath $idxPath
              Say "try ${try}: verify-pack $idxName exit $($vpRes.Code)"
              if ($vpRes.Code -ne 0) {
                $vpDetail = (("$($vpRes.Stderr)`n$($vpRes.Stdout)" -split '\r?\n' | Where-Object { $_.Trim() } | Select-Object -First 5) -join ' | ')
                Say "FAIL: git verify-pack -v $idxName exited $($vpRes.Code) ($vpDetail)"
                exit 1
              }
              $verifiedPacks++
            }

            $pruneRes = Invoke-GitCapture @('-C', $MirrorPath, 'prune-packed')
            Say "try ${try}: prune-packed exit $($pruneRes.Code)"
            if ($pruneRes.Code -ne 0) {
              $detail = ((($pruneRes.Stderr + $pruneRes.Stdout) | Where-Object { $_.Trim() } | Select-Object -First 5) -join ' | ')
              Say "FAIL: git prune-packed exited $($pruneRes.Code) ($detail)"
              exit 1
            }

            $fsckRes = Invoke-GitCapture @('-C', $MirrorPath, 'fsck', '--connectivity-only', '--no-progress')
            $fsckHead = ((($fsckRes.Stderr + $fsckRes.Stdout) | Where-Object { $_.Trim() } | Select-Object -First 5) -join ' | ')
            Say "try ${try}: fsck exit $($fsckRes.Code)$(if ($fsckHead) { "; $fsckHead" } else { '' })"
            if ($fsckRes.Code -ne 0) {
              Say "FAIL: git fsck --connectivity-only exited $($fsckRes.Code)"
              exit 1
            }

            $afterStats = Read-CountObjects $MirrorPath
            $endDiskGb = Get-FreeDiskGb $MirrorPath
            $deltaDisk = if ($null -ne $endDiskGb -and $null -ne $freeDiskGb) { $endDiskGb - $freeDiskGb } else { 0.0 }
            $stillOver = ($afterStats.LooseMiB -ge $ThresholdMb) -or ($afterStats.Count -ge $ThresholdCount)
            if ($stillOver) {
              Say ("WARN: still over threshold after repack (loose count={0}, size={1:N2} MiB; likely unreachable objects); skipping further runs until loose objects grow" -f `
                $afterStats.Count, $afterStats.LooseMiB)
              Write-UnreachableGuardState $StatePath $MirrorPath $afterStats
            } else {
              Clear-UnreachableGuardState $StatePath $MirrorPath
            }
            Say ("REPACK DONE: loose {0} -> {1} ({2:N2} -> {3:N2} MiB), packs {4} -> {5} (verified={6}), in-pack {7}, fsck=0, disk {8:N2} GB (delta {9:+0.00;-0.00;0.00} GB)" -f `
              $stats.Count, $afterStats.Count, $stats.LooseMiB, $afterStats.LooseMiB, $stats.Packs, $afterStats.Packs, $verifiedPacks, $afterStats.InPack, `
              $(if ($null -ne $endDiskGb) { $endDiskGb } else { 0.0 }), $deltaDisk)
            exit 0
          }
        }
      } finally {
        if ($proc) { try { $proc.Dispose() } catch { } }
      }
    }
  } finally {
    if ($lease) { $lease.Dispose() }
  }

  # Mirror lock is always released before sleeping.
  if ($needPollWait) {
    Wait-StepSleep $PollSeconds
    continue
  }
  if ($tripped) {
    Wait-StepSleep $CooldownSeconds
  }
}

Say "FAIL: repack gave up after $attempts tries"
exit 1
