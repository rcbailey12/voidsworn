@echo off
rem BENCH3009 (issue 3009, Astra P3): the first kill's frame time, before and after the prewarm.
rem   bench3009_first_kill.bat <new out folder> [after commit] [before commit]
rem   after defaults to origin/main, before to 5a3be861. Pass commit shas: worker branches get deleted after merge.
rem One checkout (Downloads\voidsworn_test\job3009\src, cloned on first use) switched between the two commits, with Ryan's
rem installed ship cache and import copied in once (build\godot is only read), so both sides draw the same bytes.
rem Each side: import, one warm launch (discarded: the shader cache), then res://bench/scene_gate.tscn mode deaths, 3
rem sessions with --trace (the first death is a frigate at measured frame 144), each launch under the watchdog's solo GPU
rem claim (R293). first_kill_3009.ps1 then reads the traces into first_kill.txt: per session the worst frame from the first
rem kill to the second, the kill frame and the vapour frame with their effect sections, and a VERDICT line for the after
rem side (no frame over 33 ms in all three sessions).
rem Exit: 0 when every step ran and VERDICT is PASS, 3 when the target is missed (VERDICT FAIL), 1 when a step failed
rem (FAILED line in status.txt), 2 for a bad start. Every log and trace stays in the out folder either way. A bench that stops drawing prints "[scene_gate] STALLED" and the watchdog stops it.
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "J=%VT%\job3009"
set "SRC=%J%\src"
set "OUT=%~f1"
set "AFTER=%~2"
set "BEFORE=%~3"
if not defined AFTER set "AFTER=origin/main"
if not defined BEFORE set "BEFORE=5a3be861"
if not defined OUT (echo bench3009: give a new out folder & exit /b 2)
if exist "%OUT%" (echo bench3009: %OUT% already exists & exit /b 2)
set "GODOT="
if exist "%VT%\godot_path.txt" set /p GODOT=<"%VT%\godot_path.txt"
if not defined GODOT (echo bench3009: no godot_path.txt & exit /b 2)
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
set "TMO=%VT%\tools_live\%TLV%\pc\tmo.bat"
if not exist "%TMO%" (echo bench3009: no watchdog at %TMO% & exit /b 2)
mkdir "%OUT%" || exit /b 2
set "ST=%OUT%\status.txt"
set "FAILS="
set "MISSED="
> "%ST%" echo BENCH3009 start %DATE% %TIME%
if not exist "%SRC%\.git" git clone -q https://github.com/rcbailey12/voidsworn "%SRC%" > "%OUT%\git_log.txt" 2>&1
if not exist "%SRC%\.git" (set "FAILS=clone" & goto finish)
git -C "%SRC%" fetch -q origin main >> "%OUT%\git_log.txt" 2>&1
if errorlevel 1 (set "FAILS=git fetch" & goto finish)
git -C "%SRC%" rev-parse -q --verify "%AFTER%^{commit}" >nul 2>&1 || git -C "%SRC%" fetch -q origin "%AFTER%" >> "%OUT%\git_log.txt" 2>&1
git -C "%SRC%" rev-parse -q --verify "%BEFORE%^{commit}" >nul 2>&1 || git -C "%SRC%" fetch -q origin "%BEFORE%" >> "%OUT%\git_log.txt" 2>&1
set "AFTER_SHA="
set "BEFORE_SHA="
for /f "delims=" %%H in ('git -C "%SRC%" rev-parse --verify "%AFTER%"') do set "AFTER_SHA=%%H"
for /f "delims=" %%H in ('git -C "%SRC%" rev-parse --verify "%BEFORE%"') do set "BEFORE_SHA=%%H"
if not defined AFTER_SHA (set "FAILS=after commit %AFTER% not found" & goto finish)
if not defined BEFORE_SHA (set "FAILS=before commit %BEFORE% not found" & goto finish)
>> "%ST%" echo before %BEFORE_SHA%, after %AFTER_SHA%
nvidia-smi > "%OUT%\gpu_before.txt" 2>&1

rem 1. the same installed ship cache and import on both sides
>> "%ST%" echo copy installed cache %TIME%
robocopy "%VT%\build\godot\gen" "%SRC%\godot\gen" /E /NP /NDL /NFL /R:1 /W:1 > "%OUT%\copy_gen.txt"
if errorlevel 8 (set "FAILS=copy gen" & goto finish)
robocopy "%VT%\build\godot\assets\ships" "%SRC%\godot\assets\ships" /E /XF manifest.json README.md a4_props.gd *.uid /XD test previews /NP /NDL /NFL /R:1 /W:1 > "%OUT%\copy_ships.txt"
if errorlevel 8 (set "FAILS=copy ships" & goto finish)
robocopy "%VT%\build\godot\.godot" "%SRC%\godot\.godot" /E /NP /NDL /NFL /R:1 /W:1 > "%OUT%\copy_import.txt"
if errorlevel 8 (set "FAILS=copy import cache" & goto finish)

rem 2. a warm launch per side, then before and after (3 sessions each)
call :side %BEFORE_SHA% before warm || goto finish
call :side %AFTER_SHA% after warm || goto finish
call :side %BEFORE_SHA% before 1 || goto finish
call :side %AFTER_SHA% after 1 || goto finish
nvidia-smi > "%OUT%\gpu_after.txt" 2>&1
git -C "%SRC%" checkout -q --detach %AFTER_SHA%

rem 3. the first-kill summary (the summary script comes from the after commit)
powershell -NoProfile -ExecutionPolicy Bypass -File "%SRC%\tools\pc\jobs\first_kill_3009.ps1" -Out "%OUT%" > "%OUT%\first_kill.txt" 2>&1
set "SUMRC=%ERRORLEVEL%"
type "%OUT%\first_kill.txt"
if "%SUMRC%"=="2" (set "FAILS=target missed: a first-kill frame over 33 ms; see first_kill.txt" & set "MISSED=1" & goto finish)
if not "%SUMRC%"=="0" (set "FAILS=summary exit %SUMRC%; see first_kill.txt" & goto finish)

:finish
if defined FAILS >> "%ST%" echo BENCH3009 FAILED: %FAILS%
if defined FAILS echo BENCH3009 FAILED: %FAILS%
if defined MISSED exit /b 3
if defined FAILS exit /b 1
>> "%ST%" echo BENCH3009 DONE %DATE% %TIME%
exit /b 0

:side
set "R=%OUT%\%~2_%~3"
>> "%ST%" echo %~2 %~3 start %TIME%
git -C "%SRC%" checkout -q -f --detach %~1
if errorlevel 1 (set "FAILS=checkout %~2" & exit /b 1)
set "HEADNOW="
for /f "delims=" %%H in ('git -C "%SRC%" rev-parse HEAD') do set "HEADNOW=%%H"
if /i not "%HEADNOW%"=="%~1" (set "FAILS=%~2 head is %HEADNOW%" & exit /b 1)
set "PC_GPU_MODE=none"
set "TMO_STEP=bench3009 import %~2 %~3"
call "%TMO%" 2400 "%GODOT%" --headless --path "%SRC%\godot" --import > "%OUT%\import_%~2_%~3.txt" 2>&1
if errorlevel 1 (set "FAILS=import %~2 %~3" & exit /b 1)
mkdir "%R%"
set "PC_GPU_MODE=solo"
set "TMO_STEP=bench3009 bench %~2 %~3"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
if /i "%~3"=="warm" (
  call "%TMO%" 2400 "%GODOT%" --path "%SRC%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%R%" --modes base --sessions 1 --frames 120 --build-wait-s 300 > "%R%\log.txt" 2>&1
) else (
  call "%TMO%" 3600 "%GODOT%" --path "%SRC%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%R%" --modes deaths --sessions 3 --trace --build-wait-s 300 > "%R%\log.txt" 2>&1
)
set "RC=%ERRORLEVEL%"
set "PC_GPU_MODE=none"
set "TMO_FATAL_PATTERN="
>> "%ST%" echo %~2 %~3 exit %RC% %TIME%
if not "%RC%"=="0" (set "FAILS=bench %~2 %~3 exit %RC%; see %R%\log.txt" & exit /b 1)
if not exist "%R%\scene_gate.json" (set "FAILS=bench %~2 %~3 wrote no scene_gate.json" & exit /b 1)
findstr /c:"SCRIPT ERROR" "%R%\log.txt" > nul && (set "FAILS=bench %~2 %~3 script error" & exit /b 1)
exit /b 0
