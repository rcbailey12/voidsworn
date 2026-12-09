# Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8), copied from job1423r8\overlay1423r8.ps1 (same steps): move a leased GPU slot's own ship cache aside so the
# look bench draws Ryan's installed cache (a copy of build\godot\gen, then the new exports on top), and put the slot back afterwards.
#   overlay3374.ps1 save|restore <slot repo> <bench folder under job3374> <full pin>
# It never reads or writes build\godot; the caller copies from there.
param([ValidateSet('save','restore')][string]$Action, [string]$Repo, [string]$Out, [string]$Pin)
$ErrorActionPreference = 'Stop'
$vt = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$repoDir = Get-Item -LiteralPath $Repo -Force
$outDir = Get-Item -LiteralPath $Out -Force
function Assert-PlainPath($item) {
  for ($part = $item; $part; $part = $part.Parent) {
    if ($part.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $($part.FullName)" }
  }
}
Assert-PlainPath $repoDir
Assert-PlainPath $outDir
$tlv = (Get-Content -LiteralPath (Join-Path $vt 'tools_live\current.txt') -TotalCount 1).Trim()
$facts = Get-Content -Raw -LiteralPath (Join-Path $vt "tools_live\$tlv\pc\facts.json") | ConvertFrom-Json
$jobRoot = [IO.Path]::GetFullPath((Join-Path $vt 'job3374')).TrimEnd('\')
if ($repoDir.Name -ne 'repo' -or $repoDir.Parent.Name -notin @($facts.gpu.warmSlots) -or
    $repoDir.Parent.Parent.Name -ne 'slots' -or
    -not $outDir.FullName.StartsWith($jobRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw 'not a warm GPU slot repo and a job3374 bench folder'
}
$head = & git -C $Repo rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $Pin) { throw 'slot checkout changed; no files restored' }
$game = Get-Item -LiteralPath (Join-Path $repoDir.FullName 'godot') -Force
Assert-PlainPath $game
$gen = Join-Path $game.FullName 'gen'
$manifest = Get-Item -LiteralPath (Join-Path $game.FullName 'assets/ships/manifest.json') -Force
Assert-PlainPath $manifest.Directory
if ($manifest.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'linked ship manifest' }
$backup = Join-Path $outDir.FullName 'slot_restore'
$oldGen = Join-Path $backup 'gen'
$marker = Join-Path $backup 'overlay_started.txt'
if ($Action -eq 'save') {
  $tracked = & git -C $Repo ls-files -- godot/gen
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'the overlay requires an untracked godot/gen folder' }
  New-Item -ItemType Directory -Path $backup | Out-Null
  Copy-Item -LiteralPath $manifest.FullName -Destination (Join-Path $backup 'manifest.json')
  if (Test-Path -LiteralPath $gen) {
    Assert-PlainPath (Get-Item -LiteralPath $gen -Force)
    [IO.Directory]::Move($gen, $oldGen)
  }
  [IO.File]::WriteAllText($marker, $Pin)
  Write-Output "overlay saved: slot gen moved to $oldGen"
  return
}
if (-not (Test-Path -LiteralPath $backup)) { Write-Output 'overlay restore: nothing saved'; return }
Assert-PlainPath (Get-Item -LiteralPath $backup -Force)
if ((Test-Path -LiteralPath $marker) -and [IO.File]::ReadAllText($marker) -eq $Pin) {
  if (Test-Path -LiteralPath $gen) {
    $projectGen = Get-Item -LiteralPath $gen -Force
    Assert-PlainPath $projectGen
    # The slot's own folder was moved away before the job filled this temporary one.
    if (Get-ChildItem -LiteralPath $projectGen.FullName -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
      throw 'the overlay gen contains a link and was kept'
    }
    Remove-Item -LiteralPath $projectGen.FullName -Force -Recurse
  }
  Copy-Item -LiteralPath (Join-Path $backup 'manifest.json') -Destination $manifest.FullName -Force
  & git -C $Repo restore --source=HEAD --worktree -- ':(glob)godot/**/*.import'
  if ($LASTEXITCODE -ne 0) { throw 'could not restore tracked Godot import sidecars' }
  [IO.File]::Delete($marker)
}
if (Test-Path -LiteralPath $oldGen) {
  Assert-PlainPath (Get-Item -LiteralPath $oldGen -Force)
  [IO.Directory]::Move($oldGen, $gen)
}
Write-Output 'overlay restored: slot gen and ship manifest are the slot''s own again'

