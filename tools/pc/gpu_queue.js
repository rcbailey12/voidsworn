'use strict';
// The root watcher owns the queue lock. The scanner tries batches oldest first.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile, spawn } = require('child_process');
const { createHash, randomUUID } = require('crypto');
const { once } = require('events');
const { promisify } = require('util');
const { Slots, needsFor, transaction } = require('./gpu_slots');
const warmSlots = [...require('./facts.json').gpu.warmSlots, 'slot_cpu'];
const exec = promisify(execFile);
const batchName = /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i;

function queueSpec(source, label) {
  const lines = source.split(/\r?\n/);
  const marks = lines.filter(line => /^\s*rem\s+PC_GPU_QUEUE\b/i.test(line));
  if (!marks.length) return null;
  const m = /^\s*rem\s+PC_GPU_QUEUE=(shared|solo|staged)(?:\s+(\d+(?:\.\d+)?)(?:\s+(\d+(?:\.\d+)?))?)?\s*$/i.exec(marks[0]);
  if (!m || marks.length !== 1) throw new Error('expected one rem PC_GPU_QUEUE=shared|solo|staged [RAM_GiB [VRAM_GiB]] line');
  const mode = m[1].toLowerCase();
  // Split a mixed job at a real checkout boundary. The first wrapper finishes its shared work and releases its
  // checkout normally. The timing-only continuation names that run's unique batch filename, then takes its own lease.
  const timing = lines.filter(line => /^\s*rem\s+PC_GPU_TIMING_AFTER\b/i.test(line));
  const timingAfter = timing.length ? /^\s*rem\s+PC_GPU_TIMING_AFTER=(.*?)\s*$/i.exec(timing[0])?.[1] : undefined;
  if (timing.length && (timing.length !== 1 || mode !== 'staged' || !batchName.test(timingAfter || '') ||
      timingAfter.toLowerCase() === label.toLowerCase())) {
    throw new Error('expected one rem PC_GPU_TIMING_AFTER=<picture-batch.bat> line on a staged timing continuation');
  }
  const shipMarks = lines.filter(line => /^\s*rem\s+PC_GPU_SHIP\b/i.test(line));
  const ship = /^\s*rem\s+PC_GPU_SHIP=(\S+)\s*$/i.exec(shipMarks[0])?.[1];
  if (shipMarks.length && (shipMarks.length !== 1 || !require('./ship_recipe_lock').hullId.test(ship || ''))) {
    throw new Error('expected one rem PC_GPU_SHIP=<recipe hull id> line');
  }
  return { mode, needs: needsFor(label, 1, m[2], m[3]), ...(timingAfter ? { timingAfter } : {}),
    ...(ship ? { ship: ship.toLowerCase() } : {}) };
}

function append(file, line) {
  fs.appendFileSync(file, `[${new Date().toISOString()}] ${line}\r\n`);
}
function queueRecord(queue, name) {
  try { return JSON.parse(fs.readFileSync(path.join(queue, 'logs', `${name}.status.json`), 'utf8').replace(/^\uFEFF/, '')); }
  catch (e) { if (e.code !== 'ENOENT' && !(e instanceof SyntaxError)) throw e; return null; }
}

function isParked(record) {
  return record?.status === 'parked';
}

function requeued(record) {
  return record?.status === 'queued' &&
    (record?.reason === 'requeued on current tools' ||
      record?.reason === 'resumed from park' ||
      record?.resumed_from_park === true);
}

async function queueOp(action, queue, name, ...args) {
  const helper = process.env.RC_HELPER || path.join(__dirname, 'runner_common.ps1');
  await exec('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', helper,
    action, queue, name, ...args], { windowsHide: true });
}

async function soloQueueBusy(queue, slots, timingContinuation) {
  const running = path.join(queue, 'running');
  const jobs = new Set();
  const timing = [];
  for (const entry of fs.readdirSync(running, { withFileTypes: true })) {
    if (!entry.isFile() || !/\.bat$/i.test(entry.name)) continue;
    let source;
    try { source = fs.readFileSync(path.join(running, entry.name), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT') continue; throw e; }
    // A timing-only batch holds the queue place during setup too, before it has a watchdog waiter.
    // Use the running entry so finish, defer and startup recovery clear the hold as usual.
    try {
      const spec = queueSpec(source, entry.name);
      if (spec?.mode === 'solo' || spec?.timingAfter) {
        if (!timingContinuation) return true;
        timing.push(entry.name.toLowerCase());
      }
    }
    catch { continue; } // A malformed mark is not a solo reservation.
    jobs.add(entry.name.toLowerCase());
  }
  if (!timingContinuation) return slots.hasSoloQueueStep(jobs);
  const steps = await slots.soloQueueSteps();
  if (!steps) return true;
  const active = new Set(steps.active.map(step => step.jobKey));
  // Only one batch may prepare ahead. A running timing wrapper without a GPU claim is still in prep, waiting,
  // between samples or finishing. Never give out a third warm reservation while the next batch is already in line.
  return timing.some(job => !active.has(job)) || steps.waiting.some(step => !step.jobKey || !active.has(step.jobKey));
}

async function shipQueueHolder(root, queue, ship) {
  const { liveOwner } = require('./ship_recipe_lock');
  const owner = await liveOwner(path.join(root, 'recipe', ship));
  if (owner) return `${owner.job} (PID ${owner.pid})`;
  // A declared wrapper may still be preparing to call ship_job.bat. Its running entry
  // covers this gap, before there is a recipe lock to inspect.
  const running = path.join(queue, 'running');
  for (const name of fs.readdirSync(running).filter(name => /\.bat$/i.test(name))) {
    let source;
    try { source = fs.readFileSync(path.join(running, name), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT' || e.code === 'EISDIR') continue; throw e; }
    let spec;
    try { spec = queueSpec(source, name); } catch { continue; }
    if (spec?.ship === ship) return name;
  }
  return null;
}

async function runNext(root, name, { slots = new Slots(root), launch, operate = queueOp, started = () => {} } = {}) {
  if (!batchName.test(name)) throw new Error('unsafe GPU queue batch name');
  const q = path.join(root, 'queue');
  const pending = path.join(q, name);
  const running = path.join(q, 'running', name);
  const admissionLog = path.join(q, 'logs', 'gpu_admission.log');
  const log = path.join(q, 'logs', name + '.log');
  const source = fs.lstatSync(pending);
  const report = line => append(admissionLog, `GPU hold ${name}: ${line}`);
  if (!source.isFile() || source.isSymbolicLink()) { report('queue entry is not a plain file'); return 4; }
  let spec;
  try { spec = queueSpec(fs.readFileSync(pending, 'utf8'), name); }
  catch (e) { report(e.message); return 4; }
  if (!spec) { report('missing rem PC_GPU_QUEUE mode mark'); return 4; }
  if (fs.existsSync(running)) return 3;
  const priorRecord = queueRecord(q, name);
  if (isParked(priorRecord)) {
    report('parked by stop_run; waiting for explicit resume');
    return 3;
  }
  if (spec.timingAfter && !fs.lstatSync(path.join(q, 'done', spec.timingAfter), { throwIfNoEntry: false })?.isFile()) {
    report(`timing setup waits for ${spec.timingAfter} to finish`);
    return 3;
  }
  const current = toolStamp(root, 'tools_live/current.txt');
  const toolsVersion = process.env.PC_PREPARED_TOOLS_VERSION || current;
  if (current !== 'unknown' && current.toLowerCase() !== toolsVersion.toLowerCase()) {
    report('tools_live changed before dispatch'); return 3;
  }
  const holder = { ...spec, token: randomUUID(), toolsVersion, resume: requeued(priorRecord) };
  // All three labels describe steps, not a booking for the batch. Setup needs host resources, never VRAM.
  const { ram, disk, diskFloor } = await slots.measure(root, { gpu: false });
  const why = !slots.cleared() ? 'gpu_go.txt' : !(ram >= slots.ramFloorGiB + spec.needs.ram) ? 'RAM'
    : !(disk > diskFloor) ? 'disk' : '';
  if (why) { report(`setup; ${why}`); return 3; }
  let fd;
  try {
    if (spec.ship) {
      const holdingShip = await shipQueueHolder(root, q, spec.ship);
      if (holdingShip) { report(`recipe ${spec.ship} is held by ${holdingShip}`); return 3; }
    }
    if ((spec.mode === 'solo' || spec.timingAfter) && await soloQueueBusy(q, slots, !!spec.timingAfter)) {
      report('another solo step is preparing, waiting or measuring');
      return 3;
    }
    if (!slots.cleared()) { report('gpu_go.txt changed before launch'); return 3; }
    // Use the same claim, retry count and verdict as the serial watcher.
    try { await operate('queue-start', q, name, 'gpu-warm', String(process.pid), holder.token); }
    catch (e) { if (e.code === 3) return 3; throw e; }
    if (!slots.cleared()) {
      report('gpu_go.txt changed while claiming the batch');
      await operate('queue-defer', q, name);
      return 3;
    }
    holder.batchHash = createHash('sha256').update(fs.readFileSync(running)).digest('hex');
    // The worker identity covers claim and finish. The inherited log also
    // keeps startup recovery from moving a batch that outlives its worker.
    fd = fs.openSync(log, 'a');
    append(log, `started, build tools=${toolStamp(root, 'build/tools_version.txt')} tools_live=${toolsVersion}`);
    if (process.env.PC_QUEUE_TOOLS_PREPARED === '1') {
      fs.appendFileSync(log, `prepare tools refresh: build and tools_live; verified version=${toolsVersion}\r\n`);
    }
    append(log, `${holder.mode} job started without a GPU booking; the watchdog admits each GPU step`);
    let code = 1;
    try {
      const child = launch(running, holder, fd, root);
      const completion = new Promise(resolve => {
        child.once('error', e => append(log, 'launch failed: ' + e.message));
        child.once('close', code => resolve(code ?? 1));
      });
      started(0);
      code = await completion;
    } catch (e) { append(log, 'launch failed: ' + e.message); }
    fs.closeSync(fd);
    fd = undefined;
    const receipt = slots.requeueReceipt(holder.token);
    if (receipt?.jobKey === name.toLowerCase()) {
      await operate('queue-requeue', q, name);
      if (!isParked(queueRecord(q, name))) {
        append(path.join(q, 'logs', 'watcher.log'), `${name}: requeued on current tools (${receipt.from} -> ${receipt.to})`);
      }
    } else await operate('queue-finish', q, name, String(code), holder.token);
    return 0;
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
  }
}

function toolStamp(root, file) {
  try { return fs.readFileSync(path.join(root, file), 'utf8').trim() || 'unknown'; }
  catch { return 'unknown'; }
}

function launchBatch(batch, holder, log, root) {
  return spawn(process.env.ComSpec || 'cmd.exe', ['/d', '/s', '/c', '""%PC_GPU_QUEUE_BAT%""'], {
    windowsVerbatimArguments: true, windowsHide: true, cwd: path.join(root, 'build'), stdio: ['ignore', log, log],
    env: { ...process.env, JW_NO_REFRESH: '1', PC_GPU_QUEUE_BAT: batch,
      PC_GPU_QUEUE_TOKEN: holder.token, PC_GPU_QUEUE_MODE: holder.mode, PC_GPU_QUEUE_JOB: path.basename(batch).toLowerCase(),
      PC_GPU_QUEUE_RESUME: holder.resume ? '1' : '', PC_GPU_QUEUE_BATCH_SHA: holder.batchHash,
      PC_PREPARED_TOOLS_VERSION: holder.toolsVersion === 'unknown' ? '' : holder.toolsVersion,
      PC_GPU_RAM_GB: String(holder.needs.ram), PC_GPU_VRAM_GB: String(holder.needs.vram) }
  });
}

function queuedNames(root) {
  const q = path.join(root, 'queue');
  return fs.readdirSync(q).filter(name => /\.bat$/i.test(name)).map(name => {
    try {
      const time = fs.lstatSync(path.join(q, name)).mtimeMs;
      const record = queueRecord(q, name);
      if (isParked(record)) return null;
      const front = requeued(record);
      return { name, time, front };
    }
    catch (e) { if (e.code !== 'ENOENT') throw e; return null; }
  }).filter(Boolean).sort((a, b) => Number(b.front) - Number(a.front) || a.time - b.time ||
    a.name.localeCompare(b.name)).map(row => row.name);
}

async function repairWarmHolds(root) {
  const log = path.join(root, 'queue', 'logs', 'watcher.log');
  try {
    const { stdout, stderr } = await exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
      '-File', path.join(__dirname, 'jobs', 'opus_job_head.ps1'), 'slotqueueheal'], { windowsHide: true, timeout: 240000 });
    for (const line of `${stdout}\n${stderr}`.split(/\r?\n/).filter(line => line.trim())) append(log, line);
  } catch (e) { append(log, `GPU warm slot heal will retry: ${e.message}`); }
}

async function startWarmHoldRepair(root) {
  const worker = spawn(process.execPath, [__filename, 'heal-worker', root], {
    cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: 'ignore'
  });
  await once(worker, 'spawn');
  worker.unref();
}

async function healWarmHolds(root, { start = process.platform === 'win32' ? startWarmHoldRepair : null, now = Date.now } = {}) {
  const queue = path.join(root, 'queue');
  const log = path.join(queue, 'logs', 'watcher.log');
  try {
    if (!start || !warmSlots.some(name => {
      const dir = path.join(root, 'slots', name);
      try { return fs.readdirSync(dir).some(file => file === 'hold.txt' || /^hold\.txt\..+\.clearing$/.test(file)); }
      catch (e) { if (e.code === 'ENOENT') return false; throw e; }
    })) return;
    const cooldown = path.join(queue, 'gpu_slot_heal.cooldown');
    const due = await transaction(() => {
      const time = now();
      const stamp = fs.lstatSync(cooldown, { throwIfNoEntry: false });
      if (stamp && !stamp.isFile()) throw new Error('warm slot heal cooldown is not a plain file');
      if (stamp && time - stamp.mtimeMs < 60000) return false;
      if (!stamp) fs.closeSync(fs.openSync(cooldown, 'wx'));
      fs.utimesSync(cooldown, time / 1000, time / 1000);
      return true;
    });
    if (due) await start(root);
  } catch (e) { append(log, `GPU warm slot heal will retry: ${e.message}`); }
}

async function scan(root, { slots = new Slots(root), dispatch = name => dispatchWorker(root, name), heal } = {}) {
  try {
    // Keep a waiting solo in place, but let a staged or shared batch use a free warm slot now.
    for (const name of queuedNames(root)) {
      if (await dispatch(name) === 0) return name;
    }
    if (slots.cleared()) await slots.pictureQueueIdle();
    return null;
  } finally {
    // The scanner waits for the repair worker to spawn, never for PowerShell to finish.
    await healWarmHolds(root, heal);
  }
}

function dispatchWorker(root, name) {
  // Wait for the decision, not the batch. The worker and its command keep their own lifetime and log.
  return new Promise(resolve => {
    const worker = spawn(process.execPath, [__filename, 'worker', root, name], {
      cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: ['ignore', 'ignore', 'ignore', 'ipc']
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
  if (process.platform !== 'win32' || !root) throw new Error('GPU queue needs a Windows root');
  if (action === 'heal') {
    await healWarmHolds(root, { start: repairWarmHolds });
  } else if (action === 'heal-background') {
    await healWarmHolds(root);
  } else if (action === 'heal-worker') {
    await repairWarmHolds(root);
  } else if (action === 'scan') {
    try {
      const started = await scan(root);
      if (started) fs.writeFileSync(path.join(root, 'queue', 'dispatch-result.txt'), `queue: ${started} started\r\n`);
      // A disconnected worker is independent. The watcher must never wait for its batch's process tree.
      process.exit(started ? 0 : 3);
    } catch (e) {
      append(path.join(root, 'queue', 'logs', 'gpu_admission.log'), 'GPU scan failed: ' + e.message);
      throw e;
    }
  } else if (action === 'dispatch' && name) {
    process.exitCode = await dispatchWorker(root, name);
  } else if (action === 'worker' && process.send) {
    let sent = false;
    const reply = (code, error) => {
      if (!sent && process.connected) { sent = true; process.send({ code, error }, () => {}); }
    };
    try { reply(await runNext(root, name, { launch: launchBatch, started: reply })); }
    catch (e) {
      append(path.join(root, 'queue', 'logs', 'gpu_admission.log'), `GPU hold ${name}: ${e.message}`);
      reply(1, e.message);
    }
  } else throw new Error('expected GPU queue dispatch');
}

if (require.main === module) main(process.argv.slice(2)).catch(e => { console.error(e.message); process.exitCode = 1; });
module.exports = { queueSpec, runNext, launchBatch, scan };
