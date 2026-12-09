# R455. Only registered Neon worktrees with recoverable work, and their exact per-thread artifacts.
# Issue 3076 (Dec 6 2026: 71 worktrees, 199 GB): T3 stays open while Neon works, so a finished thread's worktree goes with T3
# open once the thread has been idle 2 hours, its branch is on GitHub and its tree is clean. Unpushed or changed work is saved
# as patches in board\saved_neon_patches first and goes after a day idle (a Neon quota wait can last 5 hours).
$neonIdleHours = 2
$neonWorkHours = 24
function Assert-NeonT3Closed($processes = (Get-CommandLines)) {
  if ($null -eq $processes) { throw 'T3 processes could not be checked' }
  if (@($processes | Where-Object { $_.Name -match '^(T3 Code\b|t3(?:\.exe|\.cmd|$))' -or
      $_.Line -match '(?i)([\\/]t3code[\\/]|[\\/]\.t3[\\/]|[\\/]t3\.cmd\b|[\\/]server\.asar[\\/])' }).Count) {
    throw 'T3 is open'
  }
}
function Get-NeonCandidates($workspace, $db, $now) {
  $node = Join-Path $root 'node/node.exe'
  if (-not (Test-Path -LiteralPath $node -PathType Leaf)) { $node = 'node' }
  $lines = @(& $node --no-warnings --experimental-sqlite (Join-Path $PSScriptRoot 'neon_idle_threads.js') $db.FullName $workspace.FullName ($now.AddHours(-$neonIdleHours).ToString('o')))
  if ($LASTEXITCODE -ne 0) { throw 'could not read finished T3 threads' }
  foreach ($line in $lines) { $line | ConvertFrom-Json }
}
function Get-NeonProcessHandle($entry) {
  if (-not $entry.Created -or $entry.Id -le 0) { throw 'Neon process identity could not be verified' }
  $process = [Diagnostics.Process]::GetProcessById($entry.Id)
  try {
    # Pin the process object before checking creation time. CIM rounds to microseconds.
    $null = $process.Handle
    if ([Math]::Abs($process.StartTime.ToFileTimeUtc() - $entry.Created.ToFileTimeUtc()) -gt 9) {
      throw 'Neon process identity changed'
    }
    return $process
  } catch { $process.Dispose(); throw }
}
function Get-NeonProcessDirectory($entry) {
  # T3 passes cwd to agy at spawn; it is not in agy acp's arguments. Read only the Windows x64 current-directory
  # string, never the process environment (which can contain credentials). Unknown layouts or unreadable state keep.
  if (-not ('NeonAgentDirectory' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class NeonAgentDirectory {
    [DllImport("ntdll.dll")]
    private static extern int NtQueryInformationProcess(IntPtr process, int kind, [Out] byte[] data, int size, out int used);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadProcessMemory(IntPtr process, IntPtr address, [Out] byte[] data, int size, out IntPtr used);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool IsWow64Process(IntPtr process, out bool wow64);

    private static byte[] Read(IntPtr process, long address, int size) {
        byte[] data = new byte[size];
        IntPtr used;
        if (address <= 0 || !ReadProcessMemory(process, new IntPtr(address), data, size, out used) || used.ToInt64() != size)
            throw new Win32Exception();
        return data;
    }

    public static string Get(IntPtr process) {
        bool wow64;
        if (IntPtr.Size != 8 || !IsWow64Process(process, out wow64) || wow64)
            throw new InvalidOperationException("Neon agent is not a native 64-bit process");
        int used;
        byte[] info = new byte[48]; // PROCESS_BASIC_INFORMATION, x64
        if (NtQueryInformationProcess(process, 0, info, info.Length, out used) != 0 || used != info.Length)
            throw new InvalidOperationException("Could not query Neon process information");
        long peb = BitConverter.ToInt64(info, 8);
        long parameters = BitConverter.ToInt64(Read(process, peb + 0x20, 8), 0); // PEB.ProcessParameters
        byte[] directory = Read(process, parameters + 0x38, 16); // RTL_USER_PROCESS_PARAMETERS.CurrentDirectory.DosPath
        int length = BitConverter.ToUInt16(directory, 0);
        if (length == 0 || length % 2 != 0 || length > BitConverter.ToUInt16(directory, 2))
            throw new InvalidOperationException("Neon process directory could not be read");
        return Encoding.Unicode.GetString(Read(process, BitConverter.ToInt64(directory, 8), length));
    }
}
'@
  }
  $process = Get-NeonProcessHandle $entry
  try { return [NeonAgentDirectory]::Get($process.Handle) }
  finally { $process.Dispose() }
}
function Get-NeonAgents($dir, $homeDir, $processes) {
  if ($null -eq $processes) { throw 'running processes could not be checked' }
  $managed = [regex]::Escape((Join-Path $homeDir.FullName 'tools/antigravity-acp').Replace('\','/'))
  foreach ($entry in $processes) {
    if ($entry.Name -ne 'agy.exe') { continue }
    if (-not $entry.Image -or -not $entry.Line) { throw 'an Antigravity process could not be identified' }
    if ($entry.Image.Replace('\','/') -notmatch "\A$managed/win32-x64/versions/[0-9a-f]{64}/agy\.exe\z" -or
        $entry.Line -notmatch '\A(?:"[^"]+"|\S+)\s+"?acp"?\s+"?--gemini-dir"?\s+(?:"[^"]+"|\S+)\s+"?--app-data-dir"?\s+"?antigravity-acp"?\s*\z') { continue }
    $cwd = Get-NeonProcessDirectory $entry
    if ([IO.Path]::GetFullPath($cwd).TrimEnd('\','/') -eq $dir.FullName) { $entry }
  }
}
function Stop-NeonProcess($entry, $dir, [switch]$agent) {
  $process = Get-NeonProcessHandle $entry
  try {
    if ($agent -and [IO.Path]::GetFullPath([NeonAgentDirectory]::Get($process.Handle)).TrimEnd('\','/') -ne $dir.FullName) {
      throw 'Neon agent left the worktree'
    }
    if (Cleanup-Paused) { throw 'PC pause is active' }
    $process.Kill()
    if (-not $process.WaitForExit(5000)) { throw "Neon process $($entry.Id) did not exit" }
    Log "Neon stopped: $($dir.FullName) (process $($entry.Id) $($entry.Name))"
  } finally { $process.Dispose() }
}
function Confirm-NeonProcessClear($dir, $homeDir, $processes, $thread, [switch]$stop) {
  $agents = @(Get-NeonAgents $dir $homeDir $processes)
  $allowed = @()
  foreach ($agent in $agents) {
    if (-not $thread.canStop -or -not $thread.completedMs -or -not $agent.Created -or
        $agent.Created.ToUniversalTime() -ge [DateTimeOffset]::FromUnixTimeMilliseconds([long]$thread.completedMs).UtcDateTime) {
      throw 'a Neon agent still uses this worktree and was not proven to belong to a completed run'
    }
    $bridges = @($processes | Where-Object { $_.ParentId -eq $agent.Id -and $_.Created -gt $agent.Created -and
      $_.Name -match '\A(?:T3 Code(?: \(Beta\))?|node)\.exe\z' -and
      $_.Line -match '\A(?:"[^"]+"|\S+)\s+"?[^"]+[\\/]server\.asar[\\/]apps[\\/]server[\\/]dist[\\/]bin\.mjs"?\s+"?acp-mcp-bridge"?\s*\z' })
    $allowed += $agent
    $allowed += $bridges
  }
  Assert-NoProcessUses $dir @($processes | Where-Object { $_ -notin $allowed })
  if ($stop -and $allowed.Count) {
    foreach ($entry in $allowed) {
      if ($entry.Name -ne 'agy.exe') {
        $remaining = Get-CommandLines
        if ($null -eq $remaining) { throw 'running processes could not be checked' }
        if (-not @($remaining | Where-Object { $_.Id -eq $entry.Id -and $_.Created -eq $entry.Created }).Count) { continue }
      }
      Stop-NeonProcess $entry $dir -Agent:($entry.Name -eq 'agy.exe')
    }
    $fresh = Get-CommandLines
    if (@(Get-NeonAgents $dir $homeDir $fresh).Count) { throw 'a Neon agent still uses this worktree' }
    Assert-NoProcessUses $dir $fresh
  }
  return $allowed.Count
}
function Get-NeonRemote($workspace, $branch, $pullRefs) {
  $origin = @(Read-CleanupGit @('-C',$workspace.FullName,'remote','get-url','origin'))
  if ($gitExit -ne 0 -or $origin.Count -ne 1 -or (-not $test -and
      $origin[0] -notmatch '\A(?:https://github\.com/|git@github\.com:)rcbailey12/voidsworn(?:\.git)?\z')) {
    throw 'Neon checkout has an unrecognized origin'
  }
  $words = @('-C',$workspace.FullName,'ls-remote','origin','refs/heads/main',"refs/heads/$branch") + @($pullRefs)
  $result = Invoke-BoundedMirrorGit $words 60 'Neon published refs' -NativeGit
  if ($result.Code -ne 0) { throw 'Neon origin refs could not be verified' }
  $refs = @{}
  foreach ($line in ("$($result.Lines -join "`n")" -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(refs/.+)\z') { $refs[$Matches[2]] = $Matches[1] }
  }
  return $refs
}
function Test-NeonCommitAvailable($workspace, $tip) {
  $null = Read-CleanupGit @('-C',$workspace.FullName,'cat-file','-e',"$tip^{commit}")
  if ($gitExit -ne 0) {
    if ($null -eq $script:neonFetched) { $script:neonFetched = @{} }
    if (-not $script:neonFetched.ContainsKey($tip)) {
      # A published tip newer than the clone's last fetch: bring its objects only, so no ref in the T3 clone changes.
      $result = Invoke-BoundedMirrorGit @('-C',$workspace.FullName,'fetch','--quiet','--no-tags','--no-write-fetch-head','origin',$tip) 120 'Neon published commit' -NativeGit
      $script:neonFetched[$tip] = $result.Code -eq 0
    }
    if (-not $script:neonFetched[$tip]) { return $false }
  }
  return $true
}
function Test-NeonAncestor($workspace, $commit, $tip) {
  if (-not $tip) { return $false }
  if ($commit -ceq $tip) { return $true }
  if (-not (Test-NeonCommitAvailable $workspace $tip)) { return $false }
  $null = Read-CleanupGit @('-C',$workspace.FullName,'merge-base','--is-ancestor',$commit,$tip)
  return $gitExit -eq 0
}
function Test-NeonMainContent($workspace, $head, $main) {
  if (-not (Test-NeonCommitAvailable $workspace $main)) { return $false }
  $base = @(Read-CleanupGit @('-C',$workspace.FullName,'merge-base','--all',$head,$main))
  if ($gitExit -ne 0 -or $base.Count -ne 1 -or $base[0] -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
  # Compare Git's quoted path keys, not names split on spaces or a textual patch. Git compares the blob bytes and mode,
  # with no filters. Deleted paths must still be absent on main, and a rename must match both the old and new path.
  $diff = @('-C',$workspace.FullName,'-c','core.quotePath=true','diff','--name-only','--no-renames',
    '--ignore-submodules=none','--no-ext-diff','--no-textconv')
  $changed = @(Read-CleanupGit ($diff + @($base[0],$head,'--')))
  if ($gitExit -ne 0) { return $false }
  if (-not $changed.Count) { return $true }
  $different = @(Read-CleanupGit ($diff + @($head,$main,'--')))
  if ($gitExit -ne 0) { return $false }
  $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($path in $changed) { $null = $paths.Add($path) }
  return -not $paths.Overlaps([string[]]$different)
}
function Get-NeonWorktrees($workspace) {
  $worktrees = @(Read-CleanupGit @('-C',$workspace.FullName,'-c','core.quotePath=false','worktree','list','--porcelain'))
  if ($gitExit -ne 0) { throw 'Git worktrees could not be read' }
  $registered = @{}
  foreach ($record in ((($worktrees -join "`n") + "`n") -split "`n`n")) {
    # Extra fields such as locked or prunable exclude a worktree from this list.
    if ($record.TrimEnd("`r", "`n") -cmatch '\Aworktree (.+)\nHEAD ([0-9a-f]{40})\nbranch refs/heads/(.+)\z') {
      $registered[[IO.Path]::GetFullPath($Matches[1]).TrimEnd('\', '/')] = @{ Head = $Matches[2]; Branch = $Matches[3] }
    }
  }
  return $registered
}
function Get-NeonPublishedRefs($workspace, $branch) {
  # Issue 3076: pushed is enough. Main, the branch on origin and every pull request head of the branch (a squash merge can
  # delete the branch) are the published tips; an open pull request no longer keeps the worktree.
  $pullRefs = @()
  try {
    $query = [uri]::EscapeDataString("rcbailey12:$branch")
    $pullRefs = @(foreach ($pr in @(Gh-Pages "pulls?state=all&head=$query&per_page=100")) {
      if ($pr.head.ref -ceq $branch -and $pr.head.repo.full_name -ceq 'rcbailey12/voidsworn' -and "$($pr.number)" -match '\A[1-9][0-9]*\z') {
        "refs/pull/$($pr.number)/head"
      }
    })
  } catch { Log "Neon pull requests not read for ${branch}; using origin branches only ($($_.Exception.Message))" }
  $remote = Get-NeonRemote $workspace $branch $pullRefs
  if (-not $remote['refs/heads/main']) { throw 'Neon origin main could not be verified' }
  return $remote
}
function Test-NeonPublished($workspace, $commit, $tips) {
  foreach ($tip in $tips) { if (Test-NeonAncestor $workspace $commit $tip) { return $true } }
  return $false
}
function Test-NeonManagedWorktreePath($full, $worktreeRoot) {
  # Issue 3435: T3 truncates sanitized branch stems to 23 chars (40 chars total with -<16 hex>),
  # and a worktree created under an earlier branch name (for example t3code/... or an un-suffixed
  # neon/issue-N) keeps its original folder leaf after branch rename. Require a direct child of
  # worktreeRoot whose leaf ends in a T3 hex suffix; git worktree list + exact branch match still gate removal.
  if (-not $full) { return $false }
  $rootPath = $worktreeRoot.FullName.TrimEnd('\', '/')
  if ((Split-Path -Parent $full) -ne $rootPath) { return $false }
  $leaf = Split-Path -Leaf $full
  return ($leaf -notmatch '\.\.' -and $leaf -cmatch '\A[A-Za-z0-9][A-Za-z0-9._,-]*-[0-9a-f]{8,32}\z')
}
function Test-NeonPlainIgnoredFile($dir, $path) {
  $file = Get-Item -LiteralPath (Join-Path $dir.FullName $path) -Force -ErrorAction SilentlyContinue
  if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $rootPath = $dir.FullName.TrimEnd('\', '/')
  for ($parent = $file.Directory; $parent -and $parent.FullName.TrimEnd('\', '/') -ne $rootPath; $parent = $parent.Parent) {
    Assert-PlainDirectory $parent
  }
  return ($null -ne $parent)
}
function Get-NeonHeadBlobs($dir, $head) {
  $entries = @(Read-CleanupGit @('-C',$dir.FullName,'-c','core.quotePath=false','ls-tree','-r',$head))
  if ($gitExit -ne 0 -or $gitStderr.Count) { throw 'HEAD tree blobs could not be read' }
  $blobs = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($entry in $entries) {
    if ($entry -cmatch '\A100(?:644|755) blob [0-9a-f]{40}\t(.+)\z') { $null = $blobs.Add($Matches[1]) }
  }
  return ,$blobs
}
function Get-NeonVerifiedStatus($dir, $workspace, $main, $head, [string[]]$statusWords) {
  $lines = @(Read-CleanupGit ($statusWords + '--ignored'))
  if ($gitExit -ne 0 -or $gitStderr.Count) { throw 'worktree status including ignored files could not be verified' }
  $headBlobs = $null
  foreach ($line in $lines) {
    if (-not $line.StartsWith('!! ')) { $line; continue }
    $path = $line.Substring(3)
    # Status also quotes spaces. Unwrap plain quotes, but keep escaped paths and directory entries.
    if ($path -match '\A"([^"\\]+)"\z') { $path = $Matches[1] }
    if ($path -match '\A[^"\\:\r\n]+(?<!/)\z' -and $path -notmatch '(?:\A|/)\.{1,2}(?:/|\z)') {
      if ($path -match '\Agodot/(?:gen|assets/ships)/') {
        # Issue 3435: Godot writes ignored .uid and .import sidecars beside tracked files under
        # godot/assets/ships/ (such as a4_props.gd.uid and previews/*.jpg.import). Prove a sidecar
        # only when it is a plain file whose base path is a regular blob in HEAD or verified remote main.
        # Keep godot/gen/ and all non-sidecar ship exports on the exact remote-main byte proof.
        if ($path -cmatch '\Agodot/assets/ships/.+\.(?:import|uid)\z' -and (Test-NeonPlainIgnoredFile $dir $path)) {
          $basePath = $path -creplace '\.(?:import|uid)\z', ''
          if ($null -eq $headBlobs) { $headBlobs = Get-NeonHeadBlobs $dir $head }
          if ($headBlobs.Contains($basePath)) { continue }
          if (Test-NeonCommitAvailable $workspace $main) {
            $baseEntry = @(Read-CleanupGit @('-C',$workspace.FullName,'--literal-pathspecs','ls-tree',$main,'--',$basePath))
            if ($gitExit -eq 0 -and $baseEntry.Count -eq 1 -and $baseEntry[0] -cmatch '\A100(?:644|755) blob [0-9a-f]{40}\t') { continue }
          }
        }
        # An ignore rule is not evidence that an export can be rebuilt. Only a same-path regular blob on the
        # verified remote main is a twin. The tools_live snapshot currently contains tools only, not ship assets.
        if (Test-NeonCommitAvailable $workspace $main) {
          $entry = @(Read-CleanupGit @('-C',$workspace.FullName,'--literal-pathspecs','ls-tree',$main,'--',$path))
          if ($gitExit -eq 0 -and $entry.Count -eq 1 -and $entry[0] -cmatch '\A100(?:644|755) blob ([0-9a-f]{40})\t') {
            $blob = $Matches[1]
            if (Test-NeonPlainIgnoredFile $dir $path) {
              $hash = @(Read-CleanupGit @('-C',$dir.FullName,'hash-object','--no-filters','--',$path))
              if ($gitExit -eq 0 -and $hash.Count -eq 1 -and $hash[0] -ceq $blob) { continue }
            }
          }
        }
      } elseif ($path -cmatch '\A(?:(.+)/)?__pycache__/([^/.]+)(?:\.cpython-[0-9]+(?:\.opt-[12])?)?\.pyc\z') {
        # Issue 3435: Python bytecode written by repo checks/tools is rebuildable only when it is a
        # plain file whose matching .py source is a regular blob in HEAD.
        $sourcePy = if ($Matches[1]) { "$($Matches[1])/$($Matches[2]).py" } else { "$($Matches[2]).py" }
        if (Test-NeonPlainIgnoredFile $dir $path) {
          if ($null -eq $headBlobs) { $headBlobs = Get-NeonHeadBlobs $dir $head }
          if ($headBlobs.Contains($sourcePy)) { continue }
        }
      } elseif ($path -match '\Agodot/(?:\.godot/.+|.+\.(?:import|uid))\z') { continue }
    }
    throw "unproven ignored file: $path"
  }
}
function Invoke-NeonIndexGit($index, [string[]]$words) {
  # A throwaway index, so the worktree's own index is never written.
  $before = $env:GIT_INDEX_FILE
  $env:GIT_INDEX_FILE = $index
  try { $lines = @(Read-CleanupGit (@('-c','core.longpaths=true') + $words)) }
  finally { if ($null -eq $before) { Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue } else { $env:GIT_INDEX_FILE = $before } }
  if ($gitExit -ne 0) { throw "Git $($words[2]) failed while saving Neon work" }
  return $lines
}
function Add-NeonUntrackedBytes($dir, $index, $paths) {
  foreach ($path in $paths) {
    # git add may run clean filters or change CRLF. Keep the raw bytes for new files that exist nowhere else.
    $file = Get-Item -LiteralPath (Join-Path $dir.FullName $path) -Force -ErrorAction Stop
    if ($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw 'untracked work is not a plain file'
    }
    $entry = @(Invoke-NeonIndexGit $index @('-C',$dir.FullName,'ls-files','--stage','--',":(literal)$path"))
    if ($entry.Count -ne 1 -or $entry[0] -cnotmatch '\A(100644|100755) [0-9a-f]{40} 0\t') {
      throw 'untracked file could not be verified in the patch index'
    }
    $mode = $Matches[1]
    $blob = @(Invoke-NeonIndexGit $index @('-C',$dir.FullName,'hash-object','--no-filters','-w','--',$path))
    if ($blob.Count -ne 1 -or $blob[0] -cnotmatch '\A[0-9a-f]{40}\z') { throw 'untracked file bytes could not be saved' }
    $null = Invoke-NeonIndexGit $index @('-C',$dir.FullName,'update-index','--cacheinfo',"$mode,$($blob[0]),$path")
  }
}
function Get-NeonContentTrees($dir, $head, $scratch) {
  # Byte-exact identity of a worktree's work (Artoo on PR 3090, 68673f23): the tree of the real staged index (read from a
  # copy, so the real index is never written) and the tree of every working file that is not ignored.
  $realIndex = @(Read-CleanupGit @('-C',$dir.FullName,'rev-parse','--path-format=absolute','--git-path','index'))
  if ($gitExit -ne 0 -or $realIndex.Count -ne 1 -or -not (Test-Path -LiteralPath $realIndex[0] -PathType Leaf)) { throw 'worktree index could not be found' }
  $staged = Join-Path $scratch 'staged.index'
  [IO.File]::Copy($realIndex[0], $staged)
  $stagedTree = @(Invoke-NeonIndexGit $staged @('-C',$dir.FullName,'write-tree'))[0]
  $working = Join-Path $scratch 'working.index'
  $null = Invoke-NeonIndexGit $working @('-C',$dir.FullName,'read-tree',$head)
  $encoding = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = $utf8
    $other = @((Invoke-NeonIndexGit $staged @('-C',$dir.FullName,'ls-files','--others','--exclude-standard','-z')) -join '')
    $paths = @($other[0] -split "`0" | Where-Object { $_ })
    $null = Invoke-NeonIndexGit $working @('-C',$dir.FullName,'-c','core.longpaths=true','add','-A','--','.')
    Add-NeonUntrackedBytes $dir $working $paths
  } finally { [Console]::OutputEncoding = $encoding }
  $workingTree = @(Invoke-NeonIndexGit $working @('-C',$dir.FullName,'write-tree'))[0]
  foreach ($tree in @($stagedTree, $workingTree)) { if ($tree -notmatch '\A[0-9a-f]{40,64}\z') { throw 'worktree content could not be read' } }
  return [pscustomobject]@{ Staged = $stagedTree; Working = $workingTree }
}
function Save-NeonTreePatch($dir, $head, $tree, $file, $scratch) {
  # A binary patch from HEAD to the tree, then a restore proof: applied to HEAD in a throwaway index it rebuilds that tree.
  $headTree = @(Read-CleanupGit @('-C',$dir.FullName,'rev-parse',"$head^{tree}"))[0]
  if ($gitExit -ne 0) { throw 'HEAD tree could not be read' }
  if ($tree -ceq $headTree) { return 0L }
  $null = Read-CleanupGit @('-C',$dir.FullName,'-c','diff.autoRefreshIndex=false','diff','--no-ext-diff','--no-textconv','--binary',
    '--full-index','--no-color','--no-relative','--src-prefix=a/','--dst-prefix=b/',"--output=$file",$headTree,$tree,'--')
  $saved = Get-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  if ($gitExit -ne 0 -or -not $saved -or -not $saved.Length) { throw 'a change patch could not be written' }
  $check = Join-Path $scratch 'check.index'
  $null = Invoke-NeonIndexGit $check @('-C',$dir.FullName,'read-tree',$head)
  $null = Invoke-NeonIndexGit $check @('-C',$dir.FullName,'apply','--cached',$file)
  $restored = @(Invoke-NeonIndexGit $check @('-C',$dir.FullName,'write-tree'))[0]
  if ($restored -cne $tree) { throw 'a saved change patch does not restore the same files' }
  return $saved.Length
}
function Save-NeonWork($dir, $branch, $head, $tips, $unpushed, $status, $dryRun) {
  # Issue 3076: unpushed commits as format-patch files; the staged versions (index.patch) and the working versions
  # (worktree.patch, new files included, ignored ones not) as binary patches from HEAD, each proven to restore the exact
  # tree. Returns the save folder and the trees, so the removal can check the same bytes are still there. The branch ref
  # also stays in the T3 clone after the worktree is removed.
  $saves = Join-Path $root 'board/saved_neon_patches'
  if ($dryRun) { return [pscustomobject]@{ Path = "$saves (dry run: not written)"; Trees = $null } }
  $parent = [IO.Directory]::CreateDirectory($saves)
  Assert-PlainDirectory $parent
  $staging = [IO.Directory]::CreateDirectory((Join-Path $parent.FullName ".saving-$([guid]::NewGuid().ToString('N'))"))
  $scratch = Join-Path $parent.FullName ".index-$([guid]::NewGuid().ToString('N'))"
  $null = [IO.Directory]::CreateDirectory($scratch)
  try {
    $not = @('--not') + @($tips)
    $commitCount = 0
    if ($unpushed.Count) {
      $commits = Join-Path $staging.FullName 'commits'
      $null = Read-CleanupGit (@('-C',$dir.FullName,'-c','core.longpaths=true','format-patch','--quiet','--binary','--full-index','--no-color','-o',$commits) + @($unpushed) + $not)
      if ($gitExit -ne 0) { throw 'unpushed commits could not be saved' }
      $count = @(Read-CleanupGit (@('-C',$dir.FullName,'rev-list','--count','--no-merges') + @($unpushed) + $not))
      $files = @(if ((Test-Path -LiteralPath $commits)) { [IO.Directory]::GetFiles($commits, '*.patch') })
      if ($gitExit -ne 0 -or "$($files.Count)" -cne "$($count[0])") { throw 'saved commit patches do not match the unpushed commits' }
      $commitCount = $files.Count
    }
    $trees = $null; $indexBytes = 0L; $workBytes = 0L
    if ($status.Count) {
      $trees = Get-NeonContentTrees $dir $head $scratch
      $indexBytes = Save-NeonTreePatch $dir $head $trees.Staged (Join-Path $staging.FullName 'index.patch') $scratch
      $workBytes = Save-NeonTreePatch $dir $head $trees.Working (Join-Path $staging.FullName 'worktree.patch') $scratch
    }
    Put (Join-Path $staging.FullName 'info.txt') ((@("worktree: $($dir.FullName)", "branch: $branch", "HEAD: $head",
      "staged tree: $(if ($trees) { $trees.Staged } else { 'HEAD' })", "working tree: $(if ($trees) { $trees.Working } else { 'HEAD' })",
      'restore: git checkout <HEAD>; git apply --index index.patch; then git diff --binary <staged tree> <working tree> | git apply',
      "  (or: git apply worktree.patch on HEAD for the working versions alone)",
      "published tips: $($tips -join ' ')", "unpushed commits: $($unpushed -join ' ')", 'git status:') + @($status) +
      @("saved (UTC): $([DateTime]::UtcNow.ToString('o'))")) -join "`n")
    # One folder per distinct state: a later run that finds the same work reuses it.
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
      $hashes = foreach ($file in ([IO.Directory]::GetFiles($staging.FullName, '*', 'AllDirectories') | Sort-Object)) {
        if ((Split-Path -Leaf $file) -ceq 'info.txt') { continue }
        [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($file))).Replace('-', '')
      }
      $key = [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes("$head`n$($hashes -join "`n")"))).Replace('-', '').Substring(0, 12).ToLowerInvariant()
    } finally { $sha.Dispose() }
    $final = Join-Path $parent.FullName "$($dir.Name)-$key"
    if (-not (Test-Path -LiteralPath $final)) {
      if (Cleanup-Paused) { throw 'PC pause is active' }
      [IO.Directory]::Move($staging.FullName, $final)
      Log "Neon work saved: $final ($commitCount commit patches, staged patch $indexBytes bytes, working patch $workBytes bytes)"
    }
    return [pscustomobject]@{ Path = $final; Trees = $trees }
  } finally {
    foreach ($leftover in @($staging.FullName, $scratch)) {
      if ((Test-Path -LiteralPath $leftover)) {
        try { Remove-Item -LiteralPath $leftover -Recurse -Force -ErrorAction Stop } catch { Log "Neon save scratch kept: $leftover" }
      }
    }
  }
}
function Assert-NeonWorkUnchanged($dir, $head, $trees) {
  # Immediately before a forced removal: the same staged and working bytes the save proved, not only the same status text.
  if (-not $trees) { return }
  $scratch = Join-Path $root "board/saved_neon_patches/.index-$([guid]::NewGuid().ToString('N'))"
  $null = [IO.Directory]::CreateDirectory($scratch)
  try {
    $now = Get-NeonContentTrees $dir $head $scratch
    if ($now.Staged -cne $trees.Staged -or $now.Working -cne $trees.Working) { throw 'worktree content changed after its save' }
  } finally {
    try { Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction Stop } catch { Log "Neon save scratch kept: $scratch" }
  }
}
function Assert-NeonStillIdle($thread, $workspace, $db, $now) {
  $full = [IO.Path]::GetFullPath($thread.path).TrimEnd('\', '/')
  $fresh = @(Get-NeonCandidates $workspace $db $now | Where-Object {
    [IO.Path]::GetFullPath($_.path).TrimEnd('\', '/') -eq $full -and $_.branch -ceq $thread.branch
  })
  if ($fresh.Count -ne 1 -or $fresh[0].keep -or $fresh[0].lastMs -ne $thread.lastMs -or
      $fresh[0].ids.Count -ne $thread.ids.Count -or @($thread.ids | Where-Object { $_ -notin $fresh[0].ids }).Count) {
    throw 'T3 thread is active or changed during cleanup proof'
  }
  return $fresh[0]
}
function Clear-IdleNeonThreadData($thread, $data, $workspace, $db, $now, $dryRun) {
  if (-not $thread.ids.Count) { return }
  $stateRead = $null
  try {
    Assert-NeonT3Closed
    if (-not $dryRun -and [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT) {
      # Keep the existing Windows writer exclusion for attachments, without blocking the worktree pass.
      $stateRead = [IO.File]::Open($db.FullName, 'Open', 'Read', 'Read')
    }
    if (-not $dryRun) { $null = Assert-NeonStillIdle $thread $workspace $db $now }
    Clear-NeonThreadData $thread $data $now $dryRun
  } catch { Log "Neon thread data kept: $($thread.path) ($($_.Exception.Message))" }
  finally { if ($stateRead) { $stateRead.Dispose() } }
}
function Clear-NeonThreadData($thread, $data, $now, $dryRun) {
  # The Board can relay a staged copy with relay_push.ps1 <neon-issue-N> <thread UUID folder> results.
  # Use the thread's delivery branch name (slash changed to hyphen), including any run suffix.
  $relayBranch = $thread.branch.Replace('/', '-')
  foreach ($id in $thread.ids) {
    if ($id -notmatch '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z') { continue }
    # Provider event logs are not backed up by the attachment relay and stay on disk.
    $rel = "attachments/$id"
    $relayLock = $null
    try {
      $parent = Get-Item -LiteralPath (Join-Path $data.FullName 'attachments') -Force -ErrorAction SilentlyContinue
      if (-not $parent) { continue }
      Assert-PlainDirectory $parent
      Assert-PlainDirectory $parent.Parent
      $item = Get-Item -LiteralPath (Join-Path $parent.FullName $id) -Force -ErrorAction SilentlyContinue
      if (-not $item -or (Get-BoardKeepReason $item.FullName)) { continue }
      Assert-PlainDirectory $item
      Assert-NoProcessUses $parent
      $stats = Measure-CleanupDirectory $item -Snapshot:(-not $dryRun)
      if ($stats.Latest -ge $now.AddDays(-1)) { continue }
      $relayMirror = Select-DirectRelayMirror $root $relayBranch $id
      if (-not $dryRun) { $relayLock = Open-CleanupLock ($relayMirror + '.lock') }
      # A published code branch does not back up T3 attachments. Require an exact copy of every file.
      Assert-DirectRelayProof $item $relayBranch $relayMirror $dryRun -RequireAllFiles
      Step-JanitorGpu
      if (Cleanup-Paused) { throw 'PC pause is active' }
      if (-not $dryRun) {
        Assert-CleanupSnapshot $item $stats
        $processes = Get-CommandLines
        Assert-NeonT3Closed $processes
        Assert-NoProcessUses $parent $processes
        if (Cleanup-Paused) { throw 'PC pause is active' }
        Remove-CleanupDirectory $item
      }
      Add-WouldFree $stats
      Log "Neon thread data $(if ($dryRun) { 'would remove' } else { 'removed' }): $($item.FullName)"
    } catch { Log "Neon thread data kept: $rel ($($_.Exception.Message))" }
    finally { if ($relayLock) { $relayLock.Dispose() } }
  }
}
function Clear-NeonThreads($now, $dryRun, $start, $limit) {
  $homeDir = Get-Item -LiteralPath (Join-Path $env:USERPROFILE '.t3') -Force -ErrorAction SilentlyContinue
  $workspace = Get-Item -LiteralPath (Join-Path $root 't3_neon') -Force -ErrorAction SilentlyContinue
  if (-not $homeDir -or -not $workspace) { return }
  try {
    foreach ($dir in @($homeDir, $workspace)) { Assert-PlainDirectory $dir }
    $data = Get-Item -LiteralPath (Join-Path $homeDir.FullName 'userdata') -Force
    Assert-PlainDirectory $data
    $managed = Join-Path $homeDir.FullName 'worktrees'
    Assert-PlainDirectory (Get-Item -LiteralPath $managed -Force)
    $worktreeRoot = Get-Item -LiteralPath (Join-Path $managed 't3_neon') -Force
    Assert-PlainDirectory $worktreeRoot
    $db = Get-Item -LiteralPath (Join-Path $data.FullName 'statev2.sqlite') -Force
    if ($db -isnot [IO.FileInfo] -or ($db.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'T3 state is not a plain file' }
    $threads = @(Get-NeonCandidates $workspace $db $now)
    if (-not $threads.Count) { return }
    $registered = Get-NeonWorktrees $workspace
    foreach ($thread in (Get-Rotated $threads @($threads | ForEach-Object { $_.path }) $start)) {
      if (Test-JanitorCap 'neon' $thread.path $limit) { break }
      Step-JanitorGpu
      try {
        $full = [IO.Path]::GetFullPath($thread.path).TrimEnd('\', '/')
        if (-not (Test-NeonManagedWorktreePath $full $worktreeRoot)) { throw 'not a managed Neon worktree path' }
        $keepReason = Get-BoardKeepReason $full
        if ($keepReason) { throw $keepReason }
        $dir = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
        if ($thread.keep) {
          if ($dir) { throw $thread.keep }
          continue
        }
        if ($dir) {
          Assert-PlainDirectory $dir
          $git = $registered[$full]
          if (-not $git -or $git.Branch -cne $thread.branch) { throw 'not the registered Neon branch or worktree is locked' }
          $agents = Confirm-NeonProcessClear $dir $homeDir (Get-CommandLines) $thread
          $stats = Measure-CleanupDirectory $dir -Checkout
          if ($stats.WorktreeLatest -ge $now.AddHours(-$neonIdleHours)) { throw "worktree files changed in the last $neonIdleHours hours" }
          $refs = Get-NeonPublishedRefs $workspace $thread.branch
          $publishedTips = @($refs.Values | Select-Object -Unique)
          $main = $refs['refs/heads/main']
          $proof = if ($refs["refs/heads/$($thread.branch)"] -ceq $git.Head) { 'GitHub branch tip matches HEAD' }
            elseif (Test-NeonMainContent $workspace $git.Head $main) { 'changed files match origin/main byte for byte' }
            elseif ($git.Head -cin $publishedTips) { 'GitHub pull ref matches HEAD' }
          $reflog = @(Read-CleanupGit @('-C',$full,'reflog','show','--format=%H','HEAD'))
          if ($gitExit -ne 0 -or @($reflog | Where-Object { $_ -notmatch '\A[0-9a-f]{40}\z' }).Count) { throw 'worktree history could not be read' }
          $unpushed = @(foreach ($commit in @($git.Head; $reflog) | Select-Object -Unique) {
            # Matching HEAD by content supersedes its on-branch history, not discarded commits in the reflog.
            if ($proof -eq 'changed files match origin/main byte for byte' -and (Test-NeonAncestor $workspace $commit $git.Head)) { continue }
            if (-not (Test-NeonPublished $workspace $commit $publishedTips)) { $commit }
          })
          $mergeCheck = @($unpushed)
          if ($proof -eq 'changed files match origin/main byte for byte') { $mergeCheck += $git.Head }
          if ($mergeCheck.Count) {
            # Artoo on 9287b2b5: format-patch skips merges, so a merge's own resolution has no saved copy. Such a worktree
            # (merge on the branch or in its reflog alone) stays and is listed; the Board decides by hand.
            $merges = @(Read-CleanupGit (@('-C',$full,'rev-list','--count','--merges') + $mergeCheck + @('--not') + @($publishedTips)))
            if ($gitExit -ne 0 -or "$($merges[0])" -cne '0') { throw 'an unpublished merge commit; kept for the Board, never removed' }
          }
          $index = @(Read-CleanupGit @('-C',$full,'ls-files','-v'))
          if ($gitExit -ne 0 -or @($index | Where-Object { $_ -cmatch '\A(?:S|[a-z]) ' }).Count) {
            throw 'worktree index could not prove that all tracked files are visible'
          }
          $statusWords = @('-C',$full,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignore-submodules=none')
          $status = @(Get-NeonVerifiedStatus $dir $workspace $main $git.Head $statusWords)
          $saved = ''; $save = $null
          if ($unpushed.Count -or $status.Count) {
            $save = Save-NeonWork $dir $thread.branch $git.Head $publishedTips $unpushed $status $dryRun
            $saved = $save.Path
          }
          if ($saved -or -not $proof) {
            $active = $stats.WorktreeLatest
            if ($thread.lastMs) {
              $threadActive = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$thread.lastMs).UtcDateTime
              if ($threadActive -gt $active) { $active = $threadActive }
            }
            if ($active -ge $now.AddHours(-$neonWorkHours)) {
              if ($saved) { throw "unpushed or changed work $(if ($dryRun) { 'would be saved' } else { 'saved' }) in $saved; the worktree goes after $neonWorkHours hours idle" }
              throw "HEAD does not match a GitHub tip or origin/main content; backed-up history goes after $neonWorkHours hours idle"
            }
          }
          if (Cleanup-Paused) { throw 'PC pause is active' }
          if (-not $dryRun) {
            Step-JanitorGpu
            $latest = (Get-NeonWorktrees $workspace)[$full]
            if (-not $latest -or $latest.Head -cne $git.Head -or $latest.Branch -cne $git.Branch) {
              throw 'worktree branch, HEAD or lock changed'
            }
            Assert-PlainDirectory (Get-Item -LiteralPath $full -Force)
            $again = @(Read-CleanupGit $statusWords)
            if ($gitExit -ne 0 -or ($again -join "`n") -cne ($status -join "`n")) { throw 'worktree changed during cleanup' }
            if ($status.Count) { Assert-NeonWorkUnchanged $dir $git.Head $save.Trees }
            if (Cleanup-Paused) { throw 'PC pause is active' }
            $fresh = Assert-NeonStillIdle $thread $workspace $db $now
            $stopped = Confirm-NeonProcessClear $dir $homeDir (Get-CommandLines) $fresh -Stop
            if ($stopped) {
              $null = Assert-NeonStillIdle $thread $workspace $db $now
              $current = (Get-NeonWorktrees $workspace)[$full]
              if (-not $current -or $current.Head -cne $git.Head -or $current.Branch -cne $git.Branch) {
                throw 'worktree branch, HEAD or lock changed'
              }
            }
            $again = @(Get-NeonVerifiedStatus $dir $workspace $main $git.Head $statusWords)
            if (($again -join "`n") -cne ($status -join "`n")) { throw 'worktree changed during cleanup' }
            if ($status.Count) { Assert-NeonWorkUnchanged $dir $git.Head $save.Trees }
            if (Cleanup-Paused) { throw 'PC pause is active' }
            $remove = @('-C',$workspace.FullName,'worktree','remove')
            if ($status.Count) { $remove += '--force' }
            $null = Read-CleanupGit ($remove + @('--',$full))
            if ($gitExit -ne 0 -or (Test-Path -LiteralPath $full)) { throw 'Git did not remove the worktree' }
          }
          Add-WouldFree $stats
          $note = if ($saved) { "work saved in $saved" } elseif ($proof) { $proof } else { 'history reachable from GitHub' }
          if ($dryRun -and $agents) { $note += "; would stop $agents completed-thread processes" }
          Log "Neon worktree $(if ($dryRun) { 'would remove' } else { 'removed' }): $full ($(Format-CleanupSize $stats); $note)"
        }
        Clear-IdleNeonThreadData $thread $data $workspace $db $now $dryRun
      } catch { Log "Neon kept: $($thread.path) ($($_.Exception.Message))" }
    }
  } catch { Log "Neon pass kept: $($_.Exception.Message)" }
}
