# Issue 3009: reads bench3009_first_kill.bat's scene_gate traces (mode deaths, 3 sessions per side) and prints, per side and
# session, the worst frame from the first kill (a frigate, measured frame 144) up to the second kill, the kill frame and the
# vapour frame with their effect sections (ms), then a VERDICT line: the after side meets the target when no frame of the
# first kill is over 33 ms in all three sessions. Exit 1 only when a trace is missing or unreadable.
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
    $kills = @($rows | Where-Object { $_.death })
    if ($kills.Count -lt 2) { "$side s$s has $($kills.Count) kill frames, expected 3"; $missing = $true; continue }
    $k0 = [int]$kills[0].i
    $k1 = [int]$kills[1].i
    $window = @($rows | Where-Object { $_.i -ge $k0 -and $_.i -lt $k1 })
    $worst = $window | Sort-Object { [double]$_.frame } -Descending | Select-Object -First 3
    $over = @($window | Where-Object { [double]$_.frame -gt $Limit }).Count
    if ($side -eq 'after' -and $over -gt 0) { $verdictOk = $false }
    "{0} s{1}: first kill at frame {2}, worst {3:N2} ms, frames over {4} ms: {5}" -f $side, $s, $k0, [double]$worst[0].frame, $Limit, $over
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
if ($verdictOk) { "VERDICT: PASS, no first-kill frame over $Limit ms in the 3 after sessions" }
else { "VERDICT: FAIL, a first-kill frame over $Limit ms in the after sessions" }
exit 0
