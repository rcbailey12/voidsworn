@echo off
rem PC_GPU_QUEUE=staged 1 4
rem Issue 3562 Stage 1 (Pick A): high-res RTX 5080 Blender 4.5 per-faction death flipbook bakes.
rem Builds all 7 Pick A assets across all 6 factions (Sunward Crusade, Ashfall Hullbreakers, Eclipse,
rem The Glasswrights, The Chorus rupture + ichor, Meridian Directorate) at tile=512 (2048x2048 4x4),
rem runs strict anti-stub quality assertions (ZERO cpu-smoke, ZERO placeholder, real GPU OPTIX/CUDA,
rem verified alpha framing and clean borders), and copies raw <=720px contact strips + 1:1 native
rem 512px tile crops to Downloads\voidsworn_test\board\death_vfx_3562_stage1\ for Ryan's sign-off.
rem Does NOT modify godot/fx/* or live godot/fx/atlases/*. Nothing is deleted except the head's own
rem checkout at the tail.
rem
rem Usage:
rem   NEON3562_DEATH_FLIPBOOKS.bat <40-hex commit pin> [comma-separated assets or factions]
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=neon3562death"
set "LABEL=3562"
set "TOOLS=blender pil"
set "PIN_NEW=%~1"
set "ASSETS_RAW=%~2"

powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit pin & exit /b 2)

set "ASSET_ARG="
if not defined ASSETS_RAW goto assets_ok
powershell.exe -NoProfile -Command "if ($env:ASSETS_RAW -notmatch '^[a-z0-9_]+(,[a-z0-9_]+)*$') { exit 2 }"
if errorlevel 1 (echo FAILED: invalid asset filter "%ASSETS_RAW%" & exit /b 2)
set "ASSET_ARG=--assets %ASSETS_RAW%"
:assets_ok

rem Blender + Python only: no Godot start, so a CPU slot checkout is enough; each render step books the GPU via tmo.
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=cpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"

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

call :run_all %PIN_NEW%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:run_all
call "%HEAD%" checkout new %1
if errorlevel 1 exit /b 1
if not exist "%OJ_REPO%\tools\blender\vfx\death_pick_a\bake_all.py" (call "%JW%" fail "commit %1 has no death_pick_a\bake_all.py" & exit /b 1)
if not exist "%OJ_REPO%\tools\blender\vfx\death_pick_a\pack_and_sheets.py" (call "%JW%" fail "commit %1 has no death_pick_a\pack_and_sheets.py" & exit /b 1)

set "B=%OJ_OUT%\bake"
set "P=%OJ_OUT%\pack"
set "BOARD_DEST=%VT%\board\death_vfx_3562_stage1"
set "PYTHONDONTWRITEBYTECODE=1"
set "OMP_NUM_THREADS=6"

pushd "%OJ_REPO%"

rem ---- Phase 1: CPU-only Mantaflow high-res res=192 noise=2x simulations (never hold the GPU)
set "PC_GPU_MODE=none"
call :sim_one death_sunward_core sunward voidsworn
if errorlevel 1 (popd & exit /b 1)
call :sim_one death_hullbreaker_core hullbreaker corsair
if errorlevel 1 (popd & exit /b 1)
call :sim_one death_meridian_arc_blast meridian hegemony
if errorlevel 1 (popd & exit /b 1)

rem ---- Phase 2: RTX 5080 Cycles OPTIX/CUDA 512px tile renders (staged shared GPU slot per asset)
set "PC_GPU_SHARED_WHY=offline Cycles death flipbook render that times nothing, so it shares the GPU"
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"

call :render_one death_sunward_core sunward voidsworn
if errorlevel 1 goto render_fail
call :render_one death_hullbreaker_core hullbreaker corsair
if errorlevel 1 goto render_fail
call :render_one death_eclipse_void eclipse deathless
if errorlevel 1 goto render_fail
call :render_one death_glasswright_shatter glasswright ithar
if errorlevel 1 goto render_fail
call :render_one death_chorus_rupture chorus_rupture chorus
if errorlevel 1 goto render_fail
call :render_one death_chorus_ichor chorus_ichor chorus
if errorlevel 1 goto render_fail
call :render_one death_meridian_arc_blast meridian hegemony
if errorlevel 1 goto render_fail

set "PC_GPU_MODE="
set "PC_GPU_WEIGHT="
set "PC_GPU_SHARED_WHY="

rem ---- Phase 3: Pack 4x4 2048x2048 atlases, enforce anti-stub quality gate, build <=720px strips + 1:1 512px crops
set "PC_GPU_MODE=none"
set "JW_STEP=pack verify and signoff sheets" & set "JW_EXPECT=%P%\bake_manifest.json;%P%\quality_report.json" & call "%JW%" run 1800 "%JW_PIL%" -B tools/blender/vfx/death_pick_a/pack_and_sheets.py "%B%" "%P%" %ASSET_ARG% > "%OJ_OUT%\pack.txt" 2>&1
if errorlevel 1 (popd & exit /b 1)
set "PC_GPU_MODE="

popd

rem ---- Phase 4: Copy verified sign-off strips, 1:1 crops, manifests and atlases to immutable run folder only (no shared overlay, nothing deleted)
if not exist "%BOARD_DEST%" mkdir "%BOARD_DEST%"
if not exist "%BOARD_DEST%\runs" mkdir "%BOARD_DEST%\runs"
set "BOARD_RUN=%BOARD_DEST%\runs\%OJ_LEAF%"
call "%JW%" copy "%P%" "%BOARD_RUN%" "%OJ_OUT%\copy_board_run.txt"
if errorlevel 1 exit /b 1
> "%BOARD_DEST%\latest_run.txt" echo %BOARD_RUN%
call "%JW%" note "Stage 1 Pick A verified raw strips and 1:1 512px crops ready in %BOARD_RUN%"
exit /b 0

:render_fail
set "PC_GPU_MODE="
set "PC_GPU_WEIGHT="
set "PC_GPU_SHARED_WHY="
popd
exit /b 1

:wants_asset
if not defined ASSETS_RAW exit /b 0
set "W_ASSET=%~1"
set "W_BUILDER=%~2"
set "W_FACTION=%~3"
powershell.exe -NoProfile -Command "$items = @($env:ASSETS_RAW.ToLowerInvariant().Split(',')); if ($items -contains $env:W_ASSET -or $items -contains $env:W_BUILDER -or $items -contains $env:W_FACTION) { exit 0 } else { exit 1 }"
exit /b %ERRORLEVEL%

:sim_one
call :wants_asset %1 %2 %3
if errorlevel 1 exit /b 0
set "JW_STEP=sim %2 Mantaflow 192" & set "JW_EXPECT=%B%\%1\mantaflow.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/death_pick_a/bake_all.py -- "%B%" --phase sim --assets %1 > "%OJ_OUT%\sim_%2.txt" 2>&1
exit /b %ERRORLEVEL%

:render_one
call :wants_asset %1 %2 %3
if errorlevel 1 exit /b 0
set "JW_STEP=render %2 Cycles GPU 512" & set "JW_EXPECT=%B%\%1\lit_15.png;%B%\bake.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/death_pick_a/bake_all.py -- "%B%" --phase render --assets %1 --tile 512 > "%OJ_OUT%\render_%2.txt" 2>&1
exit /b %ERRORLEVEL%
