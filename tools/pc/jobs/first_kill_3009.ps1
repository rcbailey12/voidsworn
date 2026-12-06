# Issue 3009: reads bench3009_first_kill.bat's scene_gate traces (mode deaths, 3 sessions per side) and prints, per side and
# session, the worst frame from the first kill (a frigate, measured frame 144) up to the second kill, the kill frame and the
# vapour frame with their effect sections (ms), then a VERDICT line: the after side meets the target when no frame of the
# first kill is over 33 ms in all three sessions.
# The first kill is the first row whose "killed" field names a Frigate (scene_gate marks only a dispatched kill; Artoo on
# PR 3017). Old traces without that field (the before side) fall back to the "death" marker and are labelled "scheduled".
# Exit 0: PASS. Exit 2: FAIL (a first-kill frame over the limit on the after side). Exit 1: a trace is missing, unreadable,
# or the after side has no dispatched frigate kill.
param([Parameter(Mandatory = $true)][string]$Out, [double]$Limit = 33.0)
$ErrorActionPreference = 'Stop'
$named = @('death', 'power_down', 'power:template', 'power:template_late', 'power:copy', 'power:assign', 'L:l_death_vapour',
  'L:l_break_up', 'split:pop')
$verdictOk = $true
$missing = $false
foreach ($side in @('before', 'after')) {
  $dir = Join-Path $Out "${side}_1"
  foreach ($s in 1..3) {
    $path = Join-Path $dir "trace_deaths_s$s.json"
    if (-not (Test-Path -LiteralPath $path)) { "$side s$s MISSING $path"; $missing = $true; continue }
    # PowerShell 5.1 hands a JSON array down the pipe as one object; assign it first, then enumerate it.
    $doc = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    $rows = @($doc | ForEach-Object { $_ })
    $named_kills = $rows.Count -gt 0 -and $null -ne $rows[0].PSObject.Properties['killed']
    if ($named_kills) {
      $first = @($rows | Where-Object { "$($_.killed)" -like '*:Frigate' }) | Select-Object -First 1
      $how = "dispatched $($first.killed)"
    } else {
      if ($side -eq 'after') { "$side s$s trace has no killed field (old scene_gate?)"; $missing = $true; continue }
      $first = @($rows | Where-Object { $_.death }) | Select-Object -First 1
      $how = 'scheduled (old trace)'
    }
    if ($null -eq $first) { "$side s$s has no frigate kill in its trace"; $missing = $true; continue }
    $k0 = [int]$first.i
    $next = @($rows | Where-Object { $_.death -and [int]$_.i -gt $k0 }) | Select-Object -First 1
    $k1 = if ($null -ne $next) { [int]$next.i } else { [int]$rows[-1].i + 1 }
    $window = @($rows | Where-Object { $_.i -ge $k0 -and $_.i -lt $k1 })
    $worst = $window | Sort-Object { [double]$_.frame } -Descending | Select-Object -First 3
    $over = @($window | Where-Object { [double]$_.frame -gt $Limit }).Count
    if ($side -eq 'after' -and $over -gt 0) { $verdictOk = $false }
    "{0} s{1}: first kill ({6}) at frame {2}, worst {3:N2} ms, frames over {4} ms: {5}" -f $side, $s, $k0, [double]$worst[0].frame, $Limit, $over, $how
    foreach ($r in $worst) {
      $parts = @()
      foreach ($n in $named) {
        $v = $r.fx.PSObject.Properties[$n]
        if ($v) { $parts += ('{0} {1:N2}' -f $n, [double]$v.Value) }
      }
      $pipes = ($r.pipes.PSObject.Properties | ForEach-Object { "$($_.Name) $($_.Value)" }) -join ', '
      "  frame {0} (+{1}): {2:N2} ms; {3}; pipelines: {4}" -f $r.i, ($r.i - $k0), [double]$r.frame, ($parts -join ', '), $pipes
    }
  }
}
if ($missing) { 'VERDICT: INCOMPLETE (a trace is missing)'; exit 1 }
if ($verdictOk) { "VERDICT: PASS, no first-kill frame over $Limit ms in the 3 after sessions"; exit 0 }
"VERDICT: FAIL, a first-kill frame over $Limit ms in the after sessions"
exit 2
