@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged 1 4
rem Refs #2894. Capture only. Never bakes or installs a hull.
rem Usage: join_proof.bat fixed_run pre_fix_controls [shots_folder] [separate_G0_run] [chorus_run3]
rem Chorus pair: join_proof.bat fixed_run run4 [shots_folder] --pair-run4
rem Issue 3018 pair: join_proof.bat fixed_run main_C1A3b_run [shots_folder] --pair-main
rem        join_proof.bat glasswright revised_G3s_run pinned_2894_G3s_run shots_folder [game_pin]
if /i "%~1"=="glasswright" goto glasswright
if "%~2"=="" (
    echo Usage: join_proof.bat fixed_run pre_fix_controls [shots_folder] [separate_G0_run] [chorus_run3]
    exit /b 2
)
set "PC_GPU_ISSUE=2894"
set "LV_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "LV_PY=%LV_ROOT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "LV_SHOTS=%~3"
if /i "%~4"=="--pair-run4" goto chorus_pair
if /i "%~4"=="--pair-main" goto chorus_pair_main
if not "%~5"=="" goto chorus
if not defined LV_SHOTS set "LV_SHOTS=%LV_ROOT%\board_b\issue-2894\shots"
if "%~4"=="" goto single_control
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --glass-before "%~4" --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
:glasswright
if "%~4"=="" (
    echo Usage: join_proof.bat glasswright revised_G3s_run pinned_2894_G3s_run shots_folder
    exit /b 2
)
set "PC_GPU_ISSUE=2914"
set "LV_PY=%USERPROFILE%\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
"%LV_PY%" -B "%~dp0pilot.py" glasswright-proof "%~2" --before "%~3" --shots "%~4" --game-pin "%~5"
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
:chorus_pair_main
if not "%~5"=="" exit /b 2
set "PC_GPU_ISSUE=3018"
if not defined LV_SHOTS set "LV_SHOTS=%LV_ROOT%\board_d\issue-3018\shots"
"%LV_PY%" -B "%~dp0pilot.py" proof "%~1" --before "%~2" --pair-main --shots "%LV_SHOTS%"
exit /b %ERRORLEVEL%
