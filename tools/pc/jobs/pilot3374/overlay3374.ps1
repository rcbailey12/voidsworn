# Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8), copied from job1423r8\overlay1423r8.ps1 (same steps): move a leased GPU slot's own ship cache aside so the
# look bench draws Ryan's installed cache (a copy of build\godot\gen, then the new exports on top), and put the slot back afterwards.
#   overlay3374.ps1 save|restore|quarantine|clear-hold <slot repo> <bench folder under job3374> <full pin> [reason]
# It never reads or writes build\godot; the caller copies from there.
# Issue 3532:
# - save records had_original_gen.txt and arms a durable restore-pending hold.txt on the exact owned warm GPU slot under .slot-reset
#   BEFORE mutating godot/gen, manifest.json, or hull_table.gd.
# - restore checks had_original_gen.txt, slot_restore/gen, godot/gen, and gen_restored.txt; it never deletes godot/gen when the state
#   is ambiguous (leaving both intact and failing closed so the slot stays held), restores saved ship cache before manifest/sidecar
#   restoration, and fails closed on any error.
# - clear-hold clears ONLY this attempt/token's exact restore-pending hold.txt after verifying restore_completed.txt, manifest.json,
#   and godot/render/hull_table.gd are clean; it never clears a foreign or modified hold.txt.
# - quarantine upgrades this attempt's restore-pending hold.txt atomically (or writes/appends hold.txt) under .slot-reset.
param(
  [ValidateSet('save','restore','quarantine','clear-hold')][string]$Action,
  [string]$Repo,
  [string]$Out,
  [string]$Pin,
  [string]$Reason = ''
)
$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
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

function Get-FileSha256($path) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $stream = [IO.File]::OpenRead($path)
    try {
      $hash = $sha.ComputeHash($stream)
      return ([BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally {
      $stream.Dispose()
    }
  } finally {
    $sha.Dispose()
  }
}

function Get-HoldClearingMarkers($slotDir) {
  return @(Get-ChildItem -LiteralPath $slotDir.FullName -Force -File -Filter 'hold.txt.*.clearing' -ErrorAction SilentlyContinue)
}

function Get-OwnedWarmSlot($outDir, $repoArg, $warmSlots, $slotsRootPath, $actionName, [bool]$requireRepo) {
  $attemptPath = [IO.Path]::GetFullPath($outDir.FullName).TrimEnd('\', '/')
  $slotReceipt = Join-Path $outDir.FullName 'slot.txt'
  $receiptItem = Get-Item -LiteralPath $slotReceipt -Force -ErrorAction SilentlyContinue
  if (-not $receiptItem -or -not ($receiptItem -is [IO.FileInfo])) {
    throw "cannot $actionName warm slot: missing $slotReceipt"
  }
  Assert-PlainPath $receiptItem
  $parts = [IO.File]::ReadAllText($slotReceipt).Trim().Split('|')
  if ($parts.Count -ne 2 -or $parts[1] -cnotmatch '\A[0-9a-f]{32}\z' -or -not [IO.Path]::IsPathRooted($parts[0])) {
    throw "cannot $actionName warm slot: unreadable $slotReceipt"
  }
  $slotDirPath = [IO.Path]::GetFullPath($parts[0]).TrimEnd('\')
  $token = $parts[1]
  $slotDir = Get-Item -LiteralPath $slotDirPath -Force
  if (-not ($slotDir -is [IO.DirectoryInfo])) { throw "warm slot is not a directory: $slotDirPath" }
  Assert-PlainPath $slotDir
  if ($slotDir.Name -cnotin $warmSlots -or
      -not $slotDir.Parent.FullName.TrimEnd('\').Equals($slotsRootPath, [StringComparison]::OrdinalIgnoreCase)) {
    throw "not a warm GPU slot folder: $slotDirPath"
  }
  if ($requireRepo -and -not $repoArg) {
    throw "cannot $actionName warm slot: missing repo path"
  }
  if ($repoArg) {
    $expectedRepo = [IO.Path]::GetFullPath((Join-Path $slotDir.FullName 'repo')).TrimEnd('\')
    $givenRepo = [IO.Path]::GetFullPath($repoArg).TrimEnd('\')
    if (-not $givenRepo.Equals($expectedRepo, [StringComparison]::OrdinalIgnoreCase)) {
      throw "slot repo mismatch: $givenRepo does not match owned slot $expectedRepo"
    }
  }
  return @{
    AttemptPath = $attemptPath
    SlotDir = $slotDir
    Token = $token
    OwnerPath = (Join-Path $slotDir.FullName 'owner.txt')
    HoldPath = (Join-Path $slotDir.FullName 'hold.txt')
    ResetPath = (Join-Path $slotDir.FullName '.slot-reset')
  }
}

function Assert-OwnedSlot($owned, $actionName) {
  $ownerItem = Get-Item -LiteralPath $owned.OwnerPath -Force -ErrorAction SilentlyContinue
  if (-not $ownerItem -or -not ($ownerItem -is [IO.FileInfo])) {
    throw "cannot $actionName warm slot: missing $($owned.OwnerPath)"
  }
  Assert-PlainPath $ownerItem
  $ownerText = [IO.File]::ReadAllText($owned.OwnerPath)
  $attemptOk = $ownerText -imatch ('(?m)^attempt ' + [regex]::Escape($owned.AttemptPath) + '\r?$')
  $tokenOk = $ownerText -cmatch ('(?m)^token ' + [regex]::Escape($owned.Token) + '\r?$')
  $unreleased = $ownerText -notmatch '(?m)^released\b'
  if (-not ($attemptOk -and $tokenOk -and $unreleased)) {
    throw "refused to $actionName $($owned.SlotDir.Name): owner.txt no longer matches this active attempt and token"
  }
}

function Invoke-UnderResetLock($owned, $actionName, [scriptblock]$Body) {
  Assert-OwnedSlot $owned $actionName
  $resetItem = Get-Item -LiteralPath $owned.ResetPath -Force -ErrorAction SilentlyContinue
  if ($resetItem) {
    Assert-PlainPath $resetItem
    if (-not ($resetItem -is [IO.FileInfo])) { throw 'slot reset lock is not a plain file' }
  }
  $resetLock = $null
  $deadline = [DateTime]::UtcNow.AddSeconds(30)
  while (-not $resetLock) {
    try { $resetLock = [IO.File]::Open($owned.ResetPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      if ([DateTime]::UtcNow -ge $deadline) { throw "slot reset lock stayed busy for 30s on $($owned.SlotDir.Name)" }
      Start-Sleep -Milliseconds 250
    }
  }
  try {
    Assert-OwnedSlot $owned $actionName
    & $Body
  } finally {
    if ($resetLock) { $resetLock.Dispose() }
  }
}

function New-PendingHoldText($owned, $pinValue, $backupPath) {
  $lines = @(
    'bench3374r1 restore pending: overlay active',
    'state: restore-pending',
    "attempt: $($owned.AttemptPath)",
    "slot: $($owned.SlotDir.Name)",
    "token: $($owned.Token)",
    "pin: $pinValue",
    "backup: $backupPath",
    "at: $([DateTime]::UtcNow.ToString('o'))",
    'The Board removes this file once it has looked.'
  )
  return (($lines -join "`r`n") + "`r`n")
}

function Test-OwnedPendingHold($holdText, $owned, $pinValue) {
  if (-not $holdText) { return $false }
  if ($holdText -cnotmatch '\Abench3374r1 restore pending: overlay active\r?\n') { return $false }
  if ($holdText -cnotmatch '(?m)^state: restore-pending\r?$') { return $false }
  if ($holdText -inotmatch ('(?m)^attempt: ' + [regex]::Escape($owned.AttemptPath) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^slot: ' + [regex]::Escape($owned.SlotDir.Name) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^token: ' + [regex]::Escape($owned.Token) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^pin: ' + [regex]::Escape($pinValue) + '\r?$')) { return $false }
  if ($holdText -match '(?m)^QUARANTINE:') { return $false }
  if ($holdText -match '(?m)^bench3374r1 restore failed:') { return $false }
  return $true
}

function Read-PinnedFlagFile($path, $pinValue, $label) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item) { return $null }
  Assert-PlainPath $item
  if (-not ($item -is [IO.FileInfo])) { throw "$label marker is not a plain file" }
  $raw = [IO.File]::ReadAllText($path).Trim()
  $parts = $raw.Split('|')
  if ($parts.Count -ne 2 -or $parts[0] -cnotin @('yes', 'no') -or $parts[1] -cne $pinValue) {
    throw "$label marker is invalid or pin does not match; slot restore refused"
  }
  return $parts[0]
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
$backup = Join-Path $outDir.FullName 'slot_restore'
$pendingReceipt = Join-Path $backup 'pending_hold.txt'

if ($Action -eq 'quarantine') {
  $owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'quarantine' $false
  Invoke-UnderResetLock $owned 'quarantine' {
    $cleanReason = if ($Reason) { ($Reason -replace '[\r\n]+', ' ').Trim() } else { 'restore failed' }
    if (-not $cleanReason) { $cleanReason = 'restore failed' }
    $holdItem = Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue
    $clearing = Get-HoldClearingMarkers $owned.SlotDir
    if ($holdItem) {
      Assert-PlainPath $holdItem
      if (-not ($holdItem -is [IO.FileInfo])) { throw "slot hold marker is not a plain file: $($owned.HoldPath)" }
      $existingText = [IO.File]::ReadAllText($owned.HoldPath)
      $isOwnPending = ($clearing.Count -eq 0) -and (Test-OwnedPendingHold $existingText $owned $Pin)
      if ($isOwnPending) {
        $pendingItem = Get-Item -LiteralPath $pendingReceipt -Force -ErrorAction SilentlyContinue
        if (-not $pendingItem -or -not ($pendingItem -is [IO.FileInfo])) {
          $isOwnPending = $false
        } else {
          Assert-PlainPath $pendingItem
          if ($existingText -cne [IO.File]::ReadAllText($pendingReceipt)) {
            $isOwnPending = $false
          }
        }
      }
      if ($isOwnPending) {
        $lines = @(
          "bench3374r1 restore failed: $cleanReason",
          'state: restore-failed',
          'previous: restore-pending',
          "attempt: $($owned.AttemptPath)",
          "slot: $($owned.SlotDir.Name)",
          "token: $($owned.Token)",
          "pin: $Pin",
          "backup: $backup",
          "at: $([DateTime]::UtcNow.ToString('o'))",
          'The Board removes this file once it has looked.'
        )
        $bytes = $utf8NoBom.GetBytes(($lines -join "`r`n") + "`r`n")
        $tmpHold = Join-Path $owned.SlotDir.FullName ".hold-quarantine-$($owned.Token).tmp"
        $tmpItem = Get-Item -LiteralPath $tmpHold -Force -ErrorAction SilentlyContinue
        if ($tmpItem) {
          Assert-PlainPath $tmpItem
          if (-not ($tmpItem -is [IO.FileInfo])) { throw "temporary hold path is not a plain file: $tmpHold" }
          [IO.File]::Delete($tmpHold)
        }
        try {
          [IO.File]::WriteAllBytes($tmpHold, $bytes)
          [IO.File]::Replace($tmpHold, $owned.HoldPath, [NullString]::Value)
        } finally {
          if (Test-Path -LiteralPath $tmpHold) {
            try { [IO.File]::Delete($tmpHold) } catch { }
          }
        }
        if (Test-Path -LiteralPath $pendingReceipt -PathType Leaf) {
          [IO.File]::Delete($pendingReceipt)
        }
        Write-Output "slot quarantined: $($owned.HoldPath) (upgraded restore-pending hold)"
      } else {
        $appendText = "`r`nQUARANTINE: bench3374r1 restore failed: $cleanReason (attempt $($owned.AttemptPath) token $($owned.Token))`r`nThe Board removes this file once it has looked.`r`n"
        [IO.File]::AppendAllText($owned.HoldPath, $appendText, $utf8NoBom)
        Write-Output "slot quarantined (existing hold updated): $($owned.HoldPath)"
      }
    } else {
      $lines = @(
        "bench3374r1 restore failed: $cleanReason",
        'state: restore-failed',
        "attempt: $($owned.AttemptPath)",
        "slot: $($owned.SlotDir.Name)",
        "token: $($owned.Token)",
        "pin: $Pin",
        "backup: $backup",
        "at: $([DateTime]::UtcNow.ToString('o'))",
        'The Board removes this file once it has looked.'
      )
      $bytes = $utf8NoBom.GetBytes(($lines -join "`r`n") + "`r`n")
      $stream = [IO.File]::Open($owned.HoldPath, 'CreateNew', 'Write', 'Read')
      try {
        $stream.Write($bytes, 0, $bytes.Length)
      } finally {
        $stream.Dispose()
      }
      Write-Output "slot quarantined: $($owned.HoldPath)"
    }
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
$oldGen = Join-Path $backup 'gen'
$marker = Join-Path $backup 'overlay_started.txt'
$genRestoredMarker = Join-Path $backup 'gen_restored.txt'
$hadOriginalGenFile = Join-Path $backup 'had_original_gen.txt'
$restoreCompletedMarker = Join-Path $backup 'restore_completed.txt'

if ($Action -eq 'clear-hold') {
  $owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'clear-hold' $true
  Invoke-UnderResetLock $owned 'clear-hold' {
    $holdItem = Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue
    $clearing = Get-HoldClearingMarkers $owned.SlotDir
    $pendingItem = Get-Item -LiteralPath $pendingReceipt -Force -ErrorAction SilentlyContinue
    if (-not $pendingItem) {
      if ($holdItem -or $clearing.Count -gt 0) {
        throw "refused to clear hold.txt on $($owned.SlotDir.Name): no restore-pending hold receipt for this attempt; existing hold left intact"
      }
      if (-not (Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue)) {
        Write-Output "no restore-pending hold was armed on $($owned.SlotDir.Name)"
        return
      }
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): missing pending_hold.txt receipt"
    }
    Assert-PlainPath $pendingItem
    if (-not ($pendingItem -is [IO.FileInfo])) { throw 'pending_hold.txt receipt is not a plain file' }
    $expectedText = [IO.File]::ReadAllText($pendingReceipt)
    if (-not (Test-OwnedPendingHold $expectedText $owned $Pin)) {
      throw 'pending_hold.txt receipt is invalid or does not match this attempt and token'
    }
    if ($clearing.Count -gt 0) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold review marker is in flight"
    }
    if (-not $holdItem -or -not ($holdItem -is [IO.FileInfo])) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt is missing or not a plain file"
    }
    Assert-PlainPath $holdItem
    $actualText = [IO.File]::ReadAllText($owned.HoldPath)
    if (-not (Test-OwnedPendingHold $actualText $owned $Pin) -or ($actualText -cne $expectedText)) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt does not match this attempt's restore-pending hold (foreign or modified hold left intact)"
    }
    if (Get-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue) {
      throw 'refused to clear restore-pending hold: overlay_started.txt is still present'
    }
    if (Get-Item -LiteralPath $genRestoredMarker -Force -ErrorAction SilentlyContinue) {
      throw 'refused to clear restore-pending hold: gen_restored.txt is still present'
    }
    if (Get-Item -LiteralPath $oldGen -Force -ErrorAction SilentlyContinue) {
      throw 'refused to clear restore-pending hold: backup slot_restore/gen is still present'
    }
    $completedOrig = Read-PinnedFlagFile $restoreCompletedMarker $Pin 'restore_completed'
    if (-not $completedOrig) {
      throw 'refused to clear restore-pending hold: restore_completed.txt is missing'
    }
    $hadOrig = Read-PinnedFlagFile $hadOriginalGenFile $Pin 'had_original_gen'
    if (-not $hadOrig -or $hadOrig -cne $completedOrig) {
      throw 'refused to clear restore-pending hold: had_original_gen.txt is missing or disagrees with restore_completed.txt'
    }
    $genNow = Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue
    if ($completedOrig -eq 'yes') {
      if (-not $genNow -or -not ($genNow -is [IO.DirectoryInfo])) {
        throw 'refused to clear restore-pending hold: original godot/gen is not restored'
      }
      Assert-PlainPath $genNow
    } else {
      if ($genNow) {
        throw 'refused to clear restore-pending hold: temporary godot/gen still exists'
      }
    }
    $backupManifest = Join-Path $backup 'manifest.json'
    $backupManifestItem = Get-Item -LiteralPath $backupManifest -Force -ErrorAction SilentlyContinue
    if (-not $backupManifestItem -or -not ($backupManifestItem -is [IO.FileInfo])) {
      throw 'refused to clear restore-pending hold: missing saved ship manifest backup'
    }
    Assert-PlainPath $backupManifestItem
    if (-not $manifestItem) {
      throw 'refused to clear restore-pending hold: slot ship manifest is missing'
    }
    if ((Get-FileSha256 $backupManifestItem.FullName) -cne (Get-FileSha256 $manifestItem.FullName)) {
      throw 'refused to clear restore-pending hold: slot ship manifest does not match saved backup'
    }
    & git -C $Repo diff --quiet HEAD -- godot/render/hull_table.gd
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: godot/render/hull_table.gd does not match HEAD'
    }
    $hullStatus = @(& git -C $Repo status --porcelain -- godot/render/hull_table.gd | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0 -or $hullStatus.Count -gt 0) {
      throw 'refused to clear restore-pending hold: godot/render/hull_table.gd has uncommitted changes'
    }
    & git -C $Repo diff --quiet HEAD -- ':(glob)godot/**/*.import'
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: tracked Godot import sidecars do not match HEAD'
    }
    if ([IO.File]::ReadAllText($owned.HoldPath) -cne $expectedText) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt changed during verification"
    }
    [IO.File]::Delete($owned.HoldPath)
    [IO.File]::Delete($pendingReceipt)
    Write-Output "restore-pending hold cleared: $($owned.HoldPath)"
  }
  return
}

if ($Action -eq 'save') {
  if (-not $manifestItem) { throw 'missing ship manifest to save' }
  $tracked = & git -C $Repo ls-files -- godot/gen
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'the overlay requires an untracked godot/gen folder' }
  $owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'save' $true
  Assert-OwnedSlot $owned 'save'
  if ((Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue) -or
      ((Get-HoldClearingMarkers $owned.SlotDir).Count -gt 0)) {
    throw "cannot start overlay on $($owned.SlotDir.Name): slot already has a hold marker"
  }
  if (Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue) {
    throw "cannot start overlay: backup folder already exists at $backup"
  }
  $genItem = Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue
  $hadOrigValue = 'no'
  if ($genItem) {
    Assert-PlainPath $genItem
    if (-not ($genItem -is [IO.DirectoryInfo])) { throw 'godot/gen is not a directory' }
    $hadOrigValue = 'yes'
  }
  New-Item -ItemType Directory -Path $backup | Out-Null
  Copy-Item -LiteralPath $manifestItem.FullName -Destination (Join-Path $backup 'manifest.json')
  [IO.File]::WriteAllText($hadOriginalGenFile, "$hadOrigValue|$Pin", $utf8NoBom)
  $pendingText = New-PendingHoldText $owned $Pin $backup
  $pendingBytes = $utf8NoBom.GetBytes($pendingText)
  [IO.File]::WriteAllBytes($pendingReceipt, $pendingBytes)
  Invoke-UnderResetLock $owned 'save' {
    if ((Get-HoldClearingMarkers $owned.SlotDir).Count -gt 0) {
      throw "cannot start overlay on $($owned.SlotDir.Name): hold review marker is in flight"
    }
    if (Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue) {
      throw "cannot start overlay on $($owned.SlotDir.Name): hold.txt already exists"
    }
    $stream = [IO.File]::Open($owned.HoldPath, 'CreateNew', 'Write', 'Read')
    try {
      $stream.Write($pendingBytes, 0, $pendingBytes.Length)
    } finally {
      $stream.Dispose()
    }
  }
  if ($hadOrigValue -eq 'yes') {
    $genNow = Get-Item -LiteralPath $gen -Force
    Assert-PlainPath $genNow
    if (-not ($genNow -is [IO.DirectoryInfo])) { throw 'godot/gen is not a directory' }
    [IO.Directory]::Move($gen, $oldGen)
  }
  [IO.File]::WriteAllText($marker, $Pin, $utf8NoBom)
  if ($hadOrigValue -eq 'yes') {
    Write-Output "overlay saved: slot gen moved to $oldGen (restore-pending hold armed)"
  } else {
    Write-Output 'overlay saved: no original slot gen to move (restore-pending hold armed)'
  }
  return
}

# Action: restore
$backupDir = Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
if (-not $backupDir) { Write-Output 'overlay restore: nothing saved'; return }
Assert-PlainPath $backupDir
if (-not ($backupDir -is [IO.DirectoryInfo])) { throw 'slot_restore backup is not a folder' }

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

$hadOriginalGen = Read-PinnedFlagFile $hadOriginalGenFile $Pin 'had_original_gen'
$restoreCompleted = Read-PinnedFlagFile $restoreCompletedMarker $Pin 'restore_completed'

$projectGen = Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue
if ($projectGen) {
  Assert-PlainPath $projectGen
  if (-not ($projectGen -is [IO.DirectoryInfo])) { throw 'godot/gen is not a directory' }
}
$oldGenDir = Get-Item -LiteralPath $oldGen -Force -ErrorAction SilentlyContinue
if ($oldGenDir) {
  Assert-PlainPath $oldGenDir
  if (-not ($oldGenDir -is [IO.DirectoryInfo])) { throw 'backup slot_restore/gen is not a directory' }
}

if ($restoreCompleted -and -not $markerMatches) {
  if ($oldGenDir) {
    throw 'ambiguous restore state: restore_completed.txt is present while backup slot_restore/gen still exists; keeping both intact and holding slot'
  }
  if ($hadOriginalGen -and $hadOriginalGen -cne $restoreCompleted) {
    throw 'ambiguous restore state: restore_completed.txt disagrees with had_original_gen.txt; holding slot'
  }
  if ($restoreCompleted -eq 'yes' -and -not $projectGen) {
    throw 'ambiguous restore state: restore_completed.txt says original gen existed, but godot/gen is missing; holding slot'
  }
  if ($restoreCompleted -eq 'no' -and $projectGen) {
    throw 'ambiguous restore state: restore_completed.txt says no original gen existed, but godot/gen exists; keeping godot/gen intact and holding slot'
  }
  if ($genRestoredItem) {
    [IO.File]::Delete($genRestoredMarker)
  }
  Write-Output 'overlay restored: already completed cleanly'
  return
}

if (-not $hadOriginalGen) {
  throw 'ambiguous restore state: missing had_original_gen.txt; keeping godot/gen and backup intact and holding slot'
}

if ($genAlreadyRestored) {
  if ($oldGenDir) {
    throw 'ambiguous restore state: gen_restored.txt is present while backup slot_restore/gen still exists; keeping both intact and holding slot'
  }
  if ($hadOriginalGen -eq 'yes' -and -not $projectGen) {
    throw 'ambiguous restore state: gen_restored.txt is present and original gen existed, but godot/gen is missing; holding slot'
  }
  if ($hadOriginalGen -eq 'no' -and $projectGen) {
    throw 'ambiguous restore state: gen_restored.txt is present and no original gen existed, but godot/gen exists; keeping godot/gen intact and holding slot'
  }
} elseif ($hadOriginalGen -eq 'yes') {
  if ($oldGenDir -and $projectGen) {
    if (-not $markerMatches) {
      throw 'ambiguous restore state: both backup slot_restore/gen and godot/gen exist without overlay_started.txt; keeping both intact and holding slot'
    }
    if (Get-ChildItem -LiteralPath $projectGen.FullName -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
      throw 'the overlay gen contains a link and was kept'
    }
    Remove-Item -LiteralPath $projectGen.FullName -Force -Recurse
    if (Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue) {
      throw 'cannot restore saved slot gen because godot/gen still exists'
    }
    [IO.Directory]::Move($oldGen, $gen)
    [IO.File]::WriteAllText($genRestoredMarker, $Pin, $utf8NoBom)
  } elseif ($oldGenDir -and -not $projectGen) {
    [IO.Directory]::Move($oldGen, $gen)
    [IO.File]::WriteAllText($genRestoredMarker, $Pin, $utf8NoBom)
  } elseif (-not $oldGenDir -and $projectGen) {
    throw 'ambiguous restore state: original godot/gen existed (had_original_gen=yes), backup slot_restore/gen is absent, godot/gen is present, and gen_restored.txt is missing; keeping godot/gen intact and holding slot'
  } else {
    throw 'ambiguous restore state: original godot/gen existed (had_original_gen=yes), but both backup slot_restore/gen and godot/gen are missing; holding slot'
  }
} else {
  if ($oldGenDir) {
    throw 'ambiguous restore state: had_original_gen=no, but backup slot_restore/gen exists; keeping both intact and holding slot'
  }
  if ($projectGen) {
    if (-not $markerMatches) {
      throw 'ambiguous restore state: had_original_gen=no and godot/gen exists without overlay_started.txt; keeping godot/gen intact and holding slot'
    }
    if (Get-ChildItem -LiteralPath $projectGen.FullName -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
      throw 'the overlay gen contains a link and was kept'
    }
    Remove-Item -LiteralPath $projectGen.FullName -Force -Recurse
    if (Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue) {
      throw 'temporary overlay godot/gen still exists after removal'
    }
    [IO.File]::WriteAllText($genRestoredMarker, $Pin, $utf8NoBom)
  } else {
    [IO.File]::WriteAllText($genRestoredMarker, $Pin, $utf8NoBom)
  }
}

$restoreErrors = @()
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

[IO.File]::WriteAllText($restoreCompletedMarker, "$hadOriginalGen|$Pin", $utf8NoBom)
if (Get-Item -LiteralPath $marker -Force -ErrorAction SilentlyContinue) {
  [IO.File]::Delete($marker)
}
if (Get-Item -LiteralPath $genRestoredMarker -Force -ErrorAction SilentlyContinue) {
  [IO.File]::Delete($genRestoredMarker)
}
Write-Output 'overlay restored: slot gen and ship manifest are the slot''s own again'
