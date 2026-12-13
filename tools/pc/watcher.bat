@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM Voidsworn test watcher with a job queue: leave this window open.
REM Old way still works: drop run.request (runs build\job.bat through run_smoke.bat).
REM Queue: drop NAME.bat into queue\ ; first admissible in oldest-first order, from build\. Mark GPU batches with
REM rem PC_GPU_QUEUE=shared, solo or staged (optional RAM and VRAM GiB). Only watchdog steps book GPU time.
REM Unmarked batches are refused and logged without blocking the scan.
REM output and status go to queue\logs. Known timeouts retry twice; exit 0 files as done, other exits as failed.
set "WATCH_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
rem tools_live calls this entry inside the registered root watcher.
if /i "%~1"=="--watch-cycle" if defined WATCH_CYCLE goto watch_cycle
if /i "%~dp0"=="%WATCH_ROOT%\" goto root_watcher
echo Start the PC root copy at "%WATCH_ROOT%\watcher.bat".
exit /b 1
:root_watcher
cd /d "%WATCH_ROOT%\"
title VS job queue
if not exist queue mkdir queue
if not exist queue\done mkdir queue\done
if not exist queue\failed mkdir queue\failed
if not exist queue\logs mkdir queue\logs
if not exist queue\running mkdir queue\running
call :read_live_version
call :queue_helper
set "WATCH_LOCK_HELPER="
for %%H in ("%RC_HELPER%" "%WATCH_ROOT%\runner_common.ps1" "%WATCH_ROOT%\build\tools\pc\runner_common.ps1") do if not defined WATCH_LOCK_HELPER (
  findstr /l /c:"function Set-WatcherOwner(" "%%~fH" >nul 2>&1 && set "WATCH_LOCK_HELPER=%%~fH"
)
if not defined WATCH_LOCK_HELPER goto legacy_watch_lock
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-lock "%WATCH_ROOT%\queue"
if errorlevel 1 (echo WARNING: could not lock queue\watcher.lock. Another watcher may be running.& exit /b 1)
call :run_watch
set "WATCH_EXIT=%ERRORLEVEL%"
if not exist "%WATCH_LOCK_HELPER%" call :read_live_version
if not exist "%WATCH_LOCK_HELPER%" call :queue_helper
if not exist "%WATCH_LOCK_HELPER%" set "WATCH_LOCK_HELPER=%RC_HELPER%"
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCH_LOCK_HELPER%" watcher-unlock "%WATCH_ROOT%\queue"
exit /b %WATCH_EXIT%
:legacy_watch_lock
rem Bootstrap only, before a refresh has installed the registration helper.
set "WATCH_ENTERED="
(call :legacy_watch) 9>"%WATCH_ROOT%\queue\watcher.lock"
if not defined WATCH_ENTERED echo WARNING: could not lock queue\watcher.lock. Another watcher may be running.
exit /b %ERRORLEVEL%
:legacy_watch
findstr /i /l /c:"pid" "queue\watcher.owner.json" >nul 2>&1 && exit /b 1
goto run_watch
:run_watch
set "WATCH_ENTERED=1"
rem On a mixed-version restart, refresh the common helper before either watcher tries startup recovery.
if exist "queue\running\*.bat" (call :recovery_tools) else if exist "queue_b\running\*.bat" call :recovery_tools
rem Lane B still serves queue_b from build_b. Startup opens only this watcher, so it must start its CPU sibling.
rem ShellExecute keeps Queue B independent. Each watcher registers only its own queue.
if exist watcher_b.bat powershell -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; Start-Process -FilePath $env:ComSpec -ArgumentList ('/c '+[char]34+[char]34+$env:WATCH_ROOT+'\watcher_b.bat'+[char]34+[char]34) -WorkingDirectory $env:WATCH_ROOT -WindowStyle Minimized"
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
set "WATCH_CANDIDATE=%WATCH_ROOT%\tools_live\%WATCH_POINTER%\pc\watcher.bat"
findstr /l /c:":watch_cycle" "%WATCH_CANDIDATE%" >nul 2>&1 && set "WATCH_NEXT=%WATCH_CANDIDATE%"
exit /b 0
:cycle_status
if exist "stop.request" exit /b 43
call :pick_watcher
if /i not "%WATCH_IMPLEMENTATION%"=="%WATCH_NEXT%" (
  >> "queue\logs\watcher.log" echo [%date% %time%] Watcher reloading the current tools copy.
  exit /b 42
)
exit /b 0
:watch_cycle
setlocal
schtasks /query /tn "Voidsworn Janitor" >nul 2>&1 || echo WARNING: Voidsworn Janitor task missing or unreadable. Run janitor_task.bat from the current tools_live pc folder.
set "OX_MINUTE="
set "LP_MINUTE="
set "JANITOR_MINUTE="
set "TOOLS_BLOCKED_JOB="
set "GPU_BATCH="
set "TOOLS_READY_JOB="
set "TOOLS_BLOCKED_TRIES=0"
set "QUEUE_RECOVER=1"
set "RECOVER_TRIES=0"
echo Watching %cd% for run.request and queue\*.bat ... (close this window to stop)
:loop
cd /d "%WATCH_ROOT%\"
call :cycle_status
if errorlevel 44 goto idle_wait
if errorlevel 43 exit /b 0
if errorlevel 42 exit /b 42
if not "%JANITOR_MINUTE%"=="%time:~0,5%" call :disk_janitor
if not "%LP_MINUTE%"=="%time:~0,4%" call :lane_processes
if defined QUEUE_RECOVER (
  call :recover
  if errorlevel 4 goto recover_wait
  if errorlevel 3 (
    rem Leave recovery on to reap any survivor that loses its worker.
    set "GPU_BATCH=1"
  ) else (
    if errorlevel 1 goto recover_wait
    set "QUEUE_RECOVER="
  )
)
findstr /b /c:"GPU not cleared: paused by the Board" gpu_go.txt >nul 2>&1 && goto idle_wait
set "J="
if defined GPU_BATCH if not exist "queue\running\*.bat" (
  set "GPU_BATCH="
  set "TOOLS_READY_JOB="
)
if not defined GPU_BATCH if exist run.request (
  if not exist "build\tools\pc\tmo.bat" (
    call :refresh_tools
    if errorlevel 1 goto tools_blocked
  )
  del run.request
  echo [%time%] Smoke run started
  call run_smoke.bat
  echo [%time%] Smoke run finished
)
cd /d "%WATCH_ROOT%\"
set "J="
for /f "delims=" %%F in ('dir /b /od queue\*.bat 2^>nul') do if not defined J set "J=%%F"
if not defined J goto idle
call :read_live_version
if /i "%TOOLS_READY_JOB%"=="%J%" if /i "%PC_PREPARED_TOOLS_VERSION%"=="%TLV%" goto dispatch
call :refresh_tools
if errorlevel 1 goto tools_blocked
call :gpu_queue_helper
if errorlevel 1 goto tools_blocked
set "TOOLS_BLOCKED_JOB="
set "TOOLS_READY_JOB=%J%"
set "TOOLS_BLOCKED_TRIES=0"
cd /d "%WATCH_ROOT%\"
:dispatch
call :cycle_status
if errorlevel 44 goto idle_wait
if errorlevel 43 exit /b 0
if errorlevel 42 exit /b 42
findstr /b /c:"GPU not cleared: paused by the Board" gpu_go.txt >nul 2>&1 && goto idle_wait
set "GPU_JS=%WATCH_ROOT%\build\tools\pc\gpu_queue.js"
if defined PC_PREPARED_TOOLS_VERSION set "GPU_JS=%WATCH_ROOT%\tools_live\%PC_PREPARED_TOOLS_VERSION%\pc\gpu_queue.js"
set "GPU_NODE=node.exe"
if exist "%WATCH_ROOT%\node\node.exe" set "GPU_NODE=%WATCH_ROOT%\node\node.exe"
if not exist "%GPU_JS%" goto tools_blocked
rem ShellExecute starts the scanner without inheriting this cmd's queue lock.
rem A hold leaves a batch where it is. The scanner tries the next one, then waits only for the first launch decision.
type nul >"queue\dispatch-result.txt"
powershell -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $q=[char]34; $argsLine=$q+$env:GPU_JS+$q+' scan '+$q+$env:WATCH_ROOT+$q; $p=Start-Process -FilePath $env:GPU_NODE -ArgumentList $argsLine -WindowStyle Hidden -PassThru; $p.WaitForExit()"
if errorlevel 1 goto idle_wait
findstr /b /c:"queue: " "queue\dispatch-result.txt" || goto idle_wait
set "GPU_BATCH=1"
set "TOOLS_READY_JOB="
goto loop
:refresh_tools
rem Prepare only the immutable copy while GPU jobs run. Never swap their shared build folder.
rem A busy or failed refresh keeps the copies it has; the log says why. Nothing here deletes a job's work.
set "RF=%WATCH_ROOT%\lane_tools_refresh.ps1"
call :read_live_version
if defined TLV if exist "tools_live\%TLV%\pc\lane_tools_refresh.ps1" (
  findstr /l /c:"WithToolsLive" "tools_live\%TLV%\pc\lane_tools_refresh.ps1" >nul 2>&1
  if not errorlevel 1 set "RF=%WATCH_ROOT%\tools_live\%TLV%\pc\lane_tools_refresh.ps1"
  if not exist "%WATCH_ROOT%\lane_tools_refresh.ps1" set "RF=%WATCH_ROOT%\tools_live\%TLV%\pc\lane_tools_refresh.ps1"
)
set "PC_PREPARED_TOOLS_VERSION="
set "PC_QUEUE_TOOLS_PREPARED="
set "PREP_TOOLS_FILE=%WATCH_ROOT%\queue\prepare-tools.txt"
type nul > "%PREP_TOOLS_FILE%"
if defined GPU_BATCH goto refresh_live_only
if exist "%RF%" (
  echo [%date% %time%] prepare tools refresh >> "queue\logs\tools_refresh.txt"
  findstr /l /c:"WithToolsLive" "%RF%" >nul 2>&1
  if errorlevel 1 (
    rem Old helpers cannot prepare both copies at once. Refresh the watchdog first during the transition.
    powershell -NoProfile -ExecutionPolicy Bypass -File "%RF%" -Build tools_live >> "queue\logs\tools_refresh.txt" 2>&1
    powershell -NoProfile -ExecutionPolicy Bypass -File "%RF%" -Build build >> "queue\logs\tools_refresh.txt" 2>&1
  ) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%RF%" -Build build -WithToolsLive -PreparedToolsFile "%PREP_TOOLS_FILE%" >> "queue\logs\tools_refresh.txt" 2>&1
  )
  if errorlevel 2 exit /b 1
)
goto pin_tools
:refresh_live_only
if exist "%RF%" powershell -NoProfile -ExecutionPolicy Bypass -File "%RF%" -Build tools_live -PreparedToolsFile "%PREP_TOOLS_FILE%" >> "queue\logs\tools_refresh.txt" 2>&1
:pin_tools
rem Use one pointer read for the queue helper, worker and its children. Only skip the job's
rem hashcheck if this refresh verified the same version we are about to dispatch.
call :read_live_version
set "PC_PREPARED_TOOLS_VERSION=%TLV%"
set "PREP_VER="
set /p PREP_VER=<"%PREP_TOOLS_FILE%"
if defined TLV if /i "%PREP_VER%"=="%TLV%" set "PC_QUEUE_TOOLS_PREPARED=1"
if not exist "build\tools\pc\tmo.bat" exit /b 1
exit /b 0
:read_live_version
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
exit /b 0
:idle
call :heal_idle_slots
if defined GPU_BATCH goto idle_wait
set "TOOLS_READY_JOB="
rem (1663) Overnight, about every 10 minutes while the queue is idle, tools_live's overnight_export.ps1 decides whether to
rem queue one build\export refresh (its gates: 1 to 5 AM Central, gpu_go clear, 75 GB free, nothing running, main changed
rem game files). It only ever adds a queue job; it deletes nothing.
if "%OX_MINUTE%"=="%time:~0,4%" goto idle_wait
set "OX_MINUTE=%time:~0,4%"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
if defined TLV if exist "tools_live\%TLV%\pc\overnight_export.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "tools_live\%TLV%\pc\overnight_export.ps1" >> "queue\logs\overnight_export.txt" 2>&1
:idle_wait
timeout /t 5 /nobreak >nul
goto loop
:tools_blocked
if /i not "%J%"=="%TOOLS_BLOCKED_JOB%" set "TOOLS_BLOCKED_TRIES=0"
if defined J if /i not "%J%"=="%TOOLS_BLOCKED_JOB%" >> "queue\logs\%J%.log" echo [%date% %time%] Not started: build tools restore failed or the tools are missing. See queue\logs\tools_refresh.txt.
set "TOOLS_BLOCKED_JOB=%J%"
set /a TOOLS_BLOCKED_TRIES+=1 >nul
if %TOOLS_BLOCKED_TRIES% GEQ 13 (
  echo Queue tools wait expired after 12 retries. Restart the watcher after restoring the tools.
  exit /b 14
)
echo [%date% %time%] Queue held: build tools refresh could not leave usable tools. Retrying in 5 minutes. See queue\logs\tools_refresh.txt.
set "TOOLS_WAIT_TICKS=60"
:tools_delay
call :cycle_status
if errorlevel 44 goto idle_wait
if errorlevel 43 exit /b 0
if errorlevel 42 exit /b 42
timeout /t 5 /nobreak >nul 2>&1 || powershell -NoProfile -Command "Start-Sleep -Seconds 5"
set /a TOOLS_WAIT_TICKS-=1 >nul
if %TOOLS_WAIT_TICKS% GTR 0 goto tools_delay
goto loop
:recover_wait
set /a RECOVER_TRIES+=1 >nul
if %RECOVER_TRIES% LSS 5760 goto idle_wait
echo Queue recovery wait expired after 8 hours. Running entries were left in place.
exit /b 14
:lane_processes
set "LP_MINUTE=%time:~0,4%"
set "LP=%WATCH_ROOT%\lane_processes.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
if defined TLV if exist "tools_live\%TLV%\pc\lane_processes.ps1" set "LP=%WATCH_ROOT%\tools_live\%TLV%\pc\lane_processes.ps1"
if exist "%LP%" powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%LP%" >> "queue\logs\lane_processes.txt" 2>&1
exit /b 0
:disk_janitor
set "JANITOR_MINUTE=%time:~0,5%"
setlocal
call :read_live_version
call :queue_helper
findstr /l /c:"watcher-low-space" "%RC_HELPER%" >nul 2>&1 && powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%RC_HELPER%" watcher-low-space "%WATCH_ROOT%\queue" >> "queue\logs\watcher.log" 2>&1
endlocal
exit /b 0
:heal_idle_slots
rem Also start background repair with an empty queue, without delaying new work.
set "GPU_NODE=node.exe"
if exist "%WATCH_ROOT%\node\node.exe" set "GPU_NODE=%WATCH_ROOT%\node\node.exe"
call :read_live_version
set "GPU_JS=%WATCH_ROOT%\build\tools\pc\gpu_queue.js"
if defined TLV if exist "%WATCH_ROOT%\tools_live\%TLV%\pc\gpu_queue.js" set "GPU_JS=%WATCH_ROOT%\tools_live\%TLV%\pc\gpu_queue.js"
if not exist "%GPU_JS%" exit /b 0
findstr /l /c:"action === 'heal-background'" "%GPU_JS%" >nul && "%GPU_NODE%" "%GPU_JS%" heal-background "%WATCH_ROOT%"
exit /b 0
:recovery_tools
set "RF=%WATCH_ROOT%\lane_tools_refresh.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
if defined TLV if exist "tools_live\%TLV%\pc\lane_tools_refresh.ps1" set "RF=%WATCH_ROOT%\tools_live\%TLV%\pc\lane_tools_refresh.ps1"
if defined TLV (
  call :has_gpu_slot_gate "%WATCH_ROOT%\tools_live\%TLV%\pc\runner_common.ps1"
  if not errorlevel 1 exit /b 0
)
if exist "%RF%" powershell -NoProfile -ExecutionPolicy Bypass -File "%RF%" -Build tools_live -NoRotate >> "queue\logs\tools_refresh.txt" 2>&1
exit /b 0
:recover
if not exist "queue\running\*.bat" exit /b 0
call :read_live_version
call :queue_helper
call :require_gpu_slot_gate
if errorlevel 1 exit /b 14
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-recover "%WATCH_ROOT%\queue" allow-overlap
exit /b %ERRORLEVEL%
:queue_helper
set "RC_HELPER=%WATCH_ROOT%\build\tools\pc\runner_common.ps1"
if exist "%WATCH_ROOT%\runner_common.ps1" set "RC_HELPER=%WATCH_ROOT%\runner_common.ps1"
if defined TLV (
  findstr /l /c:"function Start-QueueJob(" "tools_live\%TLV%\pc\runner_common.ps1" >nul 2>&1
  if not errorlevel 1 set "RC_HELPER=%WATCH_ROOT%\tools_live\%TLV%\pc\runner_common.ps1"
)
exit /b 0
:gpu_queue_helper
rem Dispatch needs a helper and its matching slot checker.
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
call :queue_helper
call :require_gpu_slot_gate
if not errorlevel 1 exit /b 0
if /i not "%J%"=="%TOOLS_BLOCKED_JOB%" >> "queue\logs\tools_refresh.txt" echo [%date% %time%] No installed queue helper and slot checker support the GPU warm-slot gate.
exit /b 1
:require_gpu_slot_gate
for %%H in ("%RC_HELPER%" "%WATCH_ROOT%\build\tools\pc\runner_common.ps1" "%WATCH_ROOT%\runner_common.ps1") do (
  call :has_gpu_slot_gate "%%~fH"
  if not errorlevel 1 (
    set "RC_HELPER=%%~fH"
    exit /b 0
  )
)
exit /b 1
:has_gpu_slot_gate
findstr /l /c:"function Get-QueueDispatchHold(" "%~1" >nul 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"'slotqueuesweep'" "%~dp1jobs\opus_job_head.ps1" >nul 2>&1
exit /b %ERRORLEVEL%
