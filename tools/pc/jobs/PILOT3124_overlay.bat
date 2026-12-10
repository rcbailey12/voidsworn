@echo off
rem Issue 3124: look bench pre-run that lays the Meridian pilots over the bench's own game checkout.
rem lb_overlay_ship.bat does one ship and refreshes every other hull from LB_SHIPS first, which would undo the ship laid
rem before it, so PILOT3124.bat uses this instead. look_bench.bat calls it with its checkout folder as %1.
rem It writes only into that checkout and deletes nothing (anything it replaces is moved into overlay_aside\ there):
rem   1. the pair's frozen gen and assets\ships over the AFTER checkout only;
rem   2. per pilot: an older damage or wreck glb moved aside, the pilot's saved install copied in, its manifest entry merged
rem      (tools\recipe\manifest_merge.py, as stage 7);
rem   3. one import and one ships-only cache rebuild, then the install readback per pilot.
rem Settings: PILOT3124_LIST, a file of lines "CODE;saved install folder;manifest_entry.json" (PILOT3124.bat writes it);
rem PILOT3124_FLEET is the read-only snapshot source and must match look_bench.bat's LB_SHIPS.
rem OV_PY a python for the merge (default Blender's). Uses look_bench.bat's G and TMO.
rem Prints OVERLAY PASS or OVERLAY FAILED lines (the bench's pre_run.txt).
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "CO=%~1\godot"
if "%OV_PY%"=="" set "OV_PY=%VT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
if "%G%"=="" set /p G=<"%VT%\godot_path.txt"
rem TMO: the caller's (PILOT3124.bat sets tools_live's), else tools_live's current, else beside this file's tools. The bench
rem runs a copy of this file from the job folder, so %~dp0..\tmo.bat alone pointed at a voidsworn_test\tmo.bat that does
rem not exist (PILOTS3124R2: "the ship cache was not refreshed").
set "OV_TLV="
if "%TMO%"=="" if exist "%VT%\tools_live\current.txt" set /p OV_TLV=<"%VT%\tools_live\current.txt"
if "%TMO%"=="" if defined OV_TLV if exist "%VT%\tools_live\%OV_TLV%\pc\tmo.bat" set "TMO=%VT%\tools_live\%OV_TLV%\pc\tmo.bat"
if "%TMO%"=="" if exist "%~dp0..\tmo.bat" set "TMO=%~dp0..\tmo.bat"
if not exist "%TMO%" (echo OVERLAY FAILED: no tmo.bat, TMO=%TMO% & exit /b 1)
if not exist "%CO%\project.godot" (echo OVERLAY FAILED: %CO% is not a Godot project & exit /b 1)
if not exist "%PILOT3124_LIST%" (echo OVERLAY FAILED: no pilot list at PILOT3124_LIST=%PILOT3124_LIST% & exit /b 1)
for %%F in ("%PILOT3124_LIST%") do if %%~zF EQU 0 (echo OVERLAY FAILED: the pilot list is empty & exit /b 1)
if not defined PILOT3124_FLEET (echo OVERLAY FAILED: no frozen pilot fleet & exit /b 1)
if /i not "%LB_SHIPS%"=="%PILOT3124_FLEET%" (echo OVERLAY FAILED: LB_SHIPS is not the frozen pilot fleet & exit /b 1)
if not exist "%LB_SHIPS%\gen" (echo OVERLAY FAILED: no cache in LB_SHIPS & exit /b 1)
if not exist "%LB_SHIPS%\assets\ships" (echo OVERLAY FAILED: no ship assets in LB_SHIPS & exit /b 1)
robocopy "%LB_SHIPS%\gen" "%CO%\gen" /E /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: could not copy the installed cache & exit /b 1)
robocopy "%LB_SHIPS%\assets\ships" "%CO%\assets\ships" /E /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: could not copy the installed fleet & exit /b 1)
for /f "usebackq tokens=1,2,3 delims=;" %%A in ("%PILOT3124_LIST%") do (
  call :lay "%%A" "%%B" "%%C"
  if errorlevel 1 exit /b 1
)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --import > "%~1\overlay_import.txt" 2>&1
if errorlevel 1 (echo OVERLAY FAILED: import, see %~1\overlay_import.txt & exit /b 1)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --script res://render/build_assets.gd -- --ships-only > "%~1\overlay_cache.txt" 2>&1
if errorlevel 1 (echo OVERLAY FAILED: cache rebuild, see %~1\overlay_cache.txt & exit /b 1)
findstr /l /c:"[assets] ships refreshed" "%~1\overlay_cache.txt" > nul || (echo OVERLAY FAILED: the ship cache was not refreshed, see %~1\overlay_cache.txt & exit /b 1)
for /f "usebackq tokens=1 delims=;" %%A in ("%PILOT3124_LIST%") do (
  call "%TMO%" 600 "%G%" --headless --path "%CO%" --script res://render/test/installed_ship_check.gd -- %%A > "%~1\overlay_readback_%%A.txt" 2>&1
  if errorlevel 1 (type "%~1\overlay_readback_%%A.txt" & echo OVERLAY FAILED: readback of %%A & exit /b 1)
  findstr /c:"INSTALL READBACK PASS" "%~1\overlay_readback_%%A.txt" > nul || (type "%~1\overlay_readback_%%A.txt" & echo OVERLAY FAILED: the game does not draw the pilot %%A & exit /b 1)
  echo OVERLAY PASS: pilot %%A laid over %CO%
)
echo OVERLAY PASS: every pilot in %PILOT3124_LIST% laid over %CO%, every other hull from %LB_SHIPS%
endlocal
exit /b 0

rem ---- one pilot: %1 code, %2 its saved install folder (the ship's own folder), %3 its manifest_entry.json
:lay
set "OV_CODE=%~1"
if not exist "%~2\%OV_CODE%.glb" (echo OVERLAY FAILED: no %OV_CODE%.glb in %~2 & exit /b 1)
if not exist "%~3" (echo OVERLAY FAILED: no manifest entry at %~3 & exit /b 1)
set "ASIDE=%CO%\..\overlay_aside\%OV_CODE%_%RANDOM%"
for %%S in (_damage _wreck) do (
  if exist "%CO%\assets\ships\%OV_CODE%\%OV_CODE%%%S.glb" (
    if not exist "%ASIDE%" mkdir "%ASIDE%"
    move /y "%CO%\assets\ships\%OV_CODE%\%OV_CODE%%%S.glb" "%ASIDE%\" > nul
    if errorlevel 1 (echo OVERLAY FAILED: could not move aside %OV_CODE%%%S.glb & exit /b 1)
    echo moved aside %OV_CODE%%%S.glb into %ASIDE%
  )
)
robocopy "%~2" "%CO%\assets\ships\%OV_CODE%" /E /IS /IT /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: could not copy %OV_CODE% & exit /b 1)
"%OV_PY%" "%CO%\..\tools\recipe\manifest_merge.py" "%~3" "%CO%" %OV_CODE%
if errorlevel 1 (echo OVERLAY FAILED: the %OV_CODE% manifest entry was not merged & exit /b 1)
echo laid %OV_CODE% from %~2
exit /b 0
