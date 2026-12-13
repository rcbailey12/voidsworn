@echo off
rem Issue 3122 (copy of PILOT3124_overlay.bat, issue 3124): look bench pre-run (LB_PRE_RUN) that lays SEVERAL pilot ships over the bench's own game checkout at once.
rem lb_overlay_ship.bat does one ship and refreshes every other hull from LB_SHIPS first, which would undo the ship laid
rem before it, so PILOT3122.bat uses this instead. look_bench.bat calls it with its checkout folder as %1.
rem It writes only into that checkout and deletes nothing (anything it replaces is moved into overlay_aside\ there):
rem   1. LB_SHIPS's gen and assets\ships over the checkout's, every file, except the folders of the listed pilots;
rem   2. per pilot: an older damage or wreck glb moved aside, the pilot's saved install copied in, the destination GLB
rem      checked byte for byte against the saved GLB, then its manifest entry merged (tools\recipe\manifest_merge.py, as stage 7);
rem   3. one import and one ships-only cache rebuild, then the install readback per pilot.
rem Settings: PILOT3122_LIST, a file of lines "CODE;saved install folder;manifest_entry.json" (PILOT3122.bat writes it);
rem OV_PY a python for the merge (default Blender's). Uses look_bench.bat's G, LB_SHIPS and TMO.
rem Prints OVERLAY PASS or OVERLAY FAILED lines (the bench's pre_run.txt).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "CO=%~1\godot"
if "%OV_PY%"=="" set "OV_PY=%VT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
if "%G%"=="" set /p G=<"%VT%\godot_path.txt"
if "%TMO%"=="" set "TMO=%~dp0..\tmo.bat"
if not exist "%CO%\project.godot" (echo OVERLAY FAILED: %CO% is not a Godot project & exit /b 1)
if not exist "%PILOT3122_LIST%" (echo OVERLAY FAILED: no pilot list at PILOT3122_LIST=%PILOT3122_LIST% & exit /b 1)
set "XD="
for /f "usebackq tokens=1 delims=;" %%A in ("%PILOT3122_LIST%") do call set "XD=%%XD%% %%A"
if not defined XD (echo OVERLAY FAILED: the pilot list is empty & exit /b 1)
if exist "%LB_SHIPS%\gen" (
  robocopy "%LB_SHIPS%\gen" "%CO%\gen" /E /NFL /NDL /NJH /NJS /R:1 /W:1
  if errorlevel 8 (echo OVERLAY FAILED: could not copy "%LB_SHIPS%\gen" & exit /b 1)
)
if exist "%LB_SHIPS%\assets\ships" (
  robocopy "%LB_SHIPS%\assets\ships" "%CO%\assets\ships" /E /XD %XD% /NFL /NDL /NJH /NJS /R:1 /W:1
  if errorlevel 8 (echo OVERLAY FAILED: could not copy "%LB_SHIPS%\assets\ships" & exit /b 1)
)
for /f "usebackq tokens=1,2,3 delims=;" %%A in ("%PILOT3122_LIST%") do (
  call :lay "%%A" "%%B" "%%C"
  if errorlevel 1 exit /b 1
)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --import > "%~1\overlay_import.txt" 2>&1
if errorlevel 1 (echo OVERLAY FAILED: import, see "%~1\overlay_import.txt" & exit /b 1)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --script res://render/build_assets.gd -- --ships-only > "%~1\overlay_cache.txt" 2>&1
findstr /c:"[assets] ships refreshed" "%~1\overlay_cache.txt" > nul || (echo OVERLAY FAILED: the ship cache was not refreshed, see %~1\overlay_cache.txt & exit /b 1)
for /f "usebackq tokens=1 delims=;" %%A in ("%PILOT3122_LIST%") do (
  call "%TMO%" 600 "%G%" --headless --path "%CO%" --script res://render/test/installed_ship_check.gd -- %%A > "%~1\overlay_readback_%%A.txt" 2>&1
  findstr /c:"INSTALL READBACK PASS" "%~1\overlay_readback_%%A.txt" > nul || (type "%~1\overlay_readback_%%A.txt" & echo OVERLAY FAILED: the game does not draw the pilot %%A & exit /b 1)
  echo OVERLAY PASS: pilot %%A laid over %CO%
)
echo OVERLAY PASS: every pilot in %PILOT3122_LIST% laid over %CO%, every other hull from %LB_SHIPS%
endlocal
exit /b 0

rem ---- one pilot: %1 code, %2 its saved install folder (the ship's own folder), %3 its manifest_entry.json
:lay
set "OV_CODE=%~1"
if not exist "%~2\%OV_CODE%.glb" (echo OVERLAY FAILED: no %OV_CODE%.glb in %~2 & exit /b 1)
if not exist "%~3" (echo OVERLAY FAILED: no manifest entry at %~3 & exit /b 1)
set "ASIDE=%CO%\..\overlay_aside\%OV_CODE%_%RANDOM%"
set "OV_DST=%CO%\assets\ships\%OV_CODE%"
for %%S in (_damage _wreck) do (
  if exist "%OV_DST%\%OV_CODE%%%S.glb" (
    if not exist "%ASIDE%\" (
      mkdir "%ASIDE%" || (echo OVERLAY FAILED: could not create "%ASIDE%" & exit /b 1)
    )
    move /y "%OV_DST%\%OV_CODE%%%S.glb" "%ASIDE%\" > nul
    if errorlevel 1 (echo OVERLAY FAILED: could not move aside %OV_CODE%%%S.glb & exit /b 1)
    if exist "%OV_DST%\%OV_CODE%%%S.glb" (echo OVERLAY FAILED: %OV_CODE%%%S.glb still exists after move & exit /b 1)
    echo moved aside %OV_CODE%%%S.glb into %ASIDE%
  )
)
robocopy "%~2" "%CO%\assets\ships\%OV_CODE%" /E /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: robocopy could not lay %OV_CODE% & exit /b 1)
fc /b "%~2\%OV_CODE%.glb" "%CO%\assets\ships\%OV_CODE%\%OV_CODE%.glb" > nul 2>&1 || (
  echo OVERLAY FAILED: destination %OV_CODE%.glb could not be verified against the saved GLB
  exit /b 1
)
"%OV_PY%" "%CO%\..\tools\recipe\manifest_merge.py" "%~3" "%CO%" %OV_CODE%
if errorlevel 1 (echo OVERLAY FAILED: the %OV_CODE% manifest entry was not merged & exit /b 1)
echo laid %OV_CODE% from %~2
exit /b 0
