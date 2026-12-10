@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM Voidsworn lane B watcher: CPU-only jobs (downloads, parity, bot runs, sims). Runs queue_b\*.bat from build_b\.
REM Queue: drop any NAME.bat into queue_b\ ; jobs run one at a time, oldest first, from build_b\ ;
REM output and status go to queue_b\logs. Known timeouts retry twice; exit 0 files as done, other exits as failed.
set "WATCH_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
rem tools_live calls this entry inside the registered root watcher.
if /i "%~1"=="--watch-cycle" if defined WATCH_CYCLE goto watch_cycle
if /i "%~dp0"=="%WATCH_ROOT%\" goto root_watcher
echo Start the PC root copy at "%WATCH_ROOT%\watcher_b.bat".
exit /b 1
:root_watcher
cd /d "%WATCH_ROOT%\"
title VS job queue B
if not exist queue_b mkdir queue_b
if not exist queue_b\done mkdir queue_b\done
if not exist queue_b\failed mkdir queue_b\failed
if not exist queue_b\logs mkdir queue_b\logs
if not exist queue_b\running mkdir queue_b\running
call :queue_helper
set "WATCH_LOCK_HELPER="
for %%H in ("%RC_HELPER%" "%WATCH_ROOT%\runner_common.ps1" "%WATCH_ROOT%\build_b\tools\pc\runner_common.ps1") do if not defined WATCH_LOCK_HELPER (
  findstr /l /c:"function Set-WatcherOwner(" "%%~fH" >nul 2>&1 && set "WATCH_LOCK_HELPER=%%~fH"
)
if not defined WATCH_LOCK_HELPER exit /b 1
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-lock "%WATCH_ROOT%\queue_b"
if errorlevel 1 (echo WARNING: could not lock queue_b\watcher.lock. Another watcher may be running.& exit /b 1)
call :run_watch
set "WATCH_EXIT=%ERRORLEVEL%"
if not exist "%WATCH_LOCK_HELPER%" call :queue_helper
if not exist "%WATCH_LOCK_HELPER%" set "WATCH_LOCK_HELPER=%RC_HELPER%"
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-unlock "%WATCH_ROOT%\queue_b"
exit /b %WATCH_EXIT%
:run_watch
set "WATCH_ENTERED=1"
call :restart_cycle
exit /b %ERRORLEVEL%
:restart_cycle
call :pick_watcher
set "WATCH_IMPLEMENTATION=%WATCH_NEXT%"
set "WATCH_CYCLE=1"
if defined WATCH_IMPLEMENTATION (call "%WATCH_IMPLEMENTATION%" --watch-cycle) else call :watch_cycle
if "%ERRORLEVEL%"=="42" goto restart_cycle
exit /b %ERRORLEVEL%
:pick_watcher
set "WATCH_NEXT="
set "WATCH_POINTER="
if exist "tools_live\current.txt" set /p WATCH_POINTER=<"tools_live\current.txt"
2>nul set WATCH_POINTER| findstr /r /x /c:"WATCH_POINTER=[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]" >nul || exit /b 0
set "WATCH_CANDIDATE=%WATCH_ROOT%\tools_live\%WATCH_POINTER%\pc\watcher_b.bat"
findstr /l /c:":watch_cycle" "%WATCH_CANDIDATE%" >nul 2>&1 && set "WATCH_NEXT=%WATCH_CANDIDATE%"
exit /b 0
:cycle_status
if exist "stop.request" exit /b 43
call :queue_helper
set "ROOT_STATUS_HELPER="
for %%H in ("%RC_HELPER%" "%WATCH_LOCK_HELPER%" "%WATCH_ROOT%\runner_common.ps1" "%WATCH_ROOT%\build_b\tools\pc\runner_common.ps1") do if not defined ROOT_STATUS_HELPER (
  findstr /l /c:"function Test-RootWatcher(" "%%~fH" >nul 2>&1 && set "ROOT_STATUS_HELPER=%%~fH"
)
if not defined ROOT_STATUS_HELPER exit /b 44
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%ROOT_STATUS_HELPER%" watcher-root-active "%WATCH_ROOT%\queue" >nul 2>&1
if errorlevel 3 (
  >> "queue_b\logs\watcher.log" echo [%date% %time%] Queue B stopped: the root watcher lock is gone.
  exit /b 43
)
if errorlevel 1 exit /b 44
call :pick_watcher
if /i not "%WATCH_IMPLEMENTATION%"=="%WATCH_NEXT%" (
  >> "queue_b\logs\watcher.log" echo [%date% %time%] Watcher reloading the current tools copy.
  exit /b 42
)
exit /b 0
:watch_cycle
setlocal
set "QUEUE_RECOVER=1"
set "RECOVER_TRIES=0"
set "TOOLS_BLOCKED_TRIES=0"
echo Watching %cd% for run.request and queue_b\*.bat ... (close this window to stop)
:loop
cd /d "%WATCH_ROOT%\"
call :cycle_status
if errorlevel 44 goto idle
if errorlevel 43 exit /b 0
if errorlevel 42 exit /b 42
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-start "%WATCH_ROOT%\queue_b" "%J%"
if errorlevel 1 goto claim_failed
echo [%date% %time%] queue: %J% started
echo [%date% %time%] started >> "queue_b\logs\%J%.log"
set "JX=1"
pushd build_b || goto file_result
"%ComSpec%" /d /c call "%WATCH_ROOT%\queue_b\running\%J%" >> "%WATCH_ROOT%\queue_b\logs\%J%.log" 2>&1
set "JX=%ERRORLEVEL%"
popd
:file_result
cd /d "%WATCH_ROOT%\"
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-finish "%WATCH_ROOT%\queue_b" "%J%" "%JX%"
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-recover "%WATCH_ROOT%\queue_b"
exit /b %ERRORLEVEL%
:queue_helper
set "RC_HELPER=%WATCH_ROOT%\build_b\tools\pc\runner_common.ps1"
if exist "%WATCH_ROOT%\runner_common.ps1" set "RC_HELPER=%WATCH_ROOT%\runner_common.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
rem The main watcher refreshes tools_live before launching B if either queue has interrupted work.
if defined TLV (
  findstr /l /c:"function Start-QueueJob(" "tools_live\%TLV%\pc\runner_common.ps1" >nul 2>&1
  if not errorlevel 1 set "RC_HELPER=%WATCH_ROOT%\tools_live\%TLV%\pc\runner_common.ps1"
)
exit /b 0
