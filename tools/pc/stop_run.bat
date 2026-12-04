@echo off
setlocal DisableDelayedExpansion
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop_run.ps1" "%~1" "%~2"
exit /b %ERRORLEVEL%
