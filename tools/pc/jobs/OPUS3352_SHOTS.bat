@echo off
rem Issue 3352: Shipyard R6 stills on the installed hulls for Neon and Ryan.
rem The Board queues it with the head commit: OPUS3352_SHOTS.bat <head 40-character commit>
rem Runs ui/campaign/shipyard_r6_shots.gd at 1920x1080 on the head checkout only:
rem   R6_screen_V17_37.png               full screen with V17_37 (Bastion battleship) selected
rem   R6_screen_<OTHER_CODE>.png         full screen with one other installed hull selected
rem   R6_diagram_V17_37.png              native-size crop of the firing-arc & range diagram
rem   R6_armament_hover_V17_37.png       full screen with an armament row hover tooltip open
rem   R6_armament_hover_crop_V17_37.png  native-size crop of the hovered armament row and tooltip
rem Run 5 adds the run 4 fixes, pictured (every still keeps its provenance strip in a footer under the picture):
rem   R6_turns_hover_V17_37.png / _crop    the TURNS readout's hover (each turn costs movement)
rem   R6_swivel_hover_V17_37.png / _crop   Swivel Arc Mounts fitted, the Fore weapon's hover (-90 to +90 and the minus 20 percent line)
rem   R6_swivel_diagram_V17_37.png         the diagram with the widened swivel arcs
rem   R6_damaged_V17_37.png / _crop        V17_37 at 25 percent hull (warning red), hull readout and repair order
rem   R6_damaged_fleet_V17_37.png          the three fleet cards at 25, 90 and 40 percent hull
rem   R6_damaged_<OTHER_CODE>.png          the 90 percent ship selected (damaged, not warning red)
rem   R6_damaged_manifest.png              the fleet manifest (REFIT HOLD) with the damaged fleet
rem   shots.txt                          file list, ships, and drawn arc and range values
rem Out: OJ_OUT\shots\head (relay these for Neon, then Ryan).
setlocal EnableExtensions DisableDelayedExpansion
set "JOB=opus3352"
set "LABEL=3352"
set "TOOLS=godot"
set "PIN_NEW=%~1"
powershell.exe -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: pass the head 40-character commit & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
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

call :side head new %PIN_NEW%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- head side: %1 the picture tag, %2 the checkout name, %3 its commit
:side
call "%HEAD%" checkout %2 %3
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\shots\%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
set "JW_STEP=%1 shipyard_r6" & set "JW_EXPECT=%O%\R6_screen_V17_37.png.provenance.json" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --resolution 1920x1080 --script res://ui/campaign/shipyard_r6_shots.gd -- --out "%O%" > "%O%\shipyard_r6_console.txt" 2>&1
if errorlevel 1 exit /b 1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$d=$env:O; $req=@('R6_screen_V17_37.png','R6_diagram_V17_37.png','R6_armament_hover_V17_37.png','R6_armament_hover_crop_V17_37.png','R6_turns_hover_V17_37.png','R6_turns_hover_crop_V17_37.png','R6_swivel_hover_V17_37.png','R6_swivel_hover_crop_V17_37.png','R6_swivel_diagram_V17_37.png','R6_damaged_V17_37.png','R6_damaged_crop_V17_37.png','R6_damaged_fleet_V17_37.png','R6_damaged_manifest.png'); foreach($f in $req){ if(!(Test-Path (Join-Path $d $f))){ Write-Error ('missing '+$f); exit 1 } }; $pngs=Get-ChildItem -LiteralPath $d -Filter 'R6_*.png' -File; if($pngs.Count -lt 15){ Write-Error ('expected at least 15 R6 PNGs, found '+$pngs.Count); exit 1 }; foreach($p in $pngs){ $prov=$p.FullName+'.provenance.json'; if(!(Test-Path $prov)){ Write-Error ('missing provenance for '+$p.Name); exit 1 }; $j=Get-Content -LiteralPath $prov -Raw | ConvertFrom-Json; if(-not $j.stage){ Write-Error ('empty provenance stage for '+$p.Name); exit 1 } }; $txt=Join-Path $d 'shots.txt'; if(!(Test-Path $txt) -or (Get-Item $txt).Length -eq 0){ Write-Error 'missing or empty shots.txt'; exit 1 }" > "%O%\provenance_check.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "shipyard_r6 provenance or file completeness check failed: see provenance_check.txt" & exit /b 1)
findstr /l /c:"shipyard_r6_shots: FAIL" /c:"SCRIPT ERROR" "%O%\shipyard_r6_console.txt" > "%O%\errors.txt"
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "shipyard_r6 logged a FAIL or script error: see errors.txt" & exit /b 1)
exit /b 0
