@echo off
rem Issue 3136 run 1: today vs head look at the shipyard bay and the gas giant's great storm, with the installed hulls.
rem The Board queues it with the reviewed head and today's main: OPUS3136_LOOK.bat <head 40-character commit> <main 40-character commit>
rem Each side runs two capture scripts from the head (copied into the main checkout for the "today" side):
rem   ui/campaign/shipyard_bay_shots.gd  the whole SY-A shipyard screen and the bay crop, the real flagship
rem   world/storm_spot_shots.gd               three gas giant palettes turned so the great storm faces the camera
rem Out: OJ_OUT\look\today and OJ_OUT\look\head (relay these for the Neon look, then Ryan).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3136"
set "LABEL=3136"
set "TOOLS=godot"
set "PIN_NEW=%~1"
set "PIN_OLD=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_OLD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the head and main 40-character commits & exit /b 2)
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

set "SCRIPTS=%OJ_OUT%\scripts"
call :side head new %PIN_NEW%
if not errorlevel 1 call :side today old %PIN_OLD%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one side: %1 the picture tag, %2 the checkout name, %3 its commit
:side
call "%HEAD%" checkout %2 %3
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
if "%2"=="new" (
  if not exist "%SCRIPTS%" mkdir "%SCRIPTS%"
  copy /y "%OJ_REPO%\godot\ui\campaign\shipyard_bay_shots.gd" "%SCRIPTS%\" > nul
  copy /y "%OJ_REPO%\godot\world\storm_spot_shots.gd" "%SCRIPTS%\" > nul
) else (
  copy /y "%SCRIPTS%\shipyard_bay_shots.gd" "%OJ_REPO%\godot\ui\campaign\" > nul
  copy /y "%SCRIPTS%\storm_spot_shots.gd" "%OJ_REPO%\godot\world\" > nul
)
set "O=%OJ_OUT%\look\%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "JW_STEP=%1 shipyard" & set "JW_EXPECT=%O%\SY-A_bay_%1_real.png.provenance.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --resolution 1920x1080 --script res://ui/campaign/shipyard_bay_shots.gd -- --out "%O%" --tag %1 > "%O%\shipyard_console.txt" 2>&1
if errorlevel 1 exit /b 1
set "JW_STEP=%1 storm" & set "JW_EXPECT=%O%\storm_alt0_close_%1.png.provenance.json" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --resolution 1280x720 --script res://world/storm_spot_shots.gd -- --out "%O%" --tag %1 > "%O%\storm_console.txt" 2>&1
if errorlevel 1 exit /b 1
exit /b 0
