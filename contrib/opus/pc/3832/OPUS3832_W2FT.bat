@echo off
rem PC_GPU_QUEUE=staged
rem Issue 3832 run 2: W2 layered-weapons frame-time receipt for the combined build (Neon audit 1213 item 2). A copy of
rem contrib/opus/pc/3123/OPUS3123_FRAMETIME4.bat with its fills set: both refs are main 68fb7ac9 (Artoo on 3123: override both),
rem so there is one checkout and import and the main arm is timed on it. Arms off, default, all and main, timing only.
rem Compare default and main with FT5 (5.00 ms 4K GPU median, zero late shaders, Astra run 5 on PR 3663).
rem FT4 header follows.
rem Issue 3123 run 5, TIMING ONLY. Replaces OPUS3123_FRAMETIME3.bat (never run): same timing rows on the head with the
rem weapon layer atlas warm-up (3632d7b0 + 431bb5b5, the fix for R3's l_wgas hitches) and main 9a3a77d6 (effects director, PR 3508
rem death-cut worker path; Artoo on PR 3153 at fb01bd14), plus the
rem PowerShell 5.1 trace fix (R3's hitch summary threw "Cannot convert System.Object[]"). R3 keeps its checks and flash
rem results; the look clips go in a separate staged look_bench job (look_bench needs PC_GPU_QUEUE=staged).
rem Summary only, no GPU: set FT_SUMMARY_DIR=<an out_new folder with gate_main, gate_off, gate_default, gate_all> and
rem run this file; it writes the summary to the console and starts no job (Artoo: prove it on saved R3 traces first).
rem Steps 1, 3 and 4 below are skipped; step 2 and the
rem summary timing rows run as in R3. Original header: frame-time and look evidence for switching the layered weapon effects on by default (R485, R486).
rem Built from tools/pc/jobs/opus_job_template.bat, steps from contrib/opus/pc/2419/OPUS2419_STEP1b.bat (timing, flash)
rem and contrib/opus/pc/2436/OPUS2436_CLIPS9.bat (clips). Each timing step claims the GPU solo (R293).
rem
rem Three arms on ONE pinned commit (PIN_NEW), the switch is the only difference (Artoo on issue 3123: never use an empty
rem value as the control, because empty now means the new default):
rem   off      VS_LAYER_SPLIT=off   the old flat weapon layers, but with run 2's miss carry (it is not behind the switch)
rem   default  VS_LAYER_SPLIT unset  what the player gets after this PR: muzzle,body,trail,impact,shield
rem   all      VS_LAYER_SPLIT=all   every layer on but scorch (fx_layers NEVER_ALL; Neon blocker 3 on issue 3146)
rem   main     PIN_OLD (main the branch was built on), switch unset: today's game exactly, timing and flash only
rem off, default and all give the cost of the layer switch; main gives the total change of the PR against today's game
rem (Artoo on PR 3153 at 93e824ac: the miss carry runs in every arm of PIN_NEW, so off is not main).
rem Every receipt's layer_split must match its arm or the step fails, so a no-op comparison can never pass.
rem
rem Steps (each Godot start through job_wrap; a failed step is reported and later steps still run):
rem   1. Import, then headless weapon checks per arm. Out: out_new\checks_<arm>.txt
rem   2. Timing, GPU solo: bench/scene_gate.tscn (20 ships) modes base (1080p), deaths (1080p) and res_2160 (4K),
rem      3 sessions each, --trace. off, default, all. Out: out_new\gate_<arm>\scene_gate.json
rem   3. Combat flash fixture (scene_gate --flash) per arm. Out: out_new\flash_<arm>\flash.json
rem   4. Look clips bench\look_moments_layer_weapons.json (laser, macro, torpedo, rockets, lance, gauss; hull and shield;
rem      cameras 170 and 26) off then default. Out: out_new\clips_<arm>\ (for Neon, then Ryan)
rem   5. out_new\frame_time_summary.txt: per arm and mode, frame and GPU median, p99, worst, late shaders, against the
rem      2419 step 1 gate (1080p frame median and 4K GPU median 12.5 ms or less, 1080p p99 at most 1 ms worse than off,
rem      no frame over 33 ms that off did not have, from every traced frame; a missing trace session is UNMEASURED and
rem      counts against the gate, late shaders 0). The summary only reports; the 3123 thread grades.
setlocal EnableExtensions
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus3832w2"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=3832"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot pil"
rem Set PIN_NEW to the reviewed PR head before queueing. Default is the tested implementation commit.
rem For the combined build set both pins to the same full main SHA. Defaults replay FT5.
set "PIN_NEW=68fb7ac96f5d54171943d5db8704b94f34a1b2aa"
set "PIN_OLD=68fb7ac96f5d54171943d5db8704b94f34a1b2aa"
powershell -NoProfile -Command "if ($env:PIN_OLD -notmatch '^[0-9a-f]{40}$' -or $env:PIN_OLD -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_OLD must be a full 40-character commit & exit /b 2)
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_NEW -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_NEW is not a full 40-character commit: %PIN_NEW% & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"
set "FT_SELF=%~f0"
rem the layer lists each arm's receipts must show (fx_layers.gd LAYERS order); always pass them quoted (cmd splits at commas)
set "EXPECT_off=none"
set "EXPECT_main=none"
set "EXPECT_default=muzzle,body,trail,impact,shield"
if /i "%PIN_OLD%"=="%PIN_NEW%" set "EXPECT_main=%EXPECT_default%"
set "EXPECT_all=flash,core,debris,smoke,sparks,muzzle,body,trail,impact,shield"
if not defined FT_SUMMARY_DIR goto ft_job
set "O=%FT_SUMMARY_DIR%"
call :ps summary
exit /b %ERRORLEVEL%
:ft_job

set "VT=%USERPROFILE%\Downloads\voidsworn_test"
set "HEAD="
if defined OPUS_JOB_HEAD if not "%OPUS_JOB_HEAD_PREMERGE%"=="1" (echo FAILED: OPUS_JOB_HEAD is only for a pre-merge smoke & exit /b 2)
if "%OPUS_JOB_HEAD_PREMERGE%"=="1" set "HEAD=%OPUS_JOB_HEAD%"
set "TLV="
if exist "%VT%\tools_live\current.txt" set /p TLV=<"%VT%\tools_live\current.txt"
if not defined HEAD if defined TLV set "HEAD=%VT%\tools_live\%TLV%\pc\jobs\opus_job_head.bat"
if not defined HEAD (echo FAILED: no tools_live\current.txt & exit /b 2)
if not exist "%HEAD%" (echo FAILED: no head at %HEAD% & exit /b 2)
set "LBAT="
if defined TLV if exist "%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat" set "LBAT=%VT%\tools_live\%TLV%\pc\jobs\look_bench.bat"
if not defined LBAT (echo FAILED: no look_bench.bat in tools_live & exit /b 2)
set "LB_IMPORT=%VT%\tools_live\%TLV%\pc\jobs\look_bench_import.bat"
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call :one new %PIN_NEW%
call :main_arm old %PIN_OLD%
rem ---- 5. summary (all arms, both pins)
call :ps summary > "%O%\frame_time_summary.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "frame-time summary: a receipt is missing or wrong, see frame_time_summary.txt")
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2 || exit /b 1
call "%HEAD%" ships || exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "LB_IMPORT_STATE=%OJ_OUT%\look_bench_import.txt"
set "LB_IMPORT_KEY=%~2"
call "%LB_IMPORT%" "%G%" "%O%\import.txt" || exit /b 1

rem ---- 1. headless weapon checks per arm
rem run 4: timing only, checks ran in R3

rem ---- 2. timing, GPU solo
call :gate %1 off
call :gate %1 default
call :gate %1 all

rem ---- 3. combat flash fixture
rem run 4: timing only, flash fixture ran in R3

rem ---- 4. look clips, off then default, each in its own bench home with a run name unique to this attempt
rem run 4: timing only, clips ran in R3

set "VS_LAYER_SPLIT="
exit /b 0

rem ---- the main arm: <name> <sha>. Today's game at PIN_OLD, switch unset, timing and flash fixture only; its results go
rem beside the others in out_new (gate_main, flash_main). O stays out_new; G moves to the old checkout.
:main_arm
rem Same pin as the new arms (combined build, issue 3832): time it on the checkout already imported, no second checkout or import.
if /i "%PIN_OLD%"=="%PIN_NEW%" goto main_arm_same
call "%HEAD%" checkout %1 %2 || exit /b 1
call "%HEAD%" ships || exit /b 1
set "G=%OJ_REPO%\godot"
set "LB_IMPORT_KEY=%~2"
call "%LB_IMPORT%" "%G%" "%O%\import_main.txt" || exit /b 1
call :gate %1 main
exit /b 0
:main_arm_same
call "%JW%" note "main arm: PIN_OLD equals PIN_NEW, timed on the new checkout"
call :gate %1 main
exit /b 0

rem ---- set the switch for an arm: off and all are explicit, default leaves it unset
:arm
set "VS_LAYER_SPLIT="
if /i "%~1"=="off" set "VS_LAYER_SPLIT=off"
if /i "%~1"=="all" set "VS_LAYER_SPLIT=all"
exit /b 0

rem ---- headless checks: <name> <arm>
rem With every layer on (all), shared_spark_check has two known failures from the issue 2419 sparks layer (CLIPS9 notes);
rem that one run is only noted, any other FAIL line in it still fails the job. off and default stay strict.
:checks
call :arm %2
set "CO=%O%\checks_%2.txt"
> "%CO%" echo arm=%2 VS_LAYER_SPLIT=%VS_LAYER_SPLIT%
for %%C in (weapon_layer_atlas_check hit_recipe_check flash_area_check weapon_layers_check hit_fragments_check shared_spark_check standalone_hit_check torpedo_flat_flight_check layered_beam_check fx_kind_registry_check approved_effects_check) do call :onecheck %1 %2 %%C
set "VS_LAYER_SPLIT="
exit /b 0

:onecheck
set "JW_CONTINUE=1"
if /i "%2_%3"=="all_shared_spark_check" set "JW_OPTIONAL=1"
set "JW_STEP=%1 %3 %2" & set "JW_EXPECT=%O%\check_%2_%3.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%G%" -s res://fx/test/%3.gd > "%O%\check_%2_%3.txt" 2>&1
>> "%CO%" echo %3 exit %ERRORLEVEL%
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%O%\check_%2_%3.txt" > nul
if not errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 %3 %2: script or parse error in the Godot log, see check_%2_%3.txt" & exit /b 0)
if /i not "%2_%3"=="all_shared_spark_check" exit /b 0
findstr /c:"FAIL shared sparks:" "%O%\check_%2_%3.txt" | findstr /v /c:"heavier hits throw more sparks with more width and a longer life" | findstr /v /c:"a shield break still throws sparks" > "%O%\check_all_shared_spark_unknown.txt"
for %%Z in ("%O%\check_all_shared_spark_unknown.txt") do if %%~zZ GTR 0 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 shared_spark_check all: a failure beyond the two known 2419 ones, see check_all_shared_spark_unknown.txt")
exit /b 0

rem ---- scene gate timing: <name> <arm>
:gate
call :arm %2
set "GO=%O%\gate_%2"
if not exist "%GO%" mkdir "%GO%"
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_before.txt" 2>&1
set "PC_GPU_MODE=solo"
set "JW_CONTINUE=1"
set "JW_STEP=%1 scene_gate %2" & set "JW_EXPECT=%GO%\scene_gate.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%GO%" --modes base,deaths,res_2160 --sessions 3 --trace > "%GO%\log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "PC_GPU_MODE="
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_after.txt" 2>&1
set "VS_LAYER_SPLIT="
if not "%EL%"=="0" exit /b 1
findstr /l /c:"[scene_gate] DONE" "%GO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 scene_gate %2: no DONE line, see gate_%2\log.txt")
call :ps layers "%GO%\scene_gate.json" %2 >> "%GO%\log.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 scene_gate %2: receipt layers do not match the arm, see gate_%2\log.txt")
exit /b 0

rem ---- combat flash fixture: <name> <arm>
:flash
call :arm %2
set "FO=%O%\flash_%2"
if not exist "%FO%" mkdir "%FO%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 flash fixture %2" & set "JW_EXPECT=%FO%\flash.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%FO%" --flash > "%FO%\log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "VS_LAYER_SPLIT="
if not "%EL%"=="0" exit /b 1
findstr /l /c:"[scene_gate] FLASH DONE" "%FO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: no FLASH DONE line, see flash_%2\log.txt")
call :ps layers "%FO%\flash.json" %2 >> "%FO%\log.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: receipt layers do not match the arm, see flash_%2\log.txt")
exit /b 0

rem ---- look clips: <name> <arm> <run name>
:clips
call :arm %2
set "LB_HOME=%VT%\look_bench_ft3123_%OJ_LEAF%_%2"
if exist "%LB_HOME%" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: bench home already exists: %LB_HOME%" & goto clips_end)
set "LB_MOMENTS=%G%\bench\look_moments_layer_weapons.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_PRE_RUN="
set "LB_RUN_NAME=%~3"
set "JW_NO_JANITOR=1"
call "%JW%" note "look clips %2 (VS_LAYER_SPLIT=%VS_LAYER_SPLIT%) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% none > "%O%\clips_%2_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR="
set "PC_GPU_ISSUE=%LABEL%"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2 exit %EL%, see clips_%2_log.txt and %LB_HOME%\status.txt" & goto clips_end)
set "RD="
for /f "delims=" %%D in ('dir /b /ad /o-d "%LB_HOME%\runs\%~3*" 2^>nul') do if not defined RD if exist "%LB_HOME%\runs\%%D\DONE.txt" if exist "%LB_HOME%\runs\%%D\bench.json" set "RD=%LB_HOME%\runs\%%D"
if not defined RD (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: no finished runs\%~3* folder with bench.json" & goto clips_end)
findstr /c:"%PIN_NEW:~0,8%" "%RD%\bench.json" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: %RD%\bench.json does not name commit %PIN_NEW:~0,8%" & goto clips_end)
call :ps layers "%RD%\bench.json" %2 > "%O%\clips_%2_layers.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: bench.json layers do not match the arm, see clips_%2_layers.txt" & goto clips_end)
if exist "%O%\clips_%2_script_errors.txt" del /q "%O%\clips_%2_script_errors.txt"
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%O%\clips_%2_log.txt" > nul 2> nul
if not errorlevel 1 (>> "%O%\clips_%2_script_errors.txt" echo %O%\clips_%2_log.txt)
for /f "delims=" %%F in ('dir /s /b /a-d "%RD%\*.txt" "%RD%\*.log" 2^>nul') do call :scan_log "%%F" "%O%\clips_%2_script_errors.txt"
if exist "%O%\clips_%2_script_errors.txt" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: script or parse error in the logs listed in clips_%2_script_errors.txt" & goto clips_end)
> "%O%\clips_%2_rundir.txt" echo %RD%
copy /y "%RD%\bench.json" "%O%\clips_%2_bench.json" > nul
set "JW_STEP=copy clips %2" & call "%JW%" copy "%RD%\moments" "%O%\clips_%2" "%O%\copy_clips_%2.txt"
:clips_end
set "LB_HOME="
set "LB_TOOL_REF="
set "LB_MOMENTS="
set "LB_RUN_NAME="
set "VS_LAYER_SPLIT="
exit /b 0

:scan_log
findstr /c:"SCRIPT ERROR" /c:"Parse Error" "%~1" > nul 2> nul
if not errorlevel 1 (>> "%~2" echo %~1)
exit /b 0

rem ---- PowerShell 5.1 helpers kept in this double-click launcher: layers <json> <arm> | summary
:ps
setlocal
set "FT_KIND=%~1"
set "FT_JSON=%~2"
set "FT_ARM=%~3"
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $source=[IO.File]::ReadAllText($env:FT_SELF); & ([scriptblock]::Create(($source -split '(?m)^:powershell\r?$', 2)[1]))"
endlocal & exit /b %ERRORLEVEL%

:powershell
function Expected($arm) {
    $v = [Environment]::GetEnvironmentVariable("EXPECT_$arm")
    if (-not $v) { throw "Unknown arm: $arm" }
    if ($v -ceq 'none') { return @() }
    return @($v -split ',')
}

function Assert-Layers($path, $arm) {
    $j = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    if ($j.PSObject.Properties.Name -notcontains 'layer_split') { throw "$path has no layer_split" }
    $got = @($j.layer_split)
    $want = Expected $arm
    if (($got -join ',') -cne ($want -join ',')) { throw "$arm expected [$($want -join ',')], got [$($got -join ',')] in $path" }
    return $j
}

function Parse-Finite($rawVal) {
    if ($null -eq $rawVal -or ($rawVal -is [bool])) { return [double]::NaN }
    $val = [double]::NaN
    if ($rawVal -is [byte] -or $rawVal -is [int16] -or $rawVal -is [int32] -or $rawVal -is [int64] -or
        $rawVal -is [single] -or $rawVal -is [double] -or $rawVal -is [decimal]) {
        $val = [double]$rawVal
    } elseif ($rawVal -is [string] -and -not [string]::IsNullOrWhiteSpace($rawVal)) {
        $parsed = 0.0
        if ([double]::TryParse($rawVal, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
            $val = $parsed
        }
    }
    if ([double]::IsNaN($val) -or [double]::IsInfinity($val)) { return [double]::NaN }
    return $val
}

function Med($rows, $key) {
    if ($rows.Count -eq 0) { return [double]::NaN }
    $v = @()
    foreach ($r in $rows) {
        if ($null -eq $r -or $r.PSObject.Properties.Name -notcontains $key) { return [double]::NaN }
        $d = Parse-Finite $r.$key
        if ([double]::IsNaN($d)) { return [double]::NaN }
        $v += $d
    }
    $v = @($v | Sort-Object)
    return $v[[int][math]::Floor($v.Count / 2)]
}

function Max-Late($rows) {
    if ($rows.Count -eq 0) { return $null }
    $max = 0
    foreach ($r in $rows) {
        if ($null -eq $r -or $r.PSObject.Properties.Name -notcontains 'late_shaders') { return $null }
        $d = Parse-Finite $r.late_shaders
        if ([double]::IsNaN($d) -or $d -lt 0.0 -or ([math]::Floor($d) -ne $d)) { return $null }
        $n = [int]$d
        if ($n -gt $max) { $max = $n }
    }
    return $max
}

function Summary {
    $o = $env:O
    $gates = @{}
    foreach ($arm in 'off', 'default', 'all', 'main') {
        $gates[$arm] = Assert-Layers (Join-Path $o "gate_$arm\scene_gate.json") $arm
    }
    $limit = 12.5
    $bad = 0
    Write-Output 'arm      mode       frame_med gpu_med  frame_p99 gpu_p99  late  (median of 3 sessions, ms)'
    foreach ($arm in 'main', 'off', 'default', 'all') {
        foreach ($mode in 'base', 'deaths', 'res_2160') {
            $rows = @($gates[$arm].modes.$mode)
            if ($rows.Count -eq 0) { Write-Output "$arm $mode MISSING"; $bad++; continue }
            if ($rows.Count -lt 3) { Write-Output "$arm $mode UNMEASURED: $($rows.Count) of 3 sessions"; $bad++ }
            $late = Max-Late $rows
            $lateCol = if ($null -eq $late) { 'MISS' } else { $late }
            Write-Output ('{0,-8} {1,-10} {2,8:N2} {3,8:N2} {4,9:N2} {5,8:N2} {6,5}' -f $arm, $mode,
                (Med $rows 'frame_median'), (Med $rows 'gpu_median'), (Med $rows 'frame_p99'), (Med $rows 'gpu_p99'), $lateCol)
        }
    }
    Write-Output ''
    Write-Output "Gate (2419 step 1): 1080p frame median and 4K GPU median $limit ms or less, 1080p p99 at most 1 ms over off, late shaders 0"
    foreach ($arm in 'default', 'all') {
        foreach ($mode in 'base', 'deaths') {
            $rows = @($gates[$arm].modes.$mode)
            $off = @($gates['off'].modes.$mode)
            $fm = Med $rows 'frame_median'
            $dp = (Med $rows 'frame_p99') - (Med $off 'frame_p99')
            $late = Max-Late $rows
            $ok = (-not [double]::IsNaN($fm)) -and ($fm -le $limit) -and (-not [double]::IsNaN($dp)) -and ($dp -le 1.0) -and ($null -ne $late) -and ($late -eq 0)
            if (-not $ok) { $bad++ }
            $lateText = if ($null -eq $late) { 'MISSING' } else { "$late" }
            Write-Output ('{0} {1} 1080p: frame median {2:N2} ms, p99 {3:+0.00;-0.00} ms vs off, late {4}: {5}' -f $arm, $mode, $fm, $dp, $lateText, $(if ($ok) { 'PASS' } else { 'OVER' }))
        }
        $rows = @($gates[$arm].modes.res_2160)
        $gm = Med $rows 'gpu_median'
        $late = Max-Late $rows
        $ok = (-not [double]::IsNaN($gm)) -and ($gm -le $limit) -and ($null -ne $late) -and ($late -eq 0)
        if (-not $ok) { $bad++ }
        $lateText = if ($null -eq $late) { 'MISSING' } else { "$late" }
        Write-Output ('{0} 4K: GPU median {1:N2} ms, late {2}: {3}' -f $arm, $gm, $lateText, $(if ($ok) { 'PASS' } else { 'OVER' }))
    }
    # Artoo on PR 3153: the hitch gate reads every measured frame from the --trace files, never only medians
    Write-Output ''
    # scene_gate traces only base and deaths (scene_gate.gd: trace is for those modes); 4K keeps its GPU-median and late-shader gate above
    Write-Output 'Hitches at 1080p (every traced frame, all sessions): worst frame and frames over 33 ms; a missing or empty session is UNMEASURED'
    $over = @{}
    $measured = @{}
    foreach ($arm in 'main', 'off', 'default', 'all') {
        foreach ($mode in 'base', 'deaths') {
            $frames = @()
            $missing = 0
            $badSessions = @()
            for ($s = 1; $s -le 3; $s++) {
                $tf = Join-Path $o "gate_$arm\trace_${mode}_s$s.json"
                if (-not (Test-Path -LiteralPath $tf)) {
                    $missing++
                    $badSessions += "s${s}:missing"
                    continue
                }
                $raw = Get-Content -LiteralPath $tf -Raw
                if ([string]::IsNullOrWhiteSpace($raw)) {
                    $missing++
                    $badSessions += "s${s}:empty"
                    continue
                }
                # Windows PowerShell 5.1 emits a decoded JSON array as ONE object down the pipe (R3: "Cannot convert
                # System.Object[]"), so decode first and enumerate the rows explicitly
                $decoded = $null
                try {
                    $decoded = $raw | ConvertFrom-Json
                } catch {
                    $missing++
                    $badSessions += "s${s}:parse_error"
                    continue
                }
                if ($null -eq $decoded) {
                    $missing++
                    $badSessions += "s${s}:empty"
                    continue
                }
                $sessionFrames = 0
                $sessionBadRows = 0
                foreach ($row in @($decoded)) {
                    foreach ($f in @($row)) {
                        if ($null -eq $f -or ($f -is [string]) -or ($f.PSObject.Properties.Name -notcontains 'frame')) {
                            $sessionBadRows++
                            continue
                        }
                        $val = Parse-Finite $f.frame
                        if ([double]::IsNaN($val) -or $val -lt 0.0) {
                            $sessionBadRows++
                            continue
                        }
                        $frames += $val
                        $sessionFrames++
                    }
                }
                if ($sessionFrames -eq 0) {
                    $missing++
                    $badSessions += "s${s}:empty"
                } elseif ($sessionBadRows -gt 0) {
                    $missing++
                    $badSessions += "s${s}:invalid($sessionBadRows)"
                }
            }
            $n33 = @($frames | Where-Object { $_ -gt 33.0 }).Count
            $over["$arm|$mode"] = $n33
            $worst = if ($frames.Count -gt 0) { ($frames | Measure-Object -Maximum).Maximum } else { [double]::NaN }
            $armOk = ($missing -eq 0) -and ($frames.Count -gt 0)
            $measured["$arm|$mode"] = $armOk
            $state = if (-not $armOk) { $bad++; "UNMEASURED ($missing of 3 sessions invalid: $($badSessions -join ', '))" } else { 'measured' }
            Write-Output ('{0,-8} {1,-10} frames {2,6} worst {3,8:N2} ms  over 33 ms {4,4}  {5}' -f $arm, $mode, $frames.Count, $worst, $n33, $state)
        }
    }
    foreach ($pair in @(@('default', 'off'), @('all', 'off'), @('default', 'main'), @('off', 'main'))) {
        $arm = $pair[0]; $ref = $pair[1]
        foreach ($mode in 'base', 'deaths') {
            if (-not $measured["$arm|$mode"] -or -not $measured["$ref|$mode"]) {
                $bad++
                Write-Output ('{0} vs {1} {2}: UNMEASURED (missing or empty trace session): OVER' -f $arm, $ref, $mode)
                continue
            }
            $new = $over["$arm|$mode"] - $over["$ref|$mode"]
            $ok = $new -le 0
            if (-not $ok) { $bad++ }
            Write-Output ('{0} vs {1} {2}: {3} more frames over 33 ms: {4}' -f $arm, $ref, $mode, [math]::Max(0, $new), $(if ($ok) { 'PASS' } else { 'OVER' }))
        }
    }
    # the whole PR against today's game: the default arm's 1080p p99 against main's
    foreach ($mode in 'base', 'deaths') {
        $dp = (Med @($gates['default'].modes.$mode) 'frame_p99') - (Med @($gates['main'].modes.$mode) 'frame_p99')
        $ok = (-not [double]::IsNaN($dp)) -and ($dp -le 1.0)
        if (-not $ok) { $bad++ }
        Write-Output ('default vs main {0} 1080p p99 {1:+0.00;-0.00} ms: {2}' -f $mode, $dp, $(if ($ok) { 'PASS' } else { 'OVER' }))
    }
    # run 4: timing only, the flash fixture verdicts are in R3's summary
    # Artoo on PR 3153 at b2dd4163: the atlas warm-up moves cost into loading, so time-to-ready and memory are reported
    # beside the in-fight timing (scene_gate receipts: build_ms = built and ready incl. warming; Godot's texture and video
    # memory monitors after the run). Reported only, no gate.
    Write-Output ''
    Write-Output 'Time to ready and memory (median of sessions; report only)'
    foreach ($mode in 'base', 'deaths') {
        foreach ($arm in 'main', 'off', 'default', 'all') {
            $rows = @($gates[$arm].modes.$mode)
            Write-Output ('{0,-8} {1,-8} ready {2,8:N0} ms  texture {3,7:N0} MB  video {4,7:N0} MB' -f $arm, $mode,
                (Med $rows 'build_ms'), (Med $rows 'texture_mb'), (Med $rows 'vram_mb'))
        }
        $dr = (Med @($gates['default'].modes.$mode) 'build_ms') - (Med @($gates['main'].modes.$mode) 'build_ms')
        $dt = (Med @($gates['default'].modes.$mode) 'texture_mb') - (Med @($gates['main'].modes.$mode) 'texture_mb')
        Write-Output ('default vs main {0}: ready {1:+0;-0} ms, texture {2:+0;-0} MB' -f $mode, $dr, $dt)
    }
    Write-Output "FRAME_TIME_SUMMARY over=$bad"
}

switch ($env:FT_KIND) {
    'layers' { $null = Assert-Layers $env:FT_JSON $env:FT_ARM; Write-Output "layers OK $env:FT_ARM" }
    'summary' { Summary }
    default { throw "Unknown helper: $env:FT_KIND" }
}
