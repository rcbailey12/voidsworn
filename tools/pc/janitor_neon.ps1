# R455. Only registered Neon worktrees with recoverable work, and their exact per-thread artifacts.
# Issue 3076 / 3475: T3 stays open while Neon works, so a finished clean worktree goes with T3 open once idle 3 hours
# and its HEAD is reachable from any GitHub branch or PR head (including relay-2 picture clones and rebuildable caches).
# Unpushed or changed work is saved as patches in board\saved_neon_patches first and goes after a day idle (a Neon quota
# wait can last 5 hours). A stale "T3 thread is active" record with no live process holding the folder and no write in
# 3 hours counts as idle for clean, pushed worktrees.
# Issue 4359: worktrees on opus/*, t3/*, work/* and any other neon/* branch go as well, on stricter terms: clean, HEAD and
# every commit in its reflog on GitHub, idle, and no live process at all. Files that match origin/main are no proof there.
# Nothing of theirs is saved and forced away, no process of theirs is stopped, and an active T3 record always keeps them.
$neonIdleHours = 3
$neonWorkHours = 24
$neonOwnBranch = '\Aneon/(?:issue-[1-9][0-9]*(?:-[\w-]+)?|review-[\w-]+)\z'
$t3AgentBranch = '\A(?:neon|opus|t3|work)/\w[\w./-]*\z'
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
function Initialize-NeonAgentDirectory {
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
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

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

    public static string TryGetByPid(int pid) {
        if (IntPtr.Size != 8 || pid <= 4) return null;
        IntPtr h = OpenProcess(0x1010, false, pid); // PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ
        if (h == IntPtr.Zero) return null;
        try {
            bool wow64;
            if (!IsWow64Process(h, out wow64) || wow64) return null;
            int used;
            byte[] info = new byte[48];
            if (NtQueryInformationProcess(h, 0, info, info.Length, out used) != 0 || used != info.Length) return null;
            long peb = BitConverter.ToInt64(info, 8);
            byte[] paramBuf = new byte[8];
            IntPtr read;
            if (peb <= 0 || !ReadProcessMemory(h, new IntPtr(peb + 0x20), paramBuf, 8, out read) || read.ToInt64() != 8) return null;
            long parameters = BitConverter.ToInt64(paramBuf, 0);
            byte[] dirBuf = new byte[16];
            if (parameters <= 0 || !ReadProcessMemory(h, new IntPtr(parameters + 0x38), dirBuf, 16, out read) || read.ToInt64() != 16) return null;
            int length = BitConverter.ToUInt16(dirBuf, 0);
            int maxLen = BitConverter.ToUInt16(dirBuf, 2);
            if (length == 0 || length % 2 != 0 || length > maxLen) return null;
            long strPtr = BitConverter.ToInt64(dirBuf, 8);
            byte[] strBuf = new byte[length];
            if (strPtr <= 0 || !ReadProcessMemory(h, new IntPtr(strPtr), strBuf, length, out read) || read.ToInt64() != length) return null;
            return Encoding.Unicode.GetString(strBuf);
        } catch {
            return null;
        } finally {
            CloseHandle(h);
        }
    }
}
'@
  }
}
function Get-NeonProcessDirectory($entry) {
  Initialize-NeonAgentDirectory
  $process = Get-NeonProcessHandle $entry
  try { return [NeonAgentDirectory]::Get($process.Handle) }
  finally { $process.Dispose() }
}
function Get-NeonLiveProcessCwds([switch]$fresh) {
  if (-not $fresh -and $null -ne $script:neonProcessCwds) { return ,$script:neonProcessCwds }
  $rows = [Collections.Generic.List[object]]::new()
  if ([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and [IntPtr]::Size -eq 8) {
    Initialize-NeonAgentDirectory
    foreach ($proc in [Diagnostics.Process]::GetProcesses()) {
      try {
        if ($proc.Id -le 4 -or $proc.Id -eq $PID) { continue }
        $cwd = [NeonAgentDirectory]::TryGetByPid($proc.Id)
        if (-not $cwd) { continue }
        $createdUtc = $null
        try { $createdUtc = $proc.StartTime.ToFileTimeUtc() } catch { }
        $rows.Add([pscustomobject]@{
          Id = $proc.Id
          Name = $proc.ProcessName
          Cwd = [IO.Path]::GetFullPath($cwd).TrimEnd('\', '/')
          CreatedUtc = $createdUtc
        })
      } catch { }
      finally { $proc.Dispose() }
    }
  }
  $arr = $rows.ToArray()
  if (-not $fresh) { $script:neonProcessCwds = $arr }
  return ,$arr
}
function Assert-NoProcessHoldsDir($dir, $processes, $allowed = @(), [switch]$fresh) {
  if ($null -eq $processes) { throw 'running processes could not be checked' }
  $target = $dir.FullName.TrimEnd('\', '/')
  $prefix = $target + [IO.Path]::DirectorySeparatorChar
  foreach ($p in $processes) {
    if ($p -in $allowed) { continue }
    if ($p.PSObject.Properties['Cwd'] -and $p.Cwd) {
      $cwd = [IO.Path]::GetFullPath([string]$p.Cwd).TrimEnd('\', '/')
      if ($cwd -ieq $target -or $cwd.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "a running process holds this folder (process $($p.Id) $($p.Name))"
      }
    }
  }
  foreach ($live in (Get-NeonLiveProcessCwds -Fresh:$fresh)) {
    if ($live.Cwd -ine $target -and -not $live.Cwd.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $isAllowed = $false
    foreach ($a in $allowed) {
      if ($a -and $a.Id -eq $live.Id -and $a.Created -and $null -ne $live.CreatedUtc -and
          [Math]::Abs($live.CreatedUtc - $a.Created.ToFileTimeUtc()) -le 10000000) {
        $isAllowed = $true; break
      }
    }
    if (-not $isAllowed) {
      throw "a running process holds this folder (process $($live.Id) $($live.Name))"
    }
  }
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
function Confirm-NeonProcessClear($dir, $homeDir, $processes, $thread, [switch]$stop, [switch]$fresh) {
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
  Assert-NoProcessHoldsDir $dir $processes $allowed -Fresh:$fresh
  if ($stop -and $allowed.Count) {
    foreach ($entry in $allowed) {
      if ($entry.Name -ne 'agy.exe') {
        $remaining = Get-CommandLines
        if ($null -eq $remaining) { throw 'running processes could not be checked' }
        if (-not @($remaining | Where-Object { $_.Id -eq $entry.Id -and $_.Created -eq $entry.Created }).Count) { continue }
      }
      Stop-NeonProcess $entry $dir -Agent:($entry.Name -eq 'agy.exe')
    }
    $freshList = Get-CommandLines
    if (@(Get-NeonAgents $dir $homeDir $freshList).Count) { throw 'a Neon agent still uses this worktree' }
    Assert-NoProcessUses $dir $freshList
    Assert-NoProcessHoldsDir $dir $freshList @() -Fresh
  }
  return $allowed.Count
}
function Test-NeonCommitAvailable($workspace, $tip, $refName = '') {
  $null = Read-CleanupGit @('-C',$workspace.FullName,'cat-file','-e',"$tip^{commit}")
  if ($gitExit -ne 0) {
    if ($null -eq $script:neonFetched) { $script:neonFetched = @{} }
    if (-not $script:neonFetched.ContainsKey($tip)) {
      # A published tip newer than the clone's last fetch: bring its objects only, so no ref in the T3 clone changes.
      $spec = if ($refName) { $refName } else { $tip }
      $result = Invoke-BoundedMirrorGit @('-C',$workspace.FullName,'fetch','--quiet','--no-tags','--no-write-fetch-head','origin',$spec) 120 'Neon published commit' -NativeGit
      if ($result.Code -eq 0) {
        $null = Read-CleanupGit @('-C',$workspace.FullName,'cat-file','-e',"$tip^{commit}")
        $script:neonFetched[$tip] = ($gitExit -eq 0)
      } else {
        $script:neonFetched[$tip] = $false
      }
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
function Test-NeonAncestorOfAny($workspace, $commit, $tips) {
  if (-not $tips -or -not $tips.Count) { return $false }
  $stdin = [Collections.Generic.List[string]]::new($tips.Count + 1)
  $stdin.Add($commit)
  foreach ($tip in $tips) {
    if ($tip -ceq $commit) { return $true }
    $stdin.Add("^$tip")
  }
  $out = @(Salvage-Git @('-C',$workspace.FullName,'rev-list','--max-count=1','--stdin') $stdin.ToArray() | Where-Object { $_ -cmatch '\A[0-9a-f]{40}\z' })
  return ($out.Count -eq 0)
}
function Get-NeonOriginState($workspace) {
  # Issue 3475: read all GitHub branch and open/closed PR heads once per pass so any commit reachable from any
  # GitHub branch or PR head (not only an exact tip matching the local branch name) proves the worktree is published.
  if ($null -ne $script:neonOriginState -and $script:neonOriginState.Workspace -ceq $workspace.FullName) {
    return $script:neonOriginState
  }
  $origin = @(Read-CleanupGit @('-C',$workspace.FullName,'remote','get-url','origin'))
  if ($gitExit -ne 0 -or $origin.Count -ne 1 -or (-not $test -and
      $origin[0] -notmatch '\A(?:https://github\.com/|git@github\.com:)rcbailey12/voidsworn(?:\.git)?\z')) {
    throw 'Neon checkout has an unrecognized origin'
  }
  $result = Invoke-BoundedMirrorGit @('-C',$workspace.FullName,'ls-remote','origin','refs/heads/*','refs/pull/*/head') 60 'Neon published refs' -NativeGit
  if ($result.Code -ne 0) { throw 'Neon origin refs could not be verified' }
  $refs = @{}
  $headRefs = @{}
  $pullRefs = @{}
  $tipSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($line in ("$($result.Lines -join "`n")" -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(refs/(?:heads/.+|pull/[1-9][0-9]*/head))\z') {
      $sha = $Matches[1]; $ref = $Matches[2]
      $refs[$ref] = $sha
      $null = $tipSet.Add($sha)
      if ($ref.StartsWith('refs/heads/', [StringComparison]::Ordinal)) { $headRefs[$ref] = $sha }
      else { $pullRefs[$ref] = $sha }
    }
  }
  $main = $refs['refs/heads/main']
  if (-not $main) { throw 'Neon origin main could not be verified' }
  $localTips = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $allTips = [string[]]@($tipSet)
  if ($allTips.Count) {
    $checked = @(Salvage-Git @('-C',$workspace.FullName,'cat-file','--batch-check=%(objectname) %(objecttype)') $allTips)
    foreach ($line in $checked) {
      if ($line -cmatch '\A([0-9a-f]{40}) commit\z') { $null = $localTips.Add($Matches[1]) }
    }
  }
  if (-not $localTips.Contains($main) -and (Test-NeonCommitAvailable $workspace $main 'refs/heads/main')) {
    $null = $localTips.Add($main)
  }
  $state = [pscustomobject]@{
    Workspace = $workspace.FullName
    Refs = $refs
    HeadRefs = $headRefs
    PullRefs = $pullRefs
    TipSet = $tipSet
    LocalTips = $localTips
    PublishedCommits = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    Main = $main
    FetchedBranches = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    FetchedAllHeads = $false
  }
  $script:neonOriginState = $state
  return $state
}
function Import-NeonCandidateRefs($workspace, $originState, $refNames) {
  $toFetch = [Collections.Generic.List[string]]::new()
  $expected = [Collections.Generic.List[object]]::new()
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($refName in $refNames) {
    $sha = $originState.Refs[$refName]
    if (-not $sha -or $originState.LocalTips.Contains($sha) -or -not $seen.Add($refName)) { continue }
    $toFetch.Add($refName)
    $expected.Add(@{ Ref = $refName; Sha = $sha })
  }
  $added = [Collections.Generic.List[string]]::new()
  if (-not $toFetch.Count) { return ,$added }
  for ($i = 0; $i -lt $toFetch.Count; $i += 32) {
    $chunk = @($toFetch.GetRange($i, [Math]::Min(32, $toFetch.Count - $i)))
    $res = Invoke-BoundedMirrorGit (@('-C',$workspace.FullName,'fetch','--quiet','--no-tags','--no-write-fetch-head','origin') + $chunk) 120 'Neon published refs fetch' -NativeGit
    if ($res.Code -ne 0) {
      foreach ($r in $chunk) {
        $s = $originState.Refs[$r]
        if (Test-NeonCommitAvailable $workspace $s $r) {
          if ($originState.LocalTips.Add($s)) { $added.Add($s) }
        }
      }
      continue
    }
    foreach ($r in $chunk) {
      $s = $originState.Refs[$r]
      $null = Read-CleanupGit @('-C',$workspace.FullName,'cat-file','-e',"$s^{commit}")
      if ($gitExit -eq 0 -and $originState.LocalTips.Add($s)) { $added.Add($s) }
    }
  }
  return ,$added
}
function Test-NeonPublished($workspace, $commit, $originState, $branch = '') {
  if ($originState.TipSet.Contains($commit) -or $originState.PublishedCommits.Contains($commit)) { return $true }
  if (Test-NeonAncestorOfAny $workspace $commit $originState.LocalTips) {
    $null = $originState.PublishedCommits.Add($commit)
    return $true
  }
  # Fetch branch-related remote refs (including base issue branch and PR heads) if not yet in workspace objects.
  if ($branch -and $originState.FetchedBranches.Add($branch)) {
    $candidates = [Collections.Generic.List[string]]::new()
    $branchQuery = [Collections.Generic.List[string]]::new()
    $branchQuery.Add($branch)
    if ($originState.Refs.ContainsKey("refs/heads/$branch")) { $candidates.Add("refs/heads/$branch") }
    if ($branch -cmatch '\A((?:neon|opus|t3|work)/issue-([1-9][0-9]*))(?:-|\z)') {
      $baseBranch = $Matches[1]
      $issueNum = $Matches[2]
      if ($baseBranch -cne $branch) {
        $branchQuery.Add($baseBranch)
        if ($originState.Refs.ContainsKey("refs/heads/$baseBranch")) { $candidates.Add("refs/heads/$baseBranch") }
      }
      $issuePattern = "(?i)(?:^|[/_-])issue-$issueNum(?![0-9])"
      foreach ($refName in $originState.HeadRefs.Keys) {
        if ($refName -match $issuePattern) { $candidates.Add($refName) }
      }
    }
    $hasUnfetchedPullRefs = $false
    foreach ($prSha in $originState.PullRefs.Values) {
      if (-not $originState.LocalTips.Contains($prSha)) { $hasUnfetchedPullRefs = $true; break }
    }
    if ($hasUnfetchedPullRefs) {
      foreach ($qBranch in $branchQuery) {
        try {
          $query = [uri]::EscapeDataString("rcbailey12:$qBranch")
          foreach ($pr in @(Gh-Pages "pulls?state=all&head=$query&per_page=100")) {
            if ($pr.head -and $pr.head.ref -ceq $qBranch -and $pr.head.repo -and $pr.head.repo.full_name -ceq 'rcbailey12/voidsworn' -and "$($pr.number)" -match '\A[1-9][0-9]*\z') {
              $prRef = "refs/pull/$($pr.number)/head"
              if ($originState.Refs.ContainsKey($prRef)) { $candidates.Add($prRef) }
            }
          }
        } catch { Log "Neon pull requests not read for ${qBranch}; using origin ls-remote refs ($($_.Exception.Message))" }
      }
    }
    $added = Import-NeonCandidateRefs $workspace $originState $candidates
    if ($added.Count -and (Test-NeonAncestorOfAny $workspace $commit $added)) {
      $null = $originState.PublishedCommits.Add($commit)
      return $true
    }
  }
  # Also fetch remaining missing GitHub branch heads (bounded) so commits merged into any other branch are found.
  if (-not $originState.FetchedAllHeads) {
    $originState.FetchedAllHeads = $true
    $missingHeads = [Collections.Generic.List[string]]::new()
    $cappedHeads = $false
    foreach ($refName in $originState.HeadRefs.Keys) {
      if (-not $originState.LocalTips.Contains($originState.HeadRefs[$refName])) {
        if ($missingHeads.Count -ge 64) { $cappedHeads = $true; break }
        $missingHeads.Add($refName)
      }
    }
    if ($cappedHeads) {
      Log 'Neon published-ref fallback fetch hit the 64-branch cap; remaining uncached branch heads stay unproved (kept safely)'
    }
    if ($missingHeads.Count) {
      $added = Import-NeonCandidateRefs $workspace $originState $missingHeads
      if ($added.Count -and (Test-NeonAncestorOfAny $workspace $commit $added)) {
        $null = $originState.PublishedCommits.Add($commit)
        return $true
      }
    }
  }
  return $false
}
function Test-NeonMainContent($workspace, $head, $main) {
  if (-not (Test-NeonCommitAvailable $workspace $main 'refs/heads/main')) { return $false }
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
function Get-NeonRelay2Url {
  if ($test) {
    if (-not $env:PC_TEST_RELAY2_SOURCE) { throw 'fixture relay-2 origin is not set; no live network' }
    return $env:PC_TEST_RELAY2_SOURCE
  }
  return 'https://github.com/rcbailey12/voidsworn-relay-2'
}
function Test-NeonRelay2OriginUrl($url) {
  if (-not $url) { return $false }
  $trimmed = $url.Trim()
  if ($test) {
    if (-not $env:PC_TEST_RELAY2_SOURCE) { return $false }
    $expected = $env:PC_TEST_RELAY2_SOURCE.Trim()
    if ($trimmed -eq $expected) { return $true }
    try {
      $normGot = if ($trimmed -match '\Afile:///') { ([Uri]$trimmed).LocalPath } else { $trimmed }
      $normExp = if ($expected -match '\Afile:///') { ([Uri]$expected).LocalPath } else { $expected }
      return ([IO.Path]::GetFullPath($normGot).TrimEnd('\', '/') -ieq [IO.Path]::GetFullPath($normExp).TrimEnd('\', '/'))
    } catch { return $false }
  }
  return ($trimmed -match '\A(?:https://github\.com/|git@github\.com:)rcbailey12/voidsworn-relay-2(?:\.git)?\z')
}
function Get-NeonRelay2Refs {
  if ($null -ne $script:neonRelay2Refs) { return $script:neonRelay2Refs }
  $url = Get-NeonRelay2Url
  $result = Invoke-BoundedMirrorGit @('ls-remote','--heads',$url) 60 'Neon relay-2 refs' -NativeGit
  if ($result.Code -ne 0) { throw 'voidsworn-relay-2 refs could not be verified' }
  $byRef = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  $tipSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($line in ("$($result.Lines -join "`n")" -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(refs/heads/.+)\z') {
      $byRef[$Matches[2]] = $Matches[1]
      $null = $tipSet.Add($Matches[1])
    }
  }
  $script:neonRelay2Refs = @{ ByRef = $byRef; TipSet = $tipSet }
  return $script:neonRelay2Refs
}
function Get-NeonRelay2Tags {
  if ($null -ne $script:neonRelay2Tags) { return $script:neonRelay2Tags }
  $url = Get-NeonRelay2Url
  $result = Invoke-BoundedMirrorGit @('ls-remote','--tags',$url) 60 'Neon relay-2 tags' -NativeGit
  if ($result.Code -ne 0) { throw 'voidsworn-relay-2 tags could not be verified' }
  $byRef = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
  foreach ($line in ("$($result.Lines -join "`n")" -split "`r?`n")) {
    if ($line -cmatch '\A([0-9a-f]{40})\t(refs/tags/.+)\z') {
      $refName = $Matches[2]
      if (-not $refName.EndsWith('^{}', [StringComparison]::Ordinal)) {
        $byRef[$refName] = $Matches[1]
      }
    }
  }
  $script:neonRelay2Tags = $byRef
  return $script:neonRelay2Tags
}
function Get-NeonRelayCloneOriginShas($cloneDir, $relay2Refs, $cloneCache) {
  if ($null -ne $cloneCache -and $cloneCache.ContainsKey('OriginShas')) {
    return ,$cloneCache['OriginShas']
  }
  $verified = [Collections.Generic.List[string]]::new()
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $cloneRemoteRefs = @(Read-CleanupGit @('-C',$cloneDir,'for-each-ref','--format=%(objectname) %(refname)','refs/remotes/origin/'))
  if ($gitExit -eq 0) {
    foreach ($entry in $cloneRemoteRefs) {
      if ($entry -cmatch '\A([0-9a-f]{40}) refs/remotes/origin/(.+)\z') {
        $rSha = $Matches[1]; $rBranch = "refs/heads/$($Matches[2])"
        if ($relay2Refs.ByRef.ContainsKey($rBranch) -and $relay2Refs.ByRef[$rBranch] -ceq $rSha -and $seen.Add($rSha)) {
          $verified.Add($rSha)
        }
      }
    }
  }
  $arr = $verified.ToArray()
  if ($null -ne $cloneCache) { $cloneCache['OriginShas'] = $arr }
  return ,$arr
}
function Get-NeonRelay2MirrorShas($relay2Mirror, $relay2Refs) {
  if ($null -ne $script:neonRelay2MirrorShas) { return ,$script:neonRelay2MirrorShas }
  $verified = [Collections.Generic.List[string]]::new()
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $mirrorRefs = @(Read-CleanupGit @('--git-dir',$relay2Mirror,'for-each-ref','--format=%(objectname) %(refname)','refs/heads/'))
  if ($gitExit -eq 0) {
    foreach ($entry in $mirrorRefs) {
      if ($entry -cmatch '\A([0-9a-f]{40}) (refs/heads/.+)\z' -and
          $relay2Refs.ByRef.ContainsKey($Matches[2]) -and $relay2Refs.ByRef[$Matches[2]] -ceq $Matches[1] -and
          $seen.Add($Matches[1])) {
        $verified.Add($Matches[1])
      }
    }
  }
  $script:neonRelay2MirrorShas = $verified.ToArray()
  return ,$script:neonRelay2MirrorShas
}
function Test-NeonRelay2Commit($cloneDir, $sha, $relay2Refs, $cloneCache = $null) {
  if (-not $sha -or $sha -cnotmatch '\A[0-9a-f]{40}\z') { return $false }
  if ($relay2Refs.TipSet.Contains($sha)) { return $true }
  foreach ($rSha in (Get-NeonRelayCloneOriginShas $cloneDir $relay2Refs $cloneCache)) {
    $null = Read-CleanupGit @('-C',$cloneDir,'merge-base','--is-ancestor',$sha,$rSha)
    if ($gitExit -eq 0) { return $true }
  }
  $relay2Mirror = Join-Path $root 'relay2-mirror.git'
  if ((Test-Path -LiteralPath (Join-Path $relay2Mirror 'HEAD') -PathType Leaf)) {
    $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'cat-file','-e',"$sha^{commit}")
    if ($gitExit -eq 0) {
      foreach ($mSha in (Get-NeonRelay2MirrorShas $relay2Mirror $relay2Refs)) {
        $null = Read-CleanupGit @('--git-dir',$relay2Mirror,'merge-base','--is-ancestor',$sha,$mSha)
        if ($gitExit -eq 0) { return $true }
      }
    }
  }
  return $false
}
function Assert-NeonRelay2Reflog($cloneDir, $relPath, $relay2Refs, $cloneCache = $null) {
  $reflog = @(Read-CleanupGit @('-C',$cloneDir,'reflog','show','--format=%H','HEAD'))
  if ($gitExit -ne 0 -or -not $reflog.Count -or @($reflog | Where-Object { $_ -cnotmatch '\A[0-9a-f]{40}\z' }).Count) {
    throw "unproven ignored file: $relPath (relay clone HEAD reflog could not be read)"
  }
  foreach ($rSha in ($reflog | Select-Object -Unique)) {
    if (-not (Test-NeonRelay2Commit $cloneDir $rSha $relay2Refs $cloneCache)) {
      throw "unproven ignored file: $relPath (relay clone HEAD reflog commit $rSha is not on voidsworn-relay-2)"
    }
  }
}
function Read-NeonRelayCloneRefs($cloneDir, $relPath, $relay2Refs, $cloneCache) {
  $lines = @(Read-CleanupGit @('-C',$cloneDir,'for-each-ref','--format=%(refname) %(objecttype) %(objectname)'))
  if ($gitExit -ne 0) {
    throw "unproven ignored file: $relPath (relay clone refs could not be read)"
  }
  $localBranches = [Collections.Generic.List[string]]::new()
  $tagLines = [Collections.Generic.List[string]]::new()
  $originShas = [Collections.Generic.List[string]]::new()
  $seenOrigin = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  foreach ($line in $lines) {
    if (-not $line) { continue }
    if ($line -cnotmatch '\A(refs/\S+) (commit|tag|tree|blob) ([0-9a-f]{40})\z') {
      throw "unproven ignored file: $relPath (relay clone ref entry could not be parsed: $line)"
    }
    $refName = $Matches[1]; $objType = $Matches[2]; $objSha = $Matches[3]
    if ($refName.StartsWith('refs/heads/', [StringComparison]::Ordinal)) {
      if ($objType -cne 'commit') {
        throw "unproven ignored file: $relPath (relay clone branch $refName has unsupported object type $objType)"
      }
      $localBranches.Add($objSha)
    } elseif ($refName.StartsWith('refs/tags/', [StringComparison]::Ordinal)) {
      $tagLines.Add($line)
    } elseif ($refName.StartsWith('refs/remotes/origin/', [StringComparison]::Ordinal)) {
      $rBranch = "refs/heads/$($refName.Substring('refs/remotes/origin/'.Length))"
      if ($objType -ceq 'commit' -and $relay2Refs.ByRef.ContainsKey($rBranch) -and $relay2Refs.ByRef[$rBranch] -ceq $objSha -and $seenOrigin.Add($objSha)) {
        $originShas.Add($objSha)
      }
    } elseif ($refName -ceq 'refs/stash') {
      continue
    } else {
      throw "unproven ignored file: $relPath (relay clone has unproven ref $refName)"
    }
  }
  if ($null -ne $cloneCache) {
    $cloneCache['OriginShas'] = $originShas.ToArray()
    $cloneCache['TagLines'] = $tagLines.ToArray()
  }
  return [pscustomobject]@{
    LocalBranches = $localBranches.ToArray()
    TagLines = $tagLines.ToArray()
  }
}
function Assert-NeonRelay2Tags($cloneDir, $relPath, $relay2Refs, $cloneCache = $null) {
  $tagLines = if ($null -ne $cloneCache -and $cloneCache.ContainsKey('TagLines')) {
    @($cloneCache['TagLines'])
  } else {
    $out = @(Read-CleanupGit @('-C',$cloneDir,'for-each-ref','--format=%(refname) %(objecttype) %(objectname)','refs/tags'))
    if ($gitExit -ne 0) {
      throw "unproven ignored file: $relPath (relay clone tags could not be read)"
    }
    $out
  }
  foreach ($line in $tagLines) {
    if (-not $line) { continue }
    if ($line -cnotmatch '\A(refs/tags/\S+) (commit|tag|tree|blob) ([0-9a-f]{40})\z') {
      throw "unproven ignored file: $relPath (relay clone tag entry could not be parsed: $line)"
    }
    $tagRef = $Matches[1]; $objType = $Matches[2]; $objSha = $Matches[3]
    if ($objType -ceq 'commit') {
      if (-not (Test-NeonRelay2Commit $cloneDir $objSha $relay2Refs $cloneCache)) {
        throw "unproven ignored file: $relPath (relay clone tag $tagRef ($objSha) is not on voidsworn-relay-2)"
      }
    } elseif ($objType -ceq 'tag') {
      $relay2Tags = Get-NeonRelay2Tags
      if (-not $relay2Tags.ContainsKey($tagRef) -or $relay2Tags[$tagRef] -cne $objSha) {
        throw "unproven ignored file: $relPath (relay clone annotated tag $tagRef ($objSha) is not on voidsworn-relay-2)"
      }
    } else {
      throw "unproven ignored file: $relPath (relay clone tag $tagRef has unsupported object type $objType)"
    }
  }
}
function Assert-NeonRelay2OtherRefs($cloneDir, $relPath) {
  $allRefs = @(Read-CleanupGit @('-C',$cloneDir,'for-each-ref','--format=%(refname)'))
  if ($gitExit -ne 0) {
    throw "unproven ignored file: $relPath (relay clone refs could not be read)"
  }
  foreach ($ref in $allRefs) {
    if (-not $ref) { continue }
    if ($ref.StartsWith('refs/heads/', [StringComparison]::Ordinal) -or
        $ref.StartsWith('refs/tags/', [StringComparison]::Ordinal) -or
        $ref.StartsWith('refs/remotes/origin/', [StringComparison]::Ordinal) -or
        $ref -ceq 'refs/stash') {
      continue
    }
    throw "unproven ignored file: $relPath (relay clone has unproven ref $ref)"
  }
}
function Assert-NeonVisibleIndex($repoDir, $errorMessage) {
  $index = @(Read-CleanupGit @('-C',$repoDir,'-c','core.quotePath=false','ls-files','-v'))
  if ($gitExit -ne 0 -or $gitStderr.Count -or @($index | Where-Object { $_ -cmatch '\A(?:S|[a-z]) ' }).Count) {
    throw $errorMessage
  }
}
function Assert-NeonRelay2Worktrees($item, $rootPath, $relPath, $relay2Refs, $cloneCache = $null, $verifiedRelayRoots = $null) {
  $wtLines = @(Read-CleanupGit @('-C',$item.FullName,'-c','core.quotePath=false','worktree','list','--porcelain'))
  if ($gitExit -ne 0) { throw "unproven ignored file: $relPath (relay worktrees could not be read)" }
  $itemPath = $item.FullName.TrimEnd('\', '/')
  foreach ($rec in ((($wtLines -join "`n") + "`n") -split "`n`n")) {
    $trimmed = $rec.TrimEnd("`r", "`n")
    if (-not $trimmed) { continue }
    if ($trimmed -notmatch '\Aworktree (.+)') { throw "unproven ignored file: $relPath (unrecognized relay worktree entry)" }
    $wtPath = [IO.Path]::GetFullPath($Matches[1]).TrimEnd('\', '/')
    if ($wtPath -ieq $itemPath) { continue }
    if (-not $wtPath.StartsWith($rootPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
      throw "unproven ignored file: $relPath (relay repo owns a worktree outside this Neon worktree)"
    }
    if ($trimmed -cmatch '(?m)^prunable\b' -or -not (Test-Path -LiteralPath $wtPath -PathType Container)) {
      throw "unproven ignored file: $relPath (linked relay worktree is missing or prunable)"
    }
    $wtDirItem = Get-Item -LiteralPath $wtPath -Force -ErrorAction SilentlyContinue
    if ($wtDirItem -isnot [IO.DirectoryInfo] -or ($wtDirItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "unproven ignored file: $relPath (linked relay worktree is not a plain directory)"
    }
    for ($p = $wtDirItem; $p -and $p.FullName.TrimEnd('\', '/') -ne $rootPath; $p = $p.Parent) {
      Assert-PlainDirectory $p
    }
    $wtGitMarker = Get-Item -LiteralPath (Join-Path $wtPath '.git') -Force -ErrorAction SilentlyContinue
    if ($wtGitMarker -isnot [IO.FileInfo] -or ($wtGitMarker.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      throw "unproven ignored file: $relPath (linked relay worktree .git is missing or a link)"
    }
    $wtGitdirLine = ([IO.File]::ReadAllText($wtGitMarker.FullName)).Trim()
    if ($wtGitdirLine -cnotmatch '\Agitdir:\s*(.+)\z') {
      throw "unproven ignored file: $relPath (unrecognized linked relay worktree .git pointer)"
    }
    $wtTarget = $Matches[1].Trim()
    $wtResolved = if ([IO.Path]::IsPathRooted($wtTarget)) { [IO.Path]::GetFullPath($wtTarget) } else { [IO.Path]::GetFullPath((Join-Path $wtPath $wtTarget)) }
    if (-not $wtResolved.StartsWith($rootPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
      throw "unproven ignored file: $relPath (linked relay worktree gitdir escapes worktree)"
    }
    if ($trimmed -cnotmatch '(?m)^HEAD ([0-9a-f]{40})$') {
      throw "unproven ignored file: $relPath (linked relay worktree HEAD could not be read)"
    }
    $wtHead = $Matches[1]
    if ($wtHead -ceq ('0' * 40)) {
      throw "unproven ignored file: $relPath (linked relay worktree has unborn HEAD)"
    }
    Assert-NeonVisibleIndex $wtPath "unproven ignored file: $relPath (linked relay worktree index could not prove that all tracked files are visible)"
    $wtStatus = @(Read-CleanupGit @('-C',$wtPath,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignored','--ignore-submodules=none'))
    if ($gitExit -ne 0 -or $gitStderr.Count) {
      throw "unproven ignored file: $relPath (linked relay worktree status could not be verified)"
    }
    if ($wtStatus.Count) {
      throw "unproven ignored file: $relPath (linked relay worktree has local changes or untracked files)"
    }
    if (-not (Test-NeonRelay2Commit $item.FullName $wtHead $relay2Refs $cloneCache)) {
      throw "unproven ignored file: $relPath (linked relay worktree HEAD $wtHead is not on voidsworn-relay-2)"
    }
    Assert-NeonRelay2Reflog $wtPath $relPath $relay2Refs $cloneCache
    Assert-NeonRelay2OtherRefs $wtPath $relPath
    if ($null -ne $verifiedRelayRoots) {
      $wtRel = $wtPath.Substring($rootPath.Length + 1).Replace('\', '/')
      if ($wtRel -cmatch '\A\.relay[A-Za-z0-9._-]*(?:/[A-Za-z0-9._-]+)*\z') {
        $null = $verifiedRelayRoots.Add($wtRel)
      }
    }
  }
}
function Assert-NeonRelayClone($worktreeDir, $relPath, $verifiedRelayRoots = $null) {
  # Issue 3475: a .relay*/ folder at the worktree root counts as rebuildable when it is a clean git clone
  # (or unborn relay-2 parent repo whose linked worktrees live inside this worktree) whose HEAD, HEAD reflog,
  # local branches, lightweight tags (by published commit), and annotated tags (by exact ref name and unpeeled
  # tag object ID) all exist on voidsworn-relay-2, with no unproven extra ref namespaces; otherwise keep and log why.
  $cleanRel = $relPath.TrimEnd('/')
  if ($cleanRel -cnotmatch '\A\.relay[A-Za-z0-9._-]*(?:/[A-Za-z0-9._-]+)*\z') {
    throw "unproven ignored file: $relPath"
  }
  $fullPath = Join-Path $worktreeDir.FullName $cleanRel
  $item = Get-Item -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue
  if ($item -isnot [IO.DirectoryInfo] -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw "unproven ignored file: $relPath (not a plain relay directory)"
  }
  $rootPath = $worktreeDir.FullName.TrimEnd('\', '/')
  for ($p = $item; $p -and $p.FullName.TrimEnd('\', '/') -ne $rootPath; $p = $p.Parent) {
    Assert-PlainDirectory $p
  }
  $gitMarker = Get-Item -LiteralPath (Join-Path $item.FullName '.git') -Force -ErrorAction SilentlyContinue
  if (-not $gitMarker) {
    $children = @($item.EnumerateFileSystemInfos())
    if (-not $children.Count) {
      throw "unproven ignored file: $relPath (not a git clone)"
    }
    foreach ($child in $children) {
      if ($child -isnot [IO.DirectoryInfo] -or ($child.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "unproven ignored file: $relPath (not a git clone: $($child.Name))"
      }
      Assert-NeonRelayClone $worktreeDir "$cleanRel/$($child.Name)" $verifiedRelayRoots
    }
    return
  }
  if ($gitMarker.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    throw "unproven ignored file: $relPath (relay .git is a link)"
  }
  if ($gitMarker -is [IO.FileInfo]) {
    $gitdirLine = ([IO.File]::ReadAllText($gitMarker.FullName)).Trim()
    if ($gitdirLine -cnotmatch '\Agitdir:\s*(.+)\z') {
      throw "unproven ignored file: $relPath (unrecognized relay .git pointer)"
    }
    $target = $Matches[1].Trim()
    $resolved = if ([IO.Path]::IsPathRooted($target)) { [IO.Path]::GetFullPath($target) } else { [IO.Path]::GetFullPath((Join-Path $item.FullName $target)) }
    if (-not $resolved.StartsWith($rootPath + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
      throw "unproven ignored file: $relPath (relay worktree gitdir escapes worktree)"
    }
  }
  $origin = @(Read-CleanupGit @('-C',$item.FullName,'remote','get-url','origin'))
  if ($gitExit -ne 0 -or $origin.Count -ne 1 -or -not (Test-NeonRelay2OriginUrl $origin[0])) {
    throw "unproven ignored file: $relPath (relay clone origin is not voidsworn-relay-2)"
  }
  Assert-NeonVisibleIndex $item.FullName "unproven ignored file: $relPath (relay clone index could not prove that all tracked files are visible)"
  $subStatus = @(Read-CleanupGit @('-C',$item.FullName,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignored','--ignore-submodules=none'))
  if ($gitExit -ne 0 -or $gitStderr.Count) {
    throw "unproven ignored file: $relPath (relay clone status could not be verified)"
  }
  if ($subStatus.Count) {
    throw "unproven ignored file: $relPath (relay clone has local changes or untracked files)"
  }
  $stashes = @(Read-CleanupGit @('-C',$item.FullName,'stash','list'))
  if ($gitExit -ne 0 -or $stashes.Count) {
    throw "unproven ignored file: $relPath (relay clone has stashed work)"
  }
  $relay2Refs = Get-NeonRelay2Refs
  $cloneCache = @{}
  $cloneRefs = Read-NeonRelayCloneRefs $item.FullName $relPath $relay2Refs $cloneCache
  $headOut = @(Read-CleanupGit @('-C',$item.FullName,'rev-parse','--verify','HEAD^{commit}'))
  if ($gitExit -ne 0 -or $headOut.Count -ne 1 -or $headOut[0] -cnotmatch '\A[0-9a-f]{40}\z') {
    $entries = @($item.EnumerateFileSystemInfos())
    if ($entries.Count -ne 1 -or $entries[0].Name -cne '.git' -or $entries[0] -isnot [IO.DirectoryInfo]) {
      throw "unproven ignored file: $relPath (relay clone has no valid HEAD commit)"
    }
    if ((Test-Path -LiteralPath (Join-Path (Join-Path $item.FullName '.git') 'logs/HEAD'))) {
      throw "unproven ignored file: $relPath (unborn relay repo has a HEAD reflog)"
    }
    if ($cloneRefs.LocalBranches.Count) {
      throw "unproven ignored file: $relPath (unborn relay repo has local branches)"
    }
    Assert-NeonRelay2Tags $item.FullName $relPath $relay2Refs $cloneCache
    Assert-NeonRelay2Worktrees $item $rootPath $relPath $relay2Refs $cloneCache $verifiedRelayRoots
    return
  }
  $headSha = $headOut[0]
  if (-not (Test-NeonRelay2Commit $item.FullName $headSha $relay2Refs $cloneCache)) {
    throw "unproven ignored file: $relPath (relay clone HEAD $headSha is not on voidsworn-relay-2)"
  }
  Assert-NeonRelay2Reflog $item.FullName $relPath $relay2Refs $cloneCache
  foreach ($lSha in ($cloneRefs.LocalBranches | Select-Object -Unique)) {
    if ($lSha -and -not (Test-NeonRelay2Commit $item.FullName $lSha $relay2Refs $cloneCache)) {
      throw "unproven ignored file: $relPath (relay clone branch commit $lSha is not on voidsworn-relay-2)"
    }
  }
  Assert-NeonRelay2Tags $item.FullName $relPath $relay2Refs $cloneCache
  if ($gitMarker -is [IO.DirectoryInfo]) {
    Assert-NeonRelay2Worktrees $item $rootPath $relPath $relay2Refs $cloneCache $verifiedRelayRoots
  }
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
  $verifiedRelayRoots = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
  foreach ($line in $lines) {
    if (-not $line.StartsWith('!! ')) { $line; continue }
    $path = $line.Substring(3)
    # Status also quotes spaces. Unwrap plain quotes, but keep escaped paths and directory entries.
    if ($path -match '\A"([^"\\]+)"\z') { $path = $Matches[1] }
    if ($path -match '\A[^"\\:\r\n]+\z' -and $path -notmatch '(?:\A|/)\.{1,2}(?:/|\z)') {
      if ($path.EndsWith('/')) {
        # Issue 3475: .relay*/ directory entries reported by git status --ignored (nested relay-2 clones).
        if ($path -cmatch '\A\.relay[A-Za-z0-9._-]*(?:/[A-Za-z0-9._-]+)*/\z') {
          $clean = $path.TrimEnd('/')
          if (-not $verifiedRelayRoots.Contains($clean)) {
            Assert-NeonRelayClone $dir $path $verifiedRelayRoots
            $null = $verifiedRelayRoots.Add($clean)
          }
          continue
        }
        throw "unproven ignored file: $path"
      }
      if ($path -cmatch '\A(\.relay[A-Za-z0-9._-]*)/.+\z') {
        $topRelay = $Matches[1]
        if ($verifiedRelayRoots.Contains($topRelay)) { continue }
        if ((Test-Path -LiteralPath (Join-Path (Join-Path $dir.FullName $topRelay) '.git'))) {
          Assert-NeonRelayClone $dir "$topRelay/" $verifiedRelayRoots
          $null = $verifiedRelayRoots.Add($topRelay)
          continue
        }
        throw "unproven ignored file: $path (not a git clone)"
      }
      # Issue 3475: allowlist rebuildable ignored files (*.uid, PowerShell ModuleAnalysisCache, Godot .godot/ caches).
      if ($path -imatch '\.uid\z') {
        if (Test-NeonPlainIgnoredFile $dir $path) { continue }
      } elseif ($path -imatch '\A(?:.+/)?Microsoft/Windows/PowerShell/ModuleAnalysisCache\z') {
        if (Test-NeonPlainIgnoredFile $dir $path) { continue }
      } elseif ($path -match '\Agodot/\.godot/.+\z') {
        if (Test-NeonPlainIgnoredFile $dir $path) { continue }
      } elseif ($path -match '\Agodot/(?:gen|assets/ships)/') {
        # Non-.uid ship/gen exports and .import sidecars stay on exact remote-main byte proof.
        if (Test-NeonCommitAvailable $workspace $main 'refs/heads/main') {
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
      } elseif ($path -match '\Agodot/.+\.import\z') {
        if (Test-NeonPlainIgnoredFile $dir $path) { continue }
      }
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
    $commitCount = 0
    $boundaryTips = @()
    if ($unpushed.Count) {
      # Resolve the exact published boundary parents via --stdin so large GitHub ref sets never overflow CLI limits.
      $revStdin = [Collections.Generic.List[string]]::new($unpushed.Count + $tips.Count)
      foreach ($c in $unpushed) { $revStdin.Add($c) }
      foreach ($tip in $tips) { $revStdin.Add("^$tip") }
      $parentLines = @(Salvage-Git @('-C',$dir.FullName,'rev-list','--parents','--no-merges','--stdin') $revStdin.ToArray() | Where-Object { $_ })
      $unpublishedSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      $allParents = [Collections.Generic.List[string]]::new()
      foreach ($pline in $parentLines) {
        $parts = $pline -split ' '
        if ($parts.Count -ge 1 -and $parts[0] -cmatch '\A[0-9a-f]{40}\z') {
          $null = $unpublishedSet.Add($parts[0])
          for ($i = 1; $i -lt $parts.Count; $i++) {
            if ($parts[$i] -cmatch '\A[0-9a-f]{40}\z') { $allParents.Add($parts[$i]) }
          }
        }
      }
      $boundarySet = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
      foreach ($bp in $allParents) {
        if (-not $unpublishedSet.Contains($bp)) { $null = $boundarySet.Add($bp) }
      }
      $boundaryTips = @($boundarySet)
      $not = if ($boundaryTips.Count) { @('--not') + $boundaryTips } else { @() }
      $commits = Join-Path $staging.FullName 'commits'
      $null = Read-CleanupGit (@('-C',$dir.FullName,'-c','core.longpaths=true','format-patch','--quiet','--binary','--full-index','--no-color','-o',$commits) + @($unpushed) + $not)
      if ($gitExit -ne 0) { throw 'unpushed commits could not be saved' }
      $count = @(Read-CleanupGit (@('-C',$dir.FullName,'rev-list','--count','--no-merges') + @($unpushed) + $not))
      $files = @(if ((Test-Path -LiteralPath $commits)) { [IO.Directory]::GetFiles($commits, '*.patch') })
      if ($gitExit -ne 0 -or "$($files.Count)" -cne "$($count[0])" -or $files.Count -ne $unpublishedSet.Count) {
        throw 'saved commit patches do not match the unpushed commits'
      }
      $commitCount = $files.Count
    }
    $trees = $null; $indexBytes = 0L; $workBytes = 0L
    if ($status.Count) {
      $trees = Get-NeonContentTrees $dir $head $scratch
      $indexBytes = Save-NeonTreePatch $dir $head $trees.Staged (Join-Path $staging.FullName 'index.patch') $scratch
      $workBytes = Save-NeonTreePatch $dir $head $trees.Working (Join-Path $staging.FullName 'worktree.patch') $scratch
    }
    $tipsNote = if ($boundaryTips.Count) { $boundaryTips -join ' ' } else { $head }
    Put (Join-Path $staging.FullName 'info.txt') ((@("worktree: $($dir.FullName)", "branch: $branch", "HEAD: $head",
      "staged tree: $(if ($trees) { $trees.Staged } else { 'HEAD' })", "working tree: $(if ($trees) { $trees.Working } else { 'HEAD' })",
      'restore: git checkout <HEAD>; git apply --index index.patch; then git diff --binary <staged tree> <working tree> | git apply',
      "  (or: git apply worktree.patch on HEAD for the working versions alone)",
      "published tips: $tipsNote", "unpushed commits: $($unpushed -join ' ')", 'git status:') + @($status) +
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
function Assert-NeonStillIdle($thread, $workspace, $db, $now, [switch]$allowStaleActive) {
  $full = [IO.Path]::GetFullPath($thread.path).TrimEnd('\', '/')
  $fresh = @(Get-NeonCandidates $workspace $db $now | Where-Object {
    [IO.Path]::GetFullPath($_.path).TrimEnd('\', '/') -eq $full -and $_.branch -ceq $thread.branch
  })
  $keepAllowed = if ($fresh.Count -eq 1) {
    (-not $fresh[0].keep) -or ($allowStaleActive -and $fresh[0].keep -ceq 'T3 thread is active' -and
      $null -ne $fresh[0].lastMs -and [DateTimeOffset]::FromUnixTimeMilliseconds([long]$fresh[0].lastMs).UtcDateTime -lt $now.AddHours(-$neonIdleHours))
  } else { $false }
  if ($fresh.Count -ne 1 -or -not $keepAllowed -or $fresh[0].lastMs -ne $thread.lastMs -or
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
  $script:neonOriginState = $null
  $script:neonRelay2Refs = $null
  $script:neonRelay2Tags = $null
  $script:neonRelay2MirrorShas = $null
  $script:neonProcessCwds = $null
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
        $staleActive = ($thread.keep -ceq 'T3 thread is active')
        if ($thread.keep -and -not $staleActive) {
          if ($dir) { throw $thread.keep }
          continue
        }
        if ($staleActive -and -not $dir) { continue }
        if ($dir) {
          Assert-PlainDirectory $dir
          $git = $registered[$full]
          # Git says what is checked out here. T3 keeps the name a thread began on after its agent switches branch.
          if (-not $git -or $git.Branch -cnotmatch $t3AgentBranch) { throw 'not the registered Neon branch or worktree is locked' }
          $ownBranch = $git.Branch -ceq $thread.branch -and $git.Branch -cmatch $neonOwnBranch
          if ($staleActive) {
            if (-not $ownBranch) { throw 'T3 thread is active' }
            if ($null -eq $thread.lastMs -or
                [DateTimeOffset]::FromUnixTimeMilliseconds([long]$thread.lastMs).UtcDateTime -ge $now.AddHours(-$neonIdleHours)) {
              throw 'T3 thread is active'
            }
          }
          $agents = Confirm-NeonProcessClear $dir $homeDir (Get-CommandLines) $thread
          if ($agents -and -not $ownBranch) { throw 'a live agent process still uses this worktree' }
          $stats = Measure-CleanupDirectory $dir -Checkout
          if ($stats.WorktreeLatest -ge $now.AddHours(-$neonIdleHours)) {
            if ($staleActive) { throw "T3 thread is active (worktree files changed in the last $neonIdleHours hours)" }
            throw "worktree files changed in the last $neonIdleHours hours"
          }
          $originState = Get-NeonOriginState $workspace
          $main = $originState.Main
          $headPublished = $false
          $proof = if ($originState.Refs["refs/heads/$($git.Branch)"] -ceq $git.Head) { $headPublished = $true; 'GitHub branch tip matches HEAD' }
            elseif ($originState.TipSet.Contains($git.Head)) { $headPublished = $true; 'GitHub ref matches HEAD' }
            elseif (Test-NeonPublished $workspace $git.Head $originState $git.Branch) { $headPublished = $true; 'HEAD is reachable from GitHub' }
            elseif ($ownBranch -and (Test-NeonMainContent $workspace $git.Head $main)) { 'changed files match origin/main byte for byte' }
          $reflog = @(Read-CleanupGit @('-C',$full,'reflog','show','--format=%H','HEAD'))
          if ($gitExit -ne 0 -or @($reflog | Where-Object { $_ -notmatch '\A[0-9a-f]{40}\z' }).Count) { throw 'worktree history could not be read' }
          $unpushed = @(foreach ($commit in @($git.Head; $reflog) | Select-Object -Unique) {
            if ($commit -ceq $git.Head) {
              if ($headPublished -or $proof -eq 'changed files match origin/main byte for byte') { continue }
              $commit; continue
            }
            # Matching HEAD by content supersedes its on-branch history, not discarded commits in the reflog.
            if ($proof -eq 'changed files match origin/main byte for byte' -and (Test-NeonAncestor $workspace $commit $git.Head)) { continue }
            if (-not (Test-NeonPublished $workspace $commit $originState $git.Branch)) { $commit }
          })
          $mergeCheck = @($unpushed)
          if ($proof -eq 'changed files match origin/main byte for byte') { $mergeCheck += $git.Head }
          if ($mergeCheck.Count) {
            # Artoo on 9287b2b5: format-patch skips merges, so a merge's own resolution has no saved copy. Such a worktree
            # (merge on the branch or in its reflog alone) stays and is listed; the Board decides by hand.
            $mergeStdin = [Collections.Generic.List[string]]::new($mergeCheck.Count + $originState.LocalTips.Count)
            foreach ($c in $mergeCheck) { $mergeStdin.Add($c) }
            foreach ($tip in $originState.LocalTips) { $mergeStdin.Add("^$tip") }
            $merges = @(Salvage-Git @('-C',$full,'rev-list','--count','--merges','--stdin') $mergeStdin.ToArray() | Where-Object { $_ })
            if ($merges.Count -ne 1 -or "$($merges[0])" -cne '0') { throw 'an unpublished merge commit; kept for the Board, never removed' }
          }
          Assert-NeonVisibleIndex $full 'worktree index could not prove that all tracked files are visible'
          $statusWords = @('-C',$full,'-c','core.quotePath=false','status','--porcelain=v1','--untracked-files=all','--ignore-submodules=none')
          $status = @(Get-NeonVerifiedStatus $dir $workspace $main $git.Head $statusWords)
          if ($staleActive -and ($unpushed.Count -or $status.Count -or -not $proof)) {
            throw 'T3 thread is active with unpushed or uncommitted work'
          }
          if (-not $ownBranch -and ($unpushed.Count -or $status.Count -or -not $proof)) {
            throw "unpushed or uncommitted work on $($git.Branch); it goes only when clean and published"
          }
          $saved = ''; $save = $null
          if ($unpushed.Count -or $status.Count) {
            $save = Save-NeonWork $dir $git.Branch $git.Head $originState.LocalTips $unpushed $status $dryRun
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
            if ($agents) {
              $again = @(Read-CleanupGit $statusWords)
              if ($gitExit -ne 0 -or ($again -join "`n") -cne ($status -join "`n")) { throw 'worktree changed during cleanup' }
              if ($status.Count) { Assert-NeonWorkUnchanged $dir $git.Head $save.Trees }
            }
            if (Cleanup-Paused) { throw 'PC pause is active' }
            $fresh = Assert-NeonStillIdle $thread $workspace $db $now -AllowStaleActive:$staleActive
            $stopped = Confirm-NeonProcessClear $dir $homeDir (Get-CommandLines) $fresh -Stop:($agents -gt 0) -Fresh
            if ($stopped -and -not $ownBranch) { throw 'a live agent process still uses this worktree' }
            if ($stopped) {
              $null = Assert-NeonStillIdle $thread $workspace $db $now -AllowStaleActive:$staleActive
              $current = (Get-NeonWorktrees $workspace)[$full]
              if (-not $current -or $current.Head -cne $git.Head -or $current.Branch -cne $git.Branch) {
                throw 'worktree branch, HEAD or lock changed'
              }
            }
            if ($staleActive) {
              $freshStats = Measure-CleanupDirectory $dir -Checkout
              if ($freshStats.WorktreeLatest -ge $now.AddHours(-$neonIdleHours)) {
                throw "T3 thread is active (worktree files changed in the last $neonIdleHours hours)"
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
          if (-not $ownBranch) { $note += "; branch $($git.Branch)" }
          if ($staleActive) { $note += '; stale active T3 record idle 3+ h with no live process' }
          if ($dryRun -and $agents) { $note += "; would stop $agents completed-thread processes" }
          Log "Neon worktree $(if ($dryRun) { 'would remove' } else { 'removed' }): $full ($(Format-CleanupSize $stats); $note)"
        }
        if (-not $staleActive -and $thread.branch -cmatch $neonOwnBranch) { Clear-IdleNeonThreadData $thread $data $workspace $db $now $dryRun }
      } catch { Log "Neon kept: $($thread.path) ($($_.Exception.Message))" }
    }
  } catch { Log "Neon pass kept: $($_.Exception.Message)" }
}
