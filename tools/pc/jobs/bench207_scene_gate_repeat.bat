@echo off
rem Issue 207: a second launch of every mode at the engagement camera (the gate view), for launch-to-launch spread.
rem Runs on the clone bench207_scene_gate.bat made (updated to the branch tip). Output: opus207\out\run4\.
rem Issue 3009 (P6): a failed git update, a failed Godot run or a missing fresh scene_gate.json fails this .bat with a
rem non-zero exit and a FAILED line in out\status.txt. It used to end with exit /b 0 whatever happened.
setlocal
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "W=%VT%\opus207"
set "R=%W%\repo"
set "O=%W%\out"
set "G="
if exist "%VT%\godot_path.txt" set /p G=<"%VT%\godot_path.txt"
if not exist "%O%" mkdir "%O%"
if not defined G (set "FAILMSG=no godot_path.txt at %VT%\godot_path.txt" & goto fail)
if not exist "%R%\.git" (set "FAILMSG=no clone: run bench207_scene_gate.bat first" & goto fail)
echo repeat start %date% %time% >> "%O%\status.txt"
git -C "%R%" fetch --depth 1 origin opus/issue-207 > "%O%\git_log_repeat.txt" 2>&1
if errorlevel 1 (set "FAILMSG=git fetch opus/issue-207 failed; see %O%\git_log_repeat.txt" & goto fail)
git -C "%R%" reset --hard FETCH_HEAD >> "%O%\git_log_repeat.txt" 2>&1
if errorlevel 1 (set "FAILMSG=git reset to FETCH_HEAD failed; see %O%\git_log_repeat.txt" & goto fail)
git -C "%R%" log -1 --format=%%H > "%O%\commit_repeat.txt" 2>&1
rem Use the installed watchdog, never the old checkout being measured.
set "TMO=%~dp0..\tmo.bat"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "Q=--query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used"
nvidia-smi %Q% --format=csv,noheader >> "%O%\gpu_state.txt" 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; Set-Content -LiteralPath (Join-Path $env:O 'run4_started.txt') -Value 'bench run4 started'"
if errorlevel 1 (set "FAILMSG=could not write the fresh run marker %O%\run4_started.txt" & goto fail)
call "%TMO%" 2400 "%G%" --path "%R%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%O%\run4" > "%O%\run4_log.txt" 2>&1
set "RC=%ERRORLEVEL%"
nvidia-smi %Q% --format=csv,noheader >> "%O%\gpu_state.txt" 2>&1
if not "%RC%"=="0" (set "FAILMSG=bench run4 exit %RC%; see %O%\run4_log.txt" & goto fail)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $m=Get-Item -LiteralPath (Join-Path $env:O 'run4_started.txt'); $r=Get-Item -LiteralPath (Join-Path $env:O 'run4\scene_gate.json'); if ($r.LastWriteTimeUtc -le $m.LastWriteTimeUtc) { exit 1 }"
if errorlevel 1 (set "FAILMSG=bench run4 wrote no fresh scene_gate.json; see %O%\run4_log.txt" & goto fail)
echo repeat done %date% %time% >> "%O%\status.txt"
dir /b /s "%O%" > "%O%\files.txt"
cd /d "%VT%\build"
exit /b 0
:fail
echo FAILED: %FAILMSG%
echo FAILED: %FAILMSG% >> "%O%\status.txt"
dir /b /s "%O%" > "%O%\files.txt" 2>nul
cd /d "%VT%\build" 2>nul
exit /b 1
