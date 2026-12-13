@echo off
rem Issue 3303 clips (Board Dec 8, on Ryan's 12:56Z note that the explosions read as one note, one colour of smoke, and
rem are hard to judge from stills). Benches the pinned commit with the six death clip rows in
rem godot/bench/look_moments_3303_clip.json (every frame saved, cameras 170 and 26, 1280x720 cells), then turns each
rem moments\<id>__c<cam> folder into a 30 fps mp4, 1280 wide, stamped ship, camera and commit (clips_3303_stitch.ps1).
rem   OPUS3303_CLIPS.bat <pinned 40-character commit>
rem Frames and mp4s land in Downloads\voidsworn_test\look_bench_3303clips (runs\...\moments and clips\). Deletes nothing.
setlocal
set "PIN=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo FAILED: no tools_live\current.txt & exit /b 2)
set "LB=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not exist "%LB%" (echo FAILED: no look_bench.bat at %LB% & exit /b 2)
set "PC_GPU_ISSUE=3303"
set "LB_HOME=%VT%\look_bench_3303clips"
set "LB_VIDEO=1"
set "LB_QUIET=1"
set "LB_TOOL_REF=%PIN%"
set "LB_ARGS=--part moments --moments res://bench/look_moments_3303_clip.json"
call "%LB%" %PIN% none
set "LBRC=%ERRORLEVEL%"
echo look bench 3303 clips exit %LBRC% > "%LB_HOME%\OPUS3303_result.txt"
if not "%LBRC%"=="0" (echo FAILED: look bench exit %LBRC%, see %LB_HOME%\status.txt & exit /b %LBRC%)
set "STITCH=%~dp0clips_3303_stitch.ps1"
if not exist "%STITCH%" (echo FAILED: no clips_3303_stitch.ps1 beside this bat & exit /b 2)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%STITCH%" -Home3303 "%LB_HOME%" -Sha %PIN% >> "%LB_HOME%\OPUS3303_result.txt" 2>&1
set "SRC=%ERRORLEVEL%"
type "%LB_HOME%\OPUS3303_result.txt"
if not "%SRC%"=="0" (echo FAILED: stitch exit %SRC% & exit /b %SRC%)
echo PASS: 3303 clips in %LB_HOME%\clips
exit /b 0
