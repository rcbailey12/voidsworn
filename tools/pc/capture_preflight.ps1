param(
  [string]$Godot,
  [switch]$Video,
  [switch]$Gpu,
  [string]$Project,
  [string]$Shared,
  [string]$Pack,
  [string]$Probe,
  [string]$Tmo = (Join-Path $PSScriptRoot 'tmo.bat'),
  [switch]$Library
)

function Find-WinGetFfmpeg {
  if ($env:LOCALAPPDATA) {
    $winget = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Gyan.FFmpeg_*\*\bin\ffmpeg.exe'
    $path = Get-Item -Path $winget -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } |
      Sort-Object FullName -Descending | Select-Object -First 1
    if ($path) { return $path.FullName }
  }
}

function Find-CaptureFfmpeg($pc) {
  foreach ($exe in @($env:FFMPEG, $env:FFMPEG_EXE, (Join-Path $pc 'ffmpeg\bin\ffmpeg.exe'))) {
    if ($exe -and [IO.File]::Exists($exe)) { return [IO.Path]::GetFullPath($exe) }
  }
  $path = Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($path) { return $path.Source }
  Find-WinGetFfmpeg
}

function Get-CaptureGodotPin($pc) {
  if ($env:GODOT_EXE) { return $env:GODOT_EXE }
  $file = Join-Path $pc 'godot_path.txt'
  if ([IO.File]::Exists($file)) {
    $first = Get-Content -LiteralPath $file -TotalCount 1
    if ($first -and $first.Trim()) { return $first.Trim() }
  }
  return (Join-Path $pc 'godot\Godot_v4.7.2-stable_win64_console.exe')
}

function Invoke-CapturePreflight {
  param([string]$Godot, [switch]$Video, [switch]$Gpu, [string]$Project, [string]$Shared,
    [string]$Pack, [string]$Probe, [string]$Tmo = (Join-Path $PSScriptRoot 'tmo.bat'))
  $pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
  if ($Gpu) {
    $go = Join-Path $pc 'gpu_go.txt'
    try { $line = Get-Content -LiteralPath $go -TotalCount 1 -ErrorAction Stop } catch { $line = '' }
    if (-not $line -or $line.Trim() -notmatch '^GPU cleared(?:\s*:.*)?$') {
      throw "GPU is not cleared; wait for the Board to clear $go"
    }
  }
  $disk = & (Join-Path $PSScriptRoot 'runner_common.ps1') capture-space '' (Join-Path $pc 'work217\runner_settings.txt') 'C:\'
  if ($LASTEXITCODE) { throw ($disk -join ' ') }
  if (-not $Godot -and ($Gpu -or $Project -or $Pack)) { $Godot = Get-CaptureGodotPin $pc }
  if ($Godot -and -not [IO.File]::Exists($Godot)) { throw "missing Godot at $Godot; restore the pinned executable" }
  if ($Pack -and -not [IO.File]::Exists($Pack)) { throw "missing installed game pack at $Pack; export the game again" }
  $ffmpeg = if ($Video) { Find-CaptureFfmpeg $pc }
  if ($Video -and -not $ffmpeg) { throw 'missing ffmpeg; put it on PATH or install Gyan.FFmpeg with winget' }

  if ($Project -or $Pack) {
    if (-not [IO.File]::Exists($Probe)) { throw 'missing the hull checker; refresh the capture tools from main' }
    $Probe = [IO.Path]::GetFullPath($Probe)
    $Godot = [IO.Path]::GetFullPath($Godot)
    $target = if ($Pack) { $Pack } else { $Project }
    if (-not $Shared) { $Shared = Join-Path $pc 'build\godot' }
    $probeArgs = if ($Pack) { @('pack', [IO.Path]::GetFullPath($Pack)) } else {
      $Project = [IO.Path]::GetFullPath($Project)
      $Shared = [IO.Path]::GetFullPath($Shared)
      # LB_MOMENTS overrides LB_ARGS. The bench parses options after -- with the last value winning.
      $opts = @{}
      foreach ($m in [regex]::Matches([string]$env:LB_ARGS, '--([\w-]+)(?:\s+(?:"([^"]*)"|((?!--)\S+)))?')) {
        $opts[$m.Groups[1].Value] = $m.Groups[2].Value + $m.Groups[3].Value
      }
      $rows = if ($env:LB_MOMENTS) { $env:LB_MOMENTS } elseif ($opts['moments']) { $opts['moments'] } else { 'res://bench/look_moments.json' }
      if ($rows.StartsWith('res://')) { $rows = Join-Path $Project $rows.Substring(6) }
      $part = if ($env:LB_MOMENTS) { 'moments' } elseif ($opts['part']) { $opts['part'] } else { 'all' }
      @('bench', $Project, $Shared, [IO.Path]::GetFullPath($rows), $part, [string]$opts['only'])
    }
    $scratch = Join-Path $env:TEMP ('capture-preflight-' + [guid]::NewGuid().ToString('N'))
    $null = [IO.Directory]::CreateDirectory($scratch)
    [IO.File]::WriteAllText((Join-Path $scratch 'project.godot'), 'config_version=5')
    $oldProfile = $env:PC_REAL_PROFILE
    $oldMode = $env:PC_GPU_MODE
    try {
      $env:PC_REAL_PROFILE = ''
      $env:PC_GPU_MODE = 'none'
      # Keep the engine output private. A failed need always emits one line at the caller.
      $log = Join-Path $scratch 'probe.txt'
      $oldPreference = $ErrorActionPreference
      $ErrorActionPreference = 'Continue'
      try { & $Tmo 17 $Godot --headless --path $scratch --script $Probe -- @probeArgs *> $log; $code = $LASTEXITCODE }
      finally { $ErrorActionPreference = $oldPreference }
      $result = Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Where-Object { $_ -like 'CAPTURE_PREFLIGHT *' } |
        Select-Object -Last 1
      if ($result -and $result -ne 'CAPTURE_PREFLIGHT OK') { throw $result.Substring(18) }
      if ($code -or -not $result) { throw "could not check the hulls in $target; check $log and retry" }
    } finally {
      $env:PC_REAL_PROFILE = $oldProfile
      $env:PC_GPU_MODE = $oldMode
    }
  }
  [pscustomobject]@{ Godot = $Godot; Ffmpeg = $ffmpeg }
}

if (-not $Library) {
  $ErrorActionPreference = 'Stop'
  try { $null = Invoke-CapturePreflight @PSBoundParameters }
  catch { [Console]::WriteLine('Capture stopped: ' + ($_.Exception.Message -replace '[\r\n]+', ' ')); exit 2 }
}
