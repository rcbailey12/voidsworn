@echo off
rem PC_GPU_QUEUE=staged 2 8
rem Issue 3563 Workstream 2 (Stage 1 raw flipbook sign-off before Godot wiring):
rem Bakes all 7 combat VFX flipbooks (or a validated comma-separated subset) at 512px tiles
rem (2048x2048 4x4 atlases) on the RTX 5080 via OPTIX/CUDA Cycles + CPU Mantaflow sims, packs
rem color/flow/thickness/normal atlases + <=720px contact strips + 1:1 512px key-frame crops,
rem and publishes ONLY to an immutable run folder under board\combat_vfx_3563_stage1\runs\<leaf>
rem with latest_run.txt pointing at that exact run folder (zero shared-latest overlay, zero edits
rem to godot/fx/ until Ryan signs off Stage 1).
rem GPU booking: staged 2 GiB RAM / 8 GiB VRAM matches Blender's default weight 2 (8 GiB VRAM)
rem with no conflicting PC_GPU_WEIGHT override. Queueing via queue\ uses a parameterless staged
rem outer .bat (also declaring rem PC_GPU_QUEUE=staged 2 8) passing the exact reviewed 40-char SHA.
rem Bake scratch (Mantaflow caches + uncooked frames) stays in owned TEMP voidsworn-run-* scratch
rem outside OJ_OUT under RULEBOOK 3.3 and is cleaned via scratch_done.ps1; only packed deliverables
rem and receipts enter OJ_OUT\pack for relay and immutable board publication.
rem
rem Usage:
rem   NEON3563_COMBAT_FLIPBOOKS.bat <40-character hex commit> [comma-separated asset subset]
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=neon3563combat"
set "LABEL=3563"
set "TOOLS=blender pil"
set "PIN_NEW=%~1"
shift
set "ASSETS="
set "HAS_ASSET_ARG=0"
:collect_assets
if "%~1"=="" (
  if not [%1]==[] (echo FAILED: empty asset argument & exit /b 2)
  goto assets_collected
)
set "HAS_ASSET_ARG=1"
if defined ASSETS (set "ASSETS=%ASSETS%,%~1") else (set "ASSETS=%~1")
shift
goto collect_assets
:assets_collected

powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head commit & exit /b 2)

set "NEED_SIM=1"
set "ASSET_ARG="
set "ASSETS_NORM="
if not "%HAS_ASSET_ARG%"=="1" goto assets_ok
for /f "usebackq tokens=1,2 delims=|" %%A in (`powershell.exe -NoProfile -Command "$valid = @('wpn_impact_kinetic_core','wpn_impact_energy_core','wpn_muzzle_flash_heavy','wpn_trail_exhaust_plume','heavy_hit_breach_plume','shield_impact_ripple','shield_break_shatter'); $sim = @('wpn_trail_exhaust_plume','heavy_hit_breach_plume'); $parts = @($env:ASSETS.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }); if ($parts.Count -eq 0) { exit 2 }; foreach ($p in $parts) { if ($valid -notcontains $p) { exit 2 } }; $norm = ($parts -join ','); $need = if (@($parts | Where-Object { $sim -contains $_ }).Count -gt 0) { '1' } else { '0' }; Write-Output ($norm + '|' + $need)"`) do (
  set "ASSETS_NORM=%%A"
  set "NEED_SIM=%%B"
)
if not defined ASSETS_NORM (echo FAILED: invalid asset list "%ASSETS%" & exit /b 2)
set "ASSET_ARG=--assets %ASSETS_NORM%"
:assets_ok

rem Blender-only bake: no Godot launch, so a CPU slot checkout is enough; the GPU render step claims shared GPU via tmo.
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

set "BASE_TEMP=%TEMP%"
set "RUN_SCRATCH="
call :bake %PIN_NEW%
set "BAKE_RC=%ERRORLEVEL%"
call "%HEAD%" tail
set "TAIL_RC=%ERRORLEVEL%"
set "FINAL_RC=%TAIL_RC%"
if not "%BAKE_RC%"=="0" set "FINAL_RC=%BAKE_RC%"
call :finalize_scratch %FINAL_RC%
exit /b %FINAL_RC%

:finalize_scratch
if not defined RUN_SCRATCH exit /b 0
set "SCRATCH_CODE=%~1"
if not defined SCRATCH_CODE set "SCRATCH_CODE=1"
set "SCRATCH_DONE="
if defined JW_TOOLS if exist "%JW_TOOLS%\scratch_done.ps1" set "SCRATCH_DONE=%JW_TOOLS%\scratch_done.ps1"
if not defined SCRATCH_DONE if exist "%~dp0..\scratch_done.ps1" set "SCRATCH_DONE=%~dp0..\scratch_done.ps1"
if not defined SCRATCH_DONE if defined OJ_REPO if exist "%OJ_REPO%\tools\pc\scratch_done.ps1" set "SCRATCH_DONE=%OJ_REPO%\tools\pc\scratch_done.ps1"
if not defined SCRATCH_DONE exit /b 0
rem Keep post-tail scratch logs outside OJ_OUT so relayed files (status.txt) stop changing after head tail.
set "SCRATCH_LOG="
if defined OJ_OUT if defined OJ_LEAF for %%D in ("%OJ_OUT%") do set "SCRATCH_LOG=%%~dpDscratch_%OJ_LEAF%.txt"
if not defined SCRATCH_LOG if defined OJ_RELAY_LOG set "SCRATCH_LOG=%OJ_RELAY_LOG%"
if not defined SCRATCH_LOG goto finalize_scratch_nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRATCH_DONE%" -Scratch "%RUN_SCRATCH%" -Code %SCRATCH_CODE% -BaseTemp "%BASE_TEMP%" -JobKey "%JOB%" >> "%SCRATCH_LOG%" 2>&1
if not errorlevel 1 exit /b 0
:finalize_scratch_nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRATCH_DONE%" -Scratch "%RUN_SCRATCH%" -Code %SCRATCH_CODE% -BaseTemp "%BASE_TEMP%" -JobKey "%JOB%" > nul 2>&1
exit /b 0

:bake
if not defined JW_PIL (call "%JW%" fail "preflight: JW_PIL not set" & exit /b 1)
set "PREFLIGHT_RAN="
call :preflight_py > "%OJ_OUT%\preflight_py.txt" 2>&1
set "PREFLIGHT_RC=%ERRORLEVEL%"
if not defined PREFLIGHT_RAN (call "%JW%" fail "preflight: failed to open %OJ_OUT%\preflight_py.txt" & exit /b 1)
if not "%PREFLIGHT_RC%"=="0" (call "%JW%" fail "preflight: JW_PIL missing PIL or numpy, see preflight_py.txt" & exit /b %PREFLIGHT_RC%)

call "%HEAD%" checkout new %1
if errorlevel 1 exit /b 1
if not exist "%OJ_REPO%\tools\blender\vfx\combat_vfx_3563\bake_combat_vfx.py" (call "%JW%" fail "commit %1 has no combat_vfx_3563 builder" & exit /b 1)

set "BASE_TEMP=%TEMP%"
set "RUN_SCRATCH="
for /f "usebackq delims=" %%D in (`powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; $id = [guid]::NewGuid().ToString('N'); $dir = Join-Path $env:TEMP ('voidsworn-run-' + $id); $null = [IO.Directory]::CreateDirectory($dir); [IO.File]::WriteAllText((Join-Path $dir '.voidsworn-run-owner'), $id, (New-Object Text.UTF8Encoding $false)); Write-Output $dir"`) do set "RUN_SCRATCH=%%D"
if not defined RUN_SCRATCH (call "%JW%" fail "private TEMP scratch setup" & exit /b 1)

set "RUN_STARTED="
call :run_steps %1 9>"%RUN_SCRATCH%\.voidsworn-run-active"
set "RUN_RC=%ERRORLEVEL%"
if not defined RUN_STARTED (
  set "RUN_RC=1"
  call "%JW%" fail "failed to open private TEMP scratch lease: %RUN_SCRATCH%\.voidsworn-run-active"
)
exit /b %RUN_RC%

:run_steps
set "RUN_STARTED=1"
set "B=%RUN_SCRATCH%\bake"
set "P=%OJ_OUT%\pack"
set "BOARD_ROOT=%VT%\board\combat_vfx_3563_stage1"
set "BOARD_RUN=%BOARD_ROOT%\runs\%OJ_LEAF%"
set "PYTHONDONTWRITEBYTECODE=1"
set "OMP_NUM_THREADS=4"
pushd "%OJ_REPO%"

if not "%NEED_SIM%"=="1" goto render_step
set "STEP_RAN="
call :step_sim > "%OJ_OUT%\sim.txt" 2>&1
set "STEP_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open sim log: %OJ_OUT%\sim.txt" & popd & exit /b 1)
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)
if not exist "%B%\sim_receipt.json" (call "%JW%" fail "sim step produced no sim_receipt.json" & popd & exit /b 1)

:render_step
set "STEP_RAN="
call :step_render > "%OJ_OUT%\render.txt" 2>&1
set "STEP_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open render log: %OJ_OUT%\render.txt" & popd & exit /b 1)
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)
if not exist "%B%\bake.json" (call "%JW%" fail "render step produced no bake.json" & popd & exit /b 1)

set "STEP_RAN="
call :step_pack > "%OJ_OUT%\pack.txt" 2>&1
set "STEP_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open pack log: %OJ_OUT%\pack.txt" & popd & exit /b 1)
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)
if not exist "%P%\bake_manifest.json" (call "%JW%" fail "pack step produced no bake_manifest.json" & popd & exit /b 1)
if not exist "%P%\quality_report.json" (call "%JW%" fail "pack step produced no quality_report.json" & popd & exit /b 1)

if not exist "%BOARD_ROOT%\runs" mkdir "%BOARD_ROOT%\runs"
if exist "%BOARD_RUN%" (call "%JW%" fail "immutable board run folder already exists: %BOARD_RUN%" & popd & exit /b 1)
call "%JW%" copy "%P%" "%BOARD_RUN%" "%OJ_OUT%\copy_board.txt"
if errorlevel 1 (popd & exit /b 1)
if not exist "%BOARD_RUN%\bake_manifest.json" (call "%JW%" fail "copied board run missing bake_manifest.json: %BOARD_RUN%" & popd & exit /b 1)
if not exist "%BOARD_RUN%\quality_report.json" (call "%JW%" fail "copied board run missing quality_report.json: %BOARD_RUN%" & popd & exit /b 1)
powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; foreach ($req in @('bake_manifest.json','quality_report.json')) { $rp = Join-Path $env:BOARD_RUN $req; if (-not (Test-Path -LiteralPath $rp -PathType Leaf) -or (Get-Item -LiteralPath $rp).Length -le 0) { throw ('missing or empty copied manifest: ' + $rp) } }; $dst = Join-Path $env:BOARD_ROOT 'latest_run.txt'; $tmp = Join-Path $env:BOARD_ROOT ('latest_run.' + [guid]::NewGuid().ToString('N') + '.tmp'); $val = $env:BOARD_RUN + [Environment]::NewLine; try { [IO.File]::WriteAllText($tmp, $val, (New-Object Text.UTF8Encoding $false)); if (Test-Path -LiteralPath $dst) { [IO.File]::Replace($tmp, $dst, [NullString]::Value) } else { [IO.File]::Move($tmp, $dst) }; $got = ([IO.File]::ReadAllText($dst)).Trim(); if ($got -cne $env:BOARD_RUN) { throw 'pointer content mismatch' } } catch { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }; Write-Error $_.Exception.Message; exit 1 }"
if errorlevel 1 (call "%JW%" fail "failed to atomically update latest_run.txt pointer to %BOARD_RUN%" & popd & exit /b 1)
call "%JW%" note "Stage 1 immutable run published to %BOARD_RUN% and recorded in latest_run.txt"
popd
exit /b 0

:preflight_py
set "PREFLIGHT_RAN=1"
"%JW_PIL%" -B -c "import PIL, numpy; print('PIL_NUMPY_OK', getattr(PIL, '__version__', 'ok'), getattr(numpy, '__version__', 'ok'))"
exit /b %ERRORLEVEL%

:step_sim
set "STEP_RAN=1"
set "PC_GPU_MODE=none"
set "JW_STEP=combat vfx Mantaflow sim CPU" & set "JW_EXPECT=%B%\sim_receipt.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/combat_vfx_3563/bake_combat_vfx.py -- "%B%" --phase sim %ASSET_ARG%
set "SIM_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
exit /b %SIM_RC%

:step_render
set "STEP_RAN=1"
set "PC_GPU_SHARED_WHY=Stage 1 combat VFX 512px flipbook bake on RTX 5080 times nothing so it shares the GPU"
set "PC_GPU_MODE=shared"
set "JW_STEP=combat vfx Cycles render GPU" & set "JW_EXPECT=%B%\bake.json" & call "%JW%" run 7200 "%JW_BLENDER%" -b -t 6 --python-exit-code 1 -P tools/blender/vfx/combat_vfx_3563/bake_combat_vfx.py -- "%B%" --phase render --tile 512 --samples 32 %ASSET_ARG%
set "RENDER_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "PC_GPU_SHARED_WHY="
exit /b %RENDER_RC%

:step_pack
set "STEP_RAN=1"
set "PC_GPU_MODE=none"
set "JW_STEP=combat vfx pack and quality gate" & set "JW_EXPECT=%P%\bake_manifest.json;%P%\quality_report.json" & call "%JW%" run 1800 "%JW_PIL%" -B tools/blender/vfx/combat_vfx_3563/pack_and_sheets.py "%B%" "%P%" %ASSET_ARG%
set "PACK_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
exit /b %PACK_RC%
