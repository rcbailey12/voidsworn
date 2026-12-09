@echo off
rem Issue 3018 run 8 (from the Board's FINAL3018R7 bench_final.bat, relay-2 pc-out-3018r7): FINAL3018R8 stills, cams 26 and 170.
rem Run 8 changes: the effect layers are on (VS_LAYER_SPLIT=all, as the approved 3019 Chorus rupture death needs; R7 ran the
rem retired legacy Chorus death with "layer_split": [] in bench.json), the rows file asks look_bench to refuse a run without
rem them, and this script fails a capture whose bench.json still says "layer_split": []. The pin is read from %JP%\pin.txt.
rem Leased warm GPU slot at main, Ryan's installed cache
rem copied in (build\godot is only read). CODES = "installed": capture the installed ships as they are (1412 H7_23 and H8_23 after the
rem publish, "installed in game"). CODES = new export codes: rebuild those from job3018r7\ship_CODE exports first (3018 B21_11, "final bake, not installed").
rem   bench_final.bat <new bench folder> "installed"|"B21_11" <rows json>
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "JP=%VT%\job3018r8"
set "SRC=%JP%\src"
set "PIN="
if exist "%JP%\pin.txt" set /p PIN=<"%JP%\pin.txt"
if not defined PIN (echo bench_final: no pin in %JP%\pin.txt & exit /b 2)
set "INSTALLED=%VT%\build\godot"
set "ROWS=%~f3"
set "OUT=%~f1"
set "CODES=%~2"
if not defined OUT (echo bench_final: give a new bench folder & exit /b 2)
if not defined CODES (echo bench_final: give the rebaked codes & exit /b 2)
if exist "%OUT%" (echo bench_final: %OUT% already exists & exit /b 2)
if defined PC_GPU_QUEUE_TOKEN if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (echo bench_final: queue with rem PC_GPU_QUEUE=staged, not a whole-job booking & exit /b 2)
if not exist "%ROWS%" (echo bench_final: no rows file %ROWS% & exit /b 2)
set "TLV="
set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo bench_final: no tools_live version & exit /b 2)
rem The live slot manager (tools_live, main ba405ce2) leases and releases the slot; the game files come from the pin.
set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.ps1"
set "JW=%SRC%\tools\pc\job_wrap.bat"
set "TMO_OWN_COPY=1"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OWN_SLOT="
set "OVERLAY="
set "C="
set "JW_CAPTURE_FIRST=1"
call "%JW%" init "%OUT%" "final1206" "godot pil"
if errorlevel 1 exit /b 1
set "PC_GPU_ISSUE=final1206"
set "PC_GPU_MODE=none"
set "PC_GPU_WEIGHT="
set "VS_SHIP_LOOK_V2=1"
set "VS_FLEET_LIGHTING=1"
set "VS_WOUNDS_V2=1"
set "VS_LAYER_SPLIT=all"
set "PICTURE_PYTHON=%JW_PIL%"
> "%OUT%\commit.txt" echo %PIN%
> "%OUT%\codes.txt" echo %CODES%

rem 1. one warm GPU slot at the exact pin
>> "%JW_ST%" echo [%date% %time%] checkout start gpu=none
set "OWN_SLOT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slot "%OUT%" lbfinal %PIN% > "%OUT%\checkout.txt" 2>&1
if errorlevel 1 (
  call "%JW%" fail "slot checkout at %PIN%"
  goto failed
)
set /p C=<"%OUT%\slot_repo.txt"
if not defined C (
  call "%JW%" fail "slot checkout wrote no repo receipt"
  goto failed
)
set "SLOT_HEAD="
for /f "delims=" %%H in ('git -C "%C%" rev-parse HEAD') do set "SLOT_HEAD=%%H"
if /i not "%SLOT_HEAD%"=="%PIN%" (
  call "%JW%" fail "slot is at %SLOT_HEAD%, not %PIN%"
  goto failed
)
>> "%JW_ST%" echo [%date% %time%] checkout end gpu=none slot=%C%
set "GAME=%C%\godot"
set "PICTURE_STAMP_TOOL=%C%\tools\picture_provenance.py"
set "PICTURE_SOURCE_REPO=%C%"

rem 2. the import at the pin (CPU only; reused when the slot already holds this pin's import)
set "LB_IMPORT_KEY=%PIN%"
set "LB_IMPORT_STATE="
set "LB_IMPORT_LIMIT=1800"
call "%SRC%\tools\pc\jobs\look_bench_import.bat" "%GAME%" "%OUT%\import_cold.txt"
if errorlevel 1 goto failed
if not exist "%GAME%\.godot\global_script_class_cache.cfg" (
  call "%JW%" fail "no Godot import in %GAME%"
  goto failed
)

rem 3. BEFORE: Ryan's installed ship cache, copied (build\godot is only read)
set "OVERLAY=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%JP%\overlay_final.ps1" save "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
if errorlevel 1 (
  call "%JW%" fail "overlay save"
  goto failed
)
call "%JW%" copy "%INSTALLED%\gen" "%GAME%\gen" "%OUT%\copy_gen.txt"
if errorlevel 1 goto failed
if not exist "%GAME%\gen\manifest.json" (
  call "%JW%" fail "installed gen copy has no manifest"
  goto failed
)
copy /y "%GAME%\gen\manifest.json" "%OUT%\installed_gen_manifest.json" > nul
copy /y "%INSTALLED%\assets\ships\manifest.json" "%GAME%\assets\ships\manifest.json" > nul
if errorlevel 1 (
  call "%JW%" fail "installed ship manifest copy"
  goto failed
)
set "PC_GPU_MODE=none"
set "JW_STEP=verify the installed cache copy"
call "%JW%" run 600 "%JW_PIL%" -B "%JP%\sheets_final.py" verify "%GAME%" > "%OUT%\before_cache_check.txt" 2>&1
if errorlevel 1 goto failed
set "LB_IMPORT_STATE="
set "LB_IMPORT_LIMIT=600"
call "%SRC%\tools\pc\jobs\look_bench_import.bat" "%GAME%" "%OUT%\import_before.txt"
if errorlevel 1 goto failed
if /i "%CODES%"=="installed" goto installed_capture

rem 4. AFTER: the rebaked ships' new export folders (copied from each ship job's out\recipe\export\CODE, never installed)
for %%K in (%CODES%) do (
  call :after_copy %%K
  if errorlevel 1 goto failed
)
set "PC_GPU_MODE=none"
set "JW_STEP=after cache from the new exports"
call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%GAME%" --script res://render/build_assets.gd -- --ships-only --ships "%OUT%\after_ships" > "%OUT%\after_cache.txt" 2>&1
if errorlevel 1 goto failed
set "JW_STEP=prove the after cache uses the new exports"
call "%JW%" run 600 "%JW_PIL%" -B "%JP%\sheets_final.py" verify "%GAME%" "%OUT%\after_ships" > "%OUT%\after_cache_check.txt" 2>&1
if errorlevel 1 goto failed
call :capture after
if errorlevel 1 goto failed

goto sheets_step
:installed_capture
call :capture installed
if errorlevel 1 goto failed
:sheets_step
rem 5. no sheets step (the waiter stages the frames)
call :restore_slot
if errorlevel 1 (
  call "%JW%" fail "slot restore or release (see checkout.txt)"
  call "%JW%" end
  exit /b 1
)
call "%JW%" end
exit /b %ERRORLEVEL%

:after_copy
set "EXD=%JP%\ship_%~1\out\recipe\export\%~1"
if not exist "%EXD%\%~1.glb" (
  call "%JW%" fail "no new export for %~1"
  exit /b 1
)
call "%JW%" copy "%EXD%" "%OUT%\after_ships\%~1" "%OUT%\copy_after_%~1.txt"
if errorlevel 1 exit /b 1
if not exist "%OUT%\after_ships\%~1\%~1.glb" (
  call "%JW%" fail "after copy of %~1"
  exit /b 1
)
exit /b 0

:capture
set "PC_GPU_WEIGHT=1"
set "PC_GPU_MODE="
>> "%JW_ST%" echo [%date% %time%] render %~1 start gpu=watchdog
set "JW_STEP=%~1 look bench"
set "JW_EXPECT=%OUT%\%~1_bench\bench.json"
call "%JW%" run 3600 "%JW_GODOT%" --path "%GAME%" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%OUT%\%~1_bench" --commit %PIN% --part moments --moments "%ROWS%" > "%OUT%\%~1_bench.txt" 2>&1
set "RENDER_RC=%ERRORLEVEL%"
findstr /b /c:"GPU: acquired " /c:"GPU: released " /c:"GPU: release failed" "%OUT%\%~1_bench.txt" >> "%JW_ST%"
set "PC_GPU_MODE=none"
set "PC_GPU_WEIGHT="
>> "%JW_ST%" echo [%date% %time%] render %~1 end exit=%RENDER_RC%
if not "%RENDER_RC%"=="0" exit /b %RENDER_RC%
findstr /c:"SCRIPT ERROR" /c:"LOOK_BENCH placeholder hull" /c:"LOOK_BENCH CODE MISMATCH" /c:"LOOK_BENCH_FAILED" "%OUT%\%~1_bench.txt" > nul
if not errorlevel 1 (
  call "%JW%" fail "%~1 look bench reported an error (see %~1_bench.txt)"
  exit /b 1
)
findstr /c:"LOOK_BENCH_DONE" "%OUT%\%~1_bench.txt" > nul
if errorlevel 1 (
  call "%JW%" fail "%~1 look bench wrote no LOOK_BENCH_DONE"
  exit /b 1
)
rem issue 3018 run 8: a capture drawn without the effect layers is not the game's death look
findstr /l /c:"\"layer_split\": []" "%OUT%\%~1_bench\bench.json" > nul
if not errorlevel 1 (
  call "%JW%" fail "%~1 look bench ran with the effect layers off (bench.json layer_split is empty)"
  exit /b 1
)
exit /b 0

:failed
call :restore_slot
call "%JW%" fail "final look bench (see %OUT%)"
call "%JW%" end
exit /b 1

:restore_slot
set "RESTORE_RC=0"
if defined OVERLAY powershell -NoProfile -ExecutionPolicy Bypass -File "%JP%\overlay_final.ps1" restore "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
if errorlevel 1 if defined OVERLAY set "RESTORE_RC=1"
set "OVERLAY="
if defined OWN_SLOT powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotrelease "%OUT%" >> "%OUT%\checkout.txt" 2>&1
if errorlevel 1 if defined OWN_SLOT set "RESTORE_RC=1"
set "OWN_SLOT="
exit /b %RESTORE_RC%
