@echo off
rem Issue 3809, the campaign map D2 left column: the real-hull pictures for Neon and Ryan, labelled "map D2 r1, in game",
rem at 1920x1080 and 2560x1377 (normal, fleet hidden, Hunter callout), from res://ui/campaign/test/map_d2_shots.gd.
rem Started (not called) by a tiny queue job, in its own window, so the queue stays free.
rem Everything it writes is under Downloads\voidsworn_test\ui_rollout\map3809\ : its own clone (repo) and its output
rem (the folder named by the first argument, r1 when none). The branch is the second argument
rem (claude/project-thread-2eef99 when none; pass main after the PR merges). It reads the shared PC build (build\godot,
rem else audit2\repo\godot; UI_SHIPS overrides) for gen, ships and the import cache, and only copies from it.
rem It deletes nothing. Steps run through job_wrap.bat from tools_live (GPU claim per capture, R293); it always ends by
rem writing done.txt: PASS or FAILED: <steps>. The exit code is 0 only on PASS.
setlocal enabledelayedexpansion
set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "U=%VT%\ui_rollout\map3809"
set "R=%U%\repo"
set "O=%U%\r1"
if not "%~1"=="" set "O=%U%\%~1"
set "BR=claude/project-thread-2eef99"
if not "%~2"=="" set "BR=%~2"
set "SRC=%UI_SHIPS%"
if "%SRC%"=="" if exist "%VT%\build\godot\gen" set "SRC=%VT%\build\godot"
if "%SRC%"=="" set "SRC=%VT%\audit2\repo\godot"
if not exist "%O%" mkdir "%O%"
echo start %date% %time% > "%O%\status.txt"
if not defined PC_GPU_ISSUE set "PC_GPU_ISSUE=map3809_d2"
set "JW=%~dp0..\job_wrap.bat"
if exist "%VT%\tools_live\current.txt" for /f "usebackq delims=" %%V in ("%VT%\tools_live\current.txt") do if exist "%VT%\tools_live\%%V\pc\job_wrap.bat" set "JW=%VT%\tools_live\%%V\pc\job_wrap.bat"
call "%JW%" init "%O%" "%PC_GPU_ISSUE%" "godot"
if errorlevel 1 exit /b %ERRORLEVEL%
set "GD=%JW_GODOT%"
rem ---- the clone: fresh, or fetch and check out the branch
if not exist "%R%\.git" (set "JW_STEP=clone" & call "%JW%" run 1800 git -c core.autocrlf=false clone https://github.com/rcbailey12/voidsworn "%R%" > "%O%\git.txt" 2>&1)
set "JW_STEP=fetch" & call "%JW%" run 600 git -C "%R%" -c core.autocrlf=false fetch origin %BR% >> "%O%\git.txt" 2>&1
set "JW_STEP=checkout" & call "%JW%" run 600 git -C "%R%" -c core.autocrlf=false checkout -f -B map3809 FETCH_HEAD >> "%O%\git.txt" 2>&1
git -C "%R%" log -1 --format=%%H > "%O%\commit.txt" 2>&1
if not exist "%R%\godot\project.godot" (echo CLONE FAILED >> "%O%\status.txt" & call "%JW%" fail "clone" & goto finish)
rem ---- the PC-built folders a fresh clone lacks (copy only)
if not exist "%R%\godot\.godot" call "%JW%" copy "%SRC%\.godot" "%R%\godot\.godot" "%O%\cache_copy.txt"
call "%JW%" copy "%SRC%\assets\ships" "%R%\godot\assets\ships" "%O%\ships_copy.txt" new
call "%JW%" copy "%SRC%\gen" "%R%\godot\gen" "%O%\gen_copy.txt" new
set "JW_STEP=import" & call "%JW%" run 1800 "%GD%" --headless --path "%R%\godot" --import > "%O%\import.txt" 2>&1
echo import done %date% %time% >> "%O%\status.txt"
rem ---- the headless check CI runs, on the PC build (real hulls in the map)
set "JW_STEP=map d2 check" & set "JW_CONTINUE=1" & call "%JW%" run 600 "%GD%" --headless --path "%R%\godot" --script res://ui/campaign/test/campaign_map_d2_3809_check.gd > "%O%\check.txt" 2>&1
rem ---- the captures (windowed override in this clone only; the project opens maximised otherwise)
(echo [display]& echo window/size/mode=0)> "%R%\godot\override.cfg"
for %%S in (1920x1080 2560x1377) do (
  set "JW_STEP=capture %%S" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\shots" & call "%JW%" run 1500 "%GD%" --path "%R%\godot" --rendering-method forward_plus --windowed --resolution %%S --script res://ui/campaign/test/map_d2_shots.gd -- "%O%\shots" %%S > "%O%\log_%%S.txt" 2>&1
  echo %%S done !date! !time! >> "%O%\status.txt"
  rem all three fresh pictures for this size, or the job fails (the script also exits 1 on a missing or wrong-size one)
  for %%P in (normal fleet_hidden nemesis) do if not exist "%O%\shots\map_d2_r1_%%S_%%P.png" (echo MISSING map_d2_r1_%%S_%%P.png >> "%O%\status.txt" & call "%JW%" fail "missing %%S %%P")
)
:finish
call "%JW%" end
endlocal & exit /b %ERRORLEVEL%
