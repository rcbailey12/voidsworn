'use strict';
// Issue 1194: test this checkout's tmo.bat, never the PC's installed tools_live copy.
process.env.TMO_OWN_COPY = '1';
// Issue 2832: smoke can run inside a live Codex warm slot. These fixtures use their own TEMP checkouts.
delete process.env.CODEX_SLOT_ATTEMPT;
// Exercise the batch default even when the caller selected another model.
delete process.env.CODEX_MODEL;
delete process.env.OJ_SLOTS;
delete process.env.OJ_SLOT_KIND;
// Issue 687: actual Windows .bat runs against tiny local Git fixtures and stub agents.
// Issue 722 extends it: the resolved-model stamp, the free-space floor and the Board hashes check (audit 706
// findings 6 and 7), all in test mode through the same entry points.
// Fixture objects are test data written directly to TEMP. Accounting fault cases preserve commits to local TEMP remotes only.
const fs = require('fs');
const os = require('os');
const path = require('path');
const { pathToFileURL } = require('url');
const crypto = require('crypto');
const zlib = require('zlib');
const { spawnSync, spawn } = require('child_process');
const assert = require('assert');
const { TABLE_PATHS, formatTables, seal, mergeTables } = require('../../godot/rules/tools/table_layout');
const here = __dirname;
require('./runner_timing_report').selfTest();
const read = p => fs.readFileSync(p, 'utf8');
const write = (p, s) => { fs.mkdirSync(path.dirname(p), { recursive: true }); fs.writeFileSync(p, s); };
let passed = 0;
const started = Date.now();
function pass(s) {
  passed++;
  console.log('PASS ' + s + ' (elapsed ' + ((Date.now() - started) / 1000).toFixed(2) + ' s)');
}
// Run on every CI host: both entry points must use all five shared steps, and the task must carry resume context.
for (const name of ['work_issue', 'codex_issue']) {
  const bat = read(path.join(here, name + '.bat'));
  assert(/setlocal\r?\nset "PYTHONDONTWRITEBYTECODE=1"/.test(bat), name + ' must disable Python bytecode before runner and agent steps');
  for (const step of ['init', 'wait', 'announce', 'checkout', 'preflight', 'finish']) assert(bat.includes('%COMMON% ' + step + ' '), name + ' missing ' + step);
  assert(bat.indexOf('%COMMON% announce ') < bat.indexOf('%COMMON% checkout '), name + ' must claim before checkout');
  for (const step of ['space', 'hashcheck', 'model']) assert(bat.includes('%COMMON% ' + step + ' '), name + ' missing issue 722 step ' + step);
  assert(bat.includes('%COMMON% checks-run ') && bat.includes('smoke-checks "%O%"'), name + ' must use guarded smoke');
  assert(!/git clone .*https:|git clean -fd/.test(bat), name + ' bypasses safe checkout');
  const brief = read(path.join(here, name + '.ps1'));
  assert(brief.includes('$resume'), name + ' missing task resume note');
  assert.match(brief, /^\$tierBrief$/m, name + ' must use tier-specific check instructions');
  assert.doesNotMatch(brief, /Both must PASS|Standing checks: node|The standing checks run with:/i);
}
// Issue 873: the Codex task must forbid workflow edits, because the PC token has no workflow scope and a full run is
// refused at push time. The CI change goes in the report instead.
assert(read(path.join(here, 'codex_issue.ps1')).includes('Never edit anything under .github/workflows'), 'codex_issue.ps1 prompt must forbid .github/workflows edits');
assert(read(path.join(here, 'stop_run.ps1')).includes('function Test-DispatchWrapperCommandLine'), 'stop_run.ps1 must validate wrapper command lines for queue dispatches');
assert(!read(path.join(here, 'stop_run.ps1')).includes('\u2014'), 'stop_run.ps1 must not contain em dashes');
pass('Codex task prompt forbids .github/workflows edits (issue 873)');
assert(read(path.join(here, 'chain_issue.bat')).includes('set "PC_WAIT_FOR=%~1"'));
assert(read(path.join(here, 'work_issue.bat')).includes('min_free_gb and janitor_free_gb optionally override the disk defaults in facts.json'));
assert(read(path.join(here, 'runner_common.ps1')).includes('PC_TEST_SPACE_FREE_MB') && read(path.join(here, 'runner_common.ps1')).includes('PC_TEST_HASHES'), 'runner_common.ps1 must carry the 722 test knobs');
// The Git helper must call the program, never its own name: PowerShell resolves functions first, so $exe = 'git' recursed
// until the call depth overflowed on the first live run (Nov 15) while the test stub path passed.
// Log must never throw when result.txt is held open by the calling .bat's redirect (Nov 15, Kimi 371's push stopped).
assert(/function Log\(\$line\) \{\s*try \{ Add-Content[^\n]*-ErrorAction Stop \} catch \{ \}/.test(read(path.join(here, 'runner_common.ps1'))), 'runner_common Log must not throw on a locked result.txt');
assert(/\$exe = 'git\.exe'/.test(read(path.join(here, 'runner_common.ps1'))) && !/\$exe = 'git'[;\s]/.test(read(path.join(here, 'runner_common.ps1'))), 'runner_common Git helper must run git.exe');
assert(/\$limit = 600\.0/.test(read(path.join(here, 'runner_common.ps1'))), 'checkout preservation must allow ten minutes');
assert(!read(path.join(here, 'runner_common.ps1')).includes('godot/fx/munition_bodies'), 'Reuse-Caches never counts a munition image as rebuildable: the glbs keep their maps embedded (Artoo on PR 1529)');
pass('shared runner contract, chain launcher and issue 722 start checks');
// Issue 914: lookup order and logging belong to Invoke-Gh, including the board audit.
const shared = read(path.join(here, 'runner_common.ps1'));
const ghLookup = shared.slice(shared.indexOf('function Invoke-Gh('), shared.indexOf('function Status-Body('));
assert(ghLookup.indexOf('Get-Command $exe') < ghLookup.indexOf("relative = 'GitHub CLI/gh.exe'"));
assert(ghLookup.indexOf("relative = 'GitHub CLI/gh.exe'") < ghLookup.indexOf("relative = 'Programs/GitHub CLI/gh.exe'"));
assert(ghLookup.includes('if (-not $command -and -not $test)'), 'test gh must never fall through to a real install');
assert(ghLookup.includes('Log "GitHub CLI: $exe"'), 'log the selected executable');
assert(ghLookup.includes('GitHub CLI gh is missing; install it and run gh auth login before starting PC jobs'));
pass('GitHub CLI lookup uses PATH, ProgramFiles, then LOCALAPPDATA and keeps the missing-tool refusal');
const workBat = read(path.join(here, 'work_issue.bat'));
const codexBat = read(path.join(here, 'codex_issue.bat'));
const newLanes = [['E', 'build_f', 'board_e'], ['F', 'build_g', 'board_f'], ['G', 'build_h', 'board_g'], ['H', 'build_i', 'board_h'], ['I', 'build_j', 'board_i'], ['J', 'build_k', 'board_j'], ['K', 'build_l', 'board_k'], ['L', 'build_m', 'board_l']];
for (const [lane, build, board] of newLanes) {
  assert.deepEqual(require('./gpu_slots').laneForBuild(build), { lane, board, codeOnly: lane });
  assert(workBat.replace(/\r\n/g, '\n').includes(`echo %R%| findstr /i /c:"${board}" >nul\nif not errorlevel 1 set "PC_GPU_LANE=${lane}"`));
}
pass('Codex E to L use separate tools and boards and pass the code-only GPU flag');
const lean = JSON.parse(read(path.join(here, 'work/opencode_lean.json')));
const mock = JSON.parse(read(path.join(here, 'work/opencode_mock.json')));
const openaiDefault = 'openai/gpt-6.2-sol';
const openaiReview = 'openai/gpt-6.1-terra';
assert(workBat.includes('"MODEL=' + openaiDefault + '"'));
assert(workBat.includes('if /i "%ARM%"=="openai" set "OPENCODE_CONFIG=%T%work\\opencode_lean.json"'));
assert(workBat.includes('if /i "%ARM%"=="openai" set "OPENCODE_DISABLE_DEFAULT_PLUGINS=1"'));
assert.equal(lean.provider.openai.options.baseURL, 'https://api.openai.com/v1');
assert.equal(lean.provider.openai.options.apiKey, '{env:VOIDSWORN_OPENAI_API_KEY}');
assert.equal(lean.tools.task, false);
assert.equal(mock.provider.openai.options.baseURL, 'http://127.0.0.1:8765/v1');
assert.equal(lean.provider.openai.npm, '@ai-sdk/openai');
assert.equal(mock.provider.openai.npm, lean.provider.openai.npm);
assert.deepEqual(mock.provider.openai.models, lean.provider.openai.models);
for (const id of [openaiDefault, 'openai/gpt-6.1-sol', openaiReview]) {
  const model = lean.provider.openai.models[id.split('/')[1]];
  assert.equal(model.reasoning, true);
  for (const effort of ['low', 'medium', 'high', 'max']) assert.equal(model.variants[effort].reasoningEffort, effort);
}
assert(!/(?:getkey|setx|set)\s+"?OPENAI_API_KEY\b/i.test(workBat));
const openaiKeyBat = read(path.join(here, 'openai_api_key.bat'));
assert(openaiKeyBat.includes("SetEnvironmentVariable('VOIDSWORN_OPENAI_API_KEY', $key, 'User')"));
assert(!/setx\s+OPENAI_API_KEY\b/i.test(openaiKeyBat));
pass('OpenAI arm defaults, isolated key name, lean config and local stand-in config');
// Issue 4276: OpenCode 1.19.5 has no built-in Claude 5.6 entry. Without reasoning it drops --variant with no error, and
// without the raised cap it sends max_tokens 32000 whatever the output limit says.
const claudeModels = JSON.parse(read(path.join(here, 'work/opencode.json'))).provider.anthropic.models;
for (const arm of ['opus', 'sonnet']) {
  const id = 'claude-' + arm + '-5-6', model = claudeModels[id];
  assert(workBat.includes('if /i "%ARM%"=="' + arm + '" set "MODEL=anthropic/' + id + '"'));
  assert(workBat.includes('if /i "%ARM%"=="' + arm + '" set "EFFORT_LEVELS=' + Object.keys(model.variants).join(' ') + '"'));
  assert.equal(model.reasoning, true);
  assert.equal(model.limit.output, 128000);
  for (const effort of ['low', 'medium', 'high', 'xhigh', 'max']) {
    assert.equal(model.variants[effort].effort, effort);
    assert.equal(model.variants[effort].thinking.type, 'adaptive');
  }
}
assert.deepEqual(lean.provider.anthropic.models, claudeModels);
assert.deepEqual(mock.provider.anthropic.models, claudeModels);
assert(workBat.includes('for %%A in (opus sonnet) do if /i "%ARM%"=="%%A" set "OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX=128000"'));
assert(workBat.includes('"%OC%" run --auto --format json -m %MODEL% %VARIANT% --dir'), 'the agent launch passes the effort');
pass('Claude 5.6 arms: explicit reasoning, five efforts and 128000 output in all three configs');
const checkoutCode = shared.slice(shared.indexOf("elseif ($mode -eq 'checkout')"), shared.indexOf("elseif ($mode -eq 'base')"));
assert(checkoutCode && !/['"](?:reset|clean|--force)['"]/.test(checkoutCode), 'checkout reuse must never discard working tree bytes');
function testTableLayout() {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), 'table-2380-'));
  const git = (...args) => {
    const r = spawnSync('git', ['-C', repo, '-c', 'core.autocrlf=false', '-c', 'commit.gpgsign=false', ...args], { encoding: 'utf8', windowsHide: true });
    assert.equal(r.status, 0, r.error || r.stderr || r.stdout);
  };
  try {
    git('init', '-q', '-b', 'main');
    git('config', 'user.name', 'Fixture');
    git('config', 'user.email', 'fixture@example.invalid');
    const docs = TABLE_PATHS.map(p => {
      const raw = read(path.resolve(here, '../..', p));
      const doc = JSON.parse(raw);
      assert.equal(raw.replace(/\r\n/g, '\n'), formatTables(doc), p);
      assert.equal(doc.sha256, seal(doc.tables), p);
      write(path.join(repo, p), raw);
      const tableKey = doc.tables.W ? 'W' : 'NODE_INFO';
      const keys = Object.keys(doc.tables[tableKey]);
      const [first] = keys;
      const last = keys.at(-1);
      return { p, doc, tableKey, first, last };
    });
    git('add', '.'); git('commit', '-qm', 'base'); git('switch', '-qc', 'other');
    const edit = key => {
      for (const { p, doc, tableKey, first, last } of docs) {
        const copy = structuredClone(doc);
        copy.tables[tableKey][key === 'first' ? first : last].mergeProof = key;
        write(path.join(repo, p), formatTables(copy));
      }
      git('commit', '-qam', key);
    };
    // A single document seal is shared by all entries. Reseal once after the plain Git merge.
    edit('first'); git('switch', '-q', 'main'); edit('last'); git('merge', '--no-edit', 'other');
    for (const { p, doc, tableKey, first, last } of docs) {
      doc.tables[tableKey][first].mergeProof = 'first';
      doc.tables[tableKey][last].mergeProof = 'last';
      const merged = JSON.parse(read(path.join(repo, p)));
      assert.deepStrictEqual(merged, doc);
      merged.sha256 = seal(merged.tables);
      write(path.join(repo, p), formatTables(merged));
      assert.equal(JSON.parse(read(path.join(repo, p))).sha256, seal(doc.tables));
    }
    pass('plain Git merges different rows in both tables, then the merged contents reseal');
    // Issue 4099: table_layout.js merge must reject introducing a key shared with the sibling table file.
    const dupRepo = fs.mkdtempSync(path.join(os.tmpdir(), 'table-dup-4099-'));
    const dgit = (...args) => spawnSync('git', ['-C', dupRepo, '-c', 'core.autocrlf=false', '-c', 'commit.gpgsign=false', ...args], { encoding: 'utf8', windowsHide: true });
    try {
      assert.equal(dgit('init', '-q', '-b', 'main').status, 0);
      assert.equal(dgit('config', 'user.name', 'Fixture').status, 0);
      assert.equal(dgit('config', 'user.email', 'fixture@example.invalid').status, 0);
      const writeSealed = (rel, t) => write(path.join(dupRepo, rel), formatTables({ sha256: seal(t), tables: t }));
      writeSealed(TABLE_PATHS[0], { W: { a: 1 } });
      writeSealed(TABLE_PATHS[1], { NODE_INFO: { battle: { n: 'Battle' } } });
      assert.equal(dgit('add', '.').status, 0);
      assert.equal(dgit('commit', '-qm', 'base').status, 0);
      assert.equal(dgit('switch', '-qc', 'other').status, 0);
      writeSealed(TABLE_PATHS[1], { NODE_INFO: { battle: { n: 'Battle' } }, W: { a: 1 } });
      assert.equal(dgit('commit', '-qam', 'dup-key').status, 0);
      assert.equal(dgit('switch', '-q', 'main').status, 0);
      writeSealed(TABLE_PATHS[1], { NODE_INFO: { battle: { n: 'Fight' } } });
      assert.equal(dgit('commit', '-qam', 'main-edit').status, 0);
      assert.notEqual(dgit('merge', '--no-edit', 'other').status, 0);
      const mergeRun = spawnSync(process.execPath, [path.resolve(here, '../../godot/rules/tools/table_layout.js'), 'merge', 'ours', TABLE_PATHS[1]], {
        cwd: dupRepo, encoding: 'utf8', windowsHide: true,
      });
      assert.notEqual(mergeRun.status, 0, 'table_layout.js merge must fail on overlapping sibling key');
      assert.match(mergeRun.stderr, /merged tables overlap.*W/);
      pass('table_layout.js merge rejects overlapping keys against the sibling table file');
    } finally {
      fs.rmSync(dupRepo, { recursive: true, force: true });
    }
    // Artoo on 2387: two different edits to one entry (or edit vs delete) must never be auto-picked.
    const sealed = t => ({ sha256: seal(t), tables: t });
    const start = sealed({ W: { first: 0, same: 0, last: 0 } });
    const joined = mergeTables(start, sealed({ W: { first: 1, same: 0, last: 0 } }), sealed({ W: { first: 0, same: 0, last: 2 } }));
    assert.deepStrictEqual(joined.tables.W, { first: 1, same: 0, last: 2 });
    for (const other of [{ W: { first: 0, same: 2, last: 0 } }, { W: { first: 0, last: 0 } }]) {
      assert.throws(() => mergeTables(start, sealed({ W: { first: 0, same: 1, last: 0 } }), sealed(other)), /tables\.W\.same/);
    }
    pass('the table helper combines disjoint entry edits and leaves a same-entry clash for the agent, naming it');
  } finally {
    const checked = fs.realpathSync(repo);
    assert.equal(path.dirname(checked), fs.realpathSync(os.tmpdir()));
    assert(path.basename(checked).startsWith('table-2380-'));
    fs.rmSync(checked, { recursive: true, force: true });
  }
}
// Local smoke passes the same staged tree comparison it uses for the other checks.
// Hosted standing checks call this script without args and still run the full matrix.
const smokeRange = process.argv.includes('--smoke') ? process.argv[process.argv.indexOf('--smoke') + 1] || '' : null;
let smokeCases = null;
if (smokeRange !== null) {
  assert.match(smokeRange, /^(?:[0-9a-f]{40}|[0-9a-f]{64})\.\.(?:[0-9a-f]{40}|[0-9a-f]{64})$/);
  const diff = spawnSync('git', ['diff', '--name-only', '--no-renames', '-z', smokeRange, '--'], {
    cwd: path.resolve(here, '../..'), encoding: 'utf8', windowsHide: true,
  });
  assert.equal(diff.status, 0, diff.error || diff.stderr);
  const changed = diff.stdout.split('\0');
  const has = (...names) => names.some(name => changed.includes('tools/pc/' + name));
  const sharedFixture = has('runner_common.ps1', 'runner_selftest.js', 'runner_selftest_shell.js');
  const launcher = has('codex_issue.bat', 'codex_issue.ps1', 'work_issue.bat', 'work_issue.ps1');
  smokeCases = [
    [sharedFixture || launcher, testSmokeDryRun],
    [sharedFixture || launcher, testSparseDelivery],
    [sharedFixture || launcher || has('run_timeout.ps1', 'tmo.bat'), testSmokePreflight],
    [sharedFixture || launcher || has('run_timeout.ps1', 'tmo.bat'), testSandboxHandoff],
    [sharedFixture || launcher || has('chain_issue.bat'), testChainRelease],
    [has('stop_run.ps1', 'stop_run.bat', 'runner_common.ps1', 'queue_1202.ps1', 'run_timeout.ps1'), testStopRun],
  ].filter(([selected]) => selected).map(([, check]) => check);
  if (changed.includes('godot/rules/tools/table_layout.js')) testTableLayout();
} else testTableLayout();
if (process.platform !== 'win32') {
  console.log('SKIP Windows fault matrix: run tools/pc/runner_selftest.bat on the PC');
  process.exit(0);
}
if (smokeCases && !smokeCases.length) {
  console.log('PASS static runner contract; no changed inputs to the smoke cases');
  process.exit(0);
}
// The lane can write to its own TEMP. Keep the fixture path short for PowerShell's Add-Type compiler.
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'r-'));
// Issue 2657: cap concurrent runner entry trees at 8 so 11 busy PC lanes do not thrash warm PowerShell hosts or timeouts.
const concurrency = 8;
// Issue 1739: a loaded lane hit the 180 s entry limit during an OpenAI fixture's final reporting.
const entryTimeout = 360000;
// The held agent stays parked while another full fixture run reaches its final status.
const agentHoldTimeout = 120000;
const testChildren = [];
const testPidFiles = [];
const gh = require('./runner_claim_fixture')(root);
console.log('Evidence: ' + root);
const timings = [];
function recordTiming(step, start, code) {
  const timing = { step, seconds: (Date.now() - start) / 1000, code };
  timings.push(timing);
  fs.appendFileSync(path.join(root, 'timings.jsonl'), JSON.stringify(timing) + '\n');
}
function run(exe, args, env = {}, cwd = root, timeout = 90000) {
  const start = Date.now();
  const p = spawnSync(exe, args, { cwd, env: { ...process.env, ...env }, encoding: 'utf8', windowsHide: true, windowsVerbatimArguments: /cmd\.exe$/i.test(exe), timeout });
  const script = args.indexOf('-File');
  const step = script >= 0 ? path.basename(args[script + 1]) + ':' + args[script + 2] :
    /^git(?:\.exe)?$/i.test(path.basename(exe)) ? 'git:' + (args[0] === '-C' ? args[2] : args[0]) : path.basename(exe);
  recordTiming(step, start, p.status);
  if (p.error) throw p.error;
  return { code: p.status, text: (p.stdout || '') + (p.stderr || '') };
}
let shell;
async function runScript(name, args, env) {
  const start = Date.now();
  const result = await shell.run(path.join(here, name), args, env, root);
  recordTiming(name + ':' + args[0], start, result.code);
  return result;
}
const ps = (args, env) => runScript('runner_common.ps1', args, env);
const entryQueue = [];
let activeEntries = 0;
function startEntries() {
  while (activeEntries < concurrency && entryQueue.length) {
    activeEntries++;
    entryQueue.shift()();
  }
}
function runEntryPoint(cmd, env) {
  return new Promise((resolve, reject) => {
    entryQueue.push(() => launchEntryPoint(cmd, env).then(resolve, reject).finally(() => {
      activeEntries--;
      startEntries();
    }));
    startEntries();
  });
}
function launchEntryPoint(cmd, env) {
  const start = Date.now();
  return new Promise((resolve, reject) => {
    const child = spawn(process.env.COMSPEC, ['/d', '/s', '/c', cmd], {
      cwd: root, env: { ...process.env, ...shell.env, ...env }, windowsHide: true, windowsVerbatimArguments: true, timeout: entryTimeout
    });
    testChildren.push(child);
    let text = '', error;
    child.stdout.on('data', b => text += b); child.stderr.on('data', b => text += b);
    child.once('error', e => { error = e; });
    child.once('close', (code, signal) => {
      recordTiming('runner entry point', start, code);
      if (error) reject(error);
      else if (signal) reject(new Error(`Runner entry point stopped by ${signal} after ${Date.now() - start} ms (${cmd})\n${text}`));
      else resolve({ code, text });
    });
  });
}
// Let active fixtures finish writing their evidence before propagating a failure.
async function parallel(items, check) {
  const results = await Promise.allSettled(items.map(check));
  const failed = results.find(r => r.status === 'rejected');
  if (failed) throw failed.reason;
}
async function waitFor(condition, milliseconds) {
  const deadline = Date.now() + milliseconds;
  while (!condition() && Date.now() < deadline) await new Promise(resolve => setTimeout(resolve, 25));
  return condition();
}
async function waitForFixtureReady(hold, running, message) {
  const ready = hold + '.ready';
  let watcher;
  try {
    await Promise.race([
      new Promise((resolve, reject) => {
        const check = () => { if (fs.existsSync(ready)) resolve(); };
        watcher = fs.watch(path.dirname(hold), check);
        watcher.on('error', reject);
        check();
      }),
      running.then(run => { throw run.error || new Error(message + '\n' + run.text + run.result); })
    ]);
  } finally {
    watcher?.close();
  }
}
const source = path.join(root, 'upstream.git');
assert.equal(run('git', ['init', '--bare', '-q', source]).code, 0);
function object(type, value, repo) {
  const b = Buffer.isBuffer(value) ? value : Buffer.from(value);
  const raw = Buffer.concat([Buffer.from(type + ' ' + b.length + '\0'), b]);
  const id = crypto.createHash('sha1').update(raw).digest('hex');
  write(path.join(repo, 'objects', id.slice(0, 2), id.slice(2)), zlib.deflateSync(raw));
  return id;
}
function tree(files, repo) {
  const entries = new Map();
  for (const [file, value] of Object.entries(files)) {
    const [name, ...rest] = file.split('/');
    if (!rest.length) entries.set(name, value);
    else {
      if (!entries.has(name)) entries.set(name, {});
      entries.get(name)[rest.join('/')] = value;
    }
  }
  const sortName = ([name, value]) => Buffer.from(name + (typeof value === 'object' ? '/' : ''));
  return object('tree', Buffer.concat([...entries].sort((a, b) => Buffer.compare(sortName(a), sortName(b))).map(([name, value]) => {
    const dir = typeof value === 'object';
    return Buffer.concat([Buffer.from((dir ? '40000 ' : '100644 ') + name + '\0'), Buffer.from(dir ? tree(value, repo) : object('blob', value, repo), 'hex')]);
  })), repo);
}
function fixtureCommit(files, parent, note = '', repo = source) {
  return object('commit', 'tree ' + tree(files, repo) + '\n' + (parent ? 'parent ' + parent + '\n' : '') +
    'author Runner fixture <fixture@example.invalid> 1700000000 +0000\ncommitter Runner fixture <fixture@example.invalid> 1700000000 +0000\n\nTest fixture\n' + note, repo);
}
const base = fixtureCommit({ 'progress.txt': 'base\n' });
const partial = fixtureCommit({ 'progress.txt': 'from partial\n' }, base,
  '\n## Runner resume note (issue 818)\nStop reason: STALLED after 30 min\nChanged files: progress.txt\nLast log lines: saved work before stopping\n## End runner resume note\n');
const conflicting = fixtureCommit({ 'progress.txt': 'conflicting main\n' }, base);
const otherSeatTip = fixtureCommit({ 'progress.txt': 'base\n', 'other-seat.txt': 'from the other seat\n' }, base);
write(path.join(source, 'HEAD'), 'ref: refs/heads/main\n');
write(path.join(source, 'refs/heads/main'), base + '\n');
write(path.join(source, 'refs/heads/opus/issue-687'), otherSeatTip + '\n');
const arms = ['opus', 'sonnet', 'openai', 'deepseek', 'kimi', 'kimicode', 'codex'];
for (const arm of arms) write(path.join(source, 'refs/heads', (arm === 'codex' ? 'codex/issue-687' : 'work/issue-687-' + arm) + '-partial'), partial + '\n');
function fixtureSource(label) {
  const copy = path.join(root, label + '.git');
  fs.cpSync(source, copy, { recursive: true });
  return copy;
}
const agent = path.join(root, 'stub agent.bat');
const gitStub = path.join(root, 'stub git.bat');
write(agent, '@echo off\r\n"' + process.execPath + '" "' + path.join(root, 'agent.js') + '" %*\r\nexit /b %ERRORLEVEL%\r\n');
write(path.join(root, 'agent.js'), `
const fs = require('fs'), path = require('path');
const a = process.argv.slice(2), probe = a.some(s => s.includes('Reply with exactly RUNNER_READY.'));
if (process.env.PYTHONDONTWRITEBYTECODE !== '1') process.exit(36);
const db = JSON.parse(fs.readFileSync(process.env.PC_TEST_GH_DB, 'utf8'));
if (!db.running || !db.comments.some(c => c.body.includes('Runner status: running') && c.body.includes('- Run: '))) process.exit(34);
if (probe) {
  fs.appendFileSync(process.env.PC_TEST_TRACE, JSON.stringify(a) + '\\n');
  if (process.env.STUB_PROBE_LOG) {
    console.log(process.env.STUB_PROBE_LOG);
    process.exit(Number(process.env.STUB_PROBE_EXIT || 0));
  }
  if (process.env.STUB_AUTH_FAIL === '1') {
    console.log(JSON.stringify({type:'error',error:{message:process.env.STUB_REASON}})); process.exit(0);
  }
  const retry = a[0] === 'exec' && path.basename(a[a.indexOf('-C') + 1]) === 'preflight-retry';
  if (process.env.STUB_PROBE_TIMEOUT === '1' || (process.env.STUB_PROBE_TIMEOUT === 'first' && !retry) ||
      (process.env.STUB_PROBE_TIMEOUT === 'first-run' && process.env.PC_CODEX_ATTEMPT === '1')) {
    fs.writeFileSync(process.env.PC_TEST_TRACE + (retry ? '.retry.pid' : '.pid'), String(process.pid));
    console.log('fixture probe hung');
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,15000);
  }
  if (a[0] === 'run') {
    console.log(JSON.stringify({type:'step_finish',part:{tokens:{input:100,output:10,reasoning:3,cache:{read:20,write:0}}}}));
    console.log(JSON.stringify({type:'text',part:{text:'RUNNER_READY'}}));
  }
  else if (a[0] === 'exec') { fs.writeFileSync(a[a.indexOf('-o') + 1], 'RUNNER_READY'); console.log('stub codex'); }
  else console.log('RUNNER_READY');
} else {
  if (!process.env.PC_RUN_SCRATCH || process.env.TEMP !== process.env.PC_RUN_SCRATCH ||
      process.env.TMP !== process.env.TEMP || process.env.TMPDIR !== process.env.TEMP) process.exit(38);
  fs.writeFileSync(path.join(process.env.TEMP, 'agent-scratch.txt'), 'owned by the fixture');
  if (process.env.ARM === 'openai') fs.writeFileSync(process.env.PC_TEST_TRACE + '.agent', JSON.stringify(a));
  const task = fs.existsSync('CODEX_TASK.md') ? 'CODEX_TASK.md' : 'WORK_TASK.md';
  const brief = fs.readFileSync(task, 'utf8');
  if (process.env.STUB_REVIEW) {
    const marker = /<!-- voidsworn-review-run: [0-9a-f]{32} -->/.exec(brief)?.[0];
    const evidence = /needed after the run in "([^"]+)" outside the checkout/.exec(brief)?.[1];
    if (!marker || !evidence || brief.includes('Link them as shots/')) process.exit(38);
    const scratch = process.env.TEMP;
    const out = process.env.O;
    if (!out || !path.isAbsolute(evidence) || path.dirname(evidence) !== out ||
        evidence.toLowerCase().startsWith(process.cwd().toLowerCase() + path.sep)) process.exit(38);
    if (task === 'CODEX_TASK.md' && process.env.REVIEW_DIR_ARG !== '--add-dir "' + evidence + '"') process.exit(38);
    fs.writeFileSync(path.join(evidence, 'review.png'), 'fixture screenshot');
    fs.writeFileSync(path.join(evidence, 'review.log'), 'fixture evidence');
    const receipt = path.join(scratch, 'comment.json');
    fs.writeFileSync(receipt, JSON.stringify({body: 'APPROVE at fixture tip' + (process.env.STUB_REVIEW === 'stale' ? '' : '\\n' + marker)}));
    const target = process.env.STUB_REVIEW === 'wrong-pr' ? 2503 : 2502;
    const reply = require('child_process').spawnSync('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
      process.env.PC_TEST_GH, 'api', '--method', 'POST', 'repos/rcbailey12/voidsworn/issues/' + target + '/comments', '--input', receipt], {encoding:'utf8'});
    if (reply.status !== 0) { console.error(reply.error || reply.stdout + reply.stderr); process.exit(38); }
    fs.writeFileSync(path.join(out, 'last.md'), 'Local evidence: review.png\\n');
  }
  const expectResume = process.env.STUB_EXPECT_FRESH !== '1';
  const gpuStop = process.env.STUB_GPU_STOP;
  const firstGpuStop = gpuStop && process.env.PC_CODEX_ATTEMPT === '1';
  const resumingGpuWork = gpuStop === 'with-edits' && process.env.PC_CODEX_ATTEMPT === '2';
  if (brief.includes('OLD BRIEF MUST NOT REACH AGENT')) process.exit(35);
  if (brief.includes('Resumed by merging') !== expectResume) process.exit(31);
  if (brief.includes('saved work before stopping') !== (expectResume && !resumingGpuWork)) process.exit(33);
  if (resumingGpuWork && fs.readFileSync('before-gpu-wait.txt','utf8') !== 'work before waiting') process.exit(33);
  const clash = process.env.STUB_EXPECT_CLASH;
  if (clash) {
    const git = (...args) => require('child_process').execFileSync('git', args, { encoding: 'utf8' });
    const note = brief.split(/\\r?\\n/).find(s => s.startsWith('Step one:'));
    const progress = fs.readFileSync('progress.txt', 'utf8');
    if (!note || !note.includes(clash + ' was merged into this branch') || !note.includes('these files clash: progress.txt') ||
        !note.includes('commit the merge before any other work') || !brief.includes('Commit only a merge explicitly assigned') ||
        !progress.includes('<<<<<<<') || git('diff', '--name-only', '--diff-filter=U').trim() !== 'progress.txt') process.exit(32);
    if (process.env.STUB_RESOLVE_CLASH === '1') {
      fs.writeFileSync('progress.txt', 'from partial and conflicting main\\n');
      git('add', 'progress.txt');
      git('-c', 'commit.gpgsign=false', 'commit', '-m', 'Merge both sides\\n\\nRefs #687');
      const next = /^After committing step one, merge the saved .* at ([a-f0-9]{40}) before working/m.exec(brief);
      if (!next) process.exit(32);
      git('-c', 'commit.gpgsign=false', 'merge', '--no-edit', next[1]);
    }
  } else if (fs.readFileSync('progress.txt','utf8') !== 'from partial\\n') process.exit(32);
  if (process.env.STUB_TABLE_RESEALED === '1' && (!brief.includes('runner merged and resealed the tables entry by entry') ||
      fs.existsSync('.git/MERGE_HEAD') || brief.includes('Step one:'))) process.exit(32);
  if (process.env.STUB_LEFTOVER_MARKER === '1') fs.writeFileSync('marker.txt', '<<<<<<< side\\n');
  if (firstGpuStop && gpuStop === 'with-edits') fs.writeFileSync('before-gpu-wait.txt', 'work before waiting');
  else if (!(firstGpuStop && gpuStop === 'no-edits') && process.env.STUB_AGENT_NO_CHANGE !== '1') {
    fs.writeFileSync('agent_started.txt', expectResume ? 'resumed work verified' : 'fresh start verified');
  }
  if (process.env.STUB_SMOKE_FIXTURE) {
    fs.mkdirSync('tools/pc', { recursive: true });
    fs.writeFileSync('tools/pc/changed_selftest.js', 'console.log("PASS");\\n');
    if (process.env.STUB_SMOKE_FIXTURE === 'ui') fs.writeFileSync('tools/pc/runner_selftest.js', 'fixture for scoped smoke\\n');
    const area = process.env.STUB_SMOKE_FIXTURE === 'rules' ? 'rules/test' : 'ui/test';
    fs.mkdirSync('godot/' + area, { recursive: true });
    fs.writeFileSync('godot/' + area + '/changed_check.gd', 'extends SceneTree\\n');
    if (process.env.STUB_SMOKE_FIXTURE === 'table') {
      fs.mkdirSync('godot/campaign/data', { recursive: true });
      fs.writeFileSync('godot/campaign/data/campaign_tables.json', '{}\\n');
    }
  }
  if (process.env.STUB_BRIEF_UNREADABLE) {
    if (process.env.STUB_BRIEF_UNREADABLE === 'codex-1223') {
      console.log('OpenAI Codex v0.171.0\\nShellExecuteExW failed to launch setup helper: 1223\\nI could not open CODEX_TASK.md. Please paste it.');
    } else {
      console.log('OpenAI Codex v0.171.0\\nI finished without running any shell commands.');
    }
    process.exit(0);
  }
  const agentHold = process.env.STUB_AGENT_HOLD;
  if (agentHold) {
    fs.writeFileSync(agentHold + '.ready', 'agent owns checkout');
    const deadline = Date.now() + ${agentHoldTimeout};
    while (!fs.existsSync(agentHold + '.release')) {
      if (Date.now() >= deadline) process.exit(38);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 25);
    }
  }
  if (process.env.STUB_IGNORED_WORK === '1') {
    fs.appendFileSync('.git/info/exclude', '\\n/ignored-work.txt\\n');
    fs.writeFileSync('ignored-work.txt', 'only in the checkout');
  }
  if (process.env.STUB_SPARSE_DELIVERY === '1') {
    const dir = 'docs/ship_pipeline/build_sheets/neutral_shipyard';
    if (fs.existsSync(dir + '/old.md')) process.exit(37);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(dir + '/README.md', 'new build sheet\\n');
  }
  if (process.env.STUB_REFUSED_WORK === '1') {
    fs.mkdirSync('godot/gen', { recursive: true });
    fs.writeFileSync('godot/gen/refused.txt', 'built on the PC\\n');
  }
  if (process.env.STUB_LOCAL_OBJECTS) {
    fs.cpSync(process.env.STUB_LOCAL_OBJECTS, '.git/objects', { recursive: true });
    fs.writeFileSync('.git/refs/remotes/origin/stale-local', process.env.STUB_LOCAL_TIP + '\\n');
  }
  if (process.env.STUB_AGENT_MERGE_HEAD) fs.writeFileSync('.git/MERGE_HEAD', process.env.STUB_AGENT_MERGE_HEAD + '\\n');
  if (process.env.STUB_AGENT_USAGE_LIMIT === '1') console.log('ERROR: You have hit your usage limit.');
  if (firstGpuStop) {
    fs.writeFileSync(process.env.PC_CODEX_GPU_FAILURE, 'gpu_wait_timeout');
    process.exit(1);
  }
  if (process.env.STUB_AGENT_LOG) console.log(process.env.STUB_AGENT_LOG);
  if (process.env.STUB_PROFILE_LEAK === 'agent') fs.appendFileSync(process.env.STUB_PLAYER_FILE, '\\nGodot.exe --headless --path "' + process.env.PC_RUN_SCRATCH + '/godot" --script res://test/profile_test.gd\\n');
  if (process.env.STUB_AGENT_EXIT) process.exit(Number(process.env.STUB_AGENT_EXIT));
  const fault = process.env.STUB_ACCOUNT_FAULT;
  if (fault === 'invalid') fs.writeFileSync(path.join(process.env.WORK_ROOT, 'openai_spend.txt'), 'invalid ledger\\n');
  if (fault === 'busy') {
    fs.writeFileSync(process.env.PC_TEST_TRACE + '.lock-request', 'lock now');
    const end = Date.now() + 30000;
    while (!fs.existsSync(process.env.PC_TEST_TRACE + '.locked')) {
      if (Date.now() > end) process.exit(37);
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,25);
    }
  }
  const tokens = {input:1000,output:100,reasoning:30,cache:{read:200,write:0}};
  if (fault === 'missing') delete tokens.output;
  console.log(JSON.stringify({type:'step_finish',part:{tokens}}));
  console.log(JSON.stringify({type:'text',part:{text:process.env.STUB_REVIEW ? 'Local evidence: review.png' : 'Stub completed from partial'}}));
}
`);
write(gitStub, '@echo off\r\n"' + process.execPath + '" "' + path.join(root, 'git.js') + '" %*\r\nexit /b %ERRORLEVEL%\r\n');
write(path.join(root, 'git.js'), `
const fs = require('fs'), path = require('path'), cp = require('child_process');
// cmd's %* loses the caret in a peeled Git ref. Production passes these arguments to git.exe directly.
const a = process.argv.slice(2).map(word => word.replace(/([^\\^])\{commit\}$/, '$1^{commit}')), mode = process.env.STUB_GIT_FAULT || '';
// This hook runs after reuse eligibility, immediately before the real branch switch.
if (a.includes('checkout') && a.includes('-B') && process.env.STUB_CHECKOUT_EDIT) {
  fs.writeFileSync(path.join(a[a.indexOf('-C') + 1], process.env.STUB_CHECKOUT_EDIT_PATH || 'progress.txt'), process.env.STUB_CHECKOUT_EDIT);
  fs.writeFileSync(process.env.STUB_CHECKOUT_MARKER, 'edit injected before switch');
}
if (a.includes('status') && process.env.STUB_RECHECK_FAIL === '1' && fs.existsSync(process.env.STUB_CHECKOUT_MARKER)) {
  console.error('stub status failure after branch switch'); process.exit(55);
}
// Fault and count the exact mirror fetch. Object transfer into the checkout is local.
const op = a[0] === '--git-dir' && a.includes('fetch') ? 'fetch' : a[0] === 'clone' ? 'clone' : '';
if (op === 'fetch' && process.env.STUB_FETCH_TRACE) {
  fs.appendFileSync(process.env.STUB_FETCH_TRACE, JSON.stringify(a) + '\\n');
}
const hold = process.env.STUB_FETCH_HOLD;
if (op === 'fetch' && hold) {
  fs.writeFileSync(hold + '.ready', 'fetch holds the mirror');
  const deadline = Date.now() + 60000;
  while (!fs.existsSync(hold + '.release')) {
    if (Date.now() >= deadline) { console.error('fixture mirror fetch was not released'); process.exit(56); }
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,25);
  }
}
if (op && mode.startsWith(op)) {
  const counter = process.env.PC_TEST_COUNTER + '-' + op;
  const n = fs.existsSync(counter) ? Number(fs.readFileSync(counter,'utf8')) + 1 : 1;
  fs.writeFileSync(counter,String(n));
  if (mode === 'fetch-leftovers') {
    const pack = path.join(a[1], 'objects', 'pack');
    if (fs.existsSync(path.join(pack, 'tmp_pack_attempt' + (n-1)))) process.exit(57);
    if (n <= 2) {
      fs.writeFileSync(path.join(pack, 'tmp_pack_attempt' + n), 'fixture fetch debris');
      if (n === 2) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,30000);
      process.exit(55);
    }
  } else if (mode.endsWith('dead') || n <= 2) {
    if (op === 'clone') { fs.mkdirSync(a[a.length-1],{recursive:true}); fs.writeFileSync(path.join(a[a.length-1],'keep.txt'),'failed clone evidence'); }
    console.error('stub network drop'); process.exit(55);
  }
}
const p = cp.spawnSync(process.env.PC_REAL_GIT,a,{stdio:'inherit',windowsHide:true}); process.exit(p.status ?? 99);
`);
const gitPath = run('where.exe', ['git.exe']).text.trim().split(/\r?\n/)[0];
const mirror = path.join(root, 'shared mirror.git');
const defaults = {
  PYTHONDONTWRITEBYTECODE: '0', // Both launchers must override this for the probe and agent children.
  APPDATA: path.join(root, 'player-profile-fixture'), PC_TEST_PROFILE_PLAYING: '',
  PC_RUNNER_TEST: '1', PC_TEST_SOURCE: source, PC_TEST_MIRROR: mirror,
  PC_TEST_PREFLIGHT: agent, PC_TEST_GIT: gitPath, PC_REAL_GIT: gitPath, PC_TEST_RETRY_SECONDS: '0',
  PC_TEST_STOP_BEFORE_PUBLISH: '1', WORK_TEST_AGENT: agent, CODEX_TEST_AGENT: agent, CODEX_QUEUE_RUN: '', WORK_SKIP_CHECKS: '1',
  PC_WAIT_FOR: '', PC_WAIT_RUN: '', PC_WAIT_SECONDS: '2', STUB_GIT_FAULT: '', STUB_AUTH_FAIL: '',
  STUB_PROBE_TIMEOUT: '', STUB_FETCH_HOLD: '', STUB_CHECKOUT_EDIT: '', STUB_RECHECK_FAIL: '', STUB_CHECKOUT_MARKER: '',
  STUB_CHECKOUT_EDIT_PATH: '',
  STUB_ACCOUNT_FAULT: '', STUB_EXPECT_FRESH: '', STUB_AGENT_HOLD: '', STUB_AGENT_EXIT: '', STUB_AGENT_LOG: '', STUB_CHECKS_EXIT: '', STUB_IGNORED_WORK: '', STUB_REFUSED_WORK: '', STUB_BRIEF_UNREADABLE: '', STUB_PARK_SCRATCH: '',
  STUB_PROFILE_LEAK: '', STUB_PLAYER_FILE: '', STUB_SMOKE_FIXTURE: '', STUB_SMOKE_TIMEOUT: '', STUB_GPU_STOP: '',
  // Issue 722: about 68 GB fake free space, above the 60 GB floor, so fixture runs pass the space check on any host;
  // the dedicated floor tests force 100 MB instead. Settings and hashes fixtures stay unset unless a test names them.
  PC_TEST_SPACE_FREE_MB: '70000', PC_TEST_SETTINGS: '', PC_TEST_HASHES: '',
  PC_TEST_GH: gh.fake, PC_TEST_GH_FAIL: '', PC_TEST_GH_HOLD: '', PC_TEST_GH_HOLD_FINISH: '',
  VOIDSWORN_OPENAI_API_KEY: '', OPENAI_API_KEY: '', WORK_MODEL: '', WORK_EFFORT: '',
  GIT_AUTHOR_NAME: 'Fixture', GIT_AUTHOR_EMAIL: 'fixture@example.invalid', GIT_COMMITTER_NAME: 'Fixture', GIT_COMMITTER_EMAIL: 'fixture@example.invalid'
};
// Most scenarios need real Git only. Avoid a cmd + Node + Git process tree for every harmless Git call.
// Keep the wrapper for every injected Git fault, late edit/status race and deliberate fetch hold.
function gitEnvironment(env) {
  return { ...env, PC_TEST_GIT: env.STUB_GIT_FAULT || env.STUB_CHECKOUT_EDIT || env.STUB_RECHECK_FAIL || env.STUB_FETCH_HOLD || env.STUB_FETCH_TRACE ? gitStub : gitPath };
}
// Copy the launchers and run their real helpers through the warm fixture shell.
// Only the agent watchdog is replaced. Its preflight kill path and the separate
// runner_stall_tests row still exercise the real timeout code.
const runnerFiles = ['codex_issue.bat', 'codex_issue.ps1', 'runner_common.ps1', 'work_issue.bat', 'work_issue.ps1', 'review_evidence.ps1', 'run_timeout.ps1', 'tmo.bat', 'gpu_slots.js', 'facts.json', 'disk_space.ps1', 'janitor.ps1', 'janitor_salvage.ps1',
    'janitor_neon.ps1', 'janitor_relay.ps1', 'janitor_export.ps1', 'janitor_relay_trim.ps1', 'janitor_relay2_retention.ps1', 'neon_idle_threads.js', 'janitor.bat', 'sandbox_handoff.ps1'];
const parkScratch = path.join(root, 'park-scratch.js');
write(parkScratch, `
const fs = require('fs'), path = require('path'), assert = require('assert');
const scratch = path.resolve(process.env.PC_RUN_SCRATCH);
assert(scratch.startsWith(${JSON.stringify(root + path.sep)}));
assert.equal(fs.readFileSync(path.join(scratch, 'agent-scratch.txt'), 'utf8'), 'owned by the fixture');
fs.renameSync(scratch, scratch + '.parked');
`);
function fixtureTools(name, scenario = '') {
  const dir = path.join(root, name);
  write(path.join(dir, '../ci/tier_floor.js'), read(path.join(here, '../ci/tier_floor.js')));
  for (const file of runnerFiles.filter(name => name !== 'tmo.bat')) {
    let body = read(path.join(here, file));
    if (file.endsWith('.bat')) {
      body = body.replace(/powershell -NoProfile (?:-ExecutionPolicy Bypass )?(?=-File |-Command "(?:\(Get-Date\)|Get-Date -Format))/g,
        'node "%RUNNER_FIXTURE_PS%" ').replace(/\r?\n/g, '\r\n');
      if (scenario === 'accounting' && file === 'work_issue.bat') {
        body = body.replace(/(%PS% openai-(?:budget|spend)[^\r\n]*)"%DRY%"/g, '$1"0"')
          .replace('set "PUSHMODE=dry"', 'set "PUSHMODE=test"');
      }
      if (scenario === 'delivery') {
        // Keep dryrun's mock agent and fake GitHub. Exercise real delivery logic against a bare TEMP remote.
        body = body.replace('set "PUSHMODE=dry"', 'set "PUSHMODE=real"');
        // Simulate missing scratch after the agent job has closed its stdout and stderr handles.
        body = body.replace(/(^if not "%AGENT_GUARD_EXIT%"=="0" goto :(?:agentfail|probefail)\r\n)/m,
          `$1if "%STUB_PARK_SCRATCH%"=="1" (\r\n  node "${parkScratch}"\r\n  if errorlevel 1 exit /b 125\r\n)\r\n`);
      }
      if (['delivery', 'smoke-dry'].includes(scenario) && file === 'codex_issue.bat')
        body = body.replace('if "%PC_RUNNER_TEST%"=="1" goto :afterchecks\r\n', '');
    }
    write(path.join(dir, file), body);
  }
  write(path.join(dir, 'runner_timing_report.js'), read(path.join(here, 'runner_timing_report.js')));
  write(path.join(dir, 'tmo.bat'), [
    '@echo off',
    'setlocal',
    'if not "%PC_RUNNER_TEST%"=="1" exit /b 125',
    'set "STUB_WATCHDOG_ARGS=%*"',
    'node "' + path.join(root, 'watchdog.js') + '"',
    'exit /b %ERRORLEVEL%'
  ].join('\r\n') + '\r\n');
  return dir;
}
write(path.join(root, 'park-scratch.js'), `
const fs = require('fs'), path = require('path'), assert = require('assert/strict');
const scratch = fs.realpathSync(process.env.PC_RUN_SCRATCH);
assert.equal(path.dirname(scratch), fs.realpathSync(__dirname));
assert.match(path.basename(scratch), /^voidsworn-run-687-/);
fs.renameSync(scratch, scratch + '.parked');
`);
write(path.join(root, 'watchdog.js'), `
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { COMSPEC, CODEX_TEST_AGENT, WORK_TEST_AGENT, STUB_WATCHDOG_ARGS } = process.env;
const [, quotedExe, bareExe, args] = /^\\d+ (?:"([^"]+)"|(\\S+)) (.*)$/.exec(STUB_WATCHDOG_ARGS);
const exe = quotedExe || bareExe;
assert.strictEqual(process.env.APPDATA, path.join(process.env.PC_RUN_SCRATCH, 'agent-profile'));
assert.strictEqual(process.env.LOCALAPPDATA, process.env.APPDATA);
if (args.startsWith('tools/pc/runner_selftest.js')) {
  assert.match(args, /^tools\\/pc\\/runner_selftest\\.js --smoke [0-9a-f]{40}\\.\\.[0-9a-f]{40}$/);
  console.log('stub smoke: ' + args);
  process.exit(0);
}
if (/^contrib[\\\\/]opus[\\\\/]tools[\\\\/]check_em_dashes\\.js /.test(args) ||
    /^(?:tools[\\\\/]pc[\\\\/](?:changed|named)_selftest\\.js|--headless --path godot --script res:\\/\\/.*\\.gd)$/.test(args)) {
  const { TEMP, TMP, TMPDIR, PC_RUN_SCRATCH } = process.env;
  assert(TEMP && TEMP === TMP && TEMP === TMPDIR && TEMP === PC_RUN_SCRATCH);
  console.log('stub smoke: ' + args);
  if (args.endsWith('/changed_check.gd')) {
    console.log('ok the asset builder ran without script errors');
    if (process.env.STUB_SMOKE_SCRIPT_ERROR === '1') console.log('SCRIPT ERROR: planted fixture error');
  }
  if (process.env.STUB_PROFILE_LEAK === 'smoke') fs.appendFileSync(process.env.STUB_PLAYER_FILE, '\\nGodot.exe --headless --path "' + process.env.PC_RUN_SCRATCH + '/godot" --script res://test/profile_test.gd\\n');
  if (process.env.STUB_SMOKE_TIMEOUT && args.includes('changed_selftest.js')) {
    const reason = process.env.STUB_SMOKE_TIMEOUT === 'ceiling' ? 'CEILING' : 'FATAL Godot script error';
    fs.writeFileSync(process.env.PC_STEP_RECORD, JSON.stringify({
      exit: 124, treeEmpty: true, reason: 'TIMEOUT ' + reason + ' at 120 s',
    }));
    process.exit(124);
  }
  process.exit(Number(process.env.STUB_CHECKS_EXIT || 0));
}
if (args === 'contrib\\\\opus\\\\tools\\\\run_all_checks.js') {
  const { TEMP, TMP, TMPDIR, PC_RUN_SCRATCH } = process.env;
  assert(TEMP && TEMP === TMP && TEMP === TMPDIR && TEMP === PC_RUN_SCRATCH);
  fs.writeFileSync(path.join(TEMP, 'standing-checks.txt'), 'writable');
  if (process.env.STUB_PROFILE_LEAK === 'standing') fs.appendFileSync(process.env.STUB_PLAYER_FILE, '\\nGodot.exe --headless --path "' + process.env.PC_RUN_SCRATCH + '/godot" --script res://test/profile_test.gd\\n');
  process.exit(Number(process.env.STUB_CHECKS_EXIT || 0));
}
if (args === '/c tools\\\\pc\\\\parity.bat nopause') {
  if (process.env.STUB_PROFILE_LEAK === 'parity') fs.appendFileSync(process.env.STUB_PLAYER_FILE, '\\nGodot.exe --headless --path "' + process.env.PC_RUN_SCRATCH + '/godot" --script res://test/profile_test.gd\\n');
  console.log('stub parity');
  process.exit(0);
}
let cmd;
if (exe.toLowerCase() === COMSPEC.toLowerCase()) {
  assert([CODEX_TEST_AGENT, WORK_TEST_AGENT].some(agent => args === '/d /s /c ""' + agent + '""'), args);
  cmd = args.slice('/d /s /c '.length);
} else {
  assert.strictEqual(exe, WORK_TEST_AGENT);
  cmd = '""' + exe + '" ' + args + '"';
}
const result = spawnSync(COMSPEC, ['/d', '/s', '/c', cmd], { windowsVerbatimArguments: true, windowsHide: true, stdio: 'inherit',
  timeout: process.env.STUB_AGENT_HOLD ? ${agentHoldTimeout + 10000} : 45000 });
if (result.error) throw result.error;
process.exitCode = result.status ?? 125;
`);
const tools = fixtureTools('launchers');
const faultTools = fixtureTools('accounting runner', 'accounting');
const deliveryTools = fixtureTools('delivery runner', 'delivery');
const canaryTools = fixtureTools(path.join('profile-canary', 'build_d', 'tools', 'pc'), 'delivery');
const smokeTools = fixtureTools('dry smoke runner', 'smoke-dry');
const fixtureManifests = new Map();
function fixtureManifest(dir) {
  if (!fixtureManifests.has(dir)) {
    const file = path.join(dir, 'fixture_hashes.txt');
    write(file, runnerFiles.map(n => crypto.createHash('sha256').update(fs.readFileSync(path.join(dir, n))).digest('hex') + '  ' + n).join('\n') + '\n');
    fixtureManifests.set(dir, file);
  }
  return fixtureManifests.get(dir);
}
async function job(arm, label, extra = {}) {
  const home = extra.CODEX_TEST_ROOT || path.join(root, arm + '-' + label);
  fs.mkdirSync(home, { recursive: true });
  // Use the short fixture root for TEMP. Each mock runner still makes its own GUID scratch beneath it.
  const temp = root;
  const launchers = extra.STUB_RUNNER_TOOLS || tools;
  const env = gitEnvironment({ ...defaults, TEMP: temp, TMP: temp, TMPDIR: temp, PC_TEST_MIRROR: path.join(home, 'mirror.git'), WORK_ROOT: home, CODEX_TEST_ROOT: home, PC_TEST_TRACE: path.join(home, 'probe_args.txt'), PC_TEST_COUNTER: path.join(home, 'tries'),
    PC_TEST_HASHES: arm === 'codex' ? fixtureManifest(launchers) : '',
    PC_TEST_GH_DB: path.join(home, 'gh-db.json'), PC_TEST_GH_TRACE: path.join(home, 'gh.jsonl'), ...extra });
  testPidFiles.push(env.PC_TEST_TRACE + '.pid', env.PC_TEST_TRACE + '.retry.pid');
  if (!fs.existsSync(env.PC_TEST_GH_DB)) {
    const db = gh.database(687, base);
    const prefix = arm === 'codex' ? 'codex' : 'work';
    if (label === 'same-seat' || label === 'same-seat-main') {
      db.branches.push({ name: prefix + '/issue-687' + (prefix === 'work' ? '-deepseek' : '') });
      db.pulls = [{ number: 700, head: { ref: prefix + '/issue-687' } }];
      db.issue.body = db.issue.body.replace('## THIS IS THE JOB NOW', '**Run 2: THIS IS THE JOB NOW.** Inline instructions.').replace('## Earlier run (DONE)', 'Run 1 (DONE):');
      if (label === 'same-seat-main') db.issue.body = db.issue.body.replace('Done when:', 'Base: main\nDone when:');
    }
    if (arm !== 'codex') db.issue.body = db.issue.body.replace('Effort (Codex): high\n', '').replace('Branch: codex/issue-687', `Branch: work/issue-687-${arm}`);
    if (label === 'moved-seat') db.issue.body = db.issue.body.replace('Branch: codex/issue-687', 'Branch: work/issue-687-openai');
    if (label === 'moved-arm') db.issue.body = db.issue.body.replace('Branch: work/issue-687-deepseek', 'Branch: work/issue-687-openai');
    if (label === 'moved-owner') db.issue.body = db.issue.body.replace('Owner: codex', 'Owner: muse');
    if (label === 'closed') db.issue.state = 'closed';
    if (label === 'outside-opener') {
      db.issue.user.login = 'outsider'; db.issue.author_association = 'COLLABORATOR';
      db.comments = [{id:44,user:{login:'rcbailey12'},body:db.issue.body}];
    }
    if (label === 'board-opener') db.issue.user.login = 'rcbailey12fortnite-stack';
    if (label === 'claimed') db.running = true;
    if (label === 'spoofed-status') db.comments = [
      { id: 41, user: { login: db.login }, body: 'Runner status: running\n- Run: fake' },
      { id: 42, user: { login: 'someone-else' }, body: '<!-- voidsworn-runner-status branch=codex/issue-687 -->\nRunner status: running\n- Run: copied' }
    ];
    if (label === 'other-pr' || label.startsWith('other-branch')) {
      const branch = label === 'other-branch-reviews' ? 'neon/issue-687-look-partial' : 'opus/issue-687';
      db.branches.push({ name: branch, commit: { sha: otherSeatTip } });
      const note = { filename: 'contrib/neon/reviews/look.md', status: 'added' };
      const files = {
        'other-branch': [note, { filename: 'tools/pc/facts.json', status: 'modified' }],
        'other-branch-reviews': [note, { filename: 'contrib/opus/reviews/battle/look.md', status: 'modified' }],
        'other-branch-empty': [],
        'other-branch-capped': Array.from({ length: 300 }, (_, i) => ({ ...note, filename: `contrib/neon/reviews/${i}.md` })),
        'other-branch-rename': [{ ...note, status: 'renamed', previous_filename: 'tools/pc/facts.json' }],
        'other-pr': [note],
      }[label];
      db.comparisons[otherSeatTip] = { status: 'ahead', files };
      if (label === 'other-branch-base' || label === 'other-pr') db.issue.body = db.issue.body.replace('Done when:', `Base: ${branch}\nDone when:`);
      if (label === 'other-pr') db.pulls = [{ number: 700, head: { ref: branch } }];
    }
    if (label.startsWith('pr-comment-')) {
      db.issue.body = db.issue.body
        .replace(/^Deliver to:.*$/m, 'Deliver to: a review comment on PR 2502 (no record PR)')
        .replace('Done when:', 'Base: opus/issue-687\nDone when:');
      db.pulls = [2502, 2503].map(number => ({ number, state: 'open', head: { ref: 'opus/issue-' + number } }));
    }
    if (label === 'no-effort') db.issue.body = db.issue.body.replace('Effort (Codex): high\n', '');
    if (label.startsWith('smoke-dry-')) db.issue.body = db.issue.body.replace('Done when: stub finishes',
      'Done when: named_selftest.js, res://rules/test/named_check.gd and res://rules/test/slow_check.gd pass.');
    if (label === 'new-job') db.issue.body = db.issue.body.split('\n\n## THIS IS THE JOB NOW')[0]
      .replace('Done when:', 'Tier: light\nDone when:') + '\n\nFinish the new fixture job.\n';
    if (label === 'two-fixed') {
      const fixed = db.issue.body.split('\n\n## THIS IS THE JOB NOW')[0];
      db.issue.body = fixed + '\n\n' + fixed + '\n\nAmbiguous new job.\n';
    }
    if (label === 'no-current') db.issue.body = db.issue.body.replace('## THIS IS THE JOB NOW', '## Old job');
    if (label === 'two-current') db.issue.body += '\n## Run 2 THIS IS THE JOB NOW\nAnother job.\n';
    write(env.PC_TEST_GH_DB, JSON.stringify(db)); write(env.PC_TEST_GH_TRACE, '');
  }
  const bat = path.join(launchers, arm === 'codex' ? 'codex_issue.bat' : 'work_issue.bat');
  const cmd = '""' + bat + '" 687' + (arm === 'codex' ? '' : ' ' + arm + ' dryrun') + '"';
  const r = await runEntryPoint(cmd, env);
  write(path.join(home, 'console.txt'), r.text);
  const latest = path.join(env.WORK_ROOT, 'dryrun-687-' + arm, 'latest.txt');
  const startRecord = arm === 'codex' ? path.join(home, 'issue-687/status.json') : latest;
  assert(fs.existsSync(startRecord), `${arm} ${label} exited ${r.code} before writing ${startRecord}\n${r.text}`);
  const runHome = arm === 'codex' ? home : read(latest).trim();
  const out = path.join(runHome, arm === 'codex' ? 'issue-687' : 'out');
  const repo = arm === 'codex' ? path.join(runHome, 'repo') : path.join(env.WORK_ROOT, 'slot_' + arm, 'repo');
  return { ...r, out, repo, env, result: read(path.join(out, 'result.txt')), state: JSON.parse(read(path.join(out, 'status.json'))) };
}
const fixtureSetupSeconds = (Date.now() - started) / 1000;
console.log('Fixture setup: ' + fixtureSetupSeconds.toFixed(2) + ' s (tiny shared source and stubs; retry delay 0 s)');
async function testProfileGuard() {
  // Canary one Codex lane with its own tools copy and a bare TEMP remote. No network, paid calls or live lane changes.
  for (const [arm, phase, launchers] of [
    ['codex', 'smoke', canaryTools], ['openai', 'agent', faultTools], ['openai', 'smoke', faultTools],
  ]) {
    const label = 'profile-' + arm + '-' + phase;
    const source = fixtureSource(label);
    const player = path.join(root, label, 'player');
    const leak = path.join(player, 'Godot', 'app_userdata', 'Voidsworn', 'logs', 'godot.log');
    write(leak, 'fixture player log');
    const r = await job(arm, label, { STUB_RUNNER_TOOLS: launchers, PC_TEST_SOURCE: source,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', WORK_SKIP_CHECKS: '0',
      APPDATA: player, STUB_PROFILE_LEAK: phase, STUB_PLAYER_FILE: leak });
    assert.equal(r.code, 14, r.text + r.result);
    assert.equal(r.state.status, 'failed', r.result);
    assert.match(r.result, /game profile guard FAILED, changed: logs\\godot\.log/);
    assert.match(r.result, new RegExp(phase === 'agent' ? 'Failed step: agent-run' : 'Failed step: checks-run'));
    if (phase !== 'agent') {
      assert.match(r.result, /game profile guard passed \(agent\)/);
      assert.equal(read(path.join(r.out, 'smoke_exit.txt')).trim(), '1', 'a profile leak must not report passing smoke');
      assert.match(read(path.join(r.out, 'checks.txt')), /PASS no em dashes/, 'the smoke check really completed');
    }
    assert(!fs.existsSync(path.join(r.out, 'push.txt')), r.result);
    if (arm === 'openai') {
      const rows = read(path.join(r.env.WORK_ROOT, 'openai_spend.txt')).trim().split(/\r?\n/).map(JSON.parse);
      assert.equal(rows.length, 1, 'charge must be recorded exactly once');
      assert.equal(rows[0].status, 'estimated');
      assert(rows[0].input > 1000 && rows[0].estimated_usd > 0, 'probe and agent token usage were recorded');
    }
  }
  pass('lane C Codex canary and Workhorse fixtures block delivery on profile writes during the agent or smoke and keep paid usage');
  const manual = path.join(root, 'manual-profile proof');
  const player = path.join(manual, 'player');
  const log = path.join(player, 'Godot', 'app_userdata', 'Voidsworn', 'logs', 'godot.log');
  write(log, 'fixture player log');
  write(path.join(manual, 'status.json'), '{"status":"checked_push"}');
  const cmd = '""' + path.join(canaryTools, 'codex_issue.bat') + '" checks "' + manual + '""';
  const env = { ...defaults, TEMP: root, TMP: root, TMPDIR: root, APPDATA: player,
    PC_RUN_SCRATCH: '', PC_RUN_TEMP: '', STUB_PLAYER_FILE: log };
  const since = Date.now();
  const clean = await runEntryPoint(cmd, env);
  console.log('Before (guarded full-step dry fixture, stub checks): ' + ((Date.now() - since) / 1000).toFixed(2) + ' s');
  assert.equal(clean.code, 0, clean.text);
  assert.match(read(path.join(manual, 'result.txt')), /game profile guard passed \(manual checks\)/);
  assert.equal(read(log), 'fixture player log');
  const leak = await runEntryPoint(cmd, { ...env, STUB_PROFILE_LEAK: 'parity' });
  assert.equal(leak.code, 14, leak.text);
  assert.match(leak.text, /game profile guard FAILED/);
  assert.equal(read(path.join(manual, 'check_exits.txt')).trim(), '0 0');
  assert.equal(read(path.join(manual, 'status.json')), '{"status":"checked_push"}', 'manual checks must not change an existing run status');
  pass('standalone Codex checks create their own profile and guard even without a lane scratch directory');
}
async function testSmokeDryRun() {
  // Exercise both batch tails with only TEMP remotes, a stub watchdog and a fake GitHub status comment.
  const manifest = [
    'headless|ui/test/changed_check.gd|-|-|changed check',
    'headless|rules/test/changed_check.gd|-|-|changed check',
    'headless|rules/test/named_check.gd|-|-|named check',
    'headless|rules/test/slow_check.gd|-|-|slow named check',
    'headless|rules/test/unused_check.gd|-|-|unrelated check',
  ];
  const profile = path.join(root, 'smoke-fake-home');
  const godot = path.join(profile, 'fake Godot.exe');
  write(godot, '');
  write(path.join(profile, 'Downloads/voidsworn_test/godot_path.txt'), godot);
  for (const [arm, area, timeout, deliver] of [
    ['codex', 'ui', '', false], ['deepseek', 'table', 'ceiling', true], ['codex', 'ui', 'ceiling', true],
    ['codex', 'rules', 'ceiling', true], ['deepseek', 'ui', 'fatal', true],
  ]) {
    const scriptError = area === 'rules';
    // Issue 4408: one branch has the registry and no row for its new check. The others are older and have only the list.
    const found = arm === 'codex' && area === 'ui' && deliver;
    const rows = found ? manifest.filter(row => !row.includes('|ui/test/changed_check.gd|')) : manifest;
    const registry = found ? { ci: { 'godot_registry.js': read(path.join(here, '../ci/godot_registry.js')) } } : {};
    const name = 'smoke-dry-' + arm + '-' + area + '-' + timeout;
    const remote = fixtureSource(name);
    write(path.join(remote, 'refs/heads/main'), fixtureCommit({
      'progress.txt': 'base\n',
      tools: { pc: { 'named_selftest.js': 'unused stub body', 'unused_selftest.js': 'unused stub body' }, ...registry },
      godot: { tools: { ci: { 'godot_checks.txt': rows.join('\n'), 'godot_check_times.txt': 'named_check 45\nslow_check 97\n' } },
        rules: { test: { 'named_check.gd': '', 'slow_check.gd': '', 'unused_check.gd': '' } } }
    }, base, '', remote) + '\n');
    const dry = await job(arm, name, {
      USERPROFILE: profile, STUB_RUNNER_TOOLS: deliver ? deliveryTools : smokeTools, PC_TEST_SOURCE: remote,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', WORK_SKIP_CHECKS: '0', STUB_SMOKE_FIXTURE: area, STUB_SMOKE_TIMEOUT: timeout,
      STUB_SMOKE_SCRIPT_ERROR: scriptError ? '1' : '',
    });
    const warned = timeout === 'ceiling';
    const failed = scriptError || timeout === 'fatal';
    const checked = deliver && !failed;
    assert.equal(dry.code, checked ? 0 : 17, dry.text + dry.result);
    assert.equal(dry.state.status, checked ? 'checked_push' : 'failed', dry.result);
    assert.equal(read(path.join(dry.out, 'confirmed_commit.txt')).trim(), deliver ? dry.state.commit : '');
    const waitOut = path.join(root, 'wait-' + name);
    write(path.join(waitOut, 'result.txt'), '');
    assert.equal((await ps(['init', waitOut, 'fixture/consumer'], defaults)).code, 0);
    const wait = await ps(['wait', waitOut], { ...defaults, PC_WAIT_FOR: path.join(dry.out, 'status.json') });
    assert.equal(wait.code, checked ? 0 : 14, wait.text);
    const comment = JSON.parse(read(dry.env.PC_TEST_GH_DB)).comments[0].body;
    assert.equal(comment.includes('Runner warning: local smoke reached a time limit'), warned, comment);
    assert.equal(comment.includes('Failed step: local smoke (exit 1)'), failed, comment);
    const checks = read(path.join(dry.out, 'checks.txt'));
    assert.match(checks, /ok the asset builder ran without script errors/);
    assert.match(checks, scriptError ? /FAIL \(exit 0\) rules\/test\/changed_check\.gd/ : /PASS (?:ui|rules)\/test\/changed_check\.gd/);
    // The fixture list names rules/test/changed_check.gd, which this branch does not have. Smoke says so and runs on.
    if (found) assert.match(checks, /WARNING: tools\/ci\/godot_registry\.js exit 1[^]*listed but missing[^]*rules\/test\/changed_check\.gd/);
    else assert.doesNotMatch(checks, /godot_registry/);
    assert.match(dry.result, failed ? /local smoke FAIL/ : warned ? /local smoke WARNING/ : /local smoke PASS/);
    assert.match(checks, /outside the issue's Deliver to/, 'scope warnings stay visible');
    assert.match(checks, /PASS no em dashes/);
    assert.match(checks, warned ? /WARNING \(timed out\) tools\/pc\/changed_selftest\.js/ :
      failed ? /FAIL \(exit 124\) tools\/pc\/changed_selftest\.js/ : /PASS tools\/pc\/changed_selftest\.js/);
    assert.match(checks, /SKIP: godot\/rules\/test\/slow_check\.gd takes 97 s in CI/);
    assert.match(checks, /PASS rules\/test\/named_check\.gd/);
    assert.doesNotMatch(checks, /--script res:\/\/rules\/test\/slow_check\.gd/);
    if (area === 'ui') assert.match(checks, /stub smoke: tools\/pc\/runner_selftest\.js --smoke /);
    for (const check of ['named_selftest.js', 'load_all.gd', 'changed_check.gd', 'named_check.gd']) assert(checks.includes(check), checks);
    assert.doesNotMatch(checks, /unused_|run_all_checks/);
    if (area === 'ui') {
      assert.match(checks, /SKIP: parity \(no changed rules or rules tables\)/);
      assert.doesNotMatch(checks, /stub parity/);
    } else {
      assert.match(checks, /PASS rules and campaign parity/);
      assert.match(checks, /stub parity/);
    }
    assert.equal(read(path.join(dry.out, 'check_exits.txt')).trim(), '', 'the legacy full suite did not run');
    console.log('After (' + name + ', ' + dry.state.status + ', stub checks): ' + checks.match(/Smoke time: ([\d.]+ s)/)[1]);
  }
  pass('smoke keeps quick checks, warns on a clean timeout, and releases waiters only for confirmed pushes without a failure');
}
async function testAccounting() {
  // Issue 985: exercise real PS accounting with only token fixtures, never a key or provider call.
  const spendRoot = path.join(root, 'openai accounting'); fs.mkdirSync(spendRoot, { recursive: true });
  const spendOut = path.join(spendRoot, 'out'); write(path.join(spendOut, 'result.txt'), '');
  const spendSettings = path.join(spendRoot, 'runner_settings.txt');
  const ledger = path.join(spendRoot, 'openai_spend.txt');
  const workPS = args => runScript('work_issue.ps1', args, defaults);
  const budget = (model = openaiDefault, dry = '0') => workPS(['openai-budget', spendOut, spendRoot, spendSettings, model, dry]);
  const spend = (out = spendOut, model = openaiDefault, dry = '0') => workPS(['openai-spend', '985', out, spendRoot, spendSettings, model, dry]);
  const rows = () => read(ledger).trim().split(/\r?\n/).filter(Boolean).map(s => JSON.parse(s));
  assert.equal((await workPS(['openai-key', spendOut])).code, 3);
  assert(read(path.join(spendOut, 'result.txt')).includes('no OpenAI API key saved: run OPENAI_API_KEY.bat'));
  assert.equal((await budget()).code, 0); // Missing setting defaults to 94.
  const event = (input, cached, output) => JSON.stringify({type:'step_finish',part:{tokens:{input,output,reasoning:100000,cache:{read:cached,write:0}}}}) + '\n';
  write(path.join(spendOut, 'events.jsonl'), event(1000000, 2000000, 3000000));
  write(path.join(spendOut, 'preflight_log.txt'), event(100000, 100000, 100000));
  assert.equal((await spend()).code, 0);
  assert.equal(rows()[0].model, openaiDefault);
  assert.equal(rows().length, 1); assert.equal(rows()[0].estimated_usd, 35.41);
  assert.equal(rows()[0].running_total_usd, 35.41); assert.equal(rows()[0].budget_usd, 94);
  assert.equal(rows()[0].input, 1100000); assert.equal(rows()[0].cached_input, 2100000); assert.equal(rows()[0].output, 3300000);
  assert.equal((await spend()).code, 0); assert.equal(rows().length, 1, 'finish must not double record');
  assert(read(path.join(spendOut, 'result.txt')).includes('OpenAI estimate USD: 35.41'));
  write(spendSettings, 'openai_budget_usd=35.41\n');
  assert.equal((await budget()).code, 3); assert(read(path.join(spendOut, 'result.txt')).includes('OpenAI budget reached'));
  assert.equal((await budget('openai/gpt-6.1-sol', '1')).code, 0, 'dry run ignores real spend');
  assert.equal((await budget('openai/gpt-6.1-sol')).code, 3, 'legacy model stays priced and shares the same budget');
  write(spendSettings, 'openai_budget_usd=36\n'); assert.equal((await budget()).code, 0);
  write(spendSettings, 'openai_budget_usd=oops\n'); assert.equal((await budget()).code, 3);
  write(spendSettings, 'openai_budget_usd=94\n'); assert.equal((await budget('openai/unpriced')).code, 3);
  const old = rows()[0]; old.date = '2000-01-01T00:00:00Z'; write(ledger, JSON.stringify(old) + '\n');
  write(spendSettings, 'openai_budget_usd=1\n'); assert.equal((await budget()).code, 0, 'previous month does not spend this month');
  const terraOut = path.join(spendRoot, 'terra'); write(path.join(terraOut, 'result.txt'), '');
  write(path.join(terraOut, 'events.jsonl'), event(1000000, 2000000, 3000000));
  assert.equal((await spend(terraOut, openaiReview)).code, 0);
  assert.equal(rows()[1].estimated_usd, 16.6); assert.equal(rows()[1].running_total_usd, 16.6);
  assert.equal((await budget()).code, 3, 'run crossing budget stops the next start');
  const beforeDry = read(ledger); assert.equal((await spend(terraOut, openaiReview, '1')).code, 0);
  assert.equal(read(ledger), beforeDry);
  const unknownOut = path.join(spendRoot, 'unknown'); write(path.join(unknownOut, 'result.txt'), '');
  write(path.join(unknownOut, 'preflight_log.txt'), '{"type":"error","error":{"message":"fixture failed probe"}}\n');
  assert.equal((await spend(unknownOut)).code, 3); assert.equal(rows()[2].status, 'unknown');
  write(spendSettings, 'openai_budget_usd=94\n'); assert.equal((await budget()).code, 3);
  assert(read(path.join(spendOut, 'result.txt')).includes('OpenAI usage unknown'));
  write(ledger, 'bad ledger\n'); assert.equal((await budget()).code, 3);
  pass('OpenAI missing key, named prices, probe plus agent usage, idempotent ledger, default/configured budget, dry isolation, month rollover and unknown-usage refusal');
}
async function testAccountingFaults() {
  // Run the real preservation path against our local remote. Only the TEMP copy enables live accounting in dryrun
  // and a local push; test agents and fake GitHub still isolate every provider and network operation.
  const ledgerHolder = path.join(root, 'ledger holder.ps1');
  write(ledgerHolder, `while (-not (Test-Path ($env:PC_TEST_TRACE + '.lock-request'))) { Start-Sleep -Milliseconds 25 }
$s = [IO.File]::Open((Join-Path $env:WORK_ROOT 'openai_spend.txt'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
  [IO.File]::WriteAllText(($env:PC_TEST_TRACE + '.locked'), 'locked')
  while (-not (Test-Path ($env:PC_TEST_TRACE + '.release'))) { Start-Sleep -Milliseconds 25 }
} finally { $s.Dispose() }
`);
  await parallel(['missing', 'invalid', 'busy'], async fault => {
    const source = fixtureSource('accounting-' + fault);
    const extra = { STUB_RUNNER_TOOLS: faultTools, STUB_ACCOUNT_FAULT: fault,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', PC_TEST_SOURCE: source };
    const busyTrace = fault === 'busy' ? path.join(root, 'openai-account-busy', 'probe_args.txt') : '';
    if (fault === 'busy') {
      const home = path.join(root, 'openai-account-busy');
      const child = spawn('powershell.exe', ['-NoProfile', '-File', ledgerHolder], { stdio: 'ignore', windowsHide: true,
        env: { ...process.env, WORK_ROOT: home, PC_TEST_TRACE: busyTrace } });
      testChildren.push(child);
    }
    let r;
    try {
      r = await job('openai', 'account-' + fault, extra);
      assert.strictEqual(r.code, 14, `OpenAI ${fault} accounting must exit 14, got ${r.code}\n${r.text}${r.result}`);
      assert.equal(r.state.status, 'partial', r.result);
      assert.equal(r.state.reason, 'spend accounting unknown');
      assert.equal(read(path.join(r.out, 'checks.txt')).trim(), 'runner checks skipped: partial run');
      assert(fs.existsSync(path.join(r.out, 'guard_dir.txt')), 'the preservation guard ran');
      const branch = 'work/issue-687-openai-partial';
      const tip = run('git', ['--git-dir', source, 'rev-parse', branch]); assert.equal(tip.code, 0, tip.text);
      assert.equal(run('git', ['--git-dir', source, 'show', tip.text.trim() + ':agent_started.txt']).text.trim(), 'resumed work verified');
      assert.equal(read(path.join(r.out, 'confirmed_commit.txt')).trim(), tip.text.trim());
      assert.equal(run('git', ['--git-dir', source, 'show-ref', '--verify', 'refs/heads/work/issue-687-openai']).code, 128, 'no delivery branch or PR');
      const journal = path.join(r.env.WORK_ROOT, 'openai_spend_unknown');
      const entries = fs.readdirSync(journal).map(name => JSON.parse(read(path.join(journal, name))));
      assert.equal(entries.length, 1); assert.equal(entries[0].status, 'unknown'); assert.equal(entries[0].run.toLowerCase(), r.out.toLowerCase());
    } finally {
      if (busyTrace) write(busyTrace + '.release', 'release');
    }
    // Repairing the ledger and releasing its lock cannot erase the separate unknown entry.
    if (fault !== 'busy') write(path.join(r.env.WORK_ROOT, 'openai_spend.txt'), '');
    const probeBefore = read(r.env.PC_TEST_TRACE);
    const checkoutBefore = read(path.join(r.repo, '.git', 'logs', 'HEAD'));
    const refused = await job('openai', 'account-' + fault, extra);
    assert.equal(refused.code, 3, refused.text + refused.result);
    assert.equal(refused.state.status, 'failed'); assert(refused.result.includes('OpenAI usage unknown'), refused.result);
    assert.equal(refused.repo, r.repo);
    assert(!fs.existsSync(path.join(refused.out, 'base_commit.txt')), 'next paid start refused before checkout');
    assert.equal(read(path.join(refused.repo, '.git', 'logs', 'HEAD')), checkoutBefore, 'refusal leaves the existing slot alone');
    assert.equal(read(r.env.PC_TEST_TRACE), probeBefore, 'next paid start never calls the probe');
    pass('OpenAI ' + fault + ' accounting: guarded partial push retains agent changes, never checked, next paid start refused');
  });
}
function assertEffort(r, model, effort) {
  assert.equal(r.state.model, model);
  assert.equal(r.state.effort, effort);
  assert(r.result.includes('effort: ' + effort), r.result);
  assert.equal(read(path.join(r.out, 'model.txt')).trim(), model + ' --variant ' + effort);
  // Fixture mode starts the stand-in agent without arguments on every arm but openai, so only the probe shows them there.
  const traces = [r.env.PC_TEST_TRACE, ...(model.startsWith('openai/') ? [r.env.PC_TEST_TRACE + '.agent'] : [])];
  for (const trace of traces) {
    const args = JSON.parse(read(trace));
    assert.deepEqual(args.slice(args.indexOf('-m'), args.indexOf('-m') + 2), ['-m', model]);
    assert.deepEqual(args.slice(args.indexOf('--variant'), args.indexOf('--variant') + 2), ['--variant', effort]);
  }
}
async function testOpenAIModels() {
  const openaiOverride = await job('openai', 'override', { WORK_MODEL: openaiReview, WORK_EFFORT: 'MeDiUm' });
  assert.equal(openaiOverride.code, 0, openaiOverride.text + openaiOverride.result);
  assertEffort(openaiOverride, openaiReview, 'medium');
  assert(openaiOverride.result.includes('differs from the arm default ' + openaiDefault));
  const wrongProvider = await job('openai', 'provider', { WORK_MODEL: 'anthropic/claude-opus-5-6' });
  assert.equal(wrongProvider.code, 0, wrongProvider.text + wrongProvider.result);
  assert.equal(wrongProvider.state.model, openaiDefault);
  const unpriced = await job('openai', 'unpriced', { WORK_MODEL: 'openai/unpriced' });
  assert.equal(unpriced.code, 3, unpriced.text + unpriced.result);
  assert(!fs.existsSync(unpriced.env.PC_TEST_TRACE)); assert(!fs.existsSync(unpriced.repo));
  pass('OpenAI medium review effort reaches probe and agent and is stamped, other provider ignored and unpriced model refused');
}
// Issue 860 run 2: exercise the real checkout with local Git data, never publish or discard fixture files.
async function checkoutFixture(source, label, prepare = () => {}, expectedKeep = false, options = {}) {
  const home = path.join(root, 'reuse-' + label), repo = path.join(home, 'repo'), out = path.join(home, 'out');
  fs.mkdirSync(home, { recursive: true }); write(path.join(out, 'result.txt'), '');
  assert.equal(run('git', ['clone', '-q', '-c', 'core.autocrlf=false', '--single-branch', '--branch', 'main', '--no-tags', source, repo]).code, 0);
  const git = args => {
    const r = run('git', ['-C', repo, ...args]); assert.equal(r.code, 0, r.text); return r.text.trim();
  };
  prepare(repo, git);
  const existing = fs.readdirSync(home).filter(n => n.startsWith('repo-kept-'));
  const oldGit = fs.statSync(path.join(repo, '.git'));
  assert.equal((await ps(['init', out, 'fixture/reuse'], defaults)).code, 0);
  const env = gitEnvironment({ ...defaults, PC_TEST_SOURCE: source, PC_TEST_MIRROR: path.join(home, 'mirror.git'), STUB_CHECKOUT_MARKER: path.join(home, 'switch-hook.txt'), ...options.env });
  if (options.warm) {
    assert.equal(run('git', ['clone', '-q', '--bare', '--single-branch', '--branch', 'main', source, env.PC_TEST_MIRROR]).code, 0);
    // Simulate a mirror that previously fetched a published job. The new job need not refetch it.
    assert.equal(run('git', ['--git-dir', env.PC_TEST_MIRROR, 'update-ref', 'refs/heads/fixture/old-pushed', partial]).code, 0);
  }
  const r = await ps(['checkout', repo, out, 'fixture/reuse', ''], env);
  if (options.changed) {
    assert.equal(r.code, 14, r.text);
    assert(r.text.includes('checkout changed while starting; kept as is'), r.text);
    assert.equal(JSON.parse(read(path.join(out, 'status.json'))).status, 'failed');
    assert(fs.existsSync(env.STUB_CHECKOUT_MARKER), 'the edit hook ran between eligibility and the switch');
    assert.equal(fs.statSync(path.join(repo, '.git')).ino, oldGit.ino);
    assert.equal(fs.readdirSync(home).filter(n => n.startsWith('repo-kept-')).length, 0);
    assert(!r.text.includes('local clone attempt') && !r.text.includes('earlier checkout reused in place'), r.text);
    assert(!fs.existsSync(path.join(out, 'base_commit.txt')), 'stop before resume or agent work');
    assert.equal(read(path.join(repo, env.STUB_CHECKOUT_EDIT_PATH || 'progress.txt')), env.STUB_CHECKOUT_EDIT, 'late edit bytes survive');
    return { home, repo, text: r.text };
  }
  assert.equal(r.code, 0, r.text);
  const kept = fs.readdirSync(home).filter(n => n.startsWith('repo-kept-') && !existing.includes(n));
  for (const name of existing) assert(fs.existsSync(path.join(home, name)), 'existing kept copy survives');
  assert.equal(kept.length, expectedKeep ? 1 : 0, r.text);
  assert.equal(git(['symbolic-ref', '--short', 'HEAD']), 'fixture/reuse');
  assert.equal(git(['rev-parse', 'HEAD']), read(path.join(source, 'refs/heads/main')).trim());
  assert.equal(git(['remote', 'get-url', 'origin']), source);
  assert.equal(read(path.join(repo, 'progress.txt')), 'base\n');
  if (!expectedKeep) {
    assert.equal(fs.statSync(path.join(repo, '.git')).ino, oldGit.ino, 'reuse keeps the Git directory');
    assert(r.text.includes('earlier checkout reused in place'), r.text);
    assert(!r.text.includes('local clone attempt'), r.text);
  }
  return { home, repo, old: expectedKeep ? path.join(home, kept[0]) : repo, text: r.text };
}
async function testCleanAndCacheReuse() {
  const source = fixtureSource('reuse-clean');
  const refreshedMain = fixtureCommit({ 'progress.txt': 'base\n', 'upstream.txt': 'fresh upstream\n' }, base, '', source);
  let clean;
  try {
    clean = await checkoutFixture(source, 'clean-pushed', (repo, git) => {
      git(['checkout', '-q', '-b', 'fixture/old-pushed', partial]);
      write(path.join(source, 'refs/heads/main'), refreshedMain + '\n');
      // These stand in for existing kept checkouts. Every byte must remain after the warning.
      for (let i = 0; i < 3; i++) write(path.join(path.dirname(repo), 'repo-kept-old-' + i, 'proof.txt'), 'preserved-' + i);
    }, false, { warm: true });
  } finally { write(path.join(source, 'refs/heads/main'), base + '\n'); }
  assert.equal(read(path.join(clean.repo, 'upstream.txt')), 'fresh upstream\n');
  assert(clean.text.includes('WARNING:') && clean.text.includes('3 repo-kept-* copies'), clean.text);
  for (let i = 0; i < 3; i++) {
    const copy = path.join(clean.home, 'repo-kept-old-' + i);
    assert.equal(read(path.join(copy, 'proof.txt')), 'preserved-' + i);
    assert(clean.text.includes(copy + ': 11 logical bytes'), clean.text);
  }
  pass('clean pushed checkout reuses the Git directory, switches from old branch to main, warns with kept names and sizes, removes nothing');
  const ignored = await checkoutFixture(source, 'unique-ignored', repo => {
    write(path.join(repo, '.git/info/exclude'), 'unique work.blend\n');
    write(path.join(repo, 'unique work.blend'), 'unique ignored work');
  }, true);
  assert.equal(read(path.join(ignored.old, 'unique work.blend')), 'unique ignored work');
  pass('unique ignored file is kept aside and its bytes survive');
  const cache = await checkoutFixture(source, 'cache-only', repo => {
    write(path.join(repo, '.git/info/exclude'), 'godot/.godot/\ngodot/*.import\n');
    write(path.join(repo, 'godot/.godot/imported/cached.bin'), 'cached import');
    write(path.join(repo, 'godot/texture.png.import'), 'import settings');
  });
  assert.equal(read(path.join(cache.repo, 'godot/.godot/imported/cached.bin')), 'cached import');
  assert.equal(read(path.join(cache.repo, 'godot/texture.png.import')), 'import settings');
  pass('cache-only ignored files allow reuse and both cache files survive');
  // Issue 1379 (Artoo on PR 1529): the munition glbs keep their maps embedded, so an image beside them is work: an ignored
  // one named like the body's map, and one at the folder root with no body, both keep the checkout and survive.
  for (const [label, name] of [['munition-map-named', 'godot/fx/munition_bodies/corsair_rockets_corsair_rockets_hull_albedo.jpg'],
    ['munition-map-root', 'godot/fx/munition_bodies/stray_albedo.png']]) {
    const kept = await checkoutFixture(source, label, repo => {
      write(path.join(repo, '.git/info/exclude'), 'godot/fx/munition_bodies/*.jpg\ngodot/fx/munition_bodies/*.png\n');
      write(path.join(repo, name), 'hand-painted map');
    }, true);
    assert.equal(read(path.join(kept.old, name)), 'hand-painted map');
    assert(kept.text.includes('working tree needs keeping:'), kept.text);
    pass(label + ': an ignored image in godot/fx/munition_bodies keeps the checkout and its bytes');
  }
  const pythonCaches = {
    '__pycache__/root.cpython-312.pyc': 'root bytecode',
    'tools/blender/build_sheets/__pycache__/weapon_match.cpython-312.pyc': 'nested bytecode',
    'tools/__pycache__/nested/cache.bin': 'cache folder contents',
    'module.pyc': 'standalone bytecode',
    'tools/compiled/module.pyc': 'nested standalone bytecode'
  };
  const python = await checkoutFixture(source, 'python-caches', (repo, git) => {
    git(['checkout', '-q', '-b', 'fixture/old-pushed', partial]);
    write(path.join(repo, '.git/info/exclude'), '__pycache__/\n*.pyc\n');
    for (const [name, bytes] of Object.entries(pythonCaches)) write(path.join(repo, name), bytes);
  }, false, { warm: true });
  for (const [name, bytes] of Object.entries(pythonCaches)) assert.equal(read(path.join(python.repo, name)), bytes);
  pass('pushed checkout with only ignored Python caches reuses in place and preserves every cache byte');
}
async function testSharedShipCopySafety() {
  const source = fixtureSource('reuse-ship-safety');
  const ship = 'godot/assets/ships/B16_23/armor plate.glb';
  const profile = path.join(root, 'ship-profile');
  const sharedShip = path.join(profile, 'Downloads/voidsworn_test/build', ship);
  write(sharedShip, 'hull-A');
  function copyShip(repo) {
    write(path.join(repo, '.git/info/exclude'), 'godot/assets/ships/*/\n');
    fs.mkdirSync(path.dirname(path.join(repo, ship)), { recursive: true });
    fs.copyFileSync(sharedShip, path.join(repo, ship));
  }
  const env = { USERPROFILE: profile };
  await checkoutFixture(source, 'late-shared-ship-edit', copyShip, false, {
    changed: true, env: { ...env, STUB_CHECKOUT_EDIT: 'hull-B', STUB_CHECKOUT_EDIT_PATH: ship }
  });
  pass('a byte change to a shared ship after eligibility stops the job and survives the switch');

  const linked = await checkoutFixture(source, 'linked-shared-ship', repo => {
    write(path.join(repo, '.git/info/exclude'), 'godot/assets/ships/*/\n');
    const linkedDir = path.dirname(path.join(repo, ship));
    fs.mkdirSync(path.dirname(linkedDir), { recursive: true });
    fs.symlinkSync(path.dirname(sharedShip), linkedDir, 'junction');
  }, true, { env });
  assert(linked.text.includes('shared ship copy could not be verified'), linked.text);
  assert(fs.lstatSync(path.dirname(path.join(linked.old, ship))).isSymbolicLink());
  assert.equal(read(path.join(linked.old, ship)), 'hull-A');
  pass('a junction to the shared build keeps the checkout and the junction');

  const collisionTip = fixtureCommit({ godot: 'incoming tracked file\n', 'progress.txt': 'base\n' }, base, '', source);
  const collision = await checkoutFixture(source, 'shared-ship-collision', repo => {
    copyShip(repo);
    write(path.join(source, 'refs/heads/main'), collisionTip + '\n');
  }, true, { env });
  assert(collision.text.includes('cache would be overwritten by incoming file: ' + ship), collision.text);
  assert.equal(read(path.join(collision.old, ship)), 'hull-A');
  assert.equal(read(path.join(collision.repo, 'godot')), 'incoming tracked file\n');
  assert.equal(read(sharedShip), 'hull-A');
  pass('an incoming tracked file that collides with an identical ship copy keeps the checkout and both copies');
}
async function testKeptLookalikes() {
  const source = fixtureSource('reuse-lookalikes');
  for (const [label, name, exclude] of [
    ['untracked-pyc', 'module.pyc', ''],
    ['untracked-pycache', 'tools/__pycache__/module.pyc', ''],
    ['other-ignored', 'notes.txt', 'notes.txt\n'],
    ['other-untracked', 'notes.txt', ''],
    ['pycache-lookalike', 'tools/__pycache__backup/module.bin', '__pycache__backup/\n'],
    ['pyc-lookalike', 'module.pyc.backup', '*.backup\n'],
    ['quoted-pyc', 'tools/folder with spaces/module.pyc', '*.pyc\n']
  ]) {
    const kept = await checkoutFixture(source, label, repo => {
      write(path.join(repo, '.git/info/exclude'), label.startsWith('untracked-') ? 'tools/__pycache__/safe.pyc\n' : '__pycache__/\n*.pyc\n' + exclude);
      write(path.join(repo, 'tools/__pycache__/safe.pyc'), 'ignored cache');
      write(path.join(repo, name), 'unique work');
    }, true);
    assert.equal(read(path.join(kept.old, name)), 'unique work');
    assert.equal(read(path.join(kept.old, 'tools/__pycache__/safe.pyc')), 'ignored cache');
    assert(kept.text.includes('working tree needs keeping:'), kept.text);
    if (label.startsWith('untracked-')) assert(kept.text.includes('?? ' + name), kept.text);
    pass(label + ': checkout and all bytes kept aside even beside a Python cache');
  }
}
async function testCampaignParityCleanup() {
  const home = path.join(root, 'campaign-parity'), dir = path.join(home, 'godot/campaign/test');
  const bat = path.join(home, 'tools/pc/parity_campaign.bat');
  write(bat, read(path.join(here, 'parity_campaign.bat')));
  write(path.join(path.dirname(bat), 'tmo.bat'), `@echo off\r\ncall "${path.join(here, 'tmo.bat')}" %*\r\nexit /b %ERRORLEVEL%\r\n`);
  write(path.join(home, 'godot/project.godot'), '');
  write(path.join(home, 'godot/campaign/data/campaign_tables.json'), '{"sha256":"fixture"}');
  write(path.join(dir, 'node/golden_campaign.js'), 'require("fs").writeFileSync(process.argv[3], process.argv[2]);');
  write(path.join(dir, 'node/compare_campaign.js'), `
    const fs = require('fs');
    const same = fs.readFileSync(process.argv[2]).equals(fs.readFileSync(process.argv[3]));
    console.log(same ? 'match' : 'fixture mismatch');
    process.exitCode = same ? 0 : 1;
  `);
  write(path.join(dir, 'node/cross_twin_handoff_test.js'), 'process.exitCode = 0;');
  write(path.join(home, 'compile.ps1'), `
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.IO;
public static class CampaignFixture {
  public static int Main(string[] args) {
    int separator = Array.IndexOf(args, "--");
    if (separator < 0 || args[0] != "--headless") return 1;
    int scriptIdx = Array.IndexOf(args, "--script");
    if (scriptIdx >= 0 && scriptIdx + 1 < args.Length && args[scriptIdx + 1].EndsWith("reseal_tables.gd")) {
      if (separator + 1 >= args.Length || args[separator + 1] != "check") return 1;
      Console.WriteLine("PASS: reseal tables");
      return 0;
    }
    string folder = args[separator + 1];
    bool fail = Environment.GetEnvironmentVariable("PC_TEST_CAMPAIGN_MISMATCH") == "1";
    for (int i = separator + 2; i < args.Length; i++) {
      string seed = args[i];
      File.WriteAllText(Path.Combine(folder, "c" + seed + ".jsonl"), fail && seed == "1" ? "different" : seed);
    }
    return 0;
  }
}
'@ -OutputAssembly (Join-Path $PSScriptRoot 'godot.exe') -OutputType ConsoleApplication
  `);
  const built = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(home, 'compile.ps1')]);
  assert.equal(built.code, 0, built.text);
  write(path.join(home, 'godot_path.txt'), path.join(home, 'godot.exe') + '\r\n');
  const launch = mismatch => runEntryPoint('""' + bat + '" nopause"', {
    PATH: path.dirname(process.execPath) + path.delimiter + process.env.PATH,
    PC_TEST_CAMPAIGN_MISMATCH: mismatch, PC_RUNNER_TEST: '1', PC_STEP_SCRATCH_PARENT: home,
    PC_TEST_TIMEOUT_LOG: path.join(home, 'timeouts.log'), PC_RUN_SCRATCH: '', PC_REAL_PROFILE: '', PC_GPU_MODE: ''
  });
  const failed = await launch('1');
  assert.equal(failed.code, 1, failed.text);
  assert(failed.text.includes('fixture mismatch'), failed.text);
  assert.equal(fs.readdirSync(path.join(dir, 'golden')).length, 30);
  assert.equal(fs.readdirSync(path.join(dir, 'out')).length, 32);
  assert.equal(read(path.join(dir, 'golden/c1.jsonl')), '1');
  assert.equal(read(path.join(dir, 'out/c1.jsonl')), 'different');
  assert(read(path.join(dir, 'parity_campaign_log.txt')).includes('fixture mismatch'));

  const succeeded = await launch('0');
  assert.equal(succeeded.code, 0, succeeded.text);
  assert(succeeded.text.includes('matches the game on all 30 seeded runs'), succeeded.text);
  assert.deepEqual(fs.readdirSync(path.join(dir, 'golden')), []);
  assert.deepEqual(fs.readdirSync(path.join(dir, 'out')), []);
  const log = read(path.join(dir, 'parity_campaign_log.txt'));
  assert.match(log, /Godot profile: /);
  assert(log.includes('PASS'));
  pass('campaign parity uses a throwaway profile, keeps mismatch records, and clears generated output after a pass');
}
async function testLateCheckoutEdits() {
  const source = fixtureSource('reuse-late-edit');
  const lateEdit = 'tracked edit written during startup\r\n';
  const changed = await checkoutFixture(source, 'late-tracked-edit', () => {}, false, {
    changed: true, env: { STUB_CHECKOUT_EDIT: lateEdit }
  });
  assert.equal(run('git', ['-C', changed.repo, 'symbolic-ref', '--short', 'HEAD']).text.trim(), 'fixture/reuse');
  pass('tracked edit after eligibility survives the branch switch and stops the job with failed status');
  await checkoutFixture(source, 'late-status-failure', () => {}, false, {
    changed: true, env: { STUB_CHECKOUT_EDIT: lateEdit, STUB_RECHECK_FAIL: '1' }
  });
  pass('unreadable status after the branch switch fails closed and keeps late edit bytes');
  try {
    await checkoutFixture(source, 'late-edit-blocks-switch', () => write(path.join(source, 'refs/heads/main'), conflicting + '\n'), false, {
      changed: true, env: { STUB_CHECKOUT_EDIT: lateEdit }
    });
    pass('late tracked edit that blocks the branch switch survives and stops with the same clear message');
  } finally { write(path.join(source, 'refs/heads/main'), base + '\n'); }
}
async function testIncomingCheckoutCollisions() {
  const source = fixtureSource('reuse-collisions');
  for (const [label, incoming, cachePath] of [
    ['python-file-collision', 'module.pyc', 'module.pyc'],
    ['python-parent-collision', 'tools', 'tools/__pycache__/module.pyc']
  ]) {
    const tip = fixtureCommit({ [incoming]: 'incoming tracked file\n', 'progress.txt': 'base\n' }, base, '', source);
    write(path.join(source, 'refs/heads/main'), tip + '\n');
    try {
      const collision = await checkoutFixture(source, label, (repo, git) => {
        git(['checkout', '-q', '--detach', base]);
        write(path.join(repo, '.git/info/exclude'), '__pycache__/\n*.pyc\n');
        write(path.join(repo, cachePath), 'Python cache must survive collision');
      }, true);
      assert.equal(read(path.join(collision.old, cachePath)), 'Python cache must survive collision');
      assert.equal(read(path.join(collision.repo, incoming)), 'incoming tracked file\n');
      assert(collision.text.includes('cache would be overwritten by incoming file:'), collision.text);
      pass(label + ': incoming tracked collision keeps the checkout and Python cache intact');
    } finally { write(path.join(source, 'refs/heads/main'), base + '\n'); }
  }
  const collisionTip = fixtureCommit({ 'godot': 'incoming tracked file\n', 'progress.txt': 'base\n' }, base, '', source);
  write(path.join(source, 'refs/heads/main'), collisionTip + '\n');
  try {
    const collision = await checkoutFixture(source, 'cache-collision', (repo, git) => {
      git(['checkout', '-q', '--detach', base]);
      write(path.join(repo, '.git/info/exclude'), 'godot/.godot/\n');
      write(path.join(repo, 'godot/.godot/cache.bin'), 'cache must survive collision');
    }, true);
    assert.equal(read(path.join(collision.old, 'godot/.godot/cache.bin')), 'cache must survive collision');
    assert.equal(read(path.join(collision.repo, 'godot')), 'incoming tracked file\n');
    pass('incoming tracked path that collides with an ignored cache keeps the old checkout and cache intact');
  } finally { write(path.join(source, 'refs/heads/main'), base + '\n'); }
}
async function testKeptCheckoutHistory() {
  const source = fixtureSource('reuse-history');
  const privateTip = fixtureCommit({ 'progress.txt': 'private commit\n' }, base, '', source);
  const unpushed = await checkoutFixture(source, 'unpushed', (repo, git) => {
    git(['fetch', '-q', source, privateTip]);
    git(['checkout', '-q', '-b', 'fixture/private', privateTip]);
  }, true);
  assert.equal(read(path.join(unpushed.old, 'progress.txt')), 'private commit\n');
  assert.equal(run('git', ['-C', unpushed.old, 'rev-parse', 'HEAD']).text.trim(), privateTip);
  pass('unpushed commit is kept aside with its branch and work intact');
  const abandoned = await checkoutFixture(source, 'reflog-only', (repo, git) => {
    git(['fetch', '-q', source, privateTip]);
    git(['checkout', '-q', '--detach', privateTip]);
    git(['checkout', '-q', 'main']);
  }, true);
  assert(run('git', ['-C', abandoned.old, 'reflog', '--format=%H']).text.includes(privateTip));
  pass('unpushed history reachable only from the reflog is kept aside');
  const dirty = await checkoutFixture(source, 'dirty-tracked', repo => write(path.join(repo, 'progress.txt'), 'uncommitted edits\n'), true);
  assert.equal(read(path.join(dirty.old, 'progress.txt')), 'uncommitted edits\n');
  pass('dirty tracked file is kept aside with edits intact');
  const hidden = await checkoutFixture(source, 'hidden-tracked', (repo, git) => {
    git(['update-index', '--assume-unchanged', 'progress.txt']);
    write(path.join(repo, 'progress.txt'), 'hidden edits\n');
  }, true);
  assert.equal(read(path.join(hidden.old, 'progress.txt')), 'hidden edits\n');
  pass('index flags that hide tracked edits cause the checkout to be kept');
}
async function testClaimRules() {
  // R468: trust only the REST issue opener, never labels, collaborator badges, or even a trusted author's comment.
  const branchRefusal = 'delivery branch opus/issue-687 from another seat exists';
  await parallel(['codex', 'deepseek', 'kimi', 'kimicode'], async arm => {
    await parallel([['closed', 'not an open job'], ['claimed', 'already carries running'],
      ['outside-opener', 'was not opened by the owner or Board'],
      ['other-pr', 'open PR #700'], ['other-branch', branchRefusal],
      ['other-branch-missing', branchRefusal], ['other-branch-empty', branchRefusal],
      ['other-branch-capped', branchRefusal], ['other-branch-rename', branchRefusal],
      ['no-current', 'found 0'], ['two-current', 'found 2'],
      ['two-fixed', 'fixed blocks: 2']], async ([scenario, reason]) => {
      const r = await job(arm, scenario);
      assert.equal(r.code, 14, r.text + '\n' + r.result);
      assert.equal(r.state.status, 'failed'); assert(r.result.includes(reason), r.result);
      assert(!fs.existsSync(r.repo), 'refusal before checkout');
      assert(!fs.existsSync(r.env.PC_TEST_TRACE), 'refusal before model probe');
      const calls = read(r.env.PC_TEST_GH_TRACE).trim().split(/\r?\n/).filter(Boolean).map(l => JSON.parse(l));
      assert(calls.every(c => c.method === 'GET'), 'refusal cannot change another claim');
      assert.equal(JSON.parse(read(r.env.PC_TEST_GH_DB)).running, scenario === 'claimed');
      pass(arm + ': ' + scenario + ' refuses before checkout, probe or agent, with no GitHub writes');
    });
    if (arm==='codex') {
      const board=await job(arm,'board-opener');
      assert.equal(board.code,0,board.text+board.result);
      assert(fs.existsSync(path.join(board.repo,'agent_started.txt')));
    }
    const fromBase = await job(arm, 'other-branch-base');
    assert.equal(fromBase.code, 0, fromBase.text + '\n' + fromBase.result);
    assert(fromBase.result.includes("Base branch opus/issue-687 from another seat is this job's Base; does not block issue #687"), fromBase.result);
    assert.equal(read(path.join(fromBase.repo, 'other-seat.txt')), 'from the other seat\n');
    assert(fs.existsSync(path.join(fromBase.repo, 'agent_started.txt')), fromBase.result);
    pass(arm + ': other-seat branch named as Base passes validation, merges and starts the agent');
    const reviews = await job(arm, 'other-branch-reviews');
    assert.equal(reviews.code, 0, reviews.text + '\n' + reviews.result);
    assert(reviews.result.includes('review notes only: neon/issue-687-look-partial does not block issue #687'), reviews.result);
    assert(fs.existsSync(path.join(reviews.repo, 'agent_started.txt')), reviews.result);
    pass(arm + ': review-only branch from another seat logs the exception and starts the agent');
    const rerun = await job(arm, 'same-seat');
    assert.equal(rerun.code, 0, rerun.text + '\n' + rerun.result);
    assert(fs.existsSync(path.join(rerun.repo, 'agent_started.txt')), rerun.result);
    const task = read(path.join(rerun.out, arm === 'codex' ? 'CODEX_TASK.md' : 'WORK_TASK.md'));
    assert(task.includes('Inline instructions.') && !task.includes('OLD BRIEF'), task);
    assert.equal(read(path.join(rerun.out, 'effective_tier.txt')).trim(), 'normal');
    assert(task.includes('Also run focused checks'), task);
    const calls = read(rerun.env.PC_TEST_GH_TRACE).trim().split(/\r?\n/).filter(Boolean).map(l => JSON.parse(l));
    assert(calls.some(c => c.method === 'POST' && /\/labels$/.test(c.endpoint)), 'successful claim sets running');
    assert(calls.some(c => c.payload?.body?.includes('claimed before checkout and model calls')), 'successful claim writes its status comment');
    pass(arm + ': same-seat branch and PR rerun starts with a bold marker, current brief only and Codex-only Effort');
    const fresh = await job(arm, 'new-job');
    assert.equal(fresh.code, 0, fresh.text + '\n' + fresh.result);
    assert(fs.existsSync(path.join(fresh.repo, 'agent_started.txt')), fresh.result);
    const freshTask = read(path.join(fresh.out, arm === 'codex' ? 'CODEX_TASK.md' : 'WORK_TASK.md'));
    assert(freshTask.includes('Finish the new fixture job.') && !freshTask.includes('THIS IS THE JOB NOW'), freshTask);
    assert.equal(read(path.join(fresh.out, 'effective_tier.txt')).trim(), 'light');
    assert.doesNotMatch(freshTask, /run focused checks|checks are node|parity\.bat/);
    assert(!JSON.parse(read(fresh.env.PC_TEST_GH_DB)).running, 'finished new job releases its claim');
    pass(arm + ': a new job with one fixed block and no run history runs its whole body without a marker');
  });
  const effortMissing = await job('codex', 'no-effort');
  assert.equal(effortMissing.code, 14); assert(!fs.existsSync(effortMissing.repo));
  assert(effortMissing.result.includes('Codex fixed block needs Effort'), effortMissing.result);
  pass('Codex alone refuses a missing Effort line before checkout');
}
async function testClaimFailures() {
  await parallel(['codex', 'deepseek', 'kimicode'], async arm => {
    const failure = await job(arm, 'claim-failure', { PC_TEST_GH_FAIL: 'POST repos/rcbailey12/voidsworn/issues/687/comments' });
    assert.equal(failure.code, 14, failure.text + failure.result);
    assert(!fs.existsSync(failure.repo)); assert(!fs.existsSync(failure.env.PC_TEST_TRACE));
    assert(!JSON.parse(read(failure.env.PC_TEST_GH_DB)).running, 'failed comment claim rolls back its label');
    assert(failure.result.includes('cannot validate or claim job'), failure.result);
    pass(arm + ': failed status-comment claim stops before checkout or model calls and releases only its label');
  });
}
async function testFailureReports() {
  const fakeKey = 'fixture-key-value';
  const fakeToken = 'ghp_fixture_token_not_a_real_credential';
  const opaqueToken = 'Fixture9+Unlabelled7/Opaque6Value12=';
  const fakeAssignedKey = 'fixture-assignment-value';
  const privatePath = 'C:\\Users\\Fixture Person\\AppData\\private.txt';
  const publicPath = 'C:\\Users\\Fixture Person\\Downloads\\voidsworn_test\\board\\run.log';
  const runId = 'voidsworn-run-2840-bc12ce26cd7c4119931de84eeef7e563';
  const runPass = `PASS D:\\Temp\\${runId}\\check.log`;
  const forwardPass = `PASS D:/Temp/${runId}/check.log`;
  const profileRun = 'C:\\Users\\Fixture Person\\AppData\\Local\\Temp\\' + runId;
  const tokenWithPath = `opaque with path ${opaqueToken} D:\\Temp\\${runId}\\check.log`;
  const probeLog = [...Array.from({length: 21}, (_, i) => `probe line ${i + 1}`), `literal ${fakeKey}`,
    `provider ${fakeToken}`, `OPENAI_API_KEY=${fakeAssignedKey}`, `private ${privatePath}`, `safe ${publicPath}`,
    runPass, forwardPass, 'PASS ' + profileRun + '\\check.log', tokenWithPath,
    'traversal ' + profileRun + '\\..\\private.txt', '```', 'fixture probe failed'].join('\n');
  await parallel(['codex', 'deepseek', 'reporting-error'], async arm => {
    const failed = await job(arm === 'reporting-error' ? 'codex' : arm, 'failure-tail-' + arm, {
      STUB_PROBE_EXIT: '37', STUB_PROBE_LOG: probeLog, FIXTURE_API_KEY: fakeKey,
      PC_TEST_GH_FAIL: arm === 'reporting-error' ? 'PATCH' : ''
    });
    assert.equal(failed.code, 14, failed.text + failed.result); // The batch retains its pre-existing exit code.
    assert.equal(failed.state.status, 'failed');
    assert.equal(read(failed.env.PC_TEST_TRACE).trim().split(/\r?\n/).length, 1, 'ordinary probe failures do not retry');
    const db = JSON.parse(read(failed.env.PC_TEST_GH_DB));
    assert.equal(db.running, false);
    assert.equal(db.comments.length, 1);
    const block = failed.state.failure_detail;
    const lines = block.split('\n');
    assert.equal(lines[0], 'Failed step: preflight (exit 37)');
    assert.equal(lines[1], '````text');
    assert.equal(lines.at(-1), '````');
    assert.equal(lines.length, 23);
    assert(!lines.includes('probe line 1') && lines.includes('probe line 21'), block);
    assert(![fakeKey, fakeToken, opaqueToken, fakeAssignedKey, 'Fixture Person'].some(value => block.includes(value)), block);
    assert(lines.includes('literal [redacted]') && lines.includes('safe Downloads\\voidsworn_test\\board\\run.log'), block);
    assert(lines.includes(runPass) && lines.includes(forwardPass) && lines.includes('PASS TEMP\\' + runId + '\\check.log'), block);
    assert(!lines.some(line => line.includes('private.txt')), block);
    assert(lines.includes('fixture probe failed'), block);
    assert(failed.result.replace(/\r\n/g, '\n').includes(block), failed.result);
    assert.equal(failed.result.split('Failed step: preflight').length, 2, 'one result block even when finish runs again');
    if (arm === 'reporting-error') {
      assert.match(failed.result, /WARNING: GitHub status PATCH issues\/comments\//);
      assert.match(db.comments[0].body, /Runner status: running/);
    } else {
      assert.match(db.comments[0].body, /Runner status: failed/);
      assert.equal(db.comments[0].body.replace(/\r\n/g, '\n').split('- Result: ')[1].trimEnd(),
        'runner exit 14; see the local run folder\n- Failed step: preflight (exit 37)\n- Log: preflight_log.txt');
    }
  });
  const marker = 'PRIVATE_MARKER_2385';
  for (const arm of ['codex', 'deepseek']) {
    const failed = await job(arm, 'private-agent-log', {
      PC_TEST_STOP_BEFORE_PUBLISH: '0', STUB_AGENT_EXIT: '37', STUB_AGENT_LOG: marker,
      CX: '0' // A work-arm fixture can inherit this from the Codex runner that started the standing checks.
    });
    assert.equal(failed.state.status, 'partial', failed.result);
    assert.match(read(path.join(failed.out, 'log.txt')), new RegExp(marker));
    assert.match(failed.state.failure_detail, /Failed step: agent \(exit 37\)[\s\S]*PRIVATE_MARKER_2385/);
    assert(failed.result.replace(/\r\n/g, '\n').includes(failed.state.failure_detail));
    const db = JSON.parse(read(failed.env.PC_TEST_GH_DB));
    assert.equal(db.running, false);
    assert.equal(db.comments.length, 1);
    const body = db.comments[0].body.replace(/\r\n/g, '\n');
    assert.doesNotMatch(body, new RegExp(marker));
    const cleanupReceipt = arm === 'codex' ? '\n- Agent process tree: verified empty. See result.txt for cleanup.' : '';
    assert.equal(body.split('- Result: ')[1].trimEnd(),
      'agent exit 37\n- Failed step: agent (exit 37)\n- Log: log.txt' + cleanupReceipt);
  }
  const clean = await job('codex', 'success-with-log');
  assert.equal(clean.code, 0, clean.text + clean.result);
  assert(fs.existsSync(path.join(clean.out, 'log.txt')));
  assert(!clean.result.includes('Failed step:'));
  assert(!JSON.parse(read(clean.env.PC_TEST_GH_DB)).comments[0].body.includes('Failed step:'));
  pass('Codex and work-arm failures edit one comment with fixed diagnostics, save redacted tails locally, and keep passes unchanged');
}
async function testSandboxHandoff() {
  // Run the production batch subroutine and real watchdog, with a strict CLI stand-in and a harmless PowerShell child.
  const handoff = codexBat.split(/\r?\n:scratch_handoff\r?\n/)[1].split(/\r?\n:relayshots\r?\n/)[0];
  const warning = 'Runner warning: sandbox cleanup or ACL handoff incomplete (exit 37). See result.txt.';
  for (const [label, childExit] of [['clean', 0], ['failed', 37], ['preflight-failed', 37]]) {
    const home = path.join(root, 'handoff ' + label);
    const repo = path.join(home, 'repo');
    const out = path.join(home, 'out');
    const scratch = path.join(home, 'scratch');
    const watchdog = path.join(home, 'tools');
    const npm = path.join(home, 'appdata', 'npm');
    const sid = 'S-1-5-21-1-2-3-1001';
    const env = { ...defaults, USERPROFILE: home, APPDATA: path.dirname(npm), PC_RUN_TEMP: home, PC_RUN_SCRATCH: scratch,
      TEMP: scratch, TMP: scratch, TMPDIR: scratch, PC_HANDOFF_SID: sid, PC_RUNNER_HANDOFF_EXIT: '',
      // Local smoke may run after the enclosing lane has already handed off its own checkout.
      PC_HANDOFF_DONE: '', CODEX_SLOT_ATTEMPT: '',
      PC_TEST_GH_DB: path.join(home, 'gh-db.json'),
      PC_TEST_GH_TRACE: path.join(home, 'gh.jsonl'), PC_TEST_TRACE: path.join(home, 'probe.txt'),
      TMO_REPO: '', TMO_OUT: '', TMO_LOG: '', TMO_ERR_LOG: '', TMO_FATAL_PATTERN: '' };
    for (const dir of [out, scratch, repo]) fs.mkdirSync(dir, { recursive: true });
    for (const file of ['tmo.bat', 'run_timeout.ps1', 'gpu_slots.js', 'facts.json']) write(path.join(watchdog, file), read(path.join(here, file)));
    const script = path.join(watchdog, 'sandbox_handoff.ps1');
    write(script, `Write-Output 'handoff child ran'\r\nexit ${childExit}\r\n`);
    write(path.join(npm, 'codex.cmd'), '@node "%~dp0sandbox-stub.js" %*\r\n@exit /b %ERRORLEVEL%\r\n');
    const expected = ['sandbox', '--', 'powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
      '-File', script, out, repo, sid, '-PcRoot', home, '-ScratchRoot', home];
    write(path.join(npm, 'sandbox-stub.js'), `
const args = process.argv.slice(2);
require('assert').deepStrictEqual(args, ${JSON.stringify(expected)});
const child = require('child_process').spawnSync(args[2], args.slice(3), { stdio: 'inherit' });
if (child.error) throw child.error;
process.exitCode = child.status ?? 125;
`);
    const batch = path.join(home, 'handoff.bat');
    write(batch, ['@echo off', 'setlocal', 'set "PUSHMODE=real"', 'set "PC_RUNNER_TEST=0"', 'set "TMO_OWN_COPY=1"',
      `set "TP=${watchdog}${path.sep}"`, `set "ROOT=${home}"`, `set "R=${repo}"`, `set "O=${out}"`,
      'cd /d "%R%" || exit /b 125', 'call :scratch_handoff', 'set "PC_RUNNER_TEST=1"',
      `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "${path.join(here, 'runner_common.ps1')}" finish "%O%" ${label === 'preflight-failed' ? 14 : 0} "" real 1`,
      'if errorlevel 1 exit /b %ERRORLEVEL%', 'if not defined PC_RUNNER_HANDOFF_EXIT exit /b 0',
      'exit /b %PC_RUNNER_HANDOFF_EXIT%', ':scratch_handoff', handoff.replace(/\r?\n/g, '\r\n')].join('\r\n'));
    write(path.join(out, 'result.txt'), '');
    write(env.PC_TEST_GH_DB, JSON.stringify(gh.database(2645, base)));
    for (const args of [['init', out, 'codex/issue-2645'], ['announce', out, '2645', 'codex', repo, '21600', 'fixture resume', 'real']]) {
      const step = await ps(args, env);
      assert.equal(step.code, 0, step.text);
    }
    let priorComment;
    if (label === 'preflight-failed') {
      const created = await ps(['scratch', out, repo], env);
      assert.equal(created.code, 0, created.text);
      const step = await ps(['preflight', out, repo, 'codex', agent, 'gpt-6.2-sol', ''], {
        ...env, PC_RUN_SCRATCH: read(path.join(out, 'scratch_path.txt')).trim(),
        PYTHONDONTWRITEBYTECODE: '1', STUB_PROBE_LOG: 'fixture preflight failure', STUB_PROBE_EXIT: '23'
      });
      assert.equal(step.code, 14, step.text);
      priorComment = JSON.parse(read(env.PC_TEST_GH_DB)).comments[0].body.trimEnd();
      assert.match(priorComment, /Failed step: preflight \(exit 23\)/);
    } else {
      write(path.join(out, 'run_commit.txt'), base);
      write(path.join(out, 'confirmed_commit.txt'), base);
    }
    const result = await runEntryPoint(`""${batch}""`, env);
    const log = read(path.join(out, 'result.txt'));
    assert.equal(result.code, childExit, result.text + log);
    assert.match(log, /handoff child ran/);
    assert(log.includes(`sandbox handoff exit ${childExit}`), log);
    const db = JSON.parse(read(env.PC_TEST_GH_DB));
    assert.equal(db.running, false);
    assert.equal(db.comments.length, 1);
    const comment = db.comments[0].body;
    if (priorComment) assert.equal(comment, `${priorComment}\n- ${warning}`);
    else {
      assert.match(comment, /Runner status: finished/);
      assert.equal(comment.includes(warning), childExit !== 0, comment);
    }
  }
  pass('sandbox handoff runs via the watchdog, propagates nonzero exit to the test, and warns in the same status comment');
}
async function testFinishReleasesClaimBeforeCleanup() {
  const home = path.join(root, 'finish-claim');
  const out = path.join(home, 'out');
  const repo = path.join(home, 'board', 'repo');
  const log = path.join(out, 'result.txt');
  const env = { ...defaults, USERPROFILE: home, PC_RUN_TEMP: home,
    PC_TEST_GH_DB: path.join(home, 'gh-db.json'), PC_TEST_GH_TRACE: log };
  // Use one transcript for the fake REST calls and the real cleanup logs. No timing or large checkout needed.
  write(log, '');
  write(env.PC_TEST_GH_DB, JSON.stringify(gh.database(2262, base)));
  write(path.join(path.dirname(repo), 'repo-kept-newest', 'fixture.txt'), 'kept checkout');
  for (const args of [
    ['init', out, 'codex/issue-2262'],
    ['announce', out, '2262', 'codex', repo, '21600', 'fixture resume', 'real'],
    ['scratch', out]
  ]) {
    const step = await ps(args, env);
    assert.equal(step.code, 0, step.text);
  }
  assert.equal(JSON.parse(read(env.PC_TEST_GH_DB)).running, true);
  write(path.join(out, 'run_commit.txt'), base);
  write(path.join(out, 'confirmed_commit.txt'), base);
  const finish = await ps(['finish', out, '0', '', 'real', '1', repo], {
    ...env, PC_RUN_SCRATCH: read(path.join(out, 'scratch_path.txt')).trim()
  });
  assert.equal(finish.code, 0, finish.text);
  const state = JSON.parse(read(path.join(out, 'status.json')));
  const db = JSON.parse(read(env.PC_TEST_GH_DB));
  assert.equal(state.status, 'checked_push');
  assert.equal(state.confirmed_commit, base);
  assert.equal(state.github.claimed, false);
  assert.equal(db.running, false);
  assert.match(db.comments[0].body, /Runner status: finished/);
  const lines = read(log).split(/\r?\n/).map(line => line.trim());
  const call = (method, endpoint) => lines.findIndex(line => {
    if (!line.startsWith('{')) return false;
    const entry = JSON.parse(line);
    return entry.method === method && entry.endpoint === 'repos/rcbailey12/voidsworn/' + endpoint;
  });
  const comment = call('PATCH', 'issues/comments/' + state.github.comment);
  const release = call('DELETE', 'issues/2262/labels/running');
  const scratch = lines.findIndex(line => line.startsWith('run scratch removed:'));
  const kept = lines.findIndex(line => line.startsWith('kept checkout retained (newest):'));
  assert(comment >= 0 && release > comment && scratch > release && kept > release,
    `expected comment and label release before both cleanups, got lines ${comment}, ${release}, ${scratch}, ${kept}`);
  pass('finish records the checked push and releases the claim before scratch and kept-checkout cleanup');
}
async function testAssignedBranch() {
  await parallel([
    ['codex', 'moved-seat', 'Branch: assigns'],
    ['deepseek', 'moved-arm', 'Branch: assigns'],
    ['codex', 'moved-owner', 'Owner: muse does not match']
  ], async ([arm, scenario, reason]) => {
    const r = await job(arm, scenario);
    assert.equal(r.code, 14, r.text + r.result);
    assert(r.result.includes(reason), r.result);
    assert(!fs.existsSync(r.repo) && !fs.existsSync(r.env.PC_TEST_TRACE), 'assignment refusal precedes checkout and model calls');
    const calls = read(r.env.PC_TEST_GH_TRACE).trim().split(/\r?\n/).map(l => JSON.parse(l));
    assert(calls.length && calls.every(c => c.method === 'GET'), 'assignment refusal precedes any claim');
    pass(arm + ': ' + scenario + ' refuses before any claim or agent call');
  });
  const override = 'fixture/assigned-issue-687';
  const source = fixtureSource('assigned-branch');
  write(path.join(source, 'refs/heads', override + '-partial'), partial + '\n');
  const r = await job('codex', 'test-push-override', { PC_TEST_SOURCE: source, CODEX_TEST_BRANCH: override });
  assert.equal(r.code, 0, r.text + r.result);
  assert.equal(r.state.branch, override);
  assert(fs.existsSync(path.join(r.repo, 'agent_started.txt')));
  pass('fixture push override still validates the issue against the actual Codex assignment');
}
function testLaneRouting() {
  const profile = path.join(root, 'lane-route');
  const pc = path.join(profile, 'Downloads', 'voidsworn_test');
  const env = { USERPROFILE: profile, CODEX_TEST_ROOT: '', CODEX_LOCKED_REPO: '', PC_RUNNER_TEST: '0', PC_GPU_WAIT_SECONDS: '' };
  const upstream = fixtureSource('lane-refresh-upstream');
  const fixtureFacts = JSON.parse(read(path.join(here, 'facts.json')));
  const sourceFiles = new Set([...runnerFiles, ...fixtureFacts.tools.hashed.map(file => file.replace(/\\/g, '/'))]);
  const files = Object.fromEntries([...sourceFiles]
    .map(file => ['tools/pc/' + file, read(path.join(here, file)).replace(/\r\n/g, '\n')]));
  fixtureFacts.tools.hashed.push('fixture_guarded.txt');
  files['tools/pc/facts.json'] = JSON.stringify(fixtureFacts) + '\n';
  files['tools/pc/fixture_guarded.txt'] = 'guarded by the installed version\n';
  // Stop at the batch handoff, with the real lookup and no issue claim or agent launch.
  files['tools/pc/codex_issue.ps1'] = `
    . (Join-Path $PSScriptRoot 'runner_common.ps1') cleanup-library
    $mirror = Repo-Mirror (Split-Path -Leaf (Split-Path -Parent $env:R))
    @{ repo = $env:R; out = $env:O; lane = $env:CODEX_LANE; gpu = [string]$env:PC_GPU_LANE; mirror = $mirror } | ConvertTo-Json -Compress
  `;
  write(path.join(upstream, 'refs/heads/main'), fixtureCommit(files, base, '', upstream) + '\n');
  // Only a local remote is allowed. Run the actual archive, CRLF conversion and lane install.
  const refreshed = path.join(pc, 'build_f', 'tools');
  write(path.join(refreshed, 'old.txt'), 'old tools');
  const refresh = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
    path.join(here, 'lane_tools_refresh.ps1'), '-Build', 'build_f', '-WithToolsLive', '-NoRotate'], {
    ...env, GIT_ALLOW_PROTOCOL: 'file', GIT_CONFIG_COUNT: '1',
    GIT_CONFIG_KEY_0: `url.${pathToFileURL(upstream).href}.insteadOf`,
    GIT_CONFIG_VALUE_0: 'https://github.com/rcbailey12/voidsworn.git'
  });
  assert.equal(refresh.code, 0, refresh.text);
  assert.match(refresh.text, /installed Codex lane tools from tools_live\/[0-9a-f]{12}/, refresh.text);
  const live = path.join(pc, 'tools_live');
  const version = read(path.join(live, 'current.txt')).trim();
  const fixtureHash = crypto.createHash('sha256').update(fs.readFileSync(path.join(refreshed, 'pc', 'fixture_guarded.txt'))).digest('hex');
  assert(read(path.join(live, version, 'hashes.txt')).split(/\r?\n/).includes(`${fixtureHash}  fixture_guarded.txt`));
  const stamp = JSON.parse(read(path.join(refreshed, 'tools_version.json')));
  assert.equal(stamp.version, version);
  assert.equal(stamp.files['pc\\fixture_guarded.txt']?.toLowerCase(), fixtureHash);
  pass('tools_live hashes the staged version\'s own guarded files and the lane stamp names the same version');
  const launch = build => {
    const bat = path.join(pc, build, 'tools', 'pc', 'codex_issue.bat');
    return run(process.env.COMSPEC, ['/d', '/s', '/c', `""${bat}" 687"`], env);
  };
  const lanes = [['A', 'build_b', 'board'], ['B', 'build_c', 'board_b'], ['C', 'build_d', 'board_c'],
    ['D', 'build_e', 'board_d'], ...newLanes, ['', 'build_n', '']];
  for (const [lane, build, board] of lanes) {
    if (build !== 'build_f') fs.cpSync(refreshed, path.join(pc, build, 'tools'), { recursive: true });
    const result = launch(build);
    if (!lane) {
      assert.equal(result.code, 2, result.text);
      assert.match(result.text, /build_n is not a lane tools folder/);
      continue;
    }
    assert.equal(result.code, 0, result.text);
    const route = JSON.parse(result.text);
    const gpuLane = lane >= 'C' ? lane : '';
    const mirrorName = lane >= 'E' ? `repo-mirror-${lane.toLowerCase()}.git` : 'repo-mirror.git';
    assert.deepEqual(route, {
      repo: path.join(pc, board, 'repo'), out: path.join(pc, board, 'issue-687'), lane, gpu: gpuLane,
      mirror: path.join(pc, mirrorName)
    });
    if (!gpuLane) continue;
    fs.mkdirSync(route.repo, { recursive: true });
    for (const [flag, cwd] of [[route.gpu, root], ['', route.repo]]) {
      const gpu = run(process.execPath, [path.join(pc, build, 'tools', 'pc', 'gpu_slots.js'), 'acquire', pc, '687', String(process.pid), 'shared'],
        { PC_GPU_LANE: flag, PC_GPU_WAIT_SECONDS: '1' }, cwd);
      assert.notEqual(gpu.code, 0, gpu.text);
      assert(gpu.text.includes(`Lane ${lane} is code only; GPU work refused`), gpu.text);
    }
  }
  pass('refreshed Windows launcher routes all twelve lanes, refuses code-only GPU claims by flag or folder, and rejects an unknown tools folder');

  const facts = path.join(refreshed, 'pc', 'facts.json');
  const assertFactsRefusal = () => {
    const result = launch('build_f');
    assert.equal(result.code, 14, result.text);
    assert(result.text.includes(`cannot read PC facts at "${facts}"`), result.text);
    assert.doesNotMatch(result.text, /not a lane tools folder/);
  };
  fs.renameSync(facts, facts + '.saved');
  assertFactsRefusal();
  fs.mkdirSync(facts);
  assertFactsRefusal();
  fs.renameSync(facts, facts + '.directory');
  write(facts, '{');
  assertFactsRefusal();
  pass('Windows launcher stops before handoff and names the missing, unreadable or invalid facts file');
}
async function testLaneOwnership() {
  const fixture = fs.mkdtempSync(path.join(root, 'lane-lock-'));
  const profile = path.join(fixture, 'profile');
  const home = path.join(profile, 'Downloads', 'voidsworn_test', 'board_d');
  const out = path.join(home, 'issue-687');
  const agentHold = path.join(fixture, 'agent hold');
  const finishHold = path.join(fixture, 'finish hold');
  const settings = path.join(fixture, 'runner_settings.txt');
  write(settings, 'min_free_gb=60\n');
  const commonEnv = { CODEX_TEST_ROOT: home, USERPROFILE: profile, PC_TEST_SETTINGS: settings, PC_TEST_SPACE_FREE_MB: '131072' };
  const waiting = job('codex', 'lane-lock', { ...commonEnv, STUB_AGENT_HOLD: agentHold, PC_TEST_GH_HOLD_FINISH: finishHold })
    .catch(error => ({ error }));
  async function refuse(issue) {
    const db = path.join(home, 'contender-gh.json');
    const trace = path.join(home, 'contender-gh.jsonl');
    write(db, JSON.stringify(gh.database(issue, base, { running: issue === 687 }))); write(trace, '');
    const r = await runEntryPoint('""' + path.join(tools, 'codex_issue.bat') + '" ' + issue + '"', {
      ...defaults, ...commonEnv, TEMP: home, TMP: home, TMPDIR: home,
      PC_TEST_MIRROR: path.join(home, 'mirror.git'), PC_TEST_GH_DB: db, PC_TEST_GH_TRACE: trace,
      PC_TEST_TRACE: path.join(home, 'contender-probe.txt')
    });
    assert.equal(r.code, 14, r.text);
    assert(r.text.includes('cannot take the Codex checkout lock'), r.text);
    assert.equal(read(trace), '', 'contender cannot contact GitHub or claim an issue');
    assert(!fs.existsSync(path.join(home, 'contender-probe.txt')));
  }
  let winner;
  try {
    await waitForFixtureReady(agentHold, waiting, 'mock agent never reached its checkout');
    assert(read(path.join(out, 'result.txt')).includes('has 128 GB free (min_free_gb floor 60)'), 'lane fixture must use fake space');
    const watched = [path.join(out, 'status.json'), path.join(out, 'result.txt'), path.join(home, 'repo', 'CODEX_TASK.md'),
      path.join(home, 'repo', '.git', 'HEAD'), path.join(home, 'repo', 'agent_started.txt')];
    const before = watched.map(read);
    await refuse(687);
    await refuse(688);
    assert.deepEqual(watched.map(read), before, 'the live checkout, work and run records must be untouched');
    assert(!fs.existsSync(path.join(home, 'issue-688')), 'a different issue cannot create its output folder on this lane');
    write(agentHold + '.release', 'agent may finish');
    await waitForFixtureReady(finishHold, waiting, 'runner never reached final reporting');
    assert.equal(JSON.parse(read(path.join(out, 'status.json'))).status, 'fixture_complete', 'local state was already finalized');
    await refuse(687);
    const refresh = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
      path.join(here, 'lane_tools_refresh.ps1'), '-Build', 'build_e'], { USERPROFILE: profile });
    assert.equal(refresh.code, 1, refresh.text);
    assert(refresh.text.includes('Codex checkout lock is busy'), refresh.text);
  } finally {
    write(agentHold + '.release', 'released');
    write(finishHold + '.release', 'released');
    winner = await waiting;
  }
  if (winner.error) throw winner.error;
  assert.equal(winner.code, 0, winner.text + winner.result);
  const next = await job('codex', 'lane-lock-retry', commonEnv);
  assert.equal(next.code, 0, next.text + next.result);
  assert.notEqual(next.state.run, winner.state.run);
  pass('Codex refuses same-issue and different-issue launches before writes, blocks refresh during final reporting, and releases the lane');
}
async function testDeliveryCleanup(only = '') {
  await parallel([
    ['failed-checks', 'failed', { STUB_CHECKS_EXIT: '1' }],
    ['partial', 'partial', { STUB_AGENT_EXIT: '1' }],
    ['ignored-work', 'checked_push', { STUB_IGNORED_WORK: '1' }],
    ['local-history', 'checked_push', {}],
    ['refused', 'checked_push', { STUB_REFUSED_WORK: '1' }],
    ['clean', 'checked_push', {}]
  ].filter(([scenario]) => !only || scenario === only), async ([scenario, expected, extra]) => {
    const label = 'cleanup-' + scenario;
    const source = fixtureSource(label);
    const home = path.join(root, 'deepseek-' + label);
    // Issue 1490: the receipt shows paths from the voidsworn_test folder down, so keep this fixture's slots below one.
    const workRoot = path.join(home, 'voidsworn_test', 'work217');
    if (scenario === 'local-history') {
      const privateObjects = path.join(home, 'private objects');
      extra.STUB_LOCAL_TIP = fixtureCommit({ 'local.txt': 'private history\n' }, partial, '', privateObjects);
      extra.STUB_LOCAL_OBJECTS = path.join(privateObjects, 'objects');
    }
    write(path.join(workRoot, 'runner_settings.txt'), 'remove_repo_copy_after_push=yes\n');
    const r = await job('deepseek', label, { ...extra, STUB_RUNNER_TOOLS: deliveryTools, WORK_ROOT: workRoot,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', WORK_SKIP_CHECKS: '0', PC_TEST_SOURCE: source });
    assert.equal(r.code, scenario === 'failed-checks' ? 17 : 0, r.text + r.result);
    const branch = 'work/issue-687-deepseek' + (scenario === 'partial' ? '-partial' : '');
    const tip = run('git', ['--git-dir', source, 'rev-parse', branch]);
    assert.equal(tip.code, 0, tip.text + r.result);
    assert.equal(read(path.join(r.out, 'confirmed_commit.txt')).trim(), tip.text.trim());
    assert.equal(r.state.status, expected, r.result);
    const publicStatus = JSON.parse(read(r.env.PC_TEST_GH_DB)).comments[0].body;
    const labelShown = expected === 'checked_push' ? 'finished' : expected;
    assert(publicStatus.includes('Runner status: ' + labelShown), publicStatus);
    if (scenario === 'partial') assert.match(publicStatus, /Failed step: agent \(exit 1\)/);
    if (scenario === 'failed-checks') assert.match(publicStatus, /Failed step: local smoke \(exit 1\)\r?\n- Log: checks\.txt/);
    if (expected === 'checked_push') assert(!publicStatus.includes('Failed step:'));
    assert(fs.existsSync(r.repo), 'the slot stays available after every outcome, even with the old cleanup setting');
    assert(!fs.existsSync(path.join(path.dirname(r.out), 'repo')), 'the run folder holds no clone');
    assert.match(r.result, /disk: run folder \d+ logical bytes \([\d.]+ GiB\) at work217\\dryrun-687-deepseek\\/);
    assert.match(r.result, /disk: shared checkout \d+ logical bytes \([\d.]+ GiB\) at work217\\slot_deepseek\\repo/);
    assert(!/disk: [^\r\n]*\bat (?:[A-Za-z]:[\\/]|[\\/])/i.test(r.result), 'the receipt must not write a full path on its disk lines: ' + r.result);
    if (scenario === 'refused') {
      assert.match(r.result, /REFUSED 1 file\(s\): not committed, copies kept in work217\\dryrun-687-deepseek\\/);
      assert(!/REFUSED[^\r\n]*copies kept in (?:[A-Za-z]:[\\/]|[\\/])/i.test(r.result), 'the receipt must not write a full path on its refused line: ' + r.result);
    }
    if (scenario === 'ignored-work') {
      assert.equal(read(path.join(r.repo, 'ignored-work.txt')), 'only in the checkout');
    }
    if (scenario === 'local-history') {
      assert.equal(read(path.join(r.repo, '.git/refs/remotes/origin/stale-local')).trim(), extra.STUB_LOCAL_TIP);
    }
    assert(fs.existsSync(path.join(r.out, 'result.txt')), 'run evidence stays after cleanup');
    pass('workhorse delivers and keeps the shared slot: ' + scenario);
  });
}
async function testPublishedLaneReuse() {
  const remote = fixtureSource('push-reuse');
  const branches = ['fixture/first-issue-687', 'fixture/second-issue-687'];
  write(path.join(remote, 'refs/heads', branches[0] + '-partial'), partial + '\n');
  const opts = { CODEX_TEST_ROOT: path.join(root, 'push-reuse'), PC_TEST_SOURCE: remote,
    PC_TEST_STOP_BEFORE_PUBLISH: '0', STUB_RUNNER_TOOLS: deliveryTools, WORK_SKIP_CHECKS: '0' };
  const readTip = (repo, ref) => {
    const r = run('git', ['--git-dir', repo, 'rev-parse', '--verify', ref]);
    assert.equal(r.code, 0, r.text);
    return r.text.trim();
  };
  const first = await job('codex', 'push-first', { ...opts, CODEX_TEST_BRANCH: branches[0] });
  assert.equal(first.code, 0, first.text + first.result);
  const firstTip = readTip(remote, 'refs/heads/' + branches[0]);
  assert.equal(read(path.join(first.out, 'confirmed_commit.txt')).trim(), firstTip);
  const gitDirectory = fs.statSync(path.join(first.repo, '.git')).ino;
  // A squash keeps the published tree, but main no longer proves the original commit is backed up.
  const squash = run('git', ['--git-dir', remote, 'commit-tree', firstTip + '^{tree}', '-p', base, '-m', 'squash first job'], defaults);
  assert.equal(squash.code, 0, squash.text);
  assert.equal(run('git', ['--git-dir', remote, 'update-ref', 'refs/heads/main', squash.text.trim()]).code, 0);
  assert.equal(run('git', ['--git-dir', remote, 'update-ref', '-d', 'refs/heads/' + branches[0]]).code, 0);
  // Start the next job from the squash so it can deliver a new change without a partial merge.
  const second = await job('codex', 'push-second', { ...opts, CODEX_TEST_BRANCH: branches[1], STUB_EXPECT_FRESH: '1' });
  assert.equal(second.code, 0, second.text + second.result);
  assert.match(second.result, /earlier checkout reused in place/);
  assert.doesNotMatch(second.result, /checkout needs keeping|local clone attempt/);
  assert.equal(fs.statSync(path.join(second.repo, '.git')).ino, gitDirectory);
  assert.equal(readTip(first.env.PC_TEST_MIRROR, 'refs/voidsworn/published/' + firstTip), firstTip);
  assert.equal(read(path.join(second.out, 'confirmed_commit.txt')).trim(), readTip(remote, 'refs/heads/' + branches[1]));
  pass(`two fixture pushes reuse one lane after squash and branch deletion (${first.state.started}, ${second.state.started})`);
}
async function testSparseDelivery() {
  const remote = fixtureSource('sparse-delivery');
  const branch = 'codex/issue-687';
  const dir = 'docs/ship_pipeline/build_sheets/neutral_shipyard';
  const file = dir + '/README.md';
  const old = dir + '/old.md';
  const tip = fixtureCommit({ 'progress.txt': 'from partial\n', [old]: 'existing build sheet\n' }, base, '', remote);
  write(path.join(remote, 'refs/heads/main'), tip + '\n');
  const removePartial = run('git', ['--git-dir', remote, 'update-ref', '-d', 'refs/heads/' + branch + '-partial']);
  assert.equal(removePartial.code, 0, removePartial.text);
  const r = await job('codex', 'sparse-delivery', {
    CODEX_TEST_ROOT: path.join(root, 'sparse-delivery', 'board_e'), PC_TEST_SOURCE: remote,
    PC_TEST_STOP_BEFORE_PUBLISH: '0', STUB_RUNNER_TOOLS: deliveryTools, WORK_SKIP_CHECKS: '0',
    STUB_EXPECT_FRESH: '1', STUB_SPARSE_DELIVERY: '1'
  });
  assert.equal(r.code, 0, r.text + r.result);
  assert.equal(r.state.status, 'checked_push', r.result);
  assert.match(r.result, /code checkout excludes: .*docs\/ship_pipeline\/build_sheets/);
  assert(r.result.includes('widened checkout for ' + file), r.result);
  assert.match(r.result, /restored normal sparse checkout profile/);
  const git = (...args) => {
    const result = run('git', args);
    assert.equal(result.code, 0, result.text);
    return result.text.trim();
  };
  assert.equal(git('--git-dir', remote, 'show', branch + ':' + file), 'new build sheet');
  assert.equal(git('--git-dir', remote, 'show', branch + ':agent_started.txt'), 'fresh start verified');
  assert.equal(git('--git-dir', remote, 'show', branch + ':' + old), 'existing build sheet');
  assert.equal(git('-C', r.repo, 'status', '--porcelain', '--untracked-files=all'), '');
  assert.deepEqual(git('-C', r.repo, 'ls-files', '-t', '--', dir).split(/\r?\n/), ['S ' + file, 'S ' + old]);
  assert(!fs.existsSync(path.join(r.repo, file)) && !fs.existsSync(path.join(r.repo, old)));
  assert.deepEqual(read(path.join(r.repo, '.git/info/sparse-checkout')).trim().split(/\r?\n/),
    ['/*', '!/docs/shots/', '!/docs/ship_pipeline/build_sheets/', '!/contrib/muse/design/', '!/hulls_hi/', '!/rocks_hi/']);
  pass('code lane delivers an excluded README with ordinary work to a local remote, then restores its sparse profile and stays clean');
}
async function testNoEditRerun() {
  await parallel(['codex', 'deepseek'], async arm => {
    const branch = arm === 'codex' ? 'codex/issue-687' : 'work/issue-687-deepseek';
    const remote = fixtureSource('rerun-' + arm);
    const earlier = fixtureCommit({ 'progress.txt': 'from partial\n', 'earlier.txt': 'delivered\n' }, base, '', remote);
    write(path.join(remote, 'refs/heads', branch), earlier + '\n');
    fs.unlinkSync(path.join(remote, 'refs/heads', branch + '-partial'));
    const main = fixtureCommit({ 'progress.txt': 'base\n', 'main.txt': 'new on main\n' }, base, 'main advanced\n', remote);
    write(path.join(remote, 'refs/heads/main'), main + '\n');
    const options = { CODEX_TEST_ROOT: path.join(root, 'no-edit-' + arm), STUB_RUNNER_TOOLS: deliveryTools,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', WORK_SKIP_CHECKS: '0', STUB_AGENT_NO_CHANGE: '1',
      STUB_EXPECT_FRESH: '1', PC_TEST_SOURCE: remote };
    const unchanged = await job(arm, 'same-seat-main', options);
    assert.equal(unchanged.code, 7, unchanged.text + unchanged.result);
    assert.match(read(path.join(unchanged.out, 'resume.txt')), /Continued from the earlier tip.*skipped the merge because there is no conflict/s);
    assert.equal(read(path.join(unchanged.out, 'pre_agent_head.txt')).trim(), earlier);
    assert.equal(run('git', ['--git-dir', remote, 'rev-parse', branch]).text.trim(), earlier);
    assert.equal(unchanged.state.status, 'no_changes', unchanged.result);
    assert(!fs.existsSync(path.join(unchanged.out, 'push.txt')), unchanged.result);
    const delivered = await job(arm, 'same-seat-main', { ...options, STUB_AGENT_NO_CHANGE: '0', STUB_PARK_SCRATCH: '1' });
    assert.equal(delivered.code, 0, delivered.text + delivered.result);
    assert.equal(delivered.state.status, 'checked_push', delivered.result);
    assert.match(delivered.result, /local smoke PASS; full suite runs on GitHub/);
    assert.match(delivered.result, /run scratch restored before checks/);
    assert.equal(read(path.join(delivered.state.scratch.path + '.parked', 'agent-scratch.txt')), 'owned by the fixture');
    const pushed = run('git', ['--git-dir', remote, 'rev-parse', branch]).text.trim();
    assert.equal(read(path.join(delivered.out, 'confirmed_commit.txt')).trim(), pushed);
    assert.equal(run('git', ['--git-dir', remote, 'rev-list', '--parents', '-n', '1', pushed]).text.trim(), `${pushed} ${earlier}`);
    pass(arm + ': conflict-free Base: main rerun starts at the old tip, exits 7 without edits, and pushes edits without merging main');
  });
  // Brief-unreadable / zero-command Codex abort must never publish an empty checkpoint or overwrite the PR body.
  for (const mode of ['codex-1223', 'zero-exec']) {
    const branch = 'codex/issue-687';
    const remote = fixtureSource('brief-refuse-' + mode);
    const earlier = fixtureCommit({ 'progress.txt': 'from partial\n', 'earlier.txt': 'delivered\n' }, base, '', remote);
    write(path.join(remote, 'refs/heads', branch), earlier + '\n');
    fs.unlinkSync(path.join(remote, 'refs/heads', branch + '-partial'));
    const main = fixtureCommit({ 'progress.txt': 'base\n', 'main.txt': 'new on main\n' }, base, 'main advanced\n', remote);
    write(path.join(remote, 'refs/heads/main'), main + '\n');
    const refused = await job('codex', 'same-seat', {
      CODEX_TEST_ROOT: path.join(root, 'brief-refuse-' + mode), STUB_RUNNER_TOOLS: deliveryTools,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', WORK_SKIP_CHECKS: '0', STUB_AGENT_NO_CHANGE: '1',
      STUB_EXPECT_FRESH: '1', STUB_BRIEF_UNREADABLE: mode, PC_TEST_SOURCE: remote
    });
    assert.equal(refused.code, 15, refused.text + refused.result);
    assert.equal(refused.state.status, 'failed', refused.result);
    assert(refused.result.includes('delivery refused:'), refused.result);
    assert.equal(run('git', ['--git-dir', remote, 'rev-parse', branch]).text.trim(), earlier, 'remote branch must stay on earlier tip');
    assert.equal(fs.existsSync(path.join(refused.out, 'commit.txt')) ? read(path.join(refused.out, 'commit.txt')).trim() : '', '', 'PR description / commit message must not be generated');
    pass('codex brief-unreadable guard (' + mode + '): blocks empty delivery even on exit 0');
  }
}
async function testPRCommentDelivery() {
  await parallel(['codex', 'deepseek'], async arm => {
    // These fake lanes claim the same issue independently, so give their scratch cleanup separate roots.
    const temp = path.join(root, 'rv-' + arm);
    fs.mkdirSync(temp);
    for (const scenario of ['confirmed', 'stale', 'wrong-pr', 'missing', 'read-failed', 'edited', 'edited-partial']) {
      const edited = scenario.startsWith('edited');
      const hasReceipt = ['confirmed', 'edited-partial'].includes(scenario);
      const delivered = hasReceipt && !edited;
      const label = `pr-comment-${arm}-${scenario}`;
      const remote = fixtureSource(label);
      const refs = () => {
        const result = spawnSync('git', ['--git-dir', remote, 'show-ref'], { encoding: 'utf8', windowsHide: true });
        assert.equal(result.status, 0, result.error || result.stderr);
        return result.stdout;
      };
      const before = refs();
      const run = await job(arm, label, { TEMP: temp, TMP: temp, TMPDIR: temp,
        STUB_RUNNER_TOOLS: deliveryTools, PC_TEST_STOP_BEFORE_PUBLISH: '0',
        WORK_SKIP_CHECKS: '0', PC_TEST_SOURCE: remote, STUB_AGENT_NO_CHANGE: edited ? '0' : '1',
        STUB_AGENT_EXIT: scenario === 'edited-partial' ? '37' : '',
        STUB_REVIEW: ['edited', 'missing'].includes(scenario) ? '' : scenario,
        PC_TEST_GH_FAIL: scenario === 'read-failed' ? 'GET repos/rcbailey12/voidsworn/issues/2502/comments?per_page=100' : '' });
      assert.equal(run.code, edited ? 16 : delivered ? 0 : 14, run.text + run.result);
      assert.match(read(path.join(run.out, arm === 'codex' ? 'CODEX_TASK.md' : 'WORK_TASK.md')), /Base already merged by the runner: origin\/opus\/issue-687/);
      assert(fs.existsSync(path.join(run.repo, 'other-seat.txt')), 'the runner really merged a Base before the agent');
      const exists = file => fs.existsSync(path.join(run.out, file));
      assert.equal(run.state.status, delivered ? 'review_delivered' : 'failed', run.result);
      const db = JSON.parse(read(run.env.PC_TEST_GH_DB));
      const status = db.comments.find(c => c.issue === '687');
      assert(!db.running, 'review verification must release the job claim');
      assert(status.body.includes('Runner status: ' + (delivered ? 'finished' : 'failed')));
      if (hasReceipt) {
        const comment = db.comments.find(c => c.issue === '2502');
        assert(comment?.body.includes('voidsworn-review-run: ' + run.state.run));
        assert.equal(run.state.review_comment, 'https://github.com/rcbailey12/voidsworn/pull/2502#issuecomment-' + comment.id);
        assert(status.body.includes(run.state.review_comment));
      } else {
        assert(!run.state.review_comment);
        assert.match(run.result, /PR comment delivery not verified/);
      }
      const evidence = path.join(run.out, 'review-evidence-' + run.state.run);
      assert.equal(run.state.review_evidence, evidence, 'local status identifies this run evidence');
      if (delivered || scenario === 'edited-partial') {
        assert.equal(read(path.join(evidence, 'review.png')), 'fixture screenshot');
        assert.equal(read(path.join(evidence, 'review.log')), 'fixture evidence');
      }
      if (delivered) {
        assert(!fs.existsSync(run.state.scratch.path), 'confirmed reviews still clean up transient scratch');
      }
      const checkoutStatus = spawnSync('git', ['-C', run.repo, 'status', '--porcelain'], { encoding: 'utf8' }).stdout.trim();
      if (edited) {
        assert.match(run.state.reason, /review changed the checkout; edits kept locally/);
        if (arm === 'codex') {
          assert.equal(checkoutStatus, '');
          assert.match(read(path.join(run.out, 'failed-run-' + run.state.run, 'failed_run.patch')), /\+resumed work verified/);
        } else {
          assert.equal(checkoutStatus, '?? agent_started.txt');
          assert.equal(read(path.join(run.repo, 'agent_started.txt')), 'resumed work verified');
        }
        assert.equal(read(path.join(run.out, 'partial.txt')).trim(), '');
      } else {
        if (!delivered) assert.equal(run.state.reason, 'PR comment delivery not verified');
        assert.equal(checkoutStatus, '');
      }
      // An interrupted Workhorse run may not have a final report.
      if (!['edited-partial', 'missing', 'edited'].includes(scenario)) {
        assert.match(read(path.join(run.out, 'last.md')), /Local evidence: review\.png/);
      }
      assert.match(run.result, /no runner checks, commit, or push/i);
      for (const file of ['checks_node.txt', 'checks_parity.txt', 'run_commit.txt']) assert(!exists(file) || !read(path.join(run.out, file)).trim(), file);
      assert(!exists('push.txt'));
      assert.equal(refs(), before, 'never publish a delivery branch or change a checkpoint ref for a review');
    }
    pass(arm + ': confirmed PR review keeps captures and logs after TEMP cleanup, without checks, commits, or pushes');
  });
}
async function testCodexPushExits() {
  const branch = 'refs/heads/codex/issue-687';
  await parallel([false, true], async reject => {
    const scenario = reject ? 'codex-push-rejected' : 'codex-push-accepted';
    const remote = fixtureSource(scenario);
    if (reject) {
      const hooks = path.join(remote, 'hooks');
      write(path.join(hooks, 'pre-receive'), '#!/bin/sh\necho fixture-rejected-push >&2\nexit 1\n');
      assert.equal(run('git', ['--git-dir', remote, 'config', 'core.hooksPath', hooks]).code, 0);
    }
    const r = await job('codex', scenario, { STUB_RUNNER_TOOLS: deliveryTools,
      PC_TEST_STOP_BEFORE_PUBLISH: '0', PC_TEST_SOURCE: remote });
    const patch = path.join(r.out, 'push_failed.patch');
    const tip = run('git', ['--git-dir', remote, 'rev-parse', '--verify', branch]);
    const confirmed = read(path.join(r.out, 'confirmed_commit.txt')).trim();
    assert.equal(r.code, reject ? 8 : 0, r.text + r.result);
    if (reject) {
      assert.notEqual(tip.code, 0);
      assert.equal(confirmed, '');
      assert.equal(r.state.status, 'failed', r.result);
      assert.match(read(path.join(r.out, 'push.txt')), /fixture-rejected-push/);
      assert.match(r.state.failure_detail, /Failed step: push \(exit 1\)[\s\S]*fixture-rejected-push/);
      const body = JSON.parse(read(r.env.PC_TEST_GH_DB)).comments[0].body;
      assert.match(body, /Failed step: push \(exit 1\)\r?\n- Log: push\.txt/);
      assert.doesNotMatch(body, /fixture-rejected-push/);
      assert.match(read(patch), /\+resumed work verified/);
      assert(fs.existsSync(path.join(r.repo, 'agent_started.txt')), 'failed push keeps the checkout');
    } else {
      assert.equal(tip.code, 0, tip.text);
      assert.equal(confirmed, tip.text.trim());
      assert.equal(r.state.status, 'checked_push', r.result);
      assert.equal(r.state.failure_detail, undefined);
      assert(!fs.existsSync(patch));
    }
  });
  pass('both Codex push exits use the merged runner tail: success confirms HEAD, failure saves the patch by the job');
}
async function testR466UsageLimit(scenarios = ['first','existing','unchanged','merge','draft-api-failed','unsafe-pr','gpu-marker']) {
  const branch='codex/issue-687', ref='refs/heads/'+branch, checkpoint=ref+'-partial';
  await parallel(scenarios, async scenario => {
    const existing=['existing','unchanged','unsafe-pr'].includes(scenario);
    const remote=fixtureSource('codex-usage-limit-'+scenario);
    const home=path.join(root,'codex-usage-limit-'+scenario);
    const dbFile=path.join(home,'gh-db.json'), trace=path.join(home,'gh.jsonl');
    const db=gh.database(687,base);
    if (existing) {
      write(path.join(remote,ref),partial+'\n');
      db.pulls=[{number:701,state:'open',draft:false,title:'Existing delivery',body:'Board evidence',head:{ref:branch,sha:partial}}];
    }
    if (scenario==='unchanged') {
      // Main moved before the retry. Its runner-created merge is not agent WIP.
      const later=fixtureCommit({'progress.txt':'base\n','new-main.txt':'runner-only merge\n'},base,'',remote);
      write(path.join(remote,'refs/heads/main'),later+'\n');
    }
    if (scenario==='unsafe-pr') db.pulls.push({number:702,state:'open',draft:false,title:'Do not overwrite',head:{ref:branch+'-partial',sha:partial}});
    write(dbFile,JSON.stringify(db)); write(trace,'');
    const r=await job('codex','usage-limit-'+scenario,{STUB_RUNNER_TOOLS:deliveryTools,PC_TEST_STOP_BEFORE_PUBLISH:'0',
      PC_TEST_SOURCE:remote,PC_TEST_DRAFT_REMOTE:remote,STUB_AGENT_USAGE_LIMIT:'1',STUB_AGENT_EXIT:scenario==='existing'?'0':'1',
      STUB_GPU_STOP:scenario==='gpu-marker'?'with-quota':'',
      STUB_EXPECT_FRESH:existing?'1':'',STUB_AGENT_NO_CHANGE:scenario==='unchanged'?'1':'',
      STUB_AGENT_MERGE_HEAD:scenario==='merge'?base:'',PC_TEST_GH_FAIL:scenario==='draft-api-failed'?'POST repos/rcbailey12/voidsworn/pulls':''});
    assert.equal(r.code,scenario==='merge'?13:9,r.text+r.result);
    const rev=target=>run('git',['--git-dir',remote,'rev-parse','--verify',target]);
    assert.equal(existing?rev(ref).text.trim():rev(ref).code,existing?partial:128,'delivery branch must not move');
    const tip=rev(checkpoint).text.trim();
    const after=JSON.parse(read(dbFile));
    assert(!after.running);
    if (existing) assert.deepEqual(after.pulls[0],db.pulls[0],'delivery PR must not change');
    assert(!read(path.join(r.out,'checks_node.txt')).trim());
    const requests=read(trace).trim().split(/\r?\n/).map(JSON.parse);
    const creates=requests.filter(c=>c.method==='POST' && c.endpoint.endsWith('/pulls'));
    const comment=after.comments[0].body;
    if (scenario==='merge') {
      assert.equal(r.state.status,'failed');
      assert.equal(r.state.reason,'merge unresolved or conflict markers remain; nothing pushed');
      assert.equal(tip,partial); assert.equal(creates.length,0);
      return;
    }
    assert.equal(r.state.status,'partial');
    assert.equal(r.state.reason,'usage limit');
    assert.equal(r.state.failure_kind,'usage_limit');
    assert.equal(r.state.attempt,1);
    assert.doesNotMatch(r.text,/requeued Codex issue/);
    assert.match(comment,/Runner status: partial: usage limit\r?\n/);
    if (['unchanged','unsafe-pr'].includes(scenario)) {
      assert.equal(tip,partial); assert.equal(creates.length,0);
      assert.match(comment,/no new push confirmed/);
      if (scenario==='unchanged') assert.match(r.result,/usage limit hit before any changes/);
      else assert.match(r.result,/not the runner unfinished draft/);
      return;
    }
    assert.equal(run('git',['--git-dir',remote,'show',checkpoint+':agent_started.txt']).text.trim(),existing?'fresh start verified':'resumed work verified');
    const message=run('git',['--git-dir',remote,'log','-1','--format=%B',checkpoint]).text;
    assert.match(message,/partial: usage limit[\s\S]+Refs #687/);
    assert(!message.includes('opens no pull request'));
    assert.deepEqual([r.state.confirmed_commit,r.state.checkpoint_branch],[tip,branch+'-partial']);
    assert.equal(creates.length,1);
    assert.equal(creates[0].payload.draft,true);
    assert.match(creates[0].payload.title,/^\[UNFINISHED\]/);
    assert.equal(creates[0].payload.head,branch+'-partial');
    if (scenario==='draft-api-failed') { assert.equal(r.state.draft_pr,null); assert.match(comment,/branch saved, draft PR not verified; not a delivery/); }
    else { assert.equal(after.pulls.at(-1).head.sha,tip); assert.match(comment,/unfinished draft PR #\d+; not a delivery/); }
  });
  if (scenarios.length > 1) pass('usage limits save an unfinished draft without touching delivery, even on exit 0, and keep merge and zero-edit cases out');
  if (scenarios.includes('gpu-marker')) pass('usage limit beats a GPU wait receipt, pushes the pending edits to a local -partial branch, and does not retry');
}
async function testGpuWaitRetry() {
  const ref = 'refs/heads/codex/issue-687', checkpoint = ref + '-partial';
  await parallel(['no-edits', 'with-edits'], async scenario => {
    const label = 'gpu-wait-' + scenario;
    const remote = fixtureSource(label);
    const r = await job('codex', label, { STUB_RUNNER_TOOLS: deliveryTools, PC_TEST_STOP_BEFORE_PUBLISH: '0',
      PC_TEST_SOURCE: remote, STUB_GPU_STOP: scenario });
    assert.equal(r.code, 0, r.text + r.result);
    assert.equal(r.state.status, 'checked_push', r.result);
    assert.equal(r.state.attempt, 2);
    assert.match(r.text, /requeued Codex issue #687 after gpu_wait_timeout \(retry 1 of 2\)/);
    const previous = fs.readdirSync(path.join(r.out, 'runs')).filter(name => name.startsWith('previous-'));
    assert.equal(previous.length, 1);
    const record = JSON.parse(read(path.join(r.out, 'runs', previous[0], 'status.json')));
    assert.deepEqual([record.status, record.failure_kind, record.github.claimed], ['failed', 'gpu_wait_timeout', false]);
    const tip = run('git', ['--git-dir', remote, 'rev-parse', checkpoint]).text.trim();
    if (scenario === 'no-edits') assert.equal(tip, partial, 'do not push an empty checkpoint');
    else {
      assert.equal(tip, record.commit);
      for (const target of [checkpoint, ref]) {
        const edit = run('git', ['--git-dir', remote, 'show', target + ':before-gpu-wait.txt']);
        assert.equal(edit.code, 0, edit.text);
        assert.equal(edit.text, 'work before waiting');
      }
    }
  });
  pass('Codex: forced GPU wait retries and finishes, preserving pending edits without pushing an empty checkpoint');
}
async function testR466StatusAuthor() {
  const r=await job('codex','spoofed-status');
  assert.equal(r.code,0,r.text+r.result);
  const calls=read(r.env.PC_TEST_GH_TRACE).trim().split(/\r?\n/).map(JSON.parse);
  assert(calls.some(c=>c.method==='POST' && c.endpoint.endsWith('/comments')));
  assert(!calls.some(c=>c.method==='PATCH' && /\/comments\/4[12]$/.test(c.endpoint)));
  const db=JSON.parse(read(r.env.PC_TEST_GH_DB));
  assert.deepEqual(db.comments.map(c=>c.id).slice(0,2),[41,42]);
  assert.equal(db.comments.at(-1).user.login,db.login);
  pass('status comment requires both the hidden marker and authenticated runner author');
}
function testR466KeyScope() {
  const providers=require('./work/opencode_mock.json').provider;
  for (const [provider,config] of Object.entries(providers)) {
    assert.equal(config.options.apiKey,'dry',provider+' mock key');
    assert.match(config.options.baseURL,/^http:\/\/127\.0\.0\.1:/);
  }
  const managed=['DEEPSEEK_API_KEY','MOONSHOT_API_KEY','KIMI_CODE_API_KEY','VOIDSWORN_CLAUDE_API_KEY','VOIDSWORN_OPENAI_API_KEY'];
  const scrub=workBat.split(/\r?\n/).find(l=>l.startsWith('for %%K in (DEEPSEEK_API_KEY'));
  const source=workBat.replace(/\r\n/g,'\n');
  const setup=source.slice(source.indexOf('if /i "%MODE%"=="dryrun" goto :drysetup'),source.indexOf('\n:drysetup\n'));
  assert(scrub && setup.includes('call :getkey %KEY_NAME%'));
  const fixture=path.join(root,'key-scope.bat');
  const arms=[['deepseek',managed[0]],['deepseekpro',managed[0]],['kimi',managed[1]],['kimicode',''],
    ['sonnet',managed[3]],['opus',managed[3]],['openai',managed[4]]];
  write(fixture,('@echo off\nfor %%A in ('+arms.map(([arm])=>arm).join(' ')+') do for %%M in (real dryrun) do (\n'+
    '  call :arm %%A %%M\n  if errorlevel 1 exit /b 1\n)\nexit /b 0\n'+
    ':arm\nsetlocal\necho case:%~1:%~2\nset "ARM=%~1"\nset "MODE=%~2"\n'+scrub+'\nset "PS=call :validate"\n'+setup+
    '\n:drysetup\n:clone\nfor %%K in ('+managed.join(' ')+') do if defined %%K echo defined:%%K\nexit /b 0\n'+
    ':getkey\necho read:%1\nset "%1=fixture"\nexit /b 0\n:validate\nexit /b 0\n:setupfail\nexit /b 1\n').replace(/\r?\n/g,'\r\n'));
  const env={...process.env,...Object.fromEntries(managed.map(key=>[key,'inherited-fixture']))};
  const r=spawnSync(process.env.ComSpec,['/d','/c','call',fixture],{encoding:'utf8',env,windowsHide:true,timeout:180000});
  const expected=arms.flatMap(([arm,key])=>['case:'+arm+':real',...(key?['read:'+key,'defined:'+key]:[]),'case:'+arm+':dryrun']);
  assert.equal(r.status,0,String(r.error || '')+r.stdout+r.stderr);
  assert.deepEqual(r.stdout.trim().split(/\r?\n/),expected);
  const missing=read(fixture).replace('set "%1=fixture"','rem fixture key absent');
  write(fixture,missing);
  const rejected=spawnSync(process.env.ComSpec,['/d','/c','call',fixture],{encoding:'utf8',env:{...env,O:root},windowsHide:true,timeout:180000});
  assert.equal(rejected.status,1,String(rejected.error || '')+rejected.stdout+rejected.stderr);
  assert.match(read(path.join(root,'result.txt')), /no DEEPSEEK_API_KEY saved/);
  pass('every Workhorse arm drops inherited managed keys and reads only its own, or none for Kimi Code and dry runs');
}
async function testWorkhorseSlots() {
  const workRoot = path.join(root, 'workhorse slots');
  const hold = path.join(root, 'workhorse-agent-hold');
  const options = { WORK_ROOT: workRoot, STUB_AGENT_NO_CHANGE: '1' };
  const first = await job('deepseek', 'slot-first', options);
  assert.equal(first.code, 0, first.text + first.result);
  assert.match(first.result, /code checkout excludes: docs\/shots, .*rocks_hi/);
  const gitDirectory = fs.statSync(path.join(first.repo, '.git')).ino;
  const second = await job('deepseek', 'slot-second', options);
  assert.equal(second.code, 0, second.text + second.result);
  assert.equal(second.repo, first.repo);
  assert.equal(fs.statSync(path.join(second.repo, '.git')).ino, gitDirectory);
  assert.match(second.result, /earlier checkout reused in place/);
  assert.notEqual(second.out, first.out);
  const firstResult = read(path.join(first.out, 'result.txt'));
  assert.equal(firstResult, first.result);

  write(path.join(first.repo, 'local-work.txt'), 'unpublished work');
  const running = job('deepseek', 'slot-held', { ...options, STUB_AGENT_HOLD: hold }).catch(error => ({ error }));
  let other;
  try {
    await waitForFixtureReady(hold, running, 'mock DeepSeek did not reach the slot');
    const repoHead = read(path.join(first.repo, '.git', 'HEAD'));
    const refused = await runEntryPoint('""' + path.join(tools, 'work_issue.bat') + '" 688 deepseek dryrun"', {
      ...defaults, TEMP: workRoot, TMP: workRoot, TMPDIR: workRoot, WORK_ROOT: workRoot,
      PC_TEST_GH_DB: path.join(workRoot, 'contender-688-gh.json')
    });
    assert.equal(refused.code, 14, refused.text);
    assert.match(refused.text, /workhorse slot busy/);
    assert(!fs.existsSync(path.join(workRoot, 'dryrun-688-deepseek')));
    assert.equal(read(path.join(first.repo, '.git', 'HEAD')), repoHead);
    other = await job('openai', 'slot-other-arm', options);
    assert.equal(other.code, 0, other.text + other.result);
    assert.notEqual(other.repo, first.repo);
  } finally {
    write(hold + '.release', 'released');
  }
  const held = await running;
  if (held.error) throw held.error;
  assert.equal(held.code, 0, held.text + held.result);
  assert.match(held.result, /working tree needs keeping: \?\? local-work\.txt/);
  const slot = path.dirname(first.repo);
  const kept = fs.readdirSync(slot).find(name => name.startsWith('repo-kept-'));
  assert.equal(read(path.join(slot, kept, 'local-work.txt')), 'unpublished work');
  const nextOpenai = await job('openai', 'slot-other-arm-again', options);
  assert.equal(nextOpenai.code, 0, nextOpenai.text + nextOpenai.result);
  assert.match(nextOpenai.result, /earlier checkout reused in place/);
  assert.notEqual(nextOpenai.out, other.out);
  pass('DeepSeek and OpenAI use separate reusable slots with per-run logs, a slot lock and preserved local work');

  // Artoo on PR 1250: stop only the PowerShell that took the slot lock. The batch it started keeps working, so the slot
  // must stay locked until that whole process tree has exited.
  const orphanHold = path.join(root, 'workhorse-orphan-hold');
  const slotLock = first.repo + '.checkout.lock';
  const lockFree = () => { try { fs.closeSync(fs.openSync(slotLock, 'r+')); return true; } catch { return false; } };
  const orphan = job('deepseek', 'slot-orphan', { ...options, STUB_AGENT_HOLD: orphanHold }).catch(error => ({ error }));
  try {
    await waitForFixtureReady(orphanHold, orphan, 'mock DeepSeek did not reach the slot');
    const holders = run('powershell.exe', ['-NoProfile', '-Command',
      "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -and " +
      "$_.CommandLine.Contains('work_issue.ps1\" run \"687\" \"deepseek\"') -and $_.CommandLine.Contains($env:ORPHAN_SLOT) } | " +
      'ForEach-Object { $_.ProcessId }'], { ORPHAN_SLOT: first.repo });
    const pids = holders.text.trim().split(/\s+/).filter(Boolean);
    assert.equal(pids.length, 1, 'exactly one slot lock holder: ' + holders.text);
    const killed = run('taskkill.exe', ['/PID', pids[0], '/F']);
    assert.equal(killed.code, 0, killed.text);
    const gone = () => { try { process.kill(Number(pids[0]), 0); return false; } catch (e) { return e.code === 'ESRCH'; } };
    assert(await waitFor(gone, 10000), 'the slot lock holder did not stop');
    // The batch is still parked in the mock agent, so its tree is alive. Its inherited output pipes keep the launcher's
    // promise open, so it is awaited only after the release below.
    assert(!fs.existsSync(orphanHold + '.release'));
    assert(!lockFree(), 'slot lock released while the batch still runs');
    const contender = await runEntryPoint('""' + path.join(tools, 'work_issue.bat') + '" 689 deepseek dryrun"', {
      ...defaults, TEMP: workRoot, TMP: workRoot, TMPDIR: workRoot, WORK_ROOT: workRoot,
      PC_TEST_GH_DB: path.join(workRoot, 'contender-689-gh.json')
    });
    assert.equal(contender.code, 14, contender.text);
    assert.match(contender.text, /workhorse slot busy/);
    assert(!fs.existsSync(path.join(workRoot, 'dryrun-689-deepseek')), 'the contender made no run folder');
  } finally {
    write(orphanHold + '.release', 'released');
  }
  await orphan;
  assert(await waitFor(lockFree, 90000), 'slot lock still held after the orphaned batch finished');
  const afterOrphan = await job('deepseek', 'slot-after-orphan', options);
  assert.equal(afterOrphan.code, 0, afterOrphan.text + afterOrphan.result);
  assert.equal(afterOrphan.repo, first.repo);
  pass('the slot lock outlives its PowerShell while the batch lives, refuses another issue, and frees when the batch ends');
}
async function testResumeAndFailures() {
  await parallel(arms, async arm => {
    const effort = { sonnet: 'XHigh', opus: 'bogus', deepseek: 'medium' }[arm];
    const r = await job(arm, 'resume', effort ? { WORK_EFFORT: effort } : {});
    assert.equal(r.code, 0, r.text + '\n' + r.result);
    assert(fs.existsSync(path.join(r.repo, 'agent_started.txt')), r.result);
    assert(read(path.join(r.out, arm === 'codex' ? 'CODEX_TASK.md' : 'WORK_TASK.md')).includes('Resumed by merging'));
    assert.equal(run('git', ['-C', r.repo, 'remote', 'get-url', 'origin']).text.trim(), source);
    assert(!fs.existsSync(path.join(r.repo, '.git/objects/info/alternates')));
    const probe = JSON.parse(read(r.env.PC_TEST_TRACE).trim());
    assert.equal(probe[0], arm === 'codex' ? 'exec' : arm === 'kimicode' ? '-m' : 'run');
    assert.equal(r.state.status, 'fixture_complete');
    assert.equal(path.dirname(r.state.scratch.path), r.env.TEMP);
    assert.equal(read(path.join(r.state.scratch.path, 'agent-scratch.txt')), 'owned by the fixture');
    const expectModel = {
      codex: 'gpt-6.3-astra', kimicode: 'kimi-code/kimi-for-coding', kimi: 'moonshotai/kimi-k3.1-pro',
      opus: 'anthropic/claude-opus-5-6', sonnet: 'anthropic/claude-sonnet-5-6',
      openai: openaiDefault, deepseek: 'deepseek/deepseek-flash'
    }[arm];
    assert(r.result.includes('model: ' + expectModel), r.result);
    assert.equal(r.state.model, expectModel);
    if (arm === 'codex') { assert(r.result.includes('effort: high'), r.result); assert.equal(r.state.effort, 'high'); }
    assert(!r.result.includes('differs from the arm default'), r.result);
    assert(!JSON.parse(read(r.env.PC_TEST_GH_DB)).running, 'finished run releases its claim');
    if (arm === 'openai') {
      assertEffort(r, openaiDefault, 'high');
      assert(r.result.includes('dry run, no spend recorded'), r.result);
      assert(read(path.join(r.out, 'stats.txt')).includes('OpenAI estimate USD:'));
      assert(!fs.existsSync(path.join(r.env.WORK_ROOT, 'openai_spend.txt')));
      pass('OpenAI default model and high effort reach probe and agent and are stamped');
    }
    if (arm === 'sonnet') {
      assertEffort(r, expectModel, 'xhigh');
      assert(!r.text.includes('WORK_EFFORT ignored'), r.text);
      pass('Sonnet WORK_EFFORT reaches the probe and is stamped');
    }
    if (arm === 'opus') {
      assertEffort(r, expectModel, 'high');
      assert(r.text.includes('WORK_EFFORT ignored: use one of low medium high xhigh max'), r.text);
      pass('Opus falls back to high when WORK_EFFORT names no level');
    }
    if (arm === 'deepseek') {
      assert(r.text.includes('WORK_EFFORT ignored'), r.text);
      assert(!probe.includes('--variant'));
      assert.equal(r.state.effort, undefined);
      assert(!r.result.includes('effort:'));
      pass('DeepSeek ignores a leftover WORK_EFFORT setting');
    }
    pass(arm + ': claim before probe and agent, only current brief, partial resumed, model stamped, Python bytecode disabled in probe and agent, claim released, no publish');
    const why = arm === 'kimicode' ? 'provider managed:kimi-code has no credential configured (expired login)' : arm === 'codex' ? 'quota exhausted' : 'credit balance is too low';
    const bad = await job(arm, 'auth', { STUB_AUTH_FAIL: '1', STUB_REASON: why });
    assert.notEqual(bad.code, 0); assert(bad.result.includes(why), bad.result);
    assert(!fs.existsSync(path.join(bad.repo, 'agent_started.txt')));
    assert.equal(bad.state.status, 'failed');
    pass(arm + ': provider error with exit 0 stops before agent and keeps the reason');
    const dead = await job(arm, 'fetchdead', { STUB_GIT_FAULT: 'fetch-dead' });
    assert.notEqual(dead.code, 0); assert(dead.result.includes('failed after 3 attempts'), dead.result);
    assert(!fs.existsSync(dead.env.PC_TEST_TRACE));
    assert.equal(read(dead.env.PC_TEST_COUNTER + '-fetch'), '3');
    const stopped = await job(arm, 'chain', { PC_WAIT_FOR: path.join(dead.out, 'status.json') });
    assert.notEqual(stopped.code, 0); assert(stopped.result.includes('chain stopped: predecessor ended failed'), stopped.result);
    assert(!fs.existsSync(stopped.repo)); assert(!fs.existsSync(stopped.env.PC_TEST_TRACE));
    pass(arm + ': three failed fetch attempts, then chain stops before clone or model');
  });
  const rerun = await job('codex','resume');
  const kept = fs.readdirSync(path.dirname(rerun.repo)).filter(n => n.startsWith('repo-kept-'));
  assert.equal(rerun.code,0); assert.equal(kept.length,1);
  assert(fs.existsSync(path.join(path.dirname(rerun.repo),kept[0],'agent_started.txt')));
  pass('Codex restart keeps the earlier checkout and its untracked work');
}
function testBoundedGitSpool() {
  const temp = path.join(root, 'git-spool'); fs.mkdirSync(temp);
  const slow = path.join(temp, 'slow-git.bat');
  write(slow, '@echo before the stop\r\n@ping.exe -n 30 127.0.0.1 >nul\r\n');
  const probe = path.join(temp, 'probe.ps1');
  write(probe, `$ErrorActionPreference = 'Stop'
. '${path.join(here, 'runner_common.ps1')}' cleanup-library
function Show($name, $r) { Write-Output "$name code=$($r.Code) lines=$($r.Lines -join '|')" }
Show 'clean' (Invoke-BoundedMirrorGit @('--version') 30 'spool fixture' -NativeGit)
Show 'failed' (Invoke-BoundedMirrorGit @('no-such-command') 30 'spool fixture' -NativeGit)
$env:PC_TEST_GIT = '${slow}'
Show 'stopped' (Invoke-BoundedMirrorGit @('fetch') 2 'spool fixture')
`);
  const r = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', probe], { ...defaults, TEMP: temp, TMP: temp });
  assert.equal(r.code, 0, r.text);
  assert.match(r.text, /clean code=0 lines=git version /);
  assert.match(r.text, /failed code=1 lines=.*no-such-command/);
  assert.match(r.text, /spool fixture kill verified/);
  assert.match(r.text, /stopped code=124 lines=before the stop/);
  assert.deepEqual(fs.readdirSync(temp).filter(name => name.startsWith('mirror-git-')), []);
  pass('bounded Git returns its output and leaves no spool files after success, failure or a stop');
}
async function testGitRetries() {
  await parallel(['fetch-two', 'clone-two', 'clone-dead'], async fault => {
    const r = await job('deepseek', fault, { STUB_GIT_FAULT: fault });
    assert.equal(r.code, fault === 'clone-dead' ? 14 : 0, r.text + r.result);
    const op = fault.split('-')[0]; assert.equal(read(r.env.PC_TEST_COUNTER + '-' + op), '3');
    if (op === 'clone') assert.equal(fs.readdirSync(path.dirname(r.repo)).filter(n => n.startsWith('repo-clone-failed-')).length, fault === 'clone-dead' ? 3 : 2);
    pass(fault + ': retry count and failed checkout preservation');
  });
}
async function testNarrowMirrorAndFetchCleanup() {
  const remote = fixtureSource('job-refs-source');
  const unrelated = fixtureCommit({ 'unrelated.txt': 'do not fetch' }, null, '', remote);
  for (const ref of ['heads/other/unneeded', 'heads/board/pc-out-fixture', 'tags/unneeded']) {
    write(path.join(remote, 'refs', ref), unrelated + '\n');
  }
  const jobTip = fixtureCommit({ 'progress.txt': 'base\n', 'earlier.txt': 'keep the job tip' }, base, '', remote);
  write(path.join(remote, 'refs/heads/codex/issue-687'), jobTip + '\n');
  const trace = path.join(root, 'job-fetch-args.txt');
  const narrow = await job('codex', 'other-branch-base', { CODEX_TEST_ROOT: path.join(root, 'codex-narrow-mirror-proof'),
    PC_TEST_SOURCE: remote, STUB_FETCH_TRACE: trace });
  assert.equal(narrow.code, 0, narrow.text + narrow.result);
  const wanted = ['main', 'opus/issue-687', 'codex/issue-687', 'codex/issue-687-partial'];
  assert.equal((narrow.result.match(/prepare mirror lock acquired/g) || []).length, 1);
  assert.equal((narrow.result.match(/prepare exact-ref fetch/g) || []).length, 1);
  assert.equal((narrow.result.match(/prepare checkout ready/g) || []).length, 1);
  const preparation = JSON.parse(read(path.join(narrow.out, 'prepare.json')));
  assert.equal(preparation.run, narrow.state.run);
  assert.equal(preparation.checkout, jobTip);
  assert.deepEqual(preparation.refs, Object.fromEntries(wanted.map((ref, i) => [ref, [base, otherSeatTip, jobTip, partial][i]])));
  const claims = read(narrow.env.PC_TEST_GH_TRACE).trim().split(/\r?\n/).map(JSON.parse);
  // A PR can name the issue in its title or body even when its head is not an issue branch.
  for (const query of ['pulls?state=open&per_page=100', 'branches?per_page=100']) {
    const reads = claims.filter(c => c.method === 'GET' && c.endpoint === `repos/rcbailey12/voidsworn/${query}`);
    assert.equal(reads.length, 1, `claim reads ${query} once`);
    assert(reads[0].words.includes('--paginate') && reads[0].words.includes('--slurp'));
  }
  const fetches = read(trace).trim().split(/\r?\n/).map(JSON.parse);
  assert.equal(fetches.length, 1);
  assert.deepEqual(fetches[0].slice(fetches[0].indexOf('origin') + 1), wanted.map(ref => `+refs/heads/${ref}:refs/heads/${ref}`));
  for (const [args, namespace] of [[['--git-dir', narrow.env.PC_TEST_MIRROR], 'refs/heads'],
    [['-C', narrow.repo], 'refs/remotes/origin']]) {
    const listing = run('git', [...args, 'for-each-ref', '--format=%(refname)', namespace, 'refs/tags']);
    assert.deepEqual(listing.text.trim().split(/\r?\n/).filter(ref => !ref.endsWith('/HEAD')).sort(),
      wanted.map(ref => `${namespace}/${ref}`).sort());
    assert.notEqual(run('git', [...args, 'cat-file', '-e', unrelated]).code, 0, 'unrelated branch, relay and tag objects must not be copied');
  }
  pass('one mirror lock and exact fetch, one checkout receipt, and one paginated scan per claim query');

  const retryMirror = path.join(root, 'retry pack mirror.git');
  assert.equal(run('git', ['init', '-q', '--bare', retryMirror]).code, 0);
  assert.equal(run('git', ['--git-dir', retryMirror, 'config', 'remote.origin.url', source]).code, 0);
  const pack = path.join(retryMirror, 'objects', 'pack');
  for (const rel of ['tmp_pack_older', 'tmp_pack_dir/keep.txt', '../tmp_pack_outside']) write(path.join(pack, rel), 'keep');
  const retried = await job('codex', 'temporary-packs', { PC_TEST_MIRROR: retryMirror,
    STUB_GIT_FAULT: 'fetch-leftovers', PC_TEST_MIRROR_FETCH_SECONDS: '6' });
  assert.equal(retried.code, 0, retried.text + retried.result);
  assert.match(retried.result, /attempt 2\/3 failed \(timed out after 6 s\)/);
  for (const n of [1, 2]) {
    assert.match(retried.result, new RegExp(`removed failed fetch temporary pack tmp_pack_attempt${n}`));
    assert(!fs.existsSync(path.join(pack, `tmp_pack_attempt${n}`)));
  }
  for (const rel of ['tmp_pack_older', 'tmp_pack_dir/keep.txt', '../tmp_pack_outside']) assert.equal(read(path.join(pack, rel)), 'keep');
  pass('failed and timed-out fetch attempts remove only their own scratch packs before retrying');
}
async function testHeldCheckout() {
  // A previous agent's current directory pins repo on Windows. Run the real preservation path, then free it.
  async function holder(home) {
    const repo = path.join(home, 'repo'); write(path.join(repo, 'keep.txt'), 'untracked work must survive');
    const child = spawn(process.execPath, ['-e', "const fs=require('fs'); fs.openSync('keep.txt','r'); console.log('READY'); setInterval(()=>{},1000);", repo], { cwd: repo, windowsHide: true });
    testChildren.push(child);
    await new Promise((resolve, reject) => { child.once('error', reject); child.stdout.once('data', resolve); child.once('exit', code => reject(new Error('holder exited: ' + code))); });
    return child;
  }
  const heldMirror = path.join(root, 'held-checkout mirror.git');
  async function startCheckout(home, env = {}, cwd = root) {
    const out = path.join(home, 'out'); write(path.join(out, 'result.txt'), '');
    assert.equal((await ps(['init', out, 'fixture/held'], defaults)).code, 0);
    const child = spawn('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(here, 'runner_common.ps1'), 'checkout', path.join(home, 'repo'), out, 'fixture/held', ''], {
      cwd, windowsHide: true, env: { ...process.env, ...defaults, TEMP: home, TMP: home, TMPDIR: home, PC_TEST_MIRROR: heldMirror, PC_TEST_KEEP_SECONDS: '30', PC_TEST_KEEP_POLL_MS: '100', ...env }
    });
    testChildren.push(child);
    const state = { text: '', out, child };
    state.done = new Promise((resolve, reject) => {
      const timer = setTimeout(() => { child.kill(); reject(new Error('checkout test timed out: ' + state.text)); }, 90000);
      child.stdout.on('data', b => state.text += b); child.stderr.on('data', b => state.text += b);
      child.once('error', e => { clearTimeout(timer); reject(e); });
      child.once('close', code => { clearTimeout(timer); write(path.join(out, 'console.txt'), state.text); resolve(code); });
    });
    return state;
  }
  const selfHome = path.join(root, 'self-held-merge');
  const remote = fixtureSource('self-held-merge-source');
  write(path.join(remote, 'refs/heads/main'), conflicting + '\n');
  const leftover = await job('codex', 'self-held-merge', { CODEX_TEST_ROOT: selfHome, PC_TEST_SOURCE: remote });
  assert.equal(leftover.code, 13, leftover.text + leftover.result);
  assert(!fs.existsSync(path.join(leftover.repo, '.git/MERGE_HEAD')), 'runner recovered the failed merge');
  // Recreate a pre-recovery checkout in the fixture to test the older, in-checkout abort path.
  assert.equal(run('git', ['-C', leftover.repo, '-c', 'user.name=Runner Fixture', '-c', 'user.email=runner@example.invalid',
    'merge', '--no-commit', 'refs/remotes/origin/codex/issue-687-partial']).code, 1);
  assert(fs.existsSync(path.join(leftover.repo, '.git/MERGE_HEAD')));
  write(path.join(leftover.repo, 'progress.txt'), 'manual conflict resolution\n');
  write(path.join(leftover.repo, 'keep.txt'), 'untracked work\n');
  const nested = path.join(leftover.repo, 'nested'); fs.mkdirSync(nested);
  const self = await startCheckout(selfHome, { PC_TEST_SOURCE: remote, PC_TEST_MIRROR: path.join(selfHome, 'mirror.git'), PC_TEST_KEEP_SECONDS: '1' }, nested);
  assert.equal(await self.done, 0, self.text);
  assert.match(self.text, /aborted leftover merge \(cleared MERGE_HEAD\)/);
  assert(!self.text.includes('checkout rename held'), self.text);
  const kept = path.join(selfHome, fs.readdirSync(selfHome).find(n => n.startsWith('repo-kept-')));
  assert(!fs.existsSync(path.join(kept, '.git/MERGE_HEAD')));
  assert.equal(read(path.join(kept, 'keep.txt')), 'untracked work\n');
  const recovery = fs.readdirSync(kept).find(n => n.startsWith('.runner-aborted-merge-'));
  assert.equal(read(path.join(kept, recovery, 'files/progress.txt')), 'manual conflict resolution\n');
  pass('checkout releases its own current-directory lock, aborts a leftover merge and saves the prior work without waiting');
  const pinnedHome = path.join(root, 'held-checkout'), pin = await holder(pinnedHome);
  const waiting = await startCheckout(pinnedHome);
  assert(await waitFor(() => waiting.text.includes('checkout rename held'), 45000), waiting.text);
  const other = await startCheckout(path.join(root, 'other-lane'));
  assert.equal(await other.done, 0, other.text);
  assert.equal(pin.exitCode, null, 'test holder must still pin the first lane');
  pin.kill(); await new Promise(resolve => pin.once('exit', resolve));
  assert.equal(await waiting.done, 0, waiting.text);
  const preserved = fs.readdirSync(pinnedHome).filter(n => n.startsWith('repo-kept-'));
  assert.equal(preserved.length, 1);
  assert.equal(read(path.join(pinnedHome, preserved[0], 'keep.txt')), 'untracked work must survive');
  assert(fs.existsSync(path.join(pinnedHome, 'repo/progress.txt')));
  assert(waiting.text.includes('holder: PID ' + pin.pid) || /Windows (holder lookup unavailable|could not name)/.test(waiting.text), waiting.text);
  pass('held checkout retries, keeps untracked work, logs holder diagnostics and lets another lane use the mirror');
  const stuckHome = path.join(root, 'permanent-holder'), stuck = await holder(stuckHome);
  const expired = await startCheckout(stuckHome, { PC_TEST_KEEP_SECONDS: '0.3' });
  assert.equal(await expired.done, 14, expired.text);
  assert(expired.text.includes('checkout rename still held after 0.3 seconds'), expired.text);
  assert.equal(JSON.parse(read(path.join(expired.out, 'status.json'))).status, 'failed');
  assert.equal(read(path.join(stuckHome, 'repo/keep.txt')), 'untracked work must survive');
  assert.equal(fs.readdirSync(stuckHome).filter(n => n.startsWith('repo-kept-')).length, 0);
  stuck.kill(); await new Promise(resolve => stuck.once('exit', resolve));
  pass('rename wait expires cleanly with failed status and the original checkout intact');
}
async function testMergedPartial() {
  const mergedSource = fixtureSource('merged-partial-source');
  const main = fixtureCommit({ 'progress.txt': 'from partial\n', 'upstream.txt': 'later main work\n' }, partial, '', mergedSource);
  write(path.join(mergedSource, 'refs/heads/main'), main + '\n');
  write(path.join(root, 'codex-merged-partial', 'issue-687', 'resume.txt'), 'Resumed by merging an earlier partial');
  const trace = path.join(root, 'merged-partial-trace.jsonl');
  const merged = await job('codex', 'merged-partial', { PC_TEST_SOURCE: mergedSource, STUB_EXPECT_FRESH: '1', GIT_TRACE2_EVENT: trace });
  assert.equal(merged.code, 0, merged.text + '\n' + merged.result);
  assert(merged.result.includes(`skipping codex/issue-687-partial at ${partial}: already in HEAD`), merged.result);
  assert(!fs.existsSync(path.join(merged.out, 'resume.txt')));
  const commands = read(trace).trim().split(/\r?\n/).map(line => JSON.parse(line)).filter(event => event.event === 'cmd_name');
  assert(!commands.some(event => event.name === 'merge'), 'a partial already in HEAD must skip git merge');
  assert.equal(run('git', ['-C', merged.repo, 'rev-parse', 'HEAD']).text.trim(), main);
  assert.equal(read(path.join(merged.repo, 'agent_started.txt')), 'fresh start verified');
  pass('partial in HEAD skips git merge, logs why and starts fresh without resume.txt');

  const pending = await job('codex', 'unmerged-partial');
  assert.equal(pending.code, 0, pending.text + '\n' + pending.result);
  assert(pending.result.includes(`resuming codex/issue-687-partial at ${partial}`), pending.result);
  assert.equal(run('git', ['-C', pending.repo, 'rev-parse', 'HEAD']).text.trim(), partial);
  const note = read(path.join(pending.out, 'resume.txt'));
  assert(note.includes(`Resumed by merging codex/issue-687-partial (${partial})`), note);
  assert(note.includes('saved work before stopping'), note);
  assert.equal(read(path.join(pending.repo, 'agent_started.txt')), 'resumed work verified');
  pass('partial with new commits still merges and passes the saved resume note to the agent');
}
async function testResumeConflict() {
  const branch = 'codex/issue-687';
  const remote = fixtureSource('conflicting-source');
  write(path.join(remote, 'refs/heads/main'), conflicting + '\n');
  write(path.join(remote, 'refs/heads', branch), partial + '\n');
  const checkpoint = fixtureCommit({ 'progress.txt': 'from partial\n', 'checkpoint.txt': 'saved work\n' }, partial, '', remote);
  write(path.join(remote, 'refs/heads', branch + '-partial'), checkpoint + '\n');
  const ref = name => run('git', ['--git-dir', remote, 'rev-parse', '--verify', 'refs/heads/' + name]).text.trim();
  const opts = { PC_TEST_SOURCE: remote, STUB_RUNNER_TOOLS: deliveryTools, PC_TEST_STOP_BEFORE_PUBLISH: '0',
    STUB_EXPECT_CLASH: 'main', STUB_EXPECT_FRESH: '1' };
  const stopped = await job('codex', 'main-clash-unresolved', opts);
  assert.equal(stopped.code, 13, stopped.text + stopped.result);
  assert.match(read(path.join(stopped.out, 'resume.txt')), /^Step one: main was merged into this branch and these files clash: progress\.txt\./);
  const stoppedRecovery = path.join(stopped.out, 'failed-run-' + stopped.state.run);
  assert.match(read(path.join(stoppedRecovery, 'failed_run.patch')), /\+fresh start verified/);
  assert.equal(read(path.join(stoppedRecovery, 'MERGE_HEAD')).trim(), conflicting);
  assert(!fs.existsSync(path.join(stopped.repo, '.git/MERGE_HEAD')), 'failed merge leaves the lane clean after saving');
  assert.equal(stopped.state.status, 'failed');
  assert.match(stopped.state.reason, /merge unresolved.*nothing pushed/);
  assert.equal(ref(branch), partial);
  assert.equal(ref(branch + '-partial'), checkpoint);
  pass('main clash reaches the agent with step one and fails without pushing if left unresolved');

  const resolved = await job('codex', 'main-clash-resolved', { ...opts, STUB_RESOLVE_CLASH: '1' });
  assert.equal(resolved.code, 0, resolved.text + resolved.result);
  assert.equal(resolved.state.status, 'checked_push');
  assert.equal(run('git', ['--git-dir', remote, 'show', ref(branch) + ':progress.txt']).text.trim(), 'from partial and conflicting main');
  assert.equal(run('git', ['--git-dir', remote, 'show', ref(branch) + ':checkpoint.txt']).text.trim(), 'saved work');
  pass('agent can resolve main and then merge the pending checkpoint before normal delivery');

  const partialRemote = fixtureSource('partial-clash-source');
  write(path.join(partialRemote, 'refs/heads/main'), conflicting + '\n');
  const pending = await job('codex', 'partial-clash-unresolved', { ...opts, PC_TEST_SOURCE: partialRemote,
    STUB_EXPECT_CLASH: 'the saved -partial branch', STUB_EXPECT_FRESH: '' });
  assert.equal(pending.code, 13, pending.text + pending.result);
  assert.match(read(path.join(pending.out, 'resume.txt')), /^Step one: the saved -partial branch was merged into this branch/);
  const pendingRecovery = path.join(pending.out, 'failed-run-' + pending.state.run);
  assert.match(read(path.join(pendingRecovery, 'failed_run.patch')), /\+resumed work verified/);
  assert.equal(read(path.join(pendingRecovery, 'MERGE_HEAD')).trim(), partial);
  assert(!fs.existsSync(path.join(pending.repo, '.git/MERGE_HEAD')), 'failed merge leaves the lane clean after saving');
  assert.equal(pending.state.status, 'failed');
  assert.equal(run('git', ['--git-dir', partialRemote, 'rev-parse', '--verify', 'refs/heads/' + branch]).code, 128);
  pass('partial clash reaches the agent intact and does not push an unresolved checkpoint');

  const markerRemote = fixtureSource('marker-source');
  const marker = await job('codex', 'leftover-marker', { PC_TEST_SOURCE: markerRemote, STUB_RUNNER_TOOLS: deliveryTools,
    PC_TEST_STOP_BEFORE_PUBLISH: '0', STUB_LEFTOVER_MARKER: '1', STUB_AGENT_EXIT: '1' });
  assert.equal(marker.code, 13, marker.text + marker.result);
  assert.match(marker.result, /marker\.txt:1: leftover conflict marker/);
  assert.equal(marker.state.status, 'failed');
  assert.equal(marker.state.reason, 'merge unresolved or conflict markers remain; nothing pushed');
  assert.equal(read(path.join(marker.out, 'partial.txt')).trim(), '');
  assert.equal(run('git', ['--git-dir', markerRemote, 'rev-parse', '--verify', 'refs/heads/' + branch]).code, 128);
  pass('a leftover marker in a newly staged file blocks delivery even without MERGE_HEAD');
}
async function testTableConflict() {
  const remote = fixtureSource('table-clash-source');
  const branch = 'codex/issue-687', shared = { 'progress.txt': 'from partial\n',
    'godot/rules/tools/table_layout.js': read(path.resolve(here, '../../godot/rules/tools/table_layout.js')) };
  const withTables = (rulesTables, campTables, parent) => {
    const files = {
      [TABLE_PATHS[0]]: formatTables({ sha256: seal(rulesTables), tables: rulesTables }),
      [TABLE_PATHS[1]]: formatTables({ sha256: seal(campTables), tables: campTables }),
    };
    return fixtureCommit({ ...shared, ...files }, parent, '', remote);
  };
  const start = withTables({ W: { first: 0, same: 0, last: 0 } }, { NODE_INFO: { first: 0, same: 0, last: 0 } }, base);
  const main = withTables({ W: { first: 1, same: 1, last: 0 }, NEW: { a: 1 } }, { NODE_INFO: { first: 1, same: 1, last: 0 }, NEW_C: { a: 1 } }, start);
  const ours = withTables({ W: { first: 0, same: 0, last: 2 }, NEW: { b: 2 } }, { NODE_INFO: { first: 0, same: 0, last: 2 }, NEW_C: { b: 2 } }, start);
  write(path.join(remote, 'refs/heads/main'), main + '\n');
  write(path.join(remote, 'refs/heads', branch), ours + '\n');
  fs.unlinkSync(path.join(remote, 'refs/heads', branch + '-partial'));
  const r = await job('codex', 'table-clash', { PC_TEST_SOURCE: remote, STUB_EXPECT_FRESH: '1', STUB_TABLE_RESEALED: '1' });
  assert.equal(r.code, 0, r.text + r.result);
  assert.equal(read(path.join(r.repo, 'agent_started.txt')), 'fresh start verified');
  assert.deepStrictEqual(run('git', ['-C', r.repo, 'rev-list', '--parents', '-n', '1', 'HEAD']).text.trim().split(' ').slice(1), [ours, main]);
  for (const [p, key, added] of [[TABLE_PATHS[0], 'W', 'NEW'], [TABLE_PATHS[1], 'NODE_INFO', 'NEW_C']]) {
    const raw = read(path.join(r.repo, p));
    const doc = JSON.parse(raw);
    assert.deepStrictEqual(doc.tables[key], { first: 1, same: 1, last: 2 });
    assert.deepStrictEqual(doc.tables[added], { a: 1, b: 2 });
    assert.equal(doc.sha256, seal(doc.tables));
    assert.equal(raw, formatTables(doc));
  }
  pass('tables-only clash with disjoint entry edits is merged and resealed before the agent');
}
async function testChainRelease() {
  const stateOut = path.join(root, 'states'); fs.mkdirSync(stateOut); write(path.join(stateOut, 'result.txt'), '');
  const consumerOut = path.join(root, 'consumer'); fs.mkdirSync(consumerOut); write(path.join(consumerOut, 'result.txt'), '');
  assert.equal((await ps(['init', consumerOut, 'fixture/consumer'], defaults)).code, 0);
  for (const [code, partialReason, push, checks, expected, releases] of [
    ['0', '', 'real', '1', 'checked_push', true], ['0', '', 'real', '0', 'failed', false],
    ['0', '', 'dry', '1', 'failed', false], ['0', '', 'test', '0', 'failed', false],
    ['0', 'agent exit 124', 'real', '1', 'partial', false], ['7', '', 'real', '1', 'no_changes', false],
    ['8', '', 'real', '1', 'failed', false], ['10', '', 'real', '1', 'failed', false]
  ]) {
    assert.equal((await ps(['init', stateOut, 'fixture/issue-687'], defaults)).code, 0);
    write(path.join(stateOut, 'run_commit.txt'), partial);
    write(path.join(stateOut, 'confirmed_commit.txt'), partial);
    assert.equal((await ps(['finish', stateOut, code, partialReason, push, checks], defaults)).code,
      code === '0' && !partialReason && !releases ? 17 : 0);
    assert.equal(JSON.parse(read(path.join(stateOut, 'status.json'))).status, expected);
    const wait = await ps(['wait', consumerOut], { ...defaults, PC_WAIT_FOR: path.join(stateOut, 'status.json') });
    assert.equal(wait.code, releases ? 0 : 14, wait.text);
  }
  pass('only a confirmed real non-partial push with passing smoke releases the chain');
  for (const receipt of ['', base]) {
    assert.equal((await ps(['init', stateOut, 'fixture/issue-687'], defaults)).code, 0);
    write(path.join(stateOut, 'run_commit.txt'), partial);
    write(path.join(stateOut, 'confirmed_commit.txt'), receipt);
    assert.equal((await ps(['finish', stateOut, '0', '', 'real', '1'], defaults)).code, 17);
    assert.equal(JSON.parse(read(path.join(stateOut, 'status.json'))).status, 'failed');
    assert.equal((await ps(['wait', consumerOut], { ...defaults, PC_WAIT_FOR: path.join(stateOut, 'status.json') })).code, 14);
  }
  pass('a success exit with a missing or mismatched confirmation cannot release a chain');
  const missing = await ps(['wait', stateOut], { ...defaults, PC_WAIT_FOR: path.join(root, 'old-result.txt') });
  assert.equal(missing.code, 14);
  pass('missing or legacy predecessor status fails closed');
  assert.equal((await ps(['init', stateOut, 'fixture/issue-687'], defaults)).code, 0);
  assert.equal((await ps(['wait', consumerOut], { ...defaults, PC_WAIT_FOR: path.join(stateOut, 'status.json'), PC_WAIT_SECONDS: '1' })).code, 14);
  assert.equal((await ps(['wait', consumerOut], { ...defaults, PC_WAIT_FOR: path.join(stateOut, 'status.json'), PC_WAIT_RUN: 'older-run' })).code, 14);
  pass('unfinished predecessor times out; a stale run id stops the chain');
}
async function testSmokePreflight() {
  await testProbeTimeout(['codex-requeue']);
}
async function testProbeTimeout(scenarios = ['codex', 'deepseek', 'codex-recover', 'codex-requeue']) {
  const deniedKiller = path.join(root, 'denied taskkill.bat'); write(deniedKiller, '@echo off\r\necho Access denied\r\nexit /b 5\r\n');
  const assertProbeKilled = (run, suffix) => {
    const file = run.env.PC_TEST_TRACE + suffix;
    const pid = Number(read(file));
    assert.throws(() => process.kill(pid, 0), e => e.code === 'ESRCH', 'preflight probe survived denied taskkill');
    testPidFiles.splice(testPidFiles.indexOf(file), 1);
  };
  await parallel(scenarios, async scenario => {
    if (scenario === 'codex-requeue') {
      const run = await job('codex', 'preflight-requeue', { STUB_PROBE_TIMEOUT: 'first-run',
        PC_TEST_PREFLIGHT_SECONDS: '2', CODEX_QUEUE_RUN: '1' });
      assert.equal(run.code, 0, run.text + run.result);
      assert.equal(run.state.status, 'fixture_complete');
      assert.equal(run.state.attempt, 2);
      assert.match(run.text, /requeued Codex issue #687 after preflight_timeout \(retry 1 of 2\)/);
      const previous = fs.readdirSync(path.join(run.out, 'runs'));
      assert.equal(previous.length, 1);
      const record = JSON.parse(read(path.join(run.out, 'runs', previous[0], 'status.json')));
      assert.equal(record.failure_kind, 'preflight_timeout');
      assert.equal(record.github.claimed, false);
      assert.equal(record.queue_run, '1');
      assert(fs.existsSync(path.join(run.repo, 'agent_started.txt')));
      assertProbeKilled(run, '.pid');
      assertProbeKilled(run, '.retry.pid');
      const duplicate = await runEntryPoint('""' + path.join(tools, 'codex_issue.bat') + '" 687 1"', run.env);
      assert.equal(duplicate.code, 14, duplicate.text);
      assert.match(duplicate.text, /run 1 was already used; no job started/);
      pass('Codex: forced preflight timeout releases the claim, requeues and finishes, then rejects the reused Board number');
      return;
    }
    if (scenario === 'codex-recover') {
      const recovered = await job('codex', 'preflight-recover', {
        STUB_PROBE_TIMEOUT: 'first', PC_TEST_PREFLIGHT_SECONDS: '1', PC_TEST_TASKKILL: deniedKiller
      });
      assert.equal(recovered.code, 0, recovered.text + recovered.result);
      assert(fs.existsSync(path.join(recovered.repo, 'agent_started.txt')), recovered.result);
      assertProbeKilled(recovered, '.pid');
      assert.match(recovered.result, new RegExp('retrying once in run ' + recovered.state.run));
      const trace = read(recovered.env.PC_TEST_TRACE).trim().split(/\r?\n/).map(line => JSON.parse(line));
      assert.deepEqual(trace.map(args => path.basename(args[args.indexOf('-C') + 1])), ['preflight', 'preflight-retry']);
      assert.match(read(path.join(recovered.out, 'preflight_log.txt')),
        /attempt 1 of 2[\s\S]*fixture probe hung[\s\S]*codex timed out[\s\S]*attempt 2 of 2[\s\S]*stub codex/);
      const db = JSON.parse(read(recovered.env.PC_TEST_GH_DB));
      assert.equal(db.comments.length, 1, 'retry keeps the same claim and status comment');
      assert(!db.running, 'completed run releases its claim');
      pass('Codex: a timed-out preflight retries once in the same run and keeps both logs before starting the agent');
      return;
    }
    const arm = scenario;
    const slow = await job(arm, 'preflight-timeout', { STUB_PROBE_TIMEOUT: '1', PC_TEST_PREFLIGHT_SECONDS: '1', PC_TEST_TASKKILL: deniedKiller });
    assert.equal(slow.code, 14); assert(slow.result.includes('timed out after 1 seconds')); assert(!fs.existsSync(path.join(slow.repo, 'agent_started.txt')));
    const attempts = arm === 'codex' ? 6 : 1;
    assert.equal(read(slow.env.PC_TEST_TRACE).trim().split(/\r?\n/).length, attempts);
    if (arm === 'codex') {
      assert.equal(slow.state.attempt, 3);
      assert.match(slow.text, /automatic retry limit reached: preflight_timeout/);
    }
    assertProbeKilled(slow, '.pid');
    if (arm === 'codex') assertProbeKilled(slow, '.retry.pid');
    assert.match(slow.state.failure_detail, /Failed step: preflight \(exit 124\)/);
    assert(!JSON.parse(read(slow.env.PC_TEST_GH_DB)).running, 'failed run releases its claim');
    assert.equal(run('git', ['-C', slow.repo, 'status', '--porcelain']).text.trim(), '', slow.result);
    for (const task of ['CODEX_TASK.md', 'WORK_TASK.md']) assert(!fs.existsSync(path.join(slow.repo, task)), task);
    assert(fs.existsSync(path.join(slow.out, arm === 'codex' ? 'CODEX_TASK.md' : 'WORK_TASK.md')));
    pass(arm + ': preflight timeout kills the probe tree, archives the task and leaves the lane clean');
  });
}
async function testMirrorAndConfirmation() {
  const source = fixtureSource('confirmation-source');
  const mirror = path.join(root, 'confirmation mirror.git');
  // Release the first fetch as soon as the second checkout reports lock contention.
  async function concurrentCheckout(n, hold = '') {
    const home = path.join(root, 'concurrent-' + n); fs.mkdirSync(home); const out = path.join(home, 'out'); fs.mkdirSync(out); write(path.join(out, 'result.txt'), '');
    assert.equal((await ps(['init', out, 'fixture/concurrent-' + n], defaults)).code, 0);
    const env = { ...process.env, ...gitEnvironment({ ...defaults, PC_TEST_SOURCE: source, PC_TEST_MIRROR: mirror, STUB_FETCH_HOLD: hold }) };
    const args = ['-NoProfile','-ExecutionPolicy','Bypass','-File',path.join(here,'runner_common.ps1'),'checkout',path.join(home,'repo'),out,'fixture/concurrent-' + n,''];
    const p = spawn('powershell.exe', args, { cwd: root, env, windowsHide: true, timeout: 90000 });
    testChildren.push(p);
    const state = { text: '' };
    p.stdout.on('data', b => state.text += b);
    p.stderr.on('data', b => state.text += b);
    p.once('error', e => state.text += e.message);
    state.done = new Promise(resolve => {
      p.once('close', code => {
        write(path.join(home, 'console.txt'), state.text);
        resolve({ code, text: state.text });
      });
    });
    return state;
  }
  const hold = path.join(root, 'mirror-fetch');
  const first = await concurrentCheckout(1, hold);
  let second, concurrent;
  try {
    assert(await waitFor(() => fs.existsSync(hold + '.ready'), 45000), first.text);
    second = await concurrentCheckout(2);
    assert(await waitFor(() => second.text.includes('waiting for the shared repo copy'), 45000), second.text);
  } finally {
    write(hold + '.release', 'contender saw the lock');
    concurrent = await Promise.all([first.done, second?.done]);
  }
  assert(concurrent.every(r => r.code === 0), JSON.stringify(concurrent));
  assert(concurrent.some(r => r.text.includes('waiting for the shared repo copy')), JSON.stringify(concurrent));
  pass('two simultaneous jobs serialize mirror fetch and local clone');
  const confirmationOut = path.join(root,'confirmation'); fs.mkdirSync(confirmationOut); write(path.join(confirmationOut,'result.txt'),'');
  assert.equal((await ps(['init',confirmationOut,'fixture/pushed'],defaults)).code,0);
  const confirmationRepo = path.join(root,'concurrent-1','repo');
  write(path.join(source,'refs/heads/fixture/pushed'),partial + '\n');
  // In production the checkout already owns the commit it just pushed. Load only that commit for this no-push fixture.
  assert.equal(run('git', ['-C', confirmationRepo, 'fetch', '--no-tags', '--refmap=', 'origin', 'refs/heads/fixture/pushed']).code, 0);
  write(path.join(confirmationOut,'pre_commit.txt'),base); write(path.join(confirmationOut,'run_commit.txt'),partial);
  const diff = run('git', ['-C', confirmationRepo, 'diff', '--numstat', '--no-renames', base, partial]);
  assert.equal(diff.code, 0, diff.text);
  write(path.join(confirmationOut, 'diff_numstat.txt'), diff.text);
  const confirmed = await runScript('work_issue.ps1', ['confirm', confirmationRepo, confirmationOut, 'fixture/pushed', 'real'], defaults);
  assert.equal(confirmed.code,0,confirmed.text); assert.equal(read(path.join(confirmationOut,'confirmed_commit.txt')),partial);
  assert.equal((await ps(['finish',confirmationOut,'0','','real','1'],defaults)).code,0);
  assert.equal(JSON.parse(read(path.join(confirmationOut,'status.json'))).status,'checked_push');
  pass('real Git remote confirmation writes the marker required for chain success (fixture ref, no push)');
}
async function testRunnerStartChecks() {
  // ---- Issue 722 (audit 706 findings 6 and 7): model stamp, free-space floor, Board hashes ----
  // The stamp warns when the resolved model differs from the arm default, whatever the provider: a same-provider
  // WORK_MODEL override passes the provider guard silently, so the warning must come from the stamp itself.
  const overridden = await job('deepseek', 'model-override', { WORK_MODEL: 'deepseek/deepseek-v4-pro' });
  assert.equal(overridden.code, 0, overridden.text + '\n' + overridden.result);
  assert(overridden.result.includes('model: deepseek/deepseek-v4-pro'), overridden.result);
  assert(overridden.result.includes('WARNING: resolved model deepseek/deepseek-v4-pro differs from the arm default deepseek/deepseek-flash'), overridden.result);
  assert.equal(overridden.state.model, 'deepseek/deepseek-v4-pro');
  pass('resolved model stamp warns when a same-provider override changes the model');
  const modelOut = path.join(root, 'modelstamp'); fs.mkdirSync(modelOut); write(path.join(modelOut, 'result.txt'), '');
  assert.equal((await ps(['init', modelOut, 'fixture/model'], defaults)).code, 0);
  assert.equal((await ps(['model', modelOut, 'provider/x', 'provider/y'], defaults)).code, 0);
  const modelResult = read(path.join(modelOut, 'result.txt'));
  assert(modelResult.includes('model: provider/x') && modelResult.includes('WARNING: resolved model provider/x differs from the arm default provider/y'), modelResult);
  assert.equal(JSON.parse(read(path.join(modelOut, 'status.json'))).model, 'provider/x');
  pass('model mode stamps status.json and result.txt and warns on any difference');
  // Below the floor the run refuses to start: one line in result.txt, status failed. min_free_gb is a tuning value
  // in runner_settings.txt; a missing line or file keeps the 60 default.
  const setFix = path.join(root, 'space_settings.txt'); write(setFix, 'remove_repo_copy_after_push=no\nmin_free_gb=60\n');
  const spaceOut = path.join(root, 'spacefloor'); fs.mkdirSync(spaceOut); write(path.join(spaceOut, 'result.txt'), '');
  assert.equal((await ps(['init', spaceOut, 'fixture/space'], defaults)).code, 0);
  const low = await ps(['space', spaceOut, setFix, path.join(root, 'voidsworn_test')], { ...defaults, PC_TEST_SPACE_FREE_MB: '100' });
  assert.equal(low.code, 14, low.text);
  assert.equal(JSON.parse(read(path.join(spaceOut, 'status.json'))).status, 'failed');
  const lowResult = read(path.join(spaceOut, 'result.txt'));
  assert(lowResult.includes('refusing to start') && lowResult.includes('below the min_free_gb=60 floor'), lowResult);
  assert.equal((await ps(['space', spaceOut, setFix, path.join(root, 'voidsworn_test')], { ...defaults, PC_TEST_SPACE_FREE_MB: '70000' })).code, 0);
  write(path.join(root, 'space_settings_low.txt'), 'min_free_gb=1\n');
  assert.equal((await ps(['space', spaceOut, path.join(root, 'space_settings_low.txt'), path.join(root, 'voidsworn_test')], { ...defaults, PC_TEST_SPACE_FREE_MB: '2000' })).code, 0);
  assert.equal((await ps(['space', spaceOut, path.join(root, 'missing_settings.txt'), path.join(root, 'voidsworn_test')], { ...defaults, PC_TEST_SPACE_FREE_MB: '100' })).code, 14);
  pass('free-space floor refuses below min_free_gb, honors the tuning value, defaults to 60');
  const noStart = await job('deepseek', 'nofreespace', { PC_TEST_SPACE_FREE_MB: '100' });
  assert.equal(noStart.code, 14, noStart.text + '\n' + noStart.result);
  assert.equal(noStart.state.status, 'failed');
  assert(noStart.result.includes('refusing to start: drive'), noStart.result);
  assert(!fs.existsSync(noStart.env.PC_TEST_TRACE));
  assert(!fs.existsSync(noStart.repo));
  pass('a low-disk run stops before the mirror, the model probe and the agent');
  // The Board writes work217\runner_hashes.txt with hashwrite after copying the runner and watchdog files; hashcheck then
  // guards the running copies. A mismatch or a missing file is a warning, never a stop.
  const hashesGood = path.join(root, 'board_hashes_good.txt');
  write(hashesGood, runnerFiles.map(n => crypto.createHash('sha256').update(fs.readFileSync(path.join(here, n))).digest('hex') + '  ' + n).join('\n') + '\n');
  const hashOut = path.join(root, 'hashcheck'); fs.mkdirSync(hashOut); write(path.join(hashOut, 'result.txt'), '');
  assert.equal((await ps(['init', hashOut, 'fixture/hash'], defaults)).code, 0);
  const hashesWritten = path.join(root, 'board_hashes_written.txt');
  assert.equal((await ps(['hashwrite', here, hashesWritten], defaults)).code, 0);
  assert.equal(read(hashesWritten), read(hashesGood));
  assert.equal((await ps(['hashcheck', hashOut, here, hashesGood], defaults)).code, 0);
  assert.equal((await ps(['hashcheck', hashOut, here, hashesGood, 'strict-runner'], defaults)).code, 0);
  assert(read(path.join(hashOut, 'result.txt')).includes(`runner files match the Board hashes (${runnerFiles.length} checked)`));
  pass('hashwrite and hashcheck agree on the runner and watchdog files');
  const hashesBad = path.join(root, 'board_hashes_bad.txt');
  write(hashesBad, read(hashesGood).split('\n').map(l => l.endsWith('runner_common.ps1') ? '0'.repeat(64) + '  runner_common.ps1' : l).join('\n'));
  assert.equal((await ps(['hashcheck', hashOut, here, hashesBad], defaults)).code, 0);
  assert(read(path.join(hashOut, 'result.txt')).includes('WARNING: these runner files differ from the Board-copied hashes: runner_common.ps1'));
  assert.equal((await ps(['hashcheck', hashOut, here, path.join(root, 'no_such_hashes.txt')], defaults)).code, 0);
  assert(read(path.join(hashOut, 'result.txt')).includes('WARNING: no Board hashes file'));
  pass('a hash mismatch and a missing hashes file warn without stopping');
  const laneManifest = read(fixtureManifest(tools));
  for (const [label, lines, reason] of [
    ['missing', laneManifest.split('\n').filter(l => !l.endsWith('disk_space.ps1')), /leaves out: disk_space\.ps1/],
    ['changed', laneManifest.split('\n').map(l => l.endsWith('disk_space.ps1') ? '0'.repeat(64) + '  disk_space.ps1' : l),
      /lane runner files differ.*disk_space\.ps1/],
  ]) {
    const file = path.join(root, 'disk-helper-' + label + '.txt');
    write(file, lines.join('\n'));
    assert.equal((await ps(['hashcheck', hashOut, here, file, 'strict-runner'], defaults)).code, 14);
    assert.match(read(path.join(hashOut, 'result.txt')), reason);
  }
  pass('strict-runner rejects an omitted or changed disk-space helper');
  const hashCases = [
    ['missing', null, /no hashes file/],
    ['incomplete', laneManifest.split('\n').filter(l => !l.endsWith('runner_common.ps1')).join('\n'), /leaves out: runner_common\.ps1/],
    ['changed', laneManifest.replace(/^[0-9a-f]{64}(?=  codex_issue\.bat)/m, '0'.repeat(64)), /lane runner files differ.*codex_issue\.bat/],
    ['handoff-omitted', laneManifest.split('\n').filter(l => !l.endsWith('sandbox_handoff.ps1')).join('\n'), /leaves out: sandbox_handoff\.ps1/],
    ['handoff-changed', laneManifest.replace(/^[0-9a-f]{64}(?=  sandbox_handoff\.ps1)/m, '0'.repeat(64)), /lane runner files differ.*sandbox_handoff\.ps1/],
  ];
  for (const [label, content, reason] of hashCases) {
    const file = path.join(root, 'strict-' + label + '.txt');
    if (content !== null) write(file, content);
    const stopped = await job('codex', 'hash-' + label, { PC_TEST_HASHES: file });
    assert.equal(stopped.code, 14, stopped.result);
    assert.match(stopped.result, reason);
    assert.equal(stopped.state.status, 'failed');
    assert(!fs.existsSync(stopped.repo), 'strict hash failure must precede checkout');
    assert.equal(read(stopped.env.PC_TEST_GH_TRACE), '', 'strict hash failure must precede the issue claim');
  }
  pass('Codex stops before GitHub or checkout when lane hashes are missing, incomplete or wrong');
  const hashWarn = await job('deepseek', 'hashwarn', { PC_TEST_HASHES: hashesBad });
  assert.equal(hashWarn.code, 0, hashWarn.text + '\n' + hashWarn.result);
  assert(fs.existsSync(path.join(hashWarn.repo, 'agent_started.txt')));
  assert(hashWarn.result.includes('WARNING: these runner files differ'), hashWarn.result);
  pass('a run whose tools folder drifts from the Board hashes still starts and warns');
}
function testStopRun() {
  exerciseStopRun(false);
  exerciseStopRun(true);
  exerciseStopRun(true, true);
  exerciseStopRunQueueNoPid();
}
function exerciseStopRunQueueNoPid() {
  const profile = path.join(root, 'stop-q1202-nopid');
  const pc = path.join(profile, 'Downloads', 'voidsworn_test');
  const board = path.join(pc, 'board');
  const laneBoard = path.join(pc, 'board_c');
  const laneRepo = path.join(laneBoard, 'repo');
  const out = path.join(laneBoard, 'issue-3411');
  const runs = path.join(board, 'lane_dispatch_1201.txt');
  const db = path.join(board, 'gh.json');
  const trace = path.join(board, 'trace.jsonl');
  const lock = path.join(board, 'issue-3411.lock');
  const branch = 'codex/issue-3411';
  const id = 'e'.repeat(32);
  const comment = { id: 52, user: { login: 'fixture-runner' },
    body: `<!-- voidsworn-runner-status branch=${branch} -->\nRunner status: running\n- Run: ${id}\n- Finished (UTC): \n- Result: running` };
  write(db, JSON.stringify(gh.database(3411, '', { running: true, comments: [comment] })));
  write(lock + '.claim.json', JSON.stringify({ run: id, comment: 52, branch }));
  write(path.join(out, 'run_checkout.txt'), id);
  write(path.join(laneRepo, 'tracked.txt'), 'base\n');
  const git = (...args) => {
    const result = run('git.exe', ['-C', laneRepo, '-c', 'commit.gpgsign=false', ...args]);
    assert.equal(result.code, 0, result.text);
    return result.text.trim();
  };
  git('init', '-qb', branch); git('add', '.');
  git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'base');
  const base = git('rev-parse', 'HEAD');
  write(path.join(out, 'base_commit.txt'), base + '\n');
  write(path.join(laneRepo, 'tracked.txt'), 'staged-q1202\n');
  git('add', 'tracked.txt');
  write(path.join(laneRepo, 'tracked.txt'), 'unstaged-q1202\n');

  const fixtureRunner = path.join(pc, 'build_d', 'tools', 'pc', 'codex_issue.ps1');
  const lit = s => "'" + s.replaceAll("'", "''") + "'";
  write(fixtureRunner, `
$ErrorActionPreference = 'Stop'
$lock = [IO.File]::Open(${lit(lock)}, 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable)
$lane = [IO.File]::Open(${lit(laneRepo + '.checkout.lock')}, 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable)
$child = Start-Process powershell.exe -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 90' -WindowStyle Hidden -PassThru
$parentId = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
$state = @{
  status = 'running'; branch = '${branch}'; run = '${id}'; queue_run = $null; started = [DateTime]::UtcNow.ToString('o')
  reason = ''; finished = ''; github = @{
    issue = '3411'; seat = 'codex'; folder = ${lit(laneRepo)}; claimed = $true; author = 'fixture-runner'; comment = 52
  }
}
[IO.File]::WriteAllText(${lit(path.join(out, 'status.json'))}, ($state | ConvertTo-Json -Depth 4))
[IO.File]::WriteAllText(${lit(path.join(out, 'wrapper.txt'))}, [string]$parentId)
[IO.File]::WriteAllText(${lit(path.join(out, 'runner.txt'))}, [string]$PID)
[IO.File]::WriteAllText(${lit(path.join(out, 'child.txt'))}, [string]$child.Id)
try { $child.WaitForExit() } finally { $lane.Dispose(); $lock.Dispose() }
`);
  const wrapper = path.join(pc, 'CODEX_SOL_3411Q_3.bat');
  write(wrapper, `@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File "${fixtureRunner}" run "3411" "${laneRepo}"\r\nexit /b %ERRORLEVEL%\r\n`);
  const otherWrapper = path.join(pc, 'CODEX_SOL_3411Q_2.bat');
  write(otherWrapper, '@echo off\r\npowershell.exe -NoProfile -Command Start-Sleep -Seconds 90\r\nexit /b 0\r\n');

  const exercise = path.join(root, 'stop-q1202-exercise.ps1');
  write(exercise, `
$ErrorActionPreference = 'Stop'
$pcRoot = ${lit(pc)}
$wrapper = ${lit(wrapper)}
$otherWrapper = ${lit(otherWrapper)}
$stopPs1 = ${lit(path.join(here, 'stop_run.ps1'))}
$queuePs1 = ${lit(path.join(here, 'queue_1202.ps1'))}
$events = ${lit(runs)}
$wrapperFile = ${lit(path.join(out, 'wrapper.txt'))}
$runnerFile = ${lit(path.join(out, 'runner.txt'))}
$childFile = ${lit(path.join(out, 'child.txt'))}
$trace = ${lit(trace)}
$db = ${lit(db)}

# 1. Unit checks on the unified matcher (dot-sourced, no side effects).
. $queuePs1 -PcRoot $pcRoot -Library
. $stopPs1
$now = [DateTime]::UtcNow
$stamp = $now.ToString('s') + 'Z'
$laneCRunner = Join-Path $pcRoot 'build_d\\tools\\pc\\codex_issue.ps1'
$laneCRepo = Join-Path $pcRoot 'board_c\\repo'
$laneERunner = Join-Path $pcRoot 'build_e\\tools\\pc\\codex_issue.ps1'
$laneERepo = Join-Path $pcRoot 'board_d\\repo'
if (-not (Test-DispatchWrapperCommandLine ('cmd  /c "' + $wrapper + '"') $wrapper)) { throw 'Single-quoted cmd /c wrapper did not match' }
if (-not (Test-DispatchWrapperCommandLine ('"C:\\Windows\\system32\\cmd.exe" /d /s /c ""' + $wrapper + '"" ') $wrapper)) { throw 'Double-quoted cmd /d /s /c wrapper did not match' }
if ((Test-DispatchWrapperCommandLine ('cmd /c start "Board: Codex lane C: 3411 r3" /min cmd /c "' + $wrapper + '"') $wrapper)) { throw 'Outer cmd /c start launcher must not match' }
if ((Test-DispatchWrapperCommandLine ('cmd /c echo "' + $wrapper + '"') $wrapper)) { throw 'Unrelated cmd echo must not match' }
$outerProc = [pscustomobject]@{ ProcessId = 1000; ParentProcessId = 1; Name = 'cmd.exe'; CommandLine = ('cmd /c start "Board: Codex lane C: 3411 r3" /min cmd /c "' + $wrapper + '"'); CreationDate = $now.ToLocalTime() }
$innerProc = [pscustomobject]@{ ProcessId = 1001; ParentProcessId = 1000; Name = 'cmd.exe'; CommandLine = ('cmd  /c "' + $wrapper + '"'); CreationDate = $now.ToLocalTime() }
$innerProc2 = [pscustomobject]@{ ProcessId = 1002; ParentProcessId = 1000; Name = 'cmd.exe'; CommandLine = ('cmd  /c "' + $wrapper + '"'); CreationDate = $now.ToLocalTime() }
$runnerProc = [pscustomobject]@{ ProcessId = 1003; ParentProcessId = 1001; Name = 'powershell.exe'; CommandLine = ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $laneCRunner + '" run "3411" "' + $laneCRepo + '"'); CreationDate = $now.AddSeconds(1).ToLocalTime() }
$wrongLaneRunner = [pscustomobject]@{ ProcessId = 1004; ParentProcessId = 1001; Name = 'powershell.exe'; CommandLine = ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $laneERunner + '" run "3411" "' + $laneERepo + '"'); CreationDate = $now.AddSeconds(1).ToLocalTime() }
$noPidLine = "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, fast False, log codex_sol_3411q3.txt, WMI 0, free RAM 9.8 GB [q1202]"
$hit = @(Get-LiveDispatch $noPidLine @($outerProc, $innerProc, $runnerProc) $pcRoot '3411' '3' $lanes)
if ($hit.Count -ne 1 -or $hit[0].Process.ProcessId -ne 1001 -or $hit[0].Runner.ProcessId -ne 1003 -or $hit[0].Lane -cne 'C') { throw 'PID-less q1202 dispatch line did not match inner wrapper and runner' }
$noteLine = "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, WMI 0 [pcop: rerun, PID missing]"
if (@(Get-LiveDispatch $noteLine @($innerProc, $runnerProc) $pcRoot '3411' '3' $lanes).Count -ne 1) { throw 'Bracket note mentioning PID should not break PID-less dispatch match' }
$wmiFailLine = "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, WMI 2, free RAM 9.8 GB [q1202]"
if (@(Get-LiveDispatch $wmiFailLine @($innerProc, $runnerProc) $pcRoot '3411' '3' $lanes).Count -ne 0) { throw 'Nonzero WMI launch line must be ignored' }
foreach ($badPidLine in @(
  "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, PID 9999 [q1202]",
  "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, PID 0 [q1202]",
  "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, PID abc [q1202]",
  "$stamp STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, PID 1001, PID 1001 [q1202]"
)) {
  if (@(Get-LiveDispatch $badPidLine @($innerProc, $runnerProc) $pcRoot '3411' '3' $lanes).Count -ne 0) { throw "Invalid or mismatched PID line must fail closed: $badPidLine" }
}
$oldLine = "$($now.AddSeconds(-45).ToString('s'))Z STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, WMI 0 [q1202]"
if (@(Get-LiveDispatch $oldLine @($innerProc, $runnerProc) $pcRoot '3411' '3' $lanes).Count -ne 0) { throw 'Stale timestamp outside 30 s must not match' }
if (@(Get-LiveDispatch $noPidLine @($innerProc, $wrongLaneRunner) $pcRoot '3411' '3' $lanes).Count -ne 0) { throw 'Runner on a different lane must not match' }
$ambiguousThrew = $false
try { $null = Get-LiveDispatch $noPidLine @($innerProc, $innerProc2, $runnerProc) $pcRoot '3411' '3' $lanes }
catch { if ($_.Exception.Message -match 'Ambiguous live run') { $ambiguousThrew = $true } else { throw } }
if (-not $ambiguousThrew) { throw 'Two live wrappers for one PID-less dispatch must fail closed as ambiguous' }
'Unit matcher checks passed'

# 2. Live TEMP fixture using the exact board\\queue_1202.ps1 launch shape (cmd /c start /min cmd /c, no PID field).
$other = Start-Process powershell.exe -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 90' -WindowStyle Hidden -PassThru
$otherRun = Start-Process -FilePath $env:COMSPEC -ArgumentList ('/c "' + $otherWrapper + '"') -WindowStyle Hidden -PassThru
$target = $null
$runner = $null
$child = $null
function Invoke-StopPs1([string]$issueArg, [string]$runArg) {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $lines = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $stopPs1 -Issue $issueArg -Run $runArg 2>&1)
  } finally { $ErrorActionPreference = $old }
  return @{ code = $LASTEXITCODE; text = $lines -join [Environment]::NewLine }
}
try {
  $launch = Invoke-CimMethod Win32_Process -MethodName Create -Arguments @{
    CommandLine = ('cmd /c start "Fixture: Codex lane C: 3411 r3" /min cmd /c "' + $wrapper + '"')
  }
  if ($launch.ReturnValue -ne 0) { throw "WMI Create failed: $($launch.ReturnValue)" }
  $row = "$([DateTime]::UtcNow.ToString('s'))Z STARTED 3411 r3 on lane C (build_d, board_c\\repo), model gpt-6.2-sol, fast False, log codex_sol_3411q3.txt, WMI 0, free RAM 9.8 GB [q1202]"
  $deadline = [DateTime]::UtcNow.AddSeconds(15)
  do {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Fixture queue runner did not signal ready' }
    Start-Sleep -Milliseconds 100
  } until ((Test-Path -LiteralPath $childFile) -and (Test-Path -LiteralPath $wrapperFile) -and (Test-Path -LiteralPath $runnerFile))
  $target = Get-Process -Id ([int](Get-Content -LiteralPath $wrapperFile))
  $runner = Get-Process -Id ([int](Get-Content -LiteralPath $runnerFile))
  $child = Get-Process -Id ([int](Get-Content -LiteralPath $childFile))

  [IO.File]::WriteAllLines($events, [string[]]@($row))
  $result = Invoke-StopPs1 '3411' '2'
  if ($result.code -eq 0 -or $result.text -notmatch 'No matching live run' -or $target.HasExited -or $runner.HasExited -or
      $child.HasExited -or $other.HasExited -or $otherRun.HasExited -or (Test-Path -LiteralPath $trace) -or
      [IO.File]::ReadAllText($events).Trim() -cne $row) {
    throw "Wrong run number changed state: $($result.text)"
  }
  'Wrong run refused'

  [IO.File]::WriteAllLines($events, [string[]]@($row, $row))
  $result = Invoke-StopPs1 '3411' '3'
  if ($result.code -eq 0 -or $result.text -notmatch 'Ambiguous live run' -or $target.HasExited -or $runner.HasExited -or
      $child.HasExited -or $other.HasExited -or $otherRun.HasExited -or (Test-Path -LiteralPath $trace)) {
    throw "Duplicate PID-less dispatch changed state: $($result.text)"
  }
  'Duplicate PID-less dispatch refused'

  [IO.File]::WriteAllLines($events, [string[]]@($row))
  $result = Invoke-StopPs1 '3411' '3'
  if ($result.code -ne 0 -or -not $target.HasExited -or -not $runner.HasExited -or -not $child.HasExited -or
      $other.HasExited -or $otherRun.HasExited) {
    throw "Expected only the PID-less queue tree to stop: $($result.text)"
  }
  'PID-less queue run stopped'
  $result.text

  $after = [IO.File]::ReadAllText($events)
  $result = Invoke-StopPs1 '3411' '3'
  if ($result.code -eq 0 -or $result.text -notmatch 'No matching live run' -or [IO.File]::ReadAllText($events) -cne $after) {
    throw "Already-stopped PID-less run was not refused: $($result.text)"
  }
} finally {
  foreach ($p in @($target, $runner, $child, $otherRun)) {
    if ($p -and -not $p.HasExited) { & taskkill.exe /PID $p.Id /T /F | Out-Null }
  }
  if ($other -and -not $other.HasExited) { $other.Kill(); $other.WaitForExit() }
}
`);
  const result = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', exercise], {
    USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_GH: gh.fake, PC_TEST_GH_DB: db, PC_TEST_GH_TRACE: trace,
    PC_TEST_GH_FAIL: '', PC_TEST_TASKKILL: '', PC_TEST_FAIL_KILL: '', PC_TEST_GIT: '',
  });
  assert.equal(result.code, 0, result.text);
  assert.match(result.text, /Unit matcher checks passed/);
  assert.match(result.text, /Wrong run refused/);
  assert.match(result.text, /Duplicate PID-less dispatch refused/);
  assert.match(result.text, /PID-less queue run stopped/);
  const saved = fs.readdirSync(board).filter(name => name.startsWith('saved_3411r3_stopped_'));
  assert.equal(saved.length, 1);
  const savedDir = path.join(board, saved[0]);
  assert.match(read(path.join(savedDir, 'staged.patch')), /\+staged-q1202/);
  assert.match(read(path.join(savedDir, 'uncommitted.patch')), /\+unstaged-q1202/);
  assert.equal(read(path.join(laneRepo, 'tracked.txt')), 'unstaged-q1202\n');
  assert.match(read(runs), /STOPPED 3411 r3 on lane C, exited PIDs \d+(?:,\d+){2,}/);
  assert.equal(read(runs).match(/ STOPPED 3411 r3 /g).length, 1);
  assert.equal(JSON.parse(read(path.join(savedDir, 'stop.json'))).phase, 'tree verified stopped');
  const after = JSON.parse(read(db));
  assert.equal(after.running, false);
  assert.match(after.comments[0].body, /Runner status: stopped by Ryan/);
  assert.equal(JSON.parse(read(path.join(out, 'status.json'))).status, 'stopped');
  assert.deepEqual(JSON.parse(read(lock + '.claim.json')), {});
  pass('stop_run finds and stops a PID-less q1202 queue-started Codex run on lane C without touching unrelated processes');
}
function exerciseStopRun(warm, committed = false) {
  const profile = path.join(root, committed ? 'stop-committed' : warm ? 'stop-warm' : 'stop-cold');
  const pc = path.join(profile, 'Downloads', 'voidsworn_test');
  const board = path.join(pc, 'board');
  const laneRepo = path.join(board, 'repo');
  const slot = path.join(pc, 'slots', 'slot_gpu_1');
  const repo = warm ? path.join(slot, 'repo') : laneRepo;
  const out = path.join(board, 'issue-2870');
  const runs = path.join(board, 'lane_dispatch_1201.txt');
  const db = path.join(board, 'gh.json');
  const trace = path.join(board, 'trace.jsonl');
  const lock = path.join(board, 'issue-2870.lock');
  const branch = 'codex/issue-2870';
  const id = 'a'.repeat(32);
  const comment = { id: 41, user: { login: 'fixture-runner' },
    body: `<!-- voidsworn-runner-status branch=${branch} -->\nRunner status: running\n- Run: ${id}\n- Finished (UTC): \n- Result: running` };
  write(db, JSON.stringify(gh.database(2870, '', { running: true, comments: [comment] })));
  write(lock + '.claim.json', JSON.stringify({ run: id, comment: 41, branch }));
  if (warm) {
    const attempt = path.join(out, 'slot-' + 'b'.repeat(32));
    write(path.join(slot, '.slot-lease'), '');
    write(path.join(slot, 'owner.txt'), `attempt ${attempt}\r\ntoken ${'c'.repeat(32)}\r\n`);
    write(path.join(attempt, 'slot_repo.txt'), repo + '\n');
    write(path.join(out, 'prepare.json'), JSON.stringify({ run: id, branch, repo }));
  } else write(path.join(out, 'run_checkout.txt'), id);
  write(path.join(repo, 'tracked.txt'), 'base\n');
  const gitAt = (dir, ...args) => {
    const result = run('git.exe', ['-C', dir, '-c', 'commit.gpgsign=false', ...args]);
    assert.equal(result.code, 0, result.text);
    return result.text.trim();
  };
  const git = (...args) => gitAt(repo, ...args);
  git('init', '-qb', branch); git('add', '.');
  git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'base');
  const base = git('rev-parse', 'HEAD');
  write(path.join(out, 'base_commit.txt'), base + '\n');
  const remote = path.join(profile, 'base-only');
  let unpushed;
  if (committed) {
    git('clone', '--no-local', '--quiet', repo, remote);
    git('remote', 'add', 'origin', remote);
    git('fetch', '--quiet', 'origin');
    write(path.join(repo, 'tracked.txt'), 'committed locally\n');
    git('add', 'tracked.txt');
    git('-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'local only');
    unpushed = git('rev-parse', 'HEAD');
    assert.equal(git('rev-list', `origin/${branch}..HEAD`), unpushed);
    assert.equal(git('status', '--porcelain'), '');
  } else {
    write(path.join(repo, 'tracked.txt'), 'staged\n');
    git('add', 'tracked.txt');
    write(path.join(repo, 'tracked.txt'), 'unstaged\n');
    fs.writeFileSync(path.join(repo, 'new.bin'), Buffer.from([0, 255, 7]));
  }
  const fixtureRunner = path.join(pc, 'build_b', 'tools', 'pc', 'codex_issue.ps1');
  const lit = s => "'" + s.replaceAll("'", "''") + "'";
  write(fixtureRunner, `
$ErrorActionPreference = 'Stop'
$lock = [IO.File]::Open(${lit(lock)}, 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable)
$lane = [IO.File]::Open(${lit(laneRepo + '.checkout.lock')}, 'OpenOrCreate', 'ReadWrite', [IO.FileShare]::Inheritable)
$child = Start-Process powershell.exe -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 90' -WindowStyle Hidden -PassThru
$state = @{
  status = 'running'; branch = '${branch}'; run = '${id}'; started = [DateTime]::UtcNow.ToString('o')
  reason = ''; finished = ''; github = @{
    issue = 2870; seat = 'codex'; folder = ${lit(laneRepo)}; claimed = $true; author = 'fixture-runner'; comment = 41
  }
}
[IO.File]::WriteAllText(${lit(path.join(out, 'status.json'))}, ($state | ConvertTo-Json -Depth 4))
[IO.File]::WriteAllText(${lit(path.join(out, 'child.txt'))}, [string]$child.Id)
try { $child.WaitForExit() } finally { $lane.Dispose(); $lock.Dispose() }
`);
  const wrapper = path.join(pc, 'CODEX_SOL_2870Q_12.bat');
  write(wrapper, `@echo off\r\npowershell.exe -NoProfile -ExecutionPolicy Bypass -File "${fixtureRunner}" run "2870" "${laneRepo}"\r\nexit /b %ERRORLEVEL%\r\n`);
  const denyKill = path.join(root, 'stop-deny-kill.bat');
  write(denyKill, '@echo off\r\nexit /b 5\r\n');
  const exercise = path.join(root, 'stop-exercise.ps1');
  write(exercise, `
$ErrorActionPreference = 'Stop'
$wrapper = ${lit(wrapper)}
$stop = ${lit(path.join(here, 'stop_run.bat'))}
$events = ${lit(runs)}
$childFile = ${lit(path.join(out, 'child.txt'))}
$trace = ${lit(trace)}
$db = ${lit(db)}
$claimFile = ${lit(lock + '.claim.json')}
$marker = ${lit(path.join(out, `recovered-${id}.txt`))}
$other = Start-Process powershell.exe -ArgumentList '-NoProfile -Command Start-Sleep -Seconds 90' -WindowStyle Hidden -PassThru
$target = $null
function Invoke-StopFixture($number) {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $lines = @(& $stop 2870 $number 2>&1) } finally { $ErrorActionPreference = $old }
  return @{ code = $LASTEXITCODE; text = $lines -join [Environment]::NewLine }
}
try {
  $target = Start-Process -FilePath $env:COMSPEC -ArgumentList ("/d /s /c " + [char]34 + [char]34 + $wrapper + [char]34 + [char]34) -WindowStyle Hidden -PassThru
  $deadline = [DateTime]::UtcNow.AddSeconds(15)
  do {
    if ($target.HasExited -or [DateTime]::UtcNow -ge $deadline) { throw 'Fixture runner did not signal ready' }
    Start-Sleep -Milliseconds 100
  } until (Test-Path -LiteralPath $childFile)
  $child = Get-Process -Id ([int](Get-Content -LiteralPath $childFile))
  $row = "$([DateTime]::UtcNow.ToString('s'))Z STARTED 2870 r12 on lane A (build_b, board\\repo), model gpt-6.2-sol, fast False, log fixture.txt, PID $($target.Id) [q1202 row 1 gpt-6.2-sol normal any]"
  [IO.File]::WriteAllLines($events, [string[]]@($row))
  $result = Invoke-StopFixture 11
  if ($result.code -eq 0 -or $result.text -notmatch 'No matching live run' -or $target.HasExited -or (Test-Path -LiteralPath $trace) -or
      [IO.File]::ReadAllText($events).Trim() -cne $row) { throw "No-match refusal changed state: $($result.text)" }
  'No match refused'
  [IO.File]::WriteAllLines($events, [string[]]@($row, $row))
  $result = Invoke-StopFixture 12
  if ($result.code -eq 0 -or $result.text -notmatch 'Ambiguous live run' -or $target.HasExited -or (Test-Path -LiteralPath $trace) -or
      [IO.File]::ReadAllLines($events).Length -ne 2) { throw "Ambiguous refusal changed state: $($result.text)" }
  'Ambiguous match refused'
  [IO.File]::WriteAllLines($events, [string[]]@($row))
  if ($${warm}) {
    $env:PC_TEST_GH_FAIL = 'DELETE'
  } else {
    $env:PC_TEST_TASKKILL = ${lit(denyKill)}
    $env:PC_TEST_FAIL_KILL = '1'
  }
  $result = Invoke-StopFixture 12
  $env:PC_TEST_GH_FAIL = $null
  $env:PC_TEST_TASKKILL = $null
  $env:PC_TEST_FAIL_KILL = $null
  $saved = @(Get-ChildItem -Directory -LiteralPath ${lit(board)} -Filter 'saved_2870r12_stopped_*')
  if ($saved.Count -ne 1) { throw "Expected one saved stop folder: $($result.text)" }
  $receiptFile = Join-Path $saved[0].FullName 'stop.json'
  $receiptText = [IO.File]::ReadAllText($receiptFile)
  $receipt = $receiptText | ConvertFrom-Json
  $phase = if ($${warm}) { 'tree verified stopped' } else { 'stop requested' }
  $failure = if ($${warm}) { 'running label not cleared' } else { 'KILL FAILED' }
  $github = [IO.File]::ReadAllText($db) | ConvertFrom-Json
  if ($result.code -eq 0 -or $result.text -notmatch $failure -or $receipt.phase -cne $phase -or
      $receipt.run -cne '${id}' -or $receipt.comment -ne 41 -or $receipt.branch -cne '${branch}' -or -not $github.running -or
      $target.HasExited -ne $${warm} -or $child.HasExited -ne $${warm} -or $other.HasExited -or
      ([IO.File]::ReadAllText($marker) | ConvertFrom-Json).phase -cne $phase) {
    throw "First stop did not preserve a resumable receipt and claim: $($result.text)"
  }
  if (-not $${warm}) {
    $claimText = [IO.File]::ReadAllText($claimFile)
    $before = [IO.File]::ReadAllText($events)
    $beforeTrace = [IO.File]::ReadAllText($trace)
    $beforeDb = [IO.File]::ReadAllText($db)
    foreach ($field in @('run','branch','comment')) {
      $newClaim = $claimText | ConvertFrom-Json
      switch ($field) {
        'run' { $newClaim.run = 'd' * 32 }
        'branch' { $newClaim.branch = 'codex/issue-2870-other' }
        'comment' { $newClaim.comment = 42 }
      }
      [IO.File]::WriteAllText($claimFile, ($newClaim | ConvertTo-Json -Compress))
      $changedClaim = [IO.File]::ReadAllText($claimFile)
      $result = Invoke-StopFixture 12
      if ($result.code -eq 0 -or $result.text -notmatch 'Stop receipt no longer matches the issue claim' -or
          $target.HasExited -or $child.HasExited -or [IO.File]::ReadAllText($db) -cne $beforeDb -or
          [IO.File]::ReadAllText($trace) -cne $beforeTrace -or [IO.File]::ReadAllText($claimFile) -cne $changedClaim -or
          [IO.File]::ReadAllText($events) -cne $before -or [IO.File]::ReadAllText($receiptFile) -cne $receiptText) {
        throw "Stale stop receipt ($field) changed state: $($result.text)"
      }
    }
    [IO.File]::WriteAllText($claimFile, $claimText)
    'Older claim refused'
  }
  $result = Invoke-StopFixture 12
  if ($result.code -ne 0 -or -not $target.HasExited -or -not $child.HasExited -or $other.HasExited) {
    throw "Expected only the target tree to stop: $($result.text)"
  }
  if ($${warm}) { 'GitHub retry cleared the label' } else { 'Tree retry verified the stop' }
  $result.text
  $after = [IO.File]::ReadAllText($events)
  $result = Invoke-StopFixture 12
  if ($result.code -eq 0 -or $result.text -notmatch 'No matching live run' -or [IO.File]::ReadAllText($events) -cne $after) {
    throw "Exited dispatch was not refused: $($result.text)"
  }
} finally {
  if ($target -and -not $target.HasExited) { & taskkill.exe /PID $target.Id /T /F | Out-Null }
  if (-not $other.HasExited) { $other.Kill(); $other.WaitForExit() }
}
`);
  const result = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', exercise], {
    USERPROFILE: profile, PC_RUNNER_TEST: '1', PC_TEST_GH: gh.fake, PC_TEST_GH_DB: db, PC_TEST_GH_TRACE: trace,
    PC_TEST_GH_FAIL: '', PC_TEST_TASKKILL: '', PC_TEST_FAIL_KILL: '', PC_TEST_GIT: '',
  });
  assert.equal(result.code, 0, result.text);
  assert.match(result.text, /No match refused/);
  if (!warm) pass('stop_run refuses a different run number without touching processes, board log or GitHub');
  assert.match(result.text, /Ambiguous match refused/);
  if (!warm) pass('stop_run refuses ambiguous live dispatch receipts without changing anything');
  assert.match(result.text, warm ? /GitHub retry cleared the label/ : /Tree retry verified the stop/);
  pass(warm ? 'stop_run resumes after GitHub label removal fails' : 'stop_run resumes after a tree stop fails');
  if (!warm) {
    assert.match(result.text, /Older claim refused/);
    pass('stop_run refuses a receipt for an older run or another branch or comment');
  }
  const saved = fs.readdirSync(board).filter(name => name.startsWith('saved_2870r12_stopped_'));
  assert.equal(saved.length, 1);
  const savedDir = path.join(board, saved[0]);
  const staged = read(path.join(savedDir, 'staged.patch'));
  const patch = read(path.join(savedDir, 'uncommitted.patch'));
  const bundle = path.join(savedDir, 'commits.bundle');
  if (committed) {
    assert.equal(staged, '');
    assert.equal(patch, '');
    assert.equal(git('rev-parse', 'HEAD'), unpushed);
    git('reset', '--hard', `origin/${branch}`);
    assert.equal(git('rev-parse', 'HEAD'), base);
    // Recover in the base-only repo so the reset checkout's reflog cannot supply the commit.
    assert.notEqual(run('git.exe', ['-C', remote, 'cat-file', '-e', unpushed]).code, 0);
    gitAt(remote, 'bundle', 'verify', bundle);
    gitAt(remote, 'fetch', bundle, 'HEAD');
    assert.equal(gitAt(remote, 'rev-parse', 'FETCH_HEAD'), unpushed);
    assert.equal(gitAt(remote, 'show', 'FETCH_HEAD:tracked.txt'), 'committed locally');
    pass('stop_run preserves a clean checkout\'s unpushed commit after the local branch resets');
  } else {
    assert(!fs.existsSync(bundle), 'stop_run should not bundle a checkout at its base');
    assert.match(staged, /\+staged/);
    assert.match(patch, /\+unstaged/);
    assert.match(patch, /new\.bin[\s\S]*GIT binary patch/);
    assert.equal(read(path.join(repo, 'tracked.txt')), 'unstaged\n');
    assert.deepEqual(fs.readFileSync(path.join(repo, 'new.bin')), Buffer.from([0, 255, 7]));
    assert.equal(git('show', ':tracked.txt'), 'staged');
  }
  assert.match(read(runs), /STOPPED 2870 r12 on lane A, exited PIDs \d+(?:,\d+){2,}/);
  assert.equal(read(runs).match(/ STOPPED 2870 r12 /g).length, 1);
  assert.equal(JSON.parse(read(path.join(board, saved[0], 'stop.json'))).phase, 'tree verified stopped');
  const after = JSON.parse(read(db));
  assert.equal(after.running, false);
  assert.match(after.comments[0].body, /Runner status: stopped by Ryan/);
  assert.match(after.comments[0].body, /Finished \(UTC\): \d{4}-\d\d-\d\dT/);
  assert.deepEqual(read(trace).trim().split(/\r?\n/).map(line => JSON.parse(line).method),
    warm ? ['GET', 'GET', 'PATCH', 'DELETE', 'GET', 'GET', 'DELETE'] : ['GET', 'GET', 'GET', 'PATCH', 'DELETE']);
  assert.equal(JSON.parse(read(path.join(out, 'status.json'))).status, 'stopped');
  pass(`stop_run stops only the selected tree, keeps the ${warm ? 'warm-slot' : 'lane'} checkout, saves both patches and records the stop locally and via REST`);
}
(async () => { try {
  if (smokeCases) {
    console.log('Runner selftest smoke cases: ' + smokeCases.map(check => check.name).join(', '));
    shell = await require('./runner_selftest_shell')(root, concurrency, [here, tools, smokeTools, deliveryTools]);
    await parallel(smokeCases, check => check());
    shell.assertHealthy();
    return;
  }
  if (process.argv.includes('--sandbox-handoff')) {
    shell = await require('./runner_selftest_shell')(root, 1, [here]);
    await testSandboxHandoff(); shell.assertHealthy(); return;
  }
  if (process.argv.includes('--stop-run')) { testStopRun(); return; }
  if (process.argv.includes('--issue-2844')) {
    shell = await require('./runner_selftest_shell')(root, concurrency, [here, tools, smokeTools, deliveryTools]);
    await parallel([testSmokeDryRun, testFailureReports], check => check());
    shell.assertHealthy();
    return;
  }
  const smokeOnly = process.argv.includes('--issue-2731');
  if (!smokeOnly) {
    testR466KeyScope();
    if (!['--r466', '--issue-2731-status', '--issue-2941'].some(flag => process.argv.includes(flag))) testLaneRouting();
  }
  if (process.argv.includes('--lane-routing')) return;
  shell = await require('./runner_selftest_shell')(root, concurrency, [here, tools, faultTools, deliveryTools, canaryTools, smokeTools]);
  if (process.argv.includes('--r466')) { await testR466UsageLimit(); await testR466StatusAuthor(); shell.assertHealthy(); return; }
  if (process.argv.includes('--push-exits')) { await testCodexPushExits(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2941')) { await testSparseDelivery(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2731-status')) { await testDeliveryCleanup('failed-checks'); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2385')) { await testFailureReports(); await testHeldCheckout(); shell.assertHealthy(); return; }
  if (process.argv.includes('--merge-clashes')) { await testNoEditRerun(); await testResumeConflict(); await testTableConflict(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2786')) { await testPublishedLaneReuse(); await testNoEditRerun(); await testResumeConflict(); await testTableConflict(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2805')) { await testNarrowMirrorAndFetchCleanup(); await testPublishedLaneReuse(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2340')) { await testNarrowMirrorAndFetchCleanup(); await testPRCommentDelivery(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2572')) { await testPRCommentDelivery(); await testProbeTimeout(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2791')) {
    await testR466UsageLimit(['gpu-marker']); await testGpuWaitRetry(); await testProbeTimeout(); await testChainRelease();
    shell.assertHealthy(); return;
  }
  if (smokeOnly) { await testSmokeDryRun(); await testChainRelease(); await testProfileGuard(); shell.assertHealthy(); return; }
  const profileTest = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(here, 'runner_profile_selftest.ps1')]);
  assert.equal(profileTest.code, 0, profileTest.text);
  console.log(profileTest.text.trim());
  const queueTest = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(here, 'runner_queue_recovery_selftest.ps1')]);
  assert.equal(queueTest.code, 0, queueTest.text);
  console.log(queueTest.text.trim());
  testBoundedGitSpool();
  testStopRun();
  if (process.argv.includes('--issue-2721')) { await testProfileGuard(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2458')) { await testProfileGuard(); shell.assertHealthy(); return; }
  if (process.argv.includes('--issue-2731')) { await testProfileGuard(); await testSmokeDryRun(); await testChainRelease(); shell.assertHealthy(); return; }
  // Real Git fetches and multiple janitor launches need the entry budget on a busy PC.
  const mirrorTest = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(here, 'mirror_storage_selftest.ps1')], {}, root, entryTimeout);
  assert.equal(mirrorTest.code, 0, mirrorTest.text);
  console.log(mirrorTest.text.trim());
  // The held runner and its contenders must be able to reach the fixture shell without waiting on unrelated cases.
  await testLaneOwnership();
  await testWorkhorseSlots();
  // Keep the model-selection fixture's startup independent of the parallel fault cases.
  await testOpenAIModels();
  await parallel([
    testAccounting, testAccountingFaults, testProfileGuard, testSmokeDryRun,
    testCleanAndCacheReuse, testSharedShipCopySafety, testKeptLookalikes, testCampaignParityCleanup, testLateCheckoutEdits,
    testIncomingCheckoutCollisions, testKeptCheckoutHistory,
    testClaimRules, testClaimFailures, testFailureReports, testSandboxHandoff, testFinishReleasesClaimBeforeCleanup, testAssignedBranch, testDeliveryCleanup, testPublishedLaneReuse, testSparseDelivery, testNoEditRerun, testCodexPushExits, testR466UsageLimit, testR466StatusAuthor, testResumeAndFailures, testGitRetries,
    testHeldCheckout, testMergedPartial, testResumeConflict, testTableConflict, testChainRelease, testProbeTimeout, testGpuWaitRetry,
    testMirrorAndConfirmation, testRunnerStartChecks, testNarrowMirrorAndFetchCleanup, testPRCommentDelivery
  ], check => check());
  shell.assertHealthy();
  const note = 'PASS runner687+722+860+985: ' + passed + ' checks, Windows entry points, local Git and stub agents only. Preservation commits and pushes use TEMP remotes only; no model usage.\nEvidence: ' + root + '\n';
  write(path.join(root, 'summary.txt'), note); console.log(note.trim());
} catch (e) { write(path.join(root, 'failure.txt'), e.stack); console.error('FAIL runner687: ' + e.stack + '\nEvidence: ' + root); process.exitCode = 1; }
finally {
  if (shell) await shell.close();
  for (const file of testPidFiles.filter(file => fs.existsSync(file))) {
    const pid = Number(read(file));
    try { process.kill(pid, 'SIGKILL'); } catch (e) { if (e.code !== 'ESRCH') throw e; }
  }
  for (const child of testChildren) {
    if (child.exitCode === null && child.signalCode === null) {
      child.kill();
      await new Promise(resolve => child.once('exit', resolve));
    }
  }
  const totals = {};
  for (const t of timings) {
    const total = totals[t.step] ||= { calls: 0, seconds: 0 };
    total.calls++; total.seconds += t.seconds;
  }
  const timingNote = 'Timing: ' + ((Date.now() - started) / 1000).toFixed(2) + ' s wall time; cumulative child times below overlap in parallel batches\n' +
    'Fixture setup: ' + fixtureSetupSeconds.toFixed(2) + ' s (includes static checks and Git init)\n' +
    Object.entries(totals).map(([step, t]) => step + ': ' + t.calls + ' calls, ' + t.seconds.toFixed(2) + ' s').join('\n') + '\n';
  write(path.join(root, 'timings.txt'), timingNote);
  console.log(timingNote.trim());
  // Issue 1180 (Board, Nov 20): a passing run removes its evidence root (several GB of clones per standing-checks run
  // filled TEMP). A failure keeps it for reading. rmSync removes junctions as links and never follows them.
  if (process.exitCode !== 1 && process.env.RUNNER_SELFTEST_KEEP !== '1') {
    try { fs.rmSync(root, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); console.log('Evidence removed after PASS: ' + root); }
    catch (e) { console.log('Evidence kept (could not remove: ' + e.message + '): ' + root); }
  } else console.log('Evidence kept: ' + root);
} })();
