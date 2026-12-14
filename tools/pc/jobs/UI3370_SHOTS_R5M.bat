@echo off
rem Issue 3370 run 5: battle HUD UI capture for Neon's r5 delta look (ST-3 order deck and weapon rows on the Tier 3 kit,
rem keycap pills, roomy padding, no card close footer, how-to lines only with Teaching tips on). Same steps as UI3370_SHOTS_R4.bat.
rem R5M: the same capture pinned to the merge with main after kit PR 3906 (HUD code and kit art unchanged from 906d65a9).
rem Two sets: head (a true 1920x1080 window) and head_2560x1377, each with ui_shots stills (provenance strip in a footer
rem under the frame), ui_check.txt and errors.txt. The project opens maximised (window/size/mode=2), which overrode
rem --resolution in r3; ui_shots now forces a plain window at --ui-size and logs a PASS line, and the 1080 set fails
rem this job unless ui_check's last line reads "window 1920x1080". The players' default stays maximised.
rem Made from the issue 1303 template for a helper (Opus) PC proof bat. Copy it to /mnt/project-files/board/<issue>/pc/<NAME>.bat,
rem fill the five lines marked FILL, write the steps, and send it to the Board. The Board checks only that the bat
rem calls the head (opus_job_head.bat: tools_live watchdog, exact pins, a fresh checkout or warm slot per attempt, safe ships copy with
rem the tracked-file check, throwaway Godot profiles, Ryan's options hashed before and after). Once queued, a bat is
rem never edited: a change ships under a new name.
rem Any capture script a job adds saves pictures only through res://tools/picture_provenance.gd (save_png or save_jpg with
rem the stage); a bare Image.save_png fails picture_provenance_tests on GitHub (issue 3050).
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=ui3370r5m"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=3370"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot"
rem ---- FILL 4 and 5: exact 40-character commits; OLD may be left empty for a one-commit job
set "PIN_NEW=1691d7d4c4ffa3c3e1e7630d2ed6fab3b0848a59"
set "PIN_OLD="
rem Warm checkout and shared world bakes by default. For a fresh or cold-cache proof, set the corresponding switch to 0
rem and state why in OJ_COLD_SLOT_REASON or OJ_COLD_WORLD_REASON. Use OJ_SLOT_KIND=cpu for headless-only checks.
rem Large slot files are shared read-only. A job that edits project inputs in place sets OJ_LEAN_SLOT=0 and names why
rem in OJ_PRIVATE_SLOT_REASON. Normal Godot imports can replace cached files without changing the shared bytes.
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "OJ_LEAN_SLOT=1"
set "OJ_SHARED_WORLD=1"
set "OJ_TEMPLATE_DEFAULTS=1"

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
if defined PIN_OLD call :one old %PIN_OLD%
call "%HEAD%" tail
exit /b %ERRORLEVEL%

rem ---- one pinned commit: checkout, ships, import, then the job's own steps. Every Godot start goes through job_wrap.
:one
call "%HEAD%" checkout %1 %2
call "%HEAD%" ships
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "JW_STEP=%1 import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 exit /b 1
if "%OJ_SLOTS%"=="1" if "%OJ_LEAN_SLOT%"=="1" powershell -NoProfile -ExecutionPolicy Bypass -File "%OJ_PS%" slotpayloads "%OJ_OUT%" imports "%OJ_SIDE%_ships_identity.txt" "%JW_GODOT%" >> "%OJ_ST%" 2>&1
rem ---- STEPS: the two ui_shots runs; each fails its step on a failed UI check (ui_shots exits 1).
set "JW_STEP=%1 capture 1080" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\head\ui_check.txt" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 res://scenes/battle/battle.tscn -- --ui-shots "%O%\head" --ui-size 1920x1080 > "%O%\log_1080.txt" 2>&1
findstr /c:"SCRIPT ERROR" /c:"ERROR:" "%O%\log_1080.txt" > "%O%\head\errors.txt" 2>nul
findstr /c:"(window 1920x1080," "%O%\head\ui_check.txt" > nul 2>&1
if errorlevel 1 call "%JW%" fail "1080 window"
set "JW_STEP=%1 capture 2560" & set "JW_CONTINUE=1" & set "JW_EXPECT=%O%\head_2560x1377\ui_check.txt" & call "%JW%" run 1500 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 2560x1377 res://scenes/battle/battle.tscn -- --ui-shots "%O%\head_2560x1377" --ui-size 2560x1377 > "%O%\log_2560.txt" 2>&1
findstr /c:"SCRIPT ERROR" /c:"ERROR:" "%O%\log_2560.txt" > "%O%\head_2560x1377\errors.txt" 2>nul
exit /b 0
