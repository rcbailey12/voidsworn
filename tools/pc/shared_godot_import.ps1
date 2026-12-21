# Issue 3255. A completed import is a seed, never a shared writable .godot directory.
. (Join-Path $PSScriptRoot 'jobs/slot_payloads.ps1')

function Get-SharedGodotGitExe {
  if (-not $script:sharedGodotGitExe) {
    $script:sharedGodotGitExe = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  }
  return $script:sharedGodotGitExe
}

function Get-SharedImportRoot($root) {
  $base = Get-Item -LiteralPath $root -Force
  if ($base -isnot [IO.DirectoryInfo] -or ($base.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'PC root is not a plain folder' }
  return (Assert-PayloadPath $base.FullName 'slots/shared_godot')
}

function Test-SharedLookBenchScratch($projectFull, $scratch) {
  if (-not $scratch) { return $false }
  $scratchFull = [IO.Path]::GetFullPath($scratch).TrimEnd('\', '/')
  $parent = Split-Path -Parent $scratchFull
  $leaf = Split-Path -Leaf $scratchFull
  if (-not $parent -or $leaf -cnotmatch '\Avoidsworn-run-([0-9a-f]{32})\z') { return $false }
  $token = $Matches[1]
  if ($projectFull -ine (Join-Path (Join-Path $scratchFull 'repo') 'godot')) { return $false }
  $owned = Assert-PayloadPath $parent "$leaf/.voidsworn-run-owner"
  if (-not (Test-Path -LiteralPath $owned -PathType Leaf)) { return $false }
  $expected = Assert-PayloadPath $scratchFull 'repo/godot'
  return (([IO.File]::ReadAllText($owned) -ceq $token) -and ($projectFull -ieq $expected))
}

function Test-SharedExportCheckout($projectFull, $root) {
  if (-not $root) { return $false }
  if (-not (Test-Path -LiteralPath $root -PathType Container)) { return $false }
  $base = Get-Item -LiteralPath $root -Force
  if ($base -isnot [IO.DirectoryInfo] -or ($base.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'PC root is not a plain folder'
  }
  $rootFull = $base.FullName.TrimEnd('\', '/')
  if (-not $projectFull.StartsWith($rootFull + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    return $false
  }
  $rel = $projectFull.Substring($rootFull.Length + 1).Replace('\', '/')
  $parts = $rel -split '/'
  # Issue 3398 / 4101: allow owned OPUS3055_EXE and playtest_export cold checkouts (still refusing overnight/other jobs).
  if ($parts.Count -ne 4 -or ($parts[0] -ine 'opus3055exe' -and $parts[0] -ine 'playtest_export') -or
      $parts[1] -cnotmatch '\Aout_[A-Za-z0-9_-]+\z' -or
      $parts[2] -cnotmatch '\A[A-Za-z0-9_-]{1,40}\z' -or $parts[3] -ine 'godot') {
    return $false
  }
  $attempt = Assert-PayloadPath $rootFull "$($parts[0])/$($parts[1])"
  $repo = Assert-PayloadPath $attempt $parts[2]
  $expectedProject = Assert-PayloadPath $repo $parts[3]
  if ($projectFull -ine $expectedProject) { return $false }
  if (-not (Test-Path -LiteralPath $expectedProject -PathType Container)) { return $false }
  $projectFile = Assert-PayloadPath $expectedProject 'project.godot'
  if (-not (Test-Path -LiteralPath $projectFile -PathType Leaf)) { return $false }
  $gitDir = Assert-PayloadPath $repo '.git'
  if (-not (Test-Path -LiteralPath $gitDir -PathType Container)) { return $false }
  $statusFile = Assert-PayloadPath $attempt 'status.txt'
  if (-not (Test-Path -LiteralPath $statusFile -PathType Leaf)) { return $false }
  foreach ($slotMarker in 'slot.txt', 'slots.txt') {
    $slotFile = Assert-PayloadPath $attempt $slotMarker
    if ((Test-Path -LiteralPath $slotFile)) { return $false }
  }
  $checkoutsFile = Assert-PayloadPath $attempt 'checkouts.txt'
  if (-not (Test-Path -LiteralPath $checkoutsFile -PathType Leaf)) { return $false }
  $checkoutName = $parts[2]
  $pins = @()
  foreach ($line in [IO.File]::ReadAllLines($checkoutsFile)) {
    if ($line -imatch '\A([A-Za-z0-9_-]{1,40}) ([0-9a-f]{40})\z' -and $Matches[1] -ceq $checkoutName) {
      $pins += $Matches[2].ToLowerInvariant()
    }
  }
  $uniquePins = @($pins | Select-Object -Unique)
  if ($uniquePins.Count -ne 1) { return $false }
  $gitApp = Get-SharedGodotGitExe
  $repoGitDir = & $gitApp -C $repo rev-parse --git-dir 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $repoGitDir -cne '.git') { return $false }
  $head = & $gitApp -C $repo rev-parse HEAD 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $head -cne $uniquePins[0]) { return $false }
  return $true
}

function Test-SharedGpuSlotCheckout($projectFull, $root) {
  # Issue 4219 / Issue 4206 + Dec 20 cross-review: owner.txt sits in the slot dir (slots/slot_gpu_N/owner.txt), but
  # slot.txt lives under the ATTEMPT directory that owner.txt names on its 'attempt <path>' line, with content
  # "<slotDir>|<token>" (opus_job_head.ps1 line 2042). The earlier version read slot.txt from the slot dir and
  # refused every real PC job. This version reads both files from the places opus_job_head actually writes them
  # and verifies they agree. The attempt path must sit under $root and pass Assert-PayloadPath, so a planted
  # owner.txt cannot steer this check at any path outside the PC tree. RULEBOOK 3.3 untrusted-path rejection
  # (reparse points, '.', '..', unrooted relatives) is enforced on every join.
  if (-not $root) { return $false }
  if (-not (Test-Path -LiteralPath $root -PathType Container)) { return $false }
  $base = Get-Item -LiteralPath $root -Force
  if ($base -isnot [IO.DirectoryInfo] -or ($base.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'PC root is not a plain folder'
  }
  $rootFull = $base.FullName.TrimEnd('\', '/')
  $sep = [IO.Path]::DirectorySeparatorChar
  if (-not $projectFull.StartsWith($rootFull + $sep, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  $rel = $projectFull.Substring($rootFull.Length + 1).Replace('\', '/')
  $parts = $rel -split '/'
  if ($parts.Count -ne 4 -or $parts[0] -ine 'slots' -or $parts[1] -cnotmatch '\Aslot_gpu_[0-9]+\z' -or
      $parts[2] -ine 'repo' -or $parts[3] -ine 'godot') { return $false }
  $slotDir = Assert-PayloadPath $rootFull "$($parts[0])/$($parts[1])"
  $repo = Assert-PayloadPath $slotDir 'repo'
  $expectedProject = Assert-PayloadPath $repo 'godot'
  if ($projectFull -ine $expectedProject) { return $false }
  if (-not (Test-Path -LiteralPath $expectedProject -PathType Container)) { return $false }
  $projectFile = Assert-PayloadPath $expectedProject 'project.godot'
  if (-not (Test-Path -LiteralPath $projectFile -PathType Leaf)) { return $false }
  $gitDir = Assert-PayloadPath $repo '.git'
  if (-not (Test-Path -LiteralPath $gitDir -PathType Container)) { return $false }
  $slotItem = Get-Item -LiteralPath $slotDir -Force
  if ($slotItem -isnot [IO.DirectoryInfo] -or ($slotItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $ownerFile = Assert-PayloadPath $slotDir 'owner.txt'
  if (-not (Test-Path -LiteralPath $ownerFile -PathType Leaf)) { return $false }
  $owner = [IO.File]::ReadAllText($ownerFile)
  if ($owner -match '(?m)^released ') { return $false }
  if ($owner -cnotmatch '(?m)^token ([0-9a-f]{32})\r?$') { return $false }
  $token = $Matches[1]
  if ($owner -cnotmatch '(?m)^attempt ([^\r\n]+)\r?$') { return $false }
  $attemptPath = $Matches[1]
  if (-not [IO.Path]::IsPathRooted($attemptPath)) { return $false }
  try { $attemptFull = [IO.Path]::GetFullPath($attemptPath).TrimEnd('\', '/') } catch { return $false }
  if (-not $attemptFull.StartsWith($rootFull + $sep, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  $attemptRel = $attemptFull.Substring($rootFull.Length + 1).Replace('\', '/')
  $attemptChecked = $null
  try { $attemptChecked = Assert-PayloadPath $rootFull $attemptRel } catch { return $false }
  if ($attemptChecked -ine $attemptFull) { return $false }
  if (-not (Test-Path -LiteralPath $attemptChecked -PathType Container)) { return $false }
  $attemptItem = Get-Item -LiteralPath $attemptChecked -Force
  if ($attemptItem -isnot [IO.DirectoryInfo] -or ($attemptItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $slotFile = Assert-PayloadPath $attemptChecked 'slot.txt'
  if (-not (Test-Path -LiteralPath $slotFile -PathType Leaf)) { return $false }
  $slotLine = [IO.File]::ReadAllText($slotFile).Trim()
  $slotParts = $slotLine.Split('|')
  if ($slotParts.Count -ne 2 -or $slotParts[0] -ine $slotDir -or $slotParts[1] -cne $token) { return $false }
  $holderFile = Assert-PayloadPath $slotDir "holder_$token.txt"
  if (-not (Test-Path -LiteralPath $holderFile -PathType Leaf)) { return $false }
  if ([IO.File]::ReadAllText($holderFile).Trim() -cnotmatch '\Aheld [0-9]+ [0-9]+\z') { return $false }
  # Active lease probe: a live holder keeps .slot-lease open exclusively. If this process can open it, no
  # holder is alive for this slot and the match is stale. Mirrors Test-SlotHeld in opus_job_head.ps1.
  $leaseFile = Assert-PayloadPath $slotDir '.slot-lease'
  if (-not (Test-Path -LiteralPath $leaseFile -PathType Leaf)) { return $false }
  try {
    $probe = [IO.File]::Open($leaseFile, 'OpenOrCreate', 'ReadWrite', 'None')
    $probe.Dispose()
    return $false
  } catch [IO.IOException] { }
  return $true
}

function Assert-SharedImportScratch($project, $scratch, $root = $null) {
  if (-not $project) { throw 'shared import needs a project path' }
  $projectFull = [IO.Path]::GetFullPath($project).TrimEnd('\', '/')
  if (Test-SharedLookBenchScratch $projectFull $scratch) { return }
  if ($root -and (Test-SharedExportCheckout $projectFull $root)) { return }
  if ($root -and (Test-SharedGpuSlotCheckout $projectFull $root)) { return }
  if ($root) { throw 'shared import needs private look bench scratch, an owned OPUS3055_EXE or playtest_export checkout, or an owned GPU slot checkout' }
  throw 'shared import needs private look bench scratch'
}

function Get-SharedGodotFiles($root, [switch]$All) {
  $dirs = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
  $dirs.Push([IO.DirectoryInfo]::new($root))
  while ($dirs.Count) {
    foreach ($item in $dirs.Pop().EnumerateFileSystemInfos()) {
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "shared Godot input is a link: $($item.FullName)" }
      if ($item -is [IO.DirectoryInfo]) {
        if ($All -or (-not $item.Name.StartsWith('.') -and -not [IO.File]::Exists((Join-Path $item.FullName '.gdignore')))) { $dirs.Push($item) }
      } else { $item }
    }
  }
}

function Get-SharedGodotHash($value) {
  $hasher = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($hasher.ComputeHash([Text.Encoding]::UTF8.GetBytes($value))).Replace('-', '').ToLowerInvariant() }
  finally { $hasher.Dispose() }
}

function Get-SharedBytesHash([byte[]]$bytes) {
  $hasher = [Security.Cryptography.SHA256]::Create()
  try { return [BitConverter]::ToString($hasher.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant() }
  finally { $hasher.Dispose() }
}

function Test-SharedRelativePath($relative) {
  if (-not ($relative -is [string]) -or -not $relative) { return $false }
  if ($relative -match '[\x00-\x1f<>:"\\|?*]') { return $false }
  if ($relative.StartsWith('/') -or $relative.EndsWith('/') -or $relative.Contains('//')) { return $false }
  foreach ($seg in ($relative -split '/')) {
    if (-not $seg -or $seg -eq '.' -or $seg -eq '..') { return $false }
  }
  return $true
}

function Resolve-SharedSafePath($base, $relative) {
  if (-not (Test-SharedRelativePath $relative)) { throw "invalid shared path: $relative" }
  $baseFull = [IO.Path]::GetFullPath($base).TrimEnd('\', '/')
  $resolved = Assert-PayloadPath $baseFull $relative
  $resolvedFull = [IO.Path]::GetFullPath($resolved)
  $sep = [IO.Path]::DirectorySeparatorChar
  if (-not $resolvedFull.StartsWith($baseFull + $sep, [StringComparison]::OrdinalIgnoreCase)) {
    throw "shared path escapes base: $relative"
  }
  return $resolvedFull
}

function Get-SharedFileHashesMap($obj) {
  if ($null -eq $obj) { return $null }
  $map = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  if ($obj -is [Collections.IDictionary]) {
    foreach ($key in $obj.Keys) {
      if (-not ($key -is [string]) -or -not ($obj[$key] -is [string]) -or $obj[$key] -cnotmatch '\A[0-9a-fA-F]{64}\z') { return $null }
      if ($map.ContainsKey($key)) { return $null }
      $map[$key] = $obj[$key].ToLowerInvariant()
    }
    return $map
  }
  if ($obj -is [PSCustomObject]) {
    foreach ($prop in $obj.PSObject.Properties) {
      if ($prop.MemberType -ne 'NoteProperty') { continue }
      if (-not ($prop.Value -is [string]) -or $prop.Value -cnotmatch '\A[0-9a-fA-F]{64}\z') { return $null }
      if ($map.ContainsKey($prop.Name)) { return $null }
      $map[$prop.Name] = $prop.Value.ToLowerInvariant()
    }
    return $map
  }
  return $null
}

function Split-SharedImportLinkLine($line) {
  if (-not ($line -is [string]) -or -not $line) { return $null }
  $parts = $line -split "`t"
  if ($parts.Count -eq 1) {
    $name = $parts[0]
    $sha = $null
  } elseif ($parts.Count -eq 2) {
    $name = $parts[0]
    $sha = $parts[1]
    if ($sha -cnotmatch '\A[0-9a-fA-F]{64}\z') { return $null }
    $sha = $sha.ToLowerInvariant()
  } else {
    return $null
  }
  if ($name -cnotmatch '\A([^/\\:\t<>|?*"\x00-\x1f]+-[0-9a-f]{32})\.[^/\\:\t<>|?*"\x00-\x1f]+\z' -or
      $name.EndsWith('.') -or $name.Contains('..')) { return $null }
  return @{ Name = $name; Stem = $Matches[1]; Sha256 = $sha }
}

function Get-SharedGodotEngineHash($exe) {
  $hash = (Get-FileHash -LiteralPath $exe).Hash
  if ($exe -match '(?i)_console\.exe$') {
    $engine = $exe -replace '(?i)_console\.exe$', '.exe'
    if ([IO.File]::Exists($engine)) { $hash += (Get-FileHash -LiteralPath $engine).Hash }
  }
  return $hash
}

function Get-SharedFleetIdentity($installed) {
  $gen = Assert-PayloadPath $installed 'gen/manifest.json'
  $ships = Assert-PayloadPath $installed 'assets/ships/manifest.json'
  if ([IO.File]::Exists($gen) -and [IO.File]::Exists($ships)) {
    return (Get-SharedGodotHash ((Get-FileHash -LiteralPath $gen).Hash + '/' + (Get-FileHash -LiteralPath $ships).Hash))
  }
}

function Get-SharedImportSourceHash($project, $relative, $source) {
  $extension = [IO.Path]::GetExtension($source)
  if ($extension -in '.png','.jpg','.jpeg','.webp','.svg','.exr','.hdr','.dds','.ktx','.wav','.ogg','.mp3','.ttf','.otf') {
    # SVG may refer to files outside itself. Keep any such import private.
    if ($extension -ieq '.svg' -and [IO.File]::ReadAllText($source) -match '(?i)(?:href\s*=|url\s*\()') { return }
    return (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
  }
  if ($extension -ine '.glb') { return }
  # A GLB is either self-contained or names external images/buffers. Only seed local, proven dependencies.
  $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($source))
  try {
    if ($reader.BaseStream.Length -lt 20 -or $reader.ReadUInt32() -ne 0x46546C67 -or $reader.ReadUInt32() -ne 2) { return }
    $null = $reader.ReadUInt32()
    $size = $reader.ReadUInt32()
    if ($reader.ReadUInt32() -ne 0x4E4F534A -or $size -gt 16MB -or $size -gt $reader.BaseStream.Length - 20) { return }
    $json = ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($reader.ReadBytes([int]$size)))
  } catch { return } finally { $reader.Dispose() }
  $parts = @((Get-FileHash -LiteralPath $source).Hash)
  foreach ($part in (@($json.images) + @($json.buffers))) {
    $uri = [string]$part.uri
    if (-not $uri -or $uri.StartsWith('data:', [StringComparison]::Ordinal)) { continue }
    if ($uri -cnotmatch '\A[A-Za-z0-9_. -]+\z' -or $uri -in '.', '..') { return }
    $parent = [IO.Path]::GetDirectoryName($relative)
    $file = Assert-PayloadPath $project $(if ($parent) { Join-Path $parent $uri } else { $uri })
    if (-not [IO.File]::Exists($file)) { return }
    $parts += (Get-FileHash -LiteralPath $file).Hash
  }
  return ($parts -join '/')
}

function Find-SharedImportSidecars($project) {
  foreach ($sidecar in (Get-SharedGodotFiles $project)) {
    if ($sidecar.Extension -ine '.import') { continue }
    $relative = $sidecar.FullName.Substring($project.Length + 1).Replace('\', '/')
    $text = [IO.File]::ReadAllText($sidecar.FullName)
    if ($text -match '(?m)^valid\s*=\s*false\s*$' -or $text -match '(?m)^import_script/path\s*=\s*"[^\"]') { continue }
    # External materials or animations can change a scene without changing its GLB.
    if ([regex]::Matches($text, 'res://(?!\.godot/imported/)[^"\r\n]+').Value | Where-Object { $_ -cne ('res://' + $relative.Substring(0, $relative.Length - 7)) }) { continue }
    $relative
  }
}

function Open-PayloadReadLock($pool, $waitSeconds = 60) {
  $path = Assert-PayloadPath $pool '.lock'
  if (-not [IO.File]::Exists($path)) { return $null }
  $deadline = [DateTime]::UtcNow.AddSeconds($waitSeconds)
  while ($true) {
    try { return [IO.File]::Open($path, 'Open', 'Read', 'Read') }
    catch [IO.FileNotFoundException] { return $null }
    catch [IO.IOException] {
      $io = $_.Exception
      while ($null -ne $io -and -not ($io -is [IO.IOException])) { $io = $io.InnerException }
      $code = if ($null -ne $io) { $io.HResult -band 0xFFFF } else { 0 }
      if ($code -ne 32 -and $code -ne 33) { throw }
      if ([DateTime]::UtcNow -ge $deadline) {
        throw (New-Object IO.IOException ("timed out after {0} s waiting for read lock on {1}" -f $waitSeconds, $path), $io)
      }
      Start-Sleep -Milliseconds 250
    }
  }
}

function Clear-SharedImportLinks($project) {
  $links = Resolve-SharedSafePath $project '.godot/shared_import_links.txt'
  if (-not [IO.File]::Exists($links)) { return }
  $target = Resolve-SharedSafePath $project '.godot/imported'
  $stems = @{}
  foreach ($raw in [IO.File]::ReadAllLines($links)) {
    if (-not $raw) { continue }
    $entry = Split-SharedImportLinkLine $raw
    if ($null -eq $entry) { throw 'invalid private import link receipt' }
    $stems[$entry.Stem] = $true
    if ([IO.Directory]::Exists($target)) {
      $f = Resolve-SharedSafePath $target $entry.Name
      if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) }
    }
  }
  if ([IO.Directory]::Exists($target)) {
    foreach ($stem in $stems.Keys) {
      $s = Resolve-SharedSafePath $target "$stem.md5"
      if ([IO.File]::Exists($s)) { [IO.File]::Delete($s) }
    }
  }
  [IO.File]::Delete($links)
}

function Test-SharedImportCheckoutWarm($project) {
  try {
    $cache = Resolve-SharedSafePath $project '.godot/global_script_class_cache.cfg'
    $links = Resolve-SharedSafePath $project '.godot/shared_import_links.txt'
    $target = Resolve-SharedSafePath $project '.godot/imported'
  } catch { return $false }
  if (-not [IO.File]::Exists($cache) -or -not [IO.File]::Exists($links) -or -not [IO.Directory]::Exists($target)) {
    return $false
  }
  $lines = @([IO.File]::ReadAllLines($links) | Where-Object { $_ })
  if (-not $lines.Count) { return $false }
  $stems = @{}
  $seen = @{}
  foreach ($raw in $lines) {
    $entry = Split-SharedImportLinkLine $raw
    # Require a recorded SHA-256 digest on every tracked link; legacy unhashed receipts fail warm check and re-verify.
    if ($null -eq $entry -or -not $entry.Sha256) { return $false }
    if ($seen.ContainsKey($entry.Name)) {
      if ($seen[$entry.Name] -cne $entry.Sha256) { return $false }
      continue
    }
    $seen[$entry.Name] = $entry.Sha256
    $stems[$entry.Stem] = $true
    try {
      $filePath = Resolve-SharedSafePath $target $entry.Name
      if (-not [IO.File]::Exists($filePath)) { return $false }
      $actualSha = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash.ToLowerInvariant()
      if ($actualSha -cne $entry.Sha256) { return $false }
    } catch { return $false }
  }
  foreach ($stem in $stems.Keys) {
    try {
      $stampPath = Resolve-SharedSafePath $target "$stem.md5"
      if (-not [IO.File]::Exists($stampPath)) { return $false }
    } catch { return $false }
  }
  return $true
}

function Open-SharedImport($root, $project, $exe, $variant, [switch]$ReadOnlySeed) {
  $pool = Get-SharedImportRoot $root
  if ($ReadOnlySeed) {
    if (-not [IO.Directory]::Exists($pool)) { return $null }
  } else {
    $null = [IO.Directory]::CreateDirectory($pool)
  }
  $engineHash = Get-SharedGodotEngineHash $exe
  $projectHash = (Get-FileHash -LiteralPath (Assert-PayloadPath $project 'project.godot') -ErrorAction Stop).Hash
  if ($engineHash -notmatch '\A[0-9a-f]{64}([0-9a-f]{64})?\z' -or $projectHash -notmatch '\A[0-9a-f]{64}\z') {
    throw 'shared import needs exact engine and project.godot hashes'
  }
  $compat = Get-SharedGodotHash ($engineHash + $projectHash + $variant)
  $gitApp = Get-SharedGodotGitExe
  $pin = & $gitApp -C $project rev-parse HEAD 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'shared import needs an exact Git pin' }
  $lock = if ($ReadOnlySeed) { Open-PayloadReadLock $pool 60 } else { Open-PayloadLock $pool 7200 }
  try {
    $state = @{ Pool = $pool; Project = $project; Pin = $pin; Compat = $compat; Lock = $lock; Linked = 0L; Assets = 0; ReadOnlySeed = [bool]$ReadOnlySeed }
    $state.Engine = $engineHash.Substring(0, 12)
    if ($engineHash.Length -gt 64) { $state.Engine += '+' + $engineHash.Substring(64, 12) }
    $state.ProjectHash = $projectHash.Substring(0, 12)
    $state.Variant = $variant
    $state.Published = 0
    $state.Skips = [ordered]@{ incompatible = 0; invalidDonor = 0; notReady = 0; missingSource = 0;
      privateStamp = 0; missingOptions = 0; unsafeSource = 0; sourceOrDependency = 0; options = 0;
      notGenerated = 0; privateOutput = 0 }
    $target = Assert-PayloadPath $project '.godot/imported'
    $null = [IO.Directory]::CreateDirectory($target)
    $state.Target = $target
    $state.Links = Assert-PayloadPath $project '.godot/shared_import_links.txt'
    # Unlink the last pass's borrowed outputs before checking current inputs. Leave Godot's sidecars private.
    Clear-SharedImportLinks $project
    $state.Snapshots = @(Get-ChildItem -LiteralPath $pool -Directory -Filter 'import-*' | Where-Object {
      if ($_.Name -cnotmatch '\Aimport-[0-9a-f]{40}-[0-9a-f]{64}\z' -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $state.Skips.invalidDonor++; return $false
      }
      if (-not $_.Name.EndsWith("-$compat", [StringComparison]::Ordinal)) { $state.Skips.incompatible++; return $false }
      try {
        if (-not [IO.File]::Exists((Resolve-SharedSafePath $_.FullName 'ready.json'))) { $state.Skips.notReady++; return $false }
      } catch {
        $state.Skips.invalidDonor++; return $false
      }
      return $true
    } | Sort-Object @{ Expression = { $_.Name.StartsWith("import-$pin-") }; Descending = $true }, LastWriteTimeUtc -Descending)
    $state.Snapshot = Assert-PayloadPath $pool "import-$pin-$compat"
    return $state
  } catch { if ($lock) { $lock.Dispose() }; throw }
}

function Format-SharedImportEvidence($state, $phase) {
  $counts = ($state.Skips.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ','
  $variant = ConvertTo-Json -InputObject ([string]$state.Variant) -Compress
  return "shared Godot $phase engine=$($state.Engine) project.godot=$($state.ProjectHash) variant=$variant compat=$($state.Compat) matchingDonors=$($state.Snapshots.Count) skips=[$counts] $($state.Assets) assets, $($state.Linked) linked bytes, published=$($state.Published)"
}

function Import-SharedGodotSeed($state, [switch]$ReadOnlySeed) {
  # Try the exact pin first, then compatible seeds from other pins. Options, dependencies and SHA-256 digests all
  # have to match. Corrupt, legacy-unhashed, or malformed donor snapshots are rejected cleanly so callers can fall
  # back to cold --import without throwing or touching the shared pool.
  $ro = [bool]$ReadOnlySeed -or [bool]$state.ReadOnlySeed
  $candidates = @{}
  foreach ($snapshot in $state.Snapshots) {
    $parsedEntries = [Collections.Generic.List[object]]::new()
    $snapshotValid = $true
    try {
      $readyPath = Resolve-SharedSafePath $snapshot.FullName 'ready.json'
      $manifest = ConvertFrom-Json ([IO.File]::ReadAllText($readyPath))
      $dataDir = Resolve-SharedSafePath $snapshot.FullName 'imported'
      if (-not [IO.Directory]::Exists($dataDir)) { throw 'missing imported dir' }
      if ($null -eq $manifest -or $null -eq $manifest.PSObject.Properties['assets'] -or $manifest.assets -isnot [Array]) {
        throw 'missing or invalid assets array'
      }
      foreach ($entry in @($manifest.assets)) {
        if ($null -eq $entry -or -not ($entry.path -is [string]) -or -not $entry.path.EndsWith('.import', [StringComparison]::Ordinal) -or
            $entry.path.Length -le 7 -or -not (Test-SharedRelativePath $entry.path)) {
          throw 'invalid manifest asset path'
        }
        $res = $entry.path.Substring(0, $entry.path.Length - 7)
        if (-not (Test-SharedRelativePath $res)) { throw 'invalid manifest resource path' }
        if (-not ($entry.source -is [string]) -or -not $entry.source) { throw 'missing source hash' }
        if (-not ($entry.options -is [string]) -or $entry.options -cnotmatch '\A[0-9a-fA-F]{64}\z') { throw 'missing options hash' }
        if (-not ($entry.stamp -is [string]) -or -not $entry.stamp) { throw 'missing stamp' }
        $stampBytes = [Convert]::FromBase64String($entry.stamp)
        if (-not $stampBytes.Length) { throw 'empty stamp' }
        $stampShaProp = $entry.PSObject.Properties['stamp_sha256']
        if ($null -ne $stampShaProp -and $null -ne $stampShaProp.Value) {
          if (-not ($stampShaProp.Value -is [string]) -or $stampShaProp.Value -cnotmatch '\A[0-9a-fA-F]{64}\z' -or
              (Get-SharedBytesHash $stampBytes) -ine $stampShaProp.Value) {
            throw 'stamp digest mismatch'
          }
        }
        $sidecarBytes = $null
        $sidecarProp = $entry.PSObject.Properties['sidecar']
        $hasSidecar = ($null -ne $sidecarProp -and ($sidecarProp.Value -is [string]) -and $sidecarProp.Value.Length -gt 0)
        if ($hasSidecar) {
          $sidecarBytes = [Convert]::FromBase64String($sidecarProp.Value)
          if (-not $sidecarBytes.Length) { throw 'empty sidecar' }
          if ((Get-SharedBytesHash $sidecarBytes) -ine $entry.options) { throw 'sidecar digest mismatch' }
        } elseif ([bool]$entry.generated) {
          throw 'missing generated sidecar'
        }
        if ($null -eq $entry.PSObject.Properties['files'] -or $entry.files -isnot [Array]) { throw 'missing files array' }
        $stem = Get-SlotImportBasename "godot/$res"
        $outputs = @($entry.files | Where-Object { $_ -is [string] })
        if (-not $outputs.Count -or $outputs.Count -ne $entry.files.Count -or
            @($outputs | Select-Object -Unique).Count -ne $outputs.Count -or
            @($outputs | Where-Object {
              $_ -cnotmatch ('\A' + [regex]::Escape($stem) + '\.[^/\\:\t<>|?*"\x00-\x1f]+\z') -or
              $_ -ieq "$stem.md5" -or $_.EndsWith('.') -or $_.Contains('..')
            }).Count) {
          throw 'invalid output file list'
        }
        $fileHashesProp = $entry.PSObject.Properties['file_hashes']
        if ($null -eq $fileHashesProp) { throw 'missing file_hashes' }
        $expectedHashes = Get-SharedFileHashesMap $fileHashesProp.Value
        if ($null -eq $expectedHashes -or $expectedHashes.Count -ne $outputs.Count) { throw 'incomplete file_hashes' }
        foreach ($name in $outputs) {
          if (-not $expectedHashes.ContainsKey($name)) { throw "missing digest for $name" }
        }
        $parsedEntries.Add(@{
          Snapshot = $snapshot.FullName
          DataDir = $dataDir
          Entry = $entry
          Res = $res
          Stem = $stem
          Outputs = $outputs
          ExpectedHashes = $expectedHashes
          StampBytes = $stampBytes
          SidecarBytes = $sidecarBytes
        })
      }
    } catch {
      $snapshotValid = $false
    }
    if (-not $snapshotValid) {
      $state.Skips.invalidDonor++
      continue
    }
    foreach ($parsed in $parsedEntries) {
      $relKey = $parsed.Entry.path
      if (-not $candidates.ContainsKey($relKey)) { $candidates[$relKey] = [Collections.Generic.List[object]]::new() }
      $candidates[$relKey].Add($parsed)
    }
  }

  $tainted = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  $planned = [ordered]@{}
  $checkedProject = @{}
  $pending = [Collections.Generic.Queue[string]]::new()
  foreach ($k in (@($candidates.Keys) | Sort-Object)) { $pending.Enqueue($k) }

  while ($pending.Count -gt 0) {
    $relative = $pending.Dequeue()
    if ($planned.Contains($relative)) { continue }
    $proj = $checkedProject[$relative]
    if ($null -eq $proj) {
      $res = $relative.Substring(0, $relative.Length - 7)
      $stem = Get-SlotImportBasename "godot/$res"
      try {
        $source = Resolve-SharedSafePath $state.Project $res
        $sidecar = Resolve-SharedSafePath $state.Project $relative
        $stamp = Resolve-SharedSafePath $state.Target "$stem.md5"
      } catch {
        $state.Skips.invalidDonor++
        $checkedProject[$relative] = @{ Ok = $false }
        continue
      }
      if (-not [IO.File]::Exists($source)) {
        $state.Skips.missingSource++
        $checkedProject[$relative] = @{ Ok = $false }
        continue
      }
      if ([IO.File]::Exists($stamp)) {
        $state.Skips.privateStamp++
        $checkedProject[$relative] = @{ Ok = $false }
        continue
      }
      $optionHash = if ([IO.File]::Exists($sidecar)) { (Get-FileHash -LiteralPath $sidecar -Algorithm SHA256).Hash }
      if (-not $optionHash) {
        $gitApp = Get-SharedGodotGitExe
        & $gitApp -C $state.Project check-ignore -q -- $relative
        if ($LASTEXITCODE -ne 0) {
          $state.Skips.missingOptions++
          $checkedProject[$relative] = @{ Ok = $false }
          continue
        }
      }
      $sourceHash = $null
      try { $sourceHash = Get-SharedImportSourceHash $state.Project $res $source } catch { $sourceHash = $null }
      if (-not $sourceHash) {
        $state.Skips.unsafeSource++
        $checkedProject[$relative] = @{ Ok = $false }
        continue
      }
      $proj = @{
        Ok = $true
        Source = $source
        Sidecar = $sidecar
        Stamp = $stamp
        OptionHash = $optionHash
        SourceHash = $sourceHash
      }
      $checkedProject[$relative] = $proj
    }
    if (-not $proj.Ok) { continue }

    foreach ($row in $candidates[$relative]) {
      if ($tainted.Contains($row.Snapshot)) { continue }
      $entry = $row.Entry
      if ($entry.source -cne $proj.SourceHash) { $state.Skips.sourceOrDependency++; continue }
      if ($proj.OptionHash -and ($entry.options -ine $proj.OptionHash)) { $state.Skips.options++; continue }
      if (-not $proj.OptionHash -and -not [bool]$entry.generated) { $state.Skips.notGenerated++; continue }
      $hasPrivateOutput = $false
      foreach ($name in $row.Outputs) {
        try {
          if ([IO.File]::Exists((Resolve-SharedSafePath $state.Target $name))) { $hasPrivateOutput = $true; break }
        } catch { $hasPrivateOutput = $true; break }
      }
      if ($hasPrivateOutput) { $state.Skips.privateOutput++; continue }

      $donorInputs = @()
      $donorValid = $true
      try {
        foreach ($name in $row.Outputs) {
          $inputFile = Resolve-SharedSafePath $row.DataDir $name
          if (-not [IO.File]::Exists($inputFile)) { throw "missing donor file $name" }
          $info = [IO.FileInfo]::new($inputFile)
          if ($info.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "donor file is a link: $name" }
          $actualSha = (Get-FileHash -LiteralPath $inputFile -Algorithm SHA256).Hash.ToLowerInvariant()
          $expectedSha = $row.ExpectedHashes[$name]
          if ($actualSha -cne $expectedSha) { throw "donor digest mismatch for $name" }
          $donorInputs += @{
            Name = $name
            Input = $inputFile
            Output = (Resolve-SharedSafePath $state.Target $name)
            Length = $info.Length
            Sha256 = $expectedSha
          }
        }
      } catch {
        $donorValid = $false
      }
      if (-not $donorValid) {
        $null = $tainted.Add($row.Snapshot)
        $state.Skips.invalidDonor++
        $evicted = @($planned.Keys | Where-Object { $planned[$_].Snapshot -ieq $row.Snapshot })
        foreach ($evKey in $evicted) {
          $planned.Remove($evKey)
          $pending.Enqueue($evKey)
        }
        continue
      }
      $planned[$relative] = @{
        Snapshot = $row.Snapshot
        DonorInputs = $donorInputs
        Stamp = $proj.Stamp
        StampBytes = $row.StampBytes
        Sidecar = $proj.Sidecar
        SidecarBytes = $row.SidecarBytes
        OptionHash = $proj.OptionHash
      }
      break
    }
  }

  foreach ($plan in $planned.Values) {
    if ($tainted.Contains($plan.Snapshot)) { continue }
    $created = @()
    $wroteSidecar = $false
    $wroteStamp = $false
    $linkedOk = $true
    $linkedBytes = 0L
    $linksBefore = if ([IO.File]::Exists($state.Links)) { [IO.File]::ReadAllBytes($state.Links) } else { $null }
    try {
      foreach ($item in $plan.DonorInputs) {
        # Record filename and verified SHA-256 first so a stopped or corrupt seed can be unlinked cleanly.
        [IO.File]::AppendAllLines($state.Links, [string[]]@("$($item.Name)`t$($item.Sha256)"))
        $null = New-Item -ItemType HardLink -Path $item.Output -Target $item.Input -ErrorAction Stop
        $created += $item.Output
        $linkedBytes += $item.Length
      }
      if (-not $plan.OptionHash) {
        [IO.File]::WriteAllBytes($plan.Sidecar, $plan.SidecarBytes)
        $wroteSidecar = $true
      }
      [IO.File]::WriteAllBytes($plan.Stamp, $plan.StampBytes)
      $wroteStamp = $true
    } catch {
      $linkedOk = $false
      if ($wroteStamp -and [IO.File]::Exists($plan.Stamp)) { try { [IO.File]::Delete($plan.Stamp) } catch { } }
      if ($wroteSidecar -and [IO.File]::Exists($plan.Sidecar)) { try { [IO.File]::Delete($plan.Sidecar) } catch { } }
      foreach ($outPath in $created) {
        if ([IO.File]::Exists($outPath)) { try { [IO.File]::Delete($outPath) } catch { } }
      }
      if ($null -ne $linksBefore) { [IO.File]::WriteAllBytes($state.Links, $linksBefore) }
      elseif ([IO.File]::Exists($state.Links)) { [IO.File]::Delete($state.Links) }
      $state.Skips.invalidDonor++
    }
    if (-not $linkedOk) { continue }
    $state.Linked += $linkedBytes
    if (-not $ro) { [IO.Directory]::SetLastWriteTimeUtc($plan.Snapshot, [DateTime]::UtcNow) }
    $state.Assets++
  }
}

function Invoke-SharedExportImportSeed($root, $project, $exe, $variant = '--headless --import') {
  try {
    Assert-SharedImportScratch $project $env:TEMP $root
  } catch {
    return @{ Status = 'skipped'; Assets = 0; Linked = 0L; Lines = @("shared Godot seed: skipped ($($_.Exception.Message))") }
  }
  if (-not $exe -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    return @{ Status = 'skipped'; Assets = 0; Linked = 0L; Lines = @('shared Godot seed: skipped (Godot executable not found)') }
  }
  $linksReceipt = $null
  try {
    $linksReceipt = Resolve-SharedSafePath $project '.godot/shared_import_links.txt'
  } catch {
    $linksReceipt = $null
  }
  if ($linksReceipt -and [IO.File]::Exists($linksReceipt)) {
    if (Test-SharedImportCheckoutWarm $project) {
      return @{ Status = 'already_warm'; Assets = 0; Linked = 0L; Lines = @('shared Godot seed: checkout already warm; keeping existing verified links') }
    }
    try {
      Clear-SharedImportLinks $project
    } catch {
      return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Lines = @("shared Godot seed: fallback to cold --import ($($_.Exception.Message))") }
    }
  }
  $state = $null
  try {
    $state = Open-SharedImport $root $project $exe $variant -ReadOnlySeed
    if ($null -eq $state) {
      return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Lines = @('shared Godot seed: fallback to cold --import (shared pool missing)') }
    }
    Import-SharedGodotSeed $state -ReadOnlySeed
    $evidence = Format-SharedImportEvidence $state 'export_seed'
    if ($state.Assets -gt 0) {
      $summary = "shared Godot seed: warm reuse $($state.Pin): $($state.Assets) assets, $($state.Linked) linked bytes (read-only seed)"
      return @{ Status = 'seeded'; Assets = $state.Assets; Linked = $state.Linked; Evidence = $evidence; Lines = @($evidence, $summary) }
    }
    $fallback = "shared Godot seed: fallback to cold --import (0 matching assets; donors=$($state.Snapshots.Count), invalidDonor=$($state.Skips.invalidDonor), incompatible=$($state.Skips.incompatible))"
    return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Evidence = $evidence; Lines = @($evidence, $fallback) }
  } catch {
    try { Clear-SharedImportLinks $project } catch { }
    return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Lines = @("shared Godot seed: fallback to cold --import ($($_.Exception.Message))") }
  } finally {
    if ($state -and $state.Lock) { $state.Lock.Dispose() }
  }
}

function Save-SharedGodotSeed($state) {
  if ([IO.File]::Exists((Assert-PayloadPath $state.Snapshot 'ready.json'))) { return }
  # An interrupted publication is never a donor. A new publication stages beside it and renames only when complete.
  $stage = Assert-PayloadPath $state.Pool ('stage-' + $state.Pin + '-' + [guid]::NewGuid().ToString('N'))
  $out = Assert-PayloadPath $stage 'imported'
  $null = [IO.Directory]::CreateDirectory($out)
  $tracked = @{}
  $gitApp = Get-SharedGodotGitExe
  foreach ($name in (& $gitApp -C $state.Project -c core.quotepath=false ls-files -- '*.import')) { $tracked[$name] = $true }
  if ($LASTEXITCODE -ne 0) { throw 'could not identify tracked import options' }
  $files = @{}
  foreach ($file in [IO.DirectoryInfo]::new($state.Target).EnumerateFiles()) {
    if ($file.Attributes -band [IO.FileAttributes]::ReparsePoint -or $file.Name -cnotmatch '\A(.+-[0-9a-f]{32})\.([^/\\:]+)\z' -or $file.Extension -ieq '.md5') { continue }
    $stem = $Matches[1]
    if (-not $files.ContainsKey($stem)) { $files[$stem] = [Collections.Generic.List[IO.FileInfo]]::new() }
    $files[$stem].Add($file)
  }
  $assets = @(foreach ($relative in (Find-SharedImportSidecars $state.Project)) {
    $res = $relative.Substring(0, $relative.Length - 7)
    $stem = Get-SlotImportBasename "godot/$res"
    if (-not $files.ContainsKey($stem)) { continue }
    $sidecar = Assert-PayloadPath $state.Project $relative
    $source = Assert-PayloadPath $state.Project $res
    $stamp = Assert-PayloadPath $state.Target "$stem.md5"
    if (-not [IO.File]::Exists($source) -or -not [IO.File]::Exists($stamp)) { continue }
    $sourceHash = Get-SharedImportSourceHash $state.Project $res $source
    if (-not $sourceHash -or [IO.File]::ReadAllText($stamp) -notmatch '(?m)^source_md5="([0-9a-f]{32})"\r?$' -or
        $Matches[1] -ine (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash) { continue }
    $fileHashes = [ordered]@{}
    foreach ($file in $files[$stem]) {
      # Only output data has a link. Godot can rewrite the .md5, .import and every editor cache in its own project.
      Set-PayloadReadOnly $file.FullName
      $fileSha = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
      [IO.File]::AppendAllLines($state.Links, [string[]]@("$($file.Name)`t$fileSha"))
      $null = New-Item -ItemType HardLink -Path (Assert-PayloadPath $out $file.Name) -Target $file.FullName -ErrorAction Stop
      $fileHashes[$file.Name] = $fileSha
    }
    $sidecarBytes = [IO.File]::ReadAllBytes($sidecar)
    $stampBytes = [IO.File]::ReadAllBytes($stamp)
    @{ path = $relative; source = $sourceHash; options = (Get-FileHash -LiteralPath $sidecar -Algorithm SHA256).Hash; generated = -not $tracked.ContainsKey($relative);
       sidecar = [Convert]::ToBase64String($sidecarBytes); stamp = [Convert]::ToBase64String($stampBytes);
       stamp_sha256 = (Get-SharedBytesHash $stampBytes);
       files = @($files[$stem].ToArray().Name); file_hashes = $fileHashes }
  })
  if (-not $assets.Count) { return }
  [IO.File]::WriteAllText((Join-Path $stage 'ready.json'), (@{ assets = $assets } | ConvertTo-Json -Depth 6 -Compress))
  [IO.Directory]::Move($stage, $state.Snapshot)
  $state.Published = $assets.Count
}
