@echo off
rem Issue 2851 run 23 (FINAL2851): the final bake and install of the forged-scale Vigil V16_37 that Ryan approved on the run 22
rem bench (R547 OK, Dec 6 2026 17:34 UTC, card "Approve run 22"). Queue it with the full commit the Board fast-forwarded
rem codex/issue-2851 to:
rem   FINAL2851.bat <full 40-character commit on codex/issue-2851> [<full commit an earlier passed FINAL2851 bake was built at>]
rem The optional second commit lets a rerun reuse that bake (final2851\out, about 16 minutes on the 5080) when the only file that
rem differs between the two commits is this bat. The install then names the commit the bake was built at.
rem What it does, in order (any failure stops it; final2851\pc-out\result.txt ends "all done PASS" or "all done FAILED: <step>"):
rem   1. the shared ship job (ship_job.bat) for V16_37, all seven stages 1_concept_in to 7_export, PIN = that commit, so the
rem      bake is stage 5's default 4096 and stage 7 keeps 4096 maps (R555: map bands are floors). It checks the install in
rem      the leased slot and saves the checked install in out\installed.
rem   2. the export receipt from the build pin in the mirror with a clean environment (contrib/opus/tools/issue2851/default_receipt.py,
rem      Blender, no VS_* or variant variables): the default build's forged-scale counts. Run 22 (63233070) and run 23 both
rem      read: clinker strakes 782, chevron lames 290, collar tiers 4, clean band tiers 18, no separate lip strips,
rem      107994 exterior triangles at stage 4. A different count stops the job before the install.
rem   3. publish_ship.bat final2851 V16_37 <commit> <glb sha256> (tools_live's copy): the install into build\godot (R417:
rem      installs that delete nothing; the old V16_37 goes to build\godot\_replaced\ with an UNDO_V16_37.bat), the cache rebuild,
rem      the readback and the in-game shots from build\godot. A nonzero exit, no new publish folder of its own, or an installed
rem      V16_37.glb whose sha256 is not this export's stops the job (Artoo on PR 3103).
rem   4. the look bench at the same commit, fleet at cameras 170 and 26 (a fresh LB_HOME final2851\bench_<stamp>; slots start with
rem      build\godot, so it draws the installed ship), then final_match.py: r22 | final | difference sheets and numbers against
rem      the run 22 bench frames (job2851r22\r2_20261206_164720\out\frames\after\fleet\frontier; the frontier world only on
rem      both sides, checked in a preflight before any bake). Expected: pixel match except the moved
rem      crest and the sharper 4096 maps. Neon judges the match from the sheets.
rem   5. relays final2851\pc-out to voidsworn-relay-2 branch pc-out-2851final (relay_push.ps1).
rem Writes to final2851, the warm slot, TEMP for receipt inputs, and publish\ and build\godot (through publish_ship).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "PIN_ARG=%~1"
set "REUSE_FROM=%~2"
if "%PIN_ARG%"=="" (
  echo usage: FINAL2851.bat ^<full commit on codex/issue-2851^>
  exit /b 2
)
rem a full commit: PowerShell's regex (findstr's /r runs out of memory on 40 classes and always failed, Board Dec 6 19:37 UTC)
powershell.exe -NoProfile -Command "if ($env:PIN_ARG -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo FINAL2851: %PIN_ARG% is not a full 40-character commit
  exit /b 2
)
if defined REUSE_FROM powershell.exe -NoProfile -Command "if ($env:REUSE_FROM -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (
  echo FINAL2851: %REUSE_FROM% is not a full 40-character commit
  exit /b 2
)
set "BUILT=%PIN_ARG%"
set "J=%VT%\final2851"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "D=%J%\pc-out"
rem the run 22 bench stills Ryan approved: the frontier world only, one of each (Board PC safety read, Dec 6 19:15 UTC)
set "R22=%VT%\job2851r22\r2_20261206_164720\out\frames\after\fleet\frontier"
if not exist "%J%" mkdir "%J%"
if exist "%D%" ren "%D%" "pc-out_before_%STAMP%"
mkdir "%D%" || exit /b 1
set "RES=%D%\result.txt"
echo start FINAL2851 %PIN_ARG% %DATE% %TIME% > "%RES%"

rem Use the queue's selected tools_live version, or current.txt on a direct run.
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
if not defined TLV if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
set "TL=%VT%\tools_live\%TLV%"
if not defined TLV goto no_ship_tools
if not exist "%TL%\pc\jobs\ship_job.bat" goto no_ship_tools
if not exist "%TL%\pc\jobs\ship_receipt_source.bat" goto no_ship_tools
set "PC_PREPARED_TOOLS_VERSION=%TLV%"
set "FAILED="

rem ---- 0. preflight before any bake: the run 22 stills and a Python with Pillow for the match must be here now, so a missing
rem input stops the job before it bakes or installs anything
if not exist "%R22%\07_V16_37.png" (set "FAILED=preflight: run 22 still missing: %R22%\07_V16_37.png" & goto done)
if not exist "%R22%\07_V16_37__c26.png" (set "FAILED=preflight: run 22 still missing: %R22%\07_V16_37__c26.png" & goto done)
call "%TL%\pc\job_wrap.bat" init "%D%" "2851" "pil" > "%D%\log_preflight.txt" 2>&1
if errorlevel 1 (set "FAILED=preflight: no Python with Pillow, log_preflight.txt" & goto done)
set "PYP=%JW_PIL%"
if not defined PYP (set "FAILED=preflight: job_wrap found no Python with Pillow" & goto done)
echo 0 preflight PASS: run 22 stills at %R22%, Pillow at %PYP% >> "%RES%"

rem ---- 1. the ship job (all seven stages, pinned). A passed run of this same pin is reused (Board Dec 6 20:19 UTC: the
rem 16 minute bake passed and only a later check failed): its result has the line commit=PIN, a line starting "done PASS",
rem the exported glb and either a saved warm-slot install or the legacy checkout at PIN.
set "SJ=%J%\out\result.txt"
set "REUSE="
call :can_reuse
if defined REUSE goto ship_reused
echo 1 ship job V16_37 stages 1-7 at %PIN_ARG% >> "%RES%"
set "SHIP=voidsworn_S10" & set "CODE=V16_37" & set "BRANCH=codex/issue-2851" & set "JOB_DIR=final2851" & set "PIN=%PIN_ARG%" & set "PC_GPU_ISSUE=2851"
call "%TL%\pc\jobs\ship_job.bat"
set "SJX=%ERRORLEVEL%"
if not "%SJX%"=="0" if exist "%SJ%" copy /y "%SJ%" "%D%\ship_job_result.txt" > nul
if not "%SJX%"=="0" (set "FAILED=ship job returned failure, see final2851\out\result.txt" & goto done)
goto ship_checked
:ship_reused
echo 1 ship job REUSED: final2851\out\result.txt is a passed run of %BUILT% for pin %PIN_ARG% >> "%RES%"
:ship_checked
if not exist "%SJ%" (set "FAILED=ship job wrote no result" & goto done)
copy /y "%SJ%" "%D%\ship_job_result.txt" > nul
findstr /b /c:"done PASS" "%SJ%" > nul
if errorlevel 1 (set "FAILED=ship job, see ship_job_result.txt" & goto done)
set "EXP=%J%\out\recipe\export\V16_37"
if not exist "%EXP%\V16_37.glb" (set "FAILED=no exported V16_37.glb" & goto done)
echo 1 ship job PASS >> "%RES%"

rem ---- 2. the export receipt: the default build, clean environment, from the recorded build pin
echo 2 export receipt >> "%RES%"
set "BL=%VT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not exist "%BL%" (set "FAILED=receipt: Blender not found at %BL%" & goto done)
set "RECEIPT_PATH=contrib/opus/tools/issue2851/default_receipt.py"
set "RECEIPT_ROOT=%TEMP%\voidsworn-final2851-receipt_%STAMP%_%RANDOM%"
call "%TL%\pc\jobs\ship_receipt_source.bat" "%BUILT%" "contrib/opus/tools/issue2851" "%RECEIPT_ROOT%" > "%D%\log_receipt_source.txt" 2>&1
if errorlevel 1 (set "FAILED=receipt: could not read inputs at %BUILT%, see log_receipt_source.txt" & goto done)
setlocal
for /f "delims==" %%V in ('set VS_ 2^>nul') do set "%%V="
for /f "delims==" %%V in ('set R209_PAINT 2^>nul') do set "%%V="
set "SHIP_FILE="
set "R209_SHIP=%RECEIPT_ROOT%\tools\recipe\ships\voidsworn_S10.json"
"%BL%" -b --python-exit-code 1 -P "%RECEIPT_ROOT%\%RECEIPT_PATH%" -- "%D%\V16_37_default_receipt.json" > "%D%\log_receipt.txt" 2>&1
endlocal & set "RX=%ERRORLEVEL%"
if not "%RX%"=="0" (set "FAILED=receipt: the default build is not forged scale, log_receipt.txt" & goto done)
findstr /c:"RECEIPT counts clinker_strakes=782 chevron_lames=290 " "%D%\log_receipt.txt" > nul
if errorlevel 1 (set "FAILED=receipt: forged-scale counts differ from run 22, log_receipt.txt" & goto done)
findstr /c:" exterior_triangles_stage4=107994" "%D%\log_receipt.txt" > nul
if errorlevel 1 (set "FAILED=receipt: exterior triangles differ from run 22, log_receipt.txt" & goto done)
echo 2 receipt PASS: default build matches run 22 >> "%RES%"

rem ---- 3. the install (publish_ship: keeps the old ship aside with an undo, deletes nothing)
set "GLB_SHA="
for /f "usebackq delims=" %%H in (`powershell -NoProfile -Command "(Get-Content -Raw '%EXP%\manifest_entry.json' | ConvertFrom-Json).files.'V16_37.glb'.sha256"`) do set "GLB_SHA=%%H"
if not defined GLB_SHA (set "FAILED=no glb sha256 in manifest_entry.json" & goto done)
echo 3 publish V16_37 built at %BUILT% glb %GLB_SHA% >> "%RES%"
rem Artoo on PR 3103: this invocation's own receipt only. Note the newest publish folder before the call, fail on a nonzero
rem exit, require a NEW folder with its own PASS, and check the GLB now in build\godot is exactly GLB_SHA.
set "PUB_BEFORE="
for /f "delims=" %%P in ('dir /b /ad /o-d "%VT%\publish\V16_37_*" 2^>nul') do if not defined PUB_BEFORE set "PUB_BEFORE=%%P"
call "%TL%\pc\jobs\publish_ship.bat" final2851 V16_37 %BUILT% %GLB_SHA% > "%D%\log_publish.txt" 2>&1
set "PX=%ERRORLEVEL%"
set "PUBDIR="
set "PUBLEAF="
for /f "delims=" %%P in ('dir /b /ad /o-d "%VT%\publish\V16_37_*" 2^>nul') do if not defined PUBLEAF set "PUBLEAF=%%P"
if defined PUBLEAF if /i not "%PUBLEAF%"=="%PUB_BEFORE%" set "PUBDIR=%VT%\publish\%PUBLEAF%"
if defined PUBDIR robocopy "%PUBDIR%" "%D%\publish" *.txt *.json *.png *.jpg /S /NFL /NDL /NJH /NJS /R:1 /W:1 > nul
if not "%PX%"=="0" (set "FAILED=publish exit %PX%, log_publish.txt" & goto done)
if not defined PUBDIR (set "FAILED=publish made no new folder of its own, log_publish.txt" & goto done)
findstr /c:"all done PASS" "%PUBDIR%\result.txt" > nul
if errorlevel 1 (set "FAILED=publish, publish\result.txt" & goto done)
set "LIVE_SHA="
for /f "usebackq delims=" %%H in (`powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 '%VT%\build\godot\assets\ships\V16_37\V16_37.glb').Hash.ToLower()"`) do set "LIVE_SHA=%%H"
echo 3 installed glb sha256 %LIVE_SHA% >> "%RES%"
if /i not "%LIVE_SHA%"=="%GLB_SHA%" (set "FAILED=installed V16_37.glb is not this job's export" & goto done)
echo 3 installed in build\godot >> "%RES%"

rem ---- 4. look bench on the installed ship (cams 170 and 26) and the match against run 22
echo 4 look bench at %PIN_ARG% >> "%RES%"
rem a fresh bench home for this invocation only (Artoo on PR 3103: never compare a reused or older capture)
set "LB_HOME=%J%\bench_%STAMP%"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
set "PC_GPU_ISSUE=2851"
call "%TL%\pc\jobs\look_bench.bat" %PIN_ARG% none > "%D%\log_bench.txt" 2>&1
if errorlevel 1 (set "FAILED=look bench, log_bench.txt, %LB_HOME%\status.txt" & goto done)
if not exist "%R22%" (set "FAILED=run 22 bench frames missing at %R22%" & goto done)
"%PYP%" "%RECEIPT_ROOT%\contrib\opus\tools\issue2851\final_match.py" "%R22%" "%LB_HOME%\runs" "%D%\match" %PIN_ARG% frontier > "%D%\log_match.txt" 2>&1
if errorlevel 1 (set "FAILED=match sheets, log_match.txt" & goto done)
echo 4 match sheets in pc-out\match >> "%RES%"

:done
if defined FAILED (echo done FAILED: %FAILED% >> "%RES%") else (echo done PASS >> "%RES%")
rem ---- 5. relay (on a pass or a fail, so the Board sees either)
powershell -NoProfile -ExecutionPolicy Bypass -File "%TL%\pc\relay_push.ps1" 2851final "%D%" results > "%J%\log_relay.txt" 2>&1
if errorlevel 1 echo relay FAILED: see %J%\log_relay.txt >> "%RES%"
if defined FAILED (echo all done FAILED: %FAILED% >> "%RES%" & type "%RES%" & exit /b 1)
echo all done PASS >> "%RES%"
type "%RES%"
exit /b 0

:no_ship_tools
echo all done FAILED: selected tools_live version is missing ship job tools >> "%RES%"
type "%RES%"
exit /b 2

rem ---- subroutine: REUSE=1 when final2851\out holds a passed ship job of this pin, or of REUSE_FROM when the only file that
rem differs between REUSE_FROM and the pin is this bat; BUILT is then the commit that bake was built at
:can_reuse
if not exist "%SJ%" exit /b 0
if not exist "%J%\out\recipe\export\V16_37\V16_37.glb" exit /b 0
if not exist "%J%\out\recipe\export\V16_37\manifest_entry.json" exit /b 0
findstr /b /c:"done PASS" "%SJ%" > nul
if errorlevel 1 exit /b 0
set "CAND="
findstr /b /c:"commit=%PIN_ARG%" "%SJ%" > nul
if not errorlevel 1 set "CAND=%PIN_ARG%"
if not defined CAND if defined REUSE_FROM call :reuse_from_ok
if not defined CAND exit /b 0
if exist "%J%\out\slot_checkout.txt" goto reuse_slot
set "HEADNOW="
for /f "delims=" %%H in ('git -C "%J%\repo" rev-parse HEAD 2^>nul') do set "HEADNOW=%%H"
if /i not "%HEADNOW%"=="%CAND%" exit /b 0
goto reuse_ok
:reuse_slot
if not exist "%J%\out\installed\V16_37\V16_37.glb" exit /b 0
:reuse_ok
set "BUILT=%CAND%"
set "REUSE=1"
exit /b 0

:reuse_from_ok
findstr /b /c:"commit=%REUSE_FROM%" "%SJ%" > nul
if errorlevel 1 exit /b 0
git --git-dir="%VT%\repo-mirror.git" diff --name-only %REUSE_FROM% %PIN_ARG% > "%D%\reuse_diff.txt" 2> nul
if errorlevel 1 exit /b 0
findstr /b /c:"tools/pc/jobs/FINAL2851.bat" "%D%\reuse_diff.txt" > nul
if errorlevel 1 exit /b 0
findstr /v /b /c:"tools/pc/jobs/FINAL2851.bat" "%D%\reuse_diff.txt" > nul
if not errorlevel 1 exit /b 0
set "CAND=%REUSE_FROM%"
exit /b 0
