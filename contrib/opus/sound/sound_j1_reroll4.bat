@echo off
setlocal enableextensions disabledelayedexpansion
rem Issue 3147 run 3, Sound J1 re-roll 4: hulk_vent_ithar, acid_sizzle, shield_sputter, hit_heavy_debris at 2 s (4 takes each), generation only. Dry run by default.
rem Paid run: sound runs are standing OK (R457); the Board queues it on the PC.
rem   sound_j1_reroll4.bat --live <output-folder>
rem Reuse the same output folder to resume; never a second folder for the same takes.
set "ROOT=%~dp0..\..\.."
set "LIST=%ROOT%\contrib\opus\sound\elevenlabs_j1_reroll4.json"
set "GEN=%ROOT%\contrib\opus\tools\sound\elevenlabs_gen.js"
set "MODE=--dry"
set "OUT=%TEMP%\elevenlabs_j1_reroll4_dry"
if not "%~1"=="" if /i not "%~1"=="--dry" if /i not "%~1"=="--live" goto :usage
if not "%~2"=="" set "OUT=%~2"
if /i "%~1"=="--live" (
  if "%~2"=="" goto :usage
  set "MODE="
)
for /f "usebackq delims=" %%C in (`node -p "require(process.argv[1]).max_credits" "%LIST%"`) do set "MAX=%%C"
if not defined MAX exit /b 1
node "%GEN%" --list "%LIST%" --out "%OUT%" --max-credits %MAX% %MODE%
set "RC=%errorlevel%"
if "%~1"=="" pause
exit /b %RC%

:usage
echo Usage: sound_j1_reroll4.bat [--dry [output-folder]] or sound_j1_reroll4.bat --live output-folder
exit /b 2
