# Refs #2926. Windows PowerShell 5.1, local Git only. Run via powershell -NoProfile -File.
$ErrorActionPreference = 'Stop'
$env:PC_RUNNER_TEST = '1'
$env:PC_TEST_GIT = ''
$env:PC_TEST_COMMAND_LINES = 'fixture'
$env:GIT_TERMINAL_PROMPT = '0'
$env:GIT_AUTHOR_NAME = 'Mirror Fixture'
$env:GIT_COMMITTER_NAME = $env:GIT_AUTHOR_NAME
$env:GIT_AUTHOR_EMAIL = 'fixture@example.invalid'
$env:GIT_COMMITTER_EMAIL = $env:GIT_AUTHOR_EMAIL
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library

function Check($condition, $message) { if (-not $condition) { throw $message } }
function Run-Git {
  $rows = @(Git $args)
  Check ($gitExit -eq 0) "git fixture failed: $(($rows + $gitStderr) -join ' ')"
  $rows
}
function Packs($dir) {
  Get-ChildItem -LiteralPath (Join-Path $dir 'objects/pack') -File -Filter 'pack-*.pack' | Sort-Object Name
}
function PackBytes($dir) { [long]((Packs $dir | Measure-Object Length -Sum).Sum) }
function PackNames($dir) { (Packs $dir | ForEach-Object Name) -join ' ' }
function Check-SharedBasePack($stage) {
  $laneFile = Get-FileIdentity $laneBasePack
  $sharedFile = Get-FileIdentity $sharedBasePack
  Check ($laneFile -and $sharedFile -and $laneFile.Id -eq $baseId -and $sharedFile.Id -eq $baseId -and $laneFile.Links -ge 2) `
    "$stage did not preserve the original hardlinked base pack"
}
function Commit-Fixture($repo, $name) {
  [IO.File]::WriteAllText((Join-Path $repo "$name.txt"), "$name`n")
  Run-Git -C $repo add "$name.txt"
  Run-Git -C $repo commit -qm $name
  Run-Git -C $repo rev-parse HEAD
}
function Run-Nightly($day, [switch]$Dry) {
  $env:PC_TEST_JANITOR_NOW = "2026-12-${day}T09:30:00Z"
  $argsForJanitor = if ($Dry) { '--dry-run' } else { '--nightly' }
  $output = @(& (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'janitor.ps1') $argsForJanitor)
  Check ($LASTEXITCODE -eq 0) ($output -join "`n")
  $output -join "`n"
}

$tempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\','/')
$fixture = Join-Path $tempRoot ('mirror-2926-' + [guid]::NewGuid().ToString('N'))
Check ((Split-Path -Parent ([IO.Path]::GetFullPath($fixture))) -eq $tempRoot) 'fixture must stay in TEMP'
$null = [IO.Directory]::CreateDirectory($fixture)
$passed = $false
try {
  $env:TEMP = $fixture
  $env:TMP = $fixture
  $env:USERPROFILE = $fixture
  $env:PC_RUN_TEMP = $fixture
  $env:PC_STEP_SCRATCH_PARENT = $fixture
  $env:PC_MIRROR_LOCK_WAIT_SECONDS = ''
  $root = Join-Path $fixture 'Downloads/voidsworn_test'
  $lane = Join-Path $root 'board_e'
  $shared = Join-Path $root 'repo-mirror.git'
  $mirror = Join-Path $root 'repo-mirror-e.git'
  $checkout = Join-Path $lane 'repo'
  $origin = Join-Path $fixture 'origin'
  $publishedTipFile = Join-Path $lane 'repo.published-tip.txt'
  $null = [IO.Directory]::CreateDirectory($lane)
  Run-Git init -q -b main $origin
  $bytes = New-Object byte[] 1048576
  [Random]::new(2926).NextBytes($bytes)
  [IO.File]::WriteAllBytes((Join-Path $origin 'old-asset.bin'), $bytes)
  Run-Git -C $origin add old-asset.bin
  Run-Git -C $origin commit -qm base
  $base = Run-Git -C $origin rev-parse HEAD
  Run-Git clone -q --mirror --no-local $origin $shared
  Run-Git clone -q --mirror --local $shared $mirror
  Run-Git --git-dir $mirror remote set-url origin $origin
  Run-Git --git-dir $mirror config fetch.unpackLimit 1
  $laneBasePack = (Packs $mirror).FullName
  $sharedBasePack = (Packs $shared).FullName
  $baseId = (Get-FileIdentity $sharedBasePack).Id
  Check-SharedBasePack 'fixture setup'
  Run-Git clone -q $origin $checkout
  $pub = Commit-Fixture $checkout 'published'
  [IO.File]::WriteAllText($publishedTipFile, $pub)
  # The receipt may be all that names the confirmed commit. Git still needs to fetch that exact SHA.
  Run-Git -C $checkout reset --quiet --hard $base
  $main = Commit-Fixture $origin 'advanced-main'
  $null = Git @('-C',$checkout,'cat-file','-e',$main)
  Check ($gitExit -ne 0) 'fixture did not strand new main outside the old checkout'

  $lease = Open-MirrorWriterLock $mirror 'fixture' 'prepare fixture' 0
  try {
    $env:GIT_TRACE_PACKET = (Join-Path $fixture 'exact.packet').Replace('\','/')
    $receipt = Receive-JobMirror $mirror $origin @('main','codex/issue-2926') @('main') 1
    Check ($receipt.tips['main'] -eq $main) 'lane prepare did not pin advanced main'
    $fetchHead = Read (Join-Path $mirror 'FETCH_HEAD')
    $afterOrigin = PackBytes $mirror
    Check ($afterOrigin -lt 1MB + 32KB) "exact fetch copied old assets: $afterOrigin bytes total"

    $env:GIT_TRACE_PACKET = (Join-Path $fixture 'published.packet').Replace('\','/')
    Preserve-LastPublication $checkout $mirror
    $ref = "refs/voidsworn/published/$pub"
    Check ((Run-Git --git-dir $mirror rev-parse --verify $ref) -eq $pub) 'confirmed publication was not kept'
    Check ((Read (Join-Path $mirror 'FETCH_HEAD')) -ceq $fetchHead) 'local fetch changed the origin receipt'
    $delta = (PackBytes $mirror) - $afterOrigin
    Check ($delta -gt 0 -and $delta -lt 32KB) "local publication copied old assets: $delta bytes"
    $trace = Read $env:GIT_TRACE_PACKET
    Check ($trace -match ("fetch> have " + $base) -and $trace -match ("fetch< ACK " + $base)) 'no shared base acknowledged in packet trace'

    $snapshot = PackNames $mirror
    $env:GIT_TRACE_PACKET = (Join-Path $fixture 'warm.packet').Replace('\','/')
    $null = Receive-JobMirror $mirror $origin @('main','codex/issue-2926') @('main') 1
    Preserve-LastPublication $checkout $mirror
    Check ((PackNames $mirror) -ceq $snapshot) 'up-to-date prepare wrote a new pack'
    Check ((Read $env:GIT_TRACE_PACKET) -notmatch '(?m)fetch< packfile\s*$') 'up-to-date prepare transferred a pack'
    Write-Host "PASS lane prepare: shared base acknowledged, publication added $delta bytes, warm repeat added zero packs"
  } finally { $lease.Dispose(); $env:GIT_TRACE_PACKET = '' }

  # Build 17+ small packs through real incremental fetches. The oldest, largest pack is left in place.
  for ($i = 1; $i -le 17; $i++) {
    Run-Git -C $origin commit --allow-empty -qm "small-$i"
    Run-Git --git-dir $mirror fetch -q --no-auto-maintenance --no-tags --refmap= origin '+refs/heads/main:refs/heads/main'
  }
  $snapshot = PackNames $mirror
  $before = @(Packs $mirror).Count
  Check ($before -gt 16) 'fixture did not make enough packs'
  $refs = (Run-Git --git-dir $mirror show-ref) -join "`n"
  $env:PC_TEST_MIRROR = $mirror
  $env:PC_TEST_SPACE_FREE_MB = '4096'
  $env:PC_TEST_JANITOR_RAM_MIB = '32768'
  $work = Join-Path $root 'work217'
  $null = [IO.Directory]::CreateDirectory($work)
  [IO.File]::WriteAllText((Join-Path $work 'runner_settings.txt'), "min_free_gb=2`njanitor_free_gb=2`n")
  $laneGuard = Join-Path $lane 'repo.checkout.lock'
  $preview = Run-Nightly '01' -Dry
  Check ($preview -match 'would run nightly git repack under the mirror lock' -and -not (Test-Path -LiteralPath $laneGuard)) $preview
  Check ((PackNames $mirror) -ceq $snapshot) 'dry run changed packs'

  $busy = Open-CleanupLock $laneGuard
  try {
    $output = Run-Nightly '02'
    Check ($output.Contains("nightly git gc skipped $mirror") -and (PackNames $mirror) -ceq $snapshot) $output
  } finally { $busy.Dispose() }
  $busy = Open-MirrorWriterLock $mirror 'fixture' 'hold busy mirror' 0
  try {
    $output = Run-Nightly '03'
    Check ($output -match 'shared repo copy stayed locked' -and (PackNames $mirror) -ceq $snapshot) $output
  } finally { $busy.Dispose() }
  $env:PC_TEST_SPACE_FREE_MB = '2048'
  $output = Run-Nightly '04'
  Check ($output -match 'nightly git repack skipped .* disk free' -and (PackNames $mirror) -ceq $snapshot) $output
  $env:PC_TEST_SPACE_FREE_MB = '4096'
  $output = Run-Nightly '05'
  Check ($output.Contains("nightly git repack done: $mirror")) $output
  $after = @(Packs $mirror).Count
  Check ($after -le 16 -and $after -lt $before) "idle mirror packs did not compact: $before to $after"
  Check-SharedBasePack 'geometric repack'
  Check (((Run-Git --git-dir $mirror show-ref) -join "`n") -ceq $refs) 'geometric repack changed refs'

  # The small lane store takes the GC path next night. Give the shared source a second pack too, so GC can rewrite it.
  Run-Git --git-dir $shared -c fetch.unpackLimit=1 fetch -q --no-auto-maintenance --no-tags --refmap= origin '+refs/heads/main:refs/heads/main'
  Check (@(Packs $shared).Count -gt 1) 'fixture did not give the shared source a second pack'
  $output = Run-Nightly '06'
  Check ($output.Contains("nightly git gc done: $mirror") -and $output.Contains("nightly git gc done: $shared")) $output
  Check-SharedBasePack 'next night GC'
  Check (((Run-Git --git-dir $mirror show-ref) -join "`n") -ceq $refs) 'nightly GC changed refs'
  $null = Run-Git --git-dir $mirror fsck --full --no-dangling
  Write-Host "PASS janitor: dry, active lane, writer lock and tight disk left packs alone; idle mirror compacted $before to $after and kept the same hardlinked base after next night GC"
  $passed = $true
} finally {
  $env:TEMP = $tempRoot
  if ($passed -and -not $env:PC_KEEP_MIRROR_FIXTURE) { Remove-Item -LiteralPath $fixture -Recurse -Force }
  else { Write-Host "Evidence kept in $fixture" }
}
