@echo off
rem Issue 3061 (R554 item 1): the shield cage. The Board queues it with reviewed 40-character commits:
rem   OPUS3061_CAGE.bat <head commit> <control commit>
rem   head:    PR 3091's head (has godot/bench/look_moments_3061.json and tools/pc/jobs/cage_3061_report.js)
rem   control: main before the PR
rem Every Godot start runs under the watchdog, its throwaway profile and the solo GPU claim (PC_GPU_MODE=solo), on the
rem installed V16_37 and I15_11 (plus H9_23 Meridian and C15s_23 Hullbreakers for their collapse rows). Four sides, one rows file (copied from the head before the slot moves):
rem   head         the cage (default): shape check on the installed glbs, then the look rows
rem   head_fitted  the same checkout with VS_SHIELD_LOOK=fitted (today's fitted shell, the control row in the head)
rem   head_edge    the same checkout with VS_SHIELD_REST=edge (Neon's mid option: thin edge while hovered or selected)
rem   control      main, the same rows
rem Rows (bench/look_moments_3061.json, cameras 170 and 26): rest, rest with the ship selected, a full-shield hit, a weak
rem hit, the collapse at +0.1 / +0.45 / +0.95 / +1.35 s (the Prism cascade peaks near +0.95) and a collapse clip.
rem summary.md in the out folder: the shape numbers, every row and camera per side, every nonzero return. Every row at
rem both cameras must exist on all four sides (a clip with all its frames), or the summary says INCOMPLETE and the job
rem fails. Each side's return codes are written to <side>\rc.txt so the summary lists every nonzero one.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3061"
set "LABEL=3061"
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
set "OJ_NEED_HULLS=V16_37 I15_11 H9_23 C15s_23"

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

rem The shield settings come only from this job's sides; clear any left in the shell.
set "VS_SHIELD_LOOK="
set "VS_SHIELD_REST="
set "VS_SHIELD_QUALITY="
set "PC_GPU_MODE=solo"
rem A side that stops early is recorded as a failure, and the other sides still run.
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt" & goto control)
set "VS_SHIELD_LOOK=fitted"
call :look head_fitted %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head_fitted side stopped early, see head_fitted\rc.txt")
set "VS_SHIELD_LOOK="
set "VS_SHIELD_REST=edge"
call :look head_edge %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head_edge side stopped early, see head_edge\rc.txt")
set "VS_SHIELD_REST="
:control
set "VS_SHIELD_LOOK="
set "VS_SHIELD_REST="
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
set "PC_GPU_MODE="
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (head only) rows copy and shape check, then the look rows.
:one
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
call "%HEAD%" checkout %1 %2
set "RC=%ERRORLEVEL%"
>> "%O%\rc.txt" echo checkout %RC%
if not "%RC%"=="0" exit /b 1
call "%HEAD%" ships
set "RC=%ERRORLEVEL%"
>> "%O%\rc.txt" echo ships %RC%
if not "%RC%"=="0" exit /b 1
set "JW_STEP=%1 import" & set "JW_EXPECT=" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
set "RC=%ERRORLEVEL%"
>> "%O%\rc.txt" echo import %RC%
if not "%RC%"=="0" exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_look
if not exist "%OJ_REPO%\godot\bench\look_moments_3061.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3061.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3061.json" "%OJ_OUT%\look_moments_3061.json" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\cage_3061_report.js" "%OJ_OUT%\cage_3061_report.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
rem The shape check on the installed (baked) hulls: clearance, smoothness and outside corners for V16_37 and I15_11.
set "SHIPS=%OJ_REPO%\godot\assets\ships"
set "JW_STEP=head shape check" & set "JW_CONTINUE=1" & set "JW_EXPECT=" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://fx/test/shield_cage_3061_check.gd -- --glb "%SHIPS%\V16_37\V16_37.glb" --glb "%SHIPS%\I15_11\I15_11.glb" > "%O%\shape.txt" 2>&1
set "RC=%ERRORLEVEL%"
>> "%O%\rc.txt" echo shape %RC%
findstr /l /c:"shield_cage_3061_check: PASS" "%O%\shape.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head shape check did not pass, see head\shape.txt")
:one_look
call :look %1 %2
exit /b %ERRORLEVEL%

rem ---- the look rows for one side (folder %1) on the checked-out commit %2, with the shield settings already set.
:look
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
>> "%O%\rc.txt" echo settings VS_SHIELD_LOOK=%VS_SHIELD_LOOK% VS_SHIELD_REST=%VS_SHIELD_REST%
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3061.json" --commit %2 > "%O%\look.txt" 2>&1
set "RC=%ERRORLEVEL%"
>> "%O%\rc.txt" echo look %RC%
if not "%RC%"=="0" exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- summary.md: shape numbers, every expected row and camera per side, every nonzero return. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\cage_3061_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\cage_3061_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
