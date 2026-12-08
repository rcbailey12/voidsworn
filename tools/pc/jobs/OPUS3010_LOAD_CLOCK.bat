@echo off
rem Issue 3010 run 1: time battle loading in the real game, from the player's click to the first order. Measure only.
rem The Board queues it with the reviewed head: OPUS3010_LOAD_CLOCK.bat <40-character commit>
rem Three plain game launches (no command-line flags, so the game takes the player's own launch path and settings), each
rem with a fresh throwaway profile from the watchdog and the GPU held solo for timing:
rem   quick     title Quick battle four times, all the same battle (seed 1001): the first and three repeats, back to the
rem             title in between; summary.md fails any row whose seed, map or ships differ
rem   campaign  New run (campaign seed 31), the usual first choices, Jump to the first battle
rem   second    Quick battle twice in a new launch, to show what a second launch keeps on disk
rem VS_LOAD_CLOCK names each launch's log (main/load_clock.gd); VS_LOAD_CLOCK_DRIVE presses the buttons
rem (main/load_clock_drive.gd). It never gives an order. load_clock_report.js writes summary.md from the three logs.
rem No shared world bakes: a first-time player has none, so the first battle bakes its own (OJ_SHARED_WORLD=0).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3010"
set "LABEL=3010"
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
set "O=%OJ_OUT%\loadclock"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "VS_WORLD_CACHE="
set "VS_LOAD_CLOCK_SEED=31"
set "VS_LOAD_CLOCK_QUICK_SEED=1001"
rem PC_GPU_SOLO_WHY=times battle loading from the click to the first order (main/load_clock.gd)
set "PC_GPU_MODE=solo"
call :launch quick quick:4
call :launch campaign campaign
call :launch second quick:2
set "PC_GPU_MODE="
set "VS_LOAD_CLOCK="
set "VS_LOAD_CLOCK_DRIVE="
set "JW_STEP=summary" & set "JW_EXPECT=%O%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\load_clock_report.js" "%O%" > "%O%\summary_console.txt" 2>&1
findstr /l /c:"[loadclock] FAIL" /c:"SCRIPT ERROR" "%O%\quick_console.txt" "%O%\campaign_console.txt" "%O%\second_console.txt" > "%O%\errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "a launch logged [loadclock] FAIL or a script error: see loadclock\errors.txt")
exit /b 0

rem ---- one plain launch: %1 the log name, %2 the drive. Optional: the game's exit code is only noted (a headless run
rem that leaves a battle for the title aborts at engine exit on main too, Dec 6); the summary step fails the job when
rem any launch is missing a battle line, and the FAIL check below catches a drive that gave up.
:launch
set "VS_LOAD_CLOCK=%O%\%1.jsonl"
set "VS_LOAD_CLOCK_DRIVE=%2"
set "JW_STEP=%1 launch" & set "JW_OPTIONAL=1" & set "JW_EXPECT=%O%\%1.jsonl" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" > "%O%\%1_console.txt" 2>&1
exit /b 0
