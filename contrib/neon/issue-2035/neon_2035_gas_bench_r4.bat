@echo off
rem Issue 2035 (AAA item 9, run 4 / GAS5): before/after PC look bench and 12.5 ms gate for nebula and ion storm hexes.
rem Queue on Ryan's PC only after CI checks are green and review passes at PIN_NEW (RULEBOOK 3.12, R407).
rem Produces four Ryan-ready <= 720 px comparison sheets (N2035_NEB_C170, N2035_NEB_C26,
rem N2035_STORM_C170, N2035_STORM_C26) plus solo 1080p/4K frame-time gate JSONs.
setlocal EnableExtensions
set "JOB=neon2035gas5"
set "LABEL=2035"
set "TOOLS=godot pil"
rem Artoo (Nov 28, 0d05c1d8): no default pin. The Board passes the reviewed PR head; an old default measured the wrong
rem revision and its helper had no --check-gate. PIN_OLD is main at the opus/issue-2035 integration (Nov 29).
set "PIN_NEW=%~1"
if not defined PIN_NEW (echo Usage: neon_2035_gas_bench_r4.bat REVIEWED_40_CHARACTER_SHA & exit /b 2)
rem A 40-class findstr pattern runs out of memory on Windows; check the length by substring, then the hex by one class.
if not "%PIN_NEW:~40%"=="" (echo FAILED: PIN_NEW must be a full 40-character commit & exit /b 2)
if "%PIN_NEW:~39,1%"=="" (echo FAILED: PIN_NEW must be a full 40-character commit & exit /b 2)
echo %PIN_NEW%| findstr /r /x "[0-9a-f]*" > nul || (echo FAILED: PIN_NEW must be a full 40-character commit & exit /b 2)
set "PIN_OLD=63feb8fb6149ca3dc85c6535f78ac5348e673df0"
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"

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

set "GOFILE=%VT%\gpu_go.txt"
set "T2035=%OJ_OUT%\tools_2035"
if not exist "%T2035%" mkdir "%T2035%"

set "ARM_ERR=0"
call :run_arm new %PIN_NEW%
if errorlevel 1 set "ARM_ERR=1"
call :run_arm old %PIN_OLD%
if errorlevel 1 set "ARM_ERR=1"
call :compose_sheets
if errorlevel 1 set "ARM_ERR=1"
call "%HEAD%" tail
set "TAIL_ERR=%ERRORLEVEL%"
if not "%ARM_ERR%"=="0" exit /b %ARM_ERR%
exit /b %TAIL_ERR%

:run_arm
set "ARM=%~1"
set "PIN=%~2"
call "%HEAD%" checkout %ARM% %PIN%
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\out_%ARM%"
if not exist "%O%" mkdir "%O%"
if not exist "%O%\timing_nebula" mkdir "%O%\timing_nebula"
if not exist "%O%\timing_storm" mkdir "%O%\timing_storm"
if /i "%ARM%"=="new" (
  copy /y "%OJ_REPO%\godot\world\gas_2035_capture.gd" "%T2035%\" > nul
  copy /y "%OJ_REPO%\godot\world\gas_2035_capture.tscn" "%T2035%\" > nul
  copy /y "%OJ_REPO%\godot\world\nebula_bench.gd" "%T2035%\" > nul
  copy /y "%OJ_REPO%\godot\world\nebula_bench_2035.tscn" "%T2035%\" > nul
  copy /y "%OJ_REPO%\contrib\neon\issue-2035\make_sheets_2035.py" "%T2035%\" > nul
  findstr /c:"--check-gate" "%T2035%\make_sheets_2035.py" > nul || (call "%JW%" fail "the pinned helper has no --check-gate: pin the reviewed head" & exit /b 1)
) else (
  copy /y "%T2035%\gas_2035_capture.gd" "%OJ_REPO%\godot\world\" > nul
  copy /y "%T2035%\gas_2035_capture.tscn" "%OJ_REPO%\godot\world\" > nul
  copy /y "%T2035%\nebula_bench.gd" "%OJ_REPO%\godot\world\" > nul
  copy /y "%T2035%\nebula_bench_2035.tscn" "%OJ_REPO%\godot\world\" > nul
)
set "STEP_ERR=0"
set "JW_STEP=%ARM% import" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --import > "%O%\import.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
if /i "%ARM%"=="new" (
  set "JW_STEP=new gas_depth_light_check" & set "JW_EXPECT=%O%\gas_depth_light_check.txt" & call "%JW%" run 300 "%JW_GODOT%" --headless --path "%OJ_REPO%\godot" --script res://world/test/gas_depth_light_check.gd > "%O%\gas_depth_light_check.txt" 2>&1
  if errorlevel 1 set "STEP_ERR=1"
)

rem ---- shared GPU captures: nebula and storm hexes with ships inside at cameras 170 and 26
set "PC_GPU_MODE=shared"
set "PC_GPU_WEIGHT=1"
set "JW_STEP=%ARM% capture nebula" & set "JW_EXPECT=%O%\gas2035_nebula_c170_calm.png;%O%\gas2035_nebula_c170_flash.png;%O%\gas2035_nebula_c26_calm.png;%O%\gas2035_nebula_c26_flash.png" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --fixed-fps 60 --disable-vsync res://world/gas_2035_capture.tscn -- --captures --map-case nebula --terrain-tier max --go-file "%GOFILE%" --out "%O%" > "%O%\capture_nebula.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
set "JW_STEP=%ARM% capture storm" & set "JW_EXPECT=%O%\gas2035_storm_c170_calm.png;%O%\gas2035_storm_c170_flash.png;%O%\gas2035_storm_c26_calm.png;%O%\gas2035_storm_c26_flash.png" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --fixed-fps 60 --disable-vsync res://world/gas_2035_capture.tscn -- --captures --map-case storm --terrain-tier max --go-file "%GOFILE%" --out "%O%" > "%O%\capture_storm.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"

rem ---- solo GPU timing (RULEBOOK 3.4, 3.9, 12.5): warmup pass then retained 3-session gate at 1080p and 4K
set "PC_GPU_MODE=solo"
set "PC_GPU_WEIGHT="
if not exist "%O%\warm_nebula" mkdir "%O%\warm_nebula"
if not exist "%O%\warm_storm" mkdir "%O%\warm_storm"
set "JW_STEP=%ARM% warm nebula" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync res://world/nebula_bench_2035.tscn -- --map-case nebula --terrain-tier max --sessions 1 --warmup 60 --frames 120 --modes base,res_2160 --go-file "%GOFILE%" --out "%O%\warm_nebula" > "%O%\warm_nebula.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
set "JW_STEP=%ARM% timing nebula" & set "JW_EXPECT=%O%\timing_nebula\scene_gate.json" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync res://world/nebula_bench_2035.tscn -- --map-case nebula --terrain-tier max --sessions 3 --warmup 120 --frames 720 --modes base,res_2160 --go-file "%GOFILE%" --out "%O%\timing_nebula" > "%O%\timing_nebula.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
set "JW_STEP=%ARM% warm storm" & call "%JW%" run 900 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync res://world/nebula_bench_2035.tscn -- --map-case storm --terrain-tier max --sessions 1 --warmup 60 --frames 120 --modes base,res_2160 --go-file "%GOFILE%" --out "%O%\warm_storm" > "%O%\warm_storm.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
set "JW_STEP=%ARM% timing storm" & set "JW_EXPECT=%O%\timing_storm\scene_gate.json" & call "%JW%" run 1200 "%JW_GODOT%" --path "%OJ_REPO%\godot" --rendering-method forward_plus --windowed --resolution 1920x1080 --disable-vsync res://world/nebula_bench_2035.tscn -- --map-case storm --terrain-tier max --sessions 3 --warmup 120 --frames 720 --modes base,res_2160 --go-file "%GOFILE%" --out "%O%\timing_storm" > "%O%\timing_storm.txt" 2>&1
if errorlevel 1 set "STEP_ERR=1"
set "PC_GPU_MODE="
exit /b %STEP_ERR%

:compose_sheets
rem Restore clean PIN_NEW checkout so picture_provenance stamps the exact branch commit.
call "%HEAD%" checkout new %PIN_NEW%
if errorlevel 1 exit /b 1
set "SH=%OJ_OUT%\out_sheets"
if not exist "%SH%" mkdir "%SH%"
set "JW_STEP=compose comparison sheets" & set "JW_EXPECT=%SH%\N2035_NEB_C170.jpg;%SH%\N2035_NEB_C26.jpg;%SH%\N2035_STORM_C170.jpg;%SH%\N2035_STORM_C26.jpg;%SH%\summary_2035.json" & call "%JW%" run 300 "%JW_PIL%" "%T2035%\make_sheets_2035.py" --before "%OJ_OUT%\out_old" --after "%OJ_OUT%\out_new" --out "%SH%" --before-sha "%PIN_OLD%" --after-sha "%PIN_NEW%" --repo "%OJ_REPO%" > "%SH%\sheets_log.txt" 2>&1
if errorlevel 1 exit /b 1
rem Report 1080p and 4K gate verdict through JW so gate or script failures never log false done PASS.
set "JW_STEP=gas5 gate verdict" & set "JW_EXPECT=" & call "%JW%" run 60 "%JW_PIL%" "%T2035%\make_sheets_2035.py" --check-gate "%SH%\summary_2035.json" >> "%SH%\sheets_log.txt" 2>&1
exit /b %ERRORLEVEL%
