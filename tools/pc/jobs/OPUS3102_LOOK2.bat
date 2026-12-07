@echo off
rem Issue 3102 run 1 (r2 of the bat: pictures share the GPU, no solo claim; OPUS3102_LOOK.bat retired): the PC look for the baseline battle glitches Neon found on pc-out-3055r1. Look only, no bake.
rem The Board queues it with the reviewed head: OPUS3102_LOOK2.bat <40-character commit>
rem One commit; Neon's soak_b1_c26.png (pc-out-3055r1 a5e5b1a8) is the "before". Every step runs
rem godot/main/test/baseline_3102_shots.gd from the checkout, windowed, on the installed ships:
rem   shots\    Quick battle seed 1001 (Neon's battle): c170.png at home, c26.png on Hullbreaker C13s_23 with its full
rem             plate up; shots.json says whether the drop-line draws at each camera (it should not at c26) and how much
rem             of the plate covers its own hull box at c26 (it should be 0 unless the hull fills the screen)
rem   quit\     New run (campaign seed 31) to the first battle, then a direct quit; quit.json counts the
rem             "material is null" errors (Neon saw 200; 0 expected)
rem   texture\  the installed C13s_23 colour and glow maps: lavender texel share with a mask picture, and the glow
rem             map's lit share, so the lavender patches and flat orange dots are traced to the paint or the light
rem Pictures go to the Board and Neon before Ryan.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3102"
set "LABEL=3102"
set "TOOLS=godot"
set "PIN_NEW=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)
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

call :one
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout new %PIN_NEW%
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "JW_STEP=import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%OJ_OUT%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "S=res://main/test/baseline_3102_shots.gd"
set "O=%OJ_OUT%\texture"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=texture" & set "JW_EXPECT=%O%\texture.json" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" -s %S% -- --mode3102 texture --out3102 "%O%" > "%O%\console.txt" 2>&1
set "O=%OJ_OUT%\shots"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=shots" & set "JW_EXPECT=%O%\shots.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" -s %S% -- --seed 1001 --mode3102 shots --out3102 "%O%" > "%O%\console.txt" 2>&1
set "O=%OJ_OUT%\quit"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=campaign quit" & set "JW_EXPECT=%O%\quit.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" -s %S% -- --mode3102 quit --out3102 "%O%" > "%O%\console.txt" 2>&1
rem Artoo on PR 3105: both pictures and a zero quit count are required, not only the json sidecars
if not exist "%OJ_OUT%\shots\c26.png" (set "JW_CONTINUE=1" & call "%JW%" fail "shots\c26.png missing")
if not exist "%OJ_OUT%\shots\c170.png" (set "JW_CONTINUE=1" & call "%JW%" fail "shots\c170.png missing")
findstr /l /c:"[3102] FAIL" /c:"SCRIPT ERROR" "%OJ_OUT%\texture\console.txt" "%OJ_OUT%\shots\console.txt" "%OJ_OUT%\quit\console.txt" > "%OJ_OUT%\errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "a step logged [3102] FAIL or a script error: see errors.txt")
exit /b 0
