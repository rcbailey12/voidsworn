@echo off
rem Issue 1174: the one shared ship build job. Every helper's ship run is a three-line wrapper that sets the inputs and calls
rem this file (docs/ship_pipeline/ship_job/README.md). Built from issue 1157's S10_RUN_1157.bat, the best guarded job of Nov 19.
rem
rem Inputs (environment, set by the wrapper):
rem   SHIP        the recipe ship id, the file name in tools\recipe\ships without .json (voidsworn_S10)
rem   CODE        the game folder the install writes (V16_37)
rem   BRANCH      the branch to build (opus/issue-1157)
rem   JOB_DIR     this job's own folder under Downloads\voidsworn_test (opus1157)
rem   STAGES      optional: the recipe stages, in order (default 1_concept_in to 7_export, all seven)
rem   SETS        optional: the a4_shots sets (default battle,close)
rem   FACS        optional: the a4_shots faction (default the part of SHIP before its first underscore)
rem   PAINT_BASE  optional: a branch merged in after the checkout; the pictures are then a labelled PREVIEW of that stack
rem   PIN         optional: a 40-char commit sha on BRANCH (head or ancestor); checks out and builds that exact sha
rem   PC_GPU_WAIT_SECONDS  optional: how long each GPU step waits for its claim (default 3600, the most gpu_slots.js
rem               allows; the old 300 s default failed 1155, 1157 and 1158 on Nov 19 when several helpers queued at once)
rem   SHIP_LOCK_WAIT_SECONDS  optional: wait for this recipe folder before leasing a slot (default and maximum 3600)
rem
rem What it does, in order. Any failure skips the remaining build steps (step 7 still collects logs and other deliverables),
rem and the last two lines of out\result.txt are "done PASS" or "done FAILED: <step>" and then "all done".
rem   1. locks JOB_DIR, then runs from its own copy there (cmd reads a .bat as it goes)
rem   2. leases an existing warm GPU slot at the exact branch pin. PAINT_BASE previews apply without making a local commit.
rem   3. the headless import, then each stage logged with its exit code (stage 7 installs into the clone's own godot folder,
rem      never into Ryan's game)
rem   4. the installed glb must be this run's (written after the run started), else the install counts as failed
rem   5. the GPU readback, the authored interiors check and the death seam check on the installed glb; all three must pass
rem   6. battle and close shots, then two full-size build heroes, only when everything above passed
rem   7. reports, shots and export\CODE this run wrote copied into out\recipe, only when a recipe stage ran in this run
rem      (1516: a failed mirror fetch once collected an earlier build's files and looked like a build of the new pin);
rem      older reports go to out\recipe_from_earlier_runs, older pictures and exports stay behind, all listed
rem   8. after a PASS, keeps the warm import cache unless disk space is below the floor. Publish reads the checked install
rem      saved in out\installed, and can take its own slot at the reviewed pin later. Verify the saved install before
rem      releasing the lease so reset can discard only writes whose hashes still match the ledger.
rem The earlier out folder becomes out_before_<time>. Backups older than the newest two are listed for the janitor.
if "%~1"=="lock-job" goto lock_job
if "%~1"=="run-job" goto run_job
setlocal EnableExtensions DisableDelayedExpansion
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set MISSING=
if not defined SHIP set MISSING=SHIP
if not defined CODE set MISSING=%MISSING% CODE
if not defined BRANCH set MISSING=%MISSING% BRANCH
if not defined JOB_DIR set MISSING=%MISSING% JOB_DIR
if defined MISSING (
  echo ship_job.bat: set %MISSING% first. See docs\ship_pipeline\ship_job\README.md for the three-line wrapper.
  exit /b 2
)
for %%J in ("%V%\%JOB_DIR%") do set "J=%%~fJ"
rem Resolve the helper bundle before copying this bat. Every child inherits it, including watchdog calls inside the slot.
if defined PC_PREPARED_TOOLS_VERSION set "SHIP_PC_TOOLS=%V%\tools_live\%PC_PREPARED_TOOLS_VERSION%\pc"
if not defined SHIP_PC_TOOLS if exist "%V%\tools_live\current.txt" set /p PC_PREPARED_TOOLS_VERSION=<"%V%\tools_live\current.txt"
if not defined SHIP_PC_TOOLS if defined PC_PREPARED_TOOLS_VERSION set "SHIP_PC_TOOLS=%V%\tools_live\%PC_PREPARED_TOOLS_VERSION%\pc"
if not defined SHIP_PC_TOOLS if not exist "%V%\tools_live\" if exist "%~dp0opus_job_head.ps1" set "SHIP_PC_TOOLS=%~dp0.."
set "SHIP_TOOLS="
if defined SHIP_PC_TOOLS for %%T in ("%SHIP_PC_TOOLS%") do set "SHIP_PC_TOOLS=%%~fT"
if defined SHIP_PC_TOOLS for %%T in ("%SHIP_PC_TOOLS%\..") do set "SHIP_TOOLS=%%~fT"
if defined SHIP_TOOLS if not defined PC_PREPARED_TOOLS_VERSION for %%T in ("%SHIP_TOOLS%") do if /i "%%~dpT"=="%V%\tools_live\" set "PC_PREPARED_TOOLS_VERSION=%%~nxT"
rem A dedicated cmd owns both locks, even when the wrapper runs from an interactive cmd.
cmd /d /c ""%~f0" lock-job"
rem Nov 19 chain 1119B: a wrapper's inputs, STAGES above all, stayed set in the calling chain and the next ship ran
rem with them; 1157 and 1183 started at stage 4 with no stage 1 to 3 outputs. The launcher clears them in the caller on exit.
if errorlevel 1 (
  endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "STAGES=" & set "SETS=" & set "FACS=" & set "PAINT_BASE=" & set "PC_GPU_ISSUE=" & set "PIN=" & exit /b 1
)
endlocal & set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "STAGES=" & set "SETS=" & set "FACS=" & set "PAINT_BASE=" & set "PC_GPU_ISSUE=" & set "PIN=" & exit /b 0

:lock_job
setlocal EnableExtensions DisableDelayedExpansion
set "JOB_LOCK_TOOL="
if defined SHIP_PC_TOOLS set "JOB_LOCK_TOOL=%SHIP_PC_TOOLS%\ship_recipe_lock.js"
if not exist "%JOB_LOCK_TOOL%" (
  echo Ship job folder lock: no lock helper; refresh tools_live
  exit /b 1
)
set "JOB_LOCK_NODE=node.exe"
if exist "%V%\node\node.exe" set "JOB_LOCK_NODE=%V%\node\node.exe"
set "JOB_SOURCE=%~f0"
"%JOB_LOCK_NODE%" "%JOB_LOCK_TOOL%" acquire-job
if errorlevel 1 exit /b 1
call :copy_job
set "JOB_RUN_EL=%ERRORLEVEL%"
"%JOB_LOCK_NODE%" "%JOB_LOCK_TOOL%" release-job
exit /b %JOB_RUN_EL%

:copy_job
if /i "%JOB_SOURCE%"=="%J%\ship_job_running.bat" goto run_copy
copy /y "%JOB_SOURCE%" "%J%\ship_job_running.bat" > nul || exit /b 1
:run_copy
call "%J%\ship_job_running.bat" run-job
exit /b %ERRORLEVEL%

:run_job
setlocal EnableExtensions DisableDelayedExpansion
if not defined STAGES set "STAGES=1_concept_in 2_shape_ref 3_trace_hull 4_parts_kit 5_paint_bake 6_lod 7_export"
if not defined SETS set "SETS=battle,close"
if not defined FACS for /f "delims=_" %%F in ("%SHIP%") do set "FACS=%%F"
if not defined PC_GPU_WAIT_SECONDS set PC_GPU_WAIT_SECONDS=3600
if not defined PC_GPU_ISSUE set "PC_GPU_ISSUE=%JOB_DIR%"
rem The shared watchdog uses the cold budget unless this slot has a completed import for these inputs.
set "SHIP_IMPORT_CAP=600"
set "SHIP_CHECK_CAP=600"
set "SHIP_SHOTS_CAP=600"
set "C="
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "TMO_COPY="
set "PAINT_STAGED="
set "STAGE7_WRITES="
set "O=%J%\out"
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss_fffffff')"`) do set "STAMP=%%T"
if exist "%O%" (
  if not defined STAMP exit /b 1
  ren "%O%" "out_before_%STAMP%" || exit /b 1
)
mkdir "%O%" || exit /b 1
set "RES=%O%\result.txt"
set "SHIP_SLOT=%J%\out_slot_%STAMP%"
set FAILED=
set STAGES_RAN=
rem The installed copy runs on its own. Keep its inherited tool scratch under a named, owned TEMP directory.
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $id=[guid]::NewGuid().ToString('N'); $dir=Join-Path $env:TEMP ('voidsworn-run-' + $id); $null=[IO.Directory]::CreateDirectory($dir); [IO.File]::WriteAllText((Join-Path $dir '.voidsworn-run-owner'),$id); $dir" > "%O%\scratch_path.txt" 2>> "%RES%"
if errorlevel 1 set "FAILED=private TEMP setup"
if defined FAILED goto collect
set "BASE_TEMP=%TEMP%"
set /p TEMP=<"%O%\scratch_path.txt"
set "TMP=%TEMP%"
set "TMPDIR=%TEMP%"
rem (1535) Python tools make their temporary folders with inherited ACLs (tools\pc\pysite\sitecustomize.py), so the
rem scratch cleanup can remove them; mkdtemp on Python 3.12.4+ for Windows made private folders it could not delete.
set "BASE_PYTHONPATH=%PYTHONPATH%"
set "PYSITE="
if defined SHIP_PC_TOOLS if exist "%SHIP_PC_TOOLS%\pysite\sitecustomize.py" set "PYSITE=%SHIP_PC_TOOLS%\pysite"
if defined PYSITE if defined PYTHONPATH set "PYTHONPATH=%PYSITE%;%PYTHONPATH%"
if defined PYSITE if not defined PYTHONPATH set "PYTHONPATH=%PYSITE%"
rem Keep the scratch marker open through the recipe run in the lock-owning cmd.
call :locked_tools 9>"%TEMP%\.voidsworn-run-active"
set "RUN_EL=%ERRORLEVEL%"
rem (1180) The scratch goes on PASS; on FAILED the newest one per job stays a day (tools_live scratch_done.ps1).
set "RUN_SCRATCH=%TEMP%"
set "TEMP=%BASE_TEMP%"
set "TMP=%BASE_TEMP%"
set "TMPDIR=%BASE_TEMP%"
set "PYTHONPATH=%BASE_PYTHONPATH%"
if defined SHIP_PC_TOOLS if exist "%SHIP_PC_TOOLS%\scratch_done.ps1" powershell -NoProfile -ExecutionPolicy Bypass -File "%SHIP_PC_TOOLS%\scratch_done.ps1" -Scratch "%RUN_SCRATCH%" -Code %RUN_EL% -BaseTemp "%BASE_TEMP%" -JobKey "ship_job %J%" >> "%RES%" 2>&1
exit /b %RUN_EL%

:locked_tools
setlocal EnableExtensions DisableDelayedExpansion
set "SHIP_LOCK_HELD="
call :run_tools
set "SHIP_RUN_EL=%ERRORLEVEL%"
if defined SHIP_LOCK_HELD "%SHIP_LOCK_NODE%" "%SHIP_LOCK_TOOL%" release
exit /b %SHIP_RUN_EL%

:run_tools
echo start %SHIP% %CODE% %BRANCH% %DATE% %TIME% > "%RES%"
echo inputs STAGES=%STAGES% SETS=%SETS% FACS=%FACS% PAINT_BASE=%PAINT_BASE% PC_GPU_WAIT_SECONDS=%PC_GPU_WAIT_SECONDS% >> "%RES%"
if exist "%J%\out_before_%STAMP%" echo the earlier run's out folder is now out_before_%STAMP% >> "%RES%"
set "GD=%V%\godot\Godot_v4.7.2-stable_win64_console.exe"
rem (1194) The installed main watchdog in tools_live, never the job clone's own copy. Once tools_live is installed, a
rem blank pointer or a version without a watchdog fails the job before any step (fail closed, Artoo on PR 1254).
set "TMO="
set "TMO_OK="
if defined SHIP_PC_TOOLS if exist "%SHIP_PC_TOOLS%\run_timeout.ps1" if exist "%SHIP_PC_TOOLS%\tmo.bat" set "TMO_OK=1"
if defined TMO_OK set "TMO=%SHIP_PC_TOOLS%\tmo.bat"
set "OJ_HEAD=%SHIP_PC_TOOLS%\jobs\opus_job_head.ps1"
set "SLOT_COMMON=%SHIP_PC_TOOLS%\runner_common.ps1"
set "RECIPE=%V%\recipe\%SHIP%"
if defined R209_PAINT_ROOT for %%R in ("%R209_PAINT_ROOT%") do set "R209_PAINT_ROOT=%%~fR"
if defined R209_PAINT_ROOT set "RECIPE=%R209_PAINT_ROOT%\%SHIP%"

rem Keep the newest two out_before folders out of the janitor list. Listing carries no permission to delete.
powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; Get-ChildItem -LiteralPath $env:J -Directory -Filter 'out_before_*' | Sort-Object Name -Descending | Select-Object -Skip 2 -ExpandProperty FullName" > "%O%\out_before_for_janitor.txt" 2>> "%RES%"
if errorlevel 1 set "FAILED=could not list old out folders for the janitor"
if defined SHIP_PC_TOOLS if not defined TMO_OK set "FAILED=selected ship tools name no usable watchdog"
if defined FAILED goto collect

rem 2. Lock the recipe before pinning or taking a warm slot.
rem A normal build needs its own checkout.
if defined CODEX_SLOT_ATTEMPT set "FAILED=already inside a Codex GPU slot; queue the full ship job separately"
if defined FAILED goto collect
if defined PIN if defined PAINT_BASE set "FAILED=PIN cannot be combined with PAINT_BASE; nothing was built"
if not defined STAMP set "FAILED=could not name the slot attempt"
if not exist "%OJ_HEAD%" set "FAILED=no warm slot helper; refresh tools_live"
if defined FAILED goto collect
set "SHIP_LOCK_TOOL=%SHIP_PC_TOOLS%\ship_recipe_lock.js"
set "SHIP_LOCK_NODE=node.exe"
if exist "%V%\node\node.exe" set "SHIP_LOCK_NODE=%V%\node\node.exe"
if not exist "%SHIP_LOCK_TOOL%" set "FAILED=no ship recipe lock helper; refresh tools_live"
if defined FAILED goto collect
"%SHIP_LOCK_NODE%" "%SHIP_LOCK_TOOL%" acquire
if errorlevel 1 set "FAILED=ship recipe lock (see the Ship recipe lock line above)"
if defined FAILED goto collect
set "SHIP_LOCK_HELD=1"
rem Do not mistake the previous holder's outputs for our own.
set "START_TICKS="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "[DateTime]::UtcNow.Ticks"`) do set "START_TICKS=%%T"
if not defined START_TICKS set "FAILED=could not record the recipe start time"
if defined FAILED goto collect
powershell -NoProfile -ExecutionPolicy Bypass -File "%SLOT_COMMON%" ship-slot-pins "%O%" "%BRANCH%" "%PAINT_BASE%" "%PIN%" >> "%RES%" 2>&1
set "PINS_EL=%ERRORLEVEL%"
if "%PINS_EL%"=="15" if exist "%O%\ship_pin_error.txt" set /p FAILED=<"%O%\ship_pin_error.txt"
if not "%PINS_EL%"=="0" if not defined FAILED set "FAILED=mirror fetch: could not pin %BRANCH% and paint base"
if defined FAILED goto collect
set "PIN_HEAD="
set /p PIN_HEAD=<"%O%\ship_pin.txt"
if not defined PIN_HEAD set "FAILED=missing branch pin receipt"
if defined PIN if /i not "%PIN_HEAD%"=="%PIN%" set "FAILED=pin: %BRANCH% is %PIN_HEAD%, not %PIN%; nothing was built"
if defined FAILED goto collect
if defined PIN echo pin %PIN% matches the checkout >> "%RES%"
mkdir "%SHIP_SLOT%" || set "FAILED=could not make the slot attempt folder"
if defined FAILED goto collect
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slot "%SHIP_SLOT%" ship "%PIN_HEAD%" >> "%RES%" 2>&1
if errorlevel 1 set "FAILED=GPU slot checkout"
if defined FAILED goto collect
set /p C=<"%SHIP_SLOT%\slot_repo.txt"
if not defined C set "FAILED=GPU slot checkout wrote no repo receipt"
if defined FAILED goto collect
copy /y "%SHIP_SLOT%\slots.txt" "%O%\slot_checkout.txt" > nul || set "FAILED=could not copy the slot checkout receipt"
if defined FAILED goto collect
if not defined TMO set "TMO=%C%\tools\pc\tmo.bat"
echo watchdog %TMO% >> "%RES%"
if not defined PAINT_BASE goto based
set "PAINT_PIN="
set /p PAINT_PIN=<"%O%\paint_pin.txt"
if not defined PAINT_PIN set "FAILED=missing paint pin receipt"
if defined FAILED goto collect
rem Stay at a mirror commit so the next reset can reuse this slot. Preserve the preview diff before releasing.
git -C "%C%" -c "user.name=%JOB_DIR%" -c "user.email=%JOB_DIR%@localhost" merge -q --no-commit --no-ff --no-overwrite-ignore "%PAINT_PIN%" >> "%RES%" 2>&1
if errorlevel 1 set "FAILED=merge PAINT_BASE %PAINT_BASE%"
if defined FAILED git -C "%C%" merge --abort >> "%RES%" 2>&1
if defined FAILED goto collect
if exist "%C%\.git\MERGE_HEAD" set "PAINT_STAGED=1"
echo preview paint base %PAINT_BASE% %PAINT_PIN% >> "%RES%"
:based
git -C "%C%" log -1 --format=commit=%%H >> "%RES%" 2>&1
if not defined TMO_OK goto import
rem An older pin can contain an older watchdog. Restore its exact file before releasing this shared slot.
copy /y "%C%\tools\pc\tmo.bat" "%TEMP%\slot-tmo-original.bat" > nul || set "FAILED=could not back up the slot watchdog"
if defined FAILED goto collect
copy /y "%TMO%" "%C%\tools\pc\tmo.bat" > nul || set "FAILED=could not route the slot's tmo.bat to tools_live"
if defined FAILED goto collect
set "TMO_COPY=1"
git -C "%C%" hash-object -- tools/pc/tmo.bat > "%O%\tmo_handoff.txt" 2>> "%RES%"
if errorlevel 1 set "FAILED=could not record the slot watchdog hash"
if defined FAILED goto collect

:import
rem 3. import, then the stages with their own local environment in the lock-owning cmd
cd /d "%C%" || set "FAILED=could not enter the slot repo"
if defined FAILED goto collect
echo import start %TIME% >> "%RES%"
set "TMO_STEP_OUT=%C%\godot\.godot"
set "TMO_STEP=ship import"
set "JW_ST=%RES%"
set "TMO_SLOT_ATTEMPT=%SHIP_SLOT%"
call "%TMO%" %SHIP_IMPORT_CAP% "%GD%" --headless --path "%C%\godot" --import > "%O%\log_import.txt" 2>&1
set EL=%ERRORLEVEL%
set "TMO_SLOT_ATTEMPT="
echo import exit %EL% at %TIME% >> "%RES%"
if not "%EL%"=="0" set "FAILED=import"
if defined FAILED goto collect
set "STAGES_RAN=1"
call :ship
set EL=%ERRORLEVEL%
echo stages exit %EL% >> "%RES%"
if not "%EL%"=="0" set "FAILED=a stage (see the SKIPPED line above)"
if defined FAILED goto collect
echo %STAGES% | findstr /c:"7_export" > nul
if errorlevel 1 (
  echo checks and shots SKIPPED: STAGES has no 7_export, so nothing was installed >> "%RES%"
  goto collect
)

rem 4. the installed glb must be this run's
set "GLB=%C%\godot\assets\ships\%CODE%\%CODE%.glb"
powershell -NoProfile -Command "$f = Get-Item -LiteralPath $env:GLB -ErrorAction SilentlyContinue; if (-not $f -or $f.LastWriteTimeUtc.Ticks -lt [long]$env:START_TICKS) { exit 1 }"
if errorlevel 1 set "FAILED=install (%CODE%.glb missing or older than this run)"
if defined FAILED goto collect
echo install fresh: %GLB% >> "%RES%"

rem 5. the three checks on the installed glb; every one must pass
set CHECKFAIL=
set "TMO_STEP_OUT=%O%"
set "TMO_STEP=ship GPU readback"
call "%TMO%" %SHIP_CHECK_CAP% "%GD%" --path "%C%\godot" --script res://render/test/installed_ship_check.gd -- %CODE% > "%O%\log_readback_gpu.txt" 2>&1
set EL=%ERRORLEVEL%
echo gpu readback exit %EL% >> "%RES%"
if not "%EL%"=="0" set "CHECKFAIL=%CHECKFAIL% readback"
set "TMO_STEP=ship authored interiors"
call "%TMO%" %SHIP_CHECK_CAP% "%GD%" --headless --path "%C%\godot" --script res://fx/test/authored_interiors_check.gd -- "%GLB%" > "%O%\log_interiors.txt" 2>&1
set EL=%ERRORLEVEL%
echo authored interiors exit %EL% >> "%RES%"
if not "%EL%"=="0" set "CHECKFAIL=%CHECKFAIL% interiors"
set "TMO_STEP=ship death seam"
call "%TMO%" %SHIP_CHECK_CAP% "%GD%" --headless --path "%C%\godot" --script res://fx/test/death_seam_check.gd -- "%GLB%" > "%O%\log_death_seam.txt" 2>&1
set EL=%ERRORLEVEL%
echo death seam exit %EL% >> "%RES%"
if not "%EL%"=="0" set "CHECKFAIL=%CHECKFAIL% death_seam"
if defined CHECKFAIL set "FAILED=checks:%CHECKFAIL%"
set "TMO_STEP=ship shots"
if defined FAILED goto collect
rem (1517) stamp the shots with the installed main picture_provenance.py, which lists the dirty files, so offer_sheet.py
rem can tell this job's own install (assets\ships, .import, .uid) from a source edit even when the pin predates the list
rem A pre-merge proof (OPUS1539_PROOF.bat) sets PICTURE_STAMP_TOOL to its branch copy first; otherwise tools_live's.
if not defined PICTURE_STAMP_TOOL if defined SHIP_TOOLS if exist "%SHIP_TOOLS%\picture_provenance.py" set "PICTURE_STAMP_TOOL=%SHIP_TOOLS%\picture_provenance.py"
if defined PICTURE_STAMP_TOOL echo shots stamped with %PICTURE_STAMP_TOOL% >> "%RES%"
rem (1539) record the install the shots are taken with, so offer_sheet.py can match each dirty file in their stamps:
rem the watchdog hand-off hash and the manifest before and after this job's install (only its own row may differ)
git -C "%C%" show HEAD:godot/assets/ships/manifest.json > "%O%\base_manifest.json" 2>> "%RES%"
copy /y "%C%\godot\assets\ships\manifest.json" "%O%\installed_manifest.json" > nul
if defined FAILED goto collect

rem 6. the shots, only now: everything above passed, so the installed glb is this run's and checked
call "%TMO%" %SHIP_SHOTS_CAP% "%GD%" --path "%C%\godot" --resolution 1920x1080 res://assets/ships/test/a4_shots.tscn -- --out "%O%\shots" --facs %FACS% --sets %SETS% --codes %CODE% > "%O%\log_shots.txt" 2>&1
set EL=%ERRORLEVEL%
echo shots exit %EL% >> "%RES%"
if not "%EL%"=="0" set "FAILED=shots"
set "TMO_STEP=ship build heroes"
if defined FAILED goto collect
call "%TMO%" %SHIP_SHOTS_CAP% "%GD%" --path "%C%\godot" --rendering-method forward_plus --fixed-fps 60 --resolution 1920x1080 res://bench/look_bench.tscn -- --part build --build-codes %CODE% --build-ships "%C%\godot\assets\ships" --out "%O%\shots" > "%O%\log_hero.txt" 2>&1
set EL=%ERRORLEVEL%
echo hero shots exit %EL% >> "%RES%"
if not "%EL%"=="0" set "FAILED=hero shots"
for %%V in (front rear) do for %%S in (.jpg .jpg.provenance.json) do if not exist "%O%\shots\hero\%CODE%_hero_%%V%%S" set "FAILED=missing hero shots"

rem 7. Copy the Board's deliverables.
:collect
rem (1516) no stage ran, so everything in recipe\%SHIP% is an earlier run's: copy none of it
if not defined STAGES_RAN goto collect_skipped
if not exist "%RECIPE%" (
  echo collect: no recipe\%SHIP% folder >> "%RES%"
  if not defined FAILED set "FAILED=collect (no recipe\%SHIP% folder)"
  goto finish
)
rem (1516, Artoo on PR 1520) Only files this run wrote go to out\recipe: reports, review pictures (png, jpg, jpeg, gif
rem under clay, r, close, surface, godot, shots, shots_*; jpg anywhere) and export\CODE without *.blend, b0.npz, sil\ and
rem godot\proj. An older report (a stage this run skipped or never reached) goes to out\recipe_from_earlier_runs for
rem diagnosis; an older picture or export is not copied. Every older file is listed in recipe_from_earlier_runs.txt.
rem The stage 5 source maps (<CELL>_hull/parts_normal/orm.png at the recipe top) come too: publish_ship's install check
rem reads them as stage 5 proof (issue 3018, PR 3419).
powershell -NoProfile -Command ^
  "$ErrorActionPreference = 'Stop'; $src = $env:RECIPE; $t = [long]$env:START_TICKS; $exp = 'export\' + $env:CODE.ToLower() + '\';" ^
  "$pics = @('clay', 'r', 'close', 'surface', 'godot', 'shots'); $old = @(); $copied = 0;" ^
  "function Walk($dir, $rel) { foreach ($i in @(Get-ChildItem -LiteralPath $dir -Force)) { $r = $i.Name; if ($rel) { $r = $rel + '\' + $i.Name };" ^
  "  if ($i.PSIsContainer) { if (($i.Attributes -band [IO.FileAttributes]::ReparsePoint) -or ($i.Name -eq 'sil')) { continue }; Walk $i.FullName $r } else { [pscustomobject]@{ Rel = $r; File = $i } } } }" ^
  "foreach ($e in @(Walk $src '')) { $low = $e.Rel.ToLower(); $ext = [IO.Path]::GetExtension($low); $top = $low.Split('\')[0]; $kind = $null;" ^
  "  if ($low.StartsWith('godot\proj\')) { continue };" ^
  "  if ($top -eq 'export') { if ($low.StartsWith($exp) -and -not $low.StartsWith($exp + 'godot\proj\') -and $ext -ne '.blend' -and $e.File.Name -ne 'b0.npz') { $kind = 'export' } }" ^
  "  elseif (@('.txt', '.json', '.md') -contains $ext) { $kind = 'report' }" ^
  "  elseif (-not $low.Contains('\') -and ($low -match '_(hull|parts)_(normal|orm)\.png$')) { $kind = 'stage 5 map' }" ^
  "  elseif (($ext -eq '.jpg') -or ((@('.png', '.jpeg', '.gif') -contains $ext) -and $low.Contains('\') -and (($pics -contains $top) -or ($top -like 'shots_*')))) { $kind = 'picture' };" ^
  "  if (-not $kind) { continue }; $dest = $null;" ^
  "  if ($e.File.LastWriteTimeUtc.Ticks -ge $t) { $dest = Join-Path (Join-Path $env:O 'recipe') $e.Rel; $copied++ }" ^
  "  else { $note = 'not copied'; if ($kind -eq 'report') { $dest = Join-Path (Join-Path $env:O 'recipe_from_earlier_runs') $e.Rel; $note = 'copied to recipe_from_earlier_runs' }; $old += ($kind + ' ' + $e.Rel + ' (' + $note + ')') };" ^
  "  if ($dest) { $null = New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest); Copy-Item -LiteralPath $e.File.FullName -Destination $dest } }" ^
  "[IO.File]::WriteAllLines((Join-Path $env:O 'recipe_from_earlier_runs.txt'), [string[]]$old);" ^
  "Write-Output ('collected ' + $copied + ' files this run wrote; ' + $old.Count + ' older files from earlier runs')" > "%O%\log_collect.txt" 2>&1
if errorlevel 1 if not defined FAILED set "FAILED=collect (see log_collect.txt)"
type "%O%\log_collect.txt" >> "%RES%"
for %%Z in ("%O%\recipe_from_earlier_runs.txt") do if %%~zZ GTR 0 echo collect: files from earlier runs are listed in recipe_from_earlier_runs.txt and kept out of out\recipe >> "%RES%"
echo %STAGES% | findstr /c:"7_export" > nul
if errorlevel 1 goto finish
if not exist "%O%\recipe\export\%CODE%\%CODE%.glb" if not defined FAILED set "FAILED=collect (out\recipe\export\%CODE%\%CODE%.glb missing)"
goto finish
:collect_skipped
echo collect SKIPPED: no recipe stage ran in this run, so nothing was copied from recipe\%SHIP% >> "%RES%"
if not defined FAILED set "FAILED=collect (no recipe stage ran)"

:finish
rem no parenthesised block here: FAILED can hold a ")" that would end the block early
if defined FAILED goto finish_failed
if exist "%O%\recipe\export\%CODE%\%CODE%.glb" (
  robocopy "%C%\godot\assets\ships\%CODE%" "%O%\installed\%CODE%" /E /XJ /R:1 /W:1 > "%O%\log_installed_copy.txt" 2>&1
  if errorlevel 8 set "FAILED=could not keep the checked install for publish"
)
if defined FAILED goto finish_failed
rem The checked install and manifest are now outside the checkout. Verify their bytes before sealing the writes.
if exist "%O%\recipe\export\%CODE%\%CODE%.glb" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slotwrite "%SHIP_SLOT%" saved stage7 "%O%" -Evidence "godot/assets/ships/%CODE%=installed/%CODE%;godot/assets/ships/manifest.json=installed_manifest.json" >> "%RES%" 2>&1
  if errorlevel 1 set "FAILED=could not verify the saved install for slot cleanup"
)
if defined FAILED goto finish_failed
powershell -NoProfile -ExecutionPolicy Bypass -File "%SLOT_COMMON%" ship-slot-cache "%SHIP_SLOT%" "%C%" >> "%RES%" 2>&1
if errorlevel 1 echo import cache kept: see the check above >> "%RES%"
call :slot_cleanup
if defined FAILED goto finish_failed
echo done PASS %DATE% %TIME% >> "%RES%"
echo all done >> "%RES%"
exit /b 0
:finish_failed
call :slot_cleanup
echo done FAILED: %FAILED% %DATE% %TIME% >> "%RES%"
echo all done >> "%RES%"
exit /b 1

:slot_cleanup
if defined TMO_COPY (
  set "TMO_COPY="
  fc /b "%C%\tools\pc\tmo.bat" "%TMO%" > nul
  if errorlevel 1 (
    if not defined FAILED set "FAILED=slot watchdog changed during the job; it was kept"
  ) else (
    copy /y "%TEMP%\slot-tmo-original.bat" "%C%\tools\pc\tmo.bat" > nul
    if errorlevel 1 if not defined FAILED set "FAILED=could not restore the slot watchdog"
  )
)
if defined PAINT_STAGED (
  set "PAINT_STAGED="
  git -C "%C%" diff --binary --cached --output="%O%\paint_preview.patch" HEAD >> "%RES%" 2>&1
  if errorlevel 1 (
    if not defined FAILED set "FAILED=could not save the paint preview patch"
  ) else (
    rem Clear our merge index, not the working files. The existing slot reset preserves any other work.
    git -C "%C%" reset -q --mixed HEAD >> "%RES%" 2>&1
    if errorlevel 1 if not defined FAILED set "FAILED=could not clear the paint preview index"
  )
)
if defined C cd /d "%J%"
if exist "%SHIP_SLOT%\slot.txt" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slotrelease "%SHIP_SLOT%" >> "%RES%" 2>&1
exit /b 0

:ship
rem The stages can change their environment without affecting collection and slot cleanup.
setlocal
set RECIPE_NOPAUSE=1
set "INSTALL_TO=%C%\godot"
set CAMJ=
set FAILED=
for %%S in (%STAGES%) do call :stage %%S
if defined FAILED (
  echo checks and shots SKIPPED: stage %FAILED% failed, so the installed glb is not this run's >> "%RES%"
  exit /b 1
)
exit /b 0

:stage
if defined FAILED (
  echo %1 SKIPPED: stage %FAILED% failed >> "%RES%"
  exit /b 0
)
if /i "%1"=="7_export" (
  rem Bound the transaction to the installer's output and rollback paths, before calling the pinned writer.
  set "STAGE7_WRITES=godot/assets/ships/%CODE%;godot/assets/ships/manifest.json;godot/gen/manifest.json;godot/gen/ships/%CODE%.scn;godot/gen/damage/%CODE%_damage.scn;godot/gen/wreck/%CODE%_wreck.scn;godot/.stage7.lock;godot/.stage7-replaced-*"
  call :begin_slot_install
  if errorlevel 1 (set "FAILED=stage 7 write ledger start" & exit /b 0)
)
echo %1 start %TIME% >> "%RES%"
call "%C%\tools\recipe\%1.bat" > "%O%\log_%1.txt" 2>&1
set EL=%ERRORLEVEL%
echo %1 exit %EL% at %TIME% >> "%RES%"
if not "%EL%"=="0" set FAILED=%1
if /i "%1"=="7_export" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slotwrite "%SHIP_SLOT%" end stage7 >> "%RES%" 2>&1
  if errorlevel 1 if not defined FAILED set "FAILED=stage 7 write ledger record"
)
exit /b 0

:begin_slot_install
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slotwrite "%SHIP_SLOT%" begin stage7 "%STAGE7_WRITES%" >> "%RES%" 2>&1
exit /b %ERRORLEVEL%
