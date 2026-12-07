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
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');

const SCHEMA = 1;
const RELAY2 = 'https://github.com/rcbailey12/voidsworn-relay-2';
const BRANCH = 'pc-status';
const GiB = 2 ** 30;
const iso = ms => (Number.isFinite(ms) && ms > 0 ? new Date(ms).toISOString() : null);
const clip = s => String(s || '').replace(/[\r\n]+/g, ' ').trim().slice(0, 200);

function stat(p) { try { return fs.statSync(p); } catch { return null; } }
function read(p) { try { return fs.readFileSync(p, 'utf8').replace(/^﻿/, ''); } catch { return null; } }
function json(p) { const t = read(p); if (t == null) return null; try { return JSON.parse(t); } catch { return null; } }
function list(dir, re) {
  let names; try { names = fs.readdirSync(dir, { withFileTypes: true }); } catch { return []; }
  return names.filter(e => e.isFile() && re.test(e.name)).map(e => e.name);
}
function lastLine(p) {
  const t = read(p); if (!t) return null;
  const lines = t.split(/\r?\n/).filter(l => l.trim()); return lines.length ? lines[lines.length - 1] : null;
}

// One queue folder as the watcher and runner_common.ps1 keep it: queue\NAME.bat waits, queue\running\NAME.bat runs,
// queue\logs\NAME.bat.status.json is saved when a job starts and ends, queue\logs\NAME.bat.log grows while it runs.
function readQueue(q) {
  const logs = path.join(q, 'logs');
  const queued = list(q, /\.bat$/i).map(name => ({ name, since: iso(stat(path.join(q, name))?.mtimeMs) }));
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

function collect(root, now = Date.now()) {
  return {
    schema: SCHEMA,
    generated_at: new Date(now).toISOString(),
    tools_version: clip((read(path.join(root, 'tools_live', 'current.txt')) || '').trim()) || null,
    ram_free_gb: Math.round(os.freemem() / GiB * 10) / 10,
    disk_free_gb: diskFreeGb(root),
    gpu: { go: readGpuGo(root), ...readQueue(path.join(root, 'queue')),
      last_admission: clip(lastLine(path.join(root, 'queue', 'logs', 'gpu_admission.log'))) },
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

function main(argv) {
  const opt = k => { const i = argv.indexOf(k); return i >= 0 ? argv[i + 1] : null; };
  const root = path.resolve(opt('--root') || process.env.PC_STATUS_ROOT || path.join(os.homedir(), 'Downloads', 'voidsworn_test'));
  const status = collect(root);
  fs.writeFileSync(path.join(root, 'pc_status.json'), JSON.stringify(status, null, 2) + '\n');
  if (argv.includes('--print')) console.log(JSON.stringify(status, null, 2));
  if (argv.includes('--push')) {
    const mirror = process.env.PC_STATUS_MIRROR || path.join(root, 'relay2-mirror.git');
    const commit = push(status, { mirror, remote: process.env.PC_STATUS_REMOTE || RELAY2 });
    console.log(`pc-status ${commit} ${status.generated_at}`);
  }
}

if (require.main === module) {
  try { main(process.argv.slice(2)); } catch (e) { console.error('pc_status: ' + e.message); process.exit(1); }
}
module.exports = { collect, push, readQueue, readJanitor, readCodex, readGpuGo, BRANCH, SCHEMA };
