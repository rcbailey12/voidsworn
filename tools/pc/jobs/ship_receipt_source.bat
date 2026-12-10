@echo off
rem Get receipt inputs at the build commit without touching the released slot or an old job checkout.
setlocal EnableExtensions
set "MIRROR=%USERPROFILE%\Downloads\voidsworn_test\repo-mirror.git"
if "%~3"=="" exit /b 2
mkdir "%~3" || exit /b 1
git --git-dir="%MIRROR%" archive --format=tar --output="%~3\source.tar" "%~1" -- "%~2" tools/blender tools/recipe godot/rules/data/tables.json godot/fx/faction_looks.json
if errorlevel 1 exit /b 1
tar.exe -xf "%~3\source.tar" -C "%~3"
if errorlevel 1 exit /b 1
if not exist "%~3\%~2" exit /b 1
exit /b 0
