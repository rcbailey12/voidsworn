'use strict';
// Queue and job-head fixtures use synthetic volumes and never invoke a renderer.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { EventEmitter } = require('node:events');
const { fixtureEnv } = require('./gpu_test_fixture');
const { runNext } = require('../../../tools/pc/gpu_queue');
const { reserveSetupDisk, releaseSetupDisk, setupPlan, stageDemand } = require('../../../tools/pc/gpu_slots');
const pc = path.resolve(__dirname, '../../../tools/pc');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'setup disk '));
const q = path.join(root, 'queue');
const ledger = path.join(q, 'logs', 'setup_disk.json');
const read = () => JSON.parse(fs.readFileSync(ledger));
const GiB = 2 ** 30;
const free = new Map([['C:', 500 * GiB], ['T:', 500 * GiB]]);
const owner = { pid: process.pid, startTime: '123', exe: 'node' };
const identify = () => new Map([[owner.pid, owner]]);
const probe = { identify, floor: 30, readVolumes: () => free };
const request = (job, plan = 'warm') => ({
  token: randomUUID(), job, ownerPid: owner.pid, phase: 'setup', plan, attempt: 1
});
const reserve = (req, options) => reserveSetupDisk(root, req, { ...probe, ...options });

async function queueRace() {
  const slots = {
    identify, cleared: () => true, ramFloorGiB: 8, requeueReceipt: () => null,
    measure: () => ({ ram: 64, diskFloor: 30, readVolumes: probe.readVolumes })
  };
  const started = [];
  const actions = [];
  let child;
  const launch = () => { child = new EventEmitter(); return child; };
  const operate = (action, dir, name) => {
    actions.push(action);
    const target = path.join(dir, 'running', name);
    if (action === 'queue-start') fs.renameSync(path.join(dir, name), target);
    else fs.renameSync(target, path.join(dir, action === 'queue-finish' ? 'done' : '', name));
  };
  const enqueue = name => {
    fs.writeFileSync(path.join(q, name), 'rem PC_GPU_QUEUE=staged\r\nset "OJ_SLOTS=1"\r\nset "PC_GPU_DISK_BYTES=0"\r\n');
    return runNext(root, name, { slots, operate, launch, started: () => started.push(name) });
  };
  free.set('C:', 66 * GiB); // 42 + 12 + 12: exact equality cannot admit the second worker.
  const jobs = [enqueue('first.bat'), enqueue('second.bat')];
  assert.equal(await Promise.race(jobs), 3);
  // A second claim cannot commit even while the winner negotiates its warm slot.
  for (let i = 0; !child && i < 100; ++i) await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(started.length, 1);
  assert.deepEqual(actions, ['queue-start']);
  const [lease] = read();
  assert.equal(lease.job, started[0]);
  assert.equal(lease.attempt, 1);
  assert.equal(lease.startTime, owner.startTime);
  assert.equal(lease.volumes.length, 2);
  assert.equal(lease.volumes[0].remainingBytes, 12 * GiB);
  const log = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
  const hold = JSON.parse(log.split('DISK_HOLD ')[1].split('\n')[0]);
  assert.equal(hold.blockers[0].token, lease.token);
  assert.equal(hold.free, hold.required);
  child.emit('close', 0);
  assert.deepEqual((await Promise.all(jobs)).sort(), [0, 3]);
  assert.deepEqual(read(), []);
  const heavy = 'NEON3055_EXE_20261211.bat';
  assert.equal(await enqueue(heavy), 3);
  assert(fs.existsSync(path.join(q, heavy)));
  assert.deepEqual(actions, ['queue-start', 'queue-finish']);
  free.set('C:', 500 * GiB);
  const loss = await runNext(root, heavy, { slots, launch: () => assert.fail('launched after disk loss'),
    operate: (...args) => { operate(...args); free.set('T:', 42 * GiB); } });
  assert.equal(loss, 3);
  assert.deepEqual(actions.slice(-2), ['queue-start', 'queue-defer']);
  assert.deepEqual(read(), []);
}

async function guards() {
  const plan = setupPlan('job.bat', 'call "%VT%\\board\\OPUS3055_EXE.bat"');
  const req = request('job.bat', plan);
  assert.equal(plan, 'exe-pair');
  assert(stageDemand(plan, 'setup').need > 2 * stageDemand(plan, 'before_control').need);
  assert.equal((await reserve(req)).volume, 'T:');
  free.set('T:', 500 * GiB);
  const exact = 42 * GiB + stageDemand(plan, 'setup').need;
  free.set('C:', exact);
  assert.equal((await reserve(req)).ok, false);
  free.set('C:', exact + 1);
  assert.equal((await reserve(req, { floor: 43 })).ok, false);
  assert.equal((await reserve(req)).ok, true);
  const previous = read();
  const running = path.join(q, 'running', req.job);
  fs.writeFileSync(running, 'evidence');
  const status = path.join(q, 'logs', req.job + '.status.json');
  const state = { status: 'running', attempt: req.attempt, worker: { pid: owner.pid, start: owner.startTime } };
  const guard = { ...req, phase: 'before_control', size: 'f'.repeat(40), queuedStage: true };
  assert.equal(previous[0].volumes[0].remainingBytes, 112 * GiB);
  assert.equal((await reserve({ ...guard, queuedStage: false })).ok, false, 'a dispatch recheck cannot shrink the lease');
  for (const evidence of [null, { status: 'queued', attempt: 2 }, { status: 'running', attempt: 2 },
    { status: 'running', attempt: 1 }, { ...state, attempt: 2 },
    { ...state, worker: { ...state.worker, pid: owner.pid + 1 } },
    { ...state, worker: { ...state.worker, start: 'other' } }]) {
    if (evidence) fs.writeFileSync(status, JSON.stringify(evidence));
    assert.equal((await reserve(guard)).ok, false, JSON.stringify(evidence));
    assert.deepEqual(read(), previous, 'unverified worker must leave the full lease intact');
    if (!evidence?.worker) {
      const alone = request('other.bat');
      const denied = await reserve(alone, { identify: () => new Map([[owner.pid, { ...owner, startTime: 'new' }]]) });
      assert.equal(denied.ok, false, 'a running batch with uncertain worker evidence still holds its space');
      assert.deepEqual(read(), previous);
    }
  }
  fs.writeFileSync(status, JSON.stringify(state));
  free.set('C:', 43 * GiB);
  const hold = await reserve(guard);
  assert.equal(hold.ok, false);
  assert.equal(hold.pin, guard.size);
  assert.equal(hold.blockers.length, 0);
  assert.deepEqual(previous, read(), 'failed replacement retains the full lease');
  assert.equal(fs.readFileSync(running, 'utf8'), 'evidence');
  free.set('C:', hold.required + 1);
  assert.equal((await reserve(guard)).ok, true);
  assert.equal(hold.need, 52 * GiB);
  assert.equal(read()[0].volumes[0].remainingBytes, hold.need);
  assert.equal((await reserve({ ...guard, token: randomUUID() })).ok, false);
  fs.writeFileSync(status, JSON.stringify({ ...state, attempt: 2 }));
  assert.equal((await reserve(guard)).ok, false, 'a different running attempt cannot update this lease');
  fs.writeFileSync(status, JSON.stringify(state));
  assert.equal((await reserve({ ...guard, size: '0' })).ok, false);
  assert.equal((await reserve({ ...guard, phase: 'other', size: '' })).ok, false);
  assert.match((await reserve(guard, { tx: () => { throw new Error('lock timeout'); } })).error, /lock timeout/);
  const next = request('next.bat');
  owner.startTime = '456'; // same PID, different process, but the batch has not yet been recovered
  assert.equal((await reserve(next)).ok, false);
  fs.renameSync(running, path.join(q, 'done', req.job));
  assert.equal((await reserve(next, { identify: () => { throw new Error('lookup failed'); } })).ok, false);
  assert.equal(read()[0].token, req.token);
  assert.equal((await reserve(next)).ok, true);
  assert.deepEqual(read().map(l => l.token), [next.token]);
  await releaseSetupDisk(root, req.token);
  assert.equal(read()[0].token, next.token);
  await releaseSetupDisk(root, next.token);
}

async function jobHead() {
  const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
  const out = path.join(root, 'job', 'out_1');
  fs.mkdirSync(out, { recursive: true });
  const env = { ...process.env, ...fixtureEnv(root), PC_RUNNER_TEST: '1', PC_TEST_HELPER: '1',
    PC_TEST_HELPER_VT: root, PC_TEST_SLOT_OWNER_PID: String(process.pid), OJ_OUT: out, OJ_JOB: 'opus3055exe',
    PC_GPU_QUEUE_JOB: '', PC_GPU_QUEUE_TOKEN: '', TEMP: root, TMP: root };
  const run = (...args) => spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    path.join(pc, 'jobs', 'opus_job_head.ps1'), ...args], { env, windowsHide: true, encoding: 'utf8', timeout: 30000 });
  const disk = value => fs.writeFileSync(path.join(root, 'gpu_test_resources.json'), JSON.stringify({ disk: value }));
  disk(55);
  env.OJ_JOB = 'capture';
  for (const [slots, fresh, expected] of [[undefined, '', 3], ['0', '', 3], ['1', '1', 3], ['1', '', 0]]) {
    if (slots === undefined) delete env.OJ_SLOTS;
    else env.OJ_SLOTS = slots;
    env.LB_FRESH = fresh;
    const check = run('disk_guard', 'setup');
    assert.equal(check.status, expected, check.stdout + check.stderr);
    const result = JSON.parse(check.stdout.split(expected ? 'DISK_HOLD ' : 'DISK_OK ')[1].split('\n')[0]);
    assert.equal(expected ? result.need : result.readings[0].need, (expected ? 52 : 12) * GiB);
  }
  assert.equal(run('disk_release').status, 0);
  env.OJ_JOB = 'opus3055exe';
  disk(500);
  const pass = run('disk_guard', 'before_snapshot');
  assert.equal(pass.status, 0, pass.stdout + pass.stderr);
  assert.match(pass.stdout, /DISK_OK/);
  assert.equal(read()[0].pid, process.pid);
  disk(42);
  const hold = run('disk_guard', 'before_control', 'a'.repeat(40));
  assert.equal(hold.status, 3, hold.stdout + hold.stderr);
  assert.match(hold.stdout, /DISK_HOLD.*before_control/);
  assert.equal(read()[0].phase, 'before_snapshot');
  disk(500);
  assert.equal(run('disk_guard', 'before_export', '32').status, 0);
  assert.equal(run('disk_release').status, 0);
  assert.deepEqual(read(), []);
  if (process.platform === 'win32') {
    const status = path.join(out, 'status.txt');
    const wrapper = [
      '@echo off',
      'call "%HEAD%" disk_guard before_export 32',
      'if errorlevel 1 exit /b 20',
      'call "%HEAD%" disk_guard before_control 9999',
      'if not errorlevel 1 exit /b 21',
      'if not defined JW_STOP exit /b 22',
      'call "%HEAD%" checkout old ' + 'a'.repeat(40),
      'if not errorlevel 1 exit /b 23',
      'call "%JW%" end',
      'exit /b %ERRORLEVEL%', ''
    ].join('\r\n');
    fs.writeFileSync(path.join(root, 'fixture.bat'), wrapper);
    const result = spawnSync(process.env.ComSpec, ['/d', '/c', '.\\fixture.bat'], {
      cwd: root, encoding: 'utf8', windowsHide: true, timeout: 30000,
      env: { ...env, PC_PREPARED_TOOLS_VERSION: '', JW_NO_JANITOR: '1', JW_STOP: '', JW_FAILED: '',
        JW_REQUEUED: '', JW_ATTEMPT_LEASE_ACTIVE: '', JW_OUT: out, JW_ST: status, OJ_ST: status,
        JW: path.join(pc, 'job_wrap.bat'), HEAD: path.join(pc, 'jobs', 'opus_job_head.bat'),
        OJ_PS: path.join(pc, 'jobs', 'opus_job_head.ps1') }
    });
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(fs.readFileSync(status, 'utf8'), /DISK_OK[\s\S]*DISK_HOLD[\s\S]*skipped checkout old[\s\S]*done FAILED/);
    assert(!fs.existsSync(path.join(out, 'old')));
    assert.equal(run('disk_release').status, 0);
  }
  // Re-enter from a separate PowerShell invocation with the worker's real creation time.
  const queued = request('EXE3055.bat', 'exe-pair');
  const start = await reserveSetupDisk(root, queued, { readVolumes: () => new Map([['C:', 500 * GiB]]) });
  assert(start.ok, JSON.stringify(start));
  const [lease] = read();
  fs.writeFileSync(path.join(q, 'running', queued.job), 'fixture');
  fs.writeFileSync(path.join(q, 'logs', queued.job + '.status.json'), JSON.stringify({
    status: 'running', attempt: 1, worker: { pid: lease.pid, start: lease.startTime }
  }));
  env.PC_GPU_QUEUE_TOKEN = queued.token;
  env.PC_GPU_QUEUE_JOB = queued.job.toLowerCase();
  const control = run('disk_guard', 'before_control', 'b'.repeat(40));
  assert.equal(control.status, 0, control.stdout + control.stderr);
  assert.equal(read().length, 1);
  assert.equal(read()[0].phase, 'before_control');
  assert.equal(read()[0].token, queued.token);
  assert.equal(read()[0].volumes[0].remainingBytes, stageDemand(queued.plan, 'before_control').need);
  await releaseSetupDisk(root, queued.token);
  fs.writeFileSync(ledger, '{');
  assert.match((await reserve(request('corrupt.bat'))).error, /JSON/);
  assert.equal(fs.readFileSync(ledger, 'utf8'), '{');
}

async function main() {
  for (const d of ['queue/running', 'queue/logs', 'queue/done', 'build']) fs.mkdirSync(path.join(root, d), { recursive: true });
  await queueRace();
  await guards();
  await jobHead();
  console.log('PASS setup reservations, parallel workers, strict floors, volume recovery, stale attempts and disk_guard');
}
main().catch(e => { console.error(e); process.exitCode = 1; });
