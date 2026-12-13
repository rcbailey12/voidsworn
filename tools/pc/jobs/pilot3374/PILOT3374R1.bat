@echo off
rem Issue 3374 run 1 pilot (PC seat, Board 14:24Z Dec 8; Board review of PR 3378 at a77e9f09): D21_23 Zenith (deathless_E12) and D9_23
rem (deathless_E13) rebaked through all seven recipe stages with the pin's own tools/pc/jobs/ship_job.bat (painted on the RTX 5080; stage 7
rem installs only into each leased slot, never into build\godot), then bench3374r1.bat beside the E15 Gatehouse r20 export at the same light.
rem Copied from the 1423 r20 pilot bat (job1423r8\RUN_1423R20_PILOT.bat.tmpl). Each hull's detail_check reading (normal relief, albedo
rem contrast, roughness spread) is copied into result.txt. Nothing rebakes the fleet or installs.
rem   PILOT3374R1.bat <40-character pin>   (job3374\src is a clean worktree at the pin)
rem The waiter copies the E15 r20 export (job1423r8\ship_E15, pin e18bb33e, done PASS) to job3374\e15_r20\E15 first.
rem Last line: PILOT3374R1 PASS [REVIEW ONLY] or FAILED.
setlocal EnableExtensions DisableDelayedExpansion
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "JP=%V%\job3374"
set "SRC=%JP%\src"
set "PIN1423=%~1"
set "BRANCH1423=codex/issue-3374"
set "RUN1423=3374r1"
set "INSTALLED=%V%\build\godot"
set "BPY=%V%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToUniversalTime().ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "RO=%JP%\out_%STAMP%"
mkdir "%RO%" || exit /b 1
> "%JP%\last_stamp.txt" echo %STAMP%
set "LOG=%RO%\result.txt"
set "FAILS="
set "PASSED="
set "REVIEW="
> "%LOG%" echo start PILOT3374R1 %PIN1423% %DATE% %TIME%, UTC stamp %STAMP%
rem PC seat 02:00Z Dec 8 (Board): the queue gives every job a token, staged ones too; fail only when the booking is not staged.
if defined PC_GPU_QUEUE_MODE if /i not "%PC_GPU_QUEUE_MODE%"=="staged" set "FAILS=queued with a whole-job GPU booking (%PC_GPU_QUEUE_MODE%); use rem PC_GPU_QUEUE=staged"
if not exist "%BPY%" set "FAILS=no Blender python at %BPY%"
powershell.exe -NoProfile -Command "if ($env:PIN1423 -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 set "FAILS=pass the 40-character pin"
if not exist "%JP%\e15_r20\E15\E15.glb" set "FAILS=no E15 r20 export at job3374\e15_r20\E15"
if defined FAILS goto preflight_failed
set "SRC_HEAD="
for /f "delims=" %%H in ('git -C "%SRC%" rev-parse HEAD 2^>nul') do set "SRC_HEAD=%%H"
if /i not "%SRC_HEAD%"=="%PIN1423%" set "FAILS=job3374\src is at %SRC_HEAD%, not %PIN1423%"
if defined FAILS goto preflight_failed
git -C "%SRC%" status --porcelain > "%RO%\src_status.txt" 2>&1
for %%Z in ("%RO%\src_status.txt") do if %%~zZ GTR 0 set "FAILS=job3374\src is not clean, see src_status.txt"
if defined FAILS goto preflight_failed
set "PIN_BLOB="
set "COPY_BLOB="
for /f "delims=" %%H in ('git -C "%SRC%" rev-parse "%PIN1423%:tools/pc/jobs/ship_job.bat"') do set "PIN_BLOB=%%H"
if not exist "%JP%\bin" mkdir "%JP%\bin"
copy /y "%SRC%\tools\pc\jobs\ship_job.bat" "%JP%\bin\ship_job.bat" > nul
for /f "delims=" %%H in ('git -C "%SRC%" hash-object "%JP%\bin\ship_job.bat"') do set "COPY_BLOB=%%H"
if /i not "%PIN_BLOB%"=="%COPY_BLOB%" set "FAILS=bin\ship_job.bat is not the pin's ship_job.bat"
if not exist "%INSTALLED%\gen\ships\D21_23.scn" set "FAILS=build\godot has no generated D21_23 scene"
if not exist "%INSTALLED%\gen\ships\D9_23.scn" set "FAILS=build\godot has no generated D9_23 scene"
if defined FAILS goto preflight_failed
for %%S in (deathless_E12:D21_23 deathless_E13:D9_23) do (
  for /f "tokens=1,2 delims=:" %%A in ("%%S") do call :preflight_ship %%A %%B
)
if defined FAILS goto preflight_failed
>> "%LOG%" echo preflight PASS: clean src at %PIN1423%, ship_job blob %PIN_BLOB%
for %%S in (deathless_E12:D21_23 deathless_E13:D9_23) do (
  for /f "tokens=1,2 delims=:" %%A in ("%%S") do call :ship %%A %%B
)
>> "%LOG%" echo rebaked and checked:%PASSED%
if not defined PASSED goto done
call "%SRC%\tools\pc\jobs\pilot3374\bench3374r1.bat" "%JP%\bench_%STAMP%" "%PASSED%" "%PIN1423%"
if errorlevel 1 call :addfail "look bench, see bench_%STAMP%\status.txt"
:done
if defined FAILS >> "%LOG%" echo PILOT3374R1 FAILED: %FAILS%
if defined FAILS exit /b 1
if defined REVIEW (>> "%LOG%" echo PILOT3374R1 PASS REVIEW ONLY: stage 5 or the ship job did not pass, pictures are for review) else (>> "%LOG%" echo PILOT3374R1 PASS)
exit /b 0

:preflight_ship
if not exist "%SRC%\tools\recipe\ships\%1.json" set "FAILS=no tools\recipe\ships\%1.json at the pin"
if defined FAILS exit /b 0
set "GC="
for /f "usebackq delims=" %%L in (`""%BPY%" "%SRC%\tools\recipe\ship.py" %1 get game_code"`) do set "GC=%%L"
if /i not "%GC%"=="%2" set "FAILS=%1 builds %GC%, not %2"
exit /b 0

:ship
setlocal
set "SHIP=%1"
set "CODE=%2"
set "PIN=%PIN1423%"
set "BRANCH=%BRANCH1423%"
set "JOB_DIR=job3374\ship_%2"
set "STAGES=1_concept_in 2_shape_ref 3_trace_hull 4_parts_kit 5_paint_bake 6_lod 7_export"
set "PC_GPU_ISSUE=3374r1_%2"
set "PAINT_BASE="
set "SJ=%V%\job3374\ship_%2"
>> "%LOG%" echo ship %2 (%1) start %TIME%
call "%JP%\bin\ship_job.bat"
set "SJ_RC=%ERRORLEVEL%"
>> "%LOG%" echo ship %2 exit %SJ_RC% at %TIME%
set "WHY="
if not exist "%SJ%\out\result.txt" set "WHY=no result.txt"
set "RV="
if not defined WHY findstr /b /c:"done PASS" "%SJ%\out\result.txt" > nul || set "RV=1"
if not defined WHY findstr /c:"pin %PIN1423% matches the checkout" "%SJ%\out\result.txt" > nul || set "WHY=no pin receipt"
if defined RV if not defined WHY >> "%LOG%" echo ship %2: the ship job did not PASS ^(see %SJ%\out\result.txt^); continuing as REVIEW ONLY because a baked export exists
if not defined WHY if not exist "%SJ%\out\recipe\export\%2\%2.glb" set "WHY=no new export glb"
if not defined WHY findstr /i /c:"unbaked" "%SJ%\out\recipe\export\%2\export_status.txt" > nul 2>&1 && set "WHY=the export is an unbaked test"
if not defined WHY (findstr /c:"Cycles device: OPTIX" /c:"Cycles device: CUDA" "%SJ%\out\recipe\log_bake.txt" | findstr /i /c:"RTX 5080" > nul) || set "WHY=the bake log names no RTX 5080 Cycles device"
if exist "%SJ%\out\recipe\log_detail.txt" (for /f "delims=" %%D in ('findstr /i /c:"detail check" "%SJ%\out\recipe\log_detail.txt"') do >> "%LOG%" echo ship %2 detail_check: %%D) else (>> "%LOG%" echo ship %2 detail_check: no log_detail.txt)
if defined WHY goto ship_failed
if defined RV (>> "%LOG%" echo ship %2 REVIEW ONLY: %SJ%\out\recipe\export\%2) else (>> "%LOG%" echo ship %2 PASS: %SJ%\out\recipe\export\%2)
endlocal & set "PASSED=%PASSED% %2" & if "%RV%"=="1" set "REVIEW=1"
exit /b 0
:ship_failed
>> "%LOG%" echo ship %2 FAILED: %WHY%, see %SJ%\out\result.txt
endlocal & set "FAILS=%FAILS% ship %2;"
exit /b 0

:addfail
set "FAILS=%FAILS% %~1;"
exit /b 0

:preflight_failed
>> "%LOG%" echo preflight FAILED: %FAILS%
>> "%LOG%" echo PILOT3374R1 FAILED: preflight, nothing built
exit /b 1
