# R455. Only registered, published Neon worktrees and their exact per-thread artifacts.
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
  $lines = @(& $node --no-warnings --experimental-sqlite (Join-Path $PSScriptRoot 'neon_idle_threads.js') $db.FullName $workspace.FullName ($now.AddDays(-1).ToString('o')))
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
function Assert-NeonBranchFinished($workspace, $branch, $head) {
  $query = [uri]::EscapeDataString("rcbailey12:$branch")
  $pulls = @(Gh-Pages "pulls?state=all&head=$query&per_page=100")
  foreach ($pr in $pulls) {
    if ($pr.head.ref -cne $branch -or $pr.state -cnotin @('open','closed')) { throw 'unexpected Neon PR state or head' }
    if ($pr.state -ceq 'open') { throw 'Neon branch has an open pull request' }
  }
  $closed = @($pulls | Where-Object { $_.head.repo.full_name -ceq 'rcbailey12/voidsworn' })
  # A squash merge can delete the branch without putting its original commits in main.
  $pullRefs = @(foreach ($pr in $closed) {
    if ($pr.head.sha -ceq $head -and $pr.number -match '\A[1-9][0-9]*\z') { "refs/pull/$($pr.number)/head" }
  })
  $remote = Get-NeonRemote $workspace $branch $pullRefs
  $published = $remote["refs/heads/$branch"]
  $main = $remote['refs/heads/main']
  if (-not $main) { throw 'Neon origin main could not be verified' }
  if ($published) {
    # A closed PR does not cover a newer push to the same branch.
    if ((Test-NeonAncestor $workspace $published $main) -or
        @($closed | Where-Object { $_.head.sha -ceq $published }).Count) { return @($main, $published) }
  } else {
    if (Test-NeonAncestor $workspace $head $main) { return $main }
    foreach ($ref in $pullRefs) {
      if ($remote[$ref] -ceq $head) { return @($main, $head) }
    }
  }
  throw 'Neon branch is not proven merged or closed at its published tip'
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
          if ($stats.WorktreeLatest -ge $now.AddDays(-1)) { throw 'worktree files changed in the last day' }
          $publishedTips = @(Assert-NeonBranchFinished $workspace $thread.branch $git.Head)
          $reflog = @(Read-CleanupGit @('-C',$full,'reflog','show','--format=%H','HEAD'))
          if ($gitExit -ne 0 -or @($reflog | Where-Object { $_ -notmatch '\A[0-9a-f]{40}\z' }).Count) { throw 'worktree history could not be read' }
          foreach ($commit in @($git.Head; $reflog) | Select-Object -Unique) {
            $pushed = $false
            foreach ($tip in $publishedTips) {
              if (Test-NeonAncestor $workspace $commit $tip) { $pushed = $true; break }
            }
            if (-not $pushed) { throw 'worktree HEAD or reflog is not proven on origin' }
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
          }
          $index = @(Read-CleanupGit @('-C',$full,'ls-files','-v'))
          if ($gitExit -ne 0 -or @($index | Where-Object { $_ -cmatch '\A(?:S|[a-z]) ' }).Count) {
            throw 'worktree index could not prove that all tracked files are visible'
          }
          $status = @(Read-CleanupGit @('-C',$full,'status','--porcelain=v1','--untracked-files=all','--ignored','--ignore-submodules=none'))
          if ($gitExit -ne 0 -or $status.Count) { throw 'worktree is not clean, including ignored files' }
          if (-not $dryRun) {
            if (Cleanup-Paused) { throw 'PC pause is active' }
            # Preview with T3 open. A clean worktree does not prove an open T3 cannot resume it.
            $processes = Get-CommandLines
            Assert-NoProcessUses $dir $processes
            Assert-NeonT3Closed $processes
            # Never --force: Git checks for new edits and removes its own worktree registration.
            $null = Read-CleanupGit @('-C',$workspace.FullName,'worktree','remove','--',$full)
            if ($gitExit -ne 0 -or (Test-Path -LiteralPath $full)) { throw 'Git did not remove the worktree' }
          }
          Add-WouldFree $stats
          Log "Neon worktree $(if ($dryRun) { 'would remove' } else { 'removed' }): $full ($(Format-CleanupSize $stats))"
        }
        Clear-IdleNeonThreadData $thread $data $workspace $db $now $dryRun
      } catch { Log "Neon kept: $($thread.path) ($($_.Exception.Message))" }
    }
  } catch { Log "Neon pass kept: $($_.Exception.Message)" }
}
