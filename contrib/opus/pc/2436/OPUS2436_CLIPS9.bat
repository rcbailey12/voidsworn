@echo off
rem Issue 2436 run 2 clips: the look clips and headless checks for the layered weapon effects, now that the 27 PC baked
rem atlases are committed on opus/issue-2436 (from OPUS2436_BAKE3). No Blender. Built from
rem tools/pc/jobs/opus_job_template.bat. BAKE3's ON checks and clips ran with muzzle only, because cmd split the unquoted
rem layer list at its commas; this job passes it quoted. Board: run it solo after the GPU queue (look_bench clips).
rem
rem Steps (each start through job_wrap; a failed step is reported and the later steps still run):
rem   1. Import, then headless checks with VS_LAYER_SPLIT off, muzzle,impact,shield and all (the all run notes only the
rem      two known 2419 shared_spark failures). Out: out_new\checks_<off|on|all>.txt.
rem   2. Look clips, bench\look_moments_layer_weapons.json, OFF then ON (muzzle,impact,shield), each in its own bench home;
rem      the ON run name is unique per attempt; the collector takes the bench's suffixed run folder and checks the commit.
rem CLIPS3 (Artoo on PR 2461, 8520825c): the OFF legs pass an explicit "off", not empty, so the project setting can
rem never stand in; both clip runs get fresh names; each clip run's bench.json layer_split must match the leg (none,
rem or muzzle,impact,shield) or the leg fails. Out: out_new\clips_<off|on>_layers.txt.
rem CLIPS6 to 8 (Codex on PR 2461, e3d2e579): a SCRIPT ERROR or Parse Error in any check log fails that step before the
rem known all-split exceptions are applied, and in a clip leg's logs it fails the leg before anything is relayed.
rem Grading is done from the relayed files by the 2436 thread: before and after sheets per weapon and layer.
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2436clips9"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2436"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot pil"
rem ---- FILL 4 and 5: exact 40-character commits. PIN_NEW: opus/issue-2436 with the three reworked layers. The job fails
rem closed while it is all zeros.
set "PIN_NEW=bec293320ce4c9840836c68c8ab7ca0e76467e15"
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
set "LB_IMPORT=%VT%\tools_live\%TLV%\pc\jobs\look_bench_import.bat"
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call :one new %PIN_NEW%
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2 || exit /b 1
call "%HEAD%" ships || exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "WA=%G%\fx\atlases\weapons"

set "LB_IMPORT_STATE=%OJ_OUT%\look_bench_import.txt"
set "LB_IMPORT_KEY=%~2"
call "%LB_IMPORT%" "%G%" "%O%\import.txt" || exit /b 1

rem ---- 1. headless checks, OFF, ON and ALL
call :checks %1 off off
call :checks %1 on "%LAYERS_ON%"
call :checks %1 all all

rem ---- 2. look clips, OFF then ON, each in its own bench home
rem Artoo on PR 2461: the bench reuses a finished run by name, so the ON run gets a name unique to this attempt.
set "ONRUN=lw2436e_on_%RANDOM%%RANDOM%"
set "OFFRUN=lw2436e_off_%RANDOM%%RANDOM%"
call :clips %1 off off "" %OFFRUN% none
call :clips %1 on "%LAYERS_ON%" "" %ONRUN% "%LAYERS_ON%"
set "VS_LAYER_SPLIT="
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
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%O%\check_%2_%3.txt" > nul
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 %3 %2: script or parse error in the Godot log, see check_%2_%3.txt" & exit /b 0)
if /i not "%2_%3"=="all_shared_spark_check" exit /b 0
findstr /c:"FAIL shared sparks:" "%O%\check_%2_%3.txt" | findstr /v /c:"heavier hits throw more sparks with more width and a longer life" | findstr /v /c:"a shield break still throws sparks" > "%O%\check_all_shared_spark_unknown.txt"
for %%Z in ("%O%\check_all_shared_spark_unknown.txt") do if %%~zZ GTR 0 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 shared_spark_check all: a failure beyond the two known 2419 ones, see check_all_shared_spark_unknown.txt")
findstr /c:"SHARED_SPARK" "%O%\check_%2_%3.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 shared_spark_check all: no SHARED_SPARK summary line")
exit /b 0

rem ---- look clips: <name> <off|on> <VS_LAYER_SPLIT value> <pre-run bat or ""> <run name> <expected layer_split: none or a list>
:clips
set "VS_LAYER_SPLIT=%~3"
set "LB_HOME=%VT%\look_bench_lw2436e_%2"
set "LB_MOMENTS=%G%\bench\look_moments_layer_weapons.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_TOOL_REF=%PIN_NEW%"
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
set "LS="
for /f "usebackq delims=" %%L in (`powershell -NoProfile -Command "$j = Get-Content -Raw -LiteralPath '%RD%\bench.json' | ConvertFrom-Json; if ($j.PSObject.Properties.Name -notcontains 'layer_split') { 'missing' } elseif (@($j.layer_split).Count -eq 0) { 'none' } else { @($j.layer_split) -join ',' }"`) do set "LS=%%L"
> "%O%\clips_%2_layers.txt" echo layer_split=%LS% expected=%~6
if /i not "%LS%"=="%~6" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: bench.json layer_split is %LS%, expected %~6" & goto clips_end)
rem CLIPS8 (Codex on PR 2461, f1837c7a): one recursive findstr over a file and two wildcards missed errors in the run
rem folder (import.txt, bench_log.txt). Scan the outer bench log on its own, then every .txt and .log the run folder
rem holds, one file at a time, and list each file that has an error, before anything is copied.
if exist "%O%\clips_%2_script_errors.txt" del /q "%O%\clips_%2_script_errors.txt"
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%O%\clips_%2_log.txt" > nul 2> nul
if not errorlevel 1 (>> "%O%\clips_%2_script_errors.txt" echo %O%\clips_%2_log.txt)
for /f "delims=" %%F in ('dir /s /b /a-d "%RD%\*.txt" "%RD%\*.log" 2^>nul') do call :scan_log "%%F" "%O%\clips_%2_script_errors.txt"
if exist "%O%\clips_%2_script_errors.txt" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: script or parse error in the logs listed in clips_%2_script_errors.txt" & goto clips_end)
> "%O%\clips_%2_rundir.txt" echo %RD%
copy /y "%RD%\bench.json" "%O%\clips_%2_bench.json" > nul
set "JW_STEP=copy clips %2" & call "%JW%" copy "%RD%\moments" "%O%\clips_%2" "%O%\copy_clips_%2.txt"
:clips_end
set "LB_HOME="
set "LB_TOOL_REF="
set "LB_MOMENTS="
set "LB_PRE_RUN="
set "LB_RUN_NAME="
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- one log file: <file> <list>. Appends the file to the list when it holds a script or parse error.
:scan_log
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%~1" > nul 2> nul
if not errorlevel 1 (>> "%~2" echo %~1)
exit /b 0
