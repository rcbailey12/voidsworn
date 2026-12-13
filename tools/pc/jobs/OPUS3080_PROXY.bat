@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3080 (Bet D): the destruct stand-in on the installed I15_11 (858k triangles) and V16_37. The Board queues it with
rem reviewed 40-character commits:
rem   OPUS3080_PROXY.bat <head commit> <control commit>
rem   head:    this PR's head (has godot/fx/fx_destruct_proxy.gd, godot/bench/destruct_canon*.gd, destruct_proxy_frames.gd,
rem            godot/bench/look_moments_3080.json and tools/pc/jobs/proxy_3080_report.js)
rem   control: main without the PR
rem Head first, on the installed hulls, every Godot start under the watchdog and its throwaway profile, staged queue
rem booking with shared GPU for look_bench and solo GPU only around destruct_proxy_frames.gd timing steps (issue 3182/3249/3297):
rem   probe        destruct_proxy_probe.gd: wound rebuild and death cut, stand-in off then on, worker times and the
rem                in-process "geometry MATCH" per hull (head\probe.txt)
rem   canon off/on destruct_canon_dump.gd with VS_DESTRUCT_PROXY=0, then default (head\canon_off.json, canon_on.json)
rem   frames       destruct_proxy_frames.gd in a 1920x1080 game window, vsync off (solo GPU): both hulls hit on the same frame,
rem                cold then warm twice, then death cuts per hull; time to wound on screen, worst main-thread frame ms and
rem                frames over 12.5 ms (head\frames_on.json, frames_off.json with VS_DESTRUCT_PROXY=0, frames_lanes.json with
rem                VS_DESTRUCT_LANES=1, the last for information only)
rem   look         look_bench rows bench/look_moments_3080.json (shared GPU): heavy hit (impact, wound +0.9 s, +25 s) and death
rem                (+0.6, +2.0, +8.0 s) on both hulls, cameras 170 and 26
rem Then control: the same canon dump, frames run and look rows, from the head's copies of the scripts and rows file in the
rem out folder (the scripts run from there, so the control checkout is never edited).
rem summary.md: probe lines, geometry tables (stand-in on vs off must be identical; against main only the cut lips may
rem differ, the shared-edge owner rule), the frame and per-hull 12.5 ms gate tables, both sides' look rows, every step's
rem return code. ARTIFACTS COMPLETE vs INCOMPLETE and FRAME_GATE_12_5MS PASS vs FAIL are reported separately (exit 1 or 2).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3080"
set "LABEL=3080"
set "TOOLS=godot node"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=I15_11 V16_37"

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if not defined HEAD if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

rem A side that stops early is recorded as a failure, and the other side still runs (as OPUS3064_DEBRIS.bat).
rem Issue 3182/3249/3297: solo only around destruct_proxy_frames.gd timing steps; import, probe, canon and look rows share.
set "PC_GPU_MODE="
set "VS_DESTRUCT_PROXY="
set "VS_DESTRUCT_LANES="
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt")
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
set "PC_GPU_MODE="
set "PROXY_GATE_EXIT="
set "PRIOR_FAILED=%JW_FAILED%"
call :report
call "%HEAD%" tail
set "TAIL_RC=%ERRORLEVEL%"
if "%TAIL_RC%"=="129" exit /b 129
if "%TAIL_RC%"=="126" exit /b 126
if "%TAIL_RC%"=="127" exit /b 127
if "%TAIL_RC%"=="128" exit /b 128
if "%PROXY_GATE_EXIT%"=="2" if not defined PRIOR_FAILED if "%TAIL_RC%"=="1" (
  findstr /l /c:"Ryan's real options unchanged" "%OJ_ST%" > nul 2>&1
  if not errorlevel 1 exit /b 2
)
exit /b %TAIL_RC%

rem ---- one pinned commit: checkout, ships, import, (head only) the probe and the copies, then canon, frames and look.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
set "GEN=%OJ_REPO%\godot\gen"
set "SCR=%OJ_OUT%\scripts"
rem Godot reads the copied scripts by an absolute path with forward slashes
set "SCRF=%SCR:\=/%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
call :rc "%O%" "import"
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_side
if not exist "%SCR%" mkdir "%SCR%"
for %%F in (godot\bench\destruct_canon.gd godot\bench\destruct_canon_dump.gd godot\bench\destruct_proxy_frames.gd) do (
  copy /y "%OJ_REPO%\%%F" "%SCR%\" > nul
  if errorlevel 1 (call "%JW%" fail "head %2 has no %%F" & exit /b 1)
)
copy /y "%OJ_REPO%\godot\bench\look_moments_3080.json" "%OJ_OUT%\look_moments_3080.json" > nul
if errorlevel 1 (call "%JW%" fail "head %2 has no godot/bench/look_moments_3080.json" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\proxy_3080_report.js" "%OJ_OUT%\proxy_3080_report.js" > nul
if errorlevel 1 (call "%JW%" fail "head %2 has no tools/pc/jobs/proxy_3080_report.js" & exit /b 1)
set "JW_STEP=head probe" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\probe.txt" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://bench/destruct_proxy_probe.gd -- "%GEN%" I15_11 V16_37 > "%O%\probe.txt" 2>&1
call :rc "%O%" "probe"
set "VS_DESTRUCT_PROXY=0"
set "JW_STEP=head canon stand-in off" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\canon_off.json" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%SCRF%/destruct_canon_dump.gd" -- "%O%\canon_off.json" "%GEN%" I15_11 V16_37 > "%O%\canon_off.txt" 2>&1
call :rc "%O%" "canon stand-in off"
set "VS_DESTRUCT_PROXY=0"
set "PC_GPU_MODE=solo"
set "JW_STEP=head frames stand-in off" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\frames_off.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync --script "%SCRF%/destruct_proxy_frames.gd" -- "%O%\frames_off.json" "%GEN%" I15_11 V16_37 > "%O%\frames_off.txt" 2>&1
call :rc "%O%" "frames stand-in off"
set "VS_DESTRUCT_PROXY="
set "VS_DESTRUCT_LANES=1"
set "JW_STEP=head frames lanes" & set "JW_OPTIONAL=1" & set "JW_EXPECT=%O%\frames_lanes.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync --script "%SCRF%/destruct_proxy_frames.gd" -- "%O%\frames_lanes.json" "%GEN%" I15_11 V16_37 > "%O%\frames_lanes.txt" 2>&1
set "PC_GPU_MODE="
set "VS_DESTRUCT_LANES="
:one_side
rem the default run: the stand-in on for the head, the plain path for main
set "VS_DESTRUCT_PROXY="
set "CN=canon.json"
set "FR=frames.json"
if /i "%1"=="head" (set "CN=canon_on.json" & set "FR=frames_on.json")
set "JW_STEP=%1 canon" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\%CN%" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%SCRF%/destruct_canon_dump.gd" -- "%O%\%CN%" "%GEN%" I15_11 V16_37 > "%O%\canon.txt" 2>&1
call :rc "%O%" "canon"
set "PC_GPU_MODE=solo"
set "JW_STEP=%1 frames" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\%FR%" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync --script "%SCRF%/destruct_proxy_frames.gd" -- "%O%\%FR%" "%GEN%" I15_11 V16_37 > "%O%\frames.txt" 2>&1
call :rc "%O%" "frames"
set "PC_GPU_MODE="
set "JW_STEP=%1 look bench rows" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3080.json" --commit %2 > "%O%\look.txt" 2>&1
call :rc "%O%" "look bench rows"
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" "%O%\frames.txt" "%O%\canon.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: a run logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- record the last step's return code in <side>\rc.txt ("step code"); keeps the errorlevel for the caller
:rc
set "RCV=%ERRORLEVEL%"
>> "%~1\rc.txt" echo %~2 %RCV%
exit /b %RCV%

rem ---- summary.md: probe, geometry, frames, look rows, return codes, the two sides' fleets.
rem Exit codes from proxy_3080_report.js: 0 = COMPLETE + gate PASS, 2 = COMPLETE + gate FAIL, 1 = INCOMPLETE, >2 = error.
:report
set "REPORT_RC="
if not exist "%OJ_OUT%\proxy_3080_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\proxy_3080_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
set "REPORT_RC=%ERRORLEVEL%"
if "%REPORT_RC%"=="0" exit /b 0
if "%REPORT_RC%"=="1" goto report_incomplete
if "%REPORT_RC%"=="2" goto report_check_gate
goto report_error
:report_check_gate
if not exist "%OJ_OUT%\summary.md" goto report_error
powershell.exe -NoProfile -Command "$t = ((Get-Content -Raw -LiteralPath (Join-Path $env:OJ_OUT 'summary.md')) -replace '\r\n', [string][char]10); if ($t -cmatch '(?m)^## Verdict\n\n- ARTIFACTS: COMPLETE\n- FRAME_GATE_12_5MS: FAIL(\n|$)') { exit 0 } else { exit 1 }" > nul 2>&1
if errorlevel 1 goto report_error
set "PROXY_GATE_EXIT=2"
set "JW_CONTINUE=1" & call "%JW%" fail "summary: ARTIFACTS COMPLETE, FRAME_GATE_12_5MS FAIL, see summary.md"
exit /b 2
:report_incomplete
set "JW_CONTINUE=1" & call "%JW%" fail "summary: ARTIFACTS INCOMPLETE, see summary.md"
exit /b 1
:report_error
set "JW_CONTINUE=1" & call "%JW%" fail "summary: report runner error exit %REPORT_RC%, see summary_console.txt"
exit /b 1
