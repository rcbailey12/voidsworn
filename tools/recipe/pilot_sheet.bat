@echo off
rem Ship exteriors pilot sheet (issue 2398): double-click for one before and after comparison sheet per faction.
rem   pilot_sheet.bat                          asks for the AFTER and BEFORE revisions and the faction
rem   pilot_sheet.bat AFTER BEFORE [FACTION] [go]
rem AFTER and BEFORE are a commit, a branch or origin/branch; FACTION is one id (voidsworn, corsair, ithar, deathless,
rem chorus, hegemony) or "all". Add "go" to wait for the Board's GPU window file first (look_bench.bat's go.txt).
rem It runs the look bench on both revisions with the fleet at cameras 170 and 26 and the V2 ship look and Wounds V2 on
rem (tools\pc\jobs\look_bench.bat, its own home look_bench_pilot so runs of other parts are never reused), then
rem tools\recipe\pilot_sheet.py makes the sheets. They land in Downloads\voidsworn_test\look_bench_pilot\pilot\<before>_vs_<after>\
rem and the folder opens. Optional labels a job may set first: PILOT_BEFORE_REV, PILOT_AFTER_REV (for example "rev 0"),
rem PILOT_BEFORE_ACCEPTED, PILOT_AFTER_ACCEPTED (the FINDINGS row where Ryan accepted that look, for example R480).
rem The stage on each tile comes from the stills' own stamps (installed, or pre-merge capture on a job branch); a side is
rem labelled accepted only with its FINDINGS row, and a still rendered at another commit than its run is refused.
setlocal EnableExtensions
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "AFTER=%~1"
set "BEFORE=%~2"
set "FACTION=%~3"
set "GOWAIT=%~4"
if "%AFTER%"=="" set /p AFTER=After revision (branch or commit, Enter for origin/main): 
if "%AFTER%"=="" set "AFTER=origin/main"
if "%BEFORE%"=="" set /p BEFORE=Before revision (branch or commit, Enter for origin/main): 
if "%BEFORE%"=="" set "BEFORE=origin/main"
if "%FACTION%"=="" set /p FACTION=Faction (voidsworn, corsair, ithar, deathless, chorus, hegemony; Enter for all): 
if "%FACTION%"=="" set "FACTION=all"
if /i "%BEFORE%"=="none" (
  echo FAILED: the pilot sheet needs a BEFORE revision
  exit /b 2
)

set "LB_HOME=%VT%\look_bench_pilot"
set "LB_ARGS=--part fleet --fleet-cams 170,26"
set "LB_MOMENTS="
set "LB_QUIET=1"
set "VS_SHIP_LOOK_V2=1"
set "VS_WOUNDS_V2=1"
if not defined PC_GPU_ISSUE set "PC_GPU_ISSUE=pilot_sheet"

set "LB_BAT="
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat" set "LB_BAT=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not defined LB_BAT if exist "%~dp0..\pc\jobs\look_bench.bat" set "LB_BAT=%~dp0..\pc\jobs\look_bench.bat"
if not defined LB_BAT (
  echo FAILED: look_bench.bat not found in tools_live or tools\pc\jobs
  exit /b 2
)

echo Pilot sheet: after %AFTER%, before %BEFORE%, faction %FACTION%
echo   1 of 2: look bench, fleet at cameras 170 and 26 on both revisions (GPU; reused when already benched)
call "%LB_BAT%" "%AFTER%" "%BEFORE%" "%GOWAIT%"
if errorlevel 1 (
  echo FAILED: the look bench did not finish; see %LB_HOME%\status.txt
  exit /b 1
)

set "SHA_A="
set "SHA_B="
for /f %%H in ('git -C "%LB_HOME%\repo" rev-parse --short^=8 "%AFTER%"') do set "SHA_A=%%H"
for /f %%H in ('git -C "%LB_HOME%\repo" rev-parse --short^=8 "%BEFORE%"') do set "SHA_B=%%H"
if not defined SHA_A goto noref
if not defined SHA_B goto noref
set "RUN_A=%LB_HOME%\runs\%SHA_A%"
set "RUN_B=%LB_HOME%\runs\%SHA_B%"
set "OUT=%LB_HOME%\pilot\%SHA_B%_vs_%SHA_A%"
set "FARGS="
set "EXPECT=%OUT%\voidsworn\pages.json"
if /i not "%FACTION%"=="all" set "FARGS=--faction %FACTION%"
if /i not "%FACTION%"=="all" set "EXPECT=%OUT%\%FACTION%\pages.json"
rem an empty quoted word can be lost on the way through the watchdog, so a label goes in only when it is set
if defined PILOT_BEFORE_REV set FARGS=%FARGS% --before-rev "%PILOT_BEFORE_REV%"
if defined PILOT_AFTER_REV set FARGS=%FARGS% --after-rev "%PILOT_AFTER_REV%"
if defined PILOT_BEFORE_ACCEPTED set FARGS=%FARGS% --before-accepted %PILOT_BEFORE_ACCEPTED%
if defined PILOT_AFTER_ACCEPTED set FARGS=%FARGS% --after-accepted %PILOT_AFTER_ACCEPTED%

echo   2 of 2: sheets into %OUT%
set "JW=%~dp0..\pc\job_wrap.bat"
call "%JW%" init "%LB_HOME%\pilot" "%PC_GPU_ISSUE%" "pil"
if errorlevel 1 exit /b %ERRORLEVEL%
set "JW_STEP=pilot sheet" & set "JW_EXPECT=%EXPECT%" & call "%JW%" run 900 "%JW_PIL%" "%~dp0pilot_sheet.py" --before "%RUN_B%" --after "%RUN_A%" --out "%OUT%" %FARGS% > "%LB_HOME%\pilot\pilot_log.txt" 2>&1
type "%LB_HOME%\pilot\pilot_log.txt"
call "%JW%" end
set "RC=%ERRORLEVEL%"
if "%RC%"=="0" if exist "%OUT%" start "" explorer "%OUT%"
exit /b %RC%

:noref
echo FAILED: cannot resolve %AFTER% or %BEFORE% in %LB_HOME%\repo
exit /b 1
