'use strict';
// R293: shared admission by available memory and disk, or one solo measurement.
// A claim follows the watchdog and its GPU child until both are gone.
const fs = require('fs');
const os = require('os');
const path = require('path');
const net = require('net');
const crypto = require('crypto');
const { execFile } = require('child_process');
const { promisify } = require('util');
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
const MAX_WAIT_SECONDS = positiveInteger(facts.gpu.maxWaitSeconds, 'facts.json GPU wait limit');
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
      (item.state === 'orphaned_child' && (!item.survivors?.length || !Array.isArray(item.survivors) ||
        !item.survivors.every(validIdentity)))) return undefined;
  return item;
}
function sameClaims(before, after) {
  return before.size === after.size && [...before].every(([name, entry]) => entry.raw === after.get(name)?.raw);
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

async function measureResources(root) {
  // Sample the RTX 5080 explicitly, not an iGPU or a second NVIDIA card.
  const result = { ram: os.freemem() / GiB, diskFloor: diskFloor(root), disk: null, vram: null };
  try {
    const disk = fs.statfsSync(process.platform === 'win32' ? 'C:\\' : root);
    result.disk = disk.bavail * disk.bsize / GiB;
  } catch { /* unavailable readings hold admission */ }
  try {
    const { stdout } = await queryProcess('nvidia-smi', ['--query-gpu=name,memory.free', '--format=csv,noheader,nounits'],
      { windowsHide: true, timeout: 4000 });
    const rows = stdout.trim().split(/\r?\n/).map(line => /^\s*NVIDIA GeForce RTX 5080\s*,\s*(\d+)\s*$/i.exec(line)).filter(Boolean);
    if (rows.length === 1) result.vram = Number(rows[0][1]) * MiB / GiB;
  } catch { /* unavailable readings hold admission */ }
  return result;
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

function decision(holder, resources, active, pending, reserved, limits = policy) {
  const { ram, vram, disk, diskFloor } = resources;
  const needs = holder.needs;
  const ramNeed = ramFloorGiB + needs.ram + reserved.ram;
  const vramNeed = needs.vram + reserved.vram;
  const diskNeed = diskFloor + limits.warmSlotGiB;
  const reasons = [];
  if (pending) reasons.push(pending);
  if (!Number.isFinite(ram) || ram < ramNeed) reasons.push('RAM');
  if (!Number.isFinite(vram) || vram < vramNeed) reasons.push('VRAM');
  if (!Number.isFinite(disk) || !Number.isFinite(diskNeed) || disk <= diskNeed) reasons.push('disk');
  // Issue 3095 (R556): no job-count ceiling. Each job's declared RAM and VRAM, the 8 GiB RAM floor, the 16 GB card's live
  // free VRAM and the disk floor decide; queue jobs are also bound by their warm checkouts (gpu_queue.js, runner_common.ps1).
  const capacityBlocked =
    (Number.isFinite(ram) && reasons.includes('RAM')) || (Number.isFinite(vram) && reasons.includes('VRAM'));
  // A disk floor or a failed probe is its own reason to hold, never explained by a live job ahead.
  const independent = reasons.includes('disk') || !Number.isFinite(ram) || !Number.isFinite(vram);
  const show = n => Number.isFinite(n) ? n.toFixed(2) : 'unavailable';
  return { ok: !reasons.length, capacityBlocked, independent, line: `GPU ${reasons.length ? 'hold' : 'admit'} ${holder.issue} (${holder.mode}): ` +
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
  constructor(root, identify = processIdentities, { measure = measureResources, limits = policy } = {}) {
    this.root = root; this.identify = identify; this.measure = measure; this.limits = limits;
    this.ramFloorGiB = ramFloorGiB;
  }
  names() {
    try { return fs.readdirSync(this.root).filter(name => /^gpu_slot_[1-9][0-9]*$/.test(name)).concat('gpu_solo'); }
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
  archive(name) {
    const archive = `gpu_slot_corrupt_${Date.now()}_${crypto.randomUUID()}`;
    fs.renameSync(path.join(this.root, name), path.join(this.root, archive));
    console.error(`GPU claim: moved damaged ${name} to ${archive}`);
  }
  write(name, value) {
    fs.mkdirSync(this.root, { recursive: true });
    const target = path.join(this.root, name);
    const temp = target + '.tmp-' + crypto.randomUUID();
    fs.writeFileSync(temp, value ? JSON.stringify(value) + '\n' : '', { flag: 'wx' });
    fs.renameSync(temp, target);
  }
  cleared() {
    try { return /^GPU cleared(?:\s*:.*)?$/i.test(fs.readFileSync(path.join(this.root, 'gpu_go.txt'), 'utf8').split(/\r?\n/)[0].trim()); }
    catch (e) { if (e.code === 'ENOENT') return false; throw e; }
  }
  async step(holder, waiter = holder, { check, deadline, clock, tx = transaction, report = () => {} } = {}) {
    if (!holder.issue?.trim()) throw new Error('GPU claim requires a label (PC_GPU_ISSUE, JOB_DIR or script name)');
    holder.needs ??= needsFor(holder.issue, positiveInteger(holder.weight ?? 1, 'GPU weight'));
    amount(holder.needs.ram, 'GPU RAM need');
    amount(holder.needs.vram, 'GPU VRAM need');
    const snapshot = this.snapshot();
    const processesInClaims = [...snapshot.values()].flatMap(({ item }) => item ? processes(item) : []);
    const pids = [holder.pid, waiter.pid], legacyPids = [];
    for (const process of processesInClaims) (legacyIdentity(process) ? legacyPids : pids).push(process.pid);
    const [identities, resources] = await Promise.all([this.lookup(pids, legacyPids),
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
      if (!sameClaims(snapshot, this.snapshot())) return null;
      return this.claim(holder, waiter, snapshot, identities, resources, report);
    }, check, deadline, clock);
  }
  claim(holder, waiter, snapshot, identities, resources, report) {
    // A child registered in any copy holds the whole weighted claim, even if a writer died between renames.
    const liveTokens = new Set();
    for (const { item } of snapshot.values()) {
      if (item && processes(item).some(p => matches(p, identities))) liveTokens.add(item.token);
    }
    const held = new Map();
    for (const [name, { item }] of snapshot) {
      if (item === undefined) this.archive(name);
      else if (item && !liveTokens.has(item.token)) this.write(name, null);
      else if (item) held.set(name, item);
    }
    const pending = held.get('gpu_solo');
    held.delete('gpu_solo');
    const claims = [...new Map([...held.values()].map(item => [item.token, item])).values()];
    const parent = claims.find(item => item.queue && item.token === holder.queueToken);
    const own = parent && !holder.queue;
    if (own && holder.mode === 'solo' && parent.mode !== 'solo') {
      throw new Error('Timing step in a shared queue job: declare PC_GPU_QUEUE=solo');
    }
    // A stage and its queue reservation count as one job, including after a queue worker dies.
    const groups = new Map();
    for (const item of claims) {
      const key = item.queueToken || item.token;
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(item);
    }
    const ownStages = own ? groups.get(parent.token).filter(item => !item.queue) : [];
    const others = [...groups.entries()].filter(([key]) => !own || key !== parent.token).map(([, items]) => items);
    const lockedSolo = others.some(items => items.some(item => item.mode === 'solo'));
    // Issue 3182: a pending or active solo is ahead of every other job's next step, a shared queue job's own stages
    // included, so it gets the GPU at the next step boundary. Only the solo itself, its queue job and that job's other
    // stages pass it.
    const pendingAhead = !!pending && pending.token !== holder.token &&
      (!parent || (pending.token !== parent.token && pending.queueToken !== parent.token));
    // Issue 3182: a solo step waits for GPU work that is live now (any stage or direct claim, or a solo queue job), not
    // for a shared queue job's whole booking between its stages; that job's next stage waits behind the solo instead.
    // A solo queue job books its whole batch, so it still waits for every other booking.
    const busy = holder.queue ? others : others.filter(items => items.some(item => !item.queue || item.mode === 'solo'));
    const reserved = { ram: 0, vram: 0 };
    // A booking with no live step cannot start one while this solo waits or runs, so a solo step does not reserve its
    // declared demand (Artoo on PR 3186: under tight VRAM that reservation kept the solo and the job's next stage both
    // waiting). The live readings still count what that job really uses.
    for (const items of holder.mode === 'solo' ? busy : others) {
      // The live reading accounts for running children. Reserve declared demand during preparation
      // and for a short time after the watchdog registers a child, before it has allocated memory.
      const stages = items.filter(item => !item.queue);
      const waiting = stages.length ? stages : items;
      for (const kind of ['ram', 'vram']) {
        reserved[kind] += Math.max(0, ...waiting.filter(item => item.queue || item.state === 'orphaned_child' || !matches(item, identities) ||
          !item.child || (item.trackedAt && Date.now() - item.trackedAt < START_RESERVE_MS))
          .map(item => item.needs?.[kind] ?? needsFor(item.issue || '', item.weight || 1)[kind]));
      }
    }
    let blocked = '';
    let ahead = [];
    const previousAttempts = holder.queue ? claims.filter(item => item.queue && item.issue?.toLowerCase() === holder.issue.toLowerCase()) : [];
    if (!this.cleared()) blocked = 'gpu_go.txt';
    else if (holder.queueToken && !own) blocked = 'queue reservation lost';
    else if (previousAttempts.length) {
      blocked = 'previous attempt filing';
      ahead = previousAttempts;
    } else if (lockedSolo || pendingAhead || (holder.mode === 'solo' && busy.length)) {
      blocked = lockedSolo || pendingAhead ? 'solo' : 'waiting to run solo';
      ahead = (blocked === 'solo' ? others : busy).flat();
      if (pendingAhead && !ahead.some(item => item.token === pending.token)) ahead.push(pending);
    } else if (ownStages.length) {
      blocked = 'queue job already has a GPU step';
      ahead = ownStages;
    }
    // A solo step waiting for live GPU work marks itself pending (issue 3182: a step inside a queue job too), so new
    // steps and new queue dispatch hold behind it. Queued solo jobs stay at the head of the queue.
    if (blocked === 'waiting to run solo' && !pending && !holder.queue) {
      this.write('gpu_solo', { ...holder, ...waiter });
    }
    const verdict = decision(holder, resources, others.length, blocked, reserved, this.limits);
    if (!blocked && verdict.capacityBlocked) ahead = others.flat();
    // Time held behind a live solo claim (active or pending) does not count toward PC_GPU_WAIT_SECONDS, for shared and
    // solo waiters alike (issue 3182: LIGHT3062R3 timed out behind other jobs' 34 to 123 minute solo steps; issue 2891 and
    // Artoo on PR 2892 for shared). That solo step has its own watchdog ceiling. Since issue 3195 a solo step draining
    // shared work admitted before its wait pauses too (below); a capacity hold, a disk floor or a failed probe keeps the
    // clock running.
    // A surviving child keeps its claim, but cannot explain an extended wait on a dead owner.
    const extend = blocked === 'solo' && !verdict.independent;
    // Issue 3195: a solo step marked pending drains the shared work ahead of it; nothing new starts in that time (the
    // pending claim and the dispatch hold), so the wait is bounded by those jobs' own watchdogs and is paused too, but only
    // behind claims admitted before the wait began (admit() checks that). A capacity or disk hold alone still counts.
    const draining = blocked === 'waiting to run solo' && !holder.queue && !verdict.independent;
    const kind = extend ? 'solo' : draining ? 'draining' : '';
    report(verdict.line, ahead, !!kind && ahead.length > 0 && ahead.every(item => matches(item, identities)), kind);
    if (!verdict.ok) return null;
    let index = 1;
    while (held.has(slotName(index))) index++;
    this.write(slotName(index), holder);
    if (holder.mode === 'solo' && !own) this.write('gpu_solo', holder);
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
          for (const name of entries.keys()) this.write(name, null);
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

// Benchmarks take solo themselves, including direct tmo launches. Follow scene
// and script resources, so a scene's script cannot hide timing behind a .tscn.
function modeFor(exe, args, cwd = process.cwd(), requested = '', sharedWhy = '') {
  const godot = /^(?:Godot|Voidsworn).*\.exe$/i.test(path.win32.basename(exe)) || /^godot(?:[34])?$/i.test(path.basename(exe));
  const blender = /^blender(?:\.exe)?$/i.test(path.win32.basename(exe));
  if (!godot && !blender) return requested === 'solo' || requested === 'shared' ? requested : '';
  if (godot && /(?:^|\s)--headless(?:\s|$)/i.test(args)) return '';
  if (requested === 'solo') return 'solo';
  // Only explicitly marked CPU-only Blender steps can skip a Blender claim.
  // Godot still detects GPU work and takes solo for timing scripts.
  if (blender) return requested === 'none' ? '' : 'shared';
  // Known benches remain solo even if their checkout has not been prepared yet.
  if (/--(?:bench|benchmark|measure)\b|bench209|scene_gate|bench\d|frame[_-]?time|speed[_-]?test|performance|perf_probe/i.test(args) && !/--still\b/.test(args)) return 'solo';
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
    try { source = fs.readFileSync(resource.startsWith('res://') ? path.join(base, resource.slice(6)) : path.resolve(cwd, resource), 'utf8'); }
    catch (e) { if (e.code === 'ENOENT') return false; throw e; }
    source = source.replace(/^\s*#.*$/gm, '');
    if (/TIME_(?:PROCESS|FPS)|get_frame_setup_time_cpu|get_ticks_usec|frame[_ ]?(?:ms|times?)|gpu_ms|percentile|median/i.test(source)) return true;
    // Follow scene attachments, not every production preload in a capture script.
    // Effects use microsecond clocks for animation even when no speed is measured.
    return resource.endsWith('.tscn') && [...source.matchAll(/res:\/\/[^"'\s)]+\.(?:gd|tscn)/g)].some(m => measures(m[0]));
  }
  const resources = [...args.matchAll(/res:\/\/[^"'\s]+\.(?:gd|tscn)/g)].map(m => m[0]);
  const script = /--script\s+(?:"([^"]+)"|(\S+))/.exec(args);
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

async function main() {
  const [action, root, issue, pid, mode, weight = '1'] = process.argv.slice(2);
  if (action === 'job-wait') { console.log(MAX_WAIT_SECONDS); return; }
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
  if (action === 'solo-busy') { console.log(await slots.soloBusy() ? 'busy' : 'clear'); return; }
  if (action === 'release') { await slots.release(issue); return; }
  if (action === 'track' || action === 'orphan') {
    const identities = JSON.parse(fs.readFileSync(0, 'utf8').replace(/^\uFEFF/, ''));
    await slots.update(issue, action, identities);
    return;
  }
  if (action !== 'acquire' || !['shared', 'solo'].includes(mode)) throw new Error('Usage: gpu_slots.js acquire ROOT ISSUE PID shared|solo [WEIGHT]');
  const lane = codeOnlyLane(process.env.PC_GPU_LANE, process.cwd());
  if (lane) throw new Error(`Lane ${lane} is code only; GPU work refused`);
  const label = claimLabel(issue, process.env.JOB_DIR, '', '');
  if (!label) throw new Error('GPU claim requires a label (PC_GPU_ISSUE, JOB_DIR or script name)');
  const gpuWeight = positiveInteger(weight, 'GPU weight');
  const holder = { token: crypto.randomUUID(), issue: label, pid: Number(pid), mode,
    weight: gpuWeight, started: new Date().toISOString(), queueToken: process.env.PC_GPU_QUEUE_TOKEN,
    needs: needsFor(label, gpuWeight, process.env.PC_GPU_RAM_GB || '', process.env.PC_GPU_VRAM_GB || '') };
  const waitSeconds = positiveInteger(process.env.PC_GPU_WAIT_SECONDS ?? facts.gpu.directWaitSeconds, 'PC_GPU_WAIT_SECONDS');
  if (waitSeconds > MAX_WAIT_SECONDS) throw new Error(`PC_GPU_WAIT_SECONDS must be at most ${MAX_WAIT_SECONDS}`);
  const sharedWhy = mode === 'shared' && sharedOverride(process.env.PC_GPU_MODE, process.env.PC_GPU_SHARED_WHY);
  if (sharedWhy) {
    const logDir = path.join(root, 'queue', 'logs');
    fs.mkdirSync(logDir, { recursive: true });
    fs.appendFileSync(path.join(logDir, 'gpu_admission.log'),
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

// A wait with verified live blockers can run up to the cap, measured from the original start.
// On timeout or cancellation, release any reservation this waiter made.
async function admit(slots, holder, { waitSeconds, cancelled = () => false, onWait = () => {}, report = () => {}, waiter = holder,
  clock = realClock, tx = transaction } = {}) {
  const start = clock.now();
  let ahead = [];
  // Issue 3195: the claims already held when this wait began. Draining them pauses the clock; a claim admitted later
  // does not.
  let before;
  try { before = new Set([...slots.snapshot().values()].map(({ item }) => item?.token).filter(Boolean)); }
  catch { before = new Set(); }
  const drained = { solo: 0, draining: 0 };
  let kind = '';
  // Issue 3182: the clock pauses while the last verdict was a hold behind verified live solo work. A poll with no verdict
  // (changed snapshot, failed process lookup) keeps that pause for at most VERDICT_GRACE_MS after the last verified hold,
  // then the clock runs again until a new verdict proves the solo is still live (Artoo on PR 3186).
  let paused = 0, pausing = false, mark = start, verifiedAt = start;
  const tick = () => {
    const now = clock.now();
    if (pausing) {
      const step = Math.max(0, Math.min(now, verifiedAt + VERDICT_GRACE_MS) - mark);
      paused += step; drained[kind] += step;
    }
    mark = now;
  };
  const deadline = () => start + waitSeconds * 1000 + paused;
  let handedOff = false;
  const check = () => {
    if (cancelled()) throw new Error('GPU admission cancelled');
    tick();
    if (clock.now() >= deadline()) {
      const parts = [drained.solo && `${Math.round(drained.solo / 1000)} s behind live solo work`,
        drained.draining && `${Math.round(drained.draining / 1000)} s draining jobs admitted before this wait`].filter(Boolean);
      const behind = parts.length ? ` (plus ${parts.join(', plus ')})` : '';
      throw new AdmissionTimeout(`GPU admission timed out after ${waitSeconds} seconds${behind}`);
    }
  };
  // Capacity can take the full admission wait. A slot-lock transaction should take at most five seconds.
  const acquireLock = (fn, guard) => tx(fn, guard, Math.min(deadline(), clock.now() + 5000), clock);
  let heartbeat = start;
  let lastReport = -Infinity;
  try {
    for (;;) {
      check();
      const claim = await slots.step(holder, waiter, { check, clock, tx: acquireLock, report: (line, blockers, allLive, why = '') => {
        const admitted = line.startsWith('GPU admit ');
        // A changed snapshot or failed lookup has no verdict. Retry with the last verified state.
        if (!admitted) {
          ahead = blockers;
          tick();
          pausing = allLive && (why !== 'draining' || blockers.every(item => before.has(item.token)));
          if (pausing) kind = why;
          verifiedAt = clock.now();
        }
        if (admitted || clock.now() - lastReport >= 60000) {
          report(line); lastReport = clock.now();
        }
      } });
      check();
      if (claim) { handedOff = true; return claim; }
      if (clock.now() - heartbeat >= 60000) {
        const names = [...new Set(ahead.map(item => `${item.issue || '(unlabelled)'} (${item.mode})`))];
        const note = pausing && kind === 'draining' ? ' (draining time: jobs admitted before this wait, clock paused)' : '';
        onWait((names.length ? `WAIT behind ${names.join(', ')}` : 'WAIT') + note);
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
  console.error('GPU claim: ' + e.message);
  process.exitCode = process.argv[2] !== 'acquire' ? 1 : e instanceof LockTimeout ? 127 : e instanceof AdmissionTimeout ? 126 : 1;
});
module.exports = { Slots, modeFor, weightFor, claimLabel, transaction, codeOnlyLane, laneForBuild, admit, needsFor, diskFloor, MAX_WAIT_SECONDS };
