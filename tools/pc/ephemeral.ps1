# Issue 3399 (Storage 5): disposable _ephemeral\<kind>\<run-id>\ helper with safe defaults.
# PowerShell 5.1 and pwsh compatible. Self-contained: dot-source as a library or run via -File.
#   Library: . (Join-Path $tools 'ephemeral.ps1')
#            $e = New-EphemeralDir -Kind job_scratch -RunId job3399_r1 -CeilingSeconds 7200 -Rebuildable
#            Complete-EphemeralDir -Path $e.Path -ExitCode 0
#   CLI:     powershell -NoProfile -ExecutionPolicy Bypass -File tools\pc\ephemeral.ps1 new -Kind ... -RunId ... -CeilingSeconds ...
#            powershell -NoProfile -ExecutionPolicy Bypass -File tools\pc\ephemeral.ps1 complete -Path ... -ExitCode ...

$script:ephemeralRebuildableKinds = @{
  'job_import_cache' = 'job import cache'
  'export_staging'   = 'export staging'
  'job_scratch'      = 'job scratch'
}
$script:ephemeralManifestFile = '.ephemeral.json'
$script:ephemeralLockFile = '.ephemeral-lock'
$script:ephemeralFailedFile = '.voidsworn-run-failed'
$script:ephemeralBookkeepingFiles = @(
  '.ephemeral.json',
  '.ephemeral-lock',
  '.voidsworn-run-failed',
  '.voidsworn-run-active',
  'relay_receipt.txt',
  'relay_found.txt'
)
$script:ephemeralHostStopNames = @(
  'explorer.exe', 'services.exe', 'wininit.exe', 'svchost.exe', 'smss.exe',
  'csrss.exe', 'winlogon.exe', 'lsass.exe', 'conhost.exe', 'openconsole.exe',
  'windowsterminal.exe', 't3 code.exe', 't3 code (beta).exe', 'code.exe',
  'systemd', 'init', 'sshd'
)

function Get-EphemeralRebuildableKindMap {
  return $script:ephemeralRebuildableKinds.Clone()
}

function Get-EphemeralFacts([string]$FactsPath = '') {
  $file = if ($FactsPath) {
    $FactsPath
  } elseif ($env:PC_RUNNER_TEST -ceq '1' -and $env:PC_TEST_EPHEMERAL_FACTS) {
    $env:PC_TEST_EPHEMERAL_FACTS
  } else {
    Join-Path $PSScriptRoot 'facts.json'
  }
  $item = Get-Item -LiteralPath $file -Force -ErrorAction Stop
  if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "facts.json is not a plain file: $file"
  }
  return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($item.FullName)) -ErrorAction Stop)
}

function Get-EphemeralMarginSeconds($facts) {
  $minutes = 60
  if ($facts -and $facts.ephemeral -and $null -ne $facts.ephemeral.expiryMarginMinutes) {
    $minutes = [int]$facts.ephemeral.expiryMarginMinutes
  }
  if ($minutes -lt 1) { throw 'facts.json has an invalid ephemeral.expiryMarginMinutes' }
  return ($minutes * 60)
}

function Get-EphemeralFailedHoldHours($facts) {
  $hours = 24
  if ($facts -and $facts.ephemeral -and $null -ne $facts.ephemeral.failedHoldHours) {
    $hours = [int]$facts.ephemeral.failedHoldHours
  }
  if ($hours -lt 24) { throw 'facts.json ephemeral.failedHoldHours cannot be under the 24-hour RULEBOOK 3.3 hold' }
  return $hours
}

function Get-EphemeralRoot([string]$PcRoot = '', [string]$FactsPath = '') {
  $facts = Get-EphemeralFacts $FactsPath
  $configured = ''
  if ($facts -and $facts.disk -and $facts.disk.ephemeralRoot -is [string]) {
    $configured = $facts.disk.ephemeralRoot.Trim()
  }
  if ($configured) {
    if (-not [IO.Path]::IsPathRooted($configured)) {
      throw "facts.json disk.ephemeralRoot must be an absolute path: $configured"
    }
    if ($configured -match '(?:^|[\\/])\.\.(?:[\\/]|$)') {
      throw "facts.json disk.ephemeralRoot cannot contain '..': $configured"
    }
    return [IO.Path]::GetFullPath($configured).TrimEnd('\', '/')
  }
  $base = if ($PcRoot) {
    $PcRoot
  } elseif ($env:USERPROFILE) {
    Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
  } else {
    throw 'cannot resolve voidsworn_test root (USERPROFILE and PcRoot are empty)'
  }
  return [IO.Path]::GetFullPath((Join-Path $base '_ephemeral')).TrimEnd('\', '/')
}

function Assert-EphemeralPlainDir([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
  if ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "ephemeral path is not a plain directory: $Path"
  }
  return $item
}

function Assert-EphemeralPlainAncestors([string]$Path) {
  $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
  $root = [IO.Path]::GetPathRoot($full).TrimEnd('\', '/')
  $cur = $full
  while ($cur -and $cur -ine $root) {
    $item = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
    if ($item) {
      if ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "linked or non-directory ancestor: $cur"
      }
    }
    $parent = Split-Path -Parent $cur
    if (-not $parent -or $parent -ieq $cur) { break }
    $cur = $parent
  }
}

function Get-EphemeralNow([string]$NowUtc = '') {
  if ($NowUtc) { return [DateTimeOffset]::Parse($NowUtc, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
  if ($env:PC_RUNNER_TEST -ceq '1' -and $env:PC_TEST_JANITOR_NOW) {
    return [DateTimeOffset]::Parse($env:PC_TEST_JANITOR_NOW, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
  }
  return [DateTime]::UtcNow
}

function ConvertTo-EphemeralUtc($value) {
  if ($null -eq $value -or $value -eq '') { return $null }
  if ($value -is [DateTime]) { return $value.ToUniversalTime() }
  if ($value -is [DateTimeOffset]) { return $value.UtcDateTime }
  $text = [string]$value
  if (-not $text.Trim()) { return $null }
  return [DateTimeOffset]::Parse($text, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime
}

function Get-EphemeralProcessTable {
  if ($env:PC_RUNNER_TEST -ceq '1') {
    if ($env:PC_TEST_PROCESS_LIST_UNREADABLE -eq '1') { return $null }
    if ($env:PC_TEST_PROCESS_TREE) {
      try {
        $raw = $env:PC_TEST_PROCESS_TREE
        if ($raw.StartsWith('@')) { $raw = [IO.File]::ReadAllText($raw.Substring(1)) }
        $parsed = ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        $rows = @(foreach ($p in @($parsed)) {
          $created = ConvertTo-EphemeralUtc $p.createdUtc
          $ft = if ($null -ne $p.startFileTime -and "$($p.startFileTime)" -ne '') { [string]$p.startFileTime }
            elseif ($created) { [string]$created.ToFileTimeUtc() }
            else { '' }
          [pscustomobject]@{
            Id = [int]$p.pid
            ParentId = if ($null -ne $p.parentPid) { [int]$p.parentPid } else { 0 }
            Name = if ($p.name) { [string]$p.name } else { 'fixture' }
            CreatedUtc = $created
            StartFileTime = $ft
            Line = if ($p.line) { [string]$p.line } else { '' }
            Image = if ($p.image) { [string]$p.image } else { '' }
          }
        })
        return ,$rows
      } catch { return $null }
    }
    if ($null -ne $env:PC_TEST_COMMAND_LINES) {
      $rows = @($env:PC_TEST_COMMAND_LINES -split "`n" | Where-Object { $_ } | ForEach-Object {
        if ($_ -match '\A([0-9]+) (.+)\z') {
          [pscustomobject]@{ Id = [int]$Matches[1]; ParentId = 0; Name = 'fixture'; CreatedUtc = $null; StartFileTime = ''; Line = $Matches[2]; Image = '' }
        } else {
          [pscustomobject]@{ Id = 0; ParentId = 0; Name = 'fixture'; CreatedUtc = $null; StartFileTime = ''; Line = $_; Image = '' }
        }
      })
      return ,$rows
    }
  }
  try {
    if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
      $rows = @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object {
        $created = if ($_.CreationDate) { $_.CreationDate.ToUniversalTime() } else { $null }
        $ft = if ($created) { [string]$created.ToFileTimeUtc() } else { '' }
        [pscustomobject]@{
          Id = [int]$_.ProcessId
          ParentId = [int]$_.ParentProcessId
          Name = [string]$_.Name
          CreatedUtc = $created
          StartFileTime = $ft
          Line = [string]$_.CommandLine
          Image = [string]$_.ExecutablePath
        }
      })
      return ,$rows
    }
    # Cross-platform pwsh (Linux CI): read PID/PPID/comm/args from ps.
    $psLines = @(& ps -eo pid=,ppid=,comm=,args= 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $rows = @(foreach ($line in $psLines) {
      if ($line -match '^\s*([0-9]+)\s+([0-9]+)\s+(\S+)\s*(.*)$') {
        $procId = [int]$Matches[1]
        $created = $null; $ft = ''
        try {
          $proc = [Diagnostics.Process]::GetProcessById($procId)
          try {
            $created = $proc.StartTime.ToUniversalTime()
            $ft = [string]$created.ToFileTimeUtc()
          } finally { $proc.Dispose() }
        } catch { }
        [pscustomobject]@{
          Id = $procId
          ParentId = [int]$Matches[2]
          Name = $Matches[3]
          CreatedUtc = $created
          StartFileTime = $ft
          Line = $Matches[4]
          Image = ''
        }
      }
    })
    return ,$rows
  } catch {
    return $null
  }
}

function Test-EphemeralWatcherOrHost($proc) {
  if (-not $proc) { return $true }
  $name = ([string]$proc.Name).ToLowerInvariant()
  if ($script:ephemeralHostStopNames -contains $name) { return $true }
  $line = ([string]$proc.Line).Replace('\', '/')
  if ($line -match '(?i)(?:^|[\s"'']|/)watcher(?:_b)?\.bat(?=$|[\s"''])' -or
      $line -match '(?i)(?:^|[\s"'']|/)queue_1202\.ps1(?=$|[\s"''])' -or
      $line -match '(?i)(?:^|[\s"'']|/)pc_daemon\.js(?=$|[\s"''])') {
    return $true
  }
  return $false
}

function Test-EphemeralLauncherProcess($proc) {
  if (-not $proc) { return $false }
  $line = ([string]$proc.Line).Replace('\', '/')
  return ($line -match '(?i)(?:^|[\s"'']|/)ephemeral\.ps1(?=$|[\s"''])')
}

function Parse-EphemeralQueueEntry([string]$Raw) {
  if (-not $Raw) { return @{ QueueDir = ''; QueueName = '' } }
  $norm = $Raw.Trim().Replace('\', '/')
  if ($norm -match '(?i)(?:^|/)(queue(?:_b)?)/(?:(?:running|done|failed)/)?([A-Za-z0-9._-]+\.bat)$') {
    return @{ QueueDir = $Matches[1].ToLowerInvariant(); QueueName = $Matches[2] }
  }
  if ($norm -cmatch '\A[A-Za-z0-9._-]+\.bat\z' -and -not $norm.Contains('..')) {
    return @{ QueueDir = 'queue'; QueueName = $norm }
  }
  throw "invalid QueueEntry (expected queue/<name>.bat, queue_b/<name>.bat, or <name>.bat): $Raw"
}

function ConvertTo-EphemeralProcessRecord($proc) {
  if (-not $proc) { return $null }
  return [ordered]@{
    pid = [int]$proc.Id
    name = [string]$proc.Name
    startUtc = if ($proc.CreatedUtc) { $proc.CreatedUtc.ToString('o') } else { '' }
    startFileTime = [string]$proc.StartFileTime
  }
}

function Get-EphemeralProcessById([int]$ProcessId) {
  if ($ProcessId -le 0) { return $null }
  try {
    $row = Get-CimInstance Win32_Process -Filter "ProcessId=$ProcessId" -ErrorAction Stop | Select-Object -First 1
    if (-not $row) { return $null }
    $created = if ($row.CreationDate) { $row.CreationDate.ToUniversalTime() } else { $null }
    $ft = if ($created) { [string]$created.ToFileTimeUtc() } else { '' }
    return [pscustomobject]@{
      Id = [int]$row.ProcessId
      ParentId = [int]$row.ParentProcessId
      Name = [string]$row.Name
      CreatedUtc = $created
      StartFileTime = $ft
      Line = [string]$row.CommandLine
      Image = [string]$row.ExecutablePath
    }
  } catch { return $null }
}

function ConvertFrom-EphemeralCommandLines($commandLines) {
  if ($null -eq $commandLines) { return $null }
  $rows = @(foreach ($p in @($commandLines)) {
    if (-not $p) { continue }
    $created = $null
    if ($p.PSObject.Properties['Created'] -and $p.Created) { $created = ConvertTo-EphemeralUtc $p.Created }
    elseif ($p.PSObject.Properties['CreatedUtc'] -and $p.CreatedUtc) { $created = ConvertTo-EphemeralUtc $p.CreatedUtc }
    $ft = if ($p.PSObject.Properties['StartFileTime'] -and "$($p.StartFileTime)") { [string]$p.StartFileTime }
      elseif ($created) { [string]$created.ToFileTimeUtc() }
      else { '' }
    [pscustomobject]@{
      Id = if ($p.PSObject.Properties['Id']) { [int]$p.Id } else { 0 }
      ParentId = if ($p.PSObject.Properties['ParentId'] -and $null -ne $p.ParentId) { [int]$p.ParentId } else { 0 }
      Name = if ($p.PSObject.Properties['Name'] -and $p.Name) { [string]$p.Name } else { 'fixture' }
      CreatedUtc = $created
      StartFileTime = $ft
      Line = if ($p.PSObject.Properties['Line'] -and $p.Line) { [string]$p.Line } else { '' }
      Image = if ($p.PSObject.Properties['Image'] -and $p.Image) { [string]$p.Image } else { '' }
    }
  })
  return ,$rows
}

function Resolve-EphemeralOwnerInfo {
  param(
    [int]$StartPid = $PID,
    [int]$OwnerPid = 0,
    [string]$QueueEntry = '',
    [object[]]$ProcessTable = $null
  )
  $useSingleWin32 = ($null -eq $ProcessTable) -and
    ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) -and
    (-not ($env:PC_RUNNER_TEST -ceq '1' -and ($env:PC_TEST_PROCESS_TREE -or $null -ne $env:PC_TEST_COMMAND_LINES -or $env:PC_TEST_PROCESS_LIST_UNREADABLE -eq '1')))
  $byId = @{}
  if (-not $useSingleWin32) {
    if ($null -eq $ProcessTable) { $ProcessTable = Get-EphemeralProcessTable }
    foreach ($p in @($ProcessTable)) {
      if ($p -and $p.Id -gt 0) { $byId[[int]$p.Id] = $p }
    }
  }
  $lookup = {
    param([int]$id)
    if ($id -le 0) { return $null }
    if ($byId.ContainsKey($id)) { return $byId[$id] }
    if ($useSingleWin32) {
      $got = Get-EphemeralProcessById $id
      $byId[$id] = $got
      return $got
    }
    return $null
  }

  $chain = [Collections.Generic.List[object]]::new()
  $cursorId = if ($OwnerPid -gt 0) { $OwnerPid } else { $StartPid }
  $seen = @{}
  $depth = 0
  while ($cursorId -gt 0 -and -not $seen.ContainsKey($cursorId) -and $depth -lt 32) {
    $seen[$cursorId] = $true
    $depth++
    $proc = & $lookup $cursorId
    if (-not $proc) { break }
    $chain.Add($proc)
    $parentId = [int]$proc.ParentId
    if ($parentId -le 0) { break }
    $parent = & $lookup $parentId
    if (-not $parent) { break }
    if ($proc.CreatedUtc -and $parent.CreatedUtc -and $parent.CreatedUtc -gt $proc.CreatedUtc) { break }
    $cursorId = $parentId
  }

  $detectedQueue = ''
  if ($QueueEntry) {
    $detectedQueue = $QueueEntry
  } else {
    foreach ($envName in @('PC_QUEUE_ENTRY', 'PC_QUEUE_BAT', 'PC_GPU_QUEUE_JOB')) {
      $val = [Environment]::GetEnvironmentVariable($envName)
      if ($val -and $val.Trim()) { $detectedQueue = $val.Trim(); break }
    }
    if (-not $detectedQueue) {
      foreach ($p in $chain) {
        $line = ([string]$p.Line).Replace('\', '/')
        if ($line -match '(?i)(?:^|[\s"'']|/)((?:queue(?:_b)?)/(?:running/)?[A-Za-z0-9._-]+\.bat)(?=$|[\s"''])') {
          $detectedQueue = $Matches[1]
          break
        }
      }
    }
  }
  $queueInfo = Parse-EphemeralQueueEntry $detectedQueue

  $roots = [Collections.Generic.List[object]]::new()
  if ($OwnerPid -gt 0) {
    $explicit = $byId[$OwnerPid]
    if ($explicit) {
      $roots.Add((ConvertTo-EphemeralProcessRecord $explicit))
    } else {
      $procObj = Get-Process -Id $OwnerPid -ErrorAction SilentlyContinue
      if ($procObj) {
        try {
          $created = $procObj.StartTime.ToUniversalTime()
          $roots.Add([ordered]@{
            pid = $procObj.Id
            name = [string]$procObj.ProcessName
            startUtc = $created.ToString('o')
            startFileTime = [string]$created.ToFileTimeUtc()
          })
        } finally { $procObj.Dispose() }
      } else {
        throw "explicit OwnerPid $OwnerPid was not found in the process table"
      }
    }
  } else {
    $isJobBatch = {
      param($proc)
      if (-not $proc -or (Test-EphemeralWatcherOrHost $proc) -or (Test-EphemeralLauncherProcess $proc)) { return $false }
      $n = ([string]$proc.Name).ToLowerInvariant()
      $l = ([string]$proc.Line).Replace('\', '/')
      return ($n -eq 'cmd.exe' -or $l -match '(?i)\.bat(?=$|[\s"''])')
    }
    $firstIdx = -1
    for ($i = 0; $i -lt $chain.Count; $i++) {
      if (Test-EphemeralWatcherOrHost $chain[$i]) { break }
      if (Test-EphemeralLauncherProcess $chain[$i]) { continue }
      $firstIdx = $i
      break
    }
    if ($firstIdx -ge 0) {
      $first = $chain[$firstIdx]
      $roots.Add((ConvertTo-EphemeralProcessRecord $first))
      # If a short-lived script inside a .bat called New-EphemeralDir, climb up to the enclosing job .bat
      # (stopping before watcher.bat, explorer.exe, or unrelated parent harnesses).
      if (-not (& $isJobBatch $first)) {
        for ($j = $firstIdx + 1; $j -lt $chain.Count; $j++) {
          $anc = $chain[$j]
          if (Test-EphemeralWatcherOrHost $anc) { break }
          if (& $isJobBatch $anc) {
            $roots.Add((ConvertTo-EphemeralProcessRecord $anc))
            break
          }
        }
      }
    }
  }

  $ownerProcess = if ($roots.Count) { $roots[$roots.Count - 1] } else { $null }
  return [pscustomobject]@{
    QueueDir = $queueInfo.QueueDir
    QueueName = $queueInfo.QueueName
    OwnerProcess = $ownerProcess
    ProcessTreeRoots = @($roots.ToArray())
  }
}

function Test-EphemeralRelayRefFormat([string]$RelayRef) {
  if (-not $RelayRef) { return $true }
  if ($RelayRef.Contains('..')) { return $false }
  return ($RelayRef -cmatch '\A(relay2|relay|board)/pc-out-([A-Za-z0-9._-]+) ([A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)*)\z')
}

function Get-EphemeralLockPath([string]$Path) {
  if (-not $Path) { throw 'ephemeral lock path is empty' }
  $full = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
  return "$full$($script:ephemeralLockFile)"
}

function Open-EphemeralLock([string]$Path) {
  $lockPath = Get-EphemeralLockPath $Path
  $parent = Split-Path -Parent $lockPath
  if (-not $parent) { throw "ephemeral lock parent missing: $lockPath" }
  Assert-EphemeralPlainAncestors $parent
  $null = Assert-EphemeralPlainDir $parent
  $item = Get-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
  if ($item -and ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw "ephemeral lock is not a plain file: $lockPath"
  }
  return [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
}

function Write-EphemeralManifestAtomic([string]$ManifestPath, $Manifest) {
  $utf8 = [Text.UTF8Encoding]::new($false)
  $json = ($Manifest | ConvertTo-Json -Depth 6) + "`n"
  $tmp = "$ManifestPath.tmp.$([guid]::NewGuid().ToString('N'))"
  try {
    [IO.File]::WriteAllText($tmp, $json, $utf8)
    if ((Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
      [IO.File]::Replace($tmp, $ManifestPath, [NullString]::Value)
    } else {
      [IO.File]::Move($tmp, $ManifestPath)
    }
  } catch {
    if ((Test-Path -LiteralPath $tmp)) {
      try { [IO.File]::Delete($tmp) } catch { }
    }
    throw
  }
}

function New-EphemeralDir {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$Kind,
    [Parameter(Mandatory = $true)][string]$RunId,
    [int]$CeilingSeconds = 0,
    [int]$MarginSeconds = 0,
    [switch]$Rebuildable,
    [string]$QueueEntry = '',
    [string]$JobKey = '',
    [string]$Issue = '',
    [string]$RelayRef = '',
    [int]$OwnerPid = 0,
    [string]$PcRoot = '',
    [string]$FactsPath = '',
    [string]$NowUtc = ''
  )
  if ($Kind -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_-]{0,63}\z') {
    throw "invalid ephemeral Kind '$Kind' (use letters, digits, _ or -)"
  }
  if ($RunId -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9_.-]{0,127}\z' -or $RunId.Contains('..') -or $RunId.EndsWith('.')) {
    throw "invalid ephemeral RunId '$RunId'"
  }
  $isRebuildable = [bool]$Rebuildable
  $rebuildableKind = ''
  if ($isRebuildable) {
    if (-not $script:ephemeralRebuildableKinds.ContainsKey($Kind)) {
      $allowed = (@($script:ephemeralRebuildableKinds.Keys) | Sort-Object) -join ', '
      throw "Rebuildable is only allowed for named Test-RebuildableOutputFile kinds ($allowed); got '$Kind'"
    }
    $rebuildableKind = $script:ephemeralRebuildableKinds[$Kind]
  }
  if ($CeilingSeconds -le 0) {
    foreach ($envName in @('PC_JOB_CEILING_SECONDS', 'PC_STEP_TIMEOUT')) {
      $val = [Environment]::GetEnvironmentVariable($envName)
      if ($val -cmatch '\A[1-9][0-9]{0,6}\z') { $CeilingSeconds = [int]$val; break }
    }
  }
  if ($CeilingSeconds -le 0) {
    throw 'CeilingSeconds must be a positive integer (job ceiling in seconds; never a flat default)'
  }
  $facts = Get-EphemeralFacts $FactsPath
  if ($MarginSeconds -le 0) {
    $MarginSeconds = Get-EphemeralMarginSeconds $facts
  }
  if ($MarginSeconds -lt 60) {
    throw 'MarginSeconds must be at least 60 seconds'
  }
  if ($Issue -and $Issue -cnotmatch '\A[1-9][0-9]*\z') {
    throw "invalid Issue '$Issue'"
  }
  if ($RelayRef -and -not (Test-EphemeralRelayRefFormat $RelayRef)) {
    throw "invalid RelayRef '$RelayRef'"
  }

  $now = Get-EphemeralNow $NowUtc
  $expiresAt = $now.AddSeconds($CeilingSeconds + $MarginSeconds)
  $ephemeralRoot = Get-EphemeralRoot $PcRoot $FactsPath
  Assert-EphemeralPlainAncestors $ephemeralRoot
  $null = [IO.Directory]::CreateDirectory($ephemeralRoot)
  $null = Assert-EphemeralPlainDir $ephemeralRoot

  $kindDir = Join-Path $ephemeralRoot $Kind
  Assert-EphemeralPlainAncestors $kindDir
  $null = [IO.Directory]::CreateDirectory($kindDir)
  $null = Assert-EphemeralPlainDir $kindDir

  $runDir = Join-Path $kindDir $RunId
  $claimLock = Open-EphemeralLock $runDir
  try {
    if ((Test-Path -LiteralPath $runDir)) {
      $null = Assert-EphemeralPlainDir $runDir
      if ((Test-Path -LiteralPath (Join-Path $runDir $script:ephemeralManifestFile))) {
        throw "ephemeral folder already initialized: $runDir"
      }
    } else {
      $null = [IO.Directory]::CreateDirectory($runDir)
      $null = Assert-EphemeralPlainDir $runDir
    }

    $startPid = if ($env:PC_RUNNER_TEST -ceq '1' -and $env:PC_TEST_START_PID -cmatch '\A[1-9][0-9]*\z') { [int]$env:PC_TEST_START_PID } else { $PID }
    $owner = Resolve-EphemeralOwnerInfo -StartPid $startPid -OwnerPid $OwnerPid -QueueEntry $QueueEntry
    $manifestPath = Join-Path $runDir $script:ephemeralManifestFile
    $manifest = [ordered]@{
      version = 1
      kind = $Kind
      runId = $RunId
      rebuildable = $isRebuildable
      rebuildableKind = $rebuildableKind
      createdAtUtc = $now.ToString('o')
      ceilingSeconds = $CeilingSeconds
      marginSeconds = $MarginSeconds
      expiresAtUtc = $expiresAt.ToString('o')
      status = 'active'
      exitCode = $null
      finishedAtUtc = ''
      failedAtUtc = ''
      jobKey = if ($JobKey) { $JobKey } else { "$Kind/$RunId" }
      issue = $Issue
      queueDir = $owner.QueueDir
      queueName = $owner.QueueName
      relayRef = $RelayRef
      launcherPid = $PID
      ownerProcess = $owner.OwnerProcess
      processTreeRoots = @($owner.ProcessTreeRoots)
    }
    Write-EphemeralManifestAtomic $manifestPath $manifest
  } finally {
    if ($claimLock) { $claimLock.Dispose() }
  }
  return [pscustomobject]@{
    Path = $runDir
    ManifestPath = $manifestPath
    Manifest = $manifest
  }
}

function Complete-EphemeralDir {
  [CmdletBinding()]
  param(
    [Parameter(Mandatory = $true)][string]$Path,
    [Parameter(Mandatory = $true)][int]$ExitCode,
    [string]$RelayRef = '',
    [string]$NowUtc = ''
  )
  $dir = Assert-EphemeralPlainDir $Path
  if ($RelayRef -and -not (Test-EphemeralRelayRefFormat $RelayRef)) {
    throw "invalid RelayRef '$RelayRef'"
  }
  $claimLock = Open-EphemeralLock $dir.FullName
  try {
    $dir = Assert-EphemeralPlainDir $dir.FullName
    $manifestPath = Join-Path $dir.FullName $script:ephemeralManifestFile
    $mItem = Get-Item -LiteralPath $manifestPath -Force -ErrorAction Stop
    if ($mItem -isnot [IO.FileInfo] -or ($mItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "ephemeral manifest is not a plain file: $manifestPath"
    }
    $now = Get-EphemeralNow $NowUtc
    $doc = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manifestPath)) -ErrorAction Stop
    $doc | Add-Member -NotePropertyName exitCode -NotePropertyValue $ExitCode -Force
    $doc | Add-Member -NotePropertyName finishedAtUtc -NotePropertyValue $now.ToString('o') -Force
    if ($ExitCode -eq 0) {
      $doc | Add-Member -NotePropertyName status -NotePropertyValue 'passed' -Force
    } else {
      $doc | Add-Member -NotePropertyName status -NotePropertyValue 'failed' -Force
      $doc | Add-Member -NotePropertyName failedAtUtc -NotePropertyValue $now.ToString('o') -Force
      $failedPath = Join-Path $dir.FullName $script:ephemeralFailedFile
      $key = if ($doc.jobKey) { ([string]$doc.jobKey -replace '[\r\n]', ' ').Trim() } else { "$($doc.kind)/$($doc.runId)" }
      [IO.File]::WriteAllText($failedPath, $key, [Text.UTF8Encoding]::new($false))
    }
    if ($RelayRef) { $doc | Add-Member -NotePropertyName relayRef -NotePropertyValue $RelayRef -Force }
    Write-EphemeralManifestAtomic $manifestPath $doc
    return $doc
  } finally {
    if ($claimLock) { $claimLock.Dispose() }
  }
}

# CLI entrypoint when invoked directly (never runs when dot-sourced).
if ($MyInvocation.InvocationName -ne '.' -and $args.Count -gt 0) {
  $ErrorActionPreference = 'Stop'
  $cmd = [string]$args[0]
  $rest = if ($args.Count -gt 1) { @($args[1..($args.Count - 1)]) } else { @() }
  $named = @{}
  for ($i = 0; $i -lt $rest.Count; $i++) {
    $tok = [string]$rest[$i]
    if ($tok -match '\A-([A-Za-z][A-Za-z0-9]*)\z') {
      $key = $Matches[1]
      if ($key -ieq 'Rebuildable') {
        $named[$key] = $true
      } elseif ($i + 1 -lt $rest.Count) {
        $named[$key] = $rest[++$i]
      } else {
        throw "missing value for -$key"
      }
    } else {
      throw "unexpected argument: $tok"
    }
  }
  if ($cmd -ceq 'new') {
    if ($named.ContainsKey('CeilingSeconds')) { $named['CeilingSeconds'] = [int]$named['CeilingSeconds'] }
    if ($named.ContainsKey('MarginSeconds')) { $named['MarginSeconds'] = [int]$named['MarginSeconds'] }
    if ($named.ContainsKey('OwnerPid')) { $named['OwnerPid'] = [int]$named['OwnerPid'] }
    $created = New-EphemeralDir @named
    Write-Output $created.Path
  } elseif ($cmd -ceq 'complete') {
    if ($named.ContainsKey('ExitCode')) { $named['ExitCode'] = [int]$named['ExitCode'] }
    $null = Complete-EphemeralDir @named
    Write-Output 'OK'
  } else {
    throw "unknown ephemeral.ps1 command: $cmd (expected new or complete)"
  }
}
