'use strict';
// Issue 3515: isolated TEMP fixture tests for tools/pc/repack_relay_mirror.ps1.
// Runs ONLY on tiny synthetic bare repos in TEMP with PC_RUNNER_TEST=1; never touches live voidsworn_test.
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { removeTestDir, killTestChild } = require('./test_teardown');

const isWin = process.platform === 'win32';
const shell = isWin ? 'powershell.exe' : 'pwsh';
if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { windowsHide: true }).status !== 0) {
  if (process.env.CI) {
    console.error(`FAIL: ${shell} is required in CI`);
    process.exit(1);
  }
  console.log(`SKIP repack_relay_mirror_tests: ${shell} is unavailable`);
  process.exit(0);
}

const gitCheck = spawnSync(isWin ? 'where.exe' : 'which', [isWin ? 'git.exe' : 'git'], { encoding: 'utf8', windowsHide: true });
assert.equal(gitCheck.status, 0, 'git executable must be available on PATH');
const realGit = gitCheck.stdout.trim().split(/\r?\n/)[0].trim();

const repoRoot = path.resolve(__dirname, '../../..');
const scriptPath = path.join(repoRoot, 'tools', 'pc', 'repack_relay_mirror.ps1');
assert.ok(fs.existsSync(scriptPath), `missing script: ${scriptPath}`);

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'repack3515-'));
const baseEnv = {
  ...process.env,
  PC_RUNNER_TEST: '1',
  PC_TEST_REPACK_FREE_RAM_GB: '16',
  PC_TEST_REPACK_FREE_DISK_GB: '120',
  PC_TEST_REPACK_SLEEP_MS: '50',
  PC_TEST_REPACK_WATCHDOG_MS: '80',
  GIT_TERMINAL_PROMPT: '0',
  GIT_AUTHOR_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture',
  GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
};

function runGit(args, input) {
  const r = spawnSync(realGit, args, {
    env: baseEnv,
    cwd: fixture,
    input,
    encoding: 'utf8',
    timeout: 30000,
    windowsHide: true,
  });
  assert.equal(r.status, 0, `git ${args.join(' ')} failed: ${r.stderr || r.stdout || r.error}`);
  return r.stdout;
}

function runScript(args, extraEnv = {}) {
  const env = { ...baseEnv, ...extraEnv };
  for (const [k, v] of Object.entries(env)) {
    if (v === undefined) delete env[k];
  }
  return spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, ...args], {
    env,
    cwd: fixture,
    encoding: 'utf8',
    timeout: 60000,
    windowsHide: true,
  });
}

function countObjects(mirror) {
  const out = runGit(['-C', mirror, 'count-objects', '-v']);
  const map = {};
  for (const line of out.split(/\r?\n/)) {
    const m = /^([a-z-]+):\s*([0-9]+)\s*$/.exec(line);
    if (m) map[m[1]] = Number(m[2]);
  }
  return map;
}

function makeFixture(name, { commits = 3, blobBytes = 128, addUnreachable = false } = {}) {
  const root = path.join(fixture, name);
  const mirror = path.join(root, 'relay2-mirror.git');
  const queueRunning = path.join(root, 'queue', 'running');
  const boardDir = path.join(root, 'board');
  const logPath = path.join(boardDir, 'repack_relay_mirror.log');
  fs.mkdirSync(queueRunning, { recursive: true });
  fs.mkdirSync(boardDir, { recursive: true });
  runGit(['init', '-q', '--bare', mirror]);

  let parent = null;
  const blobs = [];
  for (let i = 0; i < commits; i++) {
    // Deterministic incompressible bytes so loose size is predictable and tiny (a few KB).
    const payload = crypto.createHash('sha256').update(`${name}-seed-${i}`).digest();
    const chunks = [];
    let total = 0;
    let counter = 0;
    while (total < blobBytes) {
      const h = crypto.createHash('sha256').update(payload).update(String(counter++)).digest();
      chunks.push(h);
      total += h.length;
    }
    const buf = Buffer.concat(chunks).subarray(0, blobBytes);
    const r = spawnSync(realGit, ['-C', mirror, 'hash-object', '-w', '--stdin'], {
      env: baseEnv,
      input: buf,
      timeout: 15000,
      windowsHide: true,
    });
    assert.equal(r.status, 0, `hash-object failed: ${r.stderr}`);
    const blobSha = r.stdout.toString('utf8').trim();
    blobs.push({ sha: blobSha, buf });
    const treeSha = runGit(['-C', mirror, 'mktree'], `100644 blob ${blobSha}\tfile_${i}.bin\n`).trim();
    const commitArgs = ['-C', mirror, 'commit-tree', treeSha, '-m', `commit ${i}`];
    if (parent) commitArgs.push('-p', parent);
    parent = runGit(commitArgs).trim();
  }
  if (parent) {
    runGit(['-C', mirror, 'update-ref', 'refs/heads/pc-out-fixture', parent]);
  }
  let unreachableSha = null;
  if (addUnreachable) {
    unreachableSha = runGit(['-C', mirror, 'hash-object', '-w', '--stdin'], `unreachable-${name}\n`).trim();
  }
  return { root, mirror, queueRunning, logPath, head: parent, blobs, unreachableSha };
}

function addMoreLooseCommits(mirror, branch, count = 2, prefix = 'extra') {
  let parent = runGit(['-C', mirror, 'rev-parse', `refs/heads/${branch}`]).trim();
  for (let i = 0; i < count; i++) {
    const blobSha = runGit(['-C', mirror, 'hash-object', '-w', '--stdin'], `${prefix}-payload-${i}-${Date.now()}\n`).trim();
    const treeSha = runGit(['-C', mirror, 'mktree'], `100644 blob ${blobSha}\t${prefix}_${i}.txt\n`).trim();
    parent = runGit(['-C', mirror, 'commit-tree', treeSha, '-p', parent, '-m', `${prefix} ${i}`]).trim();
  }
  runGit(['-C', mirror, 'update-ref', `refs/heads/${branch}`, parent]);
  return parent;
}

function makeFakeGitWrapper(name, jsBody) {
  const dir = path.join(fixture, `wrap-${name}`);
  fs.mkdirSync(dir, { recursive: true });
  const jsFile = path.join(dir, 'fake_git.js');
  fs.writeFileSync(jsFile, jsBody, 'utf8');
  if (isWin) {
    const cmdFile = path.join(dir, 'fake_git.cmd');
    const content = `@echo off\r\n"${process.execPath}" "${jsFile}" %*\r\n`;
    fs.writeFileSync(cmdFile, content, 'utf8');
    return cmdFile;
  }
  const shFile = path.join(dir, 'fake_git.sh');
  fs.writeFileSync(shFile, `#!/bin/sh\nexec "${process.execPath}" "${jsFile}" "$@"\n`, { mode: 0o755 });
  return shFile;
}

function getGuaranteedDeadPid() {
  const r = spawnSync(process.execPath, ['-e', 'process.exit(0)'], { windowsHide: true });
  assert.equal(r.status, 0);
  assert.ok(r.pid > 0);
  return r.pid;
}

function testBelowThresholdSkip() {
  const fx = makeFixture('below-threshold', { commits: 2, blobBytes: 128 });
  const before = countObjects(fx.mirror);
  assert.ok(before.count >= 6 && before.packs === 0, `expected loose objects, got ${JSON.stringify(before)}`);

  const r = runScript(['-PcRoot', fx.root, '-Once']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /SKIP: below threshold/);
  const after = countObjects(fx.mirror);
  assert.equal(after.count, before.count);
  assert.equal(after.packs, 0);
  assert.ok(fs.existsSync(fx.logPath), 'log file should be written');
  console.log('PASS below-threshold skip leaves loose objects untouched');
}

function testDryRunDoesNotMutate() {
  const fx = makeFixture('dry-run', { commits: 3, blobBytes: 128 });
  const deadPid = getGuaranteedDeadPid();
  const gcPidPath = path.join(fx.mirror, 'gc.pid');
  fs.writeFileSync(gcPidPath, `${deadPid} ${os.hostname()}\n`, 'utf8');

  const r = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once', '-DryRun']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /DRY-RUN: would remove stale gc\.pid/);
  assert.match(r.stdout, /DRY-RUN: would run incremental \(-d\) repack/);
  assert.ok(fs.existsSync(gcPidPath), 'DryRun must not remove gc.pid');
  const after = countObjects(fx.mirror);
  assert.equal(after.packs, 0, 'DryRun must not create packs');
  console.log('PASS DryRun previews stale gc.pid and repack without mutating mirror');
}

function testAboveThresholdCountAndIncrementalAndFull() {
  const fx = makeFixture('repack-count', { commits: 3, blobBytes: 256, addUnreachable: true });
  const before = countObjects(fx.mirror);
  assert.ok(before.count >= 10 && before.packs === 0);

  // First incremental repack (count trigger).
  const r1 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-Once']);
  assert.equal(r1.status, 0, r1.stdout + r1.stderr);
  assert.match(r1.stdout, /REPACK DONE:/);
  assert.match(r1.stdout, /fsck=0/);
  const after1 = countObjects(fx.mirror);
  assert.equal(after1.packs, 1, 'first repack should produce 1 pack');
  assert.equal(after1.count, 1, 'only the 1 unreachable loose blob should remain loose');
  assert.equal(
    runGit(['-C', fx.mirror, 'cat-file', '-t', fx.unreachableSha]).trim(),
    'blob',
    'unreachable loose object must never be pruned'
  );
  // Verify blob contents and fsck.
  const firstPack = fs.readdirSync(path.join(fx.mirror, 'objects', 'pack')).find(f => f.endsWith('.pack'));
  assert.ok(firstPack);

  // Add 2 more loose commits and run incremental repack again: existing pack stays intact, second pack added.
  addMoreLooseCommits(fx.mirror, 'pc-out-fixture', 2, 'batch2');
  const r2 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-Once']);
  assert.equal(r2.status, 0, r2.stdout + r2.stderr);
  assert.match(r2.stdout, /REPACK DONE:/);
  const after2 = countObjects(fx.mirror);
  assert.equal(after2.packs, 2, 'incremental repack (-d) should keep existing pack and add a new small pack');
  assert.ok(fs.existsSync(path.join(fx.mirror, 'objects', 'pack', firstPack)), 'first pack should remain untouched');

  // Optional -FullRepack consolidates both packs into 1.
  addMoreLooseCommits(fx.mirror, 'pc-out-fixture', 2, 'batch3');
  const r3 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-FullRepack', '-Once']);
  assert.equal(r3.status, 0, r3.stdout + r3.stderr);
  assert.match(r3.stdout, /start full \(-a -d\) repack/);
  assert.match(r3.stdout, /REPACK DONE:/);
  const after3 = countObjects(fx.mirror);
  assert.equal(after3.packs, 1, '-FullRepack should consolidate into 1 pack');
  runGit(['-C', fx.mirror, 'fsck', '--connectivity-only', '--no-progress']);
  console.log('PASS above-threshold count trigger, incremental repack, unreachable preservation, and -FullRepack');
}

function testAboveThresholdSizeTrigger() {
  // 1 commit = 3 loose objects (< 5000 count), with an ~18 KiB incompressible blob (> 0.01 MiB = 10.24 KiB).
  const fx = makeFixture('repack-size', { commits: 1, blobBytes: 18 * 1024 });
  const before = countObjects(fx.mirror);
  assert.ok(before.count < 5000, `count ${before.count} should stay below count threshold`);
  assert.ok(before.size >= 16, `expected >= 16 KiB loose size, got ${before.size}`);

  const r = runScript(['-PcRoot', fx.root, '-ThresholdMb', '0.01', '-ThresholdCount', '5000', '-Once']);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /repack needed \(size /);
  assert.match(r.stdout, /REPACK DONE:/);
  const after = countObjects(fx.mirror);
  assert.equal(after.count, 0);
  assert.equal(after.packs, 1);
  console.log('PASS above-threshold size trigger packs loose objects and passes fsck');
}

function testQueueRunningHold() {
  const fx = makeFixture('queue-busy', { commits: 3, blobBytes: 128 });
  const busyFile = path.join(fx.queueRunning, 'q_gpu_active.bat');
  fs.writeFileSync(busyFile, 'rem busy\n', 'utf8');

  const rBusy = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rBusy.status, 0, rBusy.stdout + rBusy.stderr);
  assert.match(rBusy.stdout, /HOLD: queue\\running busy \(1 item\(s\)\)/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  // Missing queue\running must also fail closed.
  const missingQueue = path.join(fx.root, 'queue', 'does_not_exist');
  const rMissing = runScript(['-PcRoot', fx.root, '-QueueRunningPath', missingQueue, '-ThresholdCount', '3', '-Once']);
  assert.equal(rMissing.status, 0, rMissing.stdout + rMissing.stderr);
  assert.match(rMissing.stdout, /HOLD: queue\\running missing/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  // Clearing queue\running allows repack to proceed.
  fs.unlinkSync(busyFile);
  const rClear = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rClear.status, 0, rClear.stdout + rClear.stderr);
  assert.match(rClear.stdout, /REPACK DONE:/);
  assert.equal(countObjects(fx.mirror).packs, 1);
  console.log('PASS queue\\running busy and missing fail-closed holds');
}

function testLowRamAndLowDiskHold() {
  const fx = makeFixture('low-res', { commits: 3, blobBytes: 128 });

  // Low RAM (< 10 GB)
  const rRam = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_FREE_RAM_GB: '9.5',
    PC_TEST_REPACK_FREE_DISK_GB: '120',
  });
  assert.equal(rRam.status, 0, rRam.stdout + rRam.stderr);
  assert.match(rRam.stdout, /HOLD: free RAM 9\.50 GB < 10\.00 GB/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  // Unreadable RAM -> fail closed
  const rBadRam = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_FREE_RAM_GB: 'nan',
    PC_TEST_REPACK_FREE_DISK_GB: '120',
  });
  assert.equal(rBadRam.status, 0, rBadRam.stdout + rBadRam.stderr);
  assert.match(rBadRam.stdout, /HOLD: free RAM unreadable/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  // Low disk below 60 GB floor
  const rDiskFloor = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_FREE_RAM_GB: '16',
    PC_TEST_REPACK_FREE_DISK_GB: '59.5',
  });
  assert.equal(rDiskFloor.status, 0, rDiskFloor.stdout + rDiskFloor.stderr);
  assert.match(rDiskFloor.stdout, /HOLD: free disk 59\.50 GB < 60\.00 GB/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  // Dynamic formula: max(MinDiskFloorGb, 2 * loose_gb + DiskSafetyMarginGb)
  const rDiskFormula = runScript([
    '-PcRoot', fx.root, '-ThresholdCount', '3', '-MinDiskFloorGb', '10', '-DiskSafetyMarginGb', '42', '-Once',
  ], {
    PC_TEST_REPACK_FREE_RAM_GB: '16',
    PC_TEST_REPACK_FREE_DISK_GB: '41.5',
  });
  assert.equal(rDiskFormula.status, 0, rDiskFormula.stdout + rDiskFormula.stderr);
  assert.match(rDiskFormula.stdout, /HOLD: free disk 41\.50 GB < 42\.00 GB/);
  assert.equal(countObjects(fx.mirror).packs, 0);

  console.log('PASS low-RAM, unreadable-RAM, and low-disk holds');
}

function testWatchdogTripsAndCleansNewTempPackOnly() {
  const fx = makeFixture('watchdog-trip', { commits: 3, blobBytes: 128 });
  const packDir = path.join(fx.mirror, 'objects', 'pack');
  fs.mkdirSync(packDir, { recursive: true });
  const preexistingTemp = path.join(packDir, 'tmp_pack_preexisting');
  fs.writeFileSync(preexistingTemp, 'keep me\n', 'utf8');
  const pruneMarker = path.join(fx.root, 'prune_called.txt');

  const wrapper = makeFakeGitWrapper('watchdog', `
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
const cIdx = args.indexOf('-C');
const mirror = cIdx >= 0 ? args[cIdx + 1] : '';
if (args.includes('repack')) {
  const tmpFile = path.join(mirror, 'objects', 'pack', 'tmp_pack_watchdog_new');
  fs.writeFileSync(tmpFile, 'partial temp pack\\n', 'utf8');
  setTimeout(() => process.exit(0), 15000);
} else if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(pruneMarker)}, 'called', 'utf8');
  process.exit(0);
} else {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
`);

  // Admission reads 12 GB (>= 10), first watchdog tick reads 7.5 GB (< 8) -> stops cleanly.
  const r = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: wrapper,
    PC_TEST_REPACK_FREE_RAM_GB: '12,7.5',
    PC_TEST_REPACK_FREE_DISK_GB: '120,120',
    PC_TEST_REPACK_WATCHDOG_MS: '150',
  });
  assert.equal(r.status, 2, `expected exit 2 on watchdog trip, got ${r.status}:\n${r.stdout}\n${r.stderr}`);
  assert.match(r.stdout, /STOPPED by watchdog/);
  assert.ok(!fs.existsSync(path.join(packDir, 'tmp_pack_watchdog_new')), 'new temp pack must be cleaned');
  assert.ok(fs.existsSync(preexistingTemp), 'preexisting temp pack must stay untouched');
  assert.ok(!fs.existsSync(pruneMarker), 'prune-packed must not run after watchdog stop');
  console.log('PASS RAM watchdog stops owned repack, cleans only new temp pack, skips prune-packed');
}

async function testGcPidHandling() {
  // 1. Dead PID -> stale gc.pid removed and repack passes.
  const fxDead = makeFixture('gcpid-dead', { commits: 3, blobBytes: 128 });
  const deadPid = getGuaranteedDeadPid();
  const deadGcPid = path.join(fxDead.mirror, 'gc.pid');
  fs.writeFileSync(deadGcPid, `${deadPid} ${os.hostname()}\n`, 'utf8');

  const rDead = runScript(['-PcRoot', fxDead.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rDead.status, 0, rDead.stdout + rDead.stderr);
  assert.match(rDead.stdout, /removed stale gc\.pid/);
  assert.match(rDead.stdout, /REPACK DONE:/);
  assert.ok(!fs.existsSync(deadGcPid), 'dead gc.pid should be removed');
  assert.equal(countObjects(fxDead.mirror).packs, 1);

  // 2. Live non-git PID (current Node test runner PID) -> stale non-git gc.pid removed and repack passes.
  const fxNonGit = makeFixture('gcpid-nongit', { commits: 3, blobBytes: 128 });
  const nonGitGcPid = path.join(fxNonGit.mirror, 'gc.pid');
  fs.writeFileSync(nonGitGcPid, `${process.pid} ${os.hostname()}\n`, 'utf8');

  const rNonGit = runScript(['-PcRoot', fxNonGit.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rNonGit.status, 0, rNonGit.stdout + rNonGit.stderr);
  assert.match(rNonGit.stdout, /removed stale gc\.pid.*non-git/);
  assert.match(rNonGit.stdout, /REPACK DONE:/);
  assert.ok(!fs.existsSync(nonGitGcPid), 'live non-git gc.pid should be removed');

  // 3. Live git PID (real git hash-object --stdin waiting on stdin) -> HOLD and keep gc.pid!
  const fxLiveGit = makeFixture('gcpid-livegit', { commits: 3, blobBytes: 128 });
  const liveGitChild = spawn(realGit, ['-C', fxLiveGit.mirror, 'hash-object', '--stdin'], {
    env: baseEnv,
    cwd: os.tmpdir(),
    stdio: ['pipe', 'ignore', 'ignore'],
    windowsHide: true,
  });
  try {
    assert.ok(liveGitChild.pid > 0, 'spawned live git child must have a pid');
    const liveGcPid = path.join(fxLiveGit.mirror, 'gc.pid');
    fs.writeFileSync(liveGcPid, `${liveGitChild.pid} ${os.hostname()}\n`, 'utf8');

    const rLive = runScript(['-PcRoot', fxLiveGit.root, '-ThresholdCount', '3', '-Once']);
    assert.equal(rLive.status, 0, rLive.stdout + rLive.stderr);
    assert.match(rLive.stdout, /HOLD: active gc\.pid/);
    assert.ok(fs.existsSync(liveGcPid), 'live git gc.pid must NOT be removed');
    assert.equal(countObjects(fxLiveGit.mirror).packs, 0);
  } finally {
    try { liveGitChild.stdin.end(); } catch {}
    await killTestChild(liveGitChild, 'SIGKILL', { label: 'live git gc.pid fixture' });
  }

  // 4. Malformed gc.pid and foreign-host gc.pid -> fail closed, keep gc.pid.
  const fxBad = makeFixture('gcpid-malformed', { commits: 3, blobBytes: 128 });
  const badGcPid = path.join(fxBad.mirror, 'gc.pid');
  fs.writeFileSync(badGcPid, 'corrupt-pid-text\n', 'utf8');
  const rBad = runScript(['-PcRoot', fxBad.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rBad.status, 1, 'malformed gc.pid must fail closed with exit 1');
  assert.match(rBad.stdout, /FAIL: gc\.pid has unexpected format/);
  assert.ok(fs.existsSync(badGcPid), 'malformed gc.pid must NOT be deleted');

  fs.writeFileSync(badGcPid, `${deadPid} foreign-host.invalid\n`, 'utf8');
  const rForeign = runScript(['-PcRoot', fxBad.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rForeign.status, 1, 'foreign-host gc.pid must fail closed with exit 1');
  assert.match(rForeign.stdout, /FAIL: gc\.pid names another host/);
  assert.ok(fs.existsSync(badGcPid), 'foreign-host gc.pid must NOT be deleted');

  console.log('PASS gc.pid handling (dead, live non-git, live git hold, malformed/foreign fail-closed)');
}

async function testMirrorLockContention() {
  const fx = makeFixture('mirror-lock', { commits: 3, blobBytes: 128 });
  const lockPath = `${fx.mirror}.lock`;
  const readyFile = path.join(fx.root, 'lock_ready.txt');
  const releaseFile = path.join(fx.root, 'lock_release.txt');

  const holderScript = [
    `$s = [IO.File]::Open(${JSON.stringify(lockPath)}, 'OpenOrCreate', 'ReadWrite', 'None')`,
    `try {`,
    `  [IO.File]::WriteAllText(${JSON.stringify(readyFile)}, 'locked')`,
    `  $deadline = [DateTime]::UtcNow.AddSeconds(30)`,
    `  while (-not (Test-Path -LiteralPath ${JSON.stringify(releaseFile)}) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }`,
    `} finally { $s.Dispose() }`,
  ].join('\n');

  const holder = spawn(shell, ['-NoProfile', '-Command', holderScript], {
    env: baseEnv,
    cwd: os.tmpdir(),
    stdio: 'ignore',
    windowsHide: true,
  });
  try {
    const deadline = Date.now() + 15000;
    while (!fs.existsSync(readyFile) && Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    assert.ok(fs.existsSync(readyFile), 'lock holder failed to acquire lock in time');

    const rBusy = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once']);
    assert.equal(rBusy.status, 0, rBusy.stdout + rBusy.stderr);
    assert.match(rBusy.stdout, /HOLD: mirror writer lock busy/);
    assert.equal(countObjects(fx.mirror).packs, 0);
  } finally {
    fs.writeFileSync(releaseFile, 'go', 'utf8');
    await killTestChild(holder, 'SIGTERM', { label: 'mirror lock holder fixture' });
  }

  // Confirm repack succeeds once the lock is released.
  let ok = false;
  for (let i = 0; i < 20; i++) {
    const r = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once']);
    if (r.status === 0 && /REPACK DONE:/.test(r.stdout)) { ok = true; break; }
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.ok(ok, 'repack should succeed after mirror writer lock is released');
  console.log('PASS mirror writer lock contention holds cleanly and succeeds after release');
}

function testRepackAndFsckFailureGates() {
  // 1. Repack failure must NOT call prune-packed or fsck, and must clean new temp packs.
  const fxFailRepack = makeFixture('fail-repack', { commits: 3, blobBytes: 128 });
  const pruneCalled = path.join(fxFailRepack.root, 'prune_called.txt');
  const fsckCalled = path.join(fxFailRepack.root, 'fsck_called.txt');
  const failRepackGit = makeFakeGitWrapper('failrepack', `
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
const cIdx = args.indexOf('-C');
const mirror = cIdx >= 0 ? args[cIdx + 1] : '';
if (args.includes('repack')) {
  fs.mkdirSync(path.join(mirror, 'objects', 'pack'), { recursive: true });
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', 'tmp_pack_failed'), 'broken\\n', 'utf8');
  process.stderr.write('simulated repack failure\\n');
  process.exit(1);
}
if (args.includes('prune-packed')) { fs.writeFileSync(${JSON.stringify(pruneCalled)}, '1'); process.exit(0); }
if (args.includes('fsck')) { fs.writeFileSync(${JSON.stringify(fsckCalled)}, '1'); process.exit(0); }
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const r1 = runScript(['-PcRoot', fxFailRepack.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: failRepackGit,
  });
  assert.equal(r1.status, 1, 'failed repack must exit 1');
  assert.match(r1.stdout, /FAIL: git repack -d exited 1/);
  assert.ok(!fs.existsSync(path.join(fxFailRepack.mirror, 'objects', 'pack', 'tmp_pack_failed')), 'failed temp pack must be cleaned');
  assert.ok(!fs.existsSync(pruneCalled), 'prune-packed must not run when repack fails');
  assert.ok(!fs.existsSync(fsckCalled), 'fsck must not run when repack fails');

  // 2. Fsck failure must fail the script (exit 1).
  const fxFailFsck = makeFixture('fail-fsck', { commits: 3, blobBytes: 128 });
  const failFsckGit = makeFakeGitWrapper('failfsck', `
'use strict';
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
if (args.includes('fsck')) {
  process.stderr.write('simulated fsck error\\n');
  process.exit(1);
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const r2 = runScript(['-PcRoot', fxFailFsck.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: failFsckGit,
  });
  assert.equal(r2.status, 1, 'failed fsck must exit 1');
  assert.match(r2.stdout, /FAIL: git fsck --connectivity-only exited 1/);
  console.log('PASS repack failure blocks prune-packed/fsck and fsck failure exits 1');
}

function clearReadOnlyTree(dir) {
  if (!fs.existsSync(dir)) return;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      clearReadOnlyTree(full);
    } else {
      try { fs.chmodSync(full, 0o666); } catch {}
    }
  }
}

async function main() {
  try {
    testBelowThresholdSkip();
    testDryRunDoesNotMutate();
    testAboveThresholdCountAndIncrementalAndFull();
    testAboveThresholdSizeTrigger();
    testQueueRunningHold();
    testLowRamAndLowDiskHold();
    testWatchdogTripsAndCleansNewTempPackOnly();
    await testGcPidHandling();
    await testMirrorLockContention();
    testRepackAndFsckFailureGates();
    console.log('PASS: all 10 repack_relay_mirror fixture tests passed');
  } finally {
    if (isWin) clearReadOnlyTree(fixture);
    removeTestDir(fixture);
  }
}

main().catch(err => {
  console.error(err);
  process.exit(1);
});
