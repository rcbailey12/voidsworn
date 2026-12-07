@echo off
rem PC_GPU_QUEUE=staged 1 4
rem Refs #1502 run 2. Measures the cost of the RGBA16F battle sky bake against the old RGBA8 one, and draws both.
rem Usage: sky_hdr_ab.bat PIN   (PIN = the PR head commit; it carries the look bench part "sky_hdr")
rem Queue it with its companion verify_sky_hdr.ps1 (same folder).
rem One fresh look bench run on PIN. For two battle skies (nebula_storm, deep_storm) it builds the battle world on the old
rem RGBA8 bake (VS_SKY_HDR_BAKE=0) and on the new RGBA16F default, then records a cold sky bake and a warm disk load, the
rem panorama size and the renderer's texture and video memory, and draws full 1920x1080 frames at cameras 26 and 170.
rem Only the bench render books the GPU solo: --measure marks it as a timing step for gpu_slots.js (bake and load
rem times); checkout, import and the copy book nothing.
rem Output: %VT%\board\sky_hdr_1502\<run>\  (8 frames + summary.json, rgba16f_minus_rgba8 per sky)
setlocal EnableExtensions DisableDelayedExpansion
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "PIN=%~1"
if not defined PIN (echo FAILED: pass the PR head commit & exit /b 2)
if not exist "%~dp0verify_sky_hdr.ps1" (echo FAILED: verify_sky_hdr.ps1 missing next to this launcher; queue it with its companion & exit /b 2)
set "SHA="
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "%PIN%^{commit}" 2^>nul') do set "SHA=%%P"
if not defined SHA (echo FAILED: cannot resolve %PIN% & exit /b 2)
set "STAMP="
for /f "delims=" %%T in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%T"
if not defined STAMP (echo FAILED: no time stamp & exit /b 2)

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "LB_HOME=%VT%\look_bench_1502_r2"
set "LB_SHIPS=%VT%\build\godot"
set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%SHA%"
rem A run name of its own: the bench never reuses an older run's pictures or numbers.
set "LB_RUN_NAME=sky_hdr_%STAMP%"
set "LB_PRE_RUN="
set "LB_MOMENTS="
set "LB_VIDEO="
set "LB_QUIET=1"
set "LB_ARGS=--part sky_hdr --measure"
set "PC_GPU_ISSUE=1502"
rem The bench sets each arm itself; a value left in this shell must not leak into the RGBA16F arm.
set "VS_SKY_HDR_BAKE="
set "RUNDIR=%LB_HOME%\runs\%LB_RUN_NAME%"
set "SHOTS=%VT%\board\sky_hdr_1502\%LB_RUN_NAME%"
if exist "%RUNDIR%" (echo FAILED: "%RUNDIR%" already exists & exit /b 2)
if exist "%SHOTS%" (echo FAILED: "%SHOTS%" already exists & exit /b 2)

pushd "%SRC%" || exit /b 1
call "%SRC%\tools\pc\jobs\look_bench.bat" "%SHA%" none
set "BENCH_RC=%ERRORLEVEL%"
popd
if not "%BENCH_RC%"=="0" (echo FAILED: look bench exit %BENCH_RC%, see "%LB_HOME%\status.txt" & exit /b %BENCH_RC%)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0verify_sky_hdr.ps1" -Run "%RUNDIR%\sky_hdr" -Commit %SHA% -Since %STAMP% -Dest "%SHOTS%"
if errorlevel 1 (echo FAILED: sky_hdr results did not verify, see above & exit /b 1)
echo Sky HDR A/B ready in "%SHOTS%" (summary.json has the numbers)
exit /b 0
