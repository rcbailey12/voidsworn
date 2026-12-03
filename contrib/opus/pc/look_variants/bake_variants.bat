@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged 1 4
rem Refs #2878. Stage 5 and checked preview exports only. No stage 7 install.
set "LV_PY=%USERPROFILE%\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
"%LV_PY%" -B "%~dp0pilot.py" bake
exit /b %ERRORLEVEL%
