@echo off
rem Issue 3065 (R554 item 6): the trim + mask pilot, PC look. The Board queues it with reviewed 40-character commits:
rem   OPUS3065_TRIM.bat <head commit> <control commit>
rem   head:    PR 3092's head (has godot/render/trim_mask_material.gd, godot/render/test/trim_mask_probe.gd,
rem            godot/bench/look_moments_3065.json and tools/pc/jobs/trim_3065_report.js)
rem   control: main without the PR
rem Head first, in its own fresh checkout (never a warm slot: the head swaps two ship folders in its checkout):
rem   swap     fetches the cloud pilot side copies of V16_37 and I15_11 from voidsworn-relay (branch
rem            claude/project-thread-n8s1ya, pinned to RELAY_PIN below, folder pc-in-3065r1), keeps a copy of each
rem            installed folder in head\installed\, lays the pilot files over the checkout's assets\ships\<code>\ (the
rem            installed breach and wreck parts stay), and rebuilds the checkout's ship cache (build_assets --ships-only)
rem   probe    trim_mask_probe.gd per ship: Performance texture memory, installed copy against pilot, on this PC
rem   relief   trim_relief_probe.gd per ship (run 4, Neon look r3): the trim's normal relief on the intact pilot hull and on its
rem            wreck chunks at +2.0 s, cam 26; summary.md fails if a chunk keeps under half the hull's relief
rem   look     look_bench rows bench/look_moments_3065.json: each ship at rest, under one hull hit and in a blast death,
rem            cameras 170 and 26
rem   restore  puts the installed folders and the cache files back in the head checkout
rem Then control: the same rows file (copied from the head before the checkout moves) on the control commit, installed ships.
rem summary.md in the out folder: the swap record, both memory readouts, each side's rows side by side and any failure.
rem Every row at both cameras must exist on both sides, both probes must have measured both ships, and both sides must have
rem measured the same installed fleet, or the summary says INCOMPLETE and the job fails. Every step's nonzero return is
rem recorded as a failure, and the other side still runs. Nothing is installed: the swap lives in the head's throwaway
rem checkout, and build\godot and Ryan's game are never written.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3065"
set "LABEL=3065"
set "TOOLS=godot node"
set "PIN_HEAD=%~1"
set "PIN_CONTROL=%~2"
set "RELAY_PIN=61db7eb73ea81f6dc1a56582130ba813a22a0cd4"
set "RELAY_URL=https://github.com/rcbailey12/voidsworn-relay"
set "RELAY_BRANCH=claude/project-thread-n8s1ya"
set "PILOTS=V16_37 I15_11"
powershell.exe -NoProfile -Command "if ($env:PIN_HEAD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_CONTROL -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character head and control commits & exit /b 2)
rem A fresh checkout per side: the head lays the pilot copies over its own assets\ships, and a warm slot would carry them
rem into the next job (its reset keeps changed ship files).
set "OJ_SLOTS=0"
set "OJ_COLD_SLOT_REASON=the head side swaps the pilot side copies into its own checkout's assets\ships"
set "OJ_LEAN_SLOT=0"
set "OJ_PRIVATE_SLOT_REASON=the head side writes ship files in its checkout"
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

rem the look rows and copies share the GPU; only the memory probe below takes it alone (solo_steps_lint, issue 3182)
set "PC_GPU_MODE="
call :one head %PIN_HEAD%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head side %PIN_HEAD% stopped early, see status.txt")
if defined SWAPPED call :restore
call :one control %PIN_CONTROL%
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "control side %PIN_CONTROL% stopped early, see status.txt")
set "PC_GPU_MODE="
call :report
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, (head only) rows copy, swap and probe, then the look rows.
:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%1"
if not exist "%O%" mkdir "%O%"
if not exist "%O%" (call "%JW%" fail "could not make %O%" & exit /b 1)
set "JW_STEP=%1 import" & call "%JW%" run 3600 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if /i not "%1"=="head" goto one_look
if not exist "%OJ_REPO%\godot\bench\look_moments_3065.json" (call "%JW%" fail "head %2 has no godot/bench/look_moments_3065.json" & exit /b 1)
if not exist "%OJ_REPO%\godot\render\test\trim_mask_probe.gd" (call "%JW%" fail "head %2 has no godot/render/test/trim_mask_probe.gd" & exit /b 1)
copy /y "%OJ_REPO%\godot\bench\look_moments_3065.json" "%OJ_OUT%\look_moments_3065.json" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the rows file into %OJ_OUT%" & exit /b 1)
copy /y "%OJ_REPO%\tools\pc\jobs\trim_3065_report.js" "%OJ_OUT%\trim_3065_report.js" > nul
if errorlevel 1 (call "%JW%" fail "could not copy the report script into %OJ_OUT%" & exit /b 1)
call :swap
if errorlevel 1 exit /b 1
for %%C in (%PILOTS%) do call :probe %%C
for %%C in (%PILOTS%) do call :relief %%C
:one_look
set "JW_STEP=%1 look bench rows" & set "JW_CONTINUE=" & set "JW_EXPECT=%O%\look\bench.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 res://bench/look_bench.tscn -- --out "%O%\look" --part moments --moments "%OJ_OUT%\look_moments_3065.json" --commit %2 > "%O%\look.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"SCRIPT ERROR" "%O%\look.txt" > "%O%\script_errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1: the look bench logged a script error, see %1\script_errors.txt")
exit /b 0

rem ---- the pilot side copies into the head checkout (only there), with a copy of each installed folder and cache file kept
:swap
set "RI=%OJ_OUT%\relay_in"
set "SH=%OJ_REPO%\godot\assets\ships"
set "GEN=%OJ_REPO%\godot\gen"
set "SWAPLOG=%O%\pilot_swap.txt"
> "%SWAPLOG%" echo relay %RELAY_URL% branch %RELAY_BRANCH% pinned %RELAY_PIN%
git -c core.autocrlf=false init -q "%RI%" >> "%SWAPLOG%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not make the relay folder %RI%" & exit /b 1)
git -C "%RI%" -c core.autocrlf=false fetch -q --depth 1 "%RELAY_URL%" "%RELAY_BRANCH%" >> "%SWAPLOG%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not fetch the pilot side copies from the relay, see head\pilot_swap.txt" & exit /b 1)
set "GOT="
for /f %%H in ('git -C "%RI%" rev-parse FETCH_HEAD') do set "GOT=%%H"
>> "%SWAPLOG%" echo fetched %GOT%
if /i not "%GOT%"=="%RELAY_PIN%" (call "%JW%" fail "the relay branch is at %GOT%, not the pinned %RELAY_PIN%" & exit /b 1)
git -C "%RI%" -c core.autocrlf=false checkout -q FETCH_HEAD -- pc-in-3065r1 >> "%SWAPLOG%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not check out pc-in-3065r1 from the relay commit" & exit /b 1)
set "RP=%RI%\pc-in-3065r1"
for %%C in (%PILOTS%) do if not exist "%RP%\%%C\%%C.glb" (call "%JW%" fail "the relay copy has no %%C\%%C.glb" & exit /b 1)
for %%C in (%PILOTS%) do if not exist "%SH%\%%C\%%C.glb" (call "%JW%" fail "the checkout has no installed %%C to compare with" & exit /b 1)
mkdir "%O%\installed" "%O%\installed_gen\ships" "%O%\installed_gen\damage" "%O%\installed_gen\wreck" 2> nul
copy /y "%GEN%\manifest.json" "%O%\installed_gen\manifest.json" > nul
if errorlevel 1 (call "%JW%" fail "could not keep gen\manifest.json" & exit /b 1)
for %%C in (%PILOTS%) do call :keep %%C
if errorlevel 1 exit /b 1
set "SWAPPED=1"
for %%C in (%PILOTS%) do (
  robocopy "%RP%\%%C" "%SH%\%%C" /E /NFL /NDL /NJH /NJS /R:1 /W:1 >> "%SWAPLOG%" 2>&1
  if errorlevel 8 (call "%JW%" fail "could not lay the pilot copy of %%C over the checkout" & exit /b 1)
  >> "%SWAPLOG%" echo %%C: pilot files laid over %SH%\%%C, installed copy kept in head\installed\%%C
)
set "JW_STEP=head ship cache with the pilot copies" & set "JW_CONTINUE=" & set "JW_EXPECT=" & call "%JW%" run 3600 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://render/build_assets.gd -- --ships-only > "%O%\ships_cache.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"A4 ship V16_37" "%O%\ships_cache.txt" > nul
if errorlevel 1 (call "%JW%" fail "the ship cache did not rebuild V16_37 from the pilot copy, see head\ships_cache.txt" & exit /b 1)
findstr /l /c:"A4 ship I15_11" "%O%\ships_cache.txt" > nul
if errorlevel 1 (call "%JW%" fail "the ship cache did not rebuild I15_11 from the pilot copy, see head\ships_cache.txt" & exit /b 1)
findstr /l /c:"A4 ship" "%O%\ships_cache.txt" >> "%SWAPLOG%"
exit /b 0

:keep
robocopy "%SH%\%1" "%O%\installed\%1" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > nul 2>&1
if errorlevel 8 (call "%JW%" fail "could not keep a copy of the installed %1" & exit /b 1)
for %%D in (ships damage wreck) do if exist "%GEN%\%%D\%1*.scn" copy /y "%GEN%\%%D\%1*.scn" "%O%\installed_gen\%%D\" > nul
exit /b 0

rem ---- texture memory, installed copy against pilot, on this PC (the probe writes <code>_trim_probe.json and four frames)
:probe
set "PF=-"
if /i "%1"=="I15_11" set "PF=ithar"
if /i "%1"=="V16_37" set "PF=voidsworn"
rem PC_GPU_SOLO_WHY=texture memory probe needs the GPU alone
set "PC_GPU_MODE=solo"
set "JW_STEP=head memory probe %1" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\probe\%1_trim_probe.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://render/test/trim_mask_probe.gd -- --control "%O%\installed\%1" --pilot "%RP%\%1" --code %1 --faction %PF% --out "%O%\probe" --size 1920x1080 > "%O%\probe_%1.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head memory probe %1 failed, see head\probe_%1.txt")
set "PC_GPU_MODE="
exit /b 0

rem ---- trim relief, intact pilot hull against its wreck chunks (writes probe\<code>_relief.json and its on/off frames)
:relief
set "PF=-"
if /i "%1"=="I15_11" set "PF=ithar"
if /i "%1"=="V16_37" set "PF=voidsworn"
set "JW_STEP=head trim relief %1" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\probe\%1_relief.json" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --script res://render/test/trim_relief_probe.gd -- --pilot "%RP%\%1" --code %1 --faction %PF% --out "%O%\probe" --size 1920x1080 > "%O%\relief_%1.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "head trim relief %1 failed, see head\relief_%1.txt and probe\%1_relief.json")
exit /b 0

rem ---- the installed folders and cache files back in the head checkout, so its own copy proof holds at the tail
:restore
for %%C in (%PILOTS%) do (
  rmdir /s /q "%SH%\%%C"
  robocopy "%O%\installed\%%C" "%SH%\%%C" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > nul 2>&1
  if errorlevel 8 (set "JW_CONTINUE=1" & call "%JW%" fail "could not put the installed %%C back in the head checkout")
)
for %%D in (ships damage wreck) do if exist "%O%\installed_gen\%%D\*.scn" copy /y "%O%\installed_gen\%%D\*.scn" "%GEN%\%%D\" > nul
copy /y "%O%\installed_gen\manifest.json" "%GEN%\manifest.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "could not put gen\manifest.json back in the head checkout")
>> "%SWAPLOG%" echo restored the installed folders and cache files in the head checkout
set "SWAPPED="
exit /b 0

rem ---- summary.md: swap record, both memory readouts, every expected row and camera per side, one fleet. Exit 1 = INCOMPLETE.
:report
if not exist "%OJ_OUT%\trim_3065_report.js" (set "JW_CONTINUE=1" & call "%JW%" fail "no report script: the head side never got that far" & exit /b 1)
set "JW_STEP=summary" & set "JW_CONTINUE=1" & set "JW_EXPECT=%OJ_OUT%\summary.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_OUT%\trim_3065_report.js" "%OJ_OUT%" %PIN_HEAD% %PIN_CONTROL% > "%OJ_OUT%\summary_console.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "summary: INCOMPLETE, see summary.md")
exit /b 0
