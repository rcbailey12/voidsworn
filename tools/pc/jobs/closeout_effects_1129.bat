@echo off
rem Closeout effects proof (Nov 29): PRs 2308, 2310 and 2307 in one GPU session. Board queue only, on the main commit
rem after all three merged, once its checks pass (R407).
rem Usage: closeout_effects_1129.bat AFTER_SHA [BEFORE_SHA]
rem The same 31 rows (godot\bench\look_moments_closeout_1129.json) run at cameras 170 and 26 on both pins, side by side.
setlocal EnableExtensions
set "AFTER=%~1"
set AFTER | findstr /r /x "AFTER=[0-9a-fA-F][0-9a-fA-F]*" >nul || goto usage
if "%AFTER:~39,1%"=="" goto usage
if not "%AFTER:~40,1%"=="" goto usage
rem BEFORE defaults to main before the three PRs (the Nov 29 combine base).
set "BEFORE=%~2"
if "%BEFORE%"=="" set "BEFORE=63feb8fb6149ca3dc85c6535f78ac5348e673df0"
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "BENCH=%~dp0look_bench.bat"
if not exist "%BENCH%" set "BENCH=%VT%\build_b\tools\pc\jobs\look_bench.bat"
if not exist "%BENCH%" (
  echo FAILED: look_bench.bat not found.
  exit /b 2
)
set "PC_GPU_ISSUE=closeout_1129"
set "LB_HOME=%VT%\look_bench_closeout_1129"
set "LB_TOOL_REF=%AFTER%"
rem look_bench.bat wants a full path to the rows file (it runs the same rows on both pins; BEFORE does not have it).
set "LB_MOMENTS=%~dp0..\..\..\godot\bench\look_moments_closeout_1129.json"
if not exist "%LB_MOMENTS%" (
  echo FAILED: rows file not found: "%LB_MOMENTS%"
  exit /b 2
)
set "LB_PRE_RUN="
set "LB_RUN_NAME="
set "LB_QUIET=1"
call "%BENCH%" "%AFTER%" "%BEFORE%"
exit /b %ERRORLEVEL%

:usage
echo Usage: closeout_effects_1129.bat AFTER_SHA ^(the full 40-character reviewed commit^)
exit /b 2
