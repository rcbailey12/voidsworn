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
  try { $lock = [IO.File]::Open((Assert-PayloadPath $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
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
  $exe = Get-Item -LiteralPath $godot -Force
  if ($exe -isnot [IO.FileInfo]) { throw 'missing Godot executable for import cache' }
  $pin = Run-Git -C $repo rev-parse HEAD | Select-Object -Last 1
  return "$pin $(Hash $fleet) $($exe.FullName) $($exe.Length) $($exe.LastWriteTimeUtc.Ticks)"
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
  try { $lock = [IO.File]::Open((Assert-PayloadPath $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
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
  $lock = [IO.File]::Open((Assert-PayloadPath $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
  try {
    $receipt = Get-PayloadReceipt $slot
    $bytes = 0L
    $paths = if ($null -ne $fleet) {
      foreach ($rel in $fleet.Keys) { if ($fleet[$rel].Length -ge 1MB) { $rel.Substring(6) } }
    } else { Get-LargeSlotPayloads $source 'ships' -ShipSource }
    foreach ($relative in $paths) {
      if ($relative -match '^assets/ships/(?:test/|previews/|(?:manifest\.json|README\.md|a4_props\.gd)$)' -or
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
  $lock = [IO.File]::Open((Assert-PayloadPath $pool '.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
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
