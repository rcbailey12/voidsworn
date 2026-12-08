@echo off
rem PC_GPU_QUEUE=staged
rem Issue 2916 run 3 (PR 3235): pilot rebakes of the three faction identity supplements Ryan picked on Dec 5 ("Build those
rem three"), so Ryan sees them at cameras 26 and 170 before any final bake (R547). Built from issue 3124's PILOT3124.bat.
rem   Meridian H10_23 (hegemony_H10): window groups and blue-steel seam inlay
rem   Eclipse D21_23 (deathless_E12): smoked glass bands, faint edge light, violet ports
rem   Hullbreakers C14s_23 (corsair_A19): dim red markers, scraped edges, welded repair plates
rem NOTHING IS INSTALLED: each ship job installs only into its own slot clone, and the bench lays the pilots over its own
rem checkout (OPUS2916_PILOT_overlay.bat). The Board queues it with reviewed 40-character commits:
rem   OPUS2916_PILOT.bat <head commit> <control commit> [label, default 2916r3]
rem   head:    PR 3235's head on claude/project-thread-vpziau (the pilots are built from it)
rem   control: main (the bench's BEFORE side: the installed ships at main)
rem   label:   the relay label; results go to voidsworn-relay-2 branch pc-out-<label>
rem What it does, in order (final line of opus2916\pc-out\result.txt is "all done PASS" or "all done FAILED: <step>"):
rem   0. preflight: both commits are full shas, Blender and a Python with Pillow are here.
rem   1. per hull, the shared ship job (ship_job.bat, all seven stages, PIN = head, its default bake size) in its own folder
rem      opus2916_<code>. A hull whose ship job fails is reported and the job goes on to the next hull; the result then ends
rem      FAILED naming every failed hull.
rem   2. the look bench, fleet part at cameras 170 and 26: BEFORE = control with the installed ships (build\godot), AFTER =
rem      head with every passed pilot laid over the bench's own checkout (LB_PRE_RUN). H10_23, D21_23 and C14s_23 are all
rem      AI hulls (hull_table.gd AI_HULLS), so the fleet part draws each one. Sheets in pc-out\sheets.
rem   3. relays opus2916\pc-out to voidsworn-relay-2 branch pc-out-<label> (results mode), on a pass or a fail.
rem GPU: no solo claim anywhere (no step times frames, issue 3182); look_bench.bat takes a shared claim per capture.
rem Writes only Downloads\voidsworn_test\opus2916 and opus2916_<code> (plus the bench's own slot through look_bench.bat).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
set "LABEL=%~3"
set "BR=claude/project-thread-vpziau"
if not defined LABEL set "LABEL=2916r3"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -cnotmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "J=%VT%\opus2916"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%"
mkdir "%D%" || exit /b 1
mkdir "%D%\shots" "%D%\ship_jobs"
set "RES=%D%\result.txt"
echo start OPUS2916_PILOT head %PIN_HEAD% branch %BR% control %PIN_CONTROL% label %LABEL% %DATE% %TIME% > "%RES%"
set "LIST=%J%\overlay_list.txt"
rem the pilot's stage 6 numbers are never read; no solo timing claim for them (6_lod.bat RECIPE_LOD_TIMING, carried from PR 3143)
set "RECIPE_LOD_TIMING=off"
rem a measured detail-floor FAIL is reported, not a stop, so Ryan sees every hull at cam 26/170 (5_paint_bake.bat
rem RECIPE_DETAIL_PILOT, carried from PR 3143; the floor still binds publishing, R555). Each such hull is named in result.txt.
set "RECIPE_DETAIL_PILOT=1"
if exist "%LIST%" del /q "%LIST%"
set "FAILED="
set "HULL_FAILS="
set "DETAIL_FAILS="

rem tools_live first (the installed main tools), else this file's own folder
set "TLV="
set "TL="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\ship_job.bat" set "TL=%VT%\tools_live\%TLV%"
if not defined TL set "TL=%~dp0.."
rem the overlay pre-run runs from this job's own copy (a queued bat is never edited; the bench reads it later)
copy /y "%~dp0OPUS2916_PILOT_overlay.bat" "%J%\OPUS2916_PILOT_overlay.bat" > nul || (set "FAILED=preflight: no OPUS2916_PILOT_overlay.bat beside this file" & goto done)

rem ---- 0. preflight
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BL%" (set "FAILED=preflight: Blender not found at %BL%" & goto done)
call "%TL%\pc\job_wrap.bat" init "%D%" "2916" "pil" > "%D%\log_preflight.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: no Python with Pillow, log_preflight.txt" & goto done)
if not defined JW_PIL (set "FAILED=preflight: job_wrap found no Python with Pillow" & goto done)
echo 0 preflight PASS >> "%RES%"

rem ---- 1. every hull: the ship job at the head
call :hull hegemony_H10 H10_23
call :hull deathless_E12 D21_23
call :hull corsair_A19 C14s_23
if not exist "%LIST%" (set "FAILED=no hull passed its ship job" & goto done)

rem ---- 2. look bench: control with the installed ships (before), head with every passed pilot laid over (after)
echo 2 look bench before %PIN_CONTROL% after %PIN_HEAD% with the pilots laid over >> "%RES%"
set "LB_HOME=%J%\bench_%STAMP%"
set "LB_SHEETS=%D%\sheets"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "LB_FRESH="
set "LB_RUN_NAME=opus2916_%PIN_HEAD:~0,8%"
set "LB_PRE_RUN=%J%\OPUS2916_PILOT_overlay.bat"
set "OPUS2916_LIST=%LIST%"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=2916"
copy /y "%LIST%" "%D%\overlay_list.txt" > nul
call "%TL%\pc\jobs\look_bench.bat" %PIN_HEAD% %PIN_CONTROL% > "%D%\log_bench.txt" 2>&1
set "LB_EXIT=%ERRORLEVEL%"
rem R4B relayed an empty log_bench.txt: look_bench.bat writes its early stops (the lock, the queue-token refusal, a
rem missing tool) to LB_HOME\status.txt and done.txt, not to its console, so relay those and the overlay pre-run on a pass or a fail
if exist "%LB_HOME%\status.txt" copy /y "%LB_HOME%\status.txt" "%D%\bench_status.txt" > nul
if exist "%LB_HOME%\done.txt" copy /y "%LB_HOME%\done.txt" "%D%\bench_done.txt" > nul
if exist "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" copy /y "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" "%D%\bench_pre_run.txt" > nul
if not "%LB_EXIT%"=="0" (set "FAILED=look bench exit %LB_EXIT%, bench_status.txt and bench_done.txt" & goto done)
echo 2 bench sheets in pc-out\sheets >> "%RES%"

:done
if defined DETAIL_FAILS echo detail floor FAIL (shown for Ryan, not publishable, R555):%DETAIL_FAILS% >> "%RES%"
if defined HULL_FAILS if not defined FAILED set "FAILED=hulls:%HULL_FAILS%"
if defined FAILED (echo done FAILED: %FAILED% >> "%RES%") else (echo done PASS >> "%RES%")
rem ---- 3. relay to voidsworn-relay-2, on a pass or a fail, so the Board sees either. tools_live first, else this file's own
rem tools, and only a relay_push.ps1 that sends to voidsworn-relay-2.
set "RP=%TL%\pc\relay_push.ps1"
findstr /c:"rcbailey12/voidsworn-relay-2" "%RP%" > nul 2>&1 || set "RP=%~dp0..\relay_push.ps1"
findstr /c:"rcbailey12/voidsworn-relay-2" "%RP%" > nul 2>&1 || (echo relay FAILED: no relay_push.ps1 that sends to voidsworn-relay-2 >> "%RES%" & goto relayed)
powershell -NoProfile -ExecutionPolicy Bypass -File "%RP%" %LABEL% "%D%" results > "%J%\log_relay.txt" 2>&1
if errorlevel 1 echo relay FAILED: see %J%\log_relay.txt >> "%RES%"
:relayed
if defined FAILED (echo all done FAILED: %FAILED% >> "%RES%" & type "%RES%" & exit /b 1)
echo all done PASS >> "%RES%"
type "%RES%"
exit /b 0

rem ---- one hull: %1 the recipe ship id, %2 the game code
:hull
set "H_SHIP=%~1"
set "H_CODE=%~2"
set "H_DIR=opus2916_%~2"
echo 1 ship job %H_CODE% (%H_SHIP%) stages 1-7 at %PIN_HEAD% >> "%RES%"
set "SHIP=%H_SHIP%" & set "CODE=%H_CODE%" & set "BRANCH=%BR%" & set "JOB_DIR=%H_DIR%" & set "PIN=%PIN_HEAD%" & set "PC_GPU_ISSUE=2916"
call "%TL%\pc\jobs\ship_job.bat"
set "SJ_EXIT=%ERRORLEVEL%"
set "SJ=%VT%\%H_DIR%\out\result.txt"
if exist "%SJ%" copy /y "%SJ%" "%D%\ship_jobs\%H_CODE%_result.txt" > nul
rem a ship job that fails before it renames the old out folder leaves an older PASS in place (Artoo on PR 3134), so trust
rem the folder only when this call exited 0 and its result names this exact commit
if not "%SJ_EXIT%"=="0" (echo 1 %H_CODE% FAILED: ship job exit %SJ_EXIT%, see %VT%\%H_DIR% >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
if not exist "%SJ%" (echo 1 %H_CODE% FAILED: ship job wrote no result >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
rem git writes "commit=<sha>" with a bare LF inside a CRLF file; findstr /x never matches that line, so read it in PowerShell
powershell -NoProfile -Command "if (-not (Select-String -LiteralPath $env:SJ -CaseSensitive -Quiet -Pattern ('^commit=' + $env:PIN_HEAD + '\s*$'))) { exit 1 }"
if errorlevel 1 (echo 1 %H_CODE% FAILED: ship job result does not name commit=%PIN_HEAD% ^(an older run's folder?^) >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
findstr /b /c:"done PASS" "%SJ%" > nul
if errorlevel 1 (echo 1 %H_CODE% FAILED: ship job, ship_jobs\%H_CODE%_result.txt >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
set "H_SHIPDIR=%VT%\%H_DIR%\out\installed\%H_CODE%"
set "H_ENTRY=%VT%\%H_DIR%\out\recipe\export\%H_CODE%\manifest_entry.json"
if not exist "%H_SHIPDIR%\%H_CODE%.glb" (echo 1 %H_CODE% FAILED: no saved install at %H_SHIPDIR% >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
if not exist "%H_ENTRY%" (echo 1 %H_CODE% FAILED: no manifest entry at %H_ENTRY% >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
if exist "%VT%\%H_DIR%\out\recipe\shots" robocopy "%VT%\%H_DIR%\out\recipe\shots" "%D%\shots\%H_CODE%" *.png *.jpg *.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
echo 1 %H_CODE% ship job PASS >> "%RES%"
set "H_LOGD=%VT%\%H_DIR%\out\recipe\log_detail.txt"
if exist "%H_LOGD%" findstr /b /c:"detail check FAIL" "%H_LOGD%" > nul && (echo 1 %H_CODE% detail check FAIL ^(pilot report only, not publishable^) >> "%RES%" & set "DETAIL_FAILS=%DETAIL_FAILS% %H_CODE%")
>> "%LIST%" echo %H_CODE%;%H_SHIPDIR%;%H_ENTRY%
exit /b 0
