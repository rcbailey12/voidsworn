@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged
rem Refs #2966 run 14 (PILOT2966R14, Board Dec 8 2026). Same bench as run 13, but V16_37 is built FRESH at this pin by the
rem shared ship job (all seven recipe stages, main's forged Sunward kit from #2851/#3142 plus interior_kit=3 rooms), instead
rem of overlaying run 10's Dec 6 paint export (Neon look_2966r13: the stale export failed the Dec 8 ship rules).
rem   0. ship_job.bat builds V16_37 at this pin. Require exit 0, the exact pin in out\result.txt, and done PASS;
rem   1. stages that fresh export as the overlay ship; 2 to 4 as run 13 (rows moments_2966r13.json, controls, orb_check).
rem No install into the game and no push.
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "PIN="
git -C "%SRC%" diff --quiet HEAD -- || goto no_pin
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "HEAD^{commit}" 2^>nul') do set "PIN=%%P"
if not defined PIN goto no_pin
set "ROWS=%SRC%\contrib\opus\tools\issue2966\moments_2966r13.json"
if not exist "%ROWS%" (echo FAILED: no rows file in the pinned checkout: %ROWS% & exit /b 1)
findstr /c:"c2966_I15_11_split_ctrl" "%ROWS%" > nul || (echo FAILED: the rows file has no Glasswright control row & exit /b 1)
findstr /c:"c2966_H9_23_breach_ctrl" "%ROWS%" > nul || (echo FAILED: the rows file has no Meridian control row & exit /b 1)
set "CTRL_ROWS=%SRC%\contrib\opus\tools\issue2966\moments_2966r13_ctrl.json"
if not exist "%CTRL_ROWS%" (echo FAILED: no control rows file %CTRL_ROWS% & exit /b 1)
set "BASELINE_PIN="
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "refs/remotes/origin/main^{commit}" 2^>nul') do set "BASELINE_PIN=%%P"
if not defined BASELINE_PIN (echo FAILED: no origin/main commit for BEFORE & exit /b 1)
if /i "%BASELINE_PIN%"=="%PIN%" (echo FAILED: BEFORE origin/main must differ from the pilot pin & exit /b 1)
echo PILOT2966R14 BEFORE origin/main %BASELINE_PIN% AFTER %PIN%
rem Artoo on PR 3106 (d09e3c40): with LB_MOMENTS set, look_bench.bat names the run folder <LB_RUN_NAME>_<tool8>_<rows8>
rem (its :run_path, rows8 from git hash-object of the rows file), plus _<pin8> when that name is cached for another pin.
rem Resolve it the same way here, before the GPU is taken, and read only that folder afterwards.
set "ROWS_KEY="
for /f %%H in ('git -C "%SRC%" hash-object "%ROWS%"') do set "ROWS_KEY=%%H"
if not defined ROWS_KEY (echo FAILED: cannot hash the rows file %ROWS% & exit /b 1)
set "PIN8=%PIN:~0,8%"
set "RUN_DIR=%USERPROFILE%\Downloads\voidsworn_test\look_bench_2966r14\runs\r14_pilot_%PIN8%_%ROWS_KEY:~0,8%"
echo PILOT2966R14 expects its stills in %RUN_DIR%

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "J=%VT%\job2966r14"
if not exist "%J%" mkdir "%J%"
rem 0. the fresh V16_37 build at this pin (ship_job runs from its own copy; it checks PIN right after its checkout)
set "SHIP=voidsworn_S10"
set "CODE=V16_37"
set "BRANCH=codex/issue-2966"
set "JOB_DIR=job2966r14\ship_V16_37"
set "STAGES="
rem ship_job clears SHIP, CODE, BRANCH, JOB_DIR, STAGES and PIN in the caller on exit: keep this pilot's PIN
set "KEEP_PIN=%PIN%"
call "%SRC%\tools\pc\jobs\ship_job.bat"
set "SHIP_RC=%ERRORLEVEL%"
set "PIN=%KEEP_PIN%"
set "SJ_OUT=%VT%\job2966r14\ship_V16_37\out"
if not "%SHIP_RC%"=="0" (echo FAILED: ship_job exit %SHIP_RC%, see %SJ_OUT%\result.txt & exit /b %SHIP_RC%)
findstr /l /x /c:"commit=%PIN%" "%SJ_OUT%\result.txt" > nul || (echo FAILED: ship_job result is not from %PIN%, see %SJ_OUT%\result.txt & exit /b 1)
findstr /l /b /c:"done PASS " "%SJ_OUT%\result.txt" > nul || (echo FAILED: the fresh V16_37 ship job did not pass, see %SJ_OUT%\result.txt & exit /b 1)
set "R10_EXPORT=%SJ_OUT%\recipe\export\V16_37"
if not exist "%R10_EXPORT%\V16_37.glb" (echo FAILED: no fresh export at %R10_EXPORT% & exit /b 1)
if not exist "%R10_EXPORT%\manifest_entry.json" (echo FAILED: no manifest_entry.json at %R10_EXPORT% & exit /b 1)
for /f "delims=" %%H in ('powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '%R10_EXPORT%\V16_37.glb').Hash.ToLower()"') do set "GOT=%%H"
echo PILOT2966R14 fresh V16_37.glb sha256 %GOT%> "%J%\V16_37_export_sha256.txt"
rem The overlay source: a godot-shaped folder holding only the pilot ship (this job's own copy; lb_overlay_ship reads it).
set "OV_FROM=%J%\ov_fresh_export"
robocopy "%R10_EXPORT%" "%OV_FROM%\assets\ships\V16_37" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > "%J%\copy_export.txt"
if errorlevel 8 (echo FAILED: could not stage the fresh export & exit /b 1)
set "OV_CODE=V16_37"
set "OV_ENTRY=%R10_EXPORT%\manifest_entry.json"

set "LB_HOME=%VT%\look_bench_2966r14"
set "LB_SHIPS=%VT%\build\godot"
set "LB_FRESH=1"
set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%PIN%"
set "LB_RUN_NAME=r14_pilot"
set "LB_PRE_RUN=%SRC%\tools\pc\jobs\lb_overlay_ship.bat"
set "LB_MOMENTS=%ROWS%"
set "LB_ARGS="
set "LB_VIDEO="
set "LB_QUIET=1"
set "PC_GPU_ISSUE=2966"
set "VS_LB_FX_TRACE=r6_V16_37_split,c2966_V16_37_split_fore,c2966_V16_37_split_aft,c2966_V16_37_breach"

pushd "%SRC%" || exit /b 1
call "%SRC%\tools\pc\jobs\look_bench.bat" "%PIN%" none
set "BENCH_RC=%ERRORLEVEL%"
popd
if not "%BENCH_RC%"=="0" (echo FAILED: look bench exit %BENCH_RC%, see %LB_HOME% & exit /b %BENCH_RC%)
rem The Meridian BEFORE uses the origin/main pin resolved at launch, with the same control row.
set "LB_TOOL_REF=%BASELINE_PIN%"
set "LB_RUN_NAME=r14_ctrl_before"
set "LB_MOMENTS=%CTRL_ROWS%"
set "VS_LB_FX_TRACE="
pushd "%SRC%" || exit /b 1
call "%SRC%\tools\pc\jobs\look_bench.bat" "%BASELINE_PIN%" none
set "CTRL_RC=%ERRORLEVEL%"
popd
if not "%CTRL_RC%"=="0" (echo FAILED: control look bench at %BASELINE_PIN% exit %CTRL_RC%, see %LB_HOME% & exit /b %CTRL_RC%)

set "JW=%SRC%\tools\pc\job_wrap.bat"
call "%JW%" init "%J%\check" "2966" "pil"
if errorlevel 1 exit /b 1
set "JW_STEP=orb and breach pixel counts"
set "JW_EXPECT=%J%\check\orb_check.txt"
set "JW_CONTINUE=1"
rem Artoo on PR 3106: only this run's capture folder, and an orb or a missing still fails the job.
if not exist "%RUN_DIR%\DONE.txt" if exist "%RUN_DIR%_%PIN8%\DONE.txt" set "RUN_DIR=%RUN_DIR%_%PIN8%"
call "%JW%" run 300 "%JW_PIL%" -B "%~dp0orb_check.py" "%RUN_DIR%" > "%J%\check\orb_check.txt" 2>&1
call "%JW%" end
set "END_RC=%ERRORLEVEL%"
type "%J%\check\orb_check.txt"
echo PILOT2966R14 frames: "%RUN_DIR%"  control before: %LB_HOME%\runs\r14_ctrl_before_*  fx trace: the [fx_trace] lines in that run's bench log
if not "%END_RC%"=="0" (echo PILOT2966R14 FAILED at %PIN%: see orb_check.txt and %J%\check\done.txt & exit /b %END_RC%)
echo PILOT2966R14 done at %PIN%
exit /b 0

:no_pin
echo FAILED: run from a clean committed checkout of the run 14 pin.
exit /b 1
