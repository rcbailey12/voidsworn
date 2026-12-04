@echo off
setlocal
cd /d "%~dp0..\..\..\.."
set "CHORUS_PC=%USERPROFILE%\Downloads\voidsworn_test"
set "CHORUS_BAKE=%TEMP%\voidsworn-chorus-%RANDOM%-%RANDOM%"
if exist "%CHORUS_BAKE%" exit /b 1
set "PYTHONDONTWRITEBYTECODE=1"
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"
set "TMO_STEP=CH-DEATH-C Chorus OptiX atlas bake"
set "TMO_STEP_OUT=%CHORUS_BAKE%"
call tools\pc\tmo.bat 3600 "%CHORUS_PC%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/chorus/bake_chorus.py -- "%CHORUS_BAKE%" godot/fx/atlases/death/chorus
exit /b %ERRORLEVEL%
