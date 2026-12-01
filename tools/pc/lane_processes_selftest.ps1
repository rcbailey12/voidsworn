# Synthetic process table and Handle output. Never queries or stops live processes.
$ErrorActionPreference = 'Stop'
$pcRoot = 'C:\Fixture Person\Downloads\voidsworn_test'
. (Join-Path $PSScriptRoot 'lane_processes.ps1') -Root $pcRoot -Library
. (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library

function Assert($Condition, $Why) { if (-not $Condition) { throw $Why } }
$now = [DateTime]::Parse('2026-11-30T23:15:00Z').ToUniversalTime()
function Process($id, $parent, $age, $name, $command) {
  [pscustomobject]@{ ProcessId = $id; ParentProcessId = $parent; CreationDate = $now.AddHours(-$age); Name = $name; CommandLine = $command }
}
$repo = "$pcRoot\board_c\repo"
$handles = @(
  (ConvertFrom-LaneHandleOutput @("  40: File          $repo\tools\pc", "  44: File          $repo-next") $repo @{ ProcessId = 102; Name = 'powershell.exe' })
  (ConvertFrom-LaneHandleOutput @("  8E: File          $repo\.git\index", "  90: Section       $repo") $repo @{ ProcessId = 107; Name = 'git.exe' })
)
Assert ($handles.Count -eq 2 -and $handles[0].Id -eq 102 -and $handles[1].Name -eq 'git.exe') 'Handle should name both exact checkout holders and ignore the similarly named folder'

$table = @(
  (Process 100 0 9 'powershell.exe' "powershell -File $pcRoot\build_d\tools\pc\codex_issue.ps1 run 2340 $repo")
  (Process 101 993 8 'powershell.exe' "powershell -File $repo\tools\pc\old.ps1")
  (Process 102 0 8 'powershell.exe' 'powershell -Command Read-Host')
  (Process 103 100 8 'node.exe' "node $repo\tools\live.js")
  (Process 104 0 6 'node.exe' "node $repo\tools\exactly-six.js")
  (Process 105 200 8 'node.exe' "node $repo\tools\parent-was-reused.js")
  (Process 106 0 8 'pwsh.exe' "pwsh $repo-next")
  (Process 108 0 7 'node.exe' "node $pcRoot/work217/slot_openai/repo/tools/old.js")
  (Process 110 0 7 'node.exe' "node $pcRoot/board_k/repo/tools/old.js")
  (Process 111 0 7 'node.exe' "node $pcRoot/board_l/repo/tools/old.js")
  (Process 109 0 7 'node.exe' "node $pcRoot/work217/dryrun_slots/slot_openai/repo/tools/old.js")
  (Process 200 0 1 'powershell.exe' "powershell -File $pcRoot\build_d\tools\pc\codex_issue.ps1 run 1234 $repo")
)
$rows = @(Find-UnownedLaneProcess $pcRoot $table @($handles[0]) $now)
Assert (($rows.Id -join ',') -eq '101,102,105,108,110,111,109') "unexpected unowned processes: $($rows.Id -join ',')"
Assert ($rows[1].Match -eq 'open checkout directory') 'an old prompt with no checkout command should still be listed by its directory'

$summary = Status-Body @{ branch = 'codex/issue-2340'; status = 'failed'; github = @{} } 'failed' 14 @{
  step = 'checkout'; log = 'result.txt'; exitCode = 14; renameHeld = $true
  checkoutHolders = @('PID 102 powershell.exe', 'PID 107 git.exe', "PID 108 $repo")
}
Assert ($summary -match 'Checkout rename held: PID 102 powershell.exe, PID 107 git.exe') 'status names the validated checkout holders'
Assert (-not $summary.Contains($repo)) 'the public status never carries local paths or command lines'
Write-Output 'PASS: checkout holder and aged-process inventory identifies exact paths, excludes live jobs and redacts public status'
