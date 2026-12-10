@echo off
rem Issue 3139 run 8 (RULEBOOK 6.9a, R492; Ryan's Dec 8 card "Option B: 5 baked sheets"): bake the Meridian death's
rem authored layers (all five, or a comma-separated subset such as "arc") on the PC and pack them in the shared pilot
rem atlas format (flow on smoke only; sparse layers frame to frame). The Board queues it with the reviewed 40-character
rem commit of the 3139 branch head, plus an optional layer list:
rem   OPUS3139_BAKE.bat <head commit> [layers]
rem Example (run 8 arc-only rebake, keeping the other four sheets byte-identical):
rem   OPUS3139_BAKE.bat <head commit> arc
rem Steps, all under the watchdog from tools_live (opus_job_head.bat):
rem   sim     Blender 4.5, Mantaflow coolant and ozone vent (meridian_recipe.py smoke), CPU only (skipped when smoke not requested)
rem   render  Blender 4.5 Cycles on the GPU (OptiX): requested layers (default all 5), 16 frames each at 384 px cells
rem           (1536 px sheets), each layer posed over its own life (meridian_recipe.LIFE)
rem   pack    tools/blender/vfx/pilot/pack_meridian.py pack: color/flow/thickness atlases, verify_atlases (clean cell
rem           borders, enough visible cells, neutral flow on sparse layers, optical flow on smoke), meridian_event.json
rem           with sha256 receipts, and a review sheet (meridian_death_review.png, bake stage, not in game)
rem Results: OJ_OUT\pack (relayed to voidsworn-relay-2). The Board installs them on the branch with
rem "pack_meridian.py install <pack folder> [--layers arc]" (re-checks every sha256 and untouched layers), commits,
rem and only then is DEATH3139R8 captured. Nothing is deleted except the head's own checkout at the tail.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3139bake"
set "LABEL=3139"
set "TOOLS=blender pil"
set "PIN_NEW=%~1"
set "LAYERS=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head commit & exit /b 2)
set "NEED_SIM=1"
set "LAYER_ARG="
set "PACK_LAYER_ARG="
if not defined LAYERS goto layers_ok
powershell.exe -NoProfile -Command "if ($env:LAYERS -notmatch '^(flash|arc|pop|sparks|smoke)(,(flash|arc|pop|sparks|smoke))*$') { exit 2 }"
if errorlevel 1 (echo FAILED: invalid layer list "%LAYERS%", use comma-separated subset of flash,arc,pop,sparks,smoke & exit /b 2)
set "LAYER_ARG=--layers %LAYERS%"
set "PACK_LAYER_ARG=--layers %LAYERS%"
set "NEED_SIM=0"
powershell.exe -NoProfile -Command "if ((',' + $env:LAYERS + ',') -match ',smoke,') { exit 0 } else { exit 1 }"
if not errorlevel 1 set "NEED_SIM=1"
:layers_ok
rem Blender only: no Godot start, so a CPU slot checkout is enough; the render step claims the GPU through tmo itself.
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

call :bake %PIN_NEW%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:bake
call "%HEAD%" checkout new %1
if errorlevel 1 exit /b 1
if not exist "%OJ_REPO%\tools\blender\vfx\pilot\meridian_recipe.py" (call "%JW%" fail "commit %1 has no meridian_recipe.py" & exit /b 1)
set "B=%OJ_OUT%\bake"
set "P=%OJ_OUT%\pack"
set "PYTHONDONTWRITEBYTECODE=1"
set "OMP_NUM_THREADS=4"
pushd "%OJ_REPO%"
if not "%NEED_SIM%"=="1" goto render_step
set "PC_GPU_MODE=none"
set "JW_STEP=meridian Mantaflow sim CPU" & set "JW_EXPECT=%B%" & call "%JW%" run 2400 "%JW_BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/pilot/bake_pilots.py -- "%B%" --only meridian_death %LAYER_ARG% --ship-root "%OJ_REPO%\godot\assets\ships" --phase sim > "%OJ_OUT%\sim.txt" 2>&1
if errorlevel 1 (popd & exit /b 1)
:render_step
set "PC_GPU_SHARED_WHY=a picture bake that times nothing, so it shares the GPU"
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=2"
set "JW_STEP=meridian Cycles render GPU" & set "JW_EXPECT=%B%\bake.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/pilot/bake_pilots.py -- "%B%" --only meridian_death %LAYER_ARG% --ship-root "%OJ_REPO%\godot\assets\ships" --phase render > "%OJ_OUT%\render.txt" 2>&1
if errorlevel 1 (popd & exit /b 1)
set "PC_GPU_MODE="
set "PC_GPU_WEIGHT="
set "PC_GPU_SHARED_WHY="
set "JW_STEP=meridian pack and verify" & set "JW_EXPECT=%P%\meridian_event.json" & call "%JW%" run 1800 "%JW_PIL%" -B tools/blender/vfx/pilot/pack_meridian.py pack "%B%" "%P%" %PACK_LAYER_ARG% > "%OJ_OUT%\pack.txt" 2>&1
if errorlevel 1 (popd & exit /b 1)
copy /y "%P%\meridian_death_review.png" "%OJ_OUT%\meridian_death_review_3139r8_bake.png" > nul
popd
exit /b 0
