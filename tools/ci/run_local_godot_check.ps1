# Windows PowerShell 5.1. Run from any directory with a full advertised SHA or a checkout.
# .\tools\ci\run_local_godot_check.ps1 -Worktree . -Checks res://fx/test/smoke_lighting_check.gd
[CmdletBinding(DefaultParameterSetName='Worker')]
param(
    [Parameter(Mandatory,ParameterSetName='Review')]
    [ValidatePattern('^[0-9a-fA-F]{40}$')][string]$Head,
    [Parameter(Mandatory,ParameterSetName='Worker')]
    [ValidateNotNullOrEmpty()][string]$Worktree,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$Checks,
    [string]$GodotExe = "$env:USERPROFILE\Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe",
    [string]$DonorCache,
    [switch]$UseManifest,
    [ValidateRange(1,64)][int]$Jobs = 1,
    [ValidateRange(1,86400)][int]$TimeoutSec = 180
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '../..')).FullName

function Get-ImportSources([string]$Directory) {
    if ([IO.File]::Exists((Join-Path $Directory '.gdignore'))) { return }
    foreach ($item in [IO.DirectoryInfo]::new($Directory).EnumerateFileSystemInfos()) {
        if ($item.Name.StartsWith('.') -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        if ($item -is [IO.DirectoryInfo]) {
            Get-ImportSources $item.FullName
        } elseif ($item.Extension -match '^\.(png|jpe?g|webp|svg|ogg|wav|mp3|ttf|otf|glb|gltf)$' -or
                  [IO.File]::Exists($item.FullName + '.import')) {
            $item.FullName
        }
    }
}

function Test-KeepImport([string]$ImportPath) {
    if (![IO.File]::Exists($ImportPath)) { return $false }
    $inRemap = $false
    foreach ($line in [IO.File]::ReadAllLines($ImportPath)) {
        $trimmed = $line.Trim()
        if ($trimmed -match '^\[(.+)\]$') {
            $inRemap = ($Matches[1] -ceq 'remap')
            continue
        }
        if ($inRemap -and $trimmed -ceq 'importer="keep"') { return $true }
    }
    return $false
}

function Test-WarmCache([string]$Path, [string]$Project, [string[]]$Assets) {
    $imported = Join-Path $Path 'imported'
    if (!(Test-Path -LiteralPath (Join-Path $Path 'global_script_class_cache.cfg') -PathType Leaf)) { return $false }
    if (!(Test-Path -LiteralPath $imported -PathType Container)) { return $false }
    $donorProject = Split-Path -Parent $Path
    $missing = 0
    $stale = 0
    $outputs = @{}
    foreach ($file in [IO.Directory]::EnumerateFiles($imported)) {
        if ([IO.Path]::GetFileName($file) -cmatch '^(.+-[a-f0-9]{32})\.(?!md5$).+$') { $outputs[$Matches[1]] = $true }
    }
    # Godot keys the stamp by res:// path, but source_md5 covers the actual snapshot bytes.
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        foreach ($asset in $assets) {
            if (Test-KeepImport "$asset.import") {
                continue
            }
            $relative = $asset.Substring($project.Length + 1).Replace('\','/')
            $digest = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes("res://$relative"))
            $stem = [IO.Path]::GetFileName($asset) + '-' + [BitConverter]::ToString($digest).Replace('-', '').ToLowerInvariant()
            $stamp = Join-Path $imported "$stem.md5"
            if (!$outputs.ContainsKey($stem) -or ![IO.File]::Exists($stamp) -or
                (![IO.File]::Exists("$asset.import") -and ![IO.File]::Exists((Join-Path $donorProject "$relative.import")))) {
                $missing++
                continue
            }
            if ([IO.File]::ReadAllText($stamp) -cnotmatch '(?m)^source_md5="([a-fA-F0-9]{32})"\r?$') {
                $stale++
                continue
            }
            $stream = [IO.File]::OpenRead($asset)
            try { $actual = $md5.ComputeHash($stream) } finally { $stream.Dispose() }
            if ($Matches[1] -ine [BitConverter]::ToString($actual).Replace('-', '')) { $stale++ }
        }
    } finally { $md5.Dispose() }
    Write-Host "Donor missing=$missing stale=$stale assets=$($assets.Count) $Path"
    return ($outputs.Count -gt 0 -and !$missing -and !$stale)
}

function Copy-CheckTree([string]$Source, [string]$Destination) {
    & robocopy.exe $Source $Destination /E /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD .git .godot | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copy failed ($LASTEXITCODE) from $Source" }
}

function Resolve-ReviewPin {
    $pin = & git -C $repo rev-parse --verify "$Head^{commit}"
    if ($LASTEXITCODE -ne 0 -or $pin -ne $Head) { throw "Invalid commit $Head" }
    $refs = & git -C $repo ls-remote origin 'refs/heads/*' 'refs/pull/*/head'
    if ($LASTEXITCODE -ne 0 -or !($refs -match "^$pin\s")) { throw "No live origin pin for $pin" }
    return $pin
}

function Export-ReviewProject([string]$Pin) {
    $archive = Join-Path $scratch 'project.tar'
    & git -C $repo -c core.autocrlf=false archive --format=tar "--output=$archive" $Pin -- godot
    if ($LASTEXITCODE -ne 0) { throw "Archive failed for $Pin" }
    # Git for Windows can put GNU tar first on PATH. It treats drive letters as hosts.
    $tarExe = 'tar'
    if ($env:WINDIR) {
        $tarExe = Join-Path $env:WINDIR 'System32\tar.exe'
        if (!(Test-Path -LiteralPath $tarExe -PathType Leaf)) { $tarExe = 'tar.exe' }
    }
    & $tarExe -xf $archive -C $scratch
    if ($LASTEXITCODE -ne 0) { throw "Extraction failed for $Pin" }
    Write-Host "Verified and archived $Pin"
}

function Copy-ImportSidecars {
    # A warm project also has ignored *.import remaps next to its assets.
    # Only fill gaps for files in this snapshot. Never replace a tracked remap.
    $donorProject = Split-Path -Parent $DonorCache
    foreach ($asset in $assets) {
        $remap = $asset + '.import'
        $from = $donorProject + $remap.Substring($project.Length)
        if (![IO.File]::Exists($remap) -and [IO.File]::Exists($from)) {
            [IO.File]::Copy($from, $remap)
        }
    }
}

function Start-Check([string]$Check, [int]$Index) {
    if (!(Test-Path -LiteralPath (Join-Path $project $Check.Substring(6)) -PathType Leaf)) {
        throw "Missing check $Check"
    }
    # onboarding_test checks this path relative to OS.get_temp_dir() before touching user://.
    $tempDir = Join-Path $scratch "godot_checks/xdg/$Index"
    $profileDir = Join-Path $tempDir "voidsworn-onboarding-$Index/profile"
    [void][IO.Directory]::CreateDirectory($profileDir)
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $GodotExe
    $info.WorkingDirectory = $scratch
    $info.Arguments = '--headless --path "{0}" --script "{1}" --log-file "{2}"' -f $project,$Check,(Join-Path $profileDir 'godot.log')
    if ($manifest.ContainsKey($Check)) {
        $row = $manifest[$Check]
        if ($row[2] -eq 'userdir') { $info.Arguments += ' -- "' + $profileDir + '"' }
        elseif ($row[2] -ne '-' -and $row[2] -notlike 'step:*') { throw "Unsupported setup for $Check" }
        if ($row[3] -ne '-') {
            if ($row[3] -notmatch '^[\w./: -]+$') { throw "Unsupported arguments for $Check" }
            if ($row[2] -ne 'userdir') { $info.Arguments += ' --' }
            $info.Arguments += ' ' + $row[3]
        }
    }
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.EnvironmentVariables['TEMP'] = $tempDir
    $info.EnvironmentVariables['TMP'] = $tempDir
    foreach ($name in 'APPDATA','LOCALAPPDATA','XDG_DATA_HOME') {
        $info.EnvironmentVariables[$name] = $profileDir
    }
    $process = [Diagnostics.Process]::Start($info)
    $task = [pscustomobject]@{
        Name = $Check
        Log = Join-Path $profileDir 'godot.log'
        Process = $process
        Timer = [Diagnostics.Stopwatch]::StartNew()
        Stdout = $null
        Stderr = $null
    }
    [void]$active.Add($task)
    $task.Stdout = $process.StandardOutput.ReadToEndAsync()
    $task.Stderr = $process.StandardError.ReadToEndAsync()
}

function Stop-Check($Process) {
    try {
        if ($Process.HasExited) { return }
        # The console launcher can have an engine child. Only target this run's process tree.
        # PS 5.1 can throw on redirected stderr when the PID exits before taskkill sees it.
        try { & taskkill.exe /PID $Process.Id /T /F 2>$null | Out-Null }
        catch { if (!$Process.HasExited) { Write-Warning $_ } }
        if (!$Process.WaitForExit(5000)) {
            $Process.Kill()
            if (!$Process.WaitForExit(5000)) { Write-Warning "Check PID $($Process.Id) did not exit" }
        }
    } catch {
        # A late exit can also race Kill(). Preserve the timeout and continue the batch.
        Write-Warning $_
    } finally {
        try { $Process.Dispose() } catch { Write-Warning $_ }
    }
}

# Also accept comma-separated values from powershell.exe -File (no array binding there).
$Checks = @($Checks -split ',')
foreach ($check in $Checks) {
    if ($check -cnotmatch '^res://(?:[\w-]+/)*[\w.-]+\.gd$') { throw "Invalid check path $check" }
}
if (Test-Path -LiteralPath $GodotExe -PathType Leaf) {
    $GodotExe = (Get-Item -LiteralPath $GodotExe).FullName
} else {
    $GodotExe = (Get-Command -Name $GodotExe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
}
if (![IO.File]::Exists($GodotExe) -or $GodotExe -notlike '*.exe') { throw 'Expected a Godot executable' }
if ($Worktree) {
    $source = (Get-Item -LiteralPath $Worktree).FullName
    if (Test-Path -LiteralPath (Join-Path $source 'godot/project.godot')) { $source = Join-Path $source 'godot' }
    if (!(Test-Path -LiteralPath (Join-Path $source 'project.godot') -PathType Leaf)) { throw 'Missing worktree project.godot' }
}
if ($DonorCache) {
    $candidates = @($DonorCache)
} else {
    $projectRoot = Join-Path $repo 'godot'
    if ($Worktree) { $projectRoot = $source }
    $checkout = Split-Path -Parent $projectRoot
    $candidates = @(
        $env:VS_DONOR_CACHE
        Join-Path $checkout '../build/godot/.godot'
        Join-Path $checkout 'build/godot/.godot'
        Join-Path $projectRoot '.godot'
        "$env:USERPROFILE\.t3\worktrees\t3_neon\t3-9c87dd52-cf05944f0ce1747e\godot\.godot"
    )
}

$temp = (Get-Item -LiteralPath $env:TEMP).FullName
$scratch = $null
$active = New-Object Collections.ArrayList
$failed = 0
try {
    if ($Head) { $pin = Resolve-ReviewPin }
    $target = Join-Path $temp ('vs_local_check_' + [guid]::NewGuid().ToString('N'))
    $scratch = (New-Item -ItemType Directory -Path $target).FullName
    $project = Join-Path $scratch 'godot'
    Write-Host "Scratch $scratch"
    if ($Head) { Export-ReviewProject $pin } else { Copy-CheckTree $source $project }
    $manifest = @{}
    if ($UseManifest) {
        foreach ($line in [IO.File]::ReadLines((Join-Path $project 'tools/ci/godot_checks.txt'))) {
            if (!$line.StartsWith('headless|')) { continue }
            $row = $line.Split('|')
            $manifest['res://' + $row[1]] = $row
        }
    }
    $assets = @(Get-ImportSources $project)
    $DonorCache = $null
    foreach ($candidate in $candidates) {
        if (!$candidate -or !(Test-Path -LiteralPath $candidate -PathType Container)) { continue }
        $resolved = (Get-Item -LiteralPath $candidate -Force).FullName
        if (Test-WarmCache -Path $resolved -Project $project -Assets $assets) {
            $DonorCache = $resolved
            break
        }
    }
    if (!$DonorCache) { throw 'Missing or stale warm donor cache. Supply a fresh -DonorCache or VS_DONOR_CACHE.' }
    Copy-ImportSidecars
    $cache = Join-Path $project '.godot'
    Copy-CheckTree $DonorCache $cache
    if (![IO.File]::Exists((Join-Path $cache 'global_script_class_cache.cfg')) -or
        ![IO.Directory]::Exists((Join-Path $cache 'imported'))) { throw 'Incomplete cache copy' }
    $next = 0
    while ($next -lt $Checks.Count -or $active.Count) {
        while ($next -lt $Checks.Count -and $active.Count -lt $Jobs) {
            try { Start-Check $Checks[$next] $next }
            catch {
                Write-Host "FAIL $($Checks[$next]) $($_.Exception.Message)"
                $failed++
            }
            $next++
        }
        foreach ($task in $active.ToArray()) {
            $proc = $task.Process
            if (!$proc.HasExited -or !$task.Stdout.IsCompleted -or !$task.Stderr.IsCompleted) {
                if ($task.Timer.Elapsed.TotalSeconds -lt $TimeoutSec) { continue }
                Stop-Check $proc
                $active.Remove($task)
                Write-Host "FAIL $($task.Name) Timeout after $TimeoutSec seconds"
                $failed++
                continue
            }
            $log = $task.Stdout.Result + [Environment]::NewLine + $task.Stderr.Result
            Write-Host $log.Trim()
            # Passing assertions can describe an expected failure, as in flash_verdict_check.
            $failure = '(?m)^\s*FAIL\b|^(?!\s*(?:ok|PASS|SKIP)\b).*:\s*FAIL\b|SCRIPT ERROR:|Parse Error'
            $hasError = $log -cmatch $failure
            if (!$hasError -and [IO.File]::Exists($task.Log)) {
                $errors = [IO.File]::ReadAllLines($task.Log) -cmatch $failure
                $hasError = [bool]$errors
                if ($hasError) { Write-Host ($errors -join [Environment]::NewLine) }
            }
            if ($proc.ExitCode -ne 0 -or $hasError) {
                Write-Host "FAIL $($task.Name) (exit $($proc.ExitCode))"
                $failed++
            } elseif ($log -cmatch '(?m)^CI_CHECK_SKIPPED:(.*)$') {
                Write-Host "SKIP $($task.Name) $($Matches[1])"
            } else { Write-Host "PASS $($task.Name)" }
            $active.Remove($task)
            $proc.Dispose()
        }
        if ($active.Count) { Start-Sleep -Milliseconds 50 }
    }
    if ($failed) { throw "$failed Godot check(s) failed" }
} finally {
    foreach ($task in $active) { Stop-Check $task.Process }
    if ($scratch -and (Test-Path -LiteralPath $scratch)) {
        $owned = Get-Item -LiteralPath $scratch -Force
        if ($owned.Parent.FullName -ne $temp -or $owned.FullName -ne $scratch -or
            ($owned.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe cleanup path $scratch" }
        for ($attempt = 0; $attempt -lt 4 -and (Test-Path -LiteralPath $scratch); $attempt++) {
            Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $scratch) { Start-Sleep -Milliseconds 250 }
        }
        if (Test-Path -LiteralPath $scratch) { throw "Cleanup failed for $scratch" }
        Write-Host "Cleaned $scratch"
    }
}
