@echo off
rem Publish only after Ryan's R547 approval. Run from an otherwise idle PC queue.
rem Issue 4009: -SyncManifestOnly repairs only the Station rows of gen\manifest.json for the Station already installed.
setlocal EnableExtensions DisableDelayedExpansion
if "%~1"=="" goto usage
if not defined GH_CONFIG_DIR if defined APPDATA set "GH_CONFIG_DIR=%APPDATA%\GitHub CLI"
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dpn0.ps1" %*
exit /b %ERRORLEVEL%
:usage
echo Usage: publish_station.bat "RUN_FOLDER" -Pin MAIN_COMMIT [-ApprovalComment ID] [-ApprovalIssue 3245]
echo    or: publish_station.bat -SyncManifestOnly [-BuildRoot GAME_FOLDER] [-OutDir OUTPUT_FOLDER]
exit /b 2
