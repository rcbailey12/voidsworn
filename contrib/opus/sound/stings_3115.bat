@echo off
setlocal enableextensions disabledelayedexpansion
rem Issue 3115 victory, boss victory and defeat stings, generation only. Dry run by default.
rem Paid run (Board, R457 standing OK): stings_3115.bat --live <output-folder>
rem   12 takes, about 1,800 credits. Reuse the same output folder to resume; never a second folder for the same takes.
rem   Then relay the output folder's mp3s to voidsworn-relay branch pc-out-stings3115.
set "ROOT=%~dp0..\..\.."
set "LIST=%ROOT%\contrib\opus\sound\elevenlabs_stings_3115.json"
set "GEN=%ROOT%\contrib\opus\tools\sound\elevenlabs_gen.js"
set "MODE=--dry"
set "OUT=%TEMP%\elevenlabs_stings_3115_dry"
if not "%~1"=="" if /i not "%~1"=="--dry" if /i not "%~1"=="--live" goto :usage
if not "%~2"=="" set "OUT=%~2"
if /i "%~1"=="--live" (
  if "%~2"=="" goto :usage
  set "MODE="
)
for /f "usebackq delims=" %%C in (`node -p "require(process.argv[1]).max_credits" "%LIST%"`) do set "MAX=%%C"
if not defined MAX exit /b 1
node "%GEN%" --list "%LIST%" --out "%OUT%" --max-credits %MAX% %MODE%
exit /b %errorlevel%

:usage
echo Usage: stings_3115.bat [--dry [output-folder]] or stings_3115.bat --live output-folder
exit /b 2
