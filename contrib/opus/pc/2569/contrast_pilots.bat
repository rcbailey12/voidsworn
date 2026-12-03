@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem Refs #2569: run from the exact reviewed checkout. No push, publish, LOD or install.
for %%R in ("%~dp0..\..\..\..") do set "SRC=%%~fR"
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "INSTALLED=%VT%\build\godot"
set "PIN="
for /f "delims=" %%P in ('git -C "%SRC%" rev-parse --verify HEAD 2^>nul') do set "PIN=%%P"
if not defined PIN goto no_source
git -C "%SRC%" diff --quiet HEAD -- || goto no_source
git -C "%SRC%" cat-file -e "%PIN%:contrib/opus/pc/2569/contrast_pilots.bat" || goto no_source
if not exist "%INSTALLED%\gen\manifest.json" goto no_base
if not exist "%INSTALLED%\assets\ships\manifest.json" goto no_base
set "STAMP="
for /f "delims=" %%T in ('powershell -NoProfile -Command "[DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss_fffffff')"') do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "OUT=%VT%\r509_%STAMP%"
set "JW=%SRC%\tools\pc\job_wrap.bat"
set "HEAD=%SRC%\tools\pc\jobs\opus_job_head.ps1"
set "TMO_OWN_COPY=1"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OWN_SLOT="
set "C="
set "OVERLAY="
set "JW_CAPTURE_FIRST=1"
call "%JW%" init "%OUT%" "2569" "godot blender pil"
if errorlevel 1 exit /b 1
if defined PC_GPU_QUEUE_TOKEN (
  call "%JW%" fail "queue contrast pilots with PC_GPU_QUEUE=staged"
  goto failed
)
set "PC_GPU_ISSUE=2569"
set "PC_GPU_MODE=none"
set "PC_GPU_WEIGHT="
set "VS_SHIP_LOOK_V2=1"
set "VS_FLEET_LIGHTING=1"
set "VS_WOUNDS_V2=1"
set "PICTURE_PYTHON=%JW_PIL%"
> "%OUT%\commit.txt" echo %PIN%
>> "%JW_ST%" echo [%date% %time%] checkout start gpu=none
call :checkout_slot
set "SLOT_RC=%ERRORLEVEL%"
type "%OUT%\checkout.txt" >> "%JW_ST%"
>> "%JW_ST%" echo [%date% %time%] checkout end gpu=none exit=%SLOT_RC%
if not "%SLOT_RC%"=="0" goto failed
goto slot_ready
:checkout_slot
if not defined CODEX_SLOT_ATTEMPT goto own_slot
rem Already inside A or B: use its exact live slot. Do not reset it or take another lease.
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotcheck "%CODEX_SLOT_ATTEMPT%" > "%OUT%\checkout.txt" 2>&1 || exit /b 1
set /p C=<"%CODEX_SLOT_ATTEMPT%\slot_repo.txt"
if /i not "%C%"=="%SRC%" exit /b 1
echo slot repo reused from the Codex lane: "%C%" >> "%OUT%\checkout.txt"
exit /b 0
:own_slot
set "OWN_SLOT=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slot "%OUT%" contrast "%PIN%" > "%OUT%\checkout.txt" 2>&1 || exit /b 1
set /p C=<"%OUT%\slot_repo.txt"
if not defined C exit /b 1
exit /b 0
:slot_ready
set "GAME=%C%\godot"
rem A cold or reseeded slot gets the bounded CPU-only import first (Artoo on PR 2860).
if not exist "%GAME%\.godot\global_script_class_cache.cfg" (
  echo Cold slot "%GAME%": running the CPU-only import before the bake. >> "%OUT%\checkout.txt"
  set "LB_IMPORT_KEY=%PIN%"
  set "LB_IMPORT_STATE="
  set "LB_IMPORT_LIMIT=1800"
  call "%SRC%\tools\pc\jobs\look_bench_import.bat" "%GAME%" "%OUT%\cold_import.txt"
)
if not exist "%GAME%\.godot\global_script_class_cache.cfg" (
  echo No Godot import in "%GAME%" after the cold import; contrast pilots did not start. >> "%OUT%\checkout.txt"
  goto failed
)
set "PICTURE_STAMP_TOOL=%C%\tools\picture_provenance.py"
set "PICTURE_SOURCE_REPO=%C%"
set "JW_STEP=check installed baseline before baking"
call "%JW%" run 600 "%JW_PIL%" -B "%C%\contrib\opus\pc\2569\review.py" verify-cache "%INSTALLED%" > "%OUT%\installed_preflight.txt" 2>&1
if errorlevel 1 goto failed

for %%V in (control contrast_a) do (
  call :paint_set %%V
  if errorlevel 1 goto failed
)

rem Use the fleet already synced in this slot. Keep the original outside the temporary preview overlay.
set "OVERLAY=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0slot_overlay.ps1" save "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1 || goto failed
>> "%JW_ST%" echo [%date% %time%] ships copy preview overlay start gpu=none
call "%JW%" copy "%OUT%\slot_restore\gen" "%GAME%\gen" "%OUT%\copy_gen.txt"
set "COPY_RC=%ERRORLEVEL%"
>> "%JW_ST%" echo [%date% %time%] ships copy preview overlay end gpu=none exit=%COPY_RC%
if not "%COPY_RC%"=="0" goto failed
if not exist "%GAME%\gen\manifest.json" goto failed
copy /y "%GAME%\gen\manifest.json" "%OUT%\today_gen_manifest.json" > nul || goto failed
copy /y "%INSTALLED%\assets\ships\manifest.json" "%GAME%\assets\ships\manifest.json" > nul || goto failed
set "JW_STEP=verify today's six installed cache entries"
call "%JW%" run 600 "%JW_PIL%" -B "%C%\contrib\opus\pc\2569\review.py" verify-cache "%GAME%" > "%OUT%\today_cache_check.txt" 2>&1
if errorlevel 1 goto failed
set "LB_IMPORT_KEY=%PIN%"
set "LB_IMPORT_STATE="
set "LB_IMPORT_LIMIT=120"
call "%SRC%\tools\pc\jobs\look_bench_import.bat" "%GAME%" "%OUT%\import.txt"
if errorlevel 1 goto failed
call :capture today || goto failed
for %%V in (control contrast_a) do (
  call :refresh %%V
  if errorlevel 1 goto failed
  call :capture %%V
  if errorlevel 1 goto failed
)
>> "%JW_ST%" echo [%date% %time%] sheets start gpu=none
set "JW_STEP=match 170 and 26 review pairs"
call "%JW%" run 600 "%JW_PIL%" -B "%C%\contrib\opus\pc\2569\review.py" pc "%OUT%" > "%OUT%\sheets.txt" 2>&1
set "SHEETS_RC=%ERRORLEVEL%"
>> "%JW_ST%" echo [%date% %time%] sheets end gpu=none exit=%SHEETS_RC%
if not "%SHEETS_RC%"=="0" goto failed
call :restore_slot || goto failed
call "%JW%" end
if errorlevel 1 exit /b 1
echo Review sheets: "%OUT%\sheets"
exit /b 0

:paint_set
for %%S in (voidsworn_S10:V16_37 hegemony_H10:H10_23 deathless_E12:D21_23 corsair_A19:C14s_23 ithar_GP1:I15_11 chorus_C13:B20_11) do (
  for /f "tokens=1,2 delims=:" %%H in ("%%S") do call :paint "%~1" %%H %%I
  if errorlevel 1 exit /b 1
)
exit /b 0

:paint
setlocal
rem R526: only the private capture may bake and convert Option A.
set "R209_PAINT_VARIANT=%~1"
set "R209_CONTRAST_PREVIEW_ROOT=%OUT%"
set "R209_PAINT_ROOT=%OUT%\paint\%~1"
set "R209_PARTS_RES="
set "SHIP=%~2"
set "STAGES=5_paint_bake"
set "O=%OUT%\logs\%~1\%~3"
set "RES=%O%\result.txt"
mkdir "%O%" || exit /b 1
set "RECIPE_PY=%VT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "CELL="
for /f "usebackq delims=" %%L in (`""%RECIPE_PY%" "%C%\tools\recipe\ship.py" %SHIP% get cell"`) do set "CELL=%%L"
if not defined CELL exit /b 1
call "%JW%" note "%~3 %~1: ship_job PAINT"
rem Use ship_job's stage dispatcher with the slot already pinned above.
rem The dispatcher calls the recipe's tmo.bat per step, so do not hold an outer GPU claim.
set "PC_GPU_MODE="
set "TMO_OWN_COPY="
pushd "%C%" || exit /b 1
cmd /d /c ""%C%\tools\pc\jobs\ship_job.bat" ship"
set "STAGE_RC=%ERRORLEVEL%"
popd
if not "%STAGE_RC%"=="0" exit /b 1
findstr /c:"Cycles device: OPTIX" /c:"Cycles device: CUDA" "%R209_PAINT_ROOT%\%SHIP%\log_bake.txt" | findstr /i /c:"RTX 5080" > nul
if errorlevel 1 exit /b 1
rem The existing exporter converts the stage 5 file to a review-only GLB. No stage 7 .bat or install is run.
set "TMO_OWN_COPY=1"
set "PC_GPU_MODE=none"
set "JW_STEP=%~3 %~1 preview conversion"
set "JW_EXPECT=%OUT%\%~1\%~3\%~3.glb;%OUT%\%~1\%~3\manifest_entry.json"
call "%JW%" run 1800 "%JW_BLENDER%" -b --python-exit-code 1 "%R209_PAINT_ROOT%\%SHIP%\%CELL%.blend" -P "%C%\tools\recipe\export7.py" -- "%C%\tools\recipe\ships\%SHIP%.json" "%OUT%\%~1\%~3" preview=1 > "%O%\preview.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /b /c:"WRITTEN" "%OUT%\%~1\%~3\export_status.txt" > nul
exit /b %ERRORLEVEL%

:refresh
set "JW_STEP=%~1 preview cache"
call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%GAME%" --script res://render/build_assets.gd -- --ships-only --ships "%OUT%\%~1" > "%OUT%\%~1_cache.txt" 2>&1
if errorlevel 1 exit /b 1
set "JW_STEP=%~1 prove six previews loaded"
call "%JW%" run 600 "%JW_PIL%" -B "%C%\contrib\opus\pc\2569\review.py" verify-cache "%GAME%" "%OUT%\%~1" > "%OUT%\%~1_cache_check.txt" 2>&1
exit /b %ERRORLEVEL%

:capture
set "PC_GPU_WEIGHT=1"
set "PC_GPU_MODE="
>> "%JW_ST%" echo [%date% %time%] render %~1 start gpu=watchdog
set "JW_STEP=%~1 Godot look bench"
set "JW_EXPECT=%OUT%\%~1_bench\bench.json"
call "%JW%" run 3600 "%JW_GODOT%" --path "%GAME%" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%OUT%\%~1_bench" --commit %PIN% --part fleet --fleet-cams 170,26 > "%OUT%\%~1_bench.txt" 2>&1
set "RENDER_RC=%ERRORLEVEL%"
findstr /b /c:"GPU: acquired " /c:"GPU: released " /c:"GPU: release failed" "%OUT%\%~1_bench.txt" >> "%JW_ST%"
set "PC_GPU_MODE=none"
>> "%JW_ST%" echo [%date% %time%] render %~1 end gpu=watchdog exit=%RENDER_RC%
if not "%RENDER_RC%"=="0" exit /b %RENDER_RC%
findstr /c:"SCRIPT ERROR" /c:"LOOK_BENCH placeholder hull" /c:"LOOK_BENCH CODE MISMATCH" "%OUT%\%~1_bench.txt" > nul
if not errorlevel 1 exit /b 1
findstr /c:"LOOK_BENCH_DONE" "%OUT%\%~1_bench.txt" > nul
exit /b %ERRORLEVEL%

:failed
call :restore_slot
call "%JW%" fail "contrast pilots (see %OUT%)"
call "%JW%" end
exit /b %ERRORLEVEL%
:restore_slot
set "RESTORE_RC=0"
if defined OVERLAY powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0slot_overlay.ps1" restore "%C%" "%OUT%" "%PIN%" >> "%OUT%\checkout.txt" 2>&1
if errorlevel 1 if defined OVERLAY set "RESTORE_RC=1"
set "OVERLAY="
if defined OWN_SLOT powershell -NoProfile -ExecutionPolicy Bypass -File "%HEAD%" slotrelease "%OUT%" >> "%OUT%\checkout.txt" 2>&1
if errorlevel 1 if defined OWN_SLOT set "RESTORE_RC=1"
set "OWN_SLOT="
exit /b %RESTORE_RC%
:no_source
echo FAILED: run from the exact committed and reviewed #2569 checkout.
exit /b 1
:no_base
echo FAILED: the installed Godot build has no ship cache or manifest.
exit /b 1
