@echo off
rem Issue 1311: publish one accepted ship build into the shared game build (build\godot), which every capture job and the
rem playtest exe read. A warm-slot ship job saved its checked install in out\installed and left the shared game alone.
rem Run it only after Ryan says yes to the ship's pictures (the Board queues it then; docs/playbooks/ships.md rule 15).
rem
rem   publish_ship.bat JOB_DIR CODE COMMIT GLB_SHA
rem     JOB_DIR  the ship job's folder under Downloads\voidsworn_test (opus1156)
rem     CODE     the hull code it built (V14_23)
rem     COMMIT   the full commit the job built, from its receipt's commit= line; it must match exactly
rem     GLB_SHA  the full sha256 of CODE.glb, from the job's export\CODE\CODE_export.json; it must match exactly
rem   publish_ship.bat RUNDIR CODE COMMIT GLB_SHA --codex-export
rem     RUNDIR   relative to voidsworn_test (for example board_b\issue-2483\exports\run10)
rem     COMMIT   the full merged commit on main, not the Codex branch tip
rem   publish_ship.bat "RUNDIR" "FACTION_OR_RECIPE_LIST" COMMIT --colab-run [--approval-ref URL] [--proof "FILE"]
rem     Use the extracted run's full path. Quote comma lists. Only after the Board records Ryan's OK.
rem
rem What it does, in order. Any failure stops it; result.txt ends "all done PASS" or "all done FAILED: <step>".
rem   1. publish_ship.py receipt: refuses unless JOB_DIR\out\result.txt is a passed ship_job receipt for CODE at exactly
rem      COMMIT (its tail "all done", or "all done" then "pin ok COMMIT"), the collected export holds every listed file with
rem      its listed sha256, the glb is exactly GLB_SHA, and every file the job checked is byte for byte in that export
rem      In Codex mode it checks main in the PC mirror and RUNDIR\CODE's own export manifest instead.
rem   2. copies that export into its own publish folder, so the job's evidence is never touched
rem   3. publish_ship.py backup: never deletes; copies the old ship folder and its cache scenes to
rem      build\godot\_replaced\CODE_<stamp>\ (a .gdignore keeps Godot out), records CODE's own manifest rows, and writes
rem      UNDO_CODE.bat there
rem   4. manifest_merge.py --install from the build pin (the tools that built it): the export checks, the install with
rem      its own rollback, the ship's cache rebuilt and the installed readback; then publish_ship.py seal (below), so the
rem      undo works from here on. If the install fails, publish_ship.py restore puts back every kept file (the damage and wreck
rem      scenes too, which manifest_merge's rollback leaves rewritten) and the result names anything that still differs
rem   5. render/build_assets.gd --ships-only over build\godot, under the install lock (publish_ship.py locked), then the
rem      installed readback again on the published copy
rem   6. publish_ship.py seal: records what is now live for CODE; the undo refuses once that changes (sealed again here
rem      after the cache rebuild)
rem   7. in-game shots of CODE from build\godot (battle and close), so the picture names the hull code
rem Every step runs through tools_live's tmo.bat, and publish_ship.py is tools_live's own copy (fail closed if either is
rem missing). Writes only build\godot (the ship, its cache, the two manifests, _replaced\) and voidsworn_test\publish\.
rem   8. release the publish slot. For an older clone job, try to remove JOB_DIR\repo on PASS under the existing relay proof.
setlocal EnableExtensions
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "JOB_DIR=%~1"
set "CODE=%~2"
set "COMMIT=%~3"
set "GLB_SHA=%~4"
set "COLAB="
set "PROOF_COPY="
if "%~4"=="--colab-run" (
  set "COLAB=%~2"
  if "%~1"=="" exit /b 2
  if "%~2"=="" exit /b 2
  if "%~3"=="" exit /b 2
  set "COLAB_APPROVAL="
  set "COLAB_PROOF="
  set "CODE=colab"
  set "JOB_DIR=Colab"
  set "COLAB_RUN=%~f1"
  goto colab_options
)
set "CODEX_EXPORT="
if "%~5"=="--codex-export" set "CODEX_EXPORT=1"
if not "%~5"=="" if not defined CODEX_EXPORT exit /b 2
if "%GLB_SHA%"=="" (
  echo usage: publish_ship.bat JOB_DIR CODE COMMIT GLB_SHA
  echo    or: publish_ship.bat RUNDIR CODE COMMIT GLB_SHA --codex-export
  echo    or: publish_ship.bat "RUNDIR" "SELECTION" COMMIT --colab-run
  exit /b 2
)
echo %CODE%| findstr /r /x "[A-Za-z0-9_][A-Za-z0-9_]*" > nul
if errorlevel 1 (
  echo publish_ship.bat: %CODE% is not a hull code
  exit /b 2
)
goto stamp

:colab_options
if [%5]==[] goto stamp
if "%~6"=="" exit /b 2
if "%~5"=="--proof-copy" (
  if defined PROOF_COPY exit /b 2
  set "PROOF_COPY=%~f6"
) else if "%~5"=="--approval-ref" (
  if defined COLAB_APPROVAL exit /b 2
  set COLAB_APPROVAL=--approval-ref "%~6"
) else if "%~5"=="--proof" (
  if defined COLAB_PROOF exit /b 2
  set COLAB_PROOF=--proof "%~6"
) else exit /b 2
shift /5
shift /5
goto colab_options

:stamp
set "STAMP="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss')"`) do set "STAMP=%%T"
if not defined STAMP exit /b 1
set "P=%V%\publish\%CODE%_%STAMP%"
if defined PROOF_COPY set "P=%TEMP%\colab_%STAMP%"
if exist "%P%" exit /b 1
mkdir "%P%" || exit /b 1
set "RES=%P%\result.txt"
echo start publish %JOB_DIR% %CODE% %COMMIT% %GLB_SHA% %DATE% %TIME% > "%RES%"
set "FAILED="
set "PUBLISH_SLOT="
rem Ryan's real game options are never touched (Fable, PR 1312; the 1078 pattern): his battle_opts.json and board_look.cfg
rem are hashed now and at the end, into result.txt, and every program this job starts (the Godot cache build under python
rem too) sees APPDATA and LOCALAPPDATA in the publish folder's throwaway profile. A change fails the job.
set "REALU=%APPDATA%\Godot\app_userdata\Voidsworn"
powershell -NoProfile -ExecutionPolicy Bypass -Command "foreach ($f in 'battle_opts.json','board_look.cfg') { $p = Join-Path $env:REALU $f; if (Test-Path -LiteralPath $p) { (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash + ' ' + $f } else { 'absent ' + $f } }" > "%P%\real_opts_before.txt" 2>&1 || set "FAILED=could not hash Ryan's real options before the publish; nothing was started"
if defined FAILED goto finish
mkdir "%P%\profile\Roaming" "%P%\profile\Local" || set "FAILED=could not make the throwaway profile; nothing was started"
if defined FAILED goto finish
set "APPDATA=%P%\profile\Roaming"
set "LOCALAPPDATA=%P%\profile\Local"
echo profile guard APPDATA=%APPDATA% >> "%RES%"
set "J=%V%\%JOB_DIR%"
set "GAME=%V%\build\godot"
if defined PROOF_COPY set "GAME=%PROOF_COPY%"
set "GD=%V%\godot\Godot_v4.7.2-stable_win64_console.exe"
set "BPY=%V%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "B=%GAME%\_replaced\%CODE%_%STAMP%"

rem the canonical watchdog and publish tool only
set "TLV="
if exist "%V%\tools_live\current.txt" set /p TLV=<"%V%\tools_live\current.txt"
if not defined TLV set "FAILED=tools_live\current.txt is missing or empty"
if defined FAILED goto finish
set "TMO=%V%\tools_live\%TLV%\pc\tmo.bat"
set "PUB=%V%\tools_live\%TLV%\recipe\publish_ship.py"
if not exist "%TMO%" set "FAILED=no watchdog at %TMO%"
if not exist "%PUB%" set "FAILED=no %PUB%: refresh tools_live from a main that has issue 1311"
if not exist "%GAME%\project.godot" set "FAILED=no game project at %GAME%"
if not exist "%GD%" set "FAILED=no Godot at %GD%"
if not exist "%BPY%" set "FAILED=no Blender python at %BPY%"
if defined FAILED goto finish
echo watchdog %TMO% >> "%RES%"
echo publish tool %PUB% >> "%RES%"
set RECIPE_NOPAUSE=1
set "TMO_STEP_OUT=%P%"
if defined COLAB goto colab_publish

rem 1. the receipt, the exact commit, the exact glb, what the job checked
set "TMO_STEP=publish receipt %CODE%"
set "EXPORT_SRC=%J%\out\recipe\export\%CODE%"
if defined CODEX_EXPORT goto receipt_codex
call "%TMO%" 600 "%BPY%" -B "%PUB%" receipt "%J%" %CODE% %COMMIT% %GLB_SHA% "%P%\receipt.json" > "%P%\log_receipt.txt" 2>&1
set EL=%ERRORLEVEL%
goto receipt_done
:receipt_codex
set "EXPORT_SRC=%J%\%CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" receipt --codex-export "%J%" %CODE% %COMMIT% %GLB_SHA% "%P%\receipt.json" "%V%\repo-mirror.git" > "%P%\log_receipt.txt" 2>&1
set EL=%ERRORLEVEL%
:receipt_done
type "%P%\log_receipt.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=refused: the receipt or export does not match (log_receipt.txt)"
if defined FAILED goto finish
set "SHIP="
for /f "usebackq tokens=1,* delims==" %%a in ("%P%\log_receipt.txt") do if "%%a"=="SHIP" set "SHIP=%%b"
if not defined SHIP set "FAILED=the receipt check named no ship"
if defined FAILED goto finish
set "SHIP_REPO=%J%\repo"
if defined CODEX_EXPORT call :publish_slot
if not defined CODEX_EXPORT if exist "%J%\out\slot_checkout.txt" call :publish_slot
if not exist "%SHIP_REPO%\tools\recipe\manifest_merge.py" if not defined FAILED set "FAILED=refused: no manifest_merge.py at the build pin"
if not exist "%SHIP_REPO%\tools\recipe\ships\%SHIP%.json" if not defined FAILED set "FAILED=refused: no ships\%SHIP%.json at the build pin"
if defined FAILED goto finish

rem 2. our own copy of the export
robocopy "%EXPORT_SRC%" "%P%\export\%CODE%" /E /XJ /R:1 /W:1 > "%P%\log_copy.txt" 2>&1
if errorlevel 8 set "FAILED=could not copy the export"
if defined FAILED goto finish
fc /b "%EXPORT_SRC%\%CODE%.glb" "%P%\export\%CODE%\%CODE%.glb" > nul || set "FAILED=the export copy differs"
if defined FAILED goto finish
rem 2b. the stage 5 proof the install checks read (issue 3018, Dec 8 Chorus publish): manifest_merge runs check_export with
rem src= this publish folder, so stage the bake log and the four stage 5 source maps here, from out\recipe only (ship_job
rem collects them there). Never the exporter's _gltf_source copies: those are stage 7 output and prove nothing about stage 5
rem (Artoo on PR 3419). A job without them fails the install check, as it should.
if not defined CODEX_EXPORT if exist "%J%\out\recipe\log_bake.txt" copy /y "%J%\out\recipe\log_bake.txt" "%P%\log_bake.txt" > nul
if not defined CODEX_EXPORT for %%R in (hull_normal hull_orm parts_normal parts_orm) do for %%F in ("%J%\out\recipe\*_%%R.png") do if not exist "%P%\%%~nxF" copy /y "%%~fF" "%P%\%%~nxF" > nul
if not defined CODEX_EXPORT goto backup_live
set "TMO_STEP=publish verify copy %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" verify-codex-copy "%P%\export\%CODE%" "%P%\receipt.json" > "%P%\log_copy_check.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_copy_check.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=the staged Codex export does not match its receipt (log_copy_check.txt)"
if defined FAILED goto finish

:backup_live
rem 3. the old files aside, and the undo
if not exist "%GAME%\_replaced" mkdir "%GAME%\_replaced"
if not exist "%GAME%\_replaced\.gdignore" type nul > "%GAME%\_replaced\.gdignore"
set "TMO_STEP=publish backup %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" backup "%GAME%" %CODE% "%B%" > "%P%\log_backup.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_backup.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=could not keep the old files (log_backup.txt); nothing was installed"
if defined FAILED goto finish
rem the undo carries its own copy of the tool (tools_live versions rotate out after a day)
mkdir "%B%\tool" || set "FAILED=could not make %B%\tool"
if defined FAILED goto finish
copy /y "%PUB%" "%B%\tool\publish_ship.py" > nul || set "FAILED=could not keep a copy of publish_ship.py"
if defined FAILED goto finish
copy /y "%V%\tools_live\%TLV%\recipe\manifest_merge.py" "%B%\tool\manifest_merge.py" > nul || set "FAILED=could not keep a copy of manifest_merge.py"
if defined FAILED goto finish
call :undo > "%B%\UNDO_%CODE%.bat"
findstr /x /c:"exit /b 1" "%B%\UNDO_%CODE%.bat" > nul || set "FAILED=could not write %B%\UNDO_%CODE%.bat; nothing was installed"
if defined FAILED goto finish
copy /y "%B%\UNDO_%CODE%.bat" "%P%\UNDO_%CODE%.bat" > nul
echo undo: %B%\UNDO_%CODE%.bat (after a failed install manifest_merge has already rolled back; the undo is for a live publish) >> "%RES%"

rem 4. the install, from the job's own tools
set "TMO_STEP=publish install %CODE%"
call "%TMO%" 3600 "%BPY%" -B "%SHIP_REPO%\tools\recipe\manifest_merge.py" --install "%P%\export\%CODE%" "%GAME%" %CODE% "%GD%" "%P%" "%SHIP_REPO%\tools\recipe\ships\%SHIP%.json" > "%P%\log_install.txt" 2>&1
set EL=%ERRORLEVEL%
echo install exit %EL% >> "%RES%"
findstr /c:"INSTALL READBACK PASS" "%P%\log_install.txt" >> "%RES%"
if not "%EL%"=="0" goto install_failed
set "TMO_STEP=publish seal %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" seal "%GAME%" %CODE% "%B%" > "%P%\log_seal_install.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_seal_install.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=seal after the install (log_seal_install.txt; the new ship is live, the old files are in %B%)"
if defined FAILED goto finish

rem 5. the whole ship cache, then the readback on the published copy
set "TMO_STEP=publish ships cache"
call "%TMO%" 2400 "%BPY%" -B "%PUB%" locked "%GAME%" "%GD%" --headless --path "%GAME%" --script res://render/build_assets.gd -- --ships-only > "%P%\log_ships_cache.txt" 2>&1
set EL=%ERRORLEVEL%
echo ships cache exit %EL% >> "%RES%"
if not "%EL%"=="0" set "FAILED=ships cache (log_ships_cache.txt)"
if defined FAILED goto finish
findstr /c:"[assets] ships refreshed:" "%P%\log_ships_cache.txt" >> "%RES%" || set "FAILED=ships cache printed no refreshed line"
if defined FAILED goto finish
set "TMO_STEP=publish readback %CODE%"
call "%TMO%" 600 "%GD%" --path "%GAME%" --script res://render/test/installed_ship_check.gd -- %CODE% > "%P%\log_readback.txt" 2>&1
set EL=%ERRORLEVEL%
echo readback exit %EL% >> "%RES%"
findstr /c:"INSTALL READBACK" "%P%\log_readback.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=readback on build\godot (log_readback.txt)"
if defined FAILED goto finish

rem 6. the seal again, after the cache: the undo refuses once CODE changes after this
set "TMO_STEP=publish seal %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" seal "%GAME%" %CODE% "%B%" > "%P%\log_seal.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_seal.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=seal (log_seal.txt)"
if defined FAILED goto finish

rem 6b. the manifest row now live for CODE, for the Board to commit with the publish
set "TMO_STEP=publish manifest patch %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" manifest-patch "%GAME%" %CODE% "%P%\manifest_patch_%CODE%.json" > "%P%\log_manifest_patch.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_manifest_patch.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=manifest patch (log_manifest_patch.txt)"
if defined FAILED goto finish
echo manifest patch: %P%\manifest_patch_%CODE%.json >> "%RES%"

rem 7. the in-game picture, from the published copy
set "FACS="
for /f "delims=_" %%F in ("%SHIP%") do set "FACS=%%F"
rem build\godot has no tools folder beside it, so the stamp tool is tools_live's own copy, run by the Blender python
set "PICTURE_STAMP_TOOL=%V%\tools_live\%TLV%\picture_provenance.py"
set "PICTURE_PYTHON=%BPY%"
rem build\ is not a git checkout; stamp the picture with the ship's exact build pin.
set "PICTURE_SOURCE_REPO=%SHIP_REPO%"
if not exist "%PICTURE_STAMP_TOOL%" set "FAILED=no %PICTURE_STAMP_TOOL% (the ship is published, read back and sealed; only the picture could not run)"
if defined FAILED goto finish
set "TMO_STEP=publish shots %CODE%"
call "%TMO%" 600 "%GD%" --path "%GAME%" --resolution 1920x1080 res://assets/ships/test/a4_shots.tscn -- --out "%P%\shots" --facs %FACS% --sets battle,close --codes %CODE% > "%P%\log_shots.txt" 2>&1
set EL=%ERRORLEVEL%
echo shots exit %EL% >> "%RES%"
if not "%EL%"=="0" set "FAILED=shots (the ship is published, read back and sealed; only the picture failed)"

goto finish

rem a failed install: manifest_merge rolled back the ship, its scene and both manifests, but the cache refresh may have
rem rewritten the damage and wreck scenes in place (Fable, PR 1312); restore puts every kept file back and says what it did
:install_failed
set "TMO_STEP=publish restore %CODE%"
call "%TMO%" 600 "%BPY%" -B "%PUB%" restore "%GAME%" %CODE% "%B%" > "%P%\log_restore.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_restore.txt" >> "%RES%"
if "%EL%"=="0" set "FAILED=install (log_install.txt); %CODE% is back exactly as before the publish (log_restore.txt)"
if not "%EL%"=="0" set "FAILED=install (log_install.txt) AND the restore (log_restore.txt names what still differs; the kept files are in %B%)"
goto finish

:colab_publish
set "COLAB_PC=%V%\tools_live\%TLV%\pc"
if defined PROOF_COPY set "COLAB_PC=%~dp0.."
rem Use the same embedded library and undo writer as the review bench and single-ship publisher.
powershell -NoProfile -ExecutionPolicy Bypass -Command ". (Join-Path $env:COLAB_PC 'jobs\colab_review_bench.ps1'); [IO.File]::WriteAllText((Join-Path $env:P 'review.py'), $reviewPython)" || set "FAILED=loading the Colab review bench"
if defined FAILED goto finish
set "CODE=__COLAB_CODE__"
set "B=%GAME%\_replaced\%CODE%_%STAMP%"
call :undo > "%P%\undo_template.bat"
set "CODE=colab"
set "TMO_STEP=publish Colab selection"
call "%TMO%" 21600 "%USERPROFILE%\AppData\Local\Programs\Python\Python312\python.exe" -I -B -u "%COLAB_PC%\publish_colab.py" "%COLAB_RUN%" "%COLAB%" "%COMMIT%" "%GAME%" "%P%" "%STAMP%" "%V%\repo-mirror.git" "%GD%" "%TMO%" %COLAB_APPROVAL% %COLAB_PROOF% > "%P%\log_colab.txt" 2>&1
set EL=%ERRORLEVEL%
type "%P%\log_colab.txt" >> "%RES%"
if not "%EL%"=="0" set "FAILED=Colab publish (log_colab.txt)"
goto finish

:finish
rem Ryan's real options again, compared with the start (REALU was read before APPDATA was redirected)
if not exist "%P%\real_opts_before.txt" goto ending
powershell -NoProfile -ExecutionPolicy Bypass -Command "foreach ($f in 'battle_opts.json','board_look.cfg') { $p = Join-Path $env:REALU $f; if (Test-Path -LiteralPath $p) { (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash + ' ' + $f } else { 'absent ' + $f } }" > "%P%\real_opts_after.txt" 2>&1
echo Ryan's real options before: >> "%RES%"
type "%P%\real_opts_before.txt" >> "%RES%"
echo Ryan's real options after: >> "%RES%"
type "%P%\real_opts_after.txt" >> "%RES%"
fc /b "%P%\real_opts_before.txt" "%P%\real_opts_after.txt" > nul && echo Ryan's real options unchanged ^(battle_opts.json, board_look.cfg^) >> "%RES%"
set "OPTSBAD="
fc /b "%P%\real_opts_before.txt" "%P%\real_opts_after.txt" > nul || set "OPTSBAD=Ryan's real options changed during the publish (or could not be hashed), see real_opts_before.txt and real_opts_after.txt"
if defined OPTSBAD if defined FAILED set "FAILED=%FAILED%; %OPTSBAD%"
if defined OPTSBAD if not defined FAILED set "FAILED=%OPTSBAD%"
:ending
rem Issue 3056: whatever the outcome, compare build\godot's ship manifest with main's and relay a patch per drifting row
rem (manifest_drift.bat; a report that never fails the publish)
if not defined PROOF_COPY if defined TLV if exist "%V%\tools_live\%TLV%\pc\manifest_drift.bat" call "%V%\tools_live\%TLV%\pc\manifest_drift.bat" publish-%CODE% >> "%RES%" 2>&1
if defined PUBLISH_SLOT if exist "%P%\slot.txt" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slotrelease "%P%" >> "%RES%" 2>&1
if defined FAILED goto failed
if defined COLAB goto published
if defined PUBLISH_SLOT goto published
rem (1497) The ship is live, sealed and pictured, so the job's own clone (14 to 16 GB) has done its work: tools_live's head
rem removes JOB_DIR\repo only when HEAD is COMMIT, every file in JOB_DIR\out is relayed, every local commit is in the
rem shared mirror, nothing is staged or stashed, and its files are rebuildable
rem or saved first into JOB_DIR\out\checkout_leftovers_repo. The job's out folder, this publish folder and the undo stay.
rem A refusal is logged and never fails the publish. A later publish from the same job folder needs a new ship_job run.
set "OJH=%V%\tools_live\%TLV%\pc\jobs\opus_job_head.ps1"
if exist "%OJH%" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJH%" droprepo "%J%" %COMMIT% %CODE% >> "%RES%" 2>&1
if not exist "%OJH%" echo ship clone kept: no opus_job_head.ps1 in tools_live >> "%RES%"
:published
echo published %CODE% from %JOB_DIR% at %COMMIT% into %GAME% >> "%RES%"
echo all done PASS %DATE% %TIME% >> "%RES%"
exit /b 0
:failed
echo all done FAILED: %FAILED% %DATE% %TIME% >> "%RES%"
exit /b 1

:publish_slot
set "PUBLISH_SLOT=1"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_HEAD=%V%\tools_live\%TLV%\pc\jobs\opus_job_head.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_HEAD%" slot "%P%" publish "%COMMIT%" >> "%RES%" 2>&1
if errorlevel 1 (set "FAILED=could not lease a GPU slot at the reviewed build pin" & exit /b 1)
set "SHIP_REPO="
set /p SHIP_REPO=<"%P%\slot_repo.txt"
if not defined SHIP_REPO (set "FAILED=the publish slot wrote no repo receipt" & exit /b 1)
exit /b 0

:undo
rem writes UNDO_CODE.bat. publish_ship.py undo, under the install lock, refuses if CODE changed since the seal, then moves
rem the published files aside, puts the kept ones back and restores only CODE's manifest rows; then the cache rebuild. It
rem prints "undo of CODE PASS" only when every step passed, and "undo of CODE FAILED: <step>" otherwise. Nothing is deleted.
echo @echo off
echo rem Issue 1311: put %CODE% in build\godot back as it was before the publish of %STAMP% from %JOB_DIR%. Deletes nothing.
echo setlocal EnableExtensions
echo if not exist "%B%\undo_profile\Roaming" mkdir "%B%\undo_profile\Roaming" "%B%\undo_profile\Local"
echo set "APPDATA=%B%\undo_profile\Roaming"
echo set "LOCALAPPDATA=%B%\undo_profile\Local"
echo set "U=%B%\undo_%%RANDOM%%.txt"
echo set "TLV="
echo if exist "%V%\tools_live\current.txt" set /p TLV=^<"%V%\tools_live\current.txt"
echo set "TMO=%V%\tools_live\%%TLV%%\pc\tmo.bat"
echo if not exist "%%TMO%%" echo no watchdog at %%TMO%% ^> "%%U%%"
echo if not exist "%%TMO%%" goto failed
echo call "%%TMO%%" 600 "%BPY%" -B "%B%\tool\publish_ship.py" undo "%GAME%" %CODE% "%B%" ^> "%%U%%" 2^>^&1
echo if errorlevel 1 goto failed
echo call "%%TMO%%" 2400 "%BPY%" -B "%B%\tool\publish_ship.py" locked "%GAME%" "%GD%" --headless --path "%GAME%" --script res://render/build_assets.gd -- --ships-only ^>^> "%%U%%" 2^>^&1
echo if errorlevel 1 goto failed
echo echo undo of %CODE% PASS ^>^> "%%U%%"
echo echo undo of %CODE% PASS, log in %%U%%
echo exit /b 0
echo :failed
echo echo undo of %CODE% FAILED, see %%U%% ^>^> "%%U%%"
echo echo undo of %CODE% FAILED, see %%U%%
echo exit /b 1
exit /b 0
