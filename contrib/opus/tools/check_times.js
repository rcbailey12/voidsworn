#!/usr/bin/env node
'use strict';
// Issue 3138: godot/tools/ci/godot_check_times.txt is written from measured GitHub runs, never edited by hand in a PR.
// It only balances the CI shards (godot/tools/ci/run_checks.sh); a check with no time counts as 10 s, so a new check
// needs no line here. The Board refreshes the file as its own small pull request:
//   node contrib/opus/tools/check_times.js            the newest 4 green "main checks" runs on main; prints the change
//   node contrib/opus/tools/check_times.js --write    same, and rewrites the file
//   node contrib/opus/tools/check_times.js --runs 47698954132,47690000000 [--write]   named runs instead
// Each time is the largest passing "name: PASS (N s)" line across the runs' "Godot game checks (i of n)" jobs, with 0 s
// rounded up to 1 s. A listed headless check the runs did not measure keeps its old time. Step checks (setup step:...)
// are not shard work and get no line. Names that are no longer headless checks are dropped, so their removed| rows can go too.
// The list is tools/ci/godot_registry.js: the rows of godot_checks.txt plus the checks found by name. Uses gh api (REST).
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');
const { stripVTControlCharacters } = require('node:util');
const { listText } = require('../../../tools/ci/godot_registry');

const ROOT = path.resolve(__dirname, '../../..');
const TIMES = path.join(ROOT, 'godot/tools/ci/godot_check_times.txt');
const REPO = 'rcbailey12/voidsworn';
const SHARD_JOB = /Godot game checks \(\d+ of \d+\)/;

// Old-format text -> Map(name -> seconds). Later lines win, as in run_checks.sh.
function parseTimes(text) {
  const times = new Map();
  for (const line of text.split(/\r?\n/)) {
    const m = /^([A-Za-z0-9_.-]+) ([0-9]+)$/.exec(line);
    if (m) times.set(m[1], Number(m[2]));
  }
  return times;
}

// Headless shard checks in the list (step checks excluded), by name.
function shardNames(listText) {
  const names = new Set();
  for (const line of listText.split(/\r?\n/)) {
    const f = line.split('|');
    if (f[0] !== 'headless' || f.length < 3 || f[2].startsWith('step:')) continue;
    names.add(path.posix.basename(f[1], '.gd'));
  }
  return names;
}

// Shard job log text -> Map(name -> seconds) of passing checks.
function parseLog(text, into = new Map()) {
  // Node can leave part of an OSC title after a space. Remove it through BEL or ST first.
  const plain = stripVTControlCharacters(text.replace(/\x1b\][^\x07\x1b\r\n]*(?:\x07|\x1b\\)/g, ''));
  for (const line of plain.split(/\r?\n/)) {
    const m = /^(?:\S+Z )?  ([A-Za-z0-9_.-]+): PASS \(([0-9]+) s\)\s*$/.exec(line);
    if (m) into.set(m[1], Math.max(into.get(m[1]) || 0, Number(m[2])));
  }
  return into;
}

function build({ listText, oldTimes, measured, runs, date }) {
  const names = [...shardNames(listText)].sort();
  const kept = [];
  const rows = [];
  for (const name of names) {
    if (measured.has(name)) rows.push(`${name} ${Math.max(1, measured.get(name))}`);
    else if (oldTimes.has(name)) { rows.push(`${name} ${oldTimes.get(name)}`); kept.push(name); }
  }
  const head = [
    '# Measured seconds per scripted headless check, used only to balance the CI shards (issues 1430, 1957, 2341, 3138).',
    '# WRITTEN BY contrib/opus/tools/check_times.js FROM GITHUB RUNS. Never edit it by hand, and never add a line in a',
    '# pull request: a check with no line counts as 10 s, and the next refresh measures it.',
    `# Largest passing time per check (0 s rounded up to 1 s) from the ${date} refresh of runs: ${runs.join(', ') || 'none'}.`,
    kept.length ? `# Not measured by those runs, old time kept: ${kept.join(', ')}.` : '# Every listed shard check was measured.',
  ];
  return { text: head.join('\n') + '\n' + rows.map(r => r + '\n').join(''), kept, count: rows.length };
}

const gh = args => execFileSync('gh', ['api', ...args], { encoding: 'utf8', stdio: 'pipe', maxBuffer: 64 * 1024 * 1024 });

// gh 2.104 rejects even piped logs with ANSI. Older versions accept them without this flag.
function readJobLog(endpoint, request = gh) {
  try {
    return request(['--allow-escape-sequences', endpoint]);
  } catch (error) {
    if (!/unknown flag: --allow-escape-sequences\b/.test(error.stderr || error.message)) throw error;
    return request([endpoint]);
  }
}

// A run counts only when every shard of its full set ran green (docs-only pushes skip the game shards).
function shardJobs(run) {
  const jobs = JSON.parse(gh([`repos/${REPO}/actions/runs/${run}/jobs?per_page=100`])).jobs.filter(j => SHARD_JOB.test(j.name));
  const of = jobs.length ? Number(/of (\d+)\)/.exec(jobs[0].name)[1]) : 0;
  return jobs.length && jobs.length === of && jobs.every(j => j.conclusion === 'success') ? jobs : [];
}

function latestRuns(count) {
  const runs = JSON.parse(gh([`repos/${REPO}/actions/runs?branch=main&event=push&status=success&per_page=50`])).workflow_runs
    .filter(r => r.name === 'main checks');
  const picked = [];
  for (const r of runs) {
    if (picked.length >= count) break;
    if (shardJobs(r.id).length) picked.push(String(r.id));
  }
  return picked;
}

function measure(runs) {
  const measured = new Map();
  for (const run of runs) {
    const jobs = shardJobs(run);
    if (!jobs.length) throw new Error(`run ${run} does not have every "Godot game checks (i of n)" job green`);
    for (const job of jobs) {
      const endpoint = `repos/${REPO}/actions/jobs/${job.id}/logs`;
      parseLog(readJobLog(endpoint), measured);
    }
  }
  return measured;
}

module.exports = { parseTimes, shardNames, parseLog, readJobLog, build };

if (require.main === module) {
  const argv = process.argv.slice(2);
  const at = argv.indexOf('--runs');
  const runs = at >= 0 ? String(argv[at + 1] || '').split(',').filter(Boolean) : latestRuns(4);
  if (!runs.length) { console.error('FAIL: no runs to measure'); process.exit(1); }
  const oldText = fs.existsSync(TIMES) ? fs.readFileSync(TIMES, 'utf8') : '';
  const oldTimes = parseTimes(oldText);
  const out = build({ listText: listText(path.join(ROOT, 'godot')), oldTimes, measured: measure(runs), runs,
    date: new Date().toISOString().slice(0, 10) });
  const now = parseTimes(out.text);
  const changed = [...now].filter(([n, s]) => oldTimes.get(n) !== s).map(([n, s]) => `${n} ${oldTimes.get(n) ?? '-'} -> ${s}`);
  const dropped = [...oldTimes.keys()].filter(n => !now.has(n));
  console.log(`check times: ${out.count} checks from runs ${runs.join(', ')}; ${changed.length} changed, ` +
    `${dropped.length} dropped, ${out.kept.length} kept unmeasured`);
  for (const c of changed) console.log('  ' + c);
  if (dropped.length) console.log('  dropped: ' + dropped.join(' '));
  if (argv.includes('--write')) { fs.writeFileSync(TIMES, out.text); console.log('wrote ' + path.relative(ROOT, TIMES)); }
}
