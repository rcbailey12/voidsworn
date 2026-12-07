@echo off
rem Issue 207, res part only (bench207_scene_gate.bat already runs it): base against the 3D drawn at 2560x1440 and 3840x2160
rem screens), paired with base, 3 sessions. Runs after bench207_scene_gate.bat on its clone (updated to the branch tip).
rem Output: Downloads\voidsworn_test\opus207\out\run3_res\ and run3_res_log.txt.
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
echo res start %date% %time% >> "%O%\status.txt"
git -C "%R%" fetch --depth 1 origin opus/issue-207 > "%O%\git_log_res.txt" 2>&1
if errorlevel 1 (set "FAILMSG=git fetch opus/issue-207 failed; see %O%\git_log_res.txt" & goto fail)
git -C "%R%" reset --hard FETCH_HEAD >> "%O%\git_log_res.txt" 2>&1
if errorlevel 1 (set "FAILMSG=git reset to FETCH_HEAD failed; see %O%\git_log_res.txt" & goto fail)
git -C "%R%" log -1 --format=%%H > "%O%\commit_res.txt" 2>&1
rem Use the installed watchdog, never the old checkout being measured.
set "TMO=%~dp0..\tmo.bat"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "Q=--query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used"
nvidia-smi %Q% --format=csv,noheader >> "%O%\gpu_state.txt" 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; Set-Content -LiteralPath (Join-Path $env:O 'run3_res_started.txt') -Value 'bench run3_res started'"
if errorlevel 1 (set "FAILMSG=could not write the fresh run marker %O%\run3_res_started.txt" & goto fail)
call "%TMO%" 1800 "%G%" --path "%R%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%O%\run3_res" --modes base,res_1440,res_2160 > "%O%\run3_res_log.txt" 2>&1
set "RC=%ERRORLEVEL%"
nvidia-smi %Q% --format=csv,noheader >> "%O%\gpu_state.txt" 2>&1
if not "%RC%"=="0" (set "FAILMSG=bench run3_res exit %RC%; see %O%\run3_res_log.txt" & goto fail)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $m=Get-Item -LiteralPath (Join-Path $env:O 'run3_res_started.txt'); $r=Get-Item -LiteralPath (Join-Path $env:O 'run3_res\scene_gate.json'); if ($r.LastWriteTimeUtc -le $m.LastWriteTimeUtc) { exit 1 }"
if errorlevel 1 (set "FAILMSG=bench run3_res wrote no fresh scene_gate.json; see %O%\run3_res_log.txt" & goto fail)
echo res done %date% %time% >> "%O%\status.txt"
dir /b /s "%O%" > "%O%\files.txt"
cd /d "%VT%\build"
exit /b 0
:fail
echo FAILED: %FAILMSG%
echo FAILED: %FAILMSG% >> "%O%\status.txt"
dir /b /s "%O%" > "%O%\files.txt" 2>nul
cd /d "%VT%\build" 2>nul
exit /b 1
