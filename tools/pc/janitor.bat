@echo off
setlocal EnableExtensions
rem Issue 3475: keep PowerShell ModuleAnalysisCache out of the checkout when LOCALAPPDATA is unset, relative, or checkout-local.
set "_JAN_SCRIPT_DIR=%~dp0"
for %%I in ("%~dp0.") do set "_JAN_SABS=%%~fI"
for %%I in ("%~dp0..\..") do set "_JAN_REPO_DIR=%%~fI"
set "_JAN_TEMP=%PC_RUN_TEMP%"
if "%_JAN_TEMP%"=="" set "_JAN_TEMP=%TEMP%"
if "%_JAN_TEMP%"=="" set "_JAN_TEMP=%TMP%"
if "%_JAN_TEMP%"=="" set "_JAN_TEMP=%SystemRoot%\Temp"
call :sanitize_env LOCALAPPDATA "%_JAN_TEMP%\voidsworn-janitor-localappdata"
call :sanitize_env PSModuleAnalysisCachePath "%_JAN_TEMP%\voidsworn-janitor-ModuleAnalysisCache"
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0janitor.ps1" %*
exit /b %ERRORLEVEL%

:sanitize_env
set "_JAN_NAME=%~1"
set "_JAN_FALLBACK=%~2"
call set "_JAN_VAL=%%%_JAN_NAME%%%"
if "%_JAN_VAL%"=="" goto :use_fallback
if not "%_JAN_VAL:~1,2%"==":\" if not "%_JAN_VAL:~1,2%"==":/" if not "%_JAN_VAL:~0,2%"=="\\" goto :use_fallback
for %%I in ("%_JAN_VAL%") do set "_JAN_ABS=%%~fI"
if /i "%_JAN_ABS%"=="%_JAN_SABS%" goto :use_fallback
call set "_JAN_REST=%%_JAN_ABS:%_JAN_SABS%\=%%"
if /i not "%_JAN_REST%"=="%_JAN_ABS%" goto :use_fallback
if exist "%_JAN_REPO_DIR%\.git" (
  if /i "%_JAN_ABS%"=="%_JAN_REPO_DIR%" goto :use_fallback
  call set "_JAN_REST=%%_JAN_ABS:%_JAN_REPO_DIR%\=%%"
  if /i not "%_JAN_REST%"=="%_JAN_ABS%" goto :use_fallback
)
exit /b 0
:use_fallback
set "%_JAN_NAME%=%_JAN_FALLBACK%"
exit /b 0
