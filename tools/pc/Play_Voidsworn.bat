@echo off
rem The normal way to start the game: full graphics (Forward+). Keep this file beside Voidsworn.exe and Voidsworn.pck.
rem Play_Voidsworn_Safe.bat is the low graphics fallback only for a PC where this one crashes (Ryan played it by mistake, Nov 30).
setlocal EnableExtensions DisableDelayedExpansion
pushd "%~dp0" || exit /b 1
"%~dp0Voidsworn.exe" %*
set "PLAY_RC=%ERRORLEVEL%"
popd
exit /b %PLAY_RC%
