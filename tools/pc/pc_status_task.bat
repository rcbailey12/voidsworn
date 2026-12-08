@echo off
rem Issue 3230: double-click once from the installed tools to run pc_status.bat every 10 minutes.
rem Installs one scheduled task, "Voidsworn PC Status"; it deletes nothing (R417). Add "dry" to preview only.
setlocal
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0pc_status_task.ps1" %*
set "PC_STATUS_TASK_EXIT=%ERRORLEVEL%"
if "%~1"=="" pause
exit /b %PC_STATUS_TASK_EXIT%
