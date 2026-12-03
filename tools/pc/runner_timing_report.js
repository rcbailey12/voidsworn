// Usage: node tools/pc/runner_timing_report.js YYYY-MM-DD <timing file or log directory> [...]
// Day = UTC completion date. Each dispatch (including its retries) counts once.
'use strict';

const fs = require('node:fs');
const path = require('node:path');
const timingDir = /^timing-[0-9a-f]{32}$/;
const minutes = ms => (ms / 60000).toFixed(2);

function summarize(rows) {
  const jobs = rows.filter(row => row.kind === 'job');
  if (jobs.length !== 1) throw Error('expected one finished job');
  const job = jobs[0];
  const events = [];
  for (const row of rows) {
    if (!['wait', 'work', 'job'].includes(row.kind) || typeof row.step !== 'string' ||
        !Number.isFinite(row.start_ms) || !Number.isFinite(row.end_ms) || row.end_ms < row.start_ms ||
        !Number.isFinite(row.seconds) || row.seconds < 0 || !Number.isFinite(Date.parse(row.start)) ||
        !Number.isFinite(Date.parse(row.end))) throw Error('invalid timing row');
    const start = Math.max(row.start_ms, job.start_ms);
    const end = Math.min(row.end_ms, job.end_ms);
    if (row.kind !== 'job' && start < end) events.push([start, row, true], [end, row, false]);
  }
  events.push([job.end_ms, null, false]);
  events.sort((a, b) => a[0] - b[0]);
  const sinks = new Map();
  let working = 0, waiting = 0, previous = job.start_ms;
  const active = new Set();
  for (const [at, row, enter] of events) {
    let owner;
    for (const candidate of active) {
      // Waits take priority over enclosing work. Otherwise charge the most specific span.
      if (!owner || (candidate.kind !== owner.kind ? candidate.kind === 'wait' :
        candidate.end_ms - candidate.start_ms < owner.end_ms - owner.start_ms)) owner = candidate;
    }
    const elapsed = at - previous;
    if (elapsed > 0) {
      const name = owner ? `${owner.step} (${owner.kind})` : 'runner overhead (work)';
      sinks.set(name, (sinks.get(name) || 0) + elapsed);
      if (owner?.kind === 'wait') waiting += elapsed;
      else working += elapsed;
    }
    if (enter) active.add(row);
    else active.delete(row);
    previous = at;
  }
  return { job, waiting, working, total: job.end_ms - job.start_ms, sinks };
}

function read(file) {
  return summarize(fs.readFileSync(file, 'utf8').trim().split(/\r?\n/).map(line => JSON.parse(line)));
}

function* files(input) {
  const stat = fs.lstatSync(input);
  if (stat.isSymbolicLink()) return;
  if (stat.isFile()) { yield input; return; }
  if (!stat.isDirectory()) return;
  for (const entry of fs.readdirSync(input, { withFileTypes: true })) {
    const child = path.join(input, entry.name);
    if (entry.isFile() && entry.name === 'timing.jsonl') yield child;
    if (entry.isDirectory() && /^(?:board(?:_[b-l])?|work217|issue-[1-9]\d*(?:-[a-z]+)?|timing-[0-9a-f]{32})$/.test(entry.name)) {
      yield* files(child);
    }
  }
}

function daily(day, inputs) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || new Date(day).toISOString().slice(0, 10) !== day) {
    throw Error('use a UTC date YYYY-MM-DD');
  }
  const totals = [], sinks = new Map(), seen = new Set();
  for (const input of inputs) {
    for (const file of files(input)) {
      const dir = path.basename(path.dirname(file));
      const id = timingDir.test(dir) ? dir : path.resolve(file);
      if (seen.has(id)) continue;
      let result;
      try { result = read(file); }
      catch (error) { console.error(`Skipping ${file}: ${error.message}`); continue; }
      seen.add(id);
      if (result.job.scope !== 'live' || new Date(result.job.end).toISOString().slice(0, 10) !== day) continue;
      totals.push(result.total);
      for (const [name, ms] of result.sinks) sinks.set(name, (sinks.get(name) || 0) + ms);
    }
  }
  if (!totals.length) { console.log(`${day} UTC: no completed live jobs.`); return 1; }
  totals.sort((a, b) => a - b);
  const middle = Math.floor(totals.length / 2);
  const median = totals.length % 2 ? totals[middle] : (totals[middle - 1] + totals[middle]) / 2;
  console.log(`${day} UTC: ${totals.length} completed live jobs, median ${minutes(median)} min.`);
  console.log('Top five time sinks (total minutes across jobs)');
  const ranked = [...sinks].sort(([a, x], [b, y]) => y - x || a.localeCompare(b)).slice(0, 5);
  for (const [i, [name, ms]] of ranked.entries()) console.log(`${i + 1}. ${name}: ${minutes(ms)} min`);
  return 0;
}

function selfTest() {
  const assert = require('node:assert/strict');
  const row = (step, kind, a, b) => ({
    step, kind, start: new Date(a).toISOString(), end: new Date(b).toISOString(),
    start_ms: a, end_ms: b, seconds: (b - a) / 1000,
  });
  const result = summarize([
    row('agent', 'work', 20, 120), row('disk', 'wait', 0, 10),
    row('GPU', 'wait', 30, 70), row('game', 'wait', 50, 80), row('nested', 'work', 65, 90),
    row('job', 'job', 0, 100),
  ]);
  assert.equal(result.waiting, 60);
  assert.equal(result.working, 40);
  assert.equal(result.total, 100);
  assert.equal(result.sinks.get('nested (work)'), 10);
  assert.equal(result.sinks.get('runner overhead (work)'), 10);
  assert.throws(() => summarize([]), /finished job/);
  console.log('PASS runner timing report');
}

if (require.main === module) {
  const [action, ...args] = process.argv.slice(2);
  try {
    if (action === '--self-test') selfTest();
    else if (action === '--job' && args.length === 1) {
      const { waiting, working, total } = read(args[0]);
      console.log(`Timing: ${minutes(waiting)} min waiting, ${minutes(working)} min working (${minutes(total)} min total).`);
    } else if (action && args.length) process.exitCode = daily(action, args);
    else throw Error('usage: runner_timing_report.js YYYY-MM-DD <timing file or log directory> [...]');
  } catch (error) { console.error(error.message); process.exitCode = 1; }
}

module.exports = { selfTest };
