@echo off
rem Ship recipe, stage 3: the traced hull and the outline overlap. Slices the shape reference every 0.02 of the ship's length and fits
rem one clean faceted section to each slice (b0trace.py), tunes the hull module's numbers on the concept outline with a small pull
rem toward the shape reference (tune5.py, the slow step: about 10 minutes a run), then scores the outline at the concept's own
rem camera. The overlap is REPORTED against the ship's outline_gate (90 percent); it is not a pass bar (RULEBOOK 5.8).
rem Refuses to run without the shape reference (stage 2); every step that fails stops the stage with FAILED and a non-zero exit.
rem A ship built from a build sheet (ships\SHIP.json names "sheet", hull module sheet_hull) is not traced or tuned: the approved
rem sheet is its hull (RECIPE.md "Ships built from a build sheet"). The stage still reads the shape reference, fits the concept
rem camera when the json has none, builds the sheet hull and reports its outline, so stages 4 and 5 have the same records.
call "%~dp0env.bat"
if not exist "%B0%" (echo Stage 3 FAILED: no shape reference at %B0%. Run stage 2 first. & goto bad)
if "%HULL%"=="" (echo Stage 3 FAILED: no hull module in ships\%SHIP%.json. Copy tools\blender\r209\armA5.py as the ship's hull module, set its block table to the concept's blocks, and name it in the json. & goto bad)
set "TMO_STEP=recipe 3 write concept"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" -u "%RC%\ship.py" %SHIP% concept "%JOB%\concept.png"
if errorlevel 1 (echo Stage 3 FAILED: the concept PNG was not written. & goto bad)
set "TMO_STEP=recipe 3 reference silhouette"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%B%" -b --python-exit-code 1 -P "%R%\sil_dump.py" -- "%JOB%\b0.npz" b0 "%B0%" > "%JOB%\log_b0dump.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the reference dump exited %ERRORLEVEL%. See %JOB%\log_b0dump.txt & goto bad)
findstr /L /c:"[sil] dumped" "%JOB%\log_b0dump.txt" > nul || (echo Stage 3 FAILED: the shape reference could not be read. See %JOB%\log_b0dump.txt & goto bad)
rem issue 618 PC run: a job that runs two ships in one window kept the first ship's CAMJ, so the second skipped its camera fit
rem and scored against a file that was never written; clear it first, as stages 4 and 5 do
set CAMJ=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get concept_camera"`) do set CAMJ=%%L
if "%CAMJ%"=="" (
  set "CAMJ=%JOB%\concept_camera.json"
  set "TMO_STEP=recipe 3 fit concept camera"
  call "%REPO%\tools\pc\tmo.bat" %RECIPE_TRACE_CAP% "%BPY%" -u "%R%\silhouette4.py" fit "%JOB%\concept.png" "%JOB%\b0.npz" "%JOB%\concept_camera.json"
  if errorlevel 1 (echo Stage 3 FAILED: the concept camera fit failed. & goto bad)
) else (set CAMJ=%REPO%\%CAMJ%)
if not exist "%CAMJ%" (echo Stage 3 FAILED: no concept camera at %CAMJ%: the camera fit wrote nothing. & goto bad)
set "TMO_STEP=recipe 3 trace reference slices"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" -u "%R%\b0trace.py" slices "%JOB%\b0.npz" "%JOB%\slices.npz" > "%JOB%\log_trace.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the trace failed. See %JOB%\log_trace.txt & goto bad)
if not "%SHEET%"=="" (echo The hull is the build sheet %SHEET%: no tune. & goto tuned)
if not "%R209_TUNE_JSON%"=="" goto tuned
echo Tuning the hull on the concept outline (about 10 minutes)...
set "TMO_STEP=recipe 3 outline tune"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_TRACE_CAP% "%B%" -b --python-exit-code 1 -P "%R%\tune5.py" -- "%JOB%\concept.png" "%CAMJ%" "%JOB%\b0.npz" "%JOB%\tune.json" 2 512 .25 > "%JOB%\log_tune.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the outline tune exited %ERRORLEVEL%. See %JOB%\log_tune.txt & goto bad)
if not exist "%JOB%\tune.json" (echo Stage 3 FAILED: the tune wrote nothing. See %JOB%\log_tune.txt & goto bad)
set R209_TUNE_JSON=%JOB%\tune.json
echo Tuned numbers: %JOB%\tune.json (commit it beside the hull module and name it as "tune" in ships\%SHIP%.json to keep it)
:tuned
rem issue 592 PC run: the sil folder was made only by the tune step, so a build-sheet ship (no tune) had none and scoring failed
if not exist "%JOB%\sil" mkdir "%JOB%\sil"
set "TMO_STEP=recipe 3 hull silhouette"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_TRACE_CAP% "%B%" -b --python-exit-code 1 -P "%R%\sil_dump.py" -- "%JOB%\%CELL%.npz" build %HULL% %CELL% > "%JOB%\log_sildump.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the hull silhouette exited %ERRORLEVEL%. See %JOB%\log_sildump.txt & goto bad)
findstr /L /c:"[sil] dumped" "%JOB%\log_sildump.txt" > nul || (echo Stage 3 FAILED: the hull could not be built. See %JOB%\log_sildump.txt & goto bad)
set "TMO_STEP=recipe 3 score outline"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" -u "%R%\silhouette4.py" score "%JOB%\concept.png" "%CAMJ%" "%JOB%\sil" %CELL%="%JOB%\%CELL%.npz" > "%JOB%\log_sil.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the outline could not be scored. See %JOB%\log_sil.txt & goto bad)
rem Issue 363: the standing checks the recipe keeps (outside audit pass 2, finding 13): the score per third and the inner
rem edge check, recorded beside the whole outline score. The overlap is reported, not a pass bar (RULEBOOK 5.8).
set "TMO_STEP=recipe 3 check outline thirds"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" -u "%R%\outline_thirds.py" "%JOB%\concept.png" "%CAMJ%" "%JOB%\sil" %CELL%="%JOB%\%CELL%.npz" > "%JOB%\log_thirds.txt" 2>&1
if errorlevel 1 (echo Stage 3 FAILED: the outline per third and inner edge check did not run. See %JOB%\log_thirds.txt & goto bad)
set "TMO_STEP=recipe 3 check outline record"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" -u "%RC%\standing.py" outline --ship "%R209_SHIP%" --job "%JOB%" > "%JOB%\log_standing.txt" 2>&1
if errorlevel 1 (type "%JOB%\log_standing.txt" & echo Stage 3 FAILED: the standing outline record is incomplete. See %JOB%\log_standing.txt & goto bad)
type "%JOB%\log_standing.txt"
"%BPY%" "%RC%\ship.py" %SHIP% gate "%JOB%\sil\silhouette_scores.json"
set GATE=%errorlevel%
echo The overlay is %JOB%\sil\sil_%CELL%.png (green both, red concept only, yellow ship only).
if not "%GATE%"=="0" (echo Stage 3 FAILED: the outline score could not be read. & goto bad)
echo Stage 3 done: PASS, the outline overlap is reported above (not a pass bar, RULEBOOK 5.8)
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 0
:bad
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 1
