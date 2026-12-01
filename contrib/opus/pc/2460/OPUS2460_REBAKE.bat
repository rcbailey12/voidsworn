@echo off
rem Issue 2460: rebake the 21 recipes the fit check fixes touched (list: /mnt/project-files/board/2460/rebake_list_r3.txt),
rem through the shared ship job (docs/ship_pipeline/ship_job/README.md), one ship after another, E12 (D21_23) and its
rem variants first. Pinned to main 770659fe (PR 2467): BRANCH is opus/issue-2460, which is 770659fe plus this folder only,
rem and after each ship the clone is checked to differ from 770659fe in contrib/opus/pc/2460 alone, else the chain stops.
rem Each ship uses its own JOB_DIR (opus2460_<ship>) and the shared job's GPU claim (PC_GPU_ISSUE=opus2460); every out
rem folder is for the Board to relay. Stages 3 to 7 (the kits and part files changed; stages 1 and 2 outputs are kept).
rem The summary is Downloads\voidsworn_test\opus2460\summary.txt: one line per ship, then "done PASS" or
rem "done FAILED: <ships>", then "all done". A failed ship does not stop the others. Deletes nothing.
setlocal EnableExtensions
set "V=%USERPROFILE%\Downloads\voidsworn_test"
set "PIN=770659fe2dae40320a9daa979c4f4879dee6711e"
set "S=%V%\opus2460"
if not exist "%S%" mkdir "%S%"
set "SUM=%S%\summary.txt"
echo opus2460 rebake, pin %PIN%, start %DATE% %TIME% > "%SUM%"
set "BAD="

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
echo %XS% %XC% start %TIME% >> "%SUM%"
set "SHIP=%XS%" & set "CODE=%XC%" & set "BRANCH=opus/issue-2460" & set "JOB_DIR=%XJ%" & set "STAGES=3_trace_hull 4_parts_kit 5_paint_bake 6_lod 7_export" & set "PC_GPU_ISSUE=opus2460"
call "%V%\ship_job\ship_job.bat"
set "R=%V%\%XJ%\out\result.txt"
set "LAST="
if exist "%R%" for /f "usebackq delims=" %%L in (`findstr /b /c:"done " "%R%"`) do set "LAST=%%L"
echo %XS% %XC% %LAST% >> "%SUM%"
if not "%LAST:~0,9%"=="done PASS" set "BAD=%BAD% %XS%"
rem the pin: this ship's clone must be 770659fe plus contrib/opus/pc/2460 only
git -C "%V%\%XJ%\repo" merge-base --is-ancestor %PIN% HEAD > nul 2>&1
if errorlevel 1 (set "STOP=%XS% clone is not built on %PIN%" & set "BAD=%BAD% %XS%_pin" & exit /b 0)
git -C "%V%\%XJ%\repo" diff --name-only %PIN% HEAD -- . ":(exclude)contrib/opus/pc/2460" > "%S%\pin_%XS%.txt" 2>&1
for %%Z in ("%S%\pin_%XS%.txt") do if %%~zZ GTR 0 (set "STOP=%XS% clone differs from %PIN% outside contrib\opus\pc\2460, see pin_%XS%.txt" & set "BAD=%BAD% %XS%_pin")
exit /b 0
