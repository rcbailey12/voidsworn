@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Refs #2966 run 12 (PILOT2966R12). Run from a clean checkout of the reviewed pin, after green checks. No bake, no
rem install into the game, no push: run 12 changes game code only, so it benches run 10's painted pilot export again.
rem   1. checks run 10's painted V16_37 export by its sha256 (pc-out-2966r10 V16_37_export_sha256.txt) and stages it as
rem      the overlay ship (a copy in this job's own folder);
rem   2. look_bench.bat at this pin, rows from THIS checkout (contrib\opus\tools\issue2966\moments_2966r12.json, the run
rem      11 rows unchanged, Glasswright control c2966_I15_11_split_ctrl included), the export laid over the bench checkout by the
rem      pinned tools\pc\jobs\lb_overlay_ship.bat (stage 7's manifest merge, cache rebuild and readback);
rem      VS_LB_FX_TRACE prints every drawn effect card and light with its frame position at each split and breach still
rem      ([fx_trace] lines in the bench log), so any white region can be named by the draw that made it;
rem   3. orb_check.py counts pixels over 220 in Neon's orb boxes and the run 11 breach glare boxes (ORB_CHECK PASS needs 0
rem      in each orb and glare box).
rem Pairs: run 11's frames are pc-out-2966r11 frames_r11 (same export, same rows), so only this pin is benched.
rem Optional: R10_EXPORT, the run 10 export folder, if it moved.
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "PIN="
git -C "%SRC%" diff --quiet HEAD -- || goto no_pin
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "HEAD^{commit}" 2^>nul') do set "PIN=%%P"
if not defined PIN goto no_pin
set "ROWS=%SRC%\contrib\opus\tools\issue2966\moments_2966r12.json"
if not exist "%ROWS%" (echo FAILED: no rows file in the pinned checkout: %ROWS% & exit /b 1)
findstr /c:"c2966_I15_11_split_ctrl" "%ROWS%" > nul || (echo FAILED: the rows file has no Glasswright control row & exit /b 1)
rem Artoo on PR 3106 (d09e3c40): with LB_MOMENTS set, look_bench.bat names the run folder <LB_RUN_NAME>_<tool8>_<rows8>
rem (its :run_path, rows8 from git hash-object of the rows file), plus _<pin8> when that name is cached for another pin.
rem Resolve it the same way here, before the GPU is taken, and read only that folder afterwards.
set "ROWS_KEY="
for /f %%H in ('git -C "%SRC%" hash-object "%ROWS%"') do set "ROWS_KEY=%%H"
if not defined ROWS_KEY (echo FAILED: cannot hash the rows file %ROWS% & exit /b 1)
set "PIN8=%PIN:~0,8%"
set "RUN_DIR=%USERPROFILE%\Downloads\voidsworn_test\look_bench_2966r12\runs\r12_pilot_%PIN8%_%ROWS_KEY:~0,8%"
echo PILOT2966R12 expects its stills in %RUN_DIR%

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "J=%VT%\job2966r12"
if not defined R10_EXPORT set "R10_EXPORT=%VT%\job2966r10\ship_V16_37\out\recipe\export\V16_37"
set "R10_GLB_SHA=82e8ef6d55827a0d2d92d7d6c7d7577d3ffa32e6d39c9491141f78c09f7405a4"
if not exist "%R10_EXPORT%\V16_37.glb" (echo FAILED: no run 10 export at %R10_EXPORT% & exit /b 1)
if not exist "%R10_EXPORT%\manifest_entry.json" (echo FAILED: no manifest_entry.json at %R10_EXPORT% & exit /b 1)
set "GOT="
for /f "delims=" %%H in ('powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '%R10_EXPORT%\V16_37.glb').Hash.ToLower()"') do set "GOT=%%H"
if /i not "%GOT%"=="%R10_GLB_SHA%" (echo FAILED: %R10_EXPORT%\V16_37.glb is %GOT%, not run 10's %R10_GLB_SHA% & exit /b 1)
if not exist "%J%" mkdir "%J%"
rem The overlay source: a godot-shaped folder holding only the pilot ship (this job's own copy; lb_overlay_ship reads it).
set "OV_FROM=%J%\ov_r10_export"
robocopy "%R10_EXPORT%" "%OV_FROM%\assets\ships\V16_37" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > "%J%\copy_export.txt"
if errorlevel 8 (echo FAILED: could not stage the run 10 export & exit /b 1)
set "OV_CODE=V16_37"
set "OV_ENTRY=%R10_EXPORT%\manifest_entry.json"

set "LB_HOME=%VT%\look_bench_2966r12"
set "LB_SHIPS=%VT%\build\godot"
set "LB_FRESH=1"
set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%PIN%"
set "LB_RUN_NAME=r12_pilot"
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
echo PILOT2966R12 frames: "%RUN_DIR%"  fx trace: the [fx_trace] lines in that run's bench log
if not "%END_RC%"=="0" (echo PILOT2966R12 FAILED at %PIN%: see orb_check.txt and %J%\check\done.txt & exit /b %END_RC%)
echo PILOT2966R12 done at %PIN%
exit /b 0

:no_pin
echo FAILED: run from a clean committed checkout of the run 12 pin.
exit /b 1
