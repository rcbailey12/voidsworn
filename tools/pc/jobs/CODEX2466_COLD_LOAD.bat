@echo off
rem Issue 2466. Board queues this with the exact reviewed head after green checks.
rem One windowed Forward+ launch in a fresh job profile. No warm rerun.
setlocal EnableExtensions DisableDelayedExpansion
set "PIN_NEW=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined TLV (echo FAILED: no tools_live\current.txt & exit /b 2)
set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not exist "%HEAD%" (echo FAILED: no PC job head at "%HEAD%" & exit /b 2)
call "%HEAD%" init codex2466cold 2466 godot
if errorlevel 1 exit /b %ERRORLEVEL%

call :trace
set "TRACE_EXIT=%ERRORLEVEL%"
call "%HEAD%" tail
if not "%TRACE_EXIT%"=="0" exit /b %TRACE_EXIT%
exit /b %ERRORLEVEL%

:trace
call "%HEAD%" checkout new %PIN_NEW%
if errorlevel 1 exit /b %ERRORLEVEL%
call "%HEAD%" ships
if errorlevel 1 exit /b %ERRORLEVEL%
set "O=%OJ_OUT%\cold"
mkdir "%O%"
if errorlevel 1 exit /b %ERRORLEVEL%
set "JW_STEP=import"
set "JW_EXPECT=%O%\import.txt"
call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b %ERRORLEVEL%

rem job_wrap invokes the pinned tmo.bat, which owns the solo claim and the fresh profile.
set "PC_GPU_MODE=solo"
set "JW_STEP=cold Forward+ Eclipse station load"
set "JW_EXPECT=%O%\console.txt"
call "%JW%" run 600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1280x720 --script res://bench/load_1434.gd -- --cases eclipse2466 --pass cold --out "%O%" > "%O%\console.txt" 2>&1
set "BENCH_EXIT=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%BENCH_EXIT%"=="0" exit /b %BENCH_EXIT%
if not exist "%O%\frames_2466.txt" (call "%JW%" fail "missing cold frame trace" & exit /b 1)
findstr /l /c:"[load2466] PASS" "%O%\load_result.txt" > nul
if errorlevel 1 (call "%JW%" fail "cold trace did not pass" & exit /b 1)
findstr /l /c:"Can't play finished Tween" /c:"material_casts_shadows" /c:"material_is_animated" /c:"material_get_instance_shader_parameters" /c:"material_update_dependency" /c:"SCRIPT ERROR" "%O%\console.txt" > nul
if not errorlevel 1 (call "%JW%" fail "cold trace logged a material, Tween or script error" & exit /b 1)
exit /b 0
