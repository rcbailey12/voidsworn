'use strict';
// Issue 3230 (Dec 7 2026): the hourly waiting-work sweep (contrib/opus/tools/stale_work.js, PR 3226) sees GitHub only.
// This writes what the PC is doing to pc_status.json and pushes it to branch pc-status on the private
// rcbailey12/voidsworn-relay-2, where the sweep reads it (contrib/opus/tools/pc_status_check.js). No model calls.
//   node pc_status.js [--root <voidsworn_test>] [--print] [--push]
// It reads only: the GPU queue (queue\), the CPU queue (queue_b\), Codex lane job records (board*\issue-N\status.json),
// board\queue_1202.txt, the newest janitor logs, free RAM and disk, tools_live\current.txt. It deletes nothing.
// The push writes one commit with no parent and moves pc-status to it (force), so the branch stays one small commit;
// the relay-2 retention prune only touches pc-out-* branches. It goes through the PC's relay2-mirror.git with the
// signed-in Git credentials relay_push.ps1 uses. pc_status_task.bat runs it every 10 minutes from tools_live.
// On those runs, also request a waiting-work sweep if GitHub's hourly schedule fell behind.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const { createHash } = require('crypto');

const SCHEMA = 1;
const RELAY2 = 'https://github.com/rcbailey12/voidsworn-relay-2';
const BRANCH = 'pc-status';
const GiB = 2 ** 30;
const MIN = 60e3;
const DAY = 1440 * MIN;
const POLL_GAP = 12 * MIN; // The status task runs every 10 minutes. Do not bridge a missed run.
const iso = ms => (Number.isFinite(ms) && ms > 0 ? new Date(ms).toISOString() : null);
const clip = s => String(s || '').replace(/[\r\n]+/g, ' ').trim().slice(0, 200);
const minutes = ms => Math.round(ms / MIN * 10) / 10;

function stat(p) { try { return fs.statSync(p); } catch { return null; } }
function read(p) {
  try {
    const bytes = fs.readFileSync(p);
    const encoding = bytes[0] === 0xff && bytes[1] === 0xfe ? 'utf16le' : 'utf8';
    return bytes.toString(encoding).replace(/^\uFEFF/, '');
  } catch { return null; }
}
function json(p) { const t = read(p); if (t == null) return null; try { return JSON.parse(t); } catch { return null; } }
function list(dir, re, dirs = false) {
  let names; try { names = fs.readdirSync(dir, { withFileTypes: true }); } catch { return []; }
  return names.filter(e => (dirs ? e.isDirectory() : e.isFile()) && re.test(e.name)).map(e => e.name);
}
function lastLine(p) {
  const t = read(p); if (!t) return null;
  const lines = t.split(/\r?\n/).filter(l => l.trim()); return lines.length ? lines[lines.length - 1] : null;
}

// One queue folder as the watcher and runner_common.ps1 keep it: queue\NAME.bat waits, queue\running\NAME.bat runs,
// queue\logs\NAME.bat.status.json is saved when a job starts and ends, queue\logs\NAME.bat.log grows while it runs.
function readQueue(q, gpu = false) {
  const logs = path.join(q, 'logs');
  const queued = list(q, /\.bat$/i).map(name => ({ name, since: gpu ? null : iso(stat(path.join(q, name))?.mtimeMs) }));
  const running = list(path.join(q, 'running'), /\.bat$/i).map(name => {
    const rec = stat(path.join(logs, name + '.status.json'));
    const log = stat(path.join(logs, name + '.log'));
    return { name, since: iso(rec?.mtimeMs), last_write: iso(Math.max(rec?.mtimeMs || 0, log?.mtimeMs || 0)) };
  });
  const recent = [];
  for (const result of ['done', 'failed']) {
    for (const name of list(path.join(q, result), /\.bat$/i)) {
      const at = stat(path.join(logs, name + '.status.json'))?.mtimeMs || stat(path.join(q, result, name))?.mtimeMs;
      recent.push({ name, result, at: iso(at) });
    }
  }
  recent.sort((a, b) => String(b.at).localeCompare(String(a.at)));
  queued.sort((a, b) => String(a.since).localeCompare(String(b.since)));
  return { exists: !!stat(q), queued, running, recent: recent.slice(0, 10) };
}

// The watcher uses both UTC ISO (Node) and local wall time (PowerShell/cmd).
function logLines(text) {
  return String(text || '').split(/\r?\n/).filter(l => l.trim()).map(line => {
    const stamp = /^\[([^\]]+)\]\s*(.*)$/.exec(line);
    return stamp ? { at: Date.parse(stamp[1].replace(/^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s+/i, '')), text: stamp[2] }
      : { at: NaN, text: line.trim() };
  });
}

function admissionLog(text, now) {
  const jobs = new Map();
  for (const row of logLines(text)) {
    const m = /^GPU (hold|admit) (.+?)(?: \((shared|solo|staged)\))?:\s*(.*)$/i.exec(row.text);
    if (!m || !Number.isFinite(row.at) || row.at > now) continue;
    const key = (m[2] + (/\.bat$/i.test(m[2]) ? '' : '.bat')).toLowerCase();
    if (!jobs.has(key)) jobs.set(key, []);
    jobs.get(key).push({ ...row, action: m[1].toLowerCase(), mode: m[3], why: m[4] });
  }
  for (const rows of jobs.values()) rows.sort((a, b) => a.at - b.at);
  return jobs;
}

function inside(root, target) {
  const rel = path.relative(root, target);
  return !!rel && !path.isAbsolute(rel) && rel !== '..' && !rel.startsWith('..' + path.sep);
}

// Read the wrapper, never execute it or expand cmd variables. Accept only literal paths under this PC root.
function jobHome(root, source) {
  for (const m of source.matchAll(/^[ \t]*@?call[ \t]+(?:"([^"%]+\.bat)"|([^ \t"%&|<>]+\.bat))(?=[ \t\r\n]|$)/gim)) {
    const target = (m[1] || m[2]).replace(/\\/g, path.sep);
    for (const base of [path.join(root, 'build'), root]) {
      const dir = path.dirname(path.resolve(base, target));
      if (!inside(root, dir)) continue;
      try {
        const actual = fs.realpathSync(dir);
        if (inside(fs.realpathSync(root), actual)) return actual;
      } catch { /* The target may not have been staged yet. */ }
    }
  }
  return null;
}

function progressFiles(root, source) {
  const home = jobHome(root, source);
  if (!home) return { wraps: [], pilot: [] };
  const wraps = list(home, /^out_/i, true).map(name => path.join(home, name, 'status.txt'));
  const pilot = [];
  // Pilot entry bats may be under src or a pinned checkout's tools/pc/jobs.
  for (let dir = home; inside(root, dir); dir = path.dirname(dir)) {
    const out = path.join(dir, 'pc-out');
    if (!fs.lstatSync(out, { throwIfNoEntry: false })?.isDirectory()) continue;
    pilot.push(path.join(out, 'result.txt'));
    for (const hull of list(out, /./, true)) pilot.push(path.join(out, hull, 'ship_job_result.txt'));
    for (const name of list(path.join(out, 'ship_jobs'), /_result\.txt$/i)) pilot.push(path.join(out, 'ship_jobs', name));
    break;
  }
  return { wraps, pilot };
}

function lastProgress(file) {
  const row = logLines(read(file)).at(-1);
  return row && { at: Number.isFinite(row.at) ? row.at : stat(file)?.mtimeMs, text: row.text };
}

function gpuProgress(root, source, start, now) {
  const { wraps, pilot } = progressFiles(root, source);
  const stamp = file => /^out_(\d{8}_\d{6})/i.exec(path.basename(path.dirname(file)))?.[1];
  const wrap = wraps.sort((a, b) => (stamp(a) && stamp(b) ? stamp(b).localeCompare(stamp(a)) : 0) ||
    (stat(path.dirname(b))?.birthtimeMs || 0) - (stat(path.dirname(a))?.birthtimeMs || 0))[0];
  const rows = [...(wrap ? [wrap] : []), ...pilot].map(lastProgress)
    .filter(r => r && r.at >= start - 2000 && r.at <= now);
  return rows.sort((a, b) => b.at - a.at)[0] || null;
}

function failureReason(evidence) {
  // A step name can contain "idle". Read the reason after the step, before the common (ceiling N s) suffix.
  const stop = /\b(?:TIMEOUT|STOPPING)[ \t]+(?:[^\r\n]*?:[ \t]+)?(FATAL\b|(?:IDLE|SOLO CAP|STALLED)(?= (?:after|at)\b|$))/im.exec(evidence);
  if (stop) return stop[1].toLowerCase().replace(' ', '_');
  if (/^\s*CEILING\s*$|\b(?:TIMEOUT|STOPPING)\b[^\r\n]*\bCEILING\b|^\s*(?:reason:\s*)?CEILING (?:at|after)\b/im.test(evidence)) return 'ceiling';
  if (/^\s*(?:stopped|cancelled|canceled|killed)\b|\breboot_orphan\b|interrupted: no live job process|\b(?:stopped|killed) by (?:the |an? )?(?:operator|board|user)\b/im.test(evidence)) return 'stopped';
  if (/\b(?:failed_preflight|preflight_timeout)\b|(?:failed|refused)[^\r\n]*\bpreflight\b|\bpreflight\b[^\r\n]*(?:failed|refused)|FAILED: (?:no watchdog|no tools_live|tools hashcheck)/i.test(evidence)) return 'failed_preflight';
  if (/\bfailed_check\b|\bunverified\b|(?:checks?|smoke|hashcheck|stale (?:code|pin)|pin mismatch).*\b(?:failed|not green|mismatch)\b|\b(?:failed|refused)\b.*\b(?:checks?|stale (?:code|pin)|pin mismatch)\b|^\s*(?:stale (?:code|pin)|pin mismatch)\b/im.test(evidence)) return 'failed_check';
  return 'other';
}

// A timed claim is paired with its release, or the terminal record if still held.
// Old watchdog stdout has no acquire timestamp. For a ceiling it gives an explicit elapsed time
// after admission, which is a lower bound for the hold. Do not count the time spent waiting for it.
function claimEvidence(lines, claims, stream) {
  let current = null;
  let wait = null;
  let heartbeats = 0;
  const timing = /(?:^|[^a-z])(?:frame[-_ ]?time|timing|stageclock|ft)(?:[^a-z]|$)/i;
  let waitingMs = 0;
  let observedWait = false;
  for (const row of lines) {
    // run_timeout.ps1 writes 'GPU: acquired <mode> claim <token>' (Artoo on PR 3251); the word 'claim' is not the token.
    const m = /^GPU:\s+(acquired|released)\s+(shared|solo)\s+(?:claim\s+)?([\w-]+)\b/i.exec(row.text);
    const waiting = /^GPU:\s+waiting for solo claim\b/i.test(row.text);
    if (waiting) { wait = row; heartbeats = 0; }
    if (wait && /^GPU:\s+still waiting for solo claim\b/.test(row.text)) heartbeats++;
    if (m && m[1] === 'acquired') {
      current = claims.get(m[3]) || { at: NaN, release: NaN, lower: 0, timingWait: null };
      if (Number.isFinite(row.at)) current.at = row.at;
      if (wait && m[2] === 'solo' && timing.test(stream)) {
        const measured = Number.isFinite(row.at) && row.at >= wait.at ? row.at - wait.at : heartbeats ? heartbeats * MIN : null;
        if (measured != null) current.timingWait = Math.max(current.timingWait ?? 0, measured);
      }
      wait = null;
      claims.set(m[3], current);
    } else if (m && m[1] === 'released') {
      const claim = claims.get(m[3]);
      if (claim) {
        claim.released = true;
        if (Number.isFinite(row.at)) claim.release = row.at;
      }
      current = null; wait = null;
    } else if (current) {
      const cap = /^run_timeout:\s+(?:TIMEOUT|STOPPING)\b.*\bCEILING (?:after|at) ([\d.]+) s\b/i.exec(row.text);
      if (cap) current.lower = Math.max(current.lower, Number(cap[1]) * 1000);
    } else if (wait && /^(?:GPU:\s+admission failed|finished, exit|interrupted:)/i.test(row.text)) {
      if (timing.test(stream) && (Number.isFinite(row.at) && row.at >= wait.at || heartbeats)) {
        waitingMs += Number.isFinite(row.at) && row.at >= wait.at ? row.at - wait.at : heartbeats * MIN;
        observedWait = true;
      }
      wait = null;
    }
  }
  return observedWait ? waitingMs : null;
}

function attemptOutput(root, source, start, end) {
  const { wraps, pilot } = progressFiles(root, source);
  const files = [];
  for (const file of wraps) {
    const text = read(file);
    const opened = logLines(text).find(r => /^job start\b/i.test(r.text))?.at;
    const wrote = stat(file)?.mtimeMs;
    if (!(opened >= start - 2000 && opened <= end + 2000) && !(wrote >= start && wrote <= end + 2000)) continue;
    if (Number.isFinite(opened) && (opened < start - 2000 || opened > end + 2000)) continue;
    files.push({ file, text });
    for (const name of list(path.dirname(file), /^(?!status\.txt$).*\.(?:log|txt)$/i)) {
      const p = path.join(path.dirname(file), name);
      const at = stat(p)?.mtimeMs;
      if (at >= start && at <= end + 2000) {
        const body = read(p);
        if (/^(?:GPU:|run_timeout:|FAILED:)/m.test(body || '')) files.push({ file: p, text: body });
      }
    }
  }
  for (const file of pilot) {
    const at = stat(file)?.mtimeMs;
    if (at >= start && at <= end + 2000) files.push({ file, text: read(file) });
  }
  return files;
}

function readGpuAttempts(root, q, events, now, after) {
  const dir = path.join(q, 'logs');
  const attempts = [];
  const archived = new Map();
  for (const folder of ['done', 'failed', 'stopped']) {
    for (const file of list(path.join(q, folder), /\.bat$/i)) {
      const name = file.replace(/\.interrupted-[a-f0-9]{32}(?=\.bat$)/i, '');
      if (!archived.has(name)) archived.set(name, { file: path.join(q, folder, file), folder });
    }
  }
  const names = new Set([...archived.keys(), ...list(dir, /\.bat\.status\.json$/i).map(n => n.slice(0, -12)),
    ...list(dir, /\.bat\.log$/i).filter(n => stat(path.join(dir, n))?.mtimeMs >= after).map(n => n.slice(0, -4))]);
  for (const name of names) {
    const record = path.join(dir, name + '.status.json');
    const log = path.join(dir, name + '.log');
    const savedAt = stat(record)?.mtimeMs;
    const logAt = stat(log)?.mtimeMs;
    if (!(Math.max(savedAt || 0, logAt || 0) >= after)) continue;
    const state = json(record);
    const rows = logLines(read(log));
    const terminals = [];
    let start = NaN;
    let from = 0;
    for (let i = 0; i < rows.length; i++) {
      const { at, text } = rows[i];
      if (Number.isFinite(at) && /^started(?:,|\b)/i.test(text)) start = at;
      const end = /^(?:finished, exit (-?\d+)|interrupted: no live job process); moved running\/.+? to (.+)$/i.exec(text);
      if (!end || !Number.isFinite(at)) continue;
      terminals.push({ at, start, rows: rows.slice(from, i + 1), exit: end[1] == null ? null : Number(end[1]),
        outcome: end[2].startsWith('done/') ? 'done' : 'failed' });
      start = NaN; from = i + 1;
    }
    const terminal = ['done', 'failed', 'stopped', 'killed', 'timed_out'].includes(state?.status);
    const ended = Date.parse(state?.finished_at || state?.finished || '') || savedAt;
    if (terminal && Number.isFinite(ended) && (!terminals.length || Number.isFinite(start) || ended - terminals.at(-1).at > MIN)) {
      terminals.push({ at: ended, start, rows: rows.slice(from), exit: state.exit, outcome: state.status === 'done' ? 'done' : 'failed' });
    }
    for (const [index, t] of terminals.entries()) {
      if (t.at < after || t.at > now) continue;
      const archive = archived.get(name);
      const source = read(path.join(q, 'running', name)) || read(path.join(q, name)) || (archive && read(archive.file)) || '';
      const mode = /^\s*rem PC_GPU_QUEUE=(shared|solo|staged)\b/im.exec(source)?.[1]?.toLowerCase();
      const last = index === terminals.length - 1 && terminal;
      const prevEnd = terminals[index - 1]?.at || -Infinity;
      const admits = (events.get(name.toLowerCase()) || []).filter(r => r.action === 'admit' && r.at > prevEnd && r.at <= t.at &&
        (!Number.isFinite(t.start) || r.at <= t.start && t.start - r.at <= MIN));
      const admitted = admits.at(-1);
      const startAt = Number.isFinite(t.start) ? t.start : admitted?.at;
      const outputs = Number.isFinite(startAt) ? attemptOutput(root, source, startAt, t.at) : [];
      const evidence = [last ? state.failure_kind : '', last ? state.reason : '', last && state.status !== 'failed' ? state.status : '',
        ...t.rows.map(r => r.text), ...outputs.map(f => f.text)].join('\n');
      const reason = failureReason(evidence);
      const failed = t.outcome !== 'done';
      const claims = new Map();
      const rejectedWait = [claimEvidence(t.rows, claims, name + ' ' + source)];
      for (const output of outputs) rejectedWait.push(claimEvidence(logLines(output.text), claims, path.basename(output.file)));
      const held = [...claims.values()].map(c => Number.isFinite(c.at) && c.at <= t.at && (!c.released || Number.isFinite(c.release))
        ? Math.max(0, Math.min(Number.isFinite(c.release) ? c.release : t.at, t.at) - c.at)
        : c.lower || null);
      const bookingLine = /booking=(?:released|release-failed|held)\b/.test(evidence);
      // A shared/solo dispatch reserves the GPU before the bat starts. That booking already covers its nested steps.
      const whole = admitted && (admitted.mode === 'solo' || admitted.mode === 'shared') && mode !== 'staged' ? t.at - admitted.at : null;
      const measured = held.filter(ms => ms != null);
      const known = whole != null || measured.length || (mode === 'staged' && !claims.size && !bookingLine && reason === 'failed_preflight');
      const heldMs = whole ?? measured.reduce((sum, ms) => sum + ms, 0);
      const partial = whole == null && [...claims.values()].some(c => !Number.isFinite(c.at) || (c.released && !Number.isFinite(c.release)));
      const timing = [...rejectedWait, ...[...claims.values()].map(c => c.timingWait)].filter(ms => ms != null);
      attempts.push({ name, at: t.at, failed, reason, held_ms: known ? heldMs : null, partial,
        capture: !failed && (mode || claims.size) && /(?:capture|look|clip|render|pilot|frametime|_ft_|stageclock)/i.test(name + '\n' + source + '\n' + evidence) &&
          (claims.size > 0 || bookingLine || whole != null),
        timing_ms: timing.length ? timing.reduce((sum, ms) => sum + ms, 0) : null });
    }
  }
  return attempts;
}

function readGpuGo(root) {
  const p = path.join(root, 'gpu_go.txt');
  const text = read(p);
  if (text == null) return { state: 'missing', text: '', since: null };
  const first = clip(text.split(/\r?\n/)[0]);
  const cleared = /^GPU cleared(?:\s*:.*)?$/i.test(first);
  // text stays in this private file; the public sweep shows code only (Artoo on PR 3231).
  return { state: cleared ? 'cleared' : 'paused', code: cleared ? '' : /paused by the Board/i.test(first) ? 'board_pause' : 'not_cleared',
    text: first, since: iso(stat(p)?.mtimeMs) };
}

// gpu_slots.js diskEvidence writes 'DISK_HOLD ' + JSON.stringify(result). '\bdisk\b' never matches
// inside DISK_HOLD (the underscore is a word character), so read the structured form first (issue 3768).
function diskHold(why) {
  const m = /^\s*DISK_HOLD\b\s*(.*)$/.exec(String(why || ''));
  if (!m) return null;
  let r = null;
  try { r = JSON.parse(m[1]); } catch { /* Older free-text DISK_HOLD lines carry no record. */ }
  if (!r || typeof r !== 'object' || Array.isArray(r)) return null;
  const gib = v => Number.isSafeInteger(v) && v >= 0 ? Math.round(v / GiB * 10) / 10 : null;
  return { ask_gib: gib(r.need), required_gib: gib(r.required), free_gib: gib(r.free) };
}

// Which host resources a hold line names as short. The slot line from gpu_slots.js prints every resource with its
// numbers and then the ones that failed ("...; C: 81 GiB free, need > 42; RAM"), so read only that tail there
// (issue 3927: every RAM hold read as a mixed GPU slot hold, and the sweep could not count RAM waits).
function resourcesFor(why) {
  if (/^\s*DISK_HOLD\b/.test(why)) return ['disk'];
  const slot = /\bC: [^;]*\bneed > [^;]*;\s*([^;]*)$/.exec(why);
  const named = slot ? slot[1] : why;
  return [/\bVRAM\b/.test(named) && 'vram', /(?:^|[^V])\bRAM\b/.test(named) && 'ram', /\bdisk\b|\bC: /i.test(named) && 'disk'].filter(Boolean);
}

function gateFor(why) {
  if (/^\s*DISK_HOLD\b/.test(why)) return 'disk';
  if (/\bgpu_go\.txt\b|board pause|not cleared/i.test(why)) return 'pause';
  // A job stop_run parked waits for an explicit resume, like a held bat; it is not a resource wait.
  if (/\b(?:open pick|pending pick|waiting (?:on|for) (?:Ryan|a pick))\b|\bheld_|\bparked by stop_run\b/i.test(why)) return 'hold';
  if (/\b(?:checks?|pin)\b[^;]*\b(?:stale|not green|not run|pending|failed|red|mismatch)\b|waiting (?:on|for) [^;]*checks|\bstale (?:code|head|pin)\b/i.test(why)) return 'checks';
  if (/\b(?:dead|orphan(?:ed)?|stale)\b.*\b(?:lease|slot)\b|\blease\b.*\b(?:dead|orphan(?:ed)?|stale)\b/i.test(why)) return 'dead_slot_lease';
  if (/\b(?:lock|claim snapshot changed)\b/i.test(why)) return 'lock';
  if (/\bsolo\b|timing window/i.test(why)) return 'solo';
  if (/\bwarm (?:slot|checkout)|waiting to run serially/i.test(why)) return 'warm_slots';
  const res = resourcesFor(why);
  if (res.length === 1) return res[0];
  if (/\b(?:RAM|VRAM|disk|reservation|GPU step)\b/i.test(why)) return 'gpu_slot';
  return null;
}

// Read only the exact pin's newest checks.yml attempt and confirm it is still the branch head.
// An unreadable GitHub connection is unknown, never a green result. Bound work on the status task.
function pinChecks(run = execFileSync) {
  const cache = new Map();
  const deadline = Date.now() + 18e3;
  const get = endpoint => {
    const timeout = Math.min(3000, deadline - Date.now());
    if (timeout <= 0) throw new Error('checks lookup budget used');
    return JSON.parse(run('gh', ['api', 'repos/rcbailey12/voidsworn/' + endpoint], {
      timeout, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, GH_PROMPT_DISABLED: '1' },
    }));
  };
  return pin => {
    if (!/^[0-9a-f]{40}$/i.test(pin || '')) return null;
    if (cache.has(pin)) return cache.get(pin);
    let verdict = null;
    try {
      const runs = get('actions/workflows/checks.yml/runs?head_sha=' + pin + '&per_page=10').workflow_runs;
      const latest = runs.filter(w => w.head_sha === pin && w.path === '.github/workflows/checks.yml')
        .sort((a, b) => b.run_number - a.run_number || b.run_attempt - a.run_attempt)[0];
      if (!latest || latest.status !== 'completed' || latest.conclusion !== 'success') verdict = 'checks';
      else if (latest.head_branch && Number.isSafeInteger(latest.id) && Number.isSafeInteger(latest.run_attempt)) {
        const head = get('commits/' + encodeURIComponent(latest.head_branch)).sha;
        if (head !== pin) verdict = 'checks';
        else {
          const { jobs } = get('actions/runs/' + latest.id + '/attempts/' + latest.run_attempt + '/jobs?per_page=100');
          verdict = jobs.some(j => j.name === 'All checks' && j.head_sha === pin && j.status === 'completed' && j.conclusion === 'success')
            ? 'green' : 'checks';
        }
      }
    } catch { /* No credentials, network or response. */ }
    cache.set(pin, verdict);
    return verdict;
  };
}

function waitingJobs(root, q, go, queued, running, events, previous, now, lookup) {
  const held = new Map();
  for (const dir of [...list(q, /^held_/i, true).map(d => path.join(q, d)), path.join(root, 'queue_hold')]) {
    for (const name of list(dir, /\.bat$/i)) held.set(name.toLowerCase(), name);
  }
  const jobs = new Map(queued.map(j => [j.name.toLowerCase(), j.name]));
  for (const [key, name] of held) if (!jobs.has(key)) jobs.set(key, name);
  const active = new Map(running.filter(j => j.gpu_waiting).map(j => [j.name.toLowerCase(), j]));
  for (const [key, j] of active) if (!jobs.has(key)) jobs.set(key, j.name);
  const warm = json(path.join(q, 'logs', 'gpu_warm_wait.json'))?.keys;
  const old = new Map((previous?.gpu?.waiting || []).map(j => [j.name.toLowerCase(), j]));
  const waits = [];
  // The oldest watcher event is not necessarily the gate that can cause an alarm now.
  // Check actively blocked jobs first when the network lookup budget is tight.
  const focus = key => (events.get(key) || []).at(-1)?.at || 0;
  for (const [key, name] of [...jobs].sort((a, b) => focus(b[0]) - focus(a[0]))) {
    const live = active.get(key);
    const rec = path.join(q, 'logs', name + '.status.json');
    const state = json(rec);
    const attempt = live ? Number(state?.attempt || 1) : state?.status === 'queued' ? Number(state.attempt || 0) + 1 : 1;
    const retry = live ? Date.parse(live.since) : state?.status === 'queued' ? stat(rec)?.mtimeMs : null;
    const source = read(live ? path.join(q, 'running', name) : path.join(q, name)) || '';
    const fingerprint = createHash('sha256').update(source).digest('hex');
    const before = old.get(key);
    const same = before?.attempt === attempt && before.fingerprint === fingerprint && before.running === !!live;
    const replaced = before && !same && Date.parse(previous.generated_at);
    const rows = (events.get(key) || []).filter(r => r.at >= Math.max(retry || 0, replaced || 0));
    const lastAdmit = rows.findLastIndex(r => r.action === 'admit');
    const seen = rows.slice(lastAdmit + 1).filter(r => r.action === 'hold');
    const latest = seen.at(-1);
    const current = latest && now - latest.at <= POLL_GAP ? latest : null;
    const receipt = Array.isArray(warm) ? warm.filter(k => typeof k === 'string' && k.split('|')[1]?.toLowerCase() === key) : [];
    const pick = /^\s*rem\s+(?:PC_GPU_HOLD[ =]|(?:open|pending) pick\b)/im.test(source);
    const warmGate = receipt.some(k => k.startsWith('queue-wait|'))
      ? receipt.some(k => gateFor(k) === 'dead_slot_lease') ? 'dead_slot_lease' : 'hold'
      : receipt.some(k => k.startsWith('busy|')) ? 'warm_slots' : null;
    let gate = held.has(key) || pick ? 'hold' : go.state !== 'cleared' ? 'pause'
      : (current && gateFor(current.why)) || warmGate || null;
    const pin = /^[ \t]*@?call[ \t]+(?:"[^"]+"|\S+)[ \t]+"?([0-9a-f]{40})\b/im.exec(source)?.[1]?.toLowerCase() ||
      /\b[0-9a-f]{40}\b/i.exec(source)?.[0]?.toLowerCase() || /(?:^|_)([0-9a-f]{8})(?=_|\.bat$)/i.exec(name)?.[1]?.toLowerCase();
    const checksGreen = pin && seen.findLast(r => /\bchecks?\b.*(?:green|success|pending|fail|red)/i.test(r.why) &&
      r.why.toLowerCase().includes(pin));
    const checked = gate === 'hold' || gate === 'pause' ? null : lookup?.(pin);
    // A live gate stays the current reason; the pin's checks only fill an empty gate and are
    // reported on their own either way (issue 3768).
    if (checked === 'checks' && !gate) gate = 'checks';
    const pin_checks = checked === 'green' ? 'green' : checked === 'checks' ? 'not_green' : 'unknown';
    const disk = gate === 'disk' && current ? diskHold(current.why) : null;
    // A hold short on more than one resource keeps gate gpu_slot; the list lets the sweep count it under each.
    const resources = current && ['ram', 'vram', 'disk', 'gpu_slot'].includes(gate) ? resourcesFor(current.why) : [];
    const waits_on = gate === 'solo' || gate === 'checks' || gate === 'hold' ? gate : gate ? 'gpu' : null;
    // A queued bat's mtime survives copies, moves and requeues. The first watcher event after
    // the last admission (or our first observation) is only a lower bound on enqueue age.
    const since = same ? before.since : iso(seen[0]?.at ?? now);
    let gateAt = current && gateFor(current.why) === gate ? current.at : now;
    if (gateAt !== now) {
      for (let i = seen.length - 2; i >= 0 && gateFor(seen[i].why) === gate && gateAt - seen[i].at <= POLL_GAP; i--) gateAt = seen[i].at;
    }
    const changes = same ? [...(before.gate_changes || [])] : [];
    const noteGate = (next, at) => {
      if (!changes.length || changes.at(-1).gate !== next) changes.push({ gate: next, at: iso(Math.max(at, Date.parse(since))) });
    };
    // Keep intervening watcher gate changes, even if two occurred between status samples.
    if (current && gateFor(current.why) === gate) {
      const lastPoll = same ? Date.parse(previous.generated_at) : -Infinity;
      for (const row of seen.filter(r => r.at > lastPoll)) noteGate(gateFor(row.why), row.at);
    }
    noteGate(gate, Math.max(gateAt, Date.parse(changes.at(-1)?.at || '') || 0));
    // An observed slot hold does not by itself prove a pin passed checks. Only use explicit
    // green evidence for this pin and attempt, with a current, positively named GPU gate.
    const gpuReady = /^\s*rem PC_GPU_QUEUE=(?:shared|solo|staged)\b/im.test(source) && !/^\s*set\s+"?OJ_SLOT_KIND=cpu\b/im.test(source)
      && (checked === 'green' || (checked == null && !!checksGreen && now - checksGreen.at <= POLL_GAP &&
        /\b(?:green|success)\b/i.test(checksGreen.why) && gateFor(checksGreen.why) !== 'checks'));
    waits.push({ name, since, attempt, fingerprint, gate, waits_on, pin_checks, ...(disk ? { disk } : {}),
      ...(resources.length ? { resources } : {}),
      wait_since: gate ? changes.at(-1).at : null, running: !!live,
      gate_changes: changes, idle_eligible: !!(current && gpuReady && ['solo', 'warm_slots', 'lock', 'dead_slot_lease', 'gpu_slot'].includes(gate)) });
  }
  return waits.sort((a, b) => a.since.localeCompare(b.since) || a.name.localeCompare(b.name));
}

function sampleLoad(run = execFileSync) {
  const query = (exe, args, timeout = 5000) => {
    try { return run(exe, args, { encoding: 'utf8', windowsHide: true, timeout, stdio: ['ignore', 'pipe', 'pipe'] }).trim(); }
    catch { return ''; }
  };
  const gpu = query('nvidia-smi', ['--query-gpu=name,utilization.gpu,memory.used,memory.total', '--format=csv,noheader,nounits'])
    .split(/\r?\n/).filter(Boolean).map(row => row.split(',').map(s => s.trim()));
  const card = gpu.find(row => /\bRTX 5080\b/i.test(row[0])) || (gpu.length === 1 ? gpu[0] : []);
  const cpu = query('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
    "([Math]::Min(100, (Get-Counter '\\Processor(_Total)\\% Processor Time' -ErrorAction Stop).CounterSamples[0].CookedValue)).ToString('0.0', [Globalization.CultureInfo]::InvariantCulture)"], 12000);
  const number = (v, max = Infinity) => /^\d+(?:\.\d+)?$/.test(v || '') && Number(v) <= max ? Number(v) : null;
  return { gpu_pct: number(card[1], 100), vram_mib: number(card[2]), vram_total_mib: number(card[3]), cpu_pct: number(cpu, 100) };
}

function idleAlarm(samples) {
  const latest = samples.at(-1);
  const low = s => typeof s?.gpu_pct === 'number' && s.gpu_pct >= 0 && s.gpu_pct < 50;
  if (!low(latest)) return null;
  const gates = new Map();
  let checks = 0;
  for (const wait of latest.ready) {
    let first = Date.parse(latest.at);
    let n = 1;
    for (let i = samples.length - 2; i >= 0; i--) {
      const s = samples[i];
      const at = Date.parse(s.at);
      if (!low(s) || !Number.isFinite(at) || first - at > POLL_GAP || first <= at ||
          !s.ready?.some(w => w.key === wait.key)) break;
      first = at; n++;
    }
    const elapsed = Date.parse(latest.at) - first;
    if (n >= 3 && elapsed >= 20 * MIN) {
      gates.set(wait.gate, Math.max(elapsed, gates.get(wait.gate) || 0));
      checks = Math.max(checks, n);
    }
  }
  // Point readings, one per check: a render can run between them, so this is "low in N checks", not measured idle (Artoo, PR 3251).
  return gates.size ? { minutes: minutes(Math.max(...gates.values())), checks, gates: [...gates.keys()] } : null;
}

function readGpu(root, now, previous, load, rollout, lookup) {
  const q = path.join(root, 'queue');
  const go = readGpuGo(root);
  const queue = readQueue(q, true);
  const text = read(path.join(q, 'logs', 'gpu_admission.log'));
  const events = admissionLog(text, now);
  const running = queue.running.map(j => {
    const start = Date.parse(j.since || '');
    const progress = gpuProgress(root, read(path.join(q, 'running', j.name)) || '', start, now);
    const active = (events.get(j.name.toLowerCase()) || []).at(-1);
    const stalled = !!progress && now - Math.max(progress.at, active?.at || 0) > 30 * MIN;
    // A staged batch is only GPU-ready during a positively identified GPU step, never during checkout/import.
    const gpu_waiting = active?.action === 'hold' && !!progress && active.at >= progress.at &&
      now - active.at <= POLL_GAP && /^step .+ start gpu=(?:shared|solo)\b/i.test(progress.text);
    return { ...j, last_progress: iso(progress?.at), last_admission_at: iso(active?.at), stalled, gpu_waiting };
  });
  const waiting = waitingJobs(root, q, go, queue.queued, running, events, previous, now, lookup);
  const queued = waiting.filter(j => queue.queued.some(qj => qj.name === j.name));
  const ready = waiting.filter(j => j.idle_eligible).map(j => ({ gate: j.gate,
    key: JSON.stringify([j.name, j.attempt, j.fingerprint, j.gate, j.wait_since]) }));
  const samples = [...(previous?.gpu?.samples || []).filter(s => Date.parse(s.at) < now), { at: iso(now), ...load, ready }].slice(-6);

  const change = Date.parse(rollout || previous?.gpu?.comparison_3249?.rollout_at || '');
  const after = Number.isFinite(change) && change <= now;
  const savedBefore = after && Date.parse(previous?.gpu?.comparison_3249?.rollout_at) === change && previous.gpu.comparison_3249.before;
  const attempts = readGpuAttempts(root, q, events, now, after && !savedBefore ? Math.min(change - DAY, now - DAY) : now - DAY);
  const lost = attempts.filter(a => a.failed && a.at >= now - DAY).sort((a, b) => (b.held_ms ?? -1) - (a.held_ms ?? -1));
  const metrics = (from, to) => {
    const rows = attempts.filter(a => a.at >= from && a.at < to);
    const waits = rows.filter(a => a.timing_ms != null);
    return { capture_count: rows.filter(a => a.capture).length, failed_count: rows.filter(a => a.failed).length,
      timing_wait_minutes: waits.length ? minutes(waits.reduce((sum, a) => sum + a.timing_ms, 0)) : null,
      window_minutes: minutes(to - from) };
  };
  return { go, ...queue, queued, running, waiting, last_admission: clip(text?.trimEnd().split(/\r?\n/).at(-1)),
    samples, idle_alarm: idleAlarm(samples),
    lost_24h: { total_minutes: minutes(lost.reduce((sum, a) => sum + (a.held_ms || 0), 0)),
      jobs: lost.map(a => ({ name: a.name, at: iso(a.at), minutes: a.held_ms == null ? null : minutes(a.held_ms),
        lower_bound: a.partial, reason: a.reason })) },
    comparison_3249: { rollout_at: iso(change), before: savedBefore || (after ? metrics(change - DAY, change) : metrics(now - DAY, now + 1)),
      after: after ? metrics(Math.max(change, now - DAY), now + 1) : null } };
}

// Codex lanes (queue_1202.ps1): lane A works in board\, lane X in board_x\. A running job keeps issue-N\status.json.
function readCodex(root) {
  const facts = json(path.join(__dirname, 'facts.json')) || {};
  const ids = String(facts.lanes?.ids || 'ABCDEFGHIJKL');
  const lanes = [];
  for (const id of ids) {
    const board = path.join(root, id === 'A' ? 'board' : 'board_' + id.toLowerCase());
    let dirs = []; try { dirs = fs.readdirSync(board, { withFileTypes: true }).filter(e => e.isDirectory() && /^issue-\d+$/.test(e.name)); } catch { continue; }
    for (const d of dirs) {
      const p = path.join(board, d.name, 'status.json');
      const s = json(p);
      if (!s || s.status !== 'running') continue;
      let newest = stat(p)?.mtimeMs || 0;
      for (const f of list(path.join(board, d.name), /./)) newest = Math.max(newest, stat(path.join(board, d.name, f))?.mtimeMs || 0);
      lanes.push({ lane: id, issue: Number(d.name.slice(6)), status: s.status, since: iso(Date.parse(s.started || s.started_at || '') || stat(p)?.mtimeMs), last_write: iso(newest) });
    }
  }
  const rows = (read(path.join(root, 'board', 'queue_1202.txt')) || '').split(/\r?\n/)
    .map(l => l.trim()).filter(l => /^[1-9]\d*\s+[1-9]\d*\s+gpt-/.test(l));
  const cap = Number((read(path.join(root, 'board', 'queue_max_lanes.txt')) || '').split(/\r?\n/)[0]) || null;
  const lastDispatch = lastLine(path.join(root, 'board', 'lane_dispatch_1201.txt'));
  // The queue file keeps rows already started; the dispatcher's log says which. Report rows not yet started.
  const log = read(path.join(root, 'board', 'lane_dispatch_1201.txt')) || '';
  const started = new Set([...log.matchAll(/^\S+Z (?:STARTED|REFUSED) (\d+) r(\d+) /gm)].map(m => `${m[1]}/${m[2]}`));
  const waiting = rows.map(l => l.split(/\s+/)).filter(([n, r]) => !started.has(`${n}/${r}`)).map(([n, r, m]) => `${n} r${r} ${m}`);
  return { lanes, queue_rows: rows.length, waiting_rows: waiting.slice(0, 20), waiting_count: waiting.length, max_lanes: cap, last_dispatch: clip(lastDispatch) };
}

// janitor.ps1 gives each run its own janitor_<stamp>-<guid>.txt; the first line is "janitor <mode> at <ISO time>" and the
// finally block ends it with "janitor exited with code N". A run is: skipped (a skip line, with a fixed reason code),
// failed ("janitor stopped:", "finalization failed" or a non-zero exit), ran (exit 0 or "all done"), running (no end yet,
// written in the last hour) or incomplete (no end and quiet: killed or the PC went off). Artoo on PR 3231: only a clean
// end counts as a run. The raw skip line stays in this private file; the public sweep shows reason_code only.
const SKIP_CODES = [[/outside the nightly window/i, 'nightly_window'], [/already meets target/i, 'at_target'],
  [/allowance already used/i, 'allowance_used'], [/during the PC pause/i, 'pc_pause'], [/lock in use/i, 'lock_in_use']];
function skipCode(line) { for (const [re, code] of SKIP_CODES) if (re.test(line)) return code; return 'other'; }
function readJanitor(root, keep = 8, now = Date.now()) {
  const files = list(root, /^janitor_\d{8}-\d{4}-[0-9a-f]{32}\.txt$/i)
    .map(name => ({ name, mtime: stat(path.join(root, name))?.mtimeMs || 0 }))
    .sort((a, b) => b.mtime - a.mtime).slice(0, keep);
  return files.map(({ name, mtime }) => {
    const lines = (read(path.join(root, name)) || '').split(/\r?\n/);
    const head = /^janitor (.+?) at (\S+)/.exec(lines[0] || '');
    const skip = lines.find(l => /^janitor skipped|^janitor lock in use/.test(l));
    const exit = lines.map(l => /^janitor exited with code (-?\d+)/.exec(l)).filter(Boolean).pop();
    const failed = lines.some(l => /^janitor stopped:|^janitor finalization failed/.test(l)) || (exit && exit[1] !== '0');
    const done = (exit && exit[1] === '0') || lines.includes('all done');
    const freed = lines.map(l => /^space freed: (\d+) bytes/.exec(l)).filter(Boolean).pop();
    const result = failed ? 'failed' : skip ? 'skipped' : done ? 'ran' : now - mtime < 3600e3 ? 'running' : 'incomplete';
    return { at: head ? head[2] : iso(mtime), mode: head ? head[1] : 'unknown', result,
      reason_code: skip ? skipCode(skip) : failed ? 'stopped' : '', reason: skip ? clip(skip) : '',
      freed_gb: freed ? Math.round(Number(freed[1]) / GiB * 10) / 10 : null, last_write: iso(mtime) };
  });
}

function diskFreeGb(root) {
  try { const s = fs.statfsSync(root); return Math.round(s.bavail * s.bsize / GiB * 10) / 10; } catch { return null; }
}

function collect(root, now = Date.now(), { load, rollout, lookup } = {}) {
  return {
    schema: SCHEMA,
    generated_at: new Date(now).toISOString(),
    tools_version: clip((read(path.join(root, 'tools_live', 'current.txt')) || '').trim()) || null,
    ram_free_gb: Math.round(os.freemem() / GiB * 10) / 10,
    disk_free_gb: diskFreeGb(root),
    gpu: readGpu(root, now, json(path.join(root, 'pc_status.json')), load || sampleLoad(), rollout, lookup),
    cpu: readQueue(path.join(root, 'queue_b')),
    codex: readCodex(root),
    janitor: { runs: readJanitor(root, 8, now) },
  };
}

// One orphan commit holding pc_status.json, pushed with force to pc-status. The mirror is a bare repo the PC already has.
function push(status, { mirror, remote = RELAY2, git = 'git' }) {
  const run = (args, input) => execFileSync(git, ['--git-dir', mirror, ...args],
    { input, encoding: 'utf8', windowsHide: true, env: { ...process.env, GIT_TERMINAL_PROMPT: '0', GCM_INTERACTIVE: 'never' } }).trim();
  const blob = run(['hash-object', '-w', '--stdin'], JSON.stringify(status, null, 2) + '\n');
  const tree = run(['mktree'], `100644 blob ${blob}\tpc_status.json\n`);
  const commit = execFileSync(git, ['--git-dir', mirror, 'commit-tree', tree, '-m', `PC status ${status.generated_at}`], {
    encoding: 'utf8', windowsHide: true,
    env: { ...process.env, GIT_AUTHOR_NAME: 'Voidsworn PC', GIT_AUTHOR_EMAIL: 'pc@voidsworn.invalid',
      GIT_COMMITTER_NAME: 'Voidsworn PC', GIT_COMMITTER_EMAIL: 'pc@voidsworn.invalid' } }).trim();
  run(['-c', 'push.negotiate=false', '-c', 'http.lowSpeedLimit=1000', '-c', 'http.lowSpeedTime=60', 'push', '-q', '--no-verify', remote, `+${commit}:refs/heads/${BRANCH}`]);
  return commit;
}

function refreshWaiting(now = Date.now(), run = execFileSync) {
  const api = (endpoint, ...args) => run('gh', ['api', 'repos/rcbailey12/voidsworn/' + endpoint, ...args], {
    timeout: 10000, encoding: 'utf8', windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'],
    env: { ...process.env, GH_PROMPT_DISABLED: '1' },
  });
  const updated = Date.parse(api('issues/3222', '--jq', '.updated_at').trim());
  if (!Number.isFinite(updated)) throw new Error('No update time for #3222');
  if (now - updated <= 65 * MIN) return 'current';
  // Dispatch cancels the previous sweep. Let a late cron run or a queued retry finish.
  const workflow = 'actions/workflows/stale_work.yml';
  const runs = JSON.parse(api(workflow + '/runs?branch=main&per_page=10'));
  if (runs.workflow_runs.some(r => r.status !== 'completed')) return 'pending';
  api(workflow + '/dispatches', '-X', 'POST', '-f', 'ref=main', '--silent');
  return 'dispatched';
}

function main(argv) {
  const opt = k => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : null; };
  const root = path.resolve(opt('--root') || process.env.PC_STATUS_ROOT || path.join(os.homedir(), 'Downloads', 'voidsworn_test'));
  // Give the actual PC deployment time, not the merge time. It stays in pc_status.json
  // after the first run with the setting, so the baseline does not roll forward.
  const load = sampleLoad();
  const status = collect(root, Date.now(), { load, rollout: opt('--gpu-3249-at') || process.env.PC_GPU_3249_AT, lookup: pinChecks() });
  fs.writeFileSync(path.join(root, 'pc_status.json'), JSON.stringify(status, null, 2) + '\n');
  if (argv.includes('--print')) console.log(JSON.stringify(status, null, 2));
  if (argv.includes('--push')) {
    try { console.log('Waiting work #3222: ' + refreshWaiting()); }
    catch (e) { console.error('Waiting work check failed: ' + e.message); }
    const mirror = process.env.PC_STATUS_MIRROR || path.join(root, 'relay2-mirror.git');
    const commit = push(status, { mirror, remote: process.env.PC_STATUS_REMOTE || RELAY2 });
    console.log(`pc-status ${commit} ${status.generated_at}`);
  }
}

if (require.main === module) {
  try { main(process.argv.slice(2)); } catch (e) { console.error('pc_status: ' + e.message); process.exit(1); }
}
module.exports = { collect, push, refreshWaiting, readQueue, readJanitor, readCodex, readGpuGo, sampleLoad, pinChecks, gateFor, resourcesFor, claimEvidence, BRANCH, SCHEMA };
