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
  # Issue 3398: widen shared imports to one second heavy job type (OPUS3055_EXE cold checkouts) before any third.
  if ($parts.Count -ne 4 -or $parts[0] -ine 'opus3055exe' -or $parts[1] -cnotmatch '\Aout_[A-Za-z0-9_-]+\z' -or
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

function Assert-SharedImportScratch($project, $scratch, $root = $null) {
  if (-not $project) { throw 'shared import needs a project path' }
  $projectFull = [IO.Path]::GetFullPath($project).TrimEnd('\', '/')
  if (Test-SharedLookBenchScratch $projectFull $scratch) { return }
  if ($root -and (Test-SharedExportCheckout $projectFull $root)) { return }
  if ($root) { throw 'shared import needs private look bench scratch or an owned OPUS3055_EXE checkout' }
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

function Open-SharedImport($root, $project, $exe, $variant) {
  $pool = Get-SharedImportRoot $root
  $null = [IO.Directory]::CreateDirectory($pool)
  $engineHash = Get-SharedGodotEngineHash $exe
  $projectHash = (Get-FileHash -LiteralPath (Assert-PayloadPath $project 'project.godot') -ErrorAction Stop).Hash
  if ($engineHash -notmatch '\A[0-9a-f]{64}([0-9a-f]{64})?\z' -or $projectHash -notmatch '\A[0-9a-f]{64}\z') {
    throw 'shared import needs exact engine and project.godot hashes'
  }
  $compat = Get-SharedGodotHash ($engineHash + $projectHash + $variant)
  $gitApp = Get-SharedGodotGitExe
  $pin = & $gitApp -C $project rev-parse HEAD 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'shared import needs an exact Git pin' }
  $lock = Open-PayloadLock $pool 7200
  try {
    $state = @{ Pool = $pool; Project = $project; Pin = $pin; Compat = $compat; Lock = $lock; Linked = 0L; Assets = 0 }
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
    if ([IO.File]::Exists($state.Links)) {
      $stems = @{}
      foreach ($name in [IO.File]::ReadAllLines($state.Links)) {
        if ($name -cnotmatch '\A([^/\\:]+-[0-9a-f]{32})\.[^/\\:]+\z') { throw 'invalid private import link receipt' }
        $stems[$Matches[1]] = $true
        [IO.File]::Delete((Assert-PayloadPath $target $name))
      }
      foreach ($stem in $stems.Keys) { [IO.File]::Delete((Assert-PayloadPath $target "$stem.md5")) }
      [IO.File]::Delete($state.Links)
    }
    $state.Snapshots = @(Get-ChildItem -LiteralPath $pool -Directory -Filter 'import-*' | Where-Object {
      if ($_.Name -cnotmatch '\Aimport-[0-9a-f]{40}-[0-9a-f]{64}\z' -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $state.Skips.invalidDonor++; return $false
      }
      if (-not $_.Name.EndsWith("-$compat", [StringComparison]::Ordinal)) { $state.Skips.incompatible++; return $false }
      if (-not [IO.File]::Exists((Assert-PayloadPath $_.FullName 'ready.json'))) { $state.Skips.notReady++; return $false }
      return $true
    } | Sort-Object @{ Expression = { $_.Name.StartsWith("import-$pin-") }; Descending = $true }, LastWriteTimeUtc -Descending)
    $state.Snapshot = Assert-PayloadPath $pool "import-$pin-$compat"
    return $state
  } catch { $lock.Dispose(); throw }
}

function Format-SharedImportEvidence($state, $phase) {
  $counts = ($state.Skips.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ','
  $variant = ConvertTo-Json -InputObject ([string]$state.Variant) -Compress
  return "shared Godot $phase engine=$($state.Engine) project.godot=$($state.ProjectHash) variant=$variant compat=$($state.Compat) matchingDonors=$($state.Snapshots.Count) skips=[$counts] $($state.Assets) assets, $($state.Linked) linked bytes, published=$($state.Published)"
}

function Import-SharedGodotSeed($state) {
  # Try the exact pin first, then compatible seeds from other pins. Options and every dependency still have to match.
  $candidates = @{}
  foreach ($snapshot in $state.Snapshots) {
    foreach ($entry in (ConvertFrom-Json ([IO.File]::ReadAllText((Assert-PayloadPath $snapshot.FullName 'ready.json')))).assets) {
      if (-not $candidates.ContainsKey($entry.path)) { $candidates[$entry.path] = [Collections.Generic.List[object]]::new() }
      $candidates[$entry.path].Add(@{ Snapshot = $snapshot.FullName; Entry = $entry })
    }
  }
  foreach ($relative in $candidates.Keys) {
    if ($relative -cnotmatch '\A[^/].+\.import\z') { throw 'invalid import seed sidecar' }
    $res = $relative.Substring(0, $relative.Length - 7)
    $source = Assert-PayloadPath $state.Project $res
    if (-not [IO.File]::Exists($source)) { $state.Skips.missingSource++; continue }
    $stem = Get-SlotImportBasename "godot/$res"
    $stamp = Join-Path $state.Target "$stem.md5"
    if ([IO.File]::Exists($stamp)) { $state.Skips.privateStamp++; continue } # Private result, validated by Godot.
    $sidecar = Assert-PayloadPath $state.Project $relative
    $optionHash = if ([IO.File]::Exists($sidecar)) { (Get-FileHash -LiteralPath $sidecar).Hash }
    if (-not $optionHash) {
      $gitApp = Get-SharedGodotGitExe
      & $gitApp -C $state.Project check-ignore -q -- $relative
      if ($LASTEXITCODE -ne 0) { $state.Skips.missingOptions++; continue }
    }
    $sourceHash = Get-SharedImportSourceHash $state.Project $res $source
    if (-not $sourceHash) { $state.Skips.unsafeSource++; continue }
    foreach ($row in $candidates[$relative]) {
      $entry = $row.Entry
      if ($entry.source -cne $sourceHash) { $state.Skips.sourceOrDependency++; continue }
      if ($optionHash -and $entry.options -cne $optionHash) { $state.Skips.options++; continue }
      if (-not $optionHash -and -not $entry.generated) { $state.Skips.notGenerated++; continue }
      $outputs = @($entry.files)
      if (-not $outputs.Count -or @($outputs | Where-Object { $_ -cnotmatch ('\A' + [regex]::Escape($stem) + '\.[^/\\:]+\z') -or $_ -eq "$stem.md5" }).Count) { throw 'invalid import seed output list' }
      if (@($outputs | Where-Object { [IO.File]::Exists((Assert-PayloadPath $state.Target $_)) }).Count) { $state.Skips.privateOutput++; continue }
      $data = Assert-PayloadPath $row.Snapshot 'imported'
      foreach ($name in $outputs) {
        $inputFile = Assert-PayloadPath $data $name
        $outputFile = Assert-PayloadPath $state.Target $name
        # Record first so a stopped seed can be unlinked without touching other files on retry.
        [IO.File]::AppendAllLines($state.Links, [string[]]@($name))
        $null = New-Item -ItemType HardLink -Path $outputFile -Target $inputFile -ErrorAction Stop
        $state.Linked += ([IO.FileInfo]::new($inputFile)).Length
      }
      if (-not $optionHash) { [IO.File]::WriteAllBytes($sidecar, [Convert]::FromBase64String($entry.sidecar)) }
      [IO.File]::WriteAllBytes($stamp, [Convert]::FromBase64String($entry.stamp))
      [IO.Directory]::SetLastWriteTimeUtc($row.Snapshot, [DateTime]::UtcNow)
      $state.Assets++
      break
    }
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
    foreach ($file in $files[$stem]) {
      # Only output data has a link. Godot can rewrite the .md5, .import and every editor cache in its own project.
      [IO.File]::AppendAllLines($state.Links, [string[]]@($file.Name))
      Set-PayloadReadOnly $file.FullName
      $null = New-Item -ItemType HardLink -Path (Assert-PayloadPath $out $file.Name) -Target $file.FullName -ErrorAction Stop
    }
    @{ path = $relative; source = $sourceHash; options = (Get-FileHash -LiteralPath $sidecar).Hash; generated = -not $tracked.ContainsKey($relative);
       sidecar = [Convert]::ToBase64String([IO.File]::ReadAllBytes($sidecar)); stamp = [Convert]::ToBase64String([IO.File]::ReadAllBytes($stamp));
       files = @($files[$stem].ToArray().Name) }
  })
  if (-not $assets.Count) { return }
  [IO.File]::WriteAllText((Join-Path $stage 'ready.json'), (@{ assets = $assets } | ConvertTo-Json -Depth 4 -Compress))
  [IO.Directory]::Move($stage, $state.Snapshot)
  $state.Published = $assets.Count
}
