# Windows PowerShell 5.1. Run from any directory with a full advertised SHA or a checkout.
# .\tools\ci\run_local_godot_check.ps1 -Worktree . -Checks res://fx/test/smoke_lighting_check.gd
# Issue 4409: imports come as hard links from the write-protected donors in <PcRoot>\slots\shared_godot when one matches,
# and as a full copy of a warm .godot otherwise. -DonorCache names one cache to copy and skips the donors. -VerifyDonor
# also hashes every linked output (about 9 GB) against the donor's own list. -NoFrictionLog writes no friction line.
[CmdletBinding(DefaultParameterSetName='Worker')]
param(
    [Parameter(Mandatory,ParameterSetName='Review')]
    [ValidatePattern('^[0-9a-fA-F]{40}$')][string]$Head,
    [Parameter(Mandatory,ParameterSetName='Worker')]
    [ValidateNotNullOrEmpty()][string]$Worktree,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$Checks,
    [string]$GodotExe = "$env:USERPROFILE\Downloads\voidsworn_test\godot\Godot_v4.7.2-stable_win64_console.exe",
    [string]$DonorCache,
    [string]$PcRoot = "$env:USERPROFILE\Downloads\voidsworn_test",
    [ValidateRange(0,3600)][int]$PoolLockSec = 30,
    [switch]$VerifyDonor,
    [switch]$UseManifest,
    [switch]$NoFrictionLog,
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

function Get-LfBytes([string]$Path) {
    # Latin-1 keeps every other byte as it is.
    $latin = [Text.Encoding]::GetEncoding(28591)
    return ,$latin.GetBytes($latin.GetString([IO.File]::ReadAllBytes($Path)).Replace("`r`n", "`n"))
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
            $recorded = $Matches[1]
            $stream = [IO.File]::OpenRead($asset)
            try { $actual = $md5.ComputeHash($stream) } finally { $stream.Dispose() }
            if ($recorded -ieq [BitConverter]::ToString($actual).Replace('-', '')) { continue }
            # The PC clones keep LF. A worktree can have the same SVG with CRLF, which draws the same picture.
            if ($asset -like '*.svg' -and
                $recorded -ieq [BitConverter]::ToString($md5.ComputeHash((Get-LfBytes $asset))).Replace('-', '')) { continue }
            $stale++
        }
    } finally { $md5.Dispose() }
    Write-Host "Donor missing=$missing stale=$stale assets=$($assets.Count) $Path"
    return ($outputs.Count -gt 0 -and !$missing -and !$stale)
}

function Copy-CheckTree([string]$Source, [string]$Destination) {
    & robocopy.exe $Source $Destination /E /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XD .git .godot | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copy failed ($LASTEXITCODE) from $Source" }
}

function Write-DonorFriction {
    # R603: a run on this PC that finds no donor to link leaves one line in the friction log. It never fails the run.
    if ($NoFrictionLog -or $env:VS_NO_FRICTION_LOG -eq '1' -or ![IO.Directory]::Exists($PcRoot)) { return }
    $entry = @((Join-Path $repo 'tools/pc/log_friction.js'), '--agent', 'tool', '--seat', 'tool', '--type', 'bare_worktree_imports', '--min', '2',
        '--cause', 'no shared Godot donor could be linked', '--fix', 'let a passing export publish a donor', '--force')
    if ($env:VS_FRICTION_FILE) { $entry += '--file', $env:VS_FRICTION_FILE }
    try { & node @entry *> $null } catch { Write-Host 'The friction log could not be written' }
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

function Initialize-PoolLink {
    if ('VoidswornLocalLink' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class VoidswornLocalLink {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern bool CreateHardLinkW(string link, string target, IntPtr security);
  public static void Create(string link, string target) {
    if (!CreateHardLinkW(link, target, IntPtr.Zero)) throw new Win32Exception(Marshal.GetLastWin32Error());
  }
}
'@
}

function Assert-ProtectedOutput([string]$File) {
    # A link is the donor's own file, so only the deny rule from Set-PayloadReadOnly keeps a check from writing to it.
    $info = [IO.FileInfo]::new($File)
    if (!$info.Exists) { throw "missing donor output $($info.Name)" }
    # These attributes belong to the file, so a cleanup that clears them would change the donor too.
    if ($info.Attributes -band [IO.FileAttributes]'ReadOnly,Hidden,System,ReparsePoint') { throw "donor output $($info.Name) is not a plain file" }
    # Get-Acl gives the same answer 13 times slower, which is seconds over a whole import. PowerShell 7 has only that one.
    $acl = if ($PSVersionTable.PSEdition -eq 'Core') { Get-Acl -LiteralPath $File } else { [IO.File]::GetAccessControl($File, 'Access') }
    $write = [Security.AccessControl.FileSystemRights]'WriteData,AppendData'
    foreach ($rule in $acl.GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier])) {
        if ($rule.IdentityReference.Value -ceq 'S-1-1-0' -and $rule.AccessControlType -eq 'Deny' -and
            ($rule.FileSystemRights -band $write) -eq $write) { return }
    }
    throw "donor output $($info.Name) is not write-protected"
}

function Test-GlobalClass {
    # Godot needs its class cache only for class_name scripts. A match in a string just means a full copy.
    foreach ($file in [IO.Directory]::EnumerateFiles($project, '*.gd', 'AllDirectories')) {
        if ([IO.File]::ReadAllText($file) -cmatch '(?m)^[ \t]*(?:@[^\r\n]*[ \t)])?class_name[ \t]+\w') { return $true }
    }
    return $false
}

function Get-PoolSourceHash([string]$Relative, [string]$Asset) {
    # The publisher's own source identity. $null means that a donor never lists this file (an SVG that names others).
    if ($Asset -like '*.svg') {
        $lf = Join-Path $scratch 'lf.svg'
        [IO.File]::WriteAllBytes($lf, (Get-LfBytes $Asset))
        return Get-SharedImportSourceHash $scratch 'lf.svg' $lf
    }
    return Get-SharedImportSourceHash $project $Relative $Asset
}

function Get-ImportOptionText([string]$Text) {
    # Each checkout generates its own uid for the same options.
    return ($Text.Replace("`r`n", "`n") -creplace '(?m)^uid="uid://[a-z0-9]+"\n', '')
}

function Test-PoolRow($Row, [string]$Asset, [string]$SourceHash) {
    if ($Row.Entry.source -ine $SourceHash) { return $false }
    $sidecar = "$Asset.import"
    if (![IO.File]::Exists($sidecar)) { return ([bool]$Row.Entry.generated -and [bool]$Row.SidecarBytes) }
    if ((Get-SharedFileHash $sidecar) -ieq $Row.Entry.options) { return $true }
    return ($Row.SidecarBytes -and (Get-ImportOptionText ([IO.File]::ReadAllText($sidecar))) -ceq
        (Get-ImportOptionText (ConvertFrom-SharedTextBytes $Row.SidecarBytes)))
}

function Undo-PoolFiles([int]$From = 0) {
    # Take the names away one by one. Remove-Item -Force could change an attribute of the donor's file first.
    for ($i = $poolFiles.Count - 1; $i -ge $From; $i--) {
        if ([IO.File]::Exists($poolFiles[$i])) { Remove-SharedLink $poolFiles[$i] }
        $poolFiles.RemoveAt($i)
    }
}

function Add-PoolRows([string]$Donor, [string]$ReadyHash, $Rows, [string]$Imported) {
    $lock = Open-PayloadReadLock $pool $PoolLockSec
    if (!$lock) { throw 'the pool has no lock file' }
    try {
        if ((Get-SharedFileHash (Resolve-SharedSafePath $Donor 'ready.json')) -cne $ReadyHash) { throw 'the donor changed' }
        foreach ($match in $Rows) {
            foreach ($name in $match.Row.Outputs) {
                $from = [IO.Path]::Combine($match.Row.DataDir, $name)
                $to = [IO.Path]::Combine($Imported, $name)
                Assert-ProtectedOutput $from
                [VoidswornLocalLink]::Create($to, $from)
                $poolFiles.Add($to)
            }
        }
    } finally { $lock.Dispose() }
    foreach ($match in $Rows) {
        if ($VerifyDonor) {
            # The deny rule stays when the lock is gone, so these are the bytes the checks will read.
            foreach ($name in $match.Row.Outputs) {
                if ((Get-SharedFileHash ([IO.Path]::Combine($Imported, $name))) -ine $match.Row.ExpectedHashes[$name]) {
                    throw "donor output $name does not match its recorded hash"
                }
            }
        }
        # Private files. Godot may write to these.
        $private = @{ ([IO.Path]::Combine($Imported, "$($match.Row.Stem).md5")) = $match.Row.StampBytes }
        if (![IO.File]::Exists("$($match.Asset).import")) { $private["$($match.Asset).import"] = $match.Row.SidecarBytes }
        foreach ($file in $private.Keys) {
            Write-SharedNewFile $file $private[$file]
            $poolFiles.Add($file)
        }
    }
}

function Import-PoolDonor([string]$Imported) {
    # Links what the donors of issue 4359 prove and returns the assets they do not cover. Throws when nothing can be linked.
    # The helpers expect a missing JSON property to read as null.
    Set-StrictMode -Off
    if (Test-GlobalClass) { throw 'the project declares a class_name' }
    # The key counts every byte of project.godot, and a donor comes from an LF clone or from a CRLF checkout.
    $settings = Join-Path $scratch 'project.lf'
    [IO.File]::WriteAllBytes($settings, (Get-LfBytes (Join-Path $project 'project.godot')))
    $latin = [Text.Encoding]::GetEncoding(28591)
    [IO.File]::WriteAllText("$settings.crlf", $latin.GetString([IO.File]::ReadAllBytes($settings)).Replace("`n", "`r`n"), $latin)
    $compat = foreach ($file in $settings, "$settings.crlf") { Get-SharedImportCompat (Get-SharedGodotEngineHash $GodotExe) (Get-SharedProjectHash $file) '--headless --import' }
    $keys = @($compat) + @($compat | ForEach-Object { $_.Substring(0, 16) })
    $donors = @([IO.DirectoryInfo]::new($pool).GetDirectories('import-*') | Where-Object {
        $_.Name -cmatch $script:sharedDonorPattern -and $keys -ccontains $Matches[2] -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint)
    } | Sort-Object { $_.Name.Length }, @{ Expression = 'LastWriteTimeUtc'; Descending = $true })
    if (!$donors.Count) { throw "no donor for key $compat" }
    Initialize-PoolLink
    $left = New-Object Collections.Generic.List[string]
    $pending = [ordered]@{}
    foreach ($asset in $assets) {
        if (Test-KeepImport "$asset.import") { continue }
        $relative = $asset.Substring($project.Length + 1).Replace('\','/')
        $hash = Get-PoolSourceHash $relative $asset
        if ($hash) { $pending[$relative] = @{ Asset = $asset; Hash = $hash } } else { $left.Add($asset) }
    }
    [void][IO.Directory]::CreateDirectory($Imported)
    foreach ($donor in $donors) {
        if (!$pending.Count) { break }
        $start = $poolFiles.Count
        try {
            $readyHash = Get-SharedFileHash (Resolve-SharedSafePath $donor.FullName 'ready.json')
            $rows = @(foreach ($row in (Read-SharedDonorManifest $donor.FullName $compat)) {
                $want = $pending[$row.Res]
                if ($want -and (Test-PoolRow $row $want.Asset $want.Hash)) { @{ Row = $row; Asset = $want.Asset } }
            })
            if (!$rows.Count) { continue }
            Add-PoolRows $donor.FullName $readyHash $rows $Imported
            foreach ($match in $rows) { $pending.Remove($match.Row.Res) }
            Write-Host "Hard-linked $($rows.Count) assets from $($donor.Name)"
        } catch {
            Write-Host "Donor $($donor.Name) not used: $($_.Exception.Message)"
            Undo-PoolFiles $start
        }
    }
    if (!$poolFiles.Count) { throw 'no donor output could be linked' }
    foreach ($item in $pending.Values) { $left.Add($item.Asset) }
    return ,$left.ToArray()
}

function Copy-WarmAssets([string[]]$Left, [string]$Imported) {
    # The few files no donor covers, from a warm cache that has every one of them.
    $stems = @{}
    foreach ($asset in $Left) {
        $stems[(Get-SlotImportBasename ('godot/' + $asset.Substring($project.Length + 1).Replace('\','/')))] = $true
    }
    foreach ($file in [IO.Directory]::EnumerateFiles((Join-Path $DonorCache 'imported'))) {
        $name = [IO.Path]::GetFileName($file)
        if ($name -cmatch '^(.+-[a-f0-9]{32})\.' -and $stems.ContainsKey($Matches[1])) { [IO.File]::Copy($file, (Join-Path $Imported $name)) }
    }
    Copy-ImportSidecars
    Write-Host "Copied $($Left.Count) assets from $DonorCache"
}

function Find-WarmCache([string[]]$Paths, [string[]]$Needed) {
    foreach ($candidate in $Paths) {
        if (!$candidate -or !(Test-Path -LiteralPath $candidate -PathType Container)) { continue }
        $resolved = (Get-Item -LiteralPath $candidate -Force).FullName
        if (Test-WarmCache -Path $resolved -Project $project -Assets $Needed) { return $resolved }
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
$usePool = !$DonorCache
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
        # The game build on this PC comes last. A worktree elsewhere has no other warm cache by default.
        Join-Path $PcRoot 'build/godot/.godot'
    )
}

$temp = (Get-Item -LiteralPath $env:TEMP).FullName
$scratch = $null
$active = New-Object Collections.ArrayList
$poolFiles = New-Object Collections.Generic.List[string]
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
    $cache = Join-Path $project '.godot'
    $linked = $false
    $helper = Join-Path $repo 'tools/pc/shared_godot_import.ps1'
    if ($usePool -and [IO.Path]::DirectorySeparatorChar -eq '\' -and [IO.File]::Exists($helper) -and
        [IO.Directory]::Exists((Join-Path $PcRoot 'slots/shared_godot'))) {
        try {
            . $helper
            $pool = Get-SharedImportRoot $PcRoot
            $imported = Join-Path $cache 'imported'
            $left = Import-PoolDonor $imported
            if ($left.Count) {
                $DonorCache = Find-WarmCache $candidates $left
                if (!$DonorCache) { throw "no warm cache has the $($left.Count) assets that no donor covers" }
                Copy-WarmAssets $left $imported
            }
            [IO.File]::WriteAllText((Join-Path $cache 'global_script_class_cache.cfg'), "list=[]`n")
            $linked = $true
        } catch {
            Write-Host "Copying the import cache instead of linking it: $($_.Exception.Message)"
            Undo-PoolFiles
            if ([IO.Directory]::Exists($cache)) { [IO.Directory]::Delete($cache, $true) }
            $DonorCache = $null
        }
    }
    if (!$linked) {
        if ($usePool) { Write-DonorFriction }
        $DonorCache = Find-WarmCache $candidates $assets
        if (!$DonorCache) { throw 'Missing or stale warm donor cache. Supply a fresh -DonorCache or VS_DONOR_CACHE.' }
        Copy-ImportSidecars
        Copy-CheckTree $DonorCache $cache
    }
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
            # Linked names go first. Until they have, nothing here may touch their attributes.
            try { Undo-PoolFiles } catch { Start-Sleep -Milliseconds 250; continue }
            Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $scratch) { Start-Sleep -Milliseconds 250 }
        }
        if (Test-Path -LiteralPath $scratch) { throw "Cleanup failed for $scratch" }
        Write-Host "Cleaned $scratch"
    }
}
