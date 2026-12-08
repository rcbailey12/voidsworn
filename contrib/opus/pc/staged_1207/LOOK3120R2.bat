@echo off
rem PC_GPU_QUEUE=staged 1 4
rem Issue 3120 run 2 (Refs #3120, PR 3126): the medium galaxy (Ryan Dec 7 15:49 UTC, 12 to 14 deg) on three boards
rem (deep, frontier, dead star) at cameras 170 and 26, ships hidden for the edge crops and shown with the galaxy right
rem behind a hull. "new" = the PR head, "old" = main for the before pictures (the capture script is copied from new).
rem Made from tools/pc/jobs/opus_job_template.bat. Results relay to pc-out-3120r2. Never edit once queued.
setlocal EnableExtensions
set "JOB=3120r2"
set "LABEL=3120"
set "TOOLS=godot"
set "PIN_NEW=6747b64be5ff58f94fc753dd4a9605029b3f1985"
set "PIN_OLD=24545aea488fdfe1e06b891de77837ac28382d21"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
rem The old pin gets the run 2 capture script copied into godot\world (main has none), a new file in the checkout.
set "OJ_LEAN_SLOT=0"
set "OJ_PRIVATE_SLOT_REASON=old pin gets godot\world\galaxy_edge_shots.gd copied in from the new pin"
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
set "SHOTS=%OJ_OUT%\galaxy_edge_shots.gd"
if "%1"=="new" copy /y "%OJ_REPO%\godot\world\galaxy_edge_shots.gd" "%SHOTS%" > nul || (call "%JW%" fail "%1 capture script copy failed" & exit /b 1)
if "%1"=="old" copy /y "%SHOTS%" "%OJ_REPO%\godot\world\galaxy_edge_shots.gd" > nul || (call "%JW%" fail "%1 capture script copy failed" & exit /b 1)
if not exist "%OJ_REPO%\godot\world\galaxy_edge_shots.gd" (call "%JW%" fail "%1 capture script missing" & exit /b 1)
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%1"=="new" (
  set "JW_STEP=new galaxy_edge_check" & set "JW_CONTINUE=1" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://world/test/galaxy_edge_check.gd > "%O%\galaxy_edge_check.txt" 2>&1
)
for %%R in (deep frontier deadstar) do (
  set "JW_STEP=%1 %%R" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\%%R_%1_c170.png;%O%\%%R_%1_c26.png;%O%\%%R_%1_c170_ships.png;%O%\%%R_%1_c26_ships.png" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 2560x1440 --script res://world/galaxy_edge_shots.gd -- --out "%O%" --region %%R --tag %1 --cams 170,26 --ships > "%O%\log_%%R.txt" 2>&1
)
exit /b 0
