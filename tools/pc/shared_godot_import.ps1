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
  # Issue 3398 / 4101 / 4359: the owned cold checkouts of OPUS3055_EXE, playtest_export and the overnight export
  # (opus1663night). Every other job folder is refused.
  if ($parts.Count -ne 4 -or $parts[0] -notin 'opus3055exe', 'playtest_export', 'opus1663night' -or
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
  if ($root) { throw 'shared import needs private look bench scratch, an owned OPUS3055_EXE, playtest_export or opus1663night checkout, or an owned GPU slot checkout' }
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

function Get-SharedFileHash($file) {
  # Windows PowerShell's Get-FileHash turns a held file into a message without its cause and no hash, which then looks like
  # wrong bytes. This one throws, so Test-SharedReadError can tell the two apart.
  $stream = [IO.File]::OpenRead($file)
  $sha = [Security.Cryptography.SHA256]::Create()
  try { return ([BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')) } finally { $sha.Dispose(); $stream.Dispose() }
}

function Open-SharedOutputHold($file) {
  # While this is open, everyone can read the file and nobody can write, replace or delete it. It fails when a program has
  # the file open for writing already.
  return [IO.File]::Open($file, 'Open', 'Read', 'Read')
}

function ConvertFrom-SharedTextBytes([byte[]]$bytes) {
  # What [IO.File]::ReadAllText makes of these bytes, a byte order mark included.
  $reader = [IO.StreamReader]::new([IO.MemoryStream]::new($bytes))
  try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
}

function Test-SharedReadOnlyFlag([string[]]$files) {
  # The Windows read-only attribute. It belongs to the file, not to one name, so every link has it, and it can be set at any
  # time, also while the file is held. A file that has it is not shared and keeps it.
  foreach ($file in $files) { if ([IO.FileInfo]::new($file).IsReadOnly) { return $true } }
  return $false
}

function Initialize-SharedLinkNative {
  if ('VoidswornSharedLink' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class VoidswornSharedLink {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
  static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool SetFileInformationByHandle(SafeFileHandle handle, int kind, ref uint flags, int size);
  // BY_HANDLE_FILE_INFORMATION: 13 values of 32 bits, the number of links is the 11th.
  [DllImport("kernel32.dll", SetLastError = true)]
  static extern bool GetFileInformationByHandle(SafeFileHandle handle, [Out] uint[] info);
  public static uint Count(SafeFileHandle handle) {
    uint[] info = new uint[13];
    if (!GetFileInformationByHandle(handle, info)) throw new Win32Exception(Marshal.GetLastWin32Error());
    return info[10];
  }
  public static void Delete(string path) {
    // DELETE access; share read, write and delete; OPEN_EXISTING; FILE_FLAG_OPEN_REPARSE_POINT.
    using (SafeFileHandle h = CreateFileW(@"\\?\" + path, 0x10000, 7, IntPtr.Zero, 3, 0x00200000, IntPtr.Zero)) {
      // FileDispositionInfoEx with DELETE, POSIX_SEMANTICS and IGNORE_READONLY_ATTRIBUTE.
      uint flags = 0x13;
      if (h.IsInvalid || !SetFileInformationByHandle(h, 21, ref flags, 4)) throw new Win32Exception(Marshal.GetLastWin32Error());
    }
  }
}
'@
}

function Remove-SharedLink($file) {
  # Removes this one name. An ordinary delete is refused when the file has the read-only attribute, and clearing that would
  # change the file for everyone who has a link to it. Windows 10 1809 and later can leave the attribute alone.
  try { [IO.File]::Delete($file); return } catch [UnauthorizedAccessException] { if (-not (Test-SharedReadOnlyFlag $file)) { throw } }
  Initialize-SharedLinkNative
  [VoidswornSharedLink]::Delete([IO.Path]::GetFullPath($file))
}

function Write-SharedNewFile($file, [byte[]]$bytes) {
  # Never over a file that is there. A write that fails takes its own half file away again.
  $stream = [IO.FileStream]::new($file, 'CreateNew', 'Write', 'None', 1)
  try { $stream.Write($bytes, 0, $bytes.Length) } catch { $stream.Dispose(); [IO.File]::Delete($file); throw } finally { $stream.Dispose() }
}

function Open-SharedLinkReceipt($file, $waitSeconds = 5) {
  # The list of outputs that are shared, for this process alone until it is closed. Clear-SharedImportLinks deletes what it
  # names, so it has to be right in the end whatever else is running: it is written and undone through this one handle, and a
  # program that has it open already stops the change before it begins.
  $new = -not [IO.File]::Exists($file)
  $deadline = [DateTime]::UtcNow.AddSeconds($waitSeconds)
  while ($true) {
    # No buffer, so a write that fails leaves nothing behind that would be written later.
    try { $stream = [IO.FileStream]::new($file, 'OpenOrCreate', 'ReadWrite', 'None', 1); break }
    catch [IO.IOException] { if ([DateTime]::UtcNow -ge $deadline) { throw } }
    Start-Sleep -Milliseconds 100
  }
  try {
    # Under a second name this is somebody else's file as well, and it would be written to and emptied there too. Asked of the
    # open file, because nobody can put another one under this name before it is closed.
    $links = if ([IO.Path]::DirectorySeparatorChar -eq '\') { Initialize-SharedLinkNative; [VoidswornSharedLink]::Count($stream.SafeFileHandle) }
      else { (Get-Item -LiteralPath $file -Force).UnixStat.HardlinkCount }
    if ($links -ne 1) { throw "the link receipt is hard linked to another file: $file" }
  } catch { $stream.Dispose(); throw }
  return @{ File = $file; New = $new; Stream = $stream; Start = $stream.Length }
}

function Add-SharedLinkReceipt($receipt, [string[]]$lines) {
  $bytes = [Text.UTF8Encoding]::new($false).GetBytes(($lines -join [Environment]::NewLine) + [Environment]::NewLine)
  $null = $receipt.Stream.Seek(0, 'End')
  $receipt.Stream.Write($bytes, 0, $bytes.Length)
  $receipt.Stream.Flush()
}

function Close-SharedLinkReceipt($receipt) {
  # One that this change made and that names nothing goes again. If it cannot, it still names nothing.
  $empty = $receipt.New -and -not $receipt.Stream.Length
  $receipt.Stream.Dispose()
  if ($empty) { try { [IO.File]::Delete($receipt.File) } catch { } }
}

function Get-SharedAccess($file) { return (Get-Acl -LiteralPath $file).Sddl }
function Restore-SharedAccess($file, $access) {
  $acl = Get-Acl -LiteralPath $file
  $acl.SetSecurityDescriptorSddlForm($access, 'Access')
  Set-Acl -LiteralPath $file -AclObject $acl
}

function Test-SharedReadError($problem) {
  # True when a file could not be read just now: another program holds it, or the disk did not answer. That says nothing
  # about what is in it. A file that is not there, or whose name cannot exist, does.
  while ($problem.InnerException -and $problem -isnot [IO.IOException] -and $problem -isnot [UnauthorizedAccessException]) { $problem = $problem.InnerException }
  if ($problem -is [UnauthorizedAccessException]) { return $true }
  return ($problem -is [IO.IOException] -and $problem -isnot [IO.FileNotFoundException] -and
    $problem -isnot [IO.DirectoryNotFoundException] -and $problem -isnot [IO.PathTooLongException])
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

# Issue 4359: the only project.godot settings that cannot change what an import produces, so a new icon, boot splash,
# version or log count keeps the warm imports. The list is closed: every other line counts, known or not.
$sharedProjectText = '"(?:[^"\\]|\\.)*"'
$sharedProjectMetadata = @{
  'application/config/name' = $sharedProjectText
  'application/config/version' = $sharedProjectText
  'application/config/icon' = $sharedProjectText
  'application/config/windows_native_icon' = $sharedProjectText
  'application/config/macos_native_icon' = $sharedProjectText
  'application/boot_splash/image' = $sharedProjectText
  'application/boot_splash/bg_color' = 'Color\([0-9.,eE+ -]*\)'
  'debug/file_logging/enable_file_logging' = 'true|false'
  'debug/file_logging/enable_file_logging.pc' = 'true|false'
  'debug/file_logging/log_path' = $sharedProjectText
  'debug/file_logging/max_log_files' = '[0-9]+'
  'debug/gdscript/warnings/enable' = 'true|false'
  'debug/gdscript/warnings/renamed_in_godot_4_hint' = 'true|false'
}
# The warning levels Godot 4.7.2 knows, read from the engine (shared_godot_exe_selftest.ps1 checks them against it). A name
# that is not here counts like any other line.
foreach ($name in 'unassigned_variable', 'unassigned_variable_op_assign', 'unused_variable', 'unused_local_constant',
    'unused_private_class_variable', 'unused_parameter', 'unused_signal', 'shadowed_variable', 'shadowed_variable_base_class',
    'shadowed_global_identifier', 'unreachable_code', 'unreachable_pattern', 'standalone_expression', 'standalone_ternary',
    'incompatible_ternary', 'untyped_declaration', 'inferred_declaration', 'unsafe_property_access', 'unsafe_method_access',
    'unsafe_cast', 'unsafe_call_argument', 'unsafe_void_return', 'return_value_discarded', 'static_called_on_instance',
    'missing_tool', 'redundant_static_unload', 'redundant_await', 'missing_await', 'assert_always_true', 'assert_always_false',
    'integer_division', 'narrowing_conversion', 'int_as_enum_without_cast', 'int_as_enum_without_match',
    'enum_variable_without_default', 'empty_file', 'deprecated_keyword', 'confusable_identifier', 'confusable_local_declaration',
    'confusable_local_usage', 'confusable_capture_reassignment', 'confusable_temporary_modification', 'inference_on_variant',
    'native_method_override', 'get_node_default_without_onready', 'onready_with_export', 'property_used_as_function',
    'constant_used_as_function', 'function_used_as_property') {
  $sharedProjectMetadata["debug/gdscript/warnings/$name"] = '[0-2]'
}

function Get-SharedProjectHash($file) {
  # SHA-256 of project.godot without its non-import metadata. A setting is left out only when it is on the list above,
  # sits at the top level of its own section and holds one plain value of the expected type on that line. Anything else
  # is hashed as it stands, and after a line this cannot read, everything is.
  # Latin-1 keeps every byte, so a file with none of these settings has the same hash as the raw file.
  $latin = [Text.Encoding]::GetEncoding(28591)
  $text = $latin.GetString([IO.File]::ReadAllBytes($file))
  $kept = [Text.StringBuilder]::new($text.Length)
  $section = ''
  $depth = 0
  $quoted = $false
  $opaque = $false
  foreach ($match in [regex]::Matches($text, '[^\n]*\n|[^\n]+\z')) {
    $line = $match.Value
    $value = $line
    if (-not $opaque -and -not $quoted -and -not $depth) {
      $bare = $line.TrimEnd("`r", "`n")
      if ($bare -match '\A\s*(?:;.*)?\z') { $value = '' }
      elseif ($bare -cmatch '\A\[([A-Za-z0-9_./-]+)\]\s*\z') { $section = $Matches[1]; $value = '' }
      elseif ($bare -cmatch '\A([A-Za-z0-9_./-]+)=(.*)\z') {
        $key = "$section/$($Matches[1])"
        $value = $Matches[2]
        # A hashtable lookup ignores case and Godot's setting names do not.
        $plain = if ($key -ceq $key.ToLowerInvariant()) { $sharedProjectMetadata[$key] }
        if ($plain -and $value -cmatch "\A(?:$plain)[ \t]*\z") { continue }
      }
      else { $opaque = $true }
    }
    $null = $kept.Append($line)
    if ($opaque) { continue }
    # Follow strings and brackets, so a line inside a longer value is never read as a setting of its own.
    for ($i = 0; $i -lt $value.Length; $i++) {
      $c = $value[$i]
      if ($quoted) {
        if ($c -eq '\') { $i++ } elseif ($c -eq '"') { $quoted = $false }
      } elseif ($c -eq '"') { $quoted = $true }
      elseif ($c -eq ';') { break }
      elseif ('([{'.IndexOf($c) -ge 0) { $depth++ }
      elseif (')]}'.IndexOf($c) -ge 0) { $depth-- }
    }
    if ($depth -lt 0) { $opaque = $true }
  }
  return (Get-SharedBytesHash ($latin.GetBytes($kept.ToString()))).ToUpperInvariant()
}

function Get-SharedImportCompat($engineHash, $projectHash, $variant) {
  if ($engineHash -notmatch '\A[0-9a-f]{64}([0-9a-f]{64})?\z' -or $projectHash -notmatch '\A[0-9a-f]{64}\z') {
    throw 'shared import needs exact engine and project.godot hashes'
  }
  return (Get-SharedGodotHash ($engineHash + $projectHash + $variant))
}

function Get-SharedCheckoutPin($project) {
  $gitApp = Get-SharedGodotGitExe
  $pin = & $gitApp -C $project rev-parse HEAD 2>$null | Select-Object -Last 1
  if ($LASTEXITCODE -ne 0 -or $pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'shared import needs an exact Git pin' }
  return $pin
}

function Save-SharedImportIdentity($project, $exe, $variant) {
  # Issue 4359: Godot may rewrite project.godot while it imports, so the donor's key is fixed before the first import
  # and never replaced. Returns '' when it is recorded, else why this checkout cannot publish.
  $file = Resolve-SharedSafePath $project '.godot/shared_import_identity.json'
  if ([IO.File]::Exists($file)) { return '' }
  $imported = Resolve-SharedSafePath $project '.godot/imported'
  if ([IO.Directory]::Exists($imported) -and @([IO.Directory]::GetFiles($imported, '*.md5')).Count) {
    return 'it was imported before its project.godot was recorded'
  }
  $engineHash = Get-SharedGodotEngineHash $exe
  $projectHash = Get-SharedProjectHash (Resolve-SharedSafePath $project 'project.godot')
  $identity = [ordered]@{ version = 1; pin = (Get-SharedCheckoutPin $project); engine = $engineHash; project = $projectHash
    variant = [string]$variant; compat = (Get-SharedImportCompat $engineHash $projectHash $variant) }
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $file))
  $temp = "$file.$([guid]::NewGuid().ToString('N')).tmp"
  try {
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $identity -Compress))
    [IO.File]::Move($temp, $file)
  } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
  return ''
}

function Read-SharedImportIdentity($project, $exe, $variant) {
  # The recorded key, checked against the engine, pin and flags in use now. project.godot is not compared: the recorded
  # hash is the one the imports were made under.
  $file = Resolve-SharedSafePath $project '.godot/shared_import_identity.json'
  if (-not [IO.File]::Exists($file)) { throw 'no import identity was recorded before the first import' }
  $identity = ConvertFrom-Json ([IO.File]::ReadAllText($file))
  if ($null -eq $identity -or $identity.version -ne 1) { throw 'the recorded import identity is unreadable' }
  if ($identity.variant -cne [string]$variant) { throw 'the import flags changed since the first import' }
  if ($identity.engine -cne (Get-SharedGodotEngineHash $exe)) { throw 'the Godot engine changed since the first import' }
  if ($identity.pin -cne (Get-SharedCheckoutPin $project)) { throw 'the checkout moved to another commit since the first import' }
  if ($identity.compat -cne (Get-SharedImportCompat $identity.engine $identity.project $identity.variant)) {
    throw 'the recorded import identity does not match its own key'
  }
  return $identity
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

function Test-SharedSidecarAllowed($relative, $text) {
  if ($text -match '(?m)^valid\s*=\s*false\s*$' -or $text -match '(?m)^import_script/path\s*=\s*"[^\"]') { return $false }
  # External materials or animations can change a scene without changing its GLB.
  if ([regex]::Matches($text, 'res://(?!\.godot/imported/)[^"\r\n]+').Value | Where-Object { $_ -cne ('res://' + $relative.Substring(0, $relative.Length - 7)) }) { return $false }
  return $true
}

function Find-SharedImportSidecars($project) {
  foreach ($sidecar in (Get-SharedGodotFiles $project)) {
    if ($sidecar.Extension -ine '.import') { continue }
    $relative = $sidecar.FullName.Substring($project.Length + 1).Replace('\', '/')
    if (Test-SharedSidecarAllowed $relative ([IO.File]::ReadAllText($sidecar.FullName))) { $relative }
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
  # Nothing is deleted unless the receipt can be emptied too. One that stayed would name the outputs Godot makes next.
  $receipt = Open-SharedLinkReceipt $links
  try {
    $reader = [IO.StreamReader]::new($receipt.Stream, [Text.Encoding]::UTF8, $true, 65536, $true)
    try { $rows = $reader.ReadToEnd() -split '\r?\n' } finally { $reader.Dispose() }
    foreach ($raw in $rows) {
      if (-not $raw) { continue }
      $entry = Split-SharedImportLinkLine $raw
      if ($null -eq $entry) { throw 'invalid private import link receipt' }
      $stems[$entry.Stem] = $true
      if ([IO.Directory]::Exists($target)) {
        $f = Resolve-SharedSafePath $target $entry.Name
        if ([IO.File]::Exists($f)) { Remove-SharedLink $f }
      }
    }
    if ([IO.Directory]::Exists($target)) {
      foreach ($stem in $stems.Keys) {
        $s = Resolve-SharedSafePath $target "$stem.md5"
        if ([IO.File]::Exists($s)) { Remove-SharedLink $s }
      }
    }
    $receipt.Stream.SetLength(0)
    $receipt.New = $true
  } finally { Close-SharedLinkReceipt $receipt }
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

# Keep the full pin for queue and mirror holds. Only the lookup hint is short (48 fewer characters on PS 5.1).
$script:sharedDonorPattern = '\Aimport-([0-9a-f]{40})-([0-9a-f]{16}|[0-9a-f]{64})\z'

function Open-SharedImport($root, $project, $exe, $variant, [switch]$ReadOnlySeed, $Publication = $null, $LockSeconds = 0) {
  # Publication (issue 4359) is the identity recorded before the import. That state only saves a donor: it seeds
  # nothing and leaves the finished checkout's borrowed outputs and stamps in place.
  $pool = Get-SharedImportRoot $root
  if ($ReadOnlySeed) {
    if (-not [IO.Directory]::Exists($pool)) { return $null }
  } else {
    $null = [IO.Directory]::CreateDirectory($pool)
  }
  $engineHash = Get-SharedGodotEngineHash $exe
  $projectHash = if ($Publication) { $Publication.project } else { Get-SharedProjectHash (Assert-PayloadPath $project 'project.godot') }
  $compat = Get-SharedImportCompat $engineHash $projectHash $variant
  $pin = Get-SharedCheckoutPin $project
  if (-not $LockSeconds) { $LockSeconds = if ($ReadOnlySeed) { 60 } else { 7200 } }
  $lock = if ($ReadOnlySeed) { Open-PayloadReadLock $pool $LockSeconds } else { Open-PayloadLock $pool $LockSeconds }
  try {
    $state = @{ Pool = $pool; Project = $project; Pin = $pin; Compat = $compat; Lock = $lock; Linked = 0L; Assets = 0; ReadOnlySeed = [bool]$ReadOnlySeed }
    $state.Engine = $engineHash.Substring(0, 12)
    if ($engineHash.Length -gt 64) { $state.Engine += '+' + $engineHash.Substring(64, 12) }
    $state.ProjectHash = $projectHash.Substring(0, 12)
    $state.Variant = $variant
    $state.Published = 0
    $state.Publication = [bool]$Publication
    $state.Replaced = ''
    $state.Kept = $false
    $state.Unproven = 0
    $state.Flagged = 0
    $state.StillReadOnly = @()
    $state.BadDonors = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $state.Skips = [ordered]@{ incompatible = 0; invalidDonor = 0; notReady = 0; missingSource = 0;
      privateStamp = 0; missingOptions = 0; unsafeSource = 0; sourceOrDependency = 0; options = 0;
      notGenerated = 0; privateOutput = 0; readOnlyOutput = 0 }
    $target = Assert-PayloadPath $project '.godot/imported'
    $null = [IO.Directory]::CreateDirectory($target)
    $state.Target = $target
    $state.Links = Assert-PayloadPath $project '.godot/shared_import_links.txt'
    $state.Snapshot = Assert-PayloadPath $pool "import-$pin-$($compat.Substring(0,16))"
    if ($Publication) { $state.Snapshots = @(); return $state }
    # Unlink the last pass's borrowed outputs before checking current inputs. Leave Godot's sidecars private.
    Clear-SharedImportLinks $project
    $state.Snapshots = @(Get-ChildItem -LiteralPath $pool -Directory -Filter 'import-*' | Where-Object {
      if ($_.Name -cnotmatch $script:sharedDonorPattern -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $state.Skips.invalidDonor++; return $false
      }
      if (-not $compat.StartsWith($Matches[2], [StringComparison]::Ordinal)) { $state.Skips.incompatible++; return $false }
      try {
        if (-not [IO.File]::Exists((Resolve-SharedSafePath $_.FullName 'ready.json'))) { $state.Skips.notReady++; return $false }
      } catch {
        $state.Skips.invalidDonor++; return $false
      }
      return $true
    } | Sort-Object @{ Expression = { $_.Name.StartsWith("import-$pin-") }; Descending = $true }, LastWriteTimeUtc -Descending)
    return $state
  } catch { if ($lock) { $lock.Dispose() }; throw }
}

function Format-SharedImportEvidence($state, $phase) {
  $counts = ($state.Skips.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ','
  $variant = ConvertTo-Json -InputObject ([string]$state.Variant) -Compress
  return "shared Godot $phase engine=$($state.Engine) project.godot=$($state.ProjectHash) variant=$variant compat=$($state.Compat) matchingDonors=$($state.Snapshots.Count) skips=[$counts] $($state.Assets) assets, $($state.Linked) linked bytes, published=$($state.Published)"
}

function Read-SharedDonorIndex($snapshotPath) {
  $name = [IO.Path]::GetFileName($snapshotPath)
  $readyPath = Resolve-SharedSafePath $snapshotPath 'ready.json'
  $manifest = ConvertFrom-Json ([IO.File]::ReadAllText($readyPath))
  if ($null -eq $manifest) { throw 'invalid donor identity' }
  if ($name -cnotmatch $script:sharedDonorPattern) { throw 'invalid donor name' }
  $pin = $Matches[1]; $key = $Matches[2]
  # Old manifests have neither field. Only a legacy directory carries both complete values itself.
  if ($key.Length -eq 64 -and !$manifest.PSObject.Properties['pin'] -and !$manifest.PSObject.Properties['compat']) {
    return @{ Compat = $key; Manifest = $manifest }
  }
  if ($manifest.pin -isnot [string] -or $manifest.pin -cne $pin -or $manifest.compat -isnot [string] -or
      $manifest.compat -cnotmatch '\A[0-9a-f]{64}\z' -or !$manifest.compat.StartsWith($key, [StringComparison]::Ordinal)) {
    throw 'invalid donor identity'
  }
  return @{ Compat = $manifest.compat; Manifest = $manifest }
}

function Read-SharedDonorManifest($snapshotPath, [string[]]$ExpectedCompat, $Index = $null) {
  # One donor's ready.json as checked rows. Throws on anything missing, malformed or outside the donor, so no caller
  # (seeding, publishing, the janitor) can act on a manifest another one would have refused.
  if (!$Index) { $Index = Read-SharedDonorIndex $snapshotPath }
  if ($ExpectedCompat -and $ExpectedCompat -cnotcontains $Index.Compat) { throw 'incompatible donor key' }
  return ,(Read-SharedAssetRows $Index.Manifest $snapshotPath (Resolve-SharedSafePath $snapshotPath 'imported'))
}

function Read-SharedAssetRows($manifest, $snapshotPath, $dataDir) {
  $parsedEntries = [Collections.Generic.List[object]]::new()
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
    # One SHA-256, or a scene's own followed by those of its separate files (Get-SharedImportSourceHash).
    if (-not ($entry.source -is [string]) -or $entry.source -cnotmatch '\A[0-9a-fA-F]{64}(?:/[0-9a-fA-F]{64})*\z') { throw 'missing or invalid source hash' }
    $entry.source = $entry.source.ToUpperInvariant()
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
      Snapshot = $snapshotPath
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
  return ,$parsedEntries
}

function Get-SharedDonorProblem($snapshotPath, [switch]$StructureOnly, $Index = $null, [switch]$CheckMaxPath) {
  # '' for a usable donor, else what proves it is not. Throws when one of its files could not be read just now, because
  # that proves neither, and no caller may remove or replace a donor on it. StructureOnly checks the manifest and that every
  # output is a plain file; the full check also reads every output and compares its SHA-256, about 9 GB for a whole import.
  try {
    $rows = Read-SharedDonorManifest $snapshotPath -Index $Index
    if (-not $rows.Count) { return 'the manifest lists no assets' }
    foreach ($row in $rows) {
      foreach ($name in $row.Outputs) {
        # File reads can succeed where the Windows PowerShell ACL lookup will fail.
        if ($CheckMaxPath -and $row.DataDir.Length + 1 + $name.Length -ge 260) { return 'output reaches MAX_PATH' }
        $info = [IO.FileInfo]::new((Resolve-SharedSafePath $row.DataDir $name))
        if (-not $info.Exists) { return "missing output $name" }
        if ($info.IsReadOnly) { return "output $name has the read-only attribute" }
        if (-not $StructureOnly -and (Get-SharedFileHash $info.FullName) -ine $row.ExpectedHashes[$name]) {
          return "output digest mismatch for $name"
        }
      }
    }
    return ''
  } catch {
    if (Test-SharedReadError $_.Exception) { throw }
    return "unusable manifest: $($_.Exception.Message)"
  }
}

function Get-SharedSourceInfo($source) {
  # Its size and write time as they are now. Both are read here, so the object keeps them when the file changes.
  $info = [IO.FileInfo]::new($source)
  $info.Refresh()
  return $info
}

function Add-SharedImportAsset($receipt, $plan, $project) {
  # Puts one planned asset into this checkout: its outputs, its .import if it has none, and last the stamp that makes Godot
  # accept them. The plan can be minutes old, so everything it rests on is looked at again first. Nothing is written over, and
  # a failure takes away only what this call made. Returns '' or the reason, which is the name of its counter in Skips.
  $created = [ordered]@{}
  $madeSidecar = $false
  $start = $receipt.Stream.Length
  $skip = 'options'
  try {
    $optionHash = ''
    $optionBytes = $plan.SidecarBytes
    if ([IO.File]::Exists($plan.Sidecar)) {
      $optionBytes = [IO.File]::ReadAllBytes($plan.Sidecar)
      $optionHash = Get-SharedBytesHash $optionBytes
    }
    if ($optionHash -ine "$($plan.OptionHash)" -or
        -not (Test-SharedSidecarAllowed "$($plan.Res).import" (ConvertFrom-SharedTextBytes $optionBytes))) { throw 'its import options changed' }
    $skip = 'sourceOrDependency'
    # Hashing every source twice would double the time. Only a scene with separate files is read again.
    $now = Get-SharedSourceInfo $plan.Source
    if (-not $now.Exists -or $now.Length -ne $plan.SourceInfo.Length -or $now.LastWriteTimeUtc -ne $plan.SourceInfo.LastWriteTimeUtc -or
        ($plan.SourceHash.Contains('/') -and (Get-SharedImportSourceHash $project $plan.Res $plan.Source) -ine $plan.SourceHash)) { throw 'its source changed' }
    $skip = 'privateStamp'
    if ([IO.File]::Exists($plan.Stamp)) { throw 'it has been imported here' }
    $skip = 'privateOutput'
    foreach ($item in $plan.Files) { if ([IO.File]::Exists($item.Output)) { throw 'it has an output of its own' } }
    foreach ($item in $plan.Files) {
      $skip = 'invalidDonor'
      if ($item.Input) {
        $info = [IO.FileInfo]::new($item.Input)
        if (-not $info.Exists -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $info.Length -ne $item.Length) { throw 'the donor file changed' }
        if ($info.IsReadOnly) { $skip = 'readOnlyOutput'; throw 'the donor file has the read-only attribute' }
      }
      # Record filename and verified SHA-256 first so a stopped or corrupt seed can be unlinked cleanly.
      $line = "$($item.Name)`t$($item.Sha256)"
      Add-SharedLinkReceipt $receipt $line
      if ($item.Input) { $null = New-Item -ItemType HardLink -Path $item.Output -Target $item.Input -ErrorAction Stop }
      else { Write-SharedNewFile $item.Output $item.Data }
      $created[$item.Output] = $line
    }
    $skip = 'readOnlyOutput'
    if (Test-SharedReadOnlyFlag @($created.Keys)) { throw 'a donor file has the read-only attribute' }
    $skip = 'options'
    if (-not $plan.OptionHash) { Write-SharedNewFile $plan.Sidecar $plan.SidecarBytes; $madeSidecar = $true }
    $skip = 'privateStamp'
    Write-SharedNewFile $plan.Stamp $plan.StampBytes
    return ''
  } catch {
    if ($madeSidecar) { try { [IO.File]::Delete($plan.Sidecar) } catch { } }
    # Only a file of this call that could not be removed stays in the receipt.
    $left = @(foreach ($file in $created.Keys) { try { Remove-SharedLink $file } catch { $created[$file] } })
    $receipt.Stream.SetLength($start)
    if ($left.Count) { Add-SharedLinkReceipt $receipt $left }
    return $skip
  }
}

function Import-SharedGodotSeed($state, [switch]$ReadOnlySeed) {
  # Try the exact pin first, then compatible seeds from other pins. Options, dependencies and SHA-256 digests all
  # have to match. Corrupt, legacy-unhashed, or malformed donor snapshots are rejected cleanly so callers can fall
  # back to cold --import without throwing or touching the shared pool.
  $ro = [bool]$ReadOnlySeed -or [bool]$state.ReadOnlySeed
  $candidates = @{}
  foreach ($snapshot in $state.Snapshots) {
    $parsedEntries = $null
    try { $parsedEntries = Read-SharedDonorManifest $snapshot.FullName $state.Compat } catch {
      # One that is only held by another program is passed over. It is not on the list of donors a later save may replace.
      if (Test-SharedReadError $_.Exception) { $state.Skips.notReady++; continue }
      $parsedEntries = $null
    }
    if ($null -eq $parsedEntries) {
      $state.Skips.invalidDonor++
      $null = $state.BadDonors.Add($snapshot.FullName)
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
      $sourceInfo = Get-SharedSourceInfo $source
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
        SourceInfo = $sourceInfo
      }
      $checkedProject[$relative] = $proj
    }
    if (-not $proj.Ok) { continue }

    foreach ($row in $candidates[$relative]) {
      if ($tainted.Contains($row.Snapshot)) { continue }
      $entry = $row.Entry
      if ($entry.source -ine $proj.SourceHash) { $state.Skips.sourceOrDependency++; continue }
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
      $held = $false
      $flagged = $false
      try {
        foreach ($name in $row.Outputs) {
          $inputFile = Resolve-SharedSafePath $row.DataDir $name
          if (-not [IO.File]::Exists($inputFile)) { throw "missing donor file $name" }
          $info = [IO.FileInfo]::new($inputFile)
          if ($info.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "donor file is a link: $name" }
          if ($info.IsReadOnly) { $flagged = $true; break }
          $actualSha = (Get-SharedFileHash $inputFile).ToLowerInvariant()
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
        $held = Test-SharedReadError $_.Exception
      }
      if ($held) { $state.Skips.notReady++; continue }
      if ($flagged) { $state.Skips.readOnlyOutput++; continue }
      if (-not $donorValid) {
        $null = $tainted.Add($row.Snapshot)
        $null = $state.BadDonors.Add($row.Snapshot)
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
        Res = $row.Res
        Source = $proj.Source
        SourceHash = $proj.SourceHash
        SourceInfo = $proj.SourceInfo
        Files = $donorInputs
        Stamp = $proj.Stamp
        StampBytes = $row.StampBytes
        Sidecar = $proj.Sidecar
        SidecarBytes = $row.SidecarBytes
        OptionHash = $proj.OptionHash
      }
      break
    }
  }

  if (-not $planned.Count) { return }
  $receipt = Open-SharedLinkReceipt $state.Links
  try {
    foreach ($plan in $planned.Values) {
      if ($tainted.Contains($plan.Snapshot)) { continue }
      $skip = Add-SharedImportAsset $receipt $plan $state.Project
      if ($skip) { $state.Skips[$skip]++; continue }
      foreach ($file in $plan.Files) { $state.Linked += $file.Length }
      if (-not $ro) { [IO.Directory]::SetLastWriteTimeUtc($plan.Snapshot, [DateTime]::UtcNow) }
      $state.Assets++
    }
  } finally { Close-SharedLinkReceipt $receipt }
}

function Get-SharedStampedOutputs($folder, $stem, $optionText, $stampText) {
  # The outputs an .import file names, as name -> bytes, when they are exactly the bytes Godot recorded in its stamp
  # (dest_md5 covers every output in order); else nothing.
  if ($stampText -cnotmatch '(?m)^dest_md5="([0-9a-f]{32})"\r?$') { return }
  $destMd5 = $Matches[1]
  if ($optionText -cnotmatch '(?m)^dest_files=\[([^\r\n]*)\]\r?$') { return }
  $prefix = 'res://.godot/imported/'
  $names = @([regex]::Matches($Matches[1], '"([^"]*)"') | ForEach-Object { $_.Groups[1].Value })
  if (-not $names.Count) { return }
  $data = [ordered]@{}
  $md5 = [Security.Cryptography.MD5]::Create()
  try {
    foreach ($path in $names) {
      if (-not $path.StartsWith("$prefix$stem.", [StringComparison]::Ordinal)) { return }
      $name = $path.Substring($prefix.Length)
      if ($null -eq (Split-SharedImportLinkLine $name) -or $name -ieq "$stem.md5" -or $data.Contains($name)) { return }
      $file = Resolve-SharedSafePath $folder $name
      if (-not [IO.File]::Exists($file)) { return }
      $bytes = [IO.File]::ReadAllBytes($file)
      $null = $md5.TransformBlock($bytes, 0, $bytes.Length, $null, 0)
      $data[$name] = $bytes
    }
    $null = $md5.TransformFinalBlock([byte[]]::new(0), 0, 0)
    if ([BitConverter]::ToString($md5.Hash).Replace('-', '') -ine $destMd5) { return }
  } finally { $md5.Dispose() }
  return $data
}

function Get-SharedSlotBusyReason($slotDir) {
  # '' when nobody holds or still uses this slot. The caller already has both of its lock files.
  if (@([IO.DirectoryInfo]::new($slotDir).GetFiles('hold.txt*')).Count) { return 'it is held' }
  $owner = Assert-PayloadPath $slotDir 'owner.txt'
  if (-not [IO.File]::Exists($owner)) { return '' }
  $text = [IO.File]::ReadAllText($owner)
  if ($text -match '(?m)^released') { return '' }
  if ($text -notmatch '(?m)^job process ([0-9]{1,9}) [0-9]+\r?$') { return 'its owner record is unreadable' }
  if (Get-Process -Id ([int]$Matches[1]) -ErrorAction SilentlyContinue) { return 'its job is still running' }
  return ''
}

function Read-SharedSlotProof($slotDir, $compat) {
  # The rows a slot may lend. slot_import.json says its last import finished; only slot_import_assets.json, written with it,
  # says what that import was made from and what it produced. Launcher times, Godot's MD5 stamps and the options now on
  # disk prove neither, so without those digests the slot lends nothing. Throws with the reason.
  $project = Assert-PayloadPath $slotDir 'repo/godot'
  $file = Assert-PayloadPath $project '.godot/slot_import.json'
  $config = Assert-PayloadPath $project 'project.godot'
  if (-not [IO.File]::Exists($file) -or -not [IO.File]::Exists($config)) { throw 'it has no finished import' }
  $proof = ConvertFrom-Json ([IO.File]::ReadAllText($file))
  if ($null -eq $proof -or $proof.stamp -isnot [string] -or -not $proof.stamp -or $proof.assets -le 0 -or
      $proof.pin -cnotmatch '\A[0-9a-f]{40}\z' -or $proof.config -ine (Get-FileHash -LiteralPath $config).Hash) { throw 'it has no finished import' }
  $digestFile = Assert-PayloadPath $project '.godot/slot_import_assets.json'
  if (-not [IO.File]::Exists($digestFile)) { throw 'its import recorded no digests' }
  $digests = ConvertFrom-Json ([IO.File]::ReadAllText($digestFile))
  if ($null -eq $digests -or $digests.version -ne 1 -or $digests.stamp -cne $proof.stamp -or $digests.pin -cne $proof.pin -or
      $digests.project -ine (Get-SharedProjectHash $config)) {
    throw 'its digests belong to another import'
  }
  # The same key as a pool donor: both engine files, the import settings and the flags, all as they were at import time.
  if ((Get-SharedImportCompat $digests.engine $digests.project $digests.variant) -cne $compat) {
    throw 'its import used another engine, other settings or other flags'
  }
  if ((Get-SharedCheckoutPin $project) -cne $proof.pin) { throw 'it moved to another commit after its import' }
  return @{ Project = $project; Pin = $proof.pin; Stamp = $proof.stamp
    Rows = (Read-SharedAssetRows $digests $slotDir (Assert-PayloadPath $project '.godot/imported')) }
}

function Read-SharedSlotAsset($row, $slotProject, $project, $ignored) {
  # The plan to add one asset (Add-SharedImportAsset), when the slot still holds exactly what its import recorded and this
  # checkout has the same source and options; else nothing.
  $entry = $row.Entry
  $relative = $entry.path
  $slotFiles = @{ source = (Resolve-SharedSafePath $slotProject $row.Res); options = (Resolve-SharedSafePath $slotProject $relative)
    stamp = (Resolve-SharedSafePath $row.DataDir "$($row.Stem).md5") }
  foreach ($file in $slotFiles.Values) { if (-not [IO.File]::Exists($file)) { return } }
  $source = Resolve-SharedSafePath $project $row.Res
  $sidecar = Resolve-SharedSafePath $project $relative
  $sourceInfo = Get-SharedSourceInfo $source
  if (-not $row.SidecarBytes -or -not [IO.File]::Exists($source) -or
      (Get-FileHash -LiteralPath $slotFiles.options).Hash -ine $entry.options -or
      (Get-FileHash -LiteralPath $slotFiles.stamp).Hash -ine (Get-SharedBytesHash $row.StampBytes) -or
      (Get-SharedImportSourceHash $slotProject $row.Res $slotFiles.source) -ine $entry.source -or
      (Get-SharedImportSourceHash $project $row.Res $source) -ine $entry.source) { return }
  # A tracked .import file must match byte for byte; a generated one may be created only where Git ignores it.
  $hasSidecar = [IO.File]::Exists($sidecar)
  if ($hasSidecar) { if ((Get-FileHash -LiteralPath $sidecar).Hash -ine $entry.options) { return } }
  elseif (-not $entry.generated -or -not $ignored.Contains($relative)) { return }
  $files = @(foreach ($name in $row.Outputs) {
    $file = Resolve-SharedSafePath $row.DataDir $name
    if (-not [IO.File]::Exists($file)) { return }
    $data = [IO.File]::ReadAllBytes($file)
    if ((Get-SharedBytesHash $data) -ine $row.ExpectedHashes[$name]) { return }
    @{ Name = $name; Data = $data; Length = $data.Length; Sha256 = $row.ExpectedHashes[$name].ToLowerInvariant()
      Output = (Resolve-SharedSafePath $project ".godot/imported/$name") }
  })
  return @{ Res = $row.Res; Source = $source; SourceHash = $entry.source; SourceInfo = $sourceInfo; Files = $files; Sidecar = $sidecar
    SidecarBytes = $row.SidecarBytes; OptionHash = $(if ($hasSidecar) { $entry.options }); Stamp = (Resolve-SharedSafePath $project ".godot/imported/$($row.Stem).md5")
    StampBytes = $row.StampBytes }
}

function Copy-SharedSlotImports($slot, $project) {
  # Private copies, never links: the slot keeps importing into its own files and its permissions stay as they are.
  $target = Assert-PayloadPath $project '.godot/imported'
  $links = Assert-PayloadPath $project '.godot/shared_import_links.txt'
  $null = [IO.Directory]::CreateDirectory($target)
  $missing = @($slot.Rows | ForEach-Object { $_.Entry.path } | Where-Object { -not [IO.File]::Exists((Resolve-SharedSafePath $project $_)) })
  $ignored = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $gitApp = Get-SharedGodotGitExe
  for ($i = 0; $i -lt $missing.Count; $i += 64) {
    $chunk = $missing[$i..([Math]::Min($i + 63, $missing.Count - 1))]
    foreach ($name in (& $gitApp -C $project -c core.quotepath=false check-ignore -- $chunk)) { $null = $ignored.Add($name) }
    if ($LASTEXITCODE -notin 0, 1) { throw 'could not check generated import options' }
  }
  $assets = 0; $total = 0L; $unproven = 0
  $receipt = Open-SharedLinkReceipt $links
  try {
    foreach ($row in $slot.Rows) {
      $stamp = Resolve-SharedSafePath $target "$($row.Stem).md5"
      if ([IO.File]::Exists($stamp) -or @($row.Outputs | Where-Object { [IO.File]::Exists((Resolve-SharedSafePath $target $_)) }).Count) { continue }
      # Everything about an asset is read and compared before any of it is written, so one bad file costs one asset.
      $asset = $null
      try { $asset = Read-SharedSlotAsset $row $slot.Project $project $ignored } catch { $asset = $null }
      if (-not $asset) { $unproven++; continue }
      if (Add-SharedImportAsset $receipt $asset $project) { $unproven++; continue }
      foreach ($file in $asset.Files) { $total += $file.Length }
      $assets++
    }
  } finally { Close-SharedLinkReceipt $receipt }
  return @{ Assets = $assets; Bytes = $total; Unproven = $unproven }
}

function Import-SharedSlotSeed($root, $project, $exe, $variant) {
  # Issue 4359: when the pool holds no usable donor, an idle GPU slot may lend its finished import. The slot is only read,
  # under both of its lock files, and any doubt about the slot or an asset leaves that part to the cold import.
  # No slot job writes slot_import_assets.json yet (Update-SlotImport in jobs/slot_payloads.ps1 would), so until one does
  # every slot is refused here and the export imports cold.
  $none = @{ Assets = 0; Bytes = 0L; Slot = ''; Notes = @() }
  $slots = Assert-PayloadPath ([IO.Path]::GetFullPath($root).TrimEnd('\', '/')) 'slots'
  if (-not [IO.Directory]::Exists($slots)) { return $none }
  $compat = Get-SharedImportCompat (Get-SharedGodotEngineHash $exe) (Get-SharedProjectHash (Assert-PayloadPath $project 'project.godot')) $variant
  $pin = Get-SharedCheckoutPin $project
  $notes = @()
  $choices = @(foreach ($dir in [IO.DirectoryInfo]::new($slots).GetDirectories('slot_gpu_*')) {
    if ($dir.Name -cnotmatch '\Aslot_gpu_[0-9]+\z' -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
    try {
      $slot = Read-SharedSlotProof $dir.FullName $compat
      @{ Name = $dir.Name; Dir = $dir.FullName; Stamp = $slot.Stamp; Same = [int]($slot.Pin -ceq $pin); Assets = $slot.Rows.Count }
    } catch { $notes += "$($dir.Name) not used: $($_.Exception.Message)" }
  })
  foreach ($choice in ($choices | Sort-Object { -$_.Same }, { -$_.Assets }, { $_.Name })) {
    $locks = @()
    try {
      foreach ($name in '.slot-lease', '.slot-reset') {
        $locks += [IO.File]::Open((Assert-PayloadPath $choice.Dir $name), 'Open', 'ReadWrite', 'None')
      }
      $busy = Get-SharedSlotBusyReason $choice.Dir
      if ($busy) { throw $busy }
      $slot = Read-SharedSlotProof $choice.Dir $compat
      if ($slot.Stamp -cne $choice.Stamp) { throw 'its import changed' }
      $copied = Copy-SharedSlotImports $slot $project
      if ($copied.Unproven) { $notes += "$($choice.Name): $($copied.Unproven) assets left to the cold import, not proven or not the same here" }
      if ($copied.Assets) { return @{ Assets = $copied.Assets; Bytes = $copied.Bytes; Slot = $choice.Name; Notes = $notes } }
      $notes += "$($choice.Name) not used: no asset matched"
    } catch {
      $notes += "$($choice.Name) not used: $($_.Exception.Message)"
      Clear-SharedImportLinks $project
    } finally { foreach ($held in $locks) { $held.Dispose() } }
  }
  $none.Notes = $notes
  return $none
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
  # Before anything reaches the import folder: this is the key a passing export publishes under.
  $notes = @()
  try { $noIdentity = Save-SharedImportIdentity $project $exe $variant } catch { $noIdentity = $_.Exception.Message }
  if ($noIdentity) { $notes = @("shared Godot donor: this checkout will not be published ($noIdentity)") }
  $linksReceipt = $null
  try {
    $linksReceipt = Resolve-SharedSafePath $project '.godot/shared_import_links.txt'
  } catch {
    $linksReceipt = $null
  }
  if ($linksReceipt -and [IO.File]::Exists($linksReceipt)) {
    if (Test-SharedImportCheckoutWarm $project) {
      return @{ Status = 'already_warm'; Assets = 0; Linked = 0L; Lines = @($notes) + @('shared Godot seed: checkout already warm; keeping existing verified links') }
    }
    try {
      Clear-SharedImportLinks $project
    } catch {
      return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Lines = @($notes) + @("shared Godot seed: fallback to cold --import ($($_.Exception.Message))") }
    }
  }
  $state = $null
  $evidence = $null
  $cold = 'shared pool missing'
  try {
    # Another export may be saving its donor. Five minutes of waiting beats a cold import of about an hour.
    $state = Open-SharedImport $root $project $exe $variant -ReadOnlySeed -LockSeconds 300
    if ($state) {
      Import-SharedGodotSeed $state -ReadOnlySeed
      $evidence = Format-SharedImportEvidence $state 'export_seed'
      $notes += $evidence
      if ($state.Assets -gt 0) {
        $summary = "shared Godot seed: warm reuse $($state.Pin): $($state.Assets) assets, $($state.Linked) linked bytes (read-only seed)"
        return @{ Status = 'seeded'; Assets = $state.Assets; Linked = $state.Linked; Evidence = $evidence; Lines = @($notes) + @($summary) }
      }
      $cold = "0 matching assets; donors=$($state.Snapshots.Count), invalidDonor=$($state.Skips.invalidDonor), incompatible=$($state.Skips.incompatible)"
    }
  } catch {
    try { Clear-SharedImportLinks $project } catch { }
    return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Lines = @($notes) + @("shared Godot seed: fallback to cold --import ($($_.Exception.Message))") }
  } finally {
    if ($state -and $state.Lock) { $state.Lock.Dispose() }
  }
  try {
    $slot = Import-SharedSlotSeed $root $project $exe $variant
    foreach ($note in $slot.Notes) { $notes += "shared Godot seed: $note" }
    if ($slot.Assets) {
      $summary = "shared Godot seed: warm copy from idle $($slot.Slot): $($slot.Assets) assets, $($slot.Bytes) copied bytes (slot unchanged)"
      return @{ Status = 'seeded'; Assets = $slot.Assets; Linked = 0L; Evidence = $evidence; Lines = @($notes) + @($summary) }
    }
  } catch {
    try { Clear-SharedImportLinks $project } catch { }
    $cold = $_.Exception.Message
  }
  return @{ Status = 'fallback'; Assets = 0; Linked = 0L; Evidence = $evidence; Lines = @($notes) + @("shared Godot seed: fallback to cold --import ($cold)") }
}

function Publish-SharedExportDonor($root, $project, $exe, $variant = '--headless --import', $waitSeconds = 300) {
  # Issue 4359: after an export passed its checks, its finished import becomes a pool donor for the next one. It never
  # throws: a donor that could not be saved costs the next export time, not this one its result.
  $state = $null
  try {
    if (-not (Test-SharedExportCheckout ([IO.Path]::GetFullPath($project).TrimEnd('\', '/')) $root)) {
      return @{ Status = 'skipped'; Assets = 0; Lines = @('shared Godot donor: not published (not an owned export checkout)') }
    }
    try { $identity = Read-SharedImportIdentity $project $exe $variant } catch {
      return @{ Status = 'skipped'; Assets = 0; Lines = @("shared Godot donor: not published ($($_.Exception.Message))") }
    }
    $state = Open-SharedImport $root $project $exe $variant -Publication $identity -LockSeconds $waitSeconds
    Save-SharedGodotSeed $state
    $name = Split-Path -Leaf $state.Snapshot
    $left = if ($state.Unproven) { ", $($state.Unproven) left out because their stamps no longer match" } else { '' }
    if ($state.Flagged) { $left += ", $($state.Flagged) left out because a file has the read-only attribute" }
    if ($state.Published) {
      $why = if ($state.Replaced) { ", replacing an unusable donor ($($state.Replaced))" } else { '' }
      return @{ Status = 'published'; Assets = $state.Published; Lines = @("shared Godot donor: published $name with $($state.Published) assets$why$left") }
    }
    if ($state.Kept) { return @{ Status = 'kept'; Assets = 0; Lines = @("shared Godot donor: $name is already in the pool and verified") } }
    return @{ Status = 'skipped'; Assets = 0; Lines = @("shared Godot donor: not published (no asset passed verification)$left") }
  } catch {
    $lines = @("shared Godot donor: not published ($($_.Exception.Message)); the export is not affected")
    if ($state -and $state.StillReadOnly) { $lines += "shared Godot donor: left read-only in this checkout, permissions need repair: $($state.StillReadOnly -join ', ')" }
    return @{ Status = 'failed'; Assets = 0; Lines = $lines }
  } finally {
    if ($state -and $state.Lock) { $state.Lock.Dispose() }
  }
}

function Save-SharedGodotSeed($state) {
  $retire = ''
  if ($state.Publication -and ![IO.Directory]::Exists($state.Snapshot)) {
    # Reuse a verified old donor in place. A failed proof (including MAX_PATH) publishes under the short name.
    $legacy = Assert-PayloadPath $state.Pool "import-$($state.Pin)-$($state.Compat)"
    if ([IO.Directory]::Exists($legacy) -and !(Get-SharedDonorProblem $legacy -CheckMaxPath)) {
      $state.Snapshot = $legacy
      $state.Kept = $true
      [IO.Directory]::SetLastWriteTimeUtc($legacy, [DateTime]::UtcNow)
      return
    }
  }
  if ([IO.Directory]::Exists($state.Snapshot)) {
    # Issue 4359: a donor for this pin that seeding refused, or that fails its own hashes, used to block every later
    # save. It is replaced by the verified import; a good one stays.
    if (-not [IO.File]::Exists((Assert-PayloadPath $state.Snapshot 'ready.json'))) { $state.Replaced = 'it never finished' }
    else {
      $index = $null
      try { $index = Read-SharedDonorIndex $state.Snapshot } catch {
        if (Test-SharedReadError $_.Exception) { throw }
        $state.Replaced = "unusable manifest: $($_.Exception.Message)"
      }
      if ($index -and $index.Compat -cne $state.Compat) { throw 'donor key prefix collision' }
      if ($state.BadDonors.Contains($state.Snapshot)) { $state.Replaced = 'seeding refused it' }
      elseif ($index -and $state.Publication) { $state.Replaced = Get-SharedDonorProblem $state.Snapshot -Index $index }
    }
    if (-not $state.Replaced) {
      $state.Kept = $true
      if ($state.Publication) { [IO.Directory]::SetLastWriteTimeUtc($state.Snapshot, [DateTime]::UtcNow) }
      return
    }
    # The stage name puts the refused donor in the janitor's 24 hour cleanup of unfinished stages.
    $retire = Assert-PayloadPath $state.Pool ('stage-' + $state.Pin + '-' + [guid]::NewGuid().ToString('N'))
  }
  # An interrupted publication is never a donor. A new publication stages beside it and renames only when complete.
  $stage = Assert-PayloadPath $state.Pool ('stage-' + $state.Pin + '-' + [guid]::NewGuid().ToString('N'))
  $out = Assert-PayloadPath $stage 'imported'
  $holds = [Collections.Generic.List[IDisposable]]::new()
  $shared = [ordered]@{}
  $access = [ordered]@{}
  $receipt = $null
  try {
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
      # Read once: what the checks below are about is also what the donor says.
      $sidecarBytes = [IO.File]::ReadAllBytes($sidecar)
      $stampBytes = [IO.File]::ReadAllBytes($stamp)
      $sidecarText = ConvertFrom-SharedTextBytes $sidecarBytes
      $stampText = ConvertFrom-SharedTextBytes $stampBytes
      if (-not (Test-SharedSidecarAllowed $relative $sidecarText)) { continue }
      $sourceHash = Get-SharedImportSourceHash $state.Project $res $source
      if (-not $sourceHash -or $stampText -notmatch '(?m)^source_md5="([0-9a-f]{32})"\r?$' -or
          $Matches[1] -ine (Get-FileHash -LiteralPath $source -Algorithm MD5).Hash) { continue }
      $fileHashes = [ordered]@{}
      $copies = @()
      $accepted = $false
      $held = [Collections.Generic.List[IDisposable]]::new()
      try {
        # An accepted output stays held until the save is over, so it cannot change after its proof.
        foreach ($file in $files[$stem]) { $held.Add((Open-SharedOutputHold $file.FullName)) }
        $names = @($files[$stem] | ForEach-Object { $_.Name })
        $stamped = $null
        if ($state.Publication) {
          # Some of these files were borrowed when the job began. Publish only what Godot's own stamp still covers, or an
          # output that went bad since would come back with a fresh hash as a good donor.
          $stamped = Get-SharedStampedOutputs $state.Target $stem $sidecarText $stampText
          if (-not $stamped) { $state.Unproven++; continue }
          $names = @($stamped.Keys)
        }
        $flagged = Test-SharedReadOnlyFlag $stamp
        foreach ($name in $names) {
          $copy = Assert-PayloadPath $out $name
          $original = Assert-PayloadPath $state.Target $name
          # Checked for each link and not once before them, because reading back the one before can take a while.
          if ($flagged -or (Test-SharedReadOnlyFlag $original)) { $flagged = $true; break }
          $null = New-Item -ItemType HardLink -Path $copy -Target $original -ErrorAction Stop
          $copies += $copy
          # Read back from the stage, so the donor describes the bytes it has.
          $fileHashes[$name] = (Get-SharedFileHash $copy).ToLowerInvariant()
        }
        if ($flagged) { $state.Flagged++; continue }
        if ($stamped -and @($names | Where-Object { $fileHashes[$_] -cne (Get-SharedBytesHash $stamped[$_]) }).Count) { $state.Unproven++; continue }
        $accepted = $true
      } finally {
        if ($accepted) { $holds.AddRange($held) } else {
          foreach ($hold in $held) { $hold.Dispose() }
          foreach ($copy in $copies) { Remove-SharedLink $copy }
        }
      }
      foreach ($name in $names) { $shared[$name] = $fileHashes[$name] }
      @{ path = $relative; source = $sourceHash; options = (Get-SharedBytesHash $sidecarBytes).ToUpperInvariant(); generated = -not $tracked.ContainsKey($relative);
         sidecar = [Convert]::ToBase64String($sidecarBytes); stamp = [Convert]::ToBase64String($stampBytes);
         stamp_sha256 = (Get-SharedBytesHash $stampBytes);
         files = @($fileHashes.Keys); file_hashes = $fileHashes }
    })
    # The attribute may have come after an asset was staged. Such an asset leaves the stage again before the donor names it.
    $assets = @(foreach ($asset in $assets) {
      $copies = @($asset.files | ForEach-Object { Join-Path $out $_ })
      if (-not (Test-SharedReadOnlyFlag $copies)) { $asset; continue }
      $state.Flagged++
      foreach ($name in $asset.files) { $shared.Remove($name) }
      foreach ($copy in $copies) { Remove-SharedLink $copy }
    })
    if (-not $assets.Count) { return }
    $manifest = @{ pin = $state.Pin; compat = $state.Compat; assets = $assets }
    [IO.File]::WriteAllText((Join-Path $stage 'ready.json'), ($manifest | ConvertTo-Json -Depth 6 -Compress))
    # Every asset is staged. Only now does the checkout change, and a save that fails from here on puts it back.
    $receipt = Open-SharedLinkReceipt $state.Links
    Add-SharedLinkReceipt $receipt @($shared.Keys | ForEach-Object { "$_`t$($shared[$_])" })
    # Only output data has a link. Godot can rewrite the .md5, .import and every editor cache in its own project.
    foreach ($name in $shared.Keys) {
      $file = Assert-PayloadPath $state.Target $name
      $access[$file] = Get-SharedAccess $file
      Set-PayloadReadOnly $file
    }
    # Marking a whole import takes a while too. A donor that would be refused at once is not published.
    if (Test-SharedReadOnlyFlag @($shared.Keys | ForEach-Object { Join-Path $out $_ })) { throw 'an output got the read-only attribute during the save' }
    if ($retire) { [IO.Directory]::Move($state.Snapshot, $retire) }
    try { [IO.Directory]::Move($stage, $state.Snapshot) } catch {
      if ($retire) { [IO.Directory]::Move($retire, $state.Snapshot) }
      throw
    }
    $state.Published = $assets.Count
  } finally {
    foreach ($hold in $holds) { $hold.Dispose() }
    if ($receipt -and -not $state.Published) {
      # Lines are only ever added, so the old length is the old receipt. It goes back whatever happens to the permissions: what
      # it names is deleted by the next clear, and this save shared nothing.
      try { $receipt.Stream.SetLength($receipt.Start) } catch { Write-Warning "shared Godot donor: could not put back the link receipt: $($_.Exception.Message)" }
      # Only outputs that this save changed are put back, each on its own. One that cannot be is reported and stays: it is this
      # checkout's own and still has the right content, but Godot cannot write to it.
      foreach ($file in $access.Keys) {
        try {
          if ((Get-SharedAccess $file) -ceq $access[$file]) { continue }
          Restore-SharedAccess $file $access[$file]
          if ((Get-SharedAccess $file) -cne $access[$file]) { throw 'its permissions are still different' }
        } catch {
          $state.StillReadOnly += [IO.Path]::GetFileName($file)
          Write-Warning "shared Godot donor: could not put back the permissions of $($state.StillReadOnly[-1]): $($_.Exception.Message)"
        }
      }
    }
    if ($receipt) { Close-SharedLinkReceipt $receipt }
    # Only this save's own unfinished stage; the names go, the checkout's files stay.
    if (-not $state.Published -and [IO.Directory]::Exists($stage)) {
      try {
        if ([IO.Directory]::Exists($out)) { foreach ($copy in [IO.Directory]::GetFiles($out)) { Remove-SharedLink $copy } }
        [IO.Directory]::Delete($stage, $true)
      } catch { }
    }
  }
}
