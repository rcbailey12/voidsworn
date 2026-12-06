@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem PC_GPU_QUEUE=staged 1 4
rem Refs #2878. Stage 5 and checked preview exports only. No stage 7 install.
rem Usage: bake_variants.bat [finalists^|full^|armour^|chorus^|glasswright] [shots_folder]
set "LV_PY=%USERPROFILE%\Downloads\voidsworn_test\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "LV_MODE=%~1"
if not defined LV_MODE set "LV_MODE=finalists"
if /i "%LV_MODE%"=="glasswright" set "PC_GPU_ISSUE=2914"
"%LV_PY%" -B "%~dp0pilot.py" bake "%LV_MODE%" --shots "%~2"
exit /b %ERRORLEVEL%
