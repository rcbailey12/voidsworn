@echo off
rem Issue 2419, layered_effects_plan.md step 1 (r b: the look clips are collected from the bench's suffixed run folder,
rem checked against the pin, as OPUS2436_BAKE3.bat does; Artoo). Replaces OPUS2419_STEP1.bat, which was never run.
rem the acceptance run for switching the layered effects on. One pinned main
rem commit, switch off (VS_LAYER_SPLIT unset) against all layers on (VS_LAYER_SPLIT=all); the switch is the only
rem difference. Built from tools/pc/jobs/opus_job_template.bat. Run in a quiet GPU window (frame times claim the GPU solo).
rem
rem Steps, in order (each Godot start through job_wrap; a failed step is reported and the later steps still run):
rem   1. faction_death_style_check headless, all layers on: a booked core draws bright, a refused core draws calm (PR 2451).
rem   2. Timing, GPU solo: the #207 scene (bench/scene_gate.tscn, 20 ships, engagement camera, measuring mode), modes
rem      base, deaths and res_2160, 3 sessions each, --trace (late shaders, pipeline compiles, flash counter). OFF first as
rem      the baseline, then ALL. Out: out_new\gate_off, out_new\gate_all (scene_gate.json, trace_*.json, logs).
rem   3. The layered combat fixture: scene_gate --flash (three worst-case salvo waves inside one second over burning,
rem      damaged ships, then every squadron and an enemy capital killed at step 60, so the flash budget is full), OFF then
rem      ALL. flash.json has the screen flash count per second (WCAG 2.3.1), the effect flashes per rolling second summed
rem      over every layer, refusals, the layers that were on, and with the core layer on every core picture's lifetime and
rem      full-heat hold (RULEBOOK 6.4: 0.70 s and 0.25 s). Out: out_new\flash_off, out_new\flash_all.
rem   4. Shield flashes: fx/test/shield_fail_probe.gd PROBE_FLASH=1, ALL. Out: out_new\probe_flash_all.
rem   5. Real-hull look clips: look_bench.bat with bench/look_moments_layer_split_pc.json (Sunward death, Glasswright
rem      death, heavy hull hit; every frame at camera 170 and 26), OFF and ALL, each in its own bench home so the two
rem      runs of one commit never share a run folder. bench.json says which layers were on.
rem Grading is done from the relayed files by the 2419 thread against the step 1 gate (plan table): 1080p frame median
rem and 4K GPU median 12.5 ms or less, 1080p p99 no more than 1 ms worse than OFF, no new frame over 33 ms, late shaders
rem 0, no hang. The flash step itself fails unless flash.json's verdict passes: screen counters, at most 3 effect flashes in
rem any second, and on ALL at least one core picture seen with lifetime 0.70 s and heat hold 0.25 s or less (OFF: core n/a).
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2419step1b"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2419"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot pil"
rem ---- FILL 4 and 5: exact 40-character commits. PIN_NEW: the main commit with the step 1 bench PR (2419) merged. The job
rem fails closed while it is all zeros.
set "PIN_NEW=666b40eb3a278740f41ed24039283df18a8a8826"
set "PIN_OLD="
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_NEW -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_NEW is not a full 40-character commit: %PIN_NEW% & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
set "LBAT="
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat" set "LBAT=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not defined LBAT (echo FAILED: no look_bench.bat in tools_live & exit /b 2)
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call :one new %PIN_NEW%
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "JW_STEP=%1 import" & set "JW_EXPECT=%O%\import.txt" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if defined JW_STOP exit /b 1

rem ---- 1. the refused core check, all layers on (headless)
set "VS_LAYER_SPLIT=all"
set "JW_CONTINUE=1"
set "JW_STEP=%1 faction_death_style all" & set "JW_EXPECT=%O%\faction_death_style_all.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%G%" -s res://fx/test/faction_death_style_check.gd > "%O%\faction_death_style_all.txt" 2>&1
findstr /c:"FACTION_DEATH failures=0" "%O%\faction_death_style_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 faction_death_style with all layers: see faction_death_style_all.txt")
findstr /c:"a refused core draws calm" "%O%\faction_death_style_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 faction_death_style: the refused core check did not run")

rem ---- 2. timing, GPU solo, OFF first then ALL
call :gate %1 off ""
call :gate %1 all all

rem ---- 3. the layered combat fixture, OFF then ALL
call :flash %1 off ""
call :flash %1 all all

rem ---- 4. shield flashes, all layers on
set "VS_LAYER_SPLIT=all"
set "PROBE_OUT=%O%\probe_flash_all"
set "PROBE_FLASH=1"
if not exist "%PROBE_OUT%" mkdir "%PROBE_OUT%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 probe_flash all" & set "JW_EXPECT=%O%\probe_flash_all.txt" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script res://fx/test/shield_fail_probe.gd > "%O%\probe_flash_all.txt" 2>&1
findstr /c:"SHIELD1078_DONE" "%O%\probe_flash_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 probe_flash all: no SHIELD1078_DONE, see probe_flash_all.txt")
set "PROBE_OUT="
set "PROBE_FLASH="

rem ---- 5. real-hull look clips, OFF then ALL, each in its own bench home
call :clips %1 off ""
call :clips %1 all all
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- scene gate timing: <name> <off|all> <VS_LAYER_SPLIT value>
:gate
set "VS_LAYER_SPLIT=%~3"
set "GO=%O%\gate_%2"
if not exist "%GO%" mkdir "%GO%"
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_before.txt" 2>&1
set "PC_GPU_MODE=solo"
set "JW_CONTINUE=1"
set "JW_STEP=%1 scene_gate %2" & set "JW_EXPECT=%GO%\scene_gate.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%GO%" --modes base,deaths,res_2160 --sessions 3 --trace > "%GO%\log.txt" 2>&1
set "PC_GPU_MODE="
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_after.txt" 2>&1
findstr /l /c:"[scene_gate] DONE" "%GO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 scene_gate %2: no DONE line, see gate_%2\log.txt")
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- the combat fixture: <name> <off|all> <VS_LAYER_SPLIT value>
:flash
set "VS_LAYER_SPLIT=%~3"
set "FO=%O%\flash_%2"
if not exist "%FO%" mkdir "%FO%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 flash fixture %2" & set "JW_EXPECT=%FO%\flash.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%FO%" --flash > "%FO%\log.txt" 2>&1
findstr /l /c:"[scene_gate] FLASH DONE" "%FO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: no FLASH DONE line, see flash_%2\log.txt")
findstr /l /c:"[flash] VERDICT PASS" "%FO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: verdict not PASS (screen, effect flashes per second, core caps), see flash_%2\log.txt")
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- look clips: <name> <off|all> <VS_LAYER_SPLIT value>
:clips
set "VS_LAYER_SPLIT=%~3"
set "LB_HOME=%VT%\look_bench_ls2419_%2"
set "LB_MOMENTS=%G%\bench\look_moments_layer_split_pc.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_RUN_NAME="
set "LB_PRE_RUN="
set "JW_NO_JANITOR=1"
call "%JW%" note "look clips %2 (VS_LAYER_SPLIT=%~3) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% none > "%O%\clips_%2_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR="
set "PC_GPU_ISSUE=%LABEL%"
set "RUN=%PIN_NEW:~0,8%"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2 exit %EL%, see clips_%2_log.txt and %LB_HOME%\status.txt" & goto clips_end)
rem Artoo (as on PR 2461): with LB_MOMENTS the bench names its run folder <pin8>_<tool sha>_<rows key>. This bench home is
rem this job's own, so take the newest finished folder that starts with the pin and holds DONE.txt and bench.json, and
rem check bench.json names the pinned commit before relaying it.
set "RD="
for /f "delims=" %%D in ('dir /b /ad /o-d "%LB_HOME%\runs\%RUN%*" 2^>nul') do if not defined RD if exist "%LB_HOME%\runs\%%D\DONE.txt" if exist "%LB_HOME%\runs\%%D\bench.json" set "RD=%LB_HOME%\runs\%%D"
if not defined RD (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: no finished runs\%RUN%* folder with bench.json" & goto clips_end)
findstr /l /c:"%RUN%" "%RD%\bench.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: %RD%\bench.json does not name commit %RUN%" & goto clips_end)
> "%O%\clips_%2_rundir.txt" echo %RD%
copy /y "%RD%\bench.json" "%O%\clips_%2_bench.json" > nul
set "JW_STEP=copy clips %2" & call "%JW%" copy "%RD%\moments" "%O%\clips_%2" "%O%\copy_clips_%2.txt"
:clips_end
set "LB_HOME="
set "LB_MOMENTS="
set "VS_LAYER_SPLIT="
exit /b 0
