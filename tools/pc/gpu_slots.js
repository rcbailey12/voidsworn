'use strict';
// R293: shared admission by available memory and disk, or one solo measurement.
// A claim follows the watchdog and its GPU child until both are gone.
const fs = require('fs');
const os = require('os');
const path = require('path');
const net = require('net');
const crypto = require('crypto');
const { execFile, execFileSync } = require('child_process');
const { isDeepStrictEqual, promisify } = require('util');
const factsPath = path.join(__dirname, 'facts.json');
const facts = readFacts();
const queryProcess = promisify(execFile);
const policy = facts.gpu;
const ramFloorGiB = positiveInteger(facts.ramFloorGb, 'facts.json RAM floor');
const GiB = 2 ** 30;
const MiB = 2 ** 20;
const START_RESERVE_MS = 15000;
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
// These codes apply to acquire only. A refusal or invalid config is not retryable.
class AdmissionTimeout extends Error {}
class LockTimeout extends Error {}
const slotName = index => 'gpu_slot_' + index;
const realClock = { now: () => performance.now(), sleep };
const POLL_MS = 1000;
const RELEASE_WAIT_MS = 30000;
const VERDICT_GRACE_MS = 30000;
const JOB_WAIT_SECONDS = positiveInteger(policy.jobWaitSeconds, 'facts.json GPU resource wait');
const TIMING_WAIT_MS = 1000 * positiveInteger(policy.timingWindowMaxWaitSeconds, 'facts.json timing window wait');
const waitName = token => 'gpu_wait_' + token;
const REQUEUE_EXIT = 129;
const OLD_TOOLS_WAIT_MS = 20 * 60 * 1000;
const queueTokenValid = token => /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(token || '');
const requeueName = token => `gpu_requeue_${token}.json`;
const progressName = ({ jobKey, queueToken }) => queueTokenValid(queueToken) && typeof jobKey === 'string' && /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i.test(jobKey)
  ? path.join('queue', 'logs', `${jobKey.toLowerCase()}.gpu-started.json`) : null;
const PEAK_HISTORY_FILE = path.join('queue', 'logs', 'gpu_peak_ram_history.json');
const PEAK_HISTORY_LIMIT = 5;
const MIN_PEAK_SAMPLES = 2;
class RequeueOnCurrentTools extends Error {}
function currentTools(root) {
  try { return fs.readFileSync(path.join(root, 'tools_live', 'current.txt'), 'utf8').trim(); }
  catch (e) { if (e.code === 'ENOENT') return ''; throw e; }
}
function readFacts() {
  try {
    return JSON.parse(fs.readFileSync(factsPath, 'utf8').replace(/^\uFEFF/, ''));
  } catch (err) {
    const message = `cannot read PC facts at "${factsPath}": ${err.code || err.message}`;
    if (require.main !== module) throw new Error(message, { cause: err });
    console.error(message);
    process.exit(1);
  }
}
function positiveInteger(value, label) {
  const number = Number(value);
  if (!/^[0-9]+$/.test(String(value)) || !Number.isSafeInteger(number) || number < 1) {
    throw new Error(label + ' must be a positive integer');
  }
  return number;
}
const validPid = pid => Number.isSafeInteger(pid) && pid > 0 && pid <= 0x7fffffff;
const validIdentity = item => validPid(item?.pid) && typeof item.startTime === 'string' && item.startTime &&
  typeof item.exe === 'string' && item.exe;
const legacyIdentity = item => item.startTime === undefined && item.exe === undefined;

async function processIdentities(pids, legacyPids) {
  const ids = [...new Set(pids.filter(validPid))];
  const found = new Map();
  // Old ship checkouts only record a PID. A protected process is also alive.
  for (const pid of new Set(legacyPids)) {
    try { process.kill(pid, 0); found.set(pid, { pid }); }
    catch (e) {
      if (e.code === 'EPERM') found.set(pid, { pid });
      else if (e.code !== 'ESRCH') throw e;
    }
  }
  if (!ids.length) return found;
  if (process.platform === 'win32') {
    // One query for the snapshot. Use the same name and UTC file time as the watchdog.
    const command = `$ErrorActionPreference = 'Stop'
      foreach ($id in @(${ids.join(',')})) {
        try { $p = [Diagnostics.Process]::GetProcessById($id) }
        catch [ArgumentException] { continue }
        try {
          if (-not $p.HasExited) {
            $start = $p.StartTime.ToFileTimeUtc()
            $name = $p.ProcessName.ToLowerInvariant()
            if (-not $p.HasExited) { "$id|$start|$name" }
          }
        } catch { if (-not $p.HasExited) { throw } }
        finally { $p.Dispose() }
      }
      exit 0`;
    const { stdout, stderr } = await queryProcess('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
      '[Console]::OutputEncoding = [Text.Encoding]::UTF8; ' + command], { encoding: 'utf8', windowsHide: true, timeout: 4000 });
    if (stderr.trim()) throw new Error(stderr.trim());
    for (const line of stdout.trim().split(/\r?\n/).filter(Boolean)) {
      const match = /^(\d+)\|(\d+)\|([^|]+)$/.exec(line);
      if (!match || !ids.includes(Number(match[1]))) throw new Error('Invalid GPU process lookup output');
      const [, id, startTime, exe] = match;
      const pid = Number(id);
      found.set(pid, { pid, startTime, exe });
    }
    return found;
  }
  const boot = fs.readFileSync('/proc/sys/kernel/random/boot_id', 'utf8').trim();
  for (const pid of ids) {
    try {
      const stat = fs.readFileSync(`/proc/${pid}/stat`, 'utf8');
      const fields = stat.slice(stat.lastIndexOf(')') + 2).split(' ');
      if (fields[0] === 'Z' || fields[0] === 'X') continue;
      const exe = path.basename(fs.readlinkSync(`/proc/${pid}/exe`));
      found.set(pid, { pid, startTime: `${boot}:${fields[19]}`, exe });
    } catch (e) {
      if (!['ENOENT', 'ESRCH'].includes(e.code)) throw e;
    }
  }
  return found;
}
function matches(item, identities) {
  const current = identities.get(item.pid);
  return !!current && (legacyIdentity(item) || (current.startTime === item.startTime && current.exe === item.exe));
}
function processes(item) {
  return item.state === 'orphaned_child' ? item.survivors : [item, item.child].filter(Boolean);
}
function parseClaim(raw) {
  if (!raw) return null;
  let item;
  try { item = JSON.parse(raw); }
  catch (e) { if (e instanceof SyntaxError) return undefined; throw e; }
  if (typeof item?.token !== 'string' || !item.token || !validPid(item.pid) ||
      (!legacyIdentity(item) && !validIdentity(item)) || (item.child && !validIdentity(item.child)) ||
      (item.needs?.diskBytes !== undefined && (!Number.isSafeInteger(item.needs.diskBytes) || item.needs.diskBytes < 0)) ||
      (item.state === 'orphaned_child' && (!item.survivors?.length || !Array.isArray(item.survivors) ||
        !item.survivors.every(validIdentity)))) return undefined;
  return item;
}
function sameClaims(before, after) {
  return before.size === after.size && [...before].every(([name, entry]) => entry.raw === after.get(name)?.raw);
}

// Admission writers share a short, crash-released lock. The janitor uses its own
// file guard for trims. PC status and the RAM sampler both read this one file.
const admissionLogBytes = 8 * MiB;
async function appendAdmission(file, record) {
  try {
    await transaction(() => {
      const prior = fs.lstatSync(file, { throwIfNoEntry: false });
      if (prior && !prior.isFile()) throw new Error('expected a plain GPU admission log');
      if (prior && prior.size + Buffer.byteLength(record) > admissionLogBytes) {
        try { return trimAdmission(file, prior.size, record); }
        catch (e) {
          // A Windows reader can temporarily deny replacement. Retry on the next append.
          if (!['EBUSY', 'EPERM', 'EACCES'].includes(e.code)) throw e;
        }
      }
      fs.appendFileSync(file, record);
    });
  } catch (e) {
    if (!(e instanceof LockTimeout)) throw e;
    console.warn('GPU admission log busy, skipped record: ' + record.trim());
  }
}

function trimAdmission(file, size, record) {
  // Read one extra byte so a line beginning exactly at the boundary survives.
  const tail = Buffer.alloc(Math.min(size, admissionLogBytes / 2 + 1));
  const fd = fs.openSync(file, 'r');
  try {
    for (let at = 0; at < tail.length;) {
      const n = fs.readSync(fd, tail, at, tail.length - at, size - tail.length + at);
      if (!n) throw new Error('short read trimming GPU admission log');
      at += n;
    }
  } finally { fs.closeSync(fd); }
  const start = size === tail.length ? 0 : tail.indexOf(10) + 1 || tail.length;
  const complete = tail.subarray(start, tail.lastIndexOf(10) + 1);
  const tmp = file + '.' + crypto.randomUUID() + '.tmp';
  try {
    fs.writeFileSync(tmp, Buffer.concat([complete, Buffer.from(record)]), { flag: 'wx' });
    fs.renameSync(tmp, file);
  } finally { fs.rmSync(tmp, { force: true }); }
}

function diskFloor(root) {
  let floor = positiveInteger(facts.disk.floorGb, 'facts.json disk floor');
  try {
    const settings = fs.readFileSync(path.join(root, 'work217', 'runner_settings.txt'), 'utf8');
    for (const line of settings.split(/\r?\n/)) {
      const match = /^\s*min_free_gb\s*=\s*(\d+)\s*$/.exec(line);
      if (match) floor = Number(match[1]);
    }
  } catch (e) { if (e.code !== 'ENOENT') throw e; }
  return floor;
}

function freeDiskGiB(root) {
  try {
    const disk = fs.statfsSync(process.platform === 'win32' ? 'C:\\' : root);
    return disk.bavail * disk.bsize / GiB;
  } catch { return null; }
}

async function measureResources(root, { gpu = true } = {}) {
  // Sample the RTX 5080 explicitly, not an iGPU or a second NVIDIA card.
  const result = { ram: os.freemem() / GiB, diskFloor: diskFloor(root), disk: freeDiskGiB(root), vram: null,
    readDisk: () => freeDiskGiB(root) };
  if (!gpu) return { ...result, readVolumes: () => setupVolumes(root) };
  try {
    const { stdout } = await queryProcess('nvidia-smi', ['--query-gpu=name,memory.free', '--format=csv,noheader,nounits'],
      { windowsHide: true, timeout: 4000 });
    const rows = stdout.trim().split(/\r?\n/).map(line => /^\s*NVIDIA GeForce RTX 5080\s*,\s*(\d+)\s*$/i.exec(line)).filter(Boolean);
    if (rows.length === 1) result.vram = Number(rows[0][1]) * MiB / GiB;
  } catch { /* unavailable readings hold admission */ }
  return result;
}

// Setup and GPU steps share disk headroom. Keep the default floor plus one warm slot free while setup is reserved.
// Use the full cold budget even on a donor hit. The head documents 22 GiB checkouts,
// the EXE job 7 GiB packages and the Dec 11 audit a 6.55 GiB fleet snapshot.
const setupLedger = path.join('queue', 'logs', 'setup_disk.json');
const warmGiB = positiveInteger(policy.warmSlotGiB, 'warm slot disk allowance');
const setupFloorGiB = positiveInteger(facts.disk.floorGb, 'facts.json disk floor') + warmGiB;
const exportGiB = positiveInteger(facts.disk.exportScratchGb, 'export and temporary copy allowance');
const sideGiB = positiveInteger(facts.disk.fleetCheckoutGb, 'checkout with fleet allowance') + warmGiB + exportGiB;
const pairGiB = positiveInteger(facts.disk.pairOverheadGb, 'paired export overhead') + 2 * sideGiB;
const diskJob = /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i;

function verifiedWarmSlot({ root, token, resume }) {
  // Enter-Slot uses the first free slot in facts order. A resume can reorder
  // candidates and a competing reservation can change which one we get.
  const pool = path.join(root, 'slots');
  try {
    if (resume || fs.realpathSync(pool) !== path.resolve(pool) ||
        fs.readdirSync(pool).some(n => n.startsWith('.gpu-reserve-') && n !== '.gpu-reserve-' + token)) return false;
    for (const name of policy.warmSlots) {
      const dir = path.join(pool, name);
      if (fs.realpathSync(dir) !== dir) return false;
      const entries = fs.readdirSync(dir);
      if (entries.some(n => /^hold\.txt(?:\..*\.clearing)?$/i.test(n))) continue;
      const read = leaf => {
        const file = path.join(dir, leaf);
        const info = fs.lstatSync(file);
        if (!info.isFile() || info.size > MiB) throw new Error('invalid slot record');
        return fs.readFileSync(file);
      };
      // Lease files persist after release. An active Windows holder denies opens.
      for (const lock of ['.slot-lease', '.slot-reset']) {
        if (entries.includes(lock)) fs.closeSync(fs.openSync(path.join(dir, lock), 'r+'));
      }
      if (entries.includes('owner.txt') && !/^released /m.test(read('owner.txt').toString())) return false;
      const repo = path.join(dir, 'repo');
      if (fs.realpathSync(repo) !== repo || !fs.lstatSync(path.join(repo, '.git')).isDirectory() ||
          !fs.lstatSync(path.join(repo, 'godot')).isDirectory() ||
          !fs.lstatSync(path.join(repo, 'godot', 'project.godot')).isFile()) return false;
      // Reset-SlotInner records the pin and the hash of last_use.txt after checking a clean reset.
      const ledger = JSON.parse(read('write_ledger.json'));
      const last = read('last_use.txt');
      if (!/^[0-9a-f]{32}$/.test(ledger.token) || !/^[0-9a-f]{40}$/.test(ledger.head) ||
          ledger.pending || ledger.clean !== crypto.createHash('sha256').update(last).digest('hex') ||
          !last.toString().split(/\r?\n/).includes('pin ' + ledger.head)) return false;
      const status = execFileSync('git', ['--no-optional-locks', '-c', 'core.fsmonitor=false', '-C', repo,
        'status', '--porcelain=v2', '--branch', '--untracked-files=normal', '--ignore-submodules=none'],
      { windowsHide: true, encoding: 'utf8', timeout: 10000, stdio: ['ignore', 'pipe', 'pipe'] });
      const lines = status.trimEnd().split(/\r?\n/);
      return lines.includes('# branch.oid ' + ledger.head) && lines.every(line => line.startsWith('# '));
    }
  } catch { /* Missing, busy, unreadable or unverifiable means cold. */ }
  return false;
}

function setupPlan(name, source = '', env = process.env, queue = null) {
  const pair = /3055[_-]?exe|exe[_-]?3055|g2_export/i.test([name, source, queue?.body].join('\n'));
  // Read the literal job as well as its wrapper. An inherited value cannot shrink an unmarked queued job.
  const batch = queue && queue.body !== source ? source + '\n' + queue.body : source;
  const commands = batch.split(/\r?\n/).filter(line => !/^\s*(?:@?rem\b|::)/i.test(line));
  const declarations = commands.filter(line => /\bset\s+"?PC_SETUP_GIB\s*=/i.test(line));
  if (declarations.length || (!source && !queue && env.PC_SETUP_GIB)) {
    const value = declarations.length ? /^\s*@?set\s+("?)PC_SETUP_GIB=([\d.]+)\1\s*$/i.exec(declarations[0])?.[2]
      : env.PC_SETUP_GIB;
    const asksForSlot = /\b(?:OJ_SLOTS=(?!0\b)|OJ_(?:LEAN_SLOT|SLOT_KIND|SLOT_AVOID)=|LB_FRESH=1|(?:colab_review_|look_)bench\.bat)/i;
    const asksForCheckout = /(?:^|\s)"?(?:checkout|slot|before_checkout)"?(?=[\s&|)]|$)/i;
    // A conflicting or ambiguous declaration is a hold, even when a cold checkout would fit.
    if (pair || declarations.length > 1 || !/^\d+(?:\.\d+)?$/.test(value) || !(Number(value) > 0) ||
        env.OJ_SLOTS === '1' || env.LB_FRESH === '1' || env.OJ_SLOT_KIND || env.OJ_LEAN_SLOT ||
        commands.some(line => asksForSlot.test(line) || asksForCheckout.test(line))) return null;
    return { setupBytes: Math.ceil(Number(value) * GiB) };
  }
  if (pair) return 'exe-pair';
  if (queue && queue.body !== source) {
    const { body } = queue;
    if (!/^\s*@?set\s+"?OJ_LEAN_SLOT=1"?\s*$/im.test(body) ||
        !/^\s*@?set\s+"?OJ_SLOTS=1"?\s*$/im.test(body) ||
        /\bOJ_LEAN_SLOT=0\b/i.test(body)) return 'cold';
    source += '\n' + body;
  }
  // Only an explicit warm checkout qualifies. A solo wrapper can hide a second batch.
  const settings = [...source.matchAll(/^\s*@?set\s+"?OJ_SLOTS=([^"\r\n]*)"?\s*$/gim)];
  const warm = settings.length ? settings.every(m => m[1] === '1') : env.OJ_SLOTS === '1';
  if (!warm || env.LB_FRESH === '1' || /\b(?:LB_FRESH=1|OJ_SLOTS=0|PC_GPU_QUEUE=solo)\b/i.test(source)) return 'cold';
  if (queue && (env.OJ_SLOT_AVOID || env.OJ_SLOT_KIND === 'cpu' ||
      /\b(?:OJ_SLOT_KIND=cpu|OJ_SLOT_AVOID=)/i.test(source) || !verifiedWarmSlot(queue))) return 'cold';
  return 'warm';
}

function directDiskToken(attempt) {
  return crypto.createHash('sha256').update(attempt).digest('hex').slice(0, 32)
    .replace(/^(........)(....)(....)(....)/, '$1-$2-$3-$4-');
}

function validSetupPlan(plan) {
  return ['warm', 'cold', 'exe-pair'].includes(plan) ||
    (Number.isSafeInteger(plan?.setupBytes) && plan.setupBytes > 0);
}

function stageDemand(plan, phase, size = '', control = false, renderBytes) {
  if (!/^[a-z][a-z0-9_-]{0,63}$/i.test(phase)) throw new Error('invalid phase');
  const pin = /^[0-9a-f]{40}$/i.test(size) ? size : '';
  const explicit = size && !pin ? Number(size) : 0;
  if (size && !pin && (!/^\d+(?:\.\d+)?$/.test(size) || !(explicit > 0))) throw new Error('invalid disk estimate');
  const next = plan === 'exe-pair' && !control ? sideGiB : 0;
  let estimate;
  switch (phase) {
    case 'setup':
      estimate = plan === 'exe-pair' ? pairGiB : plan === 'cold' ? sideGiB : plan === 'warm' ? warmGiB : plan.setupBytes / GiB;
      break;
    case 'before_snapshot': estimate = pairGiB; break;
    case 'before_control': estimate = sideGiB; break;
    case 'before_checkout': estimate = sideGiB + next; break;
    case 'before_import': estimate = warmGiB + exportGiB + next; break;
    case 'before_export': estimate = exportGiB + next; break;
    // Issue 3759: progress reports after a write-heavy step. They only ever lower the lease (reserveSetupDisk).
    case 'after_checkout': estimate = warmGiB + exportGiB + next; break;
    case 'after_import': estimate = exportGiB + next; break;
    case 'after_export': estimate = warmGiB + next; break;
    case 'after_bench_import':
      if (plan === 'exe-pair') throw new Error('bench progress cannot lower an export pair');
      if (renderBytes !== undefined && (!Number.isSafeInteger(renderBytes) || renderBytes < 0))
        throw new Error('invalid render growth');
      // A zero-growth receipt still needs a positive ledger entry to retain the setup floor.
      estimate = renderBytes === undefined ? warmGiB : Math.max(1, renderBytes) / GiB;
      break;
    default: estimate = pin ? sideGiB + next : 0;
  }
  const need = Math.ceil(Math.max(estimate, explicit) * GiB);
  if (!Number.isSafeInteger(need) || need <= 0) throw new Error('missing or unsafe disk estimate');
  return { need, pin };
}

// Issue 3759: the setup lease is a whole-job envelope. Once a step's bytes are on disk they are already gone from
// free space, so keeping them in the ledger counted them twice (Dec 13: 42 + 52 + 12 = 106 GiB with 95 free).
// The head or fresh bench reports a finished step explicitly. A GPU claim alone never implies progress.
const progressPhases = new Set(['after_checkout', 'after_import', 'after_export', 'after_bench_import']);

function setupVolumes(root) {
  // Resolve junctions before grouping. Charge the complete envelope on each distinct
  // destination: temporary files and final output may live on different drives.
  const paths = [root, path.join(root, 'build'), os.tmpdir(), process.env.TEMP, process.env.TMP];
  if (process.platform === 'win32') paths.unshift('C:\\');
  const volumes = new Map();
  for (const dir of paths.filter(Boolean)) {
    const real = fs.realpathSync.native(dir);
    const volume = process.platform === 'win32' ? path.parse(real).root.toUpperCase() : 'dev:' + fs.statSync(real).dev;
    if (volumes.has(volume)) continue;
    try {
      const { bavail, bsize } = fs.statfsSync(real);
      volumes.set(volume, bavail * bsize);
    } catch { volumes.set(volume, null); }
  }
  return volumes;
}

function readSetupLeases(raw) {
  if (raw === null) return [];
  const leases = JSON.parse(raw);
  if (!Array.isArray(leases) || !leases.every(l => validIdentity(l) && queueTokenValid(l.token) &&
      (l.job === null || diskJob.test(l.job)) && validSetupPlan(l.plan) &&
      typeof l.phase === 'string' && Array.isArray(l.volumes) && l.volumes.length &&
      l.volumes.every(v => typeof v.volume === 'string' && v.volume &&
        Number.isSafeInteger(v.remainingBytes) && v.remainingBytes > 0))) throw new Error('invalid setup disk ledger');
  return leases;
}

function diskEvidence(result) {
  return (result.ok ? 'DISK_OK ' : 'DISK_HOLD ') + JSON.stringify(result);
}

function runningBatch(files, lease) {
  return lease.job && fs.lstatSync(path.join(files.root, 'queue', 'running', lease.job), { throwIfNoEntry: false })?.isFile();
}

function verifiedRunningAttempt(files, lease) {
  const state = files.read(path.join('queue', 'logs', lease.job + '.status.json'));
  return state?.status === 'running' && Number.isSafeInteger(state.attempt) && state.attempt > 0 &&
    validPid(state.worker?.pid) && typeof state.worker.start === 'string' && state.worker.start ? state : null;
}

function matchesVerifiedRunningAttempt(state, lease) {
  return state && state.attempt === lease.attempt && state.worker.pid === lease.pid && state.worker.start === lease.startTime;
}

function liveSetupLeases(files, leases, ids) {
  // Recovery moves the batch only after checking its inherited log. Keep an uncertain
  // writer's budget even when there is too little evidence to authorize an update.
  return leases.filter(lease => {
    if (matches(lease, ids)) return true;
    if (!runningBatch(files, lease)) return false;
    const state = verifiedRunningAttempt(files, lease);
    return !state || matchesVerifiedRunningAttempt(state, lease);
  });
}

function stepOwner(item) {
  return item.queueToken || item.diskToken || item.token;
}

function stepBytes(item, limits) {
  return item.needs?.diskBytes ?? limits.warmSlotGiB * GiB;
}

// A step spends its attempt's setup allowance. Keep the larger promise per owner,
// even if the watchdog and the queue worker have different process identities.
function diskCommitments(leases, steps, onVolume, limits = policy) {
  const owners = new Map();
  for (const lease of leases) {
    const v = lease.volumes.find(v => onVolume(v.volume));
    if (v) owners.set(lease.token, { job: lease.job, token: lease.token, phase: lease.phase, remainingBytes: v.remainingBytes });
  }
  for (const step of steps) {
    const token = stepOwner(step);
    const remainingBytes = stepBytes(step, limits);
    if (remainingBytes > (owners.get(token)?.remainingBytes ?? 0))
      owners.set(token, { job: step.jobKey || step.issue, token, phase: 'gpu', remainingBytes });
  }
  return owners;
}

function diskTotal(owners, token, need) {
  let total = need;
  for (const owner of owners.values()) {
    total += owner.token === token ? Math.max(0, owner.remainingBytes - need) : owner.remainingBytes;
  }
  return total;
}

function gpuVolume(root, volume) {
  return /^C:\\?$/i.test(volume) || (process.platform !== 'win32' && volume === 'dev:' + fs.statSync(root).dev);
}

async function reserveSetupDisk(root, request, { identify = processIdentities, readVolumes = () => setupVolumes(root),
  floor, tx = transaction } = {}) {
  const { token, job, phase, ownerPid, size, attempt, plan } = request;
  const files = new Slots(root, identify);
  const details = { phase, job, token, volume: null, free: null, need: null, blockers: [], unit: 'bytes' };
  try {
    if (!validSetupPlan(plan)) throw new Error('invalid setup plan or conflicting PC_SETUP_GIB declaration');
    if (!queueTokenValid(token) || (job !== null && !diskJob.test(job)))
      throw new Error('invalid disk reservation');
    // As with GPU claims, do slow process queries outside the lock. Commit only
    // against the same ledger, and read live free space inside the transaction.
    const progress = progressPhases.has(phase);
    for (let retry = 0; retry < 5; retry++) {
      const snapshot = files.admissionSnapshot();
      const ids = await files.admissionIdentities(snapshot, [ownerPid]);
      if (!ids) throw new Error('disk owner lookup failed');
      const result = await tx(() => {
        if (!files.unchanged(snapshot)) return null;
        const live = liveSetupLeases(files, snapshot.leases, ids);
        const steps = files.activeSteps(files.liveClaims(snapshot.claims, ids));
        const prior = snapshot.leases.find(l => l.token === token);
        const owner = ids.get(ownerPid);
        // A progress report never creates a lease: a job that had none keeps having none.
        if (progress && !prior) return { ok: true, job, token, phase, lowered: false, why: 'no setup lease' };
        if (request.queuedStage && (!prior || prior.job?.toLowerCase() !== job.toLowerCase() ||
            !matches(prior, ids) || !runningBatch(files, prior) ||
            !matchesVerifiedRunningAttempt(verifiedRunningAttempt(files, prior), prior)))
          throw new Error('missing queue attempt');
        if (!request.queuedStage && (!validIdentity(owner) || (prior && (prior.job !== job ||
            prior.attempt !== attempt || prior.pid !== ownerPid || !matches(prior, ids))))) throw new Error('unverified disk owner');
        if (live.length !== snapshot.leases.length) files.write(setupLedger, live);
        const effective = [prior?.plan, plan].includes('exe-pair') ? 'exe-pair'
          : [prior?.plan, plan].includes('cold') ? 'cold' : plan;
        const control = !!prior?.control || phase === 'before_control';
        const { need, pin } = stageDemand(effective, phase, size, control, request.renderBytes);
        const minimum = Math.max(setupFloorGiB, floor ?? diskFloor(root)) * GiB;
        Object.assign(details, { need, pin, minimum });
        if (progress) {
          // Lower only, per volume, and only the verified owner's own lease. Lowering frees headroom, so it
          // needs no free-space check and cannot fail the job for lack of disk.
          if (prior.job && !request.queuedStage) throw new Error('unverified queue lease change');
          const lowered = prior.volumes.map(v => ({ ...v, remainingBytes: Math.min(v.remainingBytes, need) }));
          if (lowered.every((v, i) => v.remainingBytes === prior.volumes[i].remainingBytes))
            return { ok: true, job, token, phase, lowered: false, remaining: prior.volumes };
          // As in Invoke-DiskProgress, arm the head's recheck before any subsequent checkout.
          if (phase === 'after_bench_import' && typeof attempt === 'string' && attempt)
            fs.writeFileSync(path.join(attempt, 'disk_lowered.txt'), phase + ' ' + new Date().toISOString() + '\r\n');
          files.write(setupLedger, [...live.filter(l => l !== prior), { ...prior, phase, volumes: lowered }]);
          return { ok: true, job, token, phase, lowered: true, remaining: lowered };
        }
        const others = live.filter(l => l !== prior);
        const volumes = [];
        const readings = [];
        for (const [volume, free] of readVolumes()) {
          const onGpu = gpuVolume(root, volume);
          const owners = diskCommitments(others, onGpu ? steps : [], v => onGpu ? gpuVolume(root, v) : v === volume);
          const blockers = [...owners.values()].filter(b => b.token !== token);
          const required = minimum + diskTotal(owners, token, need);
          const reading = { volume, free, need, minimum, required, blockers, pin };
          if (!Number.isSafeInteger(free) || !Number.isSafeInteger(required) || free <= required)
            return { ...details, ...reading, ok: false };
          readings.push(reading);
          volumes.push({ volume, remainingBytes: need });
        }
        if (!volumes.length) throw new Error('no disk readings');
        const lease = { ...(prior || owner), token, job: prior?.job ?? job, attempt: prior?.attempt ?? attempt,
          phase, plan: effective, control, pin, volumes };
        // The dispatcher's pre-launch recheck may repeat its original ask without
        // changing the lease. Only a verified queued stage can replace that ask.
        if (prior?.job && !request.queuedStage) {
          if (!isDeepStrictEqual(prior, lease)) throw new Error('unverified queue lease change');
        } else files.write(setupLedger, [...others, lease]);
        return { ok: true, job, token, phase, plan: effective, readings };
      });
      if (result) return result;
    }
    throw new Error('setup disk ledger changed repeatedly');
  } catch (e) { return { ...details, ok: false, error: e.message }; }
}

async function releaseSetupDisk(root, token, directPid) {
  const files = new Slots(root);
  await transaction(() => {
    const leases = readSetupLeases(files.readText(setupLedger));
    const kept = leases.filter(l => l.token !== token || (directPid && (l.job || l.pid !== directPid)));
    if (kept.length !== leases.length) files.write(setupLedger, kept);
  });
}

function needsFor(label, weight = 1, ram = '', vram = '') {
  // Issue 3095 (Artoo on PR 3100): with no job-count ceiling the declared needs are the protection, so a declared zero
  // (an empty or mistaken estimate) takes the normal default instead of reserving nothing.
  const declared = (value, label_) => value === '' ? 0 : amount(value, label_);
  const r = declared(ram, 'GPU RAM need'), v = declared(vram, 'GPU VRAM need');
  return {
    ram: r > 0 ? r : (/trellis/i.test(label) ? policy.trellisRamGiB : policy.defaultRamGiB),
    vram: v > 0 ? v : policy.defaultVramGiB * weight
  };
}

function amount(value, label) {
  if (!/^\d+(?:\.\d+)?$/.test(String(value)) || !Number.isFinite(Number(value))) {
    throw new Error(label + ' must be a non-negative number in GiB');
  }
  return Number(value);
}

function measuredDiskBytes(value) {
  if (value === undefined || value === '') return undefined;
  if (!/^(?:0|[1-9][0-9]{0,14})$/.test(value)) throw new Error('invalid measured GPU disk bytes');
  return Number(value);
}

function normalizeBatKey(name) {
  const base = path.win32.basename(String(name || '').trim()).toLowerCase();
  return /^[a-z0-9_-][a-z0-9_ .-]*\.bat$/i.test(base) ? base : '';
}

// Board copies append a run, pin and date. Keep the issue and workload in the stem.
function batStem(name) {
  return normalizeBatKey(name).replace(/\.bat$/, '').replace(/_[0-9a-f]{7,40}(?:_\d{4}[a-z]?)?$/, '')
    .replace(/_r\d+[a-z]?$/, '').replace(/^(q_gpu\d+)r\d+[a-z]?(?=_|$)/, '$1');
}

function measuredRamAsk(peakMb, declared) {
  if (!Number.isFinite(peakMb) || peakMb <= 0) return declared;
  return Math.min(declared, Math.max(2, peakMb * 1.15 / 1024));
}

function normalizePeakEntry(item) {
  if (!item || typeof item !== 'object') return null;
  const peakWsMb = Number(item.peak_ws_mb);
  const peakPrivateMb = Number(item.peak_private_mb);
  const durationSec = Number(item.duration_s);
  if (!Number.isFinite(peakWsMb) || peakWsMb < 0 || !Number.isFinite(peakPrivateMb) || peakPrivateMb < 0 ||
      !Number.isFinite(durationSec) || durationSec < 0) return null;
  const out = {
    at: typeof item.at === 'string' && item.at ? item.at : '',
    peak_ws_mb: Math.round(peakWsMb * 10) / 10,
    peak_private_mb: Math.round(peakPrivateMb * 10) / 10,
    duration_s: Math.round(durationSec * 10) / 10
  };
  if (item.samples !== undefined) {
    const samples = Number(item.samples);
    if (!Number.isSafeInteger(samples) || samples < 0) return null;
    out.samples = samples;
  }
  if (item.ask_ram_gb !== undefined) {
    const ask = Number(item.ask_ram_gb);
    if (Number.isFinite(ask) && ask > 0) out.ask_ram_gb = ask;
  }
  if (item.skipped_ticks !== undefined) {
    const skipped = Number(item.skipped_ticks);
    if (!Number.isSafeInteger(skipped) || skipped < 0) return null;
    out.skipped_ticks = skipped;
  }
  return out;
}

function parsePeakHistory(raw) {
  if (!raw || !String(raw).trim()) return { bats: {} };
  let parsed;
  try { parsed = JSON.parse(String(raw).replace(/^\uFEFF/, '')); }
  catch (e) { if (e instanceof SyntaxError) return { bats: {} }; throw e; }
  const source = parsed && typeof parsed === 'object' && parsed.bats && typeof parsed.bats === 'object' ? parsed.bats : null;
  if (!source) return { bats: {} };
  const bats = {};
  for (const [rawKey, list] of Object.entries(source)) {
    const key = normalizeBatKey(rawKey);
    if (!key || !Array.isArray(list)) continue;
    const valid = list.map(normalizePeakEntry).filter(Boolean).slice(-PEAK_HISTORY_LIMIT);
    if (valid.length) bats[key] = valid;
  }
  return { bats };
}

function readPeakHistory(root) {
  try {
    return parsePeakHistory(fs.readFileSync(path.join(root, PEAK_HISTORY_FILE), 'utf8'));
  } catch (e) {
    if (e.code === 'ENOENT') return { bats: {} };
    throw e;
  }
}

async function recordPeakHistory(root, batName, entry, { tx = transaction, minSamples = MIN_PEAK_SAMPLES } = {}) {
  const key = normalizeBatKey(batName);
  const normalized = normalizePeakEntry(entry);
  if (!key || !normalized || !(normalized.peak_ws_mb > 0)) return null;
  if (normalized.samples !== undefined && normalized.samples < minSamples) return null;
  return tx(() => {
    const history = readPeakHistory(root);
    const list = [...(history.bats[key] || []), normalized].slice(-PEAK_HISTORY_LIMIT);
    history.bats[key] = list;
    const target = path.join(root, PEAK_HISTORY_FILE);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    const temp = target + '.tmp-' + crypto.randomUUID();
    try {
      fs.writeFileSync(temp, JSON.stringify(history, null, 2) + '\n', { flag: 'wx' });
      fs.renameSync(temp, target);
    } catch (e) {
      try { fs.unlinkSync(temp); } catch { /* ignore */ }
      throw e;
    }
    return list;
  });
}

function lastPeakForBat(root, batName, history = null, { fullOnly = false } = {}) {
  const key = normalizeBatKey(batName);
  if (!key) return null;
  const data = history || readPeakHistory(root);
  const list = data?.bats?.[key];
  if (!Array.isArray(list)) return null;
  // A run whose sampler skipped ticks for another worker's timing claim (issue 3471 run 3) may have missed its real peak.
  const usable = fullOnly ? list.filter(entry => !(entry.skipped_ticks > 0)) : list;
  return usable.length ? usable[usable.length - 1] : null;
}

// Issue 3471 run 3 (Artoo on PR 3480): no RAM sampling while any worker holds a timing claim. Reads the same claim files
// admission reads (gpu_slot_N, gpu_solo, gpu_wait_*, gpu_timing_window) with no lock and no process lookup, since a
// lookup would start PowerShell inside the timed run. Any solo-mode record, any unreadable record or an open timing
// window counts, live or not: a skipped tick costs one sample, a sampled tick can cost a bench (fail closed).
// Returns a short reason, or '' when no timing claim is present.
function timingClaimPresent(root) {
  const slots = new Slots(root);
  for (const [name, { item }] of slots.snapshot()) {
    if (item === undefined) return `unreadable claim ${name}`;
    if (item?.mode === 'solo') return `timing claim ${name} (${item.issue || item.jobKey || 'unlabelled'})`;
  }
  const tokens = slots.windowTokens();
  if (tokens === null) return 'unreadable gpu_timing_window';
  if (tokens.length) return 'gpu_timing_window open';
  return '';
}

function checkStagedRamAsk(root, batName, askRamGiB, { mode = 'staged', history = null, minSamples = MIN_PEAK_SAMPLES } = {}) {
  if (mode !== 'staged' || !Number.isFinite(askRamGiB) || askRamGiB <= 0) return null;
  const last = lastPeakForBat(root, batName, history, { fullOnly: true });
  if (!last || !(last.peak_ws_mb > 0)) return null;
  if (last.samples !== undefined && last.samples < minSamples) return null;
  const askRamMb = askRamGiB * 1024;
  if (!(askRamMb > 2 * last.peak_ws_mb)) return null;
  const ratio = askRamMb / last.peak_ws_mb;
  const peakGiB = (last.peak_ws_mb / 1024).toFixed(2);
  const label = path.win32.basename(String(batName || '').trim()) || normalizeBatKey(batName);
  return {
    bat: normalizeBatKey(batName),
    askRamGiB,
    askRamMb: Math.round(askRamMb * 10) / 10,
    peakWsMb: last.peak_ws_mb,
    peakPrivateMb: last.peak_private_mb,
    ratio,
    warning: `GPU RAM ask warning ${label}: staged ask ${askRamGiB} GiB (${Math.round(askRamMb)} MB) is ${ratio.toFixed(1)}x (>2x) last measured peak ${last.peak_ws_mb} MB (${peakGiB} GiB ws, ${last.peak_private_mb} MB private)`
  };
}

function decision(holder, resources, active, pending, reserved, limits = policy) {
  const { ram, vram, disk, diskFloor } = resources;
  const needs = holder.needs;
  const ramNeed = ramFloorGiB + needs.ram + reserved.ram;
  const vramNeed = needs.vram + reserved.vram;
  // The measured path already staged its sources and imports. Charge future render growth, not bytes already
  // reflected in current C: free space. Unmeasured jobs keep the established allowance.
  const diskNeed = diskFloor + diskTotal(reserved.disk, stepOwner(holder), stepBytes(holder, limits)) / GiB;
  const reasons = [];
  if (pending) reasons.push(pending);
  if (!Number.isFinite(ram) || ram < ramNeed) reasons.push('RAM');
  if (!Number.isFinite(vram) || vram < vramNeed) reasons.push('VRAM');
  if (!Number.isFinite(disk) || !Number.isFinite(diskNeed) || disk <= diskNeed) reasons.push('disk');
  // Issue 3095 (R556): no job-count ceiling. Each job's declared RAM and VRAM, the 8 GiB RAM floor, the 16 GB card's live
  // free VRAM and the disk floor decide; queue jobs are also bound by their warm checkouts (gpu_queue.js, runner_common.ps1).
  const show = n => Number.isFinite(n) ? n.toFixed(2) : 'unavailable';
  return { ok: !reasons.length, line: `GPU ${reasons.length ? 'hold' : 'admit'} ${holder.issue} (${holder.mode}): ` +
    `jobs ${active} running; RAM ${show(ram)} GiB free, need >= ${show(ramNeed)}; ` +
    `VRAM ${show(vram)} GiB free, need >= ${show(vramNeed)}; C: ${show(disk)} GiB free, need > ${show(diskNeed)}` +
    (reasons.length ? `; ${reasons.join(', ')}` : '') };
}
function claimLabel(issue, jobDir, exe, args) {
  const explicit = [issue, jobDir].map(value => String(value ?? '').trim()).find(Boolean);
  if (explicit) return explicit;
  const script = /(?:^|\s)(?:"([^"]+)"|(\S+?))(?=\s|$)/g;
  const scriptName = [exe, ...[...args.matchAll(script)].map(match => match[1] || match[2])]
    .find(value => /\.(?:bat|cmd|ps1|gd|tscn|py|js|mjs|cjs|sh)$/i.test(value));
  return scriptName ? path.win32.basename(scriptName) : '';
}

// An OS-owned localhost bind serializes short file transactions across ALL tools
// copies. The OS drops it after a crash. No lock or job files are ever deleted.
// No client connects and no data is sent. An occupied port fails closed (waits).
// clock: { now, sleep } (tests pass a fake one, so no test races the wall clock; issue 1174). When the deadline has passed,
// check() runs once more before the lock's own message: an admission that runs out while the lock is busy reports
// "admission timed out", whichever of the two clocks reads first (the Nov 19 CI flake at gpu_slots_tests.js:159).
async function transaction(fn, check = () => {}, deadline, clock = realClock) {
  if (deadline === undefined) deadline = clock.now() + 5000;
  for (;;) {
    check();
    if (clock.now() >= deadline) { check(); throw new LockTimeout('GPU slot lock timed out'); }
    const server = net.createServer(socket => socket.destroy());
    const bound = await new Promise((resolve, reject) => {
      server.once('error', e => e.code === 'EADDRINUSE' ? resolve(false) : reject(e));
      server.listen({ host: '127.0.0.1', port: 47847, exclusive: true }, () => resolve(true));
    });
    if (!bound) { await clock.sleep(25); continue; }
    try { check(); return fn(); } finally { await new Promise(resolve => server.close(resolve)); }
  }
}

class Slots {
  constructor(root, identify = processIdentities, { measure = measureResources, limits = policy,
    now = Date.now, timingWaitMs = TIMING_WAIT_MS } = {}) {
    this.root = root; this.identify = identify; this.measure = measure; this.limits = limits;
    this.now = now; this.timingWaitMs = timingWaitMs;
    this.ramFloorGiB = ramFloorGiB;
  }
  names() {
    try { return fs.readdirSync(this.root).filter(name => /^gpu_(?:slot_[1-9][0-9]*|wait_[\w-]+)$/.test(name)).concat('gpu_solo'); }
    catch (e) { if (e.code === 'ENOENT') return ['gpu_solo']; throw e; }
  }
  readText(name) {
    try {
      return fs.readFileSync(path.join(this.root, name), 'utf8').trim();
    } catch (e) {
      if (e.code === 'ENOENT') return null;
      throw e;
    }
  }
  read(name) {
    const raw = this.readText(name);
    return raw ? JSON.parse(raw) : null;
  }
  snapshot(token) {
    const entries = new Map();
    for (const name of this.names()) {
      const raw = this.readText(name);
      const item = parseClaim(raw);
      if (token === undefined || item?.token === token) entries.set(name, { raw, item });
    }
    return entries;
  }
  admissionSnapshot() {
    const raw = this.readText(setupLedger);
    return { raw, leases: readSetupLeases(raw), claims: this.snapshot() };
  }
  admissionIdentities(snapshot, extra = []) {
    return this.claimIdentities(snapshot.claims, [...extra, ...snapshot.leases.map(l => l.pid)]);
  }
  unchanged(snapshot) {
    return snapshot.raw === this.readText(setupLedger) && sameClaims(snapshot.claims, this.snapshot());
  }
  diskResources(snapshot, identities, resources) {
    const leases = liveSetupLeases(this, snapshot.leases, identities);
    return { ...resources, leases, disk: resources.readDisk ? resources.readDisk() : resources.disk,
      diskFloor: leases.length ? Math.max(setupFloorGiB, resources.diskFloor) : resources.diskFloor };
  }
  async lookup(pids, legacyPids = []) {
    if (!pids.length && !legacyPids.length) return new Map();
    try { return await this.identify(pids, legacyPids); }
    catch { return null; } // An error or timeout provides no evidence that a process is gone.
  }
  async soloBusy() {
    const raw = this.readText('gpu_solo');
    if (!raw) return false; // Release leaves an empty file, and shared slots alone do not block.
    const solo = parseClaim(raw);
    if (!solo) return true; // An unreadable claim is not permission to start.
    // A live child in any copy keeps the token live, even after its watchdog exits.
    const copies = this.snapshot(solo.token);
    const owners = [...processes(solo), ...[...copies.values()].flatMap(({ item }) => processes(item))];
    const pids = [], legacyPids = [];
    for (const owner of owners) (legacyIdentity(owner) ? legacyPids : pids).push(owner.pid);
    const identities = await this.lookup(pids, legacyPids);
    if (!identities || raw !== this.readText('gpu_solo') || !sameClaims(copies, this.snapshot(solo.token))) return true;
    return owners.some(owner => matches(owner, identities));
  }
  async windowOpen({ measuringOnly = false } = {}) {
    for (let attempt = 0; attempt < 3; attempt++) {
      const snapshot = this.admissionSnapshot();
      const identities = await this.admissionIdentities(snapshot);
      if (!identities || !this.unchanged(snapshot)) continue;
      const live = this.liveClaims(snapshot.claims, identities);
      const measuring = [...live].some(([name, item]) => /^gpu_slot_\d+$/.test(name) && item.mode === 'solo');
      if (measuringOnly || measuring) return measuring;
      const tokens = this.windowTokens();
      const resources = await this.measure(this.root);
      if (!this.unchanged(snapshot)) continue;
      const fits = this.drainFit(this.activeSteps(live), this.diskResources(snapshot, identities, resources));
      return this.timingWaiters(live).some(item => fits(item) && (!tokens || tokens.includes(item.token) ||
        (this.cleared() && this.now() - item.heldAt >= this.timingWaitMs)));
    }
    throw new Error('could not verify GPU timing state');
  }
  drainFit(steps, resources) {
    const drained = { ...resources };
    for (const item of steps) {
      const needs = item.needs ?? needsFor(item.issue || '', item.weight || 1);
      drained.ram += needs.ram; drained.vram += needs.vram;
    }
    const disk = diskCommitments(resources.leases, [], v => gpuVolume(this.root, v), this.limits);
    return item => decision(item, drained, 0, '', { ram: 0, vram: 0, disk }, this.limits).ok;
  }
  windowTokens() {
    const raw = this.readText('gpu_timing_window');
    if (!raw) return [];
    try {
      const tokens = JSON.parse(raw)?.tokens;
      return Array.isArray(tokens) && tokens.every(token => typeof token === 'string') ? tokens : null;
    } catch (e) { if (e instanceof SyntaxError) return null; throw e; }
  }
  claimIdentities(snapshot, extra = []) {
    const pids = [...extra], legacyPids = [];
    for (const { item } of snapshot.values()) {
      if (!item) continue;
      for (const owner of processes(item)) (legacyIdentity(owner) ? legacyPids : pids).push(owner.pid);
    }
    return this.lookup(pids, legacyPids);
  }
  liveClaims(snapshot, identities, clean = false) {
    const liveTokens = new Set();
    for (const { item } of snapshot.values()) {
      if (item && processes(item).some(p => matches(p, identities))) liveTokens.add(item.token);
    }
    const held = new Map();
    for (const [name, { item }] of snapshot) {
      if (item && liveTokens.has(item.token)) held.set(name, item);
      else if (clean && item === undefined) this.archive(name);
      else if (clean && item) this.clear(name);
    }
    return held;
  }
  timingWaiters(held) {
    return [...held].filter(([name, item]) => name.startsWith('gpu_wait_') && item.mode === 'solo')
      .map(([, item]) => item).sort((a, b) => a.heldAt - b.heldAt || a.order - b.order || a.token.localeCompare(b.token));
  }
  async soloQueueSteps(jobs) {
    const matchesTimingStep = item => item?.mode === 'solo' && (!jobs || jobs.has(item.jobKey));
    const snapshot = this.snapshot();
    if (![...snapshot.values()].some(({ item }) => matchesTimingStep(item))) return { active: [], waiting: [] };
    const identities = await this.claimIdentities(snapshot);
    // Uncertain state defers new timing-only work. Running jobs still use the normal timing order.
    if (!identities || !sameClaims(snapshot, this.snapshot())) return null;
    const live = this.liveClaims(snapshot, identities);
    return { active: this.activeSteps(live).filter(matchesTimingStep), waiting: this.timingWaiters(live).filter(matchesTimingStep) };
  }
  async hasSoloQueueStep(jobs) {
    if (jobs && !jobs.size) return false;
    const steps = await this.soloQueueSteps(jobs);
    return !steps || !!(steps.active.length || steps.waiting.length);
  }
  activeSteps(held) {
    const steps = new Map([...held].filter(([name]) => /^gpu_slot_\d+$/.test(name)).map(([, item]) => [item.token, item]));
    const solo = held.get('gpu_solo');
    // An older tools copy may have left only the solo file. Respect its live owner during rollout.
    if (solo && !steps.has(solo.token)) steps.set(solo.token, solo);
    return [...steps.values()];
  }
  reserved(steps, identities, resources) {
    const disk = diskCommitments(resources.leases, steps, v => gpuVolume(this.root, v), this.limits);
    const demand = { ram: 0, vram: 0, disk };
    for (const item of steps) {
      // Live readings account for running children after they have had time to allocate.
      if (item.state === 'orphaned_child' || !matches(item, identities) || !item.child ||
          (item.trackedAt && this.now() - item.trackedAt < START_RESERVE_MS)) {
        for (const kind of ['ram', 'vram']) demand[kind] += item.needs?.[kind] ?? needsFor(item.issue || '', item.weight || 1)[kind];
      }
    }
    return demand;
  }
  schedule(held, resources, identities, pictureIdle, arrivingShared) {
    const timings = this.timingWaiters(held);
    const steps = this.activeSteps(held);
    const reserved = this.reserved(steps, identities, resources);
    const ownStep = candidate => candidate.jobKey && steps.some(item => item.jobKey === candidate.jobKey);
    const pictureReady = [...held].filter(([name, item]) => name.startsWith('gpu_wait_') && item.mode === 'shared')
      .some(([, item]) => !ownStep(item) && decision(item, resources, steps.length, '', reserved, this.limits).ok) ||
      (arrivingShared && !ownStep(arrivingShared) && decision(arrivingShared, resources, steps.length, '', reserved, this.limits).ok);
    const stored = this.windowTokens();
    const old = stored || [];
    if (!stored) this.archive('gpu_timing_window');
    // A solo step reserves the window only if it can run once the current GPU steps drain (Artoo, PR 3254): a due
    // benchmark that needs more RAM/VRAM than the PC has keeps its place in line but never closes the GPU to pictures
    // that fit. Drained = measured free plus what the running steps declared.
    const fits = this.drainFit(steps, resources);
    const holdingWindow = timings.some(item => old.includes(item.token) && fits(item)) ||
      steps.some(item => item.mode === 'solo');
    // Lock the cohort at opening. A running solo step keeps the window open even after its own wait record is gone.
    // If the next cohort is already due when this one ends, open it before admitting any more shared steps.
    const ready = timings.filter(fits);
    const due = ready.length && this.now() - ready[0].heldAt >= this.timingWaitMs;
    const tokens = holdingWindow && stored ? old : this.cleared() && ready.length && (!stored || due || (pictureIdle && !pictureReady))
      ? ready.map(item => item.token) : [];
    if (old.join() !== tokens.join()) this.write('gpu_timing_window', tokens.length ? { tokens } : null);
    return { steps, reserved, timings, ready, next: timings.find(item => tokens.includes(item.token) && fits(item)), open: holdingWindow || tokens.length > 0 };
  }
  async pictureQueueIdle() {
    // The watcher calls this only after a complete scan found no admissible picture batch. A watchdog's waiting
    // render still gets a vote, so setup capacity and ready GPU work are both considered.
    const snapshot = this.admissionSnapshot();
    if (![...snapshot.claims].some(([name, { item }]) => name.startsWith('gpu_wait_') && item?.mode === 'solo')) return;
    const [identities, resources] = await Promise.all([this.admissionIdentities(snapshot), this.measure(this.root)]);
    if (!identities) return;
    await transaction(() => {
      if (this.unchanged(snapshot)) this.schedule(this.liveClaims(snapshot.claims, identities, true),
        this.diskResources(snapshot, identities, resources), identities, true);
    });
  }
  pictureQueueEmpty() {
    // Direct commands can start a window without the watcher when there are no queued batches.
    try { return !fs.readdirSync(path.join(this.root, 'queue')).some(name => /\.bat$/i.test(name)); }
    catch (e) { if (e.code === 'ENOENT') return true; throw e; }
  }
  archive(name) {
    const archive = `gpu_slot_corrupt_${Date.now()}_${crypto.randomUUID()}`;
    fs.renameSync(path.join(this.root, name), path.join(this.root, archive));
    console.error(`GPU claim: moved damaged ${name} to ${archive}`);
  }
  write(name, value) {
    const target = path.join(this.root, name);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    const temp = target + '.tmp-' + crypto.randomUUID();
    fs.writeFileSync(temp, value ? JSON.stringify(value) + '\n' : '', { flag: 'wx' });
    fs.renameSync(temp, target);
  }
  cleared() {
    try { return /^GPU cleared(?:\s*:.*)?$/i.test(fs.readFileSync(path.join(this.root, 'gpu_go.txt'), 'utf8').split(/\r?\n/)[0].trim()); }
    catch (e) { if (e.code === 'ENOENT') return false; throw e; }
  }
  checkStagedRamAsk(batName, askRamGiB, mode = 'staged') {
    try { return checkStagedRamAsk(this.root, batName, askRamGiB, { mode }); }
    catch { return null; }
  }
  requeueReceipt(token) {
    if (!queueTokenValid(token)) return null;
    try { return this.read(requeueName(token)); }
    catch (e) { if (e instanceof SyntaxError) return null; throw e; }
  }
  writeProgress(holder, meta = {}) {
    const progress = progressName(holder);
    if (!progress) return false;
    this.write(progress, { queueToken: holder.queueToken, ...meta });
    return true;
  }
  async recordProgress(holder, { step = '', kind = 'step', tx = transaction } = {}) {
    if (!progressName(holder)) return false;
    return tx(() => {
      if (this.requeueReceipt(holder.queueToken)?.jobKey === holder.jobKey) return false;
      return this.writeProgress(holder, { kind, ...(step ? { step: String(step) } : {}) });
    });
  }
  retireOldWaiter(holder, held, entry) {
    const { queueToken, toolsVersion, jobKey } = holder;
    if (!queueTokenValid(queueToken) || !toolsVersion || !jobKey) return;
    const refuse = () => { throw new RequeueOnCurrentTools('requeued on current tools'); };
    if (this.requeueReceipt(queueToken)?.jobKey === jobKey) refuse();
    if (!entry || !Number.isFinite(entry.heldAt) || this.now() - entry.heldAt <= OLD_TOOLS_WAIT_MS) return;
    if (this.activeSteps(held).some(step => step.queueToken === queueToken || step.jobKey === jobKey)) return;
    const current = currentTools(this.root);
    if (!/^[a-z0-9][a-z0-9._-]*$/i.test(current) || current.endsWith('.') ||
        current.toLowerCase() === toolsVersion.toLowerCase()) return;
    // Requeue starts the whole batch over. Once this attempt has started a GPU command or passed any step, let it finish on its pin.
    const progress = progressName(holder);
    if (progress) {
      try { if (this.read(progress)?.queueToken === queueToken) return; }
      catch (e) { if (e instanceof SyntaxError) return; throw e; }
    }
    // Same transaction as admission. No other step of this job can take a GPU
    // claim after this receipt, and the worker will file a deferral, not a failure.
    this.write(requeueName(queueToken), { jobKey, from: toolsVersion, to: current });
    refuse();
  }
  async step(holder, waiter = holder, { check, deadline, clock, tx = transaction, report = () => {}, waiting = false } = {}) {
    if (!holder.issue?.trim()) throw new Error('GPU claim requires a label (PC_GPU_ISSUE, JOB_DIR or script name)');
    holder.needs ??= needsFor(holder.issue, positiveInteger(holder.weight ?? 1, 'GPU weight'));
    amount(holder.needs.ram, 'GPU RAM need');
    amount(holder.needs.vram, 'GPU VRAM need');
    const snapshot = this.admissionSnapshot();
    if (typeof holder.token !== 'string' || !/^[\w-]+$/.test(holder.token)) throw new Error('invalid GPU claim token');
    const [identities, resources] = await Promise.all([this.admissionIdentities(snapshot, [holder.pid, waiter.pid]),
      this.measure(this.root)]);
    if (!identities) return null;
    for (const item of [holder, waiter]) {
      const current = identities.get(item.pid);
      if (!validIdentity(current) || !matches(item, identities)) {
        throw new Error('GPU admission cancelled: owner exited or identity changed');
      }
      Object.assign(item, current);
    }
    return tx(() => {
      // Track, release or an older helper may have changed a claim during the lookup.
      if (!this.unchanged(snapshot)) return null;
      return this.claim(holder, waiter, snapshot.claims, identities,
        this.diskResources(snapshot, identities, resources), report, waiting);
    }, check, deadline, clock);
  }
  clear(name) {
    if (name.startsWith('gpu_wait_')) fs.unlinkSync(path.join(this.root, name));
    else this.write(name, null);
  }
  claim(holder, waiter, snapshot, identities, resources, report, waiting) {
    const held = this.liveClaims(snapshot, identities, true);
    const name = waitName(holder.token);
    this.retireOldWaiter(holder, held, held.get(name));
    if (this.cleared() && (holder.mode === 'solo' || waiting) && !held.has(name)) {
      const heldAt = this.now();
      const order = Math.max(0, ...[...held.values()].filter(item => item.heldAt === heldAt).map(item => item.order || 0)) + 1;
      const entry = { ...holder, ...waiter, heldAt, order };
      this.write(name, entry);
      held.set(name, entry);
    }
    const { steps, reserved, timings, ready, next, open } = this.schedule(held, resources, identities,
      this.pictureQueueEmpty(), holder.mode === 'shared' ? holder : null);
    const own = steps.filter(item => holder.jobKey && item.jobKey === holder.jobKey);
    const activeTiming = steps.filter(item => item.mode === 'solo');
    let blocked = '', scheduled = false, ahead = [];
    if (!this.cleared()) blocked = 'gpu_go.txt';
    else if (own.length) {
      blocked = 'queue job already has a GPU step'; scheduled = holder.mode === 'solo' || open; ahead = own;
    }
    else if (holder.mode === 'shared' && open) {
      blocked = 'timing window'; scheduled = true;
      ahead = [...activeTiming, ...(next ? [next] : [])];
    } else if (holder.mode === 'solo') {
      if (!activeTiming.length && !ready.some(item => item.token === holder.token)) {
        // Cannot fit even on a drained card: only the resource shortfall holds it, and that time counts (R293, #3199).
        // It keeps its token (its place in the cohort); a later timer that fits runs meanwhile (Artoo, PR 3254 93c7e8de).
        blocked = '';
      } else if (activeTiming.length || next?.token !== holder.token) {
        blocked = open ? 'timing window' : 'waiting for timing window'; scheduled = true;
        ahead = activeTiming.length ? activeTiming : (next ? [next] : timings.slice(0, 1));
      } else if (steps.length) {
        blocked = 'draining for timing window'; scheduled = true; ahead = steps;
      }
    }
    const verdict = decision(holder, resources, steps.length, blocked, reserved, this.limits);
    report(verdict.line, ahead, scheduled);
    if (!verdict.ok) return null;
    let index = 1;
    while (held.has(slotName(index))) index++;
    this.write(slotName(index), holder);
    if (holder.mode === 'solo') this.write('gpu_solo', holder);
    if (held.has(name)) this.clear(name);
    return holder;
  }
  async trackProcess(token, pid) {
    const current = (await this.lookup([pid]))?.get(pid);
    if (!current) throw new Error('cannot prove the GPU queue command is live');
    await this.update(token, 'track', [current]);
  }
  async update(token, action, identities, tx = transaction) {
    if (!Array.isArray(identities) || !identities.length || !identities.every(validIdentity) ||
        (action === 'track' && identities.length !== 1)) throw new Error('GPU claim update requires process identities');
    // The watchdog holds the child suspended until track succeeds. Lock contention alone must never abort the launch.
    await tx(() => {
      const entries = this.snapshot(token);
      if (!entries.size) throw new Error('GPU claim to update was not found');
      if (action === 'track') {
        const { item } = entries.values().next().value;
        // Record this before the child resumes. Even a failed command can leave work a replay must not repeat.
        // One receipt per batch name, scoped to this queue attempt, survives release of the individual GPU claim.
        this.writeProgress(item, { kind: 'gpu' });
      }
      const changes = action === 'track' ? { child: identities[0], trackedAt: Date.now() } : { state: 'orphaned_child', survivors: identities };
      for (const [name, { item }] of entries) this.write(name, { ...item, ...changes });
    }, undefined, Infinity);
  }
  async release(token, { clock = realClock, tx = transaction } = {}) {
    if (!token) throw new Error('GPU claim token is required for release');
    const deadline = clock.now() + RELEASE_WAIT_MS;
    while (clock.now() < deadline) {
      const entries = this.snapshot(token);
      if (!entries.size) return;
      const children = [...entries.values()].flatMap(({ item }) =>
        item.state === 'orphaned_child' ? item.survivors : [item.child].filter(Boolean));
      const identities = await this.lookup(children.map(p => p.pid));
      if (identities) {
        const released = await tx(() => {
          if (!sameClaims(entries, this.snapshot(token))) return false;
          if (children.some(p => matches(p, identities))) throw new Error('GPU claim still has a live child');
          for (const name of entries.keys()) this.clear(name);
          return true;
        }, undefined, deadline, clock);
        if (released) return;
      }
      await clock.sleep(Math.min(POLL_MS, Math.max(0, deadline - clock.now())));
    }
    throw new Error('GPU claim release timed out');
  }
}

function weightFor(exe, requested = '', mode = 'shared') {
  if (!mode || mode === 'none') return 0;
  if (requested !== '') return positiveInteger(requested, 'PC_GPU_WEIGHT');
  return /^blender(?:\.exe)?$/i.test(path.win32.basename(exe)) ? 2 : 1;
}

function sharedOverride(requested, reason) {
  return requested === 'shared' && typeof reason === 'string' ? reason.trim() : '';
}

function knownGodotMode(args) {
  const words = (args.match(/"[^"]*"|[^\s"]+/g) || []).map(word => word.replace(/^"|"$/g, ''));
  const separator = words.indexOf('--');
  const launch = separator < 0 ? words : words.slice(0, separator);
  const user = separator < 0 ? [] : words.slice(separator + 1);
  const script = launch.findIndex(word => word === '--script' || word === '-s');
  const partIndex = user.lastIndexOf('--part');
  const part = partIndex < 0 ? '' : user[partIndex + 1];
  if (script < 0) {
    // These benches share a script between pictures and timing. Classify the selected part, not the whole file.
    if (launch.includes('res://bench/battle_post_fx_bench.tscn')) return user.includes('--timing') ? 'solo' : 'shared';
    if (launch.includes('res://bench/slice_vigil_prism.tscn')) {
      if (part === 'timing') return 'solo';
      if (partIndex < 0 || ['beats', 'silhouette', 'play', 'setup', 'compare', 'silhouette_overlay'].includes(part)) return 'shared';
    }
    if (launch.includes('res://bench/look_bench.tscn') && ['moments', 'props', 'fleet'].includes(part)) return 'shared';
  } else {
    // 3067 copies the script out of the head checkout to use the same capture against its control pin.
    const entry = launch[script + 1] || '';
    if (path.win32.basename(entry) === 'drop_lines_3067.gd' && part === 'shots') return 'shared';
    if (entry === 'res://render/test/thrust_puff_check.gd') return 'shared';
  }
  return '';
}

// Benchmarks take solo themselves, including direct tmo launches. Follow scene
// and script resources, so a scene's script cannot hide timing behind a .tscn.
function modeFor(exe, args, cwd = process.cwd(), requested = '', sharedWhy = '') {
  const godot = /^(?:Godot|Voidsworn).*\.exe$/i.test(path.win32.basename(exe)) || /^godot(?:[34])?$/i.test(path.basename(exe));
  const blender = /^blender(?:\.exe)?$/i.test(path.win32.basename(exe));
  if (!godot && !blender) return requested === 'solo' || requested === 'shared' ? requested : '';
  if (godot && /(?:^|\s)--headless(?:\s|$)/i.test(args)) return '';
  // An explicit bench flag wins over the known picture steps below (Artoo on PR 3281).
  // Known benches remain solo even if their checkout has not been prepared yet.
  if (godot && /--(?:bench|benchmark|measure)\b|bench209|scene_gate|bench\d|frame[_-]?time|speed[_-]?test|performance|perf_probe/i.test(args) && !/--still\b/.test(args)) return 'solo';
  // Pinned launchers can still carry stale solo settings for these known capture steps.
  const known = godot && knownGodotMode(args);
  if (known) return known;
  if (requested === 'solo') return 'solo';
  // Only explicitly marked CPU-only Blender steps can skip a Blender claim.
  // Godot still detects GPU work and takes solo for timing scripts.
  if (blender) return requested === 'none' ? '' : 'shared';
  // A stated reason overrides only the source-text scan below, never an explicit bench flag or entry point (Artoo on PR 3252).
  if (sharedOverride(requested, sharedWhy)) return 'shared';
  const project = /--path\s+(?:"([^"]+)"|(\S+))/.exec(args);
  const base = project ? path.resolve(cwd, project[1] || project[2]) : cwd;
  const visited = new Set();
  function measures(resource) {
    if (visited.has(resource)) return false;
    visited.add(resource);
    if (visited.size > 256) throw new Error('GPU resource scan too large; use PC_GPU_MODE=solo');
    let source;
    try { source = fs.readFileSync(resource.startsWith('res://') ? path.join(base, resource.slice(6)) : path.resolve(base, resource), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT') return false; throw e; }
    source = source.replace(/^\s*#.*$/gm, '');
    if (/TIME_(?:PROCESS|FPS)|get_frame_setup_time_cpu|get_ticks_usec|frame[_ ]?(?:ms|times?)|gpu_ms|percentile|median/i.test(source)) return true;
    // Follow scene attachments, not every production preload in a capture script.
    // Effects use microsecond clocks for animation even when no speed is measured.
    return resource.endsWith('.tscn') && [...source.matchAll(/res:\/\/[^"'\s)]+\.(?:gd|tscn)/g)].some(m => measures(m[0]));
  }
  const resources = [...args.matchAll(/res:\/\/[^"'\s]+\.(?:gd|tscn)/g)].map(m => m[0]);
  const script = /(?:^|\s)(?:--script|-s)(?:=|\s+)(?:"([^"]+)"|(\S+))/.exec(args);
  if (script) resources.push(script[1] || script[2]);
  if (!resources.length) {
    try {
      const config = fs.readFileSync(path.join(base, 'project.godot'), 'utf8');
      const main = /^run\/main_scene="(res:\/\/[^"\r\n]+)"/m.exec(config);
      if (main) resources.push(main[1]);
    } catch (e) { if (e.code !== 'ENOENT') throw e; }
  }
  return resources.some(measures) ? 'solo' : 'shared';
}

// The runner flag or the working folder is enough (issue 947).
function codeOnlyLane(flag, cwd) {
  if (/^[A-Z]$/.test(flag) && facts.lanes.codeOnly.includes(flag)) return flag;
  for (const part of (cwd || '').split(/[\\/]/)) {
    const m = /^board(?:_([a-z]))?$/i.exec(part);
    const lane = m && (m[1] || 'a').toUpperCase();
    if (lane && facts.lanes.codeOnly.includes(lane)) return lane;
  }
  return '';
}

function laneForBuild(build) {
  const m = /^build_([b-z])$/i.exec(build);
  const lane = m && String.fromCharCode(m[1].toUpperCase().charCodeAt(0) - 1);
  if (!lane || !facts.lanes.ids.includes(lane)) return null;
  const board = lane === 'A' ? 'board' : 'board_' + lane.toLowerCase();
  return { lane, board, codeOnly: codeOnlyLane(lane, board) };
}

function diskGuard(root, phase, ownerPid, size) {
  const queued = !!process.env.PC_GPU_QUEUE_TOKEN;
  const attempt = process.env.OJ_OUT;
  if (!validPid(ownerPid) || (!attempt && !queued)) throw new Error('DISK_HOLD missing attempt owner');
  return reserveSetupDisk(root, {
    token: queued ? process.env.PC_GPU_QUEUE_TOKEN : directDiskToken(attempt), queuedStage: queued,
    job: queued ? process.env.PC_GPU_QUEUE_JOB : null, ownerPid, attempt, phase, size,
    renderBytes: phase === 'after_bench_import' ? measuredDiskBytes(process.env.PC_GPU_DISK_BYTES) : undefined,
    plan: setupPlan(process.env.OJ_JOB || '')
  });
}

// A second pin must regain the checkout allowance lowered after the first. Sleep outside the
// transaction and revalidate the worker, ledger and live volumes on every attempt.
async function runDiskGuard(phase, reserve, { clock = realClock, log = console.log,
  waitSeconds = process.env.PC_GPU_WAIT_SECONDS ?? JOB_WAIT_SECONDS } = {}) {
  const budget = phase === 'before_checkout' ? positiveInteger(waitSeconds, 'PC_GPU_WAIT_SECONDS') * 1000 : 0;
  const start = clock.now();
  let lastReport = -Infinity;
  for (;;) {
    const result = await reserve();
    const elapsed = clock.now() - start;
    // Unknown free space or invalid ownership is not a capacity shortfall.
    if (result.ok || !budget || result.error || !Number.isSafeInteger(result.free) ||
        !Number.isSafeInteger(result.required) || result.free > result.required) {
      log(diskEvidence(result));
      return result.ok ? 0 : 3;
    }
    if (elapsed - lastReport >= 60000) {
      log(diskEvidence(result));
      log(`DISK_WAIT ${phase} waiting for headroom (${Math.floor(elapsed / 1000)}/${waitSeconds}s)`);
      lastReport = elapsed;
    }
    await clock.sleep(Math.min(POLL_MS, Math.max(0, budget - elapsed)));
    if (clock.now() - start >= budget) {
      log(diskEvidence({ ...result, error: `${phase} timed out waiting for disk headroom after ${waitSeconds}s` }));
      return 3;
    }
  }
}

async function main() {
  const [action, root, issue, pid, mode, weight = '1'] = process.argv.slice(2);
  if (action === 'admission-log') {
    return appendAdmission(path.join(root, 'logs', 'gpu_admission.log'), issue + '\r\n');
  }
  if (action === 'disk-release') {
    const ownerPid = Number(pid);
    const queued = !!process.env.PC_GPU_QUEUE_TOKEN;
    const attempt = process.env.OJ_OUT;
    // A queued stage is named by its queue token; only a direct job needs its attempt folder (issue 3759: ship_job).
    if (!validPid(ownerPid) || (!attempt && !queued)) throw new Error('DISK_HOLD missing attempt owner');
    if (!queued) await releaseSetupDisk(root, directDiskToken(attempt), ownerPid);
    return;
  }
  if (action === 'disk-guard') {
    process.exitCode = await runDiskGuard(issue, () => diskGuard(root, issue, Number(pid), mode));
    return;
  }
  if (action === 'job-wait') { console.log(JOB_WAIT_SECONDS); return; }
  if (action === 'agent-wait') {
    console.log(positiveInteger(facts.gpu.agentWaitSeconds, 'facts.json agent GPU wait'));
    return;
  }
  if (action === 'codex-lane') {
    const lane = laneForBuild(root);
    // The batch reader distinguishes an unknown folder from a failed lookup (no stdout).
    console.log(lane ? [lane.board, lane.lane, lane.codeOnly || '-'].join(' ') : '-');
    return;
  }
  if (action === 'classify') {
    const input = JSON.parse(fs.readFileSync(0, 'utf8').replace(/^\uFEFF/, ''));
    const mode = modeFor(input.exe, input.args, input.cwd, input.requested, process.env.PC_GPU_SHARED_WHY);
    console.log(JSON.stringify({ mode, weight: weightFor(input.exe, input.weight, mode),
      label: claimLabel(input.issue, input.jobDir, input.exe, input.args) }));
    return;
  }
  if (!root) throw new Error('GPU root is required');
  const slots = new Slots(root);
  if (action === 'window-open' || action === 'window-measuring') {
    console.log(await slots.windowOpen({ measuringOnly: action === 'window-measuring' }) ? 'busy' : 'clear');
    return;
  }
  if (action === 'solo-busy') { console.log(await slots.soloBusy() ? 'busy' : 'clear'); return; }
  if (action === 'release') { await slots.release(issue); return; }
  if (action === 'track' || action === 'orphan') {
    const identities = JSON.parse(fs.readFileSync(0, 'utf8').replace(/^\uFEFF/, ''));
    await slots.update(issue, action, identities);
    return;
  }
  if (action === 'record-progress') {
    await slots.recordProgress({
      jobKey: process.env.PC_GPU_QUEUE_JOB || process.env.PC_GPU_QUEUE_TOKEN || process.env.JOB_DIR,
      queueToken: process.env.PC_GPU_QUEUE_TOKEN,
    }, { step: issue || '', kind: pid || 'step' });
    return;
  }
  if (action !== 'acquire' || !['shared', 'solo'].includes(mode)) throw new Error('Usage: gpu_slots.js acquire ROOT ISSUE PID shared|solo [WEIGHT]');
  const lane = codeOnlyLane(process.env.PC_GPU_LANE, process.cwd());
  if (lane) throw new Error(`Lane ${lane} is code only; GPU work refused`);
  const label = claimLabel(issue, process.env.JOB_DIR, '', '');
  if (!label) throw new Error('GPU claim requires a label (PC_GPU_ISSUE, JOB_DIR or script name)');
  const gpuWeight = positiveInteger(weight, 'GPU weight');
  const holder = { token: crypto.randomUUID(), issue: label, pid: Number(pid), mode,
    weight: gpuWeight, started: new Date().toISOString(),
    jobKey: process.env.PC_GPU_QUEUE_JOB || process.env.PC_GPU_QUEUE_TOKEN || process.env.JOB_DIR,
    ...(process.env.PC_GPU_QUEUE_MODE ? { queueMode: process.env.PC_GPU_QUEUE_MODE } : {}),
    queueToken: process.env.PC_GPU_QUEUE_TOKEN,
    diskToken: process.env.OJ_OUT ? directDiskToken(process.env.OJ_OUT) : undefined,
    toolsVersion: process.env.PC_PREPARED_TOOLS_VERSION,
    needs: { ...needsFor(label, gpuWeight, process.env.PC_GPU_RAM_GB || '', process.env.PC_GPU_VRAM_GB || ''),
      diskBytes: measuredDiskBytes(process.env.PC_GPU_DISK_BYTES) } };
  const waitSeconds = positiveInteger(process.env.PC_GPU_WAIT_SECONDS ?? facts.gpu.directWaitSeconds, 'PC_GPU_WAIT_SECONDS');
  const sharedWhy = mode === 'shared' && sharedOverride(process.env.PC_GPU_MODE, process.env.PC_GPU_SHARED_WHY);
  // Only the fresh bench signals a completed import. At this point the watchdog has read the receipt
  // for this exact pin, engine and render arguments, and admission has not started.
  if (process.env.LB_FRESH === '1' && process.env.TMO_SHARED_RENDER_OUT && process.env.LB_IMPORT_OWNER_PID &&
      (holder.queueToken || holder.diskToken)) {
    try {
      const progress = await diskGuard(root, 'after_bench_import', Number(process.env.LB_IMPORT_OWNER_PID));
      console.error(diskEvidence(progress));
    } catch (e) { console.error('DISK_HOLD after_bench_import kept setup lease: ' + e.message); }
  }
  if (sharedWhy) {
    const logDir = path.join(root, 'queue', 'logs');
    fs.mkdirSync(logDir, { recursive: true });
    await appendAdmission(path.join(logDir, 'gpu_admission.log'),
      `[${new Date().toISOString()}] GPU shared override ${JSON.stringify(label)}: ${JSON.stringify(sharedWhy)}\r\n`);
  }
  let cancelled = false;
  const cancel = () => { cancelled = true; };
  process.on('SIGINT', cancel);
  process.on('SIGTERM', cancel);
  try {
    await admit(slots, holder, { waitSeconds, waiter: { pid: process.pid },
      cancelled: () => cancelled, onWait: line => console.log(line), report: line => console.error(line) });
    console.log(holder.token);
  } finally {
    process.off('SIGINT', cancel);
    process.off('SIGTERM', cancel);
  }
}

// Scheduling time is not resource wait time. The watchdog's own step limit starts only after acquisition.
async function admit(slots, holder, { waitSeconds, cancelled = () => false, onWait = () => {}, report = () => {}, waiter = holder,
  clock = realClock, tx = transaction } = {}) {
  const start = clock.now();
  const soloLimit = holder.mode === 'solo' ? start + waitSeconds * 1000 + TIMING_WAIT_MS : Infinity;
  let ahead = [], paused = 0, pausing = false, mark = start, verifiedAt = start;
  const tick = () => {
    const now = clock.now();
    if (pausing) paused += Math.max(0, Math.min(now, verifiedAt + VERDICT_GRACE_MS) - mark);
    mark = now;
  };
  const deadline = () => Math.min(start + waitSeconds * 1000 + paused, soloLimit);
  let handedOff = false;
  const check = () => {
    if (cancelled()) throw new Error('GPU admission cancelled');
    tick();
    if (clock.now() >= soloLimit) {
      throw new AdmissionTimeout(`GPU admission timed out at the ${waitSeconds + TIMING_WAIT_MS / 1000} second total solo wait limit`);
    }
    if (clock.now() >= deadline()) {
      const behind = paused ? ` (plus ${Math.round(paused / 1000)} s in timing scheduling)` : '';
      throw new AdmissionTimeout(`GPU admission timed out after ${waitSeconds} seconds${behind}`);
    }
  };
  const acquireLock = (fn, guard) => tx(fn, guard, Math.min(deadline(), clock.now() + 5000), clock);
  let heartbeat = start, lastReport = -Infinity;
  if (holder.queueMode === 'staged' && holder.jobKey) {
    const askRam = holder.needs?.ram;
    const ramAskWarning = slots.checkStagedRamAsk?.(holder.jobKey, askRam, holder.queueMode);
    if (ramAskWarning) report(ramAskWarning.warning);
  }
  try {
    for (;;) {
      check();
      const claim = await slots.step(holder, waiter, { check, clock, tx: acquireLock, waiting: true,
        report: (line, blockers, scheduled) => {
          const admitted = line.startsWith('GPU admit ');
          if (!admitted) {
            ahead = blockers;
            tick();
            pausing = scheduled;
            verifiedAt = clock.now();
          }
          if (admitted || clock.now() - lastReport >= 60000) { report(line); lastReport = clock.now(); }
        } });
      if (claim) { handedOff = true; return claim; }
      check();
      if (clock.now() - heartbeat >= 60000) {
        const names = [...new Set(ahead.map(item => `${item.issue || '(unlabelled)'} (${item.mode})`))];
        onWait((names.length ? `WAIT behind ${names.join(', ')}` : 'WAIT') + (pausing ? ' (timing schedule)' : ''));
        heartbeat = clock.now();
      }
      await clock.sleep(Math.min(POLL_MS, Math.max(0, deadline() - clock.now())));
    }
  } finally {
    try {
      if (!handedOff) await slots.release(holder.token, { clock, tx });
    } catch (e) { console.error('GPU claim cleanup: ' + e.message); }
  }
}
if (require.main === module) main().catch(e => {
  if (e instanceof RequeueOnCurrentTools) { console.log(e.message); process.exitCode = REQUEUE_EXIT; }
  else {
    console.error('GPU claim: ' + e.message);
    process.exitCode = process.argv[2] !== 'acquire' ? 1 : e instanceof LockTimeout ? 127 : e instanceof AdmissionTimeout ? 126 : 1;
  }
});
module.exports = { appendAdmission, admissionLogBytes, Slots, modeFor, weightFor, claimLabel, transaction, codeOnlyLane, laneForBuild, admit, needsFor, diskFloor,
  setupPlan, stageDemand, reserveSetupDisk, releaseSetupDisk, diskEvidence, runDiskGuard,
  processIdentities, validPid, validIdentity, matches, JOB_WAIT_SECONDS, OLD_TOOLS_WAIT_MS, REQUEUE_EXIT,
  PEAK_HISTORY_FILE, PEAK_HISTORY_LIMIT, MIN_PEAK_SAMPLES, normalizeBatKey, parsePeakHistory, readPeakHistory, recordPeakHistory,
  lastPeakForBat, checkStagedRamAsk, timingClaimPresent, batStem, measuredRamAsk };
