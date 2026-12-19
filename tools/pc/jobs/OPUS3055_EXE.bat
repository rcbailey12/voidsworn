@echo off
rem PC_GPU_QUEUE=solo
rem Issue 3055, packaged-exe check of the kept battle stage. Measure only.
rem The Board queues it with the reviewed head, and an optional control commit for matched cold comparison:
rem   OPUS3055_EXE.bat <candidate 40-character commit> [control 40-character commit]
rem 0. Snapshot the built ship assets ONCE per proof (exe3055_ships_snapshot.ps1) and log the shared SHA256 manifest,
rem    so candidate and control consume identical ship glbs and scenes even if a ship publish lands mid-proof
rem    (Artoo, PR 3386 comment 7553003440). Optional OPUS3055_SHIPS_SNAPSHOT reuses an already-frozen snapshot folder.
rem 1. g2_export.bat with G2_NO_PROMOTE: export, check and bot smoke on a separate candidate. The installed exe stays.
rem 2. That exe, windowed, GPU solo, fresh profile: 12 Quick Battles, seed 1001, with PR 3015's load clock drive.
rem    stage_soak_report.js checks cold timing, the first four repeats, memory/node bounds and writes exe.md.
rem    When a second commit is given, it runs the control side against the same snapshot (default 2 Quick Battles into
rem    control\, overridable via OPUS3055_CONTROL_BATTLES), validates positive cold timing and matched workload against
rem    exe\exe.jsonl (candidate-only speed and memory bounds exempt), and verifies both sides copied identical ship bytes.
rem    Note: paired control reruns cold import (5400 s ceiling), ships cache, export and exe battles, roughly doubling job duration.
rem The export folder is about 7 GB: rebuildable, the janitor's once the Board has the numbers.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3055exe"
set "LABEL=3055"
set "TOOLS=godot node"
set "PIN_NEW=%~1"
set "PIN_OLD=%~2"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }; if ($env:PIN_OLD -and $env:PIN_OLD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit and optional 40-character control commit & exit /b 2)
rem a fresh checkout, as the overnight export uses (a lean GPU slot drops payloads the export needs)
set "OJ_SLOTS=0"
set "OJ_COLD_SLOT_REASON=g2_export.bat exports and smokes a whole checkout, as the overnight export does; the exe then runs as a first-time player gets it"
set "OJ_SLOT_KIND=gpu"
set "OJ_SHARED_WORLD=0"
set "OJ_COLD_WORLD_REASON=a first-time player has no world bakes; the first battle must bake its own as the game does"
set "OJ_TEMPLATE_DEFAULTS=1"
rem Keep exe3055_ships_snapshot.ps1 as the single ship snapshot owner even when opus_job_head supports OJ_FREEZE_SHIPS (PR 3511).
set "OJ_FREEZE_SHIPS="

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

set "SNAP_PS=%~dp0exe3055_ships_snapshot.ps1"
if not exist "%SNAP_PS%" (call "%JW%" fail "missing %SNAP_PS%" & call "%HEAD%" tail & exit /b 1)
rem Keep our hash receipt distinct from opus_job_head's OJ_OUT\ships_snapshot_hashes.txt sentinel (PR 3511).
set "SNAP_HASHES=%OJ_OUT%\exe3055_ships_snapshot_hashes.txt"
set "SNAP_OWNED=0"
set "SNAP_DIR="
set "NEW_REPO="
set "CTRL_BATTLES=%OPUS3055_CONTROL_BATTLES%"
if not defined CTRL_BATTLES set "CTRL_BATTLES=2"

if not defined PIN_OLD goto after_pair_diskcheck
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" diskcheck "%OJ_OUT%" old >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "not enough free disk space for paired control checkout, see %OJ_ST%" & set "JOB_RC=1" & goto after_sides)
:after_pair_diskcheck

call :prepare_ships_snapshot
set "JOB_RC=%ERRORLEVEL%"
if not "%JOB_RC%"=="0" goto after_sides
call :side new "%PIN_NEW%" exe 12 1
set "JOB_RC=%ERRORLEVEL%"
if not "%JOB_RC%"=="0" goto after_sides
if not defined PIN_OLD goto check_external_snapshot
call :side old "%PIN_OLD%" control "%CTRL_BATTLES%" 0
set "JOB_RC=%ERRORLEVEL%"
if not "%JOB_RC%"=="0" goto after_sides
powershell -NoProfile -ExecutionPolicy Bypass -File "%SNAP_PS%" -Action verify -Destination "%SNAP_DIR%" -HashFile "%SNAP_HASHES%" -SideA "%OJ_OUT%\new_ships_copied.txt" -SideB "%OJ_OUT%\old_ships_copied.txt" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "candidate and control ship bytes differed, see %OJ_ST%" & set "JOB_RC=1")
goto after_sides
:check_external_snapshot
if defined OPUS3055_SHIPS_SNAPSHOT (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%SNAP_PS%" -Action check -Destination "%OPUS3055_SHIPS_SNAPSHOT%" -HashFile "%SNAP_HASHES%" >> "%OJ_ST%" 2>&1
  if errorlevel 1 (call "%JW%" fail "provided ship snapshot changed during run, see %OJ_ST%" & set "JOB_RC=1")
)
:after_sides
if "%SNAP_OWNED%"=="1" if defined SNAP_DIR powershell -NoProfile -ExecutionPolicy Bypass -File "%SNAP_PS%" -Action cleanup -Destination "%SNAP_DIR%" >> "%OJ_ST%" 2>&1
call "%HEAD%" tail
set "TAIL_RC=%ERRORLEVEL%"
if not "%JOB_RC%"=="0" exit /b %JOB_RC%
exit /b %TAIL_RC%

:prepare_ships_snapshot
if defined OPUS3055_SHIPS_SNAPSHOT (
  set "SNAP_DIR=%OPUS3055_SHIPS_SNAPSHOT%"
  set "LB_SHIPS=%OPUS3055_SHIPS_SNAPSHOT%"
  powershell -NoProfile -ExecutionPolicy Bypass -File "%SNAP_PS%" -Action hash -Destination "%OPUS3055_SHIPS_SNAPSHOT%" -HashFile "%SNAP_HASHES%" >> "%OJ_ST%" 2>&1
  if errorlevel 1 (call "%JW%" fail "provided ship snapshot failed hash check, see %OJ_ST%" & exit /b 1)
  exit /b 0
)
set "SRC_SHIPS=%LB_SHIPS%"
if not defined SRC_SHIPS set "SRC_SHIPS=%VT%\build\godot"
set "SNAP_DIR=%TEMP%\voidsworn-ships-snap-%OJ_LEAF%"
set "SNAP_OWNED=1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%SNAP_PS%" -Action snapshot -Source "%SRC_SHIPS%" -Destination "%SNAP_DIR%" -HashFile "%SNAP_HASHES%" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "ship assets snapshot failed, see %OJ_ST%" & exit /b 1)
set "LB_SHIPS=%SNAP_DIR%"
exit /b 0

rem ---- one side: %1 checkout name (new|old), %2 40-char commit, %3 output folder (exe|control), %4 battles, %5 packaged gate (1|0)
:side
set "SIDE_NAME=%~1"
set "SIDE_PIN=%~2"
set "SIDE_TAG=%~3"
set "SIDE_N=%~4"
set "SIDE_GATE=%~5"
call "%HEAD%" checkout %SIDE_NAME% %SIDE_PIN%
if errorlevel 1 exit /b 1
if /i "%SIDE_NAME%"=="new" set "NEW_REPO=%OJ_REPO%"
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\%SIDE_TAG%"
if not exist "%O%" mkdir "%O%"
if exist "%SNAP_HASHES%" copy /y "%SNAP_HASHES%" "%O%\ships_snapshot_hashes.txt" >nul
rem Board 14:32Z Dec 8: EXE3055R6 hit g2_export's 1800 s ceiling at 91 % of a cold import. Import the cold checkout first as its own
rem step (CPU only, 5400 s ceiling, its own log), so g2_export's import finds it warm and keeps its 1800 s cap.
rem Issue 3398: seed the cold checkout from slots\shared_godot (read-only hard links) so per-job private .godot stays small.
call "%JW%" note "side %SIDE_NAME% (%SIDE_TAG%) %SIDE_PIN%"
set "PC_GPU_MODE=none"
set "TMO_SHARED_IMPORT=1"
set "JW_STEP=cold import before export" & set "JW_EXPECT=%OJ_REPO%\godot\.godot\global_script_class_cache.cfg" & call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\cold_import_log.txt" 2>&1
set "EX_IMP_RC=%ERRORLEVEL%"
set "TMO_SHARED_IMPORT="
if not "%EX_IMP_RC%"=="0" (call "%JW%" fail "%SIDE_NAME% cold import, see %SIDE_TAG%\cold_import_log.txt" & exit /b 1)
rem Board 14:44Z Dec 8 (#208): R5B exported 36 damage and wreck scenes whose textures were missing from gen. Rebuild the whole
rem ships cache on this checkout first, as publish_ship.bat step 5 does, so the export packs only scenes whose textures exist.
set "JW_STEP=ships cache before export" & set "JW_EXPECT=%O%\ships_only_log.txt" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://render/build_assets.gd -- --ships-only > "%O%\ships_only_log.txt" 2>&1
if errorlevel 1 (call "%JW%" fail "%SIDE_NAME% ships cache, see %SIDE_TAG%\ships_only_log.txt" & exit /b 1)
findstr /c:"[assets] ships refreshed:" "%O%\ships_only_log.txt" >nul || (call "%JW%" fail "%SIDE_NAME% ships cache printed no refreshed line, see %SIDE_TAG%\ships_only_log.txt" & exit /b 1)
rem Board #213 Dec 8 (Artoo): prove the prune, not only the refreshed line: the 36 R5B scenes are gone or complete and no gen
rem resource has a missing dependency. The check script is copied in, run headless and removed.
set "GC_SRC=%OJ_REPO%\tools\pc\jobs\exe3055_gen_check.gd"
if not exist "%GC_SRC%" if defined NEW_REPO set "GC_SRC=%NEW_REPO%\tools\pc\jobs\exe3055_gen_check.gd"
copy /y "%GC_SRC%" "%OJ_REPO%\godot\zz_exe3055_gen_check.gd" >nul
set "JW_STEP=%SIDE_NAME% gen dependency check after ships cache" & set "JW_EXPECT=%O%\gen_check_log.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://zz_exe3055_gen_check.gd > "%O%\gen_check_log.txt" 2>&1
set "GC_RC=%ERRORLEVEL%"
del /q "%OJ_REPO%\godot\zz_exe3055_gen_check.gd" "%OJ_REPO%\godot\zz_exe3055_gen_check.gd.uid" 2>nul
if not "%GC_RC%"=="0" (call "%JW%" fail "%SIDE_NAME% gen dependency check, see %SIDE_TAG%\gen_check_log.txt" & exit /b 1)
findstr /b /c:"[gencheck] OK" "%O%\gen_check_log.txt" >nul || (call "%JW%" fail "%SIDE_NAME% gen dependency check printed no OK line, see %SIDE_TAG%\gen_check_log.txt" & exit /b 1)
set "PC_GPU_MODE="
set "G2_EXPORT_TO="
set "G2_NO_PROMOTE=1"
rem Artoo on PR 3079: this export writes its own log, never the shared shots\g2_export_log.txt another export may truncate.
set "G2_LOG=%O%\g2_export_log.txt"
rem Issue 3055 run 7 (Opus blocker 1): run the candidate's g2_export.bat for both sides so a main control checkout
rem without G2_CANDIDATE= still exports %OJ_REPO%\godot cleanly; fall back to g2_export_log.txt if needed.
set "EX_BAT=%OJ_REPO%\tools\pc\jobs\g2_export.bat"
if defined NEW_REPO if exist "%NEW_REPO%\tools\pc\jobs\g2_export.bat" set "EX_BAT=%NEW_REPO%\tools\pc\jobs\g2_export.bat"
if not exist "%EX_BAT%" (call "%JW%" fail "%SIDE_NAME% missing g2_export.bat: %EX_BAT%" & exit /b 1)
pushd "%VT%\build"
call "%EX_BAT%" "%OJ_REPO%\godot" > "%O%\export_call.txt" 2>&1
set "EX_RC=%ERRORLEVEL%"
popd
set "G2_NO_PROMOTE="
set "G2_LOG="
if not "%EX_RC%"=="0" (call "%JW%" fail "%SIDE_NAME% g2_export, see %SIDE_TAG%\g2_export_log.txt" & exit /b 1)
set "X="
for /f "usebackq tokens=1,* delims==" %%A in ("%O%\export_call.txt") do if "%%A"=="G2_CANDIDATE" set "X=%%B"
if defined X goto side_have_candidate
set "O_G2_LOG=%O%\g2_export_log.txt"
if exist "%O_G2_LOG%" for /f "usebackq delims=" %%L in (`powershell -NoProfile -Command "$p=''; foreach($l in [IO.File]::ReadAllLines($env:O_G2_LOG)){ if($l -match '^OK: candidate checked and kept in (.+?); the live export was not replaced\s*$'){ $p=$Matches[1].Trim() } }; if($p){ $p }"`) do set "X=%%L"
set "O_G2_LOG="
:side_have_candidate
if not defined X (call "%JW%" fail "%SIDE_NAME% g2_export returned no candidate path" & exit /b 1)
if not exist "%X%\Voidsworn.exe" (call "%JW%" fail "%SIDE_NAME% no Voidsworn.exe in the test export folder" & exit /b 1)
set "VS_LOAD_CLOCK_QUICK_SEED=1001"
set "PC_GPU_MODE=solo"
set "VS_LOAD_CLOCK=%O%\exe.jsonl"
set "VS_LOAD_CLOCK_DRIVE=quick:%SIDE_N%"
set "JW_STEP=%SIDE_NAME% exe launch" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\exe.jsonl" & call "%JW%" run 1200 "%X%\Voidsworn.exe" > "%O%\exe_console.txt" 2>&1
set "EXE_RC=%ERRORLEVEL%"
if "%JW_REQUEUED%"=="1" exit /b 129
set "PC_GPU_MODE="
set "VS_LOAD_CLOCK="
set "VS_LOAD_CLOCK_DRIVE="
rem Prefer the candidate stage_soak_report.js on both sides so a main control checkout runs the paired validation.
set "REP_JS=%OJ_REPO%\tools\pc\jobs\stage_soak_report.js"
if defined NEW_REPO if exist "%NEW_REPO%\tools\pc\jobs\stage_soak_report.js" set "REP_JS=%NEW_REPO%\tools\pc\jobs\stage_soak_report.js"
if not exist "%REP_JS%" (call "%JW%" fail "%SIDE_NAME% missing stage_soak_report.js: %REP_JS%" & exit /b 1)
set "REPORT_RC=0"
if not "%SIDE_GATE%"=="1" goto side_control_report
set "JW_STEP=%SIDE_NAME% exe report" & set "JW_EXPECT=%O%\exe.md" & call "%JW%" run 120 "%JW_NODE%" "%REP_JS%" "%O%" exe %SIDE_N% --packaged > "%O%\exe_report_console.txt" 2>&1
set "REPORT_RC=%ERRORLEVEL%"
goto side_report_done
:side_control_report
rem Artoo on PR 3506: control validation is required and folded into REPORT_RC (exempt from candidate-only speed/memory bounds).
set "JW_STEP=%SIDE_NAME% exe report" & set "JW_EXPECT=%O%\exe.md" & call "%JW%" run 120 "%JW_NODE%" "%REP_JS%" "%O%" exe %SIDE_N% --control --pair "%OJ_OUT%\exe\exe.jsonl" > "%O%\exe_report_console.txt" 2>&1
set "REPORT_RC=%ERRORLEVEL%"
:side_report_done
rem Artoo on PR 3386: a nonzero or timed-out exe launch fails the job even when its rows made a valid report.
if not "%EXE_RC%"=="0" exit /b 1
exit /b %REPORT_RC%
