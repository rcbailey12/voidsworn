@echo off
rem Issue 3081 (PR 3088): game package size before and after, on ONE checkout and ONE gen folder, never replacing the
rem playable export (G2_NO_PROMOTE=1: each candidate stays in build\export-candidate-<id> for the janitor).
rem Run from the checkout root at PR 3088's head (the folder tools\pc\jobs\g2_export.bat runs from).
rem Before: main's preset AND main's export checker (Artoo on PR 3088: the new checker rejects the raw pictures the old
rem preset packs, which would stop the baseline before its smoke). After: this branch's files, strict check.
rem Logs and sizes: ..\shots\export3081\ (ships_refresh_log.txt, before_log.txt, after_log.txt, sizes.txt).
setlocal EnableExtensions
set "ROOT=%CD%\"
set "G2_NO_PROMOTE=1"
rem PR 3090 (janitor): g2_export.bat writes KEEP_3081.txt beside each candidate so the janitor leaves it; ignored before 3090.
set "G2_KEEP_ISSUE=3081"
set "OUT=%ROOT%..\shots\export3081"
if not exist "%OUT%" mkdir "%OUT%"
if not exist "%ROOT%tools\pc\jobs\g2_export.bat" (echo FAIL: run this from the checkout root & exit /b 1)
rem Run 2 (Dec 6): refresh the ship cache once with this branch's builder, so gen\damage and gen\wreck lose the stale
rem scenes no manifest row names (19 of each in run 1). Both exports then pack the same gen folder.
set /p G=<"%ROOT%..\godot_path.txt"
call "%ROOT%tools\pc\tmo.bat" 5400 "%G%" --headless --path "%ROOT%godot" --script res://render/build_assets.gd -- --ships-only > "%OUT%\ships_refresh_log.txt" 2>&1
if errorlevel 1 (echo FAIL: ship cache refresh, see ships_refresh_log.txt & exit /b 1)
findstr /c:"removed stale" /c:"A4 ship " "%OUT%\ships_refresh_log.txt"
git -C "%ROOT%." fetch -q origin main
if errorlevel 1 (echo FAIL: git fetch main & exit /b 1)
git -C "%ROOT%." checkout origin/main -- godot/export_presets.cfg godot/main/export_ship_check.gd
if errorlevel 1 (echo FAIL: could not take main's preset and checker & exit /b 1)
set "G2_LOG=%OUT%\before_log.txt"
call "%ROOT%tools\pc\jobs\g2_export.bat"
set "BEFORE_RC=%ERRORLEVEL%"
git -C "%ROOT%." checkout HEAD -- godot/export_presets.cfg godot/main/export_ship_check.gd
if errorlevel 1 (echo FAIL: could not restore the branch preset and checker & exit /b 1)
set "G2_LOG=%OUT%\after_log.txt"
call "%ROOT%tools\pc\jobs\g2_export.bat"
set "AFTER_RC=%ERRORLEVEL%"
findstr /c:"pck bytes" "%OUT%\before_log.txt" "%OUT%\after_log.txt" > "%OUT%\sizes.txt"
echo before exit %BEFORE_RC%, after exit %AFTER_RC% >> "%OUT%\sizes.txt"
type "%OUT%\sizes.txt"
if not "%BEFORE_RC%"=="0" exit /b 1
if not "%AFTER_RC%"=="0" exit /b 1
exit /b 0
