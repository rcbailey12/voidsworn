@echo off
rem Issue 2662 (R512 / R517 run 1 look-dev preview + folded #1502 sky banding + #207 scene gate).
rem Board GPU job, run ONLY after GitHub checks are green and review passes.
rem Usage: capture_sky_2662.bat AFTER_SHA [BEFORE_SHA]
rem   AFTER_SHA   required exact 40-hex commit SHA to test (no HEAD fallback).
rem   BEFORE_SHA  optional exact 40-hex base commit SHA for Map/Podium before-vs-after
rem               (defaults to main base 3a4ed12f9dd4df7391fc879cecb537934b1f5197).
rem Isolation (RULEBOOK 3.4 / 3.5):
rem   - Fresh isolated checkouts inside %OJ_OUT%\old and %OJ_OUT%\new (OJ_SLOTS=0; never touches shared slots).
rem   - Both AFTER_SHA and BEFORE_SHA are checked out and verified BEFORE any GPU capture runs.
rem   - Every output stays strictly inside %OJ_OUT% (raw\, bench207\, sheets\; no external copy paths).
setlocal EnableExtensions

set "AFTER=%~1"
set "BEFORE=%~2"
if not defined BEFORE set "BEFORE=3a4ed12f9dd4df7391fc879cecb537934b1f5197"

if not defined AFTER (
  echo FAILED: AFTER_SHA is required ^(40-hex commit SHA^). Usage: capture_sky_2662.bat AFTER_SHA [BEFORE_SHA]
  exit /b 2
)
powershell -NoProfile -Command "if ('%AFTER%' -notmatch '^[0-9a-fA-F]{40}$') { exit 1 }"
if errorlevel 1 (
  echo FAILED: AFTER_SHA must be a full 40-hex SHA, got "%AFTER%"
  exit /b 2
)
powershell -NoProfile -Command "if ('%BEFORE%' -notmatch '^[0-9a-fA-F]{40}$') { exit 1 }"
if errorlevel 1 (
  echo FAILED: BEFORE_SHA must be a full 40-hex SHA, got "%BEFORE%"
  exit /b 2
)

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo FAILED: no tools_live\current.txt & exit /b 2)
set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not exist "%HEAD%" (echo FAILED: missing tools_live PC job head & exit /b 2)

rem Fresh isolated checkouts inside %OJ_OUT% (never touch shared warm slots).
set "OJ_SLOTS=0"
set "OJ_NEED_HULLS=V16_37 D20_23 D21_23"
call "%HEAD%" init sky2662 2662 "godot pil"
if errorlevel 1 exit /b %ERRORLEVEL%

set "RAW=%OJ_OUT%\raw"
set "BENCH207=%OJ_OUT%\bench207"
set "REVIEW=%OJ_OUT%\sheets"
set "BUILDER=%OJ_OUT%\build_sky_2662_sheets.py"
set "MP_SCRIPT=%OJ_OUT%\capture_map_podium.gd"
set "PICTURE_PYTHON=%JW_PIL%"

mkdir "%RAW%"
if errorlevel 1 (call "%JW%" fail "create raw output folder" & goto tail)
mkdir "%BENCH207%"
if errorlevel 1 (call "%JW%" fail "create bench207 output folder" & goto tail)
mkdir "%REVIEW%"
if errorlevel 1 (call "%JW%" fail "create sheets output folder" & goto tail)

rem ---- Phase 1: Resolve and check out BOTH BEFORE_SHA (old) and AFTER_SHA (new) upfront before any GPU work
call "%HEAD%" checkout old "%BEFORE%"
if errorlevel 1 goto tail
set "OLD_REPO=%OJ_REPO%"

call "%HEAD%" checkout new "%AFTER%"
if errorlevel 1 goto tail
set "NEW_REPO=%OJ_REPO%"
call "%HEAD%" ships
if errorlevel 1 goto tail

copy /y "%NEW_REPO%\contrib\opus\pc\sky\build_sky_2662_sheets.py" "%BUILDER%" > nul
if errorlevel 1 (call "%JW%" fail "copy sheet builder" & goto tail)
copy /y "%NEW_REPO%\contrib\opus\pc\sky\capture_map_podium.gd" "%MP_SCRIPT%" > nul
if errorlevel 1 (call "%JW%" fail "copy map/podium capture script" & goto tail)

set "PICTURE_SOURCE_REPO=%NEW_REPO%"
set "PICTURE_STAMP_TOOL=%NEW_REPO%\tools\picture_provenance.py"

set "JW_STEP=import new assets"
call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%NEW_REPO%\godot" --import > "%OJ_OUT%\import_new.txt" 2>&1
if errorlevel 1 goto tail

rem 1. 4K native 1:1 hero crops (HS1..3, P1 A/B 2048/1024/512, ST-B stars, gas detail, motion, variants, orbit)
call :shot "heroes_4k" 3840x2160 "%RAW%\hs3_crop_4k.png;%RAW%\p1_2048_crop_4k.png;%RAW%\heroes_4k_meta.json" ""
if errorlevel 1 goto tail

rem 2. 1080p full in-battle cohesion + mirror-sphere radiance cubemap probe
call :shot "battle_1080" 1920x1080 "%RAW%\battle_hs3_c170.png;%RAW%\ship_transit_c26.png;%RAW%\hull_reflection_c26.png;%RAW%\radiance_probe.json;%RAW%\radiance_probe_on.png" ""
if errorlevel 1 goto tail

rem 3. Folded #1502 banding A/B verification (same-seed RGBA8 before vs RGBA16F after on nebula_storm and deep_storm)
call :shot "banding" 1920x1080 "%RAW%\banding_nebula_storm_gas_before.png;%RAW%\banding_nebula_storm_gas_after.png;%RAW%\banding_metrics.json" ""
if errorlevel 1 goto tail

rem 4. After Map (Sector 3) and Flagship Podium Hollow Sun parity shots
call :map_podium "%NEW_REPO%" "after" "%RAW%\after_map_hollow_sun.png;%RAW%\after_podium_hollow_sun.png"
if errorlevel 1 goto tail

rem 5. Diagnostic preview A/B timing + same-seed RGBA8 vs RGBA16F bake/load/VRAM A/B (GPU solo)
call :shot "timing" 1920x1080 "%RAW%\timing_1920x1080.json" "solo"
if errorlevel 1 goto tail
call :shot "timing" 3840x2160 "%RAW%\timing_3840x2160.json" "solo"
if errorlevel 1 goto tail

rem 6. Binding RULEBOOK 3.9 / #207 scene gate benchmark (20-ship 8/6/4/2 scene, base 1080p + res_2160 4K, GPU solo)
set "JW_STEP=scene_gate_207"
set "JW_EXPECT=%BENCH207%\scene_gate.json"
set "PC_GPU_MODE=solo"
call "%JW%" run 2400 "%JW_GODOT%" --path "%NEW_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%BENCH207%" --modes base,res_2160 --sessions 1 --warmup 120 --frames 360 --build-wait-s 240 > "%OJ_OUT%\log_scene_gate_207.txt" 2>&1
set "SG_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%SG_RC%"=="0" goto tail
findstr /c:"[scene_gate] DONE" "%OJ_OUT%\log_scene_gate_207.txt" > nul
if errorlevel 1 (call "%JW%" fail "scene_gate_207 missing DONE marker" & goto tail)

rem ---- Phase 2: Import BEFORE_SHA (already checked out in Phase 1) and capture Map/Podium before parity shots
set "PICTURE_SOURCE_REPO=%OLD_REPO%"
set "JW_STEP=import old assets"
call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OLD_REPO%\godot" --import > "%OJ_OUT%\import_old.txt" 2>&1
if errorlevel 1 goto tail

call :map_podium "%OLD_REPO%" "before" "%RAW%\before_map_hollow_sun.png;%RAW%\before_podium_hollow_sun.png"
if errorlevel 1 goto tail

rem ---- Phase 3: Compose labelled <=720 px look-dev contact sheets strictly inside %OJ_OUT%\sheets
set "PICTURE_SOURCE_REPO=%NEW_REPO%"
set "JW_STEP=compose look-dev sheets"
set "JW_EXPECT=%REVIEW%\PASS.txt;%REVIEW%\summary_2662.md"
call "%JW%" run 300 "%JW_PIL%" "%BUILDER%" "%NEW_REPO%\tools" "%RAW%" "%BENCH207%" "%REVIEW%" > "%OJ_OUT%\sheets.txt" 2>&1
if errorlevel 1 goto tail

:tail
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:shot
set "S_PART=%~1"
set "S_RES=%~2"
set "JW_EXPECT=%~3"
set "S_SOLO=%~4"
set "JW_STEP=sky_%S_PART%_%S_RES%"
set "S_LOG=%OJ_OUT%\log_%S_PART%_%S_RES%.txt"
if /i "%S_SOLO%"=="solo" set "PC_GPU_MODE=solo"
call "%JW%" run 1800 "%JW_GODOT%" --path "%NEW_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution %S_RES% --script res://world/stop_sky_shots.gd -- --mode r512_lookdev --part %S_PART% --res %S_RES% --quality max --out "%RAW%" > "%S_LOG%" 2>&1
set "S_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%S_RC%"=="0" exit /b %S_RC%
findstr /c:"SKY_R512_DONE" "%S_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing SKY_R512_DONE" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%S_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %S_LOG%" & exit /b 1)
exit /b 0

:map_podium
set "MP_REPO=%~1"
set "MP_PREFIX=%~2"
set "JW_EXPECT=%~3"
set "JW_STEP=map_podium_%MP_PREFIX%"
set "MP_LOG=%OJ_OUT%\log_map_podium_%MP_PREFIX%.txt"
call "%JW%" run 900 "%JW_GODOT%" --path "%MP_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1280x720 --script "%MP_SCRIPT%" -- --out "%RAW%" --prefix %MP_PREFIX% > "%MP_LOG%" 2>&1
set "MP_RC=%ERRORLEVEL%"
if not "%MP_RC%"=="0" exit /b %MP_RC%
findstr /c:"MAP_PODIUM_DONE" "%MP_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing MAP_PODIUM_DONE" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%MP_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %MP_LOG%" & exit /b 1)
exit /b 0
