@echo off
rem Issue 3096 run 3 (Refs #3096): sharper backdrop planets and moons at the same bake sizes (planets 4096x2048, moons
rem 2048x1024). Run 3 after Neon r2: the sphere bump step is one bake texel, never wider than the old 0.003 rad (run 2
rem widened it on small discs and moons went 2 to 11 percent softer); firmer kind-4 crater rims; the ice board row on
rem seed 4217 (planet in frame); one untimed galaxy picture per memory battle; paired timing.
rem The Board queues it with reviewed 40-character commits:
rem   OPUS3096_BAKES.bat <head commit> <control commit>
rem   head:    PR 3099's head
rem   control: main before the PR (abfa76ac... or later main without it)
rem Two pinned checkouts stay side by side (OJ_SLOTS=0). The head's two bench scripts are copied into the control
rem checkout, so both sides run the same rows; only the game code differs. Each row runs as a pair: control cold, head
rem cold, control warm, head warm, back to back with the GPU held solo per step and no other job's step between (Neon r2:
rem control and head ran two hours apart with Codex lanes busy). Before each timed step, lanes.txt logs the time, the
rem running Codex processes and the CPU load.
rem Rows, each side with its own bake cache so the cold run bakes from nothing:
rem   perf_<row>\cold and \warm (out_control and out_head): 4K battle frame and GPU ms, peak graphics memory, bake log lines,
rem     4K pictures from the warm run (performance_1780.gd)
rem   memory_<row>.json/.log and _map.png, _battle_N.png, _battle_N_galaxy.png (untimed, aimed at the P1 galaxy):
rem     graphics memory, held bake bytes, frame p50/p95 (perf_measure_memory.gd --pictures --no-tips)
rem   rows: belt = backdrop planet and moons; planet_rocky = authored R01 board world; planet_terran, planet_ice,
rem     planet_volcanic = board worlds baked by world_planet.gd board_job(). Memory rows: belt and planet_ice.
rem summary.txt: every row, frame median and p50 against the 12.5 ms gate, lanes.txt, step wall times. Any timed row
rem over 12.5 ms fails the job (GATE OVER, Board r3), after every row and picture is written.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3096"
set "LABEL=3096"
set "TOOLS=godot"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "OJ_SLOTS=0"
set "OJ_COLD_SLOT_REASON=two pinned checkouts stay side by side so each row runs control then head back to back"
set "OJ_SHARED_WORLD=0"
set "OJ_COLD_WORLD_REASON=bake times are the measurement: every row bakes cold into its own cache"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_FREEZE_SHIPS=1"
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
set "LANES=%OJ_OUT%\lanes.txt"
call :prep head %PIN_HEAD% || exit /b 1
mkdir "%BENCH%"
copy /y "%REPO_head%\godot\bench\performance_1780.gd" "%BENCH%\" > nul || (call "%JW%" fail "could not save the head bench scripts" & exit /b 1)
copy /y "%REPO_head%\godot\bench\perf_measure_memory.gd" "%BENCH%\" > nul || (call "%JW%" fail "could not save the head bench scripts" & exit /b 1)
findstr /c:"_galaxy_picture" "%BENCH%\perf_measure_memory.gd" > nul || (call "%JW%" fail "head %PIN_HEAD% has no run 3 bench" & exit /b 1)
call :prep control %PIN_CONTROL% || exit /b 1
call :pair belt belt rocky || exit /b 1
call :pair planet_rocky planet rocky || exit /b 1
call :pair planet_terran planet terran || exit /b 1
call :pair planet_ice planet ice || exit /b 1
call :pair planet_volcanic planet volcanic || exit /b 1
call :mpair belt belt rocky || exit /b 1
call :mpair planet_ice planet ice || exit /b 1
call :summary
if exist "%OJ_OUT%\gate_over.txt" (set "JW_CONTINUE=1" & call "%JW%" fail "GATE OVER: a timed row is over 12.5 ms, see summary.txt and gate_over.txt")
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned checkout: checkout, ships, (control) the head's bench copied in, import. Saves its path as REPO_<name>.
:prep
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "REPO_%1=%OJ_REPO%"
if /i "%1"=="head" goto prep_import
copy /y "%BENCH%\performance_1780.gd" "%OJ_REPO%\godot\bench\" > nul || (call "%JW%" fail "could not copy the bench into %1" & exit /b 1)
copy /y "%BENCH%\perf_measure_memory.gd" "%OJ_REPO%\godot\bench\" > nul || (call "%JW%" fail "could not copy the bench into %1" & exit /b 1)
:prep_import
if not exist "%OJ_OUT%\out_%1" mkdir "%OJ_OUT%\out_%1"
set "JW_STEP=%1 import" & call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%OJ_OUT%\out_%1\import.txt" 2>&1
exit /b %ERRORLEVEL%

rem ---- one perf row as a pair: <row> <map> <board look>
:pair
for %%S in (control head) do mkdir "%OJ_OUT%\out_%%S\perf_%1\cold" "%OJ_OUT%\out_%%S\perf_%1\warm" "%OJ_OUT%\out_%%S\perf_%1\bakes"
rem PC_GPU_SOLO_WHY=paired frame timing: control and head of one row back to back, so the two sides compare (Board, issue 3096 r3)
set "PC_GPU_MODE=solo"
call :perf control %1 %2 %3 cold || goto pair_fail
call :perf head %1 %2 %3 cold || goto pair_fail
call :perf control %1 %2 %3 warm || goto pair_fail
call :perf head %1 %2 %3 warm || goto pair_fail
set "PC_GPU_MODE="
call :checkrow control %1 || exit /b 1
call :checkrow head %1 || exit /b 1
exit /b 0
:pair_fail
set "PC_GPU_MODE="
exit /b 1

rem ---- <side> <row> <map> <board look> <cold|warm>
:perf
set "R=%OJ_OUT%\out_%1\perf_%2"
set "VS_WORLD_CACHE=%R%\bakes"
call set "REPO=%%REPO_%1%%"
set "PICTURE_SOURCE_REPO=%REPO%"
set "PICS="
if /i "%5"=="warm" set "PICS=--pictures"
call :lanes "%1 perf %2 %5"
set "JW_STEP=%1 perf %2 %5" & set "JW_EXPECT=%R%\%5\timing.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1920x1080 --script res://bench/performance_1780.gd -- --out "%R%\%5" --resolution 2160 --map %3 --board-look %4 --aa default %PICS% > "%R%\%5.log" 2>&1
exit /b %ERRORLEVEL%

rem ---- Artoo on PR 3099: a cold row must have baked, and a warm row that bakes again is a real cost, not a cache hit.
:checkrow
set "R=%OJ_OUT%\out_%1\perf_%2"
findstr /c:"[world] baked" "%R%\cold.log" > "%R%\bakes_cold.txt"
if errorlevel 1 (call "%JW%" fail "%1 perf %2 cold: no bake lines, the row was not cold" & exit /b 1)
findstr /c:"[world] baked" "%R%\warm.log" > "%R%\rebakes_warm.txt"
if not errorlevel 1 call "%JW%" note "%1 perf %2 warm rebaked (see rebakes_warm.txt): counted as a cost, not a cache hit"
findstr /c:"[world] loaded" "%R%\warm.log" > "%R%\loads_warm.txt"
exit /b 0

rem ---- one memory row as a pair: <row> <map> <board look>
:mpair
rem PC_GPU_SOLO_WHY=paired frame timing: control and head of one memory row back to back (Board, issue 3096 r3)
set "PC_GPU_MODE=solo"
call :memory control %1 %2 %3 || goto pair_fail
call :memory head %1 %2 %3 || goto pair_fail
set "PC_GPU_MODE="
exit /b 0

rem ---- <side> <row> <map> <board look>
:memory
set "R=%OJ_OUT%\out_%1\memory_%2"
mkdir "%R%_bakes"
set "VS_WORLD_CACHE=%R%_bakes"
call set "REPO=%%REPO_%1%%"
set "PICTURE_SOURCE_REPO=%REPO%"
call set "PIN=%%PIN_%1%%"
call :lanes "%1 memory %2"
set "JW_STEP=%1 memory %2" & set "JW_EXPECT=%R%.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1280x720 --disable-vsync --script res://bench/perf_measure_memory.gd -- --commit %PIN% --out "%R%.json" --map %3 --board-look %4 --pictures --no-tips > "%R%.log" 2>&1
exit /b %ERRORLEVEL%

rem ---- one lanes.txt line before a timed step: time, step, Codex processes running, CPU load
:lanes
set "LANE_STEP=%~1"
powershell -NoProfile -Command "$c = @(Get-Process -Name 'codex*' -ErrorAction SilentlyContinue).Count; $l = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average; Add-Content -LiteralPath $env:LANES ('{0:HH:mm:ss}  {1,-32} codex processes {2,3}  cpu load {3,3} pct' -f (Get-Date), $env:LANE_STEP, $c, $l)" 2>nul
exit /b 0

:summary
powershell -NoProfile -Command ^
  "$lines = @('Issue 3096 run 3: control ' + $env:PIN_CONTROL + ' vs head ' + $env:PIN_HEAD + '. Gate: 12.5 ms on head rows; control rows are a reference only.', ''); $over = @();" ^
  "foreach ($row in 'belt','planet_rocky','planet_terran','planet_ice','planet_volcanic') { foreach ($side in 'control','head') {" ^
  "  $o = Join-Path $env:OJ_OUT ('out_' + $side);" ^
  "  foreach ($p in 'cold','warm') { $f = Join-Path $o ('perf_' + $row + '\' + $p + '\timing.json'); if (-not (Test-Path $f)) { $lines += ('perf   {0,-15} {1,-7} {2}: MISSING' -f $row, $side, $p); $over += ('perf ' + $row + ' ' + $side + ' ' + $p + ' missing'); continue }" ^
  "    $j = Get-Content $f -Raw | ConvertFrom-Json; $med = [double]$j.frame_ms.median; $gate = $(if ($med -le 12.5) { 'inside' } else { 'OVER' }); if ($gate -eq 'OVER' -and $side -eq 'head') { $over += ('perf {0} {1} {2} frame median {3:N2} ms' -f $row, $side, $p, $med) };" ^
  "    $lines += ('perf   {0,-15} {1,-7} {2}  frame median {3:N2} ms ({4} 12.5)  gpu {5}  load {6:N0} ms  peak vram {7:N0} MB  bakes {8:N0} MB  planet {9}  unsaved at exit {10}' -f $row, $side, $p, $med, $gate, ($j.gpu_ms | ConvertTo-Json -Compress), $j.battle_load_ms, ($j.peak_vram_bytes / 1MB), ($j.world_bakes.bytes / 1MB), $j.planet_code, $j.unsaved_bakes_at_exit) }" ^
  "  $rb = @(Get-Content (Join-Path $o ('perf_' + $row + '\rebakes_warm.txt')) -ErrorAction SilentlyContinue).Count; $lines += ('       warm run: ' + $rb + ' rebakes (0 = every map came from the cache)');" ^
  "  $lines += (Get-Content (Join-Path $o ('perf_' + $row + '\bakes_cold.txt')) -ErrorAction SilentlyContinue | ForEach-Object { '       ' + $_ });" ^
  "  $m = Join-Path $o ('memory_' + $row + '.json'); if (Test-Path $m) { $r = Get-Content $m -Raw | ConvertFrom-Json;" ^
  "    foreach ($s in $r.results.snapshots) { if ($s.stage -notlike 'leave*') { $gate = $(if ([double]$s.frame_time.p50_ms -le 12.5) { 'inside' } else { 'OVER' }); if ($gate -eq 'OVER' -and $side -eq 'head') { $over += ('memory {0} {1} {2} frame p50 {3:N2} ms' -f $row, $side, $s.stage, $s.frame_time.p50_ms) }; $lines += ('memory {0,-15} {1,-7} {2,-9} frame p50 {3:N2} ms ({4} 12.5) p95 {5:N2}  vram {6:N0} MB  held bakes {7:N0} MB' -f $row, $side, $s.stage, $s.frame_time.p50_ms, $gate, $s.frame_time.p95_ms, ($s.video_bytes / 1MB), ($s.held_image_bytes / 1MB)) } } }" ^
  "  $lines += '' } };" ^
  "$lines += 'Before each timed step (lanes.txt):'; $lines += (Get-Content $env:LANES -ErrorAction SilentlyContinue | ForEach-Object { '  ' + $_ }); $lines += '';" ^
  "$lines += 'Step wall times:'; $lines += (Get-Content (Join-Path $env:OJ_OUT 'status.txt') -ErrorAction SilentlyContinue | Select-String -Pattern 'perf |memory ' | ForEach-Object { '  ' + $_.Line });" ^
  "if ($over.Count -gt 0) { $lines += ''; $lines += 'GATE OVER:'; $lines += ($over | ForEach-Object { '  ' + $_ }); $over | Set-Content -LiteralPath (Join-Path $env:OJ_OUT 'gate_over.txt') };" ^
  "$lines | Set-Content -LiteralPath (Join-Path $env:OJ_OUT 'summary.txt')" >> "%OJ_ST%" 2>&1
if errorlevel 1 (echo summary failed> "%OJ_OUT%\gate_over.txt" & call "%JW%" note "summary.txt could not be written; the gate is unchecked, so the job fails")
exit /b 0
