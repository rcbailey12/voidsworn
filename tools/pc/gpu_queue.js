'use strict';
// Invoked by the root watcher, which owns the queue lock and chooses the oldest batch.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile, spawn } = require('child_process');
const { randomUUID } = require('crypto');
const { promisify } = require('util');
const { Slots, needsFor } = require('./gpu_slots');
const exec = promisify(execFile);

function queueSpec(source, label) {
  const lines = source.split(/\r?\n/).filter(line => /^\s*rem\s+PC_GPU_QUEUE\b/i.test(line));
  if (!lines.length) return null;
  const m = /^\s*rem\s+PC_GPU_QUEUE=(shared|solo|staged)(?:\s+(\d+(?:\.\d+)?)(?:\s+(\d+(?:\.\d+)?))?)?\s*$/i.exec(lines[0]);
  if (!m || lines.length !== 1) throw new Error('expected one rem PC_GPU_QUEUE=shared|solo|staged [RAM_GiB [VRAM_GiB]] line');
  return { mode: m[1].toLowerCase(), needs: needsFor(label, 1, m[2], m[3]) };
}

function append(file, line) {
  fs.appendFileSync(file, `[${new Date().toISOString()}] ${line}\r\n`);
}

async function queueOp(action, queue, name, ...args) {
  const helper = process.env.RC_HELPER || path.join(__dirname, 'runner_common.ps1');
  await exec('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', helper,
    action, queue, name, ...args], { windowsHide: true });
}

async function runNext(root, name, { slots = new Slots(root), launch, operate = queueOp, started = () => {} } = {}) {
  if (!/^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i.test(name)) throw new Error('unsafe GPU queue batch name');
  const q = path.join(root, 'queue');
  const pending = path.join(q, name);
  const running = path.join(q, 'running', name);
  const admissionLog = path.join(q, 'logs', 'gpu_admission.log');
  const log = path.join(q, 'logs', name + '.log');
  const source = fs.lstatSync(pending);
  if (!source.isFile() || source.isSymbolicLink()) throw new Error('GPU queue entry is not a plain file');
  const spec = queueSpec(fs.readFileSync(pending, 'utf8'), name);
  if (!spec) return 4;
  if (fs.existsSync(running)) return 3;
  const holder = { ...spec, queue: true, issue: name, token: randomUUID(), pid: process.pid, started: new Date().toISOString() };
  const staged = spec.mode === 'staged';
  let reported = false;
  const report = line => { append(admissionLog, line); reported = true; };
  if (staged) {
    // The watcher serializes dispatch decisions, not jobs. Bound concurrent staged jobs that
    // have not yet acquired their warm checkout, without reserving a GPU or any VRAM: one per warm slot (issue 3095,
    // the slot count is the real bound, each a seeded checkout on disk; there is no separate job-count ceiling).
    const active = fs.readdirSync(path.dirname(running), { withFileTypes: true }).filter(entry => {
      if (!entry.isFile() || !/\.bat$/i.test(entry.name)) return false;
      try { return queueSpec(fs.readFileSync(path.join(path.dirname(running), entry.name), 'utf8'), entry.name)?.mode === 'staged'; }
      catch { return false; } // A different worker may have just filed its batch.
    });
    const { ram, disk, diskFloor } = await slots.measure(root);
    const why = !slots.cleared() ? 'gpu_go.txt' : active.length >= slots.limits.warmSlots.length ? 'staged: every warm checkout taken'
      : !(ram >= slots.ramFloorGiB + spec.needs.ram) ? 'RAM' : !(disk > diskFloor) ? 'disk' : '';
    if (why) { report(`GPU hold ${name}: staged checkout/import; ${why}`); return 3; }
  } else if (!await slots.step(holder, holder, { report })) {
    if (!reported) report(`GPU hold ${name}: claim snapshot changed or process identities unavailable; rechecking`);
    return 3;
  }
  let fd;
  try {
    if (!slots.cleared()) { report(`GPU hold ${name}: gpu_go.txt changed before launch`); return 3; }
    // Use the same claim, retry count and verdict as the serial watcher.
    try { await operate('queue-start', q, name, 'gpu-warm', String(process.pid)); }
    catch (e) { if (e.code === 3) return 3; throw e; }
    if (!slots.cleared()) {
      report(`GPU hold ${name}: gpu_go.txt changed while claiming the batch`);
      await operate('queue-defer', q, name);
      return 3;
    }
    // The worker identity covers claim and finish. The inherited log also
    // keeps startup recovery from moving a batch that outlives its worker.
    fd = fs.openSync(log, 'a');
    const toolsVersion = process.env.PC_PREPARED_TOOLS_VERSION || toolStamp(root, 'tools_live/current.txt');
    append(log, `started, build tools=${toolStamp(root, 'build/tools_version.txt')} tools_live=${toolsVersion}`);
    if (staged) append(log, 'staged job started without a GPU booking; the watchdog admits each render');
    let code = 1;
    try {
      const child = launch(running, holder, fd, root);
      const completion = new Promise(resolve => {
        child.once('error', e => append(log, 'launch failed: ' + e.message));
        child.once('close', code => resolve(code ?? 1));
      });
      if (!staged && child.pid) {
        try { await slots.trackProcess(holder.token, child.pid); }
        catch (e) { append(log, 'GPU queue command identity: ' + e.message); }
      }
      started(0);
      code = await completion;
    } catch (e) { append(log, 'launch failed: ' + e.message); }
    fs.closeSync(fd);
    fd = undefined;
    await operate('queue-finish', q, name, String(code));
    return 0;
  } finally {
    if (fd !== undefined) fs.closeSync(fd);
    if (!staged) await slots.release(holder.token);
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
      PC_GPU_QUEUE_TOKEN: holder.mode === 'staged' ? '' : holder.token,
      PC_GPU_RAM_GB: String(holder.needs.ram), PC_GPU_VRAM_GB: String(holder.needs.vram) }
  });
}

async function main([action, root, name]) {
  if (process.platform !== 'win32' || !root || !name) throw new Error('GPU queue needs a Windows root and batch name');
  if (action === 'dispatch') {
    // The watcher waits for the decision, not the batch. The worker and its command
    // keep their own lifetime and log, including if the watcher closes.
    const worker = spawn(process.execPath, [__filename, 'worker', root, name], {
      cwd: os.tmpdir(), detached: true, windowsHide: true, stdio: ['ignore', 'ignore', 'ignore', 'ipc']
    });
    worker.on('error', e => { console.error(e.message); process.exitCode = 1; });
    worker.on('message', ({ code, error }) => {
      if (error) console.error(error);
      process.exitCode = code;
      if (worker.connected) worker.disconnect();
      worker.unref();
    });
    worker.on('exit', () => { process.exitCode ??= 1; });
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
module.exports = { queueSpec, runNext, launchBatch };
