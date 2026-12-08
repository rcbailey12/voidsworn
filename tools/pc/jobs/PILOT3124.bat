@echo off
rem Issue 3124 run 2 (PILOT3124; run 1 was 9f5b68c6): pilot rebakes of every Meridian and Eclipse hull still on the old finish, so Ryan sees
rem them at cameras 26 and 170 before any final bake (R547; R526 all or nothing per faction; R540 surfaces).
rem NOTHING IS INSTALLED: each ship job installs only into its own slot clone, and the bench lays the pilots over its own
rem checkout (PILOT3124_overlay.bat). Queue it with the full commit of the branch it builds:
rem   PILOT3124.bat <full 40-character commit> [branch, default claude/project-thread-366rkz] [before commit, default the same]
rem What it does, in order (final line of pilot3124\pc-out\result.txt is "all done PASS" or "all done FAILED: <step>"):
rem   0. preflight: the commit is a full sha, Blender and a Python with Pillow are here, a receipt checkout at the commit.
rem   1. per hull, the shared ship job (ship_job.bat, all seven stages, PIN = the commit, its default bake size) in its own
rem      folder pilot3124_<code>. A hull whose ship job fails is reported and the job goes on to the next hull; the result
rem      then ends FAILED naming every failed hull.
rem   2. per hull, the R540 export receipt (contrib/opus/tools/issue3124/r540_receipt.py) from the receipt checkout with a
rem      clean environment (no VS_*, R209_PAINT* or variant variables). A receipt that is not "PASS" fails that hull.
rem   3. the look bench, fleet part at cameras 170 and 26: BEFORE = the installed ships (build\godot), AFTER = the same with
rem      every passed pilot laid over the bench's own checkout (LB_PRE_RUN = PILOT3124_overlay.bat). Sheets in pc-out\sheets.
rem      The fleet part draws the AI hulls (H4_11, H8_23, D9_23, D20_23, D22_23, O2_37, O3_11); the three variants
rem      (d_scythe_s, d_jackal_h, d_harvester_t) are not AI hulls, so their pictures are the ship job's own battle and
rem      close shots in pc-out\shots\<code>.
rem   4. relays pilot3124\pc-out to voidsworn-relay-2 branch pc-out-3124r2 (results mode), on a pass or a fail (R561: the old
rem      voidsworn-relay is over GitHub's quota; a relay_push.ps1 that still names it is never used).
rem Run 2 fixes (Board brief, Dec 7): the commit check reads result.txt with PowerShell, because git writes its commit= line
rem with a bare LF and findstr /x never matches such a line (run 1 rejected O2_37's real pass); stage 6 skips its LOD bench
rem (RECIPE_LOD_TIMING=off, 6_lod.bat), because its frame times are reported, never gated (R111), and the
rem timing claim made H8_23 and d_harvester_t wait out the 3600 s admission ceiling (the most facts.json allows).
rem Writes only Downloads\voidsworn_test\pilot3124 and pilot3124_<code> (plus the bench's own slot through look_bench.bat).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "PIN_ARG=%~1"
set "BR=%~2"
set "BEFORE=%~3"
if not defined BR set "BR=claude/project-thread-366rkz"
if "%PIN_ARG%"=="" (
  echo usage: PILOT3124.bat ^<full commit^> [branch] [before commit]
  exit /b 2
)
powershell.exe -NoProfile -Command "if ($env:PIN_ARG -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo PILOT3124: %PIN_ARG% is not a full 40-character commit
  exit /b 2
)
if not defined BEFORE set "BEFORE=%PIN_ARG%"
powershell.exe -NoProfile -Command "if ($env:BEFORE -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo PILOT3124: %BEFORE% is not a full 40-character commit
  exit /b 2
)
set "J=%VT%\pilot3124"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%"
mkdir "%D%" || exit /b 1
mkdir "%D%\receipts" "%D%\shots" "%D%\ship_jobs"
set "RES=%D%\result.txt"
echo start PILOT3124 %PIN_ARG% branch %BR% before %BEFORE% %DATE% %TIME% > "%RES%"
set "LIST=%J%\overlay_list.txt"
rem the pilot's stage 6 numbers are never read; no solo timing claim for them (6_lod.bat RECIPE_LOD_TIMING)
set "RECIPE_LOD_TIMING=off"
rem a detail-floor FAIL is reported, not a stop, so Ryan sees every hull at cam 26/170 (5_paint_bake.bat RECIPE_DETAIL_PILOT;
rem the floor still binds publishing, R555). Each such hull is named in result.txt.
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
copy /y "%~dp0PILOT3124_overlay.bat" "%J%\PILOT3124_overlay.bat" > nul || (set "FAILED=preflight: no PILOT3124_overlay.bat beside this file" & goto done)

rem ---- 0. preflight
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BL%" (set "FAILED=preflight: Blender not found at %BL%" & goto done)
call "%TL%\pc\job_wrap.bat" init "%D%" "3124" "pil" > "%D%\log_preflight.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: no Python with Pillow, log_preflight.txt" & goto done)
if not defined JW_PIL (set "FAILED=preflight: job_wrap found no Python with Pillow" & goto done)
rem the receipt checkout: this job's own clone at the commit, from the PC mirror (never Ryan's game folder)
if not exist "%J%\repo\.git" git -c core.autocrlf=false clone -q --no-checkout "%VT%\repo-mirror.git" "%J%\repo" > "%D%\log_receipt_clone.txt" 2>&1
git -C "%J%\repo" cat-file -e %PIN_ARG% 2> nul || git -C "%J%\repo" fetch -q "%VT%\repo-mirror.git" %PIN_ARG% >> "%D%\log_receipt_clone.txt" 2>&1
git -C "%J%\repo" checkout -q --force --detach %PIN_ARG% >> "%D%\log_receipt_clone.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: receipt checkout at %PIN_ARG%, log_receipt_clone.txt" & goto done)
rem ship_job runs every stage as %C%\tools\recipe\<stage>.bat from its slot checkout AT THE PIN (env.bat: REPO = that
rem checkout), not from tools_live, so the pilot switches come from the pinned code. Prove the pin carries them.
findstr /c:"RECIPE_DETAIL_PILOT" "%J%\repo\tools\recipe\5_paint_bake.bat" > nul || (set "FAILED=preflight: the pin's 5_paint_bake.bat has no RECIPE_DETAIL_PILOT" & goto done)
findstr /c:"RECIPE_LOD_TIMING" "%J%\repo\tools\recipe\6_lod.bat" > nul || (set "FAILED=preflight: the pin's 6_lod.bat has no RECIPE_LOD_TIMING" & goto done)
findstr /c:"MEASURED FLOOR MISS" "%J%\repo\tools\recipe\detail_check.py" > nul || (set "FAILED=preflight: the pin's detail_check.py has no floor-miss marker" & goto done)
echo 0 the pin carries RECIPE_DETAIL_PILOT, RECIPE_LOD_TIMING and the floor-miss marker (stages run from the pinned slot) >> "%RES%"
echo 0 preflight PASS >> "%RES%"

rem ---- 1 and 2. every hull: ship job, then its receipt
call :hull hegemony_IM5 H4_11
call :hull hegemony_H8 H8_23
call :hull hegemony_O2 O2_37
call :hull hegemony_O3 O3_11
call :hull deathless_E13 D9_23
call :hull deathless_E14 D20_23
call :hull deathless_E11 D22_23
call :hull deathless_E13_sentinel d_scythe_s
call :hull deathless_E14_guard d_jackal_h
call :hull deathless_E12_turreted d_harvester_t
if not exist "%LIST%" (set "FAILED=no hull passed its ship job and receipt" & goto done)

rem ---- 3. look bench: installed (before) and installed plus every passed pilot (after), cameras 170 and 26
echo 3 look bench before %BEFORE% after %PIN_ARG% with the pilots laid over >> "%RES%"
set "LB_HOME=%J%\bench_%STAMP%"
set "LB_SHEETS=%D%\sheets"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "LB_FRESH="
set "LB_RUN_NAME=pilot3124_%PIN_ARG:~0,8%"
set "LB_PRE_RUN=%J%\PILOT3124_overlay.bat"
set "PILOT3124_LIST=%LIST%"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=3124"
rem the overlay pre-run runs from the job folder, so hand it tools_live's watchdog (PILOTS3124R2 found no TMO there)
set "TMO=%TL%\pc\tmo.bat"
if not exist "%TMO%" (set "FAILED=look bench: no tmo.bat at %TMO%" & goto done)
copy /y "%LIST%" "%D%\overlay_list.txt" > nul
call "%TL%\pc\jobs\look_bench.bat" %PIN_ARG% %BEFORE% > "%D%\log_bench.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench, log_bench.txt, %LB_HOME%\done.txt" & goto done)
if exist "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" copy /y "%LB_HOME%\runs\%LB_RUN_NAME%\pre_run.txt" "%D%\bench_pre_run.txt" > nul
echo 3 bench sheets in pc-out\sheets >> "%RES%"

:done
if defined DETAIL_FAILS echo detail floor FAIL (shown for Ryan, not publishable, R555):%DETAIL_FAILS% >> "%RES%"
if defined HULL_FAILS if not defined FAILED set "FAILED=hulls:%HULL_FAILS%"
if defined FAILED (echo done FAILED: %FAILED% >> "%RES%") else (echo done PASS >> "%RES%")
rem ---- 4. relay to voidsworn-relay-2, on a pass or a fail, so the Board sees either. tools_live first, else this file's own
rem tools, and only a relay_push.ps1 that sends to voidsworn-relay-2 (run 1's tools_live still named the full old repo).
set "RP=%TL%\pc\relay_push.ps1"
findstr /c:"rcbailey12/voidsworn-relay-2" "%RP%" > nul 2>&1 || set "RP=%~dp0..\relay_push.ps1"
findstr /c:"rcbailey12/voidsworn-relay-2" "%RP%" > nul 2>&1 || (echo relay FAILED: no relay_push.ps1 that sends to voidsworn-relay-2 >> "%RES%" & goto relayed)
powershell -NoProfile -ExecutionPolicy Bypass -File "%RP%" 3124r2 "%D%" results > "%J%\log_relay.txt" 2>&1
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
set "H_DIR=pilot3124_%~2"
echo 1 ship job %H_CODE% (%H_SHIP%) stages 1-7 at %PIN_ARG% >> "%RES%"
set "SHIP=%H_SHIP%" & set "CODE=%H_CODE%" & set "BRANCH=%BR%" & set "JOB_DIR=%H_DIR%" & set "PIN=%PIN_ARG%" & set "PC_GPU_ISSUE=3124"
call "%TL%\pc\jobs\ship_job.bat"
set "SJ_EXIT=%ERRORLEVEL%"
set "SJ=%VT%\%H_DIR%\out\result.txt"
if exist "%SJ%" copy /y "%SJ%" "%D%\ship_jobs\%H_CODE%_result.txt" > nul
rem Artoo on PR 3134 (same fix as PILOT3122): a ship job that fails before it renames the old out folder leaves the previous
rem run's PASS and hull in place, so trust the folder only when this call exited 0 and its result names this exact commit.
if not "%SJ_EXIT%"=="0" (echo 1 %H_CODE% FAILED: ship job exit %SJ_EXIT%, see %VT%\%H_DIR% >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
if not exist "%SJ%" (echo 1 %H_CODE% FAILED: ship job wrote no result >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
rem git writes "commit=<sha>" with a bare LF inside a CRLF file; findstr /x never matches that line, so read it in PowerShell
powershell -NoProfile -Command "if (-not (Select-String -LiteralPath $env:SJ -CaseSensitive -Quiet -Pattern ('^commit=' + $env:PIN_ARG + '\s*$'))) { exit 1 }"
if errorlevel 1 (echo 1 %H_CODE% FAILED: ship job result does not name commit=%PIN_ARG% ^(an older run's folder?^) >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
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
rem 2. the receipt: the default build, clean environment, from the receipt checkout at the same commit
setlocal
for /f "delims==" %%V in ('set VS_ 2^>nul') do set "%%V="
for /f "delims==" %%V in ('set R209_PAINT 2^>nul') do set "%%V="
set "SHIP_FILE="
set "R209_SHIP=%J%\repo\tools\recipe\ships\%H_SHIP%.json"
"%BL%" -b --python-exit-code 1 -P "%J%\repo\contrib\opus\tools\issue3124\r540_receipt.py" -- "%D%\receipts\%H_CODE%.json" > "%D%\receipts\log_%H_CODE%.txt" 2>&1
endlocal
findstr /c:"r540_receipt %H_CODE% PASS" "%D%\receipts\log_%H_CODE%.txt" > nul
if errorlevel 1 (echo 2 %H_CODE% FAILED: R540 receipt, receipts\log_%H_CODE%.txt >> "%RES%" & set "HULL_FAILS=%HULL_FAILS% %H_CODE%" & exit /b 0)
echo 2 %H_CODE% receipt PASS >> "%RES%"
>> "%LIST%" echo %H_CODE%;%H_SHIPDIR%;%H_ENTRY%
exit /b 0
