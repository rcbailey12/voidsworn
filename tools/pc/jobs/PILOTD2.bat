@echo off
rem Issue 3155 run 1 (PILOTD2): pilots of the Sunward forged-scale rollout (D2). Nothing is installed into Ryan's game:
rem R547, Ryan sees cam 26/170 views of every hull before any final bake. Queue it with the full commit the Board
rem fast-forwarded codex/issue-3155 to, and the main commit the installed ships came from (the BEFORE side):
rem   PILOTD2.bat <full 40-character pin on codex/issue-3155> <full 40-character main commit> [ship codes]
rem The ship codes default to "V17_37 V18_51 V1b_r_23 V14_23 V15_37" (Hammer first, then Hearth, Daybreak, Warden, Harrow).
rem Give fewer to rerun only those. Hammer is the gate: if its ship job fails, the others are not run.
rem For each ship, in order (a failure stops that ship, writes its line, and the run goes on to the next):
rem   1. the shared ship job (ship_job.bat), all seven stages at the pin, JOB_DIR d2r1_<code>. Stage 7 installs only into
rem      the leased slot, then the readback, interiors and death seam checks run there.
rem   2. the export receipt from the build pin, clean environment (issue3155/forged_receipt.py):
rem      forged scale by default (lames and courses laid, no straight strakes) and its turning turrets against the game's
rem      T slots. Both lines must read PASS.
rem   3. the look bench, fleet at cameras 170 and 26: BEFORE the main commit (the installed hull from build\godot),
rem      AFTER the pin with the job's export laid over the bench's own checkout (lb_overlay_ship.bat, LB_PRE_RUN), so it
rem      draws the new hull beside every other installed one. Sheets and the full-size frames of that hull are copied
rem      into pc-out\<code>\.
rem Then relays d2r1\pc-out to voidsworn-relay branch pc-out-d2r1 (relay_push.ps1, pass or fail).
rem pc-out\result.txt has one "<code> PASS" or "<code> FAILED: <step>" line per ship and ends "all done PASS" or
rem "all done FAILED", written before the relay so the relay carries it; a relay failure adds "relay FAILED" and exits 3.
rem Known: V15_37 (Harrow) fails check_export on main too (two torpedo muzzle points 0.0122 off the mesh,
rem limit 0.0120 in the cloud), so its ship job may stop at stage 7; that is not this rollout's change.
rem D2_REUSE=1 rebuilds nothing: each ship's saved ship job in d2r1_<code> stands in for step 1 only if its result names
rem this pin and passed, and the export and saved install match every asset hash in the manifest entry.
rem Modern jobs need a warm-slot checkout receipt. Recovery can also use a legacy install in its own clone at this pin.
rem The look bench draws the checked install staged as d2r1\ov_<code>, never the shared slot checkout.
rem ship_job.bat clears its caller's inputs, CODE among them, on exit: :one sets CODE again right after the call (Neon on
rem PR 3257, Artoo on 174449bc).
rem Writes to d2r1, d2r1_<code>, the warm slot, and TEMP for receipt inputs. Deletes nothing.
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HERE=%~dp0"
set "PIN_ARG=%~1"
set "MAIN_ARG=%~2"
set "LIST=%~3"
if "%MAIN_ARG%"=="" (
  echo usage: PILOTD2.bat ^<full pin on codex/issue-3155^> ^<full main commit^> [ship codes]
  exit /b 2
)
powershell.exe -NoProfile -Command "if ($env:PIN_ARG -cnotmatch '^[0-9a-f]{40}$' -or $env:MAIN_ARG -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo PILOTD2: both commits must be full 40-character commits
  exit /b 2
)
if "%LIST%"=="" set "LIST=V17_37 V18_51 V1b_r_23 V14_23 V15_37"
if not defined D2_BRANCH set "D2_BRANCH=codex/issue-3155"
set "J=%VT%\d2r1"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%"
mkdir "%D%" || exit /b 1
set "RES=%D%\result.txt"
echo start PILOTD2 pin %PIN_ARG% main %MAIN_ARG% ships %LIST% %DATE% %TIME% > "%RES%"
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
if not defined TLV if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
set "TL=%VT%\tools_live\%TLV%"
if not defined TLV goto no_ship_tools
if not exist "%TL%\pc\jobs\ship_job.bat" goto no_ship_tools
if not "%D2_REUSE%"=="1" if not exist "%TL%\pc\jobs\ship_receipt_source.bat" goto no_ship_tools
if not exist "%TL%\pc\relay_push.ps1" goto no_ship_tools
set "PC_PREPARED_TOOLS_VERSION=%TLV%"
set "RECEIPT_PATH=contrib/opus/tools/issue3155/forged_receipt.py"
set "RECEIPT_ROOT=%TEMP%\voidsworn-pilotd2-receipt_%STAMP%_%RANDOM%"
set "RECEIPT_READY="
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if defined D2_BLENDER set "BL=%D2_BLENDER%"
set "ANYFAIL="
if not exist "%BL%" (echo Blender not found at %BL%: no ship was run >> "%RES%" & set "ANYFAIL=1" & goto relay)
for %%C in (%LIST%) do (
  call :one %%C
  if errorlevel 2 goto relay_gate
)
goto relay

:no_ship_tools
echo all done FAILED: selected tools_live version is missing ship job tools >> "%RES%"
type "%RES%"
exit /b 2

:relay_gate
echo Hammer (V17_37) failed its ship job: the other ships were not run >> "%RES%"
set "ANYFAIL=1"
rem The verdict is written before the relay so pc-out-d2r1 carries it. A relay failure is a separate outcome (exit 3):
rem it does not change the pilots' verdict, it only means the relay branch is missing or stale.
:relay
if defined ANYFAIL (echo all done FAILED >> "%RES%") else (echo all done PASS >> "%RES%")
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\relay_push.ps1" d2r1 "%D%" results > "%J%\log_relay.txt" 2>&1
if errorlevel 1 (
  echo relay FAILED: pc-out-d2r1 not updated, see %J%\log_relay.txt >> "%RES%"
  type "%RES%"
  exit /b 3
)
type "%RES%"
if defined ANYFAIL exit /b 1
exit /b 0

rem ---- one ship: exit 0 pass, 1 failed (the run goes on), 2 the Hammer gate failed
:one
set "CODE=%~1"
set "SHEET="
if /i "%CODE%"=="V17_37" set "SHEET=voidsworn_V17"
if /i "%CODE%"=="V18_51" set "SHEET=voidsworn_V18"
if /i "%CODE%"=="V1b_r_23" set "SHEET=voidsworn_S8"
rem the Warden is S9O (Ryan's pick on issue 1889); voidsworn_S9 is superseded and never built into V14_23
if /i "%CODE%"=="V14_23" set "SHEET=voidsworn_S9O"
if /i "%CODE%"=="V15_37" set "SHEET=voidsworn_S11"
if not defined SHEET (echo %CODE% FAILED: not a D2 ship code >> "%RES%" & set "ANYFAIL=1" & exit /b 1)
set "SD=%D%\%CODE%"
mkdir "%SD%" 2> nul
set "JD=%VT%\d2r1_%CODE%"
set "SJX=0"
if "%D2_REUSE%"=="1" (
  echo %CODE% 1 saved ship job in d2r1_%CODE% reused, not rebuilt ^(D2_REUSE^) >> "%RES%"
  goto one_saved
)
echo %CODE% 1 ship job %SHEET% stages 1-7 at %PIN_ARG% >> "%RES%"
set "SHIP=%SHEET%" & set "JOB_DIR=d2r1_%CODE%" & set "BRANCH=%D2_BRANCH%" & set "PIN=%PIN_ARG%" & set "PC_GPU_ISSUE=3155" & set "EXPORT_CONTACT=1"
call "%TL%\pc\jobs\ship_job.bat"
set "SJX=%ERRORLEVEL%"
rem ship_job clears SHIP, CODE, BRANCH, JOB_DIR, PIN and more in its caller on exit: set CODE again before any use.
set "CODE=%~1"
set "SHIP=" & set "JOB_DIR=" & set "BRANCH=" & set "PIN=" & set "EXPORT_CONTACT="
:one_saved
set "SJ=%JD%\out\result.txt"
if exist "%SJ%" copy /y "%SJ%" "%SD%\ship_job_result.txt" > nul
rem ship_job moves an older out\ aside before it starts, so a fresh result is this run's; either way it must name this pin.
set "STEP="
if not "%SJX%"=="0" set "STEP=ship job exit %SJX%, see %CODE%\ship_job_result.txt"
if not defined STEP if not exist "%SJ%" set "STEP=ship job wrote no result"
if not defined STEP findstr /b /c:"pin %PIN_ARG% matches the checkout" "%SJ%" > nul || set "STEP=ship job result does not name pin %PIN_ARG%"
if not defined STEP findstr /b /c:"commit=%PIN_ARG%" "%SJ%" > nul || set "STEP=ship job built a commit other than %PIN_ARG%"
if not defined STEP findstr /b /c:"done PASS" "%SJ%" > nul || set "STEP=ship job, see %CODE%\ship_job_result.txt"
if not defined STEP if not exist "%JD%\out\recipe\export\%CODE%\%CODE%.glb" set "STEP=no exported %CODE%.glb"
if not defined STEP if not exist "%JD%\out\recipe\export\%CODE%\manifest_entry.json" set "STEP=no manifest_entry.json for %CODE%"
if defined STEP goto one_step1
set "INST=%JD%\out\installed\%CODE%"
set "LEGACY="
if exist "%INST%\%CODE%.glb" goto slot_install
if not "%D2_REUSE%"=="1" (set "STEP=no saved install out\installed\%CODE%" & goto one_step1)
rem A legacy clone is recovery input only. Never use it to stand in for a failed fresh build.
set "INST=%JD%\repo\godot\assets\ships\%CODE%"
if not exist "%INST%\%CODE%.glb" (set "STEP=no saved install or legacy clone install: rebuild it" & goto one_step1)
set "HEADNOW="
for /f "usebackq delims=" %%H in (`git -C "%JD%\repo" rev-parse HEAD 2^>nul`) do set "HEADNOW=%%H"
if /i not "%HEADNOW%"=="%PIN_ARG%" (set "STEP=job checkout is at %HEADNOW%, not the pin: rebuild it" & goto one_step1)
set "LEGACY=1"
goto check_install

:slot_install
if not exist "%JD%\out\slot_checkout.txt" (set "STEP=no warm-slot checkout receipt: rebuild it" & goto one_step1)
if not exist "%TL%\pc\jobs\ship_receipt_source.bat" (set "STEP=selected tools_live version is missing ship_receipt_source.bat" & goto one_step1)

:check_install
echo %CODE% 1 saved install %INST% >> "%RES%"
rem Check every listed file, including maps, before the receipt or benchmark can reuse the install.
set "D2_CODE=%CODE%"
set "D2_EXP=%JD%\out\recipe\export\%CODE%"
set "D2_ENTRY=%D2_EXP%\manifest_entry.json"
powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; $files = (Get-Content -Raw -LiteralPath $env:D2_ENTRY | ConvertFrom-Json).files; if (-not $files.($env:D2_CODE + '.glb')) { throw 'Manifest does not list the ship GLB' }; foreach ($file in $files.PSObject.Properties) { $name = $file.Name; if ($name -notmatch '^[\w.-]+$' -or $name -in '.', '..') { throw ('Invalid asset name: ' + $name) }; $hash = [string]$file.Value.sha256; $a = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $env:D2_EXP $name)).Hash; $b = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $env:INST $name)).Hash; Write-Output ($name + ' manifest ' + $hash + ' export ' + $a + ' saved install ' + $b); if (-not $hash -or $hash -ne $a -or $a -ne $b) { throw ('Asset hash mismatch: ' + $name) } }" > "%SD%\asset_bytes.txt" 2>&1
if errorlevel 1 set "STEP=export, manifest entry and saved install differ, see %CODE%\asset_bytes.txt: rebuild it"
:one_step1
if defined STEP (
  echo %CODE% FAILED: %STEP% >> "%RES%"
  set "ANYFAIL=1"
  if /i "%CODE%"=="V17_37" exit /b 2
  exit /b 1
)
if exist "%JD%\out\shots" robocopy "%JD%\out\shots" "%SD%\ship_job_shots" *.png *.jpg /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul

echo %CODE% 2 export receipt >> "%RES%"
set "SOURCE=%JD%\repo"
if defined LEGACY goto run_receipt
if not defined RECEIPT_READY call :receipt_source
if not defined RECEIPT_READY (echo %CODE% FAILED: could not read inputs at %PIN_ARG%, see log_receipt_source.txt >> "%RES%" & set "ANYFAIL=1" & exit /b 1)
set "SOURCE=%RECEIPT_ROOT%"
:run_receipt
setlocal
for /f "delims==" %%V in ('set VS_ 2^>nul') do set "%%V="
for /f "delims==" %%V in ('set R209_PAINT 2^>nul') do set "%%V="
for /f "delims==" %%V in ('set PILOT 2^>nul') do set "%%V="
set "SHIP_FILE="
set "R209_SHIP=%SOURCE%\tools\recipe\ships\%SHEET%.json"
call "%BL%" -b --python-exit-code 1 -P "%SOURCE%\%RECEIPT_PATH%" -- "%SD%\%CODE%_forged_receipt.json" > "%SD%\log_receipt.txt" 2>&1
endlocal & set "RX=%ERRORLEVEL%"
set "STEP="
if not "%RX%"=="0" set "STEP=receipt exit %RX%, %CODE%\log_receipt.txt"
if not defined STEP findstr /c:"RECEIPT %CODE% forged scale by default: PASS" "%SD%\log_receipt.txt" > nul || set "STEP=receipt: not forged scale by default"
if not defined STEP findstr /c:"RECEIPT %CODE% turrets recorded: PASS" "%SD%\log_receipt.txt" > nul || set "STEP=receipt: turrets do not match the game's T slots"
if defined STEP (echo %CODE% FAILED: %STEP% >> "%RES%" & set "ANYFAIL=1" & exit /b 1)
echo %CODE% 2 receipt PASS >> "%RES%"

echo %CODE% 3 look bench, installed (main %MAIN_ARG%) vs D2 (pin %PIN_ARG%), cams 170 and 26 >> "%RES%"
setlocal
set "LB_HOME=%J%\bench_%CODE%_%STAMP%"
set "LB_SHEETS=%J%\bench_%CODE%_%STAMP%\sheets"
set "LB_SHIPS=%VT%\build\godot"
set "LB_TOOL_REF=%PIN_ARG%"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_VIDEO="
set "LB_FRESH="
set "LB_QUIET=1"
set "LB_RUN_NAME=d2r1_%CODE%"
set "LB_PRE_RUN=%HERE%lb_overlay_ship.bat"
set "OV_FROM=%J%\ov_%CODE%"
if exist "%OV_FROM%" ren "%OV_FROM%" "ov_%CODE%_before_%STAMP%"
robocopy "%INST%" "%OV_FROM%\assets\ships\%CODE%" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
set "OV_CODE=%CODE%"
set "OV_ENTRY=%JD%\out\recipe\export\%CODE%\manifest_entry.json"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=3155"
call "%HERE%look_bench.bat" %PIN_ARG% %MAIN_ARG% > "%SD%\log_bench.txt" 2>&1
set "BX=%ERRORLEVEL%"
if exist "%LB_HOME%\sheets" robocopy "%LB_HOME%\sheets" "%SD%\sheets" *.png *.jpg *.txt *.json /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
if exist "%LB_HOME%\runs" robocopy "%LB_HOME%\runs" "%SD%\frames" *%CODE%*.png /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
if exist "%LB_HOME%\status.txt" copy /y "%LB_HOME%\status.txt" "%SD%\bench_status.txt" > nul
endlocal & set "BX=%BX%"
if not "%BX%"=="0" (echo %CODE% FAILED: look bench exit %BX%, %CODE%\log_bench.txt >> "%RES%" & set "ANYFAIL=1" & exit /b 1)
echo %CODE% PASS: ship job, receipt and cam 170/26 bench in pc-out\%CODE% >> "%RES%"
exit /b 0

:receipt_source
call "%TL%\pc\jobs\ship_receipt_source.bat" "%PIN_ARG%" "%RECEIPT_PATH%" "%RECEIPT_ROOT%" > "%D%\log_receipt_source.txt" 2>&1
if not errorlevel 1 set "RECEIPT_READY=1"
exit /b 0
