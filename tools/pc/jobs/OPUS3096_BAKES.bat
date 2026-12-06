@echo off
rem Issue 3096 (Refs #3096): planet, moon and galaxy bake sizes. Measures today's sizes and the 8K trial
rem (VS_PLANET_BAKE_TRIAL=8k: planets and board planets 8192x4096, moons 4096x2048) on one pinned commit.
rem Built from tools/pc/jobs/opus_job_template.bat (issue 1303). The Board fills PIN_NEW with the reviewed commit.
rem Rows, each with its own bake cache so the cold run bakes from nothing:
rem   memory_<map>_<trial>.json/.log and _map.png, _battle_1.png, _battle_2.png: campaign map and two battles, graphics
rem     memory, held bake bytes, frame ms (perf_measure_memory.gd --pictures)
rem   perf_<map>_<trial>\cold and \warm: 4K battle frame and GPU ms, peak graphics memory, bake log lines
rem     ("[world] baked ... in N ms", copied to bakes_cold.txt), 4K pictures from the warm run (performance_1780.gd)
rem   belt = a battle with a backdrop planet and moons; planet = the R01 board planet with moons.
rem summary.txt lists every row. The galaxy is already at its largest asset (2048) and is not varied here.
setlocal EnableExtensions
set "JOB=opus3096"
set "LABEL=3096"
set "TOOLS=godot"
set "PIN_NEW=0000000000000000000000000000000000000000"
set "PIN_OLD="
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

call :one new %PIN_NEW%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
rem Frame-time rows claim the GPU alone (R293).
set "PC_GPU_MODE=solo"
set "VS_NEBULA_ROUTE=fog"
for %%T in (off 8k) do (
  for %%M in (belt planet) do (
    call :memory %%M %%T || exit /b 1
    call :perf %%M %%T || exit /b 1
  )
)
set "PC_GPU_MODE="
call :summary
exit /b 0

:trial
set "VS_PLANET_BAKE_TRIAL="
if /i "%~1"=="8k" set "VS_PLANET_BAKE_TRIAL=8k"
exit /b 0

:memory
call :trial %2
set "R=%O%\memory_%1_%2"
mkdir "%R%_bakes"
set "VS_WORLD_CACHE=%R%_bakes"
set "JW_STEP=memory %1 %2" & set "JW_EXPECT=%R%.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1280x720 --disable-vsync --script res://bench/perf_measure_memory.gd -- --commit %PIN_NEW% --out "%R%.json" --map %1 --pictures > "%R%.log" 2>&1
exit /b %ERRORLEVEL%

:perf
call :trial %2
set "R=%O%\perf_%1_%2"
mkdir "%R%\cold" "%R%\warm" "%R%\bakes"
set "VS_WORLD_CACHE=%R%\bakes"
set "PICTURE_SOURCE_REPO=%OJ_REPO%"
set "JW_STEP=perf %1 %2 cold" & set "JW_EXPECT=%R%\cold\timing.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1920x1080 --script res://bench/performance_1780.gd -- --out "%R%\cold" --resolution 2160 --map %1 --aa default > "%R%\cold.log" 2>&1
if errorlevel 1 exit /b 1
rem Artoo on PR 3099: a cold row must have baked, and a warm row that bakes again is a real cost, not a cache hit.
findstr /c:"[world] baked" "%R%\cold.log" > "%R%\bakes_cold.txt"
if errorlevel 1 (call "%JW%" fail "perf %1 %2 cold: no bake lines, the row was not cold" & exit /b 1)
set "JW_STEP=perf %1 %2 warm" & set "JW_EXPECT=%R%\warm\timing.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1920x1080 --script res://bench/performance_1780.gd -- --out "%R%\warm" --resolution 2160 --map %1 --aa default --pictures > "%R%\warm.log" 2>&1
if errorlevel 1 exit /b 1
findstr /c:"[world] baked" "%R%\warm.log" > "%R%\rebakes_warm.txt"
if not errorlevel 1 call "%JW%" note "perf %1 %2 warm rebaked (see rebakes_warm.txt): counted as a cost, not a cache hit"
findstr /c:"[world] loaded" "%R%\warm.log" > "%R%\loads_warm.txt"
exit /b 0

:summary
powershell -NoProfile -Command ^
  "$o = $env:O; $lines = @('Issue 3096 bake sizes, commit ' + $env:PIN_NEW, '');" ^
  "foreach ($t in 'off','8k') { foreach ($m in 'belt','planet') {" ^
  "  $r = Get-Content (Join-Path $o ('memory_' + $m + '_' + $t + '.json')) -Raw | ConvertFrom-Json;" ^
  "  foreach ($s in $r.results.snapshots) { if ($s.stage -notlike 'leave*') { $lines += ('memory {0,-6} {1,-3} {2,-9} vram {3,6:N0} MB  held bakes {4,6:N0} MB  frame p50 {5:N2} p95 {6:N2} ms' -f $m, $t, $s.stage, ($s.video_bytes / 1MB), ($s.held_image_bytes / 1MB), $s.frame_time.p50_ms, $s.frame_time.p95_ms) } }" ^
  "  foreach ($p in 'cold','warm') { $j = Get-Content (Join-Path $o ('perf_' + $m + '_' + $t + '\' + $p + '\timing.json')) -Raw | ConvertFrom-Json;" ^
  "    $lines += ('perf   {0,-6} {1,-3} {2,-9} load {3,6:N0} ms  peak vram {4,6:N0} MB  bakes {5,6:N0} MB  frame {6}  gpu {7}' -f $m, $t, $p, $j.battle_load_ms, ($j.peak_vram_bytes / 1MB), ($j.world_bakes.bytes / 1MB), ($j.frame_ms | ConvertTo-Json -Compress), ($j.gpu_ms | ConvertTo-Json -Compress)) }" ^
  "  $j = Get-Content (Join-Path $o ('perf_' + $m + '_' + $t + '\cold\timing.json')) -Raw | ConvertFrom-Json; $lines += ('  baked sizes held: ' + ((@($j.world_bakes.images | ForEach-Object { '' + $_.width + 'x' + $_.height }) | Sort-Object -Unique) -join ', '));" ^
  "  $rb = @(Get-Content (Join-Path $o ('perf_' + $m + '_' + $t + '\rebakes_warm.txt')) -ErrorAction SilentlyContinue).Count; $lines += ('  warm run: ' + $rb + ' rebakes (0 = every map came from the cache)');" ^
  "  $lines += (Get-Content (Join-Path $o ('perf_' + $m + '_' + $t + '\bakes_cold.txt')) | ForEach-Object { '  ' + $_ }); $lines += '' } };" ^
  "$lines | Set-Content -LiteralPath (Join-Path $o 'summary.txt')" >> "%OJ_ST%" 2>&1
if errorlevel 1 call "%JW%" note "summary.txt could not be written; the row files are complete"
exit /b 0
