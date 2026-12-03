@echo off
rem Issue 2770. Check the staged Voidsworn.pck before promotion and again after ship rebakes.
rem Pass or drop a candidate .pck onto this file. With no argument, check the installed Windows export.
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "PACK=%VT%\build\export\Voidsworn.pck"
if not "%~1"=="" set "PACK=%~f1"
set "G="
if exist "%VT%\godot_path.txt" set /p G=<"%VT%\godot_path.txt"
if not defined G goto no_godot
if not exist "%G%" goto no_godot
if not exist "%PACK%" (
  echo FAIL: pack not found at "%PACK%"
  exit /b 1
)

rem Run from an empty project path. Godot can otherwise fill a pack's missing resources from the loose project.
set "CHECK_ID="
for /f %%I in ('powershell -NoProfile -Command "[guid]::NewGuid().ToString()"') do set "CHECK_ID=%%I"
if not defined CHECK_ID exit /b 1
set "CHECK_DIR=%TEMP%\size-law-pack-%CHECK_ID%"
mkdir "%CHECK_DIR%" || exit /b 1
set "LOG=%CHECK_DIR%\size_law_pack.log"
echo Checking "%PACK%"
call "%~dp0..\tmo.bat" 300 "%G%" --headless --path "%CHECK_DIR%" --main-pack "%PACK%" --script "%~dp0..\..\..\godot\render\test\size_law_check.gd" -- --require-real-assets > "%LOG%" 2>&1
set "CHECK_RC=%ERRORLEVEL%"
type "%LOG%"
echo Log: "%LOG%"
if not "%CHECK_RC%"=="0" exit /b %CHECK_RC%
powershell -NoProfile -Command "if (Select-String -LiteralPath $env:LOG -CaseSensitive -Pattern '^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR|(?:ERROR:\s*)?Parse Error):' -Quiet) { exit 1 }"
if errorlevel 1 exit /b 1
findstr /x /c:"SIZE_LAW_CHECK PASS: 0 failure(s)" "%LOG%" >nul
if errorlevel 1 (
  echo FAIL: the size-law check did not finish with a passing summary.
  exit /b 1
)
exit /b 0

:no_godot
echo FAIL: set the Godot console executable in "%VT%\godot_path.txt".
exit /b 1
