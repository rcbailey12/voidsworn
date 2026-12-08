@echo off
setlocal DisableDelayedExpansion
if not "%~3"=="" (
  >&2 echo Usage: stop_run.bat ^<issue^> ^<run^> ^| stop_run.bat -GpuJob ^<queue-name^>
  exit /b 2
)
if /i "%~1"=="-GpuJob" goto gpu_job
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop_run.ps1" "%~1" "%~2"
exit /b %ERRORLEVEL%
:gpu_job
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop_run.ps1" -GpuJob "%~2"
exit /b %ERRORLEVEL%
