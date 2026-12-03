@echo off
rem Refs #2533. Board GPU queue only, after green checks and review.
rem Usage: set CAPTURE_ROWS=<rows json> and CAPTURE_ISSUE=<issue>, then capture_pilots.bat FULL_COMMIT_SHA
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
rem The caller names its own rows and issue, so one issue's rows never pass as another's capture.
if not defined CAPTURE_ROWS goto usage
if not defined CAPTURE_ISSUE goto usage
set CAPTURE_ISSUE | findstr /r /x "CAPTURE_ISSUE=[1-9][0-9]*" >nul || goto usage
set "LB_MOMENTS=%CAPTURE_ROWS%"
if not exist "%LB_MOMENTS%" (
  echo FAILED: CAPTURE_ROWS file not found: "%LB_MOMENTS%".
  exit /b 2
)
findstr /r /c:"Refs #%CAPTURE_ISSUE%[^0-9]" "%LB_MOMENTS%" >nul || (
  echo FAILED: CAPTURE_ROWS does not belong to issue %CAPTURE_ISSUE%.
  exit /b 2
)
set "PC_GPU_ISSUE=%CAPTURE_ISSUE%"
set "VS_LAYER_SPLIT=all"
set "PC_PREPARED_TOOLS_VERSION=%TLV%"
set "JW_NO_REFRESH=1"
set "LB_RESULT_ID="
for /f %%I in ('powershell -NoProfile -Command "[guid]::NewGuid().ToString('N')"') do set "LB_RESULT_ID=%%I"
if not defined LB_RESULT_ID (
  echo FAILED: could not create a capture run ID.
  exit /b 2
)
if not defined LB_HOME set "LB_HOME=%VT%\look_bench_%CAPTURE_ISSUE%_%AFTER:~0,8%_%LB_RESULT_ID%"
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
echo Usage: set CAPTURE_ROWS and CAPTURE_ISSUE, then capture_pilots.bat FULL_COMMIT_SHA ^(after green checks and review^)
exit /b 2
