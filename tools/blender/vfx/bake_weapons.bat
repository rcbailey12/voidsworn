@echo off
setlocal
cd /d "%~dp0..\..\.."
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "BAKE=%TEMP%\voidsworn-weapons-%RANDOM%-%RANDOM%"
if not "%~1"=="" set "BAKE=%~f1"
if exist "%BAKE%" (
  echo Use a new scratch folder: "%BAKE%"
  exit /b 1
)
set "DEST=%BAKE%\atlases"
if not "%~2"=="" set "DEST=%~f2"
echo Packing to "%DEST%"
set "PYTHONDONTWRITEBYTECODE=1"
set "TMO_STEP_OUT=%BAKE%"
set "TMO_STEP=weapons Mantaflow sim (CPU-only)"
set "PC_GPU_MODE=none"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_weapons.py -- "%BAKE%" --phase sim
if not "%ERRORLEVEL%"=="0" exit /b 1
set "TMO_STEP=weapons Cycles render"
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"
echo %TMO_STEP% PC_GPU_MODE=%PC_GPU_MODE%
call tools\pc\tmo.bat 1800 "%ROOT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_weapons.py -- "%BAKE%" --phase render
if not "%ERRORLEVEL%"=="0" exit /b 1
"%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe" tools/blender/vfx/pack_weapons.py "%BAKE%" "%DEST%" muzzle,impact --size 2048
exit /b %ERRORLEVEL%
