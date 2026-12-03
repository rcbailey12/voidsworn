@echo off
rem Issue 2419, layered_effects_plan.md step 1b: diagnostic only. This pre-R492 pin does not have the current hull
rem sizing, frame-speed fixes or authored atlases. Repeat on the integrated candidate before any switch-on.
rem One pinned main commit, switch off (VS_LAYER_SPLIT=off) against all layers on (VS_LAYER_SPLIT=all); the switch is the only
rem difference. Built from tools/pc/jobs/opus_job_template.bat. Run in a quiet GPU window (frame times claim the GPU solo).
rem --self-test checks the receipt and capture gates on fixtures without tools_live, the GPU or the relay.
rem
rem Steps, in order (each Godot start through job_wrap; a failed step is reported and the later steps still run):
rem   1. faction_death_style_check headless, all layers on: a booked core draws bright, a refused core draws calm (PR 2451).
rem   2. Timing, GPU solo: the #207 scene (bench/scene_gate.tscn, 20 ships, engagement camera, measuring mode), modes
rem      base, deaths and res_2160, 3 sessions each, --trace (late shaders, pipeline compiles, flash counter). OFF first as
rem      the baseline, then ALL. Out: out_new\gate_off, out_new\gate_all (scene_gate.json, trace_*.json, logs).
rem   3. The layered combat fixture: scene_gate --flash (three worst-case salvo waves inside one second over burning,
rem      damaged ships, then every squadron and an enemy capital killed at step 60, so the flash budget is full), OFF then
rem      ALL. flash.json has the screen flash count per second (WCAG 2.3.1), the effect flashes per rolling second summed
rem      over every layer, refusals, the layers that were on, and with the core layer on every core picture's lifetime and
rem      full-heat hold (RULEBOOK 6.4: 0.70 s and 0.25 s). Out: out_new\flash_off, out_new\flash_all.
rem   4. Shield flashes: fx/test/shield_fail_probe.gd PROBE_FLASH=1, ALL. Require every expected row inside both caps.
rem      Out: out_new\probe_flash_all.
rem   5. Real-hull look clips: look_bench.bat with bench/look_moments_layer_split_pc.json (Sunward death, Glasswright
rem      death, heavy hull hit; every frame at camera 170 and 26), OFF and ALL, each in its own bench home so the two
rem      runs of one commit never share a run folder. bench.json says which layers were on.
rem Grading is done from the relayed files by the 2419 thread against the step 1 gate (plan table): 1080p frame median
rem and 4K GPU median 12.5 ms or less, 1080p p99 no more than 1 ms worse than OFF, no new frame over 33 ms, late shaders
rem 0, no hang. The flash step itself fails unless flash.json's verdict passes: screen counters, at most 3 effect flashes in
rem any second, and on ALL at least one core picture seen with lifetime 0.70 s and heat hold 0.25 s or less (OFF: core n/a).
setlocal EnableExtensions DisableDelayedExpansion
set "STEP1B_SELF=%~f0"
if /i "%~1"=="--self-test" (
  call :receipt self-test
  exit /b
)
rem ---- FILL 1: the job folder name under Downloads\voidsworn_test (letters, digits, - and _)
set "JOB=opus2419step1b"
rem ---- FILL 2: the GPU label every claim carries (the issue number)
set "LABEL=2419"
rem ---- FILL 3: tools the preflight must find: any of godot blender ffmpeg node pil
set "TOOLS=godot pil"
rem ---- FILL 4 and 5: exact 40-character commits. The known six-layer experiment pin is for diagnosis only.
set "PIN_NEW=666b40eb3a278740f41ed24039283df18a8a8826"
set "PIN_OLD="
powershell -NoProfile -Command "if ($env:PIN_NEW -notmatch '^[0-9a-f]{40}$' -or $env:PIN_NEW -eq ('0' * 40)) { exit 2 }"
if errorlevel 1 (echo FAILED: PIN_NEW is not a full 40-character commit: %PIN_NEW% & exit /b 2)
set "OJ_SLOTS=1"
set "OJ_SLOT_KIND=gpu"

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
set "VS_LAYER_SPLIT="
call "%HEAD%" init "%JOB%" "%LABEL%" "%TOOLS%"
if errorlevel 1 exit /b %ERRORLEVEL%

call "%JW%" note "Diagnostic only: pre-R492 pin %PIN_NEW%, not switch-on evidence"
call :one new %PIN_NEW%
set "VS_LAYER_SPLIT="
call "%HEAD%" tail
exit /b %ERRORLEVEL%

:one
call "%HEAD%" checkout %1 %2
if errorlevel 1 exit /b 1
call "%HEAD%" ships
if errorlevel 1 exit /b 1
set "O=%OJ_OUT%\out_%1"
if not exist "%O%" mkdir "%O%"
set "G=%OJ_REPO%\godot"
set "JW_STEP=%1 import" & set "JW_EXPECT=%O%\import.txt" & call "%JW%" run 1800 "%JW_GODOT%" --headless --path "%G%" --import > "%O%\import.txt" 2>&1
if defined JW_STOP exit /b 1

rem ---- 1. the refused core check, all layers on (headless)
set "VS_LAYER_SPLIT=all"
set "JW_CONTINUE=1"
set "JW_STEP=%1 faction_death_style all" & set "JW_EXPECT=%O%\faction_death_style_all.txt" & call "%JW%" run 900 "%JW_GODOT%" --headless --path "%G%" -s res://fx/test/faction_death_style_check.gd > "%O%\faction_death_style_all.txt" 2>&1
findstr /c:"FACTION_DEATH failures=0" "%O%\faction_death_style_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 faction_death_style with all layers: see faction_death_style_all.txt")
findstr /c:"a refused core draws calm" "%O%\faction_death_style_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 faction_death_style: the refused core check did not run")

rem ---- 2. timing, GPU solo, OFF first then ALL
call :gate %1 off
call :gate %1 all

rem ---- 3. the layered combat fixture, OFF then ALL
call :flash %1 off
call :flash %1 all

rem ---- 4. shield flashes, all layers on
set "VS_LAYER_SPLIT=all"
set "PROBE_OUT=%O%\probe_flash_all"
set "PROBE_FLASH=1"
set "PROBE_COST="
set "PROBE_BLOCKS="
set "PROBE_LOOKS=today,collapse"
set "PROBE_SHAPES=fitted,egg"
set "PROBE_FLASH_SHIPS=4"
if not exist "%PROBE_OUT%" mkdir "%PROBE_OUT%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 probe_flash all" & set "JW_EXPECT=%PROBE_OUT%\shield1078.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --fixed-fps 60 --disable-vsync --windowed --resolution 1920x1080 --script res://fx/test/shield_fail_probe.gd > "%O%\probe_flash_all.txt" 2>&1
if errorlevel 1 goto shield_done
findstr /c:"SHIELD1078_DONE" "%O%\probe_flash_all.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 probe_flash all: no SHIELD1078_DONE, see probe_flash_all.txt")
call :receipt shield all "%PROBE_OUT%\shield1078.json" >> "%O%\probe_flash_all.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 probe_flash all: bad shield receipt, see probe_flash_all.txt")
:shield_done
set "PROBE_OUT="
set "PROBE_FLASH="

rem ---- 5. real-hull look clips, OFF then ALL, each in its own bench home
call :clips %1 off
call :clips %1 all
set "VS_LAYER_SPLIT="
exit /b 0

rem ---- scene gate timing: <name> <off|all>
:gate
set "VS_LAYER_SPLIT=%~2"
set "GO=%O%\gate_%2"
if not exist "%GO%" mkdir "%GO%"
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_before.txt" 2>&1
set "PC_GPU_MODE=solo"
set "JW_CONTINUE=1"
set "JW_STEP=%1 scene_gate %2" & set "JW_EXPECT=%GO%\scene_gate.json" & call "%JW%" run 3600 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%GO%" --modes base,deaths,res_2160 --sessions 3 --trace > "%GO%\log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "PC_GPU_MODE="
nvidia-smi --query-gpu=name,driver_version,utilization.gpu,clocks.gr,clocks.mem,temperature.gpu,power.draw,pstate,memory.used --format=csv,noheader > "%GO%\gpu_state_after.txt" 2>&1
if not "%EL%"=="0" exit /b 1
findstr /l /c:"[scene_gate] DONE" "%GO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 scene_gate %2: no DONE line, see gate_%2\log.txt")
call :receipt timing %2 "%GO%\scene_gate.json" >> "%GO%\log.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 scene_gate %2: bad timing receipt, see gate_%2\log.txt")
exit /b 0

rem ---- the combat fixture: <name> <off|all>
:flash
set "VS_LAYER_SPLIT=%~2"
set "FO=%O%\flash_%2"
if not exist "%FO%" mkdir "%FO%"
set "JW_CONTINUE=1"
set "JW_STEP=%1 flash fixture %2" & set "JW_EXPECT=%FO%\flash.json" & call "%JW%" run 1800 "%JW_GODOT%" --path "%G%" --rendering-method forward_plus --windowed --resolution 1920x1080 res://bench/scene_gate.tscn -- --out "%FO%" --flash > "%FO%\log.txt" 2>&1
if errorlevel 1 exit /b 1
findstr /l /c:"[scene_gate] FLASH DONE" "%FO%\log.txt" > nul
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: no FLASH DONE line, see flash_%2\log.txt")
call :receipt flash %2 "%FO%\flash.json" >> "%FO%\log.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "%1 flash fixture %2: bad flash receipt, see flash_%2\log.txt")
exit /b 0

rem ---- look clips: <name> <off|all>
:clips
set "VS_LAYER_SPLIT=%~2"
rem Fresh homes prevent DONE.txt reuse. Keep checkouts outside the relay, under the janitor's look_bench_* pattern.
set "LB_HOME=%VT%\look_bench_ls2419_%OJ_LEAF%_%2"
if exist "%LB_HOME%" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: bench home already exists: %LB_HOME%" & goto clips_end)
set "LB_MOMENTS=%G%\bench\look_moments_layer_split_pc.json"
set "LB_TOOL_REF=%PIN_NEW%"
set "LB_QUIET=1"
set "LB_RUN_NAME=step1b"
set "LB_SHEETS="
set "LB_PRE_RUN="
set "CLIPS_JANITOR=%JW_NO_JANITOR%"
set "JW_NO_JANITOR=1"
call "%JW%" note "look clips %2 (VS_LAYER_SPLIT=%VS_LAYER_SPLIT%) in %LB_HOME%"
call "%LBAT%" %PIN_NEW% none > "%O%\clips_%2_log.txt" 2>&1
set "EL=%ERRORLEVEL%"
set "JW_NO_JANITOR=%CLIPS_JANITOR%"
if not "%EL%"=="0" (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2 exit %EL%, see clips_%2_log.txt and %LB_HOME%\status.txt" & goto clips_end)
call :receipt clips %2 >> "%O%\clips_%2_log.txt" 2>&1
if errorlevel 1 (set "JW_CONTINUE=1" & call "%JW%" fail "look clips %2: missing or bad capture evidence, see clips_%2_log.txt")
:clips_end
set "LB_HOME="
set "LB_MOMENTS="
set "VS_LAYER_SPLIT="
exit /b 0

:receipt
setlocal
set "STEP1B_KIND=%~1"
set "STEP1B_MODE=%~2"
set "STEP1B_JSON=%~3"
rem Keep the Windows PowerShell 5.1 receipt checker in this double-click launcher.
powershell -NoProfile -Command "$ErrorActionPreference='Stop'; $source=[IO.File]::ReadAllText($env:STEP1B_SELF); & ([scriptblock]::Create(($source -split '(?m)^:powershell\r?$', 2)[1]))"
endlocal & exit /b %ERRORLEVEL%

:powershell
# This is the exact list in fx_layers.gd at PIN_NEW, not the larger list a later candidate may use.
$experimentLayers = @('flash', 'core', 'debris', 'smoke', 'sparks', 'scorch')

function Read-Receipt($path) {
    Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
}

function Assert-Layers($receipt, $mode) {
    $actual = $receipt.layer_split
    $expected = @()
    if ($mode -ceq 'all') { $expected = $experimentLayers }
    elseif ($mode -cne 'off') { throw "Unknown layer mode: $mode" }
    if ($actual -isnot [array] -or $actual.Count -ne $expected.Count -or
        @($expected | Where-Object { $actual -cnotcontains $_ }).Count -ne 0) {
        throw "Expected $mode layers [$($expected -join ',')], got [$($actual -join ',')]"
    }
}

function Assert-Flash($receipt, $mode) {
    Assert-Layers $receipt $mode
    $core = if ($mode -ceq 'all') { 'PASS' } else { 'n/a' }
    if (-not [object]::Equals($true, $receipt.verdict.pass) -or $receipt.verdict.core -cne $core) {
        throw "Flash verdict failed or $mode core was not $core"
    }
}

function Assert-Shield($receipt) {
    foreach ($group in 'glasswrights', 'hullbreakers') {
        foreach ($shape in 'fitted', 'egg') {
            foreach ($look in 'today', 'collapse') {
                foreach ($calm in $false, $true) {
                    $key = "$group/$shape/$look/reduce_flashing=$calm"
                    $rows = @($receipt.flash | Where-Object {
                        $_.group -ceq $group -and $_.shape -ceq $shape -and $_.look -ceq $look -and
                        [object]::Equals($calm, $_.reduce_flashing)
                    })
                    if ($rows.Count -ne 1) { throw "Expected one shield flash row for $key, found $($rows.Count)" }
                    $row = $rows[0]
                    $mean = $row.mean_max_per_second
                    $block = $row.block_max_per_second
                    if ($row.ships -ne 4 -or $row.frames -ne 198 -or -not [object]::Equals($true, $row.pass) -or
                        $mean -isnot [int] -or $mean -lt 0 -or $mean -gt 3 -or
                        $block -isnot [int] -or $block -lt 0 -or $block -gt 3) {
                        throw "Shield flash row failed or exceeded the cap for $key (mean=$mean, block=$block)"
                    }
                }
            }
        }
    }
}

function Get-ClipRun($benchHome, $name, $toolShort, $rowsKey) {
    # look_bench.bat appends the tool SHA and rows key to LB_RUN_NAME. Never look for a fallback sibling.
    Join-Path $benchHome "runs\${name}_${toolShort}_$($rowsKey.Substring(0, 8))"
}

function Assert-Frames($momentsDir, $clips) {
    if (-not (Test-Path -LiteralPath $momentsDir -PathType Container)) { throw "Missing clip directory: $momentsDir" }
    foreach ($clip in $clips) {
        for ($i = 0; $i -lt $clip.frames; $i++) {
            $path = Join-Path $momentsDir ('{0}\f{1:D3}.png' -f $clip.name, $i)
            $frame = Get-Item -LiteralPath $path
            if ($frame.PSIsContainer -or $frame.Length -eq 0) { throw "Not a saved frame: $path" }
        }
    }
}

function Collect-Clips($run, $out, $mode, $pin, $moments) {
    $short = $pin.Substring(0, 8)
    if ((Get-Content -LiteralPath (Join-Path $run 'commit.txt') -Raw).Trim() -cne $pin -or
        (Get-Content -LiteralPath (Join-Path $run 'DONE.txt') -Raw).Trim() -cne $short) {
        throw "Capture did not complete at pin $pin in $run"
    }
    $json = Join-Path $run 'bench.json'
    $receipt = Read-Receipt $json
    Assert-Layers $receipt $mode
    $momentsHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $moments).Hash
    if ($receipt.commit -cne $short -or $receipt.moments_sha256 -ine $momentsHash) {
        throw "Capture receipt does not match the pinned commit and rows in $run"
    }
    $spec = Read-Receipt $moments
    $clips = @(foreach ($row in $spec.rows) {
        foreach ($cam in $spec.cameras) {
            $name = "$($row.id)__c$cam"
            $frames = 0
            foreach ($window in $row.windows) { $frames += $window[2] }
            $stills = @($receipt.stills | Where-Object {
                $_.part -ceq 'moments' -and $_.id -ceq $row.id -and $_.cam -eq $cam
            })
            if (-not $row.clip -or $frames -lt 1 -or $stills.Count -ne 1 -or -not $stills[0].clip -or
                $stills[0].sim_only -or $stills[0].file -cne "moments/$name/" -or
                @($stills[0].cells).Count -ne $frames) { throw "Missing or incomplete clip receipt for $name" }
            @{ name = $name; frames = $frames }
        }
    })
    if ($clips.Count -eq 0) { throw 'No clips required by the moments file' }
    $source = Join-Path $run 'moments'
    Assert-Frames $source $clips
    $dest = Join-Path $out "clips_$mode"
    if (Test-Path -LiteralPath $dest) { throw "Clip destination already exists: $dest" }
    Copy-Item -LiteralPath $source -Destination $dest -Recurse
    Assert-Frames $dest $clips
    Copy-Item -LiteralPath $json -Destination (Join-Path $out "clips_${mode}_bench.json")
    Set-Content -LiteralPath (Join-Path $out "clips_${mode}_rundir.txt") -Value $run
}

function Expect-Failure($name, $check) {
    try { & $check } catch {
        Write-Output "Rejected $name"
        return
    }
    throw "False pass: $name"
}

function Test-Receipts {
    $off = '{"layer_split":[],"verdict":{"pass":true,"core":"n/a"}}' | ConvertFrom-Json
    $all = '{"layer_split":["scorch","sparks","smoke","debris","core","flash"],"verdict":{"pass":true,"core":"PASS"}}' | ConvertFrom-Json
    Assert-Flash $off off
    Assert-Flash $all all
    Expect-Failure 'timing receipt with missing layers' { Assert-Layers @{} off }
    Expect-Failure 'timing OFF receipt with layers on' { Assert-Layers $all off }
    Expect-Failure 'flash ALL receipt with layers off and a PASS verdict' { Assert-Flash $off all }
    $all.verdict.core = 'n/a'
    Expect-Failure 'flash ALL receipt with core n/a' { Assert-Flash $all all }

    $shield = @{ flash = @(foreach ($group in 'glasswrights', 'hullbreakers') {
        foreach ($shape in 'fitted', 'egg') {
            foreach ($look in 'today', 'collapse') {
                foreach ($calm in $false, $true) {
                    @{ group=$group; shape=$shape; look=$look; reduce_flashing=$calm; ships=4; frames=198;
                        mean_max_per_second=3; block_max_per_second=3; pass=$true }
                }
            }
        }
    }) }
    Assert-Shield $shield
    $shield.flash[15].pass = $false
    Expect-Failure 'shield probe finished with a failed row' { Assert-Shield $shield }
    $shield.flash[15].pass = $true
    $shield.flash[15].block_max_per_second = 4
    Expect-Failure 'shield row says pass but exceeds the cap' { Assert-Shield $shield }
    $shield.flash = $shield.flash[0..14]
    Expect-Failure 'shield probe finished with a missing collapse row' { Assert-Shield $shield }

    $fixtureHome = Join-Path $env:TEMP ("step1b-test-" + [guid]::NewGuid().ToString('N'))
    $pin = '666b40eb3a278740f41ed24039283df18a8a8826'
    $old = Get-ClipRun $fixtureHome 'step1b' '666b40eb' '00000000'
    $run = Get-ClipRun $fixtureHome 'step1b' '666b40eb' '11111111'
    $clip = 'fixture__c170'
    $null = New-Item -ItemType Directory -Path (Join-Path $old "moments\$clip")
    $moments = Join-Path $fixtureHome 'rows.json'
    Set-Content -LiteralPath $moments -Value '{"cameras":[170],"rows":[{"id":"fixture","clip":true,"windows":[["event",0,2]]}]}'
    $bench = @{ commit='666b40eb'; moments_sha256=(Get-FileHash -LiteralPath $moments).Hash; layer_split=@()
        stills=@(@{part='moments'; id='fixture'; cam=170; clip=$true; sim_only=$false; file="moments/$clip/"; cells=@(0,1)}) }
    Set-Content -LiteralPath (Join-Path $old 'DONE.txt') -Value '666b40eb'
    Set-Content -LiteralPath (Join-Path $old 'commit.txt') -Value $pin
    $bench | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $old 'bench.json')
    Set-Content -LiteralPath (Join-Path $old "moments\$clip\f000.png") -Value 'fixture'
    Set-Content -LiteralPath (Join-Path $old "moments\$clip\f001.png") -Value 'fixture'
    Expect-Failure 'only a stale same-pin sibling is complete' { Collect-Clips $run $fixtureHome off $pin $moments }
    $null = New-Item -ItemType Directory -Path $run
    foreach ($file in 'DONE.txt', 'commit.txt', 'bench.json') {
        Copy-Item -LiteralPath (Join-Path $old $file) -Destination $run
    }
    Expect-Failure 'capture with receipt but no moments directory' { Collect-Clips $run $fixtureHome off $pin $moments }
    Copy-Item -LiteralPath (Join-Path $old 'moments') -Destination $run -Recurse
    $bench.stills = @()
    $bench | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'bench.json')
    Expect-Failure 'capture has frames but no clip row in bench.json' { Collect-Clips $run $fixtureHome off $pin $moments }
    Copy-Item -LiteralPath (Join-Path $old 'bench.json') -Destination $run
    Set-Content -LiteralPath (Join-Path $run "moments\$clip\f001.png") -Value '' -NoNewline
    Expect-Failure 'capture with an empty frame' { Collect-Clips $run $fixtureHome off $pin $moments }
    Copy-Item -LiteralPath (Join-Path $old "moments\$clip\f001.png") -Destination (Join-Path $run "moments\$clip")
    Expect-Failure 'capture ALL receipt from OFF' { Collect-Clips $run $fixtureHome all $pin $moments }
    Collect-Clips $run $fixtureHome off $pin $moments
    Write-Output 'STEP1B RECEIPTS PASS'
}

switch ($env:STEP1B_KIND) {
    'self-test' { Test-Receipts }
    'timing' { Assert-Layers (Read-Receipt $env:STEP1B_JSON) $env:STEP1B_MODE }
    'flash' { Assert-Flash (Read-Receipt $env:STEP1B_JSON) $env:STEP1B_MODE }
    'shield' { Assert-Shield (Read-Receipt $env:STEP1B_JSON) }
    'clips' {
        $rowsKey = git hash-object $env:LB_MOMENTS
        if ($LASTEXITCODE -ne 0 -or $rowsKey -notmatch '^[a-f0-9]{40}$') { throw 'Cannot hash the pinned moments file' }
        $run = Get-ClipRun $env:LB_HOME $env:LB_RUN_NAME $env:PIN_NEW.Substring(0, 8) $rowsKey
        Collect-Clips $run $env:O $env:STEP1B_MODE $env:PIN_NEW $env:LB_MOMENTS
    }
    default { throw "Unknown receipt check: $env:STEP1B_KIND" }
}
