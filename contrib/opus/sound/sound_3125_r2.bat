@echo off
setlocal enableextensions disabledelayedexpansion
rem Issue 3125 run 2 re-roll: shield_break_sunward, shield_break_meridian, evt_asteroid_scrape (4 takes each). Dry run by default.
rem Paid run (once Ryan says go; R457 standing OK once approved):
rem   sound_3125_r2.bat --live "%USERPROFILE%\Downloads\voidsworn_test\sound_3125_r2" [--no-relay]
rem 12 takes, 17.6 s: dry run estimate 704 credits (40/s), expected real charge about 195 credits (11/s), hard stop 780.
rem Reuse the same output folder to resume; never a second folder for the same takes.
rem After --live exits 0 (all takes made), relays the output folder to voidsworn-relay-2 branch pc-out-3125r2 via tools_live relay_push.ps1.
set "ROOT=%~dp0..\..\.."
set "LIST=%ROOT%\contrib\opus\sound\elevenlabs_3125_r2.json"
set "GEN=%ROOT%\contrib\opus\tools\sound\elevenlabs_gen.js"
set "MODE=--dry"
set "OUT=%TEMP%\elevenlabs_3125_r2_dry"
set "DO_RELAY=1"
if not "%~1"=="" if /i not "%~1"=="--dry" if /i not "%~1"=="--live" goto :usage
if not "%~2"=="" set "OUT=%~2"
if not "%~3"=="" (
  if /i "%~3"=="--no-relay" (set "DO_RELAY=0") else goto :usage
)
if /i "%~1"=="--live" (
  if "%~2"=="" goto :usage
  set "MODE="
)
for /f "usebackq delims=" %%C in (`node -p "require(process.argv[1]).max_credits" "%LIST%"`) do set "MAX=%%C"
if not defined MAX exit /b 1
node "%GEN%" --list "%LIST%" --out "%OUT%" --max-credits %MAX% %MODE%
set "RC=%errorlevel%"
if not "%RC%"=="0" (
  if "%~1"=="" pause
  exit /b %RC%
)
if defined MODE (
  if "%~1"=="" pause
  exit /b 0
)
if "%DO_RELAY%"=="0" exit /b 0
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
set "RELAY_PS="
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\relay_push.ps1" set "RELAY_PS=%VT%\tools_live\%TLV%\pc\relay_push.ps1"
if not defined RELAY_PS if exist "%ROOT%\tools\pc\relay_push.ps1" set "RELAY_PS=%ROOT%\tools\pc\relay_push.ps1"
if not defined RELAY_PS (
  echo FAILED: relay_push.ps1 not found under tools_live or repo
  exit /b 1
)
findstr /c:"voidsworn-relay-2" "%RELAY_PS%" >nul 2>&1
if errorlevel 1 (
  echo FAILED: %RELAY_PS% does not target voidsworn-relay-2; update tools_live first
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%RELAY_PS%" 3125r2 "%OUT%" results
exit /b %errorlevel%

:usage
echo Usage: sound_3125_r2.bat [--dry [output-folder]] or sound_3125_r2.bat --live output-folder [--no-relay]
exit /b 2
