'use strict';
// Issue #3404: isolated TEMP fixture tests for stop_run.ps1 -GpuJob / -ResumeGpuJob
// and claim-bound park intent recovery in runner_common.ps1 and gpu_queue.js.
// Never touches live Downloads\voidsworn_test, live watchers, queues or lanes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter } = require('node:events');
const { execFileSync, spawn, spawnSync } = require('node:child_process');

const ROOT = path.resolve(__dirname, '..', '..', '..');
const PC_DIR = path.join(ROOT, 'tools', 'pc');
const STOP_PS1 = path.join(PC_DIR, 'stop_run.ps1');
const STOP_BAT = path.join(PC_DIR, 'stop_run.bat');
const GPU_QUEUE_JS = path.join(PC_DIR, 'gpu_queue.js');
const RUNNER_COMMON = path.join(PC_DIR, 'runner_common.ps1');
const TMO_BAT = path.join(PC_DIR, 'tmo.bat');
const PLAYBOOK = path.join(ROOT, 'docs', 'playbooks', 'pc.md');

const { runNext, scan } = require('../../../tools/pc/gpu_queue');

function staticContractTests() {
  const ps1 = fs.readFileSync(STOP_PS1, 'utf8');
  const bat = fs.readFileSync(STOP_BAT, 'utf8');
  const queueJs = fs.readFileSync(GPU_QUEUE_JS, 'utf8');
  const runnerPs1 = fs.readFileSync(RUNNER_COMMON, 'utf8');
  const doc = fs.readFileSync(PLAYBOOK, 'utf8');

  assert.match(ps1, /\[string\]\$GpuJob\b/, 'stop_run.ps1 must expose -GpuJob');
  assert.match(ps1, /\[string\]\$ResumeGpuJob\b/, 'stop_run.ps1 must expose -ResumeGpuJob');
  assert.match(ps1, /function Find-LiveGpuJob\b/, 'stop_run.ps1 must define Find-LiveGpuJob');
  assert.match(ps1, /function Assert-GpuJobNotMeasuringSolo\b/, 'stop_run.ps1 must check active solo measurements');
  assert.match(ps1, /function Stop-GpuJob\b/, 'stop_run.ps1 must define Stop-GpuJob');
  assert.match(ps1, /function Resolve-ParkedGpuJobTarget\b/, 'stop_run.ps1 must resolve suffixed parked records to their original queue name');
  assert.match(ps1, /function Resume-GpuJob\b/, 'stop_run.ps1 must define Resume-GpuJob');
  assert.match(ps1, /Get-QueueParkIntentPath/, 'stop_run.ps1 must write claim-bound park intent before killing');
  assert.match(ps1, /park intent cleared/, 'stop_run.ps1 must clear park intent when a failed kill stops nothing');
  assert.match(ps1, /status = 'parked'/, 'stop_run.ps1 must write a real parked status');
  assert.match(ps1, /reason = 'resumed from park'/, 'stop_run.ps1 -ResumeGpuJob must mark resumed entries');
  assert.match(bat, /if \/i "%~1"=="-GpuJob"/, 'stop_run.bat must forward -GpuJob');
  assert.match(bat, /if \/i "%~1"=="-ResumeGpuJob"/, 'stop_run.bat must forward -ResumeGpuJob');
  assert.match(queueJs, /function isParked\b/, 'gpu_queue.js must check parked status');
  assert.match(queueJs, /record\?\.status === 'parked'/, 'gpu_queue.js must skip status === parked');
  assert.match(queueJs, /resumed from park/, 'gpu_queue.js must prioritize resumed entries');
  assert.match(runnerPs1, /function Get-QueueParkIntent\b/, 'runner_common.ps1 must read park intent');
  assert.match(runnerPs1, /function Test-QueueParkIntentMatch\b/, 'runner_common.ps1 must bind park intent to live claim');
  assert.match(runnerPs1, /original_job = \$name/, 'runner_common.ps1 must write original_job in suffixed parked status records');
  assert.match(runnerPs1, /'queue\/parked'/, 'runner_common.ps1 cleanup reference scan must protect queue/parked');
  assert.match(doc, /stop_run\.bat -GpuJob <queue-name>/, 'docs/playbooks/pc.md must document -GpuJob');
  assert.match(doc, /stop_run\.bat -ResumeGpuJob <queue-name>/, 'docs/playbooks/pc.md must document -ResumeGpuJob');

  for (const [label, text] of [
    ['stop_run.ps1', ps1], ['stop_run.bat', bat], ['gpu_queue.js', queueJs],
    ['runner_common.ps1', runnerPs1], ['pc.md', doc],
  ]) {
    assert(!text.includes('\u2014'), `${label} must not contain em dashes`);
  }
  console.log('PASS #3404 static contract: stop_run -GpuJob/-ResumeGpuJob, park intent recovery, gpu_queue park hold and playbook note');
}

async function crossPlatformParkedHoldAndResumeTest() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-stop-gpu-node-'));
  const q = path.join(root, 'queue');
  try {
    for (const dir of ['running', 'parked', 'logs', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
    fs.mkdirSync(path.join(root, 'tools_live'), { recursive: true });
    fs.writeFileSync(path.join(root, 'gpu_go.txt'), 'GPU cleared\r\n');
    fs.writeFileSync(path.join(root, 'tools_live', 'current.txt'), 'tools-v2\n');

    const parkedName = 'parked_job.bat';
    const parkedInRootName = 'parked_in_root.bat';
    const olderName = 'older_normal.bat';
    const batBody = '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nexit /b 0\r\n';
    fs.writeFileSync(path.join(q, 'parked', parkedName), batBody);
    fs.writeFileSync(path.join(q, parkedInRootName), batBody);

    const recordPath = path.join(q, 'logs', `${parkedName}.status.json`);
    fs.writeFileSync(recordPath, JSON.stringify({
      status: 'parked',
      attempt: 1,
      failure_kind: '',
      exit: 0,
      target: 'moved',
      reason: 'parked by stop_run',
      parked: true,
      parked_at: '2026-12-08T19:00:00.000Z',
    }));
    fs.writeFileSync(path.join(q, 'logs', `${parkedInRootName}.status.json`), JSON.stringify({
      status: 'parked',
      attempt: 1,
      failure_kind: '',
      exit: 0,
      target: 'moved',
      reason: 'parked by stop_run',
      parked: true,
      parked_at: '2026-12-08T19:00:00.000Z',
    }));

    const slots = {
      ramFloorGiB: 8,
      cleared: () => true,
      measure: async () => ({ ram: 32, disk: 100, diskFloor: 30 }),
      requeueReceipt: () => null,
      pictureQueueIdle: async () => {},
    };

    const launches = [];
    const operate = async (action, queueDir, name, arg) => {
      const recFile = path.join(queueDir, 'logs', `${name}.status.json`);
      if (action === 'queue-start') {
        const prior = fs.existsSync(recFile) ? JSON.parse(fs.readFileSync(recFile, 'utf8')) : null;
        assert.notEqual(prior?.status, 'parked', 'parked job must never reach queue-start');
        const attempt = prior?.status === 'queued' ? 1 + Number(prior.attempt || 0) : 1;
        fs.renameSync(path.join(queueDir, name), path.join(queueDir, 'running', name));
        fs.writeFileSync(recFile, JSON.stringify({ status: 'running', attempt, failure_kind: '', exit: null }));
      } else if (action === 'queue-finish') {
        const prior = JSON.parse(fs.readFileSync(recFile, 'utf8'));
        const status = arg === '0' ? 'done' : 'failed';
        fs.renameSync(path.join(queueDir, 'running', name), path.join(queueDir, status, name));
        fs.writeFileSync(recFile, JSON.stringify({
          status, attempt: prior.attempt, failure_kind: arg === '0' ? '' : 'job_error', exit: Number(arg), target: 'moved',
        }));
      } else {
        throw new Error(`unexpected queue action: ${action}`);
      }
    };

    const launch = (batch, holder) => {
      launches.push({ name: path.basename(batch), toolsVersion: holder.toolsVersion, resume: holder.resume });
      const child = new EventEmitter();
      // Exit non-zero on the rerun to prove a resumed job runs once and then files normally.
      setImmediate(() => child.emit('close', 1));
      return child;
    };

    // 1. Direct runNext on a parked status record in queue\ must hold (exit 3) without launching.
    const directHold = await runNext(root, parkedInRootName, { slots, operate, launch });
    assert.equal(directHold, 3, 'runNext must refuse to admit a parked record');
    assert.equal(launches.length, 0);
    assert.match(fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8'),
      /parked_in_root\.bat: parked by stop_run; waiting for explicit resume/);

    // 2. A queue scan before explicit resume must leave BOTH parked jobs parked and launch nothing.
    const beforeResume = await scan(root, {
      slots,
      heal: { start: null },
      dispatch: async name => runNext(root, name, { slots, operate, launch }),
    });
    assert.equal(beforeResume, null, 'scan before explicit resume must admit no parked job');
    assert.equal(launches.length, 0);
    assert(fs.existsSync(path.join(q, 'parked', parkedName)), 'parked job must stay in queue/parked');

    // 3. Explicit resume returns parkedName to queue\ ahead of an older normal job, without spending an attempt.
    fs.writeFileSync(path.join(q, olderName), batBody);
    fs.utimesSync(path.join(q, olderName), new Date(1000), new Date(1000));
    fs.renameSync(path.join(q, 'parked', parkedName), path.join(q, parkedName));
    fs.utimesSync(path.join(q, parkedName), new Date(5000), new Date(5000));
    fs.writeFileSync(recordPath, JSON.stringify({
      status: 'queued',
      attempt: 1,
      failure_kind: '',
      exit: 0,
      target: 'moved',
      reason: 'resumed from park',
      resumed_from_park: true,
      resumed_at: '2026-12-08T19:05:00.000Z',
    }));

    const picked = await scan(root, {
      slots,
      heal: { start: null },
      dispatch: async name => runNext(root, name, { slots, operate, launch }),
    });
    assert.equal(picked, parkedName, 'resumed entry must be picked ahead of older normal entries');
    assert.equal(launches.length, 1);
    assert.equal(launches[0].toolsVersion, 'tools-v2', 'resumed entry must run on current tools');
    assert.equal(launches[0].resume, true, 'resumed entry must pass PC_GPU_QUEUE_RESUME=1');

    const afterFail = JSON.parse(fs.readFileSync(recordPath, 'utf8'));
    assert.equal(afterFail.status, 'failed', 'a failed rerun after resume must file as failed, not re-park');
    assert.equal(afterFail.attempt, 2, 'resume must reuse the unspent attempt slot (1 -> 2, not 3)');
    assert.equal(afterFail.parked, undefined, 'parked flag must clear once resumed and started');
    assert.equal(afterFail.resumed_from_park, undefined, 'resumed_from_park flag must clear once started');
    assert(fs.existsSync(path.join(q, 'failed', parkedName)));
    assert(!fs.existsSync(path.join(q, parkedName)), 'resumed entry must only run once');
    console.log('PASS #3404 parked hold & resume (Node): scan skips parked jobs until resume, then resumes at front on current tools without losing an attempt');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
}

function isPidAlive(pid) {
  if (!Number.isInteger(pid) || pid <= 0) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e.code === 'EPERM';
  }
}

async function waitForFile(filePath, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(filePath)) {
      const content = fs.readFileSync(filePath, 'utf8').trim();
      if (content) return content;
    }
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  throw new Error(`Timed out waiting for fixture marker: ${filePath}`);
}

async function waitForExit(pids, timeoutMs) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (pids.every(pid => !isPidAlive(pid))) return true;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  return false;
}

function processIdentityWin32(pid) {
  const raw = execFileSync('powershell.exe', [
    '-NoProfile', '-NonInteractive', '-Command',
    `$p = Get-Process -Id ${pid} -ErrorAction Stop; try { "$($p.Id)|$($p.StartTime.ToFileTimeUtc())|$($p.ProcessName.ToLowerInvariant())" } finally { $p.Dispose() }`,
  ], { encoding: 'utf8', windowsHide: true, timeout: 10000 }).trim();
  const [id, startTime, exe] = raw.split('|');
  return { pid: Number(id), startTime, exe };
}

function killPidTreeBestEffort(pid) {
  if (!isPidAlive(pid)) return;
  try {
    spawnSync('taskkill.exe', ['/PID', String(pid), '/T', '/F'], { windowsHide: true, timeout: 10000 });
  } catch { /* best-effort teardown */ }
}

function readJsonBom(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8').replace(/^\uFEFF/, ''));
}

async function windowsFixtureTests() {
  const tmpBase = fs.realpathSync.native(os.tmpdir());
  const fixtureRoot = fs.mkdtempSync(path.join(tmpBase, 'voidsworn-stop-gpu-win-'));
  const profile = path.join(fixtureRoot, 'profile');
  const pcRoot = path.join(profile, 'Downloads', 'voidsworn_test');
  const liveRoot = path.join(os.homedir(), 'Downloads', 'voidsworn_test');
  assert.notEqual(path.resolve(pcRoot).toLowerCase(), path.resolve(liveRoot).toLowerCase(),
    'PC SAFETY: fixture root must never equal live voidsworn_test');
  assert(path.resolve(pcRoot).toLowerCase().startsWith(path.resolve(tmpBase).toLowerCase() + path.sep),
    'PC SAFETY: fixture root must stay inside TEMP');

  const q = path.join(pcRoot, 'queue');
  const buildDir = path.join(pcRoot, 'build');
  const outA = path.join(pcRoot, 'fixture_out_a');
  const outB = path.join(pcRoot, 'fixture_out_b');
  const outC = path.join(pcRoot, 'fixture_out_c');
  const spawnedCleanupPids = [];

  const fixtureEnv = extra => ({
    ...process.env,
    USERPROFILE: profile,
    PC_RUNNER_TEST: '1',
    PC_TEST_HELPER: '1',
    PC_TEST_HELPER_VT: pcRoot,
    TMO_OWN_COPY: '1',
    RC_HELPER: RUNNER_COMMON,
    PC_PREPARED_TOOLS_VERSION: 'v1',
    ...extra,
  });

  const runStopPs1 = (args, extraEnv = {}) => {
    const res = spawnSync('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', STOP_PS1, ...args,
    ], { cwd: fixtureRoot, env: fixtureEnv(extraEnv), encoding: 'utf8', windowsHide: true, timeout: 30000 });
    return { code: res.status, text: `${res.stdout || ''}${res.stderr || ''}` };
  };

  const runStopBat = (args, extraEnv = {}) => {
    const res = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', STOP_BAT, ...args], {
      cwd: fixtureRoot, env: fixtureEnv(extraEnv), encoding: 'utf8', windowsHide: true, timeout: 30000,
    });
    return { code: res.status, text: `${res.stdout || ''}${res.stderr || ''}` };
  };

  const runRunnerCommon = (args, extraEnv = {}) => {
    const res = spawnSync('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', RUNNER_COMMON, ...args,
    ], { cwd: fixtureRoot, env: fixtureEnv(extraEnv), encoding: 'utf8', windowsHide: true, timeout: 30000 });
    return { code: res.status, text: `${res.stdout || ''}${res.stderr || ''}` };
  };

  try {
    // 0. Parse-check stop_run.ps1 and runner_common.ps1 under Windows PowerShell 5.1 directly.
    for (const [label, psPath] of [['tools/pc/stop_run.ps1', STOP_PS1], ['tools/pc/runner_common.ps1', RUNNER_COMMON]]) {
      const parseRes = spawnSync('powershell.exe', [
        '-NoProfile', '-NonInteractive', '-Command',
        `$t = $null; $e = $null; [void][Management.Automation.Language.Parser]::ParseFile('${psPath.replaceAll("'", "''")}', [ref]$t, [ref]$e); if ($e.Count) { $e | ForEach-Object { $_.Message }; exit 1 }`,
      ], { encoding: 'utf8', windowsHide: true, timeout: 15000 });
      assert.equal(parseRes.status, 0, `PS 5.1 parse failed (${label}): ${parseRes.stdout}${parseRes.stderr}`);
      console.log(`PASS ps5-parse: ${label}`);
    }

    for (const dir of [
      path.join(q, 'running'), path.join(q, 'logs'), path.join(q, 'done'), path.join(q, 'failed'),
      buildDir, path.join(pcRoot, 'tools_live'), path.join(pcRoot, 'work217'), outA, outB, outC,
    ]) {
      fs.mkdirSync(dir, { recursive: true });
    }
    fs.writeFileSync(path.join(pcRoot, 'gpu_go.txt'), 'GPU cleared\r\n');
    fs.writeFileSync(path.join(pcRoot, 'tools_live', 'current.txt'), 'v1\r\n');
    fs.writeFileSync(path.join(pcRoot, 'work217', 'runner_settings.txt'), 'min_free_gb=1\r\n');
    fs.writeFileSync(path.join(buildDir, 'tools_version.txt'), 'v1\r\n');

    // Sleeper child script simulating a Godot/Blender child under run_timeout.ps1.
    // Optional argv[3]: exit-flag file path (if present, exit with code from file or 0).
    // Optional argv[4]: 'spawn-grandchild' to spawn a child node process for partial-kill testing.
    const sleeperJs = path.join(fixtureRoot, 'sleeper_child.js');
    fs.writeFileSync(sleeperJs, `
      'use strict';
      const fs = require('fs');
      const { spawn } = require('child_process');
      const marker = process.argv[2];
      const exitFlag = process.argv[3] || '';
      const spawnGrandchild = process.argv[4] === 'spawn-grandchild';
      let grandchild = null;
      if (spawnGrandchild) {
        grandchild = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000);'], {
          windowsHide: true, stdio: 'ignore',
        });
      }
      fs.writeFileSync(marker, JSON.stringify({
        pid: process.pid,
        ppid: process.ppid,
        grandchildPid: grandchild ? grandchild.pid : null,
        tools: process.env.PC_PREPARED_TOOLS_VERSION || '',
        resume: process.env.PC_GPU_QUEUE_RESUME || '',
      }));
      setInterval(() => {
        if (exitFlag && fs.existsSync(exitFlag)) {
          const raw = fs.readFileSync(exitFlag, 'utf8').trim();
          const code = /^\\d+$/.test(raw) ? Number(raw) : 0;
          if (grandchild && !grandchild.killed) {
            try { grandchild.kill(); } catch {}
          }
          process.exit(code);
        }
      }, 100);
    `);

    const evidenceA = path.join(outA, 'evidence.txt');
    const evidenceB = path.join(outB, 'evidence.txt');
    const evidenceC = path.join(outC, 'evidence.txt');
    fs.writeFileSync(evidenceA, 'job A output must never be moved or deleted\r\n');
    fs.writeFileSync(evidenceB, 'job B output must never be moved or deleted\r\n');
    fs.writeFileSync(evidenceC, 'job C output must never be moved or deleted\r\n');

    const readyA = path.join(outA, 'child_ready.json');
    const rerunFlagA = path.join(outA, 'allow_finish.flag');
    const rerunOutA = path.join(outA, 'rerun_proof.txt');
    const readyB = path.join(outB, 'child_ready.json');
    const readyC = path.join(outC, 'child_ready.json');
    const rerunFlagC = path.join(outC, 'allow_finish.flag');
    const rerunOutC = path.join(outC, 'rerun_proof.txt');

    const jobA = 'q_3096_control.bat';
    const jobB = 'q_3096_other.bat';
    const jobC = 'q_3096_interrupt.bat';

    const makeJobBatch = (readyPath, rerunFlag, rerunOut) => [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      ...(rerunFlag ? [
        `if exist "${rerunFlag}" (`,
        `  > "${rerunOut}" echo tools=%PC_PREPARED_TOOLS_VERSION% resume=%PC_GPU_QUEUE_RESUME%`,
        '  exit /b 0',
        ')',
      ] : []),
      `call "${TMO_BAT}" 120 "${process.execPath}" "${sleeperJs}" "${readyPath}"`,
      'exit /b %ERRORLEVEL%',
      '',
    ].join('\r\n');

    const batchAText = makeJobBatch(readyA, rerunFlagA, rerunOutA);
    const batchBText = makeJobBatch(readyB, null, null);
    const batchCText = makeJobBatch(readyC, rerunFlagC, rerunOutC);

    fs.writeFileSync(path.join(q, jobA), batchAText);
    fs.writeFileSync(path.join(q, jobB), batchBText);
    // Pre-seed Job A with 1 prior attempt so its live run is attempt 2; parking must restore attempt 1.
    fs.writeFileSync(path.join(q, 'logs', `${jobA}.status.json`), JSON.stringify({
      status: 'queued', attempt: 1, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));

    // Usage and invalid-name refusals before starting jobs.
    const badUsage = runStopBat(['-GpuJob']);
    assert.equal(badUsage.code, 2, `Expected exit 2 on missing -GpuJob value: ${badUsage.text}`);
    const badResumeUsage = runStopBat(['-ResumeGpuJob']);
    assert.equal(badResumeUsage.code, 2, `Expected exit 2 on missing -ResumeGpuJob value: ${badResumeUsage.text}`);
    const bothFlags = runStopPs1(['-GpuJob', jobA, '-ResumeGpuJob', jobA]);
    assert.equal(bothFlags.code, 2, `Expected exit 2 when passing both -GpuJob and -ResumeGpuJob: ${bothFlags.text}`);
    const badName = runStopPs1(['-GpuJob', '../escape.bat']);
    assert.equal(badName.code, 1, `Expected exit 1 on unsafe name: ${badName.text}`);
    assert.match(badName.text, /Invalid GPU queue job name/);
    const noJobs = runStopPs1(['-GpuJob', jobA]);
    assert.equal(noJobs.code, 1, `Expected exit 1 when no job is running: ${noJobs.text}`);
    assert.match(noJobs.text, /No matching running GPU job/);
    const noParked = runStopPs1(['-ResumeGpuJob', jobA]);
    assert.equal(noParked.code, 1, `Expected exit 1 when no job is parked: ${noParked.text}`);
    assert.match(noParked.text, /No matching parked GPU job/);

    // Thin wrapper named gpu_queue.js that calls the real tools/pc/gpu_queue.js runNext/launchBatch/scan
    // with deterministic RAM/disk readings so the fixture never flakes when host memory is busy.
    // Two cold setups need 42 + 52 + 52 = 146 GiB free, so use the roomy 500 GiB default of gpu_test_fixture.js.
    // Disk holds are covered by setup_disk_tests.js and gpu_queue_tests.js.
    const fixtureQueueJs = path.join(fixtureRoot, 'gpu_queue.js');
    fs.writeFileSync(fixtureQueueJs, `
      'use strict';
      const fs = require('fs');
      const os = require('os');
      const path = require('path');
      const { spawn } = require('child_process');
      const { runNext, launchBatch, scan } = require(${JSON.stringify(GPU_QUEUE_JS)});
      const { Slots } = require(${JSON.stringify(path.join(PC_DIR, 'gpu_slots.js'))});

      function makeSlots(root) {
        return new Slots(root, undefined, { measure: async () => ({ ram: 32, disk: 500, diskFloor: 30 }) });
      }

      function dispatchFixtureWorker(root, name) {
        return new Promise(resolve => {
          const worker = spawn(process.execPath, [__filename, 'worker', root, name], {
            cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: ['ignore', 'ignore', 'ignore', 'ipc'],
          });
          worker.on('error', e => { console.error(e.message); resolve(1); });
          worker.on('message', ({ code, error }) => {
            if (error) console.error(error);
            if (worker.connected) worker.disconnect();
            worker.unref();
            resolve(code);
          });
          worker.on('exit', () => resolve(1));
        });
      }

      async function main([action, root, name]) {
        if (action === 'dispatch' && name) {
          process.exitCode = await dispatchFixtureWorker(root, name);
        } else if (action === 'scan') {
          const started = await scan(root, {
            slots: makeSlots(root),
            heal: { start: null },
            dispatch: n => dispatchFixtureWorker(root, n),
          });
          if (started) fs.writeFileSync(path.join(root, 'queue', 'dispatch-result.txt'), 'queue: ' + started + ' started\\r\\n');
          process.exit(started ? 0 : 3);
        } else if (action === 'worker' && process.send) {
          let sent = false;
          const reply = (code, error) => {
            if (!sent && process.connected) { sent = true; process.send({ code, error }, () => {}); }
          };
          try {
            reply(await runNext(root, name, { slots: makeSlots(root), launch: launchBatch, started: reply }));
          } catch (e) {
            reply(1, e.message);
          }
        } else {
          throw new Error('unexpected fixture gpu_queue action: ' + action);
        }
      }
      main(process.argv.slice(2)).catch(e => { console.error(e.stack || e.message); process.exitCode = 1; });
    `);

    const dispatchJob = (name, extraEnv = {}) => {
      const disp = spawnSync(process.execPath, [fixtureQueueJs, 'dispatch', pcRoot, name], {
        cwd: os.tmpdir(), env: fixtureEnv(extraEnv), encoding: 'utf8', windowsHide: true, timeout: 30000,
      });
      const adm = fs.existsSync(path.join(q, 'logs', 'gpu_admission.log'))
        ? fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8') : '';
      assert.equal(disp.status, 0, `dispatch ${name} failed: ${disp.stdout}${disp.stderr}\nadmission:\n${adm}`);
    };

    const scanQueue = (extraEnv = {}) => spawnSync(process.execPath, [fixtureQueueJs, 'scan', pcRoot], {
      cwd: os.tmpdir(), env: fixtureEnv(extraEnv), encoding: 'utf8', windowsHide: true, timeout: 30000,
    });

    // Dispatch BOTH Job A and Job B through the real gpu_queue.js runNext/launchBatch worker path.
    dispatchJob(jobA);
    dispatchJob(jobB);

    const childInfoA = JSON.parse(await waitForFile(readyA, 20000));
    const childInfoB = JSON.parse(await waitForFile(readyB, 20000));
    const statusA = readJsonBom(path.join(q, 'logs', `${jobA}.status.json`));
    const statusB = readJsonBom(path.join(q, 'logs', `${jobB}.status.json`));

    assert.equal(statusA.status, 'running');
    assert.equal(statusA.attempt, 2);
    assert.equal(statusB.status, 'running');
    const workerPidA = Number(statusA.worker.pid);
    const workerPidB = Number(statusB.worker.pid);
    spawnedCleanupPids.push(workerPidA, childInfoA.pid, childInfoA.ppid, workerPidB, childInfoB.pid, childInfoB.ppid);

    assert(isPidAlive(workerPidA) && isPidAlive(childInfoA.pid) && isPidAlive(childInfoA.ppid), 'Job A tree must be live');
    assert(isPidAlive(workerPidB) && isPidAlive(childInfoB.pid) && isPidAlive(childInfoB.ppid), 'Job B tree must be live');

    // Case 1: No match refusal.
    const noMatch = runStopPs1(['-GpuJob', 'q_nonexistent.bat']);
    assert.equal(noMatch.code, 1, `No-match must refuse: ${noMatch.text}`);
    assert.match(noMatch.text, /No matching running GPU job/);
    assert(isPidAlive(workerPidA) && isPidAlive(childInfoA.pid) && isPidAlive(workerPidB) && isPidAlive(childInfoB.pid));

    // Case 2: Two matches (ambiguous name prefix across two running jobs) + single partial name pattern refusal.
    const twoNames = runStopPs1(['-GpuJob', 'q_3096']);
    assert.equal(twoNames.code, 1, `Two-match name must refuse: ${twoNames.text}`);
    assert.match(twoNames.text, /Ambiguous GPU job/);
    const partialOne = runStopPs1(['-GpuJob', '3096_control']);
    assert.equal(partialOne.code, 1, `Partial name pattern must refuse: ${partialOne.text}`);
    assert.match(partialOne.text, /never stops by name pattern alone/);

    // Case 3: Two live matching worker processes for the same queue job.
    const decoyDir = path.join(fixtureRoot, 'decoy');
    fs.mkdirSync(decoyDir, { recursive: true });
    const decoyScript = path.join(decoyDir, 'gpu_queue.js');
    fs.writeFileSync(decoyScript, 'setInterval(() => {}, 1000);\n');
    const decoyWorker = spawn(process.execPath, [decoyScript, 'worker', pcRoot, jobA], {
      cwd: fixtureRoot, windowsHide: true, stdio: 'ignore',
    });
    spawnedCleanupPids.push(decoyWorker.pid);
    try {
      await new Promise(resolve => setTimeout(resolve, 400));
      const twoWorkers = runStopPs1(['-GpuJob', jobA]);
      assert.equal(twoWorkers.code, 1, `Duplicate live worker must refuse: ${twoWorkers.text}`);
      assert.match(twoWorkers.text, /Ambiguous live GPU job.*more than one matching worker/);
      assert(isPidAlive(workerPidA) && isPidAlive(childInfoA.pid));
    } finally {
      killPidTreeBestEffort(decoyWorker.pid);
      await waitForExit([decoyWorker.pid], 5000);
    }

    // Case 4: Frame-timing solo run currently measuring refuses stop.
    const childIdentityA = processIdentityWin32(childInfoA.pid);
    const soloFile = path.join(pcRoot, 'gpu_solo');
    fs.writeFileSync(soloFile, JSON.stringify({
      token: 'solo-fixture-token-a',
      issue: '3096-timing',
      pid: childIdentityA.pid,
      startTime: childIdentityA.startTime,
      exe: childIdentityA.exe,
      mode: 'solo',
      jobKey: jobA.toLowerCase(),
    }));
    const soloRefusal = runStopPs1(['-GpuJob', jobA]);
    assert.equal(soloRefusal.code, 1, `Active solo measurement must refuse: ${soloRefusal.text}`);
    assert.match(soloRefusal.text, /frame-timing solo run already being measured/);
    assert(isPidAlive(workerPidA) && isPidAlive(childInfoA.pid), 'Refused solo stop must leave Job A alive');

    // A live solo claim owned by ANOTHER job (Job B) must NOT block stopping Job A.
    const childIdentityB = processIdentityWin32(childInfoB.pid);
    fs.writeFileSync(soloFile, JSON.stringify({
      token: 'solo-fixture-token-b',
      issue: 'other-timing',
      pid: childIdentityB.pid,
      startTime: childIdentityB.startTime,
      exe: childIdentityB.exe,
      mode: 'solo',
      jobKey: jobB.toLowerCase(),
    }));

    // Case 5: Correct stop of Job A via stop_run.ps1 -GpuJob <queue name>.
    const stoppedA = runStopPs1(['-GpuJob', jobA]);
    assert.equal(stoppedA.code, 0, `Stop Job A failed: ${stoppedA.text}`);
    assert.match(stoppedA.text, /Stopped and parked GPU job 'q_3096_control\.bat'/);
    assert.match(stoppedA.text, /-ResumeGpuJob q_3096_control\.bat/);

    assert(await waitForExit([workerPidA, childInfoA.ppid, childInfoA.pid], 5000),
      'All processes in Job A tree must exit');
    assert(isPidAlive(workerPidB) && isPidAlive(childInfoB.ppid) && isPidAlive(childInfoB.pid),
      'Another running GPU job tree (Job B) must be left completely untouched');
    assert.equal(fs.readFileSync(evidenceA, 'utf8'), 'job A output must never be moved or deleted\r\n');
    assert.equal(fs.readFileSync(evidenceB, 'utf8'), 'job B output must never be moved or deleted\r\n');

    // Queue state for Job A: parked in queue\parked\, status = 'parked', attempt restored to 1, intent consumed.
    assert(!fs.existsSync(path.join(q, 'running', jobA)), 'running/ entry must be moved');
    assert(!fs.existsSync(path.join(q, jobA)), 'parked job must not sit in pending queue\\');
    assert(!fs.existsSync(path.join(q, 'failed', jobA)), 'parked job must not be marked failed');
    assert(!fs.existsSync(path.join(q, 'done', jobA)), 'parked job must not be marked done');
    assert.equal(fs.readFileSync(path.join(q, 'parked', jobA), 'utf8'), batchAText, 'parked batch bytes must stay intact');
    assert(!fs.existsSync(path.join(q, 'logs', `${jobA}.park-intent.json`)), 'park intent must be consumed on clean stop');

    const parkedStatusA = readJsonBom(path.join(q, 'logs', `${jobA}.status.json`));
    assert.equal(parkedStatusA.status, 'parked');
    assert.equal(parkedStatusA.attempt, 1, 'parking must not consume an attempt (2 -> 1)');
    assert.equal(parkedStatusA.failure_kind, '');
    assert.equal(parkedStatusA.target, 'moved');
    assert.equal(parkedStatusA.reason, 'parked by stop_run');
    assert.equal(parkedStatusA.parked, true);
    assert.match(parkedStatusA.parked_at, /^\d{4}-\d{2}-\d{2}T/);

    assert.match(fs.readFileSync(path.join(q, 'logs', `${jobA}.log`), 'utf8'), /parked by stop_run.*1 attempts used/);
    assert.match(fs.readFileSync(path.join(q, 'logs', 'watcher.log'), 'utf8'), /q_3096_control\.bat: parked by stop_run/);

    // Stopping Job A again after it is parked must refuse cleanly.
    const secondStop = runStopPs1(['-GpuJob', jobA]);
    assert.equal(secondStop.code, 1, `Stopping already parked job must refuse: ${secondStop.text}`);
    assert.match(secondStop.text, /No matching running GPU job/);

    // Case 6: Queue scan BEFORE explicit resume must leave Job A parked!
    fs.writeFileSync(path.join(pcRoot, 'tools_live', 'current.txt'), 'v2\r\n');
    fs.writeFileSync(rerunFlagA, 'finish on requeue\r\n');
    const preResumeScan = scanQueue({ PC_PREPARED_TOOLS_VERSION: 'v2' });
    assert.equal(preResumeScan.status, 3, `Scan before resume must leave Job A parked (expected exit 3, got ${preResumeScan.status})`);
    assert(fs.existsSync(path.join(q, 'parked', jobA)), 'Job A must remain in queue/parked before resume');
    assert(!fs.existsSync(rerunOutA), 'Job A must not run before explicit resume');

    // Resume pattern refusal: never resumes by partial name pattern.
    const partialResume = runStopPs1(['-ResumeGpuJob', '3096_control']);
    assert.equal(partialResume.code, 1, `Partial resume pattern must refuse: ${partialResume.text}`);
    assert.match(partialResume.text, /never resumes by name pattern alone/);

    // Case 7: Explicit resume puts Job A at the FRONT of the queue ahead of an older normal job, runs on v2, attempt 2.
    const olderNormal = 'q_older_normal.bat';
    const olderNormalOut = path.join(outA, 'older_normal_ran.txt');
    fs.writeFileSync(path.join(q, olderNormal), [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      `> "${olderNormalOut}" echo ran`,
      'exit /b 0',
      '',
    ].join('\r\n'));
    const oldTime = new Date(Date.now() - 3600000);
    fs.utimesSync(path.join(q, olderNormal), oldTime, oldTime);

    const resumedA = runStopBat(['-ResumeGpuJob', jobA]);
    assert.equal(resumedA.code, 0, `Resume Job A failed: ${resumedA.text}`);
    assert.match(resumedA.text, /Resumed parked GPU job 'q_3096_control\.bat'/);
    assert(!fs.existsSync(path.join(q, 'parked', jobA)), 'Resumed job must leave queue/parked');
    assert(fs.existsSync(path.join(q, jobA)), 'Resumed job must move back to queue\\');

    const resumedStatusA = readJsonBom(path.join(q, 'logs', `${jobA}.status.json`));
    assert.equal(resumedStatusA.status, 'queued');
    assert.equal(resumedStatusA.attempt, 1, 'Resume must keep unspent attempt count');
    assert.equal(resumedStatusA.reason, 'resumed from park');
    assert.equal(resumedStatusA.resumed_from_park, true);

    const postResumeScan = scanQueue({ PC_PREPARED_TOOLS_VERSION: 'v2' });
    assert.equal(postResumeScan.status, 0, `Rescan after resume failed: ${postResumeScan.stdout}${postResumeScan.stderr}`);
    assert.match(fs.readFileSync(path.join(q, 'dispatch-result.txt'), 'utf8'), /queue: q_3096_control\.bat started/,
      'Resumed job must take front-of-queue priority ahead of older normal jobs');
    assert(!fs.existsSync(olderNormalOut), 'Older normal job must wait behind resumed job on that scan');
    fs.unlinkSync(path.join(q, olderNormal));

    const rerunProofA = await waitForFile(rerunOutA, 15000);
    assert.match(rerunProofA, /tools=v2/, `Expected rerun on current tools v2, got: ${rerunProofA}`);
    assert.match(rerunProofA, /resume=1/, `Expected PC_GPU_QUEUE_RESUME=1, got: ${rerunProofA}`);

    const doneDeadlineA = Date.now() + 15000;
    while (!fs.existsSync(path.join(q, 'done', jobA)) && Date.now() < doneDeadlineA) {
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert(fs.existsSync(path.join(q, 'done', jobA)), 'Resumed job must finish in queue/done');
    const finalStatusA = readJsonBom(path.join(q, 'logs', `${jobA}.status.json`));
    assert.equal(finalStatusA.status, 'done');
    assert.equal(finalStatusA.attempt, 2, 'Rerun must use attempt 2 (parked run spent 0 attempts)');
    assert.equal(finalStatusA.parked, undefined);
    assert.equal(finalStatusA.resumed_from_park, undefined);

    // Case 8: Interrupted stop AFTER worker exits and BEFORE batch moves (on attempt 3 of 3!).
    // Without park intent, reboot_orphan on attempt 3 would mark the job FAILED.
    // With park intent, queue-recover consumes the intent and parks the job with attempt 2 (no attempt spent).
    fs.writeFileSync(path.join(q, jobC), batchCText);
    fs.writeFileSync(path.join(q, 'logs', `${jobC}.status.json`), JSON.stringify({
      status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));
    dispatchJob(jobC, { PC_PREPARED_TOOLS_VERSION: 'v2' });
    const childInfoC = JSON.parse(await waitForFile(readyC, 20000));
    const statusC = readJsonBom(path.join(q, 'logs', `${jobC}.status.json`));
    assert.equal(statusC.status, 'running');
    assert.equal(statusC.attempt, 3, 'Job C must be on its last attempt (3 of 3)');
    const workerPidC = Number(statusC.worker.pid);
    spawnedCleanupPids.push(workerPidC, childInfoC.pid, childInfoC.ppid);
    assert(isPidAlive(workerPidC) && isPidAlive(childInfoC.pid) && isPidAlive(childInfoC.ppid), 'Job C tree must be live');

    const interruptedStopC = runStopPs1(['-GpuJob', jobC], { PC_TEST_STOP_AFTER_KILL: '1' });
    assert.equal(interruptedStopC.code, 1, `Simulated mid-stop crash must exit 1: ${interruptedStopC.text}`);
    assert.match(interruptedStopC.text, /PC_TEST_STOP_AFTER_KILL=1/);

    // Worker and tree exited, batch is still in queue/running, status is still running attempt 3, and park-intent.json is written.
    assert(await waitForExit([workerPidC, childInfoC.ppid, childInfoC.pid], 5000), 'Job C tree must have exited before simulated crash');
    assert(fs.existsSync(path.join(q, 'running', jobC)), 'Job C must still sit in queue/running after interrupted stop');
    const preRecoverStatusC = readJsonBom(path.join(q, 'logs', `${jobC}.status.json`));
    assert.equal(preRecoverStatusC.status, 'running');
    assert.equal(preRecoverStatusC.attempt, 3);
    const intentPathC = path.join(q, 'logs', `${jobC}.park-intent.json`);
    assert(fs.existsSync(intentPathC), 'Park intent must be written before killing anything');
    const intentC = readJsonBom(intentPathC);
    assert.equal(intentC.job, jobC);
    assert.equal(intentC.attempt, 3);
    assert.equal(Number(intentC.worker.pid), workerPidC);
    assert.equal(String(intentC.worker.start), String(statusC.worker.start));

    // Run real runner_common.ps1 queue-recover (allow-overlap): Job B stays active (exit 3), while Job C is recovered to parked!
    const recoverRes = runRunnerCommon(['queue-recover', q, 'allow-overlap']);
    assert.equal(recoverRes.code, 3, `Expected queue-recover exit 3 (Job B active), got ${recoverRes.code}: ${recoverRes.text}`);
    assert(isPidAlive(workerPidB) && isPidAlive(childInfoB.pid), 'queue-recover must leave live Job B untouched');
    assert(!fs.existsSync(path.join(q, 'running', jobC)), 'queue-recover must move Job C out of running/');
    assert(!fs.existsSync(path.join(q, 'failed', jobC)), 'Interrupted stop on attempt 3 must NEVER mark Job C failed');
    assert(fs.existsSync(path.join(q, 'parked', jobC)), 'queue-recover must move Job C into queue/parked');
    assert(!fs.existsSync(intentPathC), 'queue-recover must consume (delete) park-intent.json');
    const recoveredStatusC = readJsonBom(path.join(q, 'logs', `${jobC}.status.json`));
    assert.equal(recoveredStatusC.status, 'parked');
    assert.equal(recoveredStatusC.attempt, 2, 'Interrupted stop must not spend an attempt (3 -> 2)');
    assert.equal(recoveredStatusC.target, 'moved');
    assert.equal(recoveredStatusC.parked, true);
    assert.equal(recoveredStatusC.reason, 'parked by stop_run');
    assert.equal(fs.readFileSync(evidenceC, 'utf8'), 'job C output must never be moved or deleted\r\n');

    // Scan before resume leaves recovered Job C parked.
    const scanWhileCParked = scanQueue({ PC_PREPARED_TOOLS_VERSION: 'v2' });
    assert.equal(scanWhileCParked.status, 3, 'Scan must leave recovered Job C parked until explicit resume');
    assert(fs.existsSync(path.join(q, 'parked', jobC)));

    // Resume Job C by basename without .bat, then verify it completes on attempt 3!
    fs.writeFileSync(rerunFlagC, 'finish after interrupted-stop recovery\r\n');
    const resumedC = runStopBat(['-ResumeGpuJob', 'q_3096_interrupt']);
    assert.equal(resumedC.code, 0, `Resume Job C failed: ${resumedC.text}`);
    const scanAfterResumeC = scanQueue({ PC_PREPARED_TOOLS_VERSION: 'v2' });
    assert.equal(scanAfterResumeC.status, 0, `Scan after resuming Job C failed: ${scanAfterResumeC.stdout}${scanAfterResumeC.stderr}`);
    const rerunProofC = await waitForFile(rerunOutC, 15000);
    assert.match(rerunProofC, /tools=v2/);
    assert.match(rerunProofC, /resume=1/);
    const doneDeadlineC = Date.now() + 15000;
    while (!fs.existsSync(path.join(q, 'done', jobC)) && Date.now() < doneDeadlineC) {
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert(fs.existsSync(path.join(q, 'done', jobC)), 'Resumed Job C must finish in queue/done');
    const finalStatusC = readJsonBom(path.join(q, 'logs', `${jobC}.status.json`));
    assert.equal(finalStatusC.status, 'done');
    assert.equal(finalStatusC.attempt, 3, 'Resumed Job C must run as attempt 3 (interrupted stop spent 0 attempts)');

    // Case 9: Normal queue-finish consumes a matching park intent and ignores a stale/mismatched park intent.
    const selfId = processIdentityWin32(process.pid);
    const jobD = 'q_3096_finish_match.bat';
    fs.writeFileSync(path.join(q, jobD), '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nexit /b 1\r\n');
    fs.writeFileSync(path.join(q, 'logs', `${jobD}.status.json`), JSON.stringify({
      status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));
    const startD = runRunnerCommon(['queue-start', q, jobD, '', String(process.pid)]);
    assert.equal(startD.code, 0, `queue-start ${jobD} failed: ${startD.text}`);
    const runningD = readJsonBom(path.join(q, 'logs', `${jobD}.status.json`));
    assert.equal(runningD.attempt, 3);
    const intentPathD = path.join(q, 'logs', `${jobD}.park-intent.json`);
    fs.writeFileSync(intentPathD, JSON.stringify({
      job: jobD,
      attempt: 3,
      worker: { pid: selfId.pid, start: selfId.startTime },
      requested_at: new Date().toISOString(),
      reason: 'parked by stop_run',
    }));
    const finishD = runRunnerCommon(['queue-finish', q, jobD, '1']);
    assert.equal(finishD.code, 0, `queue-finish ${jobD} failed: ${finishD.text}`);
    assert(fs.existsSync(path.join(q, 'parked', jobD)), 'Normal queue-finish with matching intent must park job');
    assert(!fs.existsSync(path.join(q, 'failed', jobD)), 'Normal queue-finish with matching intent must not fail job');
    assert(!fs.existsSync(intentPathD), 'Normal queue-finish must consume park-intent.json');
    const parkedD = readJsonBom(path.join(q, 'logs', `${jobD}.status.json`));
    assert.equal(parkedD.status, 'parked');
    assert.equal(parkedD.attempt, 2, 'Normal finish consuming park intent must not spend an attempt');

    // Mismatched worker start time in park-intent.json must NOT hijack a new claim.
    const jobE = 'q_3096_finish_stale.bat';
    fs.writeFileSync(path.join(q, jobE), '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nexit /b 1\r\n');
    fs.writeFileSync(path.join(q, 'logs', `${jobE}.status.json`), JSON.stringify({
      status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));
    const startE = runRunnerCommon(['queue-start', q, jobE, '', String(process.pid)]);
    assert.equal(startE.code, 0, `queue-start ${jobE} failed: ${startE.text}`);
    const intentPathE = path.join(q, 'logs', `${jobE}.park-intent.json`);
    fs.writeFileSync(intentPathE, JSON.stringify({
      job: jobE,
      attempt: 3,
      worker: { pid: selfId.pid, start: '100000000000000000' },
      requested_at: new Date().toISOString(),
      reason: 'parked by stop_run',
    }));
    const finishE = runRunnerCommon(['queue-finish', q, jobE, '1']);
    assert.equal(finishE.code, 0, `queue-finish ${jobE} failed: ${finishE.text}`);
    assert(fs.existsSync(path.join(q, 'failed', jobE)), 'Stale park intent for another claim must not park a failing job');
    assert(!fs.existsSync(path.join(q, 'parked', jobE)));
    const failedE = readJsonBom(path.join(q, 'logs', `${jobE}.status.json`));
    assert.equal(failedE.status, 'failed');
    assert.equal(failedE.attempt, 3);

    // Case 10: Remove Job B's solo claim and stop Job B via stop_run.bat -GpuJob <basename> (without .bat).
    fs.unlinkSync(soloFile);
    const stoppedB = runStopBat(['-GpuJob', 'q_3096_other']);
    assert.equal(stoppedB.code, 0, `stop_run.bat -GpuJob basename failed: ${stoppedB.text}`);
    assert.match(stoppedB.text, /Stopped and parked GPU job 'q_3096_other\.bat'/);
    assert(await waitForExit([workerPidB, childInfoB.ppid, childInfoB.pid], 5000), 'Job B tree must exit');
    assert(fs.existsSync(path.join(q, 'parked', jobB)), 'Job B must be parked in queue\\parked\\');
    assert(!fs.existsSync(path.join(q, jobB)), 'Job B must not sit in pending queue\\ while parked');
    assert.equal(fs.readFileSync(evidenceB, 'utf8'), 'job B output must never be moved or deleted\r\n');

    // Ambiguous resume across two parked jobs (Job B + Job D both start with q_3096) must refuse.
    const ambigResume = runStopPs1(['-ResumeGpuJob', 'q_3096']);
    assert.equal(ambigResume.code, 1, `Ambiguous resume must refuse: ${ambigResume.text}`);
    assert.match(ambigResume.text, /Ambiguous parked GPU job/);

    // Case 11: Occupied parked destination during recovery creates a suffixed parked batch with its own
    // matching status record (carrying original_job and attempt count). Resuming by that exact suffixed name
    // refuses if original name is pending or running (changing nothing), and otherwise restores it under its
    // original queue name while keeping the saved attempt count.
    const outF = path.join(pcRoot, 'fixture_out_f');
    fs.mkdirSync(outF, { recursive: true });
    const readyF = path.join(outF, 'child_ready.json');
    const rerunFlagF = path.join(outF, 'allow_finish.flag');
    const rerunOutF = path.join(outF, 'rerun_proof.txt');
    const jobF = 'q_3096_occupied.bat';
    const batchFText = makeJobBatch(readyF, rerunFlagF, rerunOutF);
    fs.writeFileSync(path.join(q, jobF), batchFText);
    fs.writeFileSync(path.join(q, 'logs', `${jobF}.status.json`), JSON.stringify({
      status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));
    dispatchJob(jobF, { PC_PREPARED_TOOLS_VERSION: 'v2' });
    const childInfoF = JSON.parse(await waitForFile(readyF, 20000));
    const statusF = readJsonBom(path.join(q, 'logs', `${jobF}.status.json`));
    assert.equal(statusF.status, 'running');
    assert.equal(statusF.attempt, 3);
    const workerPidF = Number(statusF.worker.pid);
    spawnedCleanupPids.push(workerPidF, childInfoF.pid, childInfoF.ppid);

    const interruptedStopF = runStopPs1(['-GpuJob', jobF], { PC_TEST_STOP_AFTER_KILL: '1' });
    assert.equal(interruptedStopF.code, 1, `Simulated crash for Job F must exit 1: ${interruptedStopF.text}`);
    assert(await waitForExit([workerPidF, childInfoF.ppid, childInfoF.pid], 5000), 'Job F tree must exit');
    assert(fs.existsSync(path.join(q, 'running', jobF)), 'Job F must still sit in queue/running');

    // Occupy parked/q_3096_occupied.bat BEFORE recovery runs.
    const occupiedMarkerText = '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nrem pre-existing parked occupant\r\nexit /b 0\r\n';
    fs.writeFileSync(path.join(q, 'parked', jobF), occupiedMarkerText);

    const recoverF = runRunnerCommon(['queue-recover', q, 'allow-overlap']);
    assert.equal(recoverF.code, 0, `queue-recover for occupied parked destination failed: ${recoverF.text}`);
    assert(!fs.existsSync(path.join(q, 'running', jobF)), 'Job F must leave queue/running');
    assert.equal(fs.readFileSync(path.join(q, 'parked', jobF), 'utf8'), occupiedMarkerText,
      'Pre-existing parked occupant must never be overwritten');
    assert(!fs.existsSync(path.join(q, 'logs', `${jobF}.park-intent.json`)), 'Park intent must be consumed');

    const suffixedMatches = fs.readdirSync(path.join(q, 'parked')).filter(n =>
      /^q_3096_occupied\.parked-[a-f0-9]{32}\.bat$/i.test(n)
    );
    assert.equal(suffixedMatches.length, 1, `Expected one suffixed parked batch, found: ${suffixedMatches.join(', ')}`);
    const suffixedJobF = suffixedMatches[0];
    assert.equal(fs.readFileSync(path.join(q, 'parked', suffixedJobF), 'utf8'), batchFText,
      'Suffixed parked batch must preserve Job F bytes');

    const suffixedStatusF = readJsonBom(path.join(q, 'logs', `${suffixedJobF}.status.json`));
    assert.equal(suffixedStatusF.status, 'parked');
    assert.equal(suffixedStatusF.attempt, 2, 'Suffixed parked record must keep unspent attempt count (3 -> 2)');
    assert.equal(suffixedStatusF.original_job, jobF, 'Suffixed parked record must name original queue batch');
    assert.equal(suffixedStatusF.target, 'moved');
    assert.equal(suffixedStatusF.parked, true);

    const origStatusF = readJsonBom(path.join(q, 'logs', `${jobF}.status.json`));
    assert.equal(origStatusF.status, 'parked');
    assert.equal(origStatusF.parked_as, suffixedJobF);

    // Resuming the pre-existing occupying name must refuse because logs/jobF.status.json belongs to suffixedJobF.
    const refuseOccupant = runStopPs1(['-ResumeGpuJob', jobF]);
    assert.equal(refuseOccupant.code, 1, `Resuming occupant with mismatched parked_as must refuse: ${refuseOccupant.text}`);
    assert.match(refuseOccupant.text, /belongs to parked entry/);
    assert(fs.existsSync(path.join(q, 'parked', suffixedJobF)), 'Suffixed batch must stay parked after occupant refusal');

    // Refusal when original queue name is already pending (must change nothing).
    const pendingSentinel = '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nrem pending sentinel\r\nexit /b 0\r\n';
    fs.writeFileSync(path.join(q, jobF), pendingSentinel);
    const refusePending = runStopPs1(['-ResumeGpuJob', suffixedJobF]);
    assert.equal(refusePending.code, 1, `Resume must refuse when original name is pending: ${refusePending.text}`);
    assert.match(refusePending.text, /pending queue entry 'q_3096_occupied\.bat' already exists/);
    assert.equal(fs.readFileSync(path.join(q, jobF), 'utf8'), pendingSentinel, 'Pending sentinel must be unchanged');
    assert(fs.existsSync(path.join(q, 'parked', suffixedJobF)), 'Suffixed parked batch must be unchanged');
    assert.equal(readJsonBom(path.join(q, 'logs', `${suffixedJobF}.status.json`)).status, 'parked');
    fs.unlinkSync(path.join(q, jobF));

    // Refusal when original queue name is already running (must change nothing).
    const runningSentinel = '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nrem running sentinel\r\nexit /b 0\r\n';
    fs.writeFileSync(path.join(q, 'running', jobF), runningSentinel);
    const refuseRunning = runStopPs1(['-ResumeGpuJob', suffixedJobF]);
    assert.equal(refuseRunning.code, 1, `Resume must refuse when original name is running: ${refuseRunning.text}`);
    assert.match(refuseRunning.text, /GPU job 'q_3096_occupied\.bat' is already running/);
    assert.equal(fs.readFileSync(path.join(q, 'running', jobF), 'utf8'), runningSentinel, 'Running sentinel must be unchanged');
    assert(fs.existsSync(path.join(q, 'parked', suffixedJobF)), 'Suffixed parked batch must be unchanged');
    assert.equal(readJsonBom(path.join(q, 'logs', `${suffixedJobF}.status.json`)).status, 'parked');
    fs.unlinkSync(path.join(q, 'running', jobF));

    // Resume by exact suffixed name: moves to original queue name with saved attempt count 2.
    fs.writeFileSync(rerunFlagF, 'finish after suffixed resume\r\n');
    const resumedF = runStopBat(['-ResumeGpuJob', suffixedJobF]);
    assert.equal(resumedF.code, 0, `Resume by suffixed name failed: ${resumedF.text}`);
    assert.match(resumedF.text, new RegExp(`Resumed parked GPU job '${suffixedJobF.replace(/\./g, '\\.')}' as 'q_3096_occupied\\.bat'`));
    assert(!fs.existsSync(path.join(q, 'parked', suffixedJobF)), 'Suffixed batch must leave queue/parked');
    assert.equal(fs.readFileSync(path.join(q, 'parked', jobF), 'utf8'), occupiedMarkerText,
      'Pre-existing parked occupant must still remain untouched');
    assert.equal(fs.readFileSync(path.join(q, jobF), 'utf8'), batchFText,
      'Resumed suffixed batch must be placed under its original queue name');
    const resumedOrigStatusF = readJsonBom(path.join(q, 'logs', `${jobF}.status.json`));
    assert.equal(resumedOrigStatusF.status, 'queued');
    assert.equal(resumedOrigStatusF.attempt, 2, 'Resumed original record must keep attempt count 2');
    assert.equal(resumedOrigStatusF.reason, 'resumed from park');
    assert.equal(resumedOrigStatusF.resumed_from_park, true);
    const archivedSuffixedStatusF = readJsonBom(path.join(q, 'logs', `${suffixedJobF}.status.json`));
    assert.equal(archivedSuffixedStatusF.status, 'resumed');
    assert.equal(archivedSuffixedStatusF.resumed_to, jobF);

    const scanAfterResumeF = scanQueue({ PC_PREPARED_TOOLS_VERSION: 'v2' });
    assert.equal(scanAfterResumeF.status, 0, `Scan after suffixed resume failed: ${scanAfterResumeF.stdout}${scanAfterResumeF.stderr}`);
    const rerunProofF = await waitForFile(rerunOutF, 15000);
    assert.match(rerunProofF, /tools=v2/);
    assert.match(rerunProofF, /resume=1/);
    const doneDeadlineF = Date.now() + 15000;
    while (!fs.existsSync(path.join(q, 'done', jobF)) && Date.now() < doneDeadlineF) {
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert(fs.existsSync(path.join(q, 'done', jobF)), 'Resumed suffixed job must finish in queue/done under original name');
    const finalStatusF = readJsonBom(path.join(q, 'logs', `${jobF}.status.json`));
    assert.equal(finalStatusF.status, 'done');
    assert.equal(finalStatusF.attempt, 3, 'Resumed suffixed job must run as attempt 3 (kept saved attempt count 2)');

    // Case 12a: Failed kill that leaves the whole tree alive (worker + batch + children all running)
    // must remove park-intent.json before rethrowing, so a job that later finishes normally lands in done/.
    const outG = path.join(pcRoot, 'fixture_out_g');
    fs.mkdirSync(outG, { recursive: true });
    const readyG = path.join(outG, 'child_ready.json');
    const exitFlagG = path.join(outG, 'exit_now.flag');
    const jobG = 'q_3096_failkill_alive.bat';
    fs.writeFileSync(path.join(q, jobG), [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      `call "${TMO_BAT}" 120 "${process.execPath}" "${sleeperJs}" "${readyG}" "${exitFlagG}"`,
      'exit /b %ERRORLEVEL%',
      '',
    ].join('\r\n'));

    const fakeTaskkillNoop = path.join(fixtureRoot, 'fake_taskkill_noop.bat');
    fs.writeFileSync(fakeTaskkillNoop, '@echo off\r\necho simulated taskkill failure (nothing killed)\r\nexit /b 1\r\n');

    dispatchJob(jobG, { PC_PREPARED_TOOLS_VERSION: 'v2' });
    const childInfoG = JSON.parse(await waitForFile(readyG, 20000));
    const statusG = readJsonBom(path.join(q, 'logs', `${jobG}.status.json`));
    assert.equal(statusG.status, 'running');
    assert.equal(statusG.attempt, 1);
    const workerPidG = Number(statusG.worker.pid);
    spawnedCleanupPids.push(workerPidG, childInfoG.pid, childInfoG.ppid);
    assert(isPidAlive(workerPidG) && isPidAlive(childInfoG.pid) && isPidAlive(childInfoG.ppid), 'Job G tree must be live');

    const failKillAlive = runStopPs1(['-GpuJob', jobG], {
      PC_TEST_FAIL_KILL: '1',
      PC_TEST_TASKKILL: fakeTaskkillNoop,
    });
    assert.equal(failKillAlive.code, 1, `Simulated failed kill must exit 1: ${failKillAlive.text}`);
    assert.match(failKillAlive.text, /KILL FAILED/);
    assert(isPidAlive(workerPidG) && isPidAlive(childInfoG.pid) && isPidAlive(childInfoG.ppid),
      'Whole Job G tree must still be alive after noop failed kill');
    assert(!fs.existsSync(path.join(q, 'logs', `${jobG}.park-intent.json`)),
      'Park intent MUST be removed when failed kill leaves worker, batch and tree alive');
    assert.match(fs.readFileSync(path.join(q, 'logs', `${jobG}.log`), 'utf8'),
      /STOP INCOMPLETE.*park intent cleared/);

    // Let Job G finish normally (exit 0) and confirm it lands in queue/done, NOT queue/parked!
    fs.writeFileSync(exitFlagG, '0\r\n');
    assert(await waitForExit([workerPidG], 15000), 'Job G worker must exit after finishing normally');
    assert(fs.existsSync(path.join(q, 'done', jobG)), 'Job G finishing normally after failed kill must land in queue/done');
    assert(!fs.existsSync(path.join(q, 'parked', jobG)), 'Job G must NOT be parked after failed kill cleared intent');
    const finalStatusG = readJsonBom(path.join(q, 'logs', `${jobG}.status.json`));
    assert.equal(finalStatusG.status, 'done');
    assert.equal(finalStatusG.attempt, 1);
    assert.equal(finalStatusG.exit, 0);

    // Case 12b: Failed kill where something in the tree exited (even a grandchild while worker and batch
    // stayed alive) must KEEP park-intent.json so finish parks the job with zero attempts spent.
    const outH = path.join(pcRoot, 'fixture_out_h');
    fs.mkdirSync(outH, { recursive: true });
    const readyH = path.join(outH, 'child_ready.json');
    const exitFlagH = path.join(outH, 'exit_now.flag');
    const jobH = 'q_3096_failkill_partial.bat';
    fs.writeFileSync(path.join(q, jobH), [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      `call "${TMO_BAT}" 120 "${process.execPath}" "${sleeperJs}" "${readyH}" "${exitFlagH}" spawn-grandchild`,
      'exit /b %ERRORLEVEL%',
      '',
    ].join('\r\n'));
    fs.writeFileSync(path.join(q, 'logs', `${jobH}.status.json`), JSON.stringify({
      status: 'queued', attempt: 2, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));

    dispatchJob(jobH, { PC_PREPARED_TOOLS_VERSION: 'v2' });
    const childInfoH = JSON.parse(await waitForFile(readyH, 20000));
    const statusH = readJsonBom(path.join(q, 'logs', `${jobH}.status.json`));
    assert.equal(statusH.status, 'running');
    assert.equal(statusH.attempt, 3);
    const workerPidH = Number(statusH.worker.pid);
    const grandchildPidH = Number(childInfoH.grandchildPid);
    assert(Number.isInteger(grandchildPidH) && grandchildPidH > 0, 'Job H must spawn a live grandchild');
    spawnedCleanupPids.push(workerPidH, childInfoH.pid, childInfoH.ppid, grandchildPidH);
    assert(isPidAlive(workerPidH) && isPidAlive(childInfoH.pid) && isPidAlive(grandchildPidH), 'Job H tree must be live');

    const fakeTaskkillPartial = path.join(fixtureRoot, 'fake_taskkill_partial.bat');
    fs.writeFileSync(fakeTaskkillPartial, [
      '@echo off',
      `taskkill.exe /PID ${grandchildPidH} /F >nul 2>&1`,
      'echo simulated partial taskkill failure (grandchild killed, rest survived)',
      'exit /b 1',
      '',
    ].join('\r\n'));

    const failKillPartial = runStopPs1(['-GpuJob', jobH], {
      PC_TEST_FAIL_KILL: '1',
      PC_TEST_TASKKILL: fakeTaskkillPartial,
    });
    assert.equal(failKillPartial.code, 1, `Simulated partial failed kill must exit 1: ${failKillPartial.text}`);
    assert.match(failKillPartial.text, /KILL FAILED/);
    assert(await waitForExit([grandchildPidH], 5000), 'Grandchild must have exited during partial kill');
    assert(isPidAlive(workerPidH) && isPidAlive(childInfoH.pid), 'Worker and sleeper must still be alive');
    assert(fs.existsSync(path.join(q, 'logs', `${jobH}.park-intent.json`)),
      'Park intent MUST be kept when any process in the tree exited during failed kill');
    assert.match(fs.readFileSync(path.join(q, 'logs', `${jobH}.log`), 'utf8'),
      /STOP INCOMPLETE.*park intent kept/);

    // When Job H exits non-zero after partial kill, the kept park intent parks it with 0 attempts spent (3 -> 2).
    fs.writeFileSync(exitFlagH, '1\r\n');
    assert(await waitForExit([workerPidH], 15000), 'Job H worker must exit after finish consumes park intent');
    assert(fs.existsSync(path.join(q, 'parked', jobH)), 'Job H must park via kept park intent after partial kill');
    assert(!fs.existsSync(path.join(q, 'failed', jobH)), 'Job H must NOT fail after partial kill');
    assert(!fs.existsSync(path.join(q, 'logs', `${jobH}.park-intent.json`)), 'Kept park intent must be consumed on finish');
    const parkedStatusH = readJsonBom(path.join(q, 'logs', `${jobH}.status.json`));
    assert.equal(parkedStatusH.status, 'parked');
    assert.equal(parkedStatusH.attempt, 2, 'Partial-kill park must not spend an attempt (3 -> 2)');

    console.log('PASS #3404 Windows PS 5.1 fixture: stop_run -GpuJob holds real parked state across scans, -ResumeGpuJob returns to front (including suffixed parked batches to original name), interrupted stop and failed-kill intent handling work, and all exact-match/solo protections hold');
  } finally {
    // An early failure can leave a dispatched worker that no case has recorded yet. It would keep the fixture busy.
    // Case 9 records this test as the worker, and Cases 8 and 11 leave dead workers marked running. Kill only another
    // live process whose start time still matches the record, never a recycled PID.
    const statusWorkers = [];
    const logs = path.join(q, 'logs');
    for (const leaf of fs.existsSync(logs) ? fs.readdirSync(logs) : []) {
      if (!leaf.endsWith('.status.json')) continue;
      try {
        const { status, worker } = readJsonBom(path.join(logs, leaf));
        const pid = Number(worker?.pid);
        if (status !== 'running' || !Number.isInteger(pid) || pid <= 0 || pid === process.pid ||
            !worker.start || !isPidAlive(pid)) continue;
        if (processIdentityWin32(pid).startTime !== String(worker.start)) continue;
        killPidTreeBestEffort(pid);
        statusWorkers.push(pid);
      } catch { /* a half-written status or a worker that just exited needs no kill */ }
    }
    for (const pid of spawnedCleanupPids) killPidTreeBestEffort(pid);
    await waitForExit([...spawnedCleanupPids, ...statusWorkers], 5000);
    // Clean up TEMP fixture only if it is our own mkdtemp folder.
    const resolved = path.resolve(fixtureRoot);
    if (path.dirname(resolved) === tmpBase && path.basename(resolved).startsWith('voidsworn-stop-gpu-win-')) {
      try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 250 }); }
      catch (e) { console.error(`WARN cleanup kept ${resolved}: ${e.code || e.message}`); }
    }
  }
}

async function main() {
  staticContractTests();
  await crossPlatformParkedHoldAndResumeTest();
  if (process.platform === 'win32') await windowsFixtureTests();
}

main().catch(err => {
  console.error('FAIL #3404:', err.stack || err.message);
  process.exitCode = 1;
});
