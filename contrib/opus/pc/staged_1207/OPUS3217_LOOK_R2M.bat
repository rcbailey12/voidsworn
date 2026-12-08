@echo off
rem Issue 3217 run 2 on the merged head (PR 3227 after #3149, Artoo 01:44 UTC): the Hollow Sun lens and disc, before (main) and after (PR head), on the PC.
rem Queue declaration for the Board's wrapper: rem PC_GPU_QUEUE=staged 1 4   (pictures only, no timing, no solo step)
rem Per commit, each Godot start under the watchdog with its throwaway profile:
rem   beats_solo   the slice bench's seven beats at cameras 170 and 26 on the dead-star board (Neon's c26 rectangle, 2_mid_turn)
rem   look         the slice look_bench moment rows at cameras 170 and 26 (Neon's c170 diagonal cut and disc seam)
rem   sky          stop_sky_shots r512_lookdev map_podium (the podium's 3D dead star, same shaders)
rem   bay          shipyard_bay_shots.gd (#3149's SY-A bay with the sky's Hollow Sun), so lens and bay are proven together
rem The slice bench is not on main yet (PR 3087), so its four bench files are written into each checkout from PR 3087's
rem reviewed head 4787fc08 (git show, nothing staged); they are bench files only, no game code.
rem Relay: tools\pc\relay_push.bat 3217r2m <attempt> (voidsworn-relay-2, branch pc-out-3217r2m).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=3217r2m"
set "LABEL=3217"
set "TOOLS=godot"
set "PIN_NEW=9fa315a3469ea603f2e54d80bc055d4357c5b7d6"
set "PIN_OLD=c1efb12da0c24d13caed2cc2b71b0dc543517fe5"
set "PIN_BENCH=4787fc08874787e754310c2278efc32a01cce225"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=0"
set "OJ_PRIVATE_SLOT_REASON=writes the slice bench files from PR 3087 (4787fc08) into the checkout; not on main yet"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"
set "OJ_NEED_HULLS=V16_37 I15_11"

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

call :one new %PIN_NEW%
if errorlevel 1 goto done
call :one old %PIN_OLD%
:done
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, bench files, import, then the pictures. Every Godot start goes through job_wrap.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
git -C "%OJ_REPO%" cat-file -e %PIN_BENCH%^^{commit} 2>nul
if errorlevel 1 git -C "%OJ_REPO%" fetch -q https://github.com/rcbailey12/voidsworn.git claude/project-thread-oqry53 > "%O%\bench_fetch.txt" 2>&1
git -C "%OJ_REPO%" cat-file -e %PIN_BENCH%^^{commit} 2>nul
if errorlevel 1 (call "%JW%" fail "%1: slice bench commit %PIN_BENCH% not reachable" & exit /b 1)
for %%F in (slice_vigil_prism.gd slice_vigil_prism.tscn slice_vigil_prism_targets.json look_moments_slice_vigil_prism.json) do (
  git -C "%OJ_REPO%" show %PIN_BENCH%:godot/bench/%%F > "%OJ_REPO%\godot\bench\%%F"
  if errorlevel 1 (call "%JW%" fail "%1: could not write bench file %%F" & exit /b 1)
)
>> "%OJ_ST%" echo %1: slice bench files written from %PIN_BENCH%
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
set "SCENE=res://bench/slice_vigil_prism.tscn"
set "TMO_FATAL_PATTERN=\[scene_gate\] STALLED"
set "JW_STEP=%1 beats solo" & set "JW_EXPECT=%O%\beats_solo\sheet_c26.png" & call "%JW%" run 1800 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 %SCENE% -- --part beats --out "%O%\beats_solo" --commit %2 > "%O%\beats_solo.txt" 2>&1
if errorlevel 1 exit /b 1
set "TMO_FATAL_PATTERN="
set "JW_STEP=%1 look moments" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 5400 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments res://bench/look_moments_slice_vigil_prism.json --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
set "JW_STEP=%1 sky podium" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\sky\podium_hollow_sun.png" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://world/stop_sky_shots.gd -- --mode r512_lookdev --part map_podium --out "%O%\sky" --res 1920x1080 > "%O%\sky.txt" 2>&1
set "JW_STEP=%1 bay" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\bay\SY-A_bay_%1_real.png.provenance.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --resolution 1920x1080 --script res://ui/campaign/shipyard_bay_shots.gd -- --out "%O%\bay" --tag %1 > "%O%\bay.txt" 2>&1
findstr /l /c:"SCRIPT ERROR" /c:"SHADER ERROR" "%O%\beats_solo.txt" "%O%\look.txt" "%O%\sky.txt" "%O%\bay.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: a script or shader error was logged, see out_%1\script_errors.txt")
exit /b 0
