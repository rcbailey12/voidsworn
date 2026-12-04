@echo off
rem The old issue 975 installer is retired. Keep the recipe entry scratch-only.
call "%~dp0neutral_pilot.bat" check %*
exit /b %errorlevel%
