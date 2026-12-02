# R339. Build and read back a backup before the janitor can remove a checkout with local work.
function Start-Utf8InputProcess($start) {
  # Issue 1335: PowerShell 5.1 (.NET Framework) writes redirected stdin in [Console]::InputEncoding and emits its
  # preamble when the process starts. Under code page 65001 that is a UTF-8 BOM, so git read '<BOM>create ...' and
  # every salvage on Nov 20 was kept; under a legacy page such as 437, non-ASCII text leaves in that page. Newer .NET
  # takes StandardInputEncoding. On 5.1 the console input encoding becomes BOM-free UTF-8 around the start and is put
  # back after. A preamble that would still be written stops the call before anything starts. Send the text itself
  # with Write-Utf8Input, which writes UTF-8 bytes whatever the console page is (Artoo on PR 1345).
  $noBom = New-Object Text.UTF8Encoding($false)
  if ($start.PSObject.Properties['StandardInputEncoding']) { $start.StandardInputEncoding = $noBom; return [Diagnostics.Process]::Start($start) }
  $saved = $null
  try { $saved = [Console]::InputEncoding } catch { }
  $isUtf8 = { param($e) $e -and $e.CodePage -eq 65001 -and -not $e.GetPreamble().Length }
  try {
    if (-not (& $isUtf8 $saved)) { try { [Console]::InputEncoding = $noBom } catch { } }
    $now = $null; try { $now = [Console]::InputEncoding } catch { }
    if ($now -and $now.GetPreamble().Length) { throw 'stdin encoding still writes a byte order mark; nothing started' }
    return [Diagnostics.Process]::Start($start)
  } finally {
    if ($saved) { try { if (-not $saved.Equals([Console]::InputEncoding)) { [Console]::InputEncoding = $saved } } catch { } }
  }
}
function Write-Utf8Input($process, [string]$text) {
  # UTF-8 bytes straight to the pipe, so the console code page cannot change the text (issue 1335).
  $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($text)
  $process.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
  $process.StandardInput.BaseStream.Flush()
  $process.StandardInput.Close()
}
function Salvage-Git([string[]]$words, [string[]]$inputLines) {
  $words = @('-c','core.longpaths=true') + $words
  if (-not $inputLines.Count) {
    $lines = @(Read-CleanupGit $words)
    if ($gitExit -ne 0) { throw "salvage Git failed ($($words -join ' ')): $($lines -join ' ')" }
    return $lines
  }
  # Git's stdin commands require LF. PowerShell 5.1 pipes CRLF to native commands.
  $start = New-Object Diagnostics.ProcessStartInfo
  $start.FileName = (Get-Command git -CommandType Application | Select-Object -First 1).Source
  $start.Arguments = ($words | ForEach-Object { Quote $_ }) -join ' '
  $start.UseShellExecute = $false
  $start.RedirectStandardInput = $true
  $start.RedirectStandardOutput = $true
  $start.RedirectStandardError = $true
  $child = Start-Utf8InputProcess $start
  try {
    $output = $child.StandardOutput.ReadToEndAsync()
    $errors = $child.StandardError.ReadToEndAsync()
    Write-Utf8Input $child (($inputLines -join "`n") + "`n")
    $child.WaitForExit()
    if ($child.ExitCode -ne 0) { throw "salvage Git failed ($($words -join ' ')): $($errors.GetAwaiter().GetResult().Trim())" }
    $output.GetAwaiter().GetResult().Trim() -split '\r?\n'
  } finally { $child.Dispose() }
}
function Set-SalvageObjects($gitDir, $objects) {
  $objects = Get-Item -LiteralPath $objects -Force
  Assert-PlainDirectory $objects
  Put (Join-Path $gitDir 'objects/info/alternates') ($objects.FullName.Replace('\','/') + "`n")
}
function Save-SalvageBundle($scratch, $backup, $mirror, $state, $objectFormat, [switch]$Existing) {
  $updates = @(); $refs = @(); $parents = New-Object 'Collections.Generic.HashSet[string]'
  foreach ($line in $state.Local) {
    $id, $ancestry = $line -split ' ', 2
    $ref = "refs/salvage/$id"
    $updates += "create $ref $id"
    $refs += "$id $ref"
    foreach ($parent in ($ancestry -split ' ')) {
      if ($state.MirrorCommits.Contains($parent)) { $null = $parents.Add("^$parent") }
    }
  }
  $bundle = Join-Path $backup 'salvage.bundle'
  if (-not $Existing) {
    $null = Salvage-Git @('-C',$scratch,'update-ref','--stdin') $updates
    $command = @('-C',$scratch,'bundle','create',$bundle,'--glob=refs/salvage/*')
    if ($parents.Count) { $command += '--stdin' }
    $null = Salvage-Git $command @($parents)
  }
  $null = Salvage-Git @('--git-dir',$mirror,'bundle','verify',$bundle)
  $found = @(Salvage-Git @('-C',$scratch,'bundle','list-heads',$bundle))
  if (Compare-Object $refs $found) { throw 'salvage bundle refs differ from local history' }

  # Unpack without the source objects, then check that every advertised commit is recoverable.
  $verify = Join-Path $scratch ('v-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.git')
  $null = Salvage-Git @('init','--quiet','--bare',"--object-format=$objectFormat",$verify)
  Set-SalvageObjects $verify (Join-Path $mirror 'objects')
  # Windows Git can reject a long explicit GIT_DIR even with core.longpaths. Enter the bare verifier instead.
  $null = Salvage-Git @('-C',$verify,'bundle','unbundle',$bundle)
  $null = Salvage-Git @('-C',$verify,'update-ref','--stdin') $updates
  $null = Salvage-Git @('-C',$verify,'fsck','--connectivity-only','--no-reflogs')
}
function Get-SalvageUntrackedPaths($state) {
  foreach ($line in $state.Status) {
    if (-not $line.StartsWith('?? ')) { continue }
    if ($line -notmatch '^\?\? ("?)([^"\\:\r\n]+)(?<!/)\1$') { throw "untracked path cannot be verified: $line" }
    $entry = $Matches[2]
    if ($entry -notin $state.Caches) { $entry }
  }
}
function Get-SalvageFile($path) {
  $file = Get-Item -LiteralPath $path -Force
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "not a plain salvage file: $path" }
  Assert-PlainDirectory $file.Directory
  return $file
}
function Save-SalvageZip($repo, $backup, $paths) {
  $zip = Join-Path $backup 'untracked.zip'
  $archive = [IO.Compression.ZipFile]::Open($zip, 'Create')
  try {
    foreach ($path in $paths) {
      $file = Get-SalvageFile (Join-Path $repo $path)
      $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $path)
    }
  } finally { $archive.Dispose() }

  Assert-SalvageZip $repo $backup $paths
}
function Assert-SalvageZip($repo, $backup, $paths) {
  $zip = Get-SalvageFile (Join-Path $backup 'untracked.zip')
  $archive = [IO.Compression.ZipFile]::OpenRead($zip.FullName)
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    if ($archive.Entries.Count -ne $paths.Count) { throw 'salvage zip file count differs' }
    foreach ($path in $paths) {
      $entry = $archive.GetEntry($path)
      if (-not $entry) { throw "salvage zip is missing $path" }
      $stream = $entry.Open()
      try { $digest = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','') }
      finally { $stream.Dispose() }
      $file = Get-SalvageFile (Join-Path $repo $path)
      if ($digest -ne (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash) { throw "salvage zip differs for $path" }
    }
  } finally { $sha.Dispose(); $archive.Dispose() }
}
function Test-ExistingCheckoutSalvage($dest, $repo, $mirror, $state, $scratch, $backup, $head, $objectFormat, $paths) {
  try {
    Assert-PlainDirectory (Get-Item -LiteralPath $dest -Force)
    $savedHead = Get-SalvageFile (Join-Path $dest 'HEAD.txt')
    if ([IO.File]::ReadAllText($savedHead.FullName).Trim() -cne $head) { return $false }
    foreach ($name in @('salvage.patch','salvage-index.patch')) {
      $old = Get-SalvageFile (Join-Path $dest $name)
      $new = Join-Path $backup $name
      if ((Get-FileHash -LiteralPath $old.FullName -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $new -Algorithm SHA256).Hash) { return $false }
    }
    Assert-SalvageZip $repo $dest $paths
    if ($state.Local.Count) {
      $null = Get-SalvageFile (Join-Path $dest 'salvage.bundle')
      Save-SalvageBundle $scratch $dest $mirror $state $objectFormat -Existing
    } elseif (Test-Path -LiteralPath (Join-Path $dest 'salvage.bundle')) { return $false }
    return $true
  } catch { return $false }
}
function Save-CheckoutSalvage($repo, $mirror, $state, $dest) {
  $root = Split-Path -Parent $dest
  $dir = [IO.Directory]::CreateDirectory($root)
  Assert-PlainDirectory $dir
  $staging = Join-Path $root ".checking-$([guid]::NewGuid().ToString('N'))"
  $scratch = Join-Path $staging 'scratch'
  $backup = Join-Path $staging 'backup'
  $null = [IO.Directory]::CreateDirectory($backup)
  try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $paths = @(Get-SalvageUntrackedPaths $state)
    $index = @(Salvage-Git @('-C',$repo,'ls-files','--stage'))
    if ($index -match '^(?:160000 |[0-9]+ [0-9a-f]+ [123]\t)') { throw 'salvage cannot verify submodules or an unmerged index' }
    $head = @(Salvage-Git @('-C',$repo,'rev-parse','--verify','HEAD'))[0]
    $objectFormat = @(Salvage-Git @('-C',$repo,'rev-parse','--show-object-format'))[0]
    $null = Salvage-Git @('init','--quiet',"--object-format=$objectFormat",$scratch)
    Set-SalvageObjects (Join-Path $scratch '.git') (Join-Path $repo '.git/objects')
    # Load HEAD's tree in the scratch worktree index without copying the game assets into its working directory.
    $null = Salvage-Git @('-C',$scratch,'read-tree',$head)
    # Git diff can refresh the source's index even though the backup only needs to read it.
    $base = @('-C',$repo,'-c','diff.autoRefreshIndex=false','diff','--no-ext-diff','--no-textconv','--binary','--full-index','--no-color','--no-relative','--src-prefix=a/','--dst-prefix=b/')
    foreach ($name in @('salvage.patch','salvage-index.patch')) {
      $file = Join-Path $backup $name
      $options = if ($name -eq 'salvage-index.patch') { @('--cached') } else { @() }
      $null = Salvage-Git ($base + @($options) + @("--output=$file",$head,'--'))
      if ((Get-Item -LiteralPath $file).Length) {
        $null = Salvage-Git @('-C',$scratch,'apply','--check','--cached',$file)
      }
    }
    if (Get-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue) {
      $leaf = Split-Path -Leaf $dest
      $pattern = '^' + [regex]::Escape($leaf) + '-[0-9a-f]{12}$'
      $previous = @($dest) + @($dir.EnumerateDirectories("$leaf-*") | Where-Object { $_.Name -cmatch $pattern } | ForEach-Object { $_.FullName })
      foreach ($prior in $previous) {
        if (Test-ExistingCheckoutSalvage $prior $repo $mirror $state $scratch $backup $head $objectFormat $paths) {
          Log "salvage already verified: $prior"
          return
        }
      }
      $dest += '-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
    }
    if ($state.Local.Count) { Save-SalvageBundle $scratch $backup $mirror $state $objectFormat }
    Save-SalvageZip $repo $backup $paths
    Put (Join-Path $backup 'HEAD.txt') ($head + "`n")
    if (Cleanup-Paused) { throw 'PC pause is active' }
    # Directory.Move fails if a prior backup already exists. Never overwrite checked salvage.
    [IO.Directory]::Move($backup, $dest)
    foreach ($file in (Get-Item -LiteralPath $dest).EnumerateFiles()) { Log "salvage verified: $($file.FullName) ($($file.Length) bytes)" }
  } finally {
    try {
      $dir = Get-Item -LiteralPath $staging -Force
      Assert-NoLinkedChildren $staging
      Remove-CleanupDirectory $dir
    } catch { Log "salvage scratch kept: $staging ($($_.Exception.Message))" }
  }
}

# Issue 1180 run 7 (Artoo and the Board, PR 1260): ship and gen files the shared build looks to have superseded are kept
# once each in salvage\superseded_store\<sha256>.bin (the same D20_23.glb from three lanes is stored once), read back by
# size and SHA-256, and listed in a per-checkout manifest. Only the manifest folder is per checkout.
function Test-StoreEntry($file, $hash, $length) {
  return ($file -is [IO.FileInfo] -and -not ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
    $file.Length -eq $length -and (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLower() -eq $hash)
}
function Save-SupersededArchive($repo, $paths, $dest) {
  $root = Split-Path -Parent $dest
  $dir = [IO.Directory]::CreateDirectory($root)
  Assert-PlainDirectory $dir
  $store = [IO.Directory]::CreateDirectory((Join-Path $root 'superseded_store'))
  Assert-PlainDirectory $store
  $staging = Join-Path $root ".checking-$([guid]::NewGuid().ToString('N'))"
  $null = [IO.Directory]::CreateDirectory($staging)
  try {
    $manifest = @(); $bytes = 0L; $newBytes = 0L; $reused = 0
    foreach ($path in $paths) {
      $source = Get-Item -LiteralPath (Join-Path $repo $path) -Force
      if ($source -isnot [IO.FileInfo] -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "archive source changed: $path" }
      $hash = (Get-FileHash -LiteralPath $source.FullName -Algorithm SHA256).Hash.ToLower()
      $blob = Join-Path $store.FullName "$hash.bin"
      $existing = Get-Item -LiteralPath $blob -Force -ErrorAction SilentlyContinue
      if ($existing) {
        if (-not (Test-StoreEntry $existing $hash $source.Length)) { throw "archive store entry does not match: $hash.bin" }
        $reused++
      } else {
        $part = Join-Path $staging "$hash.part"
        [IO.File]::Copy($source.FullName, $part, $false)
        if (-not (Test-StoreEntry (Get-Item -LiteralPath $part -Force) $hash $source.Length)) { throw "archive read-back failed: $path" }
        [IO.File]::Move($part, $blob)
        if (-not (Test-StoreEntry (Get-Item -LiteralPath $blob -Force) $hash $source.Length)) { throw "archive read-back failed: $path" }
        $newBytes += $source.Length
      }
      $manifest += "$hash  $($source.Length)  $path"
      $bytes += $source.Length
    }
    Put (Join-Path $staging 'superseded_manifest.txt') (($manifest -join "`n") + "`n")
    if (Cleanup-Paused) { throw 'PC pause is active' }
    # Directory.Move fails if an archive already exists. Never overwrite one.
    [IO.Directory]::Move($staging, $dest)
    Log "superseded archive verified: $dest ($($paths.Count) files, $bytes bytes; $newBytes new bytes in the shared store, $reused already stored)"
  } finally {
    if (Test-Path -LiteralPath $staging) {
      try { Remove-CleanupDirectory (Get-Item -LiteralPath $staging -Force) }
      catch { Log "archive scratch kept: $staging ($($_.Exception.Message))" }
    }
  }
}
