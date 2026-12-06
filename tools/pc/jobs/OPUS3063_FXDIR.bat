@echo off
rem Issue 3063 (R554 item 3, R555): the effects director's PC packet. The Board queues it with reviewed 40-character commits:
rem   OPUS3063_FXDIR.bat <head commit> <control commit>
rem   head:    the PR 3085 head (has godot/bench/look_moments_3063.json and tools/pc/jobs/fxdir3063_summary.js)
rem   control: main, the commit the head was built on or later
rem Per commit, on the same installed hulls, every Godot start under the watchdog with its throwaway profile:
rem   look   look_bench rows V16_37 on I15_11 (battery and lance on the hull, shield break, death) at cameras 170 and 26
rem          (the control reads the head's rows file, so both draw the same rows)
rem   gate   scene_gate (20 ships, real battle scene, volleys about 3 a second): base, deaths and res_2160 (3D at
rem          3840x2160), 3 sessions each, GPU solo. The head runs it twice: director on, then VS_FX_DIRECTOR=off.
rem Then summary.md in the job's out folder (fxdir3063_summary.js). Every number is measured here, never claimed.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3063"
set "LABEL=3063"
set "TOOLS=godot node"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=V16_37 I15_11"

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

call :one head %PIN_HEAD%
if errorlevel 1 goto done
set "SUMMARY_JS=%OJ_REPO%\tools\pc\jobs\fxdir3063_summary.js"
set "ROWS=%OJ_REPO%\godot\bench\look_moments_3063.json"
copy /y "%SUMMARY_JS%" "%OJ_OUT%\fxdir3063_summary.js" > nul
copy /y "%ROWS%" "%OJ_OUT%\look_moments_3063.json" > nul
set "VS_FX_DIRECTOR=off"
call :gate head_off
set "VS_FX_DIRECTOR="
call :one control %PIN_CONTROL%
:done
node "%OJ_OUT%\fxdir3063_summary.js" "%OJ_OUT%" > "%OJ_OUT%\summary_log.txt" 2>&1
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, the look rows, then the timing
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "MOMENTS=res://bench/look_moments_3063.json"
if exist "%OJ_OUT%\look_moments_3063.json" set "MOMENTS=%OJ_OUT%\look_moments_3063.json"
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\moments.json" & call "%JW%" run 5400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%MOMENTS%" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
call :gate %1
exit /b %ERRORLEVEL%

rem ---- scene_gate timing on the current checkout, GPU solo, into %OJ_OUT%\<name>\gate
:gate
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "PC_GPU_MODE=solo"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "JW_STEP=%1 scene gate" & set "JW_EXPECT=%O%\gate\scene_gate.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%O%\gate" --modes base,deaths,res_2160 --sessions 3 > "%O%\gate.txt" 2>&1
set "RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "TMO_FATAL_PATTERN="
if not "%RC%"=="0" exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\gate.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: scene_gate logged a script error, see %1\script_errors.txt")
exit /b 0
