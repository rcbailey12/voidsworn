# Read-only inventory for the stall watchdog and PC doctor (Refs #2340).
param([string]$Root = (Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'), [switch]$Library)

function ConvertFrom-LaneHandleOutput([string[]]$Lines, [string]$Path, $Process) {
  $prefix = $Path.TrimEnd('\', '/').Replace('/', '\')
  foreach ($line in $Lines) {
    if ($line -notmatch '^\s*[0-9a-f]+:\s+File\s+(?<path>.+?)\s*$') { continue }
    $file = $Matches.path.Replace('/', '\') -replace '^(?:\\\\\?\\|\\\?\?\\)', ''
    if ($file -ne $prefix -and -not $file.StartsWith($prefix + '\', [StringComparison]::OrdinalIgnoreCase)) { continue }
    [pscustomobject]@{ Id = [int]$Process.ProcessId; Name = [string]$Process.Name; Path = $file }
  }
}

function Start-LaneHandleProbe([string]$Exe, $Target) {
  $start = New-Object Diagnostics.ProcessStartInfo
  $start.FileName = $Exe
  # Handle's global name search can miss directory handles even while its exact PID inventory shows them.
  $start.Arguments = '-accepteula -nobanner -p ' + [int]$Target.ProcessId
  $start.UseShellExecute = $false
  $start.CreateNoWindow = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $proc = [Diagnostics.Process]::Start($start)
  return @{ Proc = $proc; Target = $Target; Output = $proc.StandardOutput.ReadToEndAsync(); Errors = $proc.StandardError.ReadToEndAsync() }
}

function Get-LaneHandleRows([string]$PcRoot, [string]$Path, [object[]]$Processes) {
  $exe = Join-Path $PcRoot 'tools\sysinternals\handle64.exe'
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Handle is not installed at tools\sysinternals\handle64.exe' }
  if ($null -eq $Processes) { $Processes = @(Get-CimInstance Win32_Process -OperationTimeoutSec 5 -ErrorAction Stop) }
  $pending = New-Object 'Collections.Generic.Queue[object]'
  $active = New-Object 'Collections.Generic.List[object]'
  $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
  # Look first at explicit paths and the common checkout holders. Do not open handles to unrelated inaccessible services.
  $targets = @($Processes | Where-Object {
    $_.ProcessId -gt 4 -and $_.ProcessId -ne $PID -and
    ($_.SessionId -eq $session -or $_.ExecutablePath -or $_.CommandLine)
  } | Sort-Object @{ Expression = {
    if ($_.CommandLine -and $_.CommandLine.IndexOf($Path, [StringComparison]::OrdinalIgnoreCase) -ge 0) { 0 }
    elseif ($_.Name -match '^(?:powershell|pwsh|cmd|node|git|codex|code)\.exe$') { 1 } else { 2 }
  } })
  foreach ($target in $targets) { $pending.Enqueue($target) }
  $clock = [Diagnostics.Stopwatch]::StartNew()
  try {
    while (($pending.Count -or $active.Count) -and $clock.ElapsedMilliseconds -lt 12000) {
      while ($pending.Count -and $active.Count -lt 6) {
        $active.Add((Start-LaneHandleProbe $exe $pending.Dequeue()))
      }
      for ($i = $active.Count - 1; $i -ge 0; $i--) {
        $probe = $active[$i]
        if (-not $probe.Proc.HasExited -or -not $probe.Output.IsCompleted -or -not $probe.Errors.IsCompleted) { continue }
        try { ConvertFrom-LaneHandleOutput ($probe.Output.GetAwaiter().GetResult() -split '\r?\n') $Path $probe.Target }
        finally { $probe.Proc.Dispose(); $active.RemoveAt($i) }
      }
      if ($active.Count) { Start-Sleep -Milliseconds 30 }
    }
    if ($pending.Count -or $active.Count) { Write-Warning 'Handle inventory reached its 12 second limit; some processes could not be checked' }
  } finally {
    foreach ($probe in $active) {
      try { if (-not $probe.Proc.HasExited) { $probe.Proc.Kill() } } catch { } # Only our diagnostic processes.
      $probe.Proc.Dispose()
    }
  }
}

function Find-UnownedLaneProcess([string]$PcRoot, [object[]]$Processes, [object[]]$Directories, [DateTime]$Now) {
  $lane = '(?:board(?:_[b-j])?|work217[\\/](?:dryrun_slots[\\/])?slot_(?:deepseek(?:pro)?|kimi(?:code)?|sonnet|opus|openai))[\\/]repo(?:-kept-[a-z0-9-]+|-clone-failed-[a-z0-9-]+)?'
  $rootPattern = [regex]::Escape($PcRoot.TrimEnd('\', '/').Replace('/', '\')).Replace('\\', '[\\/]')
  $pathPattern = "(?i)$rootPattern[\\/]$lane(?=[\\/\x22\x27\s]|$)"
  $byId = @{}
  $live = @{}
  $folders = @{}
  foreach ($p in $Processes) {
    $id = [int]$p.ProcessId
    $byId[$id] = $p
    # A scheduler or watcher may itself run all day. Only the runner that holds a job and its tree count.
    if ($p.Name -in @('powershell.exe', 'pwsh.exe') -and $p.CommandLine -match '(?i)[\\/](?:codex|work)_issue\.ps1"?\s+run\s+[1-9][0-9]*(?:\s|$)') {
      $live[$id] = $true
    }
  }
  foreach ($row in $Directories) {
    if ($row.Path -match $pathPattern) { $folders[[int]$row.Id] = $row.Path }
  }
  foreach ($p in $Processes) {
    if (-not $p.CreationDate -or ($Now - $p.CreationDate.ToUniversalTime()).TotalHours -le 6) { continue }
    $id = [int]$p.ProcessId
    $named = $p.CommandLine -match $pathPattern
    if (-not $named -and -not $folders.ContainsKey($id)) { continue }
    $parent = $p
    $seen = @{}
    $owned = $false
    while ($parent -and -not $seen.ContainsKey([int]$parent.ProcessId)) {
      $ancestorId = [int]$parent.ProcessId
      if ($live.ContainsKey($ancestorId)) { $owned = $true; break }
      $seen[$ancestorId] = $true
      $next = $byId[[int]$parent.ParentProcessId]
      if (-not $next -or -not $next.CreationDate -or $next.CreationDate -gt $parent.CreationDate) { break }
      $parent = $next
    }
    if ($owned) { continue }
    [pscustomobject]@{ Id = $id; Name = [string]$p.Name; Started = $p.CreationDate.ToUniversalTime()
      Match = if ($named) { 'command line' } else { 'open checkout directory' } }
  }
}

function Write-LaneProcessReport([string]$PcRoot) {
  try {
    $table = @(Get-CimInstance Win32_Process -OperationTimeoutSec 5 -ErrorAction Stop)
    $directories = @()
    $complete = $true
    try {
      $now = [DateTime]::UtcNow
      $old = @($table | Where-Object { $_.CreationDate -and ($now - $_.CreationDate.ToUniversalTime()).TotalHours -gt 6 })
      $directories = @(Get-LaneHandleRows $PcRoot $PcRoot $old | Where-Object { [IO.Directory]::Exists($_.Path) })
    } catch {
      $complete = $false
      "Lane process directory lookup unavailable: $($_.Exception.Message)"
    }
    $rows = @(Find-UnownedLaneProcess $PcRoot $table $directories ([DateTime]::UtcNow))
    foreach ($row in $rows) {
      'Unowned lane process over 6 h: PID {0} {1}, started {2:u} ({3})' -f $row.Id, $row.Name, $row.Started, $row.Match
    }
    if ($complete -and -not $rows.Count) { 'Unowned lane processes over 6 h: none found' }
  } catch { "Lane process inventory unavailable: $($_.Exception.Message)" }
}

if (-not $Library) { Write-LaneProcessReport $Root }
