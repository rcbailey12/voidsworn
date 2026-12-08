@echo off
rem Issue 2662 (R512 / R517 look-dev and reachable battle context + folded #1502 sky banding).
rem Board GPU job, run ONLY after GitHub checks are green and review passes.
rem Usage: capture_sky_2662.bat AFTER_SHA RUN [BEFORE_SHA]
rem   AFTER_SHA   required exact 40-hex commit SHA to test (no HEAD fallback).
rem   RUN         required issue run number (12 or later, with all Sheet H receipts).
rem   BEFORE_SHA  optional exact 40-hex base commit SHA for Map/Podium and #1502 before-vs-after
rem               (defaults to the merge-base of AFTER_SHA and the checkout mirror's main).
rem Isolation (RULEBOOK 3.4 / 3.5):
rem   - Warm GPU slots, with one lease at a time. Share the slot when the import inputs agree.
rem   - Fresh isolated world bake caches inside %OJ_OUT%\world_cache_new and %OJ_OUT%\world_cache_old (VS_WORLD_CACHE).
rem   - Both pins are verified before any GPU capture runs. Only the before pictures are cached between runs.
rem   - After this attempt passes, the Board queues timing_sky_2662.bat at the back of the GPU queue.
setlocal EnableExtensions DisableDelayedExpansion

set "AFTER=%~1"
set "SKY_SHEET_RUN=%~2"
set "BEFORE=%~3"

if not defined AFTER (
  echo FAILED: AFTER_SHA is required ^(40-hex commit SHA^). Usage: capture_sky_2662.bat AFTER_SHA RUN [BEFORE_SHA]
  exit /b 2
)
powershell -NoProfile -Command "if ($env:SKY_SHEET_RUN -notmatch '^[1-9][0-9]{0,8}$' -or [int]$env:SKY_SHEET_RUN -lt 12) { exit 1 }"
if errorlevel 1 (
  echo FAILED: pass the issue run number ^(12 or later^) as the second argument.
  echo Usage: capture_sky_2662.bat AFTER_SHA RUN [BEFORE_SHA]
  exit /b 2
)
powershell -NoProfile -Command "if ($env:AFTER -notmatch '^[0-9a-fA-F]{40}$') { exit 1 }"
if errorlevel 1 (
  echo FAILED: AFTER_SHA must be a full 40-hex SHA, got "%AFTER%"
  exit /b 2
)
powershell -NoProfile -Command "if ($env:BEFORE -and $env:BEFORE -notmatch '^[0-9a-fA-F]{40}$') { exit 1 }"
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

set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_SLOT_AVOID="
set "OJ_SHARED_WORLD=0"
set "PC_GPU_MODE=none"
set "SLOT_RELEASED="
set "SLOT_LAYOUT="
set "OJ_NEED_HULLS=V16_37 D20_23 D21_23"
set "JW_CAPTURE_FIRST=1"
call "%HEAD%" init sky2662 2662 "godot pil"
if errorlevel 1 exit /b %ERRORLEVEL%
if defined PC_GPU_QUEUE_TOKEN if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (call "%JW%" fail "queue sky with PC_GPU_QUEUE=staged" & goto tail)
if defined CODEX_SLOT_ATTEMPT (call "%JW%" fail "queue sky separately from a Codex slot" & goto tail)

set "RAW=%OJ_OUT%\raw"
if not defined SKY_REVIEW_ROOT set "SKY_REVIEW_ROOT=%VT%\board\issue-2662\shots"
set "SKY_FILES=%~dp0sky_2662_files.py"
if not exist "%SKY_FILES%" (call "%JW%" fail "sky_2662_files.py missing next to this launcher; queue the launcher with its companion files (Artoo, PR 2746)" & goto tail)
set "CACHE_NEW=%OJ_OUT%\world_cache_new"
set "CACHE_OLD=%OJ_OUT%\world_cache_old"
set "BUILDER=%OJ_OUT%\build_sky_2662_sheets.py"
set "MP_SCRIPT=%OJ_OUT%\capture_map_podium.gd"
set "BAND_SCRIPT=%OJ_OUT%\capture_banding_ab.gd"
set "STAMP_TOOLS=%OJ_OUT%\stamp_tools"
set "PICTURE_PYTHON=%JW_PIL%"

mkdir "%RAW%"
if errorlevel 1 (call "%JW%" fail "create raw output folder" & goto tail)
mkdir "%CACHE_NEW%"
if errorlevel 1 (call "%JW%" fail "create world_cache_new folder" & goto tail)
set "VS_WORLD_CACHE=%CACHE_NEW%"
set "VS_SHEET_HIDE_SHIPS="

rem ---- Phase 1: Verify both pins before launching Godot. Only the current leg needs a checked-out project.
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotcompare "%OJ_OUT%\sky_pins.txt" "%AFTER%" "%BEFORE%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "verify and compare sky pins" & goto tail)
for /f "usebackq tokens=1-3" %%A in ("%OJ_OUT%\sky_pins.txt") do (
  set "AFTER=%%A"
  set "BEFORE=%%B"
  set "SLOT_LAYOUT=%%C"
)
if not defined SLOT_LAYOUT (call "%JW%" fail "missing sky slot plan" & goto tail)
call "%HEAD%" checkout new "%AFTER%"
if errorlevel 1 goto tail
set "NEW_REPO=%OJ_REPO%"
set "VS_SKY_HDR_BAKE=0"
call "%HEAD%" ships
if errorlevel 1 goto tail

copy /y "%NEW_REPO%\contrib\opus\pc\sky\build_sky_2662_sheets.py" "%BUILDER%" > nul
if errorlevel 1 (call "%JW%" fail "copy sheet builder" & goto tail)
copy /y "%NEW_REPO%\contrib\opus\pc\sky\capture_map_podium.gd" "%MP_SCRIPT%" > nul
if errorlevel 1 (call "%JW%" fail "copy map/podium capture script" & goto tail)
copy /y "%NEW_REPO%\contrib\opus\pc\sky\capture_banding_ab.gd" "%BAND_SCRIPT%" > nul
if errorlevel 1 (call "%JW%" fail "copy banding A/B capture script" & goto tail)

mkdir "%STAMP_TOOLS%" || (call "%JW%" fail "create picture tools folder" & goto tail)
for %%F in (picture_provenance.py picture_font.json) do (
  copy /y "%NEW_REPO%\tools\%%F" "%STAMP_TOOLS%\" > nul
  if errorlevel 1 (call "%JW%" fail "stage %%F from AFTER" & goto tail)
)
set "PICTURE_SOURCE_REPO=%NEW_REPO%"
set "PICTURE_STAMP_TOOL=%STAMP_TOOLS%\picture_provenance.py"
set "LB_IMPORT_LIMIT=5400"
set "LB_IMPORT_STATE=%OJ_OUT%\sky_import.txt"
set "LB_IMPORT_KEY=%AFTER%"
call "%OJ_HERE%look_bench_import.bat" "%NEW_REPO%\godot" "%OJ_OUT%\import_new.txt"
if errorlevel 1 goto tail

rem Ordinary battle launch proof. No look-dev setup, and the bake format follows the game default.
if %SKY_SHEET_RUN% GEQ 16 (
  set "VS_SKY_HDR_BAKE="
  call :shot "player_1080" 1920x1080 "%RAW%\player_default_hs_c170.png;%RAW%\player_default_gal_c170.png;%RAW%\player_default_1080.json"
  if errorlevel 1 goto tail
)
set "VS_SKY_HDR_BAKE=0"

rem 1. Sheet H uses native 1080p HUD frames of both heroes at both radii plus the unsearched Home view in three seeds.
set "CONTEXT_EXPECT=%RAW%\spread_1080.json;%RAW%\context_1080.json;%RAW%\spread_2662_default_c170.png;%RAW%\spread_2663_default_c170.png;%RAW%\spread_2664_default_c170.png"
if %SKY_SHEET_RUN% GEQ 19 set "CONTEXT_EXPECT=%CONTEXT_EXPECT%;%RAW%\seeded_sun_1080.json"
call :shot "context_1080" 1920x1080 "%CONTEXT_EXPECT%"
if errorlevel 1 goto tail

rem Extra 4K native 1:1 hero crops (HS1..3, P1 export A/B, ST-B stars, gas detail, motion, variants, orbit).
call :shot "heroes_4k" 3840x2160 "%RAW%\hs3_crop_4k.png;%RAW%\p1_2048_crop_4k.png;%RAW%\heroes_4k_meta.json"
if errorlevel 1 goto tail

rem 2. 1080p full in-battle cohesion + isolated Sun/Galaxy radiance probes + live cubemap update canary
call :shot "battle_1080" 1920x1080 "%RAW%\battle_hs3_c170.png;%RAW%\ship_transit_c26.png;%RAW%\ship_transit_entry_c26.png;%RAW%\ship_transit_exit_c26.png;%RAW%\hull_reflection_before_c26.png;%RAW%\hull_reflection_after_c26.png;%RAW%\radiance_probe.json;%RAW%\radiance_probe_sun_only.png;%RAW%\radiance_probe_gal_only.png"
if errorlevel 1 goto tail

rem 3. Folded #1502 candidate (AFTER_SHA) banding capture (actual safe_ang + use_debanding + RGBA16F bake)
set "VS_SKY_HDR_BAKE=1"
call :banding_ab "%NEW_REPO%" "after" "%RAW%\banding_nebula_storm_gas_after.png;%RAW%\banding_nebula_storm_sun_after.png;%RAW%\banding_deep_storm_gas_after.png;%RAW%\banding_deep_storm_sun_after.png;%RAW%\banding_after_metrics.json"
if errorlevel 1 goto tail
set "VS_SKY_HDR_BAKE=0"
call :banding_ab "%NEW_REPO%" "after_8bit" "%RAW%\banding_nebula_storm_gas_after_8bit.png;%RAW%\banding_nebula_storm_sun_after_8bit.png;%RAW%\banding_deep_storm_gas_after_8bit.png;%RAW%\banding_deep_storm_sun_after_8bit.png;%RAW%\banding_after_8bit_metrics.json"
if errorlevel 1 goto tail

rem 4. Candidate (AFTER_SHA) Map (Sector 3) and Flagship Podium Hollow Sun parity shots (seeded rng)
call :map_podium "%NEW_REPO%" "after" "%RAW%\after_map_hollow_sun.png;%RAW%\after_podium_hollow_sun.png"
if errorlevel 1 goto tail

rem ---- Phase 2: Base Map/Podium and #1502 banding. A split hands the first lease back before asking for the second.
set "PC_GPU_MODE=none"
set "JW_STEP=sky before cache lookup"
set "JW_EXPECT="
rem A miss is normal. The helper writes before_commit.txt only for a complete, verified hit.
call "%JW%" run 120 "%JW_PIL%" "%SKY_FILES%" get "%SKY_REVIEW_ROOT%" "%BEFORE%" "%RAW%" "%MP_SCRIPT%" "%BAND_SCRIPT%" "%~f0" > "%OJ_OUT%\before_lookup.txt" 2>&1
set "SKY_FILE_RC=%ERRORLEVEL%"
type "%OJ_OUT%\before_lookup.txt" >> "%OJ_ST%"
if not "%SKY_FILE_RC%"=="0" goto tail
if exist "%RAW%\before_commit.txt" goto capture_ready
mkdir "%CACHE_OLD%"
if errorlevel 1 (call "%JW%" fail "create world_cache_old folder" & goto tail)
set "VS_WORLD_CACHE=%CACHE_OLD%"
if /i "%BEFORE%"=="%AFTER%" goto sky_old_ready
if "%SLOT_LAYOUT%"=="split" (
  for %%S in ("%NEW_REPO%\..") do for %%D in ("%%~fS") do set "OJ_SLOT_AVOID=%%~nxD"
  call :release_slot
  if errorlevel 1 goto tail
  move /y "%OJ_OUT%\slot.txt" "%OJ_OUT%\slot_new.txt" > nul
  if errorlevel 1 (call "%JW%" fail "archive AFTER lease receipt" & goto tail)
)
call "%HEAD%" checkout old "%BEFORE%"
if errorlevel 1 goto tail
set "OJ_SLOT_AVOID="
call "%HEAD%" ships
if errorlevel 1 goto tail
:sky_old_ready
set "OLD_REPO=%OJ_REPO%"
set "PICTURE_SOURCE_REPO=%OLD_REPO%"
set "LB_IMPORT_KEY=%BEFORE%"
call "%OJ_HERE%look_bench_import.bat" "%OLD_REPO%\godot" "%OJ_OUT%\import_old.txt"
if errorlevel 1 goto tail

call :map_podium "%OLD_REPO%" "before" "%RAW%\before_map_hollow_sun.png;%RAW%\before_podium_hollow_sun.png"
if errorlevel 1 goto tail

set "VS_SKY_HDR_BAKE="
call :banding_ab "%OLD_REPO%" "before" "%RAW%\banding_nebula_storm_gas_before.png;%RAW%\banding_nebula_storm_sun_before.png;%RAW%\banding_deep_storm_gas_before.png;%RAW%\banding_deep_storm_sun_before.png;%RAW%\banding_before_metrics.json"
if errorlevel 1 goto tail

rem ---- Phase 3: Leave the exact-pinned visual inputs for the separate timing and final review job.
call :release_slot
if errorlevel 1 goto tail
set "SLOT_RELEASED=1"
set "PC_GPU_MODE=none"
set "JW_STEP=save sky before cache"
set "JW_EXPECT=%RAW%\before_commit.txt"
call "%JW%" run 120 "%JW_PIL%" "%SKY_FILES%" put "%SKY_REVIEW_ROOT%" "%BEFORE%" "%RAW%" "%MP_SCRIPT%" "%BAND_SCRIPT%" "%~f0" > "%OJ_OUT%\before_save.txt" 2>&1
set "SKY_FILE_RC=%ERRORLEVEL%"
type "%OJ_OUT%\before_save.txt" >> "%OJ_ST%"
if not "%SKY_FILE_RC%"=="0" goto tail
:capture_ready
> "%OJ_OUT%\capture_ready.txt" echo %AFTER% %BEFORE% %SKY_SHEET_RUN%
if not exist "%OJ_OUT%\capture_ready.txt" (call "%JW%" fail "write sky capture receipt" & goto tail)
>> "%OJ_ST%" echo timing handoff: queue timing_sky_2662.bat %OJ_LEAF% after capture PASS

:tail
rem Confined tail: release even on failure and verify Ryan's options. The next job makes the final relay.
if not defined SLOT_RELEASED call :release_slot
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" hashes "%OJ_OUT%\real_options_after.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not hash Ryan's real options after the job" & goto tail_end)
fc /b "%OJ_OUT%\real_options_before.txt" "%OJ_OUT%\real_options_after.txt" > nul 2>&1
if errorlevel 1 (call "%JW%" fail "Ryan's real options changed during the job" & goto tail_end)
>> "%OJ_ST%" echo Ryan's real options unchanged (battle_opts.json, board_look.cfg)
:tail_end
call "%JW%" end
exit /b %ERRORLEVEL%

:release_slot
if not exist "%OJ_OUT%\slot.txt" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotrelease "%OJ_OUT%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "release sky slot" & exit /b 1)
exit /b 0

:shot
set "S_PART=%~1"
set "S_RES=%~2"
set "JW_EXPECT=%~3"
set "JW_STEP=sky_%S_PART%_%S_RES%"
set "S_LOG=%OJ_OUT%\log_%S_PART%_%S_RES%.txt"
set "S_MODE=r512_lookdev"
set "S_DONE=SKY_R512_DONE"
set "S_QUALITY=--quality max"
if /i "%S_PART%"=="player_1080" (
  set "S_MODE=r512_player"
  set "S_DONE=SKY_R512_PLAYER_DONE"
  set "S_QUALITY="
)
set "PC_GPU_MODE="
call "%JW%" run 1800 "%JW_GODOT%" --path "%NEW_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution %S_RES% --script res://world/stop_sky_shots.gd -- --mode %S_MODE% --part %S_PART% --res %S_RES% %S_QUALITY% --out "%RAW%" > "%S_LOG%" 2>&1
set "S_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%S_RC%"=="0" exit /b %S_RC%
findstr /c:"%S_DONE%" "%S_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing %S_DONE%" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%S_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %S_LOG%" & exit /b 1)
exit /b 0

:map_podium
set "MP_REPO=%~1"
set "MP_PREFIX=%~2"
set "JW_EXPECT=%~3"
set "JW_STEP=map_podium_%MP_PREFIX%"
set "MP_LOG=%OJ_OUT%\log_map_podium_%MP_PREFIX%.txt"
set "PC_GPU_MODE="
call "%JW%" run 900 "%JW_GODOT%" --path "%MP_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1280x720 --script "%MP_SCRIPT%" -- --out "%RAW%" --prefix %MP_PREFIX% > "%MP_LOG%" 2>&1
set "MP_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%MP_RC%"=="0" exit /b %MP_RC%
findstr /c:"MAP_PODIUM_DONE" "%MP_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing MAP_PODIUM_DONE" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%MP_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %MP_LOG%" & exit /b 1)
exit /b 0

:banding_ab
set "BD_REPO=%~1"
set "BD_PREFIX=%~2"
set "JW_EXPECT=%~3"
set "JW_STEP=banding_ab_%BD_PREFIX%"
set "BD_LOG=%OJ_OUT%\log_banding_ab_%BD_PREFIX%.txt"
set "PC_GPU_MODE="
call "%JW%" run 1200 "%JW_GODOT%" --path "%BD_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 --script "%BAND_SCRIPT%" -- --out "%RAW%" --prefix %BD_PREFIX% --quality max --legacy-sky-control > "%BD_LOG%" 2>&1
set "BD_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%BD_RC%"=="0" exit /b %BD_RC%
findstr /c:"BANDING_AB_DONE" "%BD_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing BANDING_AB_DONE" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%BD_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %BD_LOG%" & exit /b 1)
exit /b 0
