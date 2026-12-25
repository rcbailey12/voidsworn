# Issue 2812. Immutable hardlinks for large payloads in read-only helper slots.
# A file that needs an in-place writer is materialized before the writer runs.
function Initialize-SlotPayloadNative {
  if ('VoidswornSlotPayload' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
public static class VoidswornSlotPayload {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern bool MoveFileEx(string from, string to, int flags);
  public static void Replace(string from, string to) {
    if (!MoveFileEx(@"\\?\" + from, @"\\?\" + to, 1))
      throw new Win32Exception(Marshal.GetLastWin32Error());
  }
}
'@
}

function Assert-PayloadPath($base, $relative) {
  if ($relative -notmatch '\A[^:/\\]+(?:[/\\][^:/\\]+)*\z' -or ($relative -split '[/\\]') -contains '..' -or
      ($relative -split '[/\\]') -contains '.') { throw "invalid payload path: $relative" }
  $p = $base
  foreach ($part in ($relative -split '[/\\]')) {
    $p = Join-Path $p $part
    $item = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "payload path is a link: $p" }
  }
  return $p
}

function Set-PayloadReadOnly($file) {
  $everyone = [Security.Principal.SecurityIdentifier]::new('S-1-1-0')
  $rights = [Security.AccessControl.FileSystemRights]'WriteData,AppendData'
  $deny = [Security.AccessControl.FileSystemAccessRule]::new($everyone, $rights, 'Deny')
  $acl = Get-Acl -LiteralPath $file
  $acl.AddAccessRule($deny)
  Set-Acl -LiteralPath $file -AclObject $acl
}

function Open-PayloadLock($pool, $waitSeconds = 600) {
  # Issue 3157 (Dec 7): with three GPU lines, two slot checkouts can reach the shared pool together. Wait for the
  # other job's lock instead of failing the second job, as the GPU turn locks do. Only a Windows sharing or lock
  # violation (32, 33) is retried; any other I/O error is thrown at once.
  $path = Assert-PayloadPath $pool '.lock'
  $deadline = [DateTime]::UtcNow.AddSeconds($waitSeconds)
  while ($true) {
    try { return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] {
      $io = $_.Exception
      while ($null -ne $io -and -not ($io -is [IO.IOException])) { $io = $io.InnerException }
      $code = if ($null -ne $io) { $io.HResult -band 0xFFFF } else { 0 }
      if ($code -ne 32 -and $code -ne 33) { throw }
      if ([DateTime]::UtcNow -ge $deadline) {
        Write-Warning ("slot payloads: gave up after {0} s waiting for {1}" -f $waitSeconds, $path)
        throw (New-Object IO.IOException ("timed out after {0} s waiting for the shared payload lock {1}" -f $waitSeconds, $path), $io)
      }
      Start-Sleep -Milliseconds 500
    }
  }
}

function Get-PayloadReceipt($slot) {
  $path = Assert-PayloadPath $slot 'shared_payloads.txt'
  $names = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  if ([IO.File]::Exists($path)) {
    foreach ($name in [IO.File]::ReadAllLines($path)) { if ($name) { $null = $names.Add($name) } }
  }
  return @{ Path = $path; Names = $names }
}

function Protect-PayloadPath($receipt, $relative) {
  if ($receipt.Names.Add($relative)) { [IO.File]::AppendAllLines($receipt.Path, [string[]]@($relative)) }
}

function Materialize-SlotPayloads($slot, $repo) {
  $receipt = Get-PayloadReceipt $slot
  if (-not $receipt.Names.Count) { return }
  Initialize-SlotPayloadNative
  foreach ($relative in $receipt.Names) {
    $file = Assert-PayloadPath $repo $relative
    if (-not [IO.File]::Exists($file)) { continue }
    # Don't copy a file already replaced by Git or Godot. Test without truncating.
    try { ([IO.File]::Open($file, 'Open', 'Write', 'ReadWrite')).Dispose(); continue }
    catch [UnauthorizedAccessException] { }
    $temp = "$file.private-$([guid]::NewGuid().ToString('N'))"
    try {
      $inputFile = [IO.File]::OpenRead($file)
      try {
        $outputFile = [IO.File]::Open($temp, 'CreateNew', 'Write')
        try { $inputFile.CopyTo($outputFile) } finally { $outputFile.Dispose() }
      } finally { $inputFile.Dispose() }
      [IO.File]::SetLastWriteTimeUtc($temp, [IO.File]::GetLastWriteTimeUtc($file))
      [VoidswornSlotPayload]::Replace($temp, $file)
    } finally { [IO.File]::Delete($temp) }
  }
  [IO.File]::Delete($receipt.Path)
}

function Get-LargeSlotPayloads($repo, $group, [switch]$ShipSource) {
  if ($group -eq 'tracked') {
    foreach ($relative in (Run-Git -C $repo -c core.quotepath=false ls-files)) {
      if ($relative -match '["\x00-\x1f]') { continue }
      $file = Get-Item -LiteralPath (Join-Path $repo $relative) -Force -ErrorAction SilentlyContinue
      if ($file -is [IO.FileInfo] -and $file.Length -ge 1MB) { $relative }
    }
    return
  }
  $paths = if ($ShipSource) { @('gen', 'assets/ships') }
    elseif ($group -eq 'imports') { @('godot/.godot/imported') } else { @('godot/gen', 'godot/assets/ships') }
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  foreach ($relative in $paths) {
    $dir = Get-Item -LiteralPath (Assert-PayloadPath $repo $relative) -Force -ErrorAction SilentlyContinue
    if ($dir -is [IO.DirectoryInfo]) { $pending.Push($dir) }
  }
  while ($pending.Count) {
    foreach ($item in $pending.Pop().EnumerateFileSystemInfos()) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($item -is [IO.DirectoryInfo]) { $pending.Push($item); continue }
      if ($item.Length -ge 1MB) { $item.FullName.Substring($repo.Length + 1).Replace('\', '/') }
    }
  }
}

function Get-PayloadAnchor($pool, $file, [switch]$PreserveTime) {
  $suffix = if ($PreserveTime) { '-' + $file.LastWriteTimeUtc.Ticks } else { '' }
  return Assert-PayloadPath $pool ((Hash $file.FullName) + $suffix + '.bin')
}

function Read-PayloadIndex($pool, $name, $key) {
  $file = Assert-PayloadPath $pool $name
  if (-not [IO.File]::Exists($file)) { return }
  $lines = [IO.File]::ReadAllLines($file)
  if (-not $lines.Count -or $lines[0] -cne $key) { return }
  $lines | Select-Object -Skip 1
}

function Write-PayloadIndex($pool, $name, [string[]]$lines) {
  $dst = Assert-PayloadPath $pool $name
  $temp = "$dst-$([guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllLines($temp, $lines)
    [VoidswornSlotPayload]::Replace($temp, $dst)
  } finally { [IO.File]::Delete($temp) }
}

function Link-IndexedPayload($pool, $repo, $receipt, $line, $prefix) {
  if ($line -notmatch '\A([a-f0-9]{64}(?:-\d+)?\.bin)\t([^\x00-\x1f]+)\z') { throw 'invalid slot payload index' }
  $key = $Matches[1]
  $relative = $Matches[2]
  $anchor = Assert-PayloadPath $pool $key
  if ($prefix -and -not $relative.StartsWith($prefix, [StringComparison]::Ordinal)) { throw 'payload index path outside its group' }
  $dst = Assert-PayloadPath $repo $relative
  if (-not [IO.File]::Exists($anchor) -or (Test-Path -LiteralPath $dst)) { return 0L }
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
  Protect-PayloadPath $receipt $relative
  $null = New-Item -ItemType HardLink -Path $dst -Target $anchor
  return (Get-Item -LiteralPath $dst).Length
}

function Initialize-SlotTrackedTree($slot, $repo, $pin) {
  if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return }
  $pool = Assert-PayloadPath $slotsRoot 'shared_payloads'
  if (-not [IO.Directory]::Exists($pool)) { return }
  try { $lock = Open-PayloadLock $pool 120 }
  catch [IO.IOException] { return } # Fall back to the ordinary clone.
  try {
    $lines = @(Read-PayloadIndex $pool 'tracked.tsv' $pin)
    if (-not $lines.Count) { return }
    Run-Git -C $repo read-tree $pin | Out-Null
    $receipt = Get-PayloadReceipt $slot
    $bytes = 0L
    foreach ($line in $lines) { $bytes += Link-IndexedPayload $pool $repo $receipt $line '' }
    # checkout-index skips files already in place and reports exit 1 even in
    # quiet mode. Refresh immediately proves all entries, including the links.
    try { Run-Git -C $repo -c core.autocrlf=false checkout-index --all --quiet | Out-Null }
    catch { if ($_.Exception.Message -ne 'git failed: checkout-index: exit 1') { throw } }
    Run-Git -C $repo -c core.autocrlf=false update-index --refresh | Out-Null
    Write-Output ("slot payloads checkout: {0:F3} GiB linked before checkout" -f ($bytes / 1GB))
  } finally { $lock.Dispose() }
}

function Get-SlotImportKey($repo, $fleet, $godot) {
  # Issue 4219 Dec 20 cross-review: include engine SHA-256 AND project.godot SHA-256 in the imports.tsv key.
  # The old key hashed only the fleet manifest plus the engine's FullName, Length and LastWriteTimeUtc.Ticks,
  # which collides when a planted or rebuilt engine keeps the same size and mtime, or when project.godot's
  # importer section changes without a Git pin bump. Both producers (slotpayloads imports via Share-SlotPayloads)
  # and consumers (slotpayloads seedimports via Seed-SlotImports) read the key through this helper, so mismatched
  # engine/project bytes simply miss the index instead of seeding stale .godot/imported bytes.
  $exe = Get-Item -LiteralPath $godot -Force
  if ($exe -isnot [IO.FileInfo]) { throw 'missing Godot executable for import cache' }
  $pin = Run-Git -C $repo rev-parse HEAD | Select-Object -Last 1
  $engineHash = Get-ImportEngineHash $godot
  $engineKey = (Get-Sha256Lines ($engineHash -split "`n")).ToLowerInvariant()
  if ($engineKey -cnotmatch '\A[0-9a-f]{64}\z') { throw 'slot import key needs an exact engine SHA-256' }
  $projectFile = Assert-PayloadPath $repo 'godot/project.godot'
  if (-not [IO.File]::Exists($projectFile)) { throw 'slot import key needs project.godot' }
  $projectHash = Hash $projectFile
  if ($projectHash -cnotmatch '\A[0-9a-f]{64}\z') { throw 'slot import key needs an exact project.godot SHA-256' }
  return "$pin $(Hash $fleet) $($exe.FullName) $($exe.Length) $($exe.LastWriteTimeUtc.Ticks) engine=$engineKey project=$projectHash"
}

function Get-SlotImportBasename($relative) {
  $md5 = [Security.Cryptography.MD5]::Create()
  try { $digest = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes('res://' + $relative.Substring(6))) }
  finally { $md5.Dispose() }
  return "$(Split-Path -Leaf $relative)-$([BitConverter]::ToString($digest).Replace('-', '').ToLowerInvariant())"
}

function Get-SlotImportProof($repo) {
  Assert-NoLinks $repo
  $file = Assert-PayloadPath $repo 'godot/.godot/slot_import.json'
  if ([IO.File]::Exists($file)) {
    try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))) } catch { return }
  }
}

function Copy-PeerSlotImports($from, $slot, $repo, $ledger) {
  if ($ledger.pending) { return 0 }
  $cache = Assert-PayloadPath $from 'godot/.godot/imported'
  $target = Assert-PayloadPath $repo 'godot/.godot/imported'
  $files = @{}
  foreach ($file in Get-ChildItem -LiteralPath $cache -File) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint -or $file.Name -notmatch '\A(.+-[a-f0-9]{32})\.') { continue }
    $key = $Matches[1]
    if (-not $files.ContainsKey($key)) { $files[$key] = [Collections.Generic.List[IO.FileInfo]]::new() }
    $files[$key].Add($file)
  }
  $plan = [Collections.Generic.List[object]]::new()
  $bytes = 0L; $assets = 0
  $tracked = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($relative in (Run-Git -C $repo -c core.quotepath=false ls-files --cached -- 'godot/*.import')) { $null = $tracked.Add($relative) }
  foreach ($relative in (Run-Git -C $repo -c core.quotepath=false diff --name-only --diff-filter=D HEAD -- 'godot/*.import')) { $null = $tracked.Add($relative) }
  $sidecars = Run-Git -C $from -c core.quotepath=false ls-files --cached --others --exclude-standard -- 'godot/*.import'
  $ignored = Run-Git -C $from -c core.quotepath=false ls-files --others --ignored --exclude-standard -- 'godot/*.import'
  $sidecars = @((@($sidecars) + @($ignored)) | Where-Object { $_ -match '\Agodot/[^"\x00-\x1f]+\.import\z' -and
      -not $_.StartsWith('godot/.godot/') -and -not (Test-Stage7RollbackPath $_) })
  # Only create sidecars Git treats as cache. The normal slot reset preserves them across leases.
  $missing = @($sidecars | Where-Object { -not $tracked.Contains($_) -and -not [IO.File]::Exists((Join-Path $repo $_)) })
  $generated = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  for ($i = 0; $i -lt $missing.Count; $i += 64) {
    $chunk = $missing[$i..([Math]::Min($i + 63, $missing.Count - 1))]
    $result = Get-PCGitOutput $gitExe (@('-C', $repo, '-c', 'core.quotepath=false', 'check-ignore', '--') + $chunk)
    if ($result.Code -notin 0, 1) { throw 'could not check missing import sidecars' }
    foreach ($rel in $result.Stdout) { $null = $generated.Add($rel) }
  }
  foreach ($relative in $sidecars) {
    $res = $relative.Substring(0, $relative.Length - 7)
    $key = Get-SlotImportBasename $res
    if (-not $files.ContainsKey($key)) { continue }
    $outputs = @($files[$key].ToArray() | Where-Object Extension -ne '.md5')
    $stamp = Assert-PayloadPath $cache "$key.md5"
    if (-not $outputs.Count -or -not [IO.File]::Exists($stamp)) { continue }
    $src = Assert-PayloadPath $repo $res
    if (-not [IO.File]::Exists($src)) { continue }
    $srcImport = Assert-PayloadPath $from $relative
    $dstImport = Assert-PayloadPath $repo $relative
    if (-not [IO.File]::Exists($srcImport)) { continue }
    # Godot deliberately skips sidecars marked invalid. Do not spread a failed import from the donor.
    if ([IO.File]::ReadAllText($srcImport) -match '(?m)^valid\s*=\s*false\s*$') { continue }
    $hasSidecar = [IO.File]::Exists($dstImport)
    if ($hasSidecar -and (Hash $srcImport) -cne (Hash $dstImport)) { continue }
    if (-not $hasSidecar -and -not $generated.Contains($relative)) { continue }
    if ([IO.File]::ReadAllText($stamp) -cnotmatch '(?m)^source_md5="([a-f0-9]{32})"\r?$' -or
        $Matches[1] -ine (Get-FileHash -LiteralPath $src -Algorithm MD5).Hash) { continue }
    # Do not mix half of a prior import with new outputs. Never overwrite the receiving slot's files.
    if (@($files[$key].ToArray() | Where-Object { Test-Path -LiteralPath (Join-Path $target $_.Name) }).Count) { continue }
    foreach ($file in ($outputs + (Get-Item -LiteralPath $stamp))) {
      $plan.Add(@{ Source = $file.FullName; Target = Join-Path $target $file.Name; Size = $file.Length })
      $bytes += $file.Length
    }
    if (-not $hasSidecar) {
      $size = (Get-Item -LiteralPath $srcImport).Length
      $plan.Add(@{ Source = $srcImport; Target = $dstImport; Size = $size })
      $bytes += $size
    }
    $assets++
  }
  if (-not $assets) { return 0 }
  $floor = (Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')).Floor
  $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($vt))
  if ((Read-PcFreeBytes $drive) -lt ($floor * 1GB + $bytes)) { return 0 }
  # Record exact donor bytes under the reset lock before copying. A stopped copy can leave only
  # absent paths or these proven bytes, and the existing reset rules still protect any other writes.
  $writes = @(foreach ($copy in $plan) {
    @{ path = $copy.Target.Substring($repo.Length + 1).Replace('\', '/'); hash = Hash $copy.Source; size = $copy.Size; rebuildable = $true }
  })
  if (-not (Test-SlotHeld $slot $ledger.token) -or (Test-SlotHold $slot)) { throw 'slot import lease lost before recording' }
  Add-SlotWrites $ledger 'import-seed' $writes
  Write-SlotLedger $slot $ledger
  # Private copies, not hardlinks: Godot can replace these without changing the donor.
  $null = [IO.Directory]::CreateDirectory($target)
  foreach ($copy in $plan) {
    # Even for a sidecar, stage inside the ignored cache so a killed copy cannot leave a stray project file.
    $temp = Join-Path $target ('.seed-' + [guid]::NewGuid().ToString('N'))
    try {
      [IO.File]::Copy($copy.Source, $temp)
      [IO.File]::Move($temp, $copy.Target)
    } finally { [IO.File]::Delete($temp) }
  }
  return $assets
}

function Seed-SlotImportsFromPeer($slot, $repo, $pin, $engine, $config, $ledger) {
  $choices = @(foreach ($name in Get-SlotNames gpu) {
    $dir = Join-Path $slotsRoot $name
    if ($dir -eq $slot -or -not [IO.Directory]::Exists($dir)) { continue }
    try {
      $proof = Get-SlotImportProof (Join-Path $dir 'repo')
      if ($proof.engine -cne $engine -or $proof.config -cne $config -or $proof.pin -cnotmatch '\A[0-9a-f]{40}\z' -or $proof.assets -le 0) { continue }
      # Issue 4219 / Issue 4206: distance to the donor's pin is used only for ranking (nearer history first). The
      # per-file matching inside Copy-PeerSlotImports already keys every seeded asset on exact source_md5 bytes and
      # byte-identical .import options, so a far peer with matching assets is still a safe donor; the old 20 commit
      # cutoff was discarding warm GPU slots that could have skipped a 58 minute cold --import.
      $distance = [int]::MaxValue
      if ($proof.pin -ceq $pin) {
        $distance = 0
      } else {
        $refs = @('rev-list', '--count', "$pin...$($proof.pin)")
        $d = Get-PCGitOutput $gitExe (@('--git-dir', $mirror) + $refs)
        if ($d.Code -ne 0) { $d = Get-PCGitOutput $gitExe (@('-C', $repo) + $refs) }
        if ($d.Code -eq 0 -and $d.Stdout[0] -match '\A\d+\z') { $distance = [int]$d.Stdout[0] }
      }
      @{ Name = $name; Dir = $dir; Proof = $proof; Distance = $distance }
    } catch { Write-Verbose "slot import donor $name not usable: $($_.Exception.Message)" }
  })
  foreach ($choice in ($choices | Sort-Object { $_.Distance }, { -[int]$_.Proof.assets }, { $_.Name })) {
    $dir = $choice.Dir; $lease = $reset = $null
    try {
      Assert-SlotDir $dir
      $lease = Open-SlotReviewLock (Join-Path $dir '.slot-lease') $false
      $reset = Open-SlotReviewLock (Join-Path $dir '.slot-reset') $false
      if ((Test-SlotHold $dir) -or (Get-LiveSlotOwner $dir)) { continue }
      $from = Join-Path $dir 'repo'
      $proof = Get-SlotImportProof $from
      if ($proof.stamp -cne $choice.Proof.stamp -or (Run-Git -C $from rev-parse HEAD) -cne $proof.pin) { continue }
      if ((Copy-PeerSlotImports $from $slot $repo $ledger) -gt 0) { return $choice.Name }
    } catch { Write-Verbose "slot import donor $($choice.Name) not usable: $($_.Exception.Message)" }
    finally {
      if ($reset) { $reset.Dispose() }
      if ($lease) { $lease.Dispose() }
    }
  }
}

function Get-ImportEngineHash($godot) {
  $parts = @((Hash $godot))
  if ($godot -match '(?i)_console\.exe$') {
    $engine = $godot -replace '(?i)_console\.exe$', '.exe'
    if ([IO.File]::Exists($engine)) { $parts += Hash $engine }
  }
  return ($parts -join "`n")
}

function Get-Sha256Lines([string[]]$lines) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes(($lines -join "`n")))).Replace('-', '') }
  finally { $sha.Dispose() }
}

function Get-QueueImportCheckpoint($repo, $godot, $pin) {
  if ($env:PC_GPU_QUEUE_BATCH_SHA -cnotmatch '\A[0-9a-f]{64}\z' -or -not $env:PC_GPU_QUEUE_JOB) { return }
  $cache = Assert-PayloadPath $repo 'godot/.godot'
  $items = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
  $items.Push((Get-Item -LiteralPath $cache -Force))
  foreach ($row in (Get-SlotStatusRows $repo)) {
    if (-not $row.path.StartsWith('godot/')) { continue }
    # A modified tracked project file may have been made by a preflight hook. Start a fresh import in that case.
    if ($row.code -notin '??', '!!') { return }
    if ($row.path -cmatch '\Agodot/\.godot(?:/|\z)') { continue }
    $p = Assert-SlotWritePath $repo $row.path.TrimEnd('/')
    $items.Push((Get-Item -LiteralPath $p -Force))
  }
  $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  while ($items.Count) {
    $item = $items.Pop()
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
    if ($item -is [IO.DirectoryInfo]) {
      foreach ($child in $item.EnumerateFileSystemInfos()) { $items.Push($child) }
    } elseif ($item.FullName -cne (Join-Path $cache 'slot_import.json')) {
      $files[$item.FullName.Substring($repo.Length + 1).Replace('\', '/')] = Hash $item.FullName
    }
  }
  # A plain --import reads the project and the engine, not the installed queue tools.
  # The pin covers clean tracked files. The list below proves local inputs and the finished cache.
  $lines = @('queue-import-v2', $env:PC_GPU_QUEUE_JOB, $env:PC_GPU_QUEUE_BATCH_SHA, $pin, (Get-ImportEngineHash $godot))
  $keys = [string[]]@($files.Keys)
  [Array]::Sort($keys, [StringComparer]::Ordinal)
  $lines += @(foreach ($key in $keys) { "$($files[$key]) $key" })
  return (Get-Sha256Lines $lines)
}

function Get-AttemptImportStatusFiles($repo) {
  $items = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
  foreach ($row in (Get-SlotStatusRows $repo)) {
    if (-not $row.path.StartsWith('godot/')) { continue }
    # A modified tracked project file may have been made by a preflight hook. Start a fresh import in that case.
    if ($row.code -notin '??', '!!') { return $null }
    if ($row.path -cmatch '\Agodot/\.godot(?:/|\z)') { continue }
    $p = Assert-SlotWritePath $repo $row.path.TrimEnd('/')
    $items.Push((Get-Item -LiteralPath $p -Force))
  }
  $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  while ($items.Count) {
    $item = $items.Pop()
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $null }
    if ($item -is [IO.DirectoryInfo]) {
      foreach ($child in $item.EnumerateFileSystemInfos()) { $items.Push($child) }
    } else {
      $files[$item.FullName.Substring($repo.Length + 1).Replace('\', '/')] = Hash $item.FullName
    }
  }
  return @{ Files = $files }
}

function Get-AttemptImportInputKey($pin, $engineHash, $files) {
  if ($env:PC_GPU_QUEUE_BATCH_SHA -cnotmatch '\A[0-9a-f]{64}\z' -or -not $env:PC_GPU_QUEUE_JOB) { return $null }
  $lines = @('attempt-import-inputs-v1', $env:PC_GPU_QUEUE_JOB, $env:PC_GPU_QUEUE_BATCH_SHA, $pin, $engineHash)
  $keys = [string[]]@($files.Keys)
  [Array]::Sort($keys, [StringComparer]::Ordinal)
  $lines += @(foreach ($key in $keys) { "$($files[$key]) $key" })
  return (Get-Sha256Lines $lines)
}

function Test-AttemptIgnoredSidecars($repo, [string[]]$paths) {
  if (-not $paths.Count) { return $true }
  foreach ($rel in $paths) {
    if ($rel -cnotmatch '\Agodot/[^"\x00-\x1f]+\.(?:import|uid)\z' -or
        $rel.StartsWith('godot/.godot/', [StringComparison]::Ordinal) -or (Test-Stage7RollbackPath $rel)) {
      return $false
    }
  }
  for ($i = 0; $i -lt $paths.Count; $i += 64) {
    $chunk = @($paths[$i..([Math]::Min($i + 63, $paths.Count - 1))])
    $result = Get-PCGitOutput $gitExe (@('-C', $repo, '-c', 'core.quotepath=false', 'check-ignore', '--') + $chunk)
    if ($result.Code -ne 0) { return $false }
    $ignored = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($line in $result.Stdout) { if ($line) { $null = $ignored.Add($line) } }
    foreach ($rel in $chunk) { if (-not $ignored.Contains($rel)) { return $false } }
  }
  return $true
}

function Get-AttemptImportOutputSnapshot($repo, [string[]]$sidecarPaths) {
  $cache = Assert-PayloadPath $repo 'godot/.godot'
  $cacheInfo = Get-Item -LiteralPath $cache -Force -ErrorAction SilentlyContinue
  if (-not ($cacheInfo -is [IO.DirectoryInfo]) -or ($cacheInfo.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
  $items = [Collections.Generic.Stack[IO.FileSystemInfo]]::new()
  $items.Push($cacheInfo)
  $files = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
  $skipProof = Join-Path $cache 'slot_import.json'
  $skipInputs = Join-Path $cache 'slot_import_inputs.json'
  while ($items.Count) {
    $item = $items.Pop()
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $null }
    if ($item -is [IO.DirectoryInfo]) {
      foreach ($child in $item.EnumerateFileSystemInfos()) { $items.Push($child) }
    } elseif ($item.FullName -cne $skipProof -and $item.FullName -cne $skipInputs) {
      $rel = $item.FullName.Substring($repo.Length + 1).Replace('\', '/')
      $files[$rel] = @{ FullName = $item.FullName; Hash = (Hash $item.FullName); Size = $item.Length; InCache = $true }
    }
  }
  foreach ($rel in $sidecarPaths) {
    if ($rel -cnotmatch '\Agodot/[^"\x00-\x1f]+\.(?:import|uid)\z' -or
        $rel.StartsWith('godot/.godot/', [StringComparison]::Ordinal) -or (Test-Stage7RollbackPath $rel)) { return $null }
    $full = Assert-SlotWritePath $repo $rel
    $item = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
    if (-not ($item -is [IO.FileInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
    $files[$rel] = @{ FullName = $item.FullName; Hash = (Hash $item.FullName); Size = $item.Length; InCache = $false }
  }
  if (-not $files.Count) { return $null }
  $keys = [string[]]@($files.Keys)
  [Array]::Sort($keys, [StringComparer]::Ordinal)
  $lines = @('attempt-import-outputs-v1') + @(foreach ($key in $keys) { "$($files[$key].Hash) $key" })
  return @{ Key = (Get-Sha256Lines $lines); Files = $files }
}

function Open-AttemptDonorLock($jobHome, $donorDir) {
  $attemptLease = Join-Path $donorDir.FullName '.voidsworn-attempt-active'
  $item = Get-Item -LiteralPath $attemptLease -Force -ErrorAction SilentlyContinue
  if ($item) {
    if ($item -isnot [IO.FileInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'donor attempt lease is not a plain file'
    }
    return Open-SlotReviewLock $attemptLease $false
  }
  $jobLease = Join-Path $jobHome.FullName '.voidsworn-run-active'
  Assert-NoLinks $jobLease
  return Open-SlotReviewLock $jobLease $false
}

function Remove-AttemptResumeTree($dir) {
  if (-not [IO.Directory]::Exists($dir)) { return }
  $item = Get-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
  if (-not ($item -is [IO.DirectoryInfo]) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
  foreach ($child in $item.EnumerateFileSystemInfos()) {
    if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($child -is [IO.DirectoryInfo]) { Remove-AttemptResumeTree $child.FullName }
    else { [IO.File]::Delete($child.FullName) }
  }
  [IO.Directory]::Delete($dir)
}

function Copy-AttemptImportFromDonor($jobHome, $attempt, $checkoutName, $repo, $pin, $config, $engine, $engineHash, $fleet, $targetInputKey) {
  $cacheDir = Assert-PayloadPath $repo 'godot/.godot'
  if ((Test-Path -LiteralPath (Join-Path $cacheDir 'imported'))) { return $false }
  $candidates = @(foreach ($cand in $jobHome.EnumerateDirectories('out_*')) {
    $candFull = $cand.FullName.TrimEnd('\', '/')
    if ($cand.Name -cnotmatch '\Aout_\d{8}_\d{6}_\d+\z' -or $candFull -ieq $attempt) { continue }
    if ($cand.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $done = Get-Item -LiteralPath (Join-Path $candFull 'done.txt') -Force -ErrorAction SilentlyContinue
    if (-not ($done -is [IO.FileInfo]) -or ($done.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $done.Length -le 0) { continue }
    @{ Dir = $cand; DoneTime = $done.LastWriteTimeUtc }
  })
  foreach ($row in ($candidates | Sort-Object @{ Expression = { $_.DoneTime }; Descending = $true }, @{ Expression = { $_.Dir.Name }; Descending = $true })) {
    $cand = $row.Dir
    $lock = $null
    try {
      $lock = Open-AttemptDonorLock $jobHome $cand
      $donorRepo = Assert-PayloadPath $cand.FullName $checkoutName
      $donorRepoItem = Get-Item -LiteralPath $donorRepo -Force -ErrorAction SilentlyContinue
      if (-not ($donorRepoItem -is [IO.DirectoryInfo]) -or ($donorRepoItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
      $donorProof = Get-SlotImportProof $donorRepo
      if (-not $donorProof -or $donorProof.version -ne 2 -or
          $donorProof.queue_job -cne $env:PC_GPU_QUEUE_JOB -or
          $donorProof.batch_sha -cne $env:PC_GPU_QUEUE_BATCH_SHA -or
          $donorProof.checkout -cne $checkoutName -or
          $donorProof.pin -cne $pin -or
          $donorProof.config -cne $config -or
          $donorProof.engine_hash -cne $engineHash -or
          $donorProof.fleet -cne $fleet -or
          [int]$donorProof.assets -le 0 -or
          $donorProof.input_key -cne $targetInputKey -or
          $donorProof.output_key -cnotmatch '\A[0-9A-F]{64}\z') { continue }
      $sidecars = [string[]]@($donorProof.generated_sidecars | Where-Object { $_ })
      $conflict = $false
      foreach ($rel in $sidecars) {
        $dst = Assert-SlotWritePath $repo $rel
        if ((Test-Path -LiteralPath $dst)) { $conflict = $true; break }
      }
      if ($conflict -or -not (Test-AttemptIgnoredSidecars $repo $sidecars)) { continue }
      $donorOut = Get-AttemptImportOutputSnapshot $donorRepo $sidecars
      if (-not $donorOut -or $donorOut.Key -cne $donorProof.output_key) { continue }
      $copyBytes = 0L
      foreach ($entry in $donorOut.Files.Values) { $copyBytes += [long]$entry.Size }
      $floor = (Get-PcDiskSettings (Join-Path $vt 'work217/runner_settings.txt')).Floor
      $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($vt))
      if ((Read-PcFreeBytes $drive) -lt ($floor * 1GB + $copyBytes)) { continue }
      $godotDir = Assert-PayloadPath $repo 'godot'
      $stage = Join-Path $godotDir ('.godot.resume-' + [guid]::NewGuid().ToString('N'))
      $placedSidecars = [Collections.Generic.List[string]]::new()
      $movedCache = $false
      try {
        $null = [IO.Directory]::CreateDirectory($stage)
        foreach ($rel in $donorOut.Files.Keys) {
          $entry = $donorOut.Files[$rel]
          if ($entry.InCache) {
            $sub = $rel.Substring('godot/.godot/'.Length)
            $dst = Assert-PayloadPath $stage $sub
            $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
            [IO.File]::Copy($entry.FullName, $dst)
          } else {
            $dst = Assert-SlotWritePath $repo $rel
            $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
            $tmp = Join-Path $stage ('.sidecar-' + [guid]::NewGuid().ToString('N'))
            [IO.File]::Copy($entry.FullName, $tmp)
            [IO.File]::Move($tmp, $dst)
            $placedSidecars.Add($dst)
          }
        }
        if ([IO.Directory]::Exists($cacheDir)) {
          foreach ($meta in 'slot_import.json', 'slot_import_inputs.json') {
            $mp = Join-Path $cacheDir $meta
            if ([IO.File]::Exists($mp)) { [IO.File]::Delete($mp) }
          }
          [IO.Directory]::Delete($cacheDir)
        }
        [IO.Directory]::Move($stage, $cacheDir)
        $movedCache = $true
        $copiedOut = Get-AttemptImportOutputSnapshot $repo $sidecars
        if (-not $copiedOut -or $copiedOut.Key -cne $donorProof.output_key) {
          throw 'copied import checkpoint verification failed'
        }
        $proofFile = Join-Path $cacheDir 'slot_import.json'
        $combined = Get-Sha256Lines @('attempt-import-v2', $targetInputKey, $copiedOut.Key)
        Save-SlotReceipt $proofFile @{ version = 2; pin = $pin; config = $config; engine = $engine; engine_hash = $engineHash
          fleet = $fleet; assets = [int]$donorProof.assets; stamp = [guid]::NewGuid().ToString('N')
          queue_job = $env:PC_GPU_QUEUE_JOB; batch_sha = $env:PC_GPU_QUEUE_BATCH_SHA; checkout = $checkoutName
          input_key = $targetInputKey; output_key = $copiedOut.Key; generated_sidecars = $sidecars; checkpoint = $combined }
        return $true
      } catch {
        foreach ($dst in $placedSidecars) {
          if ([IO.File]::Exists($dst)) { try { [IO.File]::Delete($dst) } catch { } }
        }
        try { Remove-AttemptResumeTree $stage } catch { }
        if ($movedCache) { try { Remove-AttemptResumeTree $cacheDir } catch { } }
        Write-Verbose "attempt import donor $($cand.Name) copy failed: $($_.Exception.Message)"
      }
    } catch {
      Write-Verbose "attempt import donor $($cand.Name) not usable: $($_.Exception.Message)"
    } finally {
      if ($lock) { $lock.Dispose() }
    }
  }
  return $false
}

function Update-AttemptImport($jobHome, $attempt, $checkoutName, $repo, $godot, $phase) {
  $exe = Get-Item -LiteralPath $godot
  $engine = "$($exe.FullName) $($exe.Length) $($exe.LastWriteTimeUtc.Ticks)"
  $engineHash = Get-ImportEngineHash $godot
  $cacheDir = Assert-PayloadPath $repo 'godot/.godot'
  $proofFile = Join-Path $cacheDir 'slot_import.json'
  $inputsFile = Join-Path $cacheDir 'slot_import_inputs.json'
  $importedDir = Join-Path $cacheDir 'imported'
  $pin = Run-Git -C $repo rev-parse HEAD
  $config = Hash (Assert-PayloadPath $repo 'godot/project.godot')
  $manifest = Assert-PayloadPath $repo 'godot/gen/manifest.json'
  $fleet = if ([IO.File]::Exists($manifest)) { Hash $manifest } else { '' }
  $assets = if ([IO.Directory]::Exists($importedDir)) { @(Get-ChildItem -LiteralPath $importedDir -File -Filter '*.md5').Count } else { 0 }
  if ($phase -eq 'resume' -and $env:PC_GPU_QUEUE_RESUME -eq '1' -and $env:PC_GPU_QUEUE_JOB -and
      $env:PC_GPU_QUEUE_BATCH_SHA -cmatch '\A[0-9a-f]{64}\z') {
    $preSnap = Get-AttemptImportStatusFiles $repo
    if ($null -ne $preSnap) {
      $targetInputKey = Get-AttemptImportInputKey $pin $engineHash $preSnap.Files
      if ($targetInputKey -and (Copy-AttemptImportFromDonor $jobHome $attempt $checkoutName $repo $pin $config $engine $engineHash $fleet $targetInputKey)) {
        Write-Output 'verified import checkpoint'
        return
      }
    }
  }
  if ($phase -in 'begin', 'resume') {
    if ([IO.File]::Exists($proofFile)) { [IO.File]::Delete($proofFile) }
    if ([IO.File]::Exists($inputsFile)) { [IO.File]::Delete($inputsFile) }
    if ($env:PC_GPU_QUEUE_BATCH_SHA -cmatch '\A[0-9a-f]{64}\z' -and $env:PC_GPU_QUEUE_JOB) {
      $preSnap = Get-AttemptImportStatusFiles $repo
      if ($null -ne $preSnap) {
        $inputKey = Get-AttemptImportInputKey $pin $engineHash $preSnap.Files
        if ($inputKey) {
          $keys = [string[]]@($preSnap.Files.Keys)
          [Array]::Sort($keys, [StringComparer]::Ordinal)
          $entries = [string[]]@(foreach ($k in $keys) { "$($preSnap.Files[$k]) $k" })
          $null = [IO.Directory]::CreateDirectory($cacheDir)
          Save-SlotReceipt $inputsFile @{ pin = $pin; engine_hash = $engineHash; queue_job = $env:PC_GPU_QUEUE_JOB
            batch_sha = $env:PC_GPU_QUEUE_BATCH_SHA; input_key = $inputKey; files = $entries }
        }
      }
    }
    Write-Output 'cold import, full'
    return
  }
  $savedInputs = $null
  if ([IO.File]::Exists($inputsFile)) {
    try { $savedInputs = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($inputsFile)) } catch { $savedInputs = $null }
    try { [IO.File]::Delete($inputsFile) } catch { }
  }
  if (-not $assets) { return }
  if ($phase -eq 'checkpoint' -and $env:PC_GPU_QUEUE_BATCH_SHA -cmatch '\A[0-9a-f]{64}\z' -and $env:PC_GPU_QUEUE_JOB) {
    $afterSnap = Get-AttemptImportStatusFiles $repo
    if ($null -ne $afterSnap) {
      $inputKey = $null
      $sidecars = [string[]]@()
      $validInputs = $true
      if ($savedInputs -and $savedInputs.pin -ceq $pin -and $savedInputs.engine_hash -ceq $engineHash -and
          $savedInputs.queue_job -ceq $env:PC_GPU_QUEUE_JOB -and $savedInputs.batch_sha -ceq $env:PC_GPU_QUEUE_BATCH_SHA -and
          $savedInputs.input_key -cmatch '\A[0-9A-F]{64}\z') {
        $preMap = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
        foreach ($line in @($savedInputs.files | Where-Object { $_ })) {
          if ($line -cnotmatch '\A([0-9a-f]{64}) (godot/.+)\z') { $validInputs = $false; break }
          $preMap[$Matches[2]] = $Matches[1]
        }
        if ($validInputs) {
          foreach ($k in $preMap.Keys) {
            if (-not $afterSnap.Files.ContainsKey($k) -or $afterSnap.Files[$k] -cne $preMap[$k]) { $validInputs = $false; break }
          }
        }
        if ($validInputs) {
          $gen = [Collections.Generic.List[string]]::new()
          foreach ($k in $afterSnap.Files.Keys) {
            if (-not $preMap.ContainsKey($k)) { $gen.Add($k) }
          }
          $sidecars = [string[]]$gen.ToArray()
          [Array]::Sort($sidecars, [StringComparer]::Ordinal)
          if (-not (Test-AttemptIgnoredSidecars $repo $sidecars)) { $validInputs = $false }
          else { $inputKey = $savedInputs.input_key }
        }
      } else {
        $inputKey = Get-AttemptImportInputKey $pin $engineHash $afterSnap.Files
      }
      if ($validInputs -and $inputKey) {
        $outSnap = Get-AttemptImportOutputSnapshot $repo $sidecars
        if ($outSnap) {
          $combined = Get-Sha256Lines @('attempt-import-v2', $inputKey, $outSnap.Key)
          Save-SlotReceipt $proofFile @{ version = 2; pin = $pin; config = $config; engine = $engine; engine_hash = $engineHash
            fleet = $fleet; assets = $assets; stamp = [guid]::NewGuid().ToString('N')
            queue_job = $env:PC_GPU_QUEUE_JOB; batch_sha = $env:PC_GPU_QUEUE_BATCH_SHA; checkout = $checkoutName
            input_key = $inputKey; output_key = $outSnap.Key; generated_sidecars = $sidecars; checkpoint = $combined }
          return
        }
      }
    }
  }
  Save-SlotReceipt $proofFile @{ pin = $pin; config = $config; engine = $engine; fleet = $fleet; assets = $assets
    stamp = [guid]::NewGuid().ToString('N'); checkpoint = $null; queue_job = $env:PC_GPU_QUEUE_JOB }
}

function Update-SlotImport($slot, $repo, $godot, $phase, $ledger) {
  $exe = Get-Item -LiteralPath $godot
  $engine = "$($exe.FullName) $($exe.Length) $($exe.LastWriteTimeUtc.Ticks)"
  $file = Assert-PayloadPath $repo 'godot/.godot/slot_import.json'
  $cache = Assert-PayloadPath $repo 'godot/.godot/imported'
  $before = Get-SlotImportProof $repo
  $pin = Run-Git -C $repo rev-parse HEAD
  $config = Hash (Assert-PayloadPath $repo 'godot/project.godot')
  $manifest = Assert-PayloadPath $repo 'godot/gen/manifest.json'
  $fleet = if ([IO.File]::Exists($manifest)) { Hash $manifest } else { '' }
  $assets = if ([IO.Directory]::Exists($cache)) { @(Get-ChildItem -LiteralPath $cache -File -Filter '*.md5').Count } else { 0 }
  $warm = $assets -and $assets -ge $before.assets -and $before.engine -ceq $engine -and $before.pin -ceq $pin -and
      $before.config -ceq $config -and $before.fleet -ceq $fleet
  $key = $null
  if ($assets -and ($phase -eq 'checkpoint' -or ($phase -eq 'resume' -and $warm -and $before.checkpoint -and
      $before.queue_job -ceq $env:PC_GPU_QUEUE_JOB -and $env:PC_GPU_QUEUE_RESUME -eq '1'))) {
    try { $key = Get-QueueImportCheckpoint $repo $godot $pin }
    catch { Write-Verbose "import checkpoint unavailable: $($_.Exception.Message)" }
  }
  if ($phase -in 'complete', 'checkpoint') {
    if ($assets) {
      Save-SlotReceipt $file @{ pin = $pin; config = $config; engine = $engine; fleet = $fleet; assets = $assets
        stamp = [guid]::NewGuid().ToString('N'); checkpoint = $key; queue_job = $env:PC_GPU_QUEUE_JOB }
    }
    return
  }
  if ($key -and $key -ceq $before.checkpoint) { Write-Output 'verified import checkpoint'; return }
  # A failed or interrupted import must not publish a warm receipt.
  if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
  if ($warm) {
    Write-Output 'warm import'
  } else {
    $donor = Seed-SlotImportsFromPeer $slot $repo $pin $engine $config $ledger
    if ($donor) { Write-Output "cold import, seeded from $donor" } else { Write-Output 'cold import, full' }
  }
}

function Add-SlotImportSidecars($repo, $index) {
  $cache = Assert-PayloadPath $repo 'godot/.godot/imported'
  foreach ($file in Get-ChildItem -LiteralPath $cache -File -Filter '*.md5') {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    $relative = 'godot/.godot/imported/' + $file.Name
    $index.Add("meta`t$relative`t$([Convert]::ToBase64String([IO.File]::ReadAllBytes($file.FullName)))")
  }
  foreach ($relative in (Run-Git -C $repo -c core.quotepath=false ls-files --others --ignored --exclude-standard -- 'godot/*.import')) {
    if ($relative -notmatch '\Agodot/[^"\x00-\x1f]+\.import\z' -or $relative.StartsWith('godot/.godot/')) { continue }
    $file = Assert-PayloadPath $repo $relative
    $index.Add("meta`t$relative`t$([Convert]::ToBase64String([IO.File]::ReadAllBytes($file)))")
  }
}

function Seed-SlotImports($slot, $repo, $key) {
  $pool = Assert-PayloadPath $slotsRoot 'shared_payloads'
  if (-not [IO.Directory]::Exists($pool)) { return }
  try { $lock = Open-PayloadLock $pool 120 }
  catch [IO.IOException] { return }
  try {
    $receipt = Get-PayloadReceipt $slot
    $bytes = 0L
    foreach ($line in @(Read-PayloadIndex $pool 'imports.tsv' $key)) {
      if ($line -match '\Ameta\t(godot/(?:\.godot/imported/[^/\\\t]+\.md5|[^\t]+\.import))\t([a-zA-Z0-9+/=]*)\z') {
        $relative = $Matches[1]
        $content = [Convert]::FromBase64String($Matches[2])
        $dst = Assert-PayloadPath $repo $relative
        if (Test-Path -LiteralPath $dst) { continue }
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
        [IO.File]::WriteAllBytes($dst, $content)
      } else {
        $bytes += Link-IndexedPayload $pool $repo $receipt $line 'godot/.godot/imported/'
      }
    }
    Write-Output ("slot payloads import: {0:F3} GiB linked before import" -f ($bytes / 1GB))
  } finally { $lock.Dispose() }
}

function Seed-SlotShipPayloads($slot, $repo, $source, $fleet = $null) {
  $pool = Assert-PayloadPath $slotsRoot 'shared_payloads'
  if (-not [IO.Directory]::Exists($pool)) { return }
  $lock = Open-PayloadLock $pool
  try {
    $receipt = Get-PayloadReceipt $slot
    $bytes = 0L
    $paths = if ($null -ne $fleet) {
      foreach ($rel in $fleet.Keys) { if ($fleet[$rel].Length -ge 1MB) { $rel.Substring(6) } }
    } else { Get-LargeSlotPayloads $source 'ships' -ShipSource }
    foreach ($relative in $paths) {
      if ($relative -match '^assets/ships/(?:test/|previews/|detail/|(?:manifest\.json|README\.md|a4_props\.gd)$)' -or
          ($relative -match '^assets/ships/' -and $relative.EndsWith('.uid'))) { continue }
      $target = 'godot/' + $relative
      $dst = Assert-PayloadPath $repo $target
      if (Test-Path -LiteralPath $dst) { continue }
      $file = Get-Item -LiteralPath (Assert-PayloadPath $source $relative)
      $anchor = Get-PayloadAnchor $pool $file -PreserveTime
      if (-not [IO.File]::Exists($anchor)) { continue }
      $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst))
      Protect-PayloadPath $receipt $target
      $null = New-Item -ItemType HardLink -Path $dst -Target $anchor
      $bytes += $file.Length
    }
    Write-Output ("slot payloads ships: {0:F3} GiB linked before copy" -f ($bytes / 1GB))
  } finally { $lock.Dispose() }
}

function Share-SlotPayloads($slot, $repo, $group, $importKey = '') {
  if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return }
  Initialize-SlotPayloadNative
  $pool = Assert-PayloadPath $slotsRoot 'shared_payloads'
  $null = [IO.Directory]::CreateDirectory($pool)
  $lock = Open-PayloadLock $pool
  try {
    $receipt = Get-PayloadReceipt $slot
    $shared = 0L
    $key, $indexName = if ($group -eq 'tracked') { (Run-Git -C $repo rev-parse HEAD | Select-Object -Last 1), 'tracked.tsv' }
      elseif ($group -eq 'imports') { $importKey, 'imports.tsv' }
      else { '', '' }
    $makeIndex = $key -and -not @(Read-PayloadIndex $pool $indexName $key).Count
    $index = New-Object 'Collections.Generic.List[string]'
    foreach ($relative in @(Get-LargeSlotPayloads $repo $group | Select-Object -Unique)) {
      $path = Assert-PayloadPath $repo $relative
      $item = Get-Item -LiteralPath $path -Force
      if ($item -isnot [IO.FileInfo]) { continue }
      $identity = Get-FileIdentity $path
      if (-not $identity -or ($identity.Links -ne 1 -and -not $makeIndex)) { continue }
      # Preserve the source time required by the built ship manifest. For
      # tracked files the pinned bytes are authoritative, not checkout time.
      $anchor = Get-PayloadAnchor $pool $item -PreserveTime:($relative -match '^godot/(?:gen|assets/ships)/')
      if ($makeIndex) { $index.Add("$(Split-Path -Leaf $anchor)`t$relative") }
      if ($identity.Links -ne 1) { continue }
      if ([IO.File]::Exists($anchor)) {
        Protect-PayloadPath $receipt $relative
        $temp = "$path.shared-$([guid]::NewGuid().ToString('N'))"
        try {
          $null = New-Item -ItemType HardLink -Path $temp -Target $anchor
          [VoidswornSlotPayload]::Replace($temp, $path)
          $shared += $item.Length
        } finally { [IO.File]::Delete($temp) }
        continue
      }
      Protect-PayloadPath $receipt $relative
      Set-PayloadReadOnly $path
      $null = New-Item -ItemType HardLink -Path $anchor -Target $path
    }
    if ($makeIndex -and $index.Count) {
      if ($group -eq 'imports') { Add-SlotImportSidecars $repo $index }
      Write-PayloadIndex $pool $indexName (@($key) + $index.ToArray())
    }
    if ($group -eq 'imports') {
      foreach ($file in Get-ChildItem -LiteralPath $pool -File -Filter '*.bin') {
        if ($file.Name -notmatch '\A[0-9a-f]{64}(?:-\d+)?\.bin\z' -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $identity = Get-FileIdentity $file.FullName
        if ($identity -and $identity.Links -eq 1) { [IO.File]::Delete($file.FullName) }
      }
    }
    Write-Output ("slot payloads {0}: {1:F3} GiB replaced by shared hardlinks" -f $group, ($shared / 1GB))
  } finally { $lock.Dispose() }
}
