@echo off
rem Issue 3139 run 1 (Neon 3116 sec 3.2): the Meridian H10_23 death at the Sunward standard. The Board queues it with
rem reviewed 40-character commits:
rem   OPUS3139_DEATH.bat <head commit> <control commit> <bake receipt>
rem   head:    the 3139 branch head (has godot/fx/layers/meridian.gd and godot/bench/look_moments_3139.json)
rem   control: main before it
rem   receipt: path to the external bake receipt (meridian_event.json); may also be set in MERIDIAN_BAKE_RECEIPT
rem Head first, then control, on the installed hulls, every Godot start under the watchdog and its throwaway profile; a
rem picture job, so gpu_slots.js admits it beside others (no solo claim, RULEBOOK 3.4):
rem   look      look_bench rows bench/look_moments_3139.json: H10_23 dies by blast, stills at hit-to-wreck +0.1, +0.3,
rem             +0.6, +1.2, +2.0 s and a 5 s clip at 30 fps; V17_37 (Sunward) stills as the standard; cameras 170 and 26
rem             plus H10_23 stills at kill +2.3 to +4.5 s (the split lands about 2 s after a capital's kill, its flash about 0.3 s later)
rem Each clip row also becomes a 30 fps mp4 per camera (<side>\clips), encoded by the report script (Artoo on PR 3204):
rem node calls ffmpeg directly, since a frame pattern passed through "call" lost its percents (DEATH3139R1).
rem summary.md in the out folder: each side's rows, frames and clips side by side, any bench failure. Every row at both cameras
rem must exist on both sides and both sides must have measured the same installed fleet, or it says INCOMPLETE and the
rem job fails.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3139"
set "LABEL=3139"
set "TOOLS=godot node ffmpeg"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
set "BAKE_RECEIPT=%~3"
if not defined BAKE_RECEIPT if defined MERIDIAN_BAKE_RECEIPT set "BAKE_RECEIPT=%MERIDIAN_BAKE_RECEIPT:"=%"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
if not defined BAKE_RECEIPT (echo FAILED: pass the external bake receipt path as arg 3 or MERIDIAN_BAKE_RECEIPT & exit /b 2)
set "BAKE_RECEIPT_FULL="
for /f "usebackq delims=" %%R in (`powershell.exe -NoProfile -Command "$p = $env:BAKE_RECEIPT.Trim(); if ($p -and [System.IO.File]::Exists($p)) { [System.IO.Path]::GetFullPath($p) }"`) do set "BAKE_RECEIPT_FULL=%%R"
if defined BAKE_RECEIPT_FULL goto receipt_ok
echo FAILED: external bake receipt file not found: "%BAKE_RECEIPT%"
exit /b 2
:receipt_ok
set "BAKE_RECEIPT=%BAKE_RECEIPT_FULL%"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=H10_23 V17_37"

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

rem A side that stops early is recorded as a failure, and the other side still runs (Artoo on PR 3083).
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt")
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, (head only) rows and report copy, import, then the look rows.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (set "JW_CONTINUE=1" & call "%JW%" fail "could not make %O%" & exit /b 1)
rem Artoo on PR 3204 (DEATH3139R1 latched stop on the head's first failed step and threw away control and the summary):
rem the head stages the rows and the report before any watchdog step, and every watchdog step runs with JW_CONTINUE=1,
rem so a failed step still fails the job but the other side and a partial summary still run.
if /i not "%1"=="head" goto one_import
set "JW_CONTINUE=1"
if not exist "%OJ_REPO%\godot\bench\look_moments_3139.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3139.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3139.json" "%OJ_OUT%\look_moments_3139.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\death_3139_report.js" "%OJ_OUT%\death_3139_report.js" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
rem Issue 3503 (Artoo on PR 3204): require an external bake receipt and fail closed before import or control if sheets do not match.
set "JW_CONTINUE="
if not exist "%OJ_REPO%\tools\pc\jobs\check_meridian_registry.js" (call "%JW%" fail "head %2 has no tools/pc/jobs/check_meridian_registry.js" & exit /b 1)
set "JW_STEP=%1 meridian registry gate" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\check_meridian_registry.js" "%OJ_REPO%" --receipt "%BAKE_RECEIPT%" > "%O%\registry_gate.txt" 2>&1
if errorlevel 1 (call "%JW%" fail "head %2 failed meridian_death optix-full registry gate, see head\registry_gate.txt" & exit /b 1)
:one_import
set "JW_CONTINUE=1" & set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "JW_CONTINUE=1" & set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3139.json" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"SCRIPT ERROR" /c:"PILOT.draw: missing registry layer" "%O%\look.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script or missing-pilot error, see %1\script_errors.txt")
exit /b 0

rem ---- summary.md: every expected row and camera per side, the two sides' fleets. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\death_3139_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 900 "%JW_NODE%" "%OJ_OUT%\death_3139_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% "%JW_FFMPEG%" > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
