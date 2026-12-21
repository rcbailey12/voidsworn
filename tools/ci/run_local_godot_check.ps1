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
    [ValidateRange(1,64)][int]$Jobs = 1,
    [ValidateRange(1,86400)][int]$TimeoutSec = 180
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
$repo = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '../..')).FullName

function Test-WarmCache([string]$Path) {
    $imported = Join-Path $Path 'imported'
    if (!(Test-Path -LiteralPath (Join-Path $Path 'global_script_class_cache.cfg') -PathType Leaf)) { return $false }
    if (!(Test-Path -LiteralPath $imported -PathType Container)) { return $false }
    return [bool]([IO.Directory]::EnumerateFiles($imported) | Select-Object -First 1)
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
    foreach ($asset in [IO.Directory]::EnumerateFiles($project, '*', 'AllDirectories')) {
        $remap = $asset + '.import'
        $from = $donorProject + $remap.Substring($project.Length)
        if (![IO.File]::Exists($remap) -and [IO.File]::Exists($from)) {
            [IO.File]::Copy($from, $remap)
        }
    }
}

function Start-Check([string]$Check, [int]$Index) {
    $profileDir = Join-Path $scratch "godot_checks/xdg/$Index"
    [void][IO.Directory]::CreateDirectory($profileDir)
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $GodotExe
    $info.WorkingDirectory = $scratch
    $info.Arguments = '--headless --path "{0}" --script "{1}" --log-file "{2}"' -f $project,$Check,(Join-Path $profileDir 'godot.log')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($name in 'APPDATA','LOCALAPPDATA','XDG_DATA_HOME','TEMP','TMP') {
        $info.EnvironmentVariables[$name] = $profileDir
    }
    $process = [Diagnostics.Process]::Start($info)
    $task = [pscustomobject]@{
        Name = $Check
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
    if (!$Process.HasExited) {
        # The console launcher can have an engine child. Only target this run's process tree.
        & taskkill.exe /PID $Process.Id /T /F 2>$null | Out-Null
        if (!$Process.WaitForExit(5000)) { $Process.Kill(); $Process.WaitForExit() }
    }
    $Process.Dispose()
}

# Also accept comma-separated values from powershell.exe -File (no array binding there).
$Checks = @($Checks -split ',')
foreach ($check in $Checks) {
    if ($check -cnotmatch '^res://(?:[\w-]+/)*[\w.-]+\.gd$') { throw "Invalid check path $check" }
}
$GodotExe = (Get-Item -LiteralPath $GodotExe).FullName
if (![IO.File]::Exists($GodotExe) -or $GodotExe -notlike '*.exe') { throw 'Expected a Godot executable' }
if ($Worktree) {
    $source = (Get-Item -LiteralPath $Worktree).FullName
    if (Test-Path -LiteralPath (Join-Path $source 'godot/project.godot')) { $source = Join-Path $source 'godot' }
    if (!(Test-Path -LiteralPath (Join-Path $source 'project.godot') -PathType Leaf)) { throw 'Missing worktree project.godot' }
}
if (!$DonorCache) {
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
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-WarmCache $candidate)) {
            $DonorCache = $candidate
            break
        }
    }
}
if (!$DonorCache -or !(Test-WarmCache $DonorCache)) { throw 'Missing warm donor cache. Supply -DonorCache.' }
$DonorCache = (Get-Item -LiteralPath $DonorCache -Force).FullName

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
    foreach ($check in $Checks) {
        if (!(Test-Path -LiteralPath (Join-Path $project $check.Substring(6)) -PathType Leaf)) {
            throw "Missing check $check"
        }
    }
    Copy-ImportSidecars
    $cache = Join-Path $project '.godot'
    Copy-CheckTree $DonorCache $cache
    if (!(Test-WarmCache $cache)) { throw 'Incomplete cache copy' }
    $next = 0
    while ($next -lt $Checks.Count -or $active.Count) {
        while ($next -lt $Checks.Count -and $active.Count -lt $Jobs) {
            Start-Check $Checks[$next] $next
            $next++
        }
        foreach ($task in $active.ToArray()) {
            $proc = $task.Process
            if (!$proc.HasExited -or !$task.Stdout.IsCompleted -or !$task.Stderr.IsCompleted) {
                if ($task.Timer.Elapsed.TotalSeconds -lt $TimeoutSec) { continue }
                throw "Timeout after $TimeoutSec seconds for $($task.Name)"
            }
            $log = $task.Stdout.Result + [Environment]::NewLine + $task.Stderr.Result
            Write-Host $log.Trim()
            if ($proc.ExitCode -ne 0 -or $log -match 'SCRIPT ERROR|Parse Error' -or $log -cmatch '\bFAIL\b') {
                Write-Host "FAIL $($task.Name) (exit $($proc.ExitCode))"
                $failed++
            } else { Write-Host "PASS $($task.Name)" }
            $active.Remove($task)
            $proc.Dispose()
        }
        if ($active.Count) { Start-Sleep -Milliseconds 50 }
    }
    if ($failed) { throw "$failed Godot check(s) failed" }
} finally {
    foreach ($task in $active) {
        try { Stop-Check $task.Process } catch { Write-Warning $_ }
    }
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
