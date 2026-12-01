@echo off
rem Issue 2460: rebake the 21 recipes the fit check fixes touched (list: /mnt/project-files/board/2460/rebake_list_r3.txt),
rem through the shared ship job (docs/ship_pipeline/ship_job/README.md), one ship after another, E12 (D21_23) and its
rem variants first, stages 3 to 7 (the kits and part files changed; stages 1 and 2 outputs are kept).
rem Pinned to main 770659fe (PR 2467), round 2 (Artoo on PR 2527):
rem  - BRANCH claude/project-thread-7o167l points at exactly 770659fe, and the shared job's PIN check stops a ship right
rem    after its checkout, before the import or any stage, when the checkout is any other commit. The chain refuses to
rem    start when the shared ship_job.bat has no PIN check (refresh it from main once PR 2527 is merged).
rem  - Each ship's old out folder is renamed out_before_<time> before the run (nothing is deleted). A ship counts as PASS
rem    only when ship_job exits 0 and its out\result.txt was written after this ship started and holds commit=<pin>,
rem    "pin <pin> matches the checkout" and "done PASS".
rem Each ship uses its own JOB_DIR (opus2460_<ship>) and the GPU claim label opus2460; every out folder is for the Board
rem to relay. Summary: Downloads\voidsworn_test\opus2460\summary.txt, one line per ship, then "done PASS" or
rem "done FAILED: <ships>", then "all done". A failed ship does not stop the others; a pin failure stops the chain.
setlocal EnableExtensions
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "PIN_KEEP=770659fe2dae40320a9daa979c4f4879dee6711e"
set "PIN_BRANCH=claude/project-thread-7o167l"
set "S=%V%\opus2460"
if not exist "%S%" mkdir "%S%"
set "SUM=%S%\summary.txt"
echo opus2460 rebake, pin %PIN_KEEP% on %PIN_BRANCH%, start %DATE% %TIME% > "%SUM%"
set "BAD="
set "STOP="
findstr /c:"FAILED=pin: " "%V%\ship_job\ship_job.bat" > nul 2>&1
if errorlevel 1 set "STOP=the shared ship_job.bat has no PIN check; copy main's tools\pc\jobs\ship_job.bat there after PR 2527 merges"
if defined STOP (
  echo stopped: %STOP% >> "%SUM%"
  echo done FAILED: preflight %DATE% %TIME% >> "%SUM%"
  echo all done >> "%SUM%"
  exit /b 1
)

for %%P in (
  deathless_E12:D21_23 deathless_E12_turreted:d_harvester_t deathless_E11:D22_23 deathless_E13:D9_23
  deathless_E13_sentinel:d_scythe_s deathless_E14:D20_23 deathless_E14_guard:d_jackal_h
  corsair_A16:C19_51 corsair_A17:C15s_23 corsair_A18:C13s_23 corsair_A19:C14s_23 corsair_A20:C16s_23 corsair_KB1CC:corsair_KB1CC
  hegemony_H10:H10_23 hegemony_IM5:H4_11 hegemony_O2:O2_37 hegemony_O3:O3_11
  voidsworn_S8:V1b_r_23 voidsworn_S9O:V14_23 voidsworn_S10:V16_37 voidsworn_S11:V15_37
) do (
  if not defined STOP call :one %%P
)
if defined STOP echo stopped: %STOP% >> "%SUM%"
if defined BAD (
  echo done FAILED:%BAD% %DATE% %TIME% >> "%SUM%"
  echo all done >> "%SUM%"
  exit /b 1
)
echo done PASS %DATE% %TIME% >> "%SUM%"
echo all done >> "%SUM%"
exit /b 0

:one
for /f "tokens=1,2 delims=:" %%A in ("%1") do (set "XS=%%A" & set "XC=%%B")
set "XJ=opus2460_%XS%"
set "XO=%V%\%XJ%\out"
set "XT="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "(Get-Date).ToString('yyyyMMdd_HHmmss_fffffff')"`) do set "XT=%%T"
if not defined XT (set "BAD=%BAD% %XS%" & echo %XS% %XC% FAILED: no time stamp >> "%SUM%" & exit /b 0)
if exist "%XO%" ren "%XO%" "out_before_%XT%"
if exist "%XO%" (set "BAD=%BAD% %XS%" & echo %XS% %XC% FAILED: could not rename the old out folder >> "%SUM%" & exit /b 0)
set "XSTART="
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "[DateTime]::UtcNow.Ticks"`) do set "XSTART=%%T"
rem (Codex sol on PR 2527) no start time means no way to tell a fresh receipt from an old one: stop this ship
if not defined XSTART (set "BAD=%BAD% %XS%" & echo %XS% %XC% FAILED: no start time >> "%SUM%" & exit /b 0)
rem (Codex sol on PR 2527 at b14b765d) parse it in PowerShell from the environment, never through CMD expansion
powershell -NoProfile -Command "$v = [Int64]0; if ([Int64]::TryParse([string]$env:XSTART, [ref]$v) -and $v -gt 0) { exit 0 } else { exit 1 }"
if not "%ERRORLEVEL%"=="0" (set "BAD=%BAD% %XS%" & echo %XS% %XC% FAILED: the start time is not a positive whole number >> "%SUM%" & exit /b 0)
echo %XS% %XC% start %TIME% >> "%SUM%"
set "SHIP=%XS%" & set "CODE=%XC%" & set "BRANCH=%PIN_BRANCH%" & set "JOB_DIR=%XJ%" & set "STAGES=3_trace_hull 4_parts_kit 5_paint_bake 6_lod 7_export" & set "PC_GPU_ISSUE=opus2460" & set "PIN=%PIN_KEEP%" & set "PAINT_BASE="
call "%V%\ship_job\ship_job.bat"
set "XEL=%ERRORLEVEL%"
set "SHIP=" & set "CODE=" & set "BRANCH=" & set "JOB_DIR=" & set "STAGES=" & set "PC_GPU_ISSUE=" & set "PIN="
set "XR=%XO%\result.txt"
set "XRES=FAILED: ship_job exit %XEL%"
if "%XEL%"=="0" set "XRES=PASS"
if "%XRES%"=="PASS" powershell -NoProfile -Command "$ErrorActionPreference='Stop'; trap { exit 9 }; $r=$env:XR; if (-not (Test-Path -LiteralPath $r)) { exit 3 }; if ((Get-Item -LiteralPath $r).LastWriteTimeUtc.Ticks -le [long]$env:XSTART) { exit 4 }; $t=Get-Content -LiteralPath $r; if (-not ($t -contains ('commit=' + $env:PIN_KEEP))) { exit 5 }; if (-not ($t | Where-Object { $_ -like ('pin ' + $env:PIN_KEEP + ' matches the checkout*') })) { exit 6 }; if (-not ($t | Where-Object { $_ -like 'done PASS*' })) { exit 7 }; exit 0"
if "%XRES%"=="PASS" if not "%ERRORLEVEL%"=="0" set "XRES=FAILED: out\result.txt is missing, older than this run, or lacks the pin or done PASS (code %ERRORLEVEL%)"
echo %XS% %XC% %XRES% >> "%SUM%"
if not "%XRES%"=="PASS" set "BAD=%BAD% %XS%"
findstr /c:"done FAILED: pin: " "%XR%" > nul 2>&1
if not errorlevel 1 set "STOP=%XS%: the checkout was not %PIN_KEEP%, see %XJ%\out\result.txt"
exit /b 0
