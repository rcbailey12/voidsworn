@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0..\..\..\.." || exit /b 1
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "BLENDER=%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe"
if not defined PILOT_SHIP_ROOT set "PILOT_SHIP_ROOT=%ROOT%\build\godot\assets\ships"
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
set "RENDER_MODE=shared"
set "PC_GPU_WEIGHT=2"
if /i "%~1"=="--smoke" (
    set "CPU=--cpu"
    set "RENDER_MODE=none"
) else if not "%~1"=="" (
    echo Usage: bake_pilots.bat [--smoke [new scratch folder]]
    exit /b 2
)
if exist "%BAKE%" (
    echo Use a new scratch folder: "%BAKE%"
    exit /b 1
)
set "TMO_STEP_OUT=%BAKE%"
set "PYTHONDONTWRITEBYTECODE=1"
set "OMP_NUM_THREADS=4"
echo Pilot bake scratch: "%BAKE%"
set "TMO_STEP=pilot Mantaflow sim (CPU-only)"
set "PC_GPU_MODE=none"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/pilot/bake_pilots.py -- "%BAKE%" %CPU% --ship-root "%PILOT_SHIP_ROOT%" --phase sim
if errorlevel 1 exit /b %ERRORLEVEL%
set "TMO_STEP=pilot Cycles render"
set "PC_GPU_MODE=%RENDER_MODE%"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/pilot/bake_pilots.py -- "%BAKE%" %CPU% --ship-root "%PILOT_SHIP_ROOT%" --phase render
if errorlevel 1 exit /b %ERRORLEVEL%
"%PILOT_PYTHON%" -B tools/blender/vfx/pilot/pack_pilots.py "%BAKE%"
if errorlevel 1 exit /b %ERRORLEVEL%
echo Verified packs and review pictures: "%BAKE%\verified"
exit /b 0
