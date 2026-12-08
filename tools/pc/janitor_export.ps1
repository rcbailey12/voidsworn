# Issue 3076 (Dec 6 2026), plus old build\export-<issue>-<sha8> test exports (Dec 8): build\export-candidate-* folders (about 7.8 GB each) piled up after failed or skipped exports, and
# every promote leaves one more build\export-previous-*. g2_export.bat runs this right after a successful promote
# (janitor --after-export), and every janitor run repeats it as a backstop.
# Kept: the live build\export, the newest export-previous (the rollback), the candidate just built and, in the janitor pass,
# the newest candidate; any folder with a KEEP_*.txt naming an open issue (or naming none, or when GitHub cannot answer),
# anything on janitor_keep.txt, anything a running process names, and anything written in the last 3 hours (an export that
# is still running). The promote lock is held throughout, so no promote moves a folder while this decides.
$exportBusyHours = 3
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
function Clear-ExportFolders($build, $justBuilt, $dryRun, $now) {
  $lock = $null
  try {
    $buildDir = Get-Item -LiteralPath $build -Force -ErrorAction SilentlyContinue
    if ($buildDir -isnot [IO.DirectoryInfo]) { return }
    Assert-PlainDirectory $buildDir
    if (-not $dryRun) {
      # The same lock g2_export.bat holds while it swaps build\export and export-previous-<id>.
      try { $lock = [IO.File]::Open((Join-Path $buildDir.FullName 'export-promote.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
      catch { Log 'old exports kept: an export is promoting right now'; return }
    }
    $candidates = @($buildDir.EnumerateDirectories('export-candidate-*') |
      Where-Object { $_.Name -cmatch '\Aexport-candidate-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' })
    $previous = @($buildDir.EnumerateDirectories('export-previous-*') |
      Where-Object { $_.Name -cmatch '\Aexport-previous-[A-Za-z0-9_-]+\z' })
    # Issue 3055 test exports (G2_EXPORT_TO, retired by PR 3386): build\export-<issue>-<first 8 of the commit>. Never the
    # live export or a rollback; the same keep, process and 3-hour rules apply, and no newest one is spared.
    $tests = @($buildDir.EnumerateDirectories('export-*') |
      Where-Object { $_.Name -cmatch '\Aexport-[1-9][0-9]{0,5}-[0-9a-f]{8}\z' })
    $spared = @()
    $spared += @($previous | Sort-Object { Get-ExportStamp $_ } -Descending | Select-Object -First 1)
    if (-not $justBuilt) { $spared += @($candidates | Sort-Object { Get-ExportStamp $_ } -Descending | Select-Object -First 1) }
    $spared = @($spared | Where-Object { $_ } | ForEach-Object { $_.FullName })
    $processes = Get-CommandLines
    foreach ($dir in @($candidates) + @($previous) + @($tests)) {
      if ($spared -contains $dir.FullName -or $dir.Name -ceq $justBuilt) { continue }
      $size = 'size unavailable'
      try {
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'a linked folder is never entered' }
        $listed = Get-BoardKeepReason $dir.FullName
        if ($listed) { throw $listed }
        $keep = Get-ExportKeepReason $dir
        if ($keep) { throw $keep }
        Assert-NoProcessUses $dir $processes
        $stats = Measure-CleanupDirectory $dir
        $size = Format-CleanupSize $stats
        if ($stats.Latest -gt $now.AddHours(-$exportBusyHours)) { throw "written in the last $exportBusyHours hours (an export may still be using it)" }
        if (-not $dryRun) {
          if (Cleanup-Paused) { throw 'PC pause is active' }
          Remove-CleanupDirectory $dir
        }
        Add-WouldFree $stats
        Log "old export $(if ($dryRun) { 'would remove' } else { 'removed' }): $($dir.FullName) ($size)"
      } catch {
        if (-not (Test-Path -LiteralPath $dir.FullName)) { Log "old export gone during the scan: $($dir.FullName)"; continue }
        Log "old export $(if ($dryRun) { 'would keep' } else { 'kept' }): $($dir.FullName) ($size; $($_.Exception.Message))"
      }
    }
  } catch { Log "old exports kept: $($_.Exception.Message)" }
  finally { if ($lock) { $lock.Dispose() } }
}
