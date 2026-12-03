param([ValidateSet('save','restore')][string]$Action, [string]$Repo, [string]$Out, [string]$Pin)
$ErrorActionPreference = 'Stop'
$repoDir = Get-Item -LiteralPath $Repo -Force
$outDir = Get-Item -LiteralPath $Out -Force
function Assert-PlainPath($item) {
  for ($part = $item; $part; $part = $part.Parent) {
    if ($part.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $($part.FullName)" }
  }
}
Assert-PlainPath $repoDir
Assert-PlainPath $outDir
$facts = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '../../../../tools/pc/facts.json') | ConvertFrom-Json
if ($repoDir.Name -ne 'repo' -or $repoDir.Parent.Name -notin @($facts.gpu.warmSlots) -or
    $repoDir.Parent.Parent.Name -ne 'slots' -or $outDir.Parent.FullName -ne $repoDir.Parent.Parent.Parent.FullName -or
    $outDir.Name -notmatch '^r509_[0-9]+_[0-9]+_[0-9]+$') { throw 'not a contrast pilot GPU slot and output folder' }
$head = & git -C $Repo rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $Pin) { throw 'contrast checkout changed; no files restored' }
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
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'contrast overlay requires an untracked godot/gen folder' }
  New-Item -ItemType Directory -Path $backup | Out-Null
  Copy-Item -LiteralPath $manifest.FullName -Destination (Join-Path $backup 'manifest.json')
  if (Test-Path -LiteralPath $gen) {
    Assert-PlainPath (Get-Item -LiteralPath $gen -Force)
    [IO.Directory]::Move($gen, $oldGen)
  }
  [IO.File]::WriteAllText($marker, $Pin)
  return
}
if (-not (Test-Path -LiteralPath $backup)) { return }
Assert-PlainPath (Get-Item -LiteralPath $backup -Force)
if ((Test-Path -LiteralPath $marker) -and [IO.File]::ReadAllText($marker) -eq $Pin) {
  if (Test-Path -LiteralPath $gen) {
    $projectGen = Get-Item -LiteralPath $gen -Force
    Assert-PlainPath $projectGen
    # The old folder was moved away before the job populated this temporary overlay.
    if (Get-ChildItem -LiteralPath $projectGen.FullName -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
      throw 'contrast preview overlay contains a link and was kept'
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
