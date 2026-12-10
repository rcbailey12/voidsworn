# Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8), copied from job1423r8\overlay1423r8.ps1 (same steps): move a leased GPU slot's own ship cache aside so the
# look bench draws Ryan's installed cache (a copy of build\godot\gen, then the new exports on top), and put the slot back afterwards.
#   overlay3374.ps1 save|restore|quarantine <slot repo> <bench folder under job3374> <full pin> [reason]
# It never reads or writes build\godot; the caller copies from there.
# Issue 3532: restore moves the saved ship cache back before manifest/sidecar restoration (idempotent via gen_restored.txt, failing closed on any
# error), and quarantine writes a durable hold.txt on the exact owned warm GPU slot before exit so no later claimant can inherit a failed restore.
param(
  [ValidateSet('save','restore','quarantine')][string]$Action,
  [string]$Repo,
  [string]$Out,
  [string]$Pin,
  [string]$Reason = ''
)
$ErrorActionPreference = 'Stop'
$vt = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$vtFull = [IO.Path]::GetFullPath($vt).TrimEnd('\')
$slotsRoot = [IO.Path]::GetFullPath((Join-Path $vtFull 'slots')).TrimEnd('\')
$jobRoot = [IO.Path]::GetFullPath((Join-Path $vtFull 'job3374')).TrimEnd('\')

function Assert-PlainPath($item) {
  $part = $item
  while ($part) {
    if ($part.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked path: $($part.FullName)" }
    if ($part -is [IO.FileInfo]) { $part = $part.Directory } else { $part = $part.Parent }
  }
}

$outDir = Get-Item -LiteralPath $Out -Force
if (-not ($outDir -is [IO.DirectoryInfo])) { throw 'bench folder is not a directory' }
Assert-PlainPath $outDir
if (-not $outDir.FullName.StartsWith($jobRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
  throw 'not a warm GPU slot repo and a job3374 bench folder'
}
$tlv = (Get-Content -LiteralPath (Join-Path $vtFull 'tools_live\current.txt') -TotalCount 1).Trim()
$facts = Get-Content -Raw -LiteralPath (Join-Path $vtFull "tools_live\$tlv\pc\facts.json") | ConvertFrom-Json
$warmSlots = @($facts.gpu.warmSlots)

if ($Action -eq 'quarantine') {
  $attemptPath = [IO.Path]::GetFullPath($outDir.FullName).TrimEnd('\', '/')
  $slotReceipt = Join-Path $outDir.FullName 'slot.txt'
  $receiptItem = Get-Item -LiteralPath $slotReceipt -Force -ErrorAction SilentlyContinue
  if (-not $receiptItem -or -not ($receiptItem -is [IO.FileInfo])) {
    throw "cannot quarantine warm slot: missing $slotReceipt"
  }
  Assert-PlainPath $receiptItem
  $parts = [IO.File]::ReadAllText($slotReceipt).Trim().Split('|')
  if ($parts.Count -ne 2 -or $parts[1] -cnotmatch '\A[0-9a-f]{32}\z' -or -not [IO.Path]::IsPathRooted($parts[0])) {
    throw "cannot quarantine warm slot: unreadable $slotReceipt"
  }
  $slotDirPath = [IO.Path]::GetFullPath($parts[0]).TrimEnd('\')
  $token = $parts[1]
  $slotDir = Get-Item -LiteralPath $slotDirPath -Force
  if (-not ($slotDir -is [IO.DirectoryInfo])) { throw "warm slot is not a directory: $slotDirPath" }
  Assert-PlainPath $slotDir
  if ($slotDir.Name -cnotin $warmSlots -or
      -not $slotDir.Parent.FullName.TrimEnd('\').Equals($slotsRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw "not a warm GPU slot folder: $slotDirPath"
  }
  if ($Repo) {
    $expectedRepo = [IO.Path]::GetFullPath((Join-Path $slotDir.FullName 'repo')).TrimEnd('\')
    $givenRepo = [IO.Path]::GetFullPath($Repo).TrimEnd('\')
    if (-not $givenRepo.Equals($expectedRepo, [StringComparison]::OrdinalIgnoreCase)) {
      throw "slot repo mismatch: $givenRepo does not match owned slot $expectedRepo"
    }
  }
  $ownerPath = Join-Path $slotDir.FullName 'owner.txt'
  function Assert-OwnedSlot {
    $ownerItem = Get-Item -LiteralPath $ownerPath -Force -ErrorAction SilentlyContinue
    if (-not $ownerItem -or -not ($ownerItem -is [IO.FileInfo])) {
      throw "cannot quarantine warm slot: missing $ownerPath"
    }
    Assert-PlainPath $ownerItem
    $ownerText = [IO.File]::ReadAllText($ownerPath)
    $attemptOk = $ownerText -imatch ('(?m)^attempt ' + [regex]::Escape($attemptPath) + '\r?$')
    $tokenOk = $ownerText -cmatch ('(?m)^token ' + [regex]::Escape($token) + '\r?$')
    $unreleased = $ownerText -notmatch '(?m)^released\b'
    if (-not ($attemptOk -and $tokenOk -and $unreleased)) {
      throw "refused to quarantine $($slotDir.Name): owner.txt no longer matches this active attempt and token"
    }
  }
  Assert-OwnedSlot

  $resetPath = Join-Path $slotDir.FullName '.slot-reset'
  $resetItem = Get-Item -LiteralPath $resetPath -Force -ErrorAction SilentlyContinue
  if ($resetItem) {
    Assert-PlainPath $resetItem
    if (-not ($resetItem -is [IO.FileInfo])) { throw 'slot reset lock is not a plain file' }
  }
  $resetLock = $null
  $deadline = [DateTime]::UtcNow.AddSeconds(30)
  while (-not $resetLock) {
    try { $resetLock = [IO.File]::Open($resetPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      if ([DateTime]::UtcNow -ge $deadline) { throw "slot reset lock stayed busy for 30s on $($slotDir.Name)" }
      Start-Sleep -Milliseconds 250
    }
  }
  try {
    Assert-OwnedSlot
    $holdPath = Join-Path $slotDir.FullName 'hold.txt'
    $cleanReason = if ($Reason) { ($Reason -replace '[\r\n]+', ' ').Trim() } else { 'restore failed' }
    if (-not $cleanReason) { $cleanReason = 'restore failed' }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $holdItem = Get-Item -LiteralPath $holdPath -Force -ErrorAction SilentlyContinue
    if ($holdItem) {
      Assert-PlainPath $holdItem
      if (-not ($holdItem -is [IO.FileInfo])) { throw "slot hold marker is not a plain file: $holdPath" }
      $appendText = "`r`nQUARANTINE: bench3374r1 restore failed: $cleanReason (attempt $attemptPath token $token)`r`nThe Board removes this file once it has looked.`r`n"
      [IO.File]::AppendAllText($holdPath, $appendText, $utf8NoBom)
      Write-Output "slot quarantined (existing hold updated): $holdPath"
    } else {
      $lines = @(
        "bench3374r1 restore failed: $cleanReason",
        "attempt: $attemptPath",
        "slot: $($slotDir.Name)",
        "token: $token",
        "pin: $Pin",
        "backup: $(Join-Path $outDir.FullName 'slot_restore')",
        "at: $([DateTime]::UtcNow.ToString('o'))",
        'The Board removes this file once it has looked.'
      )
      $bytes = $utf8NoBom.GetBytes(($lines -join "`r`n") + "`r`n")
      $stream = [IO.File]::Open($holdPath, 'CreateNew', 'Write', 'Read')
      try {
        $stream.Write($bytes, 0, $bytes.Length)
      } finally {
        $stream.Dispose()
      }
      Write-Output "slot quarantined: $holdPath"
    }
  } finally {
    if ($resetLock) { $resetLock.Dispose() }
  }
  return
}

$repoDir = Get-Item -LiteralPath $Repo -Force
if (-not ($repoDir -is [IO.DirectoryInfo])) { throw 'slot repo is not a directory' }
Assert-PlainPath $repoDir
if ($repoDir.Name -ne 'repo' -or $repoDir.Parent.Name -cnotin $warmSlots -or
    -not $repoDir.Parent.Parent.FullName.TrimEnd('\').Equals($slotsRoot, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'not a warm GPU slot repo and a job3374 bench folder'
}
$head = & git -C $Repo rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -ne $Pin) { throw 'slot checkout changed; no files restored' }
$game = Get-Item -LiteralPath (Join-Path $repoDir.FullName 'godot') -Force
Assert-PlainPath $game
$gen = Join-Path $game.FullName 'gen'
$manifestPath = Join-Path $game.FullName 'assets\ships\manifest.json'
$manifestDir = Get-Item -LiteralPath (Split-Path -Parent $manifestPath) -Force
Assert-PlainPath $manifestDir
$manifestItem = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
if ($manifestItem) {
  if ($manifestItem.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'linked ship manifest' }
  if (-not ($manifestItem -is [IO.FileInfo])) { throw 'ship manifest path is not a plain file' }
}
$backup = Join-Path $outDir.FullName 'slot_restore'
$oldGen = Join-Path $backup 'gen'
$marker = Join-Path $backup 'overlay_started.txt'
$genRestoredMarker = Join-Path $backup 'gen_restored.txt'
if ($Action -eq 'save') {
  if (-not $manifestItem) { throw 'missing ship manifest to save' }
  $tracked = & git -C $Repo ls-files -- godot/gen
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'the overlay requires an untracked godot/gen folder' }
  New-Item -ItemType Directory -Path $backup | Out-Null
  Copy-Item -LiteralPath $manifestItem.FullName -Destination (Join-Path $backup 'manifest.json')
  if (Test-Path -LiteralPath $gen) {
    Assert-PlainPath (Get-Item -LiteralPath $gen -Force)
    [IO.Directory]::Move($gen, $oldGen)
  }
  [IO.File]::WriteAllText($marker, $Pin)
  Write-Output "overlay saved: slot gen moved to $oldGen"
  return
}
$backupDir = Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
if (-not $backupDir) { Write-Output 'overlay restore: nothing saved'; return }
Assert-PlainPath $backupDir
if (-not ($backupDir -is [IO.DirectoryInfo])) { throw 'slot_restore backup is not a folder' }
$restoreErrors = @()
$markerItem = Get-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue
$markerMatches = $false
if ($markerItem) {
  Assert-PlainPath $markerItem
  if (-not ($markerItem -is [IO.FileInfo])) { throw 'overlay marker is not a plain file' }
  $markerPin = [IO.File]::ReadAllText($marker).Trim()
  if ($markerPin -cne $Pin) { throw 'overlay marker pin does not match; slot restore refused' }
  $markerMatches = $true
}
$genAlreadyRestored = $false
$genRestoredItem = Get-Item -LiteralPath $genRestoredMarker -Force -ErrorAction SilentlyContinue
if ($genRestoredItem) {
  Assert-PlainPath $genRestoredItem
  if (-not ($genRestoredItem -is [IO.FileInfo])) { throw 'gen restored marker is not a plain file' }
  if ([IO.File]::ReadAllText($genRestoredMarker).Trim() -cne $Pin) {
    throw 'gen restored marker pin does not match; slot restore refused'
  }
  $genAlreadyRestored = $true
}
if ($markerMatches -and -not $genAlreadyRestored) {
  $projectGen = Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue
  if ($projectGen) {
    Assert-PlainPath $projectGen
    # The slot's own folder was moved away before the job filled this temporary one.
    if (Get-ChildItem -LiteralPath $projectGen.FullName -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
      throw 'the overlay gen contains a link and was kept'
    }
    Remove-Item -LiteralPath $projectGen.FullName -Force -Recurse
  }
}
if (-not $genAlreadyRestored) {
  $oldGenDir = Get-Item -LiteralPath $oldGen -Force -ErrorAction SilentlyContinue
  if ($oldGenDir) {
    Assert-PlainPath $oldGenDir
    if (Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue) {
      throw 'cannot restore saved slot gen because godot/gen still exists'
    }
    [IO.Directory]::Move($oldGen, $gen)
  }
  if ($markerMatches) {
    [IO.File]::WriteAllText($genRestoredMarker, $Pin)
  }
}
if ($markerMatches) {
  $backupManifest = Join-Path $backup 'manifest.json'
  try {
    $backupManifestItem = Get-Item -LiteralPath $backupManifest -Force -ErrorAction SilentlyContinue
    if (-not $backupManifestItem -or -not ($backupManifestItem -is [IO.FileInfo])) {
      throw 'missing saved ship manifest backup'
    }
    Assert-PlainPath $backupManifestItem
    $curManifest = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
    if ($curManifest) {
      Assert-PlainPath $curManifest
      if (-not ($curManifest -is [IO.FileInfo])) { throw 'ship manifest path is not a plain file' }
    }
    Copy-Item -LiteralPath $backupManifestItem.FullName -Destination $manifestPath -Force
  } catch {
    $restoreErrors += "could not restore ship manifest: $($_.Exception.Message)"
  }
  try {
    & git -C $Repo restore --source=HEAD --worktree -- ':(glob)godot/**/*.import'
    if ($LASTEXITCODE -ne 0) {
      $restoreErrors += 'could not restore tracked Godot import sidecars'
    }
  } catch {
    $restoreErrors += "could not restore tracked Godot import sidecars: $($_.Exception.Message)"
  }
  if ($restoreErrors.Count -gt 0) {
    throw ($restoreErrors -join '; ')
  }
  [IO.File]::Delete($marker)
  if (Get-Item -LiteralPath $genRestoredMarker -Force -ErrorAction SilentlyContinue) {
    [IO.File]::Delete($genRestoredMarker)
  }
}
Write-Output 'overlay restored: slot gen and ship manifest are the slot''s own again'

