# Issue 2389, R417. Seed new lanes from the existing local mirror. Never refresh or replace an existing path.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library

function Invoke-SetupGit {
  & git.exe @args
  if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed (exit $LASTEXITCODE)" }
}
function Assert-SetupSpace([long]$DiskBytes, [long]$RamBytes) {
  Write-Host ('C: has {0:N1} GB free. Free RAM is {1:N1} GB.' -f ($DiskBytes / 1GB), ($RamBytes / 1GB))
  if ($DiskBytes -lt 150GB) { throw 'C: needs at least 150 GB free to set up lanes G to J. Nothing changed.' }
}
function New-SetupStage([string]$Root) {
  Join-Path $Root ('lane-setup-stage-' + [guid]::NewGuid().ToString('N'))
}

try {
  $ram = & node.exe -p "require('node:os').freemem()"
  if ($LASTEXITCODE -ne 0 -or "$ram" -notmatch '^\d+$') { throw 'could not read free physical RAM' }
  Assert-SetupSpace ([IO.DriveInfo]::new('C').AvailableFreeSpace) ([long]$ram)
  $root = [IO.Path]::GetFullPath((Join-Path $env:USERPROFILE 'Downloads\voidsworn_test'))
  Assert-PlainDirectory (Get-Item -LiteralPath $root -Force)
  $source = Repo-Mirror
  Assert-PlainDirectory (Get-Item -LiteralPath $source -Force)
  $gameOrigin = 'https://github.com/rcbailey12/voidsworn'
  $tools = Split-Path -Parent $PSScriptRoot
  $shell = (Get-Process -Id $PID).Path
  $env:GIT_TERMINAL_PROMPT = '0'

  foreach ($lane in 'g','h','i','j') {
    $board = Join-Path $root "board_$lane"
    $build = Join-Path $root ('build_' + [char]([int][char]$lane + 1))
    $repo = Join-Path $board 'repo'
    $mirror = Repo-Mirror "board_$lane"
    $null = [IO.Directory]::CreateDirectory($board)
    Assert-PlainDirectory (Get-Item -LiteralPath $board -Force)
    $checkoutLock = [IO.File]::Open("$repo.checkout.lock", 'OpenOrCreate', 'ReadWrite', 'None')
    try {
      if (-not (Test-Path -LiteralPath $mirror)) {
        $stage = New-SetupStage $root
        $sourceLock = Open-MirrorWriterLock $source "lane-setup-$lane" 'seed new lane mirror' 30
        try {
          Invoke-SetupGit init -q --bare --template= $stage
          # Setup has no assigned issue yet. Seed just main, using the same refspec builder as the runner.
          $spec = Get-JobMirrorRefspecs @('main')
          $fetch = Invoke-MirrorFetch $stage $source @($spec) 180 -NativeGit
          if ($fetch.Code -ne 0) { throw "local main seed failed (git exit $($fetch.Code))" }
          Invoke-SetupGit --git-dir $stage symbolic-ref HEAD refs/heads/main
        }
        finally { $sourceLock.Dispose() }
        Invoke-SetupGit --git-dir $stage config remote.origin.url $gameOrigin
        Invoke-SetupGit --git-dir $stage config remote.origin.fetch $spec
        [IO.Directory]::Move($stage, $mirror)
        Write-Host "Created $mirror"
      } else {
        Assert-PlainDirectory (Get-Item -LiteralPath $mirror -Force)
        if ((Invoke-SetupGit --git-dir $mirror rev-parse --is-bare-repository) -ne 'true' -or
            (Invoke-SetupGit --git-dir $mirror remote get-url origin) -ne $gameOrigin) { throw "kept unexpected mirror $mirror" }
        Write-Host "Kept $mirror"
      }

      if (-not (Test-Path -LiteralPath $repo)) {
        $stage = New-SetupStage $root
        $mirrorLock = Open-MirrorWriterLock $mirror "lane-setup-$lane" 'seed new lane checkout' 30
        try { Invoke-SetupGit clone -q -c core.autocrlf=false --local --template= --no-checkout --single-branch --branch main --no-tags $mirror $stage }
        finally { $mirrorLock.Dispose() }
        Invoke-SetupGit -C $stage remote set-url origin $gameOrigin
        Invoke-SetupGit -C $stage config core.sparseCheckout true
        Invoke-SetupGit -C $stage config core.sparseCheckoutCone false
        $patterns = @(Code-CheckoutPatterns $codeCheckoutDirs)
        $null = [IO.Directory]::CreateDirectory((Join-Path $stage '.git/info'))
        Put (Join-Path $stage '.git/info/sparse-checkout') (($patterns -join "`n") + "`n")
        Invoke-SetupGit -C $stage checkout --quiet main
        [IO.Directory]::Move($stage, $repo)
        Write-Host "Created $repo"
      } else {
        Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $repo '.git') -Force)
        Write-Host "Kept $repo"
      }

      if (-not (Test-Path -LiteralPath $build)) {
        $stage = New-SetupStage $root
        & robocopy.exe $tools (Join-Path $stage 'tools') /E /COPY:DAT /DCOPY:DAT /R:1 /W:1 /XJ /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -lt 0 -or $LASTEXITCODE -ge 8) { throw "tools copy failed (robocopy exit $LASTEXITCODE)" }
        & $shell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $stage 'tools/pc/runner_common.ps1') hashwrite (Join-Path $stage 'tools/pc') (Join-Path $stage 'runner_hashes.txt')
        if ($LASTEXITCODE -ne 0) { throw 'runner hashes were not written' }
        [IO.Directory]::Move($stage, $build)
        Write-Host "Created $build"
      } else {
        Assert-PlainDirectory (Get-Item -LiteralPath (Join-Path $build 'tools/pc') -Force)
        if (-not (Test-Path -LiteralPath (Join-Path $build 'runner_hashes.txt') -PathType Leaf)) { throw "kept $build, but it has no runner_hashes.txt" }
        Write-Host "Kept $build"
      }
    } finally { $checkoutLock.Dispose() }
  }
  Write-Host 'G to J are set up. Refresh tools_live from main before starting these lanes.'
} catch {
  Write-Host "Setup stopped: $($_.Exception.Message)"
  exit 1
}
