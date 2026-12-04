@echo off
setlocal EnableExtensions DisableDelayedExpansion
REM Voidsworn test watcher with a job queue: leave this window open.
REM Old way still works: drop run.request (runs build\job.bat through run_smoke.bat).
REM Queue: drop NAME.bat into queue\ ; oldest first, from build\. Mark independent GPU jobs with
REM rem PC_GPU_QUEUE=shared, solo or staged (optional RAM and VRAM GiB). Staged jobs book only their watchdog steps.
REM Unmarked jobs stay serial.
REM output and status go to queue\logs. Known timeouts retry twice; exit 0 files as done, other exits as failed.
set "WATCH_ROOT=%USERPROFILE%\Downloads\voidsworn_test"
if /i "%~dp0"=="%WATCH_ROOT%\" goto root_watcher
echo Start the PC root copy at "%WATCH_ROOT%\watcher.bat".
exit /b 1
:root_watcher
cd /d "%~dp0"
title VS job queue
if not exist queue mkdir queue
if not exist queue\done mkdir queue\done
if not exist queue\failed mkdir queue\failed
if not exist queue\logs mkdir queue\logs
if not exist queue\running mkdir queue\running
rem Only one watcher can open this queue lock for writing. The handle stays open for the loop.
set "WATCH_ENTERED="
(call :watch) 9>"%~dp0queue\watcher.lock"
if not defined WATCH_ENTERED echo WARNING: could not lock queue\watcher.lock. Another watcher may be running.
exit /b %ERRORLEVEL%
:watch
set "WATCH_ENTERED=1"
rem On a mixed-version restart, refresh the common helper before either watcher tries startup recovery.
if exist "queue\running\*.bat" (call :recovery_tools) else if exist "queue_b\running\*.bat" call :recovery_tools
rem Lane B still serves queue_b from build_b. Startup opens only this watcher, so it must start its CPU sibling.
rem ShellExecute starts it without inheriting this cmd's queue lock: a plain start let watcher_b hold
rem queue\watcher.lock after the root watcher closed, so no new root watcher could start (Dec 3, 21:08).
if exist watcher_b.bat powershell -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; Start-Process -FilePath $env:ComSpec -ArgumentList ('/c '+[char]34+[char]34+$env:WATCH_ROOT+'\watcher_b.bat'+[char]34+[char]34) -WorkingDirectory $env:WATCH_ROOT -WindowStyle Minimized"
schtasks /query /tn "Voidsworn Janitor" >nul 2>&1 || echo WARNING: Voidsworn Janitor task missing or unreadable. Run janitor_task.bat from the current tools_live pc folder.
set "OX_MINUTE="
set "LP_MINUTE="
set "TOOLS_BLOCKED_JOB="
set "GPU_BATCH="
set "TOOLS_READY_JOB="
set "TOOLS_BLOCKED_TRIES=0"
set "QUEUE_RECOVER=1"
set "RECOVER_TRIES=0"
echo Watching %cd% for run.request and queue\*.bat ... (close this window to stop)
:loop
cd /d "%~dp0"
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
cd /d "%~dp0"
set "J="
for /f "delims=" %%F in ('dir /b /od queue\*.bat 2^>nul') do if not defined J if not exist "queue\running\%%F" set "J=%%F"
if not defined J goto idle
rem A legacy batch needs the shared build to itself. Parallel jobs only refresh immutable tools_live.
findstr /i /l /c:"rem PC_GPU_QUEUE=" "queue\%J%" >nul 2>&1
if errorlevel 2 goto idle_wait
if errorlevel 1 if defined GPU_BATCH goto idle_wait
call :read_live_version
if /i "%TOOLS_READY_JOB%"=="%J%" if /i "%PC_PREPARED_TOOLS_VERSION%"=="%TLV%" goto dispatch
call :refresh_tools
if errorlevel 1 goto tools_blocked
call :gpu_queue_helper
if errorlevel 1 goto tools_blocked
set "TOOLS_BLOCKED_JOB="
set "TOOLS_READY_JOB=%J%"
set "TOOLS_BLOCKED_TRIES=0"
cd /d "%~dp0"
findstr /b /c:"GPU not cleared: paused by the Board" gpu_go.txt >nul 2>&1 && goto idle_wait
:dispatch
findstr /i /l /c:"rem PC_GPU_QUEUE=" "queue\%J%" >nul 2>&1
if errorlevel 2 goto idle_wait
if not errorlevel 1 goto gpu_job
:legacy_candidate
if defined GPU_BATCH goto idle_wait
goto claim_job
:gpu_job
set "GPU_JS=%~dp0build\tools\pc\gpu_queue.js"
if defined PC_PREPARED_TOOLS_VERSION set "GPU_JS=%~dp0tools_live\%PC_PREPARED_TOOLS_VERSION%\pc\gpu_queue.js"
set "GPU_NODE=node.exe"
if exist "%~dp0node\node.exe" set "GPU_NODE=%~dp0node\node.exe"
if not exist "%GPU_JS%" (
  >> "queue\logs\gpu_admission.log" echo [%date% %time%] GPU hold %J%: installed queue helper is missing.
  goto idle_wait
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-slot-check "%~dp0queue" "%J%"
if errorlevel 1 goto idle_wait
rem ShellExecute starts the dispatcher without inheriting this cmd's queue lock.
rem Wait only for the dispatch decision, not the detached worker or its batch.
powershell -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; $q=[char]34; $argsLine=$q+$env:GPU_JS+$q+' dispatch '+$q+$env:WATCH_ROOT+$q+' '+$q+$env:J+$q; $p=Start-Process -FilePath $env:GPU_NODE -ArgumentList $argsLine -WindowStyle Hidden -PassThru; $p.WaitForExit(); exit $p.ExitCode"
if errorlevel 4 if not errorlevel 5 goto legacy_candidate
if errorlevel 1 goto idle_wait
set "GPU_BATCH=1"
set "TOOLS_READY_JOB="
echo [%date% %time%] queue: %J% started
goto loop
:refresh_tools
rem Prepare only the immutable copy while GPU jobs run. Never swap their shared build folder.
rem A busy or failed refresh keeps the copies it has; the log says why. Nothing here deletes a job's work.
set "RF=%~dp0lane_tools_refresh.ps1"
call :read_live_version
if defined TLV if exist "tools_live\%TLV%\pc\lane_tools_refresh.ps1" (
  findstr /l /c:"WithToolsLive" "tools_live\%TLV%\pc\lane_tools_refresh.ps1" >nul 2>&1
  if not errorlevel 1 set "RF=%~dp0tools_live\%TLV%\pc\lane_tools_refresh.ps1"
  if not exist "%~dp0lane_tools_refresh.ps1" set "RF=%~dp0tools_live\%TLV%\pc\lane_tools_refresh.ps1"
)
set "PC_PREPARED_TOOLS_VERSION="
set "PC_QUEUE_TOOLS_PREPARED="
set "PREP_TOOLS_FILE=%~dp0queue\prepare-tools.txt"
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
:claim_job
rem Keep an older interrupted job, and never run a file this watcher did not claim.
if exist "queue\running\%J%" goto idle
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-start "%~dp0queue" "%J%" gpu-warm
if "%ERRORLEVEL%"=="3" goto idle_wait
if errorlevel 1 goto claim_failed
set "TOOLS_READY_JOB="
echo [%date% %time%] queue: %J% started
set "TOOLS_COMMIT="
set "TLV=%PC_PREPARED_TOOLS_VERSION%"
if exist "build\tools_version.txt" set /p TOOLS_COMMIT=<"build\tools_version.txt"
if not defined TOOLS_COMMIT set "TOOLS_COMMIT=unknown"
if not defined TLV set "TLV=unknown"
setlocal EnableDelayedExpansion
>> "queue\logs\!J!.log" echo [%date% %time%] started, build tools=!TOOLS_COMMIT! tools_live=!TLV!
if defined PC_QUEUE_TOOLS_PREPARED >> "queue\logs\!J!.log" echo prepare tools refresh: build and tools_live; verified version=!PC_PREPARED_TOOLS_VERSION!
endlocal
set "JX=1"
pushd build || goto file_result
rem The watcher refreshed tools_live above. Do not fetch it again inside this queued job.
setlocal
set "JW_NO_REFRESH=1"
"%ComSpec%" /d /c call "%~dp0queue\running\%J%" >> "%~dp0queue\logs\%J%.log" 2>&1
set "JX=%ERRORLEVEL%"
endlocal & set "JX=%JX%"
popd
:file_result
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-finish "%~dp0queue" "%J%" "%JX%"
if errorlevel 1 goto claim_failed
:idle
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
powershell -NoProfile -Command "Start-Sleep -Seconds 300"
goto loop
:claim_failed
echo Queue could not record the claim or verdict for %J%. Restart the watcher after checking the log.
exit /b 14
:recover_wait
set /a RECOVER_TRIES+=1 >nul
if %RECOVER_TRIES% LSS 5760 goto idle_wait
echo Queue recovery wait expired after 8 hours. Running entries were left in place.
exit /b 14
:lane_processes
set "LP_MINUTE=%time:~0,4%"
set "LP=%~dp0lane_processes.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
if defined TLV if exist "tools_live\%TLV%\pc\lane_processes.ps1" set "LP=%~dp0tools_live\%TLV%\pc\lane_processes.ps1"
if exist "%LP%" powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%LP%" >> "queue\logs\lane_processes.txt" 2>&1
exit /b 0
:recovery_tools
set "RF=%~dp0lane_tools_refresh.ps1"
set "TLV="
if exist "tools_live\current.txt" set /p TLV=<"tools_live\current.txt"
if defined TLV if exist "tools_live\%TLV%\pc\lane_tools_refresh.ps1" set "RF=%~dp0tools_live\%TLV%\pc\lane_tools_refresh.ps1"
if defined TLV (
  call :has_gpu_slot_gate "%~dp0tools_live\%TLV%\pc\runner_common.ps1"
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%RC_HELPER%" queue-recover "%~dp0queue" allow-overlap
exit /b %ERRORLEVEL%
:queue_helper
set "RC_HELPER=%~dp0build\tools\pc\runner_common.ps1"
if exist "%~dp0runner_common.ps1" set "RC_HELPER=%~dp0runner_common.ps1"
if defined TLV (
  findstr /l /c:"function Start-QueueJob(" "tools_live\%TLV%\pc\runner_common.ps1" >nul 2>&1
  if not errorlevel 1 set "RC_HELPER=%~dp0tools_live\%TLV%\pc\runner_common.ps1"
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
for %%H in ("%RC_HELPER%" "%~dp0build\tools\pc\runner_common.ps1" "%~dp0runner_common.ps1") do (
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
findstr /l /c:"'slotqueuecheck'" "%~dp1jobs\opus_job_head.ps1" >nul 2>&1
exit /b %ERRORLEVEL%
