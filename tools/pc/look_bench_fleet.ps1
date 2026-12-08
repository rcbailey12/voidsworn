# Stage the installed fleet for the one-pin off-slot bench. Only the standard single-ship hook can write into this view.
param([Parameter(Mandatory)][string]$Project, [Parameter(Mandatory)][string]$Fleet, [string]$Overlay = $env:LB_FLEET_CODE)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'shared_godot_import.ps1')
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library

Assert-SharedImportScratch $Project $env:TEMP
if ($Overlay -and $Overlay -cnotmatch '\A[A-Za-z0-9_-]+\z') { throw 'unexpected overlay ship code' }
$root = Join-Path $env:USERPROFILE 'Downloads/voidsworn_test'
$installed = Assert-PayloadPath $root 'build/godot'
if ([IO.Path]::GetFullPath($Fleet).TrimEnd('\','/') -ine $installed) { throw 'only the installed fleet can use shared staging' }
$pool = Get-SharedImportRoot $root
$null = [IO.Directory]::CreateDirectory($pool)
$lock = Open-PayloadLock $pool 7200
$installLock = $null
try {
  $lockFile = Assert-PayloadPath $installed '.stage7.lock'
  if ([IO.File]::Exists($lockFile)) {
    $installLock = [IO.File]::Open($lockFile, 'Open', 'ReadWrite', 'ReadWrite')
    $installLock.Lock(0, 1)
  }
  $manifests = @('gen/manifest.json', 'assets/ships/manifest.json')
  $key = Get-SharedFleetIdentity $installed
  if (-not $key) { throw 'no published Godot fleet manifests' }
  $cache = Assert-PayloadPath $pool "fleet-$key"
  $ready = Assert-PayloadPath $cache 'ready.txt'
  if (-not [IO.File]::Exists($ready)) {
    $inputs = @(foreach ($sub in 'gen','assets/ships') { Get-SharedGodotFiles (Assert-PayloadPath $installed $sub) -All })
    $bytes = [long](($inputs | Measure-Object Length -Sum).Sum)
    $floor = (Get-PcDiskSettings (Join-Path $root 'work217/runner_settings.txt')).Floor * 1GB
    if ((Read-PcFreeBytes ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($cache)))) -le ($floor + $bytes)) {
      throw "shared fleet needs $bytes bytes above the PC disk floor"
    }
    $stage = Assert-PayloadPath $pool ('fleet-stage-' + [guid]::NewGuid().ToString('N'))
    foreach ($file in $inputs) {
      $rel = $file.FullName.Substring($installed.Length + 1)
      $length = $file.Length
      $time = $file.LastWriteTimeUtc
      $copy = Assert-PayloadPath $stage $rel
      $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $copy))
      [IO.File]::Copy($file.FullName, $copy)
      [IO.File]::SetLastWriteTimeUtc($copy, $time)
      $file.Refresh()
      if ($file.Length -ne $length -or $file.LastWriteTimeUtc -ne $time -or ([IO.FileInfo]::new($copy)).Length -ne $length) {
        throw "fleet changed while staging $rel"
      }
      Set-PayloadReadOnly $copy
    }
    if ((Get-SharedFleetIdentity $installed) -cne $key) { throw 'installed fleet changed during staging' }
    [IO.File]::WriteAllText((Join-Path $stage 'ready.txt'), $key)
    [IO.Directory]::Move($stage, $cache)
  }
  if ([IO.File]::ReadAllText($ready) -cne $key) { throw 'invalid shared fleet receipt' }
  [IO.File]::SetLastWriteTimeUtc($ready, [DateTime]::UtcNow)
  $linked = 0L; $private = 0L
  foreach ($sub in 'gen','assets/ships') {
    foreach ($file in (Get-SharedGodotFiles (Assert-PayloadPath $cache $sub) -All)) {
      $rel = $file.FullName.Substring($cache.Length + 1).Replace('\','/')
      if ($Overlay -and $rel.StartsWith("assets/ships/$Overlay/", [StringComparison]::OrdinalIgnoreCase)) { continue }
      $dest = Assert-PayloadPath $Project $rel
      if (-not $Overlay -and [IO.File]::Exists($dest)) { continue }
      $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dest))
      $mutable = $file.Extension -in '.import', '.uid' -or $rel -in $manifests -or ($Overlay -and
        $rel -in "gen/ships/$Overlay.scn", "gen/damage/${Overlay}_damage.scn", "gen/wreck/${Overlay}_wreck.scn")
      # Do not overwrite a shared inode, even when replacing a tracked destination.
      $temp = "$dest.fleet-$([guid]::NewGuid().ToString('N'))"
      try {
        if ($mutable) { [IO.File]::Copy($file.FullName, $temp); $private += $file.Length }
        else { $null = New-Item -ItemType HardLink -Path $temp -Target $file.FullName; $linked += $file.Length }
        Initialize-SlotPayloadNative
        [VoidswornSlotPayload]::Replace($temp, $dest)
      } finally { [IO.File]::Delete($temp) }
    }
  }
  Write-Output "shared Godot fleet $key`: $linked linked bytes, $private private bytes"
} finally {
  if ($installLock) { $installLock.Dispose() }
  $lock.Dispose()
}
