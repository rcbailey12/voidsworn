@echo off
rem Refs #2533. Board GPU queue only, after green checks and review.
rem Usage: capture_pilots.bat FULL_COMMIT_SHA
setlocal EnableExtensions DisableDelayedExpansion
set "AFTER=%~1"
if not defined AFTER goto usage
set AFTER | findstr /r /x "AFTER=[0-9a-fA-F][0-9a-fA-F]*" >nul || goto usage
if "%AFTER:~39,1%"=="" goto usage
if not "%AFTER:~40,1%"=="" goto usage

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
set "BENCH=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not exist "%BENCH%" (
  echo FAILED: installed PC look_bench.bat not found.
  exit /b 2
)
set "LB_MOMENTS=%~dp0capture_pilots_rows.json"
if not exist "%LB_MOMENTS%" (
  echo FAILED: capture_pilots_rows.json must sit beside this bat.
  exit /b 2
)
set "PC_GPU_ISSUE=2533"
set "VS_LAYER_SPLIT=all"
if not defined LB_HOME set "LB_HOME=%VT%\look_bench_2698v"
if not defined LB_SHEETS set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%AFTER%"
set "LB_QUIET=1"
set "LB_PRE_RUN="
set "LB_RUN_NAME=pilot2533r9_%AFTER:~0,8%"
call "%BENCH%" "%AFTER%" none go
if errorlevel 1 exit /b %ERRORLEVEL%
if not exist "%LB_HOME%\tools.cmd" exit /b 2
call "%LB_HOME%\tools.cmd"
if not defined JW_PIL exit /b 2
call "%VT%\tools_live\%TLV%\pc\tmo.bat" 180 "%JW_PIL%" "%~dp0capture_pilots_sheet.py" "%LB_HOME%\runs" "%LB_SHEETS%" "%LB_RUN_NAME%" "%AFTER%" "%LB_MOMENTS%"
exit /b %ERRORLEVEL%

:usage
echo Usage: capture_pilots.bat FULL_COMMIT_SHA ^(after green checks and review^)
exit /b 2
