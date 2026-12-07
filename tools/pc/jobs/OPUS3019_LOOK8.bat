@echo off
rem Issue 3019 run 8 (LOOK3019R8, relay pc-out-3019r8): the Chorus heavy wound, run 5 vs run 7 vs run 8. The Board queues it
rem with reviewed 40-character commits:
rem   OPUS3019_LOOK8.bat <run 8 head> <run 7 commit> <run 5 commit>
rem   run 8: the head of the 3019 run 8 branch (has contrib/opus/pc/3019/capture_rows_r8.json and this bat)
rem   run 7: 0564c188e683... (PR 3045 at run 7)
rem   run 5: main (PR 3023 merged, 2fe5a6c9 or later main without PR 3045)
rem Run 8 first, then run 7, then run 5, each on its own pinned checkout with the installed hulls, every Godot start under
rem the watchdog, its throwaway profile and the solo GPU claim. Every side runs run 8's look bench script (copied from the
rem run 8 checkout after the fleet check, as look_bench.bat's LB_TOOL_REF does), so all three get the same rows, cameras
rem 60 and 26, 1920x960 review crops at camera 26 and each wound's place beside them. VS_LAYER_SPLIT=all.
rem summary.md and wound_crops\ in the out folder (look_3019r8_crops.py): every row at both cameras on all three sides,
rem every review crop, three heavy wounds on each run 8 hit row, one installed fleet on all three sides (each side's
rem ships_identity receipt), no script error, else INCOMPLETE and the job fails. Every
rem nonzero return is recorded in status.txt; a side that stops early is a failure and the other sides still run.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3019r8"
set "LABEL=3019"
set "TOOLS=godot pil"
set "PIN_R8=%~1"
set "PIN_R7=%~2"
set "PIN_R5=%~3"
powershell.exe -NoProfile -Command "if ($env:PIN_R8 -notmatch '^[0-9a-f]{40}$' -or $env:PIN_R7 -notmatch '^[0-9a-f]{40}$' -or $env:PIN_R5 -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character run 8, run 7 and run 5 commits & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=B16_23 B21_11"
set "VS_LAYER_SPLIT=all"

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

rem No solo GPU claim: a picture job shares the GPU through gpu_slots.js; only timing steps claim solo (issue 3182).
call :one r8 %PIN_R8%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "run 8 side %PIN_R8% stopped early, see status.txt")
call :one r7 %PIN_R7%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "run 7 side %PIN_R7% stopped early, see status.txt")
call :one r5 %PIN_R5%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "run 5 side %PIN_R5% stopped early, see status.txt")
set "PC_GPU_MODE="
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (run 8) copy the rows, bench script and crop script out; (others) take
rem run 8's bench script; then the look rows.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if /i not "%1"=="r8" goto one_tool
for %%F in ("contrib\opus\pc\3019\capture_rows_r8.json" "godot\bench\look_bench.gd" "tools\pc\jobs\look_3019r8_crops.py") do (
  if not exist "%OJ_REPO%\%%~F" (call "%JW%" fail "run 8 %2 has no %%~F" & exit /b 1)
)
copy /y "%OJ_REPO%\contrib\opus\pc\3019\capture_rows_r8.json" "%OJ_OUT%\capture_rows_r8.json" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_bench.gd" "%OJ_OUT%\look_bench_r8.gd" > nul
if errorlevel 1 (call "%JW%" fail "could not copy run 8's look bench script into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\look_3019r8_crops.py" "%OJ_OUT%\look_3019r8_crops.py" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the crop script into %OJ_OUT%" & exit /b 1)
goto one_look
:one_tool
if not exist "%OJ_OUT%\look_bench_r8.gd" (call "%JW%" fail "%1: no run 8 look bench script, the run 8 side never got that far" & exit /b 1)
copy /y "%OJ_OUT%\look_bench_r8.gd" "%OJ_REPO%\godot\bench\look_bench.gd" > nul
if errorlevel 1 (call "%JW%" fail "%1: could not put run 8's look bench script into the checkout" & exit /b 1)
>> "%OJ_ST%" echo %1: benched with run 8's look bench script (bench tool only; the game code is %2)
:one_look
set "JW_STEP=%1 look bench rows" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\capture_rows_r8.json" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- summary.md and wound_crops\: every row and camera on all three sides. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\look_3019r8_crops.py" (set "JW_CONTINUE=1" & call "%JW%" fail "no crop script: the run 8 side never got that far" & exit /b 1)
set "JW_STEP=summary and crops" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 600 "%JW_PIL%" "%OJ_OUT%\look_3019r8_crops.py" "%OJ_OUT%" %PIN_R8% %PIN_R7% %PIN_R5% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
