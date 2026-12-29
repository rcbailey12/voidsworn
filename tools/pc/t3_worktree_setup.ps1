# Issue 4992: optional worktree-local sparse checkout for new T3 worktrees (PowerShell 5.1+).
# Never alters parent t3_neon or any primary checkout; excludes archived media only while keeping JSON, scripts and docs.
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
  if ($r.Code -eq 1) { return $false }
  if ($r.Code -ne 0) { throw ("git config core.sparseCheckout failed (exit {0}): {1}" -f $r.Code, ($r.Lines -join ' ')) }
  return (($r.Lines -join '').Trim() -eq 'true')
}
function Test-HasSkipped([string]$Dir) {
  $r = Invoke-WtGit $Dir @('ls-files', '-t')
  return (@($r.Lines | Where-Object { $_ -cmatch '\AS ' }).Count -gt 0)
}
function Restore-FullWorktree([string]$Dir) {
  $null = Invoke-WtGit $Dir @('sparse-checkout', 'disable')
  if (Get-SparseEnabled $Dir) { throw "core.sparseCheckout is still true after disable in $Dir" }
  if (Test-HasSkipped $Dir) { throw "skip-worktree entries remain after disable in $Dir" }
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
  if ((Get-SparseEnabled $top) -or (Test-HasSkipped $top)) {
    if ($DryRun) { Write-Output "t3_worktree_setup: dry-run would disable sparse-checkout in $top"; exit 0 }
    Restore-FullWorktree $top
  }
  Write-Output "t3_worktree_setup: full checkout active in $top"; exit 0
}
$mediaDirs = @('docs/shots', 'docs/ship_pipeline/build_sheets', 'hulls_hi', 'rocks_hi', 'contrib')
$mediaExt = @('png', 'jpg', 'jpeg', 'webp', 'mp4', 'gif', 'blend', 'wav')
$liveMedia = @('contrib/codex/picket_astra_1122/export', 'contrib/opus/enginetest', 'contrib/opus/sound')
$patterns = @('/*') + @($mediaDirs | ForEach-Object { $d = $_; $mediaExt | ForEach-Object { "!/$d/**/*.$_" } }) + @($liveMedia | ForEach-Object { "/$_/**" })
if ($DryRun) { Write-Output "t3_worktree_setup: dry-run would enable worktree-local sparse checkout in $top"; $patterns | ForEach-Object { Write-Output "pattern=$_" }; exit 0 }
$touched = $false
try {
  if (-not $sparseFile.StartsWith($gitDir + $sep, $cmp)) { throw "sparse file escapes linked git-dir: $sparseFile" }
  $wc = Invoke-WtGit $top @('config', '--bool', 'extensions.worktreeConfig') -AllowNonZero
  if ($wc.Code -gt 1) { throw ("git config extensions.worktreeConfig failed (exit {0}): {1}" -f $wc.Code, ($wc.Lines -join ' ')) }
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
  foreach ($d in $mediaDirs) {
    $fi = Get-Item -LiteralPath (Join-Path $top ($d.Replace('/', $sep))) -Force -ErrorAction SilentlyContinue
    if ($fi -and ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "excluded path is a link: $d" }
  }
  $emptyIdx = (@((Invoke-WtGit $top @('ls-files')).Lines | Where-Object { $_.Trim() -ne '' }).Count -eq 0)
  if (-not $emptyIdx) {
    $specs = @($mediaDirs | ForEach-Object { $d = $_; $mediaExt | ForEach-Object { ":(glob,icase)$d/**/*.$_" } }) + @($liveMedia | ForEach-Object { ":(exclude,literal,icase)$_/" })
    $dirty = @((Invoke-WtGit $top (@('-c', 'core.quotePath=false', 'status', '--porcelain=v1', '--untracked-files=all', '--') + $specs)).Lines | Where-Object { $_.Trim() -ne '' })
    if ($dirty.Count) { throw "dirty media files under excluded path(s): $(($dirty | Select-Object -First 3) -join '; ')" }
  }
  $touched = $true
  $null = Invoke-WtGit $top @('config', '--worktree', 'core.sparseCheckout', 'true')
  $null = Invoke-WtGit $top @('config', '--worktree', 'core.sparseCheckoutCone', 'false')
  $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $sparseFile))
  [IO.File]::WriteAllText($sparseFile, (($patterns -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
  if (-not $emptyIdx) { $null = Invoke-WtGit $top @('sparse-checkout', 'reapply') }
  $cone = Invoke-WtGit $top @('config', '--bool', 'core.sparseCheckoutCone')
  if (-not (Get-SparseEnabled $top) -or (($cone.Lines -join '').Trim() -ne 'false')) { throw 'sparse state verification failed' }
  if (-not $emptyIdx) {
    foreach ($a in @('godot/project.godot', 'godot/rules/rules.gd', 'tools/ci/review_tier.js', '.github/workflows/checks.yml', 'docs/shots/reporting_2026_11/station_audit.json')) {
      $tr = Invoke-WtGit $top @('ls-tree', '--name-only', 'HEAD', '--', $a) -AllowNonZero
      if ($tr.Code -eq 0 -and (($tr.Lines -join '').Trim() -ceq $a) -and -not [IO.File]::Exists((Join-Path $top ($a.Replace('/', $sep))))) { throw "required anchor missing: $a" }
    }
  }
  Write-Output "t3_worktree_setup: worktree-local sparse checkout enabled in $top"
} catch {
  $reason = $_.Exception.Message
  if ($touched) {
    try { Restore-FullWorktree $top } catch { [Console]::Error.WriteLine("t3_worktree_setup: restore failed after ($reason): $($_.Exception.Message)"); exit 1 }
  } elseif ((Get-SparseEnabled $top) -or (Test-HasSkipped $top)) {
    [Console]::Error.WriteLine("t3_worktree_setup: sparse state remains active after ($reason)"); exit 1
  }
  Write-Output "t3_worktree_setup: fallback to full checkout ($reason)"
}
exit 0
