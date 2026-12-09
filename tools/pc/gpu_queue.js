'use strict';
// The root watcher owns the queue lock. The scanner tries batches oldest first.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile, spawn } = require('child_process');
const { createHash, randomUUID } = require('crypto');
const { once } = require('events');
const { promisify } = require('util');
const { Slots, needsFor, transaction, validPid, recordPeakHistory, checkStagedRamAsk } = require('./gpu_slots');
const warmSlots = [...require('./facts.json').gpu.warmSlots, 'slot_cpu'];
const exec = promisify(execFile);
const batchName = /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i;
const MiB = 2 ** 20;
const DEFAULT_SAMPLE_INTERVAL_MS = 3000;
const RESERVED_JOB_DIRS = new Set(['queue', 'queue_b', 'build', 'slots', 'tools_live']);
const PS_TREE_QUERY = [
  "$ErrorActionPreference = 'Stop'",
  "[Console]::OutputEncoding = [Text.Encoding]::UTF8",
  "Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,WorkingSetSize,PrivatePageCount,CreationDate | ForEach-Object {",
  "  $c = if ($_.CreationDate) { $_.CreationDate.ToFileTimeUtc() } else { 0 }",
  "  $ws = if ($null -ne $_.WorkingSetSize) { $_.WorkingSetSize } else { 0 }",
  "  $pv = if ($null -ne $_.PrivatePageCount) { $_.PrivatePageCount } else { 0 }",
  '  "$($_.ProcessId)|$($_.ParentProcessId)|$ws|$pv|$c"',
  "}"
].join('; ');

function bytesToMb(bytes) {
  return Number.isFinite(bytes) && bytes > 0 ? Math.round(bytes / MiB * 10) / 10 : 0;
}

function parseProcessTable(text) {
  const rows = [];
  for (const rawLine of String(text || '').split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line) continue;
    const m = /^(\d+)\|(\d+)\|(\d+)\|(\d+)(?:\|(\d+))?$/.exec(line);
    if (!m) continue;
    const pid = Number(m[1]), ppid = Number(m[2]), wsBytes = Number(m[3]), privateBytes = Number(m[4]);
    if (!Number.isSafeInteger(pid) || !Number.isSafeInteger(ppid) ||
        !Number.isSafeInteger(wsBytes) || !Number.isSafeInteger(privateBytes)) continue;
    rows.push({ pid, ppid, wsBytes, privateBytes, created: m[5] ? BigInt(m[5]) : 0n });
  }
  return rows;
}

function measureProcessTree(rows, rootPid, seen = new Map()) {
  if (!validPid(rootPid) || !Array.isArray(rows) || !rows.length) return null;
  const byPid = new Map();
  const children = new Map();
  for (const row of rows) {
    byPid.set(row.pid, row);
    let list = children.get(row.ppid);
    if (!list) { list = []; children.set(row.ppid, list); }
    list.push(row);
  }
  const visited = new Set();
  const queue = [];
  const enqueue = row => {
    if (!row || visited.has(row.pid)) return;
    visited.add(row.pid);
    seen.set(row.pid, row.created);
    queue.push(row);
  };
  const root = byPid.get(rootPid);
  if (root) {
    const priorRootCreated = seen.get(rootPid);
    if (priorRootCreated === undefined || priorRootCreated === 0n || root.created === 0n || root.created === priorRootCreated) {
      enqueue(root);
    }
  }
  for (const [ancPid, ancCreated] of [...seen.entries()]) {
    const liveAnc = byPid.get(ancPid);
    if (liveAnc) {
      if (ancCreated === 0n || liveAnc.created === 0n || liveAnc.created === ancCreated) {
        enqueue(liveAnc);
      } else if (ancCreated > 0n) {
        for (const kid of children.get(ancPid) || []) {
          if (kid.pid !== 0 && kid.created >= ancCreated && kid.created < liveAnc.created) enqueue(kid);
        }
      }
    } else if (ancCreated > 0n) {
      for (const kid of children.get(ancPid) || []) {
        if (kid.pid !== 0 && kid.created >= ancCreated) enqueue(kid);
      }
    }
  }
  for (let i = 0; i < queue.length; i++) {
    const parent = queue[i];
    for (const kid of children.get(parent.pid) || []) {
      if (kid.pid === 0 || visited.has(kid.pid)) continue;
      if (parent.created > 0n && kid.created > 0n && kid.created < parent.created) continue;
      enqueue(kid);
    }
  }
  if (!visited.size) return null;
  let wsBytes = 0, privateBytes = 0;
  for (const pid of visited) {
    const row = byPid.get(pid);
    if (!row) continue;
    wsBytes += row.wsBytes;
    privateBytes += row.privateBytes;
  }
  return { wsBytes, privateBytes, wsMb: bytesToMb(wsBytes), privateMb: bytesToMb(privateBytes), procs: visited.size };
}

async function sampleProcessTree(rootPid, seen = new Map()) {
  if (process.platform !== 'win32' || !validPid(rootPid)) return null;
  const { stdout, stderr } = await exec('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', PS_TREE_QUERY],
    { encoding: 'utf8', windowsHide: true, timeout: 4000, maxBuffer: 2 * 1024 * 1024 });
  if (stderr && stderr.trim()) return null;
  return measureProcessTree(parseProcessTable(stdout), rootPid, seen);
}

function sampleIntervalFor(override) {
  const raw = override !== undefined ? override : process.env.PC_GPU_RAM_SAMPLE_MS;
  if (raw === undefined || raw === '') return DEFAULT_SAMPLE_INTERVAL_MS;
  const n = Number(raw);
  return Number.isFinite(n) && n >= 50 ? Math.floor(n) : DEFAULT_SAMPLE_INTERVAL_MS;
}

function startPeakRamMonitor(child, { sampleTree, sampleIntervalMs } = {}) {
  const realChild = validPid(child?.pid) && typeof child.kill === 'function';
  const sample = sampleTree || (realChild ? sampleProcessTree : null);
  if (!sample || !validPid(child?.pid)) return { stop: async () => null };
  const interval = sampleIntervalFor(sampleIntervalMs);
  let stopped = false, timer = null, wake = null;
  let peakWsBytes = 0, peakPrivateBytes = 0, samples = 0, maxProcs = 0;
  const seen = new Map();
  const loop = (async () => {
    while (!stopped) {
      try {
        const reading = await sample(child.pid, seen);
        if (reading && Number.isFinite(reading.wsBytes) && Number.isFinite(reading.privateBytes)) {
          samples++;
          if (reading.wsBytes > peakWsBytes) peakWsBytes = reading.wsBytes;
          if (reading.privateBytes > peakPrivateBytes) peakPrivateBytes = reading.privateBytes;
          if (reading.procs > maxProcs) maxProcs = reading.procs;
        }
      } catch {
        // Sampling is best-effort observability and must never interrupt or fail a job.
      }
      if (stopped) break;
      await new Promise(resolve => {
        wake = resolve;
        timer = setTimeout(() => { timer = null; wake = null; resolve(); }, interval);
      });
    }
  })();
  return {
    async stop() {
      stopped = true;
      if (timer) { clearTimeout(timer); timer = null; }
      if (wake) { const fn = wake; wake = null; fn(); }
      await loop;
      return {
        samples,
        peakWsBytes,
        peakPrivateBytes,
        peakWsMb: bytesToMb(peakWsBytes),
        peakPrivateMb: bytesToMb(peakPrivateBytes),
        maxProcs
      };
    }
  };
}

function insideDir(parent, target) {
  const rel = path.relative(parent, target);
  return !!rel && !path.isAbsolute(rel) && rel !== '..' && !rel.startsWith('..' + path.sep);
}

function realInsideDir(realRoot, candidate) {
  if (!realRoot || !candidate) return null;
  try {
    const actual = fs.realpathSync(candidate);
    if (!insideDir(realRoot, actual)) return null;
    if (!fs.statSync(actual).isDirectory()) return null;
    const top = path.relative(realRoot, actual).split(path.sep)[0].toLowerCase();
    if (RESERVED_JOB_DIRS.has(top)) return null;
    return actual;
  } catch { return null; }
}

function newestFreshOutDir(realRoot, home, startedAtMs) {
  let entries;
  try { entries = fs.readdirSync(home, { withFileTypes: true }); }
  catch { return null; }
  const cutoff = Number.isFinite(startedAtMs) ? startedAtMs - 5000 : -Infinity;
  const candidates = [];
  for (const entry of entries) {
    if (!entry.isDirectory() || !/^out(?:_|$)/i.test(entry.name)) continue;
    const actual = realInsideDir(realRoot, path.join(home, entry.name));
    if (!actual) continue;
    let st;
    try { st = fs.statSync(actual); } catch { continue; }
    const time = Math.max(st.mtimeMs || 0, st.birthtimeMs || 0);
    if (time < cutoff) continue;
    const stamp = /^out_(\d{8}_\d{6})/i.exec(entry.name)?.[1] || '';
    candidates.push({ actual, stamp, time });
  }
  candidates.sort((a, b) => (a.stamp && b.stamp ? b.stamp.localeCompare(a.stamp) : 0) || b.time - a.time);
  return candidates[0]?.actual || null;
}

function findJobOutDir(root, source, startedAtMs) {
  let realRoot;
  try { realRoot = fs.realpathSync(root); } catch { return null; }
  const text = String(source || '');
  const cutoff = Number.isFinite(startedAtMs) ? startedAtMs - 5000 : -Infinity;
  const bases = [path.join(realRoot, 'build'), realRoot];
  const resolveCandidate = raw => {
    if (!raw || raw.includes('%') || raw.includes('!')) return null;
    const cleaned = raw.trim().replace(/\\/g, path.sep);
    for (const base of bases) {
      const hit = realInsideDir(realRoot, path.resolve(base, cleaned));
      if (hit) return hit;
    }
    return null;
  };
  for (const m of text.matchAll(/^[ \t]*set[ \t]+(?:"(?:OJ_OUT|JW_OUT|OUT)=([^"\r\n%!]+)"|(?:OJ_OUT|JW_OUT|OUT)=([^\r\n"%!&|<>]+))[ \t]*$/gim)) {
    const hit = resolveCandidate(m[1] || m[2]);
    if (hit) return hit;
  }
  const homes = [];
  let freshCallArgDir = null;
  for (const m of text.matchAll(/^[ \t]*@?call[ \t]+(?:"([^"%]+\.bat)"|([^ \t"%&|<>]+\.bat))([^\r\n]*)$/gim)) {
    const target = (m[1] || m[2]).replace(/\\/g, path.sep);
    for (const base of bases) {
      const dir = realInsideDir(realRoot, path.dirname(path.resolve(base, target)));
      if (dir && !homes.includes(dir)) homes.push(dir);
    }
    const rest = m[3] || '';
    for (const arg of rest.matchAll(/"([^"\r\n%!]+)"/g)) {
      const dir = resolveCandidate(arg[1]);
      if (!dir) continue;
      try {
        const st = fs.statSync(dir);
        if (Math.max(st.mtimeMs || 0, st.birthtimeMs || 0) >= cutoff) { freshCallArgDir = dir; break; }
      } catch { /* ignore */ }
    }
  }
  for (const m of text.matchAll(/^[ \t]*set[ \t]+(?:"(?:JOB|JOB_DIR)=([A-Za-z0-9_.-]+)"|(?:JOB|JOB_DIR)=([A-Za-z0-9_.-]+))[ \t]*$/gim)) {
    const folder = m[1] || m[2];
    const dir = realInsideDir(realRoot, path.join(realRoot, folder));
    if (dir && !homes.includes(dir)) homes.push(dir);
  }
  for (const home of homes) {
    const freshOut = newestFreshOutDir(realRoot, home, startedAtMs);
    if (freshOut) return freshOut;
  }
  if (freshCallArgDir) return freshCallArgDir;
  return homes[0] || null;
}

function formatPeakRamEvent(name, peak, durationSec) {
  return `GPU peak_ram job=${name} peak_ws_mb=${peak.peakWsMb} peak_private_mb=${peak.peakPrivateMb} duration=${durationSec}s samples=${peak.samples}`;
}

function formatPeakRamText({ job, peak, durationSec, askRamGb, mode, exitCode, recordedAt }) {
  return [
    `job=${job}`,
    `peak_ws_mb=${peak.peakWsMb}`,
    `peak_private_mb=${peak.peakPrivateMb}`,
    `duration_s=${durationSec}`,
    `samples=${peak.samples}`,
    `ask_ram_gb=${askRamGb}`,
    `mode=${mode}`,
    `exit_code=${exitCode}`,
    `recorded_at=${recordedAt}`,
    ''
  ].join('\r\n');
}

function writePeakRamFile(outDir, content) {
  const target = path.join(outDir, 'peak_ram.txt');
  const temp = target + '.tmp-' + randomUUID();
  try {
    fs.writeFileSync(temp, content, { flag: 'wx' });
    fs.renameSync(temp, target);
  } catch (e) {
    try { fs.unlinkSync(temp); } catch { /* ignore */ }
    throw e;
  }
}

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

function requeued(record) {
  return record?.status === 'queued' && record?.reason === 'requeued on current tools';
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

async function runNext(root, name, { slots = new Slots(root), launch, operate = queueOp, started = () => {},
  sampleTree, sampleIntervalMs, tx = transaction, warn = line => console.warn(line) } = {}) {
  if (!batchName.test(name)) throw new Error('unsafe GPU queue batch name');
  const q = path.join(root, 'queue');
  const pending = path.join(q, name);
  const running = path.join(q, 'running', name);
  const admissionLog = path.join(q, 'logs', 'gpu_admission.log');
  const log = path.join(q, 'logs', name + '.log');
  const source = fs.lstatSync(pending);
  const report = line => append(admissionLog, `GPU hold ${name}: ${line}`);
  if (!source.isFile() || source.isSymbolicLink()) { report('queue entry is not a plain file'); return 4; }
  const batchSource = fs.readFileSync(pending, 'utf8');
  let spec;
  try { spec = queueSpec(batchSource, name); }
  catch (e) { report(e.message); return 4; }
  if (!spec) { report('missing rem PC_GPU_QUEUE mode mark'); return 4; }
  if (fs.existsSync(running)) return 3;
  if (spec.timingAfter && !fs.lstatSync(path.join(q, 'done', spec.timingAfter), { throwIfNoEntry: false })?.isFile()) {
    report(`timing setup waits for ${spec.timingAfter} to finish`);
    return 3;
  }
  const current = toolStamp(root, 'tools_live/current.txt');
  const toolsVersion = process.env.PC_PREPARED_TOOLS_VERSION || current;
  if (current !== 'unknown' && current.toLowerCase() !== toolsVersion.toLowerCase()) {
    report('tools_live changed before dispatch'); return 3;
  }
  const holder = { ...spec, token: randomUUID(), toolsVersion, resume: requeued(queueRecord(q, name)) };
  let ramAskWarning = null;
  if (spec.mode === 'staged') {
    try { ramAskWarning = checkStagedRamAsk(root, name, spec.needs.ram, { mode: spec.mode }); }
    catch { ramAskWarning = null; }
    if (ramAskWarning) {
      append(admissionLog, ramAskWarning.warning);
      warn(ramAskWarning.warning);
    }
  }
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
    if (ramAskWarning) append(log, ramAskWarning.warning);
    append(log, `${holder.mode} job started without a GPU booking; the watchdog admits each GPU step`);
    let code = 1;
    let peak = null;
    const startedAtMs = Date.now();
    try {
      const child = launch(running, holder, fd, root);
      const monitor = startPeakRamMonitor(child, { sampleTree, sampleIntervalMs });
      try {
        const completion = new Promise(resolve => {
          child.once('error', e => append(log, 'launch failed: ' + e.message));
          child.once('close', exitCode => resolve(exitCode ?? 1));
        });
        started(0);
        code = await completion;
      } finally {
        peak = await monitor.stop();
      }
    } catch (e) { append(log, 'launch failed: ' + e.message); }
    const durationSec = Math.max(0, Math.round((Date.now() - startedAtMs) / 100) / 10);
    const receipt = slots.requeueReceipt(holder.token);
    const willRequeue = receipt?.jobKey === name.toLowerCase();
    if (peak) {
      const recordedAt = new Date().toISOString();
      const eventLine = formatPeakRamEvent(name, peak, durationSec);
      append(admissionLog, eventLine);
      append(log, eventLine);
      try {
        const outDir = findJobOutDir(root, batchSource, startedAtMs);
        if (outDir) {
          writePeakRamFile(outDir, formatPeakRamText({
            job: name, peak, durationSec, askRamGb: spec.needs.ram, mode: holder.mode, exitCode: code, recordedAt
          }));
        }
      } catch (e) {
        append(log, `peak_ram.txt write skipped: ${e.message}`);
      }
      if (!willRequeue && code === 0 && peak.samples > 0 && peak.peakWsMb > 0) {
        try {
          await recordPeakHistory(root, name, {
            at: recordedAt,
            peak_ws_mb: peak.peakWsMb,
            peak_private_mb: peak.peakPrivateMb,
            duration_s: durationSec,
            ask_ram_gb: spec.needs.ram
          }, { tx });
        } catch (e) {
          append(log, `peak RAM history write skipped: ${e.message}`);
        }
      }
    }
    fs.closeSync(fd);
    fd = undefined;
    if (willRequeue) {
      await operate('queue-requeue', q, name);
      append(path.join(q, 'logs', 'watcher.log'), `${name}: requeued on current tools (${receipt.from} -> ${receipt.to})`);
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
      const front = requeued(queueRecord(q, name));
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
module.exports = { queueSpec, runNext, launchBatch, scan, parseProcessTable, measureProcessTree, sampleProcessTree,
  findJobOutDir, formatPeakRamEvent, formatPeakRamText };
