@echo off
rem Issue 3055 run 1, combat proof of the kept battle stage (Neon FIX FIRST on pc-out-3055r1). Pictures and checks only.
rem The Board queues it with the reviewed head: OPUS3055_COMBAT.bat <40-character commit>
rem Two plain launches with the load clock's combat drive (main/load_clock_drive.gd "combat"): three Quick battles,
rem A (seed 1001, Ashfall, storm map, ambush), B (seed 2002, Meridian, planet map, sector 3 sky), A again. Each is fought
rem by the AI on both sides at Fast speed, with camera 170 and camera 26 pictures at its start, first hit, a breach, the
rem first death and its wreck smoke; then back to the title.
rem   combat_nostage  VS_BATTLE_STAGE=0, every battle built fresh (the before)
rem   combat_stage    the battle stage on, the game's default (the after)
rem stage_combat_report.js writes combat.md: both launches fought all three battles, no script error, no debris plate on
rem the title, and no more exit leak lines with the stage on than off; then the picture pairs for Neon.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3055combat"
set "LABEL=3055"
set "TOOLS=godot node"
set "PIN_NEW=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=0"
set "OJ_COLD_WORLD_REASON=a first-time player has no world bakes; the first battle must bake its own as the game does"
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

call :one
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout new %PIN_NEW%
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "JW_STEP=import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%OJ_OUT%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "VS_WORLD_CACHE="
set "VS_BATTLE_STAGE=0"
call :launch combat_nostage
set "VS_BATTLE_STAGE="
call :launch combat_stage
set "VS_LOAD_CLOCK="
set "VS_LOAD_CLOCK_DRIVE="
set "JW_STEP=combat report" & set "JW_EXPECT=%OJ_OUT%\combat.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\stage_combat_report.js" "%OJ_OUT%" > "%OJ_OUT%\combat_report_console.txt" 2>&1
exit /b 0

rem ---- one plain launch of the combat drive into folder %1. Optional: the exit code is only noted (a run that leaves a
rem battle for the title aborts at engine exit on main too); the report step fails the job on anything missing.
:launch
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "VS_LOAD_CLOCK=%O%\combat.jsonl"
set "VS_LOAD_CLOCK_DRIVE=combat"
set "JW_STEP=%1 launch" & set "JW_OPTIONAL=1" & set "JW_EXPECT=%O%\combat.jsonl" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" > "%O%\combat_console.txt" 2>&1
exit /b 0
