@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0..\..\..\.." || exit /b 1
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
if not defined PILOT_PYTHON if exist "%ROOT%\python_path.txt" set /p PILOT_PYTHON=<"%ROOT%\python_path.txt"
if not defined PILOT_PYTHON set "PILOT_PYTHON=%USERPROFILE%\Downloads\ComfyUI_windows_portable\python_embeded\python.exe"
set "BAKE=%TEMP%\voidsworn-pilots-full-%RANDOM%-%RANDOM%"
call tools\blender\vfx\pilot\bake_pilots.bat "" "%BAKE%"
if errorlevel 1 exit /b %ERRORLEVEL%
"%PILOT_PYTHON%" -B tools/blender/vfx/pilot/publish_pilots.py "%BAKE%\verified\full_r2"
if errorlevel 1 exit /b %ERRORLEVEL%
echo Full pilot atlases published. Review sheets and provenance: "%BAKE%\verified\review"
