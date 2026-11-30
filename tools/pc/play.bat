@echo off
rem Keep old shortcuts working with the Godot game.
call "%~dp0play_godot.bat" %*
exit /b %errorlevel%
