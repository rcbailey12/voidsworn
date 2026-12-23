@echo off
rem PC_GPU_QUEUE=staged 4 8
rem Issue 4387: Where Ryan Plays. The pictures and clips taken before a visual change goes to Ryan, at the cameras the
rem player uses. The Board queues it with one reviewed pull request head:
rem   where_ryan_plays.bat FULL_40_CHARACTER_COMMIT
rem Before any GPU step it needs the full commit, no PC_REAL_PROFILE, a gpu_go.txt that clears the GPU, a green All checks
rem and a review that passed at that commit. After a merge, give the pull request's last head, not the merge commit.
rem The shots are listed in godot/bench/where_ryan_plays.json. Each group is its own step: one that fails or hangs is marked
rem FAILED, the next still runs, and the packet names what is missing.
rem The packet is desk\ inside this run's own output folder: sheets, crops, clips and packet.json. Nothing is written to
rem Downloads\voidsworn_test\desk. Run it again, or on another commit, and it gets a new folder.
rem Look only: no frame timing and no GPU claim of its own. Every Godot start goes through job_wrap and tmo.bat, which
rem gives it a throwaway profile. Usage notes: godot/bench/README.md.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=where_ryan_plays"
set "LABEL=4387"
set "TOOLS=godot pil ffmpeg"
set "PIN_HEAD=%~1"
if defined PC_REAL_PROFILE (echo FAILED: PC_REAL_PROFILE is set. This job never runs on the real game profile & exit /b 2)
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -cnotmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head commit & exit /b 2)
if defined PC_GPU_QUEUE_MODE if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (echo FAILED: queue this job as PC_GPU_QUEUE=staged & exit /b 2)
if defined CODEX_SLOT_ATTEMPT (echo FAILED: queue this job by itself, not inside a Codex slot & exit /b 2)

set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
rem The twelve hulls of the shot list, then the escorts that share a battle with them.
set "OJ_NEED_HULLS=V18_51 V16_37 I8_37 D20_23 D22_23 H8_23 C14s_23 B22_11 V17_37 H10_23 C16s_23 I16_11 V15_37 V14_23 D21_23 D9_23"
rem Refuse on gpu_go.txt in the tool preflight, before a checkout or a GPU slot.
set "JW_CAPTURE_FIRST=1"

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
call :prepare
if errorlevel 1 goto tail

call :ships
for %%G in (sun_stills sun_clip flagships craft_trails stopped_wake one_shot_kill battle_end_kill) do call :group %%G
call :packet
:tail
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- the gate, then one pinned checkout. A failure here stops the job: there is nothing worth drawing.
:prepare
rem The gate runs from the installed tools beside the head, so the commit being judged never supplies its own judge.
set "PC_GPU_MODE=none"
set "JW_STEP=gate" & call "%JW%" run 300 "%JW_PIL%" "%OJ_HERE%where_ryan_plays_sheets.py" gate --commit %PIN_HEAD% > "%OJ_OUT%\gate.txt" 2>&1
if errorlevel 1 (type "%OJ_OUT%\gate.txt" & exit /b 1)
call "%HEAD%" checkout new %PIN_HEAD%
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
if not exist "%OJ_REPO%\godot\bench\where_ryan_plays.gd" (call "%JW%" fail "commit %PIN_HEAD% has no godot/bench/where_ryan_plays.gd" & exit /b 1)
set "LB_IMPORT_KEY=%PIN_HEAD%"
set "LB_IMPORT_STATE="
call "%OJ_HERE%look_bench_import.bat" "%OJ_REPO%\godot" "%OJ_OUT%\import.txt"
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "PC_GPU_MODE="
set "PICTURE_PYTHON=%JW_PIL%"
set "RAW=%OJ_OUT%\raw"
mkdir "%RAW%"
if errorlevel 1 (call "%JW%" fail "create the raw picture folder" & exit /b 1)
exit /b 0

rem ---- gpu_go.txt is read again before every group, so clearing it stops the job at the next one.
:cleared
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%OJ_HERE%..\capture_preflight.ps1" -Gpu >> "%OJ_ST%" 2>&1
if not errorlevel 1 exit /b 0
set "JW_CONTINUE=1" & call "%JW%" fail "%~1 not drawn, the GPU is no longer cleared"
exit /b 1

rem ---- the eight ships at cameras 26, 60 and 170, on the look bench
:ships
call :cleared ships
if errorlevel 1 exit /b 0
set "JW_STEP=ships" & set "JW_CONTINUE=1" & set "JW_EXPECT=%RAW%\ships\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%RAW%\ships" --part fleet --fleet-skies world --fleet-cams 26,60,170 --fleet-codes V18_51,V16_37,I8_37,D20_23,D22_23,H8_23,C14s_23,B22_11 --commit %PIN_HEAD% > "%OJ_OUT%\ships.txt" 2>&1
call :finished ships "LOOK_BENCH_DONE"
exit /b 0

rem ---- one group of where_ryan_plays.json, in its own Godot
:group
call :cleared %1
if errorlevel 1 exit /b 0
set "JW_STEP=%~1" & set "JW_CONTINUE=1" & set "JW_EXPECT=%RAW%\%~1\receipt.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script res://bench/where_ryan_plays.gd -- --group %~1 --out "%RAW%" --commit %PIN_HEAD% > "%OJ_OUT%\%~1.txt" 2>&1
call :finished %1 "WHERE_RYAN_PLAYS_DONE %~1"
exit /b 0

rem ---- the script's own last word, and no script or shader error in its log
:finished
findstr /l /c:%2 "%OJ_OUT%\%~1.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%~1 did not finish, see %~1.txt")
findstr /l /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%OJ_OUT%\%~1.txt" >> "%OJ_OUT%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%~1 logged a script or shader error, see script_errors.txt")
exit /b 0

rem ---- sheets, crops, clips and packet.json from whatever was drawn. Exit 1 is an incomplete packet, 3 a sheet over 720.
:packet
set "PC_GPU_MODE=none"
set "MAKE=%OJ_REPO%\tools\pc\jobs\where_ryan_plays_sheets.py"
set "JW_STEP=packet" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\desk\packet.json" & call "%JW%" run 1800 "%JW_PIL%" "%MAKE%" build --raw "%RAW%" --out "%OJ_OUT%" --commit %PIN_HEAD% --ffmpeg "%JW_FFMPEG%" > "%OJ_OUT%\packet.txt" 2>&1
set "JW_STEP=packet check" & set "JW_CONTINUE=1" & call "%JW%" run 600 "%JW_PIL%" "%MAKE%" check --out "%OJ_OUT%" >> "%OJ_OUT%\packet.txt" 2>&1
type "%OJ_OUT%\packet.txt"
exit /b 0
