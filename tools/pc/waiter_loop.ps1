# Issue 3517: Single tracked waiter daemon (tools/pc/waiter_loop.ps1) replacing per-job PowerShell waiters.
# Reads and atomically persists board/waiters.json and drives check-green -> deps/disk -> queue-bat ->
# wait-done/failed -> verified relay -> optional Neon look lifecycles inside one PowerShell process.
#
# Safety invariants:
# - Atomic temp-then-move writes for board/waiters.json under an exclusive lock; corrupt JSON fails closed.
# - Fail-closed checks on Push-Location, ConvertFrom-Json, and Move-Item -ErrorAction Stop.
# - Never pulls, deletes, or overwrites an already-queued or running .bat in queue\ or queue_b\.
# - Verifies a 40-hex relay SHA via git ls-remote (never trusts an empty or unverified SHA).
# - Auto-retires pre-dispatch on 24 h TTL (default), PR merged/closed, or tip move unless opted into verified fast-forwards;
#   keeps already-dispatched jobs in result-collection until finished so exact-pin relays complete while skipping optional looks.
# - Writes ISO UTC event lines (YYYY-MM-DDTHH:MM:SSZ ...).
# - Windows PowerShell 5.1 compatible (no PS 7+ syntax, no ConvertFrom-Json | ForEach-Object pipes).
[CmdletBinding()]
param(
  [switch]$Add,
  [switch]$List,
  [string]$Cancel = '',
  [switch]$Once,
  [switch]$DryRun,
  [switch]$Library,
  [switch]$Json,
  [switch]$ExitWhenEmpty,
  [switch]$Replace,

  [string]$PcRoot = '',
  [string]$RegistryPath = '',
  [string]$EventsPath = '',
  [string]$LogPath = '',
  [string]$Repo = 'rcbailey12/voidsworn',
  [string]$RelayRepo = 'rcbailey12/voidsworn-relay-2',
  [ValidateRange(1, 3600)][int]$PollSeconds = 30,
  [ValidateRange(0, 1000000)][int]$MaxTicks = 0,
  [string]$NowUtc = '',

  # Add-Waiter inputs
  [string]$SpecFile = '',
  [string]$SpecJson = '',
  [string]$Id = '',
  [string]$Label = '',
  [string]$Branch = '',
  [string]$Pin = '',
  [string]$ControlPin = '',
  [int]$PrNumber = 0,
  [switch]$SkipChecks,
  [switch]$FailOnRedChecks,
  [double]$TtlHours = 24,
  [double]$MinFreeGb = 42,
  [string]$QueueDir = 'queue',
  [string]$QueueBatName = '',
  [string]$QueueHeader = 'rem PC_GPU_QUEUE=staged 6 8',
  [string]$QueueComment = '',
  [string]$JobDir = '',
  [string]$BatSource = '',
  [string]$BatRepoPath = '',
  [string]$BatLocalPath = '',
  [string]$BatDestName = '',
  [string]$BatArgs = '',
  [string]$RequireBatMatch = '',
  [switch]$VerifyHeadReceipts,
  [switch]$FailOnGateOver,
  [string]$RelayTag = '',
  [string]$RelayMode = 'results',
  [string]$StageDir = '',

  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Stop'
$OutputEncoding = New-Object System.Text.UTF8Encoding($false)
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:AsciiEnc = [System.Text.Encoding]::ASCII
$script:TerminalStates = @('done', 'expired', 'failed', 'cancelled', 'escalate_max_rounds')
$script:ValidStates = @('waiting_checks', 'waiting_deps', 'queued', 'collecting', 'relaying', 'looking') + $script:TerminalStates

function Resolve-DefaultPcRoot {
  if (-not [string]::IsNullOrWhiteSpace($PcRoot)) {
    return [IO.Path]::GetFullPath($PcRoot).TrimEnd('\', '/')
  }
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_TEST_ROOT)) {
    return [IO.Path]::GetFullPath($env:PC_WAITER_TEST_ROOT).TrimEnd('\', '/')
  }
  $homeDir = if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) { $env:USERPROFILE } else { $env:HOME }
  if ([string]::IsNullOrWhiteSpace($homeDir)) { throw 'Cannot determine PcRoot (USERPROFILE/HOME unset)' }
  return [IO.Path]::GetFullPath((Join-Path (Join-Path $homeDir 'Downloads') 'voidsworn_test')).TrimEnd('\', '/')
}

function Get-WaiterConfig {
  param(
    [string]$Root = '',
    [string]$RegPath = '',
    [string]$EvPath = '',
    [string]$LgPath = '',
    [string]$RepoName = $Repo,
    [string]$RelayRepoName = $RelayRepo,
    [string]$NowOverride = $NowUtc
  )
  $resolvedRoot = if (-not [string]::IsNullOrWhiteSpace($Root)) {
    [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
  } else {
    Resolve-DefaultPcRoot
  }
  $boardDir = Join-Path $resolvedRoot 'board'
  $reg = if (-not [string]::IsNullOrWhiteSpace($RegPath)) { $RegPath } elseif (-not [string]::IsNullOrWhiteSpace($RegistryPath)) { $RegistryPath } else { Join-Path $boardDir 'waiters.json' }
  $ev = if (-not [string]::IsNullOrWhiteSpace($EvPath)) { $EvPath } elseif (-not [string]::IsNullOrWhiteSpace($EventsPath)) { $EventsPath } else { Join-Path $boardDir 'board_events_1203.txt' }
  $lg = if (-not [string]::IsNullOrWhiteSpace($LgPath)) { $LgPath } elseif (-not [string]::IsNullOrWhiteSpace($LogPath)) { $LogPath } else { Join-Path $boardDir 'waiter_loop.log' }
  return [ordered]@{
    PcRoot       = $resolvedRoot
    BoardDir     = $boardDir
    RegistryPath = [IO.Path]::GetFullPath($reg)
    EventsPath   = [IO.Path]::GetFullPath($ev)
    LogPath      = [IO.Path]::GetFullPath($lg)
    Repo         = $RepoName
    RelayRepo    = $RelayRepoName
    NowUtc       = $NowOverride
  }
}

function Get-WaiterNowUtc([System.Collections.IDictionary]$Cfg) {
  if ($Cfg -and -not [string]::IsNullOrWhiteSpace($Cfg['NowUtc'])) {
    return [DateTimeOffset]::Parse($Cfg['NowUtc'], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).ToUniversalTime()
  }
  return [DateTimeOffset]::UtcNow
}

function Format-IsoUtc([DateTimeOffset]$Dt) {
  return $Dt.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
}

function Parse-IsoUtc([string]$Value, [string]$FieldName) {
  if ([string]::IsNullOrWhiteSpace($Value)) {
    throw "Missing ISO UTC timestamp for $FieldName"
  }
  try {
    return [DateTimeOffset]::Parse($Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal).ToUniversalTime()
  } catch {
    throw "Invalid ISO UTC timestamp for ${FieldName}: '$Value'"
  }
}

function ConvertTo-OrderedData($Obj) {
  if ($null -eq $Obj) { return $null }
  if ($Obj -is [DateTimeOffset]) {
    return (Format-IsoUtc $Obj)
  }
  if ($Obj -is [DateTime]) {
    $utcDt = if ($Obj.Kind -eq [DateTimeKind]::Unspecified) {
      [DateTime]::SpecifyKind($Obj, [DateTimeKind]::Utc)
    } else {
      $Obj.ToUniversalTime()
    }
    return (Format-IsoUtc ([DateTimeOffset]$utcDt))
  }
  if ($Obj -is [System.Collections.IDictionary]) {
    $out = [ordered]@{}
    foreach ($k in $Obj.Keys) {
      $out[[string]$k] = ConvertTo-OrderedData $Obj[$k]
    }
    return $out
  }
  if ($Obj -is [System.Management.Automation.PSCustomObject]) {
    $out = [ordered]@{}
    foreach ($prop in $Obj.PSObject.Properties) {
      $out[[string]$prop.Name] = ConvertTo-OrderedData $prop.Value
    }
    return $out
  }
  if (($Obj -is [System.Collections.IEnumerable]) -and -not ($Obj -is [string])) {
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($el in $Obj) {
      $list.Add((ConvertTo-OrderedData $el))
    }
    return ,$list.ToArray()
  }
  return $Obj
}

function ConvertFrom-JsonStrict {
  param(
    [Parameter(Mandatory)][AllowEmptyString()][string]$Text,
    [Parameter(Mandatory)][string]$Context
  )
  if ([string]::IsNullOrWhiteSpace($Text)) {
    throw "Empty JSON payload ($Context)"
  }
  $parsed = $null
  try {
    $parsed = ConvertFrom-Json -InputObject $Text -ErrorAction Stop
  } catch {
    throw "Invalid JSON ($Context): $($_.Exception.Message)"
  }
  if ($null -eq $parsed) {
    throw "Null JSON result ($Context)"
  }
  return (ConvertTo-OrderedData $parsed)
}

function Invoke-InLocation {
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][scriptblock]$ScriptBlock
  )
  if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) {
    throw "Push-Location target directory does not exist: $Path"
  }
  $pushed = $false
  try {
    Push-Location -LiteralPath $Path -ErrorAction Stop
    $pushed = $true
    return (& $ScriptBlock)
  } finally {
    if ($pushed) {
      Pop-Location -ErrorAction Stop
    }
  }
}

function Write-WaiterLog {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$Message
  )
  $stamp = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
  $line = "$stamp $Message`r`n"
  $dir = Split-Path -Path $Cfg['LogPath'] -Parent
  if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
    $null = [IO.Directory]::CreateDirectory($dir)
  }
  for ($i = 0; $i -lt 5; $i++) {
    try {
      [IO.File]::AppendAllText($Cfg['LogPath'], $line, $script:Utf8NoBom)
      return
    } catch {
      if ($i -eq 4) { throw }
      Start-Sleep -Milliseconds 200
    }
  }
}

function Write-WaiterEvent {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$Message,
    [switch]$IsDryRun
  )
  $stamp = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
  $line = "$stamp $Message"
  Write-WaiterLog -Cfg $Cfg -Message "EVENT: $Message"
  if ($IsDryRun) {
    [Console]::Out.WriteLine("[DRYRUN EVENT] $line")
    return $line
  }
  $dir = Split-Path -Path $Cfg['EventsPath'] -Parent
  if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
    $null = [IO.Directory]::CreateDirectory($dir)
  }
  for ($i = 0; $i -lt 5; $i++) {
    try {
      [IO.File]::AppendAllText($Cfg['EventsPath'], "$line`r`n", $script:Utf8NoBom)
      return $line
    } catch {
      if ($i -eq 4) { throw }
      Start-Sleep -Milliseconds 500
    }
  }
}

function Open-ExclusiveLock {
  param(
    [Parameter(Mandatory)][string]$LockPath,
    [int]$TimeoutSeconds = 30
  )
  $dir = Split-Path -Path $LockPath -Parent
  if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
    $null = [IO.Directory]::CreateDirectory($dir)
  }
  $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
  while ($true) {
    try {
      return [IO.File]::Open($LockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch [IO.IOException] {
      if ([DateTime]::UtcNow -ge $deadline) {
        throw "Could not acquire lock within ${TimeoutSeconds}s: $LockPath"
      }
      Start-Sleep -Milliseconds 150
    }
  }
}

function Get-GitExe {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_GIT_EXE)) {
    return $env:PC_WAITER_GIT_EXE
  }
  return 'git'
}

function Get-GhExe {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_GH_EXE)) {
    return $env:PC_WAITER_GH_EXE
  }
  return 'gh'
}

function Format-ProcessArgument([AllowEmptyString()][string]$Value) {
  if ($null -eq $Value -or $Value.Length -eq 0) { return '""' }
  if ($Value -notmatch '[\s"]') { return $Value }
  $sb = New-Object System.Text.StringBuilder
  $null = $sb.Append('"')
  $bsCount = 0
  for ($i = 0; $i -lt $Value.Length; $i++) {
    $ch = $Value[$i]
    if ($ch -eq '\') {
      $bsCount++
    } elseif ($ch -eq '"') {
      if ($bsCount -gt 0) { $null = $sb.Append('\', $bsCount * 2); $bsCount = 0 }
      $null = $sb.Append('\"')
    } else {
      if ($bsCount -gt 0) { $null = $sb.Append('\', $bsCount); $bsCount = 0 }
      $null = $sb.Append($ch)
    }
  }
  if ($bsCount -gt 0) { $null = $sb.Append('\', $bsCount * 2) }
  $null = $sb.Append('"')
  return $sb.ToString()
}

function Format-CmdBatchArgument([AllowEmptyString()][string]$Value) {
  if ($null -eq $Value -or $Value.Length -eq 0) { return '""' }
  $escaped = $Value.Replace('"', '\"')
  return '"' + $escaped + '"'
}

function Resolve-ExternalExecutable([string]$Exe) {
  if ([string]::IsNullOrWhiteSpace($Exe)) { return '' }
  if (Test-Path -LiteralPath $Exe -PathType Leaf) {
    return [IO.Path]::GetFullPath($Exe)
  }
  $found = Get-Command -Name $Exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($null -ne $found -and -not [string]::IsNullOrWhiteSpace($found.Source)) {
    return [string]$found.Source
  }
  return ''
}

function Get-EffectiveCommandTimeout([int]$DefaultSeconds) {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_CMD_TIMEOUT_SECONDS)) {
    $parsed = 0
    if ([int]::TryParse($env:PC_WAITER_CMD_TIMEOUT_SECONDS, [ref]$parsed) -and $parsed -gt 0) {
      return $parsed
    }
  }
  if ($DefaultSeconds -le 0) { return 60 }
  return $DefaultSeconds
}

function Stop-ExternalProcessTree([System.Diagnostics.Process]$Proc) {
  if ($null -eq $Proc) { return }
  $isUnix = ($PSVersionTable.Platform -eq 'Unix')
  if ($isUnix) {
    try { $Proc.Kill($true) } catch { try { $Proc.Kill() } catch { } }
    return
  }
  try {
    $kpsi = New-Object System.Diagnostics.ProcessStartInfo
    $kpsi.FileName = 'taskkill.exe'
    $kpsi.Arguments = "/PID $($Proc.Id) /T /F"
    $kpsi.UseShellExecute = $false
    $kpsi.CreateNoWindow = $true
    $kpsi.RedirectStandardOutput = $true
    $kpsi.RedirectStandardError = $true
    $kp = [System.Diagnostics.Process]::Start($kpsi)
    if ($null -ne $kp) {
      $null = $kp.WaitForExit(5000)
      $kp.Dispose()
    }
  } catch { }
  try {
    if (-not $Proc.HasExited) { $Proc.Kill() }
  } catch { }
}

function Invoke-ExternalCmd {
  param(
    [Parameter(Mandatory)][string]$Exe,
    [string[]]$CmdArgs = @(),
    [string]$StdinText = $null,
    [int]$TimeoutSeconds = 60
  )
  $resolved = Resolve-ExternalExecutable $Exe
  if ([string]::IsNullOrWhiteSpace($resolved)) {
    $msg = "Executable not found: $Exe"
    return [ordered]@{
      ExitCode = 127
      TimedOut = $false
      Stdout   = ''
      Stderr   = $msg
      Combined = $msg
    }
  }
  $deadlineSec = Get-EffectiveCommandTimeout $TimeoutSeconds
  $isUnix = ($PSVersionTable.Platform -eq 'Unix')
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = $script:Utf8NoBom
  $psi.StandardErrorEncoding = $script:Utf8NoBom
  $psi.WorkingDirectory = (Get-Location).ProviderPath
  if ($null -ne $StdinText) {
    $psi.RedirectStandardInput = $true
  }
  if (-not $isUnix -and $resolved -match '\.(?:cmd|bat)$') {
    $psi.FileName = if (-not [string]::IsNullOrWhiteSpace($env:ComSpec)) { $env:ComSpec } else { 'cmd.exe' }
    $argParts = New-Object 'System.Collections.Generic.List[string]'
    $argParts.Add('"' + $resolved + '"')
    foreach ($a in @($CmdArgs)) {
      $argParts.Add((Format-CmdBatchArgument ([string]$a)))
    }
    $psi.Arguments = '/d /c "' + ($argParts.ToArray() -join ' ') + '"'
  } else {
    $psi.FileName = $resolved
    $argParts = New-Object 'System.Collections.Generic.List[string]'
    foreach ($a in @($CmdArgs)) {
      $argParts.Add((Format-ProcessArgument ([string]$a)))
    }
    $psi.Arguments = ($argParts.ToArray() -join ' ')
  }

  $proc = [System.Diagnostics.Process]::Start($psi)
  if ($null -eq $proc) {
    $msg = "Failed to start executable: $resolved"
    return [ordered]@{ ExitCode = 126; TimedOut = $false; Stdout = ''; Stderr = $msg; Combined = $msg }
  }
  try {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $totalMs = $deadlineSec * 1000
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $stdinTimedOut = $false
    if ($null -ne $StdinText) {
      $inBytes = $script:Utf8NoBom.GetBytes($StdinText)
      try {
        $writeTask = $proc.StandardInput.BaseStream.WriteAsync($inBytes, 0, $inBytes.Length)
        $remWriteMs = [Math]::Max(1, $totalMs - [int]$sw.ElapsedMilliseconds)
        if (-not $writeTask.Wait($remWriteMs)) {
          $stdinTimedOut = $true
        } else {
          $flushTask = $proc.StandardInput.BaseStream.FlushAsync()
          $remFlushMs = [Math]::Max(1, $totalMs - [int]$sw.ElapsedMilliseconds)
          if (-not $flushTask.Wait($remFlushMs)) {
            $stdinTimedOut = $true
          } else {
            try { $proc.StandardInput.Close() } catch { }
          }
        }
      } catch [System.AggregateException] {
        # Child closed stdin or exited early; proceed to WaitForExit to capture exit status.
        try { $proc.StandardInput.Close() } catch { }
      } catch [System.IO.IOException] {
        try { $proc.StandardInput.Close() } catch { }
      }
    }
    $exited = $false
    if (-not $stdinTimedOut) {
      $remExitMs = [Math]::Max(0, $totalMs - [int]$sw.ElapsedMilliseconds)
      $exited = if ($remExitMs -gt 0) { $proc.WaitForExit($remExitMs) } else { $proc.HasExited }
    }
    if ($stdinTimedOut -or -not $exited) {
      Stop-ExternalProcessTree $proc
      if ($null -ne $StdinText) {
        try { $proc.StandardInput.Close() } catch { }
      }
      $null = $proc.WaitForExit(3000)
      try { $null = $outTask.Wait(1000) } catch { }
      try { $null = $errTask.Wait(1000) } catch { }
      $partialOut = if ($outTask.IsCompleted -and -not $outTask.IsFaulted) { $outTask.Result.TrimEnd("`r", "`n") } else { '' }
      $phaseNote = if ($stdinTimedOut) { ' (stdin write stalled)' } else { '' }
      $timeoutMsg = "Command timed out after ${deadlineSec}s${phaseNote}: $Exe"
      $combined = if ([string]::IsNullOrWhiteSpace($partialOut)) { $timeoutMsg } else { "$partialOut`n$timeoutMsg" }
      return [ordered]@{
        ExitCode = 124
        TimedOut = $true
        Stdout   = $partialOut
        Stderr   = $timeoutMsg
        Combined = $combined
      }
    }
    $null = $outTask.Wait(5000)
    $null = $errTask.Wait(5000)
    $stdoutText = if ($outTask.IsCompleted -and -not $outTask.IsFaulted) { $outTask.Result.TrimEnd("`r", "`n") } else { '' }
    $stderrText = if ($errTask.IsCompleted -and -not $errTask.IsFaulted) { $errTask.Result.TrimEnd("`r", "`n") } else { '' }
    $combinedText = if ([string]::IsNullOrWhiteSpace($stdoutText)) {
      $stderrText
    } elseif ([string]::IsNullOrWhiteSpace($stderrText)) {
      $stdoutText
    } else {
      "$stdoutText`n$stderrText"
    }
    return [ordered]@{
      ExitCode = [int]$proc.ExitCode
      TimedOut = $false
      Stdout   = $stdoutText
      Stderr   = $stderrText
      Combined = $combinedText
    }
  } finally {
    $proc.Dispose()
  }
}

function Get-PowerShellExe {
  if ($PSVersionTable.Platform -eq 'Unix') { return 'pwsh' }
  return 'powershell.exe'
}

function Invoke-ScriptOrCmd {
  param(
    [Parameter(Mandatory)][string]$Target,
    [string[]]$CmdArgs = @(),
    [int]$TimeoutSeconds = 900
  )
  if ($Target -match '\.ps1$') {
    $psExe = Get-PowerShellExe
    $psArgs = @('-NoProfile', '-NonInteractive')
    if ($PSVersionTable.Platform -ne 'Unix') { $psArgs += @('-ExecutionPolicy', 'Bypass') }
    $psArgs += @('-File', $Target)
    $psArgs += $CmdArgs
    return (Invoke-ExternalCmd -Exe $psExe -CmdArgs $psArgs -TimeoutSeconds $TimeoutSeconds)
  }
  return (Invoke-ExternalCmd -Exe $Target -CmdArgs $CmdArgs -TimeoutSeconds $TimeoutSeconds)
}

function Get-RepoUrl([System.Collections.IDictionary]$Cfg, [string]$RepoName) {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_REPO_URL)) {
    return $env:PC_WAITER_REPO_URL
  }
  $target = if (-not [string]::IsNullOrWhiteSpace($RepoName)) { $RepoName } else { $Cfg['Repo'] }
  return "https://github.com/$target.git"
}

function Get-RelayRepoUrl([System.Collections.IDictionary]$Cfg, [System.Collections.IDictionary]$RelayObj) {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_RELAY_URL)) {
    return $env:PC_WAITER_RELAY_URL
  }
  if ($RelayObj -and $RelayObj.Contains('relay_repo_url') -and -not [string]::IsNullOrWhiteSpace([string]$RelayObj['relay_repo_url'])) {
    return [string]$RelayObj['relay_repo_url']
  }
  return "https://github.com/$($Cfg['RelayRepo']).git"
}

function Get-RemoteBranchSha {
  param(
    [Parameter(Mandatory)][string]$RemoteUrl,
    [Parameter(Mandatory)][string]$BranchName
  )
  $ref = "refs/heads/$BranchName"
  $res = Invoke-ExternalCmd -Exe (Get-GitExe) -CmdArgs @('ls-remote', $RemoteUrl, $ref)
  if ($res['ExitCode'] -ne 0 -or $res['Combined'] -match '(?m)^fatal:') {
    return [ordered]@{
      Ok     = $false
      Sha    = ''
      Exists = $false
      Error  = $res['Combined'].Trim()
    }
  }
  $escapedRef = [regex]::Escape($ref)
  foreach ($line in @($res['Stdout'] -split '\r?\n')) {
    $trimmed = $line.Trim()
    if ($trimmed -cmatch "\A([0-9a-f]{40})\t$escapedRef\z") {
      return [ordered]@{
        Ok     = $true
        Sha    = $Matches[1]
        Exists = $true
        Error  = ''
      }
    }
  }
  return [ordered]@{
    Ok     = $true
    Sha    = ''
    Exists = $false
    Error  = ''
  }
}

function Read-WaiterRegistry {
  param(
    [Parameter(Mandatory)][string]$Path,
    [System.Collections.IDictionary]$Cfg = $null
  )
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    return [ordered]@{
      version     = 1
      updated_utc = ''
      waiters     = @()
    }
  }
  $raw = [IO.File]::ReadAllText($Path, $script:Utf8NoBom)
  $data = ConvertFrom-JsonStrict -Text $raw -Context $Path
  if (-not ($data -is [System.Collections.IDictionary])) {
    throw "Registry root must be a JSON object: $Path"
  }
  if (-not $data.Contains('waiters')) {
    throw "Registry missing required 'waiters' array: $Path"
  }
  $rawWaiters = $data['waiters']
  if ($null -eq $rawWaiters) {
    throw "Registry 'waiters' field cannot be null: $Path"
  }
  if ($rawWaiters -is [string] -or $rawWaiters -is [System.Collections.IDictionary]) {
    throw "Registry 'waiters' field must be an array: $Path"
  }
  $seenIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
  $waiters = New-Object 'System.Collections.Generic.List[object]'
  foreach ($entry in @($rawWaiters)) {
    if (-not ($entry -is [System.Collections.IDictionary])) {
      throw "Registry waiter entry must be an object: $Path"
    }
    if (-not $entry.Contains('id') -or [string]::IsNullOrWhiteSpace([string]$entry['id'])) {
      throw "Registry waiter entry missing required 'id': $Path"
    }
    $norm = if ($null -ne $Cfg) { Normalize-WaiterSpec -Raw $entry -Cfg $Cfg } else { $entry }
    if (-not $seenIds.Add([string]$norm['id'])) {
      throw "Duplicate waiter id in registry '$($norm['id'])': $Path"
    }
    $waiters.Add($norm)
  }
  $ver = if ($data.Contains('version') -and $null -ne $data['version']) { [int]$data['version'] } else { 1 }
  $upd = if ($data.Contains('updated_utc') -and $null -ne $data['updated_utc']) { [string]$data['updated_utc'] } else { '' }
  return [ordered]@{
    version     = $ver
    updated_utc = $upd
    waiters     = $waiters.ToArray()
  }
}

function Move-FileAtomicReplace {
  param(
    [Parameter(Mandatory)][string]$SourcePath,
    [Parameter(Mandatory)][string]$DestinationPath
  )
  if (Test-Path -LiteralPath $DestinationPath -PathType Container) {
    throw "Atomic replace destination is a directory, not a file: $DestinationPath"
  }
  if (Test-Path -LiteralPath $DestinationPath -PathType Leaf) {
    # Issue 3517 (Codex sol #2): Use File.Replace with explicit C# null backup ([NullString]::Value)
    # so Windows PS 5.1 never deletes an existing destination before moving when the temp file is locked
    # (Move-Item -Force removes Destination first), and Linux pwsh 7 performs atomic rename(2).
    [IO.File]::Replace($SourcePath, $DestinationPath, [NullString]::Value, $true)
  } else {
    [IO.File]::Move($SourcePath, $DestinationPath)
  }
}

function Write-WaiterRegistryAtomic {
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Registry,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  if (Test-Path -LiteralPath $Path -PathType Container) {
    throw "Registry destination is a directory, not a file: $Path"
  }
  $dir = Split-Path -Path $Path -Parent
  if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
    $null = [IO.Directory]::CreateDirectory($dir)
  }
  $waiterArr = @($Registry['waiters'])
  $payload = [ordered]@{
    version     = if ($Registry.Contains('version') -and $null -ne $Registry['version']) { [int]$Registry['version'] } else { 1 }
    updated_utc = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
    waiters     = $waiterArr
  }
  $jsonText = ($payload | ConvertTo-Json -Depth 12) + "`r`n"
  $tmpPath = "$Path.tmp.$PID.$([guid]::NewGuid().ToString('N'))"
  try {
    [IO.File]::WriteAllText($tmpPath, $jsonText, $script:Utf8NoBom)
    # Fail closed: read back and parse temp file before replacing live registry.
    $verifyText = [IO.File]::ReadAllText($tmpPath, $script:Utf8NoBom)
    $verifyObj = ConvertFrom-JsonStrict -Text $verifyText -Context $tmpPath
    if (-not ($verifyObj -is [System.Collections.IDictionary]) -or -not $verifyObj.Contains('waiters')) {
      throw "Serialized temp registry failed validation: $tmpPath"
    }
    $testTmpLock = $null
    try {
      if ($env:PC_RUNNER_TEST -eq '1' -and $env:PC_WAITER_TEST_LOCK_REG_TMP -eq '1') {
        $testTmpLock = [IO.File]::Open($tmpPath, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
      }
      Move-FileAtomicReplace -SourcePath $tmpPath -DestinationPath $Path
    } finally {
      if ($null -ne $testTmpLock) {
        $testTmpLock.Dispose()
      }
    }
  } catch {
    if (Test-Path -LiteralPath $tmpPath -PathType Leaf) {
      try { Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue } catch { }
    }
    throw
  }
}

function Resolve-InsideRoot {
  param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$Candidate,
    [string]$Label = 'path'
  )
  if ([string]::IsNullOrWhiteSpace($Candidate)) {
    throw "Empty $Label"
  }
  $fullRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
  $joined = if ([IO.Path]::IsPathRooted($Candidate)) { $Candidate } else { Join-Path $fullRoot $Candidate }
  $full = [IO.Path]::GetFullPath($joined).TrimEnd('\', '/')
  $sep = [IO.Path]::DirectorySeparatorChar
  if ($full -ine $fullRoot -and -not $full.StartsWith($fullRoot + $sep, [StringComparison]::OrdinalIgnoreCase)) {
    throw "$Label must stay inside PcRoot ($fullRoot): $Candidate"
  }
  return $full
}

function Test-PathNestedOrEqual {
  param(
    [Parameter(Mandatory)][string]$ChildPath,
    [Parameter(Mandatory)][string]$ParentPath
  )
  $childNorm = [IO.Path]::GetFullPath($ChildPath).TrimEnd('\', '/')
  $parentNorm = [IO.Path]::GetFullPath($ParentPath).TrimEnd('\', '/')
  $cmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  if ([string]::Equals($childNorm, $parentNorm, $cmp)) { return $true }
  $sep = [IO.Path]::DirectorySeparatorChar
  return $childNorm.StartsWith($parentNorm + $sep, $cmp)
}

function Expand-WaiterTokens {
  param(
    [AllowEmptyString()][string]$Template,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Tokens
  )
  if ([string]::IsNullOrEmpty($Template)) { return '' }
  $out = $Template
  foreach ($k in $Tokens.Keys) {
    $out = $out.Replace("{$k}", [string]$Tokens[$k])
  }
  return $out
}

function Normalize-WaiterSpec {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Raw,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  $nowIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
  $idVal = if ($Raw.Contains('id')) { [string]$Raw['id'] } else { '' }
  if ($idVal -cnotmatch '\A[A-Za-z0-9._-]{1,80}\z' -or $idVal.Contains('..')) {
    throw "Invalid waiter id (expected 1-80 chars of A-Za-z0-9._-): '$idVal'"
  }
  $labelVal = if ($Raw.Contains('label') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['label'])) { [string]$Raw['label'] } else { $idVal.ToUpperInvariant() }
  $skipChecksVal = $Raw.Contains('skip_checks') -and [bool]$Raw['skip_checks']
  $stateVal = if ($Raw.Contains('state') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['state'])) {
    [string]$Raw['state']
  } elseif ($skipChecksVal) {
    'waiting_deps'
  } else {
    'waiting_checks'
  }
  if ($stateVal -notin $script:ValidStates) {
    throw "Invalid waiter state '$stateVal'"
  }
  $ttlVal = if ($Raw.Contains('ttl_hours') -and $null -ne $Raw['ttl_hours']) { [double]$Raw['ttl_hours'] } else { 24.0 }
  if ($ttlVal -le 0 -or $ttlVal -gt 168) {
    throw "ttl_hours must be in (0, 168], got $ttlVal"
  }
  $pinVal = if ($Raw.Contains('pin') -and $null -ne $Raw['pin']) { ([string]$Raw['pin']).Trim() } else { '' }
  if (-not [string]::IsNullOrWhiteSpace($pinVal) -and $pinVal -cnotmatch '\A[0-9a-f]{40}\z') {
    throw "pin must be a 40-char lowercase hex commit SHA, got '$pinVal'"
  }
  if ($stateVal -eq 'waiting_checks' -and [string]::IsNullOrWhiteSpace($pinVal)) {
    throw "Waiter '$idVal' in waiting_checks requires a 40-hex 'pin'"
  }
  $ctrlVal = if ($Raw.Contains('control_pin') -and $null -ne $Raw['control_pin']) { ([string]$Raw['control_pin']).Trim() } else { '' }
  if (-not [string]::IsNullOrWhiteSpace($ctrlVal) -and $ctrlVal -ne 'origin/main' -and $ctrlVal -cnotmatch '\A[0-9a-f]{40}\z') {
    throw "control_pin must be a 40-hex SHA or 'origin/main', got '$ctrlVal'"
  }
  $prNum = if ($Raw.Contains('pr_number') -and $null -ne $Raw['pr_number'] -and [int]$Raw['pr_number'] -gt 0) { [int]$Raw['pr_number'] } else { $null }
  foreach ($flag in @('repin_fast_forward', 'enforce_max_rounds')) {
    if ($Raw.Contains($flag) -and $Raw[$flag] -isnot [bool]) { throw "$flag must be a JSON boolean" }
  }
  if ($Raw['enforce_max_rounds'] -and -not $prNum) { throw 'enforce_max_rounds requires pr_number' }
  $redMinutes = if ($null -ne $Raw['red_escalate_minutes']) { [double]$Raw['red_escalate_minutes'] } else { 15.0 }
  if ($redMinutes -le 0 -or [double]::IsNaN($redMinutes) -or [double]::IsInfinity($redMinutes)) {
    throw 'red_escalate_minutes must be positive and finite'
  }
  $createdVal = if ($Raw.Contains('created_utc') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['created_utc'])) {
    $null = Parse-IsoUtc ([string]$Raw['created_utc']) 'created_utc'
    [string]$Raw['created_utc']
  } else {
    $nowIso
  }

  $depsIn = if ($Raw.Contains('deps') -and ($Raw['deps'] -is [System.Collections.IDictionary])) { $Raw['deps'] } else { [ordered]@{} }
  $queueDone = @()
  if ($depsIn.Contains('queue_done') -and $null -ne $depsIn['queue_done']) {
    foreach ($qd in @($depsIn['queue_done'])) {
      $qds = [string]$qd
      if ($qds -cnotmatch '\A[A-Za-z0-9._-]+\.bat\z' -or $qds.Contains('..')) {
        throw "Invalid deps.queue_done bat name: '$qds'"
      }
      $queueDone += $qds
    }
  }
  $evPats = @()
  if ($depsIn.Contains('event_patterns') -and $null -ne $depsIn['event_patterns']) {
    $existingEvLines = if (Test-Path -LiteralPath $Cfg['EventsPath'] -PathType Leaf) {
      @([IO.File]::ReadAllLines($Cfg['EventsPath'], $script:Utf8NoBom))
    } else { @() }
    foreach ($ep in @($depsIn['event_patterns'])) {
      if ($ep -is [string]) {
        $evPats += [ordered]@{ pattern = $ep; after_count = 0 }
      } elseif ($ep -is [System.Collections.IDictionary]) {
        $pat = [string]$ep['pattern']
        if ([string]::IsNullOrWhiteSpace($pat)) { throw 'deps.event_patterns entry missing pattern' }
        $afterCount = if ($ep.Contains('after_count') -and $null -ne $ep['after_count']) {
          [int]$ep['after_count']
        } elseif ($ep.Contains('only_new') -and [bool]$ep['only_new']) {
          @($existingEvLines | Where-Object { $_ -match $pat }).Count
        } else {
          0
        }
        $evPats += [ordered]@{ pattern = $pat; after_count = $afterCount }
      }
    }
  }
  $minFree = if ($depsIn.Contains('min_free_gb') -and $null -ne $depsIn['min_free_gb']) { [double]$depsIn['min_free_gb'] } else { 42.0 }
  $depsOut = [ordered]@{
    queue_done              = $queueDone
    allow_failed_dep        = ($depsIn.Contains('allow_failed_dep') -and [bool]$depsIn['allow_failed_dep'])
    event_patterns          = $evPats
    min_free_gb             = $minFree
    wait_godot_import       = ($depsIn.Contains('wait_godot_import') -and [bool]$depsIn['wait_godot_import'])
    import_hold_max_minutes = if ($depsIn.Contains('import_hold_max_minutes') -and $null -ne $depsIn['import_hold_max_minutes']) { [int]$depsIn['import_hold_max_minutes'] } else { 90 }
    import_hold_started_utc = if ($depsIn.Contains('import_hold_started_utc')) { [string]$depsIn['import_hold_started_utc'] } else { '' }
    low_disk_logged         = ($depsIn.Contains('low_disk_logged') -and [bool]$depsIn['low_disk_logged'])
  }

  $relayOut = [ordered]@{ enabled = $false; tag = ''; job = ''; mode = 'results'; stage_dir = ''; relay_repo_url = ''; verified_sha = '' }
  if ($Raw.Contains('relay') -and ($Raw['relay'] -is [System.Collections.IDictionary])) {
    $rIn = $Raw['relay']
    $rTag = if ($rIn.Contains('tag')) { ([string]$rIn['tag']).Trim() } else { '' }
    $rEnabled = if ($rIn.Contains('enabled')) { [bool]$rIn['enabled'] } else { (-not [string]::IsNullOrWhiteSpace($rTag)) }
    if ($rEnabled) {
      if ($rTag -cnotmatch '\Apc-out-[A-Za-z0-9._-]{1,80}\z' -or $rTag.Contains('..')) {
        throw "Invalid relay.tag (expected pc-out-<name>): '$rTag'"
      }
      $rMode = if ($rIn.Contains('mode') -and -not [string]::IsNullOrWhiteSpace([string]$rIn['mode'])) { [string]$rIn['mode'] } else { 'results' }
      if ($rMode -notin @('results', 'staged')) { throw "relay.mode must be 'results' or 'staged', got '$rMode'" }
      $rJob = if ($rIn.Contains('job') -and -not [string]::IsNullOrWhiteSpace([string]$rIn['job'])) { [string]$rIn['job'] } else { $rTag.Substring(7) }
      $relayOut = [ordered]@{
        enabled        = $true
        tag            = $rTag
        job            = $rJob
        mode           = $rMode
        stage_dir      = if ($rIn.Contains('stage_dir')) { [string]$rIn['stage_dir'] } else { '' }
        relay_repo_url = if ($rIn.Contains('relay_repo_url')) { [string]$rIn['relay_repo_url'] } else { '' }
        verified_sha   = if ($rIn.Contains('verified_sha')) { [string]$rIn['verified_sha'] } else { '' }
      }
    }
  }

  $queueOut = $null
  if ($Raw.Contains('queue') -and ($Raw['queue'] -is [System.Collections.IDictionary])) {
    $qIn = $Raw['queue']
    $qDir = if ($qIn.Contains('queue_dir') -and -not [string]::IsNullOrWhiteSpace([string]$qIn['queue_dir'])) { [string]$qIn['queue_dir'] } else { 'queue' }
    if ($qDir -notin @('queue', 'queue_b')) { throw "queue.queue_dir must be 'queue' or 'queue_b', got '$qDir'" }
    $qBat = if ($qIn.Contains('bat_name')) { [string]$qIn['bat_name'] } else { '' }
    if ($qBat -cnotmatch '\A[A-Za-z0-9._-]+\.bat\z' -or $qBat.Contains('..')) {
      throw "Invalid queue.bat_name: '$qBat'"
    }
    $qHdr = if ($qIn.Contains('queue_header') -and -not [string]::IsNullOrWhiteSpace([string]$qIn['queue_header'])) { ([string]$qIn['queue_header']).Trim() } else { 'rem PC_GPU_QUEUE=staged 6 8' }
    if ($qHdr -match '[\r\n]' -or $qHdr -cnotmatch '\Arem PC_GPU_QUEUE=(?:staged|shared|solo)(?: [1-9]\d* [1-9]\d*)?\z') {
      throw "Invalid queue.queue_header: '$qHdr'"
    }
    $qComment = if ($qIn.Contains('comment')) { [string]$qIn['comment'] } else { '' }
    if ($qComment -match '[\r\n]') { throw 'queue.comment must be a single line' }
    $qArgs = if ($qIn.Contains('bat_args')) { [string]$qIn['bat_args'] } else { '' }
    if ($qArgs -match '[\r\n|&<>]') { throw "queue.bat_args must not contain newlines or shell operators (| & < >): '$qArgs'" }
    $qRepoPath = if ($qIn.Contains('bat_repo_path')) { [string]$qIn['bat_repo_path'] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($qRepoPath) -and ($qRepoPath.Contains('..') -or [IO.Path]::IsPathRooted($qRepoPath))) {
      throw "Invalid queue.bat_repo_path: '$qRepoPath'"
    }
    $batSrc = if ($qIn.Contains('bat_source') -and -not [string]::IsNullOrWhiteSpace([string]$qIn['bat_source'])) { [string]$qIn['bat_source'] } else { 'direct' }
    if ($batSrc -notin @('repo', 'file', 'direct')) { throw "queue.bat_source must be repo, file, or direct, got '$batSrc'" }
    $needFiles = @()
    if ($qIn.Contains('need_files') -and $null -ne $qIn['need_files']) {
      foreach ($nf in @($qIn['need_files'])) { $needFiles += [string]$nf }
    }
    $qDeferTail = ($qIn.Contains('defer_tail_relay') -and [bool]$qIn['defer_tail_relay'])
    if ($qDeferTail -and -not [bool]$relayOut['enabled']) {
      throw "Waiter '$idVal' sets queue.defer_tail_relay=true with relay.enabled=false (cannot disable job tail relay without an enabled waiter relay publisher)"
    }
    $qDispatchBat = if ($qIn.Contains('dispatch_bat')) { [string]$qIn['dispatch_bat'] } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($qDispatchBat) -and ($qDispatchBat -cnotmatch '\A[A-Za-z0-9._-]+\.bat\z' -or $qDispatchBat.Contains('..'))) {
      throw "Invalid queue.dispatch_bat: '$qDispatchBat'"
    }
    $qDispatchUtc = if ($qIn.Contains('dispatch_intended_utc') -and -not [string]::IsNullOrWhiteSpace([string]$qIn['dispatch_intended_utc'])) {
      $null = Parse-IsoUtc ([string]$qIn['dispatch_intended_utc']) "$idVal.queue.dispatch_intended_utc"
      [string]$qIn['dispatch_intended_utc']
    } else { '' }
    $queueOut = [ordered]@{
      queue_dir             = $qDir
      bat_name              = $qBat
      queue_header          = $qHdr
      comment               = $qComment
      job_dir               = if ($qIn.Contains('job_dir')) { [string]$qIn['job_dir'] } else { '' }
      board_repo            = if ($qIn.Contains('board_repo')) { [string]$qIn['board_repo'] } else { '' }
      bat_source            = $batSrc
      bat_repo_path         = $qRepoPath
      bat_local_path        = if ($qIn.Contains('bat_local_path')) { [string]$qIn['bat_local_path'] } else { '' }
      bat_dest_name         = if ($qIn.Contains('bat_dest_name')) { [string]$qIn['bat_dest_name'] } else { '' }
      bat_args              = $qArgs
      require_bat_match     = if ($qIn.Contains('require_bat_match')) { [string]$qIn['require_bat_match'] } else { '' }
      forbid_jw_step_parens = if ($qIn.Contains('forbid_jw_step_parens')) { [bool]$qIn['forbid_jw_step_parens'] } else { $true }
      verify_head_receipts  = ($qIn.Contains('verify_head_receipts') -and [bool]$qIn['verify_head_receipts'])
      need_files            = $needFiles
      fail_on_gate_over     = ($qIn.Contains('fail_on_gate_over') -and [bool]$qIn['fail_on_gate_over'])
      queued_utc            = if ($qIn.Contains('queued_utc')) { [string]$qIn['queued_utc'] } else { '' }
      adopted_existing      = ($qIn.Contains('adopted_existing') -and [bool]$qIn['adopted_existing'])
      bat_target            = if ($qIn.Contains('bat_target')) { [string]$qIn['bat_target'] } else { '' }
      bat_args_expanded     = if ($qIn.Contains('bat_args_expanded')) { [string]$qIn['bat_args_expanded'] } else { '' }
      attempt_receipt_path  = if ($qIn.Contains('attempt_receipt_path')) { [string]$qIn['attempt_receipt_path'] } else { '' }
      head_receipt_path     = if ($qIn.Contains('head_receipt_path')) { [string]$qIn['head_receipt_path'] } else { '' }
      control_receipt_path  = if ($qIn.Contains('control_receipt_path')) { [string]$qIn['control_receipt_path'] } else { '' }
      allow_unbound_attempt = ($qIn.Contains('allow_unbound_attempt') -and [bool]$qIn['allow_unbound_attempt'])
      defer_tail_relay      = $qDeferTail
      deferred_tail_relay   = ($qIn.Contains('deferred_tail_relay') -and [bool]$qIn['deferred_tail_relay'])
      dispatch_intended     = ($qIn.Contains('dispatch_intended') -and [bool]$qIn['dispatch_intended'])
      dispatch_bat          = $qDispatchBat
      dispatch_intended_utc = $qDispatchUtc
    }
  }

  $lookOut = [ordered]@{ enabled = $false; branch = ''; title = ''; brief = ''; brief_file = ''; provider = 'antigravity'; model = 'gemini-4-neon'; t3_cmd = ''; t3_repo = ''; pass_only = $true; thread_id = ''; started_utc = ''; look_ttl_hours = 8; look_branch_sha = '' }
  if ($Raw.Contains('look') -and ($Raw['look'] -is [System.Collections.IDictionary])) {
    $lIn = $Raw['look']
    $lEnabled = ($lIn.Contains('enabled') -and [bool]$lIn['enabled'])
    if ($lEnabled) {
      $lBr = if ($lIn.Contains('branch')) { ([string]$lIn['branch']).Trim() } else { '' }
      if ([string]::IsNullOrWhiteSpace($lBr)) { throw "look.enabled requires look.branch" }
      $lookOut = [ordered]@{
        enabled         = $true
        branch          = $lBr
        title           = if ($lIn.Contains('title') -and -not [string]::IsNullOrWhiteSpace([string]$lIn['title'])) { [string]$lIn['title'] } else { "Neon look $labelVal" }
        brief           = if ($lIn.Contains('brief')) { [string]$lIn['brief'] } else { '' }
        brief_file      = if ($lIn.Contains('brief_file')) { [string]$lIn['brief_file'] } else { '' }
        provider        = if ($lIn.Contains('provider') -and -not [string]::IsNullOrWhiteSpace([string]$lIn['provider'])) { [string]$lIn['provider'] } else { 'antigravity' }
        model           = if ($lIn.Contains('model') -and -not [string]::IsNullOrWhiteSpace([string]$lIn['model'])) { [string]$lIn['model'] } else { 'gemini-4-neon' }
        t3_cmd          = if ($lIn.Contains('t3_cmd')) { [string]$lIn['t3_cmd'] } else { '' }
        t3_repo         = if ($lIn.Contains('t3_repo')) { [string]$lIn['t3_repo'] } else { '' }
        pass_only       = if ($lIn.Contains('pass_only')) { [bool]$lIn['pass_only'] } else { $true }
        thread_id       = if ($lIn.Contains('thread_id')) { [string]$lIn['thread_id'] } else { '' }
        started_utc     = if ($lIn.Contains('started_utc')) { [string]$lIn['started_utc'] } else { '' }
        look_ttl_hours  = if ($lIn.Contains('look_ttl_hours') -and $null -ne $lIn['look_ttl_hours']) { [double]$lIn['look_ttl_hours'] } else { 8.0 }
        look_branch_sha = if ($lIn.Contains('look_branch_sha')) { [string]$lIn['look_branch_sha'] } else { '' }
      }
    }
  }

  $resIn = if ($Raw.Contains('result') -and ($Raw['result'] -is [System.Collections.IDictionary])) { $Raw['result'] } else { [ordered]@{} }
  $resultOut = [ordered]@{
    reason             = if ($resIn.Contains('reason')) { [string]$resIn['reason'] } else { '' }
    attempt_dir        = if ($resIn.Contains('attempt_dir')) { [string]$resIn['attempt_dir'] } else { '' }
    stage_dir_resolved = if ($resIn.Contains('stage_dir_resolved')) { [string]$resIn['stage_dir_resolved'] } else { '' }
    finished_queue_bat     = if ($resIn.Contains('finished_queue_bat')) { [string]$resIn['finished_queue_bat'] } else { '' }
    finished_queue_bat_sig = if ($resIn.Contains('finished_queue_bat_sig')) { [string]$resIn['finished_queue_bat_sig'] } else { '' }
    queue_failed       = ($resIn.Contains('queue_failed') -and [bool]$resIn['queue_failed'])
    done_line          = if ($resIn.Contains('done_line')) { [string]$resIn['done_line'] } else { '' }
    gate_over          = if ($resIn.Contains('gate_over')) { [string]$resIn['gate_over'] } else { '' }
    missing_files      = if ($resIn.Contains('missing_files') -and $null -ne $resIn['missing_files']) { @($resIn['missing_files'] | ForEach-Object { [string]$_ }) } else { @() }
    relay_sha           = if ($resIn.Contains('relay_sha')) { [string]$resIn['relay_sha'] } else { '' }
    relay_event_logged  = ($resIn.Contains('relay_event_logged') -and [bool]$resIn['relay_event_logged'])
    look_skipped        = ($resIn.Contains('look_skipped') -and [bool]$resIn['look_skipped'])
    look_skip_reason    = if ($resIn.Contains('look_skip_reason')) { [string]$resIn['look_skip_reason'] } else { '' }
    cancel_during_phase = if ($resIn.Contains('cancel_during_phase')) { [string]$resIn['cancel_during_phase'] } else { '' }
    finished_utc        = if ($resIn.Contains('finished_utc')) { [string]$resIn['finished_utc'] } else { '' }
  }

  $staleReasonVal = if ($Raw.Contains('stale_reason') -and $null -ne $Raw['stale_reason']) { ([string]$Raw['stale_reason']).Trim() } else { '' }
  $staleDetailVal = if ($Raw.Contains('stale_detail') -and $null -ne $Raw['stale_detail']) { [string]$Raw['stale_detail'] } else { '' }
  $staleUtcVal = if ($Raw.Contains('stale_utc') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['stale_utc'])) {
    $null = Parse-IsoUtc ([string]$Raw['stale_utc']) 'stale_utc'
    [string]$Raw['stale_utc']
  } else { '' }
  $resultCollectOnlyVal = (($Raw.Contains('result_collect_only') -and [bool]$Raw['result_collect_only']) -or ($stateVal -ceq 'collecting') -or (-not [string]::IsNullOrWhiteSpace($staleReasonVal)))
  $skipLookVal = (($Raw.Contains('skip_look') -and [bool]$Raw['skip_look']) -or $resultCollectOnlyVal)
  $graceMinVal = if ($Raw.Contains('collect_missing_grace_minutes') -and $null -ne $Raw['collect_missing_grace_minutes']) { [double]$Raw['collect_missing_grace_minutes'] } else { 15.0 }
  if ($graceMinVal -le 0 -or $graceMinVal -gt 1440) {
    throw "collect_missing_grace_minutes must be in (0, 1440], got $graceMinVal"
  }
  $missingBatSinceVal = if ($Raw.Contains('missing_bat_since_utc') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['missing_bat_since_utc'])) {
    $null = Parse-IsoUtc ([string]$Raw['missing_bat_since_utc']) 'missing_bat_since_utc'
    [string]$Raw['missing_bat_since_utc']
  } else { '' }

  return [ordered]@{
    id                            = $idVal
    label                         = $labelVal
    state                         = $stateVal
    phase_claimed                 = if ($Raw.Contains('phase_claimed')) { [string]$Raw['phase_claimed'] } else { '' }
    phase_claimed_utc             = if ($Raw.Contains('phase_claimed_utc')) { [string]$Raw['phase_claimed_utc'] } else { '' }
    stale_reason                  = $staleReasonVal
    stale_detail                  = $staleDetailVal
    stale_utc                     = $staleUtcVal
    result_collect_only           = $resultCollectOnlyVal
    skip_look                     = $skipLookVal
    collect_missing_grace_minutes = $graceMinVal
    missing_bat_since_utc         = $missingBatSinceVal
    created_utc                   = $createdVal
    updated_utc                   = if ($Raw.Contains('updated_utc') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['updated_utc'])) { [string]$Raw['updated_utc'] } else { $nowIso }
    ttl_hours                     = $ttlVal
    repo                          = if ($Raw.Contains('repo') -and -not [string]::IsNullOrWhiteSpace([string]$Raw['repo'])) { [string]$Raw['repo'] } else { $Cfg['Repo'] }
    branch                        = if ($Raw.Contains('branch') -and $null -ne $Raw['branch']) { ([string]$Raw['branch']).Trim() } else { '' }
    pin                           = $pinVal
    control_pin                   = $ctrlVal
    pr_number                     = $prNum
    repin_fast_forward            = [bool]$Raw['repin_fast_forward']
    enforce_max_rounds            = [bool]$Raw['enforce_max_rounds']
    warned_short_pins             = @($Raw['warned_short_pins'] | Where-Object { $_ -match '^[0-9a-f]{8}$' })
    red_escalate_minutes          = $redMinutes
    red_check                     = $Raw['red_check']
    skip_checks                   = $skipChecksVal
    fail_on_red_checks            = ($Raw.Contains('fail_on_red_checks') -and [bool]$Raw['fail_on_red_checks'])
    deps                          = $depsOut
    queue                         = $queueOut
    relay                         = $relayOut
    look                          = $lookOut
    result                        = $resultOut
  }
}

function Add-Waiter {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Spec,
    [System.Collections.IDictionary]$Cfg = $null,
    [switch]$ReplaceTerminal,
    [switch]$IsDryRun
  )
  if ($null -eq $Cfg) { $Cfg = Get-WaiterConfig }
  $normalized = Normalize-WaiterSpec -Raw $Spec -Cfg $Cfg
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $reg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $list = New-Object 'System.Collections.Generic.List[object]'
    $replaced = $false
    foreach ($existing in @($reg['waiters'])) {
      if ([string]$existing['id'] -ceq $normalized['id']) {
        $exState = [string]$existing['state']
        if (-not $ReplaceTerminal) {
          throw "Waiter id '$($normalized['id'])' already exists (state=$exState)"
        }
        if ($exState -notin $script:TerminalStates) {
          throw "Cannot replace active waiter '$($normalized['id'])' (state=$exState); cancel it first"
        }
        $replaced = $true
        continue
      }
      $list.Add($existing)
    }
    $list.Add($normalized)
    $reg['waiters'] = $list.ToArray()
    if (-not $IsDryRun) {
      Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $reg -Cfg $Cfg
      Write-WaiterLog -Cfg $Cfg -Message "added waiter '$($normalized['id'])' (state=$($normalized['state']), ttl=$($normalized['ttl_hours'])h, replaced=$replaced)"
    }
    return $normalized
  } finally {
    $lock.Dispose()
  }
}

function Get-Waiters {
  param(
    [System.Collections.IDictionary]$Cfg = $null
  )
  if ($null -eq $Cfg) { $Cfg = Get-WaiterConfig }
  $reg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
  return ,(@($reg['waiters']))
}

function Cancel-Waiter {
  param(
    [Parameter(Mandatory)][string]$WaiterId,
    [System.Collections.IDictionary]$Cfg = $null,
    [switch]$IsDryRun
  )
  if ($null -eq $Cfg) { $Cfg = Get-WaiterConfig }
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $reg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $found = $null
    foreach ($w in @($reg['waiters'])) {
      if ([string]$w['id'] -ceq $WaiterId) {
        $found = $w
        break
      }
    }
    if ($null -eq $found) {
      throw "Waiter not found: $WaiterId"
    }
    $prevState = [string]$found['state']
    if ($prevState -in $script:TerminalStates) {
      return $found
    }
    $nowIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
    $claimedPhase = if ($found.Contains('phase_claimed')) { [string]$found['phase_claimed'] } else { '' }
    if (-not $found.Contains('result') -or -not ($found['result'] -is [System.Collections.IDictionary])) {
      $found['result'] = [ordered]@{}
    }
    $hasQueue = ($found.Contains('queue') -and ($found['queue'] -is [System.Collections.IDictionary]))
    $relayEnabled = ($found.Contains('relay') -and ($found['relay'] -is [System.Collections.IDictionary]) -and [bool]$found['relay']['enabled'])
    $deferredFlag = ($hasQueue -and $found['queue'].Contains('deferred_tail_relay') -and [bool]$found['queue']['deferred_tail_relay'])

    # Issue 3517 (Codex sol #1/#2; Artoo PR #3547): If a pre-dispatch waiter already exposed its own bat
    # on disk before a crash, detect it under lock so cancellation never abandons a live deferred-relay bat
    # without its sole publisher. If a candidate bat is unreadable, fail closed and preserve intent/state.
    $preDispatchExposed = $null
    if ($prevState -in @('waiting_checks', 'waiting_deps') -and $hasQueue) {
      $preDispatchExposed = Find-ExposedDispatchedBat -Waiter $found -Cfg $Cfg
      if ([bool]$preDispatchExposed['Unreadable']) {
        throw "Waiter '$WaiterId' cannot be cancelled while candidate queue bat '$($preDispatchExposed['BatPath'])' ($($preDispatchExposed['Location'])) is unreadable ($($preDispatchExposed['Error'])); holding state '$prevState'"
      }
      if (-not $preDispatchExposed['Found'] -and $found['queue'].Contains('dispatch_intended') -and [bool]$found['queue']['dispatch_intended']) {
        $found['queue']['dispatch_intended'] = $false
      }
    }

    $isAlreadyDispatched = ($prevState -in @('queued', 'collecting', 'relaying')) -or
                           ($null -ne $preDispatchExposed -and [bool]$preDispatchExposed['Found'])
    $isDeferredRelay = $isAlreadyDispatched -and ($claimedPhase -cne 'looking') -and
                       ($deferredFlag -or $relayEnabled -or ($null -ne $preDispatchExposed -and [bool]$preDispatchExposed['DeferredByFile']))
    $lbl = if ($found.Contains('label') -and -not [string]::IsNullOrWhiteSpace([string]$found['label'])) { [string]$found['label'] } else { $WaiterId }

    if ($isDeferredRelay) {
      $targetState = if ($prevState -ceq 'relaying') { 'relaying' } else { 'collecting' }
      $found['state'] = $targetState
      $found['stale_reason'] = 'cancelled'
      $found['stale_detail'] = "cancelled by operator (was $prevState)"
      if ([string]::IsNullOrWhiteSpace([string]$found['stale_utc'])) {
        $found['stale_utc'] = $nowIso
      }
      $found['result_collect_only'] = $true
      $found['skip_look'] = $true
      $found['updated_utc'] = $nowIso
      if ($hasQueue) {
        $found['queue']['dispatch_intended'] = $false
        if ($null -ne $preDispatchExposed -and [bool]$preDispatchExposed['Found']) {
          if ([string]::IsNullOrWhiteSpace([string]$found['queue']['queued_utc'])) {
            $found['queue']['queued_utc'] = if (-not [string]::IsNullOrWhiteSpace([string]$found['queue']['dispatch_intended_utc'])) {
              [string]$found['queue']['dispatch_intended_utc']
            } else {
              $nowIso
            }
          }
          if ([bool]$preDispatchExposed['DeferredByFile']) {
            $found['queue']['deferred_tail_relay'] = $true
          }
        }
      }
      $extraNote = ''
      if (-not [string]::IsNullOrWhiteSpace($claimedPhase)) {
        $found['result']['cancel_during_phase'] = $claimedPhase
        $extraNote = "; phase '$claimedPhase' already committed to start (in-flight external action was not aborted)"
      } elseif ($hasQueue) {
        $extraNote = "; dispatched bat $($found['queue']['bat_name']) left untouched (never pulled)"
      }
      $found['result']['reason'] = "cancelled by operator (was $prevState); keeping in $targetState to collect and relay deferred exact-pin results (optional look skipped)$extraNote"
      if (-not $IsDryRun) {
        Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $reg -Cfg $Cfg
      }
      $null = Write-WaiterEvent -Cfg $Cfg -Message "$lbl CANCELLED ($WaiterId): cancelled by operator (was $prevState); keeping in $targetState to collect deferred-relay results (optional look skipped)$extraNote" -IsDryRun:$IsDryRun
      return $found
    }

    $found['state'] = 'cancelled'
    $found['updated_utc'] = $nowIso
    $extraNote = ''
    if (-not [string]::IsNullOrWhiteSpace($claimedPhase)) {
      $found['result']['cancel_during_phase'] = $claimedPhase
      $extraNote = "; phase '$claimedPhase' already committed to start (in-flight external action was not aborted)"
    } elseif ($isAlreadyDispatched -and $hasQueue) {
      $extraNote = "; queued bat $($found['queue']['bat_name']) left untouched (never pulled)"
    } elseif ($prevState -eq 'looking' -and $found.Contains('look') -and ($found['look'] -is [System.Collections.IDictionary]) -and -not [string]::IsNullOrWhiteSpace([string]$found['look']['thread_id'])) {
      $extraNote = "; look thread $($found['look']['thread_id']) already started (left running)"
    }
    $found['result']['reason'] = "cancelled by operator (was $prevState)$extraNote"
    $found['result']['finished_utc'] = $nowIso
    if (-not $IsDryRun) {
      Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $reg -Cfg $Cfg
    }
    $null = Write-WaiterEvent -Cfg $Cfg -Message "$lbl CANCELLED ($WaiterId): cancelled by operator (was $prevState)$extraNote" -IsDryRun:$IsDryRun
    return $found
  } finally {
    $lock.Dispose()
  }
}

function Get-FreeDiskGb([System.Collections.IDictionary]$Cfg) {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_FAKE_FREE_GB)) {
    return [double]::Parse($env:PC_WAITER_FAKE_FREE_GB, [Globalization.CultureInfo]::InvariantCulture)
  }
  $rootPath = [IO.Path]::GetPathRoot($Cfg['PcRoot'])
  $driveInfo = New-Object System.IO.DriveInfo($rootPath)
  return [math]::Round(($driveInfo.AvailableFreeSpace / 1GB), 2)
}

function Test-GodotImportRunning {
  if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_FAKE_GODOT_IMPORT)) {
    return ($env:PC_WAITER_FAKE_GODOT_IMPORT -eq '1')
  }
  if ($PSVersionTable.Platform -eq 'Unix') { return $false }
  try {
    $procs = @(Get-CimInstance Win32_Process -Filter "Name like 'Godot%' and CommandLine like '%--import%'" -ErrorAction Stop)
    return ($procs.Count -gt 0)
  } catch {
    return $false
  }
}

function Test-PrStillOpen {
  param(
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][int]$PrNum
  )
  $res = Invoke-ExternalCmd -Exe (Get-GhExe) -CmdArgs @('api', "repos/$RepoName/pulls/$PrNum")
  if ($res['ExitCode'] -ne 0) {
    return [ordered]@{ Ok = $false; Open = $true; Reason = ''; Error = $res['Combined'].Trim() }
  }
  try {
    $pr = ConvertFrom-JsonStrict -Text $res['Stdout'] -Context "gh api pulls/$PrNum"
  } catch {
    return [ordered]@{ Ok = $false; Open = $true; Reason = ''; Error = $_.Exception.Message }
  }
  if (-not ($pr -is [System.Collections.IDictionary])) {
    return [ordered]@{ Ok = $false; Open = $true; Reason = ''; Error = 'PR response is not a JSON object' }
  }
  $state = if ($pr.Contains('state')) { [string]$pr['state'] } else { '' }
  $mergedFlag = ($pr.Contains('merged') -and [bool]$pr['merged'])
  $mergedAt = if ($pr.Contains('merged_at') -and $null -ne $pr['merged_at']) { [string]$pr['merged_at'] } else { '' }
  if ($mergedFlag -or -not [string]::IsNullOrWhiteSpace($mergedAt)) {
    return [ordered]@{ Ok = $true; Open = $false; StaleCode = 'pr_merged'; Reason = "PR #$PrNum merged"; Error = '' }
  }
  if ($state -cne 'open') {
    return [ordered]@{ Ok = $true; Open = $false; StaleCode = 'pr_closed'; Reason = "PR #$PrNum closed (state=$state)"; Error = '' }
  }
  return [ordered]@{ Ok = $true; Open = $true; StaleCode = ''; Reason = ''; Error = '' }
}

function Test-AllChecksStatus {
  param(
    [Parameter(Mandatory)][string]$RepoName,
    [Parameter(Mandatory)][string]$CommitSha,
    [string]$BranchName
  )
  # As in review_verdict.js, only checks.yml's newest run and its current attempt count.
  $status = [ordered]@{ Ok = $true; Green = $false; RedConclusion = ''; RunKey = ''; Error = '' }
  $actions = "repos/$RepoName/actions"
  $url = "$actions/workflows/checks.yml/runs?head_sha=$CommitSha&per_page=1"
  if ($BranchName) { $url += '&branch=' + [Uri]::EscapeDataString($BranchName) }
  try {
    $res = Invoke-ExternalCmd -Exe (Get-GhExe) -CmdArgs @('api', $url)
    if ($res['ExitCode'] -ne 0) { throw $res['Combined'].Trim() }
    $parsed = ConvertFrom-JsonStrict -Text $res['Stdout'] -Context "checks.yml runs $CommitSha"
    if ($parsed['workflow_runs'] -isnot [array]) { throw 'Missing workflow_runs array' }
    if (-not $parsed['workflow_runs'].Count) { return $status }
    $latest = $parsed['workflow_runs'][0]
    if ($latest['head_sha'] -cne $CommitSha -or ($BranchName -and $latest['head_branch'] -cne $BranchName)) {
      throw 'Latest checks.yml run does not match the requested head'
    }
    if ($latest['status'] -cne 'completed') { return $status }
    $runId = $latest['id']
    $attempt = $latest['run_attempt']
    if ($runId -notmatch '^[1-9][0-9]*$' -or $attempt -notmatch '^[1-9][0-9]*$') { throw 'Missing run ID or attempt' }
    if ($latest['conclusion'] -cne 'success') {
      $status.RedConclusion = [string]$latest['conclusion']
      $status.RunKey = "$CommitSha/$runId/$attempt"
      return $status
    }
    $jobs = "$actions/runs/$runId/attempts/$attempt/jobs?per_page=100"
    $res = Invoke-ExternalCmd -Exe (Get-GhExe) -CmdArgs @('api', $jobs, '--paginate', '--slurp')
    if ($res['ExitCode'] -ne 0) { throw $res['Combined'].Trim() }
    foreach ($page in (ConvertFrom-Json -InputObject $res['Stdout'] -ErrorAction Stop)) {
      if ($page.jobs -isnot [array]) { throw 'Missing jobs array' }
      foreach ($job in $page.jobs) {
        if ($job.name -ceq 'All checks' -and $job.head_sha -ceq $CommitSha -and
            $job.status -ceq 'completed' -and $job.conclusion -ceq 'success') {
          $status.Green = $true
          return $status
        }
      }
    }
  } catch {
    $status.Ok = $false
    $status.Error = $_.Exception.Message
  }
  return $status
}

function Set-WaiterTerminal {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][string]$NewState,
    [Parameter(Mandatory)][string]$Reason,
    [Parameter(Mandatory)][string]$EventMessage,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [switch]$IsDryRun
  )
  $nowIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
  $Waiter['state'] = $NewState
  $Waiter['phase_claimed'] = ''
  $Waiter['phase_claimed_utc'] = ''
  $Waiter['updated_utc'] = $nowIso
  $Waiter['result']['reason'] = $Reason
  $Waiter['result']['finished_utc'] = $nowIso
  $null = Write-WaiterEvent -Cfg $Cfg -Message $EventMessage -IsDryRun:$IsDryRun
}

function Get-QueueBatPresence {
  param(
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$BatName,
    [string]$WaiterId = ''
  )
  $pendingPath = Join-Path $QueueRoot $BatName
  $runningPath = Join-Path (Join-Path $QueueRoot 'running') $BatName
  $donePath = Join-Path (Join-Path $QueueRoot 'done') $BatName
  $failedPath = Join-Path (Join-Path $QueueRoot 'failed') $BatName
  # Always probe in forward lifecycle order (pending -> running -> done -> failed) so a concurrent
  # queue transition can never slip between two Test-Path checks.
  $isPending = (Test-Path -LiteralPath $pendingPath -PathType Leaf)
  $isRunning = (Test-Path -LiteralPath $runningPath -PathType Leaf)
  $isDone = (Test-Path -LiteralPath $donePath -PathType Leaf)
  $isFailed = (Test-Path -LiteralPath $failedPath -PathType Leaf)
  $pendingOwnedBySelf = $false
  $runningOwnedBySelf = $false
  $doneOwnedBySelf = $false
  $failedOwnedBySelf = $false
  $hasUnreadable = $false
  $unreadablePath = ''
  $unreadableError = ''

  if (-not [string]::IsNullOrWhiteSpace($WaiterId)) {
    $slots = @(
      [ordered]@{ Key = 'Pending'; Path = $pendingPath; Present = $isPending; OwnedBySelf = $false; Vanished = $false; VanishErr = '' },
      [ordered]@{ Key = 'Running'; Path = $runningPath; Present = $isRunning; OwnedBySelf = $false; Vanished = $false; VanishErr = '' },
      [ordered]@{ Key = 'Done';    Path = $donePath;    Present = $isDone;    OwnedBySelf = $false; Vanished = $false; VanishErr = '' },
      [ordered]@{ Key = 'Failed';  Path = $failedPath;  Present = $isFailed;  OwnedBySelf = $false; Vanished = $false; VanishErr = '' }
    )
    for ($si = 0; $si -lt $slots.Count; $si++) {
      $sl = $slots[$si]
      if (-not [bool]$sl['Present']) { continue }
      $p = [string]$sl['Path']
      $txt = ''
      $readOk = $false
      $readErr = ''
      $isVanished = $false
      try {
        $txt = [IO.File]::ReadAllText($p)
        $readOk = $true
      } catch [IO.FileNotFoundException] {
        $readOk = $false
        $isVanished = $true
        $readErr = $_.Exception.Message
      } catch {
        $readOk = $false
        $readErr = $_.Exception.Message
      }
      if (-not $readOk) {
        $sl['Present'] = $false
        if ($isVanished -and $si -lt 2) {
          # File may have moved forward (pending -> running or running -> done/failed) between Test-Path and ReadAllText.
          $sl['Vanished'] = $true
          $sl['VanishErr'] = $readErr
          for ($fi = $si + 1; $fi -lt $slots.Count; $fi++) {
            if (-not [bool]$slots[$fi]['Present'] -and (Test-Path -LiteralPath ([string]$slots[$fi]['Path']) -PathType Leaf)) {
              $slots[$fi]['Present'] = $true
            }
          }
          continue
        }
        if (-not $hasUnreadable) {
          $hasUnreadable = $true
          $unreadablePath = $p
          $unreadableError = $readErr
        }
        continue
      }
      if ($txt -cmatch '(?m)^set "PC_WAITER_ID=([^"\r\n]+)"\r?$') {
        if ([string]$Matches[1] -ceq $WaiterId) {
          $sl['OwnedBySelf'] = $true
        } else {
          $sl['Present'] = $false
        }
      }
    }
    # If an earlier live slot vanished mid-read and NO forward slot succeeded, fail closed as unreadable.
    if (-not $hasUnreadable) {
      for ($si = 0; $si -lt 2; $si++) {
        if ([bool]$slots[$si]['Vanished']) {
          $anyForwardPresent = $false
          for ($fi = $si + 1; $fi -lt $slots.Count; $fi++) {
            if ([bool]$slots[$fi]['Present']) { $anyForwardPresent = $true; break }
          }
          if (-not $anyForwardPresent) {
            $hasUnreadable = $true
            $unreadablePath = [string]$slots[$si]['Path']
            $unreadableError = [string]$slots[$si]['VanishErr']
            break
          }
        }
      }
    }
    $isPending          = [bool]$slots[0]['Present']
    $isRunning          = [bool]$slots[1]['Present']
    $isDone             = [bool]$slots[2]['Present']
    $isFailed           = [bool]$slots[3]['Present']
    $pendingOwnedBySelf = [bool]$slots[0]['OwnedBySelf']
    $runningOwnedBySelf = [bool]$slots[1]['OwnedBySelf']
    $doneOwnedBySelf    = [bool]$slots[2]['OwnedBySelf']
    $failedOwnedBySelf  = [bool]$slots[3]['OwnedBySelf']
  }

  return [ordered]@{
    PendingPath        = $pendingPath
    RunningPath        = $runningPath
    DonePath           = $donePath
    FailedPath         = $failedPath
    IsPending          = $isPending
    IsRunning          = $isRunning
    IsDone             = $isDone
    IsFailed           = $isFailed
    PendingOwnedBySelf = $pendingOwnedBySelf
    RunningOwnedBySelf = $runningOwnedBySelf
    DoneOwnedBySelf    = $doneOwnedBySelf
    FailedOwnedBySelf  = $failedOwnedBySelf
    HasUnreadable      = $hasUnreadable
    UnreadablePath     = $unreadablePath
    UnreadableError    = $unreadableError
  }
}

# Share the launcher's name and token expansion between dispatch and live adoption.
function Get-QueueInvocation($Waiter, $Cfg) {
  $q = $Waiter['queue']
  $pin = [string]$Waiter['pin']
  $ctrl = [string]$Waiter['control_pin']
  $tokens = [ordered]@{
    pin         = $pin
    pin8        = $pin.Substring(0, [Math]::Min(8, $pin.Length))
    control_pin = $ctrl
    control8    = $ctrl.Substring(0, [Math]::Min(8, $ctrl.Length))
    id          = [string]$Waiter['id']
    label       = [string]$Waiter['label']
  }
  $jobDir = if ([string]::IsNullOrWhiteSpace([string]$q['job_dir'])) {
    $Cfg['BoardDir']
  } else {
    Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['job_dir']) -Label 'queue.job_dir'
  }
  if ($q['bat_source'] -cin @('repo', 'file')) {
    $destName = if (-not [string]::IsNullOrWhiteSpace([string]$q['bat_dest_name'])) {
      Expand-WaiterTokens -Template ([string]$q['bat_dest_name']) -Tokens $tokens
    } else {
      $src = if ($q['bat_source'] -ceq 'repo') { $q['bat_repo_path'] } else { $q['bat_local_path'] }
      $stem = [IO.Path]::GetFileNameWithoutExtension($src)
      $ext = [IO.Path]::GetExtension($src)
      if ([string]::IsNullOrWhiteSpace($ext)) { $ext = '.bat' }
      $suffix = $tokens.id -replace '[^A-Za-z0-9._-]', '_'
      if ($tokens.pin8) { $suffix += '_' + $tokens.pin8 }
      $stem + '_' + $suffix + $ext
    }
    $target = Join-Path $jobDir $destName
  } else {
    $target = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['bat_local_path']) -Label 'queue.bat_local_path'
  }
  return @{
    Tokens    = $tokens
    JobDir    = $jobDir
    Target    = $target
    Arguments = Expand-WaiterTokens -Template ([string]$q['bat_args']) -Tokens $tokens
  }
}

function Test-LiveWrapperPin([System.Collections.IDictionary]$Waiter, [string]$Text, $Cfg) {
  if (-not $Waiter['repin_fast_forward']) { return $true }
  $pin = [string]$Waiter['pin']
  if ($pin -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
  try { $expected = Get-QueueInvocation $Waiter $Cfg } catch { return $false }

  # Accept only a single job call amid the wrapper's comments, setup and exit.
  # A pin in metadata, another command or the wrong argument cannot prove this job.
  $seenCall = $false
  foreach ($raw in ($Text -split '\r?\n')) {
    $line = $raw.Trim() -replace '^@\s*', ''
    if (!$line -or $line -match '^(?:rem(?:\s|$)|::)') { continue }
    if ($seenCall) {
      if ($line -match '^exit /b %ERRORLEVEL%$') { continue }
      return $false
    }
    if ($line -match '^(?:echo off|set "[^"]+")$') { continue }
    if ($line -notmatch '^call\s+(?:"([^"]+)"|([^"\s]+))\s+(.+)$') { return $false }
    $target = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
    if ($target -ne $expected.Target -and $target -ne [IO.Path]::GetFileName($expected.Target)) { return $false }
    $payload = $Matches[3]
    if ($payload -cne $expected.Arguments.Trim() -or $payload -notmatch "(?<![0-9a-f])$pin(?![0-9a-f])") { return $false }
    $seenCall = $true
  }
  return $seenCall
}

function Find-ExposedDispatchedBat {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  $q = if ($Waiter.Contains('queue') -and ($Waiter['queue'] -is [System.Collections.IDictionary])) { $Waiter['queue'] } else { $null }
  if ($null -eq $q) {
    return [ordered]@{ Found = $false; Unreadable = $false; Location = ''; BatName = ''; BatPath = ''; DeferredByFile = $false; Error = '' }
  }
  $batName = if ($q.Contains('dispatch_bat') -and -not [string]::IsNullOrWhiteSpace([string]$q['dispatch_bat'])) {
    [string]$q['dispatch_bat']
  } elseif ($q.Contains('bat_name')) {
    [string]$q['bat_name']
  } else { '' }
  if ([string]::IsNullOrWhiteSpace($batName)) {
    return [ordered]@{ Found = $false; Unreadable = $false; Location = ''; BatName = ''; BatPath = ''; DeferredByFile = $false; Error = '' }
  }
  $queueRoot = Join-Path $Cfg['PcRoot'] ([string]$q['queue_dir'])
  $pres = Get-QueueBatPresence -QueueRoot $queueRoot -BatName $batName
  $dispatchIntended = ($q.Contains('dispatch_intended') -and [bool]$q['dispatch_intended'])
  $idVal = [string]$Waiter['id']
  $idPattern = '(?m)^set "PC_WAITER_ID=' + [regex]::Escape($idVal) + '"\r?$'

  $candidates = New-Object 'System.Collections.Generic.List[object]'
  if ($pres['IsFailed'])  { $candidates.Add([ordered]@{ Loc = 'failed';  Path = [string]$pres['FailedPath'];  IsFinished = $true }) }
  if ($pres['IsDone'])    { $candidates.Add([ordered]@{ Loc = 'done';    Path = [string]$pres['DonePath'];    IsFinished = $true }) }
  if ($pres['IsRunning']) { $candidates.Add([ordered]@{ Loc = 'running'; Path = [string]$pres['RunningPath']; IsFinished = $false }) }
  if ($pres['IsPending']) { $candidates.Add([ordered]@{ Loc = 'pending'; Path = [string]$pres['PendingPath']; IsFinished = $false }) }

  $firstUnreadable = $null
  foreach ($c in $candidates) {
    # Without dispatch_intended, only inspect live (pending/running) bats so an older unrelated or
    # replaced run's done/failed bat can never hijack or stall a fresh pre-dispatch waiter.
    if (-not $dispatchIntended -and [bool]$c['IsFinished']) {
      continue
    }
    $cPath = [string]$c['Path']
    $batText = ''
    $readOk = $false
    $readErr = ''
    try {
      $batText = [IO.File]::ReadAllText($cPath)
      $readOk = $true
    } catch {
      $readOk = $false
      $readErr = $_.Exception.Message
    }
    if (-not $readOk) {
      if ($null -eq $firstUnreadable) {
        $firstUnreadable = [ordered]@{
          Loc   = [string]$c['Loc']
          Path  = $cPath
          Error = $readErr
        }
      }
      continue
    }
    # Issue 3517 (Artoo PR #3547): Always require this waiter's exact PC_WAITER_ID, including during
    # dispatch_intended recovery. The wrapper always writes PC_WAITER_ID before Move-Item, so a same-name
    # bat with another waiter's ID (or no ID) cannot be claimed as this waiter's exposed dispatch.
    $matchesThisId = (-not [string]::IsNullOrWhiteSpace($batText) -and ($batText -cmatch $idPattern))
    if ($matchesThisId) {
      # A matching ID alone cannot prove which pin a live wrapper will execute.
      if (-not $c['IsFinished'] -and -not (Test-LiveWrapperPin $Waiter $batText $Cfg)) { continue }
      $deferredByFile = ($batText -cmatch '(?m)^set "OJ_DEFER_RELAY=1"\r?$')
      return [ordered]@{
        Found          = $true
        Unreadable     = $false
        Location       = [string]$c['Loc']
        BatName        = $batName
        BatPath        = $cPath
        DeferredByFile = $deferredByFile
        Error          = ''
      }
    }
  }
  if ($null -ne $firstUnreadable) {
    return [ordered]@{
      Found          = $false
      Unreadable     = $true
      Location       = [string]$firstUnreadable['Loc']
      BatName        = $batName
      BatPath        = [string]$firstUnreadable['Path']
      DeferredByFile = $false
      Error          = [string]$firstUnreadable['Error']
    }
  }
  return [ordered]@{ Found = $false; Unreadable = $false; Location = ''; BatName = $batName; BatPath = ''; DeferredByFile = $false; Error = '' }
}

function Update-DispatchedWaiterStaleness {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [switch]$IsDryRun
  )
  $existingCode = if ($Waiter.Contains('stale_reason')) { [string]$Waiter['stale_reason'] } else { '' }
  $existingDetail = if ($Waiter.Contains('stale_detail')) { [string]$Waiter['stale_detail'] } else { '' }
  if (-not [string]::IsNullOrWhiteSpace($existingCode)) {
    $Waiter['result_collect_only'] = $true
    $Waiter['skip_look'] = $true
    return [ordered]@{
      IsStale       = $true
      NewlyStale    = $false
      PrCheckFailed = $false
      StaleCode     = $existingCode
      StaleDetail   = if (-not [string]::IsNullOrWhiteSpace($existingDetail)) { $existingDetail } else { $existingCode }
    }
  }

  $idVal = [string]$Waiter['id']
  $now = Get-WaiterNowUtc $Cfg
  $created = Parse-IsoUtc ([string]$Waiter['created_utc']) "$idVal.created_utc"
  $ttlHours = [double]$Waiter['ttl_hours']
  $staleCode = ''
  $staleDetail = ''

  if ($now -ge $created.AddHours($ttlHours)) {
    $staleCode = 'ttl_expired'
    $staleDetail = "TTL expired (${ttlHours}h)"
  } elseif ($null -ne $Waiter['pr_number'] -and [int]$Waiter['pr_number'] -gt 0) {
    $prCheck = Test-PrStillOpen -RepoName ([string]$Waiter['repo']) -PrNum ([int]$Waiter['pr_number'])
    if (-not $prCheck['Ok']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal PR #$($Waiter['pr_number']) poll failed during dispatched result collection (keeping active, will retry): $($prCheck['Error'])"
      return [ordered]@{
        IsStale       = $false
        NewlyStale    = $false
        PrCheckFailed = $true
        StaleCode     = ''
        StaleDetail   = ''
      }
    } elseif (-not $prCheck['Open']) {
      $staleCode = if ($prCheck.Contains('StaleCode') -and -not [string]::IsNullOrWhiteSpace([string]$prCheck['StaleCode'])) { [string]$prCheck['StaleCode'] } else { 'pr_closed' }
      $staleDetail = [string]$prCheck['Reason']
    }
  }

  if (-not [string]::IsNullOrWhiteSpace($staleCode)) {
    $nowIso = Format-IsoUtc $now
    $Waiter['stale_reason'] = $staleCode
    $Waiter['stale_detail'] = $staleDetail
    $Waiter['stale_utc'] = $nowIso
    $Waiter['result_collect_only'] = $true
    $Waiter['skip_look'] = $true
    $Waiter['updated_utc'] = $nowIso
    return [ordered]@{
      IsStale       = $true
      NewlyStale    = $true
      PrCheckFailed = $false
      StaleCode     = $staleCode
      StaleDetail   = $staleDetail
    }
  }

  return [ordered]@{
    IsStale       = $false
    NewlyStale    = $false
    PrCheckFailed = $false
    StaleCode     = ''
    StaleDetail   = ''
  }
}

function Test-StrictFastForward([string]$RepoName, [string]$OldPin, [string]$NewHead) {
  try {
    $res = Invoke-ExternalCmd -Exe (Get-GhExe) -CmdArgs @('api', "repos/$RepoName/compare/$OldPin...$NewHead")
    if ($res['ExitCode'] -ne 0) { return $false }
    $cmp = ConvertFrom-JsonStrict -Text $res['Stdout'] -Context 'compare branch tip'
    return ($cmp -is [System.Collections.IDictionary] -and $cmp['status'] -is [string] -and $cmp['status'] -ceq 'ahead' -and
      ($cmp['behind_by'] -is [int] -or $cmp['behind_by'] -is [long]) -and $cmp['behind_by'] -eq 0)
  } catch {
    return $false
  }
}

function Test-ReviewRoundCap([System.Collections.IDictionary]$Waiter) {
  $limit = 2
  $path = Join-Path $PSScriptRoot 'facts.json'
  if (Test-Path -LiteralPath $path -PathType Leaf) {
    $facts = ConvertFrom-JsonStrict -Text ([IO.File]::ReadAllText($path)) -Context $path
    if ($facts['review'] -and $null -ne $facts['review']['maxRounds']) {
      $limit = $facts['review']['maxRounds']
      if ($limit -notmatch '^[1-9][0-9]*$') { throw 'Invalid review.maxRounds' }
      $limit = [int]$limit
    }
  }

  $repoName = $Waiter['repo']
  $owner = $repoName.Split('/')[0]
  $url = "repos/$repoName/issues/$($Waiter['pr_number'])/comments?per_page=100"
  $res = Invoke-ExternalCmd -Exe (Get-GhExe) -CmdArgs @('api', $url, '--paginate', '--slurp')
  if ($res['ExitCode'] -ne 0) { throw $res['Combined'].Trim() }
  # Preserve empty and single-page arrays through Windows PowerShell's pipeline unrolling.
  $data = ConvertFrom-JsonStrict -Text ('{"pages":' + $res['Stdout'] + '}') -Context $url
  if ($data['pages'] -isnot [array] -or !$data['pages'].Count) { throw 'Missing comment pages' }
  $heads = @{}
  $short = @{}
  foreach ($page in $data['pages']) {
    if ($page -isnot [array]) { throw 'Invalid comment page' }
    foreach ($comment in $page) {
      if (-not $comment['user'] -or $comment['user']['login'] -ne $owner) { continue }
      # Like waiting_work.js, read the opener and explicit header fields, not SHAs quoted in notes.
      $lines = (([string]$comment['body']).Trim() -replace '[*`]', '') -split '\r?\n'
      if ($lines[0] -notmatch '^(?:Neon|Board|Opus|Codex|Artoo|Muse|Duet|Astra|Review|Verdict|FIX FIRST)\b') { continue }
      $fields = @($lines | Select-Object -Skip 1 | Where-Object { $_ -match '^(Verdict|Head|Commit|SHA)\s*:' })
      $header = (@($lines[0]) + $fields) -join ' '
      if ($lines[0] -notmatch '^(?:[^:]*:\s*)?FIX FIRST\b' -and -not ($fields -match '^Verdict\s*:\s*FIX FIRST\b')) { continue }
      if ($header -match '\b([a-f0-9]{40})\b') {
        $heads[$Matches[1].ToLowerInvariant()] = $true
      } elseif ($header -match '\b([a-f0-9]{8})\b') {
        $short[$Matches[1].ToLowerInvariant()] = $true
      }
    }
  }
  return @{ Count = $heads.Count; Limit = $limit; ShortPins = $short.Keys }
}

function Update-RedCheckTimer($Waiter, $Check, $Cfg, [switch]$IsDryRun) {
  $red = $Waiter['red_check']
  $now = Get-WaiterNowUtc $Cfg
  if (-not $Check['RedConclusion']) {
    if (-not $red) { return $false }
    $Waiter['red_check'] = $null
  } elseif (-not $red -or $red['key'] -cne $Check['RunKey']) {
    $Waiter['red_check'] = @{ key = $Check['RunKey']; since_utc = Format-IsoUtc $now; escalated = $false }
  } else {
    $start = Parse-IsoUtc $red['since_utc'] 'red_check.since_utc'
    if ($red['escalated'] -or ($now - $start).TotalMinutes -lt $Waiter['red_escalate_minutes']) { return $false }
    $null = Write-WaiterEvent -Cfg $Cfg -IsDryRun:$IsDryRun `
      -Message "escalate_red_stale ($($Waiter['id'])): All checks $($Check['RedConclusion']) since $($red['since_utc']) on $($red['key'])"
    $red['escalated'] = $true
  }
  $Waiter['updated_utc'] = Format-IsoUtc $now
  return $true
}

function Test-WaiterAutoRetire {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [switch]$IsDryRun
  )
  $state = [string]$Waiter['state']
  if ($state -in $script:TerminalStates) {
    return [ordered]@{ Retired = $true; Hold = $false; Reason = 'already terminal' }
  }

  # Issue 3517 (Artoo PR #3547): Never auto-retire an already-dispatched job (queued, collecting, or relaying).
  # Waiter-owned wrappers export OJ_DEFER_RELAY=1 so this daemon is the sole publisher; dispatched jobs stay
  # in result-collection until finished, preserve exact-pin relays/receipts, and skip optional looks when stale.
  if ($state -in @('queued', 'collecting', 'relaying')) {
    return [ordered]@{ Retired = $false; Hold = $false; Reason = 'dispatched result-collection protected' }
  }

  $idVal = [string]$Waiter['id']
  $labelVal = [string]$Waiter['label']
  $now = Get-WaiterNowUtc $Cfg
  $created = Parse-IsoUtc ([string]$Waiter['created_utc']) "$idVal.created_utc"
  $ttlHours = [double]$Waiter['ttl_hours']

  # 1. TTL check (default 24 h; applies pre-dispatch and to post-relay looking state)
  if ($now -ge $created.AddHours($ttlHours)) {
    $reason = "TTL expired (${ttlHours}h, was $state)"
    Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason $reason `
      -EventMessage "$labelVal EXPIRED ($idVal): TTL ${ttlHours}h exceeded (was $state)" `
      -Cfg $Cfg -IsDryRun:$IsDryRun
    return [ordered]@{ Retired = $true; Hold = $false; Reason = $reason }
  }

  # 2. Target PR merged or closed check before dispatch (fail closed: hold pending if GitHub is unreachable)
  if ($state -in @('waiting_checks', 'waiting_deps') -and $null -ne $Waiter['pr_number'] -and [int]$Waiter['pr_number'] -gt 0) {
    $prCheck = Test-PrStillOpen -RepoName ([string]$Waiter['repo']) -PrNum ([int]$Waiter['pr_number'])
    if (-not $prCheck['Ok']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal PR #$($Waiter['pr_number']) poll failed (holding pending): $($prCheck['Error'])"
      return [ordered]@{ Retired = $false; Hold = $true; Reason = "PR #$($Waiter['pr_number']) check unavailable" }
    } elseif (-not $prCheck['Open']) {
      $reason = "$($prCheck['Reason']) (was $state)"
      Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason $reason `
        -EventMessage "$labelVal EXPIRED ($idVal): $($prCheck['Reason']) (was $state)" `
        -Cfg $Cfg -IsDryRun:$IsDryRun
      return [ordered]@{ Retired = $true; Hold = $false; Reason = $reason }
    }
  }

  # 3. Branch tip move check (before queueing; fail closed: hold pending if ls-remote fails)
  if ($state -in @('waiting_checks', 'waiting_deps') -and -not [string]::IsNullOrWhiteSpace([string]$Waiter['branch']) -and -not [string]::IsNullOrWhiteSpace([string]$Waiter['pin'])) {
    $repoUrl = Get-RepoUrl -Cfg $Cfg -RepoName ([string]$Waiter['repo'])
    $tipCheck = Get-RemoteBranchSha -RemoteUrl $repoUrl -BranchName ([string]$Waiter['branch'])
    if (-not $tipCheck['Ok']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal branch tip check failed (holding pending): $($tipCheck['Error'])"
      return [ordered]@{ Retired = $false; Hold = $true; Reason = "branch tip check unavailable" }
    } elseif (-not $tipCheck['Exists']) {
      $reason = "branch $($Waiter['branch']) deleted on remote"
      Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason $reason `
        -EventMessage "$labelVal not run ($idVal): $reason" `
        -Cfg $Cfg -IsDryRun:$IsDryRun
      return [ordered]@{ Retired = $true; Hold = $false; Reason = $reason }
    } elseif ($tipCheck['Sha'] -cne [string]$Waiter['pin']) {
      if ($Waiter['repin_fast_forward'] -and (Test-StrictFastForward $Waiter['repo'] $Waiter['pin'] $tipCheck['Sha'])) {
        $old = $Waiter['pin']
        $Waiter['pin'] = $tipCheck['Sha']
        $Waiter['state'] = 'waiting_checks'
        $Waiter['skip_checks'] = $false
        $Waiter['red_check'] = $null
        $Waiter['updated_utc'] = Format-IsoUtc $now
        $null = Write-WaiterEvent -Cfg $Cfg -IsDryRun:$IsDryRun `
          -Message "repin_fast_forward ($idVal): $old -> $($Waiter['pin']), waiting for All checks"
        return @{ Retired = $false; Hold = $true; Repinned = $true }
      }
      $got8 = $tipCheck['Sha'].Substring(0, 8)
      $pin8 = ([string]$Waiter['pin']).Substring(0, 8)
      $reason = "branch $($Waiter['branch']) moved to $got8, not pin $pin8"
      Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason $reason `
        -EventMessage "$labelVal not run ($idVal): $reason" `
        -Cfg $Cfg -IsDryRun:$IsDryRun
      return [ordered]@{ Retired = $true; Hold = $false; Reason = $reason }
    }
  }

  return [ordered]@{ Retired = $false; Hold = $false; Reason = '' }
}

function Test-BatAlreadyQueued {
  param(
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$BatName
  )
  $pendingPath = Join-Path $QueueRoot $BatName
  $runningPath = Join-Path (Join-Path $QueueRoot 'running') $BatName
  return ((Test-Path -LiteralPath $pendingPath -PathType Leaf) -or (Test-Path -LiteralPath $runningPath -PathType Leaf))
}

function Get-LiveQueueBatOwnership {
  param(
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][string]$WaiterId
  )
  $pendingPath = Join-Path $QueueRoot $BatName
  $runningPath = Join-Path (Join-Path $QueueRoot 'running') $BatName
  $livePaths = New-Object 'System.Collections.Generic.List[object]'
  # Issue 3517 (Codex sol #3): Probe pending (queue\) BEFORE running (queue\running\) so a concurrent
  # pending -> running handoff between the two probes can never fall through and report Exists = $false.
  $hasPending = (Test-Path -LiteralPath $pendingPath -PathType Leaf)
  $hasRunning = (Test-Path -LiteralPath $runningPath -PathType Leaf)
  if ($hasPending) { $livePaths.Add([ordered]@{ Loc = 'pending'; Path = $pendingPath }) }
  if ($hasRunning) { $livePaths.Add([ordered]@{ Loc = 'running'; Path = $runningPath }) }
  if ($livePaths.Count -eq 0) {
    return [ordered]@{ Exists = $false; OwnedBySelf = $false; OwnedByOther = $false; Unreadable = $false; OwnerId = ''; Location = ''; Path = ''; DeferredByFile = $false; Error = '' }
  }
  $firstOther = $null
  $firstUnreadable = $null
  $pendingVanished = $null
  $firstUnowned = $null
  $li = 0
  while ($li -lt $livePaths.Count) {
    $lp = $livePaths[$li]
    $li++
    $p = [string]$lp['Path']
    $loc = [string]$lp['Loc']
    $txt = ''
    $ok = $false
    $err = ''
    $vanished = $false
    try {
      $txt = [IO.File]::ReadAllText($p)
      $ok = $true
    } catch [IO.FileNotFoundException] {
      $ok = $false
      $vanished = $true
      $err = $_.Exception.Message
    } catch {
      $ok = $false
      $err = $_.Exception.Message
    }
    if (-not $ok) {
      if ($vanished -and $loc -ceq 'pending') {
        $pendingVanished = [ordered]@{ Loc = $loc; Path = $p; Error = $err }
        if (-not $hasRunning -and (Test-Path -LiteralPath $runningPath -PathType Leaf)) {
          $hasRunning = $true
          $livePaths.Add([ordered]@{ Loc = 'running'; Path = $runningPath })
        }
        continue
      }
      if ($null -eq $firstUnreadable) { $firstUnreadable = [ordered]@{ Loc = $loc; Path = $p; Error = $err } }
      continue
    }
    if ($txt -cmatch '(?m)^set "PC_WAITER_ID=([^"\r\n]+)"\r?$') {
      $owner = [string]$Matches[1]
      if ($owner -ceq $WaiterId) {
        $defByFile = ($txt -cmatch '(?m)^set "OJ_DEFER_RELAY=1"\r?$')
        return [ordered]@{ Exists = $true; OwnedBySelf = $true; OwnedByOther = $false; Unreadable = $false; OwnerId = $owner; Location = $loc; Path = $p; Text = $txt; DeferredByFile = $defByFile; Error = '' }
      }
      if ($null -eq $firstOther) { $firstOther = [ordered]@{ Loc = $loc; Path = $p; OwnerId = $owner } }
      continue
    }
    if ($null -eq $firstUnowned) {
      $firstUnowned = [ordered]@{ Loc = $loc; Path = $p; Text = $txt; DeferredByFile = ($txt -cmatch '(?m)^set "OJ_DEFER_RELAY=1"\r?$') }
    }
  }
  if ($null -ne $firstOther) {
    return [ordered]@{ Exists = $true; OwnedBySelf = $false; OwnedByOther = $true; Unreadable = $false; OwnerId = [string]$firstOther['OwnerId']; Location = [string]$firstOther['Loc']; Path = [string]$firstOther['Path']; DeferredByFile = $false; Error = '' }
  }
  if ($null -ne $firstUnreadable) {
    return [ordered]@{ Exists = $true; OwnedBySelf = $false; OwnedByOther = $false; Unreadable = $true; OwnerId = ''; Location = [string]$firstUnreadable['Loc']; Path = [string]$firstUnreadable['Path']; DeferredByFile = $false; Error = [string]$firstUnreadable['Error'] }
  }
  if ($null -ne $firstUnowned) {
    return [ordered]@{ Exists = $true; OwnedBySelf = $false; OwnedByOther = $false; Unreadable = $false; OwnerId = ''; Location = [string]$firstUnowned['Loc']; Path = [string]$firstUnowned['Path']; Text = $firstUnowned['Text']; DeferredByFile = [bool]$firstUnowned['DeferredByFile']; Error = '' }
  }
  # Pending vanished mid-read and no running bat succeeded -> fail closed as unreadable for this tick.
  return [ordered]@{ Exists = $true; OwnedBySelf = $false; OwnedByOther = $false; Unreadable = $true; OwnerId = ''; Location = [string]$pendingVanished['Loc']; Path = [string]$pendingVanished['Path']; DeferredByFile = $false; Error = [string]$pendingVanished['Error'] }
}

function Find-ActiveQueueBatClaimant {
  param(
    [Parameter(Mandatory)][string]$QueueDirName,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][string]$ExcludeWaiterId,
    [AllowEmptyCollection()][object[]]$RegistryWaiters = @()
  )
  $pathCmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  foreach ($rw in @($RegistryWaiters)) {
    if (-not ($rw -is [System.Collections.IDictionary])) { continue }
    $rwId = if ($rw.Contains('id')) { [string]$rw['id'] } else { '' }
    if ([string]::IsNullOrWhiteSpace($rwId) -or $rwId -ceq $ExcludeWaiterId) { continue }
    $rwState = if ($rw.Contains('state')) { [string]$rw['state'] } else { '' }
    if ($rwState -in $script:TerminalStates) { continue }
    $rwQ = if ($rw.Contains('queue') -and ($rw['queue'] -is [System.Collections.IDictionary])) { $rw['queue'] } else { $null }
    if ($null -eq $rwQ) { continue }
    $rwQDir = if ($rwQ.Contains('queue_dir') -and -not [string]::IsNullOrWhiteSpace([string]$rwQ['queue_dir'])) { [string]$rwQ['queue_dir'] } else { 'queue' }
    $rwBat = if ($rwQ.Contains('bat_name')) { [string]$rwQ['bat_name'] } else { '' }
    $rwDispatchBat = if ($rwQ.Contains('dispatch_bat')) { [string]$rwQ['dispatch_bat'] } else { '' }
    if (-not [string]::Equals($rwQDir, $QueueDirName, $pathCmp)) { continue }
    $matchesBat = [string]::Equals($rwBat, $BatName, $pathCmp) -or
                  (-not [string]::IsNullOrWhiteSpace($rwDispatchBat) -and [string]::Equals($rwDispatchBat, $BatName, $pathCmp))
    if (-not $matchesBat) { continue }
    $rwAdopted = ($rwQ.Contains('adopted_existing') -and [bool]$rwQ['adopted_existing'])
    $rwIntended = ($rwQ.Contains('dispatch_intended') -and [bool]$rwQ['dispatch_intended'])
    if (($rwState -in @('queued', 'collecting', 'relaying')) -or $rwAdopted -or $rwIntended) {
      return [ordered]@{
        Found    = $true
        WaiterId = $rwId
        State    = $rwState
        Adopted  = $rwAdopted
        Intended = $rwIntended
        Reason   = "non-terminal waiter '$rwId' (state=$rwState, adopted=$rwAdopted, dispatch_intended=$rwIntended) already claims $QueueDirName/$BatName"
      }
    }
  }
  return [ordered]@{ Found = $false; WaiterId = ''; State = ''; Adopted = $false; Intended = $false; Reason = '' }
}

function Get-FileReceiptFingerprint {
  param(
    [Parameter(Mandatory)][string]$Path
  )
  if ([string]::IsNullOrWhiteSpace($Path)) {
    return [ordered]@{ Ok = $false; Sig = ''; Error = 'empty receipt path' }
  }
  try {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
      return [ordered]@{ Ok = $false; Sig = ''; Error = "receipt file not found: $Path" }
    }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $fi = New-Object System.IO.FileInfo($Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
      $hashBytes = $sha.ComputeHash($bytes)
    } finally {
      $sha.Dispose()
    }
    $hex = ([System.BitConverter]::ToString($hashBytes) -replace '-', '').ToLowerInvariant()
    return [ordered]@{ Ok = $true; Sig = "$($bytes.Length):$($fi.LastWriteTimeUtc.Ticks):$hex"; Error = '' }
  } catch {
    return [ordered]@{ Ok = $false; Sig = ''; Error = $_.Exception.Message }
  }
}

function Get-UnownedFinishedReceiptConsumerHold {
  param(
    [Parameter(Mandatory)][string]$QueueDirName,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][string]$WaiterId,
    [Parameter(Mandatory)][string]$WaiterState,
    [AllowEmptyCollection()][object[]]$RegistryWaiters = @(),
    [string]$FinishedBatPath = ''
  )
  $pathCmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  $waiterList = @($RegistryWaiters)
  $selfIdx = -1
  $selfEntry = $null
  for ($i = 0; $i -lt $waiterList.Count; $i++) {
    $cand = $waiterList[$i]
    if (($cand -is [System.Collections.IDictionary]) -and $cand.Contains('id') -and ([string]$cand['id'] -ceq $WaiterId)) {
      $selfIdx = $i
      $selfEntry = $cand
      break
    }
  }
  $selfQ = if ($null -ne $selfEntry -and $selfEntry.Contains('queue') -and ($selfEntry['queue'] -is [System.Collections.IDictionary])) { $selfEntry['queue'] } else { $null }
  $selfAdopted = ($null -ne $selfQ -and $selfQ.Contains('adopted_existing') -and [bool]$selfQ['adopted_existing'])
  $selfIsRelaying = ($WaiterState -ceq 'relaying')
  $selfPhase = if ($null -ne $selfEntry -and $selfEntry.Contains('phase_claimed')) { [string]$selfEntry['phase_claimed'] } else { '' }
  $selfPhaseRelaying = ($selfPhase -ceq 'relaying')
  $selfFinBat = if ($null -ne $selfEntry -and $selfEntry.Contains('result') -and ($selfEntry['result'] -is [System.Collections.IDictionary]) -and $selfEntry['result'].Contains('finished_queue_bat')) {
    [string]$selfEntry['result']['finished_queue_bat']
  } else { '' }
  $selfHasFinBat = -not [string]::IsNullOrWhiteSpace($selfFinBat)
  $selfQueuedUtc = if ($null -ne $selfQ -and $selfQ.Contains('queued_utc')) { [string]$selfQ['queued_utc'] } else { '' }
  $selfHasQueuedUtc = -not [string]::IsNullOrWhiteSpace($selfQueuedUtc)

  $curFinFull = ''
  if (-not [string]::IsNullOrWhiteSpace($FinishedBatPath)) {
    try { $curFinFull = [IO.Path]::GetFullPath($FinishedBatPath) } catch { $curFinFull = $FinishedBatPath }
  }
  $curFinFp = $null

  for ($i = 0; $i -lt $waiterList.Count; $i++) {
    $rw = $waiterList[$i]
    if (-not ($rw -is [System.Collections.IDictionary])) { continue }
    $rwId = if ($rw.Contains('id')) { [string]$rw['id'] } else { '' }
    if ([string]::IsNullOrWhiteSpace($rwId) -or $rwId -ceq $WaiterId) { continue }
    $rwState = if ($rw.Contains('state')) { [string]$rw['state'] } else { '' }
    $rwQ = if ($rw.Contains('queue') -and ($rw['queue'] -is [System.Collections.IDictionary])) { $rw['queue'] } else { $null }
    if ($null -eq $rwQ) { continue }
    $rwQDir = if ($rwQ.Contains('queue_dir') -and -not [string]::IsNullOrWhiteSpace([string]$rwQ['queue_dir'])) { [string]$rwQ['queue_dir'] } else { 'queue' }
    $rwBat = if ($rwQ.Contains('bat_name')) { [string]$rwQ['bat_name'] } else { '' }
    $rwDispatchBat = if ($rwQ.Contains('dispatch_bat')) { [string]$rwQ['dispatch_bat'] } else { '' }
    if (-not [string]::Equals($rwQDir, $QueueDirName, $pathCmp)) { continue }
    $matchesBat = [string]::Equals($rwBat, $BatName, $pathCmp) -or
                  (-not [string]::IsNullOrWhiteSpace($rwDispatchBat) -and [string]::Equals($rwDispatchBat, $BatName, $pathCmp))
    if (-not $matchesBat) { continue }

    $rwAdopted = ($rwQ.Contains('adopted_existing') -and [bool]$rwQ['adopted_existing'])
    $rwRes = if ($rw.Contains('result') -and ($rw['result'] -is [System.Collections.IDictionary])) { $rw['result'] } else { $null }
    $rwFinBat = if ($null -ne $rwRes -and $rwRes.Contains('finished_queue_bat')) { [string]$rwRes['finished_queue_bat'] } else { '' }
    $rwFinBatSig = if ($null -ne $rwRes -and $rwRes.Contains('finished_queue_bat_sig')) { [string]$rwRes['finished_queue_bat_sig'] } else { '' }
    $rwHasFinBat = -not [string]::IsNullOrWhiteSpace($rwFinBat)
    $rwFinishedUtc = if ($null -ne $rwRes -and $rwRes.Contains('finished_utc')) { [string]$rwRes['finished_utc'] } else { '' }

    if ($rwState -in @('queued', 'collecting', 'relaying')) {
      # Issue 3517 (Codex sol R4): Persisted adoption claim (adopted_existing=true) is authoritative across
      # all three active receipt-consumer states (queued, collecting, relaying). A strict total order over
      # (adopted_existing, relaying, phase_claimed=relaying, finished_queue_bat, queued_utc, registry index)
      # guarantees unique ownership without circular deadlocks.
      if ($rwAdopted -and -not $selfAdopted) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is owned by adopting waiter '$rwId' (state=$rwState, adopted_existing=true)" }
      }
      if ($selfAdopted -and -not $rwAdopted) {
        continue
      }

      $rwIsRelaying = ($rwState -ceq 'relaying')
      if ($rwIsRelaying -and -not $selfIsRelaying) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is still owned by active waiter '$rwId' (state=$rwState)" }
      }
      if ($selfIsRelaying -and -not $rwIsRelaying) {
        continue
      }

      $rwPhase = if ($rw.Contains('phase_claimed')) { [string]$rw['phase_claimed'] } else { '' }
      $rwPhaseRelaying = ($rwPhase -ceq 'relaying')
      if ($rwPhaseRelaying -and -not $selfPhaseRelaying) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is already owned by relaying waiter '$rwId'" }
      }
      if ($selfPhaseRelaying -and -not $rwPhaseRelaying) {
        continue
      }

      if ($rwHasFinBat -and -not $selfHasFinBat) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is already claimed by active waiter '$rwId' (state=$rwState)" }
      }
      if ($selfHasFinBat -and -not $rwHasFinBat) {
        continue
      }

      $rwQueuedUtc = if ($rwQ.Contains('queued_utc')) { [string]$rwQ['queued_utc'] } else { '' }
      $rwHasQueuedUtc = -not [string]::IsNullOrWhiteSpace($rwQueuedUtc)
      if ($rwHasQueuedUtc -and -not $selfHasQueuedUtc) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is already claimed by active waiter '$rwId' (state=$rwState)" }
      }
      if ($selfHasQueuedUtc -and -not $rwHasQueuedUtc) {
        continue
      }
      if ($rwHasQueuedUtc -and $selfHasQueuedUtc) {
        $cmpQ = [string]::Compare($rwQueuedUtc, $selfQueuedUtc, [StringComparison]::Ordinal)
        if ($cmpQ -lt 0) {
          return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is already claimed by active waiter '$rwId' (state=$rwState)" }
        }
        if ($cmpQ -gt 0) {
          continue
        }
      }

      if ($selfIdx -lt 0 -or $i -lt $selfIdx) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName is already claimed by active waiter '$rwId' (state=$rwState)" }
      }
      continue
    }

    # Prevent a non-adopting or earlier waiter from re-consuming the exact untagged finished receipt file
    # that another waiter already consumed before advancing to looking/done/failed/expired/cancelled
    # (including same-tick ordering and looking -> expired / looking -> cancelled transitions).
    if ($rwState -in @('looking', 'done', 'failed', 'expired', 'cancelled') -and $rwHasFinBat -and -not [string]::IsNullOrWhiteSpace($rwFinBatSig) -and -not [string]::IsNullOrWhiteSpace($curFinFull)) {
      $rwFinFull = ''
      try { $rwFinFull = [IO.Path]::GetFullPath($rwFinBat) } catch { $rwFinFull = $rwFinBat }
      if (-not [string]::Equals($rwFinFull, $curFinFull, $pathCmp)) { continue }
      if ($null -eq $curFinFp) {
        $curFinFp = Get-FileReceiptFingerprint -Path $FinishedBatPath
      }
      if (-not $curFinFp['Ok']) {
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName could not be fingerprinted ($($curFinFp['Error']))" }
      }
      if ([string]$curFinFp['Sig'] -cne $rwFinBatSig) { continue }
      $adoptedAfterTerminal = ($selfAdopted -and ($rwState -in @('done', 'failed')) -and $selfHasQueuedUtc -and -not [string]::IsNullOrWhiteSpace($rwFinishedUtc) -and ([string]::Compare($selfQueuedUtc, $rwFinishedUtc, [StringComparison]::Ordinal) -ge 0))
      if (-not $adoptedAfterTerminal) {
        $ownerKind = if ($rwAdopted) { 'adopting waiter' } else { 'waiter' }
        return [ordered]@{ Hold = $true; OwnerId = $rwId; OwnerState = $rwState; Reason = "unowned finished receipt for $QueueDirName/$BatName was already consumed by $ownerKind '$rwId' (state=$rwState)" }
      }
    }
  }
  return [ordered]@{ Hold = $false; OwnerId = ''; OwnerState = ''; Reason = '' }
}

function Get-ProtectedFinishedQueueReceipt {
  param(
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$QueueDirName,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][string]$WaiterId,
    [AllowEmptyCollection()][object[]]$RegistryWaiters = @()
  )
  $finishedPaths = New-Object 'System.Collections.Generic.List[object]'
  foreach ($sub in @('done', 'failed')) {
    $p = Join-Path (Join-Path $QueueRoot $sub) $BatName
    if (Test-Path -LiteralPath $p -PathType Leaf) {
      $finishedPaths.Add([ordered]@{ Loc = $sub; Path = $p })
    }
  }
  if ($finishedPaths.Count -eq 0) {
    return [ordered]@{ Hold = $false; Unreadable = $false; OwnerId = ''; OwnerState = ''; Location = ''; Path = ''; Reason = ''; Error = '' }
  }

  $waiterById = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::Ordinal)
  foreach ($rw in @($RegistryWaiters)) {
    if ($rw -is [System.Collections.IDictionary] -and $rw.Contains('id') -and -not [string]::IsNullOrWhiteSpace([string]$rw['id'])) {
      $rwId = [string]$rw['id']
      if (-not $waiterById.ContainsKey($rwId)) {
        $waiterById.Add($rwId, $rw)
      }
    }
  }

  $pathCmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  foreach ($fp in $finishedPaths) {
    $p = [string]$fp['Path']
    $loc = [string]$fp['Loc']
    $txt = ''
    $readOk = $false
    $readErr = ''
    try {
      $txt = [IO.File]::ReadAllText($p)
      $readOk = $true
    } catch {
      $readOk = $false
      $readErr = $_.Exception.Message
    }
    if (-not $readOk) {
      return [ordered]@{
        Hold       = $true
        Unreadable = $true
        OwnerId    = ''
        OwnerState = ''
        Location   = $loc
        Path       = $p
        Reason     = "finished queue receipt in $loc/ is unreadable ($readErr)"
        Error      = $readErr
      }
    }

    if ($txt -cmatch '(?m)^set "PC_WAITER_ID=([^"\r\n]+)"\r?$') {
      $ownerId = [string]$Matches[1]
      if ($ownerId -cne $WaiterId -and $waiterById.ContainsKey($ownerId)) {
        $ownerEntry = $waiterById[$ownerId]
        $ownerState = if ($ownerEntry.Contains('state')) { [string]$ownerEntry['state'] } else { '' }
        if ($ownerState -notin $script:TerminalStates) {
          return [ordered]@{
            Hold       = $true
            Unreadable = $false
            OwnerId    = $ownerId
            OwnerState = $ownerState
            Location   = $loc
            Path       = $p
            Reason     = "finished queue receipt in $loc/ is still owned by non-terminal waiter '$ownerId' (state=$ownerState)"
            Error      = ''
          }
        }
      }
      continue
    }

    # Unowned finished receipt (no PC_WAITER_ID, e.g. an adopted existing queue bat):
    # hold if another non-terminal waiter already holds/adopted/intended this queue_dir/bat_name.
    $unownedClaimant = Find-ActiveQueueBatClaimant -QueueDirName $QueueDirName -BatName $BatName -ExcludeWaiterId $WaiterId -RegistryWaiters @($RegistryWaiters)
    if ($unownedClaimant['Found']) {
      return [ordered]@{
        Hold       = $true
        Unreadable = $false
        OwnerId    = [string]$unownedClaimant['WaiterId']
        OwnerState = [string]$unownedClaimant['State']
        Location   = $loc
        Path       = $p
        Reason     = "unowned finished queue receipt in $loc/ is still referenced by $($unownedClaimant['Reason'])"
        Error      = ''
      }
    }
  }

  return [ordered]@{ Hold = $false; Unreadable = $false; OwnerId = ''; OwnerState = ''; Location = ''; Path = ''; Reason = ''; Error = '' }
}

function Complete-LiveQueueBatClaimLocked {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$LiveEntry,
    [Parameter(Mandatory)][System.Collections.IDictionary]$LiveReg,
    [Parameter(Mandatory)][System.Collections.IDictionary]$LiveBat,
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$NowIso,
    [string]$ReceiptPath = '',
    [string]$HeadReceiptPath = '',
    [string]$CtrlReceiptPath = '',
    [switch]$IsDryRun
  )
  $q = $Waiter['queue']
  $idVal = [string]$Waiter['id']
  $qDirName = [string]$q['queue_dir']

  if ($LiveBat['OwnedByOther']) {
    Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock for $BatName ($($LiveBat['Location'])): live queue bat belongs to another waiter ($($LiveBat['OwnerId'])); leaving untouched"
    return $false
  }
  if ($LiveBat['Unreadable']) {
    Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock for $BatName ($($LiveBat['Location'])): live queue bat is unreadable ($($LiveBat['Error'])); leaving untouched"
    return $false
  }
  # Check the same under-lock snapshot that established ownership, including late arrivals.
  if (-not (Test-LiveWrapperPin $Waiter $LiveBat['Text'] $Cfg)) {
    Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch for $BatName ($($LiveBat['Location'])): cannot verify job call for pin $($Waiter['pin']), leaving untouched"
    return $false
  }
  $liveQ = if ($LiveEntry.Contains('queue') -and ($LiveEntry['queue'] -is [System.Collections.IDictionary])) { $LiveEntry['queue'] } else { $null }
  $hadPriorDispatch = ($q.Contains('dispatch_intended_utc') -and -not [string]::IsNullOrWhiteSpace([string]$q['dispatch_intended_utc'])) -or
                      ($null -ne $liveQ -and $liveQ.Contains('dispatch_intended_utc') -and -not [string]::IsNullOrWhiteSpace([string]$liveQ['dispatch_intended_utc']))
  if (-not $LiveBat['OwnedBySelf'] -and $hadPriorDispatch) {
    Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock for $BatName ($($LiveBat['Location'])): live queue bat lacks PC_WAITER_ID=$idVal after prior dispatch intent; leaving untouched"
    return $false
  }

  # Issue 3517 (Artoo + Codex sol #1): Before adopting an unowned live bat under waiters.json.lock,
  # (a) hold if a protected done/ or failed/ receipt exists (owned/referenced by another active waiter or unreadable), and
  # (b) hold if ANY other non-terminal waiter already holds/adopted/intended this (queue_dir, bat_name).
  if (-not $LiveBat['OwnedBySelf']) {
    $finGuard = Get-ProtectedFinishedQueueReceipt -QueueRoot $QueueRoot -QueueDirName $qDirName -BatName $BatName -WaiterId $idVal -RegistryWaiters @($LiveReg['waiters'])
    if ($finGuard['Hold']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal holding unowned live-bat adoption under lock for $BatName ($($finGuard['Location'])): $($finGuard['Reason']); leaving live bat and finished receipt untouched"
      return $false
    }
    $claimant = Find-ActiveQueueBatClaimant -QueueDirName $qDirName -BatName $BatName -ExcludeWaiterId $idVal -RegistryWaiters @($LiveReg['waiters'])
    if ($claimant['Found']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal holding unowned live-bat adoption under lock for $BatName ($($LiveBat['Location'])): $($claimant['Reason']); leaving untouched"
      return $false
    }
  }

  if ($IsDryRun) {
    [Console]::Out.WriteLine("[DRYRUN] Would adopt already-queued bat $BatName for $idVal")
    Write-WaiterLog -Cfg $Cfg -Message "[DRYRUN] would adopt $BatName for $idVal"
    return $false
  }

  $Waiter['state'] = 'queued'
  $Waiter['updated_utc'] = $NowIso
  $q['dispatch_intended'] = $false
  if (-not $LiveBat['OwnedBySelf']) {
    $q['adopted_existing'] = $true
  }
  if ($LiveBat['DeferredByFile']) {
    $q['deferred_tail_relay'] = $true
  }
  if ([string]::IsNullOrWhiteSpace([string]$q['queued_utc'])) {
    $q['queued_utc'] = $NowIso
  }
  if (-not [string]::IsNullOrWhiteSpace($ReceiptPath)) { $q['attempt_receipt_path'] = $ReceiptPath }
  if (-not [string]::IsNullOrWhiteSpace($HeadReceiptPath)) { $q['head_receipt_path'] = $HeadReceiptPath }
  if (-not [string]::IsNullOrWhiteSpace($CtrlReceiptPath)) { $q['control_receipt_path'] = $CtrlReceiptPath }

  # Persist adoption claim atomically under waiters.json.lock BEFORE releasing the lock so no second waiter
  # (in the same tick or a concurrent process) can ever adopt the same unowned live bat.
  $adoptList = New-Object 'System.Collections.Generic.List[object]'
  foreach ($cur in @($LiveReg['waiters'])) {
    if ([string]$cur['id'] -ceq $idVal) { $adoptList.Add($Waiter) } else { $adoptList.Add($cur) }
  }
  $LiveReg['waiters'] = $adoptList.ToArray()
  Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $LiveReg -Cfg $Cfg
  return $true
}

function Invoke-LiveQueueBatClaimUnderLock {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][string]$QueueRoot,
    [Parameter(Mandatory)][string]$BatName,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$NowIso,
    [switch]$IsDryRun
  )
  $idVal = [string]$Waiter['id']
  $claimLock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $liveReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $liveEntry = $null
    foreach ($cur in @($liveReg['waiters'])) {
      if ([string]$cur['id'] -ceq $idVal) { $liveEntry = $cur; break }
    }
    if ($null -eq $liveEntry -or ([string]$liveEntry['state'] -in $script:TerminalStates)) {
      $liveSt = if ($null -eq $liveEntry) { 'missing' } else { [string]$liveEntry['state'] }
      Write-WaiterLog -Cfg $Cfg -Message "$idVal live-bat adoption aborted under lock: waiter is now $liveSt"
      if ($null -ne $liveEntry) { $Waiter['state'] = $liveSt }
      return [ordered]@{ Handled = $true; Adopted = $false }
    }
    if ([string]$liveEntry['state'] -in @('queued', 'collecting', 'relaying')) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal live-bat adoption aborted under lock: waiter already in $($liveEntry['state'])"
      $Waiter['state'] = [string]$liveEntry['state']
      return [ordered]@{ Handled = $true; Adopted = $false }
    }
    $liveBatLock = Get-LiveQueueBatOwnership -QueueRoot $QueueRoot -BatName $BatName -WaiterId $idVal
    if (-not $liveBatLock['Exists']) {
      return [ordered]@{ Handled = $false; Adopted = $false }
    }
    $adopted = Complete-LiveQueueBatClaimLocked -Waiter $Waiter -LiveEntry $liveEntry -LiveReg $liveReg -LiveBat $liveBatLock `
      -QueueRoot $QueueRoot -BatName $BatName -Cfg $Cfg -NowIso $NowIso -IsDryRun:$IsDryRun
    return [ordered]@{ Handled = $true; Adopted = $adopted }
  } finally {
    $claimLock.Dispose()
  }
}

function ConvertTo-Crlf([string]$Text) {
  $norm = $Text -replace "`r`n", "`n" -replace "`r", "`n"
  if (-not $norm.EndsWith("`n")) { $norm += "`n" }
  return ($norm -replace "`n", "`r`n")
}

function Invoke-QueueStep {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [switch]$IsDryRun
  )
  $q = $Waiter['queue']
  $idVal = [string]$Waiter['id']
  $labelVal = [string]$Waiter['label']
  $now = Get-WaiterNowUtc $Cfg
  $nowIso = Format-IsoUtc $now

  if ($null -eq $q -or -not ($q -is [System.Collections.IDictionary])) {
    # Non-queue waiter (e.g., event-gated look-only waiter)
    if ($Waiter['look']['enabled']) {
      $Waiter['state'] = 'relaying'
      $Waiter['updated_utc'] = $nowIso
      return $true
    }
    Set-WaiterTerminal -Waiter $Waiter -NewState 'done' -Reason 'dependencies satisfied (no queue bat configured)' `
      -EventMessage "$labelVal DONE ($idVal): dependencies satisfied" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }

  $queueRoot = Join-Path $Cfg['PcRoot'] ([string]$q['queue_dir'])
  $batName = [string]$q['bat_name']
  $queueBatPath = Join-Path $queueRoot $batName

  # SAFETY RULE (pc-harness #2): Never pull, overwrite, or touch an already-queued or running .bat!
  # Issue 3517 (Artoo + Codex sol #1): Never adopt a live .bat outside waiters.json.lock. If a live bat
  # exists, acquire waiters.json.lock first to verify finished-receipt protection, active claimants, and
  # live cancellation, then persist adoption atomically under the lock (or hold cleanly in waiting_deps).
  $liveBat = Get-LiveQueueBatOwnership -QueueRoot $queueRoot -BatName $batName -WaiterId $idVal
  if ($liveBat['Exists']) {
    $claimRes = Invoke-LiveQueueBatClaimUnderLock -Waiter $Waiter -QueueRoot $queueRoot -BatName $batName -Cfg $Cfg -NowIso $nowIso -IsDryRun:$IsDryRun
    if ($claimRes['Handled']) {
      if ($claimRes['Adopted']) {
        $null = Write-WaiterEvent -Cfg $Cfg -Message "$labelVal adopted already-queued bat ($idVal): $batName (left untouched)" -IsDryRun:$IsDryRun
        return $true
      }
      return $false
    }
  }

  # Issue 3517 (Artoo + Codex sol #1): Pre-lock check so a waiter blocked by another non-terminal waiter's
  # finished receipt in done/ or failed/ (or active claim on the same queue_dir/bat_name) holds cleanly
  # before git fetch or DryRun.
  $preReg = $null
  $preLock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $preReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
  } finally {
    $preLock.Dispose()
  }
  $preDonePath = Join-Path (Join-Path $queueRoot 'done') $batName
  $preFailedPath = Join-Path (Join-Path $queueRoot 'failed') $batName
  if ((Test-Path -LiteralPath $preDonePath -PathType Leaf) -or (Test-Path -LiteralPath $preFailedPath -PathType Leaf)) {
    $preFin = Get-ProtectedFinishedQueueReceipt -QueueRoot $queueRoot -QueueDirName ([string]$q['queue_dir']) -BatName $batName -WaiterId $idVal -RegistryWaiters @($preReg['waiters'])
    if ($preFin['Hold']) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch for $batName ($($preFin['Location'])): $($preFin['Reason']); leaving finished receipt untouched"
      return $false
    }
  }
  $preClaimant = Find-ActiveQueueBatClaimant -QueueDirName ([string]$q['queue_dir']) -BatName $batName -ExcludeWaiterId $idVal -RegistryWaiters @($preReg['waiters'])
  if ($preClaimant['Found']) {
    Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch for ${batName}: $($preClaimant['Reason']); waiting for active claimant to finish"
    return $false
  }

  $pin = [string]$Waiter['pin']
  $pin8 = if ($pin.Length -ge 8) { $pin.Substring(0, 8) } else { $pin }
  $ctrlPin = [string]$Waiter['control_pin']
  $boardRepo = if (-not [string]::IsNullOrWhiteSpace([string]$q['board_repo'])) {
    Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['board_repo']) -Label 'queue.board_repo'
  } else {
    Join-Path $Cfg['BoardDir'] 'repo'
  }

  if ($ctrlPin -ceq 'origin/main') {
    $gitExe = Get-GitExe
    $ft = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('-C', $boardRepo, 'fetch', '-q', 'origin', 'main') -TimeoutSeconds 120
    if ($ft['ExitCode'] -ne 0) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal git fetch origin main failed (holding pending): $($ft['Combined'].Trim())"
      return $false
    }
    $rp = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('-C', $boardRepo, 'rev-parse', 'FETCH_HEAD')
    $resolvedCtrl = $rp['Stdout'].Trim()
    if ($rp['ExitCode'] -ne 0 -or $resolvedCtrl -cnotmatch '\A[0-9a-f]{40}\z') {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "could not resolve control_pin FETCH_HEAD in $boardRepo" `
        -EventMessage "$labelVal not run ($idVal): bad FETCH_HEAD in board repo ($resolvedCtrl)" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
    $ctrlPin = $resolvedCtrl
    $Waiter['control_pin'] = $ctrlPin
  }
  $invocation = Get-QueueInvocation $Waiter $Cfg
  $tokens = $invocation.Tokens
  $jobDirFull = $invocation.JobDir
  $targetBat = $invocation.Target
  $batSource = [string]$q['bat_source']
  $preparedBatText = $null

  if ($batSource -ceq 'repo') {
    $gitExe = Get-GitExe
    $branchName = [string]$Waiter['branch']
    if (-not [string]::IsNullOrWhiteSpace($branchName)) {
      $null = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('-C', $boardRepo, 'fetch', '-q', 'origin', "+refs/heads/${branchName}:refs/remotes/origin/$branchName")
    }
    $commitsToCheck = @($pin)
    if (-not [string]::IsNullOrWhiteSpace($ctrlPin)) { $commitsToCheck += $ctrlPin }
    foreach ($cSha in $commitsToCheck) {
      $chk = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('-C', $boardRepo, 'rev-parse', "${cSha}^{commit}")
      if ($chk['ExitCode'] -ne 0 -or $chk['Stdout'].Trim() -cne $cSha) {
        Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "commit $cSha not found in $boardRepo" `
          -EventMessage "$labelVal not run ($idVal): $cSha not in board repo" -Cfg $Cfg -IsDryRun:$IsDryRun
        return $true
      }
    }
    $repoRel = [string]$q['bat_repo_path']
    $show = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('-C', $boardRepo, 'show', "${pin}:${repoRel}")
    if ($show['ExitCode'] -ne 0 -or [string]::IsNullOrWhiteSpace($show['Stdout'])) {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "could not read ${pin}:${repoRel}" `
        -EventMessage "$labelVal not run ($idVal): could not read $repoRel at $pin8" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
    $preparedBatText = ConvertTo-Crlf $show['Stdout']
  } elseif ($batSource -ceq 'file') {
    $srcPath = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['bat_local_path']) -Label 'queue.bat_local_path'
    if (-not (Test-Path -LiteralPath $srcPath -PathType Leaf)) {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "local bat missing: $srcPath" `
        -EventMessage "$labelVal not run ($idVal): missing local bat $srcPath" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
    $preparedBatText = ConvertTo-Crlf ([IO.File]::ReadAllText($srcPath))
  } else {
    if (-not (Test-Path -LiteralPath $targetBat -PathType Leaf)) {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "direct bat missing: $targetBat" `
        -EventMessage "$labelVal not run ($idVal): missing target bat $targetBat" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
  }

  if ($null -ne $preparedBatText) {
    $reqMatch = [string]$q['require_bat_match']
    if (-not [string]::IsNullOrWhiteSpace($reqMatch) -and $preparedBatText -notmatch $reqMatch) {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "target bat did not match required pattern '$reqMatch'" `
        -EventMessage "$labelVal not run ($idVal): target bat failed pattern check '$reqMatch'" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
    if ([bool]$q['forbid_jw_step_parens'] -and $preparedBatText -match 'JW_STEP=[^"\r\n]*[()]') {
      Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason 'target bat has parentheses in JW_STEP' `
        -EventMessage "$labelVal not run ($idVal): target bat contains parentheses in JW_STEP" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
  }

  $safeIdForReceipt = ($idVal -replace '[^A-Za-z0-9._-]', '_')
  $receiptPath = Join-Path $jobDirFull ".waiter_attempt_${safeIdForReceipt}.txt"
  $headReceiptPath = if (-not [string]::IsNullOrWhiteSpace($pin) -and $pin -cmatch '\A[0-9a-f]{40}\z') {
    Join-Path $jobDirFull ".waiter_head_${safeIdForReceipt}.txt"
  } else { '' }
  $ctrlReceiptPath = if (-not [string]::IsNullOrWhiteSpace($ctrlPin)) {
    Join-Path $jobDirFull ".waiter_control_${safeIdForReceipt}.txt"
  } else { '' }
  $expandedArgs = $invocation.Arguments
  $callLine = if ([string]::IsNullOrWhiteSpace($expandedArgs)) {
    "call `"$targetBat`""
  } else {
    "call `"$targetBat`" $expandedArgs"
  }
  $commentLine = if (-not [string]::IsNullOrWhiteSpace([string]$q['comment'])) {
    'rem ' + (Expand-WaiterTokens -Template ([string]$q['comment']) -Tokens $tokens)
  } else {
    "rem Waiter $idVal ($labelVal) at $pin8"
  }
  $wrapperLines = @(
    '@echo off',
    [string]$q['queue_header'],
    $commentLine,
    "set `"PC_WAITER_ID=$idVal`"",
    "set `"PC_WAITER_ATTEMPT_RECEIPT=$receiptPath`""
  )
  if (-not [string]::IsNullOrWhiteSpace($headReceiptPath)) {
    $wrapperLines += "set `"PC_WAITER_HEAD_RECEIPT=$headReceiptPath`""
  }
  if (-not [string]::IsNullOrWhiteSpace($ctrlReceiptPath)) {
    $wrapperLines += "set `"PC_WAITER_CONTROL_RECEIPT=$ctrlReceiptPath`""
  }
  # Issue 3517 (Codex sol #2): STRICTLY gate OJ_DEFER_RELAY=1 on waiter relay being enabled.
  # Never disable opus_job_head.bat's tail publisher when relay.enabled is false (even if defer_tail_relay was set).
  $relayEnabled = ($Waiter.Contains('relay') -and ($Waiter['relay'] -is [System.Collections.IDictionary]) -and [bool]$Waiter['relay']['enabled'])
  if (-not $relayEnabled -and $q.Contains('defer_tail_relay')) {
    $q['defer_tail_relay'] = $false
  }
  $deferTailRelay = $relayEnabled
  if ($deferTailRelay) {
    $wrapperLines += 'set "OJ_DEFER_RELAY=1"'
  }
  $wrapperLines += $callLine
  $wrapperLines += 'exit /b %ERRORLEVEL%'
  $wrapperText = ($wrapperLines -join "`r`n") + "`r`n"

  if ($IsDryRun) {
    [Console]::Out.WriteLine("[DRYRUN] Would queue $queueBatPath -> $callLine")
    Write-WaiterLog -Cfg $Cfg -Message "[DRYRUN] would queue $batName for $idVal"
    return $false
  }

  if (-not (Test-Path -LiteralPath $queueRoot -PathType Container)) {
    $null = [IO.Directory]::CreateDirectory($queueRoot)
  }

  # Stage the queue wrapper outside the lock as a non-.bat sibling, then recheck live cancellation under
  # waiters.json.lock immediately before creating the launcher or moving the queue .bat into place (Artoo #2).
  $tmpBat = Join-Path $queueRoot ($batName + ".tmp.$PID.$([guid]::NewGuid().ToString('N'))")
  [IO.File]::WriteAllText($tmpBat, $wrapperText, $script:AsciiEnc)
  $commitLock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  $intentPersisted = $false
  $batMoved = $false
  $adoptedUnderCommitLock = $false
  try {
    $liveReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $liveEntry = $null
    foreach ($cur in @($liveReg['waiters'])) {
      if ([string]$cur['id'] -ceq $idVal) { $liveEntry = $cur; break }
    }
    if ($null -eq $liveEntry -or ([string]$liveEntry['state'] -in $script:TerminalStates)) {
      $liveSt = if ($null -eq $liveEntry) { 'missing' } else { [string]$liveEntry['state'] }
      Write-WaiterLog -Cfg $Cfg -Message "$idVal queue launch aborted under lock: waiter is now $liveSt (zero files written)"
      if ($null -ne $liveEntry) { $Waiter['state'] = $liveSt }
      if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
        try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
      }
      return $false
    }
    if ([string]$liveEntry['state'] -in @('queued', 'collecting', 'relaying')) {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal queue launch aborted under lock: waiter already in $($liveEntry['state'])"
      $Waiter['state'] = [string]$liveEntry['state']
      if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
        try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
      }
      return $false
    }

    # SAFETY RULE (pc-harness #2): Never overwrite an already-queued or running .bat.
    # Issue 3517 (Artoo + Codex sol #1): Exclusive lock-bound claim/adoption checks finished-receipt
    # protection and active registry claimants before adopting an unowned live bat, and persists
    # atomically before releasing waiters.json.lock.
    $liveBatLock = Get-LiveQueueBatOwnership -QueueRoot $queueRoot -BatName $batName -WaiterId $idVal
    if ($liveBatLock['Exists']) {
      if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
        try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
      }
      $adoptedUnderCommitLock = Complete-LiveQueueBatClaimLocked -Waiter $Waiter -LiveEntry $liveEntry -LiveReg $liveReg -LiveBat $liveBatLock `
        -QueueRoot $queueRoot -BatName $batName -Cfg $Cfg -NowIso $nowIso `
        -ReceiptPath $receiptPath -HeadReceiptPath $headReceiptPath -CtrlReceiptPath $ctrlReceiptPath -IsDryRun:$IsDryRun
      if (-not $adoptedUnderCommitLock) {
        return $false
      }
    }

    if (-not $adoptedUnderCommitLock) {
      # Issue 3517 (Artoo + Codex sol #1): Under the dispatch lock, hold reuse if done/ or failed/ still holds a
      # finished receipt owned by a different non-terminal waiter (or referenced by one, or unreadable), or if
      # another non-terminal waiter already claims this (queue_dir, bat_name).
      $finLock = Get-ProtectedFinishedQueueReceipt -QueueRoot $queueRoot -QueueDirName ([string]$q['queue_dir']) -BatName $batName -WaiterId $idVal -RegistryWaiters @($liveReg['waiters'])
      if ($finLock['Hold']) {
        if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
          try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
        }
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock for $batName ($($finLock['Location'])): $($finLock['Reason']); leaving finished receipt untouched"
        return $false
      }
      $claimLockCheck = Find-ActiveQueueBatClaimant -QueueDirName ([string]$q['queue_dir']) -BatName $batName -ExcludeWaiterId $idVal -RegistryWaiters @($liveReg['waiters'])
      if ($claimLockCheck['Found']) {
        if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
          try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
        }
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock for ${batName}: $($claimLockCheck['Reason']); leaving untouched"
        return $false
      }

      # Immutable per-waiter launcher rule (Artoo #2): refuse to overwrite an existing launcher with different content.
      if ($null -ne $preparedBatText) {
        if (-not (Test-Path -LiteralPath $jobDirFull -PathType Container)) {
          $null = [IO.Directory]::CreateDirectory($jobDirFull)
        }
        $newBytes = $script:AsciiEnc.GetBytes($preparedBatText)
        if (Test-Path -LiteralPath $targetBat -PathType Leaf) {
          $existingBytes = [IO.File]::ReadAllBytes($targetBat)
          $same = ($existingBytes.Length -eq $newBytes.Length)
          if ($same) {
            for ($bi = 0; $bi -lt $newBytes.Length; $bi++) {
              if ($existingBytes[$bi] -ne $newBytes[$bi]) { $same = $false; break }
            }
          }
          if (-not $same) {
            if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
              try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
            }
            Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' `
              -Reason "refusing to overwrite existing launcher with different content: $targetBat" `
              -EventMessage "$labelVal not run ($idVal): immutable launcher collision at $targetBat" `
              -Cfg $Cfg -IsDryRun:$IsDryRun
            return $true
          }
        } else {
          try {
            $fsOut = [IO.File]::Open($targetBat, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
            try {
              $fsOut.Write($newBytes, 0, $newBytes.Length)
            } finally {
              $fsOut.Dispose()
            }
          } catch [IO.IOException] {
            if (-not (Test-Path -LiteralPath $targetBat -PathType Leaf)) { throw }
            $existingBytes = [IO.File]::ReadAllBytes($targetBat)
            $same = ($existingBytes.Length -eq $newBytes.Length)
            if ($same) {
              for ($bi = 0; $bi -lt $newBytes.Length; $bi++) {
                if ($existingBytes[$bi] -ne $newBytes[$bi]) { $same = $false; break }
              }
            }
            if (-not $same) {
              if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
                try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
              }
              Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' `
                -Reason "refusing to overwrite existing launcher with different content: $targetBat" `
                -EventMessage "$labelVal not run ($idVal): immutable launcher collision at $targetBat" `
                -Cfg $Cfg -IsDryRun:$IsDryRun
              return $true
            }
          }
        }
      }

      # Re-check finished receipts under lock right before clearing receipts or archiving done/ and failed/.
      $finPreArchive = Get-ProtectedFinishedQueueReceipt -QueueRoot $queueRoot -QueueDirName ([string]$q['queue_dir']) -BatName $batName -WaiterId $idVal -RegistryWaiters @($liveReg['waiters'])
      if ($finPreArchive['Hold']) {
        if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
          try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
        }
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding dispatch under lock before archive for $batName ($($finPreArchive['Location'])): $($finPreArchive['Reason']); leaving finished receipt untouched"
        return $false
      }

      # Clear stale receipt files for this waiter id before queueing a fresh run (never touching queue/*.bat).
      foreach ($staleRec in @($receiptPath, $headReceiptPath, $ctrlReceiptPath)) {
        if (-not [string]::IsNullOrWhiteSpace($staleRec) -and (Test-Path -LiteralPath $staleRec -PathType Leaf)) {
          Remove-Item -LiteralPath $staleRec -Force -ErrorAction Stop
        }
      }

      # Rename any stale previous completed copy in done/ or failed/ only (never queue/ or queue/running/).
      $stamp = $now.ToUniversalTime().ToString('yyyyMMdd_HHmmss', [Globalization.CultureInfo]::InvariantCulture)
      foreach ($sub in @('done', 'failed')) {
        $oldCompleted = Join-Path (Join-Path $queueRoot $sub) $batName
        if (Test-Path -LiteralPath $oldCompleted -PathType Leaf) {
          $archName = $batName -ireplace '\.bat$', "_old_${stamp}.bat.txt"
          $archiveDest = Join-Path (Join-Path $queueRoot $sub) $archName
          if (Test-Path -LiteralPath $archiveDest -PathType Leaf) {
            $archName = $batName -ireplace '\.bat$', "_old_${stamp}_$([guid]::NewGuid().ToString('N').Substring(0,6)).bat.txt"
            $archiveDest = Join-Path (Join-Path $queueRoot $sub) $archName
          }
          Move-Item -LiteralPath $oldCompleted -Destination $archiveDest -ErrorAction Stop
        }
      }

      # Issue 3517 (Codex sol #1): Persist durable dispatch intent atomically under waiters.json.lock BEFORE
      # Move-Item exposes $queueBatPath in queue\. If the daemon stops or the final save fails after Move-Item,
      # restart recovers the exposed bat or finished receipt before stale auto-retire can run.
      $Waiter['updated_utc'] = $nowIso
      $q['dispatch_intended'] = $true
      $q['dispatch_bat'] = $batName
      $q['dispatch_intended_utc'] = $nowIso
      $q['bat_target'] = $targetBat
      $q['bat_args_expanded'] = $expandedArgs
      $q['attempt_receipt_path'] = $receiptPath
      $q['head_receipt_path'] = $headReceiptPath
      $q['control_receipt_path'] = $ctrlReceiptPath
      $q['deferred_tail_relay'] = [bool]$deferTailRelay

      $intentList = New-Object 'System.Collections.Generic.List[object]'
      foreach ($cur in @($liveReg['waiters'])) {
        if ([string]$cur['id'] -ceq $idVal) { $intentList.Add($Waiter) } else { $intentList.Add($cur) }
      }
      $liveReg['waiters'] = $intentList.ToArray()
      Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $liveReg -Cfg $Cfg
      $intentPersisted = $true

      Move-Item -LiteralPath $tmpBat -Destination $queueBatPath -ErrorAction Stop
      $batMoved = $true

      if ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_TEST_CRASH_AFTER_QUEUE_MOVE) -and $env:PC_WAITER_TEST_CRASH_AFTER_QUEUE_MOVE -ceq $idVal) {
        throw "Simulated crash after queue Move-Item before queued save for $idVal"
      }

      $Waiter['state'] = 'queued'
      $Waiter['updated_utc'] = $nowIso
      $q['queued_utc'] = $nowIso
      $q['dispatch_intended'] = $false

      # Persist queued state atomically under the same lock before releasing.
      $mergedList = New-Object 'System.Collections.Generic.List[object]'
      foreach ($cur in @($liveReg['waiters'])) {
        if ([string]$cur['id'] -ceq $idVal) { $mergedList.Add($Waiter) } else { $mergedList.Add($cur) }
      }
      $liveReg['waiters'] = $mergedList.ToArray()
      Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $liveReg -Cfg $Cfg
    }
  } catch {
    if (Test-Path -LiteralPath $tmpBat -PathType Leaf) {
      try { Remove-Item -LiteralPath $tmpBat -Force -ErrorAction SilentlyContinue } catch { }
    }
    if ($intentPersisted -and -not $batMoved -and -not (Test-Path -LiteralPath $queueBatPath -PathType Leaf)) {
      try {
        $q['dispatch_intended'] = $false
        $rollbackList = New-Object 'System.Collections.Generic.List[object]'
        foreach ($cur in @($liveReg['waiters'])) {
          if ([string]$cur['id'] -ceq $idVal) { $rollbackList.Add($Waiter) } else { $rollbackList.Add($cur) }
        }
        $liveReg['waiters'] = $rollbackList.ToArray()
        Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $liveReg -Cfg $Cfg
      } catch { }
    }
    throw
  } finally {
    $commitLock.Dispose()
  }

  if ($adoptedUnderCommitLock) {
    $null = Write-WaiterEvent -Cfg $Cfg -Message "$labelVal adopted already-queued bat ($idVal): $batName (left untouched)" -IsDryRun:$IsDryRun
    return $true
  }
  $null = Write-WaiterEvent -Cfg $Cfg -Message "$labelVal queued ($idVal, $($q['queue_header'])): $batName" -IsDryRun:$IsDryRun
  return $true
}

function Find-RelayHelperScript {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$Name
  )
  if ($env:PC_RUNNER_TEST -eq '1') {
    if ($Name -ceq 'relay_push.ps1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_RELAY_PUSH)) {
      return $env:PC_WAITER_RELAY_PUSH
    }
    if ($Name -ceq 'relay2_push_1207.ps1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_RELAY2_PUSH)) {
      return $env:PC_WAITER_RELAY2_PUSH
    }
  }
  $curFile = Join-Path (Join-Path $Cfg['PcRoot'] 'tools_live') 'current.txt'
  if (Test-Path -LiteralPath $curFile -PathType Leaf) {
    $ver = ([IO.File]::ReadAllText($curFile, $script:Utf8NoBom)).Trim()
    if (-not [string]::IsNullOrWhiteSpace($ver)) {
      $livePath = Join-Path (Join-Path (Join-Path (Join-Path $Cfg['PcRoot'] 'tools_live') $ver) 'pc') $Name
      if (Test-Path -LiteralPath $livePath -PathType Leaf) { return $livePath }
    }
  }
  $boardCopy = Join-Path $Cfg['BoardDir'] $Name
  if (Test-Path -LiteralPath $boardCopy -PathType Leaf) { return $boardCopy }
  $sibling = Join-Path $PSScriptRoot $Name
  if (Test-Path -LiteralPath $sibling -PathType Leaf) { return $sibling }
  return ''
}

function Invoke-RelayAndVerify {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$RelaySrc,
    [switch]$IsDryRun
  )
  $relay = $Waiter['relay']
  $tag = [string]$relay['tag']
  $relayJob = [string]$relay['job']
  $relayMode = [string]$relay['mode']
  $relayUrl = Get-RelayRepoUrl -Cfg $Cfg -RelayObj $relay

  if ($IsDryRun) {
    [Console]::Out.WriteLine("[DRYRUN] Would relay $RelaySrc to $relayUrl branch $tag (mode=$relayMode)")
    return [ordered]@{ Verified = $false; Sha = ''; DryRun = $true; Detail = 'dry-run' }
  }

  $printedSha = ''
  $relayLog = ''
  if ($relayMode -ceq 'staged') {
    $r2 = Find-RelayHelperScript -Cfg $Cfg -Name 'relay2_push_1207.ps1'
    if ([string]::IsNullOrWhiteSpace($r2)) {
      return [ordered]@{ Verified = $false; Sha = ''; DryRun = $false; Detail = 'relay2_push_1207.ps1 not found' }
    }
    $run = Invoke-ScriptOrCmd -Target $r2 -CmdArgs @('-Src', $RelaySrc, '-Branch', $tag)
    $relayLog = $run['Combined']
    if ($run['ExitCode'] -eq 0 -and $relayLog -cmatch "RELAY2 OK $([regex]::Escape($tag)) ([0-9a-f]{40})") {
      $printedSha = $Matches[1]
    }
  } else {
    $r1 = Find-RelayHelperScript -Cfg $Cfg -Name 'relay_push.ps1'
    if (-not [string]::IsNullOrWhiteSpace($r1)) {
      $run = Invoke-ScriptOrCmd -Target $r1 -CmdArgs @('-Job', $relayJob, '-Attempt', $RelaySrc, '-Mode', 'results')
      $relayLog = $run['Combined']
      if ($run['ExitCode'] -eq 0 -and $relayLog -cmatch "relayed: .* on $([regex]::Escape($tag)) at ([0-9a-f]{40})") {
        $printedSha = $Matches[1]
      }
    }
    # Verify remote match before deciding whether fallback relay2_push_1207.ps1 is needed.
    $verifiedFirst = $false
    if ($printedSha -cmatch '\A[0-9a-f]{40}\z') {
      $remFirst = Get-RemoteBranchSha -RemoteUrl $relayUrl -BranchName $tag
      if ($remFirst['Ok'] -and $remFirst['Exists'] -and $remFirst['Sha'] -ceq $printedSha) {
        $verifiedFirst = $true
      }
    }
    if (-not $verifiedFirst) {
      $r2 = Find-RelayHelperScript -Cfg $Cfg -Name 'relay2_push_1207.ps1'
      if (-not [string]::IsNullOrWhiteSpace($r2)) {
        Write-WaiterLog -Cfg $Cfg -Message "$($Waiter['id']): relay_push did not prove '$printedSha'; falling back to relay2_push_1207.ps1"
        $run2 = Invoke-ScriptOrCmd -Target $r2 -CmdArgs @('-Src', $RelaySrc, '-Branch', $tag)
        $relayLog = $run2['Combined']
        $printedSha = ''
        if ($run2['ExitCode'] -eq 0 -and $relayLog -cmatch "RELAY2 OK $([regex]::Escape($tag)) ([0-9a-f]{40})") {
          $printedSha = $Matches[1]
        }
      }
    }
  }

  # Strict 40-hex verification via git ls-remote (pc-harness #4: never allow "" == "").
  if ($printedSha -cnotmatch '\A[0-9a-f]{40}\z') {
    return [ordered]@{ Verified = $false; Sha = ''; DryRun = $false; Detail = "relay script produced no 40-hex SHA for $tag" }
  }
  $rem = Get-RemoteBranchSha -RemoteUrl $relayUrl -BranchName $tag
  if (-not $rem['Ok'] -or -not $rem['Exists'] -or $rem['Sha'] -cnotmatch '\A[0-9a-f]{40}\z' -or $rem['Sha'] -cne $printedSha) {
    return [ordered]@{
      Verified = $false
      Sha      = ''
      DryRun   = $false
      Detail   = "git ls-remote mismatch for $tag (printed='$printedSha', remote='$($rem['Sha'])', err='$($rem['Error'])')"
    }
  }
  return [ordered]@{ Verified = $true; Sha = $rem['Sha']; DryRun = $false; Detail = 'verified' }
}

function Start-NeonLook {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [bool]$JobOk = $true,
    [switch]$IsDryRun
  )
  $look = $Waiter['look']
  $idVal = [string]$Waiter['id']
  $labelVal = [string]$Waiter['label']
  $nowIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
  $t3Repo = if (-not [string]::IsNullOrWhiteSpace([string]$look['t3_repo'])) {
    [string]$look['t3_repo']
  } else {
    Join-Path $Cfg['PcRoot'] 't3_neon'
  }
  $t3Cmd = if (-not [string]::IsNullOrWhiteSpace([string]$look['t3_cmd'])) {
    [string]$look['t3_cmd']
  } elseif ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_T3_CMD)) {
    $env:PC_WAITER_T3_CMD
  } else {
    Join-Path (Join-Path (Join-Path $env:USERPROFILE '.t3') 'bin') 't3.cmd'
  }

  $lookBranch = [string]$look['branch']
  $repoUrl = Get-RepoUrl -Cfg $Cfg -RepoName ([string]$Waiter['repo'])
  $pin = [string]$Waiter['pin']
  $pin8 = if ($pin.Length -ge 8) { $pin.Substring(0, 8) } else { $pin }
  $ctrlPin = [string]$Waiter['control_pin']
  $ctrl8 = if ($ctrlPin.Length -ge 8) { $ctrlPin.Substring(0, 8) } else { $ctrlPin }
  $relaySha = [string]$Waiter['result']['relay_sha']
  $relaySha8 = if ($relaySha.Length -ge 8) { $relaySha.Substring(0, 8) } else { $relaySha }
  $stageFolder = if (-not [string]::IsNullOrWhiteSpace([string]$Waiter['result']['stage_dir_resolved'])) {
    Split-Path -Path ([string]$Waiter['result']['stage_dir_resolved']) -Leaf
  } elseif (-not [string]::IsNullOrWhiteSpace([string]$Waiter['result']['attempt_dir'])) {
    Split-Path -Path ([string]$Waiter['result']['attempt_dir']) -Leaf
  } else { '' }

  $tokens = [ordered]@{
    pin          = $pin
    pin8         = $pin8
    control_pin  = $ctrlPin
    control8     = $ctrl8
    relay_tag    = [string]$Waiter['relay']['tag']
    relay_sha    = $relaySha
    relay_sha8   = $relaySha8
    look_branch  = $lookBranch
    stage_folder = $stageFolder
    id           = $idVal
    label        = $labelVal
  }
  $title = Expand-WaiterTokens -Template ([string]$look['title']) -Tokens $tokens
  $briefRaw = if (-not [string]::IsNullOrWhiteSpace([string]$look['brief_file'])) {
    $bf = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$look['brief_file']) -Label 'look.brief_file'
    [IO.File]::ReadAllText($bf, $script:Utf8NoBom)
  } else {
    [string]$look['brief']
  }
  $brief = Expand-WaiterTokens -Template $briefRaw -Tokens $tokens

  if ($IsDryRun) {
    [Console]::Out.WriteLine("[DRYRUN] Would launch Neon look '$title' on branch $lookBranch")
    return $false
  }

  $gitExe = Get-GitExe
  $remLook = Get-RemoteBranchSha -RemoteUrl $repoUrl -BranchName $lookBranch
  if (-not $remLook['Ok']) {
    Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "could not check remote look branch ${lookBranch}: $($remLook['Error'])" `
      -EventMessage "NEON LOOK not started ($idVal): remote branch check failed for $lookBranch" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }
  if ($remLook['Exists']) {
    Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "look branch $lookBranch already exists on remote" `
      -EventMessage "NEON LOOK not started ($idVal): branch $lookBranch already exists" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }

  try {
    $startResult = Invoke-InLocation -Path $t3Repo -ScriptBlock {
      $null = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('fetch', '-q', 'origin', 'main')
      $mnRes = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('rev-parse', 'FETCH_HEAD')
      $mainSha = $mnRes['Stdout'].Trim()
      if ($mnRes['ExitCode'] -ne 0 -or $mainSha -cnotmatch '\A[0-9a-f]{40}\z') {
        throw "Could not resolve FETCH_HEAD in ${t3Repo}: '$mainSha'"
      }
      $locRes = Invoke-ExternalCmd -Exe $gitExe -CmdArgs @('branch', '--list', $lookBranch)
      if (-not [string]::IsNullOrWhiteSpace($locRes['Stdout'].Trim())) {
        return [ordered]@{ ExistsLocal = $true; AbortedCancelled = $false; StartOut = $null }
      }
      # Artoo #2 (R3): Atomically claim 'looking' phase under waiters.json.lock immediately before launching t3,
      # then release the lock before the external call so -Cancel sees committed launch.
      $claimLook = Claim-WaiterPhaseAtomic -WaiterId $idVal -Phase 'looking' -Waiter $Waiter -Cfg $Cfg
      if (-not $claimLook['Claimed']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal Neon look launch aborted under lock: $($claimLook['Reason'])"
        $Waiter['state'] = [string]$claimLook['LiveState']
        return [ordered]@{ ExistsLocal = $false; AbortedCancelled = $true; SkipLook = [bool]$claimLook['SkipLook']; SkipDetail = [string]$claimLook['SkipDetail']; StartOut = $null }
      }
      $cmdOut = Invoke-ExternalCmd -Exe $t3Cmd -CmdArgs @(
        'thread', 'start',
        '--title', $title,
        '--provider', [string]$look['provider'],
        '--model', [string]$look['model'],
        '--worktree', $mainSha,
        '--branch', $lookBranch,
        '--json', '.', '-'
      ) -StdinText $brief -TimeoutSeconds 120
      return [ordered]@{ ExistsLocal = $false; AbortedCancelled = $false; SkipLook = $false; SkipDetail = ''; StartOut = $cmdOut }
    }
  } catch {
    Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "Neon look launch failed closed: $($_.Exception.Message)" `
      -EventMessage "NEON LOOK not started ($idVal): $($_.Exception.Message)" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }

  if ($startResult['AbortedCancelled']) {
    if ([bool]$startResult['SkipLook']) {
      $skipDetail = if (-not [string]::IsNullOrWhiteSpace([string]$startResult['SkipDetail'])) { [string]$startResult['SkipDetail'] } else { 'cancelled' }
      $Waiter['result']['look_skipped'] = $true
      $Waiter['result']['look_skip_reason'] = $skipDetail
      $Waiter['skip_look'] = $true
      $Waiter['result_collect_only'] = $true
      $finalLookSkipState = if ($JobOk) { 'done' } else { 'failed' }
      $finalLookSkipReason = if ($JobOk) {
        "completed and verified (relay=$($Waiter['result']['relay_sha']); optional look skipped: $skipDetail)"
      } else {
        "job failed (queue_failed=$($Waiter['result']['queue_failed']), done=$($Waiter['result']['done_line']); optional look skipped: $skipDetail)"
      }
      Set-WaiterTerminal -Waiter $Waiter -NewState $finalLookSkipState `
        -Reason $finalLookSkipReason `
        -EventMessage "$labelVal $(if ($JobOk) { 'DONE' } else { 'FAILED' }) ($idVal): optional look skipped before start ($skipDetail)" `
        -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
    return $false
  }
  if ($startResult['ExistsLocal']) {
    Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "local look branch $lookBranch already exists" `
      -EventMessage "NEON LOOK not started ($idVal): branch $lookBranch already exists locally" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }

  $cmdOut = $startResult['StartOut']
  $tid = ''
  if ($cmdOut['ExitCode'] -eq 0 -and -not [string]::IsNullOrWhiteSpace($cmdOut['Stdout'])) {
    try {
      $parsed = ConvertFrom-JsonStrict -Text $cmdOut['Stdout'] -Context 't3 thread start'
      if ($parsed.Contains('threadId')) { $tid = [string]$parsed['threadId'] }
    } catch {
      if ($cmdOut['Combined'] -match '"threadId"\s*:\s*"([^"]+)"') { $tid = $Matches[1] }
    }
  }
  if ([string]::IsNullOrWhiteSpace($tid)) {
    Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "t3 thread start failed: $($cmdOut['Combined'].Trim())" `
      -EventMessage "NEON LOOK not started ($idVal): t3 start failed for $lookBranch" -Cfg $Cfg -IsDryRun:$IsDryRun
    return $true
  }

  $look['thread_id'] = $tid
  $look['started_utc'] = $nowIso
  $Waiter['state'] = 'looking'
  $Waiter['phase_claimed'] = ''
  $Waiter['phase_claimed_utc'] = ''
  $Waiter['updated_utc'] = $nowIso
  $null = Write-WaiterEvent -Cfg $Cfg -Message "NEON LOOK started ($idVal): $labelVal ($lookBranch), thread $tid, relay $($Waiter['relay']['tag']) at $relaySha8" -IsDryRun:$IsDryRun
  return $true
}

function Claim-WaiterPhaseAtomic {
  param(
    [Parameter(Mandatory)][string]$WaiterId,
    [Parameter(Mandatory)][string]$Phase,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $freshReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $found = $null
    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($cur in @($freshReg['waiters'])) {
      if ([string]$cur['id'] -ceq $WaiterId) {
        $found = $cur
        $curState = [string]$cur['state']
        if ($curState -in $script:TerminalStates) {
          return [ordered]@{ Claimed = $false; LiveState = $curState; SkipLook = $false; SkipDetail = ''; Reason = "waiter became terminal ($curState)" }
        }
        $curStaleReason = if ($cur.Contains('stale_reason')) { [string]$cur['stale_reason'] } else { '' }
        $curStaleDetail = if ($cur.Contains('stale_detail')) { [string]$cur['stale_detail'] } else { '' }
        $curSkipLook = ($cur.Contains('skip_look') -and [bool]$cur['skip_look'])
        if ($Phase -ceq 'looking' -and ($curSkipLook -or $curStaleReason -ceq 'cancelled')) {
          $detailTxt = if (-not [string]::IsNullOrWhiteSpace($curStaleDetail)) { $curStaleDetail } elseif (-not [string]::IsNullOrWhiteSpace($curStaleReason)) { $curStaleReason } else { 'skip_look' }
          return [ordered]@{ Claimed = $false; LiveState = $curState; SkipLook = $true; SkipDetail = $detailTxt; Reason = "waiter marked skip_look ($detailTxt)" }
        }
        # Preserve any concurrent collect-only / operator-cancel metadata written under lock.
        if (-not [string]::IsNullOrWhiteSpace($curStaleReason) -and ([string]::IsNullOrWhiteSpace([string]$Waiter['stale_reason']) -or $curStaleReason -ceq 'cancelled')) {
          $Waiter['stale_reason'] = $curStaleReason
          $Waiter['stale_detail'] = $curStaleDetail
          if ($cur.Contains('stale_utc') -and -not [string]::IsNullOrWhiteSpace([string]$cur['stale_utc'])) {
            $Waiter['stale_utc'] = [string]$cur['stale_utc']
          }
          $Waiter['result_collect_only'] = $true
          $Waiter['skip_look'] = $true
        } elseif ($curSkipLook) {
          $Waiter['skip_look'] = $true
        }
        if ($cur.Contains('result') -and ($cur['result'] -is [System.Collections.IDictionary]) -and
            $cur['result'].Contains('cancel_during_phase') -and -not [string]::IsNullOrWhiteSpace([string]$cur['result']['cancel_during_phase']) -and
            $Waiter.Contains('result') -and ($Waiter['result'] -is [System.Collections.IDictionary]) -and
            [string]::IsNullOrWhiteSpace([string]$Waiter['result']['cancel_during_phase'])) {
          $Waiter['result']['cancel_during_phase'] = [string]$cur['result']['cancel_during_phase']
        }
        $nowIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
        $Waiter['phase_claimed'] = $Phase
        $Waiter['phase_claimed_utc'] = $nowIso
        $Waiter['updated_utc'] = $nowIso
        $list.Add($Waiter)
      } else {
        $list.Add($cur)
      }
    }
    if ($null -eq $found) {
      return [ordered]@{ Claimed = $false; LiveState = 'missing'; SkipLook = $false; SkipDetail = ''; Reason = "waiter '$WaiterId' removed from registry" }
    }
    $freshReg['waiters'] = $list.ToArray()
    Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $freshReg -Cfg $Cfg
    return [ordered]@{ Claimed = $true; LiveState = [string]$Waiter['state']; SkipLook = $false; SkipDetail = ''; Reason = '' }
  } finally {
    $lock.Dispose()
  }
}

function Read-CommitReceipt {
  param(
    [Parameter(Mandatory)][string]$ReceiptPath,
    [Parameter(Mandatory)][string]$ExpectedSha,
    [Parameter(Mandatory)][string]$BoundAttemptPath,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$Label
  )
  if ([string]::IsNullOrWhiteSpace($ReceiptPath) -or -not (Test-Path -LiteralPath $ReceiptPath -PathType Leaf)) {
    return [ordered]@{ Exists = $false; Valid = $false; Sha = ''; Error = '' }
  }
  $raw = ([IO.File]::ReadAllText($ReceiptPath, $script:Utf8NoBom)).Trim()
  if ($raw -cnotmatch '\A([0-9a-f]{40})(?:[ \t]+([^\r\n]+))?\z') {
    return [ordered]@{ Exists = $true; Valid = $false; Sha = $raw; Error = "$Label receipt has invalid format '$raw': $ReceiptPath" }
  }
  $recSha = $Matches[1]
  $recAttempt = if ($Matches.ContainsKey(2) -and -not [string]::IsNullOrWhiteSpace($Matches[2])) { $Matches[2].Trim() } else { '' }
  if ($recSha -cne $ExpectedSha) {
    return [ordered]@{ Exists = $true; Valid = $false; Sha = $recSha; Error = "$Label receipt SHA '$recSha' does not match expected '$ExpectedSha'" }
  }
  if ([string]::IsNullOrWhiteSpace($recAttempt)) {
    return [ordered]@{ Exists = $true; Valid = $false; Sha = $recSha; Error = "$Label receipt is missing bound attempt path (SHA-only receipt rejected): $ReceiptPath" }
  }
  try {
    $resolvedRecAttempt = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $recAttempt -Label "${Label}_receipt_attempt"
    $resolvedBound = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $BoundAttemptPath -Label 'bound_attempt'
  } catch {
    return [ordered]@{ Exists = $true; Valid = $false; Sha = $recSha; Error = "$Label receipt attempt path invalid: $($_.Exception.Message)" }
  }
  $cmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
  if (-not [string]::Equals($resolvedRecAttempt, $resolvedBound, $cmp)) {
    return [ordered]@{ Exists = $true; Valid = $false; Sha = $recSha; Error = "$Label receipt attempt '$resolvedRecAttempt' does not match bound attempt '$resolvedBound'" }
  }
  return [ordered]@{ Exists = $true; Valid = $true; Sha = $recSha; Error = '' }
}

function Test-WaiterStillRunnable {
  param(
    [Parameter(Mandatory)][string]$WaiterId,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $freshReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    foreach ($cur in @($freshReg['waiters'])) {
      if ([string]$cur['id'] -ceq $WaiterId) {
        $curState = [string]$cur['state']
        if ($curState -in $script:TerminalStates) {
          return [ordered]@{ Ok = $false; LiveState = $curState; Reason = "waiter became terminal ($curState)" }
        }
        return [ordered]@{ Ok = $true; LiveState = $curState; Reason = '' }
      }
    }
    return [ordered]@{ Ok = $false; LiveState = 'missing'; Reason = "waiter '$WaiterId' removed from registry" }
  } finally {
    $lock.Dispose()
  }
}

function Resolve-BoundAttemptDir {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [Parameter(Mandatory)][string]$JobDirFull
  )
  $idVal = [string]$Waiter['id']
  $safeId = ($idVal -replace '[^A-Za-z0-9._-]', '_')
  $q = if ($Waiter.Contains('queue') -and ($Waiter['queue'] -is [System.Collections.IDictionary])) { $Waiter['queue'] } else { $null }
  $pin = [string]$Waiter['pin']
  $ctrlPin = [string]$Waiter['control_pin']
  $batName = if ($null -ne $q) { [string]$q['bat_name'] } else { '' }
  $pcRootFull = [IO.Path]::GetFullPath($Cfg['PcRoot']).TrimEnd('\', '/')
  $pathCmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }

  $boundPath = ''
  $boundMethod = ''

  # Priority 1: Explicit per-waiter attempt receipt file written by opus_job_head.bat via PC_WAITER_ATTEMPT_RECEIPT.
  $receiptPath = if ($null -ne $q -and $q.Contains('attempt_receipt_path') -and -not [string]::IsNullOrWhiteSpace([string]$q['attempt_receipt_path'])) {
    [string]$q['attempt_receipt_path']
  } elseif (-not [string]::IsNullOrWhiteSpace($JobDirFull)) {
    Join-Path $JobDirFull ".waiter_attempt_${safeId}.txt"
  } else { '' }

  if (-not [string]::IsNullOrWhiteSpace($receiptPath) -and (Test-Path -LiteralPath $receiptPath -PathType Leaf)) {
    $rawRec = ([IO.File]::ReadAllText($receiptPath, $script:Utf8NoBom)).Trim()
    if ([string]::IsNullOrWhiteSpace($rawRec)) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'receipt_file'; Error = "attempt receipt is empty: $receiptPath" }
    }
    $candPath = if ([IO.Path]::IsPathRooted($rawRec)) { $rawRec } else { Join-Path $JobDirFull $rawRec }
    $resolvedCand = ''
    try {
      $resolvedCand = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $candPath -Label 'attempt_receipt_path'
    } catch {
      return [ordered]@{ Found = $false; Path = ''; Method = 'receipt_file'; Error = "attempt receipt path invalid: $($_.Exception.Message)" }
    }
    if ([string]::Equals($resolvedCand, $pcRootFull, $pathCmp)) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'receipt_file'; Error = "attempt receipt must name a subfolder inside PcRoot, not PcRoot itself: $resolvedCand" }
    }
    if (-not (Test-Path -LiteralPath $resolvedCand -PathType Container)) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'receipt_file'; Error = "attempt receipt names missing folder: $resolvedCand" }
    }
    $boundPath = $resolvedCand
    $boundMethod = 'receipt_file'
  }

  # Priority 2: Explicit per-waiter marker inside out_* (waiter_id.txt / .waiter_id / PC_WAITER_ID / queue bat name).
  # Never falls back to a pin-only match (two runs of the exact same pin must never collide).
  if ([string]::IsNullOrWhiteSpace($boundPath)) {
    if ([string]::IsNullOrWhiteSpace($JobDirFull) -or -not (Test-Path -LiteralPath $JobDirFull -PathType Container)) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'none'; Error = "job directory does not exist: $JobDirFull" }
    }
    $queuedAt = if ($null -ne $q -and -not [string]::IsNullOrWhiteSpace([string]$q['queued_utc'])) {
      (Parse-IsoUtc ([string]$q['queued_utc']) "$idVal.queued_utc").AddMinutes(-1).UtcDateTime
    } else {
      [DateTime]::MinValue
    }
    $outs = @(Get-ChildItem -LiteralPath $JobDirFull -Directory -Filter 'out_*' -ErrorAction SilentlyContinue |
      Where-Object { $_.LastWriteTimeUtc -ge $queuedAt } |
      Sort-Object -Property LastWriteTimeUtc -Descending)
    if ($outs.Count -eq 0) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'none'; Error = "no out_* attempt directory in $JobDirFull since $queuedAt" }
    }

    $waiterMatched = New-Object 'System.Collections.Generic.List[string]'
    $unboundClean = New-Object 'System.Collections.Generic.List[string]'
    foreach ($cand in $outs) {
      $dirPath = $cand.FullName
      $otherOwner = $false
      foreach ($markerName in @('waiter_id.txt', '.waiter_id')) {
        $mp = Join-Path $dirPath $markerName
        if (Test-Path -LiteralPath $mp -PathType Leaf) {
          $owner = ([IO.File]::ReadAllText($mp, $script:Utf8NoBom)).Trim()
          if ($owner -ceq $idVal) {
            $waiterMatched.Add($dirPath)
            $otherOwner = $false
            break
          } elseif (-not [string]::IsNullOrWhiteSpace($owner)) {
            $otherOwner = $true
            break
          }
        }
      }
      if ($otherOwner -or $waiterMatched.Contains($dirPath)) { continue }

      $statusPath = Join-Path $dirPath 'status.txt'
      if (Test-Path -LiteralPath $statusPath -PathType Leaf) {
        $sText = [IO.File]::ReadAllText($statusPath, $script:Utf8NoBom)
        if ($sText -cmatch ("PC_WAITER_ID=$([regex]::Escape($idVal))(?:\r|\n|\s|$)") -or
            (-not [string]::IsNullOrWhiteSpace($batName) -and $sText.Contains($batName))) {
          $waiterMatched.Add($dirPath)
          continue
        }
        if ($sText -cmatch 'PC_WAITER_ID=([A-Za-z0-9._-]+)' -and $Matches[1] -cne $idVal) {
          continue
        }
      }
      $unboundClean.Add($dirPath)
    }

    if ($waiterMatched.Count -eq 1) {
      $boundPath = $waiterMatched[0]
      $boundMethod = 'waiter_marker'
    } elseif ($waiterMatched.Count -gt 1) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'ambiguous'; Error = "multiple out_* directories matched waiter '$idVal' in $JobDirFull" }
    } elseif ($null -ne $q -and [bool]$q['allow_unbound_attempt'] -and $unboundClean.Count -eq 1) {
      $boundPath = $unboundClean[0]
      $boundMethod = 'unbound_explicit'
    } else {
      return [ordered]@{
        Found  = $false
        Path   = ''
        Method = 'none'
        Error  = "no out_* attempt bound by receipt or waiter marker for '$idVal' in $JobDirFull (candidates=$($outs.Count))"
      }
    }
  }

  # Verify the bound attempt's status.txt (if present) and require positive candidate commit proof (Artoo R3 #1).
  # Match ONLY real opus_job_head.ps1 success lines anchored strictly at line start:
  #   "checkout <name> <40-hex> [<repo>]" or "slot checkout <name> <40-hex> [<repo>]"
  # Reject error lines such as "FAILED: checkout head <pin>" (job_wrap.bat:243) and 41+ hex prefixes.
  $statusProvesPin = $false
  $boundStatus = Join-Path $boundPath 'status.txt'
  if (Test-Path -LiteralPath $boundStatus -PathType Leaf) {
    $stText = [IO.File]::ReadAllText($boundStatus, $script:Utf8NoBom)
    foreach ($sLine in @($stText -split '\r?\n')) {
      if (-not [string]::IsNullOrWhiteSpace($pin) -and $sLine -cmatch '\A(?:slot )?checkout ((?i:head|candidate|new|bench)) ([0-9a-f]{40})(?:\s|\z)') {
        if ($Matches[2] -cne $pin) {
          return [ordered]@{ Found = $false; Path = ''; Method = 'pin_mismatch'; Error = "bound attempt $boundPath checked out $($Matches[1]) $($Matches[2]), expected $pin" }
        }
        $statusProvesPin = $true
      }
      if (-not [string]::IsNullOrWhiteSpace($ctrlPin) -and $ctrlPin -cmatch '\A[0-9a-f]{40}\z' -and $sLine -cmatch '\A(?:slot )?checkout (?i:control|old) ([0-9a-f]{40})(?:\s|\z)' -and $Matches[1] -cne $ctrlPin) {
        return [ordered]@{ Found = $false; Path = ''; Method = 'control_mismatch'; Error = "bound attempt $boundPath checked out control $($Matches[1]), expected $ctrlPin" }
      }
    }
  }

  # Positive candidate commit proof (status.txt checkout line OR PC_WAITER_HEAD_RECEIPT for this same attempt).
  if (-not [string]::IsNullOrWhiteSpace($pin) -and $pin -cmatch '\A[0-9a-f]{40}\z') {
    $headRecPath = if ($null -ne $q -and $q.Contains('head_receipt_path') -and -not [string]::IsNullOrWhiteSpace([string]$q['head_receipt_path'])) {
      [string]$q['head_receipt_path']
    } elseif (-not [string]::IsNullOrWhiteSpace($JobDirFull)) {
      Join-Path $JobDirFull ".waiter_head_${safeId}.txt"
    } else { '' }
    $headRec = Read-CommitReceipt -ReceiptPath $headRecPath -ExpectedSha $pin -BoundAttemptPath $boundPath -Cfg $Cfg -Label 'candidate head'
    if ($headRec['Exists'] -and -not $headRec['Valid']) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'head_receipt_mismatch'; Error = [string]$headRec['Error'] }
    }
    $headReceiptProvesPin = ($headRec['Exists'] -and $headRec['Valid'])
    if (-not $statusProvesPin -and -not $headReceiptProvesPin) {
      return [ordered]@{
        Found  = $false
        Path   = ''
        Method = 'candidate_proof_missing'
        Error  = "bound attempt $boundPath has no positive candidate checkout proof for pin $pin (missing matching status.txt checkout line and PC_WAITER_HEAD_RECEIPT)"
      }
    }
  }

  # Paired runs (control_pin set to a 40-hex commit) MUST present a matching PC_WAITER_CONTROL_RECEIPT!
  if (-not [string]::IsNullOrWhiteSpace($ctrlPin) -and $ctrlPin -cmatch '\A[0-9a-f]{40}\z') {
    $ctrlRecPath = if ($null -ne $q -and $q.Contains('control_receipt_path') -and -not [string]::IsNullOrWhiteSpace([string]$q['control_receipt_path'])) {
      [string]$q['control_receipt_path']
    } elseif (-not [string]::IsNullOrWhiteSpace($JobDirFull)) {
      Join-Path $JobDirFull ".waiter_control_${safeId}.txt"
    } else { '' }
    $ctrlRec = Read-CommitReceipt -ReceiptPath $ctrlRecPath -ExpectedSha $ctrlPin -BoundAttemptPath $boundPath -Cfg $Cfg -Label 'paired control'
    if (-not $ctrlRec['Exists']) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'control_receipt_missing'; Error = "paired job missing control receipt: $ctrlRecPath" }
    }
    if (-not $ctrlRec['Valid']) {
      return [ordered]@{ Found = $false; Path = ''; Method = 'control_receipt_mismatch'; Error = [string]$ctrlRec['Error'] }
    }
  }

  return [ordered]@{ Found = $true; Path = $boundPath; Method = $boundMethod; Error = '' }
}

function Read-AttemptDoneAndGate {
  param(
    [AllowEmptyString()][string]$AttemptDir
  )
  $doneLine = 'no done.txt'
  $gateOver = ''
  if (-not [string]::IsNullOrWhiteSpace($AttemptDir)) {
    $doneFile = Join-Path $AttemptDir 'done.txt'
    if (Test-Path -LiteralPath $doneFile -PathType Leaf) {
      $dLines = @([IO.File]::ReadAllLines($doneFile, $script:Utf8NoBom))
      $dMatch = @($dLines | Where-Object { $_ -match '^done ' })
      if ($dMatch.Count -gt 0) { $doneLine = $dMatch[-1].Trim() }
      elseif ($dLines.Count -gt 0) { $doneLine = $dLines[0].Trim() }
    }
    $goFile = Join-Path $AttemptDir 'gate_over.txt'
    if (Test-Path -LiteralPath $goFile -PathType Leaf) {
      $gateOver = ((@([IO.File]::ReadAllLines($goFile, $script:Utf8NoBom))) -join '; ').Trim()
    }
  }
  return [ordered]@{ DoneLine = $doneLine; GateOver = $gateOver }
}

function Test-WaiterHeadReceipts {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [AllowEmptyString()][string]$AttemptDir,
    [AllowEmptyString()][string]$FinishedBat
  )
  $q = $Waiter['queue']
  $pin = [string]$Waiter['pin']
  $ctrlPin = [string]$Waiter['control_pin']
  $expArgs = if ($q -is [System.Collections.IDictionary]) { [string]$q['bat_args_expanded'] } else { '' }

  $resolvedFinBat = ''
  if (-not [string]::IsNullOrWhiteSpace($FinishedBat)) {
    try {
      $resolvedFinBat = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $FinishedBat -Label 'result.finished_queue_bat'
    } catch {
      $resolvedFinBat = ''
    }
  } elseif ($q -is [System.Collections.IDictionary] -and -not [string]::IsNullOrWhiteSpace([string]$q['bat_name'])) {
    $qRoot = Join-Path $Cfg['PcRoot'] ([string]$q['queue_dir'])
    $bn = [string]$q['bat_name']
    $candDone = Join-Path (Join-Path $qRoot 'done') $bn
    $candFail = Join-Path (Join-Path $qRoot 'failed') $bn
    if (Test-Path -LiteralPath $candFail -PathType Leaf) { $resolvedFinBat = $candFail }
    elseif (Test-Path -LiteralPath $candDone -PathType Leaf) { $resolvedFinBat = $candDone }
  }

  $argOk = $true
  if (-not [string]::IsNullOrWhiteSpace($expArgs)) {
    if ([string]::IsNullOrWhiteSpace($resolvedFinBat) -or -not (Test-Path -LiteralPath $resolvedFinBat -PathType Leaf)) {
      $argOk = $false
    } else {
      $qfText = [IO.File]::ReadAllText($resolvedFinBat)
      $argOk = $qfText.Contains("`" $expArgs")
    }
  }

  $rc8 = New-Object 'System.Collections.Generic.List[string]'
  $statusPath = if (-not [string]::IsNullOrWhiteSpace($AttemptDir)) { Join-Path $AttemptDir 'status.txt' } else { '' }
  if (-not [string]::IsNullOrWhiteSpace($statusPath) -and (Test-Path -LiteralPath $statusPath -PathType Leaf)) {
    foreach ($sLine in @([IO.File]::ReadAllLines($statusPath, $script:Utf8NoBom))) {
      if ($sLine -cmatch '\A(?:slot )?checkout ((?i:head|candidate|new|bench|control|old)) ([0-9a-f]{40})(?:\s|\z)') {
        $rc8.Add("$($Matches[1].ToLowerInvariant())=$($Matches[2])")
      }
    }
  }
  $hasHead = (@($rc8 | Where-Object { $_ -match '^(head|candidate|new|bench)=' }).Count -gt 0)
  $badHead = @($rc8 | Where-Object {
    ($_ -match '^(head|candidate|new|bench)=' -and $_ -notmatch "=$([regex]::Escape($pin))$") -or
    (-not [string]::IsNullOrWhiteSpace($ctrlPin) -and $_ -match '^(control|old)=' -and $_ -notmatch "=$([regex]::Escape($ctrlPin))$")
  }).Count
  $rcSummary = ($rc8.ToArray() -join ', ')
  return [ordered]@{
    Ok      = ($argOk -and $hasHead -and $badHead -eq 0)
    ArgOk   = $argOk
    Summary = $rcSummary
  }
}

function Step-SingleWaiter {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$Waiter,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg,
    [switch]$IsDryRun
  )
  $changed = $false
  $idVal = [string]$Waiter['id']
  $labelVal = [string]$Waiter['label']
  $pin = [string]$Waiter['pin']
  $pin8 = if ($pin.Length -ge 8) { $pin.Substring(0, 8) } else { $pin }

  if ([string]$Waiter['state'] -in $script:TerminalStates) {
    return $false
  }

  # Issue 3517 (Codex sol #1; Artoo PR #3547): Before stale auto-retire or new dispatch, recover any
  # pre-dispatch waiter whose own queue bat or finished receipt (matching PC_WAITER_ID) was already exposed
  # on disk (e.g. crash between Move-Item and queued save). Hold safely if a candidate bat is unreadable.
  if ([string]$Waiter['state'] -in @('waiting_checks', 'waiting_deps')) {
    $qRec = if ($Waiter.Contains('queue') -and ($Waiter['queue'] -is [System.Collections.IDictionary])) { $Waiter['queue'] } else { $null }
    if ($null -ne $qRec) {
      $exposed = Find-ExposedDispatchedBat -Waiter $Waiter -Cfg $Cfg
      $nowRecIso = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
      if ($exposed['Found']) {
        $prevPreState = [string]$Waiter['state']
        $Waiter['state'] = 'queued'
        $Waiter['updated_utc'] = $nowRecIso
        $qRec['dispatch_intended'] = $false
        if ([string]::IsNullOrWhiteSpace([string]$qRec['queued_utc'])) {
          $qRec['queued_utc'] = if (-not [string]::IsNullOrWhiteSpace([string]$qRec['dispatch_intended_utc'])) {
            [string]$qRec['dispatch_intended_utc']
          } else {
            $nowRecIso
          }
        }
        if ([bool]$exposed['DeferredByFile']) {
          $qRec['deferred_tail_relay'] = $true
        }
        $changed = $true
        $null = Write-WaiterEvent -Cfg $Cfg `
          -Message "$labelVal RECOVERED ($idVal): found already-dispatched bat $($exposed['BatName']) ($($exposed['Location'])) from $prevPreState; resuming in queued" `
          -IsDryRun:$IsDryRun
        if (-not $IsDryRun) {
          $recSave = Save-WaiterUpdateAtomic -UpdatedWaiter $Waiter -ExpectedPrevState $prevPreState -Cfg $Cfg
          if ($recSave['PreservedTerminal']) {
            $Waiter['state'] = [string]$recSave['LiveState']
            return $false
          }
        }
      } elseif ($exposed['Unreadable']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in $($Waiter['state']): candidate queue bat $($exposed['BatPath']) ($($exposed['Location'])) is unreadable ($($exposed['Error'])); preserving dispatch_intended=$([bool]$qRec['dispatch_intended'])"
        return $changed
      } elseif ($qRec.Contains('dispatch_intended') -and [bool]$qRec['dispatch_intended']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal clearing stale dispatch_intended for $($exposed['BatName']) (no matching exposed bat or receipt on disk)"
        $qRec['dispatch_intended'] = $false
        $Waiter['updated_utc'] = $nowRecIso
        $changed = $true
      }
    }
  }

  # Evaluate pre-dispatch TTL, PR closed/merged, and branch-move guards first (fail closed: Hold stops dispatch).
  # Already-dispatched jobs (queued, collecting, relaying) are protected from early retirement and collect results first.
  $guard = Test-WaiterAutoRetire -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun
  if ($guard['Retired'] -or $guard['Repinned']) {
    return $true
  }
  if ($guard['Hold']) {
    return $changed
  }

  if ($Waiter['enforce_max_rounds'] -and $Waiter['state'] -in @('waiting_checks', 'waiting_deps')) {
    try {
      $rounds = Test-ReviewRoundCap $Waiter
    } catch {
      Write-WaiterLog -Cfg $Cfg -Message "$idVal review round check unavailable (holding pending): $($_.Exception.Message)"
      return $changed
    }
    $pr = $Waiter['pr_number']
    foreach ($short in $rounds.ShortPins) {
      if ($short -in $Waiter['warned_short_pins']) { continue }
      $null = Write-WaiterEvent -Cfg $Cfg -IsDryRun:$IsDryRun `
        -Message "unpinned_verdict_warning ($idVal): Board, PR #$pr FIX FIRST at $short needs a full 40-hex head"
      $Waiter['warned_short_pins'] += $short
      $Waiter['updated_utc'] = Format-IsoUtc (Get-WaiterNowUtc $Cfg)
      $changed = $true
    }
    if ($rounds.Count -gt $rounds.Limit) {
      $reason = "PR #$pr has $($rounds.Count) distinct FIX FIRST heads (limit $($rounds.Limit)), awaiting Board decision"
      Set-WaiterTerminal -Waiter $Waiter -NewState 'escalate_max_rounds' -Reason $reason `
        -EventMessage "escalate_max_rounds ($idVal): $reason" -Cfg $Cfg -IsDryRun:$IsDryRun
      return $true
    }
  }

  $checkedDispatchedStalenessThisTick = $false
  $lastStaleCheck = $null

  # State machine: allow cascading ready transitions within one tick (bounded to 4 hops).
  for ($hop = 0; $hop -lt 4; $hop++) {
    $state = [string]$Waiter['state']
    if ($state -in $script:TerminalStates) { break }
    $now = Get-WaiterNowUtc $Cfg
    $nowIso = Format-IsoUtc $now

    if ($state -ceq 'waiting_deps') {
      $deps = $Waiter['deps']
      $depsReady = $true

      # 1. Queue-done prerequisites
      $qDirName = if ($Waiter['queue'] -is [System.Collections.IDictionary]) { [string]$Waiter['queue']['queue_dir'] } else { 'queue' }
      $qRoot = Join-Path $Cfg['PcRoot'] $qDirName
      foreach ($depBat in @($deps['queue_done'])) {
        $depDone = Join-Path (Join-Path $qRoot 'done') $depBat
        $depFail = Join-Path (Join-Path $qRoot 'failed') $depBat
        if (Test-Path -LiteralPath $depFail -PathType Leaf) {
          if (-not [bool]$deps['allow_failed_dep']) {
            Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "prerequisite queue bat failed: $depBat" `
              -EventMessage "$labelVal not run ($idVal): prerequisite $depBat ended in queue/failed" `
              -Cfg $Cfg -IsDryRun:$IsDryRun
            $changed = $true
            $depsReady = $false
            break
          }
          continue
        }
        if (-not (Test-Path -LiteralPath $depDone -PathType Leaf)) {
          $depsReady = $false
          break
        }
      }
      if ([string]$Waiter['state'] -in $script:TerminalStates -or -not $depsReady) { break }

      # 2. Event-pattern prerequisites
      if (@($deps['event_patterns']).Count -gt 0) {
        $evLines = if (Test-Path -LiteralPath $Cfg['EventsPath'] -PathType Leaf) {
          @([IO.File]::ReadAllLines($Cfg['EventsPath'], $script:Utf8NoBom))
        } else { @() }
        foreach ($ep in @($deps['event_patterns'])) {
          $pat = [string]$ep['pattern']
          $afterCount = [int]$ep['after_count']
          $matchesCount = @($evLines | Where-Object { $_ -match $pat }).Count
          if ($matchesCount -le $afterCount) {
            $depsReady = $false
            break
          }
        }
      }
      if (-not $depsReady) { break }

      # 3. C: free disk check (default >= 42 GB)
      $minFree = [double]$deps['min_free_gb']
      if ($minFree -gt 0) {
        $freeGb = Get-FreeDiskGb $Cfg
        if ($freeGb -lt $minFree) {
          if (-not [bool]$deps['low_disk_logged']) {
            $deps['low_disk_logged'] = $true
            $Waiter['updated_utc'] = $nowIso
            $changed = $true
            $null = Write-WaiterEvent -Cfg $Cfg -Message ("$labelVal holding ($idVal): C: has {0:N1} GB free (needs {1:N0})" -f $freeGb, $minFree) -IsDryRun:$IsDryRun
          }
          break
        }
      }

      # 4. Optional Godot --import overlap hold
      if ([bool]$deps['wait_godot_import'] -and (Test-GodotImportRunning)) {
        $maxMin = [int]$deps['import_hold_max_minutes']
        if ([string]::IsNullOrWhiteSpace([string]$deps['import_hold_started_utc'])) {
          $deps['import_hold_started_utc'] = $nowIso
          $Waiter['updated_utc'] = $nowIso
          $changed = $true
          Write-WaiterLog -Cfg $Cfg -Message "$idVal holding: another Godot --import is running (max $maxMin min)"
          break
        }
        $holdStart = Parse-IsoUtc ([string]$deps['import_hold_started_utc']) "$idVal.import_hold_started_utc"
        if ($now -lt $holdStart.AddMinutes($maxMin)) {
          break
        }
        Write-WaiterLog -Cfg $Cfg -Message "$idVal import overlap hold cap ($maxMin min) reached; proceeding"
      }
    }

    # Poll on entry, then again immediately before dispatch, even after a long dependency hold.
    if ($state -ceq 'waiting_checks' -or ($state -ceq 'waiting_deps' -and -not $Waiter['skip_checks'])) {
      $chk = Test-AllChecksStatus -RepoName $Waiter['repo'] -CommitSha $pin -BranchName $Waiter['branch']
      if (-not $chk['Ok']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal checks.yml poll failed (will retry): $($chk['Error'])"
        break
      }
      if (-not $Waiter['fail_on_red_checks'] -and (Update-RedCheckTimer $Waiter $chk $Cfg -IsDryRun:$IsDryRun)) {
        $changed = $true
      }
      if (-not $chk['Green']) {
        if ([bool]$Waiter['fail_on_red_checks'] -and $chk['RedConclusion']) {
          Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "All checks completed red ($($chk['RedConclusion'])) on $pin8" `
            -EventMessage "$labelVal not run ($idVal): All checks completed red ($($chk['RedConclusion'])) on $pin8" `
            -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
        }
        break
      }
      if ($state -ceq 'waiting_checks') {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal All checks green on $pin"
        $Waiter['state'] = 'waiting_deps'
        $Waiter['updated_utc'] = $nowIso
        $changed = $true
        continue
      }
    }

    if ($state -ceq 'waiting_deps') {
      if (Invoke-QueueStep -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun) {
        $changed = $true
        if ([string]$Waiter['state'] -ceq 'queued') {
          # Continue in case an adopted bat is already done/failed on the next check? Stop after queueing so watcher can claim.
          break
        }
        continue
      }
      break
    }

    if ($state -ceq 'queued' -or $state -ceq 'collecting') {
      $q = if ($Waiter.Contains('queue') -and ($Waiter['queue'] -is [System.Collections.IDictionary])) { $Waiter['queue'] } else { $null }
      if ($null -eq $q) {
        Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "$state state missing queue config" `
          -EventMessage "$labelVal FAILED ($idVal): $state state missing queue config" -Cfg $Cfg -IsDryRun:$IsDryRun
        $changed = $true
        break
      }
      $queueRoot = Join-Path $Cfg['PcRoot'] ([string]$q['queue_dir'])
      $batName = [string]$q['bat_name']

      # Check finished/claimed queue receipts FIRST before applying stale-PR/TTL handling (Artoo PR #3547).
      $batPres = Get-QueueBatPresence -QueueRoot $queueRoot -BatName $batName -WaiterId $idVal
      $isDone = [bool]$batPres['IsDone']
      $isFailed = [bool]$batPres['IsFailed']
      if ([bool]$batPres['DoneOwnedBySelf'] -and -not [bool]$batPres['FailedOwnedBySelf']) {
        $isFailed = $false
      } elseif ([bool]$batPres['FailedOwnedBySelf'] -and -not [bool]$batPres['DoneOwnedBySelf']) {
        $isDone = $false
      }
      $isLiveBatPresent = ([bool]$batPres['IsPending'] -or [bool]$batPres['IsRunning'])
      $finOwnedBySelf = (($isFailed -and [bool]$batPres['FailedOwnedBySelf']) -or ($isDone -and [bool]$batPres['DoneOwnedBySelf']))
      $liveOwnedBySelf = ([bool]$batPres['PendingOwnedBySelf'] -or [bool]$batPres['RunningOwnedBySelf'])
      $isAdoptedWaiter = ($q.Contains('adopted_existing') -and [bool]$q['adopted_existing'])

      # Issue 3517 (Codex sol #1): Never consume a pre-existing done/ or failed/ receipt while the live
      # bat is still in queue/ or queue/running/. Wait until the live bat actually finishes moving to done/ or failed/.
      if (($isDone -or $isFailed) -and $isLiveBatPresent -and ($liveOwnedBySelf -or $isAdoptedWaiter -or -not $finOwnedBySelf)) {
        $liveLocLabel = if ([bool]$batPres['IsRunning']) { 'running' } else { 'pending' }
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in ${state}: live bat $batName is still $liveLocLabel; deferring pre-existing finished receipt until live bat completes"
        $isDone = $false
        $isFailed = $false
      }

      if (-not $isDone -and -not $isFailed) {
        if ([bool]$batPres['HasUnreadable']) {
          Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in ${state}: queue bat $($batPres['UnreadablePath']) is unreadable ($($batPres['UnreadableError']))"
          break
        }
        $lastStaleCheck = Update-DispatchedWaiterStaleness -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun
        $checkedDispatchedStalenessThisTick = $true
        if ($lastStaleCheck['NewlyStale']) { $changed = $true }

        if ($batPres['IsRunning'] -or $batPres['IsPending']) {
          if (-not [string]::IsNullOrWhiteSpace([string]$Waiter['missing_bat_since_utc'])) {
            $Waiter['missing_bat_since_utc'] = ''
            $Waiter['updated_utc'] = $nowIso
            $changed = $true
          }
          if ($lastStaleCheck['IsStale'] -and $state -cne 'collecting') {
            $locLabel = if ($batPres['IsRunning']) { 'running' } else { 'queued' }
            $Waiter['state'] = 'collecting'
            $Waiter['updated_utc'] = $nowIso
            $Waiter['result']['reason'] = "collecting dispatched job results ($($lastStaleCheck['StaleDetail']); bat $batName still $locLabel; optional look skipped)"
            $null = Write-WaiterEvent -Cfg $Cfg `
              -Message "$labelVal COLLECTING ($idVal): $($lastStaleCheck['StaleDetail']) while bat $batName is $locLabel; keeping waiter active to collect exact-pin results (optional look skipped)" `
              -IsDryRun:$IsDryRun
            $changed = $true
          }
          break
        }

        # Bat is absent from queue/, running/, done/, and failed/. Track a bounded missing-bat grace window
        # so transient renames never orphan a job, while truly vanished stale entries eventually expire cleanly.
        $graceMin = [double]$Waiter['collect_missing_grace_minutes']
        if ([string]::IsNullOrWhiteSpace([string]$Waiter['missing_bat_since_utc'])) {
          $Waiter['missing_bat_since_utc'] = $nowIso
          $Waiter['updated_utc'] = $nowIso
          $changed = $true
          if ($lastStaleCheck['IsStale'] -and $state -cne 'collecting') {
            $Waiter['state'] = 'collecting'
            $Waiter['result']['reason'] = "collecting dispatched job results ($($lastStaleCheck['StaleDetail']); bat $batName absent from queue, grace ${graceMin}m)"
            $null = Write-WaiterEvent -Cfg $Cfg `
              -Message "$labelVal COLLECTING ($idVal): $($lastStaleCheck['StaleDetail']); bat $batName absent from queue, waiting ${graceMin}m grace before expiring" `
              -IsDryRun:$IsDryRun
          } else {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal bat $batName absent from queue/, running/, done/, and failed/; started ${graceMin}m grace window"
          }
          break
        }

        if ($lastStaleCheck['IsStale']) {
          if ($state -cne 'collecting') {
            $Waiter['state'] = 'collecting'
            $Waiter['updated_utc'] = $nowIso
            $Waiter['result']['reason'] = "collecting dispatched job results ($($lastStaleCheck['StaleDetail']); bat $batName absent from queue, grace ${graceMin}m)"
            $changed = $true
          }
          $missingSince = Parse-IsoUtc ([string]$Waiter['missing_bat_since_utc']) "$idVal.missing_bat_since_utc"
          if ($now -ge $missingSince.AddMinutes($graceMin)) {
            $expReason = "$($lastStaleCheck['StaleDetail']); dispatched bat $batName absent from queue for ${graceMin}m grace window"
            Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason $expReason `
              -EventMessage "$labelVal EXPIRED ($idVal): $expReason" `
              -Cfg $Cfg -IsDryRun:$IsDryRun
            $changed = $true
          }
        }
        break
      }

      $finishedBat = if ($isFailed) { [string]$batPres['FailedPath'] } else { [string]$batPres['DonePath'] }

      # Issue 3517 (Codex sol #1 / R4): Before consuming an unowned (no PC_WAITER_ID) done/ or failed/ receipt,
      # verify under waiters.json.lock that no other active or adopting waiter owns/consumed that receipt.
      if (-not $finOwnedBySelf) {
        $consReg = $null
        $consLock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
        try {
          $consReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
        } finally {
          $consLock.Dispose()
        }
        $consHold = Get-UnownedFinishedReceiptConsumerHold -QueueDirName ([string]$q['queue_dir']) -BatName $batName `
          -WaiterId $idVal -WaiterState $state -FinishedBatPath $finishedBat -RegistryWaiters @($consReg['waiters'])
        if ($consHold['Hold']) {
          Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in ${state}: $($consHold['Reason']); leaving finished receipt untouched"
          break
        }
      }

      $finBatFp = Get-FileReceiptFingerprint -Path $finishedBat
      if (-not $finBatFp['Ok']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in ${state}: finished receipt $finishedBat is unreadable ($($finBatFp['Error']))"
        break
      }

      if (-not [string]::IsNullOrWhiteSpace([string]$Waiter['missing_bat_since_utc'])) {
        $Waiter['missing_bat_since_utc'] = ''
      }
      $lastStaleCheck = Update-DispatchedWaiterStaleness -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun
      $checkedDispatchedStalenessThisTick = $true
      if ($lastStaleCheck['NewlyStale']) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal finished queue receipt detected after $($lastStaleCheck['StaleDetail']); collecting/relaying exact-pin results and skipping optional look"
      }

      $Waiter['result']['queue_failed'] = $isFailed
      $Waiter['result']['finished_queue_bat'] = $finishedBat
      $Waiter['result']['finished_queue_bat_sig'] = [string]$finBatFp['Sig']

      # Locate the out_* attempt directory bound to THIS queue job (Artoo #3: never blindly pick newest $outs[-1]).
      $jobDirFull = if (-not [string]::IsNullOrWhiteSpace([string]$q['job_dir'])) {
        Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['job_dir']) -Label 'queue.job_dir'
      } else { $Cfg['BoardDir'] }
      $bound = Resolve-BoundAttemptDir -Waiter $Waiter -Cfg $Cfg -JobDirFull $jobDirFull
      $attemptDir = if ($bound['Found']) { [string]$bound['Path'] } else { '' }
      $Waiter['result']['attempt_dir'] = $attemptDir
      if (-not $bound['Found']) {
        $bindErr = [string]$bound['Error']
        Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "${bindErr}; NOT relayed" `
          -EventMessage "$labelVal FAILED at $pin8 ($idVal): ${bindErr}; NOT relayed" `
          -Cfg $Cfg -IsDryRun:$IsDryRun
        $changed = $true
        break
      }

      # Read done.txt and gate_over.txt
      $dg = Read-AttemptDoneAndGate -AttemptDir $attemptDir
      $doneLine = [string]$dg['DoneLine']
      $gateOver = [string]$dg['GateOver']
      $Waiter['result']['done_line'] = $doneLine
      $Waiter['result']['gate_over'] = $gateOver

      # Optional head-receipt verification (matching bakes3458r2/r3)
      if ([bool]$q['verify_head_receipts']) {
        $hr = Test-WaiterHeadReceipts -Waiter $Waiter -Cfg $Cfg -AttemptDir $attemptDir -FinishedBat $finishedBat
        if (-not $hr['Ok']) {
          Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "head receipts mismatch (argOk=$($hr['ArgOk']), checkouts=$($hr['Summary'])); NOT relayed" `
            -EventMessage "$labelVal FAILED at $pin8 ($idVal): head receipts mismatch (argOk=$($hr['ArgOk']); checkouts=$($hr['Summary'])); NOT relayed" `
            -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
          break
        }
      }

      $Waiter['state'] = 'relaying'
      $Waiter['updated_utc'] = $nowIso
      $changed = $true
      continue
    }

    if ($state -ceq 'relaying') {
      if (-not $checkedDispatchedStalenessThisTick) {
        $lastStaleCheck = Update-DispatchedWaiterStaleness -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun
        $checkedDispatchedStalenessThisTick = $true
        if ($lastStaleCheck['NewlyStale']) { $changed = $true }
      }
      $savedAttemptDir = [string]$Waiter['result']['attempt_dir']
      $attemptDir = $savedAttemptDir
      $relay = $Waiter['relay']
      $q = if ($Waiter.Contains('queue') -and ($Waiter['queue'] -is [System.Collections.IDictionary])) { $Waiter['queue'] } else { $null }
      $queueFailed = $false
      $doneLine = [string]$Waiter['result']['done_line']
      $gateOver = [string]$Waiter['result']['gate_over']
      $needFiles = if ($null -ne $q) { @($q['need_files']) } else { @() }
      $failOnGateOver = ($null -ne $q -and [bool]$q['fail_on_gate_over'])
      $pcRootFull = [IO.Path]::GetFullPath($Cfg['PcRoot']).TrimEnd('\', '/')
      $pathCmp = if ($PSVersionTable.Platform -eq 'Unix') { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }

      # Issue 3517 (Codex sol #3): Never trust saved result.queue_failed when entering or resuming 'relaying'.
      # Whenever a queue bat is configured, require the actual finished queue receipt (queue/done or queue/failed)
      # on disk and derive $queueFailed directly from it.
      if ($null -ne $q -and -not [string]::IsNullOrWhiteSpace([string]$q['bat_name'])) {
        $qRootRelay = Join-Path $Cfg['PcRoot'] ([string]$q['queue_dir'])
        $batNameRelay = [string]$q['bat_name']
        $batPresRelay = Get-QueueBatPresence -QueueRoot $qRootRelay -BatName $batNameRelay -WaiterId $idVal
        $isDoneRelay = [bool]$batPresRelay['IsDone']
        $isFailedRelay = [bool]$batPresRelay['IsFailed']
        if ([bool]$batPresRelay['DoneOwnedBySelf'] -and -not [bool]$batPresRelay['FailedOwnedBySelf']) {
          $isFailedRelay = $false
        } elseif ([bool]$batPresRelay['FailedOwnedBySelf'] -and -not [bool]$batPresRelay['DoneOwnedBySelf']) {
          $isDoneRelay = $false
        }
        $isLiveRelay = ([bool]$batPresRelay['IsPending'] -or [bool]$batPresRelay['IsRunning'])
        $finOwnedBySelfRelay = (($isFailedRelay -and [bool]$batPresRelay['FailedOwnedBySelf']) -or ($isDoneRelay -and [bool]$batPresRelay['DoneOwnedBySelf']))
        $liveOwnedBySelfRelay = ([bool]$batPresRelay['PendingOwnedBySelf'] -or [bool]$batPresRelay['RunningOwnedBySelf'])
        if (($isDoneRelay -or $isFailedRelay) -and $isLiveRelay -and ($liveOwnedBySelfRelay -or ([string]::IsNullOrWhiteSpace($savedAttemptDir) -and -not $finOwnedBySelfRelay))) {
          $isDoneRelay = $false
          $isFailedRelay = $false
        }
        if (-not $isDoneRelay -and -not $isFailedRelay) {
          if ([bool]$batPresRelay['HasUnreadable']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in relaying: queue bat $($batPresRelay['UnreadablePath']) is unreadable ($($batPresRelay['UnreadableError']))"
            break
          }
          if ($isLiveRelay) {
            $locLabelRelay = if ([bool]$batPresRelay['IsRunning']) { 'running' } else { 'queued' }
            $holdStateRelay = if ([bool]$Waiter['result_collect_only'] -or -not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_reason'])) { 'collecting' } else { 'queued' }
            Write-WaiterLog -Cfg $Cfg -Message "$idVal refused premature relaying: bat $batNameRelay is still $locLabelRelay (no finished queue/done or queue/failed receipt yet); returning to $holdStateRelay"
            $Waiter['state'] = $holdStateRelay
            $Waiter['phase_claimed'] = ''
            $Waiter['phase_claimed_utc'] = ''
            $Waiter['updated_utc'] = $nowIso
            $changed = $true
            break
          }
          if (-not $IsDryRun) {
            $stillLiveQRec = Test-WaiterStillRunnable -WaiterId $idVal -Cfg $Cfg
            if (-not $stillLiveQRec['Ok']) {
              Write-WaiterLog -Cfg $Cfg -Message "$idVal missing-queue-receipt failure aborted under lock: $($stillLiveQRec['Reason'])"
              $Waiter['state'] = [string]$stillLiveQRec['LiveState']
              $changed = $false
              break
            }
          }
          $Waiter['result']['attempt_dir'] = ''
          $Waiter['result']['finished_queue_bat'] = ''
          $Waiter['result']['finished_queue_bat_sig'] = ''
          $Waiter['result']['relay_sha'] = ''
          Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' `
            -Reason "missing finished queue receipt ($($q['queue_dir'])/done/$batNameRelay or $($q['queue_dir'])/failed/$batNameRelay not found); NOT relayed" `
            -EventMessage "$labelVal FAILED at $pin8 ($idVal): missing finished queue receipt for $batNameRelay; NOT relayed" `
            -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
          break
        }
        $finishedBatRelay = if ($isFailedRelay) { [string]$batPresRelay['FailedPath'] } else { [string]$batPresRelay['DonePath'] }
        if (-not $finOwnedBySelfRelay) {
          $consRegRelay = $null
          $consLockRelay = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
          try {
            $consRegRelay = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
          } finally {
            $consLockRelay.Dispose()
          }
          $consHoldRelay = Get-UnownedFinishedReceiptConsumerHold -QueueDirName ([string]$q['queue_dir']) -BatName $batNameRelay `
            -WaiterId $idVal -WaiterState 'relaying' -FinishedBatPath $finishedBatRelay -RegistryWaiters @($consRegRelay['waiters'])
          if ($consHoldRelay['Hold']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in relaying: $($consHoldRelay['Reason']); leaving finished receipt untouched"
            break
          }
        }
        $finBatRelayFp = Get-FileReceiptFingerprint -Path $finishedBatRelay
        if (-not $finBatRelayFp['Ok']) {
          Write-WaiterLog -Cfg $Cfg -Message "$idVal holding in relaying: finished receipt $finishedBatRelay is unreadable ($($finBatRelayFp['Error']))"
          break
        }
        $queueFailed = $isFailedRelay
        $Waiter['result']['queue_failed'] = $queueFailed
        $Waiter['result']['finished_queue_bat'] = $finishedBatRelay
        $Waiter['result']['finished_queue_bat_sig'] = [string]$finBatRelayFp['Sig']
      }

      # Revalidate BOTH the bound attempt dir (containment/ownership) AND commit/head/control receipts
      # on EVERY entry into relaying, including when resuming or starting directly in 'relaying' state.
      if ($null -ne $q -or [bool]$relay['enabled']) {
        $revalidateErr = ''
        $resolvedSaved = ''
        if (-not [string]::IsNullOrWhiteSpace($savedAttemptDir)) {
          try {
            $resolvedSaved = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $savedAttemptDir -Label 'result.attempt_dir'
          } catch {
            $revalidateErr = "saved attempt_dir invalid: $($_.Exception.Message)"
          }
          if ([string]::IsNullOrWhiteSpace($revalidateErr)) {
            if ([string]::Equals($resolvedSaved, $pcRootFull, $pathCmp)) {
              $revalidateErr = "saved attempt_dir must name a subfolder inside PcRoot, not PcRoot itself: $resolvedSaved"
            } elseif (-not (Test-Path -LiteralPath $resolvedSaved -PathType Container)) {
              $revalidateErr = "saved attempt_dir does not exist: $resolvedSaved"
            }
          }
        }

        $jobDirFull = ''
        if ([string]::IsNullOrWhiteSpace($revalidateErr)) {
          if ($null -ne $q -and -not [string]::IsNullOrWhiteSpace([string]$q['job_dir'])) {
            try {
              $jobDirFull = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ([string]$q['job_dir']) -Label 'queue.job_dir'
            } catch {
              $revalidateErr = "queue.job_dir invalid: $($_.Exception.Message)"
            }
          } elseif ($null -ne $q) {
            $jobDirFull = $Cfg['BoardDir']
          } elseif (-not [string]::IsNullOrWhiteSpace($resolvedSaved)) {
            $savedParent = Split-Path -Path $resolvedSaved -Parent
            try {
              $jobDirFull = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $savedParent -Label 'attempt_parent'
            } catch {
              $revalidateErr = "attempt parent invalid: $($_.Exception.Message)"
            }
          } else {
            $revalidateErr = 'relaying waiter has no queue.job_dir or bound attempt_dir'
          }
        }

        if ([string]::IsNullOrWhiteSpace($revalidateErr)) {
          $boundCheck = Resolve-BoundAttemptDir -Waiter $Waiter -Cfg $Cfg -JobDirFull $jobDirFull
          if (-not $boundCheck['Found']) {
            $revalidateErr = [string]$boundCheck['Error']
          } else {
            $boundResolved = [IO.Path]::GetFullPath([string]$boundCheck['Path']).TrimEnd('\', '/')
            if (-not [string]::IsNullOrWhiteSpace($resolvedSaved) -and -not [string]::Equals($resolvedSaved, $boundResolved, $pathCmp)) {
              $revalidateErr = "saved attempt_dir '$resolvedSaved' does not match bound attempt '$boundResolved'"
            } else {
              $attemptDir = $boundResolved
              $Waiter['result']['attempt_dir'] = $attemptDir
            }
          }
        }

        if ([string]::IsNullOrWhiteSpace($revalidateErr)) {
          $dgRelay = Read-AttemptDoneAndGate -AttemptDir $attemptDir
          $doneLine = [string]$dgRelay['DoneLine']
          $gateOver = [string]$dgRelay['GateOver']
          $Waiter['result']['done_line'] = $doneLine
          $Waiter['result']['gate_over'] = $gateOver

          if ($null -ne $q -and [bool]$q['verify_head_receipts']) {
            $hrRelay = Test-WaiterHeadReceipts -Waiter $Waiter -Cfg $Cfg -AttemptDir $attemptDir -FinishedBat ([string]$Waiter['result']['finished_queue_bat'])
            if (-not $hrRelay['Ok']) {
              $revalidateErr = "head receipts mismatch (argOk=$($hrRelay['ArgOk']), checkouts=$($hrRelay['Summary']))"
            }
          }
        }

        if (-not [string]::IsNullOrWhiteSpace($revalidateErr)) {
          if (-not $IsDryRun) {
            $stillLiveReval = Test-WaiterStillRunnable -WaiterId $idVal -Cfg $Cfg
            if (-not $stillLiveReval['Ok']) {
              Write-WaiterLog -Cfg $Cfg -Message "$idVal relay revalidation failure aborted under lock: $($stillLiveReval['Reason'])"
              $Waiter['state'] = [string]$stillLiveReval['LiveState']
              $changed = $false
              break
            }
          }
          $Waiter['result']['attempt_dir'] = ''
          $Waiter['result']['relay_sha'] = ''
          Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "${revalidateErr}; NOT relayed" `
            -EventMessage "$labelVal FAILED at $pin8 ($idVal): ${revalidateErr}; NOT relayed" `
            -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
          break
        }
      }

      # Verify required output files directly in the current bound attempt folder BEFORE claiming, staging, or relaying
      # so a stale prior stage folder can never satisfy a missing required file (Artoo/Muse Blocking 1).
      $missing = New-Object 'System.Collections.Generic.List[string]'
      if ($needFiles.Count -gt 0) {
        foreach ($nf in $needFiles) {
          if ([string]::IsNullOrWhiteSpace($attemptDir)) {
            $missing.Add($nf)
            continue
          }
          $nfFull = ''
          try {
            $nfFull = Resolve-InsideRoot -Root $attemptDir -Candidate $nf -Label 'queue.need_files'
          } catch {
            $missing.Add($nf)
            continue
          }
          if (-not (Test-Path -LiteralPath $nfFull -PathType Leaf)) {
            $missing.Add($nf)
          }
        }
      }
      $Waiter['result']['missing_files'] = $missing.ToArray()
      $missTxt = if ($missing.Count -gt 0) { ($missing.ToArray() -join ', ') } else { 'none' }

      if ($missing.Count -gt 0) {
        if (-not $IsDryRun) {
          $stillLiveMissing = Test-WaiterStillRunnable -WaiterId $idVal -Cfg $Cfg
          if (-not $stillLiveMissing['Ok']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal missing-file failure aborted under lock: $($stillLiveMissing['Reason'])"
            $Waiter['state'] = [string]$stillLiveMissing['LiveState']
            $changed = $false
            break
          }
        }
        $Waiter['result']['relay_sha'] = ''
        Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' `
          -Reason "missing required output file(s) in current attempt ($missTxt); NOT relayed" `
          -EventMessage "$labelVal FAILED at $pin8 ($idVal): missing required file(s) ($missTxt); NOT relayed" `
          -Cfg $Cfg -IsDryRun:$IsDryRun
        $changed = $true
        break
      }

      # Pre-validate relay.stage_dir BEFORE claiming phase or creating any directory:
      # stage_dir MUST live inside PcRoot and strictly OUTSIDE $attemptDir (never equal to or nested inside it).
      $stageConfigured = ([bool]$relay['enabled'] -and -not [string]::IsNullOrWhiteSpace([string]$relay['stage_dir']))
      $stageTpl = ''
      $stageTokens = $null
      $stageRelBase = ''
      $stageRel = ''
      $stageFull = ''
      if ($stageConfigured) {
        $stageErr = ''
        $attemptLeaf = if (-not [string]::IsNullOrWhiteSpace($attemptDir)) { Split-Path -Path $attemptDir -Leaf } else { '' }
        $safeAttempt = if (-not [string]::IsNullOrWhiteSpace($attemptLeaf)) { ($attemptLeaf -replace '[^A-Za-z0-9._-]', '_') } else { '' }
        $stageTpl = [string]$relay['stage_dir']
        $stageTokens = [ordered]@{
          pin     = $pin
          pin8    = $pin8
          id      = $idVal
          label   = $labelVal
          attempt = $safeAttempt
        }
        $stageRelBase = (Expand-WaiterTokens -Template $stageTpl -Tokens $stageTokens).TrimEnd('\', '/')
        $stageRel = $stageRelBase
        if (-not $stageTpl.Contains('{attempt}')) {
          $attemptTag = if (-not [string]::IsNullOrWhiteSpace($safeAttempt)) {
            $safeAttempt
          } else {
            (Get-WaiterNowUtc $Cfg).ToString('yyyyMMdd_HHmmss') + '_' + ([Guid]::NewGuid().ToString('N').Substring(0, 8))
          }
          $stageRel = "${stageRel}_${attemptTag}"
        }
        try {
          $stageFull = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate $stageRel -Label 'relay.stage_dir'
        } catch {
          $stageErr = "relay.stage_dir invalid: $($_.Exception.Message)"
        }
        if ([string]::IsNullOrWhiteSpace($stageErr)) {
          if ([string]::Equals($stageFull, $pcRootFull, $pathCmp)) {
            $stageErr = 'relay.stage_dir must name a subfolder inside PcRoot, not PcRoot itself'
          } elseif (-not [string]::IsNullOrWhiteSpace($attemptDir) -and
                    ((Test-PathNestedOrEqual -ChildPath $stageFull -ParentPath $attemptDir) -or
                     (Test-PathNestedOrEqual -ChildPath $attemptDir -ParentPath $stageFull))) {
            $stageErr = "relay.stage_dir '$stageFull' must live outside attempt folder '$attemptDir'"
          }
        }
        if (-not [string]::IsNullOrWhiteSpace($stageErr)) {
          if (-not $IsDryRun) {
            $stillLiveStage = Test-WaiterStillRunnable -WaiterId $idVal -Cfg $Cfg
            if (-not $stillLiveStage['Ok']) {
              Write-WaiterLog -Cfg $Cfg -Message "$idVal stage_dir validation failure aborted under lock: $($stillLiveStage['Reason'])"
              $Waiter['state'] = [string]$stillLiveStage['LiveState']
              $changed = $false
              break
            }
          }
          $Waiter['result']['stage_dir_resolved'] = ''
          $Waiter['result']['relay_sha'] = ''
          Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason "${stageErr}; NOT relayed" `
            -EventMessage "$labelVal FAILED at $pin8 ($idVal): ${stageErr}; NOT relayed" `
            -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
          break
        }
      }

      # Artoo #3: Require an explicit positive PASS receipt (never accept missing done.txt via -notmatch 'FAILED').
      $hasPositivePass = ($doneLine -cmatch '\A(?:done\s+)?PASS(?:\b|$)') -and ($doneLine -cnotmatch '\bFAILED\b')
      $jobOk = (-not $queueFailed) -and
               (($null -eq $q) -or (-not [string]::IsNullOrWhiteSpace($attemptDir) -and $hasPositivePass)) -and
               ($missing.Count -eq 0) -and
               (-not ($failOnGateOver -and -not [string]::IsNullOrWhiteSpace($gateOver)))

      # If an earlier tick already relayed and verified this exact attempt (for example while holding optional look
      # on a transient GitHub PR API error), confirm the verified SHA is still live on remote instead of re-pushing.
      # Issue 3517 (Codex sol #4): On an unavailable remote lookup (Ok=false), hold in relaying and preserve the
      # verified SHA instead of falling through to re-push or clearing relay_sha.
      $alreadyRelayed = $false
      $verifiedSha = ''
      if ([bool]$relay['enabled']) {
        $prevRelSha = [string]$relay['verified_sha']
        $prevResSha = [string]$Waiter['result']['relay_sha']
        if ($prevRelSha -cmatch '\A[0-9a-f]{40}\z' -and $prevResSha -ceq $prevRelSha) {
          $remReuse = Get-RemoteBranchSha -RemoteUrl (Get-RelayRepoUrl -Cfg $Cfg -RelayObj $relay) -BranchName ([string]$relay['tag'])
          if (-not $remReuse['Ok']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal relay remote check unavailable while verifying existing SHA $prevRelSha on $($relay['tag']) (holding in relaying, preserving verified SHA): $($remReuse['Error'])"
            break
          }
          if ($remReuse['Exists'] -and $remReuse['Sha'] -ceq $prevRelSha) {
            $alreadyRelayed = $true
            $verifiedSha = $prevRelSha
          }
        }
      }

      if (-not $IsDryRun) {
        if ([bool]$relay['enabled'] -and -not $alreadyRelayed) {
          # Artoo #2 (R3): Atomically claim 'relaying' phase under waiters.json.lock before staging or external relay push,
          # then release the lock before the external call so -Cancel sees committed relay.
          $claimRelay = Claim-WaiterPhaseAtomic -WaiterId $idVal -Phase 'relaying' -Waiter $Waiter -Cfg $Cfg
          if (-not $claimRelay['Claimed']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal relay aborted under lock: $($claimRelay['Reason'])"
            $Waiter['state'] = [string]$claimRelay['LiveState']
            $changed = $false
            break
          }
        } else {
          $stillLiveRelay = Test-WaiterStillRunnable -WaiterId $idVal -Cfg $Cfg
          if (-not $stillLiveRelay['Ok']) {
            Write-WaiterLog -Cfg $Cfg -Message "$idVal completion aborted under lock: $($stillLiveRelay['Reason'])"
            $Waiter['state'] = [string]$stillLiveRelay['LiveState']
            $changed = $false
            break
          }
        }
      }

      # Optional staging folder copy into a fresh attempt-specific folder (never reuse or overlay a prior stage folder).
      $relaySrc = $attemptDir
      if ($stageConfigured -and -not $alreadyRelayed) {
        # Never reuse or overlay an existing stage folder: leave any prior stage folder untouched and allocate a fresh sibling.
        $suffixAttempt = 0
        while (Test-Path -LiteralPath $stageFull) {
          $suffixAttempt++
          if ($suffixAttempt -gt 8) {
            throw "Could not allocate a fresh unused stage directory from '$stageRel'"
          }
          $uniq = (Get-WaiterNowUtc $Cfg).ToString('yyyyMMdd_HHmmss') + '_' + ([Guid]::NewGuid().ToString('N').Substring(0, 8))
          $stageFull = Resolve-InsideRoot -Root $Cfg['PcRoot'] -Candidate ("${stageRel}_${uniq}") -Label 'relay.stage_dir'
        }
        if (-not [string]::IsNullOrWhiteSpace($attemptDir) -and
            ((Test-PathNestedOrEqual -ChildPath $stageFull -ParentPath $attemptDir) -or
             (Test-PathNestedOrEqual -ChildPath $attemptDir -ParentPath $stageFull))) {
          throw "Allocated stage directory '$stageFull' must live outside attempt folder '$attemptDir'"
        }
        $Waiter['result']['stage_dir_resolved'] = $stageFull
        $relaySrc = $stageFull
        if (-not $IsDryRun) {
          $null = [IO.Directory]::CreateDirectory($stageFull)
          if (-not [string]::IsNullOrWhiteSpace($attemptDir) -and (Test-Path -LiteralPath $attemptDir -PathType Container)) {
            $attemptNorm = [IO.Path]::GetFullPath($attemptDir).TrimEnd('\', '/')
            $stageBaseLeaf = [IO.Path]::GetFileName($stageRelBase.Replace('/', [IO.Path]::DirectorySeparatorChar))
            $stageResolvedLeaf = [IO.Path]::GetFileName($stageFull)
            $stageTplLeafPrefix = ''
            if ($stageTpl.Contains('{attempt}')) {
              $tplLeaf = [IO.Path]::GetFileName($stageTpl.Replace('/', [IO.Path]::DirectorySeparatorChar))
              $idxAt = $tplLeaf.IndexOf('{attempt}')
              if ($idxAt -gt 0) {
                $stageTplLeafPrefix = (Expand-WaiterTokens -Template $tplLeaf.Substring(0, $idxAt) -Tokens $stageTokens).TrimEnd('_', '-', '.')
              }
            }
            $allowedExt = @('.md', '.jsonl', '.txt', '.json', '.png', '.jpg', '.csv', '.log')
            $allFiles = [System.IO.Directory]::EnumerateFiles($attemptNorm, '*', [System.IO.SearchOption]::AllDirectories)
            foreach ($fPath in $allFiles) {
              $relPath = $fPath.Substring($attemptNorm.Length + 1)
              $relParts = @($relPath -split '[\\/]')
              $skipNested = $false
              if ($relParts.Count -gt 1) {
                for ($pi = 0; $pi -lt ($relParts.Count - 1); $pi++) {
                  $seg = $relParts[$pi]
                  if ($seg -imatch '\A(?:godot|repo|\.godot|relay[_-]?stage.*|stage(?:[._-].*)?)\z') {
                    $skipNested = $true
                    break
                  }
                  if (-not [string]::IsNullOrWhiteSpace($stageBaseLeaf) -and $stageBaseLeaf.Length -ge 3 -and
                      $stageBaseLeaf -inotmatch '\Aout(?:_|\z)' -and
                      ($seg -ieq $stageBaseLeaf -or
                       $seg.StartsWith($stageBaseLeaf + '_', [StringComparison]::OrdinalIgnoreCase) -or
                       $seg.StartsWith($stageBaseLeaf + '-', [StringComparison]::OrdinalIgnoreCase))) {
                    $skipNested = $true
                    break
                  }
                  if (-not [string]::IsNullOrWhiteSpace($stageResolvedLeaf) -and $seg -ieq $stageResolvedLeaf) {
                    $skipNested = $true
                    break
                  }
                  if (-not [string]::IsNullOrWhiteSpace($stageTplLeafPrefix) -and $stageTplLeafPrefix.Length -ge 3 -and
                      $stageTplLeafPrefix -inotmatch '\Aout(?:_|\z)' -and
                      ($seg -ieq $stageTplLeafPrefix -or
                       $seg.StartsWith($stageTplLeafPrefix + '_', [StringComparison]::OrdinalIgnoreCase) -or
                       $seg.StartsWith($stageTplLeafPrefix + '-', [StringComparison]::OrdinalIgnoreCase))) {
                    $skipNested = $true
                    break
                  }
                }
              }
              if ($skipNested) { continue }
              $ext = [System.IO.Path]::GetExtension($fPath)
              if ([string]::IsNullOrWhiteSpace($ext) -or $ext.ToLowerInvariant() -notin $allowedExt) { continue }
              $fInfo = New-Object System.IO.FileInfo($fPath)
              if ($fInfo.Length -ge 20MB) { continue }
              $dst = Join-Path $stageFull $relPath
              $dstParent = Split-Path -Path $dst -Parent
              if (-not (Test-Path -LiteralPath $dstParent -PathType Container)) {
                $null = [IO.Directory]::CreateDirectory($dstParent)
              }
              Copy-Item -LiteralPath $fPath -Destination $dst -ErrorAction Stop
            }
          }
          $readmeLines = @(
            "$labelVal ($idVal) at $pin",
            "Job output: $(if ($attemptDir) { $attemptDir } else { 'none' })",
            "queue_failed: $queueFailed; done: $doneLine; gate_over: $(if ($gateOver) { $gateOver } else { 'none' })"
          )
          [IO.File]::WriteAllText((Join-Path $stageFull 'README_pc.md'), (($readmeLines -join "`r`n") + "`r`n"), $script:Utf8NoBom)

          # Confirm every required file was actually copied into the fresh attempt stage before relaying.
          if ($needFiles.Count -gt 0) {
            $missingStaged = New-Object 'System.Collections.Generic.List[string]'
            foreach ($nf in $needFiles) {
              $nfStaged = Resolve-InsideRoot -Root $stageFull -Candidate $nf -Label 'staged_need_files'
              if (-not (Test-Path -LiteralPath $nfStaged -PathType Leaf)) {
                $missingStaged.Add($nf)
              }
            }
            if ($missingStaged.Count -gt 0) {
              $missStagedTxt = ($missingStaged.ToArray() -join ', ')
              $Waiter['result']['missing_files'] = $missingStaged.ToArray()
              $Waiter['result']['relay_sha'] = ''
              $Waiter['phase_claimed'] = ''
              $Waiter['phase_claimed_utc'] = ''
              Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' `
                -Reason "required output file(s) not staged from current attempt ($missStagedTxt); NOT relayed" `
                -EventMessage "$labelVal FAILED at $pin8 ($idVal): required file(s) not staged ($missStagedTxt); NOT relayed" `
                -Cfg $Cfg -IsDryRun:$IsDryRun
              $changed = $true
              break
            }
          }
        }
      }

      if ([bool]$relay['enabled']) {
        if (-not $alreadyRelayed) {
          if ([string]::IsNullOrWhiteSpace($relaySrc) -or (-not $IsDryRun -and -not (Test-Path -LiteralPath $relaySrc -PathType Container))) {
            Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason 'no output folder to relay' `
              -EventMessage "$labelVal FAILED at $pin8 ($idVal): no output folder to relay" -Cfg $Cfg -IsDryRun:$IsDryRun
            $changed = $true
            break
          }
          $relVer = Invoke-RelayAndVerify -Waiter $Waiter -Cfg $Cfg -RelaySrc $relaySrc -IsDryRun:$IsDryRun
          if ($relVer['DryRun']) { break }
          if (-not $relVer['Verified']) {
            $Waiter['result']['relay_sha'] = ''
            Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason $relVer['Detail'] `
              -EventMessage "$labelVal FAILED at $pin8 ($idVal): relay $($relay['tag']) unverified ($($relVer['Detail']))" `
              -Cfg $Cfg -IsDryRun:$IsDryRun
            $changed = $true
            break
          }
          $verifiedSha = [string]$relVer['Sha']
          $relay['verified_sha'] = $verifiedSha
          $Waiter['result']['relay_sha'] = $verifiedSha
        }
        $tag = [string]$relay['tag']
        if ($jobOk) {
          $evMsg = "$labelVal PASS at $pin8 ($idVal): relayed to $($Cfg['RelayRepo']) $tag at $verifiedSha"
        } else {
          $evMsg = "$labelVal FAILED at $pin8 ($idVal): queue_failed=$queueFailed done=$doneLine missing=$missTxt; relayed to $($Cfg['RelayRepo']) $tag at $verifiedSha"
        }
      } else {
        if ($jobOk) {
          $evMsg = "$labelVal PASS at $pin8 ($idVal): completed (no relay configured)"
        } else {
          $evMsg = "$labelVal FAILED at $pin8 ($idVal): queue_failed=$queueFailed done=$doneLine missing=$missTxt"
        }
      }

      # Clear relay phase claim now that staging/push has completed before either look preflight or terminal save.
      $Waiter['phase_claimed'] = ''
      $Waiter['phase_claimed_utc'] = ''

      # Optional Neon look follow-up (ALWAYS skipped for stale/closed/merged/TTL-expired work while preserving exact-pin relay)
      $look = $Waiter['look']
      $wantsLook = ([bool]$look['enabled'] -and ($jobOk -or -not [bool]$look['pass_only']))
      if ($wantsLook -and -not [bool]$Waiter['skip_look'] -and [bool]$relay['enabled'] -and -not $alreadyRelayed) {
        $postRelayStale = Update-DispatchedWaiterStaleness -Waiter $Waiter -Cfg $Cfg -IsDryRun:$IsDryRun
        $lastStaleCheck = $postRelayStale
        if ($postRelayStale['NewlyStale']) { $changed = $true }
      }
      if ($wantsLook) {
        if ([bool]$Waiter['skip_look']) {
          $skipDetail = if (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_detail'])) {
            [string]$Waiter['stale_detail']
          } elseif (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_reason'])) {
            [string]$Waiter['stale_reason']
          } else {
            'result_collect_only'
          }
          $Waiter['result']['look_skipped'] = $true
          $Waiter['result']['look_skip_reason'] = $skipDetail
          $evMsg = "$evMsg (optional look skipped: $skipDetail)"
        } elseif ($null -ne $lastStaleCheck -and [bool]$lastStaleCheck['PrCheckFailed']) {
          if (-not [bool]$Waiter['result']['relay_event_logged']) {
            $null = Write-WaiterEvent -Cfg $Cfg -Message $evMsg -IsDryRun:$IsDryRun
            $Waiter['result']['relay_event_logged'] = $true
          }
          Write-WaiterLog -Cfg $Cfg -Message "$idVal PR #$($Waiter['pr_number']) status unknown before optional look; holding in relaying (exact-pin relay preserved) until PR check recovers"
          $Waiter['updated_utc'] = $nowIso
          $changed = $true
          break
        } else {
          if (-not [bool]$Waiter['result']['relay_event_logged']) {
            $null = Write-WaiterEvent -Cfg $Cfg -Message $evMsg -IsDryRun:$IsDryRun
            $Waiter['result']['relay_event_logged'] = $true
          }
          if (-not $IsDryRun -and [bool]$relay['enabled'] -and -not $alreadyRelayed) {
            $relaySave = Save-WaiterUpdateAtomic -UpdatedWaiter $Waiter -ExpectedPrevState 'relaying' -Cfg $Cfg
            if ($relaySave['PreservedTerminal']) {
              Write-WaiterLog -Cfg $Cfg -Message "$idVal became $($relaySave['LiveState']) during committed relay; skipping Neon look launch"
              $Waiter['state'] = [string]$relaySave['LiveState']
              $changed = $false
              break
            }
            if ([bool]$relaySave['SkipLook']) {
              $skipDetail = if (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_detail'])) {
                [string]$Waiter['stale_detail']
              } elseif (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_reason'])) {
                [string]$Waiter['stale_reason']
              } else {
                'cancelled'
              }
              Write-WaiterLog -Cfg $Cfg -Message "$idVal marked skip_look ($skipDetail) during committed relay; skipping Neon look launch"
              $Waiter['result']['look_skipped'] = $true
              $Waiter['result']['look_skip_reason'] = $skipDetail
              $finalStateSkip = if ($jobOk) { 'done' } else { 'failed' }
              $finalReasonSkip = if ($jobOk) {
                "completed and verified (relay=$($Waiter['result']['relay_sha']); optional look skipped: $skipDetail)"
              } else {
                "job failed (queue_failed=$queueFailed, done=$doneLine, missing=$missTxt; optional look skipped: $skipDetail)"
              }
              Set-WaiterTerminal -Waiter $Waiter -NewState $finalStateSkip -Reason $finalReasonSkip `
                -EventMessage "$labelVal $(if ($jobOk) { 'DONE' } else { 'FAILED' }) ($idVal): committed relay preserved at $verifiedSha; optional look skipped ($skipDetail)" `
                -Cfg $Cfg -IsDryRun:$IsDryRun
              $changed = $true
              break
            }
          }
          if (Start-NeonLook -Waiter $Waiter -Cfg $Cfg -JobOk:$jobOk -IsDryRun:$IsDryRun) {
            $changed = $true
          }
          break
        }
      }

      $finalState = if ($jobOk) { 'done' } else { 'failed' }
      $staleNote = ''
      if ([bool]$Waiter['result']['look_skipped']) {
        $staleNote = "; optional look skipped: $($Waiter['result']['look_skip_reason'])"
      } elseif (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_detail'])) {
        $staleNote = "; collected after $($Waiter['stale_detail'])"
      } elseif (-not [string]::IsNullOrWhiteSpace([string]$Waiter['stale_reason'])) {
        $staleNote = "; collected after $($Waiter['stale_reason'])"
      }
      $finalReason = if ($jobOk) {
        "completed and verified (relay=$($Waiter['result']['relay_sha'])$staleNote)"
      } else {
        "job failed (queue_failed=$queueFailed, done=$doneLine, missing=$missTxt$staleNote)"
      }
      Set-WaiterTerminal -Waiter $Waiter -NewState $finalState -Reason $finalReason -EventMessage $evMsg -Cfg $Cfg -IsDryRun:$IsDryRun
      $changed = $true
      break
    }

    if ($state -ceq 'looking') {
      $look = $Waiter['look']
      $tid = [string]$look['thread_id']
      if ([string]::IsNullOrWhiteSpace($tid)) {
        Set-WaiterTerminal -Waiter $Waiter -NewState 'failed' -Reason 'looking state missing thread_id' `
          -EventMessage "NEON LOOK FAILED ($idVal): missing thread_id" -Cfg $Cfg -IsDryRun:$IsDryRun
        $changed = $true
        break
      }
      if (-not [string]::IsNullOrWhiteSpace([string]$look['started_utc'])) {
        $lookStart = Parse-IsoUtc ([string]$look['started_utc']) "$idVal.look.started_utc"
        $lookTtl = [double]$look['look_ttl_hours']
        if ($now -ge $lookStart.AddHours($lookTtl)) {
          Set-WaiterTerminal -Waiter $Waiter -NewState 'expired' -Reason "Neon look TTL (${lookTtl}h) exceeded for thread $tid" `
            -EventMessage "NEON LOOK EXPIRED ($idVal): thread $tid exceeded ${lookTtl}h TTL" -Cfg $Cfg -IsDryRun:$IsDryRun
          $changed = $true
          break
        }
      }
      $t3Repo = if (-not [string]::IsNullOrWhiteSpace([string]$look['t3_repo'])) { [string]$look['t3_repo'] } else { Join-Path $Cfg['PcRoot'] 't3_neon' }
      $t3Cmd = if (-not [string]::IsNullOrWhiteSpace([string]$look['t3_cmd'])) {
        [string]$look['t3_cmd']
      } elseif ($env:PC_RUNNER_TEST -eq '1' -and -not [string]::IsNullOrWhiteSpace($env:PC_WAITER_T3_CMD)) {
        $env:PC_WAITER_T3_CMD
      } else {
        Join-Path (Join-Path (Join-Path $env:USERPROFILE '.t3') 'bin') 't3.cmd'
      }
      $showOut = Invoke-InLocation -Path $t3Repo -ScriptBlock {
        return (Invoke-ExternalCmd -Exe $t3Cmd -CmdArgs @('thread', 'show', $tid, '--json'))
      }
      if ($showOut['ExitCode'] -ne 0) {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal t3 thread show failed (will retry): $($showOut['Combined'].Trim())"
        break
      }
      try {
        $tj = ConvertFrom-JsonStrict -Text $showOut['Stdout'] -Context "t3 thread show $tid"
      } catch {
        Write-WaiterLog -Cfg $Cfg -Message "$idVal t3 thread show bad JSON (will retry): $($_.Exception.Message)"
        break
      }
      $threadObj = if ($tj.Contains('thread') -and ($tj['thread'] -is [System.Collections.IDictionary])) { $tj['thread'] } else { $tj }
      $stt = if ($threadObj.Contains('status')) { [string]$threadObj['status'] } else { '' }
      $act = if ($threadObj.Contains('activeRunId') -and $null -ne $threadObj['activeRunId']) { [string]$threadObj['activeRunId'] } else { '' }
      if ($stt -match '^(completed|failed|error|cancelled|stopped|interrupted)$' -and [string]::IsNullOrWhiteSpace($act)) {
        $lookBranch = [string]$look['branch']
        $rem = Get-RemoteBranchSha -RemoteUrl (Get-RepoUrl -Cfg $Cfg -RepoName ([string]$Waiter['repo'])) -BranchName $lookBranch
        $lSha = if ($rem['Ok'] -and $rem['Exists'] -and $rem['Sha'] -cmatch '\A[0-9a-f]{40}\z') { $rem['Sha'] } else { 'none' }
        $look['look_branch_sha'] = $lSha
        $finalState = if ($stt -ceq 'completed') { 'done' } else { 'failed' }
        Set-WaiterTerminal -Waiter $Waiter -NewState $finalState -Reason "Neon look $stt (branch sha $lSha)" `
          -EventMessage "NEON LOOK ended ($idVal): $lookBranch, thread $tid, status $stt, branch sha $lSha" `
          -Cfg $Cfg -IsDryRun:$IsDryRun
        $changed = $true
      }
      break
    }

    break
  }

  return $changed
}

function Save-WaiterUpdateAtomic {
  param(
    [Parameter(Mandatory)][System.Collections.IDictionary]$UpdatedWaiter,
    [Parameter(Mandatory)][string]$ExpectedPrevState,
    [Parameter(Mandatory)][System.Collections.IDictionary]$Cfg
  )
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $freshReg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
    $list = New-Object 'System.Collections.Generic.List[object]'
    $merged = $false
    $preservedTerminal = $false
    $liveState = [string]$UpdatedWaiter['state']
    foreach ($cur in @($freshReg['waiters'])) {
      if ([string]$cur['id'] -ceq [string]$UpdatedWaiter['id']) {
        # Preserve any concurrent terminal transition (e.g. operator -Cancel) made while stepping outside the lock,
        # while retaining receipts from an already-committed external relay or look start for auditability.
        if ([string]$cur['state'] -in $script:TerminalStates -and $ExpectedPrevState -notin $script:TerminalStates) {
          if (($UpdatedWaiter['result'] -is [System.Collections.IDictionary]) -and
              ($cur['result'] -is [System.Collections.IDictionary]) -and
              -not [string]::IsNullOrWhiteSpace([string]$UpdatedWaiter['result']['relay_sha']) -and
              [string]::IsNullOrWhiteSpace([string]$cur['result']['relay_sha'])) {
            $cur['result']['relay_sha'] = [string]$UpdatedWaiter['result']['relay_sha']
            if ($cur['relay'] -is [System.Collections.IDictionary]) {
              $cur['relay']['verified_sha'] = [string]$UpdatedWaiter['result']['relay_sha']
            }
          }
          if (($UpdatedWaiter['look'] -is [System.Collections.IDictionary]) -and
              ($cur['look'] -is [System.Collections.IDictionary]) -and
              -not [string]::IsNullOrWhiteSpace([string]$UpdatedWaiter['look']['thread_id']) -and
              [string]::IsNullOrWhiteSpace([string]$cur['look']['thread_id'])) {
            $cur['look']['thread_id'] = [string]$UpdatedWaiter['look']['thread_id']
            $cur['look']['started_utc'] = [string]$UpdatedWaiter['look']['started_utc']
          }
          $cur['phase_claimed'] = ''
          $cur['phase_claimed_utc'] = ''
          $preservedTerminal = $true
          $liveState = [string]$cur['state']
          $list.Add($cur)
          $merged = $true
          continue
        }
        # Preserve concurrent non-terminal collect-only / operator-cancel flags written while stepping outside the lock.
        $curStaleReason = if ($cur.Contains('stale_reason')) { [string]$cur['stale_reason'] } else { '' }
        $curStaleDetail = if ($cur.Contains('stale_detail')) { [string]$cur['stale_detail'] } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($curStaleReason) -and
            ([string]::IsNullOrWhiteSpace([string]$UpdatedWaiter['stale_reason']) -or $curStaleReason -ceq 'cancelled')) {
          $UpdatedWaiter['stale_reason'] = $curStaleReason
          $UpdatedWaiter['stale_detail'] = $curStaleDetail
          if ($cur.Contains('stale_utc') -and -not [string]::IsNullOrWhiteSpace([string]$cur['stale_utc'])) {
            $UpdatedWaiter['stale_utc'] = [string]$cur['stale_utc']
          }
          $UpdatedWaiter['result_collect_only'] = $true
          $UpdatedWaiter['skip_look'] = $true
          if ([string]$UpdatedWaiter['state'] -ceq 'queued' -and [string]$cur['state'] -ceq 'collecting') {
            $UpdatedWaiter['state'] = 'collecting'
            $liveState = 'collecting'
          }
        } elseif ($cur.Contains('skip_look') -and [bool]$cur['skip_look']) {
          $UpdatedWaiter['skip_look'] = $true
        }
        if ($cur.Contains('result') -and ($cur['result'] -is [System.Collections.IDictionary]) -and
            $cur['result'].Contains('cancel_during_phase') -and -not [string]::IsNullOrWhiteSpace([string]$cur['result']['cancel_during_phase']) -and
            $UpdatedWaiter.Contains('result') -and ($UpdatedWaiter['result'] -is [System.Collections.IDictionary]) -and
            [string]::IsNullOrWhiteSpace([string]$UpdatedWaiter['result']['cancel_during_phase'])) {
          $UpdatedWaiter['result']['cancel_during_phase'] = [string]$cur['result']['cancel_during_phase']
        }
        $list.Add($UpdatedWaiter)
        $merged = $true
      } else {
        $list.Add($cur)
      }
    }
    if ($merged) {
      $freshReg['waiters'] = $list.ToArray()
      Write-WaiterRegistryAtomic -Path $Cfg['RegistryPath'] -Registry $freshReg -Cfg $Cfg
    }
    $effectiveSkipLook = ($UpdatedWaiter.Contains('skip_look') -and [bool]$UpdatedWaiter['skip_look'])
    return [ordered]@{ Saved = $merged; PreservedTerminal = $preservedTerminal; LiveState = $liveState; SkipLook = $effectiveSkipLook }
  } finally {
    $lock.Dispose()
  }
}

function Step-WaiterRegistry {
  param(
    [System.Collections.IDictionary]$Cfg = $null,
    [switch]$IsDryRun
  )
  if ($null -eq $Cfg) { $Cfg = Get-WaiterConfig }

  # Artoo #4: Hold the shared registry lock ONLY for the short read snapshot, never across slow external commands.
  $lock = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
  try {
    $reg = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
  } finally {
    $lock.Dispose()
  }

  $anyChanged = $false
  $waiterErrors = New-Object 'System.Collections.Generic.List[string]'
  foreach ($w in @($reg['waiters'])) {
    if ([string]$w['state'] -in $script:TerminalStates) { continue }
    $prevState = [string]$w['state']
    $moved = $false
    try {
      $moved = Step-SingleWaiter -Waiter $w -Cfg $Cfg -IsDryRun:$IsDryRun
    } catch {
      $msg = "waiter '$($w['id'])' step error: $($_.Exception.Message)"
      $waiterErrors.Add($msg)
      Write-WaiterLog -Cfg $Cfg -Message "ERROR $msg"
      if (-not $IsDryRun -and $w.Contains('phase_claimed') -and -not [string]::IsNullOrWhiteSpace([string]$w['phase_claimed'])) {
        $w['phase_claimed'] = ''
        $w['phase_claimed_utc'] = ''
        try { $null = Save-WaiterUpdateAtomic -UpdatedWaiter $w -ExpectedPrevState $prevState -Cfg $Cfg } catch { }
      }
    }
    if ($moved) {
      $anyChanged = $true
      if (-not $IsDryRun) {
        # Acquire lock briefly to merge and atomically persist this waiter's state transition.
        $null = Save-WaiterUpdateAtomic -UpdatedWaiter $w -ExpectedPrevState $prevState -Cfg $Cfg
      }
    }
  }

  # Read fresh counts under a short lock (reflects concurrent -Add/-Cancel too).
  $finalTotal = @($reg['waiters']).Count
  $finalActive = 0
  if ($IsDryRun) {
    foreach ($w in @($reg['waiters'])) {
      if ([string]$w['state'] -notin $script:TerminalStates) { $finalActive++ }
    }
  } else {
    $lock2 = Open-ExclusiveLock -LockPath ($Cfg['RegistryPath'] + '.lock')
    try {
      $latest = Read-WaiterRegistry -Path $Cfg['RegistryPath'] -Cfg $Cfg
      $finalTotal = @($latest['waiters']).Count
      foreach ($lw in @($latest['waiters'])) {
        if ([string]$lw['state'] -notin $script:TerminalStates) { $finalActive++ }
      }
    } finally {
      $lock2.Dispose()
    }
  }

  return [ordered]@{
    Total   = $finalTotal
    Active  = $finalActive
    Changed = $anyChanged
    Errors  = $waiterErrors.ToArray()
  }
}

function Invoke-WaiterLoop {
  param(
    [System.Collections.IDictionary]$Cfg = $null,
    [switch]$RunOnce,
    [switch]$IsDryRun,
    [int]$SleepSeconds = 30,
    [int]$TickLimit = 0,
    [switch]$StopWhenEmpty
  )
  if ($null -eq $Cfg) { $Cfg = Get-WaiterConfig }
  # Artoo #2: Live -Once and daemon loop share the same dispatcher lock so a manual -Once cannot race the daemon.
  $daemonLock = $null
  if (-not $IsDryRun) {
    $daemonLock = Open-ExclusiveLock -LockPath (Join-Path $Cfg['BoardDir'] 'waiter_loop.daemon.lock') -TimeoutSeconds 2
  }
  $stopFile = Join-Path $Cfg['BoardDir'] 'waiter_loop.stop'
  $ticks = 0
  $lastSummary = $null
  try {
    if ($RunOnce) {
      return (Step-WaiterRegistry -Cfg $Cfg -IsDryRun:$IsDryRun)
    }
    Write-WaiterLog -Cfg $Cfg -Message "daemon started (pid=$PID, poll=${SleepSeconds}s, dryRun=$IsDryRun)"
    while ($true) {
      if (Test-Path -LiteralPath $stopFile -PathType Leaf) {
        Write-WaiterLog -Cfg $Cfg -Message "daemon stop requested ($stopFile); exiting cleanly"
        break
      }
      $lastSummary = Step-WaiterRegistry -Cfg $Cfg -IsDryRun:$IsDryRun
      $ticks++
      if ($TickLimit -gt 0 -and $ticks -ge $TickLimit) { break }
      if ($StopWhenEmpty -and $lastSummary['Active'] -eq 0) {
        Write-WaiterLog -Cfg $Cfg -Message 'all waiters terminal; exiting (-ExitWhenEmpty)'
        break
      }
      Start-Sleep -Seconds $SleepSeconds
    }
    return $lastSummary
  } finally {
    if ($null -ne $daemonLock) { $daemonLock.Dispose() }
  }
}

function Build-SpecFromCliArgs {
  if (-not [string]::IsNullOrWhiteSpace($SpecFile)) {
    if (-not (Test-Path -LiteralPath $SpecFile -PathType Leaf)) {
      throw "SpecFile not found: $SpecFile"
    }
    $raw = [IO.File]::ReadAllText($SpecFile, $script:Utf8NoBom)
    $spec = ConvertFrom-JsonStrict -Text $raw -Context $SpecFile
    if (-not ($spec -is [System.Collections.IDictionary])) { throw "SpecFile must contain a JSON object: $SpecFile" }
    return $spec
  }
  if (-not [string]::IsNullOrWhiteSpace($SpecJson)) {
    $spec = ConvertFrom-JsonStrict -Text $SpecJson -Context '-SpecJson'
    if (-not ($spec -is [System.Collections.IDictionary])) { throw '-SpecJson must contain a JSON object' }
    return $spec
  }
  $spec = [ordered]@{
    id                 = $Id
    label              = $Label
    repo               = $Repo
    branch             = $Branch
    pin                = $Pin
    control_pin        = $ControlPin
    pr_number          = if ($PrNumber -gt 0) { $PrNumber } else { $null }
    skip_checks        = [bool]$SkipChecks
    fail_on_red_checks = [bool]$FailOnRedChecks
    ttl_hours          = $TtlHours
    deps               = [ordered]@{
      min_free_gb = $MinFreeGb
    }
  }
  if (-not [string]::IsNullOrWhiteSpace($QueueBatName)) {
    $spec['queue'] = [ordered]@{
      queue_dir            = $QueueDir
      bat_name             = $QueueBatName
      queue_header         = $QueueHeader
      comment              = $QueueComment
      job_dir              = $JobDir
      bat_source           = if (-not [string]::IsNullOrWhiteSpace($BatSource)) { $BatSource } else { 'direct' }
      bat_repo_path        = $BatRepoPath
      bat_local_path       = $BatLocalPath
      bat_dest_name        = $BatDestName
      bat_args             = $BatArgs
      require_bat_match    = $RequireBatMatch
      verify_head_receipts = [bool]$VerifyHeadReceipts
      fail_on_gate_over    = [bool]$FailOnGateOver
    }
  }
  if (-not [string]::IsNullOrWhiteSpace($RelayTag)) {
    $spec['relay'] = [ordered]@{
      enabled   = $true
      tag       = $RelayTag
      mode      = $RelayMode
      stage_dir = $StageDir
    }
  }
  return $spec
}

# Main CLI entrypoint (skipped when dot-sourced with -Library).
if (-not $Library) {
  try {
    # Parse optional GNU-style --add / --list / --cancel / --once / --dry-run flags from ExtraArgs.
    if ($ExtraArgs -and $ExtraArgs.Count -gt 0) {
      for ($ei = 0; $ei -lt $ExtraArgs.Count; $ei++) {
        $tok = [string]$ExtraArgs[$ei]
        switch ($tok) {
          '--add' { $Add = $true }
          '--list' { $List = $true }
          '--once' { $Once = $true }
          '--dry-run' { $DryRun = $true }
          '--json' { $Json = $true }
          '--exit-when-empty' { $ExitWhenEmpty = $true }
          '--replace' { $Replace = $true }
          '--cancel' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--cancel requires a waiter id' }
            $Cancel = [string]$ExtraArgs[++$ei]
          }
          '--spec-file' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--spec-file requires a path' }
            $SpecFile = [string]$ExtraArgs[++$ei]
          }
          '--spec-json' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--spec-json requires JSON text' }
            $SpecJson = [string]$ExtraArgs[++$ei]
          }
          '--pc-root' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--pc-root requires a path' }
            $PcRoot = [string]$ExtraArgs[++$ei]
          }
          '--registry' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--registry requires a path' }
            $RegistryPath = [string]$ExtraArgs[++$ei]
          }
          '--events' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--events requires a path' }
            $EventsPath = [string]$ExtraArgs[++$ei]
          }
          '--log' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--log requires a path' }
            $LogPath = [string]$ExtraArgs[++$ei]
          }
          '--now-utc' {
            if ($ei + 1 -ge $ExtraArgs.Count) { throw '--now-utc requires an ISO UTC timestamp' }
            $NowUtc = [string]$ExtraArgs[++$ei]
          }
          default {
            throw "Unknown argument: $tok"
          }
        }
      }
    }

    $cfg = Get-WaiterConfig
    $modeCount = 0
    if ($Add) { $modeCount++ }
    if ($List) { $modeCount++ }
    if (-not [string]::IsNullOrWhiteSpace($Cancel)) { $modeCount++ }
    if ($Once) { $modeCount++ }
    if ($modeCount -gt 1) {
      throw 'Specify at most one of -Add, -List, -Cancel, or -Once'
    }

    if ($Add) {
      $spec = Build-SpecFromCliArgs
      $added = Add-Waiter -Spec $spec -Cfg $cfg -ReplaceTerminal:$Replace -IsDryRun:$DryRun
      if ($Json) {
        Write-Output ($added | ConvertTo-Json -Depth 12)
      } else {
        Write-Output "ADDED $($added['id']) state=$($added['state']) ttl=$($added['ttl_hours'])h"
      }
      exit 0
    }

    if ($List) {
      $items = Get-Waiters -Cfg $cfg
      if ($Json) {
        Write-Output (([ordered]@{ version = 1; waiters = @($items) }) | ConvertTo-Json -Depth 12)
      } else {
        if (@($items).Count -eq 0) {
          Write-Output 'No waiters registered.'
        } else {
          foreach ($w in @($items)) {
            $pinShort = if ($w.Contains('pin') -and ([string]$w['pin']).Length -ge 8) { ([string]$w['pin']).Substring(0, 8) } else { '-' }
            $prTxt = if ($w.Contains('pr_number') -and $null -ne $w['pr_number']) { "#$($w['pr_number'])" } else { '-' }
            $staleTxt = if ($w.Contains('stale_reason') -and -not [string]::IsNullOrWhiteSpace([string]$w['stale_reason'])) { "`tstale=$($w['stale_reason'])" } else { '' }
            $rsn = if ($w.Contains('result') -and ($w['result'] -is [System.Collections.IDictionary]) -and -not [string]::IsNullOrWhiteSpace([string]$w['result']['reason'])) { " | $($w['result']['reason'])" } else { '' }
            Write-Output "$($w['id'])`t$($w['state'])`tpin=$pinShort`tpr=$prTxt`tcreated=$($w['created_utc'])$staleTxt$rsn"
          }
        }
      }
      exit 0
    }

    if (-not [string]::IsNullOrWhiteSpace($Cancel)) {
      $cancelled = Cancel-Waiter -WaiterId $Cancel -Cfg $cfg -IsDryRun:$DryRun
      if ($Json) {
        Write-Output ($cancelled | ConvertTo-Json -Depth 12)
      } else {
        $committedPhase = if ($cancelled.Contains('result') -and ($cancelled['result'] -is [System.Collections.IDictionary]) -and $cancelled['result'].Contains('cancel_during_phase')) {
          [string]$cancelled['result']['cancel_during_phase']
        } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($committedPhase)) {
          Write-Output "CANCELLED $($cancelled['id']) state=$($cancelled['state']) phase_committed=$committedPhase (phase '$committedPhase' already committed to start; in-flight external action was not aborted)"
        } elseif ([string]$cancelled['state'] -in @('collecting', 'relaying')) {
          Write-Output "CANCELLED $($cancelled['id']) state=$($cancelled['state']) (collecting deferred-relay results; optional look skipped)"
        } else {
          Write-Output "CANCELLED $($cancelled['id']) state=$($cancelled['state'])"
        }
      }
      exit 0
    }

    $summary = Invoke-WaiterLoop -Cfg $cfg -RunOnce:$Once -IsDryRun:$DryRun -SleepSeconds $PollSeconds -TickLimit $MaxTicks -StopWhenEmpty:$ExitWhenEmpty
    if ($Json) {
      Write-Output ($summary | ConvertTo-Json -Depth 6)
    } else {
      Write-Output "TICK total=$($summary['Total']) active=$($summary['Active']) changed=$($summary['Changed']) errors=$(@($summary['Errors']).Count)"
    }
    exit 0
  } catch {
    # Emit an unwrapped single-line error directly to stderr so Windows PS 5.1 and Linux pwsh 7
    # (ConciseView 80-col headless pipes) never split or truncate CLI rejection messages.
    $errMsg = if ($_.ErrorDetails -and -not [string]::IsNullOrWhiteSpace($_.ErrorDetails.Message)) {
      [string]$_.ErrorDetails.Message
    } elseif ($_.Exception -and -not [string]::IsNullOrWhiteSpace($_.Exception.Message)) {
      [string]$_.Exception.Message
    } else {
      [string]$_
    }
    $errLoc = if ($_.InvocationInfo -and $_.InvocationInfo.ScriptLineNumber -gt 0) {
      " (line $($_.InvocationInfo.ScriptLineNumber))"
    } else { '' }
    $errLine = ("ERROR: $errMsg$errLoc" -replace "`r`n", '\r\n' -replace "`r", '\r' -replace "`n", '\n' -replace '[\u0085\u2028\u2029]', ' ')
    [Console]::Error.WriteLine($errLine)
    [Console]::Error.Flush()
    exit 1
  }
}
