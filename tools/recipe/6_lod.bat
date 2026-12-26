@echo off
rem Ship recipe, stage 6: LOD. Exports the hand LOD chain (lod0 to lod3, one shared set of atlases; small parts drop out by size,
rem export3.py) and measures it in Godot (twenty copies at the battle camera, LOD off, Godot auto and the hand chain; 1080p and 3D at
rem 4K). Costs are reported, never capped (R111). Stops with FAILED (non-zero exit) when the export or the bench writes nothing.
rem Issue 592: the LOD chain is an analysis product. The game ships stage 7's export (one full-detail ship mesh, no LOD chain);
rem lod0 here is that same geometry, so the bench's lod0 numbers are the shipped mesh's in the studio scene. The binding cost
rem is the #207 scene gate with the installed ship (RULEBOOK 3.9), run after stage 7. The bench draws the ship at its own class
rem length (LEN, from the ship json or its build sheet), never at C15s_23's 14.5.
call "%~dp0env.bat"
if "%LEN%"=="" (echo Stage 6 FAILED: ships\%SHIP%.json gives no class length ^(length_world, or its build sheet's LENGTH^). & goto bad)
if not exist "%JOB%\%CELL%.blend" (echo Stage 6 FAILED: no baked ship at %JOB%\%CELL%.blend. Run stage 5 first. & goto bad)
if not exist "%JOB%\glb" mkdir "%JOB%\glb"
if not exist "%JOB%\godot\proj" mkdir "%JOB%\godot\proj"
setlocal
set "PC_GPU_MODE=none"
set "TMO_STEP=recipe 6 LOD export"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_LOD_CAP% "%B%" -b "%JOB%\%CELL%.blend" --python-exit-code 1 -P "%R%\export3.py" -- "%JOB%\glb\%CELL%.glb" > "%JOB%\log_lod.txt" 2>&1
if errorlevel 1 (echo Stage 6 FAILED: the LOD export exited %ERRORLEVEL%. See %JOB%\log_lod.txt & goto bad)
endlocal
findstr /L /c:"[209] export" "%JOB%\log_lod.txt" > nul || (echo Stage 6 FAILED: the LOD export wrote nothing. See %JOB%\log_lod.txt & goto bad)
rem RECIPE_SKIP_LOD_BENCH=1 (a pilot, issue 3124 run 2): export the chain, skip the bench. Its frame times are only ever
rem reported (R111) and it books the GPU solo (gpu_slots.js reads bench209 as a timing step), so a pilot that never reads
rem them would hold every other GPU job, or wait out the 3600 s admission ceiling, for nothing. Stage 7 does not read it.
if "%RECIPE_SKIP_LOD_BENCH%"=="1" (
  echo LOD bench skipped: RECIPE_SKIP_LOD_BENCH=1, no frame times wanted for this run> "%JOB%\log_godot.txt"
  echo Stage 6 done: %JOB%\glb\%CELL%.glb, LOD bench skipped ^(RECIPE_SKIP_LOD_BENCH=1^)
  if "%RECIPE_NOPAUSE%"=="" pause
  exit /b 0
)
copy /y "%R%\godot\project.godot" "%JOB%\godot\proj\" > nul
copy /y "%R%\godot\bench209r3.gd" "%JOB%\godot\proj\" > nul
rem The isolated LOD project is a paint preview, not an installed-game capture.
if not exist "%JOB%\godot\proj\tools" mkdir "%JOB%\godot\proj\tools"
copy /y "%REPO%\godot\tools\picture_provenance.gd" "%JOB%\godot\proj\tools\" > nul
rem picture_provenance.gd preloads render/placeholder_guard.gd (since 4394057a); the isolated project needs it too.
if not exist "%JOB%\godot\proj\render" mkdir "%JOB%\godot\proj\render"
copy /y "%REPO%\godot\render\placeholder_guard.gd" "%JOB%\godot\proj\render\" > nul
set "PICTURE_SOURCE_REPO=%REPO%"
set "PICTURE_STAMP_TOOL=%REPO%\tools\picture_provenance.py"
set "PICTURE_PYTHON=%BPY%"
set "TMO_STEP=recipe 6 LOD bench"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_LOD_CAP% "%GD%" --path "%JOB%\godot\proj" --resolution 1920x1080 --script res://bench209r3.gd -- "%JOB%\glb" "%JOB%\godot" %CELL% 2 length=%LEN% > "%JOB%\log_godot.txt" 2>&1
if errorlevel 1 (echo Stage 6 FAILED: the preview or its picture stamps failed. See %JOB%\log_godot.txt & goto bad)
findstr /L /c:"BENCH DONE" "%JOB%\log_godot.txt" > nul || (echo Stage 6 FAILED: the Godot bench did not finish. See %JOB%\log_godot.txt & goto bad)
echo Stage 6 done: %JOB%\glb\%CELL%.glb and %JOB%\godot
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 0
:bad
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 1
