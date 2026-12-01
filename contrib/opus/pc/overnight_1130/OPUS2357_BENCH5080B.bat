@echo off
rem Issue 2336 / PR 2357 (Board, Nov 30 2026): the RTX 5080 frame bench, re-pinned to PR 2357's head after issue 2336
rem run 11 (the cut batch join fix and skip_lods for speculative cuts). Replaces OPUS2357_BENCH5080.bat (attempt
rem out_20261130_153821_28729, NEW 7cfdb97d against OLD 0fdc4abc: FAILED, NEW frames 3 to 4x slower, NEW deaths run 4
rem hung at quit; relay pc-out-opus2357bench1130). That bat lives only on the PC, so this one rebuilds its shape from the
rem relayed logs: per pin, import, then five launches of res://bench/scene_gate.tscn (#207: 20 ships plus wings, storm
rem map, engagement camera, 1920x1080 Forward+, modes base and deaths, 3 sessions each, --trace), NEW first then OLD.
rem Built from tools/pc/jobs/opus_job_template.bat. GPU solo, overnight, every Codex lane paused (R293).
rem
rem Pins: PIN_NEW is PR 2357's head after run 11 (codex/issue-2336). PIN_OLD is the main commit that head merged in, so
rem the only difference is the PR. Both fail closed while they are placeholders.
rem Grading (the Board): NEW base and deaths frame median and p99 no worse than OLD beyond run-to-run spread (the last
rem bench: OLD base p99 23 to 36 ms), base session 3 flat after the first death, 0 late shaders, and no hang or Jolt
rem "maximum number of jobs" line in any NEW run (the watchdog stops a hang; a stopped run is a failed step).
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2357bench5080b"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2357"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: exact 40-character commits
set "PIN_NEW=9bdcc95f9d8910b01cb1fa856a4aa6ba1af8cf0b"
set "PIN_OLD=140eaec594680e65e99b387eb34ee95733fecc68"
powershell -NoProfile -Command "foreach ($p in @($env:PIN_NEW, $env:PIN_OLD)) { if ($p -notmatch '^[0-9a-f]{40}$' -or $p -eq ('0' * 40)) { exit 2 } }"
if errorlevel 1 (echo FAILED: PIN_NEW or PIN_OLD is not a full 40-character commit: %PIN_NEW% %PIN_OLD% & exit /b 2)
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
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%
rem Lane evidence only (the sequencer pauses the lanes): any Codex process still running at the start is listed.
tasklist /fi "imagename eq codex.exe" > "%OJ_OUT%\lanes_at_start.txt" 2>&1

call :one new %PIN_NEW%
call :one old %PIN_OLD%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "JW_STEP=%1 import" & set "JW_EXPECT=%O%\import.txt" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if defined JW_STOP exit /b 1
for %%N in (1 2 3 4 5) do call :gate %1 %%N
exit /b 0

rem ---- one scene gate launch: <name> <run number>
:gate
set "GO=%O%\deaths%2"
if not exist "%GO%" mkdir "%GO%"
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_before.txt" 2>&1
set "PC_GPU_MODE=solo"
set "JW_CONTINUE=1"
set "JW_STEP=%1 deaths run %2" & set "JW_EXPECT=%GO%\scene_gate.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%GO%" --modes base,deaths --sessions 3 --trace > "%O%\deaths%2.txt" 2>&1
set "PC_GPU_MODE="
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_after.txt" 2>&1
findstr /l /c:"[scene_gate] DONE" "%O%\deaths%2.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 deaths run %2: no DONE line, see deaths%2.txt")
findstr /i /c:"maximum number of jobs" "%O%\deaths%2.txt" > nul
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 deaths run %2: Jolt ran out of jobs, see deaths%2.txt")
exit /b 0
