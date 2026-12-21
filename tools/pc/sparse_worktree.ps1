# Issue 4085 / 4092: reversible sparse-checkout and negative-refspec fetch helper for developer worktrees.
# Excludes contributor media and heavy directories (default: docs/shots, hulls_hi) using per-worktree
# --no-cone patterns matching CI (checks.yml) and runner_common.ps1 (Get-ManagedSparseExclusions),
# and optionally configures negative fetch refspec ^refs/heads/board/* (-ExcludeBoardRelay / -RestoreFullFetch)
# on local developer checkouts while keeping origin/main untouched and refusing bare/mirror/relay repos.
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] [-Exclude docs/shots,hulls_hi] [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -Disable [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -ExcludeBoardRelay [-Remote origin] [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -RestoreFullFetch [-Remote origin] [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -Status [-Remote origin]
param(
  [string]$RepoPath = (Get-Location).Path,
  [switch]$Disable,
  [switch]$Status,
  [switch]$DryRun,
  [switch]$ExcludeBoardRelay,
  [switch]$RestoreFullFetch,
  [string]$Remote = 'origin',
  [string[]]$Exclude = @('docs/shots', 'hulls_hi')
)

$ErrorActionPreference = 'Stop'

$runnerManagedOrder = @('docs/shots', 'docs/ship_pipeline/build_sheets', 'contrib/muse/design', 'hulls_hi', 'rocks_hi')
$mediaExtensions = @('png','jpg','jpeg','webp','mp4','gif','blend')
$liveMedia = @('contrib/codex/picket_astra_1122/export','contrib/opus/enginetest','contrib/opus/sound')
$protectedRoots = @('godot', 'tools', 'contrib/opus/tools', '.github', '.claude', '.agents') + $liveMedia
$boardRelayNegRefspec = '^refs/heads/board/*'
$mirrorDirPattern = '(?i)\A(?:[a-z0-9._-]*mirror[a-z0-9._-]*\.git|repo-mirror(?:-[a-z0-9_-]+)?|relay[0-9]*-mirror|relay2-proof(?:\.git)?|main\.git)\z'
$mirrorUrlPattern = '(?i)(?:^|[/\\:])(?:voidsworn-relay(?:-2)?(?:\.git)?|[a-z0-9._-]*mirror[a-z0-9._-]*\.git|relay[0-9]*-mirror|repo-mirror(?:-[a-z0-9_-]+)?|relay2-proof(?:\.git)?)(?:[/\\]|\z)'

function Invoke-SparseGit([string]$Dir, [string[]]$GitArgs, [switch]$AllowNonZero) {
  $gitApp = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
  $before = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $out = @(& $gitApp -C $Dir @GitArgs 2>&1)
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $before
  }
  $lines = @($out | ForEach-Object { "$_" })
  if (-not $AllowNonZero -and $code -ne 0) {
    throw ("git {0} failed (exit {1}): {2}" -f ($GitArgs -join ' '), $code, ($lines -join ' '))
  }
  return [pscustomobject]@{ Code = $code; Lines = $lines }
}

function Resolve-RepoTop([string]$Dir) {
  if (-not [IO.Directory]::Exists($Dir)) { throw "repo path does not exist: $Dir" }
  $res = Invoke-SparseGit $Dir @('rev-parse', '--show-toplevel')
  $top = ($res.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim()
  if (-not $top -or -not [IO.Directory]::Exists($top)) { throw "not a git worktree: $Dir" }
  return [IO.Path]::GetFullPath($top).TrimEnd('\', '/')
}

function Get-SparseFilePath([string]$Top) {
  $res = Invoke-SparseGit $Top @('rev-parse', '--git-path', 'info/sparse-checkout')
  $raw = ($res.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim()
  if (-not $raw) { throw 'could not resolve git sparse-checkout file path' }
  if ([IO.Path]::IsPathRooted($raw)) { return [IO.Path]::GetFullPath($raw) }
  return [IO.Path]::GetFullPath((Join-Path $Top $raw))
}

function Normalize-Exclusions([string[]]$RawList) {
  $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
  $items = [Collections.Generic.List[string]]::new()
  foreach ($raw in $RawList) {
    foreach ($piece in ($raw -split ',')) {
      $p = $piece.Trim().Replace('\', '/').Trim('/')
      if (-not $p) { continue }
      if ($p -match '(?:\A|/)\.\.?(?:/|\z)' -or $p -match '[:*?"<>|\[\]\s]' -or $p.Contains('//')) {
        throw "invalid sparse exclusion path: $piece"
      }
      foreach ($prot in $protectedRoots) {
        if ($p -ieq $prot -or $p.StartsWith($prot + '/', [StringComparison]::OrdinalIgnoreCase) -or
            $prot.StartsWith($p + '/', [StringComparison]::OrdinalIgnoreCase)) {
          throw "refused: cannot exclude protected path '$p' (overlaps '$prot')"
        }
      }
      if ($seen.Add($p)) { $items.Add($p) }
    }
  }
  if (-not $items.Count) { throw 'at least one exclusion directory is required' }
  $allManaged = $true
  foreach ($it in $items) {
    if ($runnerManagedOrder -cnotcontains $it) { $allManaged = $false; break }
  }
  if ($allManaged) {
    return @($runnerManagedOrder | Where-Object { $seen.Contains($_) })
  }
  return @($items | Sort-Object)
}

function Get-SparseState([string]$Top) {
  $sc = Invoke-SparseGit $Top @('config', '--bool', 'core.sparseCheckout') -AllowNonZero
  $enabled = ($sc.Code -eq 0 -and (($sc.Lines -join '').Trim() -eq 'true'))
  $coneRes = Invoke-SparseGit $Top @('config', '--bool', 'core.sparseCheckoutCone') -AllowNonZero
  $cone = ($coneRes.Code -eq 0 -and (($coneRes.Lines -join '').Trim() -eq 'true'))
  $sparseFile = Get-SparseFilePath $Top
  $patterns = @()
  if ($enabled -and [IO.File]::Exists($sparseFile)) {
    $patterns = @([IO.File]::ReadAllLines($sparseFile) | Where-Object { $_.Trim() -ne '' })
  }
  return [pscustomobject]@{
    Enabled = $enabled
    Cone = $cone
    SparseFile = $sparseFile
    Patterns = $patterns
  }
}

function Test-EmptyNoCheckoutIndex([string]$Top) {
  $ls = Invoke-SparseGit $Top @('ls-files')
  return (@($ls.Lines | Where-Object { $_.Trim() -ne '' }).Count -eq 0)
}

function Assert-SafeWorktreeConfig([string]$Top) {
  $isBare = Invoke-SparseGit $Top @('rev-parse', '--is-bare-repository')
  if (($isBare.Lines -join '').Trim() -eq 'true') {
    throw "refused: cannot enable sparse-checkout on a bare repository: $Top"
  }
  $already = Invoke-SparseGit $Top @('config', '--bool', 'extensions.worktreeConfig') -AllowNonZero
  if ($already.Code -eq 0 -and (($already.Lines -join '').Trim() -eq 'true')) {
    return
  }
  $commonRes = Invoke-SparseGit $Top @('rev-parse', '--git-common-dir')
  $commonRaw = ($commonRes.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim()
  if (-not $commonRaw) { throw 'could not resolve git common directory' }
  $commonDir = if ([IO.Path]::IsPathRooted($commonRaw)) {
    [IO.Path]::GetFullPath($commonRaw)
  } else {
    [IO.Path]::GetFullPath((Join-Path $Top $commonRaw))
  }
  $commonCfg = Join-Path $commonDir 'config'
  if ([IO.File]::Exists($commonCfg)) {
    $bareCfg = Invoke-SparseGit $Top @('config', '--file', $commonCfg, '--bool', 'core.bare') -AllowNonZero
    if ($bareCfg.Code -eq 0 -and (($bareCfg.Lines -join '').Trim() -eq 'true')) {
      throw "refused: shared repository config has core.bare=true ($commonCfg); enabling extensions.worktreeConfig=true without migrating core.bare/core.worktree would break linked worktrees"
    }
    $wtCfg = Invoke-SparseGit $Top @('config', '--file', $commonCfg, '--get', 'core.worktree') -AllowNonZero
    if ($wtCfg.Code -eq 0 -and (($wtCfg.Lines -join '').Trim() -ne '')) {
      throw "refused: shared repository config has core.worktree set ($commonCfg); enabling extensions.worktreeConfig=true without migrating core.worktree would break linked worktrees"
    }
  }
}

function Assert-CleanExclusions([string]$Top, [string[]]$Dirs, [bool]$EmptyIndex) {
  foreach ($rel in ($Dirs + 'contrib')) {
    $full = Join-Path $Top ($rel.Replace('/', [IO.Path]::DirectorySeparatorChar))
    if ((Test-Path -LiteralPath $full)) {
      $item = Get-Item -LiteralPath $full -Force
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "refused: excluded path is a link: $rel"
      }
      if ($EmptyIndex) {
        throw "refused: excluded path already exists on disk in an unchecked-out worktree: $rel"
      }
    }
  }
  if ($EmptyIndex) { return }
  $pathSpecs = @($Dirs | ForEach-Object { ":(literal)$_/" })
  $pathSpecs += @($mediaExtensions | ForEach-Object { ":(glob,icase)contrib/**/*.$_" })
  $pathSpecs += @($liveMedia | ForEach-Object { ":(exclude,literal,icase)$_/" })
  $st = Invoke-SparseGit $Top (@('-c', 'core.quotePath=false', 'status', '--porcelain=v1', '--untracked-files=all', '--') + $pathSpecs)
  $dirty = @($st.Lines | Where-Object { $_.Trim() -ne '' })
  if ($dirty.Count) {
    $sample = ($dirty | Select-Object -First 5) -join '; '
    throw "refused: uncommitted or untracked files exist under excluded path(s): $sample"
  }
}

function Get-FetchRefspecs([string]$Top, [string]$RemoteName) {
  $res = Invoke-SparseGit $Top @('config', '--local', '--get-all', "remote.$RemoteName.fetch") -AllowNonZero
  if ($res.Code -ne 0) { return @() }
  return @($res.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Assert-PathNotInsideMirror([string]$TargetPath) {
  if ([string]::IsNullOrWhiteSpace($TargetPath)) { return }
  $full = [IO.Path]::GetFullPath($TargetPath).TrimEnd('\', '/')
  foreach ($seg in ($full -split '[\\/]+')) {
    if ($seg -match $mirrorDirPattern) {
      throw "refused: cannot modify fetch refspecs on or inside mirror repository: $full"
    }
  }
}

function Assert-SafeBoardRelayFetchTarget([string]$Dir, [string]$RemoteName, [switch]$ForExclude) {
  if ($RemoteName -cnotmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z') {
    throw "invalid remote name: $RemoteName"
  }
  if (-not [IO.Directory]::Exists($Dir)) { throw "repo path does not exist: $Dir" }
  $fullInput = [IO.Path]::GetFullPath($Dir).TrimEnd('\', '/')
  Assert-PathNotInsideMirror $fullInput
  $bareRes = Invoke-SparseGit $Dir @('rev-parse', '--is-bare-repository')
  if (($bareRes.Lines -join '').Trim() -eq 'true') {
    throw "refused: cannot modify fetch refspecs on a bare repository: $fullInput"
  }
  $top = Resolve-RepoTop $Dir
  Assert-PathNotInsideMirror $top
  $gitDirRes = Invoke-SparseGit $top @('rev-parse', '--git-dir')
  $gitDirRaw = ($gitDirRes.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim()
  if (-not $gitDirRaw) { throw 'could not resolve git directory' }
  $gitDir = if ([IO.Path]::IsPathRooted($gitDirRaw)) {
    [IO.Path]::GetFullPath($gitDirRaw).TrimEnd('\', '/')
  } else {
    [IO.Path]::GetFullPath((Join-Path $top $gitDirRaw)).TrimEnd('\', '/')
  }
  Assert-PathNotInsideMirror $gitDir
  $commonRes = Invoke-SparseGit $top @('rev-parse', '--git-common-dir')
  $commonRaw = ($commonRes.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim()
  if (-not $commonRaw) { throw 'could not resolve git common directory' }
  $commonDir = if ([IO.Path]::IsPathRooted($commonRaw)) {
    [IO.Path]::GetFullPath($commonRaw).TrimEnd('\', '/')
  } else {
    [IO.Path]::GetFullPath((Join-Path $top $commonRaw)).TrimEnd('\', '/')
  }
  $commonLeaf = Split-Path -Leaf $commonDir
  Assert-PathNotInsideMirror $commonDir
  $commonCfg = Join-Path $commonDir 'config'
  if ([IO.File]::Exists($commonCfg)) {
    $bareCfg = Invoke-SparseGit $top @('config', '--file', $commonCfg, '--bool', 'core.bare') -AllowNonZero
    if ($bareCfg.Code -eq 0 -and (($bareCfg.Lines -join '').Trim() -eq 'true')) {
      throw "refused: shared repository config has core.bare=true ($commonCfg); refusing to modify bare or mirror fetch refspecs"
    }
  }
  $remoteNames = [Collections.Generic.List[string]]::new()
  $remoteNames.Add($RemoteName)
  $listRemotesRes = Invoke-SparseGit $top @('remote') -AllowNonZero
  if ($listRemotesRes.Code -eq 0) {
    foreach ($rn in @($listRemotesRes.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
      if (-not ($remoteNames -contains $rn)) { $remoteNames.Add($rn) }
    }
  }
  $hasTargetFetchUrl = $false
  $urlEntries = [Collections.Generic.List[object]]::new()
  foreach ($rn in $remoteNames) {
    foreach ($key in @("remote.$rn.url", "remote.$rn.pushurl")) {
      $resLocal = Invoke-SparseGit $top @('config', '--local', '--get-all', $key) -AllowNonZero
      if ($resLocal.Code -eq 0) {
        foreach ($u in @($resLocal.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
          if ($rn -ceq $RemoteName -and $key.EndsWith('.url')) { $hasTargetFetchUrl = $true }
          $urlEntries.Add(@{ Remote = $rn; Url = $u })
        }
      }
      if ([IO.File]::Exists($commonCfg)) {
        $resCommon = Invoke-SparseGit $top @('config', '--file', $commonCfg, '--get-all', $key) -AllowNonZero
        if ($resCommon.Code -eq 0) {
          foreach ($u in @($resCommon.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
            if ($rn -ceq $RemoteName -and $key.EndsWith('.url')) { $hasTargetFetchUrl = $true }
            $urlEntries.Add(@{ Remote = $rn; Url = $u })
          }
        }
      }
    }
    # Query effective resolved fetch and push URLs so url.<base>.insteadOf / pushInsteadOf rewrites are checked too.
    foreach ($getArgs in @(@('remote', 'get-url', '--all', $rn), @('remote', 'get-url', '--push', '--all', $rn))) {
      $effRes = Invoke-SparseGit $top $getArgs -AllowNonZero
      if ($effRes.Code -eq 0) {
        foreach ($u in @($effRes.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
          if ($rn -ceq $RemoteName -and $getArgs.Count -eq 4) { $hasTargetFetchUrl = $true }
          $urlEntries.Add(@{ Remote = $rn; Url = $u })
        }
      }
    }
  }
  if (-not $hasTargetFetchUrl) {
    throw "refused: remote '$RemoteName' is not configured in $top"
  }
  $mirrorRes = Invoke-SparseGit $top @('config', '--local', '--bool', "remote.$RemoteName.mirror") -AllowNonZero
  if ($mirrorRes.Code -eq 0 -and (($mirrorRes.Lines -join '').Trim() -eq 'true')) {
    throw "refused: remote '$RemoteName' is configured as a mirror in $top"
  }
  if ([IO.File]::Exists($commonCfg)) {
    $commonMirrorRes = Invoke-SparseGit $top @('config', '--file', $commonCfg, '--bool', "remote.$RemoteName.mirror") -AllowNonZero
    if ($commonMirrorRes.Code -eq 0 -and (($commonMirrorRes.Lines -join '').Trim() -eq 'true')) {
      throw "refused: remote '$RemoteName' is configured as a mirror in $commonCfg"
    }
  }
  $allFetchSpecs = [Collections.Generic.List[string]]::new()
  foreach ($spec in @(Get-FetchRefspecs $top $RemoteName)) { $allFetchSpecs.Add($spec) }
  if ([IO.File]::Exists($commonCfg)) {
    $commonFetchRes = Invoke-SparseGit $top @('config', '--file', $commonCfg, '--get-all', "remote.$RemoteName.fetch") -AllowNonZero
    if ($commonFetchRes.Code -eq 0) {
      foreach ($spec in @($commonFetchRes.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })) {
        $allFetchSpecs.Add($spec)
      }
    }
  }
  foreach ($spec in ($allFetchSpecs | Select-Object -Unique)) {
    if ($spec -match '(?i)^\+?refs/\*:refs/\*$' -or
        $spec -match '(?i)^\+?refs/heads/\*:refs/heads/\*$' -or
        $spec -match '(?i):refs/(?:\*|heads(?:/|\z)|tags(?:/|\z))') {
      throw "refused: remote '$RemoteName' uses a mirror fetch refspec ($spec)"
    }
  }
  foreach ($entry in $urlEntries) {
    if ($entry.Url -match $mirrorUrlPattern) {
      throw "refused: remote '$($entry.Remote)' targets a relay or PC mirror repository ($($entry.Url))"
    }
  }
  if ($ForExclude) {
    $headSym = Invoke-SparseGit $top @('symbolic-ref', '-q', 'HEAD') -AllowNonZero
    if ($headSym.Code -eq 0) {
      $symVal = ($headSym.Lines | Where-Object { $_.Trim() } | Select-Object -Last 1)
      if ($symVal -and $symVal.Trim().StartsWith('refs/heads/board/', [StringComparison]::Ordinal)) {
        throw "refused: current branch is under board/: $($symVal.Trim())"
      }
    }
    $relayRefs = Invoke-SparseGit $top @('for-each-ref', '--format=%(refname)',
      'refs/heads/board/pc-out-*', 'refs/remotes/*/board/pc-out-*', 'refs/heads/pc-out-*', 'refs/relay2-deleted/*')
    $foundRefs = @($relayRefs.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    if ($foundRefs.Count) {
      $sample = ($foundRefs | Select-Object -First 3) -join ', '
      throw "refused: repository contains board/pc-out-* or relay proof ref(s): $sample"
    }
    $searchRoots = [Collections.Generic.List[string]]::new()
    foreach ($cand in @($top, $gitDir, $commonDir)) {
      if ($cand -and -not ($searchRoots -contains $cand)) { $searchRoots.Add($cand) }
    }
    if ($commonLeaf -ieq '.git') {
      $commonParent = Split-Path -Parent $commonDir
      if ($commonParent -and -not ($searchRoots -contains $commonParent)) { $searchRoots.Add($commonParent) }
    }
    foreach ($searchRoot in $searchRoots) {
      foreach ($marker in @('relay_receipt.txt', 'relay_found.txt', 'relay_branch.txt')) {
        $mp = Join-Path $searchRoot $marker
        $item = Get-Item -LiteralPath $mp -Force -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
          throw "refused: linked relay proof marker in repository: $mp"
        }
        if ($item -is [IO.FileInfo]) {
          $content = [IO.File]::ReadAllText($item.FullName)
          if ($content -match '(?i)(?:board|relay2?)/pc-out-') {
            throw "refused: repository contains board/pc-out-* relay proof marker: $marker"
          }
        }
      }
    }
  }
  return $top
}

$modeCount = @($Status, $Disable, $ExcludeBoardRelay, $RestoreFullFetch | Where-Object { $_ }).Count
if ($modeCount -gt 1) {
  throw 'choose only one mode switch among -Status, -Disable, -ExcludeBoardRelay, and -RestoreFullFetch'
}

if ($ExcludeBoardRelay) {
  $top = Assert-SafeBoardRelayFetchTarget $RepoPath $Remote -ForExclude
  $stdFetch = "+refs/heads/*:refs/remotes/$Remote/*"
  $current = @(Get-FetchRefspecs $top $Remote)
  $singleMain = "+refs/heads/main:refs/remotes/$Remote/main"
  $hasStd = $current -ccontains $stdFetch
  $hasNeg = $current -ccontains $boardRelayNegRefspec
  $planned = if (-not $current.Count -or ($current.Count -eq 1 -and $current[0] -ceq $singleMain)) {
    @($stdFetch, $boardRelayNegRefspec)
  } else {
    $list = [Collections.Generic.List[string]]::new()
    if (-not $hasStd) { $list.Add($stdFetch) }
    foreach ($line in $current) { $list.Add($line) }
    if (-not $hasNeg) { $list.Add($boardRelayNegRefspec) }
    @($list)
  }
  if ($DryRun) {
    Write-Output ("dry-run: would configure negative fetch refspec {0} on remote '{1}' in {2} ({1}/main untouched)" -f $boardRelayNegRefspec, $Remote, $top)
    foreach ($spec in $planned) { Write-Output ("fetch_refspec={0}" -f $spec) }
    exit 0
  }
  if (-not $current.Count -or ($current.Count -eq 1 -and $current[0] -ceq $singleMain)) {
    $null = Invoke-SparseGit $top @('config', '--local', '--replace-all', "remote.$Remote.fetch", $stdFetch)
    $null = Invoke-SparseGit $top @('config', '--local', '--add', "remote.$Remote.fetch", $boardRelayNegRefspec)
  } else {
    if (-not $hasStd) {
      $null = Invoke-SparseGit $top @('config', '--local', '--add', "remote.$Remote.fetch", $stdFetch)
    }
    if (-not $hasNeg) {
      $null = Invoke-SparseGit $top @('config', '--local', '--add', "remote.$Remote.fetch", $boardRelayNegRefspec)
    }
  }
  $after = @(Get-FetchRefspecs $top $Remote)
  if ($after -cnotcontains $stdFetch -or $after -cnotcontains $boardRelayNegRefspec) {
    throw "negative fetch refspec verification failed on remote '$Remote' in $top"
  }
  Write-Output ("board relay fetch exclusion enabled on remote '{0}' in {1} ({2}; {0}/main untouched)" -f $Remote, $top, $boardRelayNegRefspec)
  exit 0
}

if ($RestoreFullFetch) {
  $top = Assert-SafeBoardRelayFetchTarget $RepoPath $Remote
  $stdFetch = "+refs/heads/*:refs/remotes/$Remote/*"
  $current = @(Get-FetchRefspecs $top $Remote)
  if ($DryRun) {
    Write-Output ("dry-run: would restore full fetch refspec on remote '{0}' in {1} (removing {2})" -f $Remote, $top, $boardRelayNegRefspec)
    exit 0
  }
  if ($current -ccontains $boardRelayNegRefspec) {
    $null = Invoke-SparseGit $top @('config', '--local', '--unset-all', "remote.$Remote.fetch", '^\^refs/heads/board/\*$') -AllowNonZero
  }
  $mid = @(Get-FetchRefspecs $top $Remote)
  if ($mid -cnotcontains $stdFetch) {
    $null = Invoke-SparseGit $top @('config', '--local', '--add', "remote.$Remote.fetch", $stdFetch)
  }
  $after = @(Get-FetchRefspecs $top $Remote)
  if ($after -ccontains $boardRelayNegRefspec -or $after -cnotcontains $stdFetch) {
    throw "full fetch restore verification failed on remote '$Remote' in $top"
  }
  Write-Output ("full fetch restored on remote '{0}' in {1} (removed {2})" -f $Remote, $top, $boardRelayNegRefspec)
  exit 0
}

$top = Resolve-RepoTop $RepoPath

if ($Status) {
  $state = Get-SparseState $top
  Write-Output ("sparse_checkout={0}" -f $(if ($state.Enabled) { 'enabled' } else { 'disabled' }))
  Write-Output ("cone={0}" -f $(if ($state.Cone) { 'true' } else { 'false' }))
  Write-Output ("sparse_file={0}" -f $state.SparseFile)
  foreach ($pat in $state.Patterns) { Write-Output ("pattern={0}" -f $pat) }
  $specs = @(Get-FetchRefspecs $top $Remote)
  $boardState = if (-not $specs.Count) { 'none' } elseif ($specs -ccontains $boardRelayNegRefspec) { 'enabled' } else { 'disabled' }
  Write-Output ("exclude_board_relay={0}" -f $boardState)
  foreach ($spec in $specs) { Write-Output ("fetch_refspec={0}" -f $spec) }
  exit 0
}

if ($Disable) {
  $state = Get-SparseState $top
  if (-not $state.Enabled) {
    Write-Output "sparse-checkout already disabled in $top"
    exit 0
  }
  if ($DryRun) {
    Write-Output "dry-run: would disable sparse-checkout and restore full tree in $top"
    exit 0
  }
  $null = Invoke-SparseGit $top @('sparse-checkout', 'disable')
  $after = Get-SparseState $top
  if ($after.Enabled) { throw "sparse-checkout disable did not take effect in $top" }
  Write-Output "sparse-checkout disabled; full checkout restored in $top"
  exit 0
}

$exclusions = @(Normalize-Exclusions $Exclude)
$patterns = @('/*') + @($exclusions | ForEach-Object { "!/$_/" })
$patterns += @($mediaExtensions | ForEach-Object { "!/contrib/**/*.$_" })
$patterns += @($liveMedia | ForEach-Object { "/$_/**" })
Assert-SafeWorktreeConfig $top
$emptyIndex = Test-EmptyNoCheckoutIndex $top
Assert-CleanExclusions $top $exclusions $emptyIndex

if ($DryRun) {
  Write-Output ("dry-run: would enable --no-cone sparse-checkout in {0} excluding: contributor media, {1}" -f $top, ($exclusions -join ', '))
  foreach ($pat in $patterns) { Write-Output ("pattern={0}" -f $pat) }
  exit 0
}

# Enable worktree-local config so toggling sparse-checkout on a linked worktree never alters sibling worktrees.
$null = Invoke-SparseGit $top @('config', 'extensions.worktreeConfig', 'true')
$null = Invoke-SparseGit $top @('config', '--worktree', 'core.sparseCheckout', 'true')
$null = Invoke-SparseGit $top @('config', '--worktree', 'core.sparseCheckoutCone', 'false')
$sparseFile = Get-SparseFilePath $top
$sparseDir = Split-Path -Parent $sparseFile
if (-not [IO.Directory]::Exists($sparseDir)) { $null = [IO.Directory]::CreateDirectory($sparseDir) }
$utf8NoBom = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText($sparseFile, (($patterns -join "`n") + "`n"), $utf8NoBom)
if (-not $emptyIndex) {
  $null = Invoke-SparseGit $top @('sparse-checkout', 'reapply')
}

$after = Get-SparseState $top
if (-not $after.Enabled -or $after.Cone) {
  throw "sparse-checkout verification failed in $top"
}
if (($after.Patterns -join "`n") -cne ($patterns -join "`n")) {
  throw "sparse-checkout pattern file mismatch in $top"
}
Write-Output ("sparse-checkout enabled in {0} (excluding: contributor media, {1})" -f $top, ($exclusions -join ', '))
exit 0
