@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3068 (R554): the graphics slice's before/after packet. The Board queues it with reviewed 40-character commits:
rem   OPUS3068_SLICE.bat <control commit> [slice commit]
rem   control: main (any commit that has godot/bench/slice_vigil_prism.gd, so this PR's head or later main)
rem   slice:   main once the slice PRs land (omit it for a control-only run)
rem Per commit, on the same installed hulls, each Godot start under the watchdog with its throwaway profile:
rem   beats_solo    the seven beats at cameras 170 and 26 (Vigil V16_37 vs Prism I15_11 on the dead-star board)
rem   beats_crowd   the same beats with the 18 background ships firing and the two capital deaths
rem   look          look_bench rows: both ships intact, stage 2 wound, stage 4 breach, wreck +2 s, cameras 170 and 26
rem   silhouette    each hull broadside at camera 170, Godot (the built ship view) against Blender (paint_sheet.py
rem                 cam170 on the installed glb), both as raw masks, then a headless overlay with the lengths in pixels
rem                 (Neon gate 2, within 3 percent; a silhouette cut by the crop is not measured)
rem   timing_1080   5 battles in one launch (1 cold, 4 warm), 30 s each, 20 ships, GPU solo: p99, worst, first use,
rem                 load, flash counter, RSS, texture and buffer memory; VS_LOAD_CLOCK keeps the load clock line when the
rem                 battle accepts its first order (issue 3010)
rem   timing_2160   the same with the 3D scene at 3840x2160 (scaling 2.0)
rem With both commits: compare_solo and compare_crowd, control left and slice right, one picture a beat and camera.
rem Every number is a target to measure (godot/bench/slice_vigil_prism_targets.json), never a claim.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3068"
set "LABEL=3068"
set "TOOLS=godot blender"
set "PIN_CONTROL=%~1"
set "PIN_SLICE=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character control commit & exit /b 2)
if defined PIN_SLICE powershell.exe -NoProfile -Command "if ($env:PIN_SLICE -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: the slice commit must be 40 characters & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=V16_37 I15_11"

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

call :one control %PIN_CONTROL%
if defined PIN_SLICE call :one slice %PIN_SLICE%
if defined PIN_SLICE call :compare solo
if defined PIN_SLICE call :compare crowd
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, then the packet. Every Godot start goes through job_wrap.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "R_%1=%OJ_REPO%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if not exist "%OJ_REPO%\godot\bench\slice_vigil_prism.gd" (call "%JW%" fail "%1 commit %2 has no godot/bench/slice_vigil_prism.gd" & exit /b 1)
set "SCENE=res://bench/slice_vigil_prism.tscn"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "JW_STEP=%1 beats solo" & set "JW_EXPECT=%O%\beats_solo\sheet_c170.png" & call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part beats --out "%O%\beats_solo" --commit %2 > "%O%\beats_solo.txt" 2>&1
if errorlevel 1 exit /b 1
set "JW_STEP=%1 beats crowd" & set "JW_EXPECT=%O%\beats_crowd\sheet_c170.png" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part beats --crowd --out "%O%\beats_crowd" --commit %2 > "%O%\beats_crowd.txt" 2>&1
if errorlevel 1 exit /b 1
set "TMO_FATAL_PATTERN="
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 5400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments res://bench/look_moments_slice_vigil_prism.json --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "JW_STEP=%1 silhouette godot" & set "JW_EXPECT=%O%\silhouette\silhouette_godot.json" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part silhouette --out "%O%" --commit %2 > "%O%\silhouette_godot.txt" 2>&1
if errorlevel 1 exit /b 1
rem A length outside the 3 percent bar is a measured result, not a failure; the step fails only when nothing was measured.
set "JW_STEP=%1 silhouette blender" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\silhouette\silhouette_blender.json" & call "%JW%" run 1200 "%JW_BLENDER%" -b --factory-startup --python-exit-code 1 -P "%OJ_REPO%\tools\pc\jobs\slice_cam170_silhouette.py" -- "%O%\silhouette" "%OJ_REPO%\godot\assets\ships" %2 > "%O%\silhouette_blender.txt" 2>&1
set "JW_STEP=%1 silhouette overlay" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\silhouette\silhouette_c170.md" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" %SCENE% -- --part silhouette_overlay --out "%O%" > "%O%\silhouette_overlay.txt" 2>&1
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
rem PC_GPU_SOLO_WHY=measures first-use hitches, frame times and five consecutive battles on the kept stage
set "PC_GPU_MODE=solo"
set "VS_LOAD_CLOCK=%O%\load_clock_1080.jsonl"
set "JW_STEP=%1 timing 1080" & set "JW_EXPECT=%O%\timing\slice_timing_1080.md" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part timing --res 1080 --out "%O%\timing" --commit %2 > "%O%\timing_1080.txt" 2>&1
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (set "PC_GPU_MODE=" & set "VS_LOAD_CLOCK=" & set "TMO_FATAL_PATTERN=" & exit /b 1)
set "VS_LOAD_CLOCK=%O%\load_clock_2160.jsonl"
set "JW_STEP=%1 timing 2160" & set "JW_EXPECT=%O%\timing\slice_timing_2160.md" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part timing --res 2160 --out "%O%\timing" --commit %2 > "%O%\timing_2160.txt" 2>&1
set "RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "VS_LOAD_CLOCK="
set "TMO_FATAL_PATTERN="
if not "%RC%"=="0" exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\beats_solo.txt" "%O%\beats_crowd.txt" "%O%\timing_1080.txt" "%O%\timing_2160.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: a slice run logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- control left, slice right, one picture a beat and camera (from the slice checkout's bench)
:compare
set "O=%OJ_OUT%\compare_%1"
set "JW_STEP=compare %1" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\compare\8_wreck__c26.png" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%R_slice%\godot" res://bench/slice_vigil_prism.tscn -- --part compare --before "%OJ_OUT%\control\beats_%1" --after "%OJ_OUT%\slice\beats_%1" --out "%O%" > "%OJ_OUT%\compare_%1.txt" 2>&1
rem A missing or unreadable source frame fails the step above (exit 1); name it in status so the job reads INCOMPLETE.
if exist "%O%\compare\INCOMPLETE.txt" call "%JW%" note "compare %1 INCOMPLETE: source frames missing, see compare_%1\compare\INCOMPLETE.txt"
exit /b 0
