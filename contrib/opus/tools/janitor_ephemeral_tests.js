'use strict';
// Issue 3399 (Storage 5): isolated TEMP fixture tests for tools/pc/ephemeral.ps1,
// tools/pc/janitor_ephemeral.ps1, tools/pc/janitor.ps1 integration, and pc_ephemeral_lint.js.
// Runs ONLY on isolated TEMP fixtures with PC_RUNNER_TEST=1; never touches live voidsworn_test.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');

const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0']).status !== 0) {
  console.log('SKIP janitor_ephemeral_tests: PowerShell is unavailable');
  process.exit(0);
}

const repoRoot = path.resolve(__dirname, '../../..');
const tools = path.join(repoRoot, 'tools', 'pc');
const janitor = path.join(tools, 'janitor.ps1');
const ephemeralScript = path.join(tools, 'ephemeral.ps1');
const lintScript = path.join(__dirname, 'pc_ephemeral_lint.js');

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'j3399-'));
const temp = path.join(fixture, 'scratch');
fs.mkdirSync(temp, { recursive: true });

const baseEnv = {
  ...process.env,
  PC_RUNNER_TEST: '1',
  PC_RUN_TEMP: temp,
  PC_TEST_JANITOR_TEMP_BASE: fixture,
  PC_RUN_SCRATCH: '',
  PC_TEST_GIT: '',
  PC_TEST_SPACE_FREE_MB: String(40 * 1024),
  PC_TEST_COMMAND_LINES: 'fixture',
  GIT_AUTHOR_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'f@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture',
  GIT_COMMITTER_EMAIL: 'f@example.invalid',
};

function runRaw(exe, args, extra = {}) {
  return spawnSync(exe, args, {
    env: { ...baseEnv, ...extra },
    cwd: fixture,
    encoding: 'utf8',
    timeout: 180000,
    windowsHide: true,
  });
}

function run(exe, args, extra = {}) {
  const r = runRaw(exe, args, extra);
  assert.equal(r.status, 0, `${exe} ${args.join(' ')}: ${r.error ?? ''}\n${r.stderr}\n${r.stdout}`);
  return r.stdout;
}

const git = (...args) => run('git', ['-c', 'core.longpaths=true', ...args]).trim();
const ps = (script, args = [], extra = {}) =>
  run(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args], extra);
const psRaw = (script, args = [], extra = {}) =>
  runRaw(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args], extra);

function put(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
  return file;
}

function dateTree(file, time) {
  if (fs.lstatSync(file).isSymbolicLink()) return;
  if (fs.statSync(file).isDirectory()) {
    for (const leaf of fs.readdirSync(file)) dateTree(path.join(file, leaf), time);
  }
  fs.utimesSync(file, time, time);
}

const exists = p => fs.existsSync(p);
const decision = (log, target) => log.split(/\r?\n/).find(line => line.includes(target + ' (')) || '';
const resetAllowance = pc => put(path.join(pc, 'janitor.lock'), '0 00000000\n');
const enableEphemeralLive = pc => put(path.join(pc, 'ephemeral_cleanup_on.txt'), 'enabled by fixture\n');

function makePc(name) {
  const profile = path.join(fixture, name);
  const pc = path.join(profile, 'Downloads', 'voidsworn_test');
  fs.mkdirSync(pc, { recursive: true });
  fs.mkdirSync(path.join(pc, 'board'), { recursive: true });
  for (const q of ['queue', 'queue_b']) {
    for (const sub of ['running', 'done', 'failed', 'logs']) {
      fs.mkdirSync(path.join(pc, q, sub), { recursive: true });
    }
  }
  const codeSeed = path.join(fixture, `${name}-code`);
  const codeOrigin = path.join(fixture, `${name}-origin.git`);
  const mirror = path.join(pc, 'repo-mirror.git');
  git('init', '-q', '-b', 'main', codeSeed);
  put(path.join(codeSeed, 'README.md'), 'fixture\n');
  git('-C', codeSeed, 'add', '.');
  git('-C', codeSeed, 'commit', '-qm', 'init');
  git('clone', '-q', '--bare', codeSeed, codeOrigin);
  git('clone', '-q', '--mirror', codeOrigin, mirror);

  const relaySeed = path.join(fixture, `${name}-relay-seed`);
  const relayOrigin = path.join(fixture, `${name}-relay-origin.git`);
  const relay2Mirror = path.join(pc, 'relay2-mirror.git');
  git('init', '-q', '-b', 'main', relaySeed);
  put(path.join(relaySeed, 'init.txt'), 'init\n');
  git('-C', relaySeed, 'add', '.');
  git('-C', relaySeed, 'commit', '-qm', 'init');
  git('clone', '-q', '--bare', relaySeed, relayOrigin);
  git('clone', '-q', '--mirror', relayOrigin, relay2Mirror);

  const pcEnv = {
    USERPROFILE: profile,
    PC_TEST_MIRROR: mirror,
    PC_TEST_SOURCE: codeOrigin,
    PC_TEST_RELAY_SOURCE: relayOrigin,
    PC_TEST_RELAY2_SOURCE: relayOrigin,
  };
  return { profile, pc, mirror, relaySeed, relayOrigin, relay2Mirror, pcEnv };
}

function checkFactsAndHelperDefaults() {
  const facts = JSON.parse(fs.readFileSync(path.join(tools, 'facts.json'), 'utf8'));
  assert.equal(typeof facts.disk.ephemeralRoot, 'string');
  assert.equal(facts.disk.ephemeralRoot, '');
  assert.equal(facts.ephemeral.expiryMarginMinutes, 60);
  assert.equal(facts.ephemeral.failedHoldHours, 24);

  const { pc, pcEnv } = makePc('pc-defaults');
  const t0 = '2026-12-08T10:00:00Z';

  // (1) Default root under voidsworn_test\_ephemeral\<kind>\<run-id>\ and (2) Rebuildable defaults to false.
  const outDefault = ps(ephemeralScript, [
    'new', '-Kind', 'job_scratch', '-RunId', 'run_default', '-CeilingSeconds', '1800', '-NowUtc', t0,
  ], pcEnv).trim();
  const expectedDir = path.join(pc, '_ephemeral', 'job_scratch', 'run_default');
  assert.equal(path.resolve(outDefault), path.resolve(expectedDir));
  const mDefault = JSON.parse(fs.readFileSync(path.join(expectedDir, '.ephemeral.json'), 'utf8'));
  assert.equal(mDefault.rebuildable, false, 'Rebuildable must default to false even on job_scratch');
  assert.equal(mDefault.rebuildableKind, '');
  assert.equal(mDefault.ceilingSeconds, 1800);
  assert.equal(mDefault.marginSeconds, 3600);
  assert.equal(Date.parse(mDefault.expiresAtUtc), Date.parse(t0) + (1800 + 3600) * 1000);

  // (2) Only named Test-RebuildableOutputFile kinds may set -Rebuildable.
  for (const [kind, mapped] of [
    ['job_import_cache', 'job import cache'],
    ['export_staging', 'export staging'],
    ['job_scratch', 'job scratch'],
  ]) {
    const dir = ps(ephemeralScript, [
      'new', '-Kind', kind, '-RunId', `ok_${kind}`, '-CeilingSeconds', '600', '-Rebuildable', '-NowUtc', t0,
    ], pcEnv).trim();
    const meta = JSON.parse(fs.readFileSync(path.join(dir, '.ephemeral.json'), 'utf8'));
    assert.equal(meta.rebuildable, true);
    assert.equal(meta.rebuildableKind, mapped);
  }
  for (const badKind of ['renders', 'captures', 'takes', 'elevenlabs', 'custom_scratch']) {
    const r = psRaw(ephemeralScript, [
      'new', '-Kind', badKind, '-RunId', 'bad_r1', '-CeilingSeconds', '600', '-Rebuildable', '-NowUtc', t0,
    ], pcEnv);
    assert.notEqual(r.status, 0, `-Rebuildable must fail for ${badKind}`);
    assert.match(r.stdout + r.stderr, /Rebuildable is only allowed for named Test-RebuildableOutputFile kinds/);
    assert(!exists(path.join(pc, '_ephemeral', badKind, 'bad_r1')), `folder must not be created for ${badKind}`);
  }

  // Missing ceiling must fail (never a flat 4 h default).
  const noCeiling = psRaw(ephemeralScript, ['new', '-Kind', 'renders', '-RunId', 'no_ceil', '-NowUtc', t0], pcEnv);
  assert.notEqual(noCeiling.status, 0, 'missing CeilingSeconds must fail');
  assert.match(noCeiling.stdout + noCeiling.stderr, /CeilingSeconds must be a positive integer/);

  // Re-initializing an existing ephemeral folder must fail (cannot flip rebuildable=false to true).
  const reinit = psRaw(ephemeralScript, [
    'new', '-Kind', 'job_scratch', '-RunId', 'run_default', '-CeilingSeconds', '600', '-Rebuildable', '-NowUtc', t0,
  ], pcEnv);
  assert.notEqual(reinit.status, 0, 're-initializing an existing ephemeral folder must fail');

  // (1) Second SSD via facts.json disk.ephemeralRoot works in BOTH New-EphemeralDir and janitor.ps1.
  const ssd2Root = path.join(fixture, 'ssd2', '_ephemeral');
  const ssdFacts = put(path.join(fixture, 'ssd2-facts.json'), JSON.stringify({
    ...facts,
    disk: { ...facts.disk, ephemeralRoot: ssd2Root },
  }));
  const ssdEnv = { ...pcEnv, PC_TEST_EPHEMERAL_FACTS: ssdFacts };
  const ssdDir = ps(ephemeralScript, [
    'new', '-Kind', 'job_scratch', '-RunId', 'ssd_run1', '-CeilingSeconds', '600', '-MarginSeconds', '300',
    '-Rebuildable', '-NowUtc', t0,
  ], ssdEnv).trim();
  assert.equal(path.resolve(ssdDir), path.resolve(path.join(ssd2Root, 'job_scratch', 'ssd_run1')));
  put(path.join(ssdDir, 'mesh.glb'), 'rebuildable mesh');
  const ssdQueued = ps(ephemeralScript, [
    'new', '-Kind', 'job_scratch', '-RunId', 'ssd_queued', '-CeilingSeconds', '600', '-MarginSeconds', '300',
    '-Rebuildable', '-NowUtc', t0,
  ], ssdEnv).trim();
  put(path.join(ssdQueued, 'mesh.glb'), 'queued mesh');
  put(path.join(pc, 'queue', 'q_ssd.bat'), `rem uses job_scratch/ssd_queued\n`);
  dateTree(ssd2Root, new Date(Date.parse(t0) + 120 * 1000));
  enableEphemeralLive(pc);

  const ssdLog = ps(janitor, ['--low-space'], {
    ...ssdEnv,
    PC_TEST_JANITOR_NOW: '2026-12-08T10:30:00Z',
    PC_TEST_PROCESS_TREE: '[]',
  });
  assert(!exists(ssdDir), `second-SSD expired rebuildable dir should be removed\n${ssdLog}`);
  assert(exists(ssdQueued), `second-SSD queued dir must be kept\n${ssdLog}`);
  assert.match(decision(ssdLog, ssdQueued), /queue bat names this folder/);
  console.log('PASS #3399 (1)(2): default _ephemeral layout, facts.json disk.ephemeralRoot (second SSD), Rebuildable default false and Test-RebuildableOutputFile allowlist');
}

function checkOwnershipProcessTreeAndQueue() {
  const { pc, pcEnv } = makePc('pc-owner');
  const t0 = '2026-12-08T10:00:00Z';
  const tWatcher = '2026-12-08T08:00:00Z';
  const tBat = '2026-12-08T09:59:00Z';
  const tPs = '2026-12-08T10:00:00Z';
  const batPath = path.join(pc, 'queue', 'running', 'q_job3399.bat');
  put(batPath, '@echo off\r\necho running\r\n');
  put(path.join(pc, 'queue', 'logs', 'q_job3399.bat.status.json'), JSON.stringify({ status: 'running', attempt: 1 }));

  // Simulated tree: explorer (7000) -> watcher.bat (8000) -> cmd.exe q_job3399.bat (9000) -> powershell.exe ephemeral.ps1 (9001)
  const createTree = [
    { pid: 7000, parentPid: 0, name: 'explorer.exe', createdUtc: '2026-12-08T07:00:00Z', line: 'explorer.exe' },
    { pid: 8000, parentPid: 7000, name: 'cmd.exe', createdUtc: tWatcher, line: 'cmd.exe /c watcher.bat' },
    { pid: 9000, parentPid: 8000, name: 'cmd.exe', createdUtc: tBat, line: `cmd.exe /c "${batPath}"` },
    { pid: 9001, parentPid: 9000, name: 'powershell.exe', createdUtc: tPs, line: `powershell.exe -File "${ephemeralScript}" new` },
  ];
  const dir = ps(ephemeralScript, [
    'new', '-Kind', 'job_scratch', '-RunId', 'tree_r1', '-CeilingSeconds', '600', '-MarginSeconds', '300',
    '-Rebuildable', '-NowUtc', t0,
  ], { ...pcEnv, PC_TEST_PROCESS_TREE: JSON.stringify(createTree), PC_TEST_START_PID: '9001' }).trim();
  put(path.join(dir, 'hull.glb'), 'rebuildable hull');
  dateTree(dir, new Date(Date.parse(t0) + 60 * 1000));

  const meta = JSON.parse(fs.readFileSync(path.join(dir, '.ephemeral.json'), 'utf8'));
  assert.equal(meta.launcherPid > 0, true);
  assert.equal(meta.ownerProcess.pid, 9000, 'owner must be parent cmd.exe, never the short-lived powershell launcher');
  assert.equal(meta.ownerProcess.name, 'cmd.exe');
  assert(!meta.processTreeRoots.some(r => r.pid === 9001), 'short-lived ephemeral.ps1 launcher must not be a root');
  assert(!meta.processTreeRoots.some(r => r.pid === 8000), 'watcher.bat must not be a root');
  assert.equal(meta.queueDir, 'queue');
  assert.equal(meta.queueName, 'q_job3399.bat');

  const afterExpiry = '2026-12-08T12:00:00Z';
  enableEphemeralLive(pc);

  // Case 3a: Short-lived PowerShell (9001) exited, queue entry still running -> KEPT.
  const treeBatAlive = createTree.filter(p => p.pid !== 9001);
  let log = ps(janitor, ['--low-space'], {
    ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: JSON.stringify(treeBatAlive),
  });
  assert(exists(dir), `must keep while queue entry is running\n${log}`);
  assert.match(decision(log, dir), /queue entry is still running/);

  // Move queue entry to done, but parent cmd.exe (9000) is STILL ALIVE -> KEPT by process tree!
  fs.renameSync(batPath, path.join(pc, 'queue', 'done', 'q_job3399.bat'));
  put(path.join(pc, 'queue', 'logs', 'q_job3399.bat.status.json'), JSON.stringify({ status: 'done', attempt: 1, exit: 0 }));
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: JSON.stringify(treeBatAlive),
  });
  assert(exists(dir), `must keep while parent cmd.exe is alive\n${log}`);
  assert.match(decision(log, dir), /owning job process is still running \(PID 9000 cmd\.exe\)/, log);

  // Case 3b: Both launcher (9001) and parent cmd.exe (9000) exited, but child godot.exe (9002, parentPid 9000) is STILL ALIVE -> KEPT!
  const treeOrphanChild = [
    ...createTree.filter(p => p.pid < 9000),
    { pid: 9002, parentPid: 9000, name: 'godot.exe', createdUtc: '2026-12-08T10:02:00Z', line: 'godot.exe --headless' },
  ];
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: JSON.stringify(treeOrphanChild),
  });
  assert(exists(dir), `must keep while descendant godot.exe is alive\n${log}`);
  assert.match(decision(log, dir), /job process tree still has a live descendant \(PID 9002 godot\.exe/, log);

  // Case 3e: Unreadable process list -> fail closed, KEPT!
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_LIST_UNREADABLE: '1',
  });
  assert(exists(dir), `must keep when process list is unreadable\n${log}`);
  assert.match(decision(log, dir), /running processes could not be checked/, log);

  // Case 3d: PID 9000 reused by an unrelated later process (different start time) and queue entry done -> REMOVED!
  const treeReusedPid = [
    ...createTree.filter(p => p.pid < 9000),
    { pid: 9000, parentPid: 7000, name: 'notepad.exe', createdUtc: '2026-12-08T11:30:00Z', line: 'notepad.exe' },
  ];
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: JSON.stringify(treeReusedPid),
  });
  assert(!exists(dir), `should remove once queue entry is done and job tree is gone (even if PID was reused)\n${log}`);
  assert.match(decision(log, dir), /^ephemeral removed:/, log);

  // Real live Windows process-tree probe: parent cmd.exe invokes short-lived powershell.exe ephemeral.ps1,
  // powershell.exe exits while cmd.exe stays alive; real CIM table keeps the folder until cmd.exe exits.
  if (process.platform === 'win32') {
    const outPathFile = path.join(fixture, 'live-ephem-path.txt');
    const stopFlag = path.join(fixture, 'live-cmd-stop.txt');
    const liveBat = put(path.join(fixture, 'live_parent.bat'), [
      '@echo off',
      `for /f "usebackq delims=" %%D in (\`powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${ephemeralScript}" new -Kind job_scratch -RunId live_cmd_r1 -CeilingSeconds 600 -MarginSeconds 300 -Rebuildable -NowUtc ${t0}\`) do echo %%D>"${outPathFile}"`,
      ':wait',
      `if exist "${stopFlag}" exit /b 0`,
      'ping -n 2 127.0.0.1 >nul',
      'goto wait',
    ].join('\r\n') + '\r\n');
    const liveSpawnEnv = { ...baseEnv, ...pcEnv };
    delete liveSpawnEnv.PC_TEST_COMMAND_LINES;
    delete liveSpawnEnv.PC_TEST_PROCESS_TREE;
    const child = spawn(process.env.ComSpec || 'cmd.exe', ['/d', '/c', liveBat], {
      env: liveSpawnEnv,
      cwd: fixture,
      windowsHide: true,
      stdio: 'ignore',
    });
    try {
      const deadline = Date.now() + 60000;
      while (!exists(outPathFile) && Date.now() < deadline) {
        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
      }
      assert(exists(outPathFile), 'live cmd.exe bat did not write ephemeral path within 60 s');
      const liveDir = fs.readFileSync(outPathFile, 'utf8').trim();
      put(path.join(liveDir, 'live.glb'), 'rebuildable');
      dateTree(liveDir, new Date(Date.parse(t0) + 60 * 1000));
      const liveMeta = JSON.parse(fs.readFileSync(path.join(liveDir, '.ephemeral.json'), 'utf8'));
      assert.equal(liveMeta.ownerProcess.pid, child.pid, 'real cmd.exe PID must be recorded as ownerProcess');
      assert.notEqual(liveMeta.launcherPid, child.pid, 'short-lived powershell launcher PID differs from cmd.exe PID');

      // Run janitor WITHOUT PC_TEST_PROCESS_TREE or PC_TEST_COMMAND_LINES so it queries real Win32_Process!
      const liveEnv = { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry };
      const realEnv = { ...baseEnv, ...liveEnv };
      delete realEnv.PC_TEST_COMMAND_LINES;
      resetAllowance(pc);
      const rReal = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', janitor, '--low-space'], {
        env: realEnv,
        cwd: fixture,
        encoding: 'utf8',
        timeout: 180000,
        windowsHide: true,
      });
      assert.equal(rReal.status, 0, rReal.stderr + rReal.stdout);
      assert(exists(liveDir), `real live cmd.exe must keep ephemeral dir after launcher powershell exited\n${rReal.stdout}`);
      assert.match(decision(rReal.stdout, liveDir), new RegExp(`owning job process is still running \\(PID ${child.pid} cmd\\.exe\\)`), rReal.stdout);

      // Stop cmd.exe and verify janitor now removes it.
      put(stopFlag, 'stop\n');
      const exitDeadline = Date.now() + 15000;
      while (child.exitCode === null && Date.now() < exitDeadline) {
        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
      }
      if (child.exitCode === null) {
        spawnSync('taskkill', ['/pid', String(child.pid), '/T', '/F'], { windowsHide: true });
      }
      // Wait briefly for OS to reap the process.
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 300);
      resetAllowance(pc);
      const rAfter = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', janitor, '--low-space'], {
        env: realEnv,
        cwd: fixture,
        encoding: 'utf8',
        timeout: 180000,
        windowsHide: true,
      });
      assert.equal(rAfter.status, 0, rAfter.stderr + rAfter.stdout);
      assert(!exists(liveDir), `after cmd.exe exited, expired rebuildable dir should be removed\n${rAfter.stdout}`);
    } finally {
      if (child.exitCode === null) {
        try { spawnSync('taskkill', ['/pid', String(child.pid), '/T', '/F'], { windowsHide: true }); } catch { }
      }
    }
  }
  console.log('PASS #3399 (3): ownership follows live queue entry and job process tree (never only short-lived launcher)');
}

function checkExpiryAndFailedHold() {
  const { pc, pcEnv } = makePc('pc-expiry');
  const t0 = '2026-12-08T10:00:00Z';
  const deadTree = '[]';

  // Batch creation and Complete-EphemeralDir calls into one PowerShell invocation for speed.
  const expJson = psBatch(`
$r = @{}
$r.longDir = (New-EphemeralDir -Kind job_scratch -RunId long_6h -CeilingSeconds 21600 -MarginSeconds 3600 -Rebuildable -NowUtc '${t0}').Path
$r.shortDir = (New-EphemeralDir -Kind job_import_cache -RunId short_10m -CeilingSeconds 600 -MarginSeconds 900 -Rebuildable -NowUtc '${t0}').Path
$r.failRebuildDir = (New-EphemeralDir -Kind export_staging -RunId fail_export -CeilingSeconds 600 -MarginSeconds 600 -Rebuildable -NowUtc '${t0}').Path
$null = Complete-EphemeralDir -Path $r.failRebuildDir -ExitCode 1 -NowUtc '2026-12-08T10:05:00Z'
$r.failQueueDir = (New-EphemeralDir -Kind job_scratch -RunId fail_queue -CeilingSeconds 600 -MarginSeconds 600 -Rebuildable -QueueEntry 'queue/q_fail3399.bat' -NowUtc '${t0}').Path
$r.failUniqueDir = (New-EphemeralDir -Kind renders -RunId fail_unique -CeilingSeconds 600 -MarginSeconds 600 -NowUtc '${t0}').Path
$null = Complete-EphemeralDir -Path $r.failUniqueDir -ExitCode 2 -NowUtc '2026-12-08T10:05:00Z'
$r | ConvertTo-Json -Compress
`, { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree }).trim();
  const { longDir, shortDir, failRebuildDir, failQueueDir, failUniqueDir } = JSON.parse(expJson);
  put(path.join(longDir, 'bake.glb'), 'big bake');
  put(path.join(shortDir, 'imported/ship.ctex'), 'import cache');
  put(path.join(failRebuildDir, 'Voidsworn.pck'), 'staged pack');
  assert(exists(path.join(failRebuildDir, '.voidsworn-run-failed')), 'failed run must write .voidsworn-run-failed');
  put(path.join(failQueueDir, 'bakes/a_normal.png'), 'bake map');
  const failedBat = put(path.join(pc, 'queue', 'failed', 'q_fail3399.bat'), '@echo off\r\nexit /b 1\r\n');
  const failedStatus = put(path.join(pc, 'queue', 'logs', 'q_fail3399.bat.status.json'), JSON.stringify({ status: 'failed', attempt: 1, exit: 1 }));
  put(path.join(failUniqueDir, 'unique_frame.png'), 'unique failed frame');

  const written = new Date('2026-12-08T10:05:00Z');
  for (const d of [longDir, shortDir, failRebuildDir, failQueueDir, failUniqueDir]) dateTree(d, written);
  fs.utimesSync(failedBat, written, written);
  fs.utimesSync(failedStatus, written, written);
  enableEphemeralLive(pc);

  // At +20 min (10:20Z): shortDir not yet expired (10:25Z), longDir not expired -> ALL kept.
  resetAllowance(pc);
  let log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: '2026-12-08T10:20:00Z', PC_TEST_PROCESS_TREE: deadTree });
  assert(exists(shortDir), `shortDir must stay before 10:25Z\n${log}`);
  assert.match(decision(log, shortDir), /before job expiry \(ceiling 600 s \+ margin 900 s/, log);

  // At +30 min (10:30Z, well under 4 h!): shortDir REMOVED, longDir KEPT, failed runs KEPT (24 h hold).
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: '2026-12-08T10:30:00Z', PC_TEST_PROCESS_TREE: deadTree });
  assert(!exists(shortDir), `shortDir must be removed at +30m (proves not flat 4 h)\n${log}`);
  assert(exists(longDir), `longDir must stay at +30m\n${log}`);
  assert(exists(failRebuildDir), `failRebuildDir must stay under 24 h hold\n${log}`);
  assert(exists(failQueueDir), `failQueueDir must stay under 24 h hold\n${log}`);
  assert.match(decision(log, failRebuildDir), /failed run held for 24 hours per RULEBOOK 3\.3/, log);
  assert.match(decision(log, failQueueDir), /failed run held for 24 hours per RULEBOOK 3\.3/, log);

  // At +5 h (15:00Z, PAST a flat 4 h!): longDir STILL KEPT (expires 17:00Z!), failed runs STILL KEPT.
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: '2026-12-08T15:00:00Z', PC_TEST_PROCESS_TREE: deadTree });
  assert(exists(longDir), `longDir must stay at +5 h (past 4 h, before 7 h ceiling+margin)\n${log}`);
  assert.match(decision(log, longDir), /before job expiry \(ceiling 21600 s \+ margin 3600 s/, log);
  assert(exists(failRebuildDir), `failRebuildDir must stay at +5 h\n${log}`);

  // At +7 h 10 m (17:10Z): longDir REMOVED; failed runs STILL KEPT (< 24 h).
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: '2026-12-08T17:10:00Z', PC_TEST_PROCESS_TREE: deadTree });
  assert(!exists(longDir), `longDir must be removed past 7 h ceiling+margin\n${log}`);
  assert(exists(failRebuildDir), `failRebuildDir must stay at +7 h (< 24 h hold)\n${log}`);
  assert(exists(failQueueDir), `failQueueDir must stay at +7 h (< 24 h hold)\n${log}`);

  // At +25 h (2026-12-09T11:05Z): rebuildable failed runs REMOVED; unique failed run STILL KEPT (no relay)!
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: '2026-12-09T11:05:00Z', PC_TEST_PROCESS_TREE: deadTree });
  assert(!exists(failRebuildDir), `failRebuildDir should be removed after 24 h hold\n${log}`);
  assert(!exists(failQueueDir), `failQueueDir should be removed after 24 h hold\n${log}`);
  assert(exists(failUniqueDir), `failUniqueDir has unique output and must stay even past 24 h hold\n${log}`);
  assert.match(decision(log, failUniqueDir), /unique output\(s\) have no confirmed relay receipt/);
  console.log('PASS #3399 (4)(5): expiry uses job ceiling + margin (never flat 4 h) and failed runs obey RULEBOOK 3.3 24 h hold');
}

function psBatch(code, extra = {}) {
  const script = put(path.join(fixture, `batch-${Date.now()}-${Math.random().toString(16).slice(2)}.ps1`),
    `$ErrorActionPreference = 'Stop'\n. '${ephemeralScript.replace(/'/g, "''")}'\n${code}\n`);
  return ps(script, [], extra);
}

function checkUniqueRelaySafetyAndDryRun() {
  const { pc, relaySeed, relayOrigin, relay2Mirror, pcEnv } = makePc('pc-safety');
  const t0 = '2026-12-08T10:00:00Z';
  const written = new Date('2026-12-08T10:05:00Z');
  const afterExpiry = '2026-12-08T14:00:00Z';
  const deadTree = '[]';

  // Batch all New-EphemeralDir calls into one PowerShell invocation for speed.
  const specs = [
    ['uniqueUnrelayed', 'renders', 'u_none', false],
    ['uniqueBadBytes', 'renders', 'u_bad', false],
    ['uniqueConfirmed', 'renders', 'u_ok', false],
    ['mixedScratch', 'job_scratch', 'mixed_unique', true],
    ['tampered', 'renders', 'tampered_rb', false],
    ['keptByList', 'job_scratch', 'on_keep_list', true],
    ['paidTakes', 'job_scratch', 'paid_takes', true],
    ['linkedInside', 'job_scratch', 'has_link', true],
    ['nestedGit', 'job_scratch', 'has_git', true],
    ['pureRebuild', 'job_scratch', 'pure_ok', true],
  ];
  const createdJson = psBatch(
    '$res = @{}\n' +
    specs.map(([key, kind, runId, rb]) =>
      `$res['${key}'] = (New-EphemeralDir -Kind '${kind}' -RunId '${runId}' -CeilingSeconds 600 -MarginSeconds 300 -NowUtc '${t0}'${rb ? ' -Rebuildable' : ''}).Path`
    ).join('\n') +
    '\n$res | ConvertTo-Json -Compress',
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  const {
    uniqueUnrelayed, uniqueBadBytes, uniqueConfirmed, mixedScratch, tampered,
    keptByList, paidTakes, linkedInside, nestedGit, pureRebuild,
  } = JSON.parse(createdJson);

  // 1. Unique output with NO relay receipt -> KEPT.
  put(path.join(uniqueUnrelayed, 'shot.png'), 'only local pixels');

  // 2. Unique output with relay receipt but MISMATCHED bytes -> KEPT.
  put(path.join(uniqueBadBytes, 'shot.png'), 'edited local pixels');
  put(path.join(uniqueBadBytes, 'relay_receipt.txt'), 'relay2/pc-out-ephem3399 u_bad\n');

  // 3. Unique output with relay receipt confirmed on origin -> REMOVED (and reported in dry run).
  put(path.join(uniqueConfirmed, 'shot.png'), 'exact relayed pixels');
  put(path.join(uniqueConfirmed, 'sub/report.json'), '{"ok":true}\n');
  put(path.join(uniqueConfirmed, 'relay_receipt.txt'), 'relay2/pc-out-ephem3399 u_ok\n');

  // Publish u_ok (exact) and u_bad (different bytes) to relay2 origin + mirror.
  git('-C', relaySeed, 'checkout', '-qb', 'pc-out-ephem3399');
  put(path.join(relaySeed, 'u_ok/shot.png'), 'exact relayed pixels');
  put(path.join(relaySeed, 'u_ok/sub/report.json'), '{"ok":true}\n');
  put(path.join(relaySeed, 'u_bad/shot.png'), 'original relayed pixels');
  git('-C', relaySeed, 'add', '.');
  git('-C', relaySeed, 'commit', '-qm', 'relay ephem3399');
  git('-C', relaySeed, 'push', '-q', relayOrigin, 'pc-out-ephem3399');
  git('--git-dir', relay2Mirror, 'fetch', '-q', relayOrigin, 'refs/heads/pc-out-ephem3399:refs/heads/pc-out-ephem3399');

  // 4. Rebuildable job_scratch with a hidden non-rebuildable file (script.gd) -> KEPT as unique!
  put(path.join(mixedScratch, 'hull.glb'), 'rebuildable glb');
  put(path.join(mixedScratch, 'script.gd'), 'extends Node\n');

  // 5. Rebuildable job_scratch with tampered invalid kind in manifest -> KEPT!
  put(path.join(tampered, 'hull.glb'), 'glb');
  const tMetaPath = path.join(tampered, '.ephemeral.json');
  const tMeta = JSON.parse(fs.readFileSync(tMetaPath, 'utf8'));
  tMeta.rebuildable = true;
  tMeta.rebuildableKind = 'job scratch';
  fs.writeFileSync(tMetaPath, JSON.stringify(tMeta, null, 2));

  // 6. Keep list protects an expired rebuildable folder.
  put(path.join(keptByList, 'hull.glb'), 'keep me');
  put(path.join(pc, 'janitor_keep.txt'), keptByList + '\n');

  // 7. ElevenLabs take folder (receipts.jsonl + manifest.jsonl) NEVER touched even if rebuildable or relayed!
  put(path.join(paidTakes, 'sub/receipts.jsonl'), '{"cost":1}\n');
  put(path.join(paidTakes, 'sub/manifest.jsonl'), '{"take":1}\n');
  put(path.join(paidTakes, 'sub/take.wav'), 'RIFF');

  // 8. Linked path inside an ephemeral folder NEVER touched, target untouched!
  const outsideTarget = path.join(fixture, 'precious-target');
  const preciousFile = put(path.join(outsideTarget, 'keep.txt'), 'precious outside data');
  put(path.join(linkedInside, 'hull.glb'), 'glb');
  fs.symlinkSync(outsideTarget, path.join(linkedInside, 'linked_sub'), process.platform === 'win32' ? 'junction' : 'dir');

  // 9. Linked <run-id> folder itself NEVER entered!
  const linkedRunTarget = path.join(fixture, 'linked-run-target');
  put(path.join(linkedRunTarget, 'stay.txt'), 'stay');
  const linkedRun = path.join(pc, '_ephemeral', 'job_scratch', 'linked_run');
  fs.symlinkSync(linkedRunTarget, linkedRun, process.platform === 'win32' ? 'junction' : 'dir');

  // 10. Nested .git metadata NEVER removed!
  put(path.join(nestedGit, '.git/HEAD'), 'ref: refs/heads/main\n');

  // 11. Pure rebuildable job_scratch (valid files only) -> REMOVED!
  put(path.join(pureRebuild, 'hull.glb'), 'rebuildable hull');
  put(path.join(pureRebuild, 'bakes/ship_albedo.png'), 'rebuildable bake');

  for (const d of [uniqueUnrelayed, uniqueBadBytes, uniqueConfirmed, mixedScratch, tampered, keptByList, paidTakes, linkedInside, nestedGit, pureRebuild]) {
    dateTree(d, written);
  }

  // Dry run reports every ephemeral folder (would remove / would keep) and deletes NOTHING.
  const dry = ps(janitor, ['--dry-run'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
  assert.match(decision(dry, uniqueConfirmed), /^ephemeral would remove: .*unique output\(s\) confirmed on relay2\/pc-out-ephem3399\/u_ok/, dry);
  assert.match(decision(dry, pureRebuild), /^ephemeral would remove: .*rebuildable \(job scratch\)/, dry);
  assert.match(decision(dry, uniqueUnrelayed), /^ephemeral would keep: .*unique output\(s\) have no confirmed relay receipt/, dry);
  assert.match(decision(dry, uniqueBadBytes), /^ephemeral would keep: .*unique output not proven on confirmed relay: shot\.png/, dry);
  assert.match(decision(dry, mixedScratch), /^ephemeral would keep: .*unique output\(s\) have no confirmed relay receipt \(first: script\.gd\)/, dry);
  assert.match(decision(dry, tampered), /^ephemeral would keep: .*rebuildable flag is not allowed for kind 'renders'/, dry);
  assert.match(decision(dry, keptByList), /^ephemeral would keep: .*on the Board keep list/, dry);
  assert.match(decision(dry, paidTakes), /^ephemeral would keep: .*ElevenLabs take folder is kept/, dry);
  assert.match(decision(dry, linkedInside), /^ephemeral would keep: .*linked path in ephemeral folder/, dry);
  assert.match(decision(dry, linkedRun), /^ephemeral would keep: .*a linked folder is never entered/, dry);
  assert.match(decision(dry, nestedGit), /^ephemeral would keep: .*nested Git metadata in ephemeral folder/, dry);
  assert.match(dry, /cleanup would be freed - ephemeral -/, dry);
  for (const d of [uniqueConfirmed, pureRebuild, uniqueUnrelayed, uniqueBadBytes, mixedScratch, tampered, keptByList, paidTakes, linkedInside, nestedGit]) {
    assert(exists(d), `dry run must not remove ${d}`);
  }

  // Live run WITHOUT ephemeral_cleanup_on.txt stays report-only: reports every folder and deletes NOTHING.
  resetAllowance(pc);
  const reportOnly = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
  assert.match(decision(reportOnly, uniqueConfirmed), /^ephemeral report only \(would remove; switched off until ephemeral_cleanup_on\.txt exists\):/, reportOnly);
  assert.match(decision(reportOnly, pureRebuild), /^ephemeral report only \(would remove; switched off until ephemeral_cleanup_on\.txt exists\):/, reportOnly);
  assert.match(decision(reportOnly, uniqueUnrelayed), /^ephemeral report only \(would keep\):/, reportOnly);
  assert(!/cleanup freed - ephemeral - [1-9]/.test(reportOnly), `report-only live run must not report freed ephemeral bytes:\n${reportOnly}`);
  for (const d of [uniqueConfirmed, pureRebuild, uniqueUnrelayed, uniqueBadBytes, mixedScratch, tampered, keptByList, paidTakes, linkedInside, nestedGit]) {
    assert(exists(d), `report-only live run without switch must not remove ${d}`);
  }

  // Live run WITH ephemeral_cleanup_on.txt removes ONLY uniqueConfirmed and pureRebuild; keeps everything else intact!
  enableEphemeralLive(pc);
  resetAllowance(pc);
  const live = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
  assert(!exists(uniqueConfirmed), `confirmed relayed unique output should be removed\n${live}`);
  assert(!exists(pureRebuild), `pure rebuildable ephemeral folder should be removed\n${live}`);
  assert.match(decision(live, uniqueConfirmed), /^ephemeral removed:/);
  assert.match(decision(live, pureRebuild), /^ephemeral removed:/);
  assert.match(live, /cleanup freed - ephemeral -/);
  for (const kept of [uniqueUnrelayed, uniqueBadBytes, mixedScratch, tampered, keptByList, paidTakes, linkedInside, linkedRun, nestedGit]) {
    assert(exists(kept), `must keep ${kept}\n${live}`);
  }
  assert.equal(fs.readFileSync(preciousFile, 'utf8'), 'precious outside data', 'link target must never be touched');
  assert.equal(fs.readFileSync(path.join(linkedRunTarget, 'stay.txt'), 'utf8'), 'stay', 'linked run target must never be touched');
  console.log('PASS #3399 (6): unique relay proof, links, keep list, ElevenLabs takes, nested git, report-only default, and dry-run reporting');
}

function checkSingleInventoryRaceAndClaimLock() {
  const { pc, relaySeed, relayOrigin, relay2Mirror, pcEnv } = makePc('pc-race');
  const t0 = '2026-12-08T10:00:00Z';
  const written = new Date('2026-12-08T10:05:00Z');
  const afterExpiry = '2026-12-08T14:00:00Z';
  const deadTree = '[]';
  enableEphemeralLive(pc);

  const createdJson = psBatch(`
$r = @{}
$r.relayRace = (New-EphemeralDir -Kind renders -RunId race_relay -CeilingSeconds 600 -MarginSeconds 300 -NowUtc '${t0}').Path
$r | ConvertTo-Json -Compress
`, { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree }).trim();
  const { relayRace } = JSON.parse(createdJson);

  // Confirm initial files for relayRace and tamperRace2 on relay2 origin + mirror.
  put(path.join(relayRace, 'shot.png'), 'exact relayed pixels');
  put(path.join(relayRace, 'relay_receipt.txt'), 'relay2/pc-out-ephem3399race race_relay\n');

  git('-C', relaySeed, 'checkout', '-qb', 'pc-out-ephem3399race');
  put(path.join(relaySeed, 'race_relay/shot.png'), 'exact relayed pixels');
  put(path.join(relaySeed, 'race_tamper/shot.png'), 'exact relayed pixels');
  git('-C', relaySeed, 'add', '.');
  git('-C', relaySeed, 'commit', '-qm', 'relay ephem3399 race');
  git('-C', relaySeed, 'push', '-q', relayOrigin, 'pc-out-ephem3399race');
  git('--git-dir', relay2Mirror, 'fetch', '-q', relayOrigin, 'refs/heads/pc-out-ephem3399race:refs/heads/pc-out-ephem3399race');

  // Leftover interrupted quarantine folder must never be auto-swept.
  const orphanQuarantine = path.join(pc, '_ephemeral', 'job_scratch', '.removing-orphan-1234');
  put(path.join(orphanQuarantine, 'keep.bin'), 'interrupted');

  for (const d of [relayRace, orphanQuarantine]) dateTree(d, written);

  // R1 (run 2 item 3): insert a unique file right after inventory on a relay-confirmed folder.
  // The late file AND the whole folder must survive, restored cleanly with "unlisted file" reported.
  resetAllowance(pc);
  let log = ps(janitor, ['--low-space'], {
    ...pcEnv,
    PC_TEST_JANITOR_NOW: afterExpiry,
    PC_TEST_PROCESS_TREE: deadTree,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_TARGET: relayRace,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_FILE: 'late_clip.png',
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_CONTENT: 'brand new unique clip',
  });
  assert(exists(relayRace), `relayRace folder must survive when late unique file appears after inventory\n${log}`);
  assert(exists(path.join(relayRace, 'late_clip.png')), `late unique file must survive\n${log}`);
  assert.equal(fs.readFileSync(path.join(relayRace, 'late_clip.png'), 'utf8'), 'brand new unique clip');
  assert.equal(fs.readFileSync(path.join(relayRace, 'shot.png'), 'utf8'), 'exact relayed pixels');
  assert.match(decision(log, relayRace), /^ephemeral kept: .*unlisted file in ephemeral folder: late_clip\.png/, log);
  const rendersEntries = fs.readdirSync(path.join(pc, '_ephemeral', 'renders'));
  assert(!rendersEntries.some(n => n.startsWith('.removing-')), `no quarantine dir may remain after restore: ${rendersEntries.join(', ')}`);
  assert(exists(orphanQuarantine), `interrupted quarantine must never be auto-swept\n${log}`);
  assert.match(decision(log, orphanQuarantine), /interrupted removal quarantine left for inspection/, log);

  // R2: insert a nested unique file inside a brand-new subdir after inventory on a rebuildable folder.
  // Note: nestedRace was already removed in R1? No, create a fresh one so R1 did not touch it!
  const nestedRace2 = psBatch(
    `(New-EphemeralDir -Kind job_scratch -RunId race_nested2 -CeilingSeconds 600 -MarginSeconds 300 -Rebuildable -NowUtc '${t0}').Path`,
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  put(path.join(nestedRace2, 'hull.glb'), 'rebuildable hull');
  dateTree(nestedRace2, written);
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv,
    PC_TEST_JANITOR_NOW: afterExpiry,
    PC_TEST_PROCESS_TREE: deadTree,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_TARGET: nestedRace2,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_FILE: 'late_sub/late_receipt.txt',
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_CONTENT: 'late nested receipt',
  });
  assert(exists(nestedRace2), `nestedRace2 must survive when nested unlisted file appears\n${log}`);
  assert.equal(fs.readFileSync(path.join(nestedRace2, 'late_sub/late_receipt.txt'), 'utf8'), 'late nested receipt');
  assert.match(decision(log, nestedRace2), /^ephemeral kept: .*unlisted file in ephemeral folder: late_sub\/late_receipt\.txt/, log);

  // R3: same-size, same-mtime content tampering after inventory on a relay-confirmed folder must keep it.
  const tamperRace2 = psBatch(
    `(New-EphemeralDir -Kind renders -RunId race_tamper2 -CeilingSeconds 600 -MarginSeconds 300 -NowUtc '${t0}').Path`,
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  put(path.join(tamperRace2, 'shot.png'), 'exact relayed pixels');
  put(path.join(tamperRace2, 'relay_receipt.txt'), 'relay2/pc-out-ephem3399race race_tamper\n');
  dateTree(tamperRace2, written);
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv,
    PC_TEST_JANITOR_NOW: afterExpiry,
    PC_TEST_PROCESS_TREE: deadTree,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_TARGET: tamperRace2,
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_FILE: 'shot.png',
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_CONTENT: 'TAMPERED_SAME_LEN_20',
    PC_TEST_EPHEMERAL_AFTER_INVENTORY_PRESERVE_MTIME: '1',
  });
  assert(exists(tamperRace2), `tamperRace2 must survive when inventoried bytes change with same size+mtime\n${log}`);
  assert.equal(fs.readFileSync(path.join(tamperRace2, 'shot.png'), 'utf8'), 'TAMPERED_SAME_LEN_20');
  assert.match(decision(log, tamperRace2), /^ephemeral kept: .*ephemeral file changed after inventory: shot\.png/, log);

  // R3b: late nested file slips in right before detach-to-quarantine; post-detach check must reject it
  // and cleanly restore the quarantined folder back to its original path with zero leftover .removing-* dirs.
  const detachRace = psBatch(
    `(New-EphemeralDir -Kind job_scratch -RunId race_detach -CeilingSeconds 600 -MarginSeconds 300 -Rebuildable -NowUtc '${t0}').Path`,
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  put(path.join(detachRace, 'hull.glb'), 'rebuildable hull');
  dateTree(detachRace, written);
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], {
    ...pcEnv,
    PC_TEST_JANITOR_NOW: afterExpiry,
    PC_TEST_PROCESS_TREE: deadTree,
    PC_TEST_EPHEMERAL_BEFORE_DETACH_TARGET: detachRace,
    PC_TEST_EPHEMERAL_BEFORE_DETACH_FILE: 'late_dir/late_frame.png',
  });
  assert(exists(detachRace), `detachRace must be restored cleanly when unlisted file appears before detach\n${log}`);
  assert.equal(fs.readFileSync(path.join(detachRace, 'late_dir/late_frame.png'), 'utf8'), 'late pre-detach unique file');
  assert.match(decision(log, detachRace), /^ephemeral kept: .*unlisted file in ephemeral folder: late_dir\/late_frame\.png/, log);
  const scratchEntries = fs.readdirSync(path.join(pc, '_ephemeral', 'job_scratch'));
  assert(!scratchEntries.some(n => n.startsWith('.removing-race_detach-')), `restored quarantine dir must be gone: ${scratchEntries.join(', ')}`);

  // R4: writer-shared claim lock (Open-EphemeralLock) held by another process keeps the folder,
  // and releasing the claim lets the next live pass remove it cleanly.
  const claimDir = psBatch(
    `(New-EphemeralDir -Kind job_scratch -RunId claim_held_r2 -CeilingSeconds 600 -MarginSeconds 300 -Rebuildable -NowUtc '${t0}').Path`,
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  put(path.join(claimDir, 'hull.glb'), 'held by claim');
  dateTree(claimDir, written);
  const lockReady = path.join(fixture, 'claim-ready.txt');
  const lockStop = path.join(fixture, 'claim-stop.txt');
  const lockHolderScript = put(path.join(fixture, 'hold-claim.ps1'), [
    "$ErrorActionPreference = 'Stop'",
    `. '${ephemeralScript.replace(/'/g, "''")}'`,
    `$h = Open-EphemeralLock '${claimDir.replace(/'/g, "''")}'`,
    'try {',
    `  [IO.File]::WriteAllText('${lockReady.replace(/'/g, "''")}', 'locked')`,
    `  while (-not (Test-Path -LiteralPath '${lockStop.replace(/'/g, "''")}')) { Start-Sleep -Milliseconds 100 }`,
    '} finally {',
    '  if ($h) { $h.Dispose() }',
    '}',
  ].join('\n') + '\n');
  const holder = spawn(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', lockHolderScript], {
    env: { ...baseEnv, ...pcEnv },
    cwd: fixture,
    windowsHide: true,
    stdio: 'ignore',
  });
  try {
    const deadline = Date.now() + 30000;
    while (!exists(lockReady) && Date.now() < deadline) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
    }
    assert(exists(lockReady), 'claim lock holder fixture did not start within 30 s');
    resetAllowance(pc);
    log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
    assert(exists(claimDir), `held writer-shared claim must keep folder\n${log}`);
    assert.match(decision(log, claimDir), /^ephemeral kept: .*ephemeral folder lock is held/, log);

    put(lockStop, 'release\n');
    const exitDeadline = Date.now() + 15000;
    while (holder.exitCode === null && Date.now() < exitDeadline) {
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
    }
    if (holder.exitCode === null) {
      holder.kill();
    }
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 200);
    resetAllowance(pc);
    log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
    assert(!exists(claimDir), `after writer-shared claim is released, expired rebuildable folder should be removed\n${log}`);
    assert.match(decision(log, claimDir), /^ephemeral removed:/, log);
  } finally {
    if (holder.exitCode === null) {
      try { holder.kill(); } catch { }
    }
  }

  // R5: non-plain ephemeral_cleanup_on.txt (directory instead of plain file) fails closed to report-only.
  fs.unlinkSync(path.join(pc, 'ephemeral_cleanup_on.txt'));
  fs.mkdirSync(path.join(pc, 'ephemeral_cleanup_on.txt'));
  const failClosedDir = psBatch(
    `(New-EphemeralDir -Kind job_scratch -RunId bad_switch -CeilingSeconds 600 -MarginSeconds 300 -Rebuildable -NowUtc '${t0}').Path`,
    { ...pcEnv, PC_TEST_PROCESS_TREE: deadTree },
  ).trim();
  put(path.join(failClosedDir, 'hull.glb'), 'keep on bad switch');
  dateTree(failClosedDir, written);
  resetAllowance(pc);
  log = ps(janitor, ['--low-space'], { ...pcEnv, PC_TEST_JANITOR_NOW: afterExpiry, PC_TEST_PROCESS_TREE: deadTree });
  assert(exists(failClosedDir), `directory switch file must fail closed to report-only\n${log}`);
  assert.match(log, /ephemeral cleanup staying report-only:.*not a plain file/, log);

  console.log('PASS #3399 run 2: single inventory proof+removal, unlisted file and tamper survival, writer-shared claim lock, and report-only fail-closed');
}

function checkLintAndDocs() {
  // (7) pc_ephemeral_lint self-test and warning-only behavior on real temp files.
  const selfOut = run(process.execPath, [lintScript, '--self-test']);
  assert.match(selfOut, /^PASS pc_ephemeral_lint self-test:/m);

  const badBat = put(path.join(fixture, 'bad_job.bat'), [
    '@echo off',
    'set "VT=%USERPROFILE%\\Downloads\\voidsworn_test"',
    'mkdir "%VT%\\adhoc_scratch"',
    'set "OUT=%USERPROFILE%\\Downloads\\voidsworn_test\\job9999"',
  ].join('\r\n') + '\r\n');
  const badPs1 = put(path.join(fixture, 'bad_job.ps1'), [
    '$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"',
    '$out = Join-Path $vt "my_top_dir"',
    '[IO.Directory]::CreateDirectory($out)',
    'New-Item -ItemType Directory -Path (Join-Path -Path $vt -ChildPath "inline_top")',
  ].join('\n') + '\n');
  const goodPs1 = put(path.join(fixture, 'good_job.ps1'), [
    '$vt = Join-Path $env:USERPROFILE "Downloads\\voidsworn_test"',
    '$e = New-EphemeralDir -Kind job_scratch -RunId r1 -CeilingSeconds 1800 -Rebuildable',
    '[IO.Directory]::CreateDirectory((Join-Path $e.Path "sub"))',
  ].join('\n') + '\n');

  const warnOut = run(process.execPath, [lintScript, badBat, badPs1, goodPs1]);
  assert.match(warnOut, /WARN pc_ephemeral_lint: .*adhoc_scratch/);
  assert.match(warnOut, /WARN pc_ephemeral_lint: .*job9999/);
  assert.match(warnOut, /WARN pc_ephemeral_lint: .*my_top_dir/);
  assert.match(warnOut, /WARN pc_ephemeral_lint: .*inline_top/);
  assert(!warnOut.includes('good_job.ps1'), `clean script must not warn:\n${warnOut}`);

  // (8) RULEBOOK 3.3 wording present in docs/RULEBOOK.md.
  const rulebook = fs.readFileSync(path.join(repoRoot, 'docs', 'RULEBOOK.md'), 'utf8');
  const s33Match = /^3\.3 [\s\S]*?(?=^3\.3a )/m.exec(rulebook);
  assert(s33Match, 'docs/RULEBOOK.md must contain section 3.3');
  const s33 = s33Match[0];
  for (const needle of ['_ephemeral', 'New-EphemeralDir', 'disk.ephemeralRoot', 'Test-RebuildableOutputFile', 'pc_ephemeral_lint', 'ephemeral_cleanup_on.txt']) {
    assert(s33.includes(needle), `RULEBOOK 3.3 must document ${needle}`);
  }
  console.log('PASS #3399 (7)(8): pc_ephemeral_lint warns (exit 0) on literal %VT%/voidsworn_test and Join-Path creation, and RULEBOOK 3.3 wording landed');
}

try {
  if (process.argv.includes('--safety-only')) {
    checkUniqueRelaySafetyAndDryRun();
    checkSingleInventoryRaceAndClaimLock();
  } else if (process.argv.includes('--race-only')) {
    checkSingleInventoryRaceAndClaimLock();
  } else {
    checkFactsAndHelperDefaults();
    checkOwnershipProcessTreeAndQueue();
    checkExpiryAndFailedHold();
    checkUniqueRelaySafetyAndDryRun();
    checkSingleInventoryRaceAndClaimLock();
    checkLintAndDocs();
    console.log('PASS janitor_ephemeral_tests: all #3399 ephemeral zone checks passed');
  }
} finally {
  removeTestDir(fixture);
}
