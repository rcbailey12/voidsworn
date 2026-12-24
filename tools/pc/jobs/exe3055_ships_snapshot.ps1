# Issue 3055 run 5-7 (Artoo PR 3386 comment 7553003440; Opus PR 3506 blocker 2): snapshot built ship assets once per
# proof so candidate and control sides consume identical bytes even if a ship publish lands mid-proof, and verify every
# copied ship asset (scenes, textures, sidecars, glbs, manifests) matches on both sides.
# Actions:
#   snapshot  copies untracked gen/ and assets/ships/ from -Source to -Destination, verifies manifest stamps against
#             copied glbs, and writes sorted SHA256 hashes + an overall snapshot_sha256 header to -HashFile.
#   hash      hashes an existing frozen snapshot folder (-Destination) into -HashFile (for shared external snapshots).
#   check     re-hashes -Destination and fails if any file was added, removed or altered compared to -HashFile.
#   verify    verifies -SideA and -SideB shiprecord files match -HashFile and agree on EVERY snapshot key (presence and
#             bytes for scenes, textures, sidecars, manifests and glbs). When -Destination is given, re-hashes it first.
#   detail    fails unless every tracked assets/ships/detail/*.png of this checkout (or -RepoDetail) sits byte for byte in
#             the export project -Destination (its godot folder). Snapshots leave these maps out, so nothing else sees an old
#             grain map drawn at today's tile size, which reads as coarse blotches on the plating (issue 4440).
#   cleanup   removes only a snapshot folder under the OS temp folder carrying our .exe3055-snapshot-marker file.
param(
  [Parameter(Mandatory)][ValidateSet('snapshot', 'hash', 'check', 'verify', 'detail', 'cleanup')][string]$Action,
  [string]$Source = '',
  [string]$Destination = '',
  [string]$HashFile = '',
  [string]$SideA = '',
  [string]$SideB = '',
  [string]$RepoDetail = ''
)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { }
$sep = [IO.Path]::DirectorySeparatorChar
$markerName = '.exe3055-snapshot-marker'

function Get-Sha256Hex([string]$path) {
  return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLowerInvariant()
}

function Get-StringSha256Hex([string]$text) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $hash = $sha.ComputeHash($bytes)
    return ([BitConverter]::ToString($hash).Replace('-', '')).ToLowerInvariant()
  } finally {
    $sha.Dispose()
  }
}

function Test-ExcludedShipRel([string]$rel) {
  if (-not $rel.StartsWith('assets/ships/', [StringComparison]::OrdinalIgnoreCase)) {
    return $false
  }
  $lower = $rel.ToLowerInvariant()
  if ($lower -eq 'assets/ships/manifest.json' -or $lower -eq 'assets/ships/readme.md' -or $lower -eq 'assets/ships/a4_props.gd') {
    return $true
  }
  if ($lower.EndsWith('.uid')) {
    return $true
  }
  if ($lower.StartsWith('assets/ships/test/') -or $lower.StartsWith('assets/ships/previews/') -or $lower.StartsWith('assets/ships/detail/')) {
    return $true
  }
  return $false
}

function Copy-SnapshotTreeCrossPlatform([string]$srcDir, [string]$dstDir, [switch]$FilterShips) {
  $srcFull = [IO.Path]::GetFullPath($srcDir).TrimEnd('\', '/')
  $dstFull = [IO.Path]::GetFullPath($dstDir).TrimEnd('\', '/')
  if (-not (Test-Path -LiteralPath $dstFull -PathType Container)) {
    New-Item -ItemType Directory -Path $dstFull -Force | Out-Null
  }
  $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
  $pending.Push((Get-Item -LiteralPath $srcFull -Force))
  while ($pending.Count) {
    foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
      if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      $subRel = $e.FullName.Substring($srcFull.Length + 1).Replace('\', '/')
      if ($e -is [IO.DirectoryInfo]) {
        if ($FilterShips) {
          $firstSeg = $subRel.Split('/')[0].ToLowerInvariant()
          if ($firstSeg -eq 'test' -or $firstSeg -eq 'previews' -or $firstSeg -eq 'detail') { continue }
        }
        $pending.Push($e)
        continue
      }
      if ($FilterShips -and (Test-ExcludedShipRel ('assets/ships/' + $subRel))) { continue }
      $target = Join-Path $dstFull ($subRel.Replace('/', $sep))
      $targetDir = Split-Path -Parent $target
      if ($targetDir -and -not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
      }
      [IO.File]::Copy($e.FullName, $target, $true)
      [IO.File]::SetLastWriteTimeUtc($target, $e.LastWriteTimeUtc)
    }
  }
}

function Assert-SnapshotConsistent([string]$root) {
  $manPath = Join-Path (Join-Path $root 'gen') 'manifest.json'
  if (-not (Test-Path -LiteralPath $manPath -PathType Leaf)) {
    throw "snapshot missing gen/manifest.json: $manPath"
  }
  $man = [IO.File]::ReadAllText($manPath) | ConvertFrom-Json
  if (-not $man.ships) {
    throw "snapshot manifest lists no ships: $manPath"
  }
  $shipsDir = Join-Path (Join-Path $root 'assets') 'ships'
  $bad = @()
  $matched = 0
  foreach ($prop in $man.ships.PSObject.Properties) {
    $code = $prop.Name
    $e = $prop.Value
    $dir = Join-Path $shipsDir $code
    $res = [string]$e.res
    $resFile = ''
    if ($res.StartsWith('res://')) {
      $resFile = Join-Path $root $res.Substring(6).Replace('/', $sep)
    }
    $hasRes = $resFile -and (Test-Path -LiteralPath $resFile -PathType Leaf)
    $mainGlb = Join-Path $dir "$code.glb"
    if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Test-Path -LiteralPath $mainGlb -PathType Leaf)) {
      $bad += "$code ship folder copied without $code.glb"
      continue
    }
    if (-not (Test-Path -LiteralPath $mainGlb -PathType Leaf)) {
      continue
    }
    $stamp = ''
    foreach ($suf in '', '_damage', '_wreck') {
      $f = Join-Path $dir "$code$suf.glb"
      if ((Test-Path -LiteralPath $f -PathType Leaf)) {
        $i = Get-Item -LiteralPath $f
        $stamp += '{0}:{1};' -f ([DateTimeOffset]$i.LastWriteTimeUtc).ToUnixTimeSeconds(), $i.Length
      }
    }
    $srcText = [string]$e.src
    $srcOk = ($srcText -eq $stamp)
    if (-not $srcOk -and $srcText.StartsWith('{')) {
      $why = ''
      try { $sj = $srcText | ConvertFrom-Json } catch { $sj = $null; $why = 'unreadable stamp' }
      if ($sj) {
        $names = @($sj.PSObject.Properties | ForEach-Object { $_.Name })
        foreach ($suf in '', '_damage', '_wreck') {
          $gn = "$code$suf.glb"
          if ((Test-Path -LiteralPath (Join-Path $dir $gn) -PathType Leaf) -and ($names -notcontains $gn)) {
            $why = "$gn not in stamp"
          }
        }
        foreach ($sp in $sj.PSObject.Properties) {
          if ($why) { break }
          $sf = Join-Path $dir ($sp.Name.Replace('/', $sep))
          $want = @($sp.Value)
          $there = (Test-Path -LiteralPath $sf -PathType Leaf)
          if ($want.Count -eq 0) {
            if ($there) { $why = "$($sp.Name) exists but was missing when cached" }
            continue
          }
          if (-not $there) { $why = "$($sp.Name) missing"; continue }
          $fi = Get-Item -LiteralPath $sf
          if ($fi.Length -ne [long]$want[1]) { $why = "$($sp.Name) size differs"; continue }
          if ($want.Count -ge 3) {
            if ((Get-FileHash -LiteralPath $sf -Algorithm SHA256).Hash -ne [string]$want[2]) {
              $why = "$($sp.Name) hash differs"
            }
          } elseif (([DateTimeOffset]$fi.LastWriteTimeUtc).ToUnixTimeSeconds() -ne [long]$want[0]) {
            $why = "$($sp.Name) time differs"
          }
        }
      }
      if (-not $why) { $srcOk = $true }
    }
    if (-not $hasRes) {
      $bad += "$code cached scene missing: $res"
    } elseif (-not $srcOk) {
      $bad += "$code glb does not match gen/manifest.json (publish during snapshot copy?)"
    } else {
      $matched++
    }
  }
  if ($bad.Count -gt 0) {
    $bad | ForEach-Object { Write-Output "snapshot mismatch: $_" }
    throw "$($bad.Count) ship mismatch(es) in snapshot $root"
  }
  if ($matched -eq 0) {
    throw "no ship in $manPath has a copied glb matching its cache"
  }
  return $matched
}

function Get-SnapshotHashes([string]$root) {
  $fullRoot = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
  $entries = New-Object 'Collections.Generic.List[string]'
  $map = @{}
  [long]$totalBytes = 0
  foreach ($sub in 'gen', 'assets\ships') {
    $dir = Join-Path $fullRoot ($sub.Replace('\', $sep))
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
    $pending = New-Object 'Collections.Generic.Stack[IO.DirectoryInfo]'
    $pending.Push((Get-Item -LiteralPath $dir -Force))
    while ($pending.Count) {
      foreach ($e in @($pending.Pop().EnumerateFileSystemInfos())) {
        if ($e.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($e -is [IO.DirectoryInfo]) { $pending.Push($e); continue }
        $rel = $e.FullName.Substring($fullRoot.Length + 1).Replace('\', '/')
        if (Test-ExcludedShipRel $rel) { continue }
        $h = Get-Sha256Hex $e.FullName
        $totalBytes += $e.Length
        $map[$rel] = "$h $($e.Length)"
        $entries.Add(('{0} {1} {2}' -f $h, $e.Length, $rel))
      }
    }
  }
  $sorted = @($entries | Sort-Object)
  $combined = Get-StringSha256Hex ($sorted -join "`n")
  return @{
    Sha = $combined
    Files = $sorted.Count
    Bytes = $totalBytes
    Sorted = $sorted
    Map = $map
  }
}

function Write-SnapshotHashes([string]$root, [string]$hashFile, [string]$sourceLabel) {
  $info = Get-SnapshotHashes $root
  $outDir = Split-Path -Parent $hashFile
  if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
  }
  $header = @(
    "# snapshot_sha256=$($info.Sha)",
    "# source=$sourceLabel",
    "# files=$($info.Files)",
    "# bytes=$($info.Bytes)"
  )
  [IO.File]::WriteAllLines($hashFile, [string[]]($header + $info.Sorted))
  return $info
}

function Read-HashMap([string]$path, [switch]$StripGodotPrefix) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    throw "missing hash file: $path"
  }
  $map = @{}
  $meta = @{}
  foreach ($line in [IO.File]::ReadAllLines($path)) {
    if ($line -match '\A#\s*([A-Za-z0-9_]+)=(.*)\z') {
      $meta[$Matches[1]] = $Matches[2].Trim()
      continue
    }
    if ($line -match '\A([0-9a-f]{64}) (\d+) (.+)\z') {
      $rel = $Matches[3].Replace('\', '/')
      if ($StripGodotPrefix -and $rel.StartsWith('godot/')) {
        $rel = $rel.Substring(6)
      }
      $map[$rel] = "$($Matches[1]) $($Matches[2])"
    }
  }
  return @{ Map = $map; Meta = $meta }
}

function Assert-SnapshotUnchanged([string]$dest, [hashtable]$snap) {
  $null = Assert-SnapshotConsistent $dest
  $cur = Get-SnapshotHashes $dest
  $diffs = @()
  $wantSha = [string]$snap.Meta['snapshot_sha256']
  if ($wantSha -and $cur.Sha -ne $wantSha) {
    $diffs += "snapshot_sha256 changed (before=$wantSha after=$($cur.Sha))"
  }
  foreach ($k in @($snap.Map.Keys | Sort-Object)) {
    if (-not $cur.Map.ContainsKey($k)) {
      $diffs += "snapshot file removed during run: $k"
    } elseif ($cur.Map[$k] -ne $snap.Map[$k]) {
      $diffs += "snapshot file changed during run: $k (before=$($snap.Map[$k]) after=$($cur.Map[$k]))"
    }
  }
  foreach ($k in @($cur.Map.Keys | Sort-Object)) {
    if (-not $snap.Map.ContainsKey($k)) {
      $diffs += "snapshot file added during run: $k"
    }
  }
  if ($diffs.Count -gt 0) {
    $diffs | Select-Object -First 10 | ForEach-Object { Write-Output "snapshot drift: $_" }
    throw "$($diffs.Count) change(s) detected in snapshot folder $dest during run"
  }
  return $cur
}

function Assert-DetailInSync([string]$repoDir, [string]$project) {
  $want = [IO.Path]::GetFullPath($repoDir).TrimEnd('\', '/')
  $have = [IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path $project 'assets') 'ships') 'detail')).TrimEnd('\', '/')
  if ($want -ieq $have) { throw "detail check needs two folders, both are $want" }
  if (-not (Test-Path -LiteralPath $want -PathType Container)) { throw "missing repo detail folder: $want" }
  $maps = @(Get-ChildItem -LiteralPath $want -Filter '*.png' -File -Recurse | Sort-Object FullName)
  if ($maps.Count -eq 0) { throw "repo detail folder holds no png: $want" }
  $bad = @()
  foreach ($map in $maps) {
    $rel = $map.FullName.Substring($want.Length + 1).Replace('\', '/')
    $copy = Join-Path $have $rel.Replace('/', $sep)
    if (-not (Test-Path -LiteralPath $copy -PathType Leaf)) {
      $bad += "assets/ships/detail/$rel missing"
      continue
    }
    $repoSha = Get-Sha256Hex $map.FullName
    $copySha = Get-Sha256Hex $copy
    if ($repoSha -ne $copySha) { $bad += "assets/ships/detail/$rel stale (repo=$repoSha export=$copySha)" }
  }
  if ($bad.Count -gt 0) {
    $bad | ForEach-Object { Write-Host "detail mismatch: $_" }
    throw "$($bad.Count) ship detail map(s) in $have differ from $want"
  }
  return $maps.Count
}

switch ($Action) {
  'snapshot' {
    if (-not $Source -or -not $Destination -or -not $HashFile) {
      throw 'snapshot requires -Source, -Destination and -HashFile'
    }
    $srcGen = Join-Path $Source 'gen'
    $srcMan = Join-Path $srcGen 'manifest.json'
    if (-not (Test-Path -LiteralPath $srcMan -PathType Leaf)) {
      throw "source missing gen/manifest.json: $Source"
    }
    $destFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
    if ((Test-Path -LiteralPath $destFull)) {
      $existing = @(Get-ChildItem -LiteralPath $destFull -Force -ErrorAction SilentlyContinue)
      if ($existing.Count -gt 0) {
        throw "snapshot destination already exists and is not empty: $destFull"
      }
    } else {
      New-Item -ItemType Directory -Path $destFull -Force | Out-Null
    }
    [IO.File]::WriteAllText((Join-Path $destFull $markerName), "source=$Source`ncreated=$([DateTime]::UtcNow.ToString('o'))`n")
    $dstGen = Join-Path $destFull 'gen'
    $srcShips = Join-Path (Join-Path $Source 'assets') 'ships'
    $dstShips = Join-Path (Join-Path $destFull 'assets') 'ships'
    if ($sep -eq '\') {
      & robocopy $srcGen $dstGen /E /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
      if ($LASTEXITCODE -ge 8) {
        throw "robocopy gen failed with exit code $LASTEXITCODE"
      }
      if ((Test-Path -LiteralPath $srcShips -PathType Container)) {
        & robocopy $srcShips $dstShips /E /XF manifest.json README.md a4_props.gd *.uid /XD test previews detail /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) {
          throw "robocopy assets/ships failed with exit code $LASTEXITCODE"
        }
      }
    } else {
      Copy-SnapshotTreeCrossPlatform $srcGen $dstGen
      if ((Test-Path -LiteralPath $srcShips -PathType Container)) {
        Copy-SnapshotTreeCrossPlatform $srcShips $dstShips -FilterShips
      }
    }
    $matched = Assert-SnapshotConsistent $destFull
    $info = Write-SnapshotHashes $destFull $HashFile $Source
    $mb = [Math]::Round($info.Bytes / 1MB, 1)
    Write-Output ("ships snapshot ready: {0} hull(s) verified, {1} file(s), {2} MB, snapshot_sha256={3}, manifest={4}" -f $matched, $info.Files, $mb, $info.Sha, $HashFile)
  }
  'hash' {
    if (-not $Destination -or -not $HashFile) {
      throw 'hash requires -Destination and -HashFile'
    }
    $matched = Assert-SnapshotConsistent $Destination
    $info = Write-SnapshotHashes $Destination $HashFile $Destination
    $mb = [Math]::Round($info.Bytes / 1MB, 1)
    Write-Output ("ships snapshot hashed: {0} hull(s) verified, {1} file(s), {2} MB, snapshot_sha256={3}, manifest={4}" -f $matched, $info.Files, $mb, $info.Sha, $HashFile)
  }
  'check' {
    if (-not $Destination -or -not $HashFile) {
      throw 'check requires -Destination and -HashFile'
    }
    $snap = Read-HashMap $HashFile
    if ($snap.Map.Count -eq 0) {
      throw "snapshot hash file lists 0 ship files: $HashFile"
    }
    $cur = Assert-SnapshotUnchanged $Destination $snap
    Write-Output ("ships snapshot unchanged: snapshot_sha256={0} ({1} file(s))" -f $cur.Sha, $cur.Files)
  }
  'verify' {
    if (-not $HashFile -or -not $SideA -or -not $SideB) {
      throw 'verify requires -HashFile, -SideA and -SideB'
    }
    $snap = Read-HashMap $HashFile
    if ($snap.Map.Count -eq 0) {
      throw "snapshot hash file lists 0 ship files: $HashFile"
    }
    if ($Destination) {
      $null = Assert-SnapshotUnchanged $Destination $snap
    }
    $a = Read-HashMap $SideA -StripGodotPrefix
    $b = Read-HashMap $SideB -StripGodotPrefix
    $bad = @()
    foreach ($pair in @(@('side A', $a.Map), @('side B', $b.Map))) {
      $label = $pair[0]; $m = $pair[1]
      if ($m.Count -eq 0) { $bad += "$label recorded 0 copied ship files" }
      foreach ($k in $m.Keys) {
        if (-not $snap.Map.ContainsKey($k)) {
          $bad += "$label has $k which is not in the snapshot"
        } elseif ($snap.Map[$k] -ne $m[$k]) {
          $bad += "$label hash mismatch on $k (side=$($m[$k]) snapshot=$($snap.Map[$k]))"
        }
      }
    }
    $sharedFiles = 0
    $sharedGlbs = 0
    foreach ($k in @($snap.Map.Keys | Sort-Object)) {
      $inA = $a.Map.ContainsKey($k)
      $inB = $b.Map.ContainsKey($k)
      if (-not $inA -or -not $inB) {
        $bad += "snapshot key missing from side(s) on $k (sideA=$inA sideB=$inB)"
      } elseif ($a.Map[$k] -ne $b.Map[$k] -or $a.Map[$k] -ne $snap.Map[$k]) {
        $bad += "bytes differ on $k (sideA=$($a.Map[$k]) sideB=$($b.Map[$k]) snapshot=$($snap.Map[$k]))"
      } else {
        $sharedFiles++
        if ($k.EndsWith('.glb', [StringComparison]::OrdinalIgnoreCase)) {
          $sharedGlbs++
        }
      }
    }
    if ($bad.Count -gt 0) {
      $bad | Select-Object -First 10 | ForEach-Object { Write-Output "verify mismatch: $_" }
      throw "$($bad.Count) mismatch(es) between candidate and control ship inputs"
    }
    Write-Output ("ships snapshot verified: both sides matched snapshot_sha256={0} ({1} sideA files, {2} sideB files, {3} shared files, {4} shared glb files)" -f $snap.Meta['snapshot_sha256'], $a.Map.Count, $b.Map.Count, $sharedFiles, $sharedGlbs)
  }
  'detail' {
    if (-not $Destination) { throw 'detail requires -Destination (the export project godot folder)' }
    if (-not $RepoDetail) { $RepoDetail = Join-Path $PSScriptRoot '../../../godot/assets/ships/detail' }
    $count = Assert-DetailInSync $RepoDetail $Destination
    Write-Output "ship detail maps in sync: $count png file(s) match $RepoDetail"
  }
  'cleanup' {
    if (-not $Destination) { throw 'cleanup requires -Destination' }
    $destFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
    $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\', '/')
    if (-not $destFull.StartsWith($tempRoot + $sep, [StringComparison]::OrdinalIgnoreCase)) {
      throw "refusing cleanup outside TEMP: $destFull"
    }
    if (-not (Test-Path -LiteralPath $destFull -PathType Container)) {
      Write-Output "ships snapshot already absent: $destFull"
      exit 0
    }
    $item = Get-Item -LiteralPath $destFull -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      throw "refusing cleanup of link: $destFull"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $destFull $markerName) -PathType Leaf)) {
      throw "refusing cleanup without marker ${markerName}: $destFull"
    }
    Remove-Item -LiteralPath $destFull -Recurse -Force
    Write-Output "ships snapshot removed: $destFull"
  }
}
