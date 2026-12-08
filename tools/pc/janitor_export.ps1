# Issue 3076 (Dec 6 2026): build\export-candidate-* folders (about 7.8 GB each) piled up after failed or skipped exports, and
# every promote leaves one more build\export-previous-*. g2_export.bat runs this right after a successful promote
# (janitor --after-export), and every janitor run repeats it as a backstop.
# Issue 3395 (Dec 8 2026): also clear build\export-<issue>-<hex> test exports older than 3 hours once a receipt or log
# names a 40-hex commit confirmed on GitHub, keeping the newest proven test export per issue. The folder name alone is never proof.
# Kept: the live build\export, the newest export-previous (the rollback), the candidate just built and, in the janitor pass,
# the newest candidate; the newest proven test export per issue and any test export without GitHub-confirmed proof; any folder
# with a KEEP_*.txt naming an open issue (or naming none, or when GitHub cannot answer), anything on janitor_keep.txt,
# anything a running process, queued job or live waiter names, and anything written in the last 3 hours (an export that
# is still running). The promote lock is held throughout, so no promote moves a folder while this decides.
$exportBusyHours = 3
$testExportNamePattern = '\Aexport-([1-9][0-9]*)-([0-9a-f]{7,40})\z'
$testExportDirectReceiptPattern = '\A(?:(?:export_receipt|receipt|export_log|g2_export_log|commit|repo_commit|build_info)\.(?:txt|log|json)|export[^/\\]*\.log)\z'
$testExportJobLogPattern = '\A(?:g2_export_log|export_call|export_receipt|receipt|status|result|export[^/\\]*)\.(?:txt|log|json)\z'
function Get-ExportStamp($dir) {
  $pck = Get-Item -LiteralPath (Join-Path $dir.FullName 'Voidsworn.pck') -Force -ErrorAction SilentlyContinue
  if ($pck -is [IO.FileInfo]) { return $pck.LastWriteTimeUtc }
  return $dir.LastWriteTimeUtc
}
function Get-ExportKeepReason($dir) {
  $notes = @($dir.EnumerateFiles('KEEP_*.txt'))
  if (-not $notes.Count) { return '' }
  $issues = @(foreach ($note in $notes) {
    $text = $note.Name + "`n" + [IO.File]::ReadAllText($note.FullName)
    foreach ($m in [regex]::Matches($text, '(?i)(?:\bKEEP_|#|\bissue\s*#?\s*)([1-9][0-9]{0,6})\b')) { $m.Groups[1].Value }
  }) | Select-Object -Unique
  if (-not @($issues).Count) { return 'a KEEP note names no issue' }
  foreach ($n in $issues) {
    try { $issue = Require-Gh 'GET' "issues/$n" }
    catch { return "a KEEP note names issue #$n and GitHub could not confirm it closed" }
    if ($issue.state -cne 'closed') { return "a KEEP note names open issue #$n" }
  }
  return ''
}
function Read-ExportPlainText($file) {
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return '' }
  Assert-PlainDirectory $file.Directory
  if ($file.Length -le 0 -or $file.Length -gt 10MB) { return '' }
  return [IO.File]::ReadAllText($file.FullName)
}
function Select-ExportPinsMatchingHex($text, $hex) {
  if (-not $text) { return @() }
  return @(foreach ($m in [regex]::Matches($text, '(?<![0-9a-f])([0-9a-f]{40})(?![0-9a-f])')) {
    $sha = $m.Groups[1].Value
    if ($sha.StartsWith($hex, [StringComparison]::Ordinal)) { $sha }
  }) | Select-Object -Unique
}
function Test-ExportLogNamesFolder($text, $folderName) {
  if (-not $text) { return $false }
  $needle = '(?i)(?:^|[^a-z0-9_.-])(?:build/)?' + [regex]::Escape($folderName) + '(?=$|[^a-z0-9_.-])'
  foreach ($line in ($text -split '\r?\n')) {
    $norm = $line.Replace('\', '/')
    if ($norm -match $needle -and $norm -notmatch '(?i)\b(?:FAIL:|already exists)\b') { return $true }
  }
  return $false
}
function Read-ExportScopePins($scope, $hex) {
  $pins = @()
  foreach ($name in 'repo_commit.txt','checkouts.txt','slots.txt') {
    $item = Get-Item -LiteralPath (Join-Path $scope.FullName $name) -Force -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    $text = Read-ExportPlainText $item
    if (-not $text) { continue }
    $pattern = switch ($name) {
      'repo_commit.txt' { '\A([0-9a-f]{40})\z' }
      'checkouts.txt' { '\A[A-Za-z0-9_-]{1,40} ([0-9a-f]{40})\z' }
      'slots.txt' { '\A[A-Za-z0-9_-]{1,40} ([0-9a-f]{40}) .+\z' }
    }
    foreach ($line in ($text.Trim() -split '\r?\n')) {
      $trimmed = $line.Trim()
      if ($trimmed -cmatch $pattern -and $Matches[1].StartsWith($hex, [StringComparison]::Ordinal)) {
        $pins += $Matches[1]
      }
    }
  }
  return @($pins | Select-Object -Unique)
}
function Find-TestExportPins($pcRoot, $dir, $issue, $hex) {
  $pins = @()
  foreach ($file in @($dir.EnumerateFiles())) {
    if ($file.Name -notmatch $testExportDirectReceiptPattern) { continue }
    try {
      $text = Read-ExportPlainText $file
      $pins += @(Select-ExportPinsMatchingHex $text $hex)
    } catch {}
  }
  $rootDir = Get-Item -LiteralPath $pcRoot -Force -ErrorAction SilentlyContinue
  if ($rootDir -is [IO.DirectoryInfo] -and -not ($rootDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    $jobPattern = '(?i)\A(?:opus|job|exe|relay_stage_)[a-z0-9_-]*?(?<![0-9])' + [regex]::Escape($issue) + '(?![0-9])'
    foreach ($jobHome in @($rootDir.EnumerateDirectories())) {
      if ($jobHome.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($jobHome.Name -notmatch $jobPattern) { continue }
      try {
        Assert-PlainDirectory $jobHome
        $attempts = @($jobHome.EnumerateDirectories('out_*') |
          Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -cmatch '\Aout_\d{8}_\d{6}_\d+\z' })
        foreach ($scope in (@($jobHome) + $attempts)) {
          $logDirs = @($scope)
          $exeDir = Get-Item -LiteralPath (Join-Path $scope.FullName 'exe') -Force -ErrorAction SilentlyContinue
          if ($exeDir -is [IO.DirectoryInfo] -and -not ($exeDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $logDirs += $exeDir
          }
          $namedHere = $false
          foreach ($logDir in $logDirs) {
            foreach ($file in @($logDir.EnumerateFiles())) {
              if ($file.Name -notmatch $testExportJobLogPattern) { continue }
              $text = Read-ExportPlainText $file
              if (Test-ExportLogNamesFolder $text $dir.Name) {
                $namedHere = $true
                $pins += @(Select-ExportPinsMatchingHex $text $hex)
              }
            }
          }
          if ($namedHere) {
            $pins += @(Read-ExportScopePins $scope $hex)
          }
        }
      } catch {}
    }
    $shotsLog = Get-Item -LiteralPath (Join-Path $pcRoot 'shots/g2_export_log.txt') -Force -ErrorAction SilentlyContinue
    if ($shotsLog) {
      try {
        $text = Read-ExportPlainText $shotsLog
        if (Test-ExportLogNamesFolder $text $dir.Name) {
          $pins += @(Select-ExportPinsMatchingHex $text $hex)
        }
      } catch {}
    }
  }
  return @($pins | Select-Object -Unique)
}
function Confirm-TestExportPin($pins, $mirror, $dryRun, [ref]$tipsRef, [ref]$tipFailureRef) {
  if (-not @($pins).Count) { throw 'no receipt or log names a pinned commit' }
  if ($null -eq $tipsRef.Value -and -not $tipFailureRef.Value) {
    try { $tipsRef.Value = Get-CleanupPublishedTips 'test export commits' }
    catch { $tipFailureRef.Value = $_.Exception.Message }
  }
  if ($tipFailureRef.Value) { throw $tipFailureRef.Value }
  $tips = $tipsRef.Value
  foreach ($pin in $pins) {
    if (Test-CleanupPublishedCommit $pin $tips @()) { return $pin }
  }
  if ($mirror -and (Test-Path -LiteralPath $mirror -PathType Container)) {
    Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
    if (-not (Test-Path -LiteralPath (Join-Path $mirror 'info/grafts'))) {
      $mirrorLock = $null
      try {
        if (-not $dryRun) { $mirrorLock = Open-CleanupLock "$mirror.lock" }
        foreach ($pin in $pins) {
          if (Test-CleanupPublishedCommit $pin $tips @($mirror)) { return $pin }
        }
      } finally { if ($mirrorLock) { $mirrorLock.Dispose() } }
    }
  }
  throw "pinned commit $($pins[0]) is not confirmed on GitHub"
}
function Clear-ExportFolders($build, $justBuilt, $dryRun, $now) {
  $lock = $null
  try {
    $buildDir = Get-Item -LiteralPath $build -Force -ErrorAction SilentlyContinue
    if ($buildDir -isnot [IO.DirectoryInfo]) { return }
    Assert-PlainDirectory $buildDir
    $pcRoot = Split-Path -Parent $buildDir.FullName
    if (-not $dryRun) {
      # The same lock g2_export.bat holds while it swaps build\export and export-previous-<id>.
      try { $lock = [IO.File]::Open((Join-Path $buildDir.FullName 'export-promote.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
      catch { Log 'old exports kept: an export is promoting right now'; return }
    }
    $candidates = @($buildDir.EnumerateDirectories('export-candidate-*') |
      Where-Object { $_.Name -cmatch '\Aexport-candidate-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' })
    $previous = @($buildDir.EnumerateDirectories('export-previous-*') |
      Where-Object { $_.Name -cmatch '\Aexport-previous-[A-Za-z0-9_-]+\z' })
    $testExports = @($buildDir.EnumerateDirectories('export-*') |
      Where-Object { $_.Name -cmatch $testExportNamePattern })
    $spared = @()
    $spared += @($previous | Sort-Object { Get-ExportStamp $_ } -Descending | Select-Object -First 1)
    if (-not $justBuilt) { $spared += @($candidates | Sort-Object { Get-ExportStamp $_ } -Descending | Select-Object -First 1) }
    $spared = @($spared | Where-Object { $_ } | ForEach-Object { $_.FullName })
    $processes = Get-CommandLines
    foreach ($dir in @($candidates) + @($previous)) {
      if ($spared -contains $dir.FullName -or $dir.Name -ceq $justBuilt) { continue }
      $size = 'size unavailable'
      try {
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
        $listed = Get-BoardKeepReason $dir.FullName
        if ($listed) { throw $listed }
        $keep = Get-ExportKeepReason $dir
        if ($keep) { throw $keep }
        Assert-NoProcessUses $dir $processes
        Assert-NoCleanupScriptReference $pcRoot @($dir) @($buildDir.FullName) $processes
        $stats = Measure-CleanupDirectory $dir
        $size = Format-CleanupSize $stats
        if ($stats.Latest -gt $now.AddHours(-$exportBusyHours)) { throw "written in the last $exportBusyHours hours (an export may still be using it)" }
        if (-not $dryRun) {
          if (Cleanup-Paused) { throw 'PC pause is active' }
          Assert-NoLinkedChildren $dir.FullName
          Remove-CleanupDirectory $dir
        }
        Add-WouldFree $stats
        Log "old export $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($size)"
      } catch {
        if (-not (Test-Path -LiteralPath $dir.FullName)) { Log "old export gone during the scan: $($dir.FullName)"; continue }
        Log "old export $(if ($dryRun) { 'would keep' } else { 'kept' }): $($dir.FullName) ($size; $($_.Exception.Message))"
      }
    }
    if ($testExports.Count) {
      $mirror = Repo-Mirror
      $tips = $null; $tipFailure = ''
      $proven = @()
      foreach ($dir in ($testExports | Sort-Object Name)) {
        if ($dir.Name -cnotmatch $testExportNamePattern) { continue }
        $issue = $Matches[1]; $hex = $Matches[2]
        $size = 'size unavailable'
        try {
          if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
          $pins = @(Find-TestExportPins $pcRoot $dir $issue $hex)
          $confirmed = Confirm-TestExportPin $pins $mirror $dryRun ([ref]$tips) ([ref]$tipFailure)
          $proven += [pscustomobject]@{ Dir = $dir; Issue = $issue; Pin = $confirmed; Stamp = (Get-ExportStamp $dir) }
        } catch {
          if (-not (Test-Path -LiteralPath $dir.FullName)) { Log "old export gone during the scan: $($dir.FullName)"; continue }
          Log "old export $(if ($dryRun) { 'would keep' } else { 'kept' }): $($dir.FullName) ($size; $($_.Exception.Message))"
        }
      }
      $sparedTests = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
      foreach ($group in ($proven | Group-Object Issue)) {
        $newest = $group.Group | Sort-Object @{Expression={$_.Stamp}; Descending=$true}, @{Expression={$_.Dir.Name}; Descending=$true} | Select-Object -First 1
        if ($newest) { $null = $sparedTests.Add($newest.Dir.FullName) }
      }
      foreach ($row in $proven) {
        $dir = $row.Dir
        if ($sparedTests.Contains($dir.FullName)) {
          Log "old export $(if ($dryRun) { 'would keep' } else { 'kept' }): $($dir.FullName) (newest proven test export for issue #$($row.Issue))"
          continue
        }
        $size = 'size unavailable'
        try {
          if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
          $listed = Get-BoardKeepReason $dir.FullName
          if ($listed) { throw $listed }
          $keep = Get-ExportKeepReason $dir
          if ($keep) { throw $keep }
          Assert-NoProcessUses $dir $processes
          Assert-NoCleanupScriptReference $pcRoot @($dir) @($buildDir.FullName) $processes
          $stats = Measure-CleanupDirectory $dir
          $size = Format-CleanupSize $stats
          if ($stats.Latest -gt $now.AddHours(-$exportBusyHours)) { throw "written in the last $exportBusyHours hours (an export may still be using it)" }
          if (-not $dryRun) {
            if (Cleanup-Paused) { throw 'PC pause is active' }
            $script:boardKeep = Read-JanitorKeepList
            $listed = Get-BoardKeepReason $dir.FullName
            if ($listed) { throw $listed }
            $keep = Get-ExportKeepReason $dir
            if ($keep) { throw $keep }
            $freshProcesses = Get-CommandLines
            Assert-NoProcessUses $dir $freshProcesses
            Assert-NoCleanupScriptReference $pcRoot @($dir) @($buildDir.FullName) $freshProcesses
            Assert-NoLinkedChildren $dir.FullName
            Remove-CleanupDirectory $dir
          }
          Add-WouldFree $stats
          Log "old export $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($size; test export for issue #$($row.Issue), commit $($row.Pin) confirmed on GitHub)"
        } catch {
          if (-not (Test-Path -LiteralPath $dir.FullName)) { Log "old export gone during the scan: $($dir.FullName)"; continue }
          Log "old export $(if ($dryRun) { 'would keep' } else { 'kept' }): $($dir.FullName) ($size; $($_.Exception.Message))"
        }
      }
    }
  } catch { Log "old exports kept: $($_.Exception.Message)" }
  finally { if ($lock) { $lock.Dispose() } }
}
