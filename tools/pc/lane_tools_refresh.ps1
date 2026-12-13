# Refresh a lane's tools before its chain calls the runner. Windows PowerShell 5.1.
# Issue 1194: -WithToolsLive refreshes a build and the watchdog from the same main fetch. -Build tools_live alone
# installs the one canonical tools copy every job and every tmo.bat uses: Downloads\voidsworn_test\tools_live\<version>\
# (a verified, never-edited copy of main's tools folder with its own hashes.txt) named by tools_live\current.txt.
# A new version never touches a running job's copy. Old lane backups and old tools_live versions rotate instead of
# stopping the refresh: an old backup goes only when every file in it is kept elsewhere, an old version only when it was
# replaced more than a day ago and no running process names it.
param(
  [Parameter(Mandatory = $true)]
  [ValidateSet('build_b', 'build_c', 'build_d', 'build_e', 'build_f', 'build_g', 'build_h', 'build_i', 'build_j', 'build_k', 'build_l', 'build_m', 'work217', 'build', 'tools_live')]
  [string]$Build,
  # R417 (Ryan, Nov 22 2026): -NoRotate installs or refreshes and deletes nothing (no old tools_live version, no old
  # backup), so a relayed install needs no new yes from him. The rotation then waits for a run without it.
  [switch]$NoRotate,
  # Load only the shared rotation functions into the janitor's local scope.
  [switch]$BackupLibrary,
  [switch]$WithToolsLive,
  # The GPU watcher can request this receipt with -Build tools_live alone while build is busy.
  [string]$PreparedToolsFile
)

$ErrorActionPreference = 'Stop'
$Build = $Build.ToLowerInvariant()
$root = Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'
$seat = @{ build_b = 'board'; build_c = 'board_b'; build_d = 'board_c'; build_e = 'board_d'; build_f = 'board_e'; build_g = 'board_f'; build_h = 'board_g'; build_i = 'board_h'; build_j = 'board_i'; build_k = 'board_j'; build_l = 'board_k'; build_m = 'board_l'; work217 = 'work217'; build = 'build'; tools_live = 'tools_live' }[$Build]
$liveTools = Join-Path $root "$Build\tools"
$liveRoot = Join-Path $root 'tools_live'
$keepBackups = 3
# The watchdog, slot and step helper files a job runs; hashcheck strict stops a job when one differs (issue 1194).
$hashedFiles = @('tmo.bat', 'run_timeout.ps1', 'gpu_slots.js', 'facts.json', 'gpu_queue.js', 'job_wrap.bat', 'runner_common.ps1', 'jobs\opus_job_head.bat', 'jobs\opus_job_head.ps1', 'jobs\slot_payloads.ps1')
$logPath = Join-Path $root 'lane_tools_refresh.txt'
$sourceRoot = Join-Path $root 'lane_tools_source'
$sourceRepo = Join-Path $sourceRoot 'main.git'
$backupRoot = Join-Path $root 'runner_backups'
$origin = 'https://github.com/rcbailey12/voidsworn.git'
$ref = 'refs/remotes/origin/main'

function Write-Step([string]$Message) {
  if ($BackupLibrary) { Log $Message; return }
  $line = '{0:yyyy-MM-ddTHH:mm:ssZ} {1} {2}' -f [DateTime]::UtcNow, $Build, $Message
  [IO.File]::AppendAllText($logPath, $line + [Environment]::NewLine)
  Write-Host $line
}

function Assert-IdleLane {
  # tools_live versions are never edited in place, so a running job is never in the way.
  if ($seat -eq 'tools_live') { return }
  if ($seat -eq 'build') {
    # The main queue runs its jobs from build\; the watcher refreshes between jobs, so any running job refuses.
    $running = Join-Path $root 'queue\running'
    if ((Test-Path -LiteralPath $running) -and @(Get-ChildItem -LiteralPath $running -File -Filter '*.bat').Count) {
      throw "refused: a queue job is still running in $running"
    }
    return
  }
  $seatRoot = Join-Path $root $seat
  $statusFiles = foreach ($issue in Get-ChildItem -LiteralPath $seatRoot -Directory -Filter 'issue-*') {
    if ($seat -eq 'work217') {
      if ($issue.Name -notmatch '^issue-\d+-[a-z0-9]+$') { continue }
      foreach ($run in Get-ChildItem -LiteralPath $issue.FullName -Directory) {
        if ($run.Name -match '^\d{8}_\d{6}$') { Join-Path $run.FullName 'out\status.json' }
      }
    } elseif ($issue.Name -match '^issue-\d+$') {
      Join-Path $issue.FullName 'status.json'
    }
  }
  foreach ($file in $statusFiles) {
    if (-not (Test-Path -LiteralPath $file)) { continue }
    try {
      $state = [IO.File]::ReadAllText($file) | ConvertFrom-Json
      if (-not $state.status) { throw 'missing status' }
    } catch {
      throw "refused: cannot verify runner status at $file"
    }
    if ($state.status -eq 'running') {
      # We hold the lane/slot lock. Fail closed when the process list is unavailable or still names the job.
      # The issue number must stand alone, not inside a hex hash or longer word.
      $issueNo = [regex]::Match($file, 'issue-(\d+)').Groups[1].Value
      if ($issueNo) {
        $commands = Get-RunningCommandLines
        if ($null -ne $commands -and
            -not @($commands | Where-Object { $_ -and $_ -match "(?<![0-9A-Za-z])$issueNo(?![0-9A-Za-z])" }).Count) {
          Assert-PlainPath (Get-Item -LiteralPath $file -Force)
          $state.status = 'failed'
          $state | Add-Member reason 'runner ended without closing its status; no live process found' -Force
          $state | Add-Member finished ([DateTime]::UtcNow.ToString('o')) -Force
          # Keep the claim receipt for the next runner to reconcile. Never change GitHub from a tools refresh.
          $tempStatus = "$file.$([guid]::NewGuid().ToString('N')).tmp"
          [IO.File]::WriteAllText($tempStatus, ($state | ConvertTo-Json -Depth 12))
          [IO.File]::Replace($tempStatus, $file, [NullString]::Value)
          Write-Step "cleared stale running record (no live process): $file"
          continue
        }
      }
      throw "refused: job still running at $file"
    }
  }
}

function Invoke-SourceGit([string]$Step, [string[]]$Arguments) {
  # The only remote is public. Suppress native output and prevent credential helpers and prompts.
  $ErrorActionPreference = 'Continue'
  $output = & git.exe -c credential.helper= -c credential.interactive=false -c core.askPass= `
    -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=60 -c core.autocrlf=false -c http.sslBackend=openssl -c maintenance.auto=false -c gc.auto=0 @Arguments 2>$null
  if ($LASTEXITCODE -ne 0) { throw "$Step failed (git exit $LASTEXITCODE)" }
  return $output
}

function Assert-PlainPath($Item) {
  if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "refused: linked path at $($Item.FullName)"
  }
}

function Get-ToolFiles([string]$Directory) {
  Assert-PlainPath (Get-Item -LiteralPath $Directory -Force)
  foreach ($item in Get-ChildItem -LiteralPath $Directory -Force) {
    Assert-PlainPath $item
    if ($item.PSIsContainer) { Get-ToolFiles $item.FullName } else { $item }
  }
}

function Test-ToolsMatch([string]$Target, [string]$Source, $SourceFiles, [switch]$Exact) {
  $targetByPath = @{}
  foreach ($file in Get-ToolFiles $Target) { $targetByPath[$file.FullName.Substring($Target.Length + 1)] = $file }
  if ($Exact -and $targetByPath.Count -ne $SourceFiles.Count) { return $false }
  foreach ($file in $SourceFiles) {
    $current = $targetByPath[$file.FullName.Substring($Source.Length + 1)]
    if (-not $current -or $current.Length -ne $file.Length -or
      (Get-FileHash -LiteralPath $current.FullName).Hash -ne (Get-FileHash -LiteralPath $file.FullName).Hash) {
      return $false
    }
  }
  return $true
}

# The version being installed names its own guarded files (facts.json tools.hashed), so an older installer never writes
# a manifest that leaves out a file the new version's hashcheck requires (Dec 3 2026: facts.json was missed that way).
function Get-HashedFiles([string]$Version) {
  $facts = Join-Path $Version 'pc\facts.json'
  if (Test-Path -LiteralPath $facts -PathType Leaf) {
    $list = @((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($facts)) -ErrorAction Stop).tools.hashed)
    if ($list.Count) { return $list }
  }
  return $hashedFiles
}

function Write-Hashes([string]$Version) {
  $lines = foreach ($name in (Get-HashedFiles $Version)) {
    $file = Join-Path $Version "pc\$name"
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
      if ($name -in @('tmo.bat', 'run_timeout.ps1', 'gpu_slots.js')) { throw "tools copy has no pc\$name" }
      continue
    }
    (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() + "  $name"
  }
  [IO.File]::WriteAllText((Join-Path $Version 'hashes.txt'), (($lines -join "`n") + "`n"))
}

function Test-Hashes([string]$Version) {
  $hashFile = Join-Path $Version 'hashes.txt'
  if (-not (Test-Path -LiteralPath $hashFile -PathType Leaf)) { return $false }
  $count = 0
  $listed = @()
  foreach ($line in [IO.File]::ReadAllLines($hashFile)) {
    if ($line -notmatch '^([0-9a-f]{64})  (\S+)$') { continue }
    $name = $Matches[2]
    $file = Join-Path $Version "pc\$name"
    $want = $Matches[1]
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant() -ne $want) { return $false }
    $count++
    $listed += $name
  }
  # Every guarded file the version holds must be listed (a partial manifest is not a pass).
  foreach ($name in (Get-HashedFiles $Version)) {
    if ((Test-Path -LiteralPath (Join-Path $Version "pc\$name") -PathType Leaf) -and $listed -notcontains $name) { return $false }
  }
  return $count -ge 3
}

function Get-RunningCommandLines {
  # $null means unknown: then nothing is treated as unused.
  try { return ,@(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object { [string]$_.CommandLine }) }
  catch { return $null }
}

function Get-LaneToolsHolders([string]$Directory) {
  $path = $Directory.Replace('/', '\').TrimEnd('\')
  # Match the directory itself or a descendant, not a sibling such as tools-old.
  $commandPath = [regex]::Escape($path) + '(?=\\|["''\s]|$)'
  Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
    $exe = ([string]$_.ExecutablePath).Replace('/', '\')
    $exe.Equals($path, [StringComparison]::OrdinalIgnoreCase) -or
      $exe.StartsWith("$path\", [StringComparison]::OrdinalIgnoreCase) -or
      ([string]$_.CommandLine).Replace('/', '\') -match $commandPath
  } | ForEach-Object {
    $started = if ($_.CreationDate) { Get-Date -Date $_.CreationDate -Format o } else { 'unknown' }
    $command = if ($_.CommandLine) { $_.CommandLine -replace '[\r\n]+', ' ' } else { '(unavailable)' }
    "pid=$($_.ProcessId) name=$($_.Name) start=$started executable=$($_.ExecutablePath) command=$command"
  }
}

function Remove-FailedLaneSwap([string]$Stage, [string]$Backup) {
  # These are only assigned after New-Item made the exact directories for this attempt.
  try {
    if ($Stage -and (Test-Path -LiteralPath $Stage -PathType Container)) {
      Assert-PlainPath (Get-Item -LiteralPath (Split-Path -Parent $Stage) -Force)
      $null = @(Get-ToolFiles $Stage)
      Remove-Item -LiteralPath $Stage -Recurse -Force
    }
  } catch { "kept failed stage ${Stage}: $($_.Exception.Message)" }
  try {
    if ($Backup -and (Test-Path -LiteralPath $Backup -PathType Container)) {
      Assert-PlainPath (Get-Item -LiteralPath (Split-Path -Parent $Backup) -Force)
      Assert-PlainPath (Get-Item -LiteralPath $Backup -Force)
      if (-not @(Get-ChildItem -LiteralPath $Backup -Force).Count) {
        # Nonrecursive even if another file appears after the empty check.
        [IO.Directory]::Delete($Backup)
      }
    }
  } catch { "kept failed backup ${Backup}: $($_.Exception.Message)" }
}

function Remove-OldLiveVersions([string]$Current) {
  # Keep the current version, the newest few and anything replaced in the last day. A detached GPU queue worker's
  # command line names its installed gpu_queue.js for the whole job, so rotation keeps its pinned version too.
  $versions = @(Get-ChildItem -LiteralPath $liveRoot -Directory -Force | Where-Object Name -Match '^[0-9a-f]{12}$' |
    Sort-Object CreationTimeUtc -Descending)
  if ($versions.Count -le ($keepBackups + 1)) { return }
  $commands = Get-RunningCommandLines
  if ($null -eq $commands) { Write-Step 'kept old tools_live versions: cannot list running processes'; return }
  for ($i = $keepBackups + 1; $i -lt $versions.Count; $i++) {
    $old = $versions[$i]
    if ($old.Name -eq $Current) { continue }
    $replaced = $versions[$i - 1].CreationTimeUtc
    if (([DateTime]::UtcNow - $replaced).TotalHours -lt 24) { continue }
    if (@($commands | Where-Object { $_ -and $_.IndexOf($old.FullName, [StringComparison]::OrdinalIgnoreCase) -ge 0 }).Count) {
      Write-Step "kept tools_live\$($old.Name): a running process uses it"
      continue
    }
    Assert-PlainPath $old
    $null = @(Get-ToolFiles $old.FullName)
    Remove-Item -LiteralPath $old.FullName -Recurse -Force
    Write-Step "rotated out tools_live\$($old.Name) (a verified copy of a main tools tree, replaced over a day ago)"
  }
}

function Get-FileKeys([string]$Directory) {
  # relative path (lower case) -> SHA-256
  $keys = @{}
  if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return $keys }
  foreach ($file in Get-ToolFiles $Directory) {
    $keys[$file.FullName.Substring($Directory.Length + 1).ToLowerInvariant()] = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
  }
  return $keys
}

function Get-BackupFileKeys([string]$Directory) {
  $keys = [hashtable]::new([StringComparer]::Ordinal)
  if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { return $keys }
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    foreach ($file in Get-ToolFiles $Directory) {
      $relative = $file.FullName.Substring($Directory.Length + 1).Replace('\','/')
      if ($relative -match '(^|/)\.git(/|$)') { throw "unexpected Git checkout in $Directory" }
      if ($file.Name -eq 'receipts.jsonl' -and (Test-Path -LiteralPath (Join-Path $file.DirectoryName 'manifest.jsonl'))) {
        throw "paid take folder in $Directory"
      }
      $stream = $file.OpenRead()
      try { $keys.Add($relative, [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')) }
      finally { $stream.Dispose() }
    }
  } finally { $sha.Dispose() }
  return $keys
}

function Test-KeptElsewhere([string]$Relative, [string]$Hash, $Copies, $Snapshots) {
  foreach ($copy in $Copies) { if ($copy[$Relative] -eq $Hash) { return 'copy' } }
  if ($Relative -cnotmatch '^tools/(.+)$') { return }
  $tool = $Matches[1]
  foreach ($snap in $Snapshots) {
    $file = Join-Path $snap.FullName $tool
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
    $item = Get-Item -LiteralPath $file -Force
    Assert-PlainPath $item
    for ($parent = $item.Directory; $parent -and $parent.FullName -ne $snap.FullName; $parent = $parent.Parent) {
      Assert-PlainPath $parent
    }
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $Hash) { return 'snapshot' }
  }
}

function Get-LaneStampProof($directory, $relative, $keys) {
  # Match the shape and path comparison in Assert-CodexToolsVersion. A backup has no live runner_hashes.txt to check.
  $stamp = [IO.File]::OpenRead((Join-Path $directory $relative))
  try {
    if ((Get-FileHash -InputStream $stamp -Algorithm SHA256).Hash -ne $keys[$relative]) { throw 'lane stamp changed during proof' }
    $stamp.Position = 0
    $reader = [IO.StreamReader]::new($stamp)
    try { $record = $reader.ReadToEnd() | ConvertFrom-Json }
    catch { throw "invalid lane stamp: $($_.Exception.Message)" }
    finally { $reader.Dispose() }
  } finally { $stamp.Dispose() }
  if ($record.version -isnot [string] -or $record.version -cnotmatch '\A[0-9a-f]{12}\z' -or
      $record.files -isnot [pscustomobject] -or -not $record.runnerHashes) {
    throw 'invalid lane stamp (expected a tools_live version and file hashes)'
  }
  $expected = @{}
  foreach ($entry in $record.files.PSObject.Properties) {
    if ($entry.Value -isnot [string] -or $entry.Value -notmatch '\A[0-9a-f]{64}\z') {
      throw "invalid lane stamp hash for $($entry.Name)"
    }
    $expected.Add($entry.Name, $entry.Value)
  }
  $fileCount = $expected.Count
  if (-not $fileCount) { throw 'invalid lane stamp (no file hashes)' }

  $bad = @(foreach ($path in $keys.Keys) {
    if ($path -ceq $relative -or $path -notlike 'tools/*') { continue }
    $name = $path.Substring('tools/'.Length).Replace('/','\')
    if (-not $expected.ContainsKey($name)) { "$name (unexpected)"; continue }
    if ($keys[$path] -ne $expected[$name]) { "$name (changed)" }
    $expected.Remove($name)
  })
  $bad += @(foreach ($name in $expected.Keys) { "$name (missing)" })
  if ($bad.Count) { throw "lane stamp does not match its files ($(($bad | Select-Object -First 5) -join ', '))" }
  return @{ rel = $relative; sha256 = $keys[$relative]; proof = 'lane stamp'; version = $record.version; fileCount = $fileCount }
}

# Windows PowerShell has no Process.Kill(entireProcessTree). Use the watchdog's Job Object, which contains
# even the Git for Windows launcher from creation. Files drain binary output without blocking on a full pipe.
function Invoke-WindowsBackupGit($exe, $Directory, $Arguments, $request, $TimeoutSeconds) {
  if (!('RunnerStep' -as [type])) {
    . (Join-Path $PSScriptRoot 'run_timeout.ps1') -LibraryOnly
    Initialize-RunTree
  }
  $stdin = [IO.Path]::GetTempFileName()
  $jobName = 'backup-git-' + [guid]::NewGuid().ToString('N')
  $stdout = Join-Path ([IO.Path]::GetTempPath()) "$jobName.out"
  $stderr = Join-Path ([IO.Path]::GetTempPath()) "$jobName.err"
  $tree = $null
  $proc = $null
  try {
    [IO.File]::WriteAllBytes($stdin, $request)
    # Only fixed Git switches go on the command line. All paths and blob ids from the backup go through stdin.
    if ($exe -match '[%"]' -or $stdin -match '[%"]') { throw 'unsafe Git or temp path for input redirection' }
    $cmd = '"{0}" /d /v:off /s /c "set "GIT_NO_LAZY_FETCH=1" && <"{1}" "{2}" --no-replace-objects -c protocol.allow=never {3}"' -f $env:ComSpec, $stdin, $exe, $Arguments
    $tree = [RunnerStep]::new($cmd, $Directory, $stdout, $stderr, $jobName)
    $proc = [Diagnostics.Process]::GetProcessById($tree.Pid)
    $null = $proc.Handle
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $tree.Resume()
    $exited = $proc.WaitForExit($TimeoutSeconds * 1000)
    while ($exited -and $tree.ReadUsage().Active -and $timer.Elapsed.TotalSeconds -lt $TimeoutSeconds) { Start-Sleep -Milliseconds 20 }
    if (!$exited -or $tree.ReadUsage().Active) {
      $tree.Kill()
      $stop = [Diagnostics.Stopwatch]::StartNew()
      $null = $proc.WaitForExit(5000)
      while ($tree.ReadUsage().Active -and $stop.Elapsed.TotalSeconds -lt 5) { Start-Sleep -Milliseconds 20 }
      if ($tree.ReadUsage().Active) { throw "could not stop timed-out git ($Arguments)" }
      throw "git timed out after $TimeoutSeconds s ($Arguments)"
    }
    if ($proc.ExitCode -ne 0) { throw "backup Git failed: $Arguments $([IO.File]::ReadAllText($stderr))" }
    return ,([IO.File]::ReadAllBytes($stdout))
  } finally {
    if ($tree) { $tree.Dispose() }
    if ($proc) { $proc.Dispose() }
    # Windows can still be closing inherited handles after the job reports zero active processes.
    # Retry sharing violations without masking the Git timeout or skipping the remaining files.
    $cleanup = [Diagnostics.Stopwatch]::StartNew()
    foreach ($tempFile in @($stdin, $stdout, $stderr)) {
      while ($true) {
        try { [IO.File]::Delete($tempFile); break }
        catch [IO.IOException] {
          if ($cleanup.Elapsed.TotalSeconds -ge 5) { Write-Warning "kept Git temp file $tempFile ($_)"; break }
          Start-Sleep -Milliseconds 25
        }
      }
    }
  }
}

function Invoke-BackupGit([string]$Directory, [string]$Arguments, [string[]]$Lines, [int]$TimeoutSeconds = 120) {
  $exe = (Get-Command git -CommandType Application -ErrorAction Stop)[0].Source
  $request = [byte[]]::new(0)
  if ($Lines.Count) { $request = [Text.Encoding]::UTF8.GetBytes(($Lines -join "`n") + "`n") }
  if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
    return Invoke-WindowsBackupGit $exe $Directory $Arguments $request $TimeoutSeconds
  }
  # Hosted pwsh supports tree kill. Give stdin, process exit and both drains one shared deadline.
  $proc = [Diagnostics.Process]::new()
  $output = [IO.MemoryStream]::new()
  try {
    $start = $proc.StartInfo
    $start.FileName = $exe
    $start.WorkingDirectory = $Directory
    $start.Arguments = "--no-replace-objects -c protocol.allow=never $Arguments"
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.EnvironmentVariables['GIT_NO_LAZY_FETCH'] = '1'
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $null = $proc.Start()
    $errors = $proc.StandardError.ReadToEndAsync()
    $drain = $proc.StandardOutput.BaseStream.CopyToAsync($output)
    $tasks = [Threading.Tasks.Task[]]@($drain, $errors)
    try {
      $write = $proc.StandardInput.BaseStream.WriteAsync($request, 0, $request.Length)
      $timeout = "git timed out after $TimeoutSeconds s ($Arguments)"
      if (!$write.Wait($TimeoutSeconds * 1000)) { throw $timeout }
      $proc.StandardInput.Close()
      $left = [int][Math]::Max(0L, $TimeoutSeconds * 1000 - $timer.ElapsedMilliseconds)
      if (!$proc.WaitForExit($left)) { throw $timeout }
      $left = [int][Math]::Max(0L, $TimeoutSeconds * 1000 - $timer.ElapsedMilliseconds)
      if (![Threading.Tasks.Task]::WaitAll($tasks, $left)) { throw $timeout }
      if ($proc.ExitCode -ne 0) { throw "backup Git failed: $Arguments $($errors.Result)" }
      return ,$output.ToArray()
    } finally {
      if (!$proc.HasExited) { $proc.Kill($true); $null = $proc.WaitForExit(5000) }
      $null = [Threading.Tasks.Task]::WaitAll($tasks, 5000)
    }
  } finally { $proc.Dispose(); $output.Dispose() }
}

function Get-BackupHistory($mirror) {
  # Include merge resolutions and root additions. NUL framing preserves exact UTF-8 paths, including spaces.
  $raw = Invoke-BackupGit $mirror '--git-dir=. log --full-history -m --root --no-renames --format=%H --raw --no-abbrev -z refs/heads/main -- tools' -TimeoutSeconds 600
  $parts = [Text.UTF8Encoding]::new($false, $true).GetString($raw).Split([char]0)
  $index = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $revision = $null
  for ($i = 0; $i -lt $parts.Length; $i++) {
    $field = $parts[$i].TrimStart([char]10)
    if (!$field) { continue }
    if ($field -cmatch '\A[0-9a-f]{40}\z') { $revision = $field; continue }
    if (!$revision -or $field -cnotmatch '\A:[0-7]{6} ([0-7]{6}) [0-9a-f]{40} ([0-9a-f]{40}) [A-Z]\z') {
      throw 'invalid main history record'
    }
    $i++
    if (!$parts[$i]) { throw 'missing main history path' }
    if ($Matches[1] -notin '100644','100755') { continue }
    $key = $Matches[2] + ':' + $parts[$i]
    if (!$index.ContainsKey($key)) { $index.Add($key, $revision) }
  }
  return $index
}

function Set-BackupBlobIds($directory, $files) {
  # Hash before taking the mirror lock. Latin-1 maps each byte to one character without interpreting its encoding.
  $latin = [Text.Encoding]::GetEncoding(28591)
  $temps = [Collections.Generic.List[string]]::new()
  try {
    $paths = foreach ($file in $files) {
      $path = Join-Path $directory $file.rel
      $file.transform = 'none'
      if ([IO.Path]::GetExtension($path) -in '.bat','.cmd') {
        $text = $latin.GetString([IO.File]::ReadAllBytes($path))
        if ($text -notmatch '(?<!\r)\n|\r(?!\n)') {
          $file.transform = 'lf_to_crlf'
          $path = [IO.Path]::GetTempFileName()
          $temps.Add($path)
          [IO.File]::WriteAllBytes($path, $latin.GetBytes($text.Replace("`r`n", "`n")))
        }
      }
      if ($path -match '[\r\n]') { throw 'invalid path in backup' }
      $path.Replace('\','/')
    }
    $raw = Invoke-BackupGit ([IO.Path]::GetTempPath()) 'hash-object --no-filters --stdin-paths' $paths
    $ids = [Text.Encoding]::ASCII.GetString($raw).TrimEnd([char]10).Split([char]10)
    if ($ids.Length -ne $files.Count) { throw 'incomplete backup hash list' }
    for ($i = 0; $i -lt $ids.Length; $i++) {
      if ($ids[$i] -cnotmatch '\A[0-9a-f]{40}\z') { throw 'invalid backup blob id' }
      $files[$i].blob = $ids[$i]
    }
  } finally {
    foreach ($tempFile in $temps) { [IO.File]::Delete($tempFile) }
  }
}

function Assert-BackupRestore($mirror, $files) {
  $bytes = Invoke-BackupGit $mirror '--git-dir=. cat-file --batch' $files.blob
  $latin = [Text.Encoding]::GetEncoding(28591)
  $sha = [Security.Cryptography.SHA256]::Create()
  $offset = 0
  try {
    foreach ($file in $files) {
      $end = [Array]::IndexOf($bytes, [byte]10, $offset)
      if ($end -lt 0) { throw 'truncated mirror batch' }
      $header = [Text.Encoding]::ASCII.GetString($bytes, $offset, $end - $offset)
      if ($header -cnotmatch '\A([0-9a-f]{40}) blob (\d+)\z' -or $Matches[1] -cne $file.blob) {
        throw "missing mirror blob for $($file.rel)"
      }
      $size = [int]$Matches[2]
      $offset = $end + 1
      if ($offset + $size -ge $bytes.Length -or $bytes[$offset + $size] -ne 10) { throw 'bad mirror batch size' }
      if ($file.transform -eq 'lf_to_crlf') {
        $text = $latin.GetString($bytes, $offset, $size).Replace("`n", "`r`n")
        $digest = $sha.ComputeHash($latin.GetBytes($text))
      } else {
        $digest = $sha.ComputeHash($bytes, $offset, $size)
      }
      if ([BitConverter]::ToString($digest).Replace('-','') -cne $file.sha256) { throw "restore mismatch for $($file.rel)" }
      $offset += $size + 1
    }
    if ($offset -ne $bytes.Length) { throw 'extra mirror batch data' }
  } finally { $sha.Dispose() }
}

function Save-LaneStamp($source, $path, $hash) {
  $directory = Split-Path -Parent $path
  if (-not (Test-Path -LiteralPath $directory)) { $null = [IO.Directory]::CreateDirectory($directory) }
  $store = Get-Item -LiteralPath $directory -Force
  Assert-PlainPath $store
  if (-not $store.PSIsContainer) { throw 'stamp store is not a directory' }

  $temp = $null
  try {
    $copy = $path
    if ((Test-Path -LiteralPath $path)) {
      $item = Get-Item -LiteralPath $path -Force
      Assert-PlainPath $item
      if ($item -isnot [IO.FileInfo]) { throw 'saved path is not a file' }
    } else {
      # Stage beside the store so an interrupted copy cannot occupy the recovery path.
      $temp = Join-Path $backupRoot "rotating_stamp_$([guid]::NewGuid().ToString('N')).tmp"
      [IO.File]::Copy($source, $temp)
      $copy = $temp
    }
    if ((Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -ne $hash) { throw 'SHA-256 mismatch' }
    if ($temp) { [IO.File]::Move($temp, $path) }
  } finally {
    if ($temp) { [IO.File]::Delete($temp) }
  }
}

function Write-BackupReceipt($name, $files) {
  $path = Join-Path $backupRoot 'rotated_backups.jsonl'
  if ((Test-Path -LiteralPath $path)) { Assert-PlainPath (Get-Item -LiteralPath $path -Force) }
  $receipt = @{ backup = $name; time = [DateTime]::UtcNow.ToString('o'); files = $files }
  $line = (ConvertTo-Json -InputObject $receipt -Depth 5 -Compress) + "`n"
  $bytes = [Text.Encoding]::UTF8.GetBytes($line)
  $stream = [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None')
  try {
    $start = $stream.Length
    if ($start) {
      $stream.Position = $start - 1
      if ($stream.ReadByte() -ne 10) { throw 'incomplete previous rotation receipt' }
    }
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush($true)
    $stream.Position = $start
    $check = [byte[]]::new($bytes.Length)
    if ($stream.Read($check, 0, $check.Length) -ne $bytes.Length -or
        ![Linq.Enumerable]::SequenceEqual($bytes, $check)) { throw 'rotation receipt readback failed' }
  } finally { $stream.Dispose() }
}

function Open-BackupMirrorLock($path, $preview) {
  $wait = [Diagnostics.Stopwatch]::StartNew()
  while ($wait.ElapsedMilliseconds -lt 30000) {
    if ((Test-Path -LiteralPath $path)) { Assert-PlainPath (Get-Item -LiteralPath $path -Force) }
    elseif ($preview) { return } # A preview must not create the lock file.
    try {
      if ($preview) { return [IO.File]::Open($path, 'Open', 'Read', 'None') }
      return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None')
    } catch [IO.IOException] {
      $left = 30000 - $wait.ElapsedMilliseconds
      if ($left -gt 0) { Start-Sleep -Milliseconds ([Math]::Min(250L, $left)) }
    }
  }
  throw "mirror lock busy after 30 s ($path)"
}

function Remove-OldBackups($mirror = (Join-Path $root 'repo-mirror.git'), $preview = $false, $guard = $null, $history = @{},
    $stop = $null, [string]$from = '', [string]$before = '') {
  # Both callers hold lane_tools_refresh.lock. Protect the newest three in each lane, then prove every file,
  # including any loose files beside tools. Only a backup that stays can serve as a newer copy.
  Assert-PlainPath (Get-Item -LiteralPath $backupRoot -Force)
  $all = @(Get-ChildItem -LiteralPath $backupRoot -Directory -Force | Where-Object Name -Match "^$($Build)_\d{8}_\d{6}$" |
    Sort-Object Name -Descending)
  if ($BackupLibrary -and $all.Count -le $keepBackups) {
    Write-Step "lane backup rotation skipped for ${Build}: candidates 0, backups $($all.Count), newest $keepBackups protected"
  }
  if ($all.Count -le $keepBackups) { return }
  # Janitor may resume partway through this lane or wrap back to the backups before that point.
  $candidates = @($all[$keepBackups..($all.Count - 1)] | Where-Object {
    (!$from -or $_.Name -ile $from) -and (!$before -or $_.Name -igt $before)
  })
  if (!$candidates.Count) {
    Write-Step "lane backup rotation skipped for ${Build}: 0 candidates in this resume range"
    return
  }
  if ($BackupLibrary) { Write-Step "lane backup rotation for ${Build}: candidates in this pass $($candidates.Count)" }
  if ($stop -and (& $stop $candidates[0])) { return }
  $copies = New-Object System.Collections.ArrayList
  $lane = Join-Path $root $Build
  if ((Test-Path -LiteralPath $lane)) { Assert-PlainPath (Get-Item -LiteralPath $lane -Force) }
  $live = [hashtable]::new([StringComparer]::Ordinal)
  foreach ($entry in (Get-BackupFileKeys $liveTools).GetEnumerator()) { $live['tools/' + $entry.Key] = $entry.Value }
  $null = $copies.Add($live)
  foreach ($newer in $all[0..($keepBackups - 1)]) {
    Assert-PlainPath $newer
    $null = $copies.Add((Get-BackupFileKeys $newer.FullName))
  }
  $snapshots = @()
  if ((Test-Path -LiteralPath $sourceRoot)) {
    Assert-PlainPath (Get-Item -LiteralPath $sourceRoot -Force)
    $snapshots = @(Get-ChildItem -LiteralPath $sourceRoot -Directory -Force | Where-Object Name -Match '^[0-9a-f]{40}$')
    foreach ($snap in $snapshots) { Assert-PlainPath $snap }
  }
  for ($i = 0; $i -lt $candidates.Count; $i++) {
    $old = $candidates[$i]
    if ($i -gt 0 -and $stop -and (& $stop $old)) { return }
    $hashTime = [Diagnostics.Stopwatch]::new()
    $readTime = [Diagnostics.Stopwatch]::new()
    $deleteTime = $null
    try {
      if ($guard -and -not (& $guard $old)) { return }
      Assert-PlainPath $old
      $hashTime.Start()
      $oldKeys = Get-BackupFileKeys $old.FullName
      $files = [Collections.Generic.List[object]]::new()
      $pending = [Collections.Generic.List[object]]::new()
      $unique = 0
      $stamps = @($oldKeys.Keys -eq 'tools/tools_version.json')
      if ($stamps.Count -gt 1) { throw 'lane stamp does not match its files (duplicate tools_version.json)' }
      $laneStamp = $null
      if ($stamps.Count) {
        $laneStamp = Get-LaneStampProof $old.FullName $stamps[0] $oldKeys
        $laneStamp.savedPath = Join-Path $backupRoot "rotated_stamps/$($old.Name).tools_version.json"
        $files.Add($laneStamp)
      }
      foreach ($relative in $oldKeys.Keys) {
        if ($relative -eq 'tools/tools_version.json') { continue }
        $hash = $oldKeys[$relative]
        $file = @{ rel = $relative; sha256 = $hash; proof = (Test-KeptElsewhere $relative $hash $copies $snapshots) }
        $files.Add($file)
        if ($file.proof) { continue }
        if ($relative -cnotmatch '^tools/(.+)$') { $unique++; continue }
        # work217 archives tools/pc directly. All other lanes archive tools.
        $file.repoPath = if ($Build -eq 'work217') { 'tools/pc/' + $Matches[1] } else { $relative }
        $file.proof = 'mirror'
        $pending.Add($file)
      }
      if ($pending.Count -and (Test-Path -LiteralPath $mirror -PathType Container)) {
        Set-BackupBlobIds $old.FullName $pending
        $hashTime.Stop()
        Assert-PlainPath (Get-Item -LiteralPath $mirror -Force)
        # Main only advances (R75). Its reachable blobs stay reachable while we build and reuse this index.
        if ($history.failure) { throw $history.failure }
        if (!$history.ContainsKey('index')) {
          $indexTime = [Diagnostics.Stopwatch]::StartNew()
          try { $history.index = Get-BackupHistory $mirror }
          catch { $history.failure = $_.Exception.Message; throw }
          finally { Write-Step ('backup history index {0:F3} s' -f $indexTime.Elapsed.TotalSeconds) }
        }
        foreach ($file in $pending) {
          $file.commit = $history.index[$file.blob + ':' + $file.repoPath]
          if (!$file.commit) { $unique++ }
        }
        if (!$unique) {
          $mirrorLock = Open-BackupMirrorLock "$mirror.lock" $preview
          try {
            $readTime.Start()
            Assert-BackupRestore $mirror $pending
          } finally {
            $readTime.Stop()
            if ($mirrorLock) { $mirrorLock.Dispose() }
          }
        }
      } else { $hashTime.Stop(); $unique += $pending.Count }
      if ($unique) {
        Write-Step "kept backup $($old.Name): it holds $unique files found nowhere else"
        $null = $copies.Add($oldKeys)
        continue
      }
      $proof = "$($oldKeys.Count) files proved, $($pending.Count) by mirror blob"
      if ($preview) {
        if ($laneStamp) { Write-Step "would save lane stamp $($laneStamp.savedPath)" }
        Write-Step "would rotate backup $($old.Name) ($proof)"
        continue
      }
      $hashTime.Start()
      $again = Get-BackupFileKeys $old.FullName
      $hashTime.Stop()
      if ($again.Count -ne $oldKeys.Count) { throw 'backup changed during proof' }
      foreach ($key in $again.Keys) { if ($again[$key] -ne $oldKeys[$key]) { throw 'backup changed during proof' } }
      if ($guard -and -not (& $guard $old)) { return }
      if ($laneStamp) {
        try { Save-LaneStamp (Join-Path $old.FullName $laneStamp.rel) $laneStamp.savedPath $laneStamp.sha256 }
        catch { throw "could not save its lane stamp ($($_.Exception.Message))" }
      }
      Write-BackupReceipt $old.Name $files
      if ($BackupLibrary) { $before = Read-PcFreeBytes $drive }
      $deleteTime = [Diagnostics.Stopwatch]::StartNew()
      try { Remove-Item -LiteralPath $old.FullName -Recurse -Force }
      finally { $deleteTime.Stop() }
      if ($BackupLibrary) {
        $after = Read-PcFreeBytes $drive
        Add-WouldFree @{ FreeBytes = [Math]::Max(0L, ($after - $before)) }
        $proof += ", disk free before $before bytes, after $after bytes"
      }
      Write-Step "rotated out backup $($old.Name) ($proof)"
    } catch { Write-Step "kept backup $($old.Name): $($_.Exception.Message)" }
    finally {
      $timing = 'hashing {0:F3} s, read-back {1:F3} s' -f $hashTime.Elapsed.TotalSeconds, $readTime.Elapsed.TotalSeconds
      if ($deleteTime) { $timing += ', delete {0:F3} s' -f $deleteTime.Elapsed.TotalSeconds }
      Write-Step "backup timing $($old.Name): $timing"
    }
  }
}
if ($BackupLibrary) { return }

function Switch-LivePointer([string]$Pointer, [string]$Version, [switch]$Rewrite) {
  # current.txt flips in one rename, so a reader sees the old version or the new one, never half of either. Returns the
  # version it named before. File.Replace needs a real null for "no backup": PowerShell turns $null into "" for a .NET
  # string parameter, which Windows rejects ("The path is not of a legal form"; the Nov 20 1180 install), so pass
  # [NullString]::Value. A .tmp left by an interrupted flip is harmless: each flip writes its own new name.
  $previous = if (Test-Path -LiteralPath $Pointer) { ([IO.File]::ReadAllText($Pointer)).Trim() } else { '' }
  if ($previous -eq $Version -and -not $Rewrite) { return $previous }
  $temp = "$Pointer.$([guid]::NewGuid().ToString('N')).tmp"
  [IO.File]::WriteAllText($temp, $Version + "`r`n")
  if (Test-Path -LiteralPath $Pointer) { [IO.File]::Replace($temp, $Pointer, [NullString]::Value) } else { [IO.File]::Move($temp, $Pointer) }
  if (([IO.File]::ReadAllText($Pointer)).Trim() -ne $Version) { throw "$Pointer does not name $Version after the switch" }
  return $previous
}

function Write-ToolsVersion([string]$Commit) {
  if ($Build -ne 'build') { return }
  $stamp = Join-Path $root 'build\tools_version.txt'
  if (Test-Path -LiteralPath $stamp) { Assert-PlainPath (Get-Item -LiteralPath $stamp -Force) }
  $null = Switch-LivePointer $stamp $Commit
}

function Lock-WorkhorseSlots([string]$WorkRoot) {
  # Issue 1186: a Workhorse run holds its arm's slot lock until its whole process tree exits. Take every supported arm's
  # slot lock, live and dry run, with OpenOrCreate, so an arm whose slot does not exist yet cannot start mid-refresh
  # (Artoo on PR 1334). Returns the open handles; on a busy slot it closes what it took and refuses.
  $held = @()
  try {
    foreach ($base in @($WorkRoot, (Join-Path $WorkRoot 'dryrun_slots'))) {
      foreach ($arm in @('deepseek','deepseekpro','kimi','kimicode','sonnet','opus','openai')) {
        $slot = Join-Path $base "slot_$arm"
        $null = [IO.Directory]::CreateDirectory($slot)
        $path = Join-Path $slot 'repo.checkout.lock'
        try { $held += [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
        catch [IO.IOException] { throw "refused: Workhorse slot lock is busy: $path" }
      }
    }
    return $held
  } catch {
    foreach ($h in $held) { $h.Dispose() }
    throw
  }
}

function Write-RunnerHashes([string]$StagedTools, [string]$StagedHashFile) {
  # Issue 1739: a refreshed lane's runner checks itself against the hash file this writes, so the hashes always name the
  # copy just installed. One shared work217 file served every lane before, and went stale on each refresh (lane D,
  # Nov 23: codex_issue.bat and six others "differ from the Board-copied hashes" after the c9596825 refresh).
  # runner_common.ps1 hashwrite owns the file list. Codex refuses to start until the lane hashes match.
  if ($seat -notlike 'board*' -and $seat -ne 'work217') { return }
  $runnerDir = if ($Build -eq 'work217') { $liveTools } else { Join-Path $liveTools 'pc' }
  $hashFile = Join-Path $root "$Build\runner_hashes.txt"
  if ($StagedTools) { $runnerDir = Join-Path $StagedTools 'pc'; $hashFile = $StagedHashFile }
  $shell = (Get-Process -Id $PID).Path
  $ErrorActionPreference = 'Continue'
  $output = & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $runnerDir 'runner_common.ps1') hashwrite $runnerDir $hashFile 2>&1
  if ($LASTEXITCODE -ne 0) {
    $message = "runner hashes not written to ${hashFile}: $(@($output) -join ' ')"
    if ($StagedTools) { throw $message }
    Write-Step "WARNING: $message"
    return
  }
  Write-Step "wrote runner hashes of the installed tools to $hashFile"
}

function Copy-Tools([string]$From, [string]$To, [string]$Step) {
  & robocopy.exe $From $To /E /COPY:DAT /DCOPY:DAT /IS /IT /R:1 /W:1 /XJ /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -lt 0 -or $LASTEXITCODE -ge 8) { throw "$Step failed (robocopy exit $LASTEXITCODE)" }
  Write-Step $Step
}

function Move-LaneTools([string]$From, [string]$To) {
  # Rename only. Never merge into an existing folder or fall back to a copy.
  [IO.Directory]::Move($From, $To)
}

function Save-CodexToolsBackup([string]$Previous) {
  if (-not (Test-Path -LiteralPath $Previous)) { return }
  Assert-PlainPath (Get-Item -LiteralPath $Previous -Force)
  $date = Get-Date
  do {
    $backup = Join-Path $backupRoot ('{0}_{1:yyyyMMdd_HHmmss}' -f $Build, $date)
    $date = $date.AddSeconds(1)
  } while (Test-Path -LiteralPath $backup)
  $null = New-Item -ItemType Directory -Path $backup
  Move-LaneTools $Previous (Join-Path $backup 'tools')
  Write-Step "backed up tools to $backup"
}

function Install-CodexLaneTools([string]$Snapshot, $SourceFiles, [string]$Version, [string]$Previous) {
  $staged = $null
  try {
    $staged = (New-Item -ItemType Directory -Path "$liveTools.stage-$([guid]::NewGuid().ToString('N'))").FullName
    Copy-Tools $Snapshot $staged 'copied main tools to the Codex lane stage'
    if (-not (Test-ToolsMatch $staged $Snapshot $SourceFiles -Exact)) { throw 'staged Codex tools failed verification' }
    $stamp = Join-Path $staged 'tools_version.json'
    if (Test-Path -LiteralPath $stamp) { throw 'tools_version.json is reserved for the Codex lane stamp' }
    Write-RunnerHashes $staged $stamp
    $legacyHashes = [IO.File]::ReadAllText($stamp).Trim()
    $files = Get-FileKeys $Snapshot
    # Sort the stamp so an unchanged version compares byte for byte across refresh processes.
    $orderedFiles = [ordered]@{}
    foreach ($key in $files.Keys | Sort-Object) { $orderedFiles[$key] = $files[$key] }
    $record = [ordered]@{ version = $Version; files = $orderedFiles; runnerHashes = $legacyHashes }
    [IO.File]::WriteAllText($stamp, ($record | ConvertTo-Json -Depth 4 -Compress))
    Assert-IdleLane
    Save-CodexToolsBackup $Previous
    $legacyPath = Join-Path (Split-Path -Parent $liveTools) 'runner_hashes.txt'
    if (Test-Path -LiteralPath $legacyPath) { Assert-PlainPath (Get-Item -LiteralPath $legacyPath -Force) }

    if ((Test-Path -LiteralPath $liveTools) -and (Test-ToolsMatch $liveTools $staged @(Get-ToolFiles $staged) -Exact)) {
      Write-Step "Codex lane tools already match tools_live/$Version"
    } else {
      # Windows cannot exchange two nonempty directories in one rename. Under the checkout lock no job can see
      # the gap. If the process dies in that gap, the next refresh restores the whole directory at $Previous.
      if (Test-Path -LiteralPath $liveTools) { Move-LaneTools $liveTools $Previous }
      try { Move-LaneTools $staged $liveTools }
      catch {
        if (Test-Path -LiteralPath $Previous) { Move-LaneTools $Previous $liveTools }
        throw
      }
      Write-Step "installed Codex lane tools from tools_live/$Version"
    }
    # The batch and dispatcher still use this adjacent manifest. The runner checks it against the installed stamp.
    $null = Switch-LivePointer $legacyPath $legacyHashes -Rewrite
    Save-CodexToolsBackup $Previous
  } finally {
    $cleanup = @(Remove-FailedLaneSwap $staged $null)
    if ($cleanup.Count) { Write-Step ($cleanup -join '; ') }
  }
}

$lock = $null
$checkoutLock = $null
$restoreFailed = $false
function Get-ToolsSnapshot([string]$treePath) {
  $tree = Invoke-SourceGit 'resolve tools tree' ($gitRepo + @('rev-parse', '--verify', "${commit}:$treePath"))
  if ($tree -notmatch '^[0-9a-f]{40}$') { throw 'invalid origin/main tools tree' }
  # Nov 30 2026 (exit 14 on every Codex run): git archive of the tools subtree never sees the root .gitattributes, so
  # .bat and .cmd files came out LF. cmd mis-jumps labels in LF batch files (codex_issue.bat fell into :probefail
  # after the agent). Snapshots are now CRLF-normalised and keyed '-crlf2' so an old snapshot is never reused
  # (a first '-crlf' revision rewrote every file on 5.1).
  $snapshot = Join-Path $sourceRoot "$tree-crlf2"
  if (-not (Test-Path -LiteralPath $snapshot)) {
    # Git archive fetches missing blobs for this tree in one batch from the promisor remote.
    $export = Join-Path $sourceRoot "export-$([guid]::NewGuid().ToString('N'))"
    $archive = "$export.zip"
    $null = Invoke-SourceGit 'archive main tools' ($gitRepo + @('archive', '--format=zip', "--output=$archive", $tree))
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $export)
    # Windows PowerShell 5.1 ignores -Include with -LiteralPath (Artoo, PR 2423): filter by extension, or binaries change.
    foreach ($bat in @(Get-ChildItem -LiteralPath $export -Recurse -File | Where-Object { $_.Extension -in @('.bat', '.cmd') })) {
      $bytes = [IO.File]::ReadAllBytes($bat.FullName)
      $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
      $crlf = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"
      if ($crlf -cne $text) { [IO.File]::WriteAllBytes($bat.FullName, [Text.Encoding]::GetEncoding(28591).GetBytes($crlf)) }
    }
    [IO.Directory]::Move($export, $snapshot)
    Write-Step "saved tools snapshot $tree"
  }

  return @{ Tree = $tree; Path = $snapshot }
}

function Install-LiveTools($tree, $snapshot, $sourceFiles) {
  $null = [IO.Directory]::CreateDirectory($liveRoot)
  Assert-PlainPath (Get-Item -LiteralPath $liveRoot -Force)
  $version = $tree.Substring(0, 12)
  $target = Join-Path $liveRoot $version
  $verified = (Test-Path -LiteralPath $target) -and (Test-Hashes $target)
  if ((Test-Path -LiteralPath $target) -and -not $verified) {
    # An interrupted install: set it aside (never delete it) and install again.
    $aside = Join-Path $liveRoot "$version-incomplete-$([guid]::NewGuid().ToString('N'))"
    [IO.Directory]::Move($target, $aside)
    Write-Step "set aside incomplete tools_live\$version as $aside"
  }
  if (-not (Test-Path -LiteralPath $target)) {
    $staged = Join-Path $liveRoot "stage-$([guid]::NewGuid().ToString('N'))"
    Copy-Tools $snapshot $staged 'copied main tools to the tools_live stage'
    if (-not (Test-ToolsMatch $staged $snapshot $sourceFiles)) { throw 'staged tools_live copy failed verification' }
    Write-Hashes $staged
    [IO.Directory]::Move($staged, $target)
    Write-Step "installed tools_live\$version from origin/main $commit"
  }
  if (-not $verified -and -not (Test-Hashes $target)) { throw "tools_live\$version does not match its hashes.txt" }
  # current.txt flips in one rename, so a reader sees the old version or the new one, never half of either.
  $previous = Switch-LivePointer (Join-Path $liveRoot 'current.txt') $version
  if ($previous -ne $version) {
    Write-Step "tools_live now uses $version (was $(if ($previous) { $previous } else { 'none' }))"
  } else { Write-Step "tools_live already uses $version" }
  if ($PreparedToolsFile) { [IO.File]::WriteAllText($PreparedToolsFile, $version + [Environment]::NewLine) }
  if ($NoRotate) { Write-Step 'kept old tools_live versions: -NoRotate (R417)' }
  else { try { Remove-OldLiveVersions $version } catch { Write-Step "kept old tools_live versions: $($_.Exception.Message)" } }
}

try {
  if ($seat -like 'board*') {
    $repo = Join-Path $root "$seat\repo"
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($repo))
    # codex_issue.ps1 holds this same lock through final reporting.
    try { $checkoutLock = [IO.File]::Open("$repo.checkout.lock", 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { throw 'refused: Codex checkout lock is busy or unavailable' }
  }
  if ($seat -eq 'work217') { $checkoutLock = @(Lock-WorkhorseSlots (Join-Path $root 'work217')) }
  # Serialize the shared fetch, snapshot, log and backup allocation across lanes. Keep the lock file.
  $lockPath = Join-Path $root 'lane_tools_refresh.lock'
  $lockDeadline = [DateTime]::UtcNow.AddMinutes(2)
  while (-not $lock) {
    try { $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      $sharingViolation = ($_.Exception.HResult -band 0xFFFF) -eq 32
      if (-not $sharingViolation -or [DateTime]::UtcNow -ge $lockDeadline) { throw }
      Start-Sleep -Milliseconds 500
    }
  }

  Write-Step 'checking for running jobs'
  Assert-IdleLane
  if ($seat -eq 'tools_live') { Write-Step 'refreshing immutable tools_live only, leaving lane tools in place' }
  if ($seat -ne 'tools_live') {
    Assert-PlainPath (Get-Item -LiteralPath (Split-Path -Parent $liveTools) -Force)
    if ($seat -like 'board*') {
      $previousTools = "$liveTools.previous"
      if ((Test-Path -LiteralPath $previousTools) -and -not (Test-Path -LiteralPath $liveTools)) {
        Assert-PlainPath (Get-Item -LiteralPath $previousTools -Force)
        Move-LaneTools $previousTools $liveTools
        Write-Step 'restored Codex lane tools after an interrupted swap'
      }
    }
    if ($seat -eq 'build' -and -not (Test-Path -LiteralPath $liveTools)) {
      # A failed restore may have left the old tools in a backup. Leave it there and recover offline.
      Assert-PlainPath (Get-Item -LiteralPath $liveRoot -Force)
      $pointer = Get-Item -LiteralPath (Join-Path $liveRoot 'current.txt') -Force
      Assert-PlainPath $pointer
      $version = [IO.File]::ReadAllText($pointer.FullName).Trim()
      if ($version -cnotmatch '\A[0-9a-f]{12}\z') { throw 'tools_live/current.txt does not name a tools version' }
      $installed = Join-Path $liveRoot $version
      $files = @(Get-ToolFiles $installed)
      foreach ($name in 'tmo.bat', 'run_timeout.ps1', 'gpu_slots.js') {
        if (-not (Test-Path -LiteralPath (Join-Path $installed "pc\$name") -PathType Leaf)) { throw "tools_live/$version has no pc/$name" }
      }
      if (-not (Test-Hashes $installed)) { throw "tools_live/$version does not match its hashes.txt" }
      $null = [IO.Directory]::CreateDirectory($sourceRoot)
      Assert-PlainPath (Get-Item -LiteralPath $sourceRoot -Force)
      $stage = Join-Path $sourceRoot "build-stage-$([guid]::NewGuid().ToString('N'))"
      $null = New-Item -ItemType Directory -Path $stage
      try {
        Copy-Tools $installed $stage 'copied tools_live to build recovery stage'
        if (-not (Test-ToolsMatch $stage $installed $files)) { throw 'staged build recovery failed verification' }
        Assert-IdleLane
        # A stale stamp would misidentify the recovered copy. Record the tools tree until the next main refresh.
        Write-ToolsVersion "tools_live/$version"
        Move-LaneTools $stage $liveTools
        Write-Step "reinstalled build/tools from verified tools_live/$version"
      } catch {
        $cleanup = @(Remove-FailedLaneSwap $stage $null)
        if ($cleanup.Count) { Write-Step ($cleanup -join '; ') }
        throw
      }
      exit 0
    }
    if ($seat -notlike 'board*' -and -not (Test-Path -LiteralPath $liveTools -PathType Container)) { throw 'lane tools folder is missing' }
    try { $holders = @(Get-LaneToolsHolders $liveTools) }
    catch { throw "cannot check process paths under ${liveTools}: $($_.Exception.Message)" }
    if ($holders.Count) { throw "tools folder is in use: $($holders -join ' | ')" }
  }

  $env:GIT_CONFIG_NOSYSTEM = '1'
  $env:GIT_CONFIG_GLOBAL = 'NUL'
  $env:GIT_TERMINAL_PROMPT = '0'
  $env:GCM_INTERACTIVE = 'never'
  $env:GIT_ASKPASS = ''
  $env:SSH_ASKPASS = ''
  $env:GIT_NO_REPLACE_OBJECTS = '1'
  foreach ($directory in @($sourceRoot, $backupRoot)) {
    $null = [IO.Directory]::CreateDirectory($directory)
    Assert-PlainPath (Get-Item -LiteralPath $directory -Force)
  }
  if (-not (Test-Path -LiteralPath $sourceRepo)) {
    $null = Invoke-SourceGit 'create shared shallow source' @('init', '--bare', '--template=', $sourceRepo)
    Write-Step 'created shared shallow source'
  }
  Assert-PlainPath (Get-Item -LiteralPath $sourceRepo -Force)
  $gitRepo = @("--git-dir=$sourceRepo", '-c', "remote.origin.url=$origin", '-c', 'remote.origin.promisor=true')
  $fetch = $gitRepo + @('fetch', '--no-tags', '--no-auto-gc', '--no-recurse-submodules', '--filter=blob:none')
  $null = Invoke-SourceGit 'fetch origin/main' ($fetch + @('--depth=1', 'origin', "+refs/heads/main:$ref"))
  $commit = Invoke-SourceGit 'resolve origin/main' ($gitRepo + @('rev-parse', '--verify', "$ref^{commit}"))
  if ($commit -notmatch '^[0-9a-f]{40}$') { throw 'invalid origin/main commit' }
  Write-Step "fetched origin/main $commit"

  # Codex installs tools\pc below tools; the workhorse runner sits directly in tools.
  $treePath = if ($Build -eq 'work217') { 'tools/pc' } else { 'tools' }
  $toolSnapshot = Get-ToolsSnapshot $treePath
  $tree = $toolSnapshot.Tree; $snapshot = $toolSnapshot.Path
  $runner = if ($Build -eq 'work217') { 'work_issue.bat' } elseif ($seat -like 'board*') { 'pc\codex_issue.bat' } else { 'pc\tmo.bat' }
  if (-not (Test-Path -LiteralPath (Join-Path $snapshot $runner) -PathType Leaf)) { throw 'main tools snapshot has no lane runner' }
  $sourceFiles = @(Get-ToolFiles $snapshot)

  if ($WithToolsLive -and $Build -eq 'work217') {
    $canonical = Get-ToolsSnapshot 'tools'
    Install-LiveTools $canonical.Tree $canonical.Path @(Get-ToolFiles $canonical.Path)
  } elseif ($seat -eq 'tools_live' -or $WithToolsLive) {
    Install-LiveTools $tree $snapshot $sourceFiles
  }
  if ($seat -eq 'tools_live') { exit 0 }
  if ($seat -like 'board*') {
    Install-CodexLaneTools $snapshot $sourceFiles $tree.Substring(0, 12) $previousTools
    if ($NoRotate) { Write-Step 'kept old backups: -NoRotate (R417)' }
    else { try { Remove-OldBackups } catch { Write-Step "kept old backups: $($_.Exception.Message)" } }
    exit 0
  }
  if (Test-ToolsMatch $liveTools $snapshot $sourceFiles) {
    Assert-IdleLane
    Write-Step "tools already match origin/main $commit"
    Write-ToolsVersion $commit
    Write-RunnerHashes
    exit 0
  }

  Assert-IdleLane
  $staged = $null
  $backup = $null
  try {
    $stagePath = Join-Path $sourceRoot "$Build-stage-$([guid]::NewGuid().ToString('N'))"
    $staged = (New-Item -ItemType Directory -Path $stagePath).FullName
    Copy-Tools $liveTools $staged 'copied old tools to staging'
    Copy-Tools $snapshot $staged 'copied main tools to staging'
    if (-not (Test-ToolsMatch $staged $snapshot $sourceFiles)) { throw 'staged tools failed verification' }
    Write-Step 'verified staged tools'
    Assert-IdleLane

    # No live files are overwritten one by one. Keep the original directory as the dated backup.
    $backupPath = Join-Path $backupRoot ('{0}_{1:yyyyMMdd_HHmmss}' -f $Build, (Get-Date))
    $backup = (New-Item -ItemType Directory -Path $backupPath).FullName
    $original = Join-Path $backup 'tools'
    $activated = $false
    Move-LaneTools $liveTools $original
    try {
      Write-Step "backed up tools to $backup"
      Move-LaneTools $staged $liveTools
      $activated = $true
      Write-Step "installed origin/main $commit"
      Write-ToolsVersion $commit
    } catch {
      $installError = $_
      try {
        if ($activated) { Move-LaneTools $liveTools $staged }
        Move-LaneTools $original $liveTools
      } catch {
        $restoreFailed = $true
        throw "restore failed, old tools kept at ${original}: $($_.Exception.Message)"
      }
      throw $installError
    }
  } catch {
    $swapError = $_
    $cleanup = @(Remove-FailedLaneSwap $staged $backup)
    try {
      $holders = @(Get-LaneToolsHolders $liveTools)
      $diagnostic = if ($holders.Count) { $holders -join ' | ' } else { 'none found' }
    } catch { $diagnostic = "lookup failed: $($_.Exception.Message)" }
    $cleanupNote = if ($cleanup.Count) { '; ' + ($cleanup -join '; ') } else { '' }
    throw "$($swapError.Exception.Message) (tools folder holders: $diagnostic)$cleanupNote"
  }
  Write-RunnerHashes
  if ($NoRotate) { Write-Step 'kept old backups: -NoRotate (R417)' }
  else { try { Remove-OldBackups } catch { Write-Step "kept old backups: $($_.Exception.Message)" } }
} catch {
  $message = "FAILED: $($_.Exception.Message)"
  try { Write-Step $message } catch { Write-Host "$Build $message" }
  if ($restoreFailed) { exit 2 } # The watcher must not fall back to a tool tree whose restore failed.
  exit 1
} finally {
  if ($lock) { $lock.Dispose() }
  foreach ($held in @($checkoutLock)) { if ($held) { $held.Dispose() } }
}
