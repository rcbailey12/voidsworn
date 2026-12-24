@echo off
rem PC_GPU_QUEUE=solo
rem Issue 4009: the daytime playtest .exe export. overnight_export_job.bat without its 1:00 to 5:00 AM Central window:
rem it checks out one exact main commit through the job head, copies the built ships from build\godot (the head's ships
rem step runs shipcheck, so a stale gen\manifest.json row fails here), stamps build_info.json, then runs g2_export.bat
rem from build\ on that checkout: candidate export, export check, 2-battle bot smoke and promotion into build\export.
rem G2_PROMOTE_ONLY_IDLE=1 keeps refusing to replace build\export while Voidsworn is running (Ryan playing). There is no
rem G2_PROMOTE_CHECK, so no night window applies. A pass logs the SHA-256 and size of the exe, console exe and pck and
rem records the commit in voidsworn_test\overnight_export\state.txt, as the overnight job does. build\godot is never changed.
rem Usage: playtest_export.bat <40-character main commit> <its git %%cI date>   (or set PT_PIN and PT_DATE)
rem Built from opus_job_template.bat (issue 1303). Once queued, a bat is never edited: a change ships under a new name.
setlocal EnableExtensions DisableDelayedExpansion
set "PT_HERE=%~dp0"
if not "%~1"=="" set "PT_PIN=%~1"
if not "%~2"=="" set "PT_DATE=%~2"
if not defined PT_PIN (echo FAILED: usage: playtest_export.bat 40-character-commit git-cI-date & exit /b 2)
if not defined PT_DATE (echo FAILED: no commit date; pass the git %%cI date of %PT_PIN% & exit /b 2)
powershell.exe -NoProfile -NonInteractive -Command "if ($env:PT_PIN -cnotmatch '^[0-9a-f]{40}$') { exit 2 }; if ($env:PT_DATE -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})$') { exit 3 }; exit 0"
set "PT_RC=%ERRORLEVEL%"
if "%PT_RC%"=="2" (echo FAILED: the commit must be 40 lowercase hex characters & exit /b 2)
if not "%PT_RC%"=="0" (echo FAILED: the date must be the commit's git %%cI date, like 2026-12-15T09:30:00-06:00 & exit /b 2)
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=playtest_export"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=3804"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: exact 40-character commits; OLD is empty for this one-commit job
set "PIN_NEW=%PT_PIN%"
set "PIN_OLD="
rem A fresh checkout, as the overnight export uses (issue 1659 slots stay off for exports).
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
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call :one new %PIN_NEW%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships (with shipcheck), then build provenance, export, check, smoke and promotion.
:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
if defined JW_STOP (>> "%OJ_ST%" echo skipped the export: an earlier step failed & exit /b 1)
pushd "%OJ_REPO%"
call "%OJ_REPO%\tools\pc\jobs\g2_playtest_capture.bat" prepare %PT_PIN% %PT_DATE% > "%O%\prepare.txt" 2>&1
set "PT_RC=%ERRORLEVEL%"
popd
if not "%PT_RC%"=="0" (call "%JW%" fail "build_info.json stamp, see %O%\prepare.txt" & exit /b 1)
rem Issue 3398 / 4101: seed the cold checkout strictly read-only from slots\shared_godot before --import,
rem falling back cleanly to cold --import when the shared seed is missing, stale or corrupt, without ever
rem creating, writing or updating timestamps in slots\shared_godot. Issue 4359: this step also records the import's
rem identity before Godot can rewrite project.godot; g2_export publishes under it only after the export has passed.
if "%PT_SHARED_IMPORT%"=="0" goto pt_skip_shared_seed
set "PT_SHARED_HELPER=%PT_HERE%..\shared_godot_import.ps1"
if not exist "%PT_SHARED_HELPER%" goto pt_skip_shared_seed
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; . $env:PT_SHARED_HELPER;" ^
  "$pcRoot = if ($env:PT_SHARED_ROOT) { $env:PT_SHARED_ROOT } else { $env:VT };" ^
  "if ($pcRoot -and (Test-Path -LiteralPath $pcRoot -PathType Container)) { $r = Invoke-SharedExportImportSeed $pcRoot (Join-Path $env:OJ_REPO 'godot') $env:JW_GODOT '--headless --import'; foreach ($l in @($r.Lines)) { Write-Output $l } }" > "%O%\shared_seed_log.txt" 2>&1
if exist "%O%\shared_seed_log.txt" type "%O%\shared_seed_log.txt" >> "%OJ_ST%"
:pt_skip_shared_seed
set "PT_SHARED_HELPER="
set "PC_GPU_MODE=none"
set "TMO_SHARED_IMPORT="
set "JW_STEP=cold import before export" & set "JW_EXPECT=%OJ_REPO%\godot\.godot\global_script_class_cache.cfg" & call "%JW%" run 5400 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\cold_import_log.txt" 2>&1
set "PT_IMP_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
if not "%PT_IMP_RC%"=="0" (call "%JW%" fail "cold import before export, see %O%\cold_import_log.txt" & exit /b 1)
set "G2_PROMOTE_ONLY_IDLE=1"
set "G2_PROMOTE_CHECK="
set "G2_NO_PROMOTE="
set "G2_EXPORT_TO="
rem This export writes its own log in the job folder, never the shared shots\g2_export_log.txt another export may truncate.
set "G2_LOG=%O%\g2_export_log.txt"
rem Issue 4359: this exact folder is seeded and imported, so g2_export goes straight to its own warm import.
set "G2_SEEDED_PROJECT=%OJ_REPO%\godot"
pushd "%VT%\build"
call "%PT_HERE%g2_export.bat" "%OJ_REPO%\godot" > "%O%\export_call.txt" 2>&1
set "PT_RC=%ERRORLEVEL%"
popd
set "G2_LOG="
set "G2_SEEDED_PROJECT="
if not "%PT_RC%"=="0" (call "%JW%" fail "g2_export, see %O%\g2_export_log.txt" & exit /b 1)
powershell.exe -NoProfile -NonInteractive -Command "$d = Join-Path $env:VT 'build\export'; $bad = 0; foreach ($n in @('Voidsworn.exe', 'Voidsworn.console.exe', 'Voidsworn.pck')) { $f = Join-Path $d $n; if (Test-Path -LiteralPath $f -PathType Leaf) { $i = Get-Item -LiteralPath $f; $h = (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.ToLowerInvariant(); Write-Output ('SHA-256 {0}  {1} bytes  build\export\{2}' -f $h, $i.Length, $n) } else { Write-Output ('missing build\export\' + $n); $bad = 1 } }; exit $bad" > "%O%\export_sha256.txt" 2>&1
set "PT_RC=%ERRORLEVEL%"
type "%O%\export_sha256.txt" >> "%OJ_ST%"
if not "%PT_RC%"=="0" (call "%JW%" fail "promoted export is missing a file, see %O%\export_sha256.txt" & exit /b 1)
if not exist "%VT%\overnight_export" mkdir "%VT%\overnight_export"
powershell.exe -NoProfile -NonInteractive -Command "$f = Join-Path $env:VT 'overnight_export\state.txt'; $l = @(); if (Test-Path -LiteralPath $f) { $l = @([IO.File]::ReadAllLines($f) | Where-Object { $_ -notlike 'exported *' }) }; [IO.File]::WriteAllLines($f, [string[]]($l + ('exported ' + $env:PT_PIN)))" >> "%OJ_ST%" 2>&1
if errorlevel 1 (call "%JW%" fail "could not record the export in overnight_export\state.txt" & exit /b 1)
>> "%OJ_ST%" echo playtest export: build\export now built from %PT_PIN%
exit /b 0
