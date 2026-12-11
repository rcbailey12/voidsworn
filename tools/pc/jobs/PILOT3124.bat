@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3124 run 3: Meridian R540 pilot rebakes at cameras 26 and 170 for Ryan (R547).
rem Usage: PILOT3124.bat PIN BRANCH BEFORE. Use "" for the default branch codex/issue-3124.
rem PIN is the full pilot SHA. BEFORE is a distinct, full origin/main SHA that the pilot was based on.
rem Ship jobs install into their own slot clones. The bench overlay only changes its own checkout.
rem A retry reuses only a verified exact-pin ship job. Receipts and bench evidence are collected again.
rem The result relay is part of the job. A failed relay leaves the results on this PC and fails the job.
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "MIRROR=%VT%\repo-mirror.git"
set "PIN_ARG=%~1"
set "BR=%~2"
set "BEFORE=%~3"
if not defined BR set "BR=codex/issue-3124"
powershell.exe -NoProfile -Command "if ($env:PIN_ARG -cnotmatch '\A[0-9a-f]{40}\z' -or $env:BEFORE -cnotmatch '\A[0-9a-f]{40}\z' -or $env:BEFORE -ceq $env:PIN_ARG) { exit 2 }"
if errorlevel 1 (
  echo Usage: PILOT3124.bat PIN BRANCH BEFORE
  echo PIN and BEFORE must be distinct full commit SHAs. BEFORE must be from origin/main.
  exit /b 2
)
set "J=%VT%\pilot3124"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%" || exit /b 1
mkdir "%D%" || exit /b 1
mkdir "%D%\receipts" "%D%\shots" "%D%\ship_jobs" || exit /b 1
set "RES=%D%\result.txt"
echo start PILOT3124 %PIN_ARG% branch %BR% before %BEFORE% %DATE% %TIME% > "%RES%"
set "LIST=%D%\overlay_list.txt"
set "RECIPE_SKIP_LOD_BENCH=1"
rem Keep detail-floor failures visible for Ryan's review. They still block offering or publishing the ship (R555).
set "RECIPE_DETAIL_PILOT=1"
set "FAILED="
set "HULL_FAILS="
set "DETAIL_FAILS="

rem Use the installed main tools for the ship job and watchdog.
set "TLV="
set "TL="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if defined TLV set "TL=%VT%\tools_live\%TLV%"
if not defined TL (set "FAILED=preflight: tools_live has no current version" & goto done)
if not exist "%TL%\pc\jobs\ship_job.bat" (set "FAILED=preflight: no ship_job.bat in tools_live" & goto done)
set "TMO=%TL%\pc\tmo.bat"
if not exist "%TMO%" (set "FAILED=preflight: no tmo.bat in tools_live" & goto done)
if not exist "%TL%\pc\runner_common.ps1" (set "FAILED=preflight: no runner_common.ps1 in tools_live" & goto done)
rem the overlay pre-run runs from this job's own copy (a queued bat is never edited; the bench reads it later)
copy /y "%~dp0PILOT3124_overlay.bat" "%J%\PILOT3124_overlay.bat" > nul || (set "FAILED=preflight: no PILOT3124_overlay.bat beside this file" & goto done)

rem ---- 0. preflight
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BL%" (set "FAILED=preflight: Blender not found at %BL%" & goto done)
call "%TL%\pc\job_wrap.bat" init "%D%" "3124" "pil" > "%D%\log_preflight.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: no Python with Pillow, log_preflight.txt" & goto done)
if not defined JW_PIL (set "FAILED=preflight: job_wrap found no Python with Pillow" & goto done)
rem Sync main and the pilot branch under the shared mirror writer lock before reading either pin.
mkdir "%D%\pins" || (set "FAILED=preflight: could not create pins folder" & goto done)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\runner_common.ps1" ship-slot-pins "%D%\pins" "%BR%" "" "%PIN_ARG%" > "%D%\log_mirror.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: could not sync and pin the pilot branch, log_mirror.txt" & goto done)
git --git-dir="%MIRROR%" merge-base --is-ancestor %BEFORE% refs/heads/main > nul 2>&1
if errorlevel 1 (set "FAILED=preflight: BEFORE is not on synced main" & goto done)
rem Keep the bench tool revision fixed too, even if main moves between the two captures.
set "LB_TOOL_REF="
for /f %%H in ('git --git-dir^="%MIRROR%" rev-parse --verify refs/heads/main') do set "LB_TOOL_REF=%%H"
if not defined LB_TOOL_REF (set "FAILED=preflight: could not pin the bench tools on synced main" & goto done)
rem the receipt checkout: this job's own clone at the commit, from the PC mirror (never Ryan's game folder)
if not exist "%J%\repo\.git" git -c core.autocrlf=false clone -q --no-checkout "%MIRROR%" "%J%\repo" > "%D%\log_receipt_clone.txt" 2>&1
git -C "%J%\repo" cat-file -e %PIN_ARG% 2> nul || git -C "%J%\repo" fetch -q "%MIRROR%" %PIN_ARG% >> "%D%\log_receipt_clone.txt" 2>&1
git -C "%J%\repo" checkout -q --force --detach %PIN_ARG% >> "%D%\log_receipt_clone.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: receipt checkout at %PIN_ARG%, log_receipt_clone.txt" & goto done)
git -C "%J%\repo" merge-base --is-ancestor %BEFORE% %PIN_ARG% >> "%D%\log_receipt_clone.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: BEFORE is not an ancestor of the pilot pin" & goto done)
rem ship_job runs every stage as %C%\tools\recipe\<stage>.bat from its slot checkout AT THE PIN (env.bat: REPO = that
rem checkout), not from tools_live, so the pilot switches come from the pinned code. Prove the pin carries them.
findstr /c:"RECIPE_DETAIL_PILOT" "%J%\repo\tools\recipe\5_paint_bake.bat" > nul || (set "FAILED=preflight: the pin's 5_paint_bake.bat has no RECIPE_DETAIL_PILOT" & goto done)
findstr /c:"RECIPE_SKIP_LOD_BENCH" "%J%\repo\tools\recipe\6_lod.bat" > nul || (set "FAILED=preflight: the pin's 6_lod.bat has no RECIPE_SKIP_LOD_BENCH" & goto done)
findstr /c:"MEASURED FLOOR MISS" "%J%\repo\tools\recipe\detail_check.py" > nul || (set "FAILED=preflight: the pin's detail_check.py has no floor-miss marker" & goto done)
echo 0 the pin carries RECIPE_DETAIL_PILOT, RECIPE_SKIP_LOD_BENCH and the floor-miss marker (stages run from the pinned slot) >> "%RES%"
echo 0 preflight PASS >> "%RES%"

rem ---- 1 and 2. every hull: ship job, then its receipt
call :hull hegemony_IM5 H4_11
call :hull hegemony_H8 H8_23
call :hull hegemony_O2 O2_37
call :hull hegemony_O3 O3_11
if not exist "%LIST%" (set "FAILED=no hull passed its ship job and receipt" & goto done)

rem ---- 3. look bench: installed (before) and installed plus every passed pilot (after), cameras 170 and 26
echo 3 look bench before %BEFORE% after %PIN_ARG% with the pilots laid over >> "%RES%"
set "LB_PAIR_HOME=%J%\bench_%STAMP%"
mkdir "%LB_PAIR_HOME%" || (set "FAILED=look bench: could not create pair folder" & goto done)
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $id=[guid]::NewGuid().ToString('N'); $dir=Join-Path $env:TEMP ('voidsworn-run-' + $id); $null=[IO.Directory]::CreateDirectory($dir); [IO.File]::WriteAllText((Join-Path $dir '.voidsworn-run-owner'),$id); $dir" > "%LB_PAIR_HOME%\scratch_path.txt"
if errorlevel 1 (set "FAILED=look bench: could not create fleet scratch" & goto done)
set "FLEET_SCRATCH="
set /p FLEET_SCRATCH=<"%LB_PAIR_HOME%\scratch_path.txt"
if not defined FLEET_SCRATCH (set "FAILED=look bench: no fleet scratch path" & goto done)
set "BENCH_PAIR_RAN="
call :bench_pair 8>"%FLEET_SCRATCH%\.voidsworn-run-active"
set "BENCH_RC=%ERRORLEVEL%"
if not "%BENCH_PAIR_RAN%"=="1" (
  set "BENCH_RC=1"
  set "FAILED=look bench: could not open fleet scratch lease"
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\scratch_done.ps1" "%FLEET_SCRATCH%" %BENCH_RC% "%TEMP%" "PILOT3124 fleet" > "%D%\log_fleet_cleanup.txt" 2>&1
if not "%BENCH_RC%"=="0" (
  if not defined FAILED set "FAILED=look bench: capture failed"
  goto done
)
echo 3 bench sheets in pc-out\sheets, close stills in pc-out\cam_26 >> "%RES%"
goto done

:bench_pair
set "BENCH_PAIR_RAN=1"
rem Copy the installed fleet once. Both private benches read this same source, never each other's checkout.
set "PILOT3124_FLEET=%FLEET_SCRATCH%\godot"
set "LB_SHIPS=%PILOT3124_FLEET%"
robocopy "%VT%\build\godot\gen" "%LB_SHIPS%\gen" /E /XJ /NFL /NDL /NJH /NJS /R:1 /W:1 > "%D%\log_fleet_snapshot.txt" 2>&1
if errorlevel 8 (set "FAILED=look bench: could not freeze the installed cache" & exit /b 1)
robocopy "%VT%\build\godot\assets\ships" "%LB_SHIPS%\assets\ships" /E /XJ /NFL /NDL /NJH /NJS /R:1 /W:1 >> "%D%\log_fleet_snapshot.txt" 2>&1
if errorlevel 8 (set "FAILED=look bench: could not freeze the installed fleet" & exit /b 1)
if not exist "%LB_SHIPS%\gen\manifest.json" (set "FAILED=look bench: frozen cache manifest missing" & exit /b 1)
if not exist "%LB_SHIPS%\assets\ships\manifest.json" (set "FAILED=look bench: frozen ship manifest missing" & exit /b 1)
set "LB_ARGS=--part fleet --fleet-cams 170,26 --fleet-codes H4_11,H8_23,O2_37,O3_11"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "LB_FRESH=1"
set "LB_SHEETS="
set "PILOT3124_LIST=%LIST%"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=3124"
set "LB_HOME=%LB_PAIR_HOME%\after"
set "LB_RUN_NAME=pilot3124_%PIN_ARG:~0,8%"
set "LB_PRE_RUN=%J%\PILOT3124_overlay.bat"
call "%TL%\pc\jobs\look_bench.bat" %PIN_ARG% none > "%D%\log_bench_after.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench AFTER exit %ERRORLEVEL%, log_bench_after.txt" & exit /b 1)
set "RUN_AFTER=%LB_HOME%\runs\%LB_RUN_NAME%"
copy /y "%RUN_AFTER%\pre_run.txt" "%D%\bench_pre_run.txt" > nul || (set "FAILED=look bench AFTER: missing overlay log" & exit /b 1)
set "LB_HOME=%LB_PAIR_HOME%\before"
set "LB_RUN_NAME=%BEFORE:~0,8%"
set "LB_PRE_RUN="
call "%TL%\pc\jobs\look_bench.bat" %BEFORE% none > "%D%\log_bench_before.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench BEFORE exit %ERRORLEVEL%, log_bench_before.txt" & exit /b 1)
set "RUN_BEFORE=%LB_HOME%\runs\%LB_RUN_NAME%"
rem Join the two isolated captures into the original paired output.
set "PC_GPU_MODE=none"
set "TMO_STEP=Meridian pilot paired sheets"
set "PAIR_SHEETS=%D%\sheets\%BEFORE:~0,8%_vs_pilot3124_%PIN_ARG:~0,8%"
call "%TMO%" 1800 "%JW_PIL%" "%TL%\pc\jobs\look_bench_sheets.py" --after "%RUN_AFTER%" --before "%RUN_BEFORE%" --out "%PAIR_SHEETS%" --label-after %PIN_ARG:~0,8% --label-before %BEFORE:~0,8% > "%D%\log_bench_sheets.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench paired sheets, log_bench_sheets.txt" & exit /b 1)
if not exist "%PAIR_SHEETS%\summary.txt" (set "FAILED=look bench: missing paired sheet summary" & exit /b 1)
> "%PAIR_SHEETS%\DONE.txt" echo PASS
rem The sheet maker only includes cam 170. Keep the raw cam 26 stills and provenance from each arm.
for %%R in ("%RUN_BEFORE%" "%RUN_AFTER%") do (
  robocopy "%%~R" "%D%\cam_26\%%~nxR" *__c26.png *__c26.png.provenance.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
  if errorlevel 8 (set "FAILED=look bench: could not collect cam 26 stills" & exit /b 1)
  dir /b /s "%D%\cam_26\%%~nxR\*__c26.png" > nul 2>&1 || (set "FAILED=look bench: no cam 26 stills collected" & exit /b 1)
)
exit /b 0

:done
if defined DETAIL_FAILS echo detail floor FAIL (shown for Ryan, not publishable, R555):%DETAIL_FAILS% >> "%RES%"
if defined HULL_FAILS if not defined FAILED set "FAILED=hulls:%HULL_FAILS%"
if defined FAILED (echo pilot work FAILED: %FAILED% >> "%RES%") else (echo pilot work PASS >> "%RES%")
rem Relay both pass and fail evidence. Only write the final PASS after relay success.
set "RP="
if defined TL set "RP=%TL%\pc\relay_push.ps1"
if not defined RP goto relay_missing
findstr /l /c:"rcbailey12/voidsworn-relay-2" "%RP%" > nul 2>&1 || goto relay_missing
powershell -NoProfile -ExecutionPolicy Bypass -File "%RP%" 3124r3 "%D%" results > "%J%\log_relay.txt" 2>&1
if errorlevel 1 (
  echo relay FAILED: see %J%\log_relay.txt >> "%RES%"
  set "FAILED=relay push, see log_relay.txt"
) else (
  echo relay PASS >> "%RES%"
)
goto relayed
:relay_missing
echo relay FAILED: tools_live has no relay_push.ps1 for voidsworn-relay-2 >> "%RES%"
set "FAILED=no relay tool"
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
set "H_OUT=%VT%\%H_DIR%\out"
set "SJ=%H_OUT%\result.txt"
set "H_SHIPDIR=%H_OUT%\installed\%H_CODE%"
set "H_EXPORT=%H_OUT%\recipe\export\%H_CODE%"
set "H_ENTRY=%H_EXPORT%\manifest_entry.json"
set "H_LOGD=%H_OUT%\recipe\log_detail.txt"
call :verify_hull > "%D%\ship_jobs\%H_CODE%_reuse.txt" 2>&1
if not errorlevel 1 (
  echo 1 %H_CODE% ship job REUSED at %PIN_ARG% >> "%RES%"
  goto hull_ready
)
echo 1 ship job %H_CODE% (%H_SHIP%) stages 1-7 at %PIN_ARG% >> "%RES%"
set "SHIP=%H_SHIP%" & set "CODE=%H_CODE%" & set "BRANCH=%BR%" & set "JOB_DIR=%H_DIR%" & set "PIN=%PIN_ARG%" & set "PC_GPU_ISSUE=3124"
set "STAGES="
set "PAINT_BASE="
call "%TL%\pc\jobs\ship_job.bat"
set "SJ_EXIT=%ERRORLEVEL%"
if not "%SJ_EXIT%"=="0" (
  if exist "%SJ%" copy /y "%SJ%" "%D%\ship_jobs\%H_CODE%_result.txt" > nul
  echo 1 %H_CODE% FAILED: ship job exit %SJ_EXIT%, see %H_OUT% >> "%RES%"
  set "HULL_FAILS=%HULL_FAILS% %H_CODE%"
  exit /b 0
)
call :verify_hull > "%D%\ship_jobs\%H_CODE%_verify.txt" 2>&1
if errorlevel 1 (
  if exist "%SJ%" copy /y "%SJ%" "%D%\ship_jobs\%H_CODE%_result.txt" > nul
  echo 1 %H_CODE% FAILED: unverified output, see ship_jobs\%H_CODE%_verify.txt >> "%RES%"
  set "HULL_FAILS=%HULL_FAILS% %H_CODE%"
  exit /b 0
)
echo 1 %H_CODE% ship job PASS >> "%RES%"
:hull_ready
copy /y "%SJ%" "%D%\ship_jobs\%H_CODE%_result.txt" > nul
if exist "%H_OUT%\shots" robocopy "%H_OUT%\shots" "%D%\shots\%H_CODE%" *.png *.jpg *.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
if exist "%H_OUT%\recipe\shots" robocopy "%H_OUT%\recipe\shots" "%D%\shots\%H_CODE%" *.png *.jpg *.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
findstr /b /c:"detail check FAIL" "%H_LOGD%" > nul && (echo 1 %H_CODE% detail check FAIL ^(pilot report only, not publishable^) >> "%RES%" & set "DETAIL_FAILS=%DETAIL_FAILS% %H_CODE%")
rem 2. the receipt: the default build, clean environment, from the receipt checkout at the same commit
setlocal
set "PC_GPU_MODE=none"
set "TMO_STEP=Meridian R540 receipt %H_CODE%"
set "PYTHONDONTWRITEBYTECODE=1"
for /f "delims==" %%V in ('set VS_ 2^>nul') do set "%%V="
for /f "delims==" %%V in ('set R209_PAINT 2^>nul') do set "%%V="
set "SHIP_FILE="
set "R209_SHIP=%J%\repo\tools\recipe\ships\%H_SHIP%.json"
call "%TMO%" 600 "%BL%" -b --python-exit-code 1 -P "%J%\repo\contrib\opus\tools\issue3124\r540_receipt.py" -- "%D%\receipts\%H_CODE%.json" > "%D%\receipts\log_%H_CODE%.txt" 2>&1
endlocal & set "RECEIPT_EXIT=%ERRORLEVEL%"
if not "%RECEIPT_EXIT%"=="0" goto receipt_failed
findstr /b /l /c:"r540_receipt %H_CODE% PASS" "%D%\receipts\log_%H_CODE%.txt" > nul || goto receipt_failed
if not exist "%D%\receipts\%H_CODE%.json" goto receipt_failed
echo 2 %H_CODE% receipt PASS >> "%RES%"
>> "%LIST%" echo %H_CODE%;%H_SHIPDIR%;%H_ENTRY%
exit /b 0

:receipt_failed
echo 2 %H_CODE% FAILED: R540 receipt, receipts\log_%H_CODE%.txt >> "%RES%"
set "HULL_FAILS=%HULL_FAILS% %H_CODE%"
exit /b 0

:verify_hull
rem PowerShell reads the bare LF in ship_job's commit line. Require one exact pin and a completed job for this hull.
rem Stage 7's manifest records each checked file hash. Verify both the saved install and collected export against it.
powershell -NoProfile -Command ^
  "$ErrorActionPreference = 'Stop'; $lines = @(Get-Content -LiteralPath $env:SJ); $lines = @($lines | ForEach-Object { $_.Trim() });" ^
  "if ($lines[0] -cnotlike ('start ' + $env:H_SHIP + ' ' + $env:H_CODE + ' *')) { throw 'wrong hull in ship job result' };" ^
  "$commits = @($lines -clike 'commit=*'); if ($commits.Count -ne 1 -or $commits[0].TrimEnd() -cne ('commit=' + $env:PIN_ARG)) { throw 'wrong or missing ship job commit' };" ^
  "$end = [Array]::LastIndexOf($lines, 'all done'); if ($end -lt 1 -or $lines[$end - 1] -cnotmatch '^done PASS(\s|$)' -or ($lines -clike 'done FAILED*') -or ($lines -clike 'preview paint base *')) { throw 'ship job did not finish with PASS' };" ^
  "$entry = Get-Content -LiteralPath $env:H_ENTRY -Raw | ConvertFrom-Json;" ^
  "if ($entry.pc_path -cne ('godot/assets/ships/' + $env:H_CODE + '/') -or $entry.faction -cne 'hegemony' -or $entry.paint_variant) { throw 'wrong or variant manifest entry' };" ^
  "$files = @($entry.files.PSObject.Properties); if (($files.Name -cnotcontains ($env:H_CODE + '.glb')) -or (-not (Test-Path -LiteralPath $env:H_LOGD -PathType Leaf))) { throw 'missing GLB or detail verdict' };" ^
  "foreach ($file in $files) { if ([IO.Path]::GetFileName($file.Name) -cne $file.Name -or $file.Value.sha256 -cnotmatch '\A[0-9a-f]{64}\z') { throw 'bad file hash in manifest' }; foreach ($dir in @($env:H_SHIPDIR, $env:H_EXPORT)) { if ((Get-FileHash -LiteralPath (Join-Path $dir $file.Name) -Algorithm SHA256).Hash -ine $file.Value.sha256) { throw ('wrong bytes for ' + $file.Name + ' in ' + $dir) } } };" ^
  "Write-Output ('PASS exact-pin ship job and export hashes: ' + $env:H_CODE); exit 0"
exit /b %ERRORLEVEL%
