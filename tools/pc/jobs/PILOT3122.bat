@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3122 run 1 (PILOT3122): pilot bake of the H9E Spineguard Vanguard (H9_23) on the Meridian kit, so Neon and then
rem Ryan see it at cameras 26 and 170 beside the installed Cordon H8_23 and Dominion H10_23 before any final bake (R547).
rem Pattern: PILOT3124.bat (issue 3124). NOTHING IS INSTALLED: the ship job installs only into its own slot clone, and the
rem bench lays the pilot over its own checkout (PILOT3122_overlay.bat). Queue it with the full commit of the branch it builds:
rem   PILOT3122.bat PIN BRANCH BEFORE (use "" for the default branch codex/issue-3122).
rem PIN is the full pilot SHA. BEFORE is the distinct, full origin/main SHA the pilot was based on.
rem What it does, in order (final line of pilot3122\pc-out\result.txt is "all done PASS" or "all done FAILED: <step>"):
rem   0. preflight: the commit is a full sha, Blender and a Python with Pillow are here.
rem   1. the shared ship job for hegemony_H9E (ship_job.bat, all seven stages, PIN = the commit, its default 4096 bake) in
rem      its own folder pilot3122_H9_23; its battle and close shots go to pc-out\shots\H9_23.
rem   2. the look bench, fleet part at cameras 170 and 26: BEFORE = the installed ships (build\godot, old H9_23), AFTER = the
rem      same with the pilot laid over (LB_PRE_RUN). The fleet sheet holds H8_23, H9_23 and H10_23 side by side. Sheets in
rem      pc-out\sheets_fleet.
rem   3. the look bench, hit and death rows for H9_23 at camera 170 (godot\bench\look_moments_3122.json), before and after.
rem      Sheets in pc-out\sheets_moments.
rem   4. relays pilot3122\pc-out to voidsworn-relay branch pc-out-3122r1 (results mode), on a pass or a fail.
rem Writes only Downloads\voidsworn_test\pilot3122 and pilot3122_H9_23 (plus the bench's own slot through look_bench.bat).
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "MIRROR=%VT%\repo-mirror.git"
set "PIN_ARG=%~1"
set "BR=%~2"
set "BEFORE=%~3"
if not defined BR set "BR=codex/issue-3122"
powershell.exe -NoProfile -Command "if ($env:PIN_ARG -cnotmatch '\A[0-9a-f]{40}\z' -or $env:BEFORE -cnotmatch '\A[0-9a-f]{40}\z' -or $env:BEFORE -ceq $env:PIN_ARG) { exit 2 }"
if errorlevel 1 (
  echo Usage: PILOT3122.bat PIN BRANCH BEFORE
  echo PIN and BEFORE must be distinct full commit SHAs. BEFORE must be from origin/main.
  exit /b 2
)
set "J=%VT%\pilot3122"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%"
mkdir "%D%" || exit /b 1
mkdir "%D%\shots" "%D%\ship_jobs"
set "RES=%D%\result.txt"
echo start PILOT3122 %PIN_ARG% branch %BR% before %BEFORE% %DATE% %TIME% > "%RES%"
set "LIST=%J%\overlay_list.txt"
if exist "%LIST%" del /q "%LIST%"
set "FAILED="

rem tools_live first (the installed main tools), else this file's own folder
set "TLV="
set "TL="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\ship_job.bat" set "TL=%VT%\tools_live\%TLV%"
if not defined TL for %%I in ("%~dp0..\..") do set "TL=%%~fI"
rem the overlay pre-run and the moments rows run from this job's own copies (a queued bat is never edited; the bench reads them later)
copy /y "%~dp0PILOT3122_overlay.bat" "%J%\PILOT3122_overlay.bat" > nul || (set "FAILED=preflight: no PILOT3122_overlay.bat beside this file" & goto done)
copy /y "%~dp0..\..\..\godot\bench\look_moments_3122.json" "%J%\look_moments_3122.json" > nul || (set "FAILED=preflight: no godot\bench\look_moments_3122.json in this checkout" & goto done)

rem ---- 0. preflight
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BL%" (set "FAILED=preflight: Blender not found at %BL%" & goto done)
call "%TL%\pc\job_wrap.bat" init "%D%" "3122" "pil" > "%D%\log_preflight.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: no Python with Pillow, log_preflight.txt" & goto done)
if not defined JW_PIL (set "FAILED=preflight: job_wrap found no Python with Pillow" & goto done)
mkdir "%D%\pins" || (set "FAILED=preflight: could not create pins folder" & goto done)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\runner_common.ps1" ship-slot-pins "%D%\pins" "%BR%" "" "%PIN_ARG%" > "%D%\log_mirror.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: could not sync and pin the pilot branch, log_mirror.txt" & goto done)
git --git-dir="%MIRROR%" merge-base --is-ancestor %BEFORE% refs/heads/main > nul 2>&1
if errorlevel 1 (set "FAILED=preflight: BEFORE is not on synced origin/main" & goto done)
git --git-dir="%MIRROR%" merge-base --is-ancestor %BEFORE% %PIN_ARG% > nul 2>&1
if errorlevel 1 (set "FAILED=preflight: BEFORE is not an ancestor of PIN" & goto done)
echo 0 preflight PASS >> "%RES%"

rem ---- 1. the ship job, stages 1 to 7
set "H_CODE=H9_23"
set "H_DIR=pilot3122_H9_23"
echo 1 ship job H9_23 (hegemony_H9E) stages 1-7 at %PIN_ARG% >> "%RES%"
set "SHIP=hegemony_H9E" & set "CODE=H9_23" & set "BRANCH=%BR%" & set "JOB_DIR=%H_DIR%" & set "PIN=%PIN_ARG%" & set "PC_GPU_ISSUE=3122"
call "%TL%\pc\jobs\ship_job.bat"
set "SJ_EXIT=%ERRORLEVEL%"
set "SJ=%VT%\%H_DIR%\out\result.txt"
rem Artoo on PR 3134: a ship job that fails before it renames the old out folder leaves the previous run's PASS and hull
rem in place, so trust the folder only when this call exited 0 and its result names this exact commit.
if not "%SJ_EXIT%"=="0" (set "FAILED=ship job exit %SJ_EXIT%, see %VT%\%H_DIR%" & goto done)
if not exist "%SJ%" (set "FAILED=ship job wrote no result" & goto done)
copy /y "%SJ%" "%D%\ship_jobs\H9_23_result.txt" > nul
rem /b, not /x: ship_job result files mix CRLF and LF, and findstr /x and $ only match CRLF-ended lines (PILOT3122 r1, Dec 8); the pin is a full 40-hex sha, so a prefix match is exact.
findstr /b /c:"commit=%PIN_ARG%" "%SJ%" > nul
if errorlevel 1 (set "FAILED=ship job result does not name commit=%PIN_ARG% (an older run's folder?)" & goto done)
if exist "%VT%\%H_DIR%\out\recipe\shots" robocopy "%VT%\%H_DIR%\out\recipe\shots" "%D%\shots\H9_23" *.png *.jpg *.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
findstr /b /c:"done PASS" "%SJ%" > nul
if errorlevel 1 (set "FAILED=ship job, ship_jobs\H9_23_result.txt" & goto done)
set "H_SHIPDIR=%VT%\%H_DIR%\out\installed\H9_23"
set "H_ENTRY=%VT%\%H_DIR%\out\recipe\export\H9_23\manifest_entry.json"
if not exist "%H_SHIPDIR%\H9_23.glb" (set "FAILED=no saved install at %H_SHIPDIR%" & goto done)
if not exist "%H_ENTRY%" (set "FAILED=no manifest entry at %H_ENTRY%" & goto done)
echo 1 H9_23 ship job PASS >> "%RES%"
>> "%LIST%" echo H9_23;%H_SHIPDIR%;%H_ENTRY%
copy /y "%LIST%" "%D%\overlay_list.txt" > nul

rem ---- 2 and 3. look bench: installed (before) and installed plus the pilot (after)
set "LB_QUIET=1"
set "LB_FRESH="
set "LB_PRE_RUN=%J%\PILOT3122_overlay.bat"
rem The overlay runs from its copy in %J%, so its own %~dp0..\tmo.bat default points nowhere: hand it this checkout's tmo.bat.
if not defined TMO for %%I in ("%~dp0..\tmo.bat") do set "TMO=%%~fI"
set "PILOT3122_LIST=%LIST%"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=3122"
echo 2 look bench fleet, cameras 170 and 26, before %BEFORE% after %PIN_ARG% >> "%RES%"
set "LB_HOME=%J%\bench_fleet_%STAMP%"
set "LB_SHEETS=%D%\sheets_fleet"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_RUN_NAME=pilot3122_fleet_%PIN_ARG:~0,8%"
call "%TL%\pc\jobs\look_bench.bat" %PIN_ARG% %BEFORE% > "%D%\log_bench_fleet.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench fleet, log_bench_fleet.txt, %LB_HOME%\done.txt" & goto done)
if exist "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" copy /y "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" "%D%\bench_fleet_pre_run.txt" > nul
echo 2 fleet sheets in pc-out\sheets_fleet >> "%RES%"
echo 3 look bench hit and death rows at camera 170 >> "%RES%"
set "LB_HOME=%J%\bench_moments_%STAMP%"
set "LB_SHEETS=%D%\sheets_moments"
set "LB_ARGS="
set "LB_MOMENTS=%J%\look_moments_3122.json"
set "LB_RUN_NAME=pilot3122_moments_%PIN_ARG:~0,8%"
call "%TL%\pc\jobs\look_bench.bat" %PIN_ARG% %BEFORE% > "%D%\log_bench_moments.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench moments, log_bench_moments.txt, %LB_HOME%\done.txt" & goto done)
if exist "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" copy /y "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" "%D%\bench_moments_pre_run.txt" > nul
echo 3 hit and death sheets in pc-out\sheets_moments >> "%RES%"

:done
if defined FAILED (echo pilot work FAILED: %FAILED% >> "%RES%") else (echo pilot work PASS >> "%RES%")
rem ---- 4. relay, on a pass or a fail, so the Board sees either
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\relay_push.ps1" 3122r1 "%D%" results > "%J%\log_relay.txt" 2>&1
if errorlevel 1 (
  echo all done FAILED: relay upload, see "%J%\log_relay.txt" >> "%RES%"
  type "%RES%"
  exit /b 1
)
if defined FAILED (echo all done FAILED: %FAILED% >> "%RES%" & type "%RES%" & exit /b 1)
echo all done PASS >> "%RES%"
type "%RES%"
exit /b 0
