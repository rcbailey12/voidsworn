# Issue 3055 run 5 (Artoo PR 3386 comment 7553003440): snapshot built ship assets once per proof so candidate and
# control sides consume identical bytes even if a ship publish lands mid-proof, and log the shared SHA256 manifest.
# Actions:
#   snapshot  copies gen/ and assets/ships/ from -Source to -Destination, verifies manifest stamps against copied glbs,
#             and writes sorted SHA256 hashes + an overall snapshot_sha256 header to -HashFile.
#   hash      hashes an existing frozen snapshot folder (-Destination) into -HashFile (for shared external snapshots).
#   verify    verifies -SideA and -SideB shiprecord files match -HashFile and agree on every copied ship glb/asset.
#   cleanup   removes only a snapshot folder under the OS temp folder carrying our .exe3055-snapshot-marker file.
param(
  [Parameter(Mandatory)][ValidateSet('snapshot', 'hash', 'verify', 'cleanup')][string]$Action,
  [string]$Source = '',
  [string]$Destination = '',
  [string]$HashFile = '',
  [string]$SideA = '',
  [string]$SideB = ''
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
      if (Test-Path -LiteralPath $f -PathType Leaf) {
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
          $there = Test-Path -LiteralPath $sf -PathType Leaf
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

function Write-SnapshotHashes([string]$root, [string]$hashFile, [string]$sourceLabel) {
  $fullRoot = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
  $entries = New-Object 'Collections.Generic.List[string]'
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
        $h = Get-Sha256Hex $e.FullName
        $totalBytes += $e.Length
        $entries.Add(('{0} {1} {2}' -f $h, $e.Length, $rel))
      }
    }
  }
  $sorted = @($entries | Sort-Object)
  $combined = Get-StringSha256Hex ($sorted -join "`n")
  $outDir = Split-Path -Parent $hashFile
  if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
  }
  $header = @(
    "# snapshot_sha256=$combined",
    "# source=$sourceLabel",
    "# files=$($sorted.Count)",
    "# bytes=$totalBytes"
  )
  [IO.File]::WriteAllLines($hashFile, [string[]]($header + $sorted))
  return @{
    Sha = $combined
    Files = $sorted.Count
    Bytes = $totalBytes
  }
}

function Read-HashMap([string]$path, [switch]$StripGodotPrefix) {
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

switch ($Action) {
  'snapshot' {
    if (-not $Source -or -not $Destination -or -not $HashFile) {
      throw 'snapshot requires -Source, -Destination and -HashFile'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $Source 'gen\manifest.json') -PathType Leaf)) {
      throw "source missing gen/manifest.json: $Source"
    }
    $destFull = [IO.Path]::GetFullPath($Destination).TrimEnd('\', '/')
    if (Test-Path -LiteralPath $destFull) {
      $existing = @(Get-ChildItem -LiteralPath $destFull -Force -ErrorAction SilentlyContinue)
      if ($existing.Count -gt 0) {
        throw "snapshot destination already exists and is not empty: $destFull"
      }
    } else {
      New-Item -ItemType Directory -Path $destFull -Force | Out-Null
    }
    [IO.File]::WriteAllText((Join-Path $destFull $markerName), "source=$Source`ncreated=$([DateTime]::UtcNow.ToString('o'))`n")
    & robocopy (Join-Path $Source 'gen') (Join-Path $destFull 'gen') /E /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
    if ($LASTEXITCODE -ge 8) {
      throw "robocopy gen failed with exit code $LASTEXITCODE"
    }
    $srcShips = Join-Path $Source 'assets\ships'
    if (Test-Path -LiteralPath $srcShips -PathType Container) {
      & robocopy $srcShips (Join-Path $destFull 'assets\ships') /E /XF manifest.json README.md a4_props.gd *.uid /XD test previews /NFL /NDL /NJH /NJS /R:1 /W:1 | Out-Null
      if ($LASTEXITCODE -ge 8) {
        throw "robocopy assets/ships failed with exit code $LASTEXITCODE"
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
  'verify' {
    if (-not $HashFile -or -not $SideA -or -not $SideB) {
      throw 'verify requires -HashFile, -SideA and -SideB'
    }
    $snap = Read-HashMap $HashFile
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
    $sharedGlbs = 0
    $allGlbs = @($snap.Map.Keys | Where-Object { $_.EndsWith('.glb') } | Sort-Object)
    foreach ($g in $allGlbs) {
      $inA = $a.Map.ContainsKey($g)
      $inB = $b.Map.ContainsKey($g)
      if ($inA -ne $inB) {
        $bad += "glb presence differs between sides on $g (sideA=$inA sideB=$inB)"
      } elseif ($inA -and $a.Map[$g] -ne $b.Map[$g]) {
        $bad += "glb bytes differ between sides on $g"
      } elseif ($inA) {
        $sharedGlbs++
      }
    }
    if ($bad.Count -gt 0) {
      $bad | Select-Object -First 10 | ForEach-Object { Write-Output "verify mismatch: $_" }
      throw "$($bad.Count) mismatch(es) between candidate and control ship inputs"
    }
    Write-Output ("ships snapshot verified: both sides matched snapshot_sha256={0} ({1} sideA files, {2} sideB files, {3} shared glb files)" -f $snap.Meta['snapshot_sha256'], $a.Map.Count, $b.Map.Count, $sharedGlbs)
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
