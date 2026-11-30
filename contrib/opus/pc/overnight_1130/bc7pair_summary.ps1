# Issue 2302: summary.txt for OPUS2302_BC7PAIR.bat. Reads <out>\<map>_<arm>_<cache>\result.json and
# <out>\sheets_<map>_<cache>\diff.json. Windows PowerShell 5.1. Writes <out>\summary.txt; exit 1 when a row is missing.
param([Parameter(Mandatory = $true)][string]$Out)
$ErrorActionPreference = 'Stop'
$lines = New-Object System.Collections.Generic.List[string]
$missing = 0
$from = 'unknown'
$rf = Join-Path $Out 'run_from.txt'
if (Test-Path -LiteralPath $rf) { $from = ([IO.File]::ReadAllText($rf)).Trim() }
$lines.Add("Issue 2302 BC7 pair, rows run from the $from" + $(if ($from -eq 'source') { ' (FALLBACK: the exported pack did not carry the encoder)' } else { ' (exported pack on the encoder-carrying 4.7.2 runtime)' }))
$lines.Add('map     arm cache  steadyVideoMB steadyTexMB rdTexMB peakVideoMB bakesMB bptc/img readyMs gpuMed gpuP99 frameMed cacheMB bc7Files')
function MB($b) { '{0,8:N1}' -f ([double]$b / 1MB) }
$rows = @{}
foreach ($map in 'planet', 'storm') {
  foreach ($cache in 'cold', 'warm') {
    foreach ($arm in 'off', 'on') {
      $p = Join-Path $Out ("{0}_{1}_{2}\result.json" -f $map, $arm, $cache)
      if (-not (Test-Path -LiteralPath $p)) { $lines.Add(("{0,-7} {1,-3} {2,-5}  MISSING" -f $map, $arm, $cache)); $missing++; continue }
      $r = [IO.File]::ReadAllText($p) | ConvertFrom-Json
      $rows["$map|$arm|$cache"] = $r
      $lines.Add(("{0,-7} {1,-3} {2,-5} {3} {4} {5} {6} {7} {8,4}/{9,-3} {10,7} {11,6:N2} {12,6:N2} {13,8:N2} {14} {15,5}" -f $map, $arm, $cache,
        (MB $r.vram_steady.video), (MB $r.vram_steady.texture), (MB $r.vram_steady.rd_textures), (MB $r.vram_peak.video),
        (MB $r.world_bakes.bytes), $r.world_bakes.bptc_images, @($r.world_bakes.images).Count, $r.bakes_ready_ms,
        [double]$r.gpu_ms.median, [double]$r.gpu_ms.p99, [double]$r.frame_ms.median, (MB $r.cache_bytes_after), $r.cache_bc7_files_after))
    }
  }
}
$lines.Add('')
$lines.Add('VRAM drop, BC7 against Off (warm rows; negative is a saving):')
foreach ($map in 'planet', 'storm') {
  $a = $rows["$map|off|warm"]; $b = $rows["$map|on|warm"]
  if ($a -and $b) {
    $lines.Add(("  {0}: steady texture {1} MB, steady video {2} MB, world bakes {3} MB, ready {4} ms" -f $map,
      (MB ($b.vram_steady.texture - $a.vram_steady.texture)).Trim(), (MB ($b.vram_steady.video - $a.vram_steady.video)).Trim(),
      (MB ($b.world_bakes.bytes - $a.world_bakes.bytes)).Trim(), ($b.bakes_ready_ms - $a.bakes_ready_ms)))
  }
}
$lines.Add('')
$lines.Add('Pixel difference, Off against BC7 (whole native 4K frame):')
foreach ($map in 'planet', 'storm') {
  foreach ($cache in 'cold', 'warm') {
    $p = Join-Path $Out ("sheets_{0}_{1}\diff.json" -f $map, $cache)
    if (-not (Test-Path -LiteralPath $p)) { $lines.Add("  $map $cache MISSING"); $missing++; continue }
    $d = [IO.File]::ReadAllText($p) | ConvertFrom-Json
    foreach ($n in $d.PSObject.Properties) {
      $lines.Add(("  {0,-32} {1,-4} mean {2:N3}  max {3,3}  over8 {4:P3}  PSNR {5:N1} dB" -f $n.Name, $cache, [double]$n.Value.mean_abs, $n.Value.max_abs, [double]$n.Value.share_over_8, [double]$n.Value.psnr_db))
    }
  }
}
[IO.File]::WriteAllLines((Join-Path $Out 'summary.txt'), $lines)
$lines | ForEach-Object { Write-Output $_ }
if ($missing) { exit 1 }
exit 0
