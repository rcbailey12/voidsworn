@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3063 (R554 item 3, R555): the effects director's PC packet. The Board queues it with reviewed 40-character commits:
rem   OPUS3063_FXDIR.bat <head commit> <control commit>
rem   head:    the PR 3085 head (has godot/bench/look_moments_3063.json and tools/pc/jobs/fxdir3063_summary.js)
rem   control: main, the commit the head was built on or later
rem Head first, then control, on the same installed hulls, every Godot start under the watchdog with its throwaway profile
rem and the shared GPU claim, solo only while a scene_gate step measures frame time (issue 3182 lint):
rem   look   look_bench rows V16_37 on I15_11 (battery and lance on the hull, shield break, death) at cameras 170 and 26
rem          (the control reads the head's rows file, copied into the out folder, so both draw the same rows)
rem   gate   scene_gate (20 ships, real battle scene, volleys about 3 a second): base, deaths and res_2160, 3 sessions
rem          each. res_2160 is the base load at 3840x2160 with no deaths; this packet makes no 4K capital-death claim
rem          (the #3087 slice bench owns that). The head runs it three times: director on, VS_FX_DIRECTOR=off, and
rem          VS_FX_BLAST_SHADOWS=off (director on, no blast shadows), so the summary gives the ms cost of the R555 blast
rem          shadows (Ryan's Dec 6 list item 7): head vs head_noshadow, and each run's frames with a shadow vs without.
rem summary.md in the out folder (fxdir3063_summary.js): every side needs 3 measured sessions of each mode, and every row
rem at both cameras must exist on head and control on one installed fleet, or the summary says INCOMPLETE and the job
rem fails (Artoo on PR 3085, as #3083). A side that stops early is recorded as a failure and the other side still runs.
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

rem Issue 3182 lint: solo only around the scene_gate timing step (in :gate); checkout, import and look rows share the GPU.
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt" & goto control)
set "VS_FX_DIRECTOR=off"
call :gate head_off
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head_off timing stopped early, see status.txt")
set "VS_FX_DIRECTOR="
set "VS_FX_BLAST_SHADOWS=off"
call :gate head_noshadow
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head_noshadow timing stopped early, see status.txt")
set "VS_FX_BLAST_SHADOWS="
:control
set "VS_FX_DIRECTOR="
set "VS_FX_BLAST_SHADOWS="
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (head only) rows and summary copy, the look rows, then the timing
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_look
if not exist "%OJ_REPO%\godot\bench\look_moments_3063.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3063.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3063.json" "%OJ_OUT%\look_moments_3063.json" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\fxdir3063_summary.js" "%OJ_OUT%\fxdir3063_summary.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the summary script into %OJ_OUT%" & exit /b 1)
:one_look
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 5400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3063.json" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" > "%O%\look_script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script error, see %1\look_script_errors.txt")
call :gate %1
exit /b %ERRORLEVEL%

rem ---- scene_gate timing on the current checkout, into %OJ_OUT%\<name>\gate
:gate
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "PC_GPU_MODE=solo"
set "JW_STEP=%1 scene gate" & set "JW_EXPECT=%O%\gate\scene_gate.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%O%\gate" --modes base,deaths,res_2160 --sessions 3 > "%O%\gate.txt" 2>&1
set "RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "TMO_FATAL_PATTERN="
if not "%RC%"=="0" exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\gate.txt" > "%O%\gate_script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: scene_gate logged a script error, see %1\gate_script_errors.txt")
exit /b 0

rem ---- summary.md: 3 sessions per mode on all four sides, the blast shadow cost, every row and camera on head and control, one fleet. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\fxdir3063_summary.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no summary script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\fxdir3063_summary.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
