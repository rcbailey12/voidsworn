# Refs #1502 run 2. Checks one fresh look bench sky_hdr run, then copies it to its own review folder.
# Fails unless: the summary names this commit; both skies have both arms; the RGBA8 arm bound and baked RGBA8 and the
# RGBA16F arm bound and baked RGBA16F; each cold read was a real bake and each warm read a disk load (the baker's own
# source word, not a second bake after a failed save); every time is above zero; all eight frames were written after
# the job started. Never deletes anything.
param([Parameter(Mandatory)][string]$Run, [Parameter(Mandatory)][string]$Commit,
  [Parameter(Mandatory)][string]$Since, [Parameter(Mandatory)][string]$Dest)
$ErrorActionPreference = 'Stop'
$start = [datetime]::ParseExact($Since, 'yyyyMMdd_HHmmss', $null)
$summaryPath = Join-Path $Run 'summary.json'
if (-not (Test-Path -LiteralPath $summaryPath)) { Write-Output "FAILED: no $summaryPath"; exit 1 }
$s = Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json
$bad = @()
# look_bench.bat passes the 8-character short sha as --commit.
if (-not $s.commit -or $s.commit.Length -lt 8 -or -not $Commit.StartsWith([string]$s.commit)) { $bad += "summary commit '$($s.commit)' is not $Commit" }
if ((Get-Item -LiteralPath $summaryPath).LastWriteTime -lt $start) { $bad += 'summary.json is older than this job' }
$want = @{ rgba8 = 5; rgba16f = 15 }   # Image.FORMAT_RGBA8, Image.FORMAT_RGBAH
$files = @()
foreach ($sky in 'nebula_storm', 'deep_storm') {
  foreach ($arm in 'rgba8', 'rgba16f') {
    $row = $s.rows."$($sky)_$($arm)"
    if (-not $row) { $bad += "no row $($sky)_$($arm)"; continue }
    if ([int]$row.battle_bound_format -ne $want[$arm]) { $bad += "$sky $arm battle bound format $($row.battle_bound_format), want $($want[$arm])" }
    if ([int]$row.format -ne $want[$arm]) { $bad += "$sky $arm baked format $($row.format), want $($want[$arm])" }
    if ([double]$row.cold_bake_ms -le 0) { $bad += "$sky $arm has no cold bake time" }
    if ([double]$row.warm_disk_load_ms -le 0) { $bad += "$sky $arm has no warm load time" }
    $wantWarm = @{ rgba8 = 'loaded'; rgba16f = 'loaded RGBA16F' }[$arm]
    if ($row.cold_source -ne 'baked') { $bad += "$sky $arm cold read was '$($row.cold_source)', not a bake" }
    if ($row.warm_source -ne $wantWarm) { $bad += "$sky $arm warm read was '$($row.warm_source)', not '$wantWarm' from disk" }
    foreach ($cam in 26, 170) {
      $f = Join-Path $Run "$($sky)_$($arm)_c$cam.png"
      if (-not (Test-Path -LiteralPath $f)) { $bad += "missing $f"; continue }
      if ((Get-Item -LiteralPath $f).LastWriteTime -lt $start) { $bad += "$f is older than this job" }
      $files += $f
    }
  }
}
if ($bad.Count) { $bad | ForEach-Object { Write-Output "FAILED: $_" }; exit 1 }
New-Item -ItemType Directory -Path $Dest | Out-Null
foreach ($f in $files) {
  Copy-Item -LiteralPath $f -Destination $Dest
  if (Test-Path -LiteralPath "$f.provenance.json") { Copy-Item -LiteralPath "$f.provenance.json" -Destination $Dest }
}
Copy-Item -LiteralPath $summaryPath -Destination $Dest
foreach ($sky in 'nebula_storm', 'deep_storm') {
  $d = $s.rgba16f_minus_rgba8.$sky
  Write-Output ("{0}: RGBA16F minus RGBA8 = {1} MiB panorama, {2} ms cold bake, {3} ms warm load" -f $sky, $d.panorama_mib, $d.cold_bake_ms, $d.warm_disk_load_ms)
}
Write-Output "verified 8 fresh frames and summary for $Commit in $Dest"
exit 0
