@echo off
rem Issue 426: the production B core, three seeds, native staging-table cells. Nothing is deleted.
setlocal
cd /d "%~dp0..\..\.."
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
rem Optional arguments are a fresh scratch folder and a packed atlas destination.
set "OUT=%TEMP%\voidsworn-rebake-%RANDOM%-%RANDOM%"
if not "%~1"=="" set "OUT=%~f1"
mkdir "%OUT%" || exit /b 1
set "DEST=%OUT%\atlases"
if not "%~2"=="" set "DEST=%~f2"
echo Packing to "%DEST%"
"%VT%\blender\blender-4.5.14-windows-x64\blender.exe" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/bake_route_b.py -- "%OUT%" --resolution 128 --tile 768 --seeds 3
if not "%ERRORLEVEL%"=="0" exit /b 1
if not exist "%OUT%\bake.json" exit /b 1
"%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe" tools/blender/vfx/pack_routes.py "%OUT%" "%DEST%" --route b --production
exit /b %ERRORLEVEL%
