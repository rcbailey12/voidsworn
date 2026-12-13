@echo off
rem Issue 3055 run 1: the kept battle stage, timed before and after in one build, plus a 10-battle soak. Measure only.
rem The Board queues it with the reviewed head: OPUS3055_STAGE_CLOCK.bat <40-character commit>
rem Same launches as OPUS3010_LOAD_CLOCK.bat (PR 3015's clock, seed 1001, campaign seed 31, GPU solo, fresh profile):
rem   loadclock_stage    quick:4, campaign, second (quick:2) with the battle stage on (the game's default)
rem   loadclock_nostage  the same three with VS_BATTLE_STAGE=0: every battle built fresh, the "before" in the same build
rem   loadclock_stage soak  quick:10 with the stage on; soak_soak.jsonl holds nodes, orphans, stager keys, RAM and VRAM
rem                     before each battle and after the last (load_clock_drive.gd _soak_row); soak_b1_c26.png and
rem                     soak_b4_c26.png (and c170) compare battle 1 with battle 4 on the same stage; soak.md sums it up
rem load_clock_report.js writes summary.md in each folder. Done when (issue 3055): stage repeat click to first order
rem under 2.0 s (target 1.5 s), soak nodes and VRAM flat. The packaged-exe run is a separate Board job.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3055"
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
set "VS_LOAD_CLOCK_SEED=31"
set "VS_LOAD_CLOCK_QUICK_SEED=1001"
rem PC_GPU_SOLO_WHY=times battle loading from the click to the first order, stage off and on (main/load_clock.gd)
set "PC_GPU_MODE=solo"
set "VS_BATTLE_STAGE=0"
call :set loadclock_nostage
call :launch quick quick:4
call :launch campaign campaign
call :launch second quick:2
call :report
set "VS_BATTLE_STAGE="
call :set loadclock_stage
call :launch quick quick:4
call :launch campaign campaign
call :launch second quick:2
call :report
rem the soak: ten Quick battles on one stage, pictures of battle 1 and battle 4 (camera 170 and camera 26) beside the log;
rem stage_soak_report.js fails the job unless all ten finished, the final row after the last return is there and the
rem stage was used for all ten (Artoo on PR 3079); its leak numbers are measurements in soak.md
set "VS_LOAD_CLOCK_SHOTS=1,4"
call :launch soak quick:10
set "VS_LOAD_CLOCK_SHOTS="
set "JW_STEP=soak report" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\soak.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\stage_soak_report.js" "%O%" soak 10 > "%O%\soak_report_console.txt" 2>&1
set "PC_GPU_MODE="
set "VS_LOAD_CLOCK="
set "VS_LOAD_CLOCK_DRIVE="
findstr /l /c:"[loadclock] FAIL" /c:"SCRIPT ERROR" "%OJ_OUT%\loadclock_stage\*_console.txt" "%OJ_OUT%\loadclock_nostage\*_console.txt" > "%OJ_OUT%\errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "a launch logged [loadclock] FAIL or a script error: see errors.txt")
exit /b 0

:set
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
exit /b 0

:report
set "JW_STEP=summary %O%" & set "JW_EXPECT=%O%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\load_clock_report.js" "%O%" > "%O%\summary_console.txt" 2>&1
exit /b 0

rem ---- one plain launch: %1 the log name, %2 the drive. Optional: the game's exit code is only noted (a headless run
rem that leaves a battle for the title aborts at engine exit on main too, Dec 6); the summary step fails the job when
rem any launch is missing a battle line, and the FAIL check below catches a drive that gave up.
:launch
set "VS_LOAD_CLOCK=%O%\%1.jsonl"
set "VS_LOAD_CLOCK_DRIVE=%2"
set "JW_STEP=%1 launch" & set "JW_OPTIONAL=1" & set "JW_EXPECT=%O%\%1.jsonl" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" > "%O%\%1_console.txt" 2>&1
exit /b 0
