@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged 1 4
rem Refs #2894. Capture only. Never bakes or installs a hull.
rem Usage: join_proof.bat fixed_run pre_fix_controls [shots_folder] [separate_G0_run] [chorus_run3]
rem Chorus pair: join_proof.bat fixed_run run4 [shots_folder] --pair-run4
if "%~2"=="" (
    echo Usage: join_proof.bat fixed_run pre_fix_controls [shots_folder] [separate_G0_run] [chorus_run3]
    exit /b 2
)
set "PC_GPU_ISSUE=2894"
set "LV_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "LV_PY=%LV_ROOT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "LV_SHOTS=%~3"
if /i "%~4"=="--pair-run4" goto chorus_pair
if not "%~5"=="" goto chorus
if not defined LV_SHOTS set "LV_SHOTS=%LV_ROOT%\board_b\issue-2894\shots"
if "%~4"=="" goto single_control
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --glass-before "%~4" --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
:single_control
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
:chorus
if not "%~4"=="" (
    echo Leave separate_G0_run empty for the Chorus comparison.
    exit /b 2
)
if not defined LV_SHOTS set "LV_SHOTS=%LV_ROOT%\board_d\issue-2894\shots"
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --middle "%~5" --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
:chorus_pair
if not "%~5"=="" exit /b 2
if not defined LV_SHOTS set "LV_SHOTS=%LV_ROOT%\board_d\issue-2894\shots"
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --pair-run4 --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
