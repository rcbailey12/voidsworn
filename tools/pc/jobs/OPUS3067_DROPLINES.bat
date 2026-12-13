@echo off
rem Issue 3067 (R554): the PC look for hover-only drop-lines and the quieter hex grid. The Board queues it with reviewed
rem 40-character commits:
rem   OPUS3067_DROPLINES.bat <control commit> <head commit>
rem   control: main (needs nothing new: the head's bench file runs against it)
rem   head:    the PR 3084 head
rem Per commit, on the same installed hulls, each Godot start under the watchdog with its throwaway profile and the solo
rem GPU claim (PC_GPU_MODE=solo):
rem   shots        godot/bench/drop_lines_3067.gd in the live test battle: plan (a raised ship selected, a move planned on
rem                its ghost), rest (nothing selected or hovered) and hover (the pointer on a raised enemy), each at
rem                camera 170 and camera 26, plus summary.md with the drop-lines drawn per state
rem   thrust_puff  (head only) render/test/thrust_puff_check.gd, the gpu-class check this PR changed
rem Then compare: control left, head right, one picture a state and camera. One out folder, summary.md at its top.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3067"
set "LABEL=3067"
set "TOOLS=godot"
set "PIN_CONTROL=%~1"
set "PIN_HEAD=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character control commit & exit /b 2)
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head commit & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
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

rem the head first: its bench file is copied out of the checkout, so the control run (and the compare) can use it
set "BENCH=%OJ_OUT%\drop_lines_3067.gd"
call :one head %PIN_HEAD%
if errorlevel 1 goto finish
call :one control %PIN_CONTROL%
if errorlevel 1 goto finish
call :compare
call :summary
:finish
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, then the shots. Every Godot start goes through job_wrap.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
if "%1"=="head" (
  if not exist "%OJ_REPO%\godot\bench\drop_lines_3067.gd" (call "%JW%" fail "head commit %2 has no godot/bench/drop_lines_3067.gd" & exit /b 1)
  copy /y "%OJ_REPO%\godot\bench\drop_lines_3067.gd" "%BENCH%" > nul
)
if not exist "%BENCH%" (call "%JW%" fail "no bench copy at %BENCH%" & exit /b 1)
set "R_%1=%OJ_REPO%"
set "PC_GPU_MODE=solo"
set "JW_STEP=%1 shots" & set "JW_EXPECT=%O%\shots\summary.md" & call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script "%BENCH%" -- --part shots --out "%O%\shots" --commit %2 --seed 1206 --no-tips > "%O%\shots.txt" 2>&1
set "RC=%ERRORLEVEL%"
set "JW_EXPECT="
if not "%RC%"=="0" (set "PC_GPU_MODE=" & exit /b 1)
rem The thrust puff check measures no frame time, so it books the GPU shared (solo_steps_lint).
set "PC_GPU_MODE="
if "%1"=="head" (
  set "JW_STEP=head thrust_puff_check" & call "%JW%" run 600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://render/test/thrust_puff_check.gd > "%O%\thrust_puff.txt" 2>&1
)
if "%1"=="head" (
  findstr /l /c:"THRUST_PUFF PASS" "%O%\thrust_puff.txt" > nul
  if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head: thrust_puff_check did not pass, see head\thrust_puff.txt")
)
findstr /l /c:"SCRIPT ERROR" "%O%\shots.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the shots run logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- control left, head right, one picture a state and camera (headless, in the last checkout's project)
:compare
set "O=%OJ_OUT%\compare"
set "JW_STEP=compare" & set "JW_EXPECT=%O%\control_left_head_right_rest_c170.png" & call "%JW%" run 600 "%JW_GODOT%" --headless --path "%R_control%\godot" --script "%BENCH%" -- --part compare --before "%OJ_OUT%\control\shots" --after "%OJ_OUT%\head\shots" --out "%O%" > "%OJ_OUT%\compare.txt" 2>&1
set "JW_EXPECT="
exit /b 0

rem ---- one summary.md at the top of the out folder: both shot summaries and the gpu check line
:summary
> "%OJ_OUT%\summary.md" echo # Issue 3067 PC look: control %PIN_CONTROL% vs head %PIN_HEAD%
>> "%OJ_OUT%\summary.md" echo.
>> "%OJ_OUT%\summary.md" echo Pictures: compare\control_left_head_right_^<state^>_c170.png and _c26.png; full frames in control\shots and head\shots.
>> "%OJ_OUT%\summary.md" echo.
if exist "%OJ_OUT%\control\shots\summary.md" type "%OJ_OUT%\control\shots\summary.md" >> "%OJ_OUT%\summary.md"
>> "%OJ_OUT%\summary.md" echo.
if exist "%OJ_OUT%\head\shots\summary.md" type "%OJ_OUT%\head\shots\summary.md" >> "%OJ_OUT%\summary.md"
>> "%OJ_OUT%\summary.md" echo.
>> "%OJ_OUT%\summary.md" echo ## thrust_puff_check (head, gpu)
findstr /l /c:"THRUST_PUFF" "%OJ_OUT%\head\thrust_puff.txt" >> "%OJ_OUT%\summary.md" 2>nul
exit /b 0
