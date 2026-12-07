@echo off
rem PC_GPU_QUEUE=staged 1 4
rem Issue 3225 run 1 (Refs #3225, PR 3229): UI bug fixes at 2560x1440 windowed, Forward+. Three stills per side:
rem battle_shelf_tip (KEEL HUD with a hover tip next to a ship plate outlined in ember, long weapon names, captain with
rem no perk), battle_pick_a_ship (the empty-selection shelf), shipyard (damaged fleet, CP-blocked hulls).
rem "new" = the PR head, "old" = main 1d4ee1b3 for the before pictures (the capture script is copied from new).
rem Made from tools/pc/jobs/opus_job_template.bat. Results relay to pc-out-3225r1. Never edit once queued.
setlocal EnableExtensions
set "JOB=3225r1"
set "LABEL=3225"
set "TOOLS=godot"
set "PIN_NEW=cdd5a319a12f7bf92445132b96824609a5725c4c"
set "PIN_OLD=1d4ee1b3467d64b1cf20a531ab519f7b2241bf06"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
rem The old pin gets the capture script copied into godot\bench (main has none), a new file in the checkout.
set "OJ_LEAN_SLOT=0"
set "OJ_PRIVATE_SLOT_REASON=old pin gets godot\bench\ui_bugs_3225_shots.gd copied in from the new pin"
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

call :one new %PIN_NEW%
if errorlevel 1 (call "%HEAD%" tail & exit /b 1)
if defined PIN_OLD call :one old %PIN_OLD%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
if "%OJ_REPO%"=="" exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "SHOTS=%OJ_OUT%\ui_bugs_3225_shots.gd"
if "%1"=="new" copy /y "%OJ_REPO%\godot\bench\ui_bugs_3225_shots.gd" "%SHOTS%" > nul || (echo FAILED: capture script copy failed in the %1 checkout & exit /b 1)
if "%1"=="old" copy /y "%SHOTS%" "%OJ_REPO%\godot\bench\ui_bugs_3225_shots.gd" > nul || (echo FAILED: capture script copy failed in the %1 checkout & exit /b 1)
if not exist "%OJ_REPO%\godot\bench\ui_bugs_3225_shots.gd" (echo FAILED: no capture script in the %1 checkout & exit /b 1)
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
set "JW_STEP=%1 ui shots" & set "JW_EXPECT=%O%\ui3225_shipyard.png" & call "%JW%" run 600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 2560x1440 --script res://bench/ui_bugs_3225_shots.gd -- "%O%\ui3225_" > "%O%\shots.log" 2>&1
if errorlevel 1 exit /b 1
exit /b 0
