@echo off
rem Issue 2662 (R512 / R517 run 1 look-dev preview + folded #1502 sky banding + 4K GPU solo timing).
rem Board GPU job, run after GitHub checks are green.
rem Usage: capture_sky_2662.bat [AFTER_SHA]
rem If AFTER_SHA is omitted, uses HEAD of this checkout.
rem Writes:
rem   - Raw Forward+ PNGs + provenance sidecars + timing/banding JSONs under %OJ_OUT%\raw\
rem   - Labelled <=720 px look-dev contact sheets (sheet_A..E + sidecars + summary_2662.md + PASS.txt)
rem     under %OJ_OUT%\sheets\ and copied to %VS_2662_SHOTS% (default %VT%\sky2662\docs_shots\issue-2662-neon).
setlocal EnableExtensions
set "AFTER=%~1"
if not defined AFTER for /f %%H in ('git -C "%~dp0." rev-parse HEAD 2^>nul') do set "AFTER=%%H"
if not defined AFTER (
  echo Usage: capture_sky_2662.bat AFTER_SHA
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
set "OJ_NEED_HULLS=V16_37 D20_23 D21_23"
call "%HEAD%" init sky2662 2662 "godot pil"
if errorlevel 1 exit /b %ERRORLEVEL%

set "RAW=%OJ_OUT%\raw"
set "REVIEW=%OJ_OUT%\sheets"
set "BUILDER=%OJ_OUT%\build_sky_2662_sheets.py"
if not defined VS_2662_SHOTS set "VS_2662_SHOTS=%VT%\sky2662\docs_shots\issue-2662-neon"
set "PICTURE_PYTHON=%JW_PIL%"

call "%HEAD%" checkout new "%AFTER%"
if errorlevel 1 goto tail
call "%HEAD%" ships
if errorlevel 1 goto tail

copy /y "%OJ_REPO%\contrib\opus\pc\sky\build_sky_2662_sheets.py" "%BUILDER%" > nul
if errorlevel 1 (call "%JW%" fail "copy sheet builder" & goto tail)
mkdir "%RAW%"
if errorlevel 1 (call "%JW%" fail "create raw output folder" & goto tail)
set "PICTURE_SOURCE_REPO=%OJ_REPO%"
set "PICTURE_STAMP_TOOL=%OJ_REPO%\tools\picture_provenance.py"

set "JW_STEP=import assets"
call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%OJ_OUT%\import.txt" 2>&1
if errorlevel 1 goto tail

rem 1. 4K native 1:1 hero crops (HS1..3, P1 A/B 2048/1024/512, ST-B stars, gas detail, motion, variants, orbit)
call :shot "heroes_4k" 3840x2160 "%RAW%\hs3_crop_4k.png;%RAW%\p1_2048_crop_4k.png;%RAW%\heroes_4k_meta.json" ""
if errorlevel 1 goto tail

rem 2. 1080p full in-battle cohesion (Cam 170, Cam 26, ship transit, V2 hull reflection, 1080p P1 mip, ST-B)
call :shot "battle_1080" 1920x1080 "%RAW%\battle_hs3_c170.png;%RAW%\ship_transit_c26.png;%RAW%\hull_reflection_c26.png" ""
if errorlevel 1 goto tail

rem 3. Folded #1502 banding verification (nebula_storm and deep_storm gas + sun halo)
call :shot "banding" 1920x1080 "%RAW%\banding_nebula_storm_gas.png;%RAW%\banding_metrics.json" ""
if errorlevel 1 goto tail

rem 4. GPU-solo timing at 1080p and 4K against RULEBOOK 3.9 12.5 ms gate (RULEBOOK 3.4: solo for timing)
call :shot "timing" 1920x1080 "%RAW%\timing_1920x1080.json" "solo"
if errorlevel 1 goto tail
call :shot "timing" 3840x2160 "%RAW%\timing_3840x2160.json" "solo"
if errorlevel 1 goto tail

rem 5. Compose labelled <=720 px look-dev contact sheets with verified provenance sidecars
set "JW_STEP=compose look-dev sheets"
set "JW_EXPECT=%REVIEW%\PASS.txt;%REVIEW%\summary_2662.md"
call "%JW%" run 300 "%JW_PIL%" "%BUILDER%" "%OJ_REPO%\tools" "%RAW%" "%REVIEW%" "%VS_2662_SHOTS%" > "%OJ_OUT%\sheets.txt" 2>&1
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
call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --disable-vsync --windowed --resolution %S_RES% --script res://world/stop_sky_shots.gd -- --mode r512_lookdev --part %S_PART% --res %S_RES% --quality max --out "%RAW%" > "%S_LOG%" 2>&1
set "S_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%S_RC%"=="0" exit /b %S_RC%
findstr /c:"SKY_R512_DONE" "%S_LOG%" > nul
if errorlevel 1 (call "%JW%" fail "%JW_STEP% missing SKY_R512_DONE" & exit /b 1)
findstr /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%S_LOG%" > nul
if not errorlevel 1 (call "%JW%" fail "%JW_STEP% hit SCRIPT/SHADER ERROR, see %S_LOG%" & exit /b 1)
exit /b 0
