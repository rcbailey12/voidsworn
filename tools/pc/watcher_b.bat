@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM Voidsworn lane B watcher: CPU-only jobs (downloads, parity, bot runs, sims). Runs queue_b\*.bat from build_b\.
REM Queue: drop any NAME.bat into queue_b\ ; jobs run one at a time, oldest first, from build_b\ ;
REM output and status go to queue_b\logs. Known timeouts retry twice; exit 0 files as done, other exits as failed.
set "WATCH_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
if /i "%~dp0"=="%WATCH_ROOT%\" goto root_watcher
echo Start the PC root copy at "%WATCH_ROOT%\watcher_b.bat".
exit /b 1
:root_watcher
cd /d "%~dp0"
title VS job queue B
if not exist queue_b mkdir queue_b
if not exist queue_b\done mkdir queue_b\done
if not exist queue_b\failed mkdir queue_b\failed
if not exist queue_b\logs mkdir queue_b\logs
if not exist queue_b\running mkdir queue_b\running
call :queue_helper
set "WATCH_LOCK_HELPER="
for %%H in ("%RC_HELPER%" "%~dp0runner_common.ps1" "%~dp0build_b\tools\pc\runner_common.ps1") do if not defined WATCH_LOCK_HELPER (
  findstr /l /c:"function Set-WatcherOwner(" "%%~fH" >nul 2>&1 && set "WATCH_LOCK_HELPER=%%~fH"
)
if not defined WATCH_LOCK_HELPER goto legacy_watch_lock
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-lock "%~dp0queue_b"
if errorlevel 1 (echo WARNING: could not lock queue_b\watcher.lock. Another watcher may be running.& exit /b 1)
call :watch
set "WATCH_EXIT=%ERRORLEVEL%"
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-unlock "%~dp0queue_b"
exit /b %WATCH_EXIT%
:legacy_watch_lock
rem Bootstrap only, before a refresh has installed the registration helper.
set "WATCH_ENTERED="
(call :legacy_watch) 9>"%~dp0queue_b\watcher.lock"
if not defined WATCH_ENTERED echo WARNING: could not lock queue_b\watcher.lock. Another watcher may be running.
exit /b %ERRORLEVEL%
:legacy_watch
findstr /i /l /c:"pid" "queue_b\watcher.owner.json" >nul 2>&1 && exit /b 1
goto watch
:watch
set "WATCH_ENTERED=1"
set "QUEUE_RECOVER=1"
set "RECOVER_TRIES=0"
set "TOOLS_BLOCKED_TRIES=0"
echo Watching %cd% for run.request and queue_b\*.bat ... (close this window to stop)
:loop
cd /d "%~dp0"
if defined QUEUE_RECOVER (
  call :recover
  if errorlevel 1 goto recover_wait
  set "QUEUE_RECOVER="
)
findstr /b /c:"GPU not cleared: paused by the Board" gpu_go.txt >nul 2>&1 && goto idle
set "J="
for /f "delims=" %%F in ('dir /b /od queue_b\*.bat 2^>nul') do if not defined J if not exist "queue_b\running\%%F" set "J=%%F"
if not defined J goto idle
if not exist "build_b\tools\pc\tmo.bat" (
  echo [%date% %time%] Queue B held: build_b tools are missing. The job stays queued.
  goto tools_wait
)
set "TOOLS_BLOCKED_TRIES=0"
rem Keep an older interrupted job, and never run a file this watcher did not claim.
if exist "queue_b\running\%J%" goto idle
call :queue_helper
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-start "%~dp0queue_b" "%J%"
if errorlevel 1 goto claim_failed
echo [%date% %time%] queue: %J% started
echo [%date% %time%] started >> "queue_b\logs\%J%.log"
set "JX=1"
pushd build_b || goto file_result
"%ComSpec%" /d /c call "%~dp0queue_b\running\%J%" >> "%~dp0queue_b\logs\%J%.log" 2>&1
set "JX=%ERRORLEVEL%"
popd
:file_result
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-finish "%~dp0queue_b" "%J%" "%JX%"
if errorlevel 1 goto claim_failed
:idle
timeout /t 5 /nobreak >nul
goto loop
:claim_failed
echo Queue could not record the claim or verdict for %J%. Restart the watcher after checking the log.
exit /b 14
:tools_wait
set /a TOOLS_BLOCKED_TRIES+=1 >nul
if %TOOLS_BLOCKED_TRIES% LSS 720 goto idle
echo Queue B tools wait expired after 1 hour. Restart the watcher after restoring the tools.
exit /b 14
:recover_wait
set /a RECOVER_TRIES+=1 >nul
if %RECOVER_TRIES% LSS 5760 goto idle
echo Queue B recovery wait expired after 8 hours. Running entries were left in place.
exit /b 14
:recover
if not exist "queue_b\running\*.bat" exit /b 0
call :queue_helper
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-recover "%~dp0queue_b"
exit /b %ERRORLEVEL%
:queue_helper
set "RC_HELPER=%~dp0build_b\tools\pc\runner_common.ps1"
if exist "%~dp0runner_common.ps1" set "RC_HELPER=%~dp0runner_common.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
rem The main watcher refreshes tools_live before launching B if either queue has interrupted work.
if defined TLV (
  findstr /l /c:"function Start-QueueJob(" "tools_live\%TLV%\pc\runner_common.ps1" >nul 2>&1
  if not errorlevel 1 set "RC_HELPER=%~dp0tools_live\%TLV%\pc\runner_common.ps1"
)
exit /b 0
