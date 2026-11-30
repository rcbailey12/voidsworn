@echo off
rem Set up Codex lanes G to J from these tools, keeping every existing file.
setlocal
set "PATH=C:\Program Files\nodejs;C:\Program Files\Git\cmd;%PATH%"
if exist "%USERPROFILE%\Downloads\voidsworn_test\node\node.exe" set "PATH=%USERPROFILE%\Downloads\voidsworn_test\node;%PATH%"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0lane_setup_g_to_j.ps1"
set "SETUP_CODE=%ERRORLEVEL%"
if /i not "%~1"=="nopause" pause
exit /b %SETUP_CODE%
