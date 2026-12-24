@echo off
rem Only the job head's tail calls this file with a command, and only for a held candidate. See :held_wrap.
if defined ON_HELD_JW if not "%~1"=="" goto held_wrap
rem Issue 1663 (Ryan, Nov 22 2026, owner decision 4): the overnight build\export refresh. overnight_export.ps1 queues a
rem small bat that sets ON_PIN (main's full commit) and ON_DATE (its git %cI date) and calls this from tools_live. It runs
rem through the job head like any helper job: checks out main (a warm cpu slot once issue 1659 is in, else a fresh
rem checkout), copies the built ships from build\godot, stamps build_info.json, then runs g2_export.bat from build\ on that
rem checkout, so the existing candidate, export check, 2-battle smoke and promotion into build\export are unchanged.
rem G2_PROMOTE_ONLY_IDLE=1 makes g2_export refuse to replace build\export while Voidsworn is running (Ryan playing).
rem A pass records the commit in voidsworn_test\overnight_export\state.txt. build\godot itself is never changed.
rem The job can start long after it was queued (Artoo on PR 1733), so the window, gpu_go and idle gates are checked again
rem before anything is claimed or checked out, and again just before promotion (overnight_export.ps1 -Check start /
rem promote). Issue 4359: the attempt folder says how the night ended, and only a promotion records the commit:
rem   SKIPPED    a gate no longer held at the start, so nothing was built. done.txt: SKIPPED: why. The queue sees exit 0.
rem   FAILED     a step failed. done.txt: FAILED: steps
rem   CANDIDATE  the build passed but its promotion was held, so build\export is still the old one. done.txt:
rem              PASS CANDIDATE: why, from its first write. The leading PASS lets the job head clear the checkout, as for
rem              any passed attempt.
rem   PROMOTED   build\export is now this commit and state.txt says so. done.txt: PASS
rem Built from opus_job_template.bat (issue 1303). Once queued, a bat is never edited: a change ships under a new name.
setlocal EnableExtensions
set "ON_HERE=%~dp0"
if not defined ON_PIN (echo FAILED: no ON_PIN; overnight_export.ps1 queues this job & exit /b 2)
if not defined ON_DATE (echo FAILED: no ON_DATE & exit /b 2)
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus1663night"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=1663"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: exact 40-character commits; OLD may be left empty for a one-commit job
set "PIN_NEW=%ON_PIN%"
set "PIN_OLD="
rem Issue 1659: a warm cpu slot (voidsworn_test\slots\slot_cpu) instead of a fresh checkout each night. Off (a fresh
rem checkout) until the Board's rollout turns slots on for every caller after the SLOTS_PROOF run (Artoo on PR 1733).
set "OJ_SLOTS=0"
set "OJ_SLOT_KIND=cpu"

rem The head is the installed main copy in tools_live (fail closed). OPUS_JOB_HEAD may name another copy only for a
rem pre-merge smoke, together with OPUS_JOB_HEAD_PREMERGE=1; the head logs that.
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if not defined HEAD if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
rem The start gates come before init, so a skipped night claims no disk or GPU and never writes a PASS.
set "ON_STAMP="
for /f %%S in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "ON_STAMP=%%S"
if not defined ON_STAMP (echo FAILED: no clock for the attempt name & exit /b 1)
set "ON_SKIP=%VT%\%JOB%\out_%ON_STAMP%_%RANDOM%"
powershell -NoProfile -ExecutionPolicy Bypass -File "%ON_HERE%..\overnight_export.ps1" -Check start -SkipTo "%ON_SKIP%"
set "ON_RC=%ERRORLEVEL%"
if "%ON_RC%"=="3" goto skipped
if not "%ON_RC%"=="0" (echo FAILED: the overnight gate check at the start did not run & exit /b 1)

call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

rem Anything that stops before a promotion or a held candidate is a failure.
set "ON_OUTCOME=FAILED"
call :one new %PIN_NEW%
if defined PIN_OLD call :one old %PIN_OLD%
if "%ON_OUTCOME%"=="CANDIDATE" (set "ON_HELD_JW=%JW%" & set "JW=%~f0") else (>> "%OJ_ST%" echo outcome %ON_OUTCOME% %ON_PIN%)
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- job_wrap's end writes a plain PASS, so for a held candidate this file stands in for job_wrap in the head's tail and
rem writes that attempt's one result itself. Every other command, and every failure, goes to the real job_wrap.
:held_wrap
if /i not "%~1"=="end" (call "%ON_HELD_JW%" %* & exit /b)
if defined JW_REQUEUED (call "%ON_HELD_JW%" end & exit /b)
if defined JW_FAILED goto held_failed
powershell -NoProfile -ExecutionPolicy Bypass -File "%ON_HERE%..\overnight_export.ps1" -Candidate "%OJ_OUT%"
if not errorlevel 1 exit /b 0
call "%ON_HELD_JW%" fail "the candidate receipt could not be written"
:held_failed
>> "%OJ_ST%" echo outcome FAILED %ON_PIN%
call "%ON_HELD_JW%" end
exit /b

:skipped
call :relay "%ON_SKIP%"
exit /b 0

rem ---- send one attempt's small result files to the private relay, as the job head does; the receipt here stands anyway
:relay
if defined PC_TEST_HELPER exit /b 0
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -File "%ON_HERE%..\relay_push.ps1" "%JOB%" "%~1" results > "%VT%\%JOB%\relay_%~nx1.txt" 2>&1
if errorlevel 1 echo relay failed, see %VT%\%JOB%\relay_%~nx1.txt
exit /b 0

rem ---- one pinned commit: checkout, ships, import, then the job's own steps. Every Godot start goes through job_wrap.
:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
if defined JW_STOP (>> "%OJ_ST%" echo skipped the export: an earlier step failed & exit /b 1)
rem ---- STEPS: build provenance, then the existing export, check, smoke and promotion from build\ on this checkout
pushd "%OJ_REPO%"
call "%OJ_REPO%\tools\pc\jobs\g2_playtest_capture.bat" prepare %ON_PIN% %ON_DATE% > "%O%\prepare.txt" 2>&1
set "ON_RC=%ERRORLEVEL%"
popd
if not "%ON_RC%"=="0" (call "%JW%" fail "build_info.json stamp, see %O%\prepare.txt" & exit /b 1)
set "G2_PROMOTE_ONLY_IDLE=1"
set "G2_PROMOTE_CHECK=%ON_HERE%..\overnight_export.ps1"
rem Exit 0 below has to mean a promotion, so no switch from another job may turn it into a kept or named folder.
set "G2_NO_PROMOTE="
set "G2_EXPORT_TO="
set "G2_SEEDED_PROJECT="
pushd "%VT%\build"
call "%ON_HERE%g2_export.bat" "%OJ_REPO%\godot" > "%O%\export_call.txt" 2>&1
set "ON_RC=%ERRORLEVEL%"
popd
if exist "%VT%\shots\g2_export_log.txt" copy /y "%VT%\shots\g2_export_log.txt" "%O%\g2_export_log.txt" > nul
if "%ON_RC%"=="3" (set "ON_OUTCOME=CANDIDATE" & call "%JW%" note "candidate built and checked, not promoted; build\export unchanged, see g2_export_log.txt" & exit /b 0)
if not "%ON_RC%"=="0" (call "%JW%" fail "g2_export, see %O%\g2_export_log.txt" & exit /b 1)
if not exist "%VT%\overnight_export" mkdir "%VT%\overnight_export"
powershell -NoProfile -Command "$ErrorActionPreference = 'Stop'; $f = Join-Path $env:VT 'overnight_export\state.txt'; $l = @(); if (Test-Path -LiteralPath $f) { $l = @([IO.File]::ReadAllLines($f) | Where-Object { $_ -notlike 'exported *' }) }; [IO.File]::WriteAllLines($f, [string[]]($l + ('exported ' + $env:ON_PIN)))" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "build\export was replaced, but overnight_export\state.txt could not record it" & exit /b 1)
set "ON_OUTCOME=PROMOTED"
>> "%OJ_ST%" echo overnight export: build\export now built from %ON_PIN%
exit /b 0
