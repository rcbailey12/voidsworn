@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Refs #2569. Run from the reviewed branch after green checks. No bake, install or push.
rem Optional arguments: AFTER BEFORE. Defaults: this checkout's commit and the Board's main baseline.
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "AFTER_REF=%~1"
set "BEFORE_REF=%~2"
if not defined AFTER_REF set "AFTER_REF=HEAD"
if not defined BEFORE_REF set "BEFORE_REF=587e60b120707f2f8a2e8bb8865a869ea6e6d25d"
set "AFTER_SHA="
set "BEFORE_SHA="
git -C "%SRC%" diff --quiet HEAD -- || goto no_pin
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "%AFTER_REF%^{commit}" 2^>nul') do set "AFTER_SHA=%%P"
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify "%BEFORE_REF%^{commit}" 2^>nul') do set "BEFORE_SHA=%%P"
if not defined AFTER_SHA goto no_pin
if not defined BEFORE_SHA goto no_pin
if /i "%AFTER_SHA%"=="%BEFORE_SHA%" goto no_pin

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "LB_HOME=%VT%\look_bench_2569_r6"
set "LB_SHIPS=%VT%\build\godot"
set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%AFTER_SHA%"
set "LB_RUN_NAME="
set "LB_PRE_RUN="
set "LB_MOMENTS="
set "LB_VIDEO="
set "LB_QUIET=1"
set "LB_ARGS=--part all --only d_cruiser,p_crit --fleet-cams 170,26 --battle-grade"
set "PC_GPU_ISSUE=2569"
set "VS_SHIP_LOOK_V2=1"
set "VS_FLEET_LIGHTING=1"
set "VS_WOUNDS_V2=1"
set "VS_BATTLE_LUT=1"

pushd "%SRC%" || exit /b 1
rem The canonical bench uses job_wrap and tmo for both revisions, with the same installed hull source.
call "%SRC%\tools\pc\jobs\look_bench.bat" "%AFTER_SHA%" "%BEFORE_SHA%"
set "BENCH_RC=%ERRORLEVEL%"
popd
if not "%BENCH_RC%"=="0" exit /b %BENCH_RC%

rem The bench names runs and sheets by the 8-character pins (look_bench.bat :run_path).
set "BEFORE_SHORT=%BEFORE_SHA:~0,8%"
set "AFTER_SHORT=%AFTER_SHA:~0,8%"
set "PAIR_ROOT=%LB_SHEETS%\%BEFORE_SHORT%_vs_%AFTER_SHORT%"
set "JW=%SRC%\tools\pc\job_wrap.bat"
call "%JW%" init "%PAIR_ROOT%\pilots" "2569" "pil"
if errorlevel 1 exit /b 1
set "JW_STEP=match pilot crops at 170 and 26"
set "JW_EXPECT=%PAIR_ROOT%\pilots\pairs.txt"
call "%JW%" run 90 "%JW_PIL%" -B "%~dp0review.py" pc "%LB_HOME%\runs\%BEFORE_SHORT%" "%LB_HOME%\runs\%AFTER_SHORT%" "%PAIR_ROOT%" --before-commit %BEFORE_SHA% --after-commit %AFTER_SHA% > "%PAIR_ROOT%\pilots\pair_log.txt" 2>&1
call "%JW%" end
if errorlevel 1 exit /b 1
echo Pilot pairs and effect moments: "%PAIR_ROOT%"
start "" explorer "%PAIR_ROOT%"
exit /b 0

:no_pin
echo FAILED: use distinct committed before and after revisions in a clean reviewed checkout.
exit /b 1
