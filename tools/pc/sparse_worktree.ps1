# Issue 4085: reversible sparse-checkout helper for code-only worktrees.
# Excludes heavy media/art directories (default: docs/shots, hulls_hi) using per-worktree
# --no-cone patterns matching CI (checks.yml) and runner_common.ps1 (Get-ManagedSparseExclusions).
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] [-Exclude docs/shots,hulls_hi] [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -Disable [-DryRun]
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools/pc/sparse_worktree.ps1 [-RepoPath <dir>] -Status
param(
  [string]$RepoPath = (Get-Location).Path,
  [switch]$Disable,
  [switch]$Status,
  [switch]$DryRun,
  [string[]]$Exclude = @('docs/shots', 'hulls_hi')
)

$ErrorActionPreference = 'Stop'

$runnerManagedOrder = @('docs/shots', 'docs/ship_pipeline/build_sheets', 'contrib/muse/design', 'hulls_hi', 'rocks_hi')
$protectedRoots = @('godot', 'tools', 'contrib/opus/tools', '.github', '.claude', '.agents')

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
  foreach ($rel in $Dirs) {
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
  $st = Invoke-SparseGit $Top (@('-c', 'core.quotePath=false', 'status', '--porcelain=v1', '--untracked-files=all', '--') + $pathSpecs)
  $dirty = @($st.Lines | Where-Object { $_.Trim() -ne '' })
  if ($dirty.Count) {
    $sample = ($dirty | Select-Object -First 5) -join '; '
    throw "refused: uncommitted or untracked files exist under excluded path(s): $sample"
  }
}

$top = Resolve-RepoTop $RepoPath

if ($Status) {
  $state = Get-SparseState $top
  Write-Output ("sparse_checkout={0}" -f $(if ($state.Enabled) { 'enabled' } else { 'disabled' }))
  Write-Output ("cone={0}" -f $(if ($state.Cone) { 'true' } else { 'false' }))
  Write-Output ("sparse_file={0}" -f $state.SparseFile)
  foreach ($pat in $state.Patterns) { Write-Output ("pattern={0}" -f $pat) }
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
Assert-SafeWorktreeConfig $top
$emptyIndex = Test-EmptyNoCheckoutIndex $top
Assert-CleanExclusions $top $exclusions $emptyIndex

if ($DryRun) {
  Write-Output ("dry-run: would enable --no-cone sparse-checkout in {0} excluding: {1}" -f $top, ($exclusions -join ', '))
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
Write-Output ("sparse-checkout enabled in {0} (excluding: {1})" -f $top, ($exclusions -join ', '))
exit 0
