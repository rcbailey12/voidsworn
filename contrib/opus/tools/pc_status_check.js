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
const QUIET_HOURS = 1;        // a running job with no log or record write for this long
const JANITOR_GAP_HOURS = 26; // the janitor runs hourly after jobs and nightly; a day with no real run is a miss
const JANITOR_SKIP_STREAK = 3;
// Skips that mean the janitor had nothing to do: outside its nightly window, disk already at target, hourly allowance used.
const BENIGN_SKIP = /outside the nightly window|already meets target|allowance already used/i;
const RELAY2 = 'rcbailey12/voidsworn-relay-2';

const age = (now, t) => (t && Number.isFinite(Date.parse(t)) ? (now - Date.parse(t)) / HOUR : null);
const hrs = h => (h == null ? 'unknown age' : h < 1 ? `${Math.max(1, Math.round(h * 60))} min` : h < 48 ? `${Math.round(h)} h` : `${Math.round(h / 24)} days`);

function analyzePc(status, now, error = '') {
  const items = [];
  const add = (text, a) => items.push({ text, age: a });
  if (!status) {
    add(`PC status not readable: ${error || 'no file'}. The sweep cannot see the PC queue.`, null);
    return { items, summary: '', stale: true };
  }
  const fileAge = age(now, status.generated_at);
  const stale = fileAge == null || fileAge > STALE_HOURS;
  if (stale) add(`PC status file not updated for ${hrs(fileAge)} (PC off or asleep, or the Voidsworn PC Status task stopped). The rest of this section is as of then.`, fileAge);

  const gpu = status.gpu || {};
  const go = gpu.go || {};
  if (go.state === 'paused') add(`GPU queue paused: "${go.text}" (since ${hrs(age(now, go.since))})`, age(now, go.since));
  if (go.state === 'missing') add('GPU queue has no gpu_go.txt, so nothing is admitted', null);
  const queueItems = (label, q, open) => {
    if (!q || !q.exists) return;
    const queued = q.queued || []; const running = q.running || [];
    if (open && queued.length && !running.length) {
      const oldest = queued[0];
      add(`${label}: ${queued.length} queued, none running (oldest ${oldest.name}, waiting ${hrs(age(now, oldest.since))})`, age(now, oldest.since));
    }
    for (const r of running) {
      const ran = age(now, r.since); const quiet = age(now, r.last_write);
      if (quiet != null && quiet > QUIET_HOURS) add(`${label}: ${r.name} running ${hrs(ran)}, no log write for ${hrs(quiet)}`, quiet);
      else if (ran != null && ran > LONG_RUN_HOURS) add(`${label}: ${r.name} running ${hrs(ran)}`, ran);
    }
  };
  queueItems('GPU queue', gpu, go.state === 'cleared');
  queueItems('CPU queue (queue_b)', status.cpu, true);

  const codex = status.codex || {};
  for (const l of codex.lanes || []) {
    const quiet = age(now, l.last_write);
    if (quiet != null && quiet > QUIET_HOURS) add(`Codex lane ${l.lane}: issue #${l.issue} running ${hrs(age(now, l.since))}, no write for ${hrs(quiet)}`, quiet);
  }
  if ((codex.waiting_count || 0) > 0 && !(codex.lanes || []).length) {
    const last = /^(\S+Z)\s/.exec(codex.last_dispatch || '');
    const a = last ? age(now, last[1]) : null;
    add(`Codex queue: ${codex.waiting_count} rows not started (${(codex.waiting_rows || []).slice(0, 3).join(', ')}) and no lane running; last dispatcher line ${hrs(a)} ago`, a);
  }

  const runs = (status.janitor && status.janitor.runs) || [];
  const real = runs.find(r => r.result === 'ran');
  if (!runs.length) add('Janitor: no run log found on the PC', null);
  else {
    const streak = [];
    for (const r of runs) { if (r.result === 'skipped' && !BENIGN_SKIP.test(r.reason)) streak.push(r); else break; }
    if (streak.length >= JANITOR_SKIP_STREAK) {
      const a = age(now, streak[streak.length - 1].at);
      add(`Janitor skipped its last ${streak.length} runs: "${streak[0].reason}" (first ${hrs(a)} ago)`, a);
    }
    const realAge = real ? age(now, real.at) : age(now, runs[runs.length - 1].at);
    if (!real || realAge > JANITOR_GAP_HOURS) add(`Janitor has not done a real run for ${real ? hrs(realAge) : 'over ' + hrs(realAge)} (last: ${runs[0].mode}, ${runs[0].result}${runs[0].reason ? ': ' + runs[0].reason : ''})`, realAge);
  }

  const last = runs[0];
  const summary = `PC at ${String(status.generated_at || '?').slice(11, 16)} UTC: GPU ${(gpu.running || []).length} running, ${(gpu.queued || []).length} queued` +
    ` (${go.state || 'unknown'}); CPU queue ${(status.cpu?.running || []).length} running, ${(status.cpu?.queued || []).length} queued;` +
    ` Codex ${(codex.lanes || []).length} lanes running, ${codex.waiting_count || 0} rows waiting;` +
    ` janitor last ${last ? `${last.result} ${hrs(age(now, last.at))} ago (${last.mode})` : 'unknown'};` +
    ` RAM ${status.ram_free_gb ?? '?'} GB free, C: ${status.disk_free_gb ?? '?'} GB free; tools ${status.tools_version || '?'}.`;
  items.sort((a, b) => (b.age ?? 99) - (a.age ?? 99));
  return { items, summary, stale };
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
  try {
    const text = run('gh', ['api', `repos/${RELAY2}/contents/pc_status.json?ref=pc-status`, '-H', 'Accept: application/vnd.github.raw'],
      { encoding: 'utf8', env: { ...process.env, GH_TOKEN: token }, stdio: ['ignore', 'pipe', 'pipe'] });
    const status = JSON.parse(text);
    if (status.schema !== 1) return { status: null, error: `unknown status schema ${status.schema}` };
    return { status, error: '' };
  } catch (e) {
    return { status: null, error: `reading ${RELAY2} branch pc-status failed (${String(e.message || e).split('\n')[0].slice(0, 120)})` };
  }
}

module.exports = { analyzePc, reportPc, fetchPc, FLAG_HOURS, STALE_HOURS };
