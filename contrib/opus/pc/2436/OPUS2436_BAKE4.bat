@echo off
rem Issue 2436 run 2d (R492, R493; replaces BAKE, BAKE2 and BAKE3: the all-layers shared_spark run notes only the two
rem known 2419 failures; the clip collector finds the bench's
rem suffixed run folder and checks its commit (Artoo on PR 2461); the shield layer sizes from the real hit, plus the
rem lw_torp_shield_close_crit row, Astra on PR 2472): bake the layered weapon effects in Blender on the GPU, pack them into flipbook atlases,
rem then check and film them. Built from tools/pc/jobs/opus_job_template.bat. Board: run it solo (Blender GPU bakes,
rem then look_bench clips). One pinned commit of opus/issue-2436; the switch VS_LAYER_SPLIT is the only difference
rem between the OFF and ON runs.
rem
rem Steps, in order (each start through job_wrap; a failed step is reported and the later steps still run):
rem   1. Bake, GPU (OPTIX), per layer recipe tools\blender\vfx\weapon_layers\<muzzle|impact|shield>.py: Mantaflow gas
rem      kinds and the authored Cycles kinds (curved thread sprays, debris chunks, glow discs, branching shield arcs),
rem      tile 512, 64 samples, sim resolution 64. Out: out_new\bake_<layer>\ (bake.json, 16 lit frames per kind).
rem   2. Pack each layer into the checkout's godot\fx\atlases\weapons\lw_* at 1024 (colour, flow, thickness), and copy
rem      the packed atlases to out_new\atlases\ so the thread can commit them. Then import.
rem   3. Headless checks with VS_LAYER_SPLIT unset, muzzle,impact,shield and all: weapon_layer_atlas_check (every recipe
rem      kind has its atlas) plus the wave 1 checks. Out: out_new\checks_<off|on|all>.txt.
rem   4. Look clips, bench\look_moments_layer_weapons.json (camera 26 close rows and camera 170 wide rows for torp,
rem      rockets, macro, lance, gauss, las, plus the shield rows), OFF then ON (muzzle,impact,shield), each in its own
rem      bench home; the ON run copies the packed atlases into its checkout first (LB_PRE_RUN).
rem Grading is done from the relayed files by the 2436 thread: before and after sheets per weapon and layer.
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2436bake4"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2436"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot blender pil"
rem ---- FILL 4 and 5: exact 40-character commits. PIN_NEW: opus/issue-2436 with the three reworked layers. The job fails
rem closed while it is all zeros.
set "PIN_NEW=d233862206964c9c39f397e23b698716d9d93497"
set "PIN_OLD="
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_NEW -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_NEW is not a full 40-character commit: %PIN_NEW% & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "LAYERS_ON=muzzle,impact,shield"
rem Always pass it quoted: cmd splits an unquoted call argument at commas (BAKE3 ran its ON checks and clips with muzzle only).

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
set "WA=%G%\fx\atlases\weapons"

rem ---- 1 and 2. bake on the GPU and pack, one layer at a time
call :bake %1 muzzle
call :bake %1 impact
call :bake %1 shield
set "JW_STEP=%1 copy atlases" & call "%JW%" copy "%WA%" "%O%\atlases" "%O%\copy_atlases.txt"
set "JW_STEP=%1 import" & set "JW_EXPECT=%O%\import.txt" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if defined JW_STOP exit /b 1

rem ---- 3. headless checks, OFF, ON and ALL
call :checks %1 off ""
call :checks %1 on "%LAYERS_ON%"
call :checks %1 all all

rem ---- 4. look clips, OFF then ON, each in its own bench home
> "%O%\pre_run_atlases.bat" echo @echo off
>> "%O%\pre_run_atlases.bat" echo robocopy "%WA%" "%%~1\godot\fx\atlases\weapons" /E /NFL /NDL /NJH /NJS
>> "%O%\pre_run_atlases.bat" echo if errorlevel 8 exit /b 1
>> "%O%\pre_run_atlases.bat" echo echo ATLAS_COPY_OK
>> "%O%\pre_run_atlases.bat" echo exit /b 0
rem Artoo on PR 2461: the bench reuses a finished run by name, and its key does not cover the baked atlases, so the ON
rem run gets a name unique to this attempt and its clip is accepted only if the atlas copy hook logged ATLAS_COPY_OK.
set "ONRUN=lw2436d_on_%RANDOM%%RANDOM%"
call :clips %1 off "" "" ""
call :clips %1 on "%LAYERS_ON%" "%O%\pre_run_atlases.bat" %ONRUN%
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- one layer: <name> <layer>
:bake
set "BO=%O%\bake_%2"
if not exist "%BO%" mkdir "%BO%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 bake %2" & set "JW_EXPECT=%BO%\bake.json" & call "%JW%" run 5400 "%JW_BLENDER%" -b -t 8 -P "%OJ_REPO%\tools\blender\vfx\bake_weapons.py" -- "%BO%" --recipe "%OJ_REPO%\tools\blender\vfx\weapon_layers\%2.py" --resolution 64 --tile 512 --samples 64 > "%O%\bake_%2_log.txt" 2>&1
if not exist "%BO%\bake.json" (set "JW_CONTINUE=1" & call "%JW%" fail "%1 bake %2 wrote no bake.json, see bake_%2_log.txt" & exit /b 0)
set "JW_CONTINUE=1"
set "JW_STEP=%1 pack %2" & set "JW_EXPECT=%WA%\bake_manifest_lw_%2.json" & call "%JW%" run 3600 "%JW_PIL%" "%OJ_REPO%\tools\blender\vfx\pack_weapons.py" "%BO%" "%WA%" @bake --size 1024 > "%O%\pack_%2_log.txt" 2>&1
rem the lit frames are big and rebuildable from the recipe; keep bake.json and the logs only
for /d %%K in ("%BO%\*") do rd /s /q "%%K"
exit /b 0

rem ---- headless checks: <name> <off|on|all> <VS_LAYER_SPLIT value>
:checks
set "VS_LAYER_SPLIT=%~3"
set "CO=%O%\checks_%2.txt"
> "%CO%" echo VS_LAYER_SPLIT=%~3
for %%C in (weapon_layer_atlas_check hit_recipe_check flash_area_check weapon_layers_check hit_fragments_check shared_spark_check standalone_hit_check torpedo_flat_flight_check layered_beam_check fx_kind_registry_check shield_ripple_collapse_2048_check) do call :onecheck %1 %2 %%C
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- one headless check: <name> <off|on|all> <check script name>
rem With every layer on (all), shared_spark_check fails on main itself from the issue 2419 sparks layer: "heavier hits
rem throw more sparks with more width and a longer life" and "a shield break still throws sparks" (main aa9eb500 with
rem flash,core,debris,smoke,sparks,scorch and no 2436 layer). That one run is only noted, and any other FAIL line in it
rem still fails the job. The off and on runs (the 2436 layers alone) stay strict.
:onecheck
set "JW_CONTINUE=1"
if /i "%2_%3"=="all_shared_spark_check" set "JW_OPTIONAL=1"
set "JW_STEP=%1 %3 %2" & set "JW_EXPECT=%O%\check_%2_%3.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%G%" -s res://fx/test/%3.gd > "%O%\check_%2_%3.txt" 2>&1
>> "%CO%" echo %3 exit %ERRORLEVEL%
if /i not "%2_%3"=="all_shared_spark_check" exit /b 0
findstr /c:"FAIL shared sparks:" "%O%\check_%2_%3.txt" | findstr /v /c:"heavier hits throw more sparks with more width and a longer life" | findstr /v /c:"a shield break still throws sparks" > "%O%\check_all_shared_spark_unknown.txt"
for %%Z in ("%O%\check_all_shared_spark_unknown.txt") do if %%~zZ GTR 0 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 shared_spark_check all: a failure beyond the two known 2419 ones, see check_all_shared_spark_unknown.txt")
findstr /c:"SHARED_SPARK" "%O%\check_%2_%3.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 shared_spark_check all: no SHARED_SPARK summary line")
exit /b 0

rem ---- look clips: <name> <off|on> <VS_LAYER_SPLIT value> <pre-run bat or ""> <run name or "">
:clips
set "VS_LAYER_SPLIT=%~3"
set "LB_HOME=%VT%\look_bench_lw2436d_%2"
set "LB_MOMENTS=%G%\bench\look_moments_layer_weapons.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_PRE_RUN=%~4"
set "LB_RUN_NAME=%~5"
set "JW_NO_JANITOR=1"
call "%JW%" note "look clips %2 (VS_LAYER_SPLIT=%~3) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% none > "%O%\clips_%2_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR="
set "PC_GPU_ISSUE=%LABEL%"
set "RUN=%PIN_NEW:~0,8%"
if not "%~5"=="" set "RUN=%~5"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2 exit %EL%, see clips_%2_log.txt and %LB_HOME%\status.txt" & goto clips_end)
rem Artoo on PR 2461: with LB_MOMENTS the bench names its run folder <run>_<tool sha>_<rows key>. This bench home is
rem this job's own, so take the one finished folder that starts with the run name and holds DONE.txt and bench.json,
rem and check it was benched from the pinned commit before relaying it.
set "RD="
for /f "delims=" %%D in ('dir /b /ad /o-d "%LB_HOME%\runs\%RUN%*" 2^>nul') do if not defined RD if exist "%LB_HOME%\runs\%%D\DONE.txt" if exist "%LB_HOME%\runs\%%D\bench.json" set "RD=%LB_HOME%\runs\%%D"
if not defined RD (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: no finished runs\%RUN%* folder with bench.json" & goto clips_end)
findstr /c:"%PIN_NEW:~0,8%" "%RD%\bench.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: %RD%\bench.json does not name commit %PIN_NEW:~0,8%" & goto clips_end)
if not "%~4"=="" findstr /c:"ATLAS_COPY_OK" "%RD%\pre_run.txt" > nul
if not "%~4"=="" if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: the atlas copy hook did not log ATLAS_COPY_OK in %RD%\pre_run.txt" & goto clips_end)
> "%O%\clips_%2_rundir.txt" echo %RD%
copy /y "%RD%\bench.json" "%O%\clips_%2_bench.json" > nul
set "JW_STEP=copy clips %2" & call "%JW%" copy "%RD%\moments" "%O%\clips_%2" "%O%\copy_clips_%2.txt"
:clips_end
set "LB_HOME="
set "LB_MOMENTS="
set "LB_PRE_RUN="
set "LB_RUN_NAME="
set "VS_LAYER_SPLIT="
exit /b 0
