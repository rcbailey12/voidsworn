# Only the cache namespace made by the bench and watchdog is eligible.
# Retention policy (issues 3398, 4085): unpinned import/render/stage and non-current fleet caches expire after 24 hours
# idle when no active slot lock is held; mirror main, all queue/queue_b pins (root, running, parallel, parked, dispatch,
# prepare), and the active fleet-* matching live build/godot stay protected indefinitely. Issue 4359: so do the newest
# two usable import donors of each compatibility key (engine, import settings, flags), or a quiet day would leave the
# next export to a one-hour cold import. Older ones, unusable ones and unfinished stages still expire. A donor that could
# not be read (another program holds one of its files) stays for that sweep and takes neither of the two places.
. (Join-Path $PSScriptRoot 'shared_godot_import.ps1')

function Get-QueuedSharedGodotPins($root, $mirror) {
  $pins = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  if ($mirror -and [IO.Directory]::Exists($mirror)) {
    # Issue 4085: call git.exe directly (CommandType Application) so runner_common.ps1's function Git never shadows git.
    $gitApp = Get-SharedGodotGitExe
    $main = (& $gitApp "--git-dir=$mirror" rev-parse --verify --quiet refs/heads/main | Select-Object -Last 1)
    if ($LASTEXITCODE -ne 0 -or $main -cnotmatch '\A[0-9a-f]{40}\z') { throw 'could not verify main in the mirror' }
    $null = $pins.Add($main)
  }
  foreach ($sub in @(
      'queue', 'queue/running', 'queue/parallel', 'queue/parked', 'queue/dispatch', 'queue/prepare',
      'queue_b', 'queue_b/running', 'queue_b/parallel', 'queue_b/parked', 'queue_b/dispatch', 'queue_b/prepare'
    )) {
    $path = Assert-PayloadPath $root $sub
    if (-not [IO.Directory]::Exists($path)) { continue }
    foreach ($batch in [IO.DirectoryInfo]::new($path).EnumerateFiles('*.bat')) {
      if ($batch.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked queue entry: $($batch.FullName)" }
      $source = $batch.Name + "`n" + [IO.File]::ReadAllText($batch.FullName)
      foreach ($match in [regex]::Matches($source, '(?i)(?<![a-f0-9])[a-f0-9]{7,40}(?![a-f0-9])')) { $null = $pins.Add($match.Value) }
    }
  }
  return ,$pins
}

function Assert-NoActiveSlotLocks($slotsRoot, $dryRun = $false) {
  if (-not $slotsRoot -or -not [IO.Directory]::Exists($slotsRoot)) { return }
  $slotsInfo = [IO.DirectoryInfo]::new($slotsRoot)
  if ($slotsInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked slots root: $slotsRoot" }
  foreach ($slot in $slotsInfo.EnumerateDirectories()) {
    if ($slot.Name -cnotmatch '\Aslot_(?:gpu_[0-9]+|cpu)\z') { continue }
    if ($slot.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "linked slot: $($slot.FullName)" }
    foreach ($lockName in @('.slot-lease', '.slot-reset')) {
      $lp = Join-Path $slot.FullName $lockName
      if (-not [IO.File]::Exists($lp)) { continue }
      $fs = $null
      try {
        # Dry runs probe read-only with ReadWrite share so they detect active FileShare.None leases without blocking live slots.
        if ($dryRun) { $fs = [IO.File]::Open($lp, 'Open', 'Read', 'ReadWrite') }
        else { $fs = [IO.File]::Open($lp, 'Open', 'ReadWrite', 'None') }
      }
      catch { throw "active slot lock held on $($slot.Name)/$lockName" }
      finally { if ($fs) { $fs.Dispose() } }
    }
  }
}

function Remove-SharedGodotDirAtomic($dir, $pool, $root) {
  if ($dir.Name -cnotmatch '\A\.deleting-[0-9a-f]{32}\z') {
    $quarantine = Join-Path $pool ('.deleting-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::Move($dir.FullName, $quarantine)
    $dir = Get-Item -LiteralPath $quarantine -Force
  }
  # Remove-CleanupDirectory clears the read-only attribute of what it deletes, and a checkout can have a link to the same
  # file. So the outputs go first, name by name. The two checks are its own, because this deletes before it.
  Assert-PlainDirectory $dir
  if (Cleanup-Paused $root) { throw 'PC pause is active' }
  $imported = [IO.DirectoryInfo]::new((Join-Path $dir.FullName 'imported'))
  if ($imported.Exists -and -not ($imported.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    foreach ($file in $imported.GetFiles()) { Remove-SharedLink $file.FullName }
  }
  Remove-CleanupDirectory $dir $root
}

function Assert-SharedDonorReadable($donor) {
  # Throws when a file of this donor cannot be read right now. Every byte is read, because a lock can cover any part of a
  # file. Nothing is hashed: that takes several times longer, and a starting GPU job waits only a minute for the pool.
  foreach ($folder in $donor, [IO.DirectoryInfo]::new((Join-Path $donor.FullName 'imported'))) {
    if (-not $folder.Exists -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    foreach ($file in $folder.EnumerateFiles()) {
      if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $stream = [IO.File]::OpenRead($file.FullName)
      try { $stream.CopyTo([IO.Stream]::Null) } finally { $stream.Dispose() }
    }
  }
}

function Get-RetainedSharedDonors($pool, $compat) {
  # The caller holds the pool lock. A donor that fails its own manifest never takes a place. When older donors are about
  # to go on the strength of these two, their outputs are hashed as well; otherwise the manifest check is enough.
  # The answer also names every donor that cannot be read right now, wherever it stands: it stays for this sweep, takes
  # neither place, and nothing older goes on its account.
  $retained = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  # Scan both name lengths together, but count the two warm places separately for each full key.
  $prefix = $compat.Substring(0,16)
  $donors = @([IO.DirectoryInfo]::new($pool).GetDirectories("import-*-$prefix*") | Where-Object {
    $_.Name -cmatch $script:sharedDonorPattern -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
  } | Sort-Object @{ Expression = 'LastWriteTimeUtc'; Descending = $true }, Name)
  $usable = @{}
  foreach ($donor in $donors) {
    try {
      try { $index = Read-SharedDonorIndex $donor.FullName } catch {
        if (Test-SharedReadError $_.Exception) { throw }
        # A broken index cannot tell us which pair came before it. Still protect held outputs behind a full pair.
        if ($usable.ContainsValue(2)) { Assert-SharedDonorReadable $donor }
        Log "shared Godot donor $($donor.Name) is not kept warm: unusable manifest: $($_.Exception.Message)"
        continue
      }
      # Both places are taken. This one may go, unless somebody is using it.
      if ($usable[$index.Compat] -eq 2) { Assert-SharedDonorReadable $donor; continue }
      $problem = Get-SharedDonorProblem $donor.FullName -StructureOnly:($donors.Count -le 2) -Index $index
    } catch {
      Log "shared Godot donor $($donor.Name) stays for this sweep, it could not be read: $($_.Exception.Message)"
      $null = $retained.Add($donor.Name)
      continue
    }
    if ($problem) { Log "shared Godot donor $($donor.Name) is not kept warm: $problem"; continue }
    $null = $retained.Add($donor.Name)
    $usable[$index.Compat]++
  }
  return ,$retained
}

function Clear-SharedGodotCache($root, $mirror, $now, $dryRun) {
  $gate = $null
  try {
    $pool = Get-SharedImportRoot $root
    if (-not [IO.Directory]::Exists($pool)) { return }
    Assert-NoActiveSlotLocks (Assert-PayloadPath $root 'slots') $dryRun
    $lockPath = Assert-PayloadPath $pool '.lock'
    if (-not $dryRun) { $gate = Open-PayloadLock $pool 0 }
    elseif ([IO.File]::Exists($lockPath)) { $gate = [IO.File]::Open($lockPath, 'Open', 'Read', 'None') }
    $pins = Get-QueuedSharedGodotPins $root $mirror
    $fleet = Get-SharedFleetIdentity (Assert-PayloadPath $root 'build/godot')
    $hasGpuStep = [bool](Get-Command Step-JanitorGpu -ErrorAction SilentlyContinue)
    $retained = @{}
    foreach ($dir in [IO.DirectoryInfo]::new($pool).EnumerateDirectories()) {
      if ($hasGpuStep) { Step-JanitorGpu }
      if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($dir.Name -cmatch '\A\.deleting-[0-9a-f]{32}\z') {
        try {
          if (Get-BoardKeepReason $dir.FullName) { continue }
          if (Cleanup-Paused $root) { return }
          $stats = Measure-CleanupDirectory $dir -Snapshot:(-not $dryRun)
          if (-not $dryRun) {
            Assert-NoActiveSlotLocks (Assert-PayloadPath $root 'slots') $false
            Assert-NoProcessUses $dir (Get-CommandLines)
            Remove-SharedGodotDirAtomic $dir $pool $root
          }
          Add-WouldFree $stats
          Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) interrupted shared Godot delete $($dir.Name): $(Format-CleanupSize $stats)"
        } catch { Log "kept interrupted shared Godot delete $($dir.Name): $($_.Exception.Message)" }
        continue
      }
      if ($dir.Name -cnotmatch $script:sharedDonorPattern -and
          $dir.Name -cnotmatch '\A(?:(?:import|render|stage)-([0-9a-f]{40})-[0-9a-f]{32,64}|fleet-(?:[0-9a-f]{64}|stage-[0-9a-f]{32}))\z') { continue }
      $pin = $Matches[1]
      if ($dir.LastWriteTimeUtc -gt $now.AddDays(-1)) { continue }
      if ($fleet -and $dir.Name -ceq "fleet-$fleet") { continue }
      if ($pin -and ($pins | Where-Object { $pin.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })) { continue }
      try {
        if (Get-BoardKeepReason $dir.FullName) { continue }
        if (Cleanup-Paused $root) { return }
        if ($dir.Name -cmatch $script:sharedDonorPattern) {
          $compat = $Matches[2]
          $prefix = $compat.Substring(0,16)
          if (-not $retained.ContainsKey($prefix)) { $retained[$prefix] = Get-RetainedSharedDonors $pool $compat }
          if ($retained[$prefix].Contains($dir.Name)) { continue }
        }
        $stats = Measure-CleanupDirectory $dir -Snapshot:(-not $dryRun)
        if ($stats.Latest -gt $now.AddDays(-1)) { continue }
        if (-not $dryRun) {
          Assert-NoActiveSlotLocks (Assert-PayloadPath $root 'slots') $false
          Assert-NoProcessUses $dir (Get-CommandLines)
          Assert-CleanupSnapshot $dir $stats
          if ($pin -and ((Get-QueuedSharedGodotPins $root $mirror) | Where-Object { $pin.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })) { continue }
          $liveFleet = Get-SharedFleetIdentity (Assert-PayloadPath $root 'build/godot')
          if ($liveFleet -and $dir.Name -ceq "fleet-$liveFleet") { continue }
          $script:boardKeep = Read-JanitorKeepList
          if (Get-BoardKeepReason $dir.FullName) { continue }
          Remove-SharedGodotDirAtomic $dir $pool $root
        }
        Add-WouldFree $stats
        Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) shared Godot cache $($dir.Name): $(Format-CleanupSize $stats)"
      } catch { Log "kept shared Godot cache $($dir.Name): $($_.Exception.Message)" }
    }
  } catch { Log "kept shared Godot cache: $($_.Exception.Message)" }
  finally { if ($gate) { $gate.Dispose() } }
}
