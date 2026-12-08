# Only the cache namespace made by the bench and watchdog is eligible. Queue pins keep their seed past the grace period.
. (Join-Path $PSScriptRoot 'shared_godot_import.ps1')

function Get-QueuedSharedGodotPins($root, $mirror) {
  $pins = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  if ($mirror -and [IO.Directory]::Exists($mirror)) {
    $main = & git "--git-dir=$mirror" rev-parse --verify --quiet refs/heads/main
    if ($LASTEXITCODE -ne 0) { throw 'could not verify main in the mirror' }
    $null = $pins.Add($main)
  }
  foreach ($sub in 'queue', 'queue/running', 'queue/parallel') {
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

function Clear-SharedGodotCache($root, $mirror, $now, $dryRun) {
  $gate = $null
  try {
    $pool = Get-SharedImportRoot $root
    if (-not [IO.Directory]::Exists($pool)) { return }
    $lockPath = Assert-PayloadPath $pool '.lock'
    if (-not $dryRun) { $gate = Open-PayloadLock $pool 0 }
    elseif ([IO.File]::Exists($lockPath)) { $gate = [IO.File]::Open($lockPath, 'Open', 'Read', 'None') }
    $pins = Get-QueuedSharedGodotPins $root $mirror
    $fleet = Get-SharedFleetIdentity (Assert-PayloadPath $root 'build/godot')
    foreach ($dir in [IO.DirectoryInfo]::new($pool).EnumerateDirectories()) {
      if ($dir.Name -cnotmatch '\A(?:(?:import|render|stage)-([0-9a-f]{40})-[0-9a-f]{32,64}|fleet-(?:[0-9a-f]{64}|stage-[0-9a-f]{32}))\z') { continue }
      $pin = $Matches[1]
      if ($dir.LastWriteTimeUtc -gt $now.AddDays(-1)) { continue }
      if ($fleet -and $dir.Name -ceq "fleet-$fleet") { continue }
      if ($pin -and ($pins | Where-Object { $pin.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })) { continue }
      try {
        if (Get-BoardKeepReason $dir.FullName) { continue }
        if (Cleanup-Paused $root) { return }
        $stats = Measure-CleanupDirectory $dir -Snapshot:(-not $dryRun)
        if ($stats.Latest -gt $now.AddDays(-1)) { continue }
        if (-not $dryRun) {
          Assert-NoProcessUses $dir (Get-CommandLines)
          Assert-CleanupSnapshot $dir $stats
          if ($pin -and ((Get-QueuedSharedGodotPins $root $mirror) | Where-Object { $pin.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })) { continue }
          $script:boardKeep = Read-JanitorKeepList
          if (Get-BoardKeepReason $dir.FullName) { continue }
          Remove-CleanupDirectory $dir $root
        }
        Add-WouldFree $stats
        Log "$(if ($dryRun) { 'would remove' } else { 'removed' }) shared Godot cache $($dir.Name): $(Format-CleanupSize $stats)"
      } catch { Log "kept shared Godot cache $($dir.Name): $($_.Exception.Message)" }
    }
  } catch { Log "kept shared Godot cache: $($_.Exception.Message)" }
  finally { if ($gate) { $gate.Dispose() } }
}
