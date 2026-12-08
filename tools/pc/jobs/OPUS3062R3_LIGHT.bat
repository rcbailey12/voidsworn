@echo off
rem Issue 3062 run 3 (LIGHT3062R3): Neon's r2 look was FIX FIRST on three dark derelict rows at camera 26 (HK_corsair,
rem HK_voidsworn, WF1), the planet fill from under the board and the station_T2 decal. This is the narrow re-look of what
rem run 3 changed; the rest of r2 passed and is not re-run (no gas, no timing, no other effects). The Board queues it with
rem reviewed 40-character commits:
rem   OPUS3062R3_LIGHT.bat <head commit> <control commit>
rem   head:    PR 3089's run 3 head;   control: main
rem No timing, so no solo claim (each render books the GPU as a staged job does). Head: probe (fill direction per board type), look_light (planet rows),
rem black_boxes (issue 3020's five boxes; the front fill's energy and spec changed), stations and hulks (look_bench --part
rem props: ST1 to ST5, HK_*, HH1, WF1 at cameras 170 and 26), then postfx DECALS (station_T2 and asteroid, off vs on).
rem Control: look_light, black_boxes and props. Then hulk_boxes: the dark share (max RGB at most 4) in Neon's r2 boxes on
rem both sides, and the station decal's off-vs-on difference. summary.md says COMPLETE only when every expected picture
rem and number exists on every side, and PASS per hulk row when head is within 1.5x of control.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3062r3"
set "LABEL=3062r3"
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

set "PC_GPU_MODE="
set "LB=--rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn"
set "PFX=--rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/battle_post_fx_bench.tscn"
call :one head %PIN_HEAD%
call :one control %PIN_CONTROL%
set "PC_GPU_MODE="
call :hulk_boxes
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships (the slot's fleet, verified once per side), import, then its steps.
:one
call "%HEAD%" checkout %1 %2
set "RC=%ERRORLEVEL%" & call :rc "%1 checkout"
if not "%RC%"=="0" exit /b 1
call "%HEAD%" ships
set "RC=%ERRORLEVEL%" & call :rc "%1 ships"
if not "%RC%"=="0" exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 import"
if not "%RC%"=="0" exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_look
if not exist "%OJ_REPO%\godot\bench\look_moments_3062.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3062.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3062.json" "%OJ_OUT%\look_moments_3062.json" > nul
copy /y "%OJ_REPO%\tools\pc\jobs\light_3062r3_report.js" "%OJ_OUT%\light_3062r3_report.js" > nul
copy /y "%OJ_REPO%\godot\bench\pane_diff.gd" "%OJ_OUT%\pane_diff.gd" > nul
set "JW_STEP=head probe" & set "JW_CONTINUE=1" & call "%JW%" run 1200 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://render/test/landmark_light_probe.gd > "%O%\probe.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head probe"
:one_look
set "JW_STEP=%1 look light" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\look_light\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%O%\look_light" --part moments --moments "%OJ_OUT%\look_moments_3062.json" --commit %2 > "%O%\look_light.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 look light"
call :boxes %1 %2
set "JW_STEP=%1 stations" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\props\props" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%O%\props" --part props --commit %2 > "%O%\props.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 stations"
if /i not "%1"=="head" goto one_errors
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
call :postfx DECALS %2
set "TMO_FATAL_PATTERN="
:one_errors
findstr /l /c:"SCRIPT ERROR" "%O%\*.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: a run logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- the five Neon boxes: the world-sky fleet frames at camera 26, then the pure-black share in each box. The measuring
rem script runs from the head's copy in OJ_OUT (a control commit may not have it).
:boxes
set "JW_STEP=%1 fleet c26" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\fleet_c26\fleet\world" & call "%JW%" run 5400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\fleet_c26" --part fleet --fleet-cams 26 --fleet-skies world --fleet-codes C14s_23,O1_37 --battle-grade --commit %2 > "%O%\fleet_c26.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 fleet c26"
if /i "%1"=="head" copy /y "%OJ_REPO%\godot\bench\black_box_share.gd" "%OJ_OUT%\black_box_share.gd" > nul
set "FW=%O%\fleet_c26\fleet\world"
set "F_C14="
set "F_O1="
for %%I in ("%FW%\*_C14s_23__c26.png") do set "F_C14=%%~fI"
for %%I in ("%FW%\*_O1_37__c26.png") do set "F_O1=%%~fI"
if not defined F_C14 set "F_C14=%FW%\missing_C14s_23__c26.png"
if not defined F_O1 set "F_O1=%FW%\missing_O1_37__c26.png"
set "JW_STEP=%1 black boxes C14s_23" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\black_box_share.gd" -- "%F_C14%" C14s_23_nozzle_cone:575:530:612:585 C14s_23_fluted_nozzle_core:578:538:608:578 > "%O%\black_boxes_C14s_23.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 black boxes C14s_23"
set "JW_STEP=%1 black boxes O1_37" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\black_box_share.gd" -- "%F_O1%" O1_37_upper_left_overhang_fold:450:415:690:510 O1_37_lower_right_metal_groove:1260:680:1380:850 O1_37_upper_right_bay:1490:360:1630:440 > "%O%\black_boxes_O1_37.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 black boxes O1_37"
exit /b 0

rem ---- one post effect, off (left) and on (right) on every 1779 sheet
:postfx
set "JW_STEP=head postfx %1" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\postfx\%1\1779_capital_death.png" & call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" %PFX% -- --out "%O%\postfx\%1" --treat %1 > "%O%\postfx_%1.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head postfx %1"
exit /b 0

rem ---- Neon r2's dark derelict boxes (props, 1280x720, camera 26) on both sides, and the station decal off vs on (head)
:hulk_boxes
for %%S in (head control) do call :hulk_side %%S
set "JW_STEP=decal diff" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\pane_diff.gd" -- "%OJ_OUT%\head\postfx\DECALS\1779_station_T2.png" 640 station_cylinder:200:75:420:235 > "%OJ_OUT%\head\decal_diff.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "decal diff"
exit /b 0
:hulk_side
set "PP=%OJ_OUT%\%1\props\props"
set "JW_STEP=%1 hulk boxes" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\black_box_share.gd" -- "%PP%\HK_corsair_new__c26.png" max:4 HK_corsair_hulk:280:200:850:390 HK_corsair_aft:265:140:560:360 > "%OJ_OUT%\%1\hulk_boxes_corsair.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 hulk boxes corsair"
set "JW_STEP=%1 hulk boxes" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\black_box_share.gd" -- "%PP%\HK_voidsworn_new__c26.png" max:4 HK_voidsworn_hulk:320:220:800:340 > "%OJ_OUT%\%1\hulk_boxes_voidsworn.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 hulk boxes voidsworn"
set "JW_STEP=%1 hulk boxes" & set "JW_CONTINUE=1" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script "%OJ_OUT%\black_box_share.gd" -- "%PP%\WF1_wreck_field_new__c26.png" max:4 WF1_left_hulk:10:180:460:380 > "%OJ_OUT%\%1\hulk_boxes_wf1.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 hulk boxes wf1"
exit /b 0

rem ---- every step's return code, nonzero ones included
:rc
>> "%OJ_OUT%\returns.txt" echo %~1 rc=%RC%
exit /b 0

rem ---- summary.md: returns, probe lines, every expected row per side, hulk boxes, decal difference; INCOMPLETE if any is missing
:report
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\light_3062r3_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "summary"
exit /b 0
