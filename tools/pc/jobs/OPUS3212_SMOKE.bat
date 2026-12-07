@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3212 run 1 (PR 3215): PC smoke of the layered effects default. Built from tools/pc/jobs/opus_job_template.bat,
rem the export steps follow tools/pc/jobs/g2_export.bat and the clip step contrib/opus/pc/3123/OPUS3123_FRAMETIME.bat.
rem Staged on the shared GPU slots: no solo claim (no timing here). Results relay to pc-out-3212r1. The rem line above
rem is the queue declaration (Artoo on PR 3215: look_bench refuses a whole-job GPU booking).
rem
rem VS_LAYER_SPLIT stays UNSET in every step: the point is what a player gets with nothing set.
rem   1. PIN_NEW (PR 3215 head code): checkout, ships, import, then export the Windows build into this job's own folder
rem      (out_new\export, never the live build\export), with export templates already on the PC.
rem   2. The exported console exe: --check-export must print OK and the layers line must read every layer but scorch,
rem      rupture=true, VS_LAYER_SPLIT=<unset> (main.gd, issue 3212). Out: out_new\check_export.txt
rem   3. The exported console exe: 2 bot battles, fresh report with 2 runs, 0 errors, 0 softlocks and no script errors
rem      (the g2_export.bat gate). Out: out_new\smoke_report.json, smoke_output.txt
rem   3b. The exported game, windowed 1920x1080 (Artoo on PR 3215: pictures from the package itself): a Sunward fleet
rem      against the Chorus (--fac chorus, seed 4242), --breach-shots with --death-shots 2 --death-fac chorus: fire frames (the layered weapon
rem      hits), in-play wound close-ups and five close frames of each of the first two Chorus deaths. Out: out_new\package_shots\
rem   4. look_bench.bat PIN_NEW PIN_OLD with bench\look_moments_3212.json: one big cruiser death per faction at camera 26,
rem      as clips, head against main, switch unset. Out: out_new\clips\ (sheets and both runs' moments, for Neon then Ryan)
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _); relay branch pc-out-3212r1
set "JOB=3212r1"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=3212"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: PIN_NEW = PR 3215 code (export check layers line, --death-shots and --death-fac, look_moments_3212.json); PIN_OLD = main
set "PIN_NEW=ae69c8fb90a85707c78ab3a64128e3acfc4736e5"
set "PIN_OLD=0976fdc5020201636fcba4ea8b4f65c08e10da47"
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_OLD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: a pin is not a full 40-character commit & exit /b 2)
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
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
set "LBAT="
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat" set "LBAT=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not defined LBAT (echo FAILED: no look_bench.bat in tools_live & exit /b 2)
set "TPL=%APPDATA%\Godot\export_templates\4.7.2.stable"
if not exist "%TPL%\windows_release_x86_64.exe" (echo FAILED: no export templates in %TPL%; run tools\pc\jobs\g2_export.bat once to fetch them & exit /b 2)
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call :one new %PIN_NEW%
call :clips
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2 || exit /b 1
call "%HEAD%" ships || exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "VS_LAYER_SPLIT="
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
rem ---- 1. export into this job's own folder
set "EX=%O%\export"
if not exist "%EX%" mkdir "%EX%"
set "PC_GODOT_EXPORT_TEMPLATES=%TPL%"
set "JW_STEP=%1 export" & set "JW_EXPECT=%EX%\Voidsworn.pck" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --export-release "Windows Desktop" "%EX%\Voidsworn.exe" > "%O%\export_log.txt" 2>&1
if errorlevel 1 exit /b 1
for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck) do if not exist "%EX%\%%F" (call "%JW%" fail "export: %%F missing in %EX%" & exit /b 1)
rem ---- 2. export check, with the layers line
set "JW_CONTINUE=1"
set "JW_STEP=%1 check-export" & call "%JW%" run 300 "%EX%\Voidsworn.console.exe" --headless -- --check-export > "%O%\check_export.txt" 2>&1
findstr /c:"[export-check] OK" "%O%\check_export.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "check-export did not print OK, see check_export.txt")
findstr /c:"[export-check] layers flash,core,debris,smoke,sparks,muzzle,body,trail,impact,shield rupture=true VS_LAYER_SPLIT=<unset>" "%O%\check_export.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "the exported build does not draw the layered default, see check_export.txt")
rem ---- 3. two bot battles on the exported build (the g2_export.bat gate)
set "SMOKE_REPORT=%O%\smoke_report.json"
set "SMOKE_OUT=%O%\smoke_output.txt"
set "SMOKE_START="
for /f %%T in ('powershell -NoProfile -Command "[DateTime]::UtcNow.Ticks"') do set "SMOKE_START=%%T"
set "JW_CONTINUE=1"
set "JW_STEP=%1 bot smoke" & set "JW_EXPECT=%SMOKE_REPORT%" & call "%JW%" run 900 "%EX%\Voidsworn.console.exe" --headless -- --bot-runs 2 --fast 40 --report "%SMOKE_REPORT%" > "%SMOKE_OUT%" 2>&1
powershell -NoProfile -Command ^
  "$r = $env:SMOKE_REPORT; $f = Get-Item -LiteralPath $r -ErrorAction SilentlyContinue;" ^
  "if (-not $f) { Write-Output 'FAIL: the smoke wrote no report'; exit 1 };" ^
  "if ($f.LastWriteTimeUtc.Ticks -lt [long]$env:SMOKE_START) { Write-Output 'FAIL: the smoke report is older than this run'; exit 1 };" ^
  "try { $j = Get-Content -LiteralPath $r -Raw | ConvertFrom-Json } catch { Write-Output 'FAIL: the smoke report is not JSON'; exit 1 };" ^
  "$runs = @($j.runs).Count; if ($runs -ne 2 -or $j.errors -ne 0 -or $j.softlocks -ne 0) { Write-Output ('FAIL: smoke report has {0} runs, {1} errors, {2} softlocks (want 2, 0, 0)' -f $runs, $j.errors, $j.softlocks); exit 1 };" ^
  "$bad = @(Select-String -LiteralPath $env:SMOKE_OUT -CaseSensitive -Pattern '^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR|(?:ERROR:\s*)?Parse Error):');" ^
  "if ($bad.Count) { Write-Output ('FAIL: smoke output has a script error: ' + $bad[0].Line.Trim()); exit 1 };" ^
  "Write-Output 'smoke report checked: 2 runs, 0 errors, 0 softlocks, no script errors'" > "%O%\smoke_verdict.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "bot smoke on the exported build, see smoke_verdict.txt")
rem ---- 3b. the exported game's own pictures: layered hits and two Chorus deaths
set "PS=%O%\package_shots"
if not exist "%PS%" mkdir "%PS%"
set "PC_GPU_ISSUE=%LABEL%"
rem the run usually ends at --quit-after (exit 3) before the battle does, so the verdict below decides, not the exit code
set "JW_CONTINUE=1"
set "JW_OPTIONAL=1"
set "JW_STEP=%1 package shots" & call "%JW%" run 720 "%EX%\Voidsworn.console.exe" --resolution 1920x1080 -- --seed 4242 --fac chorus --map open --breach-shots "%PS%" --death-shots 2 --death-fac chorus --window 1920x1080 --quit-after 600 > "%O%\package_shots_log.txt" 2>&1
powershell -NoProfile -Command ^
  "$d = $env:PS; $deaths = @(Get-ChildItem -LiteralPath $d -Filter '*death_chorus_*.png' -ErrorAction SilentlyContinue);" ^
  "$fire = @(Get-ChildItem -LiteralPath $d -Filter '*fire_*.png' -ErrorAction SilentlyContinue);" ^
  "$all = @(Get-ChildItem -LiteralPath $d -Filter '*.png' -ErrorAction SilentlyContinue); $bare = @($all | Where-Object { -not (Test-Path -LiteralPath ($_.FullName + '.provenance.json')) });" ^
  "$bad = @(Select-String -LiteralPath (Join-Path $env:O 'package_shots_log.txt') -Pattern 'SCRIPT ERROR|Parse Error|placeholder hull');" ^
  "Write-Output ('{0} Chorus death frames, {1} fire frames, {2} pictures, {3} without provenance, {4} error lines' -f $deaths.Count, $fire.Count, $all.Count, $bare.Count, $bad.Count);" ^
  "if ($deaths.Count -lt 10 -or $fire.Count -lt 1 -or $bare.Count -gt 0 -or $bad.Count -gt 0) { exit 1 }" > "%O%\package_shots_verdict.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "package shots: want 10 Chorus death frames (two deaths), a fire frame, provenance on all and no errors, see package_shots_verdict.txt")
rem the exported files are rebuildable and big: keep only the logs and pictures
rmdir /s /q "%EX%" 2> nul
exit /b 0

rem ---- 4. death clips, head against main, switch unset, in this job's own bench home
:clips
set "VS_LAYER_SPLIT="
set "CO=%OJ_OUT%\out_new\clips"
if not exist "%CO%" mkdir "%CO%"
copy /y "%OJ_REPO%\godot\bench\look_moments_3212.json" "%OJ_OUT%\look_moments_3212.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "clips: no bench\look_moments_3212.json in the PIN_NEW checkout" & exit /b 0)
set "LB_HOME=%VT%\look_bench_3212_%OJ_LEAF%"
if exist "%LB_HOME%" (set "JW_CONTINUE=1" & call "%JW%" fail "clips: bench home already exists: %LB_HOME%" & exit /b 0)
set "LB_MOMENTS=%OJ_OUT%\look_moments_3212.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_PRE_RUN="
set "LB_RUN_NAME="
set "JW_NO_JANITOR=1"
call "%JW%" note "death clips head %PIN_NEW:~0,8% vs main %PIN_OLD:~0,8% (VS_LAYER_SPLIT unset) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% %PIN_OLD% > "%CO%\look_bench_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR="
set "PC_GPU_ISSUE=%LABEL%"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "death clips exit %EL%, see clips\look_bench_log.txt and %LB_HOME%\status.txt")
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%CO%\look_bench_log.txt" > nul 2> nul
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "death clips: script or parse error in clips\look_bench_log.txt")
if exist "%LB_HOME%\sheets" (set "JW_STEP=copy sheets" & call "%JW%" copy "%LB_HOME%\sheets" "%CO%\sheets" "%CO%\copy_sheets.txt")
for /f "delims=" %%D in ('dir /b /ad "%LB_HOME%\runs" 2^>nul') do if exist "%LB_HOME%\runs\%%D\moments" (
  set "JW_STEP=copy moments %%D" & call "%JW%" copy "%LB_HOME%\runs\%%D\moments" "%CO%\moments_%%D" "%CO%\copy_moments_%%D.txt"
  if exist "%LB_HOME%\runs\%%D\bench.json" copy /y "%LB_HOME%\runs\%%D\bench.json" "%CO%\bench_%%D.json" > nul
)
if not exist "%CO%\sheets" (set "JW_CONTINUE=1" & call "%JW%" fail "death clips: no sheets in %LB_HOME%")
set "LB_HOME="
set "LB_TOOL_REF="
set "LB_MOMENTS="
exit /b 0
