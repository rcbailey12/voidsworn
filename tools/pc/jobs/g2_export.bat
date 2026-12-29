@echo off
rem Windows build of Voidsworn (Godot): writes build\export\Voidsworn.exe, its companions and a log.
rem Queue job from Downloads\voidsworn_test\build. Downloads the Godot export templates once (about 1 GB) if missing.
rem After this, play_godot.bat runs the exported game.
rem Build and check a separate candidate before replacing the whole live export folder.
rem Optional first argument: the project folder (default godot).
setlocal EnableExtensions DisableDelayedExpansion
set "ROOT=%CD%\"
set /p G=<"%ROOT%..\godot_path.txt"
set "TMO=%ROOT%tools\pc\tmo.bat"
set "LOG=%ROOT%..\shots\g2_export_log.txt"
rem Issue 3081 (Artoo on PR 3088): G2_LOG names another log, so two comparison exports keep both receipts.
if defined G2_LOG set "LOG=%G2_LOG%"
set "PROJ=%ROOT%godot"
if not "%~1"=="" set "PROJ=%ROOT%%~1"
rem Issue 1663: the overnight export passes its checkout's full path (C:\...).
rem Issue 1739: the substring test sits on its own line after a goto. With no argument, cmd reads a substring of an
rem undefined variable as text and the line no longer parses, which ended the whole job before its first log line.
set "G2_ARG=%~1"
if not defined G2_ARG goto g2_arg_done
if "%G2_ARG:~1,1%"==":" set "PROJ=%~f1"
:g2_arg_done
set "TPL=%APPDATA%\Godot\export_templates\4.7.2.stable"
echo export %date% %time% from "%PROJ%" > "%LOG%"
rem A stopped install may have left just one template. Keep warm exports offline.
set "TPL_NAMES=windows_release_x86_64.exe windows_release_x86_64_console.exe"
for %%T in (%TPL_NAMES%) do (
  if not exist "%TPL%\%%T" goto g2_install_templates
  for %%F in ("%TPL%\%%T") do if "%%~zF"=="0" goto g2_install_templates
)
goto g2_templates_ready
:g2_install_templates
powershell -NoProfile -NonInteractive -Command ^
  "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue';" ^
  "$names=$env:TPL_NAMES.Split(' '); Write-Output 'downloading export templates';" ^
  "$id = [guid]::NewGuid().ToString('N'); $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gd_tpl-' + $id);" ^
  "$null = New-Item -ItemType Directory -Path $tmp; try {" ^
  "  $archive = Join-Path $tmp 'templates.zip'; $asset='Godot_v4.7.2-stable_export_templates.tpz';" ^
  "  $release = Invoke-RestMethod -UseBasicParsing -Uri 'https://api.github.com/repos/godotengine/godot-builds/releases/tags/4.7.2-stable';" ^
  "  $match = @($release.assets | Where-Object { $_.name -ceq $asset });" ^
  "  if ($match.Count -ne 1 -or $match[0].digest -notmatch '^sha256:[0-9a-f]{64}$') { throw 'missing release SHA-256' };" ^
  "  Invoke-WebRequest -UseBasicParsing -Uri ('https://github.com/godotengine/godot-builds/releases/download/4.7.2-stable/' + $asset) -OutFile $archive;" ^
  "  if ('sha256:' + (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $match[0].digest) { throw 'export template SHA-256 mismatch' };" ^
  "  Add-Type -AssemblyName System.IO.Compression.FileSystem; $zip=[IO.Compression.ZipFile]::OpenRead($archive);" ^
  "  try { foreach ($name in $names) { $entry=$zip.GetEntry('templates/' + $name);" ^
  "    if (!$entry) { $entry=$zip.GetEntry('templates\' + $name) }; if (!$entry -or !$entry.Length) { throw ('missing template ' + $name) };" ^
  "    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $tmp $name))" ^
  "  } } finally { $zip.Dispose() };" ^
  "  $null=[IO.Directory]::CreateDirectory($env:TPL); foreach ($name in $names) {" ^
  "    $dest=Join-Path $env:TPL $name; $stage=$dest + '.' + $id + '.tmp';" ^
  "    try { [IO.File]::Copy((Join-Path $tmp $name),$stage);" ^
  "      try { [IO.File]::Move($stage,$dest) } catch [IO.IOException] {" ^
  "        if (![IO.File]::Exists($dest)) { throw }; [IO.File]::Replace($stage,$dest,[NullString]::Value) }" ^
  "    } finally { [IO.File]::Delete($stage) }" ^
  "  }" ^
  "} finally { Remove-Item -LiteralPath $tmp -Recurse -Force }" >> "%LOG%" 2>&1
if errorlevel 1 (echo FAIL: export template install failed >> "%LOG%" & exit /b 1)
:g2_templates_ready
rem Issue 4458 (playtest 9 note_016): an old grain map drawn at today's tile size reads as blotches on the plating, so every
rem assets\ships\detail png must match the committed one byte for byte. The exported checkout's own commit decides: a synced
rem build\godot can be older, and a paired control side may differ on purpose. A project outside git (build\godot itself)
rem is checked against the repo beside this file or the current folder, then the PC's shared mirror. No repo is a failure.
rem It runs before build_assets.gd, which bakes these maps into gen, so a stale one can never reach the built ships either.
set "G2_DETAIL_HELPER=%~dp0exe3055_ships_snapshot.ps1"
set "G2_DETAIL_REPO="
for %%R in ("%PROJ%\.." "%~dp0..\..\.." "%ROOT%.") do if not defined G2_DETAIL_REPO if exist "%%~fR\.git" set "G2_DETAIL_REPO=%%~fR"
if not defined G2_DETAIL_REPO if exist "%ROOT%..\repo-mirror.git\HEAD" set "G2_DETAIL_REPO=%ROOT%..\repo-mirror.git"
if not defined G2_DETAIL_REPO (echo FAIL: no repo found to check the ship detail maps against >> "%LOG%" & goto failed)
echo checking ship detail maps against "%G2_DETAIL_REPO%" >> "%LOG%"
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $t = Join-Path ([IO.Path]::GetTempPath()) ('voidsworn-detail-' + [guid]::NewGuid()); $null = [IO.Directory]::CreateDirectory($t);" ^
  "try { git -C $env:G2_DETAIL_REPO archive --format=zip -o (Join-Path $t 'maps.zip') 'HEAD:godot/assets/ships/detail';" ^
  "  if ($LASTEXITCODE -ne 0) { throw 'git could not read the committed ship detail maps' };" ^
  "  Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $t 'maps.zip'), (Join-Path $t 'maps'));" ^
  "  & $env:G2_DETAIL_HELPER -Action detail -Destination $env:PROJ -RepoDetail (Join-Path $t 'maps')" ^
  "} finally { Remove-Item -LiteralPath $t -Recurse -Force }" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" (echo FAIL: ship detail maps are stale, missing or could not be checked, see above; nothing was exported >> "%LOG%" & goto failed)
rem The old text marker can survive a partial refresh, and installed ships can update in place.
rem Require both v3.txt and manifest.json, and always run build_assets.gd when assets\ships\manifest.json exists so source stamps are checked.
set "G2_REBUILD="
if not exist "%PROJ%\gen\v3.txt" set "G2_REBUILD=1"
if not exist "%PROJ%\gen\manifest.json" set "G2_REBUILD=1"
if exist "%PROJ%\assets\ships\manifest.json" set "G2_REBUILD=1"
if defined G2_REBUILD goto do_rebuild
call :generation_ready
if not "%ERRORLEVEL%"=="0" set "G2_REBUILD=1"
:do_rebuild
if not defined G2_REBUILD goto skip_rebuild
rem Exit 2 means build_assets.gd saved partial progress. Resume in the same project.
set "G2_REBUILD_LIMIT=8"
set "G2_REBUILD_SLICE=0"
:rebuild_slice
set /a G2_REBUILD_SLICE+=1
>> "%LOG%" echo build_assets.gd slice %G2_REBUILD_SLICE% of %G2_REBUILD_LIMIT%
call "%TMO%" 900 "%G%" --headless --path "%PROJ%" --script res://render/build_assets.gd -- --repo "%ROOT%." --hi "%ROOT%..\enginetest\assets\hi" --env "%ROOT%..\enginetest\assets\env" --max-seconds 600 >> "%LOG%" 2>&1
set "G2_REBUILD_RC=%ERRORLEVEL%"
if "%G2_REBUILD_RC%"=="2" if %G2_REBUILD_SLICE% lss %G2_REBUILD_LIMIT% goto rebuild_slice
if "%G2_REBUILD_RC%"=="2" echo FAIL: asset build still incomplete after %G2_REBUILD_SLICE% slices >> "%LOG%"
if not "%G2_REBUILD_RC%"=="0" goto failed
if not exist "%PROJ%\gen\v3.txt" goto failed
if not exist "%PROJ%\gen\manifest.json" goto failed
call :generation_ready
if not "%ERRORLEVEL%"=="0" goto failed
:skip_rebuild
rem Issue 3398 / 4101: seed eligible cold export checkouts read-only from slots\shared_godot before --import,
rem falling back cleanly to cold --import if the shared seed is missing, stale or corrupt.
if "%G2_SHARED_IMPORT%"=="0" goto skip_shared_seed
rem Issue 4359: playtest_export has already seeded and imported this exact project folder, so do not check it all again.
if defined G2_SEEDED_PROJECT if /i "%G2_SEEDED_PROJECT%"=="%PROJ%" (echo shared Godot seed: skipped, the caller already seeded and imported this checkout >> "%LOG%" & goto skip_shared_seed)
set "G2_SHARED_HELPER=%~dp0..\shared_godot_import.ps1"
if not exist "%G2_SHARED_HELPER%" goto skip_shared_seed
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; . $env:G2_SHARED_HELPER;" ^
  "$rootDir = if ($env:ROOT) { $env:ROOT.TrimEnd('\','/') } else { '' };" ^
  "$pcRoot = if ($env:G2_SHARED_ROOT) { $env:G2_SHARED_ROOT } elseif ($rootDir) { [IO.Path]::GetDirectoryName($rootDir) } else { '' };" ^
  "if ($pcRoot -and (Test-Path -LiteralPath $pcRoot -PathType Container)) { $r = Invoke-SharedExportImportSeed $pcRoot $env:PROJ $env:G '--headless --import'; foreach ($l in @($r.Lines)) { Write-Output $l } }" >> "%LOG%" 2>&1
:skip_shared_seed
echo importing >> "%LOG%"
set "TMO_SHARED_IMPORT="
rem Issue 4359: without a donor this is the whole cold import, which took over 51 minutes. The same limit as playtest_export.
call "%TMO%" 5400 "%G%" --headless --path "%PROJ%" --import >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
set "BUILD_ID="
for /f %%I in ('powershell -NoProfile -Command "[guid]::NewGuid().ToString()"') do set "BUILD_ID=%%I"
if not defined BUILD_ID goto failed
set "LIVE_EXPORT=%ROOT%export"
set "CANDIDATE_EXPORT=%ROOT%export-candidate-%BUILD_ID%"
set "BACKUP_EXPORT=%ROOT%export-previous-%BUILD_ID%"
mkdir "%CANDIDATE_EXPORT%" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
rem Issue 3076: a candidate kept as evidence (set G2_KEEP_ISSUE=<issue number>) gets a KEEP note, so no cleanup
rem removes it while that issue is open. The redirect comes first so a final digit is never read as a handle.
if defined G2_KEEP_ISSUE (>"%CANDIDATE_EXPORT%\KEEP_%G2_KEEP_ISSUE%.txt" echo held as evidence for issue #%G2_KEEP_ISSUE%)
echo exporting >> "%LOG%"
set "PC_GODOT_EXPORT_TEMPLATES=%TPL%"
rem Issue 3081 / 4101: real exports use Vulkan so ShaderBakerExportPlugin bakes .vulkan.cache blobs.
rem Set G2_EXPORT_HEADLESS=1 only for headless fixtures that cannot open a Vulkan device.
if "%G2_EXPORT_HEADLESS%"=="1" goto export_headless
set "PC_GPU_MODE=shared"
set "PC_GPU_SHARED_WHY=Vulkan shader baker export"
if not defined PC_GPU_ISSUE if not defined JOB_DIR set "PC_GPU_ISSUE=3081"
call "%TMO%" 1800 "%G%" --rendering-driver vulkan --path "%PROJ%" --export-release "Windows Desktop" "%CANDIDATE_EXPORT%\Voidsworn.exe" >> "%LOG%" 2>&1
set "G2_EXPORT_RC=%ERRORLEVEL%"
set "PC_GPU_MODE="
set "PC_GPU_SHARED_WHY="
goto export_done
:export_headless
call "%TMO%" 1800 "%G%" --headless --path "%PROJ%" --export-release "Windows Desktop" "%CANDIDATE_EXPORT%\Voidsworn.exe" >> "%LOG%" 2>&1
set "G2_EXPORT_RC=%ERRORLEVEL%"
:export_done
if not "%G2_EXPORT_RC%"=="0" goto failed
for %%F in (Voidsworn.exe Voidsworn.console.exe Voidsworn.pck) do if not exist "%CANDIDATE_EXPORT%\%%F" goto failed
copy /y "%~dp0..\Play_Voidsworn.bat" "%CANDIDATE_EXPORT%\Play_Voidsworn.bat" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
copy /y "%~dp0..\Play_Voidsworn_Safe.bat" "%CANDIDATE_EXPORT%\Play_Voidsworn_Safe.bat" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
rem issue 3081: the package size goes in the log, so two exports compare by their logs alone
for %%F in ("%CANDIDATE_EXPORT%\Voidsworn.pck") do echo pck bytes %%~zF >> "%LOG%"
set "SHOTS=%ROOT%..\shots"
rem what is in the package: no test folders, the real campaign UI, fx, story and music player, HUD art, faces and fonts.
rem Issue 4287: a resource the package lost is only an ERROR line. Godot plays on with the piece missing and can still
rem exit 0, so this check and the smoke below also read their own output for it, and for script and parse errors.
set "CHECK_OUT=%SHOTS%\g2_export_check_output_%BUILD_ID%.txt"
call "%TMO%" 300 "%CANDIDATE_EXPORT%\Voidsworn.console.exe" --headless -- --check-export > "%CHECK_OUT%" 2>&1
set "CHECK_RC=%ERRORLEVEL%"
set "CHECK_READ=0"
set "CHECK_OK=0"
rem findstr answers 1 for a file with no such line and also for a file it cannot open; only type tells the two apart
type "%CHECK_OUT%" >> "%LOG%" && set "CHECK_READ=1"
findstr /l /c:"Failed loading resource" /c:"SCRIPT ERROR:" /c:"Parse Error:" "%CHECK_OUT%" >nul 2>&1
if "%ERRORLEVEL%"=="1" if "%CHECK_READ%"=="1" set "CHECK_OK=1"
if exist "%CHECK_OUT%" move /y "%CHECK_OUT%" "%SHOTS%\g2_export_check_output.txt" >nul
if not "%CHECK_RC%"=="0" goto failed
if not "%CHECK_OK%"=="1" (echo FAIL: the package check printed a load or script error, or its output could not be read, see above and shots\g2_export_check_output.txt >> "%LOG%" & goto failed)
echo package check output: no load or script errors >> "%LOG%"
rem A headless smoke of the exported build runs 2 bot campaigns. Its exit code alone is not proof (issue 1365, Nov 20:
rem a parse error ran no battle, exited 0, and the previous run's report was still on disk), so the report must be new
rem and show 2 runs with no errors or softlocks, and the smoke output must hold no load, script or parse error.
rem The report and output are named by this candidate's id, so a second export at the same time never shares them;
rem the gate reads only these, and the fixed-name copies after it are for people.
set "SMOKE_REPORT=%SHOTS%\g2_export_smoke_%BUILD_ID%.json"
set "SMOKE_OUT=%SHOTS%\g2_export_smoke_output_%BUILD_ID%.txt"
set "SMOKE_OK=0"
set "SMOKE_START="
for /f %%T in ('powershell -NoProfile -Command "[DateTime]::UtcNow.Ticks"') do set "SMOKE_START=%%T"
if not defined SMOKE_START goto failed
rem Issue 3256: seed 1000 was still playing battle 9 at the old 600 s cap. Allow 1800 s per campaign,
rem matching the dedicated PC smoke job. The outer limit allows both full budgets plus startup and shutdown.
rem Keep the battle's 60 s no-progress check and tmo's 300 s output-idle check unchanged.
call "%TMO%" 4000 "%CANDIDATE_EXPORT%\Voidsworn.console.exe" --headless -- --bot-runs 2 --fast 40 --report "%SMOKE_REPORT%" --run-timeout 1800 > "%SMOKE_OUT%" 2>&1
set "SMOKE_RC=%ERRORLEVEL%"
type "%SMOKE_OUT%" >> "%LOG%"
if not "%SMOKE_RC%"=="0" goto smoke_done
powershell -NoProfile -Command ^
  "$r = $env:SMOKE_REPORT; $f = Get-Item -LiteralPath $r -ErrorAction SilentlyContinue;" ^
  "if (-not $f) { Write-Output 'FAIL: the smoke wrote no report'; exit 1 };" ^
  "if ($f.LastWriteTimeUtc.Ticks -lt [long]$env:SMOKE_START) { Write-Output 'FAIL: the smoke report is older than this run'; exit 1 };" ^
  "try { $j = Get-Content -LiteralPath $r -Raw | ConvertFrom-Json } catch { Write-Output 'FAIL: the smoke report is not JSON'; exit 1 };" ^
  "$runs = @($j.runs).Count; if ($runs -ne 2 -or $j.errors -ne 0 -or $j.softlocks -ne 0) { Write-Output ('FAIL: smoke report has {0} runs, {1} errors, {2} softlocks (want 2, 0, 0)' -f $runs, $j.errors, $j.softlocks); exit 1 };" ^
  "try { $bad = @(Select-String -ErrorAction Stop -LiteralPath $env:SMOKE_OUT -CaseSensitive -Pattern '^\s*(?:\x1b\[[0-9;]*m)*(?:SCRIPT ERROR|(?:ERROR:\s*)?Parse Error):|Failed loading resource') } catch { Write-Output ('FAIL: smoke output could not be read: ' + $_.Exception.Message); exit 1 };" ^
  "if ($bad.Count) { Write-Output ('FAIL: smoke output has a load or script error: ' + $bad[0].Line.Trim()); exit 1 };" ^
  "Write-Output 'smoke report checked: 2 runs, 0 errors, 0 softlocks, no load or script errors'" >> "%LOG%" 2>&1
if "%ERRORLEVEL%"=="0" set "SMOKE_OK=1"
:smoke_done
rem the latest smoke under fixed names for people (no report this run: the old copy goes, so none is mistaken for it)
if exist "%SMOKE_REPORT%" (move /y "%SMOKE_REPORT%" "%SHOTS%\g2_export_smoke.json" >nul) else (if exist "%SHOTS%\g2_export_smoke.json" del /f /q "%SHOTS%\g2_export_smoke.json")
if exist "%SMOKE_OUT%" move /y "%SMOKE_OUT%" "%SHOTS%\g2_export_smoke_output.txt" >nul
if not "%SMOKE_OK%"=="1" goto failed
rem Issue 3055: G2_EXPORT_TO names a new folder for a test build that must not replace build\export (Ryan's exe). After
rem the same export, check and smoke, the candidate moves there and nothing is promoted; a folder already there fails.
rem G2_NO_PROMOTE=1 (issue 3081, Artoo on PR 3088) is the same switch without a folder: the checked candidate stays in
rem build\export-candidate-<id> for the janitor. Neither replaces the playable export; both print G2_CANDIDATE=.
if not defined G2_EXPORT_TO goto g2_to_done
if exist "%G2_EXPORT_TO%" goto export_to_exists
move "%CANDIDATE_EXPORT%" "%G2_EXPORT_TO%" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
echo OK, not promoted: %G2_EXPORT_TO%\Voidsworn.exe >> "%LOG%"
echo G2_CANDIDATE=%G2_EXPORT_TO%
call :publish_donor
exit /b 0
:g2_to_done
if "%G2_NO_PROMOTE%"=="1" goto keep_candidate
rem Issue 1663: the overnight export never replaces the live folder while the game runs (Ryan playing it).
if not "%G2_PROMOTE_ONLY_IDLE%"=="1" goto promote
tasklist /fo csv /nh 2>nul | findstr /i /c:"\"Voidsworn.exe\"" /c:"\"Voidsworn.console.exe\"" >nul
if not errorlevel 1 (set "G2_HELD=Voidsworn is running" & goto held_candidate)
rem Issue 1663 (Artoo on PR 1733): the overnight job's gates again, just before the live folder is replaced. If they no
rem longer hold, the checked build stays a candidate and the live export stays as it was.
if not defined G2_PROMOTE_CHECK goto promote
powershell -NoProfile -ExecutionPolicy Bypass -File "%G2_PROMOTE_CHECK%" -Check promote >> "%LOG%" 2>&1
set "PROMOTE_RC=%ERRORLEVEL%"
if "%PROMOTE_RC%"=="3" (set "G2_HELD=the overnight gates no longer hold" & goto held_candidate)
if not "%PROMOTE_RC%"=="0" (echo FAIL: the overnight gate check did not run >> "%LOG%" & exit /b 1)
:promote
rem Keep the old folder intact. Roll it back if the second same-volume move fails.
powershell -NoProfile -Command ^
  "$ErrorActionPreference = 'Stop'; $live = $env:LIVE_EXPORT; $backup = $env:BACKUP_EXPORT; $saved = $false;" ^
  "$lock = [IO.File]::Open(($live + '-promote.lock'), 'OpenOrCreate', 'ReadWrite', 'None');" ^
  "try { if ([IO.Directory]::Exists($live)) { [IO.Directory]::Move($live, $backup); $saved = $true };" ^
  "      try { [IO.Directory]::Move($env:CANDIDATE_EXPORT, $live) } catch { if ($saved) { [IO.Directory]::Move($backup, $live) }; throw }" ^
  "} finally { $lock.Dispose() }" >> "%LOG%" 2>&1
if not "%ERRORLEVEL%"=="0" goto failed
echo OK: %LIVE_EXPORT%\Voidsworn.exe >> "%LOG%"
rem Issue 3076: old export-candidate-* folders and all but the newest export-previous-* go now (KEEP_*.txt naming an open
rem issue keeps a folder); the janitor logs each removal with its size. Its result never changes this job's.
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0..\janitor.ps1" --after-export "%ROOT%." "export-candidate-%BUILD_ID%" >> "%LOG%" 2>&1
call :publish_donor
exit /b 0

:export_to_exists
echo FAIL: %G2_EXPORT_TO% already exists, so the candidate stays in %CANDIDATE_EXPORT% >> "%LOG%"
exit /b 1

:keep_candidate
echo OK: candidate checked and kept in %CANDIDATE_EXPORT%; the live export was not replaced >> "%LOG%"
echo G2_CANDIDATE=%CANDIDATE_EXPORT%
call :publish_donor
exit /b 0

rem Issue 4359: the build passed every check and only its promotion is held back. Exit 3 tells that apart from a failure.
:held_candidate
echo CANDIDATE: %G2_HELD%, so the live export was not replaced; the candidate stays in %CANDIDATE_EXPORT% >> "%LOG%"
echo G2_HELD=%G2_HELD%
echo G2_CANDIDATE=%CANDIDATE_EXPORT%
call :publish_donor
exit /b 3

rem Issue 4359: every end that passed saves this checkout's finished import to slots\shared_godot, so the next export of
rem matching files starts warm. It runs after the export is in place, at low priority, and its result is only logged.
:publish_donor
if "%G2_SHARED_IMPORT%"=="0" exit /b 0
set "G2_SHARED_HELPER=%~dp0..\shared_godot_import.ps1"
if not exist "%G2_SHARED_HELPER%" exit /b 0
powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch { Write-Output 'shared Godot donor: running at normal priority' };" ^
  ". $env:G2_SHARED_HELPER; $rootDir = if ($env:ROOT) { $env:ROOT.TrimEnd('\','/') } else { '' };" ^
  "$pcRoot = if ($env:G2_SHARED_ROOT) { $env:G2_SHARED_ROOT } elseif ($rootDir) { [IO.Path]::GetDirectoryName($rootDir) } else { '' };" ^
  "if ($pcRoot -and (Test-Path -LiteralPath $pcRoot -PathType Container)) { $r = Publish-SharedExportDonor $pcRoot $env:PROJ $env:G '--headless --import'; foreach ($l in @($r.Lines)) { Write-Output $l } }" >> "%LOG%" 2>&1
exit /b 0

:failed
echo FAIL: an export, check or promotion step failed (see above); no candidate was published. >> "%LOG%"
exit /b 1

:generation_ready
powershell -NoProfile -Command ^
  "$ErrorActionPreference='Stop'; $m=Get-Content -Raw -LiteralPath (Join-Path $env:PROJ 'gen\manifest.json') | ConvertFrom-Json;" ^
  "if ($m.complete -isnot [bool] -or !$m.complete -or $m.version -ne 3 -or $m.PSObject.Properties['next_ship'] -or $m.ships -isnot [pscustomobject] -or !$m.ships.PSObject.Properties.Name) { Write-Output 'Incomplete asset generation'; exit 1 }" >> "%LOG%" 2>&1
exit /b %errorlevel%
