@echo off
rem asset_inventory.bat (issue 2405): list every glb, map and cache scene in the shared game build, read only.
rem Double-click it, or the Board queues it; the window closes when done. It writes one file, inventory_<date>.json, into
rem %USERPROFILE%\Downloads\voidsworn_test\asset_inventory\ and changes nothing else: no deletes, no moves, no GPU.
rem Then, in the cloud or on the PC: python tools\recipe\asset_ledger.py --pc <that json>   (the active-asset ledger)
rem
rem Usage: asset_inventory.bat [build folder] [out folder]
rem   build folder  default %USERPROFILE%\Downloads\voidsworn_test\build\godot
rem   out folder    default %USERPROFILE%\Downloads\voidsworn_test\asset_inventory
rem Exit: 0 listed; 1 no build folder; 2 the listing could not be written.
setlocal EnableExtensions
set "SRC=%~1"
if not defined SRC set "SRC=%USERPROFILE%\Downloads\voidsworn_test\build\godot"
set "OUT=%~2"
if not defined OUT set "OUT=%USERPROFILE%\Downloads\voidsworn_test\asset_inventory"
echo INVENTORY build folder: %SRC%
echo INVENTORY out folder:   %OUT%
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0asset_inventory.ps1" -Src "%SRC%" -OutDir "%OUT%"
set "RC=%ERRORLEVEL%"
exit /b %RC%
