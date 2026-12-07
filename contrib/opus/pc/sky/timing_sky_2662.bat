@echo off
rem Issue 2662. Queue at the back after capture_sky_2662.bat passes.
rem Usage: timing_sky_2662.bat CAPTURE_ATTEMPT (the out_... folder name from the capture status).
rem Queue wrapper: rem PC_GPU_QUEUE=staged 1 4
rem The watchdog books each measurement solo. Checkout, import, sheets and relay book no GPU.
setlocal EnableExtensions DisableDelayedExpansion
set "CAPTURE_ATTEMPT=%~1"
powershell -NoProfile -Command "if ($env:CAPTURE_ATTEMPT -notmatch '^out_[0-9]{8}_[0-9]{6}_[0-9]+$') { exit 1 }"
if errorlevel 1 (echo FAILED: pass the out_ folder name from a successful sky capture & exit /b 2)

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
set "OJ_NEED_HULLS=V16_37 D20_23 D21_23"
set "PC_GPU_MODE=none"
set "JW_CAPTURE_FIRST=1"
set "SLOT_RELEASED="
call "%HEAD%" init sky2662_timing 2662 "godot pil"
if errorlevel 1 exit /b %ERRORLEVEL%
if defined PC_GPU_QUEUE_TOKEN if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (call "%JW%" fail "queue sky timing with PC_GPU_QUEUE=staged" & goto tail)
if defined CODEX_SLOT_ATTEMPT (call "%JW%" fail "queue sky timing separately from a Codex slot" & goto tail)
if not exist "%~dp0sky_2662_files.py" (call "%JW%" fail "sky_2662_files.py missing next to this launcher; queue the launcher with its companion files (Artoo, PR 2746)" & goto tail)

set "CAPTURE=%VT%\sky2662\%CAPTURE_ATTEMPT%"
set "RAW=%OJ_OUT%\raw"
set "BENCH207=%OJ_OUT%\bench207"
set "REVIEW=%OJ_OUT%\sheets"
set "VS_WORLD_CACHE=%OJ_OUT%\world_cache"
set "VS_SHEET_HIDE_SHIPS="
set "VS_SKY_HDR_BAKE=0"
set "JW_STEP=stage completed sky capture"
set "JW_EXPECT=%OJ_OUT%\capture_ready.txt"
call "%JW%" run 120 "%JW_PIL%" "%~dp0sky_2662_files.py" stage "%CAPTURE%" "%OJ_OUT%" > "%OJ_OUT%\stage_capture.txt" 2>&1
if errorlevel 1 (type "%OJ_OUT%\stage_capture.txt" >> "%OJ_ST%" & goto tail)
type "%OJ_OUT%\stage_capture.txt" >> "%OJ_ST%"
for /f "usebackq tokens=1,3" %%A in ("%OJ_OUT%\capture_ready.txt") do (
  set "AFTER=%%A"
  set "SKY_SHEET_RUN=%%B"
)
if not defined SKY_REVIEW_ROOT set "SKY_REVIEW_ROOT=%VT%\board\issue-2662\shots"
set "BOARD_SHOTS=%SKY_REVIEW_ROOT%\run-%SKY_SHEET_RUN%-%AFTER%"

mkdir "%BENCH207%" || (call "%JW%" fail "create bench207 output folder" & goto tail)
mkdir "%REVIEW%" || (call "%JW%" fail "create sheets output folder" & goto tail)
mkdir "%VS_WORLD_CACHE%" || (call "%JW%" fail "create timing world cache folder" & goto tail)
call "%HEAD%" checkout timing "%AFTER%"
if errorlevel 1 goto tail
call "%HEAD%" ships
if errorlevel 1 goto tail
fc /b "%OJ_OUT%\new_ships_identity.txt" "%OJ_OUT%\timing_ships_identity.txt" > nul 2>&1
if errorlevel 1 (call "%JW%" fail "fleet differs from sky capture, recapture pictures before measuring" & goto tail)
set "LB_IMPORT_KEY=%AFTER%"
set "LB_IMPORT_STATE=%OJ_OUT%\sky_import.txt"
set "LB_IMPORT_LIMIT=5400"
call "%OJ_HERE%look_bench_import.bat" "%OJ_REPO%\godot" "%OJ_OUT%\import.txt"
if errorlevel 1 goto tail

rem Diagnostic preview and same-seed RGBA8 vs RGBA16F bake/load/VRAM.
call :timing_ab 1920x1080
if errorlevel 1 goto tail
call :timing_ab 3840x2160
if errorlevel 1 goto tail

rem Binding #207 uses ordinary player sky defaults, without the capture bake override.
set "VS_SKY_HDR_BAKE="
set "PC_GPU_MODE=solo"
set "JW_STEP=scene_gate_207"
set "JW_EXPECT=%BENCH207%\scene_gate.json"
call "%JW%" run 2400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%BENCH207%" --modes base,res_2160 --sessions 1 --warmup 120 --frames 360 --build-wait-s 240 > "%OJ_OUT%\log_scene_gate_207.txt" 2>&1
if errorlevel 1 goto tail
call :check_log "[scene_gate] DONE" "%OJ_OUT%\log_scene_gate_207.txt"
if errorlevel 1 goto tail

rem Keep all the existing review gates. The pinned builder consumes these new receipts and the visual inputs.
call :release_slot
if errorlevel 1 goto tail
set "SLOT_RELEASED=1"
set "PC_GPU_MODE=none"
set "JW_STEP=compose look-dev sheets"
set "JW_EXPECT=%REVIEW%\PASS.txt;%REVIEW%\summary_2662.md;%REVIEW%\sheet_G_seed_spread.jpg;%REVIEW%\sheet_G_seed_spread.jpg.provenance.json;%REVIEW%\sheet_H_2664_gal_c26.png;%REVIEW%\sheet_H_2664_gal_c26.png.provenance.json;%REVIEW%\sheet_H_2664_default_c170.png;%REVIEW%\sheet_H_2664_default_c170.png.provenance.json"
call "%JW%" run 300 "%JW_PIL%" "%OJ_OUT%\build_sky_2662_sheets.py" "%OJ_OUT%\stamp_tools" "%RAW%" "%BENCH207%" "%REVIEW%" --run %SKY_SHEET_RUN% > "%OJ_OUT%\sheets.txt" 2>&1
if errorlevel 1 goto tail

:tail
if not defined SLOT_RELEASED call :release_slot
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" hashes "%OJ_OUT%\real_options_after.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not hash Ryan's real options after the job" & goto tail_end)
fc /b "%OJ_OUT%\real_options_before.txt" "%OJ_OUT%\real_options_after.txt" > nul 2>&1
if errorlevel 1 (call "%JW%" fail "Ryan's real options changed during the job" & goto tail_end)
>> "%OJ_ST%" echo Ryan's real options unchanged (battle_opts.json, board_look.cfg)
if not defined JW_FAILED if exist "%REVIEW%\PASS.txt" call :relay_sheets
:tail_end
call "%JW%" end
exit /b %ERRORLEVEL%

:timing_ab
set "PC_GPU_MODE=solo"
set "JW_STEP=sky_timing_%~1"
set "JW_EXPECT=%RAW%\timing_%~1.json"
set "TIMING_LOG=%OJ_OUT%\log_timing_%~1.txt"
rem Older capture pins have the stop timer but still keep the look-dev timing part in the picture script.
set "TIMING_SCRIPT=res://world/stop_sky_timing.gd"
findstr /l /b /c:"func _part_timing()" "%OJ_REPO%\godot\world\stop_sky_timing.gd" > nul 2>&1
if errorlevel 1 set "TIMING_SCRIPT=res://world/stop_sky_shots.gd"
call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution %~1 --script %TIMING_SCRIPT% -- --mode r512_lookdev --part timing --res %~1 --quality max --out "%RAW%" > "%TIMING_LOG%" 2>&1
if errorlevel 1 exit /b %ERRORLEVEL%
call :check_log "SKY_R512_DONE" "%TIMING_LOG%"
exit /b %ERRORLEVEL%

:check_log
findstr /c:"%~1" "%~2" > nul
if errorlevel 1 (call "%JW%" fail "missing %~1 in %~nx2" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%~2" > nul
if not errorlevel 1 (call "%JW%" fail "SCRIPT/SHADER ERROR in %~nx2" & exit /b 1)
exit /b 0

:release_slot
if not exist "%OJ_OUT%\slot.txt" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotrelease "%OJ_OUT%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "release sky timing slot" & exit /b 1)
exit /b 0

:relay_sheets
>> "%OJ_ST%" echo [%date% %time%] relay start gpu=none
call :deliver_sheets
set "RELAY_RC=%ERRORLEVEL%"
>> "%OJ_ST%" echo [%date% %time%] relay end gpu=none exit=%RELAY_RC%
exit /b %RELAY_RC%

:deliver_sheets
if not exist "%BOARD_SHOTS%\" mkdir "%BOARD_SHOTS%"
if not exist "%BOARD_SHOTS%\" (call "%JW%" fail "create sky review folder" & exit /b 1)
for %%F in ("%REVIEW%\sheet_*.png" "%REVIEW%\sheet_*.jpg") do if exist "%%~fF" (
  call :deliver_sheet "%%~fF"
  if errorlevel 1 exit /b 1
)
>> "%OJ_ST%" echo verified sheets and sidecars copied to "%BOARD_SHOTS%"
exit /b 0

:deliver_sheet
copy /y "%~1" "%BOARD_SHOTS%\" > nul
if errorlevel 1 (call "%JW%" fail "copy sheet %~nx1" & exit /b 1)
copy /y "%~1.provenance.json" "%BOARD_SHOTS%\" > nul
if errorlevel 1 (call "%JW%" fail "copy sheet provenance %~nx1" & exit /b 1)
exit /b 0
