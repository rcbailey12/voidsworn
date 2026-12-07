'use strict';
// Issue 1194: test this checkout's tmo.bat, never the PC's installed tools_live copy.
process.env.TMO_OWN_COPY = '1';
// R293: Linux CI runs the real policy, file transactions and competing clients.
// Fake workers hold claims without touching the graphics card. Windows also runs
// the watchdog, proving release on normal exit, failed start and timeout.
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const net = require('net');
const { spawn, spawnSync } = require('child_process');
const { killTestChild, killTestPid, onTestChildError, testPidExists } = require('./test_teardown');
const pc = path.resolve(__dirname, '../../../tools/pc');
const helper = path.join(pc, 'gpu_slots.js');
const { Slots: RealSlots, modeFor, weightFor, claimLabel, codeOnlyLane, laneForBuild, admit, transaction, MAX_WAIT_SECONDS } = require(helper);
const { fixtureEnv, readings } = require('./gpu_test_fixture');
class Slots extends RealSlots {
  constructor(root, identify) { super(root, identify, { measure: () => readings(root) }); }
}
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'gpu847 '));
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const children = [];
const put = (p, s) => { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, s); };
let passed = 0;
function pass(s) { passed++; console.log('PASS ' + s); }
function client(args, env = {}) {
  const p = spawn(process.execPath, [helper, ...args], { cwd: root, windowsHide: true,
    env: { ...process.env, ...fixtureEnv(args[1]), PC_GPU_LANE: '', PC_GPU_WAIT_SECONDS: '300', ...env } });
  children.push(p);
  p.output = ''; p.errors = ''; p.done = false;
  p.stdout.on('data', b => { p.output += b; });
  p.stderr.on('data', b => { p.errors += b; });
  p.result = new Promise((resolve, reject) => {
    onTestChildError(p, reject);
    p.on('exit', code => { p.done = true; resolve({ code, text: p.output.trim(), error: p.errors }); });
  });
  return p;
}
async function until(fn, ms = 10000) {
  for (let i = 0; i < ms / 50; i++) { if (fn()) return; await sleep(50); }
  throw new Error('timed out waiting for fake GPU client');
}
// Issue 1174: a fake clock for every admission timeout, so no test races the wall clock. Time moves only when the code
// under test sleeps; each fake sleep still yields to the event loop. onSleep sees the state while the waiter waits.
function fakeClock(onSleep = () => {}) {
  const clock = { t: 0, sleeps: 0, now: () => clock.t,
    sleep: async ms => { clock.sleeps++; clock.t += Math.max(ms, 1); onSleep(); await new Promise(r => setImmediate(r)); } };
  return clock;
}
const fails = async (promise, pattern) => {
  try { await promise; } catch (e) { assert.match(e.message, pattern); return; }
  throw new Error('expected a failure matching ' + pattern);
};
const identity = pid => ({ pid, startTime: 'fake time ' + pid, exe: 'fake.exe' });
const holder = (pid, mode = 'shared') => ({ ...identity(pid), mode, token: String(pid), issue: '847', started: 'fake start' });
const capacity = (root, count) => put(path.join(root, 'gpu_test_resources.json'), JSON.stringify({ vram: count * 4 }));
const used = slots => slots.names().filter(name => name !== 'gpu_solo' && slots.read(name));
async function main() {
  const fakeRoot = path.join(root, 'fake');
  const live = new Set([1, 2, 3, 4]);
  const replacements = new Map();
  const identify = (pids, legacyPids = []) => new Map([...pids, ...legacyPids].filter(pid => live.has(pid)).map(pid => [pid, replacements.get(pid) || identity(pid)]));
  const slots = new Slots(fakeRoot, identify);
  assert.equal(await slots.soloBusy(), false, 'no claim allows a new code lane');
  assert.equal(await slots.step(holder(1)), null, 'missing go must block');
  put(path.join(fakeRoot, 'gpu_go.txt'), 'GPU not cleared\nGPU cleared');
  assert.equal(await slots.step(holder(1)), null);
  put(path.join(fakeRoot, 'gpu_go.txt'), 'GPU cleared: Ryan, "cpu and gpu are yours again"\n');
  assert(await slots.step(holder(1))); assert(await slots.step(holder(2)));
  assert.equal(await slots.step(holder(3)), null);
  assert.equal(slots.read('gpu_slot_1').issue, '847');
  assert.equal(slots.read('gpu_slot_2').started, 'fake start');
  pass('fake processes: VRAM limits the fixture to two claims; missing and withdrawn go block');
  assert.equal(await slots.step(holder(3, 'solo')), null);
  assert.equal(await slots.soloBusy(), true, 'a live pending solo reservation holds a new code lane');
  await slots.release('1');
  assert.equal(await slots.step(holder(4)), null, 'pending solo must block new shared work');
  assert.equal(await slots.step(holder(3, 'solo')), null, 'solo must drain the second slot too');
  await slots.release('2');
  assert(await slots.step(holder(3, 'solo')));
  assert.equal(await slots.soloBusy(), true, 'an active solo claim holds a new code lane');
  assert.equal(await slots.step(holder(4)), null);
  await slots.release('3'); assert(await slots.step(holder(4)));
  assert.equal(await slots.soloBusy(), false, 'a released claim and a new shared worker allow code lanes');
  await slots.release('old token'); assert(slots.read('gpu_slot_1'));
  live.delete(4); assert(await slots.step(holder(1)));
  await slots.release('1');
  slots.write('gpu_solo', holder(4, 'solo'));
  assert.equal(await slots.soloBusy(), false, 'a dead solo owner cannot wedge a code lane');
  assert(slots.read('gpu_solo'), 'the code lane probe leaves the stale claim for the GPU arbiter');
  assert(await slots.step(holder(2)), 'dead solo waiter must be reclaimed');
  pass('fake processes: solo drains both, blocks arrivals, releases, and reclaims dead slots and waiters');
  await slots.release('2');
  put(path.join(fakeRoot, 'gpu_go.txt'), 'GPU not cleared');
  assert.equal(await slots.step(holder(3, 'solo')), null);
  assert.equal(slots.read('gpu_solo'), null, 'closed gate must not reserve a new claim');
  pass('gaming gate also blocks solo admission');

  put(path.join(fakeRoot, 'gpu_go.txt'), 'GPU cleared');
  const heavy = { ...holder(2), weight: 2 };
  assert(await slots.step(holder(1)));
  assert.equal(await slots.step(heavy), null, 'weight 2 cannot fit in one free slot');
  assert.equal(used(slots).length, 1, 'a waiting heavy job must not hold a partial claim');
  capacity(fakeRoot, 3);
  assert(await new Slots(fakeRoot, identify).step(heavy), 'other tools copies must read the same raised capacity');
  assert.equal(used(slots).length, 2);
  await slots.release('2'); assert.equal(used(slots).length, 1, 'release must clear the heavy claim');
  assert(await slots.step(holder(2))); assert(await slots.step(holder(3)));
  live.add(4);
  assert.equal(await slots.step(holder(4)), null);
  capacity(fakeRoot, 4);
  assert(await slots.step(holder(4)), 'four light jobs must fit after raising the setting');
  capacity(fakeRoot, 2);
  await slots.release('1'); await slots.release('2');
  assert.equal(await slots.step(holder(1)), null, 'less VRAM must count pending claims in higher slot files');
  assert.equal(await slots.step(holder(1, 'solo')), null);
  await slots.release('3');
  assert.equal(await slots.step(holder(1, 'solo')), null, 'solo must drain slot 4 even after lowering capacity');
  await slots.release('4'); assert(await slots.step(holder(1, 'solo')));
  capacity(fakeRoot, 4);
  assert.equal(await slots.step(heavy), null, 'raising capacity must never bypass solo');
  await slots.release('1');
  assert(await slots.step(heavy)); live.delete(2);
  assert(await slots.step(holder(1))); assert.equal(used(slots).length, 1, 'dead weighted claims must be reclaimed in full');
  await slots.release('1'); live.add(2);
  capacity(fakeRoot, 1);
  assert.equal(await slots.step(heavy), null, 'a job needing more VRAM must wait');
  assert.equal(slots.read('gpu_solo'), null, 'heavy shared waiters must not reserve solo');
  capacity(fakeRoot, 3);
  assert(await slots.step(heavy)); await slots.release('2');
  pass('legacy weights are VRAM hints; one heavy claim is one job, and solo drains all jobs');
  capacity(fakeRoot, 4);
  for (const weight of [0, -1, 1.5, '2 jobs', true]) {
    await assert.rejects(slots.step({ ...holder(1), weight }), /positive integer/);
  }
  pass('invalid legacy weights fail closed');

  const recoveryRoot = path.join(root, 'recovery');
  const recovering = new Slots(recoveryRoot, identify);
  put(path.join(recoveryRoot, 'gpu_go.txt'), 'GPU cleared');
  capacity(recoveryRoot, 2);
  for (const name of ['gpu_slot_1', 'gpu_solo']) put(path.join(recoveryRoot, name), '{"half":');
  put(path.join(recoveryRoot, 'gpu_slot_2.tmp-interrupted'), '{"half":');
  assert(await recovering.step(holder(1)));
  assert.equal(recovering.read('gpu_slot_1').pid, 1);
  const archives = fs.readdirSync(recoveryRoot).filter(name => /^gpu_slot_corrupt_/.test(name));
  assert.equal(archives.length, 2);
  for (const name of archives) assert.equal(fs.readFileSync(path.join(recoveryRoot, name), 'utf8'), '{"half":');
  assert.equal(fs.readFileSync(path.join(recoveryRoot, 'gpu_slot_2.tmp-interrupted'), 'utf8'), '{"half":');
  const rename = fs.renameSync;
  try {
    fs.renameSync = (source, target) => {
      assert.equal(target, path.join(recoveryRoot, 'gpu_slot_1'));
      assert.equal(path.dirname(source), recoveryRoot);
      assert.equal(JSON.parse(fs.readFileSync(source, 'utf8')).pid, 2);
      assert.equal(recovering.read('gpu_slot_1').pid, 1);
      throw new Error('simulated interruption before rename');
    };
    assert.throws(() => recovering.write('gpu_slot_1', holder(2)), /interruption/);
  } finally { fs.renameSync = rename; }
  assert.equal(recovering.read('gpu_slot_1').pid, 1);
  pass('interrupted writes leave the previous claim whole and damaged slot and solo files are archived');

  for (const changed of [{ startTime: 'new start' }, { exe: 'service.exe' }]) {
    replacements.set(1, { ...identity(1), ...changed });
    assert(await recovering.step({ ...holder(2), weight: 2 }), 'reused owner PID must be reclaimed');
    await recovering.release('2');
    replacements.delete(1);
    assert(await recovering.step(holder(1)));
  }
  await recovering.release('1');
  assert(await recovering.step({ ...holder(1), weight: 2 }));
  // An older helper may have written this claim to multiple files. One live copy protects all copies.
  recovering.write('gpu_slot_2', recovering.read('gpu_slot_1'));
  recovering.write('gpu_slot_1', { ...recovering.read('gpu_slot_1'), child: identity(2) });
  live.delete(1);
  assert.equal(await recovering.step(holder(3, 'solo')), null, 'watchdog death must not free its GPU child');
  await recovering.release('3');
  await assert.rejects(recovering.release('1'), /live child/);
  await recovering.update('1', 'orphan', [identity(2), identity(3)]);
  assert.equal(recovering.read('gpu_slot_2').state, 'orphaned_child');
  replacements.set(2, { ...identity(2), startTime: 'reused child PID' });
  const nextSolo = { ...holder(2, 'solo'), ...replacements.get(2) };
  assert.equal(await recovering.step(nextSolo), null, 'one survivor still holds the whole claim');
  live.delete(3);
  assert(await recovering.step(nextSolo), 'dead survivors must free the claim');
  await recovering.release('2');
  pass('PID reuse, watchdog death, and orphaned child claims use the full process identity');

  const legacyRoot = path.join(root, 'legacy');
  const legacy = new Slots(legacyRoot, identify);
  put(path.join(legacyRoot, 'gpu_go.txt'), 'GPU cleared');
  capacity(legacyRoot, 1);
  const oldClaim = { pid: 4, token: 'old-format', issue: '847:gpu', mode: 'shared', weight: 1, started: 'old time' };
  live.add(1);
  for (const name of ['gpu_slot_1', 'gpu_solo']) {
    live.add(4);
    legacy.write(name, { ...oldClaim, mode: name === 'gpu_solo' ? 'solo' : 'shared' });
    assert.equal(await legacy.step(holder(1)), null, 'a live old-format PID must block admission');
    assert.equal(legacy.read(name).token, oldClaim.token);
    live.delete(4);
    assert(await legacy.step(holder(1)), 'a dead old-format PID must free the claim');
    await legacy.release('1');
  }
  pass('old-format shared and solo claims stay held until their PID exits');

  await lookupContention();

  assert.equal(claimLabel(' 847 ', 'job', '', ''), '847');
  assert.equal(claimLabel(' ', ' opus1193 ', '', ''), 'opus1193');
  assert.equal(claimLabel('', '', 'blender.exe', '-P "C:\\Ship Tools\\render.py" -- out'), 'render.py');
  assert.equal(claimLabel('', '', 'godot.exe', '--script res://fx/check.gd'), 'check.gd');
  assert.equal(claimLabel('', '', 'job.cmd', ''), 'job.cmd');
  await assert.rejects(recovering.step({ ...holder(2), issue: ' ' }), /requires a label/);
  const anonymous = await client(['acquire', recoveryRoot, '', String(process.pid), 'shared'], { JOB_DIR: '' }).result;
  assert.notEqual(anonymous.code, 0); assert.match(anonymous.error, /requires a label/);
  assert.equal(used(recovering).length, 0);
  pass('claims use issue, job directory or script and refuse empty labels');

  const project = path.join(root, 'project');
  put(path.join(project, 'capture.gd'), 'extends SceneTree\n# capture only\n');
  put(path.join(project, 'timing.gd'), 'var sample = Performance.get_monitor(Performance.TIME_PROCESS)');
  put(path.join(project, 'timing.tscn'), '[ext_resource path="res://timing.gd"]');
  const gd = 'C:\\Godot_v4.7.2-stable_win64_console.exe';
  assert.equal(modeFor(gd, '--headless --import'), '');
  assert.equal(modeFor('blender.exe', '-b'), 'shared');
  const cpuMode = modeFor('blender.exe', '-b', root, 'none');
  assert.equal(cpuMode, '');
  assert.equal(weightFor('blender.exe', '', cpuMode), 0);
  assert.equal(weightFor('blender.exe', '2', 'none'), 0);
  assert.equal(weightFor('C:\\Blender\\blender.exe'), 2);
  assert.equal(weightFor(gd), 1);
  assert.equal(weightFor('python.exe', '2'), 2);
  assert.equal(weightFor('blender.exe', '1'), 1);
  assert.throws(() => weightFor(gd, '0'), /positive integer/);
  assert.equal(modeFor('node.exe', 'tests.js'), '');
  assert.equal(modeFor(gd, `--path "${project}" --script res://capture.gd`), 'shared');
  assert.equal(modeFor(gd, `--path "${project}" res://timing.tscn`), 'solo');
  assert.equal(modeFor(gd, 'res://bench/scene_gate.tscn'), 'solo');
  assert.equal(modeFor(gd, 'res://bench/look_bench.tscn'), 'shared');
  const game = path.resolve(pc, '../../godot');
  assert.equal(modeFor(gd, `--path "${game}" res://bench/look_bench.tscn`), 'shared');
  assert.equal(modeFor(gd, `--path "${game}" res://assets/ships/test/a4_shots.tscn`), 'shared');
  assert.equal(modeFor(gd, '--bench timing.json'), 'solo');
  assert.equal(modeFor(gd, `--script "${path.join(project, 'timing.gd')}"`), 'solo');
  assert.equal(modeFor(gd, 'res://bench209r3.gd', root, 'shared'), 'solo');
  assert.equal(modeFor(gd, 'res://bench209r3.gd', root, 'none'), 'solo');
  put(path.join(project, 'project.godot'), '[application]\nrun/main_scene="res://timing.tscn"');
  assert.equal(modeFor(gd, `--path "${project}"`), 'solo');
  pass('launch classification: capture shared, timing scene and known benches solo, headless and code skip');

  const skyJob = path.resolve(pc, '../../contrib/opus/pc/staged_1207/OPUS3217_LOOK.bat');
  const skyStep = fs.readFileSync(skyJob, 'utf8').split(/\r?\n/).find(line => line.includes('--part map_podium'));
  const skyArgs = skyStep.split('"%JW_GODOT%" ')[1].split(' > ')[0]
    .replace('%OJ_REPO%\\godot', () => game).replaceAll('%O%', () => root);
  const timingArgs = skyArgs.replace('stop_sky_shots.gd', 'stop_sky_timing.gd').replace('--part map_podium', '--part timing');
  function classify(args, requested = '', why = '') {
    const result = spawnSync(process.execPath, [helper, 'classify'], {
      input: JSON.stringify({ exe: gd, args, cwd: root, requested }), encoding: 'utf8',
      env: { ...process.env, PC_GPU_MODE: requested, PC_GPU_SHARED_WHY: why }
    });
    assert.equal(result.status, 0, result.error?.message || result.stderr);
    return JSON.parse(result.stdout);
  }
  assert.equal(classify(skyArgs).mode, 'shared');
  assert.equal(classify(timingArgs).mode, 'solo');
  assert.equal(classify(timingArgs, 'shared').mode, 'solo');
  assert.equal(classify(timingArgs, 'shared', '  ').mode, 'solo');
  assert.equal(classify(timingArgs, '', 'reason alone does not override').mode, 'solo');
  assert.equal(classify(timingArgs, 'solo', 'explicit solo still wins').mode, 'solo');
  assert.equal(classify('--headless ' + timingArgs, 'shared', 'headless has no GPU claim').mode, '');
  const reason = 'picture probe shares a script with timing';
  const override = classify(timingArgs, 'shared', reason);
  assert.equal(override.mode, 'shared');
  // Artoo on PR 3252: a reason never shares an explicit bench flag or known bench entry point.
  for (const bench of [timingArgs + ' --measure', timingArgs + ' --bench', '--script res://scene_gate.gd -- --measure', 'res://bench/scene_gate.tscn'])
    assert.equal(classify(bench, 'shared', reason).mode, 'solo', bench);
  const overrideRoot = path.join(root, 'shared-override');
  put(path.join(overrideRoot, 'gpu_go.txt'), 'GPU cleared');
  const acquire = ['acquire', overrideRoot, override.label, String(process.pid)];
  const log = path.join(overrideRoot, 'queue', 'logs', 'gpu_admission.log');
  const fallback = await client([...acquire, 'solo', '1'], { PC_GPU_MODE: 'shared', PC_GPU_SHARED_WHY: '' }).result;
  assert.equal(fallback.code, 0, fallback.error);
  assert.equal((await client(['release', overrideRoot, fallback.text]).result).code, 0);
  assert(!fs.existsSync(log), 'no override is logged without a reason');
  const forced = await client([...acquire, override.mode, String(override.weight)], {
    PC_GPU_MODE: 'shared', PC_GPU_SHARED_WHY: `  ${reason}  `
  }).result;
  assert.equal(forced.code, 0, forced.error);
  assert.equal((await client(['release', overrideRoot, forced.text]).result).code, 0);
  assert(fs.readFileSync(log, 'utf8').includes(`GPU shared override "${override.label}": "${reason}"`));
  pass('issue 3242: LOOK3217 pictures share, timing is solo, and only a reasoned override is shared and logged');

  const raceRoot = path.join(root, 'race');
  put(path.join(raceRoot, 'gpu_go.txt'), 'GPU cleared');
  const closed = path.join(root, 'closed');
  capacity(closed, 1);
  // The go gate closed: admission ends with "admission timed out" after exactly its own wait, on the fake clock.
  const closedSlots = new Slots(closed, pids => new Map(pids.map(pid => [pid, identity(pid)])));
  const gateClock = fakeClock();
  await fails(admit(closedSlots, { ...holder(process.pid), token: 'gate', weight: 1 }, { waitSeconds: 1, clock: gateClock }),
    /admission timed out after 1 seconds/);
  assert(gateClock.t >= 1000 && gateClock.t < 1300, 'timed out at ' + gateClock.t + ' fake ms, not after its 1 s wait');
  pass('GPU admission times out with the go gate closed');
  // The slot lock held for the whole wait: the lock's loop reports the admission timeout, never its own message, however
  // the two deadline readings fall (the Nov 19 CI failure said "GPU slot lock timed out" at the old line 159).
  const heldLock = net.createServer();
  await new Promise((resolve, reject) => {
    heldLock.once('error', reject); heldLock.listen(47847, '127.0.0.1', resolve);
  });
  try {
    const lockClock = fakeClock();
    await fails(admit(closedSlots, { ...holder(2), token: 'lock', weight: 1 }, { waitSeconds: 1, clock: lockClock }),
      /admission timed out after 1 seconds/);
    assert(lockClock.t >= 1000, 'gave up on a busy lock before the wait ran out');
    const lockBudget = fakeClock();
    await fails(admit(closedSlots, { ...holder(2), token: 'long-lock', weight: 1 }, { waitSeconds: 20, clock: lockBudget }),
      /GPU slot lock timed out/);
    assert(lockBudget.t >= 5000 && lockBudget.t < 5300, 'busy lock must not spend the full admission wait');
    // The race itself: check() reads the clock just before the deadline, the lock's own reading lands on it.
    const reads = [999];
    const edgeClock = { now: () => (reads.length ? reads.shift() : 1000), sleep: async () => {} };
    const edgeCheck = () => { if (edgeClock.now() >= 1000) throw new Error('GPU admission timed out after 1 seconds'); };
    await fails(transaction(() => 'never', edgeCheck, 1000, edgeClock), /admission timed out/);
  } finally { await new Promise(resolve => heldLock.close(resolve)); }
  pass('admission deadline also covers a busy slot lock');
  await liveClaimWaits();
  const workers = [1, 2, 3, 4].map(() => {
    const p = spawn(process.execPath, ['-e', 'setInterval(()=>{},1000)'], { windowsHide: true });
    children.push(p); return p;
  });
  const claim = (worker, mode = 'shared', weight = '1') => client(['acquire', raceRoot, '847', String(worker.pid), mode, weight]);
  const release = async token => assert.equal((await client(['release', raceRoot, token]).result).code, 0);
  const claims = workers.slice(0, 3).map(w => claim(w));
  await until(() => claims.filter(p => p.done).length === 2);
  await sleep(200);
  assert.equal(claims.filter(p => p.done).length, 2, 'concurrent clients overbooked');
  const rs = new Slots(raceRoot);
  assert(rs.read('gpu_slot_1') && rs.read('gpu_slot_2'));
  // Cancel the third shared waiter, then queue solo before releasing either slot.
  const blocked = claims.find(p => !p.done);
  await Promise.all([
    killTestChild(blocked, 'SIGTERM', { timeoutMs: 5000, label: 'blocked fake GPU client' }),
    blocked.result,
  ]);
  const cancelled = claim(workers[3], 'solo');
  await until(() => !!rs.read('gpu_solo'));
  await killTestChild(workers[3]);
  await until(() => cancelled.done, 20000);
  const cancelResult = await cancelled.result;
  assert.notEqual(cancelResult.code, 0); assert.match(cancelResult.error, /cancelled/i);
  assert.equal(rs.read('gpu_solo'), null, 'cancellation must release the pending solo reservation');
  workers[3] = spawn(process.execPath, ['-e', 'setInterval(()=>{},1000)'], { windowsHide: true });
  children.push(workers[3]);
  // A solo waiter reserves gpu_solo while draining. If the gate closes, the live jobs no longer explain its wait.
  let sawReservation = false;
  const soloClock = fakeClock(() => {
    if (rs.read('gpu_solo')) sawReservation = true;
    put(path.join(raceRoot, 'gpu_go.txt'), 'GPU not cleared');
  });
  const waiterIdentity = (await rs.identify([workers[3].pid])).get(workers[3].pid);
  await fails(admit(rs, { ...holder(workers[3].pid, 'solo'), ...waiterIdentity, token: 'timed-solo', weight: 1 },
    { waitSeconds: 2, clock: soloClock }), /admission timed out after 2 seconds/);
  assert(sawReservation, 'the solo waiter never reserved gpu_solo');
  assert.equal(rs.read('gpu_solo'), null, 'timeout must release the pending solo reservation');
  put(path.join(raceRoot, 'gpu_go.txt'), 'GPU cleared');
  pass('pending solo releases on cancellation and on admission timeout');
  // Issue 1174: ship_job.bat waits up to 3600 s for the GPU; more than that is refused before any waiting.
  assert.equal(MAX_WAIT_SECONDS, 3600);
  const tooLong = await client(['acquire', closed, '1100', String(process.pid), 'shared'], { PC_GPU_WAIT_SECONDS: '3601' }).result;
  assert.notEqual(tooLong.code, 0); assert.match(tooLong.error, /at most 3600/);
  const solo = claim(workers[3], 'solo');
  await until(() => !!rs.read('gpu_solo'));
  const newcomer = claim(workers[2]);
  for (const p of claims.filter(p => p.done && p !== blocked)) {
    const result = await p.result; assert.equal(result.code, 0, result.error); await release(result.text);
  }
  await until(() => solo.done);
  assert.equal(newcomer.done, false);
  const soloResult = await solo.result; assert.equal(soloResult.code, 0, soloResult.error);
  put(path.join(raceRoot, 'gpu_go.txt'), 'GPU not cleared');
  await release(soloResult.text); await sleep(300);
  assert.equal(newcomer.done, false, 'waiting client bypassed gaming pause');
  put(path.join(raceRoot, 'gpu_go.txt'), 'GPU cleared');
  const shared = await newcomer.result; assert.equal(shared.code, 0, shared.error);
  // A process that dies while holding a slot is replaced, without manual cleanup.
  await killTestChild(workers[2]);
  const replacement = await claim(workers[0]).result;
  assert.equal(replacement.code, 0, replacement.error);
  assert.equal(rs.read('gpu_slot_1').pid, workers[0].pid);
  await release(shared.text); assert(rs.read('gpu_slot_1'), 'stale release cleared the new holder');
  await release(replacement.text);
  const refused = await client(['acquire', raceRoot, '847', String(process.pid), 'shared'], { PC_GPU_LANE: 'C' }).result;
  assert.notEqual(refused.code, 0); assert(/code only/.test(refused.error));
  const refusedD = await client(['acquire', raceRoot, '847', String(process.pid), 'shared'], { PC_GPU_LANE: 'D' }).result;
  assert.notEqual(refusedD.code, 0); assert(/Lane D is code only/.test(refusedD.error));
  pass('real concurrent clients: two slots, solo priority/exclusion, pause on wait, stale PID, token-safe release, lane C and D refusal');

  capacity(raceRoot, 3);
  const lightLoad = await claim(workers[0]).result;
  assert.equal(lightLoad.code, 0, lightLoad.error);
  const heavyLoad = await claim(workers[1], 'shared', '2').result;
  assert.equal(heavyLoad.code, 0, heavyLoad.error);
  assert.equal(used(rs).length, 2);
  const waitingLight = claim(workers[3]);
  await sleep(400); assert(!waitingLight.done, 'weighted concurrent clients overbooked');
  capacity(raceRoot, 4);
  const raised = await waitingLight.result; assert.equal(raised.code, 0, raised.error);
  assert.equal(used(rs).length, 3);
  const weightedSolo = claim(workers[0], 'solo');
  await until(() => !!rs.read('gpu_solo'));
  await release(lightLoad.text); await release(heavyLoad.text);
  await sleep(300); assert(!weightedSolo.done, 'solo ignored the fourth slot');
  await release(raised.text);
  const sole = await weightedSolo.result; assert.equal(sole.code, 0, sole.error);
  await release(sole.text); assert.equal(used(rs).length, 0);
  const badWeight = await claim(workers[0], 'shared', '0').result;
  assert.notEqual(badWeight.code, 0); assert(/positive integer/.test(badWeight.error));
  pass('real concurrent clients: mixed weights fill capacity, a setting increase admits a waiter, solo drains every slot');

  await soloStarvation3182();
  // Issues 947, 2057 and 2389: main and B may take GPU work; C to L refuse by flag or by folder.
  const lanes = [['', 'C:\\v\\board\\repo', ''], ['B', 'C:\\v\\board_b\\repo', ''], ['', 'C:\\v\\board_c\\repo', 'C'],
    ['', 'C:\\v\\board_d\\repo', 'D'], ['', 'C:\\v\\board_e\\repo', 'E'], ['', 'C:\\v\\board_f\\repo', 'F'],
    ['C', '/tmp/x', 'C'], ['D', '/tmp/x', 'D'], ['E', '/tmp/x', 'E'], ['F', '/tmp/x', 'F'],
    ['', '/home/v/board_f/repo/sub', 'F'], ['', '/tmp/board_fx', '']];
  for (const l of 'GHIJKL') {
    lanes.push([l, '/tmp/x', l], ['', `/home/v/board_${l.toLowerCase()}/repo`, l]);
  }
  lanes.push(['M', '/home/v/board_m/repo', '']);
  for (const [flag, cwd, want] of lanes) assert.equal(codeOnlyLane(flag, cwd), want, `lane ${flag || '-'} at ${cwd}`);
  const codex = fs.readFileSync(path.join(pc, 'codex_issue.bat'), 'utf8');
  for (const [dir, board] of [['build_b', 'board'], ['build_c', 'board_b'], ['build_d', 'board_c'], ['build_e', 'board_d'],
    ['build_f', 'board_e'], ['build_g', 'board_f'], ['build_h', 'board_g'], ['build_i', 'board_h'], ['build_j', 'board_i'], ['build_k', 'board_j'], ['build_l', 'board_k'], ['build_m', 'board_l']]) {
    assert.equal(laneForBuild(dir).board, board, 'runner maps ' + dir + ' to ' + board);
  }
  pass('lane selection: main and B take GPU work, C to L refuse; each tools copy maps to its own board folder');

  for (const name of ['codex_issue', 'work_issue']) {
    const bat = fs.readFileSync(path.join(pc, name + '.bat'), 'utf8');
    assert(bat.includes('PC_GPU_ISSUE=%N%'));
    if (name === 'codex_issue') assert(codex.includes('codex-lane') && codex.includes('set "PC_GPU_LANE=%%K"'));
    else for (const lane of 'CDEFGHIJKL') assert(bat.includes('PC_GPU_LANE=' + lane));
    assert(fs.readFileSync(path.join(pc, name + '.ps1'), 'utf8').includes('tmo.bat'));
    const task = fs.readFileSync(path.join(pc, name + '.ps1'), 'utf8');
    assert(task.includes('PC_GPU_RAM_GB') && task.includes('PC_GPU_VRAM_GB'));
  }
  const lb = fs.readFileSync(path.join(pc, 'jobs/look_bench.bat'), 'utf8');
  assert(!lb.includes('GEQ 60 goto gpufree'));
  assert(fs.readFileSync(path.resolve(pc, '../recipe/2_shape_ref.bat'), 'utf8').includes('PC_GPU_WEIGHT=2'));
  pass('runner context, generated task guidance, watchdog release and look bench wiring');

  if (process.platform === 'win32') await windowsWatchdog();
  else console.log('SKIP Windows watchdog integration (runs on Windows standing checks)');
  console.log(`PASS GPU slot checks (${passed} groups)`);
}

async function liveClaimWaits() {
  const tx = (fn, check) => { check?.(); return fn(); };
  const identify = pids => new Map(pids.filter(pid => pid !== 9).map(pid => [pid, identity(pid)]));
  const solo = { ...holder(1, 'solo'), issue: 'timing run' };
  function setup(name) {
    const home = path.join(root, name);
    put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
    return new Slots(home, identify);
  }
  for (const queued of [false, true]) {
    const slots = setup(queued ? 'queued-solo-wait' : 'active-solo-wait');
    if (queued) assert(await slots.step({ ...holder(3), issue: 'render' }, undefined, { tx }));
    assert.equal(!!await slots.step(solo, undefined, { tx }), !queued);
    assert.equal(slots.read('gpu_solo').token, solo.token);

    const waits = [];
    const clock = fakeClock(() => {
      if (clock.t === 301000) assert(!slots.snapshot('2').size, 'shared claimed early');
      if (queued && clock.t === 310000) slots.write('gpu_slot_1', solo);
    });
    slots.identify = pids => {
      if (clock.t === 325000) {
        // Release during the lookup. The changed snapshot needs one more poll, even past 300 s.
        slots.write('gpu_slot_1', null);
        slots.write('gpu_solo', null);
      }
      return identify(pids);
    };
    const result = await admit(slots, holder(2), { waitSeconds: 300, clock, tx, onWait: line => waits.push([clock.t, line]) });
    assert.equal(result.token, '2');
    assert.equal(clock.t, 326000);
    assert.deepEqual(waits, [60, 120, 180, 240, 300].map(s =>
      [s * 1000, `WAIT behind ${queued ? 'render (shared), ' : ''}timing run (solo)`]));
  }
  pass('shared waits past 300 s behind a live active or queued solo claim, logs its blockers, and admits on release');

  const dead = setup('dead-solo-wait');
  dead.write('gpu_slot_1', holder(9, 'solo'));
  dead.write('gpu_solo', holder(9, 'solo'));
  capacity(dead.root, 0); // The old claim is cleaned up. Without VRAM, there is still no reason to extend the wait.
  const deadClock = fakeClock();
  await fails(admit(dead, holder(2), { waitSeconds: 300, clock: deadClock, tx }), /admission timed out after 300 seconds/);
  assert.equal(deadClock.t, 300000);
  assert.equal(used(dead).length, 0);
  assert.equal(dead.read('gpu_solo'), null);

  const orphan = setup('dead-owner-live-child');
  orphan.write('gpu_slot_1', { ...holder(9), child: identity(3) });
  assert.equal(await orphan.step(solo, undefined, { tx }), null);
  const orphanClock = fakeClock();
  await fails(admit(orphan, holder(2), { waitSeconds: 300, clock: orphanClock, tx }), /admission timed out after 300 seconds/);
  assert.equal(orphanClock.t, 300000);
  assert.equal(orphan.read('gpu_slot_1').child.pid, 3, 'the surviving child must keep its claim');
  pass('a stale solo claim is cleaned up, and a dead owner does not extend the 300 s wait even if its child is still live');

  // Issue 3182: time behind a live solo claim does not count, for a shared or a solo waiter; the solo's own watchdog
  // ceiling bounds it. LIGHT3062R3 timed out after 3600 s behind other jobs' 34 to 123 minute solo steps.
  for (const mode of ['shared', 'solo']) {
    const long = setup('live-solo-long-' + mode);
    assert(await long.step(solo, undefined, { tx }));
    const longClock = fakeClock(() => { if (longClock.t === 7380000) long.write('gpu_slot_1', null), long.write('gpu_solo', null); });
    const admitted = await admit(long, { ...holder(2, mode), issue: 'next step' }, { waitSeconds: 300, clock: longClock, tx });
    assert.equal(admitted.token, '2');
    assert.equal(longClock.t, 7380000, mode + ' waiter must wait out a 123 minute live solo step and then start');
  }
  const ended = setup('live-solo-then-gate');
  assert(await ended.step(solo, undefined, { tx }));
  const endedClock = fakeClock(() => {
    if (endedClock.t === 5000000) { ended.write('gpu_slot_1', null); ended.write('gpu_solo', null); put(path.join(ended.root, 'gpu_go.txt'), 'GPU not cleared'); }
  });
  await fails(admit(ended, { ...holder(2, 'solo'), issue: 'next step' }, { waitSeconds: 300, clock: endedClock, tx }),
    /timed out after 300 seconds \(plus 5000 s behind live solo work\)/);
  assert.equal(endedClock.t, 5300000, 'only the time not behind live solo work counts toward the 300 s');
  // Artoo on PR 3186: one verified solo hold, then process lookups that keep failing. The pause lasts 30 s past the last
  // verdict, then the clock runs and the waiter times out without GPU access.
  const blind = setup('live-solo-then-blind');
  assert(await blind.step(solo, undefined, { tx }));
  const blindClock = fakeClock();
  const seeing = blind.identify;
  let looks = 0;
  blind.identify = pids => { if (++looks > 1) throw new Error('simulated lookup failure'); return seeing(pids); };
  await fails(admit(blind, { ...holder(2, 'solo'), issue: 'next step' }, { waitSeconds: 300, clock: blindClock, tx }),
    /timed out after 300 seconds \(plus 30 s behind live solo work\)/);
  assert.equal(blindClock.t, 330000, 'no-verdict polls may extend the wait by the 30 s grace only');
  assert(!blind.snapshot('2').size, 'a blind waiter never gets the GPU');
  pass('time behind a live solo claim does not count toward the wait (shared and solo waiters); other holds still do; ' +
    'a lost verdict resumes the clock after 30 s');

  // Issue 3195 (replaces Artoo on PR 2892's 300 s limit here): LIGHT3062R3 try 3 timed out its solo step after 3600 s
  // behind IDLE3157R4B, a long shared job admitted before the wait; 3157 ended about a minute later. Draining shared work
  // admitted before the wait does not count, since the pending solo stops anything new starting.
  const soloWait = setup('solo-behind-shared');
  assert(await soloWait.step({ ...holder(3), issue: 'IDLE3157R4B' }, undefined, { tx }));
  const waits = [];
  const soloWaitClock = fakeClock(() => { if (soloWaitClock.t === 3660000) soloWait.write('gpu_slot_1', null); });
  const drainedIn = await admit(soloWait, { ...holder(4, 'solo'), issue: 'control fleet c26' },
    { waitSeconds: 3600, clock: soloWaitClock, tx, onWait: line => waits.push(line) });
  assert.equal(drainedIn.token, '4');
  assert.equal(soloWaitClock.t, 3660000, 'the solo starts when the shared job admitted before it ends, past the 3600 s limit');
  assert(waits.some(line => /WAIT behind IDLE3157R4B \(shared\) \(draining time: jobs admitted before this wait, clock paused\)/.test(line)),
    'the wait log must mark draining time: ' + waits[0]);
  pass('issue 3195: a solo waiter draining a shared job admitted before its wait is admitted when that job ends, past the timeout');

  // A claim that appears after the wait began does not pause the clock, nor does a capacity hold once the drain is done.
  const late = setup('solo-behind-late-shared');
  assert(await late.step({ ...holder(3), issue: 'early render' }, undefined, { tx }));
  const lateClock = fakeClock(() => {
    if (lateClock.t === 1000000) { late.write('gpu_slot_1', null); late.write('gpu_slot_2', { ...holder(1), issue: 'late render' }); }
  });
  await fails(admit(late, { ...holder(4, 'solo'), issue: 'timing run' }, { waitSeconds: 300, clock: lateClock, tx }),
    /timed out after 300 seconds \(plus 1000 s draining jobs admitted before this wait\)/);
  assert.equal(lateClock.t, 1300000, 'only the drain of the early job is paused');
  assert.equal(late.read('gpu_solo'), null, 'timeout must release the pending solo reservation');
  const short = setup('solo-drain-then-ram');
  assert(await short.step({ ...holder(3), issue: 'render' }, undefined, { tx }));
  const shortClock = fakeClock(() => {
    if (shortClock.t === 2000000) { short.write('gpu_slot_1', null); capacity(short.root, 0); }
  });
  await fails(admit(short, { ...holder(4, 'solo'), issue: 'timing run' }, { waitSeconds: 300, clock: shortClock, tx }),
    /timed out after 300 seconds \(plus 2000 s draining/);
  assert.equal(shortClock.t, 2300000, 'a VRAM shortfall alone counts toward the timeout');
  // A dead owner's claim does not pause the drain clock.
  const stale = setup('solo-behind-dead-shared');
  stale.write('gpu_slot_1', { ...holder(9), issue: 'dead render', child: identity(3) });
  const staleClock = fakeClock();
  await fails(admit(stale, { ...holder(4, 'solo'), issue: 'timing run' }, { waitSeconds: 300, clock: staleClock, tx }),
    /admission timed out after 300 seconds$/);
  assert.equal(staleClock.t, 300000);
  pass('issue 3195: a later claim, a capacity hold after the drain and a dead owner\'s claim keep the clock running');
}

async function soloStarvation3182() {
  const tx = (fn, check) => { check?.(); return fn(); };
  const live = new Set();
  const identify = pids => new Map(pids.filter(pid => live.has(pid)).map(pid => [pid, identity(pid)]));
  const job = (pid, issue, extra = {}) => { live.add(pid); return { ...holder(pid), issue, ...extra }; };
  function setup(name) {
    const home = path.join(root, name);
    put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
    capacity(home, 10);
    return new Slots(home, identify);
  }
  // Five staged jobs each have one render live. A solo step marks itself pending at once, so no job starts another
  // render, and it gets the GPU as soon as the five renders end, not after the five jobs end.
  const staged = setup('3182-staged');
  for (let pid = 11; pid <= 15; pid++) assert(await staged.step(job(pid, 'render ' + pid), undefined, { tx }));
  const timing = job(20, 'LIGHT timing', { mode: 'solo' });
  assert.equal(await staged.step(timing, undefined, { tx }), null);
  assert.equal(staged.read('gpu_solo').token, '20', 'the solo step must mark itself pending on its first look');
  assert.equal(await staged.soloBusy(), true, 'a pending solo step must hold new queue dispatch');
  assert.equal(await staged.step(job(16, 'render 16'), undefined, { tx }), null, 'a new render must wait behind the pending solo');
  for (let pid = 11; pid <= 14; pid++) await staged.release(String(pid));
  assert.equal(await staged.step(timing, undefined, { tx }), null);
  await staged.release('15');
  assert(await staged.step(timing, undefined, { tx }), 'solo must start at the next render boundary');
  assert.equal(await staged.step(job(17, 'render 17'), undefined, { tx }), null, 'renders wait while solo measures');
  await staged.release('20');
  assert(await staged.step(job(17, 'render 17'), undefined, { tx }));
  pass('issue 3182: a solo step inside a staged job marks itself pending and starts within one render of the others');

  // A shared queue job's booking between its stages is not GPU work. The solo waits for the live stage only, and the
  // queue job's next stage waits behind the solo instead of keeping it out until the whole job ends.
  const queued = setup('3182-shared-queue');
  const booking = job(30, 'EXPORT queue', { queue: true });
  assert(await queued.step(booking, undefined, { tx }));
  const stage = job(31, 'EXPORT stage', { queueToken: '30' });
  assert(await queued.step(stage, undefined, { tx }));
  const probe = job(40, 'timing probe', { mode: 'solo' });
  assert.equal(await queued.step(probe, undefined, { tx }), null, 'solo must wait for the live stage');
  await queued.release('31');
  const nextStage = job(32, 'EXPORT stage 2', { queueToken: '30' });
  assert.equal(await queued.step(nextStage, undefined, { tx }), null, 'the queue job\'s next stage must wait behind the pending solo');
  assert(await queued.step(probe, undefined, { tx }), 'solo must start between the queue job\'s stages');
  assert.equal(await queued.step(nextStage, undefined, { tx }), null, 'the next stage waits while solo measures');
  await queued.release('40');
  assert(await queued.step(nextStage, undefined, { tx }), 'the queue job resumes after the solo step');
  pass('issue 3182: a solo step waits for live stages only, and a shared queue job\'s next stage waits behind it');

  // Artoo on PR 3186: with room for one demand only, the idle booking's declared need must not keep the solo out while
  // that job's next stage is held behind the solo, or both wait until the solo times out.
  const tight = setup('3182-tight-vram');
  capacity(tight.root, 1);
  assert(await tight.step(job(60, 'BAKE queue', { queue: true }), undefined, { tx }));
  assert(await tight.step(job(61, 'BAKE stage 1', { queueToken: '60' }), undefined, { tx }));
  const tightSolo = job(62, 'timing probe', { mode: 'solo' });
  assert.equal(await tight.step(tightSolo, undefined, { tx }), null);
  await tight.release('61');
  const tightNext = job(63, 'BAKE stage 2', { queueToken: '60' });
  assert.equal(await tight.step(tightNext, undefined, { tx }), null, 'the next stage waits behind the pending solo');
  assert(await tight.step(tightSolo, undefined, { tx }), 'the solo starts with room for its own demand');
  assert.equal(await tight.step(tightNext, undefined, { tx }), null, 'no overlap while solo measures');
  await tight.release('62');
  assert(await tight.step(tightNext, undefined, { tx }), 'the queue job resumes after the solo step');
  pass('issue 3182: under room for one demand, a solo step and a shared job\'s next stage both complete, without overlap');

  // A solo queue job keeps its own gpu_solo booking while its timing stage runs and after that stage ends.
  const soloQueue = setup('3182-solo-queue');
  const soloJob = job(50, 'SPEED queue', { queue: true, mode: 'solo' });
  assert(await soloQueue.step(soloJob, undefined, { tx }));
  const soloStage = job(51, 'SPEED stage', { queueToken: '50', mode: 'solo' });
  assert(await soloQueue.step(soloStage, undefined, { tx }));
  assert.equal(soloQueue.read('gpu_solo').token, '50');
  await soloQueue.release('51');
  assert.equal(soloQueue.read('gpu_solo').token, '50', 'the solo queue job must still hold gpu_solo');
  assert.equal(await soloQueue.soloBusy(), true);
  pass('issue 3182: a solo queue job\'s own timing stage passes its booking and leaves it in place');

  // The dispatch hold: the watcher asks gpu_slots.js solo-busy before starting any queue job.
  const common = fs.readFileSync(path.join(pc, 'runner_common.ps1'), 'utf8');
  const hold = /function Get-QueueDispatchHold\(\$root, \$job\) \{[\s\S]*?\n\}/.exec(common)[0];
  assert.equal((hold.match(/Get-QueueSoloHold \$root/g) || []).length, 2, 'both dispatch paths must check the solo claim');
  assert.match(/function Get-QueueSoloHold\(\$root\) \{[\s\S]*?\n\}/.exec(common)[0], /solo-busy/);
  pass('issue 3182: queue dispatch holds while a solo step waits or runs');

  // The lint: a forced solo step that times nothing is flagged, through call :label too; timing, headless and a
  // stated reason pass.
  const { lintText } = require(path.join(pc, 'solo_steps_lint.js'));
  const look = 'call "%JW%" run 3600 "%JW_GODOT%" --path "%OJ_REPO%\\godot" %LB% -- --out x > "%O%\\look.txt" 2>&1';
  const bat = (...lines) => ['@echo off', 'set "LB=--windowed res://bench/look_bench.tscn"', ...lines].join('\r\n');
  assert.equal(lintText(bat('set "PC_GPU_MODE=solo"', 'call :one', 'set "PC_GPU_MODE="', 'exit /b 0', ':one', look, 'exit /b 0')).length, 1);
  assert.equal(lintText(bat('set "PC_GPU_MODE=solo"', look.replace('%LB%', '--bench timing.json'), 'set "PC_GPU_MODE="')).length, 0);
  assert.equal(lintText(bat('set "PC_GPU_MODE=solo"', look.replace('%LB%', '--headless --script res://x.gd'))).length, 0);
  assert.equal(lintText(bat('rem PC_GPU_SOLO_WHY=load timing', 'set "PC_GPU_MODE=solo"', look)).length, 0);
  assert.equal(lintText(bat('set "PC_GPU_MODE=solo"', 'set "PC_GPU_MODE="', look)).length, 0);
  assert.match(lintText(bat('set "PC_GPU_MODE=shared"', look))[0], /requires a nonempty PC_GPU_SHARED_WHY/);
  assert.equal(lintText(bat('set "PC_GPU_SHARED_WHY=  "', 'set "PC_GPU_MODE=shared"', look)).length, 1);
  assert.equal(lintText(bat('rem set "PC_GPU_SHARED_WHY=not an assignment"', 'set "PC_GPU_MODE=shared"', look)).length, 1);
  assert.equal(lintText(bat('set "PC_GPU_SHARED_WHY=picture only" & set PC_GPU_MODE=shared', look)).length, 0);
  const { lintFiles, defaultFiles } = require(path.join(pc, 'solo_steps_lint.js'));
  assert.deepEqual(lintFiles(defaultFiles()), [], 'GPU steps lint found a problem in a live job bat');
  pass('GPU steps lint checks unneeded solo claims and shared override reasons in live job bats');
}

async function lookupContention() {
  const home = path.join(root, 'lookup');
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  capacity(home, 2);
  const lookupTimes = [];
  const clock = fakeClock(() => assert.equal(slots.read('gpu_slot_1').token, '1'));
  const slots = new Slots(home, pids => {
    lookupTimes.push(clock.now());
    if (lookupTimes.length === 1) throw new Error('simulated process lookup timeout');
    return new Map(pids.filter(pid => pid !== 1).map(pid => [pid, identity(pid)]));
  });
  slots.write('gpu_slot_1', holder(1));
  slots.write('gpu_slot_2', holder(2));
  await admit(slots, holder(3), { waitSeconds: 3, clock });
  assert.deepEqual(lookupTimes, [0, 1000], 'failed lookup must leave the claim and retry a second later');
  await slots.release('3');

  // Three waiters all see a dead watchdog in the old snapshot. During their
  // lookups the child is registered and another holder releases its slot.
  const pending = [];
  const waitingSlots = new Slots(home, pids => new Promise(resolve => {
    pending.push(() => resolve(new Map(pids.filter(pid => pid !== 1).map(pid => [pid, identity(pid)]))));
  }));
  slots.write('gpu_slot_1', holder(1));
  const waiters = [3, 4, 5].map(pid => waitingSlots.step(holder(pid)));
  await until(() => pending.length === waiters.length);
  await slots.update('1', 'track', [identity(6)]);
  await slots.release('2');
  for (const finish of pending) finish();
  assert.deepEqual(await Promise.all(waiters), [null, null, null], 'stale lookups must not change claims');
  assert.equal(slots.read('gpu_slot_1').child.pid, 6);
  assert.equal(slots.read('gpu_slot_2'), null);
  assert.equal(await slots.step({ ...holder(3), weight: 2 }), null, 'registered child must still hold its slot');

  let releaseChecks = 0;
  const releaseClock = fakeClock(() => assert.equal(slots.read('gpu_slot_1').child.pid, 6));
  const releasing = new Slots(home, () => {
    if (releaseChecks++ === 0) throw new Error('simulated process lookup timeout');
    return new Map();
  });
  await releasing.release('1', { clock: releaseClock });
  assert.equal(releaseChecks, 2);
  assert.equal(slots.read('gpu_slot_1'), null);
  pass('slow lookups leave track and release free, changed snapshots retry, and failed lookups never clear a claim');
}

async function windowsWatchdog() {
  const home = path.join(root, 'watchdog');
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  function fakeExecutable(source, name) {
    const target = path.join(home, name);
    // Always copy: hard links to node.exe and blender.exe left in kept TEMP scratch pushed node.exe to NTFS's
    // 1023-link limit on the PC (issue 1854), and a running exe's links cannot be deleted.
    fs.copyFileSync(source, target);
    return target;
  }
  const probe = path.join(home, 'probe.js');
  put(probe, `const fs = require('fs'); const { Slots } = require(${JSON.stringify(helper)});
const slots = new Slots(${JSON.stringify(home)});
const claims = slots.names().filter(n => n !== 'gpu_solo').map(n => slots.read(n)).filter(Boolean);
const marker = process.argv[2];
fs.writeFileSync(marker + '.tmp', JSON.stringify({ claims, pid: process.pid, weightEnv: process.env.PC_GPU_WEIGHT, modeEnv: process.env.PC_GPU_MODE }));
fs.renameSync(marker + '.tmp', marker);
setTimeout(()=>process.exit(Number(process.argv[3])), Number(process.argv[4]));`);
  function start(exe, args, extra = {}, seconds = 1) {
    const p = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(pc, 'run_timeout.ps1')], {
      cwd: root, windowsHide: true, env: { ...process.env, ...fixtureEnv(home), PC_RUNNER_TEST: '1',
        PC_GPU_LANE: '', PC_GPU_MODE: 'shared', PC_GPU_WEIGHT: '', PC_GPU_ISSUE: '847', PC_GPU_WAIT_SECONDS: '300', PC_TEST_POLL_MS: '30',
        PC_TEST_TIMEOUT_LOG: path.join(home, 'timeouts.log'), TMO_REPO: '', TMO_OUT: '', TMO_LOG: '',
        JOB_DIR: '', TMO_ARGS: `${seconds} "${exe}" ${args}`, ...extra }
    });
    children.push(p);
    let output = ''; p.stdout.on('data', b => { output += b; }); p.stderr.on('data', b => { output += b; });
    p.result = new Promise((resolve, reject) => {
      onTestChildError(p, reject); p.on('exit', code => resolve({ code, output }));
    });
    return p;
  }
  const run = (exe, args, extra) => start(exe, args, extra).result;
  const marker = path.join(home, 'started.txt');
  const rs = new Slots(home);
  const notStarted = path.join(home, 'admission_started.txt');
  put(path.join(home, 'gpu_go.txt'), 'GPU not cleared');
  const admission = await run(process.execPath, `"${probe}" "${notStarted}" 0 0`, { PC_GPU_WAIT_SECONDS: '1' });
  assert.equal(admission.code, 126, admission.output);
  assert.match(admission.output, /GPU admission timed out after 1 seconds/);
  assert(!fs.existsSync(notStarted));
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  pass('Windows watchdog returns a separate admission failure without starting the command');
  for (const [code, delay, expect] of [[7, 0, 7], [0, 5000, 124]]) {
    const r = await run(process.execPath, `"${probe}" "${marker}" ${code} ${delay}`, { PC_GPU_WEIGHT: '2' });
    assert.equal(r.code, expect, r.output); assert(fs.existsSync(marker));
    const observed = JSON.parse(fs.readFileSync(marker, 'utf8'));
    assert.equal(observed.claims.length, 1); assert.equal(observed.claims[0].needs.vram, 8);
    assert(observed.claims.every(c => c.child?.pid === observed.pid && c.child.startTime && c.child.exe),
      'the child must be registered before it runs');
    assert(!observed.weightEnv && !observed.modeEnv, 'a forced load must not leak to nested commands');
    assert.equal(rs.read('gpu_slot_1'), null); assert.equal(rs.read('gpu_slot_2'), null);
  }
  const failed = await run(path.join(home, 'missing.exe'), '', { PC_GPU_WEIGHT: '2' });
  assert.equal(failed.code, 125, failed.output); assert.equal(rs.read('gpu_slot_1'), null);
  assert.equal(rs.read('gpu_slot_2'), null);
  const denied = await run(process.execPath, `"${probe}" "${path.join(home, 'denied.txt')}" 0 0`, { PC_GPU_LANE: 'C' });
  assert.notEqual(denied.code, 0); assert(!fs.existsSync(path.join(home, 'denied.txt')));
  const invalidMarker = path.join(home, 'invalid_started.txt');
  const invalid = await run(process.execPath, `"${probe}" "${invalidMarker}" 0 0`, { PC_GPU_WEIGHT: '0' });
  assert.notEqual(invalid.code, 0); assert(!fs.existsSync(invalidMarker));
  const fakeBlender = fakeExecutable(process.execPath, 'blender.exe');
  const blended = await run(fakeBlender, `"${probe}" "${marker}" 0 0`, { PC_GPU_MODE: '' });
  assert.equal(blended.code, 0, blended.output);
  assert.equal(JSON.parse(fs.readFileSync(marker, 'utf8')).claims[0].needs.vram, 8, 'Blender defaults to 8 GiB');
  put(path.join(home, 'gpu_go.txt'), 'GPU not cleared');
  const cpuOnly = await run(fakeBlender, `"${probe}" "${marker}" 0 0`, { PC_GPU_MODE: 'none', PC_GPU_WEIGHT: '2', PC_GPU_WAIT_SECONDS: '1' });
  assert.equal(cpuOnly.code, 0, cpuOnly.output);
  assert.doesNotMatch(cpuOnly.output, /GPU: .*claim/);
  assert.equal(JSON.parse(fs.readFileSync(marker, 'utf8')).claims.length, 0);
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  pass('Windows watchdog runs CPU-only Blender with zero claims while the GPU gate is closed');
  capacity(home, 3);
  const custom = await run(process.execPath, `"${probe}" "${marker}" 0 0`, { PC_GPU_WEIGHT: '3' });
  assert.equal(custom.code, 0, custom.output);
  assert.equal(JSON.parse(fs.readFileSync(marker, 'utf8')).claims[0].needs.vram, 12);
  assert.equal(used(rs).length, 0);
  pass('Windows watchdog uses weights and live capacity, clears nested overrides, releases on exit/timeout/start failure, refuses lane C and invalid weights');

  for (const [jobDir, label] of [['job 1193', 'job 1193'], ['', 'probe.js']]) {
    const named = await run(process.execPath, `"${probe}" "${marker}" 0 0`, { PC_GPU_ISSUE: '', JOB_DIR: jobDir });
    assert.equal(named.code, 0, named.output);
    assert.equal(JSON.parse(fs.readFileSync(marker, 'utf8')).claims[0].issue, label);
  }
  const anonymous = await run(process.execPath, '-e "process.exit(99)"', { PC_GPU_ISSUE: ' ' });
  assert.equal(anonymous.code, 125, anonymous.output);
  assert.match(anonymous.output, /set PC_GPU_ISSUE or JOB_DIR/);
  assert.equal(used(rs).length, 0);
  pass('Windows watchdog resolves a missing issue label before launching and refuses anonymous launches');

  capacity(home, 1);
  const brokenKiller = path.join(home, 'failed_kill.cmd');
  put(brokenKiller, '@echo off\r\nexit /b 1\r\n');
  for (const failedKill of [false, true]) {
    const lifeMarker = path.join(home, failedKill ? 'failed_kill.json' : 'dead_watchdog.json');
    const extra = failedKill ? { PC_TEST_TASKKILL: brokenKiller, PC_TEST_FAIL_KILL: '1' } : {};
    const watchdog = start(process.execPath, `"${probe}" "${lifeMarker}" 0 10000`, extra, failedKill ? 1 : 30);
    await until(() => fs.existsSync(lifeMarker));
    const { pid: childPid } = JSON.parse(fs.readFileSync(lifeMarker, 'utf8'));
    try {
      const [stopped] = await Promise.all([watchdog.result, failedKill ? undefined : killTestChild(watchdog)]);
      assert.notEqual(stopped.code, 0, stopped.output);
      assert(testPidExists(childPid), 'the probe must outlive its watchdog');
      const held = rs.read('gpu_slot_1');
      if (failedKill) {
        assert.match(stopped.output, /KILL FAILED: surviving PIDs/);
        assert.equal(held.state, 'orphaned_child');
        assert.deepEqual(held.survivors, [held.child]);
        assert.match(fs.readFileSync(path.join(home, 'timeouts.log'), 'utf8'), /retaining claim .* as orphaned_child/);
      } else { assert.equal(held.child.pid, childPid); }
      const release = await client(['release', home, held.token]).result;
      assert.notEqual(release.code, 0); assert.match(release.error, /live child/);
      const blocked = await client(['acquire', home, 'other', String(process.pid), 'shared'], { PC_GPU_WAIT_SECONDS: '1' }).result;
      assert.notEqual(blocked.code, 0); assert.match(blocked.error, /admission timed out/);
    } finally {
      killTestPid(childPid);
    }
    const next = await client(['acquire', home, 'other', String(process.pid), 'shared']).result;
    assert.equal(next.code, 0, next.error);
    assert.equal((await client(['release', home, next.text]).result).code, 0);
    assert.equal(rs.read('gpu_slot_1'), null);
  }
  pass('Windows watchdog loss and failed kills hold capacity until the real surviving child exits');

  // Node under a different name is a fake Godot executable: it writes a marker instead of
  // rendering. This exercises automatic classification through the real watchdog.
  const fakeGodot = fakeExecutable(fakeBlender, 'Godot_fake.exe');
  const held = await client(['acquire', home, '847', String(process.pid), 'shared']).result;
  assert.equal(held.code, 0, held.error);
  const soloMarker = path.join(home, 'solo_started.txt');
  const measuring = run(fakeGodot, `"${probe}" "${soloMarker}" 0 100 res://bench/scene_gate.tscn`, { PC_GPU_MODE: '' });
  await until(() => !!rs.read('gpu_solo'));
  await sleep(1200); // longer than the command limit; queue time must not consume it
  assert(!fs.existsSync(soloMarker), 'measurement started alongside shared work');
  const arrival = client(['acquire', home, '847', String(process.pid), 'shared']);
  await sleep(150); assert(!arrival.done, 'solo waiter let new work in');
  await client(['release', home, held.text]).result;
  const measured = await measuring; assert.equal(measured.code, 0, measured.output);
  assert(fs.existsSync(soloMarker));
  const next = await arrival.result; assert.equal(next.code, 0, next.error);
  await client(['release', home, next.text]).result;
  assert.equal(rs.read('gpu_solo'), null); assert.equal(rs.read('gpu_slot_1'), null);
  pass('Windows automatic timing claim waits solo, blocks arrivals, excludes queue time and releases after measurement');
}
function reportFailure(error) { console.error(error.stack); process.exitCode = 1; }
main().catch(reportFailure).finally(async () => {
  await Promise.all(children.map(async child => {
    try {
      await killTestChild(child);
    } catch (error) {
      reportFailure(error);
      // A refused kill must fail the test, not keep the test runner alive on open handles.
      child.unref();
      for (const stream of child.stdio) stream?.destroy();
    }
  }));
});
