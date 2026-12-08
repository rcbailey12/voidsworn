# Issue 3255. A completed import is a seed, never a shared writable .godot directory.
. (Join-Path $PSScriptRoot 'jobs/slot_payloads.ps1')

function Get-SharedImportRoot($root) {
  $base = Get-Item -LiteralPath $root -Force
  if ($base -isnot [IO.DirectoryInfo] -or ($base.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'PC root is not a plain folder' }
  return (Assert-PayloadPath $base.FullName 'slots/shared_godot')
}

function Assert-SharedImportScratch($project, $scratch) {
  $scratch = [IO.Path]::GetFullPath($scratch).TrimEnd('\','/')
  $parent = Split-Path -Parent $scratch
  $leaf = Split-Path -Leaf $scratch
  if ($leaf -cnotmatch '\Avoidsworn-run-([0-9a-f]{32})\z') { throw 'shared import needs private look bench scratch' }
  $token = $Matches[1]
  $owned = Assert-PayloadPath $parent "$leaf/.voidsworn-run-owner"
  if ([IO.File]::ReadAllText($owned) -cne $token -or $project -ine (Join-Path $scratch 'repo\godot')) {
    throw 'shared import is outside the owned look bench checkout'
  }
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
  $compat = Get-SharedGodotHash ((Get-SharedGodotEngineHash $exe) + (Get-FileHash -LiteralPath (Assert-PayloadPath $project 'project.godot')).Hash + $variant)
  $pin = & git -C $project rev-parse HEAD 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'shared import needs an exact Git pin' }
  $lock = Open-PayloadLock $pool 7200
  try {
    $state = @{ Pool = $pool; Project = $project; Pin = $pin; Compat = $compat; Lock = $lock; Linked = 0L; Assets = 0 }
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
    $state.Snapshots = @(Get-ChildItem -LiteralPath $pool -Directory -Filter "import-*-$compat" | Where-Object {
      $_.Name -cmatch '\Aimport-[0-9a-f]{40}-[0-9a-f]{64}\z' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
        [IO.File]::Exists((Assert-PayloadPath $_.FullName 'ready.json'))
    } | Sort-Object @{ Expression = { $_.Name.StartsWith("import-$pin-") }; Descending = $true }, LastWriteTimeUtc -Descending)
    $state.Snapshot = Assert-PayloadPath $pool "import-$pin-$compat"
    return $state
  } catch { $lock.Dispose(); throw }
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
    if (-not [IO.File]::Exists($source)) { continue }
    $stem = Get-SlotImportBasename "godot/$res"
    $stamp = Join-Path $state.Target "$stem.md5"
    if ([IO.File]::Exists($stamp)) { continue } # Godot owns an existing private result and validates it normally.
    $sidecar = Assert-PayloadPath $state.Project $relative
    $optionHash = if ([IO.File]::Exists($sidecar)) { (Get-FileHash -LiteralPath $sidecar).Hash }
    if (-not $optionHash) {
      & git -C $state.Project check-ignore -q -- $relative
      if ($LASTEXITCODE -ne 0) { continue }
    }
    $sourceHash = Get-SharedImportSourceHash $state.Project $res $source
    if (-not $sourceHash) { continue }
    foreach ($row in $candidates[$relative]) {
      $entry = $row.Entry
      if ($entry.source -cne $sourceHash -or ($optionHash -and $entry.options -cne $optionHash) -or (-not $optionHash -and -not $entry.generated)) { continue }
      $outputs = @($entry.files)
      if (-not $outputs.Count -or @($outputs | Where-Object { $_ -cnotmatch ('\A' + [regex]::Escape($stem) + '\.[^/\\:]+\z') -or $_ -eq "$stem.md5" }).Count) { throw 'invalid import seed output list' }
      if (@($outputs | Where-Object { [IO.File]::Exists((Assert-PayloadPath $state.Target $_)) }).Count) { continue }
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
  foreach ($name in (& git -C $state.Project -c core.quotepath=false ls-files -- '*.import')) { $tracked[$name] = $true }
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
}
