@echo off
setlocal enableextensions disabledelayedexpansion
rem Wave H generation only. The Board runs the paid step after passing on Ryan's OK.
set "ROOT=%~dp0..\.."
set "LIST=%ROOT%\contrib\opus\sound\elevenlabs_waveh.json"
set "GEN=%ROOT%\contrib\opus\tools\sound\elevenlabs_gen.js"
set "MODE=--dry"
set "OUT=%TEMP%\elevenlabs_waveh_dry"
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
echo Usage: sound_waveh.bat [--dry [output-folder]] or sound_waveh.bat --live output-folder
exit /b 2
