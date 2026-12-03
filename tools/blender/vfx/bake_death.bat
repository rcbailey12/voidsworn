@echo off
setlocal
cd /d "%~dp0..\..\.."
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "BAKE=%TEMP%\voidsworn-death-%RANDOM%-%RANDOM%"
if not "%~1"=="" set "BAKE=%~f1"
if exist "%BAKE%" (
  echo Use a new scratch folder: "%BAKE%"
  exit /b 1
)
set "PYTHONDONTWRITEBYTECODE=1"
set "TMO_STEP_OUT=%BAKE%"
set "TMO_STEP=death Mantaflow sim (CPU-only)"
set "PC_GPU_MODE=none"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_death.py -- "%BAKE%" --phase sim
if errorlevel 1 exit /b 1
set "TMO_STEP=death Cycles render"
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_death.py -- "%BAKE%" --phase render
if errorlevel 1 exit /b 1
"%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe" tools/blender/vfx/pack_death.py "%BAKE%" godot/fx/atlases/death
exit /b %ERRORLEVEL%
