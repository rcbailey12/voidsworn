@echo off
rem Issue 3096 run 2 (Refs #3096): sharper backdrop planets and moons at the same bake sizes. Neon r1 on PR 3099 found
rem 8K bakes add 384 MB for no visible gain, and traced the softness to the sphere shader (world_planet.gd SPHERE: one mip
rem from the larger screen step, a fixed 0.003 rad bump step). Run 2 fixes the shader; sizes stay 4096x2048 and 2048x1024.
rem The Board queues it with reviewed 40-character commits:
rem   OPUS3096_BAKES.bat <head commit> <control commit>
rem   head:    PR 3099's head (the shader fix and the bench below)
rem   control: main before the PR (abfa76ac... or later main without it)
rem The head's two bench scripts are copied into the control checkout, so both sides run the same rows; only the game
rem code differs. Control first, then head, back to back in this one session so their times compare.
rem Rows, each with its own bake cache so the cold run bakes from nothing:
rem   perf_<row>\cold and \warm: 4K battle frame and GPU ms, peak graphics memory, bake log lines ("[world] baked ... in N
rem     ms", copied to bakes_cold.txt), 4K pictures from the warm run (performance_1780.gd)
rem   memory_<row>.json/.log and _map.png, _battle_1.png, _battle_2.png: campaign map and two battles, graphics memory, held
rem     bake bytes, frame p50/p95 (perf_measure_memory.gd --pictures --no-tips: no sector-map tutorial card over the view)
rem   rows: belt = backdrop planet and moons (the fix's subject); planet_rocky = the authored R01 board world; planet_terran,
rem     planet_ice, planet_volcanic = board worlds baked through world_planet.gd board_job(). Memory rows: belt and
rem     planet_ice. Every row runs on both sides.
rem summary.txt: every row of both sides, frame p50 and perf median against the 12.5 ms gate, step wall times.
rem GPU: no forced solo. The watchdog's own classifier (gpu_slots.js modeFor) gives each timing step (performance_1780.gd,
rem perf_measure_memory.gd) the GPU alone for that step only; checkout, import and copies take no GPU claim (issue 3182).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3096"
set "LABEL=3096"
set "TOOLS=godot"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=0"
set "OJ_COLD_WORLD_REASON=bake times are the measurement: every row bakes cold into its own cache"
set "OJ_TEMPLATE_DEFAULTS=1"
set "JW_CAPTURE_FIRST=1"

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if not defined HEAD if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

set "PC_GPU_MODE="
set "VS_NEBULA_ROUTE=fog"
set "BENCH=%OJ_OUT%\bench_head"
rem The head's bench scripts, saved before the slot moves to the control commit.
call "%HEAD%" checkout bench %PIN_HEAD%
if errorlevel 1 exit /b 1
mkdir "%BENCH%"
copy /y "%OJ_REPO%\godot\bench\performance_1780.gd" "%BENCH%\" > nul || (call "%JW%" fail "could not save the head bench scripts" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\perf_measure_memory.gd" "%BENCH%\" > nul || (call "%JW%" fail "could not save the head bench scripts" & exit /b 1)
findstr /c:"BOARD_LOOK_SEEDS" "%BENCH%\performance_1780.gd" > nul || (call "%JW%" fail "head %PIN_HEAD% has no --board-look bench" & exit /b 1)
call :one control %PIN_CONTROL% || exit /b 1
call :one head %PIN_HEAD% || exit /b 1
call :summary
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
copy /y "%BENCH%\performance_1780.gd" "%OJ_REPO%\godot\bench\" > nul || (call "%JW%" fail "could not copy the bench into %1" & exit /b 1)
copy /y "%BENCH%\perf_measure_memory.gd" "%OJ_REPO%\godot\bench\" > nul || (call "%JW%" fail "could not copy the bench into %1" & exit /b 1)
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "SIDE=%1"
set "PIN=%2"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
call :perf belt belt rocky || exit /b 1
call :perf planet_rocky planet rocky || exit /b 1
call :perf planet_terran planet terran || exit /b 1
call :perf planet_ice planet ice || exit /b 1
call :perf planet_volcanic planet volcanic || exit /b 1
call :memory belt belt rocky || exit /b 1
call :memory planet_ice planet ice || exit /b 1
exit /b 0

:memory
set "R=%O%\memory_%1"
mkdir "%R%_bakes"
set "VS_WORLD_CACHE=%R%_bakes"
set "PICTURE_SOURCE_REPO=%OJ_REPO%"
set "JW_STEP=%SIDE% memory %1" & set "JW_EXPECT=%R%.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1280x720 --disable-vsync --script res://bench/perf_measure_memory.gd -- --commit %PIN% --out "%R%.json" --map %2 --board-look %3 --pictures --no-tips > "%R%.log" 2>&1
exit /b %ERRORLEVEL%

:perf
set "R=%O%\perf_%1"
mkdir "%R%\cold" "%R%\warm" "%R%\bakes"
set "VS_WORLD_CACHE=%R%\bakes"
set "PICTURE_SOURCE_REPO=%OJ_REPO%"
set "JW_STEP=%SIDE% perf %1 cold" & set "JW_EXPECT=%R%\cold\timing.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1920x1080 --script res://bench/performance_1780.gd -- --out "%R%\cold" --resolution 2160 --map %2 --board-look %3 --aa default > "%R%\cold.log" 2>&1
if errorlevel 1 exit /b 1
rem Artoo on PR 3099: a cold row must have baked, and a warm row that bakes again is a real cost, not a cache hit.
findstr /c:"[world] baked" "%R%\cold.log" > "%R%\bakes_cold.txt"
if errorlevel 1 (call "%JW%" fail "%SIDE% perf %1 cold: no bake lines, the row was not cold" & exit /b 1)
set "JW_STEP=%SIDE% perf %1 warm" & set "JW_EXPECT=%R%\warm\timing.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1920x1080 --script res://bench/performance_1780.gd -- --out "%R%\warm" --resolution 2160 --map %2 --board-look %3 --aa default --pictures > "%R%\warm.log" 2>&1
if errorlevel 1 exit /b 1
findstr /c:"[world] baked" "%R%\warm.log" > "%R%\rebakes_warm.txt"
if not errorlevel 1 call "%JW%" note "%SIDE% perf %1 warm rebaked (see rebakes_warm.txt): counted as a cost, not a cache hit"
findstr /c:"[world] loaded" "%R%\warm.log" > "%R%\loads_warm.txt"
exit /b 0

:summary
powershell -NoProfile -Command ^
  "$lines = @('Issue 3096 run 2: control ' + $env:PIN_CONTROL + ' vs head ' + $env:PIN_HEAD + '. Gate: 12.5 ms.', '');" ^
  "foreach ($row in 'belt','planet_rocky','planet_terran','planet_ice','planet_volcanic') { foreach ($side in 'control','head') {" ^
  "  $o = Join-Path $env:OJ_OUT ('out_' + $side);" ^
  "  foreach ($p in 'cold','warm') { $f = Join-Path $o ('perf_' + $row + '\' + $p + '\timing.json'); if (-not (Test-Path $f)) { $lines += ('perf   {0,-15} {1,-7} {2}: MISSING' -f $row, $side, $p); continue }" ^
  "    $j = Get-Content $f -Raw | ConvertFrom-Json; $med = [double]$j.frame_ms.median; $gate = $(if ($med -le 12.5) { 'inside' } else { 'OVER' });" ^
  "    $lines += ('perf   {0,-15} {1,-7} {2}  frame median {3:N2} ms ({4} 12.5)  gpu {5}  load {6:N0} ms  peak vram {7:N0} MB  bakes {8:N0} MB  planet {9}  unsaved at exit {10}' -f $row, $side, $p, $med, $gate, ($j.gpu_ms | ConvertTo-Json -Compress), $j.battle_load_ms, ($j.peak_vram_bytes / 1MB), ($j.world_bakes.bytes / 1MB), $j.planet_code, $j.unsaved_bakes_at_exit) }" ^
  "  $rb = @(Get-Content (Join-Path $o ('perf_' + $row + '\rebakes_warm.txt')) -ErrorAction SilentlyContinue).Count; $lines += ('       warm run: ' + $rb + ' rebakes (0 = every map came from the cache)');" ^
  "  $lines += (Get-Content (Join-Path $o ('perf_' + $row + '\bakes_cold.txt')) -ErrorAction SilentlyContinue | ForEach-Object { '       ' + $_ });" ^
  "  $m = Join-Path $o ('memory_' + $row + '.json'); if (Test-Path $m) { $r = Get-Content $m -Raw | ConvertFrom-Json;" ^
  "    foreach ($s in $r.results.snapshots) { if ($s.stage -notlike 'leave*') { $gate = $(if ([double]$s.frame_time.p50_ms -le 12.5) { 'inside' } else { 'OVER' }); $lines += ('memory {0,-15} {1,-7} {2,-9} frame p50 {3:N2} ms ({4} 12.5) p95 {5:N2}  vram {6:N0} MB  held bakes {7:N0} MB' -f $row, $side, $s.stage, $s.frame_time.p50_ms, $gate, $s.frame_time.p95_ms, ($s.video_bytes / 1MB), ($s.held_image_bytes / 1MB)) } } }" ^
  "  $lines += '' } };" ^
  "$lines += 'Step wall times (a step far longer than its twin on the other side means the PC changed state mid-run):';" ^
  "$lines += (Get-Content (Join-Path $env:OJ_OUT 'status.txt') -ErrorAction SilentlyContinue | Select-String -Pattern 'perf |memory ' | ForEach-Object { '  ' + $_.Line });" ^
  "$lines | Set-Content -LiteralPath (Join-Path $env:OJ_OUT 'summary.txt')" >> "%OJ_ST%" 2>&1
if errorlevel 1 call "%JW%" note "summary.txt could not be written; the row files are complete"
exit /b 0
