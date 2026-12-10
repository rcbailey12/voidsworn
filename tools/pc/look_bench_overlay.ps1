# Overlay the pinned bench tool without rewriting matching files or changing a borrowed checkout's sources.
param([ValidateSet('stage','restore')][string]$Action, [string]$Tool, [string]$Repo, [string]$Backup)
$ErrorActionPreference = 'Stop'
$project = [IO.Path]::GetFullPath((Join-Path $Repo 'godot'))
if (-not [IO.File]::Exists((Join-Path $project 'project.godot'))) { throw 'no pinned Godot project' }
function Assert-Plain($path) {
  for ($p = $path; $p; $p = [IO.Path]::GetDirectoryName($p)) {
    $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "linked bench path: $p" }
  }
}
Assert-Plain $project
Assert-Plain $Backup
$paths = @('tools/picture_provenance.gd','bench/look_bench.gd','bench/look_bench.tscn','bench/capture_hulls.gd')
$paths += @(Get-ChildItem -LiteralPath (Join-Path $Tool 'godot/bench') -Filter 'look_moments*.json' -File -ErrorAction SilentlyContinue |
  ForEach-Object { 'bench/' + $_.Name })
$lease = $env:LB_LEASE
if ($lease) {
  $head = Join-Path $PSScriptRoot 'jobs/opus_job_head.ps1'
  & $head slotwrite $lease begin bench-overlay -Paths @($paths | ForEach-Object { "godot/$_" })
}
try {
  foreach ($relative in $paths) {
    $from = Join-Path (Join-Path $Tool 'godot') $relative
    $target = Join-Path $project $relative
    $saved = Join-Path $Backup $relative
    $absent = "$saved.absent"
    Assert-Plain $from
    Assert-Plain $target
    Assert-Plain $saved
    Assert-Plain $absent
    if ($Action -eq 'restore') {
      if (([IO.File]::Exists($saved) -or [IO.File]::Exists($absent)) -and [IO.File]::Exists($target) -and
          (-not [IO.File]::Exists($from) -or (Get-FileHash -LiteralPath $from).Hash -cne (Get-FileHash -LiteralPath $target).Hash)) {
        throw "bench overlay changed after staging, kept both the checkout and backup: $target"
      }
      if ([IO.File]::Exists($saved)) {
        [IO.File]::Delete($target)
        [IO.File]::Move($saved, $target)
      } elseif ([IO.File]::Exists($absent)) {
        [IO.File]::Delete($target)
        [IO.File]::Delete($absent)
      }
      continue
    }
    if (-not [IO.File]::Exists($from)) { continue }
    if ([IO.File]::Exists($saved) -or [IO.File]::Exists($absent)) { throw "unfinished bench overlay: $target" }
    $exists = [IO.File]::Exists($target)
    if ($exists -and (Get-FileHash -LiteralPath $from).Hash -ceq (Get-FileHash -LiteralPath $target).Hash) { continue }
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($saved))
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    if ($exists) { [IO.File]::Move($target, $saved) }
    else { [IO.File]::WriteAllText($absent, '') }
    [IO.File]::Copy($from, $target)
  }
} finally {
  if ($lease) { & $head slotwrite $lease end bench-overlay }
}
