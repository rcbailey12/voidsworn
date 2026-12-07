@echo off
rem Issue 3157 (R474 redo): ship idle motion clips, off against on, one capital per faction. Clips only: idle motion stays
rem off by default in the game. The Board queues it with the reviewed head and, to run in stages, a faction list:
rem   OPUS3157_IDLE.bat <40-character commit> [hegemony+voidsworn+corsair+ithar+deathless+chorus]
rem (joined with +, since cmd splits arguments at commas)
rem Each faction runs as its own clip step (run 6), so a long run never holds one step for an hour (Artoo 7471259335). No
rem solo GPU claim: these are look clips, not frame timing (fleet timing is its own job, fx/test/idle_motion_probe.gd).
rem One pinned checkout on the installed hulls, under the watchdog: one windowed Godot run per faction of
rem godot/bench/idle_clip_3157.gd, 1920x1080 at a fixed 60 Hz clock, on the battle board with the battle's world (Hollow
rem Sun sky) and the effects on. Hulls: Meridian H10_23, Sunward V17_37, Hullbreaker C16s_23, Glasswright I16_11, Eclipse
rem D22_23, Chorus B22_11, each parked 10 s at cameras 170 and 26 with VS_IDLE_MOTION=0 (today) then 1 (this issue), the
rem same seeds. A stage with deathless adds the control row: the Eclipse cruiser D21_23 turning and sidestepping with idle
rem off (the shared RCS ring jet fixed in this issue). Then summary.md (idle_3157_report.js), written even after a
rem timeout: an off-vs-on mp4 per faction and camera, the on clip alone, stills at 2, 5 and 8 s, the numbers (move, roll,
rem pitch, yaw, heave, jets, trims from authored nozzles, lamp fixtures), and the exact rerun line for any missing pair.
rem INCOMPLETE (the job fails) if a frame folder or clip is missing, a hull drew as a placeholder, or on equals off.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3157"
set "LABEL=3157"
set "TOOLS=godot node ffmpeg"
set "PIN_HEAD=%~1"
set "FACS=%~2"
if not defined FACS set "FACS=hegemony+voidsworn+corsair+ithar+deathless+chorus"
powershell.exe -NoProfile -Command "if ($env:FACS -notmatch '^(hegemony|voidsworn|corsair|ithar|deathless|chorus)([+](hegemony|voidsworn|corsair|ithar|deathless|chorus))*$') { exit 2 }"
if errorlevel 1 (echo FAILED: the faction list is faction ids joined with + & exit /b 2)
set "CONTROL_ARG="
powershell.exe -NoProfile -Command "if ($env:FACS -match 'deathless') { exit 0 } else { exit 1 }"
if not errorlevel 1 set "CONTROL_ARG=--control"
rem Run 6 (Neon idle r5 item 3: r4 ran four factions in one 60 min step and timed out): every faction is its own clip step
rem with its own ceiling, one after another on the same checkout and the same shared GPU slot (no solo claim). A faction is
rem four clips (about 15 min on the PC, r4: 16 rows in 60 min) plus 10 min to start: 1800 s; the Eclipse step adds 600 s
rem for the control row. A step that fails or times out stays FAILED and the next faction still runs.
set "CLIP_CAP=1800"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head commit & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=H10_23 V17_37 C16s_23 I16_11 D22_23 B22_11 D21_23"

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

call :one
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "the clip side %PIN_HEAD% stopped early, see status.txt")
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout new %PIN_HEAD%
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "JW_STEP=import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%OJ_OUT%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if not exist "%OJ_REPO%\godot\bench\idle_clip_3157.gd" (call "%JW%" fail "head %PIN_HEAD% has no godot/bench/idle_clip_3157.gd" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\idle_3157_report.js" "%OJ_OUT%\idle_3157_report.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
set "SHA=%PIN_HEAD%"
set "TAG=HEAD %SHA:~0,8%"
rem Fail but continue (PR 3073's pattern; Artoo 7481978148): a clip step that times out or errors stays FAILED, and the
rem next faction, the checks and the report below still run, so summary.md names the rows made and the rerun line for the rest.
if exist "%OJ_OUT%\clip.txt" del /q "%OJ_OUT%\clip.txt"
type nul > "%OJ_OUT%\script_errors.txt"
for %%f in (%FACS:+= %) do call :clip %%f
exit /b 0

rem ---- one faction's off and on clips at both cameras (and the Eclipse control row), its own step and ceiling
:clip
set "FAC=%~1"
set "CAP=%CLIP_CAP%"
set "CTRL="
if "%FAC%"=="deathless" (set "CAP=2400" & set "CTRL=%CONTROL_ARG%")
set "JW_STEP=idle clips %FAC%" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\clips" & call "%JW%" run %CAP% "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script res://bench/idle_clip_3157.gd -- --out "%OJ_OUT%\clips" --tag "%TAG%" --facs %FAC% %CTRL% > "%OJ_OUT%\clip_%FAC%.txt" 2>&1
type "%OJ_OUT%\clip_%FAC%.txt" >> "%OJ_OUT%\clip.txt"
findstr /l /c:"IDLE3157_DONE" "%OJ_OUT%\clip_%FAC%.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "the %FAC% clip step did not finish, see clip_%FAC%.txt")
findstr /l /c:"SCRIPT ERROR" "%OJ_OUT%\clip_%FAC%.txt" >> "%OJ_OUT%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "the %FAC% clip step logged a script error, see script_errors.txt")
exit /b 0

rem ---- summary.md, off-vs-on clips and stills. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\idle_3157_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the clip side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 1800 "%JW_NODE%" "%OJ_OUT%\idle_3157_report.js" "%OJ_OUT%" %PIN_HEAD% "%JW_FFMPEG%" %FACS% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
