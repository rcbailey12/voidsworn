@echo off
rem Issue 2302 (Board, Nov 30 2026): the RTX 5080 pair for BC7 world texture compression (PR 2452, merged at 140eaec5).
rem Off against BC7, native 4K, Max preset, Default AA, cold and warm world cache, on two maps (planet: the rocky R01
rem surface is the board, so the board and planet colour maps are what BC7 changes; storm: the gas giant backdrop).
rem Built from tools/pc/jobs/opus_job_template.bat. GPU solo, overnight, every Codex lane paused (R293).
rem
rem The encoder: Godot's stock Windows export templates leave the BC7 encoder out (PR 2452), so Voidsworn.exe can never
rem run the BC7 arm. This job exports the game's pack from the pinned checkout (--export-pack, "Windows Desktop" preset,
rem the same filters as the exe) and runs that pack on the pinned Godot 4.7.2 editor runtime (--main-pack), which carries
rem the encoder. Same exported game data, an encoder-carrying runtime. If the export or its encoder probe fails, the
rem rows run from the source checkout on the same runtime and the log says so (FALLBACK in status and summary.txt).
rem A BC7 build of Voidsworn.exe itself needs a custom export template with the cvtt module: not part of this job.
rem
rem Pin: PIN_NEW is main 140eaec5 plus only the probe godot/bench/bc7_pair_2302.gd and this folder's summary script
rem (branch claude/project-thread-9ddccw); every game file is main's.
rem
rem Steps:
rem   1. import, export the pack, encoder probe on the pack (headless).
rem   2. per map (planet, storm): off cold, on cold, off warm, on warm. Each arm has its own VS_WORLD_CACHE folder: cold
rem      starts it empty, warm reuses it. Each run: result.json (VRAM: Godot video, texture, buffer monitors and the
rem      RenderingDevice texture and total at steady state and peak; world bake images with format, bytes and how many
rem      are BPTC; bake ready time; 4K frame and GPU median, p99, max), nvidia-smi memory before and after, and native
rem      4K stills at camera 170 and 26 (c170, c26, c26b) before any volley. The on arm fails closed if BC7 is not
rem      available or bakes no BPTC map; the off arm fails if it holds one.
rem   3. compare (headless): side by side sheets Off vs BC7 for cold and warm, with diff.json (mean and largest channel
rem      difference, share over 8, PSNR) per still.
rem   4. summary.txt: one line per run, the VRAM drop per map, and the diff numbers.
rem Grading (the 2302 thread or the Board, from the relayed files): BC7 lowers texture VRAM and world bake bytes; no
rem visible loss at camera 170 and 26 on the sheets; warm BC7 loads its .bc7 files (cache_bc7_files_after) and keeps BPTC.
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2302bc7pair"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2302"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: exact 40-character commits. PIN_NEW: main 140eaec5 plus the probe (see above).
set "PIN_NEW=9668af3e9e16cdc57329fa89e878a0c2d5e9cb0e"
set "PIN_OLD="
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_NEW -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_NEW is not a full 40-character commit: %PIN_NEW% & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
tasklist /fi "imagename eq Voidsworn.exe" 2>nul | findstr /i /c:"Voidsworn.exe" > nul
if not errorlevel 1 (echo FAILED: Voidsworn.exe is running, Ryan may be playing & exit /b 2)
set "VS_WORLD_CACHE="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%
rem Lane evidence only (the sequencer pauses the lanes): any Codex process still running at the start is listed.
tasklist /fi "imagename eq codex.exe" > "%OJ_OUT%\lanes_at_start.txt" 2>&1

call :one new %PIN_NEW%
set "VS_WORLD_CACHE="
set "PICTURE_SOURCE_REPO="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "PICTURE_SOURCE_REPO=%OJ_REPO%"
set "JW_STEP=%1 import" & set "JW_EXPECT=%O%\import.txt" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if defined JW_STOP exit /b 1
if not exist "%G%\bench\bc7_pair_2302.gd" (call "%JW%" fail "%1: the pin has no godot\bench\bc7_pair_2302.gd" & exit /b 1)

rem ---- 1. the pack and its encoder probe; the fallback runs from the checkout on the same runtime
set "PK=%O%\pack"
if not exist "%PK%" mkdir "%PK%"
set "RUNFROM=pack"
set "JW_CONTINUE=1"
set "JW_STEP=%1 export pack" & set "JW_EXPECT=%PK%\Voidsworn.pck" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%G%" --export-pack "Windows Desktop" "%PK%\Voidsworn.pck" > "%O%\export_pack.txt" 2>&1
if not exist "%PK%\Voidsworn.pck" set "RUNFROM=source"
if "%RUNFROM%"=="source" goto probe_source
set "JW_CONTINUE=1"
set "JW_STEP=%1 encoder probe on the pack" & set "JW_EXPECT=%O%\probe_pack\probe.json" & call "%JW%" run 600 "%JW_GODOT%" --headless --main-pack "%PK%\Voidsworn.pck" --script res://bench/bc7_pair_2302.gd -- --probe --out "%O%\probe_pack" > "%O%\probe_pack.txt" 2>&1
findstr /l /c:"[bc7pair] encoder true" "%O%\probe_pack.txt" > nul
if errorlevel 1 set "RUNFROM=source"
:probe_source
if "%RUNFROM%"=="pack" goto probe_done
call "%JW%" note "FALLBACK: the exported pack did not run with the encoder (see export_pack.txt, probe_pack.txt); rows run from the source checkout on the same runtime"
set "JW_CONTINUE=1"
set "JW_STEP=%1 encoder probe on the checkout" & set "JW_EXPECT=%O%\probe_source\probe.json" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%G%" --script res://bench/bc7_pair_2302.gd -- --probe --out "%O%\probe_source" > "%O%\probe_source.txt" 2>&1
findstr /l /c:"[bc7pair] encoder true" "%O%\probe_source.txt" > nul
if errorlevel 1 (call "%JW%" fail "%1: no BC7 encoder in the runtime, see probe_source.txt" & exit /b 1)
:probe_done
> "%O%\run_from.txt" echo %RUNFROM%
call "%JW%" note "rows run from the %RUNFROM%"

rem ---- 2. the pair: off and on, cold then warm, per map
for %%M in (planet storm) do (
  call :arm %1 %%M off cold
  call :arm %1 %%M on cold
  call :arm %1 %%M off warm
  call :arm %1 %%M on warm
)

rem ---- 3. the sheets and pixel differences (headless, from the checkout; no GPU)
for %%M in (planet storm) do (
  call :compare %1 %%M cold
  call :compare %1 %%M warm
)

rem ---- 4. the summary
set "JW_CONTINUE=1"
set "JW_STEP=%1 summary" & set "JW_EXPECT=%O%\summary.txt" & call "%JW%" run 300 powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_REPO%\contrib\opus\pc\overnight_1130\bc7pair_summary.ps1" "%O%" > "%O%\summary_log.txt" 2>&1
set "VS_WORLD_CACHE="
exit /b 0

rem ---- one run: <name> <map> <off|on> <cold|warm>
:arm
set "R=%O%\%2_%3_%4"
set "C=%O%\cache_%2_%3"
if not exist "%R%" mkdir "%R%"
if "%4"=="cold" if exist "%C%" (set "JW_CONTINUE=1" & call "%JW%" fail "%2 %3 cold: cache folder already exists: %C%" & exit /b 0)
if not exist "%C%" mkdir "%C%"
set "VS_WORLD_CACHE=%C%"
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used,memory.total --format=csv,noheader > "%R%\gpu_state_before.txt" 2>&1
set "PC_GPU_MODE=solo"
set "JW_CONTINUE=1"
if "%RUNFROM%"=="pack" (
  set "JW_STEP=%1 %2 %3 %4" & set "JW_EXPECT=%R%\result.json" & call "%JW%" run 1800 "%JW_GODOT%" --main-pack "%PK%\Voidsworn.pck" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://bench/bc7_pair_2302.gd -- --out "%R%" --bc7 %3 --cache %4 --map %2 > "%R%\log.txt" 2>&1
) else (
  set "JW_STEP=%1 %2 %3 %4" & set "JW_EXPECT=%R%\result.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://bench/bc7_pair_2302.gd -- --out "%R%" --bc7 %3 --cache %4 --map %2 > "%R%\log.txt" 2>&1
)
set "PC_GPU_MODE="
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used,memory.total --format=csv,noheader > "%R%\gpu_state_after.txt" 2>&1
set "VS_WORLD_CACHE="
findstr /l /c:"[bc7pair] DONE" "%R%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%2 %3 %4: no DONE line, see %2_%3_%4\log.txt")
exit /b 0

rem ---- one comparison: <name> <map> <cold|warm>
:compare
set "S=%O%\sheets_%2_%3"
if not exist "%S%" mkdir "%S%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 compare %2 %3" & set "JW_EXPECT=%S%\diff.json" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --script res://bench/bc7_pair_2302.gd -- --compare "%O%\%2_off_%3" "%O%\%2_on_%3" --out "%S%" > "%S%\log.txt" 2>&1
findstr /l /c:"[bc7pair] COMPARE DONE" "%S%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "compare %2 %3: no COMPARE DONE line, see sheets_%2_%3\log.txt")
exit /b 0
