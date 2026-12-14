'use strict';
// Queue and job-head fixtures use synthetic volumes and never invoke a renderer.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { spawnSync } = require('node:child_process');
const { EventEmitter } = require('node:events');
const { fixtureEnv, seedWarmSlot } = require('./gpu_test_fixture');
const { runNext } = require('../../../tools/pc/gpu_queue');
const { Slots, reserveSetupDisk, releaseSetupDisk, setupPlan, stageDemand, runDiskGuard } = require('../../../tools/pc/gpu_slots');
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
  seedWarmSlot(root);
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
  const enqueue = (name, body = 'set "OJ_SLOTS=1"\r\nset "PC_GPU_DISK_BYTES=0"', onStart = () => started.push(name)) => {
    fs.writeFileSync(path.join(q, name), 'rem PC_GPU_QUEUE=staged\r\n' + body + '\r\n');
    return runNext(root, name, { slots, operate, launch, started: onStart });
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

  free.set('T:', 500 * GiB);
  const bench = request('fresh.bat', 'cold');
  assert((await reserve(bench)).ok);
  const declaration = 'set "PC_SETUP_GIB=1"';
  free.set('C:', 95 * GiB);
  assert.equal(await enqueue('plume.bat', declaration), 3, '42 + 52 + 1 must leave positive headroom');
  free.set('C:', 96 * GiB);
  const plume = await enqueue('plume.bat', declaration, () => {
    assert.deepEqual(read().map(l => l.volumes[0].remainingBytes / GiB), [52, 1]);
    child.emit('close', 0);
  });
  assert.equal(plume, 0, 'a declared Blender setup fits beside a cold bench');
  await releaseSetupDisk(root, bench.token);
  assert.deepEqual(read(), []);
  console.log('PASS declared 1 GiB Blender setup beside a 52 GiB bench');
}

async function refusedDeclarations() {
  const declaration = 'set "PC_SETUP_GIB=1"\r\n';
  for (const command of ['call "%HEAD%" checkout new abc', 'call "%HEAD%" slot new abc',
    'set "OJ_SLOTS=1"', 'set "LB_FRESH=1"', 'call g2_export.bat', declaration]) {
    const plan = setupPlan('conflict.bat', declaration + command);
    assert.equal((await reserve(request('conflict.bat', plan))).ok, false, command);
  }
  for (const invalid of ['0', '-1', 'NaN', '1e99', '%SIZE%']) {
    const plan = setupPlan('bad.bat', 'set "PC_SETUP_GIB=' + invalid + '"');
    assert.equal((await reserve(request('bad.bat', plan))).ok, false, invalid);
  }
  assert.equal(setupPlan('job.bat', 'echo hello'), 'cold');
  assert.equal(setupPlan('job.bat', 'set "OJ_SLOTS=1"'), 'warm');
  console.log('PASS refused setup declarations with checkout, slot, export or invalid sizes');
}

async function guards() {
  free.set('C:', 500 * GiB);
  free.set('T:', 42 * GiB);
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
  env.PC_GPU_WAIT_SECONDS = '1';
  const timedOut = run('disk_guard', 'before_checkout');
  assert.equal(timedOut.status, 3, timedOut.stdout + timedOut.stderr);
  assert.match(timedOut.stdout, /DISK_WAIT before_checkout[\s\S]*before_checkout timed out/);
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

// Issue 3759 (Dec 13 2026, Artoo on #3222): two queued setup leases (cold 52, warm 12 GiB), C: 94.86 GiB free, each job
// waiting on one shared GPU step. The bytes a finished checkout, import or export wrote are already gone from free space.
async function progressReports() {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'setup progress '));
  for (const d of ['queue/running', 'queue/logs', 'queue/done']) fs.mkdirSync(path.join(home, d), { recursive: true });
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  const homeLedger = () => JSON.parse(fs.readFileSync(path.join(home, 'queue', 'logs', 'setup_disk.json')));
  const ids = pids => new Map(pids.map(pid => [pid, { pid, startTime: 'fake time ' + pid, exe: 'fake.exe' }]));
  let disk = 500;
  const volumes = () => new Map([['C:\\', Math.round(disk * GiB)]]);
  const slots = new Slots(home, ids, { measure: () => ({ ram: 64, vram: 16, disk, diskFloor: 30 }) });
  const token = n => '00000000-0000-0000-0000-' + String(n).padStart(12, '0');
  const queued = (job, plan, pid, n) => {
    fs.writeFileSync(path.join(home, 'queue', 'running', job), 'fixture');
    fs.writeFileSync(path.join(home, 'queue', 'logs', job + '.status.json'), JSON.stringify(
      { status: 'running', attempt: 1, worker: { pid, start: 'fake time ' + pid } }));
    return { token: token(n), job, plan, ownerPid: pid, attempt: 1 };
  };
  const at = (req, phase, extra = {}) => reserveSetupDisk(home, { ...req, phase, queuedStage: true, ...extra },
    { identify: ids, floor: 30, readVolumes: volumes });
  const left = job => homeLedger().find(l => l.job === job).volumes[0].remainingBytes / GiB;
  const step = (req, pid) => ({ pid, startTime: 'fake time ' + pid, exe: 'fake.exe', mode: 'shared', weight: 1,
    token: 'step-' + pid, issue: req.job, started: 'fake start', jobKey: req.job, queueToken: req.token,
    needs: { ram: 1, vram: 1 } });
  const chorus = queued('opus3752_readback.bat', 'cold', 11, 1);
  const ui = queued('opus3755_ui.bat', 'warm', 12, 2);
  const ship = queued('ship_b20_11.bat', 'cold', 13, 3);
  const bench = queued('colab_review_bench.bat', 'cold', 14, 4);
  assert((await at(bench, 'setup', { queuedStage: false })).ok);
  disk = 81;
  const render = step(bench, 25);
  render.needs.diskBytes = Math.ceil(0.13 * GiB);
  assert.equal(await slots.step(render), null);
  assert.equal((await at(bench, 'after_bench_import', { job: ship.job })).ok, false);
  assert.equal(left(bench.job), 52, 'refused progress leaves the full setup lease');
  const progress = await at(bench, 'after_bench_import', { renderBytes: render.needs.diskBytes });
  assert(progress.ok && progress.lowered, JSON.stringify(progress));
  assert.equal(left(bench.job) * GiB, render.needs.diskBytes);
  assert(!(await at(bench, 'after_bench_import')).lowered, 'fallback cannot raise a measured lease');
  disk = 42 + left(bench.job);
  assert.equal(await slots.step(render), null, 'the 42 GiB floor stays strict');
  disk = 81;
  assert(await slots.step(render), 'the fresh bench renders at 81 GiB free');
  const plume = queued('plume.bat', setupPlan('plume.bat', 'set "PC_SETUP_GIB=1"'), 15, 5);
  assert((await at(plume, 'setup', { queuedStage: false })).ok);
  assert.equal(left(plume.job), 1);
  assert(await slots.step(step(plume, 26)), 'the Blender step also fits while the bench renders');
  await slots.release('step-26');
  await releaseSetupDisk(home, plume.token);
  await slots.release(render.token);
  await releaseSetupDisk(home, bench.token);
  disk = 500;
  console.log('PASS fresh bench at 81 GiB free after measured import progress');
  for (const req of [chorus, ui]) assert((await at(req, 'setup', { queuedStage: false })).ok);
  assert.deepEqual([left(chorus.job), left(ui.job)], [52, 12]);
  disk = 94.86;
  // Before the fix's reports, exactly the Dec 13 hold: 42 + 52 + 12 = 106.
  assert.equal(await slots.step(step(chorus, 21)), null, 'the whole-job envelope still holds the cold job');
  assert.equal(await slots.step(step(ui, 22)), null, 'and the warm job behind it');
  // A GPU step is never read as setup done: the lease is unchanged after the refusals.
  assert.deepEqual([left(chorus.job), left(ui.job)], [52, 12]);
  // The head reports after its slot import and Stage 7 slotwrite end. Lowering needs no free-space check.
  disk = 43;
  const imported = await at(chorus, 'after_import');
  assert(imported.ok && imported.lowered, JSON.stringify(imported));
  assert.equal(left(chorus.job), 16);
  disk = 94.86;
  assert((await at(chorus, 'after_export')).lowered);
  assert.equal(left(chorus.job), 12);
  assert.equal(homeLedger().find(l => l.job === chorus.job).phase, 'after_export');
  const warm = await at(ui, 'after_import');
  assert(warm.ok && !warm.lowered, 'a report never raises a lease: the warm 12 GiB already covers the rest');
  assert.equal(left(ui.job), 12);
  assert(!(await at(chorus, 'after_checkout')).lowered, 'a late or out-of-order report cannot raise it back');
  assert.equal(left(chorus.job), 12);
  // Both steps now pass the same 42 GiB floor: 42 + 12 + 12 = 66 < 94.86.
  const first = await slots.step(step(chorus, 21));
  assert(first, 'the Chorus readback step starts');
  const second = await slots.step(step(ui, 22));
  assert(second, 'the UI capture step starts beside it');
  await slots.release('step-21');
  await slots.release('step-22');
  // Only the verified queue worker can lower its lease; a report without a lease creates none.
  assert.equal((await at(chorus, 'after_export', { queuedStage: false, token: chorus.token })).ok, false,
    'a direct caller cannot lower a queue lease');
  fs.writeFileSync(path.join(home, 'queue', 'logs', ui.job + '.status.json'), JSON.stringify(
    { status: 'running', attempt: 2, worker: { pid: 12, start: 'fake time 12' } }));
  assert.equal((await at(ui, 'after_export')).ok, false, 'another attempt of the same batch cannot lower it');
  const none = await at({ ...ui, token: token(9), job: 'nolease.bat' }, 'after_import');
  assert(none.ok && !none.lowered);
  assert(!homeLedger().some(l => l.token === token(9)), 'a report never creates a lease');
  await releaseSetupDisk(home, ui.token);
  // ship_job: Stage 1 to 6 are GPU steps before its checkout, import and export, so its envelope stays whole.
  disk = 500;
  assert((await at(ship, 'setup', { queuedStage: false })).ok);
  const stage1 = await slots.step(step(ship, 23));
  assert(stage1, 'stage 1 runs on ample disk');
  assert.equal(left(ship.job), 52, 'a GPU claim never lowers the setup lease');
  await slots.release('step-23');
  disk = 94.86;
  // 42 + 52 (ship, before checkout) + 12 (Chorus, lowered) = 106 > 94.86.
  assert.equal(await slots.step(step(ship, 24)), null, 'the ship_job before its checkout keeps its full 52 GiB');
  assert.equal(left(ship.job), 52);
  // The next pin needs 52 GiB back. Keep the 12 GiB lease until the other job releases its share.
  const lines = [];
  let now = 0;
  const clock = { now: () => now, sleep: async ms => {
    assert.equal(left(chorus.job), 12);
    now += ms;
  } };
  const guard = (req, phase = 'before_checkout') => runDiskGuard(phase, () => at(req, phase),
    { clock, waitSeconds: 7, log: line => lines.push(line) });
  assert.equal(await guard(chorus, 'before_import'), 3);
  assert.equal(await guard({ ...chorus, token: token(9) }), 3);
  assert.equal(now, 0, 'other phases and invalid owners must not wait');
  assert.equal(await guard(chorus), 3);
  assert.equal(now, 7000);
  assert.match(lines.at(-1), /DISK_HOLD .*before_checkout timed out/);
  assert.equal(left(chorus.job), 12);
  lines.length = 0;
  clock.sleep = async ms => {
    assert(ms > 0);
    now += ms;
    await releaseSetupDisk(home, ship.token);
  };
  assert.equal(await guard(chorus), 0);
  assert.match(lines[0], /DISK_HOLD .*ship_b20_11/);
  assert.match(lines[1], /DISK_WAIT before_checkout/);
  assert.match(lines.at(-1), /DISK_OK .*before_checkout/);
  assert.equal(left(chorus.job), 52);
  console.log('PASS second checkout waits for another lease, resumes on release and exits 3 on timeout');
  fs.rmSync(home, { recursive: true, force: true });
  console.log('PASS issue 3759: finished checkout/import/export lower the lease; Dec 13 shape admits both steps; ship_job keeps its envelope');
}

async function main() {
  for (const d of ['queue/running', 'queue/logs', 'queue/done', 'build']) fs.mkdirSync(path.join(root, d), { recursive: true });
  await refusedDeclarations();
  await progressReports();
  await queueRace();
  await guards();
  await jobHead();
  console.log('PASS setup reservations, parallel workers, strict floors, volume recovery, stale attempts and disk_guard');
}
main().catch(e => { console.error(e); process.exitCode = 1; });
