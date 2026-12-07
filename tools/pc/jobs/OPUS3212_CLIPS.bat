@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3212 run 1 (PR 3215): the death-clip comparison, split out of OPUS3212_SMOKE.bat (SMOKE3212R1: look_bench
rem exited 14 inside it, "a borrowed GPU slot cannot switch pins; run the comparison as its own job").
rem look_bench.bat PIN_NEW PIN_OLD with bench\look_moments_3212.json: one big cruiser death per faction at camera 26, as
rem clips, PR head against main, VS_LAYER_SPLIT unset. look_bench takes its own slot (this job holds none, so nothing
rem is borrowed) and switches pins there. Out: out_new\clips\ (sheets and both runs' moments, for Neon then Ryan).
rem Staged on the shared GPU slots, no solo claim. Results relay to pc-out-3212clips1.
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test; relay branch pc-out-3212clips1
set "JOB=3212clips1"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=3212"
rem ---- FILL 3: tools the preflight must find
set "TOOLS=godot"
rem ---- FILL 4 and 5: PIN_NEW = PR 3215 code; PIN_OLD = main
set "PIN_NEW=c5ff86639291f10a34501b1494784c4e482cae1a"
set "PIN_OLD=f5d964e5b461a0bdba20722ad3210e95d4c868c8"
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_OLD -notmatch '^[0-9a-f]{40}$') { exit 2 }"
if errorlevel 1 (echo FAILED: a pin is not a full 40-character commit & exit /b 2)
rem No slot of its own: the only checkout here is read for the rows file; a slot held by this job would make look_bench
rem borrow it, and a borrowed slot cannot switch pins.
set "OJ_SLOTS=0"
set "OJ_COLD_SLOT_REASON=look_bench takes its own slot to compare two pins; this checkout only supplies look_moments_3212.json"
set "OJ_TEMPLATE_DEFAULTS=1"

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
set "LBAT="
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat" set "LBAT=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not defined LBAT (echo FAILED: no look_bench.bat in tools_live & exit /b 2)
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call "%HEAD%" checkout new %PIN_NEW%
if not errorlevel 1 call :clips
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- death clips, head against main, switch unset, in this job's own bench home
:clips
set "VS_LAYER_SPLIT="
set "CO=%OJ_OUT%\out_new\clips"
if not exist "%CO%" mkdir "%CO%"
copy /y "%OJ_REPO%\godot\bench\look_moments_3212.json" "%OJ_OUT%\look_moments_3212.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "clips: no bench\look_moments_3212.json in the PIN_NEW checkout" & exit /b 0)
set "LB_HOME=%VT%\look_bench_3212_%OJ_LEAF%"
if exist "%LB_HOME%" (set "JW_CONTINUE=1" & call "%JW%" fail "clips: bench home already exists: %LB_HOME%" & exit /b 0)
set "LB_MOMENTS=%OJ_OUT%\look_moments_3212.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_PRE_RUN="
set "LB_RUN_NAME="
set "JW_NO_JANITOR=1"
call "%JW%" note "death clips head %PIN_NEW:~0,8% vs main %PIN_OLD:~0,8% (VS_LAYER_SPLIT unset) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% %PIN_OLD% > "%CO%\look_bench_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR="
set "PC_GPU_ISSUE=%LABEL%"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "death clips exit %EL%, see clips\look_bench_log.txt and %LB_HOME%\status.txt")
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%CO%\look_bench_log.txt" > nul 2> nul
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "death clips: script or parse error in clips\look_bench_log.txt")
if exist "%LB_HOME%\sheets" (set "JW_STEP=copy sheets" & call "%JW%" copy "%LB_HOME%\sheets" "%CO%\sheets" "%CO%\copy_sheets.txt")
for /f "delims=" %%D in ('dir /b /ad "%LB_HOME%\runs" 2^>nul') do if exist "%LB_HOME%\runs\%%D\moments" (
  set "JW_STEP=copy moments %%D" & call "%JW%" copy "%LB_HOME%\runs\%%D\moments" "%CO%\moments_%%D" "%CO%\copy_moments_%%D.txt"
  if exist "%LB_HOME%\runs\%%D\bench.json" copy /y "%LB_HOME%\runs\%%D\bench.json" "%CO%\bench_%%D.json" > nul
)
if not exist "%CO%\sheets" (set "JW_CONTINUE=1" & call "%JW%" fail "death clips: no sheets in %LB_HOME%")
set "LB_HOME="
set "LB_TOOL_REF="
set "LB_MOMENTS="
exit /b 0
