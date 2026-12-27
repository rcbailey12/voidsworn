@echo off
rem Issue 4841 (R603): plays the newest work in progress build with its own saves, in Downloads\voidsworn_test\wip_profile.
rem The first start copies the real saves there. This file only ever reads the real ones.
setlocal EnableExtensions DisableDelayedExpansion
set "WIP=%USERPROFILE%\Downloads\voidsworn_test\wip_profile"
set "SAVES=%WIP%\Godot\app_userdata\Voidsworn_WIP"
set "REAL=%APPDATA%\Godot\app_userdata\Voidsworn"
set "GAME=%~dp0"
if not exist "%GAME%Voidsworn.exe" set "GAME=%USERPROFILE%\Downloads\voidsworn_test\build\latest-playable\"
if not exist "%GAME%Voidsworn.exe" (echo There is no work in progress build yet. & pause & exit /b 1)
if exist "%SAVES%\" goto play
if not exist "%REAL%\" goto play
echo Copying your saves for this build. This happens once and can take a few minutes.
rem The copy gets its real name only when it is whole, so a stopped one is never played. /MIR drops what a stopped one left.
robocopy "%REAL%" "%SAVES%.copying" /MIR /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP >nul
if errorlevel 8 (echo Your saves could not be copied. Your real saves are unchanged. & pause & exit /b 1)
ren "%SAVES%.copying" Voidsworn_WIP
if errorlevel 1 (echo The copied saves could not be put in place. Your real saves are unchanged. & pause & exit /b 1)
:play
set "APPDATA=%WIP%"
set "LOCALAPPDATA=%WIP%"
pushd "%GAME%" || exit /b 1
"%GAME%Voidsworn.exe" %*
exit /b %ERRORLEVEL%
