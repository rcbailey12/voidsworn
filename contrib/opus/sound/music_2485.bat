@echo off
setlocal enableextensions disabledelayedexpansion
rem Issue 2485 battle and map music, generation only. Dry run by default.
rem Paid run (Board, R457 standing OK): music_2485.bat --live <output-folder> [B or M]
rem   B = the four battle pairs with stems (Directorate, Hullbreakers, Eclipse, boss), M = the three map loops.
rem   Leave the wave off to make both. Reuse the same output folder to resume; never a second folder for the same takes.
set "ROOT=%~dp0..\..\.."
set "LIST=%ROOT%\contrib\opus\sound\elevenlabs_music_2485.json"
set "GEN=%ROOT%\contrib\opus\tools\sound\elevenlabs_gen.js"
set "MODE=--dry"
set "OUT=%TEMP%\elevenlabs_music_2485_dry"
set "WAVE=%~3"
if not "%~1"=="" if /i not "%~1"=="--dry" if /i not "%~1"=="--live" goto :usage
if not "%~2"=="" set "OUT=%~2"
if /i "%~1"=="--live" (
  if "%~2"=="" goto :usage
  set "MODE="
)
for /f "usebackq delims=" %%C in (`node -p "require(process.argv[1]).max_credits" "%LIST%"`) do set "MAX=%%C"
if not defined MAX exit /b 1
set "ONLY="
if defined WAVE (
  for /f "usebackq delims=" %%W in (`node -p "(require(process.argv[1]).waves[process.argv[2]]||[]).join(',')" "%LIST%" "%WAVE%"`) do set "ONLY=--only %%W"
  if not defined ONLY goto :usage
)
node "%GEN%" --list "%LIST%" --out "%OUT%" --max-credits %MAX% %ONLY% %MODE%
exit /b %errorlevel%

:usage
echo Usage: music_2485.bat [--dry [output-folder] [B^|M]] or music_2485.bat --live output-folder [B^|M]
exit /b 2
