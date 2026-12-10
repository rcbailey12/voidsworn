# No credentials, real game, network or live lane work. Real Git against a TEMP checkout.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'queue_1202.ps1') -Library
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
function Cleanup-Paused { return $false } # No live PC state belongs to the fixture.
function Assert-Test($condition, $message) { if (-not $condition) { throw $message } }
$legacy = '2026-12-02T14:00:00Z STARTED 500 r1 on lane A (build_b, board\repo), model gpt-6.2-sol [q1202]'
$lines = @('# Board queue', '500 1 gpt-6.2-sol', '500 1 gpt-6.2-sol fast', '500 2 gpt-6.2-sol fast ab')
$rows = @(Get-CodexQueueRows $lines $legacy)
Assert-Test ($rows.Count -eq 3 -and $rows[0].Used -and $rows[1].Used -and -not $rows[2].Used -and
  $rows[2].Fast -and $rows[2].AB -and $rows[2].Run -eq '2') 'used numbers must be refused; a free number must remain eligible'
$history = @($legacy, "2026-12-02T14:00:03Z REFUSED 500 r1 already has a STARTED line $($rows[0].Receipt)",
  "2026-12-02T14:00:03Z REFUSED 500 r1 already has a STARTED line $($rows[1].Receipt)",
  "2026-12-02T14:00:15Z STARTED 500 r2 on lane B (build_c, board_b\repo), model gpt-6.2-sol $($rows[2].Receipt)") -join "`r`n"
Assert-Test (@(Get-CodexQueueRows $lines $history).Count -eq 0) 'recorded starts and refusals should not repeat on polling'
$rows = @(Get-CodexQueueRows ($lines + '500 2 gpt-6.2-sol fast ab') $history)
Assert-Test ($rows.Count -eq 1 -and $rows[0].Used) 'an identical appended row must be refused loudly too'
Write-Output 'PASS dispatcher refuses duplicate run numbers once per row and leaves the next run eligible'

$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$fixture = Join-Path $temp ('runner-recovery-' + [guid]::NewGuid().ToString('N'))
$repo = Join-Path $fixture 'repo'
$out = Join-Path $fixture 'issue-500'
$null = New-Item -ItemType Directory -Path $repo,$out
$branch = 'codex/issue-500'
$run = [guid]::NewGuid().ToString('N')
try {
  $board = Join-Path $fixture 'board'
  $gpuQueue = Join-Path $fixture 'queue'
  $null = New-Item -ItemType Directory -Path (Join-Path $gpuQueue 'running')
  $facts = Get-PcFacts
  Put (Join-Path $gpuQueue 'unmarked.bat') '@exit /b 0'
  Assert-Test (-not (Get-GpuGuard $fixture)) 'an unmarked batch has no effect on Codex'
  Put (Join-Path $gpuQueue 'staged.bat') 'rem PC_GPU_QUEUE=staged'
  Assert-Test (Get-GpuGuard $fixture) 'a marked queued batch engages the GPU guard'
  [IO.File]::Move((Join-Path $gpuQueue 'staged.bat'), (Join-Path $gpuQueue 'running/staged.bat'))
  Assert-Test (Get-GpuGuard $fixture) 'a marked running batch engages the GPU guard'
  foreach ($lane in $facts.lanes.ids.ToCharArray()) {
    Assert-Test ((Test-GpuGuardHold ([string]$lane) $facts $true) -eq ($lane -in 'A','B')) "wrong GPU guard on lane $lane"
    Assert-Test (-not (Test-GpuGuardHold ([string]$lane) $facts $false)) "lane $lane is held without GPU work"
  }
  Write-Output 'PASS queued or running GPU work guards A and B only'
  $earlier = Join-Path $fixture 'board\issue-500'
  $null = New-Item -ItemType Directory -Path $earlier
  Put (Join-Path $board 'lane_dispatch_1201.txt') $legacy
  Put (Join-Path $earlier 'status.json') '{"status":"failed","started":"2026-12-02T14:00:00Z"}'
  & (Join-Path $PSScriptRoot 'queue_wait_1202.ps1') -PcRoot $fixture -Issue 500 -AfterRun 1 -Line '500 2 gpt-6.2-sol'
  Assert-Test ($LASTEXITCODE -eq 0 -and (Read (Join-Path $board 'queue_1202.txt')) -ceq '500 2 gpt-6.2-sol') 'after-run waiter did not enqueue the free run'
  & (Join-Path $PSScriptRoot 'queue_wait_1202.ps1') -PcRoot $fixture -Issue 500 -AfterRun 1 -Line '500 1 gpt-6.2-sol'
  Assert-Test ($LASTEXITCODE -eq 3 -and (Read (Join-Path $board 'queue_wait_1202.txt')) -match 'refused.*already has a STARTED') 'waiter did not refuse a reused run'
  Write-Output 'PASS after-run waiter reads the dispatch receipt and refuses reused run numbers'
  $script:out = $out
  Must-Git @('-C',$repo,'init','-q','-b',$branch)
  Must-Git @('-C',$repo,'config','user.name','Runner Fixture')
  Must-Git @('-C',$repo,'config','user.email','runner@example.invalid')
  Must-Git @('-C',$repo,'config','core.autocrlf','false')
  Put (Join-Path $repo '.gitignore') "kept.cache`n"
  Put (Join-Path $repo 'track.txt') "base`n"
  Must-Git @('-C',$repo,'add','-A')
  Must-Git @('-C',$repo,'commit','-qm','fixture base')
  $base = @(Git @('-C',$repo,'rev-parse','HEAD'))[0]
  Put (Join-Path $out 'base_commit.txt') $base
  Put (Join-Path $out 'run_checkout.txt') $run
  Put (Join-Path $out 'status.json') (@{run=$run; status='failed'; branch=$branch} | ConvertTo-Json)
  Put (Join-Path $repo 'committed.txt') "agent commit`n"
  Must-Git @('-C',$repo,'add','committed.txt')
  Must-Git @('-C',$repo,'commit','-qm','agent commit')
  Put (Join-Path $repo 'track.txt') "staged`n"
  Must-Git @('-C',$repo,'add','track.txt')
  Put (Join-Path $repo 'track.txt') "unstaged`n"
  $binary = [byte[]](26,0,14,240,9)
  [IO.File]::WriteAllBytes((Join-Path $repo 'new binary.bin'),$binary)
  Put (Join-Path $repo 'kept.cache') 'ignored cache'
  Complete-CodexFailedRun $repo $out (@{run=$run; status='failed'; branch=$branch})
  $status = @(Git @('-C',$repo,'status','--porcelain'))
  Assert-Test ($gitExit -eq 0 -and $status.Count -eq 0) 'checkout was not cleaned'
  Assert-Test ((Read (Join-Path $repo 'kept.cache')) -ceq 'ignored cache') 'cleanup removed an ignored cache'
  $saved = Join-Path $out "failed-run-$run"
  Assert-Test ((Read (Join-Path $saved 'staged.patch')) -match '\+staged') 'earlier staged bytes were not saved'
  Assert-Test (Test-Path -LiteralPath (Join-Path $saved 'commits.bundle')) 'local commits were not bundled'
  $restore = Join-Path $fixture 'restored'
  Must-Git @('-C',$repo,'worktree','add','-q','--detach',$restore,$base)
  Must-Git @('-C',$restore,'apply','--binary',(Join-Path $saved 'failed_run.patch'))
  Assert-Test ((Read (Join-Path $restore 'track.txt')) -ceq 'unstaged') 'patch lost unstaged bytes'
  Assert-Test ((Read (Join-Path $restore 'committed.txt')) -ceq 'agent commit') 'patch lost committed bytes'
  Assert-Test (([IO.File]::ReadAllBytes((Join-Path $restore 'new binary.bin')) -join ',') -ceq ($binary -join ',')) 'patch lost binary data'
  Complete-CodexFailedRun $repo $out (@{run=$run; status='failed'; branch=$branch})
  Write-Output 'PASS failed-run patch restores committed, unstaged and binary work. The staged patch and commit bundle are separate and the lane is clean.'

  $run = [guid]::NewGuid().ToString('N')
  $base = @(Git @('-C',$repo,'rev-parse','HEAD'))[0]
  Put (Join-Path $out 'base_commit.txt') $base
  Put (Join-Path $out 'run_checkout.txt') $run
  Put (Join-Path $out 'status.json') (@{run=$run; status='running'; branch=$branch; reason=''; finished=''; commit=''} | ConvertTo-Json)
  Put (Join-Path $repo 'orphan.txt') 'orphaned by the wrapper'
  Complete-CodexFailedRun $repo $out (@{run=$run; status='running'; branch=$branch})
  $state = (Read (Join-Path $out 'status.json')) | ConvertFrom-Json
  Assert-Test ($state.status -eq 'failed' -and $state.finished -and -not (Test-Path -LiteralPath (Join-Path $repo 'orphan.txt'))) 'crash recovery did not close the status and free the checkout'
  Write-Output 'PASS crash recovery saves the orphaned work, closes the stale status and frees the checkout'

  $run = [guid]::NewGuid().ToString('N')
  Put (Join-Path $out 'run_checkout.txt') $run
  Put (Join-Path $repo 'deliver.txt') 'verified delivery'
  Must-Git @('-C',$repo,'add','deliver.txt')
  Must-Git @('-C',$repo,'commit','-qm','verified fixture delivery')
  $tip = @(Git @('-C',$repo,'rev-parse','HEAD'))[0]
  Put (Join-Path $out 'run_commit.txt') $tip
  Put (Join-Path $out 'rescue_commit.txt') $tip
  $script:rescueArgs = $null
  function Invoke-BoundedMirrorGit($words, $seconds, $step) {
    $script:rescueArgs = $words
    return @{ Code=0; Lines=@('mock rescue push, no network') }
  }
  Complete-CodexFailedRun $repo $out (@{run=$run; status='failed'; branch=$branch}) -Real
  Assert-Test ($rescueArgs -contains "push" -and $rescueArgs[-1] -ceq "${tip}:refs/heads/$branch" -and
    -not ($rescueArgs -match '^(?:-f|--force)') -and -not (Read (Join-Path $out 'confirmed_commit.txt'))) 'rescue used the wrong ref or reported a normal delivery'
  Write-Output 'PASS a checked delivery receipt allows a non-force rescue without confirming a normal delivery'
} finally {
  if ((Split-Path -Parent $fixture) -eq $temp -and (Split-Path -Leaf $fixture) -match '^runner-recovery-[0-9a-f]{32}$') {
    Remove-Item -LiteralPath $fixture -Recurse -Force
  }
}
