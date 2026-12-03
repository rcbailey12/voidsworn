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
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
if not defined TLV if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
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
set "PC_PREPARED_TOOLS_VERSION=%TLV%"
set "JW_NO_REFRESH=1"
set "LB_RESULT_ID="
for /f %%I in ('powershell -NoProfile -Command "[guid]::NewGuid().ToString('N')"') do set "LB_RESULT_ID=%%I"
if not defined LB_RESULT_ID (
  echo FAILED: could not create a capture run ID.
  exit /b 2
)
if not defined LB_HOME set "LB_HOME=%VT%\look_bench_2533_%AFTER:~0,8%_%LB_RESULT_ID%"
if not defined LB_SHEETS set "LB_SHEETS=%LB_HOME%\sheets"
set "LB_TOOL_REF=%AFTER%"
set "LB_QUIET=1"
set "LB_PRE_RUN="
set "LB_RUN_NAME="
call "%BENCH%" "%AFTER%" none go
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
  echo FAILED: pilot look bench exited %RC% at "%LB_HOME%".
  exit /b %RC%
)
findstr /l /x /c:"look bench PASS %LB_RESULT_ID%" "%LB_HOME%\status.txt" >nul 2>&1
if errorlevel 1 (
  echo FAILED: look bench did not complete this capture at "%LB_HOME%".
  exit /b 2
)
echo Find the per-effect pictures and provenance under "%LB_SHEETS%" in the revision folder's moments folder.
exit /b 0

:usage
echo Usage: capture_pilots.bat FULL_COMMIT_SHA ^(after green checks and review^)
exit /b 2
