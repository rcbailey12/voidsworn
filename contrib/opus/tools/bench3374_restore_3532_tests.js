'use strict';
// Issue 3532 (follow-up from PR #3378): bench3374r1.bat must fail closed and durably quarantine
// its exact owned warm GPU slot on any hull_table.gd or overlay3374.ps1 restore failure, and
// overlay3374.ps1 must restore the saved ship cache before sidecar restoration (failing closed
// on any error). Static contract checks run everywhere; on Windows, isolated TEMP fixtures
// (PC_RUNNER_TEST=1, PC_GPU_MODE=none, zero live PC slot touches) run the real bench3374r1.bat,
// overlay3374.ps1, opus_job_head.ps1, and git.exe under Windows PowerShell 5.1 and cmd.exe,
// inject real Windows FileShare.None sharing locks during restore, let the owner process exit so
// slothold drops .slot-lease, and prove a second claimant cannot inherit the quarantined slot
// while a clean restore releases it for reuse.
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
  assert.deepEqual(lintPowerShellStatic(rawPs1, 'overlay3374.ps1', 1), [], 'overlay3374.ps1 must pass PS 5.1 static lint');

  const bat = rawBat.replace(/\r\n/g, '\n');
  assert(/^rem PC_GPU_QUEUE=staged$/m.test(bat), 'bench3374r1.bat declares staged GPU queueing');
  const restoreIdx = bat.indexOf('\n:restore_slot\n');
  assert(restoreIdx > 0, 'bench3374r1.bat defines :restore_slot');
  const restoreSec = bat.slice(restoreIdx);
  assert(restoreSec.includes('git -C "%C%" checkout -q HEAD -- godot/render/hull_table.gd'), 'checks hull_table.gd restore');
  assert(restoreSec.includes('hull_table.gd restore failed'), 'tracks hull_table.gd restore failure');
  assert(restoreSec.includes('if not "%RESTORE_RC%"=="0" goto restore_quarantine'), 'skips slotrelease when RESTORE_RC is nonzero');
  assert(restoreSec.indexOf('goto restore_quarantine') < restoreSec.indexOf('slotrelease "%OUT%"'),
    'nonzero RESTORE_RC branches to quarantine before slotrelease');
  assert(restoreSec.includes('overlay3374.ps1" quarantine "%C%" "%OUT%" "%PIN%" "%RESTORE_WHY%"'),
    'writes durable quarantine on exact owned slot');
  assert(/:failed\ncall :restore_slot\nif errorlevel 1 call "%JW%" fail /.test(bat),
    ':failed logs restore quarantine failures');

  const ps1 = rawPs1.replace(/\r\n/g, '\n');
  assert(ps1.includes("ValidateSet('save','restore','quarantine')"), 'overlay3374.ps1 exposes quarantine action');
  assert(ps1.indexOf('[IO.Directory]::Move($oldGen, $gen)') < ps1.indexOf("':(glob)godot/**/*.import'"),
    'overlay3374.ps1 restores saved ship cache before import sidecar restoration');
  assert(ps1.includes('gen_restored.txt'), 'overlay3374.ps1 guards saved ship cache against repeat restore deletion');
  assert(ps1.includes("Join-Path $slotDir.FullName 'hold.txt'"), 'overlay3374.ps1 writes hold.txt on owned slot');
  assert(ps1.includes("Join-Path $slotDir.FullName '.slot-reset'"), 'overlay3374.ps1 locks .slot-reset before writing hold.txt');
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
  writeCrlf(lockHelperPs1, `param([string]$Target, [string]$PidFile, [string]$StopFile)
$ErrorActionPreference = 'Stop'
$fs = [IO.File]::Open($Target, 'Open', 'ReadWrite', 'None')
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
  writeCrlf(startLockPs1, `param([string]$Helper, [string]$Target, [string]$PidFile, [string]$StopFile)
$ErrorActionPreference = 'Stop'
$argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $Helper + '"'), ('"' + $Target + '"'), ('"' + $PidFile + '"'), ('"' + $StopFile + '"'))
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
if defined TEST_LOCK_REL (
  powershell -NoProfile -ExecutionPolicy Bypass -File "${startLockPs1}" "${lockHelperPs1}" "%C%\\%TEST_LOCK_REL%" "%OUT%\\locker.pid" "%OUT%\\unlock.txt"
  if errorlevel 1 exit /b 1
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
  const sleepers = [];
  const lockOuts = [];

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
      TEST_FAIL_CAPTURE: '',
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

  function claimAsSecond(attemptName) {
    const attemptDir = path.join(vt, 'claimant2', attemptName);
    fs.mkdirSync(attemptDir, { recursive: true });
    const ownerPid = startSleeper();
    const res = runHead(['slot', attemptDir, 'claimant2', pin], { PC_TEST_SLOT_OWNER_PID: String(ownerPid) });
    return { ...res, attemptDir, ownerPid };
  }

  function releaseAttempt(attemptDir) {
    if (fs.existsSync(path.join(attemptDir, 'slot.txt'))) {
      runHead(['slotrelease', attemptDir]);
    }
  }

  function cleanup() {
    for (const outDir of lockOuts) {
      try { releaseFileLock(outDir); } catch { /* ignore */ }
    }
    for (const pid of sleepers) {
      if (testPidExists(pid)) killTestPid(pid, 'SIGKILL');
    }
    const holderPid = parseHolderPid(slotDir);
    if (holderPid && testPidExists(holderPid)) {
      killTestPid(holderPid, 'SIGKILL');
      waitFor(() => !testPidExists(holderPid), 5000);
    }
  }

  return {
    vt, jp, pin, slotDir, origHullTable, origManifest, origImport,
    runBench, runHead, runOverlay, claimAsSecond, releaseAttempt, releaseFileLock, cleanup,
  };
}

function runWindowsFixtures() {
  // Case 1: Normal restore succeeds -> slot released cleanly, all files restored, second claimant reuses slot_gpu_1.
  {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'bench3374-ok-'));
    const fx = setupFixture(tmp);
    try {
      const r = fx.runBench('bench_ok');
      assert.equal(r.status, 0, `expected exit 0:\ncheckout:\n${r.checkout}\nstdout:\n${r.stdout}\nstderr:\n${r.stderr}`);
      assert.equal(r.done, 'PASS', `expected PASS done.txt, got: ${r.done}`);
      assert(!fs.existsSync(path.join(fx.slotDir, 'hold.txt')), 'clean restore must not leave hold.txt');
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

        // Negative guard: the earlier bench attempt cannot quarantine slot_gpu_1 now that claimant 2 owns it.
        const stale = fx.runOverlay(['quarantine', path.join(fx.slotDir, 'repo'), r.outDir, fx.pin, 'stale attempt']);
        assert.notEqual(stale.status, 0, 'stale attempt must be refused from quarantining another owner slot');
        assert.match(stale.out, /refused to quarantine slot_gpu_1: owner\.txt no longer matches/, stale.out);
        assert(!fs.existsSync(path.join(fx.slotDir, 'hold.txt')), 'stale attempt must not create hold.txt');
      } finally {
        fx.releaseAttempt(c2.attemptDir);
      }
      console.log('PASS case 1: clean restore releases slot_gpu_1, restores all files, and second claimant reuses it (stale quarantine refused)');
    } finally {
      fx.cleanup();
      removeTestDir(tmp);
    }
  }

  // Case 2: Real Windows sharing lock on tracked .import sidecar -> saved ship cache IS restored,
  // hold.txt written, slotrelease skipped, owner exits and drops .slot-lease, second claimant REFUSED.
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
  // bench3374r1.bat still quarantines slot_gpu_1, skips slotrelease, exits nonzero, and refuses second claimant.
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
}

runWindowsFixtures();
console.log('PASS: bench3374_restore_3532_tests passed static contract and all 4 Windows PS 5.1 warm-slot restore/quarantine fixtures');
