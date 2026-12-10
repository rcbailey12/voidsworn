@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3374 run 1 pilot bench (PC seat, Board 14:24Z Dec 8), copied from job1423r8\bench1423r20.bat.tmpl (same steps). Leased warm GPU
rem slot at the pin, Ryan's installed cache copied in (build\godot is only read), the new D21_23 and D9_23 exports and the E15 Gatehouse r20
rem export (job3374\e15_r20\E15) put into the slot's copied ship manifest (cache3374.py merge), rebuilt into the slot cache and proved byte for
rem byte (cache3374.py verify), then look_bench rows godot/bench/look_moments_3374r1.json at cams 26 and 170, same light and pose.
rem   bench3374r1.bat <new bench folder under job3374> "D21_23 D9_23" <40-character pin>
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "JP=%VT%\job3374"
set "SRC=%JP%\src"
set "PIN=%~3"
set "INSTALLED=%VT%\build\godot"
set "ROWS=%SRC%\godot\bench\look_moments_3374r1.json"
set "PJ=%SRC%\tools\pc\jobs\pilot3374"
set "OUT=%~f1"
set "CODES=%~2"
if not defined OUT (echo bench3374r1: give a new bench folder & exit /b 2)
if not defined CODES (echo bench3374r1: give the rebaked codes & exit /b 2)
if not defined PIN (echo bench3374r1: give the pin & exit /b 2)
if exist "%OUT%" (echo bench3374r1: %OUT% already exists & exit /b 2)
rem PC seat 04:30Z Dec 8: the queue gives every job a token, staged ones too; refuse only a booking that is not staged.
if defined PC_GPU_QUEUE_MODE if /i not "%PC_GPU_QUEUE_MODE%"=="staged" (echo bench3374r1: queue with rem PC_GPU_QUEUE=staged, not a whole-job booking & exit /b 2)
if not exist "%ROWS%" (echo bench3374r1: no rows file %ROWS% & exit /b 2)
if not exist "%JP%\e15_r20\E15\E15.glb" (echo bench3374r1: no E15 r20 export & exit /b 2)
set "TLV="
set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo bench3374r1: no tools_live version & exit /b 2)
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
call "%JW%" init "%OUT%" "3374r1" "godot pil"
if errorlevel 1 exit /b 1
set "PC_GPU_ISSUE=3374r1"
set "PC_GPU_MODE=none"
set "PC_GPU_WEIGHT="
set "VS_SHIP_LOOK_V2=1"
set "VS_FLEET_LIGHTING=1"
set "VS_WOUNDS_V2=1"
set "PICTURE_PYTHON=%JW_PIL%"
> "%OUT%\commit.txt" echo %PIN%
> "%OUT%\codes.txt" echo %CODES%

rem 1. one warm GPU slot at the exact pin
>> "%JW_ST%" echo [%date% %time%] checkout start gpu=none
set "OWN_SLOT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slot "%OUT%" lb3374r1 %PIN% > "%OUT%\checkout.txt" 2>&1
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%PJ%\overlay3374.ps1" save "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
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
call "%JW%" run 600 "%JW_PIL%" -I "%PJ%\cache3374.py" verify "%GAME%" > "%OUT%\before_cache_check.txt" 2>&1
if errorlevel 1 goto failed
set "LB_IMPORT_STATE="
set "LB_IMPORT_LIMIT=600"
call "%SRC%\tools\pc\jobs\look_bench_import.bat" "%GAME%" "%OUT%\import_before.txt"
if errorlevel 1 goto failed

rem 4. AFTER: the rebaked ships' new export folders (copied from each ship job's out\recipe\export\CODE, never installed)
for %%K in (%CODES%) do (
  call :after_copy %%K
  if errorlevel 1 goto failed
)
set "PC_GPU_MODE=none"
call "%JW%" copy "%JP%\e15_r20\E15" "%OUT%\after_ships\E15" "%OUT%\copy_after_E15.txt"
if errorlevel 1 goto failed
set "JW_STEP=put the new D21_23, D9_23 and E15 r20 entries in the slot ship manifest copy and the E15 hull key in the slot hull table"
call "%JW%" run 300 "%JW_PIL%" -I "%PJ%\cache3374.py" merge "%GAME%" "%OUT%\after_ships" > "%OUT%\merge_manifest.txt" 2>&1
if errorlevel 1 goto failed
set "JW_STEP=after cache from the new exports"
call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%GAME%" --script res://render/build_assets.gd -- --ships-only --ships "%OUT%\after_ships" > "%OUT%\after_cache.txt" 2>&1
if errorlevel 1 goto failed
set "JW_STEP=prove the after cache uses the new exports"
call "%JW%" run 600 "%JW_PIL%" -I "%PJ%\cache3374.py" verify "%GAME%" "%OUT%\after_ships" > "%OUT%\after_cache_check.txt" 2>&1
if errorlevel 1 goto failed
call :capture after
if errorlevel 1 goto failed

rem 5. sheets
call :restore_slot
if errorlevel 1 (
  call "%JW%" fail "slot restore or release failed, see checkout.txt"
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
exit /b 0

:failed
call :restore_slot
if errorlevel 1 call "%JW%" fail "slot restore failed, warm slot quarantined, see checkout.txt"
call "%JW%" fail "3374r1 look bench (see %OUT%)"
call "%JW%" end
exit /b 1

:restore_slot
set "RESTORE_RC=0"
set "RESTORE_WHY="
set "HOLD_CLEAR_ERR="
if not defined OVERLAY goto restore_finish
if not defined C goto restore_overlay
if not exist "%OUT%\slot_restore\overlay_started.txt" if not exist "%OUT%\slot_restore\pending_hold.txt" goto restore_overlay
git -C "%C%" checkout -q HEAD -- godot/render/hull_table.gd >> "%OUT%\checkout.txt" 2>&1
if "%ERRORLEVEL%"=="0" goto restore_overlay
set "RESTORE_RC=1"
set "RESTORE_WHY=hull_table.gd restore failed"
:restore_overlay
if not defined OVERLAY goto restore_finish
powershell -NoProfile -ExecutionPolicy Bypass -File "%PJ%\overlay3374.ps1" restore "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
if "%ERRORLEVEL%"=="0" goto restore_overlay_done
set "RESTORE_RC=1"
if defined RESTORE_WHY (set "RESTORE_WHY=hull_table.gd and overlay3374 restore failed") else (set "RESTORE_WHY=overlay3374 restore failed")
:restore_overlay_done
if not "%RESTORE_RC%"=="0" goto restore_overlay_end
powershell -NoProfile -ExecutionPolicy Bypass -File "%PJ%\overlay3374.ps1" clear-hold "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
if "%ERRORLEVEL%"=="0" goto restore_overlay_end
set "RESTORE_RC=1"
set "HOLD_CLEAR_ERR=1"
set "RESTORE_WHY=restore-pending hold clear failed"
:restore_overlay_end
set "OVERLAY="
:restore_finish
if not defined OWN_SLOT exit /b %RESTORE_RC%
if not "%RESTORE_RC%"=="0" goto restore_quarantine
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotrelease "%OUT%" >> "%OUT%\checkout.txt" 2>&1
if not "%ERRORLEVEL%"=="0" set "RESTORE_RC=1"
set "OWN_SLOT="
exit /b %RESTORE_RC%
:restore_quarantine
if defined HOLD_CLEAR_ERR goto restore_hold_kept
>> "%OUT%\checkout.txt" echo bench3374r1: restore failed: %RESTORE_WHY%; quarantining warm slot and skipping slotrelease
powershell -NoProfile -ExecutionPolicy Bypass -File "%PJ%\overlay3374.ps1" quarantine "%C%" "%OUT%" "%PIN%" "%RESTORE_WHY%" >> "%OUT%\checkout.txt" 2>&1
if not "%ERRORLEVEL%"=="0" >> "%OUT%\checkout.txt" echo bench3374r1: ERROR: warm slot quarantine marker write failed; pre-mutation restore-pending hold remains
set "OWN_SLOT="
exit /b 1
:restore_hold_kept
powershell -NoProfile -ExecutionPolicy Bypass -File "%PJ%\overlay3374.ps1" ensure-hold "%C%" "%OUT%" "%PIN%" "%RESTORE_WHY%" >> "%OUT%\checkout.txt" 2>&1
if not "%ERRORLEVEL%"=="0" >> "%OUT%\checkout.txt" echo bench3374r1: ERROR: warm slot hold verification or re-arm failed after clear-hold refusal
>> "%OUT%\checkout.txt" echo bench3374r1: restore-pending hold was not cleared; keeping slot held and skipping slotrelease
set "OWN_SLOT="
exit /b 1
