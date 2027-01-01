'use strict';
// Issue 3516: isolated Windows PowerShell 5.1 (and pwsh on CI) TEMP fixtures for
// tools/pc/board_events.ps1 and tools/pc/neon_review_lane.ps1.
// Runs ONLY inside a fresh TEMP directory with PC_RUNNER_TEST=1 and PC_GPU_MODE=none;
// never touches live Downloads\voidsworn_test, live board\, or live processes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { removeTestDir } = require('./test_teardown');
const { lintPowerShellStatic } = require('./job_bat_lint');
const { postVerdict } = require('../../../tools/pc/review_verdict');

const repoRoot = path.resolve(__dirname, '../../..');
const boardEventsPs1 = path.join(repoRoot, 'tools', 'pc', 'board_events.ps1');
const reviewLanePs1 = path.join(repoRoot, 'tools', 'pc', 'neon_review_lane.ps1');

// Issue 4462: review_verdict.js also needs a green nightly. This needs no shell, so it runs before the PowerShell fixtures.
function nightlyGate() {
  const sha = 'a'.repeat(40), tip = 'd'.repeat(40), full_name = 'rcbailey12/voidsworn';
  let id = 0;
  const run = (event, conclusion, extra = {}) => ({ id: ++id, event, conclusion, head_branch: 'main', head_sha: tip, status: conclusion ? 'completed' : 'in_progress', run_attempt: 1, ...extra });
  const merge = (workflow_runs, options) => {
    let merged = false, posted = '', asked = '';
    const gh = (args, input) => {
      const route = args.find(a => a.startsWith('repos/')) || '';
      if (args[0] === 'pr') { merged = true; return ''; }
      if (args.includes('POST')) { posted = JSON.parse(input).body; return JSON.stringify({ id: 5, state: 'APPROVED', commit_id: sha }); }
      if (route.includes('main_checks.yml')) { asked = route; return JSON.stringify({ workflow_runs }); }
      if (route.endsWith('/commits/main')) return JSON.stringify({ sha: tip });
      if (route.endsWith('/reviews')) return '[[]]';
      if (route.endsWith('/comments')) return JSON.stringify([[{ user: { login: 'rcbailey12' }, created_at: '2026-12-27T00:00:00Z', body: `<!-- vs-verdict reviewer=astra round=1 verdict=CODE_PASS at=${sha} -->` }]]);
      if (route.includes('/files')) return JSON.stringify([[{ filename: 'godot/ui/hud.gd', status: 'modified', additions: 5, deletions: 1, patch: '@@ -1 +1 @@\n-a\n+b' }]]);
      if (/\/pulls\/1$/.test(route)) return JSON.stringify({ state: 'open', draft: false, merged: false, changed_files: 1, base: { ref: 'main' }, head: { sha, ref: 'opus/issue-4462', repo: { full_name } } });
      return JSON.stringify({ workflow_runs: [] });
    };
    try {
      postVerdict({ pr: '1', sha, reviewer: 'board', verdict: 'MERGE', signoff: 'no-ryan-signoff', notes: 'Repairs the nightly.', ...options }, gh);
      assert(merged && posted, 'a merge that returns must be posted');
      return { posted, asked };
    } catch (error) {
      assert(!merged && !posted, 'a refused merge must post nothing: ' + error.message);
      return { refused: error.message };
    }
  };
  const push = run('push', 'success'), running = extra => run('schedule', null, extra);
  const nightly = conclusion => run('schedule', conclusion), manual = conclusion => run('workflow_dispatch', conclusion);
  for (const [label, runs] of [
    ['a green push over a green nightly', [push, nightly('success')]],
    ['no nightly has run yet', [push]],
    ['a manual sweep repaired the nightly', [push, manual('success'), nightly('failure')]],
    ['the next nightly repaired the last one', [push, nightly('success'), nightly('failure')]],
    ['a green nightly is newer than a red push', [nightly('success'), run('push', 'failure')]],
    ['tonight\'s nightly still runs over a green one', [running(), push, nightly('success')]],
    ['a waiting manual sweep was evicted after a green nightly', [push, manual('cancelled'), nightly('success')]],
    ['a red nightly on another branch', [push, run('schedule', 'failure', { head_branch: 'x' })]],
  ]) assert(merge(runs).posted, label);
  assert.match(merge([push]).asked, /per_page=100$/, 'a day of merges must not push the nightly off the page');
  for (const [label, runs, message] of [
    ['a red nightly under green pushes', [push, run('push', 'success'), nightly('failure')], /red in its newest full sweep \(schedule, failure at d{40}, run \d+\)/],
    ['a red nightly on top of a green push', [nightly('failure'), push], /schedule, failure/],
    ['a nightly that timed out', [push, nightly('timed_out')], /schedule, timed_out/],
    ['a cancelled nightly', [push, nightly('cancelled'), nightly('success')], /schedule, cancelled/],
    ['a red nightly while the next one runs', [running(), push, nightly('failure')], /schedule, failure/],
    ['a rerun of the nightly has not ended', [push, running({ run_attempt: 2 }), nightly('success')], /schedule, in_progress/],
    ['a cancelled manual sweep clears nothing', [push, manual('cancelled'), nightly('failure')], /schedule, failure/],
    ['a red manual sweep', [push, manual('failure'), nightly('success')], /workflow_dispatch, failure/],
    ['an older manual sweep clears nothing', [push, nightly('failure'), manual('success')], /schedule, failure/],
    ['a red push still comes first', [run('push', 'failure'), nightly('success')], /main is red \(failure/],
    ['a running push still comes first', [run('push', null), nightly('success')], /has not finished/],
    ['a running nightly over a red push', [running(), run('push', 'failure')], /main is red \(failure/],
    ['only a running nightly', [running()], /no main checks run/],
  ]) assert.match(merge(runs).refused || 'merged', message, label);
  const red = [push, nightly('failure')];
  assert.match(merge(red, { repairMain: true }).posted, /Red-main exception \(R594, --repair-main\): main is red in its newest full sweep/);
  assert.match(merge(red, { repairMain: true, notes: '' }).refused, /needs notes/);
  console.log('PASS review_verdict.js: a red nightly blocks merges until a newer full sweep is green; --repair-main still lands the repair');
}
nightlyGate();

const shell = process.platform === 'win32' ? 'powershell.exe' : 'pwsh';
if (spawnSync(shell, ['-NoProfile', '-Command', 'exit 0'], { windowsHide: true }).status !== 0) {
  if (process.env.CI) {
    console.error(`FAIL board_events_review_tests: ${shell} is required in CI`);
    process.exit(1);
  }
  console.log(`SKIP board_events_review_tests: ${shell} is unavailable`);
  process.exit(0);
}

let passedChecks = 0;
function pass(label) {
  passedChecks++;
  console.log(`PASS ${label}`);
}

function put(file, content) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content, 'utf8');
  return file;
}

function makeShim(dir, baseName, jsSource) {
  const jsPath = path.join(dir, `${baseName}.js`);
  put(jsPath, jsSource);
  if (process.platform === 'win32') {
    const cmdPath = path.join(dir, `${baseName}.cmd`);
    put(cmdPath, `@echo off\r\n"${process.execPath}" "${jsPath}" %*\r\n`);
    return cmdPath;
  }
  const shPath = path.join(dir, baseName);
  put(shPath, `#!/bin/sh\nexec "${process.execPath}" "${jsPath}" "$@"\n`);
  fs.chmodSync(shPath, 0o755);
  return shPath;
}

const fixture = fs.mkdtempSync(path.join(os.tmpdir(), 'be3516-'));

const baseEnv = {
  ...process.env,
  PC_RUNNER_TEST: '1',
  PC_GPU_MODE: 'none',
  GIT_TERMINAL_PROMPT: '0',
  GIT_AUTHOR_NAME: 'Fixture',
  GIT_AUTHOR_EMAIL: 'fixture@example.invalid',
  GIT_COMMITTER_NAME: 'Fixture',
  GIT_COMMITTER_EMAIL: 'fixture@example.invalid',
};

function runPs(script, args = [], extraEnv = {}, expectedExit = 0) {
  const r = spawnSync(shell, ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', script, ...args], {
    cwd: fixture,
    env: { ...baseEnv, ...extraEnv },
    encoding: 'utf8',
    timeout: 90000,
    windowsHide: true,
  });
  assert.equal(
    r.status,
    expectedExit,
    `${path.basename(script)} exit ${r.status} (expected ${expectedExit})\nSTDOUT:\n${r.stdout}\nSTDERR:\n${r.stderr}`
  );
  return r;
}

function runGit(args, cwd = fixture) {
  const r = spawnSync('git', ['-c', 'core.autocrlf=false', ...args], {
    cwd,
    env: baseEnv,
    encoding: 'utf8',
    timeout: 60000,
    windowsHide: true,
  });
  assert.equal(r.status, 0, `git ${args.join(' ')} failed:\n${r.stdout}\n${r.stderr}`);
  return (r.stdout || '').trim();
}

const FAKE_GH_JS = `'use strict';
const fs = require('node:fs');
const statePath = process.env.FAKE_GH_STATE;
const logPath = process.env.FAKE_GH_LOG;
const args = process.argv.slice(2);
if (logPath) fs.appendFileSync(logPath, JSON.stringify(args) + '\\n');
if (args[0] !== 'api') {
  console.error('FAKE_GH_ERROR: only gh api REST is allowed, got: ' + args.join(' '));
  process.exit(2);
}
let endpoint = '';
const params = new URLSearchParams();
for (let i = 1; i < args.length; i++) {
  if (args[i] === '-X' && i + 1 < args.length) {
    i++;
    continue;
  }
  if ((args[i] === '-f' || args[i] === '-F') && i + 1 < args.length) {
    const kv = args[++i];
    const eq = kv.indexOf('=');
    if (eq >= 0) params.set(kv.slice(0, eq), kv.slice(eq + 1));
    continue;
  }
  if (!endpoint && !args[i].startsWith('-')) {
    endpoint = args[i];
  }
}
if (/graphql/i.test(endpoint)) {
  console.error('FAKE_GH_ERROR: GraphQL is forbidden: ' + endpoint);
  process.exit(3);
}
const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
if (state.failEndpoint && endpoint.includes(state.failEndpoint)) {
  console.error('simulated REST failure');
  process.exit(1);
}
const [route, query = ''] = endpoint.split('?');
for (const [k, v] of new URLSearchParams(query).entries()) {
  if (!params.has(k)) params.set(k, v);
}
if (/^repos\\/[^/]+\\/[^/]+\\/pulls$/.test(route)) {
  const head = params.get('head');
  if (head) {
    const branch = head.includes(':') ? head.slice(head.indexOf(':') + 1) : head;
    const hit = (state.allPrs || state.openPrs || []).filter(p => p.head && p.head.ref === branch);
    process.stdout.write(JSON.stringify(hit.slice(0, 1)));
    process.exit(0);
  }
  const page = Number(params.get('page') || '1');
  const perPage = Number(params.get('per_page') || '100');
  const openPrs = state.openPrs || [];
  const start = (page - 1) * perPage;
  process.stdout.write(JSON.stringify(openPrs.slice(start, start + perPage)));
  process.exit(0);
}
const prSingleMatch = /^repos\\/[^/]+\\/[^/]+\\/pulls\\/(\\d+)$/.exec(route);
if (prSingleMatch) {
  const num = Number(prSingleMatch[1]);
  const hit = (state.openPrs || state.allPrs || []).find(p => Number(p.number) === num);
  if (!hit) {
    console.error('FAKE_GH_ERROR: PR not found ' + num);
    process.exit(1);
  }
  process.stdout.write(JSON.stringify(hit));
  process.exit(0);
}
const cmMatch = /^repos\\/[^/]+\\/[^/]+\\/issues\\/(\\d+)\\/comments$/.exec(route);
if (cmMatch) {
  const num = cmMatch[1];
  const page = Number(params.get('page') || '1');
  const perPage = Number(params.get('per_page') || '100');
  const comments = (state.comments && state.comments[num]) || [];
  const start = (page - 1) * perPage;
  process.stdout.write(JSON.stringify(comments.slice(start, start + perPage)));
  process.exit(0);
}
console.error('FAKE_GH_ERROR: unhandled endpoint ' + endpoint);
process.exit(4);
`;

const FAKE_T3_JS = `'use strict';
const fs = require('node:fs');
const statePath = process.env.FAKE_T3_STATE;
const ghStatePath = process.env.FAKE_GH_STATE;
const logPath = process.env.FAKE_T3_LOG;
const args = process.argv.slice(2);
const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
let stdinText = '';
if (args[0] === 'thread' && args[1] === 'start') {
  stdinText = fs.readFileSync(0, 'utf8');
}
if (logPath) fs.appendFileSync(logPath, JSON.stringify({ args, stdin: stdinText }) + '\\n');
if (args[0] === 'thread' && args[1] === 'start') {
  if (state.mode === 'quota_start') {
    process.stdout.write('Error 429 resource_exhausted: Antigravity Opus quota exceeded\\n');
    process.exit(1);
  }
  if (state.mode === 'fail_start') {
    process.stdout.write('Error: daemon unavailable\\n');
    process.exit(1);
  }
  state.seq = (state.seq || 0) + 1;
  const tid = 'thr-' + state.seq;
  state.lastThreadId = tid;
  const m = /PR #(\\d+) in [^ ]+ at immutable head ([0-9a-f]{40})/.exec(stdinText);
  if (m) {
    state.lastPr = m[1];
    state.lastSha = m[2];
  }
  fs.writeFileSync(statePath, JSON.stringify(state, null, 2));
  process.stdout.write(JSON.stringify({ threadId: tid }) + '\\n');
  process.exit(0);
}
if (args[0] === 'thread' && args[1] === 'show') {
  const tid = args[2];
  if (state.mode === 'quota_after') {
    process.stdout.write(JSON.stringify({
      thread: { id: tid, status: 'failed', activeRunId: null, error: '429 rate_limit exceeded' }
    }) + '\\n');
    process.exit(0);
  }
  if (state.mode === 'no_comment') {
    process.stdout.write(JSON.stringify({
      thread: { id: tid, status: 'completed', activeRunId: null }
    }) + '\\n');
    process.exit(0);
  }
  if (ghStatePath && state.lastPr && state.lastSha) {
    const ghState = JSON.parse(fs.readFileSync(ghStatePath, 'utf8'));
    if (state.mode === 'head_moved' && state.moveToSha) {
      const target = (ghState.openPrs || []).find(p => String(p.number) === String(state.lastPr));
      if (target && target.head) target.head.sha = state.moveToSha;
    }
    ghState.comments = ghState.comments || {};
    ghState.comments[state.lastPr] = ghState.comments[state.lastPr] || [];
    const s8 = state.lastSha.slice(0, 8);
    const body = 'Opus via Antigravity (review): MERGE at ' + s8 + '\\nNo blockers.\\nModel: claude-opus-5-5 (Antigravity)';
    const exists = ghState.comments[state.lastPr].some(c => c.body === body);
    if (!exists) {
      ghState.comments[state.lastPr].push({
        html_url: 'https://github.com/rcbailey12/voidsworn/pull/' + state.lastPr + '#issuecomment-999' + state.seq,
        user: { login: state.commentAuthor || 'rcbailey12' },
        body,
      });
    }
    fs.writeFileSync(ghStatePath, JSON.stringify(ghState, null, 2));
  }
  process.stdout.write(JSON.stringify({
    thread: { id: tid, status: 'completed', activeRunId: null }
  }) + '\\n');
  process.exit(0);
}
console.error('FAKE_T3_ERROR: unexpected args ' + args.join(' '));
process.exit(2);
`;

try {
  // 1. Static contract, PS 5.1 lint, and PowerShell AST parse checks.
  for (const [label, filePath] of [
    ['tools/pc/board_events.ps1', boardEventsPs1],
    ['tools/pc/neon_review_lane.ps1', reviewLanePs1],
  ]) {
    const text = fs.readFileSync(filePath, 'utf8');
    assert(!text.includes('\u2014'), `${label} contains an em dash`);
    assert(!text.includes('\u2013'), `${label} contains an en dash`);
    const lintProblems = lintPowerShellStatic(text, label, 1);
    assert.deepEqual(lintProblems, [], `${label} PS 5.1 lint failed: ${lintProblems.join('; ')}`);
  }

  const reviewText = fs.readFileSync(reviewLanePs1, 'utf8');
  assert(reviewText.includes('--provider antigravity --model claude-opus-5-5'), 'neon_review_lane.ps1 must pin claude-opus-5-5 on Antigravity');
  assert(reviewText.includes('neon_review_seen_v2.txt'), 'neon_review_lane.ps1 must default to fresh neon_review_seen_v2.txt');
  assert(!reviewText.includes('neon_review_seen_1209.txt'), 'neon_review_lane.ps1 must not read or write legacy neon_review_seen_1209.txt by default');
  assert(!/Select-Object\s+-Skip\s+8440/i.test(reviewText), 'neon_review_lane.ps1 must not use hardcoded board_events line offset');
  assert(!/gh\s+api\s+graphql/i.test(reviewText), 'neon_review_lane.ps1 must not call GraphQL');

  const parseCheck = put(path.join(fixture, 'parse_check.ps1'), `
$ErrorActionPreference = 'Stop'
foreach ($p in @('${boardEventsPs1.replace(/'/g, "''")}', '${reviewLanePs1.replace(/'/g, "''")}')) {
  $tokens = $null
  $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($p, [ref]$tokens, [ref]$errors)
  if ($errors.Count -gt 0) {
    $msg = ($errors | ForEach-Object { "$($_.Extent.StartLineNumber):$($_.Message)" }) -join '; '
    throw "Parse error in \${p}: $msg"
  }
}
Write-Output 'PARSE_OK'
`);
  const parseOut = runPs(parseCheck);
  assert(parseOut.stdout.includes('PARSE_OK'), 'PowerShell Parser::ParseFile failed');
  pass('PS 5.1 AST parse, static lint, and dash/model contracts for both scripts');

  const shimsDir = path.join(fixture, 'shims');
  fs.mkdirSync(shimsDir, { recursive: true });
  const fakeGh = makeShim(shimsDir, 'fake_gh', FAKE_GH_JS);
  const fakeT3 = makeShim(shimsDir, 'fake_t3', FAKE_T3_JS);

  // 2. board_events.ps1 isolated TEMP fixtures
  const pcEvents = path.join(fixture, 'pc_events');
  const boardDir = path.join(pcEvents, 'board');
  const eventsOut = path.join(boardDir, 'board_events_1203.txt');
  const eventsState = path.join(boardDir, 'board_events_1203_state.json');
  const capFile = path.join(boardDir, 'queue_max_lanes.txt');
  const capHoldFile = path.join(boardDir, 'cap_hold_1203.txt');
  const queueFile = path.join(boardDir, 'queue_1202.txt');
  const dispatchLog = path.join(boardDir, 'lane_dispatch_1201.txt');
  const neonLog = path.join(boardDir, 'neon_build_1209.txt');
  const deepseekLog = path.join(boardDir, 'deepseek_1209.txt');
  const procsFile = path.join(fixture, 'procs.json');
  const evGhState = path.join(fixture, 'ev_gh_state.json');
  const evGhLog = path.join(fixture, 'ev_gh_log.jsonl');

  put(capFile, '4\n');
  put(queueFile, '3510 1 gpt-5.4\n');
  put(dispatchLog, '2026-12-09T23:50:00Z STARTED 3510 r1 on lane C\n');
  put(neonLog, '2026-12-09T23:40:00Z old ended line ignored on first seed\n');
  put(path.join(pcEvents, 'board_c', 'issue-3509', 'status.json'), JSON.stringify({
    run: 'run-old',
    status: 'pass',
    started: '2026-12-09T22:00:00Z',
    finished: '2026-12-09T22:15:00Z',
    model: 'gpt-5.4',
    branch: 'codex/issue-3509',
    commit: '9999999999999999999999999999999999999999',
    reason: 'old done',
    github: { issue: 3509 },
  }));
  put(path.join(pcEvents, 'queue', 'done', 'OLD_JOB.bat'), '@echo off\r\n');
  put(procsFile, JSON.stringify([]));
  put(evGhState, JSON.stringify({
    allPrs: [
      { number: 3520, state: 'open', head: { ref: 'codex/issue-3510', sha: 'abcdef1234567890abcdef1234567890abcdef12' } },
    ],
  }));

  // First -Once pass: seeds state, emits watcher start + QUEUE EMPTY with full ISO UTC date.
  runPs(boardEventsPs1, [
    '-PcRoot', pcEvents,
    '-GhExe', fakeGh,
    '-Once',
  ], {
    FAKE_GH_STATE: evGhState,
    FAKE_GH_LOG: evGhLog,
    PC_TEST_UTC_NOW: '2026-12-09T23:59:00Z',
    PC_TEST_FREE_RAM_GB: '24.0',
    PC_TEST_FREE_DISK_GB: '150.0',
    PC_TEST_PROCESSES_JSON: procsFile,
  });

  const lines1 = fs.readFileSync(eventsOut, 'utf8').trim().split(/\r?\n/);
  assert(lines1.every(l => /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}Z /.test(l)), `all lines need ISO UTC prefix: ${lines1.join(' | ')}`);
  assert(lines1.includes('2026-12-09T23:59Z watcher start'), 'missing watcher start with ISO UTC timestamp');
  assert(lines1.some(l => l.startsWith('2026-12-09T23:59Z QUEUE EMPTY: no unstarted lines in queue_1202.txt; 0 Codex running, cap 4')), 'missing QUEUE EMPTY');
  assert(!lines1.some(l => l.includes('3509') || l.includes('OLD_JOB') || l.includes('old ended line')), 'first pass must not replay historical state');

  // Second -Once pass across UTC midnight (2026-12-10T00:02Z):
  // Codex end + preflight death + Neon/DeepSeek log end lines + GPU done + RAM LOW/CAP DOWN + CAP HOLD + RAM CRITICAL + DISK ALERT + ORPHAN.
  put(path.join(pcEvents, 'board_c', 'issue-3510', 'status.json'), JSON.stringify({
    run: 'run-3510-1',
    status: 'pass',
    started: '2026-12-09T23:50:00Z',
    finished: '2026-12-10T00:00:00Z',
    model: 'gpt-5.4',
    branch: 'codex/issue-3510',
    commit: 'abcdef1234567890abcdef1234567890abcdef12',
    reason: 'all checks passed',
    github: { issue: 3510 },
  }));
  put(path.join(pcEvents, 'board_d', 'issue-3511', 'status.json'), JSON.stringify({
    run: 'run-3511-1',
    status: 'failed',
    started: '2026-12-10T00:00:10Z',
    finished: '2026-12-10T00:00:55Z',
    model: 'gpt-5.4',
    branch: 'codex/issue-3511',
    commit: '',
    reason: 'preflight failed',
    github: { issue: 3511 },
  }));
  fs.appendFileSync(neonLog, '2026-12-10T00:01:00Z NEON BUILD ended: #3516 neon/issue-3516, thread t1, branch sha 1111222233334444555566667777888899990000\n');
  put(deepseekLog, '2026-12-10T00:01:30Z run finished cleanly\n');
  put(path.join(pcEvents, 'queue', 'done', 'BAKE3516.bat'), '@echo off\r\n');
  put(capHoldFile, '2\n');
  put(procsFile, JSON.stringify([
    { ProcessId: 100, ParentProcessId: 1, Name: 'cmd.exe', CommandLine: 'cmd.exe /c C:\\vt\\build_d\\tools\\pc\\codex_issue.bat 3511' },
    { ProcessId: 4242, ParentProcessId: 100, Name: 'codex.exe', CommandLine: 'codex.exe exec --model gpt-5.4', WorkingSet64: 1610612736 },
    { ProcessId: 5000, ParentProcessId: 1, Name: 'powershell.exe', CommandLine: 'powershell.exe -File C:\\vt\\tools_live\\cur\\pc\\janitor.ps1 --low-space' },
    { ProcessId: 6001, ParentProcessId: 1, Name: 'powershell.exe', CommandLine: 'powershell.exe -File C:\\vt\\build_c\\tools\\pc\\codex_issue.ps1 run 3512' },
    { ProcessId: 6002, ParentProcessId: 1, Name: 'powershell.exe', CommandLine: 'powershell.exe -File C:\\vt\\build_e\\tools\\pc\\codex_issue.ps1 run 3513' },
    { ProcessId: 6003, ParentProcessId: 1, Name: 'powershell.exe', CommandLine: 'powershell.exe -File C:\\vt\\build_f\\tools\\pc\\codex_issue.ps1 run 3514' },
    { ProcessId: 6004, ParentProcessId: 1, Name: 'powershell.exe', CommandLine: 'powershell.exe -File C:\\vt\\build_g\\tools\\pc\\codex_issue.ps1 run 3515' },
  ]));

  runPs(boardEventsPs1, [
    '-PcRoot', pcEvents,
    '-GhExe', fakeGh,
    '-Once',
  ], {
    FAKE_GH_STATE: evGhState,
    FAKE_GH_LOG: evGhLog,
    PC_TEST_UTC_NOW: '2026-12-10T00:02:00Z',
    PC_TEST_FREE_RAM_GB: '1.5',
    PC_TEST_FREE_DISK_GB: '58.5',
    PC_TEST_PROCESSES_JSON: procsFile,
  });

  const lines2 = fs.readFileSync(eventsOut, 'utf8').trim().split(/\r?\n/);
  assert(lines2.every(l => /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}Z /.test(l)), 'every event line after rollover must carry YYYY-MM-DDTHH:MMZ');
  assert(lines2.includes('2026-12-10T00:02Z CODEX END 3510 on board_c (gpt-5.4): pass, sha abcdef123456, branch codex/issue-3510, PR #3520, 600s; all checks passed'), `missing CODEX END:\n${lines2.join('\n')}`);
  assert(lines2.includes('2026-12-10T00:02Z PREFLIGHT DEATH 3511 on board_d (gpt-5.4): failed, sha none, branch codex/issue-3511, PR none, 45s; preflight failed'), `missing PREFLIGHT DEATH:\n${lines2.join('\n')}`);
  assert(lines2.includes('2026-12-10T00:02Z NEON neon_build_1209: NEON BUILD ended: #3516 neon/issue-3516, thread t1, branch sha 1111222233334444555566667777888899990000'), 'missing NEON log end line');
  assert(lines2.includes('2026-12-10T00:02Z DEEPSEEK deepseek_1209: run finished cleanly'), 'missing DEEPSEEK log end line');
  assert(lines2.includes('2026-12-10T00:02Z GPU END done/BAKE3516.bat'), 'missing GPU END line');
  assert(lines2.includes('2026-12-10T00:02Z RAM LOW: 1.5 GB free, 4 Codex running, cap 4'), 'missing RAM LOW');
  assert(lines2.includes('2026-12-10T00:02Z CAP DOWN: 4 -> 3 (free RAM 1.5 GB)'), 'missing CAP DOWN');
  assert(lines2.includes('2026-12-10T00:02Z CAP HELD: ramp set 3, put back to 2 (Board hold)'), 'missing CAP HELD');
  assert.equal(fs.readFileSync(capFile, 'utf8').trim(), '2', 'queue_max_lanes.txt must reflect cap hold 2');
  assert(lines2.includes('2026-12-10T00:02Z RAM CRITICAL: 1.5 GB free'), 'missing RAM CRITICAL');
  assert(lines2.includes('2026-12-10T00:02Z ORPHAN: codex.exe pid 4242 under build_d agent chain with no live runner (1.5 GB); not killed'), 'missing ORPHAN event');
  assert(lines2.includes('2026-12-10T00:02Z DISK LOW: C: 58.5 GB free'), 'missing DISK LOW');
  const { disk, gpu } = require('../../../tools/pc/facts.json');
  assert(lines2.includes(`2026-12-10T00:02Z DISK ALERT: C: 58.5 GB free, under ${disk.boardAlertGb} GB; janitor processes running: 1; ` +
    `GPU queue default floor is ${disk.floorGb} GB, ${disk.floorGb + gpu.warmSlotGiB} GB during setup before reservations`), 'missing DISK ALERT');

  // Third -Once pass confirms Codex/GPU/log events are not duplicated once persisted in state JSON.
  const countBefore = lines2.length;
  runPs(boardEventsPs1, ['-PcRoot', pcEvents, '-GhExe', fakeGh, '-Once'], {
    FAKE_GH_STATE: evGhState,
    FAKE_GH_LOG: evGhLog,
    PC_TEST_UTC_NOW: '2026-12-10T00:05:00Z',
    PC_TEST_FREE_RAM_GB: '24.0',
    PC_TEST_FREE_DISK_GB: '150.0',
    PC_TEST_PROCESSES_JSON: procsFile,
  });
  const lines3 = fs.readFileSync(eventsOut, 'utf8').trim().split(/\r?\n/);
  assert.equal(lines3.slice(countBefore).filter(l => /CODEX END|PREFLIGHT DEATH|GPU END|NEON neon_build/.test(l)).length, 0, 'persisted state must prevent duplicate end events');
  assert(fs.existsSync(eventsState), 'state file must be written');
  const ghEventCalls = fs.readFileSync(evGhLog, 'utf8').trim().split(/\r?\n/).map(l => JSON.parse(l));
  assert(ghEventCalls.length >= 2 && ghEventCalls.every(a => a[0] === 'api'), 'board_events.ps1 must query PRs via gh api REST only');
  pass('board_events.ps1 ISO UTC date stamping, midnight rollover, event patterns, REST PR lookup, and guards');

  // A standalone watcher must keep alerting even if a tools refresh omitted or damaged facts.json.
  const standalone = put(path.join(fixture, 'standalone', 'board_events.ps1'), fs.readFileSync(boardEventsPs1));
  for (const kind of ['missing', 'broken']) {
    if (kind === 'broken') put(path.join(path.dirname(standalone), 'facts.json'), '{');
    const root = path.join(fixture, kind);
    put(path.join(root, 'board', 'queue_max_lanes.txt'), '4\n');
    runPs(standalone, ['-PcRoot', root, '-GhExe', fakeGh, '-Once'], {
      FAKE_GH_STATE: evGhState, FAKE_GH_LOG: evGhLog, PC_TEST_PROCESSES_JSON: procsFile,
      PC_TEST_UTC_NOW: '2026-12-10T00:02:00Z', PC_TEST_FREE_RAM_GB: '24', PC_TEST_FREE_DISK_GB: '58.5',
    });
    const events = fs.readFileSync(path.join(root, 'board', 'board_events_1203.txt'), 'utf8');
    assert.match(events, /DISK ALERT: C: 58.5 GB free, under 62 GB.*floor is 30 GB, 42 GB during setup/);
  }
  pass('board_events.ps1 preserves disk alerts with missing or broken facts');

  // 3. neon_review_lane.ps1 isolated TEMP fixtures
  const pcReview = path.join(fixture, 'pc_review');
  const revBoard = path.join(pcReview, 'board');
  const revEvents = path.join(revBoard, 'board_events_1203.txt');
  const revLog = path.join(revBoard, 'neon_review_lane.txt');
  const legacySeen = path.join(revBoard, 'neon_review_seen_1209.txt');
  const revSeen = path.join(revBoard, 'neon_review_seen_v2.txt');
  const extraPrsFile = path.join(revBoard, 'review_extra_prs.json');
  const revGhState = path.join(fixture, 'rev_gh_state.json');
  const revGhLog = path.join(fixture, 'rev_gh_log.jsonl');
  const revT3State = path.join(fixture, 'rev_t3_state.json');
  const revT3Log = path.join(fixture, 'rev_t3_log.jsonl');

  // Seed a real local bare origin + t3_neon clone so git fetch origin main & rev-parse FETCH_HEAD run for real.
  const bareOrigin = path.join(fixture, 'origin.git');
  const seedRepo = path.join(fixture, 'seed_repo');
  const t3NeonRepo = path.join(pcReview, 't3_neon');
  runGit(['init', '--bare', bareOrigin]);
  runGit(['init', '-b', 'main', seedRepo]);
  put(path.join(seedRepo, 'README.md'), 'fixture\n');
  runGit(['add', '.'], seedRepo);
  runGit(['commit', '-m', 'seed main'], seedRepo);
  const mainSha = runGit(['rev-parse', 'HEAD'], seedRepo);
  runGit(['remote', 'add', 'origin', bareOrigin], seedRepo);
  runGit(['push', '-q', 'origin', 'main'], seedRepo);
  runGit(['clone', '-q', bareOrigin, t3NeonRepo]);

  const sha3355 = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  const sha3357 = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
  const sha3379 = 'cccccccccccccccccccccccccccccccccccccccc';
  const sha3380 = 'dddddddddddddddddddddddddddddddddddddddd';
  const sha3485 = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
  const sha3501 = '1111111111111111111111111111111111111111';
  const sha3509 = '2222222222222222222222222222222222222222';
  const sha3510 = '3333333333333333333333333333333333333333';
  const sha3511 = '4444444444444444444444444444444444444444';
  const sha3512 = '5555555555555555555555555555555555555555';
  const sha3513 = '6666666666666666666666666666666666666666';

  // Include 102 dummy closed-out/non-matching PRs on page 1 so #3355 and #3485 span page 2 (proving REST pagination!).
  const fillerPrs = [];
  for (let i = 0; i < 100; i++) {
    fillerPrs.push({
      number: 4000 + i,
      state: 'open',
      draft: false,
      head: { ref: `codex/issue-${4000 + i}`, sha: '9999999999999999999999999999999999999999', repo: { full_name: 'rcbailey12/voidsworn' } },
    });
  }

  const openPrsFixture = [
    ...fillerPrs,
    { number: 3501, state: 'open', draft: false, head: { ref: 'neon/issue-3374-look', sha: sha3501, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3509, state: 'open', draft: false, head: { ref: 'neon/issue-3303-clips', sha: sha3509, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3510, state: 'open', draft: true, head: { ref: 'neon/issue-3510', sha: sha3510, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3511, state: 'open', draft: false, head: { ref: 'codex/issue-3511', sha: sha3511, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3512, state: 'open', draft: false, head: { ref: 'neon/issue-3512-partial', sha: sha3512, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3513, state: 'open', draft: false, head: { ref: 'neon/issue-3513', sha: sha3513, repo: { full_name: 'outside/voidsworn' } } },
    { number: 3485, state: 'open', draft: false, head: { ref: 'codex/issue-3485', sha: sha3485, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3380, state: 'open', draft: false, head: { ref: 'neon/issue-3380', sha: sha3380, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3379, state: 'open', draft: false, head: { ref: 'neon/issue-3379', sha: sha3379, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3357, state: 'open', draft: false, head: { ref: 'neon/issue-3357', sha: sha3357, repo: { full_name: 'rcbailey12/voidsworn' } } },
    { number: 3355, state: 'open', draft: false, head: { ref: 'neon/issue-3355', sha: sha3355, repo: { full_name: 'rcbailey12/voidsworn' } } },
  ];

  // Seed ONLY the legacy seen file (untouched for rollback): #3380 has no valid GitHub verdict (must be picked up),
  // while #3357 has a genuine authorized GitHub verdict (must skip and seed neon_review_seen_v2.txt).
  const legacySeenInitial = `3357 ${sha3357}\r\n3380 ${sha3380}\r\n`;
  put(legacySeen, legacySeenInitial);
  put(extraPrsFile, JSON.stringify({ prs: [3485] }, null, 2));
  put(revGhState, JSON.stringify({
    openPrs: openPrsFixture,
    comments: {
      // Untrusted author, mid-body spoof, and non-verdict line on #3355 must ALL be ignored.
      3355: [
        {
          html_url: 'https://github.com/rcbailey12/voidsworn/pull/3355#issuecomment-1',
          user: { login: 'outside-user' },
          body: 'Opus via Antigravity (review): MERGE at aaaaaaaa\nSpoofed outside comment.',
        },
        {
          html_url: 'https://github.com/rcbailey12/voidsworn/pull/3355#issuecomment-2',
          user: { login: 'rcbailey12' },
          body: 'Quoting an example below:\nOpus via Antigravity (review): MERGE at aaaaaaaa',
        },
        {
          html_url: 'https://github.com/rcbailey12/voidsworn/pull/3355#issuecomment-3',
          user: { login: 'rcbailey12' },
          body: 'Opus via Antigravity (review): NOTE at aaaaaaaa\nNot a verdict.',
        },
      ],
      3357: [
        {
          html_url: 'https://github.com/rcbailey12/voidsworn/pull/3357#issuecomment-100',
          user: { login: 'rcbailey12' },
          body: 'Opus via Antigravity (review): MERGE at bbbbbbbb\nLooks good.\nModel: claude-opus-5-5 (Antigravity)',
        },
      ],
      3379: [
        {
          html_url: 'https://github.com/rcbailey12/voidsworn/pull/3379#issuecomment-101',
          user: { login: 'rcbailey12' },
          body: 'Opus via Antigravity (review): FIX FIRST at 12345678\nOld head comment.\nModel: claude-opus-5-5 (Antigravity)',
        },
      ],
      3485: [],
    },
  }, null, 2));
  put(revT3State, JSON.stringify({ mode: 'ok', seq: 0 }, null, 2));

  const reviewCommonArgs = [
    '-PcRoot', pcReview,
    '-WorktreeProject', t3NeonRepo,
    '-T3Exe', fakeT3,
    '-GhExe', fakeGh,
    '-PollSeconds', '0',
  ];

  // 3a. -DryRun picks older unreviewed #3355 across page 2 without mutating seen/events or calling t3.
  const dryRes = runPs(reviewLanePs1, [...reviewCommonArgs, '-DryRun', '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T22:50:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  });
  assert(dryRes.stdout.includes(`DRYRUN PR #3355 neon/issue-3355 ${sha3355}`), `unexpected dry-run stdout: ${dryRes.stdout}`);
  assert(!fs.existsSync(revT3Log), 'dry-run must never invoke t3');
  assert(!fs.existsSync(revEvents), 'dry-run must never write events');
  assert(!fs.existsSync(revSeen), 'dry-run must not create neon_review_seen_v2.txt');
  assert.equal(fs.readFileSync(legacySeen, 'utf8'), legacySeenInitial, 'dry-run must leave legacy seen file untouched');
  pass('neon_review_lane.ps1 -DryRun discovers older unreviewed #3355 across REST pagination without side effects');

  // 3b. RAM and disk gates block below thresholds ((RAM - 1.5) < 8 or (Disk - 4) < 42).
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T22:51:00Z',
    PC_TEST_FREE_RAM_GB: '9.4',
    PC_TEST_FREE_DISK_GB: '120.0',
  });
  assert(!fs.existsSync(revT3Log), 'RAM 9.4 GB ((9.4 - 1.5) = 7.9 < 8) must block start');
  assert(fs.readFileSync(revLog, 'utf8').includes('waiting for room: RAM 9.4 GB, C: 120 GB (PR 3355)'), 'missing RAM wait log');

  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T22:52:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '45.9',
  });
  assert(!fs.existsSync(revT3Log), 'Disk 45.9 GB ((45.9 - 4) = 41.9 < 42) must block start');
  pass('neon_review_lane.ps1 RAM ((free - 1.5) >= 8 GB) and disk ((C: - 4) >= 42 GB) gates');

  // 3c. Exact threshold pass (RAM=9.5, Disk=46.0): reviews #3355, skips #3357 (genuine authorized GitHub verdict at bbbbbbbb
  // seeds neon_review_seen_v2.txt), reviews #3379 (old comment was for 12345678, not cccccccc), picks up legacy seen-only
  // #3380 (present in legacy neon_review_seen_1209.txt with no GitHub verdict), reviews #3485 (from board/review_extra_prs.json),
  // then idles (skipping -look, -clips, -partial, draft, fork, unrelated codex/).
  for (const stamp of ['2026-12-09T22:53:00Z', '2026-12-09T22:54:00Z', '2026-12-09T22:55:00Z', '2026-12-09T22:56:00Z', '2026-12-09T22:57:00Z']) {
    runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
      FAKE_GH_STATE: revGhState,
      FAKE_GH_LOG: revGhLog,
      FAKE_T3_STATE: revT3State,
      FAKE_T3_LOG: revT3Log,
      PC_TEST_UTC_NOW: stamp,
      PC_TEST_FREE_RAM_GB: '9.5',
      PC_TEST_FREE_DISK_GB: '46.0',
    });
  }

  const t3Calls = fs.readFileSync(revT3Log, 'utf8').trim().split(/\r?\n/).map(l => JSON.parse(l));
  const startCalls = t3Calls.filter(c => c.args[0] === 'thread' && c.args[1] === 'start');
  assert.equal(startCalls.length, 4, `expected exactly 4 review starts (#3355, #3379, #3380, #3485), got ${startCalls.length}`);
  assert(startCalls[0].args.includes('Opus review PR 3355 at aaaaaaaa'), '1st review must be #3355');
  assert(startCalls[1].args.includes('Opus review PR 3379 at cccccccc'), '2nd review must be #3379 (skipping genuinely reviewed #3357)');
  assert(startCalls[2].args.includes('Opus review PR 3380 at dddddddd'), '3rd review must pick up legacy seen-only #3380 (no GitHub verdict)');
  assert(startCalls[3].args.includes('Opus review PR 3485 at eeeeeeee'), '4th review must be #3485 from review_extra_prs.json');
  for (const sc of startCalls) {
    assert(sc.args.includes('--provider') && sc.args.includes('antigravity'), 'must pass --provider antigravity');
    assert(sc.args.includes('--model') && sc.args.includes('claude-opus-5-5'), 'must pin --model claude-opus-5-5');
    assert(sc.args.includes('--worktree') && sc.args.includes(mainSha), 'must pass fetched origin/main SHA to --worktree');
    assert(sc.stdin.includes('Opus via Antigravity first-pass PR review'), 'brief header missing on stdin');
    assert(sc.stdin.includes('git fetch origin '), 'brief must fetch immutable SHA');
    assert(sc.stdin.includes('git diff origin/main...'), 'brief must diff immutable SHA against origin/main');
    assert(sc.stdin.includes('R468'), 'brief must include evidence-only rule R468');
    assert(!sc.stdin.includes('gh pr diff'), 'brief must not tell reviewer to use moving gh pr diff');
    assert(sc.stdin.includes('Model: claude-opus-5-5 (Antigravity)'), 'brief model footer missing on stdin');
  }

  const revEventLines = fs.readFileSync(revEvents, 'utf8').trim().split(/\r?\n/);
  assert(revEventLines.every(l => /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}Z /.test(l)), 'every review lane event line must carry full ISO UTC timestamp');
  assert(revEventLines.some(l => l.includes('NEON REVIEW started: PR 3355 at aaaaaaaa, thread thr-1, claude-opus-5-5 via Antigravity')), 'missing started event for #3355');
  assert(revEventLines.some(l => l.includes('NEON REVIEW ended: PR 3355 at aaaaaaaa, thread thr-1, status completed; https://github.com/rcbailey12/voidsworn/pull/3355#issuecomment-9991 Opus via Antigravity (review): MERGE at aaaaaaaa')), 'missing ended event for #3355');

  const seenLines = fs.readFileSync(revSeen, 'utf8').trim().split(/\r?\n/);
  assert(seenLines.includes(`3355 ${sha3355}`), '#3355 must be marked seen in neon_review_seen_v2.txt');
  assert(seenLines.includes(`3357 ${sha3357}`), '#3357 (genuinely reviewed on GitHub) must be seeded into neon_review_seen_v2.txt');
  assert(seenLines.includes(`3379 ${sha3379}`), '#3379 must be marked seen in neon_review_seen_v2.txt');
  assert(seenLines.includes(`3380 ${sha3380}`), 'legacy seen-only #3380 must be picked up, reviewed, and marked seen in neon_review_seen_v2.txt');
  assert(seenLines.includes(`3485 ${sha3485}`), '#3485 must be marked seen in neon_review_seen_v2.txt');
  assert(!seenLines.some(l => /^(3501|3509|3510|3511|3512|3513) /.test(l)), 'excluded PRs must never be reviewed or marked seen');
  assert.equal(fs.readFileSync(legacySeen, 'utf8'), legacySeenInitial, 'legacy neon_review_seen_1209.txt must stay untouched for rollback');
  pass('neon_review_lane.ps1 full REST discovery, filtering, extra list, fresh seen_v2 cutover (legacy seen-only picked up, genuine verdict skipped)');

  // 3d. Quota-stop at start (exit 9, no Gemini fallback, PR NOT marked seen).
  const sha3600 = '7777777777777777777777777777777777777777';
  const ghQuotaState = JSON.parse(fs.readFileSync(revGhState, 'utf8'));
  ghQuotaState.openPrs.push({
    number: 3600,
    state: 'open',
    draft: false,
    head: { ref: 'neon/issue-3600', sha: sha3600, repo: { full_name: 'rcbailey12/voidsworn' } },
  });
  ghQuotaState.comments['3600'] = [
    {
      html_url: 'https://github.com/rcbailey12/voidsworn/pull/3600#issuecomment-50',
      user: { login: 'rcbailey12' },
      body: 'Opus via Antigravity (review): FIX FIRST at 00001111\nOld head comment.\nModel: claude-opus-5-5 (Antigravity)',
    },
  ];
  put(revGhState, JSON.stringify(ghQuotaState, null, 2));
  put(revT3State, JSON.stringify({ mode: 'quota_start', seq: 10 }, null, 2));

  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:00:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 9);

  const afterStartQuotaEvents = fs.readFileSync(revEvents, 'utf8').trim().split(/\r?\n/);
  assert(afterStartQuotaEvents.includes('2026-12-09T23:00Z NEON REVIEW lane stopped: Antigravity Opus quota looks spent at start (PR 3600); no Gemini fallback (Ryan 13:44Z)'), 'missing start quota stop event');
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'quota-stopped PR at start must NOT be marked seen');

  // 3e. Quota-stop after thread ends with no comment for current s8 (even though an older commit 00001111 had a comment!).
  put(revT3State, JSON.stringify({ mode: 'quota_after', seq: 20 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:05:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 9);

  const afterEndQuotaEvents = fs.readFileSync(revEvents, 'utf8').trim().split(/\r?\n/);
  assert(afterEndQuotaEvents.includes('2026-12-09T23:05Z NEON REVIEW lane stopped: Antigravity Opus quota looks spent (PR 3600, thread thr-21); no Gemini fallback (Ryan 13:44Z)'), 'missing post-end quota stop event');
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'quota-stopped PR after end must NOT be marked seen');
  pass('neon_review_lane.ps1 quota-stop exit 9 (at start and post-end with prior-head comment), no Gemini fallback');

  // 3f. Failed T3 start (no threadId, non-quota) and completed thread with NO verdict comment must BOTH keep head UNSEEN.
  put(revT3State, JSON.stringify({ mode: 'fail_start', seq: 30 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:10:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'failed T3 start must NOT mark PR seen');
  assert(fs.readFileSync(revEvents, 'utf8').includes('2026-12-09T23:10Z NEON REVIEW not started: PR 3600 at 77777777'), 'missing not started event');

  put(revT3State, JSON.stringify({ mode: 'no_comment', seq: 40 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:11:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'completed thread with no verdict comment must NOT mark PR seen');
  assert(fs.readFileSync(revLog, 'utf8').includes('PR 3600 at 77777777 left unseen after attempt 1/2 (status completed without valid authorized verdict at 77777777)'), 'missing unseen log after no-comment completion');

  // Untrusted author posting verdict during review must also be rejected and leave PR unseen.
  put(revT3State, JSON.stringify({ mode: 'ok', commentAuthor: 'outside-attacker', seq: 45 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:12:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'untrusted-author verdict comment must NOT mark PR seen');
  pass('neon_review_lane.ps1 failed start, missing verdict, and untrusted-author verdict leave head unseen');

  // 3g. Changed PR head mid-review: stale result discarded, neither head marked seen, next pass picks up new head.
  const sha3600New = '8888888888888888888888888888888888888888';
  put(revT3State, JSON.stringify({ mode: 'head_moved', moveToSha: sha3600New, seq: 50 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:15:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  const staleEvents = fs.readFileSync(revEvents, 'utf8');
  assert(staleEvents.includes('2026-12-09T23:15Z NEON REVIEW stale: PR 3600 head moved from 77777777 to 88888888 during review (thread thr-51); discarding stale result, new head left unseen'), 'missing stale head-moved event');
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600}`), 'moved old head must not be marked seen');
  assert(!fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600New}`), 'moved new head must not be marked seen yet');

  // Next pass picks up the new head sha3600New and marks it seen after valid authorized verdict.
  put(revT3State, JSON.stringify({ mode: 'ok', seq: 60 }, null, 2));
  runPs(reviewLanePs1, [...reviewCommonArgs, '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:16:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  assert(fs.readFileSync(revSeen, 'utf8').includes(`3600 ${sha3600New}`), 'new head after move must be reviewed and marked seen on next pass');
  pass('neon_review_lane.ps1 mid-review head-move discards stale result and reviews new head on next pass');

  // 3h. Defensive catches: literal null in review_extra_prs.json and missing WorktreeProject directory.
  const nullExtraFile = put(path.join(revBoard, 'null_extra_prs.json'), 'null\n');
  const nullDry = runPs(reviewLanePs1, [...reviewCommonArgs, '-ExtraPrsFile', nullExtraFile, '-DryRun', '-Once'], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:17:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  assert(nullDry.stdout.includes('DRYRUN idle'), 'literal null in extra PRs JSON must be handled cleanly');

  const sha3601 = '9999999999999999999999999999999999999998';
  const ghMissingDirState = JSON.parse(fs.readFileSync(revGhState, 'utf8'));
  ghMissingDirState.openPrs.push({
    number: 3601,
    state: 'open',
    draft: false,
    head: { ref: 'neon/issue-3601', sha: sha3601, repo: { full_name: 'rcbailey12/voidsworn' } },
  });
  put(revGhState, JSON.stringify(ghMissingDirState, null, 2));
  const t3LogCountBeforeMissing = fs.readFileSync(revT3Log, 'utf8').trim().split(/\r?\n/).length;
  const missingDir = path.join(fixture, 'does_not_exist_worktree');
  runPs(reviewLanePs1, [
    '-PcRoot', pcReview,
    '-WorktreeProject', missingDir,
    '-T3Exe', fakeT3,
    '-GhExe', fakeGh,
    '-PollSeconds', '0',
    '-Once',
  ], {
    FAKE_GH_STATE: revGhState,
    FAKE_GH_LOG: revGhLog,
    FAKE_T3_STATE: revT3State,
    FAKE_T3_LOG: revT3Log,
    PC_TEST_UTC_NOW: '2026-12-09T23:18:00Z',
    PC_TEST_FREE_RAM_GB: '16.0',
    PC_TEST_FREE_DISK_GB: '120.0',
  }, 0);
  const t3LogCountAfterMissing = fs.readFileSync(revT3Log, 'utf8').trim().split(/\r?\n/).length;
  assert.equal(t3LogCountAfterMissing, t3LogCountBeforeMissing, 'missing WorktreeProject must never run t3 in wrong CWD');
  assert(fs.readFileSync(revLog, 'utf8').includes('Error running git fetch in'), 'missing WorktreeProject must log Push-Location error');

  // Verify every single gh invocation used REST api only (never GraphQL, never gh pr list/view).
  const revGhCalls = fs.readFileSync(revGhLog, 'utf8').trim().split(/\r?\n/).map(l => JSON.parse(l));
  assert(revGhCalls.some(a => a.includes('page=2')), 'must have fetched page 2 of open PRs');
  assert(revGhCalls.every(a => a[0] === 'api' && !a.some(tok => /graphql/i.test(tok))), 'every gh call must be REST gh api');
  pass('neon_review_lane.ps1 null extra-PR JSON guard, missing WorktreeProject guard, and REST-only verification');

  console.log(`PASS: board_events and neon_review_lane PS 5.1 fixtures (${passedChecks}/${passedChecks} checks)`);
} finally {
  removeTestDir(fixture);
}
