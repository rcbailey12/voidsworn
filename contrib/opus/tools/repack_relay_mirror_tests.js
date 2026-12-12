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
const probe = spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { encoding: 'utf8', windowsHide: true });
if (probe.status !== 0) {
  if (probe.error?.code !== 'ENOENT') {
    throw new Error(`${shell} startup failed (${probe.signal || probe.status}): ${probe.error || probe.stderr || probe.stdout}`);
  }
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
  PC_TEST_REPACK_RAM_DROP_MARKER: undefined,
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

function listLooseObjectFiles(mirror) {
  const objDir = path.join(mirror, 'objects');
  const files = [];
  for (const entry of fs.readdirSync(objDir, { withFileTypes: true })) {
    if (!entry.isDirectory() || !/^[0-9a-f]{2}$/.test(entry.name)) continue;
    const sub = path.join(objDir, entry.name);
    for (const f of fs.readdirSync(sub)) {
      files.push(path.join(entry.name, f));
    }
  }
  return files.sort();
}

function makeFixture(name, { commits = 3, blobBytes = 128, addUnreachable = false } = {}) {
  const root = path.join(fixture, name);
  const mirror = path.join(root, 'relay2-mirror.git');
  const queueRunning = path.join(root, 'queue', 'running');
  const boardDir = path.join(root, 'board');
  const logPath = path.join(boardDir, 'repack_relay_mirror.log');
  const statePath = path.join(boardDir, 'repack_relay_mirror_state.json');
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
  return { root, mirror, queueRunning, boardDir, logPath, statePath, head: parent, blobs, unreachableSha };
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
  assert.match(r.stdout, /DRY-RUN: would run incremental \(verify-pack before prune-packed\) repack/);
  assert.ok(fs.existsSync(gcPidPath), 'DryRun must not remove gc.pid');
  const after = countObjects(fx.mirror);
  assert.equal(after.packs, 0, 'DryRun must not create packs');
  console.log('PASS DryRun previews stale gc.pid and repack without mutating mirror');
}

function testAboveThresholdCountAndIncrementalAndFull() {
  const fx = makeFixture('repack-count', { commits: 3, blobBytes: 256, addUnreachable: true });
  const before = countObjects(fx.mirror);
  assert.ok(before.count >= 10 && before.packs === 0);

  // First incremental repack (count trigger): packs without -d, verifies pack, prunes loose, runs fsck.
  const r1 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-Once']);
  assert.equal(r1.status, 0, r1.stdout + r1.stderr);
  assert.match(r1.stdout, /verify-pack pack-[0-9a-f]+\.idx exit 0/);
  assert.match(r1.stdout, /REPACK DONE:.*verified=1.*fsck=0/);
  const after1 = countObjects(fx.mirror);
  assert.equal(after1.packs, 1, 'first repack should produce 1 pack');
  assert.equal(after1.count, 1, 'only the 1 unreachable loose blob should remain loose');
  assert.equal(
    runGit(['-C', fx.mirror, 'cat-file', '-t', fx.unreachableSha]).trim(),
    'blob',
    'unreachable loose object must never be pruned'
  );
  const firstPack = fs.readdirSync(path.join(fx.mirror, 'objects', 'pack')).find(f => f.endsWith('.pack'));
  assert.ok(firstPack);

  // Add 2 more loose commits and run incremental repack again: existing pack stays intact, second pack added.
  addMoreLooseCommits(fx.mirror, 'pc-out-fixture', 2, 'batch2');
  const r2 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-Once']);
  assert.equal(r2.status, 0, r2.stdout + r2.stderr);
  assert.match(r2.stdout, /verify-pack pack-[0-9a-f]+\.idx exit 0/);
  assert.match(r2.stdout, /REPACK DONE:/);
  const after2 = countObjects(fx.mirror);
  assert.equal(after2.packs, 2, 'incremental repack should keep existing pack and add a new small pack');
  assert.ok(fs.existsSync(path.join(fx.mirror, 'objects', 'pack', firstPack)), 'first pack should remain untouched');

  // Make an already-packed commit unreachable by repointing the branch to an unrelated root commit,
  // then run -FullRepack (-A -d) and verify the old packed commit is loosened rather than dropped.
  const oldHead = runGit(['-C', fx.mirror, 'rev-parse', 'refs/heads/pc-out-fixture']).trim();
  const orphanBlob = runGit(['-C', fx.mirror, 'hash-object', '-w', '--stdin'], 'orphan-root-blob\n').trim();
  const orphanTree = runGit(['-C', fx.mirror, 'mktree'], `100644 blob ${orphanBlob}\torphan.txt\n`).trim();
  const orphanCommit = runGit(['-C', fx.mirror, 'commit-tree', orphanTree, '-m', 'orphan root']).trim();
  runGit(['-C', fx.mirror, 'update-ref', 'refs/heads/pc-out-fixture', orphanCommit]);
  addMoreLooseCommits(fx.mirror, 'pc-out-fixture', 2, 'batch3');

  const r3 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-ThresholdMb', '5120', '-FullRepack', '-Once']);
  assert.equal(r3.status, 0, r3.stdout + r3.stderr);
  assert.match(r3.stdout, /start full \(-A -d\) repack/);
  assert.match(r3.stdout, /REPACK DONE:/);
  const after3 = countObjects(fx.mirror);
  assert.equal(after3.packs, 1, '-FullRepack should consolidate reachable objects into 1 pack');
  assert.equal(
    runGit(['-C', fx.mirror, 'cat-file', '-t', oldHead]).trim(),
    'commit',
    '-FullRepack (-A -d) must preserve unreachable objects previously in packs as loose objects'
  );
  runGit(['-C', fx.mirror, 'fsck', '--connectivity-only', '--no-progress']);
  console.log('PASS above-threshold count trigger, incremental verify-pack repack, unreachable preservation, and -FullRepack (-A -d)');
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

function runRamWatchdog(fx, wrapper) {
  const marker = path.join(fx.root, 'repack_ready');
  const r = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: wrapper,
    PC_TEST_REPACK_FREE_RAM_GB: '12,7.5',
    PC_TEST_REPACK_RAM_DROP_MARKER: marker,
  });
  assert.equal(r.status, 2, `expected exit 2 on watchdog trip, got ${r.status}:\n${r.stdout}\n${r.stderr}`);
  assert.ok(fs.existsSync(marker), 'fake Git must have written its packs before the watchdog stop');
  assert.match(r.stdout, /STOPPED by watchdog \(RAM 7\.50 GB/);
}

function testWatchdogTripsAndCleansNewTempPackOnly() {
  const fx = makeFixture('watchdog-trip', { commits: 3, blobBytes: 128 });
  const packDir = path.join(fx.mirror, 'objects', 'pack');
  fs.mkdirSync(packDir, { recursive: true });
  const preexistingTemp = path.join(packDir, 'tmp_pack_preexisting');
  fs.writeFileSync(preexistingTemp, 'keep me\n', 'utf8');
  const strictTmpName = `.tmp-12345-pack-${'a'.repeat(40)}.pack`;
  const looseTmpName = '.tmp-unrelated-note';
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
  // Simulate startup slower than the old 150 ms watchdog deadline.
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 300);
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', 'tmp_pack_watchdog_new'), 'partial temp pack\\n', 'utf8');
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', ${JSON.stringify(strictTmpName)}), 'partial strict temp pack\\n', 'utf8');
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', ${JSON.stringify(looseTmpName)}), 'non-git dot tmp file\\n', 'utf8');
  fs.writeFileSync(process.env.PC_TEST_REPACK_RAM_DROP_MARKER, 'ready');
  setTimeout(() => process.exit(0), 15000);
} else if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(pruneMarker)}, 'called', 'utf8');
  process.exit(0);
} else {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
`);

  runRamWatchdog(fx, wrapper);
  assert.ok(!fs.existsSync(path.join(packDir, 'tmp_pack_watchdog_new')), 'new tmp_pack_* file must be cleaned');
  assert.ok(!fs.existsSync(path.join(packDir, strictTmpName)), 'new strict .tmp-<pid>-pack-<sha>.pack file must be cleaned');
  assert.ok(fs.existsSync(path.join(packDir, looseTmpName)), 'non-matching .tmp-* file must NOT be deleted');
  assert.ok(fs.existsSync(preexistingTemp), 'preexisting temp pack must stay untouched');
  assert.ok(!fs.existsSync(pruneMarker), 'prune-packed must not run after watchdog stop');
  console.log('PASS RAM watchdog stops owned repack, cleans only strict new temp packs, skips prune-packed');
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
  // 1. Repack failure must NOT call verify-pack, prune-packed, or fsck, and must clean new temp packs.
  const fxFailRepack = makeFixture('fail-repack', { commits: 3, blobBytes: 128 });
  const verifyCalled = path.join(fxFailRepack.root, 'verify_called.txt');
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
if (args.includes('verify-pack')) { fs.writeFileSync(${JSON.stringify(verifyCalled)}, '1'); process.exit(0); }
if (args.includes('prune-packed')) { fs.writeFileSync(${JSON.stringify(pruneCalled)}, '1'); process.exit(0); }
if (args.includes('fsck')) { fs.writeFileSync(${JSON.stringify(fsckCalled)}, '1'); process.exit(0); }
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const r1 = runScript(['-PcRoot', fxFailRepack.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: failRepackGit,
  });
  assert.equal(r1.status, 1, 'failed repack must exit 1');
  assert.match(r1.stdout, /FAIL: git repack exited 1/);
  assert.ok(!fs.existsSync(path.join(fxFailRepack.mirror, 'objects', 'pack', 'tmp_pack_failed')), 'failed temp pack must be cleaned');
  assert.ok(!fs.existsSync(verifyCalled), 'verify-pack must not run when repack fails');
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
  console.log('PASS repack failure blocks verify-pack/prune-packed/fsck and fsck failure exits 1');
}

function testBoardPauseAndGpuSoloHolds() {
  // 1. Board pause file (gpu_go.txt) -> HOLD, unreadable/non-file -> fail-closed HOLD, non-pause line -> allowed.
  const fxPause = makeFixture('board-pause', { commits: 3, blobBytes: 128 });
  const gpuGoPath = path.join(fxPause.root, 'gpu_go.txt');
  fs.writeFileSync(gpuGoPath, 'GPU not cleared: paused by the Board (maintenance)\nsecond line\n', 'utf8');

  const rPaused = runScript(['-PcRoot', fxPause.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rPaused.status, 0, rPaused.stdout + rPaused.stderr);
  assert.match(rPaused.stdout, /HOLD: Board pause active \(gpu_go\.txt\)/);
  assert.equal(countObjects(fxPause.mirror).packs, 0, 'no pack written while Board pause is active');

  // Replace gpu_go.txt with a directory (not a plain file) -> fail closed HOLD.
  fs.unlinkSync(gpuGoPath);
  fs.mkdirSync(gpuGoPath);
  const rBadGo = runScript(['-PcRoot', fxPause.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rBadGo.status, 0, rBadGo.stdout + rBadGo.stderr);
  assert.match(rBadGo.stdout, /HOLD: gpu_go\.txt is not a plain file \(fail closed\)/);
  assert.equal(countObjects(fxPause.mirror).packs, 0);

  // Replace with normal "GPU cleared" line -> allowed to repack.
  fs.rmdirSync(gpuGoPath);
  fs.writeFileSync(gpuGoPath, 'GPU cleared: ready\n', 'utf8');
  const rCleared = runScript(['-PcRoot', fxPause.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rCleared.status, 0, rCleared.stdout + rCleared.stderr);
  assert.match(rCleared.stdout, /REPACK DONE:/);
  assert.equal(countObjects(fxPause.mirror).packs, 1);

  // 2. Live gpu_solo lock -> HOLD, unreadable/non-file -> fail-closed HOLD, empty gpu_solo -> allowed.
  const fxSolo = makeFixture('gpu-solo', { commits: 3, blobBytes: 128 });
  const soloPath = path.join(fxSolo.root, 'gpu_solo');
  fs.writeFileSync(soloPath, 'solo_frame_time_run\n', 'utf8');

  const rSolo = runScript(['-PcRoot', fxSolo.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rSolo.status, 0, rSolo.stdout + rSolo.stderr);
  assert.match(rSolo.stdout, /HOLD: GPU solo claim active \(gpu_solo\)/);
  assert.equal(countObjects(fxSolo.mirror).packs, 0, 'no pack written while gpu_solo is active');

  // Directory at gpu_solo -> fail closed HOLD.
  fs.unlinkSync(soloPath);
  fs.mkdirSync(soloPath);
  const rBadSolo = runScript(['-PcRoot', fxSolo.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rBadSolo.status, 0, rBadSolo.stdout + rBadSolo.stderr);
  assert.match(rBadSolo.stdout, /HOLD: gpu_solo is not a plain file \(fail closed\)/);
  assert.equal(countObjects(fxSolo.mirror).packs, 0);

  // Empty whitespace gpu_solo (released claim) -> allowed to repack.
  fs.rmdirSync(soloPath);
  fs.writeFileSync(soloPath, '   \n', 'utf8');
  const rSoloReleased = runScript(['-PcRoot', fxSolo.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rSoloReleased.status, 0, rSoloReleased.stdout + rSoloReleased.stderr);
  assert.match(rSoloReleased.stdout, /REPACK DONE:/);
  assert.equal(countObjects(fxSolo.mirror).packs, 1);

  console.log('PASS Board pause (gpu_go.txt) and GPU solo (gpu_solo) holds, fail-closed checks, and release');
}

function testWatchdogTripsOnBoardPauseAndGpuSolo() {
  // 1. Board pause appears mid-repack -> watchdog stops owned tree cleanly and cleans new temp pack.
  const fxPauseWd = makeFixture('wd-pause', { commits: 3, blobBytes: 128 });
  const gpuGoPath = path.join(fxPauseWd.root, 'gpu_go.txt');
  const prunePauseMarker = path.join(fxPauseWd.root, 'prune_called.txt');
  const pauseWrapper = makeFakeGitWrapper('wd-pause', `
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
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', 'tmp_pack_pause_trip'), 'partial\\n', 'utf8');
  fs.writeFileSync(${JSON.stringify(gpuGoPath)}, 'GPU not cleared: paused by the Board\\n', 'utf8');
  setTimeout(() => process.exit(0), 15000);
} else if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(prunePauseMarker)}, 'called', 'utf8');
  process.exit(0);
} else {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
`);

  const rPause = runScript(['-PcRoot', fxPauseWd.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: pauseWrapper,
    PC_TEST_REPACK_WATCHDOG_MS: '120',
  });
  assert.equal(rPause.status, 2, `expected exit 2 on Board pause watchdog trip, got ${rPause.status}:\n${rPause.stdout}\n${rPause.stderr}`);
  assert.match(rPause.stdout, /STOPPED by watchdog \(Board pause active/);
  assert.ok(!fs.existsSync(path.join(fxPauseWd.mirror, 'objects', 'pack', 'tmp_pack_pause_trip')));
  assert.ok(!fs.existsSync(prunePauseMarker));

  // 2. gpu_solo appears mid-repack -> watchdog stops owned tree cleanly and cleans new temp pack.
  const fxSoloWd = makeFixture('wd-solo', { commits: 3, blobBytes: 128 });
  const soloPath = path.join(fxSoloWd.root, 'gpu_solo');
  const pruneSoloMarker = path.join(fxSoloWd.root, 'prune_called.txt');
  const soloWrapper = makeFakeGitWrapper('wd-solo', `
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
  fs.writeFileSync(path.join(mirror, 'objects', 'pack', 'tmp_pack_solo_trip'), 'partial\\n', 'utf8');
  fs.writeFileSync(${JSON.stringify(soloPath)}, 'solo_mid_repack\\n', 'utf8');
  setTimeout(() => process.exit(0), 15000);
} else if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(pruneSoloMarker)}, 'called', 'utf8');
  process.exit(0);
} else {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
`);

  const rSolo = runScript(['-PcRoot', fxSoloWd.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: soloWrapper,
    PC_TEST_REPACK_WATCHDOG_MS: '120',
  });
  assert.equal(rSolo.status, 2, `expected exit 2 on gpu_solo watchdog trip, got ${rSolo.status}:\n${rSolo.stdout}\n${rSolo.stderr}`);
  assert.match(rSolo.stdout, /STOPPED by watchdog \(GPU solo claim active/);
  assert.ok(!fs.existsSync(path.join(fxSoloWd.mirror, 'objects', 'pack', 'tmp_pack_solo_trip')));
  assert.ok(!fs.existsSync(pruneSoloMarker));

  console.log('PASS watchdog stops owned repack cleanly when Board pause or gpu_solo trips mid-repack');
}

function testRefreshUnderLockAndOwnerMetadata() {
  // 1. Loose objects grow between preview and lock, pushing required disk above available disk under lock.
  // Also captures relay2-mirror.git.lock.owner while held to verify processStart metadata.
  const fxGrow = makeFixture('grow-before-lock', { commits: 3, blobBytes: 128 });
  const callCounterFile = path.join(fxGrow.root, 'count_calls.txt');
  const capturedOwnerFile = path.join(fxGrow.root, 'captured_owner.json');
  const repackCalledFile = path.join(fxGrow.root, 'repack_called.txt');

  const growWrapper = makeFakeGitWrapper('grow-lock', `
'use strict';
const crypto = require('node:crypto');
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const counterFile = ${JSON.stringify(callCounterFile)};
const ownerOutFile = ${JSON.stringify(capturedOwnerFile)};
const repackMarker = ${JSON.stringify(repackCalledFile)};
const args = process.argv.slice(2);
const cIdx = args.indexOf('-C');
const mirror = cIdx >= 0 ? args[cIdx + 1] : '';
if (args.includes('repack')) {
  fs.writeFileSync(repackMarker, 'called', 'utf8');
  process.exit(0);
}
if (args.includes('count-objects')) {
  let n = 0;
  try { n = Number(fs.readFileSync(counterFile, 'utf8').trim()) || 0; } catch {}
  n++;
  fs.writeFileSync(counterFile, String(n), 'utf8');
  if (n === 2) {
    // Under the mirror writer lock: capture lock owner metadata and grow loose objects by ~1 MiB incompressible data.
    const ownerPath = mirror + '.lock.owner';
    if (fs.existsSync(ownerPath)) {
      fs.writeFileSync(ownerOutFile, fs.readFileSync(ownerPath, 'utf8'), 'utf8');
    }
    const key = crypto.createHash('sha256').update('grow-1mib-fixture').digest();
    const cipher = crypto.createCipheriv('aes-256-ctr', key, Buffer.alloc(16, 0));
    const bigBuf = cipher.update(Buffer.alloc(1024 * 1024)); // 1 MiB incompressible
    const w = spawnSync(realGit, ['-C', mirror, 'hash-object', '-w', '--stdin'], { input: bigBuf, windowsHide: true });
    if (w.status !== 0) process.exit(1);
  }
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  // Preview sees 9 tiny loose objects (~4-8 KiB on Windows, ~36 KiB on Linux 4 KiB blocks -> ~0.000034 GiB),
  // so need = max(0.0001, 2*0.000034 + 0.0001) ~= 0.00017 GB <= 0.001 GB (passes cleanly on both Windows and Linux).
  // Under lock, +1 MiB incompressible (~0.00098 GiB) -> need = max(0.0001, 2*0.001 + 0.0001) ~= 0.0021 GB > 0.001 GB -> HOLD under lock!
  const rGrow = runScript([
    '-PcRoot', fxGrow.root,
    '-ThresholdCount', '3',
    '-MinDiskFloorGb', '0.0001',
    '-DiskSafetyMarginGb', '0.0001',
    '-WatchdogDiskGb', '0.00005',
    '-Once',
  ], {
    PC_TEST_REPACK_GIT: growWrapper,
    PC_TEST_REPACK_FREE_RAM_GB: '16,16',
    PC_TEST_REPACK_FREE_DISK_GB: '0.001,0.001',
  });
  assert.equal(rGrow.status, 0, rGrow.stdout + rGrow.stderr);
  assert.match(rGrow.stdout, /HOLD: free disk .* \(under lock\)/);
  assert.ok(!fs.existsSync(repackCalledFile), 'repack must not start when refreshed loose size exceeds disk allowance under lock');
  assert.equal(countObjects(fxGrow.mirror).packs, 0);

  // Assert lock owner metadata written while holding the lock matches runner_common.ps1 Read-MirrorLockOwner contract.
  assert.ok(fs.existsSync(capturedOwnerFile), 'lock owner file should be populated during under-lock refresh');
  const owner = JSON.parse(fs.readFileSync(capturedOwnerFile, 'utf8'));
  assert.ok(Number.isInteger(owner.pid) && owner.pid > 0, `expected positive pid, got ${JSON.stringify(owner)}`);
  assert.equal(typeof owner.processStart, 'string', `expected processStart string, got ${JSON.stringify(owner)}`);
  assert.ok(owner.processStart.length > 0, 'processStart must be non-empty');
  assert.equal(owner.job, 'repack_relay_mirror');
  assert.ok(typeof owner.command === 'string' && owner.command.includes('repack'));
  assert.ok(typeof owner.since === 'string' && owner.since.length > 0);

  // 2. RAM drops between preview and lock -> HOLD under lock, no pack created.
  const fxRamDrop = makeFixture('ram-drop-before-lock', { commits: 3, blobBytes: 128 });
  const rRamDrop = runScript(['-PcRoot', fxRamDrop.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_FREE_RAM_GB: '16,9.5',
    PC_TEST_REPACK_FREE_DISK_GB: '120,120',
  });
  assert.equal(rRamDrop.status, 0, rRamDrop.stdout + rRamDrop.stderr);
  assert.match(rRamDrop.stdout, /HOLD: free RAM 9\.50 GB < 10\.00 GB \(under lock\)/);
  assert.equal(countObjects(fxRamDrop.mirror).packs, 0);

  console.log('PASS under-lock refresh catches loose-object growth and RAM drop, and writes processStart lock owner metadata');
}

function testVerifyPackFailureLeavesLooseUntouched() {
  // 1. Two consecutive runs with verify-pack failing: unverified pack is removed on each failure,
  //    prune-packed and fsck never run, and EVERY loose object stays intact across both runs.
  const fx = makeFixture('fail-verify-pack', { commits: 3, blobBytes: 256 });
  const before = countObjects(fx.mirror);
  const beforeLooseFiles = listLooseObjectFiles(fx.mirror);
  assert.ok(before.count >= 9 && beforeLooseFiles.length === before.count);

  const repackArgsFile = path.join(fx.root, 'repack_args.json');
  const verifyArgsFile = path.join(fx.root, 'verify_args.json');
  const pruneCalledFile = path.join(fx.root, 'prune_called.txt');
  const fsckCalledFile = path.join(fx.root, 'fsck_called.txt');

  const wrapper = makeFakeGitWrapper('failverify', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
if (args.includes('repack')) {
  fs.writeFileSync(${JSON.stringify(repackArgsFile)}, JSON.stringify(args), 'utf8');
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
if (args.includes('verify-pack')) {
  const idxArg = args.find(a => a.endsWith('.idx')) || '';
  fs.writeFileSync(${JSON.stringify(verifyArgsFile)}, JSON.stringify({
    args,
    idxArg,
    existedAtVerify: Boolean(idxArg && fs.existsSync(idxArg)),
  }), 'utf8');
  process.stderr.write('simulated corrupt pack verification failure\\n');
  process.exit(1);
}
if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(pruneCalledFile)}, '1', 'utf8');
  process.exit(0);
}
if (args.includes('fsck')) {
  fs.writeFileSync(${JSON.stringify(fsckCalledFile)}, '1', 'utf8');
  process.exit(0);
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  for (let attempt = 1; attempt <= 2; attempt++) {
    if (fs.existsSync(repackArgsFile)) fs.unlinkSync(repackArgsFile);
    if (fs.existsSync(verifyArgsFile)) fs.unlinkSync(verifyArgsFile);

    const r = runScript(['-PcRoot', fx.root, '-ThresholdCount', '3', '-Once'], {
      PC_TEST_REPACK_GIT: wrapper,
    });
    assert.equal(r.status, 1, `attempt ${attempt}: expected exit 1 on verify-pack failure, got ${r.status}:\n${r.stdout}\n${r.stderr}`);
    assert.match(r.stdout, /FAIL: git verify-pack -v pack-[0-9a-f]+\.idx exited 1/);

    // Confirm routine repack ran WITHOUT -d.
    const repackArgs = JSON.parse(fs.readFileSync(repackArgsFile, 'utf8'));
    assert.ok(!repackArgs.includes('-d'), `attempt ${attempt}: incremental repack must not pass -d: ${JSON.stringify(repackArgs)}`);

    // Confirm verify-pack -v was called on the real newly written .idx file, and that the unverified pack was removed afterward.
    const verifyInfo = JSON.parse(fs.readFileSync(verifyArgsFile, 'utf8'));
    assert.ok(verifyInfo.args.includes('verify-pack') && verifyInfo.args.includes('-v'), `attempt ${attempt}: expected verify-pack -v`);
    assert.ok(verifyInfo.existedAtVerify, `attempt ${attempt}: expected existing .idx at verify time, got ${JSON.stringify(verifyInfo)}`);
    assert.ok(!fs.existsSync(verifyInfo.idxArg), `attempt ${attempt}: unverified .idx must be removed after verify failure`);
    assert.ok(!fs.existsSync(verifyInfo.idxArg.replace(/\.idx$/, '.pack')), `attempt ${attempt}: unverified .pack must be removed after verify failure`);
    assert.equal(countObjects(fx.mirror).packs, 0, `attempt ${attempt}: objects/pack must not retain failed unverified pack`);

    // Confirm prune-packed and fsck did NOT run, and ALL loose copies remain untouched!
    assert.ok(!fs.existsSync(pruneCalledFile), `attempt ${attempt}: prune-packed must not run when verify-pack fails`);
    assert.ok(!fs.existsSync(fsckCalledFile), `attempt ${attempt}: fsck must not run when verify-pack fails`);
    const after = countObjects(fx.mirror);
    const afterLooseFiles = listLooseObjectFiles(fx.mirror);
    assert.equal(after.count, before.count, `attempt ${attempt}: all loose objects must remain untouched when verify-pack fails`);
    assert.deepEqual(afterLooseFiles, beforeLooseFiles, `attempt ${attempt}: every loose object file must stay intact on disk`);
  }

  // 2. Leftover unverified pack in objects/pack (no state file, e.g. crash before state write) + second run with REAL git:
  //    count-objects reports prune-packable > 0 with an unproven preexisting pack -> must fail closed BEFORE repack/prune-packed!
  const fxLeftover = makeFixture('leftover-unverified-pack', { commits: 3, blobBytes: 256 });
  const beforeLeftover = countObjects(fxLeftover.mirror);
  const beforeLeftoverLoose = listLooseObjectFiles(fxLeftover.mirror);
  runGit(['-C', fxLeftover.mirror, 'repack']); // writes pack without -d, simulating leftover unverified pack
  const midLeftover = countObjects(fxLeftover.mirror);
  assert.equal(midLeftover.packs, 1, 'simulated leftover pack should exist');
  assert.ok(midLeftover['prune-packable'] > 0, `expected prune-packable > 0, got ${JSON.stringify(midLeftover)}`);
  assert.equal(midLeftover.count, beforeLeftover.count, 'loose copies should still exist before script runs');

  const rLeftover = runScript(['-PcRoot', fxLeftover.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rLeftover.status, 1, `expected fail-closed exit 1 on leftover unverified pack, got ${rLeftover.status}:\n${rLeftover.stdout}\n${rLeftover.stderr}`);
  assert.match(rLeftover.stdout, /FAIL: refusing repack\/prune with prune-packable=[1-9][0-9]* > 0 and 1 unproven preexisting pack\(s\)/);
  assert.equal(countObjects(fxLeftover.mirror).count, beforeLeftover.count, 'loose objects must not be pruned on leftover unverified pack');
  assert.deepEqual(listLooseObjectFiles(fxLeftover.mirror), beforeLeftoverLoose, 'every loose object file must stay intact on disk');

  // 2b. Missing recovery journal + leftover CORRUPT unverified pack + new unrelated loose commit + REAL git:
  //     Even though real git repack could pack the new unrelated commit into a valid new pack, missing journal coverage
  //     for the older pack with prune-packable > 0 MUST fail closed before repack/prune-packed so EVERY loose object survives!
  const fxMissingJournal = makeFixture('missing-journal-leftover-newcommit', { commits: 3, blobBytes: 256 });
  runGit(['-C', fxMissingJournal.mirror, 'repack']);
  const missingPackDir = path.join(fxMissingJournal.mirror, 'objects', 'pack');
  const missingCorruptIdx = fs.readdirSync(missingPackDir).find(f => f.endsWith('.idx'));
  assert.ok(missingCorruptIdx, 'expected leftover pack idx');
  const missingCorruptPack = path.join(missingPackDir, missingCorruptIdx.replace(/\.idx$/, '.pack'));
  const missingPackBytes = fs.readFileSync(missingCorruptPack);
  assert.ok(missingPackBytes.length > 36, 'pack should have header, payload, and 20-byte trailer');
  missingPackBytes[16] ^= 0xff; // corrupt interior payload byte: trailer still matches .idx so git prune-packed WOULD delete loose objects if unguarded!
  fs.chmodSync(missingCorruptPack, 0o666);
  fs.writeFileSync(missingCorruptPack, missingPackBytes);
  fs.chmodSync(missingCorruptPack, 0o444);
  assert.ok(!fs.existsSync(fxMissingJournal.statePath), 'recovery journal must be missing for this case');
  addMoreLooseCommits(fxMissingJournal.mirror, 'pc-out-fixture', 1, 'unrelated-missing-journal');
  const beforeMissingLoose = listLooseObjectFiles(fxMissingJournal.mirror);
  const midMissing = countObjects(fxMissingJournal.mirror);
  assert.ok(midMissing['prune-packable'] > 0, `expected prune-packable > 0, got ${JSON.stringify(midMissing)}`);

  const rMissingJournal = runScript(['-PcRoot', fxMissingJournal.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rMissingJournal.status, 1, `expected fail-closed exit 1 on missing journal + leftover pack + new commit, got ${rMissingJournal.status}:\n${rMissingJournal.stdout}\n${rMissingJournal.stderr}`);
  assert.match(rMissingJournal.stdout, /FAIL: refusing repack\/prune with prune-packable=[1-9][0-9]* > 0 and 1 unproven preexisting pack\(s\)/);
  assert.deepEqual(listLooseObjectFiles(fxMissingJournal.mirror), beforeMissingLoose, 'every loose object (old + new commit) must survive intact when journal is missing');
  assert.deepEqual(
    fs.readdirSync(missingPackDir).filter(f => f.endsWith('.idx')),
    [missingCorruptIdx],
    'no new pack should be written when missing-journal guard fails closed'
  );

  // 2c. Corrupt/unreadable recovery journal + leftover unverified pack + new unrelated loose commit + REAL git:
  //     Must NEVER treat corrupt or non-file state as clean empty state; must fail closed before Git starts and keep all loose objects!
  const fxCorruptJournal = makeFixture('corrupt-journal-leftover-newcommit', { commits: 3, blobBytes: 256 });
  runGit(['-C', fxCorruptJournal.mirror, 'repack']);
  const corruptJournalPackDir = path.join(fxCorruptJournal.mirror, 'objects', 'pack');
  const corruptJournalIdx = fs.readdirSync(corruptJournalPackDir).find(f => f.endsWith('.idx'));
  assert.ok(corruptJournalIdx, 'expected leftover pack idx');
  const corruptJournalPack = path.join(corruptJournalPackDir, corruptJournalIdx.replace(/\.idx$/, '.pack'));
  const cjBytes = fs.readFileSync(corruptJournalPack);
  assert.ok(cjBytes.length > 36, 'pack should have header, payload, and 20-byte trailer');
  cjBytes[16] ^= 0xff; // corrupt interior payload byte so prune-packed WOULD delete loose objects if unguarded
  fs.chmodSync(corruptJournalPack, 0o666);
  fs.writeFileSync(corruptJournalPack, cjBytes);
  fs.chmodSync(corruptJournalPack, 0o444);
  addMoreLooseCommits(fxCorruptJournal.mirror, 'pc-out-fixture', 1, 'unrelated-corrupt-journal');
  const beforeCorruptJournalLoose = listLooseObjectFiles(fxCorruptJournal.mirror);

  // Malformed JSON in journal -> fail closed without overwriting the journal or pruning loose objects.
  const corruptPayload = '{"mirror":"truncated-corrupt-json';
  fs.writeFileSync(fxCorruptJournal.statePath, corruptPayload, 'utf8');
  const rCorruptJson = runScript(['-PcRoot', fxCorruptJournal.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rCorruptJson.status, 1, `expected fail-closed exit 1 on corrupt JSON journal, got ${rCorruptJson.status}:\n${rCorruptJson.stdout}\n${rCorruptJson.stderr}`);
  assert.match(rCorruptJson.stdout, /FAIL: recovery journal is unreadable, corrupt, or foreign/);
  assert.equal(fs.readFileSync(fxCorruptJournal.statePath, 'utf8'), corruptPayload, 'corrupt journal must not be overwritten');
  assert.deepEqual(listLooseObjectFiles(fxCorruptJournal.mirror), beforeCorruptJournalLoose, 'every loose object must survive intact when journal JSON is corrupt');
  assert.deepEqual(fs.readdirSync(corruptJournalPackDir).filter(f => f.endsWith('.idx')), [corruptJournalIdx]);

  // Directory at state path (unreadable / not a plain file) -> fail closed, every loose object survives intact.
  fs.unlinkSync(fxCorruptJournal.statePath);
  fs.mkdirSync(fxCorruptJournal.statePath);
  const rDirJournal = runScript(['-PcRoot', fxCorruptJournal.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rDirJournal.status, 1, `expected fail-closed exit 1 when state path is a directory, got ${rDirJournal.status}:\n${rDirJournal.stdout}\n${rDirJournal.stderr}`);
  assert.match(rDirJournal.stdout, /FAIL: recovery journal is unreadable, corrupt, or foreign/);
  assert.deepEqual(listLooseObjectFiles(fxCorruptJournal.mirror), beforeCorruptJournalLoose, 'every loose object must survive intact when journal path is a directory');
  assert.deepEqual(fs.readdirSync(corruptJournalPackDir).filter(f => f.endsWith('.idx')), [corruptJournalIdx]);

  // 3. Leftover corrupt pack recorded in pendingVerifyPacks + new loose commit + second run with REAL git:
  //    even though real git repack writes a brand-new valid pack, pendingVerifyPacks forces verify-pack on the leftover
  //    corrupt pack first, fails closed before prune-packed, removes the newly created pack, and leaves ALL loose files untouched!
  const fxPending = makeFixture('pending-corrupt-pack', { commits: 3, blobBytes: 256 });
  runGit(['-C', fxPending.mirror, 'repack']);
  const pendingPackDir = path.join(fxPending.mirror, 'objects', 'pack');
  const corruptIdx = fs.readdirSync(pendingPackDir).find(f => f.endsWith('.idx'));
  assert.ok(corruptIdx, 'expected leftover pack idx');
  const corruptPackPath = path.join(pendingPackDir, corruptIdx.replace(/\.idx$/, '.pack'));
  const packBytes = fs.readFileSync(corruptPackPath);
  assert.ok(packBytes.length > 36, 'pack should have header, payload, and 20-byte trailer');
  packBytes[16] ^= 0xff; // corrupt interior pack payload so real git verify-pack -v fails while prune-packable > 0
  fs.chmodSync(corruptPackPath, 0o666);
  fs.writeFileSync(corruptPackPath, packBytes);
  fs.chmodSync(corruptPackPath, 0o444);
  fs.writeFileSync(fxPending.statePath, JSON.stringify({
    mirror: fxPending.mirror,
    pendingVerifyPacks: [corruptIdx],
    recordedUtc: new Date().toISOString(),
  }), 'utf8');
  addMoreLooseCommits(fxPending.mirror, 'pc-out-fixture', 1, 'aftercorrupt');
  const beforePendingLoose = listLooseObjectFiles(fxPending.mirror);

  const rPending = runScript(['-PcRoot', fxPending.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rPending.status, 1, `expected exit 1 on pending corrupt pack, got ${rPending.status}:\n${rPending.stdout}\n${rPending.stderr}`);
  assert.match(rPending.stdout, /FAIL: git verify-pack -v pack-[0-9a-f]+\.idx exited 1/);
  assert.deepEqual(listLooseObjectFiles(fxPending.mirror), beforePendingLoose, 'every loose object must stay intact when pending pack fails real verify-pack');
  const remainingIdxs = fs.readdirSync(pendingPackDir).filter(f => f.endsWith('.idx'));
  assert.deepEqual(remainingIdxs, [corruptIdx], 'newly written pack from this attempt must be removed, leaving only preexisting pending pack');
  const savedPendingState = JSON.parse(fs.readFileSync(fxPending.statePath, 'utf8'));
  assert.deepEqual(savedPendingState.pendingVerifyPacks, [corruptIdx], 'corrupt pending pack must remain recorded in pendingVerifyPacks');

  // 4. Watchdog stops repack AFTER Git already renamed a final pack-<sha>.pack/.idx into objects/pack:
  //    unverified new pack must be removed under lock so the next run cannot prune loose copies backed by it.
  const fxWdFinal = makeFixture('wd-final-pack', { commits: 3, blobBytes: 256 });
  const beforeWdLoose = listLooseObjectFiles(fxWdFinal.mirror);
  const wdPruneMarker = path.join(fxWdFinal.root, 'prune_called.txt');
  const wdFinalWrapper = makeFakeGitWrapper('wd-final-pack', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
if (args.includes('repack')) {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  if (r.status !== 0) process.exit(r.status === null ? 1 : r.status);
  // Final pack-<sha>.pack/.idx now exists in objects/pack; hold open until RAM watchdog trips.
  const packDir = ${JSON.stringify(path.join(fxWdFinal.mirror, 'objects', 'pack'))};
  if (!fs.readdirSync(packDir).some(f => f.endsWith('.idx') && fs.existsSync(packDir + '/' + f.slice(0, -4) + '.pack'))) {
    throw new Error('real Git did not write a final pack and index');
  }
  fs.writeFileSync(process.env.PC_TEST_REPACK_RAM_DROP_MARKER, 'ready');
  setTimeout(() => process.exit(0), 15000);
} else if (args.includes('prune-packed')) {
  fs.writeFileSync(${JSON.stringify(wdPruneMarker)}, '1', 'utf8');
  process.exit(0);
} else {
  const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
  process.exit(r.status === null ? 1 : r.status);
}
`);
  runRamWatchdog(fxWdFinal, wdFinalWrapper);
  assert.equal(countObjects(fxWdFinal.mirror).packs, 0, 'unverified final pack written before watchdog stop must be removed');
  assert.ok(!fs.existsSync(wdPruneMarker), 'prune-packed must not run after watchdog stop');
  assert.deepEqual(listLooseObjectFiles(fxWdFinal.mirror), beforeWdLoose, 'every loose file must remain intact after watchdog stop');

  console.log('PASS verify-pack failure (2-run), leftover unverified pack, missing/corrupt journal + new commit, pending corrupt pack, and post-rename watchdog stop leave all loose copies untouched');
}

function testRecoveryJournalAtomicAndFailClosedBeforeGit() {
  // 1. Pre-repack recovery journal write failure (missing parent dir) MUST fail closed BEFORE git repack starts.
  const fxUnwritable = makeFixture('journal-write-fail', { commits: 3, blobBytes: 256 });
  const beforeLoose = listLooseObjectFiles(fxUnwritable.mirror);
  const repackCalled = path.join(fxUnwritable.root, 'repack_called.txt');
  const pruneCalled = path.join(fxUnwritable.root, 'prune_called.txt');
  const guardGit = makeFakeGitWrapper('journal-write-fail', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
if (args.includes('repack')) { fs.writeFileSync(${JSON.stringify(repackCalled)}, '1', 'utf8'); process.exit(0); }
if (args.includes('prune-packed')) { fs.writeFileSync(${JSON.stringify(pruneCalled)}, '1', 'utf8'); process.exit(0); }
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const badStatePath = path.join(fxUnwritable.root, 'missing_board_dir', 'repack_relay_mirror_state.json');
  const rMissingDir = runScript(['-PcRoot', fxUnwritable.root, '-StatePath', badStatePath, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: guardGit,
  });
  assert.equal(rMissingDir.status, 1, `expected exit 1 when pre-repack journal cannot be written, got ${rMissingDir.status}:\n${rMissingDir.stdout}\n${rMissingDir.stderr}`);
  assert.match(rMissingDir.stdout, /FAIL: could not write pre-repack recovery journal.*refusing to start git repack/);
  assert.ok(!fs.existsSync(repackCalled), 'git repack must NEVER start when pre-repack journal write fails');
  assert.ok(!fs.existsSync(pruneCalled), 'git prune-packed must NEVER run when pre-repack journal write fails');
  assert.equal(countObjects(fxUnwritable.mirror).packs, 0);
  assert.deepEqual(listLooseObjectFiles(fxUnwritable.mirror), beforeLoose);

  // 2. Foreign-mirror journal must fail closed before Git starts and must NOT be clobbered.
  const foreignPayload = JSON.stringify({
    mirror: path.join(fxUnwritable.root, 'other-mirror.git'),
    recordedUtc: new Date().toISOString(),
  });
  fs.writeFileSync(fxUnwritable.statePath, foreignPayload, 'utf8');
  const rForeign = runScript(['-PcRoot', fxUnwritable.root, '-ThresholdCount', '3', '-Once'], {
    PC_TEST_REPACK_GIT: guardGit,
  });
  assert.equal(rForeign.status, 1, `expected exit 1 on foreign-mirror journal, got ${rForeign.status}:\n${rForeign.stdout}\n${rForeign.stderr}`);
  assert.match(rForeign.stdout, /FAIL: recovery journal is unreadable, corrupt, or foreign/);
  assert.equal(fs.readFileSync(fxUnwritable.statePath, 'utf8'), foreignPayload, 'foreign journal must stay untouched');
  assert.ok(!fs.existsSync(repackCalled), 'git repack must not start when journal belongs to another mirror');
  fs.unlinkSync(fxUnwritable.statePath);

  // 3. On Windows, a read-only existing valid state file cannot be atomically replaced -> must fail closed before Git starts,
  //    keep original state intact, and leave zero orphan .tmp sibling files in board/.
  if (isWin) {
    const validPrior = JSON.stringify({
      mirror: fxUnwritable.mirror,
      afterCount: 1,
      afterSizeKiB: 1,
      recordedUtc: new Date().toISOString(),
    });
    fs.writeFileSync(fxUnwritable.statePath, validPrior, 'utf8');
    fs.chmodSync(fxUnwritable.statePath, 0o444);
    try {
      const rRo = runScript(['-PcRoot', fxUnwritable.root, '-ThresholdCount', '3', '-Once'], {
        PC_TEST_REPACK_GIT: guardGit,
      });
      assert.equal(rRo.status, 1, `expected exit 1 when atomic replace of read-only journal fails, got ${rRo.status}:\n${rRo.stdout}\n${rRo.stderr}`);
      assert.match(rRo.stdout, /FAIL: could not write pre-repack recovery journal.*refusing to start git repack/);
      assert.equal(fs.readFileSync(fxUnwritable.statePath, 'utf8'), validPrior, 'original journal must stay intact on failed atomic replace');
      assert.ok(!fs.existsSync(repackCalled), 'git repack must not start when atomic replace fails');
      const leftoverTmps = fs.readdirSync(fxUnwritable.boardDir).filter(f => f.endsWith('.tmp'));
      assert.deepEqual(leftoverTmps, [], 'no orphan temp journal files should remain after failed replace');
    } finally {
      fs.chmodSync(fxUnwritable.statePath, 0o666);
      fs.unlinkSync(fxUnwritable.statePath);
    }
  }

  // 4. Intact interrupted-run journal (repackInProgress=true, packsBefore + provenCleanPacks) recovers the new unverified
  //    pack alongside an older clean pack and verifies ONLY the recovered + new packs, succeeding cleanly with zero .tmp leftovers.
  const fxRecover = makeFixture('journal-interrupted-recovery', { commits: 2, blobBytes: 256 });
  // Run 1: clean incremental repack creates pack-1 and prunes loose objects (prune-packable == 0).
  const rClean1 = runScript(['-PcRoot', fxRecover.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rClean1.status, 0, rClean1.stdout + rClean1.stderr);
  assert.match(rClean1.stdout, /REPACK DONE:/);
  const recPackDir = path.join(fxRecover.mirror, 'objects', 'pack');
  const cleanPack1 = fs.readdirSync(recPackDir).find(f => f.endsWith('.idx'));
  assert.ok(cleanPack1, 'expected first verified pack');

  // Simulate Run 2 interrupted AFTER writing pre-repack journal and pack-2 (without -d), before verify-pack/prune-packed.
  addMoreLooseCommits(fxRecover.mirror, 'pc-out-fixture', 1, 'interrupted-batch');
  runGit(['-C', fxRecover.mirror, 'repack']);
  const allIdxsAfterCrash = fs.readdirSync(recPackDir).filter(f => f.endsWith('.idx'));
  const crashedPack2 = allIdxsAfterCrash.find(f => f !== cleanPack1);
  assert.ok(crashedPack2, 'expected newly created unverified pack-2');
  fs.writeFileSync(fxRecover.statePath, JSON.stringify({
    mirror: fxRecover.mirror,
    repackInProgress: true,
    packsBefore: [cleanPack1],
    provenCleanPacks: [cleanPack1],
    recordedUtc: new Date().toISOString(),
  }), 'utf8');
  // Also add one more unrelated commit before Run 3.
  addMoreLooseCommits(fxRecover.mirror, 'pc-out-fixture', 1, 'post-crash-batch');

  const rRecover = runScript(['-PcRoot', fxRecover.root, '-ThresholdCount', '3', '-Once']);
  assert.equal(rRecover.status, 0, `expected clean recovery with intact journal, got ${rRecover.status}:\n${rRecover.stdout}\n${rRecover.stderr}`);
  assert.match(rRecover.stdout, new RegExp(`WARN: recovered unverified pack from interrupted run: ${crashedPack2.replace('.', '\\.')}`));
  assert.match(rRecover.stdout, new RegExp(`verify-pack ${crashedPack2.replace('.', '\\.')} exit 0`));
  assert.match(rRecover.stdout, /REPACK DONE:.*verified=2.*fsck=0/);
  assert.equal(countObjects(fxRecover.mirror).count, 0, 'all reachable loose objects should be pruned after verifying both packs');
  assert.equal(countObjects(fxRecover.mirror).packs, 3, 'clean pack-1 + recovered pack-2 + new pack-3 should all exist');
  assert.ok(!fs.existsSync(fxRecover.statePath), 'journal should be removed cleanly after recovery completes');
  const tmpFiles = fs.readdirSync(fxRecover.boardDir).filter(f => f.endsWith('.tmp'));
  assert.deepEqual(tmpFiles, [], 'no orphan temp journal files should remain in board/');

  console.log('PASS recovery journal atomic write, fail-closed pre-repack check, foreign-mirror guard, and intact interrupted-run recovery');
}

function testUnreachableLooseLoopGuard() {
  const fx = makeFixture('unreachable-guard', { commits: 1, blobBytes: 128 });
  // Add 6 unreachable loose blobs so post-repack loose count stays >= 5.
  for (let i = 0; i < 6; i++) {
    runGit(['-C', fx.mirror, 'hash-object', '-w', '--stdin'], `unreach-loop-${i}\n`);
  }
  const before = countObjects(fx.mirror);
  assert.equal(before.count, 9, `expected 3 reachable + 6 unreachable loose objects, got ${before.count}`);

  // Run 1: repacks the 3 reachable objects, leaves 6 unreachable loose (>= 5), logs WARN and writes state file.
  const r1 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-Once']);
  assert.equal(r1.status, 0, r1.stdout + r1.stderr);
  assert.match(r1.stdout, /WARN: still over threshold after repack/);
  assert.match(r1.stdout, /REPACK DONE:/);
  assert.ok(fs.existsSync(fx.statePath), 'unreachable-loose guard state file should be written');
  const state1 = JSON.parse(fs.readFileSync(fx.statePath, 'utf8'));
  assert.equal(state1.afterCount, 6);

  // Run 2 (immediately, no growth): must SKIP without calling repack, prune-packed, or fsck.
  const forbiddenCalled = path.join(fx.root, 'forbidden_called.txt');
  const guardWrapper = makeFakeGitWrapper('guard-skip', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const args = process.argv.slice(2);
if (args.includes('repack') || args.includes('prune-packed') || args.includes('fsck')) {
  fs.writeFileSync(${JSON.stringify(forbiddenCalled)}, args.join(' '), 'utf8');
  process.exit(1);
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);
  const r2 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-Once'], {
    PC_TEST_REPACK_GIT: guardWrapper,
  });
  assert.equal(r2.status, 0, r2.stdout + r2.stderr);
  assert.match(r2.stdout, /SKIP: unreachable-loose guard active/);
  assert.ok(!fs.existsSync(forbiddenCalled), 'guard skip must not invoke repack, prune-packed, or fsck');

  // Grow loose objects by adding 1 new reachable commit (count goes 6 -> 9 > 6).
  addMoreLooseCommits(fx.mirror, 'pc-out-fixture', 1, 'grown');
  assert.equal(countObjects(fx.mirror).count, 9);

  // Run 3: loose objects grew, so repack runs again and packs the new commit (packs 1 -> 2), leaving 6 unreachable.
  const r3 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-Once']);
  assert.equal(r3.status, 0, r3.stdout + r3.stderr);
  assert.match(r3.stdout, /REPACK DONE:/);
  assert.match(r3.stdout, /WARN: still over threshold after repack/);
  assert.equal(countObjects(fx.mirror).packs, 2);
  assert.equal(countObjects(fx.mirror).count, 6);

  // Run 4 (immediately after Run 3): skips again until loose grows again.
  const r4 = runScript(['-PcRoot', fx.root, '-ThresholdCount', '5', '-Once'], {
    PC_TEST_REPACK_GIT: guardWrapper,
  });
  assert.equal(r4.status, 0, r4.stdout + r4.stderr);
  assert.match(r4.stdout, /SKIP: unreachable-loose guard active/);
  assert.ok(!fs.existsSync(forbiddenCalled));

  console.log('PASS unreachable-loose loop guard warns, skips repeat -Once runs, and resumes when loose objects grow');
}

async function testBelowThresholdPreLockIsStrictlyReadOnly() {
  // 1. Initial pre-lock below-threshold exit must NEVER clear, overwrite, or delete an existing
  //    journal/baseline while another process holds the mirror lock (or before lock acquisition).
  const fxInit = makeFixture('below-threshold-locked-init', { commits: 1, blobBytes: 128 });
  const initLockPath = `${fxInit.mirror}.lock`;
  const initReadyFile = path.join(fxInit.root, 'lock_ready.txt');
  const initReleaseFile = path.join(fxInit.root, 'lock_release.txt');

  const initHolderScript = [
    `$s = [IO.File]::Open(${JSON.stringify(initLockPath)}, 'OpenOrCreate', 'ReadWrite', 'None')`,
    `try {`,
    `  [IO.File]::WriteAllText(${JSON.stringify(initReadyFile)}, 'locked')`,
    `  $deadline = [DateTime]::UtcNow.AddSeconds(30)`,
    `  while (-not (Test-Path -LiteralPath ${JSON.stringify(initReleaseFile)}) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }`,
    `} finally { $s.Dispose() }`,
  ].join('\n');

  const baselinePayload = JSON.stringify({
    mirror: fxInit.mirror,
    afterCount: 6,
    afterSizeKiB: 24,
    recordedUtc: new Date().toISOString(),
  });
  const inProgressPayload = JSON.stringify({
    mirror: fxInit.mirror,
    afterCount: 6,
    afterSizeKiB: 24,
    repackInProgress: true,
    packsBefore: [],
    recordedUtc: new Date().toISOString(),
  });

  const initHolder = spawn(shell, ['-NoProfile', '-Command', initHolderScript], {
    env: baseEnv,
    cwd: os.tmpdir(),
    stdio: 'ignore',
    windowsHide: true,
  });
  try {
    const deadline = Date.now() + 15000;
    while (!fs.existsSync(initReadyFile) && Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    assert.ok(fs.existsSync(initReadyFile), 'lock holder failed to acquire lock in time (init case)');

    // 1a. Existing unreachable-loose baseline while lock is held: strictly read-only.
    fs.writeFileSync(fxInit.statePath, baselinePayload, 'utf8');
    const rInitBase = runScript(['-PcRoot', fxInit.root, '-ThresholdCount', '100', '-Once']);
    assert.equal(rInitBase.status, 0, rInitBase.stdout + rInitBase.stderr);
    assert.match(rInitBase.stdout, /SKIP: below threshold \(/);
    assert.ok(fs.existsSync(fxInit.statePath), 'below-threshold pre-lock run must not delete existing baseline journal');
    assert.equal(fs.readFileSync(fxInit.statePath, 'utf8'), baselinePayload, 'below-threshold pre-lock run must not modify existing baseline journal');
    assert.deepEqual(fs.readdirSync(fxInit.boardDir).filter(f => f.endsWith('.tmp')), []);

    // 1b. Existing baseline + in-progress journal while lock is held: strictly read-only.
    fs.writeFileSync(fxInit.statePath, inProgressPayload, 'utf8');
    const rInitProg = runScript(['-PcRoot', fxInit.root, '-ThresholdCount', '100', '-Once']);
    assert.equal(rInitProg.status, 0, rInitProg.stdout + rInitProg.stderr);
    assert.match(rInitProg.stdout, /SKIP: below threshold \(/);
    assert.ok(fs.existsSync(fxInit.statePath), 'below-threshold pre-lock run must not delete in-progress journal');
    assert.equal(fs.readFileSync(fxInit.statePath, 'utf8'), inProgressPayload, 'below-threshold pre-lock run must not overwrite in-progress journal');
    assert.deepEqual(fs.readdirSync(fxInit.boardDir).filter(f => f.endsWith('.tmp')), []);
  } finally {
    fs.writeFileSync(initReleaseFile, 'go', 'utf8');
    await killTestChild(initHolder, 'SIGTERM', { label: 'below-threshold init lock holder' });
  }

  // 1c. Even with no lock held, pre-lock initial below-threshold exit stays strictly read-only.
  fs.writeFileSync(fxInit.statePath, baselinePayload, 'utf8');
  const rInitUnlocked = runScript(['-PcRoot', fxInit.root, '-ThresholdCount', '100', '-Once']);
  assert.equal(rInitUnlocked.status, 0, rInitUnlocked.stdout + rInitUnlocked.stderr);
  assert.match(rInitUnlocked.stdout, /SKIP: below threshold \(/);
  assert.equal(fs.readFileSync(fxInit.statePath, 'utf8'), baselinePayload, 'pre-lock below-threshold run must leave journal untouched before lock acquisition');

  // 2. Poll-recheck pre-lock below-threshold exit while another process holds the mirror lock:
  //    starts above threshold, holds once on queue\running, another writer packs the mirror while holding the lock,
  //    poll 2 sees below threshold before lock acquisition -> MUST leave existing journal untouched.
  const fxRecheck = makeFixture('below-threshold-locked-recheck', { commits: 3, blobBytes: 128 });
  const recheckLockPath = `${fxRecheck.mirror}.lock`;
  const recheckReadyFile = path.join(fxRecheck.root, 'lock_ready.txt');
  const recheckReleaseFile = path.join(fxRecheck.root, 'lock_release.txt');
  fs.writeFileSync(path.join(fxRecheck.queueRunning, 'busy.bat'), '@echo off\r\n', 'utf8');
  const recheckPayload = JSON.stringify({
    mirror: fxRecheck.mirror,
    afterCount: 2,
    afterSizeKiB: 1,
    recordedUtc: new Date().toISOString(),
  });
  fs.writeFileSync(fxRecheck.statePath, recheckPayload, 'utf8');

  const recheckCounter = path.join(fxRecheck.root, 'count_objects_calls.txt');
  const recheckGit = makeFakeGitWrapper('recheck-readonly', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const counterFile = ${JSON.stringify(recheckCounter)};
const args = process.argv.slice(2);
const cIdx = args.indexOf('-C');
const mirror = cIdx >= 0 ? args[cIdx + 1] : '';
if (args.includes('count-objects')) {
  let n = 0;
  try { n = Number(fs.readFileSync(counterFile, 'utf8').trim()) || 0; } catch {}
  n++;
  fs.writeFileSync(counterFile, String(n), 'utf8');
  if (n === 2) {
    const rep = spawnSync(realGit, ['-C', mirror, 'repack', '-d'], { stdio: 'inherit', windowsHide: true });
    if (rep.status !== 0) process.exit(rep.status === null ? 1 : rep.status);
  }
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const recheckHolderScript = [
    `$s = [IO.File]::Open(${JSON.stringify(recheckLockPath)}, 'OpenOrCreate', 'ReadWrite', 'None')`,
    `try {`,
    `  [IO.File]::WriteAllText(${JSON.stringify(recheckReadyFile)}, 'locked')`,
    `  $deadline = [DateTime]::UtcNow.AddSeconds(30)`,
    `  while (-not (Test-Path -LiteralPath ${JSON.stringify(recheckReleaseFile)}) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 50 }`,
    `} finally { $s.Dispose() }`,
  ].join('\n');

  const recheckHolder = spawn(shell, ['-NoProfile', '-Command', recheckHolderScript], {
    env: baseEnv,
    cwd: os.tmpdir(),
    stdio: 'ignore',
    windowsHide: true,
  });
  try {
    const deadline = Date.now() + 15000;
    while (!fs.existsSync(recheckReadyFile) && Date.now() < deadline) {
      await new Promise(resolve => setTimeout(resolve, 50));
    }
    assert.ok(fs.existsSync(recheckReadyFile), 'lock holder failed to acquire lock in time (recheck case)');

    const rRecheck = runScript(['-PcRoot', fxRecheck.root, '-ThresholdCount', '5', '-MaxTries', '1', '-PollSeconds', '1'], {
      PC_TEST_REPACK_GIT: recheckGit,
      PC_TEST_REPACK_SLEEP_MS: '50',
    });
    assert.equal(rRecheck.status, 0, rRecheck.stdout + rRecheck.stderr);
    assert.match(rRecheck.stdout, /HOLD: queue\\running busy/);
    assert.match(rRecheck.stdout, /SKIP: below threshold on recheck/);
    assert.ok(fs.existsSync(fxRecheck.statePath), 'poll-recheck below-threshold exit must not delete journal while lock is held');
    assert.equal(fs.readFileSync(fxRecheck.statePath, 'utf8'), recheckPayload, 'poll-recheck below-threshold exit must leave journal untouched');
    assert.deepEqual(fs.readdirSync(fxRecheck.boardDir).filter(f => f.endsWith('.tmp')), []);
  } finally {
    fs.writeFileSync(recheckReleaseFile, 'go', 'utf8');
    await killTestChild(recheckHolder, 'SIGTERM', { label: 'below-threshold recheck lock holder' });
  }

  // 3. Under-lock below-threshold exit DOES clear a stale unreachable baseline once the mirror writer lock is acquired.
  const fxUnderLock = makeFixture('below-threshold-under-lock-clear', { commits: 3, blobBytes: 128 });
  const stalePayload = JSON.stringify({
    mirror: fxUnderLock.mirror,
    afterCount: 2,
    afterSizeKiB: 1,
    recordedUtc: new Date().toISOString(),
  });
  fs.writeFileSync(fxUnderLock.statePath, stalePayload, 'utf8');
  const underLockCounter = path.join(fxUnderLock.root, 'count_objects_calls.txt');
  const underLockOwnerSeen = path.join(fxUnderLock.root, 'owner_seen.txt');
  const underLockGit = makeFakeGitWrapper('underlock-clear', `
'use strict';
const fs = require('node:fs');
const { spawnSync } = require('node:child_process');
const realGit = ${JSON.stringify(realGit)};
const counterFile = ${JSON.stringify(underLockCounter)};
const ownerSeenFile = ${JSON.stringify(underLockOwnerSeen)};
const args = process.argv.slice(2);
const cIdx = args.indexOf('-C');
const mirror = cIdx >= 0 ? args[cIdx + 1] : '';
if (args.includes('count-objects')) {
  let n = 0;
  try { n = Number(fs.readFileSync(counterFile, 'utf8').trim()) || 0; } catch {}
  n++;
  fs.writeFileSync(counterFile, String(n), 'utf8');
  if (n === 2) {
    const ownerPath = mirror + '.lock.owner';
    if (fs.existsSync(ownerPath) && fs.readFileSync(ownerPath, 'utf8').trim().length > 0) {
      fs.writeFileSync(ownerSeenFile, 'locked', 'utf8');
    }
    const rep = spawnSync(realGit, ['-C', mirror, 'repack', '-d'], { stdio: 'inherit', windowsHide: true });
    if (rep.status !== 0) process.exit(rep.status === null ? 1 : rep.status);
  }
}
const r = spawnSync(realGit, args, { stdio: 'inherit', windowsHide: true });
process.exit(r.status === null ? 1 : r.status);
`);

  const rUnderLock = runScript(['-PcRoot', fxUnderLock.root, '-ThresholdCount', '5', '-Once'], {
    PC_TEST_REPACK_GIT: underLockGit,
  });
  assert.equal(rUnderLock.status, 0, rUnderLock.stdout + rUnderLock.stderr);
  assert.match(rUnderLock.stdout, /SKIP: below threshold under lock/);
  assert.ok(fs.existsSync(underLockOwnerSeen), 'expected 2nd count-objects refresh to execute while mirror lock is held');
  assert.ok(!fs.existsSync(fxUnderLock.statePath), 'stale unreachable baseline should be cleared once under the mirror writer lock');

  console.log('PASS below-threshold pre-lock paths (initial + recheck) are strictly read-only under lock contention and under-lock clears stale baseline');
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
    testBoardPauseAndGpuSoloHolds();
    testWatchdogTripsOnBoardPauseAndGpuSolo();
    testRefreshUnderLockAndOwnerMetadata();
    testVerifyPackFailureLeavesLooseUntouched();
    testRecoveryJournalAtomicAndFailClosedBeforeGit();
    testUnreachableLooseLoopGuard();
    await testBelowThresholdPreLockIsStrictlyReadOnly();
    console.log('PASS: all 17 repack_relay_mirror fixture tests passed');
  } finally {
    if (isWin) clearReadOnlyTree(fixture);
    removeTestDir(fixture);
  }
}

main().catch(err => {
  console.error(err);
  process.exit(1);
});
