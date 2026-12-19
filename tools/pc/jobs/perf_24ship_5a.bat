@echo off
rem PC_GPU_QUEUE=solo
rem Issue 4143. Run from a clean pinned checkout with installed ships and a warm Godot cache.
rem perf_24ship_5a.bat NEW_OUT [1920x1080 or 2560x1440] [stress or historical]
rem Optional positive limits in ms: PERF_MAX_FRAME_MS, PERF_MAX_BREACH_MS, PERF_MAX_COMBAT_P99_MS.
setlocal EnableExtensions DisableDelayedExpansion
set "TMO_FATAL_PATTERN=SHADER ERROR"
if "%~1"=="" goto usage
if not "%~4"=="" goto usage
set "O=%~f1"
if exist "%O%" goto usage
set "SIZE=%~2"
if not defined SIZE set "SIZE=1920x1080"
if not "%SIZE%"=="1920x1080" if not "%SIZE%"=="2560x1440" goto usage
set "MODE=%~3"
if not defined MODE set "MODE=stress"
if not "%MODE%"=="stress" if not "%MODE%"=="historical" goto usage
set "GATES="
if defined PERF_MAX_FRAME_MS set "GATES=--max-frame-ms %PERF_MAX_FRAME_MS%"
if defined PERF_MAX_BREACH_MS set "GATES=%GATES% --max-breach-ms %PERF_MAX_BREACH_MS%"
if defined PERF_MAX_COMBAT_P99_MS set "GATES=%GATES% --max-combat-p99-ms %PERF_MAX_COMBAT_P99_MS%"
for %%I in ("%~dp0..\..\..") do set "R=%%~fI"
if not exist "%R%\godot\.godot\global_script_class_cache.cfg" (echo Missing warm Godot cache & exit /b 2)
findstr /b /c:"GPU cleared" "%USERPROFILE%\Downloads\voidsworn_test\gpu_go.txt" >nul || exit /b 2
git -C "%R%" diff --quiet HEAD -- godot || (echo Need a clean Godot checkout & exit /b 2)
set "SHA="
for /f "delims=" %%H in ('git -C "%R%" rev-parse --verify HEAD') do set "SHA=%%H"
if not defined SHA exit /b 2
set "JW=%R%\tools\pc\job_wrap.bat"
set "PC_REAL_PROFILE=0"
call "%JW%" init "%O%" "4143" "godot"
if errorlevel 1 exit /b %ERRORLEVEL%
set "JW_STEP=perf24 %MODE% %SIZE% %SHA%"
set "JW_EXPECT=%O%\summary.json;%O%\frames.json;%O%\frames.csv"
rem PC_GPU_SOLO_WHY=Phase 5A measures drawn frame times and breach launch stalls
set "PC_GPU_MODE=solo"
call "%JW%" run 1500 "%JW_GODOT%" --path "%R%\godot" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution %SIZE% --disable-vsync --script res://bench/perf_24ship_5a.gd -- --out "%O%" --commit %SHA% --mode %MODE% --resolution %SIZE% %GATES% > "%O%\perf24.log" 2>&1
set "PC_GPU_MODE=none"
call "%JW%" end
exit /b %ERRORLEVEL%

:usage
echo Expected a new output folder, optional 1920x1080 or 2560x1440, and stress or historical
exit /b 2
