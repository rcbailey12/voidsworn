# R455. Only registered, published Neon worktrees and their exact per-thread artifacts.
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
function Test-NeonAncestor($workspace, $commit, $tip) {
  if (-not $tip) { return $false }
  if ($commit -ceq $tip) { return $true }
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
  $null = Read-CleanupGit @('-C',$workspace.FullName,'merge-base','--is-ancestor',$commit,$tip)
  return $gitExit -eq 0
}
function Get-NeonWorktrees($workspace) {
  $worktrees = @(Read-CleanupGit @('-C',$workspace.FullName,'-c','core.quotePath=false','worktree','list','--porcelain'))
  if ($gitExit -ne 0) { throw 'Git worktrees could not be read' }
  $registered = @{}
  foreach ($record in ((($worktrees -join "`n") + "`n") -split "`n`n")) {
    # Extra fields such as locked or prunable exclude a worktree from this list.
    if ($record.TrimEnd("`r", "`n") -cmatch '\Aworktree (.+)\nHEAD ([0-9a-f]{40})\nbranch refs/heads/(.+)\z') {
      $registered[[IO.Path]::GetFullPath($Matches[1])] = @{ Head = $Matches[2]; Branch = $Matches[3] }
    }
  }
  return $registered
}
function Get-NeonPublishedTips($workspace, $branch) {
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
  return @($remote.Values | Select-Object -Unique)
}
function Test-NeonPublished($workspace, $commit, $tips) {
  foreach ($tip in $tips) { if (Test-NeonAncestor $workspace $commit $tip) { return $true } }
  return $false
}
function Invoke-NeonIndexGit($index, [string[]]$words) {
  # A throwaway index, so the worktree's own index is never written.
  $before = $env:GIT_INDEX_FILE
  $env:GIT_INDEX_FILE = $index
  try { $lines = @(Read-CleanupGit $words) }
  finally { if ($null -eq $before) { Remove-Item Env:GIT_INDEX_FILE -ErrorAction SilentlyContinue } else { $env:GIT_INDEX_FILE = $before } }
  if ($gitExit -ne 0) { throw "Git $($words[2]) failed while saving Neon work" }
  return $lines
}
function Get-NeonContentTrees($dir, $head, $scratch) {
  # Byte-exact identity of a worktree's work (Artoo on PR 3090, 68673f23): the tree of the real staged index (read from a
  # copy, so the real index is never written) and the tree of every working file that is not ignored.
  $realIndex = @(Read-CleanupGit @('-C',$dir.FullName,'rev-parse','--path-format=absolute','--git-path','index'))
  if ($gitExit -ne 0 -or $realIndex.Count -ne 1 -or -not (Test-Path -LiteralPath $realIndex[0] -PathType Leaf)) { throw 'worktree index could not be found' }
  $staged = Join-Path $scratch "staged-$([guid]::NewGuid().ToString('N')).index"
  [IO.File]::Copy($realIndex[0], $staged)
  $stagedTree = @(Invoke-NeonIndexGit $staged @('-C',$dir.FullName,'write-tree'))[0]
  $working = Join-Path $scratch "working-$([guid]::NewGuid().ToString('N')).index"
  $null = Invoke-NeonIndexGit $working @('-C',$dir.FullName,'read-tree',$head)
  $null = Invoke-NeonIndexGit $working @('-C',$dir.FullName,'-c','core.longpaths=true','add','-A','--','.')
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
  $check = Join-Path $scratch "check-$([guid]::NewGuid().ToString('N')).index"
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
      $files = @(if (Test-Path -LiteralPath $commits) { [IO.Directory]::GetFiles($commits, '*.patch') })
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
      if (Test-Path -LiteralPath $leftover) {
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
  $full = [IO.Path]::GetFullPath($thread.path)
  $fresh = @(Get-NeonCandidates $workspace $db $now | Where-Object {
    [IO.Path]::GetFullPath($_.path) -eq $full -and $_.branch -ceq $thread.branch
  })
  if ($fresh.Count -ne 1 -or @($thread.ids | Where-Object { $_ -notin $fresh[0].ids }).Count) {
    throw 'T3 thread is active or changed during cleanup proof'
  }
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
    if (-not $dryRun) { Assert-NeonStillIdle $thread $workspace $db $now }
    Clear-NeonThreadData $thread $data $now $dryRun
  } catch { Log "Neon thread data kept: $($thread.path) ($($_.Exception.Message))" }
  finally { if ($stateRead) { $stateRead.Dispose() } }
}
function Clear-NeonThreadData($thread, $data, $now, $dryRun) {
  # The Board can relay a staged copy with relay_push.ps1 <neon-issue-N> <thread UUID folder> results.
  # Use the thread's delivery branch name (slash changed to hyphen), including any run suffix.
  $relayBranch = $thread.branch.Replace('/', '-')
  $relayMirror = Join-Path $root 'relay-mirror.git'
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
      if (-not $dryRun) { $relayLock = Open-CleanupLock ($relayMirror + '.lock') }
      # A published code branch does not back up T3 attachments. Require an exact copy of every file.
      Assert-DirectRelayProof $item $relayBranch $relayMirror $dryRun -RequireAllFiles
      Assert-GpuQuiet -SoloOnly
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
      Assert-GpuQuiet -SoloOnly
      try {
        $full = [IO.Path]::GetFullPath($thread.path)
        $stem = [regex]::Escape($thread.branch.Replace('/', '-'))
        if ((Split-Path -Parent $full) -ne $worktreeRoot.FullName -or
            (Split-Path -Leaf $full) -cnotmatch "\A$stem-[0-9a-f]{16}\z" -or (Get-BoardKeepReason $full)) { continue }
        $dir = Get-Item -LiteralPath $full -Force -ErrorAction SilentlyContinue
        if ($dir) {
          Assert-PlainDirectory $dir
          Assert-NoProcessUses $dir
          $git = $registered[$full]
          if (-not $git -or $git.Branch -cne $thread.branch) { throw 'not the registered Neon branch or worktree is locked' }
          $stats = Measure-CleanupDirectory $dir -Checkout
          if ($stats.WorktreeLatest -ge $now.AddHours(-$neonIdleHours)) { throw "worktree files changed in the last $neonIdleHours hours" }
          $publishedTips = @(Get-NeonPublishedTips $workspace $thread.branch)
          $reflog = @(Read-CleanupGit @('-C',$full,'reflog','show','--format=%H','HEAD'))
          if ($gitExit -ne 0 -or @($reflog | Where-Object { $_ -notmatch '\A[0-9a-f]{40}\z' }).Count) { throw 'worktree history could not be read' }
          $unpushed = @(foreach ($commit in @($git.Head; $reflog) | Select-Object -Unique) {
            if (-not (Test-NeonPublished $workspace $commit $publishedTips)) { $commit }
          })
          if ($unpushed.Count) {
            # Artoo on 9287b2b5: format-patch skips merges, so a merge's own resolution has no saved copy. Such a worktree
            # (merge on the branch or in its reflog alone) stays and is listed; the Board decides by hand.
            $merges = @(Read-CleanupGit (@('-C',$full,'rev-list','--count','--merges') + @($unpushed) + @('--not') + @($publishedTips)))
            if ($gitExit -ne 0 -or "$($merges[0])" -cne '0') { throw 'an unpublished merge commit; kept for the Board, never removed' }
          }
          $index = @(Read-CleanupGit @('-C',$full,'ls-files','-v'))
          if ($gitExit -ne 0 -or @($index | Where-Object { $_ -cmatch '\A(?:S|[a-z]) ' }).Count) {
            throw 'worktree index could not prove that all tracked files are visible'
          }
          # Ignored files (Godot .godot, gen, .import and .uid caches, ship copies from the shared build) are rebuildable.
          $statusWords = @('-C',$full,'status','--porcelain=v1','--untracked-files=all','--ignore-submodules=none')
          $status = @(Read-CleanupGit $statusWords)
          if ($gitExit -ne 0) { throw 'worktree status could not be read' }
          $saved = ''; $save = $null
          if ($unpushed.Count -or $status.Count) {
            $save = Save-NeonWork $dir $thread.branch $git.Head $publishedTips $unpushed $status $dryRun
            $saved = $save.Path
            $active = $stats.WorktreeLatest
            if ($thread.lastMs) {
              $threadActive = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$thread.lastMs).UtcDateTime
              if ($threadActive -gt $active) { $active = $threadActive }
            }
            if ($active -ge $now.AddHours(-$neonWorkHours)) {
              throw "unpushed or changed work $(if ($dryRun) { 'would be saved' } else { 'saved' }) in $saved; the worktree goes after $neonWorkHours hours idle"
            }
          }
          if (Cleanup-Paused) { throw 'PC pause is active' }
          if (-not $dryRun) {
            Assert-GpuQuiet -SoloOnly
            $latest = (Get-NeonWorktrees $workspace)[$full]
            if (-not $latest -or $latest.Head -cne $git.Head -or $latest.Branch -cne $git.Branch) {
              throw 'worktree branch, HEAD or lock changed'
            }
            Assert-PlainDirectory (Get-Item -LiteralPath $full -Force)
            Assert-NeonStillIdle $thread $workspace $db $now
            $again = @(Read-CleanupGit $statusWords)
            if ($gitExit -ne 0 -or ($again -join "`n") -cne ($status -join "`n")) { throw 'worktree changed during cleanup' }
            if ($status.Count) { Assert-NeonWorkUnchanged $dir $git.Head $save.Trees }
            if (Cleanup-Paused) { throw 'PC pause is active' }
            # Issue 3076: T3 may stay open. The thread is idle in T3's own state (checked again just above) and no process
            # names the folder. A clean tree needs no force; a changed one goes only after its patch is saved and proven.
            Assert-NoProcessUses $dir (Get-CommandLines)
            $remove = @('-C',$workspace.FullName,'worktree','remove')
            if ($status.Count) { $remove += '--force' }
            $null = Read-CleanupGit ($remove + @('--',$full))
            if ($gitExit -ne 0 -or (Test-Path -LiteralPath $full)) { throw 'Git did not remove the worktree' }
          }
          Add-WouldFree $stats
          $note = if ($saved) { "; work saved in $saved" } else { '' }
          Log "Neon worktree $(if ($dryRun) { 'would remove' } else { 'removed' }): $full ($(Format-CleanupSize $stats)$note)"
        }
        Clear-IdleNeonThreadData $thread $data $workspace $db $now $dryRun
      } catch { Log "Neon kept: $($thread.path) ($($_.Exception.Message))" }
    }
  } catch { Log "Neon pass kept: $($_.Exception.Message)" }
}
