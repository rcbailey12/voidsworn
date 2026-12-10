@echo off
rem PC_GPU_QUEUE=staged 2 8
rem Issue 3562 Stage 1 (Pick A): high-res RTX 5080 Blender 4.5 per-faction death flipbook bakes.
rem Builds all 7 Pick A assets across all 6 factions (Sunward Crusade, Ashfall Hullbreakers, Eclipse,
rem The Glasswrights, The Chorus rupture + ichor, Meridian Directorate) at tile=512 (2048x2048 4x4),
rem runs strict anti-stub quality assertions (ZERO cpu-smoke, ZERO placeholder, real GPU OPTIX/CUDA,
rem verified alpha framing and clean borders), and copies raw <=720px contact strips + 1:1 native
rem 512px tile crops to Downloads\voidsworn_test\board\death_vfx_3562_stage1\ for Ryan's sign-off.
rem GPU booking: staged 2 GiB RAM / 8 GiB VRAM matches Blender's default weight 2 (8 GiB VRAM) with
rem no conflicting PC_GPU_WEIGHT override. Queueing via queue\ uses a parameterless staged outer
rem .bat (also declaring rem PC_GPU_QUEUE=staged 2 8) passing the exact reviewed 40-char SHA.
rem Bake scratch (Mantaflow caches + uncooked frames) stays in owned TEMP voidsworn-run-* scratch
rem outside OJ_OUT under RULEBOOK 3.3 and is cleaned via scratch_done.ps1; only packed deliverables
rem and receipts enter OJ_OUT\pack for relay and immutable board publication.
rem Does NOT modify godot/fx/* or live godot/fx/atlases/*. Nothing else is deleted.
rem
rem Usage:
rem   NEON3562_DEATH_FLIPBOOKS.bat <40-hex commit pin> [comma-separated assets, builders, or factions]
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=neon3562death"
set "LABEL=3562"
set "TOOLS=blender pil"
set "PIN_NEW=%~1"

powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit pin & exit /b 2)

set "ASSETS_RAW="
shift
:collect_assets
if "%~1"=="" (
  if [%1]==[] goto collect_assets_done
  echo FAILED: empty asset argument
  exit /b 2
)
if defined ASSETS_RAW (set "ASSETS_RAW=%ASSETS_RAW%,%~1") else (set "ASSETS_RAW=%~1")
shift
goto collect_assets
:collect_assets_done

set "ASSETS_NORM="
set "ASSET_ARG="
if not defined ASSETS_RAW goto assets_ok
for /f "usebackq delims=" %%A in (`powershell.exe -NoProfile -Command "$valid = @('death_sunward_core','death_hullbreaker_core','death_eclipse_void','death_glasswright_shatter','death_chorus_rupture','death_chorus_ichor','death_meridian_arc_blast','voidsworn','corsair','deathless','ithar','chorus','hegemony','sunward','hullbreaker','eclipse','glasswright','chorus_rupture','chorus_ichor','meridian'); $out = New-Object System.Collections.Generic.List[string]; foreach ($raw in $env:ASSETS_RAW.Split(',')) { $tok = $raw.Trim().ToLowerInvariant(); if ($tok -eq '' -or ($valid -notcontains $tok)) { exit 2 }; if (-not $out.Contains($tok)) { $out.Add($tok) } }; if ($out.Count -eq 0) { exit 2 }; Write-Output ($out -join ',')"`) do set "ASSETS_NORM=%%A"
if not defined ASSETS_NORM (echo FAILED: invalid asset filter & exit /b 2)
set "ASSET_ARG=--assets %ASSETS_NORM%"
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

set "BASE_TEMP=%TEMP%"
set "RUN_SCRATCH="
call :run_all %PIN_NEW%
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

:run_all
if not defined JW_PIL (call "%JW%" fail "preflight: JW_PIL not set" & exit /b 1)
set "PREFLIGHT_RAN="
call :preflight_py > "%OJ_OUT%\preflight_py.txt" 2>&1
set "PREFLIGHT_RC=%ERRORLEVEL%"
if not defined PREFLIGHT_RAN (call "%JW%" fail "preflight: failed to open %OJ_OUT%\preflight_py.txt" & exit /b 1)
if not "%PREFLIGHT_RC%"=="0" (call "%JW%" fail "preflight: JW_PIL missing PIL or numpy, see preflight_py.txt" & exit /b %PREFLIGHT_RC%)

call "%HEAD%" checkout new %1
set "CHECKOUT_RC=%ERRORLEVEL%"
if not "%CHECKOUT_RC%"=="0" exit /b %CHECKOUT_RC%
if not exist "%OJ_REPO%\tools\blender\vfx\death_pick_a\bake_all.py" (call "%JW%" fail "commit %1 has no death_pick_a\bake_all.py" & exit /b 1)
if not exist "%OJ_REPO%\tools\blender\vfx\death_pick_a\pack_and_sheets.py" (call "%JW%" fail "commit %1 has no death_pick_a\pack_and_sheets.py" & exit /b 1)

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
set "BOARD_DEST=%VT%\board\death_vfx_3562_stage1"
set "PYTHONDONTWRITEBYTECODE=1"
set "OMP_NUM_THREADS=6"

pushd "%OJ_REPO%"

rem ---- Phase 1: CPU-only Mantaflow high-res res=192 noise=2x simulations (never hold the GPU)
call :sim_one death_sunward_core sunward voidsworn
set "STEP_RC=%ERRORLEVEL%"
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)
call :sim_one death_hullbreaker_core hullbreaker corsair
set "STEP_RC=%ERRORLEVEL%"
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)
call :sim_one death_meridian_arc_blast meridian hegemony
set "STEP_RC=%ERRORLEVEL%"
if not "%STEP_RC%"=="0" (popd & exit /b %STEP_RC%)

rem ---- Phase 2: RTX 5080 Cycles OPTIX/CUDA 512px tile renders (staged shared GPU slot per asset; 8 GiB VRAM matches header and Blender default weight 2)
call :render_one death_sunward_core sunward voidsworn
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_hullbreaker_core hullbreaker corsair
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_eclipse_void eclipse deathless
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_glasswright_shatter glasswright ithar
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_chorus_rupture chorus_rupture chorus
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_chorus_ichor chorus_ichor chorus
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail
call :render_one death_meridian_arc_blast meridian hegemony
set "RENDER_RC=%ERRORLEVEL%"
if not "%RENDER_RC%"=="0" goto render_fail

rem ---- Phase 3: Pack 4x4 2048x2048 atlases, enforce anti-stub quality gate, build <=720px strips + 1:1 512px crops
set "STEP_RAN="
call :step_pack > "%OJ_OUT%\pack.txt" 2>&1
set "PACK_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open pack log: %OJ_OUT%\pack.txt" & popd & exit /b 1)
if not "%PACK_RC%"=="0" (popd & exit /b %PACK_RC%)
if not exist "%P%\bake_manifest.json" (call "%JW%" fail "pack step produced no bake_manifest.json" & popd & exit /b 1)
if not exist "%P%\quality_report.json" (call "%JW%" fail "pack step produced no quality_report.json" & popd & exit /b 1)
if not exist "%P%\sheets" (call "%JW%" fail "pack step produced no sheets folder" & popd & exit /b 1)

popd

rem ---- Phase 4: Copy verified sign-off strips, 1:1 crops, manifests and atlases to immutable run folder only (no shared overlay, nothing deleted)
if not exist "%BOARD_DEST%\runs" mkdir "%BOARD_DEST%\runs"
if not exist "%BOARD_DEST%\runs" (call "%JW%" fail "cannot create %BOARD_DEST%\runs" & exit /b 1)
set "BOARD_RUN=%BOARD_DEST%\runs\%OJ_LEAF%"
if exist "%BOARD_RUN%" (call "%JW%" fail "immutable board run folder already exists: %BOARD_RUN%" & exit /b 1)
call "%JW%" copy "%P%" "%BOARD_RUN%" "%OJ_OUT%\copy_board_run.txt"
set "COPY_RC=%ERRORLEVEL%"
if not "%COPY_RC%"=="0" exit /b %COPY_RC%
if not exist "%BOARD_RUN%\bake_manifest.json" (call "%JW%" fail "copied board run missing bake_manifest.json: %BOARD_RUN%" & exit /b 1)
if not exist "%BOARD_RUN%\quality_report.json" (call "%JW%" fail "copied board run missing quality_report.json: %BOARD_RUN%" & exit /b 1)
if not exist "%BOARD_RUN%\sheets" (call "%JW%" fail "copied board run missing sheets folder: %BOARD_RUN%" & exit /b 1)
powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; foreach ($req in @('bake_manifest.json','quality_report.json')) { $rp = Join-Path $env:BOARD_RUN $req; if (-not (Test-Path -LiteralPath $rp -PathType Leaf) -or (Get-Item -LiteralPath $rp).Length -le 0) { throw ('missing or empty copied manifest: ' + $rp) } }; $sheetsDir = Join-Path $env:BOARD_RUN 'sheets'; if (-not (Test-Path -LiteralPath $sheetsDir -PathType Container)) { throw ('missing copied sheets directory: ' + $sheetsDir) }; $sheetPngs = @(Get-ChildItem -LiteralPath $sheetsDir -Filter '*.png' -File | Where-Object { $_.Length -gt 0 }); if ($sheetPngs.Count -le 0) { throw ('no nonempty PNG sheets in: ' + $sheetsDir) }; $man = [IO.File]::ReadAllText((Join-Path $env:BOARD_RUN 'bake_manifest.json')) | ConvertFrom-Json; $expectedSheets = New-Object System.Collections.Generic.List[string]; if ($man.PSObject.Properties['overview_sheet'] -and $man.overview_sheet -and $man.overview_sheet.path) { $expectedSheets.Add([IO.Path]::GetFileName($man.overview_sheet.path)) }; if ($man.PSObject.Properties['assets'] -and $man.assets) { foreach ($prop in $man.assets.PSObject.Properties) { $a = $prop.Value; if ($a.PSObject.Properties['contact_strip'] -and $a.contact_strip -and $a.contact_strip.path) { $expectedSheets.Add([IO.Path]::GetFileName($a.contact_strip.path)) }; if ($a.PSObject.Properties['native_crops'] -and $a.native_crops -and $a.native_crops.PSObject.Properties['sheet'] -and $a.native_crops.sheet -and $a.native_crops.sheet.path) { $expectedSheets.Add([IO.Path]::GetFileName($a.native_crops.sheet.path)) } } }; foreach ($sn in $expectedSheets) { $sp = Join-Path $sheetsDir $sn; if (-not (Test-Path -LiteralPath $sp -PathType Leaf) -or (Get-Item -LiteralPath $sp).Length -le 0) { throw ('missing or empty copied sheet: ' + $sp) } }"
if errorlevel 1 (call "%JW%" fail "copied board run missing or empty manifests or sheets: %BOARD_RUN%" & exit /b 1)
powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; $dst = Join-Path $env:BOARD_DEST 'latest_run.txt'; $tmp = Join-Path $env:BOARD_DEST ('latest_run.' + [guid]::NewGuid().ToString('N') + '.tmp'); $val = $env:BOARD_RUN + [Environment]::NewLine; try { [IO.File]::WriteAllText($tmp, $val, (New-Object Text.UTF8Encoding $false)); if (Test-Path -LiteralPath $dst) { [IO.File]::Replace($tmp, $dst, [NullString]::Value) } else { [IO.File]::Move($tmp, $dst) }; $got = ([IO.File]::ReadAllText($dst)).Trim(); if ($got -cne $env:BOARD_RUN) { throw 'pointer content mismatch' } } catch { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }; Write-Error $_.Exception.Message; exit 1 }"
if errorlevel 1 (call "%JW%" fail "failed to atomically update latest_run.txt pointer to %BOARD_RUN%" & exit /b 1)
call "%JW%" note "Stage 1 Pick A verified raw strips and 1:1 512px crops ready in %BOARD_RUN% and recorded in latest_run.txt"
exit /b 0

:render_fail
set "PC_GPU_MODE="
set "PC_GPU_SHARED_WHY="
popd
exit /b %RENDER_RC%

:preflight_py
set "PREFLIGHT_RAN=1"
"%JW_PIL%" -B -c "import PIL, numpy; print('PIL_NUMPY_OK', getattr(PIL, '__version__', 'ok'), getattr(numpy, '__version__', 'ok'))"
exit /b %ERRORLEVEL%

:wants_asset
if not defined ASSETS_NORM exit /b 0
set "W_ASSET=%~1"
set "W_BUILDER=%~2"
set "W_FACTION=%~3"
powershell.exe -NoProfile -Command "$items = @($env:ASSETS_NORM.Split(',')); if ($items -contains $env:W_ASSET -or $items -contains $env:W_BUILDER -or $items -contains $env:W_FACTION) { exit 0 } else { exit 1 }"
exit /b %ERRORLEVEL%

:sim_one
call :wants_asset %1 %2 %3
if errorlevel 1 exit /b 0
set "STEP_RAN="
call :step_sim_one %1 %2 > "%OJ_OUT%\sim_%2.txt" 2>&1
set "SIM_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open sim log: %OJ_OUT%\sim_%2.txt" & exit /b 1)
if not "%SIM_RC%"=="0" exit /b %SIM_RC%
if not exist "%B%\%1\mantaflow.json" (call "%JW%" fail "sim %2 produced no mantaflow.json" & exit /b 1)
exit /b 0

:step_sim_one
set "STEP_RAN=1"
set "PC_GPU_MODE=none"
set "JW_STEP=sim %2 Mantaflow 192" & set "JW_EXPECT=%B%\%1\mantaflow.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/death_pick_a/bake_all.py -- "%B%" --phase sim --assets %1
set "STEP_INNER_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
exit /b %STEP_INNER_RC%

:render_one
call :wants_asset %1 %2 %3
if errorlevel 1 exit /b 0
set "STEP_RAN="
call :step_render_one %1 %2 > "%OJ_OUT%\render_%2.txt" 2>&1
set "STEP_RENDER_RC=%ERRORLEVEL%"
if not defined STEP_RAN (call "%JW%" fail "failed to open render log: %OJ_OUT%\render_%2.txt" & exit /b 1)
if not "%STEP_RENDER_RC%"=="0" exit /b %STEP_RENDER_RC%
if not exist "%B%\%1\lit_15.png" (call "%JW%" fail "render %2 produced no lit_15.png" & exit /b 1)
if not exist "%B%\bake.json" (call "%JW%" fail "render %2 produced no bake.json" & exit /b 1)
exit /b 0

:step_render_one
set "STEP_RAN=1"
set "PC_GPU_SHARED_WHY=offline Cycles death flipbook render that times nothing, so it shares the GPU"
set "PC_GPU_MODE=shared"
set "JW_STEP=render %2 Cycles GPU 512" & set "JW_EXPECT=%B%\%1\lit_15.png;%B%\bake.json" & call "%JW%" run 3600 "%JW_BLENDER%" -b -t 8 --python-exit-code 1 -P tools/blender/vfx/death_pick_a/bake_all.py -- "%B%" --phase render --assets %1 --tile 512
set "STEP_INNER_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "PC_GPU_SHARED_WHY="
exit /b %STEP_INNER_RC%

:step_pack
set "STEP_RAN=1"
set "PC_GPU_MODE=none"
set "JW_STEP=pack verify and signoff sheets" & set "JW_EXPECT=%P%\bake_manifest.json;%P%\quality_report.json" & call "%JW%" run 1800 "%JW_PIL%" -B tools/blender/vfx/death_pick_a/pack_and_sheets.py "%B%" "%P%" --commit %PIN_NEW% %ASSET_ARG%
set "STEP_PACK_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
exit /b %STEP_PACK_RC%
