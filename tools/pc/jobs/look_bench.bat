@echo off
rem Look bench (issue 351): double-click to make the look bench sheets on this PC.
rem   look_bench.bat                  bench the newest main and compare it with the accepted baseline (docs\shots\look_bench\BASELINE.txt)
rem   look_bench.bat AFTER            bench AFTER (a commit, branch or origin/branch) and compare it with the baseline
rem   look_bench.bat AFTER BEFORE     bench both and compare them side by side (BEFORE "none": AFTER's sheets only)
rem   add "go" as a third word to wait for Downloads\voidsworn_test\look_bench\go.txt first (the Board's GPU window file)
rem Each commit is benched once (runs\<commit>\, reused next time). Sheets land in sheets\<before>_vs_<after>\ and the
rem folder opens when it is done. Finished results at the default home are relayed for the janitor. The watchdog takes a shared GPU
rem claim for each capture run and obeys gpu_go.txt. Frame-time measurements take solo.
rem Settings a job may set first (all optional):
rem   LB_HOME      the bench folder (default Downloads\voidsworn_test\look_bench)
rem   LB_TOOL_REF  where the bench script comes from (default origin/main). Game commits that need a capture must have
rem                the hull table functions it calls. Completed runs can still be reused.
rem   LB_ARGS      extra bench words, e.g. --part moments --moments res://bench/look_moments_acid_thorn.json (issue 1877)
rem   LB_MOMENTS   full path to a rows file, runs only those moments on both revisions (overrides LB_ARGS)
rem   LB_VIDEO     1: require ffmpeg before the bench starts for a job that will turn frames into video
rem   LB_SHIPS     a built Godot folder for LB_FRESH only. Slots always start with build\godot.
rem   LB_PRE_RUN   a .bat called with the job-owned checkout to prepare temporary inputs (bench proofs: change one number)
rem   LB_RUN_NAME  the run folder name for AFTER (use with LB_PRE_RUN). A different cached pin adds a revision suffix.
rem   LB_QUIET     1: do not open the sheets folder at the end
rem   LB_SHEETS    optional parent folder for the revision-labelled sheets
rem   LB_FRESH     1: private off-slot checkout and profile, with read-only import seeds. Relay must verify before cleanup.
rem   LB_RESULT_ID optional caller token written to status.txt only when this invocation passes
rem Issue 1194: every step runs through job_wrap.bat (the installed main watchdog in tools_live, a GPU label on each claim,
rem PC_GPU_ISSUE, default look_bench). Godot and a Python with Pillow are checked before any clone; a failed step stops it.
rem LB_HOME\done.txt says PASS or FAILED: <steps> and the exit code is 0 only on PASS.
setlocal enabledelayedexpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
if "%LB_HOME%"=="" set "LB_HOME=%VT%\look_bench"
if "%LB_TOOL_REF%"=="" set "LB_TOOL_REF=origin/main"
if "%LB_SHEETS%"=="" set "LB_SHEETS=%LB_HOME%\sheets"
if not defined LB_MOMENTS goto rows_ok
if not exist "%LB_MOMENTS%" (
  echo FAILED: look bench rows file missing: "%LB_MOMENTS%"
  exit /b 2
)
set LB_ARGS=--part moments --moments "%LB_MOMENTS%"
:rows_ok
rem Built ships: the shared PC build (build\godot), else the old audit2 checkout. LB_SHIPS overrides both (issue 1223).
if not "%LB_FRESH%"=="1" set "LB_SHIPS=%VT%\build\godot"
if "%LB_SHIPS%"=="" if exist "%VT%\build\godot\gen" set "LB_SHIPS=%VT%\build\godot"
if "%LB_SHIPS%"=="" set "LB_SHIPS=%VT%\audit2\repo\godot"
set "AFTER=%~1"
set "BEFORE=%~2"
set "GOWAIT=%~3"
if "%AFTER%"=="" set "AFTER=origin/main"
if not exist "%LB_HOME%" mkdir "%LB_HOME%"
rem Take the home lock before touching status, tools.cmd or scratch_path.txt.
set "LB_ENTERED="
call :home_locked 8>"%LB_HOME%\.voidsworn-run-active"
set "LB_EXIT=%ERRORLEVEL%"
if not defined LB_ENTERED (
  echo FAILED: could not lock LB_HOME "%LB_HOME%". Another capture may be using it.
  exit /b 2
)
exit /b %LB_EXIT%

:home_locked
set "LB_ENTERED=1"
set "ST=%LB_HOME%\status.txt"
echo look bench start %date% %time% after=%AFTER% before=%BEFORE% > "%ST%"
if defined PC_GPU_QUEUE_MODE if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (
  echo FAILED: queue this capture with rem PC_GPU_QUEUE=staged, not a whole-job GPU booking. >> "%ST%"
  exit /b 2
)
set "PC_GPU_MODE=none"
set "TMO_OWN_COPY=1"
if not defined PC_GPU_ISSUE set "PC_GPU_ISSUE=look_bench"
set "JW=%~dp0..\job_wrap.bat"
set "JW_CAPTURE_FIRST=1"
if "%LB_VIDEO%"=="1" goto init_video
call "%JW%" init "%LB_HOME%" "%PC_GPU_ISSUE%" "godot pil"
goto init_done
:init_video
call "%JW%" init "%LB_HOME%" "%PC_GPU_ISSUE%" "godot pil ffmpeg"
:init_done
if errorlevel 1 exit /b %ERRORLEVEL%
set "G=%JW_GODOT%"
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $id=[guid]::NewGuid().ToString('N'); $dir=Join-Path $env:TEMP ('voidsworn-run-' + $id); $null=[IO.Directory]::CreateDirectory($dir); [IO.File]::WriteAllText((Join-Path $dir '.voidsworn-run-owner'),$id); $dir" > "%LB_HOME%\scratch_path.txt" 2>> "%ST%"
if errorlevel 1 (
  echo FAILED: private TEMP setup >> "%ST%"
  call "%JW%" fail "private TEMP setup"
  goto finish
)
set "BASE_TEMP=%TEMP%"
set /p TEMP=<"%LB_HOME%\scratch_path.txt"
set "TMP=%TEMP%"
set "TMPDIR=%TEMP%"
rem (1535) Python tools make their temporary folders with inherited ACLs (tools\pc\pysite\sitecustomize.py), so the
rem scratch cleanup can remove them; mkdtemp on Python 3.12.4+ for Windows made private folders it could not delete.
set "BASE_PYTHONPATH=%PYTHONPATH%"
if defined PYTHONPATH set "PYTHONPATH=%~dp0..\pysite;%PYTHONPATH%"
if not defined PYTHONPATH set "PYTHONPATH=%~dp0..\pysite"
rem The redirection holds the marker open until the tools finish (every step below, through job_wrap end).
call :run_tools 9>"%TEMP%\.voidsworn-run-active"
set "RUN_EL=%ERRORLEVEL%"
rem (1180) The scratch goes on PASS; on FAILED the newest one per bench home stays a day (scratch_done.ps1 beside job_wrap).
set "RUN_SCRATCH=%TEMP%"
set "TEMP=%BASE_TEMP%"
set "TMP=%BASE_TEMP%"
set "TMPDIR=%BASE_TEMP%"
set "PYTHONPATH=%BASE_PYTHONPATH%"
if defined LB_KEEP_SCRATCH (
  echo bench tool backup kept at "%RUN_SCRATCH%" >> "%ST%"
  exit /b %RUN_EL%
)
if "%LB_FRESH%"=="1" if not defined LB_RELAY_PROVEN (
  echo off-slot checkout kept pending verified relay: "%RUN_SCRATCH%" >> "%ST%"
  exit /b %RUN_EL%
)
if exist "%~dp0..\scratch_done.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scratch_done.ps1" -Scratch "%RUN_SCRATCH%" -Code %RUN_EL% -BaseTemp "%BASE_TEMP%" -JobKey "look_bench %LB_HOME%" >> "%ST%" 2>&1
exit /b %RUN_EL%

:run_tools
if /i not "%GOWAIT%"=="go" goto gook
echo waiting for %VT%\look_bench\go.txt >> "%ST%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\runner_common.ps1" wait-file "%VT%\look_bench\go.txt" 28800 >> "%ST%" 2>&1
if not errorlevel 1 goto gook
call "%JW%" fail "bench go approval not received within 8 hours"
goto finish
:gook

set "HEAD=%~dp0opus_job_head.ps1"
set "LB_TOOLS=%~dp0..\look_bench_overlay.ps1"
set "TOOL=%TEMP%\tool"
set "R="
set "LB_BORROW="
set "LB_EXACT_AFTER="
set "LB_LEASE="
set "LB_OWN_SLOT="
set "LB_RELAY_PROVEN="
set "LB_KEEP_SCRATCH="
set "LB_ACTIVE_PIN="
set "TMO_SHARED_IMPORT="
echo [%date% %time%] checkout start gpu=none >> "%ST%"
call :setup_checkout > "%LB_HOME%\git_repo.txt" 2>&1
set "LB_RC=%ERRORLEVEL%"
type "%LB_HOME%\git_repo.txt" >> "%ST%"
echo [%date% %time%] checkout end gpu=none exit=%LB_RC% >> "%ST%"
if "%LB_RC%"=="128" set "JW_FAILURE_EXIT=128"
if not "%LB_RC%"=="0" (
  call "%JW%" fail "bench checkout and pins"
  goto finish
)
goto pins_ready

:setup_checkout
if "%LB_FRESH%"=="1" goto setup_fresh
if defined OJ_OUT if "%OJ_SLOTS%"=="1" set "LB_LEASE=%OJ_OUT%"
if not defined LB_LEASE if defined CODEX_SLOT_ATTEMPT set "LB_LEASE=%CODEX_SLOT_ATTEMPT%"
if not defined LB_LEASE goto setup_own
set "LB_BORROW=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotcheck "%LB_LEASE%" || exit /b 1
set /p R=<"%LB_LEASE%\slot_repo.txt"
if not defined R exit /b 1
if /i not "%R%"=="%OJ_REPO%" if defined OJ_REPO exit /b 1
echo slot repo reused from the active job: "%R%"
goto setup_pin
:setup_fresh
set "R=%TEMP%\repo"
set "TMO_SHARED_IMPORT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\runner_common.ps1" look-bench-fresh "%TEMP%\look_bench_after.txt"
if errorlevel 1 exit /b %ERRORLEVEL%
set /p LB_EXACT_AFTER=<"%TEMP%\look_bench_after.txt"
if not defined LB_EXACT_AFTER exit /b 1
goto setup_active
:setup_own
rem A unique attempt keeps the lease receipt out of persistent results and rival look bench homes.
set "LB_LEASE=%VT%\look_bench_slots\out_%TEMP:~-32%"
mkdir "%LB_LEASE%" || exit /b 1
set "LB_OWN_SLOT=1"
set "OJ_SLOT_KIND=gpu"
:setup_pin
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\runner_common.ps1" look-bench-pin "%TEMP%\look_bench_after.txt" || exit /b 1
set /p LB_EXACT_AFTER=<"%TEMP%\look_bench_after.txt"
if not defined LB_EXACT_AFTER exit /b 1
if not defined LB_OWN_SLOT goto setup_active
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slot "%LB_LEASE%" bench "%LB_EXACT_AFTER%" || exit /b 1
set /p R=<"%LB_LEASE%\slot_repo.txt"
if not defined R exit /b 1
:setup_active
set "LB_ACTIVE_PIN=%LB_EXACT_AFTER%"
if exist "%R%\godot\.godot" echo import cache present: "%R%\godot\.godot"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\runner_common.ps1" look-bench-checkout "%TEMP%\look_bench_pins.txt" > "%LB_HOME%\git_tool.txt" 2>&1
set "LB_PIN_RC=%ERRORLEVEL%"
type "%LB_HOME%\git_tool.txt"
exit /b %LB_PIN_RC%

:pins_ready
if not exist "%TOOL%\godot\bench\look_bench.gd" (
  echo FAILED: no bench script at %LB_TOOL_REF% >> "%ST%"
  echo FAILED: no bench script at %LB_TOOL_REF%
  call "%JW%" fail "no bench script"
  goto finish
)
for /f "usebackq tokens=1-3" %%A in ("%TEMP%\look_bench_pins.txt") do (
  set "AFTER_PIN=%%A"
  set "BEFORE_PIN=%%B"
  set "LB_TOOL_PIN=%%C"
)
rem Check all uncached pins before either one can start the Godot hull probe, import or capture.
call :uncached_pin "%AFTER_PIN%" "%LB_RUN_NAME%" COMPAT_AFTER
if errorlevel 1 goto finish
call :uncached_pin "%BEFORE_PIN%" "" COMPAT_BEFORE
if errorlevel 1 goto finish
if /i "%COMPAT_AFTER% %COMPAT_BEFORE%"=="none none" goto compat_done
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\look_bench_compat.ps1" -ToolScript "%TOOL%\godot\bench\look_bench.gd" -Repo "%R%" -After "%COMPAT_AFTER%" -Before "%COMPAT_BEFORE%" > "%TEMP%\look_bench_compat.txt" 2>&1
if errorlevel 1 (
  type "%TEMP%\look_bench_compat.txt"
  type "%TEMP%\look_bench_compat.txt" >> "%ST%"
  call "%JW%" fail "bench tool compatibility"
  goto finish
)

:compat_done
set "RUN_A="
set "RUN_B="
rem Check both pins before either one can start Godot import or take a GPU slot.
call :bench "%AFTER_PIN%" "%LB_RUN_NAME%" "%LB_PRE_RUN%" check
if errorlevel 1 goto finish
if /i not "%BEFORE_PIN%"=="none" (
  call :bench "%BEFORE_PIN%" "" "" check
  if errorlevel 1 goto finish
)
call :bench "%AFTER_PIN%" "%LB_RUN_NAME%" "%LB_PRE_RUN%"
if errorlevel 1 goto finish
set "RUN_A=%RUNDIR%"
set "NAME_A=%RUNNAME%"
set "LABEL_A=%SHA%"
if /i "%BEFORE_PIN%"=="none" goto sheets
call :bench "%BEFORE_PIN%" "" ""
if errorlevel 1 goto finish
set "RUN_B=%RUNDIR%"
set "NAME_B=%RUNNAME%"
set "LABEL_B=%SHA%"

:sheets
call :release_checkout
if errorlevel 1 goto finish
rem ---- the sheet maker needs Python with Pillow: the preflight found one (JW_PIL) before anything ran
set "PY=%JW_PIL%"
if "%RUN_B%"=="" (
  set "S=%LB_SHEETS%\%NAME_A%"
  set "SARGS=--after "%RUN_A%" --out "!S!" --label-after %LABEL_A%"
) else (
  set "S=%LB_SHEETS%\%NAME_B%_vs_%NAME_A%"
  set "SARGS=--after "%RUN_A%" --before "%RUN_B%" --out "!S!" --label-after %LABEL_A% --label-before %LABEL_B%"
)
if not exist "%S%" mkdir "%S%"
set "PC_GPU_MODE=none"
echo [%date% %time%] sheets start gpu=none >> "%ST%"
set "JW_STEP=sheets" & call "%JW%" run 1800 "%PY%" "%TOOL%\tools\pc\jobs\look_bench_sheets.py" %SARGS% > "%S%\sheets_log.txt" 2>&1
set "LB_RC=%ERRORLEVEL%"
echo [%date% %time%] sheets end gpu=none exit=%LB_RC% >> "%ST%"
if not "%LB_RC%"=="0" goto finish
> "%S%\DONE.txt" echo PASS
if /i "%LB_HOME%"=="%VT%\look_bench" call :relay_all
if /i not "%LB_HOME%"=="%VT%\look_bench" if "%LB_FRESH%"=="1" call :relay_all
if "%LB_FRESH%"=="1" if not defined LB_RELAY_PROVEN call "%JW%" fail "off-slot relay not verified"
if exist "%S%\summary.txt" type "%S%\summary.txt"
if not "%LB_QUIET%"=="1" start "" explorer "%S%"

:finish
call :release_checkout
echo look bench done %date% %time% >> "%ST%"
rem done PASS or done FAILED: <steps>, then all done, in status.txt and done.txt; the exit code follows.
call "%JW%" end
set "LB_FINISH_RC=%ERRORLEVEL%"
if "%LB_FINISH_RC%"=="0" if defined LB_RESULT_ID >> "%ST%" echo look bench PASS %LB_RESULT_ID%
exit /b %LB_FINISH_RC%

:release_checkout
if not defined LB_OWN_SLOT exit /b 0
set "LB_OWN_SLOT="
if not exist "%LB_LEASE%\slot.txt" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotrelease "%LB_LEASE%" >> "%ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "release bench checkout" & exit /b 1)
exit /b 0

:relay_all
set "LB_RELAY_MISSING="
call :relay look-bench-runs "%RUN_A%"
if defined RUN_B if /i not "%RUN_B%"=="%RUN_A%" call :relay look-bench-runs "%RUN_B%"
call :relay look-bench-sheets "%S%"
if not defined LB_RELAY_MISSING set "LB_RELAY_PROVEN=1"
exit /b 0

:relay
echo [%date% %time%] relay start gpu=none "%~2" >> "%ST%"
rem Artoo on PR 2969: the relay log lives in this run's locked LB_HOME, not a shared %%TEMP%% file another look can overwrite.
set "LB_STRICT_RELAY="
if "%LB_FRESH%"=="1" set "LB_STRICT_RELAY=-RequireAllFiles"
powershell -NoProfile -ExecutionPolicy Bypass -File "%JW_TOOLS%\relay_push.ps1" "%~1" "%~2" results %LB_STRICT_RELAY% > "%LB_HOME%\relay_log.txt" 2>&1
set "LB_RC=%ERRORLEVEL%"
type "%LB_HOME%\relay_log.txt" >> "%ST%"
if not "%LB_RC%"=="0" set "LB_RELAY_MISSING=1"
rem The relay helper confirms the origin tip after sending. A skip is not a copy.
findstr /b /r /c:"relayed: [0-9][0-9]* file(s).*; 0 over 10 MB listed as skipped" "%LB_HOME%\relay_log.txt" > nul
if errorlevel 1 set "LB_RELAY_MISSING=1"
echo [%date% %time%] relay end gpu=none exit=%LB_RC% "%~2" >> "%ST%"
exit /b 0

rem Use the same run name and completion marker for compatibility checks and captures.
:uncached_pin
set "%~3=none"
if /i "%~1"=="none" exit /b 0
call :run_path "%~1" "%~2"
if errorlevel 1 exit /b 1
if not defined RUN_CACHED set "%~3=%~1"
exit /b 0

:run_path
set "RUNNAME=%~2"
set "SHA="
for /f %%H in ('git -C "%R%" rev-parse --short^=8 "%~1"') do set "SHA=%%H"
if not defined SHA (
  call "%JW%" fail "cannot read bench game revision %~1"
  exit /b 1
)
if "%RUNNAME%"=="" set "RUNNAME=%SHA%"
if defined LB_MOMENTS (
  set "LB_ROWS_KEY="
  for /f %%H in ('git hash-object "%LB_MOMENTS%"') do set "LB_ROWS_KEY=%%H"
  set "LB_TOOL_SHA="
  if defined LB_TOOL_PIN set "LB_TOOL_SHA=!LB_TOOL_PIN:~0,8!"
  if not defined LB_ROWS_KEY (
    call "%JW%" fail "cannot hash custom rows"
    exit /b 1
  )
  if not defined LB_TOOL_SHA (
    call "%JW%" fail "cannot read bench tool revision"
    exit /b 1
  )
  set "RUNNAME=!RUNNAME!_!LB_TOOL_SHA!_!LB_ROWS_KEY:~0,8!"
)
set "RUNDIR=%LB_HOME%\runs\%RUNNAME%"
call :run_marker
if not errorlevel 1 exit /b 0
rem Keep the other pin's finished pictures intact and never mix them with a fresh capture.
set "RUNNAME=%RUNNAME%_%SHA%"
set "RUNDIR=%LB_HOME%\runs\%RUNNAME%"
call :run_marker
if not errorlevel 1 exit /b 0
echo FAILED: cache marker in "%RUNDIR%\DONE.txt" does not match %SHA%. Choose a different LB_RUN_NAME.
call "%JW%" fail "cache marker mismatch for %SHA%"
exit /b 1

:run_marker
set "RUN_CACHED="
if not exist "%RUNDIR%\DONE.txt" exit /b 0
set "RUN_MARKER="
set /p "RUN_MARKER="<"%RUNDIR%\DONE.txt"
rem The existing echo redirection leaves a trailing space.
if /i "!RUN_MARKER!"=="%SHA% " set "RUN_CACHED=1"
if /i "!RUN_MARKER!"=="%SHA%" set "RUN_CACHED=1"
if not defined RUN_CACHED exit /b 1
exit /b 0

rem ---------------------------------------------------------------- one bench run: :bench REF [RUNNAME] [PRE_RUN] [check]
:bench
set "REF=%~1"
set "PRE=%~3"
call :run_path "%REF%" "%~2"
if errorlevel 1 exit /b 1
if defined RUN_CACHED (
  echo reuse %RUNDIR% >> "%ST%"
  exit /b 0
)
call :checkout_pin "%REF%"
if errorlevel 1 (
  echo FAILED: cannot check out %REF% >> "%ST%"
  echo FAILED: cannot check out %REF%
  call "%JW%" fail "checkout %REF%"
  exit /b 1
)
if not exist "%RUNDIR%" mkdir "%RUNDIR%"
rem Use the same tool overlay for the hull check and the real run. Always restore a borrowed worktree.
powershell -NoProfile -ExecutionPolicy Bypass -File "%LB_TOOLS%" stage "%TOOL%" "%R%" "%TEMP%\tool_restore" >> "%ST%" 2>&1
if errorlevel 1 (
  call :restore_tool
  call "%JW%" fail "stage bench tool %SHA%"
  exit /b 1
)
call :bench_ready "%~4"
set "LB_BENCH_RC=%ERRORLEVEL%"
call :restore_tool
if errorlevel 1 exit /b 1
rem A warm checkout resets recorded hook inputs through the slot ledger.
if not defined LB_LEASE if defined PRE if /i not "%~4"=="check" (
  git -C "%R%" checkout -f --detach "%REF%" >> "%ST%" 2>&1
  if errorlevel 1 (call "%JW%" fail "restore pinned worktree after bench hook" & exit /b 1)
)
exit /b %LB_BENCH_RC%

:restore_tool
powershell -NoProfile -ExecutionPolicy Bypass -File "%LB_TOOLS%" restore "%TOOL%" "%R%" "%TEMP%\tool_restore" >> "%ST%" 2>&1
if errorlevel 1 (
  set "LB_KEEP_SCRATCH=1"
  call "%JW%" fail "restore bench tool %SHA%"
  exit /b 1
)
exit /b 0

:bench_ready
if /i "%~1"=="check" (
  set "LB_PROBE=%TOOL%\godot\bench\capture_hulls.gd"
  if not exist "!LB_PROBE!" set "LB_PROBE=%~dp0..\..\..\godot\bench\capture_hulls.gd"
  if not exist "!LB_PROBE!" set "LB_PROBE=%VT%\build\godot\bench\capture_hulls.gd"
  rem A slot has already synced its fleet. The probe checks it without patching from a later publish.
  set "LB_PROBE_SOURCE=%LB_SHIPS%"
  if not "%LB_FRESH%"=="1" set "LB_PROBE_SOURCE=%R%\godot"
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\capture_preflight.ps1" -Gpu -Godot "%G%" -Project "%R%\godot" -Shared "!LB_PROBE_SOURCE!" -Probe "!LB_PROBE!"
  if errorlevel 1 (
    call "%JW%" fail "hull preflight %SHA%"
    exit /b 2
  )
  exit /b 0
)
git -C "%R%" log -1 --format=%%H > "%RUNDIR%\commit.txt"
rem The slot already has the shared fleet. Only a private copy needs its own hull copy.
if not "%LB_FRESH%"=="1" goto hulls_ready
set "LB_SHARED_FLEET="
if /i not "%BEFORE_PIN%"=="none" goto copy_fresh_fleet
if /i not "%LB_SHIPS%"=="%VT%\build\godot" goto copy_fresh_fleet
if not exist "%LB_SHIPS%\gen\manifest.json" goto copy_fresh_fleet
if not exist "%LB_SHIPS%\assets\ships\manifest.json" goto copy_fresh_fleet
set "LB_FLEET_CODE="
if defined PRE (
  findstr /l /c:"rem LB_SHARED_FLEET=1" "%PRE%" > nul || goto copy_fresh_fleet
  set "LB_FLEET_CODE=!OV_CODE!"
  if not defined LB_FLEET_CODE set "LB_FLEET_CODE=C19_51"
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\look_bench_fleet.ps1" -Project "%R%\godot" -Fleet "%LB_SHIPS%" >> "%ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "shared fleet staging %SHA%" & exit /b 1)
set "LB_SHARED_FLEET=1"
goto hulls_ready
:copy_fresh_fleet
if exist "%LB_SHIPS%\gen" robocopy "%LB_SHIPS%\gen" "%R%\godot\gen" /E /XC /XN /XO /NFL /NDL /NJH /NJS /R:1 /W:1 > "%RUNDIR%\copy_gen.txt" 2>&1
if exist "%LB_SHIPS%\assets\ships" robocopy "%LB_SHIPS%\assets\ships" "%R%\godot\assets\ships" /E /XC /XN /XO /NFL /NDL /NJH /NJS /R:1 /W:1 > "%RUNDIR%\copy_ships.txt" 2>&1
:hulls_ready
set "PICTURE_STAMP_TOOL=%TOOL%\tools\picture_provenance.py"
set "PICTURE_SOURCE_REPO=%R%"
if not "%PRE%"=="" (
  if defined LB_BORROW (call "%JW%" fail "pre-run hooks need a job-owned checkout" & exit /b 1)
  if defined LB_LEASE if exist "%LB_LEASE%\look_bench_import.txt" del /q "%LB_LEASE%\look_bench_import.txt"
  if exist "%TEMP%\look_bench_import.txt" del /q "%TEMP%\look_bench_import.txt"
  if defined LB_LEASE (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotwrite "%LB_LEASE%" begin bench-hook "." >> "%ST%" 2>&1
    if errorlevel 1 (call "%JW%" fail "record bench pre-run start %SHA%" & exit /b 1)
  )
  call "%PRE%" "%R%" > "%RUNDIR%\pre_run.txt" 2>&1
  set "LB_HOOK_RC=!ERRORLEVEL!"
  if defined LB_LEASE (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotwrite "%LB_LEASE%" end bench-hook >> "%ST%" 2>&1
    if errorlevel 1 (call "%JW%" fail "record bench pre-run writes %SHA%" & exit /b 1)
  )
  if not "!LB_HOOK_RC!"=="0" (call "%JW%" fail "bench pre-run %SHA%" & exit /b 1)
)
rem Godot can log a parse error and stay open. Let the installed watchdog stop the tree and keep the error in the log.
set "LB_SAVED_FATAL_PATTERN=!TMO_FATAL_PATTERN!"
set "TMO_FATAL_PATTERN=(?-i:^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR|(?:ERROR:\s*)?Parse Error):)"
if defined LB_SAVED_FATAL_PATTERN set "TMO_FATAL_PATTERN=!TMO_FATAL_PATTERN!|!LB_SAVED_FATAL_PATTERN!"
call :run_bench_godot
set "BX=%ERRORLEVEL%"
set "TMO_FATAL_PATTERN=!LB_SAVED_FATAL_PATTERN!"
if not "%BX%"=="0" exit /b 1
echo bench exit %BX% %REF% %date% %time% >> "%ST%"
findstr /c:"LOOK_BENCH placeholder hull" "%RUNDIR%\bench_log.txt" > nul
if not errorlevel 1 (
  echo placeholder hull: STOPPED, %REF% draws a block instead of a ship. Copy the built hulls in, see %RUNDIR%\PLACEHOLDER.txt >> "%ST%"
  echo placeholder hull
  echo STOPPED: %REF% would draw a block instead of a ship. See %RUNDIR%\PLACEHOLDER.txt
  call "%JW%" fail "placeholder hull in %SHA%"
  exit /b 1
)
findstr /c:"LOOK_BENCH_DONE" "%RUNDIR%\bench_log.txt" > nul
if errorlevel 1 (
  echo FAILED: the bench did not finish for %REF%, see %RUNDIR%\bench_log.txt >> "%ST%"
  echo FAILED: the bench did not finish for %REF%
  call "%JW%" fail "bench %SHA% did not finish"
  exit /b 1
)
if defined LB_MOMENTS (
  findstr /c:"SCRIPT ERROR" /c:"LOOK_BENCH CODE MISMATCH" /c:"a window never opened" "%RUNDIR%\bench_log.txt" > nul
  if not errorlevel 1 (
    call "%JW%" fail "capture errors in %SHA%; see bench_log.txt"
    exit /b 1
  )
)
echo %SHA% > "%RUNDIR%\DONE.txt"
exit /b 0

:run_bench_godot
set "LB_IMPORT_STATE=%TEMP%\look_bench_import.txt"
if defined LB_LEASE set "LB_IMPORT_STATE=%LB_LEASE%\look_bench_import.txt"
if defined PRE set "LB_IMPORT_STATE="
set "LB_IMPORT_KEY=%REF% %LB_TOOL_PIN%"
if /i "%REF%"=="%LB_TOOL_PIN%" set "LB_IMPORT_KEY=%REF%"
call "%~dp0look_bench_import.bat" "%R%\godot" "%RUNDIR%\import.txt"
if errorlevel 1 exit /b %ERRORLEVEL%
rem Signal disk-guard after_bench_import only after the last fresh import. The watchdog reads the
rem exact render receipt before admission. A direct lease belongs to this cmd, not the watchdog.
set "LB_IMPORT_OWNER_PID="
if "%LB_FRESH%"=="1" if /i "%COMPAT_BEFORE%"=="none" call :bench_progress
if "%LB_FRESH%"=="1" if /i "%REF%"=="%COMPAT_BEFORE%" call :bench_progress
rem R276: tmo claims a shared slot for these stills; timing scripts claim solo automatically.
set "PC_GPU_MODE="
set "TMO_SHARED_RENDER_OUT=%RUNDIR%"
echo [%date% %time%] render %SHA% start gpu=watchdog >> "%ST%"
rem The fresh step includes admission. job_wrap logs its name on failure even if Godot never starts.
set "JW_STEP=render %SHA%"
if "%LB_FRESH%"=="1" set "JW_STEP=GPU step %SHA%"
set "JW_EXPECT=%RUNDIR%\bench.json" & call "%JW%" run 3600 "%G%" --path "%R%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%RUNDIR%" --commit %SHA% %LB_ARGS% > "%RUNDIR%\bench_log.txt" 2>&1
set "LB_RC=%ERRORLEVEL%"
set "LB_IMPORT_OWNER_PID="
set "TMO_SHARED_RENDER_OUT="
findstr /b /c:"DISK_OK " /c:"DISK_HOLD " /c:"GPU admit " /c:"GPU: acquired " /c:"GPU: released " /c:"GPU: release failed" "%RUNDIR%\bench_log.txt" >> "%ST%"
set "PC_GPU_MODE=none"
rem colab_review_bench prints the tail of this status, including the job_wrap summary.
if "%LB_FRESH%"=="1" if "%LB_RC%"=="126" (
  set "JW_FAILED=GPU or disk admission hold, exit 126"
  echo GPU or disk admission hold, exit 126. Render %SHA% did not start. >> "%ST%"
  exit /b 126
)
echo [%date% %time%] render %SHA% end gpu=watchdog exit=%LB_RC% >> "%ST%"
exit /b %LB_RC%

:bench_progress
"%JW_FACTS_NODE%" -p process.ppid > "%TEMP%\bench_owner.txt" 2>> "%ST%"
if not errorlevel 1 set /p LB_IMPORT_OWNER_PID=<"%TEMP%\bench_owner.txt"
if not defined LB_IMPORT_OWNER_PID echo DISK_HOLD after_bench_import kept setup lease, missing owner >> "%ST%"
exit /b 0

:checkout_pin
if /i "%LB_ACTIVE_PIN%"=="%~1" exit /b 0
if defined LB_BORROW exit /b 1
echo [%date% %time%] checkout %~1 start gpu=none >> "%ST%"
if defined LB_OWN_SLOT (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slot "%LB_LEASE%" bench "%~1" >> "%ST%" 2>&1
) else (
  git -C "%R%" checkout -f --detach "%~1" >> "%ST%" 2>&1
)
set "LB_RC=%ERRORLEVEL%"
echo [%date% %time%] checkout %~1 end gpu=none exit=%LB_RC% >> "%ST%"
if "%LB_RC%"=="0" set "LB_ACTIVE_PIN=%~1"
if "%LB_RC%"=="0" if defined LB_LEASE if exist "%LB_LEASE%\look_bench_import.txt" del /q "%LB_LEASE%\look_bench_import.txt"
exit /b %LB_RC%
