@echo off
node "%~dp0..\tools\ci\pre_push_lint.js" %*
exit /b %errorlevel%
