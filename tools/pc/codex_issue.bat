@echo off
rem Work one job-board issue with Codex on Ryan's PC (queued by codex_board.ps1 as a lane B job).
rem Usage: codex_issue.bat <issue number>
rem Fresh checkout of main in the lane's Downloads\voidsworn_test\board*\repo (issue 947) on branch codex/issue-<n>, Codex runs at the effort
rem the issue names, then the change is committed and pushed. GitHub opens the PR and runs the checks.
rem If the push fails, the change is saved as the job output as push_failed.patch instead.
rem Everything for the job (log, Codex's report, result) lands in Downloads\voidsworn_test\board\issue-<n>\.
rem Runner 2 (issue 377, Opus, Nov 12 2026), the same steps as tools/pc/work_issue.bat through work_issue.ps1:
rem  a Codex exit code that is not 0 (124 is stall or ceiling) pushes to codex/issue-<n>-partial, which opens no pull request;
rem  a usage limit saves changed work on codex/issue-<n>-partial as an unfinished draft and skips local checks;
rem  the guard step refuses ship, gen, .uid, .import and oversized files (copies kept per run in board\issue-<n>\runs\<date_time>\refused) and warns
rem  about files outside the issue's Deliver to; one checked commit keeps the branch's earlier tip as a parent, so the push
rem  needs no force; GitHub's branch must then carry exactly out\diffstat.txt, or the run stops loudly (DIFF MISMATCH).
rem Runner 3 (issue 722, audit 706 findings 6 and 7), the same start checks as work_issue.bat: refuse to start below
rem the min_free_gb free-space floor (work217\runner_settings.txt, default 60), stop when this tools
rem folder's runner and watchdog files differ from the Board's work217\runner_hashes.txt, and stamp the resolved model
rem (CODEX_MODEL, default gpt-6.2-sol since Nov 17 2026) into out\status.json and result.txt.
rem Test mode (for the Board's dry runs): CODEX_TEST_ROOT moves repo and out folders there, CODEX_TEST_AGENT is a .bat run
rem in place of Codex (no Codex usage), CODEX_TEST_BRANCH is the branch pushed to (it must not start with codex/, muse/,
rem work/ or opus/), CODEX_TEST_SPARSE lists the only folders a lean test clone checks out.
rem From a lane checkout, "checks <existing output folder>" runs the full local suite on demand.
setlocal
set "PYTHONDONTWRITEBYTECODE=1"
if /i "%~1"=="agent-profile" goto :agent_profile
if /i "%~1"=="agent-checks" goto :agent_checks
if /i "%~1"=="agent-smoke" goto :agent_smoke
rem The one Codex model pin (Ryan, Nov 17 2026: fresh work on gpt-6.2-sol). Change it here only.
if not defined CODEX_MODEL set "CODEX_MODEL=gpt-6.2-sol"
set "N=%~1"
if "%N%"=="" (echo usage: codex_issue.bat ^<issue number^> [queue run number] & exit /b 2)
if not "%~2"=="" if /i not "%~2"=="locked" set "CODEX_QUEUE_RUN=%~2"
set "PATH=C:\Program Files\nodejs;C:\Program Files\Git\cmd;%APPDATA%\npm;%PATH%"
rem Same Node 22 as work_issue.bat for the runner's standing checks and parity.
if exist "%USERPROFILE%\Downloads\voidsworn_test\node\node.exe" set "PATH=%USERPROFILE%\Downloads\voidsworn_test\node;%PATH%"
set "ROOT=%USERPROFILE%\Downloads\voidsworn_test"
set "B=%ROOT%\build_b"
set "TP=%~dp0"
if /i "%N%"=="checks" goto :checks_only
rem %TPC% is %TP% without its trailing backslash, for passing the tools folder as a bare quoted argument (issue 722:
rem cmd merges "%TP%" with the next quoted argument because of the backslash before the quote).
set "TPC=%TP:~0,-1%"
rem Issue 947: each lane runs its own tools copy and its own board folder (build_b main: board, build_c lane B: board_b,
rem build_d lane C: board_c, build_e lane D: board_d, build_f lane E: board_e, build_g lane F: board_f,
rem build_h lane G: board_g, build_i lane H: board_h, build_j lane I: board_i, build_k lane J: board_j,
rem build_l lane K: board_k, build_m lane L: board_l).
rem The folder comes from where this file sits, so one runner file serves every lane. On Nov 17 a single
rem hard-coded board\repo sent lanes C and D at the main chain's live checkout.
for %%I in ("%TP%..\..") do set "LANEDIR=%%~fI"
for %%I in ("%LANEDIR%") do set "LANEDIR=%%~nxI"
set "BOARD="
set "PC_GPU_LANE="
set "CODEX_LANE="
for /f "tokens=1-3" %%I in ('node.exe "%TP%gpu_slots.js" codex-lane "%LANEDIR%"') do (
  set "BOARD=%%I"
  set "CODEX_LANE=%%J"
  if not "%%K"=="-" set "PC_GPU_LANE=%%K"
)
if not defined BOARD (echo job refused: cannot load lane settings from "%TP%facts.json"; no agent started & exit /b 14)
if "%BOARD%"=="-" set "BOARD="
if not defined CODEX_TEST_ROOT if not defined BOARD (echo job refused: %LANEDIR% is not a lane tools folder in facts.json; no agent started & exit /b 2)
set "R=%ROOT%\%BOARD%\repo"
set "O=%ROOT%\%BOARD%\issue-%N%"
set "ASSIGNED_BRANCH=codex/issue-%N%"
set "BR=%ASSIGNED_BRANCH%"
set "PUSHMODE=real"
rem R276: all nested GPU launchers inherit the issue and the code-only lane.
set "PC_GPU_ISSUE=%N%"
if not defined PC_GPU_WAIT_SECONDS for /f %%W in ('node.exe "%TP%gpu_slots.js" agent-wait') do set "PC_GPU_WAIT_SECONDS=%%W"
if not defined PC_GPU_WAIT_SECONDS (echo job refused: cannot read the agent GPU wait from facts.json & exit /b 14)
if not defined CODEX_TEST_ROOT goto :setup
set "B=%CODEX_TEST_ROOT%"
set "R=%CODEX_TEST_ROOT%\repo"
set "O=%CODEX_TEST_ROOT%\issue-%N%"
set "PUSHMODE=dry"
if not defined CODEX_TEST_BRANCH goto :setup
echo %CODEX_TEST_BRANCH%| findstr /r /i /c:"^codex/" /c:"^muse/" /c:"^work/" /c:"^opus/" > nul
if not errorlevel 1 (echo CODEX_TEST_BRANCH must not start with codex/, muse/, work/ or opus/ & exit /b 2)
set "BR=%CODEX_TEST_BRANCH%"
set "PUSHMODE=test"
:setup
rem The PowerShell parent owns the lane until this batch returns, including final reporting.
set "PC_RUNNER_TEST=0"
if defined CODEX_TEST_ROOT if defined CODEX_TEST_AGENT set "PC_RUNNER_TEST=1"
if defined CODEX_TEST_ROOT if defined PC_TEST_GH set "PC_RUNNER_TEST=1"
if "%~2"=="locked" if "%PC_RUNNER_LOCKED_ISSUE%"=="%N%" if /i "%CODEX_LOCKED_REPO%"=="%R%" goto :locked
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TP%codex_issue.ps1" run "%N%" "%R%"
exit /b %ERRORLEVEL%
:locked
set "CODEX_LOCKED_REPO="
set "PS=powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%codex_issue.ps1""
set "PSW=powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%work_issue.ps1""
set "COMMON=powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%runner_common.ps1""
set "CHECKS_OK=0"
set "PC_RUNNER_HANDOFF_EXIT="
set "PC_HANDOFF_DONE="
rem The run's commit carries Ryan's git identity, as before.
set "GIT_AUTHOR_NAME=Ryan Bailey"
set "GIT_AUTHOR_EMAIL=rcbailey12@users.noreply.github.com"
set "GIT_COMMITTER_NAME=Ryan Bailey"
set "GIT_COMMITTER_EMAIL=rcbailey12@users.noreply.github.com"
if not exist "%O%" mkdir "%O%"
%COMMON% init "%O%" "%BR%" archive-codex
if errorlevel 1 exit /b 14
echo started %date% %time% > "%O%\result.txt"
rem (722) Free-space floor, Board hashes and the resolved model stamp, as in work_issue.bat.
set "SETF=%ROOT%\work217\runner_settings.txt"
set "HASHF=%ROOT%\work217\runner_hashes.txt"
rem (1739) lane_tools_refresh.ps1 writes each lane's own hashes beside its tools; the shared work217 file went stale.
if exist "%ROOT%\%LANEDIR%\runner_hashes.txt" set "HASHF=%ROOT%\%LANEDIR%\runner_hashes.txt"
%COMMON% space "%O%" "%SETF%" "%ROOT%" "%PUSHMODE%"
if errorlevel 1 exit /b 14
%COMMON% hashcheck "%O%" "%TPC%" "%HASHF%" strict-runner
if errorlevel 1 exit /b 14
rem (1194) Every tmo.bat step runs the canonical watchdog in tools_live: stop when its files differ from its hashes.
set "TLV="
if not "%PC_RUNNER_TEST%"=="1" if exist "%ROOT%\tools_live\current.txt" set /p TLV=<"%ROOT%\tools_live\current.txt"
if not "%PC_RUNNER_TEST%"=="1" if exist "%ROOT%\tools_live\" if not defined TLV (echo tools_live is installed but current.txt is blank; stopped >> "%O%\result.txt" & exit /b 14)
set "PC_PREPARED_TOOLS_VERSION="
if defined TLV (
  %COMMON% hashcheck "%O%" "%ROOT%\tools_live\%TLV%\pc" "%ROOT%\tools_live\%TLV%\hashes.txt" strict
  if errorlevel 1 exit /b 14
  set "PC_PREPARED_TOOLS_VERSION=%TLV%"
)
%COMMON% model "%O%" "%CODEX_MODEL%" "%CODEX_MODEL%"
%COMMON% wait "%O%"
if errorlevel 1 exit /b 14
rem Validate and claim before checkout, Base/resume merges, preflight or agent work (issue 888).
if not defined CODEX_CAP set "CODEX_CAP=21600"
rem Optional Fast tier (Ryan, Dec 1 2026, R514): when CODEX_FAST is defined, add -c service_tier=priority.
rem Only "defined" is tested, so the value is never expanded into the command line (Codex sol on PR 2599).
set "CODEX_TIER_ARG="
if defined CODEX_FAST set "CODEX_TIER_ARG=-c service_tier=priority"
if defined CODEX_FAST echo service tier requested, not proof Codex served it: priority>> "%O%\result.txt"
%COMMON% announce "%O%" "%N%" codex "%R%" "%CODEX_CAP%" "codex_issue.bat %N%" "%PUSHMODE%" "%ASSIGNED_BRANCH%"
if errorlevel 1 exit /b 14
set "SPARSE="
if defined CODEX_TEST_ROOT set "SPARSE=%CODEX_TEST_SPARSE%"
if defined CODEX_SLOT_ATTEMPT set "OJ_SLOTS=1"
if defined CODEX_SLOT_ATTEMPT set "OJ_SLOT_KIND=gpu"
%COMMON% checkout "%R%" "%O%" "%BR%" "%SPARSE%"
if errorlevel 1 exit /b 14
if defined CODEX_SLOT_ATTEMPT (
  set "R="
  set /p R=<"%CODEX_SLOT_ATTEMPT%\slot_repo.txt"
  if not defined R exit /b 14
  call :slot_origin
  if errorlevel 1 exit /b 14
)
pushd "%R%\.." || (
  %COMMON% finish "%O%" 14 "" "%PUSHMODE%" 0
  exit /b 14
)
rem Set the private scratch and any profile redirects before starting PowerShell in the clone.
set "PC_RUN_TEMP=%TEMP%"
%COMMON% scratch "%O%" "%R%"
if errorlevel 1 goto :probefail
set /p PC_RUN_SCRATCH=<"%O%\scratch_path.txt" || goto :probefail
if not exist "%O%\profile_env.txt" goto :probefail
for /f "usebackq tokens=1,* delims==" %%V in ("%O%\profile_env.txt") do set "%%V=%%W"
set "TEMP=%PC_RUN_SCRATCH%"
set "TMP=%PC_RUN_SCRATCH%"
set "TMPDIR=%PC_RUN_SCRATCH%"
if defined PYTHONPATH (set "PYTHONPATH=%TP%pysite;%PYTHONPATH%") else set "PYTHONPATH=%TP%pysite"
cd /d "%R%" || goto :probefail
%PS% prep %N% "%R%" "%O%"
if errorlevel 1 goto :prepfail
set /p EFF=<"%O%\effort.txt"
%COMMON% effort "%O%" "%EFF%"
set "PROBE=%APPDATA%\npm\codex.cmd"
if "%PC_RUNNER_TEST%"=="1" if defined CODEX_TEST_AGENT set "PROBE=%CODEX_TEST_AGENT%"
%COMMON% preflight "%O%" "%R%" codex "%PROBE%" %CODEX_MODEL% ""
if errorlevel 1 goto :probefail
rem Progress watch applies only to the agent, never preflight or the runner's own checks.
%PSW% mark-pre-agent "%R%" "%O%" >> "%O%\result.txt" 2>&1
if errorlevel 1 goto :probefail
set "TMO_REPO=%R%"
set "TMO_OUT=%O%"
set "TMO_LOG=%O%\log.txt"
set "TMO_ERR_LOG="
set "TMO_COMPLETE_FILE=%O%\last.md"
rem CODEX_CAP is a hard ceiling in seconds; STALL_MIN defaults to 30 in the watchdog.
if not defined CODEX_CAP set "CODEX_CAP=21600"
rem Keep host startup errors too, without holding result.txt open during the phase.
set "AGENT_GUARD_ERR=%PC_RUN_SCRATCH%\agent-supervisor.stderr"
%COMMON% agent-run "%O%" codex_issue.bat 2> "%AGENT_GUARD_ERR%"
set "AGENT_GUARD_EXIT=%ERRORLEVEL%"
set "TMO_REPO="
set "TMO_FATAL_PATTERN="
set "TMO_OUT="
set "TMO_LOG="
set "TMO_COMPLETE_FILE="
if not "%AGENT_GUARD_EXIT%"=="0" goto :agentfail
set "CX="
set /p CX=<"%O%\exit.txt" || goto :agentfail
echo codex exit %CX% >> "%O%\result.txt"
rem Codex has stopped, but this wrapper still holds the lane and issue. Use the same sandbox to hand back protected ACLs.
if "%PUSHMODE%"=="real" if not "%PC_RUNNER_TEST%"=="1" call :scratch_handoff
rem Restore missing scratch before the Git guard can create an unowned directory for its spool.
if "%CX%"=="0" if not exist "%PC_RUN_SCRATCH%\" call :prepare_check_scratch "%O%"
rem Save usage-limit work to the resumable -partial branch without updating the delivery PR.
rem Nov 3 fix: look only at the last 40 lines. Codex often prints this script while it works, so a whole-log
rem search matched its own text and threw away three finished jobs (66, 75, 78).
set "USAGE_LIMIT="
rem Without a GPU receipt, keep the watchdog stop and its resume note.
if "%CX%"=="124" if not exist "%PC_RUN_SCRATCH%\gpu_failure_kind.txt" goto :publishwork
powershell -NoProfile -Command "if ((Get-Content -LiteralPath (Join-Path $env:O 'log.txt') -Tail 40 -ErrorAction Stop) -match '^\s*(?:ERROR:\s*)?(?:You have|You''ve|You) hit your usage limit\b') { exit 9 }; exit 0"
if errorlevel 9 if not errorlevel 10 set "USAGE_LIMIT=1"
:publishwork
rem Save any edits before retrying a GPU wait. A quota stop saves a draft and does not retry.
set "GPU_FAILURE="
if not defined USAGE_LIMIT if not "%CX%"=="0" if exist "%PC_RUN_SCRATCH%\gpu_failure_kind.txt" set "GPU_FAILURE=1"
rem A run that did not end cleanly is PARTIAL. Only a clean usage-limit checkpoint gets a draft.
set "PB=%BR%"
set "PARTIAL="
if not "%CX%"=="0" set "PARTIAL=codex exit %CX%"
if "%CX%"=="124" if exist "%O%\stop_reason.txt" set /p PARTIAL=<"%O%\stop_reason.txt"
if defined USAGE_LIMIT set "PARTIAL=usage limit"
if defined PARTIAL set "PB=%BR%-partial"
move /y CODEX_TASK.md "%O%\CODEX_TASK.md" >nul || goto :guardfail
%PSW% review-no-change "%R%" "%O%" >> "%O%\result.txt" 2>&1
if "%ERRORLEVEL%"=="16" goto :reviewedits
if "%ERRORLEVEL%"=="0" goto :reviewonly
if not "%ERRORLEVEL%"=="7" goto :guardfail
%COMMON% check-conflicts "%R%" "%O%"
if errorlevel 1 goto :guardfail
if "%PC_RUNNER_TEST%"=="1" if "%PC_TEST_STOP_BEFORE_PUBLISH%"=="1" goto :testfinish
> "%O%\partial.txt" echo.%PARTIAL%
if defined USAGE_LIMIT (echo partial: usage limit, any new work goes to %PB% as an unfinished checkpoint >> "%O%\result.txt") else if defined PARTIAL echo PARTIAL RUN, %PARTIAL%: the work goes to %PB%, which opens no pull request >> "%O%\result.txt"
rem Issue 889: copy stamped, linked review pictures and use repo paths in the report.
if not defined PARTIAL (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%review_evidence.ps1" prepare "%R%" "%O%" "docs/shots/issue-%N%-codex" >> "%O%\result.txt" 2>&1
  if errorlevel 1 goto :guardfail
)
rem Sparse lanes leave docs/shots out (2822 r4, exit 13). Stage the job without this run's picture folder, then that
rem folder alone with --sparse, so a stray file outside the cone still stops the run (Artoo on PR 2882).
git add -A -- . ":(exclude)docs/shots/issue-%N%-codex"
if errorlevel 1 goto :guardfail
if exist "docs\shots\issue-%N%-codex\" git add --sparse --ignore-removal -- "docs/shots/issue-%N%-codex"
if errorlevel 1 goto :guardfail
%COMMON% check-conflicts "%R%" "%O%" staged
if errorlevel 1 goto :guardfail
%PSW% guard %N% codex "%R%" "%O%" >> "%O%\result.txt" 2>&1
if errorlevel 1 goto :guardfail
git diff --cached --quiet
if errorlevel 1 goto :haschange
if defined USAGE_LIMIT goto :interruptedhead
if defined GPU_FAILURE goto :interruptedhead
if defined PARTIAL goto :haschange
%PSW% check-brief "%R%" "%O%" >> "%O%\result.txt" 2>&1
if errorlevel 1 goto :brieffail
%PSW% head-changed "%R%" "%O%" >> "%O%\result.txt" 2>&1
if "%ERRORLEVEL%"=="7" goto :nochange
if errorlevel 1 goto :guardfail
:haschange
rem A chain needs a confirmed real, non-partial push, even if local smoke fails.
if defined PARTIAL goto :afterchecks
if "%PC_RUNNER_TEST%"=="1" goto :afterchecks
call :smoke
if errorlevel 14 goto :profilefail
:afterchecks
%PS% msg %N% "%R%" "%O%"
if errorlevel 1 goto :guardfail
%PSW% commit "%R%" "%O%" %PB% %PUSHMODE% >> "%O%\result.txt" 2>&1
set "SX=%ERRORLEVEL%"
if "%SX%"=="7" goto :nochange
if not "%SX%"=="0" goto :stopped
if not defined PARTIAL copy /y "%O%\run_commit.txt" "%O%\rescue_commit.txt" >nul
if defined USAGE_LIMIT if "%PUSHMODE%"=="real" (
  %COMMON% usage-draft-check "%O%" "%PB%"
  if errorlevel 1 goto :limitfinish
)
%COMMON% push "%R%" "%PB%" "%PUSHMODE%" > "%O%\push.txt" 2>&1
if errorlevel 1 goto :pushfail
%PSW% confirm "%R%" "%O%" %PB% %PUSHMODE% >> "%O%\result.txt" 2>&1
set "SX=%ERRORLEVEL%"
if not "%SX%"=="0" goto :stopped
if defined CODEX_SLOT_ATTEMPT call :slot_published
if "%PUSHMODE%"=="dry" (echo dry run: push to %PB% would work, nothing pushed >> "%O%\result.txt") else (echo pushed %PB% >> "%O%\result.txt")
if not defined PARTIAL if "%PUSHMODE%"=="real" if not "%PC_RUNNER_TEST%"=="1" if exist "%O%\shots\" call :relayshots
if defined USAGE_LIMIT goto :limitfinish
if defined GPU_FAILURE goto :gpufinish
%COMMON% finish "%O%" 0 "%PARTIAL%" "%PUSHMODE%" "%CHECKS_OK%" "%R%"
set "FINISH_EXIT=%ERRORLEVEL%"
popd
exit /b %FINISH_EXIT%
:pushfail
set /p PRE=<"%O%\pre_commit.txt"
git diff --binary --output="%O%\push_failed.patch" %PRE% HEAD
if errorlevel 1 (echo push failed, could not save patch. The checkout is kept. >> "%O%\result.txt") else (echo push failed, patch saved as push_failed.patch >> "%O%\result.txt")
%COMMON% finish "%O%" 8 "%PARTIAL%" "%PUSHMODE%" 0 "%R%"
popd
exit /b 8
:testfinish
%COMMON% finish "%O%" 0 "" "%PUSHMODE%" 0 "" fixture-complete
set "FINISH_EXIT=%ERRORLEVEL%"
popd
exit /b %FINISH_EXIT%
:stopped
echo push stopped, the runner's check failed with code %SX%: read the lines above >> "%O%\result.txt"
%COMMON% finish "%O%" "%SX%" "%PARTIAL%" "%PUSHMODE%" 0 "%R%"
popd
exit /b %SX%
:guardfail
echo the refuse step failed: nothing committed, nothing pushed >> "%O%\result.txt"
%COMMON% finish "%O%" 13 "%PARTIAL%" "%PUSHMODE%" 0 "%R%"
popd
exit /b 13
:brieffail
echo agent did not read brief or run commands with zero file changes: nothing committed, nothing pushed >> "%O%\result.txt"
%COMMON% finish "%O%" 15 "" "%PUSHMODE%" 0
popd
exit /b 15
:nochange
echo Codex made no changes >> "%O%\result.txt"
%COMMON% finish "%O%" 7 "%PARTIAL%" "%PUSHMODE%" 0 "%R%"
popd
exit /b 7
:reviewonly
echo PR-comment review made no file changes. No runner checks, commit, or push. >> "%O%\result.txt"
if defined USAGE_LIMIT goto :limitfinish
if defined GPU_FAILURE goto :gpufinish
if defined PARTIAL (
  %COMMON% finish "%O%" "%CX%" "%PARTIAL%" "%PUSHMODE%" 0 "%R%"
  popd
  exit /b %CX%
)
%PSW% check-brief "%R%" "%O%" >> "%O%\result.txt" 2>&1
if errorlevel 1 goto :brieffail
%COMMON% finish "%O%" 0 "" "%PUSHMODE%" 0 "%R%" review-only
if errorlevel 1 (popd & exit /b 14)
popd
exit /b 0
:reviewedits
%COMMON% finish "%O%" 16 "" "%PUSHMODE%" 0 "%R%" review-edits
popd
exit /b 16
:prepfail
echo could not read the issue >> "%O%\result.txt"
%COMMON% finish "%O%" 6 "" "%PUSHMODE%" 0 "%R%"
popd
exit /b 6
:profilefail
echo game profile check failed: nothing committed or pushed by the runner >> "%O%\result.txt"
goto :probefail
:agentfail
echo agent phase did not return a verified exit receipt ^(supervisor exit %AGENT_GUARD_EXIT%^) >> "%O%\result.txt"
%COMMON% agent-stop "%O%" "%AGENT_GUARD_ERR%"
if errorlevel 1 (
  echo agent tree could not be verified empty, leaving the run open >> "%O%\result.txt"
  popd
  exit /b 14
)
:probefail
if defined PC_RUN_SCRATCH if "%PUSHMODE%"=="real" if not "%PC_RUNNER_TEST%"=="1" call :scratch_handoff
if exist "%R%\CODEX_TASK.md" move /y "%R%\CODEX_TASK.md" "%O%\CODEX_TASK.md" >> "%O%\result.txt" 2>&1
%COMMON% finish "%O%" 14 "" "%PUSHMODE%" 0 "%R%"
popd
exit /b 14
:interruptedhead
%PSW% head-changed "%R%" "%O%" pre-agent >> "%O%\result.txt" 2>&1
if "%ERRORLEVEL%"=="7" goto :interruptedunchanged
if errorlevel 1 goto :guardfail
goto :haschange
:interruptedunchanged
if defined USAGE_LIMIT (
  echo usage limit hit before any changes, nothing to push >> "%O%\result.txt"
  goto :limitfinish
)
> "%O%\partial.txt" echo.
set "PARTIAL="
:gpufinish
%COMMON% finish "%O%" 14 "%PARTIAL%" "%PUSHMODE%" 0 "%R%" gpu-admission
popd
exit /b 14
:limitfinish
%COMMON% finish "%O%" 9 "usage limit" "%PUSHMODE%" 0 "%R%"
rem The installed legacy codex_board.bat still calls codex_board.ps1, which uses this queue history.
if "%PUSHMODE%"=="real" if not "%PC_RUNNER_TEST%"=="1" powershell -NoProfile -Command "$f=Join-Path $env:USERPROFILE 'Downloads\voidsworn_test\board\queued.txt'; if (Test-Path -LiteralPath $f) { [IO.File]::WriteAllLines($f, [string[]](@(Get-Content -LiteralPath $f) -ne $env:N)) }"
popd
exit /b 9

:agent_profile
rem This child is launched by agent-run with private APPDATA and LOCALAPPDATA.
if not defined PC_RUN_SCRATCH exit /b 125
if /i not "%APPDATA%"=="%PC_RUN_SCRATCH%\agent-profile" exit /b 125
if /i not "%LOCALAPPDATA%"=="%APPDATA%" exit /b 125
rem Give comment reviews write access to their evidence folder, not the whole runner output.
set "REVIEW_EVIDENCE="
set "REVIEW_DIR_ARG="
set /p REVIEW_EVIDENCE=<"%O%\review_evidence_path.txt"
if defined REVIEW_EVIDENCE set REVIEW_DIR_ARG=--add-dir "%REVIEW_EVIDENCE%"
if defined CODEX_TEST_ROOT if defined CODEX_TEST_AGENT goto :testagent
call "%TP%tmo.bat" %CODEX_CAP% "%PROBE%" exec --ignore-user-config -c windows.sandbox=unelevated -c "shell_environment_policy.set.APPDATA='%APPDATA%'" -c "shell_environment_policy.set.LOCALAPPDATA='%LOCALAPPDATA%'" -c "shell_environment_policy.set.XDG_DATA_HOME='%APPDATA%'" -m %CODEX_MODEL% -c model_reasoning_effort=%EFF% %CODEX_TIER_ARG% --approve-for-me --ephemeral --color never -C "%R%" %REVIEW_DIR_ARG% -o "%O%\last.md" "Read CODEX_TASK.md in this folder and do exactly what it says. Do not push." < nul > "%O%\log.txt" 2>&1
exit /b %ERRORLEVEL%
:testagent
call "%TP%tmo.bat" %CODEX_CAP% "%COMSPEC%" /d /s /c ""%CODEX_TEST_AGENT%"" > "%O%\log.txt" 2>&1
exit /b %ERRORLEVEL%

:scratch_handoff
if not "%PUSHMODE%"=="real" exit /b 0
if "%PC_RUNNER_TEST%"=="1" exit /b 0
if not defined PC_HANDOFF_SID exit /b 0
if defined PC_HANDOFF_DONE exit /b 0
if not exist "%PC_RUN_SCRATCH%\" exit /b 0
set "PC_HANDOFF_DONE=1"
setlocal
if defined CODEX_SLOT_ATTEMPT (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%jobs\opus_job_head.ps1" slotcheck "%CODEX_SLOT_ATTEMPT%" >> "%O%\result.txt" 2>&1
  if errorlevel 1 (
    endlocal
    set "PC_RUNNER_HANDOFF_EXIT=1"
    exit /b 0
  )
)
set "TMO_STEP=scratch handoff"
call "%TP%tmo.bat" 300 "%APPDATA%\npm\codex.cmd" sandbox -- powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%TP%sandbox_handoff.ps1" "%O%" "%R%" "%PC_HANDOFF_SID%" -PcRoot "%ROOT%" -ScratchRoot "%PC_RUN_TEMP%" >> "%O%\result.txt" 2>&1
set "HANDOFF_EXIT=%ERRORLEVEL%"
echo sandbox handoff exit %HANDOFF_EXIT% >> "%O%\result.txt"
if not "%HANDOFF_EXIT%"=="0" echo WARNING: sandbox cleanup or ACL handoff incomplete, read the lines above >> "%O%\result.txt"
rem Keep the first failure for the status comment, even if the second handoff succeeds.
endlocal & if not "%HANDOFF_EXIT%"=="0" if not defined PC_RUNNER_HANDOFF_EXIT set "PC_RUNNER_HANDOFF_EXIT=%HANDOFF_EXIT%"
if not exist "%PC_RUN_SCRATCH%\" (
  set "TEMP=%PC_RUN_TEMP%"
  set "TMP=%PC_RUN_TEMP%"
  set "TMPDIR=%PC_RUN_TEMP%"
)
exit /b 0

:slot_origin
rem Keep origin pointing at the local mirror on disk, as the slot reset requires.
rem Only this runner's Git processes route origin to GitHub for the normal publication checks.
if not defined GIT_CONFIG_COUNT set "GIT_CONFIG_COUNT=0"
set "GIT_CONFIG_KEY_%GIT_CONFIG_COUNT%=url.https://github.com/rcbailey12/voidsworn.insteadOf"
set "GIT_CONFIG_VALUE_%GIT_CONFIG_COUNT%=%ROOT%\repo-mirror.git"
set /a GIT_CONFIG_COUNT+=1 > nul
exit /b %ERRORLEVEL%

:slot_published
%COMMON% slot-codex-published "%R%" "%O%" "%BR%" "%PB%"
if errorlevel 1 echo WARNING: confirmed push could not be recorded in the local mirror; slot reset will keep unproven work >> "%O%\result.txt"
exit /b 0

:relayshots
setlocal
set "TMO_STEP=review picture relay"
call "%TP%tmo.bat" 300 powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%TP%relay_push.ps1" "codex-%BOARD%-%N%" "%O%\shots" results >> "%O%\result.txt" 2>&1
if errorlevel 1 echo review pictures not relayed, kept locally >> "%O%\result.txt"
endlocal
exit /b 0

:prepare_check_scratch
setlocal
rem Windows PowerShell can create its TEMP on startup. Give the helper the existing parent instead.
if defined PC_RUN_SCRATCH (
  set "TEMP=%PC_RUN_TEMP%"
  set "TMP=%PC_RUN_TEMP%"
  set "TMPDIR=%PC_RUN_TEMP%"
)
%COMMON% checks-scratch "%~1"
endlocal & exit /b %ERRORLEVEL%

:checks_only
if "%~2"=="" exit /b 2
set "COMMON=powershell -NoProfile -ExecutionPolicy Bypass -File "%TP%runner_common.ps1""
set "O=%~f2"
set "NODE_EXIT=14"
set "PARITY_EXIT=14"
> "%O%\check_exits.txt" echo.
> "%O%\checks_node.txt" echo.
%COMMON% checks-run "%O%" codex_issue.bat manual
if errorlevel 1 exit /b 14
for /f "usebackq tokens=1,2" %%I in ("%O%\check_exits.txt") do (
  set "NODE_EXIT=%%I"
  set "PARITY_EXIT=%%J"
)
echo checks: node exit %NODE_EXIT%, parity exit %PARITY_EXIT% >> "%O%\result.txt"
if "%NODE_EXIT%"=="0" if "%PARITY_EXIT%"=="0" exit /b 0
exit /b 1

:smoke
call :prepare_check_scratch "%O%" > "%O%\checks.txt" 2>&1
if errorlevel 1 (
  > "%O%\smoke_exit.txt" echo 1
  >> "%O%\result.txt" echo local smoke FAIL; full suite runs on GitHub
  exit /b 1
)
%COMMON% checks-run "%O%" codex_issue.bat
if errorlevel 1 exit /b 14
set /p SMOKE_EXIT=<"%O%\smoke_exit.txt"
if "%SMOKE_EXIT%"=="0" set "CHECKS_OK=1"
if "%SMOKE_EXIT%"=="2" set "CHECKS_OK=1"
exit /b 0

:agent_smoke
if not defined PC_RUN_SCRATCH exit /b 125
if /i not "%APPDATA%"=="%PC_RUN_SCRATCH%\agent-profile" exit /b 125
if /i not "%LOCALAPPDATA%"=="%APPDATA%" exit /b 125
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0runner_common.ps1" smoke-checks "%O%"
exit /b %ERRORLEVEL%

:agent_checks
if not defined PC_RUN_SCRATCH exit /b 125
if /i not "%APPDATA%"=="%PC_RUN_SCRATCH%\agent-profile" exit /b 125
if /i not "%LOCALAPPDATA%"=="%APPDATA%" exit /b 125
rem Issue 1739: lane D hit the 3600 s total cap with checks still advancing. The suite also buffers a row's
rem output until that row finishes. Let its longest row (1800 s) reach its own cap before the idle watchdog fires.
set "CHECKS_PREV_IDLE=%TMO_IDLE_S%"
set "TMO_IDLE_S=1860"
call "%TP%tmo.bat" 5400 node contrib\opus\tools\run_all_checks.js >> "%O%\checks_node.txt" 2>&1
set "NODE_EXIT=%ERRORLEVEL%"
set "TMO_IDLE_S=%CHECKS_PREV_IDLE%"
call "%TP%tmo.bat" 1500 "%COMSPEC%" /c tools\pc\parity.bat nopause > "%O%\checks_parity.txt" 2>&1
set "PARITY_EXIT=%ERRORLEVEL%"
> "%O%\check_exits.txt" echo %NODE_EXIT% %PARITY_EXIT%
exit /b 0
