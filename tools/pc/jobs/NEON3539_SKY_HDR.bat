@echo off
rem PC_GPU_QUEUE=staged 1 4
rem Issue 3539 (folds in #1502 run 2, R556): paired RGBA8 control (VS_SKY_HDR_BAKE=0) vs default RGBA16F head
rem sky measurement via look_bench (--part sky_hdr --measure). Only the timed render step books solo via gpu_slots.js.
rem Usage: NEON3539_SKY_HDR.bat <pinned 40-character commit>
rem Outputs land in Downloads\voidsworn_test\board\sky_hdr_3539\sky_hdr_<stamp>. Deletes nothing.
setlocal
set "PIN=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo FAILED: pass the reviewed 40-character commit
  exit /b 2
)
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (
  echo FAILED: no tools_live\current.txt
  exit /b 2
)
set "LB=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not exist "%LB%" (
  echo FAILED: no look_bench.bat at %LB%
  exit /b 2
)
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell.exe -NoProfile -Command "(Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss') + '_' + ([guid]::NewGuid().ToString('N').Substring(0, 6))"`) do set "STAMP=%%T"
if not defined STAMP (
  echo FAILED: could not generate run stamp
  exit /b 2
)
set "START_UTC="
for /f "usebackq delims=" %%S in (`powershell.exe -NoProfile -Command "(Get-Date).ToUniversalTime().ToString('o')"`) do set "START_UTC=%%S"
if not defined START_UTC (
  echo FAILED: could not record start timestamp
  exit /b 2
)
set "PC_GPU_ISSUE=3539"
set "LB_HOME=%VT%\look_bench_3539_sky_hdr"
set "LB_RUN_NAME=sky_hdr_%STAMP%"
set "LB_QUIET=1"
set "LB_TOOL_REF=%PIN%"
set "LB_ARGS=--part sky_hdr --measure"
set "RUN_SRC=%LB_HOME%\runs\%LB_RUN_NAME%\sky_hdr"
set "BOARD_DEST=%VT%\board\sky_hdr_3539\%LB_RUN_NAME%"
if exist "%LB_HOME%\runs\%LB_RUN_NAME%" (
  echo FAILED: run folder already exists: %LB_HOME%\runs\%LB_RUN_NAME%
  exit /b 2
)
if exist "%BOARD_DEST%" (
  echo FAILED: destination folder already exists: %BOARD_DEST%
  exit /b 2
)
call "%LB%" %PIN% none
set "LBRC=%ERRORLEVEL%"
if not "%LBRC%"=="0" (
  echo FAILED: look bench exit %LBRC%, see %LB_HOME%\status.txt
  exit /b %LBRC%
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$lines = Get-Content -LiteralPath '%~f0'; $idx = [Array]::IndexOf($lines, ':powershell'); if ($idx -lt 0) { throw 'missing :powershell section' }; $code = ($lines[($idx + 1)..($lines.Length - 1)] -join [Environment]::NewLine); & ([scriptblock]::Create($code))"
set "VRC=%ERRORLEVEL%"
if not "%VRC%"=="0" (
  echo FAILED: sky_hdr verification exit %VRC%
  exit /b %VRC%
)
echo PASS: sky_hdr measurement verified in %BOARD_DEST%
exit /b 0

:powershell
$ErrorActionPreference = 'Stop'
$pin = $env:PIN
$shortPin = $pin.Substring(0, 8).ToLowerInvariant()
$startUtc = [DateTime]::Parse($env:START_UTC).ToUniversalTime().AddSeconds(-2)
$srcDir = $env:RUN_SRC
$destDir = $env:BOARD_DEST

if (-not (Test-Path -LiteralPath $srcDir -PathType Container)) {
  throw "Missing sky_hdr output folder: $srcDir"
}
$summaryPath = Join-Path $srcDir 'summary.json'
if (-not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
  throw "Missing summary.json: $summaryPath"
}
$summaryInfo = Get-Item -LiteralPath $summaryPath
if ($summaryInfo.LastWriteTimeUtc -lt $startUtc) {
  throw "Stale summary.json predates job start ($($summaryInfo.LastWriteTimeUtc.ToString('o')) < $($startUtc.ToString('o')))"
}

$summary = Get-Content -LiteralPath $summaryPath -Raw -Encoding UTF8 | ConvertFrom-Json
$gotCommit = [string]$summary.commit
if ($gotCommit.ToLowerInvariant() -ne $shortPin) {
  throw "Summary commit mismatch: got '$gotCommit', expected '$shortPin'"
}

$rows = @($summary.rows)
if ($rows.Count -ne 4) {
  throw "Expected 4 sky_hdr rows, got $($rows.Count)"
}

$expectedRows = @(
  @{ sky = 'nebula_storm'; arm = 'rgba8';   hdr = $false; fmt = 5;  warm = 'loaded' },
  @{ sky = 'nebula_storm'; arm = 'rgba16f'; hdr = $true;  fmt = 15; warm = 'loaded RGBA16F' },
  @{ sky = 'deep_storm';   arm = 'rgba8';   hdr = $false; fmt = 5;  warm = 'loaded' },
  @{ sky = 'deep_storm';   arm = 'rgba16f'; hdr = $true;  fmt = 15; warm = 'loaded RGBA16F' }
)

$reportLines = New-Object System.Collections.Generic.List[string]
$reportLines.Add("Issue 3539 / 1502 SKY HDR Paired Measurement")
$reportLines.Add("Commit: $pin (short $shortPin)")
$reportLines.Add("Adapter: $($summary.adapter) | Renderer: $($summary.renderer) | Quality: $($summary.quality)")
$reportLines.Add("")

foreach ($exp in $expectedRows) {
  $matched = @($rows | Where-Object { $_.sky -eq $exp.sky -and $_.arm -eq $exp.arm })
  if ($matched.Count -ne 1) {
    throw "Expected 1 row for $($exp.sky) $($exp.arm), got $($matched.Count)"
  }
  $r = $matched[0]
  if ([bool]$r.hdr_enabled -ne $exp.hdr) {
    throw "$($exp.sky) $($exp.arm): hdr_enabled=$($r.hdr_enabled), expected $($exp.hdr)"
  }
  if ([int]$r.initial_bound_format -ne $exp.fmt) {
    throw "$($exp.sky) $($exp.arm): initial_bound_format=$($r.initial_bound_format), expected $($exp.fmt)"
  }
  if ([int]$r.bake_format -ne $exp.fmt) {
    throw "$($exp.sky) $($exp.arm): bake_format=$($r.bake_format), expected $($exp.fmt)"
  }
  if ([string]$r.cold_source -ne 'baked') {
    throw "$($exp.sky) $($exp.arm): cold_source='$($r.cold_source)', expected 'baked'"
  }
  if ([string]$r.warm_source -ne $exp.warm) {
    throw "$($exp.sky) $($exp.arm): warm_source='$($r.warm_source)', expected '$($exp.warm)'"
  }
  if ([double]$r.cold_bake_ms -le 0.0 -or [double]$r.warm_disk_load_ms -le 0.0) {
    throw "$($exp.sky) $($exp.arm): non-positive bake/load time (cold=$($r.cold_bake_ms), warm=$($r.warm_disk_load_ms))"
  }
  if ([int]$r.write_failed -ne 0) {
    throw "$($exp.sky) $($exp.arm): write_failed=$($r.write_failed)"
  }
  foreach ($cam in @('c26', 'c170')) {
    $fname = "$($exp.sky)_$($exp.arm)_$cam.png"
    $fpath = Join-Path $srcDir $fname
    if (-not (Test-Path -LiteralPath $fpath -PathType Leaf)) {
      throw "Missing frame: $fpath"
    }
    $finfo = Get-Item -LiteralPath $fpath
    if ($finfo.Length -le 0 -or $finfo.LastWriteTimeUtc -lt $startUtc) {
      throw "Stale or empty frame: $fpath"
    }
    $provPath = "$fpath.provenance.json"
    if (-not (Test-Path -LiteralPath $provPath -PathType Leaf)) {
      throw "Missing provenance sidecar: $provPath"
    }
  }
  $reportLines.Add(("{0,-13} {1,-7} fmt={2,2} bake={3,6:F2}MiB cold={4,7:F1}ms warm={5,6:F1}ms tex={6,7:F1}MiB vid={7,7:F1}MiB med={8,5:F2}ms p95={9,5:F2}ms" -f `
    $r.sky, $r.arm, [int]$r.bake_format, [double]$r.bake_mib, [double]$r.cold_bake_ms, [double]$r.warm_disk_load_ms, `
    [double]$r.texture_mem_mib, [double]$r.video_mem_mib, [double]$r.frame_median_ms, [double]$r.frame_p95_ms))
}

$reportLines.Add("")
$reportLines.Add("Deltas (rgba16f minus rgba8):")
foreach ($skyName in @('nebula_storm', 'deep_storm')) {
  $d = $summary.rgba16f_minus_rgba8.$skyName
  if ($null -eq $d) {
    throw "Missing delta row for $skyName"
  }
  $reportLines.Add(("{0,-13} bake={1:+0.00;-0.00;0.00}MiB cold={2:+0.0;-0.0;0.0}ms warm={3:+0.0;-0.0;0.0}ms tex={4:+0.00;-0.00;0.00}MiB vid={5:+0.00;-0.00;0.00}MiB med={6:+0.00;-0.00;0.00}ms" -f `
    $skyName, [double]$d.bake_mib, [double]$d.cold_bake_ms, [double]$d.warm_disk_load_ms, `
    [double]$d.texture_mem_mib, [double]$d.video_mem_mib, [double]$d.frame_median_ms))
}

$null = [IO.Directory]::CreateDirectory($destDir)
$copyFiles = @($summaryPath)
foreach ($exp in $expectedRows) {
  foreach ($cam in @('c26', 'c170')) {
    $fpath = Join-Path $srcDir "$($exp.sky)_$($exp.arm)_$cam.png"
    $copyFiles += $fpath
    $copyFiles += "$fpath.provenance.json"
  }
}
foreach ($extra in @(Get-ChildItem -LiteralPath $srcDir -File -ErrorAction Stop)) {
  if ($copyFiles -notcontains $extra.FullName) {
    $copyFiles += $extra.FullName
  }
}
foreach ($srcFile in $copyFiles) {
  $dstFile = Join-Path $destDir (Split-Path -Leaf $srcFile)
  Copy-Item -LiteralPath $srcFile -Destination $dstFile -Force -ErrorAction Stop
  if (-not (Test-Path -LiteralPath $dstFile -PathType Leaf)) {
    throw "Failed to copy verified artifact to destination: $dstFile"
  }
}
$reportPath = Join-Path $destDir 'report.txt'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($reportPath, ($reportLines -join [Environment]::NewLine) + [Environment]::NewLine, $utf8NoBom)
foreach ($line in $reportLines) {
  Write-Output $line
}
