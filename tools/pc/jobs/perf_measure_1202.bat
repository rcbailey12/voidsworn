@echo off
rem Refs #2691. For GPU mode set PIN_NEW to the full reviewed commit before calling.
rem Usage: perf_measure_1202.bat [--dry-run] [NEW_OUTPUT_DIRECTORY]
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
for %%I in ("%~dp0..\..\..") do set "REPO=%%~fI"
set "PROJ=%REPO%\godot"
set "TMO=%~dp0..\tmo.bat"
set "MODE=gpu"
if /i "%~1"=="--dry-run" (
  set "MODE=dry"
  set "PIN_NEW="
  shift
)
set "OUT=%TEMP%\voidsworn-perf-2691-%RANDOM%-%RANDOM%"
if not "%~1"=="" set "OUT=%~f1"
if not "%~2"=="" exit /b 2
if exist "%OUT%" (
  echo Choose a new receipt directory.
  exit /b 2
)
if "%MODE%"=="gpu" (
  call :verify_pin || exit /b 2
)
set "GODOT="
if exist "%VT%\godot_path.txt" set /p GODOT=<"%VT%\godot_path.txt"
if not exist "%GODOT%" set "GODOT=%VT%\godot\Godot_v4.7.2-stable_win64_console.exe"
if not exist "%GODOT%" (
  echo Godot not found. Check "%VT%\godot_path.txt".
  exit /b 2
)
if "%MODE%"=="gpu" (
  powershell -NoProfile -Command "$s = Get-Content -LiteralPath (Join-Path $env:VT 'gpu_go.txt') -TotalCount 1 -ErrorAction Stop; if ($s -cnotmatch '^GPU cleared(?::.*)?$') { exit 2 }"
  if errorlevel 1 (
    echo GPU clearance is not set. No GPU steps started.
    exit /b 2
  )
  if not exist "%PROJ%\gen\manifest.json" (
    echo Install the reviewed hull assets in "%PROJ%\gen" before running the GPU steps.
    exit /b 2
  )
)
mkdir "%OUT%" || exit /b 1
if "%MODE%"=="gpu" (
  > "%OUT%\commit.txt" echo %PIN_NEW%
  if errorlevel 1 exit /b 1
) else (
  git -C "%REPO%" rev-parse HEAD > "%OUT%\commit.txt" || exit /b 1
)
set /p REV=<"%OUT%\commit.txt" || exit /b 1
echo Receipts: "%OUT%"
set "TMO_REPO="
set "TMO_OUT="
set "TMO_LOG="
set "TMO_STEP_OUT=%OUT%"
set "TMO_FATAL_PATTERN=(?-i:^\s*(?:\x1b\[[0-9;]*m)*SCRIPT ERROR:)|Shader compilation failed"
set "PC_REAL_PROFILE=0"
set "PC_GPU_MODE=none"
set "VS_WORLD_CACHE="
if "%MODE%"=="dry" goto dry

set "TMO_STEP=perf2691 import"
call "%TMO%" 1800 "%GODOT%" --headless --path "%PROJ%" --import > "%OUT%\import.log" 2>&1 || goto failed
findstr /c:"SCRIPT ERROR" "%OUT%\import.log" > nul && goto failed
rem Each measurement takes its own solo claim. The watchdog rechecks the GPU go file on admission.
set "PC_GPU_MODE=solo"
set "VS_NEBULA_ROUTE=fog"
for %%Q in (high max) do (
  call :step storm_%%Q storm --quality %%Q || goto failed
)
for %%M in (planet storm belt) do (
  call :step memory_%%M memory --map %%M || goto failed
)
call :step draws draws || goto failed
goto passed

:dry
for %%F in (storm memory draws) do (
  call :step %%F %%F || goto failed
)
goto passed

:step
set "TMO_STEP=perf2691 %~1"
if "%MODE%"=="dry" (
  call "%TMO%" 120 "%GODOT%" --headless --path "%PROJ%" --script "res://bench/perf_measure_%~2.gd" -- --dry-run --out "%OUT%\%~1.json" > "%OUT%\%~1.log" 2>&1
) else (
  call :verify_pin || exit /b 1
  call "%TMO%" 1200 "%GODOT%" --path "%PROJ%" --rendering-method forward_plus --rendering-driver vulkan --windowed --resolution 1280x720 --fixed-fps 60 --disable-vsync --script "res://bench/perf_measure_%~2.gd" -- --commit "%REV%" --out "%OUT%\%~1.json" %~3 %~4 > "%OUT%\%~1.log" 2>&1
)
if errorlevel 1 exit /b 1
if not exist "%OUT%\%~1.json" exit /b 1
findstr /c:"SCRIPT ERROR" /c:"Shader compilation failed" "%OUT%\%~1.log" > nul && exit /b 1
findstr /x /c:"PERF2691_DONE %~2 %MODE%" "%OUT%\%~1.log" > nul || exit /b 1
exit /b 0

:passed
if "%MODE%"=="gpu" (
  set "TMO_STEP=perf2691 final pin"
  call :verify_pin || goto failed
)
> "%OUT%\DONE.txt" echo PASS %MODE%
echo PASS %MODE% "%OUT%"
exit /b 0

:failed
> "%OUT%\DONE.txt" echo FAIL %TMO_STEP%
echo FAIL %TMO_STEP%, see "%OUT%".
exit /b 1

:verify_pin
rem Check the index and working files. Ignored generated assets have their own manifest hash in each GPU receipt.
powershell -NoProfile -Command ^
  "if ($env:PIN_NEW -cnotmatch '^[0-9a-f]{40}$') { Write-Host 'Set PIN_NEW to the full reviewed commit SHA.'; exit 2 };" ^
  "$head = git -C $env:REPO rev-parse --verify HEAD; if ($LASTEXITCODE -ne 0 -or $head -cne $env:PIN_NEW) { Write-Host ('Reviewed pin does not match HEAD: ' + $head); exit 2 };" ^
  "$entries = @(git -C $env:REPO ls-files -v); if ($LASTEXITCODE -ne 0) { exit 2 }; $hidden = @($entries -cmatch '^[a-zS] '); if ($hidden.Count) { Write-Host 'Tracked files are marked assume-unchanged or skip-worktree:'; $hidden; exit 2 };" ^
  "$changes = @(git --no-optional-locks -C $env:REPO -c core.fsmonitor=false status --porcelain=v1 --untracked-files=no --ignore-submodules=none); if ($LASTEXITCODE -ne 0) { exit 2 }; if ($changes.Count) { Write-Host 'Tracked inputs differ from the reviewed commit:'; $changes; exit 2 }; exit 0"
exit /b %ERRORLEVEL%
