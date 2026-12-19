'use strict';
// Issue 3398: verify Assert-SharedImportScratch keeps the three existing 2-arg callers working,
// widens to OPUS3055_EXE cold checkouts only (before any third job type), wraps every Test-Path
// in conditions in parentheses, and wires run_timeout.ps1 and OPUS3055_EXE.bat safely.
// Runs live PowerShell fixtures under powershell.exe on Windows and pwsh on Linux CI.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const read = rel => fs.readFileSync(path.join(ROOT, rel), 'utf8').replace(/\r\n/g, '\n');

// 1. Static contract checks
const sharedImport = read('tools/pc/shared_godot_import.ps1');
const fleet = read('tools/pc/look_bench_fleet.ps1');
const disk = read('tools/pc/shared_godot_disk.ps1');
const timeoutPs = read('tools/pc/run_timeout.ps1');
const exeBat = read('tools/pc/jobs/OPUS3055_EXE.bat');
const playtestBat = read('tools/pc/jobs/playtest_export.bat');
const g2Bat = read('tools/pc/jobs/g2_export.bat');
for (const phase of ['before_import', 'after_import']) {
  assert(timeoutPs.includes("Write-JobStepEvidence (Format-SharedImportEvidence $sharedImport '" + phase + "')"));
}
const evidenceWriter = timeoutPs.match(/function Write-JobStepEvidence\(\$line\) \{[\s\S]*?\n\}/)[0];

assert(/Assert-SharedImportScratch\s+\$Project\s+\$env:TEMP\b/.test(fleet), 'look_bench_fleet.ps1 keeps 2-arg Assert-SharedImportScratch');
assert(/Assert-SharedImportScratch\s+\$project\s+\$env:TEMP\b/.test(disk), 'shared_godot_disk.ps1 keeps 2-arg Assert-SharedImportScratch');
assert(/Assert-SharedImportScratch\s+\$project\s+\$env:TEMP\s+\$gpuRoot\b/.test(timeoutPs), 'run_timeout.ps1 passes $gpuRoot as optional 3rd arg');
assert(/function\s+Assert-SharedImportScratch\(\$project,\s*\$scratch,\s*\$root\s*=\s*\$null\)/.test(sharedImport), 'Assert-SharedImportScratch keeps 2-arg calls working with optional 3rd arg');

// Every Test-Path inside a condition in shared_godot_import.ps1 must have parentheses around it.
const psLines = sharedImport.split('\n');
psLines.forEach((line, idx) => {
  const code = line.replace(/#.*$/, '');
  if (!/\bTest-Path\b/i.test(code)) return;
  assert(/\(\s*Test-Path\b/i.test(code) && !/-not\s+Test-Path\b/i.test(code) && !/(?:-and|-or)\s+Test-Path\b/i.test(code),
    `shared_godot_import.ps1 line ${idx + 1} has unparenthesized Test-Path: ${line.trim()}`);
});

// OPUS3055_EXE.bat enables TMO_SHARED_IMPORT only around its cold import step and clears it before later steps.
const setOn = exeBat.indexOf('set "TMO_SHARED_IMPORT=1"');
const coldStep = exeBat.indexOf('set "JW_STEP=cold import before export"');
const captureRc = exeBat.indexOf('set "EX_IMP_RC=%ERRORLEVEL%"');
const setOff = exeBat.indexOf('set "TMO_SHARED_IMPORT="');
const shipsStep = exeBat.indexOf('set "JW_STEP=ships cache before export"');
assert(setOn > 0 && coldStep > setOn && captureRc > coldStep && setOff > captureRc && shipsStep > setOff,
  'OPUS3055_EXE.bat must set TMO_SHARED_IMPORT=1 for cold import, capture ERRORLEVEL, and clear it before later steps');

// playtest_export.bat enables TMO_SHARED_IMPORT only around its cold import step and clears it before g2_export.
const ptOn = playtestBat.indexOf('set "TMO_SHARED_IMPORT=1"');
const ptStep = playtestBat.indexOf('set "JW_STEP=cold import before export"');
const ptRc = playtestBat.indexOf('set "PT_IMP_RC=%ERRORLEVEL%"');
const ptOff = playtestBat.indexOf('set "TMO_SHARED_IMPORT="');
const ptExport = playtestBat.indexOf('g2_export.bat" "%OJ_REPO%\\godot"');
assert(ptOn > 0 && ptStep > ptOn && ptRc > ptStep && ptOff > ptRc && ptExport > ptOff,
  'playtest_export.bat must set TMO_SHARED_IMPORT=1 for cold import, capture PT_IMP_RC, and clear it before g2_export');

// g2_export.bat invokes read-only shared seed before --import and defaults export to --rendering-driver vulkan.
assert(g2Bat.includes('Invoke-SharedExportImportSeed'), 'g2_export.bat must invoke Invoke-SharedExportImportSeed before --import');
assert(g2Bat.includes('--rendering-driver vulkan --path "%PROJ%" --export-release'), 'g2_export.bat must default to Vulkan shader-baker export');
assert(g2Bat.includes('if "%G2_EXPORT_HEADLESS%"=="1" goto export_headless'), 'g2_export.bat must keep G2_EXPORT_HEADLESS=1 opt-out');

console.log('PASS static: 2-arg callers kept, run_timeout passes $gpuRoot, parenthesized Test-Path, OPUS3055_EXE/playtest_export/g2_export wired');

// 2. Live PowerShell fixture tests (Windows PowerShell 5.1 on Windows, pwsh on Linux CI)
const windows = process.platform === 'win32';
const shell = windows ? 'powershell.exe' : 'pwsh';
const probe = spawnSync(shell, ['-NoProfile', '-Command', '$PSVersionTable.PSVersion.ToString()'], { encoding: 'utf8', windowsHide: true });
if (probe.error || probe.status !== 0) {
  if (process.env.CI) throw new Error(`${shell} is required in CI`);
  console.log(`SKIP live Assert-SharedImportScratch fixtures: ${shell} unavailable`);
  process.exit(0);
}
const psVersion = (probe.stdout || '').trim();

const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'shared-godot-3398-'));
const driver = path.join(tmp, 'driver.ps1');
try {
  fs.writeFileSync(driver, [
    'param([string]$RepoRoot, [string]$Fixture)',
    '$ErrorActionPreference = "Stop"',
    '. (Join-Path $RepoRoot "tools/pc/shared_godot_import.ps1")',
    '',
    'function Invoke-Git($dir, [string[]]$argsList) {',
    '  $out = & git -C $dir @argsList',
    '  if ($LASTEXITCODE -ne 0) { throw "git failed in $dir" }',
    '  return $out',
    '}',
    'function Assert-Throws([scriptblock]$fn, $label) {',
    '  $threw = $false',
    '  try { & $fn } catch { $threw = $true }',
    '  if (-not $threw) { throw "expected refusal: $label" }',
    '}',
    'function New-GitProject($repo) {',
    '  $proj = Join-Path $repo "godot"',
    '  $null = [IO.Directory]::CreateDirectory($proj)',
    '  [IO.File]::WriteAllText((Join-Path $proj "project.godot"), "config_version=5`n")',
    '  $null = Invoke-Git $repo @("init","-q","-b","main")',
    '  $null = Invoke-Git $repo @("add",".")',
    '  $null = Invoke-Git $repo @("-c","user.name=Fixture","-c","user.email=fixture@example.invalid","commit","-qm","init")',
    '  return ((Invoke-Git $repo @("rev-parse","HEAD")) | Select-Object -Last 1)',
    '}',
    'function New-ExeAttempt($root, $job, $attemptName, $checkoutName) {',
    '  $attempt = Join-Path (Join-Path $root $job) $attemptName',
    '  $repo = Join-Path $attempt $checkoutName',
    '  $pin = New-GitProject $repo',
    '  [IO.File]::WriteAllText((Join-Path $attempt "status.txt"), "start`n")',
    '  [IO.File]::WriteAllText((Join-Path $attempt "checkouts.txt"), "$checkoutName $pin`n")',
    '  return @{ Attempt = $attempt; Repo = $repo; Project = (Join-Path $repo "godot"); Pin = $pin }',
    '}',
    '',
    '$pcRoot = Join-Path $Fixture "vt"',
    '$plainTemp = Join-Path $Fixture "temp"',
    '$null = [IO.Directory]::CreateDirectory($pcRoot)',
    '$null = [IO.Directory]::CreateDirectory($plainTemp)',
    '',
    '# Valid look_bench scratch: works with 2 args and 3 args',
    '$lbId = "0123456789abcdef0123456789abcdef"',
    '$lbScratch = Join-Path $Fixture "voidsworn-run-$lbId"',
    '$lbRepo = Join-Path $lbScratch "repo"',
    '$null = New-GitProject $lbRepo',
    '$lbProject = Join-Path $lbRepo "godot"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), $lbId)',
    'Assert-SharedImportScratch $lbProject $lbScratch',
    'Assert-SharedImportScratch $lbProject $lbScratch $pcRoot',
    'Assert-Throws { Assert-SharedImportScratch (Join-Path $lbScratch "other/godot") $lbScratch } "2-arg wrong project"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), "fedcba9876543210fedcba9876543210")',
    'Assert-Throws { Assert-SharedImportScratch $lbProject $lbScratch } "2-arg mismatched owner token"',
    '[IO.File]::WriteAllText((Join-Path $lbScratch ".voidsworn-run-owner"), $lbId)',
    '',
    '# Valid OPUS3055_EXE cold checkout: refused with 2 args, accepted with 3 args',
    '$exe = New-ExeAttempt $pcRoot "opus3055exe" "out_20261208_120000_1" "new"',
    'Assert-Throws { Assert-SharedImportScratch $exe.Project $plainTemp } "2-arg call must reject OPUS3055_EXE"',
    'Assert-SharedImportScratch $exe.Project $plainTemp $pcRoot',
    evidenceWriter,
    `# Exercise the real lookup, seeding and status writer with fixture bytes only.
    $jobStatus = Join-Path $exe.Attempt 'status.txt'
    $engine = Join-Path $Fixture 'engine_console.exe'
    $binary = Join-Path $Fixture 'engine.exe'
    [IO.File]::WriteAllText($engine, 'console fixture')
    [IO.File]::WriteAllText($binary, 'engine fixture')
    $projectFile = Join-Path $exe.Project 'project.godot'
    $variant = '--headless --import'
    $cfg = [IO.File]::ReadAllText($projectFile)
    $cold = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $cold
      Write-JobStepEvidence (Format-SharedImportEvidence $cold 'before_import')
      $expected = Get-SharedGodotHash ((Get-FileHash $engine).Hash + (Get-FileHash $binary).Hash + (Get-FileHash $projectFile).Hash + $variant)
      if ($cold.Compat -cne $expected) { throw 'compatibility key changed' }
      $data = Join-Path $cold.Snapshot 'imported'
      $null = [IO.Directory]::CreateDirectory($data)
      $assets = @(foreach ($name in 'hit.png','option.png','source.png','missing.png','private.png') {
        $stem = Get-SlotImportBasename "godot/$name"
        $source = Join-Path $exe.Project $name
        if ($name -ne 'missing.png') { [IO.File]::WriteAllText($source, 'pixels') }
        [IO.File]::WriteAllText("$source.import", 'settings')
        if ($name -eq 'private.png') { [IO.File]::WriteAllText((Join-Path $cold.Target "$stem.md5"), 'private') }
        [IO.File]::WriteAllText((Join-Path $data "$stem.ctex"), 'linked')
        @{ path = "$name.import"; source = (Get-FileHash (Join-Path $exe.Project 'hit.png')).Hash;
          options = (Get-FileHash "$source.import").Hash; files = @("$stem.ctex"); stamp = 'YQ==' }
      })
      [IO.File]::WriteAllText((Join-Path $cold.Snapshot 'ready.json'), (@{assets=$assets} | ConvertTo-Json -Depth 5))
      [IO.File]::WriteAllText((Join-Path $exe.Project 'option.png.import'), 'different')
      [IO.File]::WriteAllText((Join-Path $exe.Project 'source.png'), 'different')
    } finally { $cold.Lock.Dispose() }
    [IO.File]::WriteAllText($projectFile, $cfg + 'effects/idle_motion=true')
    $changed = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $changed
      if ($changed.Compat -ceq $expected -or $changed.Snapshots.Count -or $changed.Skips.incompatible -ne 1) {
        throw 'project change must miss every incompatible donor'
      }
      Write-JobStepEvidence (Format-SharedImportEvidence $changed 'before_import')
    } finally { $changed.Lock.Dispose() }
    [IO.File]::WriteAllText($projectFile, $cfg)
    $warm = Open-SharedImport $pcRoot $exe.Project $engine $variant
    try {
      Import-SharedGodotSeed $warm
      Write-JobStepEvidence (Format-SharedImportEvidence $warm 'after_import')
    } finally { $warm.Lock.Dispose() }
    $status = [IO.File]::ReadAllText($jobStatus)
    if ($status -notmatch 'before_import engine=[A-F0-9]{12}[+][A-F0-9]{12} project[.]godot=[A-F0-9]{12} variant="--headless --import".*matchingDonors=0.*incompatible=1.*0 assets, 0 linked bytes' -or
        $status -notmatch 'after_import .*matchingDonors=1.*missingSource=1,privateStamp=1.*sourceOrDependency=1,options=1.*1 assets, 6 linked bytes') {
      throw "bad shared import status: $status"
    }
    Write-Output 'PASS shared donor diagnostics and exact cold/warm keys'`,
    '# Still accepted even if outer TEMP happens to be an unrelated voidsworn-run-* scratch',
    'Assert-SharedImportScratch $exe.Project $lbScratch $pcRoot',
    '# Uppercase hex in checkouts.txt still matches',
    '[IO.File]::WriteAllText((Join-Path $exe.Attempt "checkouts.txt"), ("new " + $exe.Pin.ToUpperInvariant() + "`n"))',
    'Assert-SharedImportScratch $exe.Project $plainTemp $pcRoot',
    '',
    '# Valid playtest_export cold checkout: refused with 2 args, accepted with 3 args; warm seed reuse, stale/corrupt fallback, zero seed mutation',
    '$pt = New-ExeAttempt $pcRoot "playtest_export" "out_20261218_120000_1" "new"',
    'Assert-Throws { Assert-SharedImportScratch $pt.Project $plainTemp } "2-arg call must reject playtest_export"',
    'Assert-SharedImportScratch $pt.Project $plainTemp $pcRoot',
    '$ptFile = Join-Path $pt.Project "hit.png"',
    '[IO.File]::WriteAllText($ptFile, "pixels")',
    '[IO.File]::WriteAllText("$ptFile.import", "settings")',
    '$ptPool = Get-SharedImportRoot $pcRoot',
    '$ptDonor = Join-Path $ptPool ("import-" + $pt.Pin + "-" + $expected)',
    '$ptDonorData = Join-Path $ptDonor "imported"',
    '$null = [IO.Directory]::CreateDirectory($ptDonorData)',
    '$ptStem = Get-SlotImportBasename "godot/hit.png"',
    '[IO.File]::WriteAllText((Join-Path $ptDonorData "$ptStem.ctex"), "linked-pt")',
    '$ptReady = Join-Path $ptDonor "ready.json"',
    '[IO.File]::WriteAllText($ptReady, (@{ assets = @(@{ path = "hit.png.import"; source = (Get-FileHash $ptFile).Hash; options = (Get-FileHash "$ptFile.import").Hash; files = @("$ptStem.ctex"); stamp = "YQ==" }) } | ConvertTo-Json -Depth 5))',
    '$oldUtc = [DateTime]::SpecifyKind([DateTime]"2026-11-01T00:00:00", [DateTimeKind]::Utc)',
    '[IO.File]::SetLastWriteTimeUtc((Join-Path $ptDonorData "$ptStem.ctex"), $oldUtc)',
    '[IO.File]::SetLastWriteTimeUtc($ptReady, $oldUtc)',
    '[IO.Directory]::SetLastWriteTimeUtc($ptDonorData, $oldUtc)',
    '[IO.Directory]::SetLastWriteTimeUtc($ptDonor, $oldUtc)',
    '$donorFilesBefore = (@(Get-ChildItem -LiteralPath $ptPool -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName + "|" + $_.LastWriteTimeUtc.Ticks })) -join "`n"',
    '$seedRes = Invoke-SharedExportImportSeed $pcRoot $pt.Project $engine $variant',
    'if ($seedRes.Status -cne "seeded" -or $seedRes.Assets -ne 1 -or $seedRes.Linked -ne 9) { throw ("unexpected playtest warm seed result: " + ($seedRes | ConvertTo-Json -Compress)) }',
    '$donorFilesAfter = (@(Get-ChildItem -LiteralPath $ptPool -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName + "|" + $_.LastWriteTimeUtc.Ticks })) -join "`n"',
    'if ($donorFilesBefore -cne $donorFilesAfter) { throw "read-only export seed mutated shared pool:`nBEFORE:`n$donorFilesBefore`nAFTER:`n$donorFilesAfter" }',
    '# Already warm checkout keeps verified links without touching pool',
    '[IO.File]::WriteAllText((Join-Path $pt.Project ".godot/global_script_class_cache.cfg"), "list=[]`n")',
    '$warmAgain = Invoke-SharedExportImportSeed $pcRoot $pt.Project $engine $variant',
    'if ($warmAgain.Status -cne "already_warm") { throw ("expected already_warm, got " + $warmAgain.Status) }',
    '# Missing pool falls back without creating slots/shared_godot',
    '$pcMissing = Join-Path $Fixture "vt-missing"',
    '$null = [IO.Directory]::CreateDirectory($pcMissing)',
    '$ptMiss = New-ExeAttempt $pcMissing "playtest_export" "out_20261218_120001_2" "new"',
    '$missRes = Invoke-SharedExportImportSeed $pcMissing $ptMiss.Project $engine $variant',
    'if ($missRes.Status -cne "fallback") { throw ("expected missing-pool fallback, got " + $missRes.Status) }',
    'if ([IO.Directory]::Exists((Join-Path $pcMissing "slots/shared_godot"))) { throw "missing-pool fallback must not create shared_godot dir" }',
    '# Corrupt donor (bad JSON + missing ctex) falls back cleanly with zero seed writes and zero leftover links',
    '$pcBad = Join-Path $Fixture "vt-corrupt"',
    '$null = [IO.Directory]::CreateDirectory($pcBad)',
    '$ptBad = New-ExeAttempt $pcBad "playtest_export" "out_20261218_120002_3" "new"',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "hit.png"), "pixels")',
    '[IO.File]::WriteAllText((Join-Path $ptBad.Project "hit.png.import"), "settings")',
    '$badCompat = Get-SharedGodotHash ((Get-FileHash $engine).Hash + (Get-FileHash $binary).Hash + (Get-FileHash (Join-Path $ptBad.Project "project.godot")).Hash + $variant)',
    '$badPool = Get-SharedImportRoot $pcBad',
    '$badJsonDir = Join-Path $badPool ("import-" + $ptBad.Pin + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badJsonDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badJsonDir "ready.json"), "{broken json")',
    '$badFileDir = Join-Path $badPool ("import-" + ("c" * 40) + "-" + $badCompat)',
    '$null = [IO.Directory]::CreateDirectory((Join-Path $badFileDir "imported"))',
    '[IO.File]::WriteAllText((Join-Path $badFileDir "ready.json"), (@{ assets = @(@{ path = "hit.png.import"; source = (Get-FileHash (Join-Path $ptBad.Project "hit.png")).Hash; options = (Get-FileHash (Join-Path $ptBad.Project "hit.png.import")).Hash; files = @("$ptStem.ctex"); stamp = "YQ==" }) } | ConvertTo-Json -Depth 5))',
    'foreach ($d in @($badJsonDir, (Join-Path $badJsonDir "imported"), $badFileDir, (Join-Path $badFileDir "imported"))) { [IO.Directory]::SetLastWriteTimeUtc($d, $oldUtc) }',
    'foreach ($f in @((Join-Path $badJsonDir "ready.json"), (Join-Path $badFileDir "ready.json"))) { [IO.File]::SetLastWriteTimeUtc($f, $oldUtc) }',
    '$badBefore = (@(Get-ChildItem -LiteralPath $badPool -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName + "|" + $_.LastWriteTimeUtc.Ticks })) -join "`n"',
    '$badRes = Invoke-SharedExportImportSeed $pcBad $ptBad.Project $engine $variant',
    'if ($badRes.Status -cne "fallback" -or $badRes.Assets -ne 0) { throw ("expected corrupt fallback, got " + ($badRes | ConvertTo-Json -Compress)) }',
    '$badAfter = (@(Get-ChildItem -LiteralPath $badPool -Recurse -Force | Sort-Object FullName | ForEach-Object { $_.FullName + "|" + $_.LastWriteTimeUtc.Ticks })) -join "`n"',
    'if ($badBefore -cne $badAfter) { throw "corrupt fallback mutated shared pool" }',
    'if ([IO.File]::Exists((Join-Path $ptBad.Project ".godot/imported/$ptStem.ctex"))) { throw "corrupt donor must not leave ctex in checkout" }',
    'Write-Output "PASS playtest_export read-only seed reuse, warm skip, missing/corrupt fallback, and zero seed mutation"',
    '',
    '# Refusals: live build, slots, third job type, missing markers, slot markers, bad pin, non-git',
    '$buildProj = Join-Path $pcRoot "build/godot"',
    '$null = [IO.Directory]::CreateDirectory($buildProj)',
    '[IO.File]::WriteAllText((Join-Path $buildProj "project.godot"), "config_version=5`n")',
    'Assert-Throws { Assert-SharedImportScratch $buildProj $plainTemp $pcRoot } "build/godot"',
    '',
    '$slotProj = Join-Path $pcRoot "slots/slot_gpu_1/repo/godot"',
    '$null = [IO.Directory]::CreateDirectory($slotProj)',
    '[IO.File]::WriteAllText((Join-Path $slotProj "project.godot"), "config_version=5`n")',
    'Assert-Throws { Assert-SharedImportScratch $slotProj $plainTemp $pcRoot } "slots/slot_gpu_1"',
    '',
    '$third = New-ExeAttempt $pcRoot "opus1663night" "out_20261208_020000_1" "new"',
    'Assert-Throws { Assert-SharedImportScratch $third.Project $plainTemp $pcRoot } "third job type opus1663night"',
    '',
    '$noStatus = New-ExeAttempt $pcRoot "opus3055exe" "out_nostatus" "new"',
    '[IO.File]::Delete((Join-Path $noStatus.Attempt "status.txt"))',
    'Assert-Throws { Assert-SharedImportScratch $noStatus.Project $plainTemp $pcRoot } "missing status.txt"',
    '',
    '$noCheckouts = New-ExeAttempt $pcRoot "opus3055exe" "out_nocheckouts" "new"',
    '[IO.File]::Delete((Join-Path $noCheckouts.Attempt "checkouts.txt"))',
    'Assert-Throws { Assert-SharedImportScratch $noCheckouts.Project $plainTemp $pcRoot } "missing checkouts.txt"',
    '',
    '$withSlot = New-ExeAttempt $pcRoot "opus3055exe" "out_slot" "new"',
    '[IO.File]::WriteAllText((Join-Path $withSlot.Attempt "slot.txt"), "slot_gpu_1`n")',
    'Assert-Throws { Assert-SharedImportScratch $withSlot.Project $plainTemp $pcRoot } "slot.txt present"',
    '',
    '$withSlots = New-ExeAttempt $pcRoot "opus3055exe" "out_slots" "new"',
    '[IO.File]::WriteAllText((Join-Path $withSlots.Attempt "slots.txt"), "new " + $withSlots.Pin + "`n")',
    'Assert-Throws { Assert-SharedImportScratch $withSlots.Project $plainTemp $pcRoot } "slots.txt present"',
    '',
    '$wrongPin = New-ExeAttempt $pcRoot "opus3055exe" "out_wrongpin" "new"',
    '[IO.File]::WriteAllText((Join-Path $wrongPin.Attempt "checkouts.txt"), ("new " + ("a" * 40) + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $wrongPin.Project $plainTemp $pcRoot } "wrong pin"',
    '',
    '$dupPin = New-ExeAttempt $pcRoot "opus3055exe" "out_duppin" "new"',
    '[IO.File]::WriteAllText((Join-Path $dupPin.Attempt "checkouts.txt"), ("new " + $dupPin.Pin + "`nnew " + ("b" * 40) + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $dupPin.Project $plainTemp $pcRoot } "conflicting pins"',
    '',
    '$wrongName = New-ExeAttempt $pcRoot "opus3055exe" "out_wrongname" "new"',
    '[IO.File]::WriteAllText((Join-Path $wrongName.Attempt "checkouts.txt"), ("old " + $wrongName.Pin + "`n"))',
    'Assert-Throws { Assert-SharedImportScratch $wrongName.Project $plainTemp $pcRoot } "wrong checkout name"',
    '',
    '# Non-git folder inside a parent git repo must be refused (rev-parse --git-dir must be .git)',
    '$parentGit = Join-Path $Fixture "parent-git"',
    '$parentPin = New-GitProject $parentGit',
    '$fakeAttempt = Join-Path $parentGit "opus3055exe/out_nogit"',
    '$fakeProj = Join-Path $fakeAttempt "new/godot"',
    '$null = [IO.Directory]::CreateDirectory($fakeProj)',
    '[IO.File]::WriteAllText((Join-Path $fakeProj "project.godot"), "config_version=5`n")',
    '[IO.File]::WriteAllText((Join-Path $fakeAttempt "status.txt"), "start`n")',
    '[IO.File]::WriteAllText((Join-Path $fakeAttempt "checkouts.txt"), "new $parentPin`n")',
    'Assert-Throws { Assert-SharedImportScratch $fakeProj $plainTemp $parentGit } "inherited parent .git"',
    '',
    '# Reparse point / symlink rejection',
    '$linkAttempt = Join-Path $pcRoot "opus3055exe/out_link"',
    '$null = [IO.Directory]::CreateDirectory($linkAttempt)',
    '[IO.File]::WriteAllText((Join-Path $linkAttempt "status.txt"), "start`n")',
    '[IO.File]::WriteAllText((Join-Path $linkAttempt "checkouts.txt"), ("new " + $exe.Pin + "`n"))',
    '$linkRepo = Join-Path $linkAttempt "new"',
    'if ([IO.Path]::DirectorySeparatorChar -eq "\\") {',
    '  $null = & $env:ComSpec /d /c "mklink /J `"$linkRepo`" `"$($exe.Repo)`"" 2>&1',
    '  if ($LASTEXITCODE -ne 0) { throw "could not create junction fixture" }',
    '} else {',
    '  $null = & ln -s $exe.Repo $linkRepo',
    '  if ($LASTEXITCODE -ne 0) { throw "could not create symlink fixture" }',
    '}',
    'Assert-Throws { Assert-SharedImportScratch (Join-Path $linkRepo "godot") $plainTemp $pcRoot } "symlink/junction repo"',
    'if ([IO.Path]::DirectorySeparatorChar -eq "\\") { [IO.Directory]::Delete($linkRepo, $false) } else { [IO.File]::Delete($linkRepo) }',
    '',
    'Write-Output "PASS_PS_FIXTURE"',
  ].join('\n'));

  const run = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', driver, '-RepoRoot', ROOT, '-Fixture', tmp], {
    encoding: 'utf8',
    windowsHide: true,
    timeout: 60000,
    env: { ...process.env, PC_RUNNER_TEST: '1', POWERSHELL_TELEMETRY_OPTOUT: '1' },
  });
  assert.equal(run.status, 0, `${shell} fixture failed (exit ${run.status}):\n${run.stdout}\n${run.stderr}`);
  assert.match(run.stdout, /PASS_PS_FIXTURE/, run.stdout);
  assert.match(run.stdout, /PASS shared donor diagnostics/, run.stdout);
  assert.match(run.stdout, /PASS playtest_export read-only seed reuse/, run.stdout);
  console.log(`PASS: Assert-SharedImportScratch 2-arg, OPUS3055_EXE and playtest_export 3-arg fixtures verified (${shell} ${psVersion})`);
} finally {
  // Remove any junction safely before recursive delete.
  const linkRepo = path.join(tmp, 'vt', 'opus3055exe', 'out_link', 'new');
  try {
    if (fs.lstatSync(linkRepo).isSymbolicLink()) fs.unlinkSync(linkRepo);
  } catch {}
  try { fs.rmSync(tmp, { recursive: true, force: true }); } catch {}
}
