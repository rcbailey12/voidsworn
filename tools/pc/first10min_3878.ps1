# Refs #3878, #4077. Launched by FIRST10MIN_3878.bat from the verified tools_live copy.
param(
    [switch]$Library,
    [string]$ExpectedCommit = '',
    [int]$Seed = 578
)
$ErrorActionPreference = 'Stop'
$DefaultAcceptanceSeed = 578
$Routes = @{
    578 = @{ sector_enemy = 'hullbreakers'; stops = @('0-0','1-0','2-0'); diagnostic = $false }
    31  = @{ sector_enemy = 'hullbreakers'; stops = @('0-0','1-0','2-0'); diagnostic = $true }
    121 = @{ sector_enemy = 'hullbreakers'; stops = @('0-0','1-0','2-0'); diagnostic = $true }
    10  = @{ sector_enemy = 'meridian';     stops = @('0-0','1-3','2-2'); diagnostic = $true }
}
$userDir = 'Godot\app_userdata\Voidsworn'
$utf8 = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.Drawing

function Resolve-ExpectedCommit([string]$Commit = '', [switch]$Required) {
    $raw = if ($Commit -and $Commit.Trim()) { $Commit } elseif ($env:PC_EXPECTED_COMMIT -and $env:PC_EXPECTED_COMMIT.Trim()) { $env:PC_EXPECTED_COMMIT } else { '' }
    if (!$raw) {
        if ($Required) { throw 'Missing expected commit pin (-ExpectedCommit or PC_EXPECTED_COMMIT)' }
        return ''
    }
    $clean = $raw.Trim().ToLowerInvariant()
    if ($clean -cnotmatch '^[a-f0-9]{40}$') {
        throw "Invalid expected commit pin (must be 40-hex SHA): $raw"
    }
    $clean
}

function Resolve-Seed([int]$Requested = 0) {
    if ($Requested -gt 0) { return $Requested }
    if ($env:PC_PLAYER_PATH_SEED -and $env:PC_PLAYER_PATH_SEED.Trim()) {
        $parsed = 0
        if (![int]::TryParse($env:PC_PLAYER_PATH_SEED.Trim(), [ref]$parsed) -or $parsed -le 0) {
            throw "Invalid PC_PLAYER_PATH_SEED: $($env:PC_PLAYER_PATH_SEED)"
        }
        return $parsed
    }
    $DefaultAcceptanceSeed
}

function Resolve-Route([int]$RouteSeed) {
    if (!$Routes.ContainsKey($RouteSeed)) {
        throw "Unknown player-path seed $RouteSeed (supported: $(($Routes.Keys | Sort-Object) -join ', '))"
    }
    $Routes[$RouteSeed]
}

function Get-Identity($Path) {
    $file = Get-Item -LiteralPath $Path
    if ($file.PSIsContainer -or !$file.Length) { throw "Empty or invalid file: $Path" }
    [ordered]@{ bytes = $file.Length; sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
}

function Get-Options($Real) {
    $hashes = [ordered]@{}
    foreach ($name in 'battle_opts.json','board_look.cfg') {
        $path = Join-Path $Real $name
        $hashes[$name] = if (Test-Path -LiteralPath $path) {
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        } else { 'absent' }
    }
    $hashes
}

function Assert-FreshProfile($Directory) {
    $folder = Get-Item -LiteralPath $Directory -Force
    $temp = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')
    if (!$folder.PSIsContainer -or $folder.Parent.FullName -ne $temp -or
        $folder.Name -cnotmatch '^voidsworn-player-path-[0-9a-f]{32}$' -or
        (Get-ChildItem -LiteralPath $Directory -Force)) { throw "Unsafe or used profile: $Directory" }
    for ($item = $folder; $item; $item = $item.Parent) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked profile path: $Directory" }
    }
}

function Remove-CompletedProfiles($Launches) {
    # Only our freshly created directories, after the watchdog has confirmed exit.
    # Reuse its link-safe walker and respect the same Board pause.
    . "$PSScriptRoot\run_timeout.ps1" -LibraryOnly
    foreach ($launch in $Launches) {
        if (!$launch.completed_utc -or (Test-CleanupPaused)) { continue }
        $item = Get-Item -LiteralPath $launch.fresh_profile -Force
        if ($item.Parent.FullName -ne [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') -or
            $item.Name -cnotmatch '^voidsworn-player-path-[0-9a-f]{32}$') { throw 'Unowned profile' }
        Remove-LinkSafeTree $item.FullName
    }
}

function Invoke-WrappedGame($Step, $Exe, $Arguments, $Expected, $Dir) {
    $env:JW_STEP = "3878 $Step"
    $env:JW_EXPECT = $Expected -join ';'
    $env:TMO_STEP_OUT = $Dir
    $env:PC_GPU_RAM_GB = '9'
    $env:PC_GPU_VRAM_GB = '8'
    $env:PC_GPU_MODE = 'shared'
    $env:PC_GPU_SHARED_WHY = 'Scripted capture only'
    $env:JW_OPTIONAL = ''
    $env:JW_CONTINUE = ''
    $code = 1
    try {
        $ErrorActionPreference = 'Continue'
        & "$env:JW_TOOLS\job_wrap.bat" run 2400 $Exe @Arguments 2>&1 | Out-File -LiteralPath "$Dir\watchdog.log" -Encoding utf8
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = 'Stop' }
    if ($code) {
        if ($code -in 126,127,128,129) { $script:exitCode = $code }
        throw "$Step watchdog exit $code. See $Dir\watchdog.log"
    }
}

function Invoke-Scene($Step, $Dir, $Exe, $Flags, $Expected, $Manifest) {
    $fresh = Join-Path $env:TEMP ('voidsworn-player-path-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $fresh
    Assert-FreshProfile $fresh
    $log = "$Dir\game.log"
    $arguments = @('--log-file',$log,'--language','en','--resolution','1920x1080','--windowed') + $Flags
    if ($Step -eq 'shipyard') {
        # Match size_law_pack_check.bat: no loose project can fill a missing PCK resource.
        $empty = New-Item -ItemType Directory -Path "$Dir\empty_project"
        $arguments = @('--path',$empty.FullName) + $arguments
    }
    $launch = [ordered]@{ step = $Step; executable = $Exe; arguments = $arguments; fresh_profile = $fresh
        empty_before_launch = $true; requested_utc = [DateTime]::UtcNow.ToString('o') }
    $Manifest.launches += $launch
    # PC_REAL_PROFILE tells the watchdog to retain the supplied, already isolated APPDATA.
    $saved = @{}
    foreach ($name in 'APPDATA','LOCALAPPDATA','XDG_DATA_HOME','VS_PLAYER_PATH_PROFILE','PC_REAL_PROFILE') {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $fresh)
    }
    $env:PC_REAL_PROFILE = '1'
    try {
        Invoke-WrappedGame $Step $Exe $arguments $Expected $Dir
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name,$saved[$name]) }
    }
    foreach ($path in $Expected) {
        if (!(Test-Path -LiteralPath $path -PathType Leaf) -or !(Get-Item -LiteralPath $path).Length) {
            throw "$Step missing output: $path"
        }
    }
    if (!(Test-Path -LiteralPath $log -PathType Leaf) -or !(Get-Item -LiteralPath $log).Length -or
        (Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR|Parse Error|\[player-path\] FAIL' -Quiet)) {
        throw "$Step missing or failed engine log"
    }
    $launch.completed_utc = [DateTime]::UtcNow.ToString('o')
    $fresh
}

function Read-Route($Dir, $Fresh, [string]$CommitPin = '', [int]$RouteSeed = $DefaultAcceptanceSeed) {
    $route = Resolve-Route $RouteSeed
    $rows = @(Get-Content -LiteralPath "$Dir\events.jsonl" -Encoding UTF8 | ForEach-Object { $_ | ConvertFrom-Json })
    $run = $rows[0]
    if ($run.kind -ne 'run' -or !$run.build -or $run.build.commit -cnotmatch '^[a-f0-9]{40}$' -or
        ($CommitPin -and $run.build.commit -cne $CommitPin) -or $run.build.source_dirty -or
        $run.build.source_diff_sha256 -or $run.manifest_sha256 -cnotmatch '^[a-f0-9]{64}$') {
        throw 'Missing or wrong embedded build_info.json or ship manifest'
    }
    $resolved = Join-Path $Fresh $userDir
    if ($true -ne $run.profile_isolated -or !$run.user_data_dir -or
        [IO.Path]::GetFullPath($run.user_data_dir).TrimEnd('\') -ne $resolved -or
        !(Test-Path -LiteralPath "$resolved\player_path_started" -PathType Leaf)) { throw 'Unconfirmed fresh profile' }
    if ($run.seed -ne $RouteSeed -or $run.sector_enemy -cne $route.sector_enemy -or
        (!$route.diagnostic -and $run.diagnostic) -or $true -ne $run.strict -or
        $false -ne $run.headless -or $run.settings.ui_scale -ne 1 -or $run.settings.speed -ne 1) {
        throw 'Unexpected recorder settings or seed'
    }
    $previous = -1
    foreach ($row in $rows) {
        if (!$row.kind -or $row.kind -in 'failure','route_drift' -or [string]$row.frame -notmatch '^\d+$' -or
            $row.frame -lt $previous) { throw "Invalid or failed trace at $($row.kind)" }
        $previous = $row.frame
    }
    $stops = @($rows | Where-Object kind -eq 'route_stop' | ForEach-Object { $_.id })
    $first = @($rows | Where-Object battle -eq 1)
    if (($stops -join ',') -cne ($route.stops -join ',') -or $rows.action -notcontains 'startRun' -or
        $first.kind -notcontains 'battle_start' -or $first.kind -notcontains 'board' -or
        $first.kind -notcontains 'battle_end' -or $rows[-1].kind -ne 'route_summary' -or $rows[-1].battle -ne 3) {
        throw 'Incomplete campaign or battle trace'
    }
    $rows
}

function Invoke-Frames($Movie, $Params) {
    & $env:JW_FFMPEG -nostdin -hide_banner -v error -xerror -i $Movie -an @Params
    if ($LASTEXITCODE) { throw "Cannot decode recording: $Movie" }
}

# main.gd logs wall time on the first menu draw. The trace has only the later New run
# press frame. Locate the first matching menu in the AVI using the bright text in the
# fixed left column of the last pre-press frame. Never subtract 1.5 s from the trace:
# show_title can wait for the campaign worker while that timer is already running.
function Find-TitleFrame($Movie, [int]$Press, $Scratch) {
    if ($Press -lt 2 -or $Press -gt 300) { throw 'Invalid New run frame' }
    $raw = "$Scratch\menu.gray"
    Invoke-Frames $Movie @('-vf','crop=480:640:80:220,scale=120:160,format=gray','-frames:v',$Press,'-f','rawvideo',$raw)
    $pixels = [IO.File]::ReadAllBytes($raw)
    $stride = 120 * 160
    if ($pixels.Length -ne $Press * $stride) { throw 'Truncated title recording' }
    $marks = @(for ($i=0; $i -lt $stride; $i++) {
        if ($pixels[($Press-1)*$stride+$i] -gt 125) { $i }
    })
    if ($marks.Count -lt 80 -or $marks.Count -gt $stride/2) { throw 'No readable title reference before New run' }
    for ($frame=0; $frame -lt $Press; $frame++) {
        $hits = 0
        foreach ($i in $marks) { if ($pixels[$frame*$stride+$i] -gt 105) { $hits++ } }
        if ($hits -lt $marks.Count * 0.85) { continue }
        # A bright splash can light every reference pixel. Reject it by checking the surround too.
        $lit = 0
        for ($i=0; $i -lt $stride; $i++) { if ($pixels[$frame*$stride+$i] -gt 125) { $lit++ } }
        if ($lit -le $marks.Count * 1.5) { return $frame }
    }
    throw 'No title frame'
}

function Get-Seconds($Frames) { [math]::Round($Frames / 30.0, 6) }

function Get-Minutes($Zero, $End) {
    foreach ($minute in 1..10) {
        $start = $Zero + ($minute-1)*1800
        $available = [math]::Max(0, [math]::Min(1800,$End-$start))
        $coverage = if ($available -eq 1800) { 'complete' } elseif ($available) { 'partial' } else { 'unobserved' }
        $last = if ($available) { [int]($start + $available - 1) }
        @{ minute = $minute; coverage = $coverage; seconds = Get-Seconds $available; last_frame = $last }
    }
}

function Get-Artifact($Out, $Path, $Source, $Build, $Included) {
    $a = Get-Identity $Path
    $a.path = $Path.Substring($Out.Length+1).Replace('\','/')
    $a.source = $Source
    $a.build_provenance = $Build
    $a.in_first_ten_totals = $Included
    $a
}

function Assert-Size($Path, $Footer = $false) {
    $image = [Drawing.Image]::FromFile($Path)
    try {
        if ($image.Width -ne 1920 -or $image.Height -lt 1080 -or (!$Footer -and $image.Height -ne 1080)) {
            throw "Wrong image size: $Path"
        }
    } finally { $image.Dispose() }
}

function Write-Timeline($Out, $Rows, $Fresh, $Manifest) {
    $dir = "$Out\main_run"
    $movie = "$dir\route.avi"
    $log = Get-Content -LiteralPath "$dir\game.log" -Raw -Encoding UTF8
    if ($log -notmatch '\[main\] title menu painted at (\d+) ms after the engine started \(first button: New run\)') {
        throw 'Missing first usable New run paint'
    }
    $startup = [int]$Matches[1]
    $zero = Find-TitleFrame $movie $Rows[0].frame $Fresh
    $last = [int]$Rows[-1].frame
    $end = [math]::Min($last, $zero + 18000)
    if ($end -le $zero) { throw 'Empty title-relative recording' }
    $main = $Manifest.main_run
    $main.startup = @{ engine_to_title_ms = $startup; source = 'input trace'; path = 'main_run/game.log'; in_first_ten_totals = $false }
    $main.clock = @{ fps = 30; title_frame = $zero; frame_index = 'zero-based AVI'
        t0 = 'First matching New run menu frame (estimated by matching bright menu pixels before the scripted press)'
        source = 'recording'; new_run_press_frame = $Rows[0].frame; route_end_frame = $last
        route_end_seconds = Get-Seconds ($last-$zero); covered_seconds = Get-Seconds ($end-$zero)
        full_ten_minutes = ($last-$zero -ge 18000) }
    $main.minutes = @(Get-Minutes $zero $end)
    if (!$main.clock.full_ten_minutes) {
        $Manifest.gaps += "Recorder stopped after battle 3 at $($main.clock.route_end_seconds) s. Remaining time to 600 s is unobserved."
    }
    $picks = @{ $zero = 'title' }
    foreach ($minute in $main.minutes) {
        if ($null -ne $minute.last_frame) { $picks[$minute.last_frame] = "minute_$($minute.minute)_$($minute.coverage)" }
    }
    $lines = foreach ($row in $Rows) {
        $frame = [int]$row.frame
        $inside = $frame -ge $zero -and $frame -le $end
        if ($inside -and $row.kind -in 'campaign_choice','campaign_card','route_stop','map_ready','board','teaching_card',
            'next_ship','move_preview','target_preview','attack_move_preview','command','end_card') {
            # A preview event is emitted before the corresponding frame is drawn.
            $at = [math]::Min($frame+2,$end-1)
            if (!$picks.ContainsKey($at)) { $picks[$at] = $row.kind }
        }
        @{ t_seconds = Get-Seconds ($frame-$zero); source = 'input trace'; in_first_ten_totals = $inside
            event = $row } | ConvertTo-Json -Compress -Depth 24
    }
    [IO.File]::WriteAllLines("$dir\timeline.jsonl", [string[]]$lines, $utf8)
    $stills = "$dir\stills"
    $null = New-Item -ItemType Directory -Path $stills
    $frames = @($picks.Keys | Sort-Object)
    $filter = ($frames | ForEach-Object { "eq(n\,$_)" }) -join '+'
    Invoke-Frames $movie @('-vf',"select=$filter",'-fps_mode','passthrough','-start_number','1',"$stills\%05d.png")
    $main.artifacts = @(foreach ($file in 'route.avi','events.jsonl','timeline.jsonl','game.log') {
        $source = if ($file -eq 'route.avi') { 'recording' } else { 'input trace' }
        Get-Artifact $Out "$dir\$file" $source 'packaged Voidsworn.exe' ($file -ne 'game.log')
    })
    for ($i=0; $i -lt $frames.Count; $i++) {
        $frame = $frames[$i]
        $name = '{0:D6}_{1}.png' -f $frame,$picks[$frame]
        Rename-Item -LiteralPath ("$stills\{0:D5}.png" -f ($i+1)) -NewName $name
        $path = "$stills\$name"
        Assert-Size $path
        $a = Get-Artifact $Out $path 'still' 'packaged Voidsworn.exe' $true
        $a.frame = $frame
        $a.t_seconds = Get-Seconds ($frame-$zero)
        $a.derived_from = 'main_run/route.avi'
        $main.artifacts += $a
    }
}

function Add-Checkpoint($Out, $Manifest, $Name, $Exe, $Flags, $Required, $Patterns, [string]$ActiveCommit) {
    $dir = "$Out\checkpoints\$Name"
    $null = New-Item -ItemType Directory -Path $dir
    $isYard = $Name -eq 'shipyard'
    $build = if ($isYard) { 'companion (same Voidsworn.pck)' } else { 'packaged Voidsworn.exe' }
    $null = Invoke-Scene $Name $dir $Exe $Flags "$dir\$Required" $Manifest
    if ($Name -eq 'pinned_target') {
        $check = Get-Content -LiteralPath "$dir\ui_check.txt" -Raw -Encoding UTF8
        if ($check -notmatch 'PASS\s+5b_enemy_targeted: .*pinned in range' -or
            $check -notmatch 'checks, 0 failed \(window 1920x1080') { throw 'Target pin not confirmed' }
    }
    $scene = switch ($Name) {
        settings { 'Title settings drawer, fresh defaults' }
        pinned_target { 'Seed 4242, staged damaged enemy pinned in range, onboarding tips off' }
        busy_fight { 'Seed 4242, AI battle, mid-volley fire frames, onboarding tips off' }
        shipyard { 'Scripted Shipyard R6 fleet, seed 3352, V17_37 and armament hover' }
    }
    $cp = [ordered]@{ name = $Name; scene = $scene; source = 'still'; build_provenance = $build; commit = $ActiveCommit
        pck_sha256 = $Manifest.files['Voidsworn.pck'].sha256; in_first_ten_totals = $false; artifacts = @() }
    foreach ($pattern in $Patterns) {
        $images = @(Get-ChildItem -LiteralPath $dir -Filter $pattern -File)
        if (!$images.Count) { throw "Missing $Name checkpoint: $pattern" }
        foreach ($image in $images) {
            $path = $image.FullName
            Assert-Size $path ($isYard -or $Name -eq 'pinned_target')
            $a = Get-Artifact $Out $path 'still' $build $false
            $stamp = Get-Content -LiteralPath "$path.provenance.json" -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($stamp.source_commit -cne $ActiveCommit -or $stamp.source_dirty -or $stamp.source_diff_sha256 -or
                $stamp.image_sha256 -cne $a.sha256 -or $stamp.picture_name -cne $image.Name) {
                throw "Wrong checkpoint provenance: $path"
            }
            $a.provenance = "$($a.path).provenance.json"
            $cp.artifacts += $a
        }
    }
    $Manifest.checkpoints += $cp
}

function New-CapturePacket($Out, $Install, $Real, $Godot, [string]$CommitPin = '', [int]$RouteSeed = $DefaultAcceptanceSeed) {
    $effectiveSeed = if ($PSBoundParameters.ContainsKey('RouteSeed')) { $RouteSeed } else { Resolve-Seed 0 }
    $resolvedPin = Resolve-ExpectedCommit $CommitPin
    $route = Resolve-Route $effectiveSeed
    $game = Join-Path $Install 'Voidsworn.exe'
    $pack = Join-Path $Install 'Voidsworn.pck'
    $main = "$Out\main_run"
    $cp = "$Out\checkpoints"
    $manifest = [ordered]@{
        schema = 1; issue = 3878; status = 'FAILED'; required_commit = $resolvedPin; files = [ordered]@{}
        resolution = '1920x1080'; language = 'en'; ui_scale = '100%'; launches = @()
        main_run = [ordered]@{ seed = $effectiveSeed; sector_enemy = $route.sector_enemy
            route = @('Title','New run','Campaign') + $route.stops
            mode = 'Scripted player-path, 1x game speed, fixed 30 fps movie, windowed, vsync disabled'
            totals = 'Only title-relative events and frames in [0,600] seconds through route end' }
        checkpoints = @(); real_options = [ordered]@{}
        gaps = @('No live human interaction. Frame time is movie time, not wall-clock input latency.',
            'The trace logs decisions, previews and cues. It does not timestamp every press or prove blocked input.',
            'Only listed artifacts are review inputs. Extra proof images and logs are diagnostics.')
    }
    $locks = @()
    try {
        $null = New-Item -ItemType Directory -Path $main,$cp
        $manifest.real_options.before = Get-Options $Real
        # Deny replacement between steps, including a concurrent overnight promotion.
        foreach ($name in 'Voidsworn.exe','Voidsworn.console.exe','Voidsworn.pck') {
            $path = Join-Path $Install $name
            $locks += [IO.File]::Open($path,'Open','Read','Read')
            $manifest.files[$name] = Get-Identity $path
        }
        if ([IO.Path]::GetFileName($Godot) -ine 'Godot_v4.7.2-stable_win64_console.exe') { throw 'Unexpected companion engine' }
        $manifest.companion = Get-Identity $Godot
        $manifest.companion.path = $Godot
        $fresh = Invoke-Scene 'player_path' $main $game @('--disable-vsync','--fixed-fps','30','--write-movie',"$main\route.avi",
            '--','--player-path',"$main\events.jsonl",'--player-path-seed',[string]$effectiveSeed,'--player-path-strict') @("$main\route.avi","$main\events.jsonl") $manifest
        $rows = @(Read-Route $main $fresh $resolvedPin $effectiveSeed)
        $activeCommit = if ($resolvedPin) { $resolvedPin } else { $rows[0].build.commit }
        $manifest.build_info = $rows[0].build
        $manifest.build_info_source = 'res://build_info.json via main_run/events.jsonl run.build'
        $manifest.ship_manifest_sha256 = $rows[0].manifest_sha256
        $manifest.settings = $rows[0].settings
        $manifest.profile_isolated = $rows[0].profile_isolated
        $manifest.user_data_dir = $rows[0].user_data_dir
        Write-Timeline $Out $rows $fresh $manifest

        $window = @('--','--window','1920x1080')
        Add-Checkpoint $Out $manifest 'settings' $game ($window + @('--title-open','settings','--title-shot',
            "$cp\settings\settings.png")) 'settings.png' @('settings.png') $activeCommit
        $battle = $window + @('--seed','4242','--fac','hegemony','--map','belt')
        Add-Checkpoint $Out $manifest 'pinned_target' $game ($battle + @('--shots',"$cp\pinned_target",
            '--ui-shots',"$cp\pinned_target",'--ui-size','1920x1080')) 'ui_check.txt' @('*_5b_enemy_targeted.png') $activeCommit
        Add-Checkpoint $Out $manifest 'busy_fight' $game ($battle + @('--shots',"$cp\busy_fight")) '01_start.png' @('*_fire_*.png') $activeCommit
        # The all_resources preset includes this SceneTree script. Use only the packed
        # resources, never a checkout's res:// or its Git context for the picture stamp.
        $env:PICTURE_SOURCE_REPO = $Out
        Add-Checkpoint $Out $manifest 'shipyard' $Godot @('--main-pack',$pack,'--script','res://ui/campaign/shipyard_r6_shots.gd',
            '--','--out',"$cp\shipyard") 'shots.txt' @('R6_screen_V17_37.png','R6_armament_hover_V17_37.png') $activeCommit
        $manifest.status = 'PASS'
    } catch {
        $manifest.error = $_.Exception.Message
        throw
    } finally {
        foreach ($stream in $locks) { $stream.Dispose() }
        try { Remove-CompletedProfiles $manifest.launches }
        catch { Write-Warning "Kept temporary profile: $($_.Exception.Message)" }
        try {
            $manifest.real_options.after = Get-Options $Real
            $manifest.real_options.unchanged = ($manifest.real_options.before | ConvertTo-Json) -ceq ($manifest.real_options.after | ConvertTo-Json)
            if (!$manifest.real_options.unchanged) { throw 'Ryan options changed or baseline missing' }
        } catch {
            $manifest.status = 'FAILED'
            $manifest.options_error = $_.Exception.Message
            throw
        } finally {
            [IO.File]::WriteAllText("$Out\capture_manifest.json", ($manifest | ConvertTo-Json -Depth 32), $utf8)
        }
    }
}

if ($Library) { return }
$script:exitCode = 1
try {
    if (!$env:OJ_OUT -or !$env:JW_TOOLS -or !$env:JW_FFMPEG -or $env:PC_GPU_ISSUE -ne '3878') {
        throw 'Run through FIRST10MIN_3878.bat'
    }
    $resolvedPin = Resolve-ExpectedCommit $ExpectedCommit -Required
    $resolvedSeed = if ($PSBoundParameters.ContainsKey('Seed')) { $Seed } else { Resolve-Seed 0 }
    foreach ($entry in Get-ChildItem Env:VS_*,Env:PICTURE_*) {
        [Environment]::SetEnvironmentVariable($entry.Name,$null)
    }
    $pc = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
    $real = Join-Path ([Environment]::GetFolderPath('ApplicationData')) $userDir
    New-CapturePacket $env:OJ_OUT "$pc\build\export" $real $env:JW_GODOT $resolvedPin $resolvedSeed
    Write-Host "PASS shared packet. See capture_manifest.json for observed minutes and gaps."
} catch {
    Write-Host "FAILED $($_.Exception.Message) $($_.ScriptStackTrace)"
    exit $script:exitCode
}
