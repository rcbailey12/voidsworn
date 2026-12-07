@echo off
rem Issue 3056: compare the installed game's ship manifest (build\godot) with origin/main's and relay a patch for every row
rem that differs, so main's manifest follows every publish and stage 7 install instead of drifting (diagnosis: PR 3054).
rem   manifest_drift.bat [REASON]     REASON: publish-CODE, install-CODE, nightly, or by-hand (the default)
rem Called at the end of publish_ship.bat, after a stage 7 install into build\godot (7_export.bat) and nightly by the
rem janitor. Ryan never needs to run it; the PC seat may run it by hand for a dry look.
rem   1. downloads godot/assets/ships/manifest.json from GitHub at main's current commit (into the run's in\ folder)
rem   2. ..\recipe\manifest_drift.py beside this file (Blender python): drift.txt and manifest_patch_CODE.json per row
rem   3. relays the run folder to voidsworn-relay-2 branch pc-out-manifest-<yyyymmdd> (relay_push.ps1), only when something
rem      drifts and the drift differs from the last one relayed (manifest_drift\last_relayed_key.txt)
rem The Board applies the relayed patches with publish_ship.py apply-patch in one PR (docs/playbooks/pc.md).
rem A report, never a gate: callers ignore its exit code. Writes only voidsworn_test\manifest_drift\ (and takes build\godot's
rem install lock while it reads a row). Deletes nothing. Last line: "manifest drift: <summary>".
setlocal EnableExtensions
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "REASON=%~1"
if "%REASON%"=="" set "REASON=by-hand"
echo %REASON%| findstr /r /x "[A-Za-z0-9_-][A-Za-z0-9_-]*" > nul
if errorlevel 1 (echo manifest drift: FAILED, not a reason name: %REASON% & exit /b 2)
set "GAME=%V%\build\godot"
if not defined BPY set "BPY=%V%\blender\blender-4.5.14-windows-x64\4.5\python\bin\python.exe"
set "DRIFT_PY=%~dp0..\recipe\manifest_drift.py"
if not exist "%GAME%\assets\ships\manifest.json" (echo manifest drift: FAILED, no installed manifest in %GAME% & exit /b 1)
if not exist "%BPY%" (echo manifest drift: FAILED, no Blender python at %BPY% & exit /b 1)
if not exist "%DRIFT_PY%" (echo manifest drift: FAILED, no %DRIFT_PY% & exit /b 1)
set "STAMP="
set "DAY="
for /f "usebackq tokens=1,2" %%a in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss yyyyMMdd')"`) do (
  set "STAMP=%%a"
  set "DAY=%%b"
)
if not defined DAY (echo manifest drift: FAILED, no date & exit /b 1)
set "D=%V%\manifest_drift\%STAMP%_%REASON%"
if exist "%D%" set "D=%D%_%RANDOM%"
mkdir "%D%\in" || (echo manifest drift: FAILED, could not make %D% & exit /b 1)
echo manifest drift %REASON% %DATE% %TIME% > "%D%\log_drift.txt"

rem 1. main's manifest, pinned to the commit main is at now
set "MAIN_JSON=%D%\in\main_manifest.json"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference = 'Stop'; [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $h = @{ 'User-Agent' = 'voidsworn-pc' }; $c = Invoke-RestMethod -UseBasicParsing -TimeoutSec 60 -Headers $h 'https://api.github.com/repos/rcbailey12/voidsworn/commits/main'; if ($c.sha -notmatch '\A[0-9a-f]{40}\z') { throw 'no main commit' }; Invoke-WebRequest -UseBasicParsing -TimeoutSec 120 -Headers $h -OutFile $env:MAIN_JSON ('https://raw.githubusercontent.com/rcbailey12/voidsworn/' + $c.sha + '/godot/assets/ships/manifest.json'); $c.sha" > "%D%\in\main_sha.txt" 2>> "%D%\log_drift.txt"
if errorlevel 1 (echo manifest drift: FAILED, could not download main's manifest ^(%D%\log_drift.txt^) & exit /b 1)
set "MAIN_SHA="
set /p MAIN_SHA=<"%D%\in\main_sha.txt"
if not defined MAIN_SHA (echo manifest drift: FAILED, no main commit & exit /b 1)

rem 2. the comparison and the patches; nightly and by-hand runs also hash every hull against rows that agree
set "CHECK="
if /i "%REASON%"=="nightly" set "CHECK=--check-files"
if /i "%REASON%"=="by-hand" set "CHECK=--check-files"
"%BPY%" -B "%DRIFT_PY%" "%GAME%" "%MAIN_JSON%" "%D%" %MAIN_SHA% %CHECK% >> "%D%\log_drift.txt" 2>&1
if errorlevel 1 (echo manifest drift: FAILED, see %D%\log_drift.txt & exit /b 1)
set "SUMMARY="
set /p SUMMARY=<"%D%\drift.txt"
set "NOTE="
set "KEY="
set /p KEY=<"%D%\drift_key.txt"
if "%KEY%"=="none" goto said

rem 3. the relay, once per distinct drift (the summary holds brackets, so it is echoed outside any bracket block)
set "LAST=%V%\manifest_drift\last_relayed_key.txt"
set "LASTKEY="
if exist "%LAST%" set /p LASTKEY=<"%LAST%"
set "NOTE=; the same drift was relayed before, not sent again"
if "%KEY%"=="%LASTKEY%" goto said
for %%F in ("%D%") do set "LEAF=%%~nxF"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0relay_push.ps1" manifest-%DAY% "%D%" >> "%D%\log_drift.txt" 2>&1
if errorlevel 1 goto relay_failed
copy /y "%D%\drift_key.txt" "%LAST%" > nul
set "NOTE=; relayed to voidsworn-relay-2 pc-out-manifest-%DAY%/%LEAF%"
:said
echo manifest drift: %SUMMARY%%NOTE%
exit /b 0
:relay_failed
echo manifest drift: %SUMMARY%; RELAY FAILED, see %D%\log_drift.txt
exit /b 1
