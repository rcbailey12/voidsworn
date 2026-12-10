@echo off
rem Issue 3055 run 1, packaged-exe check of the kept battle stage. Measure only.
rem The Board queues it with the reviewed head: OPUS3055_EXE.bat <40-character commit>
rem 1. g2_export.bat on that checkout with G2_EXPORT_TO: the usual export, export check and 2-battle bot smoke, then the
rem    build goes to build\export-3055-<first 8 of the commit>, never into build\export (Ryan's exe stays as it is).
rem 2. That exe, windowed, GPU solo, fresh profile: two Quick battles back to back with PR 3015's load clock drive
rem    (quick:2, seed 1001, the stage on as the game's default). load_clock_report.js is not used (it wants three
rem    launches); stage_soak_report.js checks both battles finished on one stage and writes exe.md with the times.
rem The export folder is about 7 GB: rebuildable, the janitor's once the Board has the numbers.
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3055exe"
set "LABEL=3055"
set "TOOLS=godot node"
set "PIN_NEW=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the reviewed 40-character commit & exit /b 2)
rem a fresh checkout, as the overnight export uses (a lean GPU slot drops payloads the export needs)
set "OJ_SLOTS=0"
set "OJ_COLD_SLOT_REASON=g2_export.bat exports and smokes a whole checkout, as the overnight export does; the exe then runs as a first-time player gets it"
set "OJ_SLOT_KIND=gpu"
set "OJ_SHARED_WORLD=0"
set "OJ_COLD_WORLD_REASON=a first-time player has no world bakes; the first battle must bake its own as the game does"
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
set "O=%OJ_OUT%\exe"
if not exist "%O%" mkdir "%O%"
rem Board 14:32Z Dec 8: EXE3055R6 hit g2_export's 1800 s ceiling at 91 % of a cold import. Import the cold checkout first as its own
rem step (CPU only, 5400 s ceiling, its own log), so g2_export's import finds it warm and keeps its 1800 s cap.
rem Issue 3398: seed the cold checkout from slots\shared_godot (read-only hard links) so per-job private .godot stays small.
set "PC_GPU_MODE=none"
set "TMO_SHARED_IMPORT=1"
set "JW_STEP=cold import before export" & set "JW_EXPECT=%OJ_REPO%\godot\.godot\global_script_class_cache.cfg" & call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\cold_import_log.txt" 2>&1
set "EX_IMP_RC=%ERRORLEVEL%"
set "TMO_SHARED_IMPORT="
if not "%EX_IMP_RC%"=="0" (call "%JW%" fail "cold import, see exe\cold_import_log.txt" & exit /b 1)
rem Board 14:44Z Dec 8 (#208): R5B exported 36 damage and wreck scenes whose textures were missing from gen. Rebuild the whole
rem ships cache on this checkout first, as publish_ship.bat step 5 does, so the export packs only scenes whose textures exist.
set "JW_STEP=ships cache before export" & set "JW_EXPECT=%O%\ships_only_log.txt" & call "%JW%" run 2400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://render/build_assets.gd -- --ships-only > "%O%\ships_only_log.txt" 2>&1
if errorlevel 1 (call "%JW%" fail "ships cache, see exe\ships_only_log.txt" & exit /b 1)
findstr /c:"[assets] ships refreshed:" "%O%\ships_only_log.txt" >nul || (call "%JW%" fail "ships cache printed no refreshed line, see exe\ships_only_log.txt" & exit /b 1)
rem Board #213 Dec 8 (Artoo): prove the prune, not only the refreshed line: the 36 R5B scenes are gone or complete and no gen
rem resource has a missing dependency. The check script is copied in, run headless and removed.
copy /y "%OJ_REPO%\tools\pc\jobs\exe3055_gen_check.gd" "%OJ_REPO%\godot\zz_exe3055_gen_check.gd" >nul
set "JW_STEP=gen dependency check after ships cache" & set "JW_EXPECT=%O%\gen_check_log.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://zz_exe3055_gen_check.gd > "%O%\gen_check_log.txt" 2>&1
set "GC_RC=%ERRORLEVEL%"
del /q "%OJ_REPO%\godot\zz_exe3055_gen_check.gd" "%OJ_REPO%\godot\zz_exe3055_gen_check.gd.uid" 2>nul
if not "%GC_RC%"=="0" (call "%JW%" fail "gen dependency check, see exe\gen_check_log.txt" & exit /b 1)
findstr /b /c:"[gencheck] OK" "%O%\gen_check_log.txt" >nul || (call "%JW%" fail "gen dependency check printed no OK line, see exe\gen_check_log.txt" & exit /b 1)
set "PC_GPU_MODE="
set "X=%VT%\build\export-3055-%PIN_NEW:~0,8%"
set "G2_EXPORT_TO=%X%"
rem Artoo on PR 3079: this export writes its own log, never the shared shots\g2_export_log.txt another export may truncate.
set "G2_LOG=%O%\g2_export_log.txt"
pushd "%VT%\build"
call "%OJ_REPO%\tools\pc\jobs\g2_export.bat" "%OJ_REPO%\godot" > "%O%\export_call.txt" 2>&1
set "EX_RC=%ERRORLEVEL%"
popd
set "G2_EXPORT_TO="
set "G2_LOG="
if not "%EX_RC%"=="0" (call "%JW%" fail "g2_export, see exe\g2_export_log.txt" & exit /b 1)
if not exist "%X%\Voidsworn.exe" (call "%JW%" fail "no Voidsworn.exe in the test export folder" & exit /b 1)
set "VS_LOAD_CLOCK_QUICK_SEED=1001"
set "PC_GPU_MODE=solo"
set "VS_LOAD_CLOCK=%O%\exe.jsonl"
set "VS_LOAD_CLOCK_DRIVE=quick:2"
set "JW_STEP=exe launch" & set "JW_OPTIONAL=1" & set "JW_EXPECT=%O%\exe.jsonl" & call "%JW%" run 1200 "%X%\Voidsworn.exe" > "%O%\exe_console.txt" 2>&1
set "PC_GPU_MODE="
set "VS_LOAD_CLOCK="
set "VS_LOAD_CLOCK_DRIVE="
set "JW_STEP=exe report" & set "JW_EXPECT=%O%\exe.md" & call "%JW%" run 120 "%JW_NODE%" "%OJ_REPO%\tools\pc\jobs\stage_soak_report.js" "%O%" exe 2 > "%O%\exe_report_console.txt" 2>&1
exit /b 0
