@echo off
rem Issue 3112 (Ryan, Dec 6 2026: rockets and torpedoes "jump out of the ship, stop and then accerlate"): one continuous
rem launch speed curve. The Board queues it with reviewed 40-character commits:
rem   OPUS3112_LAUNCH.bat <head commit> <control commit>
rem   head:    the PR's head (has godot/fx/test/launch_speed_curve_check.gd and godot/bench/look_moments_3112.json)
rem   control: main before the PR
rem Head first, every Godot start under the watchdog, its throwaway profile and the solo GPU claim:
rem   probe     launch_speed_curve_check.gd: a torpedo, rockets and a star round traced per frame, speed only rises
rem             (pass lines "LAUNCH_SPEED_CURVE mode=off failures=0" and "mode=all failures=0")
rem   look      look_bench rows bench/look_moments_3112.json: a Sunward torpedo and a Hullbreaker rocket volley, each held
rem             on the firing ship and on both ships, clips 3 s at 30 fps from the order, cameras 170 and 26 (even sizes:
rem             960x540 and 1920x1080 cells)
rem Then control: the same rows file (copied from the head before the slot moves) on the control commit.
rem summary.md in the out folder: the trace lines, each side's clips side by side, any bench failure. Every row at both
rem cameras must exist on both sides with all 90 frames, and both sides must have measured the same installed fleet, or
rem the summary says INCOMPLETE and the job fails.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3112"
set "LABEL=3112"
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

rem A side that stops early is recorded as a failure, and the other side still runs (Artoo on PR 3083).
set "PC_GPU_MODE=solo"
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt")
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
set "PC_GPU_MODE="
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (head only) speed trace and rows copy, then the look rows.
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
if not exist "%OJ_REPO%\godot\bench\look_moments_3112.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3112.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3112.json" "%OJ_OUT%\look_moments_3112.json" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\launch_3112_report.js" "%OJ_OUT%\launch_3112_report.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
set "JW_STEP=head probe" & set "JW_CONTINUE=1" & set "JW_EXPECT=" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://fx/test/launch_speed_curve_check.gd > "%O%\probe.txt" 2>&1
findstr /l /c:"LAUNCH_SPEED_CURVE mode=all failures=0" "%O%\probe.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head launch speed trace did not pass, see head\probe.txt")
:one_look
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3112.json" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- summary.md: speed trace lines, every expected row and camera per side, the two sides' fleets. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\launch_3112_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\launch_3112_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
