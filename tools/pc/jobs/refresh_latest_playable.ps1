# Issue 4841 (R603): keeps one warm work in progress build of green main in build\latest-playable for Ryan to try. Windows PowerShell 5.1.
#   powershell -NoProfile -ExecutionPolicy Bypass -File refresh_latest_playable.ps1 [-Force]
# Exit 0: swapped in, or already current. Exit 3: held, nothing was changed. Exit 1: failed, and the old build is still there.
# It never touches build\export, build\export-*-staged or build\godot (it reads the built ships there). -Force builds with no change.
param([string]$PcRoot = "$env:USERPROFILE\Downloads\voidsworn_test", [string]$Game = 'Voidsworn', [switch]$Force)
$ErrorActionPreference = 'Stop'
$pc = Split-Path -Parent $PSScriptRoot
$build = Join-Path $PcRoot 'build'
$live = Join-Path $build 'latest-playable'
$prev = "$live-prev"
$stamp = [DateTime]::UtcNow.ToString('yyyyMMdd_HHmmss')
$jobs = Join-Path $PcRoot 'playtest_export'
$attempt = Join-Path $jobs "out_wip_$stamp"
$repo = Join-Path $attempt 'new'
$project = Join-Path $repo 'godot'
$candidate = "$live-new-$stamp"
$status = Join-Path $attempt 'status.txt'

function Test-GameRunning { return [bool](Get-Process -Name $Game, "$Game.console" -ErrorAction SilentlyContinue) }
function Get-Hold {
  $go = Join-Path $PcRoot 'gpu_go.txt'
  if (![IO.File]::Exists($go) -or "$([IO.File]::ReadAllLines($go) | Select-Object -First 1)" -notmatch '\AGPU cleared(\s*:.*)?\z') { return 'gpu_go.txt is not cleared' }
  if (Test-GameRunning) { return "$Game is running" }
  $floor = ([IO.File]::ReadAllText((Join-Path $pc 'facts.json')) | ConvertFrom-Json).disk.laneLaunchGb
  $free = [Math]::Floor([IO.DriveInfo]::new([IO.Path]::GetPathRoot($PcRoot)).AvailableFreeSpace / 1GB)
  if (!$floor -or $free -lt $floor) { return "$free GB is free and the floor is $floor GB" }
}
function Get-GitHub([string]$Route, [string[]]$Query) {
  $text = & gh api --hostname github.com --method GET "repos/rcbailey12/voidsworn/$Route" @Query
  if ($LASTEXITCODE) { throw "GitHub did not answer $Route" }
  return ($text -join "`n") | ConvertFrom-Json
}
function Invoke-Step([string]$Name, [scriptblock]$Run) {
  Write-Output $Name
  "$([DateTime]::UtcNow.ToString('o')) $Name" | Out-File -FilePath $status -Append -Encoding utf8
  $global:LASTEXITCODE = 0
  $ErrorActionPreference = 'Continue'   # a line on stderr is no failure in 5.1
  & $Run 2>&1 | ForEach-Object { "$_" } | Out-File -FilePath $status -Append -Encoding utf8
  if ($LASTEXITCODE) { throw "$Name ended with exit $LASTEXITCODE, see $status" }
}
function Invoke-Tool([string]$File) { & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot $File) @args }
# Only this job's own rebuildable folders (RULEBOOK 3.3): checkouts and candidates of this run and of one that was stopped. The logs stay.
function Clear-Leftovers {
  if (![IO.Directory]::Exists($live) -and [IO.Directory]::Exists($prev)) { [IO.Directory]::Move($prev, $live) }   # a swap that stopped halfway
  foreach ($old in [IO.Directory]::GetDirectories($jobs, 'out_wip_*')) {
    $checkout = Join-Path $old 'new'
    if (![IO.Directory]::Exists($checkout)) { continue }
    # The shared donors are hard-linked in here, so their links go first. When that throws, the checkout stays whole.
    if ([IO.Directory]::Exists("$checkout\godot")) { Clear-SharedImportLinks "$checkout\godot" }
    Remove-Item -LiteralPath $checkout -Recurse -Force
    & git --git-dir "$PcRoot\repo-mirror.git" update-ref -d "refs/voidsworn/checkouts/playtest_export/$(Split-Path -Leaf $old)/new"
  }
  foreach ($old in [IO.Directory]::GetDirectories($build, 'latest-playable-new-*')) { Remove-Item -LiteralPath $old -Recurse -Force }
}

foreach ($dir in $jobs, $build) { $null = [IO.Directory]::CreateDirectory($dir) }
try { $lock = [IO.File]::Open("$live.lock", 'OpenOrCreate', 'ReadWrite', 'None') } catch [IO.IOException] { Write-Output 'HELD: another refresh is running'; exit 3 }
try {
  $why = Get-Hold
  if ($why) { Write-Output "HELD: $why"; exit 3 }
  . (Join-Path $pc 'shared_godot_import.ps1')
  Clear-Leftovers
  $pin = @((Get-GitHub 'actions/workflows/main_checks.yml/runs' '-f', 'branch=main', '-f', 'status=success', '-F', 'per_page=1').workflow_runs)[0].head_sha
  if ($pin -cnotmatch '\A[0-9a-f]{40}\z') { throw 'no green main run was found' }
  $tree = @((Get-GitHub "git/trees/$pin").tree | Where-Object { $_.path -ceq 'godot' })[0].sha
  if (!$tree) { throw "GitHub lists no godot/ folder at $pin" }
  $inputs = "$tree $((Get-FileHash -LiteralPath "$build\godot\gen\manifest.json").Hash)"   # a published ship changes no file in git
  if (!$Force -and [IO.File]::Exists("$live\wip_receipt.json") -and ([IO.File]::ReadAllText("$live\wip_receipt.json") | ConvertFrom-Json).inputs -ceq $inputs) {
    Write-Output "Already current: godot/ and the built ships have not changed up to $pin"
    exit 0
  }

  $null = [IO.Directory]::CreateDirectory($attempt)
  Invoke-Step "checkout $pin" { Invoke-Tool opus_job_head.ps1 checkout $attempt new $pin }
  $date = & git -C $repo log -1 --format=%cI
  Invoke-Step 'copy the built ships' {
    & robocopy.exe "$build\godot\gen" "$project\gen" /E /NFL /NDL /NJH /NJS /R:1 /W:1
    if ($LASTEXITCODE -lt 8) {
      & robocopy.exe "$build\godot\assets\ships" "$project\assets\ships" /E /XC /XN /XO /XF manifest.json README.md a4_props.gd *.uid /XD test previews detail /NFL /NDL /NJH /NJS /R:1 /W:1
    }
    $global:LASTEXITCODE = [int]($LASTEXITCODE -ge 8)
  }
  # It fails when a ship was published during the copy, so no hull sits beside the cache of another.
  Invoke-Step 'hash the ships' { Invoke-Tool exe3055_ships_snapshot.ps1 -Action hash -Destination $project -HashFile "$attempt\ships_sha256.txt" }
  Invoke-Step 'tracked files' { Invoke-Tool opus_job_head.ps1 tracked $repo }
  Invoke-Step 'stamp build_info.json' { Push-Location $repo; try { & "$PSScriptRoot\g2_playtest_capture.bat" prepare $pin $date } finally { Pop-Location } }
  $godot = [IO.File]::ReadAllLines("$PcRoot\godot_path.txt")[0].Trim()
  # Not through Invoke-Step: this helper needs its errors to stop it. A miss only makes the import below a cold one.
  (Invoke-SharedExportImportSeed $PcRoot $project $godot '--headless --import').Lines | Out-File -FilePath $status -Append -Encoding utf8
  foreach ($name in 'G2_NO_PROMOTE', 'G2_PROMOTE_CHECK', 'G2_PROMOTE_ONLY_IDLE', 'G2_KEEP_ISSUE', 'G2_EXPORT_HEADLESS', 'TMO_SHARED_IMPORT', 'PC_REAL_PROFILE', 'PC_KEEP_GODOT_PROFILE') { [Environment]::SetEnvironmentVariable($name, $null) }
  $env:PC_GPU_ISSUE, $env:PC_GPU_MODE = '4841', 'none'
  Invoke-Step 'import' { & "$pc\tmo.bat" 5400 $godot --headless --path $project --import }
  $env:PC_GPU_MODE = $null
  # A folder of its own: g2_export.bat promotes nothing when G2_EXPORT_TO is set.
  $env:G2_EXPORT_TO, $env:G2_SEEDED_PROJECT, $env:G2_LOG = $candidate, $project, "$attempt\g2_export_log.txt"
  Invoke-Step 'export' { Push-Location $build; try { & "$PSScriptRoot\g2_export.bat" $project } finally { Pop-Location } }

  # The two official launchers use the real saves, and so would a double-click on Voidsworn.exe. Godot reads override.cfg beside the exe.
  Remove-Item -Path "$candidate\Play_Voidsworn*.bat" -Force
  [IO.File]::WriteAllText("$candidate\override.cfg", "[application]`nconfig/custom_user_dir_name=`"Voidsworn_WIP`"`n")
  Copy-Item -LiteralPath (Join-Path $pc 'Play_Latest_WIP.bat') -Destination $candidate
  $day = [DateTimeOffset]::Parse($date).UtcDateTime.ToString('yyyy-MM-dd HH:mm')
  [IO.File]::WriteAllLines("$candidate\WHATS_NEW.txt", [string[]](@('Voidsworn, work in progress', "Commit $pin, $day UTC", '', 'Start it with Play_Latest_WIP.bat.',
    'It keeps its own saves in Downloads\voidsworn_test\wip_profile. Your real saves stay as they are.',
    'The 8/8 Visual Gate has not run on this build, so some of it can look or play wrong.', '', 'The last 10 changes:') + (& git -C $repo log -10 '--format=- %s')))
  @{ commit = $pin; commit_date = $date; inputs = $inputs; built_utc = [DateTime]::UtcNow.ToString('o') } | ConvertTo-Json | Out-File -FilePath "$candidate\wip_receipt.json" -Encoding ascii

  $until = [DateTime]::UtcNow.AddHours(4)
  while (Test-GameRunning) { if ([DateTime]::UtcNow -ge $until) { throw "$Game ran for 4 hours, so the old build stays" }; Start-Sleep -Seconds 30 }
  # One older build stays for a way back. A move inside build\ is whole or not at all, and Clear-Leftovers undoes half a swap.
  if ([IO.Directory]::Exists($live)) {
    if ([IO.Directory]::Exists($prev)) { Remove-Item -LiteralPath $prev -Recurse -Force }
    [IO.Directory]::Move($live, $prev)
  }
  [IO.Directory]::Move($candidate, $live)
  Write-Output "OK: $live is $pin"
} catch {
  Write-Output "FAILED: $($_.Exception.Message)"
  exit 1
} finally {
  try { if ([IO.Directory]::Exists($attempt)) { Clear-Leftovers } } catch { Write-Output "A leftover stays for the next run: $($_.Exception.Message)" }
  $lock.Dispose()
}
