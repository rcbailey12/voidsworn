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
const { spawn } = require('child_process');
const { EventEmitter } = require('events');
const { killTestChild, killTestPid, onTestChildError, testPidExists } = require('./test_teardown');
const pc = path.resolve(__dirname, '../../../tools/pc');
const helper = path.join(pc, 'gpu_slots.js');
const { Slots: RealSlots, modeFor, weightFor, claimLabel, codeOnlyLane, laneForBuild, admit, needsFor, transaction, reserveSetupDisk, releaseSetupDisk,
  JOB_WAIT_SECONDS, OLD_TOOLS_WAIT_MS, PEAK_HISTORY_FILE, PEAK_HISTORY_LIMIT, MIN_PEAK_SAMPLES, normalizeBatKey, parsePeakHistory,
  readPeakHistory, recordPeakHistory, lastPeakForBat, checkStagedRamAsk, timingClaimPresent } = require(helper);
const { fixtureEnv, readings } = require('./gpu_test_fixture');
class Slots extends RealSlots {
  constructor(root, identify, options) { super(root, identify, { measure: () => readings(root), ...options }); }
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
const used = slots => slots.names().filter(name => /^gpu_slot_/.test(name) && slots.read(name));
const waitingSolo = slots => slots.names().some(name => name.startsWith('gpu_wait_') && slots.read(name)?.mode === 'solo');
async function sharedDiskBudget() {
  const home = path.join(root, 'shared-disk');
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  const GiB = 2 ** 30;
  let disk = 60;
  const identify = pids => new Map(pids.map(pid => [pid, identity(pid)]));
  const slots = new Slots(home, identify, { measure: () => ({ ram: 64, vram: 16, disk, diskFloor: 30 }) });
  const token = '00000000-0000-0000-0000-000000000123';
  const setup = (id = token, tx) => reserveSetupDisk(home, {
    token: id, job: 'look.bat', phase: 'setup', plan: 'warm', attempt: 1, ownerPid: 1
  }, { identify, tx, floor: 42, readVolumes: () => new Map([['C:\\', disk * GiB], ['T:', 67 * GiB]]) });
  const step = { ...holder(2), jobKey: 'look.bat', queueToken: token, needs: { ram: 1, vram: 1, diskBytes: 12 * GiB } };
  const other = { ...holder(3), jobKey: 'look.bat', queueToken: '00000000-0000-0000-0000-000000000456' };
  const duringLookup = await slots.step(other, other, { tx: async commit => {
    assert((await setup()).ok);
    return transaction(commit);
  } });
  assert.equal(duringLookup, null, 'a new setup reservation invalidates a pending step snapshot');
  assert.equal(await slots.step(other), null, 'different attempt cannot spend setup space, even with the same batch name');
  assert.equal(await slots.step({ ...step, needs: { ...step.needs, diskBytes: 18 * GiB } }), null,
    'the larger of the two asks must still clear the strict floor');
  assert(await slots.step(step), 'one attempt can render inside its own setup budget');
  disk = 67;
  assert((await setup(other.queueToken)).ok, 'setup and render together count only once on C:');
  await releaseSetupDisk(home, other.queueToken);
  await releaseSetupDisk(home, token);
  disk = 60;
  const hold = await setup(other.queueToken);
  assert.equal(hold.ok, false, 'setup must respect the live GPU step');
  assert.equal(hold.required, 66 * GiB);
  assert((await setup()).ok, 'same owner also fits in reverse order');
  await releaseSetupDisk(home, token);
  await slots.release(step.token);
  let commits = 0;
  const changed = await setup(token, async commit => {
    if (!commits++) assert(await slots.step(other));
    return transaction(commit);
  });
  assert.equal(commits, 2, 'setup repeats the lookup when a GPU step starts before commit');
  assert.equal(changed.ok, false, 'unmeasured live steps keep their warm allowance');
  await slots.release(other.token);
  assert((await setup()).ok);
  await releaseSetupDisk(home, token);
  pass('setup and GPU steps share disk in either order, once per attempt');
}
async function freshBenchProgress() {
  const home = path.join(root, 'fresh-bench');
  const out = path.join(home, 'job', 'out_1');
  const ledger = path.join(home, 'queue', 'logs', 'setup_disk.json');
  const left = () => JSON.parse(fs.readFileSync(ledger))[0].volumes[0].remainingBytes;
  const GiB = 2 ** 30;
  for (const dir of [out, path.join(home, 'build')]) fs.mkdirSync(dir, { recursive: true });
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  const env = { OJ_OUT: out, OJ_JOB: 'bench', PC_GPU_QUEUE_TOKEN: '', PC_GPU_QUEUE_MODE: '',
    LB_FRESH: '1', TMO_SHARED_RENDER_OUT: out, TEMP: home, TMP: home, PC_GPU_WAIT_SECONDS: '10' };
  const setup = await client(['disk-guard', home, 'setup', process.pid], env).result;
  assert.equal(setup.code, 0, setup.text + setup.error);
  assert.equal(left(), 52 * GiB);
  const render = async (owner, bytes) => {
    const claim = await client(['acquire', home, 'bench', process.pid, 'shared'], {
      ...env, LB_IMPORT_OWNER_PID: String(owner), PC_GPU_DISK_BYTES: bytes
    }).result;
    assert.equal(claim.code, 0, claim.text + claim.error);
    assert.match(claim.error, /GPU admit/);
    assert.equal((await client(['release', home, claim.text], env).result).code, 0);
    return claim.error;
  };
  assert.match(await render(1, ''), /DISK_HOLD/, 'a refused report still lets the watchdog run');
  assert.equal(left(), 52 * GiB);
  put(path.join(home, 'gpu_test_resources.json'), JSON.stringify({ disk: 81 }));
  assert.match(await render(process.pid, ''), /DISK_OK.*after_bench_import.*"lowered":true/);
  assert.equal(left(), 12 * GiB, 'missing receipt uses warmSlotGiB');
  assert(fs.existsSync(path.join(out, 'disk_lowered.txt')), 'a later head checkout must recheck');
  assert.equal((await client(['disk-release', home, 'direct', process.pid], env).result).code, 0);

  // Colab has a queue token and no OJ_OUT. The watchdog reports the exact receipt it just read.
  const job = 'review.bat', token = '00000000-0000-0000-0000-000000003921';
  const queued = await reserveSetupDisk(home, { job, token, phase: 'setup', plan: 'cold', attempt: 1, ownerPid: process.pid },
    { readVolumes: () => new Map([['C:\\', 500 * GiB]]) });
  assert(queued.ok, JSON.stringify(queued));
  const [lease] = JSON.parse(fs.readFileSync(ledger));
  put(path.join(home, 'queue', 'running', job), 'fixture');
  put(path.join(home, 'queue', 'logs', job + '.status.json'), JSON.stringify({
    status: 'running', attempt: 1, worker: { pid: lease.pid, start: lease.startTime }
  }));
  Object.assign(env, { OJ_OUT: '', PC_GPU_QUEUE_JOB: job, PC_GPU_QUEUE_TOKEN: token, PC_GPU_QUEUE_MODE: 'staged' });
  assert.equal(left(), 52 * GiB);
  const bytes = Math.ceil(0.13 * GiB);
  assert.match(await render(process.pid, String(bytes)), /DISK_OK.*"lowered":true.*GPU admit/s);
  assert.equal(left(), bytes, 'use the exact receipt read by the watchdog');
  await releaseSetupDisk(home, token);
  pass('direct and queued fresh bench progress precedes admission, with measurement, fallback and refusal');
}
async function main() {
  if (process.argv.includes('--timing-queue-only')) { await soloWarmQueue3280(); return; }
  await freshBenchProgress();
  await sharedDiskBudget();
  await oldToolsAfterProgress();
  await peakRamHistory3471();
  await timingClaimGate3471();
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
  assert.equal(await slots.soloBusy(), false, 'draining does not claim the card');
  assert.equal(await slots.windowOpen(), true, 'an open window holds new GPU steps');
  assert.equal(await slots.windowOpen({ measuringOnly: true }), false, 'draining does not pause code lanes');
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
  for (const name of ['gpu_slot_1', 'gpu_solo', 'gpu_timing_window']) put(path.join(recoveryRoot, name), '{"half":');
  put(path.join(recoveryRoot, 'gpu_slot_2.tmp-interrupted'), '{"half":');
  assert(await recovering.step(holder(1)));
  assert.equal(recovering.read('gpu_slot_1').pid, 1);
  const archives = fs.readdirSync(recoveryRoot).filter(name => /^gpu_slot_corrupt_/.test(name));
  assert.equal(archives.length, 3);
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
  const pcFacts = require(path.join(pc, 'facts.json'));
  assert.equal(Object.hasOwn(pcFacts.gpu, 'trellisRamGiB'), false, 'retired trellisRamGiB stays removed from facts.json');
  assert.equal(pcFacts.ramFloorGb, 8, 'ramFloorGb stays 8 GiB');
  assert.equal(pcFacts.gpu.defaultRamGiB, 1, 'defaultRamGiB stays 1 GiB');
  assert.deepEqual(needsFor('Trellis', 1), { ram: 1, vram: 4 }, 'Trellis label uses defaultRamGiB with no legacy special case');
  assert.deepEqual(needsFor('trellis_job', 1, '0', '0'), { ram: 1, vram: 4 }, 'zero asks on Trellis label take normal defaults');
  assert.deepEqual(needsFor('Trellis', 2, '6', '8'), { ram: 6, vram: 8 }, 'explicit RAM and VRAM needs still apply');
  assert.deepEqual(needsFor('blender', 2), { ram: 1, vram: 8 }, 'weighted defaults stay intact');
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
  function classifyAsync(args, requested = '', why = '') {
    return new Promise((resolve, reject) => {
      const p = spawn(process.execPath, [helper, 'classify'], {
        windowsHide: true,
        env: { ...process.env, PC_GPU_MODE: requested, PC_GPU_SHARED_WHY: why }
      });
      let out = '', err = '';
      p.stdout.on('data', b => { out += b; });
      p.stderr.on('data', b => { err += b; });
      p.on('error', reject);
      p.on('close', code => code === 0 ? resolve(JSON.parse(out)) : reject(new Error(err || `classify exit ${code}`)));
      p.stdin.end(JSON.stringify({ exe: gd, args, cwd: root, requested }));
    });
  }
  async function classifyAll(items) {
    const out = new Array(items.length);
    let next = 0;
    const worker = async () => { while (next < items.length) { const i = next++; out[i] = await classifyAsync(...items[i]); } };
    await Promise.all(Array.from({ length: Math.min(6, items.length) }, worker));
    return out;
  }
  const reason = 'picture probe shares a script with timing';
  const benches = [timingArgs + ' --measure', timingArgs + ' --bench', '--script res://scene_gate.gd -- --measure', 'res://bench/scene_gate.tscn'];
  const cli3242 = await classifyAll([
    [skyArgs],
    [timingArgs],
    [timingArgs, 'shared'],
    [timingArgs, 'shared', '  '],
    [timingArgs, '', 'reason alone does not override'],
    [timingArgs, 'solo', 'explicit solo still wins'],
    ['--headless ' + timingArgs, 'shared', 'headless has no GPU claim'],
    [timingArgs, 'shared', reason],
    ...benches.map(bench => [bench, 'shared', reason]),
  ]);
  assert.equal(cli3242[0].mode, 'shared');
  assert.equal(cli3242[1].mode, 'solo');
  assert.equal(cli3242[2].mode, 'solo');
  assert.equal(cli3242[3].mode, 'solo');
  assert.equal(cli3242[4].mode, 'solo');
  assert.equal(cli3242[5].mode, 'solo');
  assert.equal(cli3242[6].mode, '');
  const override = cli3242[7];
  assert.equal(override.mode, 'shared');
  // Artoo on PR 3252: a reason never shares an explicit bench flag or known bench entry point.
  benches.forEach((bench, i) => assert.equal(cli3242[8 + i].mode, 'solo', bench));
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

  // The three watchdog lines in #3280, with the pinned job bats' args expanded. The slice and drop-lines pins
  // are not in this checkout. Reproduce the attached timing source and the copied-out shots script, respectively.
  put(path.join(project, 'bench/slice_vigil_prism.tscn'), '[ext_resource path="res://bench/slice_vigil_prism.gd"]');
  put(path.join(project, 'bench/slice_vigil_prism.gd'), 'func _timing_part():\n\tvar now := Time.get_ticks_usec()\n');
  const copiedShots = path.join(root, 'drop_lines_3067.gd');
  put(copiedShots, 'extends SceneTree\n');
  const windowed = '--rendering-method forward_plus --windowed --resolution 1920x1080';
  const fixed = windowed + ' --fixed-fps 60 --disable-vsync';
  const slice = `--path "${project}" ${fixed} res://bench/slice_vigil_prism.tscn`;
  const postfx = `--path "${game}" ${windowed} res://bench/battle_post_fx_bench.tscn`;
  const steps = [
    ['head postfx DECALS', `${postfx} -- --out "${root}/head/postfx/DECALS" --treat DECALS`, 'solo'],
    ['control beats solo', `${slice} -- --part beats --out "${root}/control/beats_solo" --commit 4787fc08`, ''],
    ['head shots', `--path "${project}" ${fixed} --script "${copiedShots}" -- --part shots --out "${root}/head/shots" --commit fbafe1c3 --seed 1206 --no-tips`, 'solo']
  ];
  const lookScene = `--path "${game}" ${windowed} res://bench/look_bench.tscn`;
  const cli3280 = await classifyAll([
    ...steps.map(([, args, requested]) => [args, requested]),
    [steps[0][1]],
    [`${slice} -- --part beats --crowd`],
    [`${slice} -- --part silhouette`],
    [`${slice} -- --part timing --res 1080`],
    [`${slice} -- --part timing --res 2160`, 'shared', 'not a picture'],
    [`${postfx} -- --out "${root}" --timing`],
    [`${lookScene} -- --part moments`],
    [`${lookScene} -- --part moments --measure`],
    [`${postfx} -- --out "${root}" --benchmark`],
  ]);
  steps.forEach(([step], i) => assert.equal(cli3280[i].mode, 'shared', `step ${step} start gpu=shared (watchdog)`));
  assert.equal(cli3280[3].mode, 'shared', 'DECALS stays shared even after its stale mode mark is removed');
  assert.equal(cli3280[4].mode, 'shared');
  assert.equal(cli3280[5].mode, 'shared');
  assert.equal(cli3280[6].mode, 'solo');
  assert.equal(cli3280[7].mode, 'solo');
  assert.equal(cli3280[8].mode, 'solo');
  assert.equal(cli3280[9].mode, 'shared');
  assert.equal(cli3280[10].mode, 'solo', 'an explicit bench flag wins over the picture shortcut');
  assert.equal(cli3280[11].mode, 'solo');
  pass('3280: the three reported watchdog steps are shared, but the actual slice and postfx timing modes are solo');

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
  await until(() => waitingSolo(rs));
  await killTestChild(workers[3]);
  await until(() => cancelled.done, 20000);
  const cancelResult = await cancelled.result;
  assert.notEqual(cancelResult.code, 0); assert.match(cancelResult.error, /cancelled/i);
  assert(!waitingSolo(rs), 'cancellation removes the waiting step');
  workers[3] = spawn(process.execPath, ['-e', 'setInterval(()=>{},1000)'], { windowsHide: true });
  children.push(workers[3]);
  // A paused PC still stops a draining waiter.
  let sawReservation = false;
  const soloClock = fakeClock(() => {
    if (waitingSolo(rs)) sawReservation = true;
    put(path.join(raceRoot, 'gpu_go.txt'), 'GPU not cleared');
  });
  const waiterIdentity = (await rs.identify([workers[3].pid])).get(workers[3].pid);
  await fails(admit(rs, { ...holder(workers[3].pid, 'solo'), ...waiterIdentity, token: 'timed-solo', weight: 1 },
    { waitSeconds: 2, clock: soloClock }), /admission timed out after 2 seconds/);
  assert(sawReservation, 'the timing step never registered as waiting');
  assert(!waitingSolo(rs), 'timeout removes the waiting step');
  put(path.join(raceRoot, 'gpu_go.txt'), 'GPU cleared');
  pass('pending solo releases on cancellation and on admission timeout');
  assert.equal(JOB_WAIT_SECONDS, 3600);
  const solo = claim(workers[3], 'solo');
  await until(() => waitingSolo(rs));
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
  const longer = await client(['acquire', raceRoot, '1100', String(process.pid), 'shared'],
    { PC_GPU_WAIT_SECONDS: '5401' }).result;
  assert.equal(longer.code, 0, longer.error);
  await release(longer.text);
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
  await until(() => waitingSolo(rs));
  await release(lightLoad.text); await release(heavyLoad.text);
  await sleep(300); assert(!weightedSolo.done, 'solo ignored the fourth slot');
  await release(raised.text);
  const sole = await weightedSolo.result; assert.equal(sole.code, 0, sole.error);
  await release(sole.text); assert.equal(used(rs).length, 0);
  const badWeight = await claim(workers[0], 'shared', '0').result;
  assert.notEqual(badWeight.code, 0); assert(/positive integer/.test(badWeight.error));
  pass('real concurrent clients: mixed weights fill capacity, a setting increase admits a waiter, solo drains every slot');

  await soloStarvation3182();
  await soloWarmQueue3280();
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
  // Issue 3921: a fresh bench's admission hold (126) must reach the queue as 126, which it records as gpu_wait_timeout.
  const review = fs.readFileSync(path.join(pc, 'jobs/colab_review_bench.ps1'), 'utf8');
  assert(/ExitCode'\] -in @\(126, 128, 129\)\) \{ exit /.test(review), 'colab_review_bench forwards exit 126');
  assert(lb.includes('exit /b 126') && /126 \{ 'gpu_wait_timeout' \}/.test(fs.readFileSync(path.join(pc, 'runner_common.ps1'), 'utf8')));
  assert(fs.readFileSync(path.resolve(pc, '../recipe/2_shape_ref.bat'), 'utf8').includes('PC_GPU_WEIGHT=2'));
  pass('runner context, generated task guidance, watchdog release and look bench wiring');

  if (process.platform === 'win32') await windowsWatchdog();
  else console.log('SKIP Windows watchdog integration (runs on Windows standing checks)');
  console.log(`PASS GPU slot checks (${passed} groups)`);
}

async function oldToolsAfterProgress() {
  const home = path.join(root, 'old-tools-progress');
  const current = path.join(home, 'tools_live', 'current.txt');
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  put(current, 'v1');
  capacity(home, 2);
  const live = new Set([1, 2, 3, 4]);
  const identify = pids => new Map(pids.filter(pid => live.has(pid)).map(pid => [pid, identity(pid)]));
  let now = 0;
  const openSlots = () => new Slots(home, identify, { now: () => now });
  const slots = openSlots();
  const queueToken = '00000000-0000-0000-0000-000000000001';
  const job = { jobKey: 'two-step.bat', toolsVersion: 'v1', queueToken };
  const first = { ...holder(1), ...job }, second = { ...holder(2), ...job };
  assert(await slots.step(first));
  await slots.trackProcess(first.token, 3);
  live.delete(3); // Step 1's command passed and its watchdog released the claim.
  await slots.release(first.token);
  assert.deepEqual(used(slots), []);

  // Separate watchdogs open independent Slots instances and share only the on-disk state.
  const waiting = openSlots(), options = { waiting: true };
  capacity(home, 0);
  assert.equal(await waiting.step(second, second, options), null);
  put(current, 'v2');
  now += OLD_TOOLS_WAIT_MS + 1;
  assert.equal(await waiting.step(second, second, options), null, 'step 2 waits on the original tools');
  assert.equal(waiting.requeueReceipt(queueToken), null, 'the queue worker has no receipt to replay step 1');
  capacity(home, 2);
  assert.equal((await waiting.step(second, second, options)).toolsVersion, 'v1');
  await waiting.release(second.token);

  // Even the same batch filename may yield on a fresh attempt with no GPU progress.
  const single = { ...holder(4), ...job, queueToken: '00000000-0000-0000-0000-000000000002' };
  capacity(home, 0);
  assert.equal(await waiting.step(single, single, options), null);
  now += OLD_TOOLS_WAIT_MS + 1;
  await fails(admit(waiting, single, { waitSeconds: 5, clock: fakeClock() }), /requeued on current tools/);
  assert.equal(waiting.read('gpu_wait_' + single.token), null);
  assert.deepEqual(waiting.requeueReceipt(single.queueToken), { jobKey: job.jobKey, from: 'v1', to: 'v2' });
  assert.equal(await waiting.recordProgress(single, { step: 'late cpu step', kind: 'cpu' }), false,
    'recording progress after a requeue receipt does not undo the requeue');

  // Issue 3394 run 2: a passed gpu=none step (import, ship cache, export, CPU check) also pins the batch.
  live.add(5);
  live.add(6);
  const cpuToken = '00000000-0000-0000-0000-000000000003';
  const cpuJob = { jobKey: 'cpu-then-solo.bat', toolsVersion: 'v1', queueToken: cpuToken };
  const cliRecord = await client(['record-progress', home, 'head import', 'cpu'], {
    PC_GPU_QUEUE_JOB: cpuJob.jobKey, PC_GPU_QUEUE_TOKEN: cpuToken,
  }).result;
  assert.equal(cliRecord.code, 0, cliRecord.error);
  const soloAfterCpu = { ...holder(5, 'solo'), ...cpuJob };
  capacity(home, 0);
  assert.equal(await waiting.step(soloAfterCpu, soloAfterCpu, options), null);
  now += OLD_TOOLS_WAIT_MS + 1;
  assert.equal(await waiting.step(soloAfterCpu, soloAfterCpu, options), null,
    'step 2 (solo) stays pinned on v1 after step 1 (gpu=none) passed');
  assert.equal(waiting.requeueReceipt(cpuToken), null,
    'no requeue receipt is written once a gpu=none step passed');
  capacity(home, 2);
  assert.equal((await waiting.step(soloAfterCpu, soloAfterCpu, options)).toolsVersion, 'v1');
  await waiting.release(soloAfterCpu.token);

  // A fresh attempt of the same batch with no passed step still yields after OLD_TOOLS_WAIT_MS.
  const noProgressSolo = { ...holder(6, 'solo'), ...cpuJob, queueToken: '00000000-0000-0000-0000-000000000004' };
  capacity(home, 0);
  assert.equal(await waiting.step(noProgressSolo, noProgressSolo, options), null);
  now += OLD_TOOLS_WAIT_MS + 1;
  await fails(admit(waiting, noProgressSolo, { waitSeconds: 5, clock: fakeClock() }), /requeued on current tools/);
  assert.equal(waiting.read('gpu_wait_' + noProgressSolo.token), null);
  assert.deepEqual(waiting.requeueReceipt(noProgressSolo.queueToken), { jobKey: cpuJob.jobKey, from: 'v1', to: 'v2' });
  pass('3394: a batch with any passed GPU or gpu=none step stays pinned, while a no-progress waiter still yields');
}

async function peakRamHistory3471() {
  const home = path.join(root, 'peak-history-3471');
  const tx = fn => fn();
  assert.deepEqual(parsePeakHistory(''), { bats: {} });
  assert.deepEqual(parsePeakHistory('{not valid json'), { bats: {} });
  assert.deepEqual(parsePeakHistory('{"bats":"bad"}'), { bats: {} });
  assert.equal(normalizeBatKey('C:\\q\\BAKE3139R6.BAT'), 'bake3139r6.bat');
  assert.equal(normalizeBatKey('not-a-bat.txt'), '');

  const parsed = parsePeakHistory(JSON.stringify({
    bats: {
      'BAKE3139R6.BAT': [
        { at: 't1', peak_ws_mb: 100, peak_private_mb: 80, duration_s: 10 },
        { at: 't2', peak_ws_mb: 200, peak_private_mb: 180, duration_s: 20 },
        { at: 't3', peak_ws_mb: 300, peak_private_mb: 280, duration_s: 30 },
        { at: 't4', peak_ws_mb: 400, peak_private_mb: 380, duration_s: 40 },
        { at: 't5', peak_ws_mb: 500, peak_private_mb: 480, duration_s: 50 },
        { at: 't6', peak_ws_mb: 600, peak_private_mb: 580, duration_s: 60 },
        { at: 'bad', peak_ws_mb: -5, peak_private_mb: 10, duration_s: 1 }
      ]
    }
  }));
  assert.equal(parsed.bats['bake3139r6.bat'].length, PEAK_HISTORY_LIMIT);
  assert.deepEqual(parsed.bats['bake3139r6.bat'].map(row => row.peak_ws_mb), [200, 300, 400, 500, 600]);

  for (let i = 1; i <= 7; i++) {
    await recordPeakHistory(home, 'BAKE3139R6.bat', {
      at: `2026-12-09T06:0${i}:00.000Z`,
      peak_ws_mb: i * 300,
      peak_private_mb: i * 250,
      duration_s: i * 15,
      samples: i + 1,
      ask_ram_gb: 6
    }, { tx });
  }
  assert(fs.existsSync(path.join(home, PEAK_HISTORY_FILE)));
  const stored = readPeakHistory(home);
  assert.deepEqual(stored.bats['bake3139r6.bat'].map(row => row.peak_ws_mb), [900, 1200, 1500, 1800, 2100]);
  assert.equal(lastPeakForBat(home, 'bake3139r6.bat').peak_ws_mb, 2100);
  assert.equal(lastPeakForBat(home, 'bake3139r6.bat').samples, 8);
  assert.equal(await recordPeakHistory(home, 'BAKE3139R6.bat', {
    at: '2026-12-09T06:09:00.000Z', peak_ws_mb: 0, peak_private_mb: 0, duration_s: 0.2
  }, { tx }), null);
  assert.equal(await recordPeakHistory(home, 'BAKE3139R6.bat', {
    at: '2026-12-09T06:10:00.000Z', peak_ws_mb: 45, peak_private_mb: 30, duration_s: 1.0, samples: MIN_PEAK_SAMPLES - 1
  }, { tx }), null);
  assert.equal(lastPeakForBat(home, 'BAKE3139R6.bat').peak_ws_mb, 2100, 'zero-peak and too-few-samples entries must not overwrite measured history');
  assert.equal(checkStagedRamAsk(home, 'too-few.bat', 6, {
    mode: 'staged',
    history: { bats: { 'too-few.bat': [{ at: 't', peak_ws_mb: 45, peak_private_mb: 30, duration_s: 1, samples: 1 }] } }
  }), null, 'history entry with too few samples must not trigger a >2x warning');

  const over = checkStagedRamAsk(home, 'BAKE3139R6.bat', 6, { mode: 'staged' });
  assert(over && over.warning.includes('BAKE3139R6.bat') && over.warning.includes('2100 MB'));
  assert.equal(checkStagedRamAsk(home, 'BAKE3139R6.bat', 4, { mode: 'staged' }), null, '4 GiB (4096 MB) is <= 2x 2100 MB');
  assert.equal(checkStagedRamAsk(home, 'BAKE3139R6.bat', 6, { mode: 'shared' }), null, 'only staged asks warn');
  assert.equal(checkStagedRamAsk(home, 'exact2x.bat', 6, {
    mode: 'staged',
    history: { bats: { 'exact2x.bat': [{ at: 't', peak_ws_mb: 3072, peak_private_mb: 2500, duration_s: 10 }] } }
  }), null, 'exact 2x must not warn');

  // Admission must remain unchanged: 8 GiB floor + 6 GiB ask = 14 GiB still holds at 10.6 GiB free RAM.
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  put(path.join(home, 'gpu_test_resources.json'), JSON.stringify({ ram: 10.6, vram: 16, disk: 500, diskFloor: 60 }));
  const slots = new Slots(home, pids => new Map(pids.map(pid => [pid, identity(pid)])));
  assert.equal(slots.ramFloorGiB, 8, '8 GiB RAM floor stays unchanged (R539)');
  const reports = [];
  const stagedHolder = { ...holder(1), queueMode: 'staged', jobKey: 'BAKE3139R6.bat', needs: { ram: 6, vram: 8 } };
  await fails(admit(slots, stagedHolder, { waitSeconds: 1, clock: fakeClock(), tx, report: line => reports.push(line) }),
    /admission timed out after 1 seconds/);
  assert(reports.some(line => /GPU RAM ask warning BAKE3139R6\.bat:.*2100 MB/.test(line)), 'staged ask >2x peak warns during admission');
  assert(reports.some(line => /GPU hold .*RAM/.test(line)), 'admission still holds at 8 GiB floor + 6 GiB ask');

  put(path.join(home, 'gpu_test_resources.json'), JSON.stringify({ ram: 14.5, vram: 16, disk: 500, diskFloor: 60 }));
  const okReports = [];
  const admitted = await admit(slots, { ...stagedHolder, token: 'admit-ok' }, {
    waitSeconds: 5, clock: fakeClock(), tx, report: line => okReports.push(line)
  });
  assert.equal(admitted.token, 'admit-ok');
  assert.equal(okReports.filter(line => /GPU RAM ask warning/.test(line)).length, 1);
  await slots.release('admit-ok', { tx });

  // Corrupt history file must fail safe and never block admission.
  fs.writeFileSync(path.join(home, PEAK_HISTORY_FILE), '{corrupt');
  assert.equal(slots.checkStagedRamAsk('BAKE3139R6.bat', 6, 'staged'), null);
  assert(await slots.step({ ...holder(2), queueMode: 'staged', jobKey: 'BAKE3139R6.bat', needs: { ram: 6, vram: 8 } }, undefined, { tx }));
  await slots.release('2', { tx });
  pass('3471: peak RAM history keeps last 5 per bat, warns on staged ask >2x without changing admission or 8 GiB floor');
}

// Issue 3471 run 3: the RAM sampler reads the same claim files admission reads and skips while any timing claim exists.
async function timingClaimGate3471() {
  const home = path.join(root, 'timing-gate-3471');
  fs.mkdirSync(home, { recursive: true });
  const slots = new Slots(home, pids => new Map(pids.map(pid => [pid, identity(pid)])));
  assert.equal(timingClaimPresent(home), '', 'no claim files: no timing claim');
  slots.write('gpu_slot_1', { ...holder(11), issue: 'picture render' });
  assert.equal(timingClaimPresent(home), '', 'a shared picture claim is not a timing claim');
  slots.write('gpu_slot_2', { ...holder(12, 'solo'), issue: 'frame-time bench' });
  assert.match(timingClaimPresent(home), /timing claim gpu_slot_2 \(frame-time bench\)/);
  slots.write('gpu_slot_2', null);
  slots.write('gpu_solo', null);
  assert.equal(timingClaimPresent(home), '', 'a released (empty) solo file is not a claim');
  slots.write('gpu_solo', { ...holder(13, 'solo'), issue: 'older tools solo' });
  assert.match(timingClaimPresent(home), /timing claim gpu_solo/);
  slots.write('gpu_solo', null);
  slots.write('gpu_wait_bench', { ...holder(14, 'solo'), issue: 'waiting bench', heldAt: 1, order: 1 });
  assert.match(timingClaimPresent(home), /timing claim gpu_wait_bench/, 'a waiting timing step counts too');
  fs.unlinkSync(path.join(home, 'gpu_wait_bench'));
  slots.write('gpu_timing_window', { tokens: ['next-bench'] });
  assert.equal(timingClaimPresent(home), 'gpu_timing_window open', 'an open timing window counts while the card drains');
  slots.write('gpu_timing_window', null);
  assert.equal(timingClaimPresent(home), '');
  put(path.join(home, 'gpu_slot_3'), '{not json');
  assert.equal(timingClaimPresent(home), 'unreadable claim gpu_slot_3', 'an unreadable claim fails closed');
  fs.unlinkSync(path.join(home, 'gpu_slot_3'));
  put(path.join(home, 'gpu_timing_window'), '{not json');
  assert.equal(timingClaimPresent(home), 'unreadable gpu_timing_window');
  fs.unlinkSync(path.join(home, 'gpu_timing_window'));
  assert.equal(timingClaimPresent(path.join(home, 'missing')), '', 'a missing root has no claims');

  // A peak whose sampler skipped ticks may have missed the real peak: kept in history, never used for the 2x warning.
  const tx = fn => fn();
  await recordPeakHistory(home, 'partial.bat', { at: 'a', peak_ws_mb: 1000, peak_private_mb: 900, duration_s: 60, samples: 6 }, { tx });
  await recordPeakHistory(home, 'partial.bat', { at: 'b', peak_ws_mb: 200, peak_private_mb: 150, duration_s: 60, samples: 3,
    skipped_ticks: 4 }, { tx });
  assert.equal(lastPeakForBat(home, 'partial.bat').skipped_ticks, 4);
  assert.equal(lastPeakForBat(home, 'partial.bat', null, { fullOnly: true }).peak_ws_mb, 1000);
  const warned = checkStagedRamAsk(home, 'partial.bat', 6, { mode: 'staged' });
  assert(warned && warned.peakWsMb === 1000, 'the 2x check uses the last fully sampled peak, not the partial one');
  assert.equal(parsePeakHistory(JSON.stringify({ bats: { 'x.bat': [{ at: 't', peak_ws_mb: 1, peak_private_mb: 1, duration_s: 1,
    skipped_ticks: -1 }] } })).bats['x.bat'], undefined, 'a negative skipped count is not a valid entry');
  pass('3471 run 3: timing claim gate reads slot, solo, wait and window files (fail closed) and partial peaks never drive the 2x warning');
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
    assert.equal(await slots.windowOpen(), true);

    const waits = [];
    const clock = fakeClock(() => {
      if (clock.t === 301000) assert(!used(slots).some(name => slots.read(name).token === '2'), 'shared claimed early');
      if (queued && clock.t === 310000) {
        slots.clear('gpu_wait_1'); slots.write('gpu_slot_1', solo); slots.write('gpu_solo', solo);
      }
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
      [s * 1000, 'WAIT behind timing run (solo) (timing schedule)']));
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

  // Issue 3182: a verified timing hold pauses the resource wait. A solo waiter still has a total limit (3297).
  for (const mode of ['shared', 'solo']) {
    const long = setup('live-solo-long-' + mode);
    assert(await long.step(solo, undefined, { tx }));
    const longClock = fakeClock(() => { if (longClock.t === 7380000) long.write('gpu_slot_1', null), long.write('gpu_solo', null); });
    const waiting = admit(long, { ...holder(2, mode), issue: 'next step' }, { waitSeconds: 300, clock: longClock, tx });
    if (mode === 'solo') {
      await fails(waiting, /timed out at the 5700 second total solo wait limit/);
      assert.equal(longClock.t, 5700000);
      assert.equal(long.read('gpu_wait_2'), null, 'the capped solo leaves the queue');
      assert.equal(long.read('gpu_slot_1').token, solo.token, 'the live solo is not interrupted');
    } else {
      assert.equal((await waiting).token, '2');
      assert.equal(longClock.t, 7380000, 'a shared waiter still waits out the 123 minute live solo');
    }
  }
  const ended = setup('live-solo-then-gate');
  assert(await ended.step(solo, undefined, { tx }));
  const endedClock = fakeClock(() => {
    if (endedClock.t === 5000000) { ended.write('gpu_slot_1', null); ended.write('gpu_solo', null); put(path.join(ended.root, 'gpu_go.txt'), 'GPU not cleared'); }
  });
  await fails(admit(ended, { ...holder(2, 'solo'), issue: 'next step' }, { waitSeconds: 300, clock: endedClock, tx }),
    /timed out after 300 seconds \(plus 5000 s in timing scheduling\)/);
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
    /timed out after 300 seconds \(plus 30 s in timing scheduling\)/);
  assert.equal(blindClock.t, 330000, 'no-verdict polls may extend the wait by the 30 s grace only');
  assert(!used(blind).some(name => blind.read(name).token === '2'), 'a blind waiter never gets the GPU');
  pass('time behind a live solo claim does not count toward the wait (shared and solo waiters); other holds still do; ' +
    'a lost verdict resumes the clock after 30 s');

  // #3199: genuine resource shortfalls still count, but reaching the deadline and draining do not.
  const short = setup('solo-drain-then-ram');
  assert(await short.step({ ...holder(3), issue: 'render' }, undefined, { tx }));
  const shortClock = fakeClock(() => {
    if (shortClock.t === 2000000) { short.write('gpu_slot_1', null); capacity(short.root, 0); }
  });
  await fails(admit(short, { ...holder(4, 'solo'), issue: 'timing run' }, { waitSeconds: 300, clock: shortClock, tx }),
    /timed out after 300 seconds \(plus 2000 s in timing scheduling/);
  assert.equal(shortClock.t, 2300000, 'a VRAM shortfall alone counts toward the timeout');
  pass('3199: only the resource shortfall counts after the window drains');
}

async function soloStarvation3182() {
  const tx = (fn, check) => { check?.(); return fn(); };
  const identify = pids => new Map(pids.map(pid => [pid, identity(pid)]));
  const config = require(path.join(pc, 'facts.json'));
  const wait = config.gpu.timingWindowMaxWaitSeconds * 1000;
  assert.equal(wait, 5400000);
  const job = (pid, issue, extra = {}) => ({ ...holder(pid), issue, ...extra });
  let now = 0;
  function setup(name, queued = true) {
    const home = path.join(root, name);
    put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
    if (queued) put(path.join(home, 'queue/pictures.bat'), 'rem PC_GPU_QUEUE=staged');
    return new Slots(home, identify, { now: () => now });
  }
  for (const lateBefore of [false, true]) {
    now = 0;
    const slots = setup('deadline-' + lateBefore);
    const shared = job(3, 'short picture', { jobKey: 'picture-job' });
    const timing = job(4, 'oldest timing', { mode: 'solo' });
    const second = job(5, 'second timing', { mode: 'solo' });
    const clip = job(6, 'late long clip');
    assert(await slots.step(shared, undefined, { tx }));
    assert.equal(await slots.step(timing, undefined, { tx }), null);
    assert.equal(await slots.windowOpen(), false, 'merely waiting does not pause lanes G to L');
    for (now = 60000; now < wait; now += 60000) {
      await slots.release(shared.token, { tx });
      assert(await slots.step(shared, undefined, { tx }), 'short pictures must keep flowing before the deadline');
      if (now === 60000) assert.equal(await slots.step(second, undefined, { tx }), null);
    }
    if (lateBefore) {
      now = wait - 1;
      assert(await slots.step(clip, undefined, { tx }), 'the scheduler cannot know a clip will be long');
    }
    now = wait;
    assert.equal(await slots.windowOpen(), true);
    assert.equal(await slots.step(job(7, 'after-deadline picture'), undefined, { tx }), null);
    if (!lateBefore) assert.equal(await slots.step(clip, undefined, { tx }), null, 'a clip reaching admission at the deadline is too late');
    await slots.release(shared.token, { tx });
    if (lateBefore) {
      assert.equal(await slots.step(timing, undefined, { tx }), null, 'finish the last admitted clip');
      now += 1800000 - 1;
      await slots.release(clip.token, { tx });
    }
    assert.equal(await slots.step(second, undefined, { tx }), null, 'a younger timer cannot jump the oldest');
    assert(await slots.step(timing, undefined, { tx }));
    assert.equal(await slots.windowOpen({ measuringOnly: true }), true, 'the measurement pauses the configured code lanes');
    assert(now <= wait + 1800000, 'start within deadline plus the longest live step');
    assert.equal(used(slots).length, 1, 'measurement has the card alone');
    assert.equal(await slots.step(clip, undefined, { tx }), null, 'no shared work during a measurement');
    await slots.release(timing.token, { tx });
    assert(await slots.windowOpen(), 'the next held measurement keeps the window open at the step boundary');
    assert.equal(await slots.step(clip, undefined, { tx }), null, 'no shared work can slip between timing steps');
    assert(await slots.step(second, undefined, { tx }));
    await slots.release(second.token, { tx });
    assert.equal(await slots.windowOpen(), false);
    assert(await slots.step(clip, undefined, { tx }), 'shared work resumes after the timing window');
  }
  pass('3249: short picture stream, a late long clip on either side of the deadline, FIFO timing cohort and solo exclusivity');

  // Artoo on PR 3254 (7ee56e69): a due timing step that cannot fit even with the card drained keeps its place but never
  // closes the GPU to pictures that do fit. Nothing running, 20 GiB RAM, 16 GiB VRAM; the measurement needs 30 GiB RAM.
  now = 0;
  const big = setup('3254-solo-cannot-fit');
  put(path.join(big.root, 'gpu_test_resources.json'), JSON.stringify({ ram: 20, vram: 16 }));
  const huge = job(90, 'huge timing', { mode: 'solo', needs: { ram: 30, vram: 4 } });
  assert.equal(await big.step(huge, undefined, { tx }), null, 'the measurement is held for RAM');
  now = wait + 60000;
  assert.equal(await big.step(huge, undefined, { tx }), null, 'still held for RAM after its deadline');
  assert.equal(await big.windowOpen(), false, 'a due solo that cannot fit does not open the window');
  const fitting = job(91, 'picture that fits');
  assert(await big.step(fitting, undefined, { tx }), 'a picture that fits runs while the measurement cannot');
  await big.release(fitting.token, { tx });
  put(path.join(big.root, 'gpu_test_resources.json'), JSON.stringify({ ram: 64, vram: 16 }));
  assert(await big.step(huge, undefined, { tx }), 'the measurement runs first once RAM recovers');
  assert.equal(await big.step(job(92, 'picture during timing'), undefined, { tx }), null, 'no shared work during a measurement');
  await big.release(huge.token, { tx });
  pass('3254: a due timing step that cannot fit keeps its place without blocking pictures that fit');

  // Artoo recheck (93c7e8de): a window opened for two timers; RAM then drops so only the second fits. The second runs,
  // the first keeps its place and runs first among later timers once RAM is back.
  now = 0;
  const pair = setup('3254-two-timers-ram-drop');
  put(path.join(pair.root, 'gpu_test_resources.json'), JSON.stringify({ ram: 64, vram: 16 }));
  const firstT = job(93, 'first timing', { mode: 'solo', needs: { ram: 14, vram: 4 } });
  const secondT = job(94, 'second timing', { mode: 'solo', needs: { ram: 1, vram: 4 } });
  const blocker = job(95, 'picture running');
  assert(await pair.step(blocker, undefined, { tx }));
  assert.equal(await pair.step(firstT, undefined, { tx }), null);
  assert.equal(await pair.step(secondT, undefined, { tx }), null);
  now = wait;
  assert.equal(await pair.windowOpen(), true, 'both timers due: window opens');
  await pair.release(blocker.token, { tx });
  put(path.join(pair.root, 'gpu_test_resources.json'), JSON.stringify({ ram: 12, vram: 16 }));
  assert.equal(await pair.step(firstT, undefined, { tx }), null, 'the first no longer fits: held for RAM');
  assert(await pair.step(secondT, undefined, { tx }), 'the second fits and runs instead of the window sitting idle');
  await pair.release(secondT.token, { tx });
  put(path.join(pair.root, 'gpu_test_resources.json'), JSON.stringify({ ram: 64, vram: 16 }));
  assert(await pair.step(firstT, undefined, { tx }), 'the first runs once RAM is back');
  await pair.release(firstT.token, { tx });
  pass('3254: two-timer window with a RAM drop runs the timer that fits and keeps the other in line');

  // Artoo on PR 3186: a live batch that is between steps reserves nothing. With VRAM for one step, both jobs finish.
  now = 0;
  const tight = setup('3186-one-demand');
  capacity(tight.root, 1);
  const render = job(62, 'render', { jobKey: 'staged-batch' });
  const timing = job(63, 'timing probe', { mode: 'solo' });
  assert(await tight.step(render, undefined, { tx }));
  assert.equal(await tight.step(timing, undefined, { tx }), null);
  assert.equal(await tight.windowOpen(), false, 'a queued picture still gets an admission look');
  await tight.pictureQueueIdle(); // The watcher found no admissible batch.
  assert(await tight.windowOpen(), 'no ready picture work opens the window early');
  await tight.release(render.token, { tx });
  assert.equal(await tight.step({ ...render, token: 'next-render' }, undefined, { tx }), null);
  assert(await tight.step(timing, undefined, { tx }), 'an idle batch reserves no VRAM');
  await tight.release(timing.token, { tx });
  assert(await tight.step(render, undefined, { tx }));
  pass('3186: early window, tight VRAM, and two steps separated by an idle batch');

  // #3199: the time before a window and time draining a late step both exceed the old 3600 s cap.
  now = 0;
  const long = setup('3199-window-plus-drain');
  const clip = job(80, 'clip accepted before deadline');
  const clock = {
    now: () => now,
    async sleep(ms) {
      now += ms;
      if (now === wait - 1000) assert(await long.step(clip, undefined, { tx }));
      if (now === wait + 1800000) await long.release(clip.token, { tx });
    }
  };
  assert(await admit(long, job(81, 'measurement', { mode: 'solo' }), { waitSeconds: 3600, clock, tx }));
  assert.equal(now, wait + 1800000);
  pass('3199: timing survives over two hours of scheduling and starts immediately after drain');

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

async function soloWarmQueue3280() {
  const { queueSpec, runNext, scan } = require(path.join(pc, 'gpu_queue'));
  const home = path.join(root, '3280-warm-queue');
  const queue = path.join(home, 'queue');
  const checkoutCount = 6;
  const live = new Set([process.pid]); // the setup reservation follows the queue worker
  const slots = new Slots(home, pids => new Map(pids.filter(pid => live.has(pid)).map(pid => [pid, identity(pid)])),
    { now: () => 0 });
  put(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  for (const dir of ['running', 'done', 'logs']) fs.mkdirSync(path.join(queue, dir), { recursive: true });
  let stamp = 0;
  function add(label, mode, timingAfter) {
    const name = label + '.bat';
    const file = path.join(queue, name);
    put(file, `rem PC_GPU_QUEUE=${mode}\r\n${timingAfter ? `rem PC_GPU_TIMING_AFTER=${timingAfter}\r\n` : ''}exit /b 0\r\n`);
    const time = new Date(++stamp * 1000);
    fs.utimesSync(file, time, time);
    return name;
  }
  const running = () => fs.readdirSync(path.join(queue, 'running')).sort();
  const pending = () => fs.readdirSync(queue).filter(name => name.endsWith('.bat')).sort();
  const children = new Map();
  const completions = new Map();
  const claimed = [];
  const operate = (action, q, name) => {
    assert.equal(q, queue);
    if (action === 'queue-start') {
      if (running().length >= checkoutCount) throw Object.assign(new Error('no free warm checkout'), { code: 3 });
      claimed.push(name);
      fs.renameSync(path.join(q, name), path.join(q, 'running', name));
    } else {
      assert.equal(action, 'queue-finish');
      fs.renameSync(path.join(q, 'running', name), path.join(q, 'done', name));
    }
  };
  const dispatch = name => {
    let started;
    const ready = new Promise(resolve => { started = resolve; });
    const launch = () => {
      const child = new EventEmitter();
      children.set(name, child);
      return child;
    };
    const done = runNext(home, name, { slots, operate, launch, started });
    completions.set(name, done);
    return Promise.race([ready, done]);
  };
  const poll = () => scan(home, { slots, dispatch });
  const finish = async name => {
    children.get(name).emit('close', 0);
    assert.equal(await completions.get(name), 0);
  };
  const step = (pid, name, mode = 'shared') => {
    live.add(pid);
    return { ...holder(pid, mode), issue: name, jobKey: name.toLowerCase() };
  };

  const pictures = [add('picture-1', 'shared'), add('picture-2', 'staged')];
  const [a, b] = pictures.map((name, i) => step(i + 1, name));
  for (const picture of pictures) assert.equal(await poll(), picture);
  assert(await slots.step(a));
  assert(await slots.step(b));
  const solos = [1, 2, 3].map(n => add('solo-' + n, 'solo'));
  const morePictures = [add('picture-3', 'shared'), add('picture-4', 'staged'), add('picture-5', 'shared')];
  const [first, second, third] = solos;
  assert.equal(await poll(), first);
  assert.equal(await poll(), morePictures[0], 'only the first solo gets a checkout even before its watchdog waits');
  const firstTiming = step(3, first, 'solo');
  assert.equal(await slots.step(firstTiming), null, 'both pictures are still using the GPU');
  assert.equal(await slots.windowOpen(), false, 'the waiter has not opened its timing window yet');
  for (const picture of morePictures.slice(1)) assert.equal(await poll(), picture);
  assert.deepEqual(running(), [...pictures, first, ...morePictures].sort(), 'pictures can use every other checkout');
  assert.deepEqual(pending(), [second, third]);
  assert.deepEqual(claimed, [...pictures, first, ...morePictures], 'held solos did not spend an attempt');

  const stagedTiming = step(4, morePictures[1], 'solo');
  assert.equal(await slots.step(stagedTiming), null, 'an already-running staged job can join the timing line');
  assert.equal(await poll(), null, 'there are no more admissible picture batches');
  assert.equal(await slots.windowOpen(), true, 'deferred solos do not keep the timing window from opening');
  await slots.release(a.token);
  await slots.release(b.token);
  await finish(pictures[0]);
  assert.equal(await slots.step(stagedTiming), null, 'the staged job cannot jump the older timing waiter');
  assert(await slots.step(firstTiming));
  await slots.release(firstTiming.token);
  await finish(first);
  assert.equal(await poll(), null, 'the staged solo waiter now holds off another solo checkout');
  assert(await slots.step(stagedTiming));
  assert.equal(await poll(), null, 'the staged solo is still measuring');
  await slots.release(stagedTiming.token);
  assert.equal(await poll(), second, 'the next solo resumes in order after the timing window closes');
  await finish(second);
  assert.equal(await poll(), third);
  for (const name of [third, pictures[1], ...morePictures]) await finish(name);
  pass('3280: two shared steps, three queued solos, one solo checkout, and pictures fill the other slots');

  const staged = 'staged 6 8';
  const timingMark = after => `rem PC_GPU_QUEUE=${staged}\r\nrem PC_GPU_TIMING_AFTER=${after}\r\n`;
  for (const after of ['../pictures.bat', 'timer.bat', '']) {
    assert.throws(() => queueSpec(timingMark(after), 'timer.bat'), /PC_GPU_TIMING_AFTER/);
  }
  assert.throws(() => queueSpec(timingMark('pictures.bat').replace('staged', 'solo'), 'timer.bat'), /PC_GPU_TIMING_AFTER/);
  assert.throws(() => queueSpec(timingMark('pictures.bat') + 'rem PC_GPU_TIMING_AFTER=other.bat', 'timer.bat'), /PC_GPU_TIMING_AFTER/);

  // Make the timing wrappers older to prove they cannot claim while their own picture work is still running.
  const prefixes = ['stage-a', 'stage-b', 'stage-c'];
  const timers = prefixes.map(p => add(`${p}-timing`, staged, `${p}-pictures.bat`));
  const producers = prefixes.map(p => add(`${p}-pictures`, staged));
  const draining = [add('drain-1', 'shared'), add('drain-2', 'shared')];
  capacity(home, 4);
  for (const name of [...producers, ...draining]) assert.equal(await poll(), name);
  assert.deepEqual(pending(), timers, 'no timing continuation has entered setup');
  const stagedStep = (pid, name, mode) => ({ ...step(pid, name, mode), needs: { ram: 6, vram: 8 } });
  for (const [i, name] of producers.entries()) {
    const render = stagedStep(41 + i, name, 'shared');
    assert(await slots.step(render), 'the staged picture phase has no timing gate');
    await slots.release(render.token);
  }
  const drainSteps = draining.map((name, i) => step(21 + i, name));
  for (const active of drainSteps) assert(await slots.step(active));
  for (const name of producers) await finish(name);
  assert.equal(await poll(), timers[0]);
  const extraPictures = [add('extra-1', staged), add('extra-2', staged), add('extra-3', staged)];
  assert.equal(await poll(), extraPictures[0], 'the first timing checkout counts even before it has a waiter');
  const stagedTimers = timers.map((name, i) => stagedStep(31 + i, name, 'solo'));
  assert.equal(await slots.step(stagedTimers[0]), null, 'the first staged timing step waits for both shared steps');
  for (const picture of extraPictures.slice(1)) assert.equal(await poll(), picture);
  assert.deepEqual(running(), [...draining, timers[0], ...extraPictures].sort(), 'only one of three timing continuations holds a warm checkout');
  assert.deepEqual(pending(), timers.slice(1));
  assert(timers.slice(1).every(name => !claimed.includes(name)), 'no extra warm reservations or attempts while timing is busy');
  assert.equal(await poll(), null, 'held timing continuations do not prevent the first window from opening');
  await slots.release(drainSteps[0].token);
  assert.equal(await slots.step(stagedTimers[0]), null, 'one remaining shared step keeps the timing step waiting');
  await slots.release(drainSteps[1].token);
  for (const name of draining) await finish(name);
  assert(await slots.step(stagedTimers[0]));
  assert.equal(await poll(), timers[1], 'the next timing setup starts off GPU while the first measures');
  assert.equal(await poll(), null, 'only one additional timing checkout may prepare');
  assert.equal(await slots.step(stagedTimers[1]), null, 'the prepared job cannot measure alongside the current solo');
  await slots.release(stagedTimers[0].token);
  await finish(timers[0]);
  assert.equal(await poll(), null, 'the watcher gives pictures an admission pass between timing windows');
  assert(await slots.step(stagedTimers[1]), 'the next job gets the GPU after the first measurement releases');
  assert.equal(await poll(), timers[2], 'the last continuation now starts off-GPU setup');
  await slots.release(stagedTimers[1].token);
  await finish(timers[1]);
  for (const name of [timers[2], ...extraPictures]) await finish(name);
  pass('3297: staged picture phases run first, then one timing continuation prepares while another measures alone');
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
const claims = slots.names().filter(n => /^gpu_slot_/.test(n)).map(n => slots.read(n)).filter(Boolean);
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
  await until(() => waitingSolo(rs));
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

  // Issue 3394 run 2: real Windows watchdog records passed gpu=none steps and ignores failed ones.
  const cpuHome = path.join(root, 'watchdog-cpu-progress');
  const cpuCurrent = path.join(cpuHome, 'tools_live', 'current.txt');
  put(path.join(cpuHome, 'gpu_go.txt'), 'GPU cleared');
  put(cpuCurrent, 'v1');
  const passToken = '00000000-0000-0000-0000-000000000011';
  const failToken = '00000000-0000-0000-0000-000000000012';
  const cpuBatch = 'trim3065-watchdog.bat';
  const passedCpu = await run(process.execPath, '-e "process.exit(0)"', {
    PC_TEST_GPU_ROOT: cpuHome, PC_GPU_MODE: 'none', TMO_STEP: 'head ship cache',
    PC_GPU_QUEUE_JOB: cpuBatch, PC_GPU_QUEUE_TOKEN: passToken, PC_PREPARED_TOOLS_VERSION: 'v1',
  });
  assert.equal(passedCpu.code, 0, passedCpu.output);
  const progressFile = path.join(cpuHome, 'queue', 'logs', `${cpuBatch}.gpu-started.json`);
  assert.equal(JSON.parse(fs.readFileSync(progressFile, 'utf8')).queueToken, passToken,
    'passed gpu=none step writes attempt progress receipt through the watchdog');
  const failedCpu = await run(process.execPath, '-e "process.exit(1)"', {
    PC_TEST_GPU_ROOT: cpuHome, PC_GPU_MODE: 'none', TMO_STEP: 'failed cpu step',
    PC_GPU_QUEUE_JOB: cpuBatch, PC_GPU_QUEUE_TOKEN: failToken, PC_PREPARED_TOOLS_VERSION: 'v1',
  });
  assert.equal(failedCpu.code, 1, failedCpu.output);
  assert.equal(JSON.parse(fs.readFileSync(progressFile, 'utf8')).queueToken, passToken,
    'failed gpu=none step must not overwrite progress with the failed attempt token');
  let now = 0;
  const live = new Set([1, 2]);
  const identify = pids => new Map(pids.filter(pid => live.has(pid)).map(pid => [pid, identity(pid)]));
  const checkSlots = new Slots(cpuHome, identify, { now: () => now });
  capacity(cpuHome, 0);
  const pinnedSolo = { ...holder(1, 'solo'), jobKey: cpuBatch, toolsVersion: 'v1', queueToken: passToken };
  assert.equal(await checkSlots.step(pinnedSolo, pinnedSolo, { waiting: true }), null);
  put(cpuCurrent, 'v2');
  now += OLD_TOOLS_WAIT_MS + 1;
  assert.equal(await checkSlots.step(pinnedSolo, pinnedSolo, { waiting: true }), null,
    'watchdog-recorded gpu=none step keeps solo waiter pinned past OLD_TOOLS_WAIT_MS');
  assert.equal(checkSlots.requeueReceipt(passToken), null);
  const unpinnedSolo = { ...holder(2, 'solo'), jobKey: cpuBatch, toolsVersion: 'v1', queueToken: failToken };
  assert.equal(await checkSlots.step(unpinnedSolo, unpinnedSolo, { waiting: true }), null);
  now += OLD_TOOLS_WAIT_MS + 1;
  await fails(admit(checkSlots, unpinnedSolo, { waitSeconds: 5, clock: fakeClock() }), /requeued on current tools/);
  assert.deepEqual(checkSlots.requeueReceipt(failToken), { jobKey: cpuBatch, from: 'v1', to: 'v2' });
  pass('Windows watchdog pins a batch after a passed gpu=none step and still yields after a failed one');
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
