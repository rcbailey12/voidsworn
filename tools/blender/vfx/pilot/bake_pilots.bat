@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0..\..\..\.." || exit /b 1
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "BLENDER=%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not defined PILOT_PYTHON if exist "%ROOT%\python_path.txt" set /p PILOT_PYTHON=<"%ROOT%\python_path.txt"
if not defined PILOT_PYTHON set "PILOT_PYTHON=%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe"
if not exist "%BLENDER%" (
    echo Blender not found: "%BLENDER%"
    exit /b 1
)
"%PILOT_PYTHON%" -B -c "import numpy, PIL" || exit /b 1
set "BAKE=%TEMP%\voidsworn-pilots-%RANDOM%-%RANDOM%"
if not "%~2"=="" set "BAKE=%~f2"
set "CPU="
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"
set "SHOTS=%BAKE%\review"
if /i "%~1"=="--smoke" (
    set "CPU=--cpu"
    set "PC_GPU_MODE=none"
    set "SHOTS=docs\shots\issue-2533-codex"
) else if not "%~1"=="" (
    echo Usage: bake_pilots.bat [--smoke [new scratch folder]]
    exit /b 2
)
if exist "%BAKE%" (
    echo Use a new scratch folder: "%BAKE%"
    exit /b 1
)
set "TMO_STEP=2533-pilot-cycles"
set "TMO_STEP_OUT=%BAKE%"
set "PYTHONDONTWRITEBYTECODE=1"
echo Pilot bake scratch: "%BAKE%"
call tools\pc\tmo.bat 1800 "%BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/pilot/bake_pilots.py -- "%BAKE%" %CPU%
if errorlevel 1 exit /b %ERRORLEVEL%
"%PILOT_PYTHON%" -B tools/blender/vfx/pilot/pack_pilots.py "%BAKE%" "godot/fx/atlases/pilot" "%SHOTS%"
if errorlevel 1 exit /b %ERRORLEVEL%
echo Review pictures: "%SHOTS%"
exit /b 0
