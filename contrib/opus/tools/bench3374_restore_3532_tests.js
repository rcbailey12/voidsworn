'use strict';
// Issue 3532 (follow-up from PR #3378): bench3374r1.bat must arm a durable restore-pending
// hold.txt on its exact owned warm GPU slot BEFORE mutating godot/gen, manifest.json, or
// hull_table.gd, clear that hold ONLY after verified restore + hull_table.gd reset (never
// clearing a foreign or modified hold), and fail closed / quarantine on any restore error.
// overlay3374.ps1 must record had_original_gen.txt before mutating godot/gen, never delete
// godot/gen on ambiguous retry state, restore the saved ship cache before manifest/sidecar
// restoration, and fail closed on any error. Static contract checks run everywhere; on
// Windows, isolated TEMP fixtures (PC_RUNNER_TEST=1, PC_GPU_MODE=none, zero live PC slot
// touches) run the real bench3374r1.bat, overlay3374.ps1, opus_job_head.ps1, and git.exe
// under Windows PowerShell 5.1 and cmd.exe.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { killTestPid, removeTestDir, testPidExists } = require('./test_teardown');
const { checkLineEndings, lintPowerShellStatic } = require('./job_bat_lint');

const ROOT = path.resolve(__dirname, '../../..');
const BAT_PATH = path.join(ROOT, 'tools/pc/jobs/pilot3374/bench3374r1.bat');
const PS1_PATH = path.join(ROOT, 'tools/pc/jobs/pilot3374/overlay3374.ps1');
const HEAD_PS1 = path.join(ROOT, 'tools/pc/jobs/opus_job_head.ps1');
const SLOT_PAYLOADS_PS1 = path.join(ROOT, 'tools/pc/jobs/slot_payloads.ps1');
const RUNNER_COMMON_PS1 = path.join(ROOT, 'tools/pc/runner_common.ps1');
const DISK_SPACE_PS1 = path.join(ROOT, 'tools/pc/disk_space.ps1');
const FACTS_JSON = path.join(ROOT, 'tools/pc/facts.json');

// ---------------------------------------------------------------- static contract (all OSes)
function checkStaticContract() {
  const rawBat = fs.readFileSync(BAT_PATH, 'utf8');
  const rawPs1 = fs.readFileSync(PS1_PATH, 'utf8');
  assert.deepEqual(checkLineEndings(rawBat, 'bench3374r1.bat'), [], 'bench3374r1.bat must be CRLF without BOM');
  assert.deepEqual(checkLineEndings(rawPs1, 'overlay3374.ps1'), [], 'overlay3374.ps1 must be CRLF without BOM');
  assert.deepEqual(lintPowerShellStatic(rawPs1, 'overlay3374.ps1', 1), [], 'overlay3374.ps1 must pass PS 5.1 static lint');

  const bat = rawBat.replace(/\r\n/g, '\n');
  assert(/^rem PC_GPU_QUEUE=staged$/m.test(bat), 'bench3374r1.bat declares staged GPU queueing');
  const restoreIdx = bat.indexOf('\n:restore_slot\n');
  assert(restoreIdx > 0, 'bench3374r1.bat defines :restore_slot');
  const restoreSec = bat.slice(restoreIdx);
  assert(restoreSec.includes('if not defined OVERLAY goto restore_finish'),
    'skips hull_table.gd checkout when overlay never started');
  assert(restoreSec.includes('if not exist "%OUT%\\slot_restore\\overlay_started.txt" if not exist "%OUT%\\slot_restore\\pending_hold.txt" goto restore_overlay'),
    'gates hull_table.gd checkout so setup failure before arming hold cannot write hull_table.gd');
  assert(restoreSec.indexOf('if not exist "%OUT%\\slot_restore\\overlay_started.txt"') < restoreSec.indexOf('git -C "%C%" checkout -q HEAD -- godot/render/hull_table.gd'),
    'hull_table.gd checkout gate precedes git checkout');
  assert(restoreSec.includes('git -C "%C%" checkout -q HEAD -- godot/render/hull_table.gd'), 'checks hull_table.gd restore');
  assert(restoreSec.includes('hull_table.gd restore failed'), 'tracks hull_table.gd restore failure');
  assert(restoreSec.includes('if not "%RESTORE_RC%"=="0" goto restore_overlay_end'),
    'skips clear-hold unless both hull_table.gd and overlay3374 restore succeeded');
  assert(restoreSec.includes('overlay3374.ps1" clear-hold "%C%" "%OUT%" "%PIN%"'),
    'clears restore-pending hold only after verified restore');
  assert(restoreSec.indexOf('clear-hold "%C%" "%OUT%" "%PIN%"') < restoreSec.indexOf('slotrelease "%OUT%"'),
    'clear-hold runs before slotrelease');
  assert(restoreSec.includes('if not "%RESTORE_RC%"=="0" goto restore_quarantine'), 'skips slotrelease when RESTORE_RC is nonzero');
  assert(restoreSec.indexOf('goto restore_quarantine') < restoreSec.indexOf('slotrelease "%OUT%"'),
    'nonzero RESTORE_RC branches to quarantine before slotrelease');
  assert(restoreSec.includes('if defined HOLD_CLEAR_ERR goto restore_hold_kept'),
    'keeps foreign or uncleared hold without stomping on it and skips slotrelease');
  assert(restoreSec.includes('overlay3374.ps1" ensure-hold "%C%" "%OUT%" "%PIN%" "%RESTORE_WHY%"'),
    'ensures a hold exists on clear-hold refusal without changing any foreign hold');
  assert(restoreSec.includes('overlay3374.ps1" quarantine "%C%" "%OUT%" "%PIN%" "%RESTORE_WHY%"'),
    'writes durable quarantine on exact owned slot');
  assert(/:failed\ncall :restore_slot\nif errorlevel 1 call "%JW%" fail /.test(bat),
    ':failed logs restore quarantine failures');

  const ps1 = rawPs1.replace(/\r\n/g, '\n');
  assert(ps1.includes("ValidateSet('save','restore','quarantine','clear-hold','ensure-hold')"),
    'overlay3374.ps1 exposes save, restore, quarantine, clear-hold, and ensure-hold actions');
  assert(ps1.includes('had_original_gen.txt'), 'overlay3374.ps1 records had_original_gen.txt before mutating godot/gen');
  assert(ps1.includes('pending_hold.txt'), 'overlay3374.ps1 records exact pending_hold.txt receipt for clear-hold verification');
  assert(ps1.includes('restore_completed.txt'), 'overlay3374.ps1 records restore_completed.txt after verified restoration');
  assert(ps1.includes('gen_restored.txt'), 'overlay3374.ps1 guards saved ship cache against repeat restore deletion');
  assert(ps1.includes('ambiguous restore state: original godot/gen existed (had_original_gen=yes)'),
    'overlay3374.ps1 fails closed without deleting godot/gen on ambiguous retry state');
  assert(ps1.includes("Join-Path $slotDir.FullName 'hold.txt'"), 'overlay3374.ps1 writes hold.txt on owned slot');
  assert(ps1.includes("Join-Path $slotDir.FullName '.slot-reset'"), 'overlay3374.ps1 locks .slot-reset before touching hold.txt');
  const quarantineBlock = ps1.slice(ps1.indexOf("if ($Action -eq 'quarantine')"), ps1.indexOf('$repoDir = Get-Item'));
  assert(quarantineBlock.includes('[IO.File]::ReadAllBytes($owned.HoldPath)') && quarantineBlock.includes('Test-BytesEqual $existingBytes $pendingBytes'),
    'quarantine compares raw hold bytes to pending_hold.txt receipt');
  const saveBlock = ps1.slice(ps1.indexOf("if ($Action -eq 'save')"), ps1.indexOf('# Action: restore'));
  assert(saveBlock.indexOf('had_original_gen') < saveBlock.indexOf('[IO.Directory]::Move($gen, $oldGen)'),
    'save records had_original_gen.txt before moving godot/gen');
  assert(saveBlock.indexOf("Open($owned.HoldPath, 'CreateNew'") < saveBlock.indexOf('[IO.Directory]::Move($gen, $oldGen)'),
    'save arms durable restore-pending hold.txt before mutating godot/gen');
  const restoreBlock = ps1.slice(ps1.indexOf('# Action: restore'));
  assert(restoreBlock.includes("Get-OwnedWarmSlot $outDir $Repo $warmSlots $slotsRoot 'restore' $true") &&
         restoreBlock.includes("Invoke-UnderResetLock $owned 'restore'"),
    'restore binds target repo to exact owned slot, attempt, and token under .slot-reset');
  assert(restoreBlock.indexOf("Invoke-UnderResetLock $owned 'restore'") < restoreBlock.indexOf('Remove-Item -LiteralPath $projectGen.FullName'),
    'restore verifies slot ownership under .slot-reset before deleting any godot/gen');
  assert(restoreBlock.indexOf('[IO.Directory]::Move($oldGen, $gen)') < restoreBlock.indexOf("':(glob)godot/**/*.import'"),
    'overlay3374.ps1 restores saved ship cache before import sidecar restoration');
  const clearBlock = ps1.slice(ps1.indexOf("if ($Action -eq 'clear-hold')"), ps1.indexOf("if ($Action -eq 'save')"));
  assert(clearBlock.includes('diff --quiet HEAD -- godot/render/hull_table.gd'),
    'clear-hold verifies godot/render/hull_table.gd matches HEAD before clearing hold.txt');
  assert(clearBlock.includes("ls-files -v -- godot/render/hull_table.gd ':(glob)godot/**/*.import'") &&
         clearBlock.includes("ls-tree -r HEAD -- godot") &&
         clearBlock.includes('hash-object --stdin-paths'),
    'clear-hold refuses assume-unchanged/skip-worktree masked entries and verifies working tree blobs against HEAD');
  assert(clearBlock.includes('[IO.File]::ReadAllBytes($owned.HoldPath)') &&
         clearBlock.includes('Test-BytesEqual $actualBytes $expectedBytes'),
    'clear-hold compares raw bytes of hold.txt and pending_hold.txt so BOM/byte edits cannot be cleared');
  assert(clearBlock.indexOf('[IO.File]::Delete($pendingReceipt)') > 0 &&
         clearBlock.indexOf('[IO.File]::Delete($pendingReceipt)') < clearBlock.indexOf('[IO.File]::Delete($owned.HoldPath)'),
    'clear-hold deletes pending_hold.txt before deleting hold.txt as the final fallible step');
  console.log('PASS bench3374r1 static contract and PS 5.1 lint');
}

checkStaticContract();

if (process.platform !== 'win32') {
  console.log('SKIP Windows bench3374r1 restore fixtures (Windows PowerShell 5.1 and cmd.exe only)');
  process.exit(0);
}

// ---------------------------------------------------------------- Windows PS 5.1 + cmd.exe fixtures
const waitCell = new Int32Array(new SharedArrayBuffer(4));
function waitFor(pred, ms) {
  const end = performance.now() + ms;
  do {
    if (pred()) return true;
    Atomics.wait(waitCell, 0, 0, Math.max(0, Math.min(100, end - performance.now())));
  } while (performance.now() < end);
  return pred();
}

function writeCrlf(file, text) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text.replace(/\r?\n/g, '\r\n'), 'utf8');
}

function writeUtf8(file, text) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, text, 'utf8');
}

function readText(file) {
  return fs.readFileSync(file, 'utf8');
}

function runGit(args, cwd) {
  const r = spawnSync('git.exe', args, { cwd, encoding: 'utf8', windowsHide: true });
  if (r.error) throw r.error;
  assert.equal(r.status, 0, `git ${args.join(' ')} failed: ${r.stdout}\n${r.stderr}`);
  return (r.stdout || '').trim();
}

function isLeaseUnlocked(leasePath) {
  const script = `try { $f = [IO.File]::Open($env:TEST_LEASE_PATH, 'OpenOrCreate', 'ReadWrite', 'None'); $f.Dispose(); exit 0 } catch [IO.IOException] { exit 7 }`;
  const r = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script], {
    env: { ...process.env, TEST_LEASE_PATH: leasePath },
    encoding: 'utf8',
    windowsHide: true,
    timeout: 15000,
  });
  return !r.error && r.status === 0;
}

function parseHolderPid(slotDir) {
  const ownerPath = path.join(slotDir, 'owner.txt');
  if (!fs.existsSync(ownerPath)) return 0;
  const m = /^holder\s+([0-9]+)\s*$/m.exec(readText(ownerPath));
  return m ? Number(m[1]) : 0;
}

function listHolders(slotDir) {
  if (!fs.existsSync(slotDir)) return [];
  return fs.readdirSync(slotDir).filter(f => /^holder_[0-9a-f]{32}\.txt$/.test(f));
}

function waitHolderGoneAndLeaseFree(slotDir, label) {
  const leasePath = path.join(slotDir, '.slot-lease');
  const holderPid = parseHolderPid(slotDir);
  const ok = waitFor(() => {
    const pidDead = !holderPid || !testPidExists(holderPid);
    const noMarkers = listHolders(slotDir).length === 0;
    return pidDead && noMarkers && isLeaseUnlocked(leasePath);
  }, 20000);
  assert(ok, `${label}: holder process (${holderPid}) did not exit and drop .slot-lease in time`);
}

function killProcessTree(pid) {
  if (!pid || !testPidExists(pid)) return;
  spawnSync('taskkill.exe', ['/F', '/T', '/PID', String(pid)], { encoding: 'utf8', windowsHide: true, timeout: 15000 });
  waitFor(() => !testPidExists(pid), 10000);
}

function setupFixture(tmp) {
  const profile = path.join(tmp, 'profile');
  const vt = path.join(profile, 'Downloads', 'voidsworn_test');
  const jp = path.join(vt, 'job3374');
  const src = path.join(jp, 'src');
  const tlv = 'test3532';
  const pcTools = path.join(vt, 'tools_live', tlv, 'pc');
  const pcJobs = path.join(pcTools, 'jobs');

  // 1. Seed a tiny local git repo and bare origin with tracked hull_table.gd, manifest.json, and tracked .import.
  const seed = path.join(tmp, 'seed');
  fs.mkdirSync(seed, { recursive: true });
  runGit(['init', '-q', '-b', 'main', seed], tmp);
  writeUtf8(path.join(seed, 'godot', 'project.godot'), 'config_version=5\n[application]\nconfig/name="bench3374_test"\n');
  writeUtf8(path.join(seed, 'godot', '.gitignore'), '.godot/\ngen/\nassets/ships/*/\n*.import\n*.uid\n');
  const origHullTable = 'const HULLS = {\n  "deathless|Frigate": "D9_23",\n}\n';
  const origManifest = '{"ships":{"stock":{"res":"res://gen/ships/stock.scn"}}}\n';
  const origImport = '[remap]\nimporter="scene"\nuid="uid://tracked_sample"\n';
  writeUtf8(path.join(seed, 'godot', 'render', 'hull_table.gd'), origHullTable);
  writeUtf8(path.join(seed, 'godot', 'assets', 'ships', 'manifest.json'), origManifest);
  writeUtf8(path.join(seed, 'godot', 'assets', 'ships', 'tracked_sample.import'), origImport);
  runGit(['add', '-A'], seed);
  runGit(['add', '-f', 'godot/assets/ships/tracked_sample.import'], seed);
  runGit(['-c', 'user.name=test', '-c', 'user.email=test@example.invalid', 'commit', '-q', '-m', 'seed pin'], seed);
  const pin = runGit(['rev-parse', 'HEAD'], seed);

  const sourceGit = path.join(tmp, 'source.git');
  runGit(['clone', '-q', '--bare', seed, sourceGit], tmp);

  // 2. Populate tools_live with the real opus_job_head.ps1 and a 2-slot warm pool in facts.json
  // (using OJ_SLOT_AVOID=slot_gpu_2 so both owner and second claimant target exact slot_gpu_1).
  fs.mkdirSync(pcJobs, { recursive: true });
  fs.copyFileSync(HEAD_PS1, path.join(pcJobs, 'opus_job_head.ps1'));
  fs.copyFileSync(SLOT_PAYLOADS_PS1, path.join(pcJobs, 'slot_payloads.ps1'));
  fs.copyFileSync(RUNNER_COMMON_PS1, path.join(pcTools, 'runner_common.ps1'));
  fs.copyFileSync(DISK_SPACE_PS1, path.join(pcTools, 'disk_space.ps1'));
  const baseFacts = JSON.parse(fs.readFileSync(FACTS_JSON, 'utf8'));
  const testFacts = {
    ...baseFacts,
    gpu: {
      ...baseFacts.gpu,
      warmSlots: ['slot_gpu_1', 'slot_gpu_2'],
      alwaysAvailableWarmSlots: 2,
    },
  };
  writeUtf8(path.join(pcTools, 'facts.json'), JSON.stringify(testFacts, null, 2) + '\n');
  writeUtf8(path.join(vt, 'tools_live', 'current.txt'), tlv + '\r\n');

  // 3. Populate fake read-only installed build\godot and job3374 exports.
  writeUtf8(path.join(vt, 'build', 'godot', 'gen', 'manifest.json'), '{"ships":{"D21_23":{"res":"res://gen/ships/D21_23.scn"}}}\n');
  writeUtf8(path.join(vt, 'build', 'godot', 'gen', 'ships', 'D21_23.scn'), 'installed-before-scn\n');
  writeUtf8(path.join(vt, 'build', 'godot', 'assets', 'ships', 'manifest.json'), '{"ships":{"installed":true}}\n');
  writeUtf8(path.join(jp, 'e15_r20', 'E15', 'E15.glb'), 'E15-glb-stub');
  writeUtf8(path.join(jp, 'ship_D21_23', 'out', 'recipe', 'export', 'D21_23', 'D21_23.glb'), 'D21-glb-stub');
  writeUtf8(path.join(src, 'godot', 'bench', 'look_moments_3374r1.json'), '{"moments":[]}\n');

  // 4. Copy the REAL bench3374r1.bat and REAL overlay3374.ps1 into job3374\src\tools\pc\jobs\pilot3374\.
  const pjDir = path.join(src, 'tools', 'pc', 'jobs', 'pilot3374');
  fs.mkdirSync(pjDir, { recursive: true });
  fs.copyFileSync(BAT_PATH, path.join(pjDir, 'bench3374r1.bat'));
  fs.copyFileSync(PS1_PATH, path.join(pjDir, 'overlay3374.ps1'));
  writeUtf8(path.join(pjDir, 'cache3374.py'), '# stub marker\n');

  // 5. Tiny stub tools inside job3374\src\tools\pc\ so zero real Godot or GPU runs occur.
  // A tiny PowerShell locker holds a genuine FileShare.None lock on a target repo file during restore
  // to provoke a real Windows sharing violation in git.exe without any git shim.
  const stubDir = path.join(tmp, 'stubs');
  const lockHelperPs1 = path.join(stubDir, 'hold_file_lock.ps1');
  const startLockPs1 = path.join(stubDir, 'start_file_lock.ps1');
  const stubGodot = path.join(stubDir, 'fake_godot.bat');
  const stubPil = path.join(stubDir, 'fake_pil.bat');
  writeCrlf(lockHelperPs1, `param([string]$Target, [string]$PidFile, [string]$StopFile, [string]$Mode = 'exclusive')
$ErrorActionPreference = 'Stop'
if ($Mode -eq 'shared-read') {
  $fs = [IO.File]::Open($Target, 'Open', 'Read', 'Read')
} else {
  $fs = [IO.File]::Open($Target, 'Open', 'ReadWrite', 'None')
}
try {
  [IO.File]::WriteAllText($PidFile, "$PID")
  $deadline = [DateTime]::UtcNow.AddSeconds(60)
  while ([DateTime]::UtcNow -lt $deadline -and -not (Test-Path -LiteralPath $StopFile)) {
    Start-Sleep -Milliseconds 100
  }
} finally {
  $fs.Dispose()
}
`);
  writeCrlf(startLockPs1, `param([string]$Helper, [string]$Target, [string]$PidFile, [string]$StopFile, [string]$Mode = 'exclusive')
$ErrorActionPreference = 'Stop'
$argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Helper + '"'), ('"' + $Target + '"'), ('"' + $PidFile + '"'), ('"' + $StopFile + '"'), ('"' + $Mode + '"'))
$null = Start-Process -WindowStyle Hidden -FilePath 'powershell.exe' -ArgumentList $argList
$deadline = [DateTime]::UtcNow.AddSeconds(15)
while ([DateTime]::UtcNow -lt $deadline -and -not (Test-Path -LiteralPath $PidFile)) {
  Start-Sleep -Milliseconds 100
}
if (-not (Test-Path -LiteralPath $PidFile)) { throw "locker did not acquire lock on $Target" }
`);
  writeCrlf(stubGodot, `@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "ARGS=%*"
echo %ARGS% | findstr /i /c:"build_assets.gd" > nul
if not errorlevel 1 (
  if not exist "%GAME%\\gen" mkdir "%GAME%\\gen"
  > "%GAME%\\gen\\after_built.txt" echo rebaked-temp-cache
  exit /b 0
)
if "%TEST_PAUSE_MID_OVERLAY%"=="1" (
  > "%OUT%\\mid_overlay_ready.txt" echo mid-overlay-active
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Sleep -Seconds 60"
  exit /b 1
)
if defined TEST_LOCK_REL (
  powershell -NoProfile -ExecutionPolicy Bypass -File "${startLockPs1}" "${lockHelperPs1}" "%C%\\%TEST_LOCK_REL%" "%OUT%\\locker.pid" "%OUT%\\unlock.txt" "exclusive"
  if errorlevel 1 exit /b 1
)
if "%TEST_LOCK_PENDING_SHARED%"=="1" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "${startLockPs1}" "${lockHelperPs1}" "%OUT%\\slot_restore\\pending_hold.txt" "%OUT%\\locker.pid" "%OUT%\\unlock.txt" "shared-read"
  if errorlevel 1 exit /b 1
)
if "%TEST_DELETE_HOLD_BEFORE_CLEAR%"=="1" (
  if exist "%C%\\..\\hold.txt" del /f /q "%C%\\..\\hold.txt"
)
if "%TEST_FAIL_CAPTURE%"=="1" (
  echo LOOK_BENCH_FAILED
  exit /b 1
)
if not exist "%OUT%\\after_bench" mkdir "%OUT%\\after_bench"
> "%OUT%\\after_bench\\bench.json" echo {"ok":true}
echo LOOK_BENCH_DONE
exit /b 0
`);
  writeCrlf(stubPil, `@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "ARGS=%*"
echo %ARGS% | findstr /i /c:" merge " > nul
if not errorlevel 1 (
  if exist "%C%\\..\\hold.txt" copy /y "%C%\\..\\hold.txt" "%OUT%\\hold_during_merge.txt" > nul
  >> "%GAME%\\render\\hull_table.gd" echo # bench3374r1_mutated
  > "%GAME%\\assets\\ships\\manifest.json" echo {"ships":{"mutated":true}}
  > "%GAME%\\assets\\ships\\tracked_sample.import" echo mutated-sidecar=1
  exit /b 0
)
if not exist "%GAME%\\gen\\manifest.json" exit /b 1
echo Cache verified stub
exit /b 0
`);
  writeCrlf(path.join(src, 'tools', 'pc', 'jobs', 'look_bench_import.bat'), `@echo off
setlocal EnableExtensions DisableDelayedExpansion
if not exist "%~1\\.godot" mkdir "%~1\\.godot"
> "%~1\\.godot\\global_script_class_cache.cfg" echo list=[]
echo %~2 | findstr /i /c:"import_cold.txt" > nul
if not errorlevel 1 (
  if "%TEST_FAIL_IMPORT_COLD%"=="1" (
    >> "%~1\\render\\hull_table.gd" echo # pre_overlay_sentinel_3532
    > "%~2" echo stub import cold failed
    exit /b 1
  )
  if "%TEST_MANUAL_HOLD_BEFORE_SAVE%"=="1" (
    >> "%~1\\render\\hull_table.gd" echo # pre_hold_sentinel_3532
    > "%~1\\..\\..\\hold.txt" echo Manual Board hold before save
  )
  if not exist "%~1\\gen" mkdir "%~1\\gen"
  > "%~1\\gen\\slot_own_sentinel.txt" echo ORIGINAL_SLOT_CACHE_3532
)
> "%~2" echo stub import ok
exit /b 0
`);
  writeCrlf(path.join(src, 'tools', 'pc', 'job_wrap.bat'), `@echo off
if /i "%~1"=="init" goto jw_init
if /i "%~1"=="copy" goto jw_copy
if /i "%~1"=="run" goto jw_run
if /i "%~1"=="fail" goto jw_fail
if /i "%~1"=="end" goto jw_end
exit /b 2
:jw_init
set "JW_OUT=%~2"
set "JW_FAILED="
set "JW_ST=%~2\\status.txt"
set "JW_GODOT=${stubGodot}"
set "JW_PIL=${stubPil}"
if not exist "%JW_OUT%" mkdir "%JW_OUT%"
>> "%JW_ST%" echo job start stub
exit /b 0
:jw_copy
if /i "%~nx3"=="gen" if defined C if exist "%C%\\..\\hold.txt" copy /y "%C%\\..\\hold.txt" "%JW_OUT%\\hold_before_copy_gen.txt" > nul
robocopy "%~2" "%~3" /E /NFL /NDL /NJH /NJS /R:1 /W:1 > "%~4" 2>&1
if errorlevel 8 exit /b 1
exit /b 0
:jw_run
set "JW_STEP="
set "JW_EXPECT="
if /i "%~3"=="%JW_GODOT%" goto jw_run_godot
if /i "%~3"=="%JW_PIL%" goto jw_run_pil
echo unexpected stub run: %*
exit /b 1
:jw_run_godot
call "%JW_GODOT%" %*
exit /b %ERRORLEVEL%
:jw_run_pil
call "%JW_PIL%" %*
exit /b %ERRORLEVEL%
:jw_fail
>> "%JW_ST%" echo FAILED: %~2
if defined JW_FAILED (set "JW_FAILED=%JW_FAILED%, %~2") else (set "JW_FAILED=%~2")
exit /b 1
:jw_end
if defined JW_FAILED (
  >> "%JW_ST%" echo done FAILED: %JW_FAILED%
  > "%JW_OUT%\\done.txt" echo FAILED: %JW_FAILED%
  exit /b 1
)
>> "%JW_ST%" echo done PASS
> "%JW_OUT%\\done.txt" echo PASS
exit /b 0
`);

  const baseEnv = {
    ...process.env,
    USERPROFILE: profile,
    PC_RUNNER_TEST: '1',
    PC_TEST_HELPER: '1',
    PC_TEST_HELPER_VT: vt,
    PC_TEST_SOURCE: sourceGit,
    PC_GPU_MODE: 'none',
    PC_GPU_QUEUE_MODE: '',
    PC_GPU_QUEUE_TOKEN: '',
    OJ_SLOT_AVOID: 'slot_gpu_2',
    OJ_SLOT_WAIT_MINUTES: '0',
    PC_TEST_SPACE_FREE_MB: String((baseFacts.disk.floorGb + baseFacts.gpu.warmSlotGiB + 10) * 1024),
    POWERSHELL_TELEMETRY_OPTOUT: '1',
  };
  delete baseEnv.PC_TEST_SLOT_OWNER_PID;

  const benchBat = path.join(pjDir, 'bench3374r1.bat');
  const headScript = path.join(pcJobs, 'opus_job_head.ps1');
  const overlayScript = path.join(pjDir, 'overlay3374.ps1');
  const slotDir = path.join(vt, 'slots', 'slot_gpu_1');
  const slot2Dir = path.join(vt, 'slots', 'slot_gpu_2');
  const sleepers = [];
  const asyncTrees = [];
  const lockOuts = [];

  function startSharedReadLock(targetPath, lockDir) {
    fs.mkdirSync(lockDir, { recursive: true });
    lockOuts.push(lockDir);
    const pidFile = path.join(lockDir, 'locker.pid');
    const stopFile = path.join(lockDir, 'unlock.txt');
    const r = spawnSync('powershell.exe', [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', startLockPs1,
      lockHelperPs1, targetPath, pidFile, stopFile, 'shared-read',
    ], { env: baseEnv, encoding: 'utf8', windowsHide: true, timeout: 30000 });
    if (r.error) throw r.error;
    assert.equal(r.status, 0, `shared-read locker failed:\n${r.stdout}\n${r.stderr}`);
  }

  function startSleeper() {
    const child = spawn(process.execPath, ['-e', 'setTimeout(() => {}, 120000)'], { stdio: 'ignore', windowsHide: true });
    child.on('error', () => {});
    assert(child.pid, 'failed to start stand-in claimant process');
    sleepers.push(child.pid);
    return child.pid;
  }

  function releaseFileLock(outDir) {
    const pidFile = path.join(outDir, 'locker.pid');
    const stopFile = path.join(outDir, 'unlock.txt');
    writeUtf8(stopFile, 'unlock\n');
    if (fs.existsSync(pidFile)) {
      const pid = Number(readText(pidFile).trim());
      if (pid > 0) {
        if (!waitFor(() => !testPidExists(pid), 5000)) {
          killTestPid(pid, 'SIGKILL');
          waitFor(() => !testPidExists(pid), 3000);
        }
      }
    }
  }

  function runBench(benchName, extraEnv = {}) {
    const outDir = path.join(jp, benchName);
    lockOuts.push(outDir);
    const env = {
      ...baseEnv,
      TEST_LOCK_REL: '',
      TEST_LOCK_PENDING_SHARED: '',
      TEST_DELETE_HOLD_BEFORE_CLEAR: '',
      TEST_FAIL_IMPORT_COLD: '',
      TEST_MANUAL_HOLD_BEFORE_SAVE: '',
      TEST_FAIL_CAPTURE: '',
      TEST_PAUSE_MID_OVERLAY: '',
      ...extraEnv,
    };
    const r = spawnSync('cmd.exe', ['/d', '/c', benchBat, outDir, 'D21_23', pin], {
      env,
      encoding: 'utf8',
      windowsHide: true,
      timeout: 120000,
    });
    if (r.error) throw r.error;
    return {
      status: r.status,
      outDir,
      stdout: r.stdout || '',
      stderr: r.stderr || '',
      checkout: fs.existsSync(path.join(outDir, 'checkout.txt')) ? readText(path.join(outDir, 'checkout.txt')) : '',
      done: fs.existsSync(path.join(outDir, 'done.txt')) ? readText(path.join(outDir, 'done.txt')).trim() : '',
    };
  }

  function spawnBenchAsync(benchName, extraEnv = {}) {
    const outDir = path.join(jp, benchName);
    lockOuts.push(outDir);
    const env = {
      ...baseEnv,
      TEST_LOCK_REL: '',
      TEST_LOCK_PENDING_SHARED: '',
      TEST_DELETE_HOLD_BEFORE_CLEAR: '',
      TEST_FAIL_IMPORT_COLD: '',
      TEST_MANUAL_HOLD_BEFORE_SAVE: '',
      TEST_FAIL_CAPTURE: '',
      TEST_PAUSE_MID_OVERLAY: '',
      ...extraEnv,
    };
    const child = spawn('cmd.exe', ['/d', '/c', benchBat, outDir, 'D21_23', pin], {
      env,
      stdio: 'ignore',
      windowsHide: true,
    });
    child.on('error', () => {});
    assert(child.pid, 'failed to spawn async bench3374r1.bat');
    asyncTrees.push(child.pid);
    return { child, pid: child.pid, outDir };
  }

  function runHead(args, extraEnv = {}) {
    const r = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', headScript, ...args], {
      env: { ...baseEnv, ...extraEnv },
      encoding: 'utf8',
      windowsHide: true,
      timeout: 90000,
    });
    if (r.error) throw r.error;
    return { status: r.status, out: (r.stdout || '') + '\n' + (r.stderr || '') };
  }

  function runOverlay(args, extraEnv = {}) {
    const r = spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', overlayScript, ...args], {
      env: { ...baseEnv, ...extraEnv },
      encoding: 'utf8',
      windowsHide: true,
      timeout: 60000,
    });
    if (r.error) throw r.error;
    return { status: r.status, out: (r.stdout || '') + '\n' + (r.stderr || '') };
  }

  function claimAttempt(attemptDir, tag = 'lb3374r1', extraEnv = {}) {
    fs.mkdirSync(attemptDir, { recursive: true });
    const ownerPid = startSleeper();
    const res = runHead(['slot', attemptDir, tag, pin], { PC_TEST_SLOT_OWNER_PID: String(ownerPid), ...extraEnv });
    return { ...res, attemptDir, ownerPid };
  }

  function claimAsSecond(attemptName) {
    return claimAttempt(path.join(vt, 'claimant2', attemptName), 'claimant2');
  }

  function releaseAttempt(attemptDir) {
    if (fs.existsSync(path.join(attemptDir, 'slot.txt'))) {
      runHead(['slotrelease', attemptDir]);
    }
  }

  function cleanup() {
    for (const pid of asyncTrees) {
      try { killProcessTree(pid); } catch { /* ignore */ }
    }
    for (const outDir of lockOuts) {
      try { releaseFileLock(outDir); } catch { /* ignore */ }
    }
    for (const pid of sleepers) {
      if (testPidExists(pid)) killTestPid(pid, 'SIGKILL');
    }
    for (const dir of [slotDir, slot2Dir]) {
      const holderPid = parseHolderPid(dir);
      if (holderPid && testPidExists(holderPid)) {
        killTestPid(holderPid, 'SIGKILL');
        waitFor(() => !testPidExists(holderPid), 5000);
      }
    }
  }

  return {
    vt, jp, pin, slotDir, slot2Dir, origHullTable, origManifest, origImport,
    runBench, spawnBenchAsync, runHead, runOverlay, claimAttempt, claimAsSecond, releaseAttempt, startSharedReadLock, releaseFileLock, cleanup,
  };
}

function runWindowsFixtures() {
  // Case 1: Clean run -> pre-mutate restore-pending hold.txt is written BEFORE mutating godot/gen,
  // manifest.json, or hull_table.gd, stays active during merge, is cleared ONLY after verified
  // restore + hull_table.gd reset, and slot_gpu_1 is cleanly released and reused by a second claimant.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-ok-'));
    const fx = setupFixture(tmp);
    try {
      const r = fx.runBench('bench_ok');
      assert.equal(r.status, 0, `expected exit 0:\ncheckout:\n${r.checkout}\nstdout:\n${r.stdout}\nstderr:\n${r.stderr}`);
      assert.equal(r.done, 'PASS', `expected PASS done.txt, got: ${r.done}`);

      // Pre-mutation restore-pending hold MUST have been written BEFORE copy_gen and stayed active through merge.
      const beforeCopyHoldPath = path.join(r.outDir, 'hold_before_copy_gen.txt');
      const duringMergeHoldPath = path.join(r.outDir, 'hold_during_merge.txt');
      assert(fs.existsSync(beforeCopyHoldPath), 'restore-pending hold.txt must already exist before copying installed gen');
      assert(fs.existsSync(duringMergeHoldPath), 'restore-pending hold.txt must stay active during merge');
      const armedHold = readText(beforeCopyHoldPath);
      assert.match(armedHold, /^bench3374r1 restore pending: overlay active\r?$/m, armedHold);
      assert.match(armedHold, /^state: restore-pending\r?$/m, armedHold);
      assert.match(armedHold, /^slot: slot_gpu_1\r?$/m, armedHold);
      assert.match(armedHold, new RegExp(`^pin: ${fx.pin}\\r?$`, 'm'), armedHold);
      assert.equal(readText(duringMergeHoldPath), armedHold, 'restore-pending hold must stay unchanged through merge');
      assert.match(r.checkout, /restore-pending hold armed/, r.checkout);
      assert.match(r.checkout, /restore-pending hold cleared: /, r.checkout);
      assert(r.checkout.indexOf('restore-pending hold cleared: ') < r.checkout.indexOf(' let go'),
        'restore-pending hold must clear before slotrelease');

      // Clean finish assertions.
      assert(!fs.existsSync(path.join(fx.slotDir, 'hold.txt')), 'clean restore must clear its restore-pending hold.txt');
      assert(!fs.existsSync(path.join(r.outDir, 'slot_restore', 'pending_hold.txt')), 'pending_hold.txt receipt removed on clean clear-hold');
      assert.equal(readText(path.join(r.outDir, 'slot_restore', 'had_original_gen.txt')).trim(), `yes|${fx.pin}`,
        'had_original_gen.txt records original gen presence');
      assert.equal(readText(path.join(r.outDir, 'slot_restore', 'restore_completed.txt')).trim(), `yes|${fx.pin}`,
        'restore_completed.txt records clean completion');
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'gen', 'slot_own_sentinel.txt')).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'clean restore puts slot saved ship cache back');
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'render', 'hull_table.gd')).replace(/\r\n/g, '\n'), fx.origHullTable,
        'clean restore puts hull_table.gd back to HEAD');
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'assets', 'ships', 'manifest.json')).replace(/\r\n/g, '\n'), fx.origManifest,
        'clean restore puts ship manifest back');
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'assets', 'ships', 'tracked_sample.import')).replace(/\r\n/g, '\n'), fx.origImport,
        'clean restore puts tracked import sidecar back');
      assert(!fs.existsSync(path.join(r.outDir, 'slot_restore', 'overlay_started.txt')), 'overlay marker removed on clean restore');
      assert(!fs.existsSync(path.join(r.outDir, 'slot_restore', 'gen_restored.txt')), 'gen_restored marker removed on clean restore');
      assert.match(readText(path.join(fx.slotDir, 'owner.txt')), /^released /m, 'clean restore marks owner.txt released');

      waitHolderGoneAndLeaseFree(fx.slotDir, 'case1-clean');

      const c2 = fx.claimAsSecond('out_20261209_180001_1');
      try {
        assert.equal(c2.status, 0, `second claimant should reuse cleanly released slot:\n${c2.out}`);
        assert.match(c2.out, /slot slot_gpu_1 taken for /, 'second claimant reused slot_gpu_1');
        assert.equal(readText(path.join(c2.attemptDir, 'slot_repo.txt')).trim().toLowerCase(),
          path.join(fx.slotDir, 'repo').toLowerCase());

        // Negative guards: the earlier bench attempt cannot quarantine or clear-hold claimant 2's slot.
        const stale = fx.runOverlay(['quarantine', path.join(fx.slotDir, 'repo'), r.outDir, fx.pin, 'stale attempt']);
        assert.notEqual(stale.status, 0, 'stale attempt must be refused from quarantining another owner slot');
        assert.match(stale.out, /refused to quarantine slot_gpu_1: owner\.txt no longer matches/, stale.out);
        assert(!fs.existsSync(path.join(fx.slotDir, 'hold.txt')), 'stale attempt must not create hold.txt');

        const staleClear = fx.runOverlay(['clear-hold', path.join(fx.slotDir, 'repo'), r.outDir, fx.pin]);
        assert.notEqual(staleClear.status, 0, 'stale attempt must be refused from clearing another owner slot hold');
        assert.match(staleClear.out, /refused to clear-hold slot_gpu_1: owner\.txt no longer matches/, staleClear.out);
      } finally {
        fx.releaseAttempt(c2.attemptDir);
      }
      console.log('PASS case 1: clean run arms pre-mutate hold, clears it after verified restore, releases slot_gpu_1 for reuse (stale actions refused)');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 2: Real Windows sharing lock on tracked .import sidecar -> saved ship cache IS restored,
  // restore-pending hold.txt upgraded to quarantine, slotrelease skipped, owner exits and drops
  // .slot-lease, second claimant REFUSED.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-sidecar-'));
    const fx = setupFixture(tmp);
    try {
      const r = fx.runBench('bench_fail_sidecar', { TEST_LOCK_REL: 'godot\\assets\\ships\\tracked_sample.import' });
      assert.notEqual(r.status, 0, 'bench must fail closed on sidecar restore error');
      assert.match(r.done, /^FAILED:/, `done.txt must record failure, got: ${r.done}`);
      assert.match(r.checkout, /unable to unlink old 'godot\/assets\/ships\/tracked_sample\.import'|could not restore tracked Godot import sidecars/,
        `expected real sharing failure in checkout.txt:\n${r.checkout}`);
      assert.match(r.checkout, /could not restore tracked Godot import sidecars/, r.checkout);
      assert.match(r.checkout, /quarantining warm slot and skipping slotrelease/, r.checkout);
      assert.match(r.checkout, /slot quarantined: /, r.checkout);
      assert(!/restore-pending hold cleared: /.test(r.checkout), `clear-hold must NOT clear hold on failed restore:\n${r.checkout}`);
      assert(!/slot .* let go/.test(r.checkout), `slotrelease must NOT run on failed restore:\n${r.checkout}`);

      // Saved ship cache MUST already be moved back into repo\godot\gen despite sidecar failure.
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'gen', 'slot_own_sentinel.txt')).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'saved ship cache must be restored even when import sidecar restore throws');
      assert(!fs.existsSync(path.join(r.outDir, 'slot_restore', 'gen')), 'slot_restore\\gen was moved back to repo\\godot\\gen');
      assert(fs.existsSync(path.join(r.outDir, 'slot_restore', 'overlay_started.txt')), 'overlay_started.txt stays after failed restore');
      assert(fs.existsSync(path.join(r.outDir, 'slot_restore', 'gen_restored.txt')), 'gen_restored.txt protects restored cache on retry');

      // Release the sharing lock, then verify repeat overlay3374.ps1 restore does NOT delete the restored cache.
      fx.releaseFileLock(r.outDir);
      const retry = fx.runOverlay(['restore', path.join(fx.slotDir, 'repo'), r.outDir, fx.pin]);
      assert.equal(retry.status, 0, `idempotent retry should succeed without deleting saved cache:\n${retry.out}`);
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'gen', 'slot_own_sentinel.txt')).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'repeat restore must keep the already-restored saved ship cache intact');

      // Durable quarantine marker checks.
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      assert(fs.existsSync(holdPath), 'durable hold.txt must exist on slot_gpu_1');
      const holdText = readText(holdPath);
      assert.match(holdText, /^bench3374r1 restore failed: overlay3374 restore failed\r?$/m, holdText);
      assert.match(holdText, /^previous: restore-pending\r?$/m, holdText);
      assert.match(holdText, /The Board removes this file once it has looked\./, holdText);
      assert(!/^released /m.test(readText(path.join(fx.slotDir, 'owner.txt'))), 'owner.txt must not be marked released');

      // Owner process has already exited; wait until slothold exits and drops .slot-lease.
      waitHolderGoneAndLeaseFree(fx.slotDir, 'case2-sidecar');

      // Second claimant MUST be refused after owner exit and lease disposal.
      const c2 = fx.claimAsSecond('out_20261209_180002_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused on quarantined slot:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      assert(!fs.existsSync(path.join(c2.attemptDir, 'slot.txt')), 'refused claimant must have no slot.txt');
      assert(!fs.existsSync(path.join(c2.attemptDir, 'slot_repo.txt')), 'refused claimant must have no slot_repo.txt');
      assert(fs.existsSync(holdPath), 'hold.txt must remain after refused claim');

      // Janitor rehabilitate and young queue heal must NOT clear the quarantine hold.
      const rehab = fx.runHead(['slotrehabilitate', 'slot_gpu_1']);
      assert.match(rehab.out, /GPU slot hold kept: slot_gpu_1 \(not an automatic slot hold\)/, rehab.out);
      assert(fs.existsSync(holdPath), 'slotrehabilitate must keep quarantine hold.txt');
      const heal = fx.runHead(['slotqueueheal']);
      assert.match(heal.out, /GPU warm slot kept: slot_gpu_1/, heal.out);
      assert(fs.existsSync(holdPath), 'slotqueueheal must keep young quarantine hold.txt');

      console.log('PASS case 2: sidecar sharing failure restores saved cache, quarantines slot_gpu_1, and refuses second claimant after owner exit');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 3: Real Windows sharing lock on hull_table.gd (while overlay3374.ps1 restore succeeds) ->
  // bench3374r1.bat skips clear-hold, quarantines slot_gpu_1, skips slotrelease, exits nonzero, and refuses second claimant.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-hull-'));
    const fx = setupFixture(tmp);
    try {
      const r = fx.runBench('bench_fail_hull', { TEST_LOCK_REL: 'godot\\render\\hull_table.gd' });
      fx.releaseFileLock(r.outDir);
      assert.notEqual(r.status, 0, 'bench must fail closed on hull_table.gd restore error');
      assert.match(r.done, /^FAILED:/, `done.txt must record failure, got: ${r.done}`);
      assert.match(r.checkout, /unable to unlink old 'godot\/render\/hull_table\.gd'/, r.checkout);
      assert.match(r.checkout, /bench3374r1: restore failed: hull_table\.gd restore failed; quarantining warm slot and skipping slotrelease/, r.checkout);
      assert(!/restore-pending hold cleared: /.test(r.checkout), `clear-hold must NOT run when hull_table.gd restore fails:\n${r.checkout}`);
      assert(!/slot .* let go/.test(r.checkout), `slotrelease must NOT run when hull_table.gd restore fails:\n${r.checkout}`);
      assert.equal(readText(path.join(fx.slotDir, 'repo', 'godot', 'gen', 'slot_own_sentinel.txt')).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'overlay3374.ps1 restore still restores saved ship cache when hull_table.gd restore fails');

      const holdPath = path.join(fx.slotDir, 'hold.txt');
      assert(fs.existsSync(holdPath), 'durable hold.txt must exist on hull_table.gd restore failure');
      assert.match(readText(holdPath), /^bench3374r1 restore failed: hull_table\.gd restore failed\r?$/m);

      waitHolderGoneAndLeaseFree(fx.slotDir, 'case3-hull');

      const c2 = fx.claimAsSecond('out_20261209_180003_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused after hull_table.gd failure:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      assert(fs.existsSync(holdPath), 'hold.txt must stay intact after refused claim');
      console.log('PASS case 3: hull_table.gd sharing failure quarantines slot_gpu_1 and refuses second claimant after owner exit');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 4: Render failure (:failed path) combined with restore failure -> still quarantines slot_gpu_1 and refuses second claimant.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-failed-path-'));
    const fx = setupFixture(tmp);
    try {
      const r = fx.runBench('bench_fail_both', {
        TEST_FAIL_CAPTURE: '1',
        TEST_LOCK_REL: 'godot\\assets\\ships\\tracked_sample.import',
      });
      fx.releaseFileLock(r.outDir);
      assert.notEqual(r.status, 0, 'bench must exit nonzero on :failed path');
      assert.match(r.done, /slot restore failed, warm slot quarantined/, `done.txt should note quarantine on :failed path, got: ${r.done}`);
      assert(!/restore-pending hold cleared: /.test(r.checkout), `clear-hold must NOT run on :failed path when restore fails:\n${r.checkout}`);
      assert(!/slot .* let go/.test(r.checkout), `slotrelease must NOT run on :failed path when restore fails:\n${r.checkout}`);
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      assert(fs.existsSync(holdPath), 'durable hold.txt must exist on :failed path restore failure');

      waitHolderGoneAndLeaseFree(fx.slotDir, 'case4-failed-path');

      const c2 = fx.claimAsSecond('out_20261209_180004_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused on :failed path quarantine:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      console.log('PASS case 4: :failed path with restore failure quarantines slot_gpu_1 and refuses second claimant after owner exit');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 5: Direct launch killed mid-overlay (never reaches :restore_slot or end quarantine) ->
  // durable pre-mutation restore-pending hold.txt is ALREADY on disk; after owner dies and
  // slothold drops .slot-lease, a second claimant targeting slot_gpu_1 is REFUSED, and
  // slotrehabilitate / young slotqueueheal keep the restore-pending hold intact.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-killed-mid-'));
    const fx = setupFixture(tmp);
    try {
      const run = fx.spawnBenchAsync('bench_killed_mid', { TEST_PAUSE_MID_OVERLAY: '1' });
      const readyPath = path.join(run.outDir, 'mid_overlay_ready.txt');
      assert(waitFor(() => fs.existsSync(readyPath), 45000), 'bench did not reach mid-overlay pause in time');

      const holdPath = path.join(fx.slotDir, 'hold.txt');
      assert(fs.existsSync(path.join(run.outDir, 'hold_before_copy_gen.txt')),
        'restore-pending hold.txt must already exist before copy_gen mutates slot');
      assert(fs.existsSync(holdPath), 'durable restore-pending hold.txt must already be on disk mid-overlay');
      const holdText = readText(holdPath);
      assert.match(holdText, /^bench3374r1 restore pending: overlay active\r?$/m, holdText);
      assert.match(holdText, /^state: restore-pending\r?$/m, holdText);
      assert.match(holdText, /^slot: slot_gpu_1\r?$/m, holdText);
      assert.match(holdText, new RegExp(`^pin: ${fx.pin}\\r?$`, 'm'), holdText);
      assert.match(readText(path.join(fx.slotDir, 'repo', 'godot', 'render', 'hull_table.gd')), /# bench3374r1_mutated/,
        'slot repo is actively mutated when process is killed');
      const holderPid = parseHolderPid(fx.slotDir);
      assert(holderPid > 0 && testPidExists(holderPid), 'slothold must be running while bench is alive');

      // Hard-kill the bench cmd.exe process tree so it NEVER runs :restore_slot or quarantine.
      killProcessTree(run.pid);

      const checkoutText = fs.existsSync(path.join(run.outDir, 'checkout.txt')) ? readText(path.join(run.outDir, 'checkout.txt')) : '';
      assert(!/slot quarantined:/.test(checkoutText), 'killed direct launch must not reach end quarantine');
      assert(!/restore-pending hold cleared:/.test(checkoutText), 'killed direct launch must not clear restore-pending hold');
      assert(!/slot .* let go/.test(checkoutText), 'killed direct launch must not reach slotrelease');

      // Let slothold naturally detect the dead owner process and drop .slot-lease.
      waitHolderGoneAndLeaseFree(fx.slotDir, 'case5-killed-mid');

      assert(fs.existsSync(holdPath), 'pre-mutation restore-pending hold.txt must survive owner crash and lease drop');
      assert.equal(readText(holdPath), holdText, 'restore-pending hold.txt must remain intact after lease drop');

      const c2 = fx.claimAsSecond('out_20261209_180005_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused after mid-overlay kill:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      assert(!fs.existsSync(path.join(c2.attemptDir, 'slot.txt')), 'refused claimant must have no slot.txt');
      assert(!fs.existsSync(path.join(c2.attemptDir, 'slot_repo.txt')), 'refused claimant must have no slot_repo.txt');
      assert(fs.existsSync(holdPath), 'hold.txt must stay intact after refused claim');

      const rehab = fx.runHead(['slotrehabilitate', 'slot_gpu_1']);
      assert.match(rehab.out, /GPU slot hold kept: slot_gpu_1 \(not an automatic slot hold\)/, rehab.out);
      assert(fs.existsSync(holdPath), 'slotrehabilitate must keep restore-pending hold.txt');
      const heal = fx.runHead(['slotqueueheal']);
      assert.match(heal.out, /GPU warm slot kept: slot_gpu_1/, heal.out);
      assert(fs.existsSync(holdPath), 'slotqueueheal must keep young restore-pending hold.txt');

      console.log('PASS case 5: direct launch killed mid-overlay leaves pre-mutation restore-pending hold.txt blocking second claimant after lease drop');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 6: Ambiguous retry state (had_original_gen=yes, slot_restore/gen absent, godot/gen present,
  // gen_restored.txt absent) -> overlay3374.ps1 restore MUST NOT delete godot/gen (sentinel survives
  // untouched), exits nonzero, leaves hold.txt intact, and blocks second claimant. Also verifies the
  // clean no-original-gen path (had_original_gen=no deletes temporary overlay godot/gen cleanly).
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-ambig-'));
    const fx = setupFixture(tmp);
    try {
      const attemptDir = path.join(fx.jp, 'bench_ambig');
      const claim = fx.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `initial claim failed:\n${claim.out}`);
      const repoDir = path.join(fx.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      const sentinel = path.join(genDir, 'slot_own_sentinel.txt');
      writeUtf8(sentinel, 'ORIGINAL_SLOT_CACHE_3532\n');

      const saveRes = fx.runOverlay(['save', repoDir, attemptDir, fx.pin]);
      assert.equal(saveRes.status, 0, `overlay save failed:\n${saveRes.out}`);
      const backupDir = path.join(attemptDir, 'slot_restore');
      const oldGenDir = path.join(backupDir, 'gen');
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      assert.equal(readText(path.join(backupDir, 'had_original_gen.txt')).trim(), `yes|${fx.pin}`);
      assert(fs.existsSync(holdPath), 'save must arm restore-pending hold.txt');
      assert(fs.existsSync(oldGenDir), 'save must move original gen to slot_restore\\gen');
      assert(!fs.existsSync(genDir), 'original gen was moved away');

      // Simulate interrupted restore AFTER [IO.Directory]::Move($oldGen, $gen) succeeded
      // and BEFORE writing gen_restored.txt.
      fs.renameSync(oldGenDir, genDir);
      assert(fs.existsSync(sentinel), 'restored original sentinel is in godot\\gen');
      assert(!fs.existsSync(oldGenDir), 'slot_restore\\gen is absent');
      assert(!fs.existsSync(path.join(backupDir, 'gen_restored.txt')), 'gen_restored.txt is absent');
      assert(fs.existsSync(path.join(backupDir, 'overlay_started.txt')), 'overlay_started.txt is still present');

      const ambig = fx.runOverlay(['restore', repoDir, attemptDir, fx.pin]);
      assert.notEqual(ambig.status, 0, `ambiguous retry state MUST fail closed:\n${ambig.out}`);
      assert.match(ambig.out, /ambiguous restore state: original godot\/gen existed \(had_original_gen=yes\)/, ambig.out);
      assert.equal(readText(sentinel).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'ambiguous retry MUST NOT delete godot/gen; original sentinel must survive untouched');
      assert(fs.existsSync(holdPath), 'hold.txt MUST stay intact after ambiguous restore refusal');

      const blockedClear = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(blockedClear.status, 0, 'clear-hold MUST refuse when restore did not complete');
      assert(fs.existsSync(holdPath), 'hold.txt MUST remain intact after refused clear-hold');

      // Owner exits without slotrelease; slothold drops lease; second claimant MUST be refused.
      killTestPid(claim.ownerPid, 'SIGKILL');
      waitFor(() => !testPidExists(claim.ownerPid), 5000);
      waitHolderGoneAndLeaseFree(fx.slotDir, 'case6-ambig');

      const c2 = fx.claimAsSecond('out_20261209_180006_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused on held ambiguous slot:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      assert.equal(readText(sentinel).trim(), 'ORIGINAL_SLOT_CACHE_3532',
        'original cache sentinel still intact after refused second claim');

      console.log('PASS case 6a: ambiguous retry keeps godot/gen intact, fails closed, preserves hold.txt, and blocks second claimant');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }

    // Case 6b: No original godot/gen existed (had_original_gen=no) -> temporary overlay godot/gen IS cleanly deleted.
    const tmpNoOrig = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-noorig-'));
    const fxNoOrig = setupFixture(tmpNoOrig);
    try {
      const attemptDir = path.join(fxNoOrig.jp, 'bench_noorig');
      const claim = fxNoOrig.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `claim failed:\n${claim.out}`);
      const repoDir = path.join(fxNoOrig.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      if (fs.existsSync(genDir)) fs.rmSync(genDir, { recursive: true, force: true });
      assert(!fs.existsSync(genDir), 'slot starts with no godot\\gen');

      const saveRes = fxNoOrig.runOverlay(['save', repoDir, attemptDir, fxNoOrig.pin]);
      assert.equal(saveRes.status, 0, `save with no original gen failed:\n${saveRes.out}`);
      assert.equal(readText(path.join(attemptDir, 'slot_restore', 'had_original_gen.txt')).trim(), `no|${fxNoOrig.pin}`);
      assert(fs.existsSync(path.join(fxNoOrig.slotDir, 'hold.txt')), 'save arms hold.txt even when no original gen existed');

      // Populate temporary overlay gen and mutate manifest.
      writeUtf8(path.join(genDir, 'temp_overlay.txt'), 'temp-overlay-only\n');
      writeUtf8(path.join(repoDir, 'godot', 'assets', 'ships', 'manifest.json'), '{"ships":{"temp":true}}\n');

      const res = fxNoOrig.runOverlay(['restore', repoDir, attemptDir, fxNoOrig.pin]);
      assert.equal(res.status, 0, `restore for had_original_gen=no failed:\n${res.out}`);
      assert(!fs.existsSync(genDir), 'temporary overlay godot/gen must be removed when had_original_gen=no');
      assert.equal(readText(path.join(repoDir, 'godot', 'assets', 'ships', 'manifest.json')).replace(/\r\n/g, '\n'),
        fxNoOrig.origManifest, 'manifest restored');

      const clr = fxNoOrig.runOverlay(['clear-hold', repoDir, attemptDir, fxNoOrig.pin]);
      assert.equal(clr.status, 0, `clear-hold for had_original_gen=no failed:\n${clr.out}`);
      assert(!fs.existsSync(path.join(fxNoOrig.slotDir, 'hold.txt')), 'hold.txt cleared after verified no-orig restore');
      fxNoOrig.releaseAttempt(attemptDir);
      console.log('PASS case 6b: had_original_gen=no deletes temporary overlay godot/gen and clears restore-pending hold cleanly');
    } finally {
      fxNoOrig.cleanup();
      removeTestDir(tmpNoOrig);
    }
  }

  // Case 7: Foreign/manual hold.txt and premature clear-hold guards ->
  // (a) pre-existing manual hold.txt blocks save and clear-hold without touching hold.txt or godot/gen;
  // (b) clear-hold refuses when hull_table.gd is still mutated;
  // (c) clear-hold NEVER clears a modified or replaced manual/foreign hold.txt.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-foreign-'));
    const fx = setupFixture(tmp);
    try {
      const attemptDir = path.join(fx.jp, 'bench_foreign');
      const claim = fx.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `claim failed:\n${claim.out}`);
      const repoDir = path.join(fx.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      const sentinel = path.join(genDir, 'slot_own_sentinel.txt');
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      writeUtf8(sentinel, 'ORIGINAL_SLOT_CACHE_3532\n');

      // 7a. Pre-existing manual hold.txt blocks save and clear-hold.
      const manualHold = 'Manual Board hold: inspecting GPU hardware\r\nThe Board removes this file once it has looked.\r\n';
      writeUtf8(holdPath, manualHold);
      const saveBlocked = fx.runOverlay(['save', repoDir, attemptDir, fx.pin]);
      assert.notEqual(saveBlocked.status, 0, 'save must refuse when slot already has a hold.txt');
      assert.match(saveBlocked.out, /slot already has a hold marker/, saveBlocked.out);
      assert.equal(readText(holdPath), manualHold, 'save must leave pre-existing manual hold.txt untouched');
      assert.equal(readText(sentinel).trim(), 'ORIGINAL_SLOT_CACHE_3532', 'save must not move godot/gen when refused');

      const clearNoReceipt = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearNoReceipt.status, 0, 'clear-hold must refuse to clear a foreign hold with no receipt');
      assert.equal(readText(holdPath), manualHold, 'clear-hold must leave foreign hold.txt untouched');

      // 7b. Remove manual hold, arm our own restore-pending hold via save, mutate hull_table.gd.
      fs.unlinkSync(holdPath);
      const saveOk = fx.runOverlay(['save', repoDir, attemptDir, fx.pin]);
      assert.equal(saveOk.status, 0, `save after manual hold removed failed:\n${saveOk.out}`);
      const exactPendingHold = readText(holdPath);
      assert.match(exactPendingHold, /^state: restore-pending\r?$/m);

      writeUtf8(path.join(genDir, 'temp_after.txt'), 'temp\n');
      writeUtf8(path.join(repoDir, 'godot', 'render', 'hull_table.gd'), fx.origHullTable + '# dirty_hull\n');
      writeUtf8(path.join(repoDir, 'godot', 'assets', 'ships', 'manifest.json'), '{"ships":{"dirty":true}}\n');

      // Premature clear-hold BEFORE restore MUST refuse.
      const clearBeforeRestore = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearBeforeRestore.status, 0, 'clear-hold must refuse while overlay_started.txt is still present');
      assert.match(clearBeforeRestore.out, /overlay_started\.txt is still present/, clearBeforeRestore.out);
      assert.equal(readText(holdPath), exactPendingHold, 'hold.txt must remain intact');

      // Restore overlay cleanly, leaving hull_table.gd STILL mutated -> clear-hold MUST refuse!
      const restoreOk = fx.runOverlay(['restore', repoDir, attemptDir, fx.pin]);
      assert.equal(restoreOk.status, 0, `overlay restore failed:\n${restoreOk.out}`);
      const clearDirtyHull = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearDirtyHull.status, 0, 'clear-hold must refuse when hull_table.gd is still mutated');
      assert.match(clearDirtyHull.out, /hull_table\.gd does not match HEAD/, clearDirtyHull.out);
      assert.equal(readText(holdPath), exactPendingHold, 'hold.txt must stay intact while hull_table.gd is dirty');

      // Clean hull_table.gd now.
      runGit(['-C', repoDir, 'checkout', '-q', 'HEAD', '--', 'godot/render/hull_table.gd'], tmp);

      // 7c. Board appends a note to our restore-pending hold.txt -> clear-hold MUST NOT clear it!
      const appendedHold = exactPendingHold + 'Board note: hold for manual check\r\n';
      writeUtf8(holdPath, appendedHold);
      const clearAppended = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearAppended.status, 0, 'clear-hold must refuse if hold.txt was modified/appended');
      assert.match(clearAppended.out, /foreign or modified hold left intact/, clearAppended.out);
      assert.equal(readText(holdPath), appendedHold, 'modified hold.txt must remain untouched');

      // Replace hold.txt with a manual foreign hold -> clear-hold MUST NOT clear it!
      writeUtf8(holdPath, manualHold);
      const clearForeign = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearForeign.status, 0, 'clear-hold must refuse to clear a foreign/manual hold.txt');
      assert.match(clearForeign.out, /foreign or modified hold left intact/, clearForeign.out);
      assert.equal(readText(holdPath), manualHold, 'foreign/manual hold.txt must remain untouched');

      // Putting back the exact untouched pending hold now allows clear-hold to succeed cleanly.
      writeUtf8(holdPath, exactPendingHold);
      const clearClean = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.equal(clearClean.status, 0, `clear-hold with clean repo and untouched pending hold failed:\n${clearClean.out}`);
      assert(!fs.existsSync(holdPath), 'clear-hold removes exact matching restore-pending hold once repo is verified clean');
      fx.releaseAttempt(attemptDir);
      console.log('PASS case 7: foreign/manual hold.txt and dirty hull_table.gd guards all refused clear-hold and left holds intact');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 8 (Codex Finding 1):
  // (a) Restoring slot A's had_original_gen=no attempt against same-pin slot B MUST fail closed
  //     without deleting slot B's cache sentinel (while B's lease stays locked), and a stale released
  //     attempt MUST NOT restore into a slot now owned by another attempt.
  // (b) Setup failure in bench3374r1.bat BEFORE this attempt arms a hold (both import_cold failure
  //     and pre-existing manual hold refusing overlay save) MUST NOT touch godot/render/hull_table.gd.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-cross-slot-'));
    const fx = setupFixture(tmp);
    try {
      const attemptA = path.join(fx.jp, 'bench_slot_a');
      const attemptB = path.join(fx.jp, 'bench_slot_b');
      const claimA = fx.claimAttempt(attemptA, 'lb3374r1', { OJ_SLOT_AVOID: 'slot_gpu_2' });
      assert.equal(claimA.status, 0, `slot A claim failed:\n${claimA.out}`);
      const claimB = fx.claimAttempt(attemptB, 'lb3374r1', { OJ_SLOT_AVOID: 'slot_gpu_1' });
      assert.equal(claimB.status, 0, `slot B claim failed:\n${claimB.out}`);

      const repoA = path.join(fx.slotDir, 'repo');
      const repoB = path.join(fx.slot2Dir, 'repo');
      const genA = path.join(repoA, 'godot', 'gen');
      const genB = path.join(repoB, 'godot', 'gen');
      if (fs.existsSync(genA)) fs.rmSync(genA, { recursive: true, force: true });
      const sentinelB = path.join(genB, 'slot_b_sentinel.txt');
      writeUtf8(sentinelB, 'SLOT_B_LIVE_CACHE_3532\n');

      const saveA = fx.runOverlay(['save', repoA, attemptA, fx.pin]);
      assert.equal(saveA.status, 0, `slot A save failed:\n${saveA.out}`);
      assert.equal(readText(path.join(attemptA, 'slot_restore', 'had_original_gen.txt')).trim(), `no|${fx.pin}`);

      // Cross-slot probe: restore slot A's had_original_gen=no attempt against same-pin slot B.
      const crossRestore = fx.runOverlay(['restore', repoB, attemptA, fx.pin]);
      assert.notEqual(crossRestore.status, 0, `cross-slot restore MUST fail closed:\n${crossRestore.out}`);
      assert.match(crossRestore.out, /slot repo mismatch/, crossRestore.out);
      assert.equal(readText(sentinelB).trim(), 'SLOT_B_LIVE_CACHE_3532',
        'cross-slot restore MUST NOT delete slot B cache sentinel');
      assert(!isLeaseUnlocked(path.join(fx.slot2Dir, '.slot-lease')), 'slot B lease must still be locked');

      // Cleanly restore, clear-hold, and release slot A, then let claimant C take slot A and prove
      // stale attempt A is refused from restoring into claimant C's slot A.
      const restoreA = fx.runOverlay(['restore', repoA, attemptA, fx.pin]);
      assert.equal(restoreA.status, 0, `slot A own restore failed:\n${restoreA.out}`);
      const clearA = fx.runOverlay(['clear-hold', repoA, attemptA, fx.pin]);
      assert.equal(clearA.status, 0, `slot A clear-hold failed:\n${clearA.out}`);
      fx.releaseAttempt(attemptA);
      waitHolderGoneAndLeaseFree(fx.slotDir, 'case8-slotA');

      const attemptC = path.join(fx.jp, 'bench_slot_c');
      const claimC = fx.claimAttempt(attemptC, 'lb3374r1', { OJ_SLOT_AVOID: 'slot_gpu_2' });
      assert.equal(claimC.status, 0, `claimant C claim failed:\n${claimC.out}`);
      const sentinelC = path.join(genA, 'slot_c_sentinel.txt');
      writeUtf8(sentinelC, 'SLOT_C_OWNED_CACHE_3532\n');
      const staleRestore = fx.runOverlay(['restore', repoA, attemptA, fx.pin]);
      assert.notEqual(staleRestore.status, 0, `stale attempt restore MUST fail closed:\n${staleRestore.out}`);
      assert.match(staleRestore.out, /refused to restore slot_gpu_1: owner\.txt no longer matches/, staleRestore.out);
      assert.equal(readText(sentinelC).trim(), 'SLOT_C_OWNED_CACHE_3532',
        'stale attempt restore MUST NOT delete current owner cache sentinel');

      fx.releaseAttempt(attemptC);
      fx.releaseAttempt(attemptB);
      console.log('PASS case 8a: restore binds exact slot/attempt/token under .slot-reset and blocks cross-slot and stale cache deletion');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }

    // Case 8b: Setup failure in bench3374r1.bat BEFORE arming a hold MUST NOT touch hull_table.gd.
    const tmpPre = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-prehold-'));
    const fxPre = setupFixture(tmpPre);
    try {
      const rImportFail = fxPre.runBench('bench_fail_import', { TEST_FAIL_IMPORT_COLD: '1' });
      assert.notEqual(rImportFail.status, 0, 'bench must exit nonzero when cold import fails');
      const hullPath = path.join(fxPre.slotDir, 'repo', 'godot', 'render', 'hull_table.gd');
      assert.match(readText(hullPath), /# pre_overlay_sentinel_3532/,
        'setup failure before OVERLAY MUST NOT run git checkout on hull_table.gd');

      // Reset hull_table.gd cleanly and wait for slot_gpu_1 release, then test pre-existing manual
      // hold blocking overlay save (after OVERLAY=1, before hold armed).
      runGit(['-C', path.join(fxPre.slotDir, 'repo'), 'checkout', '-q', 'HEAD', '--', 'godot/render/hull_table.gd'], tmpPre);
      waitHolderGoneAndLeaseFree(fxPre.slotDir, 'case8b-after-import-fail');

      const rManualHold = fxPre.runBench('bench_fail_manual_before_save', { TEST_MANUAL_HOLD_BEFORE_SAVE: '1' });
      assert.notEqual(rManualHold.status, 0, 'bench must fail closed when manual hold blocks overlay save');
      assert.match(readText(hullPath), /# pre_hold_sentinel_3532/,
        'overlay save refusal before arming hold MUST NOT run git checkout on hull_table.gd');
      const holdPath = path.join(fxPre.slotDir, 'hold.txt');
      assert.equal(readText(holdPath).trim(), 'Manual Board hold before save',
        'pre-existing manual hold must remain completely untouched');
      assert(!/slot .* let go/.test(rManualHold.checkout), 'slotrelease must be skipped when manual hold exists');
      console.log('PASS case 8b: setup failure before arming hold leaves hull_table.gd and manual hold untouched');
    } finally {
      fxPre.cleanup();
      removeTestDir(tmpPre);
    }
  }

  // Case 9 (Codex Finding 2):
  // (a) Locked pending_hold.txt (open for shared read) during clear-hold MUST exit nonzero while
  //     keeping hold.txt intact on disk, and bench3374r1.bat MUST keep the slot held and block reuse.
  // (b) Missing hold.txt during bench3374r1.bat clear-hold MUST re-arm quarantine without modifying
  //     any foreign hold (also proves ensure-hold keeps foreign holds untouched and re-arms missing ones).
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-locked-receipt-'));
    const fx = setupFixture(tmp);
    try {
      // 9a-i: Direct clear-hold probe with pending_hold.txt open for shared read.
      const attemptDir = path.join(fx.jp, 'bench_locked_direct');
      const claim = fx.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `claim failed:\n${claim.out}`);
      const repoDir = path.join(fx.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      const receiptPath = path.join(attemptDir, 'slot_restore', 'pending_hold.txt');
      writeUtf8(path.join(genDir, 'slot_own_sentinel.txt'), 'ORIGINAL_SLOT_CACHE_3532\n');

      assert.equal(fx.runOverlay(['save', repoDir, attemptDir, fx.pin]).status, 0);
      const origHoldBytes = fs.readFileSync(holdPath);
      writeUtf8(path.join(genDir, 'temp.txt'), 'tmp\n');
      assert.equal(fx.runOverlay(['restore', repoDir, attemptDir, fx.pin]).status, 0);

      const lockDir = path.join(tmp, 'shared_lock_direct');
      fx.startSharedReadLock(receiptPath, lockDir);
      const clearLocked = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      fx.releaseFileLock(lockDir);
      assert.notEqual(clearLocked.status, 0, 'clear-hold MUST exit nonzero when pending_hold.txt cannot be deleted');
      assert(fs.existsSync(holdPath), 'hold.txt MUST stay intact on disk when pending_hold.txt deletion fails');
      assert(fs.readFileSync(holdPath).equals(origHoldBytes), 'hold.txt bytes MUST remain completely intact');
      assert(fs.existsSync(receiptPath), 'pending_hold.txt stays intact when locked');

      // After unlocking, clear-hold succeeds and releases slot for 9a-ii.
      assert.equal(fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]).status, 0);
      fx.releaseAttempt(attemptDir);
      waitHolderGoneAndLeaseFree(fx.slotDir, 'case9a-direct');

      // 9a-ii: Full bench3374r1.bat run with pending_hold.txt open for shared read during :restore_slot.
      const rLocked = fx.runBench('bench_locked_receipt_bat', { TEST_LOCK_PENDING_SHARED: '1' });
      fx.releaseFileLock(rLocked.outDir);
      assert.notEqual(rLocked.status, 0, 'bench3374r1.bat MUST exit nonzero when clear-hold fails on locked receipt');
      assert(fs.existsSync(holdPath), 'hold.txt MUST still exist on disk after bench3374r1.bat exits');
      assert.match(readText(holdPath), /^state: restore-pending\r?$/m, 'restore-pending hold stayed intact');
      assert(!/slot .* let go/.test(rLocked.checkout), 'slotrelease must be skipped when clear-hold fails');

      waitHolderGoneAndLeaseFree(fx.slotDir, 'case9a-bat');
      const c2 = fx.claimAsSecond('out_20261210_010009_1');
      assert.notEqual(c2.status, 0, `second claimant must be refused while hold remains:\n${c2.out}`);
      assert.match(c2.out, /no free gpu slot after 0 minutes \(slot_gpu_1\)/, c2.out);
      console.log('PASS case 9a: shared-read locked pending_hold.txt fails clear-hold while keeping hold.txt intact and blocking reuse');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }

    // 9b: Missing hold.txt during clear-hold re-arms quarantine; ensure-hold never modifies a foreign hold.
    const tmpMissing = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-missing-hold-'));
    const fxMissing = setupFixture(tmpMissing);
    try {
      const rMissing = fxMissing.runBench('bench_missing_hold_before_clear', { TEST_DELETE_HOLD_BEFORE_CLEAR: '1' });
      assert.notEqual(rMissing.status, 0, 'bench must fail closed if hold.txt disappeared before clear-hold');
      const holdPath = path.join(fxMissing.slotDir, 'hold.txt');
      assert(fs.existsSync(holdPath), 'missing hold.txt MUST be re-armed on clear-hold refusal');
      assert.match(readText(holdPath), /^state: restore-failed\r?$/m, 're-armed hold records restore-failed state');
      assert(!/slot .* let go/.test(rMissing.checkout), 'slotrelease must be skipped when hold was missing');

      waitHolderGoneAndLeaseFree(fxMissing.slotDir, 'case9b-missing');
      const c2 = fxMissing.claimAsSecond('out_20261210_010009_2');
      assert.notEqual(c2.status, 0, `second claimant must be refused after missing hold re-arm:\n${c2.out}`);

      // Also verify ensure-hold leaves a foreign hold byte-for-byte untouched.
      const foreignBytes = Buffer.from('\uFEFFForeign manual hold: do not edit\r\n', 'utf8');
      fs.writeFileSync(holdPath, foreignBytes);
      const ensureRes = fxMissing.runOverlay(['ensure-hold', path.join(fxMissing.slotDir, 'repo'), rMissing.outDir, fxMissing.pin, 'clear failed']);
      assert.equal(ensureRes.status, 0, `ensure-hold failed:\n${ensureRes.out}`);
      assert(fs.readFileSync(holdPath).equals(foreignBytes), 'ensure-hold MUST NOT change a single byte of an existing/foreign hold');
      console.log('PASS case 9b: missing hold.txt is re-armed on clear-hold refusal and ensure-hold leaves foreign markers untouched');
    } finally {
      fxMissing.cleanup();
      removeTestDir(tmpMissing);
    }
  }

  // Case 10 (Codex Finding 3): Adding a UTF-8 BOM to hold.txt MUST cause both clear-hold and
  // quarantine to treat hold.txt as modified/foreign (refusing clear deletion and preserving BOM on quarantine).
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-bom-hold-'));
    const fx = setupFixture(tmp);
    try {
      const attemptDir = path.join(fx.jp, 'bench_bom_hold');
      const claim = fx.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `claim failed:\n${claim.out}`);
      const repoDir = path.join(fx.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      writeUtf8(path.join(genDir, 'slot_own_sentinel.txt'), 'ORIGINAL_SLOT_CACHE_3532\n');

      assert.equal(fx.runOverlay(['save', repoDir, attemptDir, fx.pin]).status, 0);
      const origHoldBytes = fs.readFileSync(holdPath);
      assert(!(origHoldBytes[0] === 0xEF && origHoldBytes[1] === 0xBB && origHoldBytes[2] === 0xBF),
        'save writes restore-pending hold.txt without UTF-8 BOM');

      writeUtf8(path.join(genDir, 'temp.txt'), 'tmp\n');
      assert.equal(fx.runOverlay(['restore', repoDir, attemptDir, fx.pin]).status, 0);

      // Prepend UTF-8 BOM (EF BB BF) only, keeping exact same text characters.
      const bomHoldBytes = Buffer.concat([Buffer.from([0xEF, 0xBB, 0xBF]), origHoldBytes]);
      fs.writeFileSync(holdPath, bomHoldBytes);

      const clearBom = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearBom.status, 0, `clear-hold MUST refuse BOM-modified hold.txt:\n${clearBom.out}`);
      assert.match(clearBom.out, /foreign or modified hold left intact/, clearBom.out);
      assert(fs.existsSync(holdPath), 'BOM-modified hold.txt MUST remain on disk');
      assert(fs.readFileSync(holdPath).equals(bomHoldBytes), 'BOM-modified hold.txt bytes MUST remain unchanged');
      assert(fs.existsSync(path.join(attemptDir, 'slot_restore', 'pending_hold.txt')),
        'pending_hold.txt MUST stay intact when clear-hold refuses BOM-modified hold');

      // Quarantine must ALSO treat BOM-modified hold.txt as modified (append, never atomically replace).
      const quarBom = fx.runOverlay(['quarantine', repoDir, attemptDir, fx.pin, 'bom check']);
      assert.equal(quarBom.status, 0, `quarantine on BOM-modified hold failed:\n${quarBom.out}`);
      assert.match(quarBom.out, /existing hold updated/, quarBom.out);
      assert(!/upgraded restore-pending hold/.test(quarBom.out),
        'quarantine MUST NOT replace a BOM-modified hold as an unmodified restore-pending hold');
      const afterQuarBytes = fs.readFileSync(holdPath);
      assert(afterQuarBytes.subarray(0, bomHoldBytes.length).equals(bomHoldBytes),
        'quarantine MUST preserve the original BOM-modified hold bytes at the front of hold.txt');
      assert.match(afterQuarBytes.toString('utf8'), /QUARANTINE: bench3374r1 restore failed: bom check/);

      fx.releaseAttempt(attemptDir);
      console.log('PASS case 10: UTF-8 BOM added to hold.txt is rejected by clear-hold and preserved (not replaced) by quarantine');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 11 (Codex Finding 4): Marking a modified tracked godot/**/*.import (or hull_table.gd)
  // --assume-unchanged or --skip-worktree MUST cause clear-hold to fail closed and keep hold.txt.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-assume-unchanged-'));
    const fx = setupFixture(tmp);
    try {
      const attemptDir = path.join(fx.jp, 'bench_assume_unchanged');
      const claim = fx.claimAttempt(attemptDir, 'lb3374r1');
      assert.equal(claim.status, 0, `claim failed:\n${claim.out}`);
      const repoDir = path.join(fx.slotDir, 'repo');
      const genDir = path.join(repoDir, 'godot', 'gen');
      const holdPath = path.join(fx.slotDir, 'hold.txt');
      const importRel = 'godot/assets/ships/tracked_sample.import';
      const importAbs = path.join(repoDir, 'godot', 'assets', 'ships', 'tracked_sample.import');
      const hullRel = 'godot/render/hull_table.gd';
      const hullAbs = path.join(repoDir, 'godot', 'render', 'hull_table.gd');
      writeUtf8(path.join(genDir, 'slot_own_sentinel.txt'), 'ORIGINAL_SLOT_CACHE_3532\n');

      assert.equal(fx.runOverlay(['save', repoDir, attemptDir, fx.pin]).status, 0);
      const origHoldBytes = fs.readFileSync(holdPath);
      writeUtf8(path.join(genDir, 'temp.txt'), 'tmp\n');
      assert.equal(fx.runOverlay(['restore', repoDir, attemptDir, fx.pin]).status, 0);

      // 11a: Mutate tracked .import and mask it with --assume-unchanged.
      writeUtf8(importAbs, '[remap]\nimporter="scene"\nuid="uid://dirty_assume_unchanged"\n');
      runGit(['-C', repoDir, 'update-index', '--assume-unchanged', importRel], tmp);
      // Confirm git diff --quiet HEAD alone would have missed this!
      const rawDiff = spawnSync('git.exe', ['-C', repoDir, 'diff', '--quiet', 'HEAD', '--', ':(glob)godot/**/*.import'], {
        encoding: 'utf8', windowsHide: true,
      });
      assert.equal(rawDiff.status, 0, 'precondition: git diff --quiet HEAD is fooled by --assume-unchanged');

      const clearAssume = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearAssume.status, 0, `clear-hold MUST fail closed on assume-unchanged .import:\n${clearAssume.out}`);
      assert.match(clearAssume.out, /masked or non-standard git index entry:\s+h\s+godot\/assets\/ships\/tracked_sample\.import/, clearAssume.out);
      assert(fs.existsSync(holdPath) && fs.readFileSync(holdPath).equals(origHoldBytes),
        'hold.txt MUST stay intact when tracked .import is masked assume-unchanged');

      // 11b: Switch mask to --skip-worktree on the dirty .import -> MUST also fail closed.
      runGit(['-C', repoDir, 'update-index', '--no-assume-unchanged', importRel], tmp);
      runGit(['-C', repoDir, 'update-index', '--skip-worktree', importRel], tmp);
      const clearSkip = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearSkip.status, 0, `clear-hold MUST fail closed on skip-worktree .import:\n${clearSkip.out}`);
      assert.match(clearSkip.out, /masked or non-standard git index entry:\s+S\s+godot\/assets\/ships\/tracked_sample\.import/, clearSkip.out);
      assert(fs.existsSync(holdPath) && fs.readFileSync(holdPath).equals(origHoldBytes),
        'hold.txt MUST stay intact when tracked .import is masked skip-worktree');

      // Unmask and restore .import cleanly; now test --assume-unchanged on dirty hull_table.gd.
      runGit(['-C', repoDir, 'update-index', '--no-skip-worktree', importRel], tmp);
      runGit(['-C', repoDir, 'checkout', '-q', 'HEAD', '--', importRel], tmp);

      writeUtf8(hullAbs, fx.origHullTable + '# assume_unchanged_dirty_hull\n');
      runGit(['-C', repoDir, 'update-index', '--assume-unchanged', hullRel], tmp);
      const clearHullAssume = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.notEqual(clearHullAssume.status, 0, `clear-hold MUST fail closed on assume-unchanged hull_table.gd:\n${clearHullAssume.out}`);
      assert.match(clearHullAssume.out, /masked or non-standard git index entry:\s+h\s+godot\/render\/hull_table\.gd/, clearHullAssume.out);
      assert(fs.existsSync(holdPath) && fs.readFileSync(holdPath).equals(origHoldBytes),
        'hold.txt MUST stay intact when hull_table.gd is masked assume-unchanged');

      // Cleanly unmask and restore hull_table.gd -> clear-hold succeeds.
      runGit(['-C', repoDir, 'update-index', '--no-assume-unchanged', hullRel], tmp);
      runGit(['-C', repoDir, 'checkout', '-q', 'HEAD', '--', hullRel], tmp);
      const clearClean = fx.runOverlay(['clear-hold', repoDir, attemptDir, fx.pin]);
      assert.equal(clearClean.status, 0, `clear-hold after unmasking and restoring failed:\n${clearClean.out}`);
      assert(!fs.existsSync(holdPath), 'hold.txt cleared cleanly once tracked files are unmasked and clean');

      fx.releaseAttempt(attemptDir);
      console.log('PASS case 11: assume-unchanged and skip-worktree masked .import and hull_table.gd fail clear-hold closed and keep hold.txt');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }
}

runWindowsFixtures();
console.log('PASS: bench3374_restore_3532_tests passed static contract and all 11 Windows PS 5.1 warm-slot restore/quarantine fixtures');
