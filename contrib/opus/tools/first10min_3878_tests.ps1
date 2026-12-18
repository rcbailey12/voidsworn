# Windows PowerShell 5.1. Only a temporary fake install, CPU-generated movie and fake game launches.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\..\..\tools\pc\first10min_3878.ps1" -Library
function Assert-That($Passed, $Why) { if (!$Passed) { throw "FAIL $Why" } }
function Assert-Rejected([scriptblock]$Action, $Pattern) {
    try { & $Action } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        return
    }
    throw "Accepted invalid fixture: $Pattern"
}

$oldTemp = $env:TEMP
$oldExpectedCommit = $env:PC_EXPECTED_COMMIT
$oldSeed = $env:PC_PLAYER_PATH_SEED
$pin = '3e2bf393001d6e8ee81c3940594e4c453cc79ee3'
$root = Join-Path $oldTemp ('fixture-3878-' + [guid]::NewGuid().ToString('N'))
$install = "$root\mock install"
$real = "$root\mock player"
$engine = "$root\Godot_v4.7.2-stable_win64_console.exe"
$oldEncoder = $env:JW_FFMPEG
$oldRepo = $env:PICTURE_SOURCE_REPO
$oldTest = $env:PC_RUNNER_TEST
$oldPause = $env:PC_CLEANUP_PAUSE_FILE
$callerData = $env:APPDATA
$null = New-Item -ItemType Directory -Path $root,$install,$real
$env:TEMP = $root
$env:PC_EXPECTED_COMMIT = $pin
$env:PC_PLAYER_PATH_SEED = ''
$env:PC_RUNNER_TEST = '1'
$env:PC_CLEANUP_PAUSE_FILE = "$root\pause.txt"

function Write-MockPicture($Path) {
    Copy-Item -LiteralPath "$root\picture.png" -Destination $Path
    $hash = (Get-FileHash -LiteralPath $Path).Hash.ToLowerInvariant()
    if ($case -eq 'wrongStamp') { $hash = '0' * 64 }
    @{ image_sha256=$hash; source_commit=$pin; picture_name=[IO.Path]::GetFileName($Path); source_dirty=$false } |
        ConvertTo-Json | Set-Content -LiteralPath "$Path.provenance.json" -Encoding Ascii
}

# Exercise the real job_wrap run dispatch with a fake watchdog. Never invoke a game.
$dispatch = (Get-Command Invoke-WrappedGame).ScriptBlock
function Test-Dispatch {
    $keys = 'JW_TOOLS','JW_ST','JW_STOP','JW_FAILED','JW_STEP','JW_EXPECT','JW_OPTIONAL','JW_CONTINUE',
        'PC_GPU_ISSUE','PC_GPU_MODE','PC_GPU_RAM_GB','PC_GPU_VRAM_GB','PC_GPU_SHARED_WHY','TMO_STEP_OUT'
    $old = @{}
    foreach ($key in $keys) { $old[$key] = [Environment]::GetEnvironmentVariable($key) }
    try {
        $env:JW_TOOLS = $root
        $env:JW_ST = "$root\status.txt"
        $env:JW_STOP = ''
        $env:JW_FAILED = ''
        $env:PC_GPU_ISSUE = '3878'
        Copy-Item -LiteralPath "$PSScriptRoot\..\..\..\tools\pc\job_wrap.bat" -Destination $root
        '# godot-proof-settings: 1 fixture' | Set-Content -LiteralPath "$root\run_timeout.ps1" -Encoding Ascii
        @('@echo off','echo %*','echo %TMO_EXPECT%','exit /b 0') | Set-Content -LiteralPath "$root\tmo.bat" -Encoding Ascii
        & $dispatch 'player_path' "$install\Voidsworn.exe" @('--','--player-path',"$root\events.jsonl") @('a','b') $root
        $log = Get-Content -LiteralPath "$root\watchdog.log" -Raw -Encoding UTF8
        Assert-That ($log.Contains('Voidsworn.exe" -- --player-path') -and $log.Contains('a;b')) 'watchdog arguments and expected files'
        @('@echo off','exit /b 3') | Set-Content -LiteralPath "$root\tmo.bat" -Encoding Ascii
        Assert-Rejected { & $dispatch 'player_path' "$install\Voidsworn.exe" @('--') 'a' $root } 'watchdog exit 3'
    } finally {
        foreach ($key in $keys) { [Environment]::SetEnvironmentVariable($key,$old[$key]) }
    }
}

# Replace only the native process boundary. Exercise the real environment, decoder, checks and packet writer.
function Invoke-WrappedGame($Step, $Exe, $Arguments, $Expected, $Dir) {
    Assert-That ($env:APPDATA -eq $env:LOCALAPPDATA -and $env:APPDATA -eq $env:VS_PLAYER_PATH_PROFILE -and
        $env:APPDATA -ne $callerData -and $env:PC_REAL_PROFILE -eq '1') 'throwaway environment'
    Assert-FreshProfile $env:APPDATA
    Assert-That ($Arguments -contains '--language' -and $Arguments -contains 'en' -and $Arguments -contains '1920x1080') 'display flags'
    if ($Step -ne 'shipyard') { Assert-That ($Exe -eq "$install\Voidsworn.exe") 'packaged executable' }
    '[main] title menu painted at 1945 ms after the engine started (first button: New run)' |
        Set-Content -LiteralPath "$Dir\game.log" -Encoding Ascii
    switch ($Step) {
        'player_path' {
            Assert-That ($Arguments -contains '--player-path' -and $Arguments -contains '--player-path-strict' -and
                $Arguments -contains '--write-movie' -and $Arguments -contains [string]$DefaultAcceptanceSeed) 'recorder route'
            if ($case -ne 'missingMovie') { Copy-Item -LiteralPath "$root\fake.avi" -Destination "$Dir\route.avi" }
            $data = "$env:APPDATA\$userDir"
            $null = New-Item -ItemType Directory -Path $data
            'started' | Set-Content -LiteralPath "$data\player_path_started"
            if ($case -eq 'wrongProfile') { $data = $real }
            $commit = if ($case -eq 'wrongBuild') { 'f'*40 } else { $pin }
            $dirty = ($case -eq 'dirtyBuild')
            $diffSha = if ($case -eq 'diffBuild') { 'b'*64 } else { '' }
            $enemy = if ($case -eq 'staleEnemy') { 'corsair' } else { 'hullbreakers' }
            $finish = if ($case -eq 'shortMovie') { 230 } else { 70 }
            $rows = @(
                @{ kind='run'; frame=45; seed=$DefaultAcceptanceSeed; diagnostic=$false; strict=$true; sector_enemy=$enemy; headless=$false
                    manifest_sha256=('a'*64); profile_isolated=$true; user_data_dir=$data
                    build=@{commit=$commit; source_dirty=$dirty; source_diff_sha256=$diffSha}; settings=@{ui_scale=1.0; speed=1.0} }
                @{ kind='campaign_choice'; frame=46; action='startRun' }
                @{ kind='route_stop'; frame=47; id='0-0' }
                @{ kind='battle_start'; frame=50; battle=1 }
                @{ kind='board'; frame=53; battle=1 }
                @{ kind='target_preview'; frame=55; battle=1 }
                @{ kind='battle_end'; frame=60; battle=1 }
                @{ kind='route_stop'; frame=61; id='1-0' }
                @{ kind='route_stop'; frame=62; id='2-0' }
                @{ kind='route_summary'; frame=$finish; battle=3 }
            )
            $rows | ForEach-Object { $_ | ConvertTo-Json -Compress } | Set-Content -LiteralPath "$Dir\events.jsonl" -Encoding Ascii
            if ($case -eq 'changedOptions') { 'changed' | Set-Content -LiteralPath "$real\board_look.cfg" }
        }
        'settings' {
            Assert-That ($Arguments -contains '--title-open' -and $Arguments -contains 'settings') 'settings flags'
            Write-MockPicture "$Dir\settings.png"
        }
        'pinned_target' {
            Assert-That ($Arguments -contains '--ui-shots') 'pin flags'
            "PASS  5b_enemy_targeted: test pinned in range" | Set-Content -LiteralPath "$Dir\ui_check.txt"
            "10 checks, 0 failed (window 1920x1080, UI scale 1.000)" | Add-Content -LiteralPath "$Dir\ui_check.txt"
            Write-MockPicture "$Dir\09_5b_enemy_targeted.png"
        }
        'busy_fight' {
            Assert-That ($Arguments -contains '--shots') 'fight flags'
            Write-MockPicture "$Dir\01_start.png"
            if ($case -ne 'missingFire') { Write-MockPicture "$Dir\05_fire_1.png" }
        }
        'shipyard' {
            Assert-That ($Arguments[0] -eq '--path' -and !(Get-ChildItem -LiteralPath $Arguments[1] -Force)) 'empty project'
            Assert-That ($Exe -eq $engine -and $Arguments -contains '--main-pack' -and
                $Arguments -contains "$install\Voidsworn.pck" -and $Arguments -contains 'res://ui/campaign/shipyard_r6_shots.gd') 'companion pack'
            'fixture' | Set-Content -LiteralPath "$Dir\shots.txt"
            Write-MockPicture "$Dir\R6_screen_V17_37.png"
            if ($case -ne 'missingTooltip') { Write-MockPicture "$Dir\R6_armament_hover_V17_37.png" }
        }
        default { throw "unexpected launch $Step" }
    }
}

try {
    Test-Dispatch
    $env:JW_FFMPEG = (Get-Command ffmpeg.exe -CommandType Application | Select-Object -First 1).Source
    & $env:JW_FFMPEG -v error -nostdin -f lavfi -i 'color=black:s=1920x1080:r=30' -vf "drawbox=x=120:y=300:w=270:h=60:color=white:t=fill:enable='gte(n,3)'" -frames:v 70 -c:v mjpeg "$root\fake.avi"
    Assert-That ($LASTEXITCODE -eq 0) 'synthetic AVI'
    $bitmap = [Drawing.Bitmap]::new(1920,1080)
    try { $bitmap.Save("$root\picture.png",[Drawing.Imaging.ImageFormat]::Png) } finally { $bitmap.Dispose() }
    'player preferences' | Set-Content -LiteralPath "$real\battle_opts.json"
    Assert-Rejected { Assert-FreshProfile $real } 'Unsafe'
    $used = "$root\voidsworn-player-path-$([guid]::NewGuid().ToString('N'))"
    $null = New-Item -ItemType Directory -Path $used
    'old' | Set-Content -LiteralPath "$used\history"
    Assert-Rejected { Assert-FreshProfile $used } 'used profile'
    Assert-Rejected { New-CapturePacket "$root\missing" $install $real $engine } 'Voidsworn.exe'
    foreach ($file in "$install\Voidsworn.exe","$install\Voidsworn.console.exe","$install\Voidsworn.pck",$engine) {
        [IO.File]::WriteAllText($file,[IO.Path]::GetFileName($file))
    }
    Assert-That ($DefaultAcceptanceSeed -eq 578) 'default acceptance seed is 578'
    Assert-That ((Resolve-ExpectedCommit ($pin.ToUpperInvariant())) -ceq $pin) 'uppercase commit pin normalized'
    Assert-Rejected { Resolve-ExpectedCommit 'not-a-sha' } 'Invalid expected commit pin'
    $env:PC_EXPECTED_COMMIT = ''
    Assert-Rejected { Resolve-ExpectedCommit '' -Required } 'Missing expected commit pin'
    Assert-Rejected { Resolve-Route 999999 } 'Unknown player-path seed'
    $cliKeys = 'OJ_OUT','JW_TOOLS','JW_FFMPEG','PC_GPU_ISSUE','PC_EXPECTED_COMMIT'
    $savedCli = @{}
    foreach ($k in $cliKeys) { $savedCli[$k] = [Environment]::GetEnvironmentVariable($k) }
    try {
        $env:OJ_OUT = "$root\cli_out"
        $env:JW_TOOLS = $root
        $env:JW_FFMPEG = 'ffmpeg.exe'
        $env:PC_GPU_ISSUE = '3878'
        $env:PC_EXPECTED_COMMIT = ''
        $cliOut = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PSScriptRoot\..\..\..\tools\pc\first10min_3878.ps1" 2>&1 | Out-String
        Assert-That ($LASTEXITCODE -ne 0 -and $cliOut -match 'Missing expected commit pin') 'non-library mode fails closed without commit pin'
    } finally {
        foreach ($k in $cliKeys) { [Environment]::SetEnvironmentVariable($k, $savedCli[$k]) }
    }
    $env:PC_EXPECTED_COMMIT = ''
    $case = 'explicitPin'
    New-CapturePacket "$root\$case" $install $real $engine $pin 578
    $mp = Get-Content -LiteralPath "$root\$case\capture_manifest.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That ($mp.status -eq 'PASS' -and $mp.required_commit -ceq $pin -and $mp.main_run.seed -eq 578) 'explicit commit pin and seed parameter'
    $env:PC_EXPECTED_COMMIT = $pin

    $case = 'good'
    $out = "$root\$case"
    New-CapturePacket $out $install $real $engine
    $m = Get-Content -LiteralPath "$out\capture_manifest.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-That ($m.status -eq 'PASS' -and $m.required_commit -ceq $pin -and $m.build_info.commit -ceq $pin -and
        $m.main_run.seed -eq 578 -and $m.main_run.sector_enemy -ceq 'hullbreakers' -and $m.schema -eq 1 -and
        $m.profile_isolated -and $m.ui_scale -eq '100%' -and $m.language -eq 'en' -and $m.resolution -eq '1920x1080') 'manifest'
    foreach ($name in 'Voidsworn.exe','Voidsworn.console.exe','Voidsworn.pck') {
        Assert-That ($m.files.$name.bytes -eq $name.Length -and $m.files.$name.sha256 -eq (Get-FileHash -LiteralPath "$install\$name").Hash) "identity $name"
    }
    Assert-That ($m.launches.Count -eq 5 -and @($m.launches.fresh_profile | Select-Object -Unique).Count -eq 5) 'five fresh profiles'
    foreach ($launch in $m.launches) { Assert-That (!(Test-Path -LiteralPath $launch.fresh_profile)) 'owned scratch removed' }
    $ten = @(Get-Minutes 3 18003)
    Assert-That ($ten.Count -eq 10 -and $ten[0].last_frame -eq 1802 -and $ten[4].last_frame -eq 9002 -and
        $ten[9].last_frame -eq 18002 -and $ten[9].coverage -eq 'complete') '1, 5 and 10 minute boundaries'
    Assert-That ($m.real_options.unchanged -and $m.real_options.after.'board_look.cfg' -eq 'absent') 'options'
    Assert-That ($m.main_run.clock.title_frame -eq 3 -and $m.main_run.startup.engine_to_title_ms -eq 1945 -and
        $m.main_run.clock.route_end_seconds -eq 2.233333 -and !$m.main_run.clock.full_ten_minutes -and
        $m.main_run.minutes[0].coverage -eq 'partial' -and $m.main_run.minutes[9].coverage -eq 'unobserved') 'observed duration'
    Assert-That ($m.checkpoints.Count -eq 4 -and $m.checkpoints[3].build_provenance -eq 'companion (same Voidsworn.pck)') 'checkpoint provenance'
    foreach ($a in $m.checkpoints.artifacts) {
        Assert-That (!$a.in_first_ten_totals -and $a.path.StartsWith('checkpoints/') -and $a.source -eq 'still') 'excluded checkpoint'
    }
    foreach ($a in $m.main_run.artifacts) {
        Assert-That ($a.path.StartsWith('main_run/') -and $a.source -in 'input trace','recording','still' -and
            (Test-Path -LiteralPath "$out\$($a.path)")) 'main evidence'
    }
    $faults = [ordered]@{ wrongProfile='Unconfirmed'; wrongBuild='embedded'; dirtyBuild='embedded'; diffBuild='embedded'
        staleEnemy='Unexpected recorder settings'; missingMovie='missing output'
        shortMovie='does not exist|cannot find|Cannot rename'; wrongStamp='provenance'; missingFire='Missing busy_fight'
        missingTooltip='Missing shipyard'; changedOptions='options changed' }
    foreach ($case in $faults.Keys) {
        Assert-Rejected { New-CapturePacket "$root\$case" $install $real $engine } $faults[$case]
        $failed = Get-Content -LiteralPath "$root\$case\capture_manifest.json" -Raw -Encoding UTF8 | ConvertFrom-Json
        Assert-That ($failed.status -eq 'FAILED' -and $failed.real_options.after -and $env:APPDATA -eq $callerData) "fail closed: $case"
    }
    Assert-That (!$failed.real_options.unchanged) 'changed options recorded'
    'PASS #3878 isolated movie, trace, profile, export, options, source and checkpoint fixtures'
} finally {
    $env:TEMP = $oldTemp
    $env:PC_EXPECTED_COMMIT = $oldExpectedCommit
    $env:PC_PLAYER_PATH_SEED = $oldSeed
    $env:JW_FFMPEG = $oldEncoder
    $env:PICTURE_SOURCE_REPO = $oldRepo
    $env:PC_RUNNER_TEST = $oldTest
    $env:PC_CLEANUP_PAUSE_FILE = $oldPause
    $scratch = Get-Item -LiteralPath $root
    if ($scratch.Parent.FullName -eq [IO.Path]::GetFullPath($oldTemp).TrimEnd('\') -and $scratch.Name -match '^fixture-3878-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $scratch.FullName -Recurse -Force
    }
}
