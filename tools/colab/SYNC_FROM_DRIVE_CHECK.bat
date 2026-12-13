@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "PY=%LOCALAPPDATA%\Programs\Python\Python312\python.exe"
if not exist "%PY%" (
    echo Python 3.12 was not found in the usual folder.
    pause
    exit /b 1
)
rem Optional arguments: --strict --pin FULL_SHA --faction all
"%PY%" -I -B "%~dp0colab_bake_runner.py" --verify %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" echo Check failed. Stop here and share the message above.
pause
exit /b %RESULT%
