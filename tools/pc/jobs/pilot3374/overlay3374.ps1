# Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8), copied from job1423r8\overlay1423r8.ps1 (same steps): move a leased GPU slot's own ship cache aside so the
# look bench draws Ryan's installed cache (a copy of build\godot\gen, then the new exports on top), and put the slot back afterwards.
#   overlay3374.ps1 save|restore|quarantine|clear-hold|ensure-hold <slot repo> <bench folder under job3374> <full pin> [reason]
# It never reads or writes build\godot; the caller copies from there.
# Issue 3532:
# - save verifies the live warm-slot lease (.slot-lease locked, live holder_<token>.txt, live unreleased owner.txt) under .slot-reset,
#   records had_original_gen.txt, and arms a durable restore-pending hold.txt BEFORE mutating godot/gen, manifest.json, or hull_table.gd.
# - restore binds target repo and all mutations (godot/gen, manifest.json, godot/render/hull_table.gd, tracked godot/**/*.import) to
#   this attempt's exact slot.txt under .slot-reset, requiring either a genuinely active live lease OR (for post-crash/quarantined
#   same-attempt recovery only) an unmodified hold.txt on that slot matching pending_hold.txt or quarantine_hold.txt raw bytes while
#   holding .slot-lease + .slot-reset. Refuses stale attempts once both lease and matching hold are gone, enforces the pre-hold no-write
#   gate (overlay_started.txt, pending_hold.txt, or quarantine_hold.txt required before touching repo files), never deletes godot/gen on
#   ambiguous state, restores saved ship cache before manifest/hull_table/sidecar restoration, and fails closed on any error.
# - clear-hold requires an active live lease, compares raw bytes of hold.txt and pending_hold.txt, verifies restore_completed.txt,
#   manifest.json, hull_table.gd, and tracked godot/**/*.import against HEAD (refusing masked assume-unchanged/skip-worktree index
#   entries and checking working tree blob hashes), deletes pending_hold.txt BEFORE deleting hold.txt as the final fallible step,
#   and never clears a foreign or modified hold.txt.
# - quarantine and ensure-hold require an active live lease under .slot-reset; quarantine compares raw bytes before atomically
#   upgrading this attempt's unmodified restore-pending hold.txt (writing quarantine_hold.txt receipt, or appending on any foreign/
#   modified hold.txt); ensure-hold keeps any existing hold untouched and re-arms a missing hold under .slot-reset.
param(
  [ValidateSet('save','restore','quarantine','clear-hold','ensure-hold')][string]$Action,
  [string]$Repo,
  [string]$Out,
  [string]$Pin,
  [string]$Reason = ''
)
$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$utf8NoBomStrict = New-Object System.Text.UTF8Encoding($false, $true)
$OutputEncoding = $utf8NoBom
try { [Console]::OutputEncoding = $utf8NoBom } catch { }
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

function Test-BytesEqual([byte[]]$a, [byte[]]$b) {
  if ($null -eq $a -or $null -eq $b) { return $false }
  if ($a.Length -ne $b.Length) { return $false }
  for ($i = 0; $i -lt $a.Length; $i++) {
    if ($a[$i] -ne $b[$i]) { return $false }
  }
  return $true
}

function Get-ProcStart($id) {
  if ($id -le 0) { return [long]0 }
  try { return (Get-Process -Id $id -ErrorAction Stop).StartTime.ToUniversalTime().Ticks } catch { return [long]0 }
}

function Test-SameProcess($id, $start) {
  if ($id -le 0 -or $start -le 0) { return $false }
  $now = Get-ProcStart $id
  return [bool]($now -gt 0 -and [Math]::Abs($now - $start) -lt 20000000)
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
  if (-not $slotDir.Parent -or
      $slotDir.Name -cnotin $warmSlots -or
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
    LeasePath = (Join-Path $slotDir.FullName '.slot-lease')
    HolderPath = (Join-Path $slotDir.FullName ("holder_" + $token + '.txt'))
    ReleasePath = (Join-Path $slotDir.FullName ("release_" + $token))
    ResetPath = (Join-Path $slotDir.FullName '.slot-reset')
  }
}

function Get-SlotOwnerRecord($owned) {
  $ownerItem = Get-Item -LiteralPath $owned.OwnerPath -Force -ErrorAction SilentlyContinue
  if (-not $ownerItem -or -not ($ownerItem -is [IO.FileInfo])) {
    return $null
  }
  Assert-PlainPath $ownerItem
  $ownerText = [IO.File]::ReadAllText($owned.OwnerPath)
  $attemptOk = $ownerText -imatch ('(?m)^attempt ' + [regex]::Escape($owned.AttemptPath) + '\r?$')
  $tokenOk = $ownerText -cmatch ('(?m)^token ' + [regex]::Escape($owned.Token) + '\r?$')
  $unreleased = $ownerText -notmatch '(?m)^released\b'
  $jobPid = 0
  $jobStart = [long]0
  if ($ownerText -cmatch '(?m)^job process ([0-9]+) ([0-9]+)\r?$') {
    $jobPid = [int]$Matches[1]
    $jobStart = [long]$Matches[2]
  }
  $holderPid = 0
  if ($ownerText -cmatch '(?m)^holder ([0-9]+)\r?$') {
    $holderPid = [int]$Matches[1]
  }
  return @{
    MatchesOwner = ($attemptOk -and $tokenOk -and $unreleased)
    JobPid = $jobPid
    JobStart = $jobStart
    HolderPid = $holderPid
  }
}

function Test-LiveSlotLease($owned, $ownerRec) {
  if (-not $ownerRec -or -not $ownerRec.MatchesOwner) { return $false }
  if ($ownerRec.JobPid -le 0 -or $ownerRec.JobStart -le 0 -or $ownerRec.HolderPid -le 0) { return $false }
  if (-not (Test-SameProcess $ownerRec.JobPid $ownerRec.JobStart)) { return $false }
  if (Get-Item -LiteralPath $owned.ReleasePath -Force -ErrorAction SilentlyContinue) { return $false }
  $holderItem = Get-Item -LiteralPath $owned.HolderPath -Force -ErrorAction SilentlyContinue
  if (-not $holderItem -or -not ($holderItem -is [IO.FileInfo])) { return $false }
  Assert-PlainPath $holderItem
  $holderText = [IO.File]::ReadAllText($owned.HolderPath).Trim()
  if ($holderText -cnotmatch '\Aheld ([0-9]+) ([0-9]+)\z') { return $false }
  $liveHolderPid = [int]$Matches[1]
  $liveHolderStart = [long]$Matches[2]
  if ($liveHolderPid -ne $ownerRec.HolderPid) { return $false }
  if (-not (Test-SameProcess $liveHolderPid $liveHolderStart)) { return $false }
  $leaseItem = Get-Item -LiteralPath $owned.LeasePath -Force -ErrorAction SilentlyContinue
  if (-not $leaseItem -or -not ($leaseItem -is [IO.FileInfo])) { return $false }
  Assert-PlainPath $leaseItem
  try {
    $probe = [IO.File]::Open($owned.LeasePath, 'Open', 'ReadWrite', 'None')
    $probe.Dispose()
    return $false
  } catch [IO.IOException] {
    return $true
  }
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

function Test-OwnedQuarantineHold($holdText, $owned, $pinValue) {
  if (-not $holdText) { return $false }
  if ($holdText -cnotmatch '\Abench3374r1 restore failed: .+\r?\n') { return $false }
  if ($holdText -cnotmatch '(?m)^state: restore-failed\r?$') { return $false }
  if ($holdText -inotmatch ('(?m)^attempt: ' + [regex]::Escape($owned.AttemptPath) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^slot: ' + [regex]::Escape($owned.SlotDir.Name) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^token: ' + [regex]::Escape($owned.Token) + '\r?$')) { return $false }
  if ($holdText -cnotmatch ('(?m)^pin: ' + [regex]::Escape($pinValue) + '\r?$')) { return $false }
  if ($holdText -match '(?m)^QUARANTINE:') { return $false }
  return $true
}

function Test-RecoveryHoldClaim($owned, $ownerRec, $pinValue, $pendingReceiptPath, $quarantineReceiptPath) {
  if (-not $ownerRec -or -not $ownerRec.MatchesOwner) { return $false }
  if (Get-Item -LiteralPath $owned.ReleasePath -Force -ErrorAction SilentlyContinue) { return $false }
  if ((Get-HoldClearingMarkers $owned.SlotDir).Count -gt 0) { return $false }
  $holdItem = Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue
  if (-not $holdItem -or -not ($holdItem -is [IO.FileInfo])) { return $false }
  Assert-PlainPath $holdItem
  $actualBytes = [IO.File]::ReadAllBytes($owned.HoldPath)
  $actualText = $null
  try { $actualText = $utf8NoBomStrict.GetString($actualBytes) } catch { return $false }

  $pendingItem = Get-Item -LiteralPath $pendingReceiptPath -Force -ErrorAction SilentlyContinue
  if ($pendingItem -and ($pendingItem -is [IO.FileInfo])) {
    Assert-PlainPath $pendingItem
    $pendingBytes = [IO.File]::ReadAllBytes($pendingReceiptPath)
    if ((Test-BytesEqual $actualBytes $pendingBytes) -and (Test-OwnedPendingHold $actualText $owned $pinValue)) {
      return $true
    }
  }

  $quarantineItem = Get-Item -LiteralPath $quarantineReceiptPath -Force -ErrorAction SilentlyContinue
  if ($quarantineItem -and ($quarantineItem -is [IO.FileInfo])) {
    Assert-PlainPath $quarantineItem
    $quarantineBytes = [IO.File]::ReadAllBytes($quarantineReceiptPath)
    if ((Test-BytesEqual $actualBytes $quarantineBytes) -and (Test-OwnedQuarantineHold $actualText $owned $pinValue)) {
      return $true
    }
  }

  return $false
}

function Get-SlotAccessMode($owned, $actionName, $pinValue, [bool]$allowRecoveryHold, $pendingReceiptPath, $quarantineReceiptPath) {
  $ownerItem = Get-Item -LiteralPath $owned.OwnerPath -Force -ErrorAction SilentlyContinue
  if (-not $ownerItem -or -not ($ownerItem -is [IO.FileInfo])) {
    throw "cannot $actionName warm slot: missing $($owned.OwnerPath)"
  }
  Assert-PlainPath $ownerItem
  $ownerRec = Get-SlotOwnerRecord $owned
  if (-not $ownerRec -or -not $ownerRec.MatchesOwner) {
    throw "refused to $actionName $($owned.SlotDir.Name): owner.txt no longer matches this active attempt and token"
  }
  if (Test-LiveSlotLease $owned $ownerRec) {
    return 'live'
  }
  if ($allowRecoveryHold -and (Test-RecoveryHoldClaim $owned $ownerRec $pinValue $pendingReceiptPath $quarantineReceiptPath)) {
    return 'recovery'
  }
  if ($allowRecoveryHold) {
    throw "refused to $actionName $($owned.SlotDir.Name): warm-slot live lease is no longer active and no matching hold.txt reserves this slot for this attempt"
  }
  throw "refused to $actionName $($owned.SlotDir.Name): warm-slot live lease is no longer active for this attempt and token"
}

function Open-SlotResetLock($owned) {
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
  return $resetLock
}

function Invoke-UnderResetLock($owned, $actionName, $pinValue, [bool]$allowRecoveryHold, $pendingReceiptPath, $quarantineReceiptPath, [scriptblock]$Body) {
  $mode = Get-SlotAccessMode $owned $actionName $pinValue $allowRecoveryHold $pendingReceiptPath $quarantineReceiptPath
  if ($mode -eq 'live') {
    $resetLock = Open-SlotResetLock $owned
    try {
      $lockedMode = Get-SlotAccessMode $owned $actionName $pinValue $false $pendingReceiptPath $quarantineReceiptPath
      if ($lockedMode -cne 'live') {
        throw "refused to $actionName $($owned.SlotDir.Name): warm-slot live lease was lost before lock verification"
      }
      & $Body
      $afterMode = Get-SlotAccessMode $owned $actionName $pinValue $false $pendingReceiptPath $quarantineReceiptPath
      if ($afterMode -cne 'live') {
        throw "refused to $actionName $($owned.SlotDir.Name): warm-slot live lease was lost during $actionName"
      }
    } finally {
      if ($resetLock) { $resetLock.Dispose() }
    }
    return
  }

  # Same-attempt recovery (restore only): take .slot-lease BEFORE .slot-reset (opus_job_head.ps1 lock order)
  # so no other claimant or review job can touch the slot while recovery runs.
  $leaseItem = Get-Item -LiteralPath $owned.LeasePath -Force -ErrorAction SilentlyContinue
  if ($leaseItem) {
    Assert-PlainPath $leaseItem
    if (-not ($leaseItem -is [IO.FileInfo])) { throw 'slot lease lock is not a plain file' }
  }
  $leaseLock = $null
  $leaseDeadline = [DateTime]::UtcNow.AddSeconds(5)
  while (-not $leaseLock) {
    $hadOwnHolder = [bool](Get-Item -LiteralPath $owned.HolderPath -Force -ErrorAction SilentlyContinue)
    try {
      $leaseLock = [IO.File]::Open($owned.LeasePath, 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] {
      $recheckMode = Get-SlotAccessMode $owned $actionName $pinValue $true $pendingReceiptPath $quarantineReceiptPath
      if ($recheckMode -cne 'recovery') {
        throw "refused to $actionName $($owned.SlotDir.Name): slot ownership changed while acquiring recovery lease"
      }
      if (-not $hadOwnHolder -or [DateTime]::UtcNow -ge $leaseDeadline) {
        throw "refused to $actionName $($owned.SlotDir.Name): .slot-lease is held by another process during recovery"
      }
      Start-Sleep -Milliseconds 150
    }
  }
  $resetLock = $null
  try {
    $resetLock = Open-SlotResetLock $owned
    $ownerRec = Get-SlotOwnerRecord $owned
    if (-not (Test-RecoveryHoldClaim $owned $ownerRec $pinValue $pendingReceiptPath $quarantineReceiptPath)) {
      throw "refused to $actionName $($owned.SlotDir.Name): recovery hold claim is no longer valid under lock"
    }
    & $Body
  } finally {
    if ($resetLock) { $resetLock.Dispose() }
    if ($leaseLock) { $leaseLock.Dispose() }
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

function Write-QuarantineReceiptIfBackup($backupPath, $receiptPath, [byte[]]$bytes) {
  if (-not $receiptPath) { return }
  $backupItem = Get-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
  if (-not $backupItem -or -not ($backupItem -is [IO.DirectoryInfo])) { return }
  Assert-PlainPath $backupItem
  $existing = Get-Item -LiteralPath $receiptPath -Force -ErrorAction SilentlyContinue
  if ($existing) {
    Assert-PlainPath $existing
    if (-not ($existing -is [IO.FileInfo])) { throw "quarantine hold receipt path is not a plain file: $receiptPath" }
  }
  [IO.File]::WriteAllBytes($receiptPath, $bytes)
}

function Write-NewQuarantineHold($owned, $pinValue, $backupPath, $reasonText, $quarantineReceiptPath = '') {
  $cleanReason = if ($reasonText) { ($reasonText -replace '[\r\n]+', ' ').Trim() } else { 'restore failed' }
  if (-not $cleanReason) { $cleanReason = 'restore failed' }
  $lines = @(
    "bench3374r1 restore failed: $cleanReason",
    'state: restore-failed',
    "attempt: $($owned.AttemptPath)",
    "slot: $($owned.SlotDir.Name)",
    "token: $($owned.Token)",
    "pin: $pinValue",
    "backup: $backupPath",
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
  Write-QuarantineReceiptIfBackup $backupPath $quarantineReceiptPath $bytes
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
$quarantineReceipt = Join-Path $backup 'quarantine_hold.txt'

if ($Action -eq 'ensure-hold') {
  $owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'ensure-hold' $false
  Invoke-UnderResetLock $owned 'ensure-hold' $Pin $false $pendingReceipt $quarantineReceipt {
    $holdItem = Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue
    $clearing = Get-HoldClearingMarkers $owned.SlotDir
    if ($holdItem) {
      Assert-PlainPath $holdItem
      if (-not ($holdItem -is [IO.FileInfo])) { throw "slot hold marker is not a plain file: $($owned.HoldPath)" }
      Write-Output "slot hold kept untouched: $($owned.HoldPath)"
    } elseif ($clearing.Count -gt 0) {
      Write-Output "slot hold review marker kept untouched on $($owned.SlotDir.Name)"
    } else {
      Write-NewQuarantineHold $owned $Pin $backup $Reason $quarantineReceipt
      Write-Output "slot quarantined (re-armed missing hold): $($owned.HoldPath)"
    }
  }
  return
}

if ($Action -eq 'quarantine') {
  $owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'quarantine' $false
  Invoke-UnderResetLock $owned 'quarantine' $Pin $false $pendingReceipt $quarantineReceipt {
    $cleanReason = if ($Reason) { ($Reason -replace '[\r\n]+', ' ').Trim() } else { 'restore failed' }
    if (-not $cleanReason) { $cleanReason = 'restore failed' }
    $holdItem = Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue
    $clearing = Get-HoldClearingMarkers $owned.SlotDir
    if ($holdItem) {
      Assert-PlainPath $holdItem
      if (-not ($holdItem -is [IO.FileInfo])) { throw "slot hold marker is not a plain file: $($owned.HoldPath)" }
      $existingBytes = [IO.File]::ReadAllBytes($owned.HoldPath)
      $existingText = $null
      try { $existingText = $utf8NoBomStrict.GetString($existingBytes) } catch { $existingText = $null }
      $isOwnPending = ($clearing.Count -eq 0) -and ($null -ne $existingText) -and (Test-OwnedPendingHold $existingText $owned $Pin)
      if ($isOwnPending) {
        $pendingItem = Get-Item -LiteralPath $pendingReceipt -Force -ErrorAction SilentlyContinue
        if (-not $pendingItem -or -not ($pendingItem -is [IO.FileInfo])) {
          $isOwnPending = $false
        } else {
          Assert-PlainPath $pendingItem
          $pendingBytes = [IO.File]::ReadAllBytes($pendingReceipt)
          if (-not (Test-BytesEqual $existingBytes $pendingBytes)) {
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
        Write-QuarantineReceiptIfBackup $backup $quarantineReceipt $bytes
        try {
          if (Test-Path -LiteralPath $pendingReceipt -PathType Leaf) {
            [IO.File]::Delete($pendingReceipt)
          }
        } catch { }
        Write-Output "slot quarantined: $($owned.HoldPath) (upgraded restore-pending hold)"
      } else {
        $appendText = "`r`nQUARANTINE: bench3374r1 restore failed: $cleanReason (attempt $($owned.AttemptPath) token $($owned.Token))`r`nThe Board removes this file once it has looked.`r`n"
        [IO.File]::AppendAllText($owned.HoldPath, $appendText, $utf8NoBom)
        Write-Output "slot quarantined (existing hold updated): $($owned.HoldPath)"
      }
    } else {
      Write-NewQuarantineHold $owned $Pin $backup $cleanReason $quarantineReceipt
      Write-Output "slot quarantined: $($owned.HoldPath)"
    }
  }
  return
}

$owned = Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot $Action $true
$repoDir = Get-Item -LiteralPath $Repo -Force
if (-not ($repoDir -is [IO.DirectoryInfo])) { throw 'slot repo is not a directory' }
Assert-PlainPath $repoDir
if (-not $repoDir.Parent -or -not $repoDir.Parent.Parent -or
    $repoDir.Name -ne 'repo' -or $repoDir.Parent.Name -cnotin $warmSlots -or
    -not $repoDir.Parent.Parent.FullName.TrimEnd('\').Equals($slotsRoot, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'not a warm GPU slot repo and a job3374 bench folder'
}
$head = & git -C $Repo rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $head -cne $Pin) { throw 'slot checkout changed; no files restored' }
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
  Invoke-UnderResetLock $owned 'clear-hold' $Pin $false $pendingReceipt $quarantineReceipt {
    $headLocked = & git -C $Repo rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $headLocked -cne $Pin) { throw 'slot checkout changed; hold not cleared' }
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
      Write-NewQuarantineHold $owned $Pin $backup 'missing pending_hold.txt receipt and hold.txt during clear-hold' $quarantineReceipt
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): missing pending_hold.txt receipt; re-armed quarantine hold"
    }
    Assert-PlainPath $pendingItem
    if (-not ($pendingItem -is [IO.FileInfo])) { throw 'pending_hold.txt receipt is not a plain file' }
    $expectedBytes = [IO.File]::ReadAllBytes($pendingReceipt)
    $expectedText = $null
    try { $expectedText = $utf8NoBomStrict.GetString($expectedBytes) } catch { $expectedText = $null }
    if ($null -eq $expectedText -or -not (Test-OwnedPendingHold $expectedText $owned $Pin)) {
      throw 'pending_hold.txt receipt is invalid or does not match this attempt and token'
    }
    if ($clearing.Count -gt 0) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold review marker is in flight"
    }
    if (-not $holdItem) {
      Write-NewQuarantineHold $owned $Pin $backup 'restore-pending hold.txt missing during clear-hold' $quarantineReceipt
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt was missing; re-armed quarantine hold"
    }
    if (-not ($holdItem -is [IO.FileInfo])) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt is not a plain file"
    }
    Assert-PlainPath $holdItem
    $actualBytes = [IO.File]::ReadAllBytes($owned.HoldPath)
    if (-not (Test-BytesEqual $actualBytes $expectedBytes)) {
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
    $curManifestItem = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
    if (-not $curManifestItem -or -not ($curManifestItem -is [IO.FileInfo])) {
      throw 'refused to clear restore-pending hold: slot ship manifest is missing'
    }
    Assert-PlainPath $curManifestItem
    if ((Get-FileSha256 $backupManifestItem.FullName) -cne (Get-FileSha256 $curManifestItem.FullName)) {
      throw 'refused to clear restore-pending hold: slot ship manifest does not match saved backup'
    }
    & git -C $Repo -c core.ignoreStat=false -c core.fsmonitor=false diff --quiet HEAD -- godot/render/hull_table.gd
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: godot/render/hull_table.gd does not match HEAD'
    }
    $hullStatus = @(& git -C $Repo -c core.ignoreStat=false -c core.fsmonitor=false status --porcelain -- godot/render/hull_table.gd | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0 -or $hullStatus.Count -gt 0) {
      throw 'refused to clear restore-pending hold: godot/render/hull_table.gd has uncommitted changes'
    }
    & git -C $Repo -c core.ignoreStat=false -c core.fsmonitor=false diff --quiet HEAD -- ':(glob)godot/**/*.import'
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: tracked Godot import sidecars do not match HEAD'
    }
    & git -C $Repo -c core.ignoreStat=false -c core.fsmonitor=false diff --quiet --cached HEAD -- godot/render/hull_table.gd ':(glob)godot/**/*.import'
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: staged changes exist on hull_table.gd or tracked Godot import sidecars'
    }
    $lsFiles = @(& git -C $Repo -c core.quotepath=false ls-files -v -- godot/render/hull_table.gd ':(glob)godot/**/*.import' | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: could not inspect git index flags for hull_table.gd and tracked import sidecars'
    }
    foreach ($entry in $lsFiles) {
      if ($entry -cnotmatch '\AH (.+)\z') {
        throw "refused to clear restore-pending hold: masked or non-standard git index entry: $entry"
      }
    }
    $treeLines = @(& git -C $Repo -c core.quotepath=false ls-tree -r HEAD -- godot | Where-Object { $_ })
    if ($LASTEXITCODE -ne 0) {
      throw 'refused to clear restore-pending hold: could not list HEAD tree under godot/'
    }
    $headBlobs = @{}
    $headPaths = [Collections.Generic.List[string]]::new()
    foreach ($treeLine in $treeLines) {
      if ($treeLine -cmatch '\A(100644|100755) blob ([0-9a-f]{40})\t(.+)\z') {
        $relPath = $Matches[3]
        if ($relPath -ceq 'godot/render/hull_table.gd' -or $relPath.EndsWith('.import', [StringComparison]::OrdinalIgnoreCase)) {
          $headBlobs[$relPath] = $Matches[2]
          $headPaths.Add($relPath)
        }
      }
    }
    if (-not $headBlobs.ContainsKey('godot/render/hull_table.gd')) {
      throw 'refused to clear restore-pending hold: godot/render/hull_table.gd missing from HEAD tree'
    }
    foreach ($relPath in $headPaths) {
      $diskPath = Join-Path $repoDir.FullName ($relPath.Replace('/', '\'))
      $diskItem = Get-Item -LiteralPath $diskPath -Force -ErrorAction SilentlyContinue
      if (-not $diskItem -or -not ($diskItem -is [IO.FileInfo])) {
        throw "refused to clear restore-pending hold: tracked file missing or not a plain file: $relPath"
      }
      Assert-PlainPath $diskItem
    }
    $pathArray = $headPaths.ToArray()
    $filteredHashes = @($pathArray | & git -C $Repo hash-object --stdin-paths)
    if ($LASTEXITCODE -ne 0 -or $filteredHashes.Count -ne $pathArray.Length) {
      throw 'refused to clear restore-pending hold: could not hash working tree files against HEAD'
    }
    $rawHashes = @($pathArray | & git -C $Repo hash-object --no-filters --stdin-paths)
    if ($LASTEXITCODE -ne 0 -or $rawHashes.Count -ne $pathArray.Length) {
      throw 'refused to clear restore-pending hold: could not hash raw working tree files against HEAD'
    }
    for ($i = 0; $i -lt $pathArray.Length; $i++) {
      $relPath = $pathArray[$i]
      $wantSha = $headBlobs[$relPath]
      if ($filteredHashes[$i].Trim() -cne $wantSha -and $rawHashes[$i].Trim() -cne $wantSha) {
        throw "refused to clear restore-pending hold: working tree file does not match HEAD blob: $relPath"
      }
    }
    if (-not (Test-BytesEqual ([IO.File]::ReadAllBytes($owned.HoldPath)) $expectedBytes)) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt changed during verification"
    }
    # Delete the receipt FIRST while hold.txt is still on disk; if receipt removal fails (e.g. open handle),
    # hold.txt remains safely intact. Deleting hold.txt is the final fallible step.
    [IO.File]::Delete($pendingReceipt)
    if (-not (Test-BytesEqual ([IO.File]::ReadAllBytes($owned.HoldPath)) $expectedBytes)) {
      throw "refused to clear hold.txt on $($owned.SlotDir.Name): hold.txt changed before delete"
    }
    [IO.File]::Delete($owned.HoldPath)
    Write-Output "restore-pending hold cleared: $($owned.HoldPath)"
  }
  return
}

if ($Action -eq 'save') {
  if (-not $manifestItem) { throw 'missing ship manifest to save' }
  $tracked = & git -C $Repo ls-files -- godot/gen
  if ($LASTEXITCODE -ne 0 -or $tracked) { throw 'the overlay requires an untracked godot/gen folder' }
  $script:savedHadOrig = 'no'
  Invoke-UnderResetLock $owned 'save' $Pin $false $pendingReceipt $quarantineReceipt {
    $headLocked = & git -C $Repo rev-parse HEAD
    if ($LASTEXITCODE -ne 0 -or $headLocked -cne $Pin) { throw 'slot checkout changed; overlay save refused' }
    if ((Get-Item -LiteralPath $owned.HoldPath -Force -ErrorAction SilentlyContinue) -or
        ((Get-HoldClearingMarkers $owned.SlotDir).Count -gt 0)) {
      throw "cannot start overlay on $($owned.SlotDir.Name): slot already has a hold marker"
    }
    if (Get-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue) {
      throw "cannot start overlay: backup folder already exists at $backup"
    }
    $curManifest = Get-Item -LiteralPath $manifestPath -Force -ErrorAction SilentlyContinue
    if (-not $curManifest -or -not ($curManifest -is [IO.FileInfo])) { throw 'missing ship manifest to save' }
    Assert-PlainPath $curManifest
    $genItem = Get-Item -LiteralPath $gen -Force -ErrorAction SilentlyContinue
    if ($genItem) {
      Assert-PlainPath $genItem
      if (-not ($genItem -is [IO.DirectoryInfo])) { throw 'godot/gen is not a directory' }
      $script:savedHadOrig = 'yes'
    } else {
      $script:savedHadOrig = 'no'
    }
    New-Item -ItemType Directory -Path $backup | Out-Null
    Copy-Item -LiteralPath $curManifest.FullName -Destination (Join-Path $backup 'manifest.json')
    [IO.File]::WriteAllText($hadOriginalGenFile, "$($script:savedHadOrig)|$Pin", $utf8NoBom)
    $pendingText = New-PendingHoldText $owned $Pin $backup
    $pendingBytes = $utf8NoBom.GetBytes($pendingText)
    $stream = [IO.File]::Open($owned.HoldPath, 'CreateNew', 'Write', 'Read')
    try {
      $stream.Write($pendingBytes, 0, $pendingBytes.Length)
    } finally {
      $stream.Dispose()
    }
    [IO.File]::WriteAllBytes($pendingReceipt, $pendingBytes)
    if ($script:savedHadOrig -eq 'yes') {
      $genNow = Get-Item -LiteralPath $gen -Force
      Assert-PlainPath $genNow
      if (-not ($genNow -is [IO.DirectoryInfo])) { throw 'godot/gen is not a directory' }
      [IO.Directory]::Move($gen, $oldGen)
    }
    [IO.File]::WriteAllText($marker, $Pin, $utf8NoBom)
  }
  if ($script:savedHadOrig -eq 'yes') {
    Write-Output "overlay saved: slot gen moved to $oldGen (restore-pending hold armed)"
  } else {
    Write-Output 'overlay saved: no original slot gen to move (restore-pending hold armed)'
  }
  return
}

# Action: restore
Invoke-UnderResetLock $owned 'restore' $Pin $true $pendingReceipt $quarantineReceipt {
  $headLocked = & git -C $Repo rev-parse HEAD
  if ($LASTEXITCODE -ne 0 -or $headLocked -cne $Pin) { throw 'slot checkout changed; no files restored' }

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

  $pendingItem = Get-Item -LiteralPath $pendingReceipt -Force -ErrorAction SilentlyContinue
  $hasValidPendingReceipt = $false
  if ($pendingItem) {
    Assert-PlainPath $pendingItem
    if (-not ($pendingItem -is [IO.FileInfo])) { throw 'pending_hold.txt receipt is not a plain file' }
    $pendingText = $null
    try { $pendingText = $utf8NoBomStrict.GetString([IO.File]::ReadAllBytes($pendingReceipt)) } catch { $pendingText = $null }
    if ($null -eq $pendingText -or -not (Test-OwnedPendingHold $pendingText $owned $Pin)) {
      throw 'pending_hold.txt receipt is invalid or does not match this attempt and token; slot restore refused'
    }
    $hasValidPendingReceipt = $true
  }

  $quarantineItem = Get-Item -LiteralPath $quarantineReceipt -Force -ErrorAction SilentlyContinue
  $hasValidQuarantineReceipt = $false
  if ($quarantineItem) {
    Assert-PlainPath $quarantineItem
    if (-not ($quarantineItem -is [IO.FileInfo])) { throw 'quarantine_hold.txt receipt is not a plain file' }
    $quarantineText = $null
    try { $quarantineText = $utf8NoBomStrict.GetString([IO.File]::ReadAllBytes($quarantineReceipt)) } catch { $quarantineText = $null }
    if ($null -eq $quarantineText -or -not (Test-OwnedQuarantineHold $quarantineText $owned $Pin)) {
      throw 'quarantine_hold.txt receipt is invalid or does not match this attempt and token; slot restore refused'
    }
    $hasValidQuarantineReceipt = $true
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

  # Pre-hold no-write gate: never modify godot/gen, manifest.json, hull_table.gd, or tracked
  # import sidecars unless this attempt actually armed an overlay hold or started the overlay.
  if (-not ($markerMatches -or $hasValidPendingReceipt -or $hasValidQuarantineReceipt)) {
    throw 'refused to restore warm slot: neither overlay_started.txt nor pending_hold.txt exists for this attempt; no slot files modified'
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
    $hullPath = Join-Path $game.FullName 'render\hull_table.gd'
    $hullDir = Get-Item -LiteralPath (Split-Path -Parent $hullPath) -Force
    Assert-PlainPath $hullDir
    $hullItem = Get-Item -LiteralPath $hullPath -Force -ErrorAction SilentlyContinue
    if ($hullItem) {
      Assert-PlainPath $hullItem
      if (-not ($hullItem -is [IO.FileInfo])) { throw 'hull_table.gd path is not a plain file' }
    }
    & git -C $Repo restore --staged --worktree --source=HEAD -- godot/render/hull_table.gd
    if ($LASTEXITCODE -ne 0) {
      $restoreErrors += 'could not restore godot/render/hull_table.gd'
    }
  } catch {
    $restoreErrors += "could not restore godot/render/hull_table.gd: $($_.Exception.Message)"
  }
  try {
    & git -C $Repo restore --staged --worktree --source=HEAD -- ':(glob)godot/**/*.import'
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
  Write-Output 'overlay restored: slot gen, hull_table.gd, and ship manifest are the slot''s own again'
}
