@echo off
rem Ship recipe: shared settings for every stage (called by the stage .bat files, not run on its own).
rem Asks for the ship id once (the ship file name in tools\recipe\ships without .json, for example C15s_23); Enter keeps C15s_23.
rem Every FOR /F line below wraps its whole command in one more pair of quotes: cmd strips the first and last quote of a
rem quoted command, so without them the python path and the script path break apart (issue 587, finding 1; issue 592).
set V=%USERPROFILE%\Downloads\voidsworn_test
set B=%V%\blender\blender-4.5.14-windows-x64\blender.exe
set BPY=%V%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe
set GD=%V%\godot\Godot_v4.7.2-stable_win64_console.exe
set TPY=%USERPROFILE%\Downloads\trellis2\code\venv\Scripts\python.exe
for %%I in ("%~dp0..\..") do set REPO=%%~fI
set R=%REPO%\tools\blender\r209
set RC=%REPO%\tools\recipe
rem Recipe watchdog limits in seconds. GPU admission uses a separate clock.
set "RECIPE_CHECK_CAP=600"
set "RECIPE_SHAPE_CAP=900"
set "RECIPE_TRACE_CAP=1800"
set "RECIPE_PARTS_CAP=1800"
rem The sheet contract self-test builds the whole sheet four times (the sheet, then three broken inputs; Dec 9 GP1: 641 s, 486 s, ...), so it gets the 3600 s step ceiling, not the 600 s check cap.
set "RECIPE_CONTRACT_CAP=3600"
set "RECIPE_BAKE_CAP=3600"
set "RECIPE_RENDER_CAP=1800"
set "RECIPE_LOD_CAP=1800"
set "RECIPE_EXPORT_CAP=1800"
if "%SHIP%"=="" set /p SHIP=Ship id (Enter for C15s_23): 
if "%SHIP%"=="" set SHIP=C15s_23
set JOB=%V%\recipe\%SHIP%
rem R509: a private paint proof never overwrites the Board's normal recipe folder.
if defined R209_PAINT_ROOT set "JOB=%R209_PAINT_ROOT%\%SHIP%"
set "TMO_STEP_OUT=%JOB%"
set B0=%V%\bakeoff\%SHIP%_trellis.glb
if not exist "%JOB%" mkdir "%JOB%"
rem Pillow and scipy in Blender's own python, before any stage uses it (stage 1's concept write needs Pillow). First run only.
"%BPY%" -c "import scipy, PIL" 2> nul || ("%BPY%" -m ensurepip & "%BPY%" -m pip install scipy pillow)
"%BPY%" -c "import scipy, PIL" 2> nul || echo WARNING: Pillow or scipy is still missing from Blender's python; stages 1, 3 and 4 will stop.
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get hull"`) do set HULL=%%L
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get cell"`) do set CELL=%%L
rem round 7: the bake builds with the ship's own hull module (bakeAb6.py reads R209_HULL); CODE is the ship folder's name in the game
set R209_HULL=%HULL%
set CODE=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get game_code"`) do set CODE=%%L
if "%CODE%"=="" set CODE=%SHIP%
set R209_SHIP=%RC%\ships\%SHIP%.json
set R209_TUNE_JSON=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get tune"`) do set R209_TUNE_JSON=%REPO%\%%L
if "%R209_TUNE_JSON%"=="" if exist "%JOB%\tune.json" set R209_TUNE_JSON=%JOB%\tune.json
rem the stage 5 bake script, chosen by the ship json ("bake"); bakeAb6.py builds whichever hull module HULL names, so it serves any
rem ship whose hull module follows armA5 to armA7; a ship with its own bake names it in its json
set BAKE=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get bake"`) do set BAKE=%%L
if "%BAKE%"=="" set BAKE=bakeAb6.py
rem issue 601: "stack" is the faction kit's paint stack for a ship built from a build sheet (bake_sheet.py with
rem tools\blender\kits\FACTION\stack.py). A faction whose kit has no stack yet takes the unpainted route ("none"), and the
rem stages say so (STACK_NOTE).
set FACTION=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get faction"`) do set FACTION=%%L
set STACK_NOTE=
if /i "%BAKE%"=="stack" if not exist "%REPO%\tools\blender\kits\%FACTION%\stack.py" set "STACK_NOTE=the %FACTION% kit has no paint stack yet (tools\blender\kits\%FACTION%\stack.py): unpainted"
if /i "%BAKE%"=="stack" if exist "%REPO%\tools\blender\kits\%FACTION%\stack.py" set BAKE=bake_sheet.py
if /i "%BAKE%"=="stack" set BAKE=none
rem issue 592: a ship built from a build sheet names it ("sheet"); its class length (LEN) is read from the sheet, else the json
set SHEET=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get sheet"`) do set SHEET=%%L
set LEN=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get length_world"`) do set LEN=%%L
rem issue 587: an empty HULL or CODE here means the lines above could not run ship.py; stop instead of building the wrong ship
if "%HULL%"=="" echo WARNING: ships\%SHIP%.json gave no hull module (or ship.py did not run); the stages that build will stop.
