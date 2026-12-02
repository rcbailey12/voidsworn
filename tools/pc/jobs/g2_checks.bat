@echo off
rem G2 checks: the hull lineup (every hull flat at facing 0, top, side, three-quarter) and 20 headless bot battles.
rem Queue job: runs from Downloads\voidsworn_test\build. Output: ..\shots\g2_lineup\*.png and ..\shots\g2_bot\report.json
setlocal EnableExtensions DisableDelayedExpansion
set "ROOT=%CD%\"
set /p G=<"%ROOT%..\godot_path.txt"
set "TMO=%ROOT%tools\pc\tmo.bat"
set "OUT=%ROOT%..\shots"
if not exist "%OUT%\g2_lineup" mkdir "%OUT%\g2_lineup"
if not exist "%OUT%\g2_bot" mkdir "%OUT%\g2_bot"
set "TMO_GODOT_PROOF=1"
set "TMO_EXPECT="
if exist "%ROOT%godot\gen\v3.txt" goto lineup
set "TMO_STEP=G2 build assets"
call "%TMO%" 900 "%G%" --headless --path "%ROOT%godot" --script res://render/build_assets.gd -- --repo "%ROOT%." --hi "%ROOT%..\enginetest\assets\hi" --env "%ROOT%..\enginetest\assets\env" --max-seconds 600 > "%OUT%\g2_bot\build_assets_log.txt" 2>&1
if not "%ERRORLEVEL%"=="0" exit /b %ERRORLEVEL%
:lineup
set "TMO_STEP=G2 lineup"
set "TMO_EXPECT=%OUT%\g2_lineup\lineup_top.png;%OUT%\g2_lineup\lineup_side.png;%OUT%\g2_lineup\lineup_threequarter.png"
call "%TMO%" 1800 "%G%" --path "%ROOT%godot" --rendering-method forward_plus --resolution 2560x1440 res://scenes/battle/lineup.tscn -- --out "%OUT%\g2_lineup" > "%OUT%\g2_lineup\log.txt" 2>&1
if not "%ERRORLEVEL%"=="0" exit /b %ERRORLEVEL%
set "TMO_STEP=G2 bot battles"
set "TMO_EXPECT=%OUT%\g2_bot\report.json"
call "%TMO%" 1800 "%G%" --headless --path "%ROOT%godot" -- --bot-runs 20 --fast 40 --report "%OUT%\g2_bot\report.json" > "%OUT%\g2_bot\log.txt" 2>&1
if not "%ERRORLEVEL%"=="0" exit /b %ERRORLEVEL%
echo done
exit /b 0
