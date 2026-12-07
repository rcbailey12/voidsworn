@echo off
rem Issue 3066 (R554 item 6): gentle turns flown as one curve, control vs head. The Board queues it with reviewed commits:
rem   OPUS3066_TURNS.bat <head commit> <control commit>
rem   head:    PR 3073's head (has godot/bench/turn_clip_3066.gd and tools/pc/jobs/turns_3066_report.js)
rem   control: main without the PR (the clip script is copied into the control checkout, which lacks it)
rem Each side, on the installed hulls, under the watchdog (no solo claim: the fixed 60 Hz clock makes no timing claim): one windowed Godot run of
rem turn_clip_3066.gd, 1920x1080 at a fixed 60 Hz clock, on the battle board with the battle's world (Hollow Sun sky) and
rem the effects on. Routes (Neon's spec on run 1): the Sunward cruiser V16_37 on start60, end60, both60, one_hex60 and
rem bend90, the Sunward battleship V17_37 on bend60_mid_bb, and references that should match main (Board, Dec 6: the
rem cruiser's bend60_mid, bend120 and reverse); 9 s after the order (longer if a glide still flies), cameras
rem 170 (fixed on the route) and 26 (following the hull), frames every 1/30 s with a stamped label (side, route, hull,
rem camera, time). The same idle seed and RNG seed on both sides.
rem Then summary.md (turns_3066_report.js): a side-by-side mp4 per route and camera (control left, head right, even sizes
rem for libx264), stills at the opening swing, the middle and the settled end at both cameras, and each side's numbers.
rem INCOMPLETE (the job fails) if a frame folder or clip is missing, a hull drew as a placeholder, a glide never ended, or
rem any changed route's head motion equals control's exactly (the same digest); a reference that differs is reported.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3066"
set "LABEL=3066"
set "TOOLS=godot node ffmpeg"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=V16_37 V17_37"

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

rem A side that stops early is recorded as a failure, and the other side still runs (the OPUS3064 pattern).
set "PC_GPU_MODE="
call :one head %PIN_HEAD% HEAD
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt")
call :one control %PIN_CONTROL% CONTROL
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
set "PC_GPU_MODE="
call :report
call :keep_frames
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (head only) script and report copy, then the clip run.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
set "JW_STEP=%1 import" & set "JW_CONTINUE=1" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_script
if not exist "%OJ_REPO%\godot\bench\turn_clip_3066.gd" (call "%JW%" fail "head %2 has no godot/bench/turn_clip_3066.gd" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\turn_clip_3066.gd" "%OJ_OUT%\turn_clip_3066.gd" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the clip script into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\turns_3066_report.js" "%OJ_OUT%\turns_3066_report.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
:one_script
rem control lacks the clip script: the head's copy goes into its checkout (an untracked file the slot reset removes)
if /i "%1"=="head" goto one_clip
if not exist "%OJ_OUT%\turn_clip_3066.gd" (call "%JW%" fail "no clip script from the head side" & exit /b 1)
copy /y "%OJ_OUT%\turn_clip_3066.gd" "%OJ_REPO%\godot\bench\turn_clip_3066.gd" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the clip script into the control checkout" & exit /b 1)
:one_clip
set "SHA=%2"
set "TAG=%3 %SHA:~0,8%"
rem Artoo on 8eff9685: a side whose clip run fails or times out fails the job (JW_CONTINUE records it without the stop
rem latch), so the other side still checks out and runs and the summary still reports what each side left
set "JW_STEP=%1 turn clips" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\clips" & call "%JW%" run 7200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script res://bench/turn_clip_3066.gd -- --out "%O%\clips" --tag "%TAG%" > "%O%\clip.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"TURN3066_DONE" "%O%\clip.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the clip run did not finish, see %1\clip.txt")
findstr /l /c:"SCRIPT ERROR" "%O%\clip.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the clip run logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- summary.md, side-by-side clips and stills. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\turns_3066_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 1800 "%JW_NODE%" "%OJ_OUT%\turns_3066_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% "%JW_FFMPEG%" > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0

rem ---- Artoo on PR 3073 (r4: 41 min to relay 438 MB of raw frames; then on ed06169a: keep them inside the attempt, tracked).
rem Each side's clips\ folder is packed into <side>\clips.tar inside the same attempt. The relay already keeps any file over
rem 10 MB on the PC and lists it in skipped_over_10MB.txt (relay_push.ps1), so the tar stays with the attempt the janitor
rem proves and retains, while compare\ (mp4s and stills), the summary, identity records and status logs relay. The
rem folder is removed only after the tar lists exactly as many files as it holds; any failure keeps the folder (it then
rem relays as before) and says so in status.txt.
:keep_frames
for %%S in (head control) do if exist "%OJ_OUT%\%%S\clips" call :pack_side %%S
exit /b 0

:pack_side
set "PK_D=%OJ_OUT%\%1"
set "PK_TAR=%SystemRoot%\System32\tar.exe"
if not exist "%PK_TAR%" (call "%JW%" note "%1 raw frames not packed: no Windows tar; they relay as before" & exit /b 0)
set "JW_STEP=%1 pack raw frames" & set "JW_OPTIONAL=1" & call "%JW%" run 1800 "%PK_TAR%" -cf "%PK_D%\clips.tar" -C "%PK_D%" clips
if errorlevel 1 (call "%JW%" note "%1 raw frames not packed; they relay as before" & exit /b 0)
powershell -NoProfile -Command "$n = @(Get-ChildItem -LiteralPath (Join-Path $env:PK_D 'clips') -Recurse -File).Count; $t = @(& $env:PK_TAR -tf (Join-Path $env:PK_D 'clips.tar') | Where-Object { $_ -notmatch '/$' }).Count; if ($n -eq 0 -or $n -ne $t) { exit 1 }; Write-Output $n" > "%PK_D%\clips_tar_count.txt" 2>&1
if errorlevel 1 (call "%JW%" note "%1 raw frames: clips.tar does not list every file; the folder stays and relays as before" & exit /b 0)
rd /s /q "%PK_D%\clips"
if exist "%PK_D%\clips" (call "%JW%" note "%1 raw frames packed in %1\clips.tar, but the folder could not be removed; it relays as before" & exit /b 0)
set /p PK_N=<"%PK_D%\clips_tar_count.txt"
call "%JW%" note "%1 raw frames: %PK_N% files packed in %1\clips.tar, kept on the PC with this attempt (the relay lists it as over 10 MB)"
exit /b 0
