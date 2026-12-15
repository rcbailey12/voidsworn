'use strict';
// Issue 3517: Isolated TEMP fixtures for tools/pc/waiter_loop.ps1.
// Runs on Windows PowerShell 5.1 (powershell.exe) locally and pwsh on hosted Linux CI.
// PC SAFETY: uses ONLY an isolated TEMP root with PC_RUNNER_TEST=1 and PC_GPU_MODE=none;
// never reads or writes live queue/, tools_live/, board/, or running waiters.
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { PassThrough } = require('node:stream');
const { spawn } = require('node:child_process');

const ROOT = path.resolve(__dirname, '../../..');
const WAITER_PS1 = path.join(ROOT, 'tools/pc/waiter_loop.ps1');
const jobBatLint = require('./job_bat_lint.js');

const IS_WIN = process.platform === 'win32';
const PS_EXE = IS_WIN ? 'powershell.exe' : 'pwsh';
const ISO_UTC_LINE_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z /;

const tests = [];

function check(label, fn, weight = 1) {
  tests.push({ index: tests.length, label, fn, weight });
}

function isTruthyEnv(val) {
  if (val === undefined || val === null) return false;
  const s = String(val).trim().toLowerCase();
  return s !== '' && s !== '0' && s !== 'false' && s !== 'no' && s !== 'off';
}

function resolveConcurrency() {
  const raw = process.env.WAITER_TESTS_CONCURRENCY;
  if (raw !== undefined && String(raw).trim() !== '') {
    const parsed = Number.parseInt(String(raw).trim(), 10);
    if (Number.isFinite(parsed)) return Math.max(1, parsed);
  }
  const cpus = (os.cpus() || []).length;
  // Cap default internal concurrency to 2 on CI so waiter_loop_tests does not oversubscribe
  // the 4-vCPU runner alongside sibling run_all_checks.js workers (such as relay_push_tests).
  const defaultCap = (isTruthyEnv(process.env.GITHUB_ACTIONS) || isTruthyEnv(process.env.CI)) ? 2 : 3;
  return Math.min(defaultCap, Math.max(1, cpus));
}

function runCmdAsync(exe, args, opts = {}) {
  return new Promise((resolve) => {
    const { timeout, encoding, ...spawnOpts } = opts;
    const child = spawn(exe, args, {
      windowsHide: true,
      stdio: ['ignore', 'pipe', 'pipe'],
      ...spawnOpts,
    });
    let stdout = '';
    let stderr = '';
    let settled = false;
    let timedOut = false;
    let timer = null;

    const finish = (result) => {
      if (settled) return;
      settled = true;
      if (timer) clearTimeout(timer);
      resolve(result);
    };

    if (child.stdout) {
      child.stdout.setEncoding(encoding || 'utf8');
      child.stdout.on('data', (chunk) => { stdout += chunk; });
    }
    if (child.stderr) {
      child.stderr.setEncoding(encoding || 'utf8');
      child.stderr.on('data', (chunk) => { stderr += chunk; });
    }

    if (timeout && timeout > 0) {
      timer = setTimeout(() => {
        timedOut = true;
        try { child.kill('SIGKILL'); } catch {}
        const err = new Error(`Command timed out after ${timeout} ms: ${exe} ${args.join(' ')}`);
        err.code = 'ETIMEDOUT';
        finish({ status: null, signal: 'SIGKILL', stdout, stderr, error: err });
      }, timeout);
    }

    child.on('error', (err) => {
      finish({ status: null, signal: null, stdout, stderr, error: err });
    });

    child.on('close', (code, signal) => {
      if (timedOut) return;
      finish({ status: code, signal, stdout, stderr, error: null });
    });
  });
}

async function runRegisteredTests() {
  const concurrency = Math.min(Math.max(1, tests.length), resolveConcurrency());
  // Run heaviest groups first when running in parallel so makespan stays balanced across workers without late stragglers.
  const queue = concurrency > 1
    ? tests.slice().sort((a, b) => (b.weight - a.weight) || (b.index - a.index))
    : tests.slice();
  const results = new Array(tests.length);
  let cursor = 0;

  async function worker() {
    while (true) {
      const pos = cursor++;
      if (pos >= queue.length) return;
      const entry = queue[pos];
      try {
        await entry.fn();
        results[entry.index] = { label: entry.label, ok: true, error: null };
      } catch (err) {
        results[entry.index] = { label: entry.label, ok: false, error: err };
      }
    }
  }

  const workers = [];
  for (let i = 0; i < concurrency; i++) {
    workers.push(worker());
  }
  await Promise.allSettled(workers);

  let passed = 0;
  let failed = 0;
  for (const res of results) {
    if (!res) {
      failed++;
      console.error('FAIL <missing test result>');
      continue;
    }
    if (res.ok) {
      passed++;
      console.log('PASS ' + res.label);
    } else {
      failed++;
      const err = res.error;
      console.error('FAIL ' + res.label + ': ' + (err && err.stack ? err.stack : String(err)));
    }
  }
  return { passed, failed };
}

function writeExecutableShim(binDir, name, nodeScriptPath) {
  if (IS_WIN) {
    const cmdPath = path.join(binDir, name + '.cmd');
    const content = `@echo off\r\n"${process.execPath}" "${nodeScriptPath}" %*\r\nexit /b %ERRORLEVEL%\r\n`;
    fs.writeFileSync(cmdPath, content, 'ascii');
    return cmdPath;
  }
  const shPath = path.join(binDir, name);
  const content = `#!/bin/sh\nexec "${process.execPath}" "${nodeScriptPath}" "$@"\n`;
  fs.writeFileSync(shPath, content, 'utf8');
  fs.chmodSync(shPath, 0o755);
  return shPath;
}

function createFixture(baseTmp, name, opts = {}) {
  const dir = path.join(baseTmp, name);
  const vt = path.join(dir, 'vt');
  const board = path.join(vt, 'board');
  const queueDir = path.join(vt, 'queue');
  const fakeBin = path.join(dir, 'fakebin');
  const t3Repo = path.join(vt, 't3_neon');
  const statePath = path.join(dir, 'shim_state.json');

  for (const d of [
    board,
    path.join(board, 'repo'),
    queueDir,
    path.join(queueDir, 'running'),
    path.join(queueDir, 'done'),
    path.join(queueDir, 'failed'),
    fakeBin,
    t3Repo,
  ]) {
    fs.mkdirSync(d, { recursive: true });
  }

  const initialState = {
    branches: {},
    relayBranches: {},
    checkRuns: {},
    pulls: {},
    repoCommits: {},
    repoFiles: {},
    localBranches: [],
    t3StartThreadId: 'thr_fake_001',
    t3Status: 'completed',
    t3ActiveRunId: '',
    t3Calls: [],
    relayPushMode: 'ok',
    relayPushSha: '',
    relay2PushMode: 'ok',
    relay2PushSha: '',
    relayCalls: [],
  };
  fs.writeFileSync(statePath, JSON.stringify(initialState, null, 2), 'utf8');

  // Fake gh shim (REST API only, supports optional sleep/marker for timeout & lock tests)
  const ghJs = path.join(dir, 'fake_gh.js');
  fs.writeFileSync(ghJs, `'use strict';
const fs = require('fs');
const state = JSON.parse(fs.readFileSync(process.env.FAKE_SHIM_STATE, 'utf8'));
const args = process.argv.slice(2);
if (args[0] !== 'api' || !args[1]) {
  process.stderr.write('unexpected gh args: ' + args.join(' ') + '\\n');
  process.exit(2);
}
const endpoint = args[1];
// checkRuns lists newest first. Keep older runs in the response to catch any-green scans.
const url = new URL(endpoint, 'https://fixture.invalid/');
if (state.recordGh) fs.appendFileSync(process.env.FAKE_SHIM_STATE + '.calls', JSON.stringify(args) + '\\n');
const comparison = url.pathname.split('/compare/')[1];
if (comparison) {
  const result = state.comparisons?.[comparison];
  if (!result) process.exit(1);
  process.stdout.write(JSON.stringify(result));
  process.exit(0);
}
const comments = url.pathname.match(/\\/issues\\/(\\d+)\\/comments$/);
if (comments && args.includes('--paginate') && args.includes('--slurp')) {
  const pages = state.comments?.[comments[1]];
  if (!pages) process.exit(1);
  process.stdout.write(JSON.stringify(pages));
  process.exit(0);
}
const runs = Object.entries(state.checkRuns).flatMap(([pin, rows]) => rows.map(r => ({ pin, ...r })));
let m = url.pathname.match(/\\/actions\\/workflows\\/checks\\.yml\\/runs$/);
if (m) {
  const pin = url.searchParams.get('head_sha');
  const branch = url.searchParams.get('branch');
  const workflow_runs = runs.filter(r => r.pin === pin).map(r => ({
    id: runs.indexOf(r) + 1, run_attempt: r.attempt || 1,
    head_sha: r.sha || pin, head_branch: r.branch || branch, status: r.status, conclusion: r.conclusion,
  }));
  process.stdout.write(JSON.stringify({ workflow_runs }));
  process.exit(0);
}
m = url.pathname.match(/\\/actions\\/runs\\/(\\d+)\\/attempts\\/(\\d+)\\/jobs$/);
if (m && args.includes('--paginate') && args.includes('--slurp')) {
  const r = runs[Number(m[1]) - 1];
  if (!r || Number(m[2]) !== (r.attempt || 1)) process.exit(2);
  process.stdout.write(JSON.stringify([{ jobs: [] }, { jobs: [{ ...r, head_sha: r.jobSha || r.pin }] }]));
  process.exit(0);
}
m = /^repos\\/[^/]+\\/[^/]+\\/pulls\\/(\\d+)$/.exec(endpoint);
if (m) {
  const pr = state.pulls[m[1]];
  if (pr && pr._hangMs) {
    if (pr._markerFile) fs.writeFileSync(pr._markerFile, String(process.pid), 'utf8');
    setTimeout(() => { process.stdout.write(JSON.stringify({ state: 'open', merged: false, merged_at: null }) + '\\n'); process.exit(0); }, pr._hangMs);
    return;
  }
  if (!pr || pr._error) { process.stderr.write((pr && pr._error) || 'PR not found\\n'); process.exit(1); }
  process.stdout.write(JSON.stringify(pr) + '\\n');
  process.exit(0);
}
process.stderr.write('unknown gh api endpoint: ' + endpoint + '\\n');
process.exit(1);
`, 'utf8');

  // Fake git shim (supports optional fetch delay/marker for cancel-during-preflight tests)
  const gitJs = path.join(dir, 'fake_git.js');
  fs.writeFileSync(gitJs, `'use strict';
const fs = require('fs');
const state = JSON.parse(fs.readFileSync(process.env.FAKE_SHIM_STATE, 'utf8'));
const args = process.argv.slice(2);
let i = 0;
if (args[i] === '-C') i += 2;
const cmd = args[i];
const rest = args.slice(i + 1);
if (cmd === 'ls-remote') {
  const url = rest[0] || '';
  const ref = rest[1] || '';
  const br = ref.replace(/^refs\\/heads\\//, '');
  if (url.includes('relay-2')) {
    const sha = state.relayBranches[br];
    if (sha === 'FATAL') { process.stderr.write('fatal: simulated relay ls-remote error\\n'); process.exit(128); }
    if (sha) process.stdout.write(sha + '\\t' + ref + '\\n');
    process.exit(0);
  }
  const sha = state.branches[br];
  if (sha === 'FATAL') { process.stderr.write('fatal: simulated repo ls-remote error\\n'); process.exit(128); }
  if (sha) process.stdout.write(sha + '\\t' + ref + '\\n');
  process.exit(0);
}
if (cmd === 'fetch') {
  if (state.gitFetchReleaseFile) {
    if (state.gitFetchMarkerFile) fs.writeFileSync(state.gitFetchMarkerFile, String(process.pid), 'utf8');
    const maxWaitMs = Number(state.gitFetchMaxWaitMs) || 20000;
    const deadline = Date.now() + maxWaitMs;
    const poll = () => {
      if (fs.existsSync(state.gitFetchReleaseFile) || Date.now() >= deadline) process.exit(0);
      setTimeout(poll, 50);
    };
    poll();
    return;
  }
  if (state.gitFetchDelayMs) {
    if (state.gitFetchMarkerFile) fs.writeFileSync(state.gitFetchMarkerFile, String(process.pid), 'utf8');
    setTimeout(() => process.exit(0), state.gitFetchDelayMs);
    return;
  }
  process.exit(0);
}
if (cmd === 'rev-parse') {
  const target = rest[0] || '';
  if (target === 'FETCH_HEAD' || target === 'origin/main') {
    const sha = state.branches['main'] || 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    process.stdout.write(sha + '\\n');
    process.exit(0);
  }
  const clean = target.replace(/\\^?\\{commit\\}$/, '');
  if (state.repoCommits[clean]) {
    process.stdout.write(clean + '\\n');
    process.exit(0);
  }
  process.stderr.write('fatal: bad revision ' + target + '\\n');
  process.exit(128);
}
if (cmd === 'show') {
  const spec = rest[0] || '';
  if (Object.prototype.hasOwnProperty.call(state.repoFiles, spec)) {
    process.stdout.write(state.repoFiles[spec]);
    process.exit(0);
  }
  process.stderr.write('fatal: path not found ' + spec + '\\n');
  process.exit(128);
}
if (cmd === 'branch' && rest[0] === '--list') {
  const br = rest[1] || '';
  if ((state.localBranches || []).includes(br)) process.stdout.write('  ' + br + '\\n');
  process.exit(0);
}
process.stderr.write('unexpected git args: ' + args.join(' ') + '\\n');
process.exit(1);
`, 'utf8');

  // Fake t3 shim (supports optional stalled-stdin mode and deterministic release gate for phase-claim tests)
  const t3Js = path.join(dir, 'fake_t3.js');
  fs.writeFileSync(t3Js, `'use strict';
const fs = require('fs');
const statePath = process.env.FAKE_SHIM_STATE;
const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
const args = process.argv.slice(2);
if (state.t3StallStdinMs && args[0] === 'thread' && args[1] === 'start') {
  if (state.t3StallMarkerFile) fs.writeFileSync(state.t3StallMarkerFile, String(process.pid), 'utf8');
  setTimeout(() => process.exit(0), state.t3StallStdinMs);
  return;
}
function finishT3() {
  const freshState = JSON.parse(fs.readFileSync(statePath, 'utf8'));
  let stdin = '';
  try { stdin = fs.readFileSync(0, 'utf8'); } catch {}
  freshState.t3Calls.push({ cwd: process.cwd(), args, stdin });
  fs.writeFileSync(statePath, JSON.stringify(freshState, null, 2), 'utf8');
  if (args[0] === 'thread' && args[1] === 'start') {
    process.stdout.write(JSON.stringify({ threadId: freshState.t3StartThreadId }) + '\\n');
    process.exit(0);
  }
  if (args[0] === 'thread' && args[1] === 'show') {
    process.stdout.write(JSON.stringify({ thread: { id: args[2], status: freshState.t3Status, activeRunId: freshState.t3ActiveRunId } }) + '\\n');
    process.exit(0);
  }
  process.stderr.write('unexpected t3 args: ' + args.join(' ') + '\\n');
  process.exit(1);
}
if (state.t3StartReleaseFile && args[0] === 'thread' && args[1] === 'start') {
  if (state.t3StartMarkerFile) fs.writeFileSync(state.t3StartMarkerFile, String(process.pid), 'utf8');
  const maxWaitMs = Number(state.t3StartMaxWaitMs) || 20000;
  const deadline = Date.now() + maxWaitMs;
  const poll = () => {
    if (fs.existsSync(state.t3StartReleaseFile) || Date.now() >= deadline) { finishT3(); return; }
    setTimeout(poll, 50);
  };
  poll();
  return;
}
finishT3();
`, 'utf8');

  // Fake relay_push and relay2_push_1207 helpers (supports optional deterministic release gate + call log).
  // Use real .ps1 helpers when opts.usePs1Relay is true (Groups 2 & 3) to keep Invoke-ScriptOrCmd's .ps1 branch tested
  // for both relay_push.ps1 and relay2_push_1207.ps1, and fast Node executable shims elsewhere to avoid ~40 nested
  // PowerShell cold-starts.
  const relayCallsPath = path.join(dir, 'relay_calls.jsonl');
  let relay1Cmd;
  let relay2Cmd;
  if (opts && opts.usePs1Relay) {
    const relay1Ps1 = path.join(dir, 'fake_relay_push.ps1');
    fs.writeFileSync(relay1Ps1, `param([string]$Job, [string]$Attempt, [string]$Mode = 'results')
$callObj = [ordered]@{ helper = 'relay1'; job = $Job; attempt = $Attempt; mode = $Mode }
[IO.File]::AppendAllText($env:FAKE_RELAY_CALLS, (($callObj | ConvertTo-Json -Compress) + "\`n"), (New-Object System.Text.UTF8Encoding($false)))
$st = Get-Content -LiteralPath $env:FAKE_SHIM_STATE -Raw | ConvertFrom-Json
if ($st.relayReleaseFile) {
  if ($st.relayMarkerFile) { [IO.File]::WriteAllText([string]$st.relayMarkerFile, [string]$PID) }
  $maxMs = if ($st.relayMaxWaitMs) { [int]$st.relayMaxWaitMs } else { 20000 }
  $deadline = [DateTime]::UtcNow.AddMilliseconds($maxMs)
  while (-not (Test-Path -LiteralPath ([string]$st.relayReleaseFile) -PathType Leaf) -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 50
  }
  $st = Get-Content -LiteralPath $env:FAKE_SHIM_STATE -Raw | ConvertFrom-Json
}
$tag = "pc-out-$Job"
if ($st.relayPushMode -eq 'fail') {
  Write-Output "relay error: simulated failure"
  exit 1
}
if ($st.relayPushMode -eq 'empty') {
  Write-Output "relay done with no sha"
  exit 0
}
$sha = [string]$st.relayPushSha
Write-Output "relayed: 2 file(s) on $tag at $sha; 0 over 10 MB listed as skipped"
exit 0
`, 'utf8');

    const relay2Ps1 = path.join(dir, 'fake_relay2_push.ps1');
    fs.writeFileSync(relay2Ps1, `param([string]$Src, [string]$Branch)
$callObj = [ordered]@{ helper = 'relay2'; src = $Src; branch = $Branch }
[IO.File]::AppendAllText($env:FAKE_RELAY_CALLS, (($callObj | ConvertTo-Json -Compress) + "\`n"), (New-Object System.Text.UTF8Encoding($false)))
$st = Get-Content -LiteralPath $env:FAKE_SHIM_STATE -Raw | ConvertFrom-Json
if ($st.relay2PushMode -eq 'fail') {
  Write-Output "RELAY2 FAILED $Branch simulated"
  exit 1
}
if ($st.relay2PushMode -eq 'empty') {
  Write-Output "RELAY2 OK $Branch"
  exit 0
}
$sha = [string]$st.relay2PushSha
Write-Output "RELAY2 OK $Branch $sha 2"
exit 0
`, 'utf8');
    relay1Cmd = relay1Ps1;
    relay2Cmd = relay2Ps1;
  } else {
    const relay1Js = path.join(dir, 'fake_relay_push.js');
    fs.writeFileSync(relay1Js, `'use strict';
const fs = require('fs');
const args = process.argv.slice(2);
let job = '', attempt = '', mode = 'results';
for (let i = 0; i < args.length; i++) {
  const k = String(args[i] || '').toLowerCase();
  if (k === '-job' && i + 1 < args.length) job = args[++i];
  else if (k === '-attempt' && i + 1 < args.length) attempt = args[++i];
  else if (k === '-mode' && i + 1 < args.length) mode = args[++i];
}
fs.appendFileSync(process.env.FAKE_RELAY_CALLS, JSON.stringify({ helper: 'relay1', job, attempt, mode }) + '\\n', 'utf8');
function finishRelay1() {
  const st = JSON.parse(fs.readFileSync(process.env.FAKE_SHIM_STATE, 'utf8'));
  const tag = 'pc-out-' + job;
  if (st.relayPushMode === 'fail') {
    process.stdout.write('relay error: simulated failure\\n');
    process.exit(1);
  }
  if (st.relayPushMode === 'empty') {
    process.stdout.write('relay done with no sha\\n');
    process.exit(0);
  }
  const sha = String(st.relayPushSha || '');
  process.stdout.write('relayed: 2 file(s) on ' + tag + ' at ' + sha + '; 0 over 10 MB listed as skipped\\n');
  process.exit(0);
}
const st0 = JSON.parse(fs.readFileSync(process.env.FAKE_SHIM_STATE, 'utf8'));
if (st0.relayReleaseFile) {
  if (st0.relayMarkerFile) fs.writeFileSync(String(st0.relayMarkerFile), String(process.pid), 'utf8');
  const maxMs = Number(st0.relayMaxWaitMs) || 20000;
  const deadline = Date.now() + maxMs;
  const poll = () => {
    if (fs.existsSync(String(st0.relayReleaseFile)) || Date.now() >= deadline) { finishRelay1(); return; }
    setTimeout(poll, 50);
  };
  poll();
} else {
  finishRelay1();
}
`, 'utf8');

    const relay2Js = path.join(dir, 'fake_relay2_push.js');
    fs.writeFileSync(relay2Js, `'use strict';
const fs = require('fs');
const args = process.argv.slice(2);
let src = '', branch = '';
for (let i = 0; i < args.length; i++) {
  const k = String(args[i] || '').toLowerCase();
  if (k === '-src' && i + 1 < args.length) src = args[++i];
  else if (k === '-branch' && i + 1 < args.length) branch = args[++i];
}
fs.appendFileSync(process.env.FAKE_RELAY_CALLS, JSON.stringify({ helper: 'relay2', src, branch }) + '\\n', 'utf8');
const st = JSON.parse(fs.readFileSync(process.env.FAKE_SHIM_STATE, 'utf8'));
if (st.relay2PushMode === 'fail') {
  process.stdout.write('RELAY2 FAILED ' + branch + ' simulated\\n');
  process.exit(1);
}
if (st.relay2PushMode === 'empty') {
  process.stdout.write('RELAY2 OK ' + branch + '\\n');
  process.exit(0);
}
const sha = String(st.relay2PushSha || '');
process.stdout.write('RELAY2 OK ' + branch + ' ' + sha + ' 2\\n');
process.exit(0);
`, 'utf8');
    relay1Cmd = writeExecutableShim(fakeBin, 'fake_relay_push', relay1Js);
    relay2Cmd = writeExecutableShim(fakeBin, 'fake_relay2_push', relay2Js);
  }

  const ghShim = writeExecutableShim(fakeBin, 'gh', ghJs);
  const gitShim = writeExecutableShim(fakeBin, 'git', gitJs);
  const t3Shim = writeExecutableShim(fakeBin, 't3', t3Js);

  function readState() {
    return JSON.parse(fs.readFileSync(statePath, 'utf8'));
  }
  function updateState(fn) {
    const s = readState();
    fn(s);
    fs.writeFileSync(statePath, JSON.stringify(s, null, 2), 'utf8');
  }

  async function runWaiter(args, extraEnv = {}) {
    const psArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
    psArgs.push('-File', opts.waiterScript || WAITER_PS1, '-PcRoot', vt, ...args);
    const sep = IS_WIN ? ';' : ':';
    const env = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_TEST_ROOT: vt,
      PC_WAITER_FAKE_FREE_GB: '100',
      PC_WAITER_RELAY_PUSH: relay1Cmd,
      PC_WAITER_RELAY2_PUSH: relay2Cmd,
      PC_WAITER_T3_CMD: t3Shim,
      FAKE_SHIM_STATE: statePath,
      FAKE_RELAY_CALLS: relayCallsPath,
      PATH: fakeBin + sep + (process.env.PATH || ''),
      ...extraEnv,
    };
    const r = await runCmdAsync(PS_EXE, psArgs, {
      cwd: dir,
      env,
      encoding: 'utf8',
      windowsHide: true,
      timeout: 120000,
    });
    assert.ifError(r.error);
    return { status: r.status, stdout: r.stdout || '', stderr: r.stderr || '', out: (r.stdout || '') + (r.stderr || '') };
  }

  async function addSpecsBatch(specPaths, nowUtc = '') {
    return runBatchAddRequest(vt, specPaths, nowUtc);
  }

  function readRegistry() {
    const p = path.join(board, 'waiters.json');
    return JSON.parse(fs.readFileSync(p, 'utf8'));
  }

  function readEvents() {
    const p = path.join(board, 'board_events_1203.txt');
    if (!fs.existsSync(p)) return [];
    return fs.readFileSync(p, 'utf8').split(/\r?\n/).filter(Boolean);
  }

  function readRelayCalls() {
    if (!fs.existsSync(relayCallsPath)) return [];
    return fs.readFileSync(relayCallsPath, 'utf8').split(/\r?\n/).filter(Boolean).map(l => JSON.parse(l));
  }

  return { dir, vt, board, queueDir, t3Repo, statePath, relayCallsPath, ghShim, gitShim, t3Shim, relay1Cmd, relay2Cmd, readState, updateState, runWaiter, addSpecsBatch, readRegistry, readEvents, readRelayCalls };
}

const tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'waiter-loop-3517-'));

// Persistent -Library helper process for pure fixture setup Add-Waiter calls.
// Loads tools/pc/waiter_loop.ps1 -Library ONCE per suite run instead of cold-starting
// PowerShell ~39 times for non-CLI fixture registration. Every real CLI -Add / -Once /
// -Cancel / -List contract test still spawns a fresh CLI process via runWaiter().
// Fail-closed protocol: every request carries a monotonic positive integer reqId that the
// worker echoes on its __BATCH_ADD_RESP__ line. On timeout, unexpected exit, or missing /
// mismatched reqId, the worker is retired (handlers disconnected, pipes destroyed, child
// killed, batchWorker cleared) BEFORE pumping the next queued request on a fresh worker.
let batchWorkerScriptPath = null;

function ensureBatchWorkerScript() {
  if (batchWorkerScriptPath && fs.existsSync(batchWorkerScriptPath)) return batchWorkerScriptPath;
  const scriptPath = path.join(tmpRoot, 'batch_add_worker.ps1');
  // Parameter names MUST NOT shadow waiter_loop.ps1 top-level param names ($PcRoot, $NowUtc) when dot-sourced.
  fs.writeFileSync(scriptPath, [
    'param([string]$WaiterPs1)',
    '$ErrorActionPreference = "Stop"',
    '$utf8 = New-Object System.Text.UTF8Encoding($false)',
    '$inReader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), $utf8)',
    '$outWriter = New-Object System.IO.StreamWriter([Console]::OpenStandardOutput(), $utf8)',
    '$outWriter.AutoFlush = $true',
    '. $WaiterPs1 -Library',
    '$outWriter.WriteLine("__BATCH_ADD_READY__")',
    'while ($true) {',
    '  $line = $inReader.ReadLine()',
    '  if ($null -eq $line) { break }',
    '  if ([string]::IsNullOrWhiteSpace($line)) { continue }',
    '  $reqId = $null',
    '  try {',
    '    $req = ConvertFrom-JsonStrict -Text $line -Context "batch_add_worker_req"',
    '    if (-not $req.Contains("reqId") -or $null -eq $req["reqId"]) { throw "reqId is required" }',
    '    $reqId = [int64]$req["reqId"]',
    '    if ($reqId -le 0) { throw "reqId must be a positive integer" }',
    '    $targetRoot = [string]$req["root"]',
    '    $targetNow = if ($req.Contains("nowUtc")) { [string]$req["nowUtc"] } else { "" }',
    '    if ([string]::IsNullOrWhiteSpace($targetRoot)) { throw "TargetRoot is required" }',
    '    $cfg = Get-WaiterConfig -Root $targetRoot -NowOverride $targetNow',
    '    foreach ($sp in @($req["specs"])) {',
    '      $spStr = [string]$sp',
    '      if ([string]::IsNullOrWhiteSpace($spStr)) { continue }',
    '      $raw = [IO.File]::ReadAllText($spStr, $script:Utf8NoBom)',
    '      $spec = ConvertFrom-JsonStrict -Text $raw -Context $spStr',
    '      $null = Add-Waiter -Spec $spec -Cfg $cfg',
    '    }',
    '    $outWriter.WriteLine("__BATCH_ADD_RESP__:" + (([ordered]@{ reqId = $reqId; ok = $true }) | ConvertTo-Json -Compress))',
    '  } catch {',
    '    $errMsg = ($_.Exception.Message -replace "[\\r\\n]+", " ")',
    '    $outWriter.WriteLine("__BATCH_ADD_RESP__:" + (([ordered]@{ reqId = $reqId; ok = $false; error = $errMsg }) | ConvertTo-Json -Compress))',
    '  }',
    '}',
  ].join('\r\n') + '\r\n', 'utf8');
  batchWorkerScriptPath = scriptPath;
  return scriptPath;
}

function spawnDefaultBatchAddWorker() {
  const scriptPath = ensureBatchWorkerScript();
  const psArgs = ['-NoProfile', '-NonInteractive'];
  if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
  psArgs.push('-File', scriptPath, '-WaiterPs1', WAITER_PS1);
  return spawn(PS_EXE, psArgs, {
    cwd: tmpRoot,
    env: {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_TEST_ROOT: tmpRoot,
      PC_WAITER_FAKE_FREE_GB: '100',
    },
    windowsHide: true,
    stdio: ['pipe', 'pipe', 'pipe'],
  });
}

function createBatchAddWorkerPool(opts = {}) {
  const spawnWorker = opts.spawnWorker || spawnDefaultBatchAddWorker;
  const defaultReadyTimeoutMs = Number.isFinite(opts.readyTimeoutMs) ? opts.readyTimeoutMs : 120000;
  const defaultRequestTimeoutMs = Number.isFinite(opts.requestTimeoutMs) ? opts.requestTimeoutMs : 120000;
  const retireGraceMs = Number.isFinite(opts.retireGraceMs) ? opts.retireGraceMs : 3000;

  let batchWorker = null;
  let poolQueue = Promise.resolve();
  let nextReqId = 0;
  let nextWorkerId = 0;
  let poolPoisonError = null;
  const retiringWorkers = new Set();

  function isChildExited(state) {
    return Boolean(
      state.exited
      || state.child.exitCode != null
      || state.child.signalCode != null
    );
  }

  function detachListeners(state) {
    if (state.child.stdout && state.onStdout) {
      state.child.stdout.off('data', state.onStdout);
      state.onStdout = null;
    }
    if (state.child.stderr && state.onStderr) {
      state.child.stderr.off('data', state.onStderr);
      state.onStderr = null;
    }
    if (state.child.stdin && state.onStdinError) {
      state.child.stdin.off('error', state.onStdinError);
      state.onStdinError = null;
    }
    if (state.onError) {
      state.child.off('error', state.onError);
      state.onError = null;
    }
    if (state.onClose) {
      state.child.off('close', state.onClose);
      state.onClose = null;
    }
    // Keep harmless no-op error listeners so post-retirement kill/destroy cannot raise uncaught errors.
    if (!state.errorMuted) {
      state.errorMuted = true;
      state.child.on('error', () => {});
      if (state.child.stdin) state.child.stdin.on('error', () => {});
      if (state.child.stdout) state.child.stdout.on('error', () => {});
      if (state.child.stderr) state.child.stderr.on('error', () => {});
    }
  }

  function retireWorker(state, err) {
    if (!state) return Promise.resolve();
    if (state.retirePromise) return state.retirePromise;

    state.retired = true;
    state.closed = true;
    if (batchWorker === state) {
      batchWorker = null;
    }

    // Disconnect stdout/stderr/lifecycle handlers synchronously before killing or yielding.
    detachListeners(state);

    let pendingRejectReady = null;
    if (state.rejectReady) {
      clearTimeout(state.readyTimer);
      pendingRejectReady = state.rejectReady;
      state.resolveReady = null;
      state.rejectReady = null;
    }

    let pendingReq = null;
    if (state.pending) {
      pendingReq = state.pending;
      state.pending = null;
      clearTimeout(pendingReq.timer);
    }

    try { if (state.child.stdin) state.child.stdin.destroy(); } catch {}
    try { if (state.child.stdout) state.child.stdout.destroy(); } catch {}
    try { if (state.child.stderr) state.child.stderr.destroy(); } catch {}

    let killResult = null;
    let killThrew = false;
    let killErr = null;
    if (!isChildExited(state)) {
      try {
        killResult = state.child.kill('SIGKILL');
      } catch (kErr) {
        killThrew = true;
        killErr = kErr;
      }
    }

    const waitForTermination = isChildExited(state)
      ? Promise.resolve({ confirmed: true, poisonErr: null })
      : new Promise((resolve) => {
          let settled = false;
          const finish = (confirmed) => {
            if (settled) return;
            settled = true;
            clearTimeout(grace);
            if (confirmed) {
              resolve({ confirmed: true, poisonErr: null });
              return;
            }
            const killDetail = killThrew
              ? `kill threw: ${killErr && killErr.message ? killErr.message : String(killErr)}`
              : (killResult === false ? 'kill returned false' : 'child did not emit exit/close');
            const poisonErr = new Error(
              `batch_add_worker retirement failed: child exit not confirmed within ${retireGraceMs} ms (worker #${state.id}, pid=${state.child.pid}, ${killDetail})`
            );
            poisonErr.code = 'ERETIREFAIL';
            resolve({ confirmed: false, poisonErr });
          };
          const grace = setTimeout(() => {
            finish(isChildExited(state));
          }, retireGraceMs);
          state.exitPromise.then(() => {
            finish(true);
          });
        });

    const finalErr = err || new Error('batch_add_worker retired');
    const p = waitForTermination.then((res) => {
      if (!res.confirmed && !poolPoisonError) {
        poolPoisonError = res.poisonErr;
      }
      if (pendingRejectReady) pendingRejectReady(finalErr);
      if (pendingReq) pendingReq.reject(finalErr);
      if (!res.confirmed) {
        throw res.poisonErr;
      }
    });

    state.retirePromise = p;
    retiringWorkers.add(p);
    // Keep p itself rejected for callers awaiting retirement, while preventing unhandledRejection
    // when retireWorker is invoked from timer or event callbacks.
    p.then(
      () => { retiringWorkers.delete(p); },
      () => { retiringWorkers.delete(p); }
    );
    return p;
  }

  function ensureWorker() {
    if (poolPoisonError) {
      return Promise.reject(poolPoisonError);
    }
    if (batchWorker && !batchWorker.retired && !batchWorker.closed) {
      return batchWorker.readyPromise;
    }

    const child = spawnWorker();
    let resolveExit;
    const exitPromise = new Promise((resolve) => { resolveExit = resolve; });

    const state = {
      id: ++nextWorkerId,
      child,
      buf: '',
      stderr: '',
      closed: false,
      retired: false,
      exited: false,
      exitCode: null,
      signalCode: null,
      errorMuted: false,
      pending: null,
      readyPromise: null,
      resolveReady: null,
      rejectReady: null,
      readyTimer: null,
      retirePromise: null,
      exitPromise,
      onStdout: null,
      onStderr: null,
      onStdinError: null,
      onError: null,
      onClose: null,
    };

    const markExited = (code, signal) => {
      if (state.exited) return;
      state.exited = true;
      state.exitCode = code;
      state.signalCode = signal;
      resolveExit();
    };
    child.once('exit', (code, signal) => markExited(code, signal));
    child.once('close', (code, signal) => markExited(code, signal));
    child.once('error', () => {
      if (child.pid === undefined) markExited(null, null);
    });

    state.readyPromise = new Promise((resolve, reject) => {
      state.resolveReady = resolve;
      state.rejectReady = reject;
    });

    state.readyTimer = setTimeout(() => {
      if (state.retired || !state.rejectReady) return;
      const err = new Error(`batch_add_worker timed out waiting for READY after ${defaultReadyTimeoutMs} ms; stderr=${state.stderr}`);
      err.code = 'ETIMEDOUT';
      retireWorker(state, err);
    }, defaultReadyTimeoutMs);

    state.onStdout = (chunk) => {
      if (state.retired) return;
      state.buf += chunk;
      let nl;
      while (!state.retired && (nl = state.buf.indexOf('\n')) !== -1) {
        const line = state.buf.slice(0, nl).replace(/\r$/, '');
        state.buf = state.buf.slice(nl + 1);
        if (line === '__BATCH_ADD_READY__' && state.resolveReady) {
          clearTimeout(state.readyTimer);
          const rs = state.resolveReady;
          state.resolveReady = null;
          state.rejectReady = null;
          rs(state);
        } else if (line.startsWith('__BATCH_ADD_RESP__:')) {
          const payload = line.slice('__BATCH_ADD_RESP__:'.length);
          if (!state.pending) {
            retireWorker(state, new Error(`batch_add_worker protocol error: unsolicited response with no pending request: ${payload}`));
            return;
          }
          let parsed;
          try {
            parsed = JSON.parse(payload);
          } catch (parseErr) {
            retireWorker(state, new Error(`batch_add_worker protocol error: invalid JSON response for reqId=${state.pending.reqId}: ${parseErr.message}`));
            return;
          }
          if (!parsed || typeof parsed !== 'object' || !Number.isSafeInteger(parsed.reqId) || parsed.reqId !== state.pending.reqId) {
            const gotId = (parsed && typeof parsed === 'object') ? JSON.stringify(parsed.reqId) : String(parsed);
            retireWorker(state, new Error(`batch_add_worker protocol error: response reqId mismatch (expected ${state.pending.reqId}, got ${gotId})`));
            return;
          }
          const p = state.pending;
          state.pending = null;
          clearTimeout(p.timer);
          if (parsed.ok === true) {
            p.resolve({ status: 0, stdout: payload, stderr: '', out: payload });
          } else {
            const msg = (parsed.error !== undefined && parsed.error !== null) ? String(parsed.error) : payload;
            p.resolve({ status: 1, stdout: '', stderr: msg, out: msg });
          }
        }
      }
    };

    state.onStderr = (chunk) => {
      if (state.retired) return;
      state.stderr += chunk;
    };

    state.onStdinError = (err) => {
      if (state.retired) return;
      retireWorker(state, new Error(`batch_add_worker stdin error: ${err.message}`));
    };

    state.onError = (err) => {
      if (state.child.pid === undefined) markExited(null, null);
      if (state.retired) return;
      retireWorker(state, err);
    };

    state.onClose = (code, signal) => {
      markExited(code, signal);
      if (state.retired) return;
      retireWorker(state, new Error(`batch_add_worker exited unexpectedly (code=${code}, signal=${signal}): ${state.stderr}`));
    };

    if (child.stdout) {
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', state.onStdout);
    }
    if (child.stderr) {
      child.stderr.setEncoding('utf8');
      child.stderr.on('data', state.onStderr);
    }
    if (child.stdin) {
      child.stdin.on('error', state.onStdinError);
    }
    child.on('error', state.onError);
    child.on('close', state.onClose);

    batchWorker = state;
    return state.readyPromise;
  }

  function sendOnWorker(state, targetRoot, specPaths, nowUtc, reqOpts = {}) {
    return new Promise((resolve, reject) => {
      if (state.retired || state.closed) {
        reject(new Error('batch_add_worker is already retired or closed'));
        return;
      }
      if (state.pending) {
        reject(new Error('batch_add_worker already has an in-flight request'));
        return;
      }
      const reqId = ++nextReqId;
      const effectiveTimeoutMs = Number.isFinite(reqOpts.timeoutMs) ? reqOpts.timeoutMs : defaultRequestTimeoutMs;
      const pendingEntry = {
        reqId,
        timer: null,
        resolve,
        reject,
      };
      pendingEntry.timer = setTimeout(() => {
        if (state.retired || state.pending !== pendingEntry) return;
        const timeoutErr = new Error(`batch_add_worker request #${reqId} timed out after ${effectiveTimeoutMs} ms for ${targetRoot}`);
        timeoutErr.code = 'ETIMEDOUT';
        retireWorker(state, timeoutErr);
      }, effectiveTimeoutMs);
      state.pending = pendingEntry;

      const wireLine = JSON.stringify({ reqId, root: targetRoot, specs: specPaths, nowUtc: nowUtc || '' }) + '\n';
      try {
        state.child.stdin.write(wireLine, 'utf8', (writeErr) => {
          if (writeErr && !state.retired && state.pending === pendingEntry) {
            retireWorker(state, new Error(`batch_add_worker stdin write failed for reqId=${reqId}: ${writeErr.message}`));
          }
        });
      } catch (writeErr) {
        retireWorker(state, new Error(`batch_add_worker stdin write threw for reqId=${reqId}: ${writeErr.message}`));
      }
    });
  }

  function request(targetRoot, specPaths, nowUtc = '', reqOpts = {}) {
    const runOne = async () => {
      if (poolPoisonError) {
        throw poolPoisonError;
      }
      if (retiringWorkers.size > 0) {
        const settled = await Promise.allSettled(Array.from(retiringWorkers));
        if (poolPoisonError) {
          throw poolPoisonError;
        }
        const failedRetire = settled.find(r => r.status === 'rejected');
        if (failedRetire) {
          if (!poolPoisonError) poolPoisonError = failedRetire.reason;
          throw poolPoisonError;
        }
      }
      if (poolPoisonError) {
        throw poolPoisonError;
      }
      let state = await ensureWorker();
      if (state.retired || state.closed) {
        if (retiringWorkers.size > 0) {
          const settled = await Promise.allSettled(Array.from(retiringWorkers));
          if (poolPoisonError) {
            throw poolPoisonError;
          }
          const failedRetire = settled.find(r => r.status === 'rejected');
          if (failedRetire) {
            if (!poolPoisonError) poolPoisonError = failedRetire.reason;
            throw poolPoisonError;
          }
        }
        if (poolPoisonError) {
          throw poolPoisonError;
        }
        state = await ensureWorker();
      }
      if (poolPoisonError) {
        throw poolPoisonError;
      }
      return sendOnWorker(state, targetRoot, specPaths, nowUtc, reqOpts);
    };
    const next = poolQueue.then(runOne, runOne);
    poolQueue = next.catch(() => {});
    return next;
  }

  async function close() {
    const state = batchWorker;
    batchWorker = null;
    if (state && !state.retired && !state.closed) {
      state.retired = true;
      state.closed = true;
      detachListeners(state);
      if (state.rejectReady) {
        clearTimeout(state.readyTimer);
        const rj = state.rejectReady;
        state.resolveReady = null;
        state.rejectReady = null;
        rj(new Error('batch_add_worker closed before READY'));
      }
      if (state.pending) {
        const p = state.pending;
        state.pending = null;
        clearTimeout(p.timer);
        p.reject(new Error('batch_add_worker closed while request pending'));
      }
      await new Promise((resolve) => {
        if (state.exited || state.child.exitCode != null || state.child.signalCode != null || state.child.pid === undefined) {
          resolve();
          return;
        }
        const timer = setTimeout(() => {
          try { state.child.kill('SIGKILL'); } catch {}
          const killGrace = setTimeout(resolve, 1000);
          state.exitPromise.then(() => {
            clearTimeout(killGrace);
            resolve();
          });
        }, 5000);
        state.exitPromise.then(() => {
          clearTimeout(timer);
          resolve();
        });
        try { if (state.child.stdin) state.child.stdin.end(); } catch {}
      });
    }
    if (retiringWorkers.size > 0) {
      await Promise.allSettled(Array.from(retiringWorkers));
    }
  }

  return { request, close };
}

const defaultBatchWorkerPool = createBatchAddWorkerPool();

async function runBatchAddRequest(targetRoot, specPaths, nowUtc = '', reqOpts = {}) {
  return defaultBatchWorkerPool.request(targetRoot, specPaths, nowUtc, reqOpts);
}

async function closeBatchAddWorker() {
  return defaultBatchWorkerPool.close();
}

async function main() {
let passed = 0;
let failed = 0;
try {
  // ------------------------------------------------------------------ 1. Static PS 5.1 & safety contract
  check('tools/pc/waiter_loop.ps1 passes PowerShell parser and PS 5.1 static lint with fail-closed guards', async () => {
    const src = fs.readFileSync(WAITER_PS1, 'utf8');
    assert.equal(src.includes('\u2014'), false, 'must contain zero em dashes');
    assert.equal(src.includes('\u2013'), false, 'must contain zero en dashes');
    const staticProbs = jobBatLint.lintPowerShellStatic(src, 'tools/pc/waiter_loop.ps1', 1);
    assert.deepEqual(staticProbs, [], staticProbs.join('\n'));
    assert.match(src, /Push-Location\s+-LiteralPath\b[^\r\n]*-ErrorAction\s+Stop/);
    assert.match(src, /ConvertFrom-Json\s+-InputObject\b[^\r\n]*-ErrorAction\s+Stop/);
    assert.match(src, /Move-Item\s+-LiteralPath\b[^\r\n]*-ErrorAction\s+Stop/);
    assert.doesNotMatch(src, /\bgraphql\b/i, 'must use GitHub REST API only, never GraphQL');

    const parseCmd = "$v=$PSVersionTable.PSVersion.ToString(); Write-Output ('PSVER=' + $v); $t=$null;$e=$null;[void][System.Management.Automation.Language.Parser]::ParseFile($env:TARGET_PS1,[ref]$t,[ref]$e); if($e.Count){$e|ForEach-Object{\"$($_.Extent.StartLineNumber): $($_.Message)\"}; exit 1}";
    const pr = await runCmdAsync(PS_EXE, ['-NoProfile', '-NonInteractive', '-Command', parseCmd], {
      env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none', TARGET_PS1: WAITER_PS1 },
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
    });
    assert.ifError(pr.error);
    assert.equal(pr.status, 0, 'Parser::ParseFile failed: ' + (pr.stdout || '') + (pr.stderr || ''));
    assert.match(pr.stdout || '', /^PSVER=\d+\.\d+/m, `PowerShell engine (${PS_EXE}) must be available`);
  });

  check('only the newest checks.yml run and its latest All checks attempt on the pinned head can pass', async () => {
    const fx = createFixture(tmpRoot, 'latest-checks');
    const green = { name: 'All checks', status: 'completed', conclusion: 'success' };
    const red = { ...green, conclusion: 'failure' };
    const cases = {
      failed: [red, green],
      pending: [{ ...green, status: 'in_progress', conclusion: null }, green],
      cancelled: [{ ...green, conclusion: 'cancelled' }, green],
      recovered: [{ ...green, attempt: 3, branch: 'codex/recovered' }, red],
      wrong_head: [{ ...green, sha: 'f'.repeat(40) }],
      wrong_job: [{ ...green, jobSha: 'f'.repeat(40) }],
      wrong_name: [{ ...green, name: 'Other All checks' }],
    };
    const paths = Object.entries(cases).map(([id, runs], i) => {
      const pin = String(i + 1).repeat(40);
      const branch = 'codex/' + id;
      fx.updateState(s => { s.branches[branch] = pin; s.checkRuns[pin] = runs; });
      const spec = path.join(fx.dir, id + '.json');
      fs.writeFileSync(spec, JSON.stringify({ id, pin, branch, deps: { queue_done: ['q_hold.bat'] },
        queue: { bat_name: 'q_' + id + '.bat' } }));
      return spec;
    });
    const add = await fx.addSpecsBatch(paths);
    assert.equal(add.status, 0, add.out);
    const tick = await fx.runWaiter(['-Once']);
    assert.equal(tick.status, 0, tick.out);
    const states = new Map(fx.readRegistry().waiters.map(w => [w.id, w.state]));
    for (const id of Object.keys(cases)) {
      assert.equal(states.get(id), id === 'recovered' ? 'waiting_deps' : 'waiting_checks', id + ': ' + tick.out);
    }
  });

  async function registerWaiters(fx, specs) {
    const paths = specs.map(spec => {
      const p = path.join(fx.dir, spec.id + '.json');
      fs.writeFileSync(p, JSON.stringify(spec));
      return p;
    });
    const add = await fx.addSpecsBatch(paths, '2026-12-15T10:00:00Z');
    assert.equal(add.status, 0, add.out);
  }

  async function tickAt(fx, time) {
    const tick = await fx.runWaiter(['-Once', '-NowUtc', '2026-12-15T' + time + 'Z']);
    assert.equal(tick.status, 0, tick.out);
    return Object.fromEntries(fx.readRegistry().waiters.map(w => [w.id, w]));
  }

  check('3984: only a verified fast-forward can re-pin before dispatch, then new checks must pass', async () => {
    const fx = createFixture(tmpRoot, 'repin');
    const pin = 'a'.repeat(40);
    const head = 'b'.repeat(40);
    const green = { name: 'All checks', status: 'completed', conclusion: 'success' };
    const cases = {
      advance: { status: 'ahead', behind_by: 0 },
      diverged: { status: 'diverged', behind_by: 1 },
      behind: { status: 'behind', behind_by: 1 },
      contradictory: { status: 'ahead', behind_by: 1 },
      incomplete: { status: 'ahead' },
      error: null,
    };
    const specs = Object.keys(cases).map((id, i) => ({
      id, pin: i ? String(i).repeat(40) : pin, branch: 'codex/test', repin_fast_forward: true,
      queue: { bat_name: 'q_' + id + '.bat' },
    }));
    Object.assign(specs[0], { state: 'waiting_deps', skip_checks: true, pr_number: 3984,
      queue: { bat_name: 'q_advance.bat', bat_local_path: 'board/test.bat', bat_args: '{pin}' } });
    fs.writeFileSync(path.join(fx.board, 'test.bat'), '@echo off\r\n');
    fx.updateState(s => {
      s.branches['codex/test'] = head;
      s.pulls[3984] = { state: 'open' };
      s.comparisons = Object.fromEntries(specs.map(w => [w.pin + '...' + head, cases[w.id]]));
      s.checkRuns[pin] = [green];
      s.checkRuns[head] = [{ ...green, conclusion: 'failure' }, green];
    });
    await registerWaiters(fx, specs);
    const first = await tickAt(fx, '10:00:00');
    assert.equal(first.advance.pin, head);
    assert.equal(first.advance.state, 'waiting_checks');
    assert.equal(first.advance.skip_checks, false);
    for (const spec of specs.slice(1)) {
      assert.equal(first[spec.id].state, 'expired', spec.id);
      assert.equal(first[spec.id].pin, spec.pin);
    }
    assert.equal((await tickAt(fx, '10:01:00')).advance.state, 'waiting_checks');
    assert.deepEqual(fs.readdirSync(fx.queueDir).filter(f => f.endsWith('.bat')), []);
    fx.updateState(s => { s.checkRuns[head] = [green]; });
    assert.equal((await tickAt(fx, '10:02:00')).advance.state, 'queued');
    assert.ok(fs.readFileSync(path.join(fx.queueDir, 'q_advance.bat'), 'utf8').includes(head));
    fx.updateState(s => {
      s.branches['codex/test'] = 'c'.repeat(40);
      s.comparisons[head + '...' + 'c'.repeat(40)] = cases.advance;
    });
    assert.equal((await tickAt(fx, '10:03:00')).advance.pin, head);
    const events = fx.readEvents().filter(l => l.includes('repin_fast_forward'));
    assert.equal(events.length, 1);
    assert.match(events[0], ISO_UTC_LINE_RE);
  });

  check('3984/3991: re-pinned live adoption requires the full new pin on the job call, never in rem', async () => {
    const fx = createFixture(tmpRoot, 'repin-live');
    const pin = 'a'.repeat(40);
    const head = 'b'.repeat(40);
    const branch = 'codex/repin-live';
    const stale = path.join(fx.queueDir, 'q_stale.bat');
    const matching = path.join(fx.queueDir, 'running', 'q_matching.bat');
    const quoted = path.join(fx.queueDir, 'q_quoted.bat');
    const sameId = path.join(fx.queueDir, 'running', 'q_sameid.bat');
    const oldText = 'call test.bat ' + pin + '\r\n';
    const newText = 'call test.bat ' + head + '\r\n';
    const quotedText = '@echo off\r\nrem previous ' + pin + '\r\nset "OJ_DEFER_RELAY=1"\r\n' +
      'call "' + path.join(fx.board, 'test.bat') + '" ' + head + '\r\nexit /b %ERRORLEVEL%\r\n';
    const held = {
      provenance: 'rem rebuilt at ' + head + '\r\n' + oldText,
      nopin: ':: ' + head + '\r\ncall test.bat\r\n',
      wrongjob: 'call other.bat ' + head + '\r\n',
      extra: oldText + newText,
      near: 'call test.bat ' + head + 'f\r\n',
      stale: oldText,
    };
    fs.writeFileSync(path.join(fx.board, 'test.bat'), '@echo off\r\n');
    for (const [id, text] of Object.entries(held)) {
      fs.writeFileSync(path.join(fx.queueDir, 'q_' + id + '.bat'), text);
    }
    fs.writeFileSync(matching, newText);
    fs.writeFileSync(quoted, quotedText);
    fx.updateState(s => {
      s.branches[branch] = head;
      s.comparisons = { [pin + '...' + head]: { status: 'ahead', behind_by: 0 } };
    });
    await registerWaiters(fx, [...Object.keys(held), 'matching', 'quoted', 'sameid'].map(id => ({
      id, pin, branch, repin_fast_forward: true,
      queue: { bat_name: 'q_' + id + '.bat', bat_local_path: 'board/test.bat', bat_args: id === 'nopin' ? '' : '{pin}' },
    })));
    for (const w of Object.values(await tickAt(fx, '10:00:00'))) {
      assert.equal(w.pin, head);
      assert.equal(w.state, 'waiting_checks');
    }
    // Recovery must not bypass the guard, even with the right waiter ID and a full pin in a comment.
    const staleIdText = 'set "PC_WAITER_ID=sameid"\r\n' + held.provenance;
    fs.writeFileSync(sameId, staleIdText);
    fx.updateState(s => { s.checkRuns[head] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }]; });
    const live = await tickAt(fx, '10:01:00');
    for (const id of [...Object.keys(held), 'sameid']) {
      const w = live[id];
      assert.equal(w.state, 'waiting_deps', w.id);
      assert.equal(w.queue.adopted_existing, false);
      assert.equal(w.queue.queued_utc, '');
    }
    for (const [id, text] of Object.entries(held)) {
      assert.equal(fs.readFileSync(path.join(fx.queueDir, 'q_' + id + '.bat'), 'utf8'), text, id);
    }
    assert.equal(fs.readFileSync(sameId, 'utf8'), staleIdText);
    assert.equal(live.matching.state, 'queued');
    assert.equal(live.matching.queue.adopted_existing, true);
    assert.equal(fs.readFileSync(matching, 'utf8'), newText);
    assert.equal(live.quoted.state, 'queued');
    assert.equal(live.quoted.queue.adopted_existing, true);
    assert.equal(fs.readFileSync(quoted, 'utf8'), quotedText);

    fs.renameSync(stale, path.join(fx.queueDir, 'done', 'q_stale.bat'));
    const fresh = (await tickAt(fx, '10:02:00')).stale;
    assert.equal(fresh.state, 'queued');
    assert.equal(fresh.queue.adopted_existing, false);
    assert.ok(fs.readFileSync(stale, 'utf8').includes('test.bat" ' + head + '\r\n'));
  });

  check('3984: count distinct FIX FIRST heads across pages, warn once for short pins and hold for the Board', async () => {
    const fx = createFixture(tmpRoot, 'rounds');
    const pin = 'a'.repeat(40);
    const note = (body, login = 'rcbailey12') => ({ user: { login }, body });
    const verdict = c => note('Neon (review): FIX FIRST at ' + c.repeat(40));
    fx.updateState(s => {
      s.recordGh = true;
      s.pulls[3984] = { state: 'open' };
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.comments = { 3984: [
        [note(null), verdict('b'), verdict('B'), note('Board (review): PASS at ' + pin + '\nFIX FIRST at ' + pin)],
        [verdict('c'), note('Neon look r3 (delta): **FIX FIRST** (head `abcdef12`)\n' + pin),
          note('FIX FIRST at ' + pin, 'outside'), note('FIX FIRST at ' + 'f'.repeat(41))],
      ] };
    });
    await registerWaiters(fx, [{ id: 'cap', pin, pr_number: 3984, enforce_max_rounds: true,
      deps: { queue_done: ['q_hold.bat'] }, queue: { bat_name: 'q_cap.bat', bat_local_path: 'board/test.bat' } }]);
    assert.equal((await tickAt(fx, '10:00:00')).cap.state, 'waiting_deps');
    assert.equal((await tickAt(fx, '10:01:00')).cap.state, 'waiting_deps');
    const warnings = fx.readEvents().filter(l => l.includes('unpinned_verdict_warning'));
    assert.equal(warnings.length, 1);
    assert.match(warnings[0], ISO_UTC_LINE_RE);
    assert.match(warnings[0], /#3984.*abcdef12/);
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_hold.bat'), '');
    fs.writeFileSync(path.join(fx.board, 'test.bat'), '@echo off\r\n');
    fx.updateState(s => { delete s.comments[3984]; });
    assert.equal((await tickAt(fx, '10:02:00')).cap.state, 'waiting_deps', 'API errors must hold');
    fx.updateState(s => { s.comments[3984] = [[verdict('b'), verdict('c')], [note('Board review at aaaaaaaa\nVerdict: FIX FIRST\nHead: ' + pin)]]; });
    assert.equal((await tickAt(fx, '10:03:00')).cap.state, 'escalate_max_rounds');
    assert.equal(fx.readEvents().filter(l => l.includes('unpinned_verdict_warning')).length, 1);
    await tickAt(fx, '10:04:00');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_cap.bat')), false);
    const events = fx.readEvents().filter(l => l.includes('escalate_max_rounds'));
    assert.equal(events.length, 1);
    assert.match(events[0], ISO_UTC_LINE_RE);
    assert.match(events[0], /3 distinct.*limit 2/);
    for (const line of fs.readFileSync(fx.statePath + '.calls', 'utf8').trim().split('\n')) {
      const [api, url, ...args] = JSON.parse(line);
      assert.equal(api, 'api');
      assert.match(url, /\/(?:pulls\/3984$|issues\/3984\/comments\?|actions\/)/);
      assert.ok(args.every(a => ['--paginate', '--slurp'].includes(a)), 'read-only API calls');
    }
  });

  check('3984: use the sibling facts.json round cap and default to two when absent', async () => {
    const waiterScript = path.join(tmpRoot, 'facts', 'waiter_loop.ps1');
    const fx = createFixture(tmpRoot, 'facts', { waiterScript });
    fs.copyFileSync(WAITER_PS1, waiterScript);
    fx.updateState(s => {
      s.pulls[3984] = { state: 'open' };
      s.comments = { 3984: [['a', 'b'].map(c => ({ user: { login: 'rcbailey12' }, body: 'FIX FIRST on ' + c.repeat(40) }))] };
    });
    await registerWaiters(fx, [{ id: 'custom', pin: 'a'.repeat(40), pr_number: 3984, enforce_max_rounds: true }]);
    assert.equal((await tickAt(fx, '10:00:00')).custom.state, 'waiting_checks');
    fs.writeFileSync(path.join(fx.dir, 'facts.json'), JSON.stringify({ review: { maxRounds: 1 } }));
    assert.equal((await tickAt(fx, '10:01:00')).custom.state, 'escalate_max_rounds');
  });

  check('3984: red checks escalate once at 15 minutes, with a fresh clock on rerun', async () => {
    const fx = createFixture(tmpRoot, 'red-stale');
    const pin = 'a'.repeat(40);
    fx.updateState(s => { s.checkRuns[pin] = [{ status: 'completed', conclusion: 'failure' }]; });
    await registerWaiters(fx, [{ id: 'normal', pin }, { id: 'fast', pin, red_escalate_minutes: 2 }]);
    const stale = () => fx.readEvents().filter(l => l.includes('escalate_red_stale'));
    await tickAt(fx, '10:00:00');
    await tickAt(fx, '10:14:59');
    assert.equal(stale().length, 1);
    assert.match(stale()[0], /fast/);
    assert.equal((await tickAt(fx, '10:15:00')).normal.state, 'waiting_checks');
    await tickAt(fx, '10:16:00');
    assert.equal(stale().length, 2);
    assert.match(stale()[1], /^2026-12-15T10:15:00Z .*normal/);
    fx.updateState(s => { s.checkRuns[pin][0].attempt = 2; });
    await tickAt(fx, '10:20:00');
    assert.equal(stale().length, 2);
    await tickAt(fx, '10:22:00');
    assert.equal(stale().length, 3);
    assert.match(stale()[2], /fast/);
  });

  // ------------------------------------------------------------------ 2. Full happy path + Neon look
  check('full happy path: waiting_checks -> waiting_deps -> queued (CRLF) -> relaying (ls-remote verified) -> Neon look -> done', async () => {
    const fx = createFixture(tmpRoot, 'happy-path', { usePs1Relay: true });
    const pin = '1111111111111111111111111111111111111111';
    const ctrl = '2222222222222222222222222222222222222222';
    const relaySha = '3333333333333333333333333333333333333333';
    const lookSha = '4444444444444444444444444444444444444444';

    fx.updateState(s => {
      s.branches['neon/issue-3517'] = pin;
      s.branches['main'] = ctrl;
      s.repoCommits[pin] = true;
      s.repoCommits[ctrl] = true;
      s.repoFiles[`${pin}:tools/pc/jobs/TEST_JOB.bat`] = '@echo off\nset "PIN_HEAD=%~1"\nset "JW_STEP=clean_step"\nexit /b 0\n';
      s.pulls['3517'] = { state: 'open', merged: false, merged_at: null };
      s.checkRuns[pin] = [{ name: 'All checks', status: 'in_progress', conclusion: null }];
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-3517r1'] = relaySha;
      s.t3StartThreadId = 'thr_happy_3517';
      s.t3Status = 'running';
      s.t3ActiveRunId = 'run_1';
    });

    const specPath = path.join(fx.dir, 'spec.json');
    fs.writeFileSync(specPath, JSON.stringify({
      id: 'job_3517_r1',
      label: 'JOB3517R1',
      branch: 'neon/issue-3517',
      pin,
      control_pin: ctrl,
      pr_number: 3517,
      ttl_hours: 24,
      deps: { queue_done: ['q_prereq.bat'], min_free_gb: 42 },
      queue: {
        queue_dir: 'queue',
        bat_name: 'q_gpu3517r1_test_11111111.bat',
        queue_header: 'rem PC_GPU_QUEUE=staged 6 8',
        job_dir: 'opus3517',
        bat_source: 'repo',
        bat_repo_path: 'tools/pc/jobs/TEST_JOB.bat',
        bat_dest_name: 'TEST_JOB_{pin8}.bat',
        bat_args: '{pin} {control_pin}',
        require_bat_match: 'PIN_HEAD=%~1',
        verify_head_receipts: true,
        need_files: ['summary.txt'],
      },
      relay: {
        enabled: true,
        tag: 'pc-out-3517r1',
        mode: 'results',
        stage_dir: 'relay_stage_3517/run_{pin8}',
      },
      look: {
        enabled: true,
        branch: 'neon/issue-3517-look-r1',
        title: 'Neon look #3517 r1 at {pin8}',
        brief: 'Inspect {relay_tag} at {relay_sha} folder {stage_folder}',
      },
    }), 'utf8');

    // Add via CLI
    let r = await fx.runWaiter(['-Add', '-SpecFile', specPath]);
    assert.equal(r.status, 0, r.out);
    assert.match(r.stdout, /^ADDED job_3517_r1 state=waiting_checks ttl=24h/m);

    // List via CLI (-List and --list --json)
    r = await fx.runWaiter(['--list', '--json']);
    assert.equal(r.status, 0, r.out);
    const listed = JSON.parse(r.stdout);
    assert.equal(listed.waiters.length, 1);
    assert.equal(listed.waiters[0].id, 'job_3517_r1');

    // Tick 1: checks still pending -> stays waiting_checks
    r = await fx.runWaiter(['-Once']);
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'waiting_checks');

    // Make checks green, but test -DryRun first (must NOT mutate disk/registry/events)
    fx.updateState(s => {
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
    });
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_prereq.bat'), '@echo off\r\n', 'ascii');
    r = await fx.runWaiter(['-Once', '-DryRun']);
    assert.equal(r.status, 0, r.out);
    assert.match(r.stdout, /\[DRYRUN\] Would queue/);
    assert.equal(fx.readRegistry().waiters[0].state, 'waiting_checks', '-DryRun must not persist state changes');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_gpu3517r1_test_11111111.bat')), false, '-DryRun must not write queue bat');
    assert.equal(fx.readEvents().length, 0, '-DryRun must not append events');

    // Remove prereq and test low-disk hold (35 GB < 42 GB) -> moves to waiting_deps and holds
    fs.unlinkSync(path.join(fx.queueDir, 'done', 'q_prereq.bat'));
    r = await fx.runWaiter(['-Once'], { PC_WAITER_FAKE_FREE_GB: '35' });
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'waiting_deps');

    // Satisfy prereq, still low disk -> holds and logs low-disk event once
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_prereq.bat'), '@echo off\r\n', 'ascii');
    r = await fx.runWaiter(['-Once'], { PC_WAITER_FAKE_FREE_GB: '35' });
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'waiting_deps');
    assert.ok(fx.readEvents().some(l => ISO_UTC_LINE_RE.test(l) && l.includes('holding') && l.includes('35.0 GB free')), fx.readEvents().join('\n'));

    // A rerun turned red during the disk hold. Do not expose a bat or record dispatch intent.
    fx.updateState(s => s.checkRuns[pin].unshift({ name: 'All checks', status: 'completed', conclusion: 'failure' }));
    r = await fx.runWaiter(['-Once'], { PC_WAITER_FAKE_FREE_GB: '100' });
    assert.equal(r.status, 0, r.out);
    const held = fx.readRegistry().waiters[0];
    assert.equal(held.state, 'waiting_deps', r.out);
    assert.ok(!held.queue.dispatch_intended);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_gpu3517r1_test_11111111.bat')), false);
    fx.updateState(s => s.checkRuns[pin].unshift({ name: 'All checks', status: 'completed', conclusion: 'success' }));

    // Disk >= 42 GB -> queues CRLF bat and transitions to queued
    r = await fx.runWaiter(['-Once'], { PC_WAITER_FAKE_FREE_GB: '100' });
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'queued');
    const qBatPath = path.join(fx.queueDir, 'q_gpu3517r1_test_11111111.bat');
    assert.equal(fs.existsSync(qBatPath), true, 'queued bat must exist');
    const qRaw = fs.readFileSync(qBatPath, 'utf8');
    assert.deepEqual(jobBatLint.checkLineEndings(qRaw, 'q_gpu3517r1_test_11111111.bat'), [], 'queued bat must be pure CRLF without BOM');
    assert.match(qRaw, /PC_WAITER_ID=job_3517_r1/, 'queue wrapper must export PC_WAITER_ID');
    assert.match(qRaw, /PC_WAITER_ATTEMPT_RECEIPT=/, 'queue wrapper must export PC_WAITER_ATTEMPT_RECEIPT');
    assert.match(qRaw, /PC_WAITER_HEAD_RECEIPT=/, 'queue wrapper must export PC_WAITER_HEAD_RECEIPT');
    assert.match(qRaw, /PC_WAITER_CONTROL_RECEIPT=/, 'paired queue wrapper must export PC_WAITER_CONTROL_RECEIPT');
    assert.match(qRaw, /^set "OJ_DEFER_RELAY=1"\r?$/m, 'waiter-owned relay queue wrapper must export OJ_DEFER_RELAY=1');
    const destBatPath = path.join(fx.vt, 'opus3517', 'TEST_JOB_11111111.bat');
    assert.deepEqual(jobBatLint.checkLineEndings(fs.readFileSync(destBatPath, 'utf8'), 'TEST_JOB_11111111.bat'), [], 'extracted bat must be normalized to CRLF');

    // Still in queue/ -> stays queued
    r = await fx.runWaiter(['-Once']);
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'queued');

    // Simulate watcher + opus_job_head.bat completing the bat -> move to queue/done and write receipts
    fs.renameSync(qBatPath, path.join(fx.queueDir, 'done', 'q_gpu3517r1_test_11111111.bat'));
    const outDir = path.join(fx.vt, 'opus3517', 'out_20261209_231800_1');
    fs.mkdirSync(outDir, { recursive: true });
    fs.writeFileSync(path.join(fx.vt, 'opus3517', '.waiter_attempt_job_3517_r1.txt'), outDir + '\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.vt, 'opus3517', '.waiter_control_job_3517_r1.txt'), `${ctrl} ${outDir}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outDir, 'waiter_id.txt'), 'job_3517_r1\r\n', 'utf8');
    fs.writeFileSync(path.join(outDir, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outDir, 'status.txt'), `slot checkout head ${pin}\r\nslot checkout control ${ctrl}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outDir, 'summary.txt'), 'all rows <= 12.5 ms\r\n', 'utf8');

    // Tick -> relays, verifies 40-hex SHA via git ls-remote, starts Neon look -> state=looking
    r = await fx.runWaiter(['-Once']);
    assert.equal(r.status, 0, r.out);
    let w = fx.readRegistry().waiters[0];
    assert.equal(w.state, 'looking', 'expected looking state after verified relay + look start; got ' + JSON.stringify(w));
    assert.equal(w.relay.verified_sha, relaySha);
    assert.equal(w.result.relay_sha, relaySha);
    assert.equal(w.look.thread_id, 'thr_happy_3517');
    const expectedStageLeaf = 'run_11111111_out_20261209_231800_1';
    assert.equal(path.basename(w.result.stage_dir_resolved), expectedStageLeaf, 'stage folder must be attempt-specific');
    assert.ok(fs.existsSync(path.join(fx.vt, 'relay_stage_3517', expectedStageLeaf, 'summary.txt')), 'staged summary.txt must exist in attempt-specific folder');
    assert.ok(fx.readState().t3Calls.some(c => c.args.includes('start') && c.stdin.includes(relaySha) && c.stdin.includes(expectedStageLeaf)), 't3 start must receive expanded relay SHA and attempt-specific stage_folder');

    // Tick while look running -> stays looking
    r = await fx.runWaiter(['-Once']);
    assert.equal(r.status, 0, r.out);
    assert.equal(fx.readRegistry().waiters[0].state, 'looking');

    // Look finishes -> transitions to done + emits ISO UTC ended event with look branch SHA
    fx.updateState(s => {
      s.t3Status = 'completed';
      s.t3ActiveRunId = '';
      s.branches['neon/issue-3517-look-r1'] = lookSha;
    });
    r = await fx.runWaiter(['-Once']);
    assert.equal(r.status, 0, r.out);
    w = fx.readRegistry().waiters[0];
    assert.equal(w.state, 'done');
    assert.equal(w.look.look_branch_sha, lookSha);

    const evs = fx.readEvents();
    assert.ok(evs.length >= 4, 'expected queued, PASS/relayed, NEON LOOK started, NEON LOOK ended events');
    for (const line of evs) {
      assert.match(line, ISO_UTC_LINE_RE, 'every event line must start with ISO UTC timestamp: ' + line);
    }
    assert.ok(evs.some(l => l.includes('JOB3517R1 PASS') && l.includes(relaySha)), evs.join('\n'));
    assert.ok(evs.some(l => l.includes('NEON LOOK ended') && l.includes(lookSha)), evs.join('\n'));
  }, 12);

  // ------------------------------------------------------------------ 3. Relay SHA verification fail-closed & fallback
  check('relay verification fails closed on empty or mismatched ls-remote SHA and succeeds via relay2 fallback', async () => {
    const fx = createFixture(tmpRoot, 'relay-verify', { usePs1Relay: true });
    const pin = '5555555555555555555555555555555555555555';
    const goodSha = '6666666666666666666666666666666666666666';
    const badSha = '7777777777777777777777777777777777777777';

    // Case A: empty SHA + empty ls-remote must NEVER pass as "" == ""
    const outA = path.join(fx.vt, 'opusA', 'out_20261209_230000_1');
    fs.mkdirSync(outA, { recursive: true });
    fs.writeFileSync(path.join(outA, 'waiter_id.txt'), 'rel_empty\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_empty.bat'), '@echo off\r\n', 'ascii');
    fx.updateState(s => {
      s.relayPushMode = 'empty';
      s.relay2PushMode = 'empty';
    });
    const specA = path.join(fx.dir, 'specA.json');
    fs.writeFileSync(specA, JSON.stringify({
      id: 'rel_empty',
      label: 'RELEMPTY',
      state: 'queued',
      pin,
      queue: { bat_name: 'q_empty.bat', job_dir: 'opusA', queued_utc: '2026-12-09T00:00:00Z' },
      relay: { enabled: true, tag: 'pc-out-empty', mode: 'results' },
      look: { enabled: true, branch: 'neon/issue-9999-look', brief: 'should not start' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([specA])).status, 0);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const wA = fx.readRegistry().waiters.find(x => x.id === 'rel_empty');
    assert.equal(wA.state, 'failed', 'empty relay SHA must fail closed');
    assert.equal(wA.result.relay_sha, '');
    assert.equal(fx.readState().t3Calls.length, 0, 'Neon look must NOT start on unverified relay');

    // Case B: relay_push prints mismatched SHA, fallback relay2_push_1207 prints verified SHA matching ls-remote
    const outB = path.join(fx.vt, 'opusB', 'out_20261209_230000_1');
    fs.mkdirSync(outB, { recursive: true });
    fs.writeFileSync(path.join(outB, 'waiter_id.txt'), 'rel_fallback\r\n', 'utf8');
    fs.writeFileSync(path.join(outB, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outB, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_fb.bat'), '@echo off\r\n', 'ascii');
    fx.updateState(s => {
      s.relayPushMode = 'ok';
      s.relayPushSha = badSha;
      s.relay2PushMode = 'ok';
      s.relay2PushSha = goodSha;
      s.relayBranches['pc-out-fb'] = goodSha;
    });
    const specB = path.join(fx.dir, 'specB.json');
    fs.writeFileSync(specB, JSON.stringify({
      id: 'rel_fallback',
      label: 'RELFALLBACK',
      state: 'queued',
      pin,
      queue: { bat_name: 'q_fb.bat', job_dir: 'opusB', queued_utc: '2026-12-09T00:00:00Z' },
      relay: { enabled: true, tag: 'pc-out-fb', mode: 'results' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([specB])).status, 0);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const wB = fx.readRegistry().waiters.find(x => x.id === 'rel_fallback');
    assert.equal(wB.state, 'done', 'verified relay2 fallback must succeed');
    assert.equal(wB.result.relay_sha, goodSha);
  }, 4);

  // ------------------------------------------------------------------ 4. Branch-move, PR-merged, PR-closed, 24 h TTL
  check('auto-retires cleanly on branch move, PR merged, PR closed, and 24 h TTL', async () => {
    const fx = createFixture(tmpRoot, 'auto-retire');
    const pin = '8888888888888888888888888888888888888888';
    const moved = '9999999999999999999999999999999999999999';
    fx.updateState(s => {
      s.branches['neon/branch-moved'] = moved;
      s.branches['neon/pr-merged'] = pin;
      s.branches['neon/pr-closed'] = pin;
      s.branches['neon/ttl-old'] = pin;
      s.pulls['4001'] = { state: 'closed', merged: true, merged_at: '2026-12-09T12:00:00Z' };
      s.pulls['4002'] = { state: 'closed', merged: false, merged_at: null };
      s.pulls['4003'] = { state: 'open', merged: false, merged_at: null };
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
    });

    const specs = [
      { id: 'w_moved', label: 'WMOVED', branch: 'neon/branch-moved', pin, created_utc: '2026-12-09T10:00:00Z', queue: { bat_name: 'q_moved.bat' } },
      { id: 'w_merged', label: 'WMERGED', branch: 'neon/pr-merged', pin, pr_number: 4001, created_utc: '2026-12-09T10:00:00Z', queue: { bat_name: 'q_merged.bat' } },
      { id: 'w_closed', label: 'WCLOSED', branch: 'neon/pr-closed', pin, pr_number: 4002, created_utc: '2026-12-09T10:00:00Z', queue: { bat_name: 'q_closed.bat' } },
      { id: 'w_ttl', label: 'WTTL', branch: 'neon/ttl-old', pin, pr_number: 4003, ttl_hours: 24, created_utc: '2026-12-08T09:59:59Z', queue: { bat_name: 'q_ttl.bat' } },
    ];
    const spPaths = specs.map(sp => {
      const spPath = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(spPath, JSON.stringify(sp), 'utf8');
      return spPath;
    });
    const addBatch4 = await fx.addSpecsBatch(spPaths);
    assert.equal(addBatch4.status, 0, addBatch4.out);

    const r = await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T10:00:00Z']);
    assert.equal(r.status, 0, r.out);

    const reg = fx.readRegistry();
    const byId = new Map(reg.waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_moved').state, 'expired');
    assert.match(byId.get('w_moved').result.reason, /moved to 99999999/);
    assert.equal(byId.get('w_merged').state, 'expired');
    assert.match(byId.get('w_merged').result.reason, /PR #4001 merged/);
    assert.equal(byId.get('w_closed').state, 'expired');
    assert.match(byId.get('w_closed').result.reason, /PR #4002 closed/);
    assert.equal(byId.get('w_ttl').state, 'expired');
    assert.match(byId.get('w_ttl').result.reason, /TTL expired \(24h/);

    // None of the four bats may be queued.
    for (const qn of ['q_moved.bat', 'q_merged.bat', 'q_closed.bat', 'q_ttl.bat']) {
      assert.equal(fs.existsSync(path.join(fx.queueDir, qn)), false, qn + ' must not be queued');
    }
  });

  // ------------------------------------------------------------------ 5. Never pulls an already-queued bat
  check('never pulls, overwrites, or deletes an already-queued bat on adopt, cancel, PR merge, or TTL expiry', async () => {
    const fx = createFixture(tmpRoot, 'never-pull-bat');
    const pin = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const sentinel = '@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\nrem SENTINEL_DO_NOT_TOUCH\r\nexit /b 0\r\n';

    const existingBat = path.join(fx.queueDir, 'q_already_queued.bat');
    fs.writeFileSync(existingBat, sentinel, 'ascii');
    const keepMergedBat = path.join(fx.queueDir, 'q_keep_on_merge.bat');
    fs.writeFileSync(keepMergedBat, sentinel, 'ascii');
    const keepTtlBat = path.join(fx.queueDir, 'q_keep_on_ttl.bat');
    fs.writeFileSync(keepTtlBat, sentinel, 'ascii');

    fx.updateState(s => {
      s.branches['neon/issue-keep'] = pin;
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['5001'] = { state: 'closed', merged: true, merged_at: '2026-12-09T11:00:00Z' };
    });

    // Waiter 1: waiting_checks -> checks green -> sees q_already_queued.bat already in queue/ -> adopts without overwriting
    // Waiter 2 (already queued, PR merged) & Waiter 3 (already queued, 24h TTL exceeded) -> stay in collecting WITHOUT pulling bats
    const s1 = path.join(fx.dir, 's1.json');
    fs.writeFileSync(s1, JSON.stringify({
      id: 'w_adopt',
      label: 'WADOPT',
      branch: 'neon/issue-keep',
      pin,
      created_utc: '2026-12-09T10:00:00Z',
      queue: { bat_name: 'q_already_queued.bat', bat_source: 'direct', bat_local_path: 'board/nonexistent.bat' },
    }), 'utf8');
    const s2 = path.join(fx.dir, 's2.json');
    fs.writeFileSync(s2, JSON.stringify({
      id: 'w_q_merge',
      label: 'WQMERGE',
      state: 'queued',
      pin,
      pr_number: 5001,
      created_utc: '2026-12-09T10:00:00Z',
      queue: { bat_name: 'q_keep_on_merge.bat' },
    }), 'utf8');
    const s3 = path.join(fx.dir, 's3.json');
    fs.writeFileSync(s3, JSON.stringify({
      id: 'w_q_ttl',
      label: 'WQTTL',
      state: 'queued',
      pin,
      created_utc: '2026-12-08T09:00:00Z',
      ttl_hours: 24,
      queue: { bat_name: 'q_keep_on_ttl.bat' },
    }), 'utf8');
    const addBatch5 = await fx.addSpecsBatch([s1, s2, s3], '2026-12-09T10:00:00Z');
    assert.equal(addBatch5.status, 0, addBatch5.out);
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T12:00:00Z'])).status, 0);

    const byId5 = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId5.get('w_adopt').state, 'queued');
    assert.equal(byId5.get('w_adopt').queue.adopted_existing, true);
    assert.equal(fs.readFileSync(existingBat, 'utf8'), sentinel, 'adopted bat must not be overwritten');

    const wqMerge = byId5.get('w_q_merge');
    const wqTtl = byId5.get('w_q_ttl');
    assert.equal(wqMerge.state, 'collecting', 'dispatched queued waiter must stay in result-collection when PR merges while bat is queued');
    assert.equal(wqMerge.stale_reason, 'pr_merged');
    assert.equal(wqMerge.result_collect_only, true);
    assert.equal(wqMerge.skip_look, true);
    assert.equal(wqTtl.state, 'collecting', 'dispatched queued waiter must stay in result-collection when TTL expires while bat is queued');
    assert.equal(wqTtl.stale_reason, 'ttl_expired');
    assert.equal(wqTtl.result_collect_only, true);
    assert.equal(wqTtl.skip_look, true);
    assert.equal(fs.readFileSync(keepMergedBat, 'utf8'), sentinel, 'PR-merged queued bat must NEVER be pulled');
    assert.equal(fs.readFileSync(keepTtlBat, 'utf8'), sentinel, 'TTL-expired queued bat must NEVER be pulled');

    // Cancel w_adopt while queued -> must leave q_already_queued.bat untouched!
    const cr = await fx.runWaiter(['-Cancel', 'w_adopt']);
    assert.equal(cr.status, 0, cr.out);
    assert.equal(fx.readRegistry().waiters.find(w => w.id === 'w_adopt').state, 'cancelled');
    assert.equal(fs.existsSync(existingBat), true, 'cancelled queued bat must NEVER be deleted');
    assert.equal(fs.readFileSync(existingBat, 'utf8'), sentinel, 'cancelled queued bat bytes must stay unchanged');
  }, 3);

  // ------------------------------------------------------------------ 6. Atomic persistence & fail-closed checks
  check('atomic JSON persistence across restarts and fail-closed ConvertFrom-Json / Push-Location / Move-Item', async () => {
    const fx = createFixture(tmpRoot, 'atomic-failclosed');
    const pin = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

    // Persist across separate process runs and verify zero leftover .tmp files
    const r1 = await fx.runWaiter(['-Add', '-Id', 'persist_1', '-Label', 'P1', '-Pin', pin, '-Branch', 'neon/p1']);
    assert.equal(r1.status, 0, r1.out);
    const r2 = await fx.runWaiter(['-Add', '-Id', 'persist_2', '-Label', 'P2', '-Pin', pin, '-Branch', 'neon/p2']);
    assert.equal(r2.status, 0, r2.out);
    const boardFiles = fs.readdirSync(fx.board);
    assert.equal(boardFiles.some(f => f.includes('.tmp.')), false, 'no leftover temp files after atomic save: ' + boardFiles.join(', '));
    assert.equal(fx.readRegistry().waiters.length, 2);

    // Corrupt waiters.json must fail closed (ConvertFrom-Json -ErrorAction Stop) and keep corrupt bytes untouched
    const regPath = path.join(fx.board, 'waiters.json');
    const corrupt = '{"version": 1, "waiters": [ BROKEN';
    fs.writeFileSync(regPath, corrupt, 'utf8');
    const badRead = await fx.runWaiter(['-Once']);
    assert.notEqual(badRead.status, 0, 'corrupt waiters.json must exit non-zero');
    assert.match(badRead.out, /Invalid JSON/i);
    assert.equal(fs.readFileSync(regPath, 'utf8'), corrupt, 'corrupt waiters.json must never be overwritten');

    // Combine the -Library fail-closed probes (Push-Location missing dir, directory destination, and Windows FileShare.None lock) in one process.
    const marker = path.join(fx.dir, 'should_not_exist.txt');
    const validContent = '{"version":1,"updated_utc":"2026-12-09T00:00:00Z","waiters":[]}\r\n';
    const lockedReg = path.join(fx.dir, 'move_fail_target');
    fs.mkdirSync(lockedReg, { recursive: true });
    fs.writeFileSync(regPath, validContent, 'utf8');

    const libProbes6 = path.join(fx.dir, 'lib_probes_6.ps1');
    fs.writeFileSync(libProbes6, [
      'param([string]$WaiterPs1, [string]$TargetRoot, [string]$MissingDir, [string]$MarkerPath, [string]$DirTarget, [string]$TargetRegPath, [int]$TestWinLock)',
      '$ErrorActionPreference = "Stop"',
      '. $WaiterPs1 -Library',
      '$cfg = Get-WaiterConfig -Root $TargetRoot',
      '$pushFailed = $false',
      'try {',
      '  Invoke-InLocation -Path $MissingDir -ScriptBlock { [IO.File]::WriteAllText($MarkerPath, "bad") }',
      '} catch {',
      '  $pushFailed = $true',
      '}',
      '$moveDirFailed = $false',
      'try {',
      '  Write-WaiterRegistryAtomic -Path $DirTarget -Registry @{ version = 1; waiters = @() } -Cfg $cfg',
      '} catch {',
      '  $moveDirFailed = $true',
      '}',
      '$winLockFailed = $false',
      'if ($TestWinLock -eq 1) {',
      '  $h = [IO.File]::Open($TargetRegPath, "Open", "ReadWrite", "None")',
      '  try {',
      '    try {',
      '      Write-WaiterRegistryAtomic -Path $TargetRegPath -Registry @{ version = 1; waiters = @() } -Cfg $cfg',
      '    } catch {',
      '      $winLockFailed = $true',
      '    }',
      '  } finally {',
      '    $h.Dispose()',
      '  }',
      '}',
      'Write-Output (([ordered]@{ pushFailed = $pushFailed; moveDirFailed = $moveDirFailed; winLockFailed = $winLockFailed }) | ConvertTo-Json -Compress)',
    ].join('\r\n') + '\r\n', 'utf8');
    const probe6Args = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) probe6Args.push('-ExecutionPolicy', 'Bypass');
    probe6Args.push('-File', libProbes6, WAITER_PS1, fx.vt, path.join(fx.dir, 'missing_dir_xyz'), marker, lockedReg, regPath, IS_WIN ? '1' : '0');
    const probe6Res = await runCmdAsync(PS_EXE, probe6Args, {
      env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none' },
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
    });
    assert.ifError(probe6Res.error);
    assert.equal(probe6Res.status, 0, probe6Res.stdout + probe6Res.stderr);
    const p6 = JSON.parse(probe6Res.stdout);
    assert.equal(p6.pushFailed, true, 'Push-Location on missing dir must fail closed');
    assert.equal(fs.existsSync(marker), false, 'scriptblock must not execute when Push-Location fails');
    assert.equal(p6.moveDirFailed, true, 'directory destination must fail closed');
    assert.equal(fs.readdirSync(fx.dir).some(f => f.startsWith('move_fail_target.tmp.')), false, 'failed atomic write must clean up its temp sibling');
    if (IS_WIN) {
      assert.equal(p6.winLockFailed, true, 'Move-Item -ErrorAction Stop on locked target must fail closed');
      assert.equal(fs.readFileSync(regPath, 'utf8'), validContent, 'failed Move-Item must preserve original waiters.json bytes');
      assert.equal(fs.readdirSync(fx.board).some(f => f.includes('.tmp.')), false, 'failed Move-Item must clean up its temp sibling');
    }
    assert.equal((await fx.runWaiter(['-List'])).status, 0);
  }, 5);

  // ------------------------------------------------------------------ 7. Multi-job coexistence in one process + daemon -ExitWhenEmpty
  check('multi-job coexistence handles four concurrent lifecycles in one process and exits cleanly when empty', async () => {
    const fx = createFixture(tmpRoot, 'multi-job');
    const pinA = 'c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1c1';
    const pinB = 'c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2c2';
    const pinC = 'c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3';
    const pinD = 'c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4';

    const localBat = path.join(fx.board, 'direct_job.bat');
    fs.writeFileSync(localBat, '@echo off\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/a'] = pinA;
      s.branches['neon/b'] = 'dddddddddddddddddddddddddddddddddddddddd'; // moved!
      s.branches['neon/c'] = pinC;
      s.branches['neon/d'] = pinD;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pinD] = [{ name: 'All checks', status: 'queued', conclusion: null }];
      s.pulls['6001'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['6003'] = { state: 'closed', merged: true, merged_at: '2026-12-09T18:00:00Z' };
      s.pulls['6004'] = { state: 'open', merged: false, merged_at: null };
    });

    const jobs = [
      { id: 'multi_a', label: 'MULTIA', branch: 'neon/a', pin: pinA, pr_number: 6001, queue: { bat_name: 'q_multi_a.bat', bat_source: 'direct', bat_local_path: 'board/direct_job.bat' } },
      { id: 'multi_b', label: 'MULTIB', branch: 'neon/b', pin: pinB, queue: { bat_name: 'q_multi_b.bat', bat_source: 'direct', bat_local_path: 'board/direct_job.bat' } },
      { id: 'multi_c', label: 'MULTIC', branch: 'neon/c', pin: pinC, pr_number: 6003, queue: { bat_name: 'q_multi_c.bat', bat_source: 'direct', bat_local_path: 'board/direct_job.bat' } },
      { id: 'multi_d', label: 'MULTID', branch: 'neon/d', pin: pinD, pr_number: 6004, queue: { bat_name: 'q_multi_d.bat', bat_source: 'direct', bat_local_path: 'board/direct_job.bat' } },
    ];
    const jobPaths = jobs.map(j => {
      const p = path.join(fx.dir, j.id + '.json');
      fs.writeFileSync(p, JSON.stringify(j), 'utf8');
      return p;
    });
    const addBatch7 = await fx.addSpecsBatch(jobPaths);
    assert.equal(addBatch7.status, 0, addBatch7.out);

    // One single tick updates all 4 independently!
    const tick = await fx.runWaiter(['-Once', '-Json']);
    assert.equal(tick.status, 0, tick.out);
    const summary = JSON.parse(tick.stdout);
    assert.equal(summary.Total, 4);
    assert.equal(summary.Active, 2, 'multi_a (queued) and multi_d (waiting_checks) remain active');
    assert.equal(summary.Errors.length, 0);

    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('multi_a').state, 'queued');
    assert.equal(byId.get('multi_b').state, 'expired');
    assert.equal(byId.get('multi_c').state, 'expired');
    assert.equal(byId.get('multi_d').state, 'waiting_checks');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_multi_a.bat')), true);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_multi_b.bat')), false);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_multi_c.bat')), false);

    // Finish multi_a and cancel multi_d, then run daemon loop with -ExitWhenEmpty -> exits 0 cleanly!
    fs.renameSync(path.join(fx.queueDir, 'q_multi_a.bat'), path.join(fx.queueDir, 'done', 'q_multi_a.bat'));
    const outA = path.join(fx.board, 'out_20261209_235000_1');
    fs.mkdirSync(outA, { recursive: true });
    fs.writeFileSync(path.join(outA, 'waiter_id.txt'), 'multi_a\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'status.txt'), `slot checkout head ${pinA}\r\n`, 'utf8');
    assert.equal((await fx.runWaiter(['-Cancel', 'multi_d'])).status, 0);

    const daemonRes = await fx.runWaiter(['-PollSeconds', '1', '-ExitWhenEmpty', '-MaxTicks', '3']);
    assert.equal(daemonRes.status, 0, daemonRes.out);
    assert.match(daemonRes.stdout, /TICK total=4 active=0/);
    const finalById = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(finalById.get('multi_a').state, 'done');
    assert.equal(finalById.get('multi_d').state, 'cancelled');
  });

  // ------------------------------------------------------------------ 8. Event-pattern prereq, JW_STEP parens guard, red checks, bat_args guard
  check('event-pattern prerequisites, JW_STEP parens rejection, fail_on_red_checks, and RULEBOOK 3.5 bat_args guard work fail-closed', async () => {
    const fx = createFixture(tmpRoot, 'guards-and-events');
    const pin = 'e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1';
    const evPath = path.join(fx.board, 'board_events_1203.txt');
    // Seed an earlier matching event line BEFORE adding the waiter so only_new ignores it.
    fs.writeFileSync(evPath, '2026-12-09T09:00:00Z PREVJOB PASS at old\r\n', 'utf8');
    const badBat = path.join(fx.board, 'bad_jw.bat');
    fs.writeFileSync(badBat, '@echo off\r\nset "JW_STEP=scene (1080p)"\r\nexit /b 0\r\n', 'ascii');
    const goodBat = path.join(fx.board, 'good_ev.bat');
    fs.writeFileSync(goodBat, '@echo off\r\nset "JW_STEP=scene_1080p"\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/ev'] = pin;
      s.branches['neon/red'] = pin;
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'failure' }];
    });

    // Reject shell operators in bat_args (RULEBOOK 3.5)
    const badArgsSpec = path.join(fx.dir, 'bad_args.json');
    fs.writeFileSync(badArgsSpec, JSON.stringify({
      id: 'w_bad_args', pin, queue: { bat_name: 'q_bad.bat', bat_args: 'a & calc.exe' },
    }), 'utf8');
    assert.notEqual((await fx.runWaiter(['-Add', '-SpecFile', badArgsSpec])).status, 0, 'bat_args with & must be rejected');

    // Add 3 waiters: red-checks fail, JW_STEP parens fail, and only_new event_pattern dep
    const specs = [
      { id: 'w_red', label: 'WRED', branch: 'neon/red', pin, fail_on_red_checks: true, queue: { bat_name: 'q_red.bat' } },
      { id: 'w_parens', label: 'WPARENS', skip_checks: true, pin, queue: { bat_name: 'q_parens.bat', bat_source: 'file', bat_local_path: 'board/bad_jw.bat', job_dir: 'opus_p' } },
      { id: 'w_evdep', label: 'WEVDEP', skip_checks: true, pin, deps: { event_patterns: [{ pattern: 'PREVJOB PASS', only_new: true }], min_free_gb: 0 }, queue: { bat_name: 'q_evdep.bat', bat_source: 'file', bat_local_path: 'board/good_ev.bat', job_dir: 'opus_e' } },
    ];
    const specPaths8 = specs.map(sp => {
      const p = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(p, JSON.stringify(sp), 'utf8');
      return p;
    });
    const addBatch8 = await fx.addSpecsBatch(specPaths8);
    assert.equal(addBatch8.status, 0, addBatch8.out);

    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    let byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_red').state, 'failed');
    assert.match(byId.get('w_red').result.reason, /completed red \(failure\)/);
    assert.equal(byId.get('w_parens').state, 'failed');
    assert.match(byId.get('w_parens').result.reason, /parentheses in JW_STEP/);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_parens.bat')), false, 'bat with JW_STEP parens must not be queued');
    assert.equal(byId.get('w_evdep').state, 'waiting_deps', 'only_new must ignore pre-existing event line');

    // Append a NEW matching event line -> w_evdep now queues!
    fs.appendFileSync(evPath, '2026-12-09T10:00:00Z PREVJOB PASS at new\r\n', 'utf8');
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_evdep').state, 'queued');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_evdep.bat')), true);
  });

  // ------------------------------------------------------------------ 9. Artoo #1: fail closed when PR or branch-tip check fails
  check('Artoo 1: unreachable GitHub PR or branch-tip check holds job pending and never dispatches', async () => {
    const fx = createFixture(tmpRoot, 'artoo1-unreachable');
    const pin = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1';
    const localBat = path.join(fx.board, 'job.bat');
    fs.writeFileSync(localBat, '@echo off\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/pr-down'] = pin;
      s.branches['neon/tip-down'] = 'FATAL';
      s.pulls['7001'] = { _error: 'network error: GitHub unreachable' };
      s.pulls['7002'] = { state: 'open', merged: false, merged_at: null };
      // Checks are ALREADY green on the old pin, so only the fail-closed PR/tip hold can stop dispatch!
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
    });

    const sp1 = path.join(fx.dir, 'sp1.json');
    fs.writeFileSync(sp1, JSON.stringify({
      id: 'w_pr_down', label: 'WPRDOWN', branch: 'neon/pr-down', pin, pr_number: 7001,
      queue: { bat_name: 'q_pr_down.bat', bat_source: 'direct', bat_local_path: 'board/job.bat' },
    }), 'utf8');
    const sp2 = path.join(fx.dir, 'sp2.json');
    fs.writeFileSync(sp2, JSON.stringify({
      id: 'w_tip_down', label: 'WTIPDOWN', branch: 'neon/tip-down', pin, pr_number: 7002,
      queue: { bat_name: 'q_tip_down.bat', bat_source: 'direct', bat_local_path: 'board/job.bat' },
    }), 'utf8');
    const addBatch9 = await fx.addSpecsBatch([sp1, sp2]);
    assert.equal(addBatch9.status, 0, addBatch9.out);

    // Tick while GitHub PR poll / ls-remote fail -> BOTH must stay waiting_checks and queue NOTHING.
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    let byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_pr_down').state, 'waiting_checks', 'failed PR poll must hold pending');
    assert.equal(byId.get('w_tip_down').state, 'waiting_checks', 'failed branch-tip poll must hold pending');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_pr_down.bat')), false, 'must not queue while PR poll failed');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_tip_down.bat')), false, 'must not queue while tip poll failed');

    // Once GitHub recovers, next tick dispatches both cleanly.
    fx.updateState(s => {
      s.pulls['7001'] = { state: 'open', merged: false, merged_at: null };
      s.branches['neon/tip-down'] = pin;
    });
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_pr_down').state, 'queued');
    assert.equal(byId.get('w_tip_down').state, 'queued');
  });

  // ------------------------------------------------------------------ 10. Artoo #2 + Gemini FETCH_HEAD: immutable per-waiter launchers
  check('Artoo 2 + FETCH_HEAD: shared repo launcher basename produces distinct immutable per-waiter launchers and refuses collision overwrite', async () => {
    const fx = createFixture(tmpRoot, 'artoo2-immutable');
    const pin1 = '1010101010101010101010101010101010101010';
    const pin2 = '2020202020202020202020202020202020202020';
    const mainSha = '3030303030303030303030303030303030303030';
    const script1 = '@echo off\nrem SCRIPT_VERSION_1\nexit /b 0\n';
    const script2 = '@echo off\nrem SCRIPT_VERSION_2\nexit /b 0\n';

    fx.updateState(s => {
      s.branches['main'] = mainSha;
      s.branches['neon/s1'] = pin1;
      s.branches['neon/s2'] = pin2;
      s.repoCommits[pin1] = true;
      s.repoCommits[pin2] = true;
      s.repoCommits[mainSha] = true;
      s.repoFiles[`${pin1}:tools/pc/jobs/SHARED_JOB.bat`] = script1;
      s.repoFiles[`${pin2}:tools/pc/jobs/SHARED_JOB.bat`] = script2;
      s.checkRuns[pin1] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pin2] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
    });

    // Two waiters sharing tools/pc/jobs/SHARED_JOB.bat with NO explicit bat_dest_name (and control_pin='origin/main' -> FETCH_HEAD),
    // plus a third waiter explicitly pointing bat_dest_name at w_s1's launcher with DIFFERENT content (evaluated after w_s1 in registration order).
    const sp1 = path.join(fx.dir, 'sp1.json');
    fs.writeFileSync(sp1, JSON.stringify({
      id: 'w_s1', label: 'WS1', branch: 'neon/s1', pin: pin1, control_pin: 'origin/main',
      queue: { bat_name: 'q_s1.bat', job_dir: 'opus_shared', bat_source: 'repo', bat_repo_path: 'tools/pc/jobs/SHARED_JOB.bat', bat_args: '{pin} {control_pin}' },
    }), 'utf8');
    const sp2 = path.join(fx.dir, 'sp2.json');
    fs.writeFileSync(sp2, JSON.stringify({
      id: 'w_s2', label: 'WS2', branch: 'neon/s2', pin: pin2, control_pin: 'origin/main',
      queue: { bat_name: 'q_s2.bat', job_dir: 'opus_shared', bat_source: 'repo', bat_repo_path: 'tools/pc/jobs/SHARED_JOB.bat', bat_args: '{pin} {control_pin}' },
    }), 'utf8');
    const sp3 = path.join(fx.dir, 'sp3.json');
    fs.writeFileSync(sp3, JSON.stringify({
      id: 'w_collide', label: 'WCOLLIDE', branch: 'neon/s2', pin: pin2,
      queue: { bat_name: 'q_collide.bat', job_dir: 'opus_shared', bat_source: 'repo', bat_repo_path: 'tools/pc/jobs/SHARED_JOB.bat', bat_dest_name: 'SHARED_JOB_w_s1_10101010.bat' },
    }), 'utf8');
    const addBatch10 = await fx.addSpecsBatch([sp1, sp2, sp3]);
    assert.equal(addBatch10.status, 0, addBatch10.out);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);

    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_s1').state, 'queued');
    assert.equal(byId.get('w_s2').state, 'queued');
    assert.equal(byId.get('w_s1').control_pin, mainSha, 'control_pin origin/main must resolve via FETCH_HEAD');
    const t1 = byId.get('w_s1').queue.bat_target;
    const t2 = byId.get('w_s2').queue.bat_target;
    assert.notEqual(t1, t2, 'two waiters targeting same repo bat basename must get distinct immutable paths');
    assert.match(path.basename(t1), /^SHARED_JOB_w_s1_10101010\.bat$/);
    assert.match(path.basename(t2), /^SHARED_JOB_w_s2_20202020\.bat$/);
    assert.match(fs.readFileSync(t1, 'utf8'), /SCRIPT_VERSION_1/);
    assert.match(fs.readFileSync(t2, 'utf8'), /SCRIPT_VERSION_2/);

    const w3 = byId.get('w_collide');
    assert.equal(w3.state, 'failed', 'colliding launcher with different content must fail closed');
    assert.match(w3.result.reason, /refusing to overwrite existing launcher/);
    assert.match(fs.readFileSync(t1, 'utf8'), /SCRIPT_VERSION_1/, 'existing launcher must remain untouched');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_collide.bat')), false, 'colliding waiter must not queue');
  });

  // ------------------------------------------------------------------ 11. Artoo #3: bound attempt + positive done PASS receipt
  check('Artoo 3: binds attempt to waiter/pin (ignoring unrelated newer out_*) and requires positive done PASS receipt', async () => {
    const fx = createFixture(tmpRoot, 'artoo3-binding');
    const pinGood = '4141414141414141414141414141414141414141';
    const pinOther = '4242424242424242424242424242424242424242';
    const pinNoDone = '4343434343434343434343434343434343434343';
    const pinUnrelated = '4444444444444444444444444444444444444444';

    // Case A: job_dir has THIS waiter's older out_1 (pinGood, PASS) AND a NEWER unrelated out_2 (pinOther, FAILED).
    const sharedDir = path.join(fx.vt, 'opus_bind');
    const outMine = path.join(sharedDir, 'out_20261209_230000_1');
    const outOther = path.join(sharedDir, 'out_20261209_235900_9');
    fs.mkdirSync(outMine, { recursive: true });
    fs.mkdirSync(outOther, { recursive: true });
    fs.writeFileSync(path.join(outMine, 'waiter_id.txt'), 'w_mine\r\n', 'utf8');
    fs.writeFileSync(path.join(outMine, 'status.txt'), `slot checkout head ${pinGood}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outMine, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outOther, 'waiter_id.txt'), 'w_other\r\n', 'utf8');
    fs.writeFileSync(path.join(outOther, 'status.txt'), `slot checkout head ${pinOther}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outOther, 'done.txt'), 'done FAILED: wrong job\r\n', 'utf8');
    const olderTime = new Date(Date.now() - 60000);
    const newerTime = new Date(Date.now() + 5000);
    fs.utimesSync(outMine, olderTime, olderTime);
    fs.utimesSync(outOther, newerTime, newerTime);
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_mine.bat'), '@echo off\r\n', 'ascii');

    // Case B: matched out_* has NO done.txt -> must FAIL (never pass via -notmatch 'FAILED') and NOT start Neon look!
    const noDoneDir = path.join(fx.vt, 'opus_nodone', 'out_20261209_231000_1');
    fs.mkdirSync(noDoneDir, { recursive: true });
    fs.writeFileSync(path.join(noDoneDir, 'waiter_id.txt'), 'w_nodone\r\n', 'utf8');
    fs.writeFileSync(path.join(noDoneDir, 'status.txt'), `slot checkout head ${pinNoDone}\r\n`, 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_nodone.bat'), '@echo off\r\n', 'ascii');

    // Case C: only an unrelated out_* exists in job_dir -> must fail closed with attempt_dir=''
    const unrelDir = path.join(fx.vt, 'opus_unrel', 'out_20261209_231500_1');
    fs.mkdirSync(unrelDir, { recursive: true });
    fs.writeFileSync(path.join(unrelDir, 'status.txt'), `slot checkout head ${pinOther}\r\n`, 'utf8');
    fs.writeFileSync(path.join(unrelDir, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_unrel.bat'), '@echo off\r\n', 'ascii');

    const specs = [
      { id: 'w_mine', label: 'WMINE', state: 'queued', pin: pinGood, queue: { bat_name: 'q_mine.bat', job_dir: 'opus_bind', queued_utc: '2026-12-09T00:00:00Z' } },
      { id: 'w_nodone', label: 'WNODONE', state: 'queued', pin: pinNoDone, queue: { bat_name: 'q_nodone.bat', job_dir: 'opus_nodone', queued_utc: '2026-12-09T00:00:00Z' }, look: { enabled: true, branch: 'neon/no-look', brief: 'must not start' } },
      { id: 'w_unrel', label: 'WUNREL', state: 'queued', pin: pinUnrelated, queue: { bat_name: 'q_unrel.bat', job_dir: 'opus_unrel', queued_utc: '2026-12-09T00:00:00Z' }, look: { enabled: true, branch: 'neon/no-look2', brief: 'must not start' } },
    ];
    const specPaths11 = specs.map(sp => {
      const p = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(p, JSON.stringify(sp), 'utf8');
      return p;
    });
    const addBatch11 = await fx.addSpecsBatch(specPaths11);
    assert.equal(addBatch11.status, 0, addBatch11.out);

    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_mine').state, 'done', 'must bind to matching pin attempt and ignore newer unrelated out_*');
    assert.equal(path.basename(byId.get('w_mine').result.attempt_dir), 'out_20261209_230000_1');
    assert.equal(byId.get('w_nodone').state, 'failed', 'missing done.txt must fail (require positive PASS receipt)');
    assert.equal(byId.get('w_unrel').state, 'failed', 'unrelated out_* must not bind or pass');
    assert.equal(byId.get('w_unrel').result.attempt_dir, '');
    assert.equal(fx.readState().t3Calls.length, 0, 'Neon look must not start on missing done.txt or unbound attempt');
  });

  // ------------------------------------------------------------------ 12. Artoo #4: bounded timeout + registry lock free during slow commands
  check('Artoo 4: bounded command deadline aborts hung external command and keeps registry lock free for concurrent -Add', async () => {
    const fx = createFixture(tmpRoot, 'artoo4-timeout-lock');
    const pin = '5151515151515151515151515151515151515151';
    const markerFile = path.join(fx.dir, 'gh_started.marker');

    fx.updateState(s => {
      s.branches['neon/hung'] = pin;
      s.pulls['8001'] = { _hangMs: 25000, _markerFile: markerFile };
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
    });

    const sp = path.join(fx.dir, 'hung.json');
    fs.writeFileSync(sp, JSON.stringify({
      id: 'w_hung', label: 'WHUNG', branch: 'neon/hung', pin, pr_number: 8001,
      queue: { bat_name: 'q_hung.bat' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([sp])).status, 0);

    const psArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
    psArgs.push('-File', WAITER_PS1, '-PcRoot', fx.vt, '-Once');
    const sep = IS_WIN ? ';' : ':';
    const env = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_FAKE_FREE_GB: '100',
      PC_WAITER_CMD_TIMEOUT_SECONDS: '2',
      FAKE_SHIM_STATE: fx.statePath,
      PATH: path.dirname(fx.ghShim) + sep + (process.env.PATH || ''),
    };

    const sleep = ms => new Promise(res => setTimeout(res, ms));
    const startedAt = Date.now();
    const child = spawn(PS_EXE, psArgs, { cwd: fx.dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let childOut = '';
    child.stdout.on('data', b => { childOut += b; });
    child.stderr.on('data', b => { childOut += b; });
    const closePromise = new Promise(resolve => {
      child.on('close', code => resolve(code));
      child.on('error', err => resolve('ERR:' + err.message));
    });

    const waitStart = Date.now();
    while (!fs.existsSync(markerFile) && Date.now() - waitStart < 10000) {
      await sleep(50);
    }
    assert.equal(fs.existsSync(markerFile), true, 'hanging gh shim must have started');

    // While gh is hanging inside Step-SingleWaiter, concurrent -Add must acquire waiters.json.lock immediately and succeed!
    const concurrentAdd = await fx.runWaiter(['-Add', '-Id', 'concurrent_added', '-Label', 'CONC', '-Pin', pin, '-Branch', 'neon/conc']);
    assert.equal(concurrentAdd.status, 0, 'concurrent -Add must succeed while external command hangs: ' + concurrentAdd.out);

    const exitCode = await Promise.race([
      closePromise,
      sleep(15000).then(() => 'TIMEOUT'),
    ]);
    const elapsedMs = Date.now() - startedAt;
    if (exitCode === 'TIMEOUT') {
      child.kill('SIGKILL');
      assert.fail('waiter_loop -Once hung instead of timing out the 2 s external command');
    }
    assert.equal(exitCode, 0, 'waiter_loop -Once must exit 0 after timing out hung gh: ' + childOut);
    assert.ok(elapsedMs < 15000, `bounded 2 s timeout must complete well before 25 s hang (took ${elapsedMs} ms)`);

    const reg = fx.readRegistry();
    const byId = new Map(reg.waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_hung').state, 'waiting_checks', 'timed-out PR check must hold job pending');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_hung.bat')), false, 'timed-out PR check must never queue bat');
    assert.ok(byId.has('concurrent_added'), 'concurrently added waiter must be preserved in registry');
    const logText = fs.readFileSync(path.join(fx.board, 'waiter_loop.log'), 'utf8');
    assert.match(logText, /Command timed out after 2s/i, 'log must record bounded command timeout');
  });

  // ------------------------------------------------------------------ 13. Artoo R2 #1: same-pin collision + paired control receipt + opus_job_head.bat wiring
  check('Artoo R2-1: two runs of the exact same pin bind strictly by receipt, paired runs require control receipt, and opus_job_head.bat wires both', async () => {
    const headSrc = fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat'), 'utf8');
    assert.match(headSrc, /if defined PC_WAITER_ATTEMPT_RECEIPT > "%PC_WAITER_ATTEMPT_RECEIPT%" echo %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_ID > "%OJ_OUT%\\waiter_id\.txt" echo %PC_WAITER_ID%/);
    assert.match(headSrc, /if defined PC_WAITER_HEAD_RECEIPT if \/i "%~2"=="head" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_HEAD_RECEIPT if \/i "%~2"=="candidate" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_HEAD_RECEIPT if \/i "%~2"=="new" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_HEAD_RECEIPT if \/i "%~2"=="bench" > "%PC_WAITER_HEAD_RECEIPT%" echo %~3 %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_CONTROL_RECEIPT if \/i "%~2"=="control" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%/);
    assert.match(headSrc, /if defined PC_WAITER_CONTROL_RECEIPT if \/i "%~2"=="old" > "%PC_WAITER_CONTROL_RECEIPT%" echo %~3 %OJ_OUT%/);

    const fx = createFixture(tmpRoot, 'artoo-r2-samepin');
    const samePin = '6161616161616161616161616161616161616161';
    const ctrlPin = '6262626262626262626262626262626262626262';
    const wrongCtrl = '6363636363636363636363636363636363636363';

    const sharedDir = path.join(fx.vt, 'opus_samepin');
    const outRun1 = path.join(sharedDir, 'out_20261210_000100_1');
    const outRun2 = path.join(sharedDir, 'out_20261210_000500_2');
    fs.mkdirSync(outRun1, { recursive: true });
    fs.mkdirSync(outRun2, { recursive: true });
    // Both attempts checked out the EXACT SAME head pin!
    fs.writeFileSync(path.join(outRun1, 'status.txt'), `slot checkout head ${samePin}\r\nslot checkout control ${ctrlPin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outRun1, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outRun2, 'status.txt'), `slot checkout head ${samePin}\r\nslot checkout control ${ctrlPin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outRun2, 'done.txt'), 'done FAILED: second run of same pin\r\n', 'utf8');
    const tOld = new Date(Date.now() - 60000);
    const tNew = new Date(Date.now() + 5000);
    fs.utimesSync(outRun1, tOld, tOld);
    fs.utimesSync(outRun2, tNew, tNew);

    // Per-waiter attempt + bound control receipts bind run 1 and run 2 unambiguously.
    fs.writeFileSync(path.join(sharedDir, '.waiter_attempt_sp_r1.txt'), outRun1 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(sharedDir, '.waiter_control_sp_r1.txt'), `${ctrlPin} ${outRun1}\r\n`, 'utf8');
    fs.writeFileSync(path.join(sharedDir, '.waiter_attempt_sp_r2.txt'), outRun2 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(sharedDir, '.waiter_control_sp_r2.txt'), `${ctrlPin} ${outRun2}\r\n`, 'utf8');
    // Paired waiter missing control receipt + paired waiter with mismatched control receipt:
    fs.writeFileSync(path.join(sharedDir, '.waiter_attempt_sp_noctrl.txt'), outRun1 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(sharedDir, '.waiter_attempt_sp_badctrl.txt'), outRun1 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(sharedDir, '.waiter_control_sp_badctrl.txt'), `${wrongCtrl} ${outRun1}\r\n`, 'utf8');

    for (const qn of ['q_sp_r1.bat', 'q_sp_r2.bat', 'q_sp_unbound.bat', 'q_sp_noctrl.bat', 'q_sp_badctrl.bat']) {
      fs.writeFileSync(path.join(fx.queueDir, 'done', qn), '@echo off\r\n', 'ascii');
    }

    const specs = [
      { id: 'sp_r1', label: 'SPR1', state: 'queued', pin: samePin, control_pin: ctrlPin, queue: { bat_name: 'q_sp_r1.bat', job_dir: 'opus_samepin', queued_utc: '2026-12-09T00:00:00Z' } },
      { id: 'sp_r2', label: 'SPR2', state: 'queued', pin: samePin, control_pin: ctrlPin, queue: { bat_name: 'q_sp_r2.bat', job_dir: 'opus_samepin', queued_utc: '2026-12-09T00:00:00Z' } },
      { id: 'sp_unbound', label: 'SPUNB', state: 'queued', pin: samePin, queue: { bat_name: 'q_sp_unbound.bat', job_dir: 'opus_samepin', queued_utc: '2026-12-09T00:00:00Z' } },
      { id: 'sp_noctrl', label: 'SPNOCTRL', state: 'queued', pin: samePin, control_pin: ctrlPin, queue: { bat_name: 'q_sp_noctrl.bat', job_dir: 'opus_samepin', queued_utc: '2026-12-09T00:00:00Z' } },
      { id: 'sp_badctrl', label: 'SPBADCTRL', state: 'queued', pin: samePin, control_pin: ctrlPin, queue: { bat_name: 'q_sp_badctrl.bat', job_dir: 'opus_samepin', queued_utc: '2026-12-09T00:00:00Z' } },
    ];
    const specPaths13 = specs.map(sp => {
      const p = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(p, JSON.stringify(sp), 'utf8');
      return p;
    });
    const addBatch13 = await fx.addSpecsBatch(specPaths13);
    assert.equal(addBatch13.status, 0, addBatch13.out);

    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('sp_r1').state, 'done', 'run 1 must bind strictly to outRun1 despite newer same-pin outRun2');
    assert.equal(path.basename(byId.get('sp_r1').result.attempt_dir), 'out_20261210_000100_1');
    assert.equal(byId.get('sp_r2').state, 'failed', 'run 2 must bind strictly to outRun2 and report its failure');
    assert.equal(path.basename(byId.get('sp_r2').result.attempt_dir), 'out_20261210_000500_2');
    assert.equal(byId.get('sp_unbound').state, 'failed', 'pin-only fallback must not bind without receipt or waiter marker');
    assert.equal(byId.get('sp_unbound').result.attempt_dir, '');
    assert.equal(byId.get('sp_noctrl').state, 'failed', 'paired run without control receipt must fail closed');
    assert.equal(byId.get('sp_noctrl').result.attempt_dir, '');
    assert.equal(byId.get('sp_badctrl').state, 'failed', 'paired run with mismatched control receipt must fail closed');
    assert.equal(byId.get('sp_badctrl').result.attempt_dir, '');
  });

  // ------------------------------------------------------------------ 14. Artoo R2 #2: cancel during preflight + live -Once daemon lock
  check('Artoo R2-2: cancel during preflight writes zero queue/launcher files and live -Once shares daemon lock', async () => {
    const fx = createFixture(tmpRoot, 'artoo-r2-cancel-race');
    const pin = '7171717171717171717171717171717171717171';
    const fetchMarker = path.join(fx.dir, 'git_fetch_started.marker');
    const fetchRelease = path.join(fx.dir, 'git_fetch_release.signal');

    fx.updateState(s => {
      s.branches['neon/cancel-race'] = pin;
      s.repoCommits[pin] = true;
      s.repoFiles[`${pin}:tools/pc/jobs/RACE_JOB.bat`] = '@echo off\nexit /b 0\n';
      s.checkRuns[pin] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.gitFetchMarkerFile = fetchMarker;
      s.gitFetchReleaseFile = fetchRelease;
      s.gitFetchMaxWaitMs = 45000;
    });

    const sp = path.join(fx.dir, 'race.json');
    fs.writeFileSync(sp, JSON.stringify({
      id: 'w_cancel_race', label: 'WRACE', branch: 'neon/cancel-race', pin,
      queue: { bat_name: 'q_cancel_race.bat', job_dir: 'opus_race', bat_source: 'repo', bat_repo_path: 'tools/pc/jobs/RACE_JOB.bat' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([sp])).status, 0);

    const psArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
    psArgs.push('-File', WAITER_PS1, '-PcRoot', fx.vt, '-Once');
    const sep = IS_WIN ? ';' : ':';
    const env = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_FAKE_FREE_GB: '100',
      FAKE_SHIM_STATE: fx.statePath,
      PATH: path.dirname(fx.ghShim) + sep + (process.env.PATH || ''),
    };

    const sleep = ms => new Promise(res => setTimeout(res, ms));
    const child = spawn(PS_EXE, psArgs, { cwd: fx.dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let childOut = '';
    child.stdout.on('data', b => { childOut += b; });
    child.stderr.on('data', b => { childOut += b; });
    const closePromise = new Promise(resolve => {
      child.on('close', code => resolve(code));
      child.on('error', err => resolve('ERR:' + err.message));
    });

    try {
      const waitStart = Date.now();
      while (!fs.existsSync(fetchMarker) && child.exitCode === null && Date.now() - waitStart < 30000) {
        await sleep(50);
      }
      assert.equal(fs.existsSync(fetchMarker), true, 'git fetch preflight must have started: ' + childOut);

      // While first live -Once is deterministically paused in git fetch, a second live -Once must fail closed on waiter_loop.daemon.lock!
      const racingOnce = await fx.runWaiter(['-Once']);
      assert.notEqual(racingOnce.status, 0, 'second live -Once must be refused while daemon lock is held');
      assert.match(racingOnce.out, /Could not acquire lock/i);

      // Operator -Cancel saves cancelled state to waiters.json while git fetch is still gated.
      const cancelRes = await fx.runWaiter(['-Cancel', 'w_cancel_race']);
      assert.equal(cancelRes.status, 0, cancelRes.out);
      assert.equal(fx.readRegistry().waiters.find(x => x.id === 'w_cancel_race').state, 'cancelled');
    } finally {
      // Release fake git fetch so first -Once can proceed into its under-lock recheck and exit cleanly.
      fs.writeFileSync(fetchRelease, 'release\n', 'utf8');
    }

    const exitCode = await Promise.race([closePromise, sleep(45000).then(() => 'TIMEOUT')]);
    if (exitCode === 'TIMEOUT') { child.kill('SIGKILL'); assert.fail('first -Once timed out'); }
    assert.equal(exitCode, 0, childOut);

    const w = fx.readRegistry().waiters.find(x => x.id === 'w_cancel_race');
    assert.equal(w.state, 'cancelled', 'waiter must remain cancelled');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_cancel_race.bat')), false, 'cancelled waiter must write ZERO queue bats');
    assert.equal(fs.existsSync(path.join(fx.vt, 'opus_race')), false, 'cancelled waiter must write ZERO launcher bats');
  });

  // ------------------------------------------------------------------ 15. Artoo R2 #3: stalled stdin reader times out cleanly
  check('Artoo R2-3: stalled stdin reader with 256 KB payload times out under bounded deadline and cleans up child', async () => {
    const fx = createFixture(tmpRoot, 'artoo-r2-stalled-stdin');
    const pin = '8181818181818181818181818181818181818181';
    const relaySha = '8282828282828282828282828282828282828282';
    const stallMarker = path.join(fx.dir, 't3_stall.marker');

    const outDir = path.join(fx.vt, 'opus_stdin', 'out_20261210_001000_1');
    fs.mkdirSync(outDir, { recursive: true });
    fs.writeFileSync(path.join(outDir, 'waiter_id.txt'), 'w_stdin_stall\r\n', 'utf8');
    fs.writeFileSync(path.join(outDir, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outDir, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_stdin.bat'), '@echo off\r\n', 'ascii');

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-stdin'] = relaySha;
      s.t3StallStdinMs = 25000;
      s.t3StallMarkerFile = stallMarker;
    });

    // 256 KB brief exceeds both Windows (~4 KB) and Linux (~64 KB) pipe buffers so blocking Write() would hang forever.
    // Seed verified relay state so the short command timeout exercises Start-NeonLook + stalled t3 stdin directly
    // instead of timing out a nested PowerShell cold-start of fake_relay_push.ps1 under parallel CPU load.
    const hugeBrief = 'INSPECT ' + 'X'.repeat(262144);
    const sp = path.join(fx.dir, 'stdin_stall.json');
    fs.writeFileSync(sp, JSON.stringify({
      id: 'w_stdin_stall',
      label: 'WSTALL',
      state: 'relaying',
      pin,
      queue: { bat_name: 'q_stdin.bat', job_dir: 'opus_stdin', queued_utc: '2026-12-09T00:00:00Z' },
      relay: { enabled: true, tag: 'pc-out-stdin', mode: 'results', verified_sha: relaySha },
      look: { enabled: true, branch: 'neon/issue-3517-stall-look', brief: hugeBrief },
      result: { attempt_dir: outDir, done_line: 'done PASS', relay_sha: relaySha, relay_event_logged: true },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([sp])).status, 0);

    const t0 = Date.now();
    const res = await fx.runWaiter(['-Once'], { PC_WAITER_CMD_TIMEOUT_SECONDS: '4' });
    const elapsedMs = Date.now() - t0;
    assert.equal(res.status, 0, res.out);
    const w = fx.readRegistry().waiters.find(x => x.id === 'w_stdin_stall');
    assert.equal(fs.existsSync(stallMarker), true, 'stalled t3 child must have started: ' + JSON.stringify(w));
    assert.ok(elapsedMs < 20000, `stalled stdin must time out near 4 s, not hang 25 s (took ${elapsedMs} ms)`);
    assert.equal(w.state, 'failed', 'timed-out look launch must fail closed');
    assert.match(w.result.reason, /Command timed out after 4s/i);
  });

  // ------------------------------------------------------------------ 16. Artoo R3 #1 + Blocking 2: require positive bound candidate proof (reject SHA-only receipts)
  check('Artoo R3-1 + B2: missing proof, wrong-attempt receipt, and SHA-only receipt all fail closed while bound receipt and status.txt fallback pass', async () => {
    const fx = createFixture(tmpRoot, 'artoo-r3-candidate-proof');
    const pin = '9191919191919191919191919191919191919191';
    const ctrlPin = '9393939393939393939393939393939393939393';
    const relaySha = '9292929292929292929292929292929292929292';

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-noproof'] = relaySha;
      s.relayBranches['pc-out-headrec'] = relaySha;
      s.relayBranches['pc-out-wrongdir'] = relaySha;
      s.relayBranches['pc-out-shaonly'] = relaySha;
      s.relayBranches['pc-out-statusfb'] = relaySha;
      s.relayBranches['pc-out-ctrlshaonly'] = relaySha;
    });

    // Case A: valid attempt receipt + done PASS + status.txt WITHOUT any candidate checkout line + NO PC_WAITER_HEAD_RECEIPT -> MUST fail closed and NEVER stage/relay!
    const dirA = path.join(fx.vt, 'opus_noproof');
    const outA = path.join(dirA, 'out_20261210_020000_1');
    fs.mkdirSync(outA, { recursive: true });
    fs.writeFileSync(path.join(dirA, '.waiter_attempt_w_noproof.txt'), outA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'waiter_id.txt'), 'w_noproof\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'status.txt'), 'watchdog pinned for this job\r\nprofile: throwaway\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_noproof.bat'), '@echo off\r\n', 'ascii');

    // Case B: valid attempt receipt + done PASS + NO status.txt, WITH matching PC_WAITER_HEAD_RECEIPT bound to THIS SAME attempt -> MUST pass & relay!
    const dirB = path.join(fx.vt, 'opus_headrec');
    const outB = path.join(dirB, 'out_20261210_020100_1');
    fs.mkdirSync(outB, { recursive: true });
    fs.writeFileSync(path.join(dirB, '.waiter_attempt_w_headrec.txt'), outB + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirB, '.waiter_head_w_headrec.txt'), `${pin} ${outB}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outB, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_headrec.bat'), '@echo off\r\n', 'ascii');

    // Case C: valid attempt receipt + done PASS + PC_WAITER_HEAD_RECEIPT naming a DIFFERENT attempt folder -> MUST fail closed and NOT relay!
    const dirC = path.join(fx.vt, 'opus_wrongdir');
    const outC = path.join(dirC, 'out_20261210_020200_1');
    const otherC = path.join(dirC, 'out_20261210_020200_9');
    fs.mkdirSync(outC, { recursive: true });
    fs.mkdirSync(otherC, { recursive: true });
    fs.writeFileSync(path.join(dirC, '.waiter_attempt_w_wrongdir.txt'), outC + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirC, '.waiter_head_w_wrongdir.txt'), `${pin} ${otherC}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outC, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_wrongdir.bat'), '@echo off\r\n', 'ascii');

    // Case D (Blocking 2): valid attempt receipt + done PASS + SHA-only PC_WAITER_HEAD_RECEIPT (missing attempt path) -> MUST fail closed and NOT stage/relay!
    const dirD = path.join(fx.vt, 'opus_shaonly');
    const outD = path.join(dirD, 'out_20261210_020300_1');
    fs.mkdirSync(outD, { recursive: true });
    fs.writeFileSync(path.join(dirD, '.waiter_attempt_w_shaonly.txt'), outD + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirD, '.waiter_head_w_shaonly.txt'), `${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outD, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_shaonly.bat'), '@echo off\r\n', 'ascii');

    // Case E: valid attempt receipt + done PASS + bound status.txt checkout line with NO PC_WAITER_HEAD_RECEIPT -> bound status-line fallback MUST still pass & relay!
    const dirE = path.join(fx.vt, 'opus_statusfb');
    const outE = path.join(dirE, 'out_20261210_020400_1');
    fs.mkdirSync(outE, { recursive: true });
    fs.writeFileSync(path.join(dirE, '.waiter_attempt_w_statusfb.txt'), outE + '\r\n', 'utf8');
    fs.writeFileSync(path.join(outE, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outE, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_statusfb.bat'), '@echo off\r\n', 'ascii');

    // Case F (Blocking 2 paired): valid candidate proof + SHA-only PC_WAITER_CONTROL_RECEIPT (missing attempt path) -> MUST fail closed and NOT stage/relay!
    const dirF = path.join(fx.vt, 'opus_ctrlshaonly');
    const outF = path.join(dirF, 'out_20261210_020500_1');
    fs.mkdirSync(outF, { recursive: true });
    fs.writeFileSync(path.join(dirF, '.waiter_attempt_w_ctrlshaonly.txt'), outF + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirF, '.waiter_head_w_ctrlshaonly.txt'), `${pin} ${outF}\r\n`, 'utf8');
    fs.writeFileSync(path.join(dirF, '.waiter_control_w_ctrlshaonly.txt'), `${ctrlPin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outF, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_ctrlshaonly.bat'), '@echo off\r\n', 'ascii');

    const specs = [
      {
        id: 'w_noproof', label: 'WNOPROOF', state: 'queued', pin,
        queue: { bat_name: 'q_noproof.bat', job_dir: 'opus_noproof', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-noproof', mode: 'results', stage_dir: 'stage_noproof' },
        look: { enabled: true, branch: 'neon/noproof-look', brief: 'must not run' },
      },
      {
        id: 'w_headrec', label: 'WHEADREC', state: 'queued', pin,
        queue: { bat_name: 'q_headrec.bat', job_dir: 'opus_headrec', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-headrec', mode: 'results' },
      },
      {
        id: 'w_wrongdir', label: 'WWRONGDIR', state: 'queued', pin,
        queue: { bat_name: 'q_wrongdir.bat', job_dir: 'opus_wrongdir', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-wrongdir', mode: 'results', stage_dir: 'stage_wrongdir' },
      },
      {
        id: 'w_shaonly', label: 'WSHAONLY', state: 'queued', pin,
        queue: { bat_name: 'q_shaonly.bat', job_dir: 'opus_shaonly', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-shaonly', mode: 'results', stage_dir: 'stage_shaonly' },
        look: { enabled: true, branch: 'neon/shaonly-look', brief: 'must not run' },
      },
      {
        id: 'w_statusfb', label: 'WSTATUSFB', state: 'queued', pin,
        queue: { bat_name: 'q_statusfb.bat', job_dir: 'opus_statusfb', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-statusfb', mode: 'results' },
      },
      {
        id: 'w_ctrlshaonly', label: 'WCTRLSHAONLY', state: 'queued', pin, control_pin: ctrlPin,
        queue: { bat_name: 'q_ctrlshaonly.bat', job_dir: 'opus_ctrlshaonly', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-ctrlshaonly', mode: 'results', stage_dir: 'stage_ctrlshaonly' },
      },
    ];
    const specPaths16 = specs.map(sp => {
      const p = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(p, JSON.stringify(sp), 'utf8');
      return p;
    });
    const addBatch16 = await fx.addSpecsBatch(specPaths16);
    assert.equal(addBatch16.status, 0, addBatch16.out);

    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    const wA = byId.get('w_noproof');
    assert.equal(wA.state, 'failed', 'attempt with no candidate checkout proof must fail closed');
    assert.equal(wA.result.attempt_dir, '');
    assert.equal(wA.result.relay_sha, '', 'must NOT relay when candidate checkout proof is missing');
    assert.match(wA.result.reason, /no positive candidate checkout proof/i);
    assert.match(wA.result.reason, /NOT relayed/);
    assert.equal(fs.existsSync(path.join(fx.vt, 'stage_noproof')), false, 'must NOT create stage_dir when candidate proof is missing');
    assert.equal(fx.readState().t3Calls.length, 0, 'must NOT start Neon look when candidate proof is missing');

    const wB = byId.get('w_headrec');
    assert.equal(wB.state, 'done', 'matching PC_WAITER_HEAD_RECEIPT for same attempt must certify PASS and relay');
    assert.equal(wB.result.relay_sha, relaySha);

    const wC = byId.get('w_wrongdir');
    assert.equal(wC.state, 'failed', 'head receipt naming a different attempt folder must fail closed');
    assert.equal(wC.result.relay_sha, '', 'must NOT relay when head receipt points to a different attempt');
    assert.match(wC.result.reason, /does not match bound attempt/i);
    assert.equal(fs.existsSync(path.join(fx.vt, 'stage_wrongdir')), false);

    const wD = byId.get('w_shaonly');
    assert.equal(wD.state, 'failed', 'SHA-only candidate head receipt must fail closed');
    assert.equal(wD.result.attempt_dir, '');
    assert.equal(wD.result.relay_sha, '', 'must NOT relay on SHA-only candidate head receipt');
    assert.match(wD.result.reason, /missing bound attempt path/i);
    assert.match(wD.result.reason, /SHA-only receipt rejected/i);
    assert.match(wD.result.reason, /NOT relayed/);
    assert.equal(fs.readdirSync(fx.vt).some(n => n.startsWith('stage_shaonly')), false, 'must NOT create stage_dir on SHA-only receipt');

    const wE = byId.get('w_statusfb');
    assert.equal(wE.state, 'done', 'bound status.txt checkout line fallback must still pass without PC_WAITER_HEAD_RECEIPT');
    assert.equal(wE.result.relay_sha, relaySha);

    const wF = byId.get('w_ctrlshaonly');
    assert.equal(wF.state, 'failed', 'SHA-only paired control receipt must fail closed');
    assert.equal(wF.result.relay_sha, '', 'must NOT relay on SHA-only control receipt');
    assert.match(wF.result.reason, /missing bound attempt path/i);
    assert.equal(fs.readdirSync(fx.vt).some(n => n.startsWith('stage_ctrlshaonly')), false);

    const relayJobs = fx.readRelayCalls().map(c => c.job || c.branch);
    assert.deepEqual(relayJobs.sort(), ['headrec', 'statusfb'], 'only w_headrec and w_statusfb may invoke relay');
    assert.equal(fx.readState().t3Calls.length, 0, 'no failed candidate proof case may start Neon look');
  });

  // ------------------------------------------------------------------ 17. Artoo R3 #2: atomic phase-claim and -Cancel reporting at relay and look boundaries
  check('Artoo R3-2: atomic phase-claim at relay and look boundaries makes -Cancel report committed phase explicitly and stops unstarted follow-up phases', async () => {
    const sleep = ms => new Promise(res => setTimeout(res, ms));
    const sep = IS_WIN ? ';' : ':';

    // Sub-case A: -Cancel while relay phase is already claimed -> reports phase_committed=relaying AND blocks subsequent Neon look!
    {
      const fx = createFixture(tmpRoot, 'artoo-r3-cancel-relay');
      const pin = 'a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3a3';
      const relaySha = 'b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3';
      const relayMarker = path.join(fx.dir, 'relay_started.marker');
      const relayRelease = path.join(fx.dir, 'relay_release.signal');

      const outDir = path.join(fx.vt, 'opus_rel_claim', 'out_20261210_021000_1');
      fs.mkdirSync(outDir, { recursive: true });
      fs.writeFileSync(path.join(fx.vt, 'opus_rel_claim', '.waiter_attempt_w_rel_claim.txt'), outDir + '\r\n', 'utf8');
      fs.writeFileSync(path.join(outDir, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
      fs.writeFileSync(path.join(outDir, 'done.txt'), 'done PASS\r\n', 'utf8');
      fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_rel_claim.bat'), '@echo off\r\n', 'ascii');

      fx.updateState(s => {
        s.relayPushSha = relaySha;
        s.relayBranches['pc-out-relclaim'] = relaySha;
        s.relayMarkerFile = relayMarker;
        s.relayReleaseFile = relayRelease;
        s.relayMaxWaitMs = 45000;
      });

      const sp = path.join(fx.dir, 'rel_claim.json');
      fs.writeFileSync(sp, JSON.stringify({
        id: 'w_rel_claim', label: 'WRELCLAIM', state: 'queued', pin,
        queue: { bat_name: 'q_rel_claim.bat', job_dir: 'opus_rel_claim', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-relclaim', mode: 'results' },
        look: { enabled: true, branch: 'neon/rel-claim-look', brief: 'must NOT start after cancel during relay' },
      }), 'utf8');
      assert.equal((await fx.addSpecsBatch([sp])).status, 0);

      const psArgs = ['-NoProfile', '-NonInteractive'];
      if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
      psArgs.push('-File', WAITER_PS1, '-PcRoot', fx.vt, '-Once');
      const env = {
        ...process.env,
        PC_RUNNER_TEST: '1',
        PC_GPU_MODE: 'none',
        PC_WAITER_FAKE_FREE_GB: '100',
        PC_WAITER_RELAY_PUSH: fx.relay1Cmd,
        PC_WAITER_RELAY2_PUSH: fx.relay2Cmd,
        PC_WAITER_T3_CMD: fx.t3Shim,
        FAKE_SHIM_STATE: fx.statePath,
        FAKE_RELAY_CALLS: fx.relayCallsPath,
        PATH: path.dirname(fx.ghShim) + sep + (process.env.PATH || ''),
      };

      const child = spawn(PS_EXE, psArgs, { cwd: fx.dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      let childOut = '';
      child.stdout.on('data', b => { childOut += b; });
      child.stderr.on('data', b => { childOut += b; });
      const closePromise = new Promise(resolve => {
        child.on('close', code => resolve(code));
        child.on('error', err => resolve('ERR:' + err.message));
      });

      try {
        const t0 = Date.now();
        while (!fs.existsSync(relayMarker) && child.exitCode === null && Date.now() - t0 < 30000) await sleep(50);
        assert.equal(fs.existsSync(relayMarker), true, 'relay helper must have started after claiming phase: ' + childOut);

        // Registry must already record phase_claimed='relaying' while external relay runs with registry lock free!
        const liveBeforeCancel = fx.readRegistry().waiters.find(x => x.id === 'w_rel_claim');
        assert.equal(liveBeforeCancel.phase_claimed, 'relaying', 'phase_claimed must be relaying while relay runs');

        const cancelRes = await fx.runWaiter(['-Cancel', 'w_rel_claim']);
        assert.equal(cancelRes.status, 0, cancelRes.out);
        assert.match(cancelRes.stdout, /phase_committed=relaying/, 'CLI -Cancel must explicitly report committed relay phase');
        assert.match(cancelRes.stdout, /already committed to start/i);

        const afterCancel = fx.readRegistry().waiters.find(x => x.id === 'w_rel_claim');
        assert.equal(afterCancel.state, 'relaying', 'deferred-relay waiter cancelled during committed relay must stay in relaying to finish publishing');
        assert.equal(afterCancel.stale_reason, 'cancelled');
        assert.equal(afterCancel.result_collect_only, true);
        assert.equal(afterCancel.skip_look, true);
        assert.equal(afterCancel.result.cancel_during_phase, 'relaying');
        assert.ok(fx.readEvents().some(l => l.includes("phase 'relaying' already committed to start")), fx.readEvents().join('\n'));
      } finally {
        fs.writeFileSync(relayRelease, 'release\n', 'utf8');
      }

      const exitCode = await Promise.race([closePromise, sleep(45000).then(() => 'TIMEOUT')]);
      if (exitCode === 'TIMEOUT') { child.kill('SIGKILL'); assert.fail('relay-cancel -Once timed out'); }
      assert.equal(exitCode, 0, childOut);

      const finalW = fx.readRegistry().waiters.find(x => x.id === 'w_rel_claim');
      assert.equal(finalW.state, 'done', 'deferred-relay waiter cancelled during committed relay must finish publishing exact-pin results');
      assert.equal(finalW.stale_reason, 'cancelled');
      assert.equal(finalW.phase_claimed, '', 'phase_claimed must be cleared when committed relay finishes');
      assert.equal(finalW.result.cancel_during_phase, 'relaying');
      assert.equal(finalW.result.relay_sha, relaySha, 'committed relay SHA must be recorded');
      assert.equal(finalW.result.look_skipped, true, 'optional Neon look must be marked skipped after -Cancel during relay');
      assert.equal(fx.readState().t3Calls.length, 0, 'Neon look MUST NOT start after -Cancel during relay');
    }

    // Sub-case B: -Cancel while look launch phase is already claimed -> reports phase_committed=looking explicitly!
    {
      const fx = createFixture(tmpRoot, 'artoo-r3-cancel-look');
      const pin = 'c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4';
      const t3Marker = path.join(fx.dir, 't3_started.marker');
      const t3Release = path.join(fx.dir, 't3_release.signal');

      const outDir = path.join(fx.vt, 'opus_look_claim', 'out_20261210_021500_1');
      fs.mkdirSync(outDir, { recursive: true });
      fs.writeFileSync(path.join(fx.vt, 'opus_look_claim', '.waiter_attempt_w_look_claim.txt'), outDir + '\r\n', 'utf8');
      fs.writeFileSync(path.join(outDir, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
      fs.writeFileSync(path.join(outDir, 'done.txt'), 'done PASS\r\n', 'utf8');
      fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_look_claim.bat'), '@echo off\r\n', 'ascii');

      fx.updateState(s => {
        s.t3StartThreadId = 'thr_committed_look';
        s.t3StartMarkerFile = t3Marker;
        s.t3StartReleaseFile = t3Release;
        s.t3StartMaxWaitMs = 45000;
      });

      const sp = path.join(fx.dir, 'look_claim.json');
      fs.writeFileSync(sp, JSON.stringify({
        id: 'w_look_claim', label: 'WLOOKCLAIM', state: 'queued', pin,
        queue: { bat_name: 'q_look_claim.bat', job_dir: 'opus_look_claim', queued_utc: '2026-12-09T00:00:00Z' },
        look: { enabled: true, branch: 'neon/look-claim-branch', brief: 'inspect committed look' },
      }), 'utf8');
      assert.equal((await fx.addSpecsBatch([sp])).status, 0);

      const psArgs = ['-NoProfile', '-NonInteractive'];
      if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
      psArgs.push('-File', WAITER_PS1, '-PcRoot', fx.vt, '-Once');
      const env = {
        ...process.env,
        PC_RUNNER_TEST: '1',
        PC_GPU_MODE: 'none',
        PC_WAITER_FAKE_FREE_GB: '100',
        PC_WAITER_T3_CMD: fx.t3Shim,
        FAKE_SHIM_STATE: fx.statePath,
        PATH: path.dirname(fx.ghShim) + sep + (process.env.PATH || ''),
      };

      const child = spawn(PS_EXE, psArgs, { cwd: fx.dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      let childOut = '';
      child.stdout.on('data', b => { childOut += b; });
      child.stderr.on('data', b => { childOut += b; });
      const closePromise = new Promise(resolve => {
        child.on('close', code => resolve(code));
        child.on('error', err => resolve('ERR:' + err.message));
      });

      try {
        const t0 = Date.now();
        while (!fs.existsSync(t3Marker) && child.exitCode === null && Date.now() - t0 < 30000) await sleep(50);
        assert.equal(fs.existsSync(t3Marker), true, 't3 start must have begun after claiming looking phase: ' + childOut);

        const liveBeforeCancel = fx.readRegistry().waiters.find(x => x.id === 'w_look_claim');
        assert.equal(liveBeforeCancel.phase_claimed, 'looking', 'phase_claimed must be looking while t3 start runs');

        const cancelRes = await fx.runWaiter(['-Cancel', 'w_look_claim']);
        assert.equal(cancelRes.status, 0, cancelRes.out);
        assert.match(cancelRes.stdout, /phase_committed=looking/, 'CLI -Cancel must explicitly report committed looking phase');
        assert.match(cancelRes.stdout, /already committed to start/i);

        const afterCancel = fx.readRegistry().waiters.find(x => x.id === 'w_look_claim');
        assert.equal(afterCancel.state, 'cancelled');
        assert.equal(afterCancel.result.cancel_during_phase, 'looking');
      } finally {
        fs.writeFileSync(t3Release, 'release\n', 'utf8');
      }

      const exitCode = await Promise.race([closePromise, sleep(45000).then(() => 'TIMEOUT')]);
      if (exitCode === 'TIMEOUT') { child.kill('SIGKILL'); assert.fail('look-cancel -Once timed out'); }
      assert.equal(exitCode, 0, childOut);

      const finalW = fx.readRegistry().waiters.find(x => x.id === 'w_look_claim');
      assert.equal(finalW.state, 'cancelled', 'cancelled state must be preserved after committed look start finishes');
      assert.equal(finalW.phase_claimed, '', 'phase_claimed must be cleared when committed look start finishes');
      assert.equal(finalW.look.thread_id, 'thr_committed_look', 'committed look thread_id should be audited');
    }

    // Sub-case C: -Cancel during Start-NeonLook git fetch preflight (BEFORE 'looking' is claimed) -> clean cancel & ZERO t3 calls!
    {
      const fx = createFixture(tmpRoot, 'artoo-r3-cancel-prelook');
      const pin = 'd5d5d5d5d5d5d5d5d5d5d5d5d5d5d5d5d5d5d5d5';
      const fetchMarker = path.join(fx.dir, 'prelook_fetch.marker');
      const fetchRelease = path.join(fx.dir, 'prelook_fetch.release');

      const outDir = path.join(fx.vt, 'opus_prelook', 'out_20261210_022000_1');
      fs.mkdirSync(outDir, { recursive: true });
      fs.writeFileSync(path.join(fx.vt, 'opus_prelook', '.waiter_attempt_w_prelook.txt'), outDir + '\r\n', 'utf8');
      fs.writeFileSync(path.join(outDir, 'status.txt'), `slot checkout head ${pin}\r\n`, 'utf8');
      fs.writeFileSync(path.join(outDir, 'done.txt'), 'done PASS\r\n', 'utf8');
      fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_prelook.bat'), '@echo off\r\n', 'ascii');

      fx.updateState(s => {
        s.gitFetchMarkerFile = fetchMarker;
        s.gitFetchReleaseFile = fetchRelease;
        s.gitFetchMaxWaitMs = 45000;
      });

      const sp = path.join(fx.dir, 'prelook.json');
      fs.writeFileSync(sp, JSON.stringify({
        id: 'w_prelook', label: 'WPRELOOK', state: 'queued', pin,
        queue: { bat_name: 'q_prelook.bat', job_dir: 'opus_prelook', queued_utc: '2026-12-09T00:00:00Z' },
        look: { enabled: true, branch: 'neon/prelook-branch', brief: 'must NOT start' },
      }), 'utf8');
      assert.equal((await fx.addSpecsBatch([sp])).status, 0);

      const psArgs = ['-NoProfile', '-NonInteractive'];
      if (IS_WIN) psArgs.push('-ExecutionPolicy', 'Bypass');
      psArgs.push('-File', WAITER_PS1, '-PcRoot', fx.vt, '-Once');
      const env = {
        ...process.env,
        PC_RUNNER_TEST: '1',
        PC_GPU_MODE: 'none',
        PC_WAITER_FAKE_FREE_GB: '100',
        PC_WAITER_T3_CMD: fx.t3Shim,
        FAKE_SHIM_STATE: fx.statePath,
        PATH: path.dirname(fx.ghShim) + sep + (process.env.PATH || ''),
      };

      const child = spawn(PS_EXE, psArgs, { cwd: fx.dir, env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      let childOut = '';
      child.stdout.on('data', b => { childOut += b; });
      child.stderr.on('data', b => { childOut += b; });
      const closePromise = new Promise(resolve => {
        child.on('close', code => resolve(code));
        child.on('error', err => resolve('ERR:' + err.message));
      });

      try {
        const t0 = Date.now();
        while (!fs.existsSync(fetchMarker) && child.exitCode === null && Date.now() - t0 < 30000) await sleep(50);
        assert.equal(fs.existsSync(fetchMarker), true, 'Start-NeonLook git fetch preflight must have started: ' + childOut);

        const cancelRes = await fx.runWaiter(['-Cancel', 'w_prelook']);
        assert.equal(cancelRes.status, 0, cancelRes.out);
        assert.doesNotMatch(cancelRes.stdout, /phase_committed=/, 'pre-claim cancel must not report a committed phase');
        assert.equal(fx.readRegistry().waiters.find(x => x.id === 'w_prelook').result.cancel_during_phase, '');
      } finally {
        fs.writeFileSync(fetchRelease, 'release\n', 'utf8');
      }

      const exitCode = await Promise.race([closePromise, sleep(45000).then(() => 'TIMEOUT')]);
      if (exitCode === 'TIMEOUT') { child.kill('SIGKILL'); assert.fail('prelook-cancel -Once timed out'); }
      assert.equal(exitCode, 0, childOut);

      const finalW = fx.readRegistry().waiters.find(x => x.id === 'w_prelook');
      assert.equal(finalW.state, 'cancelled');
      assert.equal(fx.readState().t3Calls.length, 0, 'pre-claim cancel MUST abort before t3 thread start');
    }
  }, 9);

  // ------------------------------------------------------------------ 18. Artoo/Muse Blocking 1: stale-stage relay prevention
  check('Artoo/Muse B1: prior stage folder cannot satisfy missing required files, fails closed without relay, and fresh retries isolate stage folders', async () => {
    const fx = createFixture(tmpRoot, 'artoo-b1-stale-stage');
    const pin = 'e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4';
    const pin8 = pin.slice(0, 8);
    const relaySha = 'f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4f4';

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-b1-miss'] = relaySha;
      s.relayBranches['pc-out-b1-retry'] = relaySha;
      s.relayBranches['pc-out-b1-collide'] = relaySha;
    });

    // Seed a prior stage folder at the legacy non-attempt path containing required files + an extra stale picture.
    const stageRoot = path.join(fx.vt, 'relay_stage_b1');
    const priorStage = path.join(stageRoot, `run_${pin8}`);
    const priorTiming = '{"ms":9.9,"run":"prior"}\r\n';
    const priorShot = 'PRIOR_RUN_STALE_SHOT_BYTES';
    const priorExtra = 'PRIOR_RUN_STALE_EXTRA_BYTES';
    fs.mkdirSync(priorStage, { recursive: true });
    fs.writeFileSync(path.join(priorStage, 'timing.json'), priorTiming, 'utf8');
    fs.writeFileSync(path.join(priorStage, 'shot.png'), priorShot, 'utf8');
    fs.writeFileSync(path.join(priorStage, 'stale_only.png'), priorExtra, 'utf8');

    // Sub-case A: New attempt is MISSING required shot.png while prior stage has shot.png -> MUST fail closed, NOT relay, and leave prior stage untouched!
    const dirMiss = path.join(fx.vt, 'opus_b1_miss');
    const outMiss = path.join(dirMiss, 'out_20261210_030000_2');
    fs.mkdirSync(outMiss, { recursive: true });
    fs.writeFileSync(path.join(dirMiss, '.waiter_attempt_w_b1_miss.txt'), outMiss + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirMiss, '.waiter_head_w_b1_miss.txt'), `${pin} ${outMiss}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outMiss, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outMiss, 'timing.json'), '{"ms":11.1,"run":"missing_shot"}\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_b1_miss.bat'), '@echo off\r\n', 'ascii');

    const spMiss = path.join(fx.dir, 'sp_b1_miss.json');
    fs.writeFileSync(spMiss, JSON.stringify({
      id: 'w_b1_miss',
      label: 'WB1MISS',
      state: 'queued',
      pin,
      queue: {
        bat_name: 'q_b1_miss.bat',
        job_dir: 'opus_b1_miss',
        queued_utc: '2026-12-09T00:00:00Z',
        need_files: ['timing.json', 'shot.png'],
      },
      relay: { enabled: true, tag: 'pc-out-b1-miss', mode: 'results', stage_dir: 'relay_stage_b1/run_{pin8}' },
      look: { enabled: true, branch: 'neon/b1-miss-look', brief: 'must NOT start on missing shot.png' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([spMiss])).status, 0);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);

    const wMiss = fx.readRegistry().waiters.find(x => x.id === 'w_b1_miss');
    assert.equal(wMiss.state, 'failed', 'attempt missing required shot.png must fail closed despite prior stage having shot.png');
    assert.deepEqual(wMiss.result.missing_files, ['shot.png']);
    assert.equal(wMiss.result.relay_sha, '', 'must NOT relay when required file is missing in current attempt');
    assert.equal(wMiss.result.stage_dir_resolved, '', 'must NOT stage when required file is missing in current attempt');
    assert.match(wMiss.result.reason, /missing required output file\(s\) in current attempt \(shot\.png\); NOT relayed/i);
    assert.equal(fx.readRelayCalls().length, 0, 'relay helper must NEVER be invoked when current attempt is missing a required file');
    assert.equal(fx.readState().t3Calls.length, 0, 'Neon look must NEVER start when current attempt is missing a required file');
    // Verify prior stage folder and contents were left completely untouched and no new stage folder was created.
    assert.deepEqual(fs.readdirSync(stageRoot), [`run_${pin8}`], 'no new stage directory may be created on missing-file failure');
    assert.equal(fs.readFileSync(path.join(priorStage, 'timing.json'), 'utf8'), priorTiming, 'prior stage timing.json must stay untouched');
    assert.equal(fs.readFileSync(path.join(priorStage, 'shot.png'), 'utf8'), priorShot, 'prior stage shot.png must stay untouched');
    assert.equal(fs.readFileSync(path.join(priorStage, 'stale_only.png'), 'utf8'), priorExtra, 'prior stage extra file must stay untouched');
    assert.equal(fs.existsSync(path.join(priorStage, 'README_pc.md')), false, 'prior stage must not be modified');

    // Sub-case B: Valid retry with same pin and stage_dir template -> stages into fresh attempt-specific folder, leaving prior stage untouched and zero stale files relayed!
    const dirRetry = path.join(fx.vt, 'opus_b1_retry');
    const outRetry = path.join(dirRetry, 'out_20261210_030500_3');
    fs.mkdirSync(outRetry, { recursive: true });
    fs.writeFileSync(path.join(dirRetry, '.waiter_attempt_w_b1_retry.txt'), outRetry + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirRetry, '.waiter_head_w_b1_retry.txt'), `${pin} ${outRetry}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outRetry, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outRetry, 'timing.json'), '{"ms":10.2,"run":"retry_fresh"}\r\n', 'utf8');
    fs.writeFileSync(path.join(outRetry, 'shot.png'), 'FRESH_RETRY_SHOT_BYTES', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_b1_retry.bat'), '@echo off\r\n', 'ascii');

    const spRetry = path.join(fx.dir, 'sp_b1_retry.json');
    fs.writeFileSync(spRetry, JSON.stringify({
      id: 'w_b1_retry',
      label: 'WB1RETRY',
      state: 'queued',
      pin,
      queue: {
        bat_name: 'q_b1_retry.bat',
        job_dir: 'opus_b1_retry',
        queued_utc: '2026-12-09T00:00:00Z',
        need_files: ['timing.json', 'shot.png'],
      },
      relay: { enabled: true, tag: 'pc-out-b1-retry', mode: 'results', stage_dir: 'relay_stage_b1/run_{pin8}' },
    }), 'utf8');

    // Sub-case C: Even if an attempt-specific stage folder name already exists on disk, daemon leaves it untouched and allocates a fresh sibling!
    const dirCol = path.join(fx.vt, 'opus_b1_collide');
    const outCol = path.join(dirCol, 'out_20261210_031000_4');
    const preExistingAttemptStage = path.join(stageRoot, `run_${pin8}_out_20261210_031000_4`);
    fs.mkdirSync(preExistingAttemptStage, { recursive: true });
    fs.writeFileSync(path.join(preExistingAttemptStage, 'collision_stale.png'), 'COLLISION_STALE_BYTES', 'utf8');
    fs.mkdirSync(outCol, { recursive: true });
    fs.writeFileSync(path.join(dirCol, '.waiter_attempt_w_b1_collide.txt'), outCol + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirCol, '.waiter_head_w_b1_collide.txt'), `${pin} ${outCol}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outCol, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outCol, 'timing.json'), '{"ms":10.3,"run":"collide_fresh"}\r\n', 'utf8');
    fs.writeFileSync(path.join(outCol, 'shot.png'), 'FRESH_COLLIDE_SHOT_BYTES', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_b1_collide.bat'), '@echo off\r\n', 'ascii');

    const spCol = path.join(fx.dir, 'sp_b1_collide.json');
    fs.writeFileSync(spCol, JSON.stringify({
      id: 'w_b1_collide',
      label: 'WB1COL',
      state: 'queued',
      pin,
      queue: {
        bat_name: 'q_b1_collide.bat',
        job_dir: 'opus_b1_collide',
        queued_utc: '2026-12-09T00:00:00Z',
        need_files: ['timing.json', 'shot.png'],
      },
      relay: { enabled: true, tag: 'pc-out-b1-collide', mode: 'results', stage_dir: 'relay_stage_b1/run_{pin8}' },
    }), 'utf8');
    const addBatch18 = await fx.addSpecsBatch([spRetry, spCol]);
    assert.equal(addBatch18.status, 0, addBatch18.out);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);

    const byId18 = new Map(fx.readRegistry().waiters.map(x => [x.id, x]));
    const wRetry = byId18.get('w_b1_retry');
    assert.equal(wRetry.state, 'done', 'valid retry with all required files must succeed');
    assert.equal(wRetry.result.relay_sha, relaySha);
    const expectedRetryStage = path.join(stageRoot, `run_${pin8}_out_20261210_030500_3`);
    assert.equal(path.resolve(wRetry.result.stage_dir_resolved), path.resolve(expectedRetryStage), 'retry must stage into fresh attempt-specific folder');
    assert.equal(fs.readFileSync(path.join(expectedRetryStage, 'shot.png'), 'utf8'), 'FRESH_RETRY_SHOT_BYTES');
    assert.equal(fs.existsSync(path.join(expectedRetryStage, 'stale_only.png')), false, 'fresh stage must contain zero stale files from prior stage');
    assert.equal(fs.readFileSync(path.join(priorStage, 'shot.png'), 'utf8'), priorShot, 'prior stage folder must remain untouched after valid retry');

    const wCol = byId18.get('w_b1_collide');
    assert.equal(wCol.state, 'done', 'retry facing pre-existing attempt-stage path must allocate a fresh unused sibling');
    assert.notEqual(path.resolve(wCol.result.stage_dir_resolved), path.resolve(preExistingAttemptStage));
    assert.match(path.basename(wCol.result.stage_dir_resolved), new RegExp(`^run_${pin8}_out_20261210_031000_4_\\d{8}_\\d{6}_[0-9a-f]{8}$`));
    assert.equal(fs.readFileSync(path.join(wCol.result.stage_dir_resolved, 'shot.png'), 'utf8'), 'FRESH_COLLIDE_SHOT_BYTES');
    assert.equal(fs.existsSync(path.join(wCol.result.stage_dir_resolved, 'collision_stale.png')), false);
    assert.equal(fs.readFileSync(path.join(preExistingAttemptStage, 'collision_stale.png'), 'utf8'), 'COLLISION_STALE_BYTES', 'pre-existing stage folder must remain untouched');

    const calls = fx.readRelayCalls();
    assert.equal(calls.length, 2, 'only the two valid retries may call relay');
    assert.equal(path.resolve(calls[0].attempt), path.resolve(expectedRetryStage));
    assert.equal(path.resolve(calls[1].attempt), path.resolve(wCol.result.stage_dir_resolved));
  }, 4);

  // ------------------------------------------------------------------ 19. Codex Sol #1: OJ_DEFER_RELAY=1 defers job-tail relay_push.ps1 when waiter owns publishing
  check('Codex Sol #1: OJ_DEFER_RELAY=1 skips opus_job_head.bat tail relay_push.ps1 while normal jobs still call it', async () => {
    const headPath = path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat');
    const headSrc = fs.readFileSync(headPath, 'utf8');
    assert.match(headSrc, /if "%OJ_DEFER_RELAY%"=="1" goto oj_relay_deferred/, 'opus_job_head.bat must branch on OJ_DEFER_RELAY=1');
    assert.match(headSrc, /:oj_relay_deferred[\r\n]+>> "%OJ_ST%" echo \[%date% %time%\] relay deferred: waiter owns publishing \(OJ_DEFER_RELAY=1\)/, 'opus_job_head.bat must log deferral note to status.txt');
    assert.match(headSrc, /> "%OJ_RELAY_LOG%" echo \[%date% %time%\] relay deferred: waiter owns publishing \(OJ_DEFER_RELAY=1\)/, 'opus_job_head.bat must log deferral note to relay log');
    assert.ok(
      headSrc.indexOf('if "%OJ_DEFER_RELAY%"=="1" goto oj_relay_deferred') < headSrc.indexOf('relay_push.ps1" "%OJ_JOB%" "%OJ_OUT%" results'),
      'OJ_DEFER_RELAY=1 check must precede tail relay_push.ps1 call'
    );

    // Verify waiter_loop.ps1 sets OJ_DEFER_RELAY=1 ONLY when waiter relay is enabled.
    const fx = createFixture(tmpRoot, 'codex-sol-1-defer-wrapper');
    const pin = '1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a';
    const localBat = path.join(fx.vt, 'opus_sol1', 'worker.bat');
    fs.mkdirSync(path.dirname(localBat), { recursive: true });
    fs.writeFileSync(localBat, '@echo off\r\necho ok\r\nexit /b 0\r\n', 'ascii');

    const spWithRelay = path.join(fx.dir, 'sp_with_relay.json');
    fs.writeFileSync(spWithRelay, JSON.stringify({
      id: 'w_sol1_rel', label: 'WSOL1REL', skip_checks: true, pin,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_sol1_rel.bat', job_dir: 'opus_sol1', bat_source: 'direct', bat_local_path: 'opus_sol1/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-sol1', mode: 'results' },
    }), 'utf8');
    const spNoRelay = path.join(fx.dir, 'sp_no_relay.json');
    fs.writeFileSync(spNoRelay, JSON.stringify({
      id: 'w_sol1_norel', label: 'WSOL1NOREL', skip_checks: true, pin,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_sol1_norel.bat', job_dir: 'opus_sol1', bat_source: 'direct', bat_local_path: 'opus_sol1/worker.bat' },
    }), 'utf8');
    const addBatch19 = await fx.addSpecsBatch([spWithRelay, spNoRelay]);
    assert.equal(addBatch19.status, 0, addBatch19.out);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);

    const qRelTxt = fs.readFileSync(path.join(fx.queueDir, 'q_sol1_rel.bat'), 'utf8');
    const qNoRelTxt = fs.readFileSync(path.join(fx.queueDir, 'q_sol1_norel.bat'), 'utf8');
    assert.match(qRelTxt, /^set "OJ_DEFER_RELAY=1"\r?$/m, 'waiter with relay.enabled=true must set OJ_DEFER_RELAY=1');
    assert.doesNotMatch(qNoRelTxt, /OJ_DEFER_RELAY/, 'waiter without relay ownership must not set OJ_DEFER_RELAY=1');

    // On Windows, execute the REAL tools/pc/jobs/opus_job_head.bat tail inside an isolated TEMP fake USERPROFILE!
    if (IS_WIN) {
      const fakeProfile = path.join(tmpRoot, 'codex-sol-1-head-tail-win');
      const fakeVt = path.join(fakeProfile, 'Downloads', 'voidsworn_test');
      const tlRoot = path.join(fakeVt, 'tools_live');
      const pcDir = path.join(tlRoot, 'vtest', 'pc');
      const jobsDir = path.join(pcDir, 'jobs');
      fs.mkdirSync(jobsDir, { recursive: true });
      fs.writeFileSync(path.join(tlRoot, 'current.txt'), 'vtest\r\n', 'ascii');
      fs.copyFileSync(headPath, path.join(jobsDir, 'opus_job_head.bat'));

      const psLog = path.join(fakeProfile, 'ps_calls.log');
      const relayLog = path.join(fakeProfile, 'relay_calls.log');
      const jwLog = path.join(fakeProfile, 'jw_calls.log');

      // Isolated stub opus_job_head.ps1 inside TEMP: logs every call and writes deterministic hashes.
      fs.writeFileSync(path.join(jobsDir, 'opus_job_head.ps1'), [
        'param([string]$Action, [string]$A = "", [string]$B = "")',
        '[IO.File]::AppendAllText($env:TEST_PS_LOG, "$Action|$A|$B`r`n")',
        'if ($Action -eq "hashes") { [IO.File]::WriteAllText($A, "opts-ok`r`n") }',
        'exit 0',
      ].join('\r\n') + '\r\n', 'utf8');

      // Isolated stub relay_push.ps1 inside TEMP: logs every call (proving deferral skips it and normal jobs call it).
      fs.writeFileSync(path.join(pcDir, 'relay_push.ps1'), [
        'param([string]$Job, [string]$Attempt, [string]$Mode)',
        '[IO.File]::AppendAllText($env:TEST_RELAY_LOG, "$Job|$Attempt|$Mode`r`n")',
        'Write-Output "relayed: stub on pc-out-$Job at 1111111111111111111111111111111111111111"',
        'exit 0',
      ].join('\r\n') + '\r\n', 'utf8');

      // Isolated stub job_wrap.bat inside TEMP: writes done.txt, status.txt, and logs end/release-lease.
      fs.writeFileSync(path.join(pcDir, 'job_wrap.bat'), [
        '@echo off',
        '>> "%TEST_JW_LOG%" echo %~1',
        'if /i "%~1"=="end" (',
        '  >> "%OJ_ST%" echo done PASS',
        '  > "%OJ_OUT%\\done.txt" echo PASS',
        '  exit /b 0',
        ')',
        'if /i "%~1"=="release-lease" (',
        '  set "JW_ATTEMPT_LEASE_ACTIVE="',
        '  exit /b 0',
        ')',
        'exit /b 0',
      ].join('\r\n') + '\r\n', 'ascii');

      const runHeadTail = async (attemptLeaf, deferVal) => {
        const jobName = 'opus_sol1_tail';
        const attemptDir = path.join(fakeVt, jobName, attemptLeaf);
        fs.mkdirSync(attemptDir, { recursive: true });
        fs.writeFileSync(path.join(attemptDir, 'real_options_before.txt'), 'opts-ok\r\n', 'ascii');
        fs.writeFileSync(path.join(attemptDir, 'status.txt'), 'init ok\r\n', 'ascii');
        for (const lf of [psLog, relayLog, jwLog]) {
          if (fs.existsSync(lf)) fs.unlinkSync(lf);
        }
        const driverBat = path.join(fakeProfile, `driver_${attemptLeaf}.bat`);
        const lines = [
          '@echo off',
          'setlocal',
          `set "USERPROFILE=${fakeProfile}"`,
          'set "PC_PREPARED_TOOLS_VERSION=vtest"',
          'set "PC_TEST_HELPER="',
          'set "OJ_PRE=0"',
          'set "OJ_TLV=vtest"',
          'set "OJ_SLOTS=1"',
          'set "OJ_NO_DROPWAIT=1"',
          `set "OJ_VT=${fakeVt}"`,
          `set "OJ_JOB=${jobName}"`,
          `set "OJ_OUT=${attemptDir}"`,
          `set "OJ_LEAF=${attemptLeaf}"`,
          `set "OJ_ST=${path.join(attemptDir, 'status.txt')}"`,
          `set "OJ_HERE=${jobsDir}\\"`,
          `set "OJ_PS=${path.join(jobsDir, 'opus_job_head.ps1')}"`,
          `set "JW=${path.join(pcDir, 'job_wrap.bat')}"`,
          'set "JW_ATTEMPT_LEASE_ACTIVE=1"',
          `set "TEST_PS_LOG=${psLog}"`,
          `set "TEST_RELAY_LOG=${relayLog}"`,
          `set "TEST_JW_LOG=${jwLog}"`,
          deferVal ? `set "OJ_DEFER_RELAY=${deferVal}"` : 'set "OJ_DEFER_RELAY="',
          `call "${path.join(jobsDir, 'opus_job_head.bat')}" tail`,
          'exit /b %ERRORLEVEL%',
        ];
        fs.writeFileSync(driverBat, lines.join('\r\n') + '\r\n', 'ascii');
        const run = await runCmdAsync('cmd.exe', ['/d', '/c', driverBat], {
          encoding: 'utf8',
          windowsHide: true,
          timeout: 30000,
          env: {
            ...process.env,
            USERPROFILE: fakeProfile,
            PC_RUNNER_TEST: '1',
            PC_GPU_MODE: 'none',
          },
        });
        assert.ifError(run.error);
        assert.equal(run.status, 0, `opus_job_head.bat tail (${attemptLeaf}) failed: ${run.stdout}\n${run.stderr}`);
        return {
          attemptDir,
          statusText: fs.readFileSync(path.join(attemptDir, 'status.txt'), 'utf8'),
          doneText: fs.readFileSync(path.join(attemptDir, 'done.txt'), 'utf8'),
          relayLogText: fs.readFileSync(path.join(fakeVt, jobName, `relay_${attemptLeaf}.txt`), 'utf8'),
          psCalls: fs.existsSync(psLog) ? fs.readFileSync(psLog, 'utf8').trim().split(/\r?\n/).filter(Boolean) : [],
          relayCalls: fs.existsSync(relayLog) ? fs.readFileSync(relayLog, 'utf8').trim().split(/\r?\n/).filter(Boolean) : [],
          jwCalls: fs.existsSync(jwLog) ? fs.readFileSync(jwLog, 'utf8').trim().split(/\r?\n/).filter(Boolean) : [],
        };
      };

      // Case A: OJ_DEFER_RELAY=1 -> skips relay_push.ps1, still writes done.txt, runs slotrelease & release-lease, logs deferral note!
      const deferred = await runHeadTail('out_20261210_040000_1', '1');
      assert.equal(deferred.relayCalls.length, 0, 'OJ_DEFER_RELAY=1 must skip tail relay_push.ps1 call');
      assert.match(deferred.doneText, /\bPASS\b/, 'deferred tail must still write done.txt');
      assert.ok(deferred.psCalls.some(l => l.startsWith('slotrelease|')), 'deferred tail must still call slotrelease');
      assert.ok(deferred.jwCalls.includes('end') && deferred.jwCalls.includes('release-lease'), 'deferred tail must still run job_wrap end and release-lease');
      assert.match(deferred.statusText, /relay deferred: waiter owns publishing \(OJ_DEFER_RELAY=1\)/, 'status.txt must record deferral note');
      assert.match(deferred.relayLogText, /relay deferred: waiter owns publishing \(OJ_DEFER_RELAY=1\)/, 'relay log must record deferral note');

      // Case B: standard non-waiter job (OJ_DEFER_RELAY unset) -> still calls relay_push.ps1 for results!
      const normal = await runHeadTail('out_20261210_040100_2', '');
      assert.equal(normal.relayCalls.length, 1, 'normal non-waiter tail must still call relay_push.ps1 once');
      assert.equal(normal.relayCalls[0], `opus_sol1_tail|${normal.attemptDir}|results`, 'normal tail must pass <job> <attempt> results to relay_push.ps1');
      assert.ok(normal.psCalls.some(l => l.startsWith('slotrelease|')), 'normal tail must call slotrelease');
      assert.ok(normal.jwCalls.includes('end') && normal.jwCalls.includes('release-lease'), 'normal tail must run job_wrap end and release-lease');
    }
  });

  // ------------------------------------------------------------------ 20. Codex Sol #2: Spec starting directly in 'relaying' revalidates bound attempt and commit receipts
  check('Codex Sol #2: spec entering directly in relaying state revalidates bound attempt and commit receipts and fails closed on SHA-only receipt', async () => {
    const fx = createFixture(tmpRoot, 'codex-sol-2-relaying-reval');
    const pin = '2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b';
    const relaySha = '3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b3b';

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-s2-shaonly'] = relaySha;
      s.relayBranches['pc-out-s2-noq'] = relaySha;
      s.relayBranches['pc-out-s2-forged'] = relaySha;
      s.relayBranches['pc-out-s2-valid'] = relaySha;
      s.relayBranches['pc-out-s2-nodone'] = relaySha;
    });

    // Case A: Starts directly in relaying with queue + saved attempt_dir + SHA-only head receipt -> MUST fail closed without relay!
    const dirA = path.join(fx.vt, 'opus_s2_shaonly');
    const outA = path.join(dirA, 'out_20261210_041000_1');
    fs.mkdirSync(outA, { recursive: true });
    fs.writeFileSync(path.join(dirA, '.waiter_attempt_w_s2_shaonly.txt'), outA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirA, '.waiter_head_w_s2_shaonly.txt'), `${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s2_shaonly.bat'), '@echo off\r\n', 'ascii');

    // Case B: Starts directly in relaying with NO queue object + saved attempt_dir + SHA-only head receipt -> MUST fail closed without relay!
    const dirB = path.join(fx.vt, 'opus_s2_noq');
    const outB = path.join(dirB, 'out_20261210_041100_1');
    fs.mkdirSync(outB, { recursive: true });
    fs.writeFileSync(path.join(dirB, '.waiter_attempt_w_s2_noq.txt'), outB + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirB, '.waiter_head_w_s2_noq.txt'), `${pin}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outB, 'done.txt'), 'done PASS\r\n', 'utf8');

    // Case C: Starts directly in relaying with forged result.attempt_dir pointing to a DIFFERENT folder than bound receipt -> MUST fail closed without relay!
    const dirC = path.join(fx.vt, 'opus_s2_forged');
    const outCReal = path.join(dirC, 'out_20261210_041200_1');
    const outCForged = path.join(dirC, 'out_20261210_041200_9');
    fs.mkdirSync(outCReal, { recursive: true });
    fs.mkdirSync(outCForged, { recursive: true });
    fs.writeFileSync(path.join(dirC, '.waiter_attempt_w_s2_forged.txt'), outCReal + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirC, '.waiter_head_w_s2_forged.txt'), `${pin} ${outCReal}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outCReal, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outCForged, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s2_forged.bat'), '@echo off\r\n', 'ascii');

    // Case D: Starts directly in relaying with valid bound attempt receipt + valid bound head receipt + real done PASS -> MUST succeed!
    const dirD = path.join(fx.vt, 'opus_s2_valid');
    const outD = path.join(dirD, 'out_20261210_041300_1');
    fs.mkdirSync(outD, { recursive: true });
    fs.writeFileSync(path.join(dirD, '.waiter_attempt_w_s2_valid.txt'), outD + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirD, '.waiter_head_w_s2_valid.txt'), `${pin} ${outD}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outD, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s2_valid.bat'), '@echo off\r\n', 'ascii');

    // Case E: Starts directly in relaying with forged result.done_line='done PASS' in JSON while done.txt is missing on disk -> must re-read disk and FAIL!
    const dirE = path.join(fx.vt, 'opus_s2_nodone');
    const outE = path.join(dirE, 'out_20261210_041400_1');
    fs.mkdirSync(outE, { recursive: true });
    fs.writeFileSync(path.join(dirE, '.waiter_attempt_w_s2_nodone.txt'), outE + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirE, '.waiter_head_w_s2_nodone.txt'), `${pin} ${outE}\r\n`, 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s2_nodone.bat'), '@echo off\r\n', 'ascii');

    const specs = [
      {
        id: 'w_s2_shaonly', label: 'WS2SHAONLY', state: 'relaying', pin,
        queue: { bat_name: 'q_s2_shaonly.bat', job_dir: 'opus_s2_shaonly', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-s2-shaonly', mode: 'results', stage_dir: 'stage_s2_shaonly' },
        look: { enabled: true, branch: 'neon/s2-shaonly-look', brief: 'must NOT start' },
        result: { attempt_dir: outA, done_line: 'done PASS' },
      },
      {
        id: 'w_s2_noq', label: 'WS2NOQ', state: 'relaying', pin,
        relay: { enabled: true, tag: 'pc-out-s2-noq', mode: 'results', stage_dir: 'stage_s2_noq' },
        result: { attempt_dir: outB, done_line: 'done PASS' },
      },
      {
        id: 'w_s2_forged', label: 'WS2FORGED', state: 'relaying', pin,
        queue: { bat_name: 'q_s2_forged.bat', job_dir: 'opus_s2_forged', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-s2-forged', mode: 'results', stage_dir: 'stage_s2_forged' },
        result: { attempt_dir: outCForged, done_line: 'done PASS' },
      },
      {
        id: 'w_s2_valid', label: 'WS2VALID', state: 'relaying', pin,
        queue: { bat_name: 'q_s2_valid.bat', job_dir: 'opus_s2_valid', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: true, tag: 'pc-out-s2-valid', mode: 'results' },
        result: { attempt_dir: outD, done_line: 'done PASS' },
      },
      {
        id: 'w_s2_nodone', label: 'WS2NODONE', state: 'relaying', pin,
        queue: { bat_name: 'q_s2_nodone.bat', job_dir: 'opus_s2_nodone', queued_utc: '2026-12-09T00:00:00Z' },
        relay: { enabled: false },
        result: { attempt_dir: outE, done_line: 'done PASS' },
      },
    ];
    const specPaths20 = specs.map(sp => {
      const p = path.join(fx.dir, sp.id + '.json');
      fs.writeFileSync(p, JSON.stringify(sp), 'utf8');
      return p;
    });
    const addBatch20 = await fx.addSpecsBatch(specPaths20);
    assert.equal(addBatch20.status, 0, addBatch20.out);

    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    const wA = byId.get('w_s2_shaonly');
    assert.equal(wA.state, 'failed', 'spec entering relaying with SHA-only head receipt must fail closed');
    assert.equal(wA.result.attempt_dir, '');
    assert.equal(wA.result.relay_sha, '', 'must NOT relay on SHA-only receipt when starting in relaying');
    assert.match(wA.result.reason, /SHA-only receipt rejected/i);
    assert.match(wA.result.reason, /NOT relayed/);
    assert.equal(fs.readdirSync(fx.vt).some(n => n.startsWith('stage_s2_shaonly')), false, 'must NOT create stage_dir');

    const wB = byId.get('w_s2_noq');
    assert.equal(wB.state, 'failed', 'queue-less spec entering relaying with SHA-only receipt must fail closed');
    assert.equal(wB.result.relay_sha, '');
    assert.match(wB.result.reason, /SHA-only receipt rejected/i);
    assert.match(wB.result.reason, /NOT relayed/);

    const wC = byId.get('w_s2_forged');
    assert.equal(wC.state, 'failed', 'spec entering relaying with forged attempt_dir mismatch must fail closed');
    assert.equal(wC.result.relay_sha, '');
    assert.match(wC.result.reason, /does not match bound attempt/i);
    assert.match(wC.result.reason, /NOT relayed/);

    const wD = byId.get('w_s2_valid');
    assert.equal(wD.state, 'done', 'valid resuming relaying spec with bound attempt and head receipt must succeed');
    assert.equal(wD.result.relay_sha, relaySha);

    const wE = byId.get('w_s2_nodone');
    assert.equal(wE.state, 'failed', 'spec entering relaying with forged done_line when done.txt is absent must fail');
    assert.equal(wE.result.done_line, 'no done.txt');

    const relayJobs = fx.readRelayCalls().map(c => c.job || c.branch);
    assert.deepEqual(relayJobs, ['s2-valid'], 'only valid relaying spec may invoke fake relay');
    assert.equal(fx.readState().t3Calls.length, 0, 'failed relaying spec must never start Neon look');
  });

  // ------------------------------------------------------------------ 21. Codex Sol #3: Nested prior stage folder exclusion and outside-attempt stage enforcement
  check('Codex Sol #3: nested legacy stage folder inside attempt dir never leaks stale PNGs, and stage_dir nested inside attempt fails closed', async () => {
    const fx = createFixture(tmpRoot, 'codex-sol-3-nested-stage');
    const pin = '4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c4c';
    const pin8 = pin.slice(0, 8);
    const relaySha = '5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c';

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-s3-clean'] = relaySha;
      s.relayBranches['pc-out-s3-inside'] = relaySha;
    });

    // Sub-case A: Attempt folder contains nested legacy stage folders with stale PNGs -> MUST NOT be copied or relayed!
    const dirA = path.join(fx.vt, 'opus_s3_clean');
    const outA = path.join(dirA, 'out_20261210_042000_1');
    fs.mkdirSync(path.join(outA, 'shots'), { recursive: true });
    fs.mkdirSync(path.join(outA, 'relay_stage_old'), { recursive: true });
    fs.mkdirSync(path.join(outA, 'stage_prev'), { recursive: true });
    fs.mkdirSync(path.join(outA, 'sub', 'relay_stage'), { recursive: true });
    fs.mkdirSync(path.join(outA, `run_${pin8}`), { recursive: true });
    fs.writeFileSync(path.join(dirA, '.waiter_attempt_w_s3_clean.txt'), outA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirA, '.waiter_head_w_s3_clean.txt'), `${pin} ${outA}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'shot.png'), 'FRESH_TOP_PNG', 'utf8');
    fs.writeFileSync(path.join(outA, 'shots', 'stage_boss.png'), 'FRESH_LEGIT_FILENAME_PNG', 'utf8');
    fs.writeFileSync(path.join(outA, 'relay_stage_old', 'stale_leak.png'), 'STALE_LEAK_BYTES_1', 'utf8');
    fs.writeFileSync(path.join(outA, 'stage_prev', 'stale_stage.png'), 'STALE_LEAK_BYTES_2', 'utf8');
    fs.writeFileSync(path.join(outA, 'sub', 'relay_stage', 'deep_stale.png'), 'STALE_LEAK_BYTES_3', 'utf8');
    fs.writeFileSync(path.join(outA, `run_${pin8}`, 'prefix_stale.png'), 'STALE_LEAK_BYTES_4', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s3_clean.bat'), '@echo off\r\n', 'ascii');

    // Sub-case B: Spec configures relay.stage_dir resolving INSIDE $attemptDir -> MUST fail closed BEFORE creating directory or calling relay!
    const dirB = path.join(fx.vt, 'opus_s3_inside');
    const outB = path.join(dirB, 'out_20261210_042100_2');
    fs.mkdirSync(outB, { recursive: true });
    fs.writeFileSync(path.join(dirB, '.waiter_attempt_w_s3_inside.txt'), outB + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirB, '.waiter_head_w_s3_inside.txt'), `${pin} ${outB}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outB, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outB, 'shot.png'), 'FRESH_INSIDE_PNG', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_s3_inside.bat'), '@echo off\r\n', 'ascii');

    const spA = path.join(fx.dir, 'sp_s3_clean.json');
    fs.writeFileSync(spA, JSON.stringify({
      id: 'w_s3_clean', label: 'WS3CLEAN', state: 'queued', pin,
      queue: { bat_name: 'q_s3_clean.bat', job_dir: 'opus_s3_clean', queued_utc: '2026-12-09T00:00:00Z', need_files: ['shot.png'] },
      relay: { enabled: true, tag: 'pc-out-s3-clean', mode: 'results', stage_dir: 'relay_stage_s3/run_{pin8}' },
    }), 'utf8');
    const spB = path.join(fx.dir, 'sp_s3_inside.json');
    fs.writeFileSync(spB, JSON.stringify({
      id: 'w_s3_inside', label: 'WS3INSIDE', state: 'queued', pin,
      queue: { bat_name: 'q_s3_inside.bat', job_dir: 'opus_s3_inside', queued_utc: '2026-12-09T00:00:00Z', need_files: ['shot.png'] },
      relay: { enabled: true, tag: 'pc-out-s3-inside', mode: 'results', stage_dir: 'opus_s3_inside/{attempt}/nested_stage' },
    }), 'utf8');
    const addBatch21 = await fx.addSpecsBatch([spA, spB]);
    assert.equal(addBatch21.status, 0, addBatch21.out);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);

    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    const wA = byId.get('w_s3_clean');
    assert.equal(wA.state, 'done', 'attempt with nested legacy stage folders must still stage fresh files and succeed');
    assert.equal(wA.result.relay_sha, relaySha);
    const stagedA = wA.result.stage_dir_resolved;
    assert.equal(fs.readFileSync(path.join(stagedA, 'shot.png'), 'utf8'), 'FRESH_TOP_PNG');
    assert.equal(fs.readFileSync(path.join(stagedA, 'shots', 'stage_boss.png'), 'utf8'), 'FRESH_LEGIT_FILENAME_PNG', 'legitimate filename starting with stage_ must still be copied');
    assert.equal(fs.existsSync(path.join(stagedA, 'relay_stage_old', 'stale_leak.png')), false, 'relay_stage_old PNG must NEVER be copied');
    assert.equal(fs.existsSync(path.join(stagedA, 'stage_prev', 'stale_stage.png')), false, 'stage_prev PNG must NEVER be copied');
    assert.equal(fs.existsSync(path.join(stagedA, 'sub', 'relay_stage', 'deep_stale.png')), false, 'deep relay_stage PNG must NEVER be copied');
    assert.equal(fs.existsSync(path.join(stagedA, `run_${pin8}`, 'prefix_stale.png')), false, 'stage basename prefix folder PNG must NEVER be copied');

    const wB = byId.get('w_s3_inside');
    assert.equal(wB.state, 'failed', 'stage_dir resolving inside attempt dir must fail closed');
    assert.equal(wB.result.relay_sha, '');
    assert.equal(wB.result.stage_dir_resolved, '');
    assert.match(wB.result.reason, /must live outside attempt folder/i);
    assert.match(wB.result.reason, /NOT relayed/);
    assert.equal(fs.existsSync(path.join(outB, 'nested_stage')), false, 'must NOT create nested stage dir inside attempt folder');

    const calls = fx.readRelayCalls();
    assert.equal(calls.length, 1, 'only clean outside-staged attempt may call fake relay');
    assert.equal(path.resolve(calls[0].attempt), path.resolve(stagedA));
  });

  // ------------------------------------------------------------------ 22. Codex Sol #4: Anchored checkout log matcher rejects FAILED: prefix and 41+ hex prefixes
  check('Codex Sol #4: anchored checkout matcher rejects FAILED: checkout head <pin> and 41-hex tokens while accepting real opus_job_head.ps1 success lines', async () => {
    const fx = createFixture(tmpRoot, 'codex-sol-4-anchored-checkout');
    const pin = '6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d';
    const relaySha = '7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d7d';

    fx.updateState(s => {
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-s4-fail1'] = relaySha;
      s.relayBranches['pc-out-s4-fail2'] = relaySha;
      s.relayBranches['pc-out-s4-hex41'] = relaySha;
      s.relayBranches['pc-out-s4-vhr'] = relaySha;
      s.relayBranches['pc-out-s4-vhr-rec'] = relaySha;
      s.relayBranches['pc-out-s4-ok1'] = relaySha;
      s.relayBranches['pc-out-s4-ok2'] = relaySha;
    });

    const caseSpecs22 = [];
    const mkCase = (id, jobName, batName, statusContent, verifyHeadReceipts = false, withHeadReceipt = false) => {
      const dir = path.join(fx.vt, jobName);
      const out = path.join(dir, 'out_20261210_043000_1');
      fs.mkdirSync(out, { recursive: true });
      fs.writeFileSync(path.join(dir, `.waiter_attempt_${id}.txt`), out + '\r\n', 'utf8');
      if (withHeadReceipt) {
        fs.writeFileSync(path.join(dir, `.waiter_head_${id}.txt`), `${pin} ${out}\r\n`, 'utf8');
      }
      fs.writeFileSync(path.join(out, 'status.txt'), statusContent, 'utf8');
      fs.writeFileSync(path.join(out, 'done.txt'), 'done PASS\r\n', 'utf8');
      fs.writeFileSync(path.join(fx.queueDir, 'done', batName), '@echo off\r\n', 'ascii');
      const sp = path.join(fx.dir, `${id}.json`);
      fs.writeFileSync(sp, JSON.stringify({
        id, label: id.toUpperCase(), state: 'queued', pin,
        queue: { bat_name: batName, job_dir: jobName, queued_utc: '2026-12-09T00:00:00Z', verify_head_receipts: verifyHeadReceipts },
        relay: { enabled: true, tag: `pc-out-${id.replace(/^w_/, '').replace(/_/g, '-')}`, mode: 'results' },
      }), 'utf8');
      caseSpecs22.push(sp);
    };

    // Negative cases: MUST ALL fail closed and NEVER reach relay!
    mkCase('w_s4_fail1', 'opus_s4_fail1', 'q_s4_fail1.bat', `init ok\r\nFAILED: checkout head ${pin}\r\n`);
    mkCase('w_s4_fail2', 'opus_s4_fail2', 'q_s4_fail2.bat', `init ok\r\nFAILED: slot checkout head ${pin}\r\n`);
    mkCase('w_s4_hex41', 'opus_s4_hex41', 'q_s4_hex41.bat', `checkout head ${pin}a C:\\repo\\head\r\n`);
    mkCase('w_s4_vhr', 'opus_s4_vhr', 'q_s4_vhr.bat', `FAILED: checkout head ${pin}\r\n`, true);
    mkCase('w_s4_vhr_rec', 'opus_s4_vhr_rec', 'q_s4_vhr_rec.bat', `FAILED: checkout head ${pin}\r\n`, true, true);

    // Positive cases matching real opus_job_head.ps1 output (lines 3489 & 3525): MUST pass & relay!
    mkCase('w_s4_ok1', 'opus_s4_ok1', 'q_s4_ok1.bat', `init ok\r\ncheckout head ${pin} C:\\vt\\opus_s4_ok1\\out_1\\head\r\n`, true);
    mkCase('w_s4_ok2', 'opus_s4_ok2', 'q_s4_ok2.bat', `init ok\r\nslot checkout head ${pin} C:\\vt\\slots\\slot_gpu_1\\repo\r\n`, true);

    const addBatch22 = await fx.addSpecsBatch(caseSpecs22);
    assert.equal(addBatch22.status, 0, addBatch22.out);
    assert.equal((await fx.runWaiter(['-Once'])).status, 0);
    const byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    for (const negId of ['w_s4_fail1', 'w_s4_fail2', 'w_s4_hex41', 'w_s4_vhr']) {
      const w = byId.get(negId);
      assert.equal(w.state, 'failed', `${negId} must be rejected by anchored checkout matcher`);
      assert.equal(w.result.relay_sha, '', `${negId} must NOT reach relay`);
      assert.match(w.result.reason, /no positive candidate checkout proof/i, `${negId} reason: ${w.result.reason}`);
      assert.match(w.result.reason, /NOT relayed/);
    }
    const wVhrRec = byId.get('w_s4_vhr_rec');
    assert.equal(wVhrRec.state, 'failed', 'verify_head_receipts must reject FAILED: checkout head line even when head receipt exists');
    assert.equal(wVhrRec.result.relay_sha, '');
    assert.match(wVhrRec.result.reason, /head receipts mismatch/i);
    assert.match(wVhrRec.result.reason, /NOT relayed/);
    for (const posId of ['w_s4_ok1', 'w_s4_ok2']) {
      const w = byId.get(posId);
      assert.equal(w.state, 'done', `${posId} must pass on real opus_job_head.ps1 checkout success line`);
      assert.equal(w.result.relay_sha, relaySha);
    }

    const relayJobs = fx.readRelayCalls().map(c => c.job || c.branch).sort();
    assert.deepEqual(relayJobs, ['s4-ok1', 's4-ok2'], 'only real anchored checkout success lines may invoke relay');
  });

  // ------------------------------------------------------------------ 23. Artoo PR #3547: Stale dispatched jobs stay in result-collection, relay exact-pin results, and skip optional look
  check('Artoo PR #3547: mid-bake PR merge/TTL keeps deferred-relay jobs collecting, preserves exact-pin relay, skips optional look, and retires pre-dispatch stale work', async () => {
    const fx = createFixture(tmpRoot, 'artoo-3547-stale-collect');
    const pinA = 'a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0a0';
    const pinB = 'b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0';
    const pinC = 'c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0c0';
    const pinD = 'd0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0d0';
    const pinE = 'e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0';
    const relaySha = 'f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9';

    const localBat = path.join(fx.vt, 'opus_stale_jobs', 'worker.bat');
    fs.mkdirSync(path.dirname(localBat), { recursive: true });
    fs.writeFileSync(localBat, '@echo off\r\necho bake\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/stale-a'] = pinA;
      s.branches['neon/stale-b'] = pinB;
      s.branches['neon/stale-c'] = pinC;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pinB] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pinC] = [{ name: 'All checks', status: 'in_progress', conclusion: null }];
      s.pulls['9101'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9102'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9103'] = { state: 'closed', merged: false, merged_at: null };
      s.pulls['9104'] = { state: 'closed', merged: false, merged_at: null };
      s.pulls['9105'] = { state: 'closed', merged: true, merged_at: '2026-12-09T12:00:00Z' };
      s.pulls['9106'] = { _error: 'simulated transient 502 from GitHub API' };
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-stale-a'] = relaySha;
      s.relayBranches['pc-out-stale-b'] = relaySha;
      s.relayBranches['pc-out-stale-d'] = relaySha;
      s.relayBranches['pc-out-stale-e2'] = relaySha;
      s.relayBranches['pc-out-stale-e3'] = relaySha;
    });

    const t0Iso = '2026-12-09T00:00:00Z';

    // Test A (PR merged mid-bake): dispatch with OJ_DEFER_RELAY=1, claim into queue/running/, merge PR, then finish PASS.
    const spA = path.join(fx.dir, 'sp_stale_a.json');
    fs.writeFileSync(spA, JSON.stringify({
      id: 'w_stale_a',
      label: 'WSTALEA',
      branch: 'neon/stale-a',
      pin: pinA,
      pr_number: 9101,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_stale_a.bat',
        job_dir: 'opus_stale_a',
        bat_source: 'direct',
        bat_local_path: 'opus_stale_jobs/worker.bat',
        need_files: ['timing.json', 'shot.png'],
      },
      relay: { enabled: true, tag: 'pc-out-stale-a', mode: 'results', stage_dir: 'relay_stage_stale/a_{pin8}' },
      look: { enabled: true, branch: 'neon/stale-a-look', brief: 'must skip when PR merged mid-bake' },
    }), 'utf8');

    // Test B (TTL expired mid-bake): dispatch with OJ_DEFER_RELAY=1, claim into queue/running/, pass 24h TTL, then finish PASS.
    const spB = path.join(fx.dir, 'sp_stale_b.json');
    fs.writeFileSync(spB, JSON.stringify({
      id: 'w_stale_b',
      label: 'WSTALEB',
      branch: 'neon/stale-b',
      pin: pinB,
      pr_number: 9102,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_stale_b.bat',
        job_dir: 'opus_stale_b',
        bat_source: 'direct',
        bat_local_path: 'opus_stale_jobs/worker.bat',
        need_files: ['timing.json'],
      },
      relay: { enabled: true, tag: 'pc-out-stale-b', mode: 'results' },
      look: { enabled: true, branch: 'neon/stale-b-look', brief: 'must skip when TTL expired mid-bake' },
    }), 'utf8');

    const addBatch23a = await fx.addSpecsBatch([spA, spB], t0Iso);
    assert.equal(addBatch23a.status, 0, addBatch23a.out);
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:05:00Z'])).status, 0);

    // Both A and B must be dispatched into queue/ with OJ_DEFER_RELAY=1 set in their wrappers!
    const qBatA = path.join(fx.queueDir, 'q_stale_a.bat');
    const qBatB = path.join(fx.queueDir, 'q_stale_b.bat');
    assert.equal(fs.existsSync(qBatA), true, 'Test A bat must be queued');
    assert.equal(fs.existsSync(qBatB), true, 'Test B bat must be queued');
    const qBatAText = fs.readFileSync(qBatA, 'utf8');
    const qBatBText = fs.readFileSync(qBatB, 'utf8');
    assert.match(qBatAText, /^set "OJ_DEFER_RELAY=1"\r?$/m, 'Test A wrapper must set OJ_DEFER_RELAY=1');
    assert.match(qBatBText, /^set "OJ_DEFER_RELAY=1"\r?$/m, 'Test B wrapper must set OJ_DEFER_RELAY=1');

    // Simulate queue watcher claiming both bats into queue/running/!
    const runBatA = path.join(fx.queueDir, 'running', 'q_stale_a.bat');
    const runBatB = path.join(fx.queueDir, 'running', 'q_stale_b.bat');
    fs.renameSync(qBatA, runBatA);
    fs.renameSync(qBatB, runBatB);

    // Mid-bake event 1: PR #9101 merges while q_stale_a.bat is in queue/running/!
    fx.updateState(s => {
      s.pulls['9101'] = { state: 'closed', merged: true, merged_at: '2026-12-09T01:00:00Z' };
    });

    // Tick at T0 + 2h: Test A becomes stale (pr_merged) while running; Test B is still fresh & running.
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T02:00:00Z'])).status, 0);
    let byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_stale_a').state, 'collecting', 'Test A must enter collecting (NOT expired) when PR merges mid-bake');
    assert.equal(byId.get('w_stale_a').stale_reason, 'pr_merged');
    assert.equal(byId.get('w_stale_a').result_collect_only, true);
    assert.equal(byId.get('w_stale_a').skip_look, true);
    assert.equal(byId.get('w_stale_a').queue.deferred_tail_relay, true);
    assert.equal(fs.readFileSync(runBatA, 'utf8'), qBatAText, 'running bat A must stay untouched');
    assert.equal(byId.get('w_stale_b').state, 'queued', 'Test B must stay queued before TTL');

    // Mid-bake event 2: Clock advances to T0 + 25h (past 24h TTL!) while both A (collecting) and B (queued) are still running ->
    // A stays collecting without spamming a second COLLECTING event, and B enters collecting (ttl_expired)!
    const evCountBeforeRepeat = fx.readEvents().filter(l => l.includes('WSTALEA COLLECTING')).length;
    assert.equal(evCountBeforeRepeat, 1, 'Test A must emit exactly one COLLECTING event on transition');
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:00:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_stale_a').state, 'collecting');
    assert.equal(fx.readEvents().filter(l => l.includes('WSTALEA COLLECTING')).length, 1, 'repeat tick must not spam COLLECTING events');
    assert.equal(byId.get('w_stale_b').state, 'collecting', 'Test B must enter collecting (NOT expired) when TTL expires mid-bake');
    assert.equal(byId.get('w_stale_b').stale_reason, 'ttl_expired');
    assert.equal(byId.get('w_stale_b').result_collect_only, true);
    assert.equal(byId.get('w_stale_b').skip_look, true);
    assert.equal(fs.readFileSync(runBatB, 'utf8'), qBatBText, 'running bat B must stay untouched');

    // Check -List shows collecting + stale reason clearly
    const listOut = await fx.runWaiter(['-List']);
    assert.equal(listOut.status, 0, listOut.out);
    assert.match(listOut.stdout, /w_stale_a\tcollecting\t.*stale=pr_merged/);
    assert.match(listOut.stdout, /w_stale_b\tcollecting\t.*stale=ttl_expired/);

    // Now both A and B finish PASS with valid exact-pin receipts + need_files and move to queue/done/!
    const dirA = path.join(fx.vt, 'opus_stale_a');
    const outA = path.join(dirA, 'out_20261210_011500_1');
    fs.mkdirSync(outA, { recursive: true });
    fs.writeFileSync(path.join(dirA, '.waiter_attempt_w_stale_a.txt'), outA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirA, '.waiter_head_w_stale_a.txt'), `${pinA} ${outA}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outA, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'timing.json'), '{"ms":8.4}\r\n', 'utf8');
    fs.writeFileSync(path.join(outA, 'shot.png'), 'EXACT_PIN_A_PNG', 'utf8');
    fs.renameSync(runBatA, path.join(fx.queueDir, 'done', 'q_stale_a.bat'));

    const dirB = path.join(fx.vt, 'opus_stale_b');
    const outB = path.join(dirB, 'out_20261210_012000_2');
    fs.mkdirSync(outB, { recursive: true });
    fs.writeFileSync(path.join(dirB, '.waiter_attempt_w_stale_b.txt'), outB + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirB, '.waiter_head_w_stale_b.txt'), `${pinB} ${outB}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outB, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outB, 'timing.json'), '{"ms":9.1}\r\n', 'utf8');
    fs.renameSync(runBatB, path.join(fx.queueDir, 'done', 'q_stale_b.bat'));

    // Also add Test C (PR closed BEFORE dispatch) and Test D (finished queue/done receipt already on disk at same tick PR closes)!
    const spC = path.join(fx.dir, 'sp_stale_c.json');
    fs.writeFileSync(spC, JSON.stringify({
      id: 'w_stale_c',
      label: 'WSTALEC',
      branch: 'neon/stale-c',
      pin: pinC,
      pr_number: 9103,
      created_utc: '2026-12-10T01:00:00Z',
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_stale_c.bat', job_dir: 'opus_stale_c', bat_source: 'direct', bat_local_path: 'opus_stale_jobs/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-stale-c', mode: 'results' },
      look: { enabled: true, branch: 'neon/stale-c-look', brief: 'must never run' },
    }), 'utf8');

    const dirD = path.join(fx.vt, 'opus_stale_d');
    const outD = path.join(dirD, 'out_20261210_012500_3');
    fs.mkdirSync(outD, { recursive: true });
    fs.writeFileSync(path.join(dirD, '.waiter_attempt_w_stale_d.txt'), outD + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirD, '.waiter_head_w_stale_d.txt'), `${pinD} ${outD}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outD, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(outD, 'timing.json'), '{"ms":7.9}\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_stale_d.bat'), '@echo off\r\nset "OJ_DEFER_RELAY=1"\r\n', 'ascii');
    const spD = path.join(fx.dir, 'sp_stale_d.json');
    fs.writeFileSync(spD, JSON.stringify({
      id: 'w_stale_d',
      label: 'WSTALED',
      state: 'queued',
      pin: pinD,
      pr_number: 9104,
      created_utc: '2026-12-10T01:00:00Z',
      ttl_hours: 24,
      queue: { bat_name: 'q_stale_d.bat', job_dir: 'opus_stale_d', queued_utc: '2026-12-10T01:05:00Z', need_files: ['timing.json'] },
      relay: { enabled: true, tag: 'pc-out-stale-d', mode: 'results' },
      look: { enabled: true, branch: 'neon/stale-d-look', brief: 'must skip when PR closed at same tick receipt appeared' },
    }), 'utf8');

    // Bonus Test E1 (truly vanished bat with closed PR -> waits missing-bat grace then expires cleanly)
    const spE1 = path.join(fx.dir, 'sp_stale_e1.json');
    fs.writeFileSync(spE1, JSON.stringify({
      id: 'w_stale_e1',
      label: 'WSTALEE1',
      state: 'queued',
      pin: pinE,
      pr_number: 9105,
      created_utc: '2026-12-10T01:00:00Z',
      ttl_hours: 24,
      collect_missing_grace_minutes: 15,
      queue: { bat_name: 'q_vanished_e1.bat', job_dir: 'opus_stale_e1', queued_utc: '2026-12-10T01:05:00Z' },
      relay: { enabled: true, tag: 'pc-out-stale-e1', mode: 'results' },
    }), 'utf8');

    // Bonus Test E2 (already in relaying when PR merged -> still relays exact-pin results and skips optional look)
    const dirE2 = path.join(fx.vt, 'opus_stale_e2');
    const outE2 = path.join(dirE2, 'out_20261210_013000_4');
    fs.mkdirSync(outE2, { recursive: true });
    fs.writeFileSync(path.join(dirE2, '.waiter_attempt_w_stale_e2.txt'), outE2 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirE2, '.waiter_head_w_stale_e2.txt'), `${pinE} ${outE2}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outE2, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_stale_e2.bat'), '@echo off\r\nset "OJ_DEFER_RELAY=1"\r\n', 'ascii');
    const spE2 = path.join(fx.dir, 'sp_stale_e2.json');
    fs.writeFileSync(spE2, JSON.stringify({
      id: 'w_stale_e2',
      label: 'WSTALEE2',
      state: 'relaying',
      pin: pinE,
      pr_number: 9105,
      created_utc: '2026-12-09T00:00:00Z',
      ttl_hours: 24,
      queue: { bat_name: 'q_stale_e2.bat', job_dir: 'opus_stale_e2', queued_utc: '2026-12-09T00:05:00Z' },
      relay: { enabled: true, tag: 'pc-out-stale-e2', mode: 'results' },
      look: { enabled: true, branch: 'neon/stale-e2-look', brief: 'must skip when relaying after PR merge/TTL' },
      result: { attempt_dir: outE2, done_line: 'done PASS' },
    }), 'utf8');

    // Bonus Test E3 (transient GitHub PR API error when job finishes -> STILL relays immediately, holds look until PR API recovers, never double-relays)
    const dirE3 = path.join(fx.vt, 'opus_stale_e3');
    const outE3 = path.join(dirE3, 'out_20261210_013500_5');
    fs.mkdirSync(outE3, { recursive: true });
    fs.writeFileSync(path.join(dirE3, '.waiter_attempt_w_stale_e3.txt'), outE3 + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirE3, '.waiter_head_w_stale_e3.txt'), `${pinE} ${outE3}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outE3, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_stale_e3.bat'), '@echo off\r\nset "OJ_DEFER_RELAY=1"\r\n', 'ascii');
    const spE3 = path.join(fx.dir, 'sp_stale_e3.json');
    fs.writeFileSync(spE3, JSON.stringify({
      id: 'w_stale_e3',
      label: 'WSTALEE3',
      state: 'queued',
      pin: pinE,
      pr_number: 9106,
      created_utc: '2026-12-10T01:00:00Z',
      ttl_hours: 24,
      queue: { bat_name: 'q_stale_e3.bat', job_dir: 'opus_stale_e3', queued_utc: '2026-12-10T01:05:00Z' },
      relay: { enabled: true, tag: 'pc-out-stale-e3', mode: 'results' },
      look: { enabled: true, branch: 'neon/stale-e3-look', brief: 'hold look until PR status known, then skip when closed' },
    }), 'utf8');

    const addBatch23b = await fx.addSpecsBatch([spC, spD, spE1, spE2, spE3], '2026-12-10T01:40:00Z');
    assert.equal(addBatch23b.status, 0, addBatch23b.out);

    // Tick at T0 + 26h (2026-12-10T02:00:00Z):
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T02:00:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    // Verify Test A (PR merged mid-bake -> relayed, look skipped, done!)
    const wA = byId.get('w_stale_a');
    assert.equal(wA.state, 'done', 'Test A must finish done with exact-pin relay after PR merged mid-bake');
    assert.equal(wA.stale_reason, 'pr_merged');
    assert.equal(wA.result.relay_sha, relaySha, 'Test A must preserve verified relay_sha');
    assert.equal(wA.relay.verified_sha, relaySha);
    assert.equal(wA.result.look_skipped, true, 'Test A must record look_skipped=true');
    assert.match(wA.result.look_skip_reason, /PR #9101 merged/);
    assert.equal(fs.readFileSync(path.join(wA.result.stage_dir_resolved, 'shot.png'), 'utf8'), 'EXACT_PIN_A_PNG');

    // Verify Test B (TTL expired mid-bake -> relayed at +26h, look skipped, done!)
    const wB = byId.get('w_stale_b');
    assert.equal(wB.state, 'done', 'Test B must finish done with exact-pin relay after TTL expired mid-bake');
    assert.equal(wB.stale_reason, 'ttl_expired');
    assert.equal(wB.result.relay_sha, relaySha, 'Test B must preserve verified relay_sha');
    assert.equal(wB.relay.verified_sha, relaySha);
    assert.equal(wB.result.look_skipped, true, 'Test B must record look_skipped=true');
    assert.match(wB.result.look_skip_reason, /TTL expired/);

    // Verify Test C (PR closed BEFORE dispatch -> retired immediately with ZERO queue bats!)
    const wC = byId.get('w_stale_c');
    assert.equal(wC.state, 'expired', 'Test C must retire immediately when PR closed before dispatch');
    assert.match(wC.result.reason, /PR #9103 closed/);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_stale_c.bat')), false, 'Test C must NEVER drop any bat into queue/');

    // Verify Test D (Finished receipt already present on same tick PR closes -> checked first, relayed, look skipped, done!)
    const wD = byId.get('w_stale_d');
    assert.equal(wD.state, 'done', 'Test D must check finished receipt before stale handling, relay, and finish done');
    assert.equal(wD.stale_reason, 'pr_closed');
    assert.equal(wD.result.relay_sha, relaySha, 'Test D must preserve verified relay_sha');
    assert.equal(wD.result.look_skipped, true, 'Test D must skip optional look');
    assert.match(wD.result.look_skip_reason, /PR #9104 closed/);

    // Verify Test E2 (already in relaying when PR merged / TTL expired -> relayed, look skipped, done!)
    const wE2 = byId.get('w_stale_e2');
    assert.equal(wE2.state, 'done', 'Test E2 must finish relaying exact-pin results even if PR merged / TTL expired');
    assert.equal(wE2.result.relay_sha, relaySha);
    assert.equal(wE2.result.look_skipped, true);

    // Verify Test E1 (vanished bat starts missing-bat grace window instead of instant expiry)
    assert.equal(byId.get('w_stale_e1').state, 'collecting', 'Test E1 vanished bat must enter collecting for grace window first');
    assert.equal(byId.get('w_stale_e1').missing_bat_since_utc, '2026-12-10T02:00:00Z');

    // Verify Test E3 (transient PR API failure still relayed immediately, held look in relaying)
    const wE3Tick1 = byId.get('w_stale_e3');
    assert.equal(wE3Tick1.state, 'relaying', 'Test E3 must hold optional look in relaying while PR status is unknown');
    assert.equal(wE3Tick1.result.relay_sha, relaySha, 'Test E3 must still relay exact-pin results during PR API outage');
    assert.equal(wE3Tick1.relay.verified_sha, relaySha);

    // Tick at +5 min (still within 15m missing-bat grace): E1 still collecting; PR #9106 recovers as closed -> E3 skips look WITHOUT double-relay!
    fx.updateState(s => {
      s.pulls['9106'] = { state: 'closed', merged: false, merged_at: null };
    });
    const relayCallsBeforeE3Recover = fx.readRelayCalls().length;
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T02:05:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_stale_e1').state, 'collecting', 'Test E1 must stay collecting before 15m missing-bat grace elapses');
    assert.equal(byId.get('w_stale_e3').state, 'done', 'Test E3 must finish done once PR status recovers as closed');
    assert.equal(byId.get('w_stale_e3').result.relay_sha, relaySha);
    assert.equal(byId.get('w_stale_e3').result.look_skipped, true);
    assert.equal(fx.readRelayCalls().length, relayCallsBeforeE3Recover, 'Test E3 must NOT invoke relay a second time on PR recovery');

    // Tick at +16 min (past 15m missing-bat grace): E1 expires cleanly!
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T02:16:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_stale_e1').state, 'expired', 'Test E1 must expire cleanly after missing-bat grace elapses');
    assert.match(byId.get('w_stale_e1').result.reason, /absent from queue for 15m grace window/);

    // Final invariant assertions across ALL cases in Group 23:
    assert.equal(fx.readState().t3Calls.length, 0, 'ZERO Neon looks may start for any stale/closed/merged/TTL-expired waiter');
    const relayJobs23 = fx.readRelayCalls().map(c => c.job || c.branch).sort();
    assert.deepEqual(relayJobs23, ['stale-a', 'stale-b', 'stale-d', 'stale-e2', 'stale-e3'], 'each finished dispatched job must relay exactly once');
    for (const evLine of fx.readEvents()) {
      assert.match(evLine, ISO_UTC_LINE_RE, 'every event line must carry ISO UTC timestamp: ' + evLine);
    }
  }, 10);

  // ------------------------------------------------------------------ 24. Codex Sol R2 (#1-#4): durable dispatch intent, strict OJ_DEFER_RELAY & cancel collection, finished queue receipt in relaying, unknown ls-remote hold
  check('Codex Sol R2 #1-#4: durable dispatch-intent recovery, strict OJ_DEFER_RELAY gating and deferred cancel, finished queue receipt in relaying, and unknown ls-remote hold', async () => {
    const fx = createFixture(tmpRoot, 'codex-sol-r2-all-four');
    const pin1 = '1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e1e';
    const pin2 = '2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e2e';
    const pin3 = '3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e3e';
    const pin4 = '4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e4e';
    const movedPin = '9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e9e';
    const relaySha = '5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e';
    const t0Iso = '2026-12-09T00:00:00Z';

    const localBat = path.join(fx.vt, 'opus_r2_jobs', 'worker.bat');
    fs.mkdirSync(path.dirname(localBat), { recursive: true });
    fs.writeFileSync(localBat, '@echo off\r\necho r2\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/r2-crash-live'] = pin1;
      s.branches['neon/r2-crash-done'] = pin1;
      s.branches['neon/r2-cancel-def'] = pin2;
      s.branches['neon/r2-cancel-pre'] = pin2;
      s.branches['neon/r2-cancel-nodef'] = pin2;
      s.checkRuns[pin1] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pin2] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9401'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9402'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9403'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9409'] = { state: 'open', merged: false, merged_at: null };
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-r2-crash-live'] = relaySha;
      s.relayBranches['pc-out-r2-crash-done'] = relaySha;
      s.relayBranches['pc-out-r2-cancel-def'] = relaySha;
      s.relayBranches['pc-out-r2-premature'] = relaySha;
      s.relayBranches['pc-out-r2-no-receipt'] = relaySha;
      s.relayBranches['pc-out-r2-forged-ok'] = relaySha;
      s.relayBranches['pc-out-r2-relayonly'] = relaySha;
      s.relayBranches['pc-out-r2-hold'] = 'FATAL';
      s.t3StartThreadId = 'thr_r2_recovered_remote';
    });

    // -------- Finding 1: Durable dispatch intent + crash recovery before stale retirement --------
    const spCrashLive = path.join(fx.dir, 'sp_crash_live.json');
    fs.writeFileSync(spCrashLive, JSON.stringify({
      id: 'w_r2_crash_live',
      label: 'WR2CRASHLIVE',
      branch: 'neon/r2-crash-live',
      pin: pin1,
      pr_number: 9401,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_r2_crash_live.bat', job_dir: 'opus_r2_crash_live', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-r2-crash-live', mode: 'results' },
      look: { enabled: true, branch: 'neon/r2-crash-live-look', brief: 'skip when stale after crash recovery' },
    }), 'utf8');

    const spCrashDone = path.join(fx.dir, 'sp_crash_done.json');
    fs.writeFileSync(spCrashDone, JSON.stringify({
      id: 'w_r2_crash_done',
      label: 'WR2CRASHDONE',
      branch: 'neon/r2-crash-done',
      pin: pin1,
      pr_number: 9402,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_r2_crash_done.bat', job_dir: 'opus_r2_crash_done', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-r2-crash-done', mode: 'results' },
      look: { enabled: true, branch: 'neon/r2-crash-done-look', brief: 'skip when PR closed before restart' },
    }), 'utf8');

    // 1a: Live crash between Move-Item and queued save while bat moves to queue/running/ + PR merges + branch moves + TTL expires
    assert.equal((await fx.addSpecsBatch([spCrashLive], t0Iso)).status, 0);
    let r = await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:05:00Z'], { PC_WAITER_TEST_CRASH_AFTER_QUEUE_MOVE: 'w_r2_crash_live' });
    assert.equal(r.status, 0, r.out);
    const crashedLive = fx.readRegistry().waiters.find(w => w.id === 'w_r2_crash_live');
    assert.equal(crashedLive.state, 'waiting_deps', 'crash before queued save leaves waiter in waiting_deps');
    assert.equal(crashedLive.queue.dispatch_intended, true, 'dispatch_intended must be persisted atomically BEFORE Move-Item');
    assert.equal(crashedLive.queue.dispatch_bat, 'q_r2_crash_live.bat');
    assert.equal(crashedLive.queue.dispatch_intended_utc, '2026-12-09T00:05:00Z');
    assert.equal(crashedLive.queue.deferred_tail_relay, true);
    const qCrashLivePath = path.join(fx.queueDir, 'q_r2_crash_live.bat');
    assert.equal(fs.existsSync(qCrashLivePath), true, 'exposed bat must exist on disk after simulated crash');
    assert.match(fs.readFileSync(qCrashLivePath, 'utf8'), /^set "OJ_DEFER_RELAY=1"\r?$/m);

    const runCrashLivePath = path.join(fx.queueDir, 'running', 'q_r2_crash_live.bat');
    fs.renameSync(qCrashLivePath, runCrashLivePath);
    fx.updateState(s => {
      s.branches['neon/r2-crash-live'] = movedPin;
      s.pulls['9401'] = { state: 'closed', merged: true, merged_at: '2026-12-09T01:00:00Z' };
    });

    // Restart tick at T0 + 25h (past 24h TTL + PR merged + branch moved): must recover into collecting, NEVER expire!
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:00:00Z'])).status, 0);
    let byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    const recLive = byId.get('w_r2_crash_live');
    assert.equal(recLive.state, 'collecting', 'crashed live bat must recover into collecting (NEVER expired)');
    assert.equal(recLive.queue.dispatch_intended, false);
    assert.equal(recLive.result_collect_only, true);
    assert.equal(recLive.skip_look, true);
    assert.equal(fs.existsSync(qCrashLivePath), false, 'recovery must NOT duplicate bat in queue/');
    assert.equal(fs.existsSync(runCrashLivePath), true, 'running bat must remain untouched');
    assert.ok(fx.readEvents().some(l => l.includes('WR2CRASHLIVE RECOVERED (w_r2_crash_live)')), fx.readEvents().join('\n'));

    // 1b: Live crash between Move-Item and queued save where bat ALREADY finishes into queue/done/ BEFORE restart + PR closes!
    // 1c: Plus an unexposed dispatch_intended entry (crashed BEFORE Move-Item -> no bat on disk) with closed PR -> expires cleanly!
    // (w_r2_crash_live stays in collecting while running, then finishes together with 1b + 1c on the 2026-12-10T01:15:00Z tick.)
    assert.equal((await fx.addSpecsBatch([spCrashDone], t0Iso)).status, 0);
    r = await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:06:00Z'], { PC_WAITER_TEST_CRASH_AFTER_QUEUE_MOVE: 'w_r2_crash_done' });
    assert.equal(r.status, 0, r.out);
    const crashedDone = fx.readRegistry().waiters.find(w => w.id === 'w_r2_crash_done');
    assert.equal(crashedDone.state, 'waiting_deps');
    assert.equal(crashedDone.queue.dispatch_intended, true);
    const qCrashDonePath = path.join(fx.queueDir, 'q_r2_crash_done.bat');
    assert.equal(fs.existsSync(qCrashDonePath), true);

    // Finish w_r2_crash_live -> must relay exact-pin results and skip optional look!
    const dirLive = path.join(fx.vt, 'opus_r2_crash_live');
    const outLive = path.join(dirLive, 'out_20261210_010500_1');
    fs.mkdirSync(outLive, { recursive: true });
    fs.writeFileSync(path.join(dirLive, '.waiter_attempt_w_r2_crash_live.txt'), outLive + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirLive, '.waiter_head_w_r2_crash_live.txt'), `${pin1} ${outLive}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outLive, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.renameSync(runCrashLivePath, path.join(fx.queueDir, 'done', 'q_r2_crash_live.bat'));

    const dirDone = path.join(fx.vt, 'opus_r2_crash_done');
    const outDone = path.join(dirDone, 'out_20261209_001000_1');
    fs.mkdirSync(outDone, { recursive: true });
    fs.writeFileSync(path.join(dirDone, '.waiter_attempt_w_r2_crash_done.txt'), outDone + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirDone, '.waiter_head_w_r2_crash_done.txt'), `${pin1} ${outDone}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outDone, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.renameSync(qCrashDonePath, path.join(fx.queueDir, 'done', 'q_r2_crash_done.bat'));

    const spUnexposed = path.join(fx.dir, 'sp_unexposed.json');
    fs.writeFileSync(spUnexposed, JSON.stringify({
      id: 'w_r2_unexposed',
      label: 'WR2UNEXPOSED',
      state: 'waiting_deps',
      branch: 'neon/r2-crash-done',
      pin: pin1,
      pr_number: 9402,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_r2_unexposed.bat',
        job_dir: 'opus_r2_unexposed',
        bat_source: 'direct',
        bat_local_path: 'opus_r2_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r2_unexposed.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r2-crash-done', mode: 'results' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([spUnexposed], t0Iso)).status, 0);

    fx.updateState(s => {
      s.branches['neon/r2-crash-done'] = movedPin;
      s.pulls['9402'] = { state: 'closed', merged: false, merged_at: null };
    });

    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:15:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    assert.equal(byId.get('w_r2_crash_live').state, 'done');
    assert.equal(byId.get('w_r2_crash_live').result.relay_sha, relaySha);
    assert.equal(byId.get('w_r2_crash_live').result.look_skipped, true);

    const recDone = byId.get('w_r2_crash_done');
    assert.equal(recDone.state, 'done', 'crashed waiter with finished receipt must recover, relay, and complete done despite PR close/TTL');
    assert.equal(recDone.queue.dispatch_intended, false);
    assert.equal(recDone.result.relay_sha, relaySha);
    assert.equal(recDone.result.look_skipped, true);

    const recUnexp = byId.get('w_r2_unexposed');
    assert.equal(recUnexp.state, 'expired', 'dispatch_intended with no bat on disk must clear intent and expire cleanly');
    assert.equal(recUnexp.queue.dispatch_intended, false);
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_r2_unexposed.bat')), false);

    // -------- Finding 2: Strict OJ_DEFER_RELAY=1 gating + deferred-relay -Cancel keeps collecting --------
    // 2a: queue.defer_tail_relay=true with relay.enabled=false MUST be rejected fail-closed by -Add
    const spBadDefer = path.join(fx.dir, 'sp_bad_defer.json');
    fs.writeFileSync(spBadDefer, JSON.stringify({
      id: 'w_r2_bad_defer',
      label: 'WR2BADDEFER',
      skip_checks: true,
      pin: pin2,
      queue: { bat_name: 'q_r2_bad_defer.bat', job_dir: 'opus_r2_bad', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat', defer_tail_relay: true },
      relay: { enabled: false },
    }), 'utf8');
    const badDeferAdd = await fx.runWaiter(['-Add', '-SpecFile', spBadDefer]);
    assert.notEqual(badDeferAdd.status, 0, 'queue.defer_tail_relay=true with relay.enabled=false must be rejected fail-closed');
    assert.match(badDeferAdd.stderr, /^ERROR: .*defer_tail_relay=true with relay\.enabled=false/im);
    assert.match(badDeferAdd.out, /defer_tail_relay=true with relay\.enabled=false/i);

    // Defense-in-depth: direct Invoke-QueueStep with relay.enabled=false and defer_tail_relay=true must STILL emit ZERO OJ_DEFER_RELAY!
    const spLibNoRel = path.join(fx.dir, 'sp_lib_norel.json');
    fs.writeFileSync(spLibNoRel, JSON.stringify({
      id: 'w_r2_lib_norel',
      label: 'WR2LIBNOREL',
      skip_checks: true,
      pin: pin2,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_r2_lib_norel.bat', job_dir: 'opus_r2_lib', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat' },
      relay: { enabled: false },
    }), 'utf8');
    const libCmd = `. "${WAITER_PS1}" -Library; $cfg = Get-WaiterConfig -Root "${fx.vt}" -NowOverride "${t0Iso}"; $spRaw = [IO.File]::ReadAllText("${spLibNoRel}", $script:Utf8NoBom); $null = Add-Waiter -Spec (ConvertFrom-JsonStrict -Text $spRaw -Context "${spLibNoRel}") -Cfg $cfg; $reg = Read-WaiterRegistry -Path $cfg['RegistryPath'] -Cfg $cfg; $w = $reg['waiters'] | Where-Object { $_['id'] -eq 'w_r2_lib_norel' }; $w['queue']['defer_tail_relay'] = $true; $null = Invoke-QueueStep -Waiter $w -Cfg $cfg`;
    const libRun = await runCmdAsync(PS_EXE, [...(IS_WIN ? ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass'] : ['-NoProfile', '-NonInteractive']), '-Command', libCmd], {
      env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none' },
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
    });
    assert.ifError(libRun.error);
    assert.equal(libRun.status, 0, libRun.stdout + libRun.stderr);
    const libBatTxt = fs.readFileSync(path.join(fx.queueDir, 'q_r2_lib_norel.bat'), 'utf8');
    assert.doesNotMatch(libBatTxt, /OJ_DEFER_RELAY/, 'Invoke-QueueStep must NEVER emit OJ_DEFER_RELAY when relay.enabled=false');
    assert.equal(fx.readRegistry().waiters.find(w => w.id === 'w_r2_lib_norel').queue.deferred_tail_relay, false);

    // 2b: -Cancel on already-dispatched deferred-relay waiter keeps it in collecting, relays exact-pin results, and suppresses look!
    const spCancelDef = path.join(fx.dir, 'sp_cancel_def.json');
    fs.writeFileSync(spCancelDef, JSON.stringify({
      id: 'w_r2_cancel_def',
      label: 'WR2CANCELDEF',
      branch: 'neon/r2-cancel-def',
      pin: pin2,
      pr_number: 9403,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: { bat_name: 'q_r2_cancel_def.bat', job_dir: 'opus_r2_cancel_def', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-r2-cancel-def', mode: 'results' },
      look: { enabled: true, branch: 'neon/r2-cancel-def-look', brief: 'must NOT run after operator cancel' },
    }), 'utf8');
    const spCancelPre = path.join(fx.dir, 'sp_cancel_pre.json');
    fs.writeFileSync(spCancelPre, JSON.stringify({
      id: 'w_r2_cancel_pre',
      label: 'WR2CANCELPRE',
      branch: 'neon/r2-cancel-pre',
      pin: pin2,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_cancel_pre.bat', job_dir: 'opus_r2_cancel_pre', bat_source: 'direct', bat_local_path: 'opus_r2_jobs/worker.bat' },
      relay: { enabled: true, tag: 'pc-out-r2-cancel-def', mode: 'results' },
    }), 'utf8');
    const addBatch24a = await fx.addSpecsBatch([spCancelDef, spCancelPre], t0Iso);
    assert.equal(addBatch24a.status, 0, addBatch24a.out);

    // Pre-dispatch cancel -> immediate terminal cancelled with zero queue bat!
    const cancelPreRes = await fx.runWaiter(['-Cancel', 'w_r2_cancel_pre']);
    assert.equal(cancelPreRes.status, 0, cancelPreRes.out);
    assert.equal(fx.readRegistry().waiters.find(w => w.id === 'w_r2_cancel_pre').state, 'cancelled');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_r2_cancel_pre.bat')), false);

    // Dispatch w_r2_cancel_def -> move bat to queue/running/ -> cancel while running!
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:10:00Z'])).status, 0);
    const runCancelDef = path.join(fx.queueDir, 'running', 'q_r2_cancel_def.bat');
    fs.renameSync(path.join(fx.queueDir, 'q_r2_cancel_def.bat'), runCancelDef);

    const cancelDefRes = await fx.runWaiter(['-Cancel', 'w_r2_cancel_def', '-NowUtc', '2026-12-09T00:12:00Z']);
    assert.equal(cancelDefRes.status, 0, cancelDefRes.out);
    assert.match(cancelDefRes.stdout, /state=collecting/);
    assert.match(cancelDefRes.stdout, /collecting deferred-relay results/i);
    let wCancelDef = fx.readRegistry().waiters.find(w => w.id === 'w_r2_cancel_def');
    assert.equal(wCancelDef.state, 'collecting', 'deferred-relay cancel must keep waiter collecting, not terminal cancelled');
    assert.equal(wCancelDef.stale_reason, 'cancelled');
    assert.equal(wCancelDef.result_collect_only, true);
    assert.equal(wCancelDef.skip_look, true);
    assert.equal(wCancelDef.result.finished_utc, '', 'collecting waiter must not be marked finished yet');
    assert.equal(fs.existsSync(runCancelDef), true, 'running bat must remain untouched on cancel');

    // Non-deferred already-dispatched cancel (w_r2_lib_norel has relay.enabled=false) still cancels terminally without pulling bat!
    const cancelNoDefRes = await fx.runWaiter(['-Cancel', 'w_r2_lib_norel']);
    assert.equal(cancelNoDefRes.status, 0, cancelNoDefRes.out);
    assert.equal(fx.readRegistry().waiters.find(w => w.id === 'w_r2_lib_norel').state, 'cancelled');
    assert.equal(fs.existsSync(path.join(fx.queueDir, 'q_r2_lib_norel.bat')), true);

    // Finish w_r2_cancel_def (evaluated together with Finding 3+4 on the 00:40:00Z tick -> relays exact-pin results and suppresses optional look!)
    const dirCancelDef = path.join(fx.vt, 'opus_r2_cancel_def');
    const outCancelDef = path.join(dirCancelDef, 'out_20261209_001500_1');
    fs.mkdirSync(outCancelDef, { recursive: true });
    fs.writeFileSync(path.join(dirCancelDef, '.waiter_attempt_w_r2_cancel_def.txt'), outCancelDef + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirCancelDef, '.waiter_head_w_r2_cancel_def.txt'), `${pin2} ${outCancelDef}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outCancelDef, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.renameSync(runCancelDef, path.join(fx.queueDir, 'done', 'q_r2_cancel_def.bat'));

    // 2c: -Cancel on crashed pre-dispatch waiter with exposed deferred-relay bat on disk recovers into collecting!
    const qExposedCancel = path.join(fx.queueDir, 'q_r2_exposed_cancel.bat');
    fs.writeFileSync(qExposedCancel, '@echo off\r\nset "PC_WAITER_ID=w_r2_exposed_cancel"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');
    const spExposedCancel = path.join(fx.dir, 'sp_exposed_cancel.json');
    fs.writeFileSync(spExposedCancel, JSON.stringify({
      id: 'w_r2_exposed_cancel',
      label: 'WR2EXPCANCEL',
      state: 'waiting_deps',
      pin: pin2,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_exposed_cancel.bat', job_dir: 'opus_r2_expc', dispatch_intended: true, dispatch_bat: 'q_r2_exposed_cancel.bat', dispatch_intended_utc: t0Iso, deferred_tail_relay: true },
      relay: { enabled: true, tag: 'pc-out-r2-cancel-def', mode: 'results' },
    }), 'utf8');
    assert.equal((await fx.addSpecsBatch([spExposedCancel], t0Iso)).status, 0);
    assert.equal((await fx.runWaiter(['-Cancel', 'w_r2_exposed_cancel', '-NowUtc', '2026-12-09T00:20:00Z'])).status, 0);
    const wExpCancel = fx.readRegistry().waiters.find(w => w.id === 'w_r2_exposed_cancel');
    assert.equal(wExpCancel.state, 'collecting', 'cancelling a crashed waiter with an exposed deferred-relay bat must keep collecting');
    assert.equal(wExpCancel.stale_reason, 'cancelled');
    assert.equal(wExpCancel.queue.dispatch_intended, false);

    // -------- Finding 3: Require actual finished queue receipt when entering relaying directly --------
    // 3a: Direct relaying with done.txt=PASS while bat is still in queue/running/ -> refuses premature relay!
    const dirPrem = path.join(fx.vt, 'opus_r2_premature');
    const outPrem = path.join(dirPrem, 'out_20261209_003000_1');
    fs.mkdirSync(outPrem, { recursive: true });
    fs.writeFileSync(path.join(dirPrem, '.waiter_attempt_w_r2_premature.txt'), outPrem + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirPrem, '.waiter_head_w_r2_premature.txt'), `${pin3} ${outPrem}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outPrem, 'done.txt'), 'done PASS\r\n', 'utf8');
    const runPremBat = path.join(fx.queueDir, 'running', 'q_r2_premature.bat');
    fs.writeFileSync(runPremBat, '@echo off\r\nset "OJ_DEFER_RELAY=1"\r\n', 'ascii');
    const spPrem = path.join(fx.dir, 'sp_premature.json');
    fs.writeFileSync(spPrem, JSON.stringify({
      id: 'w_r2_premature',
      label: 'WR2PREM',
      state: 'relaying',
      pin: pin3,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_premature.bat', job_dir: 'opus_r2_premature', queued_utc: t0Iso },
      relay: { enabled: true, tag: 'pc-out-r2-premature', mode: 'results', stage_dir: 'stage_r2_premature' },
      result: { attempt_dir: outPrem, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // 3b: Direct relaying with NO queue receipt anywhere on disk -> fails closed without relay!
    const dirNoRec = path.join(fx.vt, 'opus_r2_norec');
    const outNoRec = path.join(dirNoRec, 'out_20261209_003100_1');
    fs.mkdirSync(outNoRec, { recursive: true });
    fs.writeFileSync(path.join(dirNoRec, '.waiter_attempt_w_r2_no_receipt.txt'), outNoRec + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirNoRec, '.waiter_head_w_r2_no_receipt.txt'), `${pin3} ${outNoRec}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outNoRec, 'done.txt'), 'done PASS\r\n', 'utf8');
    const spNoRec = path.join(fx.dir, 'sp_norec.json');
    fs.writeFileSync(spNoRec, JSON.stringify({
      id: 'w_r2_no_receipt',
      label: 'WR2NOREC',
      state: 'relaying',
      pin: pin3,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_missing_rec.bat', job_dir: 'opus_r2_norec', queued_utc: t0Iso },
      relay: { enabled: true, tag: 'pc-out-r2-no-receipt', mode: 'results' },
      result: { attempt_dir: outNoRec, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // 3c: Direct relaying with queue/failed/<bat> on disk overriding forged result.queue_failed=false!
    const dirForgedOk = path.join(fx.vt, 'opus_r2_forged_ok');
    const outForgedOk = path.join(dirForgedOk, 'out_20261209_003200_1');
    fs.mkdirSync(outForgedOk, { recursive: true });
    fs.writeFileSync(path.join(dirForgedOk, '.waiter_attempt_w_r2_forged_ok.txt'), outForgedOk + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirForgedOk, '.waiter_head_w_r2_forged_ok.txt'), `${pin3} ${outForgedOk}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outForgedOk, 'done.txt'), 'done PASS\r\n', 'utf8');
    const failedForgedBat = path.join(fx.queueDir, 'failed', 'q_r2_forged_ok.bat');
    fs.writeFileSync(failedForgedBat, '@echo off\r\n', 'ascii');
    const spForgedOk = path.join(fx.dir, 'sp_forged_ok.json');
    fs.writeFileSync(spForgedOk, JSON.stringify({
      id: 'w_r2_forged_ok',
      label: 'WR2FORGEDOK',
      state: 'relaying',
      pin: pin3,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_forged_ok.bat', job_dir: 'opus_r2_forged_ok', queued_utc: t0Iso },
      relay: { enabled: true, tag: 'pc-out-r2-forged-ok', mode: 'results' },
      look: { enabled: true, pass_only: true, branch: 'neon/r2-forged-ok-look', brief: 'must NOT launch when queue/failed receipt exists' },
      result: { attempt_dir: outForgedOk, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // 3d: Queue-less relay-only spec in relaying still works cleanly!
    const dirRelOnly = path.join(fx.vt, 'opus_r2_relayonly');
    const outRelOnly = path.join(dirRelOnly, 'out_20261209_003300_1');
    fs.mkdirSync(outRelOnly, { recursive: true });
    fs.writeFileSync(path.join(dirRelOnly, '.waiter_attempt_w_r2_relayonly.txt'), outRelOnly + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirRelOnly, '.waiter_head_w_r2_relayonly.txt'), `${pin3} ${outRelOnly}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outRelOnly, 'done.txt'), 'done PASS\r\n', 'utf8');
    const spRelOnly = path.join(fx.dir, 'sp_relayonly.json');
    fs.writeFileSync(spRelOnly, JSON.stringify({
      id: 'w_r2_relayonly',
      label: 'WR2RELONLY',
      state: 'relaying',
      pin: pin3,
      created_utc: t0Iso,
      relay: { enabled: true, tag: 'pc-out-r2-relayonly', mode: 'results' },
      result: { attempt_dir: outRelOnly, done_line: 'done PASS' },
    }), 'utf8');

    // -------- Finding 4: Hold on unknown remote lookup when reusing already-verified prevRelSha --------
    const dirHold = path.join(fx.vt, 'opus_r2_hold');
    const outHold = path.join(dirHold, 'out_20261209_003400_1');
    fs.mkdirSync(outHold, { recursive: true });
    fs.writeFileSync(path.join(dirHold, '.waiter_attempt_w_r2_hold_remote.txt'), outHold + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirHold, '.waiter_head_w_r2_hold_remote.txt'), `${pin4} ${outHold}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outHold, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_r2_hold_remote.bat'), '@echo off\r\n', 'ascii');
    const spHold = path.join(fx.dir, 'sp_hold_remote.json');
    fs.writeFileSync(spHold, JSON.stringify({
      id: 'w_r2_hold_remote',
      label: 'WR2HOLD',
      state: 'relaying',
      pin: pin4,
      pr_number: 9409,
      created_utc: t0Iso,
      queue: { bat_name: 'q_r2_hold_remote.bat', job_dir: 'opus_r2_hold', queued_utc: t0Iso },
      relay: { enabled: true, tag: 'pc-out-r2-hold', mode: 'results', verified_sha: relaySha },
      look: { enabled: true, branch: 'neon/r2-hold-look', brief: 'launch once ls-remote recovers with zero re-push' },
      result: { attempt_dir: outHold, done_line: 'done PASS', relay_sha: relaySha, relay_event_logged: true },
    }), 'utf8');

    const addBatch24b = await fx.addSpecsBatch([spPrem, spNoRec, spForgedOk, spRelOnly, spHold], '2026-12-09T00:35:00Z');
    assert.equal(addBatch24b.status, 0, addBatch24b.out);

    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:40:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    // Assert 2b deferred-relay cancel completion:
    wCancelDef = byId.get('w_r2_cancel_def');
    assert.equal(wCancelDef.state, 'done', 'cancelled deferred-relay waiter must finish done once exact-pin results relay');
    assert.equal(wCancelDef.stale_reason, 'cancelled');
    assert.equal(wCancelDef.result.relay_sha, relaySha);
    assert.equal(wCancelDef.result.look_skipped, true);
    assert.match(wCancelDef.result.look_skip_reason, /cancelled by operator/i);

    // Assert Finding 3 results:
    const wPrem = byId.get('w_r2_premature');
    assert.equal(wPrem.state, 'queued', 'direct relaying while bat is still in queue/running must hold in queued without publishing');
    assert.equal(wPrem.result.relay_sha, '');
    assert.equal(fs.readdirSync(fx.vt).some(n => n.startsWith('stage_r2_premature')), false, 'must NOT stage while bat still running');

    const wNoRec = byId.get('w_r2_no_receipt');
    assert.equal(wNoRec.state, 'failed', 'direct relaying with missing queue receipt must fail closed');
    assert.equal(wNoRec.result.relay_sha, '');
    assert.match(wNoRec.result.reason, /missing finished queue receipt/i);

    const wForgedOk = byId.get('w_r2_forged_ok');
    assert.equal(wForgedOk.state, 'failed', 'queue/failed receipt on disk must override forged result.queue_failed=false');
    assert.equal(wForgedOk.result.queue_failed, true);
    assert.equal(path.resolve(wForgedOk.result.finished_queue_bat), path.resolve(failedForgedBat));

    const wRelOnly = byId.get('w_r2_relayonly');
    assert.equal(wRelOnly.state, 'done', 'relay-only waiter without queue block must still succeed');
    assert.equal(wRelOnly.result.relay_sha, relaySha);

    // Assert Finding 4 (while relay ls-remote returns FATAL / Ok=false):
    let wHold = byId.get('w_r2_hold_remote');
    assert.equal(wHold.state, 'relaying', 'unknown remote lookup on already-verified prevRelSha must hold in relaying');
    assert.equal(wHold.relay.verified_sha, relaySha, 'verified_sha must be preserved during transient ls-remote outage');
    assert.equal(wHold.result.relay_sha, relaySha, 'result.relay_sha must be preserved during transient ls-remote outage');
    assert.equal(fx.readRelayCalls().some(c => (c.job || c.branch) === 'r2-hold'), false, 'must NEVER re-push on transient ls-remote outage');
    assert.equal(fx.readState().t3Calls.length, 0, 'ZERO Neon looks should have launched yet');

    // Now finish q_r2_premature.bat into queue/done/ AND recover ls-remote for pc-out-r2-hold!
    fs.renameSync(runPremBat, path.join(fx.queueDir, 'done', 'q_r2_premature.bat'));
    fx.updateState(s => {
      s.relayBranches['pc-out-r2-hold'] = relaySha;
    });

    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:45:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    assert.equal(byId.get('w_r2_premature').state, 'done', 'premature waiter must relay and finish once bat actually lands in queue/done/');
    assert.equal(byId.get('w_r2_premature').result.relay_sha, relaySha);

    wHold = byId.get('w_r2_hold_remote');
    assert.equal(wHold.state, 'looking', 'held verified-relay waiter must resume cleanly and start look once ls-remote recovers');
    assert.equal(wHold.relay.verified_sha, relaySha);
    assert.equal(wHold.result.relay_sha, relaySha);
    assert.equal(wHold.look.thread_id, 'thr_r2_recovered_remote');
    assert.equal(fx.readRelayCalls().some(c => (c.job || c.branch) === 'r2-hold'), false, 'recovered verified-relay waiter must reuse prevRelSha with ZERO re-push calls');
    assert.equal(fx.readState().t3Calls.length, 1, 'only the recovered verified-relay waiter may launch a Neon look');
  }, 13);

  // ------------------------------------------------------------------ 25. Artoo PR #3547 R3: dispatch_intended requires exact PC_WAITER_ID, holds on unreadable candidate, and never claims another waiter's live bat
  check('Artoo PR #3547 R3: dispatch_intended requires matching PC_WAITER_ID, holds on unreadable candidate, and protects same-name different-ID bats', async () => {
    const fx = createFixture(tmpRoot, 'artoo-3547-r3-id-unreadable');
    const pinA = '1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a';
    const pinB = '2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b';
    const movedPin = '9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f9f';
    const relaySha = '5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c5c';
    const t0Iso = '2026-12-09T00:00:00Z';

    const localBat = path.join(fx.vt, 'opus_r3_jobs', 'worker.bat');
    fs.mkdirSync(path.dirname(localBat), { recursive: true });
    fs.writeFileSync(localBat, '@echo off\r\necho r3\r\nexit /b 0\r\n', 'ascii');

    fx.updateState(s => {
      s.branches['neon/r3-fresh'] = pinA;
      s.branches['neon/r3-stale'] = movedPin;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9501'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9502'] = { state: 'closed', merged: false, merged_at: null };
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-r3-unreadable-own'] = relaySha;
      s.relayBranches['pc-out-r3-fresh-live'] = relaySha;
    });

    // ---- 1a: dispatch_intended saved before move + different-ID bat in queue/done/ (stale PR -> must NOT claim or fail attempt lookup; expires cleanly) ----
    const otherDoneStale = path.join(fx.queueDir, 'done', 'q_r3_stale_done.bat');
    fs.writeFileSync(otherDoneStale, '@echo off\r\nset "PC_WAITER_ID=w_other_finished"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');
    const spStaleDone = path.join(fx.dir, 'sp_r3_stale_done.json');
    fs.writeFileSync(spStaleDone, JSON.stringify({
      id: 'w_r3_stale_done',
      label: 'WR3STALEDONE',
      state: 'waiting_deps',
      branch: 'neon/r3-stale',
      pin: pinA,
      pr_number: 9502,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_stale_done.bat',
        job_dir: 'opus_r3_stale_done',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_stale_done.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-stale-done', mode: 'results' },
    }), 'utf8');

    // ---- 1b: dispatch_intended saved before move + different-ID bat in queue/done/ (fresh PR -> clears intent, archives old done bat, dispatches OWN bat) ----
    const otherDoneFresh = path.join(fx.queueDir, 'done', 'q_r3_fresh_done.bat');
    fs.writeFileSync(otherDoneFresh, '@echo off\r\nset "PC_WAITER_ID=w_other_done_fresh"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');
    const spFreshDone = path.join(fx.dir, 'sp_r3_fresh_done.json');
    fs.writeFileSync(spFreshDone, JSON.stringify({
      id: 'w_r3_fresh_done',
      label: 'WR3FRESHDONE',
      state: 'waiting_deps',
      branch: 'neon/r3-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_fresh_done.bat',
        job_dir: 'opus_r3_fresh_done',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_fresh_done.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-fresh-done', mode: 'results' },
    }), 'utf8');

    // ---- 1c: dispatch_intended saved before move + different-ID LIVE bat in queue/ then queue/running/ (fresh PR -> MUST NOT claim or adopt; holds until clear, then dispatches OWN bat) ----
    const otherLiveSentinel = '@echo off\r\nrem PC_GPU_QUEUE=staged 6 8\r\nset "PC_WAITER_ID=w_other_live"\r\nset "OJ_DEFER_RELAY=1"\r\nrem OTHER_LIVE_SENTINEL\r\nexit /b 0\r\n';
    const otherLivePending = path.join(fx.queueDir, 'q_r3_shared_live.bat');
    fs.writeFileSync(otherLivePending, otherLiveSentinel, 'ascii');
    const spFreshLive = path.join(fx.dir, 'sp_r3_fresh_live.json');
    fs.writeFileSync(spFreshLive, JSON.stringify({
      id: 'w_r3_fresh_live',
      label: 'WR3FRESHLIVE',
      state: 'waiting_deps',
      branch: 'neon/r3-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_shared_live.bat',
        job_dir: 'opus_r3_fresh_live',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_shared_live.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-fresh-live', mode: 'results' },
    }), 'utf8');

    // ---- 1d: dispatch_intended saved before move + no-ID bat in queue/done/ (stale PR -> must NOT claim; expires cleanly) ----
    const noIdDone = path.join(fx.queueDir, 'done', 'q_r3_noid_done.bat');
    fs.writeFileSync(noIdDone, '@echo off\r\nrem manual bat without PC_WAITER_ID\r\nexit /b 0\r\n', 'ascii');
    const spNoIdDone = path.join(fx.dir, 'sp_r3_noid_done.json');
    fs.writeFileSync(spNoIdDone, JSON.stringify({
      id: 'w_r3_noid_done',
      label: 'WR3NOIDDONE',
      state: 'waiting_deps',
      branch: 'neon/r3-stale',
      pin: pinA,
      pr_number: 9502,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_noid_done.bat',
        job_dir: 'opus_r3_noid_done',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_noid_done.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-noid-done', mode: 'results' },
    }), 'utf8');

    // ---- 1e: mixed locations: queue/done/ has different-ID bat while queue/running/ has THIS waiter's own bat -> recovers own running bat ----
    fs.writeFileSync(path.join(fx.queueDir, 'done', 'q_r3_mixed.bat'), '@echo off\r\nset "PC_WAITER_ID=w_other_old"\r\nexit /b 0\r\n', 'ascii');
    fs.writeFileSync(path.join(fx.queueDir, 'running', 'q_r3_mixed.bat'), '@echo off\r\nset "PC_WAITER_ID=w_r3_mixed"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');
    const spMixed = path.join(fx.dir, 'sp_r3_mixed.json');
    fs.writeFileSync(spMixed, JSON.stringify({
      id: 'w_r3_mixed',
      label: 'WR3MIXED',
      state: 'waiting_deps',
      branch: 'neon/r3-stale',
      pin: pinA,
      pr_number: 9502,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_mixed.bat',
        job_dir: 'opus_r3_mixed',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_mixed.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-mixed', mode: 'results' },
    }), 'utf8');

    // ---- 1f: -Cancel when dispatch_intended=true and a different-ID deferred-relay bat sits in queue/ -> cancels straight to terminal cancelled ----
    const cancelOtherBat = path.join(fx.queueDir, 'q_r3_cancel_other.bat');
    const cancelOtherTxt = '@echo off\r\nset "PC_WAITER_ID=w_other_cancel"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n';
    fs.writeFileSync(cancelOtherBat, cancelOtherTxt, 'ascii');
    const spCancelOther = path.join(fx.dir, 'sp_r3_cancel_other.json');
    fs.writeFileSync(spCancelOther, JSON.stringify({
      id: 'w_r3_cancel_other',
      label: 'WR3CANCELOTHER',
      state: 'waiting_deps',
      pin: pinA,
      created_utc: t0Iso,
      queue: {
        bat_name: 'q_r3_cancel_other.bat',
        job_dir: 'opus_r3_cancel_other',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_cancel_other.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
        deferred_tail_relay: true,
      },
      relay: { enabled: true, tag: 'pc-out-r3-cancel-other', mode: 'results' },
    }), 'utf8');

    const addBatch25a = await fx.addSpecsBatch([spStaleDone, spFreshDone, spFreshLive, spNoIdDone, spMixed, spCancelOther], t0Iso);
    assert.equal(addBatch25a.status, 0, addBatch25a.out);

    // Exercise 1f (-Cancel with different-ID bat in queue/)
    const cancelOtherRes = await fx.runWaiter(['-Cancel', 'w_r3_cancel_other', '-NowUtc', '2026-12-09T00:10:00Z']);
    assert.equal(cancelOtherRes.status, 0, cancelOtherRes.out);
    let byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(byId.get('w_r3_cancel_other').state, 'cancelled', 'cancel with different-ID bat must retire straight to cancelled (NOT collecting)');
    assert.equal(byId.get('w_r3_cancel_other').queue.dispatch_intended, false);
    assert.equal(fs.readFileSync(cancelOtherBat, 'utf8'), cancelOtherTxt, 'different-ID bat must stay untouched on cancel');

    // Tick 1 at T0 + 15m: evaluate 1a, 1b, 1c (pending), 1d, 1e
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:15:00Z'])).status, 0);
    byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

    const wStaleDone = byId.get('w_r3_stale_done');
    assert.equal(wStaleDone.state, 'expired', '1a: stale waiter with different-ID done bat must expire cleanly (NOT claim or fail attempt lookup)');
    assert.equal(wStaleDone.queue.dispatch_intended, false);
    assert.equal(fx.readEvents().some(l => l.includes('WR3STALEDONE RECOVERED')), false);

    const wFreshDone = byId.get('w_r3_fresh_done');
    assert.equal(wFreshDone.state, 'queued', '1b: fresh waiter with different-ID done bat must dispatch its OWN bat cleanly');
    assert.equal(wFreshDone.queue.dispatch_intended, false);
    assert.equal(fx.readEvents().some(l => l.includes('WR3FRESHDONE RECOVERED')), false);
    const freshDoneQBat = path.join(fx.queueDir, 'q_r3_fresh_done.bat');
    assert.equal(fs.existsSync(freshDoneQBat), true, '1b: own wrapper must be written into queue/');
    assert.match(fs.readFileSync(freshDoneQBat, 'utf8'), /^set "PC_WAITER_ID=w_r3_fresh_done"\r?$/m);
    assert.equal(fs.readdirSync(path.join(fx.queueDir, 'done')).some(f => f.startsWith('q_r3_fresh_done_old_') && f.endsWith('.bat.txt')), true, '1b: prior unrelated done bat must be archived');

    let wFreshLive = byId.get('w_r3_fresh_live');
    assert.equal(wFreshLive.state, 'waiting_deps', '1c: waiter must NOT claim or adopt a different-ID pending bat');
    assert.equal(wFreshLive.queue.dispatch_intended, false);
    assert.equal(wFreshLive.queue.adopted_existing, false);
    assert.equal(fs.readFileSync(otherLivePending, 'utf8'), otherLiveSentinel, '1c: different-ID pending bat must stay untouched');

    const wNoIdDone = byId.get('w_r3_noid_done');
    assert.equal(wNoIdDone.state, 'expired', '1d: dispatch_intended must NOT claim a no-ID done bat');
    assert.equal(wNoIdDone.queue.dispatch_intended, false);

    const wMixed = byId.get('w_r3_mixed');
    assert.equal(wMixed.state, 'collecting', '1e: mixed locations must skip wrong-ID done bat and recover own running bat into collecting');
    assert.equal(wMixed.queue.dispatch_intended, false);
    assert.ok(fx.readEvents().some(l => l.includes('WR3MIXED RECOVERED (w_r3_mixed)') && l.includes('(running)')), fx.readEvents().join('\n'));

    // 1c Tick 2: move other waiter's live bat into queue/running/ -> w_r3_fresh_live must STILL hold in waiting_deps!
    const otherLiveRunning = path.join(fx.queueDir, 'running', 'q_r3_shared_live.bat');
    fs.renameSync(otherLivePending, otherLiveRunning);
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:20:00Z'])).status, 0);
    wFreshLive = fx.readRegistry().waiters.find(w => w.id === 'w_r3_fresh_live');
    assert.equal(wFreshLive.state, 'waiting_deps', '1c: waiter must STILL hold while different-ID bat is in queue/running/');
    assert.equal(wFreshLive.queue.adopted_existing, false);
    assert.equal(fs.readFileSync(otherLiveRunning, 'utf8'), otherLiveSentinel, '1c: different-ID running bat must stay untouched');

    // 1c Tick 3: other waiter's bat finishes into queue/done/ -> now w_r3_fresh_live dispatches its OWN bat cleanly!
    fs.renameSync(otherLiveRunning, path.join(fx.queueDir, 'done', 'q_r3_shared_live.bat'));
    assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-09T00:25:00Z'])).status, 0);
    wFreshLive = fx.readRegistry().waiters.find(w => w.id === 'w_r3_fresh_live');
    assert.equal(wFreshLive.state, 'queued', '1c: once unrelated live bat finishes, original waiter dispatches its OWN bat');
    assert.equal(wFreshLive.queue.adopted_existing, false);
    const ownSharedQBat = path.join(fx.queueDir, 'q_r3_shared_live.bat');
    assert.equal(fs.existsSync(ownSharedQBat), true);
    assert.match(fs.readFileSync(ownSharedQBat, 'utf8'), /^set "PC_WAITER_ID=w_r3_fresh_live"\r?$/m);

    // ---- 2: Unreadable candidate .bat during intent recovery -> holds safely without claiming or expiring ----
    const dirUnrOwn = path.join(fx.vt, 'opus_r3_unreadable_own');
    const outUnrOwn = path.join(dirUnrOwn, 'out_20261209_003000_1');
    fs.mkdirSync(outUnrOwn, { recursive: true });
    fs.writeFileSync(path.join(dirUnrOwn, '.waiter_attempt_w_r3_unreadable_own.txt'), outUnrOwn + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirUnrOwn, '.waiter_head_w_r3_unreadable_own.txt'), `${pinB} ${outUnrOwn}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outUnrOwn, 'done.txt'), 'done PASS\r\n', 'utf8');
    const batUnrOwn = path.join(fx.queueDir, 'done', 'q_r3_unreadable_own.bat');
    fs.writeFileSync(batUnrOwn, '@echo off\r\nset "PC_WAITER_ID=w_r3_unreadable_own"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');

    const batUnrOther = path.join(fx.queueDir, 'done', 'q_r3_unreadable_other.bat');
    fs.writeFileSync(batUnrOther, '@echo off\r\nset "PC_WAITER_ID=w_completely_unrelated"\r\nset "OJ_DEFER_RELAY=1"\r\nexit /b 0\r\n', 'ascii');

    const spUnrOwn = path.join(fx.dir, 'sp_r3_unreadable_own.json');
    fs.writeFileSync(spUnrOwn, JSON.stringify({
      id: 'w_r3_unreadable_own',
      label: 'WR3UNROWN',
      state: 'waiting_deps',
      branch: 'neon/r3-stale',
      pin: pinB,
      pr_number: 9502,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_unreadable_own.bat',
        job_dir: 'opus_r3_unreadable_own',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_unreadable_own.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
        deferred_tail_relay: true,
      },
      relay: { enabled: true, tag: 'pc-out-r3-unreadable-own', mode: 'results' },
      look: { enabled: true, branch: 'neon/r3-unreadable-own-look', brief: 'skip when stale after recovery' },
    }), 'utf8');

    const spUnrOther = path.join(fx.dir, 'sp_r3_unreadable_other.json');
    fs.writeFileSync(spUnrOther, JSON.stringify({
      id: 'w_r3_unreadable_other',
      label: 'WR3UNROTHER',
      state: 'waiting_deps',
      branch: 'neon/r3-stale',
      pin: pinB,
      pr_number: 9502,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r3_unreadable_other.bat',
        job_dir: 'opus_r3_unreadable_other',
        bat_source: 'direct',
        bat_local_path: 'opus_r3_jobs/worker.bat',
        dispatch_intended: true,
        dispatch_bat: 'q_r3_unreadable_other.bat',
        dispatch_intended_utc: '2026-12-09T00:05:00Z',
      },
      relay: { enabled: true, tag: 'pc-out-r3-unreadable-other', mode: 'results' },
    }), 'utf8');

    const addBatch25b = await fx.addSpecsBatch([spUnrOwn, spUnrOther], t0Iso);
    assert.equal(addBatch25b.status, 0, addBatch25b.out);

    const isUnixRoot = (!IS_WIN && typeof process.getuid === 'function' && process.getuid() === 0);
    if (!isUnixRoot) {
      let lockerProc = null;
      const readyFile = path.join(fx.dir, 'unreadable_lock.ready');
      const releaseFile = path.join(fx.dir, 'unreadable_lock.release');
      try {
        if (IS_WIN) {
          const lockScript = path.join(fx.dir, 'hold_bat_locks.ps1');
          fs.writeFileSync(lockScript, [
            'param([string]$P1, [string]$P2, [string]$Ready, [string]$Release)',
            "$h1 = [IO.File]::Open($P1, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)",
            "$h2 = [IO.File]::Open($P2, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)",
            'try {',
            "  [IO.File]::WriteAllText($Ready, 'LOCKED')",
            '  $deadline = [DateTime]::UtcNow.AddSeconds(45)',
            '  while (-not [IO.File]::Exists($Release) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 25 }',
            '} finally {',
            '  $h2.Dispose()',
            '  $h1.Dispose()',
            '}',
          ].join('\r\n') + '\r\n', 'utf8');
          lockerProc = spawn(PS_EXE, ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', lockScript, batUnrOwn, batUnrOther, readyFile, releaseFile], {
            stdio: 'ignore',
            windowsHide: true,
          });
          const waitStart = Date.now();
          while (!fs.existsSync(readyFile)) {
            if (lockerProc.exitCode !== null) throw new Error(`locker exited prematurely with code ${lockerProc.exitCode}`);
            if (Date.now() - waitStart > 15000) throw new Error('timed out waiting for Windows FileShare.None lock helper');
            await new Promise(resolve => setTimeout(resolve, 25));
          }
        } else {
          fs.chmodSync(batUnrOwn, 0o000);
          fs.chmodSync(batUnrOther, 0o000);
        }

        // Tick at T0 + 26h (past 24h TTL + closed PR + moved branch): BOTH waiters MUST HOLD safely!
        const holdTick = await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T02:00:00Z']);
        assert.equal(holdTick.status, 0, holdTick.out);
        byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

        assert.equal(byId.get('w_r3_unreadable_own').state, 'waiting_deps', '2a: unreadable candidate must hold in waiting_deps (NOT claim or expire)');
        assert.equal(byId.get('w_r3_unreadable_own').queue.dispatch_intended, true, '2a: unreadable candidate must preserve dispatch_intended=true');
        assert.equal(byId.get('w_r3_unreadable_other').state, 'waiting_deps', '2b: unreadable candidate must hold in waiting_deps (NOT claim or expire)');
        assert.equal(byId.get('w_r3_unreadable_other').queue.dispatch_intended, true, '2b: unreadable candidate must preserve dispatch_intended=true');
        assert.equal(fx.readRelayCalls().length, 0, 'no relay may run while candidate bat is unreadable');

        // -Cancel while candidate bat is unreadable must fail closed and preserve waiting_deps + dispatch_intended
        const cancelUnr = await fx.runWaiter(['-Cancel', 'w_r3_unreadable_own', '-NowUtc', '2026-12-10T02:01:00Z']);
        assert.notEqual(cancelUnr.status, 0, '2a: -Cancel while candidate bat is unreadable must fail closed');
        assert.match(cancelUnr.stderr, /^ERROR: .*cannot be cancelled while candidate queue bat .* is unreadable/im);
        const stillHeld = fx.readRegistry().waiters.find(w => w.id === 'w_r3_unreadable_own');
        assert.equal(stillHeld.state, 'waiting_deps');
        assert.equal(stillHeld.queue.dispatch_intended, true);
      } finally {
        if (IS_WIN) {
          try { fs.writeFileSync(releaseFile, 'RELEASE', 'utf8'); } catch {}
          if (lockerProc && lockerProc.exitCode === null) {
            await new Promise(resolve => {
              const timer = setTimeout(() => { try { lockerProc.kill(); } catch {} resolve(); }, 5000);
              lockerProc.once('exit', () => { clearTimeout(timer); resolve(); });
            });
          }
        } else {
          try { fs.chmodSync(batUnrOwn, 0o644); } catch {}
          try { fs.chmodSync(batUnrOther, 0o644); } catch {}
        }
      }

      // Now that both candidate bats are readable again, run -Once at T0 + 26h05m:
      // 2a (own PC_WAITER_ID) recovers, relays exact-pin results, skips optional look, and finishes done!
      // 2b (other PC_WAITER_ID) clears stale dispatch_intended and expires cleanly without claiming or failing!
      assert.equal((await fx.runWaiter(['-Once', '-NowUtc', '2026-12-10T02:05:00Z'])).status, 0);
      byId = new Map(fx.readRegistry().waiters.map(w => [w.id, w]));

      const recUnrOwn = byId.get('w_r3_unreadable_own');
      assert.equal(recUnrOwn.state, 'done', '2a: once readable, own-ID candidate must recover, relay, and complete done despite TTL/PR close');
      assert.equal(recUnrOwn.queue.dispatch_intended, false);
      assert.equal(recUnrOwn.result.relay_sha, relaySha);
      assert.equal(recUnrOwn.result.look_skipped, true);

      const recUnrOther = byId.get('w_r3_unreadable_other');
      assert.equal(recUnrOther.state, 'expired', '2b: once readable, different-ID candidate must clear intent and expire cleanly without claiming');
      assert.equal(recUnrOther.queue.dispatch_intended, false);
      assert.equal(fx.readEvents().some(l => l.includes('WR3UNROTHER RECOVERED')), false);
    }

    // ---- 3 (Windows): verify tools/pc/jobs/opus_job_head.bat receipt lines run cleanly under cmd.exe when receipt vars are undefined vs defined ----
    if (IS_WIN) {
      const headLines = fs.readFileSync(path.join(ROOT, 'tools/pc/jobs/opus_job_head.bat'), 'utf8')
        .split(/\r?\n/)
        .filter(l => /^if defined PC_WAITER_(?:ATTEMPT|HEAD|CONTROL)_RECEIPT\b/.test(l));
      assert.equal(headLines.length, 13, 'expected 13 receipt guard lines in opus_job_head.bat');
      const probeBat = path.join(fx.dir, 'probe_receipt_guards.bat');
      fs.writeFileSync(probeBat, [
        '@echo off',
        'set "OJ_OUT=C:\\temp\\out_20261210_120000_98765"',
        ...headLines,
        'echo RECEIPT_GUARDS_OK=%ERRORLEVEL%',
        'exit /b %ERRORLEVEL%',
      ].join('\r\n') + '\r\n', 'ascii');
      const cleanEnv = { ...process.env };
      delete cleanEnv.PC_WAITER_ATTEMPT_RECEIPT;
      delete cleanEnv.PC_WAITER_HEAD_RECEIPT;
      delete cleanEnv.PC_WAITER_CONTROL_RECEIPT;
      const runUndef = await runCmdAsync('cmd.exe', ['/d', '/c', probeBat, 'checkout', 'head', pinA], { env: cleanEnv, encoding: 'utf8', windowsHide: true, timeout: 30000 });
      assert.ifError(runUndef.error);
      assert.equal(runUndef.status, 0, runUndef.stdout + runUndef.stderr);
      assert.equal(runUndef.stderr, '', 'undefined receipt vars must produce zero cmd.exe redirection errors');
      assert.match(runUndef.stdout, /RECEIPT_GUARDS_OK=0/);

      const recAtt = path.join(fx.dir, 'probe_att.txt');
      const recHead = path.join(fx.dir, 'probe_head.txt');
      const runDef = await runCmdAsync('cmd.exe', ['/d', '/c', probeBat, 'checkout', 'head', pinA], {
        env: { ...cleanEnv, PC_WAITER_ATTEMPT_RECEIPT: recAtt, PC_WAITER_HEAD_RECEIPT: recHead },
        encoding: 'utf8',
        windowsHide: true,
        timeout: 30000,
      });
      assert.ifError(runDef.error);
      assert.equal(runDef.status, 0, runDef.stdout + runDef.stderr);
      assert.equal(runDef.stderr, '');
      assert.equal(fs.readFileSync(recAtt, 'utf8'), 'C:\\temp\\out_20261210_120000_98765\r\n');
      assert.equal(fs.readFileSync(recHead, 'utf8'), `${pinA} C:\\temp\\out_20261210_120000_98765\r\n`);
    }

    // ---- 4: Artoo PR #3547 R4: preserve finished done/ and failed/ receipts while a non-terminal owner still needs them ----
    const fxR4 = createFixture(tmpRoot, 'artoo-3547-r4-receipt-preserve');
    const localBatR4 = path.join(fxR4.vt, 'opus_r4_jobs', 'worker.bat');
    fs.mkdirSync(path.dirname(localBatR4), { recursive: true });
    fs.writeFileSync(localBatR4, '@echo off\r\necho r4\r\nexit /b 0\r\n', 'ascii');

    fxR4.updateState(s => {
      s.branches['neon/r4-fresh'] = pinA;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9501'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9505'] = { _error: 'simulated transient gh 503 for waiter A' };
      s.pulls['9506'] = { _error: 'simulated transient gh 503 for failed-receipt waiter A' };
      s.relayPushSha = relaySha;
      s.relayBranches['pc-out-r4-a'] = relaySha;
      s.relayBranches['pc-out-r4-afail'] = relaySha;
      s.relayBranches['pc-out-r4-adopted'] = relaySha;
    });

    // 4a: Two-waiter done/ receipt case (B registered BEFORE A):
    // Waiter A has defer_tail_relay=true in relaying with its finished receipt at queue/done/q_r4_shared.bat;
    // Waiter B is ready in waiting_deps with the exact same bat_name.
    const dirR4A = path.join(fxR4.vt, 'opus_r4_a');
    const outR4A = path.join(dirR4A, 'out_20261209_010000_1');
    fs.mkdirSync(outR4A, { recursive: true });
    fs.writeFileSync(path.join(dirR4A, '.waiter_attempt_w_r4_a_relay.txt'), outR4A + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirR4A, '.waiter_head_w_r4_a_relay.txt'), `${pinA} ${outR4A}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outR4A, 'done.txt'), 'done PASS\r\n', 'utf8');
    const doneR4Shared = path.join(fxR4.queueDir, 'done', 'q_r4_shared.bat');
    const doneR4SharedTxt = '@echo off\r\nset "PC_WAITER_ID=w_r4_a_relay"\r\nset "OJ_DEFER_RELAY=1"\r\nrem WAITER_A_RECEIPT_SENTINEL\r\nexit /b 0\r\n';
    fs.writeFileSync(doneR4Shared, doneR4SharedTxt, 'ascii');

    const spR4B = path.join(fxR4.dir, 'sp_r4_b.json');
    fs.writeFileSync(spR4B, JSON.stringify({
      id: 'w_r4_b_reuse',
      label: 'WR4BREUSE',
      state: 'waiting_deps',
      branch: 'neon/r4-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_shared.bat',
        job_dir: 'opus_r4_b',
        bat_source: 'direct',
        bat_local_path: 'opus_r4_jobs/worker.bat',
        defer_tail_relay: true,
      },
      relay: { enabled: true, tag: 'pc-out-r4-b', mode: 'results' },
    }), 'utf8');

    const spR4A = path.join(fxR4.dir, 'sp_r4_a.json');
    fs.writeFileSync(spR4A, JSON.stringify({
      id: 'w_r4_a_relay',
      label: 'WR4ARELAY',
      state: 'relaying',
      pin: pinA,
      pr_number: 9505,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_r4_shared.bat',
        job_dir: 'opus_r4_a',
        queued_utc: t0Iso,
        defer_tail_relay: true,
        deferred_tail_relay: true,
      },
      relay: { enabled: true, tag: 'pc-out-r4-a', mode: 'results' },
      look: { enabled: true, branch: 'neon/r4-a-look', brief: 'skipped once PR closes' },
      result: { attempt_dir: outR4A, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // 4b: Two-waiter failed/ receipt case (A registered BEFORE B):
    // Waiter A owns queue/failed/q_r4_failed_shared.bat in relaying; Waiter B wants the same bat_name.
    const dirR4AFail = path.join(fxR4.vt, 'opus_r4_afail');
    const outR4AFail = path.join(dirR4AFail, 'out_20261209_010500_1');
    fs.mkdirSync(outR4AFail, { recursive: true });
    fs.writeFileSync(path.join(dirR4AFail, '.waiter_attempt_w_r4_afail_relay.txt'), outR4AFail + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirR4AFail, '.waiter_head_w_r4_afail_relay.txt'), `${pinA} ${outR4AFail}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outR4AFail, 'done.txt'), 'done FAILED\r\n', 'utf8');
    const failedR4Shared = path.join(fxR4.queueDir, 'failed', 'q_r4_failed_shared.bat');
    const failedR4SharedTxt = '@echo off\r\nset "PC_WAITER_ID=w_r4_afail_relay"\r\nset "OJ_DEFER_RELAY=1"\r\nrem WAITER_A_FAILED_RECEIPT\r\nexit /b 1\r\n';
    fs.writeFileSync(failedR4Shared, failedR4SharedTxt, 'ascii');

    const spR4AFail = path.join(fxR4.dir, 'sp_r4_afail.json');
    fs.writeFileSync(spR4AFail, JSON.stringify({
      id: 'w_r4_afail_relay',
      label: 'WR4AFAIL',
      state: 'relaying',
      pin: pinA,
      pr_number: 9506,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_r4_failed_shared.bat',
        job_dir: 'opus_r4_afail',
        queued_utc: t0Iso,
        defer_tail_relay: true,
        deferred_tail_relay: true,
      },
      relay: { enabled: true, tag: 'pc-out-r4-afail', mode: 'results' },
      look: { enabled: true, pass_only: false, branch: 'neon/r4-afail-look', brief: 'skipped once PR closes' },
      result: { attempt_dir: outR4AFail, done_line: 'done FAILED', queue_failed: true },
    }), 'utf8');

    const spR4BFail = path.join(fxR4.dir, 'sp_r4_bfail.json');
    fs.writeFileSync(spR4BFail, JSON.stringify({
      id: 'w_r4_bfail_reuse',
      label: 'WR4BFAIL',
      state: 'waiting_deps',
      branch: 'neon/r4-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_failed_shared.bat',
        job_dir: 'opus_r4_bfail',
        bat_source: 'direct',
        bat_local_path: 'opus_r4_jobs/worker.bat',
      },
      relay: { enabled: true, tag: 'pc-out-r4-bfail', mode: 'results' },
    }), 'utf8');

    // 4c: Two-waiter unowned (adopted) done/ receipt case (no PC_WAITER_ID in bat; B registered BEFORE A):
    const dirR4Adopt = path.join(fxR4.vt, 'opus_r4_adopted');
    const outR4Adopt = path.join(dirR4Adopt, 'out_20261209_010700_1');
    fs.mkdirSync(outR4Adopt, { recursive: true });
    fs.writeFileSync(path.join(dirR4Adopt, '.waiter_attempt_w_r4_a_adopted.txt'), outR4Adopt + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirR4Adopt, '.waiter_head_w_r4_a_adopted.txt'), `${pinA} ${outR4Adopt}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outR4Adopt, 'done.txt'), 'done PASS\r\n', 'utf8');
    const doneR4Adopted = path.join(fxR4.queueDir, 'done', 'q_r4_adopted.bat');
    const doneR4AdoptedTxt = '@echo off\r\nrem manual adopted bat with no PC_WAITER_ID\r\nexit /b 0\r\n';
    fs.writeFileSync(doneR4Adopted, doneR4AdoptedTxt, 'ascii');

    const spR4BAdopt = path.join(fxR4.dir, 'sp_r4_b_adopted.json');
    fs.writeFileSync(spR4BAdopt, JSON.stringify({
      id: 'w_r4_b_adopted',
      label: 'WR4BADOPT',
      state: 'waiting_deps',
      branch: 'neon/r4-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_adopted.bat',
        job_dir: 'opus_r4_b_adopted',
        bat_source: 'direct',
        bat_local_path: 'opus_r4_jobs/worker.bat',
      },
      relay: { enabled: true, tag: 'pc-out-r4-b-adopted', mode: 'results' },
    }), 'utf8');

    const spR4AAdopt = path.join(fxR4.dir, 'sp_r4_a_adopted.json');
    fs.writeFileSync(spR4AAdopt, JSON.stringify({
      id: 'w_r4_a_adopted',
      label: 'WR4AADOPT',
      state: 'relaying',
      pin: pinA,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_r4_adopted.bat',
        job_dir: 'opus_r4_adopted',
        queued_utc: t0Iso,
        adopted_existing: true,
      },
      relay: { enabled: true, tag: 'pc-out-r4-adopted', mode: 'results' },
      result: { attempt_dir: outR4Adopt, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // 5a/5b: Unreadable finished done/ and failed/ receipts (evaluated in lockstep with 4a/4b/4c on fxR4!)
    const unrDoneRecPath = path.join(fxR4.queueDir, 'done', 'q_r4_unr_done.bat');
    const unrDoneRecTxt = '@echo off\r\nset "PC_WAITER_ID=w_old_absent_done"\r\nexit /b 0\r\n';
    fs.writeFileSync(unrDoneRecPath, unrDoneRecTxt, 'ascii');
    const unrFailRecPath = path.join(fxR4.queueDir, 'failed', 'q_r4_unr_failed.bat');
    const unrFailRecTxt = '@echo off\r\nset "PC_WAITER_ID=w_old_absent_fail"\r\nexit /b 1\r\n';
    fs.writeFileSync(unrFailRecPath, unrFailRecTxt, 'ascii');

    const spR4UnrDone = path.join(fxR4.dir, 'sp_r4_unr_done.json');
    fs.writeFileSync(spR4UnrDone, JSON.stringify({
      id: 'w_r4_unr_done_b',
      label: 'WR4UNRDONE',
      state: 'waiting_deps',
      branch: 'neon/r4-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_unr_done.bat',
        job_dir: 'opus_r4_unr_done_b',
        bat_source: 'direct',
        bat_local_path: 'opus_r4_jobs/worker.bat',
      },
      relay: { enabled: true, tag: 'pc-out-r4-unr-done', mode: 'results' },
    }), 'utf8');

    const spR4UnrFail = path.join(fxR4.dir, 'sp_r4_unr_fail.json');
    fs.writeFileSync(spR4UnrFail, JSON.stringify({
      id: 'w_r4_unr_fail_b',
      label: 'WR4UNRFAIL',
      state: 'waiting_deps',
      branch: 'neon/r4-fresh',
      pin: pinA,
      pr_number: 9501,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_unr_failed.bat',
        job_dir: 'opus_r4_unr_fail_b',
        bat_source: 'direct',
        bat_local_path: 'opus_r4_jobs/worker.bat',
      },
      relay: { enabled: true, tag: 'pc-out-r4-unr-fail', mode: 'results' },
    }), 'utf8');

    // Register 4a (B before A), 4b (A before B), 4c (B before A), plus 5a/5b (when non-root) in one batch
    const batch25cSpecs = [spR4B, spR4A, spR4AFail, spR4BFail, spR4BAdopt, spR4AAdopt];
    if (!isUnixRoot) batch25cSpecs.push(spR4UnrDone, spR4UnrFail);
    const addBatch25c = await fxR4.addSpecsBatch(batch25cSpecs, t0Iso);
    assert.equal(addBatch25c.status, 0, addBatch25c.out);

    let r4ById;
    let lockerProcR4 = null;
    const readyR4 = path.join(fxR4.dir, 'unr_fin_lock.ready');
    const releaseR4 = path.join(fxR4.dir, 'unr_fin_lock.release');
    try {
      if (!isUnixRoot) {
        if (IS_WIN) {
          const lockScriptR4 = path.join(fxR4.dir, 'hold_fin_locks.ps1');
          fs.writeFileSync(lockScriptR4, [
            'param([string]$P1, [string]$P2, [string]$Ready, [string]$Release)',
            '$h1 = [IO.File]::Open($P1, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)',
            '$h2 = [IO.File]::Open($P2, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)',
            'try {',
            "  [IO.File]::WriteAllText($Ready, 'LOCKED')",
            '  $deadline = [DateTime]::UtcNow.AddSeconds(180)',
            '  while (-not [IO.File]::Exists($Release) -and [DateTime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 25 }',
            '} finally {',
            '  $h2.Dispose()',
            '  $h1.Dispose()',
            '}',
          ].join('\r\n') + '\r\n', 'utf8');
          lockerProcR4 = spawn(PS_EXE, ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', lockScriptR4, unrDoneRecPath, unrFailRecPath, readyR4, releaseR4], {
            stdio: 'ignore',
            windowsHide: true,
          });
          const waitStart = Date.now();
          while (!fs.existsSync(readyR4)) {
            if (lockerProcR4.exitCode !== null) throw new Error(`finished-receipt locker exited prematurely with code ${lockerProcR4.exitCode}`);
            if (Date.now() - waitStart > 15000) throw new Error('timed out waiting for Windows FileShare.None finished-receipt lock helper');
            await new Promise(resolve => setTimeout(resolve, 25));
          }
        } else {
          fs.chmodSync(unrDoneRecPath, 0o000);
          fs.chmodSync(unrFailRecPath, 0o000);
        }
      }

      // DryRun check: pre-lock guard must NOT claim it would queue any bat whose finished receipt belongs to a relaying waiter
      const dryR4 = await fxR4.runWaiter(['-Once', '-DryRun', '-NowUtc', '2026-12-09T01:10:00Z']);
      assert.equal(dryR4.status, 0, dryR4.out);
      assert.equal(dryR4.stdout.includes('q_r4_shared.bat'), false, 'DryRun must hold q_r4_shared.bat while waiter A is relaying');
      assert.equal(dryR4.stdout.includes('q_r4_failed_shared.bat'), false, 'DryRun must hold q_r4_failed_shared.bat while waiter A is relaying');
      assert.equal(dryR4.stdout.includes('q_r4_adopted.bat'), false, 'DryRun must hold q_r4_adopted.bat while adopted waiter A is relaying');

      // Tick 1:
      // - 4a: B steps FIRST while A has not relayed yet -> B holds in waiting_deps, A's done/ receipt stays untouched;
      //       A steps SECOND -> relays successfully, holds in relaying on transient PR 9505 error.
      // - 4b: A steps FIRST -> relays failure, holds in relaying on transient PR 9506 error;
      //       B steps SECOND -> holds in waiting_deps, A's failed/ receipt stays untouched.
      // - 4c: B steps FIRST -> holds in waiting_deps on unowned adopted done/ receipt;
      //       A steps SECOND -> relays cleanly and finishes terminal done.
      // - 5a/5b: unreadable finished receipts hold both ready waiters cleanly with errors=0.
      const r4Tick1 = await fxR4.runWaiter(['-Once', '-NowUtc', '2026-12-09T01:15:00Z']);
      assert.equal(r4Tick1.status, 0, r4Tick1.out);
      assert.match(r4Tick1.stdout, /errors=0/);
      r4ById = new Map(fxR4.readRegistry().waiters.map(w => [w.id, w]));

      assert.equal(r4ById.get('w_r4_b_reuse').state, 'waiting_deps', '4a Tick 1: B must hold in waiting_deps while A is relaying');
      assert.equal(r4ById.get('w_r4_a_relay').state, 'relaying', '4a Tick 1: A must keep its intact receipt, relay, and stay in relaying');
      assert.equal(r4ById.get('w_r4_a_relay').result.relay_sha, relaySha, '4a Tick 1: A must relay cleanly instead of failing NOT relayed');
      assert.equal(fs.existsSync(path.join(fxR4.queueDir, 'q_r4_shared.bat')), false, '4a Tick 1: B must not write queue/q_r4_shared.bat while A is relaying');
      assert.equal(fs.readFileSync(doneR4Shared, 'utf8'), doneR4SharedTxt, '4a Tick 1: A done/ receipt must remain untouched');
      assert.equal(fs.readdirSync(path.join(fxR4.queueDir, 'done')).some(f => f.startsWith('q_r4_shared_old_')), false, '4a Tick 1: A done/ receipt must not be archived yet');

      assert.equal(r4ById.get('w_r4_afail_relay').state, 'relaying', '4b Tick 1: failed-receipt waiter A stays in relaying');
      assert.equal(r4ById.get('w_r4_bfail_reuse').state, 'waiting_deps', '4b Tick 1: B must hold while A owns failed/ receipt in relaying');
      assert.equal(fs.existsSync(path.join(fxR4.queueDir, 'q_r4_failed_shared.bat')), false);
      assert.equal(fs.readFileSync(failedR4Shared, 'utf8'), failedR4SharedTxt, '4b Tick 1: A failed/ receipt must remain untouched');

      assert.equal(r4ById.get('w_r4_b_adopted').state, 'waiting_deps', '4c Tick 1: B must hold while adopted waiter A is still relaying');
      assert.equal(r4ById.get('w_r4_a_adopted').state, 'done', '4c Tick 1: adopted waiter A keeps its unowned receipt and finishes done');
      assert.equal(r4ById.get('w_r4_a_adopted').result.relay_sha, relaySha);

      if (!isUnixRoot) {
        assert.equal(r4ById.get('w_r4_unr_done_b').state, 'waiting_deps', '5a: unreadable done/ receipt must hold ready waiter B in waiting_deps');
        assert.equal(r4ById.get('w_r4_unr_fail_b').state, 'waiting_deps', '5b: unreadable failed/ receipt must hold ready waiter B in waiting_deps');
        assert.equal(fs.existsSync(path.join(fxR4.queueDir, 'q_r4_unr_done.bat')), false, '5a: must not dispatch while done/ receipt is unreadable');
        assert.equal(fs.existsSync(path.join(fxR4.queueDir, 'q_r4_unr_failed.bat')), false, '5b: must not dispatch while failed/ receipt is unreadable');
        assert.equal(fs.existsSync(unrDoneRecPath), true, '5a: unreadable done/ receipt must remain at original path');
        assert.equal(fs.existsSync(unrFailRecPath), true, '5b: unreadable failed/ receipt must remain at original path');
      }

      // Tick 2: simulate transient relay ls-remote outage for A (4a) so A retries in relaying across another tick -> B STILL holds!
      // Meanwhile 4c's waiter A is now terminal done -> 4c's waiter B archives the old adopted receipt and dispatches cleanly!
      fxR4.updateState(s => {
        s.relayBranches['pc-out-r4-a'] = 'FATAL';
      });
      const r4Tick2 = await fxR4.runWaiter(['-Once', '-NowUtc', '2026-12-09T01:20:00Z']);
      assert.equal(r4Tick2.status, 0, r4Tick2.out);
      assert.match(r4Tick2.stdout, /errors=0/);
      r4ById = new Map(fxR4.readRegistry().waiters.map(w => [w.id, w]));

      assert.equal(r4ById.get('w_r4_b_reuse').state, 'waiting_deps', '4a Tick 2: B must still hold while A retries in relaying');
      assert.equal(r4ById.get('w_r4_a_relay').state, 'relaying', '4a Tick 2: A stays in relaying during transient ls-remote outage');
      assert.equal(fs.existsSync(path.join(fxR4.queueDir, 'q_r4_shared.bat')), false);
      assert.equal(fs.readFileSync(doneR4Shared, 'utf8'), doneR4SharedTxt, '4a Tick 2: A done/ receipt must still be untouched');

      assert.equal(r4ById.get('w_r4_b_adopted').state, 'queued', '4c Tick 2: once adopted waiter A reaches terminal done, B dispatches cleanly');
      assert.match(fs.readFileSync(path.join(fxR4.queueDir, 'q_r4_adopted.bat'), 'utf8'), /^set "PC_WAITER_ID=w_r4_b_adopted"\r?$/m);
      assert.equal(fs.readdirSync(path.join(fxR4.queueDir, 'done')).some(f => f.startsWith('q_r4_adopted_old_') && f.endsWith('.bat.txt')), true);

      // Tick 3: recover ls-remote and close PRs 9505/9506 so both 4a and 4b waiter As finish relaying and reach terminal state.
      // - 4a (B before A): B holds once more while A is still relaying at tick start; A completes terminal done.
      // - 4b (A before B): A completes terminal failed first, then B sees A terminal in the same tick, archives failed/ receipt, and dispatches!
      fxR4.updateState(s => {
        s.relayBranches['pc-out-r4-a'] = relaySha;
        s.pulls['9505'] = { state: 'closed', merged: false, merged_at: null };
        s.pulls['9506'] = { state: 'closed', merged: false, merged_at: null };
      });
      const r4Tick3 = await fxR4.runWaiter(['-Once', '-NowUtc', '2026-12-09T01:25:00Z']);
      assert.equal(r4Tick3.status, 0, r4Tick3.out);
      assert.match(r4Tick3.stdout, /errors=0/);
      r4ById = new Map(fxR4.readRegistry().waiters.map(w => [w.id, w]));

      assert.equal(r4ById.get('w_r4_a_relay').state, 'done', '4a Tick 3: A reaches terminal done with intact receipt');
      assert.equal(r4ById.get('w_r4_a_relay').result.relay_sha, relaySha);
      assert.equal(r4ById.get('w_r4_a_relay').result.look_skipped, true);
      assert.equal(r4ById.get('w_r4_b_reuse').state, 'waiting_deps', '4a Tick 3: B ran before A transitioned to done so B held cleanly');

      assert.equal(r4ById.get('w_r4_afail_relay').state, 'failed', '4b Tick 3: failed-receipt waiter A reaches terminal failed');
      assert.equal(r4ById.get('w_r4_bfail_reuse').state, 'queued', '4b Tick 3: once A reaches terminal failed, B archives failed/ receipt and dispatches');
      assert.match(fs.readFileSync(path.join(fxR4.queueDir, 'q_r4_failed_shared.bat'), 'utf8'), /^set "PC_WAITER_ID=w_r4_bfail_reuse"\r?$/m);
      const archivedFailFiles = fs.readdirSync(path.join(fxR4.queueDir, 'failed')).filter(f => f.startsWith('q_r4_failed_shared_old_') && f.endsWith('.bat.txt'));
      assert.equal(archivedFailFiles.length, 1, '4b Tick 3: A old failed/ receipt must be archived');
      assert.equal(fs.readFileSync(path.join(fxR4.queueDir, 'failed', archivedFailFiles[0]), 'utf8'), failedR4SharedTxt);
    } finally {
      if (!isUnixRoot) {
        if (IS_WIN) {
          try { fs.writeFileSync(releaseR4, 'RELEASE', 'utf8'); } catch {}
          if (lockerProcR4 && lockerProcR4.exitCode === null) {
            await new Promise(resolve => {
              const timer = setTimeout(() => { try { lockerProcR4.kill(); } catch {} resolve(); }, 5000);
              lockerProcR4.once('exit', () => { clearTimeout(timer); resolve(); });
            });
          }
        } else {
          try { fs.chmodSync(unrDoneRecPath, 0o644); } catch {}
          try { fs.chmodSync(unrFailRecPath, 0o644); } catch {}
        }
      }
    }

    // Tick 4: 4a waiter A is now terminal done -> B cleanly archives A's old done/ receipt and dispatches B!
    // Simultaneously 5a/5b finished receipts are readable again (owned by absent older waiters) -> both archive old receipts and dispatch cleanly!
    const r4Tick4 = await fxR4.runWaiter(['-Once', '-NowUtc', '2026-12-09T01:30:00Z']);
    assert.equal(r4Tick4.status, 0, r4Tick4.out);
    assert.match(r4Tick4.stdout, /errors=0/);
    r4ById = new Map(fxR4.readRegistry().waiters.map(w => [w.id, w]));

    assert.equal(r4ById.get('w_r4_b_reuse').state, 'queued', '4a Tick 4: once A is terminal done, B must archive A receipt and dispatch cleanly');
    const qR4SharedPath = path.join(fxR4.queueDir, 'q_r4_shared.bat');
    assert.equal(fs.existsSync(qR4SharedPath), true, '4a Tick 4: B wrapper must be written to queue/q_r4_shared.bat');
    const qR4SharedTxt = fs.readFileSync(qR4SharedPath, 'utf8');
    assert.match(qR4SharedTxt, /^set "PC_WAITER_ID=w_r4_b_reuse"\r?$/m);
    assert.match(qR4SharedTxt, /^set "OJ_DEFER_RELAY=1"\r?$/m);
    assert.equal(fs.existsSync(doneR4Shared), false, '4a Tick 4: original done/ path must be archived before B dispatches');
    const archivedDoneFiles = fs.readdirSync(path.join(fxR4.queueDir, 'done')).filter(f => f.startsWith('q_r4_shared_old_') && f.endsWith('.bat.txt'));
    assert.equal(archivedDoneFiles.length, 1, '4a Tick 4: A old done/ receipt must be archived');
    assert.equal(fs.readFileSync(path.join(fxR4.queueDir, 'done', archivedDoneFiles[0]), 'utf8'), doneR4SharedTxt, '4a Tick 4: archived receipt must preserve A original content');

    if (!isUnixRoot) {
      assert.equal(r4ById.get('w_r4_unr_done_b').state, 'queued', '5a: once done/ receipt is readable (absent owner), waiter B dispatches cleanly');
      assert.equal(r4ById.get('w_r4_unr_fail_b').state, 'queued', '5b: once failed/ receipt is readable (absent owner), waiter B dispatches cleanly');
      assert.match(fs.readFileSync(path.join(fxR4.queueDir, 'q_r4_unr_done.bat'), 'utf8'), /^set "PC_WAITER_ID=w_r4_unr_done_b"\r?$/m);
      assert.match(fs.readFileSync(path.join(fxR4.queueDir, 'q_r4_unr_failed.bat'), 'utf8'), /^set "PC_WAITER_ID=w_r4_unr_fail_b"\r?$/m);
      assert.equal(fs.readdirSync(path.join(fxR4.queueDir, 'done')).some(f => f.startsWith('q_r4_unr_done_old_') && f.endsWith('.bat.txt')), true);
      assert.equal(fs.readdirSync(path.join(fxR4.queueDir, 'failed')).some(f => f.startsWith('q_r4_unr_failed_old_') && f.endsWith('.bat.txt')), true);
    }

    // 4d: Under-lock race proof: done/ receipt + non-terminal relaying owner arrive AFTER pre-lock check while B is in git fetch ->
    // dispatch lock holds B cleanly, cleans up .tmp wrapper, creates ZERO launcher files, and leaves A's done/ receipt untouched!
    const fxR4Lock = createFixture(tmpRoot, 'artoo-3547-r4-under-lock');
    const fetchMarkerR4 = path.join(fxR4Lock.dir, 'r4_lock_fetch.marker');
    const fetchReleaseR4 = path.join(fxR4Lock.dir, 'r4_lock_fetch.release');
    fxR4Lock.updateState(s => {
      s.branches['neon/r4-lock'] = pinA;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9510'] = { state: 'open', merged: false, merged_at: null };
      s.repoCommits[pinA] = true;
      s.repoFiles[`${pinA}:tools/pc/jobs/R4_LOCK.bat`] = '@echo off\r\necho r4_lock\r\nexit /b 0\r\n';
      s.gitFetchMarkerFile = fetchMarkerR4;
      s.gitFetchReleaseFile = fetchReleaseR4;
      s.gitFetchMaxWaitMs = 45000;
    });
    const spR4LockB = path.join(fxR4Lock.dir, 'sp_r4_lock_b.json');
    fs.writeFileSync(spR4LockB, JSON.stringify({
      id: 'w_r4_lock_b',
      label: 'WR4LOCKB',
      state: 'waiting_deps',
      branch: 'neon/r4-lock',
      pin: pinA,
      pr_number: 9510,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_r4_lock_shared.bat',
        job_dir: 'opus_r4_lock_b',
        bat_source: 'repo',
        bat_repo_path: 'tools/pc/jobs/R4_LOCK.bat',
      },
      relay: { enabled: true, tag: 'pc-out-r4-lock-b', mode: 'results' },
    }), 'utf8');
    assert.equal((await fxR4Lock.addSpecsBatch([spR4LockB], t0Iso)).status, 0);

    const psLockArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) psLockArgs.push('-ExecutionPolicy', 'Bypass');
    psLockArgs.push('-File', WAITER_PS1, '-PcRoot', fxR4Lock.vt, '-Once', '-NowUtc', '2026-12-09T01:32:00Z');
    const sepR4 = IS_WIN ? ';' : ':';
    const envR4Lock = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_FAKE_FREE_GB: '100',
      FAKE_SHIM_STATE: fxR4Lock.statePath,
      PC_WAITER_GIT_EXE: fxR4Lock.gitShim,
      PC_WAITER_GH_EXE: fxR4Lock.ghShim,
      PATH: path.dirname(fxR4Lock.ghShim) + sepR4 + (process.env.PATH || ''),
    };
    const lockChild = spawn(PS_EXE, psLockArgs, { cwd: fxR4Lock.dir, env: envR4Lock, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let lockChildOut = '';
    lockChild.stdout.on('data', b => { lockChildOut += b; });
    lockChild.stderr.on('data', b => { lockChildOut += b; });
    const lockClosePromise = new Promise(resolve => {
      lockChild.on('close', code => resolve(code));
      lockChild.on('error', err => resolve('ERR:' + err.message));
    });
    const doneR4LockPath = path.join(fxR4Lock.queueDir, 'done', 'q_r4_lock_shared.bat');
    const doneR4LockTxt = '@echo off\r\nset "PC_WAITER_ID=w_r4_lock_a"\r\nset "OJ_DEFER_RELAY=1"\r\nrem UNDER_LOCK_SENTINEL\r\nexit /b 0\r\n';
    try {
      const wStart = Date.now();
      while (!fs.existsSync(fetchMarkerR4) && lockChild.exitCode === null && Date.now() - wStart < 30000) {
        await new Promise(r => setTimeout(r, 25));
      }
      assert.equal(fs.existsSync(fetchMarkerR4), true, '4d: git fetch preflight must have started after pre-lock check: ' + lockChildOut);
      // Materialize Waiter A's finished receipt and register Waiter A in relaying while B is mid-fetch!
      fs.writeFileSync(doneR4LockPath, doneR4LockTxt, 'ascii');
      const spR4LockA = path.join(fxR4Lock.dir, 'sp_r4_lock_a.json');
      fs.writeFileSync(spR4LockA, JSON.stringify({
        id: 'w_r4_lock_a',
        label: 'WR4LOCKA',
        state: 'relaying',
        pin: pinA,
        created_utc: t0Iso,
        queue: { bat_name: 'q_r4_lock_shared.bat', job_dir: 'opus_r4_lock_a', queued_utc: t0Iso, defer_tail_relay: true, deferred_tail_relay: true },
        relay: { enabled: true, tag: 'pc-out-r4-lock-a', mode: 'results' },
      }), 'utf8');
      assert.equal((await fxR4Lock.runWaiter(['-Add', '-SpecFile', spR4LockA, '-NowUtc', t0Iso])).status, 0);
    } finally {
      fs.writeFileSync(fetchReleaseR4, 'release\n', 'utf8');
    }
    const lockExit = await Promise.race([lockClosePromise, new Promise(r => setTimeout(() => r('TIMEOUT'), 45000))]);
    if (lockExit === 'TIMEOUT') { lockChild.kill('SIGKILL'); assert.fail('4d under-lock child timed out'); }
    assert.equal(lockExit, 0, lockChildOut);
    assert.match(lockChildOut, /errors=0/);
    const lockBState = fxR4Lock.readRegistry().waiters.find(w => w.id === 'w_r4_lock_b');
    assert.equal(lockBState.state, 'waiting_deps', '4d: under-lock guard must hold B in waiting_deps when A finished receipt arrived mid-fetch');
    assert.equal(fs.existsSync(path.join(fxR4Lock.queueDir, 'q_r4_lock_shared.bat')), false, '4d: B must not expose queue bat when held under lock');
    assert.equal(fs.readdirSync(fxR4Lock.queueDir).some(f => f.includes('.tmp.')), false, '4d: staged .tmp wrapper must be cleaned up on under-lock hold');
    assert.equal(fs.existsSync(path.join(fxR4Lock.vt, 'opus_r4_lock_b')), false, '4d: under-lock hold must write ZERO launcher files');
    assert.equal(fs.readFileSync(doneR4LockPath, 'utf8'), doneR4LockTxt, '4d: A done/ receipt must stay untouched under dispatch lock');
    const lockLogTxt = fs.readFileSync(path.join(fxR4Lock.board, 'waiter_loop.log'), 'utf8');
    assert.match(lockLogTxt, /holding dispatch under lock for q_r4_lock_shared\.bat/);
  }, 16);

  // ------------------------------------------------------------------ 26. Artoo + Codex Sol R3 #1-#4: lock-bound legacy adoption, receipt consumption guard, atomic File.Replace, pending->running probe order, single-line escaped CLI errors
  check('Artoo + Codex Sol R3 #1-#4: exclusive lock-bound legacy adoption, receipt guard, atomic File.Replace, pending->running probe order, and single-line escaped CLI errors', async () => {
    const t0Iso = '2026-12-10T01:00:00Z';
    const pinA = 'a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6a6';
    const pinB = 'b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6b6';
    const relayShaA = 'c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6c6';
    const relayShaB = 'd6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6d6';

    // ---- 1a + 1b + 1c + 1e: Shared fixture lockstep (exclusive lock-bound adoption, untagged done/failed ownership across queued/collecting/relaying, and inverse adopted_existing=true ownership vs non-adopting relaying waiters) ----
    const fx1 = createFixture(tmpRoot, 'r3-lock-adopt');
    const jobsDir1 = path.join(fx1.vt, 'opus_r3l_jobs');
    fs.mkdirSync(jobsDir1, { recursive: true });
    fs.writeFileSync(path.join(jobsDir1, 'worker.bat'), '@echo off\r\necho worker\r\nexit /b 0\r\n', 'ascii');
    const jobsDir1e = path.join(fx1.vt, 'opus_r4inv_jobs');
    fs.mkdirSync(jobsDir1e, { recursive: true });
    fs.writeFileSync(path.join(jobsDir1e, 'worker.bat'), '@echo off\r\necho worker\r\nexit /b 0\r\n', 'ascii');
    fx1.updateState(s => {
      s.branches['neon/r3l-a'] = pinA;
      s.branches['neon/r3l-b'] = pinB;
      s.branches['neon/r4inv-a'] = pinA;
      s.branches['neon/r4inv-b'] = pinB;
      s.checkRuns[pinA] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.checkRuns[pinB] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9600'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9601'] = { _error: 'simulated transient gh 503 for relaying waiter A' };
      s.pulls['9620'] = { state: 'open', merged: false, merged_at: null };
      s.pulls['9621'] = { _error: 'simulated transient gh 503 for adopting waiter A1 optional look' };
      s.t3Status = 'running';
      s.t3ActiveRunId = 'run_active_1f';
      s.relayPushSha = relayShaA;
      s.relayBranches['pc-out-r3l-codex1-a'] = relayShaA;
      s.relayBranches['pc-out-r3l-codex1-b'] = relayShaB;
      s.relayBranches['pc-out-r3l-cons-a'] = relayShaA;
      s.relayBranches['pc-out-inv-a1'] = relayShaA;
      s.relayBranches['pc-out-inv-a2'] = relayShaA;
      s.relayBranches['pc-out-inv-a3'] = relayShaA;
      s.relayBranches['pc-out-inv-a5'] = relayShaA;
      s.relayBranches['pc-out-inv-a6'] = relayShaA;
      s.relayBranches['pc-out-inv-a7'] = relayShaA;
      s.relayBranches['pc-out-inv-a8'] = relayShaA;
      s.relayBranches['pc-out-inv-b1'] = relayShaB;
      s.relayBranches['pc-out-inv-b2'] = relayShaB;
      s.relayBranches['pc-out-inv-b3'] = relayShaB;
      s.relayBranches['pc-out-inv-b4'] = relayShaB;
      s.relayBranches['pc-out-inv-b5'] = relayShaB;
      s.relayBranches['pc-out-inv-b6'] = relayShaB;
      s.relayBranches['pc-out-inv-c7'] = relayShaB;
      s.relayBranches['pc-out-inv-c8'] = relayShaB;
    });

    const pendLegacyPath = path.join(fx1.queueDir, 'q_leg_pend.bat');
    const pendLegacyTxt = '@echo off\r\nrem legacy unowned pending bat\r\nexit /b 0\r\n';
    fs.writeFileSync(pendLegacyPath, pendLegacyTxt, 'ascii');

    const runLegacyPath = path.join(fx1.queueDir, 'running', 'q_leg_run.bat');
    const runLegacyTxt = '@echo off\r\nrem legacy unowned running bat\r\nexit /b 0\r\n';
    fs.writeFileSync(runLegacyPath, runLegacyTxt, 'ascii');

    const mkReadySpec = (id, label, branch, pin, batName, jobDir, tag) => {
      const sp = path.join(fx1.dir, `sp_${id}.json`);
      fs.writeFileSync(sp, JSON.stringify({
        id,
        label,
        state: 'waiting_deps',
        branch,
        pin,
        pr_number: 9600,
        created_utc: t0Iso,
        ttl_hours: 24,
        deps: { min_free_gb: 0 },
        queue: {
          bat_name: batName,
          job_dir: jobDir,
          bat_source: 'direct',
          bat_local_path: 'opus_r3l_jobs/worker.bat',
        },
        relay: { enabled: true, tag, mode: 'results' },
      }), 'utf8');
      return sp;
    };

    const spPendA = mkReadySpec('w_leg_pend_a', 'WLEGPENDA', 'neon/r3l-a', pinA, 'q_leg_pend.bat', 'opus_leg_pend_a', 'pc-out-leg-pa');
    const spPendB = mkReadySpec('w_leg_pend_b', 'WLEGPENDB', 'neon/r3l-b', pinB, 'q_leg_pend.bat', 'opus_leg_pend_b', 'pc-out-leg-pb');
    const spRunA = mkReadySpec('w_leg_run_a', 'WLEGRUNA', 'neon/r3l-a', pinA, 'q_leg_run.bat', 'opus_leg_run_a', 'pc-out-leg-ra');
    const spRunB = mkReadySpec('w_leg_run_b', 'WLEGRUNB', 'neon/r3l-b', pinB, 'q_leg_run.bat', 'opus_leg_run_b', 'pc-out-leg-rb');

    // ---- 1b: Codex sol #1 exact repro: untagged running bat + untagged done/ receipt while A is relaying ----
    const dirCodexA = path.join(fx1.vt, 'opus_codex1_a');
    const outCodexA = path.join(dirCodexA, 'out_20261210_010500_1');
    fs.mkdirSync(outCodexA, { recursive: true });
    fs.writeFileSync(path.join(dirCodexA, '.waiter_attempt_w_codex1_a.txt'), outCodexA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirCodexA, '.waiter_head_w_codex1_a.txt'), `${pinA} ${outCodexA}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outCodexA, 'done.txt'), 'done PASS\r\n', 'utf8');

    const codexDonePath = path.join(fx1.queueDir, 'done', 'q_codex1_shared.bat');
    const codexDoneTxt = '@echo off\r\nrem untagged done receipt owned by relaying waiter A\r\nexit /b 0\r\n';
    fs.writeFileSync(codexDonePath, codexDoneTxt, 'ascii');
    const codexRunPath = path.join(fx1.queueDir, 'running', 'q_codex1_shared.bat');
    const codexRunTxt = '@echo off\r\nrem untagged running bat still executing\r\nexit /b 0\r\n';
    fs.writeFileSync(codexRunPath, codexRunTxt, 'ascii');

    // Register B BEFORE A so B steps first while A is still relaying!
    const spCodexB = mkReadySpec('w_codex1_b', 'WCODEX1B', 'neon/r3l-b', pinB, 'q_codex1_shared.bat', 'opus_codex1_b', 'pc-out-r3l-codex1-b');
    const spCodexA = path.join(fx1.dir, 'sp_codex1_a.json');
    fs.writeFileSync(spCodexA, JSON.stringify({
      id: 'w_codex1_a',
      label: 'WCODEX1A',
      state: 'relaying',
      pin: pinA,
      pr_number: 9601,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_codex1_shared.bat',
        job_dir: 'opus_codex1_a',
        queued_utc: t0Iso,
        adopted_existing: true,
      },
      relay: { enabled: true, tag: 'pc-out-r3l-codex1-a', mode: 'results' },
      look: { enabled: true, pass_only: true, branch: 'neon/codex1-a-look', brief: 'skipped once PR closes' },
      result: { attempt_dir: outCodexA, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // ---- 1c: Defense-in-depth receipt consumption guard: B pre-seeded in queued (adopted_existing) cannot consume A's untagged done/ receipt while A is relaying ----
    const dirConsA = path.join(fx1.vt, 'opus_cons_a');
    const outConsA = path.join(dirConsA, 'out_20261210_010600_1');
    fs.mkdirSync(outConsA, { recursive: true });
    fs.writeFileSync(path.join(dirConsA, '.waiter_attempt_w_cons_a.txt'), outConsA + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirConsA, '.waiter_head_w_cons_a.txt'), `${pinA} ${outConsA}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outConsA, 'done.txt'), 'done PASS\r\n', 'utf8');
    const consDonePath = path.join(fx1.queueDir, 'done', 'q_cons_shared.bat');
    fs.writeFileSync(consDonePath, '@echo off\r\nrem untagged done receipt for cons A\r\nexit /b 0\r\n', 'ascii');

    const spConsB = path.join(fx1.dir, 'sp_cons_b.json');
    fs.writeFileSync(spConsB, JSON.stringify({
      id: 'w_cons_b',
      label: 'WCONSB',
      state: 'queued',
      pin: pinB,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_cons_shared.bat',
        job_dir: 'opus_cons_b',
        queued_utc: '2026-12-10T01:05:00Z',
        adopted_existing: true,
      },
      relay: { enabled: true, tag: 'pc-out-r3l-cons-b', mode: 'results' },
    }), 'utf8');
    const spConsA = path.join(fx1.dir, 'sp_cons_a.json');
    fs.writeFileSync(spConsA, JSON.stringify({
      id: 'w_cons_a',
      label: 'WCONSA',
      state: 'relaying',
      pin: pinA,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_cons_shared.bat',
        job_dir: 'opus_cons_a',
        queued_utc: t0Iso,
        adopted_existing: true,
      },
      relay: { enabled: true, tag: 'pc-out-r3l-cons-a', mode: 'results' },
      result: { attempt_dir: outConsA, done_line: 'done PASS', queue_failed: false },
    }), 'utf8');

    // ---- 1e setup (Codex sol R4 inverse case, stepped in lockstep on fx1 with disjoint bat_names/job_dirs/PRs):
    // persisted adopted_existing=true owns untagged done/ and failed/ receipts across queued, collecting, and relaying against non-adopting relaying waiters ----
    const mkBoundAttempt1e = (jobDirRel, waiterId, shaVal, doneText) => {
      const jd = path.join(fx1.vt, jobDirRel);
      const outDir = path.join(jd, `out_20261210_011200_${waiterId}`);
      fs.mkdirSync(outDir, { recursive: true });
      fs.writeFileSync(path.join(jd, `.waiter_attempt_${waiterId}.txt`), outDir + '\r\n', 'utf8');
      fs.writeFileSync(path.join(jd, `.waiter_head_${waiterId}.txt`), `${shaVal} ${outDir}\r\n`, 'utf8');
      fs.writeFileSync(path.join(outDir, 'done.txt'), `${doneText}\r\n`, 'utf8');
      return outDir;
    };

    const inv1Run = path.join(fx1.queueDir, 'running', 'q_inv_1.bat');
    const inv1Done = path.join(fx1.queueDir, 'done', 'q_inv_1.bat');
    fs.writeFileSync(inv1Run, '@echo off\r\nrem untagged running bat for A1\r\nexit /b 0\r\n', 'ascii');

    const inv3Run = path.join(fx1.queueDir, 'running', 'q_inv_3.bat');
    const inv3Done = path.join(fx1.queueDir, 'done', 'q_inv_3.bat');
    fs.writeFileSync(inv3Run, '@echo off\r\nrem untagged running bat for A3\r\nexit /b 0\r\n', 'ascii');

    const inv4Run = path.join(fx1.queueDir, 'running', 'q_inv_4.bat');
    const inv4Fail = path.join(fx1.queueDir, 'failed', 'q_inv_4.bat');
    fs.writeFileSync(inv4Run, '@echo off\r\nrem untagged running bat for A4 failed receipt\r\nexit /b 1\r\n', 'ascii');

    const inv5Run = path.join(fx1.queueDir, 'running', 'q_inv_5.bat');
    const inv5Done = path.join(fx1.queueDir, 'done', 'q_inv_5.bat');
    fs.writeFileSync(inv5Run, '@echo off\r\nrem untagged running bat for A5 looking->expired\r\nexit /b 0\r\n', 'ascii');

    const inv6Run = path.join(fx1.queueDir, 'running', 'q_inv_6.bat');
    const inv6Done = path.join(fx1.queueDir, 'done', 'q_inv_6.bat');
    fs.writeFileSync(inv6Run, '@echo off\r\nrem untagged running bat for A6 looking->cancelled\r\nexit /b 0\r\n', 'ascii');

    const inv7Run = path.join(fx1.queueDir, 'running', 'q_inv_7.bat');
    const inv7Done = path.join(fx1.queueDir, 'done', 'q_inv_7.bat');
    fs.writeFileSync(inv7Run, '@echo off\r\nrem untagged running bat for A7 looking->expired later adopter\r\nexit /b 0\r\n', 'ascii');

    const inv8Run = path.join(fx1.queueDir, 'running', 'q_inv_8.bat');
    const inv8Done = path.join(fx1.queueDir, 'done', 'q_inv_8.bat');
    fs.writeFileSync(inv8Run, '@echo off\r\nrem untagged running bat for A8 looking->cancelled later adopter\r\nexit /b 0\r\n', 'ascii');

    const mkInvAdoptSpec = (id, label, batName, jobDir, prNum, relayObj, lookObj) => {
      const sp = path.join(fx1.dir, `sp_${id}.json`);
      const body = {
        id,
        label,
        state: 'waiting_deps',
        branch: 'neon/r4inv-a',
        pin: pinA,
        pr_number: prNum,
        created_utc: t0Iso,
        ttl_hours: 24,
        deps: { min_free_gb: 0 },
        queue: {
          bat_name: batName,
          job_dir: jobDir,
          bat_source: 'direct',
          bat_local_path: 'opus_r4inv_jobs/worker.bat',
        },
        relay: relayObj,
      };
      if (lookObj) body.look = lookObj;
      fs.writeFileSync(sp, JSON.stringify(body), 'utf8');
      return sp;
    };

    const spInvA1 = mkInvAdoptSpec(
      'w_inv_a1', 'WINVA1', 'q_inv_1.bat', 'opus_inv_a1', 9620,
      { enabled: true, tag: 'pc-out-inv-a1', mode: 'results' },
      { enabled: true, pass_only: true, branch: 'neon/inv-a1-look', brief: 'held on 503 then skipped when PR closes' }
    );
    const spInvA3 = mkInvAdoptSpec(
      'w_inv_a3', 'WINVA3', 'q_inv_3.bat', 'opus_inv_a3', 9620,
      { enabled: true, tag: 'pc-out-inv-a3', mode: 'results' },
      null
    );
    const spInvA4 = mkInvAdoptSpec(
      'w_inv_a4', 'WINVA4', 'q_inv_4.bat', 'opus_inv_a4', 9620,
      { enabled: false },
      null
    );
    const spInvA5 = mkInvAdoptSpec(
      'w_inv_a5', 'WINVA5', 'q_inv_5.bat', 'opus_inv_a5', 9620,
      { enabled: true, tag: 'pc-out-inv-a5', mode: 'results' },
      { enabled: true, pass_only: true, branch: 'neon/inv-a5-look', brief: 'expires via look_ttl_hours', look_ttl_hours: 0.05 }
    );
    const spInvA6 = mkInvAdoptSpec(
      'w_inv_a6', 'WINVA6', 'q_inv_6.bat', 'opus_inv_a6', 9620,
      { enabled: true, tag: 'pc-out-inv-a6', mode: 'results' },
      { enabled: true, pass_only: true, branch: 'neon/inv-a6-look', brief: 'cancelled by operator while looking', look_ttl_hours: 4 }
    );
    const spInvA7 = mkInvAdoptSpec(
      'w_inv_a7', 'WINVA7', 'q_inv_7.bat', 'opus_inv_a7', 9620,
      { enabled: true, tag: 'pc-out-inv-a7', mode: 'results' },
      { enabled: true, pass_only: true, branch: 'neon/inv-a7-look', brief: 'expires via look_ttl_hours before later adopter', look_ttl_hours: 0.05 }
    );
    const spInvA8 = mkInvAdoptSpec(
      'w_inv_a8', 'WINVA8', 'q_inv_8.bat', 'opus_inv_a8', 9620,
      { enabled: true, tag: 'pc-out-inv-a8', mode: 'results' },
      { enabled: true, pass_only: true, branch: 'neon/inv-a8-look', brief: 'cancelled while looking before later adopter', look_ttl_hours: 4 }
    );

    const addBatch26 = await fx1.addSpecsBatch([spPendA, spPendB, spRunA, spRunB, spCodexB, spCodexA, spConsB, spConsA, spInvA1, spInvA3, spInvA4, spInvA5, spInvA6, spInvA7, spInvA8], t0Iso);
    assert.equal(addBatch26.status, 0, addBatch26.out);

    // Tick 1:
    // - 1a: only w_leg_pend_a adopts pending bat and only w_leg_run_a adopts running bat; both B waiters stay in waiting_deps.
    // - 1b: w_codex1_b holds in waiting_deps (does NOT adopt running bat while A owns done/ receipt in relaying); A relays cleanly.
    // - 1c: w_cons_b (queued) holds without stealing A's untagged done/ receipt; A finishes terminal done.
    // - 1e Tick 0: A1, A3, and A4 lock-adopt their running untagged bats -> queued + adopted_existing=true persisted under lock.
    const t1 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:10:00Z']);
    assert.equal(t1.status, 0, t1.out);
    assert.match(t1.stdout, /errors=0/);
    let m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));

    assert.equal(m1.get('w_leg_pend_a').state, 'queued', '1a pending: first waiter adopts unowned pending bat under lock');
    assert.equal(m1.get('w_leg_pend_a').queue.adopted_existing, true);
    assert.equal(m1.get('w_leg_pend_b').state, 'waiting_deps', '1a pending: second waiter MUST hold in waiting_deps and never double-adopt');
    assert.equal(m1.get('w_leg_pend_b').queue.adopted_existing, false);
    assert.equal(fs.readFileSync(pendLegacyPath, 'utf8'), pendLegacyTxt, '1a pending: legacy bat must stay untouched');

    assert.equal(m1.get('w_leg_run_a').state, 'queued', '1a running: first waiter adopts unowned running bat under lock');
    assert.equal(m1.get('w_leg_run_a').queue.adopted_existing, true);
    assert.equal(m1.get('w_leg_run_b').state, 'waiting_deps', '1a running: second waiter MUST hold in waiting_deps and never double-adopt');
    assert.equal(m1.get('w_leg_run_b').queue.adopted_existing, false);
    assert.equal(fs.readFileSync(runLegacyPath, 'utf8'), runLegacyTxt, '1a running: legacy bat must stay untouched');

    assert.equal(m1.get('w_codex1_b').state, 'waiting_deps', '1b Tick 1: B must NOT adopt running untagged bat while A is relaying done/ receipt');
    assert.equal(m1.get('w_codex1_b').queue.adopted_existing, false);
    assert.equal(m1.get('w_codex1_a').state, 'relaying', '1b Tick 1: A keeps its done/ receipt, relays, and stays in relaying on transient PR 503');
    assert.equal(m1.get('w_codex1_a').result.relay_sha, relayShaA);
    assert.equal(fs.readFileSync(codexDonePath, 'utf8'), codexDoneTxt);
    assert.equal(fs.readFileSync(codexRunPath, 'utf8'), codexRunTxt);

    assert.equal(m1.get('w_cons_b').state, 'queued', '1c Tick 1: queued B must hold and NOT consume/fail on A untagged done/ receipt while A is relaying');
    assert.equal(m1.get('w_cons_a').state, 'done', '1c Tick 1: relaying A finishes cleanly to terminal done');
    assert.equal(m1.get('w_cons_a').result.relay_sha, relayShaA);

    for (const aid of ['w_inv_a1', 'w_inv_a3', 'w_inv_a4', 'w_inv_a5', 'w_inv_a6', 'w_inv_a7', 'w_inv_a8']) {
      assert.equal(m1.get(aid).state, 'queued', `1e Tick 0: ${aid} must lock-adopt running bat into queued`);
      assert.equal(m1.get(aid).queue.adopted_existing, true, `1e Tick 0: ${aid} must persist adopted_existing=true`);
    }

    // Prepare 1e/1f/1g Tick 1 on fx1: switch A1's PR to 9621 (transient 503), write bound attempts for A1..A8, B1..B6, and C7..C8,
    // batch-register non-adopting B1/B3/B4/B5/B6 + reverse-order B2 (before collecting A2, even with crafted phase_claimed='relaying'!),
    // and move A1/A3/A4/A5/A6/A7/A8 running bats into done/ and failed/ (all untagged!).
    const reg1Obj = fx1.readRegistry();
    reg1Obj.waiters.find(w => w.id === 'w_inv_a1').pr_number = 9621;
    fs.writeFileSync(path.join(fx1.board, 'waiters.json'), JSON.stringify(reg1Obj, null, 2) + '\r\n', 'utf8');

    mkBoundAttempt1e('opus_inv_a1', 'w_inv_a1', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a2', 'w_inv_a2', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a3', 'w_inv_a3', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a4', 'w_inv_a4', pinA, 'done FAILED');
    mkBoundAttempt1e('opus_inv_a5', 'w_inv_a5', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a6', 'w_inv_a6', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a7', 'w_inv_a7', pinA, 'done PASS');
    mkBoundAttempt1e('opus_inv_a8', 'w_inv_a8', pinA, 'done PASS');

    const outInvB1 = mkBoundAttempt1e('opus_inv_b1', 'w_inv_b1', pinB, 'done PASS');
    const outInvB2 = mkBoundAttempt1e('opus_inv_b2', 'w_inv_b2', pinB, 'done PASS');
    const outInvB3 = mkBoundAttempt1e('opus_inv_b3', 'w_inv_b3', pinB, 'done PASS');
    const outInvB4 = mkBoundAttempt1e('opus_inv_b4', 'w_inv_b4', pinB, 'done PASS');
    const outInvB5 = mkBoundAttempt1e('opus_inv_b5', 'w_inv_b5', pinB, 'done PASS');
    const outInvB6 = mkBoundAttempt1e('opus_inv_b6', 'w_inv_b6', pinB, 'done PASS');
    mkBoundAttempt1e('opus_inv_c7', 'w_inv_c7', pinB, 'done PASS');
    mkBoundAttempt1e('opus_inv_c8', 'w_inv_c8', pinB, 'done PASS');

    const mkDirectRelayingSpec1e = (id, label, batName, jobDir, outDir, tag, extraFields) => {
      const sp = path.join(fx1.dir, `sp_${id}.json`);
      fs.writeFileSync(sp, JSON.stringify({
        id,
        label,
        state: 'relaying',
        pin: pinB,
        created_utc: t0Iso,
        ttl_hours: 24,
        queue: {
          bat_name: batName,
          job_dir: jobDir,
          queued_utc: t0Iso,
          adopted_existing: false,
        },
        relay: { enabled: true, tag, mode: 'results' },
        result: { attempt_dir: outDir, done_line: 'done PASS', queue_failed: false },
        ...(extraFields || {}),
      }), 'utf8');
      return sp;
    };

    const spInvB1 = mkDirectRelayingSpec1e('w_inv_b1', 'WINVB1', 'q_inv_1.bat', 'opus_inv_b1', outInvB1, 'pc-out-inv-b1');
    const spInvB3 = mkDirectRelayingSpec1e('w_inv_b3', 'WINVB3', 'q_inv_3.bat', 'opus_inv_b3', outInvB3, 'pc-out-inv-b3');
    const spInvB4 = mkDirectRelayingSpec1e('w_inv_b4', 'WINVB4', 'q_inv_4.bat', 'opus_inv_b4', outInvB4, 'pc-out-inv-b4');
    const spInvB5 = mkDirectRelayingSpec1e('w_inv_b5', 'WINVB5', 'q_inv_5.bat', 'opus_inv_b5', outInvB5, 'pc-out-inv-b5');
    const spInvB6 = mkDirectRelayingSpec1e('w_inv_b6', 'WINVB6', 'q_inv_6.bat', 'opus_inv_b6', outInvB6, 'pc-out-inv-b6');

    const inv2Done = path.join(fx1.queueDir, 'done', 'q_inv_2.bat');
    fs.writeFileSync(inv2Done, '@echo off\r\nrem untagged done receipt for collecting waiter A2\r\nexit /b 0\r\n', 'ascii');
    const spInvB2 = mkDirectRelayingSpec1e('w_inv_b2', 'WINVB2', 'q_inv_2.bat', 'opus_inv_b2', outInvB2, 'pc-out-inv-b2', {
      phase_claimed: 'relaying',
    });
    const spInvA2 = path.join(fx1.dir, 'sp_w_inv_a2.json');
    fs.writeFileSync(spInvA2, JSON.stringify({
      id: 'w_inv_a2',
      label: 'WINVA2',
      state: 'collecting',
      pin: pinA,
      stale_reason: 'pr_closed',
      stale_detail: 'PR closed mid-bake',
      result_collect_only: true,
      skip_look: true,
      created_utc: t0Iso,
      ttl_hours: 24,
      queue: {
        bat_name: 'q_inv_2.bat',
        job_dir: 'opus_inv_a2',
        queued_utc: '2026-12-10T01:10:00Z',
        adopted_existing: true,
      },
      relay: { enabled: true, tag: 'pc-out-inv-a2', mode: 'results' },
      look: { enabled: true, pass_only: true, branch: 'neon/inv-a2-look', brief: 'skipped in collecting' },
    }), 'utf8');

    const addBatch1eRelay = await fx1.addSpecsBatch([spInvB1, spInvB3, spInvB4, spInvB5, spInvB6, spInvB2, spInvA2], t0Iso);
    assert.equal(addBatch1eRelay.status, 0, addBatch1eRelay.out);

    fs.renameSync(inv1Run, inv1Done);
    fs.renameSync(inv3Run, inv3Done);
    fs.renameSync(inv4Run, inv4Fail);
    fs.renameSync(inv5Run, inv5Done);
    fs.renameSync(inv6Run, inv6Done);
    fs.renameSync(inv7Run, inv7Done);
    fs.renameSync(inv8Run, inv8Done);

    // Tick 2:
    // - 1a/1b: close PR 9601 so w_codex1_a finishes terminal done; B waiters for 1a STILL hold while live bats remain.
    // - 1e Tick 1:
    //   * Pair 1 (A1 queued adopted vs B1 relaying non-adopting): A1 advances queued -> relaying (holds on PR 9621 503); B1 holds in relaying without consuming A1's receipt!
    //   * Pair 2 (B2 relaying non-adopting BEFORE A2 collecting adopted): B2 runs first and holds; A2 advances collecting -> relaying -> done without deadlock!
    //   * Pair 3 (A3 queued adopted BEFORE B3 relaying non-adopting, straight-to-done in one tick): A3 finishes done; B3 STILL holds in relaying and does NOT steal A3's consumed receipt in the same tick!
    //   * Pair 4 (A4 queued adopted vs B4 relaying non-adopting on untagged failed/ receipt): A4 consumes failed/ receipt -> terminal failed; B4 holds in relaying!
    fx1.updateState(s => {
      s.pulls['9601'] = { state: 'closed', merged: false, merged_at: null };
    });
    const t2 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:15:00Z']);
    assert.equal(t2.status, 0, t2.out);
    assert.match(t2.stdout, /errors=0/);
    m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(m1.get('w_leg_pend_b').state, 'waiting_deps', '1a Tick 2: second pending waiter still holds while first owns bat');
    assert.equal(m1.get('w_leg_run_b').state, 'waiting_deps', '1a Tick 2: second running waiter still holds while first owns bat');
    assert.equal(m1.get('w_codex1_a').state, 'done', '1b Tick 2: A reaches terminal done cleanly');
    assert.equal(m1.get('w_codex1_b').state, 'waiting_deps', '1b Tick 2: B ran before A became terminal so B held cleanly');

    assert.equal(m1.get('w_inv_a1').state, 'relaying', '1e-1 Tick 1: adopting A1 must advance out of queued into relaying instead of stalling behind B1');
    assert.equal(m1.get('w_inv_a1').result.relay_sha, relayShaA);
    assert.ok(m1.get('w_inv_a1').result.finished_queue_bat_sig, '1e-1 Tick 1: A1 must record consumed receipt fingerprint');
    assert.equal(m1.get('w_inv_b1').state, 'relaying', '1e-1 Tick 1: non-adopting B1 MUST hold in relaying and NOT consume A1 receipt');
    assert.equal(m1.get('w_inv_b1').result.relay_sha, '', '1e-1 Tick 1: B1 must NOT relay on A1 receipt');
    assert.equal(m1.get('w_inv_b1').result.finished_queue_bat, '', '1e-1 Tick 1: B1 must NOT record A1 finished receipt');

    assert.equal(m1.get('w_inv_b2').state, 'relaying', '1e-2 Tick 1: B2 before A2 (even with crafted phase_claimed=relaying) MUST hold for adopting A2 in collecting');
    assert.equal(m1.get('w_inv_b2').result.relay_sha, '', '1e-2 Tick 1: B2 must NOT relay on A2 receipt');
    assert.equal(m1.get('w_inv_a2').state, 'done', '1e-2 Tick 1: adopting A2 in collecting must advance cleanly to done without deadlock');
    assert.equal(m1.get('w_inv_a2').result.relay_sha, relayShaA);
    assert.equal(m1.get('w_inv_a2').result.look_skipped, true);

    assert.equal(m1.get('w_inv_a3').state, 'done', '1e-3 Tick 1: adopting A3 completes straight to done on its untagged receipt');
    assert.equal(m1.get('w_inv_a3').result.relay_sha, relayShaA);
    assert.equal(m1.get('w_inv_b3').state, 'relaying', '1e-3 Tick 1: B3 MUST hold in relaying even in the same tick after A3 finished done');
    assert.equal(m1.get('w_inv_b3').result.relay_sha, '', '1e-3 Tick 1: B3 must NOT report PASS or relay using A3 consumed receipt');

    assert.equal(m1.get('w_inv_a4').state, 'failed', '1e-4 Tick 1: adopting A4 consumes its untagged failed/ receipt and reaches terminal failed');
    assert.equal(m1.get('w_inv_a4').result.queue_failed, true);
    assert.equal(m1.get('w_inv_b4').state, 'relaying', '1e-4 Tick 1: non-adopting B4 MUST hold and NOT consume A4 untagged failed/ receipt');
    assert.equal(m1.get('w_inv_b4').result.relay_sha, '');

    // 1f Tick 1 (Codex sol R5): A5 and A6 relay untagged receipts and enter looking; competing B5 and B6 hold.
    const a5Sig = m1.get('w_inv_a5').result.finished_queue_bat_sig;
    const a6Sig = m1.get('w_inv_a6').result.finished_queue_bat_sig;
    assert.equal(m1.get('w_inv_a5').state, 'looking', '1f-exp Tick 1: adopting A5 must relay and enter looking');
    assert.equal(m1.get('w_inv_a5').result.relay_sha, relayShaA);
    assert.ok(a5Sig, '1f-exp Tick 1: A5 must record consumed receipt fingerprint');
    assert.equal(m1.get('w_inv_b5').state, 'relaying', '1f-exp Tick 1: competing B5 MUST hold while A5 is looking');
    assert.equal(m1.get('w_inv_b5').result.relay_sha, '');
    assert.equal(m1.get('w_inv_b5').result.finished_queue_bat, '');

    assert.equal(m1.get('w_inv_a6').state, 'looking', '1f-can Tick 1: adopting A6 must relay and enter looking');
    assert.equal(m1.get('w_inv_a6').result.relay_sha, relayShaA);
    assert.ok(a6Sig, '1f-can Tick 1: A6 must record consumed receipt fingerprint');
    assert.equal(m1.get('w_inv_b6').state, 'relaying', '1f-can Tick 1: competing B6 MUST hold while A6 is looking');
    assert.equal(m1.get('w_inv_b6').result.relay_sha, '');
    assert.equal(m1.get('w_inv_b6').result.finished_queue_bat, '');

    const a7Sig = m1.get('w_inv_a7').result.finished_queue_bat_sig;
    const a8Sig = m1.get('w_inv_a8').result.finished_queue_bat_sig;
    assert.equal(m1.get('w_inv_a7').state, 'looking', '1g-exp Tick 1: adopting A7 must relay and enter looking');
    assert.equal(m1.get('w_inv_a7').result.relay_sha, relayShaA);
    assert.ok(a7Sig, '1g-exp Tick 1: A7 must record consumed receipt fingerprint');
    assert.equal(m1.get('w_inv_a8').state, 'looking', '1g-can Tick 1: adopting A8 must relay and enter looking');
    assert.equal(m1.get('w_inv_a8').result.relay_sha, relayShaA);
    assert.ok(a8Sig, '1g-can Tick 1: A8 must record consumed receipt fingerprint');

    const invRelaysT1 = fx1.readRelayCalls().map(c => c.job || c.branch);
    assert.equal(invRelaysT1.some(j => j.startsWith('inv-b')), false, '1e/1f Tick 1: ZERO non-adopting B waiters may relay: ' + JSON.stringify(invRelaysT1));

    // Cancel A6 and A8 while they are in looking (looking -> cancelled) before Tick 3.
    const cancelA6 = await fx1.runWaiter(['-Cancel', 'w_inv_a6', '-NowUtc', '2026-12-10T01:17:00Z']);
    assert.equal(cancelA6.status, 0, cancelA6.out);
    const cancelA8 = await fx1.runWaiter(['-Cancel', 'w_inv_a8', '-NowUtc', '2026-12-10T01:17:00Z']);
    assert.equal(cancelA8.status, 0, cancelA8.out);
    const a6AfterCancel = fx1.readRegistry().waiters.find(w => w.id === 'w_inv_a6');
    assert.equal(a6AfterCancel.state, 'cancelled', '1f-can: -Cancel must transition A6 from looking -> cancelled');
    assert.equal(a6AfterCancel.result.finished_queue_bat_sig, a6Sig, '1f-can: cancelled A6 must retain finished_queue_bat_sig');
    const a8AfterCancel = fx1.readRegistry().waiters.find(w => w.id === 'w_inv_a8');
    assert.equal(a8AfterCancel.state, 'cancelled', '1g-can: -Cancel must transition A8 from looking -> cancelled');
    assert.equal(a8AfterCancel.result.finished_queue_bat_sig, a8Sig, '1g-can: cancelled A8 must retain finished_queue_bat_sig');

    // Tick 3:
    // - 1b: A is now terminal done -> B adopts the still-running untagged bat (queued, adopted_existing=true), even though the older untagged done/ receipt is still sitting in queue/done/.
    // - 1e Tick 2: close PR 9621 so A1 finishes terminal done; verify all B waiters STILL hold while A's consumed receipts remain untouched.
    // - 1f Tick 2: A5 transitions looking -> expired (01:20:00Z >= 01:15:00Z + 0.05h) and A6 is already cancelled; B5 and B6 MUST still hold while fingerprints are unchanged.
    fx1.updateState(s => {
      s.pulls['9621'] = { state: 'closed', merged: false, merged_at: null };
    });
    const t3 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:20:00Z']);
    assert.equal(t3.status, 0, t3.out);
    assert.match(t3.stdout, /errors=0/);
    m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(m1.get('w_codex1_b').state, 'queued', '1b Tick 3: once A is terminal done, B adopts the running untagged bat');
    assert.equal(m1.get('w_codex1_b').queue.adopted_existing, true);

    assert.equal(m1.get('w_inv_a1').state, 'done', '1e-1 Tick 2: adopting A1 reaches terminal done cleanly');
    assert.equal(m1.get('w_inv_a1').result.relay_sha, relayShaA);
    assert.equal(m1.get('w_inv_a1').result.look_skipped, true);
    assert.equal(m1.get('w_inv_a5').state, 'expired', '1f-exp Tick 2: A5 must transition looking -> expired when look_ttl_hours elapses');
    assert.equal(m1.get('w_inv_a5').result.finished_queue_bat_sig, a5Sig, '1f-exp Tick 2: expired A5 must retain finished_queue_bat_sig');
    assert.equal(m1.get('w_inv_a6').state, 'cancelled', '1f-can Tick 2: A6 stays cancelled');
    assert.equal(m1.get('w_inv_a6').result.finished_queue_bat_sig, a6Sig, '1f-can Tick 2: cancelled A6 must retain finished_queue_bat_sig');
    assert.equal(m1.get('w_inv_a7').state, 'expired', '1g-exp Tick 2: A7 must transition looking -> expired when look_ttl_hours elapses');
    assert.equal(m1.get('w_inv_a7').result.finished_queue_bat_sig, a7Sig, '1g-exp Tick 2: expired A7 must retain finished_queue_bat_sig');
    assert.equal(m1.get('w_inv_a8').state, 'cancelled', '1g-can Tick 2: A8 stays cancelled');
    assert.equal(m1.get('w_inv_a8').result.finished_queue_bat_sig, a8Sig, '1g-can Tick 2: cancelled A8 must retain finished_queue_bat_sig');
    for (const bid of ['w_inv_b1', 'w_inv_b2', 'w_inv_b3', 'w_inv_b4', 'w_inv_b5', 'w_inv_b6']) {
      assert.equal(m1.get(bid).state, 'relaying', `1e/1f Tick 2: ${bid} must STILL hold on A's untouched consumed receipt after A reaches terminal state`);
      assert.equal(m1.get(bid).result.relay_sha, '', `1e/1f Tick 2: ${bid} must have empty relay_sha`);
    }
    const invRelaysT2 = fx1.readRelayCalls().map(c => c.job || c.branch);
    assert.equal(invRelaysT2.some(j => j.startsWith('inv-b')), false, '1e/1f Tick 2: ZERO B waiters may relay on A consumed receipts: ' + JSON.stringify(invRelaysT2));

    // 1g (Codex sol Run 8): After A7 (expired) and A8 (cancelled) leave their exact untagged done/ receipts unchanged,
    // introduce new live untagged running bats and later adopters C7/C8 (adopted_existing=true with queued_utc >= finished_utc).
    fs.writeFileSync(inv7Run, '@echo off\r\nrem second live bat adopted by C7 after A7 expired\r\nexit /b 0\r\n', 'ascii');
    fs.writeFileSync(inv8Run, '@echo off\r\nrem second live bat adopted by C8 after A8 cancelled\r\nexit /b 0\r\n', 'ascii');
    const spInvC7 = mkReadySpec('w_inv_c7', 'WINVC7', 'neon/r4inv-b', pinB, 'q_inv_7.bat', 'opus_inv_c7', 'pc-out-inv-c7');
    const spInvC8 = mkReadySpec('w_inv_c8', 'WINVC8', 'neon/r4inv-b', pinB, 'q_inv_8.bat', 'opus_inv_c8', 'pc-out-inv-c8');
    const addBatch1g = await fx1.addSpecsBatch([spInvC7, spInvC8], '2026-12-10T01:22:00Z');
    assert.equal(addBatch1g.status, 0, addBatch1g.out);

    // Tick 4: B is now in queued while BOTH running/q_codex1_shared.bat AND pre-existing done/q_codex1_shared.bat exist.
    // B MUST NOT consume the pre-existing done/ receipt while its adopted running bat is still in queue/running/!
    // Also verify B5 (after A5 expired) and B6 (after A6 cancelled) STILL hold on a subsequent tick while their on-disk receipts remain unchanged,
    // and later adopters C7/C8 adopt the live running bats (queued_utc=01:25:00Z >= A7/A8 finished_utc).
    const t4 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:25:00Z']);
    assert.equal(t4.status, 0, t4.out);
    assert.match(t4.stdout, /errors=0/);
    m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(m1.get('w_codex1_b').state, 'queued', '1b Tick 4: adopted B must wait while live bat is still in queue/running/ and NEVER consume pre-existing done/ receipt');
    assert.equal(fs.existsSync(codexRunPath), true);
    for (const bid of ['w_inv_b5', 'w_inv_b6']) {
      assert.equal(m1.get(bid).state, 'relaying', `1f Tick 4: ${bid} must STILL hold on subsequent tick while unchanged receipt matches expired/cancelled owner`);
      assert.equal(m1.get(bid).result.relay_sha, '', `1f Tick 4: ${bid} must still have empty relay_sha`);
    }
    for (const cid of ['w_inv_c7', 'w_inv_c8']) {
      assert.equal(m1.get(cid).state, 'queued', `1g Tick 4: later adopter ${cid} must adopt live running bat into queued`);
      assert.equal(m1.get(cid).queue.adopted_existing, true, `1g Tick 4: later adopter ${cid} must persist adopted_existing=true`);
      assert.equal(m1.get(cid).queue.queued_utc, '2026-12-10T01:25:00Z', `1g Tick 4: ${cid} queued_utc must be after A7/A8 finished_utc`);
    }
    const invRelaysT4 = fx1.readRelayCalls().map(c => c.job || c.branch);
    assert.equal(invRelaysT4.some(j => j.startsWith('inv-b') || j.startsWith('inv-c')), false, '1f/1g Tick 4: ZERO B or C waiters may relay before receipt replacement: ' + JSON.stringify(invRelaysT4));

    // Tick 5:
    // - 1b: Running bat actually finishes (replaces done/ receipt) and writes B's bound attempt for pinB -> B completes done!
    // - 1e/1f Tick 3: once A1/A5/A6 are terminal (done/expired/cancelled) AND fresh receipts replace done/q_inv_{1,5,6}.bat,
    //   B1, B5, and B6 complete cleanly while B2/B3/B4 still hold on A2/A3/A4's untouched receipts!
    // - 1g Tick 5: adopted running bats for C7/C8 disappear WITHOUT replacing unchanged done/q_inv_{7,8}.bat ->
    //   later adopters C7 (expired owner) and C8 (cancelled owner) MUST stay held in queued and NEVER consume A7/A8's unchanged receipts!
    const dirCodexB = path.join(fx1.vt, 'opus_codex1_b');
    const outCodexB = path.join(dirCodexB, 'out_20261210_012800_1');
    fs.mkdirSync(outCodexB, { recursive: true });
    fs.writeFileSync(path.join(dirCodexB, '.waiter_attempt_w_codex1_b.txt'), outCodexB + '\r\n', 'utf8');
    fs.writeFileSync(path.join(dirCodexB, '.waiter_head_w_codex1_b.txt'), `${pinB} ${outCodexB}\r\n`, 'utf8');
    fs.writeFileSync(path.join(outCodexB, 'done.txt'), 'done PASS\r\n', 'utf8');
    fs.unlinkSync(codexDonePath);
    fs.renameSync(codexRunPath, codexDonePath);
    fs.writeFileSync(inv1Done, '@echo off\r\nrem fresh receipt for B1 after A1 terminal\r\nexit /b 0\r\n', 'ascii');
    fs.writeFileSync(inv5Done, '@echo off\r\nrem fresh receipt for B5 after A5 expired\r\nexit /b 0\r\n', 'ascii');
    fs.writeFileSync(inv6Done, '@echo off\r\nrem fresh receipt for B6 after A6 cancelled\r\nexit /b 0\r\n', 'ascii');
    fs.unlinkSync(inv7Run);
    fs.unlinkSync(inv8Run);
    fx1.updateState(s => {
      s.relayPushSha = relayShaB;
    });
    const t5 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:30:00Z']);
    assert.equal(t5.status, 0, t5.out);
    assert.match(t5.stdout, /errors=0/);
    m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(m1.get('w_codex1_b').state, 'done', '1b Tick 5: once running bat finishes into done/, adopted B consumes it and completes done');
    assert.equal(m1.get('w_codex1_b').result.relay_sha, relayShaB);

    assert.equal(m1.get('w_inv_b1').state, 'done', '1e-1 Tick 3: once A1 is terminal and a fresh receipt replaces done/, B1 completes cleanly');
    assert.equal(m1.get('w_inv_b1').result.relay_sha, relayShaB);
    assert.equal(m1.get('w_inv_b5').state, 'done', '1f-exp Tick 3: once done/q_inv_5.bat is replaced with a new fingerprint after A5 expired, B5 completes cleanly');
    assert.equal(m1.get('w_inv_b5').result.relay_sha, relayShaB);
    assert.equal(m1.get('w_inv_b6').state, 'done', '1f-can Tick 3: once done/q_inv_6.bat is replaced with a new fingerprint after A6 cancelled, B6 completes cleanly');
    assert.equal(m1.get('w_inv_b6').result.relay_sha, relayShaB);
    for (const bid of ['w_inv_b2', 'w_inv_b3', 'w_inv_b4']) {
      assert.equal(m1.get(bid).state, 'relaying', `1e Tick 3: ${bid} must still hold on untouched consumed receipt`);
      assert.equal(m1.get(bid).result.relay_sha, '');
    }
    for (const cid of ['w_inv_c7', 'w_inv_c8']) {
      assert.equal(m1.get(cid).state, 'queued', `1g Tick 5: later adopter ${cid} whose bat vanished without replacing done/ receipt MUST stay held on expired/cancelled owner receipt`);
      assert.equal(m1.get(cid).result.relay_sha, '', `1g Tick 5: later adopter ${cid} must have empty relay_sha`);
      assert.equal(m1.get(cid).result.finished_queue_bat, '', `1g Tick 5: later adopter ${cid} must not record unchanged owner receipt`);
    }
    const invRelaysT5 = fx1.readRelayCalls().map(c => c.job || c.branch);
    assert.equal(invRelaysT5.some(j => j.startsWith('inv-c')), false, '1g Tick 5: ZERO C later-adopter waiters may relay on unchanged expired/cancelled receipts: ' + JSON.stringify(invRelaysT5));

    // Tick 6: replace done/q_inv_7.bat and done/q_inv_8.bat with fresh receipts (new fingerprints) -> C7 and C8 now release and complete done cleanly!
    fs.writeFileSync(inv7Done, '@echo off\r\nrem fresh receipt for later adopter C7 after A7 expired\r\nexit /b 0\r\n', 'ascii');
    fs.writeFileSync(inv8Done, '@echo off\r\nrem fresh receipt for later adopter C8 after A8 cancelled\r\nexit /b 0\r\n', 'ascii');
    const t6 = await fx1.runWaiter(['-Once', '-NowUtc', '2026-12-10T01:35:00Z']);
    assert.equal(t6.status, 0, t6.out);
    assert.match(t6.stdout, /errors=0/);
    m1 = new Map(fx1.readRegistry().waiters.map(w => [w.id, w]));
    assert.equal(m1.get('w_inv_c7').state, 'done', '1g-exp Tick 6: once done/q_inv_7.bat is replaced with a new fingerprint, later adopter C7 completes cleanly');
    assert.equal(m1.get('w_inv_c7').result.relay_sha, relayShaB);
    assert.equal(m1.get('w_inv_c8').state, 'done', '1g-can Tick 6: once done/q_inv_8.bat is replaced with a new fingerprint, later adopter C8 completes cleanly');
    assert.equal(m1.get('w_inv_c8').result.relay_sha, relayShaB);

    // ---- 1d: Under-commit-lock adoption race: untagged running bat + adopting Waiter A appear mid-fetch -> B holds in waiting_deps, cleans .tmp, zero launcher files ----
    const fx1d = createFixture(tmpRoot, 'r3-commit-lock-adopt');
    const fetchMarker1d = path.join(fx1d.dir, 'mid_fetch.marker');
    const fetchRelease1d = path.join(fx1d.dir, 'mid_fetch.release');
    fx1d.updateState(s => {
      s.branches['neon/r3l-mid'] = pinB;
      s.checkRuns[pinB] = [{ name: 'All checks', status: 'completed', conclusion: 'success' }];
      s.pulls['9610'] = { state: 'open', merged: false, merged_at: null };
      s.repoCommits[pinB] = true;
      s.repoFiles[`${pinB}:tools/pc/jobs/R3_MID.bat`] = '@echo off\r\necho r3_mid\r\nexit /b 0\r\n';
      s.gitFetchMarkerFile = fetchMarker1d;
      s.gitFetchReleaseFile = fetchRelease1d;
      s.gitFetchMaxWaitMs = 45000;
    });
    const spMidB = path.join(fx1d.dir, 'sp_mid_b.json');
    fs.writeFileSync(spMidB, JSON.stringify({
      id: 'w_mid_b',
      label: 'WMIDB',
      state: 'waiting_deps',
      branch: 'neon/r3l-mid',
      pin: pinB,
      pr_number: 9610,
      created_utc: t0Iso,
      ttl_hours: 24,
      deps: { min_free_gb: 0 },
      queue: {
        bat_name: 'q_mid_shared.bat',
        job_dir: 'opus_mid_b',
        bat_source: 'repo',
        bat_repo_path: 'tools/pc/jobs/R3_MID.bat',
      },
      relay: { enabled: true, tag: 'pc-out-mid-b', mode: 'results' },
    }), 'utf8');
    assert.equal((await fx1d.addSpecsBatch([spMidB], t0Iso)).status, 0);

    const psMidArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) psMidArgs.push('-ExecutionPolicy', 'Bypass');
    psMidArgs.push('-File', WAITER_PS1, '-PcRoot', fx1d.vt, '-Once', '-NowUtc', '2026-12-10T01:35:00Z');
    const sep1d = IS_WIN ? ';' : ':';
    const env1d = {
      ...process.env,
      PC_RUNNER_TEST: '1',
      PC_GPU_MODE: 'none',
      PC_WAITER_FAKE_FREE_GB: '100',
      FAKE_SHIM_STATE: fx1d.statePath,
      PC_WAITER_GIT_EXE: fx1d.gitShim,
      PC_WAITER_GH_EXE: fx1d.ghShim,
      PATH: path.dirname(fx1d.ghShim) + sep1d + (process.env.PATH || ''),
    };
    const midChild = spawn(PS_EXE, psMidArgs, { cwd: fx1d.dir, env: env1d, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let midOut = '';
    midChild.stdout.on('data', b => { midOut += b; });
    midChild.stderr.on('data', b => { midOut += b; });
    const midClose = new Promise(resolve => {
      midChild.on('close', code => resolve(code));
      midChild.on('error', err => resolve('ERR:' + err.message));
    });
    const midRunBat = path.join(fx1d.queueDir, 'running', 'q_mid_shared.bat');
    const midRunTxt = '@echo off\r\nrem untagged live bat appeared mid-fetch\r\nexit /b 0\r\n';
    try {
      const ws = Date.now();
      while (!fs.existsSync(fetchMarker1d) && midChild.exitCode === null && Date.now() - ws < 30000) {
        await new Promise(r => setTimeout(r, 25));
      }
      assert.equal(fs.existsSync(fetchMarker1d), true, '1d: git fetch must have started: ' + midOut);
      fs.writeFileSync(midRunBat, midRunTxt, 'ascii');
      const spMidA = path.join(fx1d.dir, 'sp_mid_a.json');
      fs.writeFileSync(spMidA, JSON.stringify({
        id: 'w_mid_a',
        label: 'WMIDA',
        state: 'queued',
        pin: pinA,
        created_utc: t0Iso,
        queue: { bat_name: 'q_mid_shared.bat', job_dir: 'opus_mid_a', queued_utc: t0Iso, adopted_existing: true },
        relay: { enabled: true, tag: 'pc-out-mid-a', mode: 'results' },
      }), 'utf8');
      assert.equal((await fx1d.runWaiter(['-Add', '-SpecFile', spMidA, '-NowUtc', t0Iso])).status, 0);
    } finally {
      fs.writeFileSync(fetchRelease1d, 'release\n', 'utf8');
    }
    const midExit = await Promise.race([midClose, new Promise(r => setTimeout(() => r('TIMEOUT'), 45000))]);
    if (midExit === 'TIMEOUT') { midChild.kill('SIGKILL'); assert.fail('1d mid-fetch child timed out'); }
    assert.equal(midExit, 0, midOut);
    assert.match(midOut, /errors=0/);
    const midBState = fx1d.readRegistry().waiters.find(w => w.id === 'w_mid_b');
    assert.equal(midBState.state, 'waiting_deps', '1d: under-commit-lock guard must hold B in waiting_deps when A already adopted the unowned running bat');
    assert.equal(midBState.queue.adopted_existing, false);
    assert.equal(fs.existsSync(path.join(fx1d.queueDir, 'q_mid_shared.bat')), false);
    assert.equal(fs.readdirSync(fx1d.queueDir).some(f => f.includes('.tmp.')), false, '1d: staged .tmp wrapper must be cleaned up');
    assert.equal(fs.existsSync(path.join(fx1d.vt, 'opus_mid_b')), false, '1d: held waiter must write zero launcher files');
    assert.equal(fs.readFileSync(midRunBat, 'utf8'), midRunTxt);

    // ---- 2 + 3 + 4 (-Library): Batch pure setup for fx2, then run atomic replace happy + failure probes, handoff probe order, and -Library Add-Waiter throw propagation in one -Library process ----
    const fx2 = createFixture(tmpRoot, 'r3-atomic-replace');
    const spKeep1 = path.join(fx2.dir, 'sp_keep_1.json');
    fs.writeFileSync(spKeep1, JSON.stringify({ id: 'w_keep_1', label: 'KEEP1', pin: pinA, branch: 'neon/k1' }), 'utf8');
    const spKeep2 = path.join(fx2.dir, 'sp_keep_2.json');
    fs.writeFileSync(spKeep2, JSON.stringify({ id: 'w_keep_2', label: 'KEEP2', pin: pinB, branch: 'neon/k2' }), 'utf8');
    const addBatch26Keep = await fx2.addSpecsBatch([spKeep1, spKeep2]);
    assert.equal(addBatch26Keep.status, 0, addBatch26Keep.out);
    const reg2Path = path.join(fx2.board, 'waiters.json');
    const reg2Orig = fs.readFileSync(reg2Path, 'utf8');
    assert.equal(fx2.readRegistry().waiters.length, 2);

    const lockedTmp = path.join(fx2.board, 'waiters.json.tmp.locked');
    if (IS_WIN) fs.writeFileSync(lockedTmp, '{"version":1,"waiters":[]}\r\n', 'utf8');
    const runUnixRo = (!IS_WIN && (typeof process.getuid !== 'function' || process.getuid() !== 0));

    const happyNew = path.join(fx2.dir, 'atomic_new.json');
    const happySrc1 = path.join(fx2.dir, 'atomic_src1.tmp');
    const happySrc2 = path.join(fx2.dir, 'atomic_src2.tmp');
    fs.writeFileSync(happySrc1, '{"v":1}\r\n', 'utf8');
    fs.writeFileSync(happySrc2, '{"v":2}\r\n', 'utf8');

    const fx3 = createFixture(tmpRoot, 'r3-handoff-order');
    const fx4 = createFixture(tmpRoot, 'r3-cli-error-newline');
    const handoffScript = path.join(fx3.dir, 'test_handoff_probes.ps1');
    fs.writeFileSync(handoffScript, [
      'param([string]$WaiterPs1, [string]$HappySrc1, [string]$HappySrc2, [string]$HappyNew, [string]$Fx2Root, [string]$Reg2Path, [string]$LockedTmp, [int]$TestWinLock, [int]$TestUnixRo, [string]$QueueRoot, [string]$Fx4Root, [string]$PinA)',
      '$ErrorActionPreference = "Stop"',
      '. $WaiterPs1 -Library',
      '# 2a: Direct Move-FileAtomicReplace happy paths (new file + existing file)',
      'Move-FileAtomicReplace -SourcePath $HappySrc1 -DestinationPath $HappyNew',
      'Move-FileAtomicReplace -SourcePath $HappySrc2 -DestinationPath $HappyNew',
      '# 2b: Atomic registry replace failure preserves existing waiters.json intact (Codex sol #2)',
      '$reg2Before = [IO.File]::ReadAllText($Reg2Path, $script:Utf8NoBom)',
      '$noneFailed = $false; $noneIntact = $false',
      '$readFailed = $false; $readIntact = $false',
      '$e2eFailed = $false; $e2eIntact = $false',
      '$roFailed = $false; $roIntact = $false',
      'if ($TestWinLock -eq 1) {',
      '  $hNone = [IO.File]::Open($LockedTmp, "Open", "ReadWrite", "None")',
      '  try {',
      '    try { Move-FileAtomicReplace -SourcePath $LockedTmp -DestinationPath $Reg2Path } catch { $noneFailed = $true }',
      '  } finally { $hNone.Dispose() }',
      '  $noneIntact = ([IO.File]::Exists($Reg2Path) -and ([IO.File]::ReadAllText($Reg2Path, $script:Utf8NoBom) -ceq $reg2Before))',
      '  $hRead = [IO.File]::Open($LockedTmp, "Open", "Read", "Read")',
      '  try {',
      '    try { Move-FileAtomicReplace -SourcePath $LockedTmp -DestinationPath $Reg2Path } catch { $readFailed = $true }',
      '  } finally { $hRead.Dispose() }',
      '  $readIntact = ([IO.File]::Exists($Reg2Path) -and ([IO.File]::ReadAllText($Reg2Path, $script:Utf8NoBom) -ceq $reg2Before))',
      '  [IO.File]::Delete($LockedTmp)',
      '  $cfg2 = Get-WaiterConfig -Root $Fx2Root',
      '  $env:PC_WAITER_TEST_LOCK_REG_TMP = "1"',
      '  try {',
      '    try { Write-WaiterRegistryAtomic -Path $Reg2Path -Registry @{ version = 1; waiters = @() } -Cfg $cfg2 } catch { $e2eFailed = $true }',
      '  } finally { Remove-Item Env:PC_WAITER_TEST_LOCK_REG_TMP -ErrorAction SilentlyContinue }',
      '  $e2eIntact = ([IO.File]::Exists($Reg2Path) -and ([IO.File]::ReadAllText($Reg2Path, $script:Utf8NoBom) -ceq $reg2Before))',
      '} elseif ($TestUnixRo -eq 1) {',
      '  $cfg2 = Get-WaiterConfig -Root $Fx2Root',
      '  try { Write-WaiterRegistryAtomic -Path $Reg2Path -Registry @{ version = 1; waiters = @() } -Cfg $cfg2 } catch { $roFailed = $true }',
      '  $roIntact = ([IO.File]::Exists($Reg2Path) -and ([IO.File]::ReadAllText($Reg2Path, $script:Utf8NoBom) -ceq $reg2Before))',
      '}',
      '# 4 (-Library): Dot-source exception propagation stays completely untouched for invalid newline waiter id',
      '$cfg4 = Get-WaiterConfig -Root $Fx4Root',
      '$libCaught = $false',
      'try {',
      '  $null = Add-Waiter -Spec @{ id = "bad_lib`nline2"; pin = $PinA } -Cfg $cfg4',
      '} catch {',
      '  $libCaught = ($_.Exception.Message -like "*Invalid waiter id*")',
      '}',
      '# 1g (-Library): Direct Get-UnownedFinishedReceiptConsumerHold check for later adopter across looking -> expired / looking -> cancelled',
      '$r8Done = Join-Path (Join-Path $QueueRoot "done") "q_r8_later.bat"',
      '[IO.File]::WriteAllText($r8Done, "@echo off`r`nrem owner receipt unchanged`r`nexit /b 0`r`n")',
      '$r8Sig = [string](Get-FileReceiptFingerprint -Path $r8Done)["Sig"]',
      '$r8Later = [ordered]@{ id = "w_r8_later"; state = "queued"; queue = [ordered]@{ queue_dir = "queue"; bat_name = "q_r8_later.bat"; adopted_existing = $true; queued_utc = "2026-12-10T01:25:00Z" }; result = [ordered]@{} }',
      '$mkOwnerR8 = { param([string]$st) [ordered]@{ id = "w_r8_owner"; state = $st; queue = [ordered]@{ queue_dir = "queue"; bat_name = "q_r8_later.bat"; adopted_existing = $true; queued_utc = "2026-12-10T01:10:00Z" }; result = [ordered]@{ finished_queue_bat = $r8Done; finished_queue_bat_sig = $r8Sig; finished_utc = "2026-12-10T01:20:00Z" } } }',
      '$r8HoldLooking   = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "looking"), $r8Later))["Hold"]',
      '$r8HoldExpired   = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "expired"), $r8Later))["Hold"]',
      '$r8HoldCancelled = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "cancelled"), $r8Later))["Hold"]',
      '$r8HoldDone      = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "done"), $r8Later))["Hold"]',
      '$r8HoldFailed    = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "failed"), $r8Later))["Hold"]',
      '[IO.File]::WriteAllText($r8Done, "@echo off`r`nrem replaced receipt new fingerprint`r`nexit /b 0`r`n")',
      '$r8HoldExpAfterReplace = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "expired"), $r8Later))["Hold"]',
      '$r8HoldCanAfterReplace = [bool](Get-UnownedFinishedReceiptConsumerHold -QueueDirName "queue" -BatName "q_r8_later.bat" -WaiterId "w_r8_later" -WaiterState "queued" -FinishedBatPath $r8Done -RegistryWaiters @((& $mkOwnerR8 "cancelled"), $r8Later))["Hold"]',
      '# 3: Pending -> running and running -> done handoff probe ordering (overrides Test-Path after 2a, 2b, and 4)',
      '$pendA = Join-Path $QueueRoot "q_ho_a.bat"',
      '$runA  = Join-Path (Join-Path $QueueRoot "running") "q_ho_a.bat"',
      '[IO.File]::WriteAllText($pendA, "@echo off`r`nset `"PC_WAITER_ID=w_owner_a`"`r`nexit /b 0`r`n")',
      '$script:ProbesA = New-Object System.Collections.Generic.List[string]',
      '$script:MovedA = $false',
      'function Test-Path {',
      '  param([string]$LiteralPath, [string]$PathType)',
      '  $script:ProbesA.Add($LiteralPath)',
      '  $r = Microsoft.PowerShell.Management\\Test-Path -LiteralPath $LiteralPath -PathType $PathType',
      '  if (-not $script:MovedA -and $LiteralPath -eq $pendA) {',
      '    $script:MovedA = $true',
      '    [IO.File]::Move($pendA, $runA)',
      '  }',
      '  return $r',
      '}',
      '$resA = Get-LiveQueueBatOwnership -QueueRoot $QueueRoot -BatName "q_ho_a.bat" -WaiterId "w_other"',
      '# Second case: pending -> running happens AFTER both Test-Path calls and BEFORE ReadAllText(pending)',
      '$pendB = Join-Path $QueueRoot "q_ho_b.bat"',
      '$runB  = Join-Path (Join-Path $QueueRoot "running") "q_ho_b.bat"',
      '[IO.File]::WriteAllText($pendB, "@echo off`r`nset `"PC_WAITER_ID=w_owner_b`"`r`nexit /b 0`r`n")',
      '$script:ProbesB = New-Object System.Collections.Generic.List[string]',
      '$script:MovedB = $false',
      'function Test-Path {',
      '  param([string]$LiteralPath, [string]$PathType)',
      '  $script:ProbesB.Add($LiteralPath)',
      '  $r = Microsoft.PowerShell.Management\\Test-Path -LiteralPath $LiteralPath -PathType $PathType',
      '  if (-not $script:MovedB -and $LiteralPath -eq $runB) {',
      '    $script:MovedB = $true',
      '    [IO.File]::Move($pendB, $runB)',
      '  }',
      '  return $r',
      '}',
      '$resB = Get-LiveQueueBatOwnership -QueueRoot $QueueRoot -BatName "q_ho_b.bat" -WaiterId "w_other"',
      '# Third case: Get-QueueBatPresence probe order (pending -> running -> done -> failed) and forward handoffs',
      '$pendC = Join-Path $QueueRoot "q_ho_c.bat"',
      '$runC  = Join-Path (Join-Path $QueueRoot "running") "q_ho_c.bat"',
      '$doneC = Join-Path (Join-Path $QueueRoot "done") "q_ho_c.bat"',
      '[IO.File]::WriteAllText($pendC, "@echo off`r`nset `"PC_WAITER_ID=w_c`"`r`nexit /b 0`r`n")',
      '$script:ProbesC = New-Object System.Collections.Generic.List[string]',
      '$script:MovedC = $false',
      'function Test-Path {',
      '  param([string]$LiteralPath, [string]$PathType)',
      '  $script:ProbesC.Add($LiteralPath)',
      '  $r = Microsoft.PowerShell.Management\\Test-Path -LiteralPath $LiteralPath -PathType $PathType',
      '  if (-not $script:MovedC -and $LiteralPath -eq $pendC) {',
      '    $script:MovedC = $true',
      '    [IO.File]::Move($pendC, $runC)',
      '  }',
      '  return $r',
      '}',
      '$resC = Get-QueueBatPresence -QueueRoot $QueueRoot -BatName "q_ho_c.bat" -WaiterId "w_c"',
      '# Fourth case: running -> done handoff between probes in Get-QueueBatPresence',
      '$script:ProbesD = New-Object System.Collections.Generic.List[string]',
      '$script:MovedD = $false',
      'function Test-Path {',
      '  param([string]$LiteralPath, [string]$PathType)',
      '  $script:ProbesD.Add($LiteralPath)',
      '  $r = Microsoft.PowerShell.Management\\Test-Path -LiteralPath $LiteralPath -PathType $PathType',
      '  if (-not $script:MovedD -and $LiteralPath -eq $runC) {',
      '    $script:MovedD = $true',
      '    [IO.File]::Move($runC, $doneC)',
      '  }',
      '  return $r',
      '}',
      '$resD = Get-QueueBatPresence -QueueRoot $QueueRoot -BatName "q_ho_c.bat" -WaiterId "w_c"',
      '$out = [ordered]@{',
      '  noneFailed = $noneFailed',
      '  noneIntact = $noneIntact',
      '  readFailed = $readFailed',
      '  readIntact = $readIntact',
      '  e2eFailed  = $e2eFailed',
      '  e2eIntact  = $e2eIntact',
      '  roFailed   = $roFailed',
      '  roIntact   = $roIntact',
      '  libCaught  = $libCaught',
      '  r8HoldLooking         = $r8HoldLooking',
      '  r8HoldExpired         = $r8HoldExpired',
      '  r8HoldCancelled       = $r8HoldCancelled',
      '  r8HoldDone            = $r8HoldDone',
      '  r8HoldFailed          = $r8HoldFailed',
      '  r8HoldExpAfterReplace = $r8HoldExpAfterReplace',
      '  r8HoldCanAfterReplace = $r8HoldCanAfterReplace',
      '  probesA    = @($script:ProbesA)',
      '  resA       = $resA',
      '  probesB    = @($script:ProbesB)',
      '  resB       = $resB',
      '  probesC    = @($script:ProbesC)',
      '  resC       = $resC',
      '  probesD    = @($script:ProbesD)',
      '  resD       = $resD',
      '}',
      'Write-Output ($out | ConvertTo-Json -Depth 8)',
    ].join('\r\n') + '\r\n', 'utf8');
    const handoffPsArgs = ['-NoProfile', '-NonInteractive'];
    if (IS_WIN) handoffPsArgs.push('-ExecutionPolicy', 'Bypass');
    handoffPsArgs.push('-File', handoffScript, WAITER_PS1, happySrc1, happySrc2, happyNew, fx2.vt, reg2Path, lockedTmp, IS_WIN ? '1' : '0', runUnixRo ? '1' : '0', fx3.queueDir, fx4.vt, pinA);
    let handoffRun;
    if (runUnixRo) fs.chmodSync(fx2.board, 0o555);
    try {
      handoffRun = await runCmdAsync(PS_EXE, handoffPsArgs, {
        env: { ...process.env, PC_RUNNER_TEST: '1', PC_GPU_MODE: 'none' },
        encoding: 'utf8',
        windowsHide: true,
        timeout: 30000,
      });
    } finally {
      if (runUnixRo) { try { fs.chmodSync(fx2.board, 0o755); } catch {} }
    }
    assert.ifError(handoffRun.error);
    assert.equal(handoffRun.status, 0, handoffRun.stdout + handoffRun.stderr);
    const ho = JSON.parse(handoffRun.stdout);

    if (IS_WIN) {
      assert.equal(ho.noneFailed, true, '2b (None): locked tmp replace must fail closed');
      assert.equal(ho.noneIntact, true, '2b (None): existing waiters.json bytes must stay 100% intact');
      assert.equal(ho.readFailed, true, '2b (Read): locked tmp replace must fail closed');
      assert.equal(ho.readIntact, true, '2b (Read): existing waiters.json bytes must stay 100% intact');
      assert.equal(ho.e2eFailed, true, '2b e2e: Write-WaiterRegistryAtomic with locked temp file must fail closed');
      assert.equal(ho.e2eIntact, true, '2b e2e: waiters.json must retain all original waiters untouched');
      assert.equal(fs.existsSync(reg2Path), true, '2b e2e: waiters.json must still exist after failed atomic replace');
      assert.equal(fs.readFileSync(reg2Path, 'utf8'), reg2Orig, '2b e2e: waiters.json must retain all original waiters untouched');
      assert.equal(fx2.readRegistry().waiters.length, 2, '2b e2e: both waiters must still be readable after failed save');
      assert.equal(fs.readdirSync(fx2.board).some(f => f.includes('.tmp.')), false, '2b e2e: temp sibling must be cleaned up');
    } else if (runUnixRo) {
      assert.equal(ho.roFailed, true, '2b unix: read-only dir must fail Write-WaiterRegistryAtomic');
      assert.equal(ho.roIntact, true, '2b unix: existing waiters.json must stay intact');
      assert.equal(fs.readFileSync(reg2Path, 'utf8'), reg2Orig, '2b unix: existing waiters.json must stay intact');
    }

    assert.equal(fs.readFileSync(happyNew, 'utf8'), '{"v":2}\r\n');
    assert.equal(fs.existsSync(happySrc1), false);
    assert.equal(fs.existsSync(happySrc2), false);
    assert.equal(ho.libCaught, true, '4 (-Library): Add-Waiter must still throw Invalid waiter id');
    assert.equal(ho.r8HoldLooking, true, '1g (-Library): later adopter MUST hold while owner is looking on unchanged receipt');
    assert.equal(ho.r8HoldExpired, true, '1g (-Library): later adopter MUST stay held after owner transitions looking -> expired on unchanged receipt');
    assert.equal(ho.r8HoldCancelled, true, '1g (-Library): later adopter MUST stay held after owner transitions looking -> cancelled on unchanged receipt');
    assert.equal(ho.r8HoldDone, false, '1g (-Library): later adopter after done owner still retains prior done allowance');
    assert.equal(ho.r8HoldFailed, false, '1g (-Library): later adopter after failed owner still retains prior failed allowance');
    assert.equal(ho.r8HoldExpAfterReplace, false, '1g (-Library): later adopter releases cleanly after expired owner receipt is replaced');
    assert.equal(ho.r8HoldCanAfterReplace, false, '1g (-Library): later adopter releases cleanly after cancelled owner receipt is replaced');

    assert.equal(ho.probesA[0], path.join(fx3.queueDir, 'q_ho_a.bat'), '3a: Get-LiveQueueBatOwnership MUST probe pending queue\\ first');
    assert.equal(ho.probesA[1], path.join(fx3.queueDir, 'running', 'q_ho_a.bat'), '3a: Get-LiveQueueBatOwnership MUST probe queue\\running\\ second');
    assert.equal(ho.resA.Exists, true, '3a: pending -> running handoff between probes MUST return Exists=true');
    assert.equal(ho.resA.OwnedByOther, true);
    assert.equal(ho.resA.OwnerId, 'w_owner_a');
    assert.equal(ho.resA.Location, 'running');
    assert.equal(ho.resA.Unreadable, false);

    assert.equal(ho.resB.Exists, true, '3b: pending -> running handoff before ReadAllText MUST recover running bat and return Exists=true');
    assert.equal(ho.resB.OwnedByOther, true);
    assert.equal(ho.resB.OwnerId, 'w_owner_b');
    assert.equal(ho.resB.Location, 'running');
    assert.equal(ho.resB.Unreadable, false);

    assert.equal(ho.probesC[0], path.join(fx3.queueDir, 'q_ho_c.bat'), '3c: Get-QueueBatPresence probe #1 must be pending');
    assert.equal(ho.probesC[1], path.join(fx3.queueDir, 'running', 'q_ho_c.bat'), '3c: Get-QueueBatPresence probe #2 must be running');
    assert.equal(ho.probesC[2], path.join(fx3.queueDir, 'done', 'q_ho_c.bat'), '3c: Get-QueueBatPresence probe #3 must be done');
    assert.equal(ho.probesC[3], path.join(fx3.queueDir, 'failed', 'q_ho_c.bat'), '3c: Get-QueueBatPresence probe #4 must be failed');
    assert.equal(ho.resC.IsRunning, true, '3c: pending -> running handoff in Get-QueueBatPresence must report IsRunning=true');
    assert.equal(ho.resC.RunningOwnedBySelf, true);
    assert.equal(ho.resC.HasUnreadable, false);

    assert.equal(ho.resD.IsDone, true, '3d: running -> done handoff in Get-QueueBatPresence must report IsDone=true');
    assert.equal(ho.resD.DoneOwnedBySelf, true);
    assert.equal(ho.resD.HasUnreadable, false);

    // ---- 4 (CLI): Embedded newline in rejected ID emits strictly ONE escaped ERROR: line on stderr (Codex sol #4) ----
    for (const tc of [
      { name: 'lf', badId: 'bad_id_line1\nbad_id_line2', expectEsc: 'bad_id_line1\\nbad_id_line2' },
      { name: 'crlf', badId: 'bad_crlf_1\r\nbad_crlf_2', expectEsc: 'bad_crlf_1\\r\\nbad_crlf_2' },
    ]) {
      const spBadId = path.join(fx4.dir, `sp_bad_${tc.name}.json`);
      fs.writeFileSync(spBadId, JSON.stringify({
        id: tc.badId,
        label: 'BADNL',
        pin: pinA,
        branch: 'neon/bad-nl',
        queue: { bat_name: 'q_bad_nl.bat' },
      }), 'utf8');
      const cliBad = await fx4.runWaiter(['-Add', '-SpecFile', spBadId]);
      assert.equal(cliBad.status, 1, `4 (${tc.name}): CLI must exit 1 on newline-containing waiter id`);
      const trimmedStderr = cliBad.stderr.replace(/\r?\n$/, '');
      const stderrLines = trimmedStderr.split(/\r?\n/);
      assert.equal(stderrLines.length, 1, `4 (${tc.name}): stderr MUST be strictly ONE single line, got ${stderrLines.length}: ${JSON.stringify(cliBad.stderr)}`);
      assert.match(stderrLines[0], /^ERROR: .*Invalid waiter id/i, `4 (${tc.name}): single stderr line must start with ERROR:`);
      assert.equal(stderrLines[0].includes(tc.expectEsc), true, `4 (${tc.name}): embedded newline must be escaped as ${tc.expectEsc}, got: ${stderrLines[0]}`);
    }
  }, 10);

  // ------------------------------------------------------------------ 27. Artoo PR #3547 test-driver regression: batch_add_worker timeout retirement + reqId correlation
  check('Artoo PR #3547 test-driver: batch_add_worker fails closed on timeout/reqId mismatch, retires child before queued successor, and never leaks stale replies', async () => {
    const regDir = path.join(tmpRoot, 'batch-worker-timeout-reg');
    fs.mkdirSync(regDir, { recursive: true });
    const stubScript = path.join(regDir, 'stub_batch_worker.js');
    fs.writeFileSync(stubScript, `'use strict';
const fs = require('node:fs');
const workerNum = Number(process.env.STUB_WORKER_NUM || '0');
const mode = String(process.env.STUB_MODE || 'normal');
const sentinelPath = process.env.STUB_SENTINEL || '';
const logPath = process.env.STUB_IN_LOG || '';

process.stdout.write('__BATCH_ADD_READY__\\n');
let buf = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  buf += chunk;
  let nl;
  while ((nl = buf.indexOf('\\n')) !== -1) {
    const line = buf.slice(0, nl).replace(/\\r$/, '');
    buf = buf.slice(nl + 1);
    if (!line.trim()) continue;
    const req = JSON.parse(line);
    if (logPath) {
      fs.appendFileSync(logPath, JSON.stringify({ workerNum, pid: process.pid, reqId: req.reqId, root: req.root }) + '\\n', 'utf8');
    }
    if (mode === 'delay_on_target' && req.root === 'delay_A') {
      setTimeout(() => {
        if (sentinelPath) fs.writeFileSync(sentinelPath, 'LEAKED:' + req.reqId, 'utf8');
        process.stdout.write('__BATCH_ADD_RESP__:' + JSON.stringify({
          reqId: req.reqId,
          ok: true,
          workerNum,
          pid: process.pid,
          tag: 'STALE_DELAYED_A',
        }) + '\\n');
      }, 10000);
      return;
    }
    if (mode === 'wrong_reqid') {
      process.stdout.write('__BATCH_ADD_RESP__:' + JSON.stringify({
        reqId: req.reqId + 999,
        ok: true,
        workerNum,
        pid: process.pid,
        tag: 'WRONG_REQID',
      }) + '\\n');
      continue;
    }
    if (mode === 'missing_reqid') {
      process.stdout.write('__BATCH_ADD_RESP__:' + JSON.stringify({
        ok: true,
        workerNum,
        pid: process.pid,
        tag: 'MISSING_REQID',
      }) + '\\n');
      continue;
    }
    process.stdout.write('__BATCH_ADD_RESP__:' + JSON.stringify({
      reqId: req.reqId,
      ok: true,
      workerNum,
      pid: process.pid,
      tag: 'FRESH_OK_' + req.root,
    }) + '\\n');
  }
});
process.stdin.on('end', () => process.exit(0));
`, 'utf8');

    function trackSpawned(modes, opts = {}) {
      const spawned = [];
      const spawnWorker = () => {
        const idx = spawned.length;
        const mode = modes[Math.min(idx, modes.length - 1)];
        const child = spawn(process.execPath, [stubScript], {
          cwd: regDir,
          env: {
            ...process.env,
            STUB_WORKER_NUM: String(idx + 1),
            STUB_MODE: mode,
            STUB_SENTINEL: opts.sentinelPath || '',
            STUB_IN_LOG: opts.logPath || '',
          },
          windowsHide: true,
          stdio: ['pipe', 'pipe', 'pipe'],
        });
        const rec = { num: idx + 1, mode, child, pid: child.pid, exited: false };
        child.once('exit', () => { rec.exited = true; });
        spawned.push(rec);
        return child;
      };
      return { spawned, spawnWorker };
    }

    // ---- 1. Real OS child process: delayed A times out -> worker #1 killed -> queued B runs on fresh worker #2 ----
    const sentinel1 = path.join(regDir, 'delayed_a_sentinel.txt');
    const log1 = path.join(regDir, 'stub_in_log1.ndjson');
    const t1 = trackSpawned(['delay_on_target', 'normal'], { sentinelPath: sentinel1, logPath: log1 });
    const pool1 = createBatchAddWorkerPool({ spawnWorker: t1.spawnWorker, readyTimeoutMs: 15000, requestTimeoutMs: 15000 });
    try {
      const warmRes = await pool1.request('warmup_1', [], '');
      assert.equal(warmRes.status, 0, warmRes.out);
      const warmJson = JSON.parse(warmRes.stdout);
      assert.equal(warmJson.reqId, 1, '1: warmup request must receive reqId 1');
      assert.equal(warmJson.workerNum, 1, '1: warmup request must run on worker #1');
      assert.equal(t1.spawned.length, 1);

      // Queue B immediately behind A while A is in-flight and will time out.
      const pA = pool1.request('delay_A', ['a.json'], '', { timeoutMs: 250 });
      const pB = pool1.request('fresh_B', ['b.json'], '', { timeoutMs: 15000 });
      const [resA, resB] = await Promise.allSettled([pA, pB]);

      assert.equal(resA.status, 'rejected', '1: timed-out request A must reject');
      assert.equal(resA.reason && resA.reason.code, 'ETIMEDOUT', '1: request A error must have ETIMEDOUT code');
      assert.match(String(resA.reason && resA.reason.message), /timed out/i, '1: request A error must mention timeout');

      assert.equal(t1.spawned.length, 2, '1: queued request B must spawn a fresh worker #2 after worker #1 times out');
      assert.notEqual(t1.spawned[0].pid, t1.spawned[1].pid, '1: worker #2 must have a distinct OS PID from retired worker #1');
      assert.equal(t1.spawned[0].exited, true, '1: timed-out worker #1 must have exited before B completed');
      assert.equal(t1.spawned[0].child.killed, true, '1: timed-out worker #1 must have been killed');
      assert.equal(fs.existsSync(sentinel1), false, '1: killed worker #1 must never survive to write its delayed reply');

      assert.equal(resB.status, 'fulfilled', '1: queued request B must succeed on fresh worker #2');
      assert.equal(resB.value.status, 0, resB.value.out);
      const jsonB = JSON.parse(resB.value.stdout);
      assert.equal(jsonB.reqId, 3, '1: reqId must remain monotonic across worker replacement');
      assert.equal(jsonB.ok, true);
      assert.equal(jsonB.workerNum, 2, '1: request B must be served by fresh worker #2');
      assert.equal(jsonB.pid, t1.spawned[1].pid, '1: request B response PID must match worker #2');
      assert.equal(jsonB.tag, 'FRESH_OK_fresh_B', '1: request B must receive its own response, never stale A output');

      // Follow-up request C should reuse healthy worker #2.
      const resC = await pool1.request('reuse_C', ['c.json'], '');
      assert.equal(resC.status, 0, resC.out);
      const jsonC = JSON.parse(resC.stdout);
      assert.equal(t1.spawned.length, 2, '1: healthy worker #2 must be reused for request C');
      assert.equal(jsonC.reqId, 4);
      assert.equal(jsonC.workerNum, 2);
      assert.equal(jsonC.tag, 'FRESH_OK_reuse_C');

      const logEntries = fs.readFileSync(log1, 'utf8').trim().split(/\r?\n/).map(l => JSON.parse(l));
      const w1Logs = logEntries.filter(e => e.workerNum === 1);
      const w2Logs = logEntries.filter(e => e.workerNum === 2);
      assert.equal(w1Logs.some(e => e.root === 'fresh_B' || e.root === 'reuse_C'), false, '1: retired worker #1 must never receive B or C');
      assert.deepEqual(w2Logs.map(e => ({ reqId: e.reqId, root: e.root })), [
        { reqId: 3, root: 'fresh_B' },
        { reqId: 4, root: 'reuse_C' },
      ]);
    } finally {
      await pool1.close();
    }

    // ---- 2. Deterministic in-memory stream test: late delayed stdout emitted AFTER timeout never leaks into B ----
    const events = [];
    const fakeWorkers = [];
    const pool2 = createBatchAddWorkerPool({
      readyTimeoutMs: 5000,
      requestTimeoutMs: 5000,
      spawnWorker: () => {
        const num = fakeWorkers.length + 1;
        const fake = new EventEmitter();
        fake.pid = 90000 + num;
        fake.exitCode = null;
        fake.signalCode = null;
        fake.killed = false;
        fake.stdin = new PassThrough();
        fake.stdout = new PassThrough();
        fake.stderr = new PassThrough();
        fake.received = [];
        fake.stdoutListenersAtKill = null;
        fake.stderrListenersAtKill = null;
        fake.kill = () => {
          fake.killed = true;
          events.push(`w${num}_killed`);
          fake.stdoutListenersAtKill = fake.stdout.listenerCount('data');
          fake.stderrListenersAtKill = fake.stderr.listenerCount('data');
          setTimeout(() => {
            if (num === 1) {
              // Simulate a delayed reply flushing onto w1 stdout AFTER timeout and kill.
              events.push('w1_late_stdout_before_exit');
              fake.stdout.emit('data', '__BATCH_ADD_RESP__:' + JSON.stringify({ reqId: 1, ok: true, tag: 'LATE_A_LEAK' }) + '\n');
              fake.stdout.emit('data', '__BATCH_ADD_RESP__:' + JSON.stringify({ reqId: 2, ok: true, tag: 'LATE_FORGED_B_LEAK' }) + '\n');
            }
            fake.signalCode = 'SIGKILL';
            events.push(`w${num}_exited`);
            fake.emit('exit', null, 'SIGKILL');
            fake.emit('close', null, 'SIGKILL');
          }, 15);
          return true;
        };

        events.push(`w${num}_spawned`);
        let inBuf = '';
        fake.stdin.setEncoding('utf8');
        fake.stdin.on('data', (chunk) => {
          inBuf += chunk;
          let nl;
          while ((nl = inBuf.indexOf('\n')) !== -1) {
            const line = inBuf.slice(0, nl).replace(/\r$/, '');
            inBuf = inBuf.slice(nl + 1);
            if (!line.trim()) continue;
            const req = JSON.parse(line);
            fake.received.push(req);
            if (num === 1) {
              events.push('w1_received_A');
              // Deliberately do not reply before A's timeout fires.
            } else {
              events.push('w2_received_B');
              // Even while B is actively pending on w2, emit another late data chunk on w1 stdout.
              setTimeout(() => {
                fakeWorkers[0].stdout.emit('data', '__BATCH_ADD_RESP__:' + JSON.stringify({ reqId: req.reqId, ok: true, tag: 'LATE_CROSS_WORKER_LEAK' }) + '\n');
                events.push('w2_reply_B');
                fake.stdout.write('__BATCH_ADD_RESP__:' + JSON.stringify({ reqId: req.reqId, ok: true, tag: 'CLEAN_B_ON_W2' }) + '\n');
              }, 15);
            }
          }
        });
        fake.stdin.on('end', () => {
          if (fake.exitCode === null && fake.signalCode === null) {
            fake.exitCode = 0;
            fake.emit('exit', 0, null);
            fake.emit('close', 0, null);
          }
        });

        setImmediate(() => {
          fake.stdout.write('__BATCH_ADD_READY__\n');
        });
        fakeWorkers.push(fake);
        return fake;
      },
    });
    try {
      const pA2 = pool2.request('stall_A', ['a.json'], '', { timeoutMs: 40 });
      const pB2 = pool2.request('queued_B', ['b.json'], '', { timeoutMs: 5000 });
      const [resA2, resB2] = await Promise.allSettled([pA2, pB2]);

      assert.equal(resA2.status, 'rejected', '2: stalled A must reject on timeout');
      assert.equal(resA2.reason && resA2.reason.code, 'ETIMEDOUT');
      assert.equal(resB2.status, 'fulfilled', '2: queued B must succeed on fresh w2');
      assert.equal(resB2.value.status, 0);
      const parsedB2 = JSON.parse(resB2.value.stdout);
      assert.equal(parsedB2.reqId, 2);
      assert.equal(parsedB2.tag, 'CLEAN_B_ON_W2', '2: late stdout from retired w1 must never leak into B');
      assert.equal(fakeWorkers.length, 2);
      assert.equal(fakeWorkers[0].stdoutListenersAtKill, 0, '2: w1 stdout listener must be detached before kill');
      assert.equal(fakeWorkers[0].stderrListenersAtKill, 0, '2: w1 stderr listener must be detached before kill');
      assert.equal(fakeWorkers[0].received.length, 1);
      assert.equal(fakeWorkers[0].received[0].root, 'stall_A');
      assert.equal(fakeWorkers[1].received.length, 1);
      assert.equal(fakeWorkers[1].received[0].root, 'queued_B');

      const idxKill = events.indexOf('w1_killed');
      const idxExit = events.indexOf('w1_exited');
      const idxW2Spawn = events.indexOf('w2_spawned');
      assert.equal(idxKill !== -1 && idxExit !== -1 && idxW2Spawn !== -1, true, '2: missing lifecycle events: ' + events.join(','));
      assert.equal(idxKill < idxExit && idxExit < idxW2Spawn, true, '2: w1 must be retired, killed, and exited BEFORE w2 spawns: ' + events.join(' -> '));
    } finally {
      await pool2.close();
    }

    // ---- 3. Defense-in-depth reqId validation: mismatched & missing reqId reject, retire worker, and recover cleanly ----
    for (const badCase of [
      { mode: 'wrong_reqid', nextRoot: 'after_mismatch' },
      { mode: 'missing_reqid', nextRoot: 'after_missing' },
    ]) {
      const t3 = trackSpawned([badCase.mode, 'normal']);
      const pool3 = createBatchAddWorkerPool({ spawnWorker: t3.spawnWorker, readyTimeoutMs: 15000, requestTimeoutMs: 15000 });
      try {
        const pBad = pool3.request('bad_req', [], '');
        const pGood = pool3.request(badCase.nextRoot, [], '');
        const [rBad, rGood] = await Promise.allSettled([pBad, pGood]);

        assert.equal(rBad.status, 'rejected', `3 (${badCase.mode}): bad reqId response must fail closed`);
        assert.match(String(rBad.reason && rBad.reason.message), /reqId mismatch/i, `3 (${badCase.mode}): error must report reqId mismatch`);
        assert.equal(t3.spawned.length, 2, `3 (${badCase.mode}): misbehaving worker must be retired before successor`);
        assert.equal(t3.spawned[0].exited, true, `3 (${badCase.mode}): retired worker #1 must have exited`);

        assert.equal(rGood.status, 'fulfilled', `3 (${badCase.mode}): queued successor must succeed on fresh worker`);
        assert.equal(rGood.value.status, 0);
        const goodJson = JSON.parse(rGood.value.stdout);
        assert.equal(goodJson.reqId, 2);
        assert.equal(goodJson.workerNum, 2);
        assert.equal(goodJson.tag, 'FRESH_OK_' + badCase.nextRoot);
      } finally {
        await pool3.close();
      }
    }

    // ---- 4. Real PowerShell batch_add_worker.ps1 echoes strictly monotonic reqId on both ok and error responses ----
    const fxPs = createFixture(tmpRoot, 'batch-worker-reqid-ps');
    const psOk1 = await runBatchAddRequest(fxPs.vt, [], '');
    assert.equal(psOk1.status, 0, psOk1.out);
    const psJson1 = JSON.parse(psOk1.stdout);
    assert.equal(Number.isSafeInteger(psJson1.reqId) && psJson1.reqId > 0, true, '4: real PS worker must echo positive integer reqId');
    assert.equal(psJson1.ok, true);

    const psOk2 = await runBatchAddRequest(fxPs.vt, [], '');
    assert.equal(psOk2.status, 0, psOk2.out);
    const psJson2 = JSON.parse(psOk2.stdout);
    assert.equal(psJson2.reqId > psJson1.reqId, true, '4: real PS worker reqId must strictly increase');

    const psErr = await runBatchAddRequest(fxPs.vt, [path.join(fxPs.dir, 'nonexistent_spec_3547.json')], '');
    assert.equal(psErr.status, 1, '4: real PS worker error branch must echo matching reqId and resolve status 1 without crashing worker');
    assert.match(psErr.out, /nonexistent_spec_3547|Could not find|does not exist/i);

    const psOk3 = await runBatchAddRequest(fxPs.vt, [], '');
    assert.equal(psOk3.status, 0, psOk3.out);
    const psJson3 = JSON.parse(psOk3.stdout);
    assert.equal(psJson3.reqId > psJson2.reqId, true, '4: real PS worker must stay healthy after normal spec error');

    // ---- 5. Deterministic in-memory child regression (Codex sol R5): unconfirmed retirement fails queued & later requests closed with zero replacement spawn ----
    for (const tc of [
      { name: 'kill_returns_false', killBehavior: 'false', expectDetail: /kill returned false/i },
      { name: 'kill_throws', killBehavior: 'throw', expectDetail: /EPERM simulated/i },
    ]) {
      let spawnCount = 0;
      let killCalls = 0;
      const spawnedFakes = [];
      const poolUnconf = createBatchAddWorkerPool({
        readyTimeoutMs: 5000,
        requestTimeoutMs: 5000,
        retireGraceMs: 60,
        spawnWorker: () => {
          spawnCount++;
          const fake = new EventEmitter();
          fake.pid = 95000 + spawnCount;
          fake.exitCode = null;
          fake.signalCode = null;
          fake.killed = false;
          fake.stdin = new PassThrough();
          fake.stdout = new PassThrough();
          fake.stderr = new PassThrough();
          fake.received = [];
          fake.kill = () => {
            killCalls++;
            if (tc.killBehavior === 'throw') {
              throw new Error('EPERM simulated');
            }
            return false;
          };
          let inBuf = '';
          fake.stdin.setEncoding('utf8');
          fake.stdin.on('data', (chunk) => {
            inBuf += chunk;
            let nl;
            while ((nl = inBuf.indexOf('\n')) !== -1) {
              const line = inBuf.slice(0, nl).replace(/\r$/, '');
              inBuf = inBuf.slice(nl + 1);
              if (!line.trim()) continue;
              fake.received.push(JSON.parse(line));
              // Deliberately never reply and never emit exit/close.
            }
          });
          setImmediate(() => {
            fake.stdout.write('__BATCH_ADD_READY__\n');
          });
          spawnedFakes.push(fake);
          return fake;
        },
      });
      try {
        const pA5 = poolUnconf.request('unconfirmed_A', ['a.json'], '', { timeoutMs: 30 });
        const pB5 = poolUnconf.request('queued_B', ['b.json'], '', { timeoutMs: 5000 });
        const [resA5, resB5] = await Promise.allSettled([pA5, pB5]);

        assert.equal(resA5.status, 'rejected', `5 (${tc.name}): timed-out request A must reject`);
        assert.equal(resA5.reason && resA5.reason.code, 'ETIMEDOUT', `5 (${tc.name}): request A must reject with ETIMEDOUT`);
        assert.match(String(resA5.reason && resA5.reason.message), /timed out/i);

        assert.equal(resB5.status, 'rejected', `5 (${tc.name}): queued request B must reject fail-closed when retired worker exit is unconfirmed`);
        assert.equal(resB5.reason && resB5.reason.code, 'ERETIREFAIL', `5 (${tc.name}): queued request B must reject with ERETIREFAIL`);
        assert.match(String(resB5.reason && resB5.reason.message), /retirement failed: child exit not confirmed/i);
        assert.match(String(resB5.reason && resB5.reason.message), tc.expectDetail);
        assert.equal(spawnCount, 1, `5 (${tc.name}): ZERO replacement worker may spawn when retired worker termination is unconfirmed`);
        assert.equal(killCalls, 1, `5 (${tc.name}): kill() must be attempted once on stalled worker`);
        assert.equal(spawnedFakes[0].received.length, 1);
        assert.equal(spawnedFakes[0].received[0].root, 'unconfirmed_A');

        // Subsequent requests on the poisoned pool must also reject fail-closed with zero replacement spawn.
        const [resC5] = await Promise.allSettled([poolUnconf.request('subsequent_C', ['c.json'], '', { timeoutMs: 5000 })]);
        assert.equal(resC5.status, 'rejected', `5 (${tc.name}): subsequent request C on poisoned pool must reject fail-closed`);
        assert.equal(resC5.reason && resC5.reason.code, 'ERETIREFAIL');
        assert.match(String(resC5.reason && resC5.reason.message), /retirement failed: child exit not confirmed/i);
        assert.equal(spawnCount, 1, `5 (${tc.name}): subsequent request C must still spawn ZERO replacement worker`);
      } finally {
        await poolUnconf.close();
      }
    }
  }, 1);
  ({ passed, failed } = await runRegisteredTests());
} finally {
  await closeBatchAddWorker();
  fs.rmSync(tmpRoot, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
}

console.log(failed
  ? `FAIL: waiter_loop_tests had ${failed} failure(s) of ${passed + failed}`
  : `PASS: waiter_loop_tests passed all ${passed} Windows PS 5.1 / daemon fixture group(s)`);
process.exit(failed ? 1 : 0);
}

main().catch(err => {
  console.error('FAIL waiter_loop_tests unhandled: ' + (err && err.stack ? err.stack : String(err)));
  process.exit(1);
});
