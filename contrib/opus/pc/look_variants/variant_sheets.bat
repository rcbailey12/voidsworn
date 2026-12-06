@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged 1 4
rem Refs #2878, #2956. Usage: variant_sheets.bat [private_run_folder] [shots_folder] [game_pin]
set "LV_PY=%USERPROFILE%\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
if "%~1"=="" goto prompt
"%LV_PY%" -B "%~dp0pilot.py" sheets "%~1" --shots "%~2" --game-pin "%~3"
exit /b %ERRORLEVEL%
:prompt
"%LV_PY%" -B "%~dp0pilot.py" sheets --shots "%~2" --game-pin "%~3"
exit /b %ERRORLEVEL%
