@echo off
rem Refs #2924. Scratch build and checks. Capture is for the Board GPU lane only.
setlocal EnableExtensions
set "KIT=%~dp0"
for %%I in ("%KIT%..\..\..\..") do set "REPO=%%~fI"
for %%I in ("%REPO%\..") do set "BOARD=%%~fI"
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "BL=%VT%\blender\blender-4.5.14-windows-x64"
set "PY=%BL%\4.5\python\bin\python.exe"
set "GD=%VT%\godot\Godot_v4.7.2-stable_win64_console.exe"
set "TMO=%REPO%\tools\pc\tmo.bat"
set "SHOTS=%BOARD%\issue-2924\shots"
set "WORK=%TEMP%\shipyard-2924-%RANDOM%-%RANDOM%"
if not "%~2"=="" set "WORK=%~f2"
if /i "%~1"=="capture" goto :go
if /i "%~1"=="verify" goto :go
echo Usage: pilot_run.bat verify or pilot_run.bat capture [scratch]
exit /b 2

:go
set "PYTHONDONTWRITEBYTECODE=1"
rem Run 7: the yard and station bake the ships' paint stack in Cycles (GPU when admitted), 4 atlas groups each at 4096.
set "PC_GPU_MODE=shared"
echo S2 scratch: "%WORK%"
call "%TMO%" 3600 "%BL%\blender.exe" -b -t 5 --python-exit-code 1 -P "%KIT%build.py" -- --out "%WORK%"
if errorlevel 1 goto :bad
call "%TMO%" 3600 "%BL%\blender.exe" -b -t 5 --python-exit-code 1 -P "%KIT%..\hegemony_station\neutral_bake.py" -- --out "%WORK%"
if errorlevel 1 goto :bad
for %%C in (station_T2 station_outpost station_T2_broken) do (
  "%PY%" "%REPO%\tools\recipe\detail_check.py" --station "%WORK%\%%C"
  if errorlevel 1 goto :bad
  "%PY%" "%REPO%\tools\recipe\check_export.py" --station "%WORK%\%%C" --selftest
  if errorlevel 1 goto :bad
)
for %%C in (S2 S2w) do (
  "%PY%" "%REPO%\tools\recipe\check_export.py" "%WORK%\%%C\recipe.json" "%WORK%\%%C"
  if errorlevel 1 goto :bad
)
"%PY%" "%KIT%selftest.py" "%WORK%"
if errorlevel 1 goto :bad
for %%C in (S2 S2w station_T2 station_T2_broken) do (
  call "%TMO%" 300 "%GD%" --headless --path "%REPO%\godot" --script "%KIT%pilot.gd" -- "%WORK%" %%C --verify
  if errorlevel 1 goto :bad
)
if /i "%~1"=="verify" exit /b 0
set "PC_GPU_MODE=shared"
set "TMO_GODOT_PROOF=1"
for %%C in (S2 S2w station_T2 station_T2_broken) do (
  call "%TMO%" 900 "%GD%" --path "%REPO%\godot" --rendering-method forward_plus --windowed --resolution 1280x720 --script "%KIT%pilot.gd" -- "%WORK%" %%C "%SHOTS%"
  if errorlevel 1 goto :bad
)
echo PASS pilot bake, not installed. Pictures: "%SHOTS%"
exit /b 0

:bad
echo FAILED shipyard pilot. Check the console and "%WORK%".
exit /b 1
