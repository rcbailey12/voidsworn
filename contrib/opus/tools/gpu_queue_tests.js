'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { EventEmitter, once } = require('node:events');
const { execFileSync, spawn, spawnSync } = require('node:child_process');
const { createHash } = require('node:crypto');
const { seedWarmSlot } = require('./gpu_test_fixture');
const { OLD_TOOLS_WAIT_MS, REQUEUE_EXIT, Slots, admit, modeFor, transaction,
  readPeakHistory, lastPeakForBat } = require('../../../tools/pc/gpu_slots');
const { queueSpec, isTimingJob, runNext, launchBatch, scan, parseProcessTable, measureProcessTree,
  PeakRamSampler, spawnPowerShellSampler, DEFAULT_SAMPLE_INTERVAL_MS, MIN_PEAK_SAMPLES, sampleIntervalFor,
  findJobOutDir, timingActive, attemptPathsFromOutput, readSlotAttempts, formatPeakRamEvent } = require('../../../tools/pc/gpu_queue');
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
  const wrapped = spawnSync(process.env.ComSpec || 'cmd.exe', ['/d', '/c', '.\\' + path.basename(wrap)], {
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

  // Out-folder discovery (issue 3471 run 3): only an exact record of this attempt, strictly inside root. The newest
  // out_* of the JOB is never a guess any more: it can be another overlapping attempt's folder.
  const home = path.join(root, 'peak-unit-3471');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  const jobDir = path.join(home, 'bakejob');
  const oldOut = path.join(jobDir, 'out_20261208_010000_1');
  const freshOut = path.join(jobDir, 'out_20261209_070000_2');
  fs.mkdirSync(oldOut, { recursive: true });
  fs.mkdirSync(freshOut, { recursive: true });
  assert.deepEqual(findJobOutDir(home, `@echo off\r\nset "JOB=bakejob"\r\n`),
    { dir: null, from: '', why: 'no exact record of this attempt\'s folder' }, 'a JOB name alone is not an exact attempt folder');
  assert.equal(findJobOutDir(home, `@echo off\r\nset "OUT=${path.join(home, '..', 'outside')}"\r\n`).dir, null);
  assert.deepEqual(findJobOutDir(home, `@echo off\r\nset "OUT=${oldOut}"\r\n`),
    { dir: null, from: '', why: 'no exact record of this attempt\'s folder' },
    'a literal OUT line naming an existing older folder is not this attempt\'s record: log only, no write');
  assert.equal(findJobOutDir(home, '', { outputPaths: [freshOut] }).from, 'job output line');
  assert.equal(findJobOutDir(home, `set "OUT=${oldOut}"\r\n`, { slotAttempts: [freshOut] }).dir, fs.realpathSync(freshOut),
    'the slot record of this queue token wins over a batch OUT line');
  assert.match(findJobOutDir(home, '', { outputPaths: [freshOut, oldOut] }).why, /names 2 folders/);
  assert.equal(findJobOutDir(home, '', { outputPaths: [path.join(q, 'logs')] }).dir, null, 'reserved queue folder refused');
  assert.deepEqual(attemptPathsFromOutput([
    'some step output',
    `PC_GPU_QUEUE_OUT=${freshOut}`,
    `attempt lease held for ${oldOut} (holder PID 4242)`,
    `slot slot_gpu_2 taken for "${freshOut}" (holder 77 1339, job process 99)`,
    `GPU peak_ram job=x.bat peak_ws_mb=1 peak_private_mb=1 duration=1s samples=2 skipped=0`
  ].join('\r\n')), [freshOut, oldOut]);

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
  const launch = (_batch, _holder, fd) => {
    const child = new EventEmitter();
    child.pid = 4242;
    fs.writeSync(fd, `PC_GPU_QUEUE_OUT=${freshOut}\r\n`);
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
  assert.match(peakFile, /^skipped_ticks=0$/m);
  assert.match(peakFile, /^out_folder_from=job output line$/m);
  assert(!fs.existsSync(path.join(oldOut, 'peak_ram.txt')));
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

  // A single good run and a failed run cannot lower the declared ask.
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
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\n${extra}set "JOB=${path.basename(jobDir)}"\r\nset "OUT=${outDir}"\r\nexit /b 0\r\n`);
    const child = new EventEmitter();
    child.pid = pid;
    let started;
    const ready = new Promise(resolve => { started = resolve; });
    const done = runNext(home, name, {
      slots, operate, tx, sampler, sampleIntervalMs: 60, started, warn: () => {},
      launch: (_batch, _holder, fd) => { fs.writeSync(fd, `PC_GPU_QUEUE_OUT=${outDir}\r\n`); return child; }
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
  // Three requests seen by the mock means at least two answers were applied (the third may still be in flight).
  await waitFor(() => tickLines().filter(t => t.jobs.some(j => j.pid === 7003)).length >= 3, 'three ticks for job-c');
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
    fs.writeFileSync(path.join(q, tName), `@echo off\r\n${header}set "JOB=${path.basename(jobDir)}"\r\nset "OUT=${outDir}"\r\nexit /b 0\r\n`);
    assert.equal(await runNext(home, tName, {
      slots, operate, tx, sampler: timingSampler, sampleIntervalMs: 50, warn: () => {},
      launch: (_batch, _holder, fd) => {
        fs.writeSync(fd, `PC_GPU_QUEUE_OUT=${outDir}\r\n`);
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

// Issue 3471 run 3, gap 2: two overlapping attempts of one JOB. Each peak lands in its own folder (slot owner record or
// its own output line) or only in the log; never in the other attempt's newer out_* folder.
async function overlappingAttemptsOutFolder(root) {
  const MiB = 2 ** 20;
  const home = path.join(root, 'overlap-3471-run3');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared\n');
  const jobHome = path.join(home, 'bakejob');
  fs.mkdirSync(jobHome, { recursive: true });
  const slots = {
    ramFloorGiB: 8, cleared: () => true, measure: async () => ({ ram: 32, disk: 200, diskFloor: 60 }),
    requeueReceipt: () => null
  };
  const operate = (action, dir, name, code) => {
    if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));
    else if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, code === '0' ? 'done' : 'failed', name));
  };
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  const attempt = (name, stamp, wsMb, record) => {
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\nset "JOB=bakejob"\r\nexit /b 0\r\n`);
    const outDir = path.join(jobHome, `out_${stamp}`);
    let finish, started;
    const finished = new Promise(resolve => { finish = resolve; });
    const ready = new Promise(resolve => { started = resolve; });
    const state = { token: '' };
    const done = runNext(home, name, {
      slots, operate, tx: fn => fn(), sampleIntervalMs: 50, warn: () => {}, started,
      sampleTree: async () => ({ wsBytes: wsMb * MiB, privateBytes: wsMb * MiB / 2, wsMb, privateMb: wsMb / 2, procs: 2 }),
      launch: (_batch, holder, fd) => {
        state.token = holder.token;
        fs.mkdirSync(outDir, { recursive: true });
        record(holder, fd, outDir);
        const child = new EventEmitter();
        child.pid = 6100 + wsMb;
        finished.then(() => child.emit('close', 0));
        return child;
      }
    });
    return { name, outDir, done, ready, finish, state };
  };
  const ownerFile = slot => path.join(home, 'slots', slot, 'owner.txt');
  const writeOwner = (slot, attemptDir, queueToken) => {
    fs.mkdirSync(path.dirname(ownerFile(slot)), { recursive: true });
    fs.writeFileSync(ownerFile(slot), `attempt ${attemptDir}\r\ntoken ${'a'.repeat(32)}\r\njob process 1 2\r\nholder 3\r\n` +
      `queue token ${queueToken}\r\nsince 2026-12-09T10:00:00.000Z\r\n`);
  };
  // Attempt A: its warm slot names its folder against its queue token. Attempt B (newer folder) says it on its output.
  const a = attempt('bake-a.bat', '20261209_100000_1', 700, (holder, _fd, outDir) => writeOwner('slot_gpu_1', outDir, holder.token));
  await a.ready;
  const b = attempt('bake-b.bat', '20261209_100001_2', 900, (_holder, fd, outDir) => fs.writeSync(fd, `PC_GPU_QUEUE_OUT=${outDir}\r\n`));
  await b.ready;
  await sleep(200);
  assert.deepEqual(readSlotAttempts(home, a.state.token), [a.outDir]);
  // The tail lets slot_gpu_1 go and the next job takes it before A's worker writes: the record read during the run stands.
  writeOwner('slot_gpu_1', path.join(jobHome, 'out_someone_else'), '11111111-2222-3333-4444-555555555555');
  a.finish();
  assert.equal(await a.done, 0);
  b.finish();
  assert.equal(await b.done, 0);
  const aTxt = fs.readFileSync(path.join(a.outDir, 'peak_ram.txt'), 'utf8');
  assert.match(aTxt, /^job=bake-a\.bat$/m);
  assert.match(aTxt, /^peak_ws_mb=700$/m);
  assert.match(aTxt, /^out_folder_from=slot owner record$/m);
  const bTxt = fs.readFileSync(path.join(b.outDir, 'peak_ram.txt'), 'utf8');
  assert.match(bTxt, /^job=bake-b\.bat$/m);
  assert.match(bTxt, /^peak_ws_mb=900$/m);
  assert.match(bTxt, /^out_folder_from=job output line$/m);

  // Attempt C has no exact record (only set JOB=): nothing in any out_* folder, the peak stays in the log and history.
  const c = attempt('bake-c.bat', '20261209_100002_3', 500, () => {});
  await c.ready;
  await sleep(120);
  c.finish();
  assert.equal(await c.done, 0);
  assert(!fs.existsSync(path.join(c.outDir, 'peak_ram.txt')), 'no exact record: no peak_ram.txt in the newest folder');
  assert.match(fs.readFileSync(path.join(a.outDir, 'peak_ram.txt'), 'utf8'), /^job=bake-a\.bat$/m, 'A keeps its own file');
  assert.match(fs.readFileSync(path.join(b.outDir, 'peak_ram.txt'), 'utf8'), /^job=bake-b\.bat$/m, 'B keeps its own file');
  assert.match(fs.readFileSync(path.join(q, 'logs', 'bake-c.bat.log'), 'utf8'),
    /peak_ram\.txt not written: no exact record of this attempt's folder; the peak stays in the queue event log and history only/);
  assert.match(fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8'), /GPU peak_ram job=bake-c\.bat peak_ws_mb=500 /);
  assert.equal(lastPeakForBat(home, 'bake-c.bat').peak_ws_mb, 500);

  // Attempt D's output names two folders: ambiguous, so nothing is written to either.
  const d = attempt('bake-d.bat', '20261209_100003_4', 400, (_holder, fd, outDir) =>
    fs.writeSync(fd, `PC_GPU_QUEUE_OUT=${outDir}\r\nPC_GPU_QUEUE_OUT=${a.outDir}\r\n`));
  await d.ready;
  await sleep(120);
  d.finish();
  assert.equal(await d.done, 0);
  assert(!fs.existsSync(path.join(d.outDir, 'peak_ram.txt')));
  assert.match(fs.readFileSync(path.join(a.outDir, 'peak_ram.txt'), 'utf8'), /^job=bake-a\.bat$/m);
  assert.match(fs.readFileSync(path.join(q, 'logs', 'bake-d.bat.log'), 'utf8'), /peak_ram\.txt not written: job output line names 2 folders/);
  console.log('PASS overlapping attempts of one JOB: each peak in its own folder (slot record, own output line) or only in the log; ambiguous writes nothing');
}

// Issue 3471 run 3, gap 1 (unit): any timing claim or timing batch in the shared state stops every tick, counted as skipped.
async function timingGateUnit(root) {
  const home = path.join(root, 'timing-gate-unit-3471');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  assert.equal(timingActive(home), '');
  fs.writeFileSync(path.join(q, 'running', 'pics.bat'), 'rem PC_GPU_QUEUE=staged 6 8\r\n');
  assert.equal(timingActive(home), '', 'a running picture batch is not timing');
  for (const [file, text] of [['bench.bat', 'rem PC_GPU_QUEUE=solo\r\n'], ['flag.bat', 'rem PC_GPU_QUEUE=staged 2 4\r\nrem PC_GPU_TIMING=1\r\n'],
    ['after.bat', 'rem PC_GPU_QUEUE=staged 2 4\r\nrem PC_GPU_TIMING_AFTER=pics.bat\r\n']]) {
    fs.writeFileSync(path.join(q, 'running', file), text);
    assert.equal(timingActive(home), `timing batch ${file} running`);
    fs.unlinkSync(path.join(q, 'running', file));
  }
  const slotFiles = new Slots(home);
  slotFiles.write('gpu_slot_1', { token: 'bench', pid: 1, startTime: 's', exe: 'godot.exe', mode: 'solo', issue: 'frame bench' });
  assert.match(timingActive(home), /timing claim gpu_slot_1 \(frame bench\)/);
  slotFiles.write('gpu_slot_1', null);
  assert.equal(timingActive(home), '');

  // The sampler: a gate that is on from the first tick never starts the sampler child; toggling it skips ticks and the
  // same child resumes (no CIM request is written while the gate is on).
  let gate = 'timing claim gpu_slot_1 (fixture)';
  const requests = [];
  let spawns = 0;
  const fakeChild = () => {
    spawns++;
    const child = new EventEmitter();
    const { PassThrough } = require('node:stream');
    child.stdin = new PassThrough();
    child.stdout = new PassThrough();
    child.stderr = new PassThrough();
    child.exitCode = null; child.signalCode = null;
    child.kill = () => { child.exitCode = 1; setImmediate(() => child.emit('close', 1)); };
    child.stdin.on('data', chunk => {
      for (const line of String(chunk).split('\n').filter(Boolean)) {
        if (line === 'QUIT') { child.exitCode = 0; setImmediate(() => child.emit('close', 0)); continue; }
        const req = JSON.parse(line);
        requests.push({ at: Date.now(), gate });
        const roots = Object.fromEntries(req.jobs.map(j => [j.id, { wsBytes: 64 * 2 ** 20, privateBytes: 32 * 2 ** 20, procs: 1 }]));
        child.stdout.write(JSON.stringify({ tick: req.tick, roots }) + '\n');
      }
    });
    return child;
  };
  const sampler = new PeakRamSampler({ intervalMs: 50, spawnSampler: fakeChild });
  const handle = sampler.track(5151, { intervalMs: 50, timingGate: () => gate });
  await new Promise(resolve => setTimeout(resolve, 320));
  assert.equal(spawns, 0, 'no sampler child is started while a timing claim exists');
  assert.equal(requests.length, 0);
  assert(sampler.skippedTicks >= 3, `expected skipped ticks, got ${sampler.skippedTicks}`);
  gate = '';
  await new Promise(resolve => setTimeout(resolve, 320));
  const afterOpen = requests.length;
  assert(afterOpen >= 2, `sampling resumes when the claim ends (${afterOpen} requests)`);
  gate = 'timing claim gpu_slot_1 (fixture)';
  const closedAt = Date.now();
  await new Promise(resolve => setTimeout(resolve, 320));
  assert.equal(requests.filter(r => r.at > closedAt).length, 0, 'the running child gets no request while the claim exists');
  gate = '';
  await new Promise(resolve => setTimeout(resolve, 200));
  const peak = await handle.stop();
  assert.equal(spawns, 1, 'one sampler child across the claim, not a restart');
  assert(peak.samples >= 3 && peak.skipped >= 6, JSON.stringify(peak));
  assert.match(formatPeakRamEvent('gate.bat', peak, 1), new RegExp(`samples=${peak.samples} skipped=${peak.skipped}$`));
  const thrown = new PeakRamSampler({ intervalMs: 50, spawnSampler: () => { throw new Error('must not start'); } });
  const h2 = thrown.track(5152, { intervalMs: 50, timingGate: () => { throw new Error('slot folder unreadable'); } });
  await new Promise(resolve => setTimeout(resolve, 160));
  const p2 = await h2.stop();
  assert.equal(p2.samples, 0);
  assert.match(p2.notMeasuredReason, /^too few samples \(\d+ ticks skipped for a timing claim\)$/, 'a failing gate fails closed');
  assert.match(thrown.lastSkipReason, /timing gate failed: slot folder unreadable/);
  console.log('PASS timing gate: claim files and timing batches stop every tick (counted as skipped, child idle, no restart; failing gate skips)');
}

// Issue 3471 run 3, gap 1 (fixture): two real worker processes, each with its own sampler. One worker's batch takes a
// solo timing claim through the slot files; while it holds it, neither worker's sampler sends a single CIM request.
async function twoWorkerTimingFixture(root) {
  const home = path.join(root, 'two-workers-3471');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  fs.writeFileSync(path.join(home, 'gpu_go.txt'), 'GPU cleared\n');
  const interval = 50;
  const file = name => path.join(home, name);
  const mockSampler = file('mock_cim_sampler.js');
  fs.writeFileSync(mockSampler, [
    "'use strict';",
    "const fs = require('fs');",
    "const readline = require('readline');",
    "const [logPath, label] = process.argv.slice(2);",
    "const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });",
    "rl.on('line', line => {",
    "  const cmd = line.trim();",
    "  if (!cmd) return;",
    "  if (cmd === 'QUIT') { rl.close(); process.exit(0); }",
    "  const req = JSON.parse(cmd);",
    "  // One request is one Get-CimInstance query in the real sampler.",
    "  fs.appendFileSync(logPath, JSON.stringify({ label, at: Date.now(), pid: process.pid, tick: req.tick }) + '\\n');",
    "  const roots = {};",
    "  for (const j of req.jobs) roots[String(j.id)] = { pid: j.pid, wsBytes: 80 * 2 ** 20, privateBytes: 60 * 2 ** 20, procs: 2 };",
    "  process.stdout.write(JSON.stringify({ tick: req.tick, roots }) + '\\n');",
    "});",
    "rl.on('close', () => process.exit(0));"
  ].join('\n') + '\n');
  const workerScript = file('fixture_worker.js');
  fs.writeFileSync(workerScript, [
    "'use strict';",
    "const fs = require('fs');",
    "const path = require('path');",
    "const { EventEmitter } = require('events');",
    "const { spawn } = require('child_process');",
    "const [queuePath, slotsPath, cfgJson] = process.argv.slice(2);",
    "const cfg = JSON.parse(cfgJson);",
    "const { runNext, PeakRamSampler, timingActive } = require(queuePath);",
    "const { Slots } = require(slotsPath);",
    "const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));",
    "const waitFile = async f => { while (!fs.existsSync(f)) await sleep(10); };",
    "// Issue 3766: record, in the product process, when each tick's gate check started and when its request was sent.",
    "// The mock child logs when it runs the query, which can lag the send under CPU load; the verdict uses the check.",
    "let lastCheck = null;",
    "const timingGate = () => {",
    "  const startedAt = Date.now();",
    "  const reason = timingActive(cfg.root);",
    "  lastCheck = { startedAt, endedAt: Date.now(), reason };",
    "  return reason;",
    "};",
    "const sampler = new PeakRamSampler({ intervalMs: cfg.interval, spawnSampler: () => {",
    "  const child = spawn(process.execPath, [cfg.mockSampler, cfg.callLog, cfg.label], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });",
    "  const write = child.stdin.write.bind(child.stdin);",
    "  child.stdin.write = (chunk, ...rest) => {",
    "    for (const line of String(chunk).split('\\n').map(l => l.trim()).filter(l => l && l !== 'QUIT')) {",
    "      const req = JSON.parse(line);",
    "      fs.appendFileSync(cfg.sendLog, JSON.stringify({ label: cfg.label, tick: req.tick, sentAt: Date.now(),",
    "        checkStartedAt: lastCheck ? lastCheck.startedAt : null, checkEndedAt: lastCheck ? lastCheck.endedAt : null,",
    "        checkReason: lastCheck ? lastCheck.reason : null }) + '\\n');",
    "    }",
    "    return write(chunk, ...rest);",
    "  };",
    "  return child;",
    "} });",
    "const slots = { ramFloorGiB: 8, cleared: () => true, measure: async () => ({ ram: 64, disk: 500, diskFloor: 60 }),",
    "  requeueReceipt: () => null };",
    "const operate = (action, dir, name, code) => {",
    "  if (action === 'queue-start') fs.renameSync(path.join(dir, name), path.join(dir, 'running', name));",
    "  else if (action === 'queue-finish') fs.renameSync(path.join(dir, 'running', name), path.join(dir, code === '0' ? 'done' : 'failed', name));",
    "};",
    "const launch = () => {",
    "  const child = new EventEmitter();",
    "  child.pid = cfg.fakePid;",
    "  (async () => {",
    "    if (cfg.claim) {",
    "      await waitFile(cfg.claimGo);",
    "      // What the watchdog writes when a bench step inside this batch is admitted (Slots.claim).",
    "      const files = new Slots(cfg.root);",
    "      const claim = { token: 'bench-' + process.pid, pid: process.pid, startTime: 'fixture', exe: 'node', mode: 'solo',",
    "        issue: 'fixture frame-time bench', jobKey: cfg.bat };",
    "      files.write('gpu_slot_1', claim);",
    "      files.write('gpu_solo', claim);",
    "      fs.writeFileSync(cfg.claimStart, String(Date.now()));",
    "      await sleep(cfg.holdMs);",
    "      fs.writeFileSync(cfg.claimEnd, String(Date.now()));",
    "      files.write('gpu_slot_1', null);",
    "      files.write('gpu_solo', null);",
    "    }",
    "    await waitFile(cfg.finish);",
    "    child.emit('close', 0);",
    "  })();",
    "  return child;",
    "};",
    "runNext(cfg.root, cfg.bat, { slots, operate, launch, sampler, sampleIntervalMs: cfg.interval, tx: fn => fn(), warn: () => {}, timingGate })",
    "  .then(code => fs.writeFileSync(cfg.result, JSON.stringify({ code, spawnCount: sampler.spawnCount, skipped: sampler.skippedTicks,",
    "    reason: sampler.lastSkipReason, workerPid: process.pid })))",
    "  .catch(e => fs.writeFileSync(cfg.result, JSON.stringify({ error: String(e && e.stack || e) })));"
  ].join('\n') + '\n');
  const callLog = file('cim_calls.jsonl');
  const sendLog = file('cim_sends.jsonl');
  const common = { root: home, interval, mockSampler, callLog, sendLog, finish: file('finish.flag'), claimGo: file('claim-go.flag'),
    claimStart: file('claim-start.txt'), claimEnd: file('claim-end.txt'), holdMs: 700 };
  const workers = [
    { label: 'pictures', bat: 'pictures-a.bat', fakePid: 8101, claim: false },
    { label: 'bencher', bat: 'bench-step-b.bat', fakePid: 8102, claim: true }
  ].map(w => {
    fs.writeFileSync(path.join(q, w.bat), `@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\nexit /b 0\r\n`);
    const cfg = { ...common, ...w, result: file(`${w.label}-result.json`) };
    const proc = spawn(process.execPath, [workerScript, require.resolve('../../../tools/pc/gpu_queue'),
      require.resolve('../../../tools/pc/gpu_slots'), JSON.stringify(cfg)], { windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let errText = '';
    proc.stderr.on('data', chunk => { errText += chunk; });
    return { ...cfg, proc, exit: once(proc, 'close'), err: () => errText };
  });
  const readJsonl = f => {
    try { return fs.readFileSync(f, 'utf8').trim().split(/\r?\n/).filter(Boolean).map(line => JSON.parse(line)); }
    catch { return []; }
  };
  const calls = () => readJsonl(callLog);
  const waitFor = async (predicate, label, timeoutMs = 15000) => {
    const deadline = Date.now() + timeoutMs;
    while (!predicate()) {
      assert(Date.now() < deadline, `timed out waiting for ${label}: ${workers.map(w => w.err()).join(' ')}`);
      await new Promise(resolve => setTimeout(resolve, 20));
    }
  };
  try {
    await waitFor(() => ['pictures', 'bencher'].every(l => calls().filter(c => c.label === l).length >= 2), 'both workers sampling');
    fs.writeFileSync(common.claimGo, 'go');
    await waitFor(() => fs.existsSync(common.claimEnd), 'the timing claim to end');
    const claimStart = Number(fs.readFileSync(common.claimStart, 'utf8'));
    const claimEnd = Number(fs.readFileSync(common.claimEnd, 'utf8'));
    await waitFor(() => calls().filter(c => c.label === 'pictures' && c.at > claimEnd).length >= 2, 'sampling to resume');
    fs.writeFileSync(common.finish, 'done');
    await Promise.all(workers.map(w => w.exit));
    const results = workers.map(w => JSON.parse(fs.readFileSync(w.result, 'utf8')));
    for (const r of results) assert(!r.error, r.error);
    assert.notEqual(results[0].workerPid, results[1].workerPid, 'two separate worker processes');
    // Issue 3766: judge each request by when the product decided to send it, not by when the child ran it. The claim
    // files are written before claimStart is read from the clock and cleared after claimEnd is read. A gate check reads
    // the files somewhere between its start and end stamps (a loaded CPU can pause it anywhere in between), so a check
    // whose whole span lies strictly inside (claimStart, claimEnd) must have seen the claim; a check touching either
    // edge, even in the same 1 ms clock step, may have read just before the write or just after the clear.
    // No request may be sent from a check inside the claim, and every send must follow a passing check.
    const sends = readJsonl(sendLog);
    for (const w of workers) assert(sends.some(s => s.label === w.label), `${w.label}: send log written`);
    const lateChecks = sends.filter(s => s.checkStartedAt === null || s.checkReason !== '' || (s.checkStartedAt > claimStart && s.checkEndedAt < claimEnd));
    assert.equal(lateChecks.length, 0, `CIM requests sent from a gate check made during a timing claim (claim ${claimStart} to ${claimEnd}): ${JSON.stringify(lateChecks)}`);
    // A query the child runs inside the claim must be a tick sent before the claim landed (already in flight), and each
    // sampler has at most one tick in flight, so at most one such query per worker.
    const sentBefore = new Set(sends.filter(s => s.checkStartedAt <= claimStart).map(s => `${s.label}:${s.tick}`));
    const during = calls().filter(c => c.at >= claimStart && c.at < claimEnd);
    const unexplained = during.filter(c => !sentBefore.has(`${c.label}:${c.tick}`));
    assert.equal(unexplained.length, 0, `CIM requests during another worker's timing claim: ${JSON.stringify(unexplained)}`);
    for (const w of workers) {
      const inFlight = during.filter(c => c.label === w.label);
      assert(inFlight.length <= 1, `${w.label}: more than one in-flight query ran during the claim: ${JSON.stringify(inFlight)}`);
    }
    assert(claimEnd - claimStart >= 500, 'the checked window is long enough to hold many ticks');
    for (const [i, r] of results.entries()) {
      assert.equal(r.code, 0);
      assert.equal(r.spawnCount, 1, `${workers[i].label}: one sampler process, idle through the claim`);
      assert(r.skipped >= 5, `${workers[i].label}: expected skipped ticks during the claim, got ${r.skipped}`);
      assert.match(r.reason, /timing claim gpu_(?:slot_1|solo) \(fixture frame-time bench\)/);
    }
    const admission = fs.readFileSync(path.join(q, 'logs', 'gpu_admission.log'), 'utf8');
    for (const w of workers) {
      const m = new RegExp(`GPU peak_ram job=${w.bat.replace(/\./g, '\\.')} peak_ws_mb=80 peak_private_mb=60 duration=\\S+ samples=(\\d+) skipped=(\\d+)`).exec(admission);
      assert(m && Number(m[2]) >= 5, `${w.bat} event line records skipped ticks:\n${admission}`);
    }
    const pictures = calls().filter(c => c.label === 'pictures');
    assert.equal(new Set(pictures.map(c => c.pid)).size, 1, 'the pictures worker kept the same sampler child before and after the claim');
    console.log(`PASS two real worker processes: 0 CIM requests sent from a gate check during the other's ${claimEnd - claimStart} ms timing claim (${during.length} already in flight); ticks skipped (${results.map(r => r.skipped).join(', ')}), sampler children kept`);
  } finally {
    if (!fs.existsSync(common.finish)) fs.writeFileSync(common.finish, 'done');
    for (const w of workers) if (w.proc.exitCode === null) { try { w.proc.kill(); } catch { /* fixture child only */ } }
  }
}

async function windowsPeakRamFixture(root) {
  const home = path.join(root, 'peak-fixture-win');
  const q = path.join(home, 'queue');
  for (const dir of ['logs', 'running', 'done', 'failed']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  fs.mkdirSync(path.join(home, 'build'), { recursive: true });
  // Issue 3471 run 3: two overlapping real attempts of ONE JOB. Each makes its own out_<stamp> folder (the second one
  // newer) and says so on its own output; each peak must land in its own folder, never in the newest one.
  const jobDir = path.join(home, 'shortpeak');
  const outDir = path.join(jobDir, 'out_20261209_100000_1');
  const jobDir2 = jobDir;
  const outDir2 = path.join(jobDir, 'out_20261209_100001_2');
  fs.mkdirSync(jobDir, { recursive: true });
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
    `echo PC_GPU_QUEUE_OUT=${outDir}`,
    `"${process.execPath}" "${allocScript}" 32 2000`,
    'exit /b %ERRORLEVEL%',
    ''
  ].join('\r\n');
  const batName2 = 'short-peak-2.bat';
  const batBody2 = [
    '@echo off',
    'rem PC_GPU_QUEUE=staged 6 8',
    'set "JOB=shortpeak"',
    `if not exist "${outDir2}" mkdir "${outDir2}"`,
    `echo PC_GPU_QUEUE_OUT=${outDir2}`,
    `"${process.execPath}" "${allocScript}" 40 1500`,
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
  assert.match(peakTxt, /^job=short-peak\.bat$/m, 'attempt 1 peak lands in attempt 1 folder, not the newer attempt 2 folder');
  assert.match(peakTxt, /^out_folder_from=job output line$/m);
  const peakTxt2 = fs.readFileSync(path.join(outDir2, 'peak_ram.txt'), 'utf8');
  assert.match(peakTxt2, /^job=short-peak-2\.bat$/m, 'attempt 2 peak lands in attempt 2 folder');
  const event2 = /GPU peak_ram job=short-peak-2\.bat peak_ws_mb=(\d+(?:\.\d+)?) /.exec(eventLog);
  assert(event2, 'second attempt has its own event line');
  assert.match(peakTxt2, new RegExp(`^peak_ws_mb=${event2[1]}$`, 'm'));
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

  // One real run can warn, but cannot lower the declaration.
  fs.writeFileSync(path.join(q, batName), batBody);
  ramFree = 10.6;
  const warnings = [];
  assert.equal(await runNext(home, batName, {
    slots, launch: launchBatch, operate, sampler: winSampler, tx, warn: line => warnings.push(line)
  }), 3);
  assert.equal(warnings.length, 1);
  assert(warnings[0].includes('short-peak.bat') && warnings[0].includes(`${peakWsMb} MB`), warnings[0]);
  console.log(`PASS Windows real jobs fixture: 1 PowerShell sampler for 2 overlapping attempts of one JOB, each peak in its own folder (peak_ws_mb=${peakWsMb} peak_private_mb=${peakPrivateMb} samples=${samples}), timing skipped, >2x warned`);
}

async function measuredAdmission(root) {
  const home = path.join(root, 'lean job');
  const q = path.join(home, 'queue');
  for (const dir of ['running', 'done', 'logs']) fs.mkdirSync(path.join(q, dir), { recursive: true });
  const name = 'q_gpu3352r3_shots_c1524415_1213.bat';
  const prior = 'q_gpu3370r2_ui_f05a2f19_1209.bat';
  const wrapper = (bat, ram = 6) => 'rem PC_GPU_QUEUE=staged ' + ram + ' 8\r\ncall "' +
    path.join(home, bat) + '" ' + 'a'.repeat(40) + '\r\nexit /b %ERRORLEVEL%\r\n';
  const body = 'OPUS3352_SHOTS_r3_c1524415.bat';
  const lean = 'set "OJ_SLOTS=1"\r\nset "OJ_LEAN_SLOT=1"\r\n';
  fs.writeFileSync(path.join(q, 'done', prior), wrapper('UI3370_SHOTS_r2_f05a2f19.bat'));
  const log = path.join(q, 'logs/gpu_admission.log');
  const event = 'GPU peak_ram job=' + prior + ' peak_ws_mb=3370.1 peak_private_mb=3564.9 duration=1927.9s samples=20 skipped=1';
  const shipyard = event.replace(prior, 'OPUS3352_SHOTS_r1_abcdef12.bat');
  const history = (...rows) => fs.writeFileSync(log, [...rows, ''].join('\r\n'));
  const pending = path.join(q, name), running = path.join(q, 'running', name);
  fs.writeFileSync(pending, wrapper(body));
  let ram = 14, change, launched;
  const slots = { ramFloorGiB: 8, cleared: () => true, requeueReceipt: () => null,
    measure: () => ({ ram, disk: 78, diskFloor: 30 }) };
  const run = () => runNext(home, name, { slots, operate(action) {
    if (action === 'queue-start') {
      fs.renameSync(pending, running);
      if (change) change();
    } else fs.renameSync(running, pending);
  }, launch(file, holder) {
    launched = holder.needs;
    const child = new EventEmitter();
    setImmediate(() => child.emit('close', 0));
    return child;
  } });
  assert.equal(await run(), 3, 'missing pinned copy retains the cold disk ask');
  assert.match(fs.readFileSync(log, 'utf8'), /DISK_HOLD .*"need":55834574848.*"minimum":45097156608/);
  fs.writeFileSync(path.join(home, body), lean);
  assert.equal(await run(), 3, 'no seeded slot retains the cold disk ask');
  fs.mkdirSync(path.join(home, 'slots/slot_gpu_1/repo/godot'), { recursive: true });
  assert.equal(await run(), 3, 'an empty project folder proves nothing');
  seedWarmSlot(home, 'slot_gpu_2');
  assert.equal(await run(), 3, 'a different warm slot cannot vouch for the selected cold slot');
  const dir = seedWarmSlot(home);
  const owner = path.join(dir, 'owner.txt');
  const project = path.join(dir, 'repo/godot/project.godot');
  const last = path.join(dir, 'last_use.txt');
  const stamp = fs.readFileSync(last);
  fs.appendFileSync(last, 'stale');
  assert.equal(await run(), 3, 'receipt must match the last use');
  fs.writeFileSync(last, stamp);
  const ledger = path.join(dir, 'write_ledger.json');
  const record = JSON.parse(fs.readFileSync(ledger));
  const otherHead = 'f'.repeat(40);
  const otherStamp = stamp.toString().replace(record.head, otherHead);
  fs.writeFileSync(last, otherStamp);
  fs.writeFileSync(ledger, JSON.stringify({ ...record, head: otherHead,
    clean: createHash('sha256').update(otherStamp).digest('hex') }));
  assert.equal(await run(), 3, 'matching receipts still need the real checkout HEAD');
  fs.writeFileSync(last, stamp);
  fs.writeFileSync(ledger, JSON.stringify(record));
  fs.writeFileSync(owner, 'job process 123 456\n');
  assert.equal(await run(), 3, 'a busy slot cannot qualify');
  fs.appendFileSync(owner, 'released now\n');
  fs.writeFileSync(project, 'modified');
  assert.equal(await run(), 3, 'dirty checkout must stay cold');
  fs.writeFileSync(project, 'fixture');
  change = () => fs.writeFileSync(path.join(dir, 'repo/extra.txt'), 'untracked');
  assert.equal(await run(), 3, 'checkout dirtied while claiming loses the warm allowance');
  fs.unlinkSync(path.join(dir, 'repo/extra.txt'));
  change = () => fs.writeFileSync(path.join(home, body), 'set "OJ_SLOTS=0"');
  assert.equal(await run(), 3, 'changed pinned copy defers before launch');
  assert(!launched);
  change = false;
  fs.writeFileSync(path.join(home, body), lean);
  ram = 12.8;
  const hud = event.replace('3564.9', '965.1');
  history(hud, hud, hud + ' result=ok family=ui3370_shots%7Cui-shots');
  assert.equal(await run(), 3, 'HUD measurements cannot admit Shipyard');
  history(shipyard, shipyard, shipyard.replace('skipped=1', 'skipped=2'), shipyard.replace('skipped=1', 'skipped=174'),
    shipyard.replace(' skipped=1', ''), shipyard + ' result=failed');
  assert.equal(await run(), 3, 'two good runs, exactly 10% skipped, worse, unknown and failed runs');
  history('x'.repeat(256 * 1024 - 20), shipyard, shipyard.replace('3564.9', '3400'),
    shipyard.replace('3564.9', '3500') + ' result=ok family=opus3352_shots%7C', shipyard.replace('3564.9', '8000') + ' result=failed');
  ram = 12;
  assert.equal(await run(), 3, 'do not round 4.003 GiB down to 4');
  ram = 12.8;
  assert.equal(await run(), 0);
  assert.deepEqual(launched, { ram: 3564.9 * 1.15 / 1024, vram: 8 });
  assert.match(fs.readFileSync(log, 'utf8'), /admitted on measured peak 3564.9 MiB \(declared 6 GiB\)/);
  assert.match(fs.readFileSync(path.join(q, 'logs', name + '.log'), 'utf8'), /DISK_OK .*"need":12884901888/);
  fs.writeFileSync(pending, wrapper(body, 3));
  assert.equal(await run(), 0);
  assert.equal(launched.ram, 3);
  fs.writeFileSync(pending, wrapper(body));
  const small = shipyard.replace('3564.9', '500');
  history(small, small, small);
  ram = 9.9;
  assert.equal(await run(), 3, '8 GiB floor plus 2 GiB minimum still applies');
  ram = 10;
  assert.equal(await run(), 0);
  assert.equal(launched.ram, 2);
  ram = 12.8;
  const head = 'rem PC_GPU_QUEUE=staged 6 8\r\n' + lean + 'set "HEAD=opus_job_head.bat"\r\nset "JOB=shipyard"\r\n' +
    'call "%HEAD%" checkout new %PIN%\r\ncall "%JW%" run --script res://ui/proof.gd\r\n';
  fs.writeFileSync(pending, head);
  fs.writeFileSync(path.join(q, 'done', prior), head.replace('new', 'old'));
  history(event, event, event);
  fs.writeFileSync(pending, head.replace('shipyard', 'hud'));
  assert.equal(await run(), 3, 'same head and script for a different screen');
  fs.writeFileSync(pending, head);
  assert.equal(await run(), 0, 'same job head steps and script with a different wrapper name');
  assert.equal(launched.ram, 3564.9 * 1.15 / 1024);
  fs.writeFileSync(pending, head.replace('proof.gd', 'bake.gd'));
  assert.equal(await run(), 3, 'different head workload keeps its own ask');
  fs.writeFileSync(running, 'already running');
  assert.equal(await run(), 3);
  assert.equal(fs.readFileSync(running, 'utf8'), 'already running');
  console.log('PASS #3854: measured family RAM, limits and wrapped lean slot disk recheck');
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
  // This overlap fixture needs room for multiple setup leases above the configured floor.
  const good = { ram: 14, vram: 16, disk: 150, diskFloor: 60 };
  let readings = good;
  const live = new Set([process.pid]);
  const identify = ids => new Map(ids.filter(pid => live.has(pid)).map(pid => [pid, { pid, startTime: String(pid), exe: 'fixture' }]));
  let now = Date.now();
  const slots = new Slots(root, identify, { measure: () => readings, now: () => now });
  const jobs = new Map();
  const add = (label, spec, checkout = 'set "OJ_SLOTS=1"') => {
    const name = label + '.bat';
    fs.writeFileSync(path.join(q, name), `@echo off\r\nrem PC_GPU_QUEUE=${spec}\r\n${checkout}\r\nexit /b 0\r\n`);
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
    readings = { ...good, disk: 55, diskFloor: 42 };
    for (const [label, checkout] of [['unset', 'rem OJ_SLOTS=1'], ['cold', 'set "OJ_SLOTS=0"'],
      ['fresh', 'set "OJ_SLOTS=1"\r\nset "LB_FRESH=1"']]) {
      const cold = add(label, 'staged', checkout);
      assert.equal(await Promise.race([once(cold.ready, 'ready'), cold.try()]), 3, label + ' checkout needs the cold allowance');
      assert(cold.queued());
      fs.renameSync(path.join(q, cold.name), path.join(q, 'done', cold.name));
    }
    seedWarmSlot(root);
    const warm = await add('warm', 'staged').start();
    assert.equal(slots.read('queue/logs/setup_disk.json')[0].volumes[0].remainingBytes, 12 * 2 ** 30);
    await warm.finish();
    readings = good;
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
    seedWarmSlot(root, 'slot_gpu_2');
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
      const result = behind.try();
      workerResults.push(result);
      return Promise.race([once(behind.ready, 'ready').then(() => 0), result]);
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
    await measuredAdmission(root);
    await longLivedSamplerAndTimingSkip(root);
    await overlappingAttemptsOutFolder(root);
    await timingGateUnit(root);
    await twoWorkerTimingFixture(root);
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
