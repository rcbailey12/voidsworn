'use strict';
// Issue 3230 (Dec 7 2026): the PC side of the hourly waiting-work sweep. The PC pushes pc_status.json to branch pc-status
// on the private rcbailey12/voidsworn-relay-2 every 10 minutes (tools/pc/pc_status.js); stale_work.js reads it here and
// adds a "PC queue" section to the tracking issue: stale status, idle or paused queues, long or quiet jobs, Codex rows
// with no lane, and a janitor that keeps skipping. A plain script, no model calls.
// The workflow reads the private repo with secret RELAY2_READ_TOKEN (env PC_STATUS_TOKEN). Without it, or when the file
// cannot be read, the section says so and counts that as one waiting item.
const { execFileSync } = require('node:child_process');

const HOUR = 3600e3;
const FLAG_HOURS = 2;
const STALE_HOURS = 0.5;      // the task pushes every 10 minutes
const LONG_RUN_HOURS = 3;     // a GPU or CPU queue job running longer than this
const QUIET_HOURS = 1;        // a Codex lane job with no write in its issue folder for this long
const JANITOR_GAP_HOURS = 26; // the janitor runs hourly after jobs and nightly; a day with no real run is a miss
const JANITOR_SKIP_STREAK = 3;
const RELAY2 = 'rcbailey12/voidsworn-relay-2';

const age = (now, t) => (t && Number.isFinite(Date.parse(t)) ? (now - Date.parse(t)) / HOUR : null);
const hrs = h => (h == null ? 'unknown age' : h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} days`);

// The report goes to a public issue and the public Actions log, so nothing free-form from the PC reaches it (Artoo on
// PR 3231): job names only in the Board's queue-label shape q_<gpu|cpu><issue><run>_<kind>_<sha8>_<mmdd>.bat, plus the
// named D2 pilot (q_gpud2_...); any other name is withheld (Artoo on PR 3248). Codex rows only as
// "<issue> r<run> <model>", pause and janitor reasons only as fixed codes, numbers only as numbers.
const JOB_NAME = /^q_(?:gpu|cpu)(?:\d{3,5}[a-z0-9]{0,6}|d2)_[a-z]{2,12}_[0-9a-f]{8}_\d{4}\.bat$/; // q_gpu3212r1_smoke_e627464c_1207.bat
const job = n => (JOB_NAME.test(String(n)) ? String(n) : 'a job (name withheld)');
const ROW = /^\d{2,5} r\d{1,3} gpt-[a-z0-9.-]{1,24}$/;
const CODES = new Set(['nightly_window', 'at_target', 'allowance_used', 'pc_pause', 'lock_in_use', 'stopped', 'other',
  'board_pause', 'not_cleared']);
const code = c => (CODES.has(c) ? c : 'other');
const MODES = new Set(['--nightly', '--low-space', '--after-job', '--after-export', '--live', 'manual', 'dry run']);
const mode = m => (MODES.has(m) ? m : 'other');
const RESULTS = new Set(['ran', 'skipped', 'failed', 'running', 'incomplete']);
const num = v => (Number.isFinite(Number(v)) && v !== null && v !== '' ? Number(v) : '?');
const count = a => (Array.isArray(a) ? a.length : 0);
// Skips that mean the janitor had nothing to do.
const BENIGN = new Set(['nightly_window', 'at_target', 'allowance_used']);
const REAL_MODES = new Set(['--nightly', '--low-space', '--after-job', '--live', 'manual']);

function analyzePc(status, now, error = '') {
  const items = [];
  const add = (text, a) => items.push({ text, age: a });
  if (!status) {
    add(`PC status not readable: ${error || 'no file'}. The sweep cannot see the PC queue.`, null);
    return { items, summary: '', stale: true };
  }
  const gpu = status.gpu || {};
  const go = gpu.go || {};
  const codex = status.codex || {};
  const runs = ((status.janitor && status.janitor.runs) || []).filter(r => r && typeof r === 'object');
  const last = runs[0];
  const tools = /^[0-9a-f]{7,40}$/.test(status.tools_version || '') ? status.tools_version : '?';
  const at = Number.isFinite(Date.parse(status.generated_at)) ? new Date(status.generated_at).toISOString().slice(11, 16) : '?';
  const summary = `PC at ${at} UTC: GPU ${count(gpu.running)} running, ${count(gpu.queued)} queued` +
    ` (${go.state === 'cleared' ? 'cleared' : go.state === 'missing' ? 'no gpu_go.txt' : 'paused, ' + code(go.code)});` +
    ` CPU queue ${count(status.cpu?.running)} running, ${count(status.cpu?.queued)} queued;` +
    ` Codex ${count(codex.lanes)} lanes running, ${num(codex.waiting_count || 0)} rows waiting;` +
    ` janitor last ${last ? `${RESULTS.has(last.result) ? last.result : 'other'} ${hrs(age(now, last.at))} ago (${mode(last.mode)})` : 'unknown'};` +
    ` RAM ${num(status.ram_free_gb)} GB free, C: ${num(status.disk_free_gb)} GB free; tools ${tools}.`;

  // An old file says nothing about now: one stale warning and the last-seen summary, no job escalations (Artoo, PR 3231).
  const fileAge = age(now, status.generated_at);
  if (fileAge == null || fileAge > STALE_HOURS) {
    add(`PC status file not updated for ${hrs(fileAge)} (PC off or asleep, or the Voidsworn PC Status task stopped). Last seen below; nothing else is judged until it updates.`, fileAge);
    return { items, summary: 'Last seen: ' + summary, stale: true };
  }

  if (go.state === 'paused') add(`GPU queue paused (${code(go.code)}, since ${hrs(age(now, go.since))})`, age(now, go.since));
  if (go.state === 'missing') add('GPU queue has no gpu_go.txt, so nothing is admitted', null);
  const queueItems = (label, q, open) => {
    if (!q || !q.exists) return;
    const queued = q.queued || []; const running = q.running || [];
    if (open && queued.length && !running.length) {
      const oldest = queued[0];
      add(`${label}: ${queued.length} queued, none running (oldest ${job(oldest.name)}, waiting ${hrs(age(now, oldest.since))})`, age(now, oldest.since));
    }
    // Long runs only. queue\logs\NAME.bat.log is not where a running job writes progress (the live sweep at 18:38 UTC
    // Dec 7 showed every running job "quiet" for its whole run), so it is no sign of a stall.
    for (const r of running) {
      const ran = age(now, r.since);
      if (ran != null && ran > LONG_RUN_HOURS) add(`${label}: ${job(r.name)} running ${hrs(ran)}`, ran);
    }
  };
  queueItems('GPU queue', gpu, go.state === 'cleared');
  queueItems('CPU queue (queue_b)', status.cpu, true);

  for (const l of codex.lanes || []) {
    const quiet = age(now, l.last_write);
    const lane = /^[A-L]$/.test(l.lane) ? l.lane : '?';
    if (quiet != null && quiet > QUIET_HOURS) add(`Codex lane ${lane}: issue #${num(l.issue)} running ${hrs(age(now, l.since))}, no write for ${hrs(quiet)}`, quiet);
  }
  if (num(codex.waiting_count || 0) > 0 && !count(codex.lanes)) {
    const lastLine = /^(\S+Z)\s/.exec(codex.last_dispatch || '');
    const a = lastLine ? age(now, lastLine[1]) : null;
    const rows = (codex.waiting_rows || []).filter(r => ROW.test(r)).slice(0, 3);
    add(`Codex queue: ${num(codex.waiting_count)} rows not started${rows.length ? ' (' + rows.join(', ') + ')' : ''} and no lane running; last dispatcher line ${hrs(a)} ago`, a);
  }

  const real = runs.find(r => r.result === 'ran' && REAL_MODES.has(r.mode));
  if (!runs.length) add('Janitor: no run log found on the PC', null);
  else {
    const streak = [];
    for (const r of runs) {
      if (r.result === 'running') continue; // a run in progress neither breaks nor extends a streak
      if ((r.result === 'skipped' && !BENIGN.has(r.reason_code)) || r.result === 'failed' || r.result === 'incomplete') streak.push(r); else break;
    }
    if (streak.length >= JANITOR_SKIP_STREAK) {
      const a = age(now, streak[streak.length - 1].at);
      const why = [...new Set(streak.map(r => (r.result === 'skipped' ? 'skipped: ' + code(r.reason_code) : r.result)))].join(', ');
      add(`Janitor has not finished its last ${streak.length} runs (${why}; first ${hrs(a)} ago)`, a);
    }
    const realAge = real ? age(now, real.at) : age(now, runs[runs.length - 1].at);
    if (!real || realAge > JANITOR_GAP_HOURS) {
      add(`Janitor has not finished a real run for ${real ? hrs(realAge) : 'over ' + hrs(realAge)} (last: ${mode(last.mode)}, ${RESULTS.has(last.result) ? last.result : 'other'}${last.reason_code ? ', ' + code(last.reason_code) : ''})`, realAge);
    }
  }
  items.sort((a, b) => (b.age ?? 99) - (a.age ?? 99));
  return { items, summary, stale: false };
}

function reportPc(r) {
  const L = [`## PC queue, from the PC's own status file (${r.items.length})`, ''];
  if (r.summary) L.push(r.summary, '');
  for (const x of r.items) L.push(`- ${x.text}${x.age == null || x.age > FLAG_HOURS ? ' **OVER 2 H**' : ''}`);
  if (!r.items.length) L.push('- none');
  L.push('');
  return L.join('\n');
}

// Read the file with the relay token. Returns { status, error }.
function fetchPc(token, run = execFileSync) {
  if (!token) return { status: null, error: 'no RELAY2_READ_TOKEN secret, so the workflow cannot read the private relay repo' };
  // Fixed messages only: this text goes to the public issue and log (Artoo on PR 3231). An HTTP status code is the one
  // detail kept, digits only.
  let text;
  try {
    text = run('gh', ['api', `repos/${RELAY2}/contents/pc_status.json?ref=pc-status`, '-H', 'Accept: application/vnd.github.raw'],
      { encoding: 'utf8', env: { ...process.env, GH_TOKEN: token }, stdio: ['ignore', 'pipe', 'pipe'] });
  } catch (e) {
    const http = /\bHTTP (\d{3})\b/.exec(`${e && e.message} ${e && e.stderr}`);
    return { status: null, error: `relay read failed${http ? ' (HTTP ' + http[1] + ')' : ''}` };
  }
  let status;
  try { status = JSON.parse(text); } catch { return { status: null, error: 'status file is not valid JSON' }; }
  if (!status || status.schema !== 1) return { status: null, error: 'unsupported status schema' };
  return { status, error: '' };
}

module.exports = { analyzePc, reportPc, fetchPc, FLAG_HOURS, STALE_HOURS };
