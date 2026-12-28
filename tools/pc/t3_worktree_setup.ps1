# Issue 4992: optional worktree-local sparse checkout for new T3 worktrees (PowerShell 5.1+).
# Never alters parent t3_neon or any primary checkout; falls back cleanly to full checkout on error.
param([string]$WorktreePath = (Get-Location).Path, [switch]$FullCheckout, [switch]$DryRun, [switch]$Status)
$ErrorActionPreference = 'Stop'
$sep = [IO.Path]::DirectorySeparatorChar
$cmp = if ($sep -eq '\') { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
$gitExe = (Get-Command git -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
function Invoke-WtGit([string]$Dir, [string[]]$GitArgs, [switch]$AllowNonZero) {
  $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { $out = @(& $gitExe -C $Dir @GitArgs 2>&1); $code = $LASTEXITCODE } finally { $ErrorActionPreference = $prev }
  $lines = @($out | ForEach-Object { "$_" })
  if (-not $AllowNonZero -and $code -ne 0) { throw ("git {0} failed (exit {1}): {2}" -f ($GitArgs -join ' '), $code, ($lines -join ' ')) }
  return [pscustomobject]@{ Code = $code; Lines = $lines }
}
function Resolve-Full([string]$Base, [string]$Raw) {
  [IO.Path]::GetFullPath($(if ([IO.Path]::IsPathRooted($Raw)) { $Raw } else { Join-Path $Base $Raw })).TrimEnd('\', '/')
}
function Get-SparseEnabled([string]$Dir) {
  $r = Invoke-WtGit $Dir @('config', '--bool', 'core.sparseCheckout') -AllowNonZero
  return ($r.Code -eq 0 -and (($r.Lines -join '').Trim() -eq 'true'))
}
if (-not [IO.Directory]::Exists($WorktreePath)) { throw "worktree path does not exist: $WorktreePath" }
$top = Resolve-Full $WorktreePath ((Invoke-WtGit $WorktreePath @('rev-parse', '--show-toplevel')).Lines | Select-Object -Last 1).Trim()
if (((Invoke-WtGit $top @('rev-parse', '--is-bare-repository')).Lines -join '').Trim() -eq 'true') { Write-Output "t3_worktree_setup: skipped (bare repository: $top)"; exit 0 }
$gitDir = Resolve-Full $top ((Invoke-WtGit $top @('rev-parse', '--git-dir')).Lines | Select-Object -Last 1).Trim()
$commonDir = Resolve-Full $top ((Invoke-WtGit $top @('rev-parse', '--git-common-dir')).Lines | Select-Object -Last 1).Trim()
$dotGit = Get-Item -LiteralPath (Join-Path $top '.git') -Force -ErrorAction SilentlyContinue
$isLinked = (-not [string]::Equals($gitDir, $commonDir, $cmp)) -and $gitDir.StartsWith($commonDir + $sep, $cmp) -and ($dotGit -is [IO.FileInfo]) -and (-not ($dotGit.Attributes -band [IO.FileAttributes]::ReparsePoint))
$sparseFile = Resolve-Full $top ((Invoke-WtGit $top @('rev-parse', '--git-path', 'info/sparse-checkout')).Lines | Select-Object -Last 1).Trim()
if ($Status) { Write-Output ("linked_worktree={0}`nsparse_checkout={1}`ngit_dir={2}`ncommon_dir={3}`nsparse_file={4}" -f $(if ($isLinked) { 'true' } else { 'false' }), $(if (Get-SparseEnabled $top) { 'enabled' } else { 'disabled' }), $gitDir, $commonDir, $sparseFile); exit 0 }
if (-not $isLinked) { Write-Output "t3_worktree_setup: skipped (primary checkout must stay full: $top)"; exit 0 }
if (-not $DryRun -and $env:T3CODE_PROJECT_ROOT -and [IO.Directory]::Exists($env:T3CODE_PROJECT_ROOT)) {
  $srcRoot = [IO.Path]::GetFullPath($env:T3CODE_PROJECT_ROOT).TrimEnd('\', '/'); $incPath = Join-Path $top '.worktreeinclude'
  if (-not [string]::Equals($srcRoot, $top, $cmp) -and [IO.File]::Exists($incPath)) {
    foreach ($raw in [IO.File]::ReadAllLines($incPath)) {
      $rel = ($raw.Trim().Replace('\', '/') -replace '^\./', '')
      if (-not $rel -or $rel.StartsWith('#') -or $rel -cnotmatch '\A[A-Za-z0-9._/-]+\z' -or $rel.StartsWith('/') -or ($rel -split '/') -contains '..' -or $rel -match '(?i)(?:\A|/)(?:\.godot|godot/gen|hulls|docs/shots|relay_|board/)') { continue }
      $src = Join-Path $srcRoot ($rel.Replace('/', $sep)); $dst = Join-Path $top ($rel.Replace('/', $sep))
      $si = Get-Item -LiteralPath $src -Force -ErrorAction SilentlyContinue
      if ($si -is [IO.FileInfo] -and -not ($si.Attributes -band [IO.FileAttributes]::ReparsePoint) -and -not (Test-Path -LiteralPath $dst)) { try { $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $dst)); [IO.File]::Copy($src, $dst, $false) } catch { } }
    }
  }
}
if ($FullCheckout -or $env:VS_T3_FULL_CHECKOUT -eq '1' -or $env:VS_T3_SPARSE_WORKTREE -eq '0') {
  if (Get-SparseEnabled $top) {
    if ($DryRun) { Write-Output "t3_worktree_setup: dry-run would disable sparse-checkout in $top"; exit 0 }
    $null = Invoke-WtGit $top @('sparse-checkout', 'disable')
  }
  Write-Output "t3_worktree_setup: full checkout active in $top"; exit 0
}
$mediaExt = @('png', 'jpg', 'jpeg', 'webp', 'mp4', 'gif', 'blend')
$liveMedia = @('contrib/codex/picket_astra_1122/export', 'contrib/opus/enginetest', 'contrib/opus/sound')
$patterns = @('/*', '!/docs/shots/', '!/docs/ship_pipeline/build_sheets/*/*', '/docs/ship_pipeline/build_sheets/*/checks.json', '!/contrib/muse/design/', '!/hulls_hi/', '!/rocks_hi/') + @($mediaExt | ForEach-Object { "!/contrib/**/*.$_" }) + @($liveMedia | ForEach-Object { "/$_/**" })
if ($DryRun) { Write-Output "t3_worktree_setup: dry-run would enable worktree-local sparse checkout in $top"; $patterns | ForEach-Object { Write-Output "pattern=$_" }; exit 0 }
$touched = $false
try {
  if (-not $sparseFile.StartsWith($gitDir + $sep, $cmp)) { throw "sparse file escapes linked git-dir: $sparseFile" }
  $wc = Invoke-WtGit $top @('config', '--bool', 'extensions.worktreeConfig') -AllowNonZero
  if ($wc.Code -ne 0 -or (($wc.Lines -join '').Trim() -ne 'true')) {
    $cfg = Join-Path $commonDir 'config'
    if ([IO.File]::Exists($cfg)) {
      $b = Invoke-WtGit $top @('config', '--file', $cfg, '--bool', 'core.bare') -AllowNonZero
      if ($b.Code -eq 0 -and (($b.Lines -join '').Trim() -eq 'true')) { throw 'shared config has core.bare=true' }
      $w = Invoke-WtGit $top @('config', '--file', $cfg, '--get', 'core.worktree') -AllowNonZero
      if ($w.Code -eq 0 -and (($w.Lines -join '').Trim() -ne '')) { throw 'shared config has core.worktree set' }
    }
    $null = Invoke-WtGit $top @('config', 'extensions.worktreeConfig', 'true')
  }
  foreach ($d in @('docs/shots', 'docs/ship_pipeline/build_sheets', 'contrib/muse/design', 'hulls_hi', 'rocks_hi', 'contrib')) {
    $fi = Get-Item -LiteralPath (Join-Path $top ($d.Replace('/', $sep))) -Force -ErrorAction SilentlyContinue
    if ($fi -and ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "excluded path is a link: $d" }
  }
  $emptyIdx = (@((Invoke-WtGit $top @('ls-files')).Lines | Where-Object { $_.Trim() -ne '' }).Count -eq 0)
  if (-not $emptyIdx) {
    $specs = @(':(literal)docs/shots/', ':(glob)docs/ship_pipeline/build_sheets/*/*', ':(exclude,glob)docs/ship_pipeline/build_sheets/*/checks.json', ':(literal)contrib/muse/design/', ':(literal)hulls_hi/', ':(literal)rocks_hi/') + @($mediaExt | ForEach-Object { ":(glob,icase)contrib/**/*.$_" }) + @($liveMedia | ForEach-Object { ":(exclude,literal,icase)$_/" })
    $dirty = @((Invoke-WtGit $top (@('-c', 'core.quotePath=false', 'status', '--porcelain=v1', '--untracked-files=all', '--') + $specs)).Lines | Where-Object { $_.Trim() -ne '' })
    if ($dirty.Count) { throw "dirty files under excluded path(s): $(($dirty | Select-Object -First 3) -join '; ')" }
  }
  $touched = $true
  $null = Invoke-WtGit $top @('config', '--worktree', 'core.sparseCheckout', 'true')
  $null = Invoke-WtGit $top @('config', '--worktree', 'core.sparseCheckoutCone', 'false')
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $sparseFile))
  [IO.File]::WriteAllText($sparseFile, (($patterns -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
  if (-not $emptyIdx) { $null = Invoke-WtGit $top @('sparse-checkout', 'reapply') }
  $cone = Invoke-WtGit $top @('config', '--bool', 'core.sparseCheckoutCone') -AllowNonZero
  if (-not (Get-SparseEnabled $top) -or (($cone.Lines -join '').Trim() -ne 'false')) { throw 'sparse state verification failed' }
  if (-not $emptyIdx) {
    foreach ($a in @('godot/project.godot', 'godot/rules/rules.gd', 'tools/ci/review_tier.js', '.github/workflows/checks.yml')) {
      $tr = Invoke-WtGit $top @('ls-tree', '--name-only', 'HEAD', '--', $a) -AllowNonZero
      if ($tr.Code -eq 0 -and (($tr.Lines -join '').Trim() -ceq $a) -and -not [IO.File]::Exists((Join-Path $top ($a.Replace('/', $sep))))) { throw "required anchor missing: $a" }
    }
  }
  Write-Output "t3_worktree_setup: worktree-local sparse checkout enabled in $top"
} catch {
  if ($touched) {
    $null = Invoke-WtGit $top @('sparse-checkout', 'disable') -AllowNonZero
    if (Get-SparseEnabled $top) {
      $null = Invoke-WtGit $top @('config', '--worktree', '--unset-all', 'core.sparseCheckout') -AllowNonZero
      $null = Invoke-WtGit $top @('config', '--worktree', '--unset-all', 'core.sparseCheckoutCone') -AllowNonZero
    }
  }
  Write-Output "t3_worktree_setup: fallback to full checkout ($($_.Exception.Message))"
}
exit 0
