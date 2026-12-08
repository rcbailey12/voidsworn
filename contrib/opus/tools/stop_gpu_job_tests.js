'use strict';
// Issue #3404: isolated TEMP fixture tests for stop_run.ps1 -GpuJob <queue name>.
// Never touches live Downloads\voidsworn_test, live watchers, queues or lanes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter, once } = require('node:events');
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
  const doc = fs.readFileSync(PLAYBOOK, 'utf8');

  assert.match(ps1, /\[string\]\$GpuJob\b/, 'stop_run.ps1 must expose -GpuJob');
  assert.match(ps1, /function Find-LiveGpuJob\b/, 'stop_run.ps1 must define Find-LiveGpuJob');
  assert.match(ps1, /function Assert-GpuJobNotMeasuringSolo\b/, 'stop_run.ps1 must check active solo measurements');
  assert.match(ps1, /function Stop-GpuJob\b/, 'stop_run.ps1 must define Stop-GpuJob');
  assert.match(ps1, /parked by stop_run/, 'stop_run.ps1 must record parked status');
  assert.match(bat, /if \/i "%~1"=="-GpuJob"/, 'stop_run.bat must forward -GpuJob');
  assert.match(queueJs, /parked by stop_run/, 'gpu_queue.js must recognize parked records');
  assert.match(doc, /stop_run\.bat -GpuJob <queue-name>/, 'docs/playbooks/pc.md must document -GpuJob');

  for (const [label, text] of [['stop_run.ps1', ps1], ['stop_run.bat', bat], ['gpu_queue.js', queueJs], ['pc.md', doc]]) {
    assert(!text.includes('\u2014'), `${label} must not contain em dashes`);
  }
  console.log('PASS #3404 static contract: stop_run -GpuJob, parked requeue hook and playbook note');
}

async function crossPlatformParkedRequeueTest() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-stop-gpu-node-'));
  const q = path.join(root, 'queue');
  try {
    for (const dir of ['running', 'logs', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
    fs.mkdirSync(path.join(root, 'tools_live'), { recursive: true });
    fs.writeFileSync(path.join(root, 'gpu_go.txt'), 'GPU cleared\r\n');
    fs.writeFileSync(path.join(root, 'tools_live', 'current.txt'), 'tools-v2\n');

    const parkedName = 'parked_job.bat';
    const olderName = 'older_normal.bat';
    fs.writeFileSync(path.join(q, parkedName), '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nexit /b 0\r\n');
    fs.writeFileSync(path.join(q, olderName), '@echo off\r\nrem PC_GPU_QUEUE=staged 1 4\r\nexit /b 0\r\n');
    fs.utimesSync(path.join(q, olderName), new Date(1000), new Date(1000));
    fs.utimesSync(path.join(q, parkedName), new Date(5000), new Date(5000));

    const recordPath = path.join(q, 'logs', `${parkedName}.status.json`);
    fs.writeFileSync(recordPath, JSON.stringify({
      status: 'queued',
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

    const launch = (_batch, holder) => {
      launches.push({ toolsVersion: holder.toolsVersion, resume: holder.resume });
      const child = new EventEmitter();
      // Exit non-zero on the rerun to prove the parked job is requeued once and then files normally.
      setImmediate(() => child.emit('close', 1));
      return child;
    };

    const picked = await scan(root, {
      slots,
      heal: { start: null },
      dispatch: async name => runNext(root, name, { slots, operate, launch }),
    });
    assert.equal(picked, parkedName, 'parked entry must be picked for requeue ahead of newer normal entries');
    assert.equal(launches.length, 1);
    assert.equal(launches[0].toolsVersion, 'tools-v2', 'parked entry must run on current tools');
    assert.equal(launches[0].resume, true, 'parked entry must pass PC_GPU_QUEUE_RESUME=1');

    const afterFail = JSON.parse(fs.readFileSync(recordPath, 'utf8'));
    assert.equal(afterFail.status, 'failed', 'a failed rerun after requeue must file as failed, not re-park');
    assert.equal(afterFail.attempt, 2, 'requeue must reuse the unspent attempt slot (1 -> 2, not 3)');
    assert.equal(afterFail.parked, undefined, 'parked flag must clear once requeued');
    assert(fs.existsSync(path.join(q, 'failed', parkedName)));
    assert(!fs.existsSync(path.join(q, parkedName)), 'parked entry must only be requeued once');
    console.log('PASS #3404 parked requeue (Node): resumes once on current tools without losing an attempt');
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

  try {
    // 0. Parse-check stop_run.ps1 under Windows PowerShell 5.1 directly.
    const parseRes = spawnSync('powershell.exe', [
      '-NoProfile', '-NonInteractive', '-Command',
      `$t = $null; $e = $null; [void][Management.Automation.Language.Parser]::ParseFile('${STOP_PS1.replaceAll("'", "''")}', [ref]$t, [ref]$e); if ($e.Count) { $e | ForEach-Object { $_.Message }; exit 1 }`,
    ], { encoding: 'utf8', windowsHide: true, timeout: 15000 });
    assert.equal(parseRes.status, 0, `PS 5.1 parse failed: ${parseRes.stdout}${parseRes.stderr}`);
    console.log('PASS ps5-parse: tools/pc/stop_run.ps1');

    for (const dir of [
      path.join(q, 'running'), path.join(q, 'logs'), path.join(q, 'done'), path.join(q, 'failed'),
      buildDir, path.join(pcRoot, 'tools_live'), path.join(pcRoot, 'work217'), outA, outB,
    ]) {
      fs.mkdirSync(dir, { recursive: true });
    }
    fs.writeFileSync(path.join(pcRoot, 'gpu_go.txt'), 'GPU cleared\r\n');
    fs.writeFileSync(path.join(pcRoot, 'tools_live', 'current.txt'), 'v1\r\n');
    // Keep the fixture independent of the host's C: free space.
    fs.writeFileSync(path.join(pcRoot, 'work217', 'runner_settings.txt'), 'min_free_gb=1\r\n');
    fs.writeFileSync(path.join(buildDir, 'tools_version.txt'), 'v1\r\n');

    // Sleeper child script simulating a Godot/Blender child under run_timeout.ps1.
    const sleeperJs = path.join(fixtureRoot, 'sleeper_child.js');
    fs.writeFileSync(sleeperJs, `
      'use strict';
      const fs = require('fs');
      const marker = process.argv[2];
      fs.writeFileSync(marker, JSON.stringify({
        pid: process.pid,
        ppid: process.ppid,
        tools: process.env.PC_PREPARED_TOOLS_VERSION || '',
        resume: process.env.PC_GPU_QUEUE_RESUME || '',
      }));
      setInterval(() => {}, 1000);
    `);

    const evidenceA = path.join(outA, 'evidence.txt');
    const evidenceB = path.join(outB, 'evidence.txt');
    fs.writeFileSync(evidenceA, 'job A output must never be moved or deleted\r\n');
    fs.writeFileSync(evidenceB, 'job B output must never be moved or deleted\r\n');

    const readyA = path.join(outA, 'child_ready.json');
    const rerunFlagA = path.join(outA, 'allow_finish.flag');
    const rerunOutA = path.join(outA, 'rerun_proof.txt');
    const readyB = path.join(outB, 'child_ready.json');

    const jobA = 'q_3096_control.bat';
    const jobB = 'q_3096_other.bat';

    // Job A runs through real tmo.bat -> run_timeout.ps1 -> sleeper_child.js on its first run,
    // and records tools/resume provenance + exits 0 when requeued after parking.
    const batchAText = [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      `if exist "${rerunFlagA}" (`,
      `  > "${rerunOutA}" echo tools=%PC_PREPARED_TOOLS_VERSION% resume=%PC_GPU_QUEUE_RESUME%`,
      '  exit /b 0',
      ')',
      `call "${TMO_BAT}" 120 "${process.execPath}" "${sleeperJs}" "${readyA}"`,
      'exit /b %ERRORLEVEL%',
      '',
    ].join('\r\n');
    const batchBText = [
      '@echo off',
      'rem PC_GPU_QUEUE=staged 1 4',
      'set "OJ_SLOTS=0"',
      `call "${TMO_BAT}" 120 "${process.execPath}" "${sleeperJs}" "${readyB}"`,
      'exit /b %ERRORLEVEL%',
      '',
    ].join('\r\n');

    fs.writeFileSync(path.join(q, jobA), batchAText);
    fs.writeFileSync(path.join(q, jobB), batchBText);
    // Pre-seed Job A with 1 prior attempt so its live run is attempt 2; parking must restore attempt 1.
    fs.writeFileSync(path.join(q, 'logs', `${jobA}.status.json`), JSON.stringify({
      status: 'queued', attempt: 1, failure_kind: 'gpu_wait_timeout', exit: 126, target: 'moved',
    }));

    // Usage and invalid-name refusals before starting jobs.
    const badUsage = runStopBat(['-GpuJob']);
    assert.equal(badUsage.code, 2, `Expected exit 2 on missing -GpuJob value: ${badUsage.text}`);
    const badName = runStopPs1(['-GpuJob', '../escape.bat']);
    assert.equal(badName.code, 1, `Expected exit 1 on unsafe name: ${badName.text}`);
    assert.match(badName.text, /Invalid GPU queue job name/);
    const noJobs = runStopPs1(['-GpuJob', jobA]);
    assert.equal(noJobs.code, 1, `Expected exit 1 when no job is running: ${noJobs.text}`);
    assert.match(noJobs.text, /No matching running GPU job/);

    // Thin wrapper named gpu_queue.js that calls the real tools/pc/gpu_queue.js runNext/launchBatch/scan
    // with deterministic RAM/disk readings so the fixture never flakes when host memory is busy.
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
        return new Slots(root, undefined, { measure: async () => ({ ram: 32, disk: 100, diskFloor: 30 }) });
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

    // Dispatch BOTH Job A and Job B through the real gpu_queue.js runNext/launchBatch worker path.
    for (const name of [jobA, jobB]) {
      const disp = spawnSync(process.execPath, [fixtureQueueJs, 'dispatch', pcRoot, name], {
        cwd: os.tmpdir(), env: fixtureEnv(), encoding: 'utf8', windowsHide: true, timeout: 30000,
      });
      const adm = fs.existsSync(path.join(q, 'logs', 'gpu_admission.log'))
        ? fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8') : '';
      assert.equal(disp.status, 0, `dispatch ${name} failed: ${disp.stdout}${disp.stderr}\nadmission:\n${adm}`);
    }

    const childInfoA = JSON.parse(await waitForFile(readyA, 20000));
    const childInfoB = JSON.parse(await waitForFile(readyB, 20000));
    const statusA = JSON.parse(fs.readFileSync(path.join(q, 'logs', `${jobA}.status.json`), 'utf8').replace(/^\uFEFF/, ''));
    const statusB = JSON.parse(fs.readFileSync(path.join(q, 'logs', `${jobB}.status.json`), 'utf8').replace(/^\uFEFF/, ''));

    assert.equal(statusA.status, 'running');
    assert.equal(statusA.attempt, 2);
    assert.equal(statusB.status, 'running');
    const workerPidA = Number(statusA.worker.pid);
    const workerPidB = Number(statusB.worker.pid);
    // Track all PIDs for guaranteed cleanup on any assertion failure.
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

    // Every process in Job A's tree (worker, cmd, run_timeout, sleeper child) must be dead.
    assert(await waitForExit([workerPidA, childInfoA.ppid, childInfoA.pid], 5000),
      'All processes in Job A tree must exit');
    // Job B's tree must still be completely alive!
    assert(isPidAlive(workerPidB) && isPidAlive(childInfoB.ppid) && isPidAlive(childInfoB.pid),
      'Another running GPU job tree (Job B) must be left completely untouched');
    // Outputs must be untouched!
    assert.equal(fs.readFileSync(evidenceA, 'utf8'), 'job A output must never be moved or deleted\r\n');
    assert.equal(fs.readFileSync(evidenceB, 'utf8'), 'job B output must never be moved or deleted\r\n');

    // Queue state for Job A: parked in queue\, not failed, attempt restored to 1 (no attempt used).
    assert(!fs.existsSync(path.join(q, 'running', jobA)), 'running/ entry must be moved');
    assert(!fs.existsSync(path.join(q, 'failed', jobA)), 'parked job must not be marked failed');
    assert(!fs.existsSync(path.join(q, 'done', jobA)), 'parked job must not be marked done');
    assert.equal(fs.readFileSync(path.join(q, jobA), 'utf8'), batchAText, 'parked batch bytes must stay intact');

    const parkedStatusA = JSON.parse(fs.readFileSync(path.join(q, 'logs', `${jobA}.status.json`), 'utf8').replace(/^\uFEFF/, ''));
    assert.equal(parkedStatusA.status, 'queued');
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

    // Case 6: Requeue the parked entry ONCE on updated current tools (v2).
    fs.writeFileSync(path.join(pcRoot, 'tools_live', 'current.txt'), 'v2\r\n');
    fs.writeFileSync(rerunFlagA, 'finish on requeue\r\n');
    const rescan = spawnSync(process.execPath, [fixtureQueueJs, 'scan', pcRoot], {
      cwd: os.tmpdir(), env: fixtureEnv({ PC_PREPARED_TOOLS_VERSION: 'v2' }), encoding: 'utf8', windowsHide: true, timeout: 30000,
    });
    assert.equal(rescan.status, 0, `Rescan of parked job failed: ${rescan.stdout}${rescan.stderr}`);
    const rerunProof = await waitForFile(rerunOutA, 15000);
    assert.match(rerunProof, /tools=v2/, `Expected rerun on current tools v2, got: ${rerunProof}`);
    assert.match(rerunProof, /resume=1/, `Expected PC_GPU_QUEUE_RESUME=1, got: ${rerunProof}`);

    // Wait for the rerun worker to finish filing done/q_3096_control.bat.
    const doneDeadline = Date.now() + 15000;
    while (!fs.existsSync(path.join(q, 'done', jobA)) && Date.now() < doneDeadline) {
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert(fs.existsSync(path.join(q, 'done', jobA)), 'Requeued job must finish in queue/done');
    const finalStatusA = JSON.parse(fs.readFileSync(path.join(q, 'logs', `${jobA}.status.json`), 'utf8').replace(/^\uFEFF/, ''));
    assert.equal(finalStatusA.status, 'done');
    assert.equal(finalStatusA.attempt, 2, 'Rerun must use attempt 2 (parked run spent 0 attempts)');
    assert.equal(finalStatusA.parked, undefined, 'Parked flag must be cleared after requeue');

    // A follow-up scan must find nothing left to requeue (exit 3).
    const idleScan = spawnSync(process.execPath, [fixtureQueueJs, 'scan', pcRoot], {
      cwd: os.tmpdir(), env: fixtureEnv({ PC_PREPARED_TOOLS_VERSION: 'v2' }), encoding: 'utf8', windowsHide: true, timeout: 15000,
    });
    assert.equal(idleScan.status, 3, `Expected idle queue after single requeue, got exit ${idleScan.status}`);

    // Case 7: Remove Job B's solo claim and stop Job B via stop_run.bat -GpuJob <basename> (without .bat).
    fs.unlinkSync(soloFile);
    const stoppedB = runStopBat(['-GpuJob', 'q_3096_other']);
    assert.equal(stoppedB.code, 0, `stop_run.bat -GpuJob basename failed: ${stoppedB.text}`);
    assert.match(stoppedB.text, /Stopped and parked GPU job 'q_3096_other\.bat'/);
    assert(await waitForExit([workerPidB, childInfoB.ppid, childInfoB.pid], 5000), 'Job B tree must exit');
    assert(fs.existsSync(path.join(q, jobB)), 'Job B must be parked back in queue\\');
    assert.equal(fs.readFileSync(evidenceB, 'utf8'), 'job B output must never be moved or deleted\r\n');

    console.log('PASS #3404 Windows PS 5.1 fixture: stop_run -GpuJob stops one tree, protects another job and solo timing, refuses zero/two/pattern matches, and requeues parked job once on current tools');
  } finally {
    for (const pid of spawnedCleanupPids) killPidTreeBestEffort(pid);
    await waitForExit(spawnedCleanupPids, 5000);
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
  await crossPlatformParkedRequeueTest();
  if (process.platform === 'win32') await windowsFixtureTests();
}

main().catch(err => {
  console.error('FAIL #3404:', err.stack || err.message);
  process.exitCode = 1;
});
