@echo off
rem Refs #2486. Board launcher. Checks by default. Render only on an approved capture job.
rem neutral_pilot.bat [check^|capture] [installed_T2.glb] [review_picture_folder]
setlocal EnableExtensions DisableDelayedExpansion
for %%I in ("%~dp0..\..\..\..") do set "REPO=%%~fI"
set "KIT=%~dp0"
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "BASE=%~2"
if not defined BASE set "BASE=%VT%\build\godot\assets\ships\station_T2\station_T2.glb"
set "SHOTS=%~3"
if not defined SHOTS set "SHOTS=%VT%\board_b\issue-2486\shots"
set "B=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
set "GD=%VT%\godot\Godot_v4.7.2-stable_win64_console.exe"
set "PY=python"
if exist "%VT%\python_path.txt" set /p PY=<"%VT%\python_path.txt"
if /i not "%~1"=="" if /i not "%~1"=="check" if /i not "%~1"=="capture" exit /b 2
if not exist "%BASE%" (echo Missing installed station_T2 GLB: "%BASE%" & exit /b 2)
for /f %%I in ('powershell -NoProfile -Command "[guid]::NewGuid().ToString('n')"') do set "SCRATCH=%TEMP%\station2486_%%I"
if not defined SCRATCH exit /b 2
mkdir "%SCRATCH%"
if errorlevel 1 exit /b 1
echo Station pilot scratch: "%SCRATCH%"
set "PYTHONDONTWRITEBYTECODE=1"
rem Run 7 (issue 2924): the ships' paint stack bakes in Cycles (GPU when admitted), 4 atlas groups per asset.
set "PC_GPU_MODE=shared"
set "PC_GPU_ISSUE=2486"
set "TMO_STEP=2486 station pilot bake"
call "%REPO%\tools\pc\tmo.bat" 3600 "%B%" -b -t 6 --python-exit-code 1 -P "%KIT%neutral_bake.py" -- --out "%SCRATCH%"
if errorlevel 1 exit /b 1
for %%A in (station_T2 station_outpost station_T2_broken) do (
  "%PY%" "%REPO%\tools\recipe\detail_check.py" --station "%SCRATCH%\%%A"
  if errorlevel 1 exit /b 1
  "%PY%" "%REPO%\tools\recipe\check_export.py" --station "%SCRATCH%\%%A" --selftest --baseline "%BASE%"
  if errorlevel 1 exit /b 1
)
set "TMO_STEP=2486 station import and damage checks"
call "%REPO%\tools\pc\tmo.bat" 240 "%GD%" --headless --path "%REPO%\godot" --script "%KIT%neutral_pilot.gd" -- "%SCRATCH%" "%BASE%" --check
if errorlevel 1 exit /b 1
if /i not "%~1"=="capture" exit /b 0
set "RAW=%SCRATCH%\frames"
mkdir "%RAW%"
if errorlevel 1 exit /b 1
set "PC_GPU_MODE=shared"
set "TMO_STEP=2486 station pilot pictures"
set "TMO_EXPECT=%RAW%\station_T2_broken_anchors.png"
call "%REPO%\tools\pc\tmo.bat" 900 "%GD%" --path "%REPO%\godot" --rendering-method forward_plus --windowed --resolution 1280x720 --script "%KIT%neutral_pilot.gd" -- "%SCRATCH%" "%BASE%" "%RAW%"
if errorlevel 1 exit /b 1
"%PY%" "%KIT%neutral_pictures.py" "%RAW%" "%SHOTS%" "%BASE%"
if errorlevel 1 exit /b 1
echo Station pilot pictures: "%SHOTS%"
exit /b 0
