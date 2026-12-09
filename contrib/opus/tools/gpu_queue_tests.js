'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter, once } = require('node:events');
const { execFileSync, spawn, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const { OLD_TOOLS_WAIT_MS, REQUEUE_EXIT, Slots, admit, modeFor, transaction,
  readPeakHistory, lastPeakForBat } = require('../../../tools/pc/gpu_slots');
const { queueSpec, isTimingJob, runNext, launchBatch, scan, parseProcessTable, measureProcessTree,
  PeakRamSampler, spawnPowerShellSampler, DEFAULT_SAMPLE_INTERVAL_MS, MIN_PEAK_SAMPLES, sampleIntervalFor,
  findJobOutDir } = require('../../../tools/pc/gpu_queue');
const { lintBooking } = require('../../../tools/pc/solo_steps_lint');

async function throughputReplay(root) {
  // Two usable captures, each with a timing continuation. Synthetic minutes, not a live GPU benchmark.
  const modes = [];
  for (const before of [true, false]) {
    const home = path.join(root, before ? 'throughput-before' : 'throughput-after'), q = path.join(home, 'queue');
    for (const dir of ['running', 'logs', 'done']) fs.mkdirSync(path.join(q, dir), { recursive: true });
    const first = 'first-timing.bat', next = 'next-timing.bat', pictures = 'next-pictures.bat';
    fs.writeFileSync(path.join(q, 'done', pictures), 'usable picture fixture');
    fs.writeFileSync(path.join(q, 'running', first), 'rem PC_GPU_QUEUE=solo\n');
    fs.writeFileSync(path.join(q, next), `rem PC_GPU_QUEUE=staged\nrem PC_GPU_TIMING_AFTER=${pictures}\n`);
    let measuring = true;
    const slots = {
      ramFloorGiB: 4, cleared: () => true, measure: async () => ({ ram: 48, disk: 100, diskFloor: 30 }),
      requeueReceipt: () => null,
      soloQueueSteps: async () => ({ active: measuring ? [{ jobKey: first }] : [],
        // The old gate treats even an active measurement as an unconditional defer for the next setup.
        waiting: before && measuring ? [{ jobKey: next }] : [] }),
    };
    const operate = async (action, dir, name) => {
      if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));
      if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, 'done', name));
    };
    const launch = () => {
      const child = new EventEmitter();
      setImmediate(() => child.emit('close', 0));
      return child;
    };
    // First setup is 0 to 4, first measured render is 4 to 9. Second setup is 4 minutes.
    const early = await runNext(home, next, { slots, operate, launch });
    assert.equal(early, before ? 3 : 0);
    if (before) {
      measuring = false;
      fs.renameSync(path.join(q, 'running', first), path.join(q, 'done', first));
      assert.equal(await runNext(home, next, { slots, operate, launch }), 0);
    }
    const setupStart = early === 0 ? 4 : 9;
    // A tools refresh costs 2 minutes. Replay import only when the checkpoint proof misses (old path).
    const setupEnd = setupStart + 4;
    const retryEnd = setupEnd + 2;
    const resumeEnd = retryEnd + (before ? 4 : 0);
    const elapsed = Math.max(9, resumeEnd) + 5;
    assert(fs.existsSync(path.join(q, 'done', next)));
    const setup = 4 + Math.max(0, setupEnd - Math.max(9, setupStart)) + (before ? 4 : 0);
    const retry = Math.max(0, retryEnd - Math.max(9, setupEnd));
    const result = { usable: 2, elapsed, setup, retry, render: 10, perHour: 120 / elapsed };
    assert.equal(result.setup + result.retry + result.render, result.elapsed);
    modes.push(result);
  }
  assert.deepEqual(modes, [
    { usable: 2, elapsed: 24, setup: 12, retry: 2, render: 10, perHour: 5 },
    { usable: 2, elapsed: 15, setup: 4, retry: 1, render: 10, perHour: 8 },
  ]);
  console.log('PASS synthetic throughput, 2 usable captures: 5 -> 8 per hour; GPU minutes setup 12 -> 4, retry 2 -> 1, render 10 -> 10');
}

async function windowsRecovery(root) {
  const gpuQueue = require.resolve('../../../tools/pc/gpu_queue');
  const common = path.join(path.dirname(gpuQueue), 'runner_common.ps1');
  const env = { ...process.env, PC_TEST_HELPER: '1', PC_TEST_HELPER_VT: root };
  const q = path.join(root, 'queue');
  const bat = 'windows-requeue.bat';
  const record = path.join(q, 'logs', `${bat}.status.json`);
  fs.writeFileSync(path.join(q, bat), '@exit /b 0\r\n');
  fs.writeFileSync(record, JSON.stringify({ status: 'queued', attempt: 2, target: 'moved' }));
  const queue = verb => execFileSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    common, verb, q, bat], { windowsHide: true, env, timeout: 15000 });
  queue('queue-start');
  queue('queue-requeue');
  assert.deepEqual(JSON.parse(fs.readFileSync(record, 'utf8').replace(/^\uFEFF/, '')),
    { status: 'queued', attempt: 2, failure_kind: '', exit: 0, target: 'moved', reason: 'requeued on current tools' });
  assert.match(fs.readFileSync(path.join(q, 'logs', bat + '.log'), 'utf8'), /requeued on current tools.*2 attempts used/);
  assert.equal(fs.readFileSync(path.join(q, bat), 'utf8'), '@exit /b 0\r\n');
  const wrapper = path.join(path.dirname(gpuQueue), 'job_wrap.bat');
  const wrap = path.join(root, 'job-wrap-requeue.bat');
  const out = path.join(root, 'job-wrap-out');
  fs.mkdirSync(out);
  fs.writeFileSync(path.join(out, 'tmo.bat'), '@exit /b 129\r\n');
  fs.writeFileSync(wrap, `@echo off\r\ncall "${wrapper}" run 60 fake.exe\r\ncall "${wrapper}" fail "caller noticed the step stopped"\r\ncall "${wrapper}" end\r\nexit /b %ERRORLEVEL%\r\n`);
  const wrapped = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', path.basename(wrap)], {
    cwd: root, windowsHide: true, timeout: 15000, encoding: 'utf8', env: { ...env, JW_OUT: out, JW_TOOLS: out,
      JW_ST: path.join(out, 'status.txt'), JW_STEP: 'fixture solo', JW_FAILED: '', JW_STOP: '', JW_REQUEUED: '',
      TMO_EXPECT: '', JW_EXPECT: '', TMO_GODOT_PROOF: '', JW_GODOT: '', PC_GPU_ISSUE: 'fixture' } });
  assert.equal(wrapped.status, REQUEUE_EXIT, wrapped.error || wrapped.stderr + wrapped.stdout);
  assert.match(fs.readFileSync(path.join(out, 'done.txt'), 'utf8'), /^REQUEUED: requeued on current tools\b/);
  assert.doesNotMatch(fs.readFileSync(path.join(out, 'status.txt'), 'utf8'), /FAILED/);

  const cliToken = '4d2d613f-6b55-40c4-8729-cdfd00000001';
  const pointer = path.join(root, 'tools_live', 'current.txt');
  fs.writeFileSync(pointer, 'fixture-old');
  const cli = spawn(process.execPath, [require.resolve('../../../tools/pc/gpu_slots'), 'acquire', root, 'fixture old solo',
    String(process.pid), 'solo', '1'], { windowsHide: true, cwd: root, env: { ...env, ...require('./gpu_test_fixture').fixtureEnv(root),
    PC_GPU_LANE: '', PC_GPU_RAM_GB: '1', PC_GPU_VRAM_GB: '16', PC_GPU_WAIT_SECONDS: '30', PC_GPU_QUEUE_JOB: bat,
    PC_GPU_QUEUE_TOKEN: cliToken, PC_PREPARED_TOOLS_VERSION: 'fixture-old' } });
  const exit = once(cli, 'close');
  let stdout = '', stderr = '';
  cli.stdout.on('data', chunk => { stdout += chunk; });
  cli.stderr.on('data', chunk => { stderr += chunk; });
  try {
    const ageWaiter = () => transaction(() => {
      for (const name of fs.readdirSync(root).filter(n => n.startsWith('gpu_wait_'))) {
        const file = path.join(root, name);
        const entry = JSON.parse(fs.readFileSync(file, 'utf8'));
        if (entry.queueToken !== cliToken) continue;
        fs.writeFileSync(file, JSON.stringify({ ...entry, heldAt: Date.now() - OLD_TOOLS_WAIT_MS - 1 }));
        fs.writeFileSync(pointer, 'fixture-new');
        return true;
      }
      return false;
    });
    const deadline = Date.now() + 10000;
    while (!(await ageWaiter())) {
      assert(Date.now() < deadline && cli.exitCode === null, `Windows solo never wrote its wait record: ${stdout}${stderr}`);
      await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert.equal((await exit)[0], REQUEUE_EXIT, stderr);
    assert.match(stdout, /requeued on current tools/);
    assert.deepEqual(new Slots(root).requeueReceipt(cliToken), { jobKey: bat, from: 'fixture-old', to: 'fixture-new' });
  } finally { if (cli.exitCode === null) cli.kill(); }

  const attempt = path.join(root, 'fixture_job', 'out_1');
  fs.mkdirSync(attempt, { recursive: true });
  const token = 'c0ffee00c0ffee00c0ffee00c0ffee00';
  const start = execFileSync('powershell.exe', ['-NoProfile', '-Command',
    `(Get-Process -Id ${process.pid}).StartTime.ToUniversalTime().Ticks`], { encoding: 'utf8', windowsHide: true }).trim();
  const fixture = (index, jobPid, jobStart, holderPid) => {
    const dir = path.join(root, 'slots', `slot_gpu_${index}`);
    fs.mkdirSync(path.join(dir, 'repo'), { recursive: true });
    fs.writeFileSync(path.join(dir, 'repo', 'unrelayed.bin'), Buffer.from([0, 255]));
    const notes = {
      'hold.txt': `Failed GPU attempt ${token}.\r\nlast use: ${attempt} render\r\n`,
      'owner.txt': `attempt ${attempt}\r\ntoken ${token}\r\njob process ${jobPid} ${jobStart}\r\nholder ${holderPid}\r\n`,
      'last_use.txt': `attempt ${attempt}\r\nname render\r\n`,
      'write_ledger.json': '{"fixture":"keep byte for byte"}\r\n',
    };
    for (const [name, data] of Object.entries(notes)) fs.writeFileSync(path.join(dir, name), data);
    return { dir, notes };
  };
  const dead = fixture(4, 2147483646, 5, 2147483645);
  const missingRepo = fixture(5, 2147483644, 5, 2147483643);
  fs.renameSync(path.join(missingRepo.dir, 'repo'), path.join(missingRepo.dir, 'previous_checkout'));
  const liveOwner = fixture(2, process.pid, start, 2147483645);
  const liveHolder = fixture(6, 2147483646, 5, process.pid);
  const old = fixture(3, 2147483646, 5, 2147483645);
  fs.writeFileSync(path.join(old.dir, 'hold.txt'), 'An unrecognized hold note.\r\n');
  const aged = new Date(Date.now() - 7201000);
  fs.utimesSync(path.join(old.dir, 'hold.txt'), aged, aged);
  const named = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)', old.dir], { windowsHide: true });
  const namedExit = once(named, 'close');
  try {
    execFileSync(process.execPath, [gpuQueue, 'heal', root], { windowsHide: true, timeout: 30000, env });
    assert(fs.existsSync(path.join(old.dir, 'hold.txt')), 'a process naming the old slot keeps it held');
    assert.match(fs.readFileSync(path.join(root, 'queue', 'logs', 'watcher.log'), 'utf8'), /live process .* names the slot folder/);
  } finally { named.kill(); await namedExit; }
  fs.unlinkSync(path.join(root, 'queue', 'gpu_slot_heal.cooldown'));
  const lease = spawn('powershell.exe', ['-NoProfile', '-Command',
    "$lock = [IO.File]::Open($env:FIX_SLOT_LEASE, 'OpenOrCreate', 'ReadWrite', 'None'); 'locked'; Start-Sleep -Seconds 60"],
  { windowsHide: true, env: { ...env, FIX_SLOT_LEASE: path.join(old.dir, '.slot-lease') } });
  const leaseExit = once(lease, 'close');
  try {
    assert.match(String((await Promise.race([once(lease.stdout, 'data'), leaseExit]))[0]), /locked/);
    execFileSync(process.execPath, [gpuQueue, 'heal', root], { windowsHide: true, timeout: 15000, env });
    assert(fs.existsSync(path.join(old.dir, 'hold.txt')), 'an exclusive lease keeps an old hold');
  } finally { lease.kill(); await leaseExit; }
  fs.unlinkSync(path.join(root, 'queue', 'gpu_slot_heal.cooldown'));
  const watcherLog = path.join(q, 'logs', 'watcher.log');
  execFileSync(process.execPath, [gpuQueue, 'heal-background', root], { windowsHide: true, timeout: 15000, env });
  const repairDeadline = Date.now() + 60000;
  let evidence;
  while (!(evidence = fs.readFileSync(watcherLog, 'utf8')).includes('slot_gpu_3 released: unowned hold aged at least two hours')) {
    assert(Date.now() < repairDeadline, `the detached repair must finish and log after the launcher exits:\n${evidence}`);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert(!fs.existsSync(path.join(dead.dir, 'hold.txt')));
  assert(!fs.existsSync(path.join(missingRepo.dir, 'hold.txt')), 'Dec 8 slot 5 had no repo to archive');
  assert(!fs.existsSync(path.join(old.dir, 'hold.txt')), `an unknown unowned hold clears after two hours:\n${evidence}`);
  const oldArchive = path.join(old.dir, 'saved-leftovers');
  assert.equal(fs.readFileSync(path.join(oldArchive, fs.readdirSync(oldArchive)[0], 'released_hold.txt'), 'utf8'),
    'An unrecognized hold note.\r\n');
  assert.match(fs.readFileSync(path.join(dead.dir, 'owner.txt'), 'utf8'), /^released .*dead owner/m);
  const dest = path.join(dead.dir, 'saved-leftovers');
  const archive = path.join(dest, fs.readdirSync(dest)[0]);
  const hashes = JSON.parse(fs.readFileSync(path.join(archive, 'sha256.json'), 'utf8'));
  for (const [name, data] of Object.entries(dead.notes)) {
    assert.equal(fs.readFileSync(path.join(archive, name), 'utf8'), data);
    assert.equal(hashes[name], createHash('sha256').update(data).digest('hex'));
  }
  assert.deepEqual(fs.readFileSync(path.join(archive, 'original_repo', 'unrelayed.bin')), Buffer.from([0, 255]));
  for (const { dir, notes } of [liveOwner, liveHolder]) {
    assert.equal(fs.readFileSync(path.join(dir, 'hold.txt'), 'utf8'), notes['hold.txt']);
    assert.equal(fs.readFileSync(path.join(dir, 'owner.txt'), 'utf8'), notes['owner.txt']);
  }
  assert.match(fs.readFileSync(path.join(root, 'queue', 'logs', 'watcher.log'), 'utf8'), /slot_gpu_4 released: dead owner/);
  assert.match(fs.readFileSync(path.join(root, 'queue', 'logs', 'watcher.log'), 'utf8'), /slot_gpu_5 released: dead owner/);
  for (const [name, data] of Object.entries(missingRepo.notes)) fs.writeFileSync(path.join(missingRepo.dir, name), data);
  const rehab = execFileSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    path.join(path.dirname(gpuQueue), 'jobs', 'opus_job_head.ps1'), 'slotrehabilitate', 'slot_gpu_5'], { windowsHide: true, env, timeout: 15000 });
  assert.match(rehab.toString(), /GPU slot hold released: slot_gpu_5/);
  assert(!fs.existsSync(path.join(missingRepo.dir, 'hold.txt')), 'slotrehabilitate accepts a dead owner without a released line');
  console.log('PASS Windows queue keeps retry counts and heals a dead warm slot without touching live owners');
}

async function peakRamParsingAndHistory(root) {
  const MiB = 2 ** 20;
  // 64-bit Windows FILETIME values exceed Number.MAX_SAFE_INTEGER; parsing must preserve them with BigInt.
  const tableText = [
    '',
    'not a valid row',
    `100|4|${10 * MiB}|${8 * MiB}|134412806994265270`,
    `200|100|${1200 * MiB}|${1000 * MiB}|134412806994265275`,
    `300|200|${150 * MiB}|${120 * MiB}|134412806994265280`,
    `400|100|${40 * MiB}|${30 * MiB}|134412806994265282`,
    `500|4|${2000 * MiB}|${1800 * MiB}|134412806994265200`,
    `600|200|${500 * MiB}|${400 * MiB}|134412806994265100`,
  ].join('\r\n');
  const rows1 = parseProcessTable(tableText);
  assert.equal(rows1.length, 6);
  assert.equal(rows1[0].created, 134412806994265270n);

  const seen = new Map();
  const sample1 = measureProcessTree(rows1, 100, seen);
  assert.equal(sample1.procs, 4, 'root cmd + blender + python + node; excludes unrelated 500 and pre-existing PID-reused 600');
  assert.equal(sample1.wsMb, 1400);
  assert.equal(sample1.privateMb, 1158);

  // Sample 2: intermediate parent 200 exited while child 300 kept running and spawned grandchild 350.
  const rows2 = parseProcessTable([
    `100|4|${10 * MiB}|${8 * MiB}|134412806994265270`,
    `300|200|${180 * MiB}|${150 * MiB}|134412806994265280`,
    `350|300|${60 * MiB}|${50 * MiB}|134412806994265290`,
  ].join('\n'));
  const sample2 = measureProcessTree(rows2, 100, seen);
  assert.equal(sample2.procs, 3);
  assert.equal(sample2.wsMb, 250);
  assert.equal(sample2.privateMb, 208);

  // Sample 3: PID 200 is reused by an unrelated process with a later creation time; its child 700 must be excluded.
  const rows3 = parseProcessTable([
    `100|4|${10 * MiB}|${8 * MiB}|134412806994265270`,
    `200|4|${900 * MiB}|${800 * MiB}|134412806999999999`,
    `700|200|${100 * MiB}|${90 * MiB}|134412807000000010`,
    `300|200|${180 * MiB}|${150 * MiB}|134412806994265280`,
  ].join('\n'));
  const sample3 = measureProcessTree(rows3, 100, seen);
  assert.equal(sample3.procs, 2, 'cmd 100 and original child 300 only; reused PID 200 and its child 700 excluded');
  assert.equal(sample3.wsMb, 190);
  assert.equal(measureProcessTree([], 100), null);

  // Out-folder discovery stays strictly inside root and prefers fresh out_* folders over older attempts.
  const home = path.join(root, 'peak-unit-3471');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  const jobDir = path.join(home, 'bakejob');
  const oldOut = path.join(jobDir, 'out_20261208_010000_1');
  const freshOut = path.join(jobDir, 'out_20261209_070000_2');
  fs.mkdirSync(oldOut, { recursive: true });
  fs.mkdirSync(freshOut, { recursive: true });
  const yesterday = new Date(Date.now() - 86400000);
  fs.utimesSync(oldOut, yesterday, yesterday);
  const startNow = Date.now();
  assert.equal(findJobOutDir(home, `@echo off\r\nset "JOB=bakejob"\r\n`, startNow), fs.realpathSync(freshOut));
  assert.equal(findJobOutDir(home, `@echo off\r\nset "OUT=${path.join(home, '..', 'outside')}"\r\n`, startNow), null);
  const wrapTarget = path.join(jobDir, 'OPUS3139_BAKE.bat');
  fs.writeFileSync(wrapTarget, '@exit /b 0\r\n');
  assert.equal(findJobOutDir(home, `@echo off\r\ncall "${wrapTarget}" deadbeef\r\n`, startNow), fs.realpathSync(freshOut));

  // End-to-end runNext peak RAM recording, history retention, and staged >2x over-ask warning without changing admission.
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared');
  const batName = 'bake-peak.bat';
  const batText = `@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\nset "JOB=bakejob"\r\nexit /b 0\r\n`;
  fs.writeFileSync(path.join(q, batName), batText);
  let ramFree = 16;
  const slots = {
    ramFloorGiB: 8,
    cleared: () => true,
    measure: async () => ({ ram: ramFree, disk: 200, diskFloor: 60 }),
    requeueReceipt: () => null,
  };
  const operate = (action, dir, name, code) => {
    if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));
    else if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, code === '0' ? 'done' : 'failed', name));
  };
  const tx = fn => fn();
  const sampleSeq = [
    { wsBytes: 400 * MiB, privateBytes: 300 * MiB, wsMb: 400, privateMb: 300, procs: 2 },
    { wsBytes: 1500 * MiB, privateBytes: 900 * MiB, wsMb: 1500, privateMb: 900, procs: 3 },
    { wsBytes: 1100 * MiB, privateBytes: 1200 * MiB, wsMb: 1100, privateMb: 1200, procs: 3 },
  ];
  let idx = 0;
  let releaseJob;
  const thirdSampled = new Promise(resolve => { releaseJob = resolve; });
  const sampleTree = async () => {
    const reading = sampleSeq[Math.min(idx, sampleSeq.length - 1)];
    idx++;
    if (idx >= sampleSeq.length) releaseJob();
    return reading;
  };
  const launch = () => {
    const child = new EventEmitter();
    child.pid = 4242;
    thirdSampled.then(() => setTimeout(() => child.emit('close', 0), 20));
    return child;
  };
  const warnings = [];
  assert.equal(await runNext(home, batName, {
    slots, launch, operate, sampleTree, sampleIntervalMs: 50, tx, warn: line => warnings.push(line)
  }), 0);
  assert.equal(warnings.length, 0, 'no warning before history exists');
  const admissionText = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
  assert.match(admissionText, /GPU peak_ram job=bake-peak\.bat peak_ws_mb=1500 peak_private_mb=1200 duration=\d+(?:\.\d+)?s samples=[3-9]\d*/);
  const peakFile = fs.readFileSync(path.join(freshOut, 'peak_ram.txt'), 'utf8');
  assert.match(peakFile, /^job=bake-peak\.bat$/m);
  assert.match(peakFile, /^peak_ws_mb=1500$/m);
  assert.match(peakFile, /^peak_private_mb=1200$/m);
  assert.match(peakFile, /^ask_ram_gb=6$/m);
  assert.equal(lastPeakForBat(home, batName).peak_ws_mb, 1500);

  // A failed run with >= 2 samples logs its peak to event log and peak_ram.txt, but does not overwrite history.
  fs.writeFileSync(path.join(q, batName), batText);
  let failSamples = 0;
  let failSampled;
  const failReady = new Promise(resolve => { failSampled = resolve; });
  assert.equal(await runNext(home, batName, {
    slots,
    operate,
    tx,
    sampleIntervalMs: 50,
    warn: () => {},
    sampleTree: async () => {
      failSamples++;
      if (failSamples >= 2) failSampled();
      return { wsBytes: 20 * MiB, privateBytes: 15 * MiB, wsMb: 20, privateMb: 15, procs: 1 };
    },
    launch: () => {
      const child = new EventEmitter();
      child.pid = 4243;
      failReady.then(() => setTimeout(() => child.emit('close', 2), 10));
      return child;
    }
  }), 0);
  assert.equal(lastPeakForBat(home, batName).peak_ws_mb, 1500, 'failed run must not overwrite measured history');
  assert.equal(readPeakHistory(home).bats[batName].length, 1);

  // Next staged dispatch with 10.6 GiB free RAM (floor 8 + ask 6 = 14 GiB): still held for RAM, but warns >2x last peak.
  fs.writeFileSync(path.join(q, batName), batText);
  ramFree = 10.6;
  const holdWarnings = [];
  assert.equal(await runNext(home, batName, {
    slots, launch, operate, tx, warn: line => holdWarnings.push(line)
  }), 3, 'admission still holds at 8 GiB floor + 6 GiB ask when only 10.6 GiB is free');
  assert.equal(holdWarnings.length, 1);
  assert.match(holdWarnings[0], /GPU RAM ask warning bake-peak\.bat:.*staged ask 6 GiB.*1500 MB/);
  assert.match(fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8'),
    /GPU RAM ask warning bake-peak\.bat:.*1500 MB/);
  console.log('PASS peak RAM tree parsing, out-folder detection, event log, peak_ram.txt, history, and staged >2x warning');
}

async function longLivedSamplerAndTimingSkip(root) {
  const MiB = 2 ** 20;
  // Default interval is 10 s and configurable via PC_GPU_RAM_SAMPLE_MS.
  assert.equal(DEFAULT_SAMPLE_INTERVAL_MS, 10000);
  assert.equal(MIN_PEAK_SAMPLES, 2);
  const prevSampleEnv = process.env.PC_GPU_RAM_SAMPLE_MS;
  try {
    delete process.env.PC_GPU_RAM_SAMPLE_MS;
    assert.equal(sampleIntervalFor(undefined), 10000);
    process.env.PC_GPU_RAM_SAMPLE_MS = '2500';
    assert.equal(sampleIntervalFor(undefined), 2500);
    assert.equal(sampleIntervalFor(120), 120);
  } finally {
    if (prevSampleEnv === undefined) delete process.env.PC_GPU_RAM_SAMPLE_MS;
    else process.env.PC_GPU_RAM_SAMPLE_MS = prevSampleEnv;
  }

  // Timing job detection: solo mode, PC_GPU_TIMING, or PC_GPU_TIMING_AFTER.
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=solo\n', 'bench.bat')), true);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=staged 6 8\nrem PC_GPU_TIMING_AFTER=pics.bat\n', 't.bat')), true);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=staged 6 8\nrem PC_GPU_TIMING\n', 't.bat')), true);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=shared\nrem PC_GPU_TIMING=1\n', 't.bat')), true);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=staged 6 8\nset "PC_GPU_TIMING=1"\n', 't.bat')), true);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=staged 6 8\nrem PC_GPU_TIMING=0\n', 't.bat')), false);
  assert.equal(isTimingJob(queueSpec('rem PC_GPU_QUEUE=staged 6 8\n', 'bake.bat')), false);

  const home = path.join(root, 'sampler-3471-run2');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared\n');

  // Real Node child mock sampler implementing the exact single-line JSON protocol.
  const mockSamplerFile = path.join(home, 'mock_sampler.js');
  const tickLogFile = path.join(home, 'sampler_ticks.jsonl');
  fs.writeFileSync(mockSamplerFile, [
    "'use strict';",
    "const fs = require('fs');",
    "const readline = require('readline');",
    "const logPath = process.argv[2];",
    "const MiB = 2 ** 20;",
    "const seenCount = new Map();",
    "const peaksByPid = { 7001: [300, 900, 700], 7002: [400, 1400, 1100], 7003: [250, 600, 500], 7004: [50] };",
    "const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });",
    "rl.on('line', line => {",
    "  const cmd = line.trim();",
    "  if (!cmd) return;",
    "  if (cmd === 'QUIT') { rl.close(); process.exit(0); }",
    "  const req = JSON.parse(cmd);",
    "  fs.appendFileSync(logPath, JSON.stringify({ pid: process.pid, tick: req.tick, jobs: req.jobs }) + '\\n');",
    "  const roots = {};",
    "  for (const j of req.jobs) {",
    "    const seq = peaksByPid[j.pid];",
    "    if (!seq) continue;",
    "    const n = seenCount.get(j.id) || 0;",
    "    seenCount.set(j.id, n + 1);",
    "    const mb = seq[Math.min(n, seq.length - 1)];",
    "    roots[String(j.id)] = { pid: j.pid, wsBytes: mb * MiB, privateBytes: Math.round(mb * 0.8) * MiB, procs: 2 };",
    "  }",
    "  process.stdout.write(JSON.stringify({ tick: req.tick, roots }) + '\\n');",
    "});",
    "rl.on('close', () => process.exit(0));"
  ].join('\n') + '\n');

  let spawnCount = 0;
  let exitCount = 0;
  const sampler = new PeakRamSampler({
    intervalMs: 60,
    spawnSampler: () => {
      spawnCount++;
      const child = spawn(process.execPath, [mockSamplerFile, tickLogFile], {
        windowsHide: true,
        stdio: ['pipe', 'pipe', 'pipe']
      });
      child.once('close', () => { exitCount++; });
      return child;
    }
  });

  const slots = {
    ramFloorGiB: 8,
    cleared: () => true,
    measure: async () => ({ ram: 32, disk: 200, diskFloor: 60 }),
    requeueReceipt: () => null,
    hasSoloQueueStep: async () => false,
    soloQueueSteps: async () => ({ active: [], waiting: [] })
  };
  const operate = (action, dir, name, code) => {
    if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));
    else if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, code === '0' ? 'done' : 'failed', name));
  };
  const tx = fn => fn();

  const tickLines = () => {
    try { return fs.readFileSync(tickLogFile, 'utf8').trim().split(/\r?\n/).filter(Boolean).map(line => JSON.parse(line)); }
    catch { return []; }
  };
  const waitFor = async (predicate, label, timeoutMs = 8000) => {
    const deadline = Date.now() + timeoutMs;
    while (!predicate()) {
      assert(Date.now() < deadline, `timed out waiting for ${label}`);
      await new Promise(resolve => setTimeout(resolve, 25));
    }
  };

  // Start 3 overlapping non-timing jobs; prove only 1 sampler process spawns across all ticks and jobs,
  // and that it stops cleanly once the last job finishes.
  const startJob = (name, pid, extra = '') => {
    const jobDir = path.join(home, name.replace(/\.bat$/, ''));
    const outDir = path.join(jobDir, 'out_1');
    fs.mkdirSync(outDir, { recursive: true });
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\n${extra}set "JOB=${path.basename(jobDir)}"\r\nexit /b 0\r\n`);
    const child = new EventEmitter();
    child.pid = pid;
    let started;
    const ready = new Promise(resolve => { started = resolve; });
    const done = runNext(home, name, {
      slots, operate, tx, sampler, sampleIntervalMs: 60, started, warn: () => {},
      launch: () => child
    });
    return { name, pid, outDir, child, ready, done };
  };

  const jobA = startJob('job-a.bat', 7001);
  await jobA.ready;
  await waitFor(() => tickLines().some(t => t.jobs.some(j => j.pid === 7001)), 'job-a first tick');
  assert.equal(spawnCount, 1, 'first job starts the single sampler process');

  const jobB = startJob('job-b.bat', 7002);
  await jobB.ready;
  await waitFor(() => tickLines().filter(t => t.jobs.some(j => j.pid === 7001) && t.jobs.some(j => j.pid === 7002)).length >= 2,
    'two shared ticks for job-a and job-b');
  assert.equal(spawnCount, 1, 'second overlapping job reuses the same sampler process');

  // Finish job A while job B is still running; sampler stays running.
  jobA.child.emit('close', 0);
  assert.equal(await jobA.done, 0);
  assert.equal(exitCount, 0, 'sampler stays alive while job-b still runs');
  assert.equal(sampler.isRunning, true);

  const jobC = startJob('job-c.bat', 7003);
  await jobC.ready;
  await waitFor(() => tickLines().filter(t => t.jobs.some(j => j.pid === 7003)).length >= 2, 'two ticks for job-c');
  assert.equal(spawnCount, 1, 'third overlapping job still uses the same single sampler process');

  jobB.child.emit('close', 0);
  assert.equal(await jobB.done, 0);
  jobC.child.emit('close', 0);
  assert.equal(await jobC.done, 0);

  assert.equal(spawnCount, 1, 'only one sampler process spawned across 3 jobs and multiple ticks');
  assert.equal(exitCount, 1, 'sampler process stopped cleanly when the last job finished');
  assert.equal(sampler.isRunning, false);
  assert.equal(sampler.activeCount, 0);
  const ticks = tickLines();
  assert(ticks.length >= 4, `expected at least 4 ticks, got ${ticks.length}`);
  assert.equal(new Set(ticks.map(t => t.pid)).size, 1, 'every tick came from the exact same sampler PID');
  assert.equal(lastPeakForBat(home, 'job-a.bat').peak_ws_mb, 900);
  assert.equal(lastPeakForBat(home, 'job-b.bat').peak_ws_mb, 1400);
  assert.equal(lastPeakForBat(home, 'job-c.bat').peak_ws_mb, 600);
  assert(lastPeakForBat(home, 'job-a.bat').samples >= 2);

  // Too-few-samples mark: 1 sample and 0 samples both mark "peak not measured" and stay out of peak history.
  const shortOne = startJob('short-one.bat', 7004);
  await shortOne.ready;
  await waitFor(() => tickLines().some(t => t.jobs.some(j => j.pid === 7004)), 'short-one single tick');
  // Wait briefly so the JSON response for that single tick is applied before closing.
  await new Promise(resolve => setTimeout(resolve, 25));
  shortOne.child.emit('close', 0);
  assert.equal(await shortOne.done, 0);
  assert.equal(sampler.isRunning, false);
  const shortOneTxt = fs.readFileSync(path.join(shortOne.outDir, 'peak_ram.txt'), 'utf8');
  assert.match(shortOneTxt, /^status=peak not measured: too few samples$/m);
  assert.match(shortOneTxt, /^peak_ws_mb=not_measured$/m);
  assert.match(shortOneTxt, /^samples=1$/m);
  assert.equal(lastPeakForBat(home, 'short-one.bat'), null, '1-sample job must not enter peak history');

  const shortZero = startJob('short-zero.bat', 7005); // 7005 not in mock peaks -> 0 valid samples
  await shortZero.ready;
  shortZero.child.emit('close', 0);
  assert.equal(await shortZero.done, 0);
  assert.equal(sampler.isRunning, false);
  assert.equal(lastPeakForBat(home, 'short-zero.bat'), null, '0-sample job must not enter peak history');

  const admissionAfterShort = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
  assert.match(admissionAfterShort, /GPU peak_ram job=short-one\.bat peak not measured: too few samples duration=\d+(?:\.\d+)?s samples=1/);
  assert.match(admissionAfterShort, /GPU peak_ram job=short-zero\.bat peak not measured: too few samples duration=\d+(?:\.\d+)?s samples=0/);

  // Timing-run skip: solo mode, PC_GPU_TIMING, and PC_GPU_TIMING_AFTER never start the sampler and log "peak not measured: timing run".
  let timingSpawns = 0;
  const timingSampler = new PeakRamSampler({
    intervalMs: 50,
    spawnSampler: () => { timingSpawns++; throw new Error('sampler must never start for a timing job'); }
  });
  fs.writeFileSync(path.join(q, 'done', 'pics-done.bat'), '@exit /b 0\r\n');
  const timingCases = [
    ['solo-bench.bat', 'rem PC_GPU_QUEUE=solo\r\n'],
    ['flag-timing.bat', 'rem PC_GPU_QUEUE=staged 6 8\r\nrem PC_GPU_TIMING=1\r\n'],
    ['after-timing.bat', 'rem PC_GPU_QUEUE=staged 6 8\r\nrem PC_GPU_TIMING_AFTER=pics-done.bat\r\n']
  ];
  for (const [tName, header] of timingCases) {
    const jobDir = path.join(home, tName.replace(/\.bat$/, ''));
    const outDir = path.join(jobDir, 'out_1');
    fs.mkdirSync(outDir, { recursive: true });
    fs.writeFileSync(path.join(q, tName), `@echo off\r\n${header}set "JOB=${path.basename(jobDir)}"\r\nexit /b 0\r\n`);
    assert.equal(await runNext(home, tName, {
      slots, operate, tx, sampler: timingSampler, sampleIntervalMs: 50, warn: () => {},
      launch: () => {
        const child = new EventEmitter();
        child.pid = 7999;
        setTimeout(() => child.emit('close', 0), 80);
        return child;
      }
    }), 0);
    assert.equal(lastPeakForBat(home, tName), null, `${tName} must not record peak history`);
    const peakTxt = fs.readFileSync(path.join(outDir, 'peak_ram.txt'), 'utf8');
    assert.match(peakTxt, /^status=peak not measured: timing run$/m);
    assert.match(peakTxt, /^samples=0$/m);
  }
  assert.equal(timingSpawns, 0, 'no sampler process started for any timing job');
  const admissionFinal = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
  for (const [tName] of timingCases) {
    assert.match(admissionFinal, new RegExp(`GPU peak_ram job=${tName.replace('.', '\\.')} peak not measured: timing run duration=\\d+(?:\\.\\d+)?s samples=0`));
  }
  console.log('PASS long-lived single sampler across jobs/ticks, timing-run skip, and too-few-samples mark');
}

async function windowsPeakRamFixture(root) {
  const home = path.join(root, 'peak-fixture-win');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  fs.mkdirSync(path.join(home, 'build'), { recursive: true });
  const jobDir = path.join(home, 'shortpeak');
  const outDir = path.join(jobDir, 'out_fixture');
  const jobDir2 = path.join(home, 'shortpeak2');
  const outDir2 = path.join(jobDir2, 'out_fixture');
  fs.mkdirSync(jobDir, { recursive: true });
  fs.mkdirSync(jobDir2, { recursive: true });
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared\r\n');
  const allocScript = path.join(jobDir, 'alloc.js');
  // Allocate and touch 32 MiB so Windows commits both WorkingSetSize and PrivatePageCount in the child process.
  fs.writeFileSync(allocScript, [
    "'use strict';",
    "const mb = Number(process.argv[2] || 32);",
    "const holdMs = Number(process.argv[3] || 2000);",
    "const buf = Buffer.alloc(mb * 1024 * 1024, 0x5a);",
    "if (buf[0] !== 0x5a) process.exit(2);",
    "setTimeout(() => { if (buf[buf.length - 1] !== 0x5a) process.exit(3); process.exit(0); }, holdMs);"
  ].join('\r\n') + '\r\n');
  const batName = 'short-peak.bat';
  const batBody = [
    '@echo off',
    'rem PC_GPU_QUEUE=staged 6 8',
    'set "JOB=shortpeak"',
    `if not exist "${outDir}" mkdir "${outDir}"`,
    `"${process.execPath}" "${allocScript}" 32 2000`,
    'exit /b %ERRORLEVEL%',
    ''
  ].join('\r\n');
  const batName2 = 'short-peak-2.bat';
  const batBody2 = [
    '@echo off',
    'rem PC_GPU_QUEUE=staged 6 8',
    'set "JOB=shortpeak2"',
    `if not exist "${outDir2}" mkdir "${outDir2}"`,
    `"${process.execPath}" "${allocScript}" 40 2000`,
    'exit /b %ERRORLEVEL%',
    ''
  ].join('\r\n');
  fs.writeFileSync(path.join(q, batName), batBody);
  fs.writeFileSync(path.join(q, batName2), batBody2);
  let ramFree = 16;
  const slots = {
    ramFloorGiB: 8,
    cleared: () => true,
    measure: async () => ({ ram: ramFree, disk: 200, diskFloor: 60 }),
    requeueReceipt: () => null,
    hasSoloQueueStep: async () => false,
    soloQueueSteps: async () => ({ active: [], waiting: [] })
  };
  const operate = (action, dir, name, code) => {
    if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));
    else if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, code === '0' ? 'done' : 'failed', name));
  };
  const tx = fn => fn();
  let psSpawns = 0;
  const winSampler = new PeakRamSampler({
    intervalMs: 250,
    spawnSampler: () => { psSpawns++; return spawnPowerShellSampler(); }
  });

  // Two overlapping real Windows jobs must share ONE long-lived PowerShell sampler process.
  const [rc1, rc2] = await Promise.all([
    runNext(home, batName, { slots, launch: launchBatch, operate, sampler: winSampler, sampleIntervalMs: 250, tx }),
    runNext(home, batName2, { slots, launch: launchBatch, operate, sampler: winSampler, sampleIntervalMs: 250, tx })
  ]);
  assert.equal(rc1, 0);
  assert.equal(rc2, 0);
  assert.equal(psSpawns, 1, 'two overlapping real Windows jobs must spawn only one PowerShell sampler');
  assert.equal(winSampler.isRunning, false, 'PowerShell sampler must stop once no jobs remain');
  assert(fs.existsSync(path.join(q, 'done', batName)), 'short real fixture job 1 must exit 0 to queue/done');
  assert(fs.existsSync(path.join(q, 'done', batName2)), 'short real fixture job 2 must exit 0 to queue/done');
  const eventLog = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
  const eventMatch = /GPU peak_ram job=short-peak\.bat peak_ws_mb=(\d+(?:\.\d+)?) peak_private_mb=(\d+(?:\.\d+)?) duration=(\d+(?:\.\d+)?)s samples=(\d+)/.exec(eventLog);
  assert(eventMatch, `expected GPU peak_ram line in gpu_admission.log:\n${eventLog}`);
  const peakWsMb = Number(eventMatch[1]);
  const peakPrivateMb = Number(eventMatch[2]);
  const samples = Number(eventMatch[4]);
  assert(samples >= 2, `expected at least 2 samples, got ${samples}`);
  assert(peakWsMb >= 32, `expected real child working set >= 32 MB, got ${peakWsMb}`);
  assert(peakPrivateMb >= 32, `expected real child private bytes >= 32 MB, got ${peakPrivateMb}`);
  const peakTxt = fs.readFileSync(path.join(outDir, 'peak_ram.txt'), 'utf8');
  assert.match(peakTxt, new RegExp(`^peak_ws_mb=${eventMatch[1]}$`, 'm'));
  assert.match(peakTxt, new RegExp(`^peak_private_mb=${eventMatch[2]}$`, 'm'));
  const last = lastPeakForBat(home, batName);
  assert(last && last.peak_ws_mb === peakWsMb, 'history must record the real measured peak');
  const last2 = lastPeakForBat(home, batName2);
  assert(last2 && last2.peak_ws_mb >= 40, `expected second real job peak >= 40 MB, got ${last2?.peak_ws_mb}`);

  // Real Windows timing job must NOT start PowerShell sampler at all and logs "peak not measured: timing run".
  const timingBat = 'short-timing-win.bat';
  fs.writeFileSync(path.join(q, timingBat), '@echo off\r\nrem PC_GPU_QUEUE=solo\r\nexit /b 0\r\n');
  assert.equal(await runNext(home, timingBat, {
    slots, launch: launchBatch, operate, sampler: winSampler, sampleIntervalMs: 250, tx
  }), 0);
  assert.equal(psSpawns, 1, 'real Windows solo timing job must not spawn PowerShell sampler');
  assert.match(fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8'),
    /GPU peak_ram job=short-timing-win\.bat peak not measured: timing run duration=\d+(?:\.\d+)?s samples=0/);

  // Re-check staged 6 GiB ask against the real measured peak at 10.6 GiB free RAM: still held, warning logged.
  fs.writeFileSync(path.join(q, batName), batBody);
  ramFree = 10.6;
  const warnings = [];
  assert.equal(await runNext(home, batName, {
    slots, launch: launchBatch, operate, sampler: winSampler, tx, warn: line => warnings.push(line)
  }), 3);
  assert.equal(warnings.length, 1);
  assert(warnings[0].includes('short-peak.bat') && warnings[0].includes(`${peakWsMb} MB`), warnings[0]);
  console.log(`PASS Windows real jobs fixture: 1 PowerShell sampler for 2 jobs (peak_ws_mb=${peakWsMb} peak_private_mb=${peakPrivateMb} samples=${samples}), timing skipped, >2x warned`);
}

async function main() {
  const watcher = fs.readFileSync(path.join(__dirname, '../../../tools/pc/watcher.bat'), 'utf8');
  const labels = [...watcher.matchAll(/^:(\w+)\s*$/gm)].map(m => m[1]);
  assert.equal(new Set(labels).size, labels.length, 'CMD labels must not shadow the scan or refresh');
  assert.doesNotMatch(watcher, /legacy_candidate|queue-slot-check/);
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'voidsworn-gpu-queue-'));
  const pinned = process.env.PC_PREPARED_TOOLS_VERSION;
  delete process.env.PC_PREPARED_TOOLS_VERSION;
  const q = path.join(root, 'queue');
  const claimHeld = new Set();
  const go = line => fs.writeFileSync(path.join(root, 'gpu_go.txt'), line);
  const good = { ram: 14, vram: 16, disk: 73, diskFloor: 60 };
  let readings = good;
  const live = new Set([process.pid]);
  const identify = ids => new Map(ids.filter(pid => live.has(pid)).map(pid => [pid, { pid, startTime: String(pid), exe: 'fixture' }]));
  let now = Date.now();
  const slots = new Slots(root, identify, { measure: () => readings, now: () => now });
  const jobs = new Map();
  const add = (label, spec) => {
    const name = label + '.bat';
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=${spec}\r\nexit /b 0\r\n`);
    const ready = new EventEmitter();
    const launch = (_batch, holder) => {
      const child = new EventEmitter();
      child.pid = 100000 + jobs.size;
      child.queueToken = holder.token;
      child.toolsVersion = holder.toolsVersion;
      live.add(child.pid);
      child.finish = (code = 0) => { live.delete(child.pid); child.emit('close', code); };
      assert.equal(holder.mode, spec.split(' ')[0]);
      jobs.set(label, child);
      return child;
    };
    const operate = (action, queue, batch, code, _pidOrToken, token) => {
      const move = (from, to) => fs.renameSync(path.join(queue, from), path.join(queue, to));
      if (action === 'queue-start') {
        assert.equal(code, 'gpu-warm');
        assert.match(token, /^[a-f0-9-]{36}$/);
        if (claimHeld.has(batch)) throw Object.assign(new Error('warm slots held'), { code: 3 });
        move(batch, 'running/' + batch);
      }
      else if (action === 'queue-finish') move('running/' + batch, (code === '0' ? 'done/' : 'failed/') + batch);
      else if (action === 'queue-requeue') {
        fs.writeFileSync(path.join(queue, 'logs', batch + '.status.json'), JSON.stringify({ status: 'queued', reason: 'requeued on current tools' }));
        move('running/' + batch, batch);
      }
      else throw new Error('unexpected queue action: ' + action);
    };
    return {
      name,
      ready,
      try: () => runNext(root, name, { slots, launch, operate, started: () => ready.emit('ready') }),
      queued: () => fs.existsSync(path.join(q, name)),
      async start() {
        const result = this.try();
        await Promise.race([once(ready, 'ready'), result.then(code => { throw new Error(`${name} did not start (${code})`); })]);
        return { finish: async code => { jobs.get(label).finish(code); assert.equal(await result, 0); } };
      }
    };
  };
  try {
    for (const d of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, d), { recursive: true });
    assert.equal(queueSpec('@echo off\n', 'unmarked'), null);
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared', 'Trellis'), { mode: 'shared', needs: { ram: 18, vram: 4 } });
    assert.deepEqual(queueSpec(' REM PC_GPU_QUEUE=shared 2.5 6', 'look'), { mode: 'shared', needs: { ram: 2.5, vram: 6 } });
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=staged 2 5', 'look'), { mode: 'staged', needs: { ram: 2, vram: 5 } });
    // issue 3095 (Artoo on PR 3100): a declared zero takes the normal defaults, never a free reservation
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared 0 0', 'paint'), { mode: 'shared', needs: { ram: 1, vram: 4 } });
    assert.deepEqual(queueSpec('rem PC_GPU_QUEUE=shared 0 0', 'Trellis'), { mode: 'shared', needs: { ram: 18, vram: 4 } });
    assert.throws(() => queueSpec('rem PC_GPU_QUEUE=auto', 'test'), /expected one/);
    assert.equal(modeFor('Godot.exe', '--script speed_test.gd'), 'solo');
    go('GPU cleared');
    const held = add('held-before-claim', 'shared');
    claimHeld.add('held-before-claim.bat');
    assert.equal(await held.try(), 3);
    assert(held.queued());
    assert(!jobs.has('held-before-claim'));
    claimHeld.clear();
    await (await held.start()).finish();
    const prep = add('staged-look', 'staged 2 5');
    readings = { ...good, ram: 9.99, vram: null };
    assert.equal(await prep.try(), 3, 'the installer/import still needs CPU RAM');
    readings = { ...good, vram: null };
    const preparing = await prep.start();
    const occupied = () => [...slots.snapshot()].filter(([name, entry]) => /^gpu_slot_/.test(name) && entry.item).length;
    assert.equal(occupied(), 0, 'checkout and import reserve no GPU');
    readings = good;
    const otherRender = { issue: 'other job while staged-look imports', mode: 'shared', token: 'other', pid: process.pid };
    assert(await slots.step(otherRender), 'another job can render during the import');
    const benchRender = { issue: 'staged-look render', mode: 'shared', token: 'bench-render', pid: process.pid };
    assert(await slots.step(benchRender), 'the render books its own independent step');
    await slots.release(benchRender.token);
    await slots.release(otherRender.token);
    assert.equal(occupied(), 0, 'sheets and relay reserve no GPU after rendering');
    await preparing.finish();
    const shared = add('picture', 'shared');
    const solo = add('speed-test', 'solo');
    readings = { ...good, vram: null };
    const picture = await shared.start();
    const speed = await solo.start();
    assert.equal(occupied(), 0, 'shared and solo setup reserve no GPU, even when VRAM cannot be read');
    const stage = { issue: 'picture render', mode: 'shared', token: 'stage', pid: process.pid, jobKey: shared.name };
    const timing = { issue: 'measurement', mode: 'solo', token: 'timing', pid: process.pid, jobKey: solo.name };
    readings = good;
    assert(await slots.step(stage));
    assert.equal(await slots.step({ ...stage, token: 'overlap' }), null, 'one GPU step per job');
    assert.equal(await slots.step(timing), null, 'the measurement waits for the live picture');
    assert.equal(await slots.windowOpen(), true);
    await slots.release(stage.token);
    assert(await slots.step(timing), 'the wrap is irrelevant, only the timing step owns the card');
    assert.equal(await slots.step(stage), null, 'no pictures run while measuring');
    await slots.release(timing.token);
    assert(await slots.step(stage));
    await slots.release(stage.token);
    await speed.finish();
    await picture.finish(7);
    assert(fs.existsSync(path.join(q, 'failed', shared.name)), 'the worker files the real exit status');

    const unmarkedName = 'old-unmarked.bat';
    fs.writeFileSync(path.join(q, unmarkedName), '@exit /b 0');
    const heavy = add('held-head', 'staged 20 8');
    const light = add('next-light', 'shared 1 4');
    const stamp = (job, ms) => fs.utimesSync(path.join(q, job), new Date(ms), new Date(ms));
    stamp(unmarkedName, 1000); stamp(heavy.name, 2000); stamp(light.name, 3000);
    const attempts = [], workerResults = [];
    const selected = await scan(root, { slots, dispatch: async name => {
      attempts.push(name);
      if (name === unmarkedName) return runNext(root, name, { slots });
      if (name === heavy.name) return heavy.try();
      const result = light.try();
      workerResults.push(result);
      return Promise.race([once(light.ready, 'ready').then(() => 0), result]);
    } });
    assert.deepEqual(attempts, [unmarkedName, heavy.name, light.name]);
    assert.equal(selected, light.name);
    assert(heavy.queued() && fs.existsSync(path.join(q, unmarkedName)), 'held and refused batches keep their queue position');
    jobs.get('next-light').finish();
    await Promise.all(workerResults);
    readings = { ...good, disk: 60 };
    assert.equal(await heavy.try(), 3, 'disk floor holds CPU setup');
    go('GPU not cleared: paused by the Board');
    assert.equal(await heavy.try(), 3, 'Ryan can pause queue dispatch');
    const evidence = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
    assert.match(evidence, /old-unmarked.*missing rem PC_GPU_QUEUE mode mark/);
    assert.match(evidence, /held-head.*RAM/);
    assert.match(evidence, /held-head.*gpu_go.txt/);
    go('GPU cleared');
    readings = good;
    const runningSolo = add('running-solo', 'solo');
    const soloHead = add('solo-head', 'solo');
    const stagedBehind = add('staged-behind', 'staged');
    const sharedBehind = add('shared-behind', 'shared');
    const blocked = await runningSolo.start();
    stamp(soloHead.name, 4000); stamp(stagedBehind.name, 5000); stamp(sharedBehind.name, 6000);
    const heldSlot = path.join(root, 'slots', 'slot_gpu_1');
    fs.mkdirSync(heldSlot, { recursive: true });
    const heldMarker = path.join(heldSlot, 'hold.txt');
    fs.writeFileSync(heldMarker, 'fixture pending repair');
    let reportRepairStart, releaseRepair;
    const repairStarted = new Promise(resolve => { reportRepairStart = resolve; });
    const repairBlocked = new Promise(resolve => { releaseRepair = resolve; });
    let repairStarts = 0;
    const heal = { start: () => {
      repairStarts++;
      reportRepairStart();
      if (repairStarts === 1) return repairBlocked;
    } };
    const tryBehind = behind => scan(root, { slots, heal, dispatch: async name => {
      if (name === soloHead.name) return soloHead.try();
      if (name !== behind.name) return 3;
      workerResults.push(behind.try());
      await once(behind.ready, 'ready');
      return 0;
    } });
    const stagedScan = tryBehind(stagedBehind);
    try {
      await Promise.race([repairStarted, stagedScan.then(() => assert.fail('repair was not scheduled'))]);
      assert(jobs.has('staged-behind'), 'an admissible staged job starts before the blocked repair');
      assert.equal(await tryBehind(sharedBehind), sharedBehind.name, 'a later scan dispatches while repair is blocked');
      assert.equal(repairStarts, 1, 'both scans share the repair cooldown');
      assert(soloHead.queued(), 'blocked solo stays in line');
    } finally { releaseRepair(); }
    assert.equal(await stagedScan, stagedBehind.name);
    for (const label of ['staged-behind', 'shared-behind']) {
      jobs.get(label).finish();
    }
    fs.unlinkSync(heldMarker);
    fs.unlinkSync(path.join(q, 'gpu_slot_heal.cooldown'));
    await Promise.all(workerResults);
    await blocked.finish();

    fs.mkdirSync(path.join(root, 'tools_live'));
    const current = path.join(root, 'tools_live', 'current.txt');
    fs.writeFileSync(current, 'v1');
    const retry = add('old-waiter', 'solo');
    const old = await retry.start();
    const queueToken = jobs.get('old-waiter').queueToken;
    const base = { issue: 'old tools', jobKey: retry.name, queueToken, toolsVersion: 'v1', pid: process.pid };
    const active = { ...base, token: 'active', mode: 'shared' };
    const stale = { ...base, token: 'stale', mode: 'solo' };
    assert(await slots.step(active));
    assert.equal(await slots.step(stale), null);
    fs.writeFileSync(current, 'v2');
    now += OLD_TOOLS_WAIT_MS + 1;
    assert.equal(await slots.step(stale), null, 'do not retire a job with a live GPU claim');
    assert.equal(slots.requeueReceipt(queueToken), null);
    await slots.release(active.token);
    await assert.rejects(admit(slots, stale, { waitSeconds: 5 }), /requeued on current tools/);
    assert.equal(slots.read('gpu_wait_stale'), null);
    assert.deepEqual(slots.requeueReceipt(queueToken), { jobKey: retry.name, from: 'v1', to: 'v2' });
    const oldWaiterBytes = fs.readFileSync(path.join(q, 'running', retry.name));
    await old.finish(1); // A batch may normalize the watchdog exit to 1. The receipt decides.
    assert.deepEqual(fs.readFileSync(path.join(q, retry.name)), oldWaiterBytes);
    assert(!fs.existsSync(path.join(q, 'failed', retry.name)));
    assert.match(fs.readFileSync(path.join(q, 'logs', 'watcher.log'), 'utf8'), /old-waiter.*requeued on current tools/);
    assert.equal(await scan(root, { slots, dispatch: async () => 0 }), retry.name, 'requeue precedes older pending bats');
    const rerun = await retry.start();
    assert.equal(jobs.get('old-waiter').toolsVersion, 'v2');
    assert.notEqual(jobs.get('old-waiter').queueToken, queueToken);
    await rerun.finish();

    const lintCases = ['if defined PC_GPU_QUEUE_TOKEN exit /b 1', '@IF /I NOT "%PC_GPU_QUEUE_TOKEN%"=="" goto booked',
      'if ""=="!PC_GPU_QUEUE_TOKEN!" exit /b 1', 'if not [%PC_GPU_QUEUE_TOKEN%]==[] exit /b 1', 'if defined PC_GPU_QUEUE_MODE goto booked',
      'rem if defined PC_GPU_QUEUE_TOKEN exit /b 1', 'if "%PC_GPU_QUEUE_TOKEN%"=="%OWN_TOKEN%" goto mine',
      'if defined PC_GPU_QUEUE_TOKEN if /i not "%PC_GPU_QUEUE_MODE%"=="staged" goto wrong_mode'];
    assert.deepEqual(lintBooking(lintCases.join('\r\n'), 'test.bat.tmpl').map(line => Number(line.split(':')[1])), [1, 2, 3, 4]);
    const coolRoot = path.join(root, 'repair-cooldown');
    const coolQueue = path.join(coolRoot, 'queue');
    fs.mkdirSync(path.join(coolQueue, 'logs'), { recursive: true });
    fs.writeFileSync(path.join(coolRoot, 'gpu_go.txt'), 'GPU cleared');
    const coolSlots = new Slots(coolRoot, identify, { measure: () => good, now: () => now });
    // A CPU hold alone must wake the same scanner repair worker.
    const heldDir = path.join(coolRoot, 'slots', 'slot_cpu');
    fs.mkdirSync(heldDir, { recursive: true });
    fs.writeFileSync(path.join(heldDir, 'hold.txt'), 'legitimate live hold');
    let launches = 0;
    const watch = () => scan(coolRoot, { slots: coolSlots, dispatch: async () => 3,
      heal: { start: () => { launches++; }, now: () => now } });
    // Any return of the old step hook must fail even on Linux, where real repair cannot spawn PowerShell.
    coolSlots.healWarmHolds = () => { launches++; };
    const waits = Array.from({ length: 4 }, (_, i) => ({ ...stale, token: `polling-${i}`, queueToken: '' }));
    const liveSolo = { ...waits[0], token: 'live-solo' };
    assert(await coolSlots.step(liveSolo));
    for (let i = 0; i < 3; i++) {
      for (const wait of waits) assert.equal(await coolSlots.step(wait), null);
      await Promise.all([watch(), watch()]);
      now += 1000;
    }
    assert.equal(launches, 1, 'several polling waiters and concurrent scans share one repair per minute');
    now += 57001;
    await watch();
    assert.equal(launches, 2, 'the next minute can try again');
    for (const wait of [...waits, liveSolo]) await coolSlots.release(wait.token);
    console.log('PASS queue dispatches during blocked repair, bypasses a blocked solo, requeues old tools, and lints booking gates');
    await peakRamParsingAndHistory(root);
    await longLivedSamplerAndTimingSkip(root);
    await throughputReplay(root);
    if (process.platform === 'win32') {
      await windowsPeakRamFixture(root);
      await windowsRecovery(root);
    }
  } finally {
    if (pinned !== undefined) process.env.PC_PREPARED_TOOLS_VERSION = pinned;
    fs.rmSync(root, { recursive: true, force: true });
  }
}
main().catch(e => { console.error(e); process.exitCode = 1; });
