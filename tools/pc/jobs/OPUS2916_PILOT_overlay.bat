@echo off
rem Issue 2916 run 3 (from issue 3124): look bench pre-run
rem (LB_PRE_RUN) that lays SEVERAL pilot ships over the bench's own game checkout at once.
rem lb_overlay_ship.bat does one ship and refreshes every other hull from LB_SHIPS first, which would undo the ship laid
rem before it, so OPUS2916_PILOT.bat uses this instead. look_bench.bat calls it with its checkout folder as %1.
rem It writes only into that checkout and deletes nothing (anything it replaces is moved into overlay_aside\ there):
rem   1. LB_SHIPS's gen and assets\ships over the checkout's, every file, except the folders of the listed pilots;
rem   2. per pilot: an older damage or wreck glb moved aside, the pilot's saved install copied in, its manifest entry merged
rem      (tools\recipe\manifest_merge.py, as stage 7);
rem   3. one import and one ships-only cache rebuild, then the install readback per pilot.
rem Settings: OPUS2916_LIST, a file of lines "CODE;saved install folder;manifest_entry.json" (OPUS2916_PILOT.bat writes it);
rem OV_PY a python for the merge (default Blender's). Uses look_bench.bat's G, LB_SHIPS and TMO.
rem Prints OVERLAY PASS or OVERLAY FAILED lines (the bench's pre_run.txt).
setlocal EnableExtensions DisableDelayedExpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "CO=%~1\godot"
if "%OV_PY%"=="" set "OV_PY=%VT%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
if "%G%"=="" set /p G=<"%VT%\godot_path.txt"
rem The bench normally inherits TMO from the pilot. The staged copy is not under tools\pc.
if not exist "%TMO%" if exist "%~dp0..\tmo.bat" set "TMO=%~dp0..\tmo.bat"
if not exist "%TMO%" if defined LB_REPO if exist "%LB_REPO%\tools\pc\tmo.bat" set "TMO=%LB_REPO%\tools\pc\tmo.bat"
if not exist "%TMO%" (echo OVERLAY FAILED: could not resolve tmo.bat from TMO, overlay location or LB_REPO & exit /b 1)
if not exist "%CO%\project.godot" (echo OVERLAY FAILED: %CO% is not a Godot project & exit /b 1)
if not exist "%OPUS2916_LIST%" (echo OVERLAY FAILED: no pilot list at OPUS2916_LIST=%OPUS2916_LIST% & exit /b 1)
set "XD="
for /f "usebackq tokens=1 delims=;" %%A in ("%OPUS2916_LIST%") do call set "XD=%%XD%% %%A"
if not defined XD (echo OVERLAY FAILED: the pilot list is empty & exit /b 1)
if not exist "%LB_SHIPS%\gen\manifest.json" (echo OVERLAY FAILED: no source fleet cache at %LB_SHIPS% & exit /b 1)
if not exist "%LB_SHIPS%\assets\ships\manifest.json" (echo OVERLAY FAILED: no source fleet manifest at %LB_SHIPS% & exit /b 1)
robocopy "%LB_SHIPS%\gen" "%CO%\gen" /E /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: source fleet cache copy & exit /b 1)
robocopy "%LB_SHIPS%\assets\ships" "%CO%\assets\ships" /E /XD %XD% /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: source fleet copy & exit /b 1)
for /f "usebackq tokens=1,2,3 delims=;" %%A in ("%OPUS2916_LIST%") do (
  call :lay "%%A" "%%B" "%%C"
  if errorlevel 1 exit /b 1
)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --import > "%~1\overlay_import.txt" 2>&1
if errorlevel 1 (echo OVERLAY FAILED: import, see %~1\overlay_import.txt & exit /b 1)
findstr /l /c:"SCRIPT ERROR:" /c:"ERROR:" "%~1\overlay_import.txt" > nul
if not errorlevel 1 (echo OVERLAY FAILED: import logged errors, see %~1\overlay_import.txt & exit /b 1)
if errorlevel 2 (echo OVERLAY FAILED: could not read import log at %~1\overlay_import.txt & exit /b 1)
call "%TMO%" 1800 "%G%" --headless --path "%CO%" --script res://render/build_assets.gd -- --ships-only > "%~1\overlay_cache.txt" 2>&1
if errorlevel 1 (echo OVERLAY FAILED: cache rebuild, see %~1\overlay_cache.txt & exit /b 1)
findstr /c:"[assets] ships refreshed" "%~1\overlay_cache.txt" > nul || (echo OVERLAY FAILED: the ship cache was not refreshed, see %~1\overlay_cache.txt & exit /b 1)
for /f "usebackq tokens=1 delims=;" %%A in ("%OPUS2916_LIST%") do (
  call "%TMO%" 600 "%G%" --headless --path "%CO%" --script res://render/test/installed_ship_check.gd -- %%A > "%~1\overlay_readback_%%A.txt" 2>&1
  if errorlevel 1 (type "%~1\overlay_readback_%%A.txt" & echo OVERLAY FAILED: readback for %%A & exit /b 1)
  findstr /c:"INSTALL READBACK PASS" "%~1\overlay_readback_%%A.txt" > nul || (type "%~1\overlay_readback_%%A.txt" & echo OVERLAY FAILED: the game does not draw the pilot %%A & exit /b 1)
  echo OVERLAY PASS: pilot %%A laid over %CO%
)
echo OVERLAY PASS: every pilot in %OPUS2916_LIST% laid over %CO%, every other hull from %LB_SHIPS%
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
    if not exist "%ASIDE%\" (
      mkdir "%ASIDE%" || (echo OVERLAY FAILED: could not create sidecar directory "%ASIDE%" & exit /b 1)
    )
    move /y "%CO%\assets\ships\%OV_CODE%\%OV_CODE%%%S.glb" "%ASIDE%\" > nul || (echo OVERLAY FAILED: could not move aside %OV_CODE%%%S.glb & exit /b 1)
    if exist "%CO%\assets\ships\%OV_CODE%\%OV_CODE%%%S.glb" (echo OVERLAY FAILED: old sidecar %OV_CODE%%%S.glb still in destination & exit /b 1)
    echo moved aside %OV_CODE%%%S.glb into %ASIDE%
  )
)
rem NTFS can classify matching size and write time as Modified if change times differ.
robocopy "%~2" "%CO%\assets\ships\%OV_CODE%" /E /IS /IT /IM /NFL /NDL /NJH /NJS /R:1 /W:1
if errorlevel 8 (echo OVERLAY FAILED: pilot copy for %OV_CODE% & exit /b 1)
for %%F in ("%~2\*.glb") do (
  fc.exe /b "%%~fF" "%CO%\assets\ships\%OV_CODE%\%%~nxF" > nul
  if errorlevel 1 (echo OVERLAY FAILED: destination GLB differs or cannot be read: %%~nxF & exit /b 1)
)
rem Check the exported file list against both the preview slot and the saved install before merging.
set "OV_ENTRY=%~3"
set "OV_SOURCE=%~2"
set "OV_DEST=%CO%\assets\ships\%OV_CODE%"
powershell -NoProfile -Command ^
  "$ErrorActionPreference = 'Stop'; $entry = Get-Content -LiteralPath $env:OV_ENTRY -Raw | ConvertFrom-Json;" ^
  "$files = @($entry.files.PSObject.Properties); if ($files.Name -cnotcontains ($env:OV_CODE + '.glb')) { throw 'missing GLB in manifest' };" ^
  "foreach ($file in $files) { if ($file.Name -in @('.', '..') -or $file.Name.Contains(':') -or [IO.Path]::GetFileName($file.Name) -cne $file.Name -or $file.Value.sha256 -cnotmatch '\A[0-9a-f]{64}\z') { throw ('bad manifest deliverable: ' + $file.Name) };" ^
  "foreach ($dir in @($env:OV_DEST, $env:OV_SOURCE)) { $path = Join-Path $dir $file.Name; $item = Get-Item -LiteralPath $path; if ($item.PSIsContainer -or $null -eq $file.Value.bytes -or $item.Length -ne $file.Value.bytes -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ine $file.Value.sha256) { throw ('wrong bytes for ' + $file.Name + ' in ' + $dir) } } }; exit 0"
if errorlevel 1 (echo OVERLAY FAILED: destination deliverable verification for %OV_CODE% & exit /b 1)
"%OV_PY%" "%CO%\..\tools\recipe\manifest_merge.py" "%~3" "%CO%" %OV_CODE%
if errorlevel 1 (echo OVERLAY FAILED: the %OV_CODE% manifest entry was not merged & exit /b 1)
echo laid %OV_CODE% from %~2
exit /b 0
