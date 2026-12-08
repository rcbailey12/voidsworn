@echo off
rem Issue 3062 (R554 items 2 and 8): the landmark light, the approved post effects and the gas wisp test. The Board queues
rem it with reviewed 40-character commits:
rem   OPUS3062_LIGHT.bat <head commit> <control commit>
rem   head:    PR 3089's head (has godot/bench/look_moments_3062.json and render/test/landmark_light_probe.gd)
rem   control: main before the PR
rem Only the timing step runs under PC_GPU_MODE=solo (issue 3182 lint); every Godot start under the watchdog and its throwaway profile. Head first:
rem   probe        render/test/landmark_light_probe.gd (key, fill and rim per board type; pass line "landmark light probe: PASS")
rem   look_light   look_bench rows bench/look_moments_3062.json: V16_37 and I15_11 held on the dead-star and the planet
rem                board, cameras 170 and 26
rem   look_gas     look_bench rows bench/look_moments_3062_gas.json: the same ships inside nebula gas, twice:
rem                VS_GAS_WISPS=0 (today's crisp cut) into head_wisps_off and VS_GAS_WISPS=1 into head_wisps_on
rem   postfx       battle_post_fx_bench.gd --treat <effect>, one run per effect (LUT, DOF, SSR, SHOCKWAVE, LENSING,
rem                DECALS, WISPS): every sheet is that effect off (left) and on (right)
rem   timing       battle_post_fx_bench.gd --timing: one solo GPU timing per effect against two baselines, then the
rem                render caps lifted (SSR every faction, SSR 64 steps, pearl glow uncapped, sun shadow atlas 8192) and
rem                every default on together, each with its VRAM; summary.md marks each GPU render p95 against 12.5 ms
rem                and VRAM against 16 GB (GPU render time only, not total frame time: that is the #3087 stress run)
rem   black_boxes  issue 3020's last five Neon boxes (pc-out-3020r5 neon_boxes.txt): look_bench --part fleet --fleet-cams 26
rem                --battle-grade on the world sky (head draws only C14s_23 and O1_37; a control without the filter draws the
rem                whole fleet, same frames), then bench/black_box_share.gd prints the pure-black share per box
rem   stations     look_bench --part props: the station_T2 items ST1 to ST5 at cameras 170 and 26 (Ryan's shot 8, black
rem                blotches on station_T2; Neon blocker 8), control vs head
rem Then control (same rows files, copied from the head before the slot moves): look_light, look_gas, black_boxes and
rem stations.
rem Every step's return code goes to returns.txt; a failed step is recorded and later steps still run. summary.md in
rem the out folder says COMPLETE only when every expected picture and timing mode exists on every side (else INCOMPLETE).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3062"
set "LABEL=3062"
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

set "LB=--rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn"
set "PFX=--rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/battle_post_fx_bench.tscn"
call :one head %PIN_HEAD%
call :one control %PIN_CONTROL%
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
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 import"
if not "%RC%"=="0" exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="head" goto one_look
if not exist "%OJ_REPO%\godot\bench\look_moments_3062.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3062.json" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3062.json" "%OJ_OUT%\look_moments_3062.json" > nul
copy /y "%OJ_REPO%\godot\bench\look_moments_3062_gas.json" "%OJ_OUT%\look_moments_3062_gas.json" > nul
copy /y "%OJ_REPO%\tools\pc\jobs\light_3062_report.js" "%OJ_OUT%\light_3062_report.js" > nul
set "JW_STEP=head probe" & set "JW_CONTINUE=1" & call "%JW%" run 1200 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://render/test/landmark_light_probe.gd > "%O%\probe.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head probe"
:one_look
set "JW_STEP=%1 look light" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\look_light\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%O%\look_light" --part moments --moments "%OJ_OUT%\look_moments_3062.json" --commit %2 > "%O%\look_light.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 look light"
call :boxes %1 %2
set "JW_STEP=%1 stations" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\props\props" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%O%\props" --part props --commit %2 > "%O%\props.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 stations"
if /i "%1"=="head" goto one_gas_head
set "JW_STEP=%1 look gas" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\look_gas\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%O%\look_gas" --part moments --moments "%OJ_OUT%\look_moments_3062_gas.json" --commit %2 > "%O%\look_gas.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "%1 look gas"
goto one_errors
:one_gas_head
set "VS_GAS_WISPS=0"
set "JW_STEP=head look gas wisps off" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\head_wisps_off\look_gas\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%OJ_OUT%\head_wisps_off\look_gas" --part moments --moments "%OJ_OUT%\look_moments_3062_gas.json" --commit %2 > "%O%\look_gas_off.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head look gas wisps off"
set "VS_GAS_WISPS=1"
set "JW_STEP=head look gas wisps on" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\head_wisps_on\look_gas\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" %LB% -- --out "%OJ_OUT%\head_wisps_on\look_gas" --part moments --moments "%OJ_OUT%\look_moments_3062_gas.json" --commit %2 > "%O%\look_gas_on.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head look gas wisps on"
set "VS_GAS_WISPS="
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
for %%F in (LUT DOF SSR SHOCKWAVE LENSING DECALS WISPS) do call :postfx %%F %2
rem issue 3182 lint: only the timing step claims the GPU solo (frame-time measurement, RULEBOOK 3.4)
set "PC_GPU_MODE=solo"
set "JW_STEP=head timing" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\timing\1779_timing.json" & call "%JW%" run 7200 "%JW_GODOT%" --path "%OJ_REPO%\godot" %PFX% -- --out "%O%\timing" --timing > "%O%\timing.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "head timing"
set "PC_GPU_MODE="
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

rem ---- every step's return code, nonzero ones included
:rc
>> "%OJ_OUT%\returns.txt" echo %~1 rc=%RC%
exit /b 0

rem ---- summary.md: returns, probe lines, every expected row per side, effect sheets, timing; INCOMPLETE if any is missing
:report
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\light_3062_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
set "RC=%ERRORLEVEL%" & call :rc "summary"
exit /b 0
