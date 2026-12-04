@echo off
rem Refs #2906. Queue from the checkout to test. Does not promote an export or use the player profile.
rem Usage: repro_2906.bat [matching candidate folder] [battle checkpoint from an earlier run]
rem With no arguments, export this already-imported checkout and capture the checkpoint once.
rem To repeat only the crash battle, pass the printed candidate folder and checkpoint path.
setlocal EnableExtensions DisableDelayedExpansion
for %%I in ("%~dp0..\..\..") do set "ROOT=%%~fI"
set "TMO=%ROOT%\tools\pc\tmo.bat"
set "G=%USERPROFILE%\Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe"
if not exist "%G%" (
  echo FAIL: Godot console not found at "%G%".
  exit /b 2
)
set "OUT=%TEMP%\voidsworn-repro-2906-%RANDOM%-%RANDOM%"
mkdir "%OUT%" || exit /b 2
echo Logs: "%OUT%"
set "CANDIDATE=%~f1"
set "CHECKPOINT=%~f2"
set "BOT=--bot-runs 1 --seed 1001 --fast 40"
set "TARGET=campaign seed 1001 battle 6, battle seed 2450868694, faction deathless"
set "PC_REAL_PROFILE="
set "TMO_GODOT_PROOF=1"
if defined CANDIDATE goto candidate_ready

set "CANDIDATE=%OUT%\candidate"
mkdir "%CANDIDATE%" || exit /b 2
if not defined PC_GODOT_EXPORT_TEMPLATES set "PC_GODOT_EXPORT_TEMPLATES=%APPDATA%\Godot\export_templates\4.7.2.stable"
set "TMO_STEP=2906 private release export"
call "%TMO%" 1800 "%G%" --headless --path "%ROOT%\godot" --export-release "Windows Desktop" "%CANDIDATE%\Voidsworn.exe" > "%OUT%\export.log" 2>&1
if errorlevel 1 (
  type "%OUT%\export.log"
  exit /b 2
)

:candidate_ready
for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck) do if not exist "%CANDIDATE%\%%F" (
  echo FAIL: missing %%F in "%CANDIDATE%".
  exit /b 2
)
echo Candidate: "%CANDIDATE%"
if defined CHECKPOINT goto checkpoint_ready

set "CHECKPOINT=%OUT%\battle6.var"
set "TMO_STEP=2906 capture seed 1001 battle 6"
call "%TMO%" 700 "%G%" --headless --path "%ROOT%\godot" -- %BOT% --bot-capture-battle 6 --battle-checkpoint "%CHECKPOINT%" --report "%OUT%\capture.json" > "%OUT%\capture.log" 2>&1
if errorlevel 1 goto capture_failed
findstr /l /c:"[bot-checkpoint] captured %TARGET%" "%OUT%\capture.log" || goto capture_failed

:checkpoint_ready
if not exist "%CHECKPOINT%" goto capture_failed
echo Checkpoint: "%CHECKPOINT%"
set "TMO_STEP=2906 replay exported game"
call "%TMO%" 240 "%CANDIDATE%\Voidsworn.console.exe" --headless -- %BOT% --bot-replay-battle "%CHECKPOINT%" --report "%OUT%\candidate.json" > "%OUT%\candidate.log" 2>&1
set "CANDIDATE_RC=%ERRORLEVEL%"
type "%OUT%\candidate.log"
echo Candidate exit: %CANDIDATE_RC%

rem Always compare the editor, even after an access violation. Keep any native backtrace it prints.
set "TMO_STEP=2906 replay editor console"
call "%TMO%" 240 "%G%" --headless --path "%ROOT%\godot" -- %BOT% --bot-replay-battle "%CHECKPOINT%" --report "%OUT%\editor.json" > "%OUT%\editor.log" 2>&1
set "EDITOR_RC=%ERRORLEVEL%"
type "%OUT%\editor.log"
echo Editor exit: %EDITOR_RC%
if not "%CANDIDATE_RC%"=="0" exit /b %CANDIDATE_RC%
if not "%EDITOR_RC%"=="0" exit /b %EDITOR_RC%
for %%F in (candidate editor) do (
  findstr /l /c:"[bot-checkpoint] replaying %TARGET%" "%OUT%\%%F.log" >nul || exit /b 1
  if not exist "%OUT%\%%F.json" exit /b 1
)
exit /b 0

:capture_failed
if exist "%OUT%\capture.log" type "%OUT%\capture.log"
echo FAIL: no checkpoint for the expected Eclipse battle.
exit /b 2
