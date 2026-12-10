@echo off
rem Double-click: measure how loud the battle effects sit against the music (issue 3118).
rem Plays the same bot battle three times headless (full mix, music only, effects only, default settings), about 4 minutes,
rem then writes godot\audio\test\results\mix_capture\report.md and full.mp3, music.mp3, effects.mp3 to listen to.
rem Needs node and ffmpeg (on PATH, or set FFMPEG_EXE). Optional: set GODOT_EXE, or pass its full path as argument 1.
setlocal enableextensions disabledelayedexpansion
set "ROOT=%~dp0..\.."
set "GODOT=%~1"
if not defined GODOT set "GODOT=%GODOT_EXE%"
if not defined GODOT if exist "%~dp0godot_path.txt" set /p GODOT=<"%~dp0godot_path.txt"
set "NODE="
for %%D in ("%ROOT%") do set "SEARCH=%%~fD"
rem Find the PC bundle above build or any board lane checkout, as in audio_checks.bat.
:bundle
if not defined NODE if exist "%SEARCH%\node\node.exe" set "NODE=%SEARCH%\node\node.exe"
if not defined GODOT if exist "%SEARCH%\godot_path.txt" set /p GODOT=<"%SEARCH%\godot_path.txt"
for %%D in ("%SEARCH%\..") do set "NEXT=%%~fD"
if /i "%NEXT%"=="%SEARCH%" goto :bundle_done
set "SEARCH=%NEXT%"
goto :bundle
:bundle_done
if not defined GODOT if exist "%USERPROFILE%\Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe" set "GODOT=%USERPROFILE%\Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe"
if not defined NODE set "NODE=node"
if not exist "%GODOT%" (
  echo FAIL: Godot console exe not found. Set GODOT_EXE to its full path.
  if not "%~2"=="nopause" pause
  exit /b 1
)
set "GODOT_EXE=%GODOT%"
"%NODE%" "%ROOT%\tools\audio\mix_loudness.js"
set "RESULT=%ERRORLEVEL%"
echo.
if "%RESULT%"=="0" (echo Mix in target.) else (echo See the report: the mix is out of target or a step failed.)
if not "%~2"=="nopause" pause
exit /b %RESULT%
