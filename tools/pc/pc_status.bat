@echo off
rem Issue 3230: write pc_status.json and push it to branch pc-status on voidsworn-relay-2 for the hourly sweep.
rem Reads only; deletes nothing. pc_status_task.bat runs this every 10 minutes from tools_live.
setlocal
set "PC_STATUS_NODE=node.exe"
if exist "%USERPROFILE%\Downloads\voidsworn_test\node\node.exe" set "PC_STATUS_NODE=%USERPROFILE%\Downloads\voidsworn_test\node\node.exe"
"%PC_STATUS_NODE%" "%~dp0pc_status.js" --push %*
exit /b %ERRORLEVEL%
