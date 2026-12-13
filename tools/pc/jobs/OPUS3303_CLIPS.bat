@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3376 / 3303 clips: bench the pinned commit with godot/bench/look_moments_3303_clip.json (5 s, 150 frames at
rem 30 fps, cameras 170 and 26, 1280x720 cells) into its own pin-specific run folder, then stitch only that run folder
rem into 30 fps mp4s (clips_3303_stitch.ps1).
rem   OPUS3303_CLIPS.bat <pinned 40-character commit>                       run look_bench capture then stitch
rem   OPUS3303_CLIPS.bat <pinned 40-character commit> stitch [run_dir]      re-encode saved frames without re-running the GPU
rem Frames land in Downloads\voidsworn_test\look_bench_3303clips\runs\clips3303_<sha8>\moments and mp4s in clips_<sha8>\.
setlocal
set "PIN=%~1"
set "MODE=%~2"
set "CUSTOM_RUNDIR=%~3"
powershell.exe -NoProfile -Command "if ($env:PIN -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)
set "S8=%PIN:~0,8%"
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "LB_HOME=%VT%\look_bench_3303clips"
set "LB_RUN_NAME=clips3303_%S8%"
set "RUNDIR=%LB_HOME%\runs\%LB_RUN_NAME%"
if defined CUSTOM_RUNDIR set "RUNDIR=%CUSTOM_RUNDIR%"
set "RESFILE=%LB_HOME%\OPUS3303_result_%S8%.txt"
set "MOMENTS=%~dp0..\..\..\godot\bench\look_moments_3303_clip.json"
if not exist "%LB_HOME%" mkdir "%LB_HOME%"
if /i "%MODE%"=="stitch" goto do_stitch
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo FAILED: no tools_live\current.txt & exit /b 2)
set "LB=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not exist "%LB%" (echo FAILED: no look_bench.bat at %LB% & exit /b 2)
set "PC_GPU_ISSUE=3376"
set "LB_VIDEO=1"
set "LB_QUIET=1"
set "LB_TOOL_REF=%PIN%"
set "LB_ARGS=--part moments --moments res://bench/look_moments_3303_clip.json"
call "%LB%" %PIN% none
set "LBRC=%ERRORLEVEL%"
echo look bench 3303 clips (%S8%) exit %LBRC% > "%RESFILE%"
if not "%LBRC%"=="0" (echo FAILED: look bench exit %LBRC%, see %LB_HOME%\status.txt & exit /b %LBRC%)
:do_stitch
if /i "%MODE%"=="stitch" echo re-stitch saved frames (%S8%) from %RUNDIR% > "%RESFILE%"
set "STITCH=%~dp0clips_3303_stitch.ps1"
if not exist "%STITCH%" (echo FAILED: no clips_3303_stitch.ps1 beside this bat & exit /b 2)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%STITCH%" -Home3303 "%LB_HOME%" -RunDir "%RUNDIR%" -MomentsFile "%MOMENTS%" -Sha %PIN% >> "%RESFILE%" 2>&1
set "SRC=%ERRORLEVEL%"
type "%RESFILE%"
if not "%SRC%"=="0" (echo FAILED: stitch exit %SRC%; fix stitching and rerun "%~nx0 %PIN% stitch" without re-running GPU & exit /b %SRC%)
echo PASS: 3303 clips in %LB_HOME%\clips_%S8%
exit /b 0
